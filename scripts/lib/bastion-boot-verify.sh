# shellcheck shell=bash
# bastion-boot-verify.sh — the bastion birth's readiness decision (#12866, ADR-327 step 2a).
#
# One decision, in a library, because both routes (bastion-host-create and #12879's
# bastion-host-replace) need the same one and inline copies of git-data's boot poll drifted within a
# single PR (git-data-boot-signal-poll.sh records why).
#
#   bastion_boot_verify <boot-trail-since-epoch> <apply-outcome> <dispatch-label> <pre-ids>   # 0 ready, 1 not
#     dispatch-label: the apply_target name used in prose and in the reader's summary
#                     (bastion-host-create or bastion-host-replace)
#     pre-ids:        the PRE-APPLY ID SET: every soleur-bastion id the job read from the API before the
#                     apply, space-separated, or the literal `none`. A server whose id is in it is NEVER
#                     read or powered off: if the apply failed before the destroy (or a birth's create
#                     failed on a live bastion after lost state), the healthy old server is left alone and
#                     the result is poweroff_result=old_untouched. REQUIRED on every label (Q-R8): missing,
#                     empty or malformed, the trail is not read and the power-off fails closed
#                     (poweroff_result=refused_no_preids). There is no 3-argument form.
#
# READY ONLY ON A POSITIVE VERDICT. Runs fresh-host-boot-trail.sh in strict mode for soleur-bastion;
# ready means the reader printed exactly one line `verdict=ready` AND exited 0. The reader's web-mode
# exit is 0 on a SKIPPED read, so no exit code alone is ever trusted (plan-sharp-edges, #12866).
#
# BOUND TO THE CREATED SERVER. After a successful apply the soleur-bastion server is looked up first
# and its numeric id is passed as BOOT_TRAIL_HOST_ID, so a fresh_boot_ready forged by anyone holding
# the (public) DSN does not satisfy the read. A successful apply with NO such server is not ready. A
# lookup that fails outright is named and the read proceeds bound by host_name only: one Hetzner API
# blip must not, by itself, waste a birth.
#
# EVERYTHING ELSE POWERS THE HOST OFF: not_ready, skipped, a missing or doubled verdict, a failed
# apply that still created the server. Whether the bastion's heartbeat (#13113) pages is live state (runbook
# bastion-host.md, Heartbeat), so a host that did not prove ready must not sit running on the private
# network. Power-off (not delete) keeps the disk
# for the post-mortem; the recovery is bastion-host-replace (the printed line pins the powered-off id),
# except on the birth label with no server (re-dispatch the birth) or with only a server that predates it
# (lost state: no command, take it to the owner), as the bastion-host runbook says.
# A not-ready run is filed as a new action-required issue titled BASTION_ALERT_TITLE (#13127), the one name
# of that alert; the workflow summaries read it from the comment_target output.
#
# The reader's output is STREAMED: each line is written to the job's stdout as the reader prints it
# and kept in a copy for the verdict check, so a run cancelled or killed by its timeout mid-poll still
# shows the trail it had read.
#
# Outputs, when the runner provides them:
#   $GITHUB_OUTPUT        poweroff_result=not_needed|powered_off|absent|old_untouched|refused_no_preids|refused_connector_guard|failed
#                         not ready only: comment_target=<BASTION_ALERT_TITLE>, then comment_result=posted|failed|no_token
#   $GITHUB_STEP_SUMMARY  one line stating what actually happened to the host (never a claim the
#                         power-off arm did not achieve)
#
# bastion_connector_verify <since> <server-id> <pre-ids>: the replace route's connector check after READY; its header has the rule.
#
# _bbv_poweroff <pre-ids> (also called on its own by the job's cancelled-path step): powers off the one
# soleur-bastion OUTSIDE the pre-apply id set; sets _BBV_POWEROFF=powered_off|absent|old_untouched|
# refused_no_preids|refused_connector_guard|failed; returns 0 unless it failed or refused. The set is
# REQUIRED (Q-R8): no argument, an empty one or a malformed one refuses with refused_no_preids (the guard
# lives at this lowest level, so the cancel step and the failed-apply path cannot skip it). When
# apps/web-platform/infra/tunnel-connector-holders.lock declares >= 2 holders (i.e. bastion is a connector
# holder, #13915), runs the F8 connector guard (`bastion-host-replace-gate.sh connector-guard bastion <id>`)
# as a subprocess before powering off; an unreadable lock or a guard refusal leaves the host running
# (`refused_connector_guard`) so deploy., ssh. and registry. never go dark.
#
# _bbv_servers_doc <out-file>: GET /v1/servers?name=soleur-bastion into a file. Both routes' pre-apply
# id reads and the replace route's plan-time read, TOCTOU re-read and next-dispatch read use it (the
# power-off's own lookup is _bbv_lookup). HTTP 200 exactly and a `.servers` array, or non-zero with
# http=<code> and .error.code only (never the body).
#
# _bbv_dispatch_line <id>: the ONE copy of the bastion-host-replace dispatch command (plan_only=true);
# the replace gate's next-dispatch line prints it too.
#
# Inputs (environment): HCLOUD_TOKEN (Hetzner API, sent on curl's stdin config via bc_curl),
# GH_TOKEN (the alert issue; skipped by name when absent), RUN_URL, SENTRY_ACTIONS_RO_TOKEN (read by
# the reader). BASTION_BOOT_TRAIL overrides the reader path for the SUITE ONLY: set while
# GITHUB_ACTIONS=true it is refused as HELD (Q-R10), the trail is not read and the host is powered off.

