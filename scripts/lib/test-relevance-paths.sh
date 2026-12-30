# shellcheck shell=bash
# shellcheck disable=SC2034  # every array here is consumed by files that SOURCE this one
#   (scripts/test-all.sh, scripts/lint-orphan-test-suites.sh); shellcheck analyses one file
#   at a time and cannot see a cross-file consumer. The de-reference anchor in the linter is
#   what actually proves each array is consumed -- see ADR-181.
# Relevance predicates for the expensive suites the local gate declines on an irrelevant diff
# (and — since #9815 — two pure query functions over the diff blob:
# webplat_related_meta_hit / webplat_related_files; still zero side effects).
# (ADR-181, extended by its 2026-08-12 addendum from the two heavy mutation batteries to four
# suites).
#
# HOW TO ADD A RELEVANCE GATE — SIX sites. Do all six; five is not enough.
#   1. Declare <NAME>_PATHS here, self-including the suite's own file AND this file.
#   2. Add "<NAME>_PATHS|<suite-file>" to RELEVANCE_ARRAYS in scripts/lint-orphan-test-suites.sh.
#   3. Wrap the run_suite call in scripts/test-all.sh with `if _diff_touches "${<NAME>_PATHS[@]}"`.
#      A self-test mutation battery that should ALSO decline on a pull_request CI run (ADR-262) takes
#      the second form, `if _diff_touches --pr-gated "${<NAME>_PATHS[@]}"`; without the flag a CI run
#      always executes the suite. Only admit a suite to it under ADR-262's admission rule, and put
#      `"${PR_GATE_MACHINERY_PATHS[@]}"` in its array.
#   4. Give it a skip_suite else-arm — the decline must be a counted verdict, never an absence.
#   5. Ensure every path in 1 lives under a TEST_RELEVANCE_PREFIXES entry below; add the prefix if
#      not, or the untracked-file arm is blind to it.
#   6. Add "<label>|<NAME>_PATHS" to GATED in scripts/test-all-infra-coverage-notice.test.sh.
#      <label> is skip_suite's $1, which is NOT always the suite file path — see RELEVANCE_ARRAYS.
#
# WHERE EACH SITE REDS. 1, 2, 3, 5 and 6 red in scripts/lint-orphan-test-suites.sh; 6 additionally
# reds in the harness's own registration floor. Site 4 reds ONLY in
# scripts/test-all-infra-coverage-notice.test.sh, and ONLY for a suite listed in GATED — which is
# precisely why 6 is not optional. An earlier revision of this block listed five sites and asserted
# site 4 "reds behaviourally"; that was FALSE for a new gate, because every behavioural arm
# quantifies over GATED. Review found it, and the linter now enforces GATED against the runner so
# the omission cannot recur silently.
#
# This block exists because three of the sites were otherwise discoverable only by reading an
# archived plan, and this file is where a reader adding a gate actually lands.
#
# DECLARATIONS ONLY — plus, since #9815, two PURE query functions
# (webplat_related_meta_hit / webplat_related_files): functions of their
# arguments only, no I/O, no side effects, nothing executed at source time.
# Two very different consumers source this file and both need it to be inert:
#
#   scripts/test-all.sh              — sources it at TOP LEVEL to guard its relevance-gated run_suite calls
#   scripts/lint-orphan-test-suites.sh — sources it to assert every declared path still resolves
#
# WHY A DATA FILE RATHER THAN ARRAYS BESIDE THE CALL SITES. The linter has to read these lists,
# and the two obvious alternatives are both broken:
#
#   - Parsing them back out of test-all.sh. Every suite registration there is indented two
#     spaces inside `if want_scripts`, so a column-0 anchor (`awk '/^NAME=\(/,/^\)/'`) extracts
#     ZERO lines — and a zero-length path list passes every check vacuously. That is precisely
#     the failure class this gate exists to close, reproduced inside its own guard.
#   - Sourcing test-all.sh from the linter. It `export`s TMPDIR/TC_TMPDIR into the caller, can
#     `exit` the caller from its bare-repo guard or its TEST_GROUP `case`, and calls tc_acquire
#     — which would block for up to 900 s on the flock the linter is ALREADY running inside,
#     held by its own parent.
#
# A shared declaration source needs no derivation at all, which is why it has no vacuous-pass
# mode to guard against. The vacuity guard in the linter still applies: a shared array can be
# emptied.
#
# WHAT BELONGS IN A LIST. Only paths the battery actually DEPENDS ON — the files it copies as
# subjects-under-test, the suites it drives as oracles, and the fixtures whose absence is a hard
# abort. The cf-tunnel battery copies all of scripts/ and .github/ into its sandbox; gating on
# that copy set would match nearly every diff and never skip.
#
# EVERY LIST ALSO CONTAINS *THIS* FILE, for the same reason one level up. These lists decide
# whether a battery runs, so a commit editing only this file must run both — and the dangerous
# edit is REMOVING a path, which is exactly the edit whose safety a battery would demonstrate.
# Nothing else covers it: lint-orphan-test-suites.sh asserts that declared paths resolve, that
# each array self-includes, that none is empty, and that test-all.sh consumes each one — and a
# SHORTER list satisfies all four. Verified by deleting an entry: the linter stayed green.
# Cost is ~17 min of battery time on commits touching this one file, which is rare.
#
# scripts/test-all.sh IS LISTED ONLY FOR THE --pr-gated BATTERIES, through PR_GATE_MACHINERY_PATHS
# below (ADR-262). Until then it was deliberately absent: its gating LOGIC is covered
# unconditionally by scripts/test-all-infra-coverage-notice (registered with no relevance gate), and
# the batteries verify neither that logic nor these lists. That reasoning held while a CI run executed
# every battery regardless. On a pull_request run the predicate now decides, so an edit to the
# predicate, the arrays or the shard manifests must arm every gated battery on the PR that makes it.

