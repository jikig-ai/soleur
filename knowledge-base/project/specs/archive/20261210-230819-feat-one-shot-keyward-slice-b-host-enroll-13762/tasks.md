---
title: "Tasks: keyward slice B-1a, git-data host client built dark (#13762)"
plan: knowledge-base/project/plans/2026-12-10-feat-keyward-slice-b-host-enroll-release-plan.md
branch: feat-one-shot-keyward-slice-b-host-enroll-13762
issue: 13762
pr: 13884
lane: cross-domain
---

# Tasks: keyward slice B-1a, git-data host client built dark (#13762)

Derived from the plan after review and deepening. Rulings are in `decision-challenges.md` (B1-B11, R1-R5, D1-D5, CPO-C3, CPO-C4, O1-O5, and the mechanical plan-review and deepen rows). Never read `admin-full.key`, `admin-lock.key` or `age-identity.txt`. The operator types every `deploy`, `window`, `arm` and `ack-recovery`; no agent runs them. B-1a needs no operator act and changes no Worker file. Remaining increments: B-1b #13889, B-2 #13890, B-3 #13891.

## Phase 0 - Measurements (agent, read-only)

- [x] 0.1 Go toolchain for `go-version-file` (does `setup-go` read the `go` or the `toolchain` line); the latest `filippo.io/age` tag at or above v1.3.0 and its hybrid recipient API; `go mod verify`; whether repository Dependabot already covers `gomod`.
- [x] 0.2 cryptsetup 2.7 rc values and the options-first `luksAddKey` form, written as comments beside the stub constants in `internal/luks`.
- [x] 0.3 Pin `filippo.io/age` v1.4.0 after reading its release notes; confirm the `armor` package and the `age1pq1` prefix; `GOTOOLCHAIN=go1.25.N` puts GOROOT under `golang.org/toolchain@` on a runner.
- [x] 0.4 Measure the root set Cloudflare issues `workers.dev` certificates from (ISRG seen live; GTS and SSL.com to confirm) and record each root's source in `roots.pem`; save the live chain as `internal/wire/testdata/chain-2026-12-10.pem`.

## Phase 1 - RED (failing tests first)

- [x] 1.1 Guard 1: the client's offered curves recorded by the test server; the `curves` seam for M2/M3 (exit 10, zero bytes); `GODEBUG`, `GOTRACEBACK`, proxy and CA env refusals (exit 2), run against the built binary with an explicit `cmd.Env`; embedded roots verify the recorded chain, an empty pool rejects it; `go version -m` shows no `tlsmlkem=0`.
- [x] 1.2 Guard 2: canonical parity over the `canonical` array plus the new enroll case (added to `apps/keyward/worker/test/fixtures/canonical.json`, values from `sha256sum`/`printf`); `ORIGIN` parity; Bun cross-check that fails closed under `CI`.
- [x] 1.3 Guard 3: SIGKILL of a re-executed child when the request arrives, resume with a different injected `boot_id`; one `Sign()` per counter; write/fsync/rename/fsync-dir order; deterministic flock pause (`/proc/locks`); sticky terminal refusal; `policy.js` under Bun as the oracle; every state root in `t.TempDir()`.
- [x] 1.4 Guard 4: shared sequence log (enroll 200 before the R add); stub exits 64 on unmodeled argv; injected cryptsetup path; presence rc classification; existing-key presence check before the POST; the four literal argv forms; post-add verification.
- [x] 1.5 Census (`census_test.go`, `go/types`): symbol allowlist for `net`, `net/http`, `crypto/tls`, `os/exec`; exactly one `tls.Dial`; seams never assigned by non-test code; a bypass-shapes control fixture that must be RED; exact P/R/existing-key bytes absent from argv, env, state root, stdout and stderr.
- [x] 1.6 The classification table (every row, `age_r_too_large` 413, `enroll_write`/`audit_write` upstream), exit codes 2 and 10-19, injected clock for deadlines and backoff, accept-and-hang listener, allowlisted stderr reasons, enroll phases and resume, re-run reading `enrolled.json` only, `unlock` prechecks, `mlockall`/`PR_SET_DUMPABLE` before stdin, swap warning (Test Scenarios 3-13).

