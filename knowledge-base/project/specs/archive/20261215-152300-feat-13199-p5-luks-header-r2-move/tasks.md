# Tasks: feat-13199-p5-luks-header-r2-move

Plan: `knowledge-base/project/plans/2026-12-15-infra-r2-p5-luks-header-move-plan.md`
Spec: `knowledge-base/project/specs/feat-13199-p5-luks-header-r2-move/spec.md`
Decisions: `knowledge-base/project/specs/feat-13199-p5-luks-header-r2-move/decision-challenges.md`

## Phase 1: Dedicated P5 Wrapper & TDD Suite

- [x] 1.1 Write `plugins/soleur/test/r2-luks-header-move.test.sh` (RED first, AP-023 compliant: call-site counters, `printf >&2` + `exit 1`):
  - [x] 1.1.1 Hardening rows (`LH1–LH5`): `BASH_XTRACEFD` (`rc=78`), xtrace, `-p`/bash>=5, `ulimit -c 0`, `REDIRECT_ENV` refusal in `overwrite-doppler`, secret/full-UUID/object-key echo mutations, `bb4a334a` refusal.
  - [x] 1.1.2 Fake-R2 inventory, copy, verify, `boundary-check` (`before-boundary | after-boundary | unknown`), and `delete-destination` rows (`LH6–LH14`).
  - [x] 1.1.3 4-target C4 `probe-scope` rows (`LH15–LH17`) with per-target mutation failures.
  - [x] 1.1.4 Real non-root `/dev/shm` `cryptsetup` `restore-proof` rows (`LH18–LH24`): synthetic round-trip (`pos_rc=0`, `neg_rc=2`, UUID lowercase normalization, dynamic sparse sizing + `/dev/shm` free-space check, `tmpfs` enforcement, zero leftover files), multi-object `N=2` (`matched_count=1`, `rc=2` mismatch allowed, `matched_count=0` fails, corrupt fails, `N=1` mismatch fails).
  - [x] 1.1.5 `overwrite-doppler` rows (`LH25–LH28`): secret-first write order, `--config` resume, `written=` sentinel on partial failure, `#14209`-proof `secrets in <cfg> of soleur project ` + `prd_workspaces_luks` vs `prd_workspaces_luks_web` negative fixture, unchanged-secret retry.
  - [x] 1.1.6 Runbook parity row (`LH29`): every `scripts/r2-luks-header-move.sh` subcommand named in `## P5` of `r2-soleur-account-move-13199.md` exists in the dispatch table.
- [x] 1.2 Implement `scripts/r2-luks-header-move.sh` (GREEN) with all 10 modes (`key-prefixes`, `inventory`, `copy`, `verify`, `boundary-check`, `probe-legacy`, `probe-scope`, env-driven `restore-proof`, `overwrite-doppler`, `delete-destination`), passing `bash plugins/soleur/test/r2-luks-header-move.test.sh`.
- [x] 1.3 Register `plugins/soleur/test/r2-luks-header-move.test.sh` in `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`.

## Phase 2: Terraform Repoint & Infra Test Pin Updates

- [x] 2.1 Edit `apps/web-platform/infra/workspaces-luks-header.tf` (`local.r2_s3_endpoint` → `var.cf_account_id`, `WORKSPACES_HEADER_BUCKET` → `cloudflare_r2_bucket.workspaces_luks_header_soleur.name`; keep legacy bucket + `prevent_destroy = true`).
- [x] 2.2 Edit `apps/web-platform/infra/workspaces-luks-header-web.tf` (`WORKSPACES_HEADER_BUCKET` → `cloudflare_r2_bucket.workspaces_luks_header_web_soleur.name`; keep legacy bucket + passphrase resources + `local.r2_s3_endpoint` untouched).
- [x] 2.3 Update `apps/web-platform/infra/workspaces-luks-header.test.sh` (`H2` + new mutation-tested `H21` pinning both `local.r2_s3_endpoint` and `doppler_secret.workspaces_luks_header_r2_endpoint.value`) and `apps/web-platform/infra/workspaces-luks-header-web.test.sh` (`W2`). Keep `r2-soleur-account.tf` and `r2-soleur-account.test.sh` untouched.
- [x] 2.4 Verify affected infra gates: `workspaces-luks-header.test.sh`, `workspaces-luks-header-web.test.sh`, `r2-soleur-account.test.sh`, `workspaces-luks.test.sh`, `scripts/check-web-host-escrow-config.sh --static`, `plugins/soleur/test/terraform-target-parity.test.ts`, `terraform fmt -check`, and `terraform init -backend=false -input=false && terraform validate` in `apps/web-platform/infra`.

## Phase 3: Runbook, ADR-329, C4 Model, Posture Ledger & Legal Records

