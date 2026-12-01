---
title: "fix(ci): bounded retry for GitHub release downloads on the inngest-host-replace path"
type: fix
date: 2026-12-01
slug: fix-release-download-retry
branch: feat-one-shot-release-download-retry
issue: 12742
priority: P1
lane: single-domain
brand_survival_threshold: none
---

# fix(ci): bounded retry for GitHub release downloads on the inngest-host-replace path

## Enhancement Summary

**Deepened on:** 2026-12-01. **Agents:** CTO (rulings), code-simplicity-reviewer, test-design-reviewer, architecture-strategist.
The fan-out was kept to these four on the brief's instruction; the skill's run-every-agent step was not followed, and the
150 KB sharp-edges catalogue was searched by topic, not read in full.

1. The call spelling changed: a relative climb out of `INFRA_DIR` reds the infra census, so the helper enters the directory itself. The workflow shrinks by 104 B.
2. Four mutation rows that would have survived were fixed, and two were added (empty `INFRA_DIR`, swallowed output).
3. The host-boot Doppler download is a second, post-destroy copy of the same gap. Ruled out of this PR; owner item O1.
4. The merge table gained `image-cve-verdict.yml` and what the per-merge apply really does.
5. The TERM half of the trap was dropped by measurement (CTO confirmed).

Spec lacks valid `lane:` (no spec.md on this branch); set to `single-domain` because the diff is CI-only.

PR body: `Ref #12742`, `Ref #12931`, `Ref #12440`. Never a closing keyword for any of them.

## Overview

Since 2026-11-30T23:06Z GitHub release downloads intermittently answer HTTP 618 to CI runners, for a different
asset each time. Four `apply-web-platform-infra.yml` runs stopped before plan. Three were `inngest-host-replace`
dispatches. The cause of the 618s is not known.

Two download sites run once and do not retry a 618:

1. The Doppler CLI download in `.github/actions/infra-credentials/action.yml`.
2. The `Terraform init` step in `apply-web-platform-infra.yml`.

This PR adds a bounded retry to both. It edits nothing else that runs.

| Run | Event | Failed at | Asset |
|---|---|---|---|
| 46533560584 | push (per-merge) | Terraform init | supabase provider v1.11.0 |
| 46605370885 | dispatch | Terraform init | betterstackhq/logtail v11.2.0 |
| 46606690524 | dispatch | Terraform init | integrations/github v6.12.1 |
| 46608299362 | dispatch | Load infra credentials (tiered) | Doppler CLI 3.75.3, `curl: (22) ... 618` |

**What this does not do.** A retry does not fix the 618s. If GitHub keeps refusing one asset for the whole budget
(about 31 s for curl, 70 s of backoff for init), the run still fails, before plan, as it does today.

## Research Insights

**Premise validation.** #12742, #12931, #12440, #9294 and #8385 are OPEN. #13239 is a draft with plan files only so
far. #13153 (inngest CLI pin, frozen) also names #12742 and touches none of these files. All four runs were read from
the API or the saved logs; each matches the brief.

**Measured on 2026-12-01 (local curl 8.23.0, stub server).**

| Command | Server | Result |
|---|---|---|
| `curl -fsSL --retry 3` | 618 once, then 200 | rc 22, 1 call. No retry. This is the defect |
| new flags (below) | 618 once, then 200 | rc 0, 2 calls, about 1 s |
| new flags | 618 always | rc 22, 6 calls, 31 s |
| new flags | 618 always with `Retry-After: 9999` | rc 22, 6 calls |
| new flags | 429 with `Retry-After: 9999` | **rc 0, 1 call, no output file** |

The last row is the curl trap in `2026-09-21-curl-retry-flags-turn-a-throttled-emit-into-success-and-my-stubs-were-looser-than-the-code.md`.
It is safe here because the next lines (`sha256sum -c`, then `tar`) both fail on a missing file under
`set -euo pipefail`. Row D4 pins the "rc 0, no file" outcome with a 304 (see its row).

**Terraform 1.10.5 source** (`internal/providercache/package_install.go`, `installFromHTTPURL`): one plain
`httpClient.Do`, no retry, no environment knob. `installer.go` step "If our target directory already has the provider
version that fulfills the lock file, carry on": a provider installed by a failed attempt is reused by the next one, so
each retry fetches only what is missing.

