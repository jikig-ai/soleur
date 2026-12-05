#!/usr/bin/env bash
# Deterministic cheap-tier triage evaluator for session-retrospective-compound (#12575).
# Usage:
#   triage-session.sh [--run-dir <dir>] [--run-health <path>] [--transcript <path>] \
#                     [--session-state <path>] [--duration-threshold-sec <N>] \
#                     [--tool-failure-threshold <N>] [--live-run] [--discover]
# --live-run: the caller runs mid-session (hooks/stop-hook.sh on every turn end) and cannot
#   tell an in-flight ledger from an abandoned one; it suppresses run_health_unsealed only.
# Output contract (stdout):
#   WARRANTS_DEEP_ANALYSIS: true|false
#   SIGNALS_MATCHED: <comma-separated signal names or none>
#   RATIONALE: <one-line calibrated summary>
#   TRANSCRIPT_FORMAT: unrecognized   (only when --transcript is non-empty and no line is a
#                                      Claude Code JSONL record; never a signal)
# Callers: hooks/stop-hook.sh (Claude Code JSONL transcript; always --live-run),
# session-retrospective-compound/SKILL.md step 2 (any harness's transcript), and the two
# post-seal callers one-shot/references/run-health-schema.md and test-fix-loop/SKILL.md,
# which must NOT pass --live-run: their ledger is sealed, so the signal is real.
# Transcript arm: on Claude Code JSONL, operator_correction is matched only in
# operator-authored records: type=user text (not isMeta skill bodies, not isCompactSummary
# or isVisibleInTranscriptOnly summaries), attachment.type=queued_command prompts, and
# queue-operation enqueue content. A record whose origin.kind (record or attachment level)
# is set and is not "human" never counts; <task-notification>, <cross-session-message> and
# <agent-message> content never counts (the fallback when origin is absent); tagged harness
# blocks are stripped. abandoned_approach counts only the agent's own Bash/Monitor tool_use
# commands (git reset --hard) and assistant text (ABANDONED_APPROACH:). tool_failure counts
# decoded tool_result content: an is_error result starting `Exit code N` or
# `PreToolUse:<Tool> hook error:` (a hook refusal), or any result carrying an ungated
# failure marker. compaction counts {"type":"system","subtype":"compact_boundary"} records.
# Injected skill bodies (isMeta) and other attachments never count. Lines that do not parse
# (the tail read cuts the first one) are skipped. A non-Claude transcript falls back to the
# whole-text match for every signal except compaction and prints
# TRANSCRIPT_FORMAT: unrecognized.
# Scope: RETROSPECTIVE_MAX_TRANSCRIPT_BYTES (default 2097152) bounds only the tail read that
# format detection, operator_correction and abandoned_approach use. tool_failure and
# compaction count the WHOLE transcript in one streaming pass. Thresholds:
# RETROSPECTIVE_TOOL_FAILURE_THRESHOLD (default 3) and RETROSPECTIVE_COMPACTION_THRESHOLD
# (default 2, integer >= 1; no flag). If the pass fails mid-read, the tail's counts are used,
# one stderr warning is printed and RATIONALE carries `count=tail-only`.
set -euo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

RUN_DIR=""
RUN_HEALTH=""
TRANSCRIPT=""
SESSION_STATE=""
DURATION_THRESHOLD_SEC="${RETROSPECTIVE_DURATION_THRESHOLD_SEC:-1800}"
TOOL_FAILURE_THRESHOLD="${RETROSPECTIVE_TOOL_FAILURE_THRESHOLD:-3}"
DISCOVER=0
LIVE_RUN=0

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
    --live-run)
      LIVE_RUN=1; shift ;;
    -h|--help)
      echo "usage: triage-session.sh [--run-dir <dir>] [--run-health <path>] [--transcript <path>] [--session-state <path>] [--duration-threshold-sec <N>] [--tool-failure-threshold <N>] [--live-run] [--discover]"
      echo "env: RETROSPECTIVE_COMPACTION_THRESHOLD (default 2), RETROSPECTIVE_TOOL_FAILURE_THRESHOLD (default 3),"
      echo "     RETROSPECTIVE_MAX_TRANSCRIPT_BYTES (default 2097152; bounds the tail only, not tool_failure or compaction)"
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
  if grep -q '^WARRANTS_DEEP_ANALYSIS: false$' <<<"$out_c" \
    && grep -q '^WARRANTS_DEEP_ANALYSIS: true$' <<<"$out_f"; then
    echo "ok"
    exit 0
  fi
  echo "triage-session: discover self-test failed" >&2
  exit 1