- [x] 3.1 Extend `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md` with `## P5: the LUKS header-escrow buckets` (Markdown-table receipt grammar avoiding `r2-state-move.test.sh` `vocab` collision, Row 49 `--no-fallback` launch shape, Class R posture reads via `curl -K /dev/fd/N`, 3-branch P4-28 rollback, zero SSH). Verify `r2-state-move.test.sh` and `r2-p4-fence.test.sh` pass.
- [x] 3.2 Append merge-conditioned `### 2026-12-15 (#13199 P5)` addendum to `ADR-329`.
- [x] 3.3 Update `scripts/encryption-posture-ledger.json` (all 4 LUKS header bucket rows + `hcloud_volume.workspaces` restore clause) and verify `python3 scripts/lint-encryption-posture.py` + `bash scripts/lint-encryption-posture.test.sh`.
- [x] 3.4 Update `knowledge-base/engineering/architecture/diagrams/model.c4` (`cloudflare` description + `hetzner -> cloudflare` edge), regenerate `model.likec4.json`, and run `c4-code-syntax.test.ts`, `c4-render.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh`.
- [x] 3.5 Apply append-only merge-conditioned updates to `knowledge-base/legal/article-30-register.md` and `knowledge-base/legal/compliance-posture.md` (preserving Vendor table cols 1–4; zero `docs/legal/*` edits; `#7671`/`#9948`/`#9949`/`#7992`/`#14038` remain OPEN).
- [x] 3.6 Run `soleur:gdpr-gate` (work Phase 2 exit), `python3 scripts/lint-infra-no-human-steps.py`, and obtain `soleur:legal:clo` v1 counsel-review attestation in `knowledge-base/legal/audits/2026-12-15-counsel-review-13199-p5.md`.
- [x] 3.7 Run `soleur:review`, resolve findings, archive planning artifacts via `archive-kb.sh`, push, verify CI's required `test` check on the pushed head, and mark PR `#14210` ready WITHOUT arming `--auto` (CTO Q-I).

## Phase 4: Fence-Day Cutover, Live Restore Proof & Receipt

- [ ] 4.1 Step 0 Pre-flight (Class R): zero in-flight LUKS/web-platform runs, reviewer reachable, `workspaces-luks-verify.yml` green, Better Stack heartbeat `up`, Class R bucket posture GETs green, `key-prefixes` recorded (distinct, neither `bb4a334a`), and combined T+30 legacy deletion issue filed.
- [ ] 4.2 Step 1 Staging & 4 token mints (holds H1a + H1b): create `soleur-infra-privileged/prd_r2_move_13199`, mint 4 bucket-scoped tokens via `scripts/r2-mint-receive.py`, record token-row quotes and mint UTC.
- [ ] 4.3 Step 2 Copy, verify, pre-cutover `probe-scope` & pre-cutover `restore-proof` (hold H2): `probe-legacy --expect open`, `inventory` (legacy non-empty + Soleur `KeyCount=0`), `copy`, `verify`, 4-target `probe-scope`, and pre-cutover `/dev/shm` `restore-proof` passing `P5-6` bar; post `#13199` progress comment.
- [ ] 4.4 Step 3 T0 Revoke legacy S3 pairs (hold H3) & re-verify: revoke ONLY `<old_web1_prefix>` and `<old_web_prefix>` (never `bb4a334a`), run `probe-legacy --expect refused --poll 300`, re-run `verify`, post `#13199` progress comment.
- [ ] 4.5 Step 4 Overwrite live Doppler S3 creds (hold H4) & live `probe-scope`: run `overwrite-doppler` (secret-first, verified activity timestamps), run live 4-target `probe-scope` (closing `#9377` C1), post `#13199` progress comment.
- [ ] 4.6 Step 5 Cleanup (holds H5 + H6): owner deletes the 2 temporary legacy Object Read tokens; delete `soleur-infra-privileged/prd_r2_move_13199` and run `doppler run clean --all`.
- [ ] 4.7 Step 6 Merge PR `#14210` (hold H7) & verify push-apply: arm merge via `soleur:ship` (`--match-head-commit`), poll to `MERGED`, watch `apply-web-platform-infra.yml::apply` (`resource_deletes=0`, `luks_passphrase_rotations=0`, exactly 2 `WORKSPACES_HEADER_R2_ENDPOINT` updates, `conclusion=success`).
- [ ] 4.8 Step 7 Post-cutover live `restore-proof`, escrow check, receipt & T+30 date: run env-driven `restore-proof` under live `soleur/prd_workspaces_luks{,_web}`, assert `check-web-host-escrow-config.sh --live` outputs `escrow-split-contract:live-ok`, confirm `scheduled-terraform-drift.yml` green, post redacted P5 receipt on `#13199`, and fill earliest T+30 date in the T+30 deletion issue.
