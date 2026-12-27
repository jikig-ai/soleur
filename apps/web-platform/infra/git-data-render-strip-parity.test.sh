#!/usr/bin/env bash
#
# (#6982, ADR-152) The render-strip contract for the git-data injected payloads.
#
# WHY THIS SUITE EXISTS. git-data.tf renders nine scripts/units into user_data with whole-line
# `#` comments stripped, so the repo keeps its rationale and Hetzner's hard 32,768 B ForceNew
# cap does not tax it. Two things make that safe rather than clever, and neither is
# self-enforcing:
#
#   1. git-data-userdata-budget.sh carries an INDEPENDENTLY HAND-MIRRORED copy of the same
#      templatefile map, and it is the render harness for git-data-emit.test.sh and
#      git-data-runcmd-rehearsal.test.sh. If the strip expression is changed in one file and
#      not the other, CI renders a DIFFERENT payload than production does — silently, on the
#      gate whose whole job is to be the thing you trust. Nothing else compares them.
#
#      (#7025, R7) THE CANONICAL SIDE MOVED. It was git-data.tf; it is now
#      modules/git-data-userdata/main.tf, which BOTH the production root and the rung-2
#      rehearsal root call. That is why there are still exactly TWO copies and not three:
#      the rehearsal renders through the module rather than duplicating the map. A third
#      copy would have been strictly worse than the second, because the rung-2 evidence
#      hash is over SOURCE FILES — two copies that drift hash IDENTICALLY while rendering
#      differently, so the rehearsal would attest a payload it did not boot and the
#      attestation would verify.
#   2. The strip must never eat a shebang. Three of the nine (`git-data-provision.sh`,
#      `git-data-remove.sh`, `git-data-transport-wrapper.sh`) are invoked through
#      authorized_keys `command="..."`, where a lost `#!` does NOT raise ENOEXEC — the kernel
#      falls back to `sh`, which is dash on 24.04. That is silent bash/dash divergence on a
#      fail-closed host: the same defect class as the gc-unit `. <file>` bug this PR fixes.
#
# Presence under apps/web-platform/infra/ IS registration — derived and run by run-registered-suites.sh (#8736).
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# (#7025, R7) The canonical render lives in the shared module, not git-data.tf. Asserted
# rather than assumed: pointing this suite at a file that no longer carries the map would
# make every arm below vacuous (an empty extraction compared against an empty extraction).
TF="$DIR/modules/git-data-userdata/main.tf"
BUDGET="$DIR/git-data-userdata-budget.sh"
# Read by arm 1e: B1 lives in the rehearsal suite and re-reads the payload expression
# out of main.tf, so the shape of ITS extractor is a parity concern.
REHEARSAL="$DIR/git-data-runcmd-rehearsal.test.sh"

if [[ ! -f "$TF" ]]; then
  printf '\n=== git-data-render-strip-parity ===\n\n  FAIL canonical render module not found at %s\n' "$TF"
  printf '\n=== git-data-render-strip-parity: 0 passed, 1 failed ===\n\n'
  exit 1
fi

passes=0
fails=0
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; }

# The independent case counter (ADR-193 #2). Incremented at each CALL SITE, immediately before
# the block that decides a verdict — never inside pass()/fail(). The floor previously read
# `_ran=$((passes + fails))`, a total DERIVED from the verdicts: it moved WITH the verdict, so
# stubbing fail() dropped the row and its count together and the floor was satisfied under the
# exact fault it exists to catch. This counter does not move when a verdict helper is neutered,
# which is what makes the conservation check below non-tautological. Never increment it inside
# `$( )` — a subshell discards it and the code still reads as correct. The three CONDITIONAL
# arms (the CI=true skip guard, the render branch, and arm 4's terraform-only probes)
# increment INSIDE the branch that actually reaches a verdict, so a skipped arm costs a case
# and trips the floor rather than silently satisfying conservation.
CASES=0

printf '\n=== git-data-render-strip-parity ===\n\n'

# ── 1. The two hand-mirrored maps must carry a BYTE-IDENTICAL strip expression ─────────
#
# Extracted by shape (`git_data_rationale_strip = <literal>`) rather than by line number, so
# neither file's formatting can silently decouple them.
# COMMENTS STRIPPED FIRST. `grep … | sed -n '1p'` over an unstripped file will happily pick a
# COMMENT that mentions the assignment — and this repo's house style is dense inline
# rationale, so a line like `# git_data_rationale_strip = "<old form>"` explaining a past
# change is exactly the kind of prose that gets written. Both files would then be compared on
# their comments while their real expressions drifted apart. Latent today (no such comment
# exists); stripped so it stays that way. (cq-assert-anchor-not-bare-token)
#
# PARAMETERISED BY NAME because main.tf now declares TWO expressions (#7264): the payload
# strip (`#!`-preserving, for the nine file()-bound scripts) and the template strip
# (directive-preserving, for the cloud-init body). ADR-152 rules they are "deliberately not
# shared, and must not be" — so each needs its OWN mirror check, and arm 1c below asserts
# they have not been collapsed into one. The two names cannot cross-match:
# `git_data_template_rationale_strip` does not contain `git_data_rationale_strip` as a
# substring, which is why the template local is named with the qualifier in the MIDDLE and
# not as a `_template` suffix.
extract_strip() { grep -vE '^[[:space:]]*(#|//)' "$2" | grep -oE "$1"'[[:space:]]*=[[:space:]]*".*"' | sed -n '1p' | sed 's/^[^=]*=[[:space:]]*//'; }

tf_strip="$(extract_strip git_data_rationale_strip "$TF")"
# The budget script emits its locals block through an UNQUOTED heredoc, so bash halves every
# backslash on the way to the generated main.tf. Compare what terraform will actually see:
# unescape the shell layer before comparing, rather than comparing the two source spellings
# (which legitimately differ) or normalising both to nothing (which would compare no bytes).
budget_raw="$(extract_strip git_data_rationale_strip "$BUDGET")"
# Halve the doubled backslashes ONLY. Do NOT run this through `printf '%b'`: that would
# interpret `\t`/`\n` as a real tab and newline, comparing the expression's MEANING instead of
# the bytes terraform receives — and it would report two genuinely different expressions as
# equal the moment one of them spelled a character literally.
budget_strip="${budget_raw//\\\\/\\}"

