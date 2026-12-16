# Tasks: fix-install-native-govulncheck-keyward-host-watch

Plan: `knowledge-base/project/plans/2026-12-16-fix-install-native-govulncheck-keyward-host-watch-plan.md`
Branch: `feat-one-shot-keyward-watch-govulncheck-arch`
Tracks: `#14171` (unblocks row O3), Epic `#13620`, ADR-341 (do not auto-close `#14171` or `#13620`)

## Phase 1: RED-Phase Test & Guard Updates (`plugins/soleur/test/scheduled-keyward-host-watch.test.sh`)

- [x] 1.1 Harden `shape.py` in `plugins/soleur/test/scheduled-keyward-host-watch.test.sh`
  - [x] 1.1.1 Add `logical_lines(script)` stripping full-line `#` comments (preserving `${#findings[@]}`) and joining `\\\n[ \t]*` continuations for `scan.run` (`sb_lines`) and all jobs' `run:` bodies (`all_run_lines`)
  - [x] 1.1.2 Evaluate `S4-govulncheck-pinned`, `S4-govulncheck-symbol`, and `S4-both-arches` on `sb_code`
  - [x] 1.1.3 Add `S4-no-go-run` across `all_run_lines` with flag-tolerant regex `\bgo\s+(?:-[A-Za-z0-9=_-]+(?:\s+\S+)?\s+)*run\b`
  - [x] 1.1.4 Add `S4-govulncheck-install` requiring exactly 1 `\bgo\s+install\b` logical line across `all_run_lines`, line-start anchored in `sb_lines` strictly before `for arch in amd64 arm64`, pinned to `golang.org/x/vuln/cmd/govulncheck@v1.10.0`, setting `GOBIN=`, and containing no `GOOS=`/`GOARCH=` assignment
  - [x] 1.1.5 Add `S4-govulncheck-exec-binary` requiring a line-start-anchored logical line strictly between `for arch in amd64 arm64` and its matching `done` invoking a `govulncheck` binary (not `go`) with `GOOS=linux`, `GOARCH=`, `-scan symbol`, and `-format json`
- [x] 1.2 Harden `mutate_shape` and add static mutation rows (`M9`, `M9b`, `M10a`, `M10b`, `M10c`, `M11`, `M14`)
  - [x] 1.2.1 Clear `$TMP/mut.yml` before each mutation and fail loudly if the Python mutator exits non-zero
  - [x] 1.2.2 Add `M9` (revert to `go run`), `M9b` (second `go run` after compliant `go install`), `M10a` (reorder `go install` after loop), `M10b` (set `GOARCH="$arch"` on `go install`), `M10c` (second cross-arch `go install` inside loop), `M11` (comment out `go install`), and `M14` (PyYAML empty-`scan` own-dispatch)
- [x] 1.3 Update `$TMP/bin/go` stub, `run_scan`, and behavioural + mutation rows (`C1`, `C6`–`C8`, `C10`–`C12`, `M12`, `M13`)
  - [x] 1.3.1 Update stub `go` to log `go GOOS=... GOARCH=... GOBIN=... $*`, always record `$STUB_ERR` on `go run` (supporting `STUB_GO_RUN_EXEC_HOST=1` for `amd64` pass-through to hit `exec format error` on `arm64`), enforce exact `install golang.org/x/vuln/cmd/govulncheck@v1.10.0` with empty `GOOS`/`GOARCH` and non-empty `GOBIN`, support `FIX_INSTALL_RC`/`FIX_INSTALL_ERR` (`printf '%s\n'`) and `FIX_INSTALL_NO_BIN`, and `mkdir -p "$GOBIN"` before writing executable `"$GOBIN/govulncheck"` stub
  - [x] 1.3.2 Add `${SCAN_BODY:-$TMP/scan.sh}` override in `run_scan`
  - [x] 1.3.3 Tighten `C1` (anchored `^go GOOS= GOARCH= GOBIN=.* install ...$` count == 1 + exact `govulncheck` `amd64`/`arm64` lines) and `C6`/`C7`/`C8` (`clean` + expected `::error::` string)
  - [x] 1.3.4 Add `C10` (pre-created `$TMP/polluted-gobin` + ambient `GOOS=darwin GOARCH=arm64 GOBIN="$TMP/polluted-gobin"` must-PASS), `C11` (`FIX_INSTALL_RC=1` + ANSI-C `$'::error::injected\x01\n  ::warning::indented'` sanitization), and `C12` (`FIX_INSTALL_NO_BIN=1`)
  - [x] 1.3.5 Add `M12` (Python-mutated `scan-gorun.sh` with `STUB_GO_RUN_EXEC_HOST=1` asserting non-zero + `exec format error` + non-empty `$STUB_ERR`) and `M13` (Python-mutated `scan-nounset.sh` with ambient `GOOS=darwin GOARCH=arm64` asserting non-zero + `::error::go install govulncheck exited 64` + non-empty `$STUB_ERR`)
- [x] 1.4 Confirm RED phase: run `bash plugins/soleur/test/scheduled-keyward-host-watch.test.sh` before editing the workflow and verify the new guards fail against the unpatched `go run` workflow

## Phase 2: Core Workflow Fix (`.github/workflows/scheduled-keyward-host-watch.yml`)

- [x] 2.1 In `watch` job `scan` step, create `"$out/bin"` alongside `"$out/findings"` (`mkdir -p "$out/findings" "$out/bin"`)
- [x] 2.2 Install pinned `golang.org/x/vuln/cmd/govulncheck@v1.10.0` once before `for arch in amd64 arm64` using `env -u GOOS -u GOARCH GOENV=off GOFLAGS= GOBIN="$out/bin" go install golang.org/x/vuln/cmd/govulncheck@v1.10.0 > "$out/govulncheck-install.err" 2>&1`
- [x] 2.3 On non-zero `install_rc`, emit `::error::go install govulncheck exited $install_rc`, sanitize `$out/govulncheck-install.err` (`tail -c 2000 ... | LC_ALL=C tr -d '\000-\010\013-\037\177' | LC_ALL=C sed 's/^/  | /'`), and exit 1; assert `[[ -f "$out/bin/govulncheck" && -x "$out/bin/govulncheck" ]]` or emit `::error::go install govulncheck produced no executable at $out/bin/govulncheck` and exit 1
- [x] 2.4 Inside `for arch in amd64 arm64`, invoke `GOOS=linux GOARCH="$arch" "$out/bin/govulncheck" -scan symbol -format json ./...` and apply `LC_ALL=C sed 's/^/  | /'` to `vuln-$arch.err`

## Phase 3: Verification & Ratchets

- [x] 3.1 Run `bash plugins/soleur/test/scheduled-keyward-host-watch.test.sh` and verify exit 0 with 0 failures (expected ~2–3 s, `scripts/suite-durations.tsv` floor 1746 ms)
- [x] 3.2 Run `bash scripts/lint-workflows.sh .github/workflows/scheduled-keyward-host-watch.yml` and confirm stdout prints `lint-workflows: rc=0 (clean)`
- [x] 3.3 Run `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative plugins/soleur/test/scheduled-keyward-host-watch.test.sh` and verify `SITES=0`
- [x] 3.4 Verify zero `grep-q-pipe-guard` violations in the diff (`cmd | grep -q` / `cmd | grep -m`) and run the affected gate plus CI's required `test` check on the pushed head
