#!/usr/bin/env bash
# inngest-open-incidents.sh -- postmerge P3.5 "Inngest liveness awareness".
#
# Prints one ADVISORY line per OPEN issue carrying any label that starts with `ci/inngest-`
# (`ci/inngest-down`, `ci/inngest-dedicated-host`, `ci/inngest-no-live-scheduler`, ...), each
# issue once. The family is read from the repo's labels at run time, never hardcoded: the read
# that named only `ci/inngest-down` printed nothing while two P1 incidents under sibling labels
# were open (PR #13467).
#
# A failed read prints exactly one `could not read ci/inngest-* incidents (<cause>)` line and a
# clean read with nothing open prints one `no open ci/inngest-* incidents (<k> family labels
# read)` line, so empty output never stands for either. Advisory only: exit 0 on every read
# outcome, 2 on a usage error. The family mixes outage and non-outage labels (ci/inngest-rls,
# ci/inngest-probe-unavailable), so the advisory names the incident and claims no cause.
# A family name outside [a-z0-9-] is refused as a read failure: it is spliced into the search.
#
# Issue titles are untrusted. They are sanitized inside jq, by codepoint (C0 and C1 controls,
# DEL, U+2028, U+2029, bidi and zero-width marks, tag characters become a space; the range list
# is ci-head-verdict.sh's), so a title cannot forge a second line and the result
# does not depend on the jq version's regex or string-escape handling.
#
# Suite: plugins/soleur/test/postmerge-inngest-family.test.sh
set -uo pipefail

usage() {
  cat <<'EOF'
Usage: inngest-open-incidents.sh

Print one advisory line per open issue labelled ci/inngest-*, one
"no open ci/inngest-* incidents (<k> family labels read)" line, or one
"could not read ci/inngest-* incidents (<cause>)" line. Exits 0 on every
read outcome, 2 on a usage error.
EOF
}

case "$#:${1-}" in
  0:) ;;
  1:--help | 1:-h) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

PREFIX='ci/inngest-'

cannot_read() {
  printf 'could not read %s* incidents (%s)\n' "$PREFIX" "$1"
  exit 0
}

command -v jq >/dev/null 2>&1 || cannot_read 'jq not found'

# Step 1: the family. `--search` is fuzzy (it also returns ci/guard-broken, inngest-pin-drift,
# ...), so the exact prefix filter below is what defines membership.
if ! label_names="$(gh label list --search "$PREFIX" --limit 200 --json name --jq '.[].name' 2>/dev/null)"; then
  cannot_read 'label list failed'
fi
family=()
while IFS= read -r name; do
  [[ "$name" == "$PREFIX"?* ]] || continue
  [[ "$name" =~ ^ci/inngest-[a-z0-9][a-z0-9-]*$ ]] || cannot_read 'unexpected family label name'
  family+=("$name")
done <<<"$label_names"
(( ${#family[@]} > 0 )) || cannot_read 'no family labels found'

# Step 2: one OR search over the whole family (comma-separated label values are OR, so each
# issue comes back once). `--state open` still applies alongside `--search`.
query='label:'
sep=''
for name in "${family[@]}"; do
  query+="${sep}\"${name}\""
  sep=','
done
if ! issues_json="$(gh issue list --state open -L 100 --search "$query" --json number,title,createdAt,labels 2>/dev/null)"; then
  cannot_read 'issue search failed'
fi

# `-n` + `input`: an empty body is an error here, not a silent zero-issue read.
if ! lines="$(jq -rn --arg p "$PREFIX" '
  def clean: explode | map(if . < 32 or . == 127 or (. >= 128 and . <= 159) or . == 8232 or . == 8233
      or (. >= 8203 and . <= 8207) or (. >= 8234 and . <= 8238)
      or (. >= 8288 and . <= 8292) or (. >= 8294 and . <= 8297)
      or . == 65279 or (. >= 917504 and . <= 917631) then 32 else . end) | implode;
  input
  | if type != "array" then error("issue search did not return an array") else .[] end
  | if (.number | type) != "number" then error("issue without a numeric number") else . end
  | "ADVISORY: open inngest incident #\(.number | tostring) [\([.labels[]?.name | select(type == "string" and startswith($p)) | clean] | join(", "))] \((.title // "") | tostring | clean) (opened \((.createdAt // "") | tostring | clean)) — read it before reporting that armed reminders or scheduled crons ran."
' <<<"$issues_json" 2>/dev/null)"; then
  cannot_read 'issue search returned unreadable data'
fi

if [[ -n "$lines" ]]; then
  printf '%s\n' "$lines"
else
  printf 'no open %s* incidents (%s family labels read)\n' "$PREFIX" "${#family[@]}"
fi
exit 0