CASES=$((CASES + 1))
if [[ -z "$tf_strip" ]]; then
  fail "modules/git-data-userdata/main.tf declares a strip expression" "no git_data_rationale_strip assignment found"
elif [[ -z "$budget_raw" ]]; then
  fail "git-data-userdata-budget.sh mirrors the strip expression" "no git_data_rationale_strip assignment found"
elif [[ "$tf_strip" == "$budget_strip" ]]; then
  pass "strip expression is byte-identical in modules/git-data-userdata/main.tf and git-data-userdata-budget.sh"
else
  fail "strip expression DRIFTED between the two hand-mirrored maps" \
    "module: ${tf_strip} | budget(as terraform sees it): ${budget_strip}"
fi

# ── 1b. The TEMPLATE strip expression must be mirrored the same way ────────────────────
tf_tpl="$(extract_strip git_data_template_rationale_strip "$TF")"
budget_tpl_raw="$(extract_strip git_data_template_rationale_strip "$BUDGET")"
budget_tpl="${budget_tpl_raw//\\\\/\\}"

CASES=$((CASES + 1))
if [[ -z "$tf_tpl" ]]; then
  fail "modules/git-data-userdata/main.tf declares a TEMPLATE strip expression" "no git_data_template_rationale_strip assignment found — the cloud-init body would ship unstripped"
elif [[ -z "$budget_tpl_raw" ]]; then
  fail "git-data-userdata-budget.sh mirrors the TEMPLATE strip expression" "no git_data_template_rationale_strip assignment found — the budget would measure a payload no host is given"
elif [[ "$tf_tpl" == "$budget_tpl" ]]; then
  pass "TEMPLATE strip expression is byte-identical in modules/git-data-userdata/main.tf and git-data-userdata-budget.sh"
else
  fail "TEMPLATE strip expression DRIFTED between the two hand-mirrored maps" \
    "module: ${tf_tpl} | budget(as terraform sees it): ${budget_tpl}"
fi

# ── 1c. The two expressions must NOT be the same ───────────────────────────────────────
#
# ADR-152: "The expression is deliberately not shared, and must not be." The payload form
# preserves `#!` and NOTHING else, which deletes `#cloud-config`; the template form preserves
# any `#`-directive. Collapsing them is the exact regression that boots a host dark, and it
# is a one-line edit away at all times.
CASES=$((CASES + 1))
if [[ -z "$tf_tpl" || -z "$tf_strip" ]]; then
  fail "both strip expressions are present to compare" "payload='${tf_strip}' template='${tf_tpl}'"
elif [[ "$tf_strip" == "$tf_tpl" ]]; then
  fail "the payload and TEMPLATE strip expressions have been COLLAPSED into one" \
    "ADR-152 forbids sharing: the payload form deletes '#cloud-config'. Both are: ${tf_strip}"
else
  pass "payload and TEMPLATE strip expressions are distinct (ADR-152: deliberately not shared)"
fi

# ── 1d. The template strip must actually be APPLIED to the render ──────────────────────
#
# Declared-but-unreferenced is the silent form of this defect: the expression is present,
# parity holds, and the render still ships unstripped. Mirrors the registry precedent's
# `never REFERENCES` guard.
# COMMENT-STRIPPED AND CO-LOCATED, because neither property is optional here.
#
# The first form of this arm was two INDEPENDENT unanchored greps over the raw file — one for
# `replace(templatefile(`, one for the local's name. Both tokens appear in this module's own
# rationale prose, so comment rot alone could satisfy it with the render unwrapped. And even
# on stripped text, two independent greps assert only that both strings EXIST somewhere; they
# never assert the close belongs to that open.
#
# This is the only arm anywhere that pins the strip's APPLICATION. The sibling arms assert the
# expression is declared (1/1b), mirrored (1/1b) and distinct from the payload form (1c) —
# every one of which stays green when the `replace(...)` wrap is deleted, because the render
# harness every render-based suite uses carries its own copy and strips regardless. Deleting
# one line in main.tf reverts what a git-data host boots from, on a ForceNew attribute, and
# nothing else in CI can see it.
_tf_code="$(grep -vE '^[[:space:]]*(#|//)' "$TF")"
_open_ln="$(grep -nE '^[[:space:]]*rendered[[:space:]]*=[[:space:]]*replace\(templatefile\(' <<<"$_tf_code" | sed -n '1p' | cut -d: -f1)"
CASES=$((CASES + 1))
if [[ -z "$_open_ln" ]]; then
  fail "the render does NOT apply the template strip" \
    "main.tf declares git_data_template_rationale_strip but `rendered` never opens replace(templatefile( — the stored payload is unstripped and the host boots the un-stripped document"
elif ! grep -qE '^[[:space:]]*\}\)[[:space:]]*,[[:space:]]*local\.git_data_template_rationale_strip[[:space:]]*,' <<<"$(tail -n "+${_open_ln}" <<<"$_tf_code")"; then
  fail "the render opens replace(templatefile( but no matching '}), local.git_data_template_rationale_strip,' follows it" \
    "the wrap is applied with some OTHER expression, or the close drifted — either way the shipped payload is not the one this suite measures"
else
  pass "the render APPLIES the template strip: replace(templatefile(...), local.git_data_template_rationale_strip, \"\")"
fi

