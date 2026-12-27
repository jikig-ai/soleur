#!/usr/bin/env bash
# Follow-through probe for #6462: does the fresh-boot registry beacon actually FIRE?
#
# WHY THIS EXISTS — it is the only query in #6462 that will ever execute.
# The gate this PR fixes (zot-soak-6122.sh) is NOT enrolled and never has been: the sweeper
# discovers work via `gh issue list --label follow-through` + a directive, and #6122 carries
# neither. It will not run until #6122 pins the cutover UTC. So the soak's own denominator
# CANNOT self-verify. Meanwhile a typo'd stage name is silently dark — #6462's own defect
# class (a signal whose absence reads as "no problem" when it means "nothing was reported")
# reproduced INSIDE its own fix. This probe closes that loop.
#
# PASS  = a real fresh boot emitted a beacon (the emitter is alive and correctly wired).
# TRANSIENT = no fresh boot has happened yet in the window ⇒ not a data point, not a failure.
# FAIL  = fresh boots DID happen and emitted NO beacon ⇒ the beacon is dark. That is the
#         thing this probe exists to catch, and it must be loud.
#
# Enrollment (the directive that makes the sweeper run this):
#   <!-- soleur:followthrough script=scripts/followthroughs/accounted-beacon-live-6462.sh earliest=2026-07-29T00:00:00Z secrets=SENTRY_ACTIONS_RO_TOKEN -->
#
#   ⚠ `earliest` is apply+14d, NOT apply+7d, and it is coupled to the 7-day rolling window
#   below: together they guarantee the FIRST window the sweeper evaluates is
#   [apply+7d, apply+14d] — entirely after the beacon shipped. Moving `earliest` earlier
#   than apply+LOOKBACK_DAYS re-opens the false-DARK hole the window comment describes.
#   plus the `follow-through` label, both on #6462.
#
# Exit semantics (per sweep-followthroughs.sh contract):
#   0 = PASS       (sweeper closes the tracker)
#   1 = FAIL       (sweeper leaves it open + comments)
#   2 = TRANSIENT  (sweeper leaves it open, retries next sweep)

set -uo pipefail

