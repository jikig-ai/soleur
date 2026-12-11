#!/usr/bin/env bash
# PreToolUse(Bash) hook: blocks `gh pr ready` and `gh pr merge --auto` when the
# PR (or its linked plan/spec) declares a post-deploy SOAK close-criterion for a
# tracker issue that is NOT enrolled in the follow-through sweeper.
#
# Mechanical twin of ship/SKILL.md §"Soak-Gated Follow-Through Enrollment Gate"
# (wg-pm-class-followthrough-for-operator-dogfood). Closes the bypass class where
# the agent skips /ship Phase 5.5 and goes straight to `gh pr ready`/`--auto`.
#
# Why: 2026-06-29 shipped TWO soak-gated closures in PROSE with no sweeper
# enrollment (PR #5675/#5689, PR #5671/#5673). Phase 7 Step 3.5's ⏳-only scan
# never fired and both trackers were left to rot open on human memory.
#
# Contract-inherited PreToolUse(Bash) input shape (sibling-hook parity):
#   .tool_input.command (string), .cwd (string)
#
# Fail-open conditions (exit 0 silently):
#   - input lacks .cwd or path is not an absolute existing directory
#   - command is not `gh pr ready` / `gh pr merge --auto`
#   - cannot read PR body (no PR yet / gh unauthenticated)
#   - PR body has no soak signal
#   - operator-attestation override present AND it names no session-held
#     executor (see "A SESSION IS NOT AN EXECUTOR" below)
#   - a referenced tracker cannot be resolved (gh error) — the SKILL gate +
#     agent remain the backstop for the ambiguous case. NOT when the override is
#     void: that PR has already shown it has no executor, so it must prove one.
#
# Fail-closed condition (deny + emit_incident):
#   - a soak signal is present AND >=1 referenced OPEN tracker is definitively
#     NOT enrolled (missing follow-through label, directive, or on-disk script)
#   - the override is void AND no referenced tracker is OPEN and enrolled
# Accepted residual: deleting the void override clears the last condition.

set -eo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/incidents.sh" 2>/dev/null || true

# shellcheck source=lib/hook-input.sh
# FAIL-HARD (no `|| true`): a fail-soft source leaves hook_parse_input
# undefined, the hook dies at the call under `set -e`, prints nothing, exits
# non-zero, and the tool proceeds — defect 2 of #7164, reintroduced one line
# above where every test points.
source "$(dirname "${BASH_SOURCE[0]}")/lib/hook-input.sh"

# The source above is fail-hard, but 12 of the 20 hooks run `set -uo pipefail`
# WITHOUT -e. There a missing helper makes hook_parse_input return 127, `!`
# inverts that to true, the response functions are 127 too, and the hook reaches
# `exit 0` — a clean pass-through with no row and no prompt, which is defect 2
# reintroduced by a broken deploy. Assert it explicitly instead of relying on -e.
if ! declare -f hook_parse_input >/dev/null 2>&1; then
  echo "[ship-soak-followthrough-gate] hook-input helper missing — guards did NOT run for this call" >&2
  exit 0
fi

INPUT=$(cat)
# Parse hook stdin WITHOUT shell evaluation (ADR-156: stdin is
# model-controlled and untrusted). A non-string field is surfaced, never
# coerced — coercion closes the RCE and leaves the guards evaded (#7164).
# ADR-157: a hook that cannot fully parse its input asks. The exit lives
# HERE, at the call site, not inside the library.
if ! hook_parse_input "$INPUT"; then
  hook_input_report "ship-soak-followthrough-gate"
  hook_input_should_ask && { hook_input_emit_ask "ship-soak-followthrough-gate"; exit 0; }
  exit 0
fi
CMD="$HOOK_CMD"
WORK_DIR="$HOOK_CWD"
: "${CMD:=}"
: "${WORK_DIR:=}"

# Match `gh pr ready` or `gh pr merge ... --auto` (incl. chained forms). Scan
# with commit bodies/heredocs stripped so a commit message documenting the
# command is not mistaken for one (#5192). Soft-source guard per sibling hook.
if command -v strip_command_bodies >/dev/null 2>&1; then
  SCAN=$(strip_command_bodies "$CMD")
else
  SCAN="$CMD"