fi

if [[ -n "$RUN_DIR" && ! -L "$RUN_DIR" && -z "$RUN_HEALTH" ]]; then
  RUN_HEALTH="$RUN_DIR/run_health.json"
fi

python3 - "$RUN_DIR" "$RUN_HEALTH" "$TRANSCRIPT" "$SESSION_STATE" "$DURATION_THRESHOLD_SEC" "$TOOL_FAILURE_THRESHOLD" "${RETROSPECTIVE_MAX_TRANSCRIPT_BYTES:-2097152}" "$LIVE_RUN" "${RETROSPECTIVE_COMPACTION_THRESHOLD:-2}" <<'PY'
import datetime
import errno
import glob
import json
import os
import re
import stat
import sys

run_dir, run_health_path, transcript_path, session_state_path, dur_thresh_s, tf_thresh_s, max_tr_bytes_s, live_run_s, comp_thresh_s = sys.argv[1:10]
live_run = live_run_s == "1"
try:
    dur_thresh = int(dur_thresh_s)
    tf_thresh = int(tf_thresh_s)
    max_tr_bytes = int(max_tr_bytes_s)
    comp_thresh = int(comp_thresh_s)
except ValueError:
    sys.stderr.write("triage-session: thresholds must be integers\n")
    sys.exit(2)
if comp_thresh < 1:
    sys.stderr.write("triage-session: RETROSPECTIVE_COMPACTION_THRESHOLD must be >= 1\n")
    sys.exit(2)

signals = []
details = []

# Phase ids one-shot writes before any implementation (one-shot/references/run-health-schema.md):
# a ledger holding only these under-reports the session.
PLAN_ONLY_PHASES = {"0d", "1-2"}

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
rh_unreadable = False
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
        rh_unreadable = True
        sys.stderr.write(f"triage-session: warning: failed to parse {run_health_path}\n")
if rh is not None and not isinstance(rh, dict):
    rh_unreadable = True
# A ledger that is present but unreadable under-reports the session as surely as an
# unsealed one; staying silent here is the one fail-open input the signal has.
if rh_unreadable and not live_run:
    signals.append("run_health_unsealed")
    details.append("ledger unreadable")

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
            f"status={re.sub(r'[^A-Za-z0-9._-]', '?', str(status))[:32] or 'unknown'}, errors={len(errors)}, goto_count={goto_count}, escalated={escalated}"
        )

    phase_ids = {
        p.get("phase")
        for p in (rh.get("phases") if isinstance(rh.get("phases"), list) else [])
        if isinstance(p, dict) and isinstance(p.get("phase"), str)
    }
    if not live_run and (
        rh.get("sealed") is not True
        or (phase_ids and phase_ids <= PLAN_ONLY_PHASES)
    ):
        signals.append("run_health_unsealed")
        # Ledger values are untrusted: keep RATIONALE one line.
        shown = ",".join(sorted(re.sub(r"[^A-Za-z0-9._-]", "?", i)[:32] for i in phase_ids))
        details.append(f"sealed={json.dumps(rh.get('sealed'))[:32]}, phases={shown or 'none'}")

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

