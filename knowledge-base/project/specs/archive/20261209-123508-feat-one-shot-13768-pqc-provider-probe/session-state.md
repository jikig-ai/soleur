# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13768-pqc-provider-probe/knowledge-base/project/plans/2026-12-09-feat-pqc-provider-probe-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13768-pqc-provider-probe-20261209T081017Z

### Errors
None

### Decisions
- Phase 1 Modularization (scripts/lib/encryption_posture/): Split 4,830-line scripts/lint-encryption-posture.py into 7 focused stdlib modules with thin CLI entrypoint, conditional sys.path bootstrap, 3 knowledge-base/ literals retained for 1-hop KB visibility, 29 re-exported symbols, and 0 MUTATION-TARGET blocks (Ruled by CTO agent, 2026-12-09).
- Dual-Backend TLS 1.3 + Pure Python SSH Probe: Capability-checked openssl s_client locally and zero-dep Go >= 1.25 stdlib tls_probe.go on CI, failing closed exit 2 if neither supports X25519MLKEM768, paired with pure Python stdlib SSH_MSG_KEXINIT parser (Ruled by CTO agent, 2026-12-09).
- Zero-Secret Weekly Workflow Job and Safe Slot: Ride .github/workflows/scheduled-terraform-drift.yml with optional force_pqc_probe + Monday UTC window, placed between deploy-channel-absent-check and rung2-rehearsal-orphan-sweep, zero secrets, zero environment, pqc_* step IDs (Ruled by CTO agent, 2026-12-09).
- Ledger Parity, Anti-Alert-Fatigue and Honesty Reconciliations: 13 Tier-1 + 11 Tier-2 providers with 13/13 Vendor DPA Status parity, keyward.soleur.ai as not-yet-deployed, OpenAI informational-only, separate verify_by and annual contract_renewal_date, parser-safe compliance-posture.md subsection.
- CPO Plan-Time Sign-Off and Legal Boundary: brand_survival_threshold single-user incident approved by CPO, gdpr-gate 0 Critical / 0 Important, zero edits to public legal surfaces or art30-reverification-triggers.yml.

### Components Invoked
- soleur:plan, soleur:deepen-plan, repo-research-analyst, learnings-researcher, soleur:engineering:cto, soleur:legal:clo, soleur:gdpr-gate, soleur:operations:coo, soleur:product:cpo, soleur:product:spec-flow-analyzer, soleur:plan-review, deepen-plan realism and security panel

## Operator Constraints

- constraint: Modularize scripts/lint-encryption-posture.py into scripts/lib/encryption_posture/ before or as the first step of 13768 per ADR-343 modularization trigger.
- constraint: Verify baseline commands lint-encryption-posture.test.sh, lint-encryption-posture.py --repo-sweep --report, and lint-ratchet.py ruff --check.

## Review Phase — Dedup Ledger (PANEL_SHA: 99e4a70c41)