fi
if ! grep -qE '(^|&&|\|\||;)\s*('"${SOLEUR_BOUNDARY_PFX:-}"'[[:space:]]+)*gh\s+pr\s+(ready|merge\s+.*--auto)(\s|$|&&|\|\||;)' <<<"$SCAN"; then
  exit 0
fi

if [[ "$WORK_DIR" != /* ]] || [[ ! -d "$WORK_DIR" ]]; then
  exit 0
fi
cd "$WORK_DIR" 2>/dev/null || exit 0

# Emergency override env (CI / ultrareview / known-non-mechanizable soak).
if [[ "${SOLEUR_SKIP_SOAK_FOLLOWTHROUGH_GATE:-}" == "1" ]]; then
  exit 0
fi

# Resolve PR number from the command, else the current branch's PR.
PR_NUM=$(echo "$CMD" | grep -oE 'gh\s+pr\s+(ready|merge[^|;&]*)\s+([0-9]+)' | grep -oE '[0-9]+$' | head -1 || true)
if [[ -z "$PR_NUM" ]]; then
  PR_NUM=$(gh pr view --json number --jq .number 2>/dev/null || true)
fi
[[ -n "$PR_NUM" ]] || exit 0

PR_BODY=$(gh pr view "$PR_NUM" --json body --jq .body 2>/dev/null || true)
[[ -n "$PR_BODY" ]] || exit 0

# Operator-attestation override in the PR body (soak genuinely non-mechanizable).
#
# A SESSION IS NOT AN EXECUTOR (#12878). A justification that names one does not override; the PR
# must then reference a tracker that is OPEN and enrolled. A human-gated decision is not a reason to
# override either: enroll an exit-5 (ACTION REQUIRED) probe. **Why:** PR #12865 waived enrollment by
# naming in-session Monitor loops; the session ended and nothing took the reads.
#
# Window: the whole paragraph holding the marker, plus the following one when the marker stands alone
# (other comments, headings, rules and an "Override:" label do not count as a justification). Fenced
# text and session words elsewhere in the body do not count. Emphasis, quote marks and line wraps are
# normalised before matching.
# Accepted residuals: a paraphrase ("I will check tomorrow", "a Monitor until noon"), non-ASCII hyphens
# and entities, a justification further away, and false voids such as a negated mention (the denial
# says so).
SESSION_EXECUTOR_RE='(^|[^[:alnum:]-])(in[- ]session|this session|session[- ](held|bound|scoped)|until[- ]loops?|monitors?[- ](tool|loops?|looping|armed)|schedulewakeup|/loop)([^[:alnum:]_]|$)'
VOIDED=""
# The marker is looked for in the same fence-stripped text the void scan reads: a quoted marker is no
# override, and must not waive a real soak beside it.
_ov_body=$(awk '/^```/ { f = !f; next } !f { print } END { if (f) exit 2 }' <<<"$PR_BODY") || _ov_body=$PR_BODY
if grep -q 'gate-override: soak-followthrough-enrollment' <<<"$_ov_body"; then
  # The sed makes a whitespace-only line (and the CR of a CRLF body) a paragraph break for awk.
  # An awk that cannot run scans the whole body: the gate stays noisy, never blind.
  _override_paras=$(sed -E 's/^([[:space:]]*>)+//; s/[[:space:]]*$//' <<<"$_ov_body" | awk '
    function alone(p) {
      gsub(/<!--[^>]*-->/, "", p)
      gsub(/gate-override: soak-followthrough-enrollment/, "", p)
      gsub(/(^|\n)#+ [^\n]*/, "", p)
      gsub(/[Oo]verride/, "", p)
      return p !~ /[[:alpha:]]/
    }
    BEGIN { RS = "" }
    take { print; take = alone($0) }
    index($0, "gate-override: soak-followthrough-enrollment") { print; take = alone($0) }
  ' || printf '%s' "$PR_BODY")
  # `_` becomes a space; a word split at its hyphen by a line wrap is joined again.
  _override_paras=$(tr -d '`*' <<<"$_override_paras" | tr '_' ' ' | tr -s '[:space:]' ' ' | sed -E 's/([[:alnum:]])- /\1-/g')
  VOIDED=$(grep -oiE "$SESSION_EXECUTOR_RE" <<<"$_override_paras" | head -1 || true)
  [[ -n "$VOIDED" ]] || exit 0
  # The match carries its boundary characters; the denial quotes only the phrase.
  VOIDED=$(sed -E 's@^[^[:alnum:]/]+@@; s@[^[:alnum:]]+$@@' <<<"$VOIDED")