# ── 1e. B1's extractor must not be shadowed by a comment ───────────────────────────────
#
# git-data-runcmd-rehearsal.test.sh's B1 arm re-reads the strip expression OUT of main.tf and
# recompiles it as a Python regex to mirror the render. Its original form was a bare
# `re.search` over the raw file taking the FIRST match, so a comment naming an old expression
# — exactly the prose this repo writes — would be extracted instead of the live assignment,
# and B1's own `#!/bin/sh\n# a comment\n` probe passes either way. Wrong stripper, green
# suite. The fixture below is the proof the anchored form is required: it prepends a
# shadowing comment and asserts the live expression still wins.
# THE SHIPPED EXTRACTOR, not Python's own regex semantics.
#
# The first form of this arm built its own shadowed fixture and asserted that Python's
# ANCHORED `re.search` beats its UNANCHORED one. That is true of Python whatever the rehearsal
# suite actually contains, so the arm could never fail while still counting toward the floor —
# a tautology wearing a guard's clothes. What matters is which form the rehearsal SHIPS.
#
# B1 re-reads the payload strip expression out of main.tf and recompiles it to mirror the
# render. Unanchored, a COMMENT naming an old expression — exactly the prose this repo writes —
# is extracted instead of the live assignment, and B1's own `#!/bin/sh\n# a comment\n` probe
# passes either way: wrong stripper, green suite.
_b1_anchored=$(grep -cF "re.search(r'^\\s*git_data_rationale_strip" "$REHEARSAL" 2>/dev/null || true)
_b1_bare=$(grep -cE "re\\.search\\(r'git_data_rationale_strip" "$REHEARSAL" 2>/dev/null || true)
CASES=$((CASES + 1))
if [[ ! -f "$REHEARSAL" ]]; then
  fail "the rehearsal suite is readable" "expected it at $REHEARSAL"
elif [[ "$_b1_anchored" -ge 1 && "$_b1_bare" -eq 0 ]]; then
  pass "the rehearsal's B1 extractor is line-anchored, so a shadowing comment cannot displace the live expression"
else
  fail "the rehearsal's B1 extractor is not line-anchored (anchored=${_b1_anchored} bare=${_b1_bare})" \
    "an unanchored re.search takes the FIRST match, so a comment naming an old expression is mirrored instead of the live one — and B1's own probe passes either way"
fi

# And the live form must actually be the anchored one in the rehearsal suite.
CASES=$((CASES + 1))
if [[ -f "$REHEARSAL" ]] && grep -qF "re.search(r'^\\s*git_data_rationale_strip" "$REHEARSAL"; then
  pass "git-data-runcmd-rehearsal.test.sh uses the anchored, line-start extractor"
else
  fail "git-data-runcmd-rehearsal.test.sh does NOT use the anchored extractor" \
    "a comment naming an old expression would shadow the live one (B1 mirrors the wrong strip)"
fi

# ── 2. Downstream-parser invariants (plugins/soleur/test/cloud-init-user-data-size.test.ts) ─
#
# That file finds the templatefile map by counting BRACE DEPTH and parses entries with a
# LINE-BASED regex. A brace inside the strip expression would unbalance the first; wrapping a
# map entry across two physical lines would defeat the second. Both are invisible until that
# suite reds for a reason that looks unrelated.
CASES=$((CASES + 1))
if [[ "$tf_strip" == *'{'* || "$tf_strip" == *'}'* ]]; then
  fail "strip expression contains no brace" "found a brace in: ${tf_strip}"
else
  pass "strip expression contains no brace (brace-depth map scanner stays balanced)"
fi

# (B-2) 16 -> 15: the liveness trio left user_data (fetched as pinned assets, rendered as
# {url, sha256}) and keyward-enroll.sh + keyward-enroll@.service joined. The key pattern is
# `[a-z_]+`, not `git_data_[a-z_]+`: the two keyward payload keys are not git_data_-prefixed,
# and a prefix-scoped count would silently stop seeing a wrapped keyward entry.
n_entries=$(grep -cE '^[[:space:]]+[a-z_]+[[:space:]]*=[[:space:]]*replace\(file\(' "$TF")
CASES=$((CASES + 1))
if [[ "$n_entries" -eq 15 ]]; then
  pass "all 15 stripped map entries are each on ONE physical line"
else
  fail "expected 15 single-line stripped map entries in the render module, found ${n_entries}" \
    "a wrapped entry defeats the line-based var parser in cloud-init-user-data-size.test.ts"
fi

# THE SAME COUNT ON THE MIRROR. Arm 1 compares the strip EXPRESSION; nothing checked that the
# budget harness actually APPLIES it to every payload. Measured: removing one `replace()` from
# git-data-userdata-budget.sh alone left this suite 8/8 green while that harness rendered
# git-data-gc.sh UNSTRIPPED (22,920 B vs 20,448 B) — CI measuring and rehearsing a different
# payload than production ships, the exact failure this file's header claims to catch.
n_budget=$(grep -cE '^[[:space:]]+[a-z_]+[[:space:]]*=[[:space:]]*replace\(file\(' "$BUDGET")
CASES=$((CASES + 1))
if [[ "$n_budget" -eq "$n_entries" ]]; then
  pass "git-data-userdata-budget.sh applies the strip to the same ${n_entries} payloads"
else
  fail "strip application DRIFTED: the render module wraps ${n_entries}, budget harness wraps ${n_budget}" \
    "CI would measure and rehearse a different payload than production ships"
fi

# (B-2) THE WHOLE KEY SET, not just the stripped count. The {url, sha256} keys of the fetched
# files and the keyward keys are not replace(file()) entries, so the count above cannot see a
# key the module renders and the budget forgot (the template would fail to render only in the
# budget, or measure a different payload).
_mod_keys="$(sed -n '/templatefile(/,/^  })/p' "$TF" | grep -oE '^    [a-z_0-9]+[[:space:]]*=' | tr -d ' =' | LC_ALL=C sort -u)"
_bud_keys="$(sed -n '/^  vars = {/,/^  }/p' "$BUDGET" | grep -oE '^    [a-z_0-9]+[[:space:]]*=' | tr -d ' =' | LC_ALL=C sort -u)"
CASES=$((CASES + 1))
if [[ -n "$_mod_keys" && "$_mod_keys" == "$_bud_keys" ]]; then
  pass "the budget harness renders the same $(printf '%s\n' "$_mod_keys" | grep -c .) template keys as the module"
