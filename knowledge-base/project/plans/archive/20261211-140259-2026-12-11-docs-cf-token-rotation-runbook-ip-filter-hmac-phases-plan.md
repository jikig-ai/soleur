---
title: "docs(runbook): rotation token IP filter from api.cloudflare.com, vendor-attested old-pair evidence, exact HMAC three-phase procedure"
date: 2026-12-11
slug: cf-token-rotation-runbook-ip-filter-hmac-phases
branch: feat-one-shot-13971-rotation-runbook-hmac-phases
issue: 13971
closes: 13971
refs: 9294
type: docs
lane: cross-domain
---

# docs(runbook): rotation token IP filter, old-pair evidence, exact HMAC phases

Spec lacks a `lane:` (no brainstorm or spec ran on the one-shot path): defaulted to `cross-domain` (fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-11. **Halt gates:** 4.6 User-Brand Impact present (`aggregate pattern`); 4.7, 4.9, 4.10, 4.11, 4.13 skipped (pure docs, no UI, no store, no guard, no task); 4.8 PAT sweep no hits; 4.12 Scope Check present once unfenced. Cited rule id `hr-menu-option-ack-not-prod-write-auth` exists; PR #13382 (merged, gapless deploy credential rotation) confirmed via `gh pr view` and `git log` on `server.tf`.
**Review passes (sonnet):** security-sentinel (9 findings), spec-flow-analyzer (10 gaps). Applied: dangling-symlink and foreign-directory refusal, exclusive create, read-back before fingerprint, fail-closed git check, Phase 0 refuses when `_NEXT` exists or primaries differ, Phase 0 labeled `Operator-authorizes:`, probe loads `bearer-curl.sh` from `origin/main`, probe stderr kept, W=2 precondition and W=3 equal-primaries check, W authorization must quote `W=<n>`, delivery check as a union across runs with skipped/queued/no-run distinguished, complete freeze text, resume-by-observed-state table, corrected hand-rollback, probe outcome table, `--expires-at` read path for steps 6 and 7. Fingerprint: per the CTO fingerprint ruling in decision-challenges.md (keep it local when the old primary's entropy is unknown, which it is), the sha256 stays in `webhook-old.sha256` and is not posted on the epic.
All recipes re-run against stub `doppler`/`curl` after the changes: guards behave as listed in Test Scenarios, no value on recorded argv, `bash -n` clean on all fenced blocks.

## Overview

One file changes: `knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md`. Three edits, all ruled by the CTO agent on 2026-12-11 (binding, recorded in `knowledge-base/project/specs/feat-one-shot-13971-rotation-runbook-hmac-phases/decision-challenges.md`):

1. **Routine rotation step 1 and the `token-read-unreadable` refusal row (#13971).** The rotation token's client-IP allow-list comes from `api.cloudflare.com/cdn-cgi/trace` over both `-4` and `-6` (not `1.1.1.1`, which can see a different egress). `tokens/verify` does not enforce the filter; the step-2 dry run is the real check.
2. **Routine rotation steps 6 and 7.** When the old Access secret was not retained, name the accepted evidence that the old pair is denied and label it "vendor-attested, not independently probed". State that the client id counts as rotated.
3. **Section "Webhook HMAC secret (`WEBHOOK_DEPLOY_SECRET`) — three generations".** Rewrite as Phase 0 (retain), A, B, C with exact Doppler homes, exact commands, `Operator-authorizes:` labels, the freeze, and a runnable old-key probe built on `scripts/lib/bearer-curl.sh`.

Nothing else moves. No code, Terraform, workflow, census or ADR-241 edit. `webhook_secret_generation` stays `"0"`. No new `.sh` (a new script naming the webhook trio needs a census `@allow` first; fenced runbook blocks are not scanned: the census only scans `.md` under `knowledge-base/` when it starts with a shebang). Operator production acts (Doppler writes, Cloudflare calls, dispatches, `--apply`) are NOT performed by this task or by the PR it produces. PR body: `Ref #9294`, `Closes #13971` (epic #9294 stays open).

## Research Reconciliation — Spec vs. Codebase

| Brief claim | Reality (checked 2026-12-11 on this branch) | Plan response |
|---|---|---|
| "signed empty-body GET to `https://deploy.soleur.ai/hooks/deploy-status`" | `hooks.json.tmpl` hook `deploy-status`: `http-methods: ["GET"]`, `trigger-rule-mismatch-http-response-code: 403`, HMAC `payload-hmac-sha256` over the (empty) body in header `X-Signature-256`; `canary-status.yml` sends `sha256=<hex>` and expects 200. | Probe matches that shape exactly. |
| "`bc_hmac_sha256_hex KEYVAR`, `bc_curl`" | `bc_hmac_sha256_hex KEYVAR` takes the message on stdin, prints 64 hex or returns 1, refuses under `set -x` (rc 78). `bc_curl SCRIPT SPEC... -- CURL_ARGS...`, SPEC = `NAME:PREFIX:VAR`; rc 2 = value refused, 64 = bad call shape. `-X GET`, `-o`, `-w`, `--max-time` are accepted (canary-status.yml uses the same set). | Probe uses exactly these signatures; SCRIPT name `webhook-probe` matches `^[A-Za-z0-9._-]+$`. |
| "server.tf header comment on the 403 fall-through" | It is the comment on `local.hooks_json` (server.tf lines 1-7), not a file header: webhook v2.8.2 turns a top-level HMAC mismatch into a 500 `SignatureError`; a soft-failed arm inside `or` falls through to the configured 403. ADR-241 2026-12-02 entry says the same. | Runbook states 403 holds only because every hook keeps the HMAC arm inside `or` with `trigger-signature-soft-failures`; a 500 means the render left the `or`. |
| "both web-1 and web-2 must report delivered" | No single "delivered" flag exists. `apply-deploy-pipeline-fix.yml` plans `-target` on `deploy_pipeline_fix`, `infra_config_handler_bootstrap` (web-1) and `deploy_pipeline_fix_web2` (web-2); all three triggers carry `webhook_secret_generation=${local.webhook_secret_generation}` (pinned by `webhook-dual-secret-render.test.sh`). A prior run's log (run 48739038641) shows `terraform_data.deploy_pipeline_fix_web2 must be replaced` then `...: Creation complete after 1m51s`. | "Delivered" is defined as three `Creation complete` lines (a read-only `gh run view --log` grep that prints resource names only). |
| "Verify: old key 200 and new key 200" | `tunnel.tf`: `deploy.soleur.ai` ingress is `http://<web-1 private ip>:9000`, pinned origin-relative (ADR-114 I2). A probe through `deploy.soleur.ai` therefore reaches **web-1 only**, whichever connector answers. | Runbook says so: web-2 is evidenced by its `deploy_pipeline_fix_web2` delivery line and the Phase B release's peer verify, "not independently probed". Not silently claimed. |
| "403 expected for the old key" | Cloudflare Access also answers 403 for a bad Access pair, indistinguishable from the hook's 403. | The probe runs the new-key positive control with the same pair in the same invocation and refuses to call an old-key 403 proof unless the control is 200. |
| "`Operator-authorizes:` ... agent-runnable" | The `## Rotation Procedures` section is pinned by `apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh` (slug-citation check both ways, recipe markers, fixed phrases, no `-H Authorization`, no `printf ... \| grep -q`, line floor). The webhook section is outside that section. | Edits 1 and 2 are written to keep every pin; see Phase 4. |

## Research Insights

**Premise validation (Phase 0.6).** #13971 OPEN (title matches); #9294 OPEN. Collision pre-check: PR #13973 is this branch's own draft PR (touches no files yet); PR #13972 (`chore-9294-redate-argv-bearer-fuse`) edits `ADR-241-*.md` and `tests/scripts/trio-baseline.tsv` only, no overlap with the runbook. Cited paths exist on this branch: `scripts/lib/bearer-curl.sh`, `apps/web-platform/infra/{hooks.json.tmpl,server.tf,variables.tf,tunnel.tf}`, `.github/workflows/{canary-status,apply-deploy-pipeline-fix}.yml`, `.github/actions/infra-credentials/action.yml`. ADR corpus: ADR-241 (2026-12-02 entry) records the empty-next render and the fresh-host freeze; no ADR rejects retaining the old secret in a 0600 file. Proposed mechanism "retain the old value locally" is not in any rejected-alternatives table.

**Property List (Phase 0.6b).** P1: an operator-minted rotation token's IP filter admits the host that runs the script. P2: an operator can tell an IP-filter mismatch from other `token-read-unreadable` causes. P3: the evidence that the old Access pair is denied is stated, bounded and labelled. P4: "all three rotated" is decidable (client id question). P5: each webhook phase can be run from the runbook alone, with no value on argv or in output. P6: the old HMAC can be shown to be rejected (403) with a control proving the 403 is the hook's. P7: authorization is explicit per production write.

**Cut List.** No new script (census `@allow` cost; recipes live in the runbook like the existing copy/restore/compare recipes). No test changes (the pinned test scopes `## Rotation Procedures`; webhook recipes are verified by a throwaway stub run, not a committed suite). No ADR/census edits (ruled). No Terraform generation bump (ruled: stays `"0"`). No `/refresh` or Doppler-webhook claims added.

**Learnings applied** (learnings-researcher, sonnet): `hr-menu-option-ack-not-prod-write-auth` (labels); `bearer-curl.sh` credentials ride `--config -`, refuse under `set -x`, so recipes start `set +x`; the compare/copy recipe style (subshell, `set +x`, `set -o pipefail`, value via pipe, `>/dev/null 2>&1`, `timeout 60`); a 202/"no changes" is not proof (verification names an observable that fails loudly); an account-owned token is unknown to the user-scoped `tokens/verify` (so the runbook says "`tokens/verify` (either endpoint)" and does not name one). No learning exists for the IP filter or `cdn-cgi/trace`: those claims are stated as measured on 2026-12-11 (#13971 body), not as prior art.

**Measured, not assumed (this planning session).** The five fenced recipes and the probe in this plan were run against stub `doppler`/`curl` binaries in a scratch directory: retain wrote a 0700 dir / 0600 file and refused a second run; stage wrote 64 chars; stage refused an existing `_NEXT`; promote W=3-before-W=1 and W=3-before-W=2 refused, W=1,2,3 converged (primary equal in both projects, NEXT equal the retained value), a repeated W=1 refused; compare printed `equal`; the probe printed `new_key_http=200 old_key_http=403` for phase C; the stub's recorded argv contained no key, id or secret. `shellcheck` reports only SC1091/SC2015/SC2034 notes (the probe's variables are read by the sourced library).

## User-Brand Impact

- **If this lands broken, the user experiences:** a rotation run from a wrong runbook leaves the deploy channel returning 403 to every release and canary until repaired (deploys stall; no data is lost).
- **If this leaks, the user's workflow is exposed via:** a runbook that tells an operator or agent to print or pass a webhook secret on argv would expose the key that can replace `ci-deploy.sh` on web-1; every block here keeps values in variables and pipes only.
- **At rest:** from Phase 0 to Phase C the old primary sits in plaintext in `~/.local/state/soleur-rotation-9294/webhook-old` (0700 directory, 0600 file, outside every worktree; the runbook says to exclude it from backups and that `shred` is best effort on copy-on-write filesystems and SSDs).
- **Stalled Phase C:** while the probe prints old 200 the old key stays accepted and the freeze stays on; the runbook requires the state and a new deadline on #9294 if it does not clear within one working day.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** the doc cannot itself touch production and every production act stays owner-authorized per command; a wrong step fails closed (shape gate, dual-arm render, positive control) rather than exposing one user. Not `single-user incident`, so no CPO sign-off frontmatter.

## Architecture Decision (ADR/C4)

None: no architectural decision is made or changed (ADR-241 untouched by ruling; the three-phase mechanism is already ADR-241's 2026-12-02 entry). C4 impact: none (no actor, system, store or access relationship added; `c4-count-parity` unaffected by a docs-only runbook edit).

## Implementation Phases

All edits are to the one runbook, via Edit tool, each followed by a re-read. Draft text below is the intended final wording; the implementer may tighten prose but must keep every quoted token (they are the Acceptance Criteria anchors).

### Phase 1 — Step 1 IP allow-list and the refusal row (#13971)

In routine step 1 the text already says "an `expires_on` about 2 hours out and a client-IP restriction;". Change that phrase to "... and a client-IP restriction derived as below;" and append this indented paragraph at the end of step 1, after "...(`reason=ambient-token-present`)." (keep it inside the list item and start no line with a digit and a dot: the pinned test cuts step 3 at the next numbered line):

```markdown
   **Client-IP restriction (#13971).** Allow the addresses `api.cloudflare.com` itself sees for the host that will run the script,
   not what `https://1.1.1.1/cdn-cgi/trace` reports: they can differ (measured 2026-12-11: `1.1.1.1` showed one IPv4 egress,
   `api.cloudflare.com` another, and curl's default route was IPv6). **Agent-runnable (read-only)**, two unauthenticated GETs that
   print an address and no secret: `curl -4 -s https://api.cloudflare.com/cdn-cgi/trace` and `curl -6 -s https://api.cloudflare.com/cdn-cgi/trace`.
   Allow the `ip=` value of each: the IPv4 address as it is, the IPv6 address as its `/64`. If a command fails because the host has no
   route in that family there is nothing to allow for it. `tokens/verify` does not enforce the IP filter, so a `success:true` there
   does not prove the filter admits this host. The step-2 dry run is the real check: `reason=token-read-unreadable` with `http=401`
   right after staging most likely means an IP-filter mismatch (re-derive both addresses, mint again with the corrected filter,
   restage).
```

Refusal table row, replace the `token-read-unreadable` row with:

```markdown
| `token-read-unreadable` | The rotation token could not read the deploy token (expired, deleted, wrong scope or IP); restage it. Right after staging, `http=401` most likely means the token's client-IP filter does not admit this host: re-derive it from `api.cloudflare.com/cdn-cgi/trace` over both `-4` and `-6` (step 1). `tokens/verify` cannot show this. |
```

Pin check: only `reason=token-read-unreadable` is cited (emitted by the script at `cf-access-deploy-token-mint.sh` line ~257, which also prints `http=`); `http=401` is not in the pinned slug families (`reason|cause|verdict|hazard|warn|note|occurred`).

### Phase 2 — Steps 6 and 7: evidence when the old secret was not retained

Replace the last sentence of step 6 (from "The procedure does not retain the old secret..." to the end of the item) with:

```markdown
   **Evidence that the old Access pair is denied.** The procedure does not retain the old secret, so a direct "old pair gets HTTP 403"
   probe exists only if the owner chose to keep it in a 0600 file. When it was not retained, the accepted evidence is all three of:
   Cloudflare's `previous_client_secret_expires_at` has passed (read it from the `--expires-at` value passed to the step-3 `--apply`, recorded on #9294 at step 3: after step 5 revokes the rotation token there is no read path); both post-expiry canaries (step 7) pass, the `git-data-cutover.yml`
   redeploy for holder `soleur-infra-privileged` and `canary-status.yml` for holder `soleur-deploy-channel`; and the step-5 check
   shows the rotation token absent. Label this **vendor-attested, not independently probed**: Cloudflare says the old secret expired,
   and nothing here sent it. **The client id counts as rotated.** `/rotate` keeps the token id and the client id by design and
   rotates only the client secret, so for the epic #9294 acceptance "all three are rotated" the client id counts as rotated. Flip
   condition: a finding that the client id itself leaked as a secret. The recourse is then `--revoke-previous-now` (the leaked-secret
   procedure) or, when the id must change, the [id swap](#fallback-new-token-id-two-pr-swap).
```

Step 7 keeps its text and gains one closing sentence: "A pass of both, together with the three items of step 6, is the vendor-attested evidence recorded on #9294."

Pin check: keep the literal `**Post-expiry canary.**` heading text; keep "no positive control" (it lives in step 3, untouched); no new slug-family tokens (`--revoke-previous-now` is a flag, not `key=`).

### Phase 3 — Rewrite the webhook section

Replace the whole section "## Webhook HMAC secret (`WEBHOOK_DEPLOY_SECRET`) — three generations" (heading text unchanged: other text links to it by name) with the following. The fenced bash blocks below were run against stub `doppler`/`curl` binaries (see Research Insights) and are the exact text to paste.

````markdown
## Webhook HMAC secret (`WEBHOOK_DEPLOY_SECRET`) — three generations

The deploy webhook signs requests with a separate secret from the Access pair above, and its delivery to the hosts works differently. Since #13382 the delivery triggers in `apps/web-platform/infra/server.tf` hash only credential-free renders and the committed `webhook_secret_generation` literal. **Changing `WEBHOOK_DEPLOY_SECRET` or `WEBHOOK_DEPLOY_SECRET_NEXT` in Doppler on its own changes nothing on the hosts.** Every change to either value needs a `webhook_secret_generation` bump in the same PR, or the apply reports no changes and the hosts keep the old rules.

Never swap the primary in one step. Signers would move to the new value while the hosts still accept only the old one, so every hook would return 403, including the fix-up push to web-1. Rotate in three phases after a Phase 0, each phase one PR that bumps the generation by one (`"0"` to `"1"` to `"2"` to `"3"`). Phase A needs no code change: the dual-secret render and the generation literal are already on `main`.

**Where each name lives.** Both values are 32 to 128 characters of `[A-Za-z0-9._~+/=-]` (`openssl rand -hex 32` gives 64) and `_NEXT` must differ from the primary; `server.tf` fails an apply that breaks either rule, without printing the value.

| Name | Doppler config | Read by |
|---|---|---|
| `WEBHOOK_DEPLOY_SECRET` (primary) | `soleur-deploy-channel/prd` and `soleur-infra-privileged/prd` | signers (the Tier-B workflows, through the narrow loader) and Terraform (`TF_VAR_webhook_deploy_secret`) |
| `WEBHOOK_DEPLOY_SECRET_NEXT` | `soleur-infra-privileged/prd` only | Terraform only: the infra-credentials loader exports it as `TF_VAR_webhook_deploy_secret_next`. Nothing in `soleur-deploy-channel` reads it. Never write it to `soleur/prd_terraform` or any other `soleur/*` config: the [names-only absence check](#names-only-absence-check-13587) flags it. |

**Labels.** `Operator-authorizes:` marks every Doppler write, every merge of a generation-bump PR and every workflow dispatch: an agent runs it only after the owner's typed go names the exact command (a menu answer is not authorization). **Agent-runnable (read-only)** marks reads and probes. No value is ever printed or put on a command line.

**Freeze, Phase 0 to Phase C.** No merge to `main` that touches `apps/web-platform/infra/**`, the `apply-deploy-pipeline-fix` path list or any release-triggering path, other than the rotation's own bump PRs, and no web-host creation or replace (a new host bakes the then-current primary from cloud-init and never receives `_NEXT`). Releases and the two apply workflows fire on every such push, so the freeze is a merge freeze. Before merging a generation-bump PR confirm no `web-platform-release`, `apply-web-platform-infra` or `apply-deploy-pipeline-fix` run is in progress or queued (`gh run list -w <workflow> -s in_progress`, then `-s queued`): they share a concurrency group and GitHub keeps one pending run per group, so a second queued push cancels the first. A release that lands before generation 3 is HMAC-safe (hosts accept both keys) but delays delivery; wait for it to finish. Never put `[skip-deploy-fix-apply]` in a bump PR's commits or body. Announce the freeze on #9294 at Phase 0 and lift it after Phase C. One operator at a time, and not alongside an Access-pair rotation.

> **Amendment (Ruled by CTO agent, 2026-12-11, supersedes the "post the sha256 on #9294" wording below and in the compare block):** the old primary's generation is not recorded anywhere, so its entropy is unknown and a public sha256 could be brute-forced offline. Phase 0 therefore writes the fingerprint to a second 0600 file beside the key (`$d/webhook-old.sha256`) and does NOT post it; the epic gets only the sentence "old primary retained, fingerprint kept locally". The compare block reads `want` from that local file instead of a pasted value. The runbook says in one sentence: post the full sha256 on the epic only when the primary is known to be machine-generated random of at least 32 bytes (as Phase A's `openssl rand -hex 32` value is); otherwise keep it local. The Phase 0 file deletion step deletes both files.

**Phase 0 (retain).** `Operator-authorizes:` (it copies the live primary to a local file; it is not a Doppler write, but it persists a production signing key, so an agent runs it only on the owner's go). Before the first Doppler write, keep the old primary: the Phase C probe needs it. The file lives in a 0700 directory under `~/.local/state`, outside every worktree and surviving reboots (never `/tmp`); the recipe refuses a symlinked or foreign directory, a directory inside a git work tree (or one git cannot classify), an existing file (a second run after Phase B would replace the old value with the new one), a rotation already started (`_NEXT` present) and two primaries that differ, creates the file exclusively, and reads it back before it prints the fingerprint. To use another directory, change `d` identically in the retain, compare, promote, probe and delete blocks (there is no override variable). Post only the printed `sha256=` line on #9294 (the brief requires the recorded fingerprint; a salted or local-only variant was considered and declined because the compare block must work from a fresh session) and write down the deadline by which the file is deleted. The file is a live signing key in plaintext until then: if the rotation is abandoned before Phase C, delete it at once with `shred -u` and say so on #9294.

```bash
(
  set +x
  set -o pipefail
  umask 077
  d="$HOME/.local/state/soleur-rotation-9294"   # to use another directory, change d identically in the retain, compare, promote, probe and delete blocks
  mkdir -p "$d" || { echo "retain: directory not creatable"; exit 1; }
  { [ ! -L "$d" ] && [ -O "$d" ]; } || { echo "retain: $d is a symlink or not yours"; exit 1; }
  chmod 700 "$d" || { echo "retain: chmod failed"; exit 1; }
  g="$(LC_ALL=C env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR git -C "$d" rev-parse --is-inside-work-tree 2>&1)"
  case "$g" in *"not a git repository"*) ;; *) echo "retain: $d is inside a git work tree, or git could not tell; choose a directory outside every worktree"; exit 1 ;; esac
  { [ ! -e "$d/webhook-old" ] && [ ! -L "$d/webhook-old" ]; } || { echo "retain: $d/webhook-old already exists; refusing to overwrite what may be the only copy of the old value"; exit 1; }
  names="$(timeout 60 doppler secrets --only-names --json -p soleur-infra-privileged -c prd 2>/dev/null | jq -r 'keys[]')" || { echo "retain: names unreadable"; exit 1; }
  ! grep -qx WEBHOOK_DEPLOY_SECRET_NEXT <<<"$names" || { echo "retain: WEBHOOK_DEPLOY_SECRET_NEXT exists, so a rotation has started; do not run Phase 0 now"; exit 1; }
  v="$(timeout 60 doppler secrets get WEBHOOK_DEPLOY_SECRET --plain --raw -p soleur-deploy-channel -c prd 2>/dev/null)" || { echo "retain: deploy-channel primary unreadable"; exit 1; }
  p="$(timeout 60 doppler secrets get WEBHOOK_DEPLOY_SECRET --plain --raw -p soleur-infra-privileged -c prd 2>/dev/null)" || { v=""; echo "retain: infra-privileged primary unreadable"; exit 1; }
  { [ -n "$v" ] && [ "$v" = "$p" ]; } || { v=""; p=""; echo "retain: the two primaries are empty or differ; resolve that before Phase 0"; exit 1; }
  p=""
  h="$(printf '%s' "$v" | sha256sum | cut -d' ' -f1)"
  ( set -o noclobber; printf '%s' "$v" >"$d/webhook-old" ) || { v=""; rm -f "$d/webhook-old"; echo "retain: write failed"; exit 1; }
  v=""
  [ "$(sha256sum <"$d/webhook-old" | cut -d' ' -f1)" = "$h" ] || { rm -f "$d/webhook-old"; echo "retain: read-back mismatch"; exit 1; }
  echo "retain: sha256=$h"
)
```

**Phase A (stage).** Hosts accept the old primary or the new value; signers still use the old one.

1. `Operator-authorizes:` write the new value to `WEBHOOK_DEPLOY_SECRET_NEXT` in `soleur-infra-privileged/prd` only. The recipe refuses when `_NEXT` already exists (a re-run would replace a value the hosts may already hold, or clobber the old value that W=3 parks there). The value is generated and piped on stdin (never argv; `printf '%s'` keeps a trailing newline out of the stored value, which the shape gate would reject):

```bash
(
  set +x
  set -o pipefail
  names="$(timeout 60 doppler secrets --only-names --json -p soleur-infra-privileged -c prd 2>/dev/null | jq -r 'keys[]')" || { echo "stage: names unreadable"; exit 1; }
  ! grep -qx WEBHOOK_DEPLOY_SECRET_NEXT <<<"$names" || { echo "stage: WEBHOOK_DEPLOY_SECRET_NEXT already exists; refusing to overwrite it (this rotation's own value: continue at step 2; otherwise see Resume by observed state)"; exit 1; }
  v="$(openssl rand -hex 32)" && [ "${#v}" -eq 64 ] || { echo "stage: could not generate a value"; exit 1; }
  printf '%s' "$v" | timeout 60 doppler secrets set WEBHOOK_DEPLOY_SECRET_NEXT --silent --no-interactive -p soleur-infra-privileged -c prd >/dev/null 2>&1 || { v=""; echo "stage: write failed"; exit 1; }
  v=""
  echo "stage: done"
)
```

2. `Operator-authorizes:` the PR that changes `webhook_secret_generation = "0"` to `"1"` in `apps/web-platform/infra/server.tf` (one line) and its merge. The merge triggers `apply-web-platform-infra` and `apply-deploy-pipeline-fix` (`server.tf` is in its `paths:`).
3. Both hosts must report delivered. **Agent-runnable (read-only):** find the push-triggered run (`gh run list -w apply-deploy-pipeline-fix.yml -b main -e push -L 5 --json databaseId,headSha,createdAt,conclusion`), confirm its `headSha` is the merge commit of the generation-bump PR (`gh pr view <n> --json mergeCommit --jq .mergeCommit.oid`; a run for any other commit is not evidence) and that it concluded `success`, then list the delivery lines from the repository root (they print resource names, never values; an unreplaced run-id placeholder makes `gh` fail and the block print nothing, which reads as "not delivered"). Wait for the run to be `completed` first (`gh run watch <id> --exit-status`). "Delivered" means each of the three resources has a `Creation complete` line in a successful run: web-1 is `deploy_pipeline_fix` and `infra_config_handler_bootstrap`, web-2 is `deploy_pipeline_fix_web2`. Take the union across the push run for the merge commit and any later re-dispatch (a re-dispatch after a partial failure only replaces what the failed run left tainted, and its `headSha` is whatever `main` is then); record which run id supplied each line. Three different states look alike and are not: an apply job `skipped` (the kill switch), a run still queued, and no push run at all for the merge SHA after about 5 minutes. Only the first and the last call for `Operator-authorizes:` a `workflow_dispatch` of `apply-deploy-pipeline-fix.yml` on `main`; a queued run is waited for. A web-1-updated, web-2-failed run is re-dispatched the same way before the next phase; the generation literal makes the push idempotent.

```bash
(
  set -o pipefail
  id="<the run id of the push-triggered apply-deploy-pipeline-fix run>"
  gh run view "$id" --log | grep -E 'terraform_data\.(deploy_pipeline_fix|infra_config_handler_bootstrap|deploy_pipeline_fix_web2): Creation complete' | sed -E 's/ \[id=.*//'
)
```

4. **Agent-runnable (read-only):** the probe below with `P=A`. Expect `new_key_http=200 old_key_http=200` (the new key is `_NEXT`, the old key is the live primary).

**Phase B (promote).** Signers move to the new value; hosts still accept both.

**Gate (hard stop).** Run no W write unless the Phase A delivery check printed three lines for the merge commit of the generation-"1" PR and the Phase A probe printed `probe: as expected` (`new_key_http=200 old_key_http=200`). W=1 moves the signers to the new value, so with hosts that do not yet accept `_NEXT` every signed request, including the push that would fix it, returns 403.

1. **Agent-runnable (read-only):** before any write, compare the recorded sha256 with the retained file and the live primary (both read into variables, never printed; an unreplaced placeholder makes it print `differ`). Expect `equal`. `differ` means the primary changed since Phase 0, or any W has already run (see Resume by observed state): do not continue until the table below names the state.

```bash
(
  set +x
  set -o pipefail
  want="<the sha256 recorded on #9294 in Phase 0>"
  f="$HOME/.local/state/soleur-rotation-9294/webhook-old"
  a="$(cat "$f" 2>/dev/null)"
  b="$(timeout 60 doppler secrets get WEBHOOK_DEPLOY_SECRET --plain --raw -p soleur-deploy-channel -c prd 2>/dev/null)" || b=""
  if [ -z "$a" ] || [ -z "$b" ]; then echo unreadable; exit 1; fi
  ha="$(printf '%s' "$a" | sha256sum | cut -d' ' -f1)"
  hb="$(printf '%s' "$b" | sha256sum | cut -d' ' -f1)"
  a=""; b=""
  if [ "$ha" = "$want" ] && [ "$hb" = "$want" ]; then echo equal; else echo differ; fi
)
```

2. `Operator-authorizes:` three writes, each its own owner-named command, in this order (set `W` to 1, then 2, then 3 in the block). The owner's go must quote the `W=<n>` line and its write; a go that names only "Phase B" or "the promote block" authorizes nothing. W=1 sets the primary in `soleur-deploy-channel/prd` to the new value (read from `_NEXT`); W=2 sets the primary in `soleur-infra-privileged/prd` to the same value; W=3 sets `WEBHOOK_DEPLOY_SECRET_NEXT` in `soleur-infra-privileged/prd` to the old value (from the retained file), and only there. The new value stays in `_NEXT` until W=3 and the old one stays in the retained file, so neither exists only in memory. The block refuses W=2 and W=3 until the deploy-channel primary has moved off the old value, refuses W=3 unless both primaries are the same new value, and refuses W=1 or W=2 after W=3. Run W=3 immediately after W=2: between them `_NEXT` equals the primary in `soleur-infra-privileged/prd`, and `server.tf` rejects any plan or apply in that gap. Open the generation-"2" PR only after W=3.

```bash
(
  set +x
  set -o pipefail
  W=1   # run this block three times, W=1 then W=2 then W=3, each as its own owner-named command
  f="$HOME/.local/state/soleur-rotation-9294/webhook-old"
  dget() { timeout 60 doppler secrets get "$1" --plain --raw -p "$2" -c prd 2>/dev/null; }
  old="$(cat "$f" 2>/dev/null)"
  [ -n "$old" ] || { echo "promote: retained old value unreadable or empty"; exit 1; }
  case "$W" in
    1) dp=soleur-deploy-channel dn=WEBHOOK_DEPLOY_SECRET ;;
    2) dp=soleur-infra-privileged dn=WEBHOOK_DEPLOY_SECRET ;;
    3) dp=soleur-infra-privileged dn=WEBHOOK_DEPLOY_SECRET_NEXT ;;
    *) echo "promote: W must be 1, 2 or 3"; exit 1 ;;
  esac
  if [ "$W" != 1 ]; then
    # W=2 and W=3 need W=1 done: the deploy-channel primary must already differ from the old value.
    cur="$(dget WEBHOOK_DEPLOY_SECRET soleur-deploy-channel)" || { old=""; echo "promote: deploy-channel primary unreadable"; exit 1; }
    { [ -n "$cur" ] && [ "$cur" != "$old" ]; } || { old=""; cur=""; echo "promote: the deploy-channel primary is still the old value (or unreadable); run W=1 first"; exit 1; }
  fi
  if [ "$W" = 3 ]; then
    # W=3 parks the OLD value in NEXT: both primaries must already be the same new value.
    ip="$(dget WEBHOOK_DEPLOY_SECRET soleur-infra-privileged)" || { old=""; cur=""; echo "promote: infra-privileged primary unreadable"; exit 1; }
    { [ -n "$ip" ] && [ "$ip" = "$cur" ]; } || { old=""; cur=""; ip=""; echo "promote: W=2 has not run, or the two primaries differ"; exit 1; }
    cur=""; ip=""; v="$old"
  else
    v="$(dget WEBHOOK_DEPLOY_SECRET_NEXT soleur-infra-privileged)" || { old=""; cur=""; echo "promote: NEXT unreadable"; exit 1; }
    { [ -n "$v" ] && [ "$v" != "$old" ]; } || { v=""; old=""; cur=""; echo "promote: NEXT is empty, or already the old value (W=3 has run: do not repeat W=1 or W=2)"; exit 1; }
  fi
  old=""; cur=""
  printf '%s' "$v" | timeout 60 doppler secrets set "$dn" --silent --no-interactive -p "$dp" -c prd >/dev/null 2>&1 || { v=""; echo "promote: write $W failed"; exit 1; }
  v=""
  echo "promote: write $W done"
)
```

3. `Operator-authorizes:` the PR that changes the generation to `"2"` and its merge; then repeat the Phase A delivery check (three lines).
4. `Operator-authorizes:` `gh workflow run canary-status.yml --ref main` once, and `gh run watch <id> --exit-status` it (find the run as in the removal procedure above). It signs with the new primary through Access and fails on any non-200.
5. `Operator-authorizes:` one release (the owner names it). It deploys web-1 and fans out to web-2, so it exercises both hosts with the new primary; read the release's own `Verify peer deploy completion` step. This is the only release the freeze allows.

**Resume by observed state.** Read the state before acting after any interruption (the names check below, the compare block, and the primaries by hash); do not re-run Phase B step 1 once any W has run (it prints `differ` from then on, by design).

| Observed state | Meaning | Action |
|---|---|---|
| `_NEXT` present, both primaries still the old value | Phase A written, bump not yet applied | Continue at Phase A step 2 |
| deploy-channel primary new, infra-privileged primary old | W=1 done | Run W=2, then W=3 at once |
| both primaries new and equal to `_NEXT` | W=2 done, W=3 not yet | Run W=3 now: until then `server.tf` rejects every plan and apply (and the scheduled drift run) |
| `_NEXT` equals the retained old value, primaries new | Phase B writes done | Continue at Phase B step 3 |
| retained file lost after W=2 | old value unrecoverable locally | Deleting `_NEXT` restores plans (hosts keep accepting both until the next render); whether Doppler's change history still holds the old value is unverified |

Until Phase C lands the old value is still accepted (as `_NEXT`). The recipes above only move forward, so a bad Phase B is investigated, not undone with them. If signers must return to the old value by hand: read the new value from a primary first, write the old value to both primaries and the new value to `_NEXT` in `soleur-infra-privileged/prd` (so `_NEXT` differs from the primary), bump the generation to the next unused integer (never reuse one) and run the delivery check. After Phase C the retained file is the only copy of a value no host accepts: go forward, not back.

**Phase C (retire).** Hosts accept only the new value.

1. `Operator-authorizes:` delete `_NEXT`: `timeout 60 doppler secrets delete WEBHOOK_DEPLOY_SECRET_NEXT -p soleur-infra-privileged -c prd --yes >/dev/null 2>&1` (the bare command prints every remaining secret of the config).
2. **Agent-runnable (read-only):** confirm it is gone from both projects; expect `absent` for both.

```bash
(
  set -o pipefail
  for p in soleur-infra-privileged soleur-deploy-channel; do
    names="$(timeout 60 doppler secrets --only-names --json -p "$p" -c prd 2>/dev/null | jq -r 'keys[]')" || { echo "$p: unreadable"; continue; }
    if grep -qx WEBHOOK_DEPLOY_SECRET_NEXT <<<"$names"; then echo "$p: present"; else echo "$p: absent"; fi
  done
)
```

3. `Operator-authorizes:` the PR that changes the generation to `"3"` and its merge; then the delivery check (three lines).
4. **Agent-runnable (read-only):** the probe below with `P=C`: the new-key positive control must print `200` and the old key (from the retained file) must print `403`.
5. Read the probe result:

| Outcome | Meaning | Action |
|---|---|---|
| new 200, old 403 (`as expected`) | Pass | Delete the retained file (**Agent-runnable**, local only: `shred -u "$HOME/.local/state/soleur-rotation-9294/webhook-old"; rmdir "$HOME/.local/state/soleur-rotation-9294"`), lift the freeze, record the result on #9294 |
| new 200, old 200 | Old key still accepted | Keep the file and the freeze. Re-run the delivery check, confirm `_NEXT` is absent, re-dispatch; never lift the freeze |
| new 403 (any old) | New key rejected | Treat as an outage: keep the file, check the Access pair first, then use the hand rollback above |
| `unsigned` or `curl-failed` | No verdict | Read the marker the probe printed, fix, re-run |

**The probe.** One signed, empty-body `GET` of the `deploy-status` hook (the hook accepts `GET` only; the HMAC covers the empty body) using the current Access pair from `soleur-deploy-channel/prd`. The key is read into a variable from Doppler or from the retained file, reaches python through its environment, and the signature and the pair reach curl on its stdin config (`scripts/lib/bearer-curl.sh`, ADR-280): nothing is on argv and only the HTTP status is printed. The library is loaded from `origin/main`, not the working tree, because the shell already holds the Access pair and both keys when it sources it; run it from any checkout of this repository.

```bash
(
  set +x
  set -o pipefail
  P=C   # A: after the Phase A apply (expect old=200 new=200). C: after the Phase C apply (expect old=403 new=200).
  git fetch -q origin main || { echo "probe: fetch of origin/main failed"; exit 1; }
  lib="$(git show origin/main:scripts/lib/bearer-curl.sh)" || { echo "probe: library not readable from origin/main"; exit 1; }
  source /dev/stdin <<<"$lib" || { echo "probe: library not loadable"; exit 1; }
  dget() { timeout 60 doppler secrets get "$1" --plain --raw -p "$2" -c prd 2>/dev/null; }
  CF_ACCESS_CLIENT_ID="$(dget CF_ACCESS_CLIENT_ID soleur-deploy-channel)" && CF_ACCESS_CLIENT_SECRET="$(dget CF_ACCESS_CLIENT_SECRET soleur-deploy-channel)" || { echo "probe: access pair unreadable"; exit 1; }
  case "$P" in
    A) OLD_KEY="$(dget WEBHOOK_DEPLOY_SECRET soleur-deploy-channel)"; NEW_KEY="$(dget WEBHOOK_DEPLOY_SECRET_NEXT soleur-infra-privileged)" ;;
    C) OLD_KEY="$(cat "$HOME/.local/state/soleur-rotation-9294/webhook-old" 2>/dev/null)"; NEW_KEY="$(dget WEBHOOK_DEPLOY_SECRET soleur-deploy-channel)" ;;
    *) echo "probe: P must be A or C"; exit 1 ;;
  esac
  [ -n "$OLD_KEY" ] && [ -n "$NEW_KEY" ] && [ "$OLD_KEY" != "$NEW_KEY" ] || { echo "probe: a key is unreadable or both keys are equal"; exit 1; }
  status() { # <key variable NAME>: one signed empty-body GET of the deploy-status hook; prints only the HTTP status
    local SIG CODE
    SIG="$(printf '' | bc_hmac_sha256_hex "$1")" || SIG=""
    [[ "$SIG" =~ ^[0-9a-f]{64}$ ]] || { echo unsigned; return 0; }
    CODE="$(bc_curl webhook-probe 'X-Signature-256:sha256=:SIG' 'CF-Access-Client-Id::CF_ACCESS_CLIENT_ID' 'CF-Access-Client-Secret::CF_ACCESS_CLIENT_SECRET' -- \
      -sS --max-time 20 -o /dev/null -w '%{http_code}' -X GET https://deploy.soleur.ai/hooks/deploy-status)" || CODE=curl-failed
    echo "$CODE"
  }
  n="$(status NEW_KEY)"; o="$(status OLD_KEY)"
  echo "probe: phase=$P new_key_http=$n old_key_http=$o"
  if [ "$P" = A ]; then want_old=200; else want_old=403; fi
  if [ "$n" = 200 ] && [ "$o" = "$want_old" ]; then echo "probe: as expected"; else echo "probe: NOT as expected (unsigned or curl-failed is no verdict: read the marker above; a 403 on the new key means the Access pair or the new key is wrong, so an old-key 403 proves nothing)"; fi
)
```

Three limits to state with the result. (1) `deploy.soleur.ai` is pinned to web-1's private address (`tunnel.tf`), so the probe proves web-1 only; web-2's acceptance of the new key is evidenced by the Phase B release's peer verify, and its rejection of the old key rests on its generation-3 `deploy_pipeline_fix_web2` delivery line alone, **not independently probed**. (2) Cloudflare Access also answers 403 for a bad Access pair, so an old-key 403 counts only when the new-key control printed 200 in the same run. (3) 403 for a bad signature holds because every hook keeps the HMAC arm inside an `or` with `trigger-signature-soft-failures` (the comment on `local.hooks_json` in `server.tf`): webhook v2.8.2 turns a top-level mismatch into a 500, so a 500 means a render left the `or`.

````

### Phase 4 — Verify (local, before the PR; nothing here touches production)

1. Re-read the three edited regions. Extract every fenced bash block of the webhook section and run `bash -n` and `shellcheck -s bash` (only SC1091, SC2015 and SC2034 info/warning notes are acceptable).
2. Re-run the stub harness (throwaway, scratch directory, not committed) against the blocks as pasted into the runbook, not the scratch copies, and assert: no key, id or secret in any output or recorded argv; retain refuses a second run; stage refuses an existing `_NEXT`; W=3 refuses before W=1 and before W=2; W=1,2,3 converge; a repeated W=1 after W=3 refuses; probe prints `old_key_http=403` / `new_key_http=200` for C.
3. `bash apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh` (pins `## Rotation Procedures`): exit 0, case count at or above its `MIN_CASES` floor. 
4. `git diff --check`; the repo's markdown lint as CI runs it; `git diff --name-only origin/main...HEAD` shows only the runbook and files under `knowledge-base/project/{plans,specs}/`.

