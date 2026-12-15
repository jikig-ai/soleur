#!/usr/bin/env bash
# lint-subprocessors-parity.test.sh -- synthesized mutation & live-repo suite for
# scripts/lint-subprocessors-parity.py (Wave 3A-1, Ref #13980 / #4350).
#
# Anti-vacuity: tracks independent call-site `cases` plus `passes`/`fails` and enforces
# both the conservation identity (`passes + fails == cases`) and the literal `MIN_CASES`
# floor via direct stderr output + `exit 1` (never routed through `fail()`), so
# `scripts/guard-vacuity-floor.test.sh` scores FIRES under neutered assertion machinery.

set -euo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LINTER="$REPO_ROOT/scripts/lint-subprocessors-parity.py"

passes=0
fails=0
cases=0

pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '[FAIL] %s\n' "$1" >&2; }

TMP="$(mktemp -d "${TMPDIR}/subproc-parity-test.XXXXXXXX")" || {
  echo "FATAL: mktemp failed" >&2
  exit 2
}
cleanup() { [[ -n "${TMP:-}" && -d "$TMP" ]] && rm -rf "$TMP" || true; }
trap cleanup EXIT

write_clean_fixture() {
  local dir="$1"
  mkdir -p "$dir"

  cat > "$dir/compliance-posture.md" <<'EOF'
---
last_updated: 2026-12-15
---

## Vendor DPA Status

| Vendor | DPA Status | Signed/Verified | Transfer Mechanism | Data Region | Notes |
|--------|-----------|----------------|-------------------|-------------|-------|
| Hetzner Online GmbH | SIGNED | 2026-03-19 | N/A (EU-only) | hel1 (Finland) | Signed AVV |
| Supabase Inc | SIGNED | 2026-03-19 | N/A (EU-only) | eu-west-1 (Ireland) | Signed DPA |
| Stripe Inc | AUTO | 2026-03-19 | EU-US DPF + SCCs | US-based | Auto via Services Agreement |
| Cloudflare Inc | AUTO | 2026-03-19 | DPF + SCCs | Global CDN | Self-Serve DPA |
| Resend Inc | AUTO | 2026-04-13 | DPF + SCCs | US-based | Auto via ToS |
| Doppler Inc | AUTO (MSA + DPA addendum — verification pending) | 2026-05-05 | EU-US DPF | US-based | Verification pending |
| Google LLC (osv.dev) | AUTO | 2026-05-10 | SCC-equivalent | US-based | Package metadata only |
| Anthropic PBC | AUTO | 2026-05-11 | SCCs M2+3 | US-based | Commercial Terms DPA |
| GitHub Inc | PENDING | 2026-05-13 | SCCs + DPF | US-based | Operator check open |
| Plausible Analytics (Plausible Insights OÜ) | PENDING | 2026-05-13 | N/A (EU-only) | Estonia | Region check open |
| Bullet Train Limited (Flagsmith) | AUTO via Terms | 2026-05-25 | UK IDTA + EU SCCs | UK / AWS | Data Processor Appendix |
| Better Stack s.r.o. | NOT EXECUTED — no Art. 28(3) instrument recorded | 2026-05-22 | N/A (intra-EU) | Czech Republic | Open |
| Proton AG | NOT EXECUTED — no Art. 28(3) instrument recorded | — | EC adequacy (CH) | Switzerland | Open |
| Buttondown LLC | AUTO | 2026-03-18 | EU SCCs Module 2 ONLY — NOT EU-US DPF | US-based | SCCs only |
| Sentry (Functional Software GmbH) | AUTO | 2026-12-15 | N/A (intra-EU; SCCs belt-and-suspenders) | DE (Frankfurt) | Auto EU DPA |
EOF

  cat > "$dir/sub-processors.md" <<'EOF'
---
title: "Sub-processors"
type: sub-processors
---

# Sub-processors

## 2. Web Platform & Infrastructure Sub-processors

| Sub-processor | Purpose / Role | Processing Region | Transfer Mechanism & Safeguard | DPA Status & Vendor Reference | Scope |
|---|---|---|---|---|---|
| Hetzner Online GmbH | Compute hosting | Finland (EU) | Intra-EU (no third-country transfer) | Signed | Web Platform |
| Supabase Inc | Database & Auth | Ireland (EU) | Intra-EU + SCCs | Signed | Web Platform |
| Cloudflare Inc | Edge proxy & R2 | Global / WEUR | EU-US DPF + SCCs | Auto-incorporated | Web Platform & Docs |
| Anthropic PBC | Hosted LLM inference | United States | EU SCCs Modules 2+3 | Auto-incorporated | Web Platform |
| Stripe Inc | Billing | United States | EU-US DPF + SCCs | Auto-incorporated | Web Platform |
| Resend Inc | Email delivery | United States | EU-US DPF + SCCs | Auto-incorporated | Web Platform |
| Sentry (Functional Software GmbH) | Error monitoring | Germany (EU) | Intra-EU + SCCs | Auto-incorporated | Web Platform |
| Bullet Train Limited (Flagsmith) | Feature flags | UK / AWS | UK Adequacy + UK IDTA + EU SCCs | Auto-incorporated | Web Platform |
| Doppler Inc | Secrets management | United States | EU-US DPF | Verification pending | Operations |
| Better Stack s.r.o. | Log aggregation | EU region | Intra-EU | DPA execution open | Web Platform |

## 3. Operational, Documentation & Communications Providers

| Sub-processor | Purpose / Role | Processing Region | Transfer Mechanism & Safeguard | DPA Status & Vendor Reference | Scope |
|---|---|---|---|---|---|
| Buttondown LLC | Newsletter & updates | United States | EU Standard Contractual Clauses (Module 2 only — not EU-US DPF) | Auto-incorporated | Docs & Comms |
| Google LLC (osv.dev) | Advisory lookups | United States | SCC-equivalent | Auto-incorporated | Security Scanning |
| GitHub Inc | Source hosting & CI | United States | EU-US DPF + SCCs | Verification pending | Operations |
| Plausible Analytics (Plausible Insights OÜ) | Privacy analytics | Estonia (EU) | Intra-EU | Verification pending | Operations |
| Proton AG | Legal & ops email | Switzerland | Swiss Adequacy | DPA execution open | Legal & Ops |
EOF

  cp "$dir/sub-processors.md" "$dir/mirror-sub-processors.md"
}

