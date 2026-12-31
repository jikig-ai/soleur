#!/usr/bin/env bash
# egress-injector-watch.sh — Obligations 9 & 11 daily read-only watcher (#11637 PR-3d3b Part 1, #13946).
#
# Checks:
#   1. Obligation 9 (upstream release & GHSA poll): queries paradigmxyz/iron-proxy latest release
#      and security advisories via scripts/lib/bearer-curl.sh (ADR-280). Records
#      upstream_release_status as current | newer_available | stale_90d. An advisory is closed only
#      when the pinned version provably has the fix: it lists at least one entry, and every entry has
#      one strict X.Y.Z fixed version at or below the pin and a range in which no bound reaches that
#      version (a range with only a lower bound qualifies). Everything else is open. Rows in a state
#      that is not live, or with a withdrawal date, are left out of both counts. Fails closed on
#      API/JSON error, on a full page (100 rows, so more may exist) or on any open advisory
#      (ghsa_open_count > 0). ghsa_published_count is for information. Our own build's tag is
#      vX.Y.Z-soleur.N: only its base vX.Y.Z is compared with upstream.
#      It also reads the release list and fails (upstream_review=overdue) when any stable release newer
#      than both that base and the pin table's upstream_reviewed row is more than 21 days old. The oldest
#      such release decides, because upstream publishes too often for the newest to get that old. To clear
#      it, review the releases and raise upstream_reviewed
#      (knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md). upstream_unreviewed counts the
#      releases that wait, overdue or not. A plain vX.Y.Z marked as a prerelease counts too. An
#      upstream_reviewed that is not in the list fails the check: a mistyped, too high version would
#      otherwise count every later release as reviewed.
#      Limit: a patch release of an older line (v0.56.1 after v0.65.0 was reviewed) does not count as
#      unreviewed. Upstream has published none so far; when it does, change this rule (CTO ruling, 2026-12-27).
#      An advisory or a scanner finding against the pin still fails the check.
#   2. Obligation 9 (pinned GHCR image CVE scan, counts-only): scans ghcr.io/<mirror_repo>@<digest>
#      with Grype into a 0700 scratch dir under RUNNER_TEMP (deleted on EXIT). Parses severity counts
#      only — NEVER prints CVE IDs, package names, versions, or raw Grype output on this public repo.
#      A finding is gating when it is fixable and critical, high or of unknown severity. Any gating
#      finding in the whole image fails the check, and so does a scanner/JSON error. For information,
#      gating findings are split into binary (the one file we ship) and userland (the image's base
#      packages). The classifier is scripts/lib/injector-image-cve.jq, shared with our own build. It also
#      fails the check on a row that is neither, on totals that do not add up, on a fix state it does not know, on
#      hidden findings, on the scanner's warning that it has poor data for the system, on a report that names no
#      operating system with its version, and on an image whose Go modules or system packages it could not list. First, the scanner must find one known-vulnerable
#      package of each kind (cve_canary); without that a clean result proves nothing. The scanner's settings are
#      scripts/lib/injector-scan/grype.yaml only: no other settings file and no GRYPE_* variable can change them.
#   3. Obligation 11 / CLO L3, L24 (recurring GHCR private visibility on BOTH packages): verifies
#      orgs/jikig-ai/packages/container/iron-proxy AND orgs/jikig-ai/packages/container/soleur-web-platform
#      both answer HTTP 200 with .visibility == "private". Fails closed otherwise.
#
# The findings word (#14995): the last field of the summary line, also written to $GITHUB_OUTPUT as findings=<word>.
# The workflow's second Sentry monitor reads it.
#   finding      a critical finding with a fix, or an open upstream advisory, whatever else failed
#   clear        the scan and the advisory read both finished and found neither. The run can still be red for another
#                reason, such as a fixable high finding, a public package or an overdue review
#   unmeasured   anything else. A run that ends before the summary writes no word, and the monitor reads that as an error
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
command -v timeout >/dev/null 2>&1 || fail_fatal setup "timeout is not installed"
# GRYPE_* variables override the settings file, so one could hide findings.
STRAY="$(compgen -e | grep -E '^GRYPE_' | grep -vxE 'GRYPE_(VERSION|SHA256|DB_CACHE_DIR|BIN)' || true)"
[[ -z "$STRAY" ]] || fail_fatal setup "a variable that changes the scanner is set (${STRAY//$'\n'/ })"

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
UPSTREAM_REVIEWED="$(pin_field upstream_reviewed)"

