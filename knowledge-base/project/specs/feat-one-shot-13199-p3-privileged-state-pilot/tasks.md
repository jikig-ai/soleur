---
lane: cross-domain
---

# Tasks — feat-one-shot-13199-p3-privileged-state-pilot

Plan: `knowledge-base/project/plans/2026-12-13-infra-r2-p3-privileged-state-pilot-plan.md`
One PR: #14068. Lane defaulted to cross-domain (no spec.md; TR2 fail-closed).

## Phase 1 — Tooling (plan Phase A)

- [ ] 1.1 Write `plugins/soleur/test/git-data-root-key-state-account.test.sh` (RED): extract the init step body with PyYAML, stub `terraform` to write a synthesized-host `.terraform/terraform.tfstate`, assert notice and warning; Guard 1 rows 1-3; no real account id in the file (A1)
- [ ] 1.2 Add the endpoint notice to `.github/workflows/apply-git-data-root-key.yml` as new lines after the init command; no account literal, no R2 host, never non-zero; run `bash apps/web-platform/infra/git-data-root-key.test.sh`, `bash tests/scripts/test-infra-privileged-tier-census.sh`, `bun test plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` (A2)
- [ ] 1.3 Write `plugins/soleur/test/r2-state-move.test.sh` (RED) with the fake R2 (enforces `Content-MD5`, `If-None-Match`, `If-Match`; records argv and config channel; injectable poll window); Guard 2 rows 1-22 and H1-H3 (A3)
- [ ] 1.4 Write `scripts/r2-state-move.sh`: constants block, mode-to-config fit, `--help` table, key-prefix binding, modes `copy-and-prove`, `verify`, `probe-legacy`, `state-meta`, `delete-destination`; no census opener string; `shellcheck` clean; suite GREEN (A3)
- [ ] 1.5 Write the runbook `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`: shared model, P3 copy-paste lines per cutover step, pre-flight, owner paste lines, progress protocol and resume section, fingerprint diff, receipt template, rollback per stage, Q6 recovery path, revert note; no SSH (A4)
- [ ] 1.6 Dated pointer in `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` (two places) (A5)
- [ ] 1.7 Two `AFFECTED_*_PATHS` arrays in `scripts/lib/test-affected-paths.sh`; `bash scripts/lint-orphan-test-suites.sh` (A6)

## Phase 2 — Flip and records (plan Phase B)

- [ ] 2.1 Delete the one `LIVE.roots` line in `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` (RED until 2.2) (B1)
- [ ] 2.2 `apps/web-platform/infra/git-data-root-key/main.tf`: Soleur endpoint literal, backend comment with no legacy id; `terraform fmt -check`, `init -backend=false && validate` (B2)
- [ ] 2.3 `.github/actions/infra-credentials/action.yml` comments; `bash .github/actions/infra-credentials/infra-credentials.test.sh` (B4)
- [ ] 2.4 Two ledger rows in `scripts/encryption-posture-ledger.json`; `python3 scripts/lint-encryption-posture.py` (B5)
- [ ] 2.5 ADR-329 dated note, ADR-241 amendment entry (B6)
- [ ] 2.6 Two `model.c4` descriptions, `bash scripts/regenerate-c4-model.sh`, vitest C4 suites, `c4-canonical`, `c4-count-parity`, `c4-model-freshness` (B7)
- [ ] 2.7 Post the P4 checklist line on #13199 (B9)
- [ ] 2.8 File the T+30 deletion issue before the fence (B10)
- [ ] 2.9 Revert recipe: scratch detached worktree revert run, record in runbook (B12)

## Phase 3 — Legal records (after the entity read)

- [ ] 3.1 Entity read `Checked:` (Class R) — Jikigai, France, date; otherwise stop and route to the CLO
- [ ] 3.2 Custody note and confirmation in `knowledge-base/legal/compliance-posture.md` and `article-30-register.md` (B8)
- [ ] 3.3 Verified date and Last Updated in three `docs/legal/` pages and three mirrors; Cloudflare DPA page and version date in the PR body (B8)
- [ ] 3.4 Re-pin `apps/web-platform/lib/legal/legal-doc-shas.ts`; `cd apps/web-platform && npx vitest run test/legal-doc-shas-guard.test.ts`; five `docs/legal` gates; read the prose (B8)

## Phase 4 — Verification and PR

- [ ] 4.1 The affected gate (`scripts/test-all.sh --affected`, or the A6 fallback when INDEX-UNBOUND) and CI's required `test` check on the pushed head
- [ ] 4.2 `npx markdownlint-cli2 --fix` on changed `.md`
- [ ] 4.3 PR body: `## Operator Holds` and `## Class R Checks` verbatim; release, deploy-docs and plugin-release note; `## Changelog`; mark ready only when Phase 3 is done

## Phase 5 — Cutover (holds; each act on the owner's typed go)

- [ ] 5.1 Pre-flight; baseline dispatch from main (hold); readiness (ready, green, CLEAN)
- [ ] 5.2 Mints (reserved); branch config create (reserved); reach check (Class R); four keys (reserved); names check (Class R)
- [ ] 5.3 Disable + `copy-and-prove` (one go); control `probe-legacy --expect open` (Class R)
- [ ] 5.4 Re-check CLEAN; revoke (reserved, T0); `probe-legacy --expect refused` (Class R); `verify` (Class R)
- [ ] 5.5 `prd` overwrite (reserved); `probe-legacy` with the new prefix and `state-meta` positive control (Class R)
- [ ] 5.6 Temporary token delete (reserved); branch config delete (hold); names-only listing (Class R)
- [ ] 5.7 Merge go: soleur:ship, wait for MERGED, enable, dispatch, headSha check, watch; `state-meta`; receipt on #13199 (AC13-AC15)
