---
title: "Node 24 Trixie Upgrade & PQC Telemetry: bwrap 0.12 Stderr Drift, Better Stack Mode 1 Stub Blindspot, and Rolling-Deploy Peer Skew"
date: 2026-12-09
category: security-issues
tags:
  - pqc
  - node-24
  - trixie
  - bubblewrap
  - betterstack
  - tls
  - ci-deploy
  - testing
issue: "#13769"
pr: "#13836"
---

# Node 24 Trixie Upgrade & PQC Telemetry: bwrap 0.12 Stderr Drift, Better Stack Mode 1 Stub Blindspot, and Rolling-Deploy Peer Skew

## Problem & Context

During Wave 1 of Epic `#13780` (PR `#13836`, Issue `#13769`), we upgraded the `web-platform` container base image to pinned `node:24-trixie-slim` (Node 24.23.0, OpenSSL 3.5.9, Debian 13 Trixie OpenSSH 10.0p2 with `mlkem768x25519-sha256`, `bubblewrap 0.12.0`), enforced TLS 1.3 + hybrid ML-KEM telemetry across origin TLS (`:8443`), session-proxy, and Inngest exec-forward (`:8445`), added non-blocking `ci-deploy.sh` PQC probes, and enrolled the notify-only post-deploy verifier `scripts/followthroughs/web-platform-node24-pqc-13769.sh` (`#13840`).

Live Docker probes, the 11-seat review panel, two targeted fix rounds, and CI surfaced four high-yield failure classes that passed initial local checks.

## Root Causes & Solutions

### 1. Debian 13 Trixie `bubblewrap 0.12.0` Stderr Wording Broke `sandbox-canary.mjs`

- **Root cause:** Upgrading the runtime base image from Bookworm (`bwrap 0.8`) to Trixie (`bwrap 0.12.0`) changed `bwrap`'s unprivileged user-namespace denial message by a single indefinite article:
  - Bookworm (`bwrap 0.8`): `bwrap: No permissions to create new namespace`
  - Trixie (`bwrap 0.12.0`): `bwrap: No permissions to create a new namespace`
  `apps/web-platform/scripts/sandbox-canary.mjs` matched `/operation not permitted|no permissions to create new namespace/i`, causing CI's `sandbox-canary-capture-gate` (`outer-wrap CLI smoke`) to misclassify the unprivileged container denial as `cli_exit_1` instead of `outer_wrap_userns_denied`.
- **Also discovered during base-image evaluation:** `node:26-slim` stalls during Playwright Chromium extraction (`yauzl` zip stream hang), and bare `node:24-slim` still defaults to Debian 12 Bookworm (`openssh-client 9.2p1`, lacking `mlkem768x25519-sha256`).
- **Fix:** Pinned `node:24-trixie-slim@sha256:83079001...` (tracked future Node 26/28 LTS upgrade in `#13841`) and widened `sandbox-canary.mjs` to `/operation not permitted|no permissions to create (?:a )?new namespace/i` (confirmed the sole matcher repo-wide).
- **Prevention:** Whenever bumping a container OS release (Bookworm → Trixie), execute the in-image `sandbox-canary-capture-gate` / `bwrap` smoke path locally against the pinned digest before pushing, not just `sandbox-masked-proc-docker.test.sh`.

### 2. Loose Follow-Through Query Stub Masked `scripts/betterstack-query.sh` Mode 1 Contract

- **Root cause:** In Fix Round 1, `scripts/followthroughs/web-platform-node24-pqc-13769.sh` was updated to call `betterstack-query.sh --limit "$LIMIT" --sql "$SQL"` without `FORMAT JSONEachRow`. Its unit test stayed green because the test stub only echoed a canned JSONL fixture without validating argv against the real `scripts/betterstack-query.sh` parser. In reality, `betterstack-query.sh` Mode 1 triggers ONLY when `$1` is a single positional SQL string starting with `SELECT|WITH|SHOW` (no `--sql` flag) and forwards SQL verbatim, requiring trailing `FORMAT JSONEachRow`.
- **Fix:** Switched the probe to single-positional Mode 1 (`bash "$QUERY" "$SQL"`) with parenthesized `UNION ALL`, substring-first `position(raw, ...)` pushdown before `JSONExtractString`, and trailing `FORMAT JSONEachRow`. Added Case 16 in `scripts/followthroughs/web-platform-node24-pqc-13769.test.sh` executing the **real** `scripts/betterstack-query.sh` with a shimmed `curl` asserting `$BS_CONTROL_TABLE`, `$BS_CONTROL_TABLE_S3`, and `FORMAT JSONEachRow` in the posted body.
- **Prevention:** Every follow-through probe test that invokes `scripts/betterstack-query.sh` should include at least one round-trip case against the real `scripts/betterstack-query.sh` (with shimmed `curl`), never relying exclusively on a mocked query wrapper.

