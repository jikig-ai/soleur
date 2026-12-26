---
feature: feat-d7-9773-per-tenant-executor-wbs
issues: [9773, 9842]
related_epic: 14404
date: 2026-12-26
---

# Decision Challenges — D7 (`#9773`) Per-Tenant Executor WBS Scoping

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 Stage 1A OpenCode-only vs Full Unified Stage 1 (OpenCode + Claude) before #14404 PR D | operator (scope) | Operator selected Full Unified Stage 1 (OpenCode + Claude, #9842 Stages 0–1) before #14404 PR D enablement to eliminate split engine posture; #9842 Stages 2–3 stay decoupled |
| D2 Offline vs Networked/Credentialed repo-local Bash in Stage 1 | operator (legal-risk) | Operator selected Networked / credentialed Bash in Stage 1 (#11637 ADR-325 hop + #13946 + external French counsel ePrivacy Q-1 under #9853 State C as hard Stage-1 gates) |
| D3 Stage-0 spend gate & Stage-1 host topology | operator (money) | Operator selected Stage 0 strictly $0.00 first (separate approval before S1a canary VM; Kata/AX42 gated ONLY on S1a failure) + Stage 1 dedicated Hetzner EU hel1 cpx32 cattle executor (~$39.58/mo, separate approval before apply) |
| D4 WBS delivery sequencing (Approach A vs B vs C) | operator (schedule) | Operator selected Approach B (Front-Loaded Parallel Spike & Counsel Track): queue external French counsel (#9853) and S1a canary VM approval gates immediately after $0.00 D7-01 completes |
| D5 Separate spend authorization for S1a Hetzner Cloud canary VM (D7-03) | operator (money) | Operator-reserved: require explicit USD cap, <=14d TTL, and expenses.md approved-not-billing row before provisioning S1a canary VM |
| D6 Separate spend authorization for external French counsel engagement (D7-02b) | operator (money) | Operator-reserved: require explicit counsel fee approval before retaining external French counsel for #9853 ePrivacy Q-1 & full Art. 35(7) DPIA |
| D7 Separate spend & infra authorization for Stage-1 hel1 cpx32 cattle executor (D7-10) | operator (production-mutating) | Operator-reserved: require explicit recurring ~$39.58/mo spend authorization before CI provisions the dedicated hel1 cpx32 executor after S0/S1a/S2/S3/S4 & ADR #9854 settle |
| D8 CFO Kill-Switch K1 escalation if S1a gVisor fails file-I/O | operator (legal-risk) | Operator-reserved: halt and convene fresh Founder + CTO + CFO + CLO fork review before any Robot AX42 spend or TR5 shared-kernel fallback |
