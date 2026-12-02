#!/usr/bin/env bash
# inngest-archive-stale-apps.sh — archive (or restore) the two stale Inngest app rows (#12742, ADR-100).
# Runs ON A WEB HOST (delivered by the infra-config push, invoked through the HMAC-signed POST hook
# /hooks/inngest-archive-stale-apps; no SSH). Binding ruling: CTO comment on #12742 (2026-12-02), plan
# knowledge-base/project/plans/2026-12-02-feat-inngest-archive-stale-apps-op-plan.md ("Technical Rulings").
#
# WHY. The dedicated Inngest host keeps three app rows in its durable Postgres: the public
# https://app.soleur.ai/api/inngest row and two dead placeholders (http://10.0.1.10:3000/api/inngest and
# http://localhost:3000/api/inngest). Under `inngest start` every errored row is pinged on every tick, so
# the placeholders cause a signed plaintext PUT to web-1 each minute. They never clear by themselves.
#
# WHAT. Soft-delete exactly those two rows by id with `deleteApp(id)` (sets archived_at). NEVER the
# by-name delete mutation (deleteApp + ByName): it deletes the FIRST row whose name matches, and every
# placeholder is named "". The only two mutation strings in this file are DELETE_M and CREATE_M below.
#
# Schema pinned: inngest v1.53.0 (deleteApp, app(id:), createApp re-verified)
# (apps(filter) returns only archived_at IS NULL rows; app(id:) also resolves an archived row; createApp
# upserts by DeterministicAppUUID(url), clears archived_at, then pings and returns a GraphQL error when the
# ping fails while the row IS restored. A pin bump must re-verify all three: inngest-cli-staleness gate.)
#
# MODES (payload field `mode` -> INNGEST_ARCHIVE_MODE; there is NO default, and the payload must also carry
# hook="inngest-archive-stale-apps" -> INNGEST_ARCHIVE_HOOK, so a body signed for another hook is refused):
#   dry-run  one read, classify, every precondition; no write.
#   apply    dry-run's checks, then deleteApp per selected row, then a re-read postcheck.
#   restore  createApp(url) for the ids an archive run printed (payload `app_ids` ->
#            INNGEST_ARCHIVE_RESTORE_IDS, one or two distinct lowercase UUIDs, comma-separated). Each id is
#            resolved with app(id:) and must be one of the two stale URLs; the URL sent is this script's own
#            constant, never the server's string. Verified by re-read, never by the createApp response.
#
# OUTPUT (the webhook returns CombinedOutput):
#   success      one pure JSON object on stdout, nothing on stderr; exit 0.
#   non-success  exactly one line of fixed tokens on stdout; exit 1:
#     inngest-archive-stale-apps: <REFUSED|PARTIAL|POSTCHECK_FAILED|FAILED> mode=<m> reason=<enum>
#       [archived=<id>@<url>,...] [restored=<id>@<url>,...] [missing=<url>,...] [restore_ids=<id>,...] [rc=<n> line=<n>]
#     restore_ids appears only when a row was archived and may need rolling back (PARTIAL, stale_remaining,
#     or an internal death after a confirmed delete). Never a GraphQL message, a response body or curl stderr.
#   marker       exactly one journald line per run, tag inngest-archive-stale-apps (vector.toml Source 4):
#     SOLEUR_INNGEST_ARCHIVE_STALE_APPS mode=<m> outcome=<o> reason=<enum|none> selected=<n> archived=<ids|none>
#       fns_before=<n|na> fns_after=<n|na> public_fns=<n|na>
# `mode=invalid` stands for any mode value outside the closed set (the raw value is never echoed). Every
# `reason=` token is a member of REASONS below (the runbook's reason table carries the same list).
#
# TRUST. Server data is never evaluated by the shell: ids must be lowercase UUIDs, every count comparison runs
# inside jq, GraphQL variables are built by `jq --arg`, and URLs sent to createApp come from STALE_URLS.
#
# TEST SEAM: `curl` and `logger` on PATH (inngest-archive-stale-apps.test.sh). There is no fixture env
# short-circuit above the guard code. Transport (GQL_URL, link env, scrubbers) comes from sourcing
# inngest-registry-probe.sh, whose BASH_SOURCE guard means sourcing runs nothing (the
# inngest-consumer-probe.sh precedent). That file owns `readonly LOG_TAG` and `readonly FUNCTIONS_GQL_QUERY`:
# this script never assigns either.
set -Eeuo pipefail
export LC_ALL=C