# 3. Inspect transcript. The text signals (format detection, operator_correction,
#    abandoned_approach) read the tail (max_tr_bytes). tool_failure and compaction count
#    the whole file in one streaming pass, so their cost grows with the transcript
#    (~4 ms/MB, paid on every Stop-hook turn end).
# Line-anchored patterns cannot match a JSONL physical line, so a Claude transcript is
# matched over decoded tool_result content.
# Claude Code's Bash result starts `Exit code N` on its own line, no colon (#13494).
# The line-end anchor on the no-colon form keeps prose ("Exit code 1 means ...") out
# of the fallback; the colon form keeps its pre-#13494 trailing-text tolerance. On
# Claude records it counts only on an is_error result (125/125 real hits carry it),
# so text a call merely READ (an issue body, a web page) cannot raise the signal.
exit_pattern = r"(?m)^Exit code(?::[ \t]*[1-9][0-9]*\b|[ \t]+[1-9][0-9]*[ \t]*$)"
# A PreToolUse hook refusal reaches the agent as an is_error result whose content
# starts `PreToolUse:<Tool> hook error: <message>`; it carries no "deny" token.
# Line-anchored and bounded, so it is linear on a long line.
hook_pattern = r"(?m)^PreToolUse:[^\s:]{1,128} hook error:"
tf_patterns = [
    r"\bpermission\.rejected\b",
    r"(?i)\bPreToolUse\b[^\n]{0,512}\bdeny\b",  # bounded: an unbounded gap is quadratic
    r"\bSOLEUR_FLOOR_HALT\b",
    r"(?m)^[ \t]*\[FAIL\][ \t]+",
]
# A record is Claude Code JSONL when its type is one of these or it carries a
# sessionId key (newer harness-only record types all do).
claude_types = {
    "user", "assistant", "system", "attachment", "queue-operation",
    "summary", "file-history-snapshot", "progress",
    "api-request-blob", "last-prompt", "pr-link", "mode",
}


def block_text(c):
    if isinstance(c, str):
        return c
    if isinstance(c, list):
        return "\n".join(
            b["text"] for b in c
            if isinstance(b, dict) and isinstance(b.get("text"), str)
        )
    return ""


def score_record(rec):
    """-> (failed_calls, hook_refusals, is_compaction) for one parsed record.

    The only Claude-arm definition of a failed call: one per tool_result block.
    """
    if rec.get("type") == "system" and rec.get("subtype") == "compact_boundary":
        return 0, 0, True
    if rec.get("type") != "user":
        return 0, 0, False
    msg = rec.get("message")
    content = msg.get("content") if isinstance(msg, dict) else None
    failed = refusals = 0
    for blk in content if isinstance(content, list) else []:
        if not (isinstance(blk, dict) and blk.get("type") == "tool_result"):
            continue  # no isSidechain exclusion: a subagent's failed call is friction too
        t = block_text(blk.get("content"))
        is_err = blk.get("is_error") is True
        hook = is_err and re.search(hook_pattern, t) is not None
        refusals += hook
        if hook or (is_err and re.search(exit_pattern, t)) or any(re.search(p, t) for p in tf_patterns):
            failed += 1
    return failed, refusals, False


# Byte-level necessary conditions for score_record to count a tool_result line: a gated
# arm needs is_error true (any JSON spacing), an ungated arm needs its marker's bytes, and
# the deny arm needs "PreToolUse" in any case. Most results are is_error false and carry
# none, so the whole-file pass parses ~1 in 10 of them (86 MB transcript: 0.9 s -> 0.3 s).
err_true_bytes = re.compile(rb'"is_error"\s*:\s*true')
ungated_bytes = (b"permission.rejected", b"SOLEUR_FLOOR_HALT", b"[FAIL]")


def worth_parsing(raw):
    if b'"compact_boundary"' in raw:
        return True
    if b'"tool_result"' not in raw:
        return False
    return (
        err_true_bytes.search(raw) is not None
        or any(k in raw for k in ungated_bytes)
        or b"pretooluse" in raw.lower()
    )


def count_lines(lines, prefilter):
    """Sum score_record over byte lines -> (failed, refusals, compactions, claude_seen)."""
    f = h = c = seen = 0
    for raw in lines:
        if prefilter and not worth_parsing(raw):
            continue  # structural + marker prefilter: sound for any JSON spacing
        try:
            rec = json.loads(raw.decode("utf-8", "replace"))
        except (ValueError, RecursionError):
            continue  # a line cut at the size bound, a nesting bomb
        if not isinstance(rec, dict):
            continue
        rtype = rec.get("type")
        seen += (isinstance(rtype, str) and rtype in claude_types) or "sessionId" in rec
        a, b, comp = score_record(rec)
        f += a
        h += b
        c += comp
    return f, h, c, seen


def file_lines(fh, limit):
    """Lines of fh from offset 0 up to limit bytes; a line straddling the bound is dropped."""
    fh.seek(0)
    consumed = 0
    for raw in fh:
        consumed += len(raw)
        if consumed > limit:
            return
        yield raw


