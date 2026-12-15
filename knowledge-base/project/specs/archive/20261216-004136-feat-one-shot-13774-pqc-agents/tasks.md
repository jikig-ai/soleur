# Tasks — feat(pqc): Embed Hybrid PQC Defaults Across Engineering & Infra Agents (`#13774`)

Plan: `knowledge-base/project/plans/2026-12-15-feat-pqc-engineering-infra-agents-plan.md`
Branch: `feat-one-shot-13774-pqc-agents`
Issue: `#13774` (Epic `#13780`, Wave 2 item W2.2)

## Phase 1: Write Failing Regression Suite (RED)

- [x] 1.1 Create `plugins/soleur/test/pqc-agents.test.ts` (auto-discovered by `bun test plugins/soleur/test/`, zero `.github/workflows/` literals) asserting all 5 target agent PQC contracts (HTML-comment-stripped), anti-churn & classical-fallback preservation, compatibility caveats (Node 20/22 `ecdhCurve`, OpenSSL < 3.5 fallback, pre-`Verify return code: 0 (ok)` parse boundary, Cloudflare v4/v5 syntax, FIPS 140-3 & ClientHello middlebox checks), `infra-security.md` zero-argv-bearer discipline, and 4 positive/negative mutation self-tests. Run `bun test plugins/soleur/test/pqc-agents.test.ts` and confirm RED before editing agent files.

## Phase 2: Update the 5 Engineering & Infra Agent Definitions (GREEN)

- [x] 2.1 Edit `plugins/soleur/agents/engineering/infra/platform-strategist.md` (§2 `Encryption Posture — Declared Before HCL Exists`): add HNDL horizon (Mosca's inequality), ADR-343 3-class triage + Class A anti-churn, Class B hybrid PQC KEX defaults preserving classical fallback, Class C crypto-agility, owned vs. `vendor-blocked` exception polarity, `disclosed_as: "not-publicly-claimed"`, external user-repo boundary, and ADR-343 link. Keep YAML frontmatter byte-identical and use canonical `soleur:*` IDs.
- [x] 2.2 Edit `plugins/soleur/agents/engineering/infra/terraform-architect.md`: pin `cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file - "$DEV"` (preserving the `blkid` guard), require Cloudflare/LB `min_tls_version = "1.2"` + `tls_1_3 = "on"` (with `zero_rtt = "off"` note, v4 `cloudflare_zone_settings_override` + v5 `cloudflare_zone_setting` note, and AWS TLS 1.3-capable listener policy), flag long-lived (10–15yr) classical certs lacking automated rotation in `## Review Protocol`, and link ADR-343. Keep YAML frontmatter and `## Scope` byte-identical.
- [x] 2.3 Edit `plugins/soleur/agents/engineering/infra/infra-security.md`: extend `## Audit Protocol` (severity rubric, MCP checks, `CF_API_TOKEN_AUDIT` `cf()` stdin-config query, and CLI checks) to inspect negotiated TLS 1.3 hybrid PQ KEX via `openssl s_client -connect <domain>:443 -servername <domain> -tls1_3 -groups X25519MLKEM768:X25519 </dev/null` (with OpenSSL < 3.5 graceful fallback + pre-`Verify return code: 0 (ok)` parse boundary) and Cloudflare zone `min_tls_version` / `tls_1_3` / `0rtt` settings. Keep YAML frontmatter byte-identical and zero argv bearer tokens.
- [x] 2.4 Edit `plugins/soleur/agents/engineering/review/security-sentinel.md`: add `## Post-Quantum Cryptography & Crypto-Agility Checklist` flagging classical-only long-lived asymmetric wrapping (`RSA-OAEP`, raw `X25519`, classical `age`), 128-bit symmetric keys on new stores, classical-only KEX pins (with Node 20/22 LTS `ecdhCurve` omission/`"auto"` caveat), unversioned custom crypto envelopes, dropped classical fallback, and premature public PQC claims, while explicitly forbidding churn on already-safe `AES-256-GCM` / LUKS2 `aes-xts-plain64 --key-size 512` / `SHA-256`. Keep YAML frontmatter byte-identical.
- [x] 2.5 Edit `plugins/soleur/agents/engineering/cto.md` (**strictly additive only** — byte-identical frontmatter, every existing non-blank body line preserved verbatim, zero `plugins/soleur/` strings in selector/Rule/Own-the-epic sections): append hybrid-first PQC mandate + FIPS 140-3 / ClientHello middlebox interoperability bullets under `### 1. Assess`, anti-overclaim bullet under `### 3. Sharp Edges`, and PQC compatibility ruling bullet at the end of `## Rule interface`.

## Phase 3: Verification, Parity & Budgets

- [x] 3.1 Run the full affected verification suite:
  - `bun test plugins/soleur/test/pqc-agents.test.ts plugins/soleur/test/components.test.ts plugins/soleur/test/harness-parity-tree.test.ts plugins/soleur/test/agent-originality.test.ts plugins/soleur/test/agent-registry.test.ts plugins/soleur/test/docs-agents-data.test.ts plugins/soleur/test/provider-skills.test.ts`
  - `bash plugins/soleur/test/cto-interface-selector.test.sh`
  - `bun plugins/soleur/scripts/sync-opencode-adapter.ts --check && bun plugins/soleur/scripts/sync-cursor-name-map.ts --check && bun plugins/soleur/scripts/sync-grok-agent-compat.ts --check`
  - `cd apps/web-platform && npx vitest run test/plugin-root-anchoring.test.ts`
  - `bash scripts/markdown-lint.sh --repo-sweep`
  - `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch`
- [x] 3.2 Run `argv-bearer-sweep` against `infra-security.md` and confirm `git diff --name-only origin/main` touches zero forbidden files (`AGENTS.md`, `AGENTS.rules.md`, `SKILL.md` files, `knowledge-base/legal/art30-reverification-triggers.yml`, `plugins/soleur/skills/gdpr-gate/` vendored files, or adapter stubs) and `SKILL_DESCRIPTION_WORD_BUDGET` remains unchanged at 2584/2605.