# KNOWN LIMIT — the cf-tunnel enumeration is a LOWER BOUND, not a closed set. Three of the
# oracle's assertions bind to a DIRECTORY rather than to nameable files: W2 counts
# `--only CI_SSH_ACCESS_TOKEN` call sites across .github/, W7 enumerates bridge adopters under
# .github/workflows/, and W8 asserts no `-replace` targets the .deploy token anywhere in
# .github/. A brand-new workflow adopting the bridge reddens the oracle while these lists
# decline the battery. Two things bound that: the oracle is registered unconditionally, and
# legitimising a new adopter REQUIRES editing W7_EXPECTED in
# scripts/check-cloudflare-token-drift.test.sh — a listed path — which re-arms the battery on
# the same commit. The residual window is between adding the workflow and updating W7_EXPECTED.
#
# NON-OBVIOUS TRANSITIVE EDGE: the registry GATE oracle depends on the ENGINE SUT. It derives
# its seam list by grepping REGISTRY_(GATE|RESTORE)_* out of BOTH the gate and
# scripts/registry-restore-from-ghcr.sh, so adding a REGISTRY_RESTORE_* seam to the engine
# changes the gate oracle's assertion count. Both are listed; do not "simplify" the pairing to
# gate-SUT-with-gate-suite.
#
# EVERY LIST CONTAINS ITS OWN BATTERY FILE. That single element is what makes new-target drift
# self-correcting: a commit that teaches a battery to mutate something new necessarily edits the
# battery, necessarily matches the predicate, and therefore necessarily runs the suite that
# would otherwise have been skipped with a stale list.

# GATE MACHINERY (ADR-262). A diff that edits the predicate, the arrays, the affected index, the CI
# workflow or a shard manifest arms EVERY --pr-gated battery on that PR. Spread into each such array
# below rather than repeated, so the set is single-sourced and a sixth site cannot lose one member.
# scripts/lib/test-relevance-paths.sh is NOT listed here: every array names it itself, per the
# self-inclusion rule above, and the orphan linter enforces that per array.
PR_GATE_MACHINERY_PATHS=(
  "scripts/test-all.sh"                                     # the predicate, the canary and every call site
  "scripts/lib/test-affected-paths.sh"                      # ALWAYS_ON / consumed-edge classification of these batteries
  "scripts/lib/affected-glob.sh"                            # the shared glob: shape classifier every ^glob: edge classifies through (#10198)
  ".github/workflows/ci.yml"                                # binds the event and the shard legs the gate runs in
  "scripts/suite-shard-legs.tsv"                            # leg assignment: a mid-block shift changes which leg RUNS a battery
  "scripts/suite-shard-legs-heavy.tsv"
)

# tests/scripts/registry-gate-mutation-battery (test-all.sh) — the single most expensive suite in
# the runner at ~860 s, and it guards the registry restore/destroy authorization path.
# Source of truth: tests/scripts/test-registry-gate-mutation-battery.sh — SUT_GATE/SUT_ENGINE and
# SUITE_GATE/SUITE_ENGINE in its copy loop, its best-effort companion `for f in` list, and the
# cloud-init copy immediately below them.
REGISTRY_BATTERY_PATHS=(
  "scripts/registry-pull-path-health.sh"                    # SUT_GATE
  "scripts/registry-restore-from-ghcr.sh"                   # SUT_ENGINE
  "tests/scripts/test-registry-pull-path-health.sh"         # SUITE_GATE (the oracle)
  "tests/scripts/test-registry-restore-from-ghcr.sh"        # SUITE_ENGINE (the oracle)
  "tests/scripts/lib/restore-engine-header.sh"              # shared exit-code extractor, copied into the sandbox
  "scripts/zot-mirror-diagnosis.sh"                         # sourced companion; absence changes which arm runs
  "scripts/check-cloudflare-token-drift.sh"                 # copied, but seam-overridden on every run
  "apps/web-platform/infra/cloud-init.yml"                  # copied fixture
  "${PR_GATE_MACHINERY_PATHS[@]}"
  "tests/scripts/test-registry-gate-mutation-battery.sh"    # SELF — see the note above
  "scripts/lib/test-relevance-paths.sh"                      # THIS FILE — see the self-reference note above
)

# scripts/cf-tunnel-liveness-gate-mutations (test-all.sh) — ~189 s.
# Source of truth: scripts/cf-tunnel-liveness-gate-mutations.test.sh — SUITE_REL/BRIDGE_REL/
# APPLY_REL, INVENTORY_REL, the scheduled-terraform-drift.yml mutations, and the M4 arm that
# mutates git-data-cutover.yml; plus W7_EXPECTED in scripts/check-cloudflare-token-drift.test.sh,
# which is the oracle those mutations are scored against.
#
# THE FIVE W7 WORKFLOWS ARE LOAD-BEARING AND WERE MISSING FROM THE FIRST DRAFT. The battery's M4
# arm mutates git-data-cutover.yml, and the oracle pins 5 workflows / 6 call sites. A PR that
# removed the bridge `uses:` from any of them would fail W7 *and* crash M4 — while this predicate,
# had it listed only the three obvious paths, would have skipped the battery and reported green.
CF_TUNNEL_BATTERY_PATHS=(
  "scripts/check-cloudflare-token-drift.test.sh"            # SUITE_REL — the oracle the battery scores against
  "scripts/check-cloudflare-token-drift.sh"                 # the oracle's own SUT: change it and the oracle's verdicts change
  ".github/actions/cf-tunnel-ssh-bridge/action.yml"         # BRIDGE_REL — the gate under test
  "apps/web-platform/infra/doppler-config-inventory.txt"    # INVENTORY_REL — copied fixture; its absence is a hard abort
  ".github/workflows/scheduled-terraform-drift.yml"         # mutated by the M6 escalation arm
  ".github/workflows/apply-deploy-pipeline-fix.yml"         # W7_EXPECTED
  ".github/workflows/apply-web-platform-infra.yml"          # W7_EXPECTED (also APPLY_REL)
  ".github/workflows/git-data-cutover.yml"                  # W7_EXPECTED, and mutated directly by M4
  ".github/workflows/workspaces-luks-cutover.yml"           # W7_EXPECTED (two call sites)
  ".github/workflows/workspaces-luks-verify.yml"            # W7_EXPECTED
  ".github/workflows/jump-dial-probe.yml"                   # W7_EXPECTED (J-a, #12867)
  "${PR_GATE_MACHINERY_PATHS[@]}"
  "scripts/cf-tunnel-liveness-gate-mutations.test.sh"       # SELF — see the note above
  "scripts/lib/test-relevance-paths.sh"                      # THIS FILE — see the self-reference note above
)

