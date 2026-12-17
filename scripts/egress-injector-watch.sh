#!/usr/bin/env bash
# egress-injector-watch.sh — Obligations 9 & 11 daily read-only watcher (#11637 PR-3d3b Part 1, #13946).
#
# Checks:
#   1. Obligation 9 (upstream release & GHSA poll): queries paradigmxyz/iron-proxy latest release
#      and security advisories via scripts/lib/bearer-curl.sh (ADR-280). Fails closed on API/JSON
#      error or any open published GHSA (ghsa_open_count > 0); records upstream_release_status as
#      current | newer_available | stale_90d.
#   2. Obligation 9 (pinned GHCR image CVE scan, counts-only): scans ghcr.io/<mirror_repo>@<digest>
#      with Grype into a 0700 scratch dir under RUNNER_TEMP (deleted on EXIT). Parses severity counts
#      only — NEVER prints CVE IDs, package names, versions, or raw Grype output on this public repo.
#      Fails closed on scanner/JSON error or fixable_critical + fixable_high > 0.
#   3. Obligation 11 / CLO L3, L24 (recurring GHCR private visibility on BOTH packages): verifies
#      orgs/jikig-ai/packages/container/iron-proxy AND orgs/jikig-ai/packages/container/soleur-web-platform
#      both answer HTTP 200 with .visibility == "private". Fails closed otherwise.
#
# Single source of truth: reads digest, mirror_repo, and mirror_tag from
# apps/web-platform/infra/iron-proxy-image.provenance.md (zero hardcoded digest or binary-sha256 literals).
#
# Exit codes:
#   0  all checks passed
#   1  one or more checks failed (or setup/API/scanner error)
#   78 refused to run under xtrace (#7797)

set -euo pipefail
case "$-" in
  *x*) printf '::error::[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
case "$ROOT" in
  ""|/|//|/.|*/../*|*/..) printf '::error::EGRESS_INJECTOR_WATCH_FAIL stage=setup unsafe ROOT\n' >&2; exit 1 ;;
  /*) ;;
  *) printf '::error::EGRESS_INJECTOR_WATCH_FAIL stage=setup relative ROOT\n' >&2; exit 1 ;;
esac

readonly API_BASE="https://api.github.com"
readonly UPSTREAM_GH_REPO="paradigmxyz/iron-proxy"
readonly WEB_PLATFORM_PACKAGE="soleur-web-platform"

PROVENANCE_FILE="${PROVENANCE_FILE:-${ROOT}/apps/web-platform/infra/iron-proxy-image.provenance.md}"
GRYPE_BIN="${GRYPE_BIN:-grype}"
NOW_EPOCH="${NOW_EPOCH:-}"
BEARER_CURL_LIB="${ROOT}/scripts/lib/bearer-curl.sh"

# Test seams are disabled in GitHub Actions so an earlier workflow step cannot redirect inputs.
if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then
  PROVENANCE_FILE="${ROOT}/apps/web-platform/infra/iron-proxy-image.provenance.md"
  GRYPE_BIN="grype"
  NOW_EPOCH=""
fi

fail_fatal() {
  local stage="$1" msg="${2//[$'\r\n']/ }"
  printf '::error::EGRESS_INJECTOR_WATCH_FAIL stage=%s %s\n' "$stage" "$msg" >&2
  exit 1
}

# shellcheck source=scripts/lib/bearer-curl.sh
source "$BEARER_CURL_LIB" || fail_fatal setup "could not load scripts/lib/bearer-curl.sh"

command -v jq >/dev/null 2>&1 || fail_fatal setup "jq is not installed"
command -v python3 >/dev/null 2>&1 || fail_fatal setup "python3 is not installed"
command -v "$GRYPE_BIN" >/dev/null 2>&1 || fail_fatal setup "grype is not installed"

# Resolve GitHub API token by variable name (value is never expanded into argv or error text).
TOKEN_VAR=""
if [[ -n "${GH_TOKEN:+x}" ]]; then
  TOKEN_VAR="GH_TOKEN"
elif [[ -n "${GITHUB_TOKEN:+x}" ]]; then
  TOKEN_VAR="GITHUB_TOKEN"
else
  fail_fatal setup "GH_TOKEN or GITHUB_TOKEN must be set"
fi

if ! bc_ok_var "$TOKEN_VAR"; then
  bc_refuse egress-injector-watch "$TOKEN_VAR" || true
  fail_fatal setup "${TOKEN_VAR} has an unexpected shape; refusing to send"
fi

# Parse pinned fields from the provenance Pin table (strict 1-row match per field).
pin_field() {
  local field="$1" n val
  n="$(grep -cE "^\|[[:space:]]*${field}[[:space:]]*\|" "$PROVENANCE_FILE" || true)"
  [[ "$n" == "1" ]] || fail_fatal pin "field ${field}: expected exactly 1 row, found ${n:-0}"
  val="$(sed -nE "s/^\|[[:space:]]*${field}[[:space:]]*\|[[:space:]]*\`?([^\`|]*)\`?[[:space:]]*\|.*$/\1/p" "$PROVENANCE_FILE")" \
    || fail_fatal pin "field ${field}: could not read row"
  val="${val%"${val##*[![:space:]]}"}"
  [[ -n "$val" ]] || fail_fatal pin "field ${field}: empty value cell"
  printf '%s' "$val"
  return 0
}

[[ -r "$PROVENANCE_FILE" ]] || fail_fatal pin "provenance file not readable"
PIN_DIGEST="$(pin_field digest)"
MIRROR_REPO="$(pin_field mirror_repo)"
MIRROR_TAG="$(pin_field mirror_tag)"

[[ "$PIN_DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] || fail_fatal pin "digest has unexpected shape"
[[ "$MIRROR_REPO" =~ ^[a-z0-9._-]+/[a-z0-9._-]+$ ]] || fail_fatal pin "mirror_repo has unexpected shape"
[[ "$MIRROR_TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail_fatal pin "mirror_tag has unexpected shape"

GHCR_ORG="${MIRROR_REPO%%/*}"
INJECTOR_PACKAGE="${MIRROR_REPO#*/}"

