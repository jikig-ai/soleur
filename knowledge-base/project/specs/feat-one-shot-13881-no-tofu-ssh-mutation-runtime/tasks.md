# Tasks: Reduce `tests/scripts/no-tofu-ssh-mutation` Runtime (#13881)

Plan: [2026-12-14-perf-reduce-no-tofu-ssh-mutation-runtime-plan.md](../../plans/2026-12-14-perf-reduce-no-tofu-ssh-mutation-runtime-plan.md)
Decision ledger: [decision-challenges.md](./decision-challenges.md)

## Phase 1: Single-Pass Two-Stage Scanner (`tests/scripts/test-no-tofu-ssh.sh`)

- [ ] 1.1 Add `NO_TOFU_SCANNER` (`auto|rg|git`) fail-closed selector and `_has_ripgrep()` (`env -u RIPGREP_CONFIG_PATH rg --no-config --version` starts with `ripgrep `).
- [ ] 1.2 Split `trap` into `EXIT`, `INT` (`exit 130`), and `TERM` (`exit 143`) while keeping `mktemp -d -t no-tofu-scan.XXXXXX` and byte-identical `assert_fixture_dir()`.
- [ ] 1.3 Launch Guard 7 (`_G7_PID`) first so YAML parsing overlaps Enum + Stage 1 + Stage 2.
- [ ] 1.4 Implement single `python3 -I` universe enumerator launching parallel `git ls-files -z --cached --others --exclude-standard` (non-KB `:(exclude)knowledge-base/**` + scoped KB census `*.tf|*.tftest.hcl|*.tf.json|*.test.sh`), deduplicating raw path bytes, writing exact `g1_scanned`/`g2_dial_scanned`/`g2_census_scanned`/`g2_dial_exist`/`g2_ovr_exist`, and emitting `rg_files.z` filtered by `os.lstat` (`S_ISREG`) + memoized ancestor non-symlink check inside `$ROOT`.
- [ ] 1.5 Implement Stage-1 single foreground `env -u RIPGREP_CONFIG_PATH rg --no-config -a --encoding none -j "$RG_THREADS" -l -0` batch loop (`cd "$ROOT" || exit 2`, `mapfile -u 3 -d '' -t -n 8000 _batch && (( ${#_batch[@]} > 0 ))`, verbatim `P_*` wrapped in `(?i-u:...)` / `(?-u:...)` + `(?-u:--rehearsal""-via)`, no `--no-messages`, fail-closed `exit $_rc` on `_rc >= 2`), sorted via `LC_ALL=C sort -z -u`.
- [ ] 1.6 Pre-truncate all 15 Stage-2 output files, partition sorted candidates in-memory (including `DIAL_EXEMPT` exclusion in G2-ovr and KB census files in `CAND_G2_TF`/`CAND_G2_ROLE`), and run Stage-2 `GIT_LITERAL_PATHSPECS=1 git -C "$ROOT" grep --no-index -I` in 4 parallel groups (preserving 4 separate `DIAL_PATTERNS_{A,W,B,C}` passes).
- [ ] 1.7 Switch `_grep_o_files`, `_show()`, and line `518` to `GIT_LITERAL_PATHSPECS=1` (`--no-index -I` on `_show` and line `518`), lazy-evaluate `_line_of()`, replace `g7_out` `sed`/`grep` forks with pure bash, keep `NO_TOFU_SCANNER=git` fallback verbatim, and verify exact 5 Guard 1 self-hits and byte-identical stdout (`rg` vs `git`).

## Phase 2: Mutation Harness Optimization & Regression Tests (`tests/scripts/test-no-tofu-ssh-mutation.sh`)

