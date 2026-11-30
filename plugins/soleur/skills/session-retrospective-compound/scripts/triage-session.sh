#!/usr/bin/env bash
# Deterministic cheap-tier triage evaluator for session-retrospective-compound (#12575).
# Usage:
#   triage-session.sh [--run-dir <dir>] [--run-health <path>] [--transcript <path>] \
#                     [--session-state <path>] [--duration-threshold-sec <N>] \
#                     [--tool-failure-threshold <N>] [--discover]
# Output contract (stdout):
#   WARRANTS_DEEP_ANALYSIS: true|false
#   SIGNALS_MATCHED: <comma-separated signal names or none>
#   RATIONALE: <one-line calibrated summary>
set -euo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

RUN_DIR=""
RUN_HEALTH=""
TRANSCRIPT=""
SESSION_STATE=""
DURATION_THRESHOLD_SEC="${RETROSPECTIVE_DURATION_THRESHOLD_SEC:-1800}"
TOOL_FAILURE_THRESHOLD="${RETROSPECTIVE_TOOL_FAILURE_THRESHOLD:-2}"
DISCOVER=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --run-dir)
      [[ $# -ge 2 ]] || { echo "triage-session: --run-dir requires a value" >&2; exit 2; }
      RUN_DIR="$2"; shift 2 ;;
    --run-health)
      [[ $# -ge 2 ]] || { echo "triage-session: --run-health requires a value" >&2; exit 2; }
      RUN_HEALTH="$2"; shift 2 ;;
    --transcript)
      [[ $# -ge 2 ]] || { echo "triage-session: --transcript requires a value" >&2; exit 2; }
      TRANSCRIPT="$2"; shift 2 ;;
    --session-state)
      [[ $# -ge 2 ]] || { echo "triage-session: --session-state requires a value" >&2; exit 2; }
      SESSION_STATE="$2"; shift 2 ;;
    --duration-threshold-sec)
      [[ $# -ge 2 ]] || { echo "triage-session: --duration-threshold-sec requires a value" >&2; exit 2; }
      DURATION_THRESHOLD_SEC="$2"; shift 2 ;;
    --tool-failure-threshold)
      [[ $# -ge 2 ]] || { echo "triage-session: --tool-failure-threshold requires a value" >&2; exit 2; }
      TOOL_FAILURE_THRESHOLD="$2"; shift 2 ;;
    --discover)
      DISCOVER=1; shift ;;
    -h|--help)
      echo "usage: triage-session.sh [--run-dir <dir>] [--run-health <path>] [--transcript <path>] [--session-state <path>] [--duration-threshold-sec <N>] [--tool-failure-threshold <N>] [--discover]"
      exit 0 ;;
    *)
      echo "triage-session: unknown argument: $1" >&2
      exit 2 ;;
  esac
done

if [[ "$DISCOVER" -eq 1 ]]; then
  DISC_TMP="$(mktemp -d -t triage-disc.XXXXXXXX)" || { echo "triage-session: mktemp failed" >&2; exit 2; }
  trap 'rm -rf "$DISC_TMP"' EXIT
  mkdir -p "$DISC_TMP/clean" "$DISC_TMP/fail"
  cat > "$DISC_TMP/clean/run_health.json" <<'EOF'
{"schema_version":1,"status":"completed","sealed":true,"started_at":"2026-11-28T10:00:00Z","completed_at":"2026-11-28T10:01:00Z","phases":[],"errors":[],"goto_count":0}
EOF
  cat > "$DISC_TMP/fail/run_health.json" <<'EOF'
{"schema_version":1,"status":"failed","sealed":true,"started_at":"2026-11-28T10:00:00Z","completed_at":"2026-11-28T10:05:00Z","phases":[],"errors":[{"phase":"3","message":"failed"}],"goto_count":1}
EOF
  out_c="$(bash "${BASH_SOURCE[0]}" --run-dir "$DISC_TMP/clean" 2>/dev/null || true)"
  out_f="$(bash "${BASH_SOURCE[0]}" --run-dir "$DISC_TMP/fail" 2>/dev/null || true)"
  if printf '%s\n' "$out_c" | grep -q '^WARRANTS_DEEP_ANALYSIS: false$' \
    && printf '%s\n' "$out_f" | grep -q '^WARRANTS_DEEP_ANALYSIS: true$'; then
    echo "ok"
    exit 0
  fi
  echo "triage-session: discover self-test failed" >&2
  exit 1
fi

if [[ -n "$RUN_DIR" && ! -L "$RUN_DIR" && -z "$RUN_HEALTH" ]]; then
  RUN_HEALTH="$RUN_DIR/run_health.json"
fi

python3 - "$RUN_DIR" "$RUN_HEALTH" "$TRANSCRIPT" "$SESSION_STATE" "$DURATION_THRESHOLD_SEC" "$TOOL_FAILURE_THRESHOLD" "${RETROSPECTIVE_MAX_TRANSCRIPT_BYTES:-2097152}" <<'PY'
import datetime
import glob
import json
import os
import re
import sys

run_dir, run_health_path, transcript_path, session_state_path, dur_thresh_s, tf_thresh_s, max_tr_bytes_s = sys.argv[1:8]
try:
    dur_thresh = int(dur_thresh_s)
    tf_thresh = int(tf_thresh_s)
    max_tr_bytes = int(max_tr_bytes_s)
except ValueError:
    sys.stderr.write("triage-session: thresholds must be integers\n")
    sys.exit(2)

signals = []
details = []

def parse_iso(ts: str):
    if not ts or not isinstance(ts, str):
        return None
    try:
        if ts.endswith("Z"):
            ts = ts[:-1] + "+00:00"
        return datetime.datetime.fromisoformat(ts)
    except ValueError:
        return None

# 1. Inspect run_health.json
rh = None
if (
    run_health_path
    and not (run_dir and os.path.islink(run_dir))
    and os.path.isfile(run_health_path)
    and not os.path.islink(run_health_path)
):
    try:
        with open(run_health_path, "r", encoding="utf-8") as fh:
            rh = json.load(fh)
    except Exception:
        sys.stderr.write(f"triage-session: warning: failed to parse {run_health_path}\n")

if isinstance(rh, dict):
    status = rh.get("status", "")
    errors = rh.get("errors") if isinstance(rh.get("errors"), list) else []
    goto_count = rh.get("goto_count", 0) if isinstance(rh.get("goto_count"), int) else 0
    rev_cov = rh.get("reviewed_coverage", "")
    seats = rh.get("seats_summary") if isinstance(rh.get("seats_summary"), dict) else {}
    escalated = seats.get("escalated", 0) if isinstance(seats.get("escalated"), int) else 0
    failed_phases = [
        p.get("phase", "?")
        for p in (rh.get("phases") if isinstance(rh.get("phases"), list) else [])
        if isinstance(p, dict) and p.get("status") in ("failed", "budget-capped")
    ]
    if (
        status in ("failed", "budget-capped")
        or len(errors) >= 1
        or goto_count >= 1
        or rev_cov == "degraded"
        or escalated >= 1
        or len(failed_phases) >= 1
    ):
        signals.append("run_health_non_clean")
        details.append(
            f"status={status or 'unknown'}, errors={len(errors)}, goto_count={goto_count}, escalated={escalated}"
        )

    started_dt = parse_iso(rh.get("started_at", ""))
    completed_dt = parse_iso(rh.get("completed_at", ""))
    if started_dt and completed_dt:
        elapsed = (completed_dt - started_dt).total_seconds()
        if elapsed > dur_thresh:
            signals.append("long_duration")
            details.append(f"duration_sec={int(elapsed)}>{dur_thresh}")

# 2. Check phase_prompts/*.attempt-[2-9]*.md and session-state.md for abandoned_approach
abandoned_reasons = []
if run_dir and os.path.isdir(run_dir) and not os.path.islink(run_dir):
    prompts_dir = os.path.join(run_dir, "phase_prompts")
    if os.path.isdir(prompts_dir) and not os.path.islink(prompts_dir):
        retries = sorted(glob.glob(os.path.join(prompts_dir, "*.attempt-[2-9]*.md")))
        if retries:
            abandoned_reasons.append(f"phase_prompt_retries={len(retries)}")

if session_state_path and os.path.isfile(session_state_path) and not os.path.islink(session_state_path):
    try:
        with open(session_state_path, "r", encoding="utf-8", errors="replace") as fh:
            ss_text = fh.read()
        goto_lines = len(re.findall(r"(?m)^verb:\s*goto\s*$", ss_text))
        if goto_lines >= 1:
            abandoned_reasons.append(f"session_state_goto={goto_lines}")
    except OSError:
        pass

# 3. Inspect transcript (bounded to tail max_tr_bytes to keep Stop-hook latency O(1))
if transcript_path and os.path.isfile(transcript_path) and not os.path.islink(transcript_path):
    try:
        fsize = os.path.getsize(transcript_path)
        with open(transcript_path, "rb") as fh:
            if max_tr_bytes > 0 and fsize > max_tr_bytes:
                fh.seek(fsize - max_tr_bytes)
            tr_text = fh.read().decode("utf-8", errors="replace")
    except OSError:
        tr_text = ""

    if tr_text:
        corr_patterns = [
            r"(?i)\bOPERATOR_CORRECTION:",
            r"(?i)\"user_correction\"\s*:\s*true",
            r"(?i)\b(?:that's wrong|revert that|wrong file|stop and|do not do that|you missed)\b",
        ]
        corr_hits = sum(len(re.findall(p, tr_text)) for p in corr_patterns)
        if corr_hits >= 1:
            signals.append("operator_correction")
            details.append(f"operator_corrections={corr_hits}")

        tf_patterns = [
            r"(?m)^Exit code:[ \t]*[1-9][0-9]*\b",
            r"\bpermission\.rejected\b",
            r"(?i)\bPreToolUse\b[^\n]*\bdeny\b",
            r"\bSOLEUR_FLOOR_HALT\b",
            r"(?m)^[ \t]*\[FAIL\][ \t]+",
        ]
        tf_hits = sum(len(re.findall(p, tr_text)) for p in tf_patterns)
        if tf_hits >= tf_thresh:
            signals.append("tool_failure")
            details.append(f"tool_failures={tf_hits}>={tf_thresh}")

        tr_abandoned = len(re.findall(r"(?i)\b(?:ABANDONED_APPROACH:|git reset --hard)\b", tr_text))
        if tr_abandoned >= 1:
            abandoned_reasons.append(f"transcript_abandoned={tr_abandoned}")

if abandoned_reasons and "abandoned_approach" not in signals:
    signals.append("abandoned_approach")
    details.append("+".join(abandoned_reasons))

warrants = len(signals) > 0
sig_str = ",".join(signals) if signals else "none"
if warrants:
    rationale = f"Deep forensic analysis warranted ({len(signals)} signal(s): {'; '.join(details)})."
else:
    rationale = "Clean session below all calibrated triage thresholds; deep forensic analysis not warranted."

print(f"WARRANTS_DEEP_ANALYSIS: {'true' if warrants else 'false'}")
print(f"SIGNALS_MATCHED: {sig_str}")
print(f"RATIONALE: {rationale}")
PY