if [[ -n "$NOW_EPOCH" ]]; then
  [[ "$NOW_EPOCH" =~ ^[0-9]+$ ]] || fail_fatal setup "NOW_EPOCH must be an integer unix timestamp"
else
  NOW_EPOCH="$(date -u +%s)"
fi

# 0700 scratch dir under RUNNER_TEMP (cleaned unconditionally on EXIT).
SCRATCH_BASE="${RUNNER_TEMP:-/tmp}"
case "$SCRATCH_BASE" in
  ""|/|//|/.|*/../*|*/..) fail_fatal setup "unsafe RUNNER_TEMP path" ;;
  /proc/*|/sys/*|/dev/*) fail_fatal setup "synthetic-fs RUNNER_TEMP path" ;;
  /*) ;;
  *) fail_fatal setup "relative RUNNER_TEMP path" ;;
esac
[[ -d "$SCRATCH_BASE" ]] || fail_fatal setup "RUNNER_TEMP directory does not exist"

assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

umask 077
SCRATCH_DIR="$(mktemp -d "${SCRATCH_BASE%/}/egress-injector-watch.XXXXXXXX")"
assert_fixture_dir "$SCRATCH_DIR"
[[ -d "$SCRATCH_DIR" ]] || fail_fatal setup "scratch dir missing"
chmod 0700 "$SCRATCH_DIR"

# shellcheck disable=SC2329
cleanup() {
  if [[ -n "${SCRATCH_DIR:-}" && "$SCRATCH_DIR" == /* && "$SCRATCH_DIR" != "/" ]]; then
    rm -rf -- "$SCRATCH_DIR"
  fi
  return 0
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

FAILURES=0

# Authenticated GitHub REST GET writing response body to <outfile> and printing HTTP status code.
# Prints "TRANSPORT_ERROR" and returns 1 on curl transport failure.
gh_api_get() {
  local url="$1" outfile="$2" http_code rc=0
  if http_code="$(bc_curl egress-injector-watch "Authorization:Bearer :${TOKEN_VAR}" -- \
    --proto '=https' --tlsv1.2 --connect-timeout 10 --max-time 30 \
    --retry 2 --retry-delay 2 -sS -o "$outfile" -w '%{http_code}' \
    -H 'Accept: application/vnd.github+json' \
    -H 'X-GitHub-Api-Version: 2022-11-28' \
    "$url" 2>"${SCRATCH_DIR}/curl.stderr")"; then
    rc=0
  else
    rc=$?
  fi
  if [[ "$rc" -ne 0 || ! "$http_code" =~ ^[0-9]{3}$ ]]; then
    printf 'TRANSPORT_ERROR'
    return 1
  fi
  printf '%s' "$http_code"
  return 0
}

# ---------------------------------------------------------------------------
# Check 1 — Obligation 9: upstream release & GHSA poll
# ---------------------------------------------------------------------------
UPSTREAM_RELEASE_STATUS="error"
GHSA_OPEN_COUNT="error"

RELEASE_JSON="${SCRATCH_DIR}/release.json"
RELEASE_CODE=""
if RELEASE_CODE="$(gh_api_get "${API_BASE}/repos/${UPSTREAM_GH_REPO}/releases/latest" "$RELEASE_JSON")"; then
  if [[ "$RELEASE_CODE" != "200" ]]; then
    printf '::error::EGRESS_INJECTOR_WATCH_UPSTREAM check=release http_code=%s\n' "$RELEASE_CODE" >&2
    FAILURES=$((FAILURES + 1))
  elif ! jq -e 'type == "object" and (.tag_name | type == "string" and length > 0) and (.published_at | type == "string" and length > 0)' "$RELEASE_JSON" >/dev/null 2>&1; then
    printf '::error::EGRESS_INJECTOR_WATCH_UPSTREAM check=release reason=invalid_json\n' >&2
    FAILURES=$((FAILURES + 1))
  else
    LATEST_TAG="$(jq -r '.tag_name' "$RELEASE_JSON")"
    PUBLISHED_AT="$(jq -r '.published_at' "$RELEASE_JSON")"
    PUBLISHED_EPOCH=""
    if PUBLISHED_EPOCH="$(python3 -I - "$PUBLISHED_AT" <<'PY'
import datetime, sys
raw = sys.argv[1].strip()
if raw.endswith("Z"):
    raw = raw[:-1] + "+00:00"
dt = datetime.datetime.fromisoformat(raw)
if dt.tzinfo is None:
    sys.exit(1)
print(int(dt.timestamp()))
PY
)"; then
      LATEST_NORM="${LATEST_TAG#v}"
      PINNED_NORM="${MIRROR_TAG#v}"
      AGE_DAYS=$(( (NOW_EPOCH - PUBLISHED_EPOCH) / 86400 ))
      if [[ "$LATEST_NORM" != "$PINNED_NORM" ]]; then
        UPSTREAM_RELEASE_STATUS="newer_available"
      elif (( AGE_DAYS >= 90 )); then
        UPSTREAM_RELEASE_STATUS="stale_90d"
      else
        UPSTREAM_RELEASE_STATUS="current"
      fi
    else
      printf '::error::EGRESS_INJECTOR_WATCH_UPSTREAM check=release reason=invalid_published_at\n' >&2
      FAILURES=$((FAILURES + 1))
    fi
  fi
else
  printf '::error::EGRESS_INJECTOR_WATCH_UPSTREAM check=release reason=transport_error\n' >&2
  FAILURES=$((FAILURES + 1))
fi

ADVISORIES_JSON="${SCRATCH_DIR}/advisories.json"
ADVISORIES_CODE=""
if ADVISORIES_CODE="$(gh_api_get "${API_BASE}/repos/${UPSTREAM_GH_REPO}/security-advisories" "$ADVISORIES_JSON")"; then
  if [[ "$ADVISORIES_CODE" != "200" ]]; then
    printf '::error::EGRESS_INJECTOR_WATCH_GHSA http_code=%s\n' "$ADVISORIES_CODE" >&2
    FAILURES=$((FAILURES + 1))
  elif ! jq -e 'type == "array"' "$ADVISORIES_JSON" >/dev/null 2>&1; then
    printf '::error::EGRESS_INJECTOR_WATCH_GHSA reason=invalid_json\n' >&2
    FAILURES=$((FAILURES + 1))
  else
    GHSA_OPEN_COUNT="$(jq -r '[.[] | select((.state // "published") == "published" and (.withdrawn_at // null) == null)] | length' "$ADVISORIES_JSON")"
    if [[ ! "$GHSA_OPEN_COUNT" =~ ^[0-9]+$ ]]; then
      GHSA_OPEN_COUNT="error"
      printf '::error::EGRESS_INJECTOR_WATCH_GHSA reason=parse_error\n' >&2
      FAILURES=$((FAILURES + 1))
    elif (( GHSA_OPEN_COUNT > 0 )); then
      printf '::error::EGRESS_INJECTOR_WATCH_GHSA open_count=%s\n' "$GHSA_OPEN_COUNT" >&2
      FAILURES=$((FAILURES + 1))
    fi
  fi
else
  printf '::error::EGRESS_INJECTOR_WATCH_GHSA reason=transport_error\n' >&2
  FAILURES=$((FAILURES + 1))
fi

# ---------------------------------------------------------------------------
# Check 2 — Obligation 9: pinned GHCR image CVE scan (counts-only)
# ---------------------------------------------------------------------------
CVE_CRITICAL="error"
CVE_HIGH="error"
CVE_MEDIUM="error"
CVE_LOW="error"
CVE_NEGLIGIBLE="error"
CVE_FIXABLE_CRITICAL="error"
CVE_FIXABLE_HIGH="error"

assert_fixture_dir "$SCRATCH_DIR"
GRYPE_JSON="${SCRATCH_DIR}/grype.json"
GRYPE_RC=0
if timeout 300 "$GRYPE_BIN" "registry:ghcr.io/${MIRROR_REPO}@${PIN_DIGEST}" -o json --file "$GRYPE_JSON" \
  >"${SCRATCH_DIR}/grype.stdout" 2>"${SCRATCH_DIR}/grype.stderr"; then
  GRYPE_RC=0
else
  GRYPE_RC=$?
fi

if [[ "$GRYPE_RC" -ne 0 ]]; then
  printf '::error::EGRESS_INJECTOR_WATCH_CVE status=scan_error rc=%s\n' "$GRYPE_RC" >&2
  FAILURES=$((FAILURES + 1))
elif [[ ! -r "$GRYPE_JSON" ]] || ! jq -e 'type == "object" and (.matches | type == "array")' "$GRYPE_JSON" >/dev/null 2>&1; then
  printf '::error::EGRESS_INJECTOR_WATCH_CVE status=invalid_json\n' >&2
  FAILURES=$((FAILURES + 1))
else
  COUNTS_LINE=""
  if COUNTS_LINE="$(jq -r '
    def sev: (.vulnerability.severity // "" | ascii_downcase);
    def fixable: ((.vulnerability.fix.state // "" | ascii_downcase) == "fixed");
    [
      ([.matches[] | select(sev == "critical")] | length),
      ([.matches[] | select(sev == "high")] | length),
      ([.matches[] | select(sev == "medium")] | length),
      ([.matches[] | select(sev == "low")] | length),
      ([.matches[] | select(sev == "negligible")] | length),
      ([.matches[] | select(sev == "critical" and fixable)] | length),
      ([.matches[] | select(sev == "high" and fixable)] | length)
    ] | map(tostring) | join(" ")
  ' "$GRYPE_JSON" 2>/dev/null)"; then
    read -r CVE_CRITICAL CVE_HIGH CVE_MEDIUM CVE_LOW CVE_NEGLIGIBLE CVE_FIXABLE_CRITICAL CVE_FIXABLE_HIGH <<<"$COUNTS_LINE"
    if [[ ! "$CVE_CRITICAL" =~ ^[0-9]+$ || ! "$CVE_HIGH" =~ ^[0-9]+$ || ! "$CVE_MEDIUM" =~ ^[0-9]+$ || ! "$CVE_LOW" =~ ^[0-9]+$ || ! "$CVE_NEGLIGIBLE" =~ ^[0-9]+$ || ! "$CVE_FIXABLE_CRITICAL" =~ ^[0-9]+$ || ! "$CVE_FIXABLE_HIGH" =~ ^[0-9]+$ ]]; then
      CVE_CRITICAL="error"; CVE_HIGH="error"; CVE_MEDIUM="error"; CVE_LOW="error"
      CVE_NEGLIGIBLE="error"; CVE_FIXABLE_CRITICAL="error"; CVE_FIXABLE_HIGH="error"
      printf '::error::EGRESS_INJECTOR_WATCH_CVE status=count_parse_error\n' >&2
      FAILURES=$((FAILURES + 1))
    elif (( CVE_FIXABLE_CRITICAL + CVE_FIXABLE_HIGH > 0 )); then
      printf '::error::EGRESS_INJECTOR_WATCH_CVE critical=%s high=%s medium=%s low=%s negligible=%s fixable_critical=%s fixable_high=%s\n' \
        "$CVE_CRITICAL" "$CVE_HIGH" "$CVE_MEDIUM" "$CVE_LOW" "$CVE_NEGLIGIBLE" "$CVE_FIXABLE_CRITICAL" "$CVE_FIXABLE_HIGH" >&2
      FAILURES=$((FAILURES + 1))
    fi
  else
    printf '::error::EGRESS_INJECTOR_WATCH_CVE status=jq_error\n' >&2
    FAILURES=$((FAILURES + 1))
  fi
fi

# ---------------------------------------------------------------------------
# Check 3 — Obligation 11 (CLO L3, L24): recurring GHCR private visibility on BOTH packages
# ---------------------------------------------------------------------------
check_ghcr_private() {
  local pkg="$1" outfile="${SCRATCH_DIR}/pkg-${1}.json" code="" raw_vis="" vis="unknown"
  if code="$(gh_api_get "${API_BASE}/orgs/${GHCR_ORG}/packages/container/${pkg}" "$outfile")"; then
    if [[ "$code" != "200" ]]; then
      vis="http_${code}"
    elif ! jq -e 'type == "object" and (.visibility | type == "string")' "$outfile" >/dev/null 2>&1; then
      vis="invalid_json"
    else
      raw_vis="$(jq -r '.visibility' "$outfile")"
      case "$raw_vis" in
        private|public|internal) vis="$raw_vis" ;;
        *) vis="unknown" ;;
      esac
    fi
  else
    vis="transport_error"
  fi
  printf '%s' "$vis"
  return 0
}

VIS_IRON_PROXY="$(check_ghcr_private "$INJECTOR_PACKAGE")"
if [[ "$VIS_IRON_PROXY" != "private" ]]; then
  printf '::error::EGRESS_INJECTOR_WATCH_VISIBILITY package=%s/%s visibility=%s expected=private\n' \
    "$GHCR_ORG" "$INJECTOR_PACKAGE" "$VIS_IRON_PROXY" >&2
  FAILURES=$((FAILURES + 1))
fi

VIS_WEB_PLATFORM="$(check_ghcr_private "$WEB_PLATFORM_PACKAGE")"
if [[ "$VIS_WEB_PLATFORM" != "private" ]]; then
  printf '::error::EGRESS_INJECTOR_WATCH_VISIBILITY package=%s/%s visibility=%s expected=private\n' \
    "$GHCR_ORG" "$WEB_PLATFORM_PACKAGE" "$VIS_WEB_PLATFORM" >&2
  FAILURES=$((FAILURES + 1))
fi

OVERALL_STATUS="ok"
if (( FAILURES > 0 )); then
  OVERALL_STATUS="fail"
fi

printf 'EGRESS_INJECTOR_WATCH status=%s upstream_release_status=%s ghsa_open_count=%s cve_critical=%s cve_high=%s cve_medium=%s cve_low=%s cve_negligible=%s cve_fixable_critical=%s cve_fixable_high=%s ghcr_visibility_iron_proxy=%s ghcr_visibility_web_platform=%s\n' \
  "$OVERALL_STATUS" "$UPSTREAM_RELEASE_STATUS" "$GHSA_OPEN_COUNT" \
  "$CVE_CRITICAL" "$CVE_HIGH" "$CVE_MEDIUM" "$CVE_LOW" "$CVE_NEGLIGIBLE" "$CVE_FIXABLE_CRITICAL" "$CVE_FIXABLE_HIGH" \
  "$VIS_IRON_PROXY" "$VIS_WEB_PLATFORM"

if (( FAILURES > 0 )); then
  exit 1
fi
exit 0
