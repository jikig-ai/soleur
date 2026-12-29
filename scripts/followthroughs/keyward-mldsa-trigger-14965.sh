#!/usr/bin/env bash
# Zero-secret follow-through deadline probe for Keyward admin-key hybrid Ed25519+ML-DSA-65 migration (#14965, Ref #13779).
# Per ADR-341 Amendment (2026-12-09) and CTO Ruling T2 (2026-12-29), this probe NEVER exits 0
# (never self-closes #14965); it always exits 5 (ACTION REQUIRED) once armed at earliest=2027-06-30T00:00:00Z.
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
