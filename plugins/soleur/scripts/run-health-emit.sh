#!/usr/bin/env bash
# run-health-emit.sh — upsert a phase entry into run_health.json + snapshot prompt text.
# Usage:
#   run-health-emit.sh --discover
#   run-health-emit.sh --run-dir <dir> --status <completed|failed|budget-capped> --seal
#                      [--session-state <path>] [--import-tally]
#   run-health-emit.sh --run-dir <dir> [--run-id <id>] [--issue <N>] [--branch <b>] [--harness <h>]
#                     --phase <name> --status <token>
#                     [--prompt-file <path>] [--error <msg>] [--reviewed-coverage <v>] [--seal]
#   run-health-emit.sh --run-dir <dir> --strict-evidence <path|/dev/stdin>
#                     (fail-closed mode: exits 2 on validation/argument error, 3 on write failure)
# Idempotent: re-invoking with the same phase updates the existing entry rather than duplicating.
# --seal sets sealed only with a terminal status. A phase name never seals by itself.
# After the seal, sealed, completed_at, status, goto_count, tally_show, unclosed_phases and
# phases[] keep the first seal's values: a --phase write goes into the open resumes[-1].phases
# (opening an entry when none is open), a later terminal --seal sets that entry's resealed_at
# and status, and a post-seal failed/budget-capped emit also appends ONE errors[] row tagged
# with resume and status (an identical re-emit, or a message-less one whose resume already
# holds a row with that status, adds none). The first seal records unclosed_phases (non-terminal phase names).
# Storage is under .soleur/runs/<run-id>/ (gitignored). Emission failures are non-fatal: the
# script exits 0 on best-effort write errors after printing a warning to stderr.
set -u

unset SOLEUR_RUN_HEALTH_SEAL SOLEUR_RUN_HEALTH_SESSION_STATE \
  SOLEUR_RUN_HEALTH_IMPORT_TALLY SOLEUR_RUN_HEALTH_TALLY_SHOW

RUN_DIR=""
RUN_ID=""
ISSUE=""
BRANCH=""
HARNESS="${SOLEUR_HARNESS:-unknown}"
PHASE=""
STATUS=""
PROMPT_FILE=""
ERROR_MSG=""
REVIEWED_COVERAGE=""
SEAL=0
IMPORT_TALLY=0
SESSION_STATE=""
DISCOVER=0
STRICT_EVIDENCE=""
STRICT_EVIDENCE_SET=0
STRICT_ARG_ERR=0
STRICT_MIXED_FLAGS=0

say() {
  python3 -c 'import sys; s=sys.argv[1]
for ch in ("\n","\r","\u2028","\u2029"):
    s=s.replace(ch,"")
sys.stderr.write("run-health-emit: %s\n" % s)' "$1"
}

for _a in "$@"; do
  [[ "$_a" == "--strict-evidence" ]] && STRICT_EVIDENCE_SET=1
done