run_case() {
  local name="$1" expected_rc="$2" expected_re="$3"
  shift 3
  cases=$((cases + 1))
  local out rc=0
  out="$(python3 "$LINTER" "$@" 2>&1)" || rc=$?
  if [[ "$rc" -ne "$expected_rc" ]]; then
    fail "$name (expected rc=$expected_rc, got rc=$rc): $out"
    return
  fi
  if [[ -n "$expected_re" ]] && ! grep -qE "$expected_re" <<<"$out"; then
    fail "$name (rc=$rc ok, output did not match /$expected_re/): $out"
    return
  fi
  pass "$name"
}

# 1. Clean synthesized baseline
BASE="$TMP/c01-clean"
write_clean_fixture "$BASE"
run_case "clean synthesized baseline exits 0 with SUBPROCESSORS_PARITY_OK" 0 \
  "SUBPROCESSORS_PARITY_OK posture=15 public=15" \
  --posture "$BASE/compliance-posture.md" \
  --public "$BASE/sub-processors.md" \
  --mirror "$BASE/mirror-sub-processors.md"

# 2. Live repo check
run_case "live repository passes parity linter" 0 \
  "SUBPROCESSORS_PARITY_OK posture=1[5-9] public=1[5-9]"

# 3. Missing vendor in public sub-processors.md
C03="$TMP/c03-missing"
write_clean_fixture "$C03"
sed -i '/Sentry (Functional Software GmbH)/d' "$C03/sub-processors.md"
run_case "missing vendor in public table fails rc=1" 1 \
  "Sentry" \
  --posture "$C03/compliance-posture.md" \
  --public "$C03/sub-processors.md" \
  --mirror "$C03/mirror-sub-processors.md"