_BBV_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASTION_ALERT_TITLE="[alert] soleur-bastion did not reach ready"
# shellcheck source=scripts/lib/bearer-curl.sh
source "${_BBV_DIR}/bearer-curl.sh" || { echo "::error::bastion-boot-verify: cannot load bearer-curl.sh"; return 1 2>/dev/null || exit 1; }

# _bbv_call <method> <url> -> prints the body, then a final line holding the HTTP code (000 on a transport
# failure). No tempfile: curl's own -w appends the code to the body on stdout, so nothing needs a trap.
_bbv_call() {
  local resp
  resp="$(bc_curl bastion-boot-verify 'Authorization:Bearer :HCLOUD_TOKEN' -- -sS --max-time 20 -X "$1" -w '\n%{http_code}' "$2" 2>/dev/null)" || true
  [[ "$resp" == *$'\n'* ]] || resp=$'\n'"${resp:-000}"
  printf '%s' "$resp"
}

# _bbv_preids_ok <set>: `none`, or space-separated server ids, under LC_ALL=C.
_bbv_preids_ok() { local LC_ALL=C; [[ "${1:-}" =~ ^(none|[1-9][0-9]{0,11}( [1-9][0-9]{0,11})*)$ ]]; }

# _bbv_lookup [pre-ids]: the one soleur-bastion OUTSIDE the pre-apply set. Sets _BBV_SERVER_ID, and
# _BBV_PRE_PRESENT / _BBV_PRE_ID (how many pre-apply servers the API still shows, and the first). 0 =
# found, 3 = none outside the set exists, 1 = the lookup failed (named; never read as "none").
# `arrays` makes a 200 without a servers array a failure.
_bbv_lookup() {
  local pre="${1:-}" resp code body n id
  _BBV_SERVER_ID="" _BBV_PRE_PRESENT=0 _BBV_PRE_ID=""
  [[ "$pre" == none ]] && pre=""
  if [[ -z "${HCLOUD_TOKEN:-}" ]]; then
    echo "::error::bastion-boot-verify: HCLOUD_TOKEN is not set, so the soleur-bastion server could not be looked up."
    return 1
  fi
  resp="$(_bbv_call GET "https://api.hetzner.cloud/v1/servers?name=soleur-bastion")"
  code="${resp##*$'\n'}"; body="${resp%$'\n'*}"
  if [[ "$code" != 200 ]] || ! n="$(jq -e '.servers | arrays | length' <<<"$body" 2>/dev/null)"; then
    echo "::error::bastion-boot-verify: the Hetzner server lookup failed (HTTP ${code}, or no servers array in the answer)."
    return 1
  fi
  if [[ -n "$pre" ]]; then
    _BBV_PRE_PRESENT="$(jq --arg pre "$pre" '($pre | split(" ")) as $p | [.servers[] | select((.id | tostring) as $i | $p | any(. == $i))] | length' <<<"$body" 2>/dev/null)" || _BBV_PRE_PRESENT=""
    _BBV_PRE_ID="$(jq -r --arg pre "$pre" '($pre | split(" ")) as $p | [.servers[] | (.id | tostring) | select(. as $i | $p | any(. == $i))][0] // empty' <<<"$body" 2>/dev/null)" || _BBV_PRE_ID=""
    body="$(jq -c --arg pre "$pre" '($pre | split(" ")) as $p | .servers |= map(select((.id | tostring) as $i | ($p | any(. == $i)) | not))' <<<"$body" 2>/dev/null)" || body=""
    n="$(jq '.servers | length' <<<"$body" 2>/dev/null)" || n=""
    if [[ ! "$_BBV_PRE_PRESENT" =~ ^[0-9]+$ || ! "$n" =~ ^[0-9]+$ ]]; then
      echo "::error::bastion-boot-verify: the Hetzner answer could not be filtered by the pre-apply id set."
      return 1
    fi
  fi
  [[ "$n" -eq 0 ]] && return 3
  if [[ "$n" -ne 1 ]]; then
    echo "::error::bastion-boot-verify: ${n} servers are named soleur-bastion; refusing to guess which is this run's. Inspect the Hetzner project now."
    return 1
  fi
  id="$(jq -r '.servers[0].id' <<<"$body")"
  [[ "$id" =~ ^[0-9]+$ ]] || { echo "::error::bastion-boot-verify: the server id '${id}' is not numeric."; return 1; }
  _BBV_SERVER_ID="$id"
}

# The advice when this run could not power the server off and the connector guard may not have judged it (#13918): the
# server check, then web-2's connector, then the power-off. Once that guard passed, _bbv_poweroff sets _BBV_ADVICE to the
# shorter text, so the run log and the summary give the same advice.
_BBV_BY_HAND="First identify this run's server (the soleur-bastion whose id is not in the pre-apply set), then confirm that web-2's connector is live (bastion-host.md 'Powering the bastion off to pass the guard'), and only then power that server off, on the owner's typed go, with that section's command. If that cannot be confirmed, leave the server running and restore a second connector first."

