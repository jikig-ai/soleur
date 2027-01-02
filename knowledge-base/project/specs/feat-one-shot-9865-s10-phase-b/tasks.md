# Tasks: Stage-0 Spike S10 Phase-B Uncontended Live Verification and Closure (`#9865`)

- **Branch:** `feat-one-shot-9865-s10-phase-b`
- **Plan:** `knowledge-base/project/plans/2027-01-02-chore-s10-phase-b-uncontended-verification-plan.md`
- **Issue:** `#9865` (Epic `#9842`, Tracking ADR `#9854` OPEN, `ADR-355` `status: proposed`)

## Phase 1: Pre-Flight & Uncontended Live Execution (`$0.00`)

- [x] 1.1 Verify worktree CWD equals `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-9865-s10-phase-b`, pinned `runsc` + `gvisor-bin/gvisor_sentry` exist under `/home/jean/.cache/soleur/runsc-release-20261226.0/`, `/var/tmp` is `ext4` (`0xef53`), `apps/web-platform/node_modules/.bin/{tsx,vitest}` and native `claude` ELFs (`2.1.354` & `2.1.358`) exist, and `git status --short` has zero non-allowlisted files (zero files under `knowledge-base/project/learnings/`).
- [x] 1.2 Run offline S10 Vitest once to verify `4/4` files pass and warm V8/module caches: `cd apps/web-platform && ./node_modules/.bin/vitest run test/s10-session-resume-spike/`; after Vitest settles, confirm `1-min loadavg < 8.0` (prefer `< 6.0` headroom; up to 3 bounded checks spaced via `schedule`, never bash `sleep`).
- [x] 1.3 Run the non-zero-safe live capture in one shell invocation (`BENCH_DIR="$(mktemp -d /var/tmp/s10-bench-ext4.XXXXXXXX)" && chmod 0700 "$BENCH_DIR"`, `OUT_DIR="$(mktemp -d /tmp/s10-uncontended.XXXXXXXX)"`, `run-s10-live.ts --runsc /home/jean/.cache/soleur/runsc-release-20261226.0/runsc --bench-dir "$BENCH_DIR" --run-id s10-local-ext4-uncontended --out "$OUT_JSON"`, `>= 300 s` timeout), printing `BENCH_DIR`, `OUT_DIR`, `OUT_JSON`, `START_LOADAVG`, `END_LOADAVG`, `EXIT_CODE`, full stderr marker, `sha256sum "$OUT_JSON"`, guarded `jq` summary, and `BENCH_DIR_REMAINING`.
  - [x] 1.3.1 Hard-stop on `EXIT_CODE=2` or `EXIT_CODE=3` (after capturing `$STDERR_LOG`, clean `$OUT_DIR` and `rmdir "$BENCH_DIR"` only if `BENCH_DIR_REMAINING=0`).
  - [x] 1.3.2 Apply the outcome-blind Mid-Run Contention Guard: accept `7/7 PASS` (`EXIT_CODE=0`) honestly; if not `7/7 PASS` AND (`END_LOADAVG` 1-min `>= 8.0` OR `hostLoadAvgBefore >= 8.0` OR `hostLoadAvgAfter >= 8.0`), record invalidated-attempt metadata for append-only logging, clean `$OUT_DIR` and empty `$BENCH_DIR`, and perform at most 1 bounded retry once `1-min loadavg < 8.0`.

## Phase 2: Outcome Triage & Conditional CTO Ruling `T7` Gate

- [x] 2.1 Verify Phase-2 entry assertions: `EXIT_CODE` (`0` vs `1`), `[[ -s "<printed-OUT_JSON>" ]]`, `sha256sum "<printed-OUT_JSON>"` === `S10_CONFORMANCE_SHA256`, absence of `JQ_PARSE_FAILED`, and `BENCH_DIR_REMAINING=0`.
- [x] 2.2 Extract full `S10-1`–`S10-7` measurements from `"<printed-OUT_JSON>"` via `jq` and classify deterministically into **Branch A** (`7/7` PASS, `EXIT_CODE=0`), **Branch B** (`6/7`, `S10-3` cold-start-only breach while `S10-1`/`S10-2`/`S10-4`/`S10-5`/`S10-6`/`S10-7`, `matP95 <= 750 ms`, and both `loadTimeout` checks pass under `< 8.0` loadavg), or **Branch C** (any other uncontended failure).
- [x] 2.3 If **Branch B** or **Branch C**, spawn `soleur:engineering:cto` (`Rule on this technical question. Do NOT use AskUserQuestion.`) with verbatim `s10.resume.v1` JSON metrics and caveats; append binding **CTO Ruling `T7`** directly inside `## Decision Classes` of `knowledge-base/project/specs/feat-one-shot-9865-s10-phase-b/decision-challenges.md` (no blank line before it, Class `technical`, `Ruled by CTO agent, 2027-01-02: ...`, zero unescaped inner `|`).
- [x] 2.4 Confirm `apps/web-platform/test/s10-session-resume-spike/s10-evaluator.ts` (`S10_THRESHOLDS`) remains 100% unmodified (`git diff -- apps/web-platform/test/s10-session-resume-spike/s10-evaluator.ts` is empty).

