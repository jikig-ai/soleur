# Session State

run_health_dir: .soleur/runs/feat-one-shot-12717-mutation-applicability-20261201T210343Z
cto_spawns=1

## Review-resolution checkpoint (2026-12-01, post-panel)

Panel SHA was `29b22bc61d4d49ff66195d2785bb7c5f8d4f0929`; review agents reported in `/var/tmp/review-13314-*.md`.
Cross-seat findings converged on three substantive corrections now being implemented inline before push:

1. **Non-PR candidate control (P1, security/architecture/git-history + simplicity P3):** `.github/workflows/ci.yml` non-PR arm has been changed locally from executing the checked-out candidate classifier to literal `RUN_BATTERY=true`. `plugins/soleur/test/ci-webplat-mutations-skip.test.sh` now pins that no candidate classifier invocation exists in the detect step. `plugins/soleur/test/ci-classify-step-exec.test.sh` was extended locally to execute the real extracted webplat detect step; its `nonpr` mode plants a candidate classifier that always emits `false` and requires merge_group still emits `run_battery=true`. Latest executed-harness result before the later diff-endpoint change was 63/63.
2. **Merge-base endpoint (P3, git-history):** local ci.yml now uses `PR_HEAD_SHA` (`github.event.pull_request.head.sha`) in `git diff --raw ... origin/${GITHUB_BASE_REF}...$PR_HEAD_SHA`, validates the object with `git cat-file -e`, and reports `pr_head_resolves` in fallback diagnostics. Tests were updated accordingly; static guard was green at 58/58 immediately after this edit, and the executed harness rerun was started in `/tmp/classify-exec.out`.
3. **Markdown subject reach (P2, security/architecture/pattern):** local `apps/web-platform/test/approval-guard1-mutation.test.sh` no longer symlinks live repository `knowledge-base` into its sandbox; comment now states this is deliberate isolation and future live-KB-dependent judges must fail control until the proof is revisited. A control+one-mutant run was started as shell `77932e`, output `/tmp/approval-control.out`, rc file `/tmp/approval-control.rc`. If green, use it as evidence that current judges do not need live KB. Remaining docs must stop claiming the broader false negative and instead state the structural isolation proof.

Other review dispositions still pending:
- ready_for_review P3: likely amend full-run wording to mean full modulo proven content-based skips (do not force full unless CTO says otherwise).
- duplicated classifier fixtures simplicity P2: likely retain some positive/negative consumer coverage but consider trimming redundant fixtures; not yet decided.
- test-design P2s: strengthen ci-webplat static wiring with structural YAML matrix assertions, direct `id: detect`/output-order assertions, and an assertion floor; harness extension already addresses its P1.
- plan documentation drift: fix stale APPLICABLE/unknown-event wording and wrong ADR path.
- CTO subagent `b11120ab` was spawned for binding rulings on candidate control, KB isolation, and ready_for_review; still running at checkpoint. Incorporate its ruling before committing if it completes.
- Remaining panel reports still absent at checkpoint: performance, code-quality, structural-enumeration, plus any late seats. Do not synthesize review until all report artifacts/seats are accounted for.

Current dirty files at checkpoint: `.github/workflows/ci.yml`, `plugins/soleur/test/ci-webplat-mutations-skip.test.sh`, `plugins/soleur/test/ci-classify-step-exec.test.sh`, `apps/web-platform/test/approval-guard1-mutation.test.sh`, and this session-state file. Nothing from the fix round has been committed or pushed yet.


## Review synthesis ledger and fix-round checkpoint (2026-12-01)

Panel reports are now all accounted for in `/var/tmp/review-13314-*.md`: architecture, security, shellcheck, simplicity, test-design, git-history, pattern, performance, code-quality, structural-enumeration.

Dedup ledger (raw findings -> canonical defects):