readonly ARCHIVE_TAG="inngest-archive-stale-apps"
readonly MARKER_NAME="SOLEUR_INNGEST_ARCHIVE_STALE_APPS"
readonly REASONS="bad_mode bad_ids restore_ids_unexpected dependency_missing read_failed gql_errors malformed unexpected_app public_missing duplicate_public duplicate_url public_row_error public_row_empty not_placeholder owns_functions not_stale delete_failed stale_remaining functions_changed public_functions_changed postcheck_unreadable restore_id_unresolved restore_url_not_allowlisted restore_failed internal"

case "${INNGEST_ARCHIVE_MODE:-}" in
  dry-run|apply|restore) OUT_MODE="$INNGEST_ARCHIVE_MODE" ;;
  *) OUT_MODE="invalid" ;;
esac
OUTCOME_WRITTEN=0
ERR_LINE=0
DELETED_IDS=()      # "<id>@<url>", appended the moment a deleteApp is confirmed
M_SELECTED=0
M_ARCHIVED=none
M_FB=na
M_FA=na
M_PF=na

_sanitize() {
  if declare -F _pf_sanitize >/dev/null 2>&1; then _pf_sanitize "$1"; else printf '%s' "$1" | LC_ALL=C tr -d '\000-\037\177'; fi
}
_marker() {
  local outcome="$1" reason="$2"
  logger -t "$ARCHIVE_TAG" "$(_sanitize "$MARKER_NAME mode=$OUT_MODE outcome=$outcome reason=$reason selected=$M_SELECTED archived=$M_ARCHIVED fns_before=$M_FB fns_after=$M_FA public_fns=$M_PF")" 2>/dev/null || true
}
_csv_ids() {   # DELETED_IDS -> "<id>,<id>"
  local e out=""
  for e in ${DELETED_IDS[@]+"${DELETED_IDS[@]}"}; do out="${out:+$out,}${e%%@*}"; done
  printf '%s' "$out"
}
_csv_pairs() {
  local e out=""
  for e in ${DELETED_IDS[@]+"${DELETED_IDS[@]}"}; do out="${out:+$out,}$e"; done
  printf '%s' "$out"
}

# EXIT backstop, installed BEFORE sourcing so a death at source time is caught too. If the script exits
# without writing its own outcome, it prints the FAILED line (with the ids already archived) and the marker.
# shellcheck disable=SC2329  # invoked from the EXIT trap
_on_exit() {
  local rc="$1"
  if [ "$OUTCOME_WRITTEN" = 1 ]; then return 0; fi
  OUTCOME_WRITTEN=1
  local extra="" pairs ids
  pairs=$(_csv_pairs); ids=$(_csv_ids)
  if [ -n "$pairs" ]; then extra=" archived=$pairs restore_ids=$ids"; M_ARCHIVED="$ids"; fi
  case "$rc" in ''|*[!0-9]*) rc=255 ;; esac
  case "$ERR_LINE" in ''|*[!0-9]*) ERR_LINE=0 ;; esac
  printf '%s: FAILED mode=%s reason=internal rc=%s line=%s%s\n' "$ARCHIVE_TAG" "$OUT_MODE" "$rc" "$ERR_LINE" "$extra"
  _marker failed internal
  exit 1
}
trap 'ERR_LINE=$LINENO' ERR
trap '_on_exit $?' EXIT
# Bash runtime errors must never reach the HTTP response; the trap line is the only failure signal.
exec 2>/dev/null

