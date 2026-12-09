# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13769-web-platform-node-pqc/knowledge-base/project/plans/2026-12-09-feat-web-platform-node-pqc-telemetry-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13769-web-platform-node-pqc-20261209T154006Z

### Errors
None

### Decisions
- T1 (AMENDED, Ruled by CTO agent, 2026-12-09): Pin node:24-trixie-slim@sha256:83079001d4ca6bf276035aa1c7b819b9542fc87a858a4fdc52ccc014bbf92143 (Node 24.23.0, OpenSSL 3.5.9, Debian 13 Trixie OpenSSH_10.0p2 with mlkem768x25519-sha256, bwrap 0.12.0, PW_INSTALL_RC=0) across all 5 pinned base-image sites and align all apps/web-platform CI workflows; reject node:26-slim (Playwright Chromium yauzl extraction stall) and bare node:24-slim (Bookworm openssh-client 9.2p1).
- T2 (AMENDED, Ruled by CTO agent, 2026-12-09): Keep origin-tls.ts at minVersion TLSv1.2 with one-shot non-fatal loopback TLS 1.3 client self-probe (zero-dep origin-tls-kex-state.ts, bundled CF Origin CA roots, rejectUnauthorized true, fingerprint256 pin, probeCancelled lifecycle cancellation) + loopback /internal/metrics fields; enforce minVersion TLSv1.3 + shared createTlsKexReporter warn logs on :8443/:8445; keep ci-deploy.sh relay_peer_probe stdout byte-identical and emit separate bounded non-blocking ADR-323 pqc_peer_kex_probe and pqc_runtime_probe lines.
- T3 (Ruled by CTO agent, 2026-12-09): Roll out via existing canary-gated web-platform-release.yml pipeline with Node 22.23.4 image redeploy emergency rollback path.
- T4 (Ruled by CTO agent, 2026-12-09): Add :8443 and :8445 rows to scripts/encryption-posture-ledger.json at min_tls_version 1.3, pqc_kex classical-exception (ADR-343 C1), update test-affected-paths.sh, and enroll notify-only scripts/followthroughs/web-platform-node24-pqc-13769.sh on a dedicated open follow-through issue.
- CPO Sign-Off APPROVED (single-user incident); gdpr-gate passed (0 Critical/Important); 5-agent plan-review and 4-agent deepen-plan consolidated.

### Components Invoked
- soleur:plan, soleur:gdpr-gate, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto, soleur:product:cpo, soleur:product:spec-flow-analyzer

## Operator Constraints

- constraint: Run soleur:one-shot for #13769 as part of Epic #13780 Wave 1.

## Work Phase
- Status: complete
- Implementation commit: `1efdf3d394`
- Tracking issues: `#13840` (follow-through), `#13841` (deferred Node 26/28 upgrade pending Playwright yauzl fix)
- Verified gates: `tsc --noEmit` (0), Vitest suites (133 + 92 + 111 = 336/336), `ci-deploy.test.sh` (853/853), `ci-deploy-pqc-probes.test.sh` (9/9), `sandbox-masked-proc-docker.test.sh` (54/54 on `node:24-trixie-slim`, `bwrap 0.12.0`), `web-platform-node24-pqc-13769.test.sh` (10/10), `lint-encryption-posture.test.sh` (385/385), `community-argv.test.sh` (1596/1596), `web-hosts-generic.test.sh` (79/79), `pqc-provider-probe.test.sh` (46/46), `eslint` (0 errors, 0 warnings in changed files), `lint-ratchet.py ruff` (OK), `lint-infra-no-human-steps.py` (OK), `lint-orphan-test-suites.sh` (928 covered, 0 orphaned).

## Review Phase
- PANEL_SHA: `cf114133a80acdb99a0bb3caf880417938de6472`
- Class: `code` | Risk Tier: `single-user incident` (plan) | Design-risk: `no` | Coverage: `full 11/11` + Coverage Consult (`3 leads checked, 0 new findings`)
- Dedup summary: `dedup: 41 raw -> 12 unique` (3 P1 / 7 P2 / 2 P3; 12 fix-inline, 0 scope-out)

