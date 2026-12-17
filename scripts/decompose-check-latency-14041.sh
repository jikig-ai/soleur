#!/usr/bin/env bash
# decompose-check-latency-14041.sh — on-demand required-check latency decomposition
# instrument (#14041, epic #11556 Lever E measurement refinement).
#
# Telescopes wall-clock latency (check.completed_at - ci_run.created_at) into:
#   anchor_skew_s      = own_run.created_at - ci_run.created_at (signed)
#   concurrency_wait_s = first_job.created_at - own_run.created_at
#   dag_position_s     = job.created_at - first_job.created_at
#                        (sweep-line split: dag_upstream_queue_s + dag_upstream_exec_s + dag_upstream_gap_s)
#   runner_queue_s     = job.started_at - job.created_at
#   execution_s        = job.completed_at - job.started_at
#
# SAFE INVOCATION (developer shell — wraps live mode in set +x per #7797):
#   ( set +x; bash scripts/decompose-check-latency-14041.sh --sample 30 --save-fetch /var/tmp/decomp-fetch --format markdown > /var/tmp/decomp.md )
#   bash scripts/decompose-check-latency-14041.sh --fixture /var/tmp/decomp-fetch --sample 30 --format tsv > /var/tmp/decomp.tsv
#
# CREDENTIAL & QUOTA POSTURE:
#   - Read-only GETs only (never -f/-F/-X).
#   - Live mode refuses GITHUB_ACTIONS=true (exit 2) to protect the 1,000 req/hr
#     shared GITHUB_TOKEN budget (~962-1,050 GET calls per 30-run sample).
#   - Offline --fixture <DIR> and --help run cleanly anywhere including CI.
#   - Strictly ADR-057 aggregate-only output (zero run IDs, SHAs, PR numbers,
#     runner names, or actor logins in stdout or stderr).
#
# EXIT CODES:
#   0  = success (or zero listed runs on both surfaces with explicit no-data report)
#   2  = usage / argument error / GITHUB_ACTIONS=true live refusal / missing timeout
#   3  = cannot-establish (API / rate-limit / timeout / fixture / schema / dead-surface)
#   78 = refusing to run under xtrace (#7797)
#   129/130/143 = HUP / INT / TERM

set -uo pipefail

case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script may hold a live GitHub token and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

export LC_ALL=C

# Canonical copy — byte-for-byte identical to plugins/soleur/test/test-helpers.sh (#7652).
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

usage() {
  cat <<'USAGE'
Usage:
  scripts/decompose-check-latency-14041.sh [--sample N] [--format markdown|tsv] [--repo OWNER/REPO] [--save-fetch <DIR>]
  scripts/decompose-check-latency-14041.sh --fixture <DIR> [--sample N] [--format markdown|tsv] [--repo OWNER/REPO]
  scripts/decompose-check-latency-14041.sh --help

Options:
  --sample N          Number of newest completed green ci.yml runs per surface (1..100, default 30; env DECOMP_SAMPLE)
  --format FMT        Output format: markdown (default) or tsv (29 canonical columns)
  --repo OWNER/REPO   GitHub repository slug (default jikig-ai/soleur)
  --fixture <DIR>     Offline fixture directory (no network/gh calls; allowed under GITHUB_ACTIONS=true)
  --save-fetch <DIR>  Save raw fetched JSON files (live mode) for deterministic offline replay via --fixture
  --help              Print this help message and exit 0

Env seams:
  DECOMP_REQUIRED     Path to required-checks.txt (default scripts/required-checks.txt)
  DECOMP_BOUNDS       Path to required-check-wallclock-bounds.tsv (default scripts/required-check-wallclock-bounds.tsv)
  DECOMP_GH_TIMEOUT   Per-request gh timeout in seconds (default 30)
  DECOMP_RETRY_SLEEP  Retry sleep in seconds for transient API failures (default 2)
USAGE
}

