#!/usr/bin/env bash
# rename-guard.sh — block `git mv` into gitleaks-allowlisted paths (#3160).
#
# gitleaks v8.24.2 evaluates path allowlists against the rename DESTINATION
# and does NOT re-scan the diff content against the source path. A
# `git mv server/X.ts test/__synthesized__/Y.ts` slips a real secret past
# the gate. This script blocks that pattern unless the operator opts in.
#
# Inputs (env):
#   BASE_SHA       — base of the diff range (REQUIRED)
#   HEAD_SHA       — head of the diff range (REQUIRED)
#   PR_LABELS      — JSON array of label names (default: '[]')
#   GITLEAKS_TOML  — path to the gitleaks config (default: .gitleaks.toml)
#
# Override paths (operator opts in to a rename-into-allowlist):
#   1. Add label `secret-scan-allow-rename` to the PR.
#   2. Include `Rename-Allowed-By: <name>` trailer in any commit in range.
#
# Exit codes:
#   0 — no renames into allowlist OR an override is present
#   1 — at least one rename into an allowlisted path with no override
#   2 — required input missing OR allowlist parser failed
#
# Trailer key is case-sensitive in `git log --format='%(trailers:key=…)'` so
# `Rename-Allowed-By` must be capitalized exactly that way (matches the
# Co-Authored-By convention).
set -euo pipefail