else
  fail "the template key sets differ between the module and the budget harness" \
    "module-only: $(LC_ALL=C comm -23 <(printf '%s\n' "$_mod_keys") <(printf '%s\n' "$_bud_keys") | tr '\n' ' ') | budget-only: $(LC_ALL=C comm -13 <(printf '%s\n' "$_mod_keys") <(printf '%s\n' "$_bud_keys") | tr '\n' ' ')"
fi

# (B-2, K4.6) THE keyward-host PIN REGEX is mirrored too: the budget measures the amd64 branch
# of the module's regex. Comment-stripped, backslashes halved as in arm 1.
_pin_re() { grep -vE '^[[:space:]]*(#|//)' "$1" | grep -oE 'keyward_host_sha256[[:space:]]*=.*regex\("[^"]*"' | sed -n '1p' | sed -E 's/.*regex\("//; s/"$//'; }
_mod_pin_re="$(_pin_re "$TF")"
_mod_pin_re="${_mod_pin_re//\$\{local.git_data_arch\}/amd64}"
_bud_pin_re_raw="$(_pin_re "$BUDGET")"
_bud_pin_re="${_bud_pin_re_raw//\\\\/\\}"
CASES=$((CASES + 1))
if [[ -n "$_mod_pin_re" && "$_mod_pin_re" == "$_bud_pin_re" ]]; then
  pass "the keyward-host pin regex is identical in the module (amd64 branch) and the budget harness"
else
  fail "the keyward-host pin regex DRIFTED between the module and the budget harness" \
    "module(amd64): [${_mod_pin_re}] | budget(as terraform sees it): [${_bud_pin_re}]"
fi

# (B-2, K4.2/K4.5) infra-validation.yml's budget step: comment-stripped, scoped to that one step.
IV="$DIR/../../../.github/workflows/infra-validation.yml"
_iv_body="$(mktemp -t gdivstep.XXXXXXXX)" || exit 2
python3 -I - "$IV" "$_iv_body" <<'PY2' 2>/dev/null || : > "$_iv_body"
import sys, yaml
jobs = yaml.safe_load(open(sys.argv[1]))["jobs"]
runs = [s["run"] for j in jobs.values() for s in j.get("steps", [])
        if s.get("name") == "Check git-data user_data stays under the Hetzner 32 KB cap" and "run" in s]
assert len(runs) == 1, len(runs)
open(sys.argv[2], "w").write(runs[0])
PY2
CASES=$((CASES + 1))
if grep -qxE '[[:space:]]*bash apps/web-platform/infra/git-data-userdata-budget\.sh --min-headroom 512' < <(grep -vE '^[[:space:]]*#' "$_iv_body"); then
  pass "infra-validation.yml's budget step runs git-data-userdata-budget.sh --min-headroom 512"
else
  fail "infra-validation.yml's budget step does not pass --min-headroom 512 (or the step is missing)" "$(tr '\n' '|' < "$_iv_body")"
fi
# (FR-T2) The step can neither skip nor go green on failure: no step if:/continue-on-error, no job
# continue-on-error, job if: only the duplicate-run guard. The mutation arm proves each check bites.
_iv_guard="$(python3 -I - "$IV" <<'PY3' 2>&1
import sys, copy, yaml
NAME = "Check git-data user_data stays under the Hetzner 32 KB cap"
GUARD = "needs.detect-changes.outputs.pr_duplicate != 'true'"
def find(jobs):
    return [(j, s) for j in jobs.values() for s in j.get("steps", []) if s.get("name") == NAME]
def problems(jobs):
    hits = find(jobs)
    if len(hits) != 1:
        return ["steps=%d" % len(hits)]
    j, s = hits[0]
    p = [k for k, bad in (("step-if", "if" in s), ("step-coe", "continue-on-error" in s),
                          ("job-coe", "continue-on-error" in j), ("job-if", j.get("if", GUARD) != GUARD)) if bad]
    return p
jobs = yaml.safe_load(open(sys.argv[1]))["jobs"]
print("real=" + (",".join(problems(jobs)) or "clean"))
muts = {"step-if": lambda j, s: s.__setitem__("if", "always()"),
        "step-coe": lambda j, s: s.__setitem__("continue-on-error", True),
        "job-coe": lambda j, s: j.__setitem__("continue-on-error", True),
        "job-if": lambda j, s: j.__setitem__("if", GUARD + " || always()")}
missed = []
for k, f in muts.items():
    m = copy.deepcopy(jobs)
    hits = find(m)
    if len(hits) != 1:
        missed.append(k); continue
    f(*hits[0])
    if k not in problems(m):
        missed.append(k)
print("missed=" + (",".join(missed) or "none"))
PY3
)"
CASES=$((CASES + 1))
if grep -qx 'real=clean' <<<"$_iv_guard"; then
  pass "infra-validation.yml's budget step has no if:/continue-on-error, and its job only the duplicate-run if:"
else
  fail "infra-validation.yml's budget step (or its job) can skip or mask a failure" "$(tr '\n' '|' <<<"$_iv_guard")"
fi
CASES=$((CASES + 1))
if grep -qx 'missed=none' <<<"$_iv_guard"; then
  pass "each budget-step guard check rejects its mutant (step if:, step/job continue-on-error, widened job if:)"
else
  fail "a budget-step guard check accepted its mutant" "$(tr '\n' '|' <<<"$_iv_guard")"