SAMPLE_RAW="${DECOMP_SAMPLE:-30}"
FORMAT="markdown"
REPO="jikig-ai/soleur"
FIXTURE_DIR=""
SAVE_FETCH_DIR=""
REQ_FILE="${DECOMP_REQUIRED:-scripts/required-checks.txt}"
BOUNDS_FILE="${DECOMP_BOUNDS:-scripts/required-check-wallclock-bounds.tsv}"
GH_TIMEOUT="${DECOMP_GH_TIMEOUT:-30}"
RETRY_SLEEP="${DECOMP_RETRY_SLEEP:-2}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0 ;;
    --sample)
      [[ $# -ge 2 ]] || { printf '::error::--sample requires a value\n' >&2; exit 2; }
      SAMPLE_RAW="$2"; shift 2 ;;
    --format)
      [[ $# -ge 2 ]] || { printf '::error::--format requires a value\n' >&2; exit 2; }
      FORMAT="$2"; shift 2 ;;
    --repo)
      [[ $# -ge 2 ]] || { printf '::error::--repo requires a value\n' >&2; exit 2; }
      REPO="$2"; shift 2 ;;
    --fixture)
      [[ $# -ge 2 && -n "$2" ]] || { printf '::error::--fixture requires a non-empty value\n' >&2; exit 2; }
      FIXTURE_DIR="$2"; shift 2 ;;
    --save-fetch)
      [[ $# -ge 2 && -n "$2" ]] || { printf '::error::--save-fetch requires a non-empty value\n' >&2; exit 2; }
      SAVE_FETCH_DIR="$2"; shift 2 ;;
    *)
      printf '::error::unknown argument (see --help)\n' >&2
      usage >&2
      exit 2 ;;
  esac
done

# Validate CLI & env parameters (bound digit length before arithmetic to prevent 64-bit wraparound)
if [[ ! "$SAMPLE_RAW" =~ ^0*[1-9][0-9]{0,2}$ ]]; then
  printf '::error::invalid --sample value (integer 1..100 required)\n' >&2
  exit 2
fi
SAMPLE=$((10#$SAMPLE_RAW))
if [[ "$SAMPLE" -lt 1 || "$SAMPLE" -gt 100 ]]; then
  printf '::error::--sample out of range (must be 1..100)\n' >&2
  exit 2
fi

case "$FORMAT" in
  markdown|tsv) ;;
  *) printf '::error::invalid --format (expected markdown or tsv)\n' >&2; exit 2 ;;
esac

if [[ ! "$REPO" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then
  printf '::error::invalid --repo slug\n' >&2
  exit 2
fi
_repo_owner="${REPO%%/*}"
_repo_name="${REPO#*/}"
if [[ "$_repo_owner" == "." || "$_repo_owner" == ".." || "$_repo_name" == "." || "$_repo_name" == ".." ]]; then
  printf '::error::invalid --repo path segment\n' >&2
  exit 2
fi

if [[ ! "$GH_TIMEOUT" =~ ^[1-9][0-9]{0,4}$ ]]; then
  printf '::error::invalid DECOMP_GH_TIMEOUT\n' >&2
  exit 2
fi
if [[ ! "$RETRY_SLEEP" =~ ^[0-9]{1,3}$ ]]; then
  printf '::error::invalid DECOMP_RETRY_SLEEP\n' >&2
  exit 2
fi
RETRY_SLEEP=$((10#$RETRY_SLEEP))

# Live-mode CI refusal BEFORE any gh/PATH check (Guard 1)
if [[ -z "$FIXTURE_DIR" && "${GITHUB_ACTIONS:-}" == "true" ]]; then
  printf '::error::refusing live mode under GITHUB_ACTIONS=true (~962-1050 API calls threaten the 1000/hr GITHUB_TOKEN budget); pass --fixture <DIR> in CI\n' >&2
  exit 2
fi

if [[ -n "$FIXTURE_DIR" && -n "$SAVE_FETCH_DIR" ]]; then
  printf '::error::--save-fetch cannot be combined with --fixture\n' >&2
  exit 2
fi

if [[ -n "$FIXTURE_DIR" ]]; then
  if [[ ! -d "$FIXTURE_DIR" || ! -r "$FIXTURE_DIR" ]]; then
    printf '::error::--fixture directory missing or unreadable\n' >&2
    exit 3
  fi
fi

if [[ -n "$SAVE_FETCH_DIR" ]]; then
  while [[ "$SAVE_FETCH_DIR" == */ && "$SAVE_FETCH_DIR" != "/" ]]; do
    SAVE_FETCH_DIR="${SAVE_FETCH_DIR%/}"
  done
  assert_fixture_dir "$SAVE_FETCH_DIR"
  if [[ -L "$SAVE_FETCH_DIR" ]]; then
    printf '::error::--save-fetch must not be a symlink\n' >&2
    exit 3
  fi
fi

# Tool checks
command -v python3 >/dev/null 2>&1 || { printf '::error::required tool python3 not found\n' >&2; exit 3; }

TIMEOUT_BIN=""
if [[ -z "$FIXTURE_DIR" ]]; then
  command -v gh >/dev/null 2>&1 || { printf '::error::required tool gh not found for live mode\n' >&2; exit 3; }
  for _cand in timeout gtimeout; do
    if command -v "$_cand" >/dev/null 2>&1; then
      if "$_cand" --foreground 1 "${BASH:-bash}" -c : >/dev/null 2>&1; then
        TIMEOUT_BIN="$(command -v "$_cand")"
        break
      fi
    fi
  done
  if [[ -z "$TIMEOUT_BIN" ]]; then
    printf '::error::no portable timeout binary supporting --foreground (tried timeout, gtimeout)\n' >&2
    exit 2
  fi
fi

# Scratch directory & signal-preserving cleanup trap
TMPDIR="${TMPDIR:-/var/tmp}"
case "$TMPDIR" in
  *[[:space:][:cntrl:]]*)
    printf '::error::TMPDIR contains whitespace or control characters\n' >&2
    exit 2 ;;
esac
assert_fixture_dir "$TMPDIR"
WORK="$(mktemp -d "${TMPDIR%/}/decompose-check-latency.XXXXXXXX")" || { printf '::error::mktemp failed\n' >&2; exit 3; }
assert_fixture_dir "$WORK"

cleanup() {
  trap '' INT TERM HUP
  if [[ -n "${WORK:-}" ]]; then
    assert_fixture_dir "$WORK"
    rm -rf "$WORK" 2>/dev/null || true
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

# Single gh API chokepoint (Guard 1): GET-only, atomic tmp+mv, consumer-free raw file spool,
# attempt-1 HTTP 403/429 rate-limit abort, portable --foreground timeout, ADR-057-safe stderr.
gh_api_get() {
  local paginate="$1"
  local endpoint="$2"
  local out_file="$3"
  local out_dir="${out_file%/*}"
  if [[ -n "$FIXTURE_DIR" || "${GITHUB_ACTIONS:-}" == "true" ]]; then
    printf '::error::refusing gh API call in offline or GITHUB_ACTIONS=true mode\n' >&2
    return 2
  fi
  assert_fixture_dir "$WORK"
  assert_fixture_dir "$out_dir"
  assert_fixture_dir "$out_file"

  local attempt=1 rc=0
  local -a api_args=(api)
  if [[ "$paginate" -eq 1 ]]; then
    api_args+=(--paginate)
  fi
  api_args+=("$endpoint")

  while [[ "$attempt" -le 3 ]]; do
    rc=0
    if { "$TIMEOUT_BIN" --foreground "$GH_TIMEOUT" gh "${api_args[@]}" >"${out_file}.tmp" 2>"$WORK/gh.err"; } 2>/dev/null; then
      rc=0
    else
      rc=$?
    fi
    if [[ "$rc" -eq 0 ]]; then
      if mv "${out_file}.tmp" "$out_file" 2>/dev/null; then
        return 0
      fi
      rm -f "${out_file}.tmp" 2>/dev/null || true
      printf '::error::failed to finalize spooled GitHub API response\n' >&2
      return 3
    fi
    rm -f "${out_file}.tmp" 2>/dev/null || true
    if [[ -r "$WORK/gh.err" ]] && grep -qiE 'HTTP 403|HTTP 429|rate limit' "$WORK/gh.err"; then
      printf '::error::GitHub API rate limit or 403/429 error on attempt %d — aborting fail-closed\n' "$attempt" >&2
      return 3
    fi
    if [[ "$attempt" -lt 3 && "$RETRY_SLEEP" -gt 0 ]]; then
      sleep "$RETRY_SLEEP"
    fi
    attempt=$((attempt + 1))
  done
  printf '::error::GitHub API request failed after 3 attempts (last exit %d)\n' "$rc" >&2
  return 3
}

# Write the single embedded Python 3 engine into $WORK/engine.py
write_engine() {
  assert_fixture_dir "$WORK"
  cat >"$WORK/engine.py" <<'PY' || { printf '::error::failed to write internal engine\n' >&2; exit 3; }
import json
import math
import os
import re
import sys
import unicodedata
from datetime import datetime, timezone

if hasattr(sys, "set_int_max_str_digits"):
    sys.set_int_max_str_digits(0)

ASCII_WS = " \t\r\n\v\f"
SHA_RE = re.compile(r"\A[0-9a-f]{40}\Z", re.ASCII)
GOAL_PR_S = 1200
GOAL_MQ_S = 900
COMP_ORDER = [
    "DAG-position",
    "concurrency-serialization",
    "runner-queue",
    "execution",
    "anchor-skew",
]

TSV_HEADERS = [
    "check", "surface", "n", "syn_n", "excl_n",
    "p50_lat_s", "p90_lat_s", "bound_s", "status", "goal_status",
    "p90_anchor_s", "p90_conc_s", "p90_dag_s", "p90_queue_s", "p90_exec_s",
    "tail_mean_lat_s", "tail_mean_anchor_s", "tail_mean_conc_s",
    "tail_mean_dag_s", "tail_mean_queue_s", "tail_mean_exec_s",
    "tail_anchor_pct", "tail_conc_pct", "tail_dag_pct",
    "tail_queue_pct", "tail_exec_pct",
    "dag_up_q_pct", "dag_up_exec_pct", "attribution",
]


def sanitize_text(text: str, mode: str) -> str:
    if mode == "stream":
        preserve = {"\n", "\t"}
    elif mode == "wfc":
        preserve = set()
    elif mode == "md-inline":
        preserve = {"\n"}
    else:
        raise ValueError(f"unknown sanitize mode: {mode}")
    out = []
    for ch in text:
        if ch in preserve:
            out.append(ch)
        elif unicodedata.category(ch) in {"Cc", "Cf", "Zl", "Zp"}:
            out.append(" ")
        else:
            out.append(ch)
    result = "".join(out)
    result = re.sub(r":(?=:)", ": ", result)
    result = re.sub(r"#(?=#\[)", "# ", result)
    if mode == "wfc":
        result = result.replace("%", "%25")
    elif mode == "md-inline":
        result = result.replace("\\", "\\\\")
        result = result.replace("|", "\\|")
        result = result.replace("`", "ˋ")
    return result


def die3(msg: str) -> None:
    safe = sanitize_text(msg, "wfc")
    sys.stderr.write(f"::error::{safe}\n")
    sys.exit(3)


def exact_bound_exceeded(p90_s: int, bound_s: int, margin_str: str) -> bool:
    """Arbitrary-precision integer-scaled comparison matching watch-wallclock-p90-11774.sh."""
    whole, _dot, frac = margin_str.partition(".")
    scale = 10 ** len(frac)
    margin_units = int(whole or "0") * scale + (int(frac) if frac else 0)
    factor_units = scale + margin_units
    return p90_s * scale > bound_s * factor_units


def read_strict_utf8_lines(path: str, label: str):
    try:
        with open(path, "rb") as f:
            data = f.read()
    except OSError:
        die3(f"{label} missing or unreadable")
    if b"\0" in data:
        die3(f"{label} contains NUL byte")
    if data and not data.endswith(b"\n"):
        die3(f"{label} has unterminated final line")
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        die3(f"{label} is not valid UTF-8")
    if not text:
        return []
    return text[:-1].split("\n")


def load_required_checks(path: str):
    lines = read_strict_utf8_lines(path, "required-checks file")
    names = []
    seen = set()
    for raw in lines:
        if raw.lstrip(ASCII_WS).startswith("#"):
            continue
        s = raw.strip(ASCII_WS)
        if len(s) >= 2 and s[0] == '"' and s[-1] == '"':
            s = s[1:-1]
        if not s:
            continue
        if s.startswith("#") or s != s.strip(ASCII_WS):
            die3("required-checks contains unsupported leading '#' or edge whitespace")
        if "\t" in s:
            die3("required-checks contains TAB inside check name")
        if s in seen:
            die3("required-checks contains duplicate check name")
        seen.add(s)
        names.append(s)
    if not names:
        die3("required-checks derived an empty population")
    return names


def load_bounds(path: str):
    lines = read_strict_utf8_lines(path, "bounds TSV")
    bounds = {}
    int_re = re.compile(r"\A[0-9]+\Z", re.ASCII)
    dec_re = re.compile(r"\A[0-9]+(?:\.[0-9]+)?\Z", re.ASCII)
    for raw in lines:
        cols = raw.split("\t")
        bn = cols[0].strip(ASCII_WS)
        if bn.startswith("#") or not raw.strip(ASCII_WS):
            continue
        if not bn:
            die3("malformed bounds row: empty check_name")
        if len(cols) != 4 or not cols[1] or not cols[2] or not cols[3]:
            die3("malformed bounds row: requires exactly 4 non-empty tab columns")
        if bn in bounds:
            die3("duplicate bounds row")
        if not int_re.fullmatch(cols[1]) or not int_re.fullmatch(cols[2]) or not dec_re.fullmatch(cols[3]):
            die3("malformed bounds row: unparsable numeric field")
        bpr = int(cols[1])
        bmq = int(cols[2])
        if bpr <= 0 or bmq <= 0:
            die3("malformed bounds row: bound must be > 0")
        whole = cols[3].partition(".")[0].lstrip("0") or "0"
        if whole not in ("0", "1"):
            die3("malformed bounds row: margin >= 2 is vacuous")
        bounds[bn] = (bpr, bmq, cols[3])
    return bounds


def decode_json_stream(path: str, label: str):
    try:
        with open(path, "r", encoding="utf-8") as f:
            text = f.read()
    except (OSError, UnicodeDecodeError):
        die3(f"missing, unreadable, or invalid-UTF-8 JSON payload ({label})")
    decoder = json.JSONDecoder()
    idx = 0
    n = len(text)
    docs = []
    while idx < n:
        while idx < n and text[idx] in ASCII_WS:
            idx += 1
        if idx >= n:
            break
        try:
            obj, end = decoder.raw_decode(text, idx)
        except json.JSONDecodeError:
            die3(f"malformed JSON payload ({label})")
        docs.append(obj)
        idx = end
    if not docs:
        die3(f"empty JSON payload ({label})")
    return docs


def load_list_payload(path: str, key: str, label: str):
    docs = decode_json_stream(path, label)
    items = []
    seen_ids = set()
    for doc in docs:
        if not isinstance(doc, dict) or key not in doc or not isinstance(doc[key], list):
            die3(f"unexpected JSON schema missing '{key}' list ({label})")
        for it in doc[key]:
            if isinstance(it, dict) and "id" in it and it["id"] is not None:
                iid = it["id"]
                if not isinstance(iid, (int, str)) or isinstance(iid, bool):
                    die3(f"malformed non-scalar id in JSON payload ({label})")
                if iid in seen_ids:
                    continue
                seen_ids.add(iid)
            items.append(it)
    return items


def load_single_obj(path: str, label: str):
    docs = decode_json_stream(path, label)
    if len(docs) != 1 or not isinstance(docs[0], dict):
        die3(f"unexpected non-object JSON payload ({label})")
    return docs[0]


def parse_ts_exact(s):
    if not isinstance(s, str) or not s:
        return None
    try:
        dt = datetime.fromisoformat(s.replace("Z", "+00:00"))
        if dt.tzinfo is None:
            return None
        return dt.timestamp()
    except ValueError:
        return None


def parse_ts(s):
    v = parse_ts_exact(s)
    if v is None:
        return None
    return int(v)


def details_url_regex(repo: str):
    return re.compile(
        r"\Ahttps://github\.com/" + re.escape(repo) + r"/actions/runs/([0-9]{1,15})/job/([0-9]{1,15})(?:[?#].*)?\Z",
        re.ASCII,
    )


def match_details_url(url_re, raw_url):
    if not isinstance(raw_url, str) or not raw_url:
        return None
    return url_re.fullmatch(raw_url)


def select_check_run(all_crs, name: str, csid, t_ci_exact: float):
    cand = []
    for cr in all_crs:
        if not isinstance(cr, dict):
            continue
        if cr.get("name") != name or cr.get("conclusion") != "success":
            continue
        st = parse_ts_exact(cr.get("started_at"))
        co = parse_ts_exact(cr.get("completed_at"))
        if st is None or co is None:
            continue
        if co <= t_ci_exact:
            continue
        cand.append((cr, st, co))
    if not cand:
        return None
    own = [x for x in cand if isinstance(x[0].get("check_suite"), dict) and x[0]["check_suite"].get("id") == csid]
    if own:
        return max(own, key=lambda x: x[2])[0]
    return min(cand, key=lambda x: abs(x[1] - t_ci_exact))[0]


def union_len(intervals):
    if not intervals:
        return 0
    s = sorted(intervals)
    cur_lo, cur_hi = s[0]
    total = 0
    for lo, hi in s[1:]:
        if lo <= cur_hi:
            if hi > cur_hi:
                cur_hi = hi
        else:
            total += cur_hi - cur_lo
            cur_lo, cur_hi = lo, hi
    total += cur_hi - cur_lo
    return total


def pct(vals, q: float) -> int:
    v = sorted(vals)
    return v[max(0, math.ceil(q * len(v)) - 1)]


def is_pos_int(v) -> bool:
    return isinstance(v, int) and not isinstance(v, bool) and v > 0


def load_surface_runs(data_dir: str, ev: str, sample: int):
    path = os.path.join(data_dir, f"runs_{ev}.json")
    raw = load_list_payload(path, "workflow_runs", f"runs_{ev}")
    sliced = raw[:sample]
    out = []
    for r in sliced:
        if not isinstance(r, dict):
            die3(f"malformed workflow run object in runs_{ev}")
        sha = r.get("head_sha")
        if not isinstance(sha, str) or not SHA_RE.fullmatch(sha):
            die3(f"invalid head_sha in runs_{ev}")
        if not is_pos_int(r.get("id")):
            die3(f"invalid run id in runs_{ev}")
        if parse_ts(r.get("created_at")) is None:
            die3(f"invalid created_at in runs_{ev}")
        out.append(r)
    return out


def iter_matched_own_runs(data_dir: str, runs_by_ev: dict, req_names: list, url_re):
    """Shared cached iterator yielding matched own_run_ids across both surfaces."""
    checks_cache = {}
    for ev in ("pull_request", "merge_group"):
        for r in runs_by_ev[ev]:
            att = r.get("run_attempt")
            if isinstance(att, int) and not isinstance(att, bool) and att > 1:
                continue
            sha = r["head_sha"]
            if sha not in checks_cache:
                p = os.path.join(data_dir, f"checks_{sha}.json")
                checks_cache[sha] = load_list_payload(p, "check_runs", "checks") if os.path.exists(p) else None
            all_crs = checks_cache[sha]
            if all_crs is None:
                continue
            t_ci_exact = parse_ts_exact(r["created_at"])
            csid = r.get("check_suite_id") or 0
            for name in req_names:
                cr = select_check_run(all_crs, name, csid, t_ci_exact)
                if cr is None:
                    continue
                m = match_details_url(url_re, cr.get("details_url"))
                if m:
                    yield int(m.group(1))


def cmd_plan_shas(data_dir: str, sample: int, req_file: str, bounds_file: str):
    load_required_checks(req_file)
    load_bounds(bounds_file)
    ordered = []
    seen = set()
    for ev in ("pull_request", "merge_group"):
        for r in load_surface_runs(data_dir, ev, sample):
            att = r.get("run_attempt")
            if isinstance(att, int) and not isinstance(att, bool) and att > 1:
                continue
            sha = r["head_sha"]
            if sha not in seen:
                seen.add(sha)
                ordered.append(sha)
    if ordered:
        sys.stdout.write("\n".join(ordered) + "\n")


def cmd_plan_runs(data_dir: str, sample: int, req_file: str, repo: str):
    req_names = load_required_checks(req_file)
    url_re = details_url_regex(repo)
    known_ci_runs = set()
    runs_by_ev = {}
    for ev in ("pull_request", "merge_group"):
        rs = load_surface_runs(data_dir, ev, sample)
        runs_by_ev[ev] = rs
        for r in rs:
            known_ci_runs.add(int(r["id"]))

    ordered = []
    seen = set()
    for own_rid in iter_matched_own_runs(data_dir, runs_by_ev, req_names, url_re):
        if own_rid not in known_ci_runs and own_rid not in seen:
            seen.add(own_rid)
            ordered.append(str(own_rid))
    if ordered:
        sys.stdout.write("\n".join(ordered) + "\n")


def cmd_plan_jobs(data_dir: str, sample: int, req_file: str, repo: str):
    req_names = load_required_checks(req_file)
    url_re = details_url_regex(repo)
    ci_runs_map = {}
    runs_by_ev = {}
    for ev in ("pull_request", "merge_group"):
        rs = load_surface_runs(data_dir, ev, sample)
        runs_by_ev[ev] = rs
        for r in rs:
            ci_runs_map[int(r["id"])] = r

    ordered = []
    seen = set()
    for own_rid in iter_matched_own_runs(data_dir, runs_by_ev, req_names, url_re):
        if own_rid in seen:
            continue
        seen.add(own_rid)
        if own_rid in ci_runs_map:
            own_obj = ci_runs_map[own_rid]
        else:
            rpath = os.path.join(data_dir, f"run_{own_rid}.json")
            if not os.path.exists(rpath):
                continue
            own_obj = load_single_obj(rpath, "sibling run")
        own_att = own_obj.get("run_attempt")
        if isinstance(own_att, int) and not isinstance(own_att, bool) and own_att > 1:
            continue
        ordered.append(str(own_rid))
    if ordered:
        sys.stdout.write("\n".join(ordered) + "\n")


def compute_sample_components(t_ci: int, own_run: dict, jobs_list: list, job_id: int):
    """Return (status, payload_or_reason, clamped_count).
    status in ('ok', 'rerun', 'untimed').
    """
    t_own = parse_ts(own_run.get("created_at"))
    if t_own is None:
        return ("untimed", None, 0)

    target = None
    job_created_times = []
    for j in jobs_list:
        if not isinstance(j, dict):
            continue
        jc = parse_ts(j.get("created_at"))
        if jc is not None:
            job_created_times.append(jc)
        if j.get("id") == job_id:
            target = j

    if target is None or not job_created_times:
        return ("untimed", None, 0)

    j_att = target.get("run_attempt")
    if isinstance(j_att, int) and not isinstance(j_att, bool) and j_att > 1:
        return ("rerun", None, 0)

    t_jc = parse_ts(target.get("created_at"))
    t_js = parse_ts(target.get("started_at"))
    t_je = parse_ts(target.get("completed_at"))
    if t_jc is None or t_js is None or t_je is None:
        return ("untimed", None, 0)

    t_own_started = parse_ts(own_run.get("run_started_at"))
    if t_own_started is not None and t_js < t_own_started - 5:
        return ("rerun", None, 0)

    t_first_job = min(job_created_times)
    latency_s = t_je - t_ci
    anchor_skew_s = t_own - t_ci
    raw_conc = t_first_job - t_own
    raw_dag = t_jc - t_first_job
    raw_queue = t_js - t_jc
    raw_exec = t_je - t_js

    # Pre-clamp exact telescoping identity (immune to PYTHONOPTIMIZE)
    if anchor_skew_s + raw_conc + raw_dag + raw_queue + raw_exec != latency_s:
        die3("internal telescoping pre-clamp accounting invariant failed")

    if raw_conc < -5 or raw_dag < -5 or raw_queue < -5 or raw_exec < -5:
        return ("untimed", None, 0)

    clamp_delta = 0
    clamped_cnt = 0
    vals = []
    for v in (raw_conc, raw_dag, raw_queue, raw_exec):
        if v < 0:
            clamp_delta += -v
            clamped_cnt += 1
            vals.append(0)
        else:
            vals.append(v)
    conc_s, dag_s, queue_s, exec_s = vals

    if not (0 <= clamp_delta <= 20):
        die3("internal clamp_delta accounting bound failed")
    if anchor_skew_s + conc_s + dag_s + queue_s + exec_s - clamp_delta != latency_s:
        die3("internal telescoping post-clamp accounting invariant failed")

    dag_up_exec = 0
    dag_up_queue = 0
    dag_up_gap = 0
    if dag_s > 0:
        E = []
        Q = []
        for j in jobs_list:
            if not isinstance(j, dict):
                continue
            if j.get("id") == job_id:
                continue
            if j.get("conclusion") == "skipped":
                continue
            if not is_pos_int(j.get("runner_id")):
                continue
            uc = parse_ts(j.get("created_at"))
            us = parse_ts(j.get("started_at"))
            ue = parse_ts(j.get("completed_at"))
            if uc is None or us is None or ue is None:
                continue
            if (us - uc) < -5 or (ue - us) < -5:
                continue
            if us < uc:
                us = uc
            if ue < us:
                ue = us
            if ue > t_jc + 5:
                continue
            e_lo = max(t_first_job, us)
            e_hi = min(t_jc, ue)
            if e_lo < e_hi:
                E.append((e_lo, e_hi))
            q_lo = max(t_first_job, uc)
            q_hi = min(t_jc, us)
            if q_lo < q_hi:
                Q.append((q_lo, q_hi))
        dag_up_exec = union_len(E)
        dag_up_queue = union_len(Q + E) - dag_up_exec
        dag_up_gap = dag_s - dag_up_exec - dag_up_queue
        if dag_up_exec < 0 or dag_up_queue < 0 or dag_up_gap < 0 or (dag_up_exec + dag_up_queue + dag_up_gap != dag_s):
            die3("internal sweep-line accounting invariant failed")

    return ("ok", {
        "latency_s": latency_s,
        "anchor_skew_s": anchor_skew_s,
        "concurrency_wait_s": conc_s,
        "dag_position_s": dag_s,
        "runner_queue_s": queue_s,
        "execution_s": exec_s,
        "dag_upstream_queue_s": dag_up_queue,
        "dag_upstream_exec_s": dag_up_exec,
        "dag_upstream_gap_s": dag_up_gap,
        "clamp_delta_s": clamp_delta,
    }, clamped_cnt)


def format_utc_span(ts_list):
    if not ts_list:
        return "none"
    try:
        lo = datetime.fromtimestamp(min(ts_list), tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        hi = datetime.fromtimestamp(max(ts_list), tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    except (OverflowError, OSError, ValueError):
        die3("out-of-range timestamp in UTC span")
    return f"{lo}..{hi}"


def fmt_pct(frac: float) -> str:
    return f"{frac * 100.0:.1f}%"


def cmd_aggregate(data_dir: str, sample: int, req_file: str, bounds_file: str, repo: str, fmt: str):
    req_names = load_required_checks(req_file)
    bounds = load_bounds(bounds_file)
    url_re = details_url_regex(repo)

    runs_by_ev = {}
    ci_runs_map = {}
    for ev in ("pull_request", "merge_group"):
        rs = load_surface_runs(data_dir, ev, sample)
        runs_by_ev[ev] = rs
        for r in rs:
            ci_runs_map[int(r["id"])] = r

    checks_cache = {}
    run_cache = {}
    jobs_cache = {}

    def get_checks(sha: str):
        if sha not in checks_cache:
            p = os.path.join(data_dir, f"checks_{sha}.json")
            if not os.path.exists(p):
                checks_cache[sha] = None
            else:
                checks_cache[sha] = load_list_payload(p, "check_runs", "checks")
        return checks_cache[sha]

    def get_own_run(rid: int):
        if rid in ci_runs_map:
            return ci_runs_map[rid]
        if rid not in run_cache:
            p = os.path.join(data_dir, f"run_{rid}.json")
            run_cache[rid] = load_single_obj(p, "sibling run")
        return run_cache[rid]

    def get_jobs(rid: int):
        if rid not in jobs_cache:
            p = os.path.join(data_dir, f"jobs_{rid}.json")
            jobs_cache[rid] = load_list_payload(p, "jobs", "jobs")
        return jobs_cache[rid]

    real_samples = {(c, ev): [] for c in req_names for ev in ("pull_request", "merge_group")}
    syn_samples = {(c, ev): [] for c in req_names for ev in ("pull_request", "merge_group")}
    excl_counts = {(c, ev): 0 for c in req_names for ev in ("pull_request", "merge_group")}

    surf_runs = {"pull_request": 0, "merge_group": 0}
    surf_total = {"pull_request": 0, "merge_group": 0}
    surf_ts = {"pull_request": [], "merge_group": []}

    excluded_rerun_runs = 0
    excluded_rerun = 0
    excluded_untimed = 0
    clock_skew_clamped = 0
    fetch_fail = 0

    for ev in ("pull_request", "merge_group"):
        for r in runs_by_ev[ev]:
            surf_runs[ev] += 1
            t_ci = parse_ts(r["created_at"])
            t_ci_exact = parse_ts_exact(r["created_at"])
            surf_ts[ev].append(t_ci)
            att = r.get("run_attempt")
            if isinstance(att, int) and not isinstance(att, bool) and att > 1:
                excluded_rerun_runs += 1
                continue
            sha = r["head_sha"]
            all_crs = get_checks(sha)
            if all_crs is None:
                fetch_fail += 1
                continue
            csid = r.get("check_suite_id") or 0
            matched_in_run = 0
            for name in req_names:
                cr = select_check_run(all_crs, name, csid, t_ci_exact)
                if cr is None:
                    continue
                matched_in_run += 1
                key = (name, ev)
                m = match_details_url(url_re, cr.get("details_url"))
                if not m:
                    t_js = parse_ts(cr.get("started_at"))
                    t_je = parse_ts(cr.get("completed_at"))
                    if t_js is None or t_je is None:
                        excluded_untimed += 1
                        excl_counts[key] += 1
                        continue
                    raw_exec = t_je - t_js
                    if raw_exec < -5:
                        excluded_untimed += 1
                        excl_counts[key] += 1
                        continue
                    if raw_exec < 0:
                        clock_skew_clamped += 1
                        raw_exec = 0
                    syn_samples[key].append((t_je - t_ci, raw_exec))
                    surf_total[ev] += 1
                    continue

                own_rid = int(m.group(1))
                job_id = int(m.group(2))
                own_run = get_own_run(own_rid)
                own_att = own_run.get("run_attempt")
                if isinstance(own_att, int) and not isinstance(own_att, bool) and own_att > 1:
                    excluded_rerun += 1
                    excl_counts[key] += 1
                    continue
                jobs_list = get_jobs(own_rid)
                st, payload, clamped_cnt = compute_sample_components(t_ci, own_run, jobs_list, job_id)
                if st == "rerun":
                    excluded_rerun += 1
                    excl_counts[key] += 1
                elif st == "untimed":
                    excluded_untimed += 1
                    excl_counts[key] += 1
                else:
                    clock_skew_clamped += clamped_cnt
                    real_samples[key].append(payload)
                    surf_total[ev] += 1

            if matched_in_run == 0:
                fetch_fail += 1

    # Fail-closed dead-surface check
    for ev in ("pull_request", "merge_group"):
        if surf_runs[ev] > 0 and surf_total[ev] == 0:
            die3(f"dead surface {ev}: listed {surf_runs[ev]} run(s) but resolved 0 qualifying samples")

    meta = [
        ("SAMPLE_REQUESTED", str(sample)),
        ("UTC_SPAN_PR", format_utc_span(surf_ts["pull_request"])),
        ("UTC_SPAN_MG", format_utc_span(surf_ts["merge_group"])),
        ("RUNS_SAMPLED_PR", str(surf_runs["pull_request"])),
        ("RUNS_SAMPLED_MG", str(surf_runs["merge_group"])),
        ("EXCLUDED_RERUN_RUNS", str(excluded_rerun_runs)),
        ("EXCLUDED_RERUN", str(excluded_rerun)),
        ("EXCLUDED_UNTIMED", str(excluded_untimed)),
        ("CLOCK_SKEW_CLAMPED", str(clock_skew_clamped)),
        ("FETCH_FAIL", str(fetch_fail)),
    ]

    rows = []
    for name in req_names:
        for ev in ("pull_request", "merge_group"):
            key = (name, ev)
            reals = real_samples[key]
            syns = syn_samples[key]
            n_real = len(reals)
            n_syn = len(syns)
            n_excl = excl_counts[key]
            n_total = n_real + n_syn

            bound_entry = bounds.get(name)
            if bound_entry is not None:
                b_val = bound_entry[0] if ev == "pull_request" else bound_entry[1]
                b_margin_str = bound_entry[2]
                bound_str = str(b_val)
            else:
                b_val = None
                b_margin_str = None
                bound_str = "—"

            goal_s = GOAL_PR_S if ev == "pull_request" else GOAL_MQ_S

            if n_total == 0:
                rows.append({
                    "check": name, "surface": ev,
                    "n": "0", "syn_n": "0", "excl_n": str(n_excl),
                    "p50_lat_s": "NA", "p90_lat_s": "NA",
                    "bound_s": bound_str,
                    "status": "UNMEASURED", "goal_status": "UNMEASURED",
                    "p90_anchor_s": "NA", "p90_conc_s": "NA", "p90_dag_s": "NA",
                    "p90_queue_s": "NA", "p90_exec_s": "NA",
                    "tail_mean_lat_s": "NA", "tail_mean_anchor_s": "NA",
                    "tail_mean_conc_s": "NA", "tail_mean_dag_s": "NA",
                    "tail_mean_queue_s": "NA", "tail_mean_exec_s": "NA",
                    "tail_anchor_pct": "NA", "tail_conc_pct": "NA",
                    "tail_dag_pct": "NA", "tail_queue_pct": "NA",
                    "tail_exec_pct": "NA", "dag_up_q_pct": "NA",
                    "dag_up_exec_pct": "NA", "attribution": "unmeasured",
                })
                continue

            all_lats = [s["latency_s"] for s in reals] + [x[0] for x in syns]
            all_execs = [s["execution_s"] for s in reals] + [x[1] for x in syns]
            p50_lat = pct(all_lats, 0.5)
            p90_lat = pct(all_lats, 0.9)
            p90_exec_all = pct(all_execs, 0.9)

            if b_val is None:
                status = "UNBOUND"
            else:
                status = "BREACH" if exact_bound_exceeded(p90_lat, b_val, b_margin_str) else "OK"

            goal_status = "OVER_GOAL" if p90_lat > goal_s else "OK"

            if n_real == 0 or (n_syn * 2 >= n_total):
                rows.append({
                    "check": name, "surface": ev,
                    "n": str(n_real), "syn_n": str(n_syn), "excl_n": str(n_excl),
                    "p50_lat_s": str(p50_lat), "p90_lat_s": str(p90_lat),
                    "bound_s": bound_str,
                    "status": status, "goal_status": goal_status,
                    "p90_anchor_s": "NA", "p90_conc_s": "NA", "p90_dag_s": "NA",
                    "p90_queue_s": "NA", "p90_exec_s": str(p90_exec_all),
                    "tail_mean_lat_s": "NA", "tail_mean_anchor_s": "NA",
                    "tail_mean_conc_s": "NA", "tail_mean_dag_s": "NA",
                    "tail_mean_queue_s": "NA", "tail_mean_exec_s": "NA",
                    "tail_anchor_pct": "NA", "tail_conc_pct": "NA",
                    "tail_dag_pct": "NA", "tail_queue_pct": "NA",
                    "tail_exec_pct": "NA", "dag_up_q_pct": "NA",
                    "dag_up_exec_pct": "NA", "attribution": "synthetic",
                })
                continue

            p90_anchor = pct([s["anchor_skew_s"] for s in reals], 0.9)
            p90_conc = pct([s["concurrency_wait_s"] for s in reals], 0.9)
            p90_dag = pct([s["dag_position_s"] for s in reals], 0.9)
            p90_queue = pct([s["runner_queue_s"] for s in reals], 0.9)
            p90_exec = pct([s["execution_s"] for s in reals], 0.9)

            p75_lat = pct([s["latency_s"] for s in reals], 0.75)
            tail = [s for s in reals if s["latency_s"] >= p75_lat]
            t_len = len(tail)

            tm_lat = round(sum(s["latency_s"] for s in tail) / t_len)
            tm_anchor = round(sum(s["anchor_skew_s"] for s in tail) / t_len)
            tm_conc = round(sum(s["concurrency_wait_s"] for s in tail) / t_len)
            tm_dag = round(sum(s["dag_position_s"] for s in tail) / t_len)
            tm_queue = round(sum(s["runner_queue_s"] for s in tail) / t_len)
            tm_exec = round(sum(s["execution_s"] for s in tail) / t_len)

            sum_pos_anchor = sum(max(0, s["anchor_skew_s"]) for s in tail)
            sum_conc = sum(s["concurrency_wait_s"] for s in tail)
            sum_dag = sum(s["dag_position_s"] for s in tail)
            sum_queue = sum(s["runner_queue_s"] for s in tail)
            sum_exec = sum(s["execution_s"] for s in tail)
            denom = sum_pos_anchor + sum_conc + sum_dag + sum_queue + sum_exec

            if denom == 0:
                shares = {
                    "anchor-skew": 0.0,
                    "concurrency-serialization": 0.0,
                    "DAG-position": 0.0,
                    "runner-queue": 0.0,
                    "execution": 1.0,
                }
            else:
                shares = {
                    "anchor-skew": sum_pos_anchor / denom,
                    "concurrency-serialization": sum_conc / denom,
                    "DAG-position": sum_dag / denom,
                    "runner-queue": sum_queue / denom,
                    "execution": sum_exec / denom,
                }

            if sum_dag > 0:
                up_q_frac = sum(s["dag_upstream_queue_s"] for s in tail) / sum_dag
                up_exec_frac = sum(s["dag_upstream_exec_s"] for s in tail) / sum_dag
                up_q_str = fmt_pct(up_q_frac)
                up_exec_str = fmt_pct(up_exec_frac)
            else:
                up_q_frac = None
                up_exec_frac = None
                up_q_str = "NA"
                up_exec_str = "NA"

            ranked = sorted(
                COMP_ORDER,
                key=lambda c: (-shares[c], COMP_ORDER.index(c)),
            )
            c1, c2 = ranked[0], ranked[1]
            if shares[c1] >= 0.50:
                if c1 == "DAG-position":
                    if up_q_frac is not None and up_q_frac >= 0.50:
                        attr = "DAG-position (upstream-queue)"
                    elif up_exec_frac is not None and up_exec_frac >= 0.50:
                        attr = "DAG-position (upstream-exec)"
                    else:
                        attr = "DAG-position (upstream-mixed)"
                else:
                    attr = c1
            else:
                attr = f"mixed ({c1}+{c2})"

            rows.append({
                "check": name, "surface": ev,
                "n": str(n_real), "syn_n": str(n_syn), "excl_n": str(n_excl),
                "p50_lat_s": str(p50_lat), "p90_lat_s": str(p90_lat),
                "bound_s": bound_str,
                "status": status, "goal_status": goal_status,
                "p90_anchor_s": str(p90_anchor), "p90_conc_s": str(p90_conc),
                "p90_dag_s": str(p90_dag), "p90_queue_s": str(p90_queue),
                "p90_exec_s": str(p90_exec),
                "tail_mean_lat_s": str(tm_lat), "tail_mean_anchor_s": str(tm_anchor),
                "tail_mean_conc_s": str(tm_conc), "tail_mean_dag_s": str(tm_dag),
                "tail_mean_queue_s": str(tm_queue), "tail_mean_exec_s": str(tm_exec),
                "tail_anchor_pct": fmt_pct(shares["anchor-skew"]),
                "tail_conc_pct": fmt_pct(shares["concurrency-serialization"]),
                "tail_dag_pct": fmt_pct(shares["DAG-position"]),
                "tail_queue_pct": fmt_pct(shares["runner-queue"]),
                "tail_exec_pct": fmt_pct(shares["execution"]),
                "dag_up_q_pct": up_q_str, "dag_up_exec_pct": up_exec_str,
                "attribution": attr,
            })

    if fmt == "tsv":
        lines = [f"# {k}={v}" for k, v in meta]
        lines.append("\t".join(TSV_HEADERS))
        for r in rows:
            lines.append("\t".join(r[h] for h in TSV_HEADERS))
        rendered = "\n".join(lines) + "\n"
    else:
        lines = [
            "## Required-Check Latency Decomposition (Aggregate Only)",
            "",
            "```text",
        ]
        for k, v in meta:
            lines.append(f"{k}={v}")
        lines.extend([
            "```",
            "",
        ])
        if surf_runs["pull_request"] == 0 and surf_runs["merge_group"] == 0:
            lines.append("No completed green `ci.yml` runs found on either surface in the sampled window.")
            lines.append("")
        lines.append("| Check | Surface | n (syn/excl) | p50 lat | p90 lat | Bound | Status | Goal | p90 anchor | p90 conc | p90 DAG | p90 queue | p90 exec | Tail mean (lat/conc/DAG/q/exec) | Tail shares (anc/conc/DAG/q/exec) | DAG up (q/exec) | Attribution |")
        lines.append("|---|---|---:|---:|---:|---:|---|---|---:|---:|---:|---:|---:|---|---|---|---|")
        for r in rows:
            md_chk = sanitize_text(r["check"], "md-inline")
            n_cell = f"{r['n']} ({r['syn_n']}/{r['excl_n']})"
            tm_cell = f"{r['tail_mean_lat_s']}/{r['tail_mean_conc_s']}/{r['tail_mean_dag_s']}/{r['tail_mean_queue_s']}/{r['tail_mean_exec_s']}"
            sh_cell = f"{r['tail_anchor_pct']}/{r['tail_conc_pct']}/{r['tail_dag_pct']}/{r['tail_queue_pct']}/{r['tail_exec_pct']}"
            up_cell = f"{r['dag_up_q_pct']}/{r['dag_up_exec_pct']}"
            lines.append(
                f"| `{md_chk}` | {r['surface']} | {n_cell} | {r['p50_lat_s']} | {r['p90_lat_s']} | {r['bound_s']} | {r['status']} | {r['goal_status']} | {r['p90_anchor_s']} | {r['p90_conc_s']} | {r['p90_dag_s']} | {r['p90_queue_s']} | {r['p90_exec_s']} | {tm_cell} | {sh_cell} | {up_cell} | {r['attribution']} |"
            )
        lines.extend([
            "",
            "> **Methodology caveats:** (1) `dag_upstream_exec_s` and `dag_upstream_queue_s` use an interval-union sweep-line over `[first_job.created_at, job.created_at]`; because the GitHub `/jobs` API does not expose `needs:` edges, unrelated parallel branches running in the same window contribute an upper bound. (2) Job-level `concurrency:` waits fold into `dag_upstream_queue_s` (or `runner_queue_s` for the target job itself), whereas workflow-level `concurrency:` waits appear in `concurrency_wait_s`. (3) Strictly ADR-057 aggregate-only: zero run IDs, commit SHAs, PR numbers, runner names, or actor logins.",
            "",
        ])
        rendered = "\n".join(lines)

    sys.stdout.buffer.write(sanitize_text(rendered, "stream").encode("utf-8"))


def main():
    cmd = sys.argv[1]
    if cmd == "plan-shas":
        cmd_plan_shas(sys.argv[2], int(sys.argv[3]), sys.argv[4], sys.argv[5])
    elif cmd == "plan-runs":
        cmd_plan_runs(sys.argv[2], int(sys.argv[3]), sys.argv[4], sys.argv[5])
    elif cmd == "plan-jobs":
        cmd_plan_jobs(sys.argv[2], int(sys.argv[3]), sys.argv[4], sys.argv[5])
    elif cmd == "aggregate":
        cmd_aggregate(sys.argv[2], int(sys.argv[3]), sys.argv[4], sys.argv[5], sys.argv[6], sys.argv[7])
    else:
        die3(f"unknown internal engine command: {cmd}")


if __name__ == "__main__":
    main()
PY
}

save_fetch_snapshot() {
  while [[ "$SAVE_FETCH_DIR" == */ && "$SAVE_FETCH_DIR" != "/" ]]; do
    SAVE_FETCH_DIR="${SAVE_FETCH_DIR%/}"
  done
  assert_fixture_dir "$SAVE_FETCH_DIR"
  assert_fixture_dir "$DATA_DIR"
  if [[ -L "$SAVE_FETCH_DIR" ]]; then
    printf '::error::--save-fetch destination must not be a symlink\n' >&2
    return 3
  fi
  if ! ( umask 077 && mkdir -p -- "$SAVE_FETCH_DIR" ) 2>/dev/null; then
    printf '::error::failed to create --save-fetch directory\n' >&2
    return 3
  fi
  local -a json_files=()
  local f dst
  shopt -s nullglob
  json_files=("$DATA_DIR/"*.json)
  shopt -u nullglob
  for f in "${json_files[@]}"; do
    dst="${SAVE_FETCH_DIR%/}/${f##*/}"
    assert_fixture_dir "$dst"
    if [[ -L "$dst" ]]; then
      printf '::error::refusing to overwrite symlink inside --save-fetch directory\n' >&2
      return 3
    fi
    if ! ( umask 077 && cp -P -- "$f" "$dst" ) 2>/dev/null; then
      printf '::error::failed to copy fetched snapshot payload\n' >&2
      return 3
    fi
  done
  return 0
}

write_engine

DATA_DIR="$FIXTURE_DIR"
if [[ -z "$FIXTURE_DIR" ]]; then
  DATA_DIR="$WORK/fetch"
  assert_fixture_dir "$DATA_DIR"
  mkdir -p "$DATA_DIR" || { printf '::error::failed to create scratch fetch dir\n' >&2; exit 3; }

  for ev in pull_request merge_group; do
    gh_api_get 0 "repos/$REPO/actions/workflows/ci.yml/runs?event=$ev&status=success&per_page=100" "$DATA_DIR/runs_${ev}.json" || exit 3
  done

  assert_fixture_dir "$WORK"
  python3 "$WORK/engine.py" plan-shas "$DATA_DIR" "$SAMPLE" "$REQ_FILE" "$BOUNDS_FILE" >"$WORK/plan_shas.txt" || exit 3
  mapfile -t SHAS <"$WORK/plan_shas.txt" || exit 3
  total_shas="${#SHAS[@]}"
  idx=0
  for sha in "${SHAS[@]}"; do
    [[ -n "$sha" ]] || continue
    idx=$((idx + 1))
    if [[ ! -f "$DATA_DIR/checks_${sha}.json" ]]; then
      gh_api_get 1 "repos/$REPO/commits/${sha}/check-runs?per_page=100" "$DATA_DIR/checks_${sha}.json" || exit 3
    fi
    if [[ $((idx % 10)) -eq 0 || "$idx" -eq "$total_shas" ]]; then
      printf '[progress] check-runs %d/%d\n' "$idx" "$total_shas" >&2
    fi
  done

  assert_fixture_dir "$WORK"
  python3 "$WORK/engine.py" plan-runs "$DATA_DIR" "$SAMPLE" "$REQ_FILE" "$REPO" >"$WORK/plan_runs.txt" || exit 3
  mapfile -t SIBLING_RUNS <"$WORK/plan_runs.txt" || exit 3
  total_runs="${#SIBLING_RUNS[@]}"
  idx=0
  for rid in "${SIBLING_RUNS[@]}"; do
    [[ -n "$rid" ]] || continue
    idx=$((idx + 1))
    if [[ ! -f "$DATA_DIR/run_${rid}.json" ]]; then
      gh_api_get 0 "repos/$REPO/actions/runs/${rid}" "$DATA_DIR/run_${rid}.json" || exit 3
    fi
    if [[ $((idx % 25)) -eq 0 || "$idx" -eq "$total_runs" ]]; then
      printf '[progress] sibling-runs %d/%d\n' "$idx" "$total_runs" >&2
    fi
  done

  assert_fixture_dir "$WORK"
  python3 "$WORK/engine.py" plan-jobs "$DATA_DIR" "$SAMPLE" "$REQ_FILE" "$REPO" >"$WORK/plan_jobs.txt" || exit 3
  mapfile -t JOB_RUNS <"$WORK/plan_jobs.txt" || exit 3
  total_jobs="${#JOB_RUNS[@]}"
  idx=0
  for rid in "${JOB_RUNS[@]}"; do
    [[ -n "$rid" ]] || continue
    idx=$((idx + 1))
    if [[ ! -f "$DATA_DIR/jobs_${rid}.json" ]]; then
      gh_api_get 1 "repos/$REPO/actions/runs/${rid}/jobs?per_page=100&filter=latest" "$DATA_DIR/jobs_${rid}.json" || exit 3
    fi
    if [[ $((idx % 25)) -eq 0 || "$idx" -eq "$total_jobs" ]]; then
      printf '[progress] run-jobs %d/%d\n' "$idx" "$total_jobs" >&2
    fi
  done

  if [[ -n "$SAVE_FETCH_DIR" ]]; then
    save_fetch_snapshot || exit 3
  fi
fi

python3 "$WORK/engine.py" aggregate "$DATA_DIR" "$SAMPLE" "$REQ_FILE" "$BOUNDS_FILE" "$REPO" "$FORMAT"