# scripts/lint-orphan-test-suites-mutations-a / -b (test-all.sh) — ~440 s each, ONE array for both
# halves (they are the two --rows ranges of one battery). Source of truth:
# scripts/lint-orphan-test-suites.test.sh — the `cp` block that builds $PRISTINE (the linter, the
# runner, the two libs and repo-write-boundary.sh, run-registered-suites.sh, .github/workflows/*.yml).
# NOT DECLARED, NAMED: the battery also materialises `git ls-files '*.test.sh'` and
# `tests/commands/*.sh` into its sandbox — a whole-corpus read. Declaring every tracked suite would arm
# it on nearly every PR, so it is declared by DEPENDENCY, not copy set (ADR-181's rule), and the corpus
# is ADR-262 residual R3.
#
# `.github/workflows` NARROWED TO THE CONSUMED SET (#9340, ADR-262 2026-11-12 addendum). The bare
# directory entry armed this battery on about a third of commits, but only a workflow that names
# `.test.sh` can feed surfaces 5/6 and change the covered set — the other workflow edits could never
# move the linter's verdict. The consumed members are therefore enumerated individually, in the same
# sorted order `scripts/lint-orphan-consumed-workflows.txt` commits them; the linter's completeness arm
# recomputes `grep -lE '\.test\.sh'` and reds when a consumed workflow is missing from the enumeration,
# and the enumeration file is itself an element below so updating it re-arms the battery on the same
# diff. Keep this list byte-identical to that file. The directory operand the battery file names
# (`cp .github/workflows/*.yml`) sits in PR_GATE_CORPUS_ALLOWLIST with the reason — the consumed
# subset is what is declared.
LINT_ORPHAN_BATTERY_PATHS=(
  "${PR_GATE_MACHINERY_PATHS[@]}"
  "scripts/lint-orphan-test-suites.sh"                      # SUT
  "scripts/lib/rows-range.sh"                               # sourced --rows preamble/gate (#11647 S2)
  "scripts/lib/repo-write-boundary.sh"                      # copied into the sandbox
  "scripts/lib/infra-triggers.sh"                           # copied into the sandbox (#14381)
  "apps/web-platform/infra/run-registered-suites.sh"        # copied; a REQUIRED_RUNNERS registration
  # --- consumed workflows, byte-identical to scripts/lint-orphan-consumed-workflows.txt (#9340) ---
  ".github/workflows/apply-delivery-gap-follower.yml"
  ".github/workflows/apply-deploy-pipeline-fix.yml"
  ".github/workflows/apply-git-data-root-key.yml"
  ".github/workflows/apply-github-infra.yml"
  ".github/workflows/apply-web-platform-infra.yml"
  ".github/workflows/bastion-host-create.yml"
  ".github/workflows/bastion-host-replace.yml"
  ".github/workflows/board-status-sync.yml"
  ".github/workflows/build-inngest-bootstrap-image.yml"
  ".github/workflows/build-inngest-config-bundle.yml"
  ".github/workflows/cancel-superseded-pr-runs.yml"
  ".github/workflows/cf-lb-overlay.yml"
  ".github/workflows/cf-sandbox-trial.yml"
  ".github/workflows/check-inngest-bootstrap-build.yml"
  ".github/workflows/ci.yml"                                # also rides PR_GATE_MACHINERY_PATHS — listed because the enumeration must stay byte-identical to the .txt
  ".github/workflows/cla-evidence-timestamp.yml"
  ".github/workflows/code-quality-followups-watch.yml"
  ".github/workflows/codeql-main-alert-gate.yml"
  ".github/workflows/cutover-inngest.yml"
  ".github/workflows/deploy-docs.yml"
  ".github/workflows/diagnose-inngest-verify.yml"
  ".github/workflows/egress-chain-measure.yml"
  ".github/workflows/gdpr-gate-self-test.yml"
  ".github/workflows/git-data-cutover.yml"
  ".github/workflows/git-data-host-reboot.yml"
  ".github/workflows/git-data-rung2-rehearsal.yml"
  ".github/workflows/image-cve-scan.yml"
  ".github/workflows/image-cve-verdict.yml"
  ".github/workflows/infra-validation.yml"
  ".github/workflows/inngest-host-state.yml"
  ".github/workflows/inngest-key-rotate.yml"
  ".github/workflows/inngest-link-flip.yml"
  ".github/workflows/inngest-provision-rehearsal.yml"
  ".github/workflows/key-rotate.yml"
  ".github/workflows/main-health-monitor.yml"
  ".github/workflows/merge-bypass-audit.yml"
  ".github/workflows/merge-queue-stall-check.yml"
  ".github/workflows/mint-origin-ca-cert.yml"
  ".github/workflows/pr-quality-guards.yml"
  ".github/workflows/registration-narrowing-watch.yml"
  ".github/workflows/registry-host-replace-dispatch.yml"
  ".github/workflows/registry-zot-inventory.yml"
  ".github/workflows/restart-inngest-server.yml"
  ".github/workflows/reusable-release.yml"
  ".github/workflows/rule-audit.yml"
  ".github/workflows/scheduled-cron-artifact-age.yml"
  ".github/workflows/scheduled-dev-migration-drift.yml"
  ".github/workflows/scheduled-devin-docs-drift.yml"
  ".github/workflows/scheduled-inngest-health.yml"
  ".github/workflows/scheduled-machinery-drain.yml"
  ".github/workflows/scheduled-marketplace-drift.yml"
  ".github/workflows/scheduled-real-sdk-ask-probe.yml"
  ".github/workflows/scheduled-rehearsal-skip-monitor.yml"
  ".github/workflows/scheduled-supabase-watchdog.yml"
  ".github/workflows/scheduled-terraform-drift.yml"
  ".github/workflows/scheduled-zot-restart-loop.yml"
  ".github/workflows/secret-scan.yml"
  ".github/workflows/shard-balance-watch.yml"
  ".github/workflows/shell-launch-smoke.yml"
  ".github/workflows/stage0-cpx32-conformance.yml"
  ".github/workflows/validate-vector-config.yml"
  ".github/workflows/vendor-pin-verify.yml"
  ".github/workflows/wallclock-p90-watch.yml"
  ".github/workflows/web-host-escrow-diagnose.yml"
  ".github/workflows/web-platform-release.yml"
  ".github/workflows/web1-luks-rehearsal.yml"
  ".github/workflows/workspaces-luks-cutover.yml"
  ".github/workflows/workspaces-luks-verify.yml"
  # --- end consumed-workflows enumeration ---
  "scripts/lint-orphan-consumed-workflows.txt"              # the enumeration itself — editing it re-arms the battery on the same diff
  "scripts/lint-orphan-test-suites.test.sh"                 # SELF — see the note above
  "scripts/lib/test-relevance-paths.sh"                      # THIS FILE — see the self-reference note above
)