# 4. Extra unlisted vendor in public sub-processors.md
C04="$TMP/c04-extra"
write_clean_fixture "$C04"
printf '| Unvetted Analytics Corp | Analytics | US | SCCs | Auto-incorporated | Ops |\n' >> "$C04/sub-processors.md"
run_case "extra unvetted vendor in public table fails rc=1" 1 \
  "Unvetted Analytics Corp" \
  --posture "$C04/compliance-posture.md" \
  --public "$C04/sub-processors.md" \
  --mirror "$C04/mirror-sub-processors.md"

# 5. NOT EXECUTED vendor (Better Stack) overclaimed as Signed
C05="$TMP/c05-overclaim-betterstack"
write_clean_fixture "$C05"
sed -i 's/| Better Stack s.r.o. | Log aggregation | EU region | Intra-EU | DPA execution open |/| Better Stack s.r.o. | Log aggregation | EU region | Intra-EU | Signed |/' "$C05/sub-processors.md"
run_case "NOT EXECUTED vendor overclaimed as Signed fails rc=1" 1 \
  "Better Stack" \
  --posture "$C05/compliance-posture.md" \
  --public "$C05/sub-processors.md" \
  --mirror "$C05/mirror-sub-processors.md"

# 6. NOT EXECUTED vendor (Proton AG) overclaimed as Auto-incorporated
C06="$TMP/c06-overclaim-proton"
write_clean_fixture "$C06"
sed -i 's/| Proton AG | Legal & ops email | Switzerland | Swiss Adequacy | DPA execution open |/| Proton AG | Legal \& ops email | Switzerland | Swiss Adequacy | Auto-incorporated |/' "$C06/sub-processors.md"
run_case "NOT EXECUTED vendor overclaimed as Auto-incorporated fails rc=1" 1 \
  "Proton" \
  --posture "$C06/compliance-posture.md" \
  --public "$C06/sub-processors.md" \
  --mirror "$C06/mirror-sub-processors.md"

# 7. PENDING vendor (GitHub Inc) overclaimed as Executed
C07="$TMP/c07-overclaim-github"
write_clean_fixture "$C07"
sed -i 's/| GitHub Inc | Source hosting & CI | United States | EU-US DPF + SCCs | Verification pending |/| GitHub Inc | Source hosting \& CI | United States | EU-US DPF + SCCs | Executed |/' "$C07/sub-processors.md"
run_case "PENDING vendor overclaimed as Executed fails rc=1" 1 \
  "GitHub" \
  --posture "$C07/compliance-posture.md" \
  --public "$C07/sub-processors.md" \
  --mirror "$C07/mirror-sub-processors.md"

# 8. AUTO (verification pending) vendor (Doppler Inc) omitting open/pending cue
C08="$TMP/c08-overclaim-doppler"
write_clean_fixture "$C08"
sed -i 's/| Doppler Inc | Secrets management | United States | EU-US DPF | Verification pending |/| Doppler Inc | Secrets management | United States | EU-US DPF | Active DPA |/' "$C08/sub-processors.md"
run_case "auto-verification-pending vendor claiming Active DPA fails rc=1" 1 \
  "Doppler" \
  --posture "$C08/compliance-posture.md" \
  --public "$C08/sub-processors.md" \
  --mirror "$C08/mirror-sub-processors.md"

# 9. Internal artifact leakage on canonical sub-processors.md
C09="$TMP/c09-leak-canonical"
write_clean_fixture "$C09"
printf '\nSee tracking issue #7529 and knowledge-base/legal/compliance-posture.md (soleur-web-2).\n' >> "$C09/sub-processors.md"
run_case "internal artifact leakage on canonical fails rc=1" 1 \
  "internal-artifact|leakage|#7529" \
  --posture "$C09/compliance-posture.md" \
  --public "$C09/sub-processors.md" \
  --mirror "$C09/mirror-sub-processors.md"