### Dedup-Before-Fixing Ledger

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| constraint-gates workflow & template stayed Node 22 (`parity.test.sh` 11/12) | `D1:ci-parity-constraint-gates-node24` (P1) | `git-history-analyzer`, `pattern-recognition-specialist` | Fix Commit 1 |
| `pqc_peer_kex_probe` pre-fanout order + follow-through `(host,peer,port)` keying / timestamp window / skew / rollback | `D2:rolling-deploy-peer-probe-order-and-correlation` (P1) | `architecture-strategist`, `data-integrity-guardian`, `code-simplicity-reviewer`, `security-sentinel`, `code-quality-analyst`, `pattern-recognition-specialist`, `agent-native-reviewer` | Fix Commit 2 |
| `web-platform-node24-pqc-13769.test.sh` Case 9 vacuous spoof + missing negative discrimination arms | `D3:followthrough-test-vacuous-spoof-and-missing-negatives` (P1) | `test-design-reviewer`, `code-simplicity-reviewer` | Fix Commit 2 |
| follow-through SQL pushdown (`position` + `SYSLOG_IDENTIFIER` + inner `LIMIT`), closed ASCII regex, fail-closed `parse_ts_us`/`GRADE_RC`, HCL comment-strip + balanced braces, evidence summary | `D4:followthrough-sql-pushdown-and-hardening` (P2) | `security-sentinel`, `performance-oracle`, `data-integrity-guardian`, `code-quality-analyst`, `code-simplicity-reviewer`, `agent-native-reviewer` | Fix Commit 2 |
| `#13840` `earliest=` excludes merge-day deploy & missing label removal; ledger `:8443`/`:8445` `tracking_issue` & `reevaluate_when` | `D5:followthrough-tracker-and-ledger-contract` (P2) | `agent-native-reviewer`, `data-integrity-guardian` | Fix Commit 3 |
| `origin-tls.ts` `"inactive"`->`"pending"` startup race, generation guard & close reset, redundant `closing`, `origin-tls.test.ts` pre-connect cancel timing | `D6:origin-tls-kex-state-startup-race-and-generation-lifecycle` (P2) | `architecture-strategist`, `pattern-recognition-specialist`, `code-quality-analyst`, `code-simplicity-reviewer`, `test-design-reviewer` | Fix Commit 4 |
| `exec-forward-client.ts` keep-alive pooled `TLSSocket` skips `kexReporter.report` & leaks `socket.on("timeout")` | `D7:exec-forward-client-keepalive-socket-reuse` (P2) | `code-quality-analyst` | Fix Commit 4 |
| `dockerfile-pqc-runtime-floor.test.ts` `runner` lineage & final-stage check + strict `node`/`ssh` shim argv | `D8:dockerfile-guard-stage-lineage-and-shim-argv` (P2) | `code-simplicity-reviewer`, `test-design-reviewer` | Fix Commit 5 |
| `ci-deploy.sh` `PQC_PEER_KEX_JS` `let t` / `try/catch` / OpenSSL `+suffix` + `ci-deploy-pqc-probes.test.sh` inner `sh -c` exec, TLS 1.2 & untrusted-CA negatives, strict stubs, server cleanup, `suite-durations.tsv` row | `D9:ci-deploy-pqc-probes-hardening-and-test-gaps` (P2) | `test-design-reviewer`, `code-simplicity-reviewer`, `code-quality-analyst`, `performance-oracle` | Fix Commit 5 |
| `scripts/lib/test-affected-paths.sh` follow-through list missing `ci-deploy.sh` & `betterstack-query.sh` | `D10:affected-paths-followthrough-completeness` (P2) | `architecture-strategist`, `pattern-recognition-specialist`, `data-integrity-guardian` | Fix Commit 2 |
| `proxy-tls.ts` early saturation return, direct `test/proxy-tls.test.ts` coverage, TLS alert assertions & `setTimeout(30)` removal | `D11:proxy-tls-reporter-fastpath-and-direct-tests` (P3) | `performance-oracle`, `pattern-recognition-specialist`, `test-design-reviewer` | Fix Commit 4 |
| Stale adjacent Node 22 comments in 4 files | `D12:stale-adjacent-node22-comments` (P3) | `git-history-analyzer`, `pattern-recognition-specialist`, `data-integrity-guardian`, `code-quality-analyst`, `architecture-strategist` | Fix Commit 1 |
