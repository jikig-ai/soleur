# Tasks: fix-ensure-mount-toctou-race (Ref #13777)

Plan: `knowledge-base/project/plans/2026-12-25-fix-ensure-mount-toctou-race-plan.md`
Branch: `feat-one-shot-13777-ensure-mount-toctou-race`
PR: `#14710` (use `Ref #13777` only — never `Closes #13777`)
Standing local constraint: always set `PU_TIERB=0` locally.

## Phase 1: RED Tests First (`cq-write-failing-tests-before`)

- [x] 1.1 Update `apps/web-platform/infra/inngest-redis-luks.test.sh` with failing structural & extracted-runtime checks:
  - [x] 1.1.1 Update `T1.17f` `_exp_ops` (order-sensitive): insert `Before=inngest-redis.service local-fs.target mnt-data.mount` after `After=cryptsetup-pre.target systemd-udev-settle.service`, replace `mount "$2" || fail ...` with `_em_rc=0; mount "$2" || _em_rc=$?`, and insert `fail reopen_mount "$_em_rc" n/a "mount $2 failed rc=$_em_rc top=$${_em_src:-unmounted}"` after `emit reopen_mount 0 n/a "$1 mounted at $2 via fstab"` and before `... fstab line healed`.
  - [x] 1.1.2 Add shared `_t116w_ok` + `T1.16w` (`[Unit]`-scoped comment-stripped `^[[:space:]]*Before=(.*[[:space:]])?mnt-data\.mount([[:space:]]|$)` + explicit rc+count bare `Before=` reset absence `_br_rc=0; _br_n="$(printf '%s\n' "$unitblock" | grep -cE '^[[:space:]]*Before=[[:space:]]*$')" || _br_rc=$?; [ "$_br_rc" -eq 1 ] && [ "$_br_n" = "0" ]` in `_LUKS_OPEN_UNIT`, failing closed on grep `rc=2` and avoiding piped `grep -q`) and mutation control `T1.16w2`.
  - [x] 1.1.3 Extract post-`mount` sub-window `_EM_MOUNT` from `$_EM`, add shared `_em_race_ok` checking all 7 conjuncts (`_em_rc -eq 32`, `mountpoint -q "$2"`, `-n "$_em_src"`, `-z "$${_em_src##/*}"`, `-n "$_em_rs"`, `-n "$_em_rw"`, `_em_rs = _em_rw`) + `tail -1` + `readlink -f --` + `fail reopen_mount "$_em_rc"`, and add `T1.16x1`, `T1.16x2`, and `T1.16x3` (mutations dropping `_em_rc -eq 32`, switching `tail -1 -> head -1`, dropping leading-`/`, and dropping `-n "$_em_rs"`).
  - [x] 1.1.4 Add unprivileged extracted-`ensure_mount()` runtime driver `T1.16y1`–`T1.16y4` (congruent `rc=32` race succeeds + `(raced)`, relative `dev/dm-0` fails closed, empty `readlink -f` fails closed, non-32 `rc=2` while mounted fails closed).
  - [x] 1.1.5 Raise the anti-vacuity floor from `101` to `111` (documenting `101 -> 102` pre-existing slack closure + `+9` new assertions).
  - [x] 1.1.6 Run `PU_TIERB=0 bash apps/web-platform/infra/inngest-redis-luks.test.sh` and confirm the new arms fail RED on untouched `cloud-init-inngest.yml`.
- [x] 1.2 Update `apps/web-platform/infra/inngest-redis-luks-loopback.test.sh` with real-kernel loopback race arms (zero heredocs, zero counter words on arm `-lt/-le/-ge` `if` lines):
  - [x] 1.2.1 Upgrade `teardown()` `CLEAN_MOUNTS` loop to peel stacked mounts in a bounded loop (cap 8).
  - [x] 1.2.2 Update `$TMPROOT/bin/systemctl` (via `printf`) to support opt-in `INNGEST_TEST_SYSTEMCTL_HOOK` on `daemon-reload`: run hook with `|| exit $?` FIRST and stamp `${INNGEST_TEST_SYSTEMCTL_HOOK}.fired` only on success.
  - [x] 1.2.3 Add `SH7` (+5 assertions: benign congruent `rc=32` race via `daemon-reload` hook mounting `/dev/mapper/inngest-redis`, asserting `.fired`, `rc=0`, congruent mount + canary readable, `(raced)` marker, `fstab_count == 1`).
  - [x] 1.2.4 Add `SH8` (+4 assertions: stacked wrong-top `rc=32` race via hook mounting `/dev/mapper/inngest-redis` `-o ro` then stacking `tmpfs`, asserting `.fired` + `top != bottom` via captured `_sh8_stack`, `rc != 0`, `stage=reopen_mount rc=32` + `top=tmpfs`, bounded double-`umount` cleanup).
  - [x] 1.2.5 Add `SH9` (+3 assertions: genuine unmounted `rc=32` failure using isolated `$SH_DIR/byid9` pointing `LUKS_ID` at unformatted `$L_E` + `render_reopen ... reopen9.sh`, asserting `rc != 0`, `! mountpoint -q`, `stage=reopen_mount rc=32` + `top=unmounted`, closing `inngest-redis` after).
  - [x] 1.2.6 Add `SH10` (+4 assertions: non-32 exit code while congruently mounted — pre-capture `_REAL_MOUNT="$(command -v mount)"` for the hook, exact-argv `$SH10_BIN/mount` exiting `2`, inline `PATH="$SH10_BIN:$PATH"` on `bash "$SH_DIR/reopen.sh"` only, asserting both `.fired` markers, `rc != 0`, congruent mount still active, `stage=reopen_mount rc=2`, then unmount + close mapper).
  - [x] 1.2.7 Update the anti-vacuity floor in BOTH `unavailable()` and the tail from `117` to `133` with exact per-arm accounting (`SH7` +5, `SH8` +4, `SH9` +3, `SH10` +4).
  - [x] 1.2.8 Run `bash -n apps/web-platform/infra/inngest-redis-luks-loopback.test.sh` to verify clean syntax.