fi
# Run the step body against a stub budget script: pin absent -> the seam names a synthetic pin in
# build.sh's three-line shape with non-zero hashes; pin present -> the seam stays unset.
_ivsb="$(mktemp -d -t gdivsb.XXXXXXXX)" || exit 2
mkdir -p "$_ivsb/apps/web-platform/infra" "$_ivsb/apps/keyward/host" "$_ivsb/rt"
cat > "$_ivsb/apps/web-platform/infra/git-data-userdata-budget.sh" <<'STUB'
printf 'argv=%s\nseam=%s\n' "$*" "${GIT_DATA_BUDGET_KEYWARD_PIN:-}" > "$IV_REPORT"
[[ -n "${GIT_DATA_BUDGET_KEYWARD_PIN:-}" ]] && cp "$GIT_DATA_BUDGET_KEYWARD_PIN" "$IV_REPORT.pin"
exit 0
STUB
_iv_run() { (cd "$_ivsb" && env IV_REPORT="$_ivsb/report" RUNNER_TEMP="$_ivsb/rt" bash --noprofile --norc -eo pipefail "$_iv_body" >/dev/null 2>&1); }
_iv_bad=""
rm -f "$_ivsb/report" "$_ivsb/report.pin"
_iv_run || _iv_bad+=" absent:rc"
grep -qx 'argv=--min-headroom 512' "$_ivsb/report" 2>/dev/null || _iv_bad+=" absent:argv"
if [[ -f "$_ivsb/report.pin" ]] \
   && [[ "$(grep -cE '^[0-9a-f]{64}  keyward-host-linux-amd64$' "$_ivsb/report.pin")" == 1 ]] \
   && [[ "$(sed -n 2p "$_ivsb/report.pin")" =~ ^[0-9a-f]{64}\ \ keyward-host-linux-arm64$ ]] \
   && [[ "$(sed -n 3p "$_ivsb/report.pin")" =~ ^recipient_sha256\ [0-9a-f]{64}$ ]] \
   && [[ "$(wc -l < "$_ivsb/report.pin" | tr -d ' ')" == 3 ]] \
   && ! grep -qE '(^| )0{64}( |$)' "$_ivsb/report.pin"; then :; else _iv_bad+=" absent:no-synthetic-pin"; fi
printf 'x\n' > "$_ivsb/apps/keyward/host/keyward-host.sha256"
rm -f "$_ivsb/report" "$_ivsb/report.pin"
_iv_run || _iv_bad+=" present:rc"
grep -qx 'seam=' "$_ivsb/report" 2>/dev/null || _iv_bad+=" present:seam-set"
CASES=$((CASES + 1))
if [[ -z "$_iv_bad" ]]; then
  pass "the budget step measures a synthetic three-line pin (non-zero hashes) while the real pin is absent, and the real one once committed"
else
  fail "the budget step's keyward pin seam is wrong" "${_iv_bad}"
fi
rm -rf "$_ivsb" "$_iv_body"

# ── NO COMMENT DIRECTLY AFTER A LINE CONTINUATION ─────────────────────────────────────
#
# The strip deletes a whole-line comment INCLUDING its newline, so a comment sitting between a
# line ending in `\` and its continuation silently JOINS two commands in the shipped script:
#
#     echo "a" \        renders as   echo "a" \
#     # joined?                       echo "b"
#     echo "b"
#
# Source prints `a` then `b`; rendered prints `a echo b`. `bash -n` is CLEAN on both, so the
# shebang/syntax arm cannot see it, and nothing ever executes the unstripped source — there is
# no second chance. The three units are worse off: CI's `systemd-analyze verify` lints the
# SOURCE files, never the rendered ones.
#
# Latent today (0 hits) across ~20 continuation sites. Guarded because ADR-152 tells
# maintainers comments are now free, which is exactly the belief that trips it.
# THE FILE LIST IS DERIVED FROM THE RENDER MODULE, NOT HAND-TYPED. The first revision listed ten
# files by name and the four #8210 payloads joined the strip map (9 -> 13 entries, asserted
# just above; 13 -> 16 with the #9438 liveness feeder; 16 -> 15 with B-2) without joining this list — so the one unit whose ExecStart is a ten-line
# `\`-continued `sh -c` body (the reopen reporter, the sole emitter for every reopen failure)
# sat outside the guard that exists for exactly that shape. Every `replace(file("…"))` operand
# in the module, plus the template itself, is what the strip is applied to; read them.
_stripped_files="$(grep -oE 'replace\(file\("\$\{path\.module\}/\.\./\.\./[^"]+"\)' "$TF" \
  | sed -E 's#^replace\(file\("\$\{path\.module\}/\.\./\.\./##; s#"\)$##')"
_stripped_n="$(printf '%s\n' "$_stripped_files" | grep -c .)"
CASES=$((CASES + 1))
if [[ "$_stripped_n" -eq "$n_entries" ]]; then
  pass "the continuation guard's file list is derived from the module and covers all ${n_entries} stripped payloads"
else
  fail "derived ${_stripped_n} stripped payload paths from the module but counted ${n_entries} map entries" \
    "the derivation and the count disagree, so the guard below would scan a NARROWER set than ships"
fi
_cont_files=()
while IFS= read -r _f; do [[ -n "$_f" ]] && _cont_files+=("$DIR/$_f"); done <<<"$_stripped_files"
_cont_files+=("$DIR/cloud-init-git-data.yml")
_cont_hits="$(awk 'prev ~ /\\[ \t]*$/ && $0 ~ /^[ \t]*#/ {printf "%s:%d\n", FILENAME, NR} {prev=$0}' \
  "${_cont_files[@]}" 2>/dev/null || true)"
CASES=$((CASES + 1))
if [[ -z "$_cont_hits" ]]; then
  pass "no comment sits directly after a line continuation in any injected payload"
else
  fail "a comment follows a line continuation — the strip JOINS the two commands on the host" \
    "$(printf '%s' "$_cont_hits" | head -6)"
fi

# ── 3. The rendered payloads: shebang intact, and still valid shell ────────────────────
if ! command -v terraform >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
  # NOT a silent skip: an unrenderable harness must be visible, not read as coverage.
  printf '  note terraform or python3 absent — render-dependent arms did not run\n'
  if [[ "${CI:-}" == "true" ]]; then
    CASES=$((CASES + 1))
    fail "render-dependent arms cannot be skipped under CI=true" "install terraform + python3 on this runner"
  fi
else
  RENDER="$(mktemp -t gdstrip.XXXXXXXX.yml)" || { echo "mktemp failed" >&2; exit 2; }
  trap 'rm -f "$RENDER"' EXIT
  if ! bash "$BUDGET" --min-headroom 512 "$RENDER" >/dev/null 2>&1; then
    CASES=$((CASES + 1))
    fail "render succeeded" "git-data-userdata-budget.sh returned non-zero (over cap, or the render itself failed)"
  else
    shebang_out="$(python3 - "$RENDER" <<'PY'
