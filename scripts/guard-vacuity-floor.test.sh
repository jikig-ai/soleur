#!/usr/bin/env bash
# Meta-guard: anti-vacuity floors must survive a NEUTERED assertion machinery.
#
# WHY THIS EXISTS. A suite's anti-vacuity floor exists to notice "no assertions ran".
# Many enforced that floor by calling `fail`:
#
#     if [[ "$cases" -lt 75 ]]; then fail "vacuity guard: only $cases ..."; fi
#     ...
#     [[ "$fails" -eq 0 ]]
#
# `fail` increments `fails`, and the exit status reads `fails`. So the detector ran
# THROUGH the thing it detects: neuter `fail` — redefine it, break its arithmetic, lose
# its body to an editing slip — and every row goes quiet AND so does the floor that
# exists to notice the quiet. The suite prints a total and exits 0. A floor enforced
# through the suspect cannot witness the suspect.
#
# There is a second half, and it is the one that actually bites. The floor only catches
# "no assertions RAN". It cannot catch "assertions ran and their verdicts were
# DISCARDED", because the case counter is incremented by the assert HELPERS and never by
# `fail`. Stub `fail` to a no-op in a real suite and the counter stays at full value, the
# floor is satisfied, and the run exits 0 with real failures hidden. Measured on the probe
# suite before its fix: `45 passed, 0 failed (48 assertions)`, RC=0, with a genuine defect
# present. The fix for that half is an accounting-conservation check over a case counter
# incremented at the CALL SITE, so it moves independently of the verdict.
#
# THE POPULATION IS DERIVED, NEVER LISTED. This file used to name two suites. A
# hand-maintained list is the snapshot that goes stale — the same failure class one level
# up. The sweep below enumerates tracked `*.test.sh` RECURSIVELY (never a shell glob:
# `scripts/*.test.sh` is non-recursive and silently excludes `scripts/followthroughs/`)
# and classifies by SHAPE: a conditional opener whose test compares a counter the file
# itself increments against a threshold, in either bracket (`[[ … -lt … ]]`) or arithmetic
# (`(( … < … ))`) form. A suite whose floor this file cannot construct a mutant for is
# reported LOUDLY and counted — never silently skipped.
#
# THE ONE FAILURE MODE THIS FILE CANNOT REPORT ON ITSELF is a DERIVATION miss. A suite whose
# floor the sweep does not recognise never enters the population, so it is not covered, not
# deferred, and not UNCLASSIFIED either — it is simply absent, and every arm below is silent
# about it. The operator set and the syntax forms above are therefore the guard's real
# boundary, and widening them is how coverage grows. Measured: adding the arithmetic form
# moved the repo-wide population from 84 to 97 and surfaced four suites whose floors had
# never been tested.
#
# NOTHING HERE RUNS THE GUARDED SUITES TO COMPLETION. Each mutant is truncated to the
# floor block plus its threshold bindings, so this suite costs seconds and cannot be made
# slow or flaky by the batteries it guards.

export TMPDIR="${TMPDIR:-/var/tmp}"

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

passes=0
fails=0
cases=0

pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
# Deliberately NOT the mechanism this suite's own floor depends on — see the bottom.
fail() { fails=$((fails + 1)); printf '[FAIL] %s\n' "$1"; }

SUITE_TMP="$(mktemp -d "${TMPDIR}/vacuity-floor-meta.XXXXXXXX")" || {
  echo "FATAL: mktemp failed" >&2; exit 2; }
cleanup_suite() { [[ -n "${SUITE_TMP:-}" && -d "$SUITE_TMP" ]] && rm -rf "$SUITE_TMP" || true; return 0; }
trap cleanup_suite EXIT

# ---------------------------------------------------------------------------------------
# DERIVATION
# ---------------------------------------------------------------------------------------

# A suite's counter variables are exactly those it increments by one. Two shapes cover the
# corpus: `X=$((X + 1))` and `((X++))`. `grep -a` because one tracked suite carries bytes
# grep classifies as binary, and a "binary file matches" line would otherwise be parsed as
# a counter name.
#
# ONE derivation widening (#6604 PR B): a suite that SOURCES a sibling `*-harness.sh` by a literal
# `. "$DIR/<name>-harness.sh"` (or `source …`) increments its counters THROUGH that harness's ok()/no(),
# so the harness's increments count as the suite's own. Without it, the workspaces-luks suites, whose
# `pass` lives in workspaces-luks-harness.sh, could write a literal floor on an `if` and still be absent
# from the population. Deliberately narrow: only the `-harness.sh` suffix, only the suite's OWN
# directory, never a symlink. The general case (every sourced helper, e.g. the ~50 suites on
# test-helpers.sh) is NOT followed: it would move the population by an unmeasured amount.
increments_of() { # <file> -> counter names incremented in THIS file
  { grep -aoE '\b[A-Za-z_][A-Za-z0-9_]*=\$\(\( *[A-Za-z_][A-Za-z0-9_]* *\+ *1 *\)\)|\(\( *[A-Za-z_][A-Za-z0-9_]*\+\+ *\)\)' "$1" || true; } \
    | sed 's/=.*//; s/[()+ ]//g'
}
harnesses_of() { # <file> -> the sibling *-harness.sh files it sources, one path per line
  local d h srcs
  srcs="$(grep -aoE '^[[:space:]]*(\.|source)[[:space:]]+"\$\{?[A-Za-z_][A-Za-z0-9_]*\}?/[A-Za-z0-9_.-]+-harness\.sh"' "$1" || true)"
  [[ -n "$srcs" ]] || return 0
  d="$(dirname "$1")"
  printf '%s\n' "$srcs" \
    | sed -E 's|.*/([A-Za-z0-9_.-]+-harness\.sh)"$|\1|' | sort -u \
    | while IFS= read -r h; do
        if [[ -n "$h" && -f "$d/$h" && ! -L "$d/$h" ]]; then printf '%s\n' "$d/$h"; fi
      done
}
counters_of() { # <file>
  local h
  {
    increments_of "$1"
    while IFS= read -r h; do
      if [[ -n "$h" ]]; then increments_of "$h"; fi
    done < <(harnesses_of "$1")
  } | sort -u | grep -v '^$' || true
}

# Floor candidates: `-lt`/`-ge`/`-le` comparisons referencing a counter, or a variable
# derived from counters in one step (`total=$((passes + fails))`).
#
# Variables inside an arithmetic expansion appear WITHOUT a leading `$` — `$((PASS + FAIL))`
# — so the reference test matches on a WORD BOUNDARY, not on `\$VAR`. Anchoring on `$` was
# measured to drop `plugins/soleur/test/terraform-drift-step-order.test.sh`, whose only floor
# is `if [[ "$((PASS + FAIL))" -lt 6 ]]`, from the population entirely.
# (An earlier version of this comment also named `preflight-check10-suite-integrity.test.sh`.
# That was true at `origin/main` and this PR falsified it: hardening that suite added a
# `$cases`-anchored floor, so the `$`-anchored variant now finds it. Corrected rather than
# left standing — a comment citing evidence the diff itself moved is the class this repo
# calls out explicitly.)
#
# Both `[[ ]]` and `[ ]` are matched: `apps/web-platform/infra/git-data-emit.test.sh`
# writes its floor as `if [ "$total" -lt 44 ]`, and a `[[`-only pattern misses it.
# Line numbers that are INSIDE a heredoc body, so the sweep never treats generated
# fixture/stub text as suite code. Without this, a `curl` stub emitted via
# `cat > x <<'STUB'` contributes both a counter and a floor candidate, and the slice runs
# 1200+ lines of another suite's setup (measured on prod-version-drift-check.test.sh).
heredoc_lines_of() { # <file> -> one line number per line inside a heredoc body
  # The opener must not match inside `<<<`/here-strings (#10099): the match lands on the SECOND
  # `<` of `<<< 'word`, reads `'word` as a tag that never terminates, and blanks every later line
  # — a phantom span that hid a suite's own floor (#10051). Rejection is on the PREDECESSOR char:
  # a `<` can never be a tag-start char, so a match preceded by `<` is exactly the `<<<` (or
  # `<<<<`-run) mis-scan. Rejected lines are skipped outright — no corpus line mixes a `<<<`
  # trigger with a real `<<TAG` (measured over `git ls-files '*.test.sh'`), and a future line that
  # does fails loud (spurious candidate), never quiet (hidden floor).
  awk '
    /<<-?[[:space:]]*['"'"'"]?[A-Za-z_][A-Za-z0-9_]*['"'"'"]?/ && !inhd {
      if (match($0, /<<-?[[:space:]]*['"'"'"]?[A-Za-z_][A-Za-z0-9_]*/)) {
        if (RSTART > 1 && substr($0, RSTART-1, 1) == "<") next
        tag = substr($0, RSTART, RLENGTH)
        gsub(/^<<-?[[:space:]]*['"'"'"]?/, "", tag)
        inhd = 1; next
      }
    }
    inhd { if ($0 ~ "^[[:space:]]*" tag "[[:space:]]*$") { inhd = 0 } else { print NR } }
  ' "$1" 2>/dev/null || true
}

