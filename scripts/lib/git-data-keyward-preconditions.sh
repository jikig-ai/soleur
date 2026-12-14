#!/usr/bin/env bash
# git-data-keyward-preconditions.sh — the keyward gate in front of every apply that renders git-data
# user_data for prd (keyward slice B-2, #13890, ADR-341; plan §5, Guard 3; rulings T4 as amended by C1,
# T5, C8, S9, D3). Sourced by ONE step in git_data_host_replace (targets replace and rotate) and ONE in
# git_data_host_create, after the plan + destroy-guard and before the boot-trail anchor, so the anchor
# is never stale; git-data-host-reboot.yml's interlock calls kw_pre_b3_check alone, with
# KW_PRE_NO_OVERRIDE=1. The workflow grows by a thin call; every decision lives here, where
# tests/scripts/test-git-data-keyward-preconditions.sh drives it.
#
# CHECK ORDER IS CHEAPEST FIRST, WINDOW LAST: a refusal must never spend a single-use window the
# operator already opened.
#   1. assets  every pinned asset (the three liveness files and keyward-host for the active arch) is
#              published and its bytes match the module's pin           refuse verdict=asset_missing
#   2. B-3     prod /health's build_sha is a 40-hex ancestor of origin/main and holds
#              apps/web-platform/server/git-data-availability.ts, and the Sentry rule named
#              git-data-unavailable is live and enabled                 refuse verdict=b3_absent
#              (an unreachable /health, a missing/odd build_sha, an unfetchable or non-main commit, a
#              rule listed twice, an empty/malformed SENTRY_ACTIONS_RO_TOKEN or a local bc_curl refusal:
#              a wiring fault, not an outage)                           refuse verdict=b3_unverifiable
#              (the Sentry rule read failed: HTTP != 200 or a non-array body)
#                                                                       refuse verdict=b3_rule_unreadable
#   3. pin     the live hcloud_primary_ip.git_data_v4 address, read from Hetzner, printed with the exact
#              keyward-window-line.ts command (C1: this printout is the operator's only source for it)
#                                                                       refuse verdict=pin_unreadable
#   4. window  `polling window-open`: keyward's window-open?label=prd every 15 s for up to 20 min (S9);
#              an override run reads it once (D-7)                      refuse verdict=no_window
# The typed override (unpaired_replace=true + an unpaired_reason that starts with the confirm word
# `UNPAIRED-REPLACE:`) bypasses ONLY no_window and b3_rule_unreadable (D-2). Either bypass first sends
# the audit (D3a) to Sentry and Better Stack; a partial delivery writes an ::error UNAUDITED annotation;
# both failing refuses verdict=audit_unsent. Every other B-3 arm has no bypass (C8).
#
# plan_only (KW_PRE_PLAN_ONLY=true): every static check runs, window-open is read ONCE, the decision is
# printed (`plan_only: would refuse verdict=<v>` / `plan_only: would proceed` / with the override,
# `plan_only: would proceed past <verdicts> if Sentry or Better Stack takes the audit`) and the call
# returns 0. No audit is ever sent from plan_only.
#
# ENVIRONMENT (the step's env:, never ${{ }} in the run body):
#   APPLY_TARGET-equivalent first argument; KW_PRE_PLAN_ONLY; UNPAIRED_REPLACE; UNPAIRED_REASON;
#   HCLOUD_TOKEN (loader-exported); SENTRY_ACTIONS_RO_TOKEN + SENTRY_API_HOST (read-only rule read);
#   DOPPLER_TOKEN (prd_terraform: SENTRY_DSN + GIT_DATA_BETTERSTACK_LOGS_TOKEN for the audit only);
#   GITHUB_* (runner); KW_PRE_NO_OVERRIDE=1 (reboot: remedies name no override and no replace).
#   Test-only knobs: KW_PRE_POLL_MAX, KW_PRE_POLL_INTERVAL_S.
# Credentials reach curl on its stdin config (bearer-curl.sh, ADR-280), never on argv.