import sys, yaml, os, subprocess, tempfile
d = yaml.safe_load(open(sys.argv[1]))
bad = []
checked = 0
for wf in d["write_files"]:
    path, content = wf["path"], wf["content"]
    if not (path.endswith(".sh") or path == "/usr/local/bin/git-data-emit"):
        continue
    checked += 1
    if not content.startswith("#!"):
        bad.append("%s: line 1 is not a shebang (%r)" % (path, content.split("\n", 1)[0][:40]))
        continue
    with tempfile.NamedTemporaryFile("w", suffix=".sh", delete=False) as f:
        f.write(content)
        tmp = f.name
    r = subprocess.run(["bash", "-n", tmp], capture_output=True, text=True)
    os.unlink(tmp)
    if r.returncode != 0:
        bad.append("%s: bash -n failed: %s" % (path, r.stderr.strip()[:120]))
# A floor, because "found nothing to check" is not "everything passed".
if checked < 7:
    bad.append("only %d shell payloads inspected (<7) — the render lost payloads" % checked)
print("CHECKED=%d" % checked)
for b in bad:
    print("BAD " + b)
PY
)"
    n_checked="$(sed -n 's/^CHECKED=//p' <<<"$shebang_out")"
    n_bad="$(grep -c '^BAD ' <<<"$shebang_out" || true)"
    CASES=$((CASES + 1))
    if [[ "$n_bad" -eq 0 ]]; then
      pass "all ${n_checked} rendered shell payloads keep their shebang and pass bash -n"
    else
      fail "the strip damaged ${n_bad} rendered payload(s)" "$(grep '^BAD ' <<<"$shebang_out" | head -6)"
    fi

    # ── 3b. (#8211, ADR-239) THE SERVED LAYOUT, read off the RENDER ───────────────────
    #
    # Read here rather than off the template because this is the document the host is handed:
    # a strip or an interpolation that dropped one of these lines would leave the template
    # correct and the boot wrong. Before #8211 the render mounted the PLAINTEXT volume by a raw
    # by-id glob at /mnt/git-data, gave it an fstab line, and parked the LUKS mapper beside it at
    # /mnt/git-data-luks — so the store every script acts on was the unencrypted one while every
    # artifact attested encryption. Each arm below is one half of that state.
    #
    # `layout_sites` is the set of lines that MOUNT, CREATE or REGISTER a mountpoint. Scoping to
    # it keeps the /mnt/git-data-luks arm honest: the boot emitter's redaction pattern names the
    # pre-#8211 path on purpose (it must still redact repository paths from an older host's
    # rows), and a blanket grep would read that as a layout regression.
    layout_sites() {
      grep -nE '(^|[^[:alnum:]_.-])(mount|mountpoint|mkdir)([[:space:]]|$)|>>[[:space:]]*/etc/fstab' "$1"
    }
    _sites="$(layout_sites "$RENDER" || true)"

    CASES=$((CASES + 1))
    _fstab="$(grep -nE '>>[[:space:]]*/etc/fstab' "$RENDER" || true)"
    _n_fstab="$(printf '%s' "$_fstab" | grep -c . || true)"
    if [[ "$_n_fstab" -eq 1 ]] \
       && printf '%s\n' "$_fstab" | grep -cF '/dev/mapper/git-data /mnt/git-data ext4' >/dev/null; then
      pass "the render writes EXACTLY ONE fstab line, and it is /dev/mapper/git-data at /mnt/git-data"
    else
      fail "the render's fstab appends are not the single mapper line" \
        "n=${_n_fstab} lines=[$(printf '%s' "$_fstab" | tr '\n' '/')]"
    fi

    CASES=$((CASES + 1))
    _legacy="$(printf '%s\n' "$_sites" | grep -F '/mnt/git-data-luks' || true)"
    if [[ -z "$_legacy" ]]; then
      pass "no layout site names the pre-#8211 /mnt/git-data-luks"
    else
      fail "a mount/mkdir/fstab site still names /mnt/git-data-luks" "$(printf '%s' "$_legacy" | head -4)"
    fi

    CASES=$((CASES + 1))
    _ptfstab="$(grep -nE '>>[[:space:]]*/etc/fstab' "$RENDER" | grep -F 'scsi-0HC_Volume_' || true)"
    if [[ -z "$_ptfstab" ]]; then
      pass "no fstab line for a by-id block device — nothing remounts the plaintext volume after boot"
    else
      fail "the render writes an fstab line for a by-id device" "$(printf '%s' "$_ptfstab" | head -4)"
    fi

    CASES=$((CASES + 1))
    # A raw glob is the #6604 shape: `mount /dev/disk/by-id/scsi-0HC_Volume_* …` binds whichever
    # device the shell expands first, with no discriminator. The bootstrap's `for dev in …` LUKS
    # selection loop is not a mount and is deliberately not matched.
    _glob="$(grep -nE '(^|[^[:alnum:]_.-])mount[[:space:]][^|;&]*scsi-0HC_Volume_\*' "$RENDER" || true)"
    if [[ -z "$_glob" ]]; then
      pass "no raw-glob mount of a by-id block device"
    else
      fail "the render mounts a scsi-0HC_Volume_* glob" "$(printf '%s' "$_glob" | head -4)"
    fi

    CASES=$((CASES + 1))
    # Every mount whose TARGET is the served root must source the mapper. This is the arm that
    # would have caught the pre-#8211 render directly.
    _at_root="$(grep -nE '(^|[^[:alnum:]_.-])mount[[:space:]][^|;&]*[[:space:]]/mnt/git-data([[:space:]]|$)' "$RENDER" || true)"
    _bad_root="$(printf '%s\n' "$_at_root" | grep -v '/dev/mapper/git-data' | grep -E '.' || true)"
    if [[ -n "$_at_root" && -z "$_bad_root" ]]; then
      pass "every mount at /mnt/git-data sources /dev/mapper/git-data ($(printf '%s' "$_at_root" | grep -c .) site(s))"
    else
      fail "a mount at /mnt/git-data does not source the mapper, or none exists at all" \
        "at_root=[$(printf '%s' "$_at_root" | tr '\n' '/')] bad=[$(printf '%s' "$_bad_root" | tr '\n' '/')]"
    fi

    # ── 3c. Both render branches fit under the Hetzner cap ─────────────────────────────
    #
    # The plaintext volume id is interpolated into user_data, so the render has two branches:
    # attached (the birth state) and detached (where the host ends up). The budget gate only
    # ever measured the first. Measured through the budget script's own seam, so this arm and
    # the gate cannot disagree about what "the render" is.
    CASES=$((CASES + 1))
    _b_set="$(bash "$BUDGET" --json --min-headroom 512 2>/dev/null || true)"
    _b_empty="$(GIT_DATA_BUDGET_VOLUME_ID="" bash "$BUDGET" --json --min-headroom 512 2>/dev/null || true)"
    _s_set="$(sed -n 's/.*"stored":\([0-9]*\).*/\1/p' <<<"$_b_set")"
    _s_empty="$(sed -n 's/.*"stored":\([0-9]*\).*/\1/p' <<<"$_b_empty")"
    _cap="$(sed -n 's/.*"cap":\([0-9]*\).*/\1/p' <<<"$_b_set")"
    # (B-2, Guard 2) under the cap BY AT LEAST 512 B on both branches, not merely under it.
    if [[ -n "$_s_set" && -n "$_s_empty" && -n "$_cap" ]] \
       && [[ $((_s_set + 512)) -le "$_cap" && $((_s_empty + 512)) -le "$_cap" ]]; then
      pass "both render branches are >= 512 B under the ${_cap} B cap (volume id set ${_s_set} B, empty ${_s_empty} B)"
    else
      fail "a render branch is over the Hetzner cap or within 512 B of it, or could not be measured" \
        "set=${_s_set:-unmeasured} empty=${_s_empty:-unmeasured} cap=${_cap:-unmeasured}"
    fi

    # ── 3d. (B-2) --min-headroom is load-bearing, and refuses a malformed bound ─────────
    CASES=$((CASES + 1))
    bash "$BUDGET" --min-headroom 99999 >/dev/null 2>&1; _mh_rc=$?
    bash "$BUDGET" --min-headroom x >/dev/null 2>&1; _mh_bad=$?
    if [[ "$_mh_rc" -eq 1 && "$_mh_bad" -eq 2 ]]; then
      pass "--min-headroom refuses headroom under the bound (rc 1) and a malformed bound (rc 2)"
    else
      fail "--min-headroom is not load-bearing" "unreachable bound rc=${_mh_rc} (want 1), malformed rc=${_mh_bad} (want 2)"
    fi

    # ── 3e. (B-2) the fetched files are pinned to THEIR OWN bytes in the render ────────
    #
    # The liveness trio left user_data; what ships is a {url, sha256} pair per file. The pin
    # must be the sha256 of the committed file and the URL's tag must carry its first 16 hex
    # and asset-generation, exactly as publish-git-data-assets.yml tags the release. A stale
    # hand-copied hash here is a host that refuses its own feeder at every birth.
    CASES=$((CASES + 1))
    _gen="$(tr -d '[:space:]' < "$DIR/modules/git-data-userdata/asset-generation" 2>/dev/null)"
    _lf_bad=""
    for _lf in git-data-liveness.sh git-data-liveness.service git-data-liveness.timer; do
      _sum="$(sha256sum "$DIR/$_lf" | cut -d' ' -f1)"
      grep -qF "gd_fetch \"https://github.com/jikig-ai/soleur/releases/download/git-data-asset-${_sum:0:16}-g${_gen}/${_lf}\" \"${_sum}\" " "$RENDER" || _lf_bad+=" $_lf"
    done
    if [[ -n "$_gen" && -z "$_lf_bad" ]]; then
      pass "each fetched liveness file is rendered as gd_fetch <tag-by-own-sha256 + g${_gen}> <own sha256>"
    else
      fail "a fetched liveness file's rendered pin is not its own bytes" "gen=[${_gen}] mismatched:${_lf_bad}"
    fi
    CASES=$((CASES + 1))
    if ! grep -qE 'git-data-liveness\.(sh|service|timer)$' <(python3 -I -c 'import sys,yaml; [print(w["path"]) for w in yaml.safe_load(open(sys.argv[1]))["write_files"]]' "$RENDER"); then
      pass "no liveness file is a write_files entry any more (it is fetched, not inlined)"
    else
      fail "a liveness file is still inlined in write_files" "it would be delivered twice, and the inlined copy is unpinned"
    fi
    CASES=$((CASES + 1))
    _kw_pin="$DIR/../../keyward/host/keyward-host.sha256"
    if [[ -e "$_kw_pin" ]]; then
      _kw_sum="$(sed -nE 's/^([0-9a-f]{64})  keyward-host-linux-amd64$/\1/p' "$_kw_pin")"
    else
      _kw_sum="0000000000000000000000000000000000000000000000000000000000000000"
    fi
    if grep -qxF "      KEYWARD_HOST_SHA256=${_kw_sum}" "$RENDER" && grep -qF "case \"${_kw_sum}\" in" "$RENDER"; then
      pass "the keyward-host pin reaches both the env file and the keyward_host_dl check ($([[ -e "$_kw_pin" ]] && echo committed pin || echo all-zero sentinel: pin absent))"
    else
      fail "the rendered keyward-host pin does not match apps/keyward/host/keyward-host.sha256" "want ${_kw_sum}"
    fi
    # (B-2, K4.5) the seam renders a real-pin-sized payload: a synthetic pin's amd64 hash reaches
    # the render, and that render keeps >= 512 B of headroom.
    CASES=$((CASES + 1))
    _sp="$(mktemp -t gdsynpin.XXXXXXXX)" || exit 2
    _sh() { printf 'parity-%s' "$1" | sha256sum | cut -d' ' -f1; }
    printf '%s  keyward-host-linux-amd64\n%s  keyward-host-linux-arm64\nrecipient_sha256 %s\n' "$(_sh amd64)" "$(_sh arm64)" "$(_sh recipient)" > "$_sp"
    _spr="$(mktemp -t gdsynrender.XXXXXXXX)" || exit 2
    _sp_json="$(GIT_DATA_BUDGET_KEYWARD_PIN="$_sp" bash "$BUDGET" --json --min-headroom 512 "$_spr" 2>/dev/null)"; _sp_rc=$?
    if [[ "$_sp_rc" -eq 0 ]] && grep -qxF "      KEYWARD_HOST_SHA256=$(_sh amd64)" "$_spr"; then
      pass "a synthetic pin through GIT_DATA_BUDGET_KEYWARD_PIN reaches the render with >= 512 B headroom (${_sp_json})"
    else
      fail "the synthetic-pin render failed, missed the pin, or fell under 512 B headroom" "rc=${_sp_rc} ${_sp_json}"
    fi
    rm -f "$_sp" "$_spr"
  fi
