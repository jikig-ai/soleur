#!/usr/bin/env bash
# inngest-archive-stale-apps.sh — archive the two stale Inngest app rows (#12742, ADR-100). Forward-only:
# there is no restore mode (CTO ruling Q1, 2026-12-02); recovery is dry-run then apply.
# Runs ON A WEB HOST (delivered by the infra-config push, invoked through the HMAC-signed POST hook
# /hooks/inngest-archive-stale-apps; no SSH). Binding ruling: CTO comment on #12742 (2026-12-02), plan
# knowledge-base/project/plans/archive/20261202-231638-2026-12-02-feat-inngest-archive-stale-apps-op-plan.md ("Technical Rulings").
#
# WHY. The dedicated Inngest host keeps three app rows in its durable Postgres: the public
# https://app.soleur.ai/api/inngest row and two dead placeholders (the old private-net URL, see STALE_URLS, and
# http://localhost:3000/api/inngest). Under `inngest start` every errored row is pinged on every tick, so
# the placeholders cause a signed plaintext PUT to web-1 each minute. They never clear by themselves.
#
# WHAT. Soft-delete exactly those two rows by id with `deleteApp(id)` (sets archived_at). NEVER the
# by-name delete mutation (deleteApp + ByName): it deletes the FIRST row whose name matches, and every
# placeholder is named "". The only mutation string in this file is DELETE_M below.
#
# Schema pinned: inngest v1.53.0 (apps read and deleteApp re-verified)
# (apps(filter) returns only archived_at IS NULL rows; deleteApp sets archived_at on the row with that id and
# returns the id. A pin bump must re-verify both: inngest-cli-staleness gate.)
#
# MODES (payload field `mode` -> INNGEST_ARCHIVE_MODE; there is NO default, and the payload must also carry
# hook="inngest-archive-stale-apps" -> INNGEST_ARCHIVE_HOOK, so a body signed for another hook is refused.
# That binding is a typo guard on a shared key, not per-hook authentication: every hook shares one HMAC
# secret and the signature covers the body only, so the field stops a mis-addressed body, not a key holder):
#   dry-run  one read, classify, every precondition; no write.
#   apply    dry-run's checks, then deleteApp per selected row, then a re-read postcheck.
# Any other mode value (`restore` included: the op is forward-only) refuses bad_mode before any request.
#
# OUTPUT (the webhook returns CombinedOutput):
#   success      one pure JSON object on stdout, nothing on stderr; exit 0.
#   non-success  exactly one line of fixed tokens on stdout; exit 1:
#     inngest-archive-stale-apps: <REFUSED|PARTIAL|POSTCHECK_FAILED|FAILED> mode=<m> reason=<enum>
#       [postcheck=<none|enum>] [rc=<n> line=<n>] [archived=<id>@<url>,...]
#     archived= on PARTIAL lists the selected rows the re-read no longer lists (else, when the re-read failed,
#     the confirmed deletes); on a postcheck failure or an internal death it lists the confirmed deletes.
#     postcheck= (delete_failed only) is the function-count comparison of the re-read against the pre-write
#     read, or postcheck_unreadable when the re-read failed: then the failed row's state is UNKNOWN (its delete
#     may have landed with the answer lost; the dry-run shows it). rc=/line= only on FAILED reason=internal.
#     A delete failure with no archived row to report is FAILED delete_failed, never PARTIAL: with a readable
#     re-read that means nothing was archived; with postcheck=postcheck_unreadable it means no delete was
#     confirmed. Never a GraphQL message, a response body or curl stderr.
#   marker       exactly one journald line per run under the tag inngest-archive-stale-apps (vector.toml Source 4):
#     SOLEUR_INNGEST_ARCHIVE_STALE_APPS mode=<m> outcome=<o> reason=<enum|none> selected=<n> archived=<ids|none>
#       fns_before=<n|na> fns_after=<n|na> public_fns=<n|na> [rc=<n> line=<n>]
#     When the link env file is invalid, sourcing the registry probe (below) ALSO writes that probe's own
#     SOLEUR_INNGEST_LINK_ENV_INVALID row under the inngest-registry-probe tag, and this script refuses
#     link_env_invalid before any request.
# `mode=invalid` stands for any mode value outside the closed set (the raw value is never echoed). Every
# `reason=` token is a member of REASONS below (the runbook's reason table carries the same list).
#
# TRUST. Server data is never evaluated by the shell: ids must be lowercase UUIDs, every count comparison runs
# inside jq, and GraphQL variables are built by `jq --arg`. Every marker field is a closed token, a validated
# UUID or a jq-produced number, so the marker needs no sanitizer.
#
# TEST SEAM: `curl` and `logger` on PATH (inngest-archive-stale-apps.test.sh). There is no fixture env
# short-circuit above the guard code. Transport (GQL_URL, the link env state and its TLS argv) comes from
# sourcing inngest-registry-probe.sh, whose BASH_SOURCE guard means sourcing runs only its link-env
# resolution (the inngest-consumer-probe.sh precedent). That file owns `readonly LOG_TAG` and
# `readonly FUNCTIONS_GQL_QUERY`: this script never assigns either.
set -Eeuo pipefail
export LC_ALL=C

