# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13772-pqc-keyward-luks-byok/knowledge-base/project/plans/2026-12-11-feat-pqc-keyward-luks-byok-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13772-pqc-keyward-luks-byok-20261211T200858Z

### Errors
None

### Decisions
- Keyward scope (#13760 / #13884 already merged): zero redundant Keyward code churn in #13772; verify apps/keyward/worker tests green and remove stale #13772 citations from keyward.age_recovery_escrow in scripts/encryption-posture-ledger.json while keeping slice B boundaries (#13762, #13889, #13890) intact.
- BYOK envelope versioning (CTO T1 + T1-r, CPO Condition 1): fixed 8-byte SBYK AAD-authenticated binary header (cipher.setAAD(header) + decipher.setAAD(header)) inside encrypted Buffer with immutable BYOK_ENVELOPE_MAGIC = "SBYK" as const, unconditional SBYK reader in decryptKey(), fail-closed SBYK refusal in decryptKeyLegacy(), and synchronous process.env.BYOK_ENVELOPE_V1 === "1" writer gate (default OFF for one full web-1 -> web-2 release cycle, tracked follow-up issue to flip ON).
- Live LUKS cipher verification & non-legal-falsification posture class (CTO T2 + T2-r, CLO Guardrail): single cryptsetup status capture at Step 2 exporting scrubbed WL_CIPHER/WL_KEYSIZE tags, deferring cipher_unreadable (unavailable) and cipher_weak (posture) to Step 6b after P0 drift and P0 workspace_count_shortfall, printing cipher=... keysize=... before boot_id= on OK line, tightening workflow positive-control grep (cipher_verdict_absent), and sharing one cipher_ok jq helper in scripts/lib/web2-luks-rows.sh.
- LUKS2 pinning & Layer A Guard 4 MB-P7b (CTO T4): pin --cipher aes-xts-plain64 --key-size 512 right after --type luks2 across all 5 production luksFormat sites, upgrade scripts/lib/encryption_posture/luks_cipher.py under MB-P7b with mandatory f_errs suppression, and close 3 parser bypasses (-- before luksFormat, value-taking long_arg_opts, YAML mapping-key / indented block scalars).
- Ledger & legal honesty (CTO T3, CLO T3-legal, Epic #13780 standing conditions): keep all 8 LUKS ledger rows at pqc_status: "unverified" (omitting symmetric_key_bits) with disclosed_as unchanged and zero edits to docs/legal/**, plugins/soleur/docs/pages/legal/**, knowledge-base/legal/art30-reverification-triggers.yml, AGENTS.md, or skills; track post-merge follow-up issue to flip hcloud_volume.workspaces_luks after live workspaces-luks-verify.yml observation on web-1.

### Components Invoked
- Skills: soleur:plan, soleur:deepen-plan, soleur:typescript-node, soleur:nextjs-react, soleur:gdpr-gate, soleur:plan-review, soleur:spec-templates
- Agents: soleur:engineering:cto, soleur:legal:clo, soleur:product:cpo, soleur:product:spec-flow-analyzer, Scoped Advisor Consult, TypeScript & Security Sentinel, Architecture & Simplicity Reviewer, Verify-the-Negative & User-Impact Auditor, Codebase & Test Impact Researcher

## Operator Constraints

- constraint: Rely on CI for heavy local mutation batteries when the host is contended.
