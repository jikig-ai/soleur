---
title: "fix: Install native govulncheck before cross-arch scan in scheduled-keyward-host-watch"
type: fix
date: 2026-12-16
slug: fix-install-native-govulncheck-keyward-host-watch
branch: feat-one-shot-keyward-watch-govulncheck-arch
issue: 14171
brand_survival_threshold: aggregate pattern
lane: cross-domain
---

# fix: Install native govulncheck before cross-arch scan in scheduled-keyward-host-watch

## Enhancement Summary

**Deepened on:** 2026-12-16
**Sections enhanced:** Proposed Solution, Technical Considerations, Observability, Guard Contract, Acceptance Criteria, Test Scenarios
**Review & research passes used:** SpecFlow + Go/Bash edge-case analysis, Plan Review (`code-simplicity-reviewer` + `architecture-strategist` + Step 4.5 scoped advisor), Deepen-Plan Phase 4.45 (`verify-the-negative`, 13 confirmed / 0 contradicted / 2 external-N/A), Security + Observability + Guard Contract + Ratchet audit, and Sharp Edges pass.

### Key Improvements

1. **Resolved `M12` vs stub `go` contradiction (P1):** Default stub `go` fails closed on every `go run` call (recording `$STUB_ERR`; exit 64 on `amd64`, exit 1 + `exec format error` on non-`amd64`), while `M12` sets `STUB_GO_RUN_EXEC_HOST=1` so `GOARCH=amd64` still records `$STUB_ERR` but emits `$FIX_VULN_DIR/amd64.json` and exits 0 — allowing `for arch in amd64 arm64` to reach `arm64` and reproduce run `49692200108`'s exact `exec format error`.
2. **Closed GitHub Actions workflow-command injection hole in stderr sanitization (P1):** Replaced `sed 's/^::/ ::/'` with `LC_ALL=C sed 's/^/  | /'` on both the new `go install` stderr path and the adjacent `vuln-$arch.err` path (`actions/runner`'s `Command.TryParse` trims leading whitespace before checking `::`, and `LC_ALL=C` protects against mid-UTF-8 truncation from `tail -c 2000`).
3. **Hardened `shape.py` static checks and widened Guard 1 Assembly to match Property (P1):** Strip only full-line `#` comments (preserving `${#findings[@]}` in `file`), join `\\\n[ \t]*` continuations into logical lines, enforce `S4-no-go-run` across all jobs' `run:` steps with flag-tolerant regex, anchor `S4-govulncheck-install` (exact count 1, before `for arch in amd64 arm64`, no `GOOS=`/`GOARCH=` assignment) and `S4-govulncheck-exec-binary` (strictly between `for arch in amd64 arm64` and `done`) at line start without brittle spelling over-coupling.
4. **Hardened `go install` env isolation & binary check (P2):** Added `GOENV=off GOFLAGS=` (matching `.github/workflows/keyward-host.yml`) alongside `env -u GOOS -u GOARCH GOBIN="$out/bin"`, and tightened `[[ -x ... ]]` to `[[ -f "$out/bin/govulncheck" && -x "$out/bin/govulncheck" ]]`.
5. **Hardened test harness against vacuous passes & ratchets (P2):** Fixed `mutate_shape` to clear `$TMP/mut.yml` and fail on Python error; split `M10` into `M10a`/`M10b`/`M10c`; tightened `C1` with anchored `$TMP/gh.log` lines (`cq-assert-anchor-not-bare-token`) and `C6`/`C7`/`C8`/`C11`/`C12` with `clean` + expected `::error::` checks; kept all scratch paths under `$TMP/...` (0-site `fixture-relative-assert` budget) and avoided `cmd | grep -q` (`grep-q-pipe-guard`).

### New Considerations Discovered

- `scripts/lint-workflows.sh` intentionally exits 0 even on `rc=1` shellcheck findings, so AC7 asserts `lint-workflows: rc=0 (clean)` in stdout rather than exit code alone.
- `apps/web-platform/infra/sentry/cron-monitor-alerts.tf` keeps `scheduled_keyward_host_watch` in `local.cron_monitor_alert_unrouted` until the `#14171` O4 evidence PR; all `failure_modes` rows now state this truthfully.

## Overview

Fix `.github/workflows/scheduled-keyward-host-watch.yml` so its daily `watch` job installs pinned `golang.org/x/vuln/cmd/govulncheck@v1.10.0` once for the native runner architecture (`env -u GOOS -u GOARCH GOENV=off GOFLAGS= GOBIN="$out/bin" go install ...`), then runs `"$out/bin/govulncheck"` with `GOOS=linux GOARCH="$arch"` for both `amd64` and `arm64`. Strengthen `plugins/soleur/test/scheduled-keyward-host-watch.test.sh` statically, behaviourally, and with mutation tests so any regression back to `go run` with cross-arch `GOARCH` or cross-arch `go install` is caught before merge.

This unblocks `#14171` row O3 (rung-2 rehearsal gate in `.github/workflows/git-data-rung2-rehearsal.yml`, which requires a green scheduled run of `scheduled-keyward-host-watch.yml` on `main` within 48 h), under Epic `#13620` and ADR-341. It does **not** close `#14171` (which tracks O3–O7) or `#13620`.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues verified live:**
  - `#14171` is `OPEN` (`Operator acts for keyward slice B-2 (PR #14129; tracks #13762 and #13890, ADR-341)`). Row `O3` explicitly requires the watcher's first green scheduled run before the rung-2 rehearsal.
  - `#13620` is `OPEN` (`git-data: network-bound unlock (tang + clevis) so a seized disk cannot be opened off-network`).
  - `#13890` is `CLOSED` (closed by PR `#14129`, which introduced `.github/workflows/scheduled-keyward-host-watch.yml` and `plugins/soleur/test/scheduled-keyward-host-watch.test.sh`).
- **Failed scheduled run verified live (`gh run view 49692200108`):**
  - Event: `schedule`, branch: `main`, `createdAt: 2026-12-16T01:22:46Z`, `conclusion: failure`.
  - `chain-probe` succeeded (`conclusion: success`).
  - `watch` failed in step `Scan the toolchain, filippo.io/age and govulncheck` with `GOTOOLCHAIN: local` active:
    ```text
    ##[error]govulncheck linux/arm64 exited 1
    fork/exec /tmp/go-build2233419832/b001/exe/govulncheck: exec format error
    ```
  - `amd64` succeeded because the `ubuntu-24.04` runner is `linux/amd64`; `arm64` failed because `GOOS=linux GOARCH="arm64" go run ...` cross-compiled `govulncheck` itself to `arm64` and tried to `fork/exec` it on `amd64`.
- **Origin/main file verification:** Both `.github/workflows/scheduled-keyward-host-watch.yml` (anchor `for arch in amd64 arm64`) and `plugins/soleur/test/scheduled-keyward-host-watch.test.sh` (33/33 currently passing) exist on `origin/main` with zero drift from this worktree (`git diff origin/main -- ...` empty).
- **ADR corpus check:** `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` (section `Watcher and chain probe (T9)`) specifies daily pinned `govulncheck` in symbol mode for `linux/amd64` and `linux/arm64`. It does not mandate `go run` or reject `go install`.
- **Sibling workflow check:** `.github/workflows/keyward-host.yml` (`vuln` job) runs `go run golang.org/x/vuln/cmd/govulncheck@v1.10.0 ./...` without setting `GOOS`/`GOARCH` (native runner arch only), so it does not exhibit this cross-arch `exec format error` and is out of scope.
- **Collision pre-check:** `collision-precheck.sh 14171` and `collision-precheck.sh 13620` both returned `exit=0 prs=none foreign=none`.

### Mechanism Minimality (Phase 0.6b)

- **Property List:**
  1. `scheduled-keyward-host-watch.yml` installs pinned `golang.org/x/vuln/cmd/govulncheck@v1.10.0` once for the native runner architecture into an isolated `$RUNNER_TEMP/keyward-watch/bin/govulncheck` path regardless of ambient `GOOS`, `GOARCH`, `GOENV`, `GOFLAGS`, or `GOBIN`, and fails loud with sanitized stderr if installation fails or yields no executable regular file.
  2. `scheduled-keyward-host-watch.yml` executes that native binary with `GOOS=linux GOARCH="$arch" -scan symbol -format json ./...` for both `amd64` and `arm64`, preserving all existing JSON/OSV/title-sanitization/filing semantics.
  3. `plugins/soleur/test/scheduled-keyward-host-watch.test.sh` statically and behaviourally rejects `go run` across the workflow, rejects cross-arch/reordered/duplicate `go install`, verifies single-install + dual-arch execution under polluted ambient env, and proves every guard bites via mutation rows.
- **Authority grepped:** `.github/workflows/scheduled-keyward-host-watch.yml` (`scan` step) and `plugins/soleur/test/scheduled-keyward-host-watch.test.sh` (`shape.py` and `run_scan` stub `go`). No existing repo mechanism covers this invariant.
- **Cut List:** None — zero new code files, jobs, actions, or helper scripts are introduced.

### Go Toolchain, Precedent-Diff & Institutional Learnings

- **Go `go install pkg@version` semantics:** Since Go 1.16, `go install <pkg>@<version>` runs in module-unaware mode (ignores `apps/keyward/host/go.mod` and never modifies `go.mod`/`go.sum`), while still consulting `GOENV` and `GOFLAGS`. Precedent in `.github/workflows/keyward-host.yml` (anchor `export GOENV=off GOFLAGS=`) neutralizes both; passing `env -u GOOS -u GOARCH GOENV=off GOFLAGS= GOBIN="$out/bin"` guarantees native host compilation (`GOHOSTOS`/`GOHOSTARCH`) into `$out/bin/govulncheck` (an absolute path under `$RUNNER_TEMP`). Setting `GOBIN` also turns any accidental cross-arch `GOARCH` during `go install` into a hard Go toolchain error (`go: cannot install cross-compiled binaries when GOBIN is set`).
- **Interaction with `GOTOOLCHAIN=local`:** `actions/setup-go@924ae3a1cded613372ab5595356fb5720e22ba16` (40-char SHA `# v6.5.0`) sets `GOTOOLCHAIN=local` in `$GITHUB_ENV` using `apps/keyward/host/go.mod` (`go 1.27.5`), verified in run `49692200108` where `govulncheck@v1.10.0` built cleanly on `amd64`. `env -u GOOS -u GOARCH ...` (not `env -i`) preserves `GOTOOLCHAIN=local`.
- **How `govulncheck` handles `GOOS`/`GOARCH` in `-scan symbol` mode:** Source/symbol mode invokes `go/packages` (`go list`) inheriting `GOOS` and `GOARCH` from the environment, so a native `amd64` `govulncheck` binary accurately analyzes the `linux/arm64` call graph when invoked as `GOOS=linux GOARCH=arm64 "$out/bin/govulncheck" -scan symbol -format json ./...`.
- **Verify-the-negative pass (Phase 4.45):** 13/13 repo-verifiable negative claims confirmed against `origin/main` and worktree files, 0 contradictions, 2 external-N/A (external issue scope & Go 1.16+ toolchain behavior).
- **Relevant learnings applied:**
  - `knowledge-base/project/learnings/2026-10-07-my-watcher-suite-sampled-one-shape-per-axis-and-my-comment-called-a-load-bearing-flag-redundant.md`: Stub CLIs must refuse unexpected argv/env combinations; avoid `cmd | grep -q` / `cmd | grep -m` (`grep-q-pipe-guard`) and keep all fixture writes under `$TMP/...` (`fixture-relative-assert`: currently `FILES=1, SITES=0`).
  - `knowledge-base/project/learnings/2026-12-10-keyward-host-review-converged-when-the-bad-state-became-unrepresentable.md`: Make bad states unrepresentable in both code (`env -u GOOS -u GOARCH GOENV=off GOFLAGS= GOBIN="$out/bin"`) and tests (stub `go` refuses `go run` and cross-arch `go install`; `shape.py` strips full-line comments and joins line continuations before asserting).
  - `knowledge-base/project/constitution.md`: Use `set -euo pipefail`, `[[ ]]`, and grep-stable symbol anchors rather than line numbers in comments.

## Stack Skills

Repo-level detectors matched (note: this diff edits only `.github/workflows/*.yml` and `plugins/soleur/test/*.test.sh`, not TypeScript or Next.js source):

- `soleur:typescript-node`
- `soleur:nextjs-react` (`stack=nextjs; dirs=apps/web-platform` — untouched by this plan)

## Problem Statement / Motivation

On 2026-12-16T01:22:46Z, the first scheduled run of `.github/workflows/scheduled-keyward-host-watch.yml` on `main` (run `49692200108`) failed in `watch` (`Scan the toolchain, filippo.io/age and govulncheck`):

```bash
for arch in amd64 arm64; do
  rc=0
  GOOS=linux GOARCH="$arch" go run golang.org/x/vuln/cmd/govulncheck@v1.10.0 -scan symbol -format json ./... \
    > "$out/vuln-$arch.json" 2> "$out/vuln-$arch.err" || rc=$?
```

Because `GOOS=linux GOARCH="arm64"` applies to `go run` itself, Go cross-compiles the `govulncheck` executable to `linux/arm64` and then attempts to execute it on the `ubuntu-24.04` (`linux/amd64`) runner, immediately failing with `fork/exec /tmp/go-build.../exe/govulncheck: exec format error`.

The existing test suite (`plugins/soleur/test/scheduled-keyward-host-watch.test.sh`) passed 33/33 because its stub `go` explicitly expected `run golang.org/x/vuln/cmd/govulncheck@v1.10.0 ...` and unconditionally emitted the fixture for any `GOARCH` without modeling native-vs-cross execution.

Because `.github/workflows/git-data-rung2-rehearsal.yml` refuses unless the newest completed scheduled run of `scheduled-keyward-host-watch.yml` on `main` concluded `success` within 48 h, this defect directly blocks `#14171` row O3 (the rung-2 rehearsal) and downstream rows O4–O7.

## Proposed Solution

### 1. Workflow fix — `.github/workflows/scheduled-keyward-host-watch.yml`

In the `watch` job's `scan` step:

1. Create `"$out/bin"` alongside `"$out/findings"` (`mkdir -p "$out/findings" "$out/bin"`).
2. Before the `for arch in amd64 arm64` loop, install `govulncheck@v1.10.0` once for the native runner architecture into `"$out/bin"`:
   ```bash
   # 3. govulncheck, symbol mode, per arch. Install the pinned tool once for the native runner arch into
   # $out/bin (cross-arch compilation of the tool itself fails with exec format error on the runner), then
   # invoke the native binary with target GOOS/GOARCH so its internal `go list` analyzes each target arch.
   # JSON mode exits 0 whatever it finds, so any non-zero rc is a tool error. A reachable finding is one
   # whose trace reaches a function.
   install_rc=0
   env -u GOOS -u GOARCH GOENV=off GOFLAGS= GOBIN="$out/bin" go install golang.org/x/vuln/cmd/govulncheck@v1.10.0 \
     > "$out/govulncheck-install.err" 2>&1 || install_rc=$?
   if [[ "$install_rc" -ne 0 ]]; then
     echo "::error::go install govulncheck exited $install_rc"
     tail -c 2000 "$out/govulncheck-install.err" | LC_ALL=C tr -d '\000-\010\013-\037\177' | LC_ALL=C sed 's/^/  | /'
     exit 1
   fi
   [[ -f "$out/bin/govulncheck" && -x "$out/bin/govulncheck" ]] \
     || { echo "::error::go install govulncheck produced no executable at $out/bin/govulncheck"; exit 1; }
   ```
3. Inside the `for arch in amd64 arm64` loop, invoke the installed native binary with target arch env vars, and use the same `LC_ALL=C sed 's/^/  | /'` neutralization on `vuln-$arch.err`:
   ```bash
   : > "$out/osv-raw.txt"
   for arch in amd64 arm64; do
     rc=0
     GOOS=linux GOARCH="$arch" "$out/bin/govulncheck" -scan symbol -format json ./... \
       > "$out/vuln-$arch.json" 2> "$out/vuln-$arch.err" || rc=$?
     if [[ "$rc" -ne 0 ]]; then
       echo "::error::govulncheck linux/$arch exited $rc"
       tail -c 2000 "$out/vuln-$arch.err" | LC_ALL=C tr -d '\000-\010\013-\037\177' | LC_ALL=C sed 's/^/  | /'
       exit 1
     fi
   ```
4. Leave all downstream JSON validation (`has("config")`), OSV filtering (`OSV_RE`), finding creation, `file` step, `chain-probe` job, and `heartbeat` job untouched.

### 2. Test & Guard Strengthening — `plugins/soleur/test/scheduled-keyward-host-watch.test.sh`

1. **Static checker (`shape.py`):**
   - Add a helper `logical_lines(script)` that strips ONLY full-line comments (`not l.lstrip().startswith("#")`, preserving `${#findings[@]}` in `file`) and joins backslash-newline (`\\\n[ \t]*`) continuations into logical command lines. Apply it to `scan.run` (`sb_lines`) and to every job's `run:` body (`all_run_lines`).
   - Evaluate `S4-govulncheck-pinned`, `S4-govulncheck-symbol`, `S4-both-arches` on `sb_code = "\n".join(sb_lines)` so comments cannot satisfy them.
   - Add `S4-no-go-run`: fail if ANY logical line across `all_run_lines` matches `\bgo\s+(?:-[A-Za-z0-9=_-]+(?:\s+\S+)?\s+)*run\b` (catches `go run` anywhere in the workflow, including with interposed flags like `go -C . run` or as a second call after a compliant `go install`).
   - Add `S4-govulncheck-install` (semantic, line-start-anchored, bypass-resistant):
     - Across `all_run_lines`, find all logical lines matching `\bgo\s+install\b`. Require **count == 1** (forbids a second cross-arch `go install` anywhere in the workflow).
     - That single line must be in `sb_lines` at index `< loop_start_idx` (where `loop_start_idx` is the index of `for arch in amd64 arm64`).
     - That line must match line-start-anchored env/assignment prefix followed by `go install golang.org/x/vuln/cmd/govulncheck@v1.10.0` (so `true # go install ...` or `echo 'go install ...'` cannot pass), contain `GOBIN=`, and contain NO `GOOS=` or `GOARCH=` assignment (`(?<![A-Za-z0-9_])(GOOS|GOARCH)=` absent; `-u GOOS` / `-u GOARCH` unsets are allowed).
   - Add `S4-govulncheck-exec-binary`: find `loop_start_idx` (`for arch in amd64 arm64`) and its matching `done` line (`loop_end_idx` > `loop_start_idx`). Require a line-start-anchored logical line strictly between them invoking a `govulncheck` binary (not `go`) with `GOOS=linux`, `GOARCH=`, `-scan symbol`, and `-format json`.
2. **Harden `mutate_shape` & add static mutation rows:**
   - In `mutate_shape()`, run `rm -f "$TMP/mut.yml"` first and check the Python mutator's exit code (`|| { fail "$label (mutation failed)"; return; }`) so a broken anchor can never silently reuse a previous row's `$TMP/mut.yml`.
   - `M9`: replace `"$out/bin/govulncheck"` invocation with `go run golang.org/x/vuln/cmd/govulncheck@v1.10.0` → RED on `S4-no-go-run`.
   - `M9b`: keep the compliant native `go install` line AND add a second `GOOS=linux GOARCH="$arch" go run golang.org/x/vuln/cmd/govulncheck@v1.10.0 -scan symbol -format json ./...` inside the loop → RED on `S4-no-go-run` (second member after a compliant first).
   - `M10a`: reorder `go install` to appear after `for arch in amd64 arm64` → RED on `S4-govulncheck-install`.
   - `M10b`: add `GOARCH="$arch"` onto the `go install` line → RED on `S4-govulncheck-install`.
   - `M10c`: keep the compliant native `go install` AND add a second `GOARCH=arm64 go install golang.org/x/vuln/cmd/govulncheck@v1.10.0` inside the loop → RED on `S4-govulncheck-install`.
   - `M11`: comment out the `go install` line (`# env -u ...`) → RED on `S4-govulncheck-install` (proves comments cannot satisfy `shape.py`).
   - `M14` (own-dispatch): via a 4-line PyYAML rewrite setting `scan["run"] = "set -euo pipefail\n"` → RED on both `S4-govulncheck-install` and `S4-govulncheck-pinned`.
3. **Behavioural stub `go` & `scan` tests (`C*`):**
   - Update `$TMP/bin/go` stub:
     - Log `go GOOS=${GOOS:-} GOARCH=${GOARCH:-} GOBIN=${GOBIN:-} $*` to `$GH_LOG`.
     - If `$1 == "run"`: ALWAYS record refusal `stub-go: go run is forbidden: $*` to `$STUB_ERR`. If `${GOARCH:-}` is non-empty and `!= amd64`, print `fork/exec /tmp/go-build/b001/exe/govulncheck: exec format error` to stderr and exit 1. If `${STUB_GO_RUN_EXEC_HOST:-0} == 1` and `${GOARCH:-amd64} == amd64` and argv matches `run golang.org/x/vuln/cmd/govulncheck@v1.10.0 -scan symbol -format json ./...`, emit `"$FIX_VULN_DIR/amd64.json"` and exit 0 (so `M12` proceeds past `amd64` to hit `exec format error` on `arm64`, reproducing run `49692200108`); otherwise exit 64.
     - Accept ONLY `install golang.org/x/vuln/cmd/govulncheck@v1.10.0`; refuse (write `$STUB_ERR`, exit 64) if `${GOOS:-}` or `${GOARCH:-}` is non-empty, or if `${GOBIN:-}` is empty.
     - If `${FIX_INSTALL_RC:-0} != 0`: `printf '%s\n' "${FIX_INSTALL_ERR:-go: install failed}" >&2` and exit `"$FIX_INSTALL_RC"`.
     - Otherwise, unless `${FIX_INSTALL_NO_BIN:-0} == 1`, `mkdir -p "$GOBIN"` (matching real `go install`'s `os.MkdirAll`) and write an executable stub at `"$GOBIN/govulncheck"` that logs `govulncheck GOOS=${GOOS:-} GOARCH=${GOARCH:-} $*`, requires exact argv `-scan symbol -format json ./...`, requires `GOOS=linux` and `GOARCH` in `{amd64, arm64}`, honors `${FIX_VULN_RC:-0}`, and outputs `"$FIX_VULN_DIR/${GOARCH}.json"`.
   - Support `"${SCAN_BODY:-$TMP/scan.sh}"` in `run_scan` (mirroring `FILE_BODY` in `run_file`).
   - Update `C1`: verify `rc=0`, `clean`, `count=0`, **exactly 1** line matching `^go GOOS= GOARCH= GOBIN=.* install golang\.org/x/vuln/cmd/govulncheck@v1\.10\.0$` in `$TMP/gh.log`, and exact lines `govulncheck GOOS=linux GOARCH=amd64 -scan symbol -format json ./...` and `govulncheck GOOS=linux GOARCH=arm64 -scan symbol -format json ./...` in `$TMP/gh.log`.
   - Tighten `C6`, `C7`, `C8` to also assert `clean` and their expected `::error::` line so an install error cannot falsely pass them.
   - Add `C10` (must-PASS non-canonical input): `rm -rf "$TMP/polluted-gobin" && mkdir -p "$TMP/polluted-gobin"`, invoke `run_scan` with ambient `GOOS=darwin GOARCH=arm64 GOBIN="$TMP/polluted-gobin"` → asserts `rc=0`, `clean`, `count=0`, `[[ ! -e "$TMP/polluted-gobin/govulncheck" ]]`, and both `linux/amd64` and `linux/arm64` scanned.
   - Add `C11`: `FIX_INSTALL_RC=1` with `FIX_INSTALL_ERR=$'::error::injected\x01\n  ::warning::indented'` → asserts non-zero rc, `clean`, `! grep -q '^govulncheck ' "$TMP/gh.log"`, `grep -qxF '::error::go install govulncheck exited 1' "$TMP/out.txt"`, `! LC_ALL=C grep -q $'\x01' "$TMP/out.txt"`, and no line other than `::error::go install govulncheck exited 1` matches `^[[:space:]]*::` (all echoed lines prefixed with `  | `).
   - Add `C12`: `FIX_INSTALL_NO_BIN=1` → asserts non-zero rc, `clean`, `! grep -q '^govulncheck ' "$TMP/gh.log"`, and `grep -qF '::error::go install govulncheck produced no executable' "$TMP/out.txt"`.
4. **Behavioural mutation rows:**
   - `M12`: generate `$TMP/scan-gorun.sh` via Python (`assert old in src`) replacing `"$out/bin/govulncheck"` with `go run golang.org/x/vuln/cmd/govulncheck@v1.10.0`, run with `SCAN_BODY="$TMP/scan-gorun.sh" run_scan godl-current.json age-current.json vclean STUB_GO_RUN_EXEC_HOST=1` → asserts non-zero exit, `grep -qF 'exec format error' "$TMP/out.txt"`, AND `[[ -s "$TMP/stub.err" ]]`.
   - `M13`: generate `$TMP/scan-nounset.sh` via Python (`assert old in src`) removing `-u GOOS -u GOARCH` from `go install`, run with `SCAN_BODY="$TMP/scan-nounset.sh" run_scan godl-current.json age-current.json vclean GOOS=darwin GOARCH=arm64` → asserts non-zero exit, `grep -qF '::error::go install govulncheck exited 64' "$TMP/out.txt"`, AND `[[ -s "$TMP/stub.err" ]]`.

## Files to Edit

- `.github/workflows/scheduled-keyward-host-watch.yml` — install native `govulncheck@v1.10.0` once into `"$out/bin"` with `env -u GOOS -u GOARCH GOENV=off GOFLAGS= GOBIN="$out/bin"` before the arch loop; invoke `"$out/bin/govulncheck"` inside the loop; harden stderr neutralization (`LC_ALL=C sed 's/^/  | /'`) and regular-file executable check (`-f && -x`).
- `plugins/soleur/test/scheduled-keyward-host-watch.test.sh` — harden `shape.py` (full-line comment stripping, continuation joining, `S4-no-go-run` across all jobs, `S4-govulncheck-install`, `S4-govulncheck-exec-binary`), harden `mutate_shape`, update stub `go` (`go install` + `go run` refusal / `STUB_GO_RUN_EXEC_HOST=1` `exec format error` simulation), tighten `C1`/`C6`–`C8`, and add `C10`–`C12` + `M9`/`M9b`/`M10a`/`M10b`/`M10c`/`M11`/`M12`/`M13`/`M14`.

## Files to Create

None (code/workflow files). Planning artifacts only under `knowledge-base/project/plans/` and `knowledge-base/project/specs/feat-one-shot-keyward-watch-govulncheck-arch/`.

## Open Code-Review Overlap

None — queried `gh issue list --label code-review --state open --limit 200` and searched bodies for both `.github/workflows/scheduled-keyward-host-watch.yml` and `plugins/soleur/test/scheduled-keyward-host-watch.test.sh`; 0 matches.

## Technical Considerations

- **Why `GOBIN="$out/bin"` instead of `$(go env GOPATH)/bin`:**
  - If `GOBIN` is already set in the runner environment, `go install` writes to `$GOBIN` and ignores `$(go env GOPATH)/bin`, causing a subsequent `"$(go env GOPATH)/bin/govulncheck"` call to fail or execute a stale binary.
  - Scoping `GOBIN="$out/bin"` to the single `go install` command puts the binary in `$RUNNER_TEMP/keyward-watch/bin/govulncheck` (wiped at step start by `rm -rf "$out"`), never leaks `GOBIN` to subsequent commands, avoids mocking `go env GOPATH` in tests, and causes Go itself to fail closed if `GOARCH` is ever accidentally set during install.
- **Why `env -u GOOS -u GOARCH GOENV=off GOFLAGS=` instead of relying on ambient env:**
  - Explicitly unsetting `GOOS`/`GOARCH` and neutralizing `GOENV`/`GOFLAGS` (matching `.github/workflows/keyward-host.yml`) guarantees native host compilation (`GOHOSTOS`/`GOHOSTARCH`) regardless of runner environment or `~/.config/go/env`, while preserving `GOTOOLCHAIN=local` set by `actions/setup-go`.
- **Untrusted stderr sanitization:**
  - Both `govulncheck-install.err` and `vuln-$arch.err` bound output (`tail -c 2000`), strip control bytes (`LC_ALL=C tr -d '\000-\010\013-\037\177'`), and prefix every line with `  | ` under `LC_ALL=C sed 's/^/  | /'` so `actions/runner`'s `Command.TryParse` (which trims leading whitespace before checking `::`) can never parse untrusted stderr as a workflow command, and split UTF-8 bytes never trigger locale errors.
- **Repo ratchets & lints:**
  - Avoid `cmd | grep -q` and `cmd | grep -m` in `plugins/soleur/test/scheduled-keyward-host-watch.test.sh` (`grep-q-pipe-guard`).
  - Root all new scratch/fixture paths directly under `$TMP/...` (`fixture-relative-assert`: verified `FILES=1, SITES=0` baseline).
  - Verify `bash scripts/lint-workflows.sh .github/workflows/scheduled-keyward-host-watch.yml` prints `lint-workflows: rc=0 (clean)` (not merely exit 0).
- **Security & NFRs:** No new permissions (`watch` keeps `contents: read` + `issues: write`), no new secrets, no new external network hosts (`go install` uses the Go module proxy/checksum DB already used by `go run`).

## User-Brand Impact

- **If this lands broken, the user experiences:** A continuously failing daily `scheduled-keyward-host-watch.yml` workflow keeps `#14171` O3 (rung-2 rehearsal) blocked so `git-data` remains on its legacy LUKS unlock path longer, or silently dropping `arm64` scanning leaves future `linux/arm64` `keyward-host` builds exposed to unflagged Go CVEs.
- **If this leaks, the user's workflow/data is exposed via:** No user data or credentials are processed by this workflow (only `GITHUB_TOKEN` with `issues: write` and public Sentry heartbeat DSN parts); malformed stderr without non-whitespace prefixing could inject workflow annotations into a public GitHub Actions log, mitigated by `tr` + `LC_ALL=C sed 's/^/  | /'` neutralization.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** Degrading daily dependency/CVE monitoring or delaying the rung-2 rehearsal degrades fleet security posture over time rather than breaking or leaking an active user's session immediately, so `aggregate pattern` applies rather than `single-user incident` or `none`.

## Observability

```yaml
liveness_signal:
  what: "Sentry cron monitor `scheduled-keyward-host-watch` check-in (`ok` only when both `watch` and `chain-probe` jobs succeed; `error` on any failure/cancel/skip)"
  cadence: "daily (cron `23 5 * * *` UTC, 1320-minute checkin margin)"
  alert_target: "Sentry cron monitor `scheduled-keyward-host-watch` (currently listed in `local.cron_monitor_alert_unrouted` in `apps/web-platform/infra/sentry/cron-monitor-alerts.tf` under the two-PR rule; moves into `sentry_alert.cron_monitor_failure` email routing on the `#14171` O4 evidence PR)"
  configured_in: ".github/workflows/scheduled-keyward-host-watch.yml (job `heartbeat`, step `Sentry check-in (final)`) and apps/web-platform/infra/sentry/cron-monitors.tf (`resource \"sentry_cron_monitor\" \"scheduled_keyward_host_watch\"`)"

error_reporting:
  destination: "GitHub Actions workflow run log (`::error::` annotations, Layer 6) and Sentry project `web-platform` cron monitor `scheduled-keyward-host-watch` (`./.github/actions/sentry-heartbeat` via `SENTRY_INGEST_DOMAIN`/`SENTRY_PROJECT_ID`/`SENTRY_PUBLIC_KEY`)"
  fail_loud: "Non-zero exit from `go install` emits `::error::go install govulncheck exited <rc>` plus sanitized stderr tail and exits 1; missing executable emits `::error::go install govulncheck produced no executable at <path>` and exits 1; per-arch scan errors emit `::error::govulncheck linux/<arch> exited <rc>` and fail `watch`, causing `heartbeat` to check in `error`."

failure_modes:
  - mode: "go install of govulncheck@v1.10.0 fails (proxy/network error, compile error, or toolchain mismatch)"
    detection: "Layer 6 workflow run log emits `::error::go install govulncheck exited <rc>` with sanitized stderr and exits 1, skipping `file` and failing `watch`; `heartbeat` emits an `error` check-in to Sentry monitor `scheduled-keyward-host-watch`."
    alert_route: "Sentry monitor `scheduled-keyward-host-watch` (currently unrouted in `local.cron_monitor_alert_unrouted` until the `#14171` O4 evidence PR moves it into `sentry_alert.cron_monitor_failure`) + Layer 6 workflow run log (`gh run view --log-failed`) + `git-data-rung2-rehearsal.yml` refuses O3 if no green scheduled run exists within 48 h."
  - mode: "go install exits 0 without producing an executable regular file at $out/bin/govulncheck"
    detection: "Layer 6 workflow run log fails `[[ -f \"$out/bin/govulncheck\" && -x \"$out/bin/govulncheck\" ]]` and emits `::error::go install govulncheck produced no executable at ...` with exit 1; `heartbeat` checks in `error` to Sentry monitor `scheduled-keyward-host-watch`."
    alert_route: "Sentry monitor `scheduled-keyward-host-watch` (currently unrouted in `local.cron_monitor_alert_unrouted` until O4) + Layer 6 workflow run log."
  - mode: "govulncheck fails on linux/amd64 or linux/arm64 (including any regression to cross-arch exec format error)"
    detection: "Layer 6 workflow run log emits `::error::govulncheck linux/<arch> exited <rc>` with sanitized stderr tail and exits 1; `heartbeat` checks in `error` to Sentry monitor `scheduled-keyward-host-watch`."
    alert_route: "Sentry monitor `scheduled-keyward-host-watch` (currently unrouted in `local.cron_monitor_alert_unrouted` until O4) + Layer 6 workflow run log."
  - mode: "Scheduled workflow stops running or misses its daily window"
    detection: "Sentry monitor `scheduled-keyward-host-watch` flags a missed check-in after the 1320-minute margin; `git-data-rung2-rehearsal.yml` also refuses with `watcher_stale` after 48 h."
    alert_route: "Sentry monitor `scheduled-keyward-host-watch` (routed to `sentry_alert.cron_monitor_failure` on O4) + `git-data-rung2-rehearsal.yml` Layer 6 refusal."

logs:
  where: "GitHub Actions run logs for `.github/workflows/scheduled-keyward-host-watch.yml` (inspectable locally via `gh run list --workflow scheduled-keyward-host-watch.yml --event schedule -L 5` and `gh run view <id> --log-failed`; no SSH)"
  retention: "90 days (GitHub Actions repository default)"

discoverability_test:
  command: grep -nF 'scheduled-keyward-host-watch' .github/workflows/scheduled-keyward-host-watch.yml apps/web-platform/infra/sentry/cron-monitors.tf
  expected_output: "scheduled-keyward-host-watch"
```

## Guard Contract

### Guard 1 — Native `govulncheck` install and cross-arch scan guard (`scheduled-keyward-host-watch.test.sh`)

**Property.** `.github/workflows/scheduled-keyward-host-watch.yml` never invokes `go run` and always installs pinned `golang.org/x/vuln/cmd/govulncheck@v1.10.0` exactly once for the native host architecture into an isolated `$out/bin` (with `GOOS`/`GOARCH` unset) before scanning both `linux/amd64` and `linux/arm64` via that installed binary.

**Assembly.** Every `run:` script across ALL jobs of `.github/workflows/scheduled-keyward-host-watch.yml` (parsed via PyYAML, full-line `#` comments stripped, `\\\n` continuations joined into logical lines before static checks) AND the live runtime execution of the extracted `scan` step under `bash --noprofile --norc -eo pipefail` with the strict `go` stub on `PATH` (which intercepts every `go` invocation, refuses `go run`, enforces empty `GOOS`/`GOARCH` and non-empty `GOBIN` on `go install`, and materializes the executable `$GOBIN/govulncheck` stub that enforces `GOOS=linux` and `GOARCH` ∈ `{amd64, arm64}`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Revert the arch loop to `GOOS=linux GOARCH="$arch" go run golang.org/x/vuln/cmd/govulncheck@v1.10.0 ...` (exact run `49692200108` defect) | RED (`S4-no-go-run` via `M9` static AND `M12` behavioural `exec format error` under `STUB_GO_RUN_EXEC_HOST=1`) |
| 2 | Empty the `scan` step body (`scan["run"] = "set -euo pipefail\n"` via PyYAML) — guard's own dispatch | RED (`S4-govulncheck-install` and `S4-govulncheck-pinned`, `M14`) |
| 3 | Keep the compliant native `go install` line AND add a second `GOOS=linux GOARCH="$arch" go run golang.org/x/vuln/cmd/govulncheck@v1.10.0` call inside the loop — second member after a compliant first | RED (`S4-no-go-run`, `M9b`) |
| 4 | Move `go install` after `for arch in amd64 arm64` (`M10a`), set `GOARCH="$arch"` on `go install` (`M10b`), or add a second cross-arch `go install` inside the loop (`M10c`) — reorder / cross-arch / second-install violations | RED (`S4-govulncheck-install`, `M10a`/`M10b`/`M10c`) |
| 5 | Comment out the `go install` line (`# env -u GOOS ...`) — comment-decoy bypass | RED (`S4-govulncheck-install`, `M11`) |
| 6 | Drop `-u GOOS -u GOARCH` from `go install` and run with ambient `GOOS=darwin GOARCH=arm64` | RED (`M13` behavioural via stub `go` exit 64 + `$STUB_ERR`) |

**Harness rows.** Suite-mutation proof: `M12` runs the behavioural `run_scan` harness with `STUB_GO_RUN_EXEC_HOST=1` against a `go run` mutant and asserts non-zero exit, `exec format error`, and non-empty `$STUB_ERR` (proving the behavioural harness reproduces and catches the production bug rather than passing passively). Must-PASS non-canonical input: `C10` runs the real `scan` step with pre-created `$TMP/polluted-gobin` and polluted ambient `GOOS=darwin GOARCH=arm64 GOBIN="$TMP/polluted-gobin"` and asserts exit 0, `clean`, zero writes to `$TMP/polluted-gobin`, and both `linux/amd64` and `linux/arm64` scanned.

**Anchor.** Real GitHub Actions `ubuntu-24.04` (`linux/amd64`) runner executing `scheduled-keyward-host-watch.yml` on `main` (verified post-merge by `workflow_dispatch` and the next daily `schedule:` run, gated by `git-data-rung2-rehearsal.yml`).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Fix the `.github/workflows/scheduled-keyward-host-watch.yml` bug that broke its first scheduled run (run `49692200108` at `2026-12-16T01:22:46Z`): `GOOS=linux GOARCH=\"$arch\" go run golang.org/x/vuln/cmd/govulncheck@v1.10.0 -scan symbol -format json ./...` cross-compiles `govulncheck` itself to `arm64` and fails on the `amd64` runner with `fork/exec /tmp/go-build.../exe/govulncheck: exec format error`." | Proposed Solution §1 / `.github/workflows/scheduled-keyward-host-watch.yml` | mapped |
| 2 | "Install `govulncheck@v1.10.0` once for the native runner arch (`go install`), then run `GOOS=linux GOARCH=\"$arch\"` against that installed native `govulncheck` binary for both `amd64` and `arm64`" | Proposed Solution §1 (`env -u GOOS -u GOARCH GOENV=off GOFLAGS= GOBIN="$out/bin" go install ...` + loop invoking `"$out/bin/govulncheck"`) / AC1–AC3 | mapped |
| 3 | "strengthen `plugins/soleur/test/scheduled-keyward-host-watch.test.sh` so a regression back to `go run` with cross-arch `GOARCH` is caught statically and behaviourally (including a mutation test)." | Proposed Solution §2 (`shape.py` `S4-*`, `mutate_shape` hardening, updated `go` stub, `C1`/`C6`–`C8`/`C10`–`C12`, `M9`–`M14`) / AC4–AC7 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `.github/workflows/scheduled-keyward-host-watch.yml` (`env -u GOOS -u GOARCH GOENV=off GOFLAGS= GOBIN="$out/bin" go install` + sanitized error check + `[[ -f && -x ]]` check + `"$out/bin/govulncheck"` loop) | "Install `govulncheck@v1.10.0` once for the native runner arch (`go install`), then run `GOOS=linux GOARCH=\"$arch\"` against that installed native `govulncheck` binary for both `amd64` and `arm64`" (asks 1–2) | asked |
| `plugins/soleur/test/scheduled-keyward-host-watch.test.sh` (`shape.py` comment-stripping + continuation joining + `S4-no-go-run` + `S4-govulncheck-install` + `S4-govulncheck-exec-binary` + `mutate_shape` fix + updated `go` stub + `C1`/`C6`–`C8`/`C10`–`C12` + `M9`–`M14`) | "strengthen `plugins/soleur/test/scheduled-keyward-host-watch.test.sh` so a regression back to `go run` with cross-arch `GOARCH` is caught statically and behaviourally (including a mutation test)." (ask 3) | asked |

### Split Assessment

- Subsystems touched: 2 — `.github`, `plugins/soleur`
- Planned files: 2 | Estimated changed lines: ~140
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC1 (Native single install):** `.github/workflows/scheduled-keyward-host-watch.yml` (`watch` job, `scan` step) installs `golang.org/x/vuln/cmd/govulncheck@v1.10.0` once before the `for arch in amd64 arm64` loop using `env -u GOOS -u GOARCH GOENV=off GOFLAGS= GOBIN="$out/bin" go install golang.org/x/vuln/cmd/govulncheck@v1.10.0`, without setting `GOOS` or `GOARCH` on `go install`.
- [ ] **AC2 (Fail-loud sanitized install error & regular-file executable check):** Non-zero exit from `go install` emits `::error::go install govulncheck exited <rc>` with sanitized stderr tail (`tail -c 2000`, control bytes stripped via `LC_ALL=C tr`, every line prefixed via `LC_ALL=C sed 's/^/  | /'` so leading-space `::` lines cannot be parsed as workflow commands) and exits 1 (with the same `LC_ALL=C sed 's/^/  | /'` applied to `vuln-$arch.err`); absence of an executable regular file (`[[ -f "$out/bin/govulncheck" && -x "$out/bin/govulncheck" ]]`) emits `::error::go install govulncheck produced no executable at ...` and exits 1.
- [ ] **AC3 (Cross-arch symbol scan via native binary):** Inside `for arch in amd64 arm64`, `scan` executes `GOOS=linux GOARCH="$arch" "$out/bin/govulncheck" -scan symbol -format json ./...` and the entire workflow contains zero non-comment `go run` invocations.
- [ ] **AC4 (Static guard + continuation & comment resistance):** `plugins/soleur/test/scheduled-keyward-host-watch.test.sh` (`shape.py`) strips full-line `#` comments (preserving `${#findings[@]}`) and joins `\\\n` continuations before evaluating `S4-*`; enforces `S4-no-go-run` across all jobs' `run:` steps (flag-tolerant), `S4-govulncheck-install` (exact count 1 across all jobs, pinned `@v1.10.0`, line-start anchored, explicit `GOBIN=`, no `GOOS=`/`GOARCH=` assignment, strictly before `for arch in amd64 arm64`), and `S4-govulncheck-exec-binary` (line-start anchored, strictly between `for arch in amd64 arm64` and `done`).
- [ ] **AC5 (Behavioural verification & ambient-env isolation):** `plugins/soleur/test/scheduled-keyward-host-watch.test.sh` proves (`C1`, `C6`–`C8`, `C10`–`C12`) that `go install` runs exactly once with empty `GOOS`/`GOARCH` and isolated `GOBIN` even under polluted ambient `GOOS=darwin GOARCH=arm64 GOBIN="$TMP/polluted-gobin"`, installed `govulncheck` scans both `linux/amd64` and `linux/arm64` (anchored log assertions), install failures sanitize control bytes and leading-space `::` lines and fail loud without running `govulncheck`, missing installed binaries fail loud, and `C6`/`C7`/`C8`/`C11`/`C12` each assert `clean` plus their expected `::error::` output.
- [ ] **AC6 (Static & behavioural mutation tests):** `mutate_shape` clears `$TMP/mut.yml` and checks Python exit status; mutation rows `M9`, `M9b`, `M10a`, `M10b`, `M10c`, `M11`, `M12` (using `STUB_GO_RUN_EXEC_HOST=1` to hit `exec format error` on `arm64`), `M13`, and `M14` (PyYAML empty-`scan` own-dispatch) each drive their target guard RED.
- [ ] **AC7 (Lint, ratchets & suite green):** `bash plugins/soleur/test/scheduled-keyward-host-watch.test.sh` exits 0 with 0 failures; `bash scripts/lint-workflows.sh .github/workflows/scheduled-keyward-host-watch.yml` prints `lint-workflows: rc=0 (clean)`; `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative plugins/soleur/test/scheduled-keyward-host-watch.test.sh` reports `SITES=0`; and zero `grep-q-pipe-guard` violations are introduced.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — targeted CI workflow and shell-test bug fix on an existing ADR-341 watcher.

## Test Scenarios

### Static & Guard Mutation Tests (`unit`)

- **Given** the fixed `.github/workflows/scheduled-keyward-host-watch.yml`, **when** `shape.py` runs, **then** all `S1`–`S11` rows (including `S4-no-go-run`, `S4-govulncheck-install`, `S4-govulncheck-exec-binary`) pass (`rc=0`).
- **Given** a mutated workflow reverting `"$out/bin/govulncheck"` back to `go run golang.org/x/vuln/cmd/govulncheck@v1.10.0` (`M9`) or adding a second `go run` after a compliant `go install` (`M9b`), **when** `shape.py` runs, **then** it exits non-zero reporting `S4-no-go-run`.
- **Given** a mutated workflow moving `go install` after `for arch in amd64 arm64` (`M10a`), setting `GOARCH="$arch"` on `go install` (`M10b`), or adding a second cross-arch `go install` inside the loop (`M10c`), **when** `shape.py` runs, **then** it exits non-zero reporting `S4-govulncheck-install`.
- **Given** a mutated workflow commenting out `go install` (`M11`) or emptying `scan["run"]` to `"set -euo pipefail\n"` via PyYAML (`M14`), **when** `shape.py` runs, **then** it exits non-zero reporting `S4-govulncheck-install` (and `S4-govulncheck-pinned` on `M14`).

### Behavioural Regression & Edge-Case Tests (`integration`)

- **Given** current Go/age fixtures and clean `govulncheck` JSON for both arches (`C1`), **when** the extracted `scan` step runs, **then** `rc=0`, `clean`, `count=0`, `^go GOOS= GOARCH= GOBIN=.* install golang\.org/x/vuln/cmd/govulncheck@v1\.10\.0$` appears exactly once in `$TMP/gh.log`, and `$TMP/gh.log` contains exact lines for both `govulncheck GOOS=linux GOARCH=amd64 -scan symbol -format json ./...` and `govulncheck GOOS=linux GOARCH=arm64 -scan symbol -format json ./...`.
- **Given** pre-created `$TMP/polluted-gobin` and polluted ambient `GOOS=darwin GOARCH=arm64 GOBIN="$TMP/polluted-gobin"` (`C10`, must-PASS non-canonical), **when** the extracted `scan` step runs, **then** `rc=0`, `clean`, `count=0`, `[[ ! -e "$TMP/polluted-gobin/govulncheck" ]]`, and both `linux/amd64` and `linux/arm64` are scanned.
- **Given** `FIX_INSTALL_RC=1` and `FIX_INSTALL_ERR=$'::error::injected\x01\n  ::warning::indented'` (`C11`), **when** `scan` runs, **then** `rc=1`, `clean`, `govulncheck` is never invoked, stdout contains `::error::go install govulncheck exited 1`, `\x01` is stripped, and no echoed line matches `^[[:space:]]*::` (all stderr lines prefixed with `  | `).
- **Given** `FIX_INSTALL_NO_BIN=1` (`C12`), **when** `scan` runs, **then** `rc=1`, `clean`, `govulncheck` is never invoked, and stdout contains `::error::go install govulncheck produced no executable`.
- **Given** a Python-mutated `scan.sh` (`assert old in src`) reverting to `GOOS=linux GOARCH="$arch" go run golang.org/x/vuln/cmd/govulncheck@v1.10.0` (`M12`) with `STUB_GO_RUN_EXEC_HOST=1`, **when** `run_scan` executes it, **then** it fails non-zero, logs `exec format error` on `arm64`, and leaves `$TMP/stub.err` non-empty.
- **Given** a Python-mutated `scan.sh` (`assert old in src`) with `-u GOOS -u GOARCH` removed from `go install` (`M13`) under ambient `GOOS=darwin GOARCH=arm64`, **when** `run_scan` executes it, **then** it fails non-zero with `::error::go install govulncheck exited 64` and leaves `$TMP/stub.err` non-empty.

### Verification Commands (for `soleur:work` / `soleur:qa`)

- `bash plugins/soleur/test/scheduled-keyward-host-watch.test.sh` — expects exit 0 and `0 failed`.
- `bash scripts/lint-workflows.sh .github/workflows/scheduled-keyward-host-watch.yml` — expects `lint-workflows: rc=0 (clean)`.
- `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative plugins/soleur/test/scheduled-keyward-host-watch.test.sh` — expects `SITES=0`.
- Post-merge live verification (outside this PR's CI): dispatch `.github/workflows/scheduled-keyward-host-watch.yml` via `workflow_dispatch` on `main` (and verify the next `schedule:` run for O3's 48 h gate).

## Dependencies & Risks

- **No blockers:** All dependencies (`actions/setup-go@924ae3a1cded613372ab5595356fb5720e22ba16` 40-char SHA `# v6.5.0`, Go `1.27.5` from `apps/keyward/host/go.mod`, `golang.org/x/vuln/cmd/govulncheck@v1.10.0`) are already pinned and proven working on `amd64` in run `49692200108`.
- **Risk — `workflow_dispatch` vs `schedule` for O3:** `.github/workflows/git-data-rung2-rehearsal.yml` explicitly requires an `event == "schedule"` green run on `main` (not `workflow_dispatch`). Merging this fix enables `workflow_dispatch` smoke-verification immediately, and the next daily `05:23 UTC` scheduled run unblocks O3.
- **Risk — `go install` + `GOTOOLCHAIN=local`:** Verified in run `49692200108` that `govulncheck@v1.10.0` builds cleanly under `go 1.27.5` with `GOTOOLCHAIN=local`.

## References & Research

- Failed scheduled run: [actions/runs/49692200108](https://github.com/jikig-ai/soleur/actions/runs/49692200108) (2026-12-16T01:22:46Z)
- Blocking tracker: `#14171` (row O3), Epic `#13620`, introducing PR `#14129` (`#13890`)
- Architecture decision: `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` (T9)
- Target files: `.github/workflows/scheduled-keyward-host-watch.yml`, `plugins/soleur/test/scheduled-keyward-host-watch.test.sh`
- Sibling precedent: `.github/workflows/keyward-host.yml` (`export GOENV=off GOFLAGS=`)
- Sentry monitor IaC: `apps/web-platform/infra/sentry/cron-monitors.tf` (`scheduled_keyward_host_watch`), `apps/web-platform/infra/sentry/cron-monitor-alerts.tf` (`local.cron_monitor_alert_unrouted`)
