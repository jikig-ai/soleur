---
title: "fix: eliminate three pre-existing CI and test flakes (#13305, ship-battery-refusal-wait G R11, #12549)"
type: fix
date: 2026-12-09
slug: fix-preexisting-ci-test-flakes
branch: feat-one-shot-13305-preexisting-flakes
issue: 13305
closes: [13305, 12549]
priority: p1-high
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# fix: eliminate three pre-existing CI and test flakes (#13305, ship-battery-refusal-wait G R11, #12549)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-09
**Reviewers invoked:** SpecFlow & Precedent-Diff Reviewer, Apt/Shell Security & Edge-Case Deepener, Cross-File Invariant & Verify-Negative Reviewer, CTO Architecture Arbiter (follow-up rulings), and `plan-sharp-edges.md` verification pass.

### Key Blockers & Edge Cases Caught and Resolved

1. **Debian `node:22-slim` (`sandbox-masked-proc-docker.test.sh`) & `arm64` OS/arch gating:** `apt-bounded.test.sh` A10 census includes `sandbox-masked-proc-docker.test.sh` (a never-skipping required gate running Debian `bookworm` with `APT_CONFIG` unset and no `ubuntu-archive-keyring.gpg`), and `git-data-runcmd-rehearsal.test.sh` runs on `arm64` locally (`archive.ubuntu.com` returns 404 for `binary-arm64`). Refined Fork 1 to enable `Dir::Etc::sourcelist="$d/ubuntu.sources"` / `Dir::Etc::sourceparts=-` ONLY when `[ -z "${APT_CONFIG:-}" ]` AND container OS is Ubuntu `noble` (`${GD_APT_OS_RELEASE:-/etc/os-release}`) AND arch is `x86_64|i686|i386` (`${GD_APT_ARCH:-$(uname -m)}`), while keeping `Timeout=15`, `Retries=1`, `lists`/`archives`, and `$d/updated` for all containers. Added row `G4-14` (exact `checked` count `37 -> 42`).
2. **CA-less `UBUNTU_BASE` requires `http://`-only mirrorlist filtering (CTO Option 1A-http):** Verified inside pinned `ubuntu:24.04@sha256:534baea6a22c03a63003dbc8dbe78fe34bc0d7e595d9a9dc9834884ff530eb55` that `/etc/ssl/certs/ca-certificates.crt` is absent. Accepting `https://` URIs from host `/etc/apt/apt-mirrors.txt` would fail TLS verification before failing over. Restricted `_gd_apt_write_sources` to `^http://` with strict `LC_ALL=C` hostname/port/path validation while preserving `Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg`.
3. **Apt `mirror` method random-shuffles unprioritized entries:** `methods/mirror.cc` assigns `ULONG_MAX` and randomly shuffles entries lacking `priority:<n>`. `_gd_apt_write_sources` now emits explicit `\tpriority:<n>` on every line (`priority:1..3` on defaults; preserved explicit priorities + sequential `> max_prio` on unprioritized host entries and trailing `archive`/`security` fallbacks).
4. **Linux `fs.protected_regular=2` `EACCES` race on `$d/updated`:** In a `1777` sticky dir, container uid 42 (`_apt`) could pre-create an absent `$d/updated` and cause root's later `>` redirect to fail with `EACCES`. Fixed by pre-creating empty `: > "$dir/updated"` inside `gd_apt_state_arm()` (before `$dir/budget`), hardening all 4 protected files with per-file `chmod go-w` in `_gd_apt_open_state()`, and truncating `: > "$dir/updated"` on failure instead of `rm -f`.
5. **Shell, test, and lint parity traps:** Fixed `$dir`-vs-`$d` scope inside single-quoted `bash -c` (pass `use_src` and `warm` as `$3`/`$4`, construct `declare -a opts=()` inside `bash -c` avoiding `set -u` empty arrays), fixed `tasks.md` `set -u` bug (`REC_SEQ=$(( ${REC_SEQ:-0} + 1 ))`), upgraded `G4-13` from `apt-config`-only to `apt-get indextargets`/`apt-cache policy` with `-v "$W/state:/work/apt:ro"`, audited all 37 existing `apt-bounded.test.sh` rows (8 require exact updates, 29 stay green), replaced `ci-path-gating.test.sh:67` `| head -1` unconditionally, removed `|` from `discoverability_test.command` for preflight Check 10 compliance, and recorded CTO ruling for `brand_survival_threshold: none`.

## Overview

Fix three pre-existing CI and test verification flakes in PR #13811 without weakening any real assertion, liveness gate, or fail-closed contract:

