#!/usr/bin/env bash
# Independent W41 telemetry dead-man reader (DS-10 / W41).
# Reads Better Stack + Sentry sink receipt status independently of the producer
# and emits a bounded classified verdict (PASS / PARTIAL_OUTAGE / TOTAL_OUTAGE / CANNOT_ESTABLISH).
# NEVER calls the synthetic producer.
set -euo pipefail
export LC_ALL=C

case "$-" in
  *x*) echo "ERROR: xtrace (-x) is forbidden with credentials" >&2; exit 78 ;;
esac
case ":${SHELLOPTS:-}:" in
  *:xtrace:*) echo "ERROR: xtrace (SHELLOPTS) is forbidden with credentials" >&2; exit 78 ;;
esac

BETTERSTACK_SEEN="${W41_BETTERSTACK_SEEN:-unknown}"
SENTRY_SEEN="${W41_SENTRY_SEEN:-unknown}"
OUTBOX_HEALTHY="${W41_OUTBOX_HEALTHY:-unknown}"

is_yes_or_no() {
  [[ "$1" == "yes" || "$1" == "no" ]]
}

if ! is_yes_or_no "$BETTERSTACK_SEEN" || ! is_yes_or_no "$SENTRY_SEEN" || ! is_yes_or_no "$OUTBOX_HEALTHY"; then
  printf 'VERDICT=CANNOT_ESTABLISH betterstack=%s sentry=%s outbox=%s\n' "$BETTERSTACK_SEEN" "$SENTRY_SEEN" "$OUTBOX_HEALTHY"
  exit 3
fi

if [[ "$BETTERSTACK_SEEN" == "yes" && "$SENTRY_SEEN" == "yes" && "$OUTBOX_HEALTHY" == "yes" ]]; then
  printf 'VERDICT=PASS betterstack=yes sentry=yes outbox=yes\n'
  exit 0
fi

if [[ "$BETTERSTACK_SEEN" == "no" && "$SENTRY_SEEN" == "no" ]]; then
  printf 'VERDICT=TOTAL_OUTAGE betterstack=no sentry=no outbox=%s\n' "$OUTBOX_HEALTHY"
  exit 1
fi

printf 'VERDICT=PARTIAL_OUTAGE betterstack=%s sentry=%s outbox=%s\n' "$BETTERSTACK_SEEN" "$SENTRY_SEEN" "$OUTBOX_HEALTHY"
exit 1