# scripts/battery-tag-authorship-mutations (test-all.sh, heavy group) — ~400 s. Source of truth:
# scripts/battery-tag-authorship-mutations.test.sh (SUBJECT, the BATTERY_TAG_RUNNER seam) and the
# subject's own `for w in` witness list. The subject also reads ADR-207 and walks the runner's whole
# closure; edits there are caught by the subject's own ungated registration, which is why this
# array does not list the closure (ADR-262 residual R3). The subject runs the LIVE tree, not a copy: it
# is declared by its named inputs only.
TAG_AUTHORSHIP_BATTERY_PATHS=(
  "${PR_GATE_MACHINERY_PATHS[@]}"
  "scripts/battery-tag-authorship.test.sh"                  # SUBJECT — the guard the rows mutate
  "scripts/lib/repo-write-boundary.sh"                      # the classifier the subject's premise rests on
  "scripts/lib/repo-write-boundary.test.sh"                 # witness (the subject's `for w in` list)
  "scripts/suite-exit-class-parity.test.sh"                 # witness
  "tests/scripts/test-plan-gate-preamble.sh"                # witness
  "tests/scripts/fixtures/battery-tag-bare-fetch.sh"        # FIXTURE_EXCLUSION fixture
  "tests/scripts/fixtures/battery-tag-marker-no-ledger.sh"  # FIXTURE_EXCLUSION fixture
  "scripts/guard-vacuity-floor.test.sh"                     # owns the floor-shape this battery's final block must keep
  "scripts/battery-tag-authorship-mutations.test.sh"        # SELF — see the note above
  "scripts/lib/test-relevance-paths.sh"                      # THIS FILE — see the self-reference note above
)

# scripts/test-all-affected-{a,b,c,d} (test-all.sh, light group; #11562's --rows split over one
# battery file) — ~440 s on CI. Source of truth:
# scripts/test-all-affected.test.sh — RUNNER / AFF_LIB / REL_LIB / RWB_LIB at its top, plus the census
# sandbox. THE SANDBOX HARDLINKS ALL OF scripts/ (`cp -al "$REPO_ROOT/scripts/."`), so a prefix
# declaration would arm this battery on over half of recent commits (re-measure with the replay script) for no
# added signal; it is declared by dependency instead and the hardlinked corpus is ADR-262 residual R3.
TEST_ALL_AFFECTED_BATTERY_PATHS=(
  "${PR_GATE_MACHINERY_PATHS[@]}"
  "scripts/lib/rows-range.sh"                               # sourced --rows preamble/gate (#11647 S2)
  "scripts/lib/repo-write-boundary.sh"                      # RWB_LIB
  "scripts/lib/infra-triggers.sh"                           # copied by build_sandbox (#14381)
  "scripts/lib/test-affected-derive-cache.sh"               # copied & patched by build_sandbox (#14159)
  "scripts/lint-orphan-test-suites.sh"                      # the census linter the sandbox arms drive
  "scripts/test-all-affected.test.sh"                       # SELF — see the note above
  "scripts/lib/test-relevance-paths.sh"                      # THIS FILE — see the self-reference note above
)