# Floor candidates. A candidate must be an actual CONDITIONAL OPENER referencing a counter:
#
#   * `if`/`elif` with a bracket test — `[[ … -lt … ]]`, `[ … -ne … ]`
#   * an arithmetic conditional — `if (( cases < 20 ))`
#
# Three narrownesses were measured and closed here, each of which silently shrank the
# population rather than reporting anything:
#
#   1. SYNTAX FORM ONLY — the operator set stays at BELOW-THRESHOLD semantics.
#      A floor says "the counter is under its minimum". That is `-lt`/`-le` and the inverted
#      `-ge` (success arm). `-gt` and `-eq` were tried and REVERTED: `-gt` is the shape of a
#      suite's FINAL EXIT GATE (`if [[ "$FAIL" -gt 0 ]]`) and `-eq` is the shape of an
#      ordinary assertion, so admitting them reported 13 "non-firing floors" that were
#      neither floors nor broken. Widening a matcher moves the error to the other side; the
#      fixtures that would have caught it all sat on the must-trip side.
#   2. SYNTAX FORM. `(( TOTAL < MIN_ASSERTIONS ))` is invisible to a bracket-only pattern.
#      19 tracked suites write their floor that way, 12 of them inside the covered scope.
#   3. COMMENTS AND HEREDOCS. A bare line match scored this file's OWN header comment
#      (`#   if [[ "$cases" -lt 75 ]]; then fail …`) as a floor, sliced 277 lines of the
#      guard's body into a mutant, and scored it FIRES off git's `fatal:` error. Requiring a
#      conditional opener and excluding heredoc bodies closes both.
#
# A suite that fails DERIVATION never reaches the mutation arm and never reaches
# UNCLASSIFIED either — `is_floor_bearing()` below is `floor_lines_of` too, so the repo-wide
# sweep and the covered population share this one pattern. That makes a too-narrow pattern the
# one failure mode this file cannot report on itself, in TWO directions, and they are bounded
# unequally:
#
#   - NARROWING (a shape that used to match stops matching) is bounded by ARM 3. Its
#     `MIN_FIRING_SUITES` is absolute and hand-ratcheted — deliberately never derived from
#     anything this file computes — so a pattern that drops existing members drives `n_fires`
#     under the ratchet and ARM 3 names it. That is the bound; ARM 11 exists but pins the
#     PROMOTED_FILES single-site seam, not this pattern. (The arms are 1, 2, 2b, 3, 4, 5,
#     5b, 5c, 7, 8, 8b, 9, 10, 10d, 10e, 11; 6 was deleted as subsumed and says so at its
#     old position. An earlier revision of this comment claimed no ARM 11 had ever existed;
#     #11899 then created one, and this corrects the record rather than leaving a claim the
#     same file's tail falsifies.)
#   - A NEW floor written in a shape the pattern never matched is bounded by NOTHING here, and
#     cannot be: it is absent from both scopes and from `n_total`, so every arithmetic
#     identity in this file still balances. Widen the pattern when you add a floor form, and
#     expect ARM 3's ratchet to be raised in the same commit.
FLOOR_OPENER_RE='^[[:space:]]*(el)?if[[:space:]]+((\[\[|\[)[^]]*(-lt|-le|-ge)[^]]*\]|\(\([^)]*(<|<=|>=)[^)]*\)\))'
floor_lines_of() { # <file> -> "lineno:text" per candidate
  local f="$1" base derived all alt hd
  base="$(counters_of "$f")"
  [[ -n "$base" ]] || return 0
  derived="$( { grep -aoE "\b[A-Za-z_][A-Za-z0-9_]*=\\\$\\(\\([^)]*\\b(${base//$'\n'/|})\\b[^)]*\\)\\)" "$f" || true; } | cut -d= -f1)"
  # `{ grep || true; }` — the BRACE form, inside the pipeline. A no-match here is a normal
  # answer (a file whose only counters are undeclared), not an error. A trailing `|| true`
  # on the whole pipeline would bind to `sort` alone and leave this exact trap open: under
  # `set -euo pipefail` a zero-match `grep` exits 1, pipefail promotes it, and `set -e`
  # kills the script AT THIS ASSIGNMENT — so the `[[ -n "$alt" ]]` guard two lines below is
  # unreachable and the suite dies closed but silent.
  all="$(printf '%s\n%s\n' "$base" "$derived" | { grep -v '^$' || true; } | sort -u)"
  alt="$(printf '%s' "$all" | paste -sd'|' -)"
  [[ -n "$alt" ]] || return 0
  hd="$(heredoc_lines_of "$f" | paste -sd',' -)"
  { grep -anE "$FLOOR_OPENER_RE" "$f" || true; } \
    | grep -aE "\b(${alt})\b" \
    | awk -v hd="$hd" -F: '
        BEGIN { n = split(hd, a, ","); for (i = 1; i <= n; i++) if (a[i] != "") skip[a[i]] = 1 }
        !($1 in skip)' || true
}

# Remembers the lines it found in FLOOR_LINES, so classify_suite does not derive them a second time.
declare -A FLOOR_LINES=()
is_floor_bearing() { FLOOR_LINES["$1"]="$(floor_lines_of "$1")"; [[ -n "${FLOOR_LINES["$1"]}" ]]; }

# The repo-wide sweep. Recursive over TRACKED files, so a new floor-bearing suite in a
# directory nobody anticipated is found rather than missed.
ALL_SUITES="$SUITE_TMP/all.txt"
git ls-files '*.test.sh' > "$ALL_SUITES"

SELF_REL="scripts/$(basename "${BASH_SOURCE[0]}")"

FLOOR_ALL="$SUITE_TMP/floor-all.txt"
: > "$FLOOR_ALL"
# A suite with no opener line at all cannot have a candidate (floor_lines_of starts from that same
# FLOOR_OPENER_RE), so one grep over the whole list drops those before the per-suite derivation.
while IFS= read -r f; do
  [[ -f "$f" ]] || continue
  # A symlink is not read-and-executed. `git ls-files` can name one, `[[ -f ]]` follows it,
  # and this walker slices the target's lines into a script it then runs.
  [[ -L "$f" ]] && continue
  # THIS FILE IS NOT ITS OWN SUBJECT. Slicing the guard into a mutant and running it
  # re-enters the whole population sweep recursively, and its verdict then depends on
  # whether $TMPDIR happens to sit inside a git checkout — measured FIRES in one location
  # and NO_FIRE in another, both wrong. Its own floor is asserted directly at the bottom.
  [[ "$f" == "$SELF_REL" ]] && continue
  is_floor_bearing "$f" && printf '%s\n' "$f" >> "$FLOOR_ALL"
done < <(xargs -r -d '\n' grep -slaE "$FLOOR_OPENER_RE" -- < "$ALL_SUITES" || true)

# COVERED scope: the directories this guard mutation-tests. `plugins/soleur/scripts/`
# joined for #8159 (precommit-guard.test.sh): its floor is a literal bound adjacent
# to the test (`PRECOMMIT_MIN_ASSERTIONS=25` (was 30 before #8306/ADR-245 retired the hand-ported mirror arms; the SHAPE this sentence describes is unchanged) then `(( CASES < … ))`), reported by a
# direct printf + exit 1 rather than through fail(), so it is mutant-CONSTRUCTIBLE
# and scores FIRES — the covered-bar shape. The directory's only other suite
# (taste-profile-update.test.sh) is not floor-bearing, so widening adds exactly
# one file to the battery. This is the "cover it" arm of ARM 4's prescribed fix.
COVERED_DIRS='^(scripts/|plugins/soleur/test/|plugins/soleur/scripts/)'

# DEFERRED scope: an EXPLICITLY DECLARED directory ledger. These carry floors this PR does
# not mutation-test — `apps/web-platform/infra/` is a different subsystem with its own
# runner (`run-registered-suites.sh`) — but they are counted, not forgotten.
#
# DECLARING these is load-bearing and was a real defect when it was not. The first version
# derived DEFERRED as "everything that is not COVERED", which makes
# `covered + deferred == total` an IDENTITY BY CONSTRUCTION: the two sets partition the
# same list, so the sum always equals the total and the arm can never fail. Caught by
# mutation — adding a floor-bearing suite under `apps/cla-evidence/scripts/` (a directory
# in neither scope) left the guard GREEN. With the ledger declared, that suite lands in
# UNCLASSIFIED and the guard reddens naming the file, which is the entire point.
DEFERRED_DIRS='^(apps/web-platform/infra/|apps/web-platform/scripts/|apps/web-platform/test/infra/|\.claude/hooks/|plugins/soleur/skills/[^/]+/test/)'

# THE PER-FILE PROMOTION SEAM (#7585, built by #7104 PR-B).
#
# ARM 5c's own note records that #7552 raised MAX_DEFERRED 46 -> 47 for exactly one file,
# against that arm's instruction, and states: "Do NOT treat this bump as precedent for the next
# one — the correct response to a second occurrence is to build the seam, not to add another
# line here." This is the second occurrence, so this is the seam.
#
# Why it was needed: both sanctioned outs are directory-granular. "Cover it" by adding one file
# to COVERED_DIRS leaves its directory in DEFERRED_DIRS and trips ARM 5's double-count check;
# "promote its directory" is blocked by the per-scope construction ratchet that does not exist
# yet. A file listed here is moved from the deferred ledger into the covered scope INDIVIDUALLY,
# so it is mutation-tested like any covered suite — it is a promotion, not an exemption, and it
# makes the ledger SHRINK rather than the ratchet grow.
#
# Anchored with ^...$ per entry so a path cannot be promoted by prefix accident.
# The five #12867 J-a suites (bridge-run-bodies, teardown and write-ssh-config under .github/actions/cf-tunnel-ssh-bridge/,
# which is in neither scope, and bastion-ssh-host-key and scripts/jump-dial-probe under the deferred infra tree) added by
# PR #13684. Each floor is a literal bound reported by printf + exit 1, and this gate measured all five FIRE under
# neutered assertion machinery (review 2026-12-08). PROMOTED, so the ledger stays at 47.
# `inngest-rls/apply-inngest-rls-workflow.test.sh` added by #6488 — the RLS apply workflow's
# shape guard, which gained its FIRST anti-vacuity floor in that PR (the suite lost 25 of its 40
# checks when the dev half was retired, and a hand-edited cleanup of that size is exactly the
# edit a miscount hides in). PROMOTED, not deferred, and not by raising MAX_DEFERRED — the
# ledger is shrink-only and this gate's own message says to cover it or promote its directory.
# Promoting the FILE is the narrower of the two: `apps/web-platform/infra/` holds 100+ suites and
# a directory-wide move needs the per-scope ratchet in #7585 first. It meets the covered bar on
# all three grounds: the floor is `-lt` over `PASS + FAIL` so a neutered assertion machinery
# drives it to 0 and it FIRES; it reports via `printf` + `exit 1` rather than through the
# `assert()` it backstops (ADR-193); and its threshold is a literal adjacent to the `if`, so the
# mutant is CONSTRUCTIBLE. All three were measured during that PR's review — the floor was
# written `-ne` first, which this sweep's population regex does not match, so the suite was
# invisible here on the same two counts as the monitor-supersede entry above (shape, and its
# directory not being in COVERED_DIRS).
# `inngest-dedicated-host-classify.test.sh` added by #7674 — a dedicated-host probe-consumer suite
# under a deferred directory. Its floor is an exact-count bound (`PASS -lt <n>`, no slack) that
# reports via a direct `echo` + `exit 1` rather than through the suite's own `assert` helper, so
# neutering the assertion machinery cannot disarm it; the guard's harness measures it FIRES. This
# promotion SHRINKS the ledger 48 -> 47 rather than raising the ratchet, which is the outcome the
# failure message asks for.
# `arm-heartbeats.test.sh` added by #7587 — a heartbeat-arming suite under a deferred directory.
# Its floor (`ASSERT_FLOOR`, a literal bound adjacent to the test) is mutant-CONSTRUCTIBLE and
# measured FIRES under neutered assertion machinery, so this is a promotion that buys real
# mutation coverage rather than an exemption that moves a number.
# `pages-build-identity-probe.test.sh` added by #7640 PR2 — the build-identity probe's suite,
# under a deferred directory. Its floor (`MIN_ASSERTIONS`, a literal bound) is emitted by a direct
# `echo` + `exit 1` and NOT dispatched through the suite's own pass()/fail(), so the one-line edit
# that disarms every assertion cannot disarm the floor that backstops them. Measured: neutering
# pass()/fail() to no-ops leaves `ASSERTED` at 0 and the floor FIRES (`only 0 assertions ran,
# floor is 14`, rc 1). It also carries a passes+fails==asserted reconciliation, so a stalled
# counter cannot satisfy it. Promotion, not exemption: the ledger SHRINKS 48 -> 47.
# `origin-tls-probe.test.sh` added by #10479 (ADR-321) — the origin TLS probe's suite, under a deferred
# directory. Its floor (`MIN_ASSERTIONS`, a literal bound) is emitted by a direct `echo` + `exit 1`
# and NOT dispatched through the suite's own pass()/fail(); `ASSERTED` is a separate counter that
# both helpers increment, so neutering them leaves it at 0 and the floor FIRES, and a
# passes+fails==asserted reconciliation catches a stalled counter. The same shape as
# `pages-build-identity-probe.test.sh` above. Promotion, not exemption: the ledger does not grow.
# `apex-single-node-replace.test.sh` added by #7640 — the guard keeping the ADR-194 apex
# cutover on ONE Terraform resource address, so core supplies the Delete->Create ordering.
# Promoted rather than deferred: its floor is an exact cardinality split into `-lt`/`-gt`
# halves reported through a direct printf, which is the shape this meta-guard can actually
# mutation-test, and the property it protects is a live-apex outage class.
#
# `provision-hetzner-characterization.test.sh` added by #8287 — the characterization safety net
# for the provision-hetzner refactor onto the shared operator-script library, under a deferred
# directory. Promoted rather than deferred, and the ratchet deliberately NOT raised: its floor
# (`FLOOR`, a literal bound) reports through a direct `printf` + `exit 1` rather than through the
# suite's own pass()/fail(), so the one-line edit that disarms every assertion cannot disarm the
# floor that backstops them, and it carries a pass+fail conservation check beside it. This
# promotion SHRINKS the ledger 48 -> 47, which is the outcome the failure message asks for.
# `.github/actions/infra-credentials/infra-credentials.test.sh` added by #8209 — the executable
# test for the tiered Terraform credential loader (ADR-241). It lives under `.github/actions/`,
# a directory in NEITHER scope, so without this line it lands in UNCLASSIFIED and reddens the
# closure arm by name, which is exactly what it did. Promoted rather than deferred, and the
# ratchet deliberately not raised. It meets the covered bar on all three grounds: the floor is
# `-lt` over a real assertion count and it APPENDS to `FAILURES`, which is what the verdict
# reads, so its non-zero exit is the floor firing rather than an accident of the ledger
# reconciliation; it also reports via a direct `printf` to stderr rather than through the
# `pass()`/`fail()` pair it backstops (ADR-193); and BOTH its operands (`SELFTEST_PASSES=1`,
# `MIN_ASSERTIONS=34`) are literals on the lines immediately above the `if`, so this guard's
# mutant is CONSTRUCTIBLE. That last one was a real defect first: the subtrahend was originally
# a name bound ~200 lines up at the instrument self-test, which is unbound in the mutant slice,
# so the mutant died at `set -u` and the floor would have scored CONSTRUCTION rather than FIRES.
# `.claude/hooks/prod-write-defer-gate.test.sh` gained its first floor in #8486 (Guard 3 of the
# operator-ack defer rule: 218 assertions across the arm table x eight invocation shapes and seven
# hook mutations). Under a deferred directory, so promoted individually rather than deferred, and
# the ratchet deliberately not raised: the floor is a literal (`-lt 218`) on the `if` itself,
# reports through a direct `printf` + `exit 1` rather than through the suite's PASS/FAIL counters,
# so its mutant is constructible and a neutered counter cannot disarm it. This promotion SHRINKS
# the ledger 48 -> 47.
# `inngest-boot-emitter.test.sh` added by #6500 — the dedicated inngest host's boot emitters
# (the Better Stack phone-home and, since #6500, the Sentry soleur-boot-emit). The review added
# section floors (must-PASS case count, mutation-row count, verdict count), each a literal adjacent
# to its `if` and reported via `printf` + `exit 1`, never through the suite's `assert`. Promoted,
# not deferred: the ledger stays at its ratchet instead of growing.
# Its mutation battery is promoted alongside it and for the same reason -- it carries the
# identical floor shape. Promoting BOTH is what keeps the deferral ledger flat: adding a
# floor-bearing suite under a deferred directory grows that ratchet, and the ratchet is not
# a number to raise.
#
# `ssl-full-mitigation.test.sh` added by #7749 — the guard on the Cloudflare config rule
# holding the apex off HTTP 526 while the GitHub Pages origin cert sits expired. Its floor is
# an exact cardinality split into `-lt` and `-gt` halves (no slack), reported via a direct
# `printf >&2` + `exit 1`, never through the suite's own `fail()`, so neutering the assertion
# machinery cannot disarm it — and the suite additionally carries a positive control that
# drives `pass()`/`fail()` once and requires both counters to move, which is what catches a
# neutered `fail()` that an exact-count floor alone cannot see. Promotion, not exemption: it
# is mutation-tested like any covered suite. Ledger arithmetic re-derived after merging
# origin/main (which promoted pages-build-identity-probe in the same window): this suite
# ADDS one floor-bearing file to a deferred directory and its promotion removes it again,
# so the ledger returns to MAX_DEFERRED rather than growing. An earlier revision of this
# comment said "48 -> 47", which was true of my branch alone and not of the merge.
# `.claude/hooks/monitor-supersede-guard.test.sh` added by #7760 — the
# monitor-lifetime hook pair. Promoted rather than deferred: its floor was
# previously written `-ne`, a shape this sweep does not match, so the suite was
# invisible here on two counts (shape, and `.claude/hooks/` not being in
# COVERED_DIRS). Rewriting the floor as `-lt` fixed the first; this line fixes
# the second for this file. The directory-wide fix needs a per-scope ratchet
# first — see #7585.
# `apps/cla-evidence/test/ccla-add.test.sh` added by #3210 — the write-side
# half of the Corporate CLA contribution-triggered entry gate. Promoted rather
# than deferred for the same reason as the two entries above: it is
# floor-bearing, its floor is mutation-testable (printf + exit 1, not routed
# through the suite's own fail()), and the deferral ledger is shrink-only, so
# deferring it would grow a set that is only allowed to shrink. Its directory
# `apps/cla-evidence/scripts/` is not in COVERED_DIRS and a directory-wide fix
# needs a per-scope ratchet first — see #7585.
# `.claude/hooks/incident-sandbox-coverage.test.sh` added by #7804 — the guard
# keeping hook-suite telemetry out of the operator's live incident ledger.
# Promoted rather than deferred for the same reason as the monitor-supersede
# entry above: it is floor-bearing, its floor is mutation-testable, and leaving
# it deferred would grow the shrink-only ledger. The directory-wide fix for
# `.claude/hooks/` still needs a per-scope ratchet — see #7585.
# `apps/web-platform/infra/pr5-anchor-integrity.test.sh` added by #7640 PR5 — the
# guard pinning the cutover runbook's cited anchors at HEADING position with an
# exactly-one count. Promoted, not deferred, on the same three grounds as the
# entries above: it is floor-bearing (MIN_ASSERTIONS=12), its floor is emitted by
# `printf` + `exit 1` rather than through the `fail()` it backstops (ADR-193) so
# it survives a neutered assertion machinery, and its bound is a literal adjacent
# to the test, so it is mutant-CONSTRUCTIBLE. Measured before promotion: 11/11
# mutants caught with a green control, 14 passed / 15 assertions against the
# floor of 12. Deferring it would have grown a shrink-only ledger for a suite
# that meets the covered bar — which is the outcome this ratchet exists to
# prevent, not to record.
# `apps/web-platform/infra/git-data-nftables-syntax.test.sh` added by #7772 — the syntax gate on
# git-data's metadata-egress ruleset. PROMOTED, not deferred, and the choice is the one this
# gate's own FAIL message prescribes ("cover it, or promote its directory into COVERED_DIRS — do
# NOT raise this number"): promoting the FILE is the narrower of the two, since
# `apps/web-platform/infra/` holds 100+ suites and moving the whole directory into COVERED_DIRS
# is the change #7585 says needs a per-scope ratchet first. The suite qualifies: its floor is
# `-lt` over `passes + fails`, so a neutered assertion machinery drives it to 0 and the floor
# FIRES — and it carries an instrument self-test that exits 1 on a neutered helper before the
# floor is even reached.
# `apps/web-platform/scripts/run-migrations-schema-probe.test.sh` added by #7795 — the suite gained
# its FIRST anti-vacuity floor there, which is what put it in this population at all. PROMOTED, not
# deferred, and not by raising MAX_DEFERRED: this gate's own FAIL message says "do NOT raise this
# number", and its ledger is shrink-only, so deferring a suite that meets the covered bar would grow
# a set that is only allowed to shrink — the outcome this ratchet exists to prevent. Promoting the
# FILE is the narrower of the two prescribed moves; `apps/web-platform/scripts/` stays deferred.
# Measured before promotion, on the as-written suite: control GREEN (5/5); `pass()` neutered to a
# no-op -> floor FIRES (`only 0 assertion(s) passed; expected >= 5`, exit 1); the #7795 arm deleted
# -> floor FIRES (`only 4`, exit 1); and the ADR-193 case, `fail()` neutered WITH a genuine defect
# present (`--no-tags` stripped from run-migrations.sh) -> still exit 1, because the floor is emitted
# by `printf` + `exit 1` and never routed through the `fail()` it backstops. Its bound is a literal
# adjacent to the test, so it is mutant-CONSTRUCTIBLE.
# `apps/web-platform/infra/zot-disk-heartbeat-redaction.test.sh` added by #7500 — the Guard 1
# behavioural suite for the registry heartbeat's producer-side redaction. PROMOTED, not deferred,
# and for the reason the sibling entries give: this gate's own FAIL message says "cover it, or
# promote its directory into COVERED_DIRS — do NOT raise this number", the ledger is shrink-only,
# and deferring a suite that MEETS the covered bar would grow a set that is only allowed to
# shrink. Promoting the FILE is the narrower move; `apps/web-platform/infra/` stays deferred.
# It qualifies on all three counts: (a) its floor is `-lt` over `$CASES`, so a neutered assertion
# machinery drives the count to 0 and the floor FIRES rather than passing vacuously; (b) it
# carries a dispatch self-test — per-helper `USED_*` counters that exit 1 before the floor is
# even reached, so a wrapper that never runs is caught ahead of the count; (c) its bound is a
# literal adjacent to the test, so it is mutant-CONSTRUCTIBLE. Measured at promotion: 28/28 with
# 14 assertions driven RED before the fix, and a fixture non-vacuity control of its own.
# `apps/web-platform/infra/workspaces-luks-host-token-refresh.test.sh` added by #8632 — the gate on
# the boot-token delivery path (luks-monitor-token-refresh.sh +
# terraform_data.luks_monitor_token_install). PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED, for the reason the
# sibling entries give: the ledger is shrink-only. It qualifies on all three counts: (a) its floor
# is `-lt` over the `pass` count the suite accumulates, emitted by `printf` + `exit 1` (ADR-193);
# (b) it drives ok()/no() once each before any assertion and exits 2 unless both counters moved;
# (c) MIN_ASSERTIONS is a literal on the line directly above its `if`.
# `apps/web-platform/infra/web-zot-consumer-probe.test.sh` gained an assertion floor in #7258 (the list contract,
# Guards 1-2), which grew the ledger 47 -> 48 and reddened ARM 5c. PROMOTED as a FILE, not deferred, and not by
# raising MAX_DEFERRED (the ledger is shrink-only; the gate's own FAIL message says "do NOT raise this number").
# It qualifies on all three counts: (a) the floor is `-lt` over `PASS + FAIL`, emitted by `printf` + `exit 1`
# (ADR-193), so a neutered assert() that stops counting fires it; (b) an instrument self-test drives assert()
# with a condition that must FAIL and exits 1 unless the FAIL counter moved, so an always-passing assert() never
# reaches the count; (c) MIN_ASSERTS is a literal on the line directly above its `if`. Measured by the #7258
# mutation batteries: assert() disarmed two ways, both exit 1 with no FAIL rows (the self-test and the floor).
# `apps/web-platform/infra/web-probes-token-rotation.test.sh` added by #8705 — Guards 1-3 of the
# web_probes token rotation (consumer census, create_before_destroy, the rotation verifier).
# PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED (the ledger is shrink-only). It
# qualifies on the same three counts as the #8632 entry above: `-lt` floor over its own `pass`
# count via printf + exit 1; an ok()/no() self-test that exits 2 unless both counters moved (plus a
# pass+fail==cases reconciliation); MIN_ASSERTIONS a literal directly above its `if`.
# `apps/web-platform/infra/git-data-store-device-census.test.sh` and
# `apps/web-platform/infra/git-data-bootstrap-store-verify.test.sh` added by #8211 — Guard 1 and
# Guard 2 of the git-data LUKS-at-birth payload. PROMOTED as FILES, not deferred, and not by
# raising MAX_DEFERRED: this gate's own FAIL message says "do NOT raise this number", the ledger
# is shrink-only, and deferring suites that MEET the covered bar would grow a set that is only
# allowed to shrink. Promoting the files is the narrower of the two prescribed moves;
# `apps/web-platform/infra/` stays deferred, per the #7772 reasoning above.
# Both qualify on all three counts, measured on the as-written suites (2026-09-23):
#   (a) the floor is `-lt` over a count the suite itself accumulates — census over MUTANTS_RUN,
#       bootstrap-store-verify over its assertion call sites — so a neutered assertion machinery
#       drives the count down rather than passing vacuously;
#   (b) each carries an instrument self-test that exits 1 BEFORE the floor is reached: with
#       `pass()` neutered to a no-op, census exits 1 on `FAIL INSTRUMENT: pass()/fail() self-test
#       read "0 1 1", expected "1 1 1"` and bootstrap-store-verify on `FAIL CANARY: pass()/fail()
#       did not each move their counter by one` (control GREEN for both: 76/0 with 11 mutants, and
#       121/0);
#   (c) each bound is a literal adjacent to the test, so it is mutant-CONSTRUCTIBLE — raising
#       MUTANT_FLOOR 11 -> 999 fires `FAIL MUTANT FLOOR: only 11 mutants executed`, and raising
#       MIN_ASSERTIONS 90 -> 999 fires `FAIL: ran only 121 assertion call sites`. Both report via
#       `printf` + `exit 1` rather than through the `fail()` they backstop (ADR-193), so they
#       survive a neutered assertion machinery.
# `apps/web-platform/scripts/sentry-monitors-audit.test.sh` added by #7997 — the suite gained its
# FIRST anti-vacuity floor there (review round two), which is what put it in this population at
# all. The file had previously carried a deliberate no-floor note citing this gate and #7585; that
# note is superseded, because the measured reason for adding the floor was concrete: neutering
# `pass()`/`fail()` to `:` made the suite print "Results: 0 passed, 0 failed" and exit 0 — green
# having asserted nothing. PROMOTED, not deferred, following the sibling entry
# `run-migrations-schema-probe.test.sh` in this same directory: the FILE is the narrower of the two
# prescribed moves, the ledger is shrink-only, and `apps/web-platform/scripts/` stays deferred.
# Measured at promotion on the as-merged suite: control GREEN (51/51); `pass()` neutered to a no-op
# -> rc=1 with `FATAL: verdict helpers cannot conclude — pass 0->0 (want +1)`; and the ADR-193 case,
# `fail()` neutered WITH a real defect present -> still rc=1 (`fail 0->0`), because the harness
# self-test and the floor are both emitted by `printf` + `exit 1` and neither is routed through the
# helpers they backstop. Both fire BEFORE the count is even reached. Its bound (47) is a literal
# adjacent to the test, so it is mutant-CONSTRUCTIBLE.
# The five `apps/web-platform/infra/` harnesses below were given (or, for `resend-inbound-bootstrap`,
# born with) their FIRST anti-vacuity floor by #7898 §2 (PR #8073): `disk-monitor`, `resource-monitor`,
# `container-restart-monitor`, `cron-egress-firewall`, `resend-inbound-bootstrap`. PROMOTED, not
# deferred, on the same grounds as every sibling entry: the ledger is shrink-only and this gate's
# own FAIL message says "cover it … do NOT raise this number". Each qualifies: the floor is `-lt`
# over an INDEPENDENT row total (`$TOTAL`, or `$((PASS + FAIL))` for the firewall suite), emitted
# by `printf '[FATAL] anti-vacuity floor: only %d …'` + `exit 1` and never routed through the
# `pass()`/`fail()` it backstops (ADR-193); the bounds (15 / 15 / 29 / 236 / 6) are literals adjacent
# to the test, so every mutant is CONSTRUCTIBLE. Measured at review: deleting the sole reader row of
# `curl_violations` in the crm harness had gone 24/24 green before the floors landed, which is the
# defect the floors close; the PR's 30-mutant battery (landing/restore `cmp`-verified) is the
# evidence they fire.
# `apps/web-platform/infra/git-data-ownership.test.sh` added by #8043 (Guard 3) — the git
# account cannot rewrite its own SSH authorization map or the hook that fences it. PROMOTED,
# not deferred, on the grounds every sibling entry gives (this gate's own FAIL message: "cover
# it, or promote its directory … do NOT raise this number"; the ledger is shrink-only). It
# qualifies: its floor is `-lt` over `passes + fails + SKIPPED` and is emitted by `printf` +
# a direct `FAILURES+=` append the verdict reads (ADR-193), never through `fail()`. Measured
# before promotion on the static arm: control GREEN (rc=0); `pass()` neutered -> floor FIRES
# (re-measured at the #8052 review on the 39-floor suite: `only 10 assertions ran/declared,
# floor is 39`, exit 1 — the 10 are the declared docker-skipped runtime rows); `fail()`
# neutered WITH model rows deleted -> floor FIRES. Bound is a literal adjacent to the test.
# `apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh` gained its FIRST floor in the
# #7946 review (the AC13 retarget added behavioural rows; a suite of 113 rows with none had passed
# "0 failed" over an extraction that could match nothing). PROMOTED, not deferred, for the reason
# every sibling entry gives: the FAIL message says "do NOT raise this number", the ledger is
# shrink-only, and the FILE is the narrower of the two prescribed moves. It qualifies: the floor is
# `-lt` over `pass + fail` (a neutered ok()/no() drives it to 0 and it FIRES), emitted by `printf` +
# `exit 1` and never through the helpers it backstops, with a literal bound adjacent to the test.
# Measured at promotion: control GREEN (113/113); floor raised to 99999 on a copy -> rc=1 with the
# `[FATAL] only 113 assertions ran; floor is 99999` sentinel.
# postgrest-reload-schema.test.sh (#8028 review): promoted rather than deferred. Its floor is
# a direct printf + exit over the as-written case count (24), sits beside a pass()/fail()
# self-test that reports the same way, and lives in a deferred directory only because the
# sibling schema-probe suite it mirrors was promoted the same way. Ledger returns to
# MAX_DEFERRED rather than growing.
# `plugins/soleur/skills/agent-browser/test/playwright-mcp-redact-proxy.test.sh` added by #7980 — the
# guard-contract suite for the stdio redacting proxy in front of @playwright/mcp (53 one-edit
# mutants, an executable .mcp.json row, P6 parity). PROMOTED, not deferred, beside its sibling
# `redact-a11y-snapshot.test.sh` and for the reason every entry above gives: this gate's FAIL message
# says "cover it … do NOT raise this number" and the ledger is shrink-only. It qualifies: the floor is
# `-lt` over `$cases` (an independent per-row counter, with a `pass + fail == cases` conservation
# identity checked first and an exact mutant / mutation-row count beside it), emitted by `printf
# '[FATAL] …'` + `exit 1` and never routed through the `ok()`/`bad()` it backstops (ADR-193); an
# instrument self-test drives both helpers once and exits 1 before any real row if either counter
# fails to move; a helper-control block drives the verdict-owning helpers it names (the assert_*
# family, `red`, `leaks`, `started`, `delivered_ok`, `mutant`) with an input each must REJECT.
# Measured at the #7980 review round: `red`, `leaks`, `started` and `delivered_ok` each neutered
# on a copy -> `HELPER CONTROL BROKEN`, rc=1 (runs/suite-helper-neuter-review-round.txt); after
# the relay rebuild and stub reaper control GREEN (281/281, 55 mutants, rc=0; runs/suite-relay-rebuild.txt);
# after the one-row escaped-tree fix GREEN (284/284, 56 mutants; runs/suite-advisor-onerow.txt).
# Bound (284) is a literal adjacent to the test,
# so it is mutant-CONSTRUCTIBLE.
# `apps/web-platform/infra/git-data-flag-precheck.test.sh` and `apps/web-platform/infra/git-data-root-key.test.sh`
# added by #8189 — the fail-closed GIT_DATA_STORE_ENABLED read (Guard 1) and the git-data root-key
# root's drift-guards. Both are NEW floor-bearing suites in a deferred directory, which grew the
# ledger 47 -> 49 and reddened ARM 5c. PROMOTED, not deferred, and not by raising MAX_DEFERRED, for
# the reason every sibling entry gives (the FAIL message: "cover it … do NOT raise this number"; the
# ledger is shrink-only), so the ledger returns to 47. Each qualifies: the floor is `-lt` over an
# independent count (`passes + fails + SKIPPED` / `$cases`), emitted by `printf` + `exit 1` and never
# routed through the pass()/fail() it backstops (ADR-193); each carries an instrument self-test and
# a mutant_red self-test that exit 1 before the floor; the bound is a literal adjacent to the test,
# `.claude/hooks/follow-through-directive-gate.test.sh` added by #7490 — the gate learned to name a
# CODE FENCE as the cause when a directive parses to an empty `script=`, and the suite gained the
# ADR-193 accounting identity and a MIN_ASSERTIONS floor it had NEITHER of (before that, deleting
# cases from it summarised green). That NEW floor in a deferred directory grew the ledger 47 -> 48
# and reddened ARM 5c. PROMOTED, not deferred, and not by raising MAX_DEFERRED, for the reason every
# sibling entry gives and the FAIL message states outright ("cover it … do NOT raise this number";
# the ledger is shrink-only), so the ledger returns to 47. It qualifies on the covered-bar shape:
# the floor is `-lt` over an independent count (`$TOTAL`, incremented at the assert call sites),
# emitted by `printf` + `exit 1` and never routed through the pass()/fail() counters it backstops
# (ADR-193), preceded by the conservation identity `PASS + FAIL == TOTAL` reported the same way; and
# the bound is a literal adjacent to the test (`MIN_ASSERTIONS=20`), so the mutant is CONSTRUCTIBLE.
# Verified by this guard's own per-file membership pin rather than by assertion.
#
# so the mutant is CONSTRUCTIBLE. Measured at promotion with this guard's own build_mutant +
# classify_mutant: git-data-flag-precheck FIRES (`only 0 mutants executed, floor is 8`, rc 1).
# git-data-root-key scored CONSTRUCTION while its floor read `_floor=$ASSERT_FLOOR_BASE` + a
# `[[ … ]] &&` rebinding (the backward slice stops at the non-assignment, so the thresholds were
# unbound); with the two literals and one arithmetic `_floor=` assignment contiguous above the `if`
# it FIRES (`[FATAL] assertion floor: only 0 assertion(s) ran`). The per-file PROMOTED_FILES membership
# pin (after ARM 1) keeps both honest: each must stay floor-bearing, covered, and FIRES.
# `apps/web-platform/infra/inngest-luks-cutover.test.sh` added by #6894 (RETIRED with the cutover trio, #10112: the file
# is deleted and its PROMOTED_FILES entry with it; the history below stays) — the on-host blue-green
# LUKS cutover FSM's suite, a NEW floor-bearing file in a deferred directory, which grew the ledger
# 47 -> 48 and reddened ARM 5c. PROMOTED, not deferred, and not by raising MAX_DEFERRED, for the
# reason every sibling entry gives (this gate's own FAIL message: "cover it … do NOT raise this
# number"; the ledger is shrink-only), so the ledger returns to 47. It qualifies on all three
# counts: the floor is `-lt` over `$executed`, a counter INDEPENDENT of the pass/fail split that
# both `ok()` and `no()` increment, so a neutered verdict machinery drives it to 0; it is emitted
# by `printf '[FATAL] assertion floor: …'` + `exit 1` and never routed through the `ok()`/`no()` it
# backstops (ADR-193), and a `${#FAILED[@]} != $fail` ledger reconciliation sits beside it on the
# same terms; and the bound (`_floor=96`) is a literal on the line above the `if`, so the mutant is
# CONSTRUCTIBLE. The suite additionally runs an instrument self-test that drives both helpers once
# and exits 2 before any real row if either counter fails to move.
# `plugins/soleur/skills/constraint-scaffold/test/bite-proof.test.sh` and
# `plugins/soleur/skills/constraint-scaffold/test/parity.test.sh` added by #8288 — the install-time
# bite-proof suite (NEW) and the template<->dogfood parity suite (which gained its first floor), two
# floor-bearing files in a deferred directory that would have grown the ledger 47 -> 49 and
# reddened ARM 5c. PROMOTED, not deferred, and not by raising MAX_DEFERRED, for the reason every
# sibling entry gives. Each qualifies: the floor is `-lt` over `$cases`, an independent per-row
# counter incremented at the CALL SITE (never inside ok()/bad() or pass()/fail()) with a
# `pass + fail == cases` conservation check ordered before it; it is emitted by
# `printf '[FATAL] anti-vacuity floor: …'` + `exit 1` and never routed through the verdict helper
# it backstops (ADR-193); and the bounds (`TOOLCHAIN_FREE_MIN_ASSERTIONS=…`/`MIN_ASSERTIONS=…`,
# `MIN_ROWS=10`) are literals in the file, so the mutant is CONSTRUCTIBLE.
# `plugins/soleur/skills/archive-kb/test/archive-kb-partial-run.test.sh` added by #8416 — pins the
# partial-run warning in archive-kb.sh (the script derives ONE slug per run, so a feature whose plan
# and spec carry different slugs archives one and silently leaves the other, exit 0). A NEW
# floor-bearing suite in a deferred directory, which grew the ledger 47 -> 48 and reddened ARM 5c.
# PROMOTED, not deferred, and not by raising MAX_DEFERRED, for the reason every sibling entry gives
# (this gate's own FAIL message: "cover it … do NOT raise this number"; the ledger is shrink-only),
# so the ledger returns to 47. It qualifies on all three counts: the floor is `-lt` over `$cases`,
# a counter incremented at the CALL SITE and never inside pass()/fail(), with the
# `PASS + FAIL == cases` conservation identity ordered before it; both are emitted by
# `printf '[FATAL] …'` + `exit 1` and never routed through the verdict helpers they backstop
# (ADR-193); and the bound (`MIN_ASSERTIONS=6`) is a literal adjacent to the `if`, so the mutant is
# CONSTRUCTIBLE. An instrument self-test drives both helpers once and exits 2 before any real row if
# either counter fails to move.
# `apps/web-platform/infra/web-1-host-key-local.test.sh` added by #7226 (ADR-237) — evaluates the
# REAL local.web_1_ssh_host_key HCL expression with `terraform console` against fixture pin files
# and requires the bash writer twin to agree. A NEW floor-bearing suite in a deferred directory,
# which grew the ledger 47 -> 48 and reddened ARM 5c. PROMOTED, not deferred, and not by raising
# MAX_DEFERRED, for the reason every sibling entry gives (this gate's own FAIL message: "cover it …
# do NOT raise this number"; the ledger is shrink-only), so the ledger returns to 47. It qualifies:
# the floor is `-lt`-shaped (`(( cases < FLOOR ))`) over `cases`, a counter incremented at the CALL
# SITE and never inside ok()/no(); the `pass + fail == cases` conservation identity is ordered
# before it; both are emitted by `printf '[FATAL] …'` + `exit 1`, never through the verdict helpers
# (ADR-193); and the bound (`FLOOR=23`) is a literal directly adjacent to the `if`, so the mutant is
# CONSTRUCTIBLE and FIRES.
# `apps/web-platform/infra/canary-bundle-claim-check.test.sh` gained its FIRST anti-vacuity floor in
# #8372 — a `TESTS_RUN -lt 14 || TESTS_RUN != TESTS_PASSED + TESTS_FAILED` conservation check added
# alongside the suite's new loopback-HTTP capability probe (a suite that silently ran nothing would
# otherwise read as a clean 0/0 pass). The NEW floor in a deferred directory grew the ledger
# 47 -> 48 and reddened ARM 5c. PROMOTED, not deferred, and not by raising MAX_DEFERRED, for the
# reason every sibling entry gives (the FAIL message: "cover it … do NOT raise this number"; the
# ledger is shrink-only), so the ledger returns to 47. It qualifies: the floor is `-lt` over
# `$TESTS_RUN`, a counter incremented at the CALL SITES and never inside a verdict helper, with the
# `run == passed + failed` conservation identity in the same `if`; it is emitted by `echo >&2` +
# `exit 2` and never routed through a verdict helper (the suite has none — ADR-193); and the bound
# (14) is a literal adjacent to the test, so the mutant is CONSTRUCTIBLE. Its message carries the
# sentinel vocabulary (`assertion floor` / `assertions ran`) deliberately — the mutant oracle maps
# a bare `FATAL:` + rc=2 to CONSTRUCTION, and this file's floor would have scored unconstructible on
# its first wording.
# (`inngest-boot-emitter` entered the same list via main while this branch was in flight —
# the alternation below is the union of both additions.)
# `apps/web-platform/infra/templatefile-bare-dollar-guard.test.sh` (#8417),
# `apps/web-platform/infra/registry-luks-launch-gate.test.sh` (#8408 b) and
# `apps/web-platform/infra/inngest-host-state-workflow-guard.test.sh` (#8449 UC2) and
# `apps/web-platform/infra/registry-luks-escrow.test.sh` (#8408 c), plus
# `apps/web-platform/infra/private-nic-guard.test.sh` (#8408 b, its new floor) — five
# floor-bearing suites in a deferred directory, which would have grown the ledger 47 -> 52 and
# reddened ARM 5c. PROMOTED, not deferred, and not by raising MAX_DEFERRED (the ledger is
# shrink-only). Each floor is `-lt` over a counter incremented at the CALL SITE (`cases`/
# `files_scanned`, or PASS+FAIL for the workflow guard), emitted by `printf '[FATAL] …'` +
# `exit 1` and never through the verdict helper it backstops (ADR-193), with the bound a literal on
# the line directly above its `if`, so the mutant is CONSTRUCTIBLE. Each suite also runs an
# instrument self-test that exits 2 before any real row if its helpers misreport.
# `apps/web-platform/infra/cloud-init-inngest-zot-pull-mutation.test.sh` (#8539) — the zot-pull /
# NIC-G1 mutation battery gained its FIRST anti-vacuity floor when the #8539 rows landed (before
# it, deleting a row left `N/N mutants killed`, exit 0). A floor-bearing suite in a deferred
# directory would have grown the ledger 47 -> 48 and reddened ARM 5c. PROMOTED, not deferred, and
# not by raising MAX_DEFERRED (the ledger is shrink-only). The floor is `(( TOTAL < … ))` over a
# counter incremented at the CALL SITE (each case_mutate/case_must_pass/harness row), emitted by
# `printf '[FATAL] anti-vacuity floor: only …'` + `exit 1` and never through the PASS/FAIL tally it
# backstops (ADR-193), with the bound (`BATTERY_MIN_ROWS=46`, the measured row count of a green run)
# a literal on the line directly above its `if`, so the mutant is CONSTRUCTIBLE.
# `apps/web-platform/infra/inngest-nic-wait.test.sh` (#8539) — executes the RENDERED
# soleur-inngest-nic-wait helper against stub ip/networkctl/emitters plus the Guard 2 mutation
# battery. A NEW floor-bearing suite in a deferred directory, which would have grown the ledger by
# one and reddened ARM 5c. PROMOTED, not deferred, and not by raising MAX_DEFERRED (the ledger is
# shrink-only). Its floors are `-lt` over `cases` (incremented at the ck()/row CALL SITE, never
# inside pass()/fail()) and `rows_run`, with a `PASS + FAIL == cases` conservation check and a
# declared-scenario-count equality beside them; each is emitted by `printf '[FATAL] anti-vacuity
# floor: …'` + `exit 1`, never through the verdict helpers (ADR-193), and each bound
# (`MIN_SCENARIO_CHECKS=382`, `MUT_EXPECTED_ROWS=18`) is a literal on the line directly above its
# `if`, so the mutant is CONSTRUCTIBLE. An instrument self-test drives pass(), fail() AND ck() once each (ck() owns the verdict every scenario
# assertion routes through, and neutering it alone left the suite byte-identical green)
# and exits 2 before any real row if either counter fails to move.
# `apps/web-platform/scripts/lint-migration-immutability.test.sh` added by #8597 — the
# on-main-migration-immutability guard's suite (#8583), born floor-bearing in a deferred
# directory, which grew the ledger 47 -> 48 and reddened ARM 5c. PROMOTED, not deferred,
# and not by raising MAX_DEFERRED, for the reason every sibling entry gives (the FAIL
# message: "cover it … do NOT raise this number"; the ledger is shrink-only), so the
# ledger returns to 47. It qualifies: the floor is `-lt` over `$CASES`, a counter
# incremented at the CALL SITES and never inside pass()/fail(); it is emitted by
# `printf` + `exit 1` and never routed through the verdict helpers it backstops
# (ADR-193); and the bound (`EXPECTED_CASES=20`) is a literal directly adjacent to the
# `if`, so the mutant is CONSTRUCTIBLE.
# `.claude/hooks/pre-merge-rebase-parity.test.sh` added by #8570 (ADR-245) — same shape as the
# two entries above, different origin. ADR-245 retired the hand-ported hook mirror this suite was
# written to COMPARE against, which halved its cases and left it with no case floor at all; adding
# one made a previously floor-LESS file floor-BEARING inside `.claude/hooks/`, a DEFERRED_DIRS
# member, so the ledger grew 47 -> 48 by construction. PROMOTED rather than ratcheted, per the
# FAIL message. It qualifies: `MIN_CASES=12` is a literal on its own line directly above its `if`,
# compared against `PASS + FAIL` incremented at the call sites, and reported by `printf` + `exit 1`
# rather than through pass()/fail() (ADR-193). Attribution was measured, not assumed — a detached
# worktree at origin/main ran this guard 23/0 with the ledger at 47, which is what ruled out main's
# own new `apps/web-platform/infra/inngest-nic-wait.test.sh` as the cause.
# `.claude/hooks/pre-merge-rebase.test.sh` added by #8778 — the review-evidence gate's own
# suite, floor-less since it was written, gained one when #8778's review found that neutering its
# verdict helper or dropping a case call left it green. That made a floor-LESS file floor-BEARING
# inside `.claude/hooks/`, so it is PROMOTED rather than ratcheted, per the FAIL message. It
# qualifies: `EXPECTED_CASES` is a literal on its own line directly above its `if`, compared against
# `CASES` incremented at the call site in the runner loop (never inside a helper), and reported by
# `printf` + `exit 1` (ADR-193); a `_verdict` self-test drives the helper both ways first.
# `apps/web-platform/scripts/dev-ledger-parity.test.sh` added by #8521 — the per-ref dev
# ledger-parity guard's suite (check + classify-missing, #8520), born floor-bearing in the same
# deferred directory, which grew the ledger 47 -> 48 and reddened ARM 5c. PROMOTED, not deferred,
# and not by raising MAX_DEFERRED, for the reason every sibling entry gives (the FAIL message:
# "cover it … do NOT raise this number"; the ledger is shrink-only), so the ledger returns to 47.
# It qualifies on the same shape as its #8597 sibling: the floor is `-lt` over `$CASES`,
# incremented at the CALL SITES and never inside pass()/fail(); emitted by `printf` + `exit 1`,
# never through the verdict helpers (ADR-193); an instrument self-test exits 1 before any row if
# either helper fails to count; and the bound (`EXPECTED_CASES=256`) is a literal on the line
# directly above its `if`, so the mutant is CONSTRUCTIBLE.
# `apps/web-platform/scripts/anthropic-key-distinctness.test.sh` added by #8618 (#8505) — the
# CI/prd Anthropic key fingerprint-distinctness suite, born floor-bearing in the same deferred
# directory (ledger 47 -> 48, ARM 5c red). PROMOTED on the same grounds: the floor
# `(( PASS + FAIL < 17 ))` is emitted by `printf` + `exit 1`, never through pass()/fail(), with an
# ADR-193 helper self-test ahead of any row and a literal bound in the `if` itself. The floor was
# `inngest-provision-rehearsal.test.sh` added by #9175 — the rehearsal sentinel under a
# deferred directory. Its floor is `if (( cases < MIN ))` over a `cases=$((cases + 1))`
# counter with MIN a literal assignment the walk-back carries — mutant-CONSTRUCTIBLE and
# measured FIRES (the slice exits 1 with the [FATAL] sentinel when the machinery is
# neutered). Promoted per-file rather than raising MAX_DEFERRED: the ledger shrinks and
# the floor is mutation-tested like any covered suite.
# a one-line `if …; fi` at first, which build_mutant cannot slice (it needs a standalone `fi`),
# so it scored CONSTRUCTION until split across lines.
# `apps/web-platform/infra/git-data-plaintext-snapshot-loopback.test.sh` (#5274 Phase 3) — the
# root-only real-device suite for the git-data plaintext count through a dm snapshot, born
# floor-bearing in a deferred directory, which would have grown the ledger 47 -> 48 and reddened
# ARM 5c. PROMOTED, not deferred, and not by raising MAX_DEFERRED (the ledger is shrink-only). Its
# floor is `-lt` over `executed`, emitted by `printf '[FATAL] anti-vacuity floor: …'` + `exit 1`
# and never through ok()/no() (ADR-193), with the bound (`MIN_ASSERTIONS`) a literal on the line
# directly above its `if`, so the mutant is CONSTRUCTIBLE; an instrument self-test drives ok() and
# no() once each and exits 2 before any real row if either counter fails to move.
# `apps/web-platform/infra/cloud-init-ghcr-seed-login.test.sh` gained its FIRST floor in #8708 (the
# host-boot GHCR residual-zero census, widened from 26 rows to 45). The NEW floor in a deferred
# directory grew the ledger 47 -> 48 and reddened ARM 5c. PROMOTED, not deferred, and not by raising
# MAX_DEFERRED, for the reason every sibling entry gives. It qualifies: the floor
# `(( pass + fail < MIN_ASSERTIONS ))` is emitted by `printf '[FATAL] …'` + `exit 1`, never through
# ok()/no(), so a neutered verdict machinery leaves both counters at 0 and the floor fires; and the
# bound (`MIN_ASSERTIONS=45`) is a literal on the line directly above the `if`, so the mutant is
# CONSTRUCTIBLE.
# `.claude/hooks/hook-suite-dep-unresolved.test.sh` (#8616) — the suite that runs every guarded
# hook suite with one tool removed from PATH and requires a not-green verdict that names the tool.
# Born floor-bearing in a deferred directory, which grew the ledger 47 -> 48 and reddened ARM 5c.
# PROMOTED, not deferred, and not by raising MAX_DEFERRED, for the reason every sibling entry gives.
# It qualifies: the floor `-lt` over `pairs_checked` (incremented at the call site, once per pair)
# is emitted by `printf '[FATAL] anti-vacuity floor: …'` + `exit 1`, never through pass()/fail();
# the bound (`MIN_PAIRS`) is a literal on the line directly above the `if`, so the mutant is
# CONSTRUCTIBLE; and a fixture self-test drives pass() and fail() once each and exits 2 before any
# real pair if either counter fails to move.
# `apps/web-platform/infra/inngest-host.test.sh` gained its FIRST floor in #8754 (Guard 1's review
# rows: the inngest firewall bound through hcloud_server.firewall_ids). A new floor in a deferred
# directory would grow the ledger, so it is PROMOTED, not deferred. It qualifies: the floor is `-lt`
# over `passes + fails`, reported by `printf` + `exit 1` and never through pass()/fail(), and the
# bound (`INNGEST_HOST_MIN_ASSERTIONS`) is a literal on the line directly above its `if`.
# `apps/web-platform/infra/workspaces-boot-unlock.test.sh` born floor-bearing in #9123 — the guard
# suite for the web-1 boot-unlock installer (538 assertions + a 47-row mutation battery). A new
# floor-bearing suite under the deferred `apps/web-platform/infra/` grew the ledger 47 -> 48, so it
# is PROMOTED, not deferred, and not by raising MAX_DEFERRED — this gate's own FAIL message says "do
# NOT raise this number" and the ledger is shrink-only. It qualifies on all three grounds: (a) the
# floor is `pass -lt MIN_ASSERTIONS`, emitted by `printf` + `exit 1` and never through the ok()/no()
# pair it backstops (ADR-193), so a neutered verdict machinery leaves pass at 0 and the floor FIRES;
# (b) an instrument self-test drives ok() and no() once each and exits 2 before any row if either
# counter fails to move, plus a per-mutation verdict/counter reconciliation; (c) the bound is the
# literal 538 on the line directly above the `if` (the outer-run +47 mutation rows are composed into
# the same expression), so the mutant is CONSTRUCTIBLE. This promotion SHRINKS the ledger back to
# its ratchet, which is the outcome the failure message asks for.
# `apps/web-platform/infra/inngest-cli-staleness.test.sh` added by #7463 PR-A — the inngest CLI
# pin's offline staleness/coherence gate, under a deferred directory. Promoted, not deferred,
# on the covered bar: (a) its floor (`MIN_ASSERTIONS=19`, a literal bound) is enforced by a
# direct `die_detector`/`exit` path reported via `echo`, never through the pass()/fail() pair
# it backstops (ADR-193); (b) it carries a positive control that drives pass() and fail() once
# each and requires both counters to move — the shape that catches a neutered fail() which an
# exact-count floor alone cannot see; (c) the bound is a literal adjacent to its check, so the
# mutant is CONSTRUCTIBLE (the sibling mutation battery exercises it in rows k/m). This
# promotion keeps the ledger at its ratchet — the suite's mutation battery
# (`inngest-cli-staleness-mutation.test.sh`) is not floor-bearing and is not counted.
# `apps/web-platform/infra/apt-bounded.test.sh` added by #9379 — the host unit suite for the shared bounded-apt
# helper (`lib/apt-bounded.sh`) the two git-data suites source. A NEW floor-bearing suite in a deferred directory,
# which grew the ledger 47 -> 48 and reddened ARM 5c. PROMOTED, not deferred, and not by raising MAX_DEFERRED, for
# the reason every sibling entry gives (this gate's own FAIL message: "cover it … do NOT raise this number"; the
# ledger is shrink-only). It qualifies: the floor is `-lt` over `$checked`, a per-row counter incremented at the
# CALL SITE by `row()` and never inside pass()/fail(), with a `pass + fail == checked` conservation check beside
# it; both are emitted by `printf` + `exit 1` and never routed through the helpers they backstop (ADR-193); and
# an instrument self-test drives both helpers once and exits 1 before any real row if a counter fails to move.
# `apps/web-platform/infra/git-data-liveness.test.sh` added by #9438 — the git-data host's liveness
# feeder suite, a NEW floor-bearing file in a deferred directory, which grew the ledger 47 -> 48 and
# reddened ARM 5c. PROMOTED, not deferred, and not by raising MAX_DEFERRED, for the reason every
# sibling entry gives (the FAIL message: "cover it … do NOT raise this number"; the ledger is
# shrink-only). It qualifies on the covered-bar shape: the floor is `-lt` over `$cases`, a counter
# bumped at the assertion call site and independent of the pass/fail split, emitted by `printf` +
# `exit 1` and never routed through the pass()/fail() it backstops (ADR-193), preceded by the
# call-site/verdict conservation check and an instrument canary; and the bound (`MIN_ASSERTIONS`)
# is a literal on the line above the `total=` binding that sits directly above the `if`, so the
# mutant is CONSTRUCTIBLE (the shape git-data-luks-reopen.test.sh already proves).
# `apps/web-platform/test/vitest-related.test.sh` added by #9815 — the related-narrowing
# wrapper's suite, first floor-bearing file under `apps/web-platform/test/` (a directory in
# neither COVERED nor DEFERRED scope — `apps/web-platform/test/infra/` is the only scoped
# subtree). PROMOTED per-file: a directory move is the wrong granularity (the dir holds
# non-floor-bearing suites and needs the per-scope ratchet in #7585 first). Grounds: floor is
# `total < MIN_ASSERTIONS` over PASS+FAIL so a neutered machinery drives it to 0 and FIRES;
# reported by `echo ... >&2` + `exit 2` never through the pass()/fail() it backstops; bound is a
# literal on the adjacent line so the mutant is CONSTRUCTIBLE.
# `apps/web-platform/infra/docker-run-tuple.test.sh` added by #10065 — the unit and mutation battery for the closed-world
# docker run tuple parser (lib/docker-run-tuple.py): a mutation matrix over scratch copies of ci-deploy.sh and cloud-init.yml,
# must-PASS rows, and helper-copy stub rows (H1). PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED (the ledger is
# shrink-only). Its floor is `-lt` over `ROWS`, a counter incremented at every row call site and never inside ok()/bad(), with
# the bound `MIN_ROWS` a literal on the line directly above the `if`, reported by printf + exit 1 (ADR-193), beside a
# `passes + fails == rows` identity reported the same way; an ok()/bad() self-test exits 2 before any verdict.
# `apps/web-platform/infra/inngest-registry-probe.test.sh` and `inngest-doublefire-probe.test.sh` gained exact-count floors in the
# #10136 test-hardening round (PROMOTED as FILES, ratchet not raised): `REAL_PASSES` is floored with a literal `MIN_PASSES` directly
# above the `if` (and a drift check the other way) via printf + exit 1, never through assert_eq; an assert_eq self-test exits 2 first
# unless a deliberately failing comparison moved the FAIL counter.
# `apps/web-platform/infra/cron-egress-ghcr-probe.test.sh` born floor-bearing in #9275 — the probe
# verdict/sampler table suite. PROMOTED, not deferred, and not by raising MAX_DEFERRED: the floor is
# `$((PASS + FAIL)) -lt 146` with the literal on the `if` itself, reported by `printf` + `exit 1`
# and never through the suite's pass()/fail() pair, so a neutered assertion machinery drives it to
# 0 and it fires; the suite also carries per-table row-count floors. The ledger stays at its ratchet.
# `apps/web-platform/infra/web-2-host-key-local.test.sh` born floor-bearing in #9151 — the
# twin of the already-promoted `web-1-host-key-local.test.sh` (the `local.web_2_ssh_host_key`
# shape guard). PROMOTED, not deferred, and not by raising MAX_DEFERRED: the floor is
# `cases < FLOOR` with the literal 23 bound on the line directly above the `if`, reported by
# `printf '[FATAL] anti-vacuity floor: ...' >&2` + `exit 1` and never through the suite's
# ok()/no() pair, and a `pass+fail != cases` conservation check sits adjacent — all three
# covered-bar grounds hold. The ledger returns to its ratchet.
# `apps/web-platform/infra/rule-audit-inngest-pin-workflow-guard.test.sh` added by #7463 PR-B —
# the parity guard for the rule-audit.yml `Detect inngest CLI pin drift` step, under a deferred
# directory. Promoted, not deferred, on the covered bar: (a) its floor is `(( TOTAL < MIN_FLOOR ))`
# with MIN_FLOOR=56 re-bound adjacent to the check (literal bound in the mutant slice); (b) it
# carries a positive control that drives assert() through a real pass and a real (reversed) fail
# before any row; (c) the floor exits via a direct `echo >&2` + `exit 2`, never through the
# machinery it backstops (ADR-193). Ledger returns to its ratchet rather than growing.
# `apps/web-platform/infra/workspaces-plaintext-forget-workflow.test.sh` added by #6604 step 7 — Guard 4
# of the plaintext wipe (the single-use state-forget workflow; PR B deletes it with the workflow). A NEW
# floor-bearing file in a deferred directory grew the ledger 47 -> 48 and reddened ARM 5c. PROMOTED as a
# FILE, not deferred, and not by raising MAX_DEFERRED (the ledger is shrink-only). It qualifies on the
# same three counts as the #8632/#8705 entries: a `-lt` floor over its own `pass` count emitted by
# printf + exit 1 (never through no()); an ok()/no() self-test that exits 2 unless both counters moved;
# and FORGET_MIN_PASS a literal on the line directly above its `if`.
# `apps/web-platform/infra/workspaces-luks-provision.test.sh` and `apps/web-platform/infra/workspaces-luks-fresh-boot.test.sh`
# added by #6931 — the Guard 1 suite for the guest-side fresh-boot LUKS provisioner (stub-driven, 180
# assertions + 68 mutation rows) and the drift-guards for the fresh-host token / marker config. Both are NEW
# floor-bearing suites in a deferred directory, which grew the ledger 47 -> 49. PROMOTED, not deferred, and
# not by raising MAX_DEFERRED (the ledger is shrink-only), so it returns to 47. Each floor is `-lt` over the
# suite's own pass count, reported by `printf` + `exit 1`, with a literal bound adjacent to the `if`, and each
# carries an instrument self-test; the per-file membership pin below measures that both score FIRES.
# `apps/web-platform/infra/scripts/gen-github-egress-cidr.test.sh` gained a floor in #9275 (review fix C5) --
# the GitHub /meta CIDR generator suite (the GHCR carve oracle + guard rows), under a deferred directory. It was
# NOT floor-bearing before; becoming so would have grown the deferral ledger. PROMOTED, not deferred, and not by
# raising MAX_DEFERRED: the floor is `$((PASS + FAIL)) -lt N` with the literal N on the `if` line itself, reported
# by `printf` + `exit 1` and never through the suite's pass()/fail() pair; a `PASS+FAIL != CASES` conservation
# check over a call-site counter (ok()/no()) sits beside it, and a positive control drives both verdict paths
# once before any row and exits 2 unless both counters moved. The ledger returns to its ratchet.
# `plugins/soleur/skills/review/test/fix-round-seats.test.sh` added by #9399 — the fix-round
# seat map's floor (`FIXSEATS_MIN_ASSERTIONS` over `CASES` directly, a `-lt` bound
# reported by `printf` + `exit 1` and never through the suite's pass()/fail()). PROMOTED, not
# deferred, and not by raising MAX_DEFERRED (the ledger is shrink-only), for the reason every
# sibling entry gives: deferring a suite that meets the covered bar grows a set that is only
# allowed to shrink. The threshold binding is a literal on the line immediately above the
# `if`, so the mutant is CONSTRUCTIBLE; `CASES` is a counter the neutering zeroes, so the floor
# FIRES.
# `plugins/soleur/skills/review/test/ci-red-reduced-eligible.test.sh` added by #13707 — the CI-red
# reduced-round eligibility floor (`CIRED_MIN_ASSERTIONS` over `CASES - SELFTEST_CASES`, a `-lt` bound
# reported by `printf` + `exit 1`). PROMOTED, not deferred, for the same reason as fix-round-seats
# above: the threshold and the literal subtrahend sit on the lines immediately above the `if`, so the
# mutant is CONSTRUCTIBLE, and `CASES` is a counter the neutering zeroes, so the floor FIRES.
# `apps/web-platform/infra/lb-weight-gate-with-marker.test.sh`, `workspaces-luks-header-web.test.sh` and
# `workspaces-luks-t2-rehearsal.test.sh` added by #9397 (#9358 / #9377 / #9357) — three NEW floor-bearing suites
# in a deferred directory, which would have grown the ledger 47 -> 50. PROMOTED as FILES, not deferred, and not
# by raising MAX_DEFERRED (the ledger is shrink-only), for the reason every sibling entry gives. Each carries a
# `-lt` floor over its own pass count with the bound as a literal on the `if` line, reported by `printf` +
# `exit 1` rather than through the suite's pass()/fail() pair, so the mutant is CONSTRUCTIBLE and the floor FIRES
# under neutering; the per-file pin below measures that on every run rather than trusting this paragraph.
# `apps/web-platform/infra/cron-egress-self-heal.test.sh` born floor-bearing in #9392: a `-lt` floor over its
# own verdict count with the bound as a literal on the `if` line, reported by `printf` + `exit 1`, plus a
# PASS+FAIL==CASES identity. A NEW floor-bearing suite in a deferred directory would grow the ledger 47 -> 48,
# so it is PROMOTED as a FILE (never by raising MAX_DEFERRED), the same move as cron-egress-ghcr-probe above.
# `apps/web-platform/infra/web-escrow-create-workflow.test.sh` born floor-bearing in #9377: a `-lt` floor
# (`WEB_ESCROW_MIN_PASS`) over its own pass count with the bound as a literal on the line directly above
# the `if`, reported by `printf` + `exit 1` rather than through its ok()/no() pair, plus an instrument
# self-test that exits 2 unless both counters moved. A NEW floor-bearing suite in the deferred
# `apps/web-platform/infra/` directory would grow the shrink-only ledger, so it is PROMOTED as a FILE
# (never by raising MAX_DEFERRED), the same move as cron-egress-self-heal above.
# `plugins/soleur/skills/agent-browser/test/playwright-mcp-lifetime.test.sh` born floor-bearing with the
# Playwright MCP browser-lifetime fix: the guard-contract suite for the removed Stop hook and the
# flock slot lease (Guard 1 scan + live decoy, Guard 2 executed launches, Guard 3 registrations, with
# mutation rows). A NEW floor-bearing suite under the deferred `plugins/soleur/skills/*/test/` scope would
# grow the shrink-only ledger, so it is PROMOTED as a FILE (never by raising MAX_DEFERRED), the same move
# as its sibling playwright-mcp-redact-proxy.test.sh above. It qualifies on the same counts: the floor is
# `-lt` over `$cases` (a call-site counter, with a `pass + fail == cases` identity and an exact
# mutant / mutation-row count beside it), the literal bound sits on the line directly above the `if`,
# both are reported by `printf` + `exit 1` and never through ok()/bad() (ADR-193), and an instrument
# self-test plus a helper control exit 1 before any real row if a counter fails to move.
# `apps/web-platform/infra/egress-gateway.test.sh` and
# `apps/web-platform/infra/egress-gw-image-staleness.test.sh` added by #9534 (PR-A) — the
# Guard 1 contract suite for the Squid gateway bootstrap and the digest-staleness gate for the
# pinned image. Two NEW floor-bearing suites in the deferred `apps/web-platform/infra/` directory,
# which grew the ledger 47 -> 49 and reddened ARM 5c. PROMOTED as FILES, not deferred, and not by
# raising MAX_DEFERRED (the ledger is shrink-only), for the reason every sibling entry gives. Each
# qualifies: the floor is `-lt` over an independent verdict count (`$((PASS + FAIL))` /
# `$((PASS + FAIL + DRIFT))`, counters incremented inside the helpers the floor backstops), emitted
# by `printf`/`echo >&2` + `exit 1`/`exit 2` and never routed through a verdict it backstops
# (ADR-193), and the bound (egress-gateway `118` since the poll suite landed, staleness `3`) is a literal inside the `if`, so the mutant is
# CONSTRUCTIBLE and a neutered verdict machinery drives the count to 0 and FIRES.
# `web-private-nic-guard.test.sh` and `cron-egress-enforce-probe.test.sh` gained their first anti-vacuity
# floors in the #9632 review (credential hardening of the NIC guard and the egress probe). PROMOTED, not
# deferred, and the ratchet deliberately not raised. Each carries the full bar: a case counter moved by the
# assert WRAPPERS (assert/check/assert_grep/assert_cmd), never inside the `_pass`/`_fail` verdict helpers; the
# `[FATAL] accounting identity` check (`PASS + FAIL != CASES`) and a `-lt` floor reported by `printf` + `exit 1`,
# with the bound a literal on the line immediately above the `if`; and an instrument self-test that drives the
# wrappers once on a false and once on a true condition. Measured: neutering the assert helpers to no-ops now
# trips the floor instead of printing `0 passed, 0 failed` at exit 0.
# `apps/web-platform/infra/luks-monitor.test.sh`, `workspaces-luks-rollback-refusal.test.sh`,
# `workspaces-luks-freeze.test.sh` and `workspaces-luks-staging.test.sh` added by #6604 PR B. The three
# workspaces-luks suites had exact-count floors, but behind a `harness_floor "$X_MIN_PASS"` CALL into
# workspaces-luks-harness.sh, and their `pass` counter is incremented there too, so `floor_lines_of`
# returned nothing for them and they were in neither scope; luks-monitor.test.sh had no floor at all.
# Each now writes `if [ "$pass" -lt "$X" ]` (luks-monitor: `$passes`) after its summary, with the bound
# a literal (or an arithmetic-only binding) directly above the `if`, reported by printf + exit 1, never
# through no() (ADR-193); and `counters_of` follows a sourced sibling `*-harness.sh` (see its header),
# which is what makes `pass` visible. PROMOTED as FILES, not deferred, and not by raising MAX_DEFERRED
# (the ledger is shrink-only): all four meet the covered bar, each scores FIRES under this guard's own
# mutant construction, and the three harness suites (all but luks-monitor) run harness_selftest and exit 2 on a neutered
# ok()/no() or case predicate before the floor is reached. `apps/web-platform/infra/` stays deferred.
# `apps/web-platform/infra/workspaces-plaintext-forget-workflow.test.sh` (promoted above by #6604 step 7) is
# REMOVED from this set by PR B (#9348): the single-use state-forget workflow and its suite are deleted with
# the convergence, so the file no longer exists to be promoted.
# `apps/web-platform/infra/inngest-backstop-wipe.test.sh` (promoted by #8285 PR A) is REMOVED from this set by #8285 PR B:
# the throwaway-wipe-host apparatus it guarded is deleted, so the file no longer exists to be promoted.
# `apps/web-platform/infra/inngest-luks-sole-copy.test.sh` born floor-bearing in #9879 (Guard 1: the inngest
# sole-copy HCL pins, a mutation matrix over scratch copies of the root plus must-PASS rows and two
# lexer-neutering harness rows): a NEW floor-bearing suite in a deferred directory would grow the shrink-only
# ledger 47 -> 48, so it is PROMOTED as a FILE (never by raising MAX_DEFERRED), the same move as its siblings
# above. Its floor is `-lt` over `$cases`, a counter incremented at every assert call site and never inside
# pass()/fail(), with the bound a literal on the line directly above the `if`, reported by `printf` + `exit 1`
# (ADR-193), beside a `passes + fails == cases` identity reported the same way; a pass()/fail() self-test
# exits 2 before any verdict. The per-file pin below measures that it FIRES on every run.
#
# `plugins/soleur/skills/skill-security-scan/test/redact-pii-ghs-shape.test.sh` born floor-bearing in #10051
# (the rotated-`ghs_` redaction shape suite, under a deferred skills directory): it grew the shrink-only
# ledger 47 -> 48, so it is PROMOTED as a FILE (never by raising MAX_DEFERRED), the same move as its
# siblings. Its floor is `$((PASS + FAIL)) -lt 15` — a literal bound on the `if` itself — reported by a
# direct `printf >&2` + `exit 1` and never routed through the ok()/bad() helpers it backstops (ADR-193),
# so a neutered assertion machinery drives the count to 0 and the floor FIRES. The ledger returns to
# its ratchet.
# #9756: the four apps/cla-evidence suites that carry a floor are PROMOTED as files, not deferred (the ledger
# stays at its ratchet). _r2-sigv4-curl and bootstrap-r2-probe floor REAL_PASSES on a literal MIN_CASES directly above
# the if; upload-evidence and upload-bypass floor a wire_rows counter on a literal MIN_WIRE_ROWS. All four end in
# printf + exit 1 and score FIRES (a pre-existing floor-bearing suite in the same directory, ccla-add, was already promoted).
# `apps/web-platform/infra/sandbox-masked-proc-docker.test.sh` added by #10043 (Ref #9860) — the production-posture
# regression for the sandbox /proc mask. PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED (the ledger is
# shrink-only; the gate's own FAIL message says "do NOT raise this number"). It qualifies on all three counts: (a) the floor
# is `-lt` over `PASS + FAIL`, so a neutered pass()/fail() drives the count to 0 and the floor FIRES, emitted by `echo` +
# `exit 1` rather than through the helper it backstops (ADR-193); (b) every unusable-environment path is a literal-token
# `die`, and the suite is driven RED by seven seams (splice shim, shim bypass, covering shim, PATH-reordered container, unmasked control,
# late sleeper, stub replay); (c) MIN_ASSERTIONS is a literal on the line directly above its `if`.
# `.claude/hooks/pre-closing-technical-fork-gate.test.sh` born floor-bearing in the closing-prose technical-fork gate PR (the
# Stop hook that reads a closing message, plus its mutation battery). PROMOTED as a FILE, not deferred, and not by raising
# MAX_DEFERRED (the ledger is shrink-only; the gate's own FAIL message says "do NOT raise this number"), the same move as
# its sibling pre-ask-technical-fork-gate.test.sh above. It qualifies on all three counts: the floor is `(( TOTAL < MIN_CASES ))`
# with the literal on the line directly above the `if`, reported by `printf` + `exit 1` rather than through the helper it
# backstops (ADR-193); the pass/fail helper is driven once each by an instrument self-test (H3) before any row; and the
# accounting identity `PASS + FAIL == TOTAL` is reported the same way. MIN_FIRING_SUITES is raised by exactly one.
# `die`, and the suite is driven RED by five mutations (splice shim, shim bypass, unmasked control, late sleeper, stub
# replay); (c) MIN_ASSERTIONS is a literal on the line directly above its `if`.
# `apps/web-platform/infra/htpasswd-stdin.test.sh` born floor-bearing in #9757 (the real-binary proof of the htpasswd
# password-on-stdin form): a NEW floor-bearing suite in a deferred directory grew the shrink-only ledger 47 -> 48 and reddened
# ARM 5c, so it is PROMOTED as a FILE (never by raising MAX_DEFERRED), the same move as its siblings. It qualifies on the
# covered bar: (a) its floor is `-lt 22` with the literal on the `if` itself over `_ran=$((passes + fails + SKIPPED))`, the
# one-line arithmetic binding directly above it, so a neutered pass()/fail() drives the count to 0 and the floor FIRES;
# (b) it is a multi-line `if ...; then` / `printf` / `exit 1` / `fi` block reported by `printf` + `exit 1` and never through the
# pass()/fail() it backstops (ADR-193), preceded by a declared-vs-literal row-count check, a ledger-mirror check
# (FAILURES vs fails), and an instrument self-test that drives pass() and fail() once each and exits 2 before any row if a
# counter fails to move; (c) the declared rows count toward the floor when an arm skips, so a docker-less host reads
# "skipped", never a vacuous green. The per-file PROMOTED_FILES membership pin keeps it honest: floor-bearing, covered, FIRES.
# `plugins/soleur/skills/skill-security-scan/test/parse-override.test.sh` born floor-bearing in #10189
# (review fix round — the presence-gate fixture suite): a NEW floor-bearing suite under
# `plugins/soleur/skills/[^/]+/test/` (deferred scope) grew the shrink-only ledger 47 -> 48 and
# reddened ARM 5c, so it is PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED —
# the same move as sibling `redact-pii-ghs-shape.test.sh`. Covered-bar grounds: the floor is
# `(( PASS < 18 ))` with the literal on the `if` (the arithmetic-form the sweep recognizes),
# reported by `echo` + `exit 1` and never through the ok()/bad() pair it backstops (ADR-193);
# an instrument self-test drives both counters once each and exits 2 before any arm if either
# fails to move; and the floor runs only after the FAIL>0 gate, so a real failure is never
# mislabeled vacuity. The per-file PROMOTED_FILES membership pin keeps it honest: floor-bearing,
# covered, FIRES.
# `apps/web-platform/infra/inngest-redis-luks-loopback.test.sh` carried a literal
# `if [ "$executed" -lt N ]` floor on main, but the sweep never counted it: the file's needle
# strings contained bare heredoc openers (`<<` in awk needles/comments), which `heredoc_lines_of`
# blanked to EOF — the floor line was invisible, not absent. The #10228 attach-race fix moved those
# extents and surfaced it: ledger GREW 47 -> 48 as a classification correction on a floor that
# always existed. PROMOTED, not deferred, and not by raising MAX_DEFERRED, for the reason every
# sibling entry gives (the FAIL message: "cover it, or promote its directory"; the per-scope
# ratchet in #7585 does not exist yet). Covered-bar grounds, all of which had to be made true for
# this promotion: the floor is a literal `-lt` on the `if` over `executed`, reported by printf +
# `exit 1` inside the `if` and never through ok()/no() (the exit was added — a floor that relies
# on a later `[ "$fail" -eq 0 ]` reads NO_FIRE under the mutant slice); the same ANTI-VACUITY
# sentinel fires on the LOOPBACK_UNAVAILABLE early-exit (an unavailable run measured nothing); and
# the file's needle/comment `<<` tokens were removed so the floor stays scannable — pins: the
# assembled `bash -s <assembled>` W4 needle, the `<<`-free GUARDEOF awk needle, and the CAUTION note
# at the W1 settle assert.
# `ship-kb-archive-gate.test.sh` added by kb-archive-gate — the KB merge-time artifact gate's
# suite under a deferred directory. PROMOTED as a FILE, not deferred, and not by raising
# MAX_DEFERRED (the ledger is shrink-only). Its floor is `[[ $TOTAL -lt $MIN_ASSERTIONS ]]` over a
# counter incremented at every assert call site, reported by printf + exit 1 (never through the
# assert machinery it backstops, ADR-193), with a `PASS+FAIL == TOTAL` conservation check reported
# the same way — the three covered-bar grounds every sibling entry gives.
# `apps/web-platform/test/infra/vector-admission.test.sh` born floor-bearing in #10255 —
# the tomllib admission-partition emulator for the vector.toml #6551 fix, under the deferred
# `apps/web-platform/test/` scope. PROMOTED, not deferred, and not by raising MAX_DEFERRED (the
# ledger is shrink-only): the floor is `[[ "$cases" -lt 42 ]]` with the bound literal on the
# `if`, `exit 1` inside the block, reported by printf + exit and never through ok()/no() — a
# neutered arm set drives cases under the bound and the floor FIRES; the suite carries a
# conservation identity and an instrument self-test beside it. Measured at promotion: 42/42.
# `apps/web-platform/infra/git-data-wipe-assert.test.sh` born floor-bearing in #10138 (the git-data wipe body: the host-side
# emptiness assertion and the MODE=wipe_assert verb, three tiers), under the deferred `apps/web-platform/infra/` scope. PROMOTED,
# not deferred, and not by raising MAX_DEFERRED (the ledger is shrink-only): the floor is `[ "$executed" -lt "$MIN_ASSERTIONS" ]`
# with the literal bound on the line directly above the `if`, reported by `printf '[FATAL] anti-vacuity floor: ...' >&2` + `exit 1`
# and never through the ok()/no() pair it backstops (ADR-193), and a second floor on the invariant-checked run count sits beside it;
# a neutered arm set drives `executed` under the bound and the floor FIRES. The loopback tier declares itself skipped, never green,
# when the device layer is absent (and is a failure under WIPE_ASSERT_REQUIRE_LOOPBACK=1, the privileged CI step).
# `apps/web-platform/infra/git-data-refs-assert.test.sh` born floor-bearing in #11431 (the git-data cutover mode=refs_assert: the host-side refs
# read over REAL git fixtures and the verb against an ssh shim), under the deferred `apps/web-platform/infra/` scope. PROMOTED, not deferred,
# and not by raising MAX_DEFERRED (the ledger is shrink-only): the floor is `[ "$executed" -lt "$MIN_ASSERTIONS" ]` with the literal bound on
# the line directly above the `if`, reported by `printf '[FATAL] anti-vacuity floor: ...' >&2` + `exit 1` and never through the ok()/no() pair it
# backstops (ADR-193), beside an exact mutant floor and a print-scan run floor reported the same way; a neutered arm set drives `executed` under
# the bound and the floor FIRES.
# `apps/web-platform/infra/git-data-stale-clone-push.test.sh` born floor-bearing in #11704: the literal `MIN_ASSERTIONS` bound directly above its `if`, reported by
# printf + exit 1, never through the expect_eq helper it backstops (ADR-193).
# `apps/web-platform/infra/git-data-wipe-access.test.sh` born floor-bearing in #10138 (the wipe workflow census): the exact floors are
# restated and enforced with printf + exit 1 at the end of the run, never through the pass/fail helpers they backstop (ADR-193).
# `apps/web-platform/infra/inngest-consumer-probe.test.sh` gained its anti-vacuity floor in PR C of the argv-bearer sweep (#10120, #10093): the
# floor is `[ "$((PASS + FAIL))" -lt "$MIN_ASSERTS" ]` with the literal on the line directly above the `if`, reported by printf + exit 1 and never
# through assert(); it is PROMOTED here (covered, firing), not deferred, so the ledger stays flat.
# `apps/web-platform/infra/sandbox-canary-soak.test.sh` and `apps/web-platform/infra/cat-deploy-state.test.sh` gained their FIRST
# anti-vacuity floors in the #10546 review round (A14), which put both in this population at all: two NEW floor-bearing suites in a
# deferred directory, which would have grown the ledger 47 -> 49. PROMOTED as FILES, not deferred, and not by raising MAX_DEFERRED (the
# ledger is shrink-only), for the reason every sibling entry gives. Each floor is `(( TOTAL < MIN_ASSERTIONS ))` over the counter its
# own assert() increments, with the bound as a literal on the line directly above the `if`, reported by `printf` + `exit 1` and never
# through the assert() it backstops, so a neutered assertion machinery drives TOTAL to 0 and the floor FIRES; the per-file pin below
# measures that on every run rather than trusting this paragraph.
# `apps/web-platform/infra/web-platform-release-peer-gate.test.sh` added by #10577 — the
# fail-closed `verify-peer-deploy` gate's structural + mutation suite. PROMOTED, not deferred,
# and not by raising MAX_DEFERRED (the ledger is shrink-only): its floor is `-lt` over `checks`,
# a counter incremented at the CALL SITE of every assert_step/row and never inside pass()/fail(),
# reported by `printf` + `exit 1` never through the machinery it backstops (ADR-193), with the
# literal bound (`20`) on the line directly above the `if` so the mutant is CONSTRUCTIBLE, and a
# `[ "$rows_run" -eq 7 ]` conservation check restates the self-test's row count the same way.
# `apps/web-platform/infra/inngest-link-resolver.test.sh` and `apps/web-platform/infra/inngest-link-flip-workflow.test.sh` born floor-bearing in #10136 (the Inngest TLS
# link resolver battery and the flag-flip workflow script battery). PROMOTED, not deferred, and not by raising MAX_DEFERRED (the ledger is shrink-only; this gate's own FAIL message
# says "do NOT raise this number"). Resolver: the floor is `[ "$ROWS" -lt "$MIN_ROWS" ]` with the literal `MIN_ROWS=<n>` on the line directly above the `if` (<n> is held EXACTLY equal to the row count by the suite's own floor-drift `[FATAL] floor drift` check, so it is deliberately not restated here), reported by printf '[FATAL] anti-vacuity
# floor: ...' + `exit 1` and never through ok()/bad(), placed BEFORE the `PASS+FAIL+SKIP < ROWS` accounting identity so the first floor this guard slices is the one that fires at zero counters; ROWS is incremented
# per row call site and never inside a verdict helper, and an ok()/bad() self-test exits 2 before any row. Flip workflow: the floor is `(( PASS + FAIL < FLOOR ))` with `FLOOR=153` directly above (the real count; the floor is raised in the same edit as any row), written as a
# multi-line if/fi (the mutant builder needs a column-0 `fi`) reporting to stderr via printf + `exit 1`. Each scored FIRES under this guard's own build_mutant + classify_mutant at promotion.
# `apps/web-platform/infra/key-rotate-workflow.test.sh` born floor-bearing in #11294 (the single-key rotation workflow, script and mutation battery): PROMOTED, not deferred, and not by raising
# MAX_DEFERRED (the ledger is shrink-only). Same exact-count floor shape as the sibling below (`FLOOR=<n>` directly above a multi-line `if`/`fi` that reports on stderr and exits 1; the floor is the real count).
# `apps/web-platform/infra/inngest-key-rotate-workflow.test.sh` born floor-bearing in #10540 (the Inngest key-rotation apply workflow and script battery), same shape as the
# flip workflow suite above: PROMOTED, not deferred, and not by raising MAX_DEFERRED (the ledger is shrink-only). The floor is `(( PASS + FAIL < FLOOR ))` with `FLOOR=<n>` (the real
# count, raised in the same edit as any assertion) directly above the multi-line if/fi, reporting to stderr via printf + `exit 1`.
# `lint-migration-api-grants.test.sh` added by #11180 — the api-grants PR-diff lint's own
# suite, under a deferred directory. Promoted individually (directory-wide move needs the
# per-scope ratchet in #7585): its floor (assertion-count bound) reports via a direct
# `echo` + `exit 1`, not through pass()/fail(), so neutering the assertion machinery cannot
# disarm it — same shape as the other promoted floors here. Promotion SHRINKS the ledger
# 48 -> 47 rather than raising MAX_DEFERRED.
# `.claude/hooks/brand-hex-commit-gate.test.sh` gained its first anti-vacuity floor in #10793 (review round):
# `MIN_ASSERTIONS` on the line directly above an `if` over `pass + fail`, reported by `printf` + `exit 1`
# and never through the suite's `_report`, plus an instrument self-test that exits 1 unless a driven pass
# and a driven fail both move their counters. That put the suite in this population, and `.claude/hooks/`
# is still a deferred directory. PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED: the
# ledger is shrink-only, and the suite meets the covered bar on all three counts (a `-lt` floor, a
# self-test ahead of it, a literal adjacent to the `if`).
# `apps/web-platform/infra/web-git-data-probe.test.sh` gained its first anti-vacuity floor in
# #9639 (`MIN_ASSERTS=82` on the line directly above an `if` over `PASS + FAIL`, reported by
# `printf` + `exit 1` and never through the suite's own assert()). That put the suite in this
# population, and `apps/web-platform/infra/` is still a deferred directory — the ledger grew
# 47 -> 48. PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED: the ledger is
# shrink-only, and the suite meets the covered bar on the two counts that bind this gate (a
# `-lt` floor over a real count outside the assertion machinery, a literal adjacent to the
# `if` so the mutant is CONSTRUCTIBLE). Promotion SHRINKS the ledger 48 -> 47.
# `apps/web-platform/infra/cloudflared-pin-staleness.test.sh` added by the 2026-10-27 eMudhra
# remediation — the cloudflared pin's offline staleness/coherence gate, under a deferred directory.
# Promoted, not deferred, on the covered bar, mirroring its inngest-cli sibling entry: (a) its floor
# (`MIN_ASSERTIONS=17`, re-bound adjacent to the check) is enforced by a direct `echo >&2`/`exit 2`
# path, never through the pass()/fail() pair it backstops (ADR-193); (b) it carries a positive
# control that drives pass() and fail() once each and requires both counters to move — the shape
# that catches a neutered fail() which an exact-count floor alone cannot see; (c) the bound is a
# literal adjacent to its check, so the mutant is CONSTRUCTIBLE. This promotion keeps the ledger at
# its ratchet.
# `apps/web-platform/infra/luks-monitor-install.test.sh` gained an exact assertion floor in #11631 (the
# dead-man heartbeats rewrite its host-timer cases), which grew the ledger 47 -> 48 and reddened ARM 5c.
# PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED (the ledger is shrink-only). It qualifies
# on all three counts: (a) the floor is `-lt` over its own `pass` count, emitted by `printf` + `exit 1`
# (ADR-193), never through ok()/no(); (b) an ok()/no() self-test exits 2 unless both counters moved;
# (c) MIN_ASSERTIONS is a literal on the line directly above its `if`.
# #13796 split that suite's 76 mutation rows across it and `luks-monitor-install-g34.test.sh` (a thin
# `--rows=g34` wrapper with no floor of its own, which checks the G3+G4 partition line); the floor became 111 + the half's rows + 6
# partition and split verdicts, computed on the lines above the literal, and the literal stays directly above its `if`.
# `apps/web-platform/infra/suite-bounds-ratchet.test.sh` born floor-bearing in #13796 (the shrink-only
# `_SUITE_BOUNDS` ratchet, operator policy P1), which grew the ledger 47 -> 48 and reddened ARM 5c.
# PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED (the ledger is shrink-only): (a) the
# floor is `-lt` over `pass + fail`, emitted by `printf` + `exit 1` and never through ok()/no(); (b) an
# ok()/no() instrument self-test exits 2 unless both counters moved; (c) MIN_ASSERTIONS is a literal on
# the line directly above its `if`, so the mutant is CONSTRUCTIBLE.
# `apps/web-platform/scripts/home-census-trigger.test.sh` born floor-bearing in #10455 — the production-HOME census trigger
# script's suite. PROMOTED, not deferred, and not by raising MAX_DEFERRED: the floor is `-lt` over the PASS counter with the
# literal on the `if` itself, reported by `printf` + `exit 1` on its own lines and never through the suite's ok()/bad() pair,
# so a neutered assertion machinery drives it to 0 and it fires; an instrument self-test drives both helpers before any case.
# `apps/web-platform/test/home-census-mutations.test.sh` (#10455): the census Guard 1/4 mutation battery. PROMOTED on the covered bar: its
# floor is `LANDED -lt 23` over a counter the file itself increments (one per landed mutation), the literal sits on the `if`, and it
# reports via `printf` + `exit 1` on its own lines, so a neutered helper cannot disarm it and the guard's mutant FIRES.
# `apps/web-platform/infra/inngest-gate-witness-classify.test.sh` added by PR #11782 (#8080
# witness half) — the decision-table + lib-token-census suite for the extracted gate-witness
# classifier. PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED (the ledger is
# shrink-only): its floor is a literal exact-count bound (`EXPECTED=52`, adjacent `if`),
# reported via `printf` + `exit 1` rather than through a shared counter the floor watches.

# PROMOTED as FILES (#11720 batch-2): registry-store-not-luks-alert, registry-zot-credential-shape-alert,
# workspaces-luks-deadman-fired-alert, egress-gw-alert — four `MUT_SKIP`-idiom alert guard suites ported
# to the shipped canonical-equality + seam-check + row-fragmented mutation-battery convention (the
# inngest-luks-* donor shape). Each carries a constructible derived `_floor` (pure-assignment window,
# `printf` + `exit 1`), a pristine-child instrument control, rc=1-only mutation grading, decoy-opener
# detection, and an IV workflow-seam pin, so every one is required to score FIRES, not merely pass.

# PROMOTED as FILES (#11720 batch-3): bwrap-probe-rollback-alert, faithful-canary-sandbox-alert,
# ghcr-blocked-alert, inngest-step-524-alert, sandbox-alerts, web-nic-guard-unpinned-url-alert — the
# six remaining `MUT_SKIP`-idiom alert guard suites ported to the same convention. Every floor was
# phantom-heredoc-hidden before this batch (literal `<<-` in scanned text opened a span that never
# closed), so the `<<[-]`/`\x2d` evasion inside each port is what makes its floor exist for this
# ledger at all; each ported suite also gained a `<PREFIX>_GUARD_IV` seam pin over
# infra-validation.yml's comment-stripped view.

# ---------------------------------------------------------------------------------------
# `plugins/soleur/skills/constraint-scaffold/test/refresh-stage-a.test.sh` added by #12146 — the
# `--refresh-stage-a` suite, a NEW floor-bearing file in a deferred directory that grew the ledger
# 47 -> 48 and reddened ARM 5c. PROMOTED, not deferred, and not by raising MAX_DEFERRED (the ledger is
# shrink-only; this gate's own FAIL message: "cover it … do NOT raise this number"). It qualifies on
# all three counts: the floor is `-lt` over `$cases`, an independent per-row counter incremented at the
# CALL SITE (in the chk/rcis/state row helpers, never inside pass()/fail()) with a `passes + fails ==
# cases` conservation check ordered before it; both are emitted by `printf '[FATAL] …'` + `exit 1` and
# never routed through the verdict helpers they backstop (ADR-193); and the bound (`MIN_ROWS=98`) is a
# literal on the line directly above its `if`, so the mutant is CONSTRUCTIBLE. An instrument self-test
# drives both helpers once and exits 1 before any real row if either counter fails to move.
# ---------------------------------------------------------------------------------------
# `plugins/soleur/skills/cve-exposure/test/host-state.test.sh` and `file-gap-issue.test.sh` added by
# #12006 — the two suites of the cve-exposure skill, NEW floor-bearing files in a deferred directory that
# grew the ledger 47 -> 49. PROMOTED, not deferred, and not by raising MAX_DEFERRED. Each floor is `-lt`
# over `$REAL`, derived from the PASSES counter that ok() increments, with `SELFTEST_PASSES=1` and the
# literal `MIN_CASES=<n>` directly above the `if`, so the mutant is CONSTRUCTIBLE; the verdict is emitted
# by `printf` + `exit 1`, never routed through the verdict helpers, and an instrument self-test drives
# both helpers once and exits 1 before any real row if either counter fails to move.
# `apps/web-platform/scripts/verify-required-secrets.test.sh` added by PR A of #8211 / #12167 (F2, #12289) — the release-time
# Doppler presence gate's suite (V1-V6), a NEW floor-bearing file in a deferred directory that grew the ledger 47 -> 48.
# PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED (the ledger is shrink-only; this gate's own FAIL message says
# "do NOT raise this number"). Its floor is `(( PASS + FAIL < MIN_ASSERTIONS ))` with the literal `MIN_ASSERTIONS=6` on the line
# directly above the `if`, so the mutant is CONSTRUCTIBLE; the verdict is emitted by `printf '[FATAL] …'` + `exit 1`, never routed
# through the pass()/fail() helpers it backstops (ADR-193), and a helper self-test exits 1 before any row if either counter fails
# to move, so a neutered assertion machinery drives the count to 0 and the floor FIRES.
# `apps/web-platform/infra/kernel-currency.test.sh` added by PR 1 of #12008 (ADR-326) — the web host's
# kernel-settle step, its user_data structure and the boot-trail/job budget arithmetic. A NEW floor-bearing
# file in a deferred directory; PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED. Its floor
# is `[[ "$cases" -lt "$MIN_CASES" ]]` with the literal `MIN_CASES=35` on the line directly above the `if`, so
# the mutant is CONSTRUCTIBLE; `cases` is counted at the call site, the verdict is emitted by `printf` +
# `exit 1`, never routed through the eq/ok helpers it backstops (ADR-193), and an instrument self-test drives
# both helpers once and exits 1 before any real row if either counter fails to move.
# `apps/web-platform/infra/web-hosts-generic.test.sh` added by PR 1 of #9421's sequence (#12008, ADR-327) — the keyed
# var.web_hosts roles, the derived IP list and its workflow copies, the web-1 literal ratchet and the host-bound-state
# census. PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED. Its floor is
# `[[ "$cases" -lt "$MIN_CASES" ]]` with the literal `MIN_CASES=34` on the line directly above the `if` (`cases` is
# counted at the call site; a missing terraform is a harness exit, never a skip), so the mutant is CONSTRUCTIBLE; the verdict is emitted by `printf` + `exit 1`, never routed
# through the eq/ok helpers it backstops (ADR-193), and an instrument self-test drives both helpers once and exits
# before any real row if either counter fails to move.
# `bastion.test.sh` and `fresh-host-boot-trail.test.sh` added by #12866 (ADR-327 step 2a) — the
# bastion's shape/settle/egress/hostkey suite and the boot-trail reader's characterization and strict
# suite, both under the deferred apps/web-platform/infra/ and both floor-bearing (printf + exit, ADR-193),
# which grew the ledger 47 -> 49 and reddened ARM 5c. PROMOTED as FILES, not deferred, and not by raising
# MAX_DEFERRED (shrink-only; the gate's own FAIL message says "do NOT raise this number").
# `bastion-runcmd-rehearsal.test.sh` added by #12941 (ADR-327 step 2a) — the bastion's first boot under real
# cloud-init in the pinned ubuntu:24.04 image. A NEW floor-bearing file in the deferred apps/web-platform/infra/;
# PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED (shrink-only; the gate's own FAIL message says
# "do NOT raise this number"). Its floor is the `MIN_CASES` literal checked by an `if … -lt "$MIN_CASES"`, its
# verdict is emitted by `printf 'bastion-runcmd-rehearsal: FAIL (…)'` + `exit 1`, never routed through the
# pass/fail helpers it backstops (ADR-193); it must score FIRES under this gate's floor mutation.
# `apps/web-platform/test/remeasure-sdk-sandbox-network-cache.test.sh` added by #12966 (#12906 PR-1b) — the
# offline and real-kernel suite of the SDK allow-cache re-measure script. A NEW floor-bearing file in the deferred
# apps/web-platform/test/; PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED (shrink-only). Its
# floor is `MIN_ASSERTIONS`, checked by an `-lt` over PASS + FAIL and reported by printf + exit 1, never through the
# ok/bad/check/eq helpers it backstops (ADR-193); an instrument self-test exits 1 on a neutered helper before the
# floor is reached. It must score FIRES under this gate's floor mutation.
# `apps/web-platform/infra/cf-access-deploy-token-mint.test.sh` and
# `apps/web-platform/infra/cf-tunnel-host-predelete.test.sh` added by #12931 — the deploy Access-token
# mint and tunnel DNS pre-delete batteries, both born floor-bearing in the deferred infra directory.
# PROMOTED as FILES, not deferred, and not by raising MAX_DEFERRED (shrink-only). Each floor is
# `-lt "$MIN_CASES"` over `PASS + FAIL`, reported by `printf` + `exit 1` rather than routed through
# the ok()/no() helpers it backstops (ADR-193), with the literal `MIN_CASES` bound adjacent to the
# check and an instrument self-test before the rows, so each mutant is CONSTRUCTIBLE.
# `apps/web-platform/infra/bastion-kernel-marker.test.sh` added by #13157 (PR #13376) — the bastion
# kernel-marker emitter's battery, born floor-bearing in the deferred infra directory. PROMOTED as a FILE,
# not deferred, and not by raising MAX_DEFERRED (shrink-only): the merge queue found main plus this PR at
# 48 deferred against the ratchet of 47. Its floor is `-lt "$MIN_CASES"` over the case count, reported by
# `printf` + `exit 1` rather than routed through the pass()/fail() helpers it backstops (ADR-193), with the
# literal `MIN_CASES` bound adjacent to the check and an instrument self-test before the rows.
# `apps/web-platform/infra/scripts/sync-ci-ssh-access-token.test.sh` added by #13331 (PR #13391): the write gate
# for the CI SSH access-token sync (no-arg and unknown argv refuse with 64 and call neither terraform nor
# doppler; only `--apply` writes). A NEW floor in a deferred directory, which together with main grew the
# ledger 47 -> 48 and reddened ARM 5c in the merge queue. PROMOTED as a FILE, not deferred, and not by
# raising MAX_DEFERRED (shrink-only), so the ledger returns to 47. It qualifies on the covered-bar shape:
# the floor is `-lt "$SYNC_GATE_MIN_CASES"` over `$CASES`, incremented at the top of run_case and never by
# the ok()/bad() it backstops (ADR-193), reported by `printf` + `exit 1`, with the literal bound adjacent
# to the check and an instrument self-test of ok()/bad() before the rows.
# `apps/web-platform/infra/bastion-hostkey-proof.test.sh` and `bastion-hostkey-proof-parity.test.sh` renamed from
# `.suite.sh` by #12867 PR B (#13428) so the glob registers them: the bastion sshd host-key gate's battery and its
# git-data parity check, both floor-bearing in the deferred infra directory, which grew the ledger 47 -> 49 and
# reddened ARM 5c. PROMOTED as FILES, not deferred, and not by raising MAX_DEFERRED (shrink-only), so the ledger
# returns to 47. Each floor is `-lt <literal>` over `$cases`, incremented at the call site and never by the
# pass()/fail() it backstops (ADR-193), reported by `printf` + `exit 1` beside a `passes + fails == cases`
# conservation check, with an instrument self-test before the rows, so each mutant is CONSTRUCTIBLE.
# `apps/web-platform/infra/worktrees-luks-deploy.test.sh` added by #13365 PR-3a (#13677): behavioral,
# contract, and mutation suite for disjoint sibling LUKS worktrees + .claude bind mounts, stacked
# findmnt guards, canary /internal/readyz enforcement, and rollback-safe reaping. A new floor-bearing
# suite in the deferred infra directory that would otherwise grow the ledger 47 -> 48. PROMOTED as a
# FILE (shrink-only ledger stays 47): its floor is `(( PASS < MIN_PASS ))` with literal `MIN_PASS=26`
# adjacent to the check and reported directly via `printf '[FATAL] anti-vacuity assertion floor ...'` +
# `exit 1` (never routed through `assert_ok`), so neutering helpers drives `PASS=0` and the floor FIRES.
# `apps/keyward/bin/keyward-custody-audit.test.sh` and `apps/keyward/infra/main.test.sh` added by #13620
# (ADR-341): the keyward custody audit's battery and the keyward TF root's Guard 3 battery. `apps/keyward/`
# is in neither scope, so both landed in NEITHER and broke the closure. PROMOTED as FILES, not deferred,
# and not by raising MAX_DEFERRED (shrink-only). Each floor is `-lt` over `$pass` against a bound on the line
# directly above its multi-line `if` (`EXPECTED=60`; `EXPECTED_OK=$(( … ? 86 : 88 ))`, 86 under `--guard3-only`), reported by `printf 'anti-vacuity: …'` +
# `exit 1` and never routed through the ok()/bad() or pass/fail counters it backstops (ADR-193).
# `apps/web-platform/infra/bastion-jump-log.test.sh` added by #12867 J-log (#13671): the bastion jump login
# log's battery, born floor-bearing in the deferred infra directory, which grew the ledger 47 -> 48 and
# reddened ARM 5c. PROMOTED as a FILE, not deferred, and not by raising MAX_DEFERRED (shrink-only), so the
# ledger returns to 47. Its floor is `-lt "$MIN_CASES"` over `$cases` with the literal `MIN_CASES` bound
# adjacent to the check, reported by `printf` + `exit 1` on its own lines beside a `passes + fails == cases`
# conservation check, so the mutant is CONSTRUCTIBLE and FIRES with the counters zeroed.
# `plugins/soleur/skills/review/test/seat-guard-preflight.test.sh`, `seat-brief-base.test.sh` and
# `seat-stop-classify.test.sh` added by the J-a retrospective bundle (#12867 Ref, PR #13883): the review
# seat-guard preflight, the seat-brief template pin and the seat-stop classifier. Three NEW floor-bearing
# suites in a deferred directory, which grew the ledger 47 -> 50. PROMOTED as FILES, not deferred, and not by
# raising MAX_DEFERRED (shrink-only), for the reason every sibling entry gives. Each copies the fix-round-seats
# shape: `(( CASES < <NAME>_MIN_ASSERTIONS ))` over a call-site counter incremented in assert(), never in
# pass()/fail(), the literal bound on the line immediately above the `if`, reported by `printf` + `exit 1`,
# beside a `passes + fails == CASES` conservation check. Measured 2026-12-10 by neutering assert() to
# `return 0` in place (restored by cp): seat-guard-preflight rc=1 "only 0 assertion(s) ran, expected >= 37";
# seat-brief-base rc=1 "expected >= 27"; seat-stop-classify rc=1 "expected >= 46" — each floor FIRES.
# `.claude/hooks/lib/filing-dry-run.test.sh` (same bundle, ja-nc-03; ledger 50 -> 51 before this): `-lt` over `$TOTAL` (moved at each call site), literal `MIN_ASSERTIONS=54` above the `if`, printf + exit 1; measured 2026-12-10 on the floor block alone: TOTAL=0 rc=1, TOTAL=54 rc=0 — FIRES.
# `apps/web-platform/infra/ci-deploy-pqc-probes.test.sh` added by #13769 (PR #13836): Guard 3 behavioral
# and mutation suite for `ci-deploy.sh` post-swap PQC probes, born floor-bearing in the deferred infra
# directory. PROMOTED as a FILE (never raising shrink-only MAX_DEFERRED): its floor is `-lt "$MIN_CASES"`
# over `$CASES` with literal `MIN_CASES=11` directly above, emitted via `printf >&2` + `exit 1` alongside
# an instrument self-test and `PASS + FAIL == CASES` conservation check (ADR-193).
# `apps/web-platform/infra/ci-deploy-broker-probes.test.sh` added by #11637/#13946 (PR #14308): Guard 5
# behavioral, redaction, and mutation suite for `ci-deploy.sh` broker_mirror_env_check, core_dump_posture_probe and
# container_memory_probe, and for core-pattern-harden.sh,
# born floor-bearing in the deferred infra directory. PROMOTED as a FILE (never raising shrink-only MAX_DEFERRED):
# its floor is `-lt "$MIN_CASES"` over `$CASES` with literal `MIN_CASES=25` directly above, emitted via
# `printf >&2` + `exit 1` alongside an instrument self-test and `PASS + FAIL == CASES` conservation check (ADR-193).
# `apps/web-platform/infra/ci-deploy-flush.test.sh` added by #12870 (ADR-358): the host side of the unflushed count, with its mutants.
# PROMOTED as a FILE (never raising shrink-only MAX_DEFERRED): floor `-lt "$MIN_CASES"` over `$CASES` with literal `MIN_CASES=43`
# directly above, emitted via `printf >&2` + `exit 1`, an instrument self-test and a `PASS + FAIL == CASES` check (ADR-193).
# `apps/web-platform/infra/ci-deploy-carry.test.sh` added by #14806 (ADR-358): the carry step of a deploy, with its mutants. PROMOTED as a
# FILE: floor `-lt "$MIN_CASES"` over `$CASES` with literal `MIN_CASES=149` directly above, `printf >&2` + `exit 1`, an instrument
# self-test and a `PASS + FAIL == CASES` check (ADR-193).
# `plugins/soleur/skills/review/test/seat-guard-live-evidence.test.sh` added by #14415: direct-export
# allowlist and minimized-persistence suite, born floor-bearing in the deferred review tree. PROMOTED as a
# FILE (shrink-only ledger): literal `LIVE_EVIDENCE_MIN_ASSERTIONS=22` over `$CASES` via `printf >&2` +
# `exit 1`, with independent `$CASES` accounting + `passes + fails == CASES` conservation check (ADR-193) and synthesized-only export fixtures.
# THE SINGLE CANONICAL PROMOTED_FILES ASSIGNMENT — every promotion edits THIS line; the
# `apps/web-platform/infra/webhook-tls.test.sh` and `apps/web-platform/infra/firewall-9000-deny.test.sh`
# (#13782, ADR-346 — Guards 1 & 2 of the deploy.soleur.ai private-network webhook TLS 1.3 terminator).
# PROMOTED as FILES (shrink-only ledger): both carry `-lt "$FLOOR"` over `$cases` via `printf >&2` +
# `exit 1` (AP-023), an instrument self-test driving pass()/fail() once each, and literal `FLOOR=`
# directly above the `if` statement.
# `apps/web-platform/infra/keyward-enroll.test.sh` added by #13890 (keyward B-2, the git-data host's enroll unit). A NEW
# floor-bearing suite in a deferred directory grew the ledger 47 -> 48; PROMOTED as a FILE, not by raising MAX_DEFERRED.
# It qualifies: `-lt "$MIN_ASSERTIONS"` over `$cases` via `printf >&2` + `exit 1` (ADR-193), an instrument self-test
# ahead of it, and the literal `MIN_ASSERTIONS=150` just above the `if` (one `total=` line between).
# `apps/web-platform/infra/scripts/untaint-git-data-primary-ip.test.sh` added by #14198 (RETIRED with the untaint recovery step, #14200: the file is deleted and its PROMOTED_FILES entry with it; the history below stays) — temporary guarded pre-plan
# untaint helper for hcloud_primary_ip.git_data_v4, CTO ruling T1. Born floor-bearing in a deferred directory;
# PROMOTED as a FILE (shrink-only ledger): `-lt "$UNTAINT_MIN_CASES"` over `$CASES` via `printf >&2` + `exit 1`
# (ADR-193), instrument self-test driving ok()/bad() once each, `PASS + FAIL == CASES` conservation check, and
# literal `UNTAINT_MIN_CASES=35` directly above `if`.
# `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh` added by #12158 (the owner-gated relay that seeds
# the inngest flip-read key into Tier B, Guard 2). Born floor-bearing in a deferred directory, so the ledger would grow
# 47 -> 48; PROMOTED as a FILE, not by raising MAX_DEFERRED. It qualifies: `-lt "$MIN_CASES"` over `PASS + FAIL` via
# `printf >&2` + `exit 1` (ADR-193), an instrument self-test driving ok()/no() once each ahead of it, and the literal
# `MIN_CASES=70` directly above the `if`.
# `apps/web-platform/infra/doppler-no-fallback.test.sh` added by #13634 (Guards 1-2: host `doppler run` carries
# --no-fallback; the git-data bound). Born floor-bearing in a deferred directory, it grew the ledger 47 -> 48;
# PROMOTED as a FILE, not by raising shrink-only MAX_DEFERRED. It qualifies: `-lt "$MIN_ASSERTIONS"` over `$PASS`
# via `printf >&2` + `exit 1` (ADR-193), an instrument self-test driving pass()/fail() once each that exits 1
# unless both counters moved, and the literal `MIN_ASSERTIONS=59` on the line directly above the `if`.
# `apps/factory-runner/host/host.test.sh` added by #14326 (ADR-352 commit 4a: the runner host's units, LUKS open,
# secret fetch and heartbeat). `apps/factory-runner/host/` is a directory in NEITHER scope, so without this line it
# lands in UNCLASSIFIED; PROMOTED as a FILE, not deferred, and not by raising shrink-only MAX_DEFERRED. It qualifies:
# `-lt "$MIN_CASES"` over `$cases` via `printf >&2` + `exit 1` (ADR-193), an INSTRUMENT block that drives ok() to one
# pass and one fail and checks `cases` moved twice, a `passes + fails == cases` conservation check after the floor,
# and `MIN_CASES=$((340 + 4 * SC_RAN))` (measured 344 with shellcheck present) directly above the `if` (SC_RAN
# re-bound in the block so it stands alone).
# `apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh` added by #14326 (PR #14442, 666ab39215: the
# runner-apply, runner-plan-shape and observability-probe battery). `apps/factory-orchestrator/infra/scripts/` is a
# directory in NEITHER scope; PROMOTED as a FILE, not deferred, and not by raising shrink-only MAX_DEFERRED. It
# qualifies: `-lt "$RS_MIN_CASES"` over `pass + fail` via `printf >&2` + `exit 1` (ADR-193, TD-10), and the literal
# `RS_MIN_CASES=262` on the line directly above the `if`. It has no instrument self-test; the mutation arm is what
# proves this floor FIRES.
# `apps/web-platform/scripts/assert-browser-sentry-start.test.sh` added by #14616 (the bundle check for the browser
# Sentry start). `apps/web-platform/scripts/` is a deferred directory; PROMOTED as a FILE, and not by raising
# shrink-only MAX_DEFERRED. It qualifies: `TOTAL < FLOOR` over `PASSES + FAILS` via `printf` + `exit 1` (ADR-193), an
# instrument self-test that drives both verdict helpers, and `FLOOR=29` on the line directly above the `if`.
# `apps/web-platform/infra/pr-stateless-plan.test.sh` added by #14331 (Guards 1-2: the state-free PR plan comparison and
# its comment). `apps/web-platform/infra/` is a deferred directory; PROMOTED as a FILE, and not by raising shrink-only
# MAX_DEFERRED. It qualifies: `-lt "$MIN_CASES"` over `$cases` via `printf >&2` + `exit 1` (ADR-193), an instrument
# self-test that drives both verdict helpers, and a `passes + fails == cases` conservation check after the floor.
# `apps/cla-evidence/scripts/cla-archival-anchor.test.sh` added by #13779 (CLA archival SHA-512 hash-chain CLI &
# workflow wiring guard). `apps/cla-evidence/scripts/` is a deferred directory; PROMOTED as a FILE, and not by
# raising shrink-only MAX_DEFERRED. It qualifies: `CASES -lt MIN_CASES` over `PASS + FAIL` via `printf >&2` +
# `exit 1` (ADR-193), an instrument self-test that drives both verdict helpers, and `MIN_CASES=` on the line directly
# above the `if`.
# `apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` added by #14931 (real-binary
# cloudflared 2026.12.2 systemd service sandboxing rehearsal). `apps/web-platform/infra/` is a deferred directory;
# PROMOTED as a FILE, not by raising shrink-only MAX_DEFERRED. It qualifies: single unconditional literal `MIN_CASES`
# directly above `if [[ "$cases" -lt "$MIN_CASES" ]]` via `printf >&2` + `exit 1` (ADR-193), subshell instrument
# self-test driving both verdict helpers, and `passes + fails + skipped == cases` conservation.
# `apps/web-platform/test/run-list-tests-e2e.test.sh` added by PR #15145 (proposal 14839-06 real E2E check for
# `scripts/run-list-tests.sh`). `apps/web-platform/test/` is unscoped; PROMOTED as a FILE on the covered bar:
# unconditional literal `FLOOR=8` directly above `if [[ "$CASES_RUN" -lt "$FLOOR" ]]` via `printf >&2` + `exit 1`
# (ADR-193), instrument self-test driving pass/fail/chk, and `passes + fails == CASES_RUN` conservation.
# count pin below reds ANY second assignment-shaped site: an indented `  PROMOTED_FILES=…`,
# a double-quoted `PROMOTED_FILES="…"`, or a `PROMOTED_FILES+=` append all count, so a
# drift site cannot be smuggled past the anchor by shape. (#11899 deleted the three stale
# snapshot assignments that sat inside the grounds log above; every grounds paragraph was
# kept verbatim, in place — the comment log IS the promotion history.)
PROMOTED_FILES='^(apps/web-platform/infra/pr-plan-inert-tfvars\.test\.sh|apps/web-platform/infra/pr-stateless-plan\.test\.sh|apps/web-platform/infra/cf-access-deploy-token-mint\.test\.sh|apps/web-platform/infra/cf-access-deploy-token-rotate\.test\.sh|apps/web-platform/infra/inngest-host-replace-preflight\.test\.sh|apps/web-platform/infra/key-rotate-workflow\.test\.sh|apps/web-platform/infra/inngest-gate-witness-classify\.test\.sh|apps/web-platform/infra/luks-monitor-install\.test\.sh|apps/web-platform/test/approval-guard1-mutation\.test\.sh|\.claude/hooks/hook-suite-dep-unresolved\.test\.sh|\.claude/hooks/follow-through-directive-gate\.test\.sh|\.claude/hooks/prod-write-defer-gate\.test\.sh|apps/web-platform/infra/git-data-luks-reopen\.test\.sh|apps/web-platform/infra/git-data-liveness\.test\.sh|apps/web-platform/infra/git-data-nftables-syntax\.test\.sh|apps/web-platform/infra/web-zot-consumer-probe\.test\.sh|apps/web-platform/infra/inngest-consumer-probe\.test\.sh|apps/web-platform/infra/cron-egress-ghcr-probe\.test\.sh|apps/web-platform/infra/infra-config-verify\.test\.sh|apps/web-platform/infra/infra-config-repush-mutation\.test\.sh|apps/web-platform/infra/arm-heartbeats\.test\.sh|apps/web-platform/infra/inngest-dedicated-host-classify\.test\.sh|apps/web-platform/infra/pages-build-identity-probe\.test\.sh|apps/web-platform/infra/ssl-full-mitigation\.test\.sh|apps/web-platform/infra/apex-single-node-replace\.test\.sh|apps/web-platform/infra/apex-single-node-replace-mutation\.test\.sh|\.claude/hooks/pre-ask-technical-fork-gate\.test\.sh|\.claude/hooks/monitor-supersede-guard\.test\.sh|\.claude/hooks/incident-sandbox-coverage\.test\.sh|apps/web-platform/infra/pr5-anchor-integrity\.test\.sh|apps/cla-evidence/test/ccla-add\.test\.sh|apps/web-platform/scripts/run-migrations-schema-probe\.test\.sh|apps/web-platform/scripts/postgrest-reload-schema\.test\.sh|apps/web-platform/scripts/sentry-monitors-audit\.test\.sh|apps/web-platform/infra/zot-disk-heartbeat-redaction\.test\.sh|\.claude/hooks/browser-snapshot-credential-guard\.test\.sh|plugins/soleur/skills/agent-browser/test/redact-a11y-snapshot\.test\.sh|plugins/soleur/skills/agent-browser/test/playwright-mcp-redact-proxy\.test\.sh|\.claude/hooks/ship-soak-followthrough-gate\.test\.sh|\.claude/hooks/pre-merge-rebase-parity\.test\.sh|\.claude/hooks/pre-merge-rebase\.test\.sh|apps/web-platform/infra/disk-monitor\.test\.sh|apps/web-platform/infra/resource-monitor\.test\.sh|apps/web-platform/infra/container-restart-monitor\.test\.sh|apps/web-platform/infra/cron-egress-firewall\.test\.sh|apps/web-platform/infra/resend-inbound-bootstrap\.test\.sh|apps/web-platform/infra/git-data-ownership\.test\.sh|apps/web-platform/infra/soleur-host-bootstrap-observability\.test\.sh|apps/web-platform/infra/git-data-flag-precheck\.test\.sh|apps/web-platform/infra/git-data-root-key\.test\.sh|plugins/soleur/skills/provision-hetzner/test/provision-hetzner-characterization\.test\.sh|plugins/soleur/skills/constraint-scaffold/test/bite-proof\.test\.sh|plugins/soleur/skills/archive-kb/test/archive-kb-partial-run\.test\.sh|plugins/soleur/skills/constraint-scaffold/test/parity\.test\.sh|apps/web-platform/infra/inngest-rls/apply-inngest-rls-workflow\.test\.sh|apps/web-platform/infra/templatefile-bare-dollar-guard\.test\.sh|apps/web-platform/infra/registry-luks-launch-gate\.test\.sh|apps/web-platform/infra/inngest-host-state-workflow-guard\.test\.sh|apps/web-platform/infra/registry-luks-escrow\.test\.sh|apps/web-platform/infra/private-nic-guard\.test\.sh|apps/web-platform/infra/inngest-boot-emitter\.test\.sh|apps/web-platform/infra/canary-bundle-claim-check\.test\.sh|apps/web-platform/infra/web-1-host-key-local\.test\.sh|apps/web-platform/infra/cloud-init-inngest-zot-pull-mutation\.test\.sh|apps/web-platform/infra/inngest-nic-wait\.test\.sh|apps/web-platform/scripts/lint-migration-immutability\.test\.sh|apps/web-platform/scripts/dev-ledger-parity\.test\.sh|apps/web-platform/infra/git-data-store-device-census\.test\.sh|apps/web-platform/infra/git-data-bootstrap-store-verify\.test\.sh|apps/web-platform/scripts/anthropic-key-distinctness\.test\.sh|\.github/actions/infra-credentials/infra-credentials\.test\.sh|apps/web-platform/infra/cloud-init-web-zot-seed\.test\.sh|apps/web-platform/infra/workspaces-luks-host-token-refresh\.test\.sh|apps/web-platform/infra/git-data-plaintext-snapshot-loopback\.test\.sh|apps/web-platform/infra/cloud-init-ghcr-seed-login\.test\.sh|apps/web-platform/infra/web-probes-token-rotation\.test\.sh|apps/web-platform/infra/inngest-host\.test\.sh|apps/web-platform/infra/workspaces-boot-unlock\.test\.sh|apps/web-platform/infra/inngest-cli-staleness\.test\.sh|apps/web-platform/infra/web-2-host-key-local\.test\.sh|apps/web-platform/infra/rule-audit-inngest-pin-workflow-guard\.test\.sh|apps/web-platform/infra/workspaces-luks-provision\.test\.sh|apps/web-platform/infra/workspaces-luks-fresh-boot\.test\.sh|apps/web-platform/infra/scripts/gen-github-egress-cidr\.test\.sh|apps/web-platform/infra/apt-bounded\.test\.sh|plugins/soleur/skills/review/test/fix-round-seats\.test\.sh|apps/web-platform/infra/lb-weight-gate-with-marker\.test\.sh|apps/web-platform/infra/workspaces-luks-header-web\.test\.sh|apps/web-platform/infra/workspaces-luks-t2-rehearsal\.test\.sh|apps/web-platform/infra/cron-egress-self-heal\.test\.sh|plugins/soleur/skills/agent-browser/test/playwright-mcp-lifetime\.test\.sh|apps/web-platform/infra/web-private-nic-guard\.test\.sh|apps/web-platform/infra/cron-egress-enforce-probe\.test\.sh|apps/web-platform/infra/luks-monitor\.test\.sh|apps/web-platform/infra/workspaces-luks-rollback-refusal\.test\.sh|apps/web-platform/infra/workspaces-luks-freeze\.test\.sh|apps/web-platform/infra/workspaces-luks-staging\.test\.sh|apps/web-platform/infra/inngest-provision-rehearsal\.test\.sh|apps/web-platform/infra/egress-gateway\.test\.sh|apps/web-platform/infra/egress-gw-image-staleness\.test\.sh|apps/web-platform/test/destroy-ask-mutation\.test\.sh|apps/web-platform/infra/inngest-luks-sole-copy\.test\.sh|apps/cla-evidence/scripts/_r2-sigv4-curl\.test\.sh|apps/cla-evidence/scripts/bootstrap-r2-probe\.test\.sh|apps/cla-evidence/scripts/upload-evidence\.test\.sh|apps/cla-evidence/scripts/upload-bypass\.test\.sh|apps/web-platform/scripts/lint-migration-api-grants\.test\.sh|apps/web-platform/test/vitest-related\.test\.sh|apps/web-platform/infra/sandbox-masked-proc-docker\.test\.sh|plugins/soleur/skills/skill-security-scan/test/redact-pii-ghs-shape\.test\.sh|apps/web-platform/infra/docker-run-tuple\.test\.sh|\.claude/hooks/pre-closing-technical-fork-gate\.test\.sh|apps/web-platform/infra/htpasswd-stdin\.test\.sh|plugins/soleur/skills/skill-security-scan/test/parse-override\.test\.sh|apps/web-platform/infra/inngest-redis-luks-loopback\.test\.sh|\.claude/hooks/ship-kb-archive-gate\.test\.sh|apps/web-platform/test/infra/vector-admission\.test\.sh|apps/web-platform/infra/git-data-wipe-assert\.test\.sh|apps/web-platform/infra/git-data-wipe-access\.test\.sh|apps/web-platform/infra/web-platform-release-peer-gate\.test\.sh|apps/web-platform/infra/inngest-link-resolver\.test\.sh|apps/web-platform/infra/inngest-link-flip-workflow\.test\.sh|apps/web-platform/infra/inngest-registry-probe\.test\.sh|apps/web-platform/infra/inngest-doublefire-probe\.test\.sh|apps/web-platform/infra/sandbox-canary-soak\.test\.sh|apps/web-platform/infra/cat-deploy-state\.test\.sh|\.claude/hooks/brand-hex-commit-gate\.test\.sh|apps/web-platform/infra/cloudflared-pin-staleness\.test\.sh|apps/web-platform/infra/web-git-data-probe\.test\.sh|apps/web-platform/infra/inngest-key-rotate-workflow\.test\.sh|apps/web-platform/infra/git-data-refs-assert\.test\.sh|apps/web-platform/scripts/home-census-trigger\.test\.sh|apps/web-platform/test/home-census-mutations\.test\.sh|apps/web-platform/infra/git-data-stale-clone-push\.test\.sh|apps/web-platform/scripts/real-sdk-ask-probe\.test\.sh|apps/web-platform/test/infra/registry-store-not-luks-alert\.test\.sh|apps/web-platform/test/infra/registry-zot-credential-shape-alert\.test\.sh|apps/web-platform/test/infra/workspaces-luks-deadman-fired-alert\.test\.sh|apps/web-platform/test/infra/egress-gw-alert\.test\.sh|apps/web-platform/test/infra/bwrap-probe-rollback-alert\.test\.sh|apps/web-platform/test/infra/faithful-canary-sandbox-alert\.test\.sh|apps/web-platform/test/infra/ghcr-blocked-alert\.test\.sh|apps/web-platform/test/infra/inngest-step-524-alert\.test\.sh|apps/web-platform/test/infra/sandbox-alerts\.test\.sh|apps/web-platform/test/infra/web-nic-guard-unpinned-url-alert\.test\.sh|plugins/soleur/skills/constraint-scaffold/test/refresh-stage-a\.test\.sh|apps/web-platform/infra/origin-tls-probe\.test\.sh|plugins/soleur/skills/cve-exposure/test/host-state\.test\.sh|plugins/soleur/skills/cve-exposure/test/file-gap-issue\.test\.sh|apps/web-platform/scripts/verify-required-secrets\.test\.sh|apps/web-platform/infra/host-kernel-marker\.test\.sh|apps/web-platform/infra/kernel-currency\.test\.sh|apps/web-platform/infra/web-hosts-generic\.test\.sh|apps/web-platform/infra/bastion\.test\.sh|apps/web-platform/infra/fresh-host-boot-trail\.test\.sh|apps/web-platform/infra/bastion-runcmd-rehearsal\.test\.sh|apps/web-platform/test/remeasure-sdk-sandbox-network-cache\.test\.sh|apps/web-platform/infra/bastion-kernel-marker\.test\.sh|apps/web-platform/infra/bastion-jump-log\.test\.sh|apps/web-platform/infra/bastion-hostkey-proof\.test\.sh|apps/web-platform/infra/bastion-hostkey-proof-parity\.test\.sh|apps/web-platform/infra/worktrees-luks-deploy\.test\.sh|apps/keyward/bin/keyward-custody-audit\.test\.sh|apps/keyward/infra/main\.test\.sh|\.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies\.test\.sh|\.github/actions/cf-tunnel-ssh-bridge/teardown\.test\.sh|\.github/actions/cf-tunnel-ssh-bridge/write-ssh-config\.test\.sh|apps/web-platform/infra/bastion-ssh-host-key\.test\.sh|apps/web-platform/infra/scripts/jump-dial-probe\.test\.sh|apps/web-platform/infra/inngest-replace-preflight\.test\.sh|apps/web-platform/infra/inngest-host-replace-liveness-gate\.test\.sh|plugins/soleur/skills/review/test/ci-red-reduced-eligible\.test\.sh|plugins/soleur/skills/review/test/seat-guard-preflight\.test\.sh|plugins/soleur/skills/review/test/seat-guard-live-evidence\.test\.sh|plugins/soleur/skills/review/test/seat-brief-base\.test\.sh|plugins/soleur/skills/review/test/seat-stop-classify\.test\.sh|\.claude/hooks/lib/filing-dry-run\.test\.sh|apps/web-platform/infra/ci-deploy-pqc-probes\.test\.sh|apps/web-platform/infra/ci-deploy-broker-probes\.test\.sh|apps/web-platform/infra/bastion-origins-holder-swap\.test\.sh|apps/web-platform/infra/bastion-connector\.test\.sh|apps/web-platform/infra/webhook-tls\.test\.sh|apps/web-platform/infra/firewall-9000-deny\.test\.sh|apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap\.test\.sh|apps/web-platform/infra/keyward-enroll\.test\.sh|apps/web-platform/infra/scripts/relay-inngest-flip-read-token\.test\.sh|apps/web-platform/infra/suite-bounds-ratchet\.test\.sh|apps/web-platform/infra/doppler-no-fallback\.test\.sh|apps/factory-runner/host/host\.test\.sh|apps/factory-orchestrator/infra/scripts/runner-scripts\.test\.sh|apps/web-platform/scripts/assert-browser-sentry-start\.test\.sh|infra/stage0-cpx32-conformance/main\.test\.sh|infra/web1-luks-rehearsal/main\.test\.sh|apps/web-platform/infra/ci-deploy-flush\.test\.sh|apps/web-platform/infra/ci-deploy-carry\.test\.sh|apps/cla-evidence/scripts/cla-archival-anchor\.test\.sh|apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal\.test\.sh|apps/web-platform/test/run-list-tests-e2e\.test\.sh)$'
  [ "$(grep -cE "^[[:space:]]*PROMOTED_FILES[+]?=" "${BASH_SOURCE[0]}")" -eq 1 ] || { printf '[FATAL] PROMOTED_FILES single-site pin: file carries %s assignment-shaped sites (any indentation, any quote form, += appends included), expected exactly 1 — a second site is a last-wins or silent-widen drift trap\n' "$(grep -cE "^[[:space:]]*PROMOTED_FILES[+]?=" "${BASH_SOURCE[0]}")" >&2; exit 1; }


COVERED="$SUITE_TMP/covered.txt"
DEFERRED="$SUITE_TMP/deferred.txt"
UNCLASSIFIED="$SUITE_TMP/unclassified.txt"
{ { grep -E "$COVERED_DIRS" "$FLOOR_ALL" || true; }; { grep -E "$PROMOTED_FILES" "$FLOOR_ALL" || true; }; } | sort -u > "$COVERED"
{ grep -E "$DEFERRED_DIRS" "$FLOOR_ALL" || true; } | { grep -vE "$PROMOTED_FILES" || true; } > "$DEFERRED"
# Anything floor-bearing that matches NEITHER declared scope.
{ grep -vE "$COVERED_DIRS" "$FLOOR_ALL" || true; } | { grep -vE "$DEFERRED_DIRS" || true; } \
  | { grep -vE "$PROMOTED_FILES" || true; } > "$UNCLASSIFIED"
# And anything counted TWICE would satisfy the identity while covering nothing.
DOUBLE="$SUITE_TMP/double.txt"
# Unchanged by the seam: a PROMOTED file never matches COVERED_DIRS, so it cannot appear on
# both sides of this intersection. What this still catches is the original case — a
# directory listed in both scope regexes.
{ grep -E "$COVERED_DIRS" "$FLOOR_ALL" || true; } | { grep -E "$DEFERRED_DIRS" || true; } > "$DOUBLE"

n_total=$(wc -l < "$FLOOR_ALL")
n_covered=$(wc -l < "$COVERED")
n_deferred=$(wc -l < "$DEFERRED")
n_unclassified=$(wc -l < "$UNCLASSIFIED")
n_double=$(wc -l < "$DOUBLE")

# ---------------------------------------------------------------------------------------
# MUTANT CONSTRUCTION — no declarations, no per-suite contract lines
# ---------------------------------------------------------------------------------------
#
# `command_not_found_handle() { return 0; }` neuters EVERY helper name at once. The mutant
# carries only the floor block, never the suite's helper definitions, so `fail`, `bad`,
# `nope` and every other verdict name are unfound commands. That is strictly stronger than
# a declared list of helper names, which can be under-declared — and it is why no suite
# needs to carry a `# vacuity-contract:` line for this guard to work on it.
#
# The slice is widened BACKWARD over contiguous simple assignments so threshold bindings
# (`MIN_ASSERTS=26`) are bound. Without that widening the mutant dies at an unbound
# variable BEFORE reaching the floor, exits non-zero, and a bare `rc != 0` oracle scores
# that crash as a pass. Measured: 8 of 11 target floors behaved exactly that way, which
# made them equivalent mutants — the arm proved nothing about them.
#
# Only COUNTER variables are zeroed. Thresholds keep their real values: zeroing a
# threshold inverts a `-ge` floor's polarity and destroys discrimination.
build_mutant() { # <suite> <floor-lineno> <out>
  local src="$1" ln="$2" out="$3" end start prev t fi_re
  local assign_re='^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*=[^;]*$' cmdsub_re='\$\([^(]'
  local -a lines   # lines[n-1] is line n
  mapfile -t lines < "$src"
  [[ "${lines[ln-1]}" =~ ^[[:space:]]* ]]
  fi_re="^${BASH_REMATCH[0]}fi[[:space:]]*$"
  end="$ln"
  while [[ ! "${lines[end-1]}" =~ $fi_re ]]; do
    end=$((end + 1))
    [[ "$end" -le "${#lines[@]}" ]] || return 1
  done
  start="$ln"
  while [[ "$start" -gt 1 ]]; do
    prev=$((start - 1))
    t="${lines[prev-1]}"
    # `$((` is ARITHMETIC expansion and is safe to carry into the mutant; `$(` is COMMAND
    # substitution and is not (it would run the suite's setup). The first version rejected
    # both, so a floor preceded by `total=$((passes + fails))` lost its threshold binding and
    # the mutant died unbound — reported as a construction failure for a fully compliant
    # floor. Same `$((` vs `$(` distinction the conservation arm makes.
    if [[ "$t" =~ $assign_re && ! "$t" =~ $cmdsub_re ]]; then
      start="$prev"
    else
      break
    fi
  done
  {
    printf '%s\n' '#!/usr/bin/env bash'
    printf '%s\n' 'set -euo pipefail'
    # THE NEUTERING. This is the fault under test.
    printf '%s\n' 'command_not_found_handle() { return 0; }'
    counters_of "$src" | sed 's/$/=0/'
    sed -n "${start},${end}p" "$src"
    # Appended rather than reconstructing each suite's trailer: this tests the property
    # directly — does the floor block ITSELF exit non-zero?
    printf '%s\n' 'exit 0'
  } > "$out"
  return 0
}

# THE ORACLE ASSERTS THE REASON, NOT THE EXIT CODE.
# A mutant that dies at an unbound variable also exits non-zero. Scoring that as a pass is
# how 8 of 11 floors came to be untested. Three outcomes, and the crash is its own loud
# class rather than either colour:
#   FIRES        -> non-zero AND a floor-shaped sentinel on stderr
#   NO_FIRE      -> exit 0: the floor is enforced THROUGH the machinery it guards
#   CONSTRUCTION -> non-zero with a shell-error signature and no sentinel
classify_mutant() { # <mutant> -> prints FIRES|NO_FIRE|CONSTRUCTION
  local m="$1" errf outf both rc=0
  errf="${m}.err"
  outf="${m}.out"
  bash "$m" >"$outf" 2>"$errf" || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    printf 'NO_FIRE\n'
    return 0
  fi

  # A TOOL's error is not a floor. `-i` used to make the sentinel `FATAL` match git's
  # universal `fatal:` prefix, so a mutant that merely failed to find a git repository
  # scored FIRES. Measured: this file's own header comment produced a 277-line slice that
  # `cd`-ed outside the repo and was credited as a firing floor on
  # `fatal: not a git repository`. Tool errors are checked FIRST and are never a fire.
  if grep -qaE '^(fatal|error):' "$errf"; then
    printf 'CONSTRUCTION\n'
    return 0
  fi

  # FIRES is tested BEFORE the shell-error signature. The previous order returned
  # CONSTRUCTION for any mutant whose slice happened to emit an unrelated shell diagnostic
  # earlier, and `|| [[ "$rc" -eq 2 ]]` forced CONSTRUCTION unconditionally at rc=2 even
  # with a perfect sentinel on stderr — and 2 is this repo's own fatal convention.
  #
  # The sentinel is matched on BOTH streams. A floor that reports to stdout is
  # non-compliant with ADR-193 Decision #1, but it DID fire, and scoring it as a failed
  # CONSTRUCTION misreports which property is broken.
  #
  # The vocabulary is deliberately broader than one phrasing: an earlier allowlist required
  # `only` BEFORE the verb and so missed `dispatched only …`, and matched `vacuity` but not
  # `vacuous`, demoting three fully-compliant floors into the ratcheted debt bin.
  # Bash's own diagnostics (`<path>: line N: …`) are stripped BEFORE the sentinel test.
  # They are shell errors by definition, never floor output — and they carry the mutant's
  # PATH, which lives under a temp dir this file names `vacuity-floor-meta.XXXX`. The word
  # `vacuit` is in the sentinel vocabulary, so every crashing mutant matched FIRES on its own
  # filename. Caught by ARM 8, which is the whole reason that control exists.
  both="${m}.both"
  { cat "$outf" "$errf" 2>/dev/null || true; } \
    | { grep -avE '^[^[:space:]]*: line [0-9]+: ' || true; } > "$both"
  if grep -qaE '\[FATAL\]|\[?FAIL(ED)?\]?:|vacuit|vacuous|cardinality|assertion floor|anti-vacuity|only [0-9]|did not execute|assertions ran' "$both"; then
    printf 'FIRES\n'
    return 0
  fi

  if grep -qaE 'unbound variable|syntax error|unexpected (EOF|end of file)|bad substitution' "$errf" \
     || [[ "$rc" -eq 2 ]]; then
    printf 'CONSTRUCTION\n'
    return 0
  fi
  printf 'CONSTRUCTION\n'
}

# Best outcome across every candidate floor in a file. A file may carry several counter
# comparisons; the suite passes if ANY of them is a floor that fires. Quantifying over the
# first match alone was measured to misclassify `verify-marketplace-ruleset` (its first
# candidate sits inside a helper that reads `$1`).
classify_suite() { # <suite> -> FIRES|NO_FIRE|CONSTRUCTION
  local f="$1" best="CONSTRUCTION" ln verdict m i=0
  while IFS=: read -r ln _; do
    [[ -n "$ln" ]] || continue
    i=$((i + 1))
    m="$SUITE_TMP/mut.$$.${i}.sh"
    if ! build_mutant "$f" "$ln" "$m"; then continue; fi
    verdict="$(classify_mutant "$m")"
    case "$verdict" in
      FIRES) printf 'FIRES\n'; return 0 ;;
      NO_FIRE) best="NO_FIRE" ;;
    esac
  done < <(if [[ -n "${FLOOR_LINES["$f"]:-}" ]]; then printf '%s\n' "${FLOOR_LINES["$f"]}"; else floor_lines_of "$f"; fi)
  printf '%s\n' "$best"
}

FIRES_LIST="$SUITE_TMP/fires.txt"; : > "$FIRES_LIST"
NOFIRE_LIST="$SUITE_TMP/nofire.txt"; : > "$NOFIRE_LIST"
CONSTRUCT_LIST="$SUITE_TMP/construct.txt"; : > "$CONSTRUCT_LIST"

# The DEFERRED scope is classified too, in the SAME pass, tagged by scope (#7580). Before this,
# the mutation loop read `< "$COVERED"` only — so every suite in a deferred directory was COUNTED
# by ARM 5c and never CLASSIFIED, and eleven of them had floors that exited 0 under a neutered
# assertion machinery while every arm of this guard returned an identical verdict. Counting is
# what failed to notice them; the fix has to be classification.
#
# One scope-tagged loop rather than two loops: less code, and it cannot drift between scopes.
DEF_FIRES_LIST="$SUITE_TMP/fires-deferred.txt"; : > "$DEF_FIRES_LIST"
DEF_NOFIRE_LIST="$SUITE_TMP/nofire-deferred.txt"; : > "$DEF_NOFIRE_LIST"
DEF_CONSTRUCT_LIST="$SUITE_TMP/construct-deferred.txt"; : > "$DEF_CONSTRUCT_LIST"

classify_into() { # <input-list> <fires-out> <nofire-out> <construct-out>
  local src="$1" fout="$2" nout="$3" cout="$4" f
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    case "$(classify_suite "$f")" in
      FIRES) printf '%s\n' "$f" >> "$fout" ;;
      NO_FIRE) printf '%s\n' "$f" >> "$nout" ;;
      *) printf '%s\n' "$f" >> "$cout" ;;
    esac
  done < "$src"
}