### 3. Rolling-Deploy Peer Probe Timing & Keep-Alive Socket Reuse

- **Root cause:** (a) Running `pqc_peer_kex_probe` on the primary host *before* `fan_out_to_peers` probed a still-Node-22 secondary, producing false classical/mismatch regressions during every rolling deploy; (b) `apps/web-platform/server/inngest/exec-forward-client.ts` only called `kexReporter.report` inside `secureConnect`, skipping cached `TLSSocket` instances on keep-alive pooled sockets and stacking `socket.on("timeout")` listeners; (c) `origin-tls.ts` initialized KEX capability as `"inactive"` until async loopback self-probe settled, racing early `/internal/metrics` reads.
- **Fix:** Moved `pqc_peer_kex_probe || true` post-`fan_out_to_peers` on both primary and secondary paths, keyed follow-through correlation by `(host, peer_ip, port)` with a directional deploy window (`-5s..+300s`) and explicit `rolling_upgrade_skew` / `v24->v22` rollback handling, checked `socket.authorized` on pooled sockets + moved timeout handling to `upstream.on("timeout")`, and introduced monotonic probe generation + `"pending"` initial state in `origin-tls-kex-state.ts`.
- **Prevention:** Any cross-host deploy probe must account for asynchronous HTTP 202 `fan_out_to_peers` convergence windows and test keep-alive socket reuse explicitly.

### 4. Repo-Wide Guard & Template Parity Traps

- **Root cause:** Updating `.github/workflows/*.yml` to Node 24 without updating `apps/web-platform/.github/workflows/constraint-gates.yml` and `plugins/soleur/skills/constraint-scaffold/references/constraint-gates-workflow.template` broke `parity.test.sh` (11/12). Separately, adding a new floor-bearing suite (`ci-deploy-pqc-probes.test.sh`) required both committing before `lint-orphan-test-suites.sh` (`git ls-tree HEAD`) and promoting it into `PROMOTED_FILES` in `scripts/guard-vacuity-floor.test.sh`, while `apps/web-platform/scripts/rename-guard.sh` (`--find-copies=5%`) flagged boilerplate overlap with `in-image-copy-src.test.sh`.
- **Fix:** Bumped both `constraint-gates.yml` and its scaffold template (`parity.test.sh` 12/12), promoted `ci-deploy-pqc-probes.test.sh` into `PROMOTED_FILES` (`guard-vacuity-floor.test.sh` 32/32), kept `"web-1"` literal count within `web-hosts-generic.test.sh` ratchet (`419 <= 419`), and added a `Rename-Allowed-By:` commit trailer for the 5% boilerplate false positive.

## Session Errors

