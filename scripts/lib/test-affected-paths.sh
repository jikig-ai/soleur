# shellcheck shell=bash
# shellcheck disable=SC2034  # every array here is consumed by files that SOURCE this one
#   (scripts/test-all.sh, scripts/lint-orphan-test-suites.sh); shellcheck analyses one file
#   at a time and cannot see a cross-file consumer.
# Affected-set declarations for the local test gate (#8322). Consumed by
# scripts/test-all.sh to decide which registrations a diff can move, and by
# scripts/lint-orphan-test-suites.sh to census that every registration is
# classified. Sibling of scripts/lib/test-relevance-paths.sh — that file decides
# whether an EXPENSIVE suite declines on an irrelevant diff (ADR-181); this file
# decides whether a suite is SELECTED at all under the affected gate. The two
# axes compose: a suite can be affected-selected and still relevance-declined.
#
# DECLARATIONS ONLY. No `set -e`, no `exit`, no side effects, nothing executed —
# same contract as test-relevance-paths.sh, same reason: both consumers source
# it, and one of them (the linter) cannot afford the other's side effects.
#
# HOW TO ADD A CLASSIFICATION.
#   ALWAYS_ON — the suite's verdict is a property of the whole tree, not of a
#     diff: repo-wide scanners, whole-corpus legal gates, runner-SUT suites (the
#     runner is always its own SUT), credential/path lints, ratchet baselines.
#     Add the registration's label verbatim to ALWAYS_ON_SUITES.
#   EDGE — the suite's verdict is a property of specific files. Do nothing when
#     derivation already reaches the edge: argv literals (self-edge), source /
#     import closure, and the name-stem conventions (<x>.test.sh -> <x>.sh,
#     test-<x>.sh -> <x>.sh) cover most suites. Declare AFFECTED_<LABEL>_PATHS
#     ONLY when none of those mechanisms reaches a real dependency. The array
#     name is AFFECTED_<LABEL>_PATHS where <LABEL> is the registration label
#     uppercased with every non-alphanumeric character mapped to `_` and any
#     leading underscore dropped (`tests/hooks/drop-sentinel-parity` ->
#     AFFECTED_TESTS_HOOKS_DROP_SENTINEL_PARITY_PATHS).
#   UNCLASSIFIED is a valid runtime state — the suite RUNS (fail toward
#     coverage) and the census linter flags it RED. Never leave a suite
#     unclassified on purpose; never classify it wrong to silence the census.
#
# AN ENTRY IS A PATH, A DIRECTORY PREFIX, OR A `glob:` PATTERN. A trailing "/"
# denotes a directory prefix match; anything else is a literal path — except
# `glob:<literal-head>/<glob-tail>` (#9813) or `glob:<root-pattern>` (#10198), the
# extension-aware edges for corpus walkers: a dir-anchored edge matches a diff
# line under <literal-head> matching <glob-tail> under bash `[[ == ]]` semantics
# (`*` crosses `/`, so `knowledge-base/**.sh` covers `knowledge-base/x.sh` and
# `knowledge-base/a/b/c.sh` alike); a ROOT-ANCHORED member — a `/`-free head
# (empty allowed), a `/`-free tail carrying `*` — matches only DIR-LESS diff
# lines (repo-root corpus files like `x.test.sh`). All `glob:` members classify
# through scripts/lib/affected-glob.sh's `_affected_glob_split`; a `/`-bearing
# tail under a `/`-free head is malformed (root-tail-slash). `glob:` is
# DECLARED-ARRAY-ONLY: the token extractors never emit it on purpose (a
# `glob:`-spelled literal in scanned content still hits the same mint arm —
# widen-only). The relevance arrays DO stay verbatim substring edges — a
# `glob:` member there is a dead edge the relevance census catches.
# Malformed entries fail toward coverage: they mint an always-match
# `^glob:<verbatim>` edge (the malformed-shape invariant — closed charset +
# repo-relative head — in scripts/test-all.sh _affected_add_edge), and the
# census linter flags them statically. Keep entries repo-relative. Matching is ANCHORED (#9307): a directory entry
# selects a suite only when a diff path STARTS with it, a file entry only
# when a diff path EQUALS it, and a LIVE directory written without the
# trailing "/" is normalised to one. WRITE the slash anyway (#9441): declared
# entries mint through _affected_add_declared_edge, which carries no `-e`
# filter, so a deleted `dir/` still mints the `^dir/` prefix that selects the
# suite on the deleting diff — while a deleted slash-less `dir` mints `^dir`,
# an exact line a diff can never produce. The census linter rejects the
# slash-less form for exactly that reason. So `test/` does not match
# `apps/web-platform/test/x.ts` or `specs/feat-x-test-y/spec.md`. Entries
# rooted at `.` or `..` keep the legacy substring match.
#
# BASH 3.2. No `declare -A`. The runner indexes selection by registration
# ORDINAL and resolves per-label arrays by name (`eval`/indirection idiom).
#
# SELF-INCLUSION. Every declared edge set includes this file, for the same
# reason test-relevance-paths.sh self-includes: an edit that NARROWS an edge set
# is the dangerous edit, and it must select the suites it could blind. And this
# file itself, like scripts/test-all.sh, is a runner/index self-edge: a diff
# touching either degrades the gate to full (runner-changed), so no declaration
# here can silently shrink what it would have run. The one exception is a REGISTRATION-ONLY
# runner diff (nothing but new single-line run_suite registrations for new suites, ADR-242
# decision 20): it takes the bounded selection, together with, for each suite that same diff
# registers, its own AFFECTED_*_PATHS block and ALWAYS_ON_SUITES entry. Any other hunk in THIS file
# still degrades to full.

# CLOSURE LEAVES (ADR-242 decision 18). The derive follows what a file's text NAMES (invocation
# and $VAR/path tokens) as well as what it sources; for these two files the names are the whole
# runner and index, so every suite reaching one inherited ~475 edges. A leaf keeps its real
# source/import edges and stays an edge itself, and loses only the named-path edges. EXACTLY the
# two files the `runner-changed` fallback greps for (scripts/test-all.sh, _aff_runner_in_diff);
# scripts/test-affected-derive.test.sh pins the two literal sets equal. That fallback fires only on a diff
# to these two files themselves (and is dark under --affected-scope=staged): it does NOT cover a file the
# leaf stopped following, so it is NOT what makes the narrowing safe. The cover for the narrowing is
# behavioural: the recorder's check mode (scripts/audit-suite-reads.sh, Round 3 in always-on-audit.md),
# the shared runtime-read sets below, and the per-label declarations. The recorder is operator-run, so
# a read added to a suite later is not re-validated automatically. Deliberately outside the AFFECTED_
# prefix: this is not an edge set, and the census linter scans AFFECTED_*_PATHS arrays.
# scripts/lib/test-relevance-paths.sh is NOT a leaf (a diff touching only it meets no fallback).
CLOSURE_LEAF_FILES=(
  "scripts/test-all.sh"
  "scripts/lib/test-affected-paths.sh"
)

# RUNTIME READS THAT THE LEAF RULE WOULD CUT (A5, ADR-242 decision 18). Before the runner became a closure leaf, every suite
# reaching it inherited ~475 edges, which incidentally covered helpers these suites READ AT RUNTIME through a `source` path the
# derive cannot resolve. The recorder (scripts/audit-suite-reads.sh, --mode check, post-A5 tree) listed the reads that fell
# outside each suite's cover; these shared sets are those reads. Leading underscore on purpose: not an edge array of its own,
# the census linter scans only AFFECTED_*_PATHS. A directory-only open of `.` (the checkout root, which any git call, `cd` or
# `ls` performs) is a read of no particular file and is not declared.
_CLOSURE_LEAF_RT_WORKTREE_MANAGER=(
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/scratch-root.sh"
  "plugins/soleur/scripts/lib/session-state.sh"
  "plugins/soleur/scripts/lib/tmp-classify.sh"
)
_CLOSURE_LEAF_RT_HOOKS=(
  "lefthook.yml"
  "scripts/hooks/"
  ".github/scripts/test/run-all.sh"
  "scripts/lib/scratch-root.sh"
)
# S4 PR4 (#10860) drain: runtime reads the derive cannot resolve, one shared set per sourcing helper (CTO ruling 3), same family as
# the _CLOSURE_LEAF_RT_* arrays of the A5 block above (leading underscore: not an edge array, the census linter scans only AFFECTED_*_PATHS).
# Known audit blind spot, not declared: .claude/hooks/lib/test-incident-sandbox.sh:117-121 also sources scripts/lib/scratch-root.sh
# (best effort, relative path); the audit does not see it, so no pair existed to drain (PR4b may spread this array into those arrays).
# Spread only into labels whose suite really sources the helper. plugins/soleur/test/test-helpers.sh:58 computes
# the path of scripts/lib/scratch-root.sh and sources it in a subshell whose failure is swallowed.
_CLOSURE_LEAF_SCRATCH_ROOT=(
  "scripts/lib/scratch-root.sh"
)
# .claude/hooks/lib/incidents.sh sources these three libs at runtime: session-state.sh at line 19 (best effort),
# wrapper-boundary.sh at lines 34-37 and rule-metrics-constants.sh at lines 71-74 (both by computed path).
_CLOSURE_LEAF_INCIDENTS_LIBS=(
  "plugins/soleur/scripts/lib/session-state.sh"
  "plugins/soleur/scripts/lib/wrapper-boundary.sh"
  "scripts/lib/rule-metrics-constants.sh"
)

ALWAYS_ON_SUITES=(
  # --- repo-global scanners: -live convention ----------------------------------
  "apps/web-platform/scripts/seed-live-verify-user.test.sh"
  # #14288 Guard 1: every tracked setup-buildx step pins the one mirror BuildKit image; a `buildx create` or a
  # BuildKit registry override anywhere in the tree breaks it, so the verdict is repo-global.
  "plugins/soleur/test/ci-buildx-mirror-pin-live.test.sh"
  "plugins/soleur/test/gdpr-gate-glob-liveness.test.sh"
  "scripts/assert-dependabot-drain-live"
  # #8875: the emitter-selection census walks the whole tracked tree — repo-global by
  # construction (git ls-files + per-file comment-stripped invocation discovery).
  "scripts/betterstack-emitter-read-live"
  "scripts/followthrough-varq-ban-live"
  # scripts/image-cve-public-claim-guard is NOT here: the #11556 5-run re-price put its
  # measured median over the fast-tier cap. (#11556) demoted to edge-selection — see the
  # withdrawn-to-edge-selection index below.
  #
  # #9826 slice 2a: the verdict consumer sweep reads every tracked script, workflow and composite action (a poller of the
  # verdict marker can live anywhere), so it is repo-global; it is its own small suite so the ~75 s verdict suite stays edge-selected.
  "scripts/image-cve-verdict-consumers"
  "scripts/inngest-liveness-classify"
  "scripts/lint-agents-compound-sync-live"
  "scripts/lint-agents-enforcement-tags-live"
  "scripts/lint-anthropic-content-position-live"
  # #12348: the advisory-id/safe-status pairing scan reads every knowledge-base/ index entry, archives
  # included, so any knowledge-base edit can trip it — repo-global by construction.
  "scripts/lint-cve-safe-status-live"
  "scripts/lint-doppler-description-length-live"
  "scripts/lint-dual-lockfile-live"
  "scripts/lint-gh-dedupe-shape-live"
  "scripts/lint-guard-contract-live"
  "scripts/lint-feature-map-coverage-live"
  "scripts/lint-integration-env-gates-live"
  "scripts/lint-legal-mirror-drift-baseline-live"
  "scripts/lint-legal-registers-live"
  "scripts/lint-legal-scope-block-placement-live"
  "scripts/lint-migrated-rule-ids-live"
  "scripts/lint-rule-bodies-live"
  "scripts/lint-window-closure-assertion-live"
  "scripts/lint-workflow-errexit-capture-live"
  "scripts/lint-workflow-install-sites-live"
  "scripts/lint-workflow-issue-write-scope-live"
  "scripts/lint-workflow-step-env-refs-live"
  "scripts/lint-ratchet-ruff-live"
  "scripts/review-reminder-liveness"
  "scripts/watch-live-verify-pass"
  # live-scanner batteries named for the gates they probe (#8384 landed these)
  "scripts/cosign-verify-live-8037"
  "scripts/generate-kb-index-live"

  # --- runner-SUT and registry-property suites ----------------------------------
  # Verdicts assert properties of the runner itself or of the whole
  # registration set — both invisible to any file-based selection.
  "scripts/test-all-capacity-signal"
  # #8993/#8940's run-path watchdog + durable-log battery — a runner-SUT
  # property suite like its killed-classification sibling.
  "scripts/test-all-webplat-gate"
  # scripts/test-all-affected is NOT here: ADR-262 withdrew it (see AFFECTED_CONSUMED_EDGES). Its
  # verdict is computed on sandbox copies of named files, not on the live tree.
  # #8591's TEST_GROUP=affected mutation suite — a runner-SUT property battery
  # like its sibling above; renamed out of the add/add collision with #8322's.
  # (#11648) demoted to edge-selection — see the withdrawn-to-edge-selection index below.
  "scripts/suite-exit-class-parity"
  # ADR-262 withdrew four self-test mutation batteries from this list — test-all-affected's
  # --rows arms (#11562), battery-tag-authorship-mutations and the two --rows halves of the
  # lint-orphan battery (#8864). A fifth consumed-edge member, orphan-process-reaper-mutations,
  # was never here (it was edge:declared) and joined that set via #9340 — find it in
  # AFFECTED_CONSUMED_EDGES, not in this enumeration.
  # Each is a mutation battery over a NAMED set of files, run on sandbox copies, so its edge set is
  # a declared array (AFFECTED_CONSUMED_EDGES) and not "the whole tree". Their SUBJECTS stay here.
  "plugins/soleur/test/scripts-shard-runtime-coverage.test.sh"

  # --- corpus linters: verdict spans a file class scanned wholesale -------------
  # A ratchet counts a property across the whole tree and references nothing —
  # no file-based query can ever return it (the #8023/#8092/#8177 class).
  "scripts/lint-agents-enforcement-tags-unit"
  "scripts/lint-credential-path-literals"
  "scripts/lint-diagnosis-claims"
  "scripts/lint-dual-lockfile"
  "scripts/lint-infra-no-human-steps"
  "scripts/lint-legal-mirror-drift-baseline-unit"
  "scripts/lint-legal-registers-unit"
  "scripts/lint-legal-scope-block-placement-unit"
  "scripts/lint-art30-reverification-unit"
  "scripts/lint-migrated-rule-ids-unit"
  "scripts/lint-shell-capture-exit"
  "scripts/lint-shell-trace-credential-refusal-repo"
  "scripts/lint-supabase-deprecated-endpoints-unit"
  "scripts/lint-workflow-errexit-capture"
  "scripts/lint-workflow-issue-write-scope"
  "scripts/lint-workflow-step-env-refs"
  # #10448 boundary-prefix sweeps .claude/hooks{,/lib} and plugins/soleur/scripts{,/lib}
  # wholesale (4 dir globs, ~170 files) — a file class scanned wholesale like the ratchets
  # above. Measured-verdict install (CTO ruling 2026-11-05): 718 ms measured,
  # selection over the 25% bar on both PR5d readings (97/200 conservative,
  # 48/151 excluded) — the policy's own >25% answer, never an amended bar.
  "plugins/soleur/test/boundary-prefix.test.sh"
  "plugins/soleur/test/lint-bot-synthetic-completeness.test.sh"
  "plugins/soleur/test/lint-bot-synthetic-statuses.test.sh"
  "plugins/soleur/test/lint-distribution-content.test.sh"
  # debug-probe-residue scans the whole tracked tree for DEBUG-hex4 residue —
  # a diff adding a probe anywhere must re-run it (same discovered-corpus shape
  # as operator-script.test.sh below).
  "plugins/soleur/test/debug-probe-residue.test.sh"
  # operator-script's property is discovered, not enumerated: it greps the whole
  # tree for `lib/operator-script.sh` sourcers and asserts the no-secret-leak
  # property over each. #9763 demoted all three operator suites below to
  # edge-selection with declared scopes covering every dir that holds *.sh
  # (including knowledge-base/ — generated operator scripts ship under
  # knowledge-base/project/specs/): a diff adding a consumer in one of those
  # dirs still re-runs them, while an unrelated diff no longer pays ~220 s.
  # operator-ack-guard (#8486): Guard 1 censuses every tracked *.sh for raw typed-yes
  # prompts and confirm-skip flags, and Guard 2's population is every
  # soleur_op_ack_or_die caller in the tree — covered by the same shell-dir edges.
  # operator-agent-runnable (ADR-264): Guard 1 DISCOVERS every generated operator script in the tree
  # (git grep over file content) — its declared edge covers knowledge-base/ where
  # generated scripts ship. operator-stage-approval-hook (derived edge: every
  # diff under plugins/soleur) and operator-9321-stages (declared edge below) are scoped, not
  # always-on: measured ~85 CPU-s that an unrelated web-platform or docs diff does not need to pay.
  "apps/web-platform/scripts/lib/no-cross-context-import.test.sh"

  # --- whole-corpus guards, drift checks, parity and census gates ---------------
  "scripts/ensure-kb-index"
  "plugins/soleur/test/kb-caches-untracked.test.sh"
  # (#8846) census of every tracked inngest probe-row reader over git ls-files.
  "scripts/marketplace-drift-check"
  "scripts/digest-oracle-guard"
  "scripts/follow-through-closure-guard"
  "scripts/followthrough-exec-bit"
  "scripts/alarm-issue-filing-guard"
  "scripts/battery-ref-guard"
  "scripts/betterstack-assert-absence"
  "scripts/betterstack-ingest-parity"
  "scripts/rule-metrics-aggregate"
  "scripts/skill-freshness-aggregate"
  # #8563's Tier-B credential census — a repo-global property census over every
  # workflow + Terraform tier declaration; no diff-scoped edge can reach it.
  "scripts/cron-artifact-age"
  # scripts/rename-guard is NOT here: (#13849, CTO ruling 2026-12-10) the 5-run
  # merge_group re-price put its measured median at 13,568 ms (>10s on 5/5 runs),
  # over the fast-tier cap; demoted to edge-selection — see the
  # withdrawn-to-edge-selection index below.
  "scripts/allowlist-diff"
  "scripts/assert-dependabot-drain-unit"
  "scripts/expenses-verify-by-check"
  "scripts/ship-incident-pir-gate-mutations"
  "plugins/soleur/test/auto-close-scanner.test.sh"
  "plugins/soleur/test/vendor-drift-classify.test.sh"
  "plugins/soleur/test/vendor-drift-workflow.test.sh"
  "plugins/soleur/test/terraform-drift-sentry-leg.test.sh"
  "plugins/soleur/test/c4-count-parity.test.sh"
  "plugins/soleur/test/workflow-run-deploy-invariants.test.sh"
  "plugins/soleur/test/reusable-release-caller-permissions.test.sh"
  "plugins/soleur/skills/eval-harness/test/registry-completeness.test.sh"
  "apps/web-platform/scripts/assert-byok-rules-exist.test.sh"
  ".claude/hooks/hookeventname-coverage.test.sh"
  ".claude/hooks/settings-hook-exec-bit.test.sh"
  ".claude/hooks/kb-domain-allowlist-guard.test.sh"
  ".claude/hooks/incident-sandbox-coverage.test.sh"
  "plugins/soleur/test/fixture-cd-containment.test.sh"
  # tests/scripts/no-tofu-ssh — Guard 1 (#7226/ADR-237) walks `git ls-files` over
  # the whole tracked tree; any file anywhere can introduce a TOFU violation, so
  # no path edge can express its selection.
  "tests/scripts/no-tofu-ssh"
  # tests/scripts/hcloud-token-readonly-no-fallback-scan — the Hetzner read-only-token no-fallback scan (scripts/lint-hcloud-token-readonly-no-fallback.sh, #10664, ADR-241 D4) walks `git ls-files`
  # over the whole tracked tree (everything except a pinned exclusion list): a doppler secrets-get read of the
  # read/write Hetzner credential can appear in any file anywhere, so the verdict is a property of the tree,
  # not of a diff, and no path edge can express its selection. An edit to the scanner selects it too.
  "tests/scripts/hcloud-token-readonly-no-fallback-scan"
  "blog-link-validation"
  # (#9307) Audited as demotable and put back. The first reason was derive cost (~82 s of first-touch
  # attribution; 0.2 s once the runner became a closure leaf, always-on-audit.md Round 3), and that
  # reason is gone. It stays on the recorder's own rule: its test file carries four file-test/find
  # operands the scan cannot resolve, so the verdict is `disqualified` by construction.
  "scripts/domain-model-drift"

  # --- the never-gated web-platform arm -----------------------------------------
  # repo-wide's subject is the repository by construction (#7498); component
  # runs alongside it by a measured, twice-affirmed decision (#7666 revert).
  # --- re-promoted by the Round 2 audit (#9307 PR-B, scripts/audit-suite-reads.sh) ---------------
  # Each was demoted on one inotify run in PR 1; the committed recorder (verdict `disqualified`:
  # a file test/stat/ls/find operand it cannot resolve or a carried-disqualifier hit, or `uncovered`:
  # reads outside the cover) no longer supports the demotion. Always-on is the safe side of every
  # verdict. Evidence per suite: knowledge-base/project/specs/archive/20261013-062704-feat-affected-parallel-test-gate/always-on-audit.md "Round 2".
  "scripts/lint-agents-rule-budget-live"
  "scripts/lint-agents-rule-budget-unit"
  "scripts/lint-workflow-run-body-syntax"
  "scripts/verify-lockfile-guards"
  "scripts/marketplace-manifest-validate"
  "scripts/verify-marketplace-ruleset"
  "scripts/check-tom4-rls-posture-live"
  "scripts/lint-guard-contract"
  "scripts/lint-window-closure-assertion"
  "scripts/tenant-dpa-register-guard-unit"
  "scripts/tenant-dpa-register-guard-live"
  "scripts/probe-legal-corpus-truth-live"
  "scripts/check-pa-22-unit"
  "scripts/check-pa-22-live"
  "scripts/frontmatter-strip-parity"
  "plugins/soleur/test/terraform-drift-step-order.test.sh"
  "apps/web-platform/scripts/lint-migration-fk-preconditions.test.sh"
  # --- A5 hedge (#9307 PR-C): the runner stopped being a closure leaf for text mentions and this suite lost 726 of
  # its 736 derived edges. Its demote verdict is `disqualified` on the recorder's own rule (unresolved probe operands,
  # git-other and clock-epoch regex hits), so it stays hedged: 10.5 s of suite time (suite-durations.tsv) buys not having
  # to guess which of the 726 it read. The earlier explanation ("57 of 145 assertions fail under env -i with no network")
  # was disproved on 2026-10-04: the recorder ran suites as namespace-root and this suite refuses a privileged caller;
  # as the invoking user it passes 148/0. Evidence: always-on-audit.md "Round 3" and the 2026-10-04 addendum.
  # --- Round 3 re-check with the contamination fix (review of PR 9422, always-on-audit.md "Round 3 re-check"). The first recorder
  # runs reported the first window of every run as `contaminated` (tracked-but-gitignored files made the private checkout look dirty), so
  # the "unreliable" rows were an artifact. Re-run: these two are `uncovered` (reads outside their cover) and go back; the four after them
  # recorded only PARTIAL runs (a root-or-namespace SKIP of an arm, or a non-zero rc under env -i), so their reads are unobserved and the
  # cost of hedging is under 7 s each. Always-on is the safe side of every verdict.
  "scripts/lint-rule-ids-live"
  "scripts/check-tom4-rls-posture"
  "plugins/soleur/test/worktree-manager-atomic-config.test.sh"
  "plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh"
  # --- Round 4 (section 2 of #9307; measurements and cost in always-on-audit.md, 2026-10-04 addendum). The recorder,
  # now running suites as the invoking user, recorded this suite completely and its read set is the registration corpus
  # itself: no short declaration bounds it, and the knowledge-base tree (read through `git ls-files`, invisible to
  # inotify) is a second input. Hedged rather than declared; revisit trigger in ADR-242 decision 19.
  "scripts/test-all-fast-tier-budget"
  # #9814: the local weight-drift detector — its verdict asserts properties of
  # the runner's own wiring (default arm, epilogue emit), a runner-SUT property
  # suite like its sibling above.
  "scripts/test-all-weight-drift"
  # #11662: the corpus-wide committed-weight cap + exemptions ledger and the
  # always-on justifications parity + non-live membership ceiling — both are
  # corpus properties, invisible to any file-based edge.
  "scripts/test-all-corpus-weight-budget"
  "scripts/always-on-ledger"
  # --- #9763 withdrawn-to-edge-selection (committed weight >10s): these run on CI legs,
  # merge_group, push and --full like every registered suite, and locally only when their
  # subject paths change (edge-selected like any non-always-on suite, ADR-262 shape). The
  # fast-tier budget lint (scripts/test-all-fast-tier-budget) pins this set.
  #
  # The resulting demoted set, each classified edge:declared by the AFFECTED_*
  # array named beside it:
  #   scripts/test-all-group-affected                        -> AFFECTED_SCRIPTS_TEST_ALL_GROUP_AFFECTED_PATHS
  #   tests/scripts/lint-ratchet                             -> AFFECTED_TESTS_SCRIPTS_LINT_RATCHET_PATHS
  #   plugins/soleur/test/check-deps-adapter-drift.test.sh   -> AFFECTED_PLUGINS_SOLEUR_TEST_CHECK_DEPS_ADAPTER_DRIFT_TEST_SH_PATHS
  #   plugins/soleur/test/token-drift-workflow-causes.test.sh -> AFFECTED_PLUGINS_SOLEUR_TEST_TOKEN_DRIFT_WORKFLOW_CAUSES_TEST_SH_PATHS
  #   .claude/hooks/grep-q-pipe-guard.test.sh                -> AFFECTED_CLAUDE_HOOKS_GREP_Q_PIPE_GUARD_TEST_SH_PATHS
  #   scripts/lint-encryption-posture                        -> AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS
  #   plugins/soleur/test/gitleaks-merge-commit.test.sh      -> AFFECTED_PLUGINS_SOLEUR_TEST_GITLEAKS_MERGE_COMMIT_TEST_SH_PATHS
  #   scripts/lint-gh-argv-arg-live                          -> AFFECTED_SCRIPTS_LINT_GH_ARGV_ARG_LIVE_PATHS
  #   scripts/image-cve-public-claim-guard                   -> AFFECTED_SCRIPTS_IMAGE_CVE_PUBLIC_CLAIM_GUARD_PATHS
  #   scripts/rename-guard                                   -> AFFECTED_SCRIPTS_RENAME_GUARD_PATHS
  #
  # #11648 withdrew all eight: fresh 5-run merge_group medians (receipts/medians-11648.txt
  # under knowledge-base/project/specs/feat-one-shot-11648-fast-tier-demotion/) put each
  # over the LOCAL_FAST_CAP_MS=10000 cap while the committed durations under-price them —
  # sustained drift, not noise (thinnest margin: lint-encryption-posture at 11,413 ms).
  # grep-q-pipe-guard's earlier S4 PR5 (#10861) re-promotion was a cost verdict
  # (whole-tree reader selected on >25% of merged PRs at 6,081 ms committed); the
  # re-priced median is 15,753 ms, so the cost predicate no longer holds and the
  # suite returns to edge-selection — its whole-tree read set is now honestly
  # declared as dir-anchored glob:<dir>/**.<ext> rows, so it still selects on
  # most code-bearing diffs; that high selection rate is the truthful
  # classification, not a leak-back.
  #
  # #11556 added a ninth: image-cve-public-claim-guard, whose committed floor
  # (1,223 ms) under-priced the SURFACES walk — the 5-run merge_group medians
  # from the Lever-A re-price put it at 11,494 ms measured. Its edge set is the
  # guard's own SURFACES list, declared verbatim in
  # AFFECTED_SCRIPTS_IMAGE_CVE_PUBLIC_CLAIM_GUARD_PATHS.
  #
  # #13849 (CTO ruling 2026-12-10) added a tenth: scripts/rename-guard, re-priced
  # to 13,568 ms measured (>10s on 5/5 runs). Its declared edge set lives in
  # AFFECTED_SCRIPTS_RENAME_GUARD_PATHS.
)

# CONSUMED EDGE SETS. These labels already carry their edge declarations in
# scripts/lib/test-relevance-paths.sh — the relevance gate IS the affected edge:
# the diff that makes the suite relevant is the diff that selects it. The
# classifier reads the named array for the label; it does NOT copy the paths.
# `label|ARRAY_NAME`, one per line — pipe-delimited because bash 3.2 has no
# associative arrays.
AFFECTED_CONSUMED_EDGES=(
  "tests/scripts/registry-gate-mutation-battery|REGISTRY_BATTERY_PATHS"
  "scripts/cf-tunnel-liveness-gate-mutations|CF_TUNNEL_BATTERY_PATHS"
  "plugins/soleur/test/c4-from-components.test.sh|C4_PRODUCER_PATHS"
  ".github/scripts/test/run-all.sh|GITHUB_SCRIPTS_SUITE_PATHS"
  "apps/web-platform [unit]|WEBPLAT_APP_PATHS"
  # Same consumed edge as [unit]: the bundle's app-local half (component) is
  # subject to the app, and repo-wide is the ungated sibling — post-#9815 its
  # argv no longer mentions apps/web-platform directly (it execs the wrapper),
  # so the derivation channel reads only the wrapper's own file. It maps to
  # AFFECTED_WEBPLAT_REPO_WIDE_BUNDLE_PATHS (declared below): WEBPLAT_APP_PATHS'
  # three entries plus the out-of-app files a repo-wide suite reads.
  "apps/web-platform [repo-wide+component]|AFFECTED_WEBPLAT_REPO_WIDE_BUNDLE_PATHS"
  # The infra runner maps to AFFECTED_INFRA_RUNNER_PATHS (declared just below,
  # in THIS lib — the consumed mapping mechanism does not care which file owns
  # the array). Its edges are the local infra trigger list, scripts/lib/infra-triggers.sh.
  "apps/web-platform/infra/run-registered-suites.sh|AFFECTED_INFRA_RUNNER_PATHS"
  # ADR-262: the self-test mutation batteries, classified by consumed edge. The first five were
  # withdrawn from ALWAYS_ON_SUITES; the reaper battery was already edge:declared and joins here
  # (#9340). The two lint-orphan halves share one array because they are two --rows ranges of one
  # battery; the four test-all-affected arms share one array for the same reason (#11562). The
  # reaper battery's array lives in test-relevance-paths.sh with the other gated predicates — the
  # consumed mapping does not care which file owns the array it names.
  "scripts/lint-orphan-test-suites-mutations-a|LINT_ORPHAN_BATTERY_PATHS"
  "scripts/lint-orphan-test-suites-mutations-b|LINT_ORPHAN_BATTERY_PATHS"
  "scripts/battery-tag-authorship-mutations|TAG_AUTHORSHIP_BATTERY_PATHS"
  "scripts/test-all-affected-a|TEST_ALL_AFFECTED_BATTERY_PATHS"
  "scripts/test-all-affected-b|TEST_ALL_AFFECTED_BATTERY_PATHS"
  "scripts/test-all-affected-c|TEST_ALL_AFFECTED_BATTERY_PATHS"
  "scripts/test-all-affected-d|TEST_ALL_AFFECTED_BATTERY_PATHS"
  "scripts/orphan-process-reaper-mutations|AFFECTED_SCRIPTS_ORPHAN_PROCESS_REAPER_MUTATIONS_PATHS"
)

# The infra runner's edges — the local infra trigger list, scripts/lib/infra-triggers.sh, which
# test-all.sh's `_infra_in_diff` reads. Declared so the classifier sees the infra
# registration as positively edge-derived, never accidentally always-on: an
# explicit `TEST_GROUP=infra` ask must still EXECUTE it (group rung), and an
# infra diff must select it without depending on the group ask.
AFFECTED_APPS_WEB_PLATFORM_SCRIPTS_DEV_LEDGER_PARITY_TEST_SH_PATHS=(
  ".github/actions/dev-migration-drift-probe/action.yml"  # apps/web-platform/scripts/dev-ledger-parity.test.sh:48
  ".github/workflows/dev-ledger-reconcile.yml"  # apps/web-platform/scripts/dev-ledger-parity.test.sh:22
  ".github/workflows/scheduled-dev-migration-drift.yml"  # apps/web-platform/scripts/dev-ledger-parity.test.sh:49
  ".github/workflows/tenant-integration.yml"  # apps/web-platform/scripts/dev-ledger-parity.test.sh:47
  "apps/web-platform/scripts/dev-ledger-parity.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_APPS_WEB_PLATFORM_SCRIPTS_LINT_MIGRATION_IMMUTABILITY_TEST_SH_PATHS=(
  ".github/workflows/tenant-integration.yml"  # apps/web-platform/scripts/lint-migration-immutability.test.sh:278
  "apps/web-platform/scripts/lint-migration-immutability.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
# The suite's walks (find / grep -r) are scoped to its own mktemp fixture, never the tree: its
# verdict is a property of the script under test and the suite itself.
AFFECTED_APPS_WEB_PLATFORM_SCRIPTS_BUILDKIT_CACHE_AB_TEST_SH_PATHS=(
  "apps/web-platform/scripts/buildkit-cache-ab.sh"
  "apps/web-platform/scripts/buildkit-cache-ab.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)

# apps/web-platform/scripts/assert-browser-sentry-start.test.sh (#14616): besides its own check and the
# Dockerfile it greps every client source file of the app for a second reader of the DSN, so the app tree is
# its scope. It takes a few seconds.
AFFECTED_APPS_WEB_PLATFORM_SCRIPTS_ASSERT_BROWSER_SENTRY_START_TEST_SH_PATHS=(
  "apps/web-platform/"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_CLAUDE_HOOKS_IAC_PLAN_WRITE_GUARD_TEST_SH_PATHS=(
  ".claude/hooks/iac-plan-write-guard.test.sh"
  ".claude/settings.json"  # .claude/hooks/iac-plan-write-guard.test.sh:235
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_CLAUDE_HOOKS_PHASE_SURFACE_HINT_TEST_SH_PATHS=(
  ".claude/hooks/phase-surface-hint.test.sh"
  ".claude/phase-surface-map.json"  # .claude/hooks/phase-surface-hint.test.sh:3
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_CLAUDE_HOOKS_PROD_WRITE_DEFER_GATE_TEST_SH_PATHS=(
  ".claude/hooks/prod-write-defer-gate.test.sh"
  ".claude/settings.json"  # .claude/hooks/prod-write-defer-gate.test.sh:653
  "plugins/soleur/test/fixtures/operator-ack-arms.tsv"  # .claude/hooks/prod-write-defer-gate.test.sh:444
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_CLAUDE_HOOKS_SHIP_KB_ARCHIVE_GATE_TEST_SH_PATHS=(
  ".claude/hooks/devin-dispositions.tsv"  # .claude/hooks/ship-kb-archive-gate.test.sh:1327
  ".claude/hooks/lib/sh-tok.pl"  # the -R tokenizer, run by ship-kb-archive-gate.sh
  ".claude/hooks/ship-kb-archive-gate.test.sh"
  ".claude/settings.json"  # .claude/hooks/ship-kb-archive-gate.test.sh:1291
  ".devin/config.json"  # .claude/hooks/ship-kb-archive-gate.test.sh:1309
  "glob:.claude/hooks/*pre-merge-rebase*.sh"  # real read; anchor churn 13 commits/90d
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_CLAUDE_HOOKS_SHIP_UNPUSHED_COMMITS_GATE_TEST_SH_PATHS=(
  ".claude/hooks/ship-unpushed-commits-gate.test.sh"
  ".claude/settings.json"  # .claude/hooks/ship-unpushed-commits-gate.test.sh:350
  ".devin/config.json"  # .claude/hooks/ship-unpushed-commits-gate.test.sh:404
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
# scripts/lib/infra-triggers.test.sh (#14381): the list, its five consumers (Guard 1 reads each), and the two libs
# its test-all.sh sandbox copies beside the fixture list. Declared, not derived: a consumer-only diff (battery-owed.sh,
# say) must select the parity row.
AFFECTED_SCRIPTS_LIB_INFRA_TRIGGERS_TEST_SH_PATHS=(
  "scripts/lib/infra-triggers.test.sh"
  "scripts/lib/infra-triggers.sh"
  "scripts/test-all.sh"
  "plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh"
  "plugins/soleur/skills/ship/scripts/battery-owed.sh"
  "plugins/soleur/skills/ship/references/battery-refusal-wait.md"
  "scripts/lib/test-relevance-paths.sh"
  "scripts/lib/repo-write-boundary.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
# pinned copy of scripts/lib/infra-triggers.sh plus THIS FILE; edit both; infra-triggers.test.sh P4 enforces
# (a copy, not a spread: the derive-cache key and the sandbox copies of this file must see every edge as a literal;
# each entry's reason lives in the lib).
AFFECTED_INFRA_RUNNER_PATHS=(
  "apps/web-platform/infra/"
  ".github/workflows/apply-web-platform-infra.yml"
  "tests/scripts/lib/apply-refusals.sh"
  ".github/actions/infra-credentials/action.yml"
  ".github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh"
  "scripts/lib/bearer-curl.sh"
  "scripts/pr-stateless-plan.sh"
  "scripts/lib/pr-stateless-plan.jq"
  "scripts/lib/infra-triggers.sh"
  "scripts/lib/test-affected-paths.sh"   # THIS FILE — see the self-inclusion note above
)
# The web-platform [repo-wide+component] bundle's edges. The first NINE entries are
# WEBPLAT_APP_PATHS (scripts/lib/test-relevance-paths.sh) verbatim — including the
# PR_GATE_MACHINERY_PATHS spread it gained at #9340, hand-copied element-for-element because a
# live spread here would resolve at source time and source order is not guaranteed — so the app
# diff, the machinery diff and the relevance-lib diff still select it;
# scripts/lint-orphan-test-suites.sh enforces that
# WEBPLAT_APP_PATHS is a prefix of this array. The rest are files OUTSIDE
# apps/web-platform/ that a repo-wide suite reads, which neither the wrapper argv nor
# `vitest related` (app-relative inputs only) can reach (#8643):
# test/server/inngest/claude-cli-pin-knows-models.test.ts › currentModelIds() reads audit-models.sh
# with readFileSync and imports the shared AUTOFIX_PAIRS parser; test/claude-pin-lockstep.test.ts
# reads the drift workflow, the pen-cli manifest and lock, and every EXPECTED_CARRIERS file
# (#12514). Its discover() walk over .github/ and plugins/soleur/skills/ is NOT declared here: a
# prefix that wide would select the whole bundle on most diffs, and a NEW carrier is caught by
# the CI run of the bundle instead.
AFFECTED_WEBPLAT_REPO_WIDE_BUNDLE_PATHS=(
  "apps/web-platform/"
  # --- WEBPLAT_APP_PATHS' PR_GATE_MACHINERY_PATHS spread, copied by hand (#9340) ---
  "scripts/test-all.sh"
  "scripts/lib/test-affected-paths.sh"  # also THIS FILE below — a machinery member now
  "scripts/lib/affected-glob.sh"
  ".github/workflows/ci.yml"
  "scripts/suite-shard-legs.tsv"
  "scripts/suite-shard-legs-heavy.tsv"
  # --- end copied machinery spread ---
  "apps/web-platform/test/repo-wide-containment.test.ts"
  "scripts/lib/test-relevance-paths.sh"
  "plugins/soleur/skills/model-launch-review/scripts/audit-models.sh"  # claude-cli-pin-knows-models.test.ts › AUDIT_SH
  "plugins/soleur/test/lib/autofix-pairs.ts"  # claude-cli-pin-knows-models.test.ts › parseAutofixPairs import
  ".github/workflows/scheduled-marketplace-drift.yml"  # claude-pin-lockstep.test.ts › DRIFT_WORKFLOW
  "plugins/soleur/skills/pencil-setup/scripts/pen-cli/package.json"  # claude-pin-lockstep.test.ts › PEN_CLI_DIR
  "plugins/soleur/skills/pencil-setup/scripts/pen-cli/package-lock.json"  # claude-pin-lockstep.test.ts › PEN_CLI_DIR
  ".github/workflows/claude-code-review.yml"  # claude-pin-lockstep.test.ts › EXPECTED_CARRIERS
  ".github/workflows/fix-constraints-stage-a.yml"  # claude-pin-lockstep.test.ts › EXPECTED_CARRIERS
  ".github/workflows/scheduled-machinery-drain.yml"  # claude-pin-lockstep.test.ts › EXPECTED_CARRIERS
  ".github/workflows/test-pretooluse-hooks.yml"  # claude-pin-lockstep.test.ts › EXPECTED_CARRIERS
  "plugins/soleur/skills/operator-digest/assets/operator-digest.workflow.yml"  # claude-pin-lockstep.test.ts › DIGEST_ASSET
  "plugins/soleur/skills/constraint-scaffold/references/fix-constraints-stage-a.template"  # claude-pin-lockstep.test.ts › TEMPLATE
  ".github/workflows/cla-evidence.yml"  # cla-evidence/concurrency-group.test.ts › source
  # test/infra/<image>-pin.test.ts › ENGINE and WORKFLOW. Globs, not literals: a
  # literal spelling of the image name here would join that test's closed
  # no-reference allowlist. Its git-grep walk over every tracked file is not
  # declared, for the same reason as discover() above; CI's bundle run catches it.
  # The workflow glob also matches zot-image-mirror.yml, a harmless widening.
  "glob:scripts/*-image-mirror.sh"
  "glob:.github/workflows/*-image-mirror.yml"
  "apps/keyward/worker/src/"  # sentry-keyward-alerts-op-contract.test.ts › reads the worker's emit sites
  "apps/keyward/infra/"  # cron-keyward-deploy-watch.test.ts › reads worker.tf and variables.tf
  "knowledge-base/legal/customer-dpa-register.md"  # customer-dpa-register-parity.test.ts › live register + frontmatter parity
  "scripts/customer-dpa-register-guard.sh"  # customer-dpa-register-parity.test.ts › guard invocation + constant parity
  "scripts/bootstrap-customer-github-app.sh"  # customer-dpa-register-parity.test.ts › constant/regex parity
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)

# DECLARED EDGES for suites whose real dependencies derivation cannot reach:
# neither argv literals nor the name-stem conventions name these files, and the
# suites enumerate their subjects as data, not as sourced code. Array name is
# the registration label uppercased with non-alphanumerics mapped to `_`.

# scripts/prod-version-drift-check (#6590 PR-B) — B10g copies the shared pruned
# set into its sandbox ($REPO_ROOT-indirected, so derivation cannot see it).
AFFECTED_PLUGINS_SOLEUR_SKILLS_AGENT_BROWSER_TEST_PLAYWRIGHT_MCP_REDACT_PROXY_TEST_SH_PATHS=(
  ".mcp.json"  # plugins/soleur/skills/agent-browser/test/playwright-mcp-redact-proxy.test.sh:11
  "apps/web-platform/.dockerignore"  # plugins/soleur/skills/agent-browser/test/playwright-mcp-redact-proxy.test.sh:1381
  "plugins/soleur/.claude-plugin/plugin.json"  # plugins/soleur/skills/agent-browser/test/playwright-mcp-redact-proxy.test.sh:1358
  "plugins/soleur/skills/agent-browser/test/playwright-mcp-redact-proxy.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_SKILLS_COMMUNITY_TEST_COMMUNITY_ARGV_TEST_SH_PATHS=(
  ".gitignore"  # plugins/soleur/skills/community/test/community-argv.test.sh:2506
  "plugins/soleur/skills/community/test/community-argv.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
# compound route step 3 budget-fit pins (#13353 retro): reads SKILL.md step 3 and the fit reference.
AFFECTED_PLUGINS_SOLEUR_SKILLS_COMPOUND_TEST_ROUTE_BUDGET_FIT_TEST_SH_PATHS=(
  "plugins/soleur/skills/compound/SKILL.md"
  "plugins/soleur/skills/compound/references/route-budget-fit.md"
  "plugins/soleur/skills/compound/test/route-budget-fit.test.sh"
  "plugins/soleur/skills/compound-capture/SKILL.md"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "plugins/soleur/test/test-helpers.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
# postmerge Phase 5.85 classifier (r13707 retro P7): the suite runs the SUT through a `$SCRIPT_DIR/../scripts` path in a
# sibling directory, which neither the argv-literal derive nor the <x>.test.sh -> <x>.sh stem convention reaches.
AFFECTED_PLUGINS_SOLEUR_SKILLS_POSTMERGE_TEST_PLAN_AGENT_STEPS_TEST_SH_PATHS=(
  "plugins/soleur/skills/postmerge/scripts/plan-agent-steps.sh"
  "plugins/soleur/skills/postmerge/test/plan-agent-steps.test.sh"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "plugins/soleur/test/test-helpers.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_SKILLS_CVE_EXPOSURE_TEST_HOST_STATE_TEST_SH_PATHS=(
  "apps/web-platform/infra/bastion-cloud-init.yml"
  "apps/web-platform/infra/bastion.tf"
  "apps/web-platform/infra/ci-deploy.sh"
  "apps/web-platform/infra/cloud-init-registry.yml"
  "apps/web-platform/infra/host-kernel-marker.test.sh"  # km_census reads its BKM= line and bastion_parity call
  "apps/web-platform/infra/inngest-bootstrap.sh"
  "apps/web-platform/infra/server.tf"
  "apps/web-platform/infra/variables.tf"
  "glob:apps/web-platform/infra/*.tf"  # km_census reads every hcloud_server block in infra/*.tf
  "plugins/soleur/skills/cve-exposure/SKILL.md"
  "plugins/soleur/skills/cve-exposure/references/component-map.md"
  "plugins/soleur/skills/cve-exposure/references/disclosure-and-verdicts.md"
  "plugins/soleur/skills/cve-exposure/scripts/file-gap-issue.sh"
  "plugins/soleur/skills/cve-exposure/scripts/host-state.sh"
  "plugins/soleur/skills/cve-exposure/test/host-state.test.sh"
  "scripts/betterstack-query.sh"
  "scripts/deadman-heartbeat-feeder.sh"
  "scripts/image-cve-scan.sh"
  "scripts/lib/betterstack-read-classify.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_SKILLS_CONSTRAINT_SCAFFOLD_TEST_BITE_PROOF_TEST_SH_PATHS=(
  "package.json"  # plugins/soleur/skills/constraint-scaffold/test/bite-proof.test.sh:21
  "plugins/soleur/skills/constraint-scaffold/test/bite-proof.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_SKILLS_EVAL_HARNESS_TEST_EVAL_GATE_TEST_SH_PATHS=(
  "README.md"  # plugins/soleur/skills/eval-harness/test/eval-gate.test.sh:38
  "plugins/soleur/agents/support/ticket-triage.md"  # plugins/soleur/skills/eval-harness/test/eval-gate.test.sh:30
  "plugins/soleur/skills/eval-harness/test/eval-gate.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_SKILLS_LINEAR_FETCH_TEST_PARITY_TEST_SH_PATHS=(
  ".github/workflows/pr-quality-guards.yml"  # plugins/soleur/skills/linear-fetch/test/parity.test.sh:26
  "plugins/soleur/skills/linear-fetch/test/parity.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_BEARER_FETCH_TEST_SH_PATHS=(
  "plugins/soleur/scripts/lib/bearer-fetch.sh"  # SUT (plugins/soleur/test/bearer-fetch.test.sh:32)
  "plugins/soleur/test/bearer-fetch.test.sh"
  "scripts/lib/bearer-curl.sh"  # real read: the env -u list parity test (plugins/soleur/test/bearer-fetch.test.sh:292)
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
# plugins/soleur/test/ci-buildx-mirror-pin.test.sh (#14288 Guard 1 unit) — synthetic trees plus one integration
# row over copies of the real setup-buildx workflows; the tracked-tree property is the -live label in
# ALWAYS_ON_SUITES (CTO T1). Selected by the prefix edges a setup-buildx step can live under.
AFFECTED_PLUGINS_SOLEUR_TEST_CI_BUILDX_MIRROR_PIN_TEST_SH_PATHS=(
  ".github/actions/"
  ".github/workflows/"  # row 23 copies ci.yml, reusable-release.yml, build-inngest-config-bundle.yml, egress-chain-measure.yml
  "plugins/soleur/test/ci-buildx-mirror-pin.test.sh"
  "plugins/soleur/test/lib/buildx-pins-yaml.py"  # SUT (YAML enumerator)
  "plugins/soleur/test/lib/check-buildx-pins.sh"  # SUT
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_CI_HEAD_VERDICT_TEST_SH_PATHS=(
  ".github/workflows/ci.yml"  # plugins/soleur/test/ci-head-verdict.test.sh:111
  "plugins/soleur/test/ci-head-verdict.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_CLOUDFLARE_READONLY_TEST_SH_PATHS=(
  "apps/web-platform/infra/seo-config-rules.tf"  # real read: snapshot pin counts rules{}/ssl= against the SUT header (#10479 drift pin)
  "knowledge-base/engineering/operations/runbooks/origin-tls-strict-flip.md"  # real read: the wrapper-to-recipe link row extracts the R2 recipe (#12846)
  "plugins/soleur/scripts/cloudflare-readonly.sh"  # SUT
  "plugins/soleur/test/cloudflare-readonly.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_CLOUD_INIT_STRIP_HELPERS_MUTATION_TEST_SH_PATHS=(
  "apps/web-platform/.dockerignore"  # plugins/soleur/test/cloud-init-strip-helpers-mutation.test.sh:93
  "apps/web-platform/Dockerfile"  # plugins/soleur/test/cloud-init-strip-helpers-mutation.test.sh:93
  "plugins/soleur/test/cloud-init-strip-helpers-mutation.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_CODEQL_MAIN_ALERT_GATE_TEST_SH_PATHS=(
  ".github/workflows/codeql-main-alert-gate.yml"  # plugins/soleur/test/codeql-main-alert-gate.test.sh:41
  "plugins/soleur/test/codeql-main-alert-gate.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_CODEQL_MAIN_ALERT_GATE_WORKFLOW_WIRING_TEST_SH_PATHS=(
  ".github/workflows/codeql-main-alert-gate.yml"  # plugins/soleur/test/codeql-main-alert-gate-workflow-wiring.test.sh:2
  "plugins/soleur/test/codeql-main-alert-gate-workflow-wiring.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_CODEQL_TO_ISSUES_SWEEP_WIRING_TEST_SH_PATHS=(
  ".github/workflows/codeql-to-issues.yml"  # plugins/soleur/test/codeql-to-issues-sweep-wiring.test.sh:25
  "plugins/soleur/test/codeql-to-issues-sweep-wiring.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_DEPLOY_ARM_TEST_SH_PATHS=(
  ".github/workflows/web-platform-release.yml"  # plugins/soleur/test/deploy-arm.test.sh:29
  "plugins/soleur/test/deploy-arm.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_DESTRUCTIVE_COMMAND_GUARD_HOOK_TEST_SH_PATHS=(
  ".claude/hooks/README.md"  # plugins/soleur/test/destructive-command-guard-hook.test.sh:1029
  "knowledge-base/engineering/architecture/decisions/ADR-277-plugin-destructive-command-guard.md"  # real read: the bound-deadline tail row (destructive-command-guard-hook.test.sh)
  "plugins/soleur/test/destructive-command-guard-hook.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
# plugins/soleur/test/review-seat-guard-hook.test.sh — its `find .` / `git ls-files` text is row DATA fed to the
# hook on stdin, never run; the suite reads only the files below (ADR-339).
AFFECTED_PLUGINS_SOLEUR_TEST_REVIEW_SEAT_GUARD_HOOK_TEST_SH_PATHS=(
  "plugins/soleur/hooks/review-seat-guard.sh"
  "plugins/soleur/hooks/lib/shell-argv.pl"
  "plugins/soleur/hooks/destructive-command-guard.sh"
  "plugins/soleur/test/fixtures/review-seat-envelope.json"
  "plugins/soleur/test/review-seat-guard-probe.sh"
  "plugins/soleur/test/review-seat-guard-hook.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_DESTRUCTIVE_COMMAND_GUARD_MUTATION_TEST_SH_PATHS=(
  ".claude/hooks/README.md"  # plugins/soleur/scripts/admin-merge-ready.test.sh:344
  "knowledge-base/engineering/architecture/decisions/ADR-277-plugin-destructive-command-guard.md"  # ratchet coverage, one hop: the mutation suite names the hook suite, whose bound-deadline tail row reads the ADR (its own runs use a scratch copy and never select that row)
  "plugins/soleur/test/destructive-command-guard-mutation.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_GITLEAKS_RULES_TEST_SH_PATHS=(
  ".gitleaks.toml"  # plugins/soleur/test/gitleaks-rules.test.sh:2
  ".gitleaksignore"  # real read: T12b pins no doppler-cli-local-file fingerprint
  # Real read: T13 git check-ignore reads every tracked .gitignore. Dir-anchored
  # `glob:<top-dir>/**.gitignore` rows in the form the #11810 block documents
  # (never the recursive root `**` spellings). Same root list as the #11810
  # block in AFFECTED_CLAUDE_HOOKS_GREP_Q_PIPE_GUARD_TEST_SH_PATHS; the th6
  # census in scripts/test-all-affected.test.sh checks both against the live
  # top-level roots, so a NEW top-level dir reds there until re-enumerated.
  ".gitignore"
  "glob:.agents/**.gitignore"
  "glob:.claude/**.gitignore"
  "glob:.claude-plugin/**.gitignore"
  "glob:.codex/**.gitignore"
  "glob:.cursor-plugin/**.gitignore"
  "glob:.devin/**.gitignore"
  "glob:.github/**.gitignore"
  "glob:.grok/**.gitignore"
  "glob:LICENSES/**.gitignore"
  "glob:apps/**.gitignore"
  "glob:bin/**.gitignore"
  "glob:docs/**.gitignore"
  "glob:infra/**.gitignore"
  "glob:knowledge-base/**.gitignore"
  "glob:packages/**.gitignore"
  "glob:plugins/**.gitignore"
  "glob:scripts/**.gitignore"
  "glob:spike/**.gitignore"
  "glob:test/**.gitignore"
  "glob:tests/**.gitignore"
  "glob:todos/**.gitignore"
  "plugins/soleur/test/gitleaks-rules.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_HEALTH_COLO_FALSIFICATION_TEST_SH_PATHS=(
  "knowledge-base/engineering/operations/runbooks/origin-tls-strict-flip.md"  # real read: the recipe and recorded-outputs marker blocks (CTO D3, #12846)
  "plugins/soleur/test/fixtures/health-colo-falsification/"  # the synthetic base fixture every case patches
  "plugins/soleur/test/health-colo-falsification.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_HOLD_GATE_EVAL_TEST_SH_PATHS=(
  "knowledge-base/engineering/operations/runbooks/legal-acceptance-note-read.md"  # real read: the runbook wording pin (plugins/soleur/test/hold-gate-eval.test.sh:914)
  "plugins/soleur/scripts/lib/bearer-fetch.sh"  # sourced by the SUT and copied into the mutant sandboxes (plugins/soleur/test/hold-gate-eval.test.sh:1375)
  "plugins/soleur/skills/ship/scripts/hold-gate-eval.sh"  # SUT
  "plugins/soleur/test/hold-gate-eval.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_LEFTHOOK_TYPECHECK_HEAP_TEST_SH_PATHS=(
  "lefthook.yml"  # plugins/soleur/test/lefthook-typecheck-heap.test.sh:2
  "plugins/soleur/test/lefthook-typecheck-heap.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_MERGE_QUEUE_STALL_CHECK_TEST_SH_PATHS=(
  ".github/workflows/merge-queue-stall-check.yml"  # plugins/soleur/test/merge-queue-stall-check.test.sh:2
  "infra/github/ruleset-ci-required.tf"  # plugins/soleur/test/merge-queue-stall-check.test.sh:14
  "plugins/soleur/test/merge-queue-stall-check.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_GIT_DATA_ROOT_KEY_STATE_ACCOUNT_TEST_SH_PATHS=(
  ".github/workflows/apply-git-data-root-key.yml"  # SUT: the init step's endpoint notice (#13199 P3)
  "plugins/soleur/test/git-data-root-key-state-account.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_R2_CLA_EVIDENCE_MOVE_TEST_SH_PATHS=(
  "plugins/soleur/test/r2-cla-evidence-move.test.sh"
  "scripts/r2-cla-evidence-move.sh"  # SUT: the #13199 P6 soleur-cla-evidence R2 move & provenance wrapper
  "apps/cla-evidence/scripts/cla-archival-anchor.sh"  # real producer invoked in CE18b for chain-anchor parity (#13779)
  "knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md"  # real read: CE37 runbook parity
  "apps/cla-evidence/freetsa/cacert.pem"  # real read: offline openssl ts -verify CA
  "apps/cla-evidence/freetsa/tsa.crt"  # real read: offline openssl ts -verify TSA
  "apps/cla-evidence/scripts/fixtures/manifest.jsonl"  # real read: CE18/CE19 committed FreeTSA fixture
  "apps/cla-evidence/scripts/fixtures/response.tsr"  # real read: CE18/CE19 committed FreeTSA fixture
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_R2_LUKS_HEADER_MOVE_TEST_SH_PATHS=(
  "plugins/soleur/test/r2-luks-header-move.test.sh"
  "scripts/r2-luks-header-move.sh"  # SUT: the #13199 P5 LUKS header move & restore-proof wrapper
  "knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md"  # real read: LH29 runbook parity
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_R2_MINT_RECEIVE_TEST_SH_PATHS=(
  "plugins/soleur/test/r2-mint-receive.test.sh"
  "scripts/r2-mint-receive.py"  # SUT: the one-shot R2 mint receiver (#13199 P4, Guard 4); the suite's only recursive grep walks its own fixture root, never the tree
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_R2_P4_FENCE_TEST_SH_PATHS=(
  "plugins/soleur/test/r2-p4-fence.test.sh"
  "scripts/r2-p4-fence.sh"  # SUT: the P4 fence script (#13199 P4, Guard 6)
  "scripts/r2-state-move.sh"  # real read: TD2 per-mode say() parity
  "knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md"  # real read: FH3 runbook parity
  ".github/"  # real read: CZ.* census grep over workflows/actions
  "scripts/"  # real read: CZ.* census grep over scripts
  "apps/"  # real read: CZ.* census grep over apps
  "plugins/soleur/skills/"  # real read: CZ.* census grep over skills
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_R2_STATE_MOVE_TEST_SH_PATHS=(
  "plugins/soleur/test/r2-state-move.test.sh"
  "scripts/r2-state-move.sh"  # SUT: the copy-and-proof wrapper (#13199 P3)
  "knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md"  # real read: row 49 launch-line pin
  "apps/web-platform/infra/git-data-root-key/main.tf"  # real read: the wire row (endpoints.s3 equals SOLEUR_HOST)
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_R2_STATE_PAIR_TEST_SH_PATHS=(
  "plugins/soleur/test/r2-state-pair.test.sh"
  "scripts/r2-state-pair.sh"  # SUT: retain, canary and flip of the Tier-B state pair (#14331 O1)
  "scripts/r2-state-move.sh"  # real read: endpoint line, shared bucket line and http_date_epoch parity
  "scripts/r2-mint-receive.py"  # real read: the redirecting-variable list
  "glob:apps/**.tf"  # real read: every tracked *.tf, for the bucket names
  "glob:infra/**.tf"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_SHELL_ARGV_PARITY_TEST_SH_PATHS=(
  ".claude/hooks/lib/filing-shape.pl"  # plugins/soleur/test/shell-argv-parity.test.sh:8
  "plugins/soleur/test/shell-argv-parity.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_SPEC_KIT_INTAKE_TEST_SH_PATHS=(
  "knowledge-base/project/specs/"  # feature spec read; the plan-step needle is charged as this directory
  "plugins/soleur/scripts/spec-kit-intake.sh"  # SUT
  "plugins/soleur/skills/brainstorm/SKILL.md"  # caller pin
  "plugins/soleur/skills/plan/SKILL.md"  # caller pin
  "plugins/soleur/skills/plan/references/spec-kit-intake.md"  # intake reference
  "plugins/soleur/test/spec-kit-intake.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_TECHNICAL_RULING_GATE_TEST_SH_PATHS=(
  "AGENTS.rules.md"  # plugins/soleur/test/technical-ruling-gate.test.sh:36
  "plugins/soleur/test/technical-ruling-gate.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_ZOT_IMAGE_MIRROR_PUBLISH_TEST_SH_PATHS=(
  ".github/workflows/zot-image-mirror.yml"  # plugins/soleur/test/zot-image-mirror-publish.test.sh:3
  "plugins/soleur/test/zot-image-mirror-publish.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_SCRIPTS_CLA_STARTUP_FAILURE_CHECK_PATHS=(
  "scripts/actions-event-policy-canonical.json"  # scripts/cla-startup-failure-check.test.sh canonical pin (#13457; #13480 edits only this file)
  "scripts/cla-startup-failure-check.sh"
  "scripts/cla-startup-failure-check.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_SCRIPTS_COMPOUND_PROMOTE_PATHS=(
  "glob:scripts/*learning-retrieval-bench*.sh"  # real read; exact-file spelling would reveal 13 accept rows; anchor churn 9 commits/90d
  "scripts/compound-promote.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_SCRIPTS_FOLLOWTHROUGHS_CI_PUSH_DEDUPE_SOAK_9512_PATHS=(
  ".github/workflows/ci.yml"  # scripts/followthroughs/ci-push-dedupe-soak-9512.test.sh:78
  ".github/workflows/web-platform-release.yml"  # plugins/soleur/scripts/merge-effect-class.test.sh:253
  "scripts/followthroughs/ci-push-dedupe-soak-9512.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_SCRIPTS_FOLLOWTHROUGH_VARQ_BAN_PATHS=(
  "glob:scripts/*sweep-followthroughs*.sh"  # real read; anchor churn 11 commits/90d
  "scripts/betterstack-query.sh"  # scripts/lint-followthrough-varq-ban.test.sh:441
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
  "scripts/lint-followthrough-varq-ban.test.sh"
  "knowledge-base/project/specs/archive/20260813-114111-feat-one-shot-7489-7490-marketplace-retire-delivery-followups/upstream-reports.md"  # plugin-delivery-canary-7490.sh:123 [[ -r ]]; :128 grep -c
)
AFFECTED_SCRIPTS_INFRA_DRIFT_AUTOCLOSE_PATHS=(
  ".github/workflows/apply-deploy-pipeline-fix.yml"  # scripts/infra-drift-autoclose.test.sh:24
  "scripts/infra-drift-autoclose.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)
AFFECTED_SCRIPTS_PROD_VERSION_DRIFT_CHECK_PATHS=(
  "apps/web-platform/infra/sentry/cron-monitors.tf"  # scripts/prod-version-drift-check.test.sh:46
  ".github/workflows/web-platform-release.yml"  # scripts/prod-version-drift-check.test.sh:45
  ".github/workflows/scheduled-prod-version-drift.yml"  # scripts/prod-version-drift-check.test.sh:44
  ".github/workflows/ci.yml"  # scripts/prod-version-drift-check.test.sh:1606
  "apps/web-platform/test/server/inngest/pruned-monitor-slugs.ts"
  "scripts/prod-version-drift-check.test.sh"             # self-inclusion
  "scripts/lib/test-affected-paths.sh"                   # THIS FILE
)

# scripts/image-cve-triage — the script under test execs the default reader at
# image-cve-triage.sh:66 (QUERY="${IMAGE_CVE_QUERY_SCRIPT:-$REPO_ROOT/scripts/
# betterstack-query.sh}"), so a reader change must select the suite.
AFFECTED_SCRIPTS_IMAGE_CVE_TRIAGE_PATHS=(
  "scripts/betterstack-query.sh"
  "scripts/image-cve-triage.sh"                        # self-inclusion
  "scripts/lib/test-affected-paths.sh"                 # THIS FILE
)

# tests/hooks/drop-sentinel-parity — parity over the producer/consumer file sets
# it enumerates internally (PRODUCER_FILES / CONSUMER_FILES).
AFFECTED_SCRIPTS_TEST_ALL_PR_BATTERY_GATE_PATHS=(
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
  "scripts/suite-shard-legs-heavy.tsv"  # plugins/soleur/test/main-health-monitor-workflow.test.sh:764
  "scripts/suite-shard-legs.tsv"  # plugins/soleur/test/main-health-monitor-workflow.test.sh:763
  "scripts/test-all-pr-battery-gate.test.sh"
)
AFFECTED_SCRIPTS_ZOT_RESTART_LOOP_ALARM_SCRUB_PATHS=(
  "apps/web-platform/infra/cloud-init-registry.yml"  # scripts/zot-restart-loop-alarm-scrub.test.sh:34
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
  "scripts/zot-restart-loop-alarm-scrub.test.sh"
)
AFFECTED_TESTS_COMMANDS_SYNC_PRODUCER_REACHABILITY_PATHS=(
  "plugins/soleur/commands/sync.md"  # tests/commands/test-sync-producer-reachability.sh:24
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
  "tests/commands/test-sync-producer-reachability.sh"
)
AFFECTED_TESTS_HOOKS_DROP_SENTINEL_PARITY_PATHS=(
  ".claude/hooks/lib/incidents.sh"
  ".claude/hooks/agent-token-tee.sh"
  ".claude/hooks/skill-invocation-logger.sh"
  "scripts/rule-metrics-aggregate.sh"
  "scripts/skill-freshness-aggregate.sh"
  "plugins/soleur/skills/compound/scripts/token-efficiency-report.sh"
  "tests/hooks/test_drop_sentinel_parity.sh"      # self-inclusion
  "scripts/lib/test-affected-paths.sh"            # THIS FILE
)

# tests/scripts/apply-github-infra-mint-shape (#9360) — shape pins over the one
# workflow job it reads through a $REPO_ROOT-built path, which no derivation
# channel reaches; its name stem maps to no script.
AFFECTED_TESTS_SCRIPTS_APPLY_GITHUB_INFRA_MINT_SHAPE_PATHS=(
  ".github/workflows/apply-github-infra.yml"
  ".github/actions/mint-infra-app-token/"
  "scripts/verify-ruleset-required-checks.sh"             # #9362: the gate it drives
  "scripts/lib/canonicalize-required-status-checks.sh"    # #9362: the projection the gate shares
  "scripts/ci-required-ruleset-canonical-required-status-checks.json"      # #9362: gate input
  "scripts/ci-cla-required-ruleset-canonical-required-status-checks.json"  # #9362: gate input
  "tests/scripts/fixtures/tfplan-real-ruleset-baseline.json"               # #9362: the real plan capture the rows are built from
  ".github/actions/infra-credentials/"                    # #9362: the loader that supplies every Terraform input the apply now takes
  "infra/github/"                                         # #9362: the rulesets the gated addresses must cover (G2c)
  "tests/scripts/lib/destroy-guard-filter.jq"  # tests/scripts/test-apply-github-infra-mint-shape.sh:140
  "tests/scripts/test-apply-github-infra-mint-shape.sh"  # self-inclusion
  "scripts/lib/test-affected-paths.sh"                    # THIS FILE
)

# apps/cla-evidence/scripts/_r2-sigv4-curl.test.sh (#9756) — a corpus walker: its set-identity rows read every
# shell file under apps/cla-evidence for a curl that carries `--aws-sigv4` or `-u`/`--user`, so any shell edit
# there is its subject (the glob edge), not only the helper it is named for.
AFFECTED_APPS_CLA_EVIDENCE_SCRIPTS__R2_SIGV4_CURL_TEST_SH_PATHS=(
  "glob:apps/cla-evidence/**.sh"
  "scripts/lib/bearer-curl.sh"
  "scripts/lib/test-affected-paths.sh"                    # THIS FILE
)

AFFECTED_APPS_CLA_EVIDENCE_SCRIPTS_TIMESTAMP_TEST_SH_PATHS=(
  "apps/cla-evidence/scripts/timestamp.test.sh"
  ".github/workflows/cla-evidence-timestamp.yml"  # SUT: Guard 4 Build manifest regression tests
  "apps/cla-evidence/freetsa/cacert.pem"  # real read: offline openssl ts -verify CA
  "apps/cla-evidence/freetsa/tsa.crt"  # real read: offline openssl ts -verify TSA
  "apps/cla-evidence/scripts/fixtures/manifest.jsonl"  # real read: TS17 committed FreeTSA fixture
  "apps/cla-evidence/scripts/fixtures/response.tsr"  # real read: TS17 committed FreeTSA fixture
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)

# apps/cla-evidence/scripts/bootstrap-r2-probe.test.sh (#9756) — executes the real infra/bootstrap.sh (named only
# through a script-dir-relative cd, which no derivation channel reaches) with the helper and the two scripts it sources.
AFFECTED_APPS_CLA_EVIDENCE_SCRIPTS_BOOTSTRAP_R2_PROBE_TEST_SH_PATHS=(
  "apps/cla-evidence/infra/bootstrap.sh"
  "apps/cla-evidence/scripts/_r2-sigv4-curl.sh"
  "apps/cla-evidence/scripts/_cf-admin-token.sh"
  "apps/cla-evidence/scripts/_r2-endpoint.sh"
  "scripts/lib/test-affected-paths.sh"                    # THIS FILE
)

# Suites the repo-wide-idiom census arm flags (their fixture code walks a tree)
# whose real subject is a narrow SUT set, declared here rather than always-on:
# the scan is scoped, so the edges are honest.

# .claude/hooks/lib/context-sanitize.test.sh (#10395) — corpus walker: the drift
# sentinel greps every production file under .claude/hooks/ and plugins/soleur/
# for raw `tr -d` strips, so any file in those trees is its subject. Directory
# entries are prefix edges; the scan is exactly those two trees.
AFFECTED_CLAUDE_HOOKS_LIB_CONTEXT_SANITIZE_TEST_SH_PATHS=(
  ".claude/hooks/"
  "plugins/soleur/"
  "scripts/lib/test-affected-paths.sh"            # THIS FILE
)

AFFECTED_CLAUDE_HOOKS_GREP_REWRITE_TEST_SH_PATHS=(
  ".claude/hooks/grep-rewrite.sh"
  ".claude/hooks/grep-rewrite.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_CLAUDE_HOOKS_HOOK_INPUT_CONTRACT_TEST_SH_PATHS=(
  ".claude/hooks/grep-rewrite.sh"
  ".claude/hooks/guardrails.sh"
  ".claude/hooks/hook-input-contract.test.sh"
  "AGENTS.md"
  "scripts/lib/test-affected-paths.sh"
  "scripts/retired-rule-ids.txt"
  "scripts/rule-metrics-aggregate.sh"  # .claude/hooks/hook-input-contract.test.sh:886
)
# .claude/hooks/hook-suite-dep-unresolved.test.sh (#8616) — runs every guarded hook suite
# with one tool off PATH; its pair population is derived from the `.claude/hooks/` roots of
# test-all.sh's SUITE_GLOBS plus its own EXTRA_PAIRED_SUITES list, and its static sweep greps
# every non-hook runner glob plus scripts/*.test.sh, scripts/followthroughs/*.test.sh,
# tests/scripts/*.sh and the discoverability probes for SKIP+exit 0 (#8773 widened it).
# A directory entry is a prefix edge under the substring match.
AFFECTED_CLAUDE_HOOKS_HOOK_SUITE_DEP_UNRESOLVED_TEST_SH_PATHS=(
  ".claude/hooks/"
  "scripts/test-all.sh"
  "scripts/lib/test-affected-paths.sh"
  "glob:plugins/soleur/test/*.test.sh"
  "glob:plugins/soleur/skills/*/test/*.test.sh"
  "glob:plugins/soleur/scripts/*.test.sh"
  "glob:apps/cla-evidence/scripts/*.test.sh"
  "glob:apps/web-platform/scripts/*.test.sh"
  "glob:apps/web-platform/scripts/lib/*.test.sh"
  "glob:scripts/lib/*.test.sh"
  "glob:scripts/*.test.sh"
  "glob:scripts/followthroughs/*.test.sh"
  "glob:tests/scripts/*.sh"
  "glob:tests/scripts/argv-bearer-sweep/*.sh"
  "scripts/context-reviewed-gate-discoverability.sh"
  "scripts/hook-input-fault-discoverability-probe.sh"
  "scripts/resend-alert-path-discoverability.sh"
)
AFFECTED_CLAUDE_HOOKS_PKILL_SELF_MATCH_GUARD_TEST_SH_PATHS=(
  ".claude/hooks/pkill-self-match-guard.sh"
  ".claude/hooks/pkill-self-match-guard.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_CLAUDE_HOOKS_POST_DISPATCH_WATCH_GATE_TEST_SH_PATHS=(
  ".claude/hooks/post-dispatch-watch-gate.sh"
  ".claude/hooks/post-dispatch-watch-gate.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_CLAUDE_HOOKS_PRE_MERGE_REBASE_TEST_SH_PATHS=(
  ".claude/hooks/pre-merge-rebase.sh"
  ".claude/hooks/lib/sh-tok.pl"  # the gate's tokenizer, run by pre-merge-rebase.sh
  ".claude/hooks/pre-merge-rebase.test.sh"
  # sourced by .claude/hooks/lib/incidents.sh:34-38 when present (boundary-regex provider)
  "plugins/soleur/scripts/lib/wrapper-boundary.sh"
  "scripts/lib/rule-metrics-constants.sh"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_CLAUDE_HOOKS_RULE_INCIDENT_MARKER_CAPTURE_TEST_SH_PATHS=(
  ".claude/hooks/rule-incident-marker-capture.sh"
  ".claude/hooks/rule-incident-marker-capture.test.sh"
  "AGENTS.md"
  "scripts/lib/test-affected-paths.sh"
  "scripts/migrated-rule-ids.txt"  # .claude/hooks/rule-incident-marker-capture.test.sh:312
  "scripts/retired-rule-ids.txt"
  "scripts/rule-metrics-aggregate.sh"  # .claude/hooks/rule-incident-marker-capture.test.sh:109
)
AFFECTED_CLAUDE_HOOKS_SKILL_CONTEXT_QUERIES_TEST_SH_PATHS=(
  ".claude/hooks/skill-context-queries.sh"
  ".claude/hooks/skill-context-queries.test.sh"
  "plugins/soleur/skills/frontend-design/SKILL.md"  # .claude/hooks/skill-context-queries.test.sh:154
  "scripts/lib/test-affected-paths.sh"
)
# plugins/soleur/test/real-sdk-ask-probe-workflow.test.sh (#10111) — reads the file LIST (git ls-files) to
# check the push-filter classification table, so its scan is scoped to the probe's files rather than the
# whole tree; the subject is the workflow, the probe, the runner, the budget lib, the option-gate import
# set, the ADR-284 amendment and the two required-checks lists it must stay out of.
AFFECTED_PLUGINS_SOLEUR_TEST_REAL_SDK_ASK_PROBE_WORKFLOW_TEST_SH_PATHS=(
  ".github/workflows/scheduled-real-sdk-ask-probe.yml"
  "apps/web-platform/scripts/dev-probe-destroy-ask.ts"
  "apps/web-platform/scripts/lib/probe-budget.ts"
  "apps/web-platform/scripts/real-sdk-ask-probe.sh"
  "apps/web-platform/server/permission-callback.ts"
  "infra/github/ruleset-ci-required.tf"
  "knowledge-base/engineering/architecture/decisions/ADR-284-hosted-bash-must-ask-lane-for-destroy-families.md"
  "apps/web-platform/lib/safety/redaction-allowlist.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/lib/support-handoff.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/lib/types.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/agent-env.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/agent-runner-query-options.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/agent-runner-sandbox-config.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/approval/gate-flow.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/approval/gate-types.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/approval/ops.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/approval/tools.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/destroy-ask-classifier.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/destroy-ask-lane.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/logger.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/notifications.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/observability.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/permission-callback-bash-batch.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/permission-log.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/review-gate.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/safe-bash.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/sandbox-hook.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/sandbox.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/support-directive.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/support-escalation.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/tool-path-checker.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/tool-pattern-checker.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/tool-tiers.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "apps/web-platform/server/workspace-mode.ts"  # delete-sensitive: TABLE-STALE / UNRESOLVED-IMPORT red the suite on a delete or rename (#11647 review)
  "plugins/soleur/test/real-sdk-ask-probe-workflow.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/required-checks.txt"
)

# The `test/` TypeScript suite — same SUT as the hook's own .test.sh above.
AFFECTED_TESTS_SCRIPTS_DESTROY_GUARD_COUNTER_WEB_PLATFORM_PATHS=(
  ".github/workflows/infra-validation.yml"  # plugins/soleur/test/main-health-monitor-workflow.test.sh:48
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
  "tests/scripts/test-destroy-guard-counter-web-platform.sh"
)
# tests/scripts/test-keyward-mint-browser.sh (#13799): the pinned mint/revoke bodies and their manifest under
# apps/keyward/bin/, the README that cites the sink pin, the archived p5 sink and its pin, and the archived
# phase0-measurements.md that the LEGACY parity row reads.
AFFECTED_TESTS_SCRIPTS_KEYWARD_MINT_BROWSER_PATHS=(
  "apps/keyward/bin/"
  "apps/keyward/README.md"
  "knowledge-base/project/specs/archive/20261127-221105-feat-one-shot-12931-phase5-token-remint/"
  "knowledge-base/project/specs/archive/20261209-133220-feat-one-shot-13799-keyward-dedicated-cf-account/phase0-measurements.md"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
  "tests/scripts/test-keyward-mint-browser.sh"
)
AFFECTED_TESTS_SCRIPTS_INNGEST_HOST_SHAPE_GATE_PATHS=(
  ".github/workflows/apply-web-platform-infra.yml"  # tests/scripts/test-inngest-host-shape-gate.sh:3
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
  "tests/scripts/test-inngest-host-shape-gate.sh"
)
AFFECTED_TEST_PRE_MERGE_REBASE_PATHS=(
  ".claude/hooks/pre-merge-rebase.sh"
  ".claude/hooks/lib/sh-tok.pl"  # the gate's tokenizer, run by pre-merge-rebase.sh
  "test/pre-merge-rebase.test.ts"
  "scripts/lib/test-affected-paths.sh"
)
# The other root `test/` bun suites (#9307). Their only derived edge used to be the
# bare `test` command word of `bun test <file>`, which resolved to the repo-root
# test/ directory and MASKED that they carried no real edge at all: they selected
# only when a diff path happened to contain "test", and not when their SUT changed.
AFFECTED_TEST_X_COMMUNITY_PATHS=(
  "plugins/soleur/skills/community/scripts/"
  "test/x-community.test.ts"
  "test/helpers/test-handle-response.sh"
  "test/helpers/test-check-metrics-anomaly.sh"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_TEST_LINKEDIN_COMMUNITY_PATHS=(
  "plugins/soleur/skills/community/scripts/"
  "test/linkedin-community.test.ts"
  "test/helpers/test-handle-response-linkedin.sh"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_TEST_CONTENT_PUBLISHER_PATHS=(
  "scripts/content-publisher.sh"
  "test/content-publisher.test.ts"
  "test/helpers/"
  "scripts/lib/test-affected-paths.sh"
)
# scripts/test-affected-kb-consumers (#9307) — the dropped-consumer ratchet for the demotions
# below. #9763 withdrew it from ALWAYS_ON: its read set is the registration corpus itself PLUS the
# knowledge-base/ tree (the ADR-242 decision-19 hedge was "unbounded kb reads"), so knowledge-base/
# is declared here — a kb diff selects it like the corpus inputs do. This array is RETAINED for
# pre-push-ratchet-lane arm 21, which pins the lane's KB_CONSUMERS_INPUTS to it; do not delete it.
AFFECTED_SCRIPTS_TEST_AFFECTED_KB_CONSUMERS_PATHS=(
  ".github/scripts/test/run-all.sh"  # plugins/soleur/test/git-fixture-containment.test.sh:38
  "apps/web-platform/package-lock.json"  # plugins/soleur/test/pr-overlap-preflight.test.sh:828
  "apps/web-platform/infra/doppler-config-inventory.txt"  # plugins/soleur/test/token-drift-workflow-causes.test.sh:56
  "apps/web-platform/infra/cloud-init.yml"  # plugins/soleur/test/ship-deploy-pipeline-fix-gate.test.ts:197
  ".gitignore"  # plugins/soleur/scripts/emit-decision.test.sh:74
  ".github/workflows/scheduled-terraform-drift.yml"  # plugins/soleur/test/token-drift-workflow-causes.test.sh:3
  ".github/workflows/ci.yml"  # plugins/soleur/scripts/admin-merge-ready.test.sh:346
  ".github/workflows/apply-web-platform-infra.yml"  # plugins/soleur/scripts/delegation-verify.test.sh:386
  ".github/workflows/workspaces-luks-recut.yml"  # plugins/soleur/test/terraform-target-parity.test.ts + web-host-escrow-preflight-census.test.ts (#13782)
  "apps/web-platform/infra/webhook-tls.tf"  # plugins/soleur/test/terraform-target-parity.test.ts BRIDGE_REACHED (#13782)
  ".github/workflows/apply-deploy-pipeline-fix.yml"  # plugins/soleur/test/ship-deploy-pipeline-fix-gate.test.ts:24
  ".github/actions/cf-tunnel-ssh-bridge/action.yml"  # plugins/soleur/scripts/admin-merge-ready.test.sh:345
  "apps/web-platform/vitest.config.ts"  # plugins/soleur/scripts/affected-tests.test.sh:1627
  "apps/web-platform/test/repo-wide-containment.test.ts"  # AFFECTED_SCRIPTS_TEST_AFFECTED_KB_CONSUMERS_PATHS
  "apps/web-platform/test/global-setup-git-tripwire.ts"  # scripts/lib/test-affected-paths.sh:3022
  "apps/web-platform/scripts/vitest-related.sh"  # scripts/lib/test-affected-paths.sh:1026
  "glob:scripts/*test-all-affected.test*.sh"  # real read; exact-file spelling would reveal 72 accept rows; anchor churn 41 commits/90d
  "glob:scripts/*lint-orphan-test-suites.test*.sh"  # real read; exact-file spelling would reveal 13 accept rows; anchor churn 16 commits/90d
  "glob:scripts/*lint-orphan-test-suites*.sh"  # real read; anchor churn 24 commits/90d
  "glob:scripts/*guard-vacuity-floor.test*.sh"  # real read; anchor churn 122 commits/90d
  "glob:scripts/*battery-tag-authorship.test*.sh"  # real read; exact-file spelling would reveal 19 accept rows
  "glob:scripts/*battery-tag-authorship-mutations.test*.sh"  # real read; exact-file spelling would reveal 15 accept rows
  "glob:apps/web-platform/infra/*run-registered-suites*.sh"  # real read; exact-file spelling would reveal 22 accept rows; anchor churn 31 commits/90d
  "knowledge-base/"
  "scripts/test-affected-kb-consumers.test.sh"
  "scripts/suite-exit-class-parity.test.sh"  # scripts/lib/test-affected-paths.sh:3211
  "scripts/registry-restore-from-ghcr.sh"  # scripts/lib/test-affected-paths.sh:1622
  "scripts/registry-pull-path-health.sh"  # AFFECTED_SCRIPTS_TEST_AFFECTED_KB_CONSUMERS_PATHS
  "scripts/suite-shard-legs.tsv"  # plugins/soleur/test/main-health-monitor-workflow.test.sh:763
  "scripts/test-affected-kb-consumers.baseline.txt"
  "scripts/test-all.sh"
  "scripts/check-cloudflare-token-drift.test.sh"  # plugins/soleur/test/gitleaks-rules.test.sh:104
  "scripts/check-cloudflare-token-drift.sh"  # plugins/soleur/test/token-drift-workflow-causes.test.sh:55
  "scripts/cf-tunnel-liveness-gate-mutations.test.sh"  # ./scripts/lib/test-relevance-paths.sh:136:# Source of truth
  "plugins/soleur/test/test-helpers.sh"  # plugins/soleur/scripts/delegation-verify.test.sh:27
  "plugins/soleur/test/c4-from-components.test.sh"  # plugins/soleur/test/scripts-shard-runtime-coverage.test.sh:10
  "plugins/soleur/scripts/generate-c4-from-components.ts"  # plugins/soleur/test/c4-canonical.test.ts:8
  "scripts/lib/test-affected-paths.sh"
  "scripts/lib/test-selection-cache.sh"
  "tests/scripts/test-registry-restore-from-ghcr.sh"  # AFFECTED_SCRIPTS_TEST_AFFECTED_KB_CONSUMERS_PATHS
  "tests/scripts/test-registry-pull-path-health.sh"  # AFFECTED_SCRIPTS_TEST_AFFECTED_KB_CONSUMERS_PATHS
  "tests/scripts/test-registry-gate-mutation-battery.sh"  # ./scripts/lib/test-relevance-paths.sh:118:# Source of truth
  "tests/scripts/test-plan-gate-preamble.sh"  # AFFECTED_SCRIPTS_BATTERY_TAG_AUTHORSHIP_PATHS
  "tests/scripts/lib/restore-engine-header.sh"  # scripts/lib/test-affected-paths.sh:1740
  "scripts/zot-mirror-diagnosis.sh"  # scripts/lib/test-affected-paths.sh:4273
)
# scripts/test-affected-derive (#9307) -- the derive in the runner and its bench
# (scripts/affected-prepass-bench.sh: run it with --base <rev> after ANY change to the derive; exit 0 is
# the acceptance contract). Declared rather than always-on: its subject is the runner's derive block and
# the bench, and it reads nothing else, so any other diff has no way to move it.
AFFECTED_SCRIPTS_TEST_AFFECTED_DERIVE_PATHS=(
  "scripts/test-affected-derive.test.sh"
  "scripts/affected-prepass-bench.sh"
  "scripts/test-all.sh"
  "scripts/lib/test-affected-paths.sh"
)
# scripts/test-affected-derive-cache (#9812) — the cross-run derive cache lib and its runner
# integration. Declared rather than always-on for the same reason as its sibling: the SUT is the
# cache lib plus the runner's derive span (extracted by content anchor), and nothing else can move
# its verdict. test-all.sh is a closure leaf, so a lib-only diff reaches this suite ONLY through
# this declaration.
AFFECTED_SCRIPTS_TEST_AFFECTED_DERIVE_CACHE_PATHS=(
  "scripts/test-affected-derive-cache.test.sh"
  "scripts/lib/test-affected-derive-cache.sh"
  "scripts/test-all.sh"
  "scripts/lib/test-affected-paths.sh"
)
# #13762 retro: the workflow-consumer selector battery. Its live rows (L1-L3) read the census registry,
# the runner's enumeration and the changed-path helper, none reached by argv or name-stem derivation.
# The durations edge is spelled `glob:scripts/*suite-durations*.tsv` (the selector reads
# scripts/suite-durations*.tsv): the #9813 grammar requires the literal head before the first `*` to end
# in /, so `glob:scripts/suite-durations*.tsv` is refused by lint-orphan-test-suites.sh.
AFFECTED_SCRIPTS_WORKFLOW_CONSUMER_SUITES_PATHS=(
  "scripts/workflow-consumer-suites.sh"
  "scripts/workflow-consumer-suites.test.sh"
  "scripts/workflow-consumer-census.tsv"
  "glob:scripts/*suite-durations*.tsv"
  "scripts/test-all.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/lib/repo-write-boundary.sh"
  "scripts/lib/test-relevance-paths.sh"
  "scripts/lib/test-suite-lanes.sh"
  "scripts/lib/scratch-root.sh"
  "scripts/lib/test-weight-drift.sh"
  "scripts/lib/test-contention.sh"
  "scripts/lib/affected-glob.sh"
  "scripts/lib/test-affected-derive-cache.sh"
  "scripts/lib/test-selection-cache.sh"
)
# #9400 — the pre-push ratchet lane's Guard Contract suite. The edge set covers
# the lane's own pair, every member argv's file (a member whose semantics move
# must re-run the dispatch battery that invokes it), the hook wiring the lane is
# called from, the scratch-root lib the lane sources, and ci.yml — the parity
# arm reads CI's run: lines as a registration source. Self-inclusion per the
# file-header rule.
AFFECTED_SCRIPTS_PRE_PUSH_RATCHET_LANE_PATHS=(
  "scripts/pre-push-ratchet-lane.sh"
  "scripts/pre-push-ratchet-lane.test.sh"
  "scripts/lib/scratch-root.sh"
  "scripts/lib/affected-glob.sh"
  "scripts/lint-trap-tempfile-ownership.py"
  "scripts/lint-supabase-deprecated-endpoints.sh"
  "scripts/codex-qualification/api_policy.py"
  "scripts/codex-qualification/role_profiles.py"
  "scripts/codex-qualification/test_ownership_exec.py"
  "scripts/codex-qualification/test_resource_ownership.py"
  "scripts/lint-diagnosis-claims.sh"
  "scripts/lint-diagnosis-claims.test.sh"
  "scripts/lint-cve-safe-status.py"
  "scripts/lint-cve-safe-status.test.sh"
  "scripts/alarm-issue-filing-guard.test.sh"
  "scripts/lint-workflow-step-env-refs.py"
  "scripts/plugin-root-anchor-debt.sh"
  "plugins/soleur/test/fixture-relative-assert.test.sh"
  "plugins/soleur/test/fixture-dir-operand-assert.test.sh"
  "plugins/soleur/test/fixture-cd-containment.test.sh"
  "scripts/lint-skill-body-budget.py"
  "scripts/lint-rule-bodies.py"
  "scripts/test-affected-kb-consumers.test.sh"
  "scripts/test-affected-kb-consumers.baseline.txt"
  "scripts/workflow-consumer-suites.sh"  # the workflow-consumers member (arm 28 runs it in the merged scratch)
  "scripts/workflow-consumer-census.tsv"
  "scripts/test-all.sh"
  "scripts/hooks/pre-push"
  "lefthook.yml"
  ".github/workflows/ci.yml"
  "plugins/soleur/test/lib/git-fixture-env.ts"
  "scripts/lib/test-affected-paths.sh"
)
# #12348 (CTO rulings E5, V4 and X16): the lint-cve-safe-status UNIT suite left ALWAYS_ON_SUITES on
# a read-set argument, not on a weight or an inotify recording, so it sits outside both the
# #9763 >10s block and the #9307 audit block below. It runs on synthesized fixtures in temp repos
# plus four named reads (the test-all.sh rows' argv, and the cve-exposure skill's phrase anchors
# in SKILL.md, host-state and the kernel-cadence probe suite), so its verdict changes only when
# one of those files changes. This array is a superset of that read set (it also lists the
# suite's own files and this library), so edge selection runs it whenever its result could
# change and loses no coverage; it stays edge-selected whatever its CI median (V4). The always-on
# corpus property is carried by the -live row (ALWAYS_ON_SUITES) and the guards-ruleset member
# `cve-safe-status`.
AFFECTED_SCRIPTS_LINT_CVE_SAFE_STATUS_PATHS=(
  "scripts/lint-cve-safe-status.py"
  "scripts/lint-cve-safe-status.test.sh"
  "scripts/test-all.sh"
  "plugins/soleur/skills/cve-exposure/SKILL.md"
  "plugins/soleur/skills/cve-exposure/test/host-state.test.sh"
  "scripts/followthroughs/host-kernel-cadence-12008.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
# ALWAYS-ON AUDIT DEMOTIONS (#9307). (Every demotion below was recorded BEFORE the recorder stamped an identity, i.e.
# under idmap=root; they stand as a deliberate exception until the next edit to the suite's edge array, see ADR-242 decision 19. A skipped arm prints SKIP and
# rates its row unreliable; a silent skip is the residual risk.) Each suite below left ALWAYS_ON_SUITES because its
# OBSERVED reads are confined to the paths declared here: it ran serially under an inotify
# open-event recorder (no git-diff/ls-files dependence, no network, no clock, rc 0), and its
# edge set is the cover of what it opened -- a directory whose listing mattered, otherwise
# the exact files. The evidence per suite is in
# knowledge-base/project/specs/archive/20261013-062704-feat-affected-parallel-test-gate/always-on-audit.md; a suite
# is added here only with that evidence (the census linter does not check that), and the
# dropped-consumer ratchet (scripts/test-affected-kb-consumers.test.sh) covers
# knowledge-base/ reads ONLY. A demotion also moves the suite from a free always-on skip to a
# full source-closure derive in the pre-pass -- price it before adding one.
AFFECTED_SCRIPTS_LINT_AGENTS_COMPOUND_SYNC_UNIT_PATHS=(
  "scripts/lint-agents-compound-sync.sh"
  "scripts/lint-agents-compound-sync.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
# #8764 — the step-boundary census's verdict is scoped to the corpus it walks
# (server/inngest/functions/) plus the lint itself; a scoped scanner takes a
# declared edge, not ALWAYS_ON.
AFFECTED_SCRIPTS_LINT_INNGEST_STEP_BOUNDARY_LIVE_PATHS=(
  "apps/web-platform/server/inngest/functions/"
  "scripts/lint-inngest-step-boundary.py"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_SCRIPTS_LINT_INNGEST_STEP_BOUNDARY_UNIT_PATHS=(
  "scripts/lint-inngest-step-boundary.py"
  "scripts/lint-inngest-step-boundary.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
# #6931: the web-2 follow-through test drives its stub against the probe-row parser; its verdict is
# scoped to the script, the parser it sources and the Better Stack query helper, not to corpus drift.
AFFECTED_SCRIPTS_WEB2_LUKS_LIVE_6931_PATHS=(
  "scripts/followthroughs/web2-luks-live-6931.sh"
  "scripts/followthroughs/web2-luks-live-6931.test.sh"
  "scripts/lib/betterstack-read-classify.sh"
  "scripts/lib/web2-luks-rows.sh"
  "scripts/betterstack-query.sh"
  "scripts/lib/test-affected-paths.sh"
)
# #11211: the dispatch-recovery probe suite pins the send route's op tags and the replay cap constant
# by reading their source, so an edit to either file must run it.
AFFECTED_SCRIPTS_FOLLOWTHROUGHS_DISPATCH_RECOVERY_SWEEPER_11211_PATHS=(
  "scripts/followthroughs/dispatch-recovery-sweeper-11211.sh"
  "scripts/followthroughs/dispatch-recovery-sweeper-11211.test.sh"
  "apps/web-platform/app/api/dashboard/today/[id]/send/route.ts"
  "apps/web-platform/server/action-sends/decide-replay.ts"
  "scripts/lib/mutation-harness.sh"
  "scripts/lib/mutation-harness-controls.sh"
  "scripts/lib/test-affected-paths.sh"
)
# #11265: the LUKS keeper dark-period probe suite pins the key-probe alert block and the flip script's
# probe tokens by reading their source, and runs the Better Stack reader under a stub.
AFFECTED_SCRIPTS_FOLLOWTHROUGHS_INNGEST_LUKS_KEEPER_DARK_11265_PATHS=(
  "scripts/followthroughs/inngest-luks-keeper-dark-11265.sh"
  "scripts/followthroughs/inngest-luks-keeper-dark-11265.test.sh"
  "apps/web-platform/infra/betterstack-logs-alerts.tf"
  "apps/web-platform/infra/inngest-cutover-flip.sh"
  "scripts/betterstack-query.sh"
  "knowledge-base/engineering/operations/runbooks/betterstack-log-query.md"
  "scripts/lib/mutation-harness.sh"
  "scripts/lib/mutation-harness-controls.sh"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_SCRIPTS_TUNNEL_CONNECTOR_CENSUS_PATHS=(
  "scripts/tunnel-connector-census.sh"
  "scripts/tunnel-connector-census.test.sh"
  ".github/workflows/scheduled-inngest-health.yml"
  "scripts/lib/test-affected-paths.sh"
  # (#12867 C-a) the suite reads the holders lock and variables.tf, and runs the census job's run: bodies.
  "apps/web-platform/infra/tunnel-connector-holders.lock"
  "apps/web-platform/infra/variables.tf"
  ".github/workflows/scheduled-inngest-health.yml"
  # (#13918) the caller row greps every tracked *.sh, *.yml and *.yaml for a new caller of the census. One edge per
  # directory and extension that exists today: a new pair needs a new edge (CI runs the suite either way).
  "glob:.claude/**.sh"
  "glob:.github/**.sh"
  "glob:apps/**.sh"
  "glob:bin/**.sh"
  "glob:infra/**.sh"
  "glob:knowledge-base/**.sh"
  "glob:plugins/**.sh"
  "glob:scripts/**.sh"
  "glob:test/**.sh"
  "glob:tests/**.sh"
  "glob:.github/**.yml"
  "glob:apps/**.yml"
  "glob:knowledge-base/**.yml"
  "glob:plugins/**.yml"
  "glob:scripts/**.yml"
  "glob:plugins/**.yaml"
  "glob:*.yml"
  "glob:*.yaml"
)
# apps/web-platform/scripts/home-census-trigger.test.sh — the SUT names the committed
# CLO record (home-census-trigger.sh:55) and opens it via `git show` at :246; the test's
# fixture contract pins the same path, so an edit to the record must still select it.
AFFECTED_APPS_WEB_PLATFORM_SCRIPTS_HOME_CENSUS_TRIGGER_TEST_SH_PATHS=(
  "knowledge-base/legal/audits/2026-10-31-clo-ruling-10455-census-method.md"
  "apps/web-platform/scripts/home-census-trigger.test.sh"  # self-inclusion
  "scripts/lib/test-affected-paths.sh"                     # THIS FILE
)
AFFECTED_APPS_WEB_PLATFORM_TEST_PARSE_GITLEAKS_ALLOWLISTS_PATHS=(
  ".gitleaks.toml"
  "apps/web-platform/scripts/parse-gitleaks-allowlists.mjs"
  "apps/web-platform/test/__synthesized__/parse-gitleaks-allowlists.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
# vitest-related (#9815) — suite, wrapper, the runner arm it guards, the lib whose
# functions+META it exercises, and the config the META derivation reads. The meta
# set's members outside the app are listed too: a commit narrowing the predicate
# must run the suite the predicate gates (self-inclusion convention).
AFFECTED_APPS_WEB_PLATFORM_TEST_VITEST_RELATED_PATHS=(
  "apps/web-platform/scripts/vitest-related.sh"
  "apps/web-platform/test/vitest-related.test.sh"
  "apps/web-platform/vitest.config.ts"
  "scripts/lib/test-relevance-paths.sh"
  "scripts/lib/affected-glob.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/lib/test-contention.sh"
  "scripts/test-all.sh"
)
# 14839-06: deps-free unit suite for the central-list test registry and group runner.
AFFECTED_SCRIPTS_RUN_LIST_TESTS_PATHS=(
  "scripts/list-tests-registry.tsv"
  "scripts/run-list-tests.sh"
  "scripts/run-list-tests.test.sh"
  "scripts/pre-push-ratchet-lane.sh"
  "plugins/soleur/test/test-helpers.sh"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/test-all.sh"
)
# 14839-06: real E2E suite for scripts/run-list-tests.sh (vitest + shell/bun over throwaway HEAD copy).
AFFECTED_APPS_WEB_PLATFORM_TEST_RUN_LIST_TESTS_E2E_PATHS=(
  "scripts/list-tests-registry.tsv"
  "scripts/run-list-tests.sh"
  "apps/web-platform/test/run-list-tests-e2e.test.sh"
  "apps/web-platform/test/c4-render-argv-fixture.test.ts"
  "plugins/soleur/test/test-helpers.sh"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/test-all.sh"
)
# scripts/followthroughs/pr-battery-gate-saving-9323 — reads scripts/lib/affected-glob.sh
# (named via test-relevance-paths.sh:110), and prices its rows from both durations tables (#14480).
AFFECTED_SCRIPTS_FOLLOWTHROUGHS_PR_BATTERY_GATE_SAVING_9323_PATHS=(
  "scripts/suite-durations.tsv"
  "scripts/suite-durations-heavy.tsv"
  "scripts/followthroughs/pr-battery-gate-saving-9323.sh"
  "scripts/followthroughs/pr-battery-gate-saving-9323.test.sh"
  "scripts/lib/affected-glob.sh"
  "scripts/lib/test-relevance-paths.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/test-all.sh"
)
AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_STAGE_APPROVAL_HOOK_TEST_SH_PATHS=(
  "plugins/soleur/hooks/hooks.json"
  "plugins/soleur/hooks/operator-stage-approval.sh"
  "plugins/soleur/scripts/lib/operator-script.sh"
  "plugins/soleur/skills/operator-bootstrap/template.sh"
  "plugins/soleur/test/lib/operator-stub-world.sh"
  "plugins/soleur/test/operator-stage-approval-hook.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_9321_STAGES_TEST_SH_PATHS=(
  "knowledge-base/project/specs/archive/20261013-062704-feat-one-shot-9321-scoped-app-token-doppler/bootstrap.sh"
  "plugins/soleur/hooks/operator-stage-approval.sh"
  "plugins/soleur/scripts/lib/operator-script.sh"
  "plugins/soleur/test/lib/operator-stub-world.sh"
  "tests/scripts/test-infra-privileged-tier-census.sh"
  "knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md"
  "plugins/soleur/test/operator-9321-stages.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_PLUGINS_SOLEUR_SKILLS_INCIDENT_TEST_REDACT_SENTINEL_TEST_SH_PATHS=(
  "glob:apps/web-platform/test/*plugin-root-anchoring.test*.ts"  # real read; exact-file spelling would reveal 13 accept rows; anchor churn 11 commits/90d
  "knowledge-base/engineering/operations/post-mortems/dashboard-error-postmortem.md"  # plugins/soleur/skills/incident/test/redact-sentinel.test.sh:26
  "plugins/soleur/skills/incident/scripts/redact-sentinel.sh"
  "plugins/soleur/skills/incident/scripts/redact-engine.py"
  "plugins/soleur/skills/incident/test/redact-sentinel.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
# pull-card.test.sh greps and parses the marker registry through a $REPO_ROOT path the derive does not
# select. The three query-script names are skill-text needles (the accept table that carried them retired with the S4 evidence layer, 2026-11-09).
AFFECTED_PLUGINS_SOLEUR_SKILLS_INCIDENT_TEST_PULL_CARD_TEST_SH_PATHS=(
  "apps/web-platform/server/git-lock-marker-telemetry.ts"  # plugins/soleur/skills/incident/test/pull-card.test.sh:17
  "plugins/soleur/skills/incident/test/pull-card.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
# plugins/soleur/test/scheduled-realtime-probe-guard (#12009) — executes the probe step body parsed out of the workflow and
# compares its setup-node version with apps/web-platform/.nvmrc, both through $ROOT-built paths no derivation channel reaches.
AFFECTED_PLUGINS_SOLEUR_TEST_SCHEDULED_REALTIME_PROBE_GUARD_TEST_SH_PATHS=(
  ".github/workflows/scheduled-realtime-probe.yml"
  "apps/web-platform/.nvmrc"
  "plugins/soleur/test/scheduled-realtime-probe-guard.test.sh"  # self-inclusion
  "scripts/lib/test-affected-paths.sh"                           # THIS FILE
)
# plugins/soleur/test/web-host-escrow-diagnose-workflow (#9377) — reads the workflow, both runbooks and the two escrow scripts
# through $REPO-built paths no derivation channel reaches, so a later edit to any of them must still select this guard.
AFFECTED_PLUGINS_SOLEUR_TEST_WEB_HOST_ESCROW_DIAGNOSE_WORKFLOW_TEST_SH_PATHS=(
  ".github/workflows/web-host-escrow-diagnose.yml"
  "scripts/web-host-escrow-preflight.sh"
  "scripts/check-web-host-escrow-config.sh"
  "knowledge-base/engineering/operations/runbooks/web-host-birth.md"
  "knowledge-base/engineering/operations/runbooks/web-host-replace.md"
  "plugins/soleur/test/web-host-escrow-diagnose-workflow.test.sh"  # self-inclusion
  "scripts/lib/test-affected-paths.sh"                              # THIS FILE
)
# plugins/soleur/test/mint-origin-ca-cert (#10479, ADR-321 slice 2) - parses the workflow and drives the body script through
# $REPO-built paths no derivation channel reaches, so a later edit to either must still select this guard.
AFFECTED_PLUGINS_SOLEUR_TEST_MINT_ORIGIN_CA_CERT_TEST_SH_PATHS=(
  ".github/workflows/mint-origin-ca-cert.yml"
  "scripts/mint-origin-ca-cert.sh"
  "plugins/soleur/test/mint-origin-ca-cert.test.sh"  # self-inclusion
  "scripts/lib/test-affected-paths.sh"                # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_APPLY_DELIVERY_GAP_FOLLOWER_TEST_SH_PATHS=(
  "scripts/apply-delivery-gap.sh"
  ".github/workflows/apply-delivery-gap-follower.yml"
  ".github/workflows/apply-deploy-pipeline-fix.yml"
  ".github/workflows/apply-web-platform-infra.yml"
  "knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-red-run.md"
  "plugins/soleur/test/apply-delivery-gap-follower.test.sh"  # self-inclusion
  "scripts/lib/test-affected-paths.sh"                       # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_DIAGNOSE_INNGEST_VERIFY_WORKFLOW_TEST_SH_PATHS=(
  ".github/workflows/diagnose-inngest-verify.yml"
  "plugins/soleur/test/diagnose-inngest-verify-workflow.test.sh"  # self-inclusion
  "scripts/lib/test-affected-paths.sh"                            # THIS FILE
)
# plugins/soleur/test/kb-semantic-guards.test.sh (#4206 / ADR-337) — drives scripts/probe-kb-semantic-stage1.sh
# and compares ADR-174 exclusion parity against scripts/generate-kb-index.sh over real repo KB paths.
AFFECTED_PLUGINS_SOLEUR_TEST_KB_SEMANTIC_GUARDS_TEST_SH_PATHS=(
  "plugins/soleur/lib/kb-semantic/"
  "plugins/soleur/lib/kb-semantic-cli.mjs"
  "scripts/generate-kb-index.sh"
  "scripts/probe-kb-semantic-stage1.sh"
  "knowledge-base/engineering/architecture/decisions/"
  "knowledge-base/project/"
  "plugins/soleur/test/kb-semantic-guards.test.sh"  # self-inclusion
  "scripts/lib/test-affected-paths.sh"              # THIS FILE
)
# plugins/soleur/test/kb-semantic-stage2.test.sh (#13310 / ADR-337 Stage 2) — tests kb-semantic-recall.sh,
# hydrate-kb-semantic-deps.sh, and lifecycle phase-boundary recall wiring.
AFFECTED_PLUGINS_SOLEUR_TEST_KB_SEMANTIC_STAGE2_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "apps/web-platform/lib/legal/legal-doc-shas.ts"
  "docs/legal/data-protection-disclosure.md"
  "docs/legal/gdpr-policy.md"
  "docs/legal/privacy-policy.md"
  "plugins/soleur/lib/kb-semantic/"
  "plugins/soleur/lib/kb-semantic-cli.mjs"
  "plugins/soleur/skills/kb-search/"
  "plugins/soleur/skills/brainstorm/SKILL.md"
  "plugins/soleur/skills/plan/SKILL.md"
  "plugins/soleur/skills/work/SKILL.md"
  "plugins/soleur/skills/review/SKILL.md"
  "plugins/soleur/agents/engineering/research/learnings-researcher.md"
  "plugins/soleur/test/kb-semantic-stage2.test.sh"  # self-inclusion
  "plugins/soleur/test/test-helpers.sh"
  "scripts/probe-kb-semantic-stage2.sh"
  "scripts/lib/test-affected-paths.sh"              # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_PROC_TEST_SH_PATHS=(
  "plugins/soleur/scripts/lib/proc.sh"
  "plugins/soleur/test/proc.test.sh"
  # A5 runtime reads (recorder, check mode): sourced through a path the derive cannot resolve.
  "scripts/lib/scratch-root.sh"
  "scripts/lib/test-contention.sh"
  "scripts/lib/test-affected-paths.sh"
)
# plugins/soleur/test/test-pyramid-fixtures.test.sh — pins the fixture pair AND the
# `## Pyramid & Fast-Feedback Check` vocabulary in the agent body; name-stem derivation
# reaches neither, so both are declared edges here. The four restatement files are
# drift-pinned too, so their edits re-select this suite; test-helpers.sh is declared
# explicitly even though derivation reaches it (chokepoint of the whole suite).
AFFECTED_PLUGINS_SOLEUR_TEST_TEST_PYRAMID_FIXTURES_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "apps/web-platform/infra/suite-durations.tsv"  # plugins/soleur/test/test-pyramid-fixtures.test.sh:164
  "plugins/soleur/agents/engineering/review/test-design-reviewer.md"
  "plugins/soleur/skills/review/SKILL.md"
  "plugins/soleur/skills/review/workflows/review.workflow.js"
  "plugins/soleur/skills/plan/references/plan-issue-templates.md"
  "plugins/soleur/skills/work/SKILL.md"
  "plugins/soleur/test/fixtures/test-pyramid/"
  "plugins/soleur/test/test-helpers.sh"
  "plugins/soleur/test/test-pyramid-fixtures.test.sh"  # self-inclusion
  "scripts/lib/test-affected-paths.sh"                  # THIS FILE
  "scripts/suite-durations.tsv"  # plugins/soleur/test/test-pyramid-fixtures.test.sh:164
  "scripts/suite-durations-heavy.tsv"  # plugins/soleur/test/test-pyramid-fixtures.test.sh:164
)
# plugins/soleur/test/schedule-task-design.test.sh — pins the `# Task design:` header
# contract in both generated workflow templates + the Step 0b/Step 1 collection text in
# schedule/SKILL.md. The other asserted-on files (task-design-gate.md, templates,
# plan/deepen-plan SKILLs, workflow.js) are covered by content-reference derivation
# ($REPO_ROOT tokens in the suite); declared edges here are the SUT, self, and index.
AFFECTED_PLUGINS_SOLEUR_TEST_SCHEDULE_TASK_DESIGN_TEST_SH_PATHS=(
  "plugins/soleur/skills/schedule/SKILL.md"
  "plugins/soleur/test/schedule-task-design.test.sh"  # self-inclusion
  "plugins/soleur/test/test-helpers.sh"               # sourced shared harness
  "scripts/lib/scratch-root.sh"                       # sourced by test-helpers.sh:58
  "scripts/lib/test-affected-paths.sh"                # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_SHIP_BATTERY_OWED_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "plugins/soleur/skills/ship/scripts/battery-owed.sh"
  "plugins/soleur/skills/one-shot/references/operator-constraints.md"  # T18p derives the writer strings from it
  "plugins/soleur/skills/ship/SKILL.md"
  "plugins/soleur/scripts/gate-or-skip.sh"                             # T19 runs the wrapper against a fake tree
  "plugins/soleur/scripts/grok-pre-push-gate.sh"                       # T19 slices its two sentinel blocks
  "plugins/soleur/skills/work/SKILL.md"                                # T19 call-site pin (step 9 fence, fan-out lead)
  "plugins/soleur/skills/review/SKILL.md"                              # T19 call-site pin (lead gate)
  "plugins/soleur/skills/test-fix-loop/SKILL.md"                       # T19 negative: stays token-blind
  "lefthook.yml"                                                       # T19 negative: stays token-blind
  "plugins/soleur/scripts/affected-tests.sh"                           # T19 negative: the gate itself never reads the token
  "plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh"         # T19 negative: its own exit-42 contract
  "scripts/hooks/pre-push"                                             # T19 negative: opt-in hook stays token-blind
  "plugins/soleur/scripts/lib/affected-tests/"                         # T19 negative: sourced libs stay token-blind
  "plugins/soleur/scripts/grok-fidelity-gate.sh"                       # T19 pins its rule-budget skip comparison
  "plugins/soleur/test/ship-battery-owed.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_PLUGINS_SOLEUR_TEST_SHIP_BATTERY_REFUSAL_WAIT_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh"
  "plugins/soleur/skills/ship/references/battery-refusal-wait.md"
  "plugins/soleur/skills/ship/SKILL.md"
  "plugins/soleur/scripts/lib/context-sanitize.sh"  # sourced by the script under test
  "plugins/soleur/test/ship-battery-refusal-wait.test.sh"
  "scripts/test-all.sh"  # the suite renders the refusal text from, and pins the infra literals against, the live runner
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_PLUGINS_SOLEUR_TEST_CHANGED_PATH_READERS_TEST_SH_PATHS=(
  "plugins/soleur/scripts/changed-paths.sh"
  "plugins/soleur/test/changed-path-readers.test.sh"
  ".github/workflows/"  # the steps section extracts run: bodies and the sentinel scans every workflow
  "apps/web-platform/.github/workflows/constraint-gates.yml"
  "plugins/soleur/skills/constraint-scaffold/references/constraint-gates-workflow.template"
  ".claude/hooks/ship-cmo-content-gate.sh"
  ".claude/hooks/ship-runbook-ssh-gate.sh"
  "plugins/soleur/skills/preflight/SKILL.md"  # the sentinel pins each skill's spelling of the helper call
  "plugins/soleur/skills/ship/SKILL.md"
  "plugins/soleur/skills/review/SKILL.md"
  "plugins/soleur/skills/ship/references/settle-then-admin-merge.md"  # the steps section EXECUTES its classifier block
  "plugins/soleur/skills/one-shot/SKILL.md"
  "plugins/soleur/skills/work/SKILL.md"  # PROSE_FILES: the census reads each of these for a plain changed-path reader
  "plugins/soleur/skills/qa/SKILL.md"
  "plugins/soleur/skills/postmerge/SKILL.md"
  "plugins/soleur/skills/ship/references/counsel-review-clo-attestation.md"
  "plugins/soleur/skills/ship/references/adr-ordinal-collision.md"
  "plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md"
  "plugins/soleur/agents/engineering/review/observability-coverage-reviewer.md"
  "scripts/hooks/pre-push"  # extension-less, so the code census cannot see it: held by a PINNED_Z row
  "scripts/test-all.sh"
  "scripts/lib/test-affected-paths.sh"
)
# plugins/soleur/test/token-sweep-registry.test.sh — drift over the registry's rows and the suites they name;
# preflight selection over synthesized repos plus the 2c2e7e2d03 replay.
AFFECTED_PLUGINS_SOLEUR_TEST_TOKEN_SWEEP_REGISTRY_TEST_SH_PATHS=(
  "scripts/token-sweep-registry.tsv"
  "plugins/soleur/scripts/token-sweep-preflight.sh"
  "apps/web-platform/test/plugin-root-anchoring.test.ts"
  "plugins/soleur/test/ship-battery-owed.test.sh"
  "plugins/soleur/test/arm-check-sites.test.sh"
  "plugins/soleur/test/changed-path-readers.test.sh"
  "plugins/soleur/test/token-sweep-registry.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
# plugins/soleur/test/ready-ratchet-lane-fence.test.sh — executes the ready-run-wait.md lane blocks verbatim.
AFFECTED_PLUGINS_SOLEUR_TEST_READY_RATCHET_LANE_FENCE_TEST_SH_PATHS=(
  "plugins/soleur/skills/ship/references/ready-run-wait.md"
  "plugins/soleur/test/ready-ratchet-lane-fence.test.sh"
  "scripts/lib/test-affected-paths.sh"
  # Guard 1 rows: the wrapper they copy (G-B*), and the two parity sources G-P1/G-P2 call.
  "scripts/ready-repo-scanning-guards.sh"
  "scripts/pre-push-ratchet-lane.sh"
  "scripts/test-all.sh"
)
AFFECTED_PLUGINS_SOLEUR_TEST_SHIP_PHASE_7_POLL_FIXTURES_TEST_SH_PATHS=(
  "plugins/soleur/skills/ship/SKILL.md"
  "plugins/soleur/test/ship-phase-7-poll-fixtures.test.sh"
  # A5 runtime reads (recorder, check mode): the suite copies the plugin's scripts and manifests into a fixture.
  "plugins/soleur/scripts/"
  "plugins/soleur/.claude-plugin/"
  "plugins/soleur/skills/merge-pr/SKILL.md"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/scratch-root.sh"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_SCRIPTS_LIB_LEGAL_NORMALISE_TEST_SH_PATHS=(
  "scripts/lib/legal-normalise.sh"
  "scripts/lib/legal-normalise.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/lib/rows-range.test.sh (#11647, S2/row 12) — parse/floor unit coverage
# for the shared --rows preamble lib; glob-registered under scripts/lib/*.test.sh.
AFFECTED_SCRIPTS_LIB_ROWS_RANGE_TEST_SH_PATHS=(
  "scripts/lib/rows-range.test.sh"
  "scripts/lib/rows-range.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/c4-model-freshness.test.sh — re-renders the committed
# LikeC4 artifact from the .c4 sources and byte-compares; both are data to it.
AFFECTED_PLUGINS_SOLEUR_TEST_C4_MODEL_FRESHNESS_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "knowledge-base/engineering/architecture/diagrams/"
  "scripts/regenerate-c4-model.sh"
  "plugins/soleur/test/c4-model-freshness.test.sh"   # self-inclusion
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# plugins/soleur — `bun test plugins/soleur/` runs every *.test.ts below the directory, and
# those files read real knowledge-base content (ADR frontmatter, the committed LikeC4 model,
# runbooks, legal and brand documents). Derivation reaches only ^plugins/soleur/ from a
# directory operand, so a knowledge-base-only diff never selected it. Found by the ratchet's
# directory-operand form (scripts/test-affected-kb-consumers.test.sh); the remaining
# knowledge-base strings in those files are fixtures or message text, classified in the baseline.
# S4 PR4 (#10860) added exact-file runtime reads of the bun suites that are not knowledge-base content: the TRIGGER_FILES
# loop of ship-deploy-pipeline-fix-gate.test.ts (test.each at :233, existsSync per file at :234, so a delete or rename selects the suite and an
# edit cannot change its verdict) and the files the other bun tests open. Per-pair evidence: pairs-decisions.tsv.
AFFECTED_PLUGINS_SOLEUR_PATHS=(
  ".claude/hooks/devin-dispositions.tsv"  # plugins/soleur/test/ext-filter-detect-hook.test.sh:15
  ".claude-plugin/marketplace.json"  # plugins/soleur/test/worktree-manager-bare-sync.test.sh:16
  ".agents/plugins/marketplace.json"  # plugins/soleur/test/worktree-manager-bare-sync.test.sh:16
  ".claude/hooks/lib/log-rotation.sh"
  ".claude/hooks/memory-backstop-resolve.sh"
  ".claude/hooks/memory-backstop.sh"
  # #12001: terraform-target-parity.test.ts asserts workflow run-steps contain dispatch-web-redeploy/track.sh — a rename reds the suite; the file's name-state feeds the verdict. Also executed via KR_TRACK at scripts/inngest-key-rotate.sh:1126.
  ".github/actions/dispatch-web-redeploy/track.sh"
  # #11766: terraform-target-parity.test.ts readFileSync-parses the cf-lb-overlay workflow (arm↔gate -target/ordering pins).
  ".claude/hooks/prod-write-defer-gate.test.sh"  # plugins/soleur/test/invocation-axis.test.ts:48
  ".github/workflows/apply-web-platform-infra.yml"  # plugins/soleur/scripts/delegation-verify.test.sh:386
  ".github/workflows/workspaces-luks-recut.yml"  # plugins/soleur/test/terraform-target-parity.test.ts + web-host-escrow-preflight-census.test.ts (#13782)
  "apps/web-platform/infra/webhook-tls.tf"  # plugins/soleur/test/terraform-target-parity.test.ts BRIDGE_REACHED (#13782)
  "apps/web-platform/infra/factory-runner-heartbeat.tf"  # heartbeat-reprovision-parity / terraform-target-parity discover it over infra/*.tf (#14504)
  ".github/workflows/web1-mgmt-failover.yml"  # plugins/soleur/test/terraform-target-parity.test.ts MAIN_ROOT_TF_WORKFLOWS (Ref #14081)
  ".github/workflows/apply-deploy-pipeline-fix.yml"  # plugins/soleur/test/ship-deploy-pipeline-fix-gate.test.ts:24
  ".github/actions/notify-ops-email/action.yml"  # plugins/soleur/scripts/admin-merge-ready.test.sh:345
  ".devin/config.json"  # plugins/soleur/skills/constraint-scaffold/test/bite-proof.test.sh:286
  ".cursor-plugin/marketplace.json"  # plugins/soleur/test/worktree-manager-bare-sync.test.sh:16
  ".codex/config.toml"  # plugins/soleur/test/backstop-parity.test.ts:20
  ".claude/workflow-transitions.json"  # plugins/soleur/test/workflow-fidelity.test.ts:889
  ".claude/hooks/ship-soak-followthrough-gate.sh"  # plugins/soleur/test/repo-hook-launchers.test.ts:37
  ".claude/settings.json"  # plugins/soleur/skills/verification-scaffold/test/generator.test.sh:8
  ".claude/hooks/opencode-dispositions.tsv"  # plugins/soleur/test/opencode-plugin.test.ts:987
  ".claude/hooks/vibe-dispositions.tsv"  # plugins/soleur/test/vibe-hooks.test.ts
  ".github/workflows/cf-lb-overlay.yml"
  # #10540: terraform-target-parity.test.ts reads the dispatch-only key-rotation workflow at runtime (existsSync-guarded, then parses its jobs).
  ".github/workflows/infra-validation.yml"  # plugins/soleur/test/main-health-monitor-workflow.test.sh:48
  ".github/workflows/git-data-rung2-rehearsal.yml"  # plugins/soleur/test/terraform-target-parity.test.ts:1896
  ".github/workflows/git-data-cutover.yml"  # plugins/soleur/test/terraform-target-parity.test.ts:9122
  ".github/workflows/cutover-inngest.yml"  # plugins/soleur/test/terraform-target-parity.test.ts:4824
  ".github/workflows/build-inngest-bootstrap-image.yml"  # plugins/soleur/test/terraform-target-parity.test.ts:4583 readFileSync's the workflow for the arm↔gate parity pin
  ".github/workflows/inngest-key-rotate.yml"
  # #11294: terraform-target-parity.test.ts reads the single-key rotation workflow at runtime (existsSync-guarded: literal -target pin) and parses scripts/key-rotate.sh's gate table against the HCL (Guard 5).
  ".github/workflows/key-rotate.yml"
  # dockerfile-copy-dockerignore-parity.test.ts readFileSync's the real ignore file beside the real Dockerfile.
  # terraform-target-parity.test.ts readFileSync's ci.yml for the G2f registration pin (#9927, ADR-282).
  ".github/workflows/ci.yml"
  ".github/workflows/reusable-release.yml"  # plugins/soleur/skills/agent-browser/test/playwright-mcp-redact-proxy.test.sh:1369
  ".github/workflows/web-platform-release.yml"  # plugins/soleur/scripts/merge-effect-class.test.sh:253
  ".grok/config.toml"  # plugins/soleur/test/backstop-parity.test.ts:20
  "AGENTS.md"  # plugins/soleur/scripts/merge-effect-class.test.sh:84
  "AGENTS.rules.md"  # plugins/soleur/scripts/merge-effect-class.test.sh:85
  "CLAUDE.md"  # plugins/soleur/scripts/merge-effect-class.test.sh:86
  "CONTRIBUTING.md"  # plugins/soleur/test/harness-claim-parity.test.ts:39
  "README.md"  # plugins/soleur/scripts/admin-merge-ready.test.sh:344
  "apps/web-platform/.dockerignore"
  "apps/web-platform/app/api/apply/apply-form-contract.json"  # plugins/soleur/test/apply-form-contract.test.ts reads the /api/apply contract and pins the soleur.ai form against it (Wave 2b, ADR-345)
  "apps/web-platform/app/layout.tsx"
  # terraform-target-parity.test.ts:8353 asserts the apply workflow's arm step points a reader at this gate script (wiring pin).
  "apps/web-platform/infra/arm-heartbeats.sh"
  "apps/web-platform/infra/canary-bundle-claim-check.sh"
  "apps/web-platform/infra/cat-deploy-state.sh"
  "apps/web-platform/infra/cat-infra-config-state.sh"
  "apps/web-platform/infra/cat-inngest-cutover-state.sh"
  "apps/web-platform/infra/cat-inngest-verify-state.sh"
  "apps/web-platform/infra/ci-deploy-wrapper.sh"
  "apps/web-platform/infra/ci-deploy.sh"
  # heartbeat-reprovision-parity.test.ts existsSync/readFileSync's it through checkFeeders' evidence file (timer feeder).
  # terraform-target-parity.test.ts readFileSync's it for the doppler_secret/betteruptime address census.
  "apps/web-platform/infra/cloud-init-registry.yml"
  # ship-deploy-pipeline-fix-gate.test.ts:586/581 assert the deploy workflow's trigger set carries these members (wiring pins).
  "apps/web-platform/infra/cron-egress-nftables.sh"
  "apps/web-platform/infra/cron-egress-postapply-assert.sh"
  # terraform-target-parity.test.ts:9302 FLAG_WRITERS_ALLOWED: the only paths permitted to write the store flag (wiring pin).
  "apps/web-platform/infra/git-data-flag-precheck.sh"
  "apps/web-platform/infra/git-data-luks.tf"  # plugins/soleur/test/terraform-target-parity.test.ts:6763
  "apps/web-platform/infra/git-data.tf"
  "apps/web-platform/infra/git-lock-chardevice-sweep.sh"
  # terraform-target-parity.test.ts's G2f verdict consumes its existsSync result (the registration pin checks the suite file exists).
  "apps/web-platform/infra/inngest-luks-sole-copy.test.sh"
  "apps/web-platform/infra/infra-config-apply.sh"
  "apps/web-platform/infra/infra-config-install.sh"
  "apps/web-platform/infra/inngest-config-install.sh"
  "apps/web-platform/infra/inngest-archive-stale-apps.sh"
  "apps/web-platform/infra/inngest-bootstrap.sh"
  "apps/web-platform/infra/inngest-cutover-flip.sh"
  "apps/web-platform/infra/inngest-doublefire-probe.sh"
  "apps/web-platform/infra/inngest-enumerate-reminders.sh"
  "apps/web-platform/infra/inngest-inventory.sh"
  "apps/web-platform/infra/inngest-rearm-reminders.sh"
  "apps/web-platform/infra/inngest-redis-bootstrap.sh"
  "apps/web-platform/infra/inngest-redis-luks.tf"  # plugins/soleur/test/terraform-target-parity.test.ts:4894
  "apps/web-platform/infra/inngest-registry-probe.sh"
  "apps/web-platform/infra/inngest-server-flip-guard.sh"
  # #11848: cloud-init-user-data-size.test.ts reads and executes the real script via BUDGET_SH (join(INFRA, ...)); terraform-target-parity.test.ts only names it in a yaml-pin.
  "apps/web-platform/infra/inngest-userdata-budget.sh"
  "apps/web-platform/infra/inngest-wiped-volume-verify.sh"
  "apps/web-platform/infra/lib/hcl-server-image.py"  # plugins/soleur/test/cloud-init-user-data-size.test.ts invokes it for hcloud_server.registry image guard (#13777)
  "apps/web-platform/infra/server.tf"  # plugins/soleur/test/ship-deploy-pipeline-fix-gate.test.ts:5
  "apps/web-platform/infra/seo-rulesets.tf"  # plugins/soleur/test/redirect-tombstones.test.ts:88
  "apps/web-platform/infra/push-infra-config.sh"  # plugins/soleur/test/ship-deploy-pipeline-fix-gate.test.ts:54
  "apps/web-platform/infra/seo-bulk-redirects.tf"  # plugins/soleur/test/marketing-content-drift.test.ts:310
  "apps/web-platform/infra/zot-registry.tf"  # plugins/soleur/test/cloud-init-user-data-size.test.ts reads zot-registry.tf + asserts hcloud_server.registry image (#13777)
  "apps/web-platform/infra/modules/git-data-userdata/main.tf"  # plugins/soleur/test/ship-deploy-pipeline-fix-gate.test.ts:198
  "apps/web-platform/lib/c4-canonical.mjs"
  "apps/web-platform/package.json"  # plugins/soleur/scripts/merge-effect-class.test.sh:99
  "apps/web-platform/scripts/verify-required-secrets.sh"  # plugins/soleur/test/terraform-target-parity.test.ts:6622
  "apps/web-platform/server/auto-sync-trigger.ts"
  "apps/web-platform/server/c4-render.ts"
  "apps/web-platform/server/inngest/cron-manifest.ts"
  "apps/web-platform/server/notifications.ts"
  "apps/web-platform/server/prompt-injection-wrap.ts"
  "apps/web-platform/server/watchdog-dispatch-table.ts"
  "apps/web-platform/test/sandbox-credential-deny-runtime.test.ts"
  "apps/web-platform/test/broker-mechanism-spike.test.ts"
  # same trigger-set wiring pin as its cron-egress siblings (ship-deploy-pipeline-fix-gate.test.ts:580);
  # exact-file spelling reveals 2 rows for cron-egress-allowlist.txt anchored on this file at 11 commits/90d — refused
  "glob:apps/web-platform/infra/*cron-egress-resolve.sh"
  "glob:scripts/*betterstack-query.sh"  # mention pair; every boundary line anchored on >8-commits/90d file — accept rows refused (tasks.md 1.2)
  "glob:scripts/*lint-agents-rule-budget.py"  # mention pair; every boundary line anchored on >8-commits/90d file — accept rows refused (tasks.md 1.2)
  "glob:scripts/*lint-workflows.sh"  # mention pair; every boundary line anchored on >8-commits/90d file — accept rows refused (tasks.md 1.2)
  "glob:scripts/*prod-version-drift-b9-probe.sh"  # mention pair; every boundary line anchored on >8-commits/90d file — accept rows refused (tasks.md 1.2)
  "glob:scripts/*sentry-issue.sh"  # mention pair; every boundary line anchored on >8-commits/90d file — accept rows refused (tasks.md 1.2)
  "glob:tests/scripts/*test-infra-privileged-tier-census*.sh"  # real read; exact-file spelling would reveal 50 accept rows; anchor churn 26 commits/90d
  "glob:apps/web-platform/lib/*types*.ts"  # real read; anchor churn 9 commits/90d
  "knowledge-base/engineering/architecture/decisions/"
  "knowledge-base/engineering/architecture/diagrams/"
  "knowledge-base/engineering/operations/runbooks/"
  "knowledge-base/legal/compliance-posture.md"
  "knowledge-base/legal/recommended-tools.md"
  "knowledge-base/marketing/brand-guide.md"
  "knowledge-base/marketing/distribution-content/"  # plugins/soleur/test/segment-b-positioning-guard.test.ts scans post-cutoff distribution content (Guard 1, Ref #13980)
  "knowledge-base/sales/segment-b-outreach-templates.md"  # plugins/soleur/test/segment-b-positioning-guard.test.ts scans the blockquoted outreach template bodies (Guard 1, Ref #13980)
  "knowledge-base/marketing/seo-refresh-queue.md"  # plugins/soleur/test/segment-b-positioning-guard.test.ts scans the open Segment B / Auto-Discovered queue rows (Guard 1, Ref #13980)
  "knowledge-base/product/competitive-intelligence.md"  # plugins/soleur/test/segment-b-positioning-guard.test.ts derives the Tier 3 competitor list for the queue-row rule (Guard 1, Ref #13980)
  "apps/web-platform/server/inngest/functions/cron-competitive-analysis.ts"  # plugins/soleur/test/segment-b-positioning-guard.test.ts reads its "- Queue rows:" guardrail for the Tier 0 allow-list (Guard 1, Ref #13980)
  "knowledge-base/overview/vision.md"
  "knowledge-base/project/specs/archive/20261013-051752-feat-one-shot-7586-7587-red-apply-no-channel-arm-deadline/"
  "lefthook.yml"  # plugins/soleur/test/gdpr-gate-glob-liveness.test.sh:8
  "packages/opencode-plugin/"
  "scripts/check-adr-ordinals.sh"
  # repo-hook-launchers.test.ts:31 devinBaseline pins it in the real hook-command set (wiring pin).
  "scripts/ensure-kb-index.sh"
  # #11294: terraform-target-parity.test.ts SOURCES scripts/key-rotate.sh and the sibling it sources to read their gate tables (Guard 5).
  "scripts/inngest-key-rotate.sh"
  "scripts/key-rotate.sh"
  # #12001: sole-copy-drift-check.test.sh copies (:724) and cmp-s-asserts (:1533) the committed file — a real read.
  "scripts/lib/bearer-curl.sh"
  "scripts/lib/git-data-boot-signal-poll.sh"
  "scripts/lib/git-data-rotate-stamp.sh"
  "scripts/lib/git-data-store-dirty-scan.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
  "scripts/build-codex-marketplace.mjs"
  "scripts/publish-codex-marketplace.sh"
  "scripts/setup-codex.sh"
  "scripts/setup-cursor.sh"
  "scripts/setup-devin.sh"
  "scripts/ship-incident-pir-gate.sh"
  # web-host-escrow-preflight-census.test.ts:50,203 PREFLIGHT_RUN: the census asserts every rebirth-shaped workflow runs exactly this command (wiring pin).
  "scripts/web-host-escrow-preflight.sh"
  "tests/scripts/lib/apply-refusals.sh"  # plugins/soleur/test/terraform-target-parity.test.ts pins and runs it (#13826)
  "tests/scripts/lib/destroy-guard-filter-web-platform.jq"  # plugins/soleur/test/token-drift-workflow-causes.test.sh:1218
  "tests/scripts/lib/git-data-host-birth-gate.sh"
  "tests/scripts/lib/git-data-host-replace-gate.sh"
  "tests/scripts/lib/inngest-first-probe-gate.sh"  # plugins/soleur/test/terraform-target-parity.test.ts reads it (#13663)
  "tests/scripts/lib/inngest-host-shape-gate.sh"
  "tests/scripts/lib/inngest-public-sdk-url-preflight.sh"  # plugins/soleur/test/terraform-target-parity.test.ts B10 runs it (#12742)
  "tests/scripts/lib/inngest-replace-preflight.sh"  # apps/web-platform/test/seo-config-rules.test.ts drift rows run it (#13535)
  "tests/scripts/lib/tf-redact-random-ids.sh"
  "tests/scripts/lib/web-host-birth-gate.sh"
  "tests/scripts/lib/web-host-replace-gate.sh"
  "eleventy.config.js"  # docs build config: the built-site suites (Guard 1, apply-form contract, seo-aeo) read its output
  "apps/web-platform/app/"  # Guard 1 scanOffSiteSources walks apps/web-platform/app (*.ts, *.tsx) (#14089)
  "apps/web-platform/components/"  # Guard 1 scanOffSiteSources walks apps/web-platform/components (*.ts, *.tsx) (#14089)
  "apps/web-platform/supabase/templates/"  # Guard 1 scanOffSiteSources walks auth email templates (*.html) (#14089)
  "infra/github/soleur-marketplace-manifest.json"  # Guard 1 scanOffSiteSources scans marketplace manifest (#14089)
)

# scripts/audit-suite-reads — the committed read recorder and its reader. Its verdict function
# is the subject; the python reader is data to the test that drives it. Added after the
# demotions above so a rebase over a sibling registration does not move an unrelated array.
AFFECTED_SCRIPTS_AUDIT_SUITE_READS_PATHS=(
  # the five file reads the 2026-10-04 recording found outside the old cover: the suite's one real-runner enumerate
  # (`test-all.sh --enumerate-commands all` under env -i) reads them. The 3,185 directory listings of that same walk are
  # NOT declared: the suite asserts only `>= 400` registrations, so a listing cannot move its verdict.
  ".bun-version"
  ".gitignore"
  "apps/web-platform/.gitignore"
  "apps/web-platform/infra/.gitignore"
  "apps/web-platform/supabase/.gitignore"
  "scripts/audit-suite-reads.sh"
  "scripts/audit-suite-reads.test.sh"
  "scripts/lib/inotify-open-recorder.py"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# ---------------------------------------------------------------------------
# CLOSURE-LEAF RUNTIME READS (A5). Per-label arrays over the shared sets above; the recorder evidence is in
# knowledge-base/project/specs/archive/20261013-062704-feat-affected-parallel-test-gate/always-on-audit.md "Round 3".
# ---------------------------------------------------------------------------
AFFECTED_PLUGINS_SOLEUR_TEST_WORKTREE_MANAGER_BARE_SYNC_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_RT_WORKTREE_MANAGER[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_WORKTREE_MANAGER_FEATURE_SPEC_DIR_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_RT_WORKTREE_MANAGER[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_WORKTREE_MANAGER_HEAL_STALE_BRANCH_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_RT_WORKTREE_MANAGER[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_WORKTREE_MANAGER_HOOK_DEPS_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_RT_WORKTREE_MANAGER[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_WORKTREE_MANAGER_INSTALL_BOUNDED_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_RT_WORKTREE_MANAGER[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_WORKTREE_MANAGER_PORCELAIN_SIGPIPE_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_RT_WORKTREE_MANAGER[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_WORKTREE_MANAGER_SAFE_BRANCH_SANITIZATION_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_RT_WORKTREE_MANAGER[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_WORKTREE_MANAGER_SANDBOX_TMP_SWEEP_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_RT_WORKTREE_MANAGER[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_GIT_ENV_LIST_PARITY_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_RT_HOOKS[@]}"
  "scripts/pre-push-ratchet-lane.sh"                 # read at test lines 139 and 150-156; it lost its edge with the leaf rule
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_HOOK_GIT_ENV_COVERAGE_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_RT_HOOKS[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_HOOK_GIT_ENV_RECEIPT_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_RT_HOOKS[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_LEFTHOOK_BUN_TEST_MERGE_SKIP_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_RT_HOOKS[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# tests/scripts/destroy-guard-regex-parity — its subjects are the seven EXPECTED_SITES it greps for one byte-identical
# regex. The derive used to reach a coarse `^tests/` edge by an accident of a doubly-assigned $REPO_ROOT; resolving
# `cd ... && pwd` to its real target (D1) removed the accident and the census linter then reported the suite
# unclassified, which this declaration answers with the files the suite actually names.
AFFECTED_TESTS_SCRIPTS_DESTROY_GUARD_REGEX_PARITY_PATHS=(
  ".github/workflows/apply-github-infra.yml"
  ".github/workflows/apply-sentry-infra.yml"
  ".github/workflows/apply-web-platform-infra.yml"
  ".github/workflows/apply-rundevoo-infra.yml"
  "tests/scripts/test-destroy-guard-counter.sh"
  "tests/scripts/test-destroy-guard-counter-sentry.sh"
  "tests/scripts/test-destroy-guard-counter-web-platform.sh"
  "tests/scripts/test-destroy-guard-counter-rundevoo.sh"
  "scripts/sentry-squash-ack-detect.sh"
  "scripts/rundevoo-squash-ack-detect.sh"
  "tests/scripts/test-destroy-guard-regex-parity.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# scripts/followthrough-predicate-parity — recorder check mode on the post-A5 tree (review of PR 9422) found three runtime
# reads that only the runner's incidental edges used to cover: it sources them through a path the derive cannot resolve.
AFFECTED_SCRIPTS_FOLLOWTHROUGH_PREDICATE_PARITY_PATHS=(
  "plugins/soleur/scripts/lib/session-state.sh"
  ".claude/hooks/lib/hook-tool-kind.sh"
  ".claude/hooks/lib/log-rotation.sh"
  "plugins/soleur/scripts/lib/wrapper-boundary.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# The two shard-manifest parity suites check the committed generated pair, the generator and the CI wiring; their only derived edge
# was the plugin directory, so a diff that regenerates the manifest (this PR's own D5 diff) selected neither locally.
AFFECTED_PLUGINS_SOLEUR_TEST_SCRIPTS_SHARD_MANIFEST_TEST_SH_PATHS=(
  "scripts/suite-shard-legs.tsv"
  "scripts/suite-shard-legs-heavy.tsv"
  "scripts/suite-durations.tsv"
  "scripts/suite-durations-heavy.tsv"
  "apps/web-platform/infra/suite-durations.tsv"
  "apps/web-platform/infra/suite-shard-legs.tsv"
  "scripts/regenerate-shard-manifest.py"
  ".github/workflows/ci.yml"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_REGENERATE_SHARD_MANIFEST_TEST_SH_PATHS=(
  "scripts/suite-durations.tsv"  # plugins/soleur/test/regenerate-shard-manifest.test.sh:1080
  "scripts/suite-shard-legs.tsv"
  "scripts/regenerate-shard-manifest.py"
  ".github/workflows/ci.yml"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# ---------------------------------------------------------------------------
# UNDRIVABLE-SUBJECT DECLARATIONS (#8322 review). These suites' real subjects
# are reached through channels derivation cannot see — data reads, workflow
# assertions, subprocess probes — and derivation produced a self-only edge set,
# which classifies as `unclassified` (select + census flag). The edges below
# are mined from the repo paths each suite file names, so a diff to a subject
# selects its guard.
# ---------------------------------------------------------------------------
# tests/hooks/emissions — the suite walks plugins/soleur/test/components.test.ts, which reads
# AGENTS.rules.md via readFileSync (components.test.ts:609/719/745).
AFFECTED_TESTS_HOOKS_EMISSIONS_PATHS=(
  "AGENTS.rules.md"
  "scripts/lib/test-affected-paths.sh"
  "tests/hooks/test_hook_emissions.sh"
)

# tests/hooks/incidents — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_HOOKS_INCIDENTS_PATHS=(
  "${_CLOSURE_LEAF_INCIDENTS_LIBS[@]}"
  ".claude/hooks/lib/"
  ".claude/hooks/lib/incidents.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/test-all.sh"
  "tests/hooks/test_incidents.sh"
)

# scripts/sentry-issue-discover — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_SCRIPTS_SENTRY_ISSUE_DISCOVER_PATHS=(
  "scripts/lib/sentry-curl-argv-contract.py"
  "scripts/lib/test-affected-paths.sh"
  "scripts/sentry-issue-discover.test.sh"
  "scripts/sentry-issue.sh"
)

# scripts/anthropic-admin-key-6297 — the test reaches the shared curl argv oracle through a
# computed ../lib path, so declare the runtime dependency instead of relying on token derivation.
AFFECTED_SCRIPTS_ANTHROPIC_ADMIN_KEY_6297_PATHS=(
  "scripts/followthroughs/anthropic-admin-key-6297.sh"
  "scripts/followthroughs/anthropic-admin-key-6297.test.sh"
  "scripts/lib/sentry-curl-argv-contract.py"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/orphan-process-reaper-mutations — declared in scripts/lib/test-relevance-paths.sh since
# #9340 folded the battery into --pr-gated: every gated array must resolve in that file's scope
# (the orphan linter's RELEVANCE_ARRAYS expansion reads no other lib), so the long-declared edge
# set moved there under its original name — re-pointed at the shared PR_GATE_MACHINERY_PATHS set
# rather than duplicated. Do NOT re-declare it here: a same-named array in this file would
# silently shadow the gated edge set for both consumers (both source this lib last).

# scripts/lint-workflow-local-action-checkout-live — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_SCRIPTS_LINT_WORKFLOW_LOCAL_ACTION_CHECKOUT_LIVE_PATHS=(
  ".github/actions/"
  ".github/workflows/"
  "scripts/lib/test-affected-paths.sh"
  "scripts/lint-workflow-local-action-checkout.py"
  "scripts/test-all.sh"
)

# scripts/no-dangling-committed-symlinks — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_SCRIPTS_NO_DANGLING_COMMITTED_SYMLINKS_PATHS=(
  "scripts/lib/test-affected-paths.sh"
  "scripts/no-dangling-committed-symlinks.test.sh"
  "scripts/orphan-process-reaper.test.sh"
)

# tests/scripts/betterstack-read-classify — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_BETTERSTACK_READ_CLASSIFY_PATHS=(
  "scripts/lib/betterstack-read-classify.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-betterstack-read-classify.sh"
)

# tests/scripts/git-data-boot-signal-poll — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_GIT_DATA_BOOT_SIGNAL_POLL_PATHS=(
  ".github/workflows/apply-web-platform-infra.yml"
  "scripts/lib/git-data-boot-signal-poll.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-git-data-boot-signal-poll.sh"
)

# tests/scripts/keyward-enroll-readback (keyward B-2, #13890) — the readback lib, the boot-poll lib it sources,
# the apply workflow whose readback steps it parses, and the emitter-read census it greps.
AFFECTED_TESTS_SCRIPTS_KEYWARD_ENROLL_READBACK_PATHS=(
  ".github/workflows/apply-web-platform-infra.yml"
  "scripts/lib/git-data-boot-signal-poll.sh"
  "scripts/lib/keyward-enroll-readback.sh"
  "scripts/lint-betterstack-emitter-read.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-keyward-enroll-readback.sh"
)

# tests/scripts/git-data-keyward-preconditions (keyward B-2, #13890, Guard 3) — the preconditions lib, the
# bearer-curl lib it sources, the apply workflow whose preconditions steps it parses (census), the module and
# pin files the asset list is derived from (apps/keyward/host/ holds the pin, untracked until it lands).
AFFECTED_TESTS_SCRIPTS_GIT_DATA_KEYWARD_PRECONDITIONS_PATHS=(
  ".github/workflows/"
  "apps/keyward/host/"
  "apps/web-platform/infra/git-data-liveness.service"
  "apps/web-platform/infra/git-data-liveness.sh"
  "apps/web-platform/infra/git-data-liveness.timer"
  "apps/web-platform/infra/modules/git-data-userdata/"
  "apps/web-platform/infra/variables.tf"
  "scripts/lib/bearer-curl.sh"
  "scripts/lib/betterstack-sources.sh"
  "scripts/lib/git-data-keyward-preconditions.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-git-data-keyward-preconditions.sh"
)

# plugins/soleur/test/git-data-host-reboot.test.sh (keyward B-2, #13890, §5b) — parses the reboot workflow and
# runs its step bodies against stubs that source the readback lib and bearer-curl.
AFFECTED_PLUGINS_SOLEUR_TEST_GIT_DATA_HOST_REBOOT_TEST_SH_PATHS=(
  ".github/workflows/git-data-host-reboot.yml"
  "apps/web-platform/infra/git-data-luks-reopen.service"
  "apps/web-platform/infra/keyward-enroll@.service"
  "plugins/soleur/test/git-data-host-reboot.test.sh"
  "scripts/lib/bearer-curl.sh"
  "scripts/lib/betterstack-absence.sh"
  "scripts/lib/betterstack-read-classify.sh"
  "scripts/lib/betterstack-sources.sh"
  "scripts/lib/git-data-boot-signal-poll.sh"
  "scripts/lib/keyward-enroll-readback.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/git-data-birth-disclosure-wiring (#8385 slice 2) — the suite parses both workflow files by
# path inside an embedded python3 block; neither is an argv literal or a source edge.
AFFECTED_TESTS_SCRIPTS_GIT_DATA_BIRTH_DISCLOSURE_WIRING_PATHS=(
  ".github/workflows/apply-web-platform-infra.yml"
  ".github/workflows/git-data-birth-disclosure.yml"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-git-data-birth-disclosure-wiring.sh"
)

# tests/scripts/break-glass-git-data-refusal (#14149, ADR-341 D-9(ii)) — unit, behavioral,
# static wiring parity, HCL declaration parity, and mutation suite for the break-glass git-data refusal wrapper and gate.
AFFECTED_TESTS_SCRIPTS_BREAK_GLASS_GIT_DATA_REFUSAL_PATHS=(
  ".github/workflows/apply-deploy-pipeline-fix.yml"
  ".github/workflows/apply-web-platform-infra.yml"
  ".github/workflows/scheduled-terraform-drift.yml"
  "apps/web-platform/infra/git-data-luks.tf"
  "apps/web-platform/infra/git-data-primary-ip.tf"
  "apps/web-platform/infra/git-data.tf"
  "apps/web-platform/infra/network.tf"
  "apps/web-platform/infra/scripts/break-glass-apply.sh"
  "apps/web-platform/infra/variables.tf"
  "knowledge-base/engineering/operations/runbooks/fresh-host-bootstrap-recovery.md"
  "knowledge-base/engineering/operations/runbooks/git-data-luks-cutover-5274.md"
  "knowledge-base/engineering/operations/runbooks/registry-luks-recut-6929.md"
  "knowledge-base/engineering/operations/runbooks/web-host-birth.md"
  "scripts/derive-app-domain-base.sh"
  "scripts/lib/doppler-read.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/lib/break-glass-git-data-gate.sh"
  "tests/scripts/lib/plan-gate-preamble.sh"
  "tests/scripts/lib/tf-redact-random-ids.sh"
  "tests/scripts/test-break-glass-git-data-refusal.sh"
)

# tests/scripts/workspaces-luks-recut-gate (#8385 slice 3, #13782) — the suite parses caller/callee
# workflow files, sweeps .github/workflows/*.{yml,yaml} for stray callers, and sources the gate library.
AFFECTED_TESTS_SCRIPTS_WORKSPACES_LUKS_RECUT_GATE_PATHS=(
  ".github/workflows/"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/lib/gate-suite-harness.sh"
  "tests/scripts/lib/plan-gate-preamble.sh"
  "tests/scripts/lib/workspaces-luks-recut-gate.sh"
  "tests/scripts/test-workspaces-luks-recut-gate.sh"
)

# tests/scripts/bastion-boot-verify (#12866) — derived edges could not reach its subject (the suite
# runs the library under `env -i` with a stubbed reader); declared from the repo paths it names, plus
# the reader the library calls by default and the reusable workflow that sources it. #12879: the suite
# also drives the birth-readiness interlock library (scripts/lib/bastion-birth-readiness.sh).
AFFECTED_TESTS_SCRIPTS_BASTION_BOOT_VERIFY_PATHS=(
  ".github/workflows/bastion-host-create.yml"
  "apps/web-platform/infra/scripts/fresh-host-boot-trail.sh"
  "scripts/lib/bastion-birth-readiness.sh"
  "scripts/lib/bastion-boot-verify.sh"
  "scripts/lib/bearer-curl.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/tunnel-connector-census.sh"
  "tests/scripts/lib/bastion-host-replace-gate.sh"
  "tests/scripts/test-bastion-boot-verify.sh"
)

# tests/scripts/bastion-host-replace-gate (#12879) — derived edges could not reach the shared create-side
# checks the gate sources from its own directory, nor the dispatch-line template bastion_replace_next_dispatch
# sources lazily through a variable (_BHRG_BBV -> scripts/lib/bastion-boot-verify.sh, which sources
# bearer-curl.sh); declared from the repo paths the suite and the gate name. (The workflow wiring is the
# bastion-host-replace-workflow suite's; the workflow path stays as harmless over-selection.)
AFFECTED_TESTS_SCRIPTS_BASTION_HOST_REPLACE_GATE_PATHS=(
  ".github/workflows/bastion-host-replace.yml"
  "scripts/lib/bastion-boot-verify.sh"
  "scripts/lib/bearer-curl.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/lib/bastion-gate-common.sh"
  "tests/scripts/lib/bastion-host-replace-gate.sh"
  "tests/scripts/lib/bastion-resources.txt"
  "tests/scripts/lib/plan-gate-preamble.sh"
  "tests/scripts/test-bastion-host-replace-gate.sh"
  # (#12867 C-a, F8) the connector guard sources the census classifier; its route sweep reads the web replace job.
  "scripts/tunnel-connector-census.sh"
  ".github/workflows/apply-web-platform-infra.yml"
  # (#13918) F8-T1 reads the id timer and F8-T2 runs the id sender, both from the files the bastion boots with; F8-T2
  # reads the host name from bastion.tf, and the F8-N rows read the live holders lock.
  "apps/web-platform/infra/bastion.tf"
  "apps/web-platform/infra/tunnel-connector-holders.lock"
  "apps/web-platform/infra/bastion-cloud-init.yml"
  "apps/web-platform/infra/bastion-connector.sh"
)

# tests/scripts/bastion-host-birth-gate (#12866; #12879 review) — derivation reaches the birth gate but
# not the create-side checks it sources from its own directory (bastion-gate-common.sh) nor the address
# list it reads (bastion-resources.txt).
AFFECTED_TESTS_SCRIPTS_BASTION_HOST_BIRTH_GATE_PATHS=(
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/lib/bastion-gate-common.sh"
  "tests/scripts/lib/bastion-resources.txt"
  "tests/scripts/test-bastion-host-birth-gate.sh"
)

# tests/scripts/bastion-host-replace-workflow (#12879, CTO ruling Q-R4) — the suite reads and EXECUTES the
# two reusable bastion workflows' step bodies against the real boot-verify, bearer-curl and
# birth-readiness libraries and the real bastion-cloud-init.yml (symlinked into each fake workspace), and
# reads the credential loader's declared outputs; none of those is an argv literal or a source edge.
AFFECTED_TESTS_SCRIPTS_BASTION_HOST_REPLACE_WORKFLOW_PATHS=(
  ".github/actions/infra-credentials/action.yml"
  ".github/workflows/bastion-host-create.yml"
  ".github/workflows/bastion-host-replace.yml"
  "apps/web-platform/infra/bastion-cloud-init.yml"
  "scripts/lib/bastion-birth-readiness.sh"
  "scripts/lib/bastion-boot-verify.sh"
  "scripts/lib/bearer-curl.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/tunnel-connector-census.sh"
  "tests/scripts/lib/bastion-host-replace-gate.sh"
  "tests/scripts/test-bastion-host-replace-workflow.sh"
)

# tests/scripts/git-data-rung2-evidence-capture — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_GIT_DATA_RUNG2_EVIDENCE_CAPTURE_PATHS=(
  "glob:scripts/followthroughs/*git-data-rung2-evidence-capture*.sh"  # real read; anchor churn 12 commits/90d
  "knowledge-base/engineering/operations/runbooks/git-data-rung2-rehearsal.md"  # tests/scripts/test-git-data-rung2-evidence-capture.sh:1220
  ".github/workflows/git-data-rung2-rehearsal.yml"  # tests/scripts/test-git-data-rung2-evidence-capture.sh:269
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/betterstack-ingest-probe.sh"
  "scripts/betterstack-query.sh"
  "scripts/compound-promote.test.sh"
  "scripts/lib/betterstack-sources.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/sentry-issue.sh"
  "tests/scripts/lib/git-data-birth-readiness-gate.sh"
  "tests/scripts/test-git-data-rung2-evidence-capture.sh"
  "glob:knowledge-base/engineering/operations/runbooks/*git-data-birth.md"  # names-as-data mention; anchor tests/scripts/lib/git-data-birth-readiness-gate.sh churned 15 commits/90d — accept row refused, declared-not-scanned
)

# tests/scripts/git-data-wipe-wedge — derived edges could not reach its subject; the population is DERIVED at run time
# (git ls-files .github/workflows filtered to the workflows that plan or apply the web-platform root, plus the root's HCL
# for the -target dependency closure and the gate libraries those workflows source).
AFFECTED_TESTS_SCRIPTS_GIT_DATA_WIPE_WEDGE_PATHS=(
  ".github/workflows/"
  "glob:apps/web-platform/infra/*.tf"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/lib/"
  "tests/scripts/test-git-data-wipe-wedge.sh"
)

# tests/scripts/eu-location-allowset-parity — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_EU_LOCATION_ALLOWSET_PARITY_PATHS=(
  "apps/web-platform/infra/variables.tf"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/lib/stock-preflight-gate.sh"
  "tests/scripts/test-destroy-guard-regex-parity.sh"
  "tests/scripts/test-eu-location-allowset-parity.sh"
)

# tests/scripts/betterstack-query-archive — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_BETTERSTACK_QUERY_ARCHIVE_PATHS=(
  "scripts/betterstack-query.sh"
  "scripts/followthroughs/zot-restart-plateau-6288.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-betterstack-ingest-probe.sh"
  "tests/scripts/test-betterstack-query-archive.sh"
)

# tests/scripts/betterstack-absence-classifier — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_BETTERSTACK_ABSENCE_CLASSIFIER_PATHS=(
  "scripts/lib/betterstack-absence.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/zot-restart-loop-alarm.sh"
  "tests/scripts/test-betterstack-absence-classifier.sh"
)

# tests/scripts/betterstack-roundtrip-latency — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_BETTERSTACK_ROUNDTRIP_LATENCY_PATHS=(
  "scripts/followthroughs/betterstack-roundtrip-latency-7855.sh"  # tests/scripts/test-betterstack-roundtrip-latency.sh:2
  "scripts/lib/betterstack-absence.sh"
  "scripts/lib/betterstack-sources.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/lint-followthrough-varq-ban.sh"
  "tests/scripts/test-betterstack-roundtrip-latency.sh"
)

# tests/scripts/argv-bearer-sweep (#7843) — derived edges could not reach its subject: the population is
# DISCOVERED (every tracked scripts/followthroughs probe holding a credentialed curl, run under a PATH-shim
# curl), so the edge is the directory prefix, and the rows are keyed off the Rule E baseline.
AFFECTED_TESTS_SCRIPTS_ARGV_BEARER_SWEEP_PATHS=(
  # S7: the stage cp's each listed doc's REAL content into the fixture tree before scanning it —
  # an edit to any of them changes what the assertions run against.
  "plugins/soleur/agents/engineering/infra/infra-security.md"
  "plugins/soleur/agents/engineering/review/deployment-verification-agent.md"
  "plugins/soleur/skills/cf-token-scope/references/widen-playbook.md"
  "plugins/soleur/skills/flag-delete/SKILL.md"
  "plugins/soleur/skills/flag-list/SKILL.md"
  "plugins/soleur/skills/postmerge/SKILL.md"
  "plugins/soleur/skills/postmerge/references/sentry-error-count-delta.md"
  "plugins/soleur/skills/preflight/SKILL.md"
  "plugins/soleur/skills/reproduce-bug/SKILL.md"
  "plugins/soleur/skills/skill-creator/references/api-security.md"
  "plugins/soleur/skills/trigger-cron/SKILL.md"
  # The static Api-Key census greps the real file (cwd is $REPO_ROOT).
  "plugins/soleur/skills/flag-bootstrap/SETUP.md"
  # S5 Guard 1: the census ceiling table is read for the row-identity comparison.
  "scripts/fixtures/shell-trace-refusal/rule-e-census-ceiling.tsv"
  "scripts/followthroughs/"
  # The suite is a split driver (#13099): the assertions live in the sourced fragments, so an edit to
  # any fragment must select the suite. The edge is the directory prefix, never a member list, because
  # the fragment population is derived by the driver's structural preamble, not fixed.
  "tests/scripts/argv-bearer-sweep/"
  # G1 PR-4a (#10937): the parity script is the one HMAC surface this suite still EXECUTES directly under the shim
  # (live status arm, hostile-credential, xtrace, big-secret and mutant rows); it used to be reached only through the retired probes.
  "scripts/check-deploy-script-parity.sh"
  "scripts/inngest-key-rotate.sh"
  "scripts/inngest-link-flip.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/lint-shell-trace-credential-refusal-e.baseline.txt"
  # S2 (#9597): the suite pins the sentences these records carry about the converted surfaces.
  "knowledge-base/engineering/architecture/decisions/ADR-027-process-local-state-for-runners.md"
  "knowledge-base/engineering/architecture/decisions/ADR-100-inngest-dedicated-single-host-singleton-control-plane.md"
  "knowledge-base/engineering/operations/runbooks/betterstack-log-query.md"
  "knowledge-base/engineering/operations/runbooks/inngest-server.md"
  "knowledge-base/legal/article-30-register.md"
  # S3 (ADR-280): the S3 stage derives its population from the workflow and composite step texts and
  # executes the representative `run:` bodies, so an edit to any of them (or to the library) must select it.
  "scripts/lib/bearer-curl.sh"
  ".github/actions/anthropic-preflight/"
  ".github/actions/notify-ops-email/"
  ".github/workflows/board-status-sync.yml"
  ".github/workflows/canary-status.yml"
  ".github/workflows/git-data-cutover.yml"
  ".github/workflows/git-data-rung2-rehearsal.yml"
  ".github/workflows/kb-drift-walker.yml"
  ".github/workflows/rule-audit.yml"
  ".github/workflows/scheduled-inngest-health.yml"
  ".github/workflows/scheduled-prod-version-drift.yml"
  ".github/workflows/scheduled-terraform-drift.yml"
  ".github/workflows/sentry-audit-gate.yml"
  # S4 (ADR-280): the S4 stage executes the REAL step bodies and scripts it names (extracted from the YAML, run under a
  # recording curl) and derives the library-user manifest from the tree, so an edit to any consumer must select it.
  # The repo-wide HMAC census rides the full run: no edge can name "any tracked file".
  ".github/actions/dispatch-web-redeploy/"
  ".github/actions/mint-infra-app-token/"
  ".github/scripts/bump-inngest-bootstrap-pin.sh"
  ".github/workflows/apply-deploy-pipeline-fix.yml"
  ".github/workflows/apply-github-infra.yml"
  ".github/workflows/apply-inngest-rls.yml"
  ".github/workflows/deploy-inngest-image.yml"
  ".github/workflows/restart-inngest-server.yml"
  ".github/workflows/web-platform-release.yml"
  ".github/workflows/workspaces-luks-cutover.yml"
  "apps/web-platform/infra/infra-config-apply.sh"
  "apps/web-platform/infra/infra-config-gate.sh"
  "apps/web-platform/infra/infra-config-verify.sh"
  "apps/web-platform/infra/push-infra-config.sh"
  "apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh"
  "apps/web-platform/scripts/github-app-key-status.sh"
  # The census allow-list and the parity audit pin the cutover script (two held-back argv HMAC arms, 17 converted copies); the live
  # lint row runs the checkout lint on the real tree; the redeploy row sources the seccomp alert emitter and hashes the profile.
  "scripts/cutover-inngest.sh"
  "scripts/lint-workflow-local-action-checkout.py"
  "scripts/probe-github-app-mint.sh"
  "scripts/registry-restore-from-ghcr.sh"
  "scripts/seccomp-unenforced-alert.sh"
  "apps/web-platform/infra/seccomp-bwrap.json"
  "scripts/inngest-liveness-classify.sh"
  "scripts/inngest-restart-poll-classify.sh"
  # S4 manifest member (the S4_SCRIPT_MANIFEST assignment in tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh
  # and the S4_REPLAY_FILES assignment in 06-s4-guard2-rows13-24.sh): the stage names the script in S4_SCRIPT_MANIFEST /
  # S4_REPLAY_FILES and executes/scans its real content under the recording curl.
  "scripts/key-rotate.sh"
  # Real reads: the S4/HMAC census and Rule-E sweep grep the CONTENT of every `git ls-files 'scripts/*.sh'`
  # member (the HM5_HOLDERS census derivation in tests/scripts/argv-bearer-sweep/03-s2b-s2c.sh and the s4_file_has_argv_hmac sweeps in 05-s4-through-guard2-row12.sh) — an edit to any of these changes the derived set the census compares.
  "scripts/betterstack-ingest-probe.sh"
  "scripts/ensure-doppler.sh"
  "scripts/kb-drift-walker.sh"
  "scripts/supabase-advisor-scan.sh"
  "scripts/supabase-logs-query.sh"
  "plugins/soleur/skills/ship/SKILL.md"
  "plugins/soleur/skills/postmerge/references/deploy-status-debugging.md"
  # S9 (#9757 item 2): the stage extracts and EXECUTES the rehearsal workflow's two terraform destroy step bodies under stubs and pins the
  # export position in all four terraform steps, so an edit to that workflow must select it. The scan itself rides the full run.
  ".github/workflows/inngest-provision-rehearsal.yml"
)

# tests/scripts/rule-id-regex-parity — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_RULE_ID_REGEX_PARITY_PATHS=(
  "scripts/lib/test-affected-paths.sh"
  "scripts/lint-rule-ids.py"
  "scripts/rule-prune.sh"
  "tests/scripts/test_rule_id_regex_parity.py"
)

# tests/commands/sync-rule-prune — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_COMMANDS_SYNC_RULE_PRUNE_PATHS=(
  "scripts/lib/test-affected-paths.sh"
  "scripts/retired-rule-ids.txt"
  "scripts/rule-prune.sh"
  "tests/commands/test-sync-rule-prune.sh"
)

# tests/commands/sync-domain-model — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_COMMANDS_SYNC_DOMAIN_MODEL_PATHS=(
  "plugins/soleur/commands/sync.md"
  "plugins/soleur/scripts/domain-model-drift.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/commands/test-sync-domain-model.sh"
)

# tests/scripts/destroy-guard-counter-github — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_DESTROY_GUARD_COUNTER_GITHUB_PATHS=(
  ".github/workflows/apply-github-infra.yml"
  "infra/github/"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/fixtures/"
  "tests/scripts/fixtures/tfplan-real-ruleset-baseline.json"
  "tests/scripts/lib/destroy-guard-filter.jq"
  "tests/scripts/test-destroy-guard-counter.sh"
)

# tests/scripts/destroy-guard-counter-sentry — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_DESTROY_GUARD_COUNTER_SENTRY_PATHS=(
  ".github/workflows/apply-sentry-infra.yml"
  "apps/web-platform/infra/sentry/"
  "knowledge-base/project/specs/archive/20261013-051752-fix-7650-sentry-alert-migration/"
  "scripts/lib/test-affected-paths.sh"
  "scripts/sentry-destroy-counts.sh"
  "tests/scripts/fixtures/"
  "tests/scripts/fixtures/tfplan-sentry-real-baseline.json"
  "tests/scripts/lib/destroy-guard-filter-sentry.jq"
  "tests/scripts/test-destroy-guard-counter-sentry.sh"
)

# tests/scripts/destroy-guard-counter-rundevoo (#12971) — the counter suite's
# subjects are the jq filter, the shipped counts script, and the apply
# workflow whose gate pipeline it mirrors.
AFFECTED_TESTS_SCRIPTS_DESTROY_GUARD_COUNTER_RUNDEVOO_PATHS=(
  ".github/workflows/apply-rundevoo-infra.yml"
  "scripts/rundevoo-destroy-counts.sh"
  "tests/scripts/lib/destroy-guard-filter-rundevoo.jq"
  "tests/scripts/test-destroy-guard-counter-rundevoo.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# tests/scripts/rundevoo-destroy-gate-verdict — subjects are the verdict
# script and the aggregator job that calls it.
AFFECTED_TESTS_SCRIPTS_RUNDEVOO_DESTROY_GATE_VERDICT_PATHS=(
  ".github/workflows/apply-rundevoo-infra.yml"
  "scripts/rundevoo-destroy-gate-verdict.sh"
  "tests/scripts/test-rundevoo-destroy-gate-verdict.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# tests/scripts/single-job-required-gates — subjects are the three collapsed
# required-check workflows and the verdict scripts its E-row executes (#14320).
AFFECTED_TESTS_SCRIPTS_SINGLE_JOB_REQUIRED_GATES_PATHS=(
  ".github/workflows/apply-sentry-infra.yml"
  ".github/workflows/apply-rundevoo-infra.yml"
  ".github/workflows/vendor-pin-verify.yml"
  "scripts/sentry-destroy-gate-verdict.sh"
  "scripts/rundevoo-destroy-gate-verdict.sh"
  "scripts/vendor-pin-gate-verdict.sh"
  "tests/scripts/test-single-job-required-gates.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# tests/scripts/rundevoo-squash-ack-detect — subjects are the squash-body
# emulator and the workflow gate that calls it.
AFFECTED_TESTS_SCRIPTS_RUNDEVOO_SQUASH_ACK_DETECT_PATHS=(
  ".github/workflows/apply-rundevoo-infra.yml"
  "scripts/rundevoo-squash-ack-detect.sh"
  "tests/scripts/test-rundevoo-squash-ack-detect.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# tests/scripts/rundevoo-dns-set-equality — subjects are the probe script,
# the drift leg that invokes it, the zone.tf import block the zone id is
# derived from, and the shared bearer helper it sources.
AFFECTED_TESTS_SCRIPTS_RUNDEVOO_DNS_SET_EQUALITY_PATHS=(
  ".github/workflows/apply-rundevoo-infra.yml"
  ".github/workflows/scheduled-terraform-drift.yml"
  "apps/cla-evidence/scripts/_cf-admin-token.sh"
  "infra/rundevoo-run/"
  "scripts/rundevoo-dns-set-equality.sh"
  "tests/scripts/test-rundevoo-dns-set-equality.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# tests/scripts/soleur-ai-dnssec-drift — #12982 out-of-band soleur.ai DNSSEC posture drift probe + workflow wiring.
AFFECTED_TESTS_SCRIPTS_SOLEUR_AI_DNSSEC_DRIFT_PATHS=(
  ".github/workflows/scheduled-terraform-drift.yml"
  "apps/cla-evidence/scripts/_cf-admin-token.sh"
  "scripts/soleur-ai-dnssec-drift.sh"
  "tests/scripts/test-soleur-ai-dnssec-drift.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/host-image-coherence-preflight — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_HOST_IMAGE_COHERENCE_PREFLIGHT_PATHS=(
  ".github/workflows/apply-web-platform-infra.yml"
  "apps/web-platform/infra/cloud-init.yml"
  "apps/web-platform/infra/scripts/host-image-coherence-preflight.sh"
  "apps/web-platform/infra/server.tf"
  "knowledge-base/engineering/operations/runbooks/web-host-birth.md"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-host-image-coherence-preflight.sh"
)

# tests/scripts/vector-redeliver-wiring — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_VECTOR_REDELIVER_WIRING_PATHS=(
  ".github/actions/cf-tunnel-ssh-bridge/"
  ".github/workflows/apply-web-platform-infra.yml"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/lib/vector-redeliver-gate.sh"
  "tests/scripts/test-registry-d10-workflow-wiring.sh"
  "tests/scripts/test-vector-redeliver-wiring.sh"
)

# tests/scripts/main-duplicate-skip — the proof script is invoked by workflow
# steps; derived edges could not reach them, so the five gated workflows are
# declared here.
AFFECTED_TESTS_SCRIPTS_MAIN_DUPLICATE_SKIP_PATHS=(
  ".github/workflows/infra-validation.yml"
  ".github/workflows/skill-security-scan-corpus.yml"
  ".github/workflows/tenant-integration.yml"
  ".github/workflows/validate-vector-config.yml"
  ".github/workflows/vendor-pin-verify.yml"
  "scripts/lib/test-affected-paths.sh"
  "scripts/main-push-duplicate-skip.sh"
  "tests/scripts/test-main-duplicate-skip.sh"
)

# tests/scripts/registry-delivery-change-mutation-battery — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_REGISTRY_DELIVERY_CHANGE_MUTATION_BATTERY_PATHS=(
  "scripts/guard-vacuity-floor.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/test-all.sh"
  "tests/scripts/"
  "tests/scripts/test-registry-delivery-change-mutation-battery.sh"
  "tests/scripts/test-registry-delivery-change.sh"
)

# tests/scripts/registry-d10-workflow-wiring — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_REGISTRY_D10_WORKFLOW_WIRING_PATHS=(
  ".github/workflows/apply-web-platform-infra.yml"  # tests/scripts/test-registry-d10-workflow-wiring.sh:35
  ".github/actions/cf-tunnel-registry-bridge/action.yml"  # tests/scripts/test-registry-d10-workflow-wiring.sh:37
  "scripts/derive-app-domain-base.sh"
  "scripts/derive-app-domain-base.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/registry-restore-from-ghcr.sh"
  "tests/scripts/lib/restore-engine-header.sh"
  "tests/scripts/test-registry-d10-workflow-wiring.sh"
)

# tests/scripts/zot-log-channel-probe — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_ZOT_LOG_CHANNEL_PROBE_PATHS=(
  "scripts/betterstack-query.sh"  # tests/scripts/test-zot-log-channel-probe.sh:10
  "scripts/followthroughs/zot-log-channel-7440.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/lint-followthrough-varq-ban.sh"
  "tests/scripts/test-zot-log-channel-probe.sh"
)

# tests/scripts/git-data-root-key-arm — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_GIT_DATA_ROOT_KEY_ARM_PATHS=(
  "plugins/soleur/test/test-helpers.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/lib/gate-suite-harness.sh"
  "tests/scripts/lib/git-data-root-key-arm-gate.sh"
  "tests/scripts/test-git-data-root-key-arm.sh"
)

# tests/scripts/destroy-guard-sentry-scope-guard — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_DESTROY_GUARD_SENTRY_SCOPE_GUARD_PATHS=(
  "apps/web-platform/infra/sentry/"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/lib/destroy-guard-filter-sentry.jq"
  "tests/scripts/test-destroy-guard-sentry-scope-guard.sh"
)

# tests/scripts/sentry-full-root-apply — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_SENTRY_FULL_ROOT_APPLY_PATHS=(
  ".github/workflows/apply-sentry-infra.yml"
  "knowledge-base/project/learnings/2026-07-15-narrowing-is-not-anchoring-and-a-documented-class-recurred-four-times-in-one-pr.md"
  "knowledge-base/project/learnings/test-failures/2026-06-17-grep-assertion-over-script-body-false-matches-own-comments.md"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/fixtures/"
  "tests/scripts/lib/destroy-guard-filter-sentry.jq"
  "tests/scripts/test-destroy-guard-sentry-scope-guard.sh"
  "tests/scripts/test-sentry-full-root-apply.sh"
)

# tests/scripts/sentry-alert-adoption-guards — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_SENTRY_ALERT_ADOPTION_GUARDS_PATHS=(
  ".github/workflows/apply-sentry-infra.yml"
  "scripts/lib/test-affected-paths.sh"
  "scripts/sentry-adoption-plan-assert.sh"
  "scripts/sentry-create-gate.sh"
  "scripts/sentry-forget-import-bijection.sh"
  "scripts/sentry-issue-alert-create-tripwire.sh"
  "scripts/sentry-monitor-binding-gate.sh"
  "tests/scripts/test-destroy-guard-counter-sentry.sh"
  "tests/scripts/test-sentry-alert-adoption-guards.sh"
  "tests/scripts/test-sentry-destroy-counts.sh"
)

# tests/scripts/sentry-ac17-derived-counts — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_SENTRY_AC17_DERIVED_COUNTS_PATHS=(
  ".github/workflows/apply-sentry-infra.yml"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-sentry-ac17-derived-counts.sh"
)

# tests/scripts/sentry-alert-drift-workflow — the W7 row runs the REAL probe (scripts/sentry-alert-live-
# fidelity.sh) with only the auth/org/rules envs stubbed, so the probe reads the REAL reference, vendor-
# defaults and frozen-capture files through its default seams.
AFFECTED_TESTS_SCRIPTS_SENTRY_ALERT_DRIFT_WORKFLOW_PATHS=(
  ".github/workflows/scheduled-sentry-alert-drift.yml"  # tests/scripts/test-sentry-alert-drift-workflow.sh:36
  "apps/web-platform/infra/sentry/alert-reference.json"  # ./.soleur/cache/affected-derive/v1/4fe57c35c9cb362c1f15237b0357f0501fbae54b.rec:80:probe
  "apps/web-platform/infra/sentry/vendor-default-workflows.json"  # ./.soleur/cache/affected-derive/v1/4fe57c35c9cb362c1f15237b0357f0501fbae54b.rec:219
  "knowledge-base/project/specs/archive/20261013-051752-fix-7650-sentry-alert-migration/phase2-live-workflows-capture-2026-09-04.json"
  "knowledge-base/project/specs/archive/20261013-051752-fix-7650-sentry-alert-migration/phase34-live-workflows-capture-2026-09-09.json"  # AFFECTED_TESTS_SCRIPTS_SENTRY_ALERT_DRIFT_WORKFLOW_PATHS
  "scripts/alarm-issue-filing-guard.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/sentry-alert-live-fidelity.sh"
  "tests/scripts/test-sentry-alert-drift-workflow.sh"
)

# tests/scripts/sentry-monitors-audit-class-d — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_SENTRY_MONITORS_AUDIT_CLASS_D_PATHS=(
  "apps/web-platform/scripts/sentry-monitors-audit.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-sentry-monitors-audit-class-d.sh"
)

# scripts/md-to-mrkdwn — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_SCRIPTS_MD_TO_MRKDWN_PATHS=(
  "plugins/soleur/test/reusable-release-idempotency.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/md-to-mrkdwn.test.mjs"
)

# scripts/skill-security-scan-step-body — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_SCRIPTS_SKILL_SECURITY_SCAN_STEP_BODY_PATHS=(
  ".github/workflows/skill-security-scan-postmerge.yml"
  ".github/workflows/pr-quality-guards.yml"
  "plugins/soleur/skills/skill-security-scan/scripts/parse-override.sh"
  "plugins/soleur/skills/skill-security-scan/scripts/run-scan.sh"
  "scripts/guard-vacuity-floor.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/skill-security-scan-step-body.test.sh"
)

# scripts/secret-scan-smoke-gate (#9727, ADR-276 S1) — the suite extracts the smoke-relevance step body and the
# smoke-tests job from the workflow, reads scripts/required-checks.txt and the canonical required-checks ruleset JSON,
# and sweeps every tracked file (git ls-files) through the body; declared from the repo paths its suite file names
# (a directory entry carries a trailing slash). The runbook is named as text and as a subject operand, not read; the
# edge is the conservative cover for the kb-consumer ratchet, since SUBJECT_RE lists that exact path.
AFFECTED_SCRIPTS_SECRET_SCAN_SMOKE_GATE_PATHS=(
  ".github/workflows/secret-scan.yml"
  ".gitleaks.toml"
  "apps/web-platform/scripts/"
  "knowledge-base/engineering/operations/secret-scanning.md"
  "scripts/ci-required-ruleset-canonical-required-status-checks.json"
  "scripts/guard-vacuity-floor.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/required-checks.txt"
  "scripts/secret-scan-smoke-gate.test.sh"
)

# scripts/learning-retrieval-bench — the suite runs the bench script's own --self-test and AT5 hybrid checks under a
# hostile environment; the learnings/ edge is the conservative cover for the kb-consumer ratchet.
AFFECTED_SCRIPTS_LEARNING_RETRIEVAL_BENCH_PATHS=(
  "knowledge-base/project/learnings/"
  "scripts/guard-vacuity-floor.test.sh"
  "scripts/learning-retrieval-bench.sh"
  "scripts/learning-retrieval-bench.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/ci-push-dedupe (#9512, ADR-276 S2; S4 PR B) — the suite extracts the push-dedupe proof step from ci.yml and executes it,
# parses the eight gated conditions and pins the test aggregator. It reads two further repo files: the release workflow (it EXTRACTS
# and EXECUTES that workflow's declared-path budget function against ci.yml) and the pr-selection driver (the leg-parity row reads its
# gateable-leg list and its final-block regex). Declared from the repo paths its suite file names (guard-vacuity-floor.test.sh is the
# meta-guard that drives its floor).
AFFECTED_SCRIPTS_CI_PUSH_DEDUPE_PATHS=(
  ".github/workflows/ci.yml"
  ".github/workflows/web-platform-release.yml"
  "glob:plugins/soleur/test/*ci-test-aggregator-diagnosis.test*.sh"  # real read; anchor churn 9 commits/90d
  "glob:plugins/soleur/test/*ci-e2e-skip-anchors.test*.sh"  # real read; exact-file spelling would reveal 15 accept rows
  "scripts/ci-push-dedupe.test.sh"
  "scripts/guard-vacuity-floor.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/ci-draft-light (#9728, ADR-276 S3) — the suite extracts the draft-light step, the four gated conditions and the test
# aggregator's draft arm from ci.yml and executes them; it also reads the required-check name sources it pins the gated set against.
# Declared from the repo paths its suite file names (guard-vacuity-floor.test.sh is the meta-guard that drives its floor).
AFFECTED_SCRIPTS_CI_DRAFT_LIGHT_PATHS=(
  ".github/workflows/ci.yml"
  ".github/actions/bot-pr-with-synthetic-checks/action.yml"
  "apps/web-platform/server/inngest/functions/_cron-safe-commit.ts"
  "infra/github/ruleset-ci-required.tf"
  "scripts/ci-draft-light.test.sh"
  "scripts/ci-required-ruleset-canonical-required-status-checks.json"
  "scripts/guard-vacuity-floor.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/required-checks.txt"
)

# scripts/ci-oracle-lane (#12156, ADR-276 amendment) — the suite EXECUTES the oracle-lane driver against throwaway git
# fixtures (surface members, every exclusion, the hunk-extent arms, output grammar, the lock env-read and the
# fail-closed defaults) and asserts manifest↔registration parity for scripts/ci-oracle-lane-suites.txt. ci.yml is an
# edge because the suite pins the oracle-selection/oracle-index-check wiring and the ORACLE-ONLY-SKIP arm. Declared
# edge set, not always-on; self-includes this file per the SELF-INCLUSION rule.
AFFECTED_SCRIPTS_CI_ORACLE_LANE_PATHS=(
  ".github/workflows/ci.yml"
  "scripts/ci-oracle-lane-suites.txt"
  "scripts/ci-oracle-lane-legs.tsv"
  "scripts/suite-durations.tsv"  # check_legs() joins it for the per-leg budget trigger — its state feeds the verdict
  "scripts/ci-oracle-lane.sh"
  "scripts/ci-oracle-lane.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/ci-oracle-review (#10859, PR3b) — the suite executes the driver scripts/ci-oracle-review.sh under
# PATH stubs, reads scripts/merge-queue-cla-verify.sh for the enumeration parity pin, and reads
# .github/workflows/ci.yml for the job-wiring pins (the awk extraction of the oracle-review-required job
# block the review fix round added at scripts/ci-oracle-review.test.sh:426), and opens
# scripts/ci-oracle-surface.txt for the committed oracle-list pins. Naming-only paths
# (the retired replay module's name lives in legacy-fallback fixture text) carry
# no real reads; the suite never opens them.
AFFECTED_SCRIPTS_CI_ORACLE_REVIEW_PATHS=(
  ".github/workflows/ci.yml"
  "scripts/ci-oracle-surface.txt"
  "scripts/ci-oracle-review.sh"
  "scripts/ci-oracle-review.test.sh"
  "scripts/merge-queue-cla-verify.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)

# scripts/ci-parked-hold (#12396) — the suite runs scripts/ci-parked-hold.sh under a stubbed gh, extracts the
# parked-hold steps from .github/workflows/secret-scan.yml, and reads scripts/lib/umbrella-member.sh,
# .github/CODEOWNERS and scripts/required-checks.txt for the wiring pins. Section G copies EVERY file under
# .github/workflows/ into a scratch repo and runs scripts/lint-umbrella-aggregate.sh there (the lint's census
# reads all of them; ci.yml and pr-quality-guards.yml carry the other required umbrellas it mutates), and the
# queue-ref parity pin reads scripts/ci-oracle-review.sh and scripts/merge-queue-cla-verify.sh.
# Edge set = the files it opens.
AFFECTED_SCRIPTS_CI_PARKED_HOLD_PATHS=(
  ".github/workflows/"
  ".github/CODEOWNERS"
  "scripts/ci-parked-hold.sh"
  "scripts/ci-parked-hold.test.sh"
  "scripts/ci-oracle-review.sh"
  "scripts/lint-umbrella-aggregate.sh"
  "scripts/lib/umbrella-member.sh"
  "scripts/merge-queue-cla-verify.sh"
  "scripts/required-checks.txt"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)

# scripts/ci-kb-archive-gate (#13123) — the suite runs scripts/ci-kb-archive-gate.sh under a stubbed gh, runs the real
# PreToolUse hook (which sources .claude/hooks/lib/, and through it _CLOSURE_LEAF_INCIDENTS_LIBS) over the same commits,
# parses .github/workflows/ci.yml for the wiring pins, and reads scripts/ci-parked-hold.sh (queue-ref parity),
# .github/CODEOWNERS and scripts/required-checks.txt, and runs archive-kb.sh as the printed remedy. Edge set = the files it opens.
AFFECTED_SCRIPTS_CI_KB_ARCHIVE_GATE_PATHS=(
  "${_CLOSURE_LEAF_INCIDENTS_LIBS[@]}"
  ".claude/hooks/lib/"
  ".claude/hooks/ship-kb-archive-gate.sh"
  ".github/CODEOWNERS"
  ".github/workflows/ci.yml"
  "plugins/soleur/skills/archive-kb/scripts/archive-kb.sh"
  "scripts/ci-kb-archive-gate.sh"
  "scripts/ci-kb-archive-gate.test.sh"
  "scripts/ci-parked-hold.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
  "scripts/required-checks.txt"
)

# scripts/legal-acceptance-counts (#12429) — the suite runs scripts/legal-acceptance-counts.sh against a stubbed
# fetch and sources plugins/soleur/scripts/lib/bearer-fetch.sh through it. Edge set = the files it opens.
AFFECTED_SCRIPTS_LEGAL_ACCEPTANCE_COUNTS_PATHS=(
  "scripts/legal-acceptance-counts.sh"
  "scripts/legal-acceptance-counts.test.sh"
  "plugins/soleur/scripts/lib/bearer-fetch.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)

# plugins/soleur/test/bot-synthetic-unreachability.test.sh (#10859, PR3b) — reads the composite action's
# ALLOWED_PATHS, reads the committed oracle surface list (the replay-module import retired with the S4
# evidence layer, 2026-11-09), and pins the oracle-review-required context in required-checks.txt. Edge
# set = the files it opens.
AFFECTED_PLUGINS_SOLEUR_TEST_BOT_SYNTHETIC_UNREACHABILITY_TEST_SH_PATHS=(
  ".github/actions/bot-pr-with-synthetic-checks/action.yml"
  "scripts/ci-oracle-surface.txt"
  "scripts/required-checks.txt"
  "scripts/lib/test-affected-paths.sh"
  "plugins/soleur/test/bot-synthetic-unreachability.test.sh"
)

# plugins/soleur/test/ci-shard-totality-skip (#9729, ADR-276 amendment) — the suite pins the shard-totality classify step in
# ci.yml, executes the classifier script, and sweeps every workflow for the falsy-middle ternary shape, so the one corpus it walks
# is .github/workflows. Declared from the repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_CI_SHARD_TOTALITY_SKIP_TEST_SH_PATHS=(
  ".github/workflows/"
  "plugins/soleur/test/ci-shard-totality-skip.test.sh"
  "scripts/ci-e2e-classify.sh"
  "scripts/ci-shard-totality-classify.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/ci-webplat-mutations-skip (#12717) — pins the webplat mutation classify/skip wiring in ci.yml,
# smoke-tests the shared classifier, verifies the executed-step harness registration, and pins all three batteries'
# sandbox markdown isolation controls. Declared from the repo paths its suite file opens.
AFFECTED_PLUGINS_SOLEUR_TEST_CI_WEBPLAT_MUTATIONS_SKIP_TEST_SH_PATHS=(
  ".github/workflows/"
  "apps/web-platform/"
  "plugins/soleur/test/ci-classify-step-exec.test.sh"
  "plugins/soleur/test/lib/"
  "plugins/soleur/skills/"
  "plugins/soleur/agents/"
  "plugins/soleur/commands/"
  "plugins/soleur/test/ci-webplat-mutations-kb-census.py"
  "plugins/soleur/test/ci-webplat-mutations-skip.test.sh"
  "scripts/ci-shard-totality-classify.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/scripts/resolve-regenerable-conflicts.test.sh (#8631, ADR-235) — its corpus
# walk is sandbox-only (synthetic repos + fixture trees); the real subject is the resolver SUT
# and the render arm it stubs, so the scan is scoped and the edges are honest.
AFFECTED_PLUGINS_SOLEUR_SCRIPTS_RESOLVE_REGENERABLE_CONFLICTS_TEST_SH_PATHS=(
  # AC9 git-greps the real corpus for repo-relative invocations of the resolver/renderer.
  "AGENTS.rules.md"  # plugins/soleur/scripts/resolve-regenerable-conflicts.test.sh:747
  "plugins/soleur/scripts/resolve-regenerable-conflicts.sh"
  "plugins/soleur/scripts/resolve-regenerable-conflicts.test.sh"
  "plugins/soleur/scripts/render-c4-model.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/ci-concurrency-key.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_CI_CONCURRENCY_KEY_TEST_SH_PATHS=(
  ".github/workflows/"
  ".github/workflows/ci.yml"
  "plugins/soleur/test/ci-concurrency-key.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/merge-effect-class-parity.test.sh — derived edges could not reach its subject (the workflows' trigger
# blocks); declared from the repo paths its suite file names. Editing the classifier's allowlist is the exact weakening it catches.
AFFECTED_PLUGINS_SOLEUR_TEST_MERGE_EFFECT_CLASS_PARITY_TEST_SH_PATHS=(
  ".github/workflows/"
  "plugins/soleur/scripts/merge-effect-class.sh"
  "plugins/soleur/scripts/merge-effect-class.ci-only.tsv"
  "plugins/soleur/test/merge-effect-class-parity.test.sh"
  "plugins/soleur/test/workflow-run-deploy-invariants.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/scripts/merge-effect-class.test.sh — reads the consumer sentence in operator-holds.md and the parity suite.
AFFECTED_PLUGINS_SOLEUR_SCRIPTS_MERGE_EFFECT_CLASS_TEST_SH_PATHS=(
  "plugins/soleur/scripts/merge-effect-class.sh"
  "plugins/soleur/scripts/merge-effect-class.ci-only.tsv"
  "plugins/soleur/scripts/merge-effect-class.test.sh"
  "plugins/soleur/skills/ship/references/operator-holds.md"
  "plugins/soleur/test/merge-effect-class-parity.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/ship-prepush-secret-scan.test.sh — reads the script under test, the ship SKILL.md call site, the repo's own
# gitleaks pack and the CI range arm it must stay in parity with; the shared libs it sources are named so an edit to them selects it.
AFFECTED_PLUGINS_SOLEUR_TEST_SHIP_PREPUSH_SECRET_SCAN_TEST_SH_PATHS=(
  ".github/workflows/secret-scan.yml"
  ".claude/hooks/lib/incidents.sh"
  ".claude/hooks/ship-unpushed-commits-gate.sh"
  ".gitleaks.toml"
  "plugins/soleur/skills/review/SKILL.md"
  "plugins/soleur/skills/ship/SKILL.md"
  "plugins/soleur/skills/ship/scripts/prepush-secret-scan.sh"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "plugins/soleur/test/lib/gitleaks-probe.sh"
  "plugins/soleur/test/ship-prepush-secret-scan.test.sh"
  "plugins/soleur/test/test-helpers.sh"
  "scripts/lib/rule-metrics-constants.sh"
  "scripts/lib/scratch-root.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_CI_TEST_AGGREGATOR_DIAGNOSIS_TEST_SH_PATHS=(
  ".github/workflows/"
  ".github/workflows/ci.yml"
  "knowledge-base/legal/compliance-posture.md"  # one-hop transitive via scripts/lint-encryption-posture.py (#13767)
  "knowledge-base/operations/expenses.md"  # one-hop transitive via scripts/lint-encryption-posture.py (#13767)
  "plugins/soleur/test/ci-test-aggregator-diagnosis.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/deploy-script-tests-aggregator-diagnosis.test.sh — same class as
# the ci.yml sibling above; declared from the repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_DEPLOY_SCRIPT_TESTS_AGGREGATOR_DIAGNOSIS_TEST_SH_PATHS=(
  ".github/workflows/"
  ".github/workflows/infra-validation.yml"
  "plugins/soleur/test/deploy-script-tests-aggregator-diagnosis.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/ci-path-gating.test.sh — #8897 path-gating pins; derived edges could
# not reach its two workflow subjects; declared from the repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_CI_PATH_GATING_TEST_SH_PATHS=(
  ".github/workflows/"
  ".github/workflows/pr-quality-guards.yml"
  ".github/scripts/check-client-pii-sentry.sh"
  ".github/scripts/check-settings-integrity.sh"
  ".github/scripts/check-sweep-completeness.sh"
  "plugins/soleur/test/ci-path-gating.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/infra-validation-detect.test.sh — walks a corpus (the
# TS13b sentinel census `find`s under apps/ + infra/) and pins the workflow's
# run-block structurally; declared from the repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_INFRA_VALIDATION_DETECT_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  ".github/workflows/infra-validation.yml"
  "apps/"
  "infra/"
  "plugins/soleur/test/infra-validation-detect.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/concurrent-ship.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_CONCURRENT_SHIP_TEST_SH_PATHS=(
  "plugins/soleur/scripts/lib/session-state.sh"
  "plugins/soleur/skills/git-worktree/SKILL.md"
  "plugins/soleur/skills/merge-pr/SKILL.md"
  "plugins/soleur/skills/one-shot/SKILL.md"
  "plugins/soleur/skills/product-roadmap/SKILL.md"
  "plugins/soleur/skills/schedule/SKILL.md"
  "plugins/soleur/skills/ship/SKILL.md"
  "plugins/soleur/skills/work/SKILL.md"
  "plugins/soleur/test/concurrent-ship.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/flag-detach-shared.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_FLAG_DETACH_SHARED_TEST_SH_PATHS=(
  "plugins/soleur/skills/flag-set-role/scripts/flip.sh"
  "plugins/soleur/test/flag-detach-shared.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/flip-update-existing-override.test.sh — extracts fs_api, read_feature_segment_id and
# flip_segment_in_env out of flip.sh by content at run time, so no derived import edge reaches its subject;
# declared from the script it names.
AFFECTED_PLUGINS_SOLEUR_TEST_FLIP_UPDATE_EXISTING_OVERRIDE_TEST_SH_PATHS=(
  "plugins/soleur/skills/flag-set-role/scripts/flip.sh"
  "plugins/soleur/test/flip-update-existing-override.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/flip-credential-broker-org-mirror.test.sh — extracts ORG_MIRROR_FLAGS and the
# Doppler mirror / read-back helpers out of flip.sh by content at run time, so no derived import edge
# reaches its subject; declared from the script it names (#13946 D1(i), CTO-3).
AFFECTED_PLUGINS_SOLEUR_TEST_FLIP_CREDENTIAL_BROKER_ORG_MIRROR_TEST_SH_PATHS=(
  "plugins/soleur/skills/flag-set-role/scripts/flip.sh"
  "plugins/soleur/test/flip-credential-broker-org-mirror.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/flagsmith-stdin-config.test.sh — extracts the shipped `_bearer_ok` + `fs_api` text out of each
# Flagsmith operator script at run time, so no derived import edge reaches its subjects; declared from the four
# scripts it names.
AFFECTED_PLUGINS_SOLEUR_TEST_FLAGSMITH_STDIN_CONFIG_TEST_SH_PATHS=(
  "plugins/soleur/skills/flag-create/scripts/create.sh"
  "plugins/soleur/skills/flag-delete/scripts/delete.sh"
  "plugins/soleur/skills/flag-list/scripts/list.sh"
  "plugins/soleur/skills/flag-set-role/scripts/flip.sh"
  "plugins/soleur/test/flagsmith-stdin-config.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/flag-org-scoping-pr2.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_FLAG_ORG_SCOPING_PR2_TEST_SH_PATHS=(
  "plugins/soleur/skills/flag-create/scripts/create.sh"
  "plugins/soleur/skills/flag-set-role/scripts/flip.sh"
  "plugins/soleur/test/flag-org-scoping-pr2.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/git-fixture-env-shell.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_GIT_FIXTURE_ENV_SHELL_TEST_SH_PATHS=(
  "plugins/soleur/test/git-fixture-env-shell.test.sh"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/heartbeat-reconcile-issue-step.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_HEARTBEAT_RECONCILE_ISSUE_STEP_TEST_SH_PATHS=(
  ".github/actions/notify-ops-email/action.yml"
  ".github/workflows/scheduled-terraform-drift.yml"
  "plugins/soleur/lib/heartbeat-live-reconcile.ts"
  "plugins/soleur/test/heartbeat-reconcile-issue-step.test.sh"
  "scripts/lib/bearer-curl.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/sole-copy-drift-check.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_SOLE_COPY_DRIFT_CHECK_TEST_SH_PATHS=(
  ".github/actions/infra-credentials/action.yml"
  ".github/actions/notify-ops-email/action.yml"
  ".github/workflows/scheduled-terraform-drift.yml"
  "apps/web-platform/infra/inngest-redis-luks.tf"
  "apps/web-platform/infra/workspaces-luks.tf"
  "knowledge-base/engineering/architecture/decisions/ADR-119-luks-at-rest-for-the-live-workspaces-volume.md"
  "knowledge-base/engineering/architecture/decisions/ADR-282-sole-copy-luks-volume-protection-set.md"
  "knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md"
  "knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md"
  "knowledge-base/engineering/operations/runbooks/workspaces-luks-cutover-6604.md"
  "plugins/soleur/skills/postmerge/SKILL.md"
  "plugins/soleur/test/lib/gha-expr.py"
  "plugins/soleur/test/sole-copy-drift-check.test.sh"
  "scripts/lib/bearer-curl.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/deploy-channel-absent-check.test.sh (#13587, Guard 3) — parses the drift workflow's
# deploy-channel-absent-check job (and its Doppler pin against the sole-copy job) plus the check script's text.
AFFECTED_PLUGINS_SOLEUR_TEST_DEPLOY_CHANNEL_ABSENT_CHECK_TEST_SH_PATHS=(
  ".github/workflows/scheduled-terraform-drift.yml"
  "plugins/soleur/test/deploy-channel-absent-check.test.sh"
  "scripts/check-deploy-channel-absent-prd-terraform.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/hosted-ship-shallow-merge-base.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_HOSTED_SHIP_SHALLOW_MERGE_BASE_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "plugins/soleur/test/hosted-ship-shallow-merge-base.test.sh"
  "plugins/soleur/test/test-helpers.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/kb-search-lockstep.test.sh — Stage 2 paraphrase retirement & CLI/scope/script lockstep (#13310).
AFFECTED_PLUGINS_SOLEUR_TEST_KB_SEARCH_LOCKSTEP_TEST_SH_PATHS=(
  "plugins/soleur/lib/kb-semantic/paths.mjs"
  "plugins/soleur/skills/kb-search/"
  "plugins/soleur/test/kb-search-lockstep.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/machinery-drain-floor.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_MACHINERY_DRAIN_FLOOR_TEST_SH_PATHS=(
  ".github/workflows/scheduled-machinery-drain.yml"
  "plugins/soleur/skills/drain-labeled-backlog/SKILL.md"
  "plugins/soleur/test/machinery-drain-floor.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/claude-code-action-auth.test.sh — a census over every workflow file; any
# new or edited workflow under .github/workflows/ can add a consumer (or strip a token path), so
# the directory prefix is the edge. Derived edges reach none of the workflow subjects.
AFFECTED_PLUGINS_SOLEUR_TEST_CLAUDE_CODE_ACTION_AUTH_TEST_SH_PATHS=(
  ".github/workflows/"
  "plugins/soleur/test/claude-code-action-auth.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/main-health-monitor-workflow.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_MAIN_HEALTH_MONITOR_WORKFLOW_TEST_SH_PATHS=(
  ".github/workflows/ci.yml"  # plugins/soleur/test/main-health-monitor-workflow.test.sh:50
  ".github/workflows/infra-validation.yml"  # plugins/soleur/test/main-health-monitor-workflow.test.sh:48
  ".github/workflows/main-health-monitor.yml"
  "apps/web-platform/infra/"
  "apps/web-platform/infra/inngest.test.sh"
  "apps/web-platform/infra/run-registered-suites.sh"
  "knowledge-base/project/learnings/best-practices/"
  "plugins/soleur/test/main-health-monitor-workflow.test.sh"
  "scripts/lib/scratch-root.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/lint-workflow-errexit-capture.py"
  "scripts/test-all.sh"
)

# plugins/soleur/test/registry-host-replace-dispatch-verdict.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_REGISTRY_HOST_REPLACE_DISPATCH_VERDICT_TEST_SH_PATHS=(
  ".github/workflows/registry-host-replace-dispatch.yml"
  "apps/web-platform/infra/cloud-init-registry.yml"
  "plugins/soleur/test/"
  "plugins/soleur/test/registry-host-replace-dispatch-verdict.test.sh"
  "scripts/guard-vacuity-floor.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/test-all.sh"
)

# plugins/soleur/test/resolve-target-decision.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_RESOLVE_TARGET_DECISION_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  ".github/workflows/web-platform-release.yml"
  "plugins/soleur/test/resolve-target-decision.test.sh"
  "scripts/guard-vacuity-floor.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/lint-workflow-errexit-capture.py"
)

# plugins/soleur/test/reusable-release-degraded-pointer.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_REUSABLE_RELEASE_DEGRADED_POINTER_TEST_SH_PATHS=(
  ".github/workflows/reusable-release.yml"
  "plugins/soleur/test/reusable-release-degraded-pointer.test.sh"
  "scripts/betterstack-query.sh"
  "scripts/guard-vacuity-floor.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/reusable-release-idempotency.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_REUSABLE_RELEASE_IDEMPOTENCY_TEST_SH_PATHS=(
  ".github/workflows/reusable-release.yml"
  "plugins/soleur/test/reusable-release-idempotency.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/md-to-mrkdwn.mjs"
  "scripts/md-to-mrkdwn.test.mjs"
)

# plugins/soleur/test/reusable-release-push-failed-marker.test.sh — derived edges could not reach its subject (it parses
# the workflow with PyYAML and executes the marker step's run: body); declared from the repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_REUSABLE_RELEASE_PUSH_FAILED_MARKER_TEST_SH_PATHS=(
  ".github/workflows/reusable-release.yml"
  "knowledge-base/engineering/operations/runbooks/web-platform-release-image-push-failed.md"
  "plugins/soleur/test/fixture-dir-operand-assert.test.sh"
  "plugins/soleur/test/reusable-release-push-failed-marker.test.sh"
  "plugins/soleur/test/test-helpers.sh"
  "scripts/guard-vacuity-floor.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/reusable-release-zot-mirror-retry.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_REUSABLE_RELEASE_ZOT_MIRROR_RETRY_TEST_SH_PATHS=(
  ".github/actions/cf-tunnel-registry-bridge/action.yml"
  ".github/workflows/reusable-release.yml"
  "plugins/soleur/test/reusable-release-zot-mirror-retry.test.sh"
  "scripts/betterstack-query.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/zot-mirror-diagnosis.test.sh"
  "knowledge-base/engineering/operations/runbooks/zot-registry-revert.md"  # one hop: scripts/zot-mirror-diagnosis.test.sh pins the marker's runbook= pointer (#12937)
)

# plugins/soleur/test/zot-bridge-marker-emission.test.sh — derived edges reach only the suite and plugins/soleur/
# (its subjects are named through $REPO_ROOT/... variables); declared from the repo paths its suite file names (#12937).
AFFECTED_PLUGINS_SOLEUR_TEST_ZOT_BRIDGE_MARKER_EMISSION_TEST_SH_PATHS=(
  ".github/actions/cf-tunnel-registry-bridge/action.yml"
  ".github/workflows/reusable-release.yml"
  "plugins/soleur/test/zot-bridge-marker-emission.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/zot-mirror-diagnosis.sh"
  "knowledge-base/engineering/operations/runbooks/zot-registry-revert.md"  # the marker's runbook= pointer (plugins/soleur/test/zot-bridge-marker-emission.test.sh RUNBOOK=)
  # The dir ref is the oracle's tracked-prefix trim of the validator regex's `zot-registry-revert\.md` spelling in
  # scripts/zot-mirror-diagnosis.sh (one hop); only the dir prefix covers it. Cost: a ~2 s suite on runbook diffs.
  "knowledge-base/engineering/operations/runbooks/"
)

# scripts/zot-mirror-diagnosis — the derive reaches the lib and its suite; declared to add the runbook the marker
# points at (scripts/zot-mirror-diagnosis.test.sh RUNBOOK_SUFFIX= pins the runbook= pointer, #12937). The dir entry
# covers the oracle's tracked-prefix trim of the lib's validator regex (`zot-registry-revert\.md`); a ~0.5 s suite.
AFFECTED_SCRIPTS_ZOT_MIRROR_DIAGNOSIS_PATHS=(
  "scripts/lib/test-affected-paths.sh"
  "scripts/zot-mirror-diagnosis.sh"
  "scripts/zot-mirror-diagnosis.test.sh"
  "knowledge-base/engineering/operations/runbooks/zot-registry-revert.md"
  "knowledge-base/engineering/operations/runbooks/"
)

# plugins/soleur/test/inngest-config-bundle-mirror.test.sh — executes the mirror step body extracted from the bundle
# workflow, so a workflow-only diff must select it; derived edges cannot reach a YAML subject.
AFFECTED_PLUGINS_SOLEUR_TEST_INNGEST_CONFIG_BUNDLE_MIRROR_TEST_SH_PATHS=(
  ".github/workflows/build-inngest-config-bundle.yml"
  ".github/workflows/reusable-release.yml"  # plugins/soleur/test/inngest-config-bundle-mirror.test.sh:66
  "apps/web-platform/infra/cosign-trusted-root.json"
  "apps/web-platform/infra/inngest-signing-config.json"
  "plugins/soleur/test/inngest-config-bundle-mirror.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/diagnose-inngest-verify-workflow.test.sh — executes probe steps extracted from the
# diagnose workflow, so a workflow-only diff must select it; derived edges cannot reach a YAML subject.
AFFECTED_PLUGINS_SOLEUR_TEST_DIAGNOSE_INNGEST_VERIFY_WORKFLOW_TEST_SH_PATHS=(
  ".github/workflows/diagnose-inngest-verify.yml"
  "plugins/soleur/test/diagnose-inngest-verify-workflow.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/unkept-promise-hook.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_TEST_UNKEPT_PROMISE_HOOK_TEST_SH_PATHS=(
  "plugins/soleur/hooks/unkept-promise-hook.sh"
  "plugins/soleur/test/unkept-promise-hook.test.sh"
  "scripts/guard-vacuity-floor.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/skills/constraint-scaffold/test/boundary.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_SKILLS_CONSTRAINT_SCAFFOLD_TEST_BOUNDARY_TEST_SH_PATHS=(
  "apps/web-platform/"
  "apps/web-platform/scripts/constraint-gates.sh"
  "plugins/soleur/skills/"
  "plugins/soleur/skills/constraint-scaffold/test/boundary.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/test-all.sh"
)

# plugins/soleur/skills/constraint-scaffold/test/emit-fix-constraints.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_SKILLS_CONSTRAINT_SCAFFOLD_TEST_EMIT_FIX_CONSTRAINTS_TEST_SH_PATHS=(
  "apps/web-platform/"
  "apps/web-platform/scripts/constraint-gates.sh"
  "plugins/soleur/skills/"
  "plugins/soleur/skills/constraint-scaffold/scripts/constraint-scaffold.sh"
  "plugins/soleur/skills/constraint-scaffold/test/emit-fix-constraints.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/test-all.sh"
)

# plugins/soleur/skills/constraint-scaffold/test/generator.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_SKILLS_CONSTRAINT_SCAFFOLD_TEST_GENERATOR_TEST_SH_PATHS=(
  "apps/web-platform/"
  "plugins/soleur/skills/"
  "plugins/soleur/skills/constraint-scaffold/scripts/constraint-scaffold.sh"
  "plugins/soleur/skills/constraint-scaffold/test/generator.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/test-all.sh"
)

# plugins/soleur/skills/constraint-scaffold/test/parity.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_SKILLS_CONSTRAINT_SCAFFOLD_TEST_PARITY_TEST_SH_PATHS=(
  ".github/workflows/pr-quality-guards.yml"
  ".github/workflows/fix-constraints-stage-a.yml"
  ".github/workflows/fix-constraints-stage-b.yml"
  "CLAUDE.md"  # plugins/soleur/skills/constraint-scaffold/test/parity.test.sh:207
  "apps/web-platform/"
  "plugins/soleur/skills/"
  "plugins/soleur/skills/constraint-scaffold/references/"
  "plugins/soleur/skills/constraint-scaffold/test/parity.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/test-all.sh"
)

# plugins/soleur/skills/constraint-scaffold/test/refresh-stage-a.test.sh — derived edges could not reach its real inputs
# (they are composed through $REAL_SCRIPTS/$REAL_REFS/$OLD_FIXTURE, never literal); declared from the paths it reads:
# the SUT and the whole scripts/+references/ dirs it `cp -R`s into per-case sandboxes (:142), the pinned emitted
# fixture, and the sourced git-fixture-env (:96). Fixture-shape apps/web-platform literals (:129, :368) are scratch-repo
# mentions — accept rows, not edges (suite :8 "the real apps/web-platform tree is never touched").
AFFECTED_PLUGINS_SOLEUR_SKILLS_CONSTRAINT_SCAFFOLD_TEST_REFRESH_STAGE_A_TEST_SH_PATHS=(
  "plugins/soleur/skills/constraint-scaffold/references/"
  "plugins/soleur/skills/constraint-scaffold/scripts/"
  "plugins/soleur/skills/constraint-scaffold/test/fixtures/"
  "plugins/soleur/skills/constraint-scaffold/test/refresh-stage-a.test.sh"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
  "scripts/test-all.sh"
)

# plugins/soleur/skills/git-worktree/test/create-from-origin-main.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_SKILLS_GIT_WORKTREE_TEST_CREATE_FROM_ORIGIN_MAIN_TEST_SH_PATHS=(
  "knowledge-base/project/plans/archive/20261013-014038-2026-05-14-fix-worktree-create-from-origin-main-plan.md"
  "plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh"
  "plugins/soleur/skills/git-worktree/test/create-from-origin-main.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/skills/git-worktree/test/lease-protects-active.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_SKILLS_GIT_WORKTREE_TEST_LEASE_PROTECTS_ACTIVE_TEST_SH_PATHS=(
  ".claude/hooks/lib/"
  "knowledge-base/project/learnings/2026-04-21-concurrent-cleanup-merged-wipes-active-worktree.md"
  "knowledge-base/project/plans/2026-05-12-feat-bg-readiness-concurrency-hardening-plan.md"
  "plugins/soleur/scripts/lib/session-state.sh"
  "plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh"
  "plugins/soleur/skills/git-worktree/test/lease-protects-active.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/lint-diagnosis-claims.test.sh"
  "scripts/lint-workflow-step-env-refs.test.sh"
)

# plugins/soleur/skills/git-worktree/test/no-repo-fail-loud.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_SKILLS_GIT_WORKTREE_TEST_NO_REPO_FAIL_LOUD_TEST_SH_PATHS=(
  "plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh"
  "plugins/soleur/skills/git-worktree/test/no-repo-fail-loud.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/skills/git-worktree/test/orphan-reaper-honest-count.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_SKILLS_GIT_WORKTREE_TEST_ORPHAN_REAPER_HONEST_COUNT_TEST_SH_PATHS=(
  "knowledge-base/project/plans/archive/20261013-041741-2026-07-31-fix-honest-failure-reporting-hook-timeout-and-orphan-reaper-plan.md"
  "plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh"
  "plugins/soleur/skills/git-worktree/test/orphan-reaper-honest-count.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/skills/git-worktree/test/reap-archive-persistence.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_SKILLS_GIT_WORKTREE_TEST_REAP_ARCHIVE_PERSISTENCE_TEST_SH_PATHS=(
  "knowledge-base/project/plans/archive/20261013-051752-2026-09-28-fix-reaper-archive-tracked-kb-persistence-plan.md"
  "plugins/soleur/scripts/lib/session-state.sh"
  "plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh"
  "plugins/soleur/skills/git-worktree/test/reap-archive-persistence.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/skills/git-worktree/test/stale-lock-sweep.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_SKILLS_GIT_WORKTREE_TEST_STALE_LOCK_SWEEP_TEST_SH_PATHS=(
  "knowledge-base/project/plans/archive/20261013-041741-2026-07-01-fix-stale-git-lock-sweep-worktree-plan.md"
  "plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh"
  "plugins/soleur/skills/git-worktree/test/stale-lock-sweep.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/skills/linear-fetch/test/persist-safe-integration.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_PLUGINS_SOLEUR_SKILLS_LINEAR_FETCH_TEST_PERSIST_SAFE_INTEGRATION_TEST_SH_PATHS=(
  "plugins/soleur/skills/linear-fetch/scripts/assert-no-linear-telemetry.sh"
  "plugins/soleur/skills/linear-fetch/scripts/redact-linear-urls.sh"
  "plugins/soleur/skills/linear-fetch/scripts/render-caller-template.sh"
  "plugins/soleur/skills/linear-fetch/test/persist-safe-integration.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# .claude/hooks/grep-q-pipe-guard.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
# S4 PR4 (#10860): the exact-file members below name the files its PRODUCER_JOIN,
# SWEEP_DEFERRALS and SWEEP_TEST_CANARIES tables key on (each row's consumer loop is quoted in pairs-decisions.tsv).
# #11648 demotion (re-priced median 15,753 ms > LOCAL_FAST_CAP_MS=10000 — the S4 PR5 always_on
# verdict was cost-based and the cost predicate no longer holds): the exact rows are now extended
# with the suite's whole-tree read set — `git grep` over every tracked file of PJ_EXTS ∪ SWEEP_EXTS
# (sh bash yml yaml tf tftpl template service tmpl bats js ts tsx mjs cjs py), every non-knowledge-base
# .md (fenced-code read), and knowledge-base code files. The CTO-corrected shape is dir-anchored
# `glob:<top-dir>/**.<ext>` per top-level dir (a root-anchored `glob:*.<ext>` matches only dir-less
# diff lines, so it cannot carry a whole-tree read) plus `glob:*.<ext>`/`glob:*.md` rows for
# root-level files. Top-level dirs enumerated via `git -c core.quotePath=false ls-files | awk -F/ 'NF>1{print $1}' | LC_ALL=C sort -u`;
# a NEW top-level dir is uncovered until re-enumerated — the th6 exists-declared census in test-all-affected.test.sh bounds that.
AFFECTED_CLAUDE_HOOKS_GREP_Q_PIPE_GUARD_TEST_SH_PATHS=(
  ".claude/hooks/"
  ".github/scripts/test/fixtures-validate-infra-templates.sh"
  "apps/web-platform/infra/cloud-init-inngest-bootstrap.test.sh"
  "apps/web-platform/infra/cloud-init-inngest-zot-pull-mutation.test.sh"
  "apps/web-platform/infra/cron-egress-firewall.test.sh"
  "apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh"
  ".claude/hooks/grep-q-pipe-guard.test.sh"
  ".claude/hooks/lib/"
  "plugins/soleur/scripts/delegation-verify.sh"
  "plugins/soleur/scripts/emit-decision.test.sh"
  "plugins/soleur/skills/community/test/community-argv.test.sh"
  "plugins/soleur/skills/compound/test/phase-16.test.sh"
  "plugins/soleur/skills/git-worktree/test/reap-archive-persistence.test.sh"
  "plugins/soleur/test/operator-digest-provision.test.sh"
  "plugins/soleur/test/operator-script.test.sh"
  "plugins/soleur/test/operator-stage-approval-hook.test.sh"
  "plugins/soleur/test/worktree-manager-porcelain-sigpipe.test.sh"
  "scripts/check-cloudflare-token-drift.test.sh"
  "scripts/check-web-host-escrow-config.test.sh"
  "scripts/ci-demand-census.sh"
  "scripts/followthroughs/workspaces-plaintext-hold-9348.test.sh"
  "scripts/followthroughs/zot-soak-6122.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/lint-workflow-local-action-checkout.test.sh"
  "scripts/rotate-supabase-db-credential.test.sh"
  "scripts/sweep-followthroughs.test.sh"
  "tests/scripts/test-sentry-full-root-apply.sh"
  # --- #11648 whole-tree read set: dir-anchored globs, one per top-level dir per
  # swept extension (PJ_EXTS ∪ SWEEP_EXTS), plus **.md for non-knowledge-base dirs.
  "glob:.agents/**.sh"
  "glob:.agents/**.bash"
  "glob:.agents/**.yml"
  "glob:.agents/**.yaml"
  "glob:.agents/**.tf"
  "glob:.agents/**.tftpl"
  "glob:.agents/**.template"
  "glob:.agents/**.service"
  "glob:.agents/**.tmpl"
  "glob:.agents/**.bats"
  "glob:.agents/**.js"
  "glob:.agents/**.ts"
  "glob:.agents/**.tsx"
  "glob:.agents/**.mjs"
  "glob:.agents/**.cjs"
  "glob:.agents/**.py"
  "glob:.agents/**.md"
  "glob:.claude/**.sh"
  "glob:.claude/**.bash"
  "glob:.claude/**.yml"
  "glob:.claude/**.yaml"
  "glob:.claude/**.tf"
  "glob:.claude/**.tftpl"
  "glob:.claude/**.template"
  "glob:.claude/**.service"
  "glob:.claude/**.tmpl"
  "glob:.claude/**.bats"
  "glob:.claude/**.js"
  "glob:.claude/**.ts"
  "glob:.claude/**.tsx"
  "glob:.claude/**.mjs"
  "glob:.claude/**.cjs"
  "glob:.claude/**.py"
  "glob:.claude/**.md"
  "glob:.claude-plugin/**.sh"
  "glob:.claude-plugin/**.bash"
  "glob:.claude-plugin/**.yml"
  "glob:.claude-plugin/**.yaml"
  "glob:.claude-plugin/**.tf"
  "glob:.claude-plugin/**.tftpl"
  "glob:.claude-plugin/**.template"
  "glob:.claude-plugin/**.service"
  "glob:.claude-plugin/**.tmpl"
  "glob:.claude-plugin/**.bats"
  "glob:.claude-plugin/**.js"
  "glob:.claude-plugin/**.ts"
  "glob:.claude-plugin/**.tsx"
  "glob:.claude-plugin/**.mjs"
  "glob:.claude-plugin/**.cjs"
  "glob:.claude-plugin/**.py"
  "glob:.claude-plugin/**.md"
  "glob:.codex/**.sh"
  "glob:.codex/**.bash"
  "glob:.codex/**.yml"
  "glob:.codex/**.yaml"
  "glob:.codex/**.tf"
  "glob:.codex/**.tftpl"
  "glob:.codex/**.template"
  "glob:.codex/**.service"
  "glob:.codex/**.tmpl"
  "glob:.codex/**.bats"
  "glob:.codex/**.js"
  "glob:.codex/**.ts"
  "glob:.codex/**.tsx"
  "glob:.codex/**.mjs"
  "glob:.codex/**.cjs"
  "glob:.codex/**.py"
  "glob:.codex/**.md"
  "glob:.cursor-plugin/**.sh"
  "glob:.cursor-plugin/**.bash"
  "glob:.cursor-plugin/**.yml"
  "glob:.cursor-plugin/**.yaml"
  "glob:.cursor-plugin/**.tf"
  "glob:.cursor-plugin/**.tftpl"
  "glob:.cursor-plugin/**.template"
  "glob:.cursor-plugin/**.service"
  "glob:.cursor-plugin/**.tmpl"
  "glob:.cursor-plugin/**.bats"
  "glob:.cursor-plugin/**.js"
  "glob:.cursor-plugin/**.ts"
  "glob:.cursor-plugin/**.tsx"
  "glob:.cursor-plugin/**.mjs"
  "glob:.cursor-plugin/**.cjs"
  "glob:.cursor-plugin/**.py"
  "glob:.cursor-plugin/**.md"
  "glob:.devin/**.sh"
  "glob:.devin/**.bash"
  "glob:.devin/**.yml"
  "glob:.devin/**.yaml"
  "glob:.devin/**.tf"
  "glob:.devin/**.tftpl"
  "glob:.devin/**.template"
  "glob:.devin/**.service"
  "glob:.devin/**.tmpl"
  "glob:.devin/**.bats"
  "glob:.devin/**.js"
  "glob:.devin/**.ts"
  "glob:.devin/**.tsx"
  "glob:.devin/**.mjs"
  "glob:.devin/**.cjs"
  "glob:.devin/**.py"
  "glob:.devin/**.md"
  "glob:.github/**.sh"
  "glob:.github/**.bash"
  "glob:.github/**.yml"
  "glob:.github/**.yaml"
  "glob:.github/**.tf"
  "glob:.github/**.tftpl"
  "glob:.github/**.template"
  "glob:.github/**.service"
  "glob:.github/**.tmpl"
  "glob:.github/**.bats"
  "glob:.github/**.js"
  "glob:.github/**.ts"
  "glob:.github/**.tsx"
  "glob:.github/**.mjs"
  "glob:.github/**.cjs"
  "glob:.github/**.py"
  "glob:.github/**.md"
  "glob:.grok/**.sh"
  "glob:.grok/**.bash"
  "glob:.grok/**.yml"
  "glob:.grok/**.yaml"
  "glob:.grok/**.tf"
  "glob:.grok/**.tftpl"
  "glob:.grok/**.template"
  "glob:.grok/**.service"
  "glob:.grok/**.tmpl"
  "glob:.grok/**.bats"
  "glob:.grok/**.js"
  "glob:.grok/**.ts"
  "glob:.grok/**.tsx"
  "glob:.grok/**.mjs"
  "glob:.grok/**.cjs"
  "glob:.grok/**.py"
  "glob:.grok/**.md"
  "glob:LICENSES/**.sh"
  "glob:LICENSES/**.bash"
  "glob:LICENSES/**.yml"
  "glob:LICENSES/**.yaml"
  "glob:LICENSES/**.tf"
  "glob:LICENSES/**.tftpl"
  "glob:LICENSES/**.template"
  "glob:LICENSES/**.service"
  "glob:LICENSES/**.tmpl"
  "glob:LICENSES/**.bats"
  "glob:LICENSES/**.js"
  "glob:LICENSES/**.ts"
  "glob:LICENSES/**.tsx"
  "glob:LICENSES/**.mjs"
  "glob:LICENSES/**.cjs"
  "glob:LICENSES/**.py"
  "glob:LICENSES/**.md"
  "glob:apps/**.sh"
  "glob:apps/**.bash"
  "glob:apps/**.yml"
  "glob:apps/**.yaml"
  "glob:apps/**.tf"
  "glob:apps/**.tftpl"
  "glob:apps/**.template"
  "glob:apps/**.service"
  "glob:apps/**.tmpl"
  "glob:apps/**.bats"
  "glob:apps/**.js"
  "glob:apps/**.ts"
  "glob:apps/**.tsx"
  "glob:apps/**.mjs"
  "glob:apps/**.cjs"
  "glob:apps/**.py"
  "glob:apps/**.md"
  "glob:bin/**.sh"
  "glob:bin/**.bash"
  "glob:bin/**.yml"
  "glob:bin/**.yaml"
  "glob:bin/**.tf"
  "glob:bin/**.tftpl"
  "glob:bin/**.template"
  "glob:bin/**.service"
  "glob:bin/**.tmpl"
  "glob:bin/**.bats"
  "glob:bin/**.js"
  "glob:bin/**.ts"
  "glob:bin/**.tsx"
  "glob:bin/**.mjs"
  "glob:bin/**.cjs"
  "glob:bin/**.py"
  "glob:bin/**.md"
  "glob:docs/**.sh"
  "glob:docs/**.bash"
  "glob:docs/**.yml"
  "glob:docs/**.yaml"
  "glob:docs/**.tf"
  "glob:docs/**.tftpl"
  "glob:docs/**.template"
  "glob:docs/**.service"
  "glob:docs/**.tmpl"
  "glob:docs/**.bats"
  "glob:docs/**.js"
  "glob:docs/**.ts"
  "glob:docs/**.tsx"
  "glob:docs/**.mjs"
  "glob:docs/**.cjs"
  "glob:docs/**.py"
  "glob:docs/**.md"
  "glob:infra/**.sh"
  "glob:infra/**.bash"
  "glob:infra/**.yml"
  "glob:infra/**.yaml"
  "glob:infra/**.tf"
  "glob:infra/**.tftpl"
  "glob:infra/**.template"
  "glob:infra/**.service"
  "glob:infra/**.tmpl"
  "glob:infra/**.bats"
  "glob:infra/**.js"
  "glob:infra/**.ts"
  "glob:infra/**.tsx"
  "glob:infra/**.mjs"
  "glob:infra/**.cjs"
  "glob:infra/**.py"
  "glob:infra/**.md"
  "glob:knowledge-base/**.sh"
  "glob:knowledge-base/**.bash"
  "glob:knowledge-base/**.yml"
  "glob:knowledge-base/**.yaml"
  "glob:knowledge-base/**.tf"
  "glob:knowledge-base/**.template"
  "glob:knowledge-base/**.bats"
  "glob:knowledge-base/**.js"
  "glob:knowledge-base/**.ts"
  "glob:knowledge-base/**.tsx"
  "glob:knowledge-base/**.mjs"
  "glob:knowledge-base/**.cjs"
  "glob:knowledge-base/**.py"
  "glob:packages/**.sh"
  "glob:packages/**.bash"
  "glob:packages/**.yml"
  "glob:packages/**.yaml"
  "glob:packages/**.tf"
  "glob:packages/**.tftpl"
  "glob:packages/**.template"
  "glob:packages/**.service"
  "glob:packages/**.tmpl"
  "glob:packages/**.bats"
  "glob:packages/**.js"
  "glob:packages/**.ts"
  "glob:packages/**.tsx"
  "glob:packages/**.mjs"
  "glob:packages/**.cjs"
  "glob:packages/**.py"
  "glob:packages/**.md"
  "glob:plugins/**.sh"
  "glob:plugins/**.bash"
  "glob:plugins/**.yml"
  "glob:plugins/**.yaml"
  "glob:plugins/**.tf"
  "glob:plugins/**.tftpl"
  "glob:plugins/**.template"
  "glob:plugins/**.service"
  "glob:plugins/**.tmpl"
  "glob:plugins/**.bats"
  "glob:plugins/**.js"
  "glob:plugins/**.ts"
  "glob:plugins/**.tsx"
  "glob:plugins/**.mjs"
  "glob:plugins/**.cjs"
  "glob:plugins/**.py"
  "glob:plugins/**.md"
  "glob:scripts/**.sh"
  "glob:scripts/**.bash"
  "glob:scripts/**.yml"
  "glob:scripts/**.yaml"
  "glob:scripts/**.tf"
  "glob:scripts/**.tftpl"
  "glob:scripts/**.template"
  "glob:scripts/**.service"
  "glob:scripts/**.tmpl"
  "glob:scripts/**.bats"
  "glob:scripts/**.js"
  "glob:scripts/**.ts"
  "glob:scripts/**.tsx"
  "glob:scripts/**.mjs"
  "glob:scripts/**.cjs"
  "glob:scripts/**.py"
  "glob:scripts/**.md"
  "glob:spike/**.sh"
  "glob:spike/**.bash"
  "glob:spike/**.yml"
  "glob:spike/**.yaml"
  "glob:spike/**.tf"
  "glob:spike/**.tftpl"
  "glob:spike/**.template"
  "glob:spike/**.service"
  "glob:spike/**.tmpl"
  "glob:spike/**.bats"
  "glob:spike/**.js"
  "glob:spike/**.ts"
  "glob:spike/**.tsx"
  "glob:spike/**.mjs"
  "glob:spike/**.cjs"
  "glob:spike/**.py"
  "glob:spike/**.md"
  "glob:test/**.sh"
  "glob:test/**.bash"
  "glob:test/**.yml"
  "glob:test/**.yaml"
  "glob:test/**.tf"
  "glob:test/**.tftpl"
  "glob:test/**.template"
  "glob:test/**.service"
  "glob:test/**.tmpl"
  "glob:test/**.bats"
  "glob:test/**.js"
  "glob:test/**.ts"
  "glob:test/**.tsx"
  "glob:test/**.mjs"
  "glob:test/**.cjs"
  "glob:test/**.py"
  "glob:test/**.md"
  "glob:tests/**.sh"
  "glob:tests/**.bash"
  "glob:tests/**.yml"
  "glob:tests/**.yaml"
  "glob:tests/**.tf"
  "glob:tests/**.tftpl"
  "glob:tests/**.template"
  "glob:tests/**.service"
  "glob:tests/**.tmpl"
  "glob:tests/**.bats"
  "glob:tests/**.js"
  "glob:tests/**.ts"
  "glob:tests/**.tsx"
  "glob:tests/**.mjs"
  "glob:tests/**.cjs"
  "glob:tests/**.py"
  "glob:tests/**.md"
  "glob:todos/**.sh"
  "glob:todos/**.bash"
  "glob:todos/**.yml"
  "glob:todos/**.yaml"
  "glob:todos/**.tf"
  "glob:todos/**.tftpl"
  "glob:todos/**.template"
  "glob:todos/**.service"
  "glob:todos/**.tmpl"
  "glob:todos/**.bats"
  "glob:todos/**.js"
  "glob:todos/**.ts"
  "glob:todos/**.tsx"
  "glob:todos/**.mjs"
  "glob:todos/**.cjs"
  "glob:todos/**.py"
  "glob:todos/**.md"
  # Root-anchored rows — dir-less diff lines only (README.md, lefthook.yml,
  # eleventy.config.js and any future root file of a swept extension).
  "glob:*.sh"
  "glob:*.bash"
  "glob:*.yml"
  "glob:*.yaml"
  "glob:*.tf"
  "glob:*.tftpl"
  "glob:*.template"
  "glob:*.service"
  "glob:*.tmpl"
  "glob:*.bats"
  "glob:*.js"
  "glob:*.ts"
  "glob:*.tsx"
  "glob:*.mjs"
  "glob:*.cjs"
  "glob:*.py"
  "glob:*.md"
  # --- #11810 verdict-input edges: the suite sweeps with `git grep --no-index
  # --exclude-standard` and asserts no swept file is ignore-hidden
  # (`git ls-files -ci --exclude-standard`), so a `.gitignore`-only diff can flip
  # its verdict while selecting nothing. `.gitignore` carries no CODE_EXT
  # extension, so these edges never enter the audit's naming walk and mint zero
  # pairs — the ~442-pair premise recorded at #11779 does not reproduce. NEVER
  # the recursive `**` spellings: `glob:`-prefixed `**/.gitignore` is malformed
  # (root-anchored arm, `/`-bearing tail → always-match degrade), while
  # `glob:`-prefixed `**.gitignore` is well-formed but silently under-covers —
  # it mints a root-only edge matching dir-less lines, masquerading as coverage.
  # A `.gitignore` under a NEW
  # top-level dir stays uncovered until re-enumerated — same residual as the
  # #11648 enumeration above; the th6 census (its `.gitignore` arm) bounds it.
  # The gitleaks-rules T13 edges in
  # AFFECTED_PLUGINS_SOLEUR_TEST_GITLEAKS_RULES_TEST_SH_PATHS repeat this list.
  ".gitignore"
  "glob:.agents/**.gitignore"
  "glob:.claude/**.gitignore"
  "glob:.claude-plugin/**.gitignore"
  "glob:.codex/**.gitignore"
  "glob:.cursor-plugin/**.gitignore"
  "glob:.devin/**.gitignore"
  "glob:.github/**.gitignore"
  "glob:.grok/**.gitignore"
  "glob:LICENSES/**.gitignore"
  "glob:apps/**.gitignore"
  "glob:bin/**.gitignore"
  "glob:docs/**.gitignore"
  "glob:infra/**.gitignore"
  "glob:knowledge-base/**.gitignore"
  "glob:packages/**.gitignore"
  "glob:plugins/**.gitignore"
  "glob:scripts/**.gitignore"
  "glob:spike/**.gitignore"
  "glob:test/**.gitignore"
  "glob:tests/**.gitignore"
  "glob:todos/**.gitignore"
)

# .claude/hooks/stub-argv-fidelity.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_CLAUDE_HOOKS_STUB_ARGV_FIDELITY_TEST_SH_PATHS=(
  ".claude/hooks/"
  ".claude/hooks/lib/test-incident-sandbox.sh"
  ".claude/hooks/stub-argv-fidelity.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/lib/rule-line-regex-parity.test.sh — derived edges could not reach its subject; declared from the
# repo paths its suite file names.
AFFECTED_SCRIPTS_LIB_RULE_LINE_REGEX_PARITY_TEST_SH_PATHS=(
  "scripts/lib/"
  "scripts/lib/rule-line-regex-parity.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/test-all.sh"
)

# scripts/followthroughs/registry-luks-live-8386.test.sh — a battery named for the live
# follow-through probe it mutates; declared per the census's live-scanner arm even though
# the name-stem convention would reach the SUT, so the binding is explicit.
AFFECTED_SCRIPTS_REGISTRY_LUKS_LIVE_8386_PATHS=(
  "scripts/followthroughs/registry-luks-live-8386.sh"
  "scripts/followthroughs/registry-luks-live-8386.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
# plugins/soleur/test/lint-rejected-register.test.sh — mutation battery over the
# rejected-register linter; its live arms run the SUT against the real
# knowledge-base/project/rejected/ corpus, so the census's corpus-walk arm wants
# the scope declared even though derivation reaches the SUT by name-stem.
AFFECTED_PLUGINS_SOLEUR_TEST_LINT_REJECTED_REGISTER_TEST_SH_PATHS=(
  "knowledge-base/project/rejected/"
  "plugins/soleur/test/lint-rejected-register.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/lint-rejected-register.sh"
)

# plugins/soleur/skills/archive-kb/test/archive-kb-partial-run.test.sh — pins the
# archive-kb.sh partial-run warning (#8416) and the archive-commit-check.sh rows
# (retro #13543 item 3); both SUT paths and the git-fixture-env.sh source are
# composed at runtime ("$ROOT/../scripts/<name>.sh"), which derivation cannot expand.
# The R rows also extract the evidence route from archive-kb SKILL.md and the arm
# check's selector from review-evidence-comment.md, both read through composed paths.
AFFECTED_PLUGINS_SOLEUR_SKILLS_ARCHIVE_KB_TEST_ARCHIVE_KB_PARTIAL_RUN_TEST_SH_PATHS=(
  "plugins/soleur/skills/archive-kb/SKILL.md"
  "plugins/soleur/skills/archive-kb/scripts/archive-commit-check.sh"
  "plugins/soleur/skills/archive-kb/scripts/archive-kb.sh"
  "plugins/soleur/skills/archive-kb/test/archive-kb-partial-run.test.sh"
  "plugins/soleur/skills/review/references/review-evidence-comment.md"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh — language-policy check
# and real scan of the custom semgrep rules (#13241). The rules file is reached through a
# composed default ("$REPO_ROOT/plugins/..."), which derivation cannot expand.
AFFECTED_PLUGINS_SOLEUR_SKILLS_REVIEW_TEST_SEMGREP_CUSTOM_RULES_TEST_SH_PATHS=(
  "plugins/soleur/skills/review/references/semgrep-custom-rules.yaml"
  "plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/go-routing-table-parity.test.sh — three-way parity over the
# go routing table; all three operands are "$ROOT/"-prefixed literals that
# derivation cannot expand.
AFFECTED_PLUGINS_SOLEUR_TEST_GO_ROUTING_TABLE_PARITY_TEST_SH_PATHS=(
  "plugins/soleur/commands/go.md"
  "plugins/soleur/lib/workflow-fidelity.ts"
  "plugins/soleur/skills/eval-harness/enums/go-routes.json"
  "plugins/soleur/test/go-routing-table-parity.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/ticket-triage-clauses.test.sh — clause presence in the intake
# pre-check. Succeeds ticket-triage-mirror-parity.test.sh, which asserted BYTE parity
# between the Claude agent and the OpenHands mirror and was deleted with that mirror
# (2026-09-23, ADR-245). Identity lost its second operand; clause presence did not
# depend on one, so that half survives here.
#
# Unlike its predecessor, skills/triage/SKILL.md IS an edge: the successor asserts the
# two clauses the attended WRITE path owns, so an edit there can break it.
AFFECTED_PLUGINS_SOLEUR_TEST_TICKET_TRIAGE_CLAUSES_TEST_SH_PATHS=(
  "plugins/soleur/agents/support/ticket-triage.md"
  "plugins/soleur/skills/triage/SKILL.md"
  "plugins/soleur/test/ticket-triage-clauses.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/dev-suite-mutex-wiring — wiring assertion over the tenant-
# integration mutex's four SUT files ($ROOT-prefixed literals defeat
# derivation); declared from the repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_DEV_SUITE_MUTEX_WIRING_PATHS=(
  ".github/actions/dev-migration-drift-probe/action.yml"
  ".github/workflows/scheduled-dev-migration-drift.yml"
  ".github/workflows/scheduled-integration-suites.yml"
  ".github/workflows/tenant-integration.yml"
  "scripts/dev-suite-mutex.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-dev-suite-mutex-wiring.sh"
)

# tests/scripts/assert-dev-doppler-scope-wiring — the wiring gate for the
# shared dev-Doppler boundary script (#9947): its SUT is the script plus the
# three workflow consumers it pins.
AFFECTED_TESTS_SCRIPTS_ASSERT_DEV_DOPPLER_SCOPE_WIRING_PATHS=(
  ".github/workflows/dev-ledger-reconcile.yml"
  ".github/workflows/scheduled-integration-suites.yml"
  ".github/workflows/tenant-integration.yml"
  "scripts/assert-dev-doppler-scope.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-assert-dev-doppler-scope-wiring.sh"
)

# tests/scripts/no-tofu-ssh-mutation — mutation harness for the no-tofu-ssh
# guard (#7226/ADR-237); its SUT is the guard file itself plus its own harness,
# the same shape as orphan-process-reaper-mutations above.
AFFECTED_TESTS_SCRIPTS_NO_TOFU_SSH_MUTATION_PATHS=(
  ".github/actions/cf-tunnel-ssh-bridge/action.yml"  # tests/scripts/test-no-tofu-ssh-mutation.sh:124
  ".github/workflows/infra-validation.yml"
  ".github/workflows/apply-deploy-pipeline-fix.yml"
  "apps/web-platform/infra/git-data-ownership.test.sh"
  "apps/web-platform/infra/infra-config-gate.test.sh"  # ./scripts/guard-vacuity-floor.test.sh:2020
  "apps/web-platform/infra/infra-config-verify.sh"
  "apps/web-platform/package.json"  # tests/scripts/test-no-tofu-ssh-mutation.sh:176
  "apps/web-platform/server/git-auth.ts"
  "package.json"  # tests/scripts/test-no-tofu-ssh-mutation.sh:176
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-no-tofu-ssh.sh"
  "tests/scripts/test-no-tofu-ssh-allowlist.tsv"
  "tests/scripts/test-no-tofu-ssh-mutation.sh"
)

# tests/scripts/dispatch-web-redeploy — exercises track.sh, the webhook
# same-version redeploy lever (#8211 PR2); the follower workflow is retired.
AFFECTED_TESTS_SCRIPTS_DISPATCH_WEB_REDEPLOY_PATHS=(
  ".github/actions/dispatch-web-redeploy/"
  "scripts/lib/flush-count-render.sh"
  ".github/workflows/git-data-cutover.yml"
  ".github/workflows/apply-web-platform-infra.yml"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-dispatch-web-redeploy.sh"
)

# plugins/soleur/test/arm-check-sites.test.sh — corpus walk is SCOPED to
# plugins/soleur/skills/ (A2b single-copy and A6 tombstone greps), plus the three scripts
# whose re-arm or not-armed messages A5 reads (#12656).
AFFECTED_PLUGINS_SOLEUR_TEST_ARM_CHECK_SITES_TEST_SH_PATHS=(
  "plugins/soleur/scripts/monitor-pr-checks.sh"
  "plugins/soleur/scripts/sync-pr-behind.sh"
  "scripts/merge-queue-jump.sh"
  "plugins/soleur/skills/"
  "plugins/soleur/test/arm-check-sites.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/admin-merge-ready-wiring.test.sh — corpus walk is SCOPED
# to plugins/soleur/ (any file there gaining `gh pr merge --admin` must carry
# the ready-gate), plus its SUT script and the skills that must reference it.
AFFECTED_PLUGINS_SOLEUR_TEST_ADMIN_MERGE_READY_WIRING_TEST_SH_PATHS=(
  "knowledge-base/project/constitution.md"  # plugins/soleur/test/admin-merge-ready-wiring.test.sh:29
  "plugins/soleur/"
  "plugins/soleur/scripts/admin-merge-ready.sh"
  "plugins/soleur/test/admin-merge-ready-wiring.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/tmp-purge — operator purge + shared classifier (#7004/ADR-250);
# declared from the repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_TMP_PURGE_PATHS=(
  "plugins/soleur/scripts/lib/tmp-classify.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/soleur-tmp-purge.sh"
  "tests/scripts/test-tmp-purge.sh"
)

# tests/scripts/scratch-session — allocator + Reaper 3 + session sweep
# (#7004/ADR-250) is ALWAYS_ON (above), so it declares no array here.

# tests/scripts/cleanup-merged-space — opt-in Docker prune, space report and the
# cleanup-merged wrapper (#9677); declared from the repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_CLEANUP_MERGED_SPACE_PATHS=(
  "plugins/soleur/scripts/lib/tmp-classify.sh"
  "plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-cleanup-merged-space.sh"
)

# tests/scripts/soleur-sandbox — agent sandbox allocator (ADR-250 Amendment 1);
# declared from the repo paths its suite file names.
AFFECTED_TESTS_SCRIPTS_SOLEUR_SANDBOX_PATHS=(
  "plugins/soleur/agents/engineering/review/test-design-reviewer.md"  # tests/scripts/test-soleur-sandbox.sh:500
  "plugins/soleur/scripts/run-in-pid-namespace.sh"
  "plugins/soleur/skills/work/references/work-scratch-sandboxes.md"  # tests/scripts/test-soleur-sandbox.sh:500
  "plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md"  # tests/scripts/test-soleur-sandbox.sh:500
  "scripts/lib/scratch-root.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/soleur-sandbox.sh"
  "tests/scripts/test-soleur-sandbox.sh"
)

# tests/scripts/scratch-residue — direct-run residue canary over the runner
# chokepoints (ADR-250 Amendment 1); declared from the repo paths it names.
# S4 PR4 (#10860): the add_leaf rows of tests/scripts/test-scratch-residue.sh, each run by run_leaf (:399); evidence in
# pairs-decisions.tsv. A leaf test that names many other paths was held back (#10959).
AFFECTED_TESTS_SCRIPTS_SCRATCH_RESIDUE_PATHS=(
  ".claude/hooks/brand-hex-commit-gate.sh"
  ".claude/hooks/brand-hex-commit-gate.test.sh"  # tests/scripts/test-scratch-residue.sh:203
  ".claude/hooks/cla-signed-author-gate.test.sh"
  ".claude/hooks/context-reviewed-gate.test.sh"
  ".claude/hooks/grep-rewrite.test.sh"
  ".claude/hooks/incident-sandbox-coverage.test.sh"
  ".claude/hooks/lib/freeze-lock.test.sh"
  ".claude/hooks/lib/incidents.sh"
  ".claude/hooks/lib/test-incident-sandbox.sh"
  ".claude/hooks/pencil-collapse-guard.test.sh"
  ".devin/config.json"
  ".claude/settings.json"
  ".claude/phase-surface-map.json"
  ".github/scripts/bump-inngest-bootstrap-pin.sh"  # plugins/soleur/test/components.test.ts:1200
  ".claude/hooks/skill-context-queries.test.sh"  # tests/scripts/test-scratch-residue.sh:211
  ".claude/hooks/ship-unpushed-commits-gate.test.sh"  # tests/scripts/test-scratch-residue.sh:210
  ".claude/hooks/phase-surface-hint.test.sh"  # tests/scripts/test-scratch-residue.sh:208
  ".github/scripts/validate-infra-templates.sh"
  ".github/scripts/vinngest-digest-freshness.sh"
  "apps/web-platform/test/global-setup-git-tripwire.ts"
  "glob:scripts/*review-reminder-liveness.test*.sh"  # real read; exact-file spelling would reveal 32 accept rows
  "glob:scripts/*lint-agents-rule-budget.test*.sh"  # real read; exact-file spelling would reveal 52 accept rows
  "glob:.claude/hooks/*security_reminder_hook.test*.sh"  # real read; exact-file spelling would reveal 13 accept rows
  "plugins/soleur/scripts/lib/tmp-classify.sh"
  "plugins/soleur/test/lib/git-tripwire.ts"
  "plugins/soleur/test/lib/scratch-session.ts"
  "plugins/soleur/test/test-helpers.sh"
  "scripts/dogfood/grok-gpu-bootstrap.test.sh"  # tests/scripts/test-scratch-residue.sh:216
  "scripts/domain-model-drift.test.sh"
  "scripts/lib/scratch-root.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/seccomp-unenforced-alert.test.sh"
  "scripts/sentry-issue.test.sh"
  "scripts/test-content-publisher.sh"
  "scripts/watch-live-verify-pass.test.sh"
  "scripts/weakness-miner.sh"
  "tests/conftest.py"
  "tests/scripts/_git_fixture_env.py"
  "tests/scripts/test-scratch-residue.sh"
  "tests/scripts/test-weakness-miner.sh"
  ".github/actions/bot-pr-with-synthetic-checks/action.yml"  # test-weakness-miner.sh:1196 awk/cmp guard reads
  ".github/workflows/build-inngest-bootstrap-image.yml"  # cloud-init-inngest-bootstrap.test.sh:1430 [[ -r ]]; :1565 git show; zot-pull-mutation.test.sh:92 cp -a
  ".github/workflows/scheduled-vinngest-digest-freshness.yml"  # cloud-init-inngest-bootstrap.test.sh:512 [[ -r ]]; zot-pull-mutation.test.sh:97 cp -a
  ".github/workflows/weakness-miner.yml"  # test-weakness-miner.sh:192 [[ -f ]]; :193 awk add-paths
  "knowledge-base/engineering/operations/runbooks/git-data-luks-cutover-5274.md"  # git-data-wipe-assert.test.sh:2611 python3-read; :2639 cmp -s
  "scripts/dogfood/assert-ollama-loopback.sh"  # grok-gpu-bootstrap.test.sh:17 [[ -f ]]; :20 bash -n
  "scripts/dogfood/grok-gpu-bootstrap.sh"  # grok-gpu-bootstrap.test.sh:16 [[ -f ]]; :20 bash -n; :27 grep -qE
  "glob:.github/workflows/*git-data-rung2-rehearsal.yml"  # names-as-data mention; anchor tests/scripts/lib/git-data-birth-readiness-gate.sh churned 15 commits/90d — accept row refused, declared-not-scanned
  "glob:knowledge-base/engineering/operations/runbooks/*git-data-birth.md"  # names-as-data mention; anchor tests/scripts/lib/git-data-birth-readiness-gate.sh churned 15 commits/90d — accept row refused, declared-not-scanned
  "glob:knowledge-base/engineering/operations/runbooks/*git-data-rung2-rehearsal.md"  # names-as-data mention; anchor tests/scripts/lib/git-data-birth-readiness-gate.sh churned 15 commits/90d — accept row refused, declared-not-scanned
)

# plugins/soleur/skills/agent-browser/test/playwright-mcp-lifetime — the browser-lifetime guard contract.
# Its verdict is a property of the hook registry (every command of every event, plus the scripts they invoke),
# both MCP registrations, the slot script the project launch string sources, the proxy that string runs and the
# config it names. Argv literals reach only the slot script and the proxy; the registry and registrations are
# read from parsed JSON at test time, so no derivation sees them.
AFFECTED_PLUGINS_SOLEUR_SKILLS_AGENT_BROWSER_TEST_PLAYWRIGHT_MCP_LIFETIME_TEST_SH_PATHS=(
  ".claude/playwright-mcp.config.json"
  ".claude/settings.json"  # plugins/soleur/skills/agent-browser/test/playwright-mcp-lifetime.test.sh:10
  ".mcp.json"
  "plugins/soleur/.mcp.json"
  "plugins/soleur/hooks/"
  "plugins/soleur/skills/agent-browser/scripts/playwright-mcp-profile-slot.sh"
  "plugins/soleur/skills/agent-browser/scripts/playwright-mcp-redact-proxy.py"
  "plugins/soleur/skills/agent-browser/scripts/redact-a11y-snapshot.py"
  "plugins/soleur/skills/agent-browser/test/playwright-mcp-lifetime.test.sh"
  "scripts/ensure-kb-index.sh"
  "scripts/lib/test-affected-paths.sh"
)

# --- #9763: declared edges for suites withdrawn from ALWAYS_ON whose derivation is self-only.
# A self-only derivation degrades to `unclassified` which SELECTS fail-safe — for a heavy suite that
# would leak it back into every local --affected run. Each array binds the suite to the subject its
# verdict is actually a property of.

# plugins/soleur/test/hook-input-classification-mutation — a mutation battery over the hook-input
# classifier: it mutates the SUT and the contract suite under .claude/hooks/.
AFFECTED_PLUGINS_SOLEUR_TEST_HOOK_INPUT_CLASSIFICATION_MUTATION_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_INCIDENTS_LIBS[@]}"
  ".claude/hooks/hook-input-contract.test.sh"
  ".claude/hooks/lib/hook-input.sh"
  "AGENTS.md"
  "plugins/soleur/test/hook-input-classification-mutation.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/retired-rule-ids.txt"
  "scripts/rule-metrics-aggregate.sh"  # plugins/soleur/test/gdpr-gate.test.ts:18
)

# scripts/devin-docs-drift-check — behavioural gate for the scheduled docs-drift workflow: the check
# step's anchors it extracts verbatim, plus the docs trees the watch scans.
AFFECTED_SCRIPTS_DEVIN_DOCS_DRIFT_CHECK_PATHS=(
  ".github/workflows/scheduled-devin-docs-drift.yml"
  "docs/"
  "plugins/soleur/docs/"
  "scripts/devin-docs-drift-check.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/infra-privileged-tier-census — the Tier-B privileged-credential census (#8209,
# ADR-241): scans every workflow for environment: declarations and the terraform deployment-policy
# objects that arm them.
AFFECTED_TESTS_SCRIPTS_INFRA_PRIVILEGED_TIER_CENSUS_PATHS=(
  ".github/"
  "apps/"
  "infra/"
  "knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "tests/scripts/test-infra-privileged-tier-census.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/trio-baseline-census — the deploy-channel trio census, Guard 1a (#9294 G1). Its population is
# `git ls-files --cached --others` repo-wide (every file can name the trio: .github, scripts, plugins, apps, and the
# .md skill docs), minus the prose and media under knowledge-base/ and docs/ (a CODE extension there is scanned); it
# reads the sibling census for the Tier-B environment set, and its ratchet reads git history. So the edge is every
# top-level entry (declared, not derived: no argv literal reaches the files it scans; a new top-level entry needs a
# line here, and the suite's A5 row fails when one is missing) plus one `glob:knowledge-base/**.<ext>` per code
# extension it scans there (the suite pins that list as the `@kbcode` record and A5 checks the two agree). ADR-241 is
# declared individually: the ratchet diffs its Re-date and Allow lines. The self-edge literal is required by the
# declared-edge census.
AFFECTED_TESTS_SCRIPTS_TRIO_BASELINE_CENSUS_PATHS=(
  ".agents/"
  ".bun-version"
  ".claude-plugin/"
  ".claude/"
  ".codex/"
  ".cursor-plugin/"
  ".devin/"
  ".doppler.yaml"
  ".gitattributes"
  ".github/"
  ".gitignore"
  ".gitleaks.toml"
  ".gitleaksignore"
  ".grok/"
  ".markdownlint.json"
  ".markdownlintignore"
  ".mcp.json"
  ".nvmrc"
  ".soleur-format-lint.json"
  ".soleur-test-gate.json"
  "AGENTS.md"
  "AGENTS.rules.md"
  "CLAUDE.md"
  "CODE_OF_CONDUCT.md"
  "CONTRIBUTING.md"
  "LICENSE"
  "LICENSES/"
  "README.md"
  "apps/"
  "bin/"
  "bunfig.toml"
  "cla-smoke-test.md"
  "docs/"
  "eleventy.config.js"
  "feature-request-plugin-dir-settings.md"
  "feature-request-plugin-update-surfaces-install-divergence.md"
  "infra/"
  "lefthook.yml"
  "package-lock.json"
  "package.json"
  "packages/"
  "plugins/"
  "pricing-wireframe.pen"
  "ruff.toml"
  "scripts/"
  "spike/"
  "test/"
  "tests/"
  "todos/"
  "glob:knowledge-base/**.sh"
  "glob:knowledge-base/**.bash"
  "glob:knowledge-base/**.zsh"
  "glob:knowledge-base/**.py"
  "glob:knowledge-base/**.pl"
  "glob:knowledge-base/**.rb"
  "glob:knowledge-base/**.ps1"
  "glob:knowledge-base/**.mk"
  "glob:knowledge-base/**Makefile"
  "glob:knowledge-base/**.ts"
  "glob:knowledge-base/**.tsx"
  "glob:knowledge-base/**.js"
  "glob:knowledge-base/**.jsx"
  "glob:knowledge-base/**.mjs"
  "glob:knowledge-base/**.cjs"
  "glob:knowledge-base/**.yml"
  "glob:knowledge-base/**.yaml"
  "glob:knowledge-base/**.tf"
  "glob:knowledge-base/**.tfvars"
  "glob:knowledge-base/**.tmpl"
  "glob:knowledge-base/**.hcl"
  "glob:knowledge-base/**.toml"
  "glob:knowledge-base/**.json"
  "glob:knowledge-base/**.cfg"
  "glob:knowledge-base/**.service"
  "glob:knowledge-base/**.timer"
  "knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/battery-tag-authorship — census of tag-authoring git commands reachable from the battery:
# the write-boundary softening in repo-write-boundary.sh and the runner's own command surface.
# The exemption-ledger bijection greps the forge lib verbatim for the ledgered command (#10921).
AFFECTED_SCRIPTS_BATTERY_TAG_AUTHORSHIP_PATHS=(
  ".github/scripts/test/run-all.sh"
  "glob:apps/web-platform/infra/*run-registered-suites*.sh"  # real read; exact-file spelling would reveal 23 accept rows; anchor churn 31 commits/90d
  "glob:.github/scripts/test/*test-vinngest-digest-freshness*.sh"  # real read; exact-file spelling would reveal 14 accept rows
  "knowledge-base/engineering/architecture/decisions/ADR-207-repo-write-boundary-harm-partition.md"  # scripts/battery-tag-authorship.test.sh:733
  "plugins/soleur/scripts/lib/session-state.sh"
  "plugins/soleur/test/lib/git-corrupt-graph.sh"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/battery-ref-guard.test.sh"  # scripts/battery-tag-authorship.test.sh:196
  "scripts/battery-tag-authorship.test.sh"
  "scripts/battery-tag-authorship-mutations.test.sh"
  "scripts/hooks/battery-ref-guard/reference-transaction"
  "scripts/lib/repo-write-boundary.sh"
  "scripts/lib/test-relevance-paths.sh"
  "scripts/lib/test-contention.sh"
  "scripts/suite-exit-class-parity.test.sh"
  "scripts/test-all.sh"
  "scripts/lib/repo-write-boundary.test.sh"  # scripts/battery-tag-authorship.test.sh:175
  "scripts/lib/test-affected-paths.sh"
  "test/pre-merge-rebase.test.ts"
  "tests/scripts/fixtures/battery-tag-bare-fetch.sh"
  "tests/scripts/fixtures/battery-tag-marker-no-ledger.sh"
  "tests/scripts/test-plan-gate-preamble.sh"  # scripts/battery-tag-authorship.test.sh:672
  "tests/scripts/lib/plan-gate-preamble.sh"  # test-plan-gate-preamble.sh:32 source LIB
  "glob:*.nvmrc"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:*AGENTS.md"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:*AGENTS.rules.md"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:*CLAUDE.md"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:*package-lock.json"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:*package.json"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/actions/cf-tunnel-ssh-bridge/*action.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*apply-deploy-pipeline-fix.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*apply-web-platform-infra.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*ci.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*git-data-cutover.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*scheduled-terraform-drift.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*workspaces-luks-cutover.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*workspaces-luks-verify.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/*.npmrc"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/*.nvmrc"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/*package-lock.json"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/*package.json"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/*tsconfig.json"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/*vitest.config.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/infra/*cloud-init.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/infra/*doppler-config-inventory.txt"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/scripts/*vitest-related.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/test/*global-setup-git-tripwire.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/test/*repo-wide-containment.test.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/test/*repo-wide-suites.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/test/*setup-dom.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/test/*setup-node.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/test/*vitest.canary.config.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:plugins/soleur/scripts/*generate-c4-from-components.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:plugins/soleur/test/*c4-from-components.test.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:plugins/soleur/test/*test-helpers.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*cf-tunnel-liveness-gate-mutations.test.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*check-cloudflare-token-drift.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*check-cloudflare-token-drift.test.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*guard-vacuity-floor.test.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*lint-orphan-test-suites.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*lint-orphan-test-suites.test.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*registry-pull-path-health.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*registry-restore-from-ghcr.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*suite-shard-legs-heavy.tsv"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*suite-shard-legs.tsv"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*test-all-affected.test.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*zot-mirror-diagnosis.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/lib/*affected-glob.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/lib/*rows-range.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:tests/scripts/*test-registry-gate-mutation-battery.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:tests/scripts/*test-registry-pull-path-health.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:tests/scripts/*test-registry-restore-from-ghcr.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:tests/scripts/lib/*restore-engine-header.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
)

# scripts/test-all-fast-tier-budget (#9763) — the fast-tier budget ratchet. Its verdict reads the
# always-on list and the committed duration manifest; a change to either must select it.
AFFECTED_SCRIPTS_TEST_ALL_FAST_TIER_BUDGET_PATHS=(
  "scripts/lib/test-affected-paths.sh"
  "scripts/suite-durations.tsv"
  "scripts/test-all-fast-tier-budget.test.sh"
  "scripts/test-all.sh"
)

# scripts/test-all-weight-drift (#9814) — the local weight-drift detector. Its
# verdict reads the comparator lib, the runner wiring (default arm + epilogue
# emit + registration), and every committed durations/shard-legs manifest. The
# edge is `glob:scripts/*.tsv`, not `suite-durations*`: the #9813 grammar
# requires a /-terminated literal head, so a file-prefix glob cannot be
# declared — covering the manifest class is the honest widening.
AFFECTED_SCRIPTS_TEST_ALL_WEIGHT_DRIFT_PATHS=(
  "scripts/test-all-weight-drift.test.sh"
  "scripts/lib/test-weight-drift.sh"
  "scripts/test-all.sh"
  "glob:scripts/*.tsv"
  "scripts/lib/test-affected-paths.sh"
)

# #8231 parallel-scheduler family — three runner-SUT suites whose subject is
# the dispatch/reap/render path in the runner and the lane classifier lib.
AFFECTED_SCRIPTS_TEST_ALL_PARALLEL_SCHEDULER_PATHS=(
  "scripts/test-all-parallel-scheduler.test.sh"
  "scripts/lib/test-suite-lanes.sh"
  "scripts/test-all.sh"
  "scripts/lib/test-contention.sh"
  "scripts/lib/test-relevance-paths.sh"
  "scripts/lib/repo-write-boundary.sh"
  "scripts/lib/infra-triggers.sh"  # copied beside the runner (#14381)
  "apps/web-platform/infra/run-registered-suites.sh"   # the lane table's `*` override subject
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_SCRIPTS_TEST_ALL_PARALLEL_CONTENTION_PATHS=(
  "scripts/test-all-parallel-contention.test.sh"
  "scripts/lib/test-suite-lanes.sh"
  "scripts/test-all.sh"
  "scripts/lib/test-contention.sh"
  "scripts/lib/test-relevance-paths.sh"
  "scripts/lib/repo-write-boundary.sh"
  "scripts/lib/infra-triggers.sh"  # copied beside the runner (#14381)
  "scripts/lib/test-selection-cache.sh"
  "apps/web-platform/infra/run-registered-suites.sh"
  "plugins/soleur/scripts/lib/session-state.sh"
  "scripts/lib/test-affected-paths.sh"
)
# #14437: shared tree-keyed selection cache, kb-consumers signal-exit hygiene, and
# --print-selection deadline watchdog battery (glob-registered under scripts/lib/*.test.sh).
AFFECTED_SCRIPTS_LIB_TEST_SELECTION_CACHE_TEST_SH_PATHS=(
  "scripts/lib/test-selection-cache.test.sh"
  "scripts/lib/test-selection-cache.sh"
  "scripts/test-all.sh"
  "scripts/test-affected-kb-consumers.test.sh"
  "scripts/affected-prepass-bench.sh"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_SCRIPTS_TEST_ALL_PARALLEL_BENCHMARK_PATHS=(
  "scripts/test-all-parallel-benchmark.test.sh"
  "scripts/test-all.sh"
  "scripts/lib/test-suite-lanes.sh"
  "scripts/lib/test-relevance-paths.sh"
  "scripts/lib/repo-write-boundary.sh"
  "scripts/lib/infra-triggers.sh"  # copied beside the runner (#14381)
  "apps/web-platform/infra/run-registered-suites.sh"
  "scripts/lib/test-affected-paths.sh"
)
# The lane-table census (glob-registered under scripts/lib/*.test.sh).
AFFECTED_SCRIPTS_LIB_TEST_SUITE_LANES_TEST_SH_PATHS=(
  "scripts/lib/test-suite-lanes.test.sh"
  "scripts/lib/test-suite-lanes.sh"
  "scripts/test-all.sh"
  "apps/web-platform/infra/run-registered-suites.sh"   # lane_declare `*` override subject — a rename stales it
  "scripts/lib/test-affected-paths.sh"
)

# --- #9763 fast-tier demotions: declared scopes for suites withdrawn from ALWAYS_ON whose
# verdicts walk a corpus. The orphan lint refuses a demotion without a named scope; each array
# names the trees the suite actually reads (edges are ^-prefixed path matches — a suffix walk
# like `*.sh` becomes the dirs where those files live).

# plugins/soleur/test/operator-ack-guard — finds every *.sh sourcing or calling the ack guard
# (find . -name '*.sh' + grep -rl --include='*.sh' across the tree). Edge = the dirs that hold shell.
AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_ACK_GUARD_TEST_SH_PATHS=(
  "apps/"
  "bin/"
  ".claude/"
  ".github/"
  "glob:knowledge-base/**.sh"
  "knowledge-base/legal/tenant-dpa-register.md"
  "plugins/"
  "scripts/"
  "test/"
  "tests/"
  "plugins/soleur/test/operator-ack-guard.test.sh"
  "plugins/soleur/test/fixtures/operator-ack-arms.tsv"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/operator-script — same whole-tree *.sh walk for the operator-script lib.
AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_SCRIPT_TEST_SH_PATHS=(
  "apps/"
  "bin/"
  ".claude/"
  ".github/"
  "glob:knowledge-base/**.sh"
  "plugins/"
  "scripts/"
  "test/"
  "tests/"
  "plugins/soleur/test/operator-script.test.sh"
  "plugins/soleur/scripts/lib/operator-script.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/lint-shell-capture-exit-live — live scanner over *.sh for capture-exit shape.
AFFECTED_SCRIPTS_LINT_SHELL_CAPTURE_EXIT_LIVE_PATHS=(
  "apps/"
  "bin/"
  ".claude/"
  ".github/"
  "glob:knowledge-base/**.sh"
  "plugins/"
  "scripts/"
  "test/"
  "tests/"
  "scripts/lint-shell-capture-exit.py"
  "scripts/lint-shell-capture-exit.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/sentry-alert-live-fidelity — live probe of the sentry alert arms; the corpus it
# cares about is the sentry infra + the workflows that invoke it.
AFFECTED_TESTS_SCRIPTS_SENTRY_ALERT_LIVE_FIDELITY_PATHS=(
  "apps/web-platform/infra/sentry/"
  ".github/workflows/"
  "tests/scripts/test-sentry-alert-live-fidelity.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/test-contention — measures the contention machinery itself (test-contention.sh, the
# runner's lock/queue paths). A docs-only diff can never move its verdict.
AFFECTED_SCRIPTS_TEST_CONTENTION_PATHS=(
  "scripts/lib/test-contention.sh"
  "scripts/test-all.sh"
  "scripts/test-contention.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/test-all-infra-coverage-notice — census of infra-suite registration coverage; its
# subject is the infra tree + the runner's registration corpus.
AFFECTED_SCRIPTS_TEST_ALL_INFRA_COVERAGE_NOTICE_PATHS=(
  ".gitignore"  # plugins/soleur/scripts/emit-decision.test.sh:74
  "apps/web-platform/infra/"
  ".github/workflows/"
  "tests/scripts/"
  "scripts/test-all.sh"
  "scripts/test-all-infra-coverage-notice.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/guard-vacuity-floor — derives its population from git ls-files '*.test.sh' —
# the suite corpus under these roots.
# Verified read set (#9969): `git ls-files '*.test.sh'` whole-tree — every *.test.sh
# under EVERY top-level root — plus fixture scripts/fixtures/vacuity-contract-control.sh
# and its own file (covered by the scripts/ prefix). The glob: entries below cover the
# 13 roots that lacked a declared prefix; the dir prefixes stay because converting them
# would narrow coverage the suite already had (the #9945 precedent). A dir-less `x.test.sh`
# at repo root is corpus too — root-anchored `glob:` members (#10198) cover it;
# the th6 row in scripts/test-all-affected.test.sh re-derives the live root
# set to catch NEW top-level dirs, and its th8 row (#10117) REDs the battery
# on any dir-less corpus member no declared edge covers.
# Declared edge (#11631): luks-monitor-install.test.sh is a PROMOTED_FILES member, so this suite builds and runs mutants of
# it, and that suite really reads the LUKS cutover runbook. The edge makes a runbook edit select this suite.
# Same for web-hosts-generic.test.sh (#9421, promoted): it reads the web-host bound-state census.
AFFECTED_SCRIPTS_GUARD_VACUITY_FLOOR_PATHS=(
  "knowledge-base/engineering/operations/runbooks/workspaces-luks-cutover-6604.md"
  "knowledge-base/engineering/operations/web-host-bound-state-census.md"
  "apps/"
  ".claude/"
  ".github/"
  "plugins/"
  "scripts/"
  "test/"
  "tests/"
  "glob:.agents/**.test.sh"
  "glob:.claude-plugin/**.test.sh"
  "glob:.codex/**.test.sh"
  "glob:.cursor-plugin/**.test.sh"
  "glob:.devin/**.test.sh"
  "glob:.grok/**.test.sh"
  "glob:LICENSES/**.test.sh"
  "glob:bin/**.test.sh"
  "glob:docs/**.test.sh"
  "glob:infra/**.test.sh"
  "glob:knowledge-base/**.test.sh"
  "glob:packages/**.test.sh"
  "glob:spike/**.test.sh"
  "glob:todos/**.test.sh"
  "scripts/test-all.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/lint-feature-map-coverage-battery — mutation battery over the
# feature-map sentinel + synthetic fixture repos; its verdict moves only with
# its SUT, itself, or the canonical fixture-dir guard it copies. The real map
# is an edge because the battery's fixture maps mirror its entry grammar — a
# convention change there must re-drive this suite (the live suite is
# always-on and covers the map itself).
AFFECTED_SCRIPTS_LINT_FEATURE_MAP_COVERAGE_BATTERY_PATHS=(
  "scripts/lint-feature-map-coverage.sh"
  "scripts/lint-feature-map-coverage.test.sh"
  "apps/web-platform/test/feature-map.md"
  "plugins/soleur/test/test-helpers.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/lint-integration-env-gates-battery — mutation battery over the
# env-gate sentinel + synthetic fixture repos; its verdict moves only with its
# SUT, itself, or the canonical fixture-dir guard it copies.
AFFECTED_SCRIPTS_LINT_INTEGRATION_ENV_GATES_BATTERY_PATHS=(
  "scripts/lint-integration-env-gates.sh"
  "scripts/lint-integration-env-gates.test.sh"
  "plugins/soleur/test/test-helpers.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/lint-orphan-test-suites — scans the registration corpus for unregistered suites;
# subject is every *.test.* tree plus the runner that registers them.
# Verified read set (#9969): `git ls-files '*.test.sh'` whole-tree, plus
# `.github/workflows/*.yml` surfaces and the REQUIRED_RUNNERS files — the non-corpus
# reads are already covered by the .github/, scripts/ and apps/ prefixes, so only the
# *.test.sh corpus needed glob: coverage for the 13 roots without a declared prefix.
# A dir-less `x.test.sh` at repo root is corpus too — root-anchored `glob:` members
# (#10198) cover it; the th6 row in scripts/test-all-affected.test.sh re-derives the
# live root set to catch NEW top-level dirs, and its th8 row (#10117) REDs the
# battery on any dir-less corpus member no declared edge covers.
AFFECTED_SCRIPTS_LINT_ORPHAN_TEST_SUITES_PATHS=(
  "apps/"
  ".claude/"
  ".github/"
  "plugins/"
  "scripts/"
  "test/"
  "tests/"
  "glob:.agents/**.test.sh"
  "glob:.claude-plugin/**.test.sh"
  "glob:.codex/**.test.sh"
  "glob:.cursor-plugin/**.test.sh"
  "glob:.devin/**.test.sh"
  "glob:.grok/**.test.sh"
  "glob:LICENSES/**.test.sh"
  "glob:bin/**.test.sh"
  "glob:docs/**.test.sh"
  "glob:infra/**.test.sh"
  "glob:knowledge-base/**.test.sh"
  "glob:packages/**.test.sh"
  "glob:spike/**.test.sh"
  "glob:todos/**.test.sh"
  "scripts/test-all.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/lint-trap-tempfile-ownership — *.sh-wide trap/tempfile ownership lint.
AFFECTED_SCRIPTS_LINT_TRAP_TEMPFILE_OWNERSHIP_PATHS=(
  "apps/"
  "bin/"
  ".claude/"
  ".github/"
  "glob:knowledge-base/**.sh"
  "glob:knowledge-base/**.bash"
  "glob:knowledge-base/**.py"
  "glob:knowledge-base/**.ts"
  "glob:knowledge-base/**.mjs"
  "glob:knowledge-base/**.js"
  "glob:knowledge-base/*bunfig.toml"
  "plugins/"
  "scripts/"
  "test/"
  "tests/"
  "scripts/lint-trap-tempfile-ownership.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/lint-umbrella-aggregate — text-parses the three workflow files carrying
# umbrella jobs (the `- id:` step census, `member(` calls, `if:` lines) plus a
# `- id: aggregate` discovery scan over .github/workflows/*.yml for the census
# invariant. Edges cover the glob, not just today's three files: a new umbrella
# in a fourth file feeds the verdict.
AFFECTED_SCRIPTS_LINT_UMBRELLA_AGGREGATE_PATHS=(
  ".github/workflows/"
  "scripts/lint-umbrella-aggregate.sh"
  "scripts/lib/umbrella-member.sh"  # the canonical member() the (f) pin sources
  "scripts/lib/test-affected-paths.sh"
)

# scripts/check-cloudflare-token-drift — scans .github/ workflows and actions for token drift.
AFFECTED_SCRIPTS_CHECK_CLOUDFLARE_TOKEN_DRIFT_PATHS=(
  ".github/"
  "infra/"
  # token-drift-workflow-causes.test.sh (R4) pins that the drift filers' pointer resolves to this heading.
  "knowledge-base/engineering/operations/runbooks/inngest-provision-rehearsal.md"
  "scripts/check-cloudflare-token-drift.sh"
  "scripts/check-cloudflare-token-drift.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/check-deploy-channel-absent-prd-terraform (#13587, Guard 2) — row 10 parses the committed @stems record, and
# the script runs as the drift workflow's deploy-channel-absent-check probe.
AFFECTED_SCRIPTS_CHECK_DEPLOY_CHANNEL_ABSENT_PRD_TERRAFORM_PATHS=(
  ".github/workflows/scheduled-terraform-drift.yml"
  "scripts/check-deploy-channel-absent-prd-terraform.sh"
  "scripts/check-deploy-channel-absent-prd-terraform.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/trio-baseline.tsv"
)

# scripts/deploy-channel-first-run-log-13587 (#13587, Guard 4) — the probe suite reads the drift workflow's probe step
# (name, run source, env pins), the check script's --vocabulary and the committed @stems record at run time.
AFFECTED_SCRIPTS_DEPLOY_CHANNEL_FIRST_RUN_LOG_13587_PATHS=(
  ".github/workflows/scheduled-terraform-drift.yml"
  "knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md"  # the exit-5 pointer names its #leak-response-follow-through-exit-5 anchor (R10)
  "scripts/check-deploy-channel-absent-prd-terraform.sh"
  "scripts/followthroughs/deploy-channel-first-run-log-13587.sh"
  "scripts/followthroughs/deploy-channel-first-run-log-13587.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/trio-baseline.tsv"
)

# scripts/required-check-single-hop-14320 (#14320, Guard 2) — the probe suite drives the probe and mutated copies of it
# through a stub gh; it reads no workflow file (the job names it checks are literals in the probe).
AFFECTED_SCRIPTS_REQUIRED_CHECK_SINGLE_HOP_14320_PATHS=(
  "scripts/followthroughs/required-check-single-hop-14320.sh"
  "scripts/followthroughs/required-check-single-hop-14320.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/followthroughs/linkedin-escape-little-text-15094 + linkedin-silent-2xx-fetch-filter-15095
# (#15094/#15095 probes, PR #15103 review finding GH2) — each probe READS
# plugins/soleur/skills/community/scripts/linkedin-community.sh through a default-resolution
# branch that builds the path from $ROOT + a literal suffix, which the derive cannot follow
# (verified 2027-01-01: --print-selection --paths=plugins/soleur/skills/community/scripts/linkedin-community.sh
# selected both suites at sel=0 before this block). The read target is the real dependency;
# the probe .sh / .test.sh ride the name-stem convention but are declared here per the
# sibling followthrough-probe precedent.
AFFECTED_SCRIPTS_LINKEDIN_ESCAPE_LITTLE_TEXT_15094_PATHS=(
  "plugins/soleur/skills/community/scripts/linkedin-community.sh"
  "scripts/followthroughs/linkedin-escape-little-text-15094.sh"
  "scripts/followthroughs/linkedin-escape-little-text-15094.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
AFFECTED_SCRIPTS_LINKEDIN_SILENT_2XX_FETCH_FILTER_15095_PATHS=(
  "plugins/soleur/skills/community/scripts/linkedin-community.sh"
  "scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.sh"
  "scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/live-verify-runner-pin-13706 (#13706, Guard 2) — the probe suite pins the probe's argv, its harness-step
# name and its runner label; the release workflow is where those literals come from.
AFFECTED_SCRIPTS_LIVE_VERIFY_RUNNER_PIN_13706_PATHS=(
  ".github/workflows/web-platform-release.yml"
  "scripts/followthroughs/live-verify-runner-pin-13706.sh"
  "scripts/followthroughs/live-verify-runner-pin-13706.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/playwright-host-runner-pin.test.sh (#13706, Guard 1) — derived edges could not reach its subject
# (every workflow job's runs-on and run text, the Playwright lockfile pin, every tracked package.json's scripts, and
# a census of tracked script and YAML files); declared from the repo paths its analyser reads. The census also reads
# script files elsewhere in the tree (apps/**, plugins/**); those ride the full run, not an affected selection.
AFFECTED_PLUGINS_SOLEUR_TEST_PLAYWRIGHT_HOST_RUNNER_PIN_TEST_SH_PATHS=(
  ".github/actions/"
  ".github/workflows/"
  "apps/keyward/worker/package.json"
  "apps/web-platform/package-lock.json"
  "apps/web-platform/package.json"
  "package.json"
  "packages/opencode-plugin/package.json"
  "plugins/soleur/docs/package.json"
  "plugins/soleur/lib/kb-semantic/package.json"
  "plugins/soleur/skills/code-to-prd/test/fixture/package.json"
  "plugins/soleur/skills/pencil-setup/scripts/package.json"
  "plugins/soleur/skills/pencil-setup/scripts/pen-cli/package.json"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "plugins/soleur/test/playwright-host-runner-pin.test.sh"
  "scripts/"
  "scripts/lib/test-affected-paths.sh"
  "spike/package.json"
)

# plugins/soleur/test/fanout-suite-scope — drives a sandbox recorder over test-all.sh's
# registration corpus; subject is the runner itself.
AFFECTED_PLUGINS_SOLEUR_TEST_FANOUT_SUITE_SCOPE_TEST_SH_PATHS=(
  "glob:plugins/soleur/scripts/*grok-pre-push-gate*.sh"  # real read; exact-file spelling would reveal 21 accept rows
  "lefthook.yml"  # plugins/soleur/test/fanout-suite-scope.test.sh:559
  "scripts/test-all.sh"
  "scripts/lib/"
  "plugins/soleur/skills/work/SKILL.md"  # plugins/soleur/test/fanout-suite-scope.test.sh:34
  "plugins/soleur/skills/review/SKILL.md"  # plugins/soleur/test/fanout-suite-scope.test.sh:35
  "plugins/soleur/test/"
  "scripts/lib/test-affected-paths.sh"
  "plugins/soleur/scripts/lib/session-state.sh"  # test-contention.sh:1324 [[ -f ]]; :1352 source
  "glob:*.nvmrc"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:*AGENTS.md"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:*AGENTS.rules.md"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:*CLAUDE.md"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:*package-lock.json"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:*package.json"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/actions/cf-tunnel-ssh-bridge/*action.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/scripts/test/*run-all.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*apply-deploy-pipeline-fix.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*apply-web-platform-infra.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*ci.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*git-data-cutover.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*scheduled-terraform-drift.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*workspaces-luks-cutover.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*workspaces-luks-verify.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/*.npmrc"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/*.nvmrc"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/*package-lock.json"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/*package.json"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/*tsconfig.json"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/*vitest.config.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/infra/*cloud-init.yml"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/infra/*doppler-config-inventory.txt"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/infra/*run-registered-suites.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/scripts/*vitest-related.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/test/*global-setup-git-tripwire.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/test/*repo-wide-containment.test.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/test/*repo-wide-suites.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/test/*setup-dom.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/test/*setup-node.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:apps/web-platform/test/*vitest.canary.config.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:plugins/soleur/scripts/*generate-c4-from-components.ts"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*battery-tag-authorship-mutations.test.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*battery-tag-authorship.test.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*cf-tunnel-liveness-gate-mutations.test.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*check-cloudflare-token-drift.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*check-cloudflare-token-drift.test.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*guard-vacuity-floor.test.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*lint-orphan-test-suites.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*lint-orphan-test-suites.test.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*registry-pull-path-health.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*registry-restore-from-ghcr.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*suite-exit-class-parity.test.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*suite-shard-legs-heavy.tsv"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*suite-shard-legs.tsv"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*test-all-affected.test.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*zot-mirror-diagnosis.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:tests/scripts/*test-plan-gate-preamble.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:tests/scripts/*test-registry-gate-mutation-battery.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:tests/scripts/*test-registry-pull-path-health.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:tests/scripts/*test-registry-restore-from-ghcr.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:tests/scripts/fixtures/*battery-tag-bare-fetch.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:tests/scripts/fixtures/*battery-tag-marker-no-ledger.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
  "glob:tests/scripts/lib/*restore-engine-header.sh"  # names-as-data mention; anchor scripts/lib/test-relevance-paths.sh churned 13 commits/90d — accept row refused, declared-not-scanned
)

# plugins/soleur/test/fixture-env-adoption — census of fixture-env adoption across the test corpus.
AFFECTED_PLUGINS_SOLEUR_TEST_FIXTURE_ENV_ADOPTION_TEST_SH_PATHS=(
  "apps/web-platform/test/"
  "apps/web-platform/infra/"
  ".github/scripts/"
  "plugins/soleur/test/"
  "test/"
  "tests/"
  "scripts/lib/"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/fixture-dir-operand-assert — same corpus walk for fixture-dir operand shape.
AFFECTED_PLUGINS_SOLEUR_TEST_FIXTURE_DIR_OPERAND_ASSERT_TEST_SH_PATHS=(
  "apps/web-platform/test/"
  "apps/web-platform/infra/"
  ".github/scripts/"
  "plugins/soleur/test/"
  "test/"
  "tests/"
  "scripts/lib/"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/scripts-shard-totality — manifest-vs-registration census; subject is the
# shard manifests + the runner's registration surface.
AFFECTED_PLUGINS_SOLEUR_TEST_SCRIPTS_SHARD_TOTALITY_TEST_SH_PATHS=(
  ".github/workflows/ci.yml"  # plugins/soleur/test/scripts-shard-totality.test.sh:48
  "scripts/suite-durations.tsv"
  "scripts/suite-shard-legs-heavy.tsv"  # plugins/soleur/test/scripts-shard-totality.test.sh:977
  "scripts/suite-shard-legs.tsv"
  "scripts/suite-durations-heavy.tsv"
  "scripts/regenerate-shard-manifest.py"
  "scripts/test-all.sh"
  "scripts/lib/"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/preflight-check10-suite-integrity (#9763 demotion) — the Check-10
# regression-suite anti-vacuity floor. Its subject is the four Check-10 suites it guards, the
# manifest it reads, and the preflight skill whose contract it pins. Self-only derivation would
# classify unclassified and leak it into every local run.
AFFECTED_PLUGINS_SOLEUR_TEST_PREFLIGHT_CHECK10_SUITE_INTEGRITY_TEST_SH_PATHS=(
  "glob:plugins/soleur/scripts/*grok-pre-push-gate*.sh"  # real read; exact-file spelling would reveal 18 accept rows
  "plugins/soleur/scripts/affected-tests.sh"  # plugins/soleur/scripts/affected-tests.test.sh:5
  "plugins/soleur/skills/preflight/references/check-13-founder-check.md"  # plugins/soleur/test/preflight-check10-suite-integrity.test.sh:586
  "plugins/soleur/test/preflight-check10-suite-integrity.test.sh"
  "plugins/soleur/test/preflight-discoverability-test.test.ts"
  "plugins/soleur/test/observability-schema-parity.test.ts"
  "plugins/soleur/test/fullsuite-merge-gate.test.ts"
  "plugins/soleur/test/preflight-founder-check.test.ts"
  "plugins/soleur/test/fixtures/check10-test-manifest.txt"
  "plugins/soleur/skills/deepen-plan/workflows/deepen-plan.workflow.js"  # plugins/soleur/test/harness-model-map.test.ts:20
  "plugins/soleur/skills/preflight/SKILL.md"
  "scripts/lib/test-affected-paths.sh"
  "plugins/soleur/skills/plan/references/plan-issue-templates.md"  # observability-schema-parity.test.ts:101 read(TEMPLATES)
  "glob:*package.json"  # names-as-data mention; anchor plugins/soleur/test/preflight-discoverability-test.test.ts churned 111 commits/90d — accept row refused, declared-not-scanned
)

# scripts/lint-shell-trace-credential-refusal (#9763 demotion) — tree-wide *.sh scan for
# credential-trace refusal shape; scope = the dirs where shell lives.
AFFECTED_SCRIPTS_LINT_SHELL_TRACE_CREDENTIAL_REFUSAL_PATHS=(
  "apps/"
  "bin/"
  ".claude/"
  ".github/"
  "glob:knowledge-base/**.sh"
  "knowledge-base/project/learnings/2026-05-22-schema-vs-ledger-drift-on-dev-supabase.md"  # preflight-schema-vs-ledger.sh recovery diagnostic
  "plugins/"
  "scripts/"
  "test/"
  "tests/"
  "scripts/lint-shell-trace-credential-refusal.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/lib/inngest-probe-row.test.sh (#9763 demotion) — Guard 1 censuses every tracked file
# naming the probe-row marker; scope = the trees that host probe emitters and consumers.
AFFECTED_SCRIPTS_LIB_INNGEST_PROBE_ROW_TEST_SH_PATHS=(
  "apps/web-platform/infra/"
  "apps/web-platform/test/infra/"
  ".github/workflows/"
  "plugins/soleur/test/"
  "scripts/"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/operator-agent-runnable (#9763 demotion) — Guard 1 discovers every
# generated operator script in the tree; generated scripts ship under knowledge-base/project/specs/.
AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_AGENT_RUNNABLE_TEST_SH_PATHS=(
  "apps/"
  "bin/"
  ".claude/"
  ".github/"
  # NOT a glob: the Guard-1 corpus is content-keyed, not extension-bounded —
  # g1_discover scans the whole tree for the generated-script marker on ANY
  # extension (a kb .md quoting it is in scope), so **.sh would under-cover.
  "knowledge-base/"
  "plugins/"
  "scripts/"
  "test/"
  "tests/"
  "plugins/soleur/test/operator-agent-runnable.test.sh"
  "plugins/soleur/test/lib/operator-stub-world.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/apply-delivery-gap-follower — the synthetic suite reads both apply
# workflows and the shared infra runbook; keep those edits on its test path.
AFFECTED_PLUGINS_SOLEUR_TEST_APPLY_DELIVERY_GAP_FOLLOWER_TEST_SH_PATHS=(
  ".github/workflows/apply-delivery-gap-follower.yml"
  ".github/workflows/apply-deploy-pipeline-fix.yml"
  ".github/workflows/apply-web-platform-infra.yml"
  "knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-red-run.md"
  "plugins/soleur/test/apply-delivery-gap-follower.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/diagnose-inngest-verify-workflow — the parsed-YAML gate reads its workflow.
AFFECTED_PLUGINS_SOLEUR_TEST_DIAGNOSE_INNGEST_VERIFY_WORKFLOW_TEST_SH_PATHS=(
  ".github/workflows/diagnose-inngest-verify.yml"
  "plugins/soleur/test/diagnose-inngest-verify-workflow.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# Offline qualification contract reads every committed runtime/plugin input.
AFFECTED_SCRIPTS_LIB_CODEX_QUALIFICATION_TEST_SH_PATHS=(
  "scripts/codex-qualification/"
  "scripts/lib/codex-qualification.test.sh"
  "apps/web-platform/"
  "plugins/soleur/"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/probe-github-app-mint (#9995) — the JWT reaches curl only through
# scripts/lib/bearer-curl.sh's stdin-config channel, and the mu1 step of
# scheduled-integration-suites.yml invokes it; an edit to either must select it.
AFFECTED_SCRIPTS_PROBE_GITHUB_APP_MINT_PATHS=(
  "scripts/probe-github-app-mint.sh"
  "scripts/probe-github-app-mint.test.sh"
  "scripts/lib/bearer-curl.sh"
  ".github/workflows/scheduled-integration-suites.yml"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/audit-dev-scheduled-shapes (#9995) — census + per-name shape audit;
# declared edges pin its SUT and its own battery.
AFFECTED_SCRIPTS_AUDIT_DEV_SCHEDULED_SHAPES_PATHS=(
  "scripts/audit-dev-scheduled-shapes.sh"
  "scripts/audit-dev-scheduled-shapes.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/lib/repo-write-boundary.test.sh (#9969) — verified read set: whole-tree
# `git ls-files '*.sh'` content-keyed on `test-all\.sh` (every *.sh under every root is
# corpus), plus scripts/test-all.sh (RUNNER: sandbox copies + sed), its SUT lib
# scripts/lib/repo-write-boundary.sh, and its own file. Uniformly glob:-scoped: a dir
# prefix over a doc-heavy root would over-select on non-.sh churn, and there is no
# legacy prefix set to preserve. Residual: a dir-less `x.sh` at repo root is
# coverable by a root-anchored `glob:` member (#10198); the th6 row in
# scripts/test-all-affected.test.sh re-derives the live root set for NEW dirs,
# and its th8 row (#10117) REDs the battery on any dir-less corpus member no
# declared edge covers.
AFFECTED_SCRIPTS_LIB_REPO_WRITE_BOUNDARY_TEST_SH_PATHS=(
  "glob:.agents/**.sh"
  "glob:.claude/**.sh"
  "glob:.claude-plugin/**.sh"
  "glob:.codex/**.sh"
  "glob:.cursor-plugin/**.sh"
  "glob:.devin/**.sh"
  "glob:.github/**.sh"
  "glob:.grok/**.sh"
  "glob:LICENSES/**.sh"
  "glob:apps/**.sh"
  "glob:bin/**.sh"
  "glob:docs/**.sh"
  "glob:infra/**.sh"
  "glob:knowledge-base/**.sh"
  "glob:packages/**.sh"
  "glob:plugins/**.sh"
  "glob:scripts/**.sh"
  "glob:spike/**.sh"
  "glob:test/**.sh"
  "glob:tests/**.sh"
  "glob:todos/**.sh"
  "scripts/test-all.sh"
  "scripts/lib/repo-write-boundary.sh"
  "scripts/lib/infra-triggers.sh"  # copied beside the runner (#14381)
  "scripts/lib/repo-write-boundary.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/betterstack-emitter-read — the #8875 census mutation battery. It drives the guard
# over git-init'd fixture trees, not the repo corpus; the `git ls-files` text that tripped
# the corpus-walk arm is a comment naming the GUARD's producer. Declared from the repo paths
# its suite file names.
# S4 PR4 (#10860): the exact files in the guard's candidate, ALLOW and MUST_FIND sets (lint-betterstack-emitter-read.sh :279,
# :322, :350), declared from the suite's live arm (scripts/lint-betterstack-emitter-read.test.sh:347). A followthrough script that
# names more paths was held back (#10959). Per-pair evidence: pairs-decisions.tsv.
AFFECTED_SCRIPTS_BETTERSTACK_EMITTER_READ_PATHS=(
  "apps/web-platform/infra/ci-deploy.sh"
  ".github/workflows/apply-web-platform-infra.yml"
  "apps/web-platform/infra/infra-config-gate.sh"
  "glob:scripts/followthroughs/*zot-soak-6122*.sh"  # real read; anchor churn 10 commits/90d
  "glob:scripts/followthroughs/*git-data-rung2-evidence-capture*.sh"  # real read; anchor churn 12 commits/90d
  "glob:scripts/*cutover-inngest*.sh"  # real read; exact-file spelling would reveal 16 accept rows; anchor churn 31 commits/90d
  "knowledge-base/engineering/architecture/decisions/ADR-119-luks-at-rest-for-the-live-workspaces-volume.md"
  "apps/web-platform/infra/zot-image-oci-archive.sh"
  "scripts/betterstack-assert-absence.sh"
  "scripts/check-deploy-script-parity.sh"  # scripts/lint-betterstack-emitter-read.test.sh:297
  "scripts/egress-audit-retention-check.sh"
  "scripts/encryption-posture-ledger.json"
  "scripts/ensure-doppler.sh"
  "scripts/followthroughs/anthropic-admin-key-6297.sh"
  "scripts/followthroughs/anthropic-double-bill-8611.sh"
  "scripts/followthroughs/betterstack-roundtrip-latency-7855.sh"  # AFFECTED_SCRIPTS_BETTERSTACK_EMITTER_READ_PATHS
  "scripts/followthroughs/cert-reissue-markers-6698.sh"
  "scripts/followthroughs/chardevice-wedge-nonrecurrence-5934.sh"
  "scripts/followthroughs/compound-promote-draft-edit-10552.sh"
  "scripts/followthroughs/compound-promote-outcome-8281.sh"
  "scripts/followthroughs/git-data-birth-emitter-6982.sh"
  "scripts/followthroughs/hosted-destroy-ask-window-9776.sh"
  "scripts/followthroughs/hostname-mislabel-web1-6616.sh"
  "scripts/followthroughs/image-cve-scan-window-9826.sh"
  "scripts/followthroughs/inngest-private-nic-8539.sh"  # ./scripts/followthroughs/inngest-provision-unit-8562.sh:4
  "scripts/followthroughs/inngest-provision-unit-8562.sh"
  "scripts/followthroughs/inngest-stunnel-pqc-13778.sh"
  "scripts/followthroughs/inngest-watchdog-functions-query-6407.sh"
  "scripts/followthroughs/inngest-zot-boot-7462.sh"
  "scripts/followthroughs/l3-probe-armed-6438.sh"
  "scripts/followthroughs/placement-decision-forward-9137.sh"  # AFFECTED_SCRIPTS_BETTERSTACK_EMITTER_READ_PATHS
  "scripts/followthroughs/private-nic-converged-6415.sh"
  "scripts/followthroughs/registry-luks-live-8386.sh"  # scripts/lib/test-affected-paths.sh:2849
  "scripts/followthroughs/registry-htpasswd-stdin-10119.sh"  # AFFECTED_SCRIPTS_BETTERSTACK_EMITTER_READ_PATHS
  "scripts/followthroughs/registry-clientip-alert-7530.sh"  # plugins/soleur/test/preflight-discoverability-test.test.ts:2960
  "scripts/followthroughs/run-report-exit-first-contact-8076.sh"
  "scripts/followthroughs/send-failed-alert-probe-8097.sh"  # AFFECTED_SCRIPTS_BETTERSTACK_EMITTER_READ_PATHS
  "scripts/followthroughs/ship-merge-mergebase-verdict-8151.sh"
  "scripts/followthroughs/web2-standby-soak-6459.sh"
  "scripts/followthroughs/workspaces-luks-soak-6604.sh"  # ./scripts/sweep-followthroughs.test.sh:489:# (see workspaces-luks-soak-6604.sh
  "scripts/followthroughs/zot-fill-rate-probe.sh"
  "scripts/followthroughs/zot-last-err-redact-7500.sh"
  "scripts/followthroughs/zot-log-channel-7440.sh"  # plugins/soleur/test/preflight-discoverability-test.test.ts:2371
  "scripts/followthroughs/zot-login-gate-names-failure-6497.sh"
  "scripts/followthroughs/zot-restart-plateau-6288.sh"
  "scripts/followthroughs/zot-upload-ceiling-7556.sh"
  "scripts/inngest-host-state.sh"
  "scripts/inngest-probe-heartbeat-feeder.sh"  # scripts/lint-betterstack-emitter-read.test.sh:296
  "scripts/lib/bearer-curl.sh"
  "scripts/lib/betterstack-absence.sh"
  "scripts/lib/bs-emitter-row.sh"
  "scripts/lib/git-data-boot-signal-poll.sh"
  "scripts/lib/git-data-rotate-stamp.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/lib/zot-telemetry-parse.sh"
  "scripts/lint-betterstack-emitter-read.sh"
  "scripts/lint-betterstack-emitter-read.test.sh"
  "scripts/probe-inngest-524-count.sh"  # scripts/lint-betterstack-emitter-read.test.sh:303
  "scripts/registry-heartbeat-poll.sh"
  "scripts/registry-replace-preflight.sh"  # scripts/lint-betterstack-emitter-read.test.sh:302
  "scripts/test-all.sh"
  "scripts/zot-disk-sample.sh"
  "scripts/zot-inventory-assert-marker.sh"
  "scripts/followthroughs/git-data-rehearsal-evidence.sh"  # AFFECTED_SCRIPTS_BETTERSTACK_EMITTER_READ_PATHS
  "scripts/followthroughs/git-data-replication-signal.sh"
  "scripts/lib/betterstack-read-classify.sh"
  "scripts/lib/betterstack-sources.sh"
  "scripts/zot-restart-loop-alarm.sh"  # scripts/lint-betterstack-emitter-read.test.sh:298
  "apps/web-platform/infra/betterstack-logs-alerts.tf"  # send-failed-alert-probe-8097.sh:117 [[ -f ]]; probe-inngest-524-count.sh:34 awk
  "apps/web-platform/infra/server.tf"  # check-deploy-script-parity.sh:113 assert_host_name_mapping_stable
  "apps/web-platform/infra/variables.tf"  # check-deploy-script-parity.sh:112 parse_host_keys
  "apps/web-platform/infra/zot-registry.tf"  # registry-replace-preflight.sh:142 [[ -r ]]; :147 grep -E
  "scripts/inngest-dedicated-host-classify.sh"  # inngest-probe-heartbeat-feeder.sh:166 source _ic_lib
  "scripts/lib/inngest-probe-row.sh"  # inngest-probe-heartbeat-feeder.sh:150 source _ipr_lib
  "glob:.github/workflows/*apply-deploy-pipeline-fix.yml"  # names-as-data mention; anchor scripts/lint-betterstack-emitter-read.sh churned 16 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*build-inngest-bootstrap-image.yml"  # names-as-data mention; anchor scripts/lint-betterstack-emitter-read.sh churned 16 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*git-data-cutover.yml"  # names-as-data mention; anchor scripts/lint-betterstack-emitter-read.sh churned 16 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*inngest-config-drift.yml"  # names-as-data mention; anchor scripts/lint-betterstack-emitter-read.sh churned 16 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*reusable-release.yml"  # names-as-data mention; anchor scripts/lint-betterstack-emitter-read.sh churned 16 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*scheduled-inngest-health.yml"  # names-as-data mention; anchor scripts/lint-betterstack-emitter-read.sh churned 16 commits/90d — accept row refused, declared-not-scanned
  "glob:.github/workflows/*scheduled-zot-restart-loop.yml"  # names-as-data mention; anchor scripts/lint-betterstack-emitter-read.sh churned 16 commits/90d — accept row refused, declared-not-scanned
  "glob:knowledge-base/engineering/architecture/decisions/*ADR-027-process-local-state-for-runners.md"  # names-as-data mention; anchor apps/web-platform/infra/ci-deploy.sh churned 40 commits/90d — accept row refused, declared-not-scanned
  "glob:knowledge-base/engineering/architecture/decisions/*ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md"  # names-as-data mention; anchor scripts/lint-betterstack-emitter-read.sh churned 16 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*image-cve-triage.sh"  # names-as-data mention; anchor scripts/lint-betterstack-emitter-read.sh churned 16 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/*inngest-key-rotate.sh"  # names-as-data mention; anchor scripts/lint-betterstack-emitter-read.sh churned 16 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/followthroughs/*inngest-hostmetrics-trim-11602.sh"  # names-as-data mention; anchor scripts/lint-betterstack-emitter-read.sh churned 16 commits/90d — accept row refused, declared-not-scanned
  "glob:scripts/followthroughs/*inngest-luks-keeper-dark-11265.sh"  # names-as-data mention; anchor scripts/lint-betterstack-emitter-read.sh churned 16 commits/90d — accept row refused, declared-not-scanned
)

# scripts/inngest-probe-heartbeat-feeder — the dead-probe/serving-verdict feeder battery.
# WS2 (#10390) made it SOURCE the shared classifier (INNGEST_CLASSIFY_LIB seam, census load)
# and READ the workflow run block for seam/wf_check rows, plus the watchdog dispatch table —
# reads no name-stem derives.
AFFECTED_SCRIPTS_INNGEST_PROBE_HEARTBEAT_FEEDER_PATHS=(
  ".github/workflows/scheduled-inngest-probe-heartbeat.yml"
  "apps/web-platform/infra/uptime-alerts.tf"  # scripts/inngest-probe-heartbeat-feeder.test.sh:47
  "apps/web-platform/infra/sentry/cron-monitors.tf"  # scripts/inngest-probe-heartbeat-feeder.test.sh:454
  "apps/web-platform/server/watchdog-dispatch-table.ts"
  "scripts/inngest-dedicated-host-classify.sh"
  "scripts/inngest-probe-heartbeat-feeder.sh"
  "scripts/inngest-probe-heartbeat-feeder.test.sh"
  "scripts/lib/inngest-probe-row.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/inngest-stunnel-pqc-13778 — #13778 dual-endpoint live wire KEX follow-through probe (Guard 4).
# C12 executes the real scripts/betterstack-query.sh (which references betterstack-log-query.md).
AFFECTED_SCRIPTS_INNGEST_STUNNEL_PQC_13778_PATHS=(
  "knowledge-base/engineering/operations/runbooks/betterstack-log-query.md"
  "scripts/betterstack-query.sh"
  "scripts/followthroughs/inngest-stunnel-pqc-13778.sh"
  "scripts/followthroughs/inngest-stunnel-pqc-13778.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/followthroughs/soleur-ai-dnssec-12982 — #12982 zero-secret DoH + RDAP follow-through probe.
AFFECTED_SCRIPTS_FOLLOWTHROUGHS_SOLEUR_AI_DNSSEC_12982_PATHS=(
  "scripts/followthroughs/soleur-ai-dnssec-12982.sh"
  "scripts/followthroughs/soleur-ai-dnssec-12982.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/inngest-a5-a6-owner-ask-10136 — the #11218 owner-ask probe suite execs the REAL
# trusted-verdict lib through its SUT: the probe sources $libdir/trusted-verdict.sh
# (scripts/followthroughs/inngest-a5-a6-owner-ask-10136.sh:177). trusted-verdict.sh's entry
# was retired 2026-11-03 (#11775): the derive now walks stem-minted SUTs and tolerates the
# `$(cd … 2>/dev/null && pwd)` prefix, so the edge is derived, not declared.
AFFECTED_SCRIPTS_INNGEST_A5_A6_OWNER_ASK_10136_PATHS=(
  "scripts/followthroughs/inngest-a5-a6-owner-ask-10136.sh"
  "scripts/followthroughs/inngest-a5-a6-owner-ask-10136.test.sh"
  "scripts/lib/relayed-verdict.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/betterstack-incident-mirror — the #10390 incident-mirror battery. Beyond the SUT
# it READS the shipping workflow (parsed-YAML wiring rows + the verbatim run-block replay),
# the watchdog dispatch table (the row pin), cron-monitors.tf (the monitor declaration row)
# and the two suite-registry TSVs — reads no name-stem derivation reaches.
AFFECTED_SCRIPTS_BETTERSTACK_INCIDENT_MIRROR_PATHS=(  "apps/web-platform/infra/sentry/cron-monitors.tf"
  ".github/workflows/scheduled-betterstack-incident-mirror.yml"
  "apps/web-platform/server/watchdog-dispatch-table.ts"
  "scripts/betterstack-incident-mirror.sh"
  "scripts/betterstack-incident-mirror.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/suite-durations.tsv"
  "scripts/suite-shard-legs.tsv"
  "scripts/test-all.sh"
)

# scripts/followthroughs/registry-clientip-alert-7530.test.sh — the #7530 post-merge probe's
# exit-code battery. Beyond the probe itself it READS the committed alert file at runtime (the suite
# compares the SQL the probe sends against that text, and the probe extracts its predicate from it),
# a read the name-stem convention cannot reach. Its retirement-header row also READS the alert drift
# guard (apps/web-platform/test/infra/registry-clientip-not-rfc1918-alert.test.sh, the rename cross-reference),
# the two suite-registration tables and the preflight-discoverability baseline. Its case_refire_parity
# row also READS the apply workflow (the printed re-fire command is compared with the workflow's own comment).
AFFECTED_SCRIPTS_FOLLOWTHROUGHS_REGISTRY_CLIENTIP_ALERT_7530_PATHS=(
  ".github/workflows/apply-web-platform-infra.yml"
  "apps/web-platform/infra/betterstack-logs-alerts.tf"
  "apps/web-platform/test/infra/registry-clientip-not-rfc1918-alert.test.sh"
  "knowledge-base/engineering/operations/runbooks/registry-clientip-rfc1918-7530.md"  # scripts/followthroughs/registry-clientip-alert-7530.test.sh:289
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "plugins/soleur/test/preflight-discoverability-test.test.ts"
  "scripts/followthroughs/registry-clientip-alert-7530.sh"
  "scripts/followthroughs/registry-clientip-alert-7530.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/suite-durations.tsv"
  "scripts/suite-shard-legs.tsv"
)

# scripts/followthroughs/t5-skip-persistence-bound-7510.test.sh — the probe's fed-log
# battery. Beyond the probe it READS the shared forge lib (marker-literal pin, row q) and
# the git-data runcmd rehearsal suite; its other live-repo references are name-greps carried
# as accept rows (each suite's own in-file roster check is the selecting self-check for
# producer edits).
AFFECTED_SCRIPTS_FOLLOWTHROUGHS_T5_SKIP_PERSISTENCE_BOUND_7510_PATHS=(
  "apps/web-platform/infra/git-data-runcmd-rehearsal.test.sh"
  "glob:apps/web-platform/infra/*run-registered-suites*.sh"  # real read; exact-file spelling would reveal 22 accept rows; anchor churn 31 commits/90d
  "plugins/soleur/test/lib/git-corrupt-graph.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# scripts/monitor-streak-state.test.sh — the rehearsal skip monitor's streak-store suite. Its Section B parses the
# monitor workflow with PyYAML (wiring properties and the mutation rows) and Section C runs the alert step's shell
# body out of it; Section A drives the t5 skip-persistence probe, whose streak write the store's `seal` step
# checks. Both are reads through $REPO_ROOT-built paths, which no derivation channel reaches.
AFFECTED_SCRIPTS_MONITOR_STREAK_STATE_PATHS=(
  ".github/workflows/scheduled-rehearsal-skip-monitor.yml"
  "scripts/followthroughs/t5-skip-persistence-bound-7510.sh"
  "scripts/lib/test-affected-paths.sh"                    # THIS FILE
)

# plugins/soleur/scripts/affected-tests.test.sh — the #9307 plugin-gate contract suite. The
# corpus-walk arm flagged its `find .` calls: those run INSIDE PATH-shim fixture binaries
# (stub vitest/jest/pytest) executing under the suite's own mktemp world — a synthesized
# corpus, not the tracked tree, so the scan is scoped and a declared edge is the right
# classification. Declared from what the suite actually reads: the SUT and its sourced
# libs, its own sourced helpers, and the two repo files its live-repo row (B7) observes
# — .soleur-test-gate.json (parsed on --explain) and scripts/test-all.sh (the delegated
# runner whose --print-selection capability it probes).
AFFECTED_PLUGINS_SOLEUR_SCRIPTS_AFFECTED_TESTS_TEST_SH_PATHS=(
  ".soleur-test-gate.json"
  "plugins/soleur/scripts/affected-tests.sh"
  "plugins/soleur/scripts/affected-tests.test.sh"
  "plugins/soleur/scripts/lib/affected-tests/"
  "plugins/soleur/skills/ship/references/affected-gate-contract.md"  # F4n/F4n2 pin its rc 1 contended runner-signal text
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "plugins/soleur/test/test-helpers.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
  "scripts/test-all.sh"
)

# plugins/soleur/test/affected-tests-pool-default.test.sh — the #12013 pool-width default suite. It
# drives plugins/soleur/scripts/affected-tests.sh against a stub runner in its own mktemp world and
# builds mutants from a copy of that script plus its sourced libs (plugins/soleur/scripts/lib/affected-tests/),
# so the SUT and those libs are its subject; the stub runner is synthesized, not scripts/test-all.sh.
AFFECTED_PLUGINS_SOLEUR_TEST_AFFECTED_TESTS_POOL_DEFAULT_TEST_SH_PATHS=(
  "plugins/soleur/scripts/affected-tests.sh"
  "plugins/soleur/scripts/lib/affected-tests/"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# plugins/soleur/skills/verification-scaffold/test/generator.test.sh — the corpus-walk
# arm flagged its `grep -rq` for unsubstituted @PLACEHOLDER@s: that scan runs over
# EMITTED artifacts inside hermetic mktemp fixture repos, a synthesized corpus, not
# the tracked tree. Declared from what the suite drives: the skill's generator and
# the references/ templates + guards.tsv it renders from.
AFFECTED_PLUGINS_SOLEUR_SKILLS_VERIFICATION_SCAFFOLD_TEST_GENERATOR_TEST_SH_PATHS=(
  "plugins/soleur/skills/verification-scaffold/"
  "plugins/soleur/skills/verification-scaffold/test/generator.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/test-all.sh"
)

# plugins/soleur/skills/verification-scaffold/test/manifest.test.sh — its git ls-files
# census is scoped by construction: .claude/hooks/**/*.sh non-test + scripts/lint-* are
# the audit corpus the suite exists to keep classified (a new member missing an audit
# row is exactly the diff that must select it), and the parity anchors are the two
# canonical sources its templates byte-pin. The lint-* shape is not expressible in the
# glob: grammar (the literal head must end in /), so the scripts/ prefix stands for it;
# everything else the suite reads lives inside the skill dir.
AFFECTED_PLUGINS_SOLEUR_SKILLS_VERIFICATION_SCAFFOLD_TEST_MANIFEST_TEST_SH_PATHS=(
  ".claude/hooks/"
  "scripts/"
  "plugins/soleur/scripts/lib/wrapper-boundary.sh"
  "plugins/soleur/scripts/precommit-guard.sh"
  "plugins/soleur/skills/verification-scaffold/"
  "scripts/lib/test-affected-paths.sh"
  "scripts/test-all.sh"
)

# plugins/soleur/test/apply-delivery-gap-follower.test.sh — reads the apply workflow and the
# red-run runbook it asserts against; derived edges cannot reach the file subjects.
AFFECTED_PLUGINS_SOLEUR_TEST_APPLY_DELIVERY_GAP_FOLLOWER_TEST_SH_PATHS=(
  ".github/workflows/apply-delivery-gap-follower.yml"
  ".github/workflows/apply-deploy-pipeline-fix.yml"
  ".github/workflows/apply-web-platform-infra.yml"
  "knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-red-run.md"
  "plugins/soleur/test/apply-delivery-gap-follower.test.sh"
  "scripts/apply-delivery-gap.sh"
  "scripts/lib/test-affected-paths.sh"
)
# ---------------------------------------------------------------------------
# S4 PR4 (#10860) code-edge drain. The arrays from here to the end of the file declare, for suites that had no
# AFFECTED_*_PATHS block, the files the suite really executes, sources or opens. The rubric runbook retired
# with the S4 evidence layer (2026-11-09); per-pair
# evidence: knowledge-base/project/specs/archive/20261025-151757-feat-one-shot-s4-affected-index-pr4-code-edge-drain/pairs-decisions.tsv.
# Exact files only, grouped by edge kind (scratch-root spreads, incidents-lib spreads, single-edge arrays), then by suite path.
# An edge whose declaration reveals more mentions was held back (#10959).
# ---------------------------------------------------------------------------
AFFECTED_PLUGINS_SOLEUR_SCRIPTS_ALPHA_METRICS_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_SCRIPTS_EMIT_DECISION_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_SCRIPTS_PIPELINE_TALLY_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_SCRIPTS_PRECOMMIT_GUARD_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "glob:.claude/hooks/*guardrails*.sh"  # real read; anchor churn 13 commits/90d
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_SCRIPTS_RUN_IN_PID_NAMESPACE_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST__BASE_NOTICE_FRONTMATTER_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
# Retained per deferred-item AC 6 while the suite is ALWAYS_ON (dead for selection — rung 1
# short-circuits — and moot to the audit census; the #11648 demotion precedent keeps the edge
# set for a future re-pricing). KNOWN under-declaration by design: the suite sweeps
# .claude/hooks{,/lib} + plugins/soleur/scripts{,/lib} wholesale (the always_on install's
# reason) but this block only declares the named hooks edges — if the suite is ever withdrawn
# to edge-selection, plugins/soleur/scripts/ diffs would silently under-select until widened.
AFFECTED_PLUGINS_SOLEUR_TEST_BOUNDARY_PREFIX_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  ".claude/hooks/brand-hex-commit-gate.sh"
  ".claude/hooks/git-commit-secret-scan.sh"
  ".claude/hooks/incidents.test.sh"
  ".claude/hooks/lib/commit-target-roots.sh"
  ".claude/hooks/lib/incidents.sh"
  ".claude/hooks/lib/technical-fork-cues.sh"
  ".claude/hooks/pre-closing-technical-fork-gate.sh"
  ".claude/hooks/pre-closing-technical-fork-gate.test.sh"
  "glob:.claude/hooks/*guardrails*.sh"  # real read; anchor churn 13 commits/90d
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_BRAND_WORKSHOP_PEN_COMMIT_AFTER_SAVE_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_COMPACTION_STATE_HOOK_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_DOMAIN_MODEL_HEADLESS_APPEND_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_DOMAIN_MODEL_INIT_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_DRAIN_LABELED_BACKLOG_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_DRAIN_PRS_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_EXT_FILTER_DETECT_HOOK_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  ".claude/hooks/devin-dispositions.tsv"  # plugins/soleur/test/ext-filter-detect-hook.test.sh:15
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_GENERATE_KB_INDEX_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "knowledge-base/engineering/architecture/decisions/ADR-174-kb-index-exclusion-supersedes-per-feature-archival.md"  # plugins/soleur/test/generate-kb-index.test.sh:489
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_GO_SESSION_GATES_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_HARVEST_DEBT_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_KB_SEARCH_SUPPORT_PATH_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_LANE_FRONTMATTER_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "knowledge-base/project/specs/archive/20261013-003106-feat-claude-skills-audit/spec.md"  # plugins/soleur/test/lane-frontmatter.test.sh:21
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_NOTICE_FRONTMATTER_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_PENCIL_ADAPTER_AUTH_HARD_FAIL_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
# plugins/soleur/test/pencil-post-save-gate.test.sh sources test-helpers.sh, which executes scripts/lib/scratch-root.sh
# (test-helpers.sh:58-60), so the suite really reads it: the shared set, not an accept row.
AFFECTED_PLUGINS_SOLEUR_TEST_PENCIL_POST_SAVE_GATE_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_PENCIL_SETUP_SKILL_CLI_FORM_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_PLUGIN_VERSION_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_PR_FANOUT_LEDGER_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
  "scripts/pr-fanout-ledger.txt"  # plugins/soleur/test/pr-fanout-ledger.test.sh:6
)
AFFECTED_PLUGINS_SOLEUR_TEST_RALPH_LOOP_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
# plugins/soleur/test/required-check-feeds.test.sh — derives the feeder table from every workflow, then runs the lookup.
AFFECTED_PLUGINS_SOLEUR_TEST_REQUIRED_CHECK_FEEDS_TEST_SH_PATHS=(
  "plugins/soleur/test/required-check-feeds.test.sh"
  "plugins/soleur/scripts/required-check-feeds.sh"
  "scripts/required-check-feeders.txt"
  "scripts/required-checks.txt"
  ".github/workflows/"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_REQUIRED_CHECKS_CANONICAL_PARITY_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "glob:.claude/hooks/*git-commit-secret-scan*.sh"  # real read; exact-file spelling would reveal 13 accept rows
  "scripts/ci-required-ruleset-canonical-required-status-checks.json"  # plugins/soleur/test/required-checks-canonical-parity.test.sh:65
  "scripts/ci-cla-required-ruleset-canonical-required-status-checks.json"  # plugins/soleur/test/required-checks-canonical-parity.test.sh:74
  ".github/workflows/secret-scan.yml"  # plugins/soleur/test/required-checks-canonical-parity.test.sh:67
  ".github/workflows/main-health-monitor.yml"  # plugins/soleur/test/required-checks-canonical-parity.test.sh:73
  ".github/workflows/ci.yml"  # plugins/soleur/test/required-checks-canonical-parity.test.sh:68
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
  "scripts/lint-bot-synthetic-completeness.sh"
  "scripts/watch-wallclock-p90-11774.sh"  # Test 13 mirrors its bounds grammar; Test 6 extracts its parser copy
  ".github/actions/bot-pr-with-synthetic-checks/action.yml"  # Test 6 byte-binds its run block and executes the derived parser/posting spans
  "plugins/soleur/test/fixtures/bot-pr-with-synthetic-checks-run-block.golden"  # Test 6 byte-pin golden
  "plugins/soleur/test/fixtures/regen-bot-action-golden.py"  # Test 6 golden regeneration helper
  "scripts/required-checks.txt"  # plugins/soleur/test/required-checks-canonical-parity.test.sh:10
  "scripts/required-check-wallclock-bounds.tsv"  # plugins/soleur/test/required-checks-canonical-parity.test.sh Test 13
)
AFFECTED_PLUGINS_SOLEUR_TEST_RESOLVE_DEBT_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_RESOLVE_GIT_ROOT_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_ROADMAP_RECONCILE_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_RTK_GRAMMAR_PARITY_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  ".claude/hooks/pkill-self-match-guard.sh"
  "scripts/lib/rule-metrics-constants.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_SCHEDULE_SKILL_ONCE_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_SYNC_PR_BEHIND_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_UX_DESIGN_LEAD_OPEN_DOCUMENT_SNAPSHOT_GUARD_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_UX_DESIGN_LEAD_OUTPUT_PATH_GUARD_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_VENDOR_BUNDLE_COVERAGE_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  ".github/workflows/vendor-pin-verify.yml"  # plugins/soleur/test/vendor-bundle-coverage.test.sh:33
  "apps/web-platform/server/inngest/functions/cron-content-vendor-drift.ts"
  "lefthook.yml"  # plugins/soleur/test/vendor-bundle-coverage.test.sh:32
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_VENDOR_PIN_INTEGRITY_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "lefthook.yml"  # plugins/soleur/test/vendor-pin-integrity.test.sh:11
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_VERSION_BANNER_HOOK_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_SCRATCH_ROOT[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
# (#10793) plus the target-resolution lib the hook sources and the shell lexer that lib runs.
AFFECTED_CLAUDE_HOOKS_BRAND_HEX_COMMIT_GATE_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_INCIDENTS_LIBS[@]}"
  ".claude/hooks/lib/commit-target-roots.sh"
  ".claude/hooks/lib/incidents.sh"
  "plugins/soleur/hooks/lib/shell-argv.pl"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
# (#10696) the closure leaf libs, plus the hook, the two libs it sources, the shell lexer and the gitleaks config the suite drives.
AFFECTED_CLAUDE_HOOKS_GIT_COMMIT_SECRET_SCAN_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_INCIDENTS_LIBS[@]}"
  ".claude/hooks/git-commit-secret-scan.sh"
  ".claude/hooks/git-commit-secret-scan.test.sh"
  ".claude/hooks/lib/commit-index-sim.sh"
  ".claude/hooks/lib/commit-target-roots.sh"
  ".gitleaks.toml"
  "plugins/soleur/hooks/lib/shell-argv.pl"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_CLAUDE_HOOKS_GUARDRAILS_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_INCIDENTS_LIBS[@]}"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_CLAUDE_HOOKS_PRE_CLOSING_TECHNICAL_FORK_GATE_TEST_SH_PATHS=(
  "${_CLOSURE_LEAF_INCIDENTS_LIBS[@]}"
  ".claude/settings.json"  # .claude/hooks/pre-closing-technical-fork-gate.test.sh:60
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
# The next two hook suites list session-state.sh and rule-metrics-constants.sh literally: the audit's baseline names only these
# two libs for them (wrapper-boundary.sh is not reached from their closure), so they do not spread _CLOSURE_LEAF_INCIDENTS_LIBS.
AFFECTED_CLAUDE_HOOKS_SHIP_OPERATOR_STEP_GATE_TEST_SH_PATHS=(
  "plugins/soleur/scripts/lib/session-state.sh"
  "scripts/lib/rule-metrics-constants.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_CLAUDE_HOOKS_SHIP_RUNBOOK_SSH_GATE_TEST_SH_PATHS=(
  "plugins/soleur/scripts/lib/session-state.sh"
  "scripts/lib/rule-metrics-constants.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_CLAUDE_HOOKS_BROWSER_SNAPSHOT_CREDENTIAL_GUARD_TEST_SH_PATHS=(
  ".claude/settings.json"  # .claude/hooks/browser-snapshot-credential-guard.test.sh:31
  ".claude/hooks/README.md"  # .claude/hooks/browser-snapshot-credential-guard.test.sh:32
  "plugins/soleur/hooks/browser-snapshot-credential-guard.sh"
  "plugins/soleur/hooks/hooks.json"  # .claude/hooks/browser-snapshot-credential-guard.test.sh:30
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_CLAUDE_HOOKS_DEVIN_MATCHER_PARITY_TEST_SH_PATHS=(
  ".devin/config.json"  # .claude/hooks/devin-matcher-parity.test.sh:10
  ".claude/settings.json"  # .claude/hooks/devin-matcher-parity.test.sh:6
  "plugins/soleur/hooks/devin-session-start.sh"
  "plugins/soleur/hooks/hooks.json"  # .claude/hooks/devin-matcher-parity.test.sh:12
  "plugins/soleur/hooks/stop-hook.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_CLAUDE_HOOKS_PRE_MERGE_AUTO_CLOSE_SCAN_TEST_SH_PATHS=(
  "plugins/soleur/skills/ship/scripts/auto-close-scan.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_CLAUDE_HOOKS_SECURITY_REMINDER_HOOK_TEST_SH_PATHS=(
  "plugins/soleur/scripts/lib/session-state.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_APPS_CLA_EVIDENCE_TEST_CCLA_ADD_TEST_SH_PATHS=(
  "README.md"  # apps/cla-evidence/test/ccla-add.test.sh:454
  "apps/web-platform/scripts/cla-evidence/cla-doc-path.ts"  # ./.github/workflows/cla-evidence.yml:51
  "apps/web-platform/scripts/cla-evidence/validate-roster.ts"
  "docs/legal/individual-cla.md"
  "docs/legal/corporate-cla.md"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_SKILLS_EVAL_HARNESS_TEST_GEN_MODELS_TEST_SH_PATHS=(
  "apps/web-platform/server/inngest/leader-prompts/constants.ts"
  "apps/web-platform/server/inngest/model-tiers.ts"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_AUDIT_FLAG_FLIP_TEST_SH_PATHS=(
  "plugins/soleur/skills/flag-create/scripts/create.sh"
  "plugins/soleur/skills/flag-set-role/scripts/flip.sh"
  "plugins/soleur/skills/user-set-role/scripts/set-role.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_CI_CLASSIFY_STEP_EXEC_TEST_SH_PATHS=(
  ".github/workflows/ci.yml"  # plugins/soleur/test/ci-classify-step-exec.test.sh:24
  "scripts/ci-e2e-classify.sh"
  "scripts/ci-shard-totality-classify.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_CI_E2E_SKIP_ANCHORS_TEST_SH_PATHS=(
  ".github/workflows/ci.yml"  # plugins/soleur/test/ci-e2e-skip-anchors.test.sh:5
  "scripts/ci-e2e-classify.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_GDPR_GATE_SELF_TEST_TEST_SH_PATHS=(
  ".claude/hooks/lib/incidents.sh"
  "apps/web-platform/server/inngest/functions/cron-content-vendor-drift.ts"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_GIT_TRIPWIRE_TEST_SH_PATHS=(
  "apps/web-platform/vitest.config.ts"
  "bunfig.toml"  # plugins/soleur/test/git-tripwire.test.sh:199
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_ISSUE_FLOW_MEASURE_TEST_SH_PATHS=(
  "apps/web-platform/server/inngest/functions/_cron-run-reports.ts"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_LINT_QUESTIONNAIRE_IDENTITY_TEST_SH_PATHS=(
  "knowledge-base/project/questionnaires/2026-09-20-accountant-prepaid-hosting-contract.md"  # plugins/soleur/test/lint-questionnaire-identity.test.sh:33
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_LINT_SQUASH_CI_DIRECTIVES_TEST_SH_PATHS=(
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
  "scripts/lint-bot-synthetic-statuses.sh"
)
AFFECTED_PLUGINS_SOLEUR_TEST_REQUIRED_CHECKS_MERGE_GROUP_COVERAGE_TEST_SH_PATHS=(
  "glob:tests/scripts/*test-audit-ruleset-bypass*.sh"  # real read; exact-file spelling would reveal 24 accept rows
  "scripts/ci-required-ruleset-canonical-required-status-checks.json"  # plugins/soleur/test/required-checks-merge-group-coverage.test.sh:76
  "scripts/ci-cla-required-ruleset-canonical-required-status-checks.json"  # plugins/soleur/test/required-checks-merge-group-coverage.test.sh:77
  "infra/github/ruleset-ci-required.tf"  # plugins/soleur/test/required-checks-merge-group-coverage.test.sh:79
  ".github/workflows/merge-queue-cla-synthetics.yml"  # plugins/soleur/test/required-checks-merge-group-coverage.test.sh:235
  ".github/workflows/ci.yml"  # plugins/soleur/test/required-checks-merge-group-coverage.test.sh:211
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
  "scripts/probe-merge-group-coverage.sh"
)
AFFECTED_SCRIPTS_CONTENT_PUBLISHER_PATHS=(
  "plugins/soleur/skills/community/scripts/linkedin-community.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_SCRIPTS_GIT_DATA_REBOOT_EVIDENCE_LANDED_8210_PATHS=(
  "glob:tests/scripts/lib/*git-data-birth-readiness-gate*.sh"  # real read; anchor churn 15 commits/90d
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_SCRIPTS_GIT_DATA_REHEARSAL_EVIDENCE_8211_PATHS=(
  "scripts/lib/bearer-curl.sh"
  "scripts/lib/betterstack-read-classify.sh"
  "scripts/lib/betterstack-sources.sh"
  "scripts/lib/git-data-rotate-stamp.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
# scripts/git-data-replication-signal-11704 — the suite copies the REAL libs
# into its scratch tree (the `for _lib` loop) and the SUT `source`s them at
# runtime; betterstack-query.sh + the SUT stay edge-declared per main's sibling
# disposition (the SUT's runtime contract).
AFFECTED_SCRIPTS_GIT_DATA_REPLICATION_SIGNAL_11704_PATHS=(
  "scripts/betterstack-query.sh"
  "scripts/followthroughs/git-data-replication-signal.sh"
  "scripts/lib/betterstack-read-classify.sh"
  "scripts/lib/betterstack-sources.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_TESTS_SCRIPTS_GIT_DATA_BIRTH_READINESS_GATE_PATHS=(
  "apps/web-platform/infra/cloud-init-git-data.yml"  # tests/scripts/test-git-data-birth-readiness-gate.sh:392
  "apps/web-platform/infra/git-data.tf"
  # real read; sed-extracts the canonical PATTERN at test-git-data-birth-readiness-gate.sh:2970;
  # exact-file spelling would reveal ~142 pairs anchored on a 71-commits/90d file — doubly refused
  "glob:.claude/hooks/*grep-q-pipe-guard.test.sh"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_TESTS_SCRIPTS_GIT_DATA_HOST_BIRTH_GATE_PATHS=(
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
  "tests/scripts/lib/gate-suite-harness.sh"
  "tests/scripts/lib/git-data-root-key-arm-gate.sh"
  "tests/scripts/lib/plan-gate-preamble.sh"
)
AFFECTED_TESTS_SCRIPTS_INNGEST_HOST_DARK_GATE_PATHS=(
  ".github/workflows/apply-web-platform-infra.yml"  # tests/scripts/test-inngest-host-dark-gate.sh:310
  "apps/web-platform/infra/inngest-bootstrap.sh"
  "glob:scripts/*cutover-inngest*.sh"  # real read; exact-file spelling would reveal 23 accept rows; anchor churn 31 commits/90d
  "scripts/lib/inngest-probe-row.sh"  # tests/scripts/test-inngest-host-dark-gate.sh:39
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_TESTS_SCRIPTS_LINT_RULE_IDS_PATHS=(
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
  "scripts/lint-rule-ids.py"
  "scripts/retired-rule-ids.txt"  # scripts/lib/test-affected-paths.sh:697
)
AFFECTED_TESTS_SCRIPTS_REGISTRY_PULL_PATH_HEALTH_PATHS=(
  "apps/web-platform/infra/cloud-init.yml"  # tests/scripts/test-registry-pull-path-health.sh:415
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
  "scripts/registry-restore-from-ghcr.sh"
  "scripts/zot-mirror-diagnosis.sh"
)
AFFECTED_TESTS_SCRIPTS_REGISTRY_REPLACE_PREFLIGHT_PATHS=(
  "apps/web-platform/infra/zot-image-oci-archive.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_TESTS_SCRIPTS_WEB_HOST_BIRTH_GATE_PATHS=(
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
  "tests/scripts/lib/plan-gate-preamble.sh"
)
AFFECTED_TESTS_SCRIPTS_ZOT_INVENTORY_ASSERT_MARKER_PATHS=(
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
  "scripts/zot-inventory.sh"
)
AFFECTED_PLUGINS_SOLEUR_SKILLS_COMMUNITY_TEST_GITHUB_COMMUNITY_TEST_SH_PATHS=(
  "plugins/soleur/test/test-helpers.sh"
  "scripts/lib/scratch-root.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_SKILLS_SKILL_SECURITY_SCAN_TEST_META_DIR_REAP_TEST_SH_PATHS=(
  ".claude/hooks/skill-security-scan-write.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_NET_ISSUE_FLOW_TEST_SH_PATHS=(
  ".claude/hooks/ship-net-issue-flow-gate.sh"
  "AGENTS.md"
  "AGENTS.rules.md"  # plugins/soleur/test/net-issue-flow.test.sh:171
  "scripts/_agents_md_sections.py"
  "scripts/lib/rule-metrics-constants.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
  "scripts/lint-rule-bodies.py"
  "scripts/retired-rule-ids.txt"
  "scripts/rule-metrics-aggregate.sh"  # plugins/soleur/test/net-issue-flow.test.sh:529
)
AFFECTED_PLUGINS_SOLEUR_TEST_NPM_PUBLISH_OIDC_TEST_SH_PATHS=(
  ".github/workflows/npm-publish.yml"
  "knowledge-base/engineering/operations/runbooks/npm-publish-trusted-publisher.md"
  "package.json"
  "packages/opencode-plugin/package.json"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_ZOT_HTTP_DEADLINES_REQUIRED_TEST_SH_PATHS=(
  "apps/web-platform/infra/cloud-init-registry.yml"  # plugins/soleur/test/zot-http-deadlines-required.test.sh:29
  "apps/web-platform/infra/zot-config-deadlines.test.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_SCRIPTS_RULES_LOADER_STAMP_PROBE_PATHS=(
  ".claude/hooks/session-rules-loader.sh"
  ".mcp.json"
  "AGENTS.rules.md"  # scripts/rules-loader-stamp-probe.test.sh:10
  "plugins/soleur/.claude-plugin/plugin.json"
  "plugins/soleur/.mcp.json"
  "scripts/lib/frontmatter-strip/strip.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_TESTS_SCRIPTS_LINT_RULE_BODIES_PATHS=(
  "scripts/_agents_md_sections.py"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
  "scripts/lint-rule-bodies.py"
)
AFFECTED_SCRIPTS_FOLLOWTHROUGHS_CCLA_REPRESENTATIVE_ICLA_7922_PATHS=(
  "apps/web-platform/scripts/cla-evidence/roster-entry-gate.ts"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_SCRIPTS_TMPFS_GUARD_PATHS=(
  "plugins/soleur/scripts/lib/tmp-classify.sh"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# scripts/followthroughs/parked-green-synthesis-11362 — the probe genuinely
# reads the distribution file it watches via $REPO_ROOT/$DIST_REL (head/awk on
# frontmatter), a var-built path no derivation channel reaches.
AFFECTED_SCRIPTS_FOLLOWTHROUGHS_PARKED_GREEN_SYNTHESIS_11362_PATHS=(
  "knowledge-base/marketing/distribution-content/2026-11-19-first-we-made-green-mean-something.md"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)
AFFECTED_PLUGINS_SOLEUR_TEST_CLOUDFLARE_PQC_GUARD_TEST_SH_PATHS=(
  "plugins/soleur/test/cloudflare-pqc-guard.test.sh"
  "apps/web-platform/infra/cloudflare-settings.tf"
  "apps/web-platform/infra/variables.tf"
  "apps/web-platform/infra/cloudflared.provenance.md"
  ".github/actions/"
  ".github/workflows/"
  "scripts/lib/test-affected-paths.sh"               # THIS FILE
)

# --- #11648 fast-tier demotions: declared scopes for the eight suites withdrawn from
# ALWAYS_ON_SUITES on the fresh 5-run merge_group medians (each > LOCAL_FAST_CAP_MS=10000;
# receipts/medians-11648.txt). Every array binds the suite to what it actually reads —
# self-only derivation would degrade to `unclassified`, which SELECTS fail-safe and would
# leak the heavy suite back into every local --affected run.

# scripts/test-all-group-affected (#11648 demotion, re-priced median 378,173 ms) — the
# TEST_GROUP=affected mutation suite: copies the runner and its affected-selection libs
# into a sandbox and splices fixture registrations between the lock and the epilogue.
# Real reads: the runner (TARGET + sandbox copy), the five libs below, and self.
# Part C's static census (#11939) also reads every non-test lib under scripts/lib/ and
# plugins/soleur/scripts/lib/session-state.sh to prove none re-exports TEST_GROUP, so a
# new export in any of them must select this suite: the glob row and the named
# session-state.sh row below declare that read.
# (knowledge-base/support/community/2026-10-26-digest.md is a synthetic --paths member,
# never read — argv-code citation recorded in the kb-consumers baseline if flagged.)
AFFECTED_SCRIPTS_TEST_ALL_GROUP_AFFECTED_PATHS=(
  "scripts/test-all.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/lib/test-relevance-paths.sh"
  "scripts/lib/affected-glob.sh"
  "scripts/lib/test-affected-derive-cache.sh"
  "scripts/lib/repo-write-boundary.sh"
  "scripts/lib/infra-triggers.sh"  # copied beside the runner (#14381)
  "plugins/soleur/scripts/lib/session-state.sh"
  "glob:scripts/lib/*.sh"
  "scripts/test-all-group-affected.test.sh"
)

# tests/scripts/lint-ratchet (#11648 demotion, re-priced median 24,431 ms) — unittest
# battery over the lint-ratchet tool: loads lint-ratchet.py by importlib, reads the
# pinned requirements, the captured ruff/eslint fixtures, the ruff.toml pin and the
# eslint test-dirs config it sha-pins. Its registration pins also read the real
# lefthook.yml (the ratchet blocks it asserts), both committed lint-ratchet baselines
# (test_the_committed_soleur_baselines_equal_the_rendered_empty_form reads them via
# REPO_ROOT / lr.SCOPES[name]["baseline"]), the runner (registration grep), and the
# repo-wide/eslint-test-dirs vitest arm files (all REPO_ROOT read_text() calls written
# as fragmented `REPO_ROOT / "a" / "b"` literals — real reads the audit's
# contiguous-path oracle cannot see, declared here for honesty). knowledge-base/
# strings in the fixture classes are temp-repo writes, never repo reads (kb-consumers
# baseline rows if flagged).
AFFECTED_TESTS_SCRIPTS_LINT_RATCHET_PATHS=(
  "plugins/soleur/scripts/lint-ratchet.py"
  "plugins/soleur/scripts/ruff-requirements.txt"
  "tests/scripts/fixtures/lint-ratchet/"
  "tests/scripts/_git_fixture_env.py"
  "tests/scripts/test_lint_ratchet.py"
  "ruff.toml"
  "lefthook.yml"
  "scripts/lint-ratchet-ruff.baseline.txt"
  "scripts/lint-ratchet-eslint-test-dirs.baseline.txt"
  "apps/web-platform/eslint.test-dirs.config.mjs"
  "apps/web-platform/test/repo-wide-suites.ts"
  "apps/web-platform/test/eslint-test-dirs-ratchet.test.ts"
  "plugins/soleur/skills/work/SKILL.md"
  "plugins/soleur/skills/review/SKILL.md"
  "scripts/test-all.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/check-deps-adapter-drift.test.sh (#11648 demotion, re-priced
# median 24,076 ms) — sources test-helpers.sh (which itself sources
# lib/git-fixture-env.sh and ../../../scripts/lib/scratch-root.sh — real reads
# through the helper) and drives the pencil-setup scripts (check_deps.sh + the
# adapter/save-gate/repl-surface mjs files, plus the pen-identity-tree.mjs
# fake engine the suite executes as node "$TREE") through env-mutated subshells; the dir
# edge covers all four subjects.
AFFECTED_PLUGINS_SOLEUR_TEST_CHECK_DEPS_ADAPTER_DRIFT_TEST_SH_PATHS=(
  "plugins/soleur/skills/pencil-setup/scripts/"
  "plugins/soleur/test/test-helpers.sh"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/scratch-root.sh"
  "plugins/soleur/test/check-deps-adapter-drift.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/token-drift-workflow-causes.test.sh (#11648 demotion, re-priced
# median 19,967 ms) — parses the scheduled-terraform-drift workflow, the token-drift
# detector, the doppler inventory and the read-tokens/sentry TF files, and greps a
# real heading in the inngest-provision-rehearsal runbook (REAL kb read — the runbooks
# dir edge covers it). The `./.github/actions/*` strings in its mutation tables are
# `uses:` payloads written into a YAML model, never file reads (accept rows if the
# ratchet flags them).
AFFECTED_PLUGINS_SOLEUR_TEST_TOKEN_DRIFT_WORKFLOW_CAUSES_TEST_SH_PATHS=(
  ".github/workflows/scheduled-terraform-drift.yml"
  "scripts/check-cloudflare-token-drift.sh"
  "scripts/lib/bearer-curl.sh"
  "apps/web-platform/infra/"
  "apps/web-platform/test/server/inngest/pruned-monitor-slugs.ts"
  "knowledge-base/engineering/operations/runbooks/"
  "plugins/soleur/test/token-drift-workflow-causes.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/lint-encryption-posture (#11648 demotion, re-priced median 11,413 ms) — the
# suite's live arm runs the SUT with --repo-sweep over the real tree: rglob of every
# file under apps/*/infra/ and top-level infra/, apps/**/*.tf, the committed ledger
# (+ its schema) and the plan-issue-templates reference — plus an os.walk that reads
# EVERY package.json in the tree (find_package_json_files, the Redis-dependency arm;
# it skips node_modules/.git/.next/.worktrees/.claude/.terraform/dist/build by name,
# so every top-level dir except .claude gets a dir-anchored glob:<dir>/**package.json
# row and the root file an exact entry). The ledger's disclosed_as citations are
# resolved against the real tree too, on every row since #8620 — currently
# docs/legal/privacy-policy.md and docs/legal/data-protection-disclosure.md, plus
# their published mirrors under plugins/soleur/docs/pages/legal/
# (check_disclosed_as_resolves). Since #13365 (R-PR3C-LEDGER-LUKS), non-IaC
# bind_mounted_onto LUKS rows also verify enforcement anchors in
# apps/web-platform/server/readiness.ts (ci-deploy.sh and cloud-init.yml are
# already covered by glob:apps/*/infra/**). Since #13767 (ADR-343), Layer A also
# scans all legal docs under docs/legal/** and plugins/soleur/docs/pages/legal/**
# (Guards 1a/1b), cross-checks providers[] against compliance-posture.md and
# expenses.md (Guard 2), and resolves connections[].enforced_at,
# asymmetric_primitives[].enforced_at, and app-layer-envelope evidence
# (byok.ts; Guard 3). Fixture trees are writes.
AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS=(
  "scripts/lint-encryption-posture.py"
  "scripts/lib/encryption_posture/"
  "scripts/lint-encryption-posture.test.sh"
  "scripts/encryption-posture-ledger.json"
  "scripts/encryption-posture-ledger.schema.json"
  "apps/web-platform/infra/"
  "apps/web-platform/server/readiness.ts"
  "apps/web-platform/server/byok.ts"
  "apps/cla-evidence/scripts/cla-archival-anchor.sh"
  "apps/cla-evidence/infra/"
  "infra/"
  "glob:apps/**.tf"
  "glob:apps/*/infra/**"
  "plugins/soleur/skills/plan/references/plan-issue-templates.md"
  "glob:docs/legal/**.md"
  "glob:plugins/soleur/docs/pages/legal/**.md"
  "knowledge-base/legal/compliance-posture.md"
  "knowledge-base/operations/expenses.md"
  ".github/actions/cf-tunnel-registry-bridge/action.yml"
  ".github/actions/cf-tunnel-ssh-bridge/action.yml"
  ".github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh"
  ".github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh"
  ".github/actions/cf-tunnel-ssh-bridge/teardown.sh"
  "scripts/lib/jump-dial.sh"
  "scripts/lib/jump-holder.sh"
  ".github/workflows/build-inngest-bootstrap-image.yml"
  ".github/workflows/build-inngest-config-bundle.yml"
  ".github/workflows/cla-evidence-timestamp.yml"
  ".github/workflows/git-data-cutover.yml"
  ".github/workflows/jump-dial-probe.yml"  # cited by the ledger's via-web-2 rehearsal row (#12867 J-b1)
  ".github/workflows/reusable-release.yml"
  "apps/cla-evidence/freetsa/cacert.pem"
  "apps/cla-evidence/freetsa/tsa.crt"
  "apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts"
  "apps/factory-orchestrator/worker/src/cf-runtime.ts"
  "apps/factory-orchestrator/worker/src/dispatch-sink.ts"
  "apps/factory-orchestrator/worker/src/index.ts"
  "apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts"
  "apps/factory-orchestrator/worker/src/supabase-run-repo.ts"
  "apps/factory-orchestrator/worker/src/workflow.ts"
  "apps/factory-orchestrator/contract/"  # cited by the factory-runner connection rows (#14326)
  "apps/factory-runner/"                 # host units, secrets-fetch, vector.toml, src/ cited by the ledger (#14326)
  "apps/web-platform/server/account-delete.ts"
  "apps/web-platform/server/factory-orchestrator-privacy.ts"
  "apps/web-platform/supabase/migrations/204_factory_orchestrator_state.sql"
  "apps/keyward/bin/keyward-admin.ts"
  "apps/keyward/host/internal/wire/roots.go"  # cited by the ledger row git-data host -> keyward (#13890)
  "apps/keyward/host/internal/wire/transport.go"  # same row
  "apps/keyward/worker/src/config.js"
  "apps/keyward/worker/src/crypto.js"
  "apps/keyward/worker/src/label-do.js"
  "apps/keyward/worker/src/telemetry.js"
  "apps/web-platform/app/api/inngest/route.ts"
  "apps/web-platform/lib/push-subscription.ts"
  "apps/web-platform/lib/supabase/client.ts"
  "apps/web-platform/lib/supabase/server.ts"
  "apps/web-platform/lib/supabase/service.ts"
  "apps/web-platform/lib/supabase/tenant.ts"
  "apps/web-platform/server/git-auth.ts"
  "apps/web-platform/server/git-data-replication.ts"
  "apps/web-platform/server/github-app.ts"
  "apps/web-platform/server/github/app-client.ts"
  "apps/web-platform/server/inngest-exec-receiver.ts"
  "apps/web-platform/server/inngest/exec-forward-client.ts"
  "apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts"
  "apps/web-platform/server/notifications.ts"
  "apps/web-platform/server/origin-tls.ts"
  "apps/web-platform/server/proxy-tls.ts"
  "apps/web-platform/server/session-proxy.ts"
  "apps/web-platform/test/seo-config-rules.test.ts"
  "scripts/inngest-host-state.sh"
  "scripts/tunnel-connector-census.sh"
  "scripts/zot-inventory.sh"
  "package.json"
  "glob:.agents/**package.json"
  "glob:.claude-plugin/**package.json"
  "glob:.codex/**package.json"
  "glob:.cursor-plugin/**package.json"
  "glob:.devin/**package.json"
  "glob:.github/**package.json"
  "glob:.grok/**package.json"
  "glob:LICENSES/**package.json"
  "glob:apps/**package.json"
  "glob:bin/**package.json"
  "glob:docs/**package.json"
  "glob:infra/**package.json"
  "glob:knowledge-base/**package.json"
  "glob:packages/**package.json"
  "glob:plugins/**package.json"
  "glob:scripts/**package.json"
  "glob:spike/**package.json"
  "glob:test/**package.json"
  "glob:tests/**package.json"
  "glob:todos/**package.json"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/gitleaks-merge-commit.test.sh (#11648 demotion, re-priced
# median 11,824 ms) — sources test-helpers.sh and lib/gitleaks-probe.sh, extracts
# --log-opts out of secret-scan.yml and scans fixture repos with .gitleaks.toml.
AFFECTED_PLUGINS_SOLEUR_TEST_GITLEAKS_MERGE_COMMIT_TEST_SH_PATHS=(
  ".github/workflows/secret-scan.yml"
  ".gitleaks.toml"
  "plugins/soleur/test/lib/gitleaks-probe.sh"
  "plugins/soleur/test/test-helpers.sh"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/scratch-root.sh"
  "plugins/soleur/test/gitleaks-merge-commit.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/lint-gh-argv-arg-live (#11648 demotion, re-priced median 13,435 ms) — the
# live-scanner census REQUIRES a declared edge for a -live registration. Its SUT
# (scripts/lint-gh-argv-arg.py) os.walks every **/*.sh in the tree plus
# .github/workflows/*.{yml,yaml} — the CTO-corrected shape is a dir-anchored
# glob:<top-dir>/**.sh per top-level dir (root-only `glob:*.sh` covers only dir-less
# diff lines and would under-select on every nested .sh) plus glob:*.sh for any
# future root-level script. A NEW top-level dir carrying .sh is uncovered until
# re-enumerated — the th6 exists-declared census in test-all-affected.test.sh bounds that.
AFFECTED_SCRIPTS_LINT_GH_ARGV_ARG_LIVE_PATHS=(
  "glob:.agents/**.sh"
  "glob:.claude/**.sh"
  "glob:.claude-plugin/**.sh"
  "glob:.codex/**.sh"
  "glob:.cursor-plugin/**.sh"
  "glob:.devin/**.sh"
  "glob:.github/**.sh"
  "glob:.grok/**.sh"
  "glob:LICENSES/**.sh"
  "glob:apps/**.sh"
  "glob:bin/**.sh"
  "glob:docs/**.sh"
  "glob:infra/**.sh"
  "glob:knowledge-base/**.sh"
  "glob:packages/**.sh"
  "glob:plugins/**.sh"
  "glob:scripts/**.sh"
  "glob:spike/**.sh"
  "glob:test/**.sh"
  "glob:tests/**.sh"
  "glob:todos/**.sh"
  "glob:*.sh"
  ".github/workflows/"
  "scripts/lint-gh-argv-arg.py"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/image-cve-public-claim-guard (#11556 demotion, re-priced median 11,494 ms) —
# #9826's repo-global tripwire left ALWAYS_ON_SUITES when the Lever-A 5-run re-price
# moved its row off the 1,223 ms floor. The honest read set IS the suite's own
# SURFACES list (scripts/image-cve-public-claim-guard.test.sh SURFACES=(), ~line 206):
# every public-copy surface the guard walks, verbatim. Directory rows use the
# trailing-slash dir-entry shape (the components/settings/*-toggle.tsx glob and the
# two named files under plugins/soleur/docs are subsumed by their parent dirs).
# The (auth)/(public)/(dashboard) rows carry parens — outside the registration-only
# classifier's closed charset, so this array can never anchor a `registration-only`
# diff. Runtime matching is unaffected (dir-prefix edges match parens literally).
AFFECTED_SCRIPTS_IMAGE_CVE_PUBLIC_CLAIM_GUARD_PATHS=(
  "plugins/soleur/docs/"
  "docs/legal/"
  "README.md"
  "apps/web-platform/app/page.tsx"
  "apps/web-platform/app/layout.tsx"
  "apps/web-platform/app/manifest.ts"
  "apps/web-platform/app/error.tsx"
  "apps/web-platform/app/global-error.tsx"
  "apps/web-platform/app/shared/"
  "apps/web-platform/public/offline.html"
  "apps/web-platform/app/(auth)/"
  "apps/web-platform/app/(public)/"
  "apps/web-platform/app/(dashboard)/"
  "apps/web-platform/components/"
  "apps/web-platform/lib/legal/disclosures.ts"
  "apps/web-platform/lib/messages/"
  "plugins/soleur/skills/"
  "plugins/soleur/agents/"
  "plugins/soleur/README.md"
  "plugins/soleur/.claude-plugin/plugin.json"
  "plugins/soleur/.claude-plugin/agents.manifest.json"
  ".claude-plugin/marketplace.json"
  "knowledge-base/marketing/"
  "scripts/image-cve-public-claim-guard.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
# ADR-343 §2 C5 whole-surface PQC public-claim & C1 merge-base anti-self-certification guard (#13779).
AFFECTED_SCRIPTS_PQC_PUBLIC_CLAIM_GUARD_PATHS=(
  "plugins/soleur/docs/"
  "docs/legal/"
  "README.md"
  "CONTRIBUTING.md"
  "apps/web-platform/README.md"
  "apps/web-platform/app/"
  "apps/web-platform/public/"
  "apps/web-platform/components/"
  "apps/web-platform/lib/legal/"
  "glob:apps/web-platform/lib/*-copy.ts"
  "apps/web-platform/lib/web-egress-disclosure.ts"
  "apps/web-platform/lib/messages/"
  "apps/web-platform/supabase/templates/"
  "glob:plugins/soleur/skills/*/SKILL.md"
  "plugins/soleur/agents/"
  "plugins/soleur/README.md"
  "plugins/soleur/cursor/INSTRUCTIONS.md"
  "plugins/soleur/devin/INSTRUCTIONS.md"
  "plugins/soleur/dsh/INSTRUCTIONS.md"
  "plugins/soleur/.claude-plugin/plugin.json"
  "plugins/soleur/.claude-plugin/agents.manifest.json"
  "plugins/soleur/.antigravity-plugin/plugin.json"
  "plugins/soleur/.codex-plugin/plugin.json"
  "plugins/soleur/.cursor-plugin/plugin.json"
  "plugins/soleur/.devin-plugin/plugin.json"
  "plugins/soleur/vibe/plugin.json"
  ".claude-plugin/marketplace.json"
  ".agents/plugins/marketplace.json"
  ".cursor-plugin/marketplace.json"
  "packages/opencode-plugin/package.json"
  "packages/opencode-plugin/README.md"
  "packages/dsh-plugin/package.json"
  "packages/dsh-plugin/README.md"
  "knowledge-base/marketing/"
  "knowledge-base/legal/public-security-claim-ledger.md"
  "scripts/encryption-posture-ledger.json"
  "scripts/lib/encryption_posture/"
  "scripts/pqc-public-claim-guard.test.sh"
  "scripts/lib/test-affected-paths.sh"
)
# CLA archival SHA-512 chain-anchor CLI & workflow wiring tests (#13779).
AFFECTED_APPS_CLA_EVIDENCE_SCRIPTS_CLA_ARCHIVAL_ANCHOR_TEST_SH_PATHS=(
  "apps/cla-evidence/scripts/cla-archival-anchor.sh"
  "apps/cla-evidence/scripts/cla-archival-anchor.test.sh"
  ".github/workflows/cla-evidence-timestamp.yml"
  "scripts/lib/test-affected-paths.sh"
)
# Keyward v2 hybrid Ed25519+ML-DSA-65 2027-06-30 deadline probe tests (#13779 / #14965).
AFFECTED_SCRIPTS_FOLLOWTHROUGHS_KEYWARD_MLDSA_TRIGGER_14965_PATHS=(
  "scripts/followthroughs/keyward-mldsa-trigger-14965.sh"
  "scripts/followthroughs/keyward-mldsa-trigger-14965.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/rename-guard (#13849 demotion, re-priced median 13,568 ms, >10s on 5/5 runs) —
# live rename-laundering gate still runs unconditionally on every PR in secret-scan.yml;
# locally this unit suite selects whenever the guard, parser, allowlist config, or test
# fixture harness changes.
AFFECTED_SCRIPTS_RENAME_GUARD_PATHS=(
  "scripts/rename-guard.test.sh"
  "apps/web-platform/scripts/rename-guard.sh"
  "apps/web-platform/scripts/parse-gitleaks-allowlists.mjs"
  ".gitleaks.toml"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)

# scripts/lint-gh-dedupe-shape — the suite `cp -r`s the whole real .github tree into a scratch repo and
# runs the linter over it (a planted-regression probe on each workflow), so EVERY .github file's state
# feeds the verdict; dir entry, not a per-workflow name list.
AFFECTED_SCRIPTS_LINT_GH_DEDUPE_SHAPE_PATHS=(
  ".github/"
  "scripts/lint-gh-dedupe-shape.py"
  "scripts/lint-gh-dedupe-shape.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)

# apps/web-platform/infra/inngest-luks-sole-copy — derivation cannot reach these: the suite sources the
# shared HCL lexer, yaml-parses the real infra-validation workflow for its pull_request.paths, and reads
# the runbook + postmerge skill bodies for the H1b/H2 read-back parity checks.
AFFECTED_APPS_WEB_PLATFORM_INFRA_INNGEST_LUKS_SOLE_COPY_PATHS=(
  ".github/workflows/infra-validation.yml"
  "knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md"
  "plugins/soleur/skills/postmerge/SKILL.md"
  "tests/scripts/lib/hcl-effective-text.sh"
  "apps/web-platform/infra/inngest-luks-sole-copy.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# apps/web-platform/infra/pr-stateless-plan-projection (#14331, Guard 1) — the suite runs the script pair and yaml-parses the
# workflow through $REPO_TOP variables, which neither argv nor the name stem reaches. Its census reads the code of every planned root.
AFFECTED_APPS_WEB_PLATFORM_INFRA_PR_STATELESS_PLAN_PROJECTION_PATHS=(
  ".github/workflows/infra-validation.yml"
  "apps/web-platform/infra/"
  "infra/github/"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/pr-stateless-plan.sh"
  "scripts/lib/pr-stateless-plan.jq"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)

# apps/web-platform/infra/host-kernel-marker (#13157, Guard 1) — every --role web case also runs the bastion emitter
# through a variable ($BKM), which neither argv nor the name stem reaches: an emitter edit must re-run the parity rows.
AFFECTED_APPS_WEB_PLATFORM_INFRA_HOST_KERNEL_MARKER_PATHS=(
  "apps/web-platform/infra/bastion-kernel-marker.sh"
  "apps/web-platform/infra/host-kernel-marker.sh"
  "apps/web-platform/infra/host-kernel-marker.test.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)

# apps/web-platform/infra/bastion-hostkey-proof-parity (#12867, PR B, Guard 2) — the suite reads git-data's
# cloud-init template and the bastion proof script through $DIR variables, which neither argv nor the name
# stem reaches: a git-data proof edit must re-run the parity rows (the two bodies are held byte-equal).
AFFECTED_APPS_WEB_PLATFORM_INFRA_BASTION_HOSTKEY_PROOF_PARITY_PATHS=(
  "apps/web-platform/infra/bastion-hostkey-proof-parity.test.sh"
  "apps/web-platform/infra/bastion-hostkey-proof.sh"
  "apps/web-platform/infra/cloud-init-git-data.yml"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)

# apps/web-platform/infra/bastion-hostkey-proof (#12867, PR B, Guard 1) — the name stem reaches the SUT; the
# committed `nft list` capture the good-path rows read is reached by nothing else.
AFFECTED_APPS_WEB_PLATFORM_INFRA_BASTION_HOSTKEY_PROOF_PATHS=(
  "apps/web-platform/infra/bastion-hostkey-proof.sh"
  "apps/web-platform/infra/bastion-hostkey-proof.test.sh"
  "apps/web-platform/infra/fixtures/bastion-hostkey-proof/"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)

# scripts/capture-bastion-host-key (#12867 J-a, T2) — one hop into bastion-ssh-host-key.test.sh, which reads the
# archived bastion plans (`git grep` for the published fingerprint) and the committed pin.
AFFECTED_SCRIPTS_CAPTURE_BASTION_HOST_KEY_PATHS=(
  "apps/web-platform/infra/bastion-ssh-host-key.test.sh"
  "apps/web-platform/infra/bastion-ssh-host-key.pub"
  "knowledge-base/project/plans/archive/"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)

# tests/scripts/jump-holder-gate (#12867 J-a, #10582 G1b PR-C) — reads bastion-host.md and ci-ssh-key-rotation.md as text.
AFFECTED_TESTS_SCRIPTS_JUMP_HOLDER_GATE_PATHS=(
  "knowledge-base/engineering/operations/runbooks/bastion-host.md"
  "knowledge-base/engineering/operations/runbooks/ci-ssh-key-rotation.md"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)



# scripts/host-tcp-exposure (#12008): reads every Terraform file in the infra directory as TEXT (no host, no
# network); a change to any of them can move the declared-design verdict, which the argv self-edge and the
# name-stem convention cannot reach.
AFFECTED_SCRIPTS_HOST_TCP_EXPOSURE_PATHS=(
  "scripts/host-tcp-exposure.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "glob:apps/web-platform/infra/**.tf"
)
# scripts/host-kernel-cadence-12008 (#12008): its hygiene section reads the cadence runbook, the exposure suite and
# the server name values in the infra Terraform, and its contract case reads the reader's role table and column
# header; its bastion tie case (#13113) reads the exposure suite's census exemption; the probe itself is
# reached by the name-stem convention.
AFFECTED_SCRIPTS_HOST_KERNEL_CADENCE_12008_PATHS=(
  "scripts/followthroughs/host-kernel-cadence-12008.sh"
  "plugins/soleur/skills/cve-exposure/scripts/host-state.sh"
  "plugins/soleur/skills/cve-exposure/test/host-state.test.sh"
  "scripts/betterstack-query.sh"
  "scripts/lib/betterstack-read-classify.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/followthroughs/host-kernel-cadence-12008.test.sh"
  "scripts/host-tcp-exposure.test.sh"
  "knowledge-base/engineering/operations/runbooks/host-kernel-patch-cadence.md"
  "glob:apps/web-platform/infra/**.tf"
)

# tests/scripts/relay-inngest-write-token-12158 (#12158 D2-2, #14331) — the suite pins and runs the
# standing write relay beside the root it serves, at a path no name-stem convention reaches from
# tests/scripts/. Its check-ignore row resolves names in the relay's own directory (gitignored, never
# tracked), so .gitignore is an edge.
AFFECTED_TESTS_SCRIPTS_RELAY_INNGEST_WRITE_TOKEN_12158_PATHS=(
  ".gitignore"
  ".github/workflows/cutover-inngest.yml"
  "apps/web-platform/infra/inngest-arm-write-token.tf"
  "apps/web-platform/infra/scripts/relay-inngest-write-token.sh"
  "plugins/soleur/scripts/lib/operator-script.sh"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "plugins/soleur/skills/operator-bootstrap/template.sh"
  "scripts/cutover-inngest.sh"
  "tests/scripts/test-relay-inngest-write-token-12158.sh"
  "scripts/lib/test-affected-paths.sh"  # THIS FILE
)

# tests/scripts/cf-account-migration-scope — the deploy-channel narrow-load check (12) of #9294, which outlived the
# #12931 migration machinery (Phase 5 cleanup). It walks every workflow and action under .github/ and runs the
# infra-credentials load body, so its edge is the whole .github YAML tree (#13303 tracks the rename).
AFFECTED_TESTS_SCRIPTS_CF_ACCOUNT_MIGRATION_SCOPE_PATHS=(
  ".github/"  # real read: the analyzer walks every workflow and action.yml, and A12-token reads every file under .github
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-cf-account-migration-scope.sh"
)
# tests/scripts/web-platform-plan-time-data — no data "http"/"external" and no .tf.json in the web-platform root or its
# modules (#13300 review, CTO ruling R1). It scans every *.tf at the root and under modules/**, so its edge is the root.
AFFECTED_TESTS_SCRIPTS_WEB_PLATFORM_PLAN_TIME_DATA_PATHS=(
  "apps/web-platform/infra/"  # real read: every root and modules/** .tf file, and any .tf.json there
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-web-platform-plan-time-data.sh"
)
# tests/scripts/cf-old-login-token-remint-bootstrap — the #12931 Phase 5 token-slice bootstrap suite, which finds
# bootstrap.sh by glob (CTO ruling F11); the glob also matches the spec directory after archive-kb moves it.
AFFECTED_TESTS_SCRIPTS_CF_OLD_LOGIN_TOKEN_REMINT_BOOTSTRAP_PATHS=(
  "glob:knowledge-base/project/specs/*feat-one-shot-12931-phase5-token-remint/bootstrap.sh"  # real read: the script under test
  "plugins/soleur/scripts/lib/operator-script.sh"
  "plugins/soleur/hooks/operator-stage-approval.sh"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "plugins/soleur/scripts/cloudflare-readonly.sh"  # real read: its first-line message format and subcommand names
  "apps/web-platform/infra/doppler-config-inventory.txt"  # real read: the D2 census floor (B load_targets; S INV_CFGS)
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-cf-old-login-token-remint-bootstrap.sh"
)
# tests/scripts/bastion-logs-bootstrap — the #13157 bastion Logs-source bootstrap suite, which finds bootstrap.sh by
# glob; the glob also matches the spec directory after archive-kb moves it.
AFFECTED_TESTS_SCRIPTS_BASTION_LOGS_BOOTSTRAP_PATHS=(
  "glob:knowledge-base/project/specs/*feat-one-shot-13157-bastion-kernel-marker/bootstrap.sh"  # real read: the script under test
  "plugins/soleur/scripts/lib/operator-script.sh"
  "plugins/soleur/hooks/operator-stage-approval.sh"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/betterstack-read-classify.sh"  # real read: copied into the fixture repo
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-bastion-logs-bootstrap.sh"
)
# tests/scripts/cf-old-login-token-remint-browser — the #12931 Phase 5 dashboard browser bodies and sink beside
# that bootstrap (CTO ruling D1), found by glob; the glob also matches the spec directory after archive-kb.
AFFECTED_TESTS_SCRIPTS_CF_OLD_LOGIN_TOKEN_REMINT_BROWSER_PATHS=(
  "glob:knowledge-base/project/specs/*feat-one-shot-12931-phase5-token-remint/p5-*"  # real read: the bodies, the sink, the sha256 manifest
  "knowledge-base/engineering/operations/runbooks/cloudflare-old-login-token-remint.md"  # real read: its `<file> sha256=` citations and section 6 mint holds
  "glob:knowledge-base/project/specs/*feat-one-shot-12931-phase5-token-remint/bootstrap.sh"  # real read: its # P5-MANIFEST pins
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-cf-old-login-token-remint-browser.sh"
)
# tests/scripts/cf-account-migration-runbook — runbook-content assertions for #12931 (CTO rulings D4, D5).
AFFECTED_TESTS_SCRIPTS_CF_ACCOUNT_MIGRATION_RUNBOOK_PATHS=(
  "knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md"  # real read: the runbook text
  "plugins/soleur/skills/cf-token-scope/scripts/cf-token-scope.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/test-cf-account-migration-runbook.sh"
)

# Declared because d4_row reads sibling files by a `sed` argument, which derives no edge: an edit to the
# zone or account constant there must select the row that checks it (#13300 fix round).
AFFECTED_TESTS_SCRIPTS_CF_LB_OVERLAY_GATE_PATHS=(
  ".github/workflows/cf-lb-overlay.yml"
  "apps/web-platform/infra/cloudflare-lb.tf"
  "apps/web-platform/infra/variables.tf"
  "plugins/soleur/skills/cf-token-scope/scripts/cf-token-scope.sh"
  "scripts/followthroughs/ga-lb-pool-soak-6027.sh"
  "scripts/lib/test-affected-paths.sh"
  "tests/scripts/lib/cf-lb-overlay-gate.sh"
  "tests/scripts/lib/plan-gate-preamble.sh"
  "tests/scripts/lib/tf-redact-random-ids.sh"
  "tests/scripts/test-cf-lb-overlay-gate.sh"
)

# plugins/soleur/test/seat-liveness.test.sh (#12524) — carries "liveness" in its label, so the
# live-scanner census requires an explicit declared edge set covering its SUTs and helpers.
AFFECTED_PLUGINS_SOLEUR_TEST_SEAT_LIVENESS_TEST_SH_PATHS=(
  "plugins/soleur/scripts/seat-liveness.sh"
  "plugins/soleur/scripts/run-health-emit.sh"
  "plugins/soleur/test/seat-liveness.test.sh"
  "plugins/soleur/test/test-helpers.sh"
  "plugins/soleur/test/lib/git-fixture-env.sh"
  "scripts/lib/scratch-root.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/shellcheck-polite.test.sh (#13636) — T14/T15 exercise scripts/lint-workflows.sh
# and verify call-site wiring across all 7 routed callers (5 outside plugins/soleur/), which 3-level
# $REPO_ROOT derivation cannot resolve automatically.
AFFECTED_PLUGINS_SOLEUR_TEST_SHELLCHECK_POLITE_TEST_SH_PATHS=(
  "plugins/soleur/scripts/lib/shellcheck-polite.sh"
  "plugins/soleur/test/shellcheck-polite.test.sh"
  "scripts/lint-workflows.sh"
  "plugins/soleur/skills/verification-scaffold/test/manifest.test.sh"
  "apps/web-platform/infra/inngest-key-rotate-workflow.test.sh"
  "apps/web-platform/infra/inngest-link-flip-workflow.test.sh"
  "apps/web-platform/infra/inngest-nic-wait.test.sh"
  "apps/web-platform/infra/key-rotate-workflow.test.sh"
  "plugins/soleur/test/pr-overlap-preflight.test.sh"
  "scripts/lib/test-affected-paths.sh"
)

# apps/keyward/infra/main.test.sh --guard3-only (#13620, ADR-341) — its `find .` runs inside
# `cd "$1"` on a sandbox copy, so the scan is scoped to the keyward root it copies: every file
# under infra/ (except .terraform) and every file under worker/src/, uploaded or not (Guard 3
# rejects what the root would not upload, so a non-.js file there must select this suite).
AFFECTED_APPS_KEYWARD_INFRA_MAIN_GUARD3_PATHS=(
  "apps/keyward/infra/"
  "apps/keyward/worker/src/"
  "scripts/lib/test-affected-paths.sh"
)

# apps/keyward/worker (#13799) — bun test over apps/keyward/worker/ reads files outside its own directory as
# data: account-census.test.js scans the keyward Terraform, every apps/keyward/bin surface and the deploy
# watcher; infra-parity.test.js reads the keyward Terraform, web-platform's keyward Doppler secret and uptime
# monitor, and imports keyward-admin.ts's STATE_* constants; admin-cli.test.js imports keyward-admin.ts.
AFFECTED_APPS_KEYWARD_WORKER_PATHS=(
  "glob:apps/keyward/infra/*.tf"
  "apps/keyward/bin/"
  "apps/web-platform/infra/uptime-alerts.tf"
  "apps/web-platform/infra/keyward-account.tf"
  "apps/web-platform/server/inngest/functions/cron-keyward-deploy-watch.ts"
  "scripts/lib/test-affected-paths.sh"
)

# apps/keyward/host (#13762) — test.sh runs go vet/test over the whole Go module, and the Go tests read the
# keyward Worker as data: canonical parity against apps/keyward/worker/src/crypto.js and the
# canonical.json fixture, the policy.js oracle through bun, ORIGIN from config.js, label-do.js's reasons; the bun oracle also reads the worker's package.json and bunfig.toml.
AFFECTED_APPS_KEYWARD_HOST_PATHS=(
  "apps/keyward/host/"
  "apps/keyward/worker/src/"
  "apps/keyward/worker/package.json"
  "apps/keyward/worker/bunfig.toml"
  "apps/keyward/worker/test/fixtures/canonical.json"
  "scripts/lib/test-affected-paths.sh"
)

# apps/keyward/host/build.test.sh (#13762) — copies the whole host module and builds it with build.sh, and
# drives test.sh's tool gates, so any file under apps/keyward/host/ can move it (the stem edge reaches
# build.sh alone).
AFFECTED_APPS_KEYWARD_HOST_BUILD_TEST_SH_PATHS=(
  "apps/keyward/host/"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/test/pqc-provider-probe.test.sh (#13768 / ADR-343) — exercises
# scripts/probe-pqc-compliance.sh, scripts/lib/pqc_probe/{tls_probe.go,evaluate.py},
# and .github/workflows/scheduled-terraform-drift.yml job pqc-provider-probe.
AFFECTED_PLUGINS_SOLEUR_TEST_PQC_PROVIDER_PROBE_TEST_SH_PATHS=(
  "plugins/soleur/test/pqc-provider-probe.test.sh"
  "scripts/probe-pqc-compliance.sh"
  "scripts/lib/pqc_probe/"
  "scripts/encryption-posture-ledger.json"
  "scripts/encryption-posture-ledger.schema.json"
  ".github/workflows/scheduled-terraform-drift.yml"
  "scripts/lib/test-affected-paths.sh"
)

# actions/cf-tunnel-ssh-bridge/bridge-run-bodies (#13764) — parses action.yml, runs write-ssh-config.sh,
# write-known-hosts.sh, teardown.sh, jump-dial.sh, doppler-read.sh, reads web-1 IP from variables.tf,
# checks hcloud_server.web in server.tf (C1), and pins the bastion-host.md runbook pointer emitted by
# jump_hostkey_mismatch.
AFFECTED_ACTIONS_CF_TUNNEL_SSH_BRIDGE_BRIDGE_RUN_BODIES_PATHS=(
  ".github/actions/cf-tunnel-ssh-bridge/"
  "apps/web-platform/infra/server.tf"
  "apps/web-platform/infra/variables.tf"
  "knowledge-base/engineering/operations/runbooks/bastion-host.md"
  "scripts/lib/doppler-read.sh"
  "scripts/lib/jump-dial.sh"
  "scripts/lib/test-affected-paths.sh"
)

# apps/factory-orchestrator/worker (#14038, ADR-344 Gate 1 spike): zero-dep Bun contract
# harness covering Workflows waitForEvent/sendEvent, MainGuardDO (EU), MergeService,
# Queues (EU) + R2 (EU) compounding/redaction, and worst-case 3-retry metered COGS.
AFFECTED_APPS_FACTORY_ORCHESTRATOR_WORKER_PATHS=(
  "apps/factory-orchestrator/"
  "scripts/lib/test-affected-paths.sh"
)

# apps/factory-runner (#14326, ADR-352): bun test over the runner imports the shared wire contract in
# apps/factory-orchestrator/contract/ and reads its golden vectors; config.test.ts reads host/bootstrap.sh and
# host/secrets-fetch.sh as data (inside apps/factory-runner/ already); test/worker-runner.integration.test.ts
# imports the Worker's own dispatch, reconcile, purge and callback code from apps/factory-orchestrator/worker/src/
# and drives it against an in-process runner, so a Worker source change re-runs this suite too.
AFFECTED_APPS_FACTORY_RUNNER_PATHS=(
  "apps/factory-runner/"
  "apps/factory-orchestrator/contract/"
  "apps/factory-orchestrator/worker/src/"
  "scripts/lib/test-affected-paths.sh"
)

# apps/factory-runner/host/host.test.sh (#14326) — reads every unit, script and config under host/ as data,
# plus apps/web-platform/Dockerfile (the "NET web-platform Dockerfile base is the same family" row).
AFFECTED_APPS_FACTORY_RUNNER_HOST_HOST_TEST_SH_PATHS=(
  "apps/factory-runner/host/"
  "apps/web-platform/Dockerfile"
  "scripts/lib/test-affected-paths.sh"
)

# apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh (#14326) — drives every runner wrapper script
# under infra/scripts/ with stubbed doppler/curl/terraform, and reads runner-expected-sets.json, the runner .tf
# files and runner-cloud-init.yml as data.
AFFECTED_APPS_FACTORY_ORCHESTRATOR_INFRA_SCRIPTS_RUNNER_SCRIPTS_TEST_SH_PATHS=(
  "apps/factory-orchestrator/infra/"
  "glob:apps/web-platform/infra/*.tf"  # runner-scripts.test.sh reads every one (F23: the heartbeat name is declared once, #14504)
  "apps/web-platform/infra/arm-heartbeats.sh"  # runner-scripts.test.sh runs it (F23 arm check, #14504)
  ".github/actions/infra-credentials/action.yml"  # runner-scripts.test.sh compares the DOPPLER_TOKEN_TF stand-in with it (#14460)
  "scripts/lib/test-affected-paths.sh"
)

# apps/factory-runner/node24 (#14326) — node-runtime.test.sh runs the runner, its tests' Node leg and the
# contract inside the pinned node:24 image; it takes the image digest from apps/web-platform/Dockerfile and its
# docker mount arguments from host/factory-runner.service.
AFFECTED_APPS_FACTORY_RUNNER_NODE24_PATHS=(
  "apps/factory-runner/"
  "apps/factory-orchestrator/contract/"
  "apps/web-platform/Dockerfile"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/lint-subprocessors-parity-{unit,live} (Wave 3A-1, #4350): bounded 6-file closure
# (compliance-posture.md, canonical + mirror sub-processors.md, linter + unit suite, and
# shared encryption_posture provider-table helpers). Edge-selected per ADR-262 / #12348 E5.
AFFECTED_SCRIPTS_LINT_SUBPROCESSORS_PARITY_UNIT_PATHS=(
  "scripts/lint-subprocessors-parity.py"
  "scripts/lint-subprocessors-parity.test.sh"
  "scripts/lib/encryption_posture/"
  "knowledge-base/legal/compliance-posture.md"
  "docs/legal/sub-processors.md"
  "plugins/soleur/docs/pages/legal/sub-processors.md"
  "scripts/lib/test-affected-paths.sh"
)

AFFECTED_SCRIPTS_LINT_SUBPROCESSORS_PARITY_LIVE_PATHS=(
  "scripts/lint-subprocessors-parity.py"
  "scripts/lib/encryption_posture/"
  "knowledge-base/legal/compliance-posture.md"
  "docs/legal/sub-processors.md"
  "plugins/soleur/docs/pages/legal/sub-processors.md"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/bootstrap-customer-github-app (Wave 3B PR 1 & #14422, ADR-350): reads and asserts the
# committed customer manifest, DPA register guard, and Gate-A binding records alongside the bootstrap script and test.
AFFECTED_SCRIPTS_BOOTSTRAP_CUSTOMER_GITHUB_APP_PATHS=(
  "scripts/bootstrap-customer-github-app.sh"
  "scripts/bootstrap-customer-github-app.test.sh"
  "scripts/customer-dpa-register-guard.sh"
  "scripts/lib/bearer-curl.sh"
  "apps/web-platform/infra/github-app-customer-manifest.json"
  "apps/web-platform/server/github/customer-bindings.ts"
  "apps/web-platform/server/github/gate-a-binding-records.json"
  "knowledge-base/legal/customer-dpa-register.md"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/restrict-ops-github-app (#14428, ADR-350): Tier-B ops App visibility restriction,
# external-install prune, and OAuth decoupling posture gate.
AFFECTED_SCRIPTS_RESTRICT_OPS_GITHUB_APP_PATHS=(
  "scripts/restrict-ops-github-app.sh"
  "scripts/restrict-ops-github-app.test.sh"
  "scripts/lib/bearer-curl.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/ops-github-app-webhook-align (#14427, ADR-350): Tier-B ops App webhook-secret
# alignment parity (bc_curl, canonical origin pinning, bounded 401 retry, strict ops partition).
AFFECTED_SCRIPTS_OPS_GITHUB_APP_WEBHOOK_ALIGN_PATHS=(
  "scripts/ops-github-app-webhook-align.sh"
  "scripts/ops-github-app-webhook-align.test.sh"
  "scripts/lib/bearer-curl.sh"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/customer-dpa-register-guard-{unit,live} (#14422, ADR-350): Gate-A Customer DPA register
# parity guard over knowledge-base/legal/customer-dpa-register.md and gate-a-binding-records.json.
AFFECTED_SCRIPTS_CUSTOMER_DPA_REGISTER_GUARD_UNIT_PATHS=(
  "scripts/customer-dpa-register-guard.sh"
  "scripts/customer-dpa-register-guard.test.sh"
  "knowledge-base/legal/customer-dpa-register.md"
  "apps/web-platform/server/github/gate-a-binding-records.json"
  "scripts/lib/test-affected-paths.sh"
)

AFFECTED_SCRIPTS_CUSTOMER_DPA_REGISTER_GUARD_LIVE_PATHS=(
  "scripts/customer-dpa-register-guard.sh"
  "knowledge-base/legal/customer-dpa-register.md"
  "apps/web-platform/server/github/gate-a-binding-records.json"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/decompose-check-latency-14041 (#14041, epic #11556): re-run when its script,
# test suite, or the required-checks / wallclock-bounds SSOT tables change.
AFFECTED_SCRIPTS_DECOMPOSE_CHECK_LATENCY_14041_PATHS=(
  "scripts/decompose-check-latency-14041.sh"
  "scripts/decompose-check-latency-14041.test.sh"
  "scripts/required-checks.txt"
  "scripts/required-check-wallclock-bounds.tsv"
  "scripts/lib/test-affected-paths.sh"
)

# scripts/sentry-events-dataset-pins (#14247) — the static suite's verdict is a fixed
# multi-file constructor census, so neither its self-edge nor a single name-stem edge can
# reach the callers whose organization /events/ URLs it pins. Keep this list aligned with
# the manifest in scripts/sentry-events-dataset-pins.test.sh.
AFFECTED_SCRIPTS_SENTRY_EVENTS_DATASET_PINS_PATHS=(
  "scripts/sentry-events-dataset-pins.test.sh"
  "scripts/lib/sentry-events-dataset-scan.py"
  "apps/web-platform/infra/scripts/fresh-host-boot-trail.sh"
  "scripts/sentry-issue.sh"
  "scripts/rotate-sentry-actions-ro-token.sh"
  "scripts/followthroughs/ac10-workspace-reconcile-sentry-4246.sh"
  "scripts/followthroughs/ac8-founder-ambiguous-soak-5673.sh"
  "scripts/followthroughs/accounted-beacon-live-6462.sh"
  "scripts/followthroughs/anthropic-admin-key-6297.sh"
  "scripts/followthroughs/claude-5-6-watch-14844.sh"
  "scripts/followthroughs/cron-machinery-soak-9272.sh"
  "scripts/followthroughs/discord-blog-webhook-fallback.sh"
  "scripts/followthroughs/egress-enforce-probe-11361.sh"
  "scripts/followthroughs/git-data-rehearsal-evidence.sh"
  "scripts/followthroughs/kb-semantic-oom-soak-13311.sh"
  "scripts/followthroughs/phase3-ga-soak-5274.sh"
  "scripts/followthroughs/readonly-shell-token-12668.sh"
  "scripts/followthroughs/reconcile-ff-only-sentry-4977.sh"
  "scripts/followthroughs/workspaces-luks-soak-6604.sh"
  "scripts/followthroughs/zot-soak-6122.sh"
  "scripts/followthroughs/cwv-field-rum-9178.sh"
  "scripts/followthroughs/dashboard-cold-tiers-8978.sh"
  "scripts/followthroughs/dispatch-recovery-sweeper-11211.sh"
  "tests/scripts/lib/bastion-host-replace-gate.sh"
  "scripts/lib/test-affected-paths.sh"
)

# plugins/soleur/skills/review/test/seat-guard-live-evidence.test.sh (#14415):
# scoped to the direct-export evidence filter, its test, and the strict run-health writer.
AFFECTED_PLUGINS_SOLEUR_SKILLS_REVIEW_TEST_SEAT_GUARD_LIVE_EVIDENCE_TEST_SH_PATHS=(
  "plugins/soleur/skills/review/scripts/seat-guard-live-evidence.sh"
  "plugins/soleur/skills/review/test/seat-guard-live-evidence.test.sh"
  "plugins/soleur/scripts/run-health-emit.sh"
  "plugins/soleur/skills/one-shot/references/run-health-schema.md"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-command-manifest.sh (Ref #14081, Vehicle 4 management failover prerequisite)
AFFECTED_TESTS_SCRIPTS_COMMAND_MANIFEST_PATHS=(
  "scripts/lib/command-manifest.py"
  "tests/scripts/fixtures/command-manifest-vectors.json"
  "tests/scripts/test-command-manifest.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-web1-mgmt-failover-gate.sh (Ref #14081, Vehicle 4 management failover prerequisite)
AFFECTED_TESTS_SCRIPTS_WEB1_MGMT_FAILOVER_GATE_PATHS=(
  "tests/scripts/lib/web1-mgmt-failover-gate.sh"
  "tests/scripts/lib/plan-gate-preamble.sh"
  "scripts/lib/tunnel-config-read.sh"
  "scripts/tunnel-connector-census.sh"
  "apps/web-platform/infra/tunnel-connector-holders.lock"
  "apps/web-platform/infra/bastion.tf"
  "apps/web-platform/infra/variables.tf"
  "apps/web-platform/infra/zot-registry.tf"
  "apps/web-platform/infra/tunnel.tf"
  "tests/scripts/test-web1-mgmt-failover-gate.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-web1-mgmt-failover-workflow.sh (Ref #14081, Vehicle 4 management failover prerequisite)
AFFECTED_TESTS_SCRIPTS_WEB1_MGMT_FAILOVER_WORKFLOW_PATHS=(
  ".github/workflows/web1-mgmt-failover.yml"
  "scripts/lib/command-manifest.py"
  "tests/scripts/lib/web1-mgmt-failover-gate.sh"
  "tests/scripts/test-web1-mgmt-failover-workflow.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-web1-g2-restore-evidence-gate.sh (Ref #14081, Gate G2 pre-replacement restore drill verifier)
AFFECTED_TESTS_SCRIPTS_WEB1_G2_RESTORE_EVIDENCE_GATE_PATHS=(
  "tests/scripts/lib/web1-g2-restore-evidence-gate.sh"
  "tests/scripts/test-web1-g2-restore-evidence-gate.sh"
  "knowledge-base/engineering/operations/runbooks/web1-g2-personal-data-restore-drill.md"
  "knowledge-base/legal/"
  "scripts/check-tom4-rls-posture.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-web1-hostkey-gate.sh (Ref #14081, Vehicle 5 host-key automation & containment prerequisite)
AFFECTED_TESTS_SCRIPTS_WEB1_HOSTKEY_GATE_PATHS=(
  "tests/scripts/lib/web1-hostkey-gate.sh"
  "scripts/lib/command-manifest.py"
  ".github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh"
  "apps/web-platform/infra/"
  "tests/scripts/test-web1-hostkey-gate.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-web1-hostkey-workflow.sh (Ref #14081, Vehicle 5 host-key automation & containment prerequisite)
AFFECTED_TESTS_SCRIPTS_WEB1_HOSTKEY_WORKFLOW_PATHS=(
  ".github/workflows/web1-hostkey-capture.yml"
  "scripts/lib/command-manifest.py"
  "tests/scripts/lib/web1-hostkey-gate.sh"
  "tests/scripts/test-web1-hostkey-workflow.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-web1-quiesce-gate.sh (Ref #14081, Vehicle 2 quiescence & observability prerequisite)
AFFECTED_TESTS_SCRIPTS_WEB1_QUIESCE_GATE_PATHS=(
  "tests/scripts/lib/web1-quiesce-gate.sh"
  "tests/scripts/lib/web-host-replace-gate.sh"
  ".github/workflows/web1-host-quiesce.yml"
  "scripts/lib/command-manifest.py"
  "tests/scripts/test-web1-quiesce-gate.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-web-worktree-flush-workflow.sh (#12870, ADR-358: the unflushed count's workflow and status script)
AFFECTED_TESTS_SCRIPTS_WEB_WORKTREE_FLUSH_WORKFLOW_PATHS=(
  "knowledge-base/engineering/architecture/decisions/ADR-358-unsaved-work-snapshots-in-git-data.md"
  "glob:knowledge-base/engineering/architecture/decisions/*ADR-027-process-local-state-for-runners.md"  # names-as-data mention, one hop away in ci-deploy.sh
  ".github/workflows/web-worktree-flush.yml"
  "scripts/worktree-flush-status.sh"
  "scripts/lib/flush-count-render.sh"
  "apps/web-platform/infra/ci-deploy.sh"
  "tests/scripts/test-web-worktree-flush-workflow.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-web1-host-quiesce-workflow.sh (Ref #14081, Vehicle 2 quiescence workflow prerequisite)
AFFECTED_TESTS_SCRIPTS_WEB1_HOST_QUIESCE_WORKFLOW_PATHS=(
  ".github/workflows/web1-host-quiesce.yml"
  "scripts/lib/command-manifest.py"
  "tests/scripts/lib/web1-quiesce-gate.sh"
  "tests/scripts/test-web1-host-quiesce-workflow.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-web1-ac2-wire-proof.sh (Ref #14081, AC2 Layer 1 loopback hcloud wire-capture proof)
AFFECTED_TESTS_SCRIPTS_WEB1_AC2_WIRE_PROOF_PATHS=(
  "scripts/web1-ac2-hcloud-wire-proof.py"
  "apps/web-platform/infra/.terraform.lock.hcl"
  "apps/web-platform/infra/workspaces-luks.tf"
  "tests/scripts/lib/web-host-replace-gate.sh"
  "tests/scripts/test-web1-ac2-wire-proof.sh"
  "tests/scripts/live-web1-ac2-wire-proof.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-web1-host-replace-workflow.sh (Ref #14081, Gate G4 PR-2 replacement workflow prerequisite)
AFFECTED_TESTS_SCRIPTS_WEB1_HOST_REPLACE_WORKFLOW_PATHS=(
  ".github/workflows/web1-host-replace.yml"
  "scripts/lib/command-manifest.py"
  "tests/scripts/lib/plan-gate-preamble.sh"
  "tests/scripts/lib/web-host-replace-gate.sh"
  "tests/scripts/lib/web-host-birth-gate.sh"
  "tests/scripts/lib/web1-quiesce-gate.sh"
  "tests/scripts/test-web1-host-replace-workflow.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-web1-luks-rehearsal-plan-shape.sh (Ref #14081, Gate G1 Layer 2 plan-shape & parity gate)
AFFECTED_TESTS_SCRIPTS_WEB1_LUKS_REHEARSAL_PLAN_SHAPE_PATHS=(
  "scripts/web1-luks-rehearsal-plan-shape.sh"
  "tests/scripts/lib/web1-luks-rehearsal-gate.sh"
  "tests/scripts/test-web1-luks-rehearsal-plan-shape.sh"
  "infra/web1-luks-rehearsal/"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-web1-luks-rehearsal-workflow.sh (Ref #14081, Gate G1 Layer 2 AP-024 rehearsal workflow)
AFFECTED_TESTS_SCRIPTS_WEB1_LUKS_REHEARSAL_WORKFLOW_PATHS=(
  ".github/workflows/web1-luks-rehearsal.yml"
  "scripts/web1-luks-rehearsal-plan-shape.sh"
  "infra/web1-luks-rehearsal/"
  "tests/scripts/test-web1-luks-rehearsal-workflow.sh"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh (Ref #9844, #9859, #14941 plan-shape & evidence gate)
AFFECTED_TESTS_SCRIPTS_STAGE0_CPX32_CONFORMANCE_PLAN_SHAPE_PATHS=(
  "scripts/stage0-cpx32-conformance-plan-shape.sh"
  "tests/scripts/lib/stage0-cpx32-conformance-gate.sh"
  "tests/scripts/test-stage0-cpx32-conformance-plan-shape.sh"
  "infra/stage0-cpx32-conformance/"
  "scripts/lib/test-affected-paths.sh"
)

# tests/scripts/test-stage0-cpx32-conformance-workflow.sh (Ref #9844, #9859, #14941 AP-024 conformance workflow)
AFFECTED_TESTS_SCRIPTS_STAGE0_CPX32_CONFORMANCE_WORKFLOW_PATHS=(
  ".github/workflows/stage0-cpx32-conformance.yml"
  "scripts/stage0-cpx32-conformance-plan-shape.sh"
  "tests/scripts/lib/stage0-cpx32-conformance-gate.sh"
  "infra/stage0-cpx32-conformance/"
  "tests/scripts/test-stage0-cpx32-conformance-workflow.sh"
  "scripts/lib/test-affected-paths.sh"
)