classify_into "$COVERED"  "$FIRES_LIST"     "$NOFIRE_LIST"     "$CONSTRUCT_LIST"
classify_into "$DEFERRED" "$DEF_FIRES_LIST" "$DEF_NOFIRE_LIST" "$DEF_CONSTRUCT_LIST"

n_fires=$(wc -l < "$FIRES_LIST")
n_nofire=$(wc -l < "$NOFIRE_LIST")
n_construct=$(wc -l < "$CONSTRUCT_LIST")
n_def_fires=$(wc -l < "$DEF_FIRES_LIST")
n_def_nofire=$(wc -l < "$DEF_NOFIRE_LIST")
n_def_construct=$(wc -l < "$DEF_CONSTRUCT_LIST")

printf '=== derived population ===\n'
printf '  repo-wide floor-bearing : %d\n' "$n_total"
printf '  covered (mutation-arm)  : %d\n' "$n_covered"
printf '  deferred (declared)     : %d\n' "$n_deferred"
printf '  unclassified (must be 0): %d\n' "$n_unclassified"
printf '  floor fires             : %d\n' "$n_fires"
printf '  floor does NOT fire     : %d\n' "$n_nofire"
printf '  mutant not constructible: %d\n' "$n_construct"
printf '  -- deferred scope (#7580) --\n'
printf '  deferred floor fires      : %d\n' "$n_def_fires"
printf '  deferred does NOT fire    : %d\n' "$n_def_nofire"
printf '  deferred not constructible: %d\n' "$n_def_construct"
printf '\n'