transcript_format = ""
count_note = ""
fh = None
fsize = 0
if transcript_path:
    # One handle for the tail read and the count pass, bounded by one fstat size.
    # O_NOFOLLOW refuses a leaf symlink (ELOOP); O_NONBLOCK keeps a FIFO from blocking
    # the open before S_ISREG can refuse it.
    try:
        fd = os.open(transcript_path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError:
        fd = -1
    if fd >= 0:
        try:
            st = os.fstat(fd)
        except OSError:
            st = None
        if st is not None and stat.S_ISREG(st.st_mode):
            fh = os.fdopen(fd, "rb")
            fsize = st.st_size
        else:
            os.close(fd)
if fh is not None:
    tail_bounded = max_tr_bytes > 0 and fsize > max_tr_bytes
    try:
        start = fsize - max_tr_bytes if tail_bounded else 0
        fh.seek(start)
        tr_bytes = fh.read(fsize - start)
    except OSError:
        tr_bytes = b""
    tr_text = tr_bytes.decode("utf-8", errors="replace")

    if tr_text.strip():
        corr_patterns = [
            r"(?i)\bOPERATOR_CORRECTION:",
            r"(?i)\"user_correction\"\s*:\s*true",
            r"(?i)\b(?:that's wrong|revert that|wrong file|stop and|do not do that|you missed)\b",
        ]
        # No trailing \b after the colon: it would need a word character next and never match.
        abandoned_marker = r"(?i)\bABANDONED_APPROACH:"
        # Bounded gaps: an unbounded one is quadratic on many openers in one line.
        reset_pattern = r"\bgit\b(?:\s+-C\s+\S+){0,8}\s+reset\b[^\n;&|]{0,200}\s--hard\b"
        excluded_prefixes = ("<task-notification", "<cross-session-message", "<agent-message")
        harness_block = re.compile(
            r"(?is)<(system-reminder|bash-stdout|bash-stderr|local-command-stdout|"
            r"local-command-stderr|task-notification|cross-session-message|agent-message)\b[^>\n]{0,256}>"
            r".*?(?:</\1\s*>|\Z)"
        )
        command_tools = ("Bash", "Monitor")

        def non_human_origin(*objs):
            # origin.kind is the harness's author tag (human, peer, coordinator,
            # task-notification). Only a set kind other than "human" excludes.
            for o in objs:
                org = o.get("origin") if isinstance(o, dict) else None
                if isinstance(org, dict) and "kind" in org and org.get("kind") != "human":
                    return True
            return False

        def operator_text(raw):
            if not isinstance(raw, str):
                return None
            if raw.lstrip().startswith(excluded_prefixes):
                return None
            return harness_block.sub(" ", raw)

        operator_texts = []
        assistant_texts = []
        bash_commands = []
        claude_records = 0
        # split("\n"), not splitlines(): U+2028/U+0085 may sit inside a JSON string.
        for line in tr_text.split("\n"):
            line = line.strip()
            if not line.startswith("{"):
                continue
            try:
                rec = json.loads(line)
            except (ValueError, RecursionError):
                continue
            if not isinstance(rec, dict):
                continue
            rtype = rec.get("type")
            if not isinstance(rtype, str):
                rtype = ""
            if rtype not in claude_types and "sessionId" not in rec:
                continue
            claude_records += 1
            if rtype == "user":
                msg = rec.get("message")
                content = msg.get("content") if isinstance(msg, dict) else None
                if isinstance(content, str):
                    content = [{"type": "text", "text": content}]
                if not isinstance(content, list):
                    continue
                if (
                    rec.get("isMeta") is True
                    or rec.get("isCompactSummary") is True
                    or rec.get("isVisibleInTranscriptOnly") is True
                    or rec.get("isSidechain") is True  # a subagent transcript: its prompt is the parent's
                    or non_human_origin(rec)
                ):
                    continue
                for blk in content:
                    if isinstance(blk, dict) and blk.get("type") == "text":
                        t = operator_text(blk.get("text"))
                        if t:
                            operator_texts.append(t)
            elif rtype == "attachment":
                att = rec.get("attachment")
                if (
                    isinstance(att, dict)
                    and att.get("type") == "queued_command"
                    and rec.get("isMeta") is not True
                    and att.get("isMeta") is not True
                    and rec.get("isSidechain") is not True
                    and not non_human_origin(rec, att)
                ):
                    t = operator_text(att.get("prompt"))
                    if t:
                        operator_texts.append(t)
            elif rtype == "queue-operation":
                if (
                    rec.get("operation") == "enqueue"
                    and rec.get("isSidechain") is not True
                    and not non_human_origin(rec)
                ):
                    t = operator_text(rec.get("content"))
                    if t:
                        operator_texts.append(t)
            elif rtype == "assistant":
                msg = rec.get("message")
                content = msg.get("content") if isinstance(msg, dict) else None
                if isinstance(content, str):
                    content = [{"type": "text", "text": content}]
                if not isinstance(content, list):
                    continue
                for blk in content:
                    if not isinstance(blk, dict):
                        continue
                    if blk.get("type") == "text" and isinstance(blk.get("text"), str):
                        assistant_texts.append(blk["text"])
                    elif blk.get("type") == "tool_use" and blk.get("name") in command_tools:
                        inp = blk.get("input")
                        cmd = inp.get("command") if isinstance(inp, dict) else None
                        if isinstance(cmd, str):
                            bash_commands.append(cmd)

        # tool_failure and compaction: one streaming pass over the whole file on the
        # Claude arm. A tail holding only a fragment of one long last line finds no
        # record, so the pass also runs then and its Claude-record count decides.
        whole = None
        if claude_records > 0 or tail_bounded:
            try:
                whole = count_lines(file_lines(fh, fsize), prefilter=True)
            except OSError as e:
                name = errno.errorcode.get(e.errno, type(e).__name__)
                sys.stderr.write(
                    f"triage-session: warning: whole-transcript count failed ({name}); tail counts used\n"
                )
                count_note = " count=tail-only"
        if claude_records > 0 or (whole is not None and whole[3] > 0):
            if whole is None:
                whole = count_lines(tr_bytes.split(b"\n"), prefilter=False)
            tf_hits, hook_refusals, compactions, _ = whole
        else:
            # Non-Claude transcript (Codex/Grok/Devin, plain text): keep the whole-text
            # match and name the gap on every run, not only in a warrants-true RATIONALE.
            transcript_format = "unrecognized"
            count_note = ""
            operator_texts = [tr_text]
            assistant_texts = [tr_text]
            bash_commands = [tr_text]
            tf_hits = sum(len(re.findall(p, tr_text)) for p in [exit_pattern, hook_pattern] + tf_patterns)
            hook_refusals = compactions = 0

        corr_hits = sum(len(re.findall(p, t)) for t in operator_texts for p in corr_patterns)
        if corr_hits >= 1:
            signals.append("operator_correction")
            details.append(f"operator_corrections={corr_hits}")

        # One per failed tool call on Claude records; the whole-text fallback counts matches.
        if tf_hits >= tf_thresh:
            signals.append("tool_failure")
            details.append(
                f"tool_failures={tf_hits}>={tf_thresh}"
                + (f"+hook_refusals={hook_refusals}" if hook_refusals >= 1 else "")
            )
        if compactions >= comp_thresh:
            signals.append("compaction")
            details.append(f"compactions={compactions}>={comp_thresh}")

        tr_abandoned = sum(len(re.findall(abandoned_marker, t)) for t in assistant_texts)
        tr_abandoned += sum(len(re.findall(reset_pattern, c)) for c in bash_commands)
        if tr_abandoned >= 1:
            abandoned_reasons.append(f"transcript_abandoned={tr_abandoned}")
    fh.close()

if abandoned_reasons and "abandoned_approach" not in signals:
    signals.append("abandoned_approach")
    details.append("+".join(abandoned_reasons))

warrants = len(signals) > 0
sig_str = ",".join(signals) if signals else "none"
if warrants:
    rationale = f"Deep forensic analysis warranted ({len(signals)} signal(s): {'; '.join(details)})."
else:
    rationale = "Clean session below all calibrated triage thresholds; deep forensic analysis not warranted."
if count_note:
    rationale = rationale[:-1] + count_note + "."

print(f"WARRANTS_DEEP_ANALYSIS: {'true' if warrants else 'false'}")
print(f"SIGNALS_MATCHED: {sig_str}")
print(f"RATIONALE: {rationale}")
if transcript_format:
    print(f"TRANSCRIPT_FORMAT: {transcript_format}")
PY
