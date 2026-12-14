# Tasks: Optimize `debug-probe-residue.test.sh` via Two-Stage DEBUG Prefilter (`#13882`)

- **Branch:** `feat-one-shot-13882-debug-probe-prefilter`
- **Issue:** `#13882` (ship with `Ref #13882`; auto-closed by follow-through sweeper)
- **Plan:** `knowledge-base/project/plans/2026-12-13-ci-debug-probe-residue-prefilter-plan.md`
- **Decision Ledger:** `knowledge-base/project/specs/feat-one-shot-13882-debug-probe-prefilter/decision-challenges.md`

## Phase 1: Optimize `plugins/soleur/test/debug-probe-residue.test.sh`

- [x] **1.1** Update header comments (`ASSEMBLY`, `ANTI-VACUITY`) and add `P1_PREFILTER='[DEBUG-'`, `P2_PREFILTER='DEBUG'`, `CHUNK_SIZE="${CHUNK_SIZE:-500}"` plus a superset-invariant comment beside `P1_RE`/`P2_RE` in `plugins/soleur/test/debug-probe-residue.test.sh` (ensuring zero literal `[DEBUG-<hex4>]` or emit-form `SOLEUR_*DEBUG` text in code or comments).
- [x] **1.2** Refactor `scan()` to two-stage `LC_ALL=C` execution:
  - [x] **1.2.1** Stage 1 fixed-string candidate discovery (`LC_ALL=C git grep --no-color -z -F "$pre_flags" -e "$pre_lit" -- . "$EXCLUDE"` — no `-I`) with `local pre_fd="" pre_pid="" pre_rc=0`, `exec {pre_fd}< <(...)`, `pre_pid=$!`, `mapfile -d '' -t candidates <&"$pre_fd"`, `exec {pre_fd}<&-`, `wait "$pre_pid" || pre_rc=$?`, fail-closed on `pre_rc -gt 1` (`[FATAL] ... git grep exited <rc>` + `exit 2`) and `pre_rc -eq 0 && ${#candidates[@]} -eq 0` (`exit 2`).
  - [x] **1.2.2** Stage 2 bounded-chunk regex pass (`CHUNK_SIZE`, resetting `chunk_rc=0` per iteration, `LC_ALL=C git --literal-pathspecs grep --no-color "$flags" -e "$re" -- "${chunk[@]}"` — no `-I`), accumulating non-empty `$chunk_hits` without blank lines (`hits="${hits:+${hits}$'\n'}${chunk_hits}"`), returning `1` immediately when `$hits` is empty, and applying `LC_ALL=C grep -vE "$lx"` with fail-closed `grep_rc -gt 1 -> exit 2` for Predicate 2.
- [x] **1.3** Update Row 1 (`-li "$P1_PREFILTER" -liE "$P1_RE"`) and Row 2 (`-l "$P2_PREFILTER" -nE "$P2_RE" "$P2_LINE_EXCLUDE"`).
- [x] **1.4** Refactor `ctrl_hits()` to route through `scan()` directly with newline-delimited sorted output (no `tr '\n' ' '`), fail-closed `scan_rc > 1 -> exit 2`, and P2-only `:[0-9]+:.*$` stripping (preserving `:`-bearing P1 paths and `Binary file <path> matches`).
- [x] **1.5** Stage phased synthesized fixtures in `CTRL_ROOT` (all `git -C "$CTRL_ROOT"` writes and redirections inline against `"$CTRL_ROOT"`):
  - [x] **1.5.1** Phase A commit: 11 P2 positives + `p-tag.ts` + `p-tag-lower.ts` + permanent negatives (`n-env-read.ts`, `knowledge-base/notes/n-quoted-tag.md`, `z-noncanonical-debug.ts` containing bare `DEBUG` and `[DEBUG-xyz]`) -> verify Rows 4 & 5.
  - [x] **1.5.2** Phase B commit: `p-nul-p1.ts` (line-1 `\0` + line-2 lowercase tag), `p-nul-p2.sh` (line-1 `\0` + line-2 assembled emit), `p-diffattr.ts`, `.gitattributes` (`p-diffattr.ts -diff`) -> add Row 6 (ADR-230 NUL-byte & `-diff` parity).
  - [x] **1.5.3** Phase C commit: `:(top)p-meta.ts`, `p-glob[1].ts`, `-p-dash.ts`, `p-space name.ts`, set local `git -C "$CTRL_ROOT" config color.ui always` -> add Row 7 (metacharacter paths + `n-env-read.ts` exclusion under `color.ui=always`), then unset `color.ui`.
  - [x] **1.5.4** Add Row 8 (Stage 1 `--not-a-real-flag` error: assert `rc -eq 2` AND stderr matches `git grep exited (129|[2-9]|[1-9][0-9]+)`).
  - [x] **1.5.5** Add Row 9 (Stage 2 `CHUNK_SIZE=4` subshell parity with `z-noncanonical-debug.ts` sorting last).
  - [x] **1.5.6** Update Row 10 cleanup to `git --literal-pathspecs -C "$CTRL_ROOT" rm -q -f -- "${POSITIVE_FILES[@]}"`, commit, and assert `rc 1/1` with `n-env-read.ts`, `knowledge-base/notes/n-quoted-tag.md`, and `z-noncanonical-debug.ts` tracked.
- [x] **1.6** Bump `MIN_CASES=10` directly above its standalone multi-line `if`, preserving `[FATAL] accounting` (unquoted `$((pass + fail))`) immediately before `MIN_CASES`, and run `bash plugins/soleur/test/debug-probe-residue.test.sh` (verify 10/10 pass and record informational local timing & candidate counts).