# --- ARM 1: no covered suite may have a floor that fails to fire -------------------------
# This is the regression the guard exists to catch, and it needs no hardcoded suite list:
# a suite that regresses to a `fail`-routed floor lands here by derivation.
cases=$((cases + 1))
if [[ "$n_nofire" -eq 0 ]]; then
  pass "every covered floor survives a neutered assertion machinery ($n_fires suites)"
else
  fail "$n_nofire covered suite(s) have a floor that EXITS 0 under a neutered assertion machinery — the floor is enforced THROUGH the machinery it guards:"
  while IFS= read -r f; do [[ -n "$f" ]] && printf '        %s\n' "$f"; done < "$NOFIRE_LIST"
fi

# --- ARM 2: construction failures are counted and may only shrink ------------------------
# A floor whose mutant is not a runnable program (it reads state computed by surrounding
# code) is NOT silently skipped: it is named here and capped by a hand-ratcheted maximum.
# Ratcheting DOWN-only means new suites cannot quietly join the uncovered set.
#
# 15 -> 17 (#11562): the two new `--rows` batteries — the test-all-affected arm
# battery and the since-retired replay arm battery — gained ranged floors
# (`cases < MIN_ARM_CASES`, `total -lt _expected_total`) whose thresholds derive from argv state (ROWS_HI/
# ROWS_LO/DECLARED_TOTAL bound at arg-parse, ~4k lines from the floor), so no
# contiguous simple-assignment window exists for the mutant slice to bind —
# unconstructible BY DESIGN, the same class as the precedent lint-orphan --rows
# battery already in this set (its `_EXPECTED_EXECUTED` threshold is argv-derived
# identically). The floors still stand on the real run's conservation checks:
# EXECUTED/_site_seq reconciliations and PASS+FAIL conservation are asserted
# unconditionally per arm, so a skipped block reds before the count floor is
# even consulted. (Labels, not file paths, name the batteries here — a path
# token would become a named-script hop in the kb-consumers oracle.)
MAX_CONSTRUCTION_FAILURES=17
cases=$((cases + 1))
if [[ "$n_construct" -le "$MAX_CONSTRUCTION_FAILURES" ]]; then
  pass "mutant-construction failures within the ratchet ($n_construct <= $MAX_CONSTRUCTION_FAILURES)"