readonly ARCHIVE_TAG="inngest-archive-stale-apps"
readonly MARKER_NAME="SOLEUR_INNGEST_ARCHIVE_STALE_APPS"
readonly REASONS="bad_mode link_env_invalid dependency_missing read_failed gql_errors malformed duplicate_id unexpected_app public_missing duplicate_public duplicate_url public_row_error public_row_empty not_placeholder owns_functions not_stale delete_failed stale_remaining postcheck_unexpected_rows public_row_changed functions_changed public_functions_changed postcheck_unreadable internal"

case "${INNGEST_ARCHIVE_MODE:-}" in
  dry-run|apply) OUT_MODE="$INNGEST_ARCHIVE_MODE" ;;
  *) OUT_MODE="invalid" ;;
esac
OUTCOME_WRITTEN=0
ERR_LINE=0
# The confirmed deletes, "<id>@<url>,...", appended in PURE BASH the moment a deleteApp is confirmed: the EXIT
# backstop reads it with no subprocess, so a jq or fork failure can never erase a confirmed write from the report.
DELETED_PAIRS=""
IDS_OUT=""
M_SELECTED=0
M_ARCHIVED=none
M_FB=na
M_FA=na
M_PF=na

_marker() {   # <outcome> <reason> [" rc=<n> line=<n>"]
  local outcome="$1" reason="$2" tail="${3:-}"
  # Literal tag, not "$ARCHIVE_TAG": vector-pii-scrub AC3 derives journald tags only from
  # `logger -t <literal>` or `LOG_TAG=`, and LOG_TAG is the sourced registry probe's readonly.
  logger -t inngest-archive-stale-apps "$MARKER_NAME mode=$OUT_MODE outcome=$outcome reason=$reason selected=$M_SELECTED archived=$M_ARCHIVED fns_before=$M_FB fns_after=$M_FA public_fns=$M_PF$tail" 2>/dev/null || true
}
_ids_from_pairs() {   # "<id>@<url>,..." -> IDS_OUT="<id>,..." (pure bash: ids are UUIDs, urls carry no ',' or '@')
  local rest="$1" p ids=""
  while [ -n "$rest" ]; do
    p="${rest%%,*}"
    ids="${ids:+$ids,}${p%%@*}"
    if [ "$p" = "$rest" ]; then rest=""; else rest="${rest#*,}"; fi
  done
  IDS_OUT="$ids"
}
_pairs_of() { printf '%s' "$1" | jq -r '[.[] | "\(.id)@\(.url)"] | join(",")'; }   # [{id,url}] -> "<id>@<url>,..."
_pairs_json() {   # "<id>@<url>,..." -> [{id,url}]
  jq -nc --arg p "$1" '$p | if . == "" then [] else split(",") | map(index("@") as $i | {id: .[0:$i], url: .[$i + 1:]}) end'
}