# scripts/orphan-process-reaper-mutations (test-all.sh, scripts shard) — the /proc-observing
# mutation battery for the same detector, ~135 s. Folded into --pr-gated via #9340: the edge set
# it already declared in scripts/lib/test-affected-paths.sh is REUSED here under its original
# name rather than duplicated (the issue's "reusing that array, not adding a second one") — every
# gated array must resolve in THIS file's scope because the orphan linter's RELEVANCE_ARRAYS
# expansion sources no other lib. Its own comment survives as the pointer left in the old spot.
# Dual-census contract: this array must stay free of a same-named definition in
# test-affected-paths.sh (sourced second — it would shadow this one), AND it must keep
# PR_GATE_MACHINERY_PATHS, which is what carries scripts/lib/test-affected-paths.sh into the set
# the affected-declarations census requires.
AFFECTED_SCRIPTS_ORPHAN_PROCESS_REAPER_MUTATIONS_PATHS=(
  "scripts/lib/"                                          # walks $REPO_ROOT/scripts/lib as a tree — corpus operand, see PR_GATE_CORPUS_ALLOWLIST
  "scripts/lib/test-contention.sh"                        # named operand
  "scripts/orphan-process-reaper.sh"                      # SUT — the detector whose guards the rows mutate
  "scripts/orphan-process-reaper.test.sh"                 # the behavioural suite the battery scores against
  "${PR_GATE_MACHINERY_PATHS[@]}"
  "scripts/orphan-process-reaper-mutation.test.sh"        # SELF — see the note above
  "scripts/lib/test-relevance-paths.sh"                    # THIS FILE — see the self-reference note above
)

# --- #9340 next-tier admits (ADR-262 2026-11-12 addendum) ---------------------------------------
# The six suites below are NOT machinery self-tests — they were admitted under the widened
# Decision-4 rule: each verdict is a property of a closed, declarable edge set (an offline unit
# or fixture suite over named SUT files). None is live-external (betterstack-roundtrip is the
# unit suite for the probe, not the live probe; sentry-alert-live-fidelity is fixture-driven
# despite the "live" in its name).

# plugins/soleur/test/monitor-pr-checks.test.sh (test-all.sh glob loop) — ~245 s. Source of
# truth: the suite's own header — SUT="$DIR/soleur/scripts/monitor-pr-checks.sh" plus the W14
# arm, which symlinks the whole $(dirname $SUT) directory AND lib/ into its scratch copy before
# running the copy, because the SUT resolves its probes (lib/monitor-lock.sh, ci-head-verdict.sh,
# check-red-on-main.sh, sync-pr-behind.sh, lib/context-sanitize.sh) through sibling paths. The
# scripts directory is therefore the honest dependency edge — a new or edited sibling can change
# what the probes resolve, and the measured arm rate stays low either way. Guard 2 cannot see the
# operands: the battery roots at $DIR (the plugins/ prefix), not at $REPO_ROOT/${ROOT} — the
# exemption is recorded in PR_GATE_NO_OPERAND_ALLOWLIST.
MONITOR_PR_CHECKS_PATHS=(
  "plugins/soleur/scripts"                                 # SUT + sibling-probe surface (W14 mirrors the dir wholesale — see above)
  "${PR_GATE_MACHINERY_PATHS[@]}"
  "plugins/soleur/test/monitor-pr-checks.test.sh"          # SELF — see the note above
  "scripts/lib/test-relevance-paths.sh"                    # THIS FILE — see the self-reference note above
)

# plugins/soleur/skills/agent-browser/test/playwright-mcp-redact-proxy.test.sh (test-all.sh glob
# loop) — ~154 s. Source of truth: the suite's Guard 2/3 arms — $REPO_ROOT/.mcp.json (the launch
# pin it mutates), plugins/soleur/.mcp.json and plugins/soleur/.claude-plugin/plugin.json (the
# wrapped-registration assertions), apps/web-platform/.dockerignore (the vendored re-exclusion
# line), and `.github/workflows/{ci,reusable-release}.yml` (the vendor-step live lines). The
# `.github/workflows/` operand the file names via interpolation is allowlisted: the two members
# it actually reads are declared (ci.yml rides the machinery set).
PLAYWRIGHT_MCP_REDACT_PROXY_PATHS=(
  "plugins/soleur/skills/agent-browser"                    # the SUT proxy + capture fixtures — directory
  ".mcp.json"                                              # Guard 2: the playwright launch pin the suite mutates
  "plugins/soleur/.mcp.json"                               # Guard 3: the wrapped registration it asserts
  "plugins/soleur/.claude-plugin/plugin.json"              # Guard 3: mcpServers-without-playwright assertion
  "apps/web-platform/.dockerignore"                        # Guard 3: the _plugin-vendored/.mcp.json re-include line
  ".github/workflows/reusable-release.yml"                 # Guard 3 vendor-exclusion live line (ci.yml is in the machinery set)
  "${PR_GATE_MACHINERY_PATHS[@]}"
  "plugins/soleur/skills/agent-browser/test/playwright-mcp-redact-proxy.test.sh"  # SELF — see the note above
  "scripts/lib/test-relevance-paths.sh"                    # THIS FILE — see the self-reference note above
)

# tests/scripts/betterstack-roundtrip-latency (test-all.sh) — ~165 s. The unit suite for
# scripts/followthroughs/betterstack-roundtrip-latency-7855.sh — it stubs the probe, it does NOT
# read live Better Stack state, which is why it is admissible where the live probe would not be.
# Source of truth: the suite's $REPO_ROOT operands.
BETTERSTACK_ROUNDTRIP_LATENCY_PATHS=(
  "scripts/followthroughs/betterstack-roundtrip-latency-7855.sh"  # SUT
  "scripts/lib/betterstack-sources.sh"                   # unconditionally sourced by the SUT (:162) — carries the source-id invariant the verdict derives from
  "scripts/lib/betterstack-absence.sh"                   # unconditionally sourced by the SUT (:164) — the absence-read oracle
  "scripts/lint-followthrough-varq-ban.sh"                 # named operand — the sibling var-args ban the suite reads
  "${PR_GATE_MACHINERY_PATHS[@]}"
  "tests/scripts/test-betterstack-roundtrip-latency.sh"    # SELF — see the note above
  "scripts/lib/test-relevance-paths.sh"                    # THIS FILE — see the self-reference note above
)