else
  fail "mutant-construction failures GREW to $n_construct (ratchet is $MAX_CONSTRUCTION_FAILURES). A new floor joined the uncovered set:"
  while IFS= read -r f; do [[ -n "$f" ]] && printf '        %s\n' "$f"; done < "$CONSTRUCT_LIST"
fi

# --- ARM 2b: the DEFERRED scope is CLASSIFIED, not merely counted (#7580) ------------------
#
# ARM 5c counts the deferred ledger and refuses to let it grow. Counting is exactly what failed:
# eleven deferred suites carried floors that exited 0 under a neutered assertion machinery, and
# every arm of this guard returned an identical verdict before and after they were fixed, because
# the mutation loop read the covered list only. This arm makes the deferred scope's floors
# mechanically visible, in place, without promoting any directory into COVERED_DIRS and without
# touching MAX_CONSTRUCTION_FAILURES.
#
# The ratchet is 0, not a slack figure. Slack in a floor is narrowing budget, and a set invariant
# ("every member fires") is not the kind of thing that has a tolerance.
MAX_DEFERRED_NOFIRE=0
cases=$((cases + 1))
if [[ "$n_def_nofire" -le "$MAX_DEFERRED_NOFIRE" ]]; then
  pass "every DEFERRED floor survives a neutered assertion machinery ($n_def_fires firing, $n_def_construct unconstructible)"