_bbv_poweroff() {  # <pre-ids>: power off the one soleur-bastion outside the pre-apply set; never guesses between two
  local resp code lrc=0 pre="${1:-}"
  _BBV_POWEROFF=failed _BBV_ADVICE="$_BBV_BY_HAND"
  if ! _bbv_preids_ok "$pre"; then
    echo "::error::bastion-boot-verify: the pre-apply id set is missing or malformed, so NOTHING was powered off: a server that existed before the apply must never be touched, and without the set this run cannot tell it from the new one. Confirm in the Hetzner console which soleur-bastion is this run's."
    _BBV_POWEROFF=refused_no_preids
    return 1
  fi
  _bbv_lookup "$pre" || lrc=$?
  if [[ "$lrc" -eq 3 && "${_BBV_PRE_PRESENT:-0}" -gt 0 ]]; then
    echo "bastion-boot-verify: the only soleur-bastion is the pre-apply server ${_BBV_PRE_ID} (it existed before this apply); it is left untouched, never powered off."
    _BBV_POWEROFF=old_untouched
    return 0
  fi
  if [[ "$lrc" -eq 3 ]]; then
    echo "bastion-boot-verify: no soleur-bastion server exists (the apply did not create it); nothing to power off."
    _BBV_POWEROFF=absent
    return 0
  fi
  if [[ "$lrc" -ne 0 ]]; then
    echo "::error::bastion-boot-verify: soleur-bastion could NOT be powered off (see the line above). ${_BBV_BY_HAND}"
    return 1
  fi
  if ! _bbv_connector_guard "$_BBV_SERVER_ID"; then
    _BBV_POWEROFF=refused_connector_guard
    return 1
  fi
  _BBV_ADVICE="The connector guard did not refuse server ${_BBV_SERVER_ID} in this run. Read its status; if it is not off, confirm that web-2's connector is live, then power it off on the owner's typed go (bastion-host.md 'Powering the bastion off to pass the guard' has the reads and the command)."
  resp="$(_bbv_call POST "https://api.hetzner.cloud/v1/servers/${_BBV_SERVER_ID}/actions/poweroff")"
  code="${resp##*$'\n'}"
  if [[ "$code" != 201 && "$code" != 200 ]]; then
    echo "::error::bastion-boot-verify: the poweroff call for server ${_BBV_SERVER_ID} failed (HTTP ${code}). ${_BBV_ADVICE}"
    return 1
  fi
  # A 201 means Hetzner ACCEPTED the action, not that the host is off: wait for the action itself
  # (bounded, ~60 s), so an action that ends in error is never reported as powered off.
  local aid status="" i
  aid="$(jq -r '.action.id // empty' <<<"${resp%$'\n'*}" 2>/dev/null)"
  if [[ ! "$aid" =~ ^[0-9]+$ ]]; then
    echo "::error::bastion-boot-verify: the poweroff answer for server ${_BBV_SERVER_ID} carried no action id. ${_BBV_ADVICE}"
    return 1
  fi
  for i in $(seq 1 20); do
    resp="$(_bbv_call GET "https://api.hetzner.cloud/v1/actions/${aid}")"
    code="${resp##*$'\n'}"
    status="$(jq -r '.action.status // empty' <<<"${resp%$'\n'*}" 2>/dev/null)"
    [[ "$code" == 200 && "$status" == success ]] && break
    if [[ "$code" == 200 && "$status" == error ]]; then
      echo "::error::bastion-boot-verify: the poweroff action ${aid} for server ${_BBV_SERVER_ID} ended in error. ${_BBV_ADVICE}"
      return 1
    fi
    [[ "$i" -eq 20 ]] || sleep 3
  done
  if [[ "$status" != success ]]; then
    echo "::error::bastion-boot-verify: the poweroff action ${aid} for server ${_BBV_SERVER_ID} did not finish (last status '${status:-unread}'). ${_BBV_ADVICE}"
    return 1
  fi
  echo "bastion-boot-verify: soleur-bastion (server ${_BBV_SERVER_ID}) powered off; its disk is kept for the post-mortem."
  _BBV_POWEROFF=powered_off
}

# _bbv_connector_guard <server-id>: F8 sole-live-connector gate before poweroff (#13915).
# Reads tunnel-connector-holders.lock via connector_holders_expected (Option A, CTO ruling 2026-12-16):
# expected == 1 -> bastion cannot hold a connector (pass); expected >= 2 -> invoke bastion-host-replace-gate.sh
# `connector-guard bastion <id>` as a subprocess (never source); non-numeric server id, unreadable lock/census/gate,
# or non-zero guard exit -> fail closed (return 1, caller leaves host running as refused_connector_guard).
_bbv_connector_guard() {
  local LC_ALL=C
  local sid="${1:-}" root lock census gate expected=""
  if [[ ! "$sid" =~ ^[1-9][0-9]{0,11}$ ]]; then
    echo "::error::bastion-boot-verify: connector guard REFUSED power-off — server id '${sid}' is not numeric. Do NOT power soleur-bastion off until web-2's connector is confirmed live."
    return 1
  fi
  root="${GITHUB_WORKSPACE:-$(cd "${_BBV_DIR}/../.." 2>/dev/null && pwd)}"
  lock="${root}/apps/web-platform/infra/tunnel-connector-holders.lock"
  census="${root}/scripts/tunnel-connector-census.sh"
  if [[ ! -r "$census" ]]; then
    echo "::error::bastion-boot-verify: connector guard REFUSED power-off of server ${sid} — cannot read ${census}. Do NOT power soleur-bastion off until web-2's connector is confirmed live."
    return 1
  fi
  if ! expected="$(
    # shellcheck source=scripts/tunnel-connector-census.sh
    source "$census" && connector_holders_expected "$lock"
  )" || [[ ! "$expected" =~ ^[1-9][0-9]*$ ]]; then
    echo "::error::bastion-boot-verify: connector guard REFUSED power-off of server ${sid} — tunnel-connector-holders.lock (${lock}) is missing, unreadable, or malformed. Do NOT power soleur-bastion off until web-2's connector is confirmed live."
    return 1
  fi
  if [[ "$expected" -lt 2 ]]; then
    return 0
  fi
  gate="${root}/tests/scripts/lib/bastion-host-replace-gate.sh"
  if [[ ! -r "$gate" ]]; then
    echo "::error::bastion-boot-verify: connector guard REFUSED power-off of server ${sid} — cannot read ${gate}. Do NOT power soleur-bastion off until web-2's connector is confirmed live."
    return 1
  fi
  if ! "${BASH:-/usr/bin/bash}" "$gate" connector-guard bastion "$sid"; then
    echo "::error::bastion-boot-verify: connector guard REFUSED power-off of server ${sid} (sole live tunnel connector, contradictory sent ids, or unreadable census/identity). The host is left running to keep deploy., ssh. and registry. online. Do NOT power it off until web-2's connector is confirmed live."
    return 1
  fi
  return 0
}