# _emit_fail <REFUSED|PARTIAL|POSTCHECK_FAILED> <reason> [extra tokens]  — one fixed-token line, marker, exit 1.
_emit_fail() {
  local status="$1" reason="$2" extra="${3:-}" outcome
  case " $REASONS " in *" $reason "*) ;; *) reason=internal ;; esac
  case "$status" in
    REFUSED) outcome=refused ;;
    PARTIAL) outcome=partial ;;
    POSTCHECK_FAILED) outcome=postcheck_failed ;;
    *) status=FAILED; outcome=failed ;;
  esac
  OUTCOME_WRITTEN=1
  printf '%s: %s mode=%s reason=%s%s\n' "$ARCHIVE_TAG" "$status" "$OUT_MODE" "$reason" "${extra:+ $extra}"
  _marker "$outcome" "$reason"
  exit 1
}
_refuse() { _emit_fail REFUSED "$1"; }
_emit_ok() {   # <json> <outcome>
  OUTCOME_WRITTEN=1
  printf '%s\n' "$1"
  _marker "$2" none
  exit 0
}

if [ ! -r "$(dirname "${BASH_SOURCE[0]}")/inngest-registry-probe.sh" ]; then
  _refuse dependency_missing
fi
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./inngest-registry-probe.sh disable=SC1091
. "${SCRIPT_DIR}/inngest-registry-probe.sh"   # GQL_URL, LINK_CURL_PRE/TLS, _pf_sanitize; runs nothing
# The sourced file sets its own options; restore this script's contract explicitly.
set -Eeuo pipefail

readonly PUBLIC_URL="https://app.soleur.ai/api/inngest"
readonly STALE_URLS=("http://10.0.1.10:3000/api/inngest" "http://localhost:3000/api/inngest")
readonly UUID_JQ_RE='\A[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}\z'
# shellcheck disable=SC2016  # GraphQL variables, not shell expansions
readonly READ_Q='query ArchiveStaleAppsRead { apps { id name url error functionCount } functions { id } }'
# shellcheck disable=SC2016
readonly DELETE_M='mutation ArchiveStaleApp($id: String!) { deleteApp(id: $id) }'
# shellcheck disable=SC2016
readonly RESOLVE_Q='query RestoreResolve($id: UUID!) { app(id: $id) { id name url functionCount } }'
# shellcheck disable=SC2016
readonly CREATE_M='mutation RestoreStaleApp($url: String!) { createApp(input: { url: $url }) { id } }'
STALE_JSON=$(jq -nc --arg a "${STALE_URLS[0]}" --arg b "${STALE_URLS[1]}" '[$a, $b]')
readonly STALE_JSON

_uuid_ok() { local LC_ALL=C; [[ "$1" =~ ^[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}$ ]]; }

# ---- request validation: before ANY request to :8288 --------------------------------------------------
if [ "$OUT_MODE" = invalid ] || [ "${INNGEST_ARCHIVE_HOOK:-}" != "$ARCHIVE_TAG" ]; then
  _refuse bad_mode
fi
RESTORE_IDS=()
if [ "$OUT_MODE" != restore ]; then
  if [ -n "${INNGEST_ARCHIVE_RESTORE_IDS:-}" ]; then _refuse restore_ids_unexpected; fi
else
  _raw="${INNGEST_ARCHIVE_RESTORE_IDS:-}"
  _raw="${_raw// /}"
  # Closed byte set first: a newline would hide a second line from `read` below.
  case "$_raw" in ''|,*|*,|*,,*|*[!0-9a-f,-]*) _refuse bad_ids ;; esac
  IFS=',' read -r -a RESTORE_IDS <<<"$_raw"
  if [ "${#RESTORE_IDS[@]}" -lt 1 ] || [ "${#RESTORE_IDS[@]}" -gt 2 ]; then _refuse bad_ids; fi
  for _id in "${RESTORE_IDS[@]}"; do _uuid_ok "$_id" || _refuse bad_ids; done
  if [ "${#RESTORE_IDS[@]}" -eq 2 ] && [ "${RESTORE_IDS[0]}" = "${RESTORE_IDS[1]}" ]; then _refuse bad_ids; fi
fi

