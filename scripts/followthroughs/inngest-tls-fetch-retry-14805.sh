#!/usr/bin/env bash
# Follow-through probe for #14882: soleur-inngest-tls must retry its Doppler reads (found in the review of PR #14805).
#
# Reads only the checked-out tree, so it needs no secret and no network. A PASS therefore covers the file, not the live
# host: the PR that ports the retry has to track the host replacement that delivers it.
# Exit semantics (scripts/sweep-followthroughs.sh): 0 = PASS (closes the issue), 1 = FAIL (comments, stays open),
# 3 = CANNOT ESTABLISH.
set -uo pipefail
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace (see #7797)\n' >&2; exit 78 ;;
esac

# soleur:followthrough-stub v1
F="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/apps/web-platform/infra/cloud-init-inngest.yml"
[ -r "$F" ] || { echo "CANNOT ESTABLISH: $F is not readable"; exit 3; }
grep -q '/usr/local/bin/soleur-inngest-tls' "$F" || { echo "CANNOT ESTABLISH: soleur-inngest-tls is not in cloud-init-inngest.yml"; exit 3; }
# The get() helper only, without comment lines, with continuation lines joined.
B="$(sed -n '\#path: /usr/local/bin/soleur-inngest-tls$#,/^    permissions:/p' "$F" | sed '/^[[:space:]]*#/d' \
  | sed -n '/get() {/,/get INNGEST_TLS_KEY/p' | sed -e ':a' -e '/\\$/{N;s/\\\n[[:space:]]*/ /;ba' -e '}')"
if grep -qE 'logger .*SOLEUR_INNGEST_TLS_FETCH_FAILED' <<<"$B" \
   && grep -qE '(^|[;[:space:]])(for|while|until) ' <<<"$B" \
   && grep -qE '(^|[;[:space:]])sleep ' <<<"$B" \
   && ! grep -qE 'doppler secrets get .*2>[[:space:]]*/dev/null' <<<"$B"; then
  echo "PASS: the Inngest TLS fetch retries its reads and logs a failure row"
  exit 0
fi
echo "FAIL: cloud-init-inngest.yml still reads each TLS secret once and drops the error (port soleur-webhook-tls.sh _doppler_get)"
exit 1
