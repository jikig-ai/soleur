#!/usr/bin/env bash
# Fresh-host boot-trail reader — the ADR-128 R2/R3/R4/R5 surface, shared by BOTH
# host-provisioning dispatch jobs in .github/workflows/apply-web-platform-infra.yml:
#   * web_host_create  (apply_target=web-host-create,  #6730) — a BIRTH
#   * web_host_replace (apply_target=web-host-replace, #6969) — a REPLACE
#
# EXTRACTED, NOT REWRITTEN. This body is the byte-for-byte `run:` block that lived inline
# in web_host_create, lifted with sed rather than retyped: it is the fix that shipped for
# the web-2 dark boot (#6970), and re-keying a 230-line dense-shell incident fix by hand is
# how a fix becomes a regression.
#
# WHY A SCRIPT AND NOT A SECOND COPY. The replace path needs exactly this surface — a green
# `terraform apply` is not a green boot, and #6969 exists BECAUSE a host came up dark and
# nothing said so. Duplicating the block would have given the two copies one test between
# them: soleur-host-bootstrap-observability.test.sh AC8 pins the QUERY message literals
# against the emitters, and it pinned only the job it was written for. That is the
# "duplicated allow-set guarded by nothing" shape web-host-birth-gate.sh's own header
# records review having mutation-proved. One body, one pin, both callers.
#
# Inputs (environment):
#   WEB_HOST_KEY    the var.web_hosts key being provisioned (e.g. web-2)
#   JOB_STATUS      ${{ job.status }} — only a job that got as far as a successful apply is
#                   entitled to a dark-boot verdict
#   DISPATCH_LABEL  the apply_target name, used in log/summary prose (default web-host-create)
#   SENTRY_ACTIONS_RO_TOKEN  the org-level read-only Sentry integration token (ADR-031
#                   `actions-read-prd`), bound by the caller from the repo secret of the same
#                   name. Empty/unbound → the read is SKIPPED and NAMED (annotation + summary),
#                   never silently. No Doppler read: the previous form fetched a PERSONAL token
#                   under the canonical vendor name from `prd_terraform` (#7797 class, #7946).
#   BOOT_TRAIL_SINCE epoch seconds; events older than this are ignored (run anchor, see below)
#   GITHUB_STEP_SUMMARY  runner-provided; every summary write appends to it (REQUIRED)
#   BOOT_TRAIL_STRICT    unset/0 = the web path above, unchanged; 1 = STRICT (the bastion route,
#                   #12866); any other value is refused (verdict=skipped, exit 2)
#   BOOT_TRAIL_HOST_NAME the exact host_name tag to read in strict mode (e.g. soleur-bastion)
#   BOOT_TRAIL_HOST_ID   optional, strict mode only: the created server's numeric Hetzner id. When
#                   set, an event must ALSO carry host_id == this value. The DSN is a write key
#                   that leaves the fleet (NEXT_PUBLIC_SENTRY_DSN), so a host_name tag alone can be
#                   forged by anyone holding it; the id of the server this run created cannot.
#
# Exit: 0 on a clean boot, a skipped read, or a non-success job; 1 on a proven dark boot
# (fatal stage, or no terminal event inside the host's own boot window).
#
# STRICT MODE (#12866). The web exit code above is 0 on a SKIPPED read, so a caller cannot decide
# "ready" from it. Strict mode is for a caller that must: it reads by BOOT_TRAIL_HOST_NAME (the web
# key and its web-1 -> soleur-web-platform mapping are not consulted), an event matches only when its
# host_name tag EQUALS that name (an untagged event no longer matches), a missing or non-epoch run
# anchor is refused before any read (AP-027), and the run ends on exactly one stdout line
# `verdict=ready|not_ready|skipped` with exit 0|1|2. ready means a fresh_boot_ready for that host
# after the anchor, no fatal, and a successful job; everything else is not_ready (the boot was read
# and is not good) or skipped (it could not be read). The web callers never set the switch, and
# fresh-host-boot-trail.test.sh pins their output byte for byte.
#
# Two strict-only differences in the poll itself. (1) A failed Sentry read does not end the poll:
# strict turns "could not read" into a power-off, so one 502 mid-boot must not destroy a healthy
# birth. It is retried, and only 3 CONSECUTIVE failures (or a failure past the deadline) end on
# skipped; any 200 resets the count. (2) The deadline is BOOT_TRAIL_STRICT_DEADLINE_S, the bastion's
# own boot budget (no SOLEUR_FRESH_BOOT_WINDOW_SECONDS exists on it), not the web host's.

set +e

# REFUSE TO RUN UNDER XTRACE (#7797). Unconditional rather than a `${VAR:+x}` hatch: the
# token now arrives bound in the environment, but the refusal predates that and the cost of
# keeping it unconditional is nil, while a hatch keyed on one name is exactly the shape a
# later rename leaves stale (#7946 Guard 2). `$-` is the load-bearing arm -- bash applies an
# env-supplied SHELLOPTS or BASH_ENV before line 1, so `x` is already set by the time this runs.
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script carries a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac
# TOKEN-SHAPE GUARD for the curl stdin config channel (the argv form is gone: a bearer on curl's
# argument list is readable by every local user via /proc/<pid>/cmdline). A newline or quote in
# the token would inject a config directive, an empty one would send the request unauthenticated.
_bearer_ok() { local LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
# Prose-only. Defaulted rather than required so a caller that forgets it degrades to the
# historical wording instead of printing an empty label into the operator-facing summary.
DISPATCH_LABEL="${DISPATCH_LABEL:-web-host-create}"
# STRICT switch. A value other than unset/0/1 is refused by name: a typo must never fall back to the
# lax web path, whose exit 0 a strict caller would otherwise read as nothing at all.
strict_verdict() {  # <ready|not_ready|skipped> <reason>: the ONE verdict line, then exit 0|1|2
  echo "boot-trail strict: $2"
  echo "verdict=$1"
  case "$1" in ready) exit 0 ;; not_ready) exit 1 ;; *) exit 2 ;; esac
}
case "${BOOT_TRAIL_STRICT:-0}" in
  0) BT_STRICT=0 ;;
  1) BT_STRICT=1 ;;
  *) strict_verdict skipped "BOOT_TRAIL_STRICT='${BOOT_TRAIL_STRICT}' is not 0 or 1; refusing to guess a mode" ;;