## Phase 2 - Go module `apps/keyward/host/`

- [x] 2.1 `go.mod`/`go.sum` (full `go 1.25.N`, `filippo.io/age` pinned).
- [x] 2.2 `internal/wire` (`canonical.go`, `transport.go`, `roots.go`, `roots.pem`), `internal/state` (`state.json` via the `writePin` pattern, `enrolled.json`), `internal/enroll`, `internal/unlock`, `internal/luks`; `export_test.go`.
- [x] 2.3 `main.go` (`info`, `enroll`, `unlock`; `//go:debug tlsmlkem=1`; exit-code map), `recipient.go`, an empty `recipient.txt`, `testdata/recipient-test.txt`.

## Phase 3 - Build, verify workflow, CI registration

- [x] 3.1 `build.sh` (reproducible flags incl. `GOAMD64=v1`/`GOARM64=v8.0`, output to a temp dir; refuses an empty, malformed or test slot outside `--check`; asserts GOROOT under `golang.org/toolchain@`, runs `go mod verify`, refuses sumdb-weakening env) and `build.test.sh`.
- [x] 3.2 `test.sh` (`GOTOOLCHAIN=local`, `go vet`, `go mod verify`, `go test ./...`, `build.test.sh`; fails closed under `CI` without `go` or `bun`).
- [x] 3.3 `.github/workflows/keyward-host.yml`: `vuln` (govulncheck v1.10.0), `repro` (ubuntu-24.04 with empty GOCACHE vs ubuntu-22.04, both arches, `cache: false`, verified `GOTOOLCHAIN`, artifacts > 1 MiB then byte-equal), `luks` (real cryptsetup 2.7.x on a loop file, sudo only for losetup/cryptsetup, luksDump on failure, build tag `luks_integration`); `pull_request` + `push`, hosted runners, `contents: read`, SHA-pinned actions, measured `timeout-minutes`; no publish.
- [x] 3.4 `scripts/test-all.sh`: `run_suite "apps/keyward/host"` next to `apps/keyward/worker`; `actions/setup-go@924ae3a1cded613372ab5595356fb5720e22ba16` (cache keyed on `go.sum`, `go mod verify`, measured timeout) in `ci.yml` `test-bun` and in `main-health-monitor.yml`'s bun leg (verdict lines unchanged); a floor row in `scripts/suite-durations.tsv`.

## Phase 4 - Records

- [x] 4.1 ADR-341 `## Amendment 2026-12-10: slice B host client (#13762)` and its `amended_by` entry (R1-R5, D1-D5, B1-B11, residuals, emission fields, phase-1 note that an injected TLS alert falls back to Doppler over classical TLS until slice C).
- [x] 4.2 `apps/keyward/README.md` "Host client (slice B)": class table, replay page after a crashed boot, replace-equals-window (R2), break-glass split (R3, #13895), add-only bind (R1), relocation line (every IPv4 change pairs with a window re-pin before the reboot), Go convention pointer to `scripts/lib/pqc_probe/tls_probe.go`.

## Phase 5 - Verification

- [x] 5.1 Run every Acceptance Criterion command (AC1-AC16, AC11b, AC11c). The Go-test ACs ran locally per package (`go test -p 1`) and in CI's keyward-host workflow (vuln, repro, repro-compare, luks); the operator's ci-is-the-gate waiver covers only the local test-all battery. Evidence for the head that merges: ship's ready run of the required `test` check.
- [x] 5.2 `bash scripts/test-all.sh` for the touched shards; `python3 scripts/lint-guard-contract.py <plan>`; `python3 scripts/lint-infra-no-human-steps.py <plan>`; `bash plugins/soleur/test/c4-count-parity.test.sh`. The local `test-all.sh` run was killed for low memory and the operator declared CI the gate (session-state.md `ci-is-the-gate`). Evidence for the head that merges: ship's ready run of the required `test` check.
- [x] 5.3 The PR body's first line says merging changes no production system; it says `Ref #13762` and `Ref #13620` and names #13889, #13890, #13891 and #13895.