fi

# Build the scan corpus: PR body (fenced code stripped, fail-closed on unbalanced
# fence) + any linked plan/spec read from disk.
CORPUS=$(mktemp)
# `${_plan_stripped:-}` is bound before its allocation site (below, inside the
# PLAN branch): unset expands to nothing, and a signal between allocation and
# the re-registration at DROPPED_CORPUS is the exact window that stranded it.
trap 'rm -f "$CORPUS" "${_plan_stripped:-}"' EXIT INT TERM
printf '%s' "$PR_BODY" | awk '
  /^```/ { in_fence = !in_fence; next }
  !in_fence { print }
  END { if (in_fence) exit 2 }
' > "$CORPUS" || printf '%s' "$PR_BODY" > "$CORPUS"

PLAN=$(grep -oE 'knowledge-base/project/(plans|specs)/[^[:space:])"`]+\.md' "$CORPUS" | head -1 || true)
# Same traversal confinement the PIR gate applies, for the same reason: this path
# comes from an attacker-authored PR body and this hook runs automatically on
# `gh pr ready`. Without it a symlink under plans/ pointing outside the repo is read
# into the corpus -- a forced-deny / shipping-DoS primitive. Resolve against the repo
# root, not cwd, so the verdict does not depend on where the hook was invoked from.
_soak_root="$(git rev-parse --show-toplevel 2>/dev/null || echo .)"
_soak_resolved="$(realpath -e "$_soak_root/$PLAN" 2>/dev/null || realpath -e "$PLAN" 2>/dev/null || true)"
case "$_soak_resolved" in
  "$_soak_root"/knowledge-base/project/plans/*|"$_soak_root"/knowledge-base/project/specs/*) PLAN="$_soak_resolved" ;;
  *) [[ -n "$PLAN" ]] && echo "ship-soak-followthrough-gate: SOAK-CORPUS-BODY-ONLY - cited plan does not resolve under the repo plans/specs dirs; refusing to read it" >&2 || true
     PLAN="" ;;
esac

if [[ -n "$PLAN" && -f "$PLAN" ]]; then
  # Strip fenced blocks from the PLAN TOO. The PR body is stripped a few lines
  # above precisely so a quoted example cannot be read as a live declaration, and
  # the plan was then appended RAW — so the protection stopped at the boundary
  # between two halves of one corpus. The plan half is the bigger risk of the two:
  # plans quote gate inputs, sample PR bodies and worked examples at length.
  #
  # Forcing case, from this change's own plan: a fenced excerpt reading
  # "AC9: PR body uses **`Ref #5733`** (NOT `Closes`)" put #5733 into REFS as a
  # live soak tracker, so a quoted illustration would have demanded sweeper
  # enrollment for an unrelated issue.
  #
  # Measured over all 1905 tracked plans: stripping removes at least one
  # Ref/Tracks in 8 of them (the quoted-example class), and recall over the 42
  # plans carrying a real enrollment directive is UNCHANGED at 36/42 — no real
  # soak declaration lives only inside a fence.
  #
  # Same fail-closed posture as the body: if awk cannot run, append unstripped
  # rather than dropping the plan half entirely.
  # `^[[:space:]]*` NOT `^`: 518 of 1905 tracked plans indent a fence inside a
  # list item, and a column-0-only toggle leaves those fences UNSTRIPPED -- so the
  # quoted illustration this strip exists to neutralise survives in the common
  # case. The sibling strips (ship-incident-pir-gate.sh, preflight/SKILL.md) are
  # both indent-tolerant; this one was not, 25 lines below the body strip that is.
  #
  # `END{ if (f) exit 2 }` mirrors the body strip above: an UNBALANCED fence
  # otherwise truncates the plan tail silently at rc=0, so the `|| cat` fallback
  # could never fire and a `Ref #N` past the unclosed fence vanished from REFS.
  # Measured: 1 of 1905 plans has an odd column-0 fence count.
  #
  # The fallback writes to a TEMP file, not straight onto $CORPUS: the awk above
  # has already appended its partial output, so `|| cat "$PLAN" >> "$CORPUS"`
  # appended the plan a SECOND time on failure, duplicating every ref.
  # Allocated between the two trap registrations below: the EXIT trap at the
  # DROPPED_CORPUS site re-registers including this name, so a signal or an
  # early exit between here and the adjacent `rm -f` cannot strand it (#11764).
  _plan_stripped=$(mktemp)
  if awk '/^[[:space:]]*```/ { f = !f; next } !f { print } END { if (f) exit 2 }' \
       "$PLAN" > "$_plan_stripped" 2>/dev/null; then
    cat "$_plan_stripped" >> "$CORPUS"
  else
    echo "ship-soak-followthrough-gate: SOAK-CORPUS-PLAN-UNSTRIPPED — '$PLAN' has an unbalanced fence or awk failed; appending it unstripped (fail-closed: the gate stays noisy rather than blind)" >&2 || true
    cat "$PLAN" >> "$CORPUS"
  fi
  rm -f "$_plan_stripped"
else
  # SAY SO WHEN HALF THE CORPUS IS EMPTY. The plan is where a soak is actually
  # declared — a PR body rarely spells one out — so when no plan path resolves,
  # every verdict below is reached from the body alone. That is a legitimate
  # state (many PRs have no plan), but it is NOT the same fact as "scanned the
  # plan and found no soak", and the two were previously indistinguishable:
  # both exited 0 in silence. Emitting the distinction costs nothing and stops a
  # half-blind pass from reading like a clean one. stderr only — this hook's
  # stdout is a permission-decision envelope and must not carry prose.
  if [[ -z "$PLAN" ]]; then
    echo "ship-soak-followthrough-gate: SOAK-CORPUS-BODY-ONLY — no knowledge-base/project/{plans,specs}/*.md path in the PR body; scanned the body alone" >&2 || true
  else
    echo "ship-soak-followthrough-gate: SOAK-CORPUS-BODY-ONLY — PR body cites '$PLAN' but it is not readable here; scanned the body alone" >&2 || true
  fi
fi

# Drop NEGATED soak vocabulary before matching.
#
# A sentence declaring that NO soak exists is not a soak declaration, and the
# gate could not tell the difference: SOAK_RE offers a bare `soak` alternative
# that matches any mention at all. The cost is not theoretical — the header
# above already records it as the cause of PR #7426's false deny ("the regex is
# negation-blind"), where the corpus matched on the plan's "Nothing soak-gated."
# That PR fixed the closing-target half beside it and left this half in place.
# It fired again on PR #7987, whose ONLY match in the whole corpus was the plan
# row asserting the section did not apply:
#   | 2.9.1 Soak follow-through | **Skip.** No acceptance criterion is
#     time-gated; nothing here closes on a soak. |
# A gate that fires on the sentence exempting it teaches its readers to reach
# for the env-var bypass, which is exactly what the header warns against.
#
# Scoped, not blanket. The negation window stops at a clause boundary
# (`.` `|` `)` `—` `–` `;` `:`) so a negation of something ELSE cannot silence a
# real declaration beside it. The case that forces this is real, from the plan
# corpus, and is pinned as `soaknegscoped` in the sibling suite:
#   - [ ] AC9: PR body uses **`Ref #5733`** (NOT `Closes`) — closure is gated
#         on the post-deploy soak below.
# Here `NOT` negates `Closes`; the sentence IS a soak declaration and survives.
#
# The unit is the LINE, deliberately not the sentence: the shape this exists to
# catch is a markdown TABLE ROW whose label and disposition sit in adjacent
# cells, and splitting on `.` also shreds ordinals like `2.9.1` into fragments
# that re-match the bare token. Measured on all 1905 tracked plans: 274 matched
# before, 207 after (67 false positives removed, 24%), with recall UNCHANGED at
# 36/42 over the plans carrying a real `soleur:followthrough script=` enrollment
# directive — zero recall regression. Re-derive rather than trust those figures.
DROPPED_CORPUS=$(mktemp)
trap 'rm -f "$CORPUS" "$DROPPED_CORPUS" "${_plan_stripped:-}"' EXIT INT TERM
if awk '
      { u = tolower($0) }
      # DROP a negated-soak line ONLY when it carries no tracker reference.
      #
      # The clause-boundary window this replaced ([^.|)-;:]{0,60}) pinned exactly ONE
      # punctuation arrangement and was a LIVE MERGE-GATE BYPASS on five of the six
      # house-style spellings, all real committed corpus lines:
      #   "Ref #5733, never Closes (closure gated on the 7-day soak)."   -> dropped
      #   "Ref #N (NOT Closes - closure is post-soak)"                   -> dropped
      #   "Ref #N must **not** be closed until the soak reports green."  -> dropped
      # ( and , were absent from the class, so the window ran straight through them
      # into soak. The single fixture passed for the wrong reason: it happened to
      # contain a ). Widening the class is whack-a-mole -- natural-language negation
      # scope is not a character class.
      #
      # The reliable discriminator is the TRACKER. The sentence that triggered this
      # whole change (the 2.9.1 Soak follow-through table row, Skip / nothing here
      # closes on a soak) carries no Ref or Tracks #N, and every genuine soak-gated
      # closure carries one -- the house convention the REFS extraction below reads.
      # So the failure direction is now safe BY CONSTRUCTION: a kept ref-bearing line
      # only makes the gate check that ref enrollment.
      #
      # zero is DELIBERATELY absent from the negation list: it is also a SOAK_RE token
      # (stays? (at )?(~?0|zero)), so including it made "Zero POST-failure lines over
      # the soak window" self-negate.
      #
      # The window [^.|] is ASCII-only and byte-safe. An earlier revision put an em/en
      # dash INSIDE a bracket class, which under mawk is byte-oriented: it admitted the
      # 0xE2 lead byte and with it every U+2xxx character. The byte-safe repair that
      # followed was DEAD CODE -- a negated class already matches each dash byte -- and
      # so silently removed the em-dash boundary it meant to preserve. Both measured.
      u ~ /(^|[^a-z])(no|not|nothing|none|never|n\/a|skip|skipped|without)[^a-z][^.|]{0,60}soak/ && u !~ /(ref|tracks)[[:space:]]*#[0-9]+/ { next }
      u ~ /soak[^.|]{0,40}(: *(skip|none)|not applicable|n\/a|does not apply)/ && u !~ /(ref|tracks)[[:space:]]*#[0-9]+/ { next }
      { print }
    ' "$CORPUS" > "$DROPPED_CORPUS" 2>/dev/null; then
  # awk RAN. Its output is authoritative even when EMPTY -- an all-negation corpus
  # legitimately strips to nothing. The earlier `[[ -s "$DROPPED_CORPUS" ]]`
  # conjunct conflated "awk broke" with "awk correctly removed every line" and so
  # rescanned the UNFILTERED corpus for a body whose every soak mention was
  # negated, reinstating the exact PR #7987 false deny this strip removes --
  # under a message that blamed awk. Measured on
  # "No soak-gated status flip. Ref #9999 tracks the residue."
  cp "$DROPPED_CORPUS" "$CORPUS"
else
  # Fail TOWARD the gate: an awk that could not run leaves the corpus unfiltered,
  # so the gate stays as noisy as it was rather than silently passing everything.
  echo "ship-soak-followthrough-gate: SOAK-NEGATION-STRIP-FAILED — awk exited non-zero; scanning the unfiltered corpus" >&2 || true
fi

# Soak signal — MUST stay byte-identical to ship/SKILL.md §Detection SOAK_RE.
SOAK_RE='soak|stays? (at )?(~?0|zero)|[0-9]+[- ]day[s]?( post-deploy| soak)|post-deploy (soak|verif|observ)|adopting[[:space:]]*(→|->|to)[[:space:]]*accepted|status[[:space:]]+flip'
# A void override IS a soak declaration; the negation strip above may have dropped its line.
if [[ -z "$VOIDED" ]] && ! LC_ALL=C.UTF-8 grep -qiE "$SOAK_RE" "$CORPUS" 2>/dev/null && ! grep -qiE "$SOAK_RE" "$CORPUS" 2>/dev/null; then
  exit 0
fi

# Extract referenced trackers and verify sweeper enrollment.
#
# `Ref` / `Tracks` ONLY — deliberately NOT `Closes` / `Fixes`. An issue the PR CLOSES is the
# work item, not a soak tracker: it stops existing at merge, so "enrol it in the sweeper" is
# both unsatisfiable and meaningless (the sweeper skips non-OPEN issues, and the issue is OPEN
# only until the squash lands). Including the closing keywords made every PR that closes an
# issue AND declares a soak unshippable — the gate demanded enrollment for the one issue that
# can never need it, while the genuine soak trackers beside it were correctly enrolled.
#
# The deadlock this produced is the reason it is fixed rather than overridden: documented
# escape (c) is "add <!-- gate-override: … --> to the PR body", but adding it requires
# `gh pr edit`, and an agent naturally chains that with `gh pr ready` — which this hook's own
# matcher then denies as a single tool call, taking the edit down with it. So the escape is
# reachable only by knowing to issue the edit in isolation. A gate whose documented escape is
# that easy to miss trains its readers to reach for the env-var bypass instead.
#
# **Why:** #7278 / PR #7343 — flagged #7278 (the PR's own `Closes` target) while #7339 and
# #7340, the actual soak trackers, carried label + directive + committed probe.
# `|| true` because ZERO refs is a NORMAL answer, not an error: a PR that declares a soak but
# cites no tracker must reach the loop below (which then finds nothing to check; only a void
# override denies it) rather than die here. grep exits 1 on no-match, and under `set -e` that would abort the hook mid-gate —
# a gate that crashes is indistinguishable from one that passed. Caught by
# scripts/lint-shell-capture-exit.py once the edit above moved this line off its baselined entry.
REFS=$(grep -oiE '(Ref|Tracks)[[:space:]]+#[0-9]+' "$CORPUS" | grep -oE '[0-9]+' | sort -u || true)

# The exclusion above is reasoned at ISSUE level ("an issue the PR CLOSES is the work item")
# but was implemented at MENTION level: it asks which keyword introduced each `#N`, so the
# carve-out survives only while every mention of the closing target uses a closing keyword.
# One `Ref #N` anywhere in the corpus re-adds the PR's own target and restores the exact
# deadlock #7278 fixed — and the corpus includes the whole linked plan, which is prose written
# for humans, not keyword-disciplined input.
#
# Whether #N needs a soak tracker is a property of the ISSUE, not of one sentence about it:
# if the merge closes it, it stops existing and cannot be swept, however it is spelled
# elsewhere. So drop closing targets from REFS after extraction.
#
# Read closing keywords from PR_BODY only, never the plan — GitHub auto-closes on the PR body
# alone, so a plan that merely discusses "Closes #N" must not shrink this gate's scope.
#
# **Why:** PR #7426 — flagged its own `Closes #7409` target. The corpus matched SOAK_RE on the
# plan's sentence "Nothing soak-gated." (the regex is negation-blind) and drew `Ref #7409` from
# a rejected counterfactual: "If split, #7409 must stay OPEN … the move-only PR must use
# `Ref #7409`" — describing a two-PR split the plan had explicitly decided against. Both
# matches came from prose asserting the opposite of what the gate concluded.
CLOSES=$(printf '%s' "$PR_BODY" \
  | grep -oiE '(close[sd]?|fix(e[sd])?|resolve[sd]?)[[:space:]]+#[0-9]+' \
  | grep -oE '[0-9]+' | sort -u || true)
if [[ -n "$CLOSES" ]]; then
  REFS=$(printf '%s\n' $REFS | grep -vxF -f <(printf '%s\n' $CLOSES) || true)
fi

UNENROLLED=()
ENROLLED_N=0
UNREADABLE=()
for n in $REFS; do
  state=$(gh issue view "$n" --json state --jq .state 2>/dev/null || echo "__ERR__")
  [[ "$state" == "__ERR__" ]] && { UNREADABLE+=("$n"); continue; }
  [[ "$state" == "OPEN" ]] || continue   # closed/absent trackers need no enrollment
  labels=$(gh issue view "$n" --json labels --jq '[.labels[].name]|join(",")' 2>/dev/null || echo "__ERR__")
  body=$(gh issue view "$n" --json body --jq .body 2>/dev/null || echo "__ERR__")
  # Fail-open on a gh error for this tracker (cannot prove non-enrollment).
  [[ "$labels" == "__ERR__" || "$body" == "__ERR__" ]] && { UNREADABLE+=("$n"); continue; }
  enrolled=0
  # FENCE-STRIP BEFORE THE ENROLMENT GREP (#7490). The sweeper SKIPS fenced blocks, so a
  # directive inside a code fence enrols nothing — this gate must agree with the consumer or it
  # certifies a tracker the sweeper will never evaluate. Measured: six open trackers were dead
  # exactly this way, and this gate read every one of them as enrolled. Same dialect-safe
  # predicate and column-0 anchor as scripts/sweep-followthroughs.sh.
  # NOT `local`: this loop is at the script's top level, and `local` outside a function is a
  # runtime error that aborts the gate -- which fails OPEN (no decision emitted), i.e. exactly
  # the direction a security gate must never fail. Caught by the suite's deny rows going to
  # `<none>`; `bash -n` cannot see it.
  #
  # `|| printf '%s' "$body"` for the SAME reason, one level down: under this file's
  # `set -eo pipefail`, a non-zero status from this command substitution aborts the gate
  # mid-loop, before the `jq -n` that emits the decision envelope -- so the tool call proceeds
  # with no decision at all. Every sibling awk in this file is guarded; this one was the
  # exception. Falling back to the UNSTRIPPED body is the deny-prone direction: a fenced
  # directive then still reads as absent and the tracker lands in UNENROLLED.
  # parity-extract:begin  (scripts/followthrough-predicate-parity.test.sh slices between these
  # markers; they are content anchors, so editing the program below cannot silently unhook the
  # oracle the way a shape-anchored slice does.)
  unfenced_body=$(printf '%s' "$body" | awk '
    BEGIN { fence = 0; fence_ch = ""; fence_len = 0; in_dir = 0 }
    { sub(/\r$/, "") }
    # Track the directive`s own extent and suppress fence toggling inside it, mirroring the
    # authority (scripts/sweep-followthroughs.sh). `<!-- -->` is an HTML comment, so a ``` on
    # one of its continuation lines is directive content, not a fence opener. Without this, a
    # stray ``` between `script=` and `earliest=` in the canonical MULTI-LINE body opens a
    # fence AFTER the directive`s first line: the `^<!-- *soleur:followthrough` grep below
    # still matches (that line was already printed), but `earliest=` is stripped, so this gate
    # reports a correctly-enrolled tracker as UNENROLLED and blocks `gh pr ready`. The
    # authority honours it. That is a producer/consumer divergence in the false-DENIAL
    # direction, which is the one an author cannot work around.
    # `!fence` is load-bearing: in the authority the directive rule sits AFTER `fence { next }`,
    # so a directive inside a real fence can never open a directive scope. Without it here, a
    # FENCED directive would set in_dir and then suppress its own strip -- the gate would read
    # a fenced (i.e. un-enrolled) tracker as enrolled, inverting the deny rows this suite pins.
    !fence && !in_dir && /^<!-- *soleur:followthrough/ { in_dir = 1 }
    in_dir && /^[ ]?[ ]?[ ]?(```|~~~)/ { print; next }
    in_dir && /-->/ { print; in_dir = 0; next }
    /^[ ]?[ ]?[ ]?(```|~~~)/ {
      fl = $0; sub(/^[ ]+/, "", fl); fc = substr(fl, 1, 1); fn = 0
      while (substr(fl, fn + 1, 1) == fc) fn++
      if (!fence) { fence = 1; fence_ch = fc; fence_len = fn; next }
      if (fc == fence_ch && fn >= fence_len) { fence = 0; fence_ch = ""; fence_len = 0; next }
      next
    }
    fence { next }
    { print }
  ' || printf '%s' "$body")   # fence-strip
  # parity-extract:end
  # `<!--` then ZERO OR MORE spaces, matching the consumer's ` *` at parse_directive. An exact
  # single space is STRICTER than the authority, which is a false DENIAL on a merge gate: a
  # `<!--soleur:followthrough` or `<!--   soleur:followthrough` tracker IS enrolled and WILL be
  # swept, while this gate would tell the author it is not and block `gh pr ready`. Measured
  # before the fix: consumer honours all three spacings, this gate saw one of three.
  if [[ ",$labels," == *",follow-through,"* ]] \
     && grep -qE '^<!-- *soleur:followthrough' <<<"$unfenced_body" \
     && grep -qE 'earliest=' <<<"$unfenced_body"; then
    # `|| true`: a body with no `script=` token is a NORMAL answer here (the tracker is simply
    # not enrolled), not an error. Without it `grep -oE`'s exit 1 on no-match propagates and the
    # gate dies mid-loop -- which fails OPEN, the one direction a merge gate must never fail.
    spath=$(printf '%s' "$unfenced_body" | grep -oE 'script=scripts/followthroughs/[^[:space:]]+\.sh' | head -1 | sed 's/^script=//' || true)
    [[ -n "$spath" && -f "$spath" ]] && enrolled=1
  fi
  if [[ "$enrolled" == 1 ]]; then ENROLLED_N=$((ENROLLED_N + 1)); else UNENROLLED+=("$n"); fi
done

voided_without_enrolled_tracker() { [[ -n "$VOIDED" && $ENROLLED_N -eq 0 ]]; }
if [[ ${#UNENROLLED[@]} -eq 0 ]] && ! voided_without_enrolled_tracker; then
  exit 0
fi

declare -f emit_incident >/dev/null && \
  emit_incident wg-pm-class-followthrough-for-operator-dogfood deny \
    "PRs adding operator-only routes, cross-origin form-POST, c" "$CMD" 2>/dev/null || true

if [[ ${#UNENROLLED[@]} -gt 0 ]]; then
  PROBLEM="but referenced tracker(s) $(printf '#%s ' "${UNENROLLED[@]}")are not enrolled in the follow-through sweeper."
elif [[ ${#UNREADABLE[@]} -gt 0 ]]; then
  PROBLEM="but referenced tracker(s) $(printf '#%s ' "${UNREADABLE[@]}")could not be read, so nothing proves an executor. Correct the number, or retry once gh can read them."
else
  PROBLEM="but no OPEN tracker is referenced. Add 'Ref #<tracker>' (or 'Tracks #<tracker>') on an unfenced line of the PR body: a closed issue, or one this PR closes, does not count. Run 'gh pr edit' as its own command, then re-issue."
fi
OPTION_C="  (c) Override (non-mechanizable soak): add '<!-- gate-override: soak-followthrough-enrollment -->' + a one-line justification to the PR body, or run with SOLEUR_SKIP_SOAK_FOLLOWTHROUGH_GATE=1. A session-held executor is not an override. A human-gated decision is an exit-5 probe."
if [[ -n "$VOIDED" ]]; then
  PROBLEM="${PROBLEM}

The soak override in the PR body is void: its justification names a session-held executor ('${VOIDED}'). A session ends and nothing then runs the read."
  OPTION_C="A human-gated decision is not an exception: enroll a probe that exits 5 (ACTION REQUIRED) until it is made. Any mention in the override paragraph (or the next one, when the marker stands alone) voids it, a negated one included: if '${VOIDED}' is not the executor, remove it and state what does run the read."
fi
REASON="BLOCKED: PR #${PR_NUM} declares a post-deploy soak close-criterion, ${PROBLEM}

Each soak-gated tracker MUST carry: the 'follow-through' label + a '<!-- soleur:followthrough script=scripts/followthroughs/<x>.sh earliest=<deploy+Nd> secrets=... -->' directive + a committed scripts/followthroughs/<x>.sh probe (exit 0 when the soak holds).

Resolve via one of:
  (a) Enroll now — scaffold from plugins/soleur/skills/ship/references/followthrough-stub-template.sh (Sentry-rate soaks: mirror scripts/followthroughs/reconcile-ff-only-sentry-4977.sh), label + add the directive to each tracker, land the script, then re-issue.
  (b) Replace the reference with an already enrolled OPEN issue, as 'Ref #<tracker>' in the PR body.
${OPTION_C}

See knowledge-base/engineering/operations/runbooks/followthrough-convention.md and ship/SKILL.md §Soak-Gated Follow-Through Enrollment Gate."

jq -n --arg r "$REASON" '{
  hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: "deny",
    permissionDecisionReason: $r
  }
}'
exit 0
