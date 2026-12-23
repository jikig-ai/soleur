#!/usr/bin/env bash
# Follow-through verification wrapper for #14417 (OpenRouter hosted UI field Core Web Vitals,
# W37, Ref #14404, #13980).
#
# Delegates to scripts/followthroughs/cwv-field-rum-9178.sh under CWV_RUM_PROFILE=openrouter-14417-v1,
# enforcing:
#   - Exact post-deploy release pin (CWV_RUM_RELEASE) + route pin (CWV_RUM_ROUTE, default
#     /dashboard/settings/services) + post-deploy start pin (CWV_RUM_START / SOLEUR_FT_EARLIEST).
#   - All five Core Web Vitals (LCP, FCP, CLS, INP, TTFB) non-null across post-deploy pageloads.
#   - Scrub proof on returned transaction rows (zero raw email/secret/query/PII fields).
#   - T47b unified exit-3 auth handling (missing/malformed token or HTTP 401/403 -> exit 3,
#     closed classified errors with zero raw Sentry body echo).
#
# Enrollment posture: #14417 remains UNENROLLED (no follow-through label or directive) until
# Stage-3 PR D UI deploys, records the exact deploy timestamp (earliest=<actual-deploy>+1d,
# secrets=SENTRY_ACTIONS_RO_TOKEN), and pins the deployed release inside this wrapper
# (e.g., export CWV_RUM_RELEASE="${CWV_RUM_RELEASE:-<deployed-release>}") because
# sweep-followthroughs.sh runs probes under env -i and does not forward arbitrary env vars.
#
# CREDENTIAL POSTURE: SENTRY_ACTIONS_RO_TOKEN (forwarded via env to cwv-field-rum-9178.sh;
# zero curl calls in this wrapper — cwv-field-rum-9178.sh reads bearer on stdin config only).

set -uo pipefail

# REFUSE TO RUN UNDER XTRACE (#7797) — directly below `set` (Rule A).
case "$-" in
  *x*)
    if [ -n "${SENTRY_ACTIONS_RO_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to run under xtrace with a live credential set (SENTRY_ACTIONS_RO_TOKEN). Unset it to trace safely (see #7797).\n' >&2
      exit 78
    fi
    ;;
esac

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export CWV_RUM_PROFILE="openrouter-14417-v1"
exec bash "$HERE/cwv-field-rum-9178.sh" "$@"
