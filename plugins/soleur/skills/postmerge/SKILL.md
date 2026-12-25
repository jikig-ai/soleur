---
name: postmerge
description: "This skill should be used when verifying a merged PR deployed correctly and production is healthy."
---

<!-- soleur-cloud-mode:start -->
**Cloud Mode (Devin):** before pipeline work run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cloud-detect.sh"`. If `CLAUDE_PLUGIN_ROOT` is unset (cloud exec shells do not export it), resolve the root by IDENTITY, never by script basename: for `d` in `"$HOME/.local/share/devin/cli/plugins/cache"` and `/opt/.devin/plugins`, skip unless `[ -d "$d" ]`, then `MANIFEST="$(find "$d" -path '*/.claude-plugin/plugin.json' -exec grep -l '"name"[[:space:]]*:[[:space:]]*"soleur"' {} + 2>/dev/null | head -1)"`, `ROOT="${MANIFEST%/.claude-plugin/plugin.json}"` — one resolution, two consumers: `$ROOT/scripts/cloud-detect.sh` and `$ROOT/scripts/precommit-guard.sh`. (Shape check, not authentication: a planted `{"name":"soleur"}` dir passes — ADR-179 A11.) `local` or `not-local:no-devin-env` proceeds normally; any other `not-local:<reason>` applies `<plugin-root>/devin/INSTRUCTIONS.md` §Cloud Mode: emit the `--banner`, fan out sequentially with `Reviewed-Coverage: sequential-fallback` disclosure (never claim an independent review ran), `message_user` ack before any secrets read or production mutation, and run `precommit-guard.sh` before any `git commit` — hooks do not fire in cloud.
<!-- soleur-cloud-mode:end -->

<!-- grok-harness-invoke:start -->
**Grok Build (`plugins/soleur/lib/harness.ts` `invokeSkill()`):** Read this SKILL.md in this process and run it to completion. A one-segment `soleur:<name>` in this document names a SKILL — on Grok Build, Read `plugins/soleur/skills/<name>/SKILL.md` in this process; it is not a nested tool_use. A multi-segment id such as `soleur:<domain>:<name>` names an AGENT: spawn it, never Read it, and on Grok Build spawn_subagent takes the id with its colons replaced by hyphens (`agentIdToGrokSubagentType`). **Claude Code:** Skill tool for a skill (`soleur:<name>`), Task tool with `subagent_type` for an agent. Forbidden is executing a subset, not the Read.
<!-- grok-harness-invoke:end -->

# postmerge Skill

<!-- postmerge-harness-protocol:start -->
## Harness adapter (Claude vs Grok Build)

Invoke via **Claude:** `soleur:postmerge <PR>` | **Grok:** `soleur:postmerge <PR>`.

**Polling CI / health checks without asking the operator:**

- **Claude Code:** Monitor tool for Phase 2 main CI and Phase 3 health retries.
- **Grok Build:** AwaitShell with `pattern` (`completed success`, `postmerge verification complete`) or Shell with `block_until_ms`.

Canonical: `plugins/soleur/lib/harness.ts` → `pollInstructions()`. Parent skills (`ship` Step 3.8, `one-shot` Step 8) MUST invoke postmerge before `<promise>DONE</promise>`.
<!-- postmerge-harness-protocol:end -->

**Purpose:** Enforce post-merge verification so bugs that only appear in production context are caught immediately after merge -- not days later. This closes the "last mile" gap where QA passes locally but production diverges (stale files, unapplied migrations, CSP violations from injected scripts).

**CRITICAL: No command substitution.** Never use `$()` in Bash commands. When a step says "get value X, then use it in command Y", run them as **two separate Bash tool calls** -- first get the value, then use it literally in the next call.

## Arguments

`$ARGUMENTS` should contain the PR number. If omitted, detect from the most recently merged PR on the current branch.

## Phase 1: Verify PR is Merged

Confirm the PR reached MERGED state:

```bash
gh pr view <number> --json state,mergeCommit,headRefName --jq '{state, mergeCommit: .mergeCommit.oid, branch: .headRefName}'
```

If state is not `MERGED`, stop:

```text
STOPPED: PR #<number> is not merged (state: <state>). Run soleur:merge-pr first.
```

Record the merge commit SHA for later verification.

Then lease the merged branch's worktree for the rest of this run, so a sibling session's `cleanup-merged` does not reap it mid-verification.
The key is the branch with every `/` made `-` (the key `cleanup-merged` checks).
`acquire_lease` returns 0 and writes nothing when the layer is disabled, so check the file:

```bash
BRANCH="<branch>"; LEASE_KEY="${BRANCH//\//-}"
bash "${CLAUDE_PLUGIN_ROOT}/scripts/lib/session-state.sh" acquire_lease "$LEASE_KEY" postmerge 240
[ -f "${SOLEUR_SESSION_STATE_ROOT:-$(git rev-parse --git-common-dir)/soleur-session-state}/leases/${LEASE_KEY}.lease" ] \
  || echo "SOLEUR_WORKTREE_LEASE_ACQUIRE_FAILED key=${LEASE_KEY} site=postmerge reason=file-absent"
```

## Phase 2: Wait for CI on Main

Check the latest CI run on main triggered by the merge:

```bash
gh run list --branch main --limit 3 --json databaseId,status,conclusion,headSha
```

Find the run matching the merge commit SHA. If no matching run yet, poll with the harness adapter (max 5 minutes) — **Claude:** Monitor tool; **Grok:** AwaitShell/Shell per `pollInstructions()`. Do NOT ask the operator to watch CI. Do NOT use Bash `run_in_background` (Monitor rules: [monitor-hygiene.md](${CLAUDE_PLUGIN_ROOT}/skills/ship/references/monitor-hygiene.md)):

```bash
for i in $(seq 1 20); do
  result=$(gh run view <run-id> --json status,conclusion --jq '{status, conclusion}')
  echo "$(date +%H:%M:%S) $result"
  echo "$result" | grep -q '"completed"' && break
  sleep 15
done
```

React to the final status.

**If CI passes:** Proceed to Phase 3.

**If CI fails:** Report the failure with details:

```bash
gh run view <run-id> --log-failed 2>&1 | tail -50
```