else
  fail "$n_def_nofire deferred suite(s) have a floor that EXITS 0 under a neutered assertion machinery (ratchet is $MAX_DEFERRED_NOFIRE):"
  while IFS= read -r f; do [[ -n "$f" ]] && printf '        %s\n' "$f"; done < "$DEF_NOFIRE_LIST"
fi

# The bucket identity. classify_suite returns exactly one of three verdicts for every input, so
# fires + nofire + construct MUST equal the population size. This is strictly stronger than a
# `>=` floor on the classified count: it catches an arm that classifies an EMPTY list (which would
# report 0 NO_FIRE and pass while classifying nothing — the vacuity this whole guard is about,
# one level up) AND one that double-counts, neither of which a floor can see.
cases=$((cases + 1))
if [[ $((n_def_fires + n_def_nofire + n_def_construct)) -eq "$n_deferred" ]]; then
  pass "the deferred classification is exhaustive ($n_def_fires + $n_def_nofire + $n_def_construct == $n_deferred)"
else
  fail "deferred classification does not account for the population: $n_def_fires + $n_def_nofire + $n_def_construct != $n_deferred — the classification loop read a different (or empty) list than ARM 5c counted"
fi

# A floor REWRITE can move a suite from NO_FIRE into CONSTRUCTION rather than into FIRES, which
# would drive the NO_FIRE count to 0 while the property still fails. MAX_CONSTRUCTION_FAILURES
# cannot catch that: it is global and derived from $COVERED. Without this ratchet the arm above
# has a live escape path, opened by the very PR that added it. Shrink-only, like its sibling.
#
# 18, measured. An earlier figure of 16 came from a probe that repointed COVERED_DIRS at four of
# the five DEFERRED_DIRS prefixes and silently omitted apps/web-platform/scripts/, which carries
# two. The conclusion it supported is unchanged and stronger: 18 exceeds the global cap of 15,
# so promoting these directories wholesale is still blocked on a per-scope ratchet.
MAX_DEFERRED_CONSTRUCTION=18
cases=$((cases + 1))
if [[ "$n_def_construct" -le "$MAX_DEFERRED_CONSTRUCTION" ]]; then
  pass "deferred mutant-construction failures: $n_def_construct (<= $MAX_DEFERRED_CONSTRUCTION)"