_BBV_CG_WHY="its connector may be the sole live tunnel connector, the bastion's sent ids contradict each other, or the census, an identity or a file the guard needs did not read"

# _bbv_file_alert <label> <poweroff_note> <route> [summary-tag]: file one action-required alert issue (#13127, #13915).
_bbv_file_alert() {
  local label="$1" poweroff_note="$2" route="$3" tag="${4:-boot-verify}"
  local repo=() url meta lvl=warning
  local not_filed="the issue '${BASTION_ALERT_TITLE}' was NOT filed. File it by hand with the run URL and label action-required."
  if [[ -n "${GH_TOKEN:-}" ]]; then
    [[ -n "${GITHUB_REPOSITORY:-}" ]] && repo=(--repo "$GITHUB_REPOSITORY")
    # A new issue per run, never a reopened one: the action-required SLA ages from created_at (#13127).
    if url="$(gh issue create "${repo[@]}" --title "$BASTION_ALERT_TITLE" --label action-required \
      --body "${label} did not reach ready (${poweroff_note}). Run: ${RUN_URL:-unknown}. ${route} Close when handled.")"; then
      if [[ "$tag" == boot-verify ]]; then
      _bbv_record_comment posted "- boot-verify: a new issue was filed: ${BASTION_ALERT_TITLE} (label action-required): ${url}"
      else
        _bbv_record_comment posted "- ${tag}: a new issue was filed: ${BASTION_ALERT_TITLE} (label action-required): ${url}"
      fi
      # Only the load-bearing label is on the create, and the filing is already recorded. Each edit stands alone, so
      # a renamed label or milestone costs only itself.
      for meta in "--add-label=priority/p1-high" "--add-label=domain/engineering" "--milestone=Post-MVP / Later"; do
        gh issue edit "$url" "${repo[@]}" "$meta" >/dev/null \
          || echo "::warning::bastion-boot-verify: the alert issue was filed but ${meta#--} was not set."
      done
    else
      [[ "$label" != bastion-host-replace ]] || lvl=error
      echo "::${lvl}::bastion-boot-verify: ${not_filed}"
      _bbv_record_comment failed "- ${tag}: ${not_filed}"
    fi
  else
    echo "::warning::bastion-boot-verify: GH_TOKEN is not set; ${not_filed}"
    _bbv_record_comment no_token "- ${tag}: GH_TOKEN is not set; ${not_filed}"
  fi
}

_bbv_record() {  # <poweroff_result> <summary line>
  [[ -z "${GITHUB_OUTPUT:-}" ]] || printf 'poweroff_result=%s\n' "$1" >> "$GITHUB_OUTPUT"
  [[ -z "${GITHUB_STEP_SUMMARY:-}" ]] || printf '%s\n' "$2" >> "$GITHUB_STEP_SUMMARY"
}
_bbv_record_comment() {  # <comment_result> <summary line>
  [[ -z "${GITHUB_OUTPUT:-}" ]] || printf 'comment_target=%s\n' "$BASTION_ALERT_TITLE" >> "$GITHUB_OUTPUT"
  [[ -z "${GITHUB_OUTPUT:-}" ]] || printf 'comment_result=%s\n' "$1" >> "$GITHUB_OUTPUT"
  [[ -z "${GITHUB_STEP_SUMMARY:-}" ]] || printf '%s\n' "$2" >> "$GITHUB_STEP_SUMMARY"
}

# _bbv_dispatch_line <expected_bastion_server_id>: the ready-to-run replace dispatch, a plan_only=true
# rehearsal. The one copy: bastion_replace_next_dispatch (the replace gate) prints it too.
_bbv_dispatch_line() {
  printf "gh workflow run apply-web-platform-infra.yml -f apply_target=bastion-host-replace -f confirm=REPLACE-bastion -f expected_bastion_server_id=%s -f plan_only=true -f reason='<why>'" "$1"
}

# _bbv_birth_line: the ready-to-run birth dispatch, a plan_only=true rehearsal (a partial birth's retry).
_bbv_birth_line() {
  printf "gh workflow run apply-web-platform-infra.yml -f apply_target=bastion-host-create -f confirm=BIRTH-bastion -f plan_only=true -f reason='<why>'"
}