Ship refuses post-deploy actions on `CI=failure` too. Still run Phase 3's `find`: a `MATCH=descendant DEPLOY=success` line means production carries the merge via `<DEPLOYED_SHA>` — say so.

Stop:

```text
STOPPED: CI failed on main after merge.

Run ID: <run-id>
Conclusion: <conclusion>

Failed log tail:
<last 50 lines>

Before fixing, run [ci-fix-probe.md](./references/ci-fix-probe.md). Merged; production may not deploy.
```

## Phase 3: Verify Production Deployment

Check if a health endpoint is configured. Look for deployment URLs in environment or project config:

```bash
# Check for DEPLOY_URL or PRODUCTION_URL in environment
echo "${DEPLOY_URL:-not_set}"
echo "${PRODUCTION_URL:-not_set}"
```

If a production URL is available, verify the deployment:

```bash
curl -sf --max-time 10 "<production-url>/health" | jq .
```

Use `/health` (the public, middleware-/CSP-bypassed health route returning `{"status":"ok","version","build_sha","supabase","sentry",...}`), NOT `/api/health` — the latter is an authenticated API route that 307-redirects an unauthenticated probe to `/login`, so `curl -sf` fails and `HEALTH_VERIFIED` is left `false` even when production is healthy. For this repo, `build_sha` is judged by `deploy-arm.sh` below.

