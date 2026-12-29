#!/usr/bin/env bash
set -uo pipefail

# Refuse to run under xtrace: every required secret is bound in this
# process and `bash -x` would print it into the job log (see #7797).
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

# Assert every hand-maintained required build/runtime secret is exported in the
# current environment. Invoke via `doppler run -c prd -- bash <path>` so Doppler
# populates env before we read it.
#
# Drift policy: hand-maintained (brainstorm Decision #5). NEXT_PUBLIC_AGENT_COUNT
# is intentionally excluded — it is a build-time Docker ARG, not a Doppler secret.
#
# `-e` is deliberately NOT set: the loop must continue past each missing key so
# the output enumerates every missing secret in one run. `-u` is safe: `${!key:-}`
# uses an explicit default, which satisfies `-u` on bash 4.4+.

REQUIRED=(
  NEXT_PUBLIC_APP_URL
  NEXT_PUBLIC_SUPABASE_URL
  NEXT_PUBLIC_SUPABASE_ANON_KEY
  NEXT_PUBLIC_SENTRY_DSN
  NEXT_PUBLIC_VAPID_PUBLIC_KEY
  # Management-API token for the post-migration PostgREST reload (#8028).
  # Currently in the prd root; its absence is soaked by the reload hook as
  # "never opted in", so this list is where prd drift goes red. REQUIRED only
  # while the migrate job reads it from the prd root — #7716 item 6 sources the
  # job from the GH secret and flips this entry to FORBIDDEN_IN_PRD (the token
  # has no app-code reader and should not ride in the container env).
  SUPABASE_ACCESS_TOKEN
  # Relay hello-signing key (#12289, PR A of #8211 / #12167): minted by Terraform
  # (random_bytes.proxy_hello_hmac -> doppler_secret.proxy_hello_hmac_key) and read by the
  # session proxy to sign and verify every relayed hello. PRESENCE ONLY, as ruled in F2 (refuses an
  # absent or empty key): the 64-hex shape is checked by the app's startup guard (createProxyServer.no-hello-key), and the
  # Terraform-minted value cannot be malformed without an owner write. A missing key blocks every
  # deploy (hotfixes included) until it exists. REMOVE THIS ENTRY IN THE SAME CHANGE that turns
  # host_proxy_tls_enabled off (the pair is then destroyed); terraform-target-parity.test.ts pins
  # the coupling to that variable's default.
  PROXY_HELLO_HMAC_KEY
)

missing=0
shape_violations=0
SUPABASE_URL_RE='^https://([a-z0-9]{20}\.supabase\.co|api\.soleur\.ai)$'

for key in "${REQUIRED[@]}"; do
  value="${!key:-}"
  if [[ -z "$value" ]]; then
    echo "::error::Required secret missing from Doppler prd: $key"
    missing=$((missing + 1))
  else
    echo "ok $key"
  fi
done

# Canonical-shape assertion for NEXT_PUBLIC_SUPABASE_URL: catches the
# placeholder-leak class (e.g. operator pasting `https://test.supabase.co`
# during a credentials rotation). Mirrored regex sites (edit together):
#   - .github/workflows/reusable-release.yml step "Validate NEXT_PUBLIC_SUPABASE_URL build-arg"
#   - apps/web-platform/lib/supabase/validate-url.ts (CANONICAL_HOSTNAME + PROD_ALLOWED_HOSTS)
url_value="${NEXT_PUBLIC_SUPABASE_URL:-}"
if [[ -n "$url_value" ]]; then
  if [[ ! "$url_value" =~ $SUPABASE_URL_RE ]]; then
    echo "::error::NEXT_PUBLIC_SUPABASE_URL has non-canonical value (likely a placeholder leak)"
    echo "::error::Expected: https://<20-char-ref>.supabase.co or https://api.soleur.ai"
    shape_violations=$((shape_violations + 1))
  fi
fi

