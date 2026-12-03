---
title: "fix(infra): retry the Doppler CLI download on the Inngest host's first boot"
type: fix
date: 2026-12-01
slug: fix-inngest-first-boot-doppler-retry
branch: feat-one-shot-inngest-first-boot-doppler-retry
issue: 12742
priority: P1
lane: single-domain
brand_survival_threshold: aggregate pattern
---

# fix(infra): retry the Doppler CLI download on the Inngest host's first boot

PR body: `Ref #12742`. Never a closing keyword for it. No issue is closed by this PR.

Spec lacks valid `lane:` (no spec.md on this branch). Set to `single-domain`: one infra template line plus one test block.

## Enhancement Summary

**Deepened on:** 2026-12-01. **Agents:** CTO (rulings), code-simplicity-reviewer, test-design-reviewer. The fan-out stopped there on
the brief's instruction to stay proportionate; the skills' run-every-agent step and the default plan-review panel were not run.

1. The line check is full-line equality. A prefix check accepts an appended `--retry 1`, `-k` or `|| true`.
2. The block executes nothing unless every rewrite landed, and every row reports even then.
3. The curl run is isolated from the runner's `.curlrc` (`HOME` alone does not stop curl from reading it).
4. `cloud-init-inngest-zot-pull-mutation.test.sh` reruns the edited suite 44 or more times, so its runtime is a measured item.
5. Two rows were cut or merged. The checksum finding and its scope row S1 stayed out by default; the operator later approved the join in review (section "Found while verifying").

## Overview

On first boot the Inngest host downloads the Doppler CLI once with `curl -fsSL --retry 3`. curl does not count HTTP 618
as transient, so one 618 from GitHub release downloads ends the download (exit 22, one request). That happens after
the old server is destroyed. The runcmd shell has no errexit, so boot continues without Doppler, and nothing on the
host tries again. The only scheduler stays dark until a second replace.

The change, in `apps/web-platform/infra/cloud-init-inngest.yml`, item "Doppler CLI (arch-derived)":

```diff
-    curl -fsSL --retry 3 "https://github.com/DopplerHQ/cli/releases/download/..." -o /tmp/doppler.tar.gz
+    curl -fsSL -m 60 --retry 5 --retry-all-errors "https://github.com/DopplerHQ/cli/releases/download/..." -o /tmp/doppler.tar.gz
-    echo "$${DOPPLER_SHA256}  /tmp/doppler.tar.gz" | sha256sum -c -
-    tar xzf /tmp/doppler.tar.gz -C /usr/local/bin doppler
+    echo "$${DOPPLER_SHA256}  /tmp/doppler.tar.gz" | sha256sum -c - && tar xzf /tmp/doppler.tar.gz -C /usr/local/bin doppler
-    chmod +x /usr/local/bin/doppler
     ...
     ln -sf /usr/local/bin/doppler /usr/bin/doppler
-    rm /tmp/doppler.tar.gz
```

Plus one test block. The sha256 check line and the tar line are joined with `&&` (operator decision in review, section
"Found while verifying"). The `DOPPLER_VERSION=` and `DOPPLER_SHA256=` lines, the `ln -sf` line and the two phone-home markers
do not change.

**What this does not do.** It does not fix the 618s. If GitHub refuses the asset for the whole budget, the boot still
fails as it does today and sends `doppler-cli-install-FAILED`. The fix reaches the production host only at the
next `inngest-host-replace`, which another session (soleur-21) owns and this PR does not dispatch. (The throwaway rehearsal
host renders the same template, by `workflow_dispatch` only.)

## Research Insights

**Premise validation (2026-12-01).** #12742 OPEN. PR 13256 OPEN (it must merge first). PR 13153 OPEN, draft, stays
unmerged. Base: `origin/main` 325beb9bf6, no commits ahead of this branch's base. Collision pre-check: 13153 and 13256
name #12742; neither touches `cloud-init-inngest.yml` or the test file of this plan. No duplicate.

**Byte measurements** (`inngest-userdata-budget.sh`, no `--cap-only`, Terraform 1.17.2, copies in a scratch directory):

| Variant | Headroom | Floor 384 B |
|---|---|---|
| main | 388 B | pass |
| `-m 60 --retry 5 --retry-all-errors`, drop `rm` and `chmod` (this plan) | 388 B | pass |
| the same, plus a comment line in the item | 388 B | pass (comments are stripped) |
| the same, plus `sha256sum -c - && tar ...` joined on one line (scope row S1; shipped after the operator approved it in review) | 388 B | pass |
| `-m 60 --retry 5 --retry-all-errors` only | 368 B | breach |
| `--retry 5 --retry-all-errors` only | 372 B | breach |
| flags with `-m 60`, drop `rm` only | 376 B | breach |
| flags with `-m 60`, drop `chmod` only | 380 B | breach |
| `--retry 5 --retry-all-errors` (no `-m 60`), drop both | 392 B | pass, but unbounded per attempt |

