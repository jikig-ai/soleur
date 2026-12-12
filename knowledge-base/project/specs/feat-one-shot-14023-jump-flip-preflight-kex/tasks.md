# Tasks: fix(scripts): accept kex= token in jump-flip-preflight _jump_up_read before J-b2 (Ref #12867)

Plan: `knowledge-base/project/plans/2026-12-12-fix-jump-flip-preflight-accept-kex-token-plan.md`
Branch: `feat-one-shot-14023-jump-flip-preflight-kex`
Issue: `#14023` (`Closes #14023`, `Ref #12867`, `Ref #9421` — NEVER `Closes #12867` or `Closes #9421`)

## Phase 1: Core Parser Fix (`scripts/jump-flip-preflight.sh`)

- [ ] 1.1 In `_jump_up_read()` (`scripts/jump-flip-preflight.sh:619`), define `local kex_opt='(kex=[A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)? )?'` with an inline comment citing `scripts/lib/jump-dial.sh:116`, `.github/actions/cf-tunnel-ssh-bridge/action.yml:406`, and CTO ruling T1 (`#14023`).
- [ ] 1.2 Interpolate `${kex_opt}` strictly before `jump_up_stderr=` in both `grep -aoE` calls (`:619` holder set `hs` and `:621` timestamp `JU_T`) and anchor the `sed -E` holder extraction on `:619` to `s/.* holder=([a-z0-9-]+) ${kex_opt}jump_up_stderr=\$/\1/`.
- [ ] 1.3 Keep `:625` (`seen` failure diagnostic) unchanged per CTO ruling T2 so failure evidence stays within `emit()`'s 240-char cap (`:257`).

## Phase 2: Test Suite Updates (`scripts/jump-flip-preflight.test.sh`)

All new fixtures MUST be written through `fx "$A/jobs/..."` (never raw `>` redirects, `rm`, `cp`, or `mv`) to preserve `plugins/soleur/test/fixture-relative-assert.baseline.txt` (`8` / `29`). Do not add new `10.0.1.10` or double-quoted `"web-1"` literals (`apps/web-platform/infra/web-hosts-generic.test.sh`).

- [ ] 2.1 Update base fixtures at `:355` (`base_jb1_dispatch`), `:388` (`base_post_flip`, cloned to `post-flip-after`), and `:606` (U3 `bridge-run` fallback) to emit `kex=sntrup761x25519-sha512@openssh.com` strictly before `jump_up_stderr=`.
- [ ] 2.2 Under `=== review rows: the jump_up read ===` (`:1068+`), add positive & compatibility rows:
  - [ ] 2.2.1 Legacy pre-#13965 compatibility without `kex=` across `jb1-dispatch`, `post-flip`, and `post-flip-after` (using distinct timestamp `2026-12-10T10:15:00.0000000Z` and verifying `evid during_read` cites `at 2026-12-10T10:15:00Z` and `uf_d` / `uf_a_after` return `ok`).
  - [ ] 2.2.2 Bare `kex=mlkem768x25519-sha256` and `kex=unknown` in `jb1-dispatch` and `post-flip`.
  - [ ] 2.2.3 Multi-attempt retry (`attempt=1..2` failed with `kex=unknown`, `attempt=3` `reason=ok` with `kex=sntrup761x25519-sha512@openssh.com` at `10:21:00Z`) verifying `ok` and `at 2026-12-10T10:21:00Z`.
  - [ ] 2.2.4 Same-holder two `reason=ok` lines (legacy at `10:15:00Z` + `kex=sntrup761x25519-sha512@openssh.com` at `10:20:00Z`) verifying `ok` and `tail -n 1` timestamp `2026-12-10T10:20:00Z`.
  - [ ] 2.2.5 CRLF (`\r\n`) job log lines via ANSI-C `$'...\r'` for both non-empty `jump_up_stderr=x\r` and empty `jump_up_stderr=\r`.
- [ ] 2.3 Add `:621`-only drift rows: multi-line `post-flip` logs with valid `10:15:00Z` `reason=ok` line followed by a `10:25:00Z` line with (a) `kex=foo=bar`, (b) missing `jump_up_stderr=`, and (c) indented `  HEAD_MSG: ...`, asserting `during_read` is `ok` AND `evid during_read` cites `at 2026-12-10T10:15:00Z` (not `10:25:00Z`).
- [ ] 2.4 Add negative / forgery-fence / mutation-catching rows (using a compact loop for malformed `kex=` cases and ANSI-C `$'...'` quoting for raw bytes):
  - [ ] 2.4.1 Single wrong holder with `kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x` (`bad`).
  - [ ] 2.4.2 Mixed holders across formats (`bastion` with `kex=` + `web-1` legacy, and `bastion` legacy + `web-1` with `kex=` -> `bad`).
  - [ ] 2.4.3 Malformed `kex=` tokens: empty `kex= `, space `kex=foo bar`, `kex=foo=bar`, `kex=@openssh.com`, `kex=a@b@c`, raw ANSI ESC `$'...kex=foo\x1bbar jump_up_stderr=x'`, raw non-ASCII `$'...kex=foo\xc3\xa9bar jump_up_stderr=x'`, pre-stderr CR `$'...kex=unknown\r jump_up_stderr=x'`, duplicate `kex=unknown kex=sntrup761x25519-sha512@openssh.com`, extra token `kex=unknown extra=1`, missing `jump_up_stderr=` with `kex=`, unanchored indented `  HEAD_MSG: jump_up ... kex=...` -> all `bad`.
  - [ ] 2.4.4 Stderr forgery fence: forged `jump_up ... reason=ok holder=bastion kex=unknown jump_up_stderr=x` inside `jump_up_stderr=` of `reason=hostkey_mismatch` -> `bad`; forged `holder=web-1` inside `jump_up_stderr=` of valid `reason=ok holder=bastion kex=unknown` -> `ok` for `bastion`.
- [ ] 2.5 Raise `MIN_CASES` at `scripts/jump-flip-preflight.test.sh:1227` (plain integer literal directly above `if [[ "$cases" -lt "$MIN_CASES" ]]`) to the exact new assertion count.

## Phase 3: Verification

- [ ] 3.1 Run `bash -n scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh` and `shellcheck scripts/jump-flip-preflight.sh scripts/jump-flip-preflight.test.sh`.
- [ ] 3.2 Run `bash scripts/jump-flip-preflight.test.sh` and confirm `jump-flip-preflight: PASS` with `$cases == $MIN_CASES`.
- [ ] 3.3 Run ratchet guards: `bash scripts/guard-vacuity-floor.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, and `bash apps/web-platform/infra/web-hosts-generic.test.sh`.
- [ ] 3.4 Verify `git diff --stat` touches only `scripts/jump-flip-preflight.sh`, `scripts/jump-flip-preflight.test.sh`, and this feature's planning/KB artifacts (no `.github/workflows/`, no `apps/web-platform/infra/`).