## Files to Edit

- `knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md` (Phases 1-3)

## Files to Create

- None in the PR beyond the planning artifacts (`knowledge-base/project/plans/…-plan.md`, `knowledge-base/project/specs/feat-one-shot-13971-rotation-runbook-hmac-phases/{tasks.md,decision-challenges.md}`). No `.sh`, `.tf`, workflow, test or ADR file.

## Open Code-Review Overlap

None (no open `code-review` issue body names `cloudflare-service-token-rotation`).

## Domain Review

**Domains relevant:** none

No cross-domain implications beyond the already-recorded CTO rulings: docs-only runbook edit, no user-facing surface, no new infrastructure, no regulated-data surface. The GDPR, encryption-posture, observability, guard-contract, task-design and ADR gates do not fire (no code/infra file, no store or connection, no guard, no autonomous task, no architectural decision).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "derive the rotation token's client-IP allow-list from `curl -4 -s https://api.cloudflare.com/cdn-cgi/trace` AND `curl -6 -s https://api.cloudflare.com/cdn-cgi/trace`" [brief] | Phase 1 | mapped |
| 2 | "State that `tokens/verify` does not enforce the IP filter" [brief] | Phase 1 | mapped |
| 3 | "Add the same hint to the `token-read-unreadable` row of the refusal table." [brief] | Phase 1 (row) | mapped |
| 4 | "the accepted evidence that the old Access pair is denied is: ... Label it \"vendor-attested, not independently probed\"" [brief] | Phase 2 | mapped |
| 5 | "State that /rotate keeps the token id and client id by design" [brief] | Phase 2 | mapped |
| 6 | "Rewrite the section ... three generations for exactness" with Phase 0, A, B, C [brief] | Phase 3 | mapped |
| 7 | "Add the probe as a runbook bash code block using scripts/lib/bearer-curl.sh primitives" [brief] | Phase 3 probe | mapped |
| 8 | "Verify the primitives' exact signatures and the deploy-status hook path/method" [brief] | Research Reconciliation rows 1-3 | mapped |
| 9 | "Mark each Doppler write, PR merge of a generation bump and dispatch as `Operator-authorizes:`" [brief] | Phase 3 labels | mapped |
| 10 | "No code, Terraform, workflow, census or ADR-241 edits; leave webhook_secret_generation at \"0\"; add no new script" [brief] | Files to Edit/Create, AC 9 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 1 | asks 1-3 | asked |
| Phase 2 | asks 4-5 | asked |
| Phase 3 prose, phases, labels | asks 6, 9 | asked |
| Phase 3 probe and the three limits | asks 7-8 | asked |
| Phase 3 recipe blocks (retain, stage, compare, promote, names, genlog) | "Phase 0 (retain): ... read from Doppler soleur-deploy-channel/prd into the file without printing"; "generated and piped on stdin" | asked (retain, stage); compare is asked ("compare that sha256 with the live value"); promote/names/genlog are `inferred` — justification: the brief's Phase B/C steps ("set WEBHOOK_DEPLOY_SECRET ... in BOTH ...", "both web-1 and web-2 must report delivered") need an exact no-print command or the section is not "exact" |
| Positive-control and web-1-only limits | — | inferred — justification: without the control an Access 403 is indistinguishable from the hook's 403, so the old-key probe proves nothing; the `tunnel.tf` pin means the probe cannot reach web-2 |
| Phase 4 | "ci-is-the-gate" | asked (CI gate); local stub run is `inferred` — justification: the runbook's existing recipes are test-run, an untested recipe that handles a production secret is the failure to avoid |