- Classification: `code` | Risk tier: `single-user incident` (plan) | Design-risk: `no` | Seats run: `12` (+ Coverage Consult + CLO batched ruling)
- Dedup: `46 raw -> 16 unique` (`pr-introduced`: 15 fix-inline, `pre-existing`: 1 out-of-scope DPA table backfill per ADR-343 §5 & CLO Ruling 3a; `Filed as scope-out: 0`)

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| Missing unproxied customer auth/API edge `api.soleur.ai` in `soleur_endpoints[]` | `ledger-missing-api-soleur-ai` | `user-impact-reviewer` | Fix Commit 1 |
| CLO legal wording & ledger honesty (`compliance-posture.md:163-170`, `at_rest_pqc_status` unverified invariant, `Buttondown`/`Sentry` notes, `Anthropic`/`OpenAI` `roadmap_url`/`target_date`) | `legal-ledger-honesty-clo` | `legal-compliance-auditor`, `data-integrity-guardian`, `security-sentinel` | Fix Commit 1 |
| `MB-P8` `blocked` uncross-checked against expenses/DPA; provider endpoints not deduplicated; `verify_by` missing `<=180d` horizon ceiling; `target_date` missing calendar check; `schema.json` missing `host` FQDN pattern | `layer-a-mb-p8-p9-schema-gaps` | `structural-enumeration`, `data-integrity-guardian`, `pattern-recognition-specialist`, `architecture-strategist` | Fix Commit 1 |
| `lint-encryption-posture.test.sh`: `MB-P9` mutation swallows exit code (`\|\| true`), `PQC-PARITY` misses real Wave 1 provider keys & regex/KEX parity, `_OVERLAY_PROBE` skips `$SUT`, `H1_FILES` non-recursive, missing Wave 1 branch tests, `_make_mutated_overlay` marker-end check | `layer-a-test-rigor` | `test-design-reviewer`, `structural-enumeration`, `architecture-strategist`, `pattern-recognition-specialist` | Fix Commit 1 |
| `sweep.py:513` shadowed `EXPECTED_TEMPLATE_SECTIONS`; stale `lint-encryption-posture.py` docstring; uncached `_vendor_norm_variants` | `layer-a-cleanup-perf` | `pattern-recognition-specialist`, `architecture-strategist`, `git-history-analyzer`, `code-quality-analyst`, `performance-oracle` | Fix Commit 1 |
| `find_go_bin()` & `P23` accept `command -v go` without checking `>= 1.25`; missing `CGO_ENABLED=0`/`GOTOOLCHAIN=local`/`env -u GOROOT`/`sort -V`; `P23` vacuous local `PASS` | `go-125-discovery-and-p23` | `architecture-strategist`, `performance-oracle`, `code-quality-analyst`, `test-design-reviewer`, `structural-enumeration` | Fix Commit 2 & 3 |
| OpenSSL `s_client` parses unbounded post-handshake server app data after `Verify return code: 0 (ok)` (classical server spoofs `X25519MLKEM768` + memory DoS) | `openssl-post-handshake-spoof` | `security-sentinel`, `structural-enumeration` | Fix Commit 2 |
| `evaluate.py` & `probe-pqc-compliance.sh` CLI/JSON/date/encoding errors exit `1` instead of `2`; `--fixture-file` ignored on non-fixture backend; `:::` scrubbing & Go rune truncation + `*tls.CertificateVerificationError` + `--host` ad-hoc mode | `probe-cli-contract-and-scrub` | `data-integrity-guardian`, `agent-native-reviewer`, `code-quality-analyst`, `security-sentinel`, `pattern-recognition-specialist` | Fix Commit 2 |
| `probe_ssh_kex` per-IP `create_connection` timeout, missing standardized `sntrup761x25519-sha512`, `SSH_MSG_IGNORE`/`DEBUG` handling, `not-yet-deployed` 0 retries + non-global IP sinkhole, confirmation retry masking split-origin downgrade, deterministic error retries | `probe-network-protocol-perf` | `performance-oracle`, `code-quality-analyst`, `architecture-strategist`, `structural-enumeration` | Fix Commit 2 |
| `tls_probe_test.go` unsynchronized `time.Sleep(3s)`, missing `tls_version_downgrade` cause check, untested `scrubText`/`safeHostRe` | `go-test-determinism` | `test-design-reviewer` | Fix Commit 2 |
| `scheduled-terraform-drift.yml`: `pqc_file_upgrade` `type/chore --limit 100` truncates across 500+ chores; `pqc_file_regression`/`pqc_gate` missing `outcome == 'success'` & `cancelled`; `pqc_probe` missing `targets_probed > 0` / `has_upgrade` reset / `timeout -k 10`; unguarded `json.loads`; missing `reason`/`error` in issue body; missing `gh label create`; dead `skipped-window` output | `workflow-fail-closed-and-dedupe` | `user-impact-reviewer`, `agent-native-reviewer`, `architecture-strategist`, `pattern-recognition-specialist`, `data-integrity-guardian`, `code-quality-analyst`, `structural-enumeration`, `performance-oracle` | Fix Commit 3 |
| `pqc-provider-probe.test.sh`: `extract_job_block` truncates at `^  # `; `pqc_gate`/`permissions`/step-timeouts/`TITLE` unchecked; vacuous `P14..P17` SSH tests; uncovered `evaluate.py`/`probe-pqc-compliance.sh` branches; `eval()` in `run_fix_case`; default `suite-durations.tsv` floor | `probe-suite-vacuity-and-guards` | `test-design-reviewer`, `structural-enumeration`, `architecture-strategist`, `pattern-recognition-specialist` | Fix Commit 3 |
| `operator-digest/SKILL.md` + `operator-digest.workflow.yml`: 142 KB ledger single-Read limit, `../../../../` link portability, `"six sources"` drift, `MD032` blank line | `operator-digest-ergonomics-md032` | `agent-native-reviewer`, `user-impact-reviewer`, `pattern-recognition-specialist` | Fix Commit 3 |
| `ops-{research,provisioner}.md`: missing repo-presence guard, missing `--host` invocation, incomplete `providers[]` field list, `MD032` blank line | `ops-agents-portability-md032` | `git-history-analyzer`, `agent-native-reviewer`, `data-integrity-guardian`, `pattern-recognition-specialist` | Fix Commit 3 |
| Pre-existing `Sentry` & `Buttondown` omission from `compliance-posture.md` `## Vendor DPA Status` | `preexisting-dpa-table-backfill` | `legal-compliance-auditor`, `security-sentinel` | Out of scope (ADR-343 §5 & CLO Ruling 3a; Buttondown tracked in `2026-10-counsel-review-9579.md` C5) |