_kwpre_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/bearer-curl.sh
. "$_kwpre_dir/bearer-curl.sh"
# shellcheck source=scripts/lib/betterstack-sources.sh
. "$_kwpre_dir/betterstack-sources.sh"

KW_PRE_WINDOW_URL='https://keyward.soleur-keyward.workers.dev/v1/window-open?label=prd'
KW_PRE_HEALTH_URL='https://app.soleur.ai/health'
KW_PRE_SENTRY_HOST='jikigai-eu.sentry.io'
KW_PRE_RULE_NAME='git-data-unavailable'
KW_PRE_B3_FILE='apps/web-platform/server/git-data-availability.ts'
KW_PRE_IP_URL='https://api.hetzner.cloud/v1/primary_ips?name=soleur-git-data-ipv4'
KW_PRE_RELEASES='https://github.com/jikig-ai/soleur/releases/download'
KW_PRE_CONFIRM='UNPAIRED-REPLACE:'
KW_PRE_LIVENESS_FILES="git-data-liveness.sh git-data-liveness.service git-data-liveness.timer"

# Canonical copy of plugins/soleur/test/test-helpers.sh's guard (the fixture-dir-operand-assert suite
# pins every tracked copy byte-identical). It guards kw_pre_b3_check's git -C root, which comes from the
# environment ($GITHUB_WORKSPACE).
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

_kwpre_refuse() {
  local m="${2:-}"; m="${m//%/%25}"
  printf '::error title=git-data keyward preconditions::verdict=%s%s\n' "$1" "${m:+ remedy: $m}"
  printf 'verdict=%s\n' "$1"; [[ -n "${2:-}" ]] && printf 'remedy: %s\n' "$2"; return 1
}
# lint-trap-ownership: ok sourced library — an EXIT trap here would REPLACE the caller's; every caller rm -f's its file right after the one curl/jq read, so the residual is one small file per kill inside that window on an ephemeral runner (ADR-129; same reasoning as scripts/lib/trusted-verdict.sh)
_kwpre_tmp() { mktemp "${TMPDIR:-/tmp}/kwpre.XXXXXXXX"; }
# _kwpre_next <clause> — the clause, or under KW_PRE_NO_OVERRIDE=1 (the reboot interlock) the C2 text.
_kwpre_next() {
  if [[ "${KW_PRE_NO_OVERRIDE:-}" == 1 ]]; then printf '; a reboot has no override: wait for B-3 / the Sentry outage, then re-dispatch'
  else printf '%s' "$1"; fi
}

# kw_pre_sanitize_reason <raw> — strip C0 controls, DEL, U+2028 and U+2029; cap at 200 characters.
kw_pre_sanitize_reason() {
  printf '%s' "${1-}" | LC_ALL=C tr -d '\000-\037\177' | LC_ALL=C sed -e 's/\xe2\x80\xa8//g' -e 's/\xe2\x80\xa9//g' | cut -c1-200
}

# _kwpre_arch <infra_dir> — amd64|arm64, from the saved plan's server_type when the job has one, else the
# root default; the same `startswith(cax)` ternary as the module (local.git_data_arch).
_kwpre_arch() {
  local infra="$1" st=""
  if [[ -r "$infra/tfplan.json" ]]; then
    st="$(jq -r '[.resource_changes[]? | select(.address == "hcloud_server.git_data") | .change.after.server_type // empty][0] // empty' "$infra/tfplan.json" 2>/dev/null)" || st=""
  fi
  if [[ -z "$st" ]]; then
    st="$(awk '/^variable "git_data_server_type"/{f=1} f&&/^[[:space:]]*default[[:space:]]*=/{gsub(/[" ]/,"",$0); sub(/^default=/,"",$0); print; exit}' "$infra/variables.tf" 2>/dev/null)"
  fi
  [[ "$st" =~ ^[a-z]+[0-9]+$ ]] || return 1
  if [[ "$st" == cax* ]]; then printf arm64; else printf amd64; fi
}

