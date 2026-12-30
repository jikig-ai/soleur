#!/usr/bin/env bash
# soleur:followthrough-stub v1
# Zero-secret follow-through deadline probe for Keyward admin-key hybrid Ed25519+ML-DSA-65 migration (#14965, Ref #13779).
# CREDENTIAL POSTURE: none (reads zero secrets, contacts zero network endpoints).
# RETIREMENT: remove this script, scripts/followthroughs/keyward-mldsa-trigger-14965.test.sh, its registration
# in scripts/test-all.sh, and its AFFECTED_SCRIPTS_FOLLOWTHROUGHS_KEYWARD_MLDSA_TRIGGER_14965_PATHS entry in
# scripts/lib/test-affected-paths.sh once #14965 closes.
# Per ADR-341 Amendment (2026-12-09) and CTO Ruling T2 (2026-12-29), this probe NEVER exits 0
# (never self-closes #14965); it always exits 5 (ACTION REQUIRED) once armed at earliest=2027-06-30T00:00:00Z.
# AP-025: Statement 1 (before set -euo pipefail) unconditionally refuses xtrace and BASH_XTRACEFD.
# shellcheck disable=SC2317
case "$-" in
  *x*) builtin printf '[FATAL] refusing to run under xtrace\n' >&2; exit 78 ;;
esac
if [[ -n "${BASH_XTRACEFD+x}" ]]; then
  builtin printf '[FATAL] refusing to run with BASH_XTRACEFD set\n' >&2
  exit 78
fi
set -euo pipefail

cat <<'EOF'
ACTION REQUIRED (#14965 — Keyward v2 hybrid Ed25519+ML-DSA-65 deadline trigger):
- Authority: ADR-341 Amendment (2026-12-09) & CTO Ruling T2 (2026-12-29, Ref #13779 / #13780).
- Deadline reached: 2027-06-30 (or earlier if Cloudflare Workers FIPS 204 webcrypto_modern_algorithms is GA).
- Next action: evaluate Cloudflare Workers FIPS 204 ML-DSA-65 GA availability and schedule the admin-keys-only
  hybrid ed25519+ml-dsa-65 migration (<= 2 keys per admin role, distinct suites, safe rollover window per CTO F11),
  removing the ADR-341 webcrypto_modern_algorithms static ban in apps/keyward/worker/test/static.test.js only
  in that migration PR.
- This probe never auto-closes #14965; close #14965 manually once the hybrid migration PR is merged and verified.
EOF

exit 5