| canonical defect | reporting seat(s) | disposition |
|---|---|---|
| non-PR verdict could execute candidate-controlled classifier | architecture, security, git-history, simplicity | fixed: non-PR arm constant-folds true; executed harness includes malicious merge_group classifier emitting false |
| markdown-reach proof contradicted by live KB symlink / not consumer-proven | architecture, security, pattern | fixed: live symlink removed; structural refusal added; mechanical import/reach census added; docs rewritten as consumer-specific proof |
| real detect-step dataflow unexecuted, universal false mutant survived | test-design | fixed: `ci-classify-step-exec.test.sh` extracts and executes the real webplat detect step |
| static wiring pins too weak | test-design, structural-enumeration | fixed: exact YAML matrix, post-detect step sweep, ordering, `id: detect`, validation-before-output, action-independence pins |
| wrong diff endpoint recounted base-ref arc rows | git-history | fixed: validated `pull_request.head.sha` endpoint plus fallback diagnostics |
| ready/full semantics conflicted with append-only ADR wording | architecture/pattern/docs findings | fixed: ADR-276 amendment, ci.yml comments, draft-light/ship/verdict/runbook/ledger/plan semantics aligned |
| approval split economics overstated; oracle overlap/diagrams caveat missing | performance | fixed in plan/runbook: approval was not critical in the sample; #13318 must reprove same-run benefit; diagrams carve-out reconciled with mutation isolation |
| duplicated classifier grammar fixtures | simplicity | fixed by trimming this consumer guard to polarity smoke rows; exhaustive grammar remains in `ci-shard-totality-skip.test.sh` |
| missing affected-path/KB-consumer registration | structural-enumeration | fixed: declared affected edges plus baseline row for synthetic fixture scan hits |
| fetch-depth and remaining row-shape hardening | structural-enumeration | partly already covered in sibling exhaustive suite; fetch-depth pin being added; workflow_run/release/workflow_call share the same case arm and are accepted as low-risk unpinned duplication |
| shellcheck SC2329 in approval harness | shellcheck/manual scan | fixed with a targeted disable because cleanup is invoked indirectly by trap; pre-existing info rows in unrelated draft-light test are documented pre-existing and not introduced by this range |

Focused evidence so far: `ci-webplat-mutations-skip.test.sh` 57/57; `ci-classify-step-exec.test.sh` 63/63 including malicious non-PR candidate-classifier control; `ci-shard-totality-skip.test.sh` 113/113; `ci-test-aggregator-diagnosis.test.sh` 152/152; `ci-push-dedupe.test.sh` 226/226. `test/cc-github-push.test.ts` passes isolated in the no-live-KB app copy (182/182), showing the earlier two failures were timing/contention rather than KB removal. The sequential no-live-KB control pass completed green: all 43 mutation target files exited 0 with no failures (`/tmp/kb-isolated-control-results.tsv`). A representative manual mutation (`G1-RV3`, deleting the `approved -> rejected` edge in `server/approval/service.ts`) was then killed in the same no-live-KB copy: `test/approval/service.test.ts` failed exactly on the missing edge (1 failed, 28 passed; `/tmp/kb-isolated-mutant.out`). This is control+mutant evidence for the structural isolation proof, not merely a static claim.

Nothing from this fix round has been committed or pushed yet.
## 2026-12-01 second review-fix checkpoint

Second fix round landed and pushed through `01236b2292469aa7fbd235bab55fe951a680272d`:

- `a65c5e2f1b fix(ci): harden mutation applicability proof`
- `01236b2292 test(ci): pin mutation fallback branches exactly`

Focused green evidence after those commits: `ci-webplat-mutations-skip.test.sh` 57/57; `ci-classify-step-exec.test.sh` 63/63; `ci-shard-totality-skip.test.sh` 113/113; `test-affected-derive.test.sh` 139/139; YAML parse, Python compile, and `git diff --check` green. The KB-consumer and print-selection suites were observed hanging under host contention and must be rerun deliberately before QA signoff.

The second round implemented: generic root-`*.md` and indirect `knowledge-base` census tokens; fail-closed unresolved local imports; census positive/negative self-tests; harness markdown copy/read scanning; post-population direct markdown/KB refusal in all three batteries; `apps/web-platform/` affected edge; exact invalid-output `exit 1` pin; exact action regex repair; branch-aware PR fallback/non-PR constant-fold assertions; assertion floors corrected to 57/63; docs corrected to full-equivalence rather than overbroad every-heavy-family scheduling. Issue #13318 body was verified to include critical-path proof, duplicated setup/control cost, duration-aware balancing, runner-concurrency cost, and go/no-go wording.

Known residual review risk before ready: PR-head fixture still does not distinguish synthetic `HEAD` from `PR_HEAD_SHA` (P3); census adjudicates broad fixture files lexically and is not a formal proof; no full mutation battery rerun after adding post-population checks (syntax-only). A targeted census re-review seat (`663ea2b5`) was still running when this checkpoint was written. Do not mark PR ready until that seat is dispositioned, KB-consumer/print-selection evidence is green, and QA confirms no unresolved P1/P2.


## 2026-12-01 targeted census re-review — OPEN blocker

Targeted re-review of `a65c5e2f1b` found no P1 in the detect wiring but five open P2 proof defects. Do not mark PR #13314 ready until these are fixed or explicitly re-ruled:

1. Live `plugins/` symlinks in all three mutation sandboxes still create a realpath portal back to checkout markdown (`plugins/../knowledge-base`, root markdown). Post-population direct-entry checks do not close that portal. Remedy suggested: copy the narrow plugin test-lib subset or otherwise construct sandbox-local plugin trees / realpath escape proof.
2. Census remains incomplete: prefixed root markdown spellings such as `./README.md` can be missed; direct channels omit open/copy/symlink/child-process argv forms; runtime import mechanisms such as `vi.importActual` and non-literal dynamic imports are not closed.
3. Whole-file adjudications for `build-allowed-tools-census.test.ts` and `cron-safe-commit.test.ts` suppress exactly the highest-risk markdown/git-shaped judge files rather than proving fixture roots.
4. Affected edges still omit `plugins/soleur/test/lib/` runtime dependencies used by vitest global setup and mutation judges.
5. Static guard only positively pins isolation refusal in approval, not destroy/home; harness scanner is same-line only and misses multiline/indirect copies.

Resume first by fixing these five, then rerun focused guards plus `test-affected-kb-consumers`/print-selection evidence, then perform review synthesis/QA. PR head when this was recorded: `9edbcdb308`.

## 2026-12-02 third census-proof fix checkpoint (pre-commit)

The five targeted census re-review blockers are implemented locally:

1. Sandbox realpath portals: all three batteries now allocate their sandbox beside the checkout on the same filesystem, hardlink-copy `node_modules` with `cp -al` rather than linking it, copy the narrow plugin `test/lib` plus `skills`/`agents`/`commands` trees, drop dependency cache directories, and fail setup if any sandbox symlink resolves outside the sandbox root. A local probe copied the current dependency tree and validated all 79 internal symlinks as contained. The documentation now states the precise boundary: this is path hygiene, not OS confinement; absolute host paths remain possible and are excluded by the mechanical census.
2. Census reach: the census now strips comments with string/template/regex awareness, follows `vi.importActual`/`vi.mock` runtime edges, fails closed on nonliteral dynamic imports (including template-expression hiding), recognizes slash-prefixed root markdown, and scans open/copy/`cp`/symlink/readlink plus standard child-process invocation forms.
3. Broad file exemptions are gone. `build-allowed-tools-census` is admitted only through its exact mkdtemp positive-control shape or its copied-plugin census shape with the non-vacuous `files.length` runtime floor; `cron-safe-commit` is admitted only through exact fixture-root construction plus line-local `f.repo`/`other`/`elsewhere` operation shapes. Positive and negative self-tests pin both shape families.
4. Harness scanning now joins backslash continuations, detects whole-repository copies, indirect markdown/root variables, checkout-backed symlinks, and multiline copies. The static guard positively pins the same controls in approval, destroy, and home rather than approval alone; assertion count is now 77.
5. The pre-existing `apps/web-platform/` and `plugins/soleur/test/lib/` affected edges are retained; the affected-edge comment was updated to the three-battery isolation contract.

Focused verification completed locally before commit: `ci-webplat-mutations-skip.test.sh` 77/77; `ci-classify-step-exec.test.sh` 63/63; `ci-shard-totality-skip.test.sh` 113/113; Python census green (`targets=43 reachable_files=412`); YAML parse green; `git diff --check` green. No full mutation battery was run in this round. Remaining pre-ready evidence is unchanged: rerun the hanging KB-consumer/print-selection suites deliberately, disposition any reviewer response to this third round, and obtain QA confirmation that no P1/P2 remains.

## 2026-12-02 fourth census-proof fix checkpoint

Fourth fix round after the strict census re-review and hardlink review:

- `c55d639f6f` closed extension-generic runtime markdown discovery, operation-first fixture adjudication, import=require/nonliteral runtime-loader/createRequire gaps, and hardlink setup stderr diagnosis.
- `7d4ae3ca02` added a real byte-copy fallback when `cp -al` is unavailable, resolving the portability hard-fail without reintroducing symlink portals. Destroy control `C01-drop-short-f` and home always-on validation were green after the copy-path change.
- `9e6debd297` closed the remaining concrete census channels: glob/fast-glob/import.meta.glob fail closed; bare side-effect imports are followed; quoted concatenated specifiers fail closed; whole-repository shell copies through trailing slash/dot, `$APP/..`, loops, globs, and multiline forms fail closed; composite/multiline direct reads cannot be laundered through fixture/predicate adjudications; indirect absolute or parent-traversal markdown literals fail closed even before use. The approval harness comment was corrected for the byte-copy fallback.
- Uncommitted at this checkpoint: glob re-export positive control, targeted shellcheck dispositions for the intentional cleanup-trap/TESTS word-splitting rows, and this state/ruling bookkeeping.

