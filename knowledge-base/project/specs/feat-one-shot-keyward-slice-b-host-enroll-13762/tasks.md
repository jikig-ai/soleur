---
title: "Tasks: keyward slice B-1a, git-data host client built dark (#13762)"
plan: knowledge-base/project/plans/2026-12-10-feat-keyward-slice-b-host-enroll-release-plan.md
branch: feat-one-shot-keyward-slice-b-host-enroll-13762
issue: 13762
pr: 13884
lane: cross-domain
---

# Tasks: keyward slice B-1a, git-data host client built dark (#13762)

Derived from the plan after review and deepening. Rulings are in `decision-challenges.md` (B1-B11, R1-R5, CPO-C3, CPO-C4, O1-O5, and the mechanical plan-review row). Never read `admin-full.key`, `admin-lock.key` or `age-identity.txt`. The operator types every `deploy`, `window`, `arm` and `ack-recovery`; no agent runs them. B-1a needs no operator act and changes no Worker file. Remaining increments: B-1b #13889, B-2 #13890, B-3 #13891.

## Phase 0 - Measurements (agent, read-only)

- [ ] 0.1 Go toolchain for `go-version-file` (does `setup-go` read the `go` or the `toolchain` line); the latest `filippo.io/age` tag at or above v1.3.0 and its hybrid recipient API; `go mod verify`; whether repository Dependabot already covers `gomod`.
- [ ] 0.2 cryptsetup 2.7 rc values and `luksAddKey` forms, written as comments beside the stub constants in `internal/luks`.

## Phase 1 - RED (failing tests first)

- [ ] 1.1 Guard 1: the client's offered curves recorded by the test server; the `curves` seam for M2/M3 (exit 10, zero bytes); `GODEBUG`, proxy and CA env refusals (exit 2).
- [ ] 1.2 Guard 2: canonical parity over the `canonical` array plus the new enroll case (added to `apps/keyward/worker/test/fixtures/canonical.json`, values from `sha256sum`/`printf`); `ORIGIN` parity; Bun cross-check that fails closed under `CI`.
- [ ] 1.3 Guard 3: crash points (fault hook asserted to fire), lost response resends the same bytes, flock race, fsync count, sticky terminal refusal.
- [ ] 1.4 Guard 4: stub call order (enroll answered before the R add), presence rc classification, add-only (no removal verb), post-add verification.
- [ ] 1.5 Census (`census_test.go`): one `tls.Dial`, no `http.Client`/`http.Transport`, exec only in `internal/luks`, no secrets in argv/env/paths.
- [ ] 1.6 The classification table (every row), exit codes 2 and 10-19, enroll phases and resume, idempotent re-run, `unlock` prechecks (Test Scenarios 3-13).

## Phase 2 - Go module `apps/keyward/host/`

- [ ] 2.1 `go.mod`/`go.sum` (full `go 1.25.N`, `filippo.io/age` pinned).
- [ ] 2.2 `internal/wire` (`canonical.go`, `transport.go`), `internal/state` (`state.json`, `enrolled.json`), `internal/enroll`, `internal/unlock`, `internal/luks`.
- [ ] 2.3 `main.go` (`info`, `enroll`, `unlock`; `//go:debug tlsmlkem=1`; exit-code map), `recipient.go`, an empty `recipient.txt`, `testdata/recipient-test.txt`.

## Phase 3 - Build, verify workflow, CI registration

- [ ] 3.1 `build.sh` (reproducible flags, output to a temp dir; refuses an empty, malformed or test slot outside `--check`).
- [ ] 3.2 `test.sh` (`GOTOOLCHAIN=local`, `go vet`, `go test ./...`; fails closed under `CI` without `go`).
- [ ] 3.3 `.github/workflows/keyward-host.yml`: `vuln` (pinned govulncheck), `repro` (ubuntu-24.04 with empty GOCACHE vs ubuntu-22.04, both arches), `luks` (real cryptsetup on a loop file, build tag `luks_integration`); `contents: read`; no publish.
- [ ] 3.4 `scripts/test-all.sh`: `run_suite "apps/keyward/host"` next to `apps/keyward/worker`; `actions/setup-go@924ae3a1…` (cache keyed on `go.sum`, timeout) in `ci.yml` `test-bun` and in `main-health-monitor.yml`'s bun leg.

## Phase 4 - Records

- [ ] 4.1 ADR-341 `## Amendment 2026-12-10: slice B host client (#13762)` and its `amended_by` entry (R1-R5, B1-B11, residuals, emission fields).
- [ ] 4.2 `apps/keyward/README.md` "Host client (slice B)": class table, replay page after a crashed boot, replace-equals-window (R2), break-glass split (R3, #13895), add-only bind (R1), relocation line (every IPv4 change pairs with a window re-pin before the reboot), Go convention pointer to `scripts/lib/pqc_probe/tls_probe.go`.

## Phase 5 - Verification

- [ ] 5.1 Run every Acceptance Criterion command (AC1-AC16).
- [ ] 5.2 `bash scripts/test-all.sh` for the touched shards; `python3 scripts/lint-guard-contract.py <plan>`; `python3 scripts/lint-infra-no-human-steps.py <plan>`; `bash plugins/soleur/test/c4-count-parity.test.sh`.
- [ ] 5.3 The PR body's first line says merging changes no production system; it says `Ref #13762` and `Ref #13620` and names #13889, #13890, #13891 and #13895.