# kw_pre_asset_list <infra_dir> — "<url> <sha256>" per pinned asset, derived exactly as the module derives
# them (filesha256 + asset-generation; the pin file's own sha + release-generation). rc 1 if anything is
# unreadable or the keyward-host pin is absent or all zeros.
kw_pre_asset_list() {
  local infra="$1" root gen hgen f sha pin arch line hsha ptag
  root="$(cd "$infra/../../.." 2>/dev/null && pwd)" || return 1
  gen="$(tr -d '[:space:]' < "$infra/modules/git-data-userdata/asset-generation" 2>/dev/null)" || return 1
  [[ "$gen" =~ ^[1-9][0-9]*$ ]] || return 1
  for f in $KW_PRE_LIVENESS_FILES; do
    sha="$(sha256sum "$infra/$f" 2>/dev/null | cut -d' ' -f1)"
    [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || return 1
    printf '%s/git-data-asset-%s-g%s/%s %s\n' "$KW_PRE_RELEASES" "${sha:0:16}" "$gen" "$f" "$sha"
  done
  pin="$root/apps/keyward/host/keyward-host.sha256"
  [[ -r "$pin" ]] || return 1
  hgen="$(tr -d '[:space:]' < "$root/apps/keyward/host/release-generation" 2>/dev/null)" || return 1
  [[ "$hgen" =~ ^[1-9][0-9]*$ ]] || return 1
  arch="$(_kwpre_arch "$infra")" || return 1
  line="$(grep -E "^[0-9a-f]{64}  keyward-host-linux-${arch}\$" "$pin" | head -1)"
  hsha="${line%% *}"
  [[ "$hsha" =~ ^[0-9a-f]{64}$ && ! "$hsha" =~ ^0+$ ]] || return 1
  ptag="$(sha256sum "$pin" | cut -c1-16)"
  printf '%s/keyward-host-%s-g%s/keyward-host-linux-%s %s\n' "$KW_PRE_RELEASES" "$ptag" "$hgen" "$arch" "$hsha"
}

# kw_pre_assets_check <infra_dir> — GET each asset and compare its sha256. rc 0 or refuse asset_missing.
# Callable on its own (the rung-2 rehearsal runs it before spending a host, A6).
kw_pre_assets_check() {
  local infra="${1-}" list url want got tmp n=0 code
  list="$(kw_pre_asset_list "$infra")" || { _kwpre_refuse asset_missing "the asset list could not be derived (missing pin file apps/keyward/host/keyward-host.sha256, an all-zero placeholder pin, or an unreadable generation file); land the pin (O1 + the CI-printed pin) before any replace"; return 1; }
  while read -r url want; do
    [[ -n "$url" ]] || continue
    tmp="$(_kwpre_tmp)" || return 1
    code="$(curl -sS -L --proto =https --proto-redir =https --max-redirs 5 --max-time 120 -o "$tmp" -w '%{http_code}' "$url" 2>/dev/null)" || code=000
    got="$(sha256sum "$tmp" 2>/dev/null | cut -d' ' -f1)"; rm -f "$tmp"
    if [[ "$code" != "200" || "$got" != "$want" ]]; then
      printf 'asset %s: http=%s sha256 %s (want %s)\n' "${url##*/}" "$code" "${got:-none}" "$want"
      if [[ "$code" == "200" ]]; then
        _kwpre_refuse asset_missing "${url} is published but its bytes miss the pin (a squat): delete that release, bump its generation file (asset-generation or apps/keyward/host/release-generation) in a reviewed PR, let the merge publish, then re-dispatch"
      else
        _kwpre_refuse asset_missing "${url} is not published: let publish-git-data-assets.yml / keyward-host.yml publish it (or dispatch them on main), then re-dispatch"
      fi
      return 1
    fi
    n=$((n + 1))
  done <<<"$list"
  printf 'assets checked=%d (every pinned asset is published and matches its pin)\n' "$n"
}

# kw_pre_b3_check — T5. rc 0, or refuse b3_absent / b3_unverifiable / b3_rule_unreadable (D-2).
kw_pre_b3_check() {
  local root="${GITHUB_WORKSPACE:-$PWD}" tmp code sha host rules n enabled rc
  assert_fixture_dir "$root"
  tmp="$(_kwpre_tmp)" || return 1
  code="$(curl -sS --proto =https --max-redirs 0 --max-time 15 -o "$tmp" -w '%{http_code}' "$KW_PRE_HEALTH_URL" 2>/dev/null)" || code=000
  sha="$(jq -r 'if type == "object" and (.build_sha | type) == "string" then .build_sha else empty end' "$tmp" 2>/dev/null)" || sha=""
  rm -f "$tmp"
  [[ "$code" == "200" ]] || { _kwpre_refuse b3_unverifiable "prod /health answered http=${code}: recover web first$(_kwpre_next ', then replace (runbook, T5 exits)')"; return 1; }
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { _kwpre_refuse b3_unverifiable "prod /health carries no 40-hex build_sha: recover web first$(_kwpre_next ', then replace')"; return 1; }
  if ! git -C "$root" cat-file -e "${sha}^{commit}" 2>/dev/null; then
    git -C "$root" fetch --depth=1 --no-tags origin --end-of-options "$sha" >/dev/null 2>&1 \
      || { _kwpre_refuse b3_unverifiable "the running build ${sha} could not be fetched from origin: re-dispatch (a transient fetch); if it repeats, roll web forward to a build on main"; return 1; }
  fi
  git -C "$root" merge-base --is-ancestor "$sha" origin/main 2>/dev/null \
    || { _kwpre_refuse b3_unverifiable "the running build ${sha} is not an ancestor of origin/main (a lying or non-main /health cannot pass T5): deploy a build from main (web-platform-release.yml), then re-dispatch"; return 1; }
  git -C "$root" cat-file -e "${sha}:${KW_PRE_B3_FILE}" 2>/dev/null \
    || { _kwpre_refuse b3_absent "the running build ${sha} does not contain ${KW_PRE_B3_FILE} (B-3 is not live: B-3 is PR #13975: merge and deploy it; after a web rollback, roll web forward to a build that has it$(_kwpre_next ', then replace'))"; return 1; }
  # Live rule read, cutover pattern (git-data-cutover.yml flip preconditions): pinned host, read-only token
  # on the stdin config, identity AND state. Read by NAME (B-3 owns the id); exactly one match.
  host="${SENTRY_API_HOST:-$KW_PRE_SENTRY_HOST}"; host="${host#https://}"
  [[ "$host" == "$KW_PRE_SENTRY_HOST" ]] || { _kwpre_refuse b3_unverifiable "SENTRY_API_HOST is not the pinned org host ${KW_PRE_SENTRY_HOST}; the rule was not read"; return 1; }
  # An empty/malformed token or a bc_curl local refusal (rc 2/64/78) is a wiring fault, never the
  # bypassable b3_rule_unreadable.
  bc_ok_var SENTRY_ACTIONS_RO_TOKEN || { _kwpre_refuse b3_unverifiable "SENTRY_ACTIONS_RO_TOKEN is empty or malformed (checked locally; no Sentry call was made); set the repo secret (read-only Sentry token), then re-dispatch"; return 1; }
  tmp="$(_kwpre_tmp)" || return 1
  rc=0
  code="$(bc_curl git-data-keyward-preconditions 'Authorization:Bearer :SENTRY_ACTIONS_RO_TOKEN' -- -sS --proto =https --max-redirs 0 --max-time 20 \
            -o "$tmp" -w '%{http_code}' "https://${host}/api/0/organizations/jikigai-eu/workflows/?per_page=100&query=${KW_PRE_RULE_NAME}" 2>/dev/null)" || rc=$?
  rules="$(cat "$tmp" 2>/dev/null)"; rm -f "$tmp"
  case "$rc" in
    0) : ;;
    2|64|78) _kwpre_refuse b3_unverifiable "the Sentry rule read was refused locally (bc_curl rc=${rc}): a secret/wiring fault, not an outage; check SENTRY_ACTIONS_RO_TOKEN and that the step runs without xtrace, then re-dispatch"; return 1 ;;
    *) code=000 ;;
  esac
  [[ "$code" == "200" ]] || { _kwpre_refuse b3_rule_unreadable "the Sentry workflow list answered http=${code}: on 401/403 rotate SENTRY_ACTIONS_RO_TOKEN$(_kwpre_next '; else wait out the Sentry outage, or bypass with unpaired_replace=true (audited)')"; return 1; }
  n="$(jq -r --arg n "$KW_PRE_RULE_NAME" 'if type == "array" then ([.[] | select(.name == $n)] | length) else "x" end' <<<"$rules" 2>/dev/null)" || n=x
  case "$n" in
    0) _kwpre_refuse b3_absent "no Sentry rule named ${KW_PRE_RULE_NAME} exists: B-3 is PR #13975: merge and deploy it"; return 1 ;;
    1) : ;;
    [1-9]*) _kwpre_refuse b3_unverifiable "the Sentry rule list names ${KW_PRE_RULE_NAME} more than once: delete the stray rule in Sentry, then gh workflow run apply-sentry-infra.yml --ref main -f reason=\"restore git-data-unavailable\""; return 1 ;;
    *) _kwpre_refuse b3_rule_unreadable "the Sentry rule list is not a JSON array$(_kwpre_next ': wait out the Sentry outage, or bypass with unpaired_replace=true (audited)')"; return 1 ;;
  esac
  enabled="$(jq -r --arg n "$KW_PRE_RULE_NAME" '[.[] | select(.name == $n)][0].enabled == true' <<<"$rules" 2>/dev/null)" || enabled=false
  [[ "$enabled" == "true" ]] || { _kwpre_refuse b3_absent "the Sentry rule ${KW_PRE_RULE_NAME} is disabled: gh workflow run apply-sentry-infra.yml --ref main -f reason=\"restore git-data-unavailable\" (restores enabled = true), then re-dispatch"; return 1; }
  printf 'B-3 live: build %s contains %s; rule %s enabled\n' "$sha" "$KW_PRE_B3_FILE" "$KW_PRE_RULE_NAME"
}