1. **`lint-orphan-test-suites.sh` flagged untracked `ci-deploy-pqc-probes.test.sh` before commit** — Recovery: Committed the suite before running `lint-orphan-test-suites.sh` (`929 covered, 0 orphaned`) — **Prevention:** Remember `run-registered-suites.sh --enumerate` reads `git ls-tree HEAD`; always stage and commit new `*.test.sh` files before verifying orphan registration.
2. **`completion-floor.sh --phase work` failed on unrecognized flags (`--tasks`/`--plan`) and dirty tree** — Recovery: Ran with `--phase work` only after committing `session-state.md` (`status=pass`) — **Prevention:** Check script `--help` or usage before passing guessed CLI flags to plugin scripts.
3. **`semgrep-core` SIGSEGV (`-11`) under host 16 MB stack limit + pre-existing `#13241` custom-rule parse error** — Recovery: Ran `ulimit -s unlimited` so `semgrep` scanned 209+ rules cleanly (0 findings) — **Prevention:** Prefix local `semgrep` runs with `ulimit -s unlimited` on Linux hosts with tight default stack limits.
4. **Missed `constraint-gates.yml` and `constraint-gates-workflow.template` Node 22 parity (`parity.test.sh` 11/12)** — Recovery: Caught by `git-history-analyzer` and fixed in `1b76e05f13` (`12/12`) — **Prevention:** Grep `node-version` across both `.github/workflows/` AND `plugins/soleur/skills/*/references/*.template` whenever bumping the Node version.
5. **Shell/Python parameter expansion and f-string quote bugs during Fix Round 1 (`${3:-default}` swallowing empty string)** — Recovery: Fixed with `${3-default}` and string concatenation; `web-platform-node24-pqc-13769.test.sh` passed 28/28 — **Prevention:** Use `${N-default}` (without colon) whenever an empty-string fixture argument is intentional.
6. **`guard-vacuity-floor.test.sh` failed (31/32) on newly added floor-bearing test suite** — Recovery: Promoted `ci-deploy-pqc-probes.test.sh` into `PROMOTED_FILES` with a direct `PASS + FAIL == CASES` conservation check (`32/32`) — **Prevention:** Whenever adding a new `MIN_CASES`-bearing `*.test.sh` under `apps/web-platform/infra/`, add it to `PROMOTED_FILES` and run `scripts/guard-vacuity-floor.test.sh` before pushing.
7. **`web-hosts-generic.test.sh` ratchet exceeded (`"web-1"` count 424 > 419)** — Recovery: Avoided literal `"web-1"` repetitions in synthetic follow-through test fixtures (`419 <= 419`, 79/79) — **Prevention:** Run `apps/web-platform/infra/web-hosts-generic.test.sh` whenever adding new host-key test fixtures.
8. **Fix Round 1 introduced `--limit --sql` and omitted `FORMAT JSONEachRow` in `web-platform-node24-pqc-13769.sh`** — Recovery: Caught by 3 Fix Round 1 reviewers; switched to Mode 1 positional SQL + Case 16 against real `scripts/betterstack-query.sh` — **Prevention:** Always test `betterstack-query.sh` callers against the real script with a shimmed `curl` rather than a mocked wrapper.
9. **CI `secret-guards` (`rename-guard` 5% copy false positive) and `guards-advisory` (`bwrap 0.12.0` `"a new namespace"`) failed on `462ce6c518`** — Recovery: Added `Rename-Allowed-By:` trailer and updated `sandbox-canary.mjs:1525` regex to `(?:a )?new namespace` in `f1c296b81b` — **Prevention:** Run `rename-guard.sh` locally when adding new test suites under `apps/web-platform/infra/`, and test `sandbox-canary.mjs` stderr regexes against the upgraded Debian base image's `bwrap` output.
10. **PR `#13836` went `DIRTY` on `scripts/test-all.sh` after `#13821` merged to `main`, preventing `pull_request` CI runs on `f1c296b81b`** — Recovery: Merged `origin/main`, resolved `scripts/test-all.sh`, verified guards, and pushed `41bcd4d2d1` — **Prevention:** Check `gh pr view --json mergeable,mergeStateStatus` whenever `gh pr checks` shows only `pull_request_target` jobs (`#6536`).
11. **`pipeline-tally.sh inc` rejected (`bad-flag`; subcommand is `incr`) and `completion-floor.sh --phase review` checked only `git log -1` after `--fix-round` trailer** — Recovery: Re-ran with `incr`; verified branch carries `Reviewed-Coverage: full 11/11 agents` on `43678601d3` plus `Reviewed-Fix-Round` on `41bcd4d2d1` — **Prevention:** Use `pipeline-tally.sh incr`; note `completion-floor.sh --phase review` expects `Reviewed-Coverage:` on HEAD rather than across `origin/main..HEAD` when `--fix-round` is appended last (null-guardrail / script quirk in `plugins/soleur/scripts/completion-floor.sh`, tracked as out-of-scope for this app PR).