esac
# RUN ANCHOR (#6969 review). Sentry is queried with statsPeriod=1h and host attribution is by
# host_name, which is IDENTICAL for a destroyed host and its replacement (soleur-<key>). Without
# a lower bound, iteration 1 reads the PREDECESSOR's terminal event: a healthy predecessor
# yields TERMINAL=complete and a GREEN run with the replacement's boot never verified — #6969's
# originating incident, re-created inside the mechanism built to prevent it. Structural to
# REPLACE; a birth has no same-named predecessor, which is why the inline original lacked it.
# Callers stamp this immediately before `terraform apply`. Unset/0 disables the bound, which
# preserves the pre-extraction behaviour for any caller that has not been updated.
BOOT_TRAIL_SINCE="${BOOT_TRAIL_SINCE:-0}"
# Every jq program below takes it as `--argjson since`; a non-numeric value makes each of them
# fail and the trail read nothing while looking like "no events". Refuse it by name instead.
SINCE_OK=1
[[ "$BOOT_TRAIL_SINCE" =~ ^[0-9]+$ ]] || SINCE_OK=0
# R3-adjacent, re-decided in #7946: the token is BOUND by the workflow from the repo secret
# SENTRY_ACTIONS_RO_TOKEN (a `secrets.*` binding is masked by Actions itself, in the log and
# in the summary file, so no `::add-mask::` here). The silent-dark class R3 was written
# against -- a step reading an UNSET repo secret self-skips and nobody notices -- is closed
# on the other side now: the unbound case is NAMED below on two channels, and the
# observability suite asserts BOTH provisioning jobs bind the secret. Org and project are
# literals: they were read from Doppler only because the token was, and Rule D pins them
# against these same literals regardless.
readonly SENTRY_ORG="jikigai-eu"
readonly SENTRY_PROJECT="web-platform"
# (#8651) IMAGE ORIGIN — which registry served a fresh web boot. Read SERVER-SIDE from the org
# events endpoint with explicit `dataset=errors`, filtered on host_name + stage over 14 days:
# the unfiltered 1h/100-event read below is on a SHARED project and a healthy boot's early
# `app_zot` falls off both its page and its printed 8-event slice. Measured 2026-09-23 against
# jikigai-eu before the explicit-dataset migration: the endpoint honours `stage:[a,b]`,
# `host_name:` and `message:"…"` (the project endpoint the loop uses ignores `message:` — R4
# below); that measurement is filter-syntax evidence, not a fresh live measurement of the
# post-migration dataset. Prints "stage=<s> host=<h> time=<iso Z> detail=<d>" for the
# newest match at/after <since-epoch> ("stage=none …" when there is none); on a non-200, a
# non-array answer or a FULL page it prints the reason and returns 2 — never a bare miss.
# One script-owned tempfile, removed by the EXIT trap: origin_query runs inside $(…), so a
# per-call mktemp there would leak whenever the subshell died between allocation and its rm.
ORIGIN_TMP=$(mktemp 2>/dev/null) || ORIGIN_TMP=""
EVENTS_TMP=$(mktemp 2>/dev/null) || EVENTS_TMP=""
trap '[[ -z "$ORIGIN_TMP" ]] || rm -f "$ORIGIN_TMP"; [[ -z "$EVENTS_TMP" ]] || rm -f "$EVENTS_TMP"' EXIT
origin_query() {  # <query> [since-epoch]
  local enc code tmp="$ORIGIN_TMP"
  [[ -n "$tmp" ]] || { echo "mktemp failed"; return 2; }
  _bearer_ok "${SENTRY_ACTIONS_RO_TOKEN:-}" || { echo "SENTRY_ACTIONS_RO_TOKEN failed the token-shape check"; return 2; }
  enc=$(printf '%s' "$1" | jq -sRr @uri)
  code=$(curl --disable --noproxy '*' -s --max-time 20 -o "$tmp" -w '%{http_code}' --config - \
    "https://de.sentry.io/api/0/organizations/${SENTRY_ORG}/events/?dataset=errors&query=project%3A${SENTRY_PROJECT}%20${enc}&statsPeriod=14d&per_page=100&sort=-timestamp&field=timestamp&field=stage&field=host_name&field=detail" 2>/dev/null \
    < <(printf 'header = "Authorization: Bearer %s"\n' "$SENTRY_ACTIONS_RO_TOKEN") || echo 000)
  if [[ "$code" != "200" ]] || ! jq -e '(.data | type) == "array"' "$tmp" >/dev/null 2>&1; then
    echo "HTTP ${code} or no data array"; return 2
  fi
  if [[ "$(jq '.data | length' "$tmp")" -ge 100 ]]; then
    echo "full page (100/100) — truncated, the newest match may be missing"; return 2
  fi
  # The projection's own failure is TRANSIENT too: a jq error (a non-string timestamp, a
  # non-numeric since) printed nothing and returned rm's 0 — read downstream as an empty verdict.
  local out rc=0
  out=$(jq -r --argjson since "${2:-0}" '
    [ .data[] | ((.timestamp // "") | sub("\\+00:00$"; "Z") | sub("\\.[0-9]+Z$"; "Z")) as $t
      | select($since <= 0 or (($t | fromdateiso8601?) // 0) >= $since) | . + {t: $t} ][0]
    | if . == null then "stage=none host=- time=- detail=-"
      else "stage=\(.stage // "?") host=\(.host_name // "?") time=\(.t) detail=\(.detail // "")" end' "$tmp" 2>/dev/null) || rc=$?
  if [[ "$rc" -ne 0 || "$out" != stage=* ]]; then echo "event projection failed (jq rc=${rc})"; return 2; fi
  printf '%s\n' "$out"
}
readonly ORIGIN_Q_STAGES='stage:[app_zot,app_ghcr_served,app_ghcr_fallback]'
# `--image-origin <host_name>`: query-only mode (no summary file, no poll) — the discoverability
# command in the #8651 plan and the evidence read of scripts/followthroughs/web-fresh-boot-zot-8651.sh.
# Prints `image-origin: …` and `seed-fatal: …` (newest `soleur-hostscript-seed failed` for the
# host). Exit 0 = an origin event exists, 1 = none in the window, 2 = TRANSIENT (unbound token,
# unreadable Sentry, truncated page, bad host argument) — never a confident "nothing found".
if [[ "${1:-}" == "--image-origin" ]]; then
  IO_HOST="${2:-}"
  if [[ ! "$IO_HOST" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then echo "TRANSIENT: --image-origin needs a host_name ([a-z0-9-]), got '${IO_HOST}'"; exit 2; fi
  if [[ "$SINCE_OK" != 1 ]]; then echo "TRANSIENT: BOOT_TRAIL_SINCE='${BOOT_TRAIL_SINCE}' is not an epoch"; exit 2; fi
  if [[ -z "${SENTRY_ACTIONS_RO_TOKEN:-}" ]]; then echo "TRANSIENT: SENTRY_ACTIONS_RO_TOKEN is not bound — the image origin was NOT read (this is not 'nothing found')"; exit 2; fi
  if ! _bearer_ok "$SENTRY_ACTIONS_RO_TOKEN"; then echo "TRANSIENT: SENTRY_ACTIONS_RO_TOKEN failed the token-shape check — the image origin was NOT read (this is not 'nothing found')"; exit 2; fi
  IO=$(origin_query "host_name:${IO_HOST} ${ORIGIN_Q_STAGES}" "${BOOT_TRAIL_SINCE:-0}") || { echo "TRANSIENT: image-origin read failed: ${IO}"; exit 2; }
  SF=$(origin_query "host_name:${IO_HOST} message:\"soleur-hostscript-seed failed\"" "${BOOT_TRAIL_SINCE:-0}") || { echo "TRANSIENT: seed-fatal read failed: ${SF}"; exit 2; }
  echo "image-origin: ${IO}"
  echo "seed-fatal: ${SF}"
  [[ "$IO" == stage=none* ]] && exit 1
  exit 0
fi
if [[ "$BT_STRICT" == 1 ]]; then
  if [[ ! "${BOOT_TRAIL_HOST_NAME:-}" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
    strict_verdict skipped "BOOT_TRAIL_HOST_NAME='${BOOT_TRAIL_HOST_NAME:-}' is not a host name ([a-z0-9-]); nothing was read"
  fi
  # A missing anchor is refused, not warned: membership over a same-named predecessor's events is
  # exactly what the anchor excludes (AP-027), and strict mode exists to be the arm that cannot pass.
  if [[ "$SINCE_OK" != 1 || "$BOOT_TRAIL_SINCE" == "0" ]]; then
    strict_verdict skipped "BOOT_TRAIL_SINCE='${BOOT_TRAIL_SINCE}' is not a set epoch anchor; nothing was read"
  fi
  # Validated before it is interpolated into a jq program below: digits only.
  if [[ -n "${BOOT_TRAIL_HOST_ID:-}" && ! "$BOOT_TRAIL_HOST_ID" =~ ^[0-9]+$ ]]; then
    strict_verdict skipped "BOOT_TRAIL_HOST_ID='${BOOT_TRAIL_HOST_ID}' is not a numeric server id; nothing was read"
  fi
  # Prose only: the label the summary prints. Host matching below uses BOOT_TRAIL_HOST_NAME.
  WEB_HOST_KEY="${WEB_HOST_KEY:-$BOOT_TRAIL_HOST_NAME}"
fi
if [[ "$SINCE_OK" != 1 ]]; then
  echo "::error::BOOT_TRAIL_SINCE='${BOOT_TRAIL_SINCE}' is not an epoch — the boot-trail read did NOT run (this is NOT a 'host emitted nothing' result)."
  exit 0
elif [[ "$BOOT_TRAIL_SINCE" != "0" ]]; then
  echo "boot-trail: ignoring events older than epoch ${BOOT_TRAIL_SINCE} (run anchor)"
else
  echo "boot-trail: NO run anchor set — a same-named predecessor's terminal event can be read as this host's. Callers should export BOOT_TRAIL_SINCE."
fi
# Echo to the LOG as well as the summary so
# `gh run view <id> --log | grep 'fresh-host Sentry pointer'` works.
echo "${DISPATCH_LABEL} ${WEB_HOST_KEY:-?} — fresh-host Sentry pointer (job=${JOB_STATUS})"
{
  echo "## ${DISPATCH_LABEL} ${WEB_HOST_KEY:-?} — fresh-host Sentry pointer (best-effort)"
  echo ""
  if [[ "${JOB_STATUS}" == "success" ]]; then
    echo "Apply succeeded. The trail below should show the probe fired and the last-reached stage (expect \`cloud_init_complete\` on a healthy fresh boot). An apply can succeed while the boot dies — that is what this read is for."
  else
    echo "The job failed. If the host was created and its boot aborted, a breadcrumb/fatal below names the last-reached stage."
  fi
  if [[ "$BT_STRICT" == 1 ]]; then
    echo "_Strict: only events whose host_name tag equals \`${BOOT_TRAIL_HOST_NAME}\`${BOOT_TRAIL_HOST_ID:+ and whose host_id tag equals \`${BOOT_TRAIL_HOST_ID}\`}, after the run anchor, are read._"
  else
    echo "_Best-effort: the host id is unknown to the runner, so this matches on message + a recent window — it may show an unrelated host or be empty._"
  fi
} >> "$GITHUB_STEP_SUMMARY"
if [[ -z "${SENTRY_ACTIONS_RO_TOKEN:-}" ]]; then
  # ONE sentence on BOTH channels: an annotation is reachable from `gh run view --log`, a
  # step summary is not; the summary is what the operator reads. A successful apply whose
  # boot verdict cannot be read is an ERROR annotation (the read was the point of the step);
  # a failed job gets a warning (there may be no host to read). Exit 0 either way -- a
  # skipped read is not a proven dark boot, and this step must never fail an apply.
  msg="Sentry read skipped — SENTRY_ACTIONS_RO_TOKEN is not bound in this step's env (repo secret absent or workflow env not wired); the auto-read did NOT run. This is NOT a 'host emitted nothing' result."
  level=warning
  [[ "${JOB_STATUS}" == "success" ]] && level=error
  echo "::${level}::${WEB_HOST_KEY:-?}: ${msg}"
  echo "_${msg}_" | tee -a "$GITHUB_STEP_SUMMARY"
  [[ "$BT_STRICT" == 1 ]] && strict_verdict skipped "the Sentry token is not bound (unbound token)"
  exit 0
fi
if ! _bearer_ok "$SENTRY_ACTIONS_RO_TOKEN"; then
  # Bound but unusable (a newline, quote or space would inject a curl config directive). Same
  # contract as the unbound arm: a skipped read is NAMED on both channels and never fails the
  # apply, and it is not a 'host emitted nothing' result. The token itself is never echoed.
  msg="Sentry read skipped — SENTRY_ACTIONS_RO_TOKEN failed the token-shape check (unexpected characters); the auto-read did NOT run. This is NOT a 'host emitted nothing' result."
  level=warning
  [[ "${JOB_STATUS}" == "success" ]] && level=error
  echo "::${level}::${WEB_HOST_KEY:-?}: ${msg}"
  echo "_${msg}_" | tee -a "$GITHUB_STEP_SUMMARY"
  [[ "$BT_STRICT" == 1 ]] && strict_verdict skipped "the Sentry token failed the token-shape check"
  exit 0
fi
# Lockstep with the emit MESSAGE literals in soleur-host-bootstrap.sh and
# cloud-init.yml. Keep byte-identical or
# apps/web-platform/infra/soleur-host-bootstrap-observability.test.sh (AC8) fails
# — that test checks BOTH directions, so a rename on either side goes red here
# rather than silently making this query match nothing.
QUERY='message:"soleur-hostscript-seed failed" OR message:"soleur-host-bootstrap failed" OR message:"soleur-host-bootstrap complete" OR message:"soleur-cloud-init boot stage" OR message:"app image served"'
# R4: the /projects/{org}/{proj}/events/ endpoint IGNORES the `message:` search
# prefix — a message:"x" query returns 0 even for events that provably exist
# (verified against a known event id: bare full-text = 1 hit, message:"x" = 0).
# So fetch RECENT events UNFILTERED and match client-side with a regex DERIVED
# from QUERY (single source, no drift). Passing query=$QUERY here would produce a
# confident, wrong "the host emitted nothing".
MSG_RE=$(printf '%s' "$QUERY" | grep -oE 'message:"[^"]+"' | sed -E 's/message:"([^"]+)"/\1/' | paste -sd'|' -)
# An empty MSG_RE (QUERY reshaped so the extraction yields nothing) would make jq
# test("") match EVERY event and list arbitrary ones as boot stages. Refuse.
if [[ -z "$MSG_RE" ]]; then
  echo "_Sentry query skipped: QUERY message-literal extraction produced an empty regex — refusing to match-all (would mislabel arbitrary events as boot stages)._" | tee -a "$GITHUB_STEP_SUMMARY"
  [[ "$BT_STRICT" == 1 ]] && strict_verdict skipped "the QUERY message-literal extraction was empty"
  exit 0
fi
# POLLED, not sampled once. The earlier form issued a single curl immediately
# after `terraform apply` returned — and the signal it looks for cannot exist yet.
# `cloud_init_complete` is the last line of the cloud-init terminal runcmd BLOCK — but
# NOT the last event the host emits: `soleur-fresh-boot-ready` runs after it (#6995).
# Read "last" here as "the end of the block", never as "the newest event"; the terminal
# test below is membership for exactly that reason.
# (anchor: `soleur-boot-emit cloud_init_complete info` in cloud-init.yml — cited by
# content, not by line number, because THIS change shifts it. The previous `:825 of
# 835` coordinate was CORRECT on main; a content anchor is used so the next edit does
# not silently rot it) and the host's own declared budget is
# SOLEUR_FRESH_BOOT_WINDOW_SECONDS (900 then; soleur-host-bootstrap.sh). So on a HEALTHY
# birth the single read landed in the no-match branch and printed "the host
# genuinely emitted nothing" — which is byte-identical to what a genuinely dark
# host produces. The step satisfied ADR-128 R2's letter while inverting its purpose:
# it could not discriminate the two states it exists to tell apart.
#
# COST OF THIS POLL, stated on its own terms — a shared script must not name one caller's
# timeout-minutes. BOOT_TRAIL_DEADLINE_S is the host's SOLEUR_FRESH_BOOT_WINDOW_SECONDS plus 60 s
# (both grew 240 s for the one kernel-settle reboot, #12008); kernel-currency.test.sh pins the two
# together and computes every caller's worst case from these literals: the deadline, then CC_GRACE
# once cloud_init_complete is seen, then one more iteration (30 s sleep + the 20 s curl bound).
# Terminal states end the poll early, so a healthy boot usually returns well under the budget.
BOOT_TRAIL_DEADLINE_S=1200
# STRICT (the bastion, #12866): its own budget. The bastion runs the same bounded apt loops and one
# kernel-settle reboot as a web host plus a post-settle apt pass through the loaded egress chain, and
# has no SOLEUR_FRESH_BOOT_WINDOW_SECONDS of its own; a healthy slow boot must not be powered off at
# the web deadline. kernel-currency.test.sh reads this literal for bastion_host_create's budget row.
BOOT_TRAIL_STRICT_DEADLINE_S=1500
[[ "$BT_STRICT" == 1 ]] && BOOT_TRAIL_DEADLINE_S="$BOOT_TRAIL_STRICT_DEADLINE_S"
# The step is `if: always()`, so it also runs when the APPLY failed — and then
# there may be no host at all. Polling the full deadline for a host that was never
# created would turn every failed apply into a 20-minute red run for no signal.
# On a failed job: read ONCE, report whatever partial boot trail exists, and never
# fail the step (the job is already failing, and a second ::error:: would obscure
# the real cause). Only a job that got as far as a successful apply is entitled to
# a dark-boot verdict.
if [[ "${JOB_STATUS}" == "success" ]]; then
  DEADLINE=$(( SECONDS + BOOT_TRAIL_DEADLINE_S ))
else
  DEADLINE=$SECONDS
fi
# (#6969) Host attribution. This is a SHARED Sentry project, so "the last boot-stage
# event" was previously whichever host emitted most recently — the ambiguity that made
# the web-2 dark boot require a separate Hetzner API lookup to resolve host_id
# 155488316 into a name. Mirrors server.tf's host_name expression exactly.
if [[ "$BT_STRICT" == 1 ]]; then
  EXPECT_HOST="$BOOT_TRAIL_HOST_NAME"
elif [[ "${WEB_HOST_KEY}" == "web-1" ]]; then
  EXPECT_HOST="soleur-web-platform"
else
  EXPECT_HOST="soleur-${WEB_HOST_KEY}"
fi
# A MISSING host_name matches (an image predating #6969 emits none, and dropping those
# events would make this gate blind rather than precise); a PRESENT-but-different one
# does not. So the filter can only ever exclude events provably from another host.
JQ_HOSTDEF='def hostok($eh): ([ (.tags // [])[]? | select(.key=="host_name") | .value ][0]) as $hn | ($hn == null or $hn == "" or $hn == $eh);
def sincok($s): if $s <= 0 then true else ((.dateCreated // "") | if . == "" then false else (((sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601?) // 0) >= $s) end) end;'
# STRICT: the tag must be PRESENT and EQUAL. A later def of the same name and arity shadows the lax
# one for every program below, so the web text above stays byte-identical.
if [[ "$BT_STRICT" == 1 ]]; then
  JQ_HOSTDEF="${JQ_HOSTDEF}"'
def hostok($eh): ([ (.tags // [])[]? | select(.key=="host_name") | .value ][0]) as $hn | ($hn != null and $hn == $eh);'
  # With the created server's id (digits only, validated above), host_id must match too.
  if [[ -n "${BOOT_TRAIL_HOST_ID:-}" ]]; then
    JQ_HOSTDEF="${JQ_HOSTDEF}"'
def hostok($eh): ([ (.tags // [])[]? | select(.key=="host_name") | .value ][0]) as $hn | ([ (.tags // [])[]? | select(.key=="host_id") | .value ][0]) as $hi | ($hn != null and $hn == $eh and $hi == "'"${BOOT_TRAIL_HOST_ID}"'");'
  fi
fi
STRICT_READ_FAILS=0
TERMINAL=""
# (#6995) `cloud_init_complete` is necessary but NOT sufficient — see the terminal block.
# CC_SEEN records when the marker first appeared; CC_GRACE must exceed the 180s
# `timeout 180 sh -c 'soleur-vector-install'` that sits between the marker and the
# readiness verdict, or the fallback fires before the verdict can arrive.
CC_SEEN=""
CC_GRACE="${SOLEUR_BOOT_TRAIL_CC_GRACE:-210}"
LAST_STAGE=""
LAST_DETAIL=""
LAST_HOST=""
FATAL_DETAIL=""
FATAL_STAGE=""
RETRIED=""
RETRY_DETAIL=""
TOTAL=0
while :; do
  # The events file is the script-owned EVENTS_TMP (mktemp, EXIT-trap removed), not a fixed /tmp
  # name: a fixed name is a pure function of the script, so concurrent runs share it.
  HTTP=$(curl --disable --noproxy '*' -s --max-time 20 -G -o "${EVENTS_TMP:-/dev/null}" -w '%{http_code}' --config - \
    --data-urlencode "per_page=100" \
    --data-urlencode "statsPeriod=1h" \
    --data-urlencode "sort=-timestamp" \
    "https://de.sentry.io/api/0/projects/${SENTRY_ORG}/${SENTRY_PROJECT}/events/" 2>/dev/null \
    < <(printf 'header = "Authorization: Bearer %s"\n' "$SENTRY_ACTIONS_RO_TOKEN") || echo "000")
  RESP=$(cat "${EVENTS_TMP:-/dev/null}" 2>/dev/null || echo "")
  if [[ "$HTTP" != "200" ]] || ! echo "$RESP" | jq -e 'type == "array"' >/dev/null 2>&1; then
    # STRICT: retry a failed read (see the header); 3 in a row, or one past the deadline, ends it.
    if [[ "$BT_STRICT" == 1 ]]; then
      STRICT_READ_FAILS=$((STRICT_READ_FAILS + 1))
      if (( STRICT_READ_FAILS < 3 && SECONDS < DEADLINE )); then
        echo "boot-trail strict: Sentry read failed (HTTP ${HTTP}), ${STRICT_READ_FAILS} in a row; retrying in 30s"
        sleep 30
        continue
      fi
    fi
    echo "::warning::fresh-host Sentry read FAILED (HTTP ${HTTP}) — the auto-read did NOT run; this is NOT a 'host emitted nothing' result."
    echo "_Sentry query FAILED (HTTP ${HTTP}) — the auto-read did NOT run; this is NOT a 'host emitted nothing' result. $(echo "$RESP" | jq -r '.detail // empty' 2>/dev/null | tr '\n' ' ' | head -c 160)_" | tee -a "$GITHUB_STEP_SUMMARY"
    [[ "$BT_STRICT" == 1 ]] && strict_verdict skipped "the Sentry read failed (HTTP ${HTTP}), ${STRICT_READ_FAILS} consecutive failure(s)"
    exit 0
  fi
  STRICT_READ_FAILS=0
  # TRUNCATION GUARD. This is a SHARED project (web-1 traffic, app errors,
  # host_metrics), so a full page is not evidence of anything: the fresh host's
  # events may simply be past the cap. "genuinely emitted nothing" is only sayable
  # when the window was not truncated.
  TOTAL=$(echo "$RESP" | jq 'length' 2>/dev/null || echo 0)
  # (#6969) host-scoped selection, and carry the detail/host_name alongside the stage —
  # the whole point of the new channel is that the RUN can name the cause, so these
  # must be SELECTED here, not merely printed in the trail below. The jq programs stay
  # SINGLE-quoted (host matching rides in a concatenated `def`) so the `test($re)`
  # literal the observability suite's AC16 pins stays byte-identical.
  LAST_STAGE=$(echo "$RESP" | jq -r --arg re "$MSG_RE" --arg eh "$EXPECT_HOST" --argjson since "${BOOT_TRAIL_SINCE:-0}" "$JQ_HOSTDEF"'
    [ .[] | select(((.message // .title) // "") | test($re)) | select(hostok($eh)) | select(sincok($since))
          | ([ (.tags // [])[]? | select(.key=="stage") | .value ][0] // "?") ][0] // ""' 2>/dev/null || echo "")
  LAST_DETAIL=$(echo "$RESP" | jq -r --arg re "$MSG_RE" --arg eh "$EXPECT_HOST" --argjson since "${BOOT_TRAIL_SINCE:-0}" "$JQ_HOSTDEF"'
    [ .[] | select(((.message // .title) // "") | test($re)) | select(hostok($eh)) | select(sincok($since))
          | ([ (.tags // [])[]? | select(.key=="detail") | .value ][0] // "") ][0] // ""' 2>/dev/null || echo "")
  LAST_HOST=$(echo "$RESP" | jq -r --arg re "$MSG_RE" --arg eh "$EXPECT_HOST" --argjson since "${BOOT_TRAIL_SINCE:-0}" "$JQ_HOSTDEF"'
    [ .[] | select(((.message // .title) // "") | test($re)) | select(hostok($eh)) | select(sincok($since))
          | ([ (.tags // [])[]? | select(.key=="host_name") | .value ][0] // "") ][0] // ""' 2>/dev/null || echo "")
  # A retry that SUCCEEDED still names a real fault; without this its cause is buried
  # in a green run's collapsed summary and is seen by no one.
  if echo "$RESP" | jq -e --arg re "$MSG_RE" --arg eh "$EXPECT_HOST" --argjson since "${BOOT_TRAIL_SINCE:-0}" "$JQ_HOSTDEF"'
    [ .[] | select(((.message // .title) // "") | test($re)) | select(hostok($eh)) | select(sincok($since))
          | select([ (.tags // [])[]? | select(.key=="stage") | .value ][0] == "doppler_retry") ] | length > 0' >/dev/null 2>&1; then
    RETRIED="yes"
    # Capture the RETRY event's OWN detail. Using LAST_DETAIL here would be structurally
    # always-empty: it is [0] of the newest-first list, and this branch is only reached
    # when the newest event is cloud_init_complete, which has no per-stage detail file.
    # The annotation would then reliably print "Detail: <none>" — the retry's cause
    # discarded by the very line whose stated purpose is to surface it.
    RETRY_DETAIL=$(echo "$RESP" | jq -r --arg re "$MSG_RE" --arg eh "$EXPECT_HOST" --argjson since "${BOOT_TRAIL_SINCE:-0}" "$JQ_HOSTDEF"'
      [ .[] | select(((.message // .title) // "") | test($re)) | select(hostok($eh)) | select(sincok($since))
            | select([ (.tags // [])[]? | select(.key=="stage") | .value ][0] == "doppler_retry")
            | ([ (.tags // [])[]? | select(.key=="detail") | .value ][0] // "") ][0] // ""' 2>/dev/null || echo "")
  fi
  # Terminal = the host finished, or died. Either ends the wait; only one is good.
  #
  # (#6995) FATAL IS TESTED FIRST, and `complete` is a MEMBERSHIP test, not a recency
  # test. Both halves are load-bearing:
  #
  #   * MEMBERSHIP, not recency. `cloud_init_complete` is NOT the last event a healthy
  #     boot emits — `soleur-fresh-boot-ready` fires AFTER it (by its own contract:
  #     "the LAST first-boot cloud-init item, AFTER the app binds :80/:3000"). The old
  #     `[[ "$LAST_STAGE" == "cloud_init_complete" ]]` asked "is the NEWEST event the
  #     success marker" and so failed on exactly the healthy case: run 30259798197
  #     emitted cloud_init_complete at 11:05:58 and fresh_boot_ready at 11:06:03, and
  #     the gate declared the host DARK 960s later while printing cloud_init_complete
  #     in its own trail. This could not fire before #6981 — every prior boot died at
  #     doppler_download, so nothing had ever followed the success marker.
  #   * FATAL FIRST. Under recency, a fatal arriving after completion won because it
  #     was newest. Membership alone would let `complete` mask it — fail-OPEN on a
  #     boot-health gate. Testing fatal first keeps the failure direction WITHIN one
  #     response; the grace below is what handles a fatal that has not ARRIVED yet.
  #
  # `cloud_init_complete` IS NECESSARY BUT NOT SUFFICIENT — do not break on it. It is
  # emitted at cloud-init.yml's `soleur-boot-emit cloud_init_complete info`, and the
  # DEFINITIVE verdict comes later, from `soleur-fresh-boot-ready`, which emits either
  # `fresh_boot_ready` (info) or `fresh_boot_not_ready_<reason>` (FATAL — the #6538 dark
  # signal, e.g. vector not active). Between them sits `timeout 180 sh -c
  # 'soleur-vector-install'`, so the verdict lands 0-180s after the marker while this
  # loop polls every 30s. Breaking on the marker would report "booted clean" BEFORE the
  # readiness check ran — and because the pre-#6995 recency test made this branch
  # effectively unreachable, that hole was dormant until the membership fix promoted it
  # to the DEFAULT path. So: prefer the readiness verdict, and fall back to the marker
  # only after a grace exceeding the vector-install ceiling. The fallback is deliberate —
  # a lost readiness event (Sentry egress hiccup) must not manufacture a dark verdict on
  # a host that demonstrably finished cloud-init.
  #
  # Membership is safe here ONLY because of the run anchor (`sincok`): events predating
  # this run's stamped epoch are already excluded, so a PREDECESSOR's cloud_init_complete
  # cannot satisfy it. Without the anchor this test would be the #6969 same-named-host
  # bug in a new place. Do not weaken one without re-reading the other.
  if echo "$RESP" | jq -e --arg re "$MSG_RE" --arg eh "$EXPECT_HOST" --argjson since "${BOOT_TRAIL_SINCE:-0}" "$JQ_HOSTDEF"'[.[] | select(((.message // .title) // "") | test($re)) | select(hostok($eh)) | select(sincok($since)) | select((.tags // [])[]? | select(.key=="level") | .value == "fatal")] | length > 0' >/dev/null 2>&1; then
    FATAL_STAGE=$(echo "$RESP" | jq -r --arg re "$MSG_RE" --arg eh "$EXPECT_HOST" --argjson since "${BOOT_TRAIL_SINCE:-0}" "$JQ_HOSTDEF"'
      [ .[] | select(((.message // .title) // "") | test($re)) | select(hostok($eh)) | select(sincok($since))
            | select((.tags // [])[]? | select(.key=="level") | .value == "fatal")
            | ([ (.tags // [])[]? | select(.key=="stage") | .value ][0] // "?") ][0] // ""' 2>/dev/null || echo "")
    FATAL_DETAIL=$(echo "$RESP" | jq -r --arg re "$MSG_RE" --arg eh "$EXPECT_HOST" --argjson since "${BOOT_TRAIL_SINCE:-0}" "$JQ_HOSTDEF"'
      [ .[] | select(((.message // .title) // "") | test($re)) | select(hostok($eh)) | select(sincok($since))
            | select((.tags // [])[]? | select(.key=="level") | .value == "fatal")
            | ([ (.tags // [])[]? | select(.key=="detail") | .value ][0] // "") ][0] // ""' 2>/dev/null || echo "")
    TERMINAL="fatal"; break
  fi
  if echo "$RESP" | jq -e --arg re "$MSG_RE" --arg eh "$EXPECT_HOST" --argjson since "${BOOT_TRAIL_SINCE:-0}" "$JQ_HOSTDEF"'[.[] | select(((.message // .title) // "") | test($re)) | select(hostok($eh)) | select(sincok($since)) | select([ (.tags // [])[]? | select(.key=="stage") | .value ][0] == "fresh_boot_ready")] | length > 0' >/dev/null 2>&1; then TERMINAL="complete"; break; fi
  if echo "$RESP" | jq -e --arg re "$MSG_RE" --arg eh "$EXPECT_HOST" --argjson since "${BOOT_TRAIL_SINCE:-0}" "$JQ_HOSTDEF"'[.[] | select(((.message // .title) // "") | test($re)) | select(hostok($eh)) | select(sincok($since)) | select([ (.tags // [])[]? | select(.key=="stage") | .value ][0] == "cloud_init_complete")] | length > 0' >/dev/null 2>&1; then
    if [[ -z "$CC_SEEN" ]]; then
      CC_SEEN=$SECONDS
      echo "boot-trail: cloud_init_complete seen; waiting up to ${CC_GRACE}s for the soleur-fresh-boot-ready verdict (it emits fresh_boot_ready info, or fresh_boot_not_ready_<reason> FATAL, after vector-install)"
    fi
    if (( SECONDS - CC_SEEN >= CC_GRACE )); then TERMINAL="complete_no_readiness"; break; fi
  fi
  # (#8651) Not while inside the cloud_init_complete grace: a host that reached the marker just
  # before the deadline finished cloud-init, and calling it DARK is false. CC_GRACE bounds this.
  if (( SECONDS >= DEADLINE )) && [[ -z "$CC_SEEN" ]]; then TERMINAL="timeout"; break; fi
  sleep 30
done
{
  if [[ "$TOTAL" -ge 100 ]]; then
    echo "_NOTE: the recent-events page came back FULL (100/100) on a SHARED project — this window is truncated, so an absence below is NOT proof the host emitted nothing._"
  fi
} | tee -a "$GITHUB_STEP_SUMMARY"
if [[ -n "$LAST_STAGE" ]]; then
  echo "$RESP" | jq -r --arg re "$MSG_RE" --arg eh "$EXPECT_HOST" --argjson since "${BOOT_TRAIL_SINCE:-0}" "$JQ_HOSTDEF"'
    [.[] | select(((.message // .title) // "") | test($re)) | select(hostok($eh)) | select(sincok($since))] | .[0:8][]
    | ( [ (.tags // [])[]? | select(.key=="stage") | .value ][0] // "?" ) as $stage
    | ( [ (.tags // [])[]? | select(.key=="host_name") | .value ][0] // "?" ) as $hn
    | ( [ (.tags // [])[]? | select(.key=="detail") | .value ][0] // "" ) as $d
    | "- `\((.message // .title) // "?")` — stage=`\($stage)` host=`\($hn)` (\(.dateCreated // "?"))"
      + (if $d == "" then "" else "\n  - detail: `\($d)`" end)
  ' | tee -a "$GITHUB_STEP_SUMMARY" 2>/dev/null || true
fi
# (#8651) The image-origin line, OUTSIDE the 8-event slice above (a healthy boot's `app_zot` is
# early and falls off it). Informational: it never changes the verdict — fresh_boot_ready stays
# the sole green. Bounded by the run anchor so a predecessor's origin cannot be read as this boot's.
# Not in strict mode: the bastion pulls no image, so its origin is not a fact to read.
if [[ -n "$EXPECT_HOST" && "$BT_STRICT" != 1 ]]; then
  if IO_LINE=$(origin_query "host_name:${EXPECT_HOST} ${ORIGIN_Q_STAGES}" "${BOOT_TRAIL_SINCE:-0}"); then
    echo "- image-origin (\`${EXPECT_HOST}\`, since run anchor): \`${IO_LINE}\`" | tee -a "$GITHUB_STEP_SUMMARY"
  else
    echo "- image-origin read FAILED (${IO_LINE}) — which registry served this boot is UNKNOWN, not 'none'." | tee -a "$GITHUB_STEP_SUMMARY"
  fi
fi
case "$TERMINAL" in
  complete|complete_no_readiness)
    # (#6995) Guarded like the two negative terminals below. `complete` was the ONLY
    # terminal without a JOB_STATUS check, so a run that failed before its apply could
    # still print "the host booted clean" about a trail that belongs to the predecessor.
    # Membership widened that (any in-window marker satisfies it, where recency needed
    # the newest), so the asymmetry had to go.
    if [[ "${JOB_STATUS}" != "success" ]]; then
      echo "_A clean boot trail was surfaced, but this job did not complete its apply — the trail above may belong to an earlier attempt or another host, so no boot verdict is drawn._" | tee -a "$GITHUB_STEP_SUMMARY"
      [[ "$BT_STRICT" == 1 ]] && strict_verdict not_ready "the job did not succeed (job=${JOB_STATUS})"
      exit 0
    fi
    if [[ "$TERMINAL" == "complete_no_readiness" ]]; then
      # cloud_init_complete observed, but soleur-fresh-boot-ready never reported within
      # the grace. NOT treated as dark: the host demonstrably finished cloud-init, and a
      # lost readiness event (Sentry egress hiccup) must not manufacture a dark verdict.
      # Surfaced loudly because the unobserved verdict is the one that would have named
      # a not-ready host (#6538 vector-dark).
      echo "::warning::${WEB_HOST_KEY} reached cloud_init_complete but no soleur-fresh-boot-ready verdict arrived within ${CC_GRACE}s. The host finished cloud-init; its READINESS is unconfirmed. Check for fresh_boot_not_ready_* before putting it in service."
      echo "_**Booted, readiness unconfirmed.** \`cloud_init_complete\` observed for \`${EXPECT_HOST}\`, but no \`fresh_boot_ready\` / \`fresh_boot_not_ready_*\` within ${CC_GRACE}s._" | tee -a "$GITHUB_STEP_SUMMARY"
    else
      echo "fresh-host boot reached fresh_boot_ready — the host booted clean and reported ready." | tee -a "$GITHUB_STEP_SUMMARY"
    fi
    # (#6969) a retry that succeeded is still a real fault. Surface it as an annotation
    # so the cause is not buried in a green run's collapsed summary.
    if [[ -n "$RETRIED" ]]; then
      echo "::warning::${WEB_HOST_KEY} booted clean but RETRIED a boot stage (stage=doppler_retry observed). The host is healthy; the underlying fault is not. Detail: ${RETRY_DETAIL:-<none captured>}"
      echo "_**Booted clean, but retried.** A \`doppler_retry\` breadcrumb was observed for \`${EXPECT_HOST}\`. Detail: \`${RETRY_DETAIL:-<none captured>}\`_" | tee -a "$GITHUB_STEP_SUMMARY"
    fi
    if [[ "$BT_STRICT" == 1 ]]; then
      # Readiness unconfirmed is NOT ready here: the web path tolerates a lost readiness event, a
      # strict caller exists to refuse exactly that.
      [[ "$TERMINAL" == "complete" ]] && strict_verdict ready "fresh_boot_ready observed for ${EXPECT_HOST}"
      strict_verdict not_ready "cloud_init_complete without a fresh_boot_ready verdict for ${EXPECT_HOST}"
    fi
    ;;
  fatal)
    if [[ "${JOB_STATUS}" != "success" ]]; then
      echo "_A fatal boot-stage event was surfaced, but this job did not complete its apply — the trail above may belong to an earlier attempt or another host._" | tee -a "$GITHUB_STEP_SUMMARY"
      [[ "$BT_STRICT" == 1 ]] && strict_verdict not_ready "a fatal boot stage and a failed job (job=${JOB_STATUS})"
      exit 0
    fi
    # (#6969) the annotation names the CAUSE, not just the stage. The annotation — not
    # the job summary — is what surfaces at the top of the run page, so the detail has
    # to be interpolated HERE. `detail` carries the failing command's own stderr plus
    # its exit code and attempt count (rc=124 = the call timed out).
    echo "::error::${WEB_HOST_KEY} (${LAST_HOST:-host_name unset}) booted DARK at stage ${FATAL_STAGE:-${LAST_STAGE:-unknown}}: ${FATAL_DETAIL:-<no detail — the failing stage has no producer wired yet; see #6969 follow-up>}"
    echo "::error::runcmd re-runs only on the one deliberate kernel-settle reboot (ADR-326), so this host CANNOT be repaired by a reboot — it must be replaced. Do NOT put it into service."
    echo "_**The host booted dark.** Host \`${LAST_HOST:-unknown}\`, stage \`${FATAL_STAGE:-${LAST_STAGE:-unknown}}\`._" | tee -a "$GITHUB_STEP_SUMMARY"
    echo "_Cause: \`${FATAL_DETAIL:-<no detail captured>}\`_" | tee -a "$GITHUB_STEP_SUMMARY"
    echo "_A reboot cannot repair it (runcmd re-runs only on the one kernel-settle reboot) — replace the host._" | tee -a "$GITHUB_STEP_SUMMARY"
    [[ "$BT_STRICT" == 1 ]] && strict_verdict not_ready "fatal boot stage ${FATAL_STAGE:-unknown} for ${EXPECT_HOST}"
    exit 1
    ;;
  timeout)
    if [[ "${JOB_STATUS}" != "success" ]]; then
      echo "_No terminal boot event; this job did not complete its apply, so no dark-boot verdict is drawn._" | tee -a "$GITHUB_STEP_SUMMARY"
      [[ "$BT_STRICT" == 1 ]] && strict_verdict not_ready "no terminal boot event and a failed job (job=${JOB_STATUS})"
      exit 0
    fi
    WINDOW_NOTE=" (the host's own SOLEUR_FRESH_BOOT_WINDOW_SECONDS is 1140)"
    [[ "$BT_STRICT" == 1 ]] && WINDOW_NOTE=" (the strict deadline BOOT_TRAIL_STRICT_DEADLINE_S)"
    echo "::error::${WEB_HOST_KEY} (${LAST_HOST:-host_name unset}) did not reach cloud_init_complete within ${BOOT_TRAIL_DEADLINE_S}s${WINDOW_NOTE}. Last-reached stage: ${LAST_STAGE:-none observed}${LAST_DETAIL:+ — detail: ${LAST_DETAIL}}. Treat as DARK until proven otherwise — absence past the boot window is the documented dark-boot signal, not a slow boot."
    echo "_**No terminal boot event inside the host's own boot window.** Host \`${LAST_HOST:-unknown}\`, last-reached stage \`${LAST_STAGE:-none observed}\`. Treated as dark._" | tee -a "$GITHUB_STEP_SUMMARY"
    # (#8651) A slow seed pull can fail AFTER this poll ends; the fatal still reaches Sentry.
    # Read it once more (server-side, 14 d) so the cause is not lost, and name the re-read.
    # (Web only: the bastion bakes no host-scripts seed.)
    if [[ "$BT_STRICT" != 1 ]] && SFL=$(origin_query "host_name:${EXPECT_HOST} message:\"soleur-hostscript-seed failed\"" "${BOOT_TRAIL_SINCE:-0}") && [[ "$SFL" != stage=none* ]]; then
      echo "::error::${WEB_HOST_KEY} late seed fatal (after the poll): ${SFL}"
    fi
    # (#12008) The unfiltered poll page can lose an early `kernel_reboot` on a busy hour (#12621), and
    # it is the one event that tells "rebooted and never returned" from "never booted". Re-read the
    # host's newest boot stage server-side; a failed read is named, never read as "none".
    if BSL=$(origin_query "host_name:${EXPECT_HOST} message:\"soleur-cloud-init boot stage\"" "${BOOT_TRAIL_SINCE:-0}"); then
      echo "::error::${WEB_HOST_KEY} newest boot stage (server-side re-read): ${BSL}"
    else
      echo "::warning::${WEB_HOST_KEY} server-side boot-stage re-read failed: ${BSL}"
    fi
    if [[ "$BT_STRICT" == 1 ]]; then
      echo "_The newest boot stage above is the server-side re-read; the bastion's late-ready read is in knowledge-base/engineering/operations/runbooks/bastion-host.md._" | tee -a "$GITHUB_STEP_SUMMARY"
    else
      echo "_Re-read later without SSH: \`bash apps/web-platform/infra/scripts/fresh-host-boot-trail.sh --image-origin ${EXPECT_HOST}\` (SENTRY_ACTIONS_RO_TOKEN)._" | tee -a "$GITHUB_STEP_SUMMARY"
    fi
    if [[ -n "$LAST_DETAIL" ]]; then
      echo "_Last detail: \`${LAST_DETAIL}\`_" | tee -a "$GITHUB_STEP_SUMMARY"
    fi
    [[ "$BT_STRICT" == 1 ]] && strict_verdict not_ready "no terminal boot event for ${EXPECT_HOST} inside the boot window"
    exit 1
    ;;
esac
# Unreachable by construction (every loop break sets one of the four terminals above); a strict
# caller still gets its one line rather than a bare exit 0.
if [[ "$BT_STRICT" == 1 ]]; then strict_verdict not_ready "no terminal state was reached (TERMINAL='${TERMINAL}')"; fi