# ---- transport chokepoint: the ONLY curl to $GQL_URL. Always returns 0 (sets GQL_RC / GQL_BODY). --------
GQL_RC=0
GQL_BODY=""
_gql() {
  local body
  GQL_RC=0; GQL_BODY=""
  body=$(jq -nc --arg q "$1" --argjson v "$2" '{query: $q, variables: $v}' 2>/dev/null) || { GQL_RC=255; return 0; }
  GQL_BODY=$(curl ${LINK_CURL_PRE[@]+"${LINK_CURL_PRE[@]}"} -s --max-time "$3" --connect-timeout 5 ${LINK_CURL_TLS[@]+"${LINK_CURL_TLS[@]}"} \
    -X POST -H 'Content-Type: application/json' --data-binary "$body" "$GQL_URL" 2>/dev/null) || GQL_RC=$?
  return 0  # _gql-always-zero
}

# ---- read + validate: sets READ_REASON (empty on success) and STATE_JSON {apps:[...], fns:<n>} ----------
# shellcheck disable=SC2016
readonly VALIDATE_JQ='
  if type != "object" then "malformed"
  elif ((.errors // null) != null and .errors != []) then "gql_errors"
  elif (.data | type) != "object" then "malformed"
  elif (.data.apps | type) != "array" or (.data.functions | type) != "array" then "malformed"
  elif all(.data.apps[]; type == "object"
        and (.id | type == "string" and test($re))
        and (.name | type == "string")
        and (.url | type == "string" or . == null)
        and (.error | type == "string" or . == null)
        and (.functionCount | type == "number" and . == floor and . >= 0)) then "ok"
  else "malformed" end'
READ_REASON=""
STATE_JSON=""
_read_state() {
  local kind
  READ_REASON=""; STATE_JSON=""
  _gql "$READ_Q" '{}' 10
  if [ "$GQL_RC" != 0 ] || [ -z "$GQL_BODY" ]; then READ_REASON=read_failed; return 0; fi
  kind=$(printf '%s' "$GQL_BODY" | jq -r --arg re "$UUID_JQ_RE" "$VALIDATE_JQ" 2>/dev/null) || kind=malformed
  case "$kind" in
    ok) ;;
    gql_errors) READ_REASON=gql_errors; return 0 ;;
    *) READ_REASON=malformed; return 0 ;;
  esac
  STATE_JSON=$(printf '%s' "$GQL_BODY" | jq -c '{apps: [.data.apps[] | {id, name, url, error, functionCount}], fns: (.data.functions | length)}' 2>/dev/null) \
    || { READ_REASON=malformed; STATE_JSON=""; }
  return 0
}

