#!/usr/bin/env bash
# lint-subprocessors-parity.test.sh -- synthesized mutation & live-repo suite for
# scripts/lint-subprocessors-parity.py (Wave 3A-1, Ref #13980 / #4350).
#
# Anti-vacuity: tracks independent call-site `cases` plus `passes`/`fails`, runs a
# subshell instrument self-test proving pass()/fail() move their own counters, and
# enforces both `[FATAL] accounting` conservation and the literal `MIN_CASES` floor via
# direct stderr output + `exit 1` (never routed through `fail()`), compatible with
# `scripts/guard-vacuity-floor.test.sh` ARMs 1–10d.

set -euo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LINTER="$REPO_ROOT/scripts/lint-subprocessors-parity.py"

passes=0
fails=0
cases=0

pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '[FAIL] %s\n' "$1" >&2; }

# Instrument self-test (proves verdict helpers actually increment their own counters).
# shellcheck disable=SC2030,SC2031
if ! (
  passes=0; fails=0
  pass "selftest-pass" >/dev/null
  fail "selftest-fail" 2>/dev/null
  [[ "$passes" -eq 1 && "$fails" -eq 1 ]]
); then
  printf '[FATAL] instrument self-test: pass()/fail() did not each move their counter by 1\n' >&2
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR}/subproc-parity-test.XXXXXXXX")" || {
  echo "FATAL: mktemp failed" >&2
  exit 2
}
cleanup() { [[ -n "${TMP:-}" && -d "$TMP" ]] && rm -rf "$TMP" || true; }
trap cleanup EXIT

# Mutation helper that fails loud (rc=2) if a sed edit failed to alter the target file.
mutate_file() {
  local file="$1" expr="$2"
  local before="$TMP/mutate-before.$$"
  cp "$file" "$before"
  sed -i "$expr" "$file"
  if cmp -s "$before" "$file"; then
    rm -f "$before"
    printf 'FATAL: mutation did not land on %s (expr: %s)\n' "$file" "$expr" >&2
    exit 2
  fi
  rm -f "$before"
}

