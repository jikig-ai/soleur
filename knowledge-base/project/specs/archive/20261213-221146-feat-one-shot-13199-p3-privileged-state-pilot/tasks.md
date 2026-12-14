---
lane: cross-domain
---

# Tasks — feat-one-shot-13199-p3-privileged-state-pilot

Plan: `knowledge-base/project/plans/2026-12-13-infra-r2-p3-privileged-state-pilot-plan.md`
One PR: #14068. Lane defaulted to cross-domain (no spec.md; TR2 fail-closed).

## Phase 1 — Tooling (plan Phase A)

- [x] 1.1 Write `plugins/soleur/test/git-data-root-key-state-account.test.sh` (RED): extract the init step body with PyYAML, stub `terraform` to write a synthesized-host `.terraform/terraform.tfstate` only during `init`, assert notice and warning; Guard 1 rows 1-11; `print_results <N>` floor; missing python3/PyYAML/jq fails; no real account id or R2 host in the file (A1)
- [x] 1.2 Add the endpoint notice to `.github/workflows/apply-git-data-root-key.yml` as new lines after the init command; host printed only if it matches `^[a-f0-9]{32}\.r2\.cloudflarestorage\.com$` else `unexpected_shape`; no account literal, no R2 host, never non-zero; run `bash apps/web-platform/infra/git-data-root-key.test.sh`, `bash tests/scripts/test-infra-privileged-tier-census.sh`, `bun test plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` (A2)
- [x] 1.3 Write `plugins/soleur/test/r2-state-move.test.sh` (RED) with a closed-set fake R2 via `R2_STATE_MOVE_TOOLDIR` (per-host synthesized credential check, `If-None-Match` on PUT, no DELETE conditional, `Content-MD5` not enforced; refusal log; records argv, env names, config channel; network blocked; poll interval injectable to 0); Guard 2 rows 1-49 and H0-H6 (A3)
- [x] 1.4 Write `scripts/r2-state-move.sh`: constants block with absolute tool paths, D10 hardening (xtrace refusal, `ulimit -c 0`, `export -n`, `-K /dev/fd/N` per pair, `--disable --proto =https --globoff`, timeouts, one `say` output function, jq `2>/dev/null` + `try`), mode-to-config fit, `--help` table, key-prefix binding, modes `key-prefixes`, `copy-and-prove`, `verify`, `probe-legacy` (HEAD, clock, positive control), `state-meta --side`, `delete-destination` (no `If-Match`, ETag re-read, post-delete listing); no census opener string; `shellcheck` clean; suite GREEN (A3)
- [x] 1.5 Write the runbook `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`: shared model, P3 copy-paste lines per cutover step (every `doppler run` with `--no-fallback` and the `env -u … bash --noprofile --norc -p` launch), pre-flight (incl. `soleur-git-data-prd` heartbeat read via `scripts/lib/bearer-curl.sh`), forward-first host-incident path, complete rollback endings, owner paste lines, progress protocol and resume section, fingerprint diff, receipt template, rollback per stage, Q6 recovery path, revert note; no SSH (A4)
- [x] 1.6 Dated pointer in `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` (two places) (A5)
- [x] 1.7 Two `AFFECTED_*_PATHS` arrays in `scripts/lib/test-affected-paths.sh`; `bash scripts/lint-orphan-test-suites.sh` (A6)

## Phase 2 — Flip and records (plan Phase B)