# EXIT backstop, installed BEFORE sourcing so a death at source time is caught too. If the script exits
# without writing its own outcome, it prints the FAILED line (with the deletes already confirmed) and the
# marker. It runs NO jq and no subprocess other than logger.
# shellcheck disable=SC2329  # invoked from the EXIT trap
_on_exit() {
  local rc="$1" extra=""
  if [ "$OUTCOME_WRITTEN" = 1 ]; then return 0; fi
  OUTCOME_WRITTEN=1
  case "$rc" in ''|*[!0-9]*) rc=255 ;; esac
  case "$ERR_LINE" in ''|*[!0-9]*) ERR_LINE=0 ;; esac
  if [ -n "$DELETED_PAIRS" ]; then extra=" archived=$DELETED_PAIRS"; _ids_from_pairs "$DELETED_PAIRS"; M_ARCHIVED="$IDS_OUT"; fi  # on-exit-ids
  printf '%s: FAILED mode=%s reason=internal rc=%s line=%s%s\n' "$ARCHIVE_TAG" "$OUT_MODE" "$rc" "$ERR_LINE" "$extra"
  _marker failed internal " rc=$rc line=$ERR_LINE"
  exit 1
}
trap 'ERR_LINE=$LINENO' ERR
trap '_on_exit $?' EXIT
# Bash runtime errors must never reach the HTTP response; the trap line is the only failure signal.
exec 2>/dev/null

# _emit_fail <REFUSED|PARTIAL|POSTCHECK_FAILED|FAILED> <reason> [extra tokens]  — one fixed-token line, marker, exit 1.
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
. "${SCRIPT_DIR}/inngest-registry-probe.sh"   # GQL_URL, LINK_STATE, LINK_CURL_TLS; runs only the link-env resolution
# The sourced file sets its own options; re-assert this script's contract explicitly.
set -Eeuo pipefail

readonly PUBLIC_URL="https://app.soleur.ai/api/inngest"
readonly STALE_URLS=("http://10.0.1.10:3000/api/inngest" "http://localhost:3000/api/inngest")
readonly UUID_JQ_RE='\A[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}\z'
# shellcheck disable=SC2016  # GraphQL variables, not shell expansions
readonly READ_Q='query ArchiveStaleAppsRead { apps { id name url error functionCount } functions { id } }'
# shellcheck disable=SC2016
readonly DELETE_M='mutation ArchiveStaleApp($id: String!) { deleteApp(id: $id) }'
STALE_JSON=$(jq -nc --arg a "${STALE_URLS[0]}" --arg b "${STALE_URLS[1]}" '[$a, $b]')
readonly STALE_JSON

# ---- request validation: before ANY request to :8288 --------------------------------------------------
if [ "$OUT_MODE" = invalid ] || [ "${INNGEST_ARCHIVE_HOOK:-}" != "$ARCHIVE_TAG" ]; then
  _refuse bad_mode
fi
# The sourced link-env resolution is advisory for the probes (an invalid file falls back to the default http
# endpoint); for this write path it is a refusal. Fail closed on any state outside the resolver's closed set.
case "${LINK_STATE:-}" in
  default|http|https) ;;
  *) _refuse link_env_invalid ;;
esac