# tests/scripts/git-data-birth-readiness-gate (test-all.sh) — ~160 s. Source of truth: the
# suite's ${ROOT} operands — GATE= (the lib it sources), the sourced git-fixture-env, the live
# cloud-init and git-data.tf fixtures, the canonical W2_PATTERN it lifts out of
# grep-q-pipe-guard.test.sh, and the tests/scripts/lib directory its W2 sweep quantifies over.
# The `.github/workflows` operand (the W1 seam sweep) is a corpus read — allowlisted.
GIT_DATA_BIRTH_READINESS_GATE_PATHS=(
  "tests/scripts/lib/git-data-birth-readiness-gate.sh"     # SUT — the gate lib it sources
  "tests/scripts/lib"                                      # W2 sweep corpus — directory, declared so a new sibling lib arms it
  "plugins/soleur/test/lib/git-fixture-env.sh"             # sourced — absence is a hard abort
  "apps/web-platform/infra/cloud-init-git-data.yml"        # the live fixture the gate hashes and interlocks on
  "apps/web-platform/infra/git-data.tf"                    # the plaintext-id interlock fixture
  "apps/web-platform/infra/modules/git-data-userdata"      # the render-module corpus the bound-file digest quantifies over (derived from dirname(cloud-init) — invisible to the operand extraction)
  "apps/keyward/host/keyward-host.sha256"                  # live B2j pin-existence probe (${ROOT}/apps/keyward/host/keyward-host.sha256)
  ".claude/hooks/grep-q-pipe-guard.test.sh"                # canonical W2_PATTERN source
  "${PR_GATE_MACHINERY_PATHS[@]}"
  "tests/scripts/test-git-data-birth-readiness-gate.sh"    # SELF — see the note above
  "scripts/lib/test-relevance-paths.sh"                    # THIS FILE — see the self-reference note above
)

# scripts/test-contention (test-all.sh) — ~135 s. Source of truth: the suite's $REPO_ROOT
# operands — the lib it exercises and the session-state sibling it names.
TEST_CONTENTION_PATHS=(
  "scripts/lib/test-contention.sh"                         # SUT
  "plugins/soleur/scripts/lib/session-state.sh"            # named operand
  "${PR_GATE_MACHINERY_PATHS[@]}"
  "scripts/test-contention.test.sh"                        # SELF — see the note above
  "scripts/lib/test-relevance-paths.sh"                    # THIS FILE — see the self-reference note above
)

# tests/scripts/sentry-alert-live-fidelity (test-all.sh) — ~103 s. A fixture-driven drift-class
# suite despite the "live" in its name (the live GET is replaced by SENTRY_FIXTURE_RULES) — that
# is why it is admissible. Source of truth: the suite's $REPO_ROOT operands — PROBE, PROJ,
# CAPTURE, COMMITTED_REF and the sentry infra directory its *.tf glob reads.
SENTRY_ALERT_LIVE_FIDELITY_PATHS=(
  "scripts/sentry-alert-live-fidelity.sh"                  # SUT (PROBE)
  "tests/scripts/lib/sentry-alert-projection.jq"           # PROJ — the projection oracle
  "apps/web-platform/infra/sentry"                         # COMMITTED_REF + vendor-default registry + *.tf glob reads — directory
  "knowledge-base/project/specs/archive/20261013-051752-fix-7650-sentry-alert-migration/phase34-live-workflows-capture-2026-09-09.json"  # CAPTURE fixture
  "${PR_GATE_MACHINERY_PATHS[@]}"
  "tests/scripts/test-sentry-alert-live-fidelity.sh"       # SELF — see the note above
  "scripts/lib/test-relevance-paths.sh"                    # THIS FILE — see the self-reference note above
)