else
  fail "deferred construction failures GREW to $n_def_construct (ratchet is $MAX_DEFERRED_CONSTRUCTION) — a floor rewrite made a mutant unconstructible instead of making the floor fire. Do NOT raise this number."
fi

# --- ARM 3: the firing population may only grow ------------------------------------------
# Absolute and hand-ratcheted. Never derived from a variable this file computes: a floor
# that descends with the thing it guards is not a floor.
# PER-FILE MEMBERSHIP PIN ON THE PROMOTION SEAM (#7546 review).
#
# `PROMOTED_FILES` had no assertion of its own, and the aggregate ratchet below carries SLACK
# (measured: 45 firing against MIN_FIRING_SUITES=36, i.e. nine). Measured consequence: DELETING
# a promoted file's floor outright -- `if [[ "$N" -lt 40 ]]` -> `if false` in the battery -- left
# this suite reporting `19 passed, 0 failed`, rc=0. ARM 4's closure and ARM 5's double-count both
# stayed intact BY CONSTRUCTION: a deleted floor drops the file out of FLOOR_ALL entirely, so
# covered+deferred+unclassified still balances (one subtracted from each side) and MAX_DEFERRED
# is a ceiling a shrinking ledger cannot breach. Only the aggregate had a stake, and it had nine
# to spare. So nine covered floors -- including both files this PR promotes -- could be removed
# silently.
#
# The seam was already armored against a file being UNDECLARED (a typo'd entry pushes it back
# into the ledger and breaches the zero-slack MAX_DEFERRED); it was not armored against the
# promoted file's floor being REMOVED. This pin has zero slack by construction: every declared
# entry must still be floor-bearing, must land in COVERED, and must score FIRES.
promoted_problems=""
while IFS= read -r pf; do
  [[ -z "$pf" ]] && continue
  grep -qxF "$pf" "$FLOOR_ALL" || { promoted_problems="$promoted_problems $pf:no-longer-floor-bearing"; continue; }
  grep -qxF "$pf" "$COVERED"   || { promoted_problems="$promoted_problems $pf:not-in-covered"; continue; }
  grep -qxF "$pf" "$FIRES_LIST" || promoted_problems="$promoted_problems $pf:floor-does-not-fire"
done < <(printf '%s\n' "$PROMOTED_FILES" \
          | sed -e 's/^\^(//' -e 's/)\$$//' -e 's/\\//g' -e 's/|/\n/g')
cases=$((cases + 1))
if [[ -z "$promoted_problems" ]]; then
  pass "every PROMOTED_FILES entry is still floor-bearing, covered, and scores FIRES — promotion cannot decay into a silent exemption"
else
  fail "PROMOTED_FILES entries drifted:$promoted_problems. A promoted file whose floor was DELETED leaves the covered set entirely and every aggregate arm still balances, so this per-file pin is the only thing that sees it."
fi

MIN_FIRING_SUITES=80  # +1 (#13771): scripts/followthroughs/ssh-pq-kex-13771.test.sh (RETIRED 2026-12-23 by #13989). +3 (#13770): plugins/soleur/test/cloudflare-pqc-guard.test.sh (covered), scripts/followthroughs/cloudflared-pq-tunnel-13770.test.sh (RETIRED 2026-12-10 by #13938), and scripts/tunnel-connector-census.test.sh (covered, newly floor-bearing via MIN_CASES). +1 (#9294/PR #13756): cf-access-deploy-token-rotate (promoted; its first floor, the literal MIN_CASES bound compared inline and reported by printf + exit 1; added to PROMOTED_FILES above so the membership pin requires FIRES and the deferral ledger stays at 47). +1 (#13461): pr-plan-inert-tfvars (promoted; its first floor, the literal bound directly above the `if`, reported by printf + exit 1; added to PROMOTED_FILES above so the membership pin requires FIRES). +1 (#9421 Part 2a): web-hosts-generic (promoted; same convention as kernel-currency, added to PROMOTED_FILES above). +1 (#12008): kernel-currency (promoted; its first floor, the literal bound directly above the `if`, reported by printf + exit 1; added to PROMOTED_FILES above so the membership pin requires FIRES). +1 (#12007): host-kernel-marker (promoted; its first floor, the literal bound directly above the `if`, reported by printf + exit 1; added to PROMOTED_FILES above so the membership pin requires FIRES). +6 (#11720 batch-3): bwrap-probe-rollback-alert, faithful-canary-sandbox-alert, ghcr-blocked-alert, inngest-step-524-alert, sandbox-alerts, web-nic-guard-unpinned-url-alert (promoted; each ported to the constructible derived `_floor` + row-fragmented battery convention and added to PROMOTED_FILES above, so the membership pin requires FIRES on all six). +4 (#11720 batch-2): registry-store-not-luks-alert, registry-zot-credential-shape-alert, workspaces-luks-deadman-fired-alert, egress-gw-alert (promoted; each ported to the constructible derived `_floor` + row-fragmented battery convention and added to PROMOTED_FILES above, so the membership pin requires FIRES on all four). +1 (#11704): git-data-stale-clone-push (promoted; ratchet bookkeeping only: the live firing population was MEASURED at 356 against this bound of 61 on 2026-10-31 (this run), so the bound carries large slack and only the PROMOTED_FILES membership pin enforces the promotion; the #11713 fix round added rows to this suite and to git-data-replication-signal.test.sh without changing which suites fire, so the bound is unchanged). +1 (#11431): git-data-refs-assert (promoted; its first floors, the literal bound directly above the `if`, reported by printf + exit 1). +2 (#10546 review round): sandbox-canary-soak and cat-deploy-state (promoted; their first floors, literal bound above the `if`, reported by printf + exit 1). +3 (#10138): git-data-wipe-assert and git-data-wipe-access (promoted; the access suite's floors are reported by printf + exit 1 at its end), scripts/lib/git-data-wipe-runs (covered, mutant floor and assertion floor). +2 (#10099): deploy-arm, resolve-regenerable-conflicts — floors newly visible after the `<<<` opener rejection un-hid them (the defect's own damage shape; #6604 precedent: a derivation widening ratchets the gain in the same commit). +1 (closing-prose technical-fork gate): pre-closing-technical-fork-gate (promoted). +4 (#6604 PR B): luks-monitor, workspaces-luks-rollback-refusal, workspaces-luks-freeze, workspaces-luks-staging (promoted; the three harness suites became derivable through the sourced-harness counter widening). +5 (#8289): lint-questionnaire-identity, ticket-triage-mirror-parity (RETIRED 2026-09-23 by #8306/ADR-245 with the hand-ported mirror it guarded, and SUCCEEDED the same day by `plugins/soleur/test/ticket-triage-clauses.test.sh`, which keeps the clause-presence half the identity assertion never covered; the floor is NOT lowered because it is an absolute hand-ratchet and the live population measured 181 against it, so no re-ratchet is owed), lint-rejected-register, go-routing-table-parity, pre-ask-technical-fork-gate (promoted). +1 (#8159): cloud-mode-postmerge-evidence-8159. +1 (#8159): precommit-guard via COVERED_DIRS widening. +1 (#8175): lint-migrated-rule-ids. +1 (#8149): pr-fanout-ledger. +2 (#7652): repo-write-boundary, fixture-dir-operand-assert
cases=$((cases + 1))
if [[ "$n_fires" -ge "$MIN_FIRING_SUITES" ]]; then
  pass "firing-floor population at or above the ratchet ($n_fires >= $MIN_FIRING_SUITES)"
else
  fail "firing-floor population SHRANK to $n_fires (ratchet is $MIN_FIRING_SUITES) — a floor stopped being mutation-tested"
fi

# --- ARM 4: closure over the repository --------------------------------------------------
# Every floor-bearing suite is either COVERED or in the DECLARED deferral ledger. The
# `total` is swept INDEPENDENTLY over the whole repo from floor shape, and both scopes are
# declared regexes — so a new floor-bearing suite in a directory nobody anticipated lands
# in neither and is NAMED here rather than disappearing.
cases=$((cases + 1))
if [[ "$n_unclassified" -eq 0 ]]; then
  pass "closure holds: every floor-bearing suite is covered ($n_covered) or declared-deferred ($n_deferred), total $n_total"
else
  fail "closure BROKEN: $n_unclassified floor-bearing suite(s) are in NEITHER the covered scope nor the declared deferral ledger:"
  while IFS= read -r f; do [[ -n "$f" ]] && printf '        %s\n' "$f"; done < "$UNCLASSIFIED"
fi

# --- ARM 5: no suite is counted in both scopes -------------------------------------------
# Double-counting would satisfy an arithmetic identity while covering nothing.
cases=$((cases + 1))
if [[ "$n_double" -eq 0 ]]; then
  pass "no suite is counted in both the covered scope and the deferral ledger"
else
  fail "$n_double suite(s) match BOTH scopes — double-counted, so the ledger overstates coverage"
fi

# --- ARM 5b: the sweep's scope is strictly wider than the covered scope ------------------
# Without this the whole closure check is satisfiable by sweeping only the covered
# directories, which would make it trivially true and prove nothing.
cases=$((cases + 1))
if [[ "$n_deferred" -gt 0 && "$n_total" -gt "$n_covered" ]]; then
  pass "the repo-wide sweep reaches outside the covered directories ($n_deferred declared-deferred)"
else
  fail "the repo-wide sweep found nothing outside the covered directories — the closure check has become circular"
fi

# --- ARM 5c: the deferral ledger may only SHRINK -----------------------------------------
# Closure (ARM 4) stops a floor-bearing suite ESCAPING classification. It does not stop the
# deferred set ACCRETING: `DEFERRED_DIRS` is a directory regex with no upper bound, so a new
# vacuous-floored suite dropped into any deferred directory lands in the ledger and the guard
# stays green while the debt grows with CI's blessing. This ratchet closes that leak — it may
# only be lowered, never raised, so promoting a suite is the ONLY way to move it.
#
# Of the 43 deferred on 2026-08-16: 8 are measured NO_FIRE (the defect this PR fixes in the
# covered scope), 33 are CONSTRUCTION (mutant not constructible — status unknown, not
# known-bad), and 2 already FIRE unmodified. The 8 are named and tracked in issue #7580.
#
# WIDENING SCOPE NEEDS A PER-SCOPE RATCHET FIRST. MAX_CONSTRUCTION_FAILURES below is GLOBAL
# and sits at exactly its current value with zero headroom; promoting the deferred
# directories wholesale would push it from 15 to ~33 and ARM 2 would stop discriminating.
# RAISED 46 -> 47 by #7552, for exactly one file, and against this arm's own instruction —
# stated here rather than done quietly.
#
# The file is apps/web-platform/infra/zot-config-deadlines.test.sh: a new suite that renders the
# registry host's config and boots the pinned zot digest against it. Neither sanctioned out was
# available to it. "Cover it" is directory-granular, and adding one file to COVERED_DIRS while
# its directory remains in DEFERRED_DIRS trips ARM 4's double-count check. "Promote its
# directory" is blocked by this file's own prerequisite two paragraphs up — the per-scope
# construction ratchet does not exist yet, and wholesale promotion would push
# MAX_CONSTRUCTION_FAILURES from 15 to ~33 and stop ARM 2 discriminating. ARM 2b now classifies
# that scope in place instead, which is the per-scope ratchet this paragraph asks for.
#
# That leaves only "ship the suite with no anti-vacuity floor", which is the opposite of what
# this ratchet exists to encourage. The floor was instead made mutant-CONSTRUCTIBLE first (a
# literal bound adjacent to the test), so it is deferred by DIRECTORY alone and would pass the
# covered arm today if the partition allowed a single file through.
#
# The seam that removes this exception is tracked in #7585; when it lands, promote that file and
# return this to 46. Do NOT treat this bump as precedent for the next one — the correct response
# to a second occurrence is to build the seam, not to add another line here.
MAX_DEFERRED=47
cases=$((cases + 1))
if [[ "$n_deferred" -le "$MAX_DEFERRED" ]]; then
  pass "deferral ledger within its shrink-only ratchet ($n_deferred <= $MAX_DEFERRED)"
else
  fail "deferral ledger GREW to $n_deferred (ratchet is $MAX_DEFERRED). A new floor-bearing suite landed in a deferred directory: cover it, or promote its directory into COVERED_DIRS — do NOT raise this number."
fi

# ARM 6 (an absolute `MIN_POPULATION` floor on the covered set) was DELETED as subsumed.
# ARM 3's `n_fires >= MIN_FIRING_SUITES` already implies a covered population at least that
# large, and ARM 5b already catches a sweep that has stopped reaching outside the covered
# directories. Two loose floors on one quantity are weaker than one tight floor: the deleted
# arm discriminated only in the narrow band where covered sat between the firing ratchet and
# 30 AND construction failures were few, and it invited being read as the population guard it
# was not.

# --- ARM 7: NEGATIVE CONTROL --------------------------------------------------------------
# The arms above must be CAPABLE of failing. This builds the PRE-FIX shape by hand — a
# floor that reports through `fail` — and asserts it exits 0 under the same neutering. If
# this control ever turns non-zero, the arms above have stopped discriminating and this
# whole file is decorative.
control="$SUITE_TMP/prefix-shape.sh"
{
  printf '%s\n' '#!/usr/bin/env bash'
  printf '%s\n' 'set -euo pipefail'
  printf '%s\n' 'command_not_found_handle() { return 0; }'
  printf '%s\n' 'passes=0; fails=0; cases=0'
  # `-lt 1` deliberately, not a copy of a real floor: cases=0 fires any positive threshold,
  # so restating 75/121 here would only go stale when a floor is ratcheted.
  printf '%s\n' 'if [[ "$cases" -lt 1 ]]; then'
  printf '%s\n' '  fail "vacuity guard: only $cases assertions ran"'
  printf '%s\n' 'fi'
  printf '%s\n' 'exit 0'
} > "$control"
cases=$((cases + 1))
control_verdict="$(classify_mutant "$control")"
if [[ "$control_verdict" == "NO_FIRE" ]]; then
  pass "negative control: the pre-fix fail()-routed floor DOES exit 0 when neutered (so the arms above discriminate)"
else
  fail "negative control classified $control_verdict, expected NO_FIRE — this suite can no longer tell the two forms apart"
fi

# --- ARM 8: CONSTRUCTION-FAILURE CONTROL --------------------------------------------------
# The oracle must report a crash as a crash, never as a pass. This is the regression pin
# for the equivalent-mutant class: a floor whose threshold is unbound dies before the
# comparison, exits non-zero, and a bare `rc != 0` oracle would score it green.
crashctl="$SUITE_TMP/crash-shape.sh"
{
  printf '%s\n' '#!/usr/bin/env bash'
  printf '%s\n' 'set -euo pipefail'
  printf '%s\n' 'command_not_found_handle() { return 0; }'
  printf '%s\n' 'cases=0'
  printf '%s\n' 'if [[ "$cases" -lt "$MIN_NEVER_BOUND" ]]; then'
  printf '%s\n' '  printf "[FATAL] floor\\n" >&2; exit 1'
  printf '%s\n' 'fi'
  printf '%s\n' 'exit 0'
} > "$crashctl"
cases=$((cases + 1))
crash_verdict="$(classify_mutant "$crashctl")"
if [[ "$crash_verdict" == "CONSTRUCTION" ]]; then
  pass "construction control: an unbound threshold is reported as a construction failure, never as a fired floor"
else
  fail "construction control classified $crash_verdict, expected CONSTRUCTION — a crash is indistinguishable from a fired floor and the mutation arm is vacuous"
fi

# --- ARM 8b: PERMISSIVENESS BOUND ----------------------------------------------------------
# ARM 8 bounds the oracle in the STRICT direction (a crash must not read as a fire). Nothing
# bounded it in the PERMISSIVE direction: widening the sentinel vocabulary inflates `n_fires`
# and deflates `n_construct`, and both ratchets move that way (`-ge` and `-le`), so a looser
# oracle reports a healthier population with every arm green. Measured during review: adding
# `|FAIL|error|expected|vacuous` to the vocabulary moved fires 24 -> 27 with nothing red.
#
# This control exits NON-ZERO while printing text that carries no floor sentinel. It must NOT
# classify FIRES. Any vocabulary broad enough to match ordinary diagnostic prose fails here.
permctl="$SUITE_TMP/permissive-shape.sh"
{
  printf '%s\n' '#!/usr/bin/env bash'
  printf '%s\n' 'set -euo pipefail'
  printf '%s\n' 'command_not_found_handle() { return 0; }'
  printf '%s\n' 'echo "the configured value was not what the step expected" >&2'
  printf '%s\n' 'exit 1'
} > "$permctl"
cases=$((cases + 1))
perm_verdict="$(classify_mutant "$permctl")"
if [[ "$perm_verdict" != "FIRES" ]]; then
  pass "permissiveness bound: a non-zero exit with no floor sentinel is NOT scored FIRES (got $perm_verdict)"
else
  fail "permissiveness bound: generic diagnostic prose scored FIRES — the sentinel vocabulary is broad enough to match any failing mutant, so n_fires is inflated and the ratchets move the permissive way"
fi

