---
branch: feat-one-shot-13822-keyward-preflight-ro-r2
issue: 13822
pr: 14486
plan: knowledge-base/project/plans/2026-12-21-feat-keyward-preflight-readonly-r2-token-plan.md
spec: knowledge-base/project/specs/feat-one-shot-13822-keyward-preflight-ro-r2/spec.md
---

# Tasks: keyward preflight read-only R2 state credentials (#13822)

## Phase 1: Failing Tests First (RED)

- [ ] 1.1 Update `apps/keyward/worker/test/account-census.test.js`:
  - Add `"AWS_ACCESS_KEY_ID"` and `"AWS_SECRET_ACCESS_KEY"` to `ALLOWED_DOPPLER[ADMIN]`.
  - Add `dopplerTuples(src)` extractor and `ALLOWED_DOPPLER_TUPLES` pinning the exact 6 `(project, config, name)` triples in `apps/keyward/bin/keyward-admin.ts` (code exact + raw subset).
  - Add harness rows testing mutated project, mutated config, and regex-literal comment-stripper desync on `dopplerTuples`.
- [ ] 1.2 Update `apps/keyward/worker/test/admin-cli.test.js`:
  - Instrument `deployWorld`'s `dopplerGet` to record `dopplerCalls` (`{ project, config, name }[]`), return project/config-qualified synthetic values, and support `opts.denyPrivileged` and `opts.dopplerErrors` per secret name.
  - Instrument `deployWorld`'s `store(accessKeyId, secretAccessKey)` to record `storeCreds`.
  - Add `preflightCore` tests: (a) reads only `soleur/prd_terraform` (`KEYWARD_CF_ACCOUNT_ID`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`) and passes the Tier-A pair to `store`; (b) succeeds (`code === 0`) when `denyPrivileged: true` throws `Unmeasured` on any `soleur-infra-privileged` read; (c) returns `state.status === "unmeasured"` (exit 2) when `AWS_ACCESS_KEY_ID` or `AWS_SECRET_ACCESS_KEY` fails without falling back to `soleur-infra-privileged`.
  - Add `deployCore` test verifying it reads `TF_STATE_AWS_*` and `DOPPLER_TOKEN_TF` from `soleur-infra-privileged/prd`, never reads `AWS_*` from Doppler, and passes the Tier-B pair to both `store` and every `terraform` subprocess `env`.
  - Update `HELP` assertions and add `README.md` anchor assertions for read-only `soleur/prd_terraform` wording (keeping `firstSentence(safe)` ending `as the caller)$`).
- [ ] 1.3 Run `bun test apps/keyward/worker/test/account-census.test.js apps/keyward/worker/test/admin-cli.test.js` and confirm new tests fail for the expected reasons (RED).

## Phase 2: Implementation (GREEN)

- [ ] 2.1 Edit `apps/keyward/bin/keyward-admin.ts`:
  - Clarify `stateCreds` comment as deploy-only (Tier-B write-capable credentials).
  - Add `preflightStateCreds(get: DopplerGet)` reading `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` from `("soleur", "prd_terraform", ...)`.
  - Switch `preflightCore`'s state step from `stateCreds(d.dopplerGet)` to `preflightStateCreds(d.dopplerGet)` and update `preflightCore`'s comment.
  - Update `HELP` (`preflight` entry and `Agent-safe` paragraph) to describe the bucket-scoped read-only `soleur/prd_terraform` credentials and honest scope.
- [ ] 2.2 Edit `apps/keyward/README.md`:
  - Update §Deploy step 2 (`preflight`) and §Operating (`Agent-safe` paragraph) to replace write-capable `soleur-infra-privileged/prd` text with bucket-scoped read-only `soleur/prd_terraform` credentials and honest residuals.
- [ ] 2.3 Edit `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`:
  - Add `#13822 (2026-12-21)` to frontmatter `amended_by`.
  - Add superseded pointer note immediately under `**Residual added by the fix round (E2, amends D7).**`.
  - Append `## Amendment 2026-12-21: preflight uses Tier-A read-only R2 state credentials (#13822)` citing CTO rulings `T1`–`T3` and honest residuals.

## Phase 3: Verification

- [ ] 3.1 Run `bun test apps/keyward/worker/` — assert 0 failures.
- [ ] 3.2 Run `bash apps/keyward/infra/main.test.sh --guard3-only` — assert Guard 3 passes and `git diff -- apps/keyward/infra/` is empty.
- [ ] 3.3 Run `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` and `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-21-feat-keyward-preflight-readonly-r2-token-plan.md` — assert exit 0.
- [ ] 3.4 Verify CTO `T1` read-only checks (confirm `#13199` P4 receipt / Object Read-only provenance; verify `keyward-admin preflight` live behavior if safe/authenticated in QA without ever printing secrets).