- [ ] 2.1 Add `-c core.compression=0 -c core.looseCompression=0` to `git -C "$COPY" add -A`; split `trap` into `EXIT`/`INT`/`TERM`.
- [ ] 2.2 Implement `_plant` (overwrite guard + non-existent ancestor dir tracking), `_plant_symlink`, `_track_edit` (idempotent `$COPY/` normalization), and targeted `_restore()` (`rm -f`, `rmdir`, `GIT_LITERAL_PATHSPECS=1 git -C "$COPY" checkout -q -- "${_MODIFIED_FILES[@]}"`).
- [ ] 2.3 Migrate all 8 direct `printf >`/`mkdir -p` writes (Rows 3, 8, 9, A-pass, 10, H-b, K-pass, G8-3) to `_plant` and wire `_track_edit` into `_mutate_bridge`, `_mutate_line`, and all 22 direct tracked-file mutations/deletes (`G2-TSV-1` `rm -f`, `H-a` dual edit, etc.).
- [ ] 2.4 Add end-of-suite cleanliness assertions (`git -C "$COPY" status --porcelain --untracked-files=all` empty AND `[[ ! -d "$COPY/tests/scripts/lib" ]]`).
- [ ] 2.5 Add CI `rg` non-degradation check (`CI=true`), `PARITY-baseline` (1× `git`), `PARITY-multi-red` (1× `rg` vs 1× `git` across G1, G2 dial+ovr, G8, `[id]` glob, `\xff\xfe` BOM, NUL-after-8KB, KB `.tf` census), `SCAN-invalid` / `SCAN-rg-missing` / `SCAN-auto-fallback` (`ugrep` shim on `$EMPTY`), `SYM-parity` (`SYM-dir`, `SYM-file-hit`, `SYM-dangling`, `SYM-tracked-swap`), and `PERF-longline` (12 doublings + `"${SHKC}=no"`).
- [ ] 2.6 Run timed `bash tests/scripts/test-no-tofu-ssh.sh` and `bash tests/scripts/test-no-tofu-ssh-mutation.sh` locally and verify 0 failures and `< 120 s` local runtime.

## Phase 3: Post-Merge Follow-Through Probe & Manifest Registration

- [ ] 3.1 Create `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh` (`chmod +x`, `set -uo pipefail`, Rule A xtrace refusal `exit 78`, `$ROOT/scripts/suite-durations.tsv` + `$ROOT/scripts/suite-shard-legs.tsv`, PR `#14184` merge gate, non-expired `merge_group` zip sweep, exact doubled-sum median `<= 180000` & `max < 300000`, strict `suite-durations.tsv` `exit 3`/`exit 5`/`exit 0`, 5-site + 14-day label-sweep `RETIREMENT:` header).
- [ ] 3.2 Create `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.test.sh` (`chmod +x`, `set -uo pipefail`, staged fixture copy under `env -i`, `trap '' PIPE`, all 6 exit codes `0/1/2/3/5/78`, ADR-193 self-test, conservation check, flush `MIN_CASES`, zero `.sh` target literals).
- [ ] 3.3 Register `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881` in `scripts/test-all.sh` strictly BEFORE `scripts/lint-cve-safe-status-live` and run `python3 scripts/regenerate-shard-manifest.py --incremental --write` (verifying `tests/scripts/no-tofu-ssh-mutation` stays byte-identical at `337702	measured`).
- [ ] 3.4 Enroll the `follow-through` label and column-0 `<!-- soleur:followthrough script=scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh earliest=<UTC> secrets=GH_TOKEN -->` directive in `#13881`'s **issue body** (use `Ref #13881` in PR body, NOT `Closes #13881`).

## Phase 4: Verification & Ratchet Gate Sweep

- [ ] 4.1 Verify byte-identical stdout diff between `NO_TOFU_SCANNER=rg` and `NO_TOFU_SCANNER=git` on `tests/scripts/test-no-tofu-ssh.sh`.
- [ ] 4.2 Run `bash tests/scripts/test-no-tofu-ssh-mutation.sh` and `bash scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.test.sh`.
- [ ] 4.3 Run all 16 coupled linters, ratchets, and shard suites listed in plan AC5 (`lint-trap-tempfile-ownership`, `lint-shell-capture-exit`, `lint-shell-trace-credential-refusal`, `lint-followthrough-varq-ban`, `followthrough-exec-bit`, `guard-vacuity-floor`, `lint-orphan-test-suites`, `battery-tag-authorship`, `scripts-shard-manifest`, `scripts-shard-totality`, `test-all-corpus-weight-budget`, `test-all-fast-tier-budget`, `workflow-consumer-suites`, `test-affected-kb-consumers`, `fixture-relative-assert`, `fixture-dir-operand-assert`).
- [ ] 4.4 Run the affected-path gate (`scripts/test-all.sh --affected`) and verify CI's required `test` check on the pushed head.