**Error text is not a usable signal.** The saved logs show the message coloured and word-wrapped: `unsuccessful
request` / `to` / URL / `618` on separate lines.

**Init with these flags has no lasting effect.** It takes no remote lock and writes no remote state (R2, `use_lockfile = false`); `-lockfile=readonly` writes no lockfile. It only fills the runner's local `.terraform/`.

**Byte budget.** The file is 487,299 B; its own ceiling is 488,000 B (`plugins/soleur/test/workflow-file-size.test.ts`),
and that test says the next PR that adds caller bytes takes the #8385 split. The edit below **removes** 104 B
(measured: 487,195 B).

**What pins these lines.** No test pins the init text in this workflow: the init pins in
`tests/scripts/test-bastion-host-replace-workflow.sh` and
`.github/scripts/test/test-infra-suite-registration-mutations.sh` are over the two `bastion-host-*.yml` files.
`sole-copy-drift-check.test.sh` row N2 and `infra-credentials.test.sh` row 8.7 pin the Doppler version, sha256 and
the step name prefix `Install Doppler CLI`; none changes. `scan_curl_flags` (Test 10) covers gitleaks and actionlint only.
Composite pins: `WM_COMPOSITE_PIN` covers `bot-pr-with-synthetic-checks`, not this action.

**One trap found by measuring.** `tests/scripts/test-infra-privileged-tier-census.sh` row G2b resolves every
`bash <path>` in a Tier-B job from the repository root. `bash ../../../.github/scripts/...` (byte-neutral) turned it
RED. The step therefore runs from the root and the helper enters `INFRA_DIR` itself.

**Measured on a scratch clone with the edit applied:** `workflow-file-size` and `stock-preflight-coverage` 25/25,
`infra-credentials.test.sh` 159/0, `sole-copy-drift-check` 286/286, `token-drift-workflow-causes` 402/402,
`required-checks-canonical-parity` pass, `test-infra-suite-registration` pass, `terraform-target-parity` 462/0, `inngest-host-replace-preflight` 69/0, `fixture-relative-assert` 63/0, infra census 507/0. The suites other than `workflow-file-size`, `stock-preflight-coverage`, `terraform-target-parity`, `inngest-host-replace-preflight` and the census ran on an earlier call spelling of the same edit; AC4 re-runs all of them on the real diff.

**Property List.** (P1) A transient download failure at either site does not stop the run. (P2) A persistent failure
stops the run non-zero, in bounded time. (P3) Nothing unverified is installed: sha256 and the lockfile still decide.
(P4) A non-download error still fails the step.

**Cut List.** A Terraform environment knob: none exists in 1.10.5. A provider mirror or plugin cache: solves more than
the ask and needs new state. Text-matching the 618: unreliable, see above. Extending `scan_curl_flags`: #12440 owns it.

**Precedent.** `.github/scripts/ghcr-pull-with-retry.sh` (bounded, 3 attempts, last rc propagated) with
`.github/scripts/test/test-rls-fuzz-ghcr-resilience.sh`. Difference: that helper gates on a log signature, because its
wrapped command has deterministic failures worth failing fast on and an unwrapped token to match. Here neither holds.

## Hypotheses

The plan text contains network words, so the L3 to L7 layers are answered. Nothing here is SSH.

| Layer | Status |
|---|---|
| L3 firewall | Not applicable to the failing side: the client is a GitHub-hosted runner, and an HTTP status came back |
| L3 DNS / routing | Not the failure: the request reached a server that answered |
| L7 TLS / proxy | Not verified. No response headers were logged, so which hop produced the 618 is unknown |
| L7 application | GitHub release download answers 618 to runners, 200 to the operator's machine. Cause unknown |

## Proposed Solution

### Site 1: the Doppler CLI download

In step `Install Doppler CLI (pinned)` of `.github/actions/infra-credentials/action.yml`, replace only the curl line:

```bash
curl -sSL --fail --retry 5 --retry-all-errors --connect-timeout 10 --max-time 60 \
  --retry-max-time 180 -o "$d/doppler.tar.gz" \
  "https://github.com/DopplerHQ/cli/releases/download/..."   # URL unchanged
```