# plugins/soleur/test/c4-from-components.test.sh (test-all.sh, scripts shard) — declined on 96%
# of recent commits. Source of truth: the suite's own header — PRODUCER=, FIXTURES=, and the
# sourced test-helpers.sh.
#
# THE DECISION VARIABLE IS THE SKIP RATE, NOT A WALL-CLOCK FIGURE. That is a measurement result,
# not a preference; the full argument and the withdrawn cost figures live once, in ADR-181's
# `## Addendum — 2026-08-12 (#7494)` §7. Do not restate a per-run saving here.
#
# ANCHOR THE REPLAY TO A SHA, NOT TO `origin/main`. `origin/main` is a MOVING window: re-run
# against the tip and a reader cannot tell "the predicate rotted" from "the window moved". Measured
# 96% at `fcae560b4` and 95% four commits later, which is the drift, not a regression.
#   BASE=fcae560b4   # the merge base this rate was measured at
#   for sha in $(git log --format=%H -80 "$BASE"); do
#     blob=$(git show --pretty=format: --name-only "$sha"); armed=0
#     for p in "${C4_PRODUCER_PATHS[@]}"; do grep -qF -- "$p" <<<"$blob" && { armed=1; break; }; done
#     [[ $armed == 0 ]] && echo skip
#   done | wc -l
#
# WHY THIS SET IS CLOSED where the two batteries above are not: the suite NEVER reads the real
# tree. seed() builds throwaway roots under $TMPDIR from $FIXTURES and the producer takes its root
# from process.argv[2], so the dependency set is its subject plus its own inputs.
#
# lib/ IS A DIRECTORY, deliberately. The producer imports one file from it today
# (`from "../lib/c4-from-components"`, which itself has zero relative imports); a second import
# tomorrow would be invisible to a file-level declaration until someone edited this array.
# Measured: the directory form costs nothing — 96% skip either way, because plugins/soleur/lib/
# appears in 1 of the last 80 commits on main. Structural beats enumerated at equal price.
#
# KNOWN LIMIT — a LOWER BOUND, not a closed set, exactly as the cf-tunnel block above says of
# itself. Two real dependencies are deliberately NOT declared: `.bun-version` (run_producer invokes
# `bun "$PRODUCER"`) and the likec4 version pin, which lives in several places (package.json,
# apps/web-platform/Dockerfile, the ci.yml and monitor install steps; BUMPING LIKEC4 in
# render-c4-model.sh lists them) and none of them here. Declaring them
# would arm this suite on every toolchain bump for no added signal, and the window is bounded three
# ways: the pin trio has its own UNGATED guard (apps/web-platform's c4-likec4-version-pin.test.ts),
# the suite DEGRADES rather than fails when the CLI is unreachable, and CI runs everything.
#
# NOTE the degrade cuts BOTH ways: it is a mitigation here and a hazard in the epilogue, because
# the re-run command this gate prints can exit 0 having rendered nothing
# (`status=degraded reason=likec4-unavailable` → SKIP). Recorded in the ADR addendum so the next
# reader does not have to rediscover it.
C4_PRODUCER_PATHS=(
  "plugins/soleur/scripts/generate-c4-from-components.ts"  # PRODUCER (the SUT wrapper)
  "plugins/soleur/lib"                                     # its import closure — directory, see above
  "plugins/soleur/test/test-helpers.sh"                    # sourced; absence is a hard abort
  "plugins/soleur/test/fixtures/component-docs"            # the seeded corpora — directory
  # #9340: admitted to --pr-gated inside its existing glob-loop special-case (ADR-262 2026-11-12
  # addendum). The spread element itself stays bare — the Guard-1 machinery-removed mutant slices
  # on the literal line.
  "${PR_GATE_MACHINERY_PATHS[@]}"
  "plugins/soleur/test/c4-from-components.test.sh"         # SELF — see the note above
  "scripts/lib/test-relevance-paths.sh"                    # THIS FILE — see the self-reference note above
)

# .github/scripts/test/run-all.sh (test-all.sh) — declined on 15% of recent commits. A nested
# RUNNER, so the predicate covers what its fixture suites depend on, not just the runner.
#
# apps/web-platform/infra IS LOAD-BEARING AND WAS NOT OBVIOUS. test-infra-suite-registration.sh
# derives its expected set from `git ls-files "${INFRA_PREFIX}/*.test.sh"` against the REAL tree, so
# a commit ADDING an infra suite without registering it in infra-validation.yml is exactly the diff
# that must run this runner — and a `.github`-only predicate would have declined it.
#
# AND IT IS NOT THE ONLY REAL-TREE READ — that framing was wrong and review caught it.
# test-no-at-mention-credfile-footgun.sh scans committed content with `git ls-files` over
# plugins/soleur/{skills,agents,commands,docs,hooks}, .claude/hooks, AGENTS.md, AGENTS.*.md,
# CLAUDE.md and plugins/**/AGENTS*.md — none of which is under .github or apps/web-platform/infra.
# With a .github-only predicate, a diff touching plugins/soleur/skills/preflight/SKILL.md DECLINED
# the runner. That guard exists because #6830 leaked an operator's live root token into a
# transcript from a documentation example in exactly that file class, so declining there is the
# "declined on the diff that needed it" shape this whole mechanism is built to avoid.
#
# THE COST OF DECLARING IT IS DELIBERATE AND LARGE: measured at fcae560b4, the skip rate falls
# 56% -> 15%. Taken anyway. A slower local run is recoverable; a credential-footgun token reaching
# a transcript is not, and hr-weigh-every-decision-against-target-user-impact resolves that
# trade in one direction only. The gate still declines 1 commit in 7, announced and counted.
#
# WHY THE BARE `.github` ELEMENT DOES NOT VIOLATE `WHAT BELONGS IN A LIST` above. That rule rejects
# gating on a battery's COPY set because it "would match nearly every diff and never skip". Here
# .github is a genuine dependency set, not a copy set, and the measured rate is 15% — it does skip.
#
# KNOWN LIMIT — a LOWER BOUND, not a closed set, exactly as the cf-tunnel block above says of
# itself. `git rev-parse --show-toplevel` means any future suite in this runner can read any path
# in the repo without editing this array. Bounded by an independent REQUIRED CI home:
# `guard-script-fixture-tests` in .github/workflows/pr-quality-guards.yml runs this runner directly
# on pull_request and merge_group with NO paths: filter, so a decline here can slow a local loop
# but cannot merge an escape.
GITHUB_SCRIPTS_SUITE_PATHS=(
  ".github"                                                # the SUTs, the suites, and the workflows they derive from
  "apps/web-platform/infra"                                # test-infra-suite-registration.sh's real-tree read — directory
  "plugins/soleur"                                         # the footgun guard's git ls-files scan — directory, see above
  ".claude/hooks"                                          # same scan
  "AGENTS.md"                                              # same scan (auto-loaded content surface)
  "AGENTS.rules.md"                                        # same scan
  "CLAUDE.md"                                              # same scan
  # #9340: admitted to --pr-gated — the required guard-script-fixture-tests home still runs it on
  # every PR (ADR-262 2026-11-12 addendum). Bare spread line: see the C4 note above.
  "${PR_GATE_MACHINERY_PATHS[@]}"
  ".github/scripts/test/run-all.sh"                        # SELF. Dead for MATCHING (".github" already
                                                           # covers it) — present because the linter's
                                                           # self-inclusion check reads this array.
  "scripts/lib/test-relevance-paths.sh"                    # THIS FILE — see the self-reference note above
)