write_clean_fixture() {
  local base dir
  base="$(basename "$1")"
  dir="$TMP/$base"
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
| Better Stack s.r.o. | Log aggregation | EU region | Intra-EU under verification | Not executed (no Article 28 DPA in force) | Web Platform |

## 3. Operational, Documentation & Communications Providers

| Sub-processor | Purpose / Role | Processing Region | Transfer Mechanism & Safeguard | DPA Status & Vendor Reference | Scope |
|---|---|---|---|---|---|
| Buttondown LLC | Newsletter & updates | United States | EU Standard Contractual Clauses (Module 2 only — not EU-US DPF) | Auto-incorporated | Docs & Communications |
| Google LLC (osv.dev) | Advisory lookups | United States | No personal data transmitted | Non-personal-data public API | Security Scanning |
| GitHub Inc | Source hosting & CI | United States | EU-US DPF + SCCs | Verification pending | Operations |
| Plausible Analytics (Plausible Insights OÜ) | Privacy analytics | Estonia (EU) | Intra-EU | Verification pending | Operations |
| Proton AG | Legal & ops email | Switzerland | Swiss Adequacy | Not executed (no Article 28 DPA in force) | Legal & Ops |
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

# 1. Clean synthesized baseline (also positive control for honest "Not executed (no Article 28 DPA in force)")
BASE="$TMP/c01-clean"
write_clean_fixture "$BASE"
run_case "clean synthesized baseline exits 0 with honest Not executed phrasing" 0 \
  "SUBPROCESSORS_PARITY_OK posture=15 public=15" \
  --posture "$BASE/compliance-posture.md" \
  --public "$BASE/sub-processors.md" \
  --mirror "$BASE/mirror-sub-processors.md"

# 2. Live repo check (unbounded >= 15 pattern so vendor #20+ or #100+ does not break CI)
run_case "live repository passes parity linter" 0 \
  "SUBPROCESSORS_PARITY_OK posture=(1[5-9]|[2-9][0-9]|[1-9][0-9]{2,}) public=(1[5-9]|[2-9][0-9]|[1-9][0-9]{2,})"

# 3. Missing vendor in public sub-processors.md
C03="$TMP/c03-missing"
write_clean_fixture "$C03"
mutate_file "$C03/sub-processors.md" '/Sentry (Functional Software GmbH)/d'
run_case "missing vendor in public table fails rc=1" 1 \
  "vendor 'Sentry \(Functional Software GmbH\)' in compliance-posture\.md is missing" \
  --posture "$C03/compliance-posture.md" \
  --public "$C03/sub-processors.md" \
  --mirror "$C03/mirror-sub-processors.md"

# 4. Extra unlisted vendor in public sub-processors.md
C04="$TMP/c04-extra"
write_clean_fixture "$C04"
printf '| Unvetted Analytics Corp | Analytics | US | SCCs | Auto-incorporated | Ops |\n' >> "$C04/sub-processors.md"
run_case "extra unvetted vendor in public table fails rc=1" 1 \
  "unlisted vendor 'Unvetted Analytics Corp'" \
  --posture "$C04/compliance-posture.md" \
  --public "$C04/sub-processors.md" \
  --mirror "$C04/mirror-sub-processors.md"

# 5. Isolated _OVERCLAIM_RE test (satisfies _PENDING_CUE_RE with 'verification pending', only _OVERCLAIM_RE fires)
C05="$TMP/c05-overclaim-only"
write_clean_fixture "$C05"
mutate_file "$C05/sub-processors.md" 's/| GitHub Inc | Source hosting & CI | United States | EU-US DPF + SCCs | Verification pending |/| GitHub Inc | Source hosting \& CI | United States | EU-US DPF + SCCs | Signed (verification pending) |/'
run_case "overclaim paired with pending cue still triggers _OVERCLAIM_RE" 1 \
  "open DPA vendor 'GitHub Inc'.*overclaims 'Signed'" \
  --posture "$C05/compliance-posture.md" \
  --public "$C05/sub-processors.md" \
  --mirror "$C05/mirror-sub-processors.md"

# 6. Isolated _PENDING_CUE_RE test (neutral text: no overclaim word, only missing open/pending cue fires)
C06="$TMP/c06-open-cue-only"
write_clean_fixture "$C06"
mutate_file "$C06/sub-processors.md" 's/| Doppler Inc | Secrets management | United States | EU-US DPF | Verification pending |/| Doppler Inc | Secrets management | United States | EU-US DPF | Standard vendor terms |/'
run_case "neutral status omitting open/pending cue triggers _PENDING_CUE_RE" 1 \
  "open DPA vendor 'Doppler Inc'.*lacks an explicit open/pending cue" \
  --posture "$C06/compliance-posture.md" \
  --public "$C06/sub-processors.md" \
  --mirror "$C06/mirror-sub-processors.md"

# 7. NOT EXECUTED vendor softened to Verification pending (#7717 rule)
C07="$TMP/c07-soften-not-executed"
write_clean_fixture "$C07"
mutate_file "$C07/sub-processors.md" 's/| Better Stack s.r.o. | Log aggregation | EU region | Intra-EU under verification | Not executed (no Article 28 DPA in force) |/| Better Stack s.r.o. | Log aggregation | EU region | Intra-EU under verification | Verification pending |/'
run_case "NOT EXECUTED vendor softened to Verification pending fails rc=1" 1 \
  "unexecuted DPA vendor 'Better Stack s\.r\.o\.' \(posture=not-executed\) softens status" \
  --posture "$C07/compliance-posture.md" \
  --public "$C07/sub-processors.md" \
  --mirror "$C07/mirror-sub-processors.md"

# 8. AUTO vendor overclaimed as bilaterally Signed
C08="$TMP/c08-auto-overclaim-signed"
write_clean_fixture "$C08"
mutate_file "$C08/sub-processors.md" 's/| Stripe Inc | Billing | United States | EU-US DPF + SCCs | Auto-incorporated |/| Stripe Inc | Billing | United States | EU-US DPF + SCCs | Signed |/'
run_case "AUTO vendor overclaimed as Signed fails rc=1" 1 \
  "auto DPA vendor 'Stripe Inc' \(posture=auto\) overclaims 'Signed'" \
  --posture "$C08/compliance-posture.md" \
  --public "$C08/sub-processors.md" \
  --mirror "$C08/mirror-sub-processors.md"

# 9a. Canonical internal-artifact leakage: bare issue ref (#7529 — positive control paired with C11 &#8212;)
C09A="$TMP/c09a-leak-issue-ref"
write_clean_fixture "$C09A"
printf '\nTracked under #7529.\n' >> "$C09A/sub-processors.md"
run_case "canonical bare issue ref #7529 triggers issue/PR ref leakage rc=1" 1 \
  "internal-artifact leakage \(issue/PR ref\) in canonical sub-processors\.md" \
  --posture "$C09A/compliance-posture.md" \
  --public "$C09A/sub-processors.md" \
  --mirror "$C09A/mirror-sub-processors.md"

# 9b. Canonical internal-artifact leakage: GitHub issue URL
C09B="$TMP/c09b-leak-github-url"
write_clean_fixture "$C09B"
printf '\nSee https://github.com/jikig-ai/soleur/issues/7529.\n' >> "$C09B/sub-processors.md"
run_case "canonical GitHub issue URL triggers URL leakage rc=1" 1 \
  "internal-artifact leakage \(GitHub issue/PR URL\) in canonical sub-processors\.md" \
  --posture "$C09B/compliance-posture.md" \
  --public "$C09B/sub-processors.md" \
  --mirror "$C09B/mirror-sub-processors.md"

# 9c. Canonical internal-artifact leakage: PR#N ref
C09C="$TMP/c09c-leak-pr-ref"
write_clean_fixture "$C09C"
printf '\nUpdated in PR#14226.\n' >> "$C09C/sub-processors.md"
run_case "canonical PR#14226 triggers PR ref leakage rc=1" 1 \
  "internal-artifact leakage \(PR ref\) in canonical sub-processors\.md" \
  --posture "$C09C/compliance-posture.md" \
  --public "$C09C/sub-processors.md" \
  --mirror "$C09C/mirror-sub-processors.md"

# 9d. Canonical internal-artifact leakage: internal hostname
C09D="$TMP/c09d-leak-hostname"
write_clean_fixture "$C09D"
printf '\nHosted on soleur-web-platform.\n' >> "$C09D/sub-processors.md"
run_case "canonical soleur-web-platform triggers internal hostname leakage rc=1" 1 \
  "internal-artifact leakage \(internal hostname\) in canonical sub-processors\.md" \
  --posture "$C09D/compliance-posture.md" \
  --public "$C09D/sub-processors.md" \
  --mirror "$C09D/mirror-sub-processors.md"

# 10a. Mirror internal-artifact leakage: Better Stack ingest host/source ID
C10A="$TMP/c10a-leak-betterstack"
write_clean_fixture "$C10A"
printf '\nIngest https://s2457081.eu-fsn-3.betterstackdata.com/.\n' >> "$C10A/mirror-sub-processors.md"
run_case "mirror betterstackdata host triggers Better Stack ingest ID leakage rc=1" 1 \
  "internal-artifact leakage \(Better Stack ingest/source ID\) in mirror sub-processors\.md" \
  --posture "$C10A/compliance-posture.md" \
  --public "$C10A/sub-processors.md" \
  --mirror "$C10A/mirror-sub-processors.md"

# 10b. Mirror internal-artifact leakage: RFC 1918 private network IP
C10B="$TMP/c10b-leak-rfc1918"
write_clean_fixture "$C10B"
printf '\nInternal proxy 172.16.0.10.\n' >> "$C10B/mirror-sub-processors.md"
run_case "mirror RFC 1918 IP triggers private network IP leakage rc=1" 1 \
  "internal-artifact leakage \(private network IP\) in mirror sub-processors\.md" \
  --posture "$C10B/compliance-posture.md" \
  --public "$C10B/sub-processors.md" \
  --mirror "$C10B/mirror-sub-processors.md"

# 11. HTML numeric entity negative control (&#8212; must NOT false-trigger issue/PR ref)
C11="$TMP/c11-html-entity"
write_clean_fixture "$C11"
printf '\nFooter note &#8212; Jikigai SARL.\n' >> "$C11/mirror-sub-processors.md"
run_case "HTML numeric entity &#8212; does not false-trigger issue-ref leakage" 0 \
  "SUBPROCESSORS_PARITY_OK posture=15 public=15" \
  --posture "$C11/compliance-posture.md" \
  --public "$C11/sub-processors.md" \
  --mirror "$C11/mirror-sub-processors.md"

# 12. Buttondown affirmative abbreviated DPF claim -> rc=1
C12="$TMP/c12-buttondown-dpf-abbr"
write_clean_fixture "$C12"
mutate_file "$C12/sub-processors.md" 's/EU Standard Contractual Clauses (Module 2 only — not EU-US DPF)/EU-US DPF + SCCs/'
run_case "Buttondown affirmative DPF claim fails rc=1" 1 \
  "Buttondown row carries affirmative DPF claim" \
  --posture "$C12/compliance-posture.md" \
  --public "$C12/sub-processors.md" \
  --mirror "$C12/mirror-sub-processors.md"

# 13. Buttondown mixed negated + spelled-out affirmative Data Privacy Framework -> rc=1
C13="$TMP/c13-buttondown-dpf-spelled"
write_clean_fixture "$C13"
mutate_file "$C13/sub-processors.md" 's/EU Standard Contractual Clauses (Module 2 only — not EU-US DPF)/not EU-US DPF; relies on Data Privacy Framework/'
run_case "Buttondown mixed negated plus spelled-out Data Privacy Framework fails rc=1" 1 \
  "Buttondown row carries affirmative DPF claim.*Data Privacy Framework" \
  --posture "$C13/compliance-posture.md" \
  --public "$C13/sub-processors.md" \
  --mirror "$C13/mirror-sub-processors.md"

# 14. Buttondown negated spelled-out positive control -> rc=0
C14="$TMP/c14-buttondown-negated-spelled"
write_clean_fixture "$C14"
mutate_file "$C14/sub-processors.md" 's/not EU-US DPF/not certified under EU–US Data Privacy Framework/'
run_case "Buttondown negated spelled-out en-dash Data Privacy Framework passes rc=0" 0 \
  "SUBPROCESSORS_PARITY_OK posture=15 public=15" \
  --posture "$C14/compliance-posture.md" \
  --public "$C14/sub-processors.md" \
  --mirror "$C14/mirror-sub-processors.md"

# 15. Many-to-one vendor collision (second posture affiliate omitted from public table) -> rc=1
C15="$TMP/c15-many-to-one"
write_clean_fixture "$C15"
printf '| Supabase Pte. Ltd. | AUTO | 2026-12-15 | SCCs | Singapore | Affiliate |\n' >> "$C15/compliance-posture.md"
run_case "many-to-one posture-to-public vendor collision fails rc=1" 1 \
  "many-to-one vendor collision on public row 'Supabase Inc'" \
  --posture "$C15/compliance-posture.md" \
  --public "$C15/sub-processors.md" \
  --mirror "$C15/mirror-sub-processors.md"

# 16. Pipe-less GFM unlisted vendor row (no leading |) must still be caught -> rc=1
C16="$TMP/c16-pipeless-gfm"
write_clean_fixture "$C16"
printf 'Shadow Trackers Ltd | Analytics | US | SCCs | Auto-incorporated | Ops\n' >> "$C16/sub-processors.md"
run_case "pipe-less GFM unlisted vendor row fails rc=1 (no fail-open skip)" 1 \
  "unlisted vendor 'Shadow Trackers Ltd'" \
  --posture "$C16/compliance-posture.md" \
  --public "$C16/sub-processors.md" \
  --mirror "$C16/mirror-sub-processors.md"

# 17. Alias-based duplicate vendor in public table -> rc=1
C17="$TMP/c17-alias-duplicate"
write_clean_fixture "$C17"
printf '| Proton | Duplicate alias row | Switzerland | Swiss Adequacy | Not executed | Legal & Ops |\n' >> "$C17/sub-processors.md"
run_case "alias-based duplicate vendor in public table fails rc=1" 1 \
  "duplicate vendor in public sub-processors\.md: 'Proton'" \
  --posture "$C17/compliance-posture.md" \
  --public "$C17/sub-processors.md" \
  --mirror "$C17/mirror-sub-processors.md"

# 18a. Non-vacuity floor breach: posture < 14 -> rc=1
C18A="$TMP/c18a-vacuity-posture"
write_clean_fixture "$C18A"
mutate_file "$C18A/compliance-posture.md" '/Resend Inc/d; /Buttondown LLC/d'
mutate_file "$C18A/sub-processors.md" '/Resend Inc/d; /Buttondown LLC/d'
run_case "posture (<14) non-vacuity floor breach fails rc=1" 1 \
  "posture table has 13 row\(s\), fewer than 14 floor" \
  --posture "$C18A/compliance-posture.md" \
  --public "$C18A/sub-processors.md" \
  --mirror "$C18A/mirror-sub-processors.md"

# 18b. Non-vacuity floor breach: public < 8 -> rc=1
C18B="$TMP/c18b-vacuity-public"
write_clean_fixture "$C18B"
mutate_file "$C18B/sub-processors.md" '/Resend Inc/d; /Buttondown LLC/d; /GitHub Inc/d; /Plausible/d; /Google LLC/d; /Doppler/d; /Better Stack/d; /Flagsmith/d'
run_case "public (<8) non-vacuity floor breach fails rc=1" 1 \
  "public sub-processors table has 7 row\(s\), fewer than 8 floor" \
  --posture "$C18B/compliance-posture.md" \
  --public "$C18B/sub-processors.md" \
  --mirror "$C18B/mirror-sub-processors.md"

# 19. Missing file -> rc=2
run_case "missing posture file exits rc=2" 2 \
  "cannot read posture file" \
  --posture "$TMP/does-not-exist.md" \
  --public "$BASE/sub-processors.md" \
  --mirror "$BASE/mirror-sub-processors.md"

# 20. Symlink input rejected via O_NOFOLLOW -> rc=2
C20="$TMP/c20-symlink"
write_clean_fixture "$C20"
ln -s "$C20/sub-processors.md" "$C20/symlink-public.md"
run_case "symlinked public file rejected rc=2" 2 \
  "cannot read public sub-processors file.*(symbolic links|ELOOP)" \
  --posture "$C20/compliance-posture.md" \
  --public "$C20/symlink-public.md" \
  --mirror "$C20/mirror-sub-processors.md"

# 21. Invalid UTF-8 bytes rejected rc=2 (no uncaught UnicodeDecodeError)
C21="$TMP/c21-bad-utf8"
write_clean_fixture "$C21"
printf '\xff\xfe\x00' > "$C21/mirror-sub-processors.md"
run_case "invalid UTF-8 mirror file exits rc=2" 2 \
  "cannot read mirror sub-processors file" \
  --posture "$C21/compliance-posture.md" \
  --public "$C21/sub-processors.md" \
  --mirror "$C21/mirror-sub-processors.md"

# 22. Malformed posture table (missing heading) -> rc=2
C22="$TMP/c22-malformed-posture"
write_clean_fixture "$C22"
printf '# Empty doc without section\n' > "$C22/compliance-posture.md"
run_case "malformed posture table exits rc=2" 2 \
  "Vendor DPA Status" \
  --posture "$C22/compliance-posture.md" \
  --public "$C22/sub-processors.md" \
  --mirror "$C22/mirror-sub-processors.md"

# 23. Malformed public table (< 5 columns) -> rc=2
C23="$TMP/c23-malformed-public-cols"
write_clean_fixture "$C23"
cat > "$C23/sub-processors.md" <<'EOF'
| Sub-processor | Transfer | DPA Status |
|---|---|---|
| Hetzner Online GmbH | EU | Signed |
EOF
run_case "malformed public table (<5 columns) exits rc=2" 2 \
  "expected >= 5" \
  --posture "$C23/compliance-posture.md" \
  --public "$C23/sub-processors.md" \
  --mirror "$C23/mirror-sub-processors.md"

# 24. Malformed public table (cell count mismatch) -> rc=2
C24="$TMP/c24-malformed-public-cells"
write_clean_fixture "$C24"
printf '| Broken Row | Missing cols |\n' >> "$C24/sub-processors.md"
run_case "malformed public table row cell mismatch exits rc=2" 2 \
  "expected 6" \
  --posture "$C24/compliance-posture.md" \
  --public "$C24/sub-processors.md" \
  --mirror "$C24/mirror-sub-processors.md"

# 25. Auto DPA vendor falsely marked Not executed in public table -> rc=1
C25="$TMP/c25-auto-claims-not-executed"
write_clean_fixture "$C25"
mutate_file "$C25/sub-processors.md" 's/Stripe Inc | Billing | United States | EU-US DPF + SCCs | Auto-incorporated/Stripe Inc | Billing | United States | EU-US DPF + SCCs | Not executed/'
run_case "auto DPA vendor claiming Not executed fails rc=1" 1 \
  "auto DPA vendor 'Stripe Inc' \(posture=auto\) contradicts status" \
  --posture "$C25/compliance-posture.md" \
  --public "$C25/sub-processors.md" \
  --mirror "$C25/mirror-sub-processors.md"

# 26. Signed DPA vendor falsely marked Not executed in public table -> rc=1
C26="$TMP/c26-signed-claims-not-executed"
write_clean_fixture "$C26"
mutate_file "$C26/sub-processors.md" 's/Hetzner Online GmbH | Compute hosting | Finland (EU) | Intra-EU (no third-country transfer) | Signed/Hetzner Online GmbH | Compute hosting | Finland (EU) | Intra-EU (no third-country transfer) | Not executed/'
run_case "signed DPA vendor claiming Not executed fails rc=1" 1 \
  "signed DPA vendor 'Hetzner Online GmbH' \(posture=signed\) contradicts status" \
  --posture "$C26/compliance-posture.md" \
  --public "$C26/sub-processors.md" \
  --mirror "$C26/mirror-sub-processors.md"

# shellcheck disable=SC2031
printf 'passed: %d  failed: %d  cases: %d\n' "$passes" "$fails" "$cases"

# Direct-exit anti-vacuity & conservation floor (ADR-193 / guard-vacuity-floor.test.sh ARMs 1-10d)
# shellcheck disable=SC2031
if [[ $((passes + fails)) -ne "$cases" ]]; then
  # shellcheck disable=SC2031
  printf '[FATAL] accounting: passes(%d) + fails(%d) != cases(%d)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
MIN_CASES=31
if (( cases < MIN_CASES )); then
  printf '[FATAL] anti-vacuity floor: only %d cases ran, expected >= %d\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
# shellcheck disable=SC2031
(( fails == 0 )) || exit 1