# _bbv_servers_doc <out-file>: GET /v1/servers?name=soleur-bastion into <out-file>; 0 only on HTTP 200
# with a `.servers` array. On anything else the file is removed and one line names http=<code> and
# .error.code (the body itself is never printed).
_bbv_servers_doc() {
  local out="${1:-}" code ecode
  if [[ -z "$out" ]]; then
    echo "::error::bastion-boot-verify: _bbv_servers_doc needs an output file."
    return 1
  fi
  if [[ -z "${HCLOUD_TOKEN:-}" ]]; then
    echo "bastion-boot-verify: Hetzner server read FAILED (http=000, HCLOUD_TOKEN is not set)"
    return 1
  fi
  code="$(bc_curl bastion-boot-verify 'Authorization:Bearer :HCLOUD_TOKEN' -- -sS --max-time 20 -o "$out" -w '%{http_code}' "https://api.hetzner.cloud/v1/servers?name=soleur-bastion" 2>/dev/null)" || true
  [[ "$code" =~ ^[0-9]{3}$ ]] || code=000
  if [[ "$code" != 200 ]] || ! jq -e '.servers | arrays' < "$out" >/dev/null 2>&1; then
    ecode="$(jq -r '.error.code? // empty | tostring' < "$out" 2>/dev/null | head -c 64 | tr -cd 'A-Za-z0-9_.-')" || ecode=""
    rm -f -- "$out"
    echo "bastion-boot-verify: Hetzner server read FAILED (http=${code}${ecode:+, error.code=${ecode}})"
    return 1
  fi
  return 0
}