1. **`plugins/soleur/test/ci-path-gating.test.sh` (#13305):** Eliminate the SIGPIPE/EPIPE flake under `set -uo pipefail` in `member_slice()`, which pipes a 28,882-byte `$ADV` block into an early-exiting `awk` (`{exit}`).
2. **`plugins/soleur/test/ship-battery-refusal-wait.test.sh` G R11:** Eliminate the mutation-harness race where the `battery-refusal-wait.sh` stub checks `$LOG` freshness against the asynchronously written `aff.argv` instead of the synchronous `wait.argv`, and isolate per-invocation `$REC` directories so an orphaned background launch from R11 cannot clobber R12.
3. **`apps/web-platform/infra/lib/apt-bounded.sh` and consumers (#12549):** Eliminate apt-mirror starvation across the docker+apt fixture suites by staging a host-derived `mirror+file:` mirrorlist (`azure.archive.ubuntu.com` first on GitHub Actions runners, falling back to `archive.ubuntu.com` and `security.ubuntu.com`, respecting `APT_CONFIG` callers like `bastion-runcmd-rehearsal.test.sh`), adding 15s dead-host HTTP/HTTPS failover timeouts with `Acquire::Retries=1` (matching `.github/scripts/apt-install-retry.sh`), and skipping redundant `apt-get update` network round-trips across serial containers within the same suite run after a verified `update && install` pass. Amend `ADR-188` in the same PR.

## Problem Statement & Root Cause Analysis

### Flake 1 — `plugins/soleur/test/ci-path-gating.test.sh` (#13305)

- **Observed:** Tracked in #13305 (2/15 local failures on PR #13290; recurred in CI run `46879465703` B4a across random members). Reproduced in this worktree on 2026-12-09: **12/15 consecutive runs failed** (exit 1), pinning random members across B2 and B4a (e.g., `B2: client-pii-grep`, `B4a: settings-json-integrity`, `B4a: stray-worktree-marker-block`).
- **Root cause (`plugins/soleur/test/ci-path-gating.test.sh` `member_slice()`):**
  - The script runs with `set -uo pipefail`.
  - `$ADV` (the `quality-advisory:` job block extracted from `.github/workflows/pr-quality-guards.yml`) is **28,882 bytes**.
  - `member_slice()` runs `printf '%s\n' "$ADV" | awk -v id="      - id: $1" '$0 == id {f=1; print; next} f && /^[[:space:]]+- id:/ {exit} f {print}'`.
  - When `awk` matches the next `- id:` line and executes `exit`, it closes stdin before `printf` finishes writing `$ADV`. Locally `printf` dies with SIGPIPE (exit 141); in GitHub Actions (where `SigIgn` ignores SIGPIPE — learning `2026-12-01-my-failable-stubs-exited-without-reading-and-ci-ignores-sigpipe.md`) `printf` receives `EPIPE` and exits 1. Under `set -o pipefail`, `member_slice "$job" | grep -c >/dev/null ...` returns non-zero even when `grep -c` matched, causing random B2/B4a assertions to take the `else fail` branch.
  - Notably, lines 93, 106, 114, 122–123, and 126–127 already used `grep -c >/dev/null` specifically to avoid early-exit `grep -q` SIGPIPE, leaving `member_slice`'s `awk ... {exit}` as the lone unguarded early-exit pipe consumer.

### Flake 2 — `plugins/soleur/test/ship-battery-refusal-wait.test.sh` G R11

- **Observed:** Mutation row `G R11` (`"a relaunch must clear the previous rc file"`, `plugins/soleur/test/ship-battery-refusal-wait.test.sh` `recipe_mutant R11`) intermittently returns `still-green` instead of `killed`. Reproduced deterministically in this worktree on 2026-12-09 using an isolated 25-run loop of the exact R11 mutant and stubs: **2/25 runs (8%) produced `STILL-GREEN`** (`RELAUNCH,CONTINUE_CI_IS_THE_GATE, aff=2 afffull=0 waitfull=0 statepaths=1 carry=1 racy=0`, byte-identical to `$REAL_R2`).
- **Root cause (`plugins/soleur/test/ship-battery-refusal-wait.test.sh` recipe stubs and `run_recipe`):**
  1. **Async counter comparison in `battery-refusal-wait.sh` stub:** Mutant R11 removes `rm -f "$RCF";` from `launch()`. On relaunch #2, `$RCF` still contains `4` from launch #1, so `until [ -s "$RCF" ]` returns in 0 ms and immediately invokes `battery-refusal-wait.sh` stub in the foreground (1 fork+exec) while launch #2 runs in the background behind a 4-exec chain (`setsid -> nohup -> bash -c '... > "$2"' -> bash affected-tests.sh`). Whenever the foreground stub checks `$REC/aff.running` and `$REC/aff.argv` BEFORE launch #2 starts:
     - `$LOG` still holds `"stub battery log 1"` (not yet truncated by launch #2),
     - `$REC/aff.running` does not exist yet (`running=0`),
     - `$REC/aff.argv` still has 1 line, so `head -n 1 "$log"` (`"stub battery log 1"`) equals `"stub battery log $(wc -l < "$REC/aff.argv")"` (`"stub battery log 1"`), **falsely recording `fresh=1` (`racy=0`)**.
     - The stub exits `42`, the recipe exits, and launch #2 then appends line 2 to `$REC/aff.argv` before `rec_res` counts it, producing `RES == $REAL_R2` (`still-green`).
  2. **Cross-test `$REC` clobber hazard:** `run_recipe()` reuses a single static path `REC="$RECROOT/rec"` (`rm -rf "$REC"; mkdir -p "$REC"`). When R11 exits ~10 ms after spawning launch #2, launch #2's `affected-tests.sh` stub is still sleeping `0.3s` in the background and subsequently executes `rm -f "$REC/aff.running"` inside R12's freshly recreated `$REC` directory.

### Flake 3 — Apt-mirror starvation in docker fixtures (#12549)

- **Observed:**
  - 2026-11-11 (`main-health-monitor.yml` `test-infra`): 3 consecutive red runs (`42734903350`, `42740889281`, `42765693502`) across `git-data-runcmd-rehearsal`, `git-data-ownership`, `git-data-cutover-access`, `htpasswd-stdin`, `cloud-init-inngest-provision-unit`.
  - 2026-12-06 (`infra-validation.yml` `bastion-boot-rehearsal` runs `47587881714`, `47589015871`, `47589160633`): `BRH_SKIP_CEILING` when `https://archive.ubuntu.com/ubuntu/` (`185.125.190.81`) timed out across 3×90s attempts (`budget=270s`).
  - 2026-12-09 (`infra-validation.yml` `deploy-script-tests (1/4)`):
    - Run `48267478916` job `148176845646`: `git-data-runcmd-rehearsal.test.sh` spent `420s/420s` across 13 apt attempts; container #12 (`R4/R3`) started at `spent_before=414s` and was killed after `6s` (`rc=124`) while unpacking `python3.12-minimal` from cache.
    - Runs `48267086154` and `48265188364`: `git-data-ownership.test.sh` timed out 2×90s (`FIXTURE_APT_CAUSE: timeout stage=install attempt=2 attempt_secs=90 spent_before=0s budget=180s rc=124`).
  - **Smoking gun in the same job (`148176845646`):** In the 18 seconds immediately before `git-data-runcmd-rehearsal` started, the GitHub Actions `ubuntu-24.04` host ran 3 `sudo apt-get update && install` steps (`cloud-init`, `nftables`, `cryptsetup-bin`) in **8s, 6s, and 4s**.
- **Root cause (`apps/web-platform/infra/lib/apt-bounded.sh`):**
  1. **No mirrorlist failover:** The GitHub Actions `ubuntu-24.04` host uses `mirror+file:/etc/apt/apt-mirrors.txt` (`http://azure.archive.ubuntu.com/ubuntu/` local datacenter mirror first, falling back to `archive.ubuntu.com` and `security.ubuntu.com`). The pinned Docker image `ubuntu:24.04@sha256:534baea6a22c03a63003dbc8dbe78fe34bc0d7e595d9a9dc9834884ff530eb55` points ONLY to `http://archive.ubuntu.com/ubuntu/` and `http://security.ubuntu.com/ubuntu/` (`185.125.190.81`), so every container bypasses the fast regional Azure mirror and has zero failover when Canonical's global archive stalls.
  2. **No `Acquire::http(s)::Timeout`:** `apt-bounded.sh` sets only `-o Acquire::Retries=5` with no `Acquire::http::Timeout` / `Acquire::https::Timeout`. Apt's default HTTP timeout (~120s) exceeds `GD_APT_ATTEMPT_CAP=90`, so a single stalled connection burns the entire 90s attempt cap (`rc=124`) instead of failing over in 15s (contrast `.github/scripts/apt-install-retry.sh:43`, which uses `-o Acquire::Retries=1 -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15`).
  3. **Redundant `apt-get update` across serial containers in one suite run:** `git-data-runcmd-rehearsal.test.sh` spawns 12 serial containers sharing `$GD_APT_STATE`. Even after container #1 populates `$GD_APT_STATE/lists` and proves mirror reachability, containers 2–12 each execute another network `apt-get update` against the archive (12 network round-trips per run), multiplying slow-mirror latency by 12 until container #12 (`R4/R3`) starves at 414s/420s.

## Hypotheses

Triggered by `timeout` in feature description (`plan/SKILL.md` §1.4, `hr-ssh-diagnosis-verify-firewall`). Verified in strict L3→L7 order for #12549's apt-timeout symptom:

1. **L3 — Firewall allow-list:** Not a Hetzner host firewall or Cloudflare edge issue (explicit opt-out: traffic is outbound from ephemeral GitHub-hosted `ubuntu-24.04` CI runners to public Ubuntu package mirrors; no Soleur production host or Cloudflare zone sits on the path). **Verified** via job `148176845646` log (`2026-12-09T09:08:55Z–09:09:13Z`): the same runner's host network completed 3 outbound `apt-get` transactions (`cloud-init`, `nftables`, `cryptsetup-bin`) in 8s, 6s, and 4s immediately before Docker container apt timed out, proving runner outbound firewalling is open.
2. **L3 — DNS / routing:** **Verified** via run `47587881714` log (`archive probe: ... (pinned 185.125.190.81/185.125.190.81)`) and local probe (`2026-12-09T09:34Z`): DNS resolves `archive.ubuntu.com` to Canonical's public prefix (`185.125.190.81`) and `azure.archive.ubuntu.com` resolves and responds in <1s; cross-transit routing from Azure-hosted GitHub runners to Canonical's London archive experiences periodic congestion/packet loss while the in-region Azure Ubuntu mirror (`azure.archive.ubuntu.com`, served over HTTP from Azure peering) remains fast.
3. **L7 — TLS / HTTP transport layer:** **Verified** via `curl -fsSI --max-time 5` against `http://azure.archive.ubuntu.com/ubuntu/dists/{noble,noble-updates,noble-backports,noble-security}/InRelease` and `http://security.ubuntu.com/ubuntu/dists/{noble,noble-updates,noble-backports,noble-security}/InRelease` (all `HTTP/1.1 200 OK` on 2026-12-09), plus `curl -fsSI --max-time 5 https://azure.archive.ubuntu.com/ubuntu/dists/noble/InRelease` (`HTTP/1.1 200 OK`, TLS handshake clean). In run `47587881714`, `bastion-boot-rehearsal` recorded `curl: (28) Operation timed out after 15001 milliseconds with 0 bytes received 000` (connect/TTFB timeout to `185.125.190.81`, not a TLS cert error). Crucially, inspecting the pinned `UBUNTU_BASE` layer (`ubuntu:24.04@sha256:534baea6a22c03a63003dbc8dbe78fe34bc0d7e595d9a9dc9834884ff530eb55`) confirmed `/etc/ssl/certs/ca-certificates.crt` is absent in stock `ubuntu:24.04`, proving non-BRH containers must use `http://`-only mirrors authenticated by `Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg`.
4. **L7 — Application layer (`apt-bounded.sh` + stock container sources):** **Verified** via `docker run --rm --network none ubuntu:24.04@sha256:534baea6a22c03a63003dbc8dbe78fe34bc0d7e595d9a9dc9834884ff530eb55 sh -c 'cat /etc/apt/sources.list.d/ubuntu.sources; ls -la /usr/lib/apt/methods/mirror*'` (only `archive.ubuntu.com` + `security.ubuntu.com` configured; `mirror+file` built-in), `apt-bounded.sh` lines 252–253 (no `Acquire::http(s)::Timeout`, `update` runs on all 12 serial containers), and empirical Docker test of `mirror+file:` + `Timeout=15` (`rc=0 elapsed=13s`).

## Research Insights

### Premise Validation (Phase 0.6)

- **#13305:** Verified OPEN via `gh issue view 13305` (no merged PR). Premise held and reproduced 12/15 locally in `plugins/soleur/test/ci-path-gating.test.sh`.
- **`ship-battery-refusal-wait.test.sh` G R11:** Verified exact file path (`plugins/soleur/test/ship-battery-refusal-wait.test.sh`), inspected `recipe_mutant R11` and recipe stubs, and reproduced 2/25 `still-green` flakes in an isolated micro-repro matching the exact `$REAL_R2` signature.
- **#12549:** Verified OPEN via `gh issue view 12549` (no merged PR; latest comment 2026-12-06 documenting `bastion-boot-rehearsal` `BRH_SKIP_CEILING`, plus 3 fresh 2026-12-09 `deploy-script-tests (1/4)` failures in runs `48267478916`, `48267086154`, `48265188364`).
- **Collision pre-check:** Ran `collision-precheck.sh` on 13305 and 12549; only hits are PR #13811 (this branch's own PR) and an unrelated `test-all.sh` process in worktree `feat-one-shot-13768-pqc-provider-probe`.
- **ADR corpus check:** Read `ADR-188` in full (all 5 amendments through 2026-10-25). Pre-baked Docker images for `git-data-runcmd-rehearsal` were explicitly rejected (T5/S1 freshness + #7535 closed on measurement), and making primary arms (`T5`, `T17`, `R4`, `git-data-ownership`) skip-eligible was rejected by CTO ruling (#9394). This plan preserves every ADR-188 non-declinable arm and amends ADR-188 inline.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. `ci-path-gating.test.sh` exits 0 deterministically across 50+ consecutive runs without SIGPIPE/EPIPE failures in `member_slice()`, while preserving every B2/B4a step-local assertion.
2. `ship-battery-refusal-wait.test.sh` G R11 deterministically kills mutant R11 regardless of process scheduling order between background `launch()` and foreground `battery-refusal-wait.sh`, and leaves zero cross-test `$REC` directory interference with R12.
3. Docker+apt fixture suites using `lib/apt-bounded.sh` use the host runner's prioritized Ubuntu mirrorlist (when `APT_CONFIG` is unset), fail over dead/stalled mirrors in 15s inside a single 90s attempt, and avoid redundant `apt-get update` round-trips across serial containers after a verified `update && install` pass, without weakening any ADR-188 fail-closed arm, GPG verification, or `_apt` tamper resistance.
4. `ADR-188` stays truthful on `main` regarding `lib/apt-bounded.sh`'s mirrorlist, timeout options, and warm-lists behavior.

**Cut List (mechanisms cut before design):**

- Pre-baked Docker image for `git-data-runcmd-rehearsal.test.sh` → property 3 → explicitly rejected by ADR-188 (#7535, T5/S1 container freshness) and adds heavy churn to `R1-PIN` and `apt-bounded.test.sh` A10.
- Switching `bastion-runcmd-rehearsal.test.sh`'s `/recipe/https.sources` to a mirrorlist → property 3 → rejected by CTO Fork 4 (breaks `https-check.sh` 24-case contract and `archive_probe` AP-021 attribution without protecting the 8 booted rows that hit `archive.ubuntu.com` directly).
- Editing `git-data-runcmd-rehearsal.test.sh` or raising `APT_BUDGET_S` / `_SUITE_BOUNDS` → property 3 → unnecessary once `lib/apt-bounded.sh` eliminates the 11 redundant updates and dead-mirror stalls; also avoids touching `fixture-relative-assert.baseline.txt:226` (exact pin 73).
- Adding a new GitHub Actions workflow/cache step in `infra-validation.yml` / `main-health-monitor.yml` → property 3 → `lib/apt-bounded.sh` reading host `/etc/apt/apt-mirrors.txt` solves mirror selection automatically across BOTH workflows and all 6 non-BRH suites with zero YAML edits.

### Empirical Probes & Key Gotchas Discovered

1. **`apt-get update` sweeps unknown files out of `Dir::State::lists`:** Empirically verified inside pinned `ubuntu:24.04`: placing `.gd-apt-updated` inside `$d/lists/` causes `apt-get update` to delete it. Therefore the warm-lists marker MUST live at **`$d/updated`** (sibling of `budget`, `spent`, `mirrors.txt`, `ubuntu.sources` in `$GD_APT_STATE`).
2. **Linux `fs.protected_regular=2` `EACCES` race on `$d/updated`:** Verified `fs.protected_regular=2` on Ubuntu 24.04 and this host. If `$d/updated` does not exist when `_apt` (uid 42) runs inside the `1777` sticky dir, uid 42 can pre-create `$d/updated` and cause root's later `>` redirect (`O_CREAT` on an entry owned by a different non-dir uid) to fail with `EACCES`. Fix: pre-create empty `: > "$dir/updated"` in `gd_apt_state_arm()` (owned by host `dir->i_uid`, before `$dir/budget`), mark it `chmod go-w` in `_gd_apt_open_state()`, and truncate `: > "$dir/updated"` on failed attempts instead of `rm -f`.
3. **`UBUNTU_BASE` ships no CA bundle (`http://`-only mirrors):** Verified inside pinned `ubuntu:24.04@sha256:534baea6a22c03a63003dbc8dbe78fe34bc0d7e595d9a9dc9834884ff530eb55`: `/etc/ssl/certs/ca-certificates.crt` does not exist (only `bastion-runcmd-rehearsal.test.sh` bind-mounts the host CA bundle under `APT_CONFIG=/recipe/apt-https.conf`). Therefore `_gd_apt_write_sources` MUST accept ONLY `http://` URIs (skipping `https://` lines from host `/etc/apt/apt-mirrors.txt`), relying on `Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg` identically to stock `ubuntu:24.04`.
4. **Debian `bookworm` (`sandbox-masked-proc-docker.test.sh`) & `arm64` OS/arch gating:** `apt-bounded.test.sh` A10 lists 7 consumers including `sandbox-masked-proc-docker.test.sh` (a never-skipping required gate running Debian `bookworm` via `node:22-slim` with `APT_CONFIG` unset, no `ubuntu-archive-keyring.gpg`, and asserting `bubblewrap 0.8.*`), and `git-data-runcmd-rehearsal.test.sh` supports `arm64` locally (`archive.ubuntu.com` returns 404 on `binary-arm64`). Therefore `Dir::Etc::sourcelist="$d/ubuntu.sources"` / `Dir::Etc::sourceparts=-` MUST activate ONLY when `[ -z "${APT_CONFIG:-}" ]` AND `ID=ubuntu` AND `VERSION_CODENAME=noble` (from `${GD_APT_OS_RELEASE:-/etc/os-release}`) AND arch is `x86_64|i686|i386` (`${GD_APT_ARCH:-$(uname -m)}`).
5. **Apt `mirror` method shuffles unprioritized entries:** In apt `methods/mirror.cc`, entries lacking `priority:<n>` default to `ULONG_MAX` and are randomly shuffled. Emit explicit `\tpriority:<n>` on every line (`priority:1..3` on defaults; preserved `priority:[1-9][0-9]*` + sequential `> max_prio` on unprioritized host entries and appended `archive`/`security` fallbacks).
6. **`apt-get update` only WARNS and exits 0 when `Dir::Etc::sourcelist` is missing:** Empirically verified (`W: Unable to read /tmp/s/missing.sources ... missing_rc=0`). Therefore `_gd_apt_install_bounded_cycle` MUST explicitly assert `[ -r "$dir/ubuntu.sources" ]` when `use_src=1` and return **`98`** (half-armed harness defect, never `100` environment decline and never silent fallback to stock `ubuntu.sources`).
7. **Protected files in the `1777` sticky state dir:** `_gd_apt_open_state` MUST loop per file (`for _pf in apt-bounded.sh mirrors.txt ubuntu.sources updated; do [ ! -e "$1/$_pf" ] || chmod go-w "$1/$_pf" 2>/dev/null || true; done`) after `chmod -R a+rwX "$1"` and `chmod +t "$1"`, and `gd_apt_install_bounded` MUST protect its post-cycle call with `[ -d "$dir" ] && { _gd_apt_open_state "$dir" 2>/dev/null || true; }` so `set -e` callers never clobber `$rc`.
8. **Static guard & baseline constraints:**
   - `plugins/soleur/scripts/ancestor-signal-helpers.baseline.txt:20-21`: pins exact text of lines 90–91 in `ship-battery-refusal-wait.test.sh` (verified via `scan-ancestor-signal-helpers.py --list`) — do NOT edit lines 90–91.
   - `plugins/soleur/test/ship-battery-refusal-wait.test.sh` `H1b` + `print_results 226`: exact assertion count must equal the `print_results` literal.
   - `plugins/soleur/test/fixture-dir-operand-assert.test.sh`: pins canonical `assert_fixture_dir` copies byte-for-byte in `apt-bounded.sh` and `apt-bounded.test.sh` — do NOT edit `assert_fixture_dir`.
   - `plugins/soleur/test/fixture-relative-assert.test.sh`: checks `assert_fixture_dir` per-function (not across caller boundaries), so `_gd_apt_write_sources` MUST call `assert_fixture_dir "$1"` itself.
   - `apps/web-platform/infra/apt-bounded.test.sh` (`PROMOTED_FILES` in `scripts/guard-vacuity-floor.test.sh`): exact row-count pin `37` appears TWICE (`[ "$checked" -lt 37 ]` and `[ "$checked" -gt 37 ]` at lines 840 and 844) — move BOTH literals together to `42`.
   - `plugins/soleur/test/ci-path-gating.test.sh` A3 uses `python3 -c 'import yaml'`: keep untouched (out of scope for #13305), and verify `ci-path-gating.test.sh` passes `.claude/hooks/grep-q-pipe-guard.test.sh`.

### CTO Technical Rulings (2026-12-09)

All architecture forks on #12549 plus the brand-survival threshold were ruled by the CTO agent on 2026-12-09 (persisted in `knowledge-base/project/specs/feat-one-shot-13305-preexisting-flakes/decision-challenges.md`, verified passing `technical-ruling-gate.sh --branch`):

- **Fork 1 (Option 1A-http, refined with OS/arch gating & `priority:<n>`):** Stage `$dir/mirrors.txt` + `$dir/ubuntu.sources` (`URIs: mirror+file:/work/apt/mirrors.txt`, `Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg`) in `gd_apt_state_arm`, parsing validated `http://`-only URIs from `${GD_APT_HOST_MIRRORS_FILE:-/etc/apt/apt-mirrors.txt}` with explicit `\tpriority:<n>` ordering (appending `http://archive.ubuntu.com/ubuntu/` + `http://security.ubuntu.com/ubuntu/` fallbacks, or defaulting to `archive` `priority:1`, `azure` `priority:2`, `security` `priority:3` when absent/empty); pass `-o Dir::Etc::sourcelist="$d/ubuntu.sources" -o Dir::Etc::sourceparts=-` ONLY when `APT_CONFIG` is unset AND OS is Ubuntu `noble` AND arch is `x86_64|i686|i386`; harden all 4 protected files with `go-w` in `_gd_apt_open_state`.
- **Fork 2 (Option 2A amended to `Acquire::Retries=1`):** Pass `-o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 -o Acquire::Retries=1` on both `update` and `install` (matching `.github/scripts/apt-install-retry.sh:43` so 1 stalled mirror costs ~31s instead of ~45s, allowing 3-mirror or dual `update+install` failover inside the single shared 90s attempt cap).
- **Fork 3 (Option 3A, refined with pre-created `$d/updated` & outer-cycle truncate):** Pre-create empty `: > "$dir/updated"` at arm time; skip `apt-get update` on `try == 1` ONLY when `$dir/updated` is readable and equals `${APT_CONFIG:-__default__}:${_os_id}:${_os_code}:${_arch}` (plain data compare, never sourced); write `$dir/updated` in outer `_gd_apt_install_bounded_cycle` ONLY after both `update` and `install` exit 0 in the same attempt; truncate `: > "$dir/updated"` on any failed attempt so `try >= 2` always runs `update` before `install`.
- **Fork 4 (Option 4A):** Leave `bastion-runcmd-rehearsal.test.sh` untouched (`APT_CONFIG=/recipe/apt-https.conf` suppresses Fork 1, preserves `https-check.sh` 24-case battery and `archive_probe` attribution, while automatically inheriting Fork 2 `Timeout=15`/`Retries=1` and Fork 3 `build-cloud` warm-lists skip).
- **Fork 5:** Amend `ADR-188` inline in PR #13811 (`amended_by:` + `## Amendment — 2026-12-09 (#12549)`).
- **Brand-survival threshold:** `brand_survival_threshold: none` with explicit sensitive-path scope-out override (`apps/web-platform/infra/lib/apt-bounded.sh` and `apt-bounded.test.sh` have zero non-test runtime/Terraform/cloud-init callers; `preflight` Check 6 Step 6.5 and review `security-sentinel` still enforce the sensitive-path boundary).

### Precedent-Diff

Side-by-side comparison against the two in-repo apt resilience precedents:

| Dimension | `.github/scripts/apt-install-retry.sh` (#13577, host runner) | `bastion-runcmd-rehearsal.test.sh` (#13290, HTTPS Docker fixture) | `apps/web-platform/infra/lib/apt-bounded.sh` (this plan) |
|---|---|---|---|
| Acquire timeouts & retries | `-o Acquire::Retries=1 -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15` | Inherits `lib/apt-bounded.sh` | Identical: `-o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 -o Acquire::Retries=1` |
| Mirrorlist / sources | Uses GitHub host's stock `/etc/apt/sources.list.d/ubuntu.sources` (`mirror+file:/etc/apt/apt-mirrors.txt`) | `APT_CONFIG=/recipe/apt-https.conf` (`https://archive.ubuntu.com/ubuntu/`, host CA bundle mounted) | Stages host-derived `http://`-only `mirrors.txt` + `ubuntu.sources` with `priority:<n>` ONLY when `APT_CONFIG` is unset + Ubuntu `noble` + `x86_64`/`i686`/`i386`; omits `sourcelist`/`sourceparts` when `APT_CONFIG` is set (BRH) or Debian (`SMP`) or `arm64` |
| Warm-lists across serial calls | Single host apt transaction per step | Shares `$WORK/aptstate` across `build-min` & `build-cloud` (same `APT_CONFIG`) | Pre-created `$dir/updated` carrying `${APT_CONFIG:-__default__}:${_os_id}:${_os_code}:${_arch}`; skips `update` on `try == 1` only after prior `update && install` rc 0; truncates on any non-zero rc |
| Failure classification | Host step retries 3x with 10s/20s backoff | `rc=100` env decline (`BRH_SKIP_CEILING`); `97/98/137` hard FAIL | Preserved verbatim (`rc=100` env decline; missing `ubuntu.sources` when `use_src=1` exits `98`) |

### Verify-the-Negative Audit (`deepen-plan` §4.45)

1. **`ci-path-gating.test.sh` early-exit pipes (`confirms`):** `member_slice()` (lines 99–102) is the sole unguarded early-exit pipe consumer; line 67 (`fetch_line`) uses `| head -1 || true` (also rewritten to direct-file `awk` in Phase 1 so zero `| head -1` pipes remain). Lines 92 & 113 read `"$PQG"` directly; lines 93, 106, 114, 122–123, 126–127 use `grep -c >/dev/null`; line 149 uses `grep | cut | sort -u`.
2. **`ship-battery-refusal-wait.test.sh` `wait.argv` parity & guards (`confirms`):** Across all `E1..E9` and `R1..R13` scenarios, every `battery-refusal-wait.sh` stub invocation maps 1:1 to a `launch()` invocation (`E8`, `E9`, `R4` never call the wait stub). `ancestor-signal-helpers.baseline.txt:20-21` pins only lines 90–91; no other repo guard/baseline references `$REC` or stub text.
3. **Repo-wide `lib/apt-bounded.sh` literal pins (`confirms`):** No test or guard outside `apt-bounded.test.sh` greps `lib/apt-bounded.sh` for `Acquire::Retries=5`, `Dir::State::lists`, `FIXTURE_APT_CAUSE`, or `apt-get update`. All 7 consumers (`git-data-runcmd-rehearsal`, `git-data-ownership`, `git-data-cutover-access`, `htpasswd-stdin`, `cloud-init-inngest-provision-unit`, `sandbox-masked-proc-docker`, `bastion-runcmd-rehearsal`) consume `FIXTURE_APT_CAUSE` logs or hash `$APT_LIB` into `IMG_MIN`.

### Existing-Suite Impact Audit (`apps/web-platform/infra/apt-bounded.test.sh`: 37 -> 42 Rows)

Full row-by-row audit of all 37 existing rows (assuming `run_helper` & `A19` seed `: > "$W/state/ubuntu.sources"`, `: > "$W/state/updated"`, `GD_APT_OS_RELEASE="$W/os-release"` (`ID=ubuntu`, `VERSION_CODENAME=noble`), `GD_APT_ARCH=x86_64`, and `_cache_apt` models the 5 new `-o` keys):

- **8 existing rows MUST be updated:**
  - `A1` (line 170): match `-o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 -o Acquire::Retries=1`.
  - `A8` (line 221): seed `: > "$W/state/ubuntu.sources"` in sub-case 2 (to isolate missing `spent`), plus add sub-case 3 (missing `ubuntu.sources` -> `rc=98` with `APT_CONFIG` unset, `rc=0` with `APT_CONFIG` set).
  - `G4-1` (line 343): warm second container skips `update` -> `_w_calls=1` (was `2`), `_w_fetch=0`, `_w_reval=0` (was `1`).
  - `G4-2` (line 357): exact whole-argv pin including `-o Dir::Etc::sourcelist=${_alt}/ubuntu.sources -o Dir::Etc::sourceparts=- ... -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 -o Acquire::Retries=1`.
  - `G4-5` (line 394): exclude all 4 protected files (`apt-bounded.sh`, `mirrors.txt`, `ubuntu.sources`, `updated`) from `! -perm -006` while checking `! -perm -004` (world-readable) and `-perm /022` (no group/other write) on all 4.
  - `G4-6` (line 422): update exact `--no-install-recommends` regex for the new `-o` options.
  - `G4-7` (line 434): extend `! -perm /022` and `-r` checks to `mirrors.txt`, `ubuntu.sources`, `updated`.
  - `G4-9` (line 469): extend `uid 1234` `mv -f`/`rm -f`/byte-identity checks to `mirrors.txt`, `ubuntu.sources`, `updated`.
- **29 existing rows stay GREEN unchanged:** `A2`, `A3`, `A3b`, `A4`, `A5`, `A6`, `A7`, `A10`, `A10b`, `A11`–`A20`, `G4-3`, `G4-4`, `G4-8`, `H1`–`H7`.
- **5 new rows added (`37 -> 42`):** `G4-10` (`APT_CONFIG` passthrough), `G4-11` (warm-lists failure truncate + refresh on `try=2` + order/cfg_key checks), `G4-12` (mirrorlist sanitization + `https://` rejection + no-trailing-newline + `priority:<n>` ordering), `G4-13` (docker-gated offline pinned-container `apt-get indextargets`/`apt-cache policy` + `apt-config` smoke with `-v "$W/state:/work/apt:ro"`), and `G4-14` (Debian `bookworm` / `aarch64` OS+arch gating suppresses `Dir::Etc::sourcelist`/`sourceparts` while preserving `Timeout=15`, `Retries=1`, and warm `$d/updated` skip). Move BOTH `checked` floor literals at lines 840 and 844 (`37 -> 42`).

### CI Path-Gating & Affected-Tests Wiring

| Edited File | Local `scripts/test-all.sh --affected` | CI Workflow / Job |
|---|---|---|
| `plugins/soleur/test/ci-path-gating.test.sh` | Selected via `SUITE_GLOBS` & `AFFECTED_PLUGINS_SOLEUR_TEST_CI_PATH_GATING_TEST_SH_PATHS`. **Note:** `.claude/hooks/grep-q-pipe-guard.test.sh` is NOT auto-selected by `plugins/` paths — run it explicitly in Phase 1. | `ci.yml` `test-scripts` leg `5`; `grep-q-pipe-guard.test.sh` runs on leg `12`. |
| `plugins/soleur/test/ship-battery-refusal-wait.test.sh` | Selected via `SUITE_GLOBS` & `AFFECTED_PLUGINS_SOLEUR_TEST_SHIP_BATTERY_REFUSAL_WAIT_TEST_SH_PATHS`. | `ci.yml` `test-scripts` leg `5`; `scan-ancestor-signal-helpers.test.sh` runs on leg `8`. |
| `apps/web-platform/infra/lib/apt-bounded.sh` & `apt-bounded.test.sh` | Sets `_infra_in_diff=1`, invokes `apps/web-platform/infra/run-registered-suites.sh`, and selects `scripts/guard-vacuity-floor` + `fixture-dir-operand-assert`. | `infra-validation.yml` (`deploy-script-tests` 4-leg matrix + `bastion-boot-rehearsal`); `ci.yml` `test-scripts` legs `3`/`7`/`8`. |
| `knowledge-base/engineering/architecture/decisions/ADR-188-a-transient-environment-decline-is-reachable-under-ci.md` | Selects `kb-semantic-guards.test.sh`, `test-affected-kb-consumers`, `plugins/soleur` (`bun test`), and always-on `lint-infra-no-human-steps`. | `ci.yml` `guards-ruleset` -> `adr-ordinals` (`scripts/check-adr-ordinals.sh`), `test-bun` (`adr-frontmatter-ordinal-guard.test.ts`), `pr-quality-guards.yml` `markdown-lint`. |

### ADR-188 Lint Constraints

- Do NOT add an `adr:` frontmatter key (`scripts/check-adr-ordinals.sh:103` and `adr-frontmatter-ordinal-guard.test.ts` fail closed on `^adr:`).
- Double-quote the 4th `amended_by:` entry (contains colon-space and `#`).
- Active `.markdownlint.json` rules: `MD001` (open new section at H2 `## Amendment — 2026-12-09 (#12549): ...`, subheadings at H3), `MD034` (wrap all `http://` URLs in backticks), `MD038` (no leading/trailing spaces inside inline code spans), `MD012`/`MD022`/`MD031`/`MD032`/`MD009`/`MD047` (single blank lines, no trailing spaces, single trailing `\n`).
- Verify with `bash scripts/markdown-lint.sh`, `bash scripts/check-adr-ordinals.sh`, and `python3 scripts/lint-infra-no-human-steps.py` on `ADR-188`.

## Open Code-Review Overlap

None — verified on 2026-12-09 against all 101 open `code-review` GitHub issues (`gh issue list --label code-review --state open --limit 200` + standalone `jq --arg path`) across all 5 files in `## Files to Edit` plus `bastion-runcmd-rehearsal.test.sh` and `git-data-runcmd-rehearsal.test.sh`.

## Proposed Solution & Technical Approach

### Implementation Phases

#### Phase 1 — Fix `plugins/soleur/test/ci-path-gating.test.sh` (#13305)

- **Target:** `plugins/soleur/test/ci-path-gating.test.sh` (`member_slice()`).
- **Change:** Rewrite `member_slice()` so it neither pipes `printf` into `awk` nor exits early before EOF:

  ```bash
  member_slice() {
    awk -v id="      - id: $1" '
      !done && $0 == id {f=1; print; next}
      f && /^[[:space:]]+- id:/ {f=0; done=1; next}
      f {print}' <<< "$ADV"
  }
  ```

- **Why both changes:** `<<< "$ADV"` removes the producer-pipe subshell entirely, and `f=0; done=1; next` (instead of `exit`) ensures `awk` drains all input to EOF while still slicing ONLY the first matching `- id:` step (matching prior behavior if any duplicate id ever existed).
- **Replace line 67 `| head -1`:** Replace `fetch_line=$(grep -n "pulls/\$PR_NUMBER/files" "$DEP" | head -1 || true)` with direct-file `fetch_line=$(awk '/pulls\/\$PR_NUMBER\/files/ {print NR ":" $0; exit}' "$DEP")` so zero early-exit pipe consumers remain anywhere in `ci-path-gating.test.sh` (`grep -c >/dev/null` is already used on lines 93, 106, 114, 122–123, 126–127).
- **Verification:** Run 50 consecutive isolated invocations (`for i in $(seq 1 50); do bash plugins/soleur/test/ci-path-gating.test.sh >/dev/null || exit 1; done`) AND run `.claude/hooks/grep-q-pipe-guard.test.sh`.

#### Phase 2 — Fix `plugins/soleur/test/ship-battery-refusal-wait.test.sh` G R11

- **Target:** `plugins/soleur/test/ship-battery-refusal-wait.test.sh` (`battery-refusal-wait.sh` stub and `run_recipe()`).
- **Changes:**
  1. In the `battery-refusal-wait.sh` stub (around lines 551–562), compute `n="$(wc -l < "$REC/wait.argv" | tr -d ' ')"` ONCE (immediately after `echo "$*" >> "$REC/wait.argv"`), and compare `head -n 1 "$log"` against `"stub battery log $n"` instead of `"stub battery log $(wc -l < "$REC/aff.argv" | tr -d ' ')"`:

     ```bash
     n="$(wc -l < "$REC/wait.argv" | tr -d ' ')"
     # fresh=0: the log still belongs to an EARLIER launch (a stale rc file let the recipe read a verdict that was not this launch's).
     # Compare against wait.argv (synchronous foreground count), NOT aff.argv (written asynchronously by the background launch):
     # when R11 omits `rm -f "$RCF"`, wait #2 can run before launch #2 has even appended to aff.argv.
     if [[ "$(head -n 1 "$log")" == "stub battery log $n" ]]; then echo "fresh=1" >> "$REC/wait.state"; else echo "fresh=0" >> "$REC/wait.state"; fi
     ```

     Reuse `$n` for `echo "epoch-$n" > "$state"` on line 561.
  2. In `run_recipe()`, allocate a fresh per-invocation `$REC` directory (`REC_SEQ=$(( ${REC_SEQ:-0} + 1 ))`; `export REC="$RECROOT/rec-$REC_SEQ"`) instead of reusing `$RECROOT/rec`, so an orphaned background `affected-tests.sh` from a fast-exiting mutant (like R11) cannot remove `$REC/aff.running` or append to `$REC/aff.argv` inside the next test (R12).
  3. **Invariants preserved:** Do NOT edit lines 90–91 (`ancestor-signal-helpers.baseline.txt:20-21`), and keep `print_results 226` matching `H1b` exact assertion count.
- **Verification:** Run the 50-iteration R11 micro-repro (`still_green=0 / 50`), run full `bash plugins/soleur/test/ship-battery-refusal-wait.test.sh` 3 consecutive times, and verify `ancestor-signal-helpers` guard stays green.

#### Phase 3 — Harden `apps/web-platform/infra/lib/apt-bounded.sh` and `apt-bounded.test.sh` (#12549)

- **Target 1:** `apps/web-platform/infra/lib/apt-bounded.sh`
  1. **Host-side mirrorlist staging in `gd_apt_state_arm()`:**
     - Add helper `_gd_apt_write_sources <dir>` (called inside `gd_apt_state_arm` **BEFORE** writing `$dir/budget` so `$dir/budget` remains the atomic armed sentinel; calls `assert_fixture_dir "$1"` itself for `fixture-relative-assert`).
     - Parse host mirrorlist from `${GD_APT_HOST_MIRRORS_FILE:-/etc/apt/apt-mirrors.txt}` using `while IFS= read -r line || [ -n "$line" ]; do` (never dropping a final line without trailing newline):
       - Strip `\r`, strip `#...` comments, trim leading/trailing whitespace, skip empty lines.
       - Extract first token (`uri`) and scan tokens `2..NF` for `^priority:[1-9][0-9]*$` (preserving explicit positive integer priorities).
       - Validate `uri` strictly under `LC_ALL=C`: MUST be `http://`-only (`https://` is skipped because stock `UBUNTU_BASE` lacks `/etc/ssl/certs/ca-certificates.crt`), with a valid hostname (`[A-Za-z0-9](../[A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9](../[A-Za-z0-9-]*[A-Za-z0-9])?)*`), optional `:[0-9]{1,5}` port, and `/[A-Za-z0-9._/-]*` path; MUST reject `@`, `..` path segments, `[[:cntrl:]]`, `file:`, `mirror+file:`, `http:///`, and `http://:`. Collapse trailing slashes to a single `/` before deduplicating.
       - Deduplicate URIs while preserving explicit priorities; assign sequential priorities `> max_prio` to any unprioritized host URIs and to appended `http://archive.ubuntu.com/ubuntu/` and `http://security.ubuntu.com/ubuntu/` fallbacks if not already present (preventing apt `methods/mirror.cc` from randomly shuffling unprioritized entries).
       - If host mirrorlist is absent or yielded 0 valid `http://` URIs, write defaults with deterministic priorities:
         1. `http://archive.ubuntu.com/ubuntu/\tpriority:1`
         2. `http://azure.archive.ubuntu.com/ubuntu/\tpriority:2`
         3. `http://security.ubuntu.com/ubuntu/\tpriority:3`
       - Validate `GD_APT_MIRROR_MOUNT` (default `/work/apt`) with `assert_fixture_dir` and reject whitespace/control chars. Write `$dir/mirrors.txt` and `$dir/ubuntu.sources`:

         ```text
         Types: deb
         URIs: mirror+file:/work/apt/mirrors.txt
         Suites: noble noble-updates noble-backports noble-security
         Components: main universe restricted multiverse
         Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
         ```

         (Never emit `Trusted:`; container path uses `${mount}/mirrors.txt` so default matches `MNT_LIT='-v "$GD_APT_STATE:/work/apt"'`.)
     - Pre-create empty `: > "$dir/updated"` inside `gd_apt_state_arm()` BEFORE writing `$dir/budget` (owned by host `dir->i_uid`, eliminating the Linux `fs.protected_regular=2` `EACCES` race with container uid 42 `_apt`).
     - Extend `_gd_apt_open_state()` (after `chmod -R a+rwX "$1"` and `chmod +t "$1"`) to loop per file: `for _pf in apt-bounded.sh mirrors.txt ubuntu.sources updated; do [ ! -e "$1/$_pf" ] || chmod go-w "$1/$_pf" 2>/dev/null || true; done`. Protect the post-cycle call in `gd_apt_install_bounded` with `[ -d "$dir" ] && { _gd_apt_open_state "$dir" 2>/dev/null || true; }` so `set -e` callers never clobber `$rc`.
  2. **Container-side OS/arch gating, transport options & warm-lists skip in `_gd_apt_install_bounded_cycle()`:**
     - Read container OS (`_os_id`, `_os_code`) from `${GD_APT_OS_RELEASE:-/etc/os-release}` (plain line parse, never sourced) and arch `_arch="${GD_APT_ARCH:-$(uname -m)}"`.
     - Enable `use_src=1` ONLY when `[ -z "${APT_CONFIG:-}" ]` AND `[ "$_os_id" = "ubuntu" ]` AND `[ "$_os_code" = "noble" ]` AND `case "$_arch" in x86_64|i686|i386) ...;; esac` (preserving `bastion-runcmd-rehearsal.test.sh` `APT_CONFIG=/recipe/apt-https.conf`, `sandbox-masked-proc-docker.test.sh` Debian `bookworm`, and local `arm64` runs).
     - When `use_src=1`: require `[ -r "$dir/ubuntu.sources" ]` — if missing, emit `GD_APT: ${dir}/ubuntu.sources is missing — the state dir is half-armed` to stderr and `return 98` (harness defect, NEVER `100` and NEVER silent fallback to stock `ubuntu.sources`).
     - Compute `cfg_key="${APT_CONFIG:-__default__}:${_os_id}:${_os_code}:${_arch}"` (plain string, never evaluated). Read `$dir/updated` safely under `set -e`: `_mk=""; if [ -r "$dir/updated" ]; then IFS= read -r _mk < "$dir/updated" || true; fi`. Set `warm=1` on `try == 1` ONLY when `[ "$_mk" = "$cfg_key" ]`; otherwise `warm=0`.
     - Pass `use_src` and `warm` as `$3` and `$4` into `timeout -k 5 "$allot" bash -c '...' _ "$dir" "$try" "$use_src" "$warm" "$@"`. Inside `bash -c`, construct `declare -a opts=()` using `"$d/..."` (double-quoted; never referencing outer `$dir` or expanding empty arrays under `set -u`):
       - When `$use_src -eq 1`: prepend `-o "Dir::Etc::sourcelist=$d/ubuntu.sources" -o "Dir::Etc::sourceparts=-"`.
       - Always append `-o "Dir::State::lists=$d/lists" -o "Dir::Cache::archives=$d/archives" -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 -o Acquire::Retries=1`.
       - When `$warm -eq 0`: run `apt-get update -qq "${opts[@]}"` then `apt-get install -y -qq --no-install-recommends "${opts[@]}" "$@"`.
       - When `$warm -eq 1`: skip `apt-get update`, emit `GD_APT_STAGE=install`, and run `apt-get install -y -qq --no-install-recommends "${opts[@]}" "$@"`.
     - Default missing `stage` fallback on warm `try == 1` to `install` (`[ -n "$stage" ] || { [ "$warm" -eq 1 ] && stage=install || stage=update; }`).
     - In outer `_gd_apt_install_bounded_cycle()`: on `rc == 0`, write `printf '%s\n' "$cfg_key" > "$dir/updated"`; on ANY non-zero `rc` (including `timeout` `124`/`137`), truncate `: > "$dir/updated"` (preserving the host-owned inode under `fs.protected_regular=2`) so `try >= 2` and any subsequent container always run `apt-get update` before `install`.
- **Target 2:** `apps/web-platform/infra/apt-bounded.test.sh`
  - Update `run_helper` (and `A19`) so synthetic state dirs seed `: > "$W/state/ubuntu.sources"` and `: > "$W/state/updated"`, and export `GD_APT_OS_RELEASE="$W/os-release"` (`ID=ubuntu`, `VERSION_CODENAME=noble`) + `GD_APT_ARCH=x86_64` so unit tests run deterministically on non-Ubuntu hosts.
  - Update `_cache_apt` allowlist (line 68) to model the exact new `-o` keys: `Dir::Etc::sourcelist|Dir::Etc::sourceparts|Dir::State::lists|Dir::Cache::archives|Acquire::http::Timeout|Acquire::https::Timeout|Acquire::Retries` (still exiting 64 on ANY unmodeled `-o` key, and asserting `[ -r "$sourcelist" ]` when `Dir::Etc::sourcelist` is passed).
  - Update all 8 affected existing rows (`A1`, `A8`, `G4-1`, `G4-2`, `G4-5`, `G4-6`, `G4-7`, `G4-9`) as enumerated in `### Existing-Suite Impact Audit` above.
  - Add 5 new behavior/regression rows (and ratchet BOTH `checked` `37` floor literals at lines 840 and 844 to `42`):
    - **G4-10 (`APT_CONFIG` passthrough):** when `APT_CONFIG=/recipe/apt-https.conf` is set, `apt-get` receives NO `Dir::Etc::sourcelist`/`Dir::Etc::sourceparts` options, still receives `Dir::State::lists`, `Dir::Cache::archives`, `Acquire::http::Timeout=15`, `Acquire::https::Timeout=15`, `Acquire::Retries=1`, and succeeds even without `$d/ubuntu.sources`.
    - **G4-11 (Warm-lists failure truncates marker and refreshes on `try=2`):** seed a warm `$d/updated` matching `__default__:ubuntu:noble:x86_64`, fail `install` once (`fail-install-once` stub mode), verify `try=1` skips `update` (`install` fails), truncates `$d/updated`, `try=2` runs `update` THEN `install` (total 3 apt calls), succeeds (`rc=0`), and re-writes `$d/updated`; ALSO verify that a mismatched `cfg_key` (`APT_CONFIG` or OS/arch) in `$d/updated` does NOT skip `update`, AND that a failed `install` after a successful `update` leaves `$d/updated` empty (`[ ! -s "$d/updated" ]`).
    - **G4-12 (Host mirrorlist parsing, `http://`-only sanitization, no-trailing-newline & `priority:<n>`):** feed `GD_APT_HOST_MIRRORS_FILE` (without trailing newline) containing `http://azure.archive.ubuntu.com/ubuntu/\tpriority:1`, an `https://` URI, comments, blank lines, and hostile/invalid lines (`http://user:pass@evil.invalid/ubuntu/`, `http:///`, `http://:`, `http://example.com/../etc`, `file:///etc/passwd`, `mirror+file:/tmp/x`, control bytes) -> verify `$d/mirrors.txt` retains ONLY valid `http://` URIs with deterministic `\tpriority:<n>` plus trailing `archive.ubuntu.com` and `security.ubuntu.com` fallbacks, never emits `Trusted:`, and when host file is absent (or `https://`-only) writes the default 3-mirror `priority:1..3` fallback list.
    - **G4-13 (Real pinned-container smoke — docker-gated like G4-9):** when `docker info` and `UBUNTU_BASE` are available locally, mount `-v "$W/state:/work/apt:ro"` into `--network none` `$UBUNTU_BASE` and run `apt-get indextargets` / `apt-cache policy` alongside `apt-config` to prove the staged `ubuntu.sources` + `mirrors.txt` parse cleanly with `Signed-By` intact and zero `AllowInsecureRepositories` / `Trusted` flags (offline, zero network dependency).
    - **G4-14 (Debian `bookworm` / `aarch64` OS+arch gating):** run `gd_apt_install_bounded` with `GD_APT_OS_RELEASE` set to `ID=debian` / `VERSION_CODENAME=bookworm` (matching `sandbox-masked-proc-docker.test.sh` `node:22-slim`) and separately with `GD_APT_ARCH=aarch64` (Ubuntu `noble` on arm64) -> verify both suppress `Dir::Etc::sourcelist`/`Dir::Etc::sourceparts`, succeed even without `$d/ubuntu.sources`, and still pass `Dir::State::lists`, `Dir::Cache::archives`, `Acquire::http::Timeout=15`, `Acquire::https::Timeout=15`, `Acquire::Retries=1` and support warm `$d/updated` skip keyed on their own `cfg_key`.

#### Phase 4 — Amend `ADR-188`

- **Target:** `knowledge-base/engineering/architecture/decisions/ADR-188-a-transient-environment-decline-is-reachable-under-ci.md`
- **Changes:**
  1. Add a double-quoted 4th entry to frontmatter `amended_by:` naming the `2026-12-09 (#12549)` amendment (do NOT add an `adr:` key).
  2. Append H2 `## Amendment — 2026-12-09 (#12549): host-derived mirrorlist failover, 15s Acquire timeouts, and warm-lists skip` after line 590 (preserving all prior amendment text intact; wrap all URLs in backticks for `MD034`), recording Forks 1–4, `http://`-only + Ubuntu `noble` / x86 OS+arch gating, `priority:<n>` ordering, pre-created `$d/updated` under `fs.protected_regular=2`, the `rc=98` half-armed `ubuntu.sources` check, and the preserved ADR-188 non-declinable primary arms.
  3. Verify `bash scripts/markdown-lint.sh`, `bash scripts/check-adr-ordinals.sh`, and `python3 scripts/lint-infra-no-human-steps.py` on `ADR-188`.

## Files to Edit

1. `plugins/soleur/test/ci-path-gating.test.sh`
2. `plugins/soleur/test/ship-battery-refusal-wait.test.sh`
3. `apps/web-platform/infra/lib/apt-bounded.sh`
4. `apps/web-platform/infra/apt-bounded.test.sh`
5. `knowledge-base/engineering/architecture/decisions/ADR-188-a-transient-environment-decline-is-reachable-under-ci.md`

## Files to Create

None.

## Alternative Approaches Considered

| Alternative | Why Rejected |
|---|---|
| Pre-baked Docker fixture image for `git-data-runcmd-rehearsal.test.sh` | Explicitly rejected by ADR-188 (#7535 closed on measurement; T5 and S1 rely on fresh `UBUNTU_BASE` container state including `[ ! -d /run/sshd ]`); would break `R1-PIN` exact count `6` and `apt-bounded.test.sh` A10 SPECS. |
| Static hardcoded mirrorlist ignoring host `/etc/apt/apt-mirrors.txt` (Fork 1B) | Rejected by CTO (2026-12-09): drifts if GitHub rotates regional runner mirrors; reading host `/etc/apt/apt-mirrors.txt` with strict sanitization stays aligned with the runner host automatically. |
| Timeouts without mirrorlist (Fork 1C) or `Acquire::Retries=2` (unamended Fork 2A) | Rejected by CTO (2026-12-09): without a mirrorlist, all 6 suites remain single-homed on `archive.ubuntu.com`; `Retries=2` costs ~45s per stalled mirror (`45s + 45s = 90s`), exhausting the single shared 90s `update && install` cap before mirror 3 is tried. `Retries=1` matches `.github/scripts/apt-install-retry.sh:43` (~31s/mirror). |
| Adding HTTPS mirrorlist failover to `bastion-runcmd-rehearsal.test.sh` (Fork 4B) | Rejected by CTO (2026-12-09): breaks `https-check.sh` 24-case single-URI contract and `archive_probe` attribution without shielding the 8 booted rows that install directly from `archive.ubuntu.com`. |
| Raising `APT_BUDGET_S` / `_SUITE_BOUNDS` or making primary arms skip-eligible | Rejected by ADR-188 (#9379, #9394 CTO ruling): weakens fail-closed supply-chain/ownership guards instead of fixing the root cause. |
| Increasing `affected-tests.sh` stub sleep in `ship-battery-refusal-wait.test.sh` instead of fixing `fresh` counter | Only masks the scheduling race on fast machines while adding wall-clock time; comparing `head -n 1 "$log"` against synchronous `wait.argv` closes Window A deterministically at 0 ms cost. |

## User-Brand Impact

- **If this lands broken, the user experiences:** No direct end-user surface is modified; if broken, CI verification on PRs and `main` (`ci-path-gating`, `ship-battery-refusal-wait`, or `deploy-script-tests` / `main-health-monitor`) could false-fail or fail to catch a real regression in `pr-quality-guards.yml`, `battery-refusal-wait.sh`, or git-data/bastion infra suites.
- **If this leaks, the user's [data / workflow / money] is exposed via:** No user data, credentials, or production runtime surface is touched; the only security boundary touched is the test-container apt state directory (`$GD_APT_STATE`), where `_gd_apt_open_state` prevents container uid 42 (`_apt`) from tampering with `apt-bounded.sh`, `mirrors.txt`, `ubuntu.sources`, or `updated` (`chmod +t` + `go-w`) and enforces `Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg`.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** All 5 edited files are offline CI test harnesses, a test-only container apt helper, and an internal ADR with zero production runtime or customer-data exposure; a defect manifests as a CI check failure, not a single-user or aggregate user-facing incident.
- `threshold: none, reason: apps/web-platform/infra/lib/apt-bounded.sh and apps/web-platform/infra/apt-bounded.test.sh are test-only CI container fixture helpers that never deploy to production hosts or touch credentials, auth, payments, or customer data.`

## Observability

```yaml
liveness_signal:
  what: "GD_APT summary and FIXTURE_APT_CAUSE diagnostic markers emitted by lib/apt-bounded.sh during infra-validation deploy-script-tests and main-health-monitor test-infra runs, plus per-suite PASS/RED lines in run-registered-suites.sh"
  cadence: "per-PR (infra-validation.yml) and every 6 hours on main (main-health-monitor.yml)"
  alert_target: "PR check status (infra-validation.yml) and ci/main-broken GitHub tracker + Sentry check-in (main-health-monitor.yml)"
  configured_in: ".github/workflows/infra-validation.yml and .github/workflows/main-health-monitor.yml"

error_reporting:
  destination: "GitHub Actions step logs + uploaded infra-suite-logs-* artifacts (infra-validation.yml) and monitor-leg-infra artifacts + Sentry monitor (main-health-monitor.yml)"
  fail_loud: "FIXTURE_APT_CAUSE: <timeout|apt-error|apt-rc> stage=<repair|update|install|none> attempt=<n> attempt_secs=<dt> spent_before=<s> budget=<s> rc=<rc> tail_lines=<k> followed by FIXTURE_APT_FAILED (rc=100) or half-armed GD_APT stderr error (rc=98)"

failure_modes:
  - mode: "All Ubuntu mirrors in mirrors.txt stall or return errors across 3 attempts"
    detection: "FIXTURE_APT_CAUSE + FIXTURE_APT_FAILED emitted on stderr (rc=100); primary arms fail CI leg loudly; skip-eligible arms emit relayed SKIP (loud) tracked by scheduled-rehearsal-skip-monitor.yml"
    alert_route: "PR check failure / main-health-monitor report job tracker + Sentry check-in"
  - mode: "Half-armed state dir missing ubuntu.sources when APT_CONFIG is unset"
    detection: "gd_apt_install_bounded exits 98 (outside env-rc allowlist 100/125) with GD_APT stderr message; never misclassified as an environment skip"
    alert_route: "Immediate hard FAIL in infra-validation.yml and apt-bounded.test.sh A8"
  - mode: "Warm-lists marker becomes stale (package removed/rotated on mirror)"
    detection: "try=1 install exits non-zero, outer cycle truncates : > $dir/updated automatically, try=2 forces fresh apt-get update before install; persistent failure emits FIXTURE_APT_CAUSE"
    alert_route: "PR check failure / main-health-monitor report job"

logs:
  where: "GitHub Actions job logs and per-suite retained logs uploaded as infra-suite-logs-* / monitor-leg-infra artifacts"
  retention: "14 days (GitHub Actions upload-artifact retention-days: 14)"

discoverability_test:
  command: "grep -c -e '^_gd_apt_write_sources()' -e '^gd_apt_install_bounded()' apps/web-platform/infra/lib/apt-bounded.sh"
  expected_output: "2"
```

## Architecture Decision (ADR/C4)

### ADR

Amend `knowledge-base/engineering/architecture/decisions/ADR-188-a-transient-environment-decline-is-reachable-under-ci.md` inline in PR #13811 (add `amended_by:` entry + `## Amendment — 2026-12-09 (#12549)` section). Supersedes the 2026-10-23 amendment's three narrower statements ("`update` still runs in every container", "`Acquire::http::Timeout` is not added", "first-container stall is not fixed") while preserving every fail-closed primary arm, rc-contract boundary (`100` vs `97/98/137`), and skip-persistence bound.

### C4 views

No C4 impact. Read all three model files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) in full on 2026-12-09:

- **External human actors checked:** `founder`, `emailSender`, `betaContact`, `contributor`, `publicReader`, `supportUser` — none added or changed.
- **External systems checked:** `github`, `dockerHub`, `anthropic`, `cloudflare`, `doppler`, etc. — Ubuntu apt mirrors are CI test-fixture package registries (deliberately not modelled as C4 elements, mirroring PyPI for `lint-ratchet` and npm for `format-lint-gate` in `model.c4:254`).
- **Containers / data stores checked:** `platform.infra.*`, `platform.webapp.*`, `platform.plugin.*` — no production container, data store, or access relationship changes; zero workflows or Sentry monitors added or removed (`plugins/soleur/test/c4-count-parity.test.sh` counts unaffected — note PyYAML is absent on this local host so C1 passed and C2+ will be verified in CI where PyYAML is installed).

### Sequencing

All code, unit tests, and the ADR-188 amendment ship atomically in PR #13811.

## Guard Contract

### Guard 1 — `ci-path-gating.test.sh` step-local detect-output binding

**Property.** Every gated member step inside `quality-advisory` in `.github/workflows/pr-quality-guards.yml` must carry both its own `outputs.<flag>` condition and the `needs.detect.result != 'success'` failure escape, evaluated deterministically without SIGPIPE/EPIPE sensitivity.

**Assembly.** Structural chokepoint: `member_slice()` in `plugins/soleur/test/ci-path-gating.test.sh` slices every `- id:` step block from the extracted `quality-advisory:` YAML block (`$ADV`) by reading `$ADV` via herestring (`<<< "$ADV"`) and scanning to EOF without `exit`, feeding both B2 and B4a loops over the `${!GATE[@]}` map.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete `outputs.client_pii` from the `client-pii-grep` step `if:` in a copy of `pr-quality-guards.yml` | RED |
| 2 | Delete `needs.detect.result != 'success'` from the `settings-json-integrity` step `if:` (second member after a compliant first) | RED |
| 3 | Empty `GATE=()` or stub `member_slice()` to emit empty output (targets the guard's own dispatch) | RED |
| 4 | Reintroduce `printf '%s\n' "$ADV" \| awk ... {exit}` under `set -uo pipefail` and run 50 iterations | RED (flakes with exit 1 / 141) |

### Guard 2 — `ship-battery-refusal-wait.test.sh` G R11 stale-rc-file mutation killer

**Property.** Removing `rm -f "$RCF";` from the recipe's `launch()` function must deterministically fail (`killed`) on every run, never producing `racy=0` due to an unstarted background launch, and never contaminating subsequent recipe test runs.

**Assembly.** Structural chokepoint: the `battery-refusal-wait.sh` stub in `plugins/soleur/test/ship-battery-refusal-wait.test.sh` synchronously increments `$REC/wait.argv` before asserting `head -n 1 "$log" == "stub battery log $(wc -l < "$REC/wait.argv")"`, and `run_recipe()` allocates a monotonic per-call `$RECROOT/rec-<seq>` directory so every recipe scenario (`E1..E9`, `R1..R13`) has isolated state.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Mutant R11 (`launch() { rm -f "$RCF";` → `launch() {`) run 50 consecutive times | RED (killed 50/50, 0 `still-green`) |
| 2 | Revert `fresh` check to compare against async `aff.argv` instead of sync `wait.argv` and run R11 50 times | RED (flakes `still-green` on fast-foreground scheduling) |
| 3 | Add a second relaunch (`10 10 42`) where launch #2 succeeds normally and launch #3 omits `rm -f "$RCF"` (second member after compliant first) | RED (killed on launch #3 with `fresh=0`) |
| 4 | Make `verdict_of` always return `still-green` or delete `mrow_recipe R11` without moving `print_results 226` (targets guard's own dispatch / `H1b` floor) | RED |

### Guard 3 — `apt-bounded.test.sh` transport, mirrorlist, warm-lists, OS/arch gating, and tamper-resistance contract

**Property.** Every `gd_apt_install_bounded` invocation uses exact-allowlisted apt options (`Acquire::http::Timeout=15`, `Acquire::https::Timeout=15`, `Acquire::Retries=1`, plus host-derived `http://`-only sanitized `Dir::Etc::sourcelist`/`sourceparts=-` with deterministic `priority:<n>` iff `APT_CONFIG` is unset AND OS is Ubuntu `noble` AND arch is `x86_64|i686|i386`), skips `update` on `try == 1` only when pre-created `$d/updated` matches `${APT_CONFIG:-__default__}:${_os_id}:${_os_code}:${_arch}` after a prior `update && install` success, truncates `$d/updated` on any failure, and keeps `apt-bounded.sh`, `mirrors.txt`, `ubuntu.sources`, and `updated` non-group/other-writable inside a sticky `1777` state dir.

**Assembly.** Structural chokepoints: `_gd_apt_write_sources` + `_gd_apt_open_state` (host arming in `apps/web-platform/infra/lib/apt-bounded.sh`), `_gd_apt_install_bounded_cycle` (single container execution loop for all 7 consumers derived by `apt-bounded.test.sh` A10 recursive census), and `_cache_apt` exact-argv stub + exact `checked` floor (`-lt 42` / `-gt 42`) in `apps/web-platform/infra/apt-bounded.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Inject `-o Acquire::AllowInsecureRepositories=true` or drop `-o Acquire::http::Timeout=15` in `lib/apt-bounded.sh` | RED (G4-2 + `_cache_apt` exit 64) |
| 2 | Write `$d/updated` after `apt-get update` succeeds BEFORE `apt-get install` runs (reorder mutation: lifetime/order bug where a failed install poisons container #2) | RED (G4-11: container #2 skips `update` on poisoned marker) |
| 3 | Pass `Dir::Etc::sourcelist` when `APT_CONFIG` is set OR on Debian `bookworm` / `aarch64`, OR silently fall back to stock sources when `$d/ubuntu.sources` is absent on Ubuntu `noble` `x86_64` with `APT_CONFIG` unset | RED (G4-10 / G4-14 / A8) |
| 4 | Leave `mirrors.txt`, `ubuntu.sources`, or `updated` group/other-writable (`0666`) after `_gd_apt_open_state` (second protected file after compliant `apt-bounded.sh`) | RED (G4-5 / G4-7 / G4-9) |
| 5 | Delete a test row or skip `row` counter increment without updating BOTH `checked` floor literals (`-lt 42` / `-gt 42`) (targets guard's own dispatch) | RED (`FAIL ANTI-VACUITY`) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "`plugins/soleur/test/ci-path-gating.test.sh` SIGPIPE flake tracked in #13305 (suspected pipefail + early awk exit in `member_slice()`, flakes ~2/15 locally and recurred in CI run 46879465703 B4a across random members)." | Phase 1 / `plugins/soleur/test/ci-path-gating.test.sh` / Guard 1 | mapped |
| 2 | "`ship-battery-refusal-wait.test.sh` G R11 flake (locate the test file in the worktree, inspect G R11 and its wait/timeout/race mechanics, reproduce or prove root cause from code + isolated runs)." | Phase 2 / `plugins/soleur/test/ship-battery-refusal-wait.test.sh` / Guard 2 | mapped |
| 3 | "Apt-mirror starvation flake tracked in #12549 ... Inspect ALL docker+apt fixture helpers and callers involved in #12549 to design a principled, clean fix that eliminates or dramatically reduces apt starvation without weakening any real assertions or liveness gates." | Phase 3 & Phase 4 / `apps/web-platform/infra/lib/apt-bounded.sh`, `apps/web-platform/infra/apt-bounded.test.sh`, `ADR-188` / Guard 3 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phase 1 (`plugins/soleur/test/ci-path-gating.test.sh`) | "`plugins/soleur/test/ci-path-gating.test.sh` SIGPIPE flake tracked in #13305 (suspected pipefail + early awk exit in `member_slice()`" (ask 1) | asked |
| Phase 2 (`plugins/soleur/test/ship-battery-refusal-wait.test.sh`) | "`ship-battery-refusal-wait.test.sh` G R11 flake (locate the test file in the worktree, inspect G R11 and its wait/timeout/race mechanics, reproduce or prove root cause from code + isolated runs)." (ask 2) | asked |
| Phase 3a (`apps/web-platform/infra/lib/apt-bounded.sh`) | "Apt-mirror starvation flake tracked in #12549 ... Inspect ALL docker+apt fixture helpers and callers involved in #12549 to design a principled, clean fix that eliminates or dramatically reduces apt starvation without weakening any real assertions or liveness gates." (ask 3) | asked |
| Phase 3b (`apps/web-platform/infra/apt-bounded.test.sh`) | — | inferred — justification: `apt-bounded.test.sh` G4-2 pins the exact `apt-get` argv of `lib/apt-bounded.sh` and G4-1/G4-5/G4-7/G4-9 pin cache and permission invariants; editing `lib/apt-bounded.sh` without updating and extending its unit guard suite immediately breaks CI and leaves the new mirrorlist/warm-lists logic untested. |
| Phase 4 (`ADR-188-a-transient-environment-decline-is-reachable-under-ci.md`) | — | inferred — justification: CTO Fork 5 ruling + `plan/SKILL.md` §2.10 (`wg-architecture-decision-is-a-plan-deliverable`); ADR-188's 2026-10-23 amendment explicitly asserts that `Acquire::http::Timeout` is not added and `update` runs in every container, so shipping Forks 1–3 without amending ADR-188 inline leaves recorded architecture contradicting `main`. |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur`, `apps/web-platform`, `knowledge-base`
- Planned files: 5 | Estimated changed lines: ~260
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — explicitly requested in one PR (#13811) and well below all three split thresholds (3 < 4 subsystems, 5 <= 25 files, ~260 <= 800 lines).

## Acceptance Criteria

- [ ] **AC1 (#13305 — `plugins/soleur/test/ci-path-gating.test.sh`):** `member_slice()` uses no early-exit pipe (`<<< "$ADV"` + `f=0; done=1; next` instead of `printf | awk ... {exit}`) and line 67 `fetch_line` uses direct-file `awk` instead of `| head -1`; 50 consecutive runs of `bash plugins/soleur/test/ci-path-gating.test.sh` exit 0 with 0 failures; mutating a gated step's `outputs.<flag>` or `needs.detect.result != 'success'` still drives B2/B4a RED.
- [ ] **AC2 (G R11 — `plugins/soleur/test/ship-battery-refusal-wait.test.sh` recipe stub & `run_recipe()`):** The `battery-refusal-wait.sh` stub compares `head -n 1 "$log"` against synchronous `wc -l < "$REC/wait.argv"` (never async `aff.argv`), and `run_recipe()` uses a unique per-invocation `$REC` directory (`REC_SEQ=$(( ${REC_SEQ:-0} + 1 ))`; `export REC="$RECROOT/rec-$REC_SEQ"`); 50 consecutive isolated runs of mutant R11 report `still_green=0 / 50`; `bash plugins/soleur/test/ship-battery-refusal-wait.test.sh` passes 3 consecutive full runs with `H1b` exact floor intact (`print_results 226`) and lines 90–91 (`ancestor-signal-helpers.baseline.txt`) untouched.
- [ ] **AC3 (#12549 Fork 1 — `apps/web-platform/infra/lib/apt-bounded.sh` `gd_apt_state_arm()` & `_gd_apt_open_state()`):** `gd_apt_state_arm` runs `_gd_apt_write_sources` (with `assert_fixture_dir "$1"`) and pre-creates empty `: > "$dir/updated"` BEFORE writing `$dir/budget`; stages `http://`-only sanitized `$dir/mirrors.txt` with explicit `\tpriority:<n>` ordering (reading `${GD_APT_HOST_MIRRORS_FILE:-/etc/apt/apt-mirrors.txt}` via `while IFS= read -r line || [ -n "$line" ]` with `archive.ubuntu.com` + `security.ubuntu.com` trailing fallbacks, or defaulting to `archive` `priority:1`, `azure` `priority:2`, `security` `priority:3`) and `$dir/ubuntu.sources` (`URIs: mirror+file:/work/apt/mirrors.txt`, `Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg`, zero `Trusted:`); `_gd_apt_open_state` clears `go-w` per file on `apt-bounded.sh`, `mirrors.txt`, `ubuntu.sources`, and `updated` inside the sticky `1777` dir.
- [ ] **AC4 (#12549 Forks 1–2 — `apps/web-platform/infra/lib/apt-bounded.sh` `_gd_apt_install_bounded_cycle()`):** When `APT_CONFIG` is unset AND container OS is Ubuntu `noble` AND arch is `x86_64|i686|i386`, missing `$dir/ubuntu.sources` exits `98` (half-armed harness defect, never `100` or silent fallback), and both `apt-get update` and `apt-get install` pass `-o Dir::Etc::sourcelist="$d/ubuntu.sources" -o Dir::Etc::sourceparts=- -o Dir::State::lists="$d/lists" -o Dir::Cache::archives="$d/archives" -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 -o Acquire::Retries=1`; when `APT_CONFIG` IS set (`bastion-runcmd-rehearsal.test.sh`) OR container is Debian (`sandbox-masked-proc-docker.test.sh`) OR `arm64`, `Dir::Etc::sourcelist`/`sourceparts` are omitted while the lists/archives/Acquire options still apply.
- [ ] **AC5 (#12549 Fork 3 — `apps/web-platform/infra/lib/apt-bounded.sh` warm-lists skip):** On `try == 1`, `apt-get update` is skipped ONLY when `$dir/updated` is readable and equals `${APT_CONFIG:-__default__}:${_os_id}:${_os_code}:${_arch}` (plain string compare, never sourced); outer `_gd_apt_install_bounded_cycle` writes `$dir/updated` ONLY after both `update` and `install` exit 0 in the same attempt, and truncates `: > "$dir/updated"` on ANY non-zero `rc` (including `timeout` `124`/`137`) so `try >= 2` always refreshes with `apt-get update` before `install`.
- [ ] **AC6 (`apps/web-platform/infra/apt-bounded.test.sh` & cross-suite guards):** `apt-bounded.test.sh` passes with all 8 updated rows (`A1`, `A8`, `G4-1`, `G4-2`, `G4-5`, `G4-6`, `G4-7`, `G4-9`), all 29 unchanged rows, and 5 new rows (`G4-10` `APT_CONFIG` passthrough, `G4-11` warm-lists failure truncate/refresh + order/config-key checks, `G4-12` `http://`-only mirrorlist sanitization + no-trailing-newline + `priority:<n>` ordering, `G4-13` offline pinned-container `-v "$W/state:/work/apt:ro"` `apt-get indextargets`/`apt-cache policy` + `apt-config` smoke, `G4-14` Debian `bookworm` / `aarch64` OS+arch gating), with BOTH `checked` floor literals moved in lockstep (`37 -> 42`) and `scripts/guard-vacuity-floor.test.sh`, `plugins/soleur/test/fixture-dir-operand-assert.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh`, and `.claude/hooks/grep-q-pipe-guard.test.sh` all passing.
- [ ] **AC7 (ADR-188 amendment & zero weakened gates):** `ADR-188` carries the double-quoted `2026-12-09 (#12549)` amendment in frontmatter `amended_by:` (no `adr:` key) and appended H2 body section, passing `bash scripts/markdown-lint.sh`, `bash scripts/check-adr-ordinals.sh`, and `python3 scripts/lint-infra-no-human-steps.py`; zero primary arms in `git-data-runcmd-rehearsal.test.sh`, `git-data-ownership.test.sh`, or `bastion-runcmd-rehearsal.test.sh` become skip-eligible; `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/git-data-runcmd-rehearsal.test.sh apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` exits 0 (keeping `fixture-relative-assert.baseline.txt` row 226 and `BRH_SKIP_CEILING` untouched).

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO Architecture Arbiter reviewed all five architecture forks on #12549 (`mirror+file:` staging, `Acquire::http(s)::Timeout=15` + `Acquire::Retries=1`, `$d/updated` warm-lists skip gated on post-`update && install` success and `${APT_CONFIG:-__default__}`, keeping `bastion-runcmd-rehearsal.test.sh` on `https://archive.ubuntu.com/ubuntu/`, and amending ADR-188 inline). Rulings persisted in `decision-challenges.md`.

### Product/UX Gate

Not applicable — Product domain not relevant (no UI-surface files match `ui-surface-terms.md`; Marketing, Operations, Legal, Sales, Finance, and Support have no cross-domain implications).

## Test Scenarios

1. **[unit] `ci-path-gating` SIGPIPE regression & stress (#13305):**
   - Given `plugins/soleur/test/ci-path-gating.test.sh` with `ADV` (~29 KB) and `set -uo pipefail`, when run 50 consecutive times locally and in CI (`SigIgn`), then all 50 runs exit 0 with 0 failed assertions.
   - Given a temporary copy of `pr-quality-guards.yml` with `outputs.client_pii` removed from `client-pii-grep`'s `if:`, when `member_slice` evaluates it, then B2 reports `FAIL`.
2. **[unit] `ship-battery-refusal-wait` G R11 determinism & isolation:**
   - Given mutant R11 (`rm -f "$RCF";` deleted from `launch()`), when executed 50 consecutive times against the updated stubs, then 50/50 runs are `killed` (`0` `still-green`), even when foreground `battery-refusal-wait.sh` runs before background launch #2 starts (`wait.argv` count = 2 != `"stub battery log 1"` -> `fresh=0` -> `racy >= 1`).
   - Given full `bash plugins/soleur/test/ship-battery-refusal-wait.test.sh`, when run 3 consecutive times, then all 226 assertions pass on every run and no `$REC` directory is shared across scenarios.
3. **[unit] `apt-bounded` mirrorlist sanitization, `http://`-only filter, no-trailing-newline & `priority:<n>` (`G4-12`):**
   - Given `GD_APT_HOST_MIRRORS_FILE` (without trailing newline) containing `http://azure.archive.ubuntu.com/ubuntu/\tpriority:1`, an `https://` line, comments, credential-bearing URLs (`http://u:p@host/`), `http:///`, `http://:`, `..` segments, `file://`, and `mirror+file:`, when `gd_apt_state_arm` runs, then `$d/mirrors.txt` contains only sanitized `http://` URIs with explicit `\tpriority:<n>` plus `archive.ubuntu.com` and `security.ubuntu.com` fallbacks, and `$d/ubuntu.sources` contains `Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg` and zero `Trusted:`.
   - Given an absent (or `https://`-only) host mirrors file, when `gd_apt_state_arm` runs, then `$d/mirrors.txt` contains the 3 default fallback URIs with `priority:1`, `priority:2`, `priority:3`.
4. **[unit] `apt-bounded` exact-argv, `APT_CONFIG` passthrough & OS/arch gating (`G4-2`, `G4-10`, `G4-14`, `A8`):**
   - Given `APT_CONFIG` unset, Ubuntu `noble`, `x86_64`, and armed state dir, when `gd_apt_install_bounded` runs, then both `update` and `install` receive exact options `-o Dir::Etc::sourcelist=<d>/ubuntu.sources -o Dir::Etc::sourceparts=- -o Dir::State::lists=<d>/lists -o Dir::Cache::archives=<d>/archives -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 -o Acquire::Retries=1`.
   - Given `APT_CONFIG` unset, Ubuntu `noble`, `x86_64`, and `$d/ubuntu.sources` missing, when `gd_apt_install_bounded` runs, then it exits `98` (half-armed) without calling `apt-get`.
   - Given `APT_CONFIG=/recipe/apt-https.conf` OR Debian `bookworm` (`sandbox-masked-proc-docker`) OR `aarch64`, when `gd_apt_install_bounded` runs, then `Dir::Etc::sourcelist`/`sourceparts` are omitted while lists/archives/Acquire options are still passed and `$d/ubuntu.sources` is not required.
5. **[unit] `apt-bounded` warm-lists skip, failure truncation, and config-key isolation (`G4-1`, `G4-11`):**
   - Given container #1 succeeds (`update && install`), when container #2 runs with the same `$GD_APT_STATE` and same `cfg_key`, then container #2 makes 1 `apt-get` call (`install` only, 0 `update` calls, 0 downloads).
   - Given warm `$d/updated` and `install` failing on `try=1`, when `gd_apt_install_bounded` retries, then `$d/updated` is truncated (`: > "$dir/updated"`), `try=2` runs `update` then `install`, and `rc=0` re-writes `$d/updated`.
   - Given `update` succeeds and `install` fails across all attempts, then `$d/updated` is empty (`[ ! -s "$d/updated" ]`) after exit.
   - Given `$d/updated` carries `__default__:ubuntu:noble:x86_64` and a subsequent call sets `APT_CONFIG=/recipe/apt-https.conf` or `ID=debian`, then `try=1` does NOT skip `update`.
6. **[integration] Real pinned container verification (`G4-13` + live suite runs):**
   - Given pinned `ubuntu:24.04@sha256:534baea6a22c03a63003dbc8dbe78fe34bc0d7e595d9a9dc9834884ff530eb55` locally with `--network none` and `-v "$W/state:/work/apt:ro"`, when `apt-get indextargets` / `apt-cache policy` and `apt-config` evaluate staged `$d/ubuntu.sources`, then `Dir::Etc::sourcelist`, `mirror+file:/work/apt/mirrors.txt`, `Acquire::http::Timeout=15`, `Acquire::https::Timeout=15`, `Acquire::Retries=1` parse cleanly with `Signed-By` intact and zero insecure-repo flags.
   - Given live Docker locally, run `bash apps/web-platform/infra/git-data-ownership.test.sh`, `bash apps/web-platform/infra/htpasswd-stdin.test.sh`, and `bash apps/web-platform/infra/sandbox-masked-proc-docker.test.sh` (and `git-data-runcmd-rehearsal.test.sh` if time permits) and confirm `GD_APT: spent=` drops sharply and all assertions pass.

## Dependencies & Risks

- **Risk 1 — `apt-bounded.test.sh` exact row-count floor (`guard-vacuity-floor.test.sh`):** `apt-bounded.test.sh` is in `PROMOTED_FILES`; forgetting to move BOTH `37` literals or leaving an uncounted row fails `apt-bounded.test.sh` and `guard-vacuity-floor.test.sh`. Mitigation: explicit AC6 verification running both suites.
- **Risk 2 — `bastion-runcmd-rehearsal.test.sh` `IMG_MIN` tag hash:** `IMG_MIN` hashes `$APT_LIB` (`bastion-runcmd-rehearsal.test.sh:1772`), so editing `lib/apt-bounded.sh` cleanly invalidates any stale local `brh-fixture:min-*` tag and forces a fresh build under the new helper — desired behavior, no stale cache collision.
- **Risk 3 — `Acquire::http::Timeout=15` + `Acquire::Retries=1` on slow single-deb transfer:** If a single `.deb` stalls for >15s mid-stream on all mirrors, it fails over and retries across 3 outer attempts. CTO dissent records the re-evaluation trigger (identical to #13512).
- **Risk 4 — `ancestor-signal-helpers.baseline.txt` drift:** Editing lines 90–91 of `ship-battery-refusal-wait.test.sh` would red `scan-ancestor-signal-helpers.py`. Mitigation: Phase 2 only touches lines ~551–576 (stub + `run_recipe()`).

## References

- Issues: #13305, #12549, #13512, #10924, #10781, #9379
- PR: #13811
- Precedent PRs/commits: `#13577` (`e11a34b056`, `.github/scripts/apt-install-retry.sh`), `#13290` (`168556e17e`, bastion HTTPS build), `#12594` (`d149ac0283`, dpkg repair), `#10892` (`773a951e16`, shared apt cache)
- ADR: `knowledge-base/engineering/architecture/decisions/ADR-188-a-transient-environment-decline-is-reachable-under-ci.md`
- Learnings:
  - `knowledge-base/project/learnings/workflow-issues/2026-10-02-early-exit-pipe-consumers-sigpipe-under-pipefail.md`
  - `knowledge-base/project/learnings/test-failures/2026-12-01-my-failable-stubs-exited-without-reading-and-ci-ignores-sigpipe.md`
  - `knowledge-base/project/learnings/2026-12-05-my-real-runner-fixture-was-written-from-memory-and-my-census-shared-its-blind-spot.md`
  - `knowledge-base/project/learnings/2026-10-02-a-shared-apt-budget-must-be-charged-in-apt-seconds-and-a-count-census-is-not-a-binding.md`
  - `knowledge-base/project/learnings/2026-10-28-a-brief-said-rc4-meant-the-monitor-lock-and-the-issue-meant-the-battery-refusal.md`