## Phase 2: Post-Merge 5-Run `merge_group` Follow-Through Probe & Registration

- [x] **2.1** Create `scripts/followthroughs/debug-probe-residue-budget-13882.sh` (`chmod +x`):
  - [x] **2.1.1** `set -uo pipefail` immediately followed by Rule A xtrace refusal (`exit 78` when `GH_TOKEN`/`GITHUB_TOKEN`/`GH_ENTERPRISE_TOKEN` set, `PROLOGUE_MAX_CMDS = 0`) and `RETIREMENT:` header enumerating all 5 sites + `git grep debug-probe-residue-budget` re-census.
  - [x] **2.1.2** Env/tool guards (no `${VAR:?}`/`${VAR?}`), strict ISO-8601 UTC + `iso_epoch` validation on `SOLEUR_FT_EARLIEST`, and PR `#14120` merge-gate (`gh api "repos/$REPO/pulls/14120"`, `exit 2` open, `exit 3` closed-unmerged, `EFFECTIVE_CUTOFF = max(CUTOFF_EPOCH, MERGED_AT_EPOCH)`).
  - [x] **2.1.3** Guarded `WORK="$(mktemp -d)"` (`case "$WORK" in /?*)`) + `EXIT` trap, best-effort preferred-leg lookup from `scripts/suite-shard-legs.tsv` (`suite-timings-scripts-$((k - 1))`), `merge_group` runs fetch (`per_page=100`, URL params only), paginated artifact listing without `--jq` sorted preferred-leg-first, and live 3-column `suite-timings.tsv` Python parser (`tmp_delta=` accepted; docs-only/partial/`skip=*`/`FAIL`/`KILLED`/`TRIPWIRE` skipped as non-qualifying; missing `suite-timings.tsv`/corrupt zip/API error -> `exit 3`; `< 5` runs -> `exit 2`; any run `> 10000 ms` -> `exit 1`; all 5 `<= 10000 ms` -> `exit 0`).
- [x] **2.2** Create `scripts/followthroughs/debug-probe-residue-budget-13882.test.sh` (`chmod +x`):
  - [x] **2.2.1** Invoke probe under `trap '' PIPE`, stub only `gh` (stdin-draining on error arms), write all fixtures directly under `"$FIXTURE_DIR/..."` (no `> "$out"` on positional `$1`), include 3-column `\ttmp_delta=0` PASS rows, and include ADR-193 self-test + `[FATAL] accounting` (unquoted `$((pass + fail))`) + `MIN_CASES` directly above standalone multi-line `if`.
  - [x] **2.2.2** Cover all Guard 2 scenarios: PASS boundary + 5-download preferred-leg `calls.log` check, FAIL `10001 ms` spike, PR open (`rc 2`), PR closed-unmerged (`rc 3`), pre-merge run ignored (`rc 2`), `< 5` runs / docs-only / partial-leg / `skip=` / `FAIL` row (`rc 2`), multi-leg fallback (`suite-timings-scripts-11` -> `rc 0`), invalid/unset `SOLEUR_FT_EARLIEST` (`now`, `2026-02-31T00:00:00Z`) & unset `GH_TOKEN` (`rc 2`), API/zip/missing-tsv errors (`rc 3`), and xtrace refusal (`rc 78` with zero token leak across `GH_TOKEN`/`GITHUB_TOKEN`/`GH_ENTERPRISE_TOKEN`).
- [x] **2.3** Register `run_suite "scripts/followthroughs/debug-probe-residue-budget-13882" bash scripts/followthroughs/debug-probe-residue-budget-13882.test.sh` in `scripts/test-all.sh` immediately above `scripts/lint-cve-safe-status-live`.
- [x] **2.4** Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` and verify `git diff scripts/suite-durations.tsv scripts/suite-shard-legs.tsv` adds ONLY the new probe suite row while leaving `plugins/soleur/test/debug-probe-residue.test.sh<tab>9449<tab>measured` byte-identical.

## Phase 3: Verification Gates, Tracker Enrollment & Live Dry-Run

- [x] **3.1** Run targeted guard & lint suites locally:
  - `bash plugins/soleur/test/debug-probe-residue.test.sh`
  - `bash scripts/followthroughs/debug-probe-residue-budget-13882.test.sh`
  - `bash scripts/lint-followthrough-varq-ban.sh`
  - `python3 scripts/lint-shell-trace-credential-refusal.py`
  - `bash scripts/test-all-fast-tier-budget.test.sh`
  - `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash .claude/hooks/grep-q-pipe-guard.test.sh`
  - `python3 scripts/lint-shell-capture-exit.py`
  - `python3 scripts/lint-trap-tempfile-ownership.py`
  - `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`
  - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
  - `bash plugins/soleur/test/fixture-env-adoption.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
- [x] **3.2** Run the affected gate (`bash scripts/test-all.sh --affected`) / targeted guards + ratchet lane and verify CI's required `test` check on the pushed head.
- [x] **3.3** Enroll `#13882` with label `follow-through` and column-0 unfenced directive (`script=scripts/followthroughs/debug-probe-residue-budget-13882.sh`, `earliest=<PR-ready-UTC-ISO8601>`, `secrets=GH_TOKEN`), then push branch and run `gh workflow run scheduled-followthrough-sweeper.yml --ref feat-one-shot-13882-debug-probe-prefilter -f dry_run=true` confirming deterministic `exit=2` (`NOT YET: PR #14120 not yet merged`).
- [x] **3.4** Ensure PR `#14120` body uses `Ref #13882` (NOT `Closes #13882`) and cites `#11556` / `#13608` / `#13849` without `Ref #` / `Tracks #` prefixes so `.claude/hooks/ship-soak-followthrough-gate.sh` passes cleanly.