# ---- transport chokepoint: the ONLY curl to $GQL_URL. Always returns 0 (sets GQL_RC / GQL_BODY). --------
# `--disable` (skip ~/.curlrc; honoured only as the FIRST argument) and `--noproxy '*'` lead EVERY call,
# whatever the link state (on https the probe's LINK_CURL_TLS adds --cacert and repeats --noproxy).
GQL_RC=0
GQL_BODY=""
_gql() {
  local body
  GQL_RC=0; GQL_BODY=""
  body=$(jq -nc --arg q "$1" --argjson v "$2" '{query: $q, variables: $v}' 2>/dev/null) || { GQL_RC=255; return 0; }
  GQL_BODY=$(curl --disable --noproxy '*' -s --max-time "$3" --connect-timeout 5 ${LINK_CURL_TLS[@]+"${LINK_CURL_TLS[@]}"} \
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
# duplicate_id runs over the FULL read first: ids are the primary key, so a repeated id means the response is
# not what Postgres holds, and a stale row sharing the public row's id would send deleteApp to the public row.
# shellcheck disable=SC2016
readonly CLASSIFY_JQ='
  (.apps | map(. + {c: (if .url == $pub then "public"
                        elif (.url as $u | any($stale[]; . == $u)) then "stale"
                        else "other" end)})) as $r
  | ($r | map(select(.c == "public"))) as $p
  | ($r | map(select(.c == "stale"))) as $s
  | .fns as $fns
  | (if ($r | map(.id) | unique | length) != ($r | length) then "duplicate_id"
     elif any($r[]; .c == "other") then "unexpected_app"
     elif ($p | length) == 0 then "public_missing"
     elif ($p | length) > 1 then "duplicate_public"
     elif (($p[0].error // "") != "") then "public_row_error"
     elif ($p[0].functionCount == 0 or $fns == 0) then "public_row_empty"
     elif any($s | group_by(.url)[]; length > 1) then "duplicate_url"
     elif any($s[]; .name != "") then "not_placeholder"
     elif any($s[]; .functionCount != 0) then "owns_functions"
     elif any($s[]; (.error // "") == "") then "not_stale"
     else "none" end) as $reason
  | {reason: $reason,
     selected: [$stale[] as $u | $s[] | select(.url == $u) | {id, url}],
     public: (if ($p | length) == 1 then {id: $p[0].id, function_count: $p[0].functionCount} else null end),
     functions_total: $fns}'
CLS=""
_classify() {
  CLS=$(printf '%s' "$STATE_JSON" | jq -c --arg pub "$PUBLIC_URL" --argjson stale "$STALE_JSON" "$CLASSIFY_JQ")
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

# ---- the post-write comparison against the pre-write classification (one jq; first failing check wins) ----
# $partial=true (a stopped apply) skips stale_remaining, since a stale row is expected to remain. Each check is
# one line ending in its token.
# shellcheck disable=SC2016
readonly VERDICT_JQ='
  .apps as $a
  | [$a[] | select(.url == $pub)] as $p
  | if ($partial | not) and any($a[]; .url as $u | any($stale[]; . == $u)) then "stale_remaining"
    elif any($a[]; .url as $u | $u != $pub and all($stale[]; . != $u)) or ($p | length) > 1 then "postcheck_unexpected_rows"
    elif ($p | length) == 0 or $p[0].id != $before.public.id then "public_row_changed"
    elif .fns != $before.functions_total then "functions_changed"
    elif $p[0].functionCount != $before.public.function_count then "public_functions_changed"
    else "none" end'
_verdict() {   # <before_cls> <partial true|false> -> the token on stdout, read from STATE_JSON
  printf '%s' "$STATE_JSON" | jq -r --arg pub "$PUBLIC_URL" --argjson stale "$STALE_JSON" --argjson before "$1" \
    --argjson partial "$2" "$VERDICT_JQ"
}

# ---- dry-run --------------------------------------------------------------------------------------------
_dry_run() {
  _read_or_refuse
  _classify
  _gate
  local out outcome
  out=$(printf '%s' "$CLS" | jq -c '{mode: "dry-run",
      outcome: (if (.selected | length) > 0 then "would_archive" else "nothing_to_archive" end),
      selected, public, functions_total}')
  outcome=$(printf '%s' "$out" | jq -r '.outcome')
  _emit_ok "$out" "$outcome"
}

# ---- apply ----------------------------------------------------------------------------------------------
_apply() {
  _read_or_refuse
  _classify
  _gate  # apply-gate
  local before_cls dupchk sel n i id url vars ok failed=0 archived_json extra pc pairs
  before_cls="$CLS"
  # Defence in depth behind duplicate_id: never send deleteApp to the public row's id. The value is captured
  # first, so a jq failure dies here (FAILED internal) instead of reading as "not false" (duplicate_id).
  dupchk=$(printf '%s' "$before_cls" | jq -r '.public.id as $p | any(.selected[]; .id == $p)')  # apply-dup-read
  if [ "$dupchk" != false ]; then _refuse duplicate_id; fi  # apply-dup-backstop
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
    if [ "$ok" != 1 ]; then failed=1; break; fi
    DELETED_PAIRS="${DELETED_PAIRS:+$DELETED_PAIRS,}$id@$url"
  done

  if [ "$failed" = 1 ]; then
    # Stop. The archived set comes from the ACTUAL state (selected ids no longer listed), never from the
    # confirmed-delete list alone: a delete whose answer was lost may still have landed.
    _read_state
    extra=""
    if [ -z "$READ_REASON" ]; then
      archived_json=$(printf '%s' "$STATE_JSON" | jq -c --argjson sel "$sel" '. as $st | [$sel[] | select(.id as $i | all($st.apps[]; .id != $i))]')  # archived-from-reread
      M_FA=$(printf '%s' "$STATE_JSON" | jq -r '.fns')
      pc=$(_verdict "$before_cls" true)
      extra="postcheck=$pc"
    else
      # Unreadable: report only the confirmed deletes, and say the re-read failed. The failed row's state is
      # unknown (its delete may have landed with the answer lost); the dry-run shows it.
      archived_json=$(_pairs_json "$DELETED_PAIRS")
      extra="postcheck=postcheck_unreadable"  # unreadable-reread
    fi
    if [ "$archived_json" = '[]' ]; then
      _emit_fail FAILED delete_failed "$extra"   # no archived row to report: not a partial write
    fi
    pairs=$(_pairs_of "$archived_json")
    _ids_from_pairs "$pairs"
    M_ARCHIVED="$IDS_OUT"
    extra="${extra:+$extra }archived=$pairs"
    _emit_fail PARTIAL delete_failed "$extra"
  fi

  archived_json=$(_pairs_json "$DELETED_PAIRS")  # success-json
  extra=""
  if [ -n "$DELETED_PAIRS" ]; then _ids_from_pairs "$DELETED_PAIRS"; M_ARCHIVED="$IDS_OUT"; extra="archived=$DELETED_PAIRS"; fi
  _read_state  # postcheck-read
  if [ -n "$READ_REASON" ]; then
    _emit_fail POSTCHECK_FAILED postcheck_unreadable "$extra"
  fi
  local verdict
  verdict=$(_verdict "$before_cls" false)
  M_FA=$(printf '%s' "$STATE_JSON" | jq -r '.fns')
  if [ "$verdict" != none ]; then _emit_fail POSTCHECK_FAILED "$verdict" "$extra"; fi
  local out
  out=$(jq -nc --argjson cls "$before_cls" --argjson archived "$archived_json" --argjson after "$STATE_JSON" '
      {mode: "apply",
       outcome: (if ($archived | length) > 0 then "archived" else "nothing_to_archive" end),
       archived: $archived,
       public: $cls.public,
       functions_total_before: $cls.functions_total,
       functions_total_after: $after.fns}')
  _emit_ok "$out" "$(printf '%s' "$out" | jq -r '.outcome')"
}

case "$OUT_MODE" in
  dry-run) _dry_run ;;
  apply) _apply ;;
esac
# Not reached: OUT_MODE is dry-run or apply here (invalid refused above) and both functions exit. Falling
# through would still fail closed: the EXIT trap prints FAILED reason=internal.