# kw_pre_pin_read — prints the live primary IPv4 on stdout. rc 1 when unreadable.
kw_pre_pin_read() {
  local tmp code ip
  tmp="$(_kwpre_tmp)" || return 1
  code="$(bc_curl git-data-keyward-preconditions 'Authorization:Bearer :HCLOUD_TOKEN' -- -sS --proto =https --max-redirs 0 --max-time 20 \
            -o "$tmp" -w '%{http_code}' "$KW_PRE_IP_URL" 2>/dev/null)" || code=000
  if [[ "$code" == "200" ]]; then
    ip="$(jq -r 'if (.primary_ips | type) == "array" and (.primary_ips | length) == 1 and .primary_ips[0].name == "soleur-git-data-ipv4" then (.primary_ips[0].ip // empty) else empty end' "$tmp" 2>/dev/null)" || ip=""
  fi
  rm -f "$tmp"
  [[ "${ip:-}" =~ ^(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])(\.(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])){3}$ ]] || return 1
  printf '%s' "$ip"
}

# kw_pre_window_open_once — rc 0 only on HTTP 200 with a JSON body whose .open is the boolean true.
kw_pre_window_open_once() {
  local tmp code ok=1
  tmp="$(_kwpre_tmp)" || return 1
  code="$(curl -sS --proto =https --max-redirs 0 --max-time 15 -o "$tmp" -w '%{http_code}' "$KW_PRE_WINDOW_URL" 2>/dev/null)" || code=000
  if [[ "$code" == "200" ]] && jq -e '.open == true' "$tmp" >/dev/null 2>&1; then ok=0; fi
  rm -f "$tmp"
  return "$ok"
}

