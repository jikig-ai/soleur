#!/usr/bin/env bash
# W18 external-sink (Better Stack + Sentry) read-only quota & headroom monitor.
# Measures external sinks ONLY (W17 owns host-local outbox; W10 owns DB/host capacity).
# Born-paused / dry-run in Stage-2 PR C ($0.00 spend; armed ceiling gated on CFO + OD-09).
set -euo pipefail
export LC_ALL=C

case "$-" in
  *x*) echo "ERROR: xtrace (-x) is forbidden with credentials" >&2; exit 78 ;;
esac
case ":${SHELLOPTS:-}:" in
  *:xtrace:*) echo "ERROR: xtrace (SHELLOPTS) is forbidden with credentials" >&2; exit 78 ;;
esac

BS_PCT="${W18_BETTERSTACK_UTIL_PCT:-}"
SENTRY_PCT="${W18_SENTRY_UTIL_PCT:-}"
DROP_COUNT="${W18_DROP_OR_429_COUNT:-0}"
WARN_PCT="${W18_WARN_THRESHOLD_PCT:-75}"
CRIT_PCT="${W18_CRIT_THRESHOLD_PCT:-90}"

if [[ -z "$BS_PCT" || -z "$SENTRY_PCT" ]]; then
  printf 'QUOTA_VERDICT=CANNOT_ESTABLISH reason=missing_metrics\n'
  exit 3
fi

if [[ ! "$BS_PCT" =~ ^[0-9]+$ || ! "$SENTRY_PCT" =~ ^[0-9]+$ || ! "$DROP_COUNT" =~ ^[0-9]+$ || ! "$WARN_PCT" =~ ^[0-9]+$ || ! "$CRIT_PCT" =~ ^[0-9]+$ ]]; then
  printf 'QUOTA_VERDICT=CANNOT_ESTABLISH reason=non_numeric_metric\n'
  exit 3
fi

if (( WARN_PCT > CRIT_PCT )); then
  printf 'QUOTA_VERDICT=CANNOT_ESTABLISH reason=invalid_thresholds\n'
  exit 3
fi

if (( DROP_COUNT > 0 || BS_PCT >= CRIT_PCT || SENTRY_PCT >= CRIT_PCT )); then
  printf 'QUOTA_VERDICT=CRITICAL betterstack_pct=%s sentry_pct=%s drops=%s\n' "$BS_PCT" "$SENTRY_PCT" "$DROP_COUNT"
  exit 1
fi

if (( BS_PCT >= WARN_PCT || SENTRY_PCT >= WARN_PCT )); then
  printf 'QUOTA_VERDICT=WARN betterstack_pct=%s sentry_pct=%s drops=%s\n' "$BS_PCT" "$SENTRY_PCT" "$DROP_COUNT"
  exit 0
fi

printf 'QUOTA_VERDICT=OK betterstack_pct=%s sentry_pct=%s drops=%s\n' "$BS_PCT" "$SENTRY_PCT" "$DROP_COUNT"
exit 0
