---
title: "fix(ci): bound and retry the apt calls of the bubblewrap/socat install step"
date: 2026-12-05
slug: fix-ci-apt-bound-retry-bubblewrap-socat
branch: feat-one-shot-13512-ci-apt-bound-retry
issue: 13512
closes: 13512
type: bug
priority: p2-medium
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
lane: cross-domain
---

# fix(ci): bound and retry the apt calls of the bubblewrap/socat install step

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-05
**Sections enhanced:** Proposed Solution (helper and callers), Phase 1 fixture design, Guard Contract, Research Reconciliation, Scope Check, Sharp Edges, References; new Network-Outage Deep-Dive.
**Agents used:** `best-practices-researcher` (apt 2.7.14 source, `actions/runner-images` scripts, coreutils `timeout`, sudo), `test-design-reviewer`, a mechanical consistency and verify-the-negative sweep, and `soleur:engineering:cto` (forks A-F). Halt gates 4.6, 4.7, 4.8, 4.11 and 4.12 passed. 4.5 fired and is answered below. 4.9, 4.10 and 4.13 do not apply.

### Key Improvements

1. **Mirror failover now fits inside the per-call cap.** apt's http timeout is idle-based, and apt moves to the next mirrorlist entry only after `Retries` transient failures. The issue's Retries=3 / Timeout=30 (about 127 s per mirror) would lose to the 90 s kill on every attempt, so the helper would retry the stalled azure mirror three times. Retries=1 / Timeout=15 (about 31 s per mirror, the image's own values) lets one call reach `archive.ubuntu.com` and `security.ubuntu.com` (CTO fork D).
2. **The fixture suite can no longer pass vacuously.** Every call is logged as an exact `sudo timeout:<g>/<c> <stage>` triple, stubs log before refusing, and R8 compares ordered argv. The constants are parsed with anchored number-only regexes and compared with integer arithmetic. W2 counts the blocks it examined, and R4's worst case is recomputed from the trace. `APT_ROOT` is pinned to a fixture tree, and the output-passthrough and R14 assertions are tightened.
3. **Step ceilings are settled per site.** Both `ci.yml` steps and the probe get 14 min, and the probe job goes from 65 to 70. The monitor steps get none, and a pin beside the mintwatch check keeps it that way (CTO forks A-C).
4. **Precedent alignment.** Attempts are derived from the backoff array, as in `tf-init-retry.sh`.

### New Considerations Discovered

- `--error-on=any` and `DPkg::Lock::Timeout` were both evaluated against apt source and rejected, each with a named trigger to revisit (CTO forks E and F).
- Stale references from the review round were fixed: the `INT TERM` trap, an `R1-R14` range, misquoted convention text, and step-header insertion points.

## Overview

The CI step that installs bubblewrap and socat runs `apt-get update` and `apt-get install` with no
per-call bound, no retry and no step timeout. Two merge-queue removals on 2026-12-04 trace to it: one
run where the index refresh came back without the Ubuntu archive (install exit 100), and one where
the refresh stalled for 34 minutes until the job ceiling cancelled it. This plan bounds each apt call,
retries the update+install pair a small number of times, caps the step, and prints a failure marker
that names the mirror as the cause.

The fix is one shared helper, `.github/scripts/apt-install-retry.sh`, called from all five
byte-identical copies of the step (two in `ci.yml`, two in `main-health-monitor.yml`, one in
`scheduled-real-sdk-ask-probe.yml`), plus a bash-only stub-driven fixture suite that runs in the
required `guard-script-fixture-tests` check. It follows the shape of `.github/scripts/tf-init-retry.sh`
(#12742), the repo's most recent retry helper.

## Network-Outage Deep-Dive

The deepen-plan Phase 4.5 gate fired on "timeout" in the Overview. The checklist's layers are written for a host we operate. Here the failing hop is a third-party package mirror reached from an ephemeral GitHub-hosted runner. No layer below is a hypothesis this plan needs to close before implementation:

1. **L3 firewall allow-list.** Opt-out: no firewall we control sits on the path. GitHub-hosted runners have open egress, and the mirrors are public. Artifact: run 47252875842's log shows TCP connections succeeding (`Get:` lines, then a stall mid-transfer), not connect refusals.
2. **L3 DNS / routing.** Opt-out: both failing runs resolved the mirror hostnames. Artifact: run 47252875842 fetched from `azure.archive.ubuntu.com`, then from `archive.ubuntu.com` through the mirrorlist fallback, before the stall.
3. **L7 TLS / proxy.** Not applicable as a cause. A TLS failure prints an `E:`/`W:` line and fails fast; neither run printed one.
4. **L7 application (the mirror).** Verified as the failure layer, from run logs (no SSH; `gh run view --log`). Failure 2 is a mid-transfer stall on the fallback mirror. Failure 1 is an update that exited 0 having printed only `packages.microsoft.com` index lines. The helper cannot fix a mirror. It bounds each call, retries the pair, and names the cause.

## Research Reconciliation — Spec vs. Codebase

| Brief / issue claim | Reality (measured) | Plan response |
|---|---|---|
| The step appears twice, in `ci.yml` | Five identical copies: `ci.yml` (test-webplat, test-webplat-mutations), `main-health-monitor.yml` (test-webplat, test-webplat-mutations), `scheduled-real-sdk-ask-probe.yml` (probe, under a shorter step name). `main-health-monitor.yml`'s header says its legs mirror `ci.yml`'s toolchain | Fix all five through the shared helper (CTO ruling 2). Other, different apt steps go to follow-up #13582 |
| "There is no ... fallback mirror" (issue body) | The runner image already uses `mirror+file:/etc/apt/apt-mirrors.txt`; in run 47252875842 apt fell back from `azure.archive.ubuntu.com` to `https://archive.ubuntu.com` by itself, and the stall happened **on the fallback** | No mirror-switching code (CTO ruling 5). A fresh attempt is what recovers |
| Reuse an existing apt retry helper if one exists | `apps/web-platform/infra/lib/apt-bounded.sh` exists but is container-only (shared host budget dir mounted into fixture containers, return-code contract for skip-eligible suites). `web-platform-release.yml` "Install psql" has an untested inline 3-attempt loop | Reuse the *measurements* of `apt-bounded.sh` (90 s attempt cap; "a fresh attempt succeeded in about 15 s") and the *shape* of `tf-init-retry.sh`; do not source `apt-bounded.sh` |
| `Acquire::http::Timeout` bounds a stall | Run 47252875842 produced no output for 34 min although the image pins an http(s) timeout | apt's `Acquire::http(s)::Timeout` is an idle timeout (no socket activity), not a transfer cap, and apt fails over to the next mirrorlist entry only after `Retries` transient failures (apt 2.7.14 `methods/http.cc`, `acquire-worker.cc`). The outer `timeout` is the hard bound. The Acquire values are chosen so failover fits INSIDE it: Retries=1, Timeout=15 is about 31 s per mirror, so azure → archive → security can all be tried within one 90 s call; the issue's Retries=3, Timeout=30 is about 127 s, so the 90 s kill would land first and every attempt would restart at the stalled azure mirror (Ruled by CTO agent, 2026-12-05, fork D) |

## Research Insights

### Premise Validation

- #13512 is OPEN (`gh issue view 13512`), labels `type/bug`, `priority/p2-medium`, `domain/engineering`, `meta/machinery`, milestone "Post-MVP / Later".
- Both cited runs verified from their logs (`gh run view <id> --log-failed` / `--log --job`):
  - **47235704276**, `test-webplat-mutations (home-census-mutations)`: `apt-get update` printed only three `packages.microsoft.com` Get lines and `Fetched 1723 kB`. There was no `Get:1 file:/etc/apt/apt-mirrors.txt Mirrorlist` line and no Ubuntu archive line of any kind. Update exited 0; install then failed with `E: Unable to locate package bubblewrap` / `socat`, exit 100. Step lasted 3 s.
  - **47252875842**, `test-webplat (2/2)`: mirrorlist read, `Ign:` on every `azure.archive.ubuntu.com` index, fallback to `https://archive.ubuntu.com`, InRelease files fetched by 02:38:22Z, then no output until `The operation was canceled` at 03:12:01Z (the job's `timeout-minutes: 35`, `ci.yml` job header).
- Healthy baseline (same run, `test-webplat (1/2)`): update about 6 s (`Fetched 14.0 MB in 1s`), install `Need to get 425 kB`, the whole step 12-30 s across 10 sampled jobs. bubblewrap and socat are listed under `The following NEW packages will be installed`, so they are **not** preinstalled on ubuntu-24.04 (rules out the skip-if-present fix of learning 2026-08-19).
- Collision pre-check (`collision-precheck.sh 13512`): the only open PR naming #13512 is #13577, this branch's own draft. The foreign `test-all.sh` process belongs to an unrelated worktree (#13559). Clean.
- #12549 (test-infra docker fixture apt starvation) and #9740 (rls-authz-fuzz installs a preinstalled psql) are OPEN and cover different sites; not touched here.

### Property List (Phase 0.6b)

1. **P1 — bounded:** no apt call in the step can run longer than a fixed cap, and the step as a whole cannot outlive a declared ceiling (the issue's "a hang fails in minutes instead of burning a queue slot for half an hour").
2. **P2 — transient-tolerant:** a transient mirror failure of either shape seen on 2026-12-04 (update stall, or update-ok-then-install-100) is retried with a fresh update, so one bad cycle does not fail the step.
3. **P3 — legible failure:** when retries are exhausted, the step's log carries one `::error` annotation and one grep-able marker that name the apt mirror as the cause, the failing stage, the last exit code, and enough of the runner's apt source configuration to tell "archive missing from sources" (failure 1) from "mirror stalled" (failure 2).
4. **P4 — uniform:** every copy of this step gets P1-P3, so `main-health-monitor.yml` (which mirrors `ci.yml`) cannot drift from the merge-queue path.

### Cut List (Phase 0.6b)

- **Own mirror fallback (sed azure to archive.ubuntu.com)** → P2 → already covered by the image's `apt-mirrors.txt` mirrorlist; the stall was on the fallback mirror.
- **`apt-get update --error-on=any`** → P2 → buys nothing for either observed failure (neither printed an error line); the install-stage rc 100 already triggers the pair retry. Adds a red path on `packages.microsoft.com` flakes.
- **Skip-if-present guard** → none of P1-P4 → packages are not preinstalled; dead branch.
- **Reusing `apt-bounded.sh`** → P1/P2 → its shared-budget-dir contract is built for container fixtures; the host step needs none of it.
- **Caching `.deb` files via `actions/cache` or a third-party apt-cache action** → P2 → adds a cache-service dependency and a supply-chain surface; a cache miss still needs the mirror. Not needed once P1/P2 hold.

### Relevant files

- `.github/workflows/ci.yml` — step at the `test-webplat` job (name "Install bubblewrap (C4 render sandbox) and socat (SDK sandbox startup check)", right after "Install likec4 CLI") and at the `test-webplat-mutations` job (same name, gated `if: steps.detect.outputs.run_battery != 'false'`).
- `.github/workflows/main-health-monitor.yml` — same step in its `test-webplat` and `test-webplat-mutations` legs.
- `.github/workflows/scheduled-real-sdk-ask-probe.yml` — "Install bubblewrap and socat (SDK sandbox startup check)", `if: steps.should-run.outputs.run == 'true'`, `shell: bash`.
- `.github/scripts/tf-init-retry.sh` + `.github/scripts/test/test-tf-init-retry.sh` — the template (stub-first PATH, real outer `timeout`, `eq` helper with instrument self-test, `MIN_ASSERTIONS` floor, wiring rows that read the callers).
- `.github/scripts/test/run-all.sh` — globs `test-*.sh`; `MIN_SUITES=19` equals today's suite count. `.github/scripts/test/test-rls-fuzz-ghcr-resilience.sh` (row `wiring:min-suites-floor`) asserts `MIN_SUITES >= real suite count`, so a new suite without a floor bump reds that row.
- `.github/workflows/pr-quality-guards.yml` — job `guard-script-fixture-tests` runs `bash .github/scripts/test/run-all.sh`; folded into the `quality-guards` umbrella (`scripts/required-checks.txt`).
- `plugins/soleur/test/ci-webplat-mutations-skip.test.sh` — pins the mutations-job step **name** and its exact `if:` line, and requires every post-detect step to carry the `!= 'false'` gate. Name and gate stay byte-identical; a `timeout-minutes:` key is allowed.
- `plugins/soleur/test/main-health-monitor-workflow.test.sh` check (6) — reads the first 8-space `timeout-minutes:` in each leg job as that leg's suite-step ceiling, and the same file states the convention behind it (next to the mintwatch step): "check (6) pins the job ceiling at sum(step ceilings)+15, so a timed step silently breaks the derivation — the bounded part is the `timeout`-wrapped gh call inside". So the monitor's two helper steps carry **no** step ceiling; the helper's internal caps bound them, and check (6) is not edited; a new pin beside the mintwatch check forbids a future apt-step ceiling (plan review Kieran P1 / code-simplicity; Ruled by CTO agent, fork A).
- `plugins/soleur/test/real-sdk-ask-probe-workflow.test.sh` — requires `bubblewrap`, `socat` and `kernel.apparmor_restrict_unprivileged_userns=0` in the probe job's joined run text (the helper argv keeps `bubblewrap socat`); its timeout checks select by `id: probe`, so a step timeout on the apt step does not affect them.
- `.github/workflows/web-platform-release.yml` CI-budget awk reads only 4-space job-level `timeout-minutes` from `ci.yml`; an 8-space step key does not move it.
- `.github/CODEOWNERS` — the tf-init helper pair has entries; add the new pair the same way.

### Institutional learnings applied

- `2026-08-19-the-install-step-that-hung-was-installing-something-already-there.md` — check preinstall first; done (not preinstalled).
- `2026-10-02-a-shared-apt-budget-must-be-charged-in-apt-seconds-and-a-count-census-is-not-a-binding.md` and `apps/web-platform/infra/lib/apt-bounded.sh` header — a count of retries is not a time bound; one stalled cycle in three, a fresh attempt recovers in about 15 s; a kill mid-dpkg leaves "dpkg was interrupted" for the next attempt (hence the bounded `dpkg --configure -a` before a retry).
- `2026-12-01-my-rows-accepted-a-refusal-for-a-cause-they-did-not-name.md` (the #12742 tf-init precedent) — a stub returning the same rc on every attempt cannot prove the **last** attempt's rc is propagated; rows must assert exact message text and call counts, not "any non-zero".
- `2026-10-22-a-verdict-function-inside-command-substitution-cannot-exit-...` and `2026-07-27-the-subshell-bug-i-was-fixing-bit-me-three-more-times.md` — keep attempt counters and `exit` out of `$( )`; capture with `|| rc=$?`.
- `2026-09-21-curl-retry-flags-turn-a-throttled-emit-into-success-...` — stubs must be at least as strict as the real tool: refuse any argv they were not told to expect (exit 64), so a drifted call cannot pass by luck.
- `best-practices/2026-07-18-deploy-script-tests-at-budget-timeout-and-infra-pr-ci-gotchas.md` and `best-practices/2026-06-30-adaptive-ci-poll-gate-wall-clock-ceiling-not-attempt-count.md` — the step ceiling keeps at least 20% headroom over the helper's computed worst case, because a runner hard-kill emits no `::error`.
- `2026-03-20-github-actions-error-annotations-require-runner.md` — `::error` must be written to the step's own stdout.
- `2026-05-12-pgid-inheritance-and-bash-trap-defer-on-foreground-commands.md` — bash defers a trap until the foreground child returns, so the per-call `timeout -k` is the real backstop; the helper's `trap 'exit 130' INT` only prevents the *next* attempt from starting.
- `sudo(8)` "Signal handling" (read locally): sudo relays TERM to its command but cannot relay SIGKILL. Hence `sudo -n timeout -k 10 90 apt-get` (timeout runs as root and is apt's direct parent) and never `timeout ... sudo apt-get` (CTO ruling 3).

### External research

Skipped: strong local precedent (`tf-init-retry.sh`, `apt-bounded.sh` measurements, both failure logs). Functional-overlap discovery found no community tool covering this (closest: generic GitHub Actions template skills).

## Proposed Solution

[Updated 2026-12-05 after plan review: see `## Plan Review Revisions`.]

### Helper: `.github/scripts/apt-install-retry.sh <package>...`

Behaviour (the fixture suite pins each line):

- `set -uo pipefail` (no `-e`, the repo convention for retry loops).
- **Constants declared once, `readonly`, at the top**, and read by the fixture suite rather than restated in it: `APT_CALL_CAP=90`, `APT_KILL_GRACE=10`, `APT_REPAIR_CAP=20`, `APT_BACKOFF=(10 20)`. The attempt count is derived, never declared: `attempts=$(( ${#APT_BACKOFF[@]} + 1 ))`, exactly as `tf-init-retry.sh` derives it from its `backoff` array (precedent diff, deepen-plan), so attempts and backoff cannot disagree and `set -u` can never hit an unbound backoff element. One constant per line, no trailing comment on the declaration line (the suite's parser is anchored). The suite derives the worst case from these and checks every timed caller against it (W2), so raising a cap without raising the step ceiling reds the suite.
- `trap 'exit 130' INT` (INT only, exactly as `tf-init-retry.sh`). Why it is needed: a non-interactive bash that receives SIGINT while waiting on a foreground child which did NOT get the signal keeps going after the child returns (bash's wait-and-cooperative-exit rule), so without the trap the loop would start the next attempt. TERM keeps bash's default disposition, which ends the helper at once. Cancel latency on INT is therefore bounded by the current call's cap (at most 100 s); the runner's process-tree kill is the hard stop. R14 models this order: the `sleep` stub signals the helper, returns, and the trap fires before the next attempt.
- Up to **3 attempts**. Before attempts 2 and 3: `sudo -n timeout -k 10 20 dpkg --configure -a || true` (repairs a dpkg interrupted by a previous kill; a no-op on a clean system).
- Each attempt, in order, stopping at the first non-zero:
  - `sudo -n timeout -k 10 90 apt-get -o Acquire::Retries=1 -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 update`
  - `sudo -n timeout -k 10 90 apt-get -o Acquire::Retries=1 -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 install -y --no-install-recommends "$@"`
- Any non-zero rc of either call fails the **attempt**, and the next attempt re-runs **update** too (that is the only lever a retry has on failure 1, where update exited 0 without the archive. Whether failure 1 is transient is a hypothesis the evidence does not settle: if it is a per-runner source misconfiguration, all three attempts fail and the inventory names it. CTO ruling 9 sets the follow-up trigger: two or more runs printing `no Ubuntu archive source configured` switch the helper to fail-fast).
- Between attempts: `::warning::apt <stage> attempt <n>/3 exited <rc>; retrying in <s>s`, then `sleep 10`, then `sleep 20`.
- On exhaustion, to stdout, in this order (marker first, so no inventory defect can ever hide it):
  - `::error title=apt mirror unavailable::apt <stage> failed on all 3 attempts (last exit <rc>: <cause>). The runner's Ubuntu package mirror is unreachable or stalled; this is not a test failure (#13512).` where `<cause>` is `stalled, cut by the 90s cap` for 124/137, `apt error (see the apt output above)` for 100, and `unexpected exit` otherwise.
  - one line `APT_MIRROR_UNAVAILABLE stage=<stage> rc=<rc> attempts=3` (the key=value form the discoverability probe and any log grep key on).
  - a sources inventory. Roots come from one knob, `APT_ROOT` (default empty, so `/etc/apt` and `/var/lib/apt/lists`; the suite points it at a fixture tree). Globs are expanded under `shopt -s nullglob` and every path is tested with `[[ -r ]]` before it is read, so an absent directory yields no lines rather than a literal `*.sources` operand; the inventory never calls `exit` or `return` (the helper has no `-e`, so `|| true` alone protects nothing):
    - `APT_SOURCES <uri>` for each `URIs:` value in `${APT_ROOT}/etc/apt/sources.list.d/*.sources` and each `deb` line URI in `sources.list` / `sources.list.d/*.list`;
    - `APT_SOURCES no Ubuntu archive source configured` when **no source entry** points at an `archive.ubuntu.com` host or at a `mirror+file:` mirrorlist. The verdict comes from the source entries only: the existence of `apt-mirrors.txt` does not count, because the image ships that file even when no source points at it (CTO devex review F1, Kieran P1);
    - `APT_LISTS archive_indexes=<n>`: the number of `*archive*Packages*` files under `${APT_ROOT}/var/lib/apt/lists` — what apt actually downloaded, which separates "source missing" from "fetch skipped" for failure 1.
- Exit with the **last** attempt's rc.

**Research insights (deepen-plan, apt 2.7.14 source + `actions/runner-images` scripts).**

- The runner image already writes `/etc/apt/apt.conf.d/zz-retries` (`Acquire::Retries "1"`, http(s) `Timeout "15"`) and points `/etc/apt/sources.list.d/ubuntu.sources` at `mirror+file:/etc/apt/apt-mirrors.txt` (azure priority 1, `archive.ubuntu.com` 2, `security.ubuntu.com` 3). The helper passes the same values explicitly so its behaviour does not depend on an image file that can change without notice (CTO fork D). The healthy 12-30 s baseline was measured under these values.
- `apt-get update` exits 0 when every failure is transient and 100 on a non-transient error. `--error-on=any` is not added: the install-stage rc 100 already re-runs the pair, and the flag would fail the step on a flaky source the step does not need, such as `packages.microsoft.com` (CTO fork E, confirms ruling 4).
- apt's locks are fcntl locks, so a killed apt releases them. The image disables the `apt-daily*` timers and purges `unattended-upgrades`, so no `DPkg::Lock::Timeout` is added. Trigger to revisit: a CI log line `Could not get lock /var/lib/dpkg/lock-frontend` on these steps, which would add `-o DPkg::Lock::Timeout=10` to install only (CTO fork F).
- GNU `timeout` exits 124 when the child ends on TERM and 137 when `-k` had to KILL it. sudo cannot relay SIGKILL, so `timeout` must be sudo's child, as specified.

No zero-argument guard: every caller passes literal package names (W1 pins them) and the line bought no property (code-simplicity review).

Worst case: 3 × (100 + 100) + (10 + 20) + 2 × 30 = **690 s**. Required ceiling for a timed caller: ⌈1.2 × 690 / 60⌉ = **14 min** (840 s, ≥ 20% headroom per the learning). The slowest run that still succeeds is about 11.2 min (two failed attempts at the caps, the two sleeps and two repairs, then a third attempt whose two calls each finish just under the cap: about 670 s; corrected at review from 8.5 min); one stall then a good attempt is about 2-4 min.

### Callers (all five)

Each step keeps its name, `if:` and `shell:` lines byte-identical, and its body becomes:

```yaml
        run: |
          set -euo pipefail
          bash .github/scripts/apt-install-retry.sh bubblewrap socat
          sudo -n sysctl -w kernel.apparmor_restrict_unprivileged_userns=0 || true
          bwrap --version
```

**Step ceilings — where they go and where they must not:**

| Site | Step `timeout-minutes` | Why |
|---|---|---|
| `ci.yml` test-webplat (job 35 min, no other step ceiling) | `14`, inserted directly after the step's `name:` line (this step has no `if:` or `shell:` line) | the merge-queue path the issue names ("Give the step its own `timeout-minutes`"); 14 + measured suite (about 17 min) stays under 35 |
| `ci.yml` test-webplat-mutations (job 45 min) | `14`, after the `if:` line | same; the job's comment "Job-level only, no step ceiling — the shard-totality-mutations shape this job copies." is updated in the same edit to say the battery step has no ceiling and the apt step carries its own 14-min cap (#13512) |
| `scheduled-real-sdk-ask-probe.yml` probe (job 65 → **70**, probe step 50) | `14`, after `if:` / `shell:` | Ruled by CTO agent, 2026-12-05, fork B: at 65 the slow-apt-success path (about 3 min setup + 8.5 min apt + 50 min probe) leaves about 3.5 min for the always-run "Record that the probe measured" and "Upload the redacted probe output" steps, and a job-level kill skips them; 70 restores the margin. The file has no sum-of-steps derivation, and its test checks only 0 < probe step < job and job − probe ≥ 5 (70 − 50 = 20) |
| `main-health-monitor.yml` both legs | **none** (Ruled by CTO agent, 2026-12-05, fork A) | that file's own convention, pinned in `main-health-monitor-workflow.test.sh` next to the mintwatch step: "check (6) pins the job ceiling at sum(step ceilings)+15, so a timed step silently breaks the derivation — the bounded part is the `timeout`-wrapped gh call inside". The helper's internal caps bound these two steps to 690 s; check (6) and the job ceilings (50, 65) are left untouched, and a new pin in that test file (next to the mintwatch check) asserts each webplat leg's apt step calls the helper and carries no `timeout-minutes:` |

The two `ci.yml` copies are the merge-queue path. The `main-health-monitor.yml` copies stop a mirror stall from becoming a silent `cancelled` leg (that workflow's "defect A" notes a timeout files nothing; a helper failure is a red step with an `::error`, which its filer does report). The `scheduled-real-sdk-ask-probe.yml` copy is the fifth identical body.

## Files to Create

- `.github/scripts/apt-install-retry.sh` (mode 100755, like `tf-init-retry.sh`)
- `.github/scripts/test/test-apt-install-retry.sh` (mode 100755)

## Files to Edit

- `.github/workflows/ci.yml` — the two bubblewrap/socat steps (test-webplat, test-webplat-mutations): body + `timeout-minutes: 14`; refresh the test-webplat-mutations job comment that says "no step ceiling".
- `.github/workflows/main-health-monitor.yml` — the two bubblewrap/socat steps: body only, no step ceiling.
- `.github/workflows/scheduled-real-sdk-ask-probe.yml` — the "Install bubblewrap and socat (SDK sandbox startup check)" step: body + `timeout-minutes: 14`; the probe job's `timeout-minutes: 65` → `70`, with its derivation comment updated.
- `plugins/soleur/test/main-health-monitor-workflow.test.sh` — one new check beside the mintwatch (MW) check: in each webplat leg, the step whose `run:` calls `.github/scripts/apt-install-retry.sh` exists and carries no `timeout-minutes:` (so a future step ceiling cannot silently become the value check (6) reads). Check (6) itself is not edited.
- `.github/scripts/test/run-all.sh` — `MIN_SUITES=19` → `20`, with the one-line history note the file keeps ("20 with test-apt-install-retry.sh (2026-12-05, #13512)").
- `.github/CODEOWNERS` — entries for the two new files, next to the tf-init pair.

## Implementation Phases

### Phase 1 — RED: the fixture suite first

Write `.github/scripts/test/test-apt-install-retry.sh` against the design above, before the helper exists (it must fail on "helper not found" and, once a stub helper exists, on every row). Structure copied from `test-tf-init-retry.sh`: `assert_fixture_dir`, `eq` with instrument self-test, stubs in `$TMP/bin` first on PATH, each helper run wrapped in the REAL `timeout -k 2 20` so a lost bound cannot hang the suite, `env --default-signal=INT` for the cancel row, `MIN_ASSERTIONS` floor set to the green count. Bash and awk only (run-all.sh contract).

The suite reads the helper's `readonly` constants with anchored, number-only captures — `^readonly APT_CALL_CAP=([0-9]+)$` (likewise `APT_KILL_GRACE`, `APT_REPAIR_CAP`) and `^readonly -a APT_BACKOFF=\(([0-9]+( [0-9]+)*)\)$` — and requires `grep -c` of each declaration to equal exactly 1; any miss or duplicate is FATAL (exit 1 before any row), never an empty value fed to a comparison (`[[ 840 -ge "" ]]` is true, and `(( x >= 1.2*y ))` is a bash syntax error that returns 1). All arithmetic is integer: the W2 bound is `10 × N × 60 ≥ 12 × W`. An instrument block asserts the derived worst case W equals 690 today and that the comparator passes N=14, fails N=11, and goes FATAL on an empty W. It then builds the expected update and install argv strings ONCE at the top; the `timeout` stub, the `apt-get` stub and R8 all use those strings, so an `Acquire::` change is one edit in the helper plus none in the suite.

Stubs (each appends its entry to ONE shared ordered log `$TMP/all.calls` BEFORE checking its argv — as `REFUSED:<argv>` when it then refuses with exit 64 — and every row asserts zero `REFUSED` lines. `sudo` writes `sudo`, `timeout` writes `timeout:<grace>/<cap>`, and `apt-get`/`dpkg` write `update`, `install` or `dpkg`, so each apt or dpkg call appears as the exact triple `sudo timeout:10/90 update`. The rows below abbreviate a triple to its last word (`update`); the suite compares the FULL triples, so a call that drops `sudo -n` or the `timeout` wrapper, or swaps their order, changes the log):

- `sudo`: requires `$1 == -n`, records, `shift`, `exec "$@"`.
- `timeout`: requires `-k <grace> <cap> apt-get …` or `-k <grace> <repair-cap> dpkg --configure -a` with the helper's constants, records, `shift 3`, `exec "$@"`.
- `apt-get`: requires exactly the update argv or the install argv for the packages the row passed; per-stage failure scripting via env (`UPD_RC`, `INS_RC` = space-separated per-call rc lists, the last value repeats; `INS_STDERR`). On every call it also prints `STUB-OUT <stage> <n>` to stdout and, for install, `INS_STDERR` to stderr, so rows can prove apt's own output reaches the step log (the `::error` tells the reader to "see the apt output above").
- `dpkg`: requires `--configure -a`, records.
- `sleep`: records; on `SLEEP_INT=1` sends INT to the helper PID written before `exec` (never a looked-up parent).

The stubs replay the real tools' contracts: `timeout` exits 124 on a TERM cut and 137 when `-k` had to KILL; `sudo` returns its command's rc; `apt-get update` exits **0** on a partial fetch (failure 1), so R3 models update rc 0 then install rc 100; `apt-get` exits 100 on its own errors.

Every row runs through one `drive()` that sets `APT_ROOT` to a per-row fixture tree under `$TMP` (default: the R11 shape, one `mirror+file:` source and one archive index) and refuses to run if `APT_ROOT` is unset or outside `$TMP`, so no row ever reads the host's real `/etc/apt` (the suite runs on non-Ubuntu developer machines too).

Rows (each asserts rc, the exact shared ordered log, zero `REFUSED` entries, sleeps and exact annotation text):

| Row | Setup | Expected |
|---|---|---|
| R1 first try | all rc 0 | rc 0; log exactly two triples `update install` (a doubled or extra call fails); no sleep; zero `^::warning::` and zero `^::` lines; no `APT_` line |
| R2 update fails once | `UPD_RC="100 0"` | rc 0; log `update dpkg update install`; sleeps `10`; exactly one `^::warning::` line, `::warning::apt update attempt 1/3 exited 100; retrying in 10s` |
| R3 install fails once (failure-1 shape) | `UPD_RC=0 INS_RC="100 0"`, stderr `E: Unable to locate package bubblewrap` | rc 0; log `update install dpkg update install` (update re-run); one `::warning::apt install attempt 1/3 exited 100; retrying in 10s`; `STUB-OUT install 1` and the `INS_STDERR` text each appear in the captured output (apt output is not swallowed) |
| R4 exhaustion, table-driven over (last rc, stage, cause) | `UPD_RC=124` → (124, update, `stalled, cut by the 90s cap`); `UPD_RC=137` → (137, update, same cause); `UPD_RC=1` → (1, update, `unexpected exit`); `UPD_RC=0 INS_RC=100` → (100, install, `apt error`) | for each: rc = last rc; log has exactly 3 attempts and 2 dpkg repairs; sleeps `10 20`; exactly 2 `^::warning::` lines with exact text (`…attempt 1/3 exited <rc>; retrying in 10s` and `…attempt 2/3 exited <rc>; retrying in 20s`) and none after the third attempt; exactly one `::error title=apt mirror unavailable::apt <stage> failed on all 3 attempts (last exit <rc>: <cause>)…`; exactly one `APT_MIRROR_UNAVAILABLE stage=<stage> rc=<rc> attempts=3`; at least one `APT_SOURCES` line and exactly one `APT_LISTS` line exist, and line(marker) < line(first `APT_SOURCES`) by line number (an ordering check that cannot pass vacuously); one `STUB-OUT` line per apt call. For the install-stage case, the worst case recomputed from the TRACE (sum of `cap + grace` over every recorded `timeout:` entry plus the recorded sleeps, with every apt call assumed to hit its cap) equals the constants-derived W, tying W2's bound to what the loop actually runs |
| R5 last rc wins, install stage | `UPD_RC=0 INS_RC="124 137 100"` | rc 100 (not 124 or 137); stage `install`; cause `apt error` |
| R5b last rc wins, update stage | `UPD_RC="124 100 137"` | rc 137 (not 124); stage `update`; cause `stalled, cut by the 90s cap` |
| R8 argv | R1 (success) and the install-stage exhaustion case of R4 | the ordered apt-get argv file equals exactly the expected argv sequence (R1: update argv then install argv, two lines; exhaustion: three update/install pairs), not a `sort -u` set, so an extra call after a successful pair (mutation 8) or a doubled call is visible; every dpkg triple carries the repair cap |
| R9 package passthrough (must-PASS, non-canonical) | helper called with `jq` | install argv ends `--no-install-recommends jq`; rc 0 |
| R11 inventory, archive configured via mirrorlist only (must-PASS; the real runner shape) | `APT_ROOT` fixture: a deb822 `URIs: mirror+file:/etc/apt/apt-mirrors.txt` source, an `apt-mirrors.txt`, one `…archive…Packages` file; `UPD_RC=100` | `APT_SOURCES mirror+file:/etc/apt/apt-mirrors.txt`; `APT_LISTS archive_indexes=1`; no `no Ubuntu archive source configured` line |
| R12 inventory, archive absent (failure-1 signature) | `APT_ROOT` fixture: only a `packages.microsoft.com` source, no lists | `APT_SOURCES no Ubuntu archive source configured`; `APT_LISTS archive_indexes=0`; rc still the apt rc |
| R12b archive absent but the mirrorlist FILE exists | R12's fixture plus an `apt-mirrors.txt` that no source references | the `no Ubuntu archive source configured` line is still printed (the file's presence is not a source) |
| R13 inventory roots missing | `APT_ROOT` pointing at an empty dir under `$TMP` | marker and `::error` printed; `APT_SOURCES no Ubuntu archive source configured` and `APT_LISTS archive_indexes=0` printed; no line contains a literal `*`; rc still the apt rc |
| R14 cancel during a wait | `UPD_RC=100 SLEEP_INT=1` | rc 130; log exactly `update` (no dpkg, no install); zero `::error` and zero `APT_MIRROR_UNAVAILABLE` lines (the trap must not route through the exhaustion path) |
| W1 wiring census | every `.github/workflows/*.y*ml` (comment lines dropped first, as `test-tf-init-retry.sh` does); assert the glob matched more than 0 files | after joining backslash-continued lines, zero non-comment logical lines naming `apt-get` together with `bubblewrap` or `socat` in any workflow (the unclassified bucket; a split `apt-get install -y \` / `bubblewrap socat` is one logical line); at least 5 helper calls in total (the floor today's five sites set; no per-file split). The failure message names the remedy: "install bubblewrap/socat via `bash .github/scripts/apt-install-retry.sh <pkgs>`". Counts use `grep -c` compared to a number, never a negated `! grep` |
| W2 per-step body and ceiling | every step block (any workflow) whose `run:` contains `apt-install-retry.sh` | the number of step blocks examined equals the workflow-wide helper-call count (at least 5) and the number of timed helper blocks is exactly 3, so a delimiter that matches nothing cannot pass by examining zero blocks; each block contains no other `apt-get` token and exactly one helper call; in `ci.yml` and `scheduled-real-sdk-ask-probe.yml` the block carries `timeout-minutes: N` with `N × 60 ≥ 1.2 × worst case` computed from the helper's constants; anywhere a `timeout-minutes` is present it must satisfy that bound (the monitor's "no step ceiling" rule is pinned in `main-health-monitor-workflow.test.sh`, next to the check it protects) |
| W4 the helper exists when the step runs | every job containing a helper step | an `actions/checkout@` step precedes the helper step in the same job, and that checkout's `with:` block carries no `path:` (a relocated checkout would make the helper call exit 127 on every run). Verified true today for all five sites; the probe's `ref:` is the PR head or `github.sha`, both of which contain the helper |

(R6, R7, R10 and W3 of the first draft are folded into R4/R5b or cut; see `## Plan Review Revisions`.)

### Phase 2 — GREEN: the helper

Write `.github/scripts/apt-install-retry.sh` to the behaviour above; the header comment states the two failure shapes (run IDs), why the pair is retried, why `sudo -n timeout` and not `timeout sudo`, why `trap … INT`, the worst-case arithmetic next to the constants, and that no mirror switching is done because the image's mirrorlist already falls back. Run `bash .github/scripts/test/test-apt-install-retry.sh` until the helper rows pass; W1, W2 and W4 stay RED until Phase 3.

### Phase 3 — wire the five callers

1. Edit the five steps (body above; name, `if:`, `shell:` unchanged; `timeout-minutes: 14` on the two `ci.yml` sites and the probe site, inserted after each step's last header key (see Sharp Edges); none on the two `main-health-monitor.yml` sites), refresh the test-webplat-mutations job comment, and raise the probe job ceiling 65 → 70.
2. `plugins/soleur/test/main-health-monitor-workflow.test.sh`: add the apt-step pin (helper call present, no `timeout-minutes:`) beside the MW check; prove it reds by adding `timeout-minutes: 14` to one leg's apt step in a scratch copy.
3. `run-all.sh`: `MIN_SUITES=20` plus the history note.
4. `.github/CODEOWNERS`: two lines next to the tf-init pair.

### Phase 4 — verify

Run, from the worktree root, and require each green:

- `bash .github/scripts/test/test-apt-install-retry.sh`
- `bash .github/scripts/test/run-all.sh` (floor 20; `test-rls-fuzz-ghcr-resilience.sh` `wiring:min-suites-floor` green)
- `bash plugins/soleur/test/ci-webplat-mutations-skip.test.sh`
- `bash plugins/soleur/test/main-health-monitor-workflow.test.sh` (check (6) green because the monitor steps carry no step ceiling; the new apt-step pin green)
- `bash plugins/soleur/test/real-sdk-ask-probe-workflow.test.sh`
- `python3 .github/scripts/check-workflow-duplicate-keys.py` over the three edited workflows (same invocation `pr-quality-guards.yml` uses)
- `actionlint` on the three edited workflows if present locally (the `ci.yml` actionlint job runs it in CI regardless)
- `shellcheck .github/scripts/apt-install-retry.sh .github/scripts/test/test-apt-install-retry.sh`
- Mutation spot-check (not the whole matrix): in a scratch copy, apply Guard 1 rows 1, 3 and 5 and Guard 2 rows 1 and 5 one at a time and confirm the suite reds each; the remaining matrix rows map one-to-one onto named suite rows.

The three non-`ci.yml` call sites (Ruled by CTO agent, 2026-12-05, fork 10):

- `scheduled-real-sdk-ask-probe.yml` is **not** dispatched. Its `pull_request` trigger's `paths:` lists the workflow file itself, so this PR's edit already runs its probe job, and its issue filer is gated to `main` and non-`pull_request` events. Count that PR run's green helper step as the evidence.
- `main-health-monitor.yml` gets **one** branch dispatch in dry-run mode: `gh workflow run main-health-monitor.yml --ref feat-one-shot-13512-ci-apt-bound-retry -f dry_run=true`. `inputs.dry_run` skips the tracker filer, the tracker closer and the final Sentry check-in (their `if:` lines all carry `!inputs.dry_run`) and moves the run into its own concurrency group (`main-health-monitor-dry-run`), so it files nothing, closes nothing, sends no check-in and cannot delay the cron run. It is therefore not a production-mutating dispatch. Arm a watch on the run immediately after dispatch (`hr-dispatch-async-must-arm-watch`), then read both legs' bubblewrap step logs.
- W4 stays as a cheap static pin on checkout order; the dry run is what actually executes the helper at these sites before merge.

The live proof for the merge-queue path is the PR's own CI: both `ci.yml` legs run the helper on real runners. Read one healthy leg's step log and confirm one update, one install, no `::warning::`, and a step duration under 60 s (AC10).

## Plan Review Revisions

Headless plan review, 2026-12-05. Panel: DHH, Kieran, code-simplicity (eng), CTO devex lens (named panel), plus the Step 4.5 scoped advisor consult. Mechanical findings were applied; disagreements with existing CTO rulings and Taste items are recorded in `knowledge-base/project/specs/feat-one-shot-13512-ci-apt-bound-retry/decision-challenges.md`.

| # | Finding (source) | Disposition |
|---|---|---|
| 1 | Retargeting check (6) to `id: suite` would hide a broken sum-of-step-ceilings rule; the monitor test file states "check (6) pins the job ceiling at sum(step ceilings)+15, so a timed step silently breaks the derivation" (Kieran P1, code-simplicity) | Ruled by CTO agent (fork A): no step ceiling on the monitor steps; check (6) and job ceilings untouched; a pin in `main-health-monitor-workflow.test.sh` forbids a future apt-step ceiling (Guard 2 row 7) |
| 2 | "Archive configured" was keyed to the `apt-mirrors.txt` file, so the failure-1 signature would never print on real runners (CTO devex F1, Kieran P1) | Applied: verdict from source entries only; R11 uses the real `mirror+file:` shape; R12b added; `APT_LISTS archive_indexes` added |
| 3 | `\|\| true` protects nothing without `-e`; the real inventory risks are literal globs, early `exit`/`return`, and ordering (Kieran P2) | Applied: `nullglob` + `[[ -r ]]`; marker and `::error` printed first; Guard 1 row 6 rewritten |
| 4 | Pinned literals (`-k 10 90`, `14`) let a cap be raised past the ceiling with both edits green (CTO devex F3) | Applied: `readonly` constants read by the suite; W2 derives the 20%-headroom bound; Guard 1 row 11 |
| 5 | Exact 2/2/1 headcount trips routine edits; W3 duplicates `ci-webplat-mutations-skip.test.sh`; AC4 repeats W1 (DHH, CTO devex F4, code-simplicity) | Applied: floor `>= 5`, no per-file split, remedy text in the failure message; W3 and the hand-grep AC cut |
| 6 | R5-R7 one rc per block; no row checks the second warning or the update-stage last rc (DHH, CTO devex F5, Kieran P2) | Applied: table-driven R4 with exact warning counts/text; R5b added; argv strings defined once in the suite |
| 7 | Split-line bare installs evade a one-line census (Kieran P2) | Applied: continuations joined; Guard 2 row 5b |
| 8 | Probe job: 65 − 50 leaves too little headroom on the slow-apt path (Kieran P2) | Ruled by CTO agent (fork B): step ceiling 14 and job 65 → 70 |
| 9 | "About 4 min" recovery understated; AC10 vs Phase 4 duration mismatch (Kieran P2, DHH) | Applied: 8.5 min slowest success; one number (under 60 s) |
| 10 | Zero-argument guard and R10 buy no property (code-simplicity) | Applied: cut |
| 11 | Cut `trap … INT` and R14 (code-simplicity) | Rejected, partly: Kieran ran it — without the trap, bash finishes all 3 attempts after INT. Kept as `trap 'exit 130' INT` (the precedent's form); TERM left at bash's default, which ends the helper at once |
| 12 | Cut the sources inventory (DHH, code-simplicity) | Rejected: CTO ruling 9 depends on it, and finding 2 fixed the premise code-simplicity doubted. Recorded in decision-challenges |
| 13 | Cut the dpkg repair (code-simplicity) | Rejected: CTO ruling 8. Recorded |
| 14 | Annotation should carry the diagnosis and the action ("Re-queue the PR"), `::group::` per attempt (CTO devex F2) | Taste: recorded in decision-challenges; plan default unchanged |
| 15 | Failure 1 may be deterministic; verify the 3 non-`ci.yml` sites run the helper before merge (advisor) | CTO rulings 9 and 10: keep retry + inventory; dry-run monitor dispatch; W4 checkout-order row |

## Alternative Approaches Considered

| Approach | Why not |
|---|---|
| Inline retry loop in each of the five steps (the `web-platform-release.yml` psql pattern) | Five copies cannot be tested and will drift; copying is how this defect spread (CTO ruling 1) |
| Fix only the two `ci.yml` copies | `main-health-monitor.yml` mirrors `ci.yml`; leaving it unbounded keeps a silent `cancelled` leg on mirror days (CTO ruling 2) |
| Fold every other apt step in the repo into this PR | Different packages, off the merge-queue path, some already tracked (#9740, #12549). Tracked as **#13582** |
| `timeout … sudo -n apt-get` | KILL cannot cross the sudo privilege boundary; a TERM-ignoring apt would be orphaned holding the lock (CTO ruling 3) |
| `--error-on=any`, own mirror fallback, skip-if-present, apt `.deb` cache | See Cut List |
| No dpkg repair before a retry | A kill mid-dpkg makes every later apt call exit 100 ("dpkg was interrupted"); the repair is bounded and free on a clean system (CTO ruling 8) |

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The affected surface is CI. A broken helper would make the bubblewrap/socat step fail on every run, which reds `test-webplat` and the mutation legs and blocks every PR in the merge queue until reverted, delaying shipped fixes for users.
- **If this leaks, the user's data / workflow / money is exposed via:** no exposure vector. The helper handles no secrets, reads only `/etc/apt` configuration, and runs on ephemeral GitHub-hosted runners.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** CI-internal reliability change with no user data, credential or production surface; the worst outcome is a blocked merge queue, which is self-evident and reverted in one PR, so it does not reach `aggregate pattern`.

`threshold: none, reason: the edited workflows (ci.yml, main-health-monitor.yml, scheduled-real-sdk-ask-probe.yml) and .github/scripts files are outside the preflight sensitive-path regex and carry no credential or user-data handling.`

## Observability

```yaml
liveness_signal:
  what: "the helper's own success path: one update + one install, no ::warning line, in the step log of every test-webplat / test-webplat-mutations leg"
  cadence: "per CI run (every PR, merge-group and push run) and every main-health-monitor / real-sdk-ask-probe schedule"
  alert_target: "the GitHub Actions step annotation on the run; main-health-monitor's existing issue filer for its legs"
  configured_in: ".github/scripts/apt-install-retry.sh"
error_reporting:
  destination: "GitHub Actions run annotations (stdout ::error / ::warning), surfaced on the PR checks page and the merge-queue removal notice"
  fail_loud: "::error title=apt mirror unavailable::apt <stage> failed on all 3 attempts (last exit <rc>: <cause>) plus the line APT_MIRROR_UNAVAILABLE stage=<stage> rc=<rc> attempts=3"
failure_modes:
  - mode: "mirror stall on every attempt (update or install cut by the 90 s cap)"
    detection: "helper exits 124/137 with the APT_MIRROR_UNAVAILABLE marker; the step goes red in about 11.5 min instead of hanging to the job ceiling"
    alert_route: "PR checks / merge-queue removal notice; main-health-monitor files its usual red-leg issue"
  - mode: "runner index lacks the Ubuntu archive (2026-12-04 failure 1)"
    detection: "marker followed by APT_SOURCES no Ubuntu archive source configured"
    alert_route: "same as above"
  - mode: "transient stall or 100 that recovers"
    detection: "::warning::apt <stage> attempt <n>/3 exited <rc>; retrying in <s>s on a green step"
    alert_route: "visible on the run's annotations; no page"
  - mode: "helper or wiring regresses (bare apt-get returns, step timeout dropped, retry count changes)"
    detection: ".github/scripts/test/test-apt-install-retry.sh helper rows (R1-R5b, R8, R9, R11-R14) and wiring rows (W1, W2, W4) in the required guard-script-fixture-tests check"
    alert_route: "red required check on the PR that regresses it"
logs:
  where: "GitHub Actions job logs of ci.yml, main-health-monitor.yml and scheduled-real-sdk-ask-probe.yml runs"
  retention: "the repository's Actions log retention (GitHub default 90 days)"
discoverability_test:
  command: "grep -c 'APT_MIRROR_UNAVAILABLE stage=' .github/scripts/apt-install-retry.sh"
  expected_output: "1"
```

## Guard Contract

### Guard 1 — apt-install-retry fixture suite (helper behaviour)

**Property.** Every apt or dpkg call the helper makes runs under a root-side `timeout -k <grace> <cap>`, a failure of either apt call is retried as a fresh update+install pair at most `${#APT_BACKOFF[@]} + 1` times with the declared backoff, and exhaustion prints exactly one mirror `::error` and one `APT_MIRROR_UNAVAILABLE` marker before any inventory line and exits with the last attempt's rc.

**Assembly.** The chokepoint is the helper's single attempt loop in `.github/scripts/apt-install-retry.sh`; it is the only place in the five steps that may invoke `apt-get` or `dpkg`. The suite observes it through four recording stubs on PATH (`sudo`, `timeout`, `apt-get`, `dpkg`) plus `sleep`, and through ONE shared ordered call log (`$TMP/all.calls`) that every stub appends to. Every apt or dpkg call must appear in that log as the exact triple `sudo` → `timeout:<grace>/<cap>` → `<stage>`, so a call that skips either wrapper, or swaps them, changes the log every row compares. The constants are read from the helper itself, so the suite and the helper cannot disagree about the caps.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop `timeout -k …` from the update call | RED (R8: timeout-call count < apt-get + dpkg count) |
| 2 | Swap to `timeout -k 10 90 sudo -n apt-get` | RED (timeout stub refuses argv `sudo …`; R8) |
| 3 | Retry only `install` on install failure (no fresh update) | RED (R3 expects the log `update install dpkg update install`) |
| 4 | Loop 2 attempts (or stop at the first failure) | RED (R4 expects 3 attempts, sleeps `10 20`, 2 warnings) |
| 5 | Exit with the first rc instead of the last | RED (R5 expects 100 after `124 137 100`; R5b expects 137 after `124 100 137`) |
| 6 | Print the inventory before the marker, or `return`/`exit` from the inventory on a missing directory | RED (R4 ordering assertion; R13 rc and marker presence) |
| 7 | Guard's own dispatch: rename the suite out of the `test-*.sh` glob, or delete a row block | RED (`run-all.sh` `MIN_SUITES=20` floor; the suite's own `MIN_ASSERTIONS` floor) |
| 8 | Second member: the helper gains a second apt call (e.g. `apt-get upgrade`) after the compliant pair, unwrapped | RED (R8 `sort -u` of apt-get calls must equal exactly the two expected argv lines) |
| 9 | Order/lifetime: move the dpkg repair to after the update of the retry instead of before the attempt | RED (R2 asserts the ordered log `update dpkg update install`, not per-stub counts) |
| 10 | Classify "archive configured" by the existence of `apt-mirrors.txt` instead of by source entries | RED (R12b) |
| 11 | Raise `APT_CALL_CAP` to 120 without raising the `ci.yml` step ceilings | RED (W2: 10 × 14 × 60 < 12 × the recomputed worst case) |
| 12 | Drop `sudo -n` from the update call | RED (every row's exact triple log) |
| 13 | Send apt's output to `/dev/null` (or add `-qq`) | RED (R3 / R4 `STUB-OUT` and `INS_STDERR` presence) |

**Harness rows.**

- Suite edit that must RED: change the `eq` helper to always `pass` — the instrument self-test (`selftest-wrong` must fail) aborts with FATAL.
- Suite edit that must stay RED-capable: make the `apt-get` stub `exit 0` on unknown argv instead of 64. R8's exact-argv `sort -u` comparison does not depend on the stub's exit code, so mutation rows 1, 2 and 8 still red; the stub's refusal is a second line of defence.
- Suite edit that must RED: delete one `readonly` constant from the helper, or append a trailing comment to its line — the anchored constant reader goes FATAL instead of computing a worst case from an empty or polluted value.
- Must-PASS non-canonical input: R9 (a different package list), R2 (success on attempt 2) and R11 (archive configured only through `mirror+file:`, the real runner shape) must PASS; a guard that rejects every non-canonical shape fails them.

**Anchor.** One diff can still change the helper's constants and the step ceilings together. What makes a weakening visible outside the commit is CODEOWNERS on both new files (`.github/CODEOWNERS`) and the PR diff showing the literal change; W2 removes the old "two literals that must move together" hazard by deriving the bound instead of pinning `14`.

### Guard 2 — wiring census over the call sites

**Property.** No workflow step installs bubblewrap or socat except through the helper, every helper step is preceded in its job by a checkout that contains the helper, and every timed helper step's ceiling covers the helper's worst case with 20% headroom.

**Assembly.** The population is defined by content over the whole workflow tree, not by step name (the probe copy has a different name) and not by a file list: every non-comment logical line (backslash continuations joined) in `.github/workflows/*.y*ml` naming `apt-get` with `bubblewrap` or `socat` (must be 0 — the unclassified bucket), and every step block whose `run:` contains `apt-install-retry.sh` (at least 5, the floor today's sites set; today's census `grep -nE "apt-get.*(bubblewrap|socat)" .github/workflows/*.yml` returns exactly those 5 lines). The step block is delimited by `^      - ` lines, as in `test-tf-init-retry.sh`'s `init_steps`; the bodies are plain `run: |` blocks with no heredocs, so a scan over comment-stripped, continuation-joined text is sufficient (re-check if a body ever gains a heredoc).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Revert one `ci.yml` copy to bare `sudo -n apt-get update` / `install … bubblewrap socat` | RED (W1: one bare logical line; helper count 4 < 5) |
| 2 | Drop `timeout-minutes: 14` from one `ci.yml` helper step | RED (W2) |
| 3 | Second member: keep the helper call but add a bare `sudo -n apt-get install -y socat` after it in the same step | RED (W2: another `apt-get` token in a helper step) |
| 4 | Guard's own dispatch: point the census at a glob that matches nothing | RED (the census asserts the glob matched > 0 files and found >= 5 helper steps) |
| 5 | Add a sixth copy of the step, with a bare `apt-get install … bubblewrap socat`, in a workflow the guard has never seen | RED (W1 unclassified bucket) |
| 5b | Same, split across lines: `apt-get install -y \` then `bubblewrap socat` | RED (W1 joins continuations before matching) |
| 6 | Order: move a job's `actions/checkout` step below its helper step (or give it `path: src`) | RED (W4) |
| 7 | Add `timeout-minutes: 14` to a `main-health-monitor.yml` helper step | RED (the new apt-step pin in `main-health-monitor-workflow.test.sh`) |
| 8 | Drop `timeout-minutes: 14` from the probe helper step | RED (W2) |

**Harness rows.** Suite edit that must RED: typo the helper path in W1's pattern — the ">= 5 helper steps" floor reds. Must-PASS non-canonical input: the probe step's different name and its `shell: bash` line must not affect the census (it is selected by content).

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** `soleur:engineering:cto` ruled all eight design forks (recorded in `knowledge-base/project/specs/feat-one-shot-13512-ci-apt-bound-retry/decision-challenges.md`): shared helper with a stub-driven fixture; all five identical copies, other apt steps to one follow-up issue (filed as #13582); `sudo -n timeout` ordering; no `--error-on=any`; no own mirror fallback; 90 s / 10 s / 3 attempts / 10-20 s backoff; no skip-if-present guard; bounded `dpkg --configure -a` before a retry, with the step ceiling raised to cover it. CI-only change; no product, legal, marketing, finance, sales, operations or support implications.

No Product/UX gate: no UI-surface file in Files to Create or Files to Edit.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Bound and retry the two apt calls" [issue #13512] | helper loop (Phase 2), callers (Phase 3.1) | mapped |
| 2 | "`apt-get -o Acquire::Retries=3 -o Acquire::http::Timeout=30 update` inside a `timeout` with a short retry loop" [issue #13512] | helper per-call argv + `sudo -n timeout -k 10 90`, 3 attempts; values changed to Retries=1, Timeout=15 so mirror failover fits inside the 90 s cap (Ruled by CTO agent, fork D; the issue suggested the values, so this is a technical call) | mapped |
| 3 | "Give the step its own `timeout-minutes`, so a hang fails in minutes instead of burning a queue slot for half an hour" [issue #13512] | `timeout-minutes: 14` on the two `ci.yml` (merge-queue) steps and the probe step; the two monitor steps are bounded by the helper's internal caps for the reasons in the ceilings table; Guard 2 row 2 | mapped |
| 4 | "On failure, print a clear marker that names the mirror cause" [issue #13512] | `::error title=apt mirror unavailable` + `APT_MIRROR_UNAVAILABLE` + sources inventory | mapped |
| 5 | "Consider whether a shared script (e.g. under scripts/ci/) is preferable to duplicating the loop in both steps" [brief] | `.github/scripts/apt-install-retry.sh` (the repo's existing helper directory, not `scripts/ci/`, which does not exist) | mapped |
| 6 | "whether other workflows have the same pattern already solved (grep .github/ for existing apt retry helpers and reuse them)" [brief] | Research Reconciliation rows 3; Cut List (`apt-bounded.sh` not reusable) | mapped |
| 7 | "what test proves the behavior (this repo has workflow-lint / guard tests; find the convention)" [brief] | `.github/scripts/test/test-apt-install-retry.sh` under `run-all.sh` / `guard-script-fixture-tests` | mapped |
| 8 | "Do not modify .github/workflows/ci.yml or any non-plan file in this phase" [brief] | planning wrote only under `knowledge-base/project/plans/` and `specs/`; edits happen in `soleur:work` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `.github/scripts/apt-install-retry.sh` | asks 1, 2, 4, 5 | asked |
| `.github/scripts/test/test-apt-install-retry.sh` | ask 7 | asked |
| `ci.yml` two steps | ask 1 ("the two apt calls" in the step the issue names) | asked |
| `main-health-monitor.yml` two steps, `scheduled-real-sdk-ask-probe.yml` one step | — | inferred — justification: byte-identical copies of the same step; `main-health-monitor.yml` declares it mirrors `ci.yml`'s toolchain, so fixing only `ci.yml` creates drift (CTO ruling 2) |
| `run-all.sh` `MIN_SUITES` 19 → 20 | — | inferred — justification: enforcement contract; `test-rls-fuzz-ghcr-resilience.sh` reds when the floor is below the real suite count |
| `.github/CODEOWNERS` entries | — | inferred — justification: the Guard 1 anchor; mirrors the tf-init pair's entries |
| bounded `dpkg --configure -a` before a retry | — | inferred — justification: safety; without it a kill mid-dpkg turns every retry into a guaranteed exit 100 (CTO ruling 8) |
| sources inventory in the failure output | ask 4 ("names the mirror cause") | asked |

### Split Assessment

- Subsystems touched: 2 — `.github/` (workflows, scripts, CODEOWNERS), `plugins/soleur/test/`
- Planned files: 8 | Estimated changed lines: about 395 (helper about 80, suite about 270, workflows about 30, monitor-test pin about 10, run-all + CODEOWNERS about 5)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Open Code-Review Overlap

1 open scope-out touches these files: #3321 (add CODEOWNERS coverage for the `knowledge-base/project/learnings/` subtree).

- **#3321 — Acknowledge.** Different concern: it adds ownership for a learnings subtree; this plan only appends two lines for the new `.github/scripts` pair. No conflict; the scope-out stays open.

Checked with `gh issue list --label code-review --state open --json number,title,body --limit 200` (100 open issues) and a `jq --arg path … contains($path)` match per planned path; no other path matched.

## Acceptance Criteria

### Pre-merge (PR)

- [ ] AC1: `.github/scripts/apt-install-retry.sh` exists, mode 100755, and every `apt-get` / `dpkg` invocation in it is spelled `sudo -n timeout -k <k> <cap> …` (`grep -nE 'apt-get|dpkg' .github/scripts/apt-install-retry.sh` shows no other form outside comments).
- [ ] AC2: `bash .github/scripts/test/test-apt-install-retry.sh` exits 0, prints `0 failed`, and its assertion total is at least its `MIN_ASSERTIONS` floor; every row named in Phase 1 (R1-R5b, R8, R9, R11-R14, W1, W2, W4) is present.
- [ ] AC3: `bash .github/scripts/test/run-all.sh` exits 0 with `MIN_SUITES=20`.
- [ ] AC4: the five former bare-apt sites each call the helper (W1/W2/W4 green in AC2 is the check; no separate hand grep).
- [ ] AC5: each of the five steps keeps its name, `if:` and `shell:` lines byte-identical to the merge-base; the two `ci.yml` steps and the probe step gain `timeout-minutes: 14`; the two `main-health-monitor.yml` steps gain none; the probe job ceiling reads 70 (`git diff origin/main...HEAD -- <file>`, three-dot, so a sibling merge cannot redden it).
- [ ] AC6: `bash plugins/soleur/test/ci-webplat-mutations-skip.test.sh`, `bash plugins/soleur/test/main-health-monitor-workflow.test.sh` and `bash plugins/soleur/test/real-sdk-ask-probe-workflow.test.sh` exit 0.
- [ ] AC7: `plugins/soleur/test/main-health-monitor-workflow.test.sh` gains only the apt-step pin (check (6) lines unchanged in the three-dot diff); the pin reds when `timeout-minutes: 14` is added to one leg's apt step in a scratch copy, and the file is green as committed (AC6).
- [ ] AC8: `.github/CODEOWNERS` lists both new files.
- [ ] AC9: `shellcheck` is clean on both new files.
- [ ] AC10: on this PR's own `ci.yml` run, a healthy `test-webplat` leg's bubblewrap step log shows the helper ran one update and one install with no `::warning::` line, and the step took under 60 s.
- [ ] AC11: the PR body contains `Closes #13512` and references follow-up #13582.
- [ ] AC13: the `scheduled-real-sdk-ask-probe.yml` run triggered by this PR has its "Install bubblewrap and socat (SDK sandbox startup check)" step green with the helper's output in its log.
- [ ] AC14: the dry-run dispatch `gh workflow run main-health-monitor.yml --ref feat-one-shot-13512-ci-apt-bound-retry -f dry_run=true` completes with both webplat legs' bubblewrap steps green through the helper; the run shows the tracker filer, the tracker closer and the final Sentry check-in as skipped.

### Post-merge

- [ ] AC12: the first `main-health-monitor.yml` scheduled run after merge (a confirmation of AC14 on `main`, not the first execution) has both webplat legs' bubblewrap steps green through the helper (read via `gh run view <id> --log --job <job>`; no SSH).

## Test Scenarios

The fixture rows of Phase 1 are the test scenarios. They cover: first-try success, update-transient, install-transient with update re-run (failure 1), the table-driven exhaustion row over every rc-to-cause pair (failure 2 among them), last-rc propagation at both stages, exact argv and wrapper ordering, a non-canonical package list, four inventory shapes (mirrorlist-only, archive absent, mirrorlist file present but unreferenced, roots missing), cancellation, the workflow-wide census, the derived step-ceiling bound and checkout order.

## Dependencies & Risks

- **Risk: the step ceiling is shorter than the helper's real worst case** if a later edit raises a cap or adds an attempt. Mitigation: the suite reads the helper's constants and W2 derives the bound (Guard 1 row 11).
- **Risk: the helper eats into job ceilings on the slow-success path.** Bounded: worst case 690 s, about 11.2 min on the slowest success, against the unbounded bare apt it replaces. Monitor test-webplat: about 3 + 11.2 + 30 = 44.2 of 50 min; probe: about 3 + 11.2 + 50 = 64.2 of the raised 70. W5 in the suite pins job >= other step ceilings + 690 s + 180 s at every call site. A failing apt stops the leg before its suite runs, so the two delays never add.
- **Risk: failure 1 may be a per-runner source misconfiguration that no retry fixes.** Hypothesis, not settled by one log. If so, the step fails in about 1 min with `APT_SOURCES no Ubuntu archive source configured` and `APT_LISTS archive_indexes=0`, which names the runner-image cause instead of hiding it; CTO ruling 9 sets the trigger (2+ occurrences) for switching to fail-fast.
- **Dependency:** none. No secrets, no infrastructure, no production workflow is dispatched.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Filled here.
- `ci-webplat-mutations-skip.test.sh` extracts step blocks with an exact `      - name: <name>` match; keep the name byte-identical.
- Do not put the new step key between `- name:` and `if:` in a way that changes the `if:` line text; insert `timeout-minutes: 14` after the step's last existing header key (`name:` for `ci.yml` test-webplat, `if:` for test-webplat-mutations, `shell:` for the probe step), and only in those three steps.
- Do not add a step `timeout-minutes` to the `main-health-monitor.yml` helper steps: check (6) of `main-health-monitor-workflow.test.sh` reads the first step-level ceiling in each leg and the file states "a timed step silently breaks the derivation" (Guard 2 row 7).
- Checked 2026-12-05 (CTO fork C dissent): no test under `plugins/soleur/test/`, `.github/scripts/test/`, `scripts/` or `tests/` parses step-level `timeout-minutes` inside the two `ci.yml` webplat jobs; `web-platform-release.yml`'s CI budget awk reads only 4-space job keys. Re-run `git grep -n 'timeout-minutes' -- plugins/soleur/test .github/scripts/test scripts tests` before committing if a sibling PR lands first.
- The helper must never be invoked as `exec bash …` in these steps: the `sysctl` and `bwrap --version` lines after it must still run.
- The stubs replay the real tools' contracts, not the helper author's reading of them: `timeout` exits 124 on a TERM cut and 137 when `-k` had to KILL; `sudo` returns its command's rc; `apt-get update` exits **0** on a partial fetch (that is exactly failure 1, so R3 must model update rc 0 followed by install rc 100, never an update failure); `apt-get` exits 100 on its own errors. A stub that only ever returns 1 cannot prove any of the cause mapping.
- `discoverability_test.command` must contain no `|`, `;`, `&`, `<`, `>`, `$` or backtick (preflight Check 10 byte-level reject); the declared `grep -c 'APT_MIRROR_UNAVAILABLE stage=' …` has none.

## References & Research

- Issue #13512; follow-up #13582; related #12549, #9740, #12742 (the issue `tf-init-retry.sh` cites in its header), epic #10390.
- Failure runs: 47235704276 (job `test-webplat-mutations (home-census-mutations)`), 47252875842 (job `test-webplat (2/2)`).
- `sudo(8)` "Signal handling"; `timeout --help` ("in this mode [--foreground], children of COMMAND will not be timed out").

## Addendum — 2026-12-05 (review of PR #13577)

Corrections from the 8-seat review, appended rather than edited into the dated rulings above:

- **Slowest success is about 11.2 min, not 8.5.** The CTO fork-B row (probe 65 → 70) and Kieran/DHH row 9 used 8.5. With 11.2 the probe path is about 63 of 70 min; 70 still stands. The 3.5-min squeeze at 65 paired the 690 s exhaustion path with a full probe, which cannot happen (an apt failure skips the probe).
- **`archive_indexes` counted nothing on a real runner.** apt names a `mirror+file:` source's lists after the mirrorlist file (`_etc_apt_apt-mirrors.txt_dists_..._Packages.lz4`, measured in ubuntu:24.04), so the `*archive*Packages*` glob never matched. Fixed; the R11 fixture now uses the measured name.
- **The INT trap does not fire in CI.** Callers run the helper as a child, so the runner's INT reaches the step shell. Kept for direct and `exec` use; the "matches tf-init-retry" part of the ruling holds only for that wiring.
- **The Acquire options do not bound a stall.** In run 47252875842 apt left azure after about 17 s and then hung on archive.ubuntu.com with no timeout firing; the 90 s per-call cap is the bound.
- **Census widened.** W1 also reads composite actions and `apt install`; W2 requires a step ceiling everywhere except main-health-monitor.yml and matches the call line whole; W4 rejects sparse/foreign checkouts and a moved cwd; W5 (new) pins each helper job's ceiling to fit 690 s beside its other step ceilings.
- **Scope.** The property is "runner-host apt on the Ubuntu mirror". Container and Dockerfile installs of bubblewrap/socat (ci.yml guards-advisory's in-image verify scripts, the web-platform Dockerfile, the egress spike's heredoc Dockerfile) and the other unbounded apt sites are in #13582.