## Phase 2: Core Implementation (`apps/web-platform/infra/cloud-init-inngest.yml`)

- [x] 2.1 Update `inngest-luks-open.service` `[Unit]` (`apps/web-platform/infra/cloud-init-inngest.yml:181`) to `Before=inngest-redis.service local-fs.target mnt-data.mount` with rationale comment (`#` lines stripped at render time).
- [x] 2.2 Update `ensure_mount()` (`apps/web-platform/infra/cloud-init-inngest.yml:346-352`) to use `_em_rc=0; mount "$2" || _em_rc=$?` and the 7-conjunct `rc=32` congruent top-layer verification block (`mountpoint -q "$2"`, `findmnt -no SOURCE "$2" 2>/dev/null | tail -1`, `[ -n "$_em_src" ]`, `[ -z "$${_em_src##/*}" ]`, `readlink -f --` non-empty equal captures `_em_rs`/`_em_rw`, `(raced)` emit, fail-closed `fail reopen_mount "$_em_rc" n/a "mount $2 failed rc=$_em_rc top=$${_em_src:-unmounted}"`).
- [x] 2.3 Re-read edited hunks in `apps/web-platform/infra/cloud-init-inngest.yml` to verify 6-space YAML block indentation and Terraform escaping (bare `$` for plain vars, `$${...}` only for braced expansions).

## Phase 3: Verification & Quality Gates

- [x] 3.1 Run `PU_TIERB=0 bash apps/web-platform/infra/inngest-redis-luks.test.sh` — verify `111 passed, 0 failed` (exact match with floor `111`).
- [x] 3.2 Run `bash apps/web-platform/infra/inngest-userdata-budget.sh --json` — verify exit `0`, `stored_bytes < 32768`, `headroom >= 384`.
- [x] 3.3 Run `PU_TIERB=0 bun test plugins/soleur/test/cloud-init-user-data-size.test.ts` — verify PASS within `INNGEST_GZIP_BUDGET`.
- [x] 3.4 Run all affected cross-repo infra and test-hygiene suites with `PU_TIERB=0`:
  - [x] 3.4.1 `PU_TIERB=0 bash apps/web-platform/infra/templatefile-bare-dollar-guard.test.sh`
  - [x] 3.4.2 `PU_TIERB=0 bash apps/web-platform/infra/journald-config.test.sh`
  - [x] 3.4.3 `PU_TIERB=0 bash apps/web-platform/infra/git-data-luks-reopen.test.sh`
  - [x] 3.4.4 `PU_TIERB=0 bash apps/web-platform/infra/inngest-flip-token.test.sh`
  - [x] 3.4.5 `PU_TIERB=0 bash apps/web-platform/infra/cloud-init-inngest-provision-unit.test.sh`
  - [x] 3.4.6 `PU_TIERB=0 bash apps/web-platform/infra/inngest-carrier-vocabulary.test.sh`
  - [x] 3.4.7 `PU_TIERB=0 bash plugins/soleur/test/fixture-relative-assert.test.sh`, `PU_TIERB=0 bash .claude/hooks/grep-q-pipe-guard.test.sh`, and `PU_TIERB=0 bash scripts/guard-vacuity-floor.test.sh`
- [ ] 3.5 Push branch and verify CI required `test` check + `infra-validation.yml` (`deploy-script-tests`, `deploy-script-tests-fixed` privileged loopback `inngest-redis-luks-loopback.test.sh`, `inngest-userdata-budget`) all pass green on the pushed head (reconcile loopback floor if CI's real measured count differs, accounting arm-by-arm).
- [ ] 3.6 Confirm PR `#14710` title, body, and commits carry `Ref #13777` only and zero `Closes #13777` tokens.