bastion_boot_verify() {
  local since="${1:-}" apply_outcome="${2:-}" label="${3:-bastion-host-create}" pre="${4:-}"
  local job_status=failure reader out rc=0 verdicts host_id="" lrc=0 reason=""
  [[ "$label" =~ ^[a-z0-9-]+$ ]] || label=bastion-host-create
  # The pre-apply id set (4th argument) is required on every label: absent, it is empty and refuses.
  if ! _bbv_preids_ok "$pre"; then
    reason="the pre-apply id set is missing or malformed"
  fi
  # The reader override is a test-only seam (Q-R10): never honoured in a workflow run.
  if [[ -z "$reason" && -n "${BASTION_BOOT_TRAIL+set}" && "${GITHUB_ACTIONS:-}" == true ]]; then
    echo "::error::${label} is HELD: BASTION_BOOT_TRAIL is a test-only override of the boot-trail reader and is never honoured in a workflow run. The trail is not read; the host is treated as not ready."
    reason="BASTION_BOOT_TRAIL is a test-only override"
  fi
  reader="${BASTION_BOOT_TRAIL:-${_BBV_DIR}/../../apps/web-platform/infra/scripts/fresh-host-boot-trail.sh}"
  [[ "$apply_outcome" == success ]] && job_status=success
  if [[ -z "$reason" && "$job_status" == success ]]; then
    _bbv_lookup "$pre" || lrc=$?
    if [[ "$lrc" -eq 0 ]]; then
      host_id="$_BBV_SERVER_ID"
    elif [[ "$lrc" -eq 3 && "${_BBV_PRE_PRESENT:-0}" -gt 0 ]]; then
      reason="the apply succeeded but the API shows only the pre-apply soleur-bastion ${_BBV_PRE_ID}"
    elif [[ "$lrc" -eq 3 ]]; then
      reason="the apply succeeded but no soleur-bastion server exists"
    else
      echo "::warning::bastion-boot-verify: the read is bound by host_name only (the server lookup above failed)."
    fi
  fi
  if [[ -n "$reason" ]]; then
    out="bastion-boot-verify: ${reason}; the boot trail was not read"; rc=1
    printf '%s\n' "$out"
  elif [[ -f "$reader" ]]; then
    # Stream the reader to the run log as it runs (its wait can last 25 minutes) and keep a copy.
    # Each line is written through a DUPLICATE of stdout, never by reopening /dev/fd/N: `tee` reopens
    # the path, which truncates a stdout that is a regular file and writes at a second offset that the
    # shell then overwrites. The substitution exits with the reader's own status.
    local fd
    exec {fd}>&1
    out="$(BOOT_TRAIL_STRICT=1 BOOT_TRAIL_HOST_NAME=soleur-bastion BOOT_TRAIL_HOST_ID="$host_id" BOOT_TRAIL_SINCE="$since" \
      JOB_STATUS="$job_status" DISPATCH_LABEL="$label" bash "$reader" 2>&1 \
      | { while IFS= read -r line || [[ -n "$line" ]]; do printf '%s\n' "$line" >&"$fd"; printf '%s\n' "$line"; done; }
      exit "${PIPESTATUS[0]}")" || rc=$?
    exec {fd}>&-
  else
    out="bastion-boot-verify: the boot-trail reader is missing at ${reader}"; rc=2
    printf '%s\n' "$out"
  fi
  verdicts="$(grep '^verdict=' <<<"$out" || true)"
  if [[ "$verdicts" == "verdict=ready" && "$rc" -eq 0 ]]; then
    echo "bastion-boot-verify: READY — soleur-bastion reported fresh_boot_ready after the run anchor (apply ${apply_outcome})."
    _bbv_record not_needed "- boot-verify: **READY** — soleur-bastion (server ${host_id:-id unread}) reported fresh_boot_ready; nothing was powered off."
    # The ready server's id, for the pin read-back step (the next replace dispatch pins it).
    [[ -z "${GITHUB_OUTPUT:-}" ]] || printf 'server_id=%s\n' "${host_id:-unread}" >> "$GITHUB_OUTPUT"
    return 0
  fi
  echo "::error::bastion-boot-verify: soleur-bastion is NOT ready (reader exit ${rc}; verdict lines: '${verdicts//$'\n'/ | }'; apply ${apply_outcome}). Powering it off."
  local poweroff_note next_id="<read the id from a plan_only run's summary>"
  _bbv_poweroff "$pre" || true
  case "$_BBV_POWEROFF" in
    powered_off) poweroff_note="soleur-bastion powered off, disk kept"; next_id="$_BBV_SERVER_ID"
      _bbv_record powered_off "- boot-verify: **NOT READY** — soleur-bastion (server ${_BBV_SERVER_ID}) was powered off; its disk is kept." ;;
    absent) poweroff_note="no soleur-bastion server exists, nothing to power off"; next_id=none
      _bbv_record absent "- boot-verify: **NOT READY** — no soleur-bastion server exists, so nothing was powered off." ;;
    old_untouched) poweroff_note="the only soleur-bastion is the pre-apply server ${_BBV_PRE_ID}, left untouched"; next_id="$_BBV_PRE_ID"
      _bbv_record old_untouched "- boot-verify: **NOT READY** — the only soleur-bastion is the pre-apply server ${_BBV_PRE_ID} (it existed before this apply); it was left untouched, never powered off." ;;
    refused_no_preids) poweroff_note="the pre-apply id set was missing or malformed, so nothing was powered off"
      _bbv_record refused_no_preids "- boot-verify: **NOT READY and the power-off was REFUSED** — the pre-apply id set was missing or malformed, so this run could not tell the new server from the old. Check the Hetzner project now." ;;
    refused_connector_guard) poweroff_note="connector guard REFUSED power-off — server ${_BBV_SERVER_ID} was left running: ${_BBV_CG_WHY}"; next_id="$_BBV_SERVER_ID"
      _bbv_record refused_connector_guard "- boot-verify: **NOT READY and the power-off was REFUSED by the connector guard** — soleur-bastion (server ${_BBV_SERVER_ID}) was left running so deploy., ssh. and registry. stay online: ${_BBV_CG_WHY}. Do NOT power it off until web-2's connector is confirmed live." ;;
    *) poweroff_note="the power-off FAILED, soleur-bastion may still be running"
      _bbv_record failed "- boot-verify: **NOT READY and the power-off FAILED** — soleur-bastion may still be running. ${_BBV_ADVICE}" ;;
  esac
  # The recovery is chosen on (label, verdict) and says what the bastion-host runbook says. On the birth
  # label, a partial birth with no server re-dispatches the birth, and a server that predates the birth is
  # lost state: no command, the owner decides.
  local recovery route="Recovery is bastion-host-replace."
  case "${label}/${_BBV_POWEROFF}" in
    bastion-host-create/absent) route="Recovery is a bastion-host-create re-dispatch (runbook: Partial birth)."
      recovery="::error::Recovery: no soleur-bastion server exists, so there is no disk and nothing to replace. Read the apply log above, then re-dispatch the birth (bastion-host.md 'Partial birth'): $(_bbv_birth_line) (rehearse, then re-run without plan_only)" ;;
    bastion-host-create/old_untouched) route="Recovery: LOST STATE, stop and take it to the owner (runbook: Lost state)."
      recovery="::error::Recovery: LOST STATE — soleur-bastion ${_BBV_PRE_ID} existed before this birth and is untouched. Do not re-dispatch either bastion route. Stop and take it to the owner: bastion-host.md 'Lost state while Hetzner shows soleur-bastion' (#13117)." ;;
    */old_untouched)
      recovery="::error::Recovery: the apply did not replace the pre-apply soleur-bastion ${_BBV_PRE_ID}; it is untouched and still the live bastion. Read the apply log above, then re-dispatch with the same pin: $(_bbv_dispatch_line "$next_id") (rehearse, then re-run without plan_only)" ;;
    */absent)
      recovery="::error::Recovery: no soleur-bastion server exists, so there is no disk to keep. Read the apply log above, then dispatch the recovery arm: $(_bbv_dispatch_line "$next_id") (rehearse, then re-run without plan_only)" ;;
    */refused_connector_guard) route="Do NOT power off soleur-bastion until web-2's connector is live. On IDENTITY CONTRADICTED, replace neither host. Otherwise replace once it is live."
      recovery="::error::Recovery: connector guard REFUSED power-off of server ${_BBV_SERVER_ID}: ${_BBV_CG_WHY} (the guard's line above says which). Leave soleur-bastion running. On IDENTITY CONTRADICTED, replace neither host. Otherwise fix the read that line names, or restore web-2's connector first (only if it is not running; if it may be, take it to the owner; bastion-host.md 'The replace guard (F8)'), then replace: $(_bbv_dispatch_line "$next_id") (rehearse, then re-run without plan_only)" ;;
    *)
      recovery="::error::Recovery: read the boot-trail stage above, fix bastion-cloud-init.yml if it is a template fault, then replace (this destroys the kept disk): $(_bbv_dispatch_line "$next_id") (rehearse, then re-run without plan_only)"
      [[ "$label" == bastion-host-create ]] && recovery="${recovery} Do not re-run bastion-host-create: the server exists, so its gate refuses." ;;
  esac
  echo "$recovery"
  _bbv_file_alert "$label" "$poweroff_note" "$route"
  return 1
}