### Split Assessment

- Subsystems touched: 1 (`knowledge-base/engineering/operations/runbooks/`)
- Planned files: 1 edited (+3 planning artifacts) | Estimated changed lines: ~230
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge (PR)

- [x] AC1 (#13971 step 1): the runbook contains both `curl -4 -s https://api.cloudflare.com/cdn-cgi/trace` and `curl -6 -s https://api.cloudflare.com/cdn-cgi/trace`, the word `/64`, and a sentence that `tokens/verify` does not enforce the IP filter. Check: `grep -o -F -e 'curl -4 -s https://api.cloudflare.com/cdn-cgi/trace' -e 'curl -6 -s https://api.cloudflare.com/cdn-cgi/trace' <runbook> | wc -l` is 2 and `grep -n 'does not enforce the IP filter' <runbook>` has a hit inside routine step 1.
- [x] AC2: the `token-read-unreadable` table row mentions `http=401`, the client-IP filter and `api.cloudflare.com/cdn-cgi/trace`. Check: `grep -n '^| `token-read-unreadable`' <runbook> | grep -c 'http=401'` is 1.
- [x] AC3 (steps 6-7): contains `vendor-attested, not independently probed`, `previous_client_secret_expires_at`, `git-data-cutover` and `canary-status` as the two post-expiry canaries, `client id counts as rotated`, `--revoke-previous-now` and the `#fallback-new-token-id-two-pr-swap` link, and step 7 still begins `**Post-expiry canary.**`.
- [x] AC4 (webhook section): headings/labels `Phase 0 (retain)`, `Phase A (stage)`, `Phase B (promote)`, `Phase C (retire)`; `WEBHOOK_DEPLOY_SECRET_NEXT` documented as `soleur-infra-privileged/prd` only with `TF_VAR_webhook_deploy_secret_next`, "never ... any other `soleur/*` config"; `webhook-old`, `0700`/`0600` semantics; the `"0"` to `"1"`, `"2"`, `"3"` bumps; "three lines" delivery check naming `deploy_pipeline_fix`, `infra_config_handler_bootstrap`, `deploy_pipeline_fix_web2`; old-key `403` and positive-control `200`; the freeze paragraph covering release, `apply-deploy-pipeline-fix` and web-host creation from Phase 0 to Phase C.
- [x] AC5 (labels): every Doppler write, generation-bump merge and dispatch in the section carries `Operator-authorizes:`; reads/probes carry `Agent-runnable (read-only)`. Check: `awk` over the section lists each numbered step with its label and none is unlabeled.
- [x] AC6 (no value on argv or in output): `! grep -nE 'doppler secrets set +"?[A-Za-z_$]+"? +[^-[:space:]]' <runbook>` (no value argument, quoted or bare name); no `echo`/`printf` of `$v`, `$new`, `$old`, `$OLD_KEY`, `$NEW_KEY`, `$SIG` except through `sha256sum` or a pipe to `doppler`; every Doppler write is `>/dev/null 2>&1` and `--silent`; every block that reads or writes a secret value starts `set +x` (the bearer-curl functions refuse under xtrace).
- [x] AC7 (probe exactness): the probe block uses `bc_hmac_sha256_hex`, `bc_curl webhook-probe 'X-Signature-256:sha256=:SIG' 'CF-Access-Client-Id::CF_ACCESS_CLIENT_ID' 'CF-Access-Client-Secret::CF_ACCESS_CLIENT_SECRET' --`, `-X GET`, `-o /dev/null -w '%{http_code}'`, URL `https://deploy.soleur.ai/hooks/deploy-status`, an empty-message signature (`printf ''`), and prints only status words; it states the web-1-only and Access-403 limits.
- [x] AC8 (blocks run): every fenced bash block added passes `bash -n` and `shellcheck -s bash` (only SC1091, SC2015, SC2034 notes); the author's stub-harness run (Phase 4 step 2) is summarised in the PR body.
- [x] AC9 (scope): `git diff --name-only origin/main...HEAD` lists only the runbook and `knowledge-base/project/{plans,specs}/` files; `grep -n 'webhook_secret_generation = "0"' apps/web-platform/infra/server.tf` still matches; no `.sh`, `.tf`, `.yml`, test, census or ADR file changed.
- [x] AC10 (pins kept): `bash apps/web-platform/infra/cf-access-deploy-token-rotate.test.sh` exits 0 (slug-citation both ways, recipe markers, fixed phrases, no `-H Authorization`, no `printf ... | grep -q`, `MIN_CASES` floor).
- [ ] AC11 (PR hygiene): PR body carries `Ref #9294` and `Closes #13971` (not in the title) and the decision rows from `decision-challenges.md`; CI is green (ci-is-the-gate).

### Post-merge

None. This is documentation; no operator act is required for or implied by the merge. The rotation itself remains a separate, owner-authorized run.

## Test Scenarios

- A reader following routine step 1 on a host whose `api.cloudflare.com` IPv4 differs from `1.1.1.1`'s mints a token that the step-2 dry run can read (no `token-read-unreadable`).
- An agent hits `reason=token-read-unreadable http=401` right after staging: the table row points to the IP filter, not to the scope or expiry first.
- Phase 0 run twice: the second run refuses and the retained file is unchanged.
- Phase B W=2 or W=3 before W=1: refused; W=3 before W=2 (primaries differ): refused; W=1 or W=2 after W=3: refused.
- Phase 0 with `_NEXT` present, with differing primaries, with a symlinked directory or a dangling symlink at `webhook-old`: refused.
- Partial gen-2 delivery (web-1 applied, web-2 failed): the union-across-runs delivery rule applies; the hand-rollback keeps `_NEXT` different from the primary. A partial W=1 then W=2 then stop: the state is recoverable because `_NEXT` still holds the new value and the file holds the old.
- Phase C probe with a wrong Access pair: new-key control prints 403, the block prints `NOT as expected` and the 403 on the old key is not accepted as proof.
- Phase C probe in the intended state: `new_key_http=200 old_key_http=403`, `as expected`.

## Sharp Edges

- A `## User-Brand Impact` section that is empty or placeholder fails deepen-plan Phase 4.6: it is filled above (`aggregate pattern`).
- The pinned test extracts `## Rotation Procedures` by heading and numbered-list shape: do not add a level-2 heading inside it, do not start a continuation line with a digit followed by a dot and a space inside step 3, and cite no new `reason=`/`cause=`/`verdict=`/`hazard=`/`warn=`/`note=`/`occurred=` slug the script does not emit.
- Keep the heading text of the webhook section unchanged; the leak-response text refers to it by name.
- The retained file is the only copy of the old value after Phase C starts. Its deletion is gated on the probe printing `as expected`.
- `doppler secrets set` with the value on stdin: whether Doppler strips a trailing newline is unverified; the recipes sidestep it with `printf '%s'`.
- Cloudflare reports `api.cloudflare.com` and `1.1.1.1` egress differences from a measurement on 2026-12-11 (#13971 body); no learning or in-repo prior art exists, so the runbook states it as measured, not as a guarantee.
