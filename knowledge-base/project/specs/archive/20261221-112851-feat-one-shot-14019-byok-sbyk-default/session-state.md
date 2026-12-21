# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14019-byok-sbyk-default/knowledge-base/project/plans/2026-12-21-feat-activate-byok-sbyk-envelope-writer-default-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14019-byok-sbyk-default-20261221T095432Z

### Errors
None

### Decisions
- Discharged `#13772` CTO `T1-r` and CPO Condition 1 (`T1-soak`, CPO `APPROVED`) via live soak verification (`web-platform-release.yml` runs `48902342632` on `2026-12-11` through `50688048799` on `2026-12-20`).
- Remove `isByokEnvelopeWriteEnabled()` (`BYOK_ENVELOPE_V1`) env gate in `apps/web-platform/server/byok.ts` while keeping `const header = BYOK_ENVELOPE_V1_ALG1_HEADER; cipher.setAAD(header);` verbatim for Layer A Guard 3b (`MB-P6`).
- Update `apps/web-platform/test/byok.test.ts` to assert `"SBYK"` default-ON output and construct raw unprefixed v2 ciphertext directly via `createCipheriv` in the forged-header test; preserve all v2/v1 regression tests.
- Update `scripts/encryption-posture-ledger.json` (`byok.encryption_envelope` `does_not_defend`) with CLO-drafted wording; zero edits to `docs/legal/**`.

### Components Invoked
- `soleur:plan`, `soleur:plan-review`, `soleur:deepen-plan`, `soleur:gdpr-gate`, `soleur:spec-templates`

## Operator Constraints
- Never run a host replace, terraform apply on prd, or any production-mutating command without explicit per-command go-ahead.
- Never git stash.
- Review seats never read prd credentials or run gh/doppler/ssh.
- No PQC overclaim: a ledger row flips only on measured evidence (probe output, run id).
- Out of scope: at-rest umbrella #6893 (#6897, #8620).