- [x] 2.1 Delete the one `LIVE.roots` line in `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` (RED until 2.2) (B1)
- [x] 2.2 `apps/web-platform/infra/git-data-root-key/main.tf`: Soleur endpoint literal, backend comment with no legacy id; `terraform fmt -check`, `init -backend=false && validate` (B2)
- [x] 2.3 `.github/actions/infra-credentials/action.yml` comments; `bash .github/actions/infra-credentials/infra-credentials.test.sh` (B4)
- [x] 2.4 Two ledger rows in `scripts/encryption-posture-ledger.json`; `python3 scripts/lint-encryption-posture.py` (B5)
- [x] 2.5 ADR-329 dated note, ADR-241 amendment entry (B6)
- [x] 2.6 Two `model.c4` descriptions, `bash scripts/regenerate-c4-model.sh`, vitest C4 suites, `c4-canonical`, `c4-count-parity`, `c4-model-freshness` (B7)
- [x] 2.7 Post the P4 checklist line on #13199 (posted 2026-12-13: issuecomment-7674724407) (B9; widened in review 2026-12-13 to `variables.tf`, the infra `main.tf` `r2_soleur` comment and the "only copy" sentence in `infra-privileged-environment.tf`; also the git-data-root-key `main.tf` backend comment, whose "declares no such bucket" holds only until P4 moves the shared bucket, per CTO ruling Q-G)
- [x] 2.8 File the T+30 deletion issue (filed 2026-12-13: #14104; the gate runs inside that issue) before the fence, gated on a rehearsed Q6 rebuild and a lifecycle re-read (B10, CTO D8)
- [x] 2.9 Revert recipe: scratch detached worktree revert run, record in runbook (B12)

## Phase 3 — Legal records (after the entity read)

- [x] 3.1 Entity read `Checked:` (Class R) — Jikigai, France, 2026-12-13 (also r2.dev off, 0 custom domains, lifecycle default-only on both buckets per CTO D9 amended); otherwise stop and route to the CLO
- [x] 3.2 Custody note and confirmation in `knowledge-base/legal/compliance-posture.md` and `article-30-register.md` (B8)
- [x] 3.3 Verified date and Last Updated in three `docs/legal/` pages and three mirrors; Cloudflare DPA page and version date in the PR body (B8)
- [x] 3.4 Re-pin `apps/web-platform/lib/legal/legal-doc-shas.ts`; `cd apps/web-platform && npx vitest run test/legal-doc-shas-guard.test.ts`; five `docs/legal` gates; read the prose (B8)

## Phase 4 — Verification and PR

- [ ] 4.1 The affected gate (`scripts/test-all.sh --affected`, or the A6 fallback when INDEX-UNBOUND) and CI's required `test` check on the pushed head
- [x] 4.2 `npx markdownlint-cli2 --fix` on changed `.md`
- [x] 4.3 PR body: `## Operator Holds` and `## Class R Checks` verbatim; release, deploy-docs and plugin-release note; `## Changelog`; mark ready only when Phase 3 is done, with `gh pr ready 14068` only: readying never arms auto-merge, arming happens only inside step 15's go (CTO rulings Q-I, R-2)

## Phase 5 — Cutover (holds; each act on the owner's typed go)

- [ ] 5.1 Pre-flight (heartbeat up, `--no-fallback` present); baseline dispatch from main (hold); readiness (ready, green, CLEAN; entity read and three bucket-posture reads Checked)
- [ ] 5.2 Mints (reserved); branch config create (reserved); token-list check reads 0 (Class R); four keys (reserved); names check (Class R); `key-prefixes` (5a); control `probe-legacy --expect open` records the old prefix (5b)
- [ ] 5.3 Disable + `copy-and-prove --reject-key-prefix <old> --expect-key-prefix <new>` (one go); pre-revoke check (CLEAN, heartbeat up)
- [ ] 5.4 Re-check CLEAN; revoke (reserved, T0); `probe-legacy --expect refused` (Class R); `verify` (Class R)
- [ ] 5.5 `prd` overwrite (reserved); `probe-legacy --positive-control soleur` with the new prefix and `state-meta --side soleur` (Class R); heartbeat read before every step from T0
- [ ] 5.6 Temporary token delete (reserved); branch config delete and `doppler run clean` (hold); names-only listing (Class R)
- [ ] 5.7 Merge go: soleur:ship, wait for MERGED, enable, dispatch, headSha check, watch; `state-meta`; receipt on #13199 (AC13-AC15)