fi

# ── 4. The strip must actually strip, and must NOT touch mid-line `#` ──────────────────
#
# Verify-the-verifier: without this, every arm above is satisfied by a strip expression that
# does nothing at all.
probe="$(mktemp -t gdprobe.XXXXXXXX)" || exit 2
printf '#!/usr/bin/env bash\n# a rationale line\nX=${PATH#/}\ncmd  # trailing\n#\n' > "$probe"
if command -v terraform >/dev/null 2>&1; then
  scratch="$(mktemp -d -t gdstripchk.XXXXXXXX)" || exit 2
  {
    printf 'locals {\n'
    printf '  s = %s\n' "$tf_strip"
    printf '  out = replace(file("%s"), local.s, "")\n' "$probe"
    printf '}\n'
  } > "$scratch/main.tf"
  got="$(printf 'local.out\n' | terraform -chdir="$scratch" console 2>/dev/null)"
  CASES=$((CASES + 1))
  if [[ "$got" == *'#!/usr/bin/env bash'* ]]; then
    pass "strip preserves the shebang"
  else
    fail "strip ate the shebang" "got: ${got}"
  fi
  CASES=$((CASES + 1))
  if [[ "$got" != *'a rationale line'* ]]; then
    pass "strip removes a whole-line rationale comment (it is not a no-op)"
  else
    fail "strip is a NO-OP — it left a whole-line comment in place" "got: ${got}"
  fi
  CASES=$((CASES + 1))
  if [[ "$got" == *'${PATH#/}'* ]]; then
    pass "strip leaves mid-line # alone (parameter expansion survives)"
  else
    fail "strip damaged a \${var#...} parameter expansion" "got: ${got}"
  fi
  CASES=$((CASES + 1))
  if [[ "$got" == *'cmd  # trailing'* ]]; then
    pass "strip leaves a trailing comment alone (anchored at line start only)"
  else
    fail "strip removed a trailing comment — the expression is not line-anchored" "got: ${got}"
  fi
  rm -rf "$scratch"