# ---- classify (one jq pass): reason (or "none"), selected stale rows, the public row, functions total ----
# shellcheck disable=SC2016
readonly CLASSIFY_JQ='
  (.apps | map(. + {c: (if .url == $pub then "public"
                        elif (.url as $u | any($stale[]; . == $u)) then "stale"
                        else "other" end)})) as $r
  | ($r | map(select(.c == "public"))) as $p
  | ($r | map(select(.c == "stale"))) as $s
  | .fns as $fns
  | (if any($r[]; .c == "other") then "unexpected_app"
     elif ($p | length) == 0 then "public_missing"
     elif ($p | length) > 1 then "duplicate_public"
     elif $arch and (($p[0].error // "") != "") then "public_row_error"
     elif $arch and ($p[0].functionCount == 0 or $fns == 0) then "public_row_empty"
     elif any($s | group_by(.url)[]; length > 1) then "duplicate_url"
     elif $arch and any($s[]; .name != "") then "not_placeholder"
     elif $arch and any($s[]; .functionCount != 0) then "owns_functions"
     elif $arch and any($s[]; (.error // "") == "") then "not_stale"
     else "none" end) as $reason
  | {reason: $reason,
     selected: [$stale[] as $u | $s[] | select(.url == $u) | {id, url}],
     public: (if ($p | length) == 1 then {id: $p[0].id, function_count: $p[0].functionCount} else null end),
     functions_total: $fns}'
CLS=""
_classify() {   # <arch:true|false>
  CLS=$(printf '%s' "$STATE_JSON" | jq -c --arg pub "$PUBLIC_URL" --argjson stale "$STALE_JSON" --argjson arch "$1" "$CLASSIFY_JQ")
  M_SELECTED=$(printf '%s' "$CLS" | jq -r '.selected | length')
  M_FB=$(printf '%s' "$CLS" | jq -r '.functions_total')
  M_PF=$(printf '%s' "$CLS" | jq -r '.public.function_count // "na"')
}
_gate() {   # refuse on any classified reason, BEFORE the first mutation
  local reason
  reason=$(printf '%s' "$CLS" | jq -r '.reason')
  if [ "$reason" != none ]; then _refuse "$reason"; fi
}
_read_or_refuse() {
  _read_state
  if [ -n "$READ_REASON" ]; then _refuse "$READ_REASON"; fi
}

# ---- dry-run --------------------------------------------------------------------------------------------
_dry_run() {
  _read_or_refuse
  _classify true
  _gate
  local out outcome
  out=$(printf '%s' "$CLS" | jq -c '{mode: "dry-run",
      outcome: (if (.selected | length) > 0 then "would_archive" else "nothing_to_archive" end),
      selected, public, functions_total}')
  outcome=$(printf '%s' "$out" | jq -r '.outcome')
  _emit_ok "$out" "$outcome"
}

# ---- apply ----------------------------------------------------------------------------------------------
_deleted_json() {   # DELETED_IDS -> [{id,url}]
  local e arr='[]'
  for e in ${DELETED_IDS[@]+"${DELETED_IDS[@]}"}; do
    arr=$(printf '%s' "$arr" | jq -c --arg id "${e%%@*}" --arg url "${e#*@}" '. + [{id: $id, url: $url}]')
  done
  printf '%s' "$arr"
}
_pairs_of() { printf '%s' "$1" | jq -r '[.[] | "\(.id)@\(.url)"] | join(",")'; }
_ids_of() { printf '%s' "$1" | jq -r '[.[] | .id] | join(",")'; }

_apply() {
  _read_or_refuse
  _classify true
  _gate  # apply-gate
  local before_cls sel n i id url vars ok failed_id="" archived_json extra
  before_cls="$CLS"
  sel=$(printf '%s' "$before_cls" | jq -c '.selected')
  n=$(printf '%s' "$sel" | jq -r 'length')
  for ((i = 0; i < n; i++)); do
    id=$(printf '%s' "$sel" | jq -r --argjson i "$i" '.[$i].id')
    url=$(printf '%s' "$sel" | jq -r --argjson i "$i" '.[$i].url')
    vars=$(jq -nc --arg id "$id" '{id: $id}')
    _gql "$DELETE_M" "$vars" 10
    ok=0
    if [ "$GQL_RC" = 0 ] && printf '%s' "$GQL_BODY" | jq -e --arg id "$id" \
         'type == "object" and ((.errors // null) == null or .errors == []) and .data.deleteApp == $id' >/dev/null 2>&1; then
      ok=1
    fi
    if [ "$ok" != 1 ]; then failed_id="$id@$url"; break; fi
    DELETED_IDS+=("$id@$url")
  done

  if [ -n "$failed_id" ]; then
    # Stop. The archived set comes from the ACTUAL state (selected ids no longer listed), never the counter.
    _read_state
    if [ -z "$READ_REASON" ]; then
      archived_json=$(printf '%s' "$STATE_JSON" | jq -c --argjson sel "$sel" '. as $st | [$sel[] | select(.id as $i | all($st.apps[]; .id != $i))]')  # archived-from-reread
    else
      # Unreadable: report the confirmed deletes, and also hand the failed id to restore (an id still
      # active is skipped there as already_active, so this is safe).
      archived_json=$(_deleted_json)
      archived_json=$(printf '%s' "$archived_json" | jq -c --arg id "${failed_id%%@*}" --arg url "${failed_id#*@}" '. + [{id: $id, url: $url}]')
    fi
    extra=""
    if [ "$(printf '%s' "$archived_json" | jq -r 'length')" != 0 ]; then
      M_ARCHIVED=$(_ids_of "$archived_json")
      extra="archived=$(_pairs_of "$archived_json") restore_ids=$(_ids_of "$archived_json")"
    fi
    _emit_fail PARTIAL delete_failed "$extra"
  fi

  if [ "${#DELETED_IDS[@]}" -gt 0 ]; then M_ARCHIVED=$(_csv_ids); fi
  archived_json=$(_deleted_json)
  _read_state  # postcheck-read
  if [ -n "$READ_REASON" ]; then
    _emit_fail POSTCHECK_FAILED postcheck_unreadable "${DELETED_IDS[0]+archived=$(_csv_pairs)}"
  fi
  local verdict
  verdict=$(printf '%s' "$STATE_JSON" | jq -r --arg pub "$PUBLIC_URL" --argjson stale "$STALE_JSON" --argjson before "$before_cls" '
      .apps as $a
      | if any($a[]; .url as $u | any($stale[]; . == $u)) then "stale_remaining"
        elif .fns != $before.functions_total then "functions_changed"
        elif ($a | length) != 1 or $a[0].url != $pub or $a[0].id != $before.public.id
             or $a[0].functionCount != $before.public.function_count then "public_functions_changed"
        else "none" end')
  M_FA=$(printf '%s' "$STATE_JSON" | jq -r '.fns')
  case "$verdict" in
    none) ;;
    stale_remaining)
      _emit_fail POSTCHECK_FAILED stale_remaining "archived=$(_csv_pairs) restore_ids=$(_csv_ids)" ;;  # restore-line-gate
    *)
      _emit_fail POSTCHECK_FAILED "$verdict" "${DELETED_IDS[0]+archived=$(_csv_pairs)}" ;;
  esac
  local out
  out=$(jq -nc --argjson cls "$before_cls" --argjson archived "$archived_json" --argjson after "$STATE_JSON" --arg ids "$(_csv_ids)" '
      {mode: "apply",
       outcome: (if ($archived | length) > 0 then "archived" else "nothing_to_archive" end),
       archived: $archived,
       public: $cls.public,
       functions_total_before: $cls.functions_total,
       functions_total_after: $after.fns,
       restore_ids: $ids}')
  _emit_ok "$out" "$(printf '%s' "$out" | jq -r '.outcome')"
}

# ---- restore --------------------------------------------------------------------------------------------
_restore() {
  _read_or_refuse
  _classify false
  _gate
  local before_cls id vars kind idx u
  local -a todo_ids=() todo_urls=() active_ids=() active_urls=()
  before_cls="$CLS"
  M_SELECTED="${#RESTORE_IDS[@]}"
  # Resolve and judge EVERY id before the first createApp.
  for id in "${RESTORE_IDS[@]}"; do
    vars=$(jq -nc --arg id "$id" '{id: $id}')
    _gql "$RESOLVE_Q" "$vars" 10
    if [ "$GQL_RC" != 0 ] || [ -z "$GQL_BODY" ]; then _refuse read_failed; fi
    kind=$(printf '%s' "$GQL_BODY" | jq -r --arg id "$id" --argjson stale "$STALE_JSON" '
        if type != "object" then "malformed"
        elif ((.errors // null) != null and .errors != []) then "restore_id_unresolved"
        elif (.data | type) != "object" then "malformed"
        elif .data.app == null then "restore_id_unresolved"
        elif (.data.app | type) != "object" or .data.app.id != $id then "malformed"
        elif (.data.app.url | type) != "string" then "restore_url_not_allowlisted"
        elif (.data.app.url as $u | any($stale[]; . == $u)) | not then "restore_url_not_allowlisted"
        elif .data.app.name != "" then "not_placeholder"
        elif .data.app.functionCount != 0 then "owns_functions"
        else "ok:" + (.data.app.url as $u | [$stale | to_entries[] | select(.value == $u) | .key] | first | tostring) end' 2>/dev/null) \
      || kind=malformed
    case "$kind" in
      ok:0) idx=0 ;;
      ok:1) idx=1 ;;
      restore_id_unresolved|restore_url_not_allowlisted|not_placeholder|owns_functions) _refuse "$kind" ;;
      *) _refuse malformed ;;
    esac
    u="${STALE_URLS[$idx]}"
    case " ${todo_urls[*]+${todo_urls[*]}} ${active_urls[*]+${active_urls[*]}} " in *" $u "*) _refuse duplicate_url ;; esac
    if printf '%s' "$STATE_JSON" | jq -e --arg id "$id" 'any(.apps[]; .id == $id)' >/dev/null 2>&1; then
      active_ids+=("$id"); active_urls+=("$u")
    else
      todo_ids+=("$id"); todo_urls+=("$u")
    fi
  done

  local k
  for ((k = 0; k < ${#todo_urls[@]}; k++)); do
    vars=$(jq -nc --arg url "${todo_urls[$k]}" '{url: $url}')
    _gql "$CREATE_M" "$vars" 20   # response IGNORED: a failing ping returns errors while the row IS restored
  done

  _read_state
  if [ -n "$READ_REASON" ]; then _emit_fail POSTCHECK_FAILED postcheck_unreadable; fi
  M_FA=$(printf '%s' "$STATE_JSON" | jq -r '.fns')
  local want_ids_json want_urls_json active_json result
  want_ids_json=$(jq -nc '$ARGS.positional' --args ${todo_ids[@]+"${todo_ids[@]}"})
  want_urls_json=$(jq -nc '$ARGS.positional' --args ${todo_urls[@]+"${todo_urls[@]}"} ${active_urls[@]+"${active_urls[@]}"})
  active_json=$(jq -nc --argjson i "$(jq -nc '$ARGS.positional' --args ${active_ids[@]+"${active_ids[@]}"})" \
    --argjson u "$(jq -nc '$ARGS.positional' --args ${active_urls[@]+"${active_urls[@]}"})" '[range(0; $i | length) as $k | {id: $i[$k], url: $u[$k]}]')
  result=$(printf '%s' "$STATE_JSON" | jq -c --arg pub "$PUBLIC_URL" --argjson stale "$STALE_JSON" --argjson before "$before_cls" \
      --argjson wids "$want_ids_json" --argjson wurls "$want_urls_json" '
      .apps as $a
      | ([$wurls[] as $u | {url: $u, rows: [$a[] | select(.url == $u)]}]) as $per
      | ([$per[] | select((.rows | length) == 1) | {id: .rows[0].id, url}]) as $listed
      | ([$per[] | select((.rows | length) != 1) | .url]) as $missing
      | ([$a[] | select(.url == $pub)]) as $p
      | (($missing | length) == 0
         and .fns == $before.functions_total
         and ($p | length) == 1 and $p[0].id == $before.public.id and $p[0].functionCount == $before.public.function_count
         and all($a[]; .url == $pub or (.url as $u | any($stale[]; . == $u)))) as $ok
      | {ok: $ok, listed: $listed, missing: $missing,
         restored: [range(0; $wids | length) as $k | ($wurls[$k]) as $u
                    | ($listed | map(select(.url == $u)) | first) as $row
                    | {id: ($row.id // null), url: $u, id_match: (if ($row.id // null) == $wids[$k] then "yes" else "no" end)}]}')
  if [ "$(printf '%s' "$result" | jq -r '.ok')" != true ]; then
    local extra listed missing
    listed=$(printf '%s' "$result" | jq -r '[.listed[] | "\(.id)@\(.url)"] | join(",")')
    missing=$(printf '%s' "$result" | jq -r '.missing | join(",")')
    extra="${listed:+restored=$listed}"
    if [ -n "$missing" ]; then extra="${extra:+$extra }missing=$missing"; fi
    _emit_fail POSTCHECK_FAILED restore_failed "$extra"
  fi
  local out
  out=$(printf '%s' "$result" | jq -c --argjson active "$active_json" '{mode: "restore", outcome: "restored", restored, already_active: $active}')
  _emit_ok "$out" restored
}

case "$OUT_MODE" in
  dry-run) _dry_run ;;
  apply) _apply ;;
  restore) _restore ;;
esac
_refuse bad_mode