# Union of the top-level prefixes every declared path lives under. The untracked arm of
# test-all.sh's diff detection is path-scoped, and scoping it to apps/web-platform/infra alone
# (as it was before ADR-181) made a brand-new UNTRACKED mutation target under scripts/ or
# .github/ invisible to the predicate — so a session that ADDS a target and runs the gate before
# committing would have had the suite skipped on the very diff that needed it.
#
# WIDENING THIS LIST IS ALWAYS FAIL-SAFE. The arm only ADDS names to _diff_names, which can only
# make a gate more likely to RUN. `plugins/soleur` was added with C4_PRODUCER_PATHS: without it a
# session that adds a brand-new UNTRACKED fixture corpus and runs the gate before committing would
# have the c4 suite declined on the very diff that needed it.
#
# ROOT FILES APPEAR HERE TOO, and that is not a category error. The consumer is
# `git ls-files --others --exclude-standard -- "${TEST_RELEVANCE_PREFIXES[@]}"`, which takes
# PATHSPECS; a pathspec naming a tracked file simply matches nothing in `--others`, which is the
# correct no-op. They are listed because the linter's prefix-coverage check requires every declared
# predicate path to be reachable from this list, and GITHUB_SCRIPTS_SUITE_PATHS declares them.
# Paths whose diff makes the APP-LOCAL vitest projects (`unit`, `component`)
# relevant (#7498). Everything they test lives under apps/web-platform, and
# `test/repo-wide-containment.test.ts` proves it: any suite there that reads
# outside the app must be declared in test/repo-wide-suites.ts and moves to the
# ungated `repo-wide` project.
#
# Deliberately just the app prefix. A wider list would be guesswork about which
# repo files the app's own tests happen to read — and that guess is exactly what
# the containment guard replaces with a checked invariant.
WEBPLAT_APP_PATHS=(
  "apps/web-platform/"
  # #9340: admitted to --pr-gated with the merge_group backstop — repo-wide+component stays
  # ungated (ADR-262 2026-11-12 addendum). Bare spread line: see the C4 note above.
  "${PR_GATE_MACHINERY_PATHS[@]}"
  # Redundant for MATCHING — the prefix above already covers it — but required
  # by lint-orphan-test-suites.sh's self-include invariant, and the invariant is
  # right: a commit that edits the containment guard must re-arm this predicate,
  # so the guard runs on the diff that changes it.
  "apps/web-platform/test/repo-wide-containment.test.ts"
  # Likewise: a commit that NARROWS this predicate must run the suite the
  # predicate gates, or the narrowing ships unexercised.
  "scripts/lib/test-relevance-paths.sh"
)

# Paths whose diff means "the vitest run's SEMANTICS changed", invisible (or
# partial) to the per-test import graph `vitest related` walks (#9815). Any one
# present in the diff forces the FULL local projects — the related narrowing
# declines. Measured set; the derivation is pinned by
# apps/web-platform/test/vitest-related.test.sh's A9d arm. Explicitly NOT here:
# test/helpers, mocks and fixtures — they are ordinary import-graph members and
# `related` resolves their importers correctly.
WEBPLAT_RELATED_META=(
  "apps/web-platform/vitest.config.ts"
  "apps/web-platform/test/vitest.canary.config.ts"
  "apps/web-platform/test/repo-wide-suites.ts"
  "apps/web-platform/test/repo-wide-containment.test.ts"
  "apps/web-platform/test/setup-node.ts"
  "apps/web-platform/test/setup-dom.ts"
  "apps/web-platform/test/global-setup-git-tripwire.ts"
  "apps/web-platform/package.json"
  "apps/web-platform/package-lock.json"
  "apps/web-platform/tsconfig.json"
  "apps/web-platform/.npmrc"
  "apps/web-platform/.nvmrc"
  "apps/web-platform/scripts/vitest-related.sh"
  "scripts/lib/test-relevance-paths.sh"
)

# webplat_related_meta_hit <diff_names_blob> — prints the first META member the
# blob carries, rc 1 when none. Pure function of its argument.
webplat_related_meta_hit() {
  local _m
  for _m in "${WEBPLAT_RELATED_META[@]+"${WEBPLAT_RELATED_META[@]}"}"; do
    case "$1" in
      *"$_m"*) printf '%s\n' "$_m"; return 0 ;;
    esac
  done
  return 1
}

# webplat_related_files <diff_names_blob> — prints app-relative paths under
# apps/web-platform/, one per line, deduped. Tokenizes the way the runner's
# diff blob readers do (IFS space+tab: `M\tpath` and `R100\told\tnew` rows keep
# every path field and drop status tokens).
webplat_related_files() {
  local _line _tok
  while IFS= read -r _line; do
    local -a _fields=()
    IFS=$' \t' read -ra _fields <<<"$_line"
    for _tok in "${_fields[@]+"${_fields[@]}"}"; do
      case "$_tok" in
        apps/web-platform/*) printf '%s\n' "${_tok#apps/web-platform/}" ;;
      esac
    done
  done <<<"$1" | LC_ALL=C sort -u
}

TEST_RELEVANCE_PREFIXES=(
  "apps/web-platform"
  "apps/keyward"
  "scripts"
  "tests/scripts"
  ".github"
  "apps/web-platform/infra"
  "plugins/soleur"
  ".claude/hooks"
  "AGENTS.md"
  "AGENTS.rules.md"
  "CLAUDE.md"
  # Root-file pathspecs are legal here for the same reason AGENTS.md is: the linter's
  # prefix-coverage check requires every declared predicate path to be reachable, and a file
  # pathspec matching a tracked file is a correct no-op under `git ls-files --others`.
  ".mcp.json"                                                # PLAYWRIGHT_MCP_REDACT_PROXY_PATHS element (#9340)
  "knowledge-base/project/specs"                             # SENTRY_ALERT_LIVE_FIDELITY_PATHS' CAPTURE fixture (#9340)
)