Review-scan receipt after the fourth-round edits before targeted shellcheck dispositions: `SOLEUR_REVIEW_SCAN_GATE ok engine=mixed files=10 rules=324 findings=44 scanned=9 unscannable=0`. Two findings were in the edited mutation harnesses and are now dispositioned inline with narrow shellcheck directives; the remaining 42 are pre-existing `scripts/ci-draft-light.test.sh` SC2015/SC2016 rows outside this PR's introduced logic and are dispositioned as pre-existing-unrelated, not silently ignored.

Focused evidence green after the fourth round: census `targets=43 reachable_files=412`; `ci-webplat-mutations-skip.test.sh` 77/77; `ci-classify-step-exec.test.sh` 63/63; `ci-shard-totality-skip.test.sh` 113/113; `test-affected-derive.test.sh` 139/139; `test-affected-kb-consumers.test.sh` 32/32; `ci-test-aggregator-diagnosis.test.sh` 152/152; `ci-push-dedupe.test.sh` 226/226; `ci-draft-light.test.sh` 209/209. `scripts/test-all.sh --print-selection --paths=README.md` completed with `ci-webplat-mutations-skip.test.sh` selected through declared edges. Destroy representative control `C01-drop-short-f`: selected=1 killed=1 checks=13 pass=13 fail=0.

Binding CTO ruling received: complete interprocedural dataflow and OS confinement are not required. The accepted proof class is finite consumer-specific mechanical census plus sandbox path hygiene, with deliberate obfuscation/multi-hop helper laundering explicitly accepted as residual only because mutation tests are not adversarial sandboxes and markdown-only diffs cannot alter the consumer closure. Any concrete current consumer escape, widened allowlist, additional required consumer, or weakened census voids that acceptance.

Remaining before ready: commit/push bookkeeping and shellcheck disposition edit, update PR body evidence/tally, perform final review synthesis/QA skip determination, then ready lifecycle. Full mutation batteries still intentionally not run locally; the ready CI full run is authoritative.

## 2026-12-02 review synthesis and QA determination

Review synthesis is closed at `24788ae77d`. No unresolved P1/P2 remains:

- Original panel P1/P2s were fixed inline across the base-sourced wiring, non-PR constant-fold, true PR-head diff endpoint, executed workflow harness, exact gates/order/matrix pins, affected-edge registration, and census/sandbox isolation rounds.
- The strict census re-review's concrete glob, shell-copy-spelling, side-effect-import, quoted-concatenation, and composite/multiline adjudication defects were fixed inline at `9e6debd297` plus the follow-on re-export/shellcheck bookkeeping at `24788ae77d`.
- The remaining formal-interprocedural-dataflow objection is dispositioned by binding CTO ruling as accepted residual, not blocking: mutation tests are path-hygiene CI evidence rather than adversarial OS sandboxes; markdown-only diffs cannot alter the finite consumer closure; deliberate obfuscation/multi-hop laundering is outside the accepted proof class. Any concrete current consumer escape voids that acceptance.
- Hardlink dependency mutation is a P3 hardening caveat, not a demonstrated current write path. The byte-copy fallback resolves the blocking portability/ diagnosability defects. Dangling-symlink strictness, stale-sandbox reaping, and a post-run dependency-write canary remain non-blocking hardening notes rather than skip-authority defects.
- Final scan receipt: `SOLEUR_REVIEW_SCAN_GATE ok engine=mixed files=10 rules=324 findings=42 scanned=9 unscannable=0`. The 42 rows are pre-existing `scripts/ci-draft-light.test.sh` SC2015/SC2016 rows also present in the merge-base file; the two rows in edited mutation harnesses were dispositioned inline.

QA determination under `soleur:qa`: the plan's `## Test Scenarios` section is integration-level Given/When/Then prose with no executable `Browser:`, `API verify:`, or `Cleanup:` steps. Per the skill's explicit skip branch, automated dev-server/browser QA is skipped; the executable evidence is the focused workflow/classifier/mutation harness suite above. No UI, production data, payment, auth, or external-service surface is touched.

PR body was updated before ready: title corrected, guard count updated to 77/77, census/affected/mutation-control/scan evidence recorded, and `Filed: #13318, #13321` plus net-issue-flow override justifications added.