# bastion_connector_verify <boot-trail-since-epoch> <server-id|unread> <pre-ids>   # 0 proven or not a holder, 1 not proven
# The replace route's own check after READY (#12868 PR 1, ruled by the CTO agent 2026-12-29): the first boot warns and goes on
# when its tunnel connector does not start, so READY says nothing about it. It never powers the host off and files no
# issue: a connector on fewer origins still serves deploy., so a power-off would remove working redundancy. Proven is, for
# this server and since the anchor, twice about 30 s apart (events arrive late):
#   - a tunnel_origin_probe event whose detail ends `missing=none` (more than one is fine: the host's sender retries);
#   - a connector id in the identity project, sent after any tunnel_connector_id warning;
#   - no tunnel_connector_install, _probe, _start or _degraded event. One of these ends the check at once.
# With one committed holder the bastion runs no connector (`not_a_holder`). An unreadable lock, server id, event page or
# identity is not proven, and is said to be unread; an unread confirming read is read once more. Worst case 285 s, inside the
# step's timeout-minutes 5: the server lookup and the reads that start before 90 s, a gap and a read, the settle and a read, a
# gap and a read (15, 30 and 15 s; a read is at most 45 s). kernel-currency.test.sh adds this up and counts the step in the job.
# Residual: the boot events are on the public DSN, so a forged tunnel_origin_probe can hide a lost _degraded warning (never a
# missing connector: the id comes from the identity project), and a forged warning turns the run red.
# Outputs: connector_result=proven|not_a_holder|failed|unread and one summary line. Only 8 characters of the id are printed.
_BBV_CN_POLL_S=90 _BBV_CN_TRIES=7 _BBV_CN_GAP_S=15 _BBV_CN_SETTLE_S=30
_BBV_CN_EVENTS_S=15 _BBV_CN_ID_S=30
bastion_connector_verify() {
  local since="${1:-}" sid="${2:-}" pre="${3:-}" root expected="" t0=$SECONDS try passed=0 LC_ALL=C
  root="${GITHUB_WORKSPACE:-$(cd "${_BBV_DIR}/../.." 2>/dev/null && pwd)}"
  _BBV_CN_STATE=unread _BBV_CN_WHY=""
  # shellcheck source=scripts/tunnel-connector-census.sh
  if ! expected="$(source "${root}/scripts/tunnel-connector-census.sh" 2>/dev/null \
      && connector_holders_expected "${root}/apps/web-platform/infra/tunnel-connector-holders.lock")" || [[ ! "$expected" =~ ^[1-9][0-9]*$ ]]; then
    _BBV_CN_WHY="tunnel-connector-holders.lock did not read"
  elif [[ "$expected" -eq 1 ]]; then
    echo "bastion-boot-verify: connector check: one committed holder, so soleur-bastion runs no tunnel connector (not_a_holder)."
    _bbv_cn_record not_a_holder "- connector: one committed holder, so soleur-bastion runs no tunnel connector."
    return 0
  elif [[ ! "$since" =~ ^[1-9][0-9]{0,11}$ ]]; then
    _BBV_CN_WHY="the run anchor is missing or malformed"
  elif [[ ! "$sid" =~ ^[1-9][0-9]{0,11}$ ]] && ! { _bbv_preids_ok "$pre" && _bbv_lookup "$pre" && sid="$_BBV_SERVER_ID"; }; then
    # Never bound by the host name alone: the web-platform DSN is public, and an earlier bastion had the same name.
    _BBV_CN_WHY="the new server's id did not read"
  else
    for ((try = 1; try <= _BBV_CN_TRIES; try++)); do
      _bbv_cn_read "$since" "$sid" "$root"
      echo "bastion-boot-verify: connector check ${try}: ${_BBV_CN_STATE} (${_BBV_CN_WHY})"
      if [[ "$_BBV_CN_STATE" == proven ]]; then
        [[ "$passed" -eq 0 ]] || break
        passed=1; sleep "$_BBV_CN_SETTLE_S"; try=$((_BBV_CN_TRIES - 2)); continue   # two reads left; the second only after an unread one
      fi
      [[ "$_BBV_CN_STATE" != failed ]] || break
      if [[ "$passed" -eq 1 ]]; then [[ "$_BBV_CN_STATE" == unread ]] || break
      elif ((SECONDS - t0 >= _BBV_CN_POLL_S)); then break; fi
      [[ "$try" -eq "$_BBV_CN_TRIES" ]] || sleep "$_BBV_CN_GAP_S"
    done
  fi
  if [[ "$_BBV_CN_STATE" == proven ]]; then
    echo "bastion-boot-verify: connector PROVEN on server ${sid}: ${_BBV_CN_WHY}"
    _bbv_cn_record proven "- connector: **PROVEN** — server ${sid}: ${_BBV_CN_WHY}"
    return 0
  fi
  [[ "$_BBV_CN_STATE" == unread ]] || _BBV_CN_STATE=failed
  echo "::error::bastion-boot-verify: host READY and running, connector not proven (${_BBV_CN_STATE}): ${_BBV_CN_WHY}. Nothing was powered off. Leave soleur-bastion running and read bastion-host.md 'The tunnel connector'. If the next replace is refused, its way out is 'Powering the bastion off to pass the guard', a separate act on the owner's typed go."
  _bbv_cn_record "$_BBV_CN_STATE" "- connector: **NOT PROVEN** (${_BBV_CN_STATE}) — the host is READY and running: ${_BBV_CN_WHY}. Nothing was powered off."
  return 1
}
_bbv_cn_record() {  # <connector_result> <summary line>
  [[ -z "${GITHUB_OUTPUT:-}" ]] || printf 'connector_result=%s\n' "$1" >> "$GITHUB_OUTPUT"
  [[ -z "${GITHUB_STEP_SUMMARY:-}" ]] || printf '%s\n' "$2" >> "$GITHUB_STEP_SUMMARY"
}