# JWT-claims assertion for NEXT_PUBLIC_SUPABASE_ANON_KEY: catches the
# placeholder/test-fixture leak class AND the service-role-key paste class
# (silent RLS bypass — strictly worse than test-fixture leak). Mirrored sites:
#   - .github/workflows/reusable-release.yml step "Validate NEXT_PUBLIC_SUPABASE_ANON_KEY build-arg"
#   - apps/web-platform/lib/supabase/validate-anon-key.ts (assertProdSupabaseAnonKey)
#   - plugins/soleur/skills/preflight/SKILL.md Check 5 Step 5.4
key_value="${NEXT_PUBLIC_SUPABASE_ANON_KEY:-}"
if [[ -n "$key_value" ]]; then
  # Strip CR/LF defensively (Doppler write paths that pass through CRLF tools).
  key_clean="${key_value//$'\r'/}"
  key_clean="${key_clean//$'\n'/}"
  dot_count=$(printf '%s' "$key_clean" | tr -cd '.' | wc -c)
  if [[ "$dot_count" -ne 2 ]]; then
    echo "::error::NEXT_PUBLIC_SUPABASE_ANON_KEY is not a 3-segment JWT"
    shape_violations=$((shape_violations + 1))
  else
    payload=$(printf '%s' "$key_clean" | cut -d. -f2)
    pad=$(( (4 - ${#payload} % 4) % 4 ))
    if [[ $pad -gt 0 ]]; then
      padded="$payload$(printf '=%.0s' $(seq 1 $pad))"
    else
      padded="$payload"
    fi
    json=$(printf '%s' "$padded" | tr '_-' '/+' | base64 -d 2>/dev/null || true)
    if [[ -z "$json" ]]; then
      echo "::error::NEXT_PUBLIC_SUPABASE_ANON_KEY payload is not valid base64url"
      shape_violations=$((shape_violations + 1))
    else
      iss=$(printf '%s' "$json" | jq -r '.iss // ""' 2>/dev/null || echo "")
      role=$(printf '%s' "$json" | jq -r '.role // ""' 2>/dev/null || echo "")
      ref=$(printf '%s' "$json" | jq -r '.ref // ""' 2>/dev/null || echo "")
      # Strip CR/LF before echo to defend against log injection via crafted claims.
      iss_safe="${iss//[$'\n\r']/}"
      role_safe="${role//[$'\n\r']/}"
      ref_safe="${ref//[$'\n\r']/}"
      if [[ "$iss" != "supabase" ]]; then
        echo "::error::NEXT_PUBLIC_SUPABASE_ANON_KEY iss=\"$iss_safe\", expected \"supabase\""
        shape_violations=$((shape_violations + 1))
      fi
      if [[ "$role" != "anon" ]]; then
        echo "::error::NEXT_PUBLIC_SUPABASE_ANON_KEY role=\"$role_safe\", expected \"anon\" (service_role in browser bundle = silent RLS bypass)"
        shape_violations=$((shape_violations + 1))
      fi
      if [[ ! "$ref" =~ ^[a-z0-9]{20}$ ]]; then
        echo "::error::NEXT_PUBLIC_SUPABASE_ANON_KEY ref=\"$ref_safe\" does not match canonical 20-char shape"
        shape_violations=$((shape_violations + 1))
      else
        case "$ref" in
          test*|placeholder*|example*|service*|local*|dev*|stub*)
            echo "::error::NEXT_PUBLIC_SUPABASE_ANON_KEY ref=\"$ref_safe\" is a placeholder/test-fixture value"
            shape_violations=$((shape_violations + 1))
            ;;
        esac
        # Cross-check ref against URL canonical first label (skipped for
        # custom-domain `api.soleur.ai` — CI's `dig +short CNAME` step is
        # load-bearing for that case; this Doppler-side gate trusts JWT ref).
        url_for_check="${NEXT_PUBLIC_SUPABASE_URL:-}"
        url_host=$(printf '%s' "$url_for_check" | sed -E 's#^https://##; s#/.*$##')
        if [[ "$url_host" =~ ^[a-z0-9]{20}\.supabase\.co$ ]]; then
          expected_ref="${url_host%%.*}"
          if [[ "$ref" != "$expected_ref" ]]; then
            echo "::error::NEXT_PUBLIC_SUPABASE_ANON_KEY ref=\"$ref_safe\" does not match URL canonical ref=\"$expected_ref\""
            shape_violations=$((shape_violations + 1))
          fi
        fi
      fi
    fi
  fi
fi

# Shape assertion for GITHUB_CLIENT_ID: GitHub App user-OAuth client_ids
# match `^Iv23[A-Za-z0-9]{16}$`. Catches the operator-paste class where an
# OAuth App client_id (`Ov23...`) or a placeholder is written into Doppler
# prd. A wrong client_id surfaces to users as
#   "The redirect_uri is not associated with this application"
# because GitHub looks up the App's callback list by client_id.
# See: knowledge-base/project/learnings/integration-issues/2026-05-04-github-app-callback-url-three-entries.md
#
# Failure mode: WARN, not error. Rationale: GitHub may add new App-tier
# prefixes (e.g., `Iv24...` or longer suffixes) in the future. Failing
# closed on a regex tied to an externally-controlled format would block
# all prod releases — strictly worse user impact than the operator-paste
# class this catches. If the warning fires for a known-good value, set
# SOLEUR_SKIP_GITHUB_CLIENT_ID_SHAPE=1 to suppress AND open an issue to
# update the regex. The check still fires AGAINST clearly-wrong values
# (Ov23..., placeholders, wrong length) — those should be investigated
# even though they only WARN.
GITHUB_CLIENT_ID_RE='^Iv23[A-Za-z0-9]{16}$'
gh_client_id="${GITHUB_CLIENT_ID:-}"
if [[ -n "$gh_client_id" && -z "${SOLEUR_SKIP_GITHUB_CLIENT_ID_SHAPE:-}" ]]; then
  if [[ ! "$gh_client_id" =~ $GITHUB_CLIENT_ID_RE ]]; then
    # Echo only the first 4 chars to avoid leaking unknown values into logs.
    prefix="${gh_client_id:0:4}"
    echo "::warning::GITHUB_CLIENT_ID has non-canonical shape (prefix=\"${prefix}…\"); expected GitHub App user-OAuth format Iv23<16 chars>. If GitHub has changed the App client_id format, set SOLEUR_SKIP_GITHUB_CLIENT_ID_SHAPE=1 and open an issue to update the regex."
  fi
fi

# Shape assertions for GH_APP_DRIFTGUARD_* (drift-guard credentials).
# WARN-not-error per the GITHUB_CLIENT_ID rationale above: the GitHub App
# database-ID range expands over time and base64 strictness shouldn't
# block prod releases. The actual binding test is the workflow's own
# `openssl rsa -check` on the decoded PEM and `[[ =~ ^[1-9][0-9]+$ ]]`
# on APP_ID — these are run-time, not pre-flight, controls.
#
# See: knowledge-base/project/specs/archive/20261013-014038-feat-3187-gh-app-drift-guard/spec.md
#
# GH_APP_DRIFTGUARD_APP_ID: numeric App database ID, 5–10 digits.
gh_app_id="${GH_APP_DRIFTGUARD_APP_ID:-}"
if [[ -n "$gh_app_id" && -z "${SOLEUR_SKIP_GH_APP_DRIFTGUARD_APP_ID_SHAPE:-}" ]]; then
  # Loose range (2-12 digits) accommodates today's ~7-digit App IDs
  # plus headroom for GitHub's eventual ID-space growth. Single-digit
  # IDs and obvious paste artifacts (client_id `Iv23...`) still fail.
  if [[ ! "$gh_app_id" =~ ^[1-9][0-9]{1,11}$ ]]; then
    prefix="${gh_app_id:0:4}"
    echo "::warning::GH_APP_DRIFTGUARD_APP_ID has non-canonical shape (prefix=\"${prefix}…\"); expected positive integer 2–12 digits (GitHub App database ID). Set SOLEUR_SKIP_GH_APP_DRIFTGUARD_APP_ID_SHAPE=1 to suppress."
  fi
fi

# GH_APP_DRIFTGUARD_PRIVATE_KEY_B64: base64-decodable; decoded value must
# start with `-----BEGIN`. Does NOT validate the RSA key itself (the
# workflow does that at run-time via `openssl rsa -check`).
gh_app_pem_b64="${GH_APP_DRIFTGUARD_PRIVATE_KEY_B64:-}"
if [[ -n "$gh_app_pem_b64" && -z "${SOLEUR_SKIP_GH_APP_DRIFTGUARD_PEM_SHAPE:-}" ]]; then
  decoded_head=$(printf '%s' "$gh_app_pem_b64" | base64 -d 2>/dev/null | head -c 11)
  if [[ "$decoded_head" != "-----BEGIN" ]]; then
    echo "::warning::GH_APP_DRIFTGUARD_PRIVATE_KEY_B64 did not base64-decode to a PEM block (expected leading \"-----BEGIN\"). Set SOLEUR_SKIP_GH_APP_DRIFTGUARD_PEM_SHAPE=1 to suppress."
  fi
fi

# Forbidden-in-prd assertion for dev-only sign-in panel (R3).
# These keys gate the developer multi-account QA panel and seeded test
# users. Their presence in Doppler `prd` is a hard invariant violation:
#   - FLAG_DEV_SIGNIN=1 in prd would render the panel server-side and
#     enable POST /api/auth/dev-signin against the prd Supabase project
#     (auth bypass). The panel and route also have build-time NODE_ENV
#     guards, but those defenses are belt-and-suspenders to this preflight.
#   - DEV_USER_*_PASSWORD in prd would only matter if dev-N users were
#     also seeded into the prd Supabase project (see hr-dev-prd-distinct-
#     supabase-projects); their absence here is the canary.
#   - OPENCODE_BROKER_ENCRYPTION_KEY in web-platform prd violates the sibling
#     broker secret-isolation boundary (#14404 Stage-2 PR C, CTO T43): the broker
#     envelope key must live only in the dedicated broker container scope, never
#     in the web-platform Doppler prd env.
# Detection runs in the same prd-secret enumeration the rest of this
# script does — if any are exported by `doppler run -c prd`, fail.
FORBIDDEN_IN_PRD=(
  FLAG_DEV_SIGNIN
  DEV_USER_1_PASSWORD
  DEV_USER_2_PASSWORD
  DEV_USER_3_PASSWORD
  OPENCODE_BROKER_ENCRYPTION_KEY
)
forbidden_present=0
for key in "${FORBIDDEN_IN_PRD[@]}"; do
  value="${!key:-}"
  if [[ -n "$value" ]]; then
    echo "::error::Dev-only secret leaked into Doppler prd: $key"
    forbidden_present=$((forbidden_present + 1))
  fi
done

if [[ "$missing" -gt 0 ]]; then
  echo "::error::$missing required secret(s) missing from Doppler prd"
  exit 1
fi

if [[ "$shape_violations" -gt 0 ]]; then
  echo "::error::$shape_violations NEXT_PUBLIC_* shape violation(s) in Doppler prd"
  exit 1
fi

if [[ "$forbidden_present" -gt 0 ]]; then
  echo "::error::$forbidden_present dev-only secret(s) present in Doppler prd (must be unset)"
  exit 1
fi

echo "::notice::All ${#REQUIRED[@]} required secrets present in Doppler prd"

# --- env-fallback mirror invariant (ADR-038 §Fallback semantics) -----------
# Every RUNTIME_FLAG MUST have a corresponding env var in Doppler that mirrors
# the prd-segment Flagsmith state. Without it, the fallback path (Flagsmith
# outage → env) is broken.
MIRROR_FLAGS=("FLAG_TEAM_WORKSPACE_INVITE" "FLAG_BYOK_DELEGATIONS")
mirror_missing=0
for flag in "${MIRROR_FLAGS[@]}"; do
  val=$(doppler secrets get "$flag" -p soleur -c prd --plain 2>/dev/null || echo "")
  if [[ -z "$val" ]]; then
    echo "::error::env-fallback mirror: $flag must be defined in Doppler soleur/prd to mirror Flagsmith prd-segment state"
    mirror_missing=$((mirror_missing + 1))
  fi
done
if [[ "$mirror_missing" -gt 0 ]]; then
  exit 1
fi