fi
rm -f "$probe"

# ── Accounting conservation (ADR-193 #3) ───────────────────────────────────────────────
#
# Ordered BEFORE the floor per ADR-193 #4: a neutered fail() deflates the recorded verdicts, so
# the floor would ALSO trip and would report "arms were deleted" — the misleading diagnosis.
# This says "a verdict was discarded" instead. Reported with printf >&2 + exit 1 DIRECTLY,
# never through fail(): a check that reports by calling the verdict helper increments the very
# counter the exit status reads, so neutering fail() silences the rows AND the check meant to
# notice the silence. The literal `[FATAL] accounting` is load-bearing — guard-vacuity-floor's
# ARM 10 builds its conservation population by grepping that exact string (#7588).
if [[ $((passes + fails)) -ne "$CASES" ]]; then
  printf '\n[FATAL] accounting: passes+fails (%d) != CASES (%d).\n' \
    "$((passes + fails))" "$CASES" >&2
  if [[ $((passes + fails)) -lt "$CASES" ]]; then
    printf '  An assertion was counted but its verdict was not recorded — that is what a neutered pass()/fail() looks like.\n' >&2
  else
    printf '  A verdict was recorded at a call site with no `CASES=$((CASES + 1))` before it. This is a harness bug, not a product failure: add the increment at that call site.\n' >&2
  fi
  printf '\n=== git-data-render-strip-parity: %d passed, %d failed ===\n\n' "$passes" "$fails"
  exit 1
fi

# ── Anti-vacuity floor (ADR-193 #1) ────────────────────────────────────────────────────
#
# Reads the INDEPENDENT case counter, and reports with printf >&2 + exit 1 DIRECTLY. It
# previously read `_ran=$((passes + fails))` and reported by doing `fails=$((fails + 1))` and
# falling through — so with the assertion machinery neutered the floor "fired" into a counter
# nobody read before exit, the suite printed a clean total and exited 0. A floor enforced
# through the suspect cannot witness the suspect.
#
# Zero headroom against the current count (10 unconditional arms + the render arm + arm 3b's
# five layout arms + arm 3c's two-branch budget arm + arm 4's four probes = 21; B-2 adds the key-set
# arm, 3d and the three 3e arms = 26; K4 adds the pin-regex parity, the two budget-step arms and the
# synthetic-pin render = 31; FR-T2 adds the budget-step guard and its mutation arm = 33), so any deletion
# is loud — and so is a silently skipped conditional arm, because a skipped arm never
# increments. Ratchet when adding arms.
if [[ "$CASES" -lt 33 ]]; then
  printf '\n[FATAL] anti-vacuity floor: only %d assertion(s) ran, expected >= 33.\n' "$CASES" >&2
  printf '  Arms were deleted or skipped; a green run here would be a coverage loss.\n' >&2
  printf '\n=== git-data-render-strip-parity: %d passed, %d failed ===\n\n' "$passes" "$fails"
  exit 1
fi
printf '  ok   anti-vacuity floor: %s assertions ran (floor 33)\n' "$CASES"

printf '\n=== git-data-render-strip-parity: %d passed, %d failed ===\n\n' "$passes" "$fails"
[[ "$fails" -eq 0 ]]