The step name, `env:`, `set -euo pipefail`, the sha256 line and everything after it stay byte-identical. 26 workflows use this action; all get the retry. A persistent 618 costs 31 s. A pure stall ends at about
183 s after 3 attempts (curl checks `--retry-max-time` before the wait and does not cap the next attempt); the ceiling
is about 256 s. Twelve caller steps carry `timeout-minutes: 3`, which ends a pure stall first; the smallest job cap
among all users is 8 minutes, so 31 s fits everywhere. Elsewhere a stalled transfer has no bound today except
the job's. New limit: one attempt that needs more than 60 s is aborted and retried.

### Site 2: Terraform init, jobs `inngest_host_replace` and `inngest_host`

Both init steps become:

```yaml
      - name: Terraform init
        run: exec bash .github/scripts/tf-init-retry.sh   # exec: ruling T8 as amended at review
```

`working-directory:` is dropped from those two steps because the helper enters `INFRA_DIR` (a workflow-level `env:`).

New `.github/scripts/tf-init-retry.sh`, about 25 lines:

```bash
#!/usr/bin/env bash
# Bounded retry around `terraform init` (Ref #12742). Terraform 1.10.5 makes one attempt per provider ZIP and has
# no knob for it. ANY non-zero exit is retried: the error text is wrapped and coloured, so a download cannot be told
# apart reliably, and init here writes no state, takes no lock and (readonly) writes no lockfile. Nothing is masked:
# terraform's output is streamed untouched and the LAST attempt's exit code is the step's exit code.
set -uo pipefail
cd "${INFRA_DIR:?}" || exit 1
trap 'exit 130' INT
backoff=(10 20 40)
attempts=$(( ${#backoff[@]} + 1 ))
for (( n = 1; ; n++ )); do
  rc=0
  timeout -k 10 90 terraform init -input=false -lockfile=readonly || rc=$?
  (( rc == 0 )) && exit 0
  (( n == attempts )) && break
  echo "::warning::terraform init attempt ${n}/${attempts} exited ${rc}; retrying in ${backoff[n-1]}s"
  sleep "${backoff[n-1]}"
done
echo "::error::terraform init failed on all ${attempts} attempts; last exit ${rc}"
exit "$rc"
```

Worst case 4 x (90 + 10) + 70 = 470 s (7 min 50 s). `inngest_host` has 20 minutes and no long step after init;
`inngest_host_replace` has 40 minutes with a 20-minute liveness gate at the end. Both sites at their worst and then
succeeding (about 4 + 8 minutes) plus the gate (up to 1350 s: 1200 + a last 90 s read + a 60 s sleep) plus plan and
apply is an estimated 41 to 42 of 40, so in that corner the job is cancelled in the gate, after a completed apply: a
`cancelled` run after a green apply means UNMEASURED, not dark. Apply itself ends by about 19 minutes at worst. It
needs nearly every attempt to hang; the observed 618s fail in well under a second, which costs at
most 31 + 70 s.

**Non-download errors are retried, and are not masked.** A bad credential, a lock mismatch or a syntax error fails all
four attempts, prints its own message four times, and the step exits with terraform's own code about 70 s later than
today. An error that a retry clears (for example one R2 read failure) is a transient error by that fact.
A checksum mismatch that clears on retry is still verified against the committed lockfile on the attempt that passes.

**Why these two jobs and not all 15.** `inngest_host_replace` is the owner's pending act. `inngest_host` is the
recovery path if the host is absent after the destroy, when a 618 costs the most. The per-merge `apply` job has a
timeout ladder with 39 s of slack (comment above its `timeout-minutes: 53`), which 70 s of backoff breaks; its init failure is a red run before plan, not an outage. Site 1
does run in `apply`: a recovered 618 costs at most 31 s of the 39, and a longer stall is not new. The other 12 sites are outside the owner's instruction.
All 13 stay recorded under #12440 (the parent adds the note).

## Files to Edit