case "$-" in
  *x*)
    if [ -n "${TRAILER_KEY:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

: "${BASE_SHA:?BASE_SHA must be set}"
: "${HEAD_SHA:?HEAD_SHA must be set}"
PR_LABELS="${PR_LABELS:-[]}"
GITLEAKS_TOML="${GITLEAKS_TOML:-.gitleaks.toml}"

REPO_ROOT="$(git rev-parse --show-toplevel)"
PARSER="${REPO_ROOT}/apps/web-platform/scripts/parse-gitleaks-allowlists.mjs"

# Hoisted constants — keep in sync with the runbook
# (knowledge-base/engineering/operations/secret-scanning.md §Rename-laundering).
readonly OVERRIDE_LABEL="secret-scan-allow-rename"
readonly TRAILER_KEY="Rename-Allowed-By"

if [[ ! -f "${PARSER}" ]]; then
  echo "rename-guard: parser not found at ${PARSER}" >&2
  exit 2
fi

# Run the parser into a tmpfile so its exit code (3 = malformed, 4 = v8.25+
# schema) propagates instead of being swallowed by `mapfile < <(...)` process
# substitution. Without this, a parser failure produces ALLOW_RES=() and the
# guard silently exits 0 — disabling the whole gate.
TMP_PATHS="$(mktemp)"
TMP_LOG="$(mktemp)"
TMP_ERR="$(mktemp)"
trap 'rm -f "${TMP_PATHS}" "${TMP_LOG}" "${TMP_ERR}"' EXIT
if ! node "${PARSER}" "${GITLEAKS_TOML}" | jq -r '.[]' > "${TMP_PATHS}"; then
  echo "rename-guard: parser failed for ${GITLEAKS_TOML}" >&2
  exit 2
fi
mapfile -t ALLOW_RES < "${TMP_PATHS}"
# An EMPTY allowlist is a parser/config fault, not a clean bill of health: it
# disarms the entire gate while reporting success. The parser can return [] at
# exit 0 (e.g. if .gitleaks.toml ever moves to double-quoted TOML literals,
# which it does not read), so absence must fail CLOSED like a parser crash.
if [[ ${#ALLOW_RES[@]} -eq 0 ]]; then
  echo "rename-guard: allowlist parsed to ZERO paths — refusing to run blind." >&2
  echo "rename-guard: check parse-gitleaks-allowlists.mjs against .gitleaks.toml." >&2
  exit 2
fi

# `git diff BASE..HEAD --diff-filter=R` only sees a rename if both
# source-deleted and target-added survive across the WHOLE range. When the
# rename happened in a middle commit and surrounding commits are unrelated,
# the file appears as a plain add at HEAD and the rename is missed. Use
# `git log --diff-filter=R --name-status` to scan EACH commit's renames.
# `--no-renames` is OFF by default; `-M` rename detection is on by default
# for log/diff in modern git.
# Four things here are load-bearing, each closing a measured evasion:
#
#  -c core.quotePath=false — git QUOTES non-ASCII paths by default, emitting
#    "knowledge-base/project/plans/caf\303\251.md" (with the quotes). The
#    trailing quote defeats every `$`-anchored allowlist regex, so the target
#    reads as un-allowlisted and the pair is skipped entirely.
#
#  --diff-merges=remerge — `git log --name-status` prints NO diff for a merge
#    commit by default, so a rename introduced during conflict resolution (or
#    by `commit --amend` on a merge) is invisible to the scan. remerge (not
#    first-parent) diffs each merge against git's own re-merge of its two
#    parents, so it lists only what the merge ITSELF introduced. first-parent
#    listed everything a sync merge of `main` brought in, blaming the PR for
#    main's renames and copies (#8348). It applies to EVERY merge commit, not
#    only sync merges, so an evil merge still fires. It needs git >= 2.36 and
#    both parents (and their merge base) present: the preflight below exits 2
#    when it cannot confirm that, or on an octopus merge (not re-merged).
#
#  --find-renames=5% --find-copies=5% — at git's default ~50% similarity a
#    rename PLUS a content edit in the same commit is reported as D+A rather
#    than R, so appending one screen of text to the destination took the pair
#    out of scope. A low threshold keeps it classified as a rename.
#
#  --diff-filter=RC + /^[RC]/ — with copy detection on, the same laundering
#    shows up as C (copy) when the source survives; both must be scanned.
#
# `git log` (per commit) rather than `git diff BASE..HEAD` is deliberate and
# unchanged: it is what makes a multi-commit chain (outside -> allowlisted ->
# allowlisted) fire on its first hop.
#
# Preflight for --diff-merges=remerge (#8348) — any doubt exits 2, never a pass.
#  1. git >= 2.36: an older git rejects or ignores the mode, and an unscanned merge reads as "no renames".
#  2. Every commit in range has ALL its parent objects present. Parents come from the raw commit object
#     (`git cat-file commit`), not `rev-list --parents`: in a shallow clone the boundary commit is GRAFTED, so git
#     log treats a merge there as a root, prints no merge diff, and a rename made in its resolution passes unseen.
#  3. No octopus merge (more than two parents): remerge does not re-merge it.
#  4. `git merge-base p1 p2` succeeds for every two-parent merge: the re-merge needs it.
# Every commit is checked; the loop never stops early. One `git cat-file --batch` reads every commit header and one
# `--batch-check` checks every parent, so the cost does not grow by two processes per commit (#13709 review: 9 s on 307 commits).
git_ver="$(git version 2>/dev/null)" || git_ver=""
git_ver_ok=0
if [[ "${git_ver}" =~ ^git\ version\ ([0-9]+)\.([0-9]+) ]] \
   && (( BASH_REMATCH[1] > 2 || (BASH_REMATCH[1] == 2 && BASH_REMATCH[2] >= 36) )); then
  git_ver_ok=1
fi
if [[ "${git_ver_ok}" -ne 1 ]]; then
  echo "::error::rename-guard: --diff-merges=remerge needs git >= 2.36; found '${git_ver}'. Cannot scan merge commits." >&2
  exit 2
fi
if ! range_commits="$(git rev-list "${BASE_SHA}..${HEAD_SHA}")"; then
  echo "::error::rename-guard: git rev-list ${BASE_SHA}..${HEAD_SHA} failed; cannot tell whether the PR renames anything." >&2
  exit 2
fi
# The batch output is walked by BYTE count (LC_ALL=C length), never by spotting the next object's header line, so a
# commit message that contains a header-shaped line cannot start a forged object. Within one object, only the header
# (everything before the first blank line) is read, and `^parent ` is anchored at column 0, so a continuation line of a
# multi-line header (gpgsig, mergetag: they start with a space) cannot pose as a parent.
# Output: `P <commit> <parent>` per parent line, `C <commit> <n-parents>` per commit, `X <commit>` for an unreadable one.
if [[ -n "${range_commits}" ]]; then
  if ! hdrs="$(git cat-file --batch <<<"${range_commits}" | LC_ALL=C awk '
      rem <= 0 {
        if (NF == 3 && $2 == "commit" && $3 ~ /^[0-9]+$/) { cur = $1; rem = $3 + 1; hdr = 1; n = 0 }
        else { print "X " $1; bad = 1 }
        next }
      { rem -= length($0) + 1
        if (hdr) {
          if ($0 == "") { hdr = 0; print "C " cur " " n }
          else if ($0 ~ /^parent /) { print "P " cur " " substr($0, 8); n++ } }
        if (rem <= 0 && hdr) { hdr = 0; print "C " cur " " n } }
      END { if (rem > 0) { print "X truncated"; bad = 1 } exit bad }')"; then
    echo "::error::rename-guard: cannot read every commit in ${BASE_SHA}..${HEAD_SHA}; cannot tell what they changed." >&2
    exit 2
  fi
else
  hdrs=""
fi
parents_all=""
declare -A seen_commit=()
while read -r kind commit val; do
  case "${kind}" in
    P)
      if [[ ! "${val}" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]]; then
        echo "::error::rename-guard: commit ${commit} has a malformed parent line; cannot tell what it changed." >&2
        exit 2
      fi
      parents_all+="${val}"$'\n' ;;
    C)
      seen_commit["${commit}"]=1
      if [[ "${val}" -gt 2 ]]; then
        echo "::error::rename-guard: ${commit} is an octopus merge (${val} parents); remerge-diff cannot scan it. Merge one branch at a time." >&2
        exit 2
      fi ;;
  esac
done <<<"${hdrs}"
while IFS= read -r commit; do
  [[ -z "${commit}" || -n "${seen_commit[${commit}]:-}" ]] && continue
  echo "::error::rename-guard: cannot read commit ${commit}; cannot tell what it changed." >&2
  exit 2
done <<<"${range_commits}"
if [[ -n "${parents_all}" ]]; then
  # batch-check prints `<sha> missing` for an absent object (no type field), so that line names the SHA in $1.
  if ! missing="$(git cat-file --batch-check='%(objecttype) %(objectname)' <<<"${parents_all%$'\n'}" \
                  | awk '$2 == "missing" { print $1; next } $1 != "commit" { print $2 }')"; then
    echo "::error::rename-guard: git cat-file --batch-check failed; cannot tell whether every parent commit is present." >&2
    exit 2
  fi
  if [[ -n "${missing}" ]]; then
    echo "::error::rename-guard: parent ${missing%%$'\n'*} is missing (shallow or partial clone?); cannot tell what the commit on it introduced. Fetch full history (fetch-depth: 0)." >&2
    exit 2
  fi
fi
while read -r kind commit val; do
  [[ "${kind}" == C && "${val}" -eq 2 ]] || continue
  mapfile -t mp < <(awk -v c="${commit}" '$1 == "P" && $2 == c { print $3 }' <<<"${hdrs}")
  if ! git merge-base "${mp[0]}" "${mp[1]}" >/dev/null 2>&1; then
    echo "::error::rename-guard: no merge base for the parents of merge ${commit}; remerge-diff cannot re-merge it." >&2
    exit 2
  fi
done <<<"${hdrs}"

# Both rename-detection calls run under ONE wall-clock budget. diff.renameLimit=0 means no limit (git-diff(1), `-l<num>`:
# "a value of 0 is treated as unlimited"), so git compares every unpaired source with every unpaired destination, and a
# pathological PR could otherwise hang the job. RENAME_SCAN_BUDGET is the TOTAL for both calls in seconds: the second call
# gets what the first left. 420 s (+10 s kill grace per call) keeps both inside the secret-guards job's 15-minute limit
# with its other steps (~2.5 min), so a slow scan ends on this script's named error, not on the job being killed. A
# timeout, an exhausted budget, or git saying it skipped part of the detection exits 2: a partial scan is never a pass.
# RENAME_SCAN_BUDGET_S (1..420) may SHORTEN the budget for a test; any other value is ignored.
RENAME_SCAN_BUDGET=420
if [[ "${RENAME_SCAN_BUDGET_S:-}" =~ ^[0-9]{1,3}$ ]] && (( 10#${RENAME_SCAN_BUDGET_S} >= 1 && 10#${RENAME_SCAN_BUDGET_S} <= 420 )); then
  RENAME_SCAN_BUDGET=$((10#${RENAME_SCAN_BUDGET_S}))
fi
readonly RENAME_SCAN_BUDGET
# The remedy every exit-2 line below names: the label and the trailer are read only after a COMPLETE scan, so neither lifts it.
readonly SCAN_NEXT="Next step: re-run the job; if it fails again, split the PR's mass deletes/adds into smaller PRs (the override label and trailer do not bypass an incomplete scan)."
if command -v timeout >/dev/null 2>&1; then scan_tbin=timeout
elif command -v gtimeout >/dev/null 2>&1; then scan_tbin=gtimeout
else
  echo "::error::rename-guard: no timeout or gtimeout command; refusing to run rename detection without a time bound." >&2
  exit 2
fi
scan_deadline=$((SECONDS + RENAME_SCAN_BUDGET))
scan_left=0
# scan_bound <what> — sets scan_to to the time bound for the next call: what is left of the shared budget. Out of time
# before the call starts exits 2.
scan_bound() {
  scan_left=$((scan_deadline - SECONDS))
  if (( scan_left < 1 )); then
    echo "::error::rename-guard: ${1}: the ${RENAME_SCAN_BUDGET}s rename-scan budget ran out before it could start; cannot tell whether the PR renames anything. ${SCAN_NEXT}" >&2
    exit 2
  fi
  scan_to=("${scan_tbin}" -k 10 "${scan_left}")
}
# scan_check <rc> <what> — exit 2 on a timeout, a git failure, or git's own "detection was skipped" warning in TMP_ERR.
# git's stderr is replayed to the job log either way.
scan_check() {
  local rc="$1" what="$2"
  cat "${TMP_ERR}" >&2
  case "${rc}" in
    0) ;;
    124|137)
      echo "::error::rename-guard: ${what} timed out after ${scan_left}s (both scans share a ${RENAME_SCAN_BUDGET}s budget); cannot tell whether the PR renames anything. ${SCAN_NEXT}" >&2
      exit 2 ;;
    *)
      echo "::error::rename-guard: ${what} failed (rc ${rc}); cannot tell whether the PR renames anything. ${SCAN_NEXT}" >&2
      exit 2 ;;
  esac
  if grep -qiE 'rename detection was skipped|only found copies from modified paths' "${TMP_ERR}"; then
    echo "::error::rename-guard: ${what}: git skipped part of rename detection; cannot tell whether the PR renames anything. ${SCAN_NEXT}" >&2
    exit 2
  fi
}

# The `git log` output goes to a FILE and its status is CHECKED (no `|| true`): a git failure (bad BASE_SHA, shallow
# clone) used to read as "no renames in PR; nothing to guard" at exit 0, disarming the whole gate. awk then runs on
# the file under LC_ALL=C (byte semantics: a name holding an invalid UTF-8 byte must not change what awk sees).
scan_rc=0
scan_bound "git log ${BASE_SHA}..${HEAD_SHA}"
"${scan_to[@]}" git -c core.quotePath=false -c diff.renameLimit=0 log --diff-merges=remerge \
  --diff-filter=RC \
  --find-renames=5% --find-copies=5% `# MUT:renamethresh` \
  --name-status --pretty=format: "${BASE_SHA}..${HEAD_SHA}" > "${TMP_LOG}" 2> "${TMP_ERR}" || scan_rc=$?
scan_check "${scan_rc}" "git log ${BASE_SHA}..${HEAD_SHA}"
# The PR's NET change too (#13709 review): a rename split across commits (delete X in one, add X's bytes under an
# allowlisted path in the next) is a delete and an add per commit, so the per-commit scan never pairs them, while the
# squash that lands it is one rename. Three dots: the diff starts at the merge base, so main's own changes stay out.
# Not --find-copies-harder: a copy of an untouched file is the known residual (every file in the tree would become a
# copy source, and renameLimit=0 sets no limit on that comparison).
scan_rc=0
scan_bound "git diff ${BASE_SHA}...${HEAD_SHA}"
"${scan_to[@]}" git -c core.quotePath=false -c diff.renameLimit=0 diff --diff-filter=RC \
  --find-renames=5% --find-copies=5% \
  --name-status "${BASE_SHA}...${HEAD_SHA}" >> "${TMP_LOG}" 2> "${TMP_ERR}" || scan_rc=$?
scan_check "${scan_rc}" "git diff ${BASE_SHA}...${HEAD_SHA}"
renames=$(LC_ALL=C awk -F'\t' 'NF>=3 && $1 ~ /^[RC]/ && !seen[$0]++ { print }' "${TMP_LOG}")
if [[ -z "${renames}" ]]; then
  echo "rename-guard: no renames in PR; nothing to guard."
  exit 0
fi

# matched_allow_res <path> — prints EVERY allowlist regex matching <path>, one
# per line (empty output = the path is not allowlisted at all).
#
# Printing the whole matching SET, not just the first hit, is the correction for
# the defect this guard shipped with. "Allowlisted" is not a boolean in gitleaks:
# .gitleaks.toml carries ONE global `[allowlist]` (applying to every rule,
# including the inherited default pack) and EIGHTEEN per-rule
# `[[rules.allowlists]]` blocks (applying to one rule each), and
# parse-gitleaks-allowlists.mjs flattens all of them into a single deduped union
# with no rule provenance.
#
# So a file under `knowledge-base/project/learnings/` is exempt from exactly two
# rules and is genuinely SCANNED by every other one — measured: a synthesized
# GitHub PAT there is flagged, and the same token under `knowledge-base/plans/`
# is not. A boolean "is the source allowlisted?" test therefore treats a
# genuinely-scanned source as unscanned and exempts a real laundering rename.
#
# SOURCE and TARGET resolve through THIS ONE function against THIS ONE array —
# two separately-derived sets would be two assemblies and could drift.
matched_allow_res() {
  local path="$1" re
  for re in "${ALLOW_RES[@]}"; do
    # LC_ALL=C: under a UTF-8 locale `grep -P` cannot match a path holding an invalid UTF-8 byte (`\xff`), so a
    # laundering rename into an allowlisted path read as un-allowlisted and passed.
    if LC_ALL=C grep -qP "${re}" <<<"${path}"; then
      printf '%s\n' "${re}"
    fi
  done
}

violations=""
exempted=0
while IFS=$'\t' read -r status source target; do
  [[ -z "${target:-}" ]] && continue
  # git C-quotes a name holding a tab, `"`, backslash, control byte or newline: the quoted form starts with `"` and
  # ends with `"`, so it can never match a `$`-anchored allowlist regex and the pair would read as un-allowlisted.
  # `core.quotePath=false` keeps non-ASCII raw, so this fires only for those names. Refuse rather than guess.
  case "${source}${target:+$'\n'}${target}" in                                  # MUT:quotecheck
    '"'*|*$'\n''"'*)                                                           # MUT:quotecheck
      echo "::error::rename-guard: a renamed path is C-quoted by git (tab, double quote, backslash, control character or newline in the name): ${source} -> ${target}. Refusing to judge a path the allowlist regexes cannot match; rename it to a plain name." >&2  # MUT:quotecheck
      exit 2 ;;                                                                 # MUT:quotecheck
  esac                                                                          # MUT:quotecheck

  # Not landing in an allowlisted path — nothing to launder.
  dst_res="$(matched_allow_res "${target}")"
  [[ -z "${dst_res}" ]] && continue
  src_res="$(matched_allow_res "${source}")"

  # EXEMPT iff the destination's exemption scope is a SUBSET of the source's —
  # every rule the destination is exempt from, the source was already exempt
  # from too. Only then does the rename create no newly-unscanned surface.
  #
  # This is the archive-kb shape: compound `git mv`s plans/specs into their own
  # `archive/` subdirectory on every one-shot run and BOTH sides match the same
  # regex set, so the subset holds and the rename is exempt. Without it the
  # guard fires on a class that cannot be a laundering vector, which is why
  # `secret-scan-allow-rename` had become effectively mandatory rather than an
  # exceptional operator opt-in (#5095, #5097). Pre-applying that label would
  # instead disarm the guard for the WHOLE PR; this is per rename pair.
  #
  # The DIRECTION is the correction. A source exempt from two rules moving to a
  # path exempt from all of them WIDENS the exemption — that is laundering, and
  # the boolean "is the source allowlisted?" test this replaces passed it.
  subset=1                                                            # MUT:scopesubset
  while IFS= read -r dre; do                                          # MUT:scopesubset
    [[ -z "${dre}" ]] && continue                                     # MUT:scopesubset
    grep -qxF -- "${dre}" <<<"${src_res}" || { subset=0; break; }     # MUT:scopesubset
  done <<<"${dst_res}"                                                # MUT:scopesubset
  if [[ "${subset}" -eq 1 ]]; then                                    # MUT:scopesubset
    # Exemptions are AUDITABLE. Both override paths emit a ::notice::; this
    # third, now-default path must too, or a post-incident review cannot recover
    # which renames were exempted and an all-exempt PR is indistinguishable from
    # one with no renames at all.
    echo "::notice::rename-guard: exempted ${source} -> ${target} (source already carries the destination's exemption scope)"
    exempted=$((exempted + 1))                                        # MUT:scopesubset
    continue                                                          # MUT:scopesubset
  fi                                                                  # MUT:scopesubset

  # First line by parameter expansion, not `printf | head -1`: head exits after one line, and under pipefail a
  # printf that loses the race takes SIGPIPE, so the guard exited 141 on roughly 1% of violations.
  matched_re="${dst_res%%$'\n'*}"
  violations+="${source} -> ${target} (matches /${matched_re}/)"$'\n'
done <<<"${renames}"

if [[ -z "${violations}" ]]; then
  if [[ "${exempted}" -gt 0 ]]; then
    echo "rename-guard: OK — ${exempted} rename(s) exempted (source already carried the destination's exemption scope); no laundering renames."
  else
    echo "rename-guard: OK — no renames target allowlisted paths."
  fi
  exit 0
fi

# Override 1: PR has the label.
if printf '%s' "${PR_LABELS}" | jq -e --arg label "${OVERRIDE_LABEL}" 'index($label)' >/dev/null 2>&1; then
  echo "::notice::rename-guard suppressed by '${OVERRIDE_LABEL}' label."
  printf 'Renames into allowlisted paths (label-suppressed):\n%s' "${violations}"
  exit 0
fi

# Override 2: any commit in range carries the trailer.  # MUT:trailer
trailers=$(git log --format="%(trailers:key=${TRAILER_KEY},valueonly)" "${BASE_SHA}..${HEAD_SHA}" | tr -d '\r')  # MUT:trailer
trailers_clean=$(printf '%s' "${trailers}" | grep -v '^[[:space:]]*$' || true)  # MUT:trailer
if [[ -n "${trailers_clean}" ]]; then  # MUT:trailer
  # Strip CR/LF before echoing into annotations (log-injection guard).  # MUT:trailer
  safe="${trailers_clean//[$'\n\r']/, }"  # MUT:trailer
  echo "::notice::rename-guard suppressed by ${TRAILER_KEY} trailer: ${safe}"  # MUT:trailer
  printf 'Renames into allowlisted paths (trailer-suppressed):\n%s' "${violations}"  # MUT:trailer
  exit 0  # MUT:trailer
fi  # MUT:trailer

echo "::error::Rename(s) into gitleaks-allowlisted paths. An INTENDED rename takes the '${OVERRIDE_LABEL}' label or a '${TRAILER_KEY}: <name>' commit trailer. One you did not intend (a PR commit, or a merge's conflict resolution) is fixed, not overridden. At a 5% similarity floor two unrelated files can pair; that false positive also takes the label or trailer. Find the commit of each pair: git -c core.quotePath=false -c diff.renameLimit=0 log --diff-merges=remerge --diff-filter=RC --find-renames=5% --find-copies=5% --name-status --format='commit %H %s' ${BASE_SHA}..${HEAD_SHA}. A pair that command does not list is a delete and an add in different commits (the net-diff scan); find both commits with: git -c core.quotePath=false -c diff.renameLimit=0 log --format=%h ${BASE_SHA}..${HEAD_SHA} -- <source> <destination>" >&2
printf '%s' "${violations}" >&2
exit 1