# _kwpre_sentry_audit <json-body> — POST the event with the DSN's key on the stdin config.
_kwpre_sentry_audit() {
  local dsn key shost proj code
  dsn="$(doppler secrets get SENTRY_DSN --plain -p soleur -c prd_terraform 2>/dev/null)" || return 1
  [[ "$dsn" =~ ^https://([0-9a-f]{32})@([A-Za-z0-9.-]+)/([0-9]+)$ ]] || return 1
  key="${BASH_REMATCH[1]}"; shost="${BASH_REMATCH[2]}"; proj="${BASH_REMATCH[3]}"
  printf '::add-mask::%s\n' "$key"
  code="$(printf 'header = "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=%s"\n' "$key" \
    | curl --disable --noproxy '*' -sS --proto =https --max-redirs 0 --max-time 15 -K - -o /dev/null -w '%{http_code}' \
        -H 'Content-Type: application/json' --data-raw "$1" "https://${shost}/api/${proj}/store/" 2>/dev/null)" || code=000
  [[ "$code" =~ ^2[0-9][0-9]$ ]]
}

# _kwpre_bs_audit <json-body> — POST the row to the git-data Better Stack source.
_kwpre_bs_audit() {
  local tok code
  tok="$(doppler secrets get GIT_DATA_BETTERSTACK_LOGS_TOKEN --plain -p soleur -c prd_terraform 2>/dev/null)" || return 1
  bc_ok "$tok" || return 1
  printf '::add-mask::%s\n' "$tok"
  code="$(printf 'header = "Authorization: Bearer %s"\n' "$tok" \
    | curl --disable --noproxy '*' -sS --proto =https --max-redirs 0 --max-time 15 -K - -o /dev/null -w '%{http_code}' \
        -H 'Content-Type: application/json' --data-raw "$1" "$BS_GIT_DATA_INGEST_URL" 2>/dev/null)" || code=000
  [[ "$code" =~ ^2[0-9][0-9]$ ]]
}

# kw_pre_unpaired_audit <target> <clean-reason> [window open|none] [b3_rule live|unreadable] — D3a:
# rc 0 when Sentry or Better Stack took the event. No GitHub-issue sink (the git-data jobs hold
# contents/actions read only, ADR-239); a partial delivery writes an ::error annotation, and both
# failing refuses `audit_unsent` before apply.
kw_pre_unpaired_audit() {
  local target="$1" reason="$2" win="${3:-none}" b3="${4:-live}" run_url actor run_id sev bs m s_ok=0 b_ok=0
  run_id="${GITHUB_RUN_ID:-unknown}"; [[ "$run_id" =~ ^[0-9]+$ ]] || run_id=unknown
  actor="$(printf '%s' "${GITHUB_ACTOR:-unknown}" | LC_ALL=C tr -cd 'A-Za-z0-9_.[]-' | cut -c1-40)"
  run_url="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-jikig-ai/soleur}/actions/runs/${run_id}"
  if [[ "$win" == open ]]; then m="git-data keyward replace (${target}) past an unreadable Sentry B-3 rule; prd window open"
  else m="git-data keyward UNPAIRED replace (${target}): no prd window; Doppler-only posture, slice C clock reset"; fi
  [[ "$b3" == unreadable && "$win" != open ]] && m="${m}; Sentry B-3 rule unreadable"
  sev="$(jq -nc --arg m "$m" --arg w "$win" --arg b "$b3" \
           --arg t "$target" --arg a "$actor" --arg r "$run_id" --arg u "$run_url" --arg why "$reason" \
           '{message: $m, level: "error", tags: {stage: "keyward_unpaired_replace", label: "prd", host_name: "ci", target: $t, window: $w, b3_rule: $b, actor: $a, run_id: $r, run_url: $u, reason: $why}}')"
  bs="$(jq -nc --arg m "$m" --arg w "$win" --arg b "$b3" \
           --arg t "$target" --arg a "$actor" --arg r "$run_id" --arg u "$run_url" --arg why "$reason" \
           '{message: $m, level: "error", stage: "keyward_unpaired_replace", label: "prd", host_name: "ci", target: $t, window: $w, b3_rule: $b, actor: $a, run_id: $r, run_url: $u, reason: $why}')"
  _kwpre_sentry_audit "$sev" && s_ok=1
  _kwpre_bs_audit "$bs" && b_ok=1
  if (( s_ok == 0 || b_ok == 0 )); then
    printf '::error title=keyward replace audit UNAUDITED::sentry=%s betterstack=%s for run %s (actor %s, target %s).\n' \
      "$([[ $s_ok == 1 ]] && echo sent || echo FAILED)" "$([[ $b_ok == 1 ]] && echo sent || echo FAILED)" "$run_url" "$actor" "$target"
  fi
  printf 'unpaired audit: sentry=%s betterstack=%s\n' "$s_ok" "$b_ok"
  (( s_ok + b_ok >= 1 ))
}

# kw_preconditions <git-data-host-replace|git-data-host-rotate|git-data-host-create>
kw_preconditions() {
  local target="${1-}" plan_only=false override=false reason="" first="" ip infra max interval i deadline why v
  local b3=live win=none
  case "$target" in
    git-data-host-replace|git-data-host-rotate|git-data-host-create) : ;;
    *) printf '::error::kw_preconditions: unknown target %q — a workflow wiring fault\n' "$target"; return 2 ;;
  esac
  [[ "${KW_PRE_PLAN_ONLY:-false}" == "true" ]] && plan_only=true
  [[ "${UNPAIRED_REPLACE:-false}" == "true" ]] && override=true
  max="${KW_PRE_POLL_MAX:-80}"; interval="${KW_PRE_POLL_INTERVAL_S:-15}"
  [[ "$max" =~ ^[1-9][0-9]{0,3}$ && "$interval" =~ ^(0|[1-9][0-9]{0,2})$ ]] || { echo "::error::kw_preconditions: bad poll budget"; return 2; }
  infra="${GITHUB_WORKSPACE:-.}/apps/web-platform/infra"

  # The override is validated before any read, so a typo costs nothing (no 20-minute wait to learn it).
  if [[ "$override" == true ]]; then
    reason="$(kw_pre_sanitize_reason "${UNPAIRED_REASON:-}")"
    why="$(printf '%s' "${reason#"$KW_PRE_CONFIRM"}" | tr -d '[:space:]')"
    if [[ "$reason" != "$KW_PRE_CONFIRM"* || -z "$why" || "$why" == "<why>" ]]; then
      _kwpre_refuse unpaired_reason_missing "unpaired_replace=true needs unpaired_reason starting with '${KW_PRE_CONFIRM}' followed by why (the confirm word is a typo-guard; it bypasses only no_window and b3_rule_unreadable)"
      return 1
    fi
    max=1 # D-7: an override run reads the window once
  fi

  local out
  out="$(kw_pre_assets_check "$infra")" && { printf '%s\n' "$out"; } || {
    printf '%s\n' "$out"
    if [[ "$plan_only" == true ]]; then first="${first:-asset_missing}"; else return 1; fi
  }
  out="$(kw_pre_b3_check)" && { printf '%s\n' "$out"; } || {
    printf '%s\n' "$out"
    v="$(sed -n 's/^verdict=//p' <<<"$out" | head -1)"
    if [[ "$v" == b3_rule_unreadable && "$override" == true ]]; then
      b3=unreadable; printf 'b3_rule_unreadable: bypassed by unpaired_replace=true; the audit is sent before apply\n'
    elif [[ "$plan_only" == true ]]; then first="${first:-$v}"; else return 1; fi
  }
  if ! [[ "${GITHUB_SHA:-}" =~ ^[0-9a-f]{40}$ ]] || ! ip="$(kw_pre_pin_read)"; then
    _kwpre_refuse pin_unreadable "the live primary IPv4 (hcloud_primary_ip.git_data_v4, name soleur-git-data-ipv4) could not be read from Hetzner, or GITHUB_SHA is malformed: check HCLOUD_TOKEN (Doppler prd_terraform) and that exactly one primary IP named soleur-git-data-ipv4 exists, then re-dispatch" || :
    if [[ "$plan_only" == true ]]; then first="${first:-pin_unreadable}"; ip=""; else return 1; fi
  fi
  if [[ -n "${ip:-}" ]]; then
    printf 'git-data primary IPv4 (live, Hetzner): %s\n' "$ip"
    printf 'Open the prd window from your own machine: run this helper, then run the window line it prints (it never runs it):\n'
    # lint-infra-ignore: operator-typed custody act (ADR-341, PR-D1, binding brief) — printed, never run by CI
    printf '  bun apps/keyward/bin/keyward-window-line.ts --label prd --pin-ipv4 %s --commit %s\n' "$ip" "$GITHUB_SHA"
    {
      printf '### keyward prd window (%s)\n\n```\nbun apps/keyward/bin/keyward-window-line.ts --label prd --pin-ipv4 %s --commit %s\n```\n' "$target" "$ip" "$GITHUB_SHA"
    } >> "${GITHUB_STEP_SUMMARY:-/dev/null}" 2>/dev/null || :
  fi

  if [[ "$plan_only" == true ]]; then
    local past=""
    [[ "$b3" == unreadable ]] && past=b3_rule_unreadable
    if ! kw_pre_window_open_once; then
      if [[ "$override" == true ]]; then past="${past:+$past and }no_window"; else first="${first:-no_window}"; fi
    fi
    if [[ -n "$first" ]]; then printf 'plan_only: would refuse verdict=%s\n' "$first"
    elif [[ -n "$past" ]]; then printf 'plan_only: would proceed past %s if Sentry or Better Stack takes the audit\n' "$past"
    else printf 'plan_only: would proceed\n'; fi
    return 0
  fi

  printf 'polling window-open (every %ss, up to %d reads): %s\n' "$interval" "$max" "$KW_PRE_WINDOW_URL"
  # Wall-clock bound too: a slow read (each is capped at 15 s) must not stretch 80 reads past the S9
  # 20-minute window the job's timeout budgets for.
  deadline=$(( $(date +%s) + max * interval ))
  for (( i = 1; i <= max; i++ )); do
    if (( i > 1 && interval > 0 )) && (( $(date +%s) >= deadline )); then break; fi
    if kw_pre_window_open_once; then
      printf 'window-open: open on read %d/%d\n' "$i" "$max"; win=open; break
    fi
    if (( i < max )) && [[ "$interval" != "0" ]]; then sleep "$interval"; fi
  done
  if [[ "$win" == open && "$b3" == live ]]; then printf 'verdict=ok\n'; return 0; fi
  if [[ "$override" != true ]]; then
    _kwpre_refuse no_window "no open keyward prd window within the poll. Run the printed keyward-window-line.ts command and the window line it prints, then re-dispatch; or, only if keyward is unreachable, dispatch with unpaired_replace=true and unpaired_reason='${KW_PRE_CONFIRM} <why>' (an override run reads the window once: open it before dispatching if pairing is still wanted; pages and resets slice C's clock)"
    return 1
  fi
  printf 'override decided (window=%s b3_rule=%s): sending the audit\n' "$win" "$b3"
  if kw_pre_unpaired_audit "$target" "$reason" "$win" "$b3"; then
    if [[ "$win" == open ]]; then printf 'verdict=b3_rule_bypassed\n'; return 0; fi
    printf '::warning title=keyward unpaired replace::proceeding WITHOUT a prd window (paged at stage keyward_unpaired_replace). The new host opens through Doppler only.\n'
    printf 'verdict=unpaired_override\n'
    return 0
  fi
  _kwpre_refuse audit_unsent "neither Sentry nor Better Stack took the audit: an unaudited override is refused; re-dispatch once either is reachable"
  return 1
}