# --- ARM 8c: `<<<` HERE-STRINGS NEVER OPEN A HEREDOC SPAN (#10099) ------------------------
# A here-string's second `<` used to satisfy the opener regex — `'word` was read as a tag that
# never terminates, blanking every later line (the phantom that hid
# lint-shell-trace-credential-refusal's MIN_ASSERTIONS floor on #10051's merge-queue attempt).
# Two pins, both against a synthesized suite: (a) a `<<< 'literal'` line must not hide the
# floor below it — the defect's exact damage shape; (b) a REAL heredoc must still blank its
# body — the fix must not stop legitimate extraction. The decoy uses a DIFFERENT tag than the
# here-string's would-be opener so a leak is detectable, and the span terminates cleanly
# before the real floor.
hs_fx="$SUITE_TMP/here-string-fixture.sh"
# The decoy heredoc opener is ASSEMBLED (`_hs_lt`), never literal: a bare `<<` token here would
# open a real span in the FIXTURE the moment it were written with the token inline — and keeps
# this file consistent with the de-tokenization convention the same defect forced on the
# loopback suite in #10228.
_hs_lt='<'
{
  printf '%s\n' '#!/usr/bin/env bash'
  printf '%s\n' 'cases=0'
  printf '%s\n' "grep -qE 'pat' <<< 'literal'"
  printf '%s\n' 'cases=$((cases + 1))'
  printf '%s\n' "cat ${_hs_lt}${_hs_lt}'HSD'"
  printf '%s\n' 'if [ "$cases" -lt 999 ]; then :; fi'
  printf '%s\n' 'HSD'
  # Multi-line if/fi: build_mutant slices to a standalone `fi` and cannot reconstruct a one-line
  # `if … fi` floor (the mutant would die as a construction failure rather than score FIRES).
  printf '%s\n' 'if [ "$cases" -lt 5 ]; then'
  printf '%s\n' '  printf "FAIL - ANTI-VACUITY: only %s assertions ran\n" "$cases" >&2'
  printf '%s\n' '  exit 1'
  printf '%s\n' 'fi'
} > "$hs_fx"

cases=$((cases + 1))
_hs_floors="$(floor_lines_of "$hs_fx")"
# `<<<` here-string feeds, not `producer | grep -q` — under pipefail a producer failure would
# read as a miss (grep-q-pipe-guard #9217). This file is the detector's own home: a `<<<` in
# ITS source is now safe precisely because of the fix under test (predecessor-`<` rejection).
if grep -qE ':[[:space:]]*if \[ "\$cases" -lt 5 \]' <<< "$_hs_floors" && \
   ! grep -q 'lt 999' <<< "$_hs_floors"; then
  pass "here-string fixture: floor after a \`<<<\` line is detected, and a real-heredoc decoy floor stays excluded"
else
  fail "here-string fixture misclassified — \`<<<\` hid the tail floor OR a heredoc-body line leaked into candidates"
fi

# The same fixture through the mutant oracle end-to-end: the floor FIRES (it can reach its
# own exit), which is the property the phantom-span defect silently removed.
cases=$((cases + 1))
if [[ "$(classify_suite "$hs_fx")" == "FIRES" ]]; then
  pass "here-string fixture's floor scores FIRES under neutered machinery"
else
  fail "here-string fixture scored $(classify_suite "$hs_fx") — the post-\`<<<\` floor cannot fire under a neutered assertion machinery"
fi

# --- ARM 9: SYNTHESIZED OUT-OF-POPULATION MUST-PASS CONTROL -------------------------------
# Counter and helper names that appear nowhere else in the repo, and NOT named `*.test.sh`
# so it sits outside the derived population by construction. A control that is also a
# subject is not a control — the two suites previously used here were population members
# already exercised by the main loop.
FIXTURE="$REPO_ROOT/scripts/fixtures/vacuity-contract-control.sh"
cases=$((cases + 1))
if [[ -f "$FIXTURE" ]]; then
  pass "synthesized control fixture is present"
else
  fail "synthesized control fixture is missing at $FIXTURE — the must-PASS arm below is vacuous"
fi

cases=$((cases + 1))
if [[ -f "$FIXTURE" ]] && bash "$FIXTURE" >/dev/null 2>&1; then
  pass "synthesized control fixture runs green unmodified (the guard accepts a compliant shape it did not author)"
else
  fail "synthesized control fixture does not run green — the contract is not satisfiable by a third naming scheme"
fi

cases=$((cases + 1))
if [[ -f "$FIXTURE" ]] && ! grep -qE '^(scripts/fixtures/)' "$COVERED" 2>/dev/null; then
  pass "synthesized control sits OUTSIDE the derived population (it is a control, not a subject)"
else
  fail "the synthesized control has entered the derived population — it is no longer an independent control"
fi

# Its floor must fire under the same machinery, proving the derivation generalises past the
# names it was written against.
cases=$((cases + 1))
fixture_verdict="CONSTRUCTION"
if [[ -f "$FIXTURE" ]]; then
  fx_ln="$(floor_lines_of "$FIXTURE" | head -1 | cut -d: -f1)"
  if [[ -n "$fx_ln" ]] && build_mutant "$FIXTURE" "$fx_ln" "$SUITE_TMP/fixture.mutant.sh"; then
    fixture_verdict="$(classify_mutant "$SUITE_TMP/fixture.mutant.sh")"
  fi
fi
if [[ "$fixture_verdict" == "FIRES" ]]; then
  pass "synthesized control's floor FIRES under neutering despite third-party counter names (tally/good/bad_n)"
else
  fail "synthesized control's floor classified $fixture_verdict — the derivation only works against names it was written for"
fi

# --- ARM 10: conservation is non-tautological ---------------------------------------------
# `passes + fails == cases` is load-bearing ONLY when `cases` moves independently of the
# verdict. A counter incremented INSIDE both verdict helpers moves WITH the verdict, so
# stubbing `fail` drops the row and its count together and the identity still holds under
# the exact fault it exists to catch. Measured on the `ok`/`bad` shape before the fix:
# `conservation GREEN — defect hidden`, RC=0.
#
# Checked statically and structurally: no suite carrying a conservation check may increment
# its case counter inside a verdict helper body. Static because running 40 full suites here
# would make this guard as slow and flaky as the batteries it guards.
CONSERVING="$SUITE_TMP/conserving.txt"; : > "$CONSERVING"
while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  if grep -qaE '\[FATAL\] accounting' "$f"; then printf '%s\n' "$f" >> "$CONSERVING"; fi
done < <(cat "$COVERED" "$DEFERRED")
n_conserving=$(wc -l < "$CONSERVING")

# Raised from 18 when the deferred scope joined this population (#7580). It was accurate for a
# COVERED-only population and became stale-low by the deferred suites the moment they started
# carrying conservation checks; a shrink-only ratchet left un-raised silently fails to capture
# the gain it exists to lock in. Raised 32 -> 33 when fanout-suite-scope.test.sh gained one
# (#7553): its floor read PASS+FAIL, the counter a neutered verdict helper keeps moving.
MIN_CONSERVING=34  # +1 (#10099): deploy-arm's `[FATAL] accounting` check becomes visible once its floor is derivable.
cases=$((cases + 1))
if [[ "$n_conserving" -ge "$MIN_CONSERVING" ]]; then
  pass "suites carrying an accounting-conservation check: $n_conserving (>= $MIN_CONSERVING)"
else
  fail "only $n_conserving suite(s) carry a conservation check, ratchet is $MIN_CONSERVING — a conservation check was removed"
fi

# Every conserving suite must report its conservation failure DIRECTLY. A conservation
# check that calls `fail` has the same defect as a floor that calls `fail`.
tautological=""
direct_ok=1
while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  # The sentinel must be emitted by a printf, i.e. NOT routed through the suite's own verdict
  # helper. This checks the emitter, not the redirect: the `>&2` frequently sits on a
  # continuation line, so requiring it here would false-fail correct suites.
  if ! grep -qaE "printf.*\[FATAL\] accounting" "$f"; then
    direct_ok=0; tautological="$tautological $f(not-direct)"
  fi
done < "$CONSERVING"
cases=$((cases + 1))
if [[ "$direct_ok" -eq 1 ]]; then
  pass "every conservation check reports directly, never through the suite's own verdict helpers"
else
  fail "conservation check(s) not reported directly:$tautological"
fi

# No conserving suite may increment its case counter inside a verdict helper body, and none
# may increment inside a command substitution (a subshell discards it). `$\([^(]` is the
# COMMAND substitution `$(`; a pattern without the `[^(]` also matches the arithmetic `$((`
# and is unsatisfiable for any file that increments a counter at all.
subshell_offenders=""
while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  # Counter names are DERIVED per file, not hardcoded. A literal alternation
  # `(cases|ASSERTED|asserts|tally)` under case-sensitive grep silently exempted the two
  # suites in this very PR that name their counter `CASES` — the arm passed because it could
  # not see them, which is the vacuity class this file exists to close.
  local_alt="$(counters_of "$f" | paste -sd'|' -)"
  [[ -n "$local_alt" ]] || continue
  if grep -qaE "\\$\([^(][^)]*\b(${local_alt})\b[^)]*\+ *1" "$f"; then
    subshell_offenders="$subshell_offenders $f"
  fi
done < "$CONSERVING"
cases=$((cases + 1))
if [[ -z "$subshell_offenders" ]]; then
  pass "no case-counter increment sits inside a command substitution (a subshell would discard it)"
else
  fail "case-counter increment inside a command substitution — discarded to a subshell:$subshell_offenders"
fi

# --- ARM 10d: the CASE counter must not move INSIDE a verdict helper ------------------------
# ADR-193 Decision #2, and until now only CLAIMED. A case counter incremented inside the
# verdict helpers moves WITH the verdict, so stubbing one drops the row and its count together
# and the identity holds under the exact fault it exists to catch — the tautology measured as
# `conservation GREEN — defect hidden`, RC=0.
#
# The CASE counter is derived from the conservation identity itself: in
# `if [[ $((A + B)) -ne "$C" ]]` the right operand C is the case counter, and A/B are the
# verdict counters. Deriving it this way rather than matching every counter is load-bearing —
# a first attempt flagged `passes=$((passes + 1))` inside `pass()` for every suite including
# the two reference implementations, because a verdict helper incrementing its OWN verdict
# counter is correct and expected.
helper_offenders=""
while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  case_ctr="$( { grep -aoE 'if \[\[ \$\(\([^)]*\)\) -ne "?\$\{?[A-Za-z_][A-Za-z0-9_]*' "$f" || true; } \
    | sed -E 's/.*-ne "?\$\{?//' | head -1)"
  [[ -n "$case_ctr" ]] || continue
  # Extract each verdict-helper body by brace depth and look for the CASE counter in it.
  # The VERDICT counters are the two operands on the left of the identity.
  vdt="$( { grep -aoE 'if \[\[ \$\(\([^)]*\)\) -ne' "$f" || true; } | head -1 \
    | sed -E 's/^if \[\[ \$\(\(//; s/\)\) -ne$//' | tr -cd 'A-Za-z0-9_ ' | tr ' ' '|' | sed 's/||*/|/g; s/^|//; s/|$//')"
  [[ -n "$vdt" ]] || continue
  # A function is a TERMINAL VERDICT HELPER only if it moves a verdict counter. A wrapper
  # that merely CALLS one (expect_rc, eq, neg, assert_eq) is the correct home for the case
  # increment — flagging those was a false positive on every reference implementation.
  hit="$(awk -v ctr="$case_ctr" -v vdt="$vdt" '
    /^[a-zA-Z_][a-zA-Z0-9_]*\(\)[[:space:]]*\{/ { inh = 1; depth = 0; name = $0; sub(/\(\).*/, "", name); hasc = 0; hasv = 0 }
    inh {
      d = gsub(/\{/, "{"); depth += d
      d = gsub(/\}/, "}"); depth -= d
      if ($0 ~ ctr "[[:space:]]*=[[:space:]]*\\$\\(\\(" || $0 ~ "\\(\\([[:space:]]*" ctr "\\+\\+") hasc = 1
      if ($0 ~ "(" vdt ")[[:space:]]*=[[:space:]]*\\$\\(\\(") hasv = 1
      if (depth <= 0) { inh = 0; if (hasc && hasv) print name }
    }
  ' "$f" 2>/dev/null | sort -u || true)"
  while IFS= read -r h; do
    [[ -n "$h" ]] || continue
    helper_offenders="$helper_offenders ${f}:${h}()"
  done <<< "$hit"
done < "$CONSERVING"
cases=$((cases + 1))
if [[ -z "$helper_offenders" ]]; then
  pass "no CASE counter is incremented inside a verdict helper (the identity stays non-tautological)"
else
  fail "CASE counter incremented INSIDE a verdict helper — conservation becomes a tautology:$helper_offenders"
fi

# --- ARM 10e: conservation is EXECUTED, not just spelled ------------------------------------
# Arms 10a-10d are static: they grep for the sentinel, for direct reporting, and for where the
# increments sit. All four are satisfied by a conservation block whose comparison has been
# gutted — replacing the condition with `if false; then` while keeping the printf and the
# `exit 1` inside left the whole guard byte-identical green, which is the "certifies spelling,
# not behaviour" class this file exists to close, one level up.
#
# So this arm RUNS a conservation check. The synthesized fixture is the subject because it is
# outside the derived population and cheap: stub its verdict helper to a no-op, and the case
# counter keeps moving while the verdict does not, which is exactly the fault conservation
# exists to catch. It must exit non-zero AND name the accounting sentinel.
cases=$((cases + 1))
cons_exec="$SUITE_TMP/conservation-exec.sh"
if [[ -f "$FIXTURE" ]]; then
  # Stub the fixture's success helper AFTER its definition, leaving everything else intact.
  awk '{ print } /^yay\(\)/ { print "yay() { :; }" }' "$FIXTURE" > "$cons_exec"
fi
ce_rc=0
ce_err="$cons_exec.err"
if [[ -s "$cons_exec" ]]; then
  bash "$cons_exec" >/dev/null 2>"$ce_err" || ce_rc=$?
fi
if [[ "$ce_rc" -ne 0 ]] && grep -qaE '\[FATAL\] accounting' "$ce_err"; then
  pass "conservation EXECUTES: a neutered verdict helper is caught by the accounting identity (exit $ce_rc)"
else
  fail "conservation did not fire when a verdict helper was neutered (exit $ce_rc) — the identity is spelled but not enforced; a gutted comparison would pass every static arm above"
fi

# --- ARM 11: the PROMOTED_FILES single-site pin discriminates (#11899) ----------------------
# The pin beside the canonical assignment counts every ASSIGNMENT-SHAPED `PROMOTED_FILES`
# site in this file — column-0 or indented, any quote form, `+=` appends included — and
# exits 1 on any count but one. Each row below grades a mutation with THE PIN LINE
# ITSELF, extracted verbatim and run inside a scratch probe — the pin reads the probe's own
# BASH_SOURCE, so the mechanism under test is the real one, never a restated count.
_pf_self="${BASH_SOURCE[0]}"
_pf_name='PROMOTED_FILES'
# The pin is the only indented `[ "$(grep -cE … PROMOTED_FILES …` line in this file: it
# sits inside a `[` test precisely so its own text can never satisfy the
# `^[[:space:]]*PROMOTED_FILES` anchor it counts, and this extraction finds it by that
# shape rather than by a line number that drifts.
_pf_pin_ln="$(grep -m1 -nE '^[[:space:]]+\[ "\$\(grep -cE .*PROMOTED_FILES' "$_pf_self" | cut -d: -f1 || true)"
_pf_pin_line=""
if [[ -n "$_pf_pin_ln" ]]; then
  _pf_pin_line="$(sed -n "${_pf_pin_ln}p" "$_pf_self")"
fi
_pf_canonical="$(grep -m1 -E "^${_pf_name}='" "$_pf_self" || true)"

cases=$((cases + 1))
if [[ -n "$_pf_pin_line" && -n "$_pf_canonical" ]] \
   && [ "$(grep -cE "^[[:space:]]*${_pf_name}[+]?=" "$_pf_self")" -eq 1 ]; then
  pass "the single-site pin is present and the file carries exactly one ${_pf_name} assignment-shaped site"
else
  fail "the single-site pin is missing, or the file no longer carries exactly one ${_pf_name} assignment-shaped site — the probe rows below would grade a pin that does not exist"
fi

# Each probe carries ONLY the pin line plus the site-shaped lines under test; running it
# executes the real pin against the probe's own text — the mutation is graded by the pin,
# not by a paraphrase of it.
mk_pf_probe() { # <out> [probe-line]...
  local out="$1" _l
  shift
  { printf '%s\n' "$_pf_pin_line"; for _l in "$@"; do printf '%s\n' "$_l"; done; } > "$out"
}

# probe_built <probe> [required-substring]... — the explicit probe-construction verdict.
# Without it, a probe that failed to build (empty, missing, or lacking its decoy line)
# still exits non-zero under `bash` — the pin inside it fires on a count of 0 — and
# grading that as "the pin caught the mutation" is a grading vacuity: the row certifies
# a pin that never saw the fault it is claimed to have caught.
probe_built() { # <probe> [required-substring]...
  local probe="$1" _d
  shift
  [[ -s "$probe" ]] || return 1
  for _d in "$@"; do grep -qF "$_d" "$probe" || return 1; done
  return 0
}

cases=$((cases + 1))
_pf_a="$SUITE_TMP/pf-probe-second-site.sh"
if mk_pf_probe "$_pf_a" "$_pf_canonical" "${_pf_name}='^(second-site-decoy)\$'" \
   && probe_built "$_pf_a" "$_pf_pin_line" "${_pf_name}='^(second-site-decoy)"; then
  _pf_a_rc=0
  bash "$_pf_a" >/dev/null 2>&1 || _pf_a_rc=$?
  if [[ "$_pf_a_rc" -ne 0 ]]; then
    pass "a second column-0 ${_pf_name} assignment site is RED — the pin fires inside the probe (rc $_pf_a_rc)"
  else
    fail "a second ${_pf_name} assignment site went GREEN — the single-site pin does not fire; stale-snapshot drift is silently last-wins again"
  fi
else
  fail "second-site probe failed to build or lacks its decoy — the row would grade a pin that never saw the mutation"
fi

cases=$((cases + 1))
_pf_b="$SUITE_TMP/pf-probe-deleted-site.sh"
if mk_pf_probe "$_pf_b" && probe_built "$_pf_b" "$_pf_pin_line"; then
  _pf_b_rc=0
  bash "$_pf_b" >/dev/null 2>&1 || _pf_b_rc=$?
  if [[ "$_pf_b_rc" -ne 0 ]]; then
    pass "deleting the only ${_pf_name} assignment site is RED — the pin fires on a zero count (rc $_pf_b_rc)"
  else
    fail "a file with no ${_pf_name} assignment at all went GREEN — the pin accepts a zero count"
  fi
else
  fail "deleted-site probe failed to build — the row would grade a pin that never ran"
fi

cases=$((cases + 1))
_pf_c="$SUITE_TMP/pf-probe-comment-site.sh"
if mk_pf_probe "$_pf_c" "$_pf_canonical" "# stale-site lookalike: ${_pf_name}='^(comment-decoy)\$' inside a comment never counts" \
   && probe_built "$_pf_c" "$_pf_pin_line" "${_pf_name}='^(comment-decoy)"; then
  _pf_c_rc=0
  bash "$_pf_c" >/dev/null 2>&1 || _pf_c_rc=$?
  if [[ "$_pf_c_rc" -eq 0 ]]; then
    pass "a '#'-prefixed comment carrying a literal ${_pf_name}='…' text does NOT count as a site — comments can never self-match the pin"
  else
    fail "a comment line containing ${_pf_name}=' text fired the pin (rc $_pf_c_rc) — the anchor is not comment-safe"
  fi
else
  fail "comment-site probe failed to build or lacks its decoy — the row would grade a pin that never saw the mutation"
fi

cases=$((cases + 1))
_pf_d="$SUITE_TMP/pf-probe-indented-site.sh"
if mk_pf_probe "$_pf_d" "$_pf_canonical" "  ${_pf_name}='^(indented-decoy)\$'" \
   && probe_built "$_pf_d" "$_pf_pin_line" "${_pf_name}='^(indented-decoy)"; then
  _pf_d_rc=0
  bash "$_pf_d" >/dev/null 2>&1 || _pf_d_rc=$?
  if [[ "$_pf_d_rc" -ne 0 ]]; then
    pass "an indented second ${_pf_name} site is RED — leading whitespace no longer hides a last-wins drift site from the pin (rc $_pf_d_rc)"
  else
    fail "an indented ${_pf_name}='…' site went GREEN — the pin's anchor is column-0-bound and an indented assignment smuggles a second site past it"
  fi
else
  fail "indented-site probe failed to build or lacks its decoy — the row would grade a pin that never saw the mutation"
fi

cases=$((cases + 1))
_pf_e="$SUITE_TMP/pf-probe-dq-site.sh"
if mk_pf_probe "$_pf_e" "$_pf_canonical" "${_pf_name}=\"^(dq-decoy)\$\"" \
   && probe_built "$_pf_e" "$_pf_pin_line" "${_pf_name}=\"^(dq-decoy)"; then
  _pf_e_rc=0
  bash "$_pf_e" >/dev/null 2>&1 || _pf_e_rc=$?
  if [[ "$_pf_e_rc" -ne 0 ]]; then
    pass "a double-quoted ${_pf_name}=\"…\" site is RED — quote style cannot launder a second assignment (rc $_pf_e_rc)"
  else
    fail "a double-quoted ${_pf_name}=\"…\" site went GREEN — the pin counted only the single-quoted form"
  fi
else
  fail "double-quoted-site probe failed to build or lacks its decoy — the row would grade a pin that never saw the mutation"
fi

cases=$((cases + 1))
_pf_f="$SUITE_TMP/pf-probe-append-site.sh"
if mk_pf_probe "$_pf_f" "$_pf_canonical" "${_pf_name}+='|rogue-promotion'" \
   && probe_built "$_pf_f" "$_pf_pin_line" "${_pf_name}+='|rogue"; then
  _pf_f_rc=0
  bash "$_pf_f" >/dev/null 2>&1 || _pf_f_rc=$?
  if [[ "$_pf_f_rc" -ne 0 ]]; then
    pass "a ${_pf_name}+= append site is RED — an appended alternation silently widens the promoted set without touching the canonical line (rc $_pf_f_rc)"
  else
    fail "a ${_pf_name}+='…' append went GREEN — the pin counted only plain '=' sites and an append smuggles entries into the promoted set"
  fi
else
  fail "append-site probe failed to build or lacks its decoy — the row would grade a pin that never saw the mutation"
fi

# ---------------------------------------------------------------------------------------
# THIS SUITE'S OWN FLOOR. The same rule it enforces on the others: reported directly, never
# through `fail`, so it cannot be silenced by the fault it exists to catch. Ratcheted by
# hand; never derived from a variable this file computes, because a floor that descends
# with the thing it guards is not a floor.
# ---------------------------------------------------------------------------------------
MIN_META_CASES=20
if [[ "$cases" -lt "$MIN_META_CASES" ]]; then
  printf '\n[FATAL] meta-guard vacuity: only %d assertion(s) ran; expected >= %d.\n' \
    "$cases" "$MIN_META_CASES" >&2
  printf 'Total: %d passed, %d failed (%d assertions)\n' "$passes" "$fails" "$cases"
  exit 1
fi

# ACCOUNTING CONSERVATION — the arm that actually catches a neutered `fail()`.
# The floor above catches "no assertions RAN". It cannot catch "assertions ran and their
# verdicts were discarded", because `cases` is incremented at the CALL SITE and never by
# `fail` — so stubbing `fail` leaves `cases` at full value, the floor is satisfied, and the
# suite exits 0 with real failures silenced.
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf '\n[FATAL] accounting: passes+fails (%d) != cases (%d).\n' "$((passes + fails))" "$cases" >&2
  if [[ $((passes + fails)) -lt "$cases" ]]; then
    printf '  An assertion was counted but its verdict was not recorded — that is what a neutered pass()/fail() looks like.\n' >&2
  else
    printf '  A verdict was recorded at a call site with no `cases=$((cases + 1))` before it.\n' >&2
  fi
  exit 1
fi


# KNOWN-NEGATIVE SELF-TEST (#7546 review). Ported from infra-config-gate.test.sh, which was the
# ONLY one of the four sibling suites to carry it -- and the only one that survived the mutation
# below. An assertion harness that has never been shown to emit a FAIL has not returned a pass.
#
# MEASURED on a sandbox copy, with a genuine defect present (a covered suite's floor neutered --
# a defect this guard exists to catch): swapping this suite's fail() to record a pass instead
# left it reporting `19 passed, 0 failed`, rc=0, and the finding printed verbatim as
# `[ok] 1 covered suite(s) have a floor that EXITS 0 under a neutered assertion machinery`.
# The accounting identity above held throughout -- passes+fails == cases is balanced by a SWAP,
# because one verdict left a bucket and entered another. That is the whole blind spot: a
# conservation law cannot see a transfer.
#
# This matters more here than in the siblings: the suite whose stated purpose is catching a
# floor enforced THROUGH the machinery it guards was itself enforced through the machinery it
# guards. Runs in a subshell so the side effects stay off the parent's tally.
if ( _p0="$passes"; _f0="$fails"
     fail "self-test (expected -- this line proves fail() records a FAILURE)" >/dev/null 2>&1
     [[ "$fails" -eq $((_f0 + 1)) && "$passes" -eq "$_p0" ]] ); then
  :
else
  echo "harness self-test: the REAL fail() does not record a failure into fails -- it is neutered, or it records failures as passes. Every verdict above is unverifiable." >&2
  exit 1
fi

printf 'Total: %d passed, %d failed (%d assertions)\n' "$passes" "$fails" "$cases"
[[ "$fails" -eq 0 ]]
