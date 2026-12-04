#!/usr/bin/env bash
# inngest-open-incidents.sh -- postmerge P3.5 "Inngest liveness awareness".
#
# Prints one ADVISORY line per OPEN issue carrying any label that starts with `ci/inngest-`
# (`ci/inngest-down`, `ci/inngest-dedicated-host`, `ci/inngest-no-live-scheduler`, ...), each
# issue once. The family is read from the repo's labels at run time, never hardcoded: the read
# that named only `ci/inngest-down` printed nothing while two P1 incidents under sibling labels
# were open (PR #13467).
#
# A failed read prints exactly one `could not read ci/inngest-* incidents (<cause>)` line: a
# silent fail-open would be indistinguishable from "no incidents". Advisory only: exit 0 on
# every read outcome, 2 on a usage error.
#
# Issue titles are untrusted. They are sanitized inside jq, by codepoint (C0 controls, DEL,
# NEL, U+2028, U+2029 become a space), so a title cannot forge a second line and the result
# does not depend on the jq version's regex or string-escape handling.
#
# Suite: plugins/soleur/test/postmerge-inngest-family.test.sh
set -uo pipefail

usage() {
  cat <<'EOF'
Usage: inngest-open-incidents.sh

Print one advisory line per open issue labelled ci/inngest-*, or one
"could not read ci/inngest-* incidents (<cause>)" line. Always exits 0.
EOF
}

case "$#:${1-}" in
  0:) ;;
  1:--help | 1:-h) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

PREFIX='ci/inngest-'

cannot_read() {
  printf 'could not read ci/inngest-* incidents (%s)\n' "$1"
  exit 0
}

# Step 1: the family. `--search` is fuzzy (it also returns ci/guard-broken, inngest-pin-drift,
# ...), so the exact prefix filter below is what defines membership.
if ! label_names="$(gh label list --search ci/inngest- --limit 200 --json name --jq '.[].name' 2>/dev/null)"; then
  cannot_read 'label list failed'
fi
family=()
while IFS= read -r name; do
  [[ "$name" == "$PREFIX"?* ]] && family+=("$name")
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
  def clean: explode | map(if . < 32 or . == 127 or . == 133 or . == 8232 or . == 8233 then 32 else . end) | implode;
  input
  | if type != "array" then error("issue search did not return an array") else .[] end
  | if (.number | type) != "number" then error("issue without a numeric number") else . end
  | "ADVISORY: open inngest incident #\(.number | tostring) [\([.labels[]?.name | select(type == "string" and startswith($p)) | clean] | join(", "))] \((.title // "") | tostring | clean) (opened \((.createdAt // "") | tostring | clean)) — armed reminders and scheduled crons may not be firing; do not assume scheduled work ran."
' <<<"$issues_json" 2>/dev/null)"; then
  cannot_read 'issue search failed'
fi

[[ -n "$lines" ]] && printf '%s\n' "$lines"
exit 0