**This repo (`web-platform-release.yml` present):** identify the deploy and what production serves, with literal arguments (no command substitution) and the FULL 40-hex merge sha (a short one matches nothing, #8135). First wait for `find` (one line); watch it with the harness poller (**Claude:** Monitor tool, matching `^ARM=`, bounded and re-armed per Phase 2's Monitor rules; **Grok:** AwaitShell), never Bash `run_in_background` or a foreground call. Only once a final line has arrived, run `served`:

```bash
bash plugins/soleur/scripts/deploy-arm.sh find --wait 25 <full-merge-sha>
bash plugins/soleur/scripts/deploy-arm.sh served <full-merge-sha>
```

First matching row wins:

| `find` | `served` | result |
|---|---|---|
| any | `UNRESOLVED` | could-not-measure, never a mismatch |
| rc 2 (`REASON=error`) | any | could-not-measure; report `CAUSE` |
| `DEPLOY=skipped` | any | not deployed by design (`CI=failure` → CI red, Phase 2) |
| `DEPLOY=success\|superseded`, or rc 3 `ARM=none` (incl. `timeout`) | `CONTAINS` | verified — `MATCH=descendant`/`superseded`/`ARM=none` mean a later deploy (or a manual redeploy) delivered it |
| `DEPLOY=failure\|blocked` | `CONTAINS` | verified via a later deploy; still report this merge's own failed deploy and name the job |
| any other | `NOT_CONTAINED` | not verified — report the `find` line; if it said `DEPLOY=success`, production does not serve the merge (lagging host or rollback): report prominently |

**If health check succeeds:** HTTP 200 alone is NOT success — `/health` returns 200 with `status: "ok"` whatever the database state, and only `.supabase` flips to `"error"`. Require `jq -e '.supabase == "connected"'` (and, here, the table above) before recording the response and setting `HEALTH_VERIFIED=true`. A 200 with `supabase: "error"` is a production database outage: set `HEALTH_VERIFIED=false`, report it prominently, and diagnose per §Production Debugging (2026-09-15 post-mortem `prd-supabase-database-unreachable-2026-09-15-postmortem.md`).

**If health check fails or no URL configured:** set `HEALTH_VERIFIED=false`, warn, and proceed (not all PRs trigger deployments):

```text
WARNING: No production health check available. Skipping deployment verification.
```

`HEALTH_VERIFIED` is the explicit signal Phase 3.8 gates the feature-tweet draft
on — a ship tweet must only be drafted for a feature confirmed live. Track it as
a literal `true`/`false`; do NOT infer "verified" from "reached this line" (the
warn-and-proceed branch also falls through to the next phase).

**Wait for the second server (this repository).** `DEPLOY=success` and `served` each cover one server. If the check below applies, or Phase 5 or 5.5 will load a page of the app in production, first poll this job until it says `completed` (poller and re-arming as for `find`; the job can take 90 minutes):

```bash
gh run view <ARM-id> --json jobs --jq '.jobs[] | select(.name == "verify-peer-deploy") | "\(.status) \(.conclusion)"'
```

`completed success`: go on. Any other conclusion, or no such run: those checks are UNVERIFIED, and a failed job is named in the report. After `DEPLOY=superseded`, run `find` once more first: it names the later run if that one delivered. Until then a page from one server can ask the other for scripts it lacks (404, dead page; #14674).

**Browser error reports (this repository).** If the diff touches `instrumentation-client.ts`, `next.config.ts`, `lib/csp.ts`, `middleware.ts` or the `Dockerfile` under `apps/web-platform`, run once `served` says `CONTAINS` (else UNVERIFIED):

```bash
bash apps/web-platform/scripts/assert-browser-sentry-start.sh --url https://app.soleur.ai
```

Expect exactly `present`: the DSN is in the live scripts. `missing` is a FAILURE (`HEALTH_VERIFIED=false`); exit 2 is UNVERIFIED. `present` does not show that reports arrive (#14616).

## Phase 3.5: Sentry Cron Monitor Health

Verify scheduled functions are healthy post-deploy by querying Sentry cron monitors.

**Prerequisites:** `SENTRY_AUTH_TOKEN` (or `SENTRY_API_TOKEN` fallback) must be available. If missing, warn and skip:

```text
WARNING: SENTRY_AUTH_TOKEN not set. Skipping Sentry health verification.
```

Query cron monitors:

```bash
SENTRY_TOKEN=$(doppler secrets get SENTRY_AUTH_TOKEN -p soleur -c prd --plain --raw 2>/dev/null || \
  doppler secrets get SENTRY_API_TOKEN -p soleur -c prd --plain --raw)
SENTRY_ORG=$(doppler secrets get SENTRY_ORG -p soleur -c prd --plain --raw 2>/dev/null || echo "jikigai-eu")
API_HOST="${SENTRY_ORG}.sentry.io"

# argv shows in /proc/<pid>/cmdline, so the token rides curl's stdin config. Bash only; `bash -x` would print the token.
# Advisory phase: a missing or malformed token SKIPS (exit 0), it never fails the run.
if ! (LC_ALL=C; case "$SENTRY_TOKEN" in ''|*[!A-Za-z0-9._~+/=-]*) exit 1;; esac); then
  echo "WARNING: SENTRY_TOKEN (Doppler prd SENTRY_AUTH_TOKEN or SENTRY_API_TOKEN) unset or not [A-Za-z0-9._~+/=-] (refused, not sent). Sentry cron monitor health: SKIPPED."
else
  curl --disable --proto '=https' -m 30 -fsS --config - \
    "https://${API_HOST}/api/0/organizations/${SENTRY_ORG}/monitors/?per_page=100" \
    < <(printf 'header = "Authorization: Bearer %s"\n' "$SENTRY_TOKEN") \
    | jq '[.[] | {slug: .slug, status: .status}] | map(select(.status != "ok" and .status != "active"))'
fi
```

- If all monitors report `ok` or `active`: "Sentry cron monitors: all healthy"
- If any monitor reports `error` or `missed`: flag with monitor name and status. This is a WARNING, not a blocker — the monitor may have been unhealthy before this deploy.
- If Sentry API is unreachable or returns non-200: warn and skip (do not block on Sentry outages).

**Graceful degradation:** advisory; a Sentry API failure does not block the pipeline.

### Inngest liveness awareness (#6374)

Surface any OPEN Inngest incident so the operator is never told "prod is healthy" while the durable trigger layer (armed reminders + all `server/inngest/functions/` crons) is dark. Run [scripts/inngest-open-incidents.sh](./scripts/inngest-open-incidents.sh) (no Sentry token needed):

```bash
bash "${CLAUDE_PLUGIN_ROOT}/skills/postmerge/scripts/inngest-open-incidents.sh"
```

It covers every `ci/inngest-*` label (e.g. `ci/inngest-down`, `ci/inngest-dedicated-host`), each issue once, and prints one `ADVISORY:` line per incident, one `no open ci/inngest-* incidents` line, or one `could not read ci/inngest-* incidents (<cause>)` line. Relay its lines verbatim into the Phase 7 report. After a `could not read` line, Inngest liveness is UNKNOWN: the report must not say scheduled work ran.

**Advisory only — never hard-block the turn.** An open `ci/inngest-*` incident does not block all work; the operator retains agency.

## Phase 3.6: Sentry Error-Count Delta (Fix Efficacy)

A merged-and-deployed fix can pass every gate above and still not work — the deploy is healthy, monitors are alive, files are fresh, but the error keeps firing because the fix addressed the wrong root cause (the KB-sync / oauth-probe failure class). Phase 3.5 proves the *monitor* is alive; this phase asks the harder question: **did the error this PR claims to fix actually stop?**

**Run only when** the PR body or linked issue names a specific Sentry issue (a `*.sentry.io/issues/<id>` URL, a `SENTRY-<SHORTID>`, or a `Closes #N` whose issue references one). If no Sentry issue is identified, skip silently — there is no error to measure.

When a Sentry issue is identified, read [sentry-error-count-delta.md](./references/sentry-error-count-delta.md) now and run it; otherwise skip silently. It holds the prerequisites, the issue GET, the interpretation and the guarded auto-resolve PUT.

Report vocabulary for this phase (Phase 7 reads it): `AUTO-RESOLVED` (write succeeded) / `STOPPED` (stopped firing, no token or already resolved) / `STILL-FIRING` / `SKIPPED`. All outcomes are WARN-only, never a merge blocker.

## Phase 3.7/3.8: First-deploy watch and feature-tweet draft

Read [deploy-watch-and-feature-tweet.md](${CLAUDE_PLUGIN_ROOT}/skills/postmerge/references/deploy-watch-and-feature-tweet.md) and execute it exactly. The extracted procedure remains load-bearing: classify the first deploy after pipeline-gate changes, treat canary/sandbox rollback signals according to that reference, verify deploy health before feature-tweet drafting, and never convert a report-only or advisory signal into a claimed production pass.

## Phase 3.9: Alert-Channel Sweep (advisory)

After the deploy verdict, read [references/alert-channel-sweep.md](./references/alert-channel-sweep.md) and run it — a point read of `ci/` issues opened since the merge commit plus Better Stack open incidents, in the Phase-3.5 advisory idiom: report, never hard-block (epic #10390; the always-on arm is `scheduled-betterstack-incident-mirror.yml`, ADR-298). Report vocabulary: `Alert-channel sweep: <clean|verbatim rows|SKIPPED (<cause>)>`.

## Phase 4: Verify File Freshness

Read key files from the merged commit to verify they match expectations -- NOT from the bare repo filesystem which may contain stale content.

For each file changed in the PR:

```bash
gh pr diff <number> --name-only
```

**Fetch first.** The merge commit was created on the remote; nothing pulls it into a
local worktree as a side effect of the merge, so run `git fetch origin main` before the
first `git show`. Skipping this produces a false MISSING on every spot-checked file —
see the two-message table below, which is the tell.

Spot-check up to 5 files by reading from **the merge commit recorded in Phase 1** — not from the `main` ref:

```bash
git fetch origin main
git show <merge-commit-sha-from-phase-1>:<filepath>
```

**Read the failure message precisely — two of them are one word apart and mean opposite
things.** Measured against a real merge commit, with an all-zeros SHA as the control:

| message | what it actually means |
|---|---|
| `fatal: path 'X' does not exist in '<sha>'` | genuine answer: the file is NOT in that tree |
| `fatal: path 'X' exists on disk, but not in '<sha>'` | **git does not have that object** — it never read a tree |

The second is not a statement about the merge's contents. It is what git prints when the
commit is unknown to this repository, and it names the path anyway, so it reads exactly
like a content verdict. If Phase 4 reports files MISSING with that second wording, you
have an unfetched commit, not a bad merge — fetch and re-run before reporting anything.

**Query `actions/runs?head_sha=` with the FULL 40-char SHA, and refuse a verdict when `total_count` is below the
runs you expect.** A short SHA matches zero runs, and a poll that reports "0 pending" over an empty set reads as
`ALL_RUNS_COMPLETE` — a set must be proven non-empty before it can be reported drained. **Why:** PR #8135 — a
9-char `head_sha` returned `total_count:0` on the first tick and the Monitor declared all 15 post-merge runs
complete before any had started.

**Do NOT use `git show main:<path>` here.** `main` is a LOCAL ref and it lags: in a worktree or bare-repo layout nothing fast-forwards it as a side effect of the merge, so it routinely points at a commit from before this PR landed. Reading a file that this PR ADDED through a stale `main` returns `fatal: path ... does not exist`, and the phase whose entire job is answering *"did the merge land?"* then reports **MISSING** for a file that is present in the merge commit. The failure is silent and inverted — it manufactures a false alarm about the thing it is verifying, and it gets worse the busier the repo is.

`git rev-parse --short main` next to `git rev-parse --short origin/main` is the cheap tell when a result looks wrong. Prefer the merge SHA unconditionally: it is immutable, it is the exact tree that merged, and it cannot drift while the phase runs. `origin/main` is an acceptable second choice only immediately after a fetch, and even then a sibling merge can move it mid-phase.

Compare against expectations from the PR description and review. Flag if any file content seems stale or doesn't reflect the PR changes. **Why:** PRs #7240 and #7770 — a stale local `main` and an unfetched merge commit each made Phase 4 report the PR's own files MISSING, so the fetch and the message table above are both load-bearing ([history](./references/phase4-false-alarm-history.md)).

## Phase 5: Browser Verification (Conditional)

**Skip if:** The PR has no UI changes (no `.tsx`, `.css`, `.html` file and no content-policy file such as `lib/csp.ts` or `middleware.ts` in the diff).

**If UI changes exist:**

1. Start the dev server if not running (or use the production URL if available)
2. Use Playwright MCP to navigate to affected pages
3. Take screenshots of key states
4. Check browser console for errors (especially CSP violations)
5. Verify no broken resources or layout regressions

If Playwright MCP is unavailable, do NOT warn-and-skip — **fall through to the
committed harness path** (Phase 5.5 below), which drives the deployed app via the
chromium bundled in `@playwright/test` with no MCP-browser dependency. The
warn-and-skip punt is exactly what let the #5391/#5421/#5436 broken fixes pass
green. Record `Browser verification: DELEGATED-TO-LIVE-VERIFY` and proceed.

## Phase 5.5: Live Verification (path-triggered; BLOCKING in CI)

Verifies the **deployed artifact** for the PR classes where the mock-hermetic e2e
suite structurally lies (realtime / server-commit-timing / session-auth /
DOM-server-timing — the #5391→#5421→#5436 class). The harness
(`apps/web-platform/scripts/live-verify/run.ts`, #5452 / ADR-064) signs in as a
dedicated **synthetic prod principal** (never an operator/real-user session),
drives the deployed UI, and asserts a freshly-started conversation appears in the
Recent Conversations rail.

**Gate posture: BLOCKING, enforced in CI (#5463, PR #5576).** The authority is the `live-verify` job in `.github/workflows/web-platform-release.yml`: its "Enforce live-verify gate" step fails the release run when the emit step computes `BLOCK=1` (a `FAIL`, an empty result line, or `CANT-RUN:cannot-spend-violated`). `CANT-RUN:cannot-spend-unverified` (the I-cannot-spend check could not read its inputs) is annotated `::error` but BLOCK=0, because the throw before the browser launch already delivers the safety property. Re-derive gate state from that workflow, not from this prose. This skill's own harness run (below) is separate evidence for the report and does not decide the release; a boolean flip inside this skill is NOT the gate (the #4932 non-deterministic-blocking-gate class).

**What a PASS does and does not prove.** The harness refuses to run unless the synthetic principal holds no decryptable credential (ADR-064 `I-cannot-spend`, in `verifyPrincipal`, also under `--dry-run`). `RESULT: PASS` means ONE flow worked against the deployed app: a fresh conversation appeared in the Recent Conversations rail. It does not attest the real CONNECT path or Squid `%un` egress attribution (`I-egress-not-attested-by-gate`) and generates no Concierge traffic. **A green `live-verify` job is not a PASS:** SKIPPED and every environmental `CANT-RUN` leave it green, so only the `RESULT: PASS` line counts and anything else is UNVERIFIED. When a check needs traffic the gate cannot generate, do not ask the operator to start a session: record `Live verification: UNVERIFIED:<capability>` and reference #10460 / #10461 (see `flag-set-role` §"Verifying a flip"). The job runs after each successful deploy (`workflow_run`) but its harness step is diff-gated on `trigger-paths.txt`, and a flag flip is not a commit, so a flip starts nothing; the flip and rollback stay operator-typed (ADR-249).

**1. Path trigger (FR7).** The trigger set is the committed source-of-truth
`apps/web-platform/scripts/live-verify/trigger-paths.txt` (not SKILL.md prose).
Reuse Phase 4's changed-file list and match:

```bash
changed=$(gh pr diff <number> --name-only)
patterns=$(grep -vE '^[[:space:]]*#|^[[:space:]]*$' \
  apps/web-platform/scripts/live-verify/trigger-paths.txt)
if printf '%s\n' "$changed" | grep -qE -f <(printf '%s\n' "$patterns"); then
  TRIGGERED=1
else
  TRIGGERED=0   # pure logic/docs/copy/config → skip (fail-open; the drift
                # canary test guards against an un-listed new realtime dir)
fi
```

If `TRIGGERED=0`: record `Live verification: SKIPPED (no triggering paths)` and
continue to Phase 6.

**2. Run the harness.** The harness needs Doppler `prd` secrets
(`LIVE_VERIFY_USER_PASSWORD`, `LIVE_VERIFY_EXPECTED_UID/REF`, the Supabase
anon-key, `PRODUCTION_URL`). It is service-role-free (AC2b) and message-minimal
(I-action-send-free). Run from the app dir under `prd`:

```bash
cd apps/web-platform && \
  bash ../../scripts/lib/doppler-read.sh run soleur prd bun run scripts/live-verify/run.ts \
  2>&1 | grep -E '^RESULT: '
```

**Runner browser (#5485).** If this host's OS does not support the bundled
`@playwright/test` chromium (`chromium.launch()` → `CANT-RUN:browser-launch:…`),
prepend a system-browser override — `LIVE_VERIFY_BROWSER_CHANNEL=chrome` (or
`LIVE_VERIFY_BROWSER_PATH=/path/to/chrome`) — to the `doppler-read.sh run` line. Unset on
ubuntu-latest (bundled chromium works); see ADR-064 §"Runner browser + cookie
shape". The blocking substrate is the GitHub Actions job (#5463 item 3), not this
override.

The harness emits exactly one structured line: `RESULT: PASS`,
`RESULT: FAIL — <redacted detail>`, or `RESULT: CANT-RUN:<reason>`. Empty output
is treated as `CANT-RUN:no-result-line` (fail-closed semantics for the result
*recording*; CI independently blocks on a missing result line). If the harness
cannot bootstrap (synthetic principal not yet seeded — see
`apps/web-platform/scripts/bootstrap-live-verify.sh`), expect `CANT-RUN:CONFIG:…`.

**3. Record + surface the tri-state.** Always surface the result; never silently
drop it:

- `PASS` → record `Live verification: PASS`.
- `FAIL` → record `Live verification: FAIL — <detail>` and **surface prominently**
  (this is the regression the gate exists to catch). The CI job has already
  blocked the release run on a FAIL; report what it concluded.
- `UNVERIFIED:<capability>` is not a harness result: record it when a check needs traffic the
  gate cannot generate, or when CI's verdict is SKIPPED or a `CANT-RUN` (see the PASS caveat
  above). It reuses #10460 / #10461; a failed LOCAL harness run below still files its own issue.
- `CANT-RUN:<reason>` → record `Live verification: CANT-RUN:<reason>` and
  **auto-file a tracking issue** (`wg-when-deferring-a-capability-create-a`):

```bash
gh issue create --label type/chore \
  --title "live-verify CANT-RUN: <reason> (PR #<number>)" \
  --body "deferred-automation backlog item; the live-verify harness could not complete.
reason: <reason>
re-evaluate when: synthetic principal seeded / deploy URL reachable / teardown invariant restored.
Tracks the live-verify gate (blocking in CI since #5463)."
```

A `CANT-RUN:CANT-TEARDOWN-has-action-sends` reason is an invariant breach (the
synthetic principal acquired a WORM `action_sends` row) — escalate it, do NOT
reap-next-run.

## Phase 5.6: Registry-host delivery verdict (path-triggered, REPORT-ONLY)

When the merged diff touched any of the dispatcher's watched paths (its `on.push.paths`):
`apps/web-platform/infra/cloud-init-registry.yml`, `apps/web-platform/infra/zot-registry.tf`,
`apps/web-platform/infra/variables.tf` or `.github/workflows/registry-host-replace-dispatch.yml`, the merge fired the
registry-host-replace dispatcher (#7555, #8279), and its verdict is the delivery's
own record — read it rather than inferring delivery from a green merge:

```bash
run=$(gh run list --workflow=registry-host-replace-dispatch.yml --branch main --limit 1 \
  --json databaseId,conclusion --jq '.[0] | "\(.databaseId) \(.conclusion)"')
gh run view "${run%% *}" --log | grep -E 'Z (range|prs|summary|targets)=|Z Nothing since the watermark'
gh api --paginate --slurp "repos/jikig-ai/soleur/issues/<number>/comments?per_page=100" \
  | jq -r '[.[][] | select(.body | test("<!-- registry-delivery run=[0-9]+ kind="))] | last | .body // "no verdict"'
```

`deliver=false` (a registration-only or comment-only push) and a green run with no verdict is
the expected case. Any `kind=` other than none is reported verbatim with the runbook's next
action (`knowledge-base/engineering/operations/runbooks/registry-host-replace-dispatch.md`).

## Phase 5.7: Sole-copy protection read-back (path-triggered, REPORT-ONLY)

When the merged PR touched `apps/web-platform/infra/inngest-redis-luks.tf` (`gh pr diff <number> --name-only`), the merge's
per-merge apply is what delivers the Hetzner delete protection on the Inngest sole-copy volume (#9879, ADR-282), so a green
merge proves nothing about it. Otherwise record `Sole-copy read-back: SKIPPED (no triggering paths)` and continue.

1. **Derive the expected word** (never hard-code it): `git fetch origin main`, then
   `git show <merge-sha>:apps/web-platform/infra/inngest-redis-luks.tf` and read `delete_protection` on
   `hcloud_volume.inngest_redis_luks`. `true` expects `protected`, `false` expects `not-protected`. The sanctioned lift PR
   (runbook break-glass step 1, deliberate unprotect step 1) expects `not-protected` and is NOT a failure. Report a
   mismatch only.
2. **Find the merge-SHA run and wait for it:**
   `gh run list --workflow apply-web-platform-infra.yml --commit <merge-sha> --limit 5 --json databaseId,status,conclusion`. An empty
   list right after the merge is retried (every 30 s, up to 10 min), not read as "no run". Watch the id under Monitor
   (`gh run watch <id>`; never `run_in_background` polling) in two stages, because the queue wait and the run add up.
   While its status is `queued`, `pending` or `waiting` it is behind the `terraform-apply-web-platform-host` concurrency
   group: keep watching, with no cap beyond GitHub's own queue limit; if the wait is long, report which run holds the
   group (`gh run list --status in_progress --limit 20 --json databaseId,workflowName,createdAt`; other workflows share
   it). Once it is `in_progress`, bound the run at about 72 min from its start (job `timeout-minutes` 61 + notify 5 +
   margin). This is the one statement of this watch bound; runbooks point here. `success` is read back. `cancelled`, `timed_out`, `startup_failure`, `skipped`,
   `failure` or no run within the bound mean **not delivered or superseded**: read back anyway (a merge-SHA run can be
   `cancelled` by the shared concurrency group and still have delivered); the read-back is the arbiter.
3. **Run the read-back** from runbook `knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md` §5c
   (read-only, token on stdin, one word). Run exactly the pinned command block of that section (the volume-106903269
   read-back), copied from the runbook itself — it is the single source of truth for the byte-pinned line
   (sole-copy-drift-check N3b), never re-typed or re-wrapped here.

4. **Route on the word, compared with the expected one.** `protected` / `not-protected` equal to the expected word passes;
   a mismatch is red. `volume-gone` (HTTP 404) is not a read problem, nor proof of a loss: a token from
   another Hetzner project also gets 404. Report it, then run the read-only server-name listing under
   `orphan_sweep_project_identity_unproven` in the 8209 runbook named below: unknown names mean a wrong-project token
   (re-mint it, step O5); only matching names route to the runbook's "After a total loss". `read-failed` (a 401 or other HTTP error, network error, non-JSON or missing field) and a
   **missing word** (nothing printed: `doppler` absent or unauthenticated, an early error) mean the read
   did not happen: report them, never dispatch on them. Proxy-only egress also reads `read-failed` (it bypasses
   proxies): report no direct egress; never retry, drop `--noproxy`/`--disable` or add a proxy. `missing-token` means `HCLOUD_TOKEN_READONLY` is absent from
   `prd_terraform`; minting it is operator step O5 in `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`.
   Report `missing-token` and file an issue (the idiom of Phase 5.5, with the same label and the repo milestone):

```bash
gh issue create --label type/chore --milestone "Post-MVP / Later" \
  --title "sole-copy read-back missing-token: mint HCLOUD_TOKEN_READONLY (PR #<number>)" \
  --body "Post-merge read-back of the Inngest sole-copy volume could not run: HCLOUD_TOKEN_READONLY is absent from Doppler prd_terraform (operator step O5, infra-credential-tiers-8209.md). Until it is minted the delete protection on the only copy of the user queue and run state cannot be verified after a merge. Re-evaluate when O5 is done."
```

5. **`not-protected` when `protected` was expected: report, recommend, wait.** Name the exact command and ask the owner for an
   explicit per-command go-ahead naming it; a menu answer is not one (`hr-menu-option-ack-not-prod-write-auth`). Never
   dispatch it on your own. It applies the **whole per-merge plan**, not only the protection:
   `gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=manual-rerun -f reason='deliver sole-copy protection'`.
   After a go-ahead and the dispatch: note the newest run id first, then
   `gh run list --workflow apply-web-platform-infra.yml --event workflow_dispatch --limit 1 --json databaseId,status`
   (an empty or unchanged id is stale: retry), watch it under Monitor as in step 2 (no cap while it is queued; about 72 min from its start once `in_progress`), then read back again.
   `success` is read back; `cancelled`, `timed_out`, `startup_failure`, `skipped` or no run within the bound mean not
   delivered or superseded: read back anyway, and if it is still `not-protected` recommend the dispatch again (go-ahead).
6. **On a `protected` read-back that matches the expected word, and only while ADR-282's status is still `adopting`, file ONE tracking issue** so the status flip does not depend
   on memory (skip if one is already open: `gh issue list --state open --limit 20 --search "flip ADR-282" --json number`):

```bash
gh issue create --label type/chore --milestone "Post-MVP / Later" \
  --title "chore: flip ADR-282 adopting to accepted (and the sister records)" \
  --body "The Inngest sole-copy delete protection was read back as protected after PR #<number>. ADR-282, runbook inngest-luks-cutover-6894.md section 5c, the ADR-119, ADR-142 and ADR-263 addenda, the C4 model, the Art. 30 register, compliance-posture and the encryption-posture ledger still say adopting, so a reader treats a verified protection on user data as a plan. Flip them to accepted in one follow-up PR."
```

A failed or unrun read-back is a **red post-merge status**: report it verbatim as `Sole-copy read-back: <word>` in the Phase 6
comment and the Phase 7 summary. It does not itself block "done" (report-only, like Phase 5.6; Phase 5.5 is blocking in CI).

## Phase 5.8: KB archival read-back (REPORT-ONLY)

The ship-side archival gate (`ship` Phase 6.45 + the `ship-kb-archive-gate.sh` PreToolUse hook) only sees merges that pass through
the agent's own `gh pr merge` — UI merges, `gh api` merges, and queue merges from other harnesses bypass it. This phase is the
catch-net: read the merge's landed diff and report any KB artifact it left at a LIVE path.

For the merge commit recorded in Phase 1, diff the whole merge range against `origin/main`'s merge-base — `<merge-sha>^..<sha>`
only covers squash and first-parent merge shapes; a `--rebase`-shape merge lands N commits and a single-parent diff misses the
earlier ones. `git fetch origin main` first, so the worktree holds both endpoints:

```bash
git fetch origin main
git diff --name-status --diff-filter=AMRCT \
  "$(git merge-base origin/main <merge-sha>)" "<merge-sha>" -- \
  knowledge-base/project/specs knowledge-base/project/plans knowledge-base/project/brainstorms
```

If `git merge-base` returns empty (shallow clone), diff `origin/main^..<merge-sha>` instead and report that fallback in the
status line. Only `<root>/archive/` rows are compliant — a path under `specs/<live-dir>/archive/` is still inside a live spec
dir. `R`/`C` rows are judged on the destination: `git mv specs/archive/x specs/y` lands a live path. Every remaining
`A`/`M`/`R`/`C`/`T` row is an artifact the merge landed live. Report the surviving rows **verbatim** as a **red post-merge
status** — `KB archival read-back: <verbatim rows, or "clean">` — in the Phase 6 issue comment AND the Phase 7 summary.

**Remediation is per-row `git mv`, not `archive-kb.sh`:** the archiver's three discovery axes (slug glob, branch-diff, untracked
`??`) cannot reach a spec dir that a leaked merge already committed — on a fresh branch all three return empty and the script
exits `No artifacts found`, which reads as clean. On a NEW branch from `origin/main`, for each reported row:

```bash
git mv <row-path> knowledge-base/project/<root>/archive/$(date +%Y%m%d-%H%M%S)-<name> \
  && git commit -m "chore(kb): archive leaked artifacts from <pr>"
```

then open a follow-up PR — archival cannot ride a PR that already merged. **M-row caveat:** an `M` on `specs/<dir>/` can be a
drive-by edit to a SIBLING feature's in-flight spec — verify the dir belongs to the merged feature first; if not, revert the
edit (`git checkout origin/main -- <path>` then commit) rather than `git mv`-ing another feature's dir. Like Phases 5.6/5.7
it never blocks the "done" verdict; the signal is for immediate operator attention, not rollback.

## Phase 5.85: Plan agent-run post-merge steps

Run the merged plan's `### Post-merge (agent-run, ...)` steps now, from a detached worktree of the merge commit (a full tree:
scripts resolve sibling skills by relative path). Never use the PR worktree: it holds the branch tip, and session-start cleanup
reaps it. [plan-agent-steps.sh](./scripts/plan-agent-steps.sh) `--run` finds the plan the merge added (else the one whose
frontmatter `branch:` is `<branch>`), classifies every step, and only then execs each allowed one as an argv array (no shell,
nothing expanded) with `HEADLESS_MODE=true` and stdin from /dev/null. It prints `no plan found`, `many: <paths>` or
`plan=<path>` then `none`, `none (prose steps: run by hand)`, or per step `step=<n> run <cmd>`, its output prefixed `  | `, <!-- markdownlint-disable-line MD038 -->
and `step=<n> rc=<rc>`, or `step=<n> skipped=<why> <cmd>`; then `ran=<k> failed=<f> skipped=<s>`. It exits non-zero, having
run nothing, on a classifier error. The classifier is the installed one, run inside the merge tree; the plan and the steps come from that tree.
Run this once:

```bash
(
  start="$PWD"; d="$(mktemp -d "${TMPDIR:-/var/tmp}/pm-XXXXXX")" || { echo "classifier-error: mktemp failed"; exit 1; }
  wt="$d/steps"; trap 'cd "$start"; git worktree remove --force "$wt" 2>/dev/null; rm -rf "$d"' EXIT
  git worktree add --detach --quiet "$wt" <merge-sha> || { echo "classifier-error: worktree add failed"; exit 1; }
  cd "$wt" || exit 1
  bash "${CLAUDE_PLUGIN_ROOT}/skills/postmerge/scripts/plan-agent-steps.sh" --merge-sha <merge-sha> --pr <number> --branch <branch> --run \
    || echo "classifier-error"
)
```

Never retype a step, run a `skipped=` line by hand, or run the block twice. `classifier-error` is a blocking
failure; so is each step with a non-zero rc: add it to Phase 5.9 `blocking_failures` (`status` becomes `fail`). A skip is
not blocking but is never silently dropped: list each skipped step with its command and reason on the Phase 7 `Not run:`
line, for the plan's owner. `many: <paths>`, `no plan found` and `none (prose steps: run by hand)` are not blocking and run
nothing: headless, list them (the paths, or the prose section) on that report line; never guess a plan or run prose.
**Deferral** is allowed only with a resume line naming a runnable full-tree location, verbatim:
"create a detached worktree of origin/main and run from it; never extract single files, because scripts resolve sibling skills by relative path".
Scope: only plans with a `### Post-merge (agent-run, ...)` heading and one runnable, self-contained command per fence line
are run; scripts opt in with a `# postmerge-safe` header line plus a `SUBCOMMANDS` entry in the classifier (`--census` lists
the marked set).

## Phase 5.9: Machine-readable verification artifact (BLOCKING for orchestrated children)

Before the Phase 6 issue comment, write the postmerge result as atomic JSON. If `.soleur/orchestrated-child.json` exists in the child worktree, read `orchestrator_postmerge_path` from it and write exactly there. Otherwise write `.soleur/postmerge/pr-<number>-verification.json` in the current worktree. Create the parent directory first, write to a sibling temporary file, then rename. Never include secrets, signed URLs, bearer tokens, or raw transcripts.

Required schema:

```json
{
  "schema_version": 1,
  "pr": 123,
  "branch": "feat-example",
  "merge_commit": "40-hex-sha",
  "status": "pass",
  "ci_on_main": "pass",
  "production_health": "pass|skipped|not-applicable|failed|cant-run|unverified",
  "live_verification": "pass|skipped|not-applicable|failed|cant-run|unverified",
  "verified_at": "RFC3339 timestamp",
  "blocking_failures": [],
  "changed_paths": ["path/in/the/final/merged/diff"]
}
```

`changed_paths` is the complete final merged diff path list used by the orchestrator parent to re-check scope containment; an empty array is valid only for a truly empty merged diff. The artifact schema is closed to the keys shown above, and `verified_at` must be at or after the independently observed merge timestamp. `status` is `pass` only when `ci_on_main` is `pass` and every other blocking verification needed for this PR passed or was explicitly inapplicable; otherwise it is `fail`. Honest negative verification states (`failed`, `cant-run`, `unverified`) must be preserved verbatim rather than rewritten as malformed evidence. `live_verification: "skipped"` is acceptable only under the same conditions that permit the prose summary to print SKIPPED. Malformed, missing, or secret-bearing artifact content is a verification failure. For an orchestrated child this artifact is part of the parent merge gate: issue closure, the prose Phase 6 comment, and the Phase 7 summary do not substitute for it.

## Phase 6: Update Issue and Compound

If the PR body contained `Closes #N`, update the linked issue with verification results:

```bash
gh issue comment <issue-number> --body "Post-merge verification complete for PR #<pr-number>.

- CI on main: PASSED
- Production health: <PASSED/SKIPPED/FAILED>
- Sentry monitors: <HEALTHY/WARNING/SKIPPED>
- Sentry error-count delta: <AUTO-RESOLVED/STOPPED/STILL-FIRING/SKIPPED>
- Alert-channel sweep: <clean/verbatim rows/SKIPPED> (advisory, #10390)
- Inngest liveness: <verbatim inngest-open-incidents.sh lines> (advisory, #6374)
- File freshness: <PASSED/N files checked>
- Browser verification: <PASSED/SKIPPED/UNVERIFIED:reason/DELEGATED-TO-LIVE-VERIFY>
- Live verification: <PASS/FAIL/CANT-RUN:reason/SKIPPED/UNVERIFIED:capability> (blocking in CI, #5463)
- Sole-copy read-back: <protected/not-protected/volume-gone/read-failed/missing-token/no word/SKIPPED> (report-only, #9879)
- KB archival read-back: <clean/verbatim rows> (report-only)
- Plan agent-run post-merge steps: <as in Phase 7>; Not run: <as in Phase 7>
- Verification artifact: <absolute-path> (status=<pass/fail>)
"
```

Run compound to capture any learnings from the merge:

```
skill: soleur:compound
```

## Phase 7: Report

Print a summary:

```text
postmerge verification complete!

PR: #<number>
Merge commit: <sha>
CI on main: PASSED
Production health: <PASSED/SKIPPED/FAILED>
Sentry monitors: <HEALTHY/WARNING/SKIPPED>
Sentry error-count delta: <AUTO-RESOLVED/STOPPED/STILL-FIRING/SKIPPED>
Alert-channel sweep: <clean/verbatim rows/SKIPPED> (advisory, #10390)
Inngest liveness: <verbatim inngest-open-incidents.sh lines> (advisory, #6374)
File freshness: <N files verified>
Browser verification: <PASSED/SKIPPED/UNVERIFIED:reason/DELEGATED-TO-LIVE-VERIFY>
Live verification: <PASS/FAIL/CANT-RUN:reason/SKIPPED/UNVERIFIED:capability> (blocking in CI, #5463)
Sole-copy read-back: <protected/not-protected/volume-gone/read-failed/missing-token/no word/SKIPPED> (report-only, #9879)
KB archival read-back: <clean/verbatim rows> (report-only)
Plan agent-run post-merge steps: <ran=<k> failed=<f> skipped=<s> | none | none (prose steps: run by hand) | no plan found | many: <paths> | classifier-error>
Not run: <each `step=<n> skipped=<why> <cmd>` verbatim | the many: paths | the prose section's steps | none> (for the plan's owner)
Verification artifact: <absolute-path> (status=<pass/fail>)
Feature-tweet draft: <path + "flip publish_date + status: scheduled to publish" / CATCH-UP: run soleur:feature-tweet #N / NONE — ineligible>
```

Last, release the Phase 1 lease on the same key and clear the branch's session-hold record (the hold ends with the merge).
Both fail open: an unreleased lease expires on its own window, and `clear_hold` refuses unless the PR merged after the record, or closed after it with its head branch deleted from the remote.

```bash
BRANCH="<branch>"; LEASE_KEY="${BRANCH//\//-}"
bash "${CLAUDE_PLUGIN_ROOT}/scripts/lib/session-state.sh" release_lease "$LEASE_KEY" || true
bash "${CLAUDE_PLUGIN_ROOT}/scripts/lib/session-state.sh" clear_hold "$BRANCH" || true
```

## Graceful Degradation

When a prerequisite is missing, read
[references/graceful-degradation.md](./references/graceful-degradation.md) for the
per-prerequisite behaviour (skip / warn / poll).

## Notes

- Always read merged files out of git by **merge commit SHA** (`git show <merge-sha>:<path>`), never the local `main` ref — and `git fetch origin main` FIRST (the merge object may be absent locally, and git's `exists on disk, but not in <sha>` wording reads like a file verdict). See Phase 4 for the full doctrine.
- `gh run view <id> --log` echoes each `run:` step's script source as `ESC[36;1m` lines before its output, so a verdict grep also matches the script's own `echo "verdict=ok"`: pipe through `grep -vF '36;1m'` first. See `knowledge-base/project/learnings/2026-12-14-r2-p3-pilot-leak-free-mint-and-unmeasured-runbook-claims.md`.
- MCP tools resolve paths from the repo root. Use absolute paths when in a worktree.
- This skill is designed to run after `soleur:merge-pr` completes. It can also be invoked standalone with a PR number.
- **Sharp edge:** once the PR is MERGED its worktree is reapable, so run every Monitor and every `gh`/`git` command from the repo root (the parent of `git rev-parse --git-common-dir`), never `cd` into the worktree.
  On `CAUSE=gh_failed` or a vanished cwd, run `git worktree list` before treating the failure as transient.

## Production Debugging

- **A deploy-arm database step failing on an auth/connect timeout is a production database signal, not an isolated flake: read readiness before rerunning.** `/health` returns HTTP 200 `status: ok` whatever the database state (only `.supabase` flips to `error`), the Management API project `status` can read `ACTIVE_HEALTHY` while Postgres is down, and a rerun's `migrate` can go green through the pooler. Read `curl -sS <prod>/health | jq -r .supabase` and `GET /v1/projects/<ref>/health?services=db&services=auth&services=rest&services=pooler` first — the latter carries the account-level admin PAT, so call it the way [supabase-logs-query.sh](../../../../scripts/supabase-logs-query.sh) does (header on stdin via `--header @-`, `--disable --noproxy '*'`, under a Doppler env wrapper), never with the token in argv. **Why:** 2026-09-15 — prd Postgres was unreachable 89 min; a rerun looped on health verification and `/health` was read directly only ~16 min later (post-mortem `prd-supabase-database-unreachable-2026-09-15-postmortem.md`).
- For production debugging use Sentry API (`SENTRY_ISSUE_RO_TOKEN` in Doppler `prd`), Better Stack, or `/health` — never SSH for logs. SSH is for infra provisioning only. (ex-`cq-for-production-debugging-use`) To read a Sentry issue/event by id inline, use `bash "$(git rev-parse --show-toplevel)/scripts/lib/doppler-read.sh" run soleur prd scripts/sentry-issue.sh <id>` (runbook `knowledge-base/engineering/operations/runbooks/sentry-issue-read.md`); for host/app logs use [betterstack-query.sh](../../../../scripts/betterstack-query.sh) (runbook `betterstack-log-query.md`).
- For deploy webhook debugging, fetch `WEBHOOK_DEPLOY_SECRET`/`CF_ACCESS_CLIENT_ID`/`CF_ACCESS_CLIENT_SECRET` from the `soleur-deploy-channel` Doppler project (`prd` config — the deploy-channel carrier, not `soleur/prd`). GET `https://deploy.soleur.ai/hooks/deploy-status` with CF Access headers + HMAC-sha256 over empty body, all on curl's stdin config. Full runbook: [deploy-status-debugging.md](./references/deploy-status-debugging.md). (ex-`cq-deploy-webhook-observability-debug`)
- Doppler env values on prd are baked into the container at start via `--env-file` (cloud-init.yml). Flipping a flag in Doppler does NOT affect the running container — POST-X gates that depend on a freshly-flipped flag must redeploy the current image tag (POST to `/hooks/deploy`) between the flip and the verification smoke. Full context: [2026-05-19-doppler-env-hot-reload-limitation.md](../../../../knowledge-base/project/learnings/2026-05-19-doppler-env-hot-reload-limitation.md).