# REFUSE TO RUN UNDER XTRACE (#7797). Shell tracing echoes commands AFTER
# expansion, so a credential is printed the moment it is used. The test below
# covers EVERY credential this file references and uses `${VAR:+x}`, which is
# non-emptiness WITHOUT expanding the value -- `${VAR:-}` would print it here.
# Tracing stays available with the credentials unset, so this refuses a leak
# without blocking a debugging session.
case "$-" in
  *x*)
    if [ -n "${SENTRY_ACTIONS_RO_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to run under xtrace with a live credential set (SENTRY_ACTIONS_RO_TOKEN). Unset it to trace safely (see #7797).
' >&2
      exit 78
    fi
    ;;
esac

# Token-shape guard (empty, or any char outside the allowlist, e.g. a newline that would inject a
# curl config directive on the stdin channel below). Never echoes the value.
_bearer_ok() { local LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
if ! _bearer_ok "${SENTRY_ACTIONS_RO_TOKEN:-}"; then
  echo "TRANSIENT: SENTRY_ACTIONS_RO_TOKEN unusable (unset, empty or malformed) — cannot query Sentry (declare it in the directive's secrets= clause)" >&2
  exit 2
fi

ORG="jikigai-eu"
API="https://sentry.io/api/0"

# ⚠ THE WINDOW MUST NEVER REACH BACK BEFORE THE BEACON EXISTED. It is ROLLING, not absolute,
# and that is load-bearing — do not "fix" it to a fixed start.
#
# The hazard: `bootstrap_complete` has fired on every fresh boot since 2026-07-06 (#6092),
# but the beacon only exists on hosts created after THIS PR's apply. Any boot the window
# admits from before that point increments BOOTS, emits no beacon, and drives
# BOOTS>0 && BEACONS==0 → "the beacon is DARK" on a PERFECTLY HEALTHY fleet. Note the perverse
# asymmetry: ZERO boots gives a correct TRANSIENT, but ONE stray pre-beacon boot gives a false
# FAIL — the window breaks precisely when it is polluted. That is this probe's own defect class
# (cannot distinguish "not reported" from "broken") reproduced inside the probe. An earlier
# draft hardcoded a guessed merge-day midnight and had exactly this bug.
#
# Why ROLLING + `earliest` beats a pinned start: the apply UTC is unknowable at authoring time,
# and the sibling soak's answer (a <POST_CUTOVER_UTC> placeholder a human edits at cutover) is
# an OPERATOR STEP — which this probe does not need and must not add
# (hr-never-label-any-step-as-manual-without). The directive's `earliest=` already gates the
# first run; setting it to apply+14d while the window looks back 7d means the first window the
# sweeper ever evaluates is [apply+7d, apply+14d] — entirely post-beacon, with no human in the
# loop. Every later run's window is strictly later still.
#
# The tradeoff, deliberately taken: a rolling window can FORGET a boot older than LOOKBACK_DAYS.
# That is safe — it yields BOOTS==0 → TRANSIENT (not a data point), never a false FAIL — and at
# the measured ~1.3 fresh boots/day a 7-day window is ~9 boots wide, so forgetting all of them
# is not a realistic path. Losing evidence costs a retry; inventing it costs a false alarm.
LOOKBACK_DAYS="${BEACON_PROBE_LOOKBACK_DAYS:-7}"
if [[ ! "$LOOKBACK_DAYS" =~ ^[1-9][0-9]*$ ]]; then
  echo "TRANSIENT: BEACON_PROBE_LOOKBACK_DAYS must be a positive integer (got '$LOOKBACK_DAYS') — refusing to report a verdict on an unparseable window." >&2
  exit 2
fi
START="$(date -u -d "${LOOKBACK_DAYS} days ago" +%Y-%m-%dT%H:%M:%S 2>/dev/null || true)"
if [[ ! "$START" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$ ]]; then
  echo "TRANSIENT: could not compute the window start (date -d unavailable?) — refusing to report a verdict without a window." >&2
  exit 2
fi
END="$(date -u +%Y-%m-%dT%H:%M:%S)"

# Mirrors zot-soak-6122.sh's sentry_count contract exactly, including the TRANSIENT sentinel
# on a non-200 or an unexpected payload shape. Do NOT "simplify" the jq to `.data | length`
# with a default — an error object has no .data, and a defaulted 0 is a COUNTED ZERO that
# would read as "the beacon is dark" on what is really a probe failure.
sentry_count() {
  local q enc url resp status body n
  q="$1"
  enc=$(printf '%s' "$q" | jq -sRr @uri)
  url="${API}/organizations/${ORG}/events/?dataset=errors&query=${enc}&start=${START}&end=${END}&per_page=100&field=title&field=timestamp"
  # The bearer rides curl's stdin config channel, never its argument list.
  resp=$(curl --disable --noproxy '*' -sS -w '\nHTTP_STATUS:%{http_code}' \
    -H "Accept: application/json" --config - "$url" 2>/dev/null \
    < <(printf 'header = "Authorization: Bearer %s"\n' "$SENTRY_ACTIONS_RO_TOKEN"))
  status=$(printf '%s' "$resp" | sed -n 's/^HTTP_STATUS://p' | tr -d '[:space:]')
  body=$(printf '%s' "$resp" | sed '$d')
  if [[ "$status" != "200" ]]; then echo "TRANSIENT"; return; fi
  n=$(printf '%s' "$body" | jq -r 'if (.data | type) == "array" then (.data | length) else error("no data array") end' 2>/dev/null)
  [[ "$n" =~ ^[0-9]+$ ]] && echo "$n" || echo "TRANSIENT"
}

# All three queries are BARE stage: — _emit writes only {stage,image_ref,host_id,detail}, no
# feature/op. Prefixing any of these matches zero events FOREVER, which would make this probe
# report "dark beacon" on a perfectly healthy fleet. See zot-soak-6122.sh's prefix note.
BOOTS=$(sentry_count 'stage:"bootstrap_complete"')
ZOT=$(sentry_count 'stage:"app_zot"')
SERVED=$(sentry_count 'stage:"app_ghcr_served"')

for pair in "bootstrap_complete:$BOOTS" "app_zot:$ZOT" "app_ghcr_served:$SERVED"; do
  name="${pair%%:*}"; val="${pair##*:}"
  if [[ ! "$val" =~ ^[0-9]+$ ]]; then
    echo "TRANSIENT: Sentry query '$name' failed (window $START..$END) — retry next sweep." >&2
    exit 2
  fi
done

BEACONS=$((ZOT + SERVED))

# No fresh boot yet ⇒ NOT a data point. cloud-init.yml is ignore_changes-pinned on running
# hosts (server.tf), so the beacon only reaches the fleet on a rebuild. Mirrors the sibling
# probe's rule (zot-mirror-connector-6416.sh) — a probe must not FAIL on absence of the
# precondition it depends on.
if (( BOOTS == 0 )); then
  echo "TRANSIENT: no fresh boot since $START (bootstrap_complete=0) — the beacon only ships on a rebuild (cloud-init is ignore_changes-pinned on running hosts). Not a data point yet." >&2
  exit 2
fi

# Fresh boots happened. Exactly one beacon should fire per successful boot, so zero beacons
# across N boots means the emitter is dark — a typo'd stage, an unresolved DSN, a curl that
# never lands, or cloud-init never reaching the fleet.
if (( BEACONS == 0 )); then
  echo "FAIL: $BOOTS fresh boot(s) since $START but ZERO registry beacons (app_zot=0, app_ghcr_served=0). The beacon is DARK — #6462's own defect class inside its own fix. Check: the emit landed above the IMAGE_REF reassignment in cloud-init.yml; the stage literals are not typo'd; _emit's call site is after :408 (see #6505 — every _emit before that line is silently dark under dash)."
  exit 1
fi

echo "PASS: $BOOTS fresh boot(s) since $START emitted $BEACONS registry beacon(s) (app_zot=$ZOT zot-served, app_ghcr_served=$SERVED GHCR-served). The beacon FIRES on a real fresh boot — #6462's denominator is live and the soak's floor has evidence to converge on."
exit 0