[[ "$PIN_DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] || fail_fatal pin "digest has unexpected shape"
[[ "$MIRROR_REPO" =~ ^[a-z0-9._-]+/[a-z0-9._-]+$ ]] || fail_fatal pin "mirror_repo has unexpected shape"
[[ "$MIRROR_TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-soleur\.[1-9][0-9]*)?$ ]] || fail_fatal pin "mirror_tag has unexpected shape"
[[ "$UPSTREAM_REVIEWED" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail_fatal pin "upstream_reviewed has unexpected shape"
# The upstream release our image is built from.
BASE_TAG="${MIRROR_TAG%-soleur.*}"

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
UPSTREAM_REVIEW="error"
UPSTREAM_UNREVIEWED="error"
GHSA_OPEN_COUNT="error"
GHSA_PUBLISHED_COUNT="error"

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
    if PUBLISHED_EPOCH="$(python3 -I - "$PUBLISHED_AT" 2>/dev/null <<'PY'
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
      PINNED_NORM="${BASE_TAG#v}"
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

# The review check. Pages of 100, newest first; the last page read must not be full, or older releases
# could be hidden.
readonly REVIEW_DAYS=21
readonly RELEASE_PAGES=5
RELEASES_REASON=""
for (( page = 1; page <= RELEASE_PAGES; page++ )); do
  RELEASES_JSON="${SCRATCH_DIR}/releases-${page}.json"
  RELEASES_CODE="$(gh_api_get "${API_BASE}/repos/${UPSTREAM_GH_REPO}/releases?per_page=100&page=${page}" "$RELEASES_JSON")" || { RELEASES_REASON="reason=transport_error"; break; }
  [[ "$RELEASES_CODE" == "200" ]] || { RELEASES_REASON="http_code=${RELEASES_CODE}"; break; }
  ROWS="$(jq -es 'select(length == 1 and (.[0] | type) == "array") | .[0] | length' "$RELEASES_JSON" 2>/dev/null)" \
    || { RELEASES_REASON="reason=invalid_json"; break; }
  (( ROWS >= 100 )) || break
  (( page < RELEASE_PAGES )) || RELEASES_REASON="reason=page_full"
done
if [[ -z "$RELEASES_REASON" ]]; then
  # Prints how many releases are newer than both tags, and how many of those are past the limit, or `unlisted`
  # when the reviewed tag is no published release of upstream.
  if REVIEW_LINE="$(python3 -I - "$NOW_EPOCH" "$REVIEW_DAYS" "$BASE_TAG" "$UPSTREAM_REVIEWED" "${SCRATCH_DIR}"/releases-*.json 2>/dev/null <<'PY'
import datetime, json, re, sys

now, days = int(sys.argv[1]), int(sys.argv[2])


def ver(s):
    m = re.fullmatch(r"v?([0-9]+)\.([0-9]+)\.([0-9]+)", s)
    if m is None:
        raise ValueError
    return tuple(int(g) for g in m.groups())


known = max(ver(sys.argv[3]), ver(sys.argv[4]))
rows, waiting, overdue = [], 0, 0
for path in sys.argv[5:]:
    with open(path, encoding="utf-8") as f:
        rows += json.load(f)
if not rows:
    raise ValueError
# A plain vX.Y.Z counts even when upstream marked it a prerelease; an -rc tag does not.
stable = [r for r in rows if r["draft"] is not True and (r["prerelease"] is not True or re.fullmatch(r"v\d+\.\d+\.\d+", r["tag_name"]))]
if sys.argv[4] not in [r["tag_name"] for r in stable]:
    print("unlisted")
    sys.exit()
for r in stable:
    # A stable release this cannot read stops the check: it must not pass as reviewed.
    if ver(r["tag_name"]) <= known:
        continue
    waiting += 1
    at = datetime.datetime.fromisoformat(r["published_at"].replace("Z", "+00:00")).timestamp()
    # A date in the future would keep a release from ever being overdue.
    if at > now + 86400:
        raise ValueError
    overdue += now - at > days * 86400
print(waiting, overdue)
PY
)" && [[ "$REVIEW_LINE" == "unlisted" ]]; then
    RELEASES_REASON="reason=reviewed_not_a_release"
  elif [[ "$REVIEW_LINE" =~ ^([0-9]+)\ ([0-9]+)$ ]]; then
    UPSTREAM_UNREVIEWED="${BASH_REMATCH[1]}"
    if (( BASH_REMATCH[2] > 0 )); then
      UPSTREAM_REVIEW="overdue"
      printf '::error::EGRESS_INJECTOR_WATCH_UPSTREAM check=review status=overdue unreviewed=%s overdue=%s limit_days=%s\n' \
        "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "$REVIEW_DAYS" >&2
      FAILURES=$((FAILURES + 1))
    else
      UPSTREAM_REVIEW="ok"
    fi
  else
    RELEASES_REASON="reason=parse_error"
  fi
fi
if [[ -n "$RELEASES_REASON" ]]; then
  printf '::error::EGRESS_INJECTOR_WATCH_UPSTREAM check=review %s\n' "$RELEASES_REASON" >&2
  FAILURES=$((FAILURES + 1))
fi

ADVISORIES_JSON="${SCRATCH_DIR}/advisories.json"
ADVISORIES_CODE=""
if ADVISORIES_CODE="$(gh_api_get "${API_BASE}/repos/${UPSTREAM_GH_REPO}/security-advisories?per_page=100" "$ADVISORIES_JSON")"; then
  if [[ "$ADVISORIES_CODE" != "200" ]]; then
    printf '::error::EGRESS_INJECTOR_WATCH_GHSA http_code=%s\n' "$ADVISORIES_CODE" >&2
    FAILURES=$((FAILURES + 1))
  elif ! jq -e 'type == "array"' "$ADVISORIES_JSON" >/dev/null 2>&1; then
    printf '::error::EGRESS_INJECTOR_WATCH_GHSA reason=invalid_json\n' >&2
    FAILURES=$((FAILURES + 1))
  else
    # Python, not jq: re.fullmatch rejects a trailing newline and str.split never yields an empty list.
    # stderr is dropped because a traceback can quote the response.
    GHSA_LINE=""
    if ! GHSA_LINE="$(python3 -I - "$ADVISORIES_JSON" "$BASE_TAG" 2>/dev/null <<'PY'
import json, re, sys

NUM = r"(0|[1-9][0-9]*)"
VER = re.compile(rf"v?{NUM}\.{NUM}\.{NUM}")
DATE = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T")
BOUND = re.compile(r"\s*(<=|>=|<|>|=)\s*(\S+)\s*")


def ver(s):
    m = VER.fullmatch(s) if isinstance(s, str) else None
    return tuple(int(g) for g in m.groups()) if m else None


def bound_ok(text, patched):
    m = BOUND.fullmatch(text)
    b = ver(m[2]) if m else None
    return b is not None and (b < patched or (m[1] == "<" and b == patched))


def entry_closed(e, pin):
    if not isinstance(e, dict):
        return False
    patched, rng = ver(e.get("patched_versions")), e.get("vulnerable_version_range")
    return (patched is not None and pin >= patched and isinstance(rng, str)
            and all(bound_ok(b, patched) for b in rng.split(",")))


def is_open(a, pin):
    es = a.get("vulnerabilities") if isinstance(a, dict) else None
    return not (isinstance(es, list) and es and all(entry_closed(e, pin) for e in es))


def is_published(a):
    # Only a state known not to be live, or a withdrawal date, takes a row out. Anything unreadable counts.
    return not isinstance(a, dict) or not (
        a.get("state") in ("draft", "triage", "closed", "withdrawn")
        or DATE.match(str(a.get("withdrawn_at"))))


with open(sys.argv[1], encoding="utf-8") as f:
    rows = json.load(f)
pin = ver(sys.argv[2])
if pin is None or not isinstance(rows, list):
    sys.exit(1)
published = [a for a in rows if is_published(a)]
print(sum(is_open(a, pin) for a in published), len(published), len(rows))
PY
)" || [[ ! "$GHSA_LINE" =~ ^([0-9]+)\ ([0-9]+)\ ([0-9]+)$ ]]; then
      printf '::error::EGRESS_INJECTOR_WATCH_GHSA reason=parse_error\n' >&2
      FAILURES=$((FAILURES + 1))
    elif (( BASH_REMATCH[3] >= 100 )); then
      # A full page may hide more advisories, so no count is reported.
      printf '::error::EGRESS_INJECTOR_WATCH_GHSA reason=page_full\n' >&2
      FAILURES=$((FAILURES + 1))
    else
      GHSA_OPEN_COUNT="${BASH_REMATCH[1]}"
      GHSA_PUBLISHED_COUNT="${BASH_REMATCH[2]}"
      if (( GHSA_OPEN_COUNT > 0 )); then
        printf '::error::EGRESS_INJECTOR_WATCH_GHSA open_count=%s\n' "$GHSA_OPEN_COUNT" >&2
        FAILURES=$((FAILURES + 1))
      fi
    fi
  fi
else
  printf '::error::EGRESS_INJECTOR_WATCH_GHSA reason=transport_error\n' >&2
  FAILURES=$((FAILURES + 1))
fi

# ---------------------------------------------------------------------------
# Check 2 — Obligation 9: pinned GHCR image CVE scan (counts-only)
# ---------------------------------------------------------------------------
# The one file of the scanned image that we ship.
readonly INJECTOR_BINARY_PATH="/usr/local/bin/iron-proxy"
# The one reading of the report, shared with scripts/iron-proxy-build.sh.
readonly CVE_CLASSIFIER="${ROOT}/scripts/lib/injector-image-cve.jq"

CVE_CANARY="error"
# Stays empty when the scan or its reading failed.
CVE_PROBLEMS=""
CVE_CRITICAL="error"
CVE_HIGH="error"
CVE_MEDIUM="error"
CVE_LOW="error"
CVE_NEGLIGIBLE="error"
CVE_UNKNOWN="error"
CVE_FIXABLE_CRITICAL="error"
CVE_FIXABLE_HIGH="error"
CVE_FIXABLE_UNKNOWN="error"
CVE_GATING_BINARY="error"
CVE_GATING_USERLAND="error"

assert_fixture_dir "$SCRATCH_DIR"
# A scanner with an empty or broken database also reports nothing, so it must first find one known-vulnerable
# package of each kind that an iron-proxy image can hold.
readonly SCAN_LIB="${ROOT}/scripts/lib/injector-scan"
CANARY_JSON="${SCRATCH_DIR}/canary.json"
CANARY_RC=0
timeout -k 5 300 "$GRYPE_BIN" "purl:${SCAN_LIB}/canary.purl" --config "${SCAN_LIB}/grype.yaml" -o json --file "$CANARY_JSON" \
  >"${SCRATCH_DIR}/canary.stdout" 2>"${SCRATCH_DIR}/canary.stderr" || CANARY_RC=$?
if [[ "$CANARY_RC" -ne 0 ]]; then
  printf '::error::EGRESS_INJECTOR_WATCH_CVE status=canary_error rc=%s\n' "$CANARY_RC" >&2
  FAILURES=$((FAILURES + 1))
elif ! jq -es -f "${SCAN_LIB}/canary.jq" "$CANARY_JSON" >/dev/null 2>&1; then
  printf '::error::EGRESS_INJECTOR_WATCH_CVE status=canary_silent\n' >&2
  FAILURES=$((FAILURES + 1))
else
  CVE_CANARY="ok"
fi

GRYPE_JSON="${SCRATCH_DIR}/grype.json"
LISTING_JSON="${SCRATCH_DIR}/listing.json"
GRYPE_RC=0
timeout -k 5 300 "$GRYPE_BIN" "registry:ghcr.io/${MIRROR_REPO}@${PIN_DIGEST}" --config "${SCAN_LIB}/grype.yaml" -o "json=${GRYPE_JSON}" -o "cyclonedx-json=${LISTING_JSON}" \
  >"${SCRATCH_DIR}/grype.stdout" 2>"${SCRATCH_DIR}/grype.stderr" || GRYPE_RC=$?

CVE_LINE=""
if [[ "$GRYPE_RC" -ne 0 ]]; then
  printf '::error::EGRESS_INJECTOR_WATCH_CVE status=scan_error rc=%s\n' "$GRYPE_RC" >&2
  FAILURES=$((FAILURES + 1))
elif ! CVE_LINE="$(jq -rn --slurpfile report "$GRYPE_JSON" --slurpfile listing "$LISTING_JSON" --arg binary "$INJECTOR_BINARY_PATH" --arg go "" \
  -f "$CVE_CLASSIFIER" 2>/dev/null)" || [[ ! "$CVE_LINE" =~ ^(refused\ [a-z_]+|read\ ([a-z_,]+|-)(\ [0-9]+){15})$ ]]; then
  printf '::error::EGRESS_INJECTOR_WATCH_CVE status=jq_error\n' >&2
  FAILURES=$((FAILURES + 1))
elif [[ "$CVE_LINE" == "refused "* ]]; then
  printf '::error::EGRESS_INJECTOR_WATCH_CVE status=%s\n' "${CVE_LINE#refused }" >&2
  FAILURES=$((FAILURES + 1))
else
  read -r _ CVE_PROBLEMS _ CVE_CRITICAL CVE_HIGH CVE_MEDIUM CVE_LOW CVE_NEGLIGIBLE CVE_UNKNOWN \
    CVE_FIXABLE_CRITICAL CVE_FIXABLE_HIGH CVE_FIXABLE_UNKNOWN \
    CVE_UNCLASSIFIED CVE_GATING_BINARY CVE_GATING_USERLAND _ _ <<<"$CVE_LINE"
  # Every problem is reported: one failure must not hide another. A split that cannot be trusted reads error.
  CVE_GATES=0 CVE_TRUSTED=1
  if [[ "$CVE_PROBLEMS" != "-" ]]; then
    FAILURES=$((FAILURES + 1))
    IFS=',' read -ra CVE_PROBLEM_LIST <<<"$CVE_PROBLEMS"
    for problem in "${CVE_PROBLEM_LIST[@]}"; do
      case "$problem" in
        gating) CVE_GATES=1 ;;
        unclassified_rows)
          printf '::error::EGRESS_INJECTOR_WATCH_CVE status=unclassified_rows count=%s\n' "$CVE_UNCLASSIFIED" >&2
          CVE_GATING_BINARY="error" CVE_GATING_USERLAND="error"
          ;;
        *)
          printf '::error::EGRESS_INJECTOR_WATCH_CVE status=%s\n' "$problem" >&2
          CVE_TRUSTED=0
          ;;
      esac
    done
  fi
  # Next to a scan or a canary that cannot be trusted, a 0 proves nothing and reads error; a higher count is still a
  # finding and stays.
  if [[ "$CVE_TRUSTED" == 0 || "$CVE_CANARY" != "ok" ]]; then
    for count in CVE_CRITICAL CVE_HIGH CVE_MEDIUM CVE_LOW CVE_NEGLIGIBLE CVE_UNKNOWN \
      CVE_FIXABLE_CRITICAL CVE_FIXABLE_HIGH CVE_FIXABLE_UNKNOWN CVE_GATING_BINARY CVE_GATING_USERLAND; do
      [[ "${!count}" != "0" ]] || printf -v "$count" error
    done
  fi
  if (( CVE_GATES == 1 )); then
    printf '::error::EGRESS_INJECTOR_WATCH_CVE critical=%s high=%s medium=%s low=%s negligible=%s unknown=%s fixable_critical=%s fixable_high=%s fixable_unknown=%s gating_binary=%s gating_userland=%s\n' \
      "$CVE_CRITICAL" "$CVE_HIGH" "$CVE_MEDIUM" "$CVE_LOW" "$CVE_NEGLIGIBLE" "$CVE_UNKNOWN" \
      "$CVE_FIXABLE_CRITICAL" "$CVE_FIXABLE_HIGH" "$CVE_FIXABLE_UNKNOWN" \
      "$CVE_GATING_BINARY" "$CVE_GATING_USERLAND" >&2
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

# `clear` needs three terms and no more. CVE_PROBLEMS is set only after every count was proved a number, and with a good
# canary and no problem but `gating` no count was turned into `error`. A test of the other count fields could never decide a case.
FINDINGS="unmeasured"
if [[ "$CVE_FIXABLE_CRITICAL" =~ ^[1-9][0-9]*$ || "$GHSA_OPEN_COUNT" =~ ^[1-9][0-9]*$ ]]; then
  FINDINGS="finding"
elif [[ "$CVE_CANARY" == "ok" && "$GHSA_OPEN_COUNT" == "0" && "$CVE_PROBLEMS" =~ ^(-|gating)$ ]]; then
  FINDINGS="clear"
fi

OVERALL_STATUS="ok"
if (( FAILURES > 0 )); then
  OVERALL_STATUS="fail"
fi

printf 'EGRESS_INJECTOR_WATCH status=%s upstream_release_status=%s upstream_review=%s upstream_unreviewed=%s ghsa_open_count=%s ghsa_published_count=%s cve_canary=%s cve_critical=%s cve_high=%s cve_medium=%s cve_low=%s cve_negligible=%s cve_unknown=%s cve_fixable_critical=%s cve_fixable_high=%s cve_fixable_unknown=%s cve_gating_binary=%s cve_gating_userland=%s ghcr_visibility_iron_proxy=%s ghcr_visibility_web_platform=%s findings=%s\n' \
  "$OVERALL_STATUS" "$UPSTREAM_RELEASE_STATUS" "$UPSTREAM_REVIEW" "$UPSTREAM_UNREVIEWED" "$GHSA_OPEN_COUNT" "$GHSA_PUBLISHED_COUNT" "$CVE_CANARY" \
  "$CVE_CRITICAL" "$CVE_HIGH" "$CVE_MEDIUM" "$CVE_LOW" "$CVE_NEGLIGIBLE" "$CVE_UNKNOWN" \
  "$CVE_FIXABLE_CRITICAL" "$CVE_FIXABLE_HIGH" "$CVE_FIXABLE_UNKNOWN" "$CVE_GATING_BINARY" "$CVE_GATING_USERLAND" \
  "$VIS_IRON_PROXY" "$VIS_WEB_PLATFORM" "$FINDINGS"

# Before the exit below: the runner keeps the outputs of a failed step.
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  printf 'findings=%s\n' "$FINDINGS" >> "$GITHUB_OUTPUT"
fi

if (( FAILURES > 0 )); then
  exit 1
fi
exit 0