# _bbv_cn_read <since> <server-id> <workspace>: one reading of both Sentry projects. Sets _BBV_CN_STATE (proven, pending,
# failed, unread) and _BBV_CN_WHY. The identity is read by the replace guard's own reader, run as a command and never sourced.
_bbv_cn_read() {
  local since="$1" sid="$2" gate="$3/tests/scripts/lib/bastion-host-replace-gate.sh" resp code body out kind warn text id at rc=0
  _BBV_CN_STATE=unread
  resp="$(bc_curl bastion-boot-verify 'Authorization:Bearer :SENTRY_ACTIONS_RO_TOKEN' -- -sS --max-time "$_BBV_CN_EVENTS_S" -w '\n%{http_code}' \
    "https://de.sentry.io/api/0/organizations/jikigai-eu/events/?query=$(printf '%s' "project:web-platform stage:[tunnel_origin_probe,tunnel_connector_install,tunnel_connector_probe,tunnel_connector_start,tunnel_connector_degraded,tunnel_connector_id] host_name:soleur-bastion host_id:${sid}" | jq -sRr @uri)&statsPeriod=2h&dataset=errors&per_page=100&sort=-timestamp&field=timestamp&field=stage&field=host_name&field=host_id&field=detail" 2>/dev/null)" || true
  code="${resp##*$'\n'}"; body="${resp%$'\n'*}"
  if [[ "$code" != 200 ]] || ! jq -e '.data | arrays' <<<"$body" >/dev/null 2>&1; then
    _BBV_CN_WHY="the boot events did not read (HTTP ${code:-000}, or no data array)"; return 0
  fi
  # `<kind> <epoch of the newest id warning, or 0> <text>`; the query's own conditions are checked again on every row.
  out="$(jq -r --arg sid "$sid" --argjson since "$since" '
    def t: .timestamp | sub("\\.[0-9]+"; "") | sub("(\\+00:00|Z)$"; "Z") | fromdateiso8601;
    # Only the reasons and address lists bastion-connector.sh prints: anyone can post an event here, and this text ends up
    # in the run summary.
    def text: ((.detail // "") | tostring) as $d
      | ($d | capture("(?<x>verified=[0-9.:,]+ reachable=[0-9.:,]* missing=(none|[0-9.:,]+)) *$").x)
        // ($d | capture("(?<x>why=(fetch|sha256|dpkg|not_installed|no_origins|no_deploy_origin|no_ca|bad_ca|unreachable|tls_unverified|no_id|id_send_failed)(?![A-Za-z0-9_])( [0-9.:]+)*)").x) // "no why= in its detail, so read the boot trail";
    if (.data | length) >= 100 then "unread 0 a full page of events, so an older one may be missing"
    elif [.data[] | (.stage, .host_name, .host_id, .timestamp)] | any(. == null) then "unread 0 an event lacks a column"
    else [.data[] | select(.host_name == "soleur-bastion" and (.host_id | tostring) == $sid and t >= $since)]
      | ([.[] | select(.stage == "tunnel_connector_id") | t] | max // 0) as $warn
      | ([.[] | select(.stage | IN("tunnel_connector_install", "tunnel_connector_probe", "tunnel_connector_start", "tunnel_connector_degraded"))]) as $bads
      | ($bads[0]) as $bad | ([$bads[] | "\(.stage) \(text)"] | unique | length) as $n
      | ([.[] | select(.stage == "tunnel_origin_probe") | text | select(test(" missing=none$"))][0]) as $ok
      | if $bad != null then "failed 0 \($bad.stage): \($bad | text)\(if $n > 1 then " (the newest of \($n) different warnings: read them all in the boot trail)" else "" end)"
        elif $ok != null then "ok \($warn) \($ok)" else "pending 0 no tunnel_origin_probe event yet" end end' <<<"$body" 2>/dev/null)" || out=""
  read -r kind warn text <<<"$out"
  case "$kind" in
    failed | pending | unread) _BBV_CN_STATE="$kind"; _BBV_CN_WHY="$text"; return 0 ;;
    ok) ;;
    *) _BBV_CN_WHY="the boot events did not parse"; return 0 ;;
  esac
  out="$(timeout "$_BBV_CN_ID_S" "${BASH:-/usr/bin/bash}" "$gate" sent-id "$sid")" || rc=$?
  if [[ "$rc" -eq 124 ]]; then _BBV_CN_WHY="the connector id read passed ${_BBV_CN_ID_S} s"; return 0; fi
  if [[ "$rc" -ne 0 ]]; then _BBV_CN_WHY="the connector id did not read (the cause line above names it)"; return 0; fi
  id="${out%% *}" at="${out#* }"
  if [[ "$out" == none ]]; then _BBV_CN_STATE=pending; _BBV_CN_WHY="no connector id sent yet"; return 0; fi
  if [[ ! "$id" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ || ! "$at" =~ ^[1-9][0-9]{0,11}$ ]]; then
    _BBV_CN_WHY="the connector id did not parse"; return 0
  fi
  if ((at < since || at <= warn)); then
    _BBV_CN_STATE=pending; _BBV_CN_WHY="no connector id sent after the run anchor and the last tunnel_connector_id warning"; return 0
  fi
  _BBV_CN_STATE=proven; _BBV_CN_WHY="connector ${id:0:8}, ${text}"
}