The margin over the floor is 4 B, one base64 group. Any other code byte in this file needs a new measurement.

**TypeScript size model** (`plugins/soleur/test/cloud-init-user-data-size.test.ts`, run from `plugins/soleur`): 87 pass,
0 fail on main and on a scratch clone with the change applied. `INNGEST_GZIP_BUDGET` stays 32,300.

**curl behaviour** (local stub server):

| curl | Flags | Server | Result |
|---|---|---|---|
| 8.5.0, Ubuntu 24.04 (the host image) and 8.23.0 | `--retry 3` | 618 then 200 | exit 22, 1 request |
| 8.5.0 and 8.23.0 | new flags | 618 then 200 | exit 0, 2 requests, file complete |
| 8.5.0 and 8.23.0 | new flags | 618 always | exit 22, 6 requests, about 32 s |
| 8.5.0 | new flags | 429 `Retry-After: 2` then 200 | exit 0, 2 requests |
| 8.5.0 | either | 304 | exit 0, no file (the checksum and tar lines then have no file to read) |

Worst case when every attempt stalls: 6 x 60 s + 31 s backoff = 391 s (computed; `-m` is per attempt). A large
`Retry-After` on a 429 or 503 is honoured with or without this change and is not bounded by these flags.
`--retry-max-time` is deliberately absent: it makes curl exit 0 without a file on a long `Retry-After` in newer curl.

**Archive entry** (both downloads match the sha256 pinned in `inngest-host.tf`):

| Arch | sha256 | `doppler` entry | Size |
|---|---|---|---|
| amd64 | `9c840cdd...d0db` | `-rwxr-xr-x` 1001/1001 | 4,916,789 B archive |
| arm64 | `f1954f37...e143` | `-rwxr-xr-x` 1001/1001 | 4,464,320 B archive |

Extracted as uid 0 (user namespace, GNU tar, `umask 077`): mode 755 for both, so root's tar keeps the archive mode
whatever the umask. `chmod` never changed the owner (1001 from the archive), so dropping it changes nothing there. The
binary prints `v3.75.3`.

**Prototype of the test** (scratch): on main's template the shipped line gives `(22, 1 request, no file)`; with the
change `(0, 2 requests, bytes equal)`; a control with the flags swapped back to `--retry 3` gives `(22, 1 request)`.

**Pointer corrections.**

1. `infra-credentials.test.sh` row 8.7 reads `cloud-init.yml` (the web host), not `cloud-init-inngest.yml`, on main. This
   PR cannot move it. The suite that does read the version line here is `inngest-cutover-flip.test.sh` (`PINNED_DOPPLER`),
   and `inngest-host.test.sh` reads the URL shape. Both shapes are kept.
2. Editing any `apps/web-platform/infra/inngest*` file starts `mint-inngest-bootstrap-tag.yml` (job environment
   `infra-privileged`) on merge. So the test goes in `cloud-init-inngest-bootstrap.test.sh`, which matches none of its paths.
3. `inngest-bootstrap.sh` mentions a `chmod +x` step "in cloud-init.yml". That is the web host's file and still has it, so
   the comment stays true.

**Suites that pin the old line.** None found by `git grep` (`--retry 3`, `chmod +x /usr/local/bin/doppler`,
`/tmp/doppler.tar.gz`): every hit reads `cloud-init.yml`, `cloud-init-git-data.yml` or a fixture. Run on a scratch clone
with the change applied: every `*.test.sh` consumer of this file under `infra/`, `test/infra/` and `.github/scripts/test/` except
the mutation, loopback and fixtures files, plus `infra-credentials.test.sh` (159 passed). Green except two that say nothing: `cloud-init-inngest-provision-unit`
was stopped by a 100 s cap (it takes about 370 s; Phase 3 runs it), and `vector-pii-scrub` needs an environment variable and fails the same way on main.

**What the merge starts** (push `paths` read for both files): `apply-web-platform-infra.yml` (per-merge apply),
`web-platform-release.yml`, `infra-validation.yml`, `validate-vector-config.yml`, and the always-on CI workflows.
`image-cve-verdict.yml`, `post-merge-monitor.yml` and `apply-delivery-gap-follower.yml` follow by `workflow_run`.
`mint-inngest-bootstrap-tag.yml` does not start. The per-merge job's target list (290 addresses) names no
`hcloud_server.inngest`, and not `hcloud_server_network.inngest` or `hcloud_volume_attachment.inngest_redis_luks`, the only
two resources that reference the server, so it cannot plan the server through them.