- `.github/actions/infra-credentials/action.yml` - the curl line only. **Not** the `cf-account-migration` gate (#13239).
- `.github/actions/infra-credentials/infra-credentials.test.sh` - new install-step rows; raise `MIN_ASSERTIONS` by the number added.
- `.github/workflows/apply-web-platform-infra.yml` - the two init steps only.
- `.github/scripts/test/run-all.sh` - `MIN_SUITES` 18 to 19.

## Files to Create

- `.github/scripts/tf-init-retry.sh`
- `.github/scripts/test/test-tf-init-retry.sh` - globbed by `run-all.sh`, the required `guard-script-fixture-tests` member, every PR. Bash only: no terraform, no python, no network.

## Open Code-Review Overlap

None. No open `code-review` issue body names these files (queried 2026-12-01).

## Implementation Phases

**Phase 1 - RED.** Write both test changes first. Expect RED: the helper does not exist; the install step does not retry a 618.

**Phase 2 - GREEN.** Add the helper; edit the two init steps; edit the curl line.

**Phase 3 - verify.** Run the suites in Acceptance Criteria. Re-measure the workflow size.

### Test design

`test-tf-init-retry.sh` puts `terraform`, `sleep` and `timeout` stubs first on PATH. `sleep` records its argument and
returns. PATH stubs replace any test-only knob in the production helper (CTO ruling T9). The `terraform` stub records argv and `pwd`, fails the
first `FAILS` calls with `RC`, prints a marker on stdout and one on stderr, and exits 64 on any argv it was not told to
expect. The `timeout` stub records its own argv, requires exactly `-k 10 90` (else 64), then runs the rest. Every
helper run sits under the **real** `timeout` (path captured before the stubs go on PATH), because a stub's own exit is
just another failed attempt to a loop that lost its bound: one such mutant made 464 calls before it was killed.

| Row | Setup | Must observe |
|---|---|---|
| T1 first try works | `FAILS=0` | rc 0, 1 call, no sleep, no annotation |
| T2 success after a 618 | `FAILS=1` | rc 0, 2 calls, sleep 10, one `::warning::` |
| T3 last attempt works | `FAILS=3` | rc 0, 4 calls, sleeps 10 20 40, three `::warning::`, no `::error::` |
| T4 bounded, persistent failure | `FAILS=99 RC=1` | rc 1, exactly 4 calls, 3 sleeps, one `::error::` |
| T5 non-download error not masked | `FAILS=99 RC=3`, stderr `Error: Invalid provider configuration` | rc 3 (the code, not a constant 1), both markers in the output 4 times. Repeated with RC 124 and 137 (an attempt cut by `timeout`): same code out, 4 calls |
| T6 argv | any | every `timeout` argv is exactly `-k 10 90 terraform init -input=false -lockfile=readonly`, run from `INFRA_DIR` |
| T7 no `INFRA_DIR` | unset, empty string, and a missing directory | non-zero, 0 terraform calls |
| T8 wiring | awk over the workflow text, job block by job block | jobs `inngest_host` and `inngest_host_replace` each have exactly one `Terraform init` step, whose only other key is `run: bash .github/scripts/tf-init-retry.sh` (closed key set, comment lines skipped, so a restored `working-directory:` reds). At review: the call is `exec bash ...`; no other `terraform init` spelling, one helper call per job, no job-level `env`/`defaults`/`continue-on-error` |
| T9 cancelled | the `sleep` stub sends INT to its parent (`$PPID`); `drive` resets INT with `env --default-signal=INT`, because a suite started with `&` inherits it ignored | rc 130, 1 terraform call (prototype measured; without the trap: rc 1, 4 calls) |

`infra-credentials.test.sh`: extract the `Install Doppler CLI (pinned)` body from the real action and execute it with a
`curl` stub that records its argv, rewrites the one GitHub URL to `http://127.0.0.1:<port>` and execs the real curl with
the step's own flags. A python server on a free port answers a scripted status list. The fixture tarball is synthesized
and `DOPPLER_CLI_SHA256` is set to its digest.

| Row | Server | Must observe |
|---|---|---|
| D1 success after a 618 | 618, 200 | rc 0, 2 requests, binary extracted, directory in `GITHUB_PATH` |
| D2 persistent failure | 618 always; the stub appends `--retry-delay 1` and nothing else | rc non-zero, exactly 6 requests (measured: 5 s), nothing in `GITHUB_PATH` |
| D3 wrong bytes | 200, a valid tarball that contains `doppler` but has another digest | rc non-zero, nothing extracted, nothing in `GITHUB_PATH` |
| D4 curl reports success with no file | 304 (rc 0 and no file on curl 8.5.0 and 8.23.0; 429 with a long `Retry-After` is rc 22 on 8.5.0) | step rc non-zero, sha256sum names the missing file, nothing in `GITHUB_PATH` |
| D5 bounds | argv recorded before the stub touches it | the full argv, in order, equals the expected one, so a later-wins duplicate such as `--max-time 0` reds |

The appended `--retry-delay` leaves the bound itself untouched.
Server start: wait for the port file with a bound. The suite's EXIT trap becomes
`kill "$DL_PID" 2>/dev/null || true; rm -rf "$WORK"`: the suite runs `set -e`, and a bare `kill` with no live server
fails the trap and skips the cleanup (measured).

## Guard Contract

### Guard 1 - init retry contract

**Property.** The two `inngest` init steps run `terraform init -input=false -lockfile=readonly` at most four times, and
the step's result is the last attempt's result.

**Assembly.** Chokepoint: `.github/scripts/tf-init-retry.sh`, the only place that builds the argv and decides the exit code. Callers: T8 splits the workflow into job blocks and, inside each of the two named jobs, finds every step named
`Terraform init`, so a dropped, duplicated or decorated step is seen without line numbers. A later caller in another job
is allowed (#12440 may add one).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Final `exit "$rc"` becomes `exit 0` | RED (T4, T5) |
| 2 | Final exit becomes a constant `exit 1` | RED (T5) |
| 3 | The `break` deleted and the delay made a constant, so the loop never ends | RED (T4; the real `timeout` cuts it, rc 124) |
| 4 | `-lockfile=readonly` dropped from the argv | RED (T6) |
| 5 | The attempt no longer records its exit code (always reads 0) | RED (T4) |
| 6 | Reorder: the success `exit 0` moved after the attempts check | RED (T3, the stray `::error::`) |
| 7 | Second member: a second `Terraform init` step added to `inngest_host` | RED (T8) |
| 8 | Wiring undone in `inngest_host_replace` only | RED (T8) |
| 9 | Guard dispatch: the step name in T8's walk is misspelled so it finds 0 steps | RED (T8 asserts one per job) |
| 10 | Harness: the `terraform` stub always exits 0 | RED (T2, T4) |
| 11 | `continue-on-error: true` added to one of the two steps | RED (T8) |
| 12 | `${INFRA_DIR:?}` becomes `$INFRA_DIR` | RED (T7, the empty-string arm; a real init in a directory without `.tf` files exits 0) |
| 13 | Terraform output sent to /dev/null | RED (T5 stdout marker) |
| 14 | The INT trap removed | RED (T9) |
| P | Must PASS: a comment line added inside one of the two steps | GREEN |

### Guard 2 - Doppler download retry

**Property.** The install step survives one 618 and puts a binary on PATH only when its sha256 matches the pin.

**Assembly.** Chokepoint: the one `run:` body of the step named `Install Doppler CLI (pinned)`, extracted from the real
`action.yml` and executed; the extraction refuses zero or two matches.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `--retry-all-errors` removed | RED (D1, D5) |
| 2 | `--fail` removed | RED (D1) |
| 3 | The sha256 line removed | RED (D3) |
| 4 | Guard dispatch: the extraction finds no step | RED (suite aborts) |
| 5 | Second member: a second, unhardened curl added to the body | RED (D5 asserts every recorded call) |
| 6 | Harness: the server answers 200 to everything | RED (D1 request count) |
| P | Must PASS: a comment line added to the step body | GREEN |

## Observability

```yaml
liveness_signal:
  what: "the Terraform init step's own log; a retry prints a warning annotation naming the attempt and exit code"
  cadence: "per run"
  alert_target: "the run page, read by the dispatching session"
  configured_in: ".github/scripts/tf-init-retry.sh"
error_reporting:
  destination: "GitHub Actions error annotation plus the step's non-zero exit"
  fail_loud: "terraform init failed on all 4 attempts; last exit <rc>"
failure_modes:
  - mode: "618 persists past the budget"
    detection: "step fails before plan; run conclusion failure"
    alert_route: "the dispatching session reads the run"
  - mode: "retry silently absorbs a growing failure rate"
    detection: "init: warning annotations on otherwise green runs. Doppler download: no annotation, only curl's own 'curl: (22) ... error: 618' line in the step log"
    alert_route: "the parent reads annotations when it judges the run"
  - mode: "curl exits 0 with no file"
    detection: "sha256sum -c fails the step"
    alert_route: "run conclusion failure"
logs:
  where: "GitHub Actions run logs"
  retention: "90 days"
discoverability_test:
  command: "grep -c .github/scripts/tf-init-retry.sh .github/workflows/apply-web-platform-infra.yml"
  expected_output: "2"
```

## User-Brand Impact

- **If this lands broken, the user experiences:** the pending replace cannot start, so agent jobs keep being scheduled over the plain-HTTP poll #12742 exists to remove; after a destroy, a broken recovery path would mean scheduled jobs stay stopped.
- **If this leaks, the user's data is exposed via:** nothing new. No credential is read, printed or moved; downloads stay pinned by sha256 and lockfile.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** both edits sit before plan and fail closed, so the worst new outcome is a run that stops where it already stops today.
- threshold: none, reason: the touched workflow steps run before plan, exit non-zero on failure, and change nothing a user reaches.

**What the old single attempt was also doing.** It stopped the run before the destroy whenever GitHub downloads were
failing. With a retry, the run can reach the destroy while downloads are still flaky. The fresh host then downloads the
same Doppler CLI once, in `cloud-init-inngest.yml`, with `curl -fsSL --retry 3`, which does not retry a 618. That run
command has no errexit: a failure phones home `doppler-cli-install-FAILED` and boot continues without Doppler, so the
scheduler stays down until the replace is run again. 618 has been seen only on GitHub-hosted runners; Hetzner is
untested. This is the **host-boot residual**; see Owner items and Non-Goals.

A second GitHub release download runs on the fresh host: the inngest CLI in `inngest-bootstrap.sh` (`curl -fsSL -o
"$TARBALL" "$DOWNLOAD_URL"`, no retry). It recovers by itself: `soleur-inngest-provision.service` restarts on failure
after 120 s, backing off to 15 minutes. If several refusals push it past the 20-minute liveness gate, the run goes red
on a host that will still recover: with `bootstrap-exit-*` rows present, wait for the unit; do not dispatch again.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "if this fails again, please fix init before retrying one more time" [owner] | Site 2 | mapped |
| 2 | "Keep the sha256 check; fail closed." [brief] | Site 1, rows D3 and D4 | mapped |
| 3 | "Add a small bounded retry. Keep `-input=false -lockfile=readonly`. A real error must still fail the step." [brief] | Site 2, rows T4 to T6 | mapped |
| 4 | "decide whether the retry goes to all, to the replace path plus the `inngest_host` recovery path, or only the replace path, with a reason" [brief] | Site 2, "Why these two jobs" | mapped |
| 5 | "Beware GitHub's workflow byte-size limit on this file" [brief] | Byte budget, AC3 | mapped |
| 6 | "the retry is bounded; a persistent failure exits non-zero; a success after a 618 proceeds; a non-download terraform error is not masked" [brief] | T2, T4, T5, D1, D2 | mapped |
| 7 | "Do NOT touch that gate." [brief] | Files to Edit, AC6 | mapped |
| 8 | "state what a merge triggers automatically and how each resulting run will be read" [brief] | Merge Behaviour | mapped |
| 9 | "After merge the parent re-runs the read-and-judge preflight from main and asks the owner for a fresh typed go; put that in the plan." [brief] | Post-merge | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `action.yml` curl line | "curl does not treat 618 as transient, so it never retried" | asked |
| workflow, two init steps; `tf-init-retry.sh` | "Add a small bounded retry." | asked |
| `test-tf-init-retry.sh`, `infra-credentials.test.sh` rows | "Tests required" | asked |
| `run-all.sh` `MIN_SUITES` | — | inferred — justification: `test-rls-fuzz-ghcr-resilience.sh` requires the floor to be at least the real suite count, so the new suite reds without it |

### Split Assessment

- Subsystems touched: 1 — `.github`
- Planned files: 6 | Estimated changed lines: about 280, of which about 35 are not tests
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge (PR)

- [x] AC1 `bash .github/scripts/test/test-tf-init-retry.sh` and `bash .github/scripts/test/run-all.sh` exit 0.
- [x] AC2 `bash .github/actions/infra-credentials/infra-credentials.test.sh` exits 0 with the raised floor.
- [x] AC3 `bun test plugins/soleur/test/workflow-file-size.test.ts` passes, and `wc -c` of the workflow is at most 487,299.
- [x] AC4 These exit 0: `tests/scripts/test-infra-privileged-tier-census.sh`, `apps/web-platform/infra/inngest-host-replace-preflight.test.sh`, `plugins/soleur/test/sole-copy-drift-check.test.sh`, `plugins/soleur/test/token-drift-workflow-causes.test.sh`, `plugins/soleur/test/required-checks-canonical-parity.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh`, `scripts/guard-vacuity-floor.test.sh`, `bun test plugins/soleur/test/terraform-target-parity.test.ts`.
- [x] AC5 Each mutation row of both guards was applied once to a copy and turned the named row RED; each P row stayed GREEN. The PR body says so.
- [x] AC6 `git diff origin/main -- .github/actions/infra-credentials/action.yml` touches only the curl line and its continuation.
- [x] AC7 `git diff origin/main --stat -- .github/workflows` names one file, with two hunks, both in jobs `inngest_host` and `inngest_host_replace`.
- [x] AC8 `actionlint .github/workflows/apply-web-platform-infra.yml` reports nothing new against `origin/main`.
- [ ] AC9 PR body carries `Ref #12742`, `Ref #12931`, `Ref #12440` and no closing keyword; no commit message carries one either.

### Post-merge (parent session; nothing here is the implementer's)

- [ ] PM1 Read the runs in Merge Behaviour.
- [ ] PM2 Post on #9294 that this PR edits only the download line; note on #12440 that 13 init sites remain. (The parent posts both.)
- [ ] PM3 Re-run the read-and-judge preflight from `main`, within 30 minutes of the dispatch, after the per-merge apply run has finished (a red at its own init counts as finished). The 30 minutes are read at plan time.
- [ ] PM4 Ask the owner for a **fresh typed go**, naming the host-boot residual and the second, self-recovering download. The earlier go does not carry over. Merging this PR authorizes no dispatch.
- [ ] PM5 If the go comes: read the replace run's annotations. A `terraform init attempt n/4` warning on a green run means the retry was used. A retried Doppler download leaves only a `curl: (NN)` line (22 for an HTTP refusal, 28 for a timeout) in the `Load infra credentials` log.

## Merge Behaviour

Landing rule: infra merges land one at a time. Before queueing, check that no `apply-web-platform-infra.yml` run is
queued or in progress, and that #13223, #13169 and #13154 are not in the merge queue. They edit other lines of the same
file, so a textual conflict is unlikely; whichever lands second re-runs AC3.

| Run a merge starts | Why | How it is read |
|---|---|---|
| `apply-web-platform-infra.yml`, job `apply` (**production**) | the workflow file is in its own `on.push.paths` | This diff has no `.tf` and no infra `.tf` reads `.github`, so it adds no plan change. The job still does everything it always does: applies any pending drift, the SSH apply, the CF Access-to-Doppler sync, heartbeat arming. Compare against the last green push run 46594561043 (8d260a9d21). `success` with job `apply` `success` is the first live evidence that the file parses and that the new Doppler line installs. A red at init with a 618 is the known fault at a site this PR does not cover: nothing of this PR is left undelivered. Any other red is read through `apply-web-platform-infra-red-run.md`. No session re-runs or dispatches it without the owner's word |
| `apply-delivery-gap-follower.yml` | `workflow_run` after the above | Green is normal. A filed gap issue naming this merge means the apply run was evicted or failed |
| `ci.yml`, `codeql-main-alert-gate.yml`, `merge-bypass-audit.yml`, `secret-scan.yml`, `skill-security-scan-corpus.yml`, `skill-security-scan-postmerge.yml`, `tenant-integration.yml`, `vendor-pin-verify.yml` | every push to main | Ordinary post-merge checks; a red is compared with the previous main commit before being attributed |
| `image-cve-verdict.yml` | `workflow_run` after the release workflow, deploy or not | Downloads Grype with `curl -fsSL --retry 3`; a 618 red there is the known fault, not this PR |
| `post-merge-monitor.yml`, `web-platform-release.yml` (its `workflow_run` arm) | `workflow_run` after CI | No release or deploy: no path under `apps/web-platform/**`; on 46526753512 and 46604435718 migrate and deploy were skipped. The web deploy runs 46533953858 and 46594851637 are already red at `Load deploy-channel credentials` for the fault #13239 covers; that is not evidence about this PR |

Also seen on a merge and unaffected: dynamic CodeQL, the PR-closed housekeeping workflows, and the `merge_group` runs of `apply-sentry-infra` and `apply-rundevoo-infra`.

The path list comes from a sweep of every workflow's `on.push.paths` against this PR's files. `infra-validation.yml`
runs on the **pull request** (its `pull_request.paths` names `infra-credentials/action.yml` and the apply workflow) but
not on the push. The action is used by 26 workflows. Of those, the merge starts `apply-web-platform-infra.yml` and the `workflow_run` arm of `web-platform-release.yml`; the rest load the new line at their next run.

The merge does **not** carry `[skip-web-platform-apply]`: a skipped apply is not delivery, and the run is the first live
evidence.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO ruled the retry class, scope, numbers, curl flags, host-boot item, scanner scope and kill-switch on
2026-12-01. Rulings are in `knowledge-base/project/specs/feat-one-shot-release-download-retry/decision-challenges.md`.

No other domain: no user-facing surface, data, vendor, cost or legal text changes. Community and functional-overlap
discovery were skipped: a two-site CI fix has no registry counterpart, and the brief asks for a proportionate fan-out.

## Risks & Mitigations

| Risk | Mitigation |
|---|---|
| A retry reaches the destroy while downloads are flaky | Host-boot residual in the go request; owner item O1 |
| Relative-path or directory mistake in the helper | T6 records `pwd`; T7 covers unset and missing `INFRA_DIR`; G2b resolves the path |
| `timeout` kills terraform mid-download | A partial unpack fails the lock hash and is overwritten by the next attempt; nothing is locked; 90 s is 6 times the slowest of 11 measured inits (8 to 15 s) |
| Cancelled job keeps retrying | The runner signals one process (INT, 7.5 s, TERM), so the step `exec`s the helper (T8 as amended): INT stops the loop when the current attempt or wait ends, otherwise TERM ends the helper. No further attempt starts; an orphaned attempt may run up to 100 s, read-only |
| #13239 lands first in `action.yml` | Different region; rebase and re-run AC2 and AC6 |

## Non-Goals

- The other 13 init sites, and the rest of #12440 (scanner, crane, grype, drift).
- The cause of the 618s.
- The `cf-account-migration` gate.
- **The host-boot download in `cloud-init-inngest.yml`.** CTO ruling: not in this PR, because that path also starts a
  web release and deploy and changes the replaced host's boot payload. Technical recommendation: a second one-file PR
  before the replace (`--retry 5 --retry-all-errors`, dropping the redundant `chmod +x` and `rm`; measured 392 B of
  user_data headroom against the 384 B floor). Scope authorization is the owner's: item O1 in `decision-challenges.md`.

## Owner items

- **O1 (scope).** Authorize, or decline, one extra small PR before the replace. Its merge also runs a web-platform
  release and deploy and the per-merge apply. If declined or not ready in time, the go request says in plain words: "if
  GitHub's download fails on the new server during its first boot, the scheduler stays down until the replace is run
  again; this has not been seen on Hetzner and was not tested there".

## Sharp Edges

- A `## User-Brand Impact` section that is empty, placeholder or has no threshold fails `deepen-plan` Phase 4.6.
- `--retry-max-time` makes curl exit 0 without a file when a 429 carries a long `Retry-After` (curl 8.23.0; rc 22 on 8.5.0). Never move the sha256 line.
- Never write the helper call as a relative climb out of `INFRA_DIR`: census row G2b fails closed on it.