## Phase 3: Append-Only Documentation Updates & Read-Back Cleanup

- [x] 3.1 Update `knowledge-base/project/s10-session-resume-results.md`:
  - [x] 3.1.1 Update frontmatter `date: 2027-01-02` and `status:` (keep `spend_usd: 0.00`), preserve Phase-A blockquote verbatim, and append a Phase-B status blockquote below it.
  - [x] 3.1.2 Preserve all 6 existing Phase-A `##` sections (`s10-local-ext4-v3`, `17e32b47...`) verbatim and append `## Phase-B Uncontended Live Verification (Run s10-local-ext4-uncontended)` with `### Phase-B Capture Identity & Execution Environment`, `### Verbatim Phase-B Scoreboard (S10-1–S10-7)` (incl. `tightMarginChecks`, `requires_cpx32_verification`, hardened live checks, and `realSdkCensusFileEdited`), and `### Phase-B Discharge Disposition` (noting supersession of Phase-A pending notes, `#9854`/`#9842` ownership when `requires_cpx32_verification=true`, any invalidated retry attempt, and CTO Ruling `T7` if issued).
- [x] 3.2 Update `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`:
  - [x] 3.2.1 Keep `status: proposed` on line 3 (inside bytes `0..600`, no `^adr:` line), keep locked `S10-1`–`S10-7` criteria table and Phase-A addendum bullet 100% verbatim, and append a Phase-B addendum bullet immediately below the Phase-A addendum.
  - [x] 3.2.2 Update the 5 permitted anchors (`Stage-0 Spike Status Summary` `S10` row — zero CVE-lint banned words and zero `ACTOR_RES` words due to line-350 `S9` adjacency; Threat `T13` row; `Consequences` `Neutral` bullet; `Cost Impacts` first bullet [both `S10 Phase A` mentions + ruling range]; and `NFR Impacts` intro line).
- [x] 3.3 Cross-check every recorded Phase-B metric and 64-hex SHA-256 in both docs against `"<printed-OUT_JSON>"`, then clean `"<printed-OUT_DIR>"` (`rm -rf "<printed-OUT_DIR>"`) and remove empty `"<printed-BENCH_DIR>"` (`rmdir "<printed-BENCH_DIR>"`).

## Phase 4: Verification, Quarantine Audit & Repo Lint Gates

- [x] 4.1 Run offline S10 Vitest suite (`cd apps/web-platform && ./node_modules/.bin/vitest run test/s10-session-resume-spike/`) — `4/4` files PASS.
- [x] 4.2 Run all repo doc/ADR/ship lint and parity gates:
  - `bash scripts/markdown-lint.sh --repo-sweep`
  - `./node_modules/.bin/markdownlint --config .markdownlint.json --ignore-path /dev/null knowledge-base/project/s10-session-resume-results.md`
  - `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`
  - `python3 -I scripts/lint-cve-safe-status.py`
  - `python3 scripts/lint-credential-path-literals.py`
  - `bash scripts/check-adr-ordinals.sh`
  - `bash -o pipefail -c 'bash scripts/kb-drift-walker.sh | jq -e "(.findings | arrays) | [.[] | select(.source_path == \"knowledge-base/project/s10-session-resume-results.md\" or .source_path == \"knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md\")] | length == 0"'` (`~60–120 s` wall-clock; timeout `>= 180 s`)
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `bash "${CLAUDE_PLUGIN_ROOT:-plugins/soleur}/skills/ship/scripts/technical-ruling-gate.sh" --branch`
  - `head -c 600 knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md | grep -qE '^status:[[:space:]]*proposed[[:space:]]*$'`
  - `grep -nF "## Phase-B Uncontended Live Verification (Run s10-local-ext4-uncontended)" knowledge-base/project/s10-session-resume-results.md`
- [x] 4.3 Verify `git diff --name-only origin/main...HEAD` obeys `AC-6` quarantine discipline (`0` prod/shared/infra/legal/C4 edits, `$0.00` spend).
- [x] 4.4 Verify commit messages and PR `#15151` body obey `pre-merge-auto-close-scan.sh` (standalone `Closes #9865` on its own line in PR body iff Branch A `7/7` PASS or Branch B discharged by CTO `T7`, else `Ref #9865`; zero prose close-keywords; keep `#9842`, `#9854`, `#9773`, `#14404`, and `#9853` OPEN); CI's required `test` check on the pushed head gates merge.