# 10. Internal artifact leakage on Eleventy mirror sub-processors.md
C10="$TMP/c10-leak-mirror"
write_clean_fixture "$C10"
printf '\nInternal source 2457081 on 10.0.1.5 (ADR-343).\n' >> "$C10/mirror-sub-processors.md"
run_case "internal artifact leakage on Eleventy mirror fails rc=1" 1 \
  "internal-artifact|leakage|2457081" \
  --posture "$C10/compliance-posture.md" \
  --public "$C10/sub-processors.md" \
  --mirror "$C10/mirror-sub-processors.md"

# 11. Buttondown DPF overclaim
C11="$TMP/c11-buttondown-dpf"
write_clean_fixture "$C11"
sed -i 's/EU Standard Contractual Clauses (Module 2 only — not EU-US DPF)/EU-US DPF + SCCs/' "$C11/sub-processors.md"
run_case "Buttondown affirmative DPF claim fails rc=1" 1 \
  "Buttondown" \
  --posture "$C11/compliance-posture.md" \
  --public "$C11/sub-processors.md" \
  --mirror "$C11/mirror-sub-processors.md"

# 12. Non-vacuity floor breach (posture < 14 rows)
C12="$TMP/c12-vacuity-floor"
write_clean_fixture "$C12"
sed -i '/Proton AG/d; /Buttondown LLC/d' "$C12/compliance-posture.md"
sed -i '/Proton AG/d; /Buttondown LLC/d' "$C12/sub-processors.md"
run_case "posture table shrunk below non-vacuity floor fails rc=1" 1 \
  "floor|fewer than 14" \
  --posture "$C12/compliance-posture.md" \
  --public "$C12/sub-processors.md" \
  --mirror "$C12/mirror-sub-processors.md"

# 13. Duplicate vendor in public sub-processors.md
C13="$TMP/c13-duplicate-vendor"
write_clean_fixture "$C13"
printf '| Proton AG | Duplicate row | Switzerland | Swiss Adequacy | DPA execution open | Legal & Ops |\n' >> "$C13/sub-processors.md"
run_case "duplicate vendor row in public table fails rc=1" 1 \
  "duplicate|Duplicate" \
  --posture "$C13/compliance-posture.md" \
  --public "$C13/sub-processors.md" \
  --mirror "$C13/mirror-sub-processors.md"

# 14. Missing file -> rc=2
run_case "missing posture file exits rc=2" 2 \
  "not found|missing|cannot read" \
  --posture "$TMP/does-not-exist.md" \
  --public "$BASE/sub-processors.md" \
  --mirror "$BASE/mirror-sub-processors.md"

# 15. Malformed posture table (missing heading) -> rc=2
C15="$TMP/c15-malformed"
write_clean_fixture "$C15"
printf '# Empty doc without section\n' > "$C15/compliance-posture.md"
run_case "malformed posture table exits rc=2" 2 \
  "Vendor DPA Status|parse" \
  --posture "$C15/compliance-posture.md" \
  --public "$C15/sub-processors.md" \
  --mirror "$C15/mirror-sub-processors.md"

printf 'passed: %d  failed: %d  cases: %d\n' "$passes" "$fails" "$cases"

# Direct-exit anti-vacuity & conservation floor (ADR-193 / guard-vacuity-floor.test.sh)
MIN_CASES=15
if (( cases < MIN_CASES )); then
  printf 'FATAL: anti-vacuity floor: only %d cases ran, expected >= %d\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if (( passes + fails != cases )); then
  printf 'FATAL: accounting mismatch: passes(%d) + fails(%d) != cases(%d)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
(( fails == 0 )) || exit 1