**Learnings used.** `2026-09-21-curl-retry-flags-turn-a-throttled-emit-into-success-and-my-stubs-were-looser-than-the-code.md`
(measure each flag's exit code; `--retry-max-time`), and the one PR 13256 carries: a refusal row must assert who refused
and how often it was asked (so the rows below assert the request count).

**Property list.** P1: a transient non-200 on this download is retried on first boot. P2: one attempt cannot hang without
bound. P3: the stored user_data stays at or above the 384 B floor. P4: the installed binary is executable.

**Cut list.** A retry wrapper, a systemd retry unit, a mirror, a bake into the image: each adds bytes or mints an image, and
the CTO ruling excludes them.

**Not run, on the brief's instruction to keep this proportionate:** community and functional discovery, external research,
the product and marketing seats. The sharp-edges catalogue (276 KB) was searched by topic, not read in full.

## Implementation Phases

### Phase 1: RED

Append one block to `apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh`, before `UNCONDITIONAL_ASSERTIONS=`.
Conditions from the CTO ruling:

- Do not touch the AC6 to AC6b region or the `GA_CP_PATHS` line, and assign no variable named `LATEST_TAG`: the mint, bump
  and tag-guard suites parse this file.
- The file runs under `set -euo pipefail` and `assert` uses `eval`. Capture expected non-zero exits as `rc=0; cmd || rc=$?`.
  Put no curl text into an assert condition. No `producer | grep -q`.
- Missing `python3` or `curl` fails the block. It never skips.
- `BOOTSTRAP_SUITE_OK` stays the last line. Correct the header sentence "Static grep + AWK only" to say that one block runs curl
  against a local stub.

The block runs one `python3 -I` program (its exit captured, facts default to `missing`) that serves from a thread inside the same
process: no background pid and no signal, so `scan-ancestor-signal-helpers` has nothing to see. Shape:

- **Detect loosely, execute strictly.** The detector takes every non-comment template line naming `DopplerHQ/cli`. Nothing runs unless
  there is exactly one.
- **Rewrites are counted.** On the curl line: `https://github.com` to `http://127.0.0.1:<port>` (1), `/tmp/doppler.tar.gz` to a temp
  directory (1), `$${DOPPLER_VERSION}` to its shell form (2), `${doppler_arch}` to `amd64` (1). On the checksum and tar lines: the same
  temp directory, and `/usr/local/bin` to it. A count that differs fails the row and runs nothing, so a changed line never reaches
  the network or a real path. The temp directory follows the file's existing convention and the fixture lints.
- **Isolation.** `sh -c` with environment `PATH`, `HOME=<temp>`, `no_proxy=127.0.0.1`, and an empty `.curlrc` in that home. Without
  that file curl falls back to the account's home directory (measured by the test-design seat).
- **Bounds.** `timeout -k 2 30 sh -c ...`, with a Python backstop that is caught and reported as a failing fact.
  `socketserver.ThreadingTCPServer` (`HTTPServer` resolves a hostname when it binds), handler timeout 5 s, `poll_interval=0.02`. The
  always-618 case takes about 32 s and stays out of the suite.

> **Superseded 2026-12-01 (review of PR #13292):** the rows below are the plan as written. The shipped design is in
> "Addendum: test design as shipped" at the end of this plan.

| Row | Assertion | Without the fix |
|---|---|---|
| R1 | exactly one non-comment template line names `DopplerHQ/cli`, and it equals in full `curl -fsSL -m 60 --retry 5 --retry-all-errors "https://github.com/DopplerHQ/cli/releases/download/$${DOPPLER_VERSION}/doppler_$${DOPPLER_VERSION}_linux_${doppler_arch}.tar.gz" -o /tmp/doppler.tar.gz` | RED |
| R2 | the checksum line and the tar line equal their expected text and follow it in that order (download, checksum, tar) | green |
| R3 | the extracted line, server answering 618 then 200: exit 0, exactly 2 requests, both for the expected path, output bytes equal the served bytes | RED (exit 22, 1 request) |
| R4 | control, the same line with its flags replaced by `--retry 3`: exit 22, exactly 1 request | green |
| R5 | if R2 holds, the checksum and tar lines run on a synthesized archive (entry mode 0755, matching sha256): output carries `doppler.tar.gz: OK` and `stat` gives mode 755 | green |
| R6 | exactly 5 rows of this block reported (a section count, as the suite's other blocks have) | green |

R5 cannot see a future pin whose real archive carries a non-executable entry. Phase 3 item 3 and the `doppler-cli-install-FAILED`
marker catch that.

Raise `BOOTSTRAP_MIN_ASSERTIONS` from 215 by the 6 rows added, to 221. Not to 223: a full run counts 217 today, and two existing rows
are skipped on a shallow checkout outside CI (read by the seat, not run). R6 covers the slack. Run the suite: R1 and R3 fail, the
rest pass. Record the output. Commit as the RED commit.

### Phase 2: GREEN

1. Apply the diff from Overview. Add one comment line above `DOPPLER_VERSION` (free, stripped): the archive entry is 0755 in both
   arches at 3.75.3, so there is no chmod; check `tar tvzf` again when the pin moves.
2. Run the suite: all green.

### Phase 3: Verify

Run every item, record numbers in the PR body:

1. `bash apps/web-platform/infra/inngest-userdata-budget.sh` (no `--cap-only`): headroom must be >= 384 B; expected 388 B.
2. From `plugins/soleur`: `bun test test/cloud-init-user-data-size.test.ts`: 87 pass, 0 fail; `INNGEST_GZIP_BUDGET` unchanged.
3. Download both pinned archives, check the sha256 against `inngest-host.tf`, read the `doppler` entry mode with `tar tvzf`.
4. `bash apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh`, `inngest-host.test.sh`, `inngest-cutover-flip.test.sh`,
   `cloud-init-inngest-provision-unit.test.sh`, `cloud-init-inngest-zot-pull-mutation.test.sh`, `templatefile-bare-dollar-guard.test.sh`.
5. `bash .github/actions/infra-credentials/infra-credentials.test.sh`.
6. `bash .github/scripts/test/run-all.sh` in full (it includes the mint, bump and tag-guard suites that parse the test file).
7. `bash plugins/soleur/scripts/scan-ancestor-signal-helpers.test.sh`.
8. The fixture lints whose baselines name the test file (`fixture-dir-operand-assert`, `fixture-relative-assert`,
   `lint-shell-capture-exit`): green with no new baseline row.
9. Time `cloud-init-inngest-zot-pull-mutation.test.sh` before and after. It is recorded at 479 s with a 720 s bound and reruns the edited
   suite 44 or more times; the seat estimated +45 to +50 s. Over 600 s: make the block cheaper. Do not raise the bound.
10. Never name `tests/scripts/test-argv-bearer-sweep.sh` in a command.

### Phase 4: Merge gate

Before merging, all true, read at that moment:

1. PR 13256 is MERGED (`gh pr view 13256 --json state`), and this branch is synced after it. Re-run Phase 3 items 1, 2 and 4 on the
   synced head.
2. No run queued or in progress for the workflows of concurrency group `terraform-apply-web-platform-host`
   (`apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`, `cf-account-migrate.yml`, `cf-lb-overlay.yml`,
   `inngest-provision-rehearsal.yml`, `inngest-key-rotate.yml`, `key-rotate.yml`), `cutover-inngest.yml`, or `deploy-inngest-image.yml`.
3. PR 13153 is still unmerged. This PR does not touch it.
4. Check `inngest-userdata-budget` on the head commit is green. `deploy-script-tests` 1/4 to 3/4 are red on main: compare the failing suite names with
   main's, not the leg colour. The test of this PR runs on leg 4 (`suite-shard-legs.tsv`).
5. No `[skip-web-platform-apply]` line in the merge commit.

After merging, read `web-platform-release.yml` and `apply-web-platform-infra.yml` for the merge SHA to their end and report their
conclusions. Then stop: no `inngest-host-replace`, no `op=resume`, nothing else in production. Tell soleur-21 that the line is on main.

## Files to Edit

- `apps/web-platform/infra/cloud-init-inngest.yml`
- `apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh`

## Files to Create

None (plan, tasks and decision record only, under `knowledge-base/project/`).

## Open Code-Review Overlap

None for the two files. Two open code-review issues match nearby names only (#10243 nft comment in another PR, #8487 capability-gate
corpus): acknowledged, unrelated.

## Guard Contract

### Guard 1 — first-boot Doppler download retry rows

**Property.** Every Doppler CLI download in the Inngest host's first-boot template, run as shipped, gets the served bytes after one
HTTP 618.

**Assembly.** The single chokepoint is the template text: the set of all non-comment lines in `cloud-init-inngest.yml` that name
`DopplerHQ/cli`, found by pattern and required to have exactly one member (R1). R3 executes the extracted line itself, not a copy
of it.

**Mutation matrix.**

| # | Edit | Must go RED |
|---|---|---|
| 1 | drop `--retry-all-errors`, keep `--retry 5` | R1, R3 |
| 2 | drop `-m 60` | R1 |
| 3 | append `--retry 1` or `-k` to the line (curl takes the last flag) | R1 |
| 4 | add a second, unhardened download line after the first (second member) | R1 |
| 5 | delete the download line, or comment it out | R1; R3 and R4 report FAIL and do not vanish |
| 6 | remove the block, or skip its program | assertion-count floor, or R6 |
| 7 | swap the checksum and tar lines, or move the download below them (order) | R2 |
| 8 | the tar line extracts another member or directory | R2; R5 runs nothing |
| 9 | `${doppler_arch}` becomes `$${doppler_arch}` or a literal `amd64` | R1 |

**Harness rows.** A stub that answers 200 at once makes the request counts in R3 and R4 wrong: RED. R4 proves the server can refuse.
Must-PASS input that is not the canonical one: a comment line naming `DopplerHQ/cli`, added above the item, stays green.

**Anchor.** The expected text lives in the test file and the line in the template, so one diff could edit both. What stands
outside is R3, which executes the line, and R4, which pins that the old flags fail.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Harden the Doppler CLI download on the Inngest host's first boot in apps/web-platform/infra/cloud-init-inngest.yml" | Phase 2, Files-to-Edit 1 | mapped |
| 2 | "Keep the sha256 check line" | Overview diff (check kept, now joined to the extract), DD-R1 and DD-R5 | mapped |
| 3 | "re-measure with apps/web-platform/infra/inngest-userdata-budget.sh (without --cap-only)" | Phase 3 item 1 | mapped |
| 4 | "run the TypeScript size model (INNGEST_GZIP_BUDGET, cloud-init-user-data-size.test.ts)" | Phase 3 item 2 | mapped |
| 5 | "re-confirm the tar entry mode for both pinned architectures" | Research Insights, Phase 3 item 3 | mapped |
| 6 | "write a test that fails without the fix" | Phase 1, rows R1 and R3 | mapped |
| 7 | "Update any suite that pins the old line" | Research Insights (none found), Phase 3 item 4 | mapped |
| 8 | "merge only after PR 13256 is on main and no infra apply, host-group run or cutover run is in flight" | Phase 4 items 1 and 2 | mapped |
| 9 | "do not add [skip-web-platform-apply]; read the release and apply runs to the end" | Phase 4 item 5 and closing paragraph | mapped |
| 10 | "Run .github/scripts/test/run-all.sh in full and plugins/soleur/scripts/scan-ancestor-signal-helpers.test.sh" | Phase 3 items 6 and 7 | mapped |
| 11 | "keep version and sha256 lines in the same shape" | Overview, Phase 3 items 4 and 5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `cloud-init-inngest.yml` edit | "`-m 60 --retry 5 --retry-all-errors` while dropping `rm /tmp/doppler.tar.gz` and `chmod +x`" | asked |
| `cloud-init-inngest-bootstrap.test.sh` block | "write a test that fails without the fix" | asked |
| Rows R2 and R5 | — | inferred — justification: dropping chmod is safe only while tar keeps the 0755 entry; nothing else in the repo would notice if it did not |
| Phase 4 merge gate | asks 8 and 9 | asked |
| Scope row S1 (joined checksum) | — | inferred — justification: found while verifying ask 2; left out by default because the brief says "nothing else is in scope" |

### Split Assessment

- Subsystems touched: 1 — apps/web-platform
- Planned files: 2 | Estimated changed lines: 90
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Found while verifying: the checksum line does not stop the install

The first runcmd item sets `set +e` and nothing re-enables errexit before this item. Reproduced: a mismatch prints `FAILED` and the
next line, `tar xzf`, runs. So an archive that fails the checksum is still installed and run as root. This is how main behaves today; the original
plan said this PR neither causes nor widens it; review then showed `-m 60` adds a trigger (see the decision below). `cloud-init-registry.yml` has the same two lines (errexit state not checked).

Joining the two lines (`| sha256sum -c - && tar xzf ...`) costs 0 B (388 B measured) and would fail closed into the existing
`doppler-cli-install-FAILED` marker. The CTO ruled to include it. The brief says "nothing else is in scope", and adding scope is the
operator's category, so the default is to leave it out until the operator says yes. If yes: one-character-class edit in Phase 2, plus two rows (mismatch
gives no binary; control with the join removed installs on mismatch), floor +2, and Phase 3 item 1 again. If no: one follow-up issue covering both templates, or a line on #10431.

**Operator decision, 2026-12-01 (review of PR #13292): add the join.** Review found that `-m 60` gives the missing join a new trigger: when every
attempt is cut off mid-transfer, the partial archive fails the checksum, tar still extracts a truncated 0755 `doppler`, and `command -v`
passes, so the host sends `doppler-cli-installed` (empty version) instead of `doppler-cli-install-FAILED`. Built as the one-line join; budget
re-measured at 388 B headroom. DD-R5 runs the joined line with a good and a bad checksum (bad extracts nothing), DD-R1 pins the joined text,
and the NIC-G1 rendered row pins it in the terraform render. The sibling templates stay on #10431 and #12440.

## User-Brand Impact

- **If this lands broken, the user experiences:** scheduled agent jobs, reminders and cron-driven work stop for every user, because the only scheduler does not come back after the next host replace, until a second replace. That includes the regulated cron `cron-git-data-erasure-redrive` (GDPR Art. 17 retries every 15 min) and its own 20- and 28-day escalation alerts; those alerts are raised from inside the cron, so they go quiet for the outage too. Independently, the Sentry cron monitor `scheduled-git-data-erasure-redrive` (`infra/sentry/cron-monitors.tf`, every 15 min, 30-min margin) opens a missed-check-in issue within about 45 minutes, whoever dispatched the replace. Each pending erasure slips by the outage's length, and a row whose 28-day mark falls inside it misses that last warning until the catch-up run raises it (age counts from the original request, so the miss is still recorded). The outage itself is visible the same day because the replace run goes red. Any scheduler outage carries this exposure; this PR does not create it.
- **What the new flags change for users (review, 2026-12-01):**
  - A download that keeps moving but stays under about 85 KB/s (a 4.9 MB archive inside 60 s) now fails all 6 attempts, because each attempt restarts from byte 0. Hetzner links run 100x to 1000x above that, so only a severely degraded network reaches it; the host then reports `doppler-cli-install-FAILED` (the join makes a cut-off archive fail closed).
  - Boot takes longer only when GitHub misbehaves: about 1.5 s for one 618, at most 6 x 60 s + 31 s = 391 s when every attempt stalls. The replace job's post-replace liveness gate allows 1200 s from after the apply. The runbook (`apply-web-platform-infra-job-rationale.md`) gives the healthy first probe row at about 5 min, so the worst case (about 5 min + 391 s, roughly 11.5 min) stays inside the gate. A 429 or 503 `Retry-After` is honoured with no overall cap (now up to 5 times instead of 3); a long one could push boot past the gate and turn the replace run red on a host that then comes up. Read the BOOT_STAGE rows before any re-dispatch, as the gate's own message says.
  - Merging runs `web-platform-release.yml` (the PR touches `apps/web-platform/**`), which rebuilds and redeploys the web app with no app change. Its deploy is the routine release path; the post-merge read covers its result.
- **If this leaks, the user's data is exposed via:** the line that installs a root-run binary on the host holding the scheduler's signing and database secrets. The pin is unchanged, and the check line is now joined to the extract, so an archive that fails the checksum is no longer installed. The other templates keep the two-line form (#10431, #12440).
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** ruled by the CTO agent: a failure stops the only scheduler for all users at once, so `none` understates it; no individual's data is touched, so `single-user incident` overstates it.

## Observability

```yaml
liveness_signal:
  what: "boot marker doppler-cli-installed with the CLI version, sent by inngest-boot-phone-home.sh from the same runcmd item"
  cadence: "once per host first boot"
  alert_target: "the session that dispatched the replace reads the boot markers in Better Stack"
  configured_in: "apps/web-platform/infra/cloud-init-inngest.yml"
error_reporting:
  destination: "Better Stack logs through inngest-boot-phone-home.sh (baked token, needs no Doppler)"
  fail_loud: "boot marker doppler-cli-install-FAILED"
failure_modes:
  - mode: "GitHub refuses the asset for all 6 attempts"
    detection: "not a numbered layer: direct host emitter inngest-boot-phone-home.sh -> Better Stack HTTP ingest (baked token; Vector, layer 3, is not up yet) sends doppler-cli-install-FAILED"
    alert_route: "layer 6 workflow run log: the inngest-host-replace liveness gate ::error:: (no SOLEUR_INNGEST_SERVER_PROBE row within 20 min); a birth (apply_target=inngest-host) has no gate, so the dispatching session reads the BOOT_STAGE rows"
  - mode: "every attempt is cut off mid-transfer by -m 60 (slow link, under about 85 KB/s)"
    detection: "not a numbered layer: same direct host emitter; the && join skips tar, so doppler-cli-install-FAILED is sent"
    alert_route: "layer 6 workflow run log: the inngest-host-replace liveness gate ::error::"
  - mode: "a pin whose sha256 does not match the archive (a bump that missed the hash)"
    detection: "not a numbered layer: same direct host emitter sends doppler-cli-install-FAILED; the later doppler-token-fetch-FAILED derr shows the binary is absent"
    alert_route: "layer 6 workflow run log: the inngest-host-replace liveness gate ::error::"
  - mode: "a future pin ships a non-executable archive entry"
    detection: "not a numbered layer: same direct host emitter; dash's command -v finds no executable, so doppler-cli-install-FAILED is sent"
    alert_route: "layer 6 workflow run log: the inngest-host-replace liveness gate ::error::"
  - mode: "user_data grows past the floor"
    detection: "layer 6 workflow run log: the inngest-userdata-budget check on the PR head"
    alert_route: "layer 6 workflow run log: red required check, read in the merge gate"
logs:
  where: "Better Stack logs source for the Inngest host; GitHub Actions logs for the checks"
  retention: "Better Stack source retention; 90 days for Actions"
discoverability_test:
  command: "grep -o -e '-m 60 --retry 5 --retry-all-errors' apps/web-platform/infra/cloud-init-inngest.yml"
  expected_output: "-m 60 --retry 5 --retry-all-errors"
```

Limit, stated plainly: a retry that succeeds is silent. The markers cannot tell a first-attempt success from a fifth-attempt one, and adding a
marker would breach the byte floor. The failure is one detail-free marker, `doppler-cli-install-FAILED`, for every cause: refused, cut off,
wrong pin and failed extract look the same off the host. The only cross-check is the later `doppler-token-fetch-FAILED` derr (binary absent
vs present). Before re-dispatching a replace, rule out a pin mismatch: re-download both archives and compare them with the pins in
`inngest-host.tf`, or a second replace fails the same way. Two rare cases still send the success marker, because it checks only that
`command -v doppler` finds a file: a local write error partway through an extract that passed the checksum, and a failed `ln -sf` (the units
then fail 203/EXEC and `bootstrap-failure-journal` reports it). Telling causes apart needs bytes the template does not have; #10431's shared
install step is the place for it.

## Encryption Posture

No new store and no new connection. The existing download is listed because the template file matches the trigger.

```yaml
at_rest: []
in_transit:
  - connection: "Inngest host to github.com release downloads (existing)"
    tls: "HTTPS, curl default"
    cert_verification: on
    does_not_defend: "a compromised release asset; that is what the sha256 pin is for, and with the && join (operator decision, section above) a failed check now stops the install"
    disclosed_as: "not-publicly-claimed"
```

## Downtime & Cutover

Merging takes nothing offline: the per-merge apply does not target the Inngest server. The edit changes user_data, so the next
`inngest-host-replace` (separately gated, owned by soleur-21) carries it. That replace is the existing procedure for this singleton; this PR does not
change it and does not run it. Rollback: revert the PR before the replace.

The merge leaves a pending user_data diff on `hcloud_server.inngest`. The per-merge apply's `-target` list does not name it (checked in
review), and `apply_target=inngest-host` refuses a plan that replaces the server (its shape gate). Only an operator-local full apply would replace it, which the per-merge HALT text already warns against, until the planned
replace runs. The merge also redeploys the web app through `web-platform-release.yml` (no app change); that is the routine release path.

## Architecture Decision (ADR/C4)

No architectural decision: same download, same vendor, same trust boundary. No actor, system, store or access relationship changes, so no
ADR and no C4 edit. Deliberate non-record: the retry budget is a flag, not a pattern.

## Acceptance Criteria

### Pre-merge

- [ ] The template diff is exactly: one changed curl line, two removed lines, one added comment line.
- [x] `git diff origin/main --name-only -- apps .github plugins scripts` lists exactly the two files in Files to Edit, plus `apps/web-platform/infra/cloud-init-inngest-doppler-checks.py` (amended by CTO ruling T5, 2026-12-02: the ADR-241 trio census split).
- [x] RED evidence recorded: with the template at main, R1 and R3 fail (R3 with exit 22 and 1 request) and the other rows pass.
- [x] GREEN: `cloud-init-inngest-bootstrap.test.sh` prints `BOOTSTRAP_SUITE_OK` with the raised floor.
- [x] Headroom measured >= 384 B on the final synced head (expected 388 B), by the script without `--cap-only`.
- [x] `cloud-init-user-data-size.test.ts` 87 pass, 0 fail, `INNGEST_GZIP_BUDGET` still 32_300.
- [x] Both pinned archives: sha256 equal to `inngest-host.tf`, `doppler` entry `-rwxr-xr-x`.
- [ ] Phase 3 items 4 to 9 green and within bound, or red with the identical suite red on main at the same base.
- [x] Mutation rows 1 to 9 of the Guard Contract each applied once and seen RED on the named row.
- [ ] Phase 4 gate items 1 to 5 all read true at merge time.
- [x] PR body says `Ref #12742` and contains no closing keyword for it.

### Post-merge

- [ ] `web-platform-release.yml` and `apply-web-platform-infra.yml` runs for the merge SHA read to the end, conclusions reported.
- [ ] No other production step run.

> **Addendum, 2026-12-01 (ship, #13292):** the boxes above were ticked from commands run on the synced head (main at 82157c0bdf). Five stay open on purpose: three pre-merge and two post-merge. The template-diff AC no longer reads "exactly": the operator-approved S1 join merged the `tar` line into the checksum line, so the diff removes three lines (`tar`, `chmod`, `rm`) and adds comment lines. The name-only AC held at that point for `apps .github plugins scripts`: exactly the two files. A pre-merge review-round commit (1785144603, after the ADR-241 trio census flagged the test) moved the test's Python checkers to a third file, `cloud-init-inngest-doppler-checks.py` (CTO ruling T5). Phase 3 items 4 to 9 are delegated to CI (operator: "rely on CI"), with Infra Validation `deploy-script-tests` read by hand before merge: every failing suite must fail identically on main. The Phase 4 gate and the two post-merge items are read at merge time and after it.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent consulted twice on 2026-12-01 with the measurements; rulings T2 to T4 are in `decision-challenges.md`. No user-facing surface, so no
Product/UX gate. The GDPR gate does not fire: no schema, auth flow, API route or new processing.

## Test Scenarios

See "Addendum: test design as shipped" below; the R1 to R6 table above is superseded by it. No end-to-end boot: the production host boots this only at the replace this PR does not run.

## Sharp Edges

- 4 B of margin over the floor. Re-measure after every edit and after every sync with main.
- Do not put the test in an `inngest*` file: it starts the mint workflow on merge.
- Do not add `--retry-max-time`.
- `assert` uses `eval`: never pass the curl line into a condition.
- A `## User-Brand Impact` section that is empty, placeholder or has no threshold fails `deepen-plan` Phase 4.6.

## References

#12742; PR 13256; PR 13153 (stays unmerged); #10431; ADR-100; `2026-09-21-curl-retry-flags-...` learning.

## Addendum: test design as shipped (2026-12-01, review of PR #13292)

Three targeted review rounds each found a new way to change the boot shell around the Doppler item while a source-level hand parser
stayed green (extra lines, earlier-item shell state, whitespace and Unicode after `\`). The escalated panel ruled the class fix: pin the
structure on the parsed render, where cloud-init's own parser has already run, and keep only a small terraform-free floor at source.

- NIC-G1 rendered rows (terraform-gated; CI requires terraform): the top-level keys are a closed set; every runcmd item up to and
  including the Doppler item equals its pinned text exactly (raw strings, no strip); nothing later in runcmd, in packages or in
  write_files fetches, writes or shadows the CLI or a command its item runs. Rendered inventory 16 -> 18.
- DD-R1: the download, joined and version lines occur once each, byte for byte. DD-R2: no other source line names the surface.
- DD-R3/DD-R4: the shipped and old download lines against a 127.0.0.1 stub that redirects and answers 618 once (requests 4 and 2).
- DD-R5: the joined line on a synthesized archive, good and bad checksum. DD-R6: the helper's rewrite guards, one case per guard.
- The AC6 tag rows count as conditional and carry their own count; `BOOTSTRAP_MIN_ASSERTIONS` = 221, exact.
- Residuals (stated in the test header): side effects inside scripts the pinned items call, write_files content that runs later, a
  network-reaching argument added to the helper's constants in lockstep, glob, quote or variable spellings of the CLI's paths in later
  runcmd items, a direct `Script()` construction.

Postscript, 2026-12-02 (#13315): the 221 and 18 above predate the helper split made inside PR #13292; for the counts as shipped read
the `BOOTSTRAP_MIN_ASSERTIONS=` line and its floor-history comment, and the expected count in the `NIC-G1 anti-vacuity (rendered
rows)` assert, both in cloud-init-inngest-bootstrap.test.sh.