while [[ $# -gt 0 ]]; do
  case "$1" in
    --run-dir)
      if [[ $# -lt 2 ]]; then
        echo "run-health-emit: --run-dir requires a value" >&2
        [[ "$STRICT_EVIDENCE_SET" == "1" ]] && exit 2
        exit 0
      fi
      RUN_DIR="$2"; shift 2 ;;
    --run-id) [[ $# -ge 2 ]] || { echo "run-health-emit: --run-id requires a value" >&2; [[ "$STRICT_EVIDENCE_SET" == "1" ]] && exit 2; exit 0; }; RUN_ID="$2"; STRICT_MIXED_FLAGS=1; shift 2 ;;
    --issue) [[ $# -ge 2 ]] || { echo "run-health-emit: --issue requires a value" >&2; [[ "$STRICT_EVIDENCE_SET" == "1" ]] && exit 2; exit 0; }; ISSUE="$2"; STRICT_MIXED_FLAGS=1; shift 2 ;;
    --branch) [[ $# -ge 2 ]] || { echo "run-health-emit: --branch requires a value" >&2; [[ "$STRICT_EVIDENCE_SET" == "1" ]] && exit 2; exit 0; }; BRANCH="$2"; STRICT_MIXED_FLAGS=1; shift 2 ;;
    --harness) [[ $# -ge 2 ]] || { echo "run-health-emit: --harness requires a value" >&2; [[ "$STRICT_EVIDENCE_SET" == "1" ]] && exit 2; exit 0; }; HARNESS="$2"; STRICT_MIXED_FLAGS=1; shift 2 ;;
    --phase) [[ $# -ge 2 ]] || { echo "run-health-emit: --phase requires a value" >&2; [[ "$STRICT_EVIDENCE_SET" == "1" ]] && exit 2; exit 0; }; PHASE="$2"; STRICT_MIXED_FLAGS=1; shift 2 ;;
    --status) [[ $# -ge 2 ]] || { echo "run-health-emit: --status requires a value" >&2; [[ "$STRICT_EVIDENCE_SET" == "1" ]] && exit 2; exit 0; }; STATUS="$2"; STRICT_MIXED_FLAGS=1; shift 2 ;;
    --prompt-file) [[ $# -ge 2 ]] || { echo "run-health-emit: --prompt-file requires a value" >&2; [[ "$STRICT_EVIDENCE_SET" == "1" ]] && exit 2; exit 0; }; PROMPT_FILE="$2"; STRICT_MIXED_FLAGS=1; shift 2 ;;
    --error) [[ $# -ge 2 ]] || { echo "run-health-emit: --error requires a value" >&2; [[ "$STRICT_EVIDENCE_SET" == "1" ]] && exit 2; exit 0; }; ERROR_MSG="$2"; STRICT_MIXED_FLAGS=1; shift 2 ;;
    --reviewed-coverage) [[ $# -ge 2 ]] || { echo "run-health-emit: --reviewed-coverage requires a value" >&2; [[ "$STRICT_EVIDENCE_SET" == "1" ]] && exit 2; exit 0; }; REVIEWED_COVERAGE="$2"; STRICT_MIXED_FLAGS=1; shift 2 ;;
    --session-state) [[ $# -ge 2 ]] || { echo "run-health-emit: --session-state requires a value" >&2; [[ "$STRICT_EVIDENCE_SET" == "1" ]] && exit 2; exit 0; }; SESSION_STATE="$2"; STRICT_MIXED_FLAGS=1; shift 2 ;;
    --seal) SEAL=1; STRICT_MIXED_FLAGS=1; shift ;;
    --import-tally) IMPORT_TALLY=1; STRICT_MIXED_FLAGS=1; shift ;;
    --discover) DISCOVER=1; STRICT_MIXED_FLAGS=1; shift ;;
    --strict-evidence)
      [[ $# -ge 2 && -n "$2" ]] || { echo "run-health-emit: --strict-evidence requires a non-empty value" >&2; exit 2; }
      STRICT_EVIDENCE="$2"; STRICT_EVIDENCE_SET=1; shift 2 ;;
    *) say "unknown arg $1"; STRICT_ARG_ERR=1; shift ;;
  esac
done

if [[ "$DISCOVER" == "1" ]]; then
  d="$(mktemp -d -t runhealth-discover.XXXXXXXX)" || { echo "run-health-emit: mktemp failed" >&2; exit 0; }
  trap 'rm -rf -- "${d:-/nonexistent}"' EXIT
  printf 'discover\n' > "$d/prompt.md"
  bash "$0" --run-dir "$d/run" --phase 0 --status started --prompt-file "$d/prompt.md" >/dev/null
  bash "$0" --run-dir "$d/run" --status completed --seal >/dev/null
  if python3 - "$d/run/run_health.json" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(1)
ok = (
    data.get("sealed") is True
    and type(data.get("schema_version")) is int
    and data.get("schema_version") == 1
    and len(data.get("phases") or []) == 1
)
sys.exit(0 if ok else 1)
PY
  then
    echo ok
  else
    echo "run-health-emit: discover failed" >&2
  fi
  rm -rf "$d"
  exit 0
fi

# Strict minimized evidence is a separate fail-closed mode. It validates before mkdir and
# never inherits the default writer's best-effort exit-0 behavior.
if [[ "$STRICT_EVIDENCE_SET" == "1" ]]; then
  [[ "$STRICT_ARG_ERR" == "0" ]] || { echo "run-health-emit: unknown argument rejected in --strict-evidence mode" >&2; exit 2; }
  [[ "$STRICT_MIXED_FLAGS" == "0" ]] || { echo "run-health-emit: --strict-evidence cannot be combined with phase/seal flags" >&2; exit 2; }
  [[ -n "$RUN_DIR" && -n "$STRICT_EVIDENCE" ]] || { echo "run-health-emit: --run-dir and --strict-evidence value required" >&2; exit 2; }
  python3 - "$RUN_DIR" "$STRICT_EVIDENCE" 3<&0 <<'PY'
import fcntl, json, os, re, secrets, stat, sys

run_dir = sys.argv[1].rstrip("/") or "/"
evidence_path = sys.argv[2]
health = os.path.join(run_dir, "run_health.json")
EXPECTED = {
    "schema_version", "evidence_id", "head_sha", "config_digest", "authority_digest",
    "registry_digest", "arm", "literal", "tool", "executed", "error_type", "result",
    "generator_suite", "generator_exit", "installer_suite", "installer_exit",
    "direct_inspection", "correlation", "fresh_session",
}

def invalid(message):
    print("run-health-emit: strict evidence: " + message, file=sys.stderr)
    sys.exit(2)

def read_bounded(path):
    if path == "/dev/stdin":
        try:
            with os.fdopen(3, "rb") as handle:
                return handle.read(65537)
        except OSError:
            invalid("unreadable evidence")
    if os.path.islink(path):
        invalid("symlink evidence")
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        try:
            st = os.fstat(fd)
            if not stat.S_ISREG(st.st_mode):
                invalid("non-regular evidence")
            with os.fdopen(fd, "rb") as handle:
                fd = -1
                return handle.read(65537)
        finally:
            if fd != -1:
                os.close(fd)
    except OSError:
        invalid("unreadable evidence")

raw = read_bounded(evidence_path)
if len(raw) > 65536:
    invalid("evidence too large")
try:
    evidence = json.loads(raw)
    if not isinstance(evidence, dict) or set(evidence) != EXPECTED:
        invalid("unknown or missing fields")
except Exception:
    invalid("malformed evidence")

if type(evidence["schema_version"]) is not int or evidence["schema_version"] != 1:
    invalid("schema version")
for key, pattern in (("evidence_id", r"[0-9a-f]{32}"), ("head_sha", r"[0-9a-f]{40}"),
                     ("config_digest", r"[0-9a-f]{64}"), ("authority_digest", r"[0-9a-f]{64}"),
                     ("registry_digest", r"[0-9a-f]{64}")):
    if not isinstance(evidence[key], str) or re.fullmatch(pattern, evidence[key]) is None:
        invalid(key)
arm = evidence["arm"]
expected = {
    "shell": ("echo SEAT_GUARD_CANARY", "shell", ("permission.rejected",), "RS-PREFIX"),
    "execute": ("void 0", "execute", ("tool.execution", "Tool.Error"), "RS-EXECUTE"),
}.get(arm)
if expected is None:
    invalid("arm")
literal, tool, error_types, result = expected
if (evidence["literal"], evidence["tool"], evidence["result"]) != (literal, tool, result) or evidence["error_type"] not in error_types:
    invalid("arm tuple")
if evidence["executed"] is not False:
    invalid("executed")
if evidence["generator_suite"] != "sync-opencode-adapter --check" or type(evidence["generator_exit"]) is not int or evidence["generator_exit"] != 0:
    invalid("generator result")
if evidence["installer_suite"] != "install-opencode-adapter --check" or type(evidence["installer_exit"]) is not int or evidence["installer_exit"] != 0:
    invalid("installer result")
for key in ("direct_inspection", "correlation", "fresh_session"):
    if evidence[key] != "attested":
        invalid(key)

if os.path.islink(run_dir) or os.path.islink(health):
    invalid("symlink target")
if os.path.exists(run_dir) and not os.path.isdir(run_dir):
    invalid("run_dir not a directory")

def load_existing_ledger():
    if not os.path.lexists(health):
        return {}
    if os.path.islink(health):
        invalid("symlink target")
    try:
        fd = os.open(health, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        try:
            st = os.fstat(fd)
            if not stat.S_ISREG(st.st_mode):
                invalid("unreadable ledger")
            with os.fdopen(fd, "r", encoding="utf-8") as handle:
                fd = -1
                loaded = json.load(handle)
        finally:
            if fd != -1:
                os.close(fd)
    except Exception:
        invalid("unreadable ledger")
    if not isinstance(loaded, dict):
        invalid("ledger shape")
    if "schema_version" in loaded and (type(loaded["schema_version"]) is not int or loaded["schema_version"] != 1):
        invalid("ledger schema version")
    return loaded

def validate_existing_records(loaded):
    existing = loaded.get("opencode_seat_guard_evidence", [])
    if not isinstance(existing, list) or any(not isinstance(row, dict) for row in existing):
        invalid("evidence ledger shape")
    if any(row.get("evidence_id") == evidence["evidence_id"] for row in existing):
        invalid("duplicate evidence id")
    return existing

# Pre-validate any existing ledger before mkdir so invalid/duplicate calls never create directories.
if os.path.lexists(health):
    validate_existing_records(load_existing_ledger())

temporary = None
created_tmp = False
lock_fd = -1
try:
    os.makedirs(run_dir, mode=0o700, exist_ok=True)
    if os.path.islink(run_dir):
        invalid("symlink target")
    os.chmod(run_dir, 0o700)
    lock_path = os.path.join(run_dir, ".run_health.lock")
    lock_fd = os.open(lock_path, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    fcntl.flock(lock_fd, fcntl.LOCK_EX)
    data = load_existing_ledger()
    records = validate_existing_records(data)
    data["schema_version"] = 1
    data.setdefault("run_id", os.path.basename(run_dir))
    data.setdefault("phases", [])
    data.setdefault("errors", [])
    data.setdefault("sealed", False)
    records.append(evidence)
    data["opencode_seat_guard_evidence"] = records
    temporary = f"{health}.{os.getpid()}.{secrets.token_hex(8)}.tmp"
    fd = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    created_tmp = True
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        json.dump(data, handle, indent=2)
        handle.write("\n")
    os.replace(temporary, health)
    created_tmp = False
except SystemExit:
    raise
except OSError:
    if created_tmp and temporary:
        try:
            os.remove(temporary)
        except OSError:
            pass
    print("run-health-emit: strict evidence write failed", file=sys.stderr)
    sys.exit(3)
finally:
    if lock_fd != -1:
        try:
            fcntl.flock(lock_fd, fcntl.LOCK_UN)
        except OSError:
            pass
        os.close(lock_fd)
PY
  rc=$?
  exit "$rc"
fi

# Refuse before mkdir. A Python-only check would already have created the directory,
# and the heredoc discards Python stderr.
if [[ -n "$PHASE" ]]; then
  if [[ "$PHASE" == "." || "$PHASE" == ".." || "$PHASE" == *..* || "$PHASE" == *.attempt-* || ! "$PHASE" =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "run-health-emit: refused phase token" >&2
    exit 0
  fi
fi

if [[ "$SEAL" == "1" ]]; then
  if [[ -z "$RUN_DIR" || -z "$STATUS" ]]; then
    echo "run-health-emit: --run-dir and --status required with --seal" >&2
    exit 0
  fi
elif [[ -z "$RUN_DIR" || -z "$PHASE" || -z "$STATUS" ]]; then
  echo "run-health-emit: --run-dir, --phase, --status required" >&2
  exit 0
fi

if [[ -L "$RUN_DIR" ]]; then
  echo "run-health-emit: refused symlink run-dir" >&2
  exit 0
fi

TALLY_SHOW=""
if [[ "$IMPORT_TALLY" == "1" ]]; then
  _tally_dir="$(cd "$(dirname "$0")" && pwd)"
  if ! TALLY_SHOW="$(PATH="${PATH}:${_tally_dir}" pipeline-tally.sh show 2>/dev/null)"; then
    echo "run-health-emit: tally show failed" >&2
    TALLY_SHOW=""
  fi
fi

if [[ -n "$SESSION_STATE" && ! -f "$SESSION_STATE" ]]; then
  echo "run-health-emit: session-state missing" >&2
fi

mkdir -p "$RUN_DIR/phase_prompts" 2>/dev/null || { say "cannot create $RUN_DIR"; exit 0; }
chmod 700 "$RUN_DIR" "$RUN_DIR/phase_prompts" 2>/dev/null || true

HEALTH="$RUN_DIR/run_health.json"
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# Resolve run metadata: prefer existing file, then args, then defaults.
if [[ -z "$RUN_ID" ]]; then
  if [[ -f "$HEALTH" ]]; then
    RUN_ID="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("run_id",""))' "$HEALTH" 2>/dev/null)" || RUN_ID=""
  fi
  [[ -z "$RUN_ID" ]] && RUN_ID="$(basename "$RUN_DIR")"
fi
[[ -z "$BRANCH" ]] && BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)"
[[ -z "$ISSUE" ]] && ISSUE=""

SOLEUR_RUN_HEALTH_SEAL="$SEAL" \
SOLEUR_RUN_HEALTH_SESSION_STATE="$SESSION_STATE" \
SOLEUR_RUN_HEALTH_IMPORT_TALLY="$IMPORT_TALLY" \
SOLEUR_RUN_HEALTH_TALLY_SHOW="$TALLY_SHOW" \
python3 - "$HEALTH" "$RUN_ID" "$ISSUE" "$BRANCH" "$HARNESS" "$PHASE" "$STATUS" "$NOW" "$ERROR_MSG" "$REVIEWED_COVERAGE" "$PROMPT_FILE" "$RUN_DIR" <<'PY' 2>/dev/null || echo "run-health-emit: python write failed (non-fatal)" >&2
import json, os, re, sys

(health, run_id, issue, branch, harness, phase, status, now, err, rcov, prompt_file, run_dir) = sys.argv[1:13]
seal = os.environ.get("SOLEUR_RUN_HEALTH_SEAL", "") == "1"
session_state = os.environ.get("SOLEUR_RUN_HEALTH_SESSION_STATE", "")
import_tally = os.environ.get("SOLEUR_RUN_HEALTH_IMPORT_TALLY", "") == "1"
tally_show = os.environ.get("SOLEUR_RUN_HEALTH_TALLY_SHOW", "")
terminal = ("completed", "failed", "budget-capped")

def goto_count(path):
    if not path or not os.path.isfile(path):
        return 0
    n = 0
    try:
        with open(path) as handle:
            for line in handle:
                if line.rstrip("\r\n") == "verb: goto":
                    n += 1
    except OSError:
        return 0
    return n

SECRET_RE = re.compile(
    r"BEGIN [A-Z ]*PRIVATE KEY|sk-ant-[A-Za-z0-9_-]{10,}|gh[pousr]_[A-Za-z0-9._~+/=-]{16,}|"
    r"github_pat_[A-Za-z0-9._~+/=-]{16,}|sk_(?:live|test)_[A-Za-z0-9]{16,}|"
    r"dp\.(?:pt|st|sa|ct)\.[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}"
)

data = {}
if os.path.islink(health):
    sys.exit(2)
if os.path.exists(health):
    try:
        with open(health) as f:
            loaded = json.load(f)
            if not isinstance(loaded, dict):
                sys.exit(2)
            data = loaded
    except Exception:
        sys.exit(2)
if not isinstance(data, dict):
    sys.exit(2)

was_sealed = bool(data.get("sealed"))
saved_status = data.get("status")
saved_completed = data.get("completed_at")

data["schema_version"] = 1
data.setdefault("run_id", run_id)
data.setdefault("issue", issue)
data.setdefault("branch", branch)
data.setdefault("harness", harness)
data.setdefault("started_at", now)
data.setdefault("phases", [])
data.setdefault("errors", [])
data.setdefault("sealed", False)
if rcov:
    data["reviewed_coverage"] = rcov

# The reader computes sealed-then-resumed from the resume entries; no seal state is stored.
def open_resume():
    resumes = data.get("resumes")
    if not isinstance(resumes, list):
        resumes = []
        data["resumes"] = resumes
    if not resumes or not isinstance(resumes[-1], dict) or "resealed_at" in resumes[-1]:
        resumes.append({"opened_at": now, "phases": []})
    if not isinstance(resumes[-1].get("phases"), list):
        resumes[-1]["phases"] = []
    return len(resumes) - 1

phase_rows = data["phases"]
resume_index = None
if phase and was_sealed:
    resume_index = open_resume()
    phase_rows = data["resumes"][resume_index]["phases"]

clean_err = ""
if err:
    clean_err = SECRET_RE.sub("[REDACTED]", err)
    clean_err = re.sub(r"[\x00-\x1f\x7f\u0085\u2028\u2029]", " ", clean_err)[:512]
top_err = None

# A post-seal failure records ONE errors[] row per resume, not one per emit (DIG-E1): an
# identical re-emit (same resume, status, phase and message) adds nothing, and an emit with no
# --error adds nothing when that resume already holds a row with its status (and its phase,
# when --phase names one).
post_seal_fail = was_sealed and status in ("failed", "budget-capped")
def post_seal_dup(resume, phase_name, msg):
    for e in data["errors"]:
        if not isinstance(e, dict) or e.get("resume") != resume or e.get("status") != status:
            continue
        if msg is None:
            if phase_name is None or e.get("phase") == phase_name:
                return True
        elif e.get("phase") == phase_name and e.get("msg") == msg:
            return True
    return False

if phase:
    entry = None
    for p in phase_rows:
        if isinstance(p, dict) and p.get("phase") == phase:
            entry = p
            break
    if entry is None:
        entry = {"phase": phase, "started_at": now}
        phase_rows.append(entry)
    entry["status"] = status
    if status in terminal:
        entry["ended_at"] = now
    else:
        entry.pop("ended_at", None)
        if "started_at" not in entry:
            entry["started_at"] = now
    if err and post_seal_fail and post_seal_dup(resume_index, phase, clean_err):
        top_err = {}  # already recorded for this resume: no second row
    elif err:
        entry.setdefault("errors", []).append({"at": now, "msg": clean_err})
        top_err = {"phase": phase, "at": now, "msg": clean_err}
        if resume_index is not None:
            top_err["resume"] = resume_index
        data["errors"].append(top_err)
    if prompt_file and os.path.isfile(prompt_file) and not os.path.islink(prompt_file):
        pp_dir = os.path.join(run_dir, "phase_prompts")
        os.makedirs(pp_dir, exist_ok=True)
        try:
            os.chmod(pp_dir, 0o700)
        except OSError:
            pass
        base = os.path.join(pp_dir, "%s.md" % phase)
        if os.path.islink(base):
            sys.exit(2)
        if os.path.exists(base):
            n = 2
            while True:
                dest = os.path.join(pp_dir, "%s.attempt-%d.md" % (phase, n))
                if os.path.islink(dest):
                    sys.exit(2)
                if not os.path.exists(dest):
                    break
                n += 1
        else:
            dest = base
        with open(prompt_file, "rb") as src:
            blob = src.read()
        try:
            fd = os.open(dest, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        except OSError:
            sys.exit(2)
        with os.fdopen(fd, "wb") as handle:
            handle.write(blob)
        entry["prompt_snapshot"] = os.path.relpath(dest, run_dir)

if (not was_sealed) and seal and status in terminal:
    data["sealed"] = True
    data["completed_at"] = now
    data["status"] = status
    data["goto_count"] = goto_count(session_state)
    if import_tally:
        data["tally_show"] = tally_show
    data["unclosed_phases"] = [
        p.get("phase")
        for p in data["phases"]
        if isinstance(p, dict) and p.get("status") not in terminal
    ]
# A post-seal failed/budget-capped emit (with or without --seal, with or without --phase)
# must reach the readers: the top-level status keeps the first seal's value, so the failure
# lands in errors[] (which triage-session counts) tagged with its resume index and status.
if post_seal_fail:
    if resume_index is None:
        resume_index = open_resume()
    if top_err is None:
        msg = clean_err or ("resume ended %s" % status)
        if not post_seal_dup(resume_index, phase or None, clean_err or None):
            top_err = {"at": now, "msg": msg, "resume": resume_index}
            if phase:
                top_err["phase"] = phase
            data["errors"].append(top_err)
    if top_err:
        top_err["status"] = status
if was_sealed and seal and status in terminal:
    resumes = data.get("resumes")
    if isinstance(resumes, list) and resumes and isinstance(resumes[-1], dict) and "resealed_at" not in resumes[-1]:
        resumes[-1]["resealed_at"] = now
        resumes[-1]["status"] = status
if was_sealed:
    data["sealed"] = True
    if saved_completed is not None:
        data["completed_at"] = saved_completed
    if saved_status is not None:
        data["status"] = saved_status

# Summarize per-seat liveness records when <run_dir>/seats/*.json exist (#12524).
seats_dir = os.path.join(run_dir, "seats")
if os.path.isdir(seats_dir) and not os.path.islink(seats_dir):
    total = 0
    active = 0
    completed = 0
    recovered = 0
    escalated = 0
    degraded = 0
    for name in sorted(os.listdir(seats_dir)):
        if not name.endswith(".json"):
            continue
        sp = os.path.join(seats_dir, name)
        if os.path.islink(sp):
            continue
        try:
            with open(sp) as sf:
                srec = json.load(sf)
            if not isinstance(srec, dict):
                continue
            total += 1
            st = srec.get("status", "running")
            if st == "running":
                active += 1
            elif st == "completed":
                completed += 1
            elif st == "recovered":
                recovered += 1
            elif st == "escalated":
                escalated += 1
            if srec.get("reviewed_coverage") == "degraded":
                degraded += 1
        except Exception:
            continue
    data["seats_summary"] = {
        "total": total,
        "active": active,
        "completed": completed,
        "recovered": recovered,
        "escalated": escalated,
    }
    if (escalated > 0 or degraded > 0) and not rcov and data.get("reviewed_coverage") in (None, "", "full"):
        data["reviewed_coverage"] = "degraded"

tmp = f"{health}.{os.getpid()}.tmp"
try:
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "w") as handle:
        json.dump(data, handle, indent=2)
        handle.write("\n")
    os.replace(tmp, health)
except OSError:
    if os.path.exists(tmp):
        try:
            os.remove(tmp)
        except OSError:
            pass
    sys.exit(2)
PY

exit 0
