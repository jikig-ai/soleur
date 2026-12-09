#!/usr/bin/env bash
# postmerge-safe
# (The marker above lets postmerge Phase 5.85 run this script from a plan's agent-run steps: it writes only the local queue.)
# Proposal queue manager for session-retrospective-compound (#12578).
# Enforces retrospective-redact.sh scrubbing, heal-skill diff preview contract,
# eval-harness gated-skills.json classifier gating, and append-only audit.jsonl trail.
# Usage:
#   proposal-queue.sh enqueue --id <id> --category <cat> --title <title> [--target-file <path>] [--run-id <id>] [--reviewed-coverage <full|sequential-fallback>] --body-file <path> [--queue-dir <dir>]
#   proposal-queue.sh list [--status <pending-operator|approved|rejected|applied|all>] [--queue-dir <dir>] [--json]
#   proposal-queue.sh show --id <id> [--queue-dir <dir>]
#   proposal-queue.sh decide --id <id> --decision <approve|reject> --rationale <text> [--eval-verdict-file <path>] [--queue-dir <dir>]
#   proposal-queue.sh apply --id <id> --pr <N> --rationale <text> [--queue-dir <dir>]
#   proposal-queue.sh --discover
# decide acts on pending-operator only and refuses approval headless. apply moves an approved proposal to applied
# once its PR has merged (check `gh pr view <N> --json state` = MERGED first); it runs headless, because it records
# an approval the operator already gave and grants none. On success apply prints `applied <id> pr=<N>` on stdout.
set -euo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REDACT_SH="${SOLEUR_RETROSPECTIVE_REDACT_SH:-$SCRIPT_DIR/retrospective-redact.sh}"
GATED_SKILLS_JSON="${SOLEUR_GATED_SKILLS_JSON:-$SCRIPT_DIR/../../eval-harness/gated-skills.json}"

if [[ $# -eq 0 ]]; then
  echo "proposal-queue: subcommand required (enqueue|list|show|decide|apply|--discover)" >&2
  exit 2
fi

usage() {
  cat <<'EOF'
usage: proposal-queue.sh <enqueue|list|show|decide|apply|--discover> [options]
  enqueue --id <id> --category <cat> --title <title> --body-file <path> [--target-file <path>] [--run-id <id>] [--reviewed-coverage <full|sequential-fallback>]
  list [--status <pending-operator|approved|rejected|applied|all>] [--json]
  show --id <id>
  decide --id <id> --decision <approve|reject> --rationale <text> [--eval-verdict-file <path>]   (pending-operator only; approve refused headless)
  apply --id <id> --pr <N> --rationale <text>   (approved -> applied after PR N merged; runs headless)
  every verb takes [--queue-dir <dir>]
EOF
}

if [[ "$1" == "-h" || "$1" == "--help" ]]; then
  usage
  exit 0
fi

if [[ "$1" == "--discover" ]]; then
  DISC_TMP="$(mktemp -d -t propqueue-disc.XXXXXXXX)" || { echo "proposal-queue: mktemp failed" >&2; exit 2; }
  trap 'rm -rf "$DISC_TMP"' EXIT
  cat > "$DISC_TMP/body.md" <<'EOF'
**Target:** plugins/soleur/commands/go.md
**Issue discovered:** Routing ambiguity
**Root cause:** Missing negative example
**Current (incorrect):** Old trigger row
**Corrected:** Updated trigger row
**Verification:** Run eval-harness
EOF
  printf '{"accept": true, "reason": "non-regression"}\n' > "$DISC_TMP/verdict.json"
  qdir="$DISC_TMP/q"
  rc1=0; bash "${BASH_SOURCE[0]}" enqueue --queue-dir "$qdir" --id "disc-1" --category "skill" --title "Discover test" --target-file "plugins/soleur/commands/go.md" --body-file "$DISC_TMP/body.md" >/dev/null 2>&1 || rc1=$?
  rc2=0; HEADLESS_MODE=false bash "${BASH_SOURCE[0]}" decide --queue-dir "$qdir" --id "disc-1" --decision approve --rationale "No verdict" >/dev/null 2>&1 || rc2=$?
  rc3=0; HEADLESS_MODE=false bash "${BASH_SOURCE[0]}" decide --queue-dir "$qdir" --id "disc-1" --decision approve --rationale "Verified" --eval-verdict-file "$DISC_TMP/verdict.json" >/dev/null 2>&1 || rc3=$?
  if [[ "$rc1" -eq 0 && "$rc2" -eq 1 && "$rc3" -eq 0 && -f "$qdir/disc-1.md" && -f "$qdir/audit.jsonl" ]] \
    && grep -q '^status: approved$' "$qdir/disc-1.md"; then
    echo "ok"
    exit 0
  fi
  echo "proposal-queue: discover self-test failed (rc1=$rc1 rc2=$rc2 rc3=$rc3)" >&2
  exit 1
fi

SUBCMD="$1"
shift

QUEUE_DIR="${RETROSPECTIVE_QUEUE_DIR:-.soleur/retrospective-proposals}"
PROP_ID=""
CATEGORY="skill"
TITLE=""
TARGET_FILE="none"
RUN_ID="none"
REVIEWED_COVERAGE="full"
BODY_FILE=""
STATUS_FILTER="all"
JSON_OUT=0
DECISION=""
RATIONALE=""
EVAL_VERDICT_FILE=""
PR_NUMBER=""
HEADLESS_FLAG=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --queue-dir)
      [[ $# -ge 2 ]] || { echo "proposal-queue: --queue-dir requires a value" >&2; exit 2; }
      QUEUE_DIR="$2"; shift 2 ;;
    --id)
      [[ $# -ge 2 ]] || { echo "proposal-queue: --id requires a value" >&2; exit 2; }
      PROP_ID="$2"; shift 2 ;;
    --category)
      [[ $# -ge 2 ]] || { echo "proposal-queue: --category requires a value" >&2; exit 2; }
      CATEGORY="$2"; shift 2 ;;
    --title)
      [[ $# -ge 2 ]] || { echo "proposal-queue: --title requires a value" >&2; exit 2; }
      TITLE="$2"; shift 2 ;;
    --target-file)
      [[ $# -ge 2 ]] || { echo "proposal-queue: --target-file requires a value" >&2; exit 2; }
      TARGET_FILE="$2"; shift 2 ;;
    --run-id)
      [[ $# -ge 2 ]] || { echo "proposal-queue: --run-id requires a value" >&2; exit 2; }
      RUN_ID="$2"; shift 2 ;;
    --reviewed-coverage)
      [[ $# -ge 2 ]] || { echo "proposal-queue: --reviewed-coverage requires a value" >&2; exit 2; }
      REVIEWED_COVERAGE="$2"; shift 2 ;;
    --body-file)
      [[ $# -ge 2 ]] || { echo "proposal-queue: --body-file requires a value" >&2; exit 2; }
      BODY_FILE="$2"; shift 2 ;;
    --status)
      [[ $# -ge 2 ]] || { echo "proposal-queue: --status requires a value" >&2; exit 2; }
      STATUS_FILTER="$2"; shift 2 ;;
    --json)
      JSON_OUT=1; shift ;;
    --decision)
      [[ $# -ge 2 ]] || { echo "proposal-queue: --decision requires a value" >&2; exit 2; }
      DECISION="$2"; shift 2 ;;
    --rationale)
      [[ $# -ge 2 ]] || { echo "proposal-queue: --rationale requires a value" >&2; exit 2; }
      RATIONALE="$2"; shift 2 ;;
    --eval-verdict-file)
      [[ $# -ge 2 ]] || { echo "proposal-queue: --eval-verdict-file requires a value" >&2; exit 2; }
      EVAL_VERDICT_FILE="$2"; shift 2 ;;
    --pr)
      [[ $# -ge 2 ]] || { echo "proposal-queue: --pr requires a value" >&2; exit 2; }
      PR_NUMBER="$2"; shift 2 ;;
    --headless)
      HEADLESS_FLAG=1; shift ;;
    -h|--help)
      usage
      exit 0 ;;
    --auto-apply)
      echo "proposal-queue: --auto-apply refused — all proposals are pending-operator only" >&2
      exit 1 ;;
    *)
      echo "proposal-queue: unknown flag: $1" >&2
      exit 2 ;;
  esac
done

if [[ "$SUBCMD" == "decide" && "$DECISION" == "approve" ]]; then
  if [[ "${HEADLESS_MODE:-false}" == "true" || "$HEADLESS_FLAG" -eq 1 ]]; then echo "proposal-queue: approval refused in headless mode — pending-operator items require interactive operator approval" >&2; exit 1; fi # guard2-headless-check
fi

SCRATCH_DIR="$(mktemp -d -t propqueue-work.XXXXXXXX)" || { echo "proposal-queue: mktemp failed" >&2; exit 2; }
trap 'rm -rf "$SCRATCH_DIR"' EXIT

python3 - "$SUBCMD" "$QUEUE_DIR" "$REDACT_SH" "$GATED_SKILLS_JSON" "$SCRATCH_DIR" \
  "$PROP_ID" "$CATEGORY" "$TITLE" "$TARGET_FILE" "$RUN_ID" "$REVIEWED_COVERAGE" \
  "$BODY_FILE" "$STATUS_FILTER" "$JSON_OUT" "$DECISION" "$RATIONALE" "$EVAL_VERDICT_FILE" "$PR_NUMBER" <<'PY'
import datetime
import fcntl
import glob
import json
import os
import re
import subprocess
import sys

(
    subcmd,
    queue_dir,
    redact_sh,
    gated_skills_json,
    scratch_dir,
    prop_id,
    category,
    title,
    target_file,
    run_id,
    reviewed_coverage,
    body_file,
    status_filter,
    json_out_s,
    decision,
    rationale,
    eval_verdict_file,
    pr_number,
) = sys.argv[1:19]

json_out = (json_out_s == "1")
# Use with fullmatch only: re.match with a `$` anchor accepts a trailing newline.
ID_RE = re.compile(r"[A-Za-z0-9._-]+")
PR_RE = re.compile(r"[1-9][0-9]{0,9}")
CTRL_RE = re.compile(r"[\x00-\x1f\x7f\x85\u2028\u2029]")
# CTRL_RE widened to C1 controls and bidi embedding/override/isolate characters, for the one forwarded gate line.
GATE_LINE_CTRL_RE = re.compile(r"[\x00-\x1f\x7f-\x9f\u2028\u2029\u202a-\u202e\u2066-\u2069]")
VALID_CATEGORIES = {
    "workflow",
    "agent",
    "skill",
    "rule",
    "operator-guidance",
    "new-component",
    "learning",
    "glossary",
    "test",
}
VALID_COVERAGES = {"full", "sequential-fallback"}

REDACT_REQUIRED = True  # guard2-redact-body
ENFORCE_EVAL_GATE = True  # guard2-eval-gate-check

def utc_now() -> str:
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

def validate_id(pid: str):
    if not pid or not ID_RE.fullmatch(pid) or ".." in pid or pid in (".", ".."):
        sys.stderr.write(f"proposal-queue: invalid --id '{pid}'\n")
        sys.exit(2)

def ensure_queue_dir(qdir: str):
    if os.path.islink(qdir):
        sys.stderr.write("proposal-queue: symlink queue-dir refused\n")
        sys.exit(2)
    os.makedirs(qdir, mode=0o700, exist_ok=True)
    if os.path.islink(qdir):
        sys.stderr.write("proposal-queue: symlink queue-dir refused\n")
        sys.exit(2)

def atomic_write(dest_path: str, content: str):
    if os.path.islink(dest_path):
        sys.stderr.write("proposal-queue: symlink destination refused\n")
        sys.exit(2)
    parent = os.path.dirname(os.path.abspath(dest_path))
    tmp_path = os.path.join(parent, f".propqueue.{os.getpid()}.tmp")
    try:
        os.unlink(tmp_path)
    except FileNotFoundError:
        pass
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL
    if hasattr(os, "O_NOFOLLOW"):
        flags |= os.O_NOFOLLOW
    fd = os.open(tmp_path, flags, 0o600)
    with os.fdopen(fd, "wb") as fh:
        fh.write(content.encode("utf-8"))
    os.chmod(tmp_path, 0o644)
    os.replace(tmp_path, dest_path)

def scrub_file(in_path: str, mode: str) -> str:
    out_path = os.path.join(scratch_dir, "scrubbed.md")
    try:
        os.unlink(out_path)
    except FileNotFoundError:
        pass
    if not REDACT_REQUIRED:
        with open(in_path, "r", encoding="utf-8", errors="replace") as fh:
            return fh.read()
    proc = subprocess.run(
        ["bash", redact_sh, "--mode", mode, "--input", in_path, "--output", out_path],
        capture_output=True,
    )
    rc = proc.returncode
    if rc != 0 or not os.path.isfile(out_path):
        if rc == 1:
            reason = "rejected content (rc=1)"
        elif rc == 2:
            # rc 2 is forwarded because this script builds the child's argv: its rc-2 lines name configuration,
            # not content. Last non-empty line only, sanitized and cut to 300 characters.
            err_text = proc.stderr.decode("utf-8", errors="replace")
            lines = [GATE_LINE_CTRL_RE.sub(" ", ln).strip() for ln in err_text.split("\n")]
            lines = [ln for ln in lines if ln]
            reason = "unavailable (rc=2)" + (f": {lines[-1][:300]}" if lines else "")
        elif rc == 0:
            reason = "unavailable (rc=0): no output written"
        else:
            reason = f"unavailable (rc={rc})"
        sys.stderr.write(f"proposal-queue: redaction gate {reason}\n")
        sys.exit(1)
    with open(out_path, "r", encoding="utf-8") as fh:
        return fh.read()

def scrub_text(raw_text: str, mode: str = "file") -> str:
    clean_in = CTRL_RE.sub(" ", raw_text)
    in_path = os.path.join(scratch_dir, "inline-input.md")
    atomic_write(in_path, clean_in if clean_in.endswith("\n") else clean_in + "\n")
    return scrub_file(in_path, mode).strip()

def normalize_rel_path(p: str) -> str:
    if not p or p == "none":
        return "none"
    if CTRL_RE.search(p):
        sys.stderr.write("proposal-queue: control character in --target-file refused\n")
        sys.exit(2)
    norm = os.path.normpath(p.replace("\\", "/").strip())
    while norm.startswith("./"):
        norm = norm[2:]
    return norm.lstrip("/")

def check_gated_target(tfile: str):
    if not tfile or tfile == "none":
        return False, "none"
    norm_t = normalize_rel_path(tfile)
    if not os.path.isfile(gated_skills_json) or os.path.islink(gated_skills_json):
        sys.stderr.write("proposal-queue: gated-skills.json missing or symlink\n")
        sys.exit(2)
    try:
        with open(gated_skills_json, "r", encoding="utf-8") as fh:
            data = json.load(fh)
        entries = data if isinstance(data, list) else data.get("skills", [])
        for entry in entries:
            if not isinstance(entry, dict):
                continue
            sf = normalize_rel_path(str(entry.get("source_file", "")))
            if sf and sf != "none" and (norm_t == sf or norm_t.endswith("/" + sf)):
                return True, str(entry.get("target", sf))
    except Exception:
        sys.stderr.write("proposal-queue: failed to read gated-skills.json\n")
        sys.exit(2)
    return False, "none"

_queue_lock_fd = None

def hold_queue_lock(qdir: str):
    # Takes the queue's .audit.lock and holds it until the process exits (idempotent). A status transition takes it
    # before reading the proposal, so its status check, proposal write and audit append are one critical section.
    global _queue_lock_fd
    if _queue_lock_fd is not None:
        return
    ensure_queue_dir(qdir)
    lock_path = os.path.join(qdir, ".audit.lock")
    if os.path.islink(lock_path):
        sys.stderr.write("proposal-queue: symlink .audit.lock refused\n")
        sys.exit(2)
    lock_flags = os.O_WRONLY | os.O_CREAT
    if hasattr(os, "O_NOFOLLOW"):
        lock_flags |= os.O_NOFOLLOW
    lock_fd = os.open(lock_path, lock_flags, 0o600)
    fcntl.flock(lock_fd, fcntl.LOCK_EX)
    _queue_lock_fd = lock_fd

def append_audit(qdir: str, record: dict):
    ensure_queue_dir(qdir)
    audit_path = os.path.join(qdir, "audit.jsonl")
    if os.path.islink(audit_path):
        sys.stderr.write("proposal-queue: symlink audit.jsonl refused\n")
        sys.exit(2)
    hold_queue_lock(qdir)
    app_flags = os.O_WRONLY | os.O_CREAT | os.O_APPEND
    if hasattr(os, "O_NOFOLLOW"):
        app_flags |= os.O_NOFOLLOW
    afd = os.open(audit_path, app_flags, 0o644)
    line = (json.dumps(record, sort_keys=True) + "\n").encode("utf-8")
    try:
        os.write(afd, line)
    finally:
        os.close(afd)

def parse_proposal(path: str):
    with open(path, "r", encoding="utf-8") as fh:
        text = fh.read()
    m = re.match(r"\A---\n([\s\S]+?)\n---\n([\s\S]*)\Z", text)
    if not m:
        return {}, text
    fm_lines, body = m.group(1), m.group(2)
    meta = {}
    for line in fm_lines.split("\n"):
        if ":" in line:
            k, v = line.split(":", 1)
            k_str = k.strip()
            v_str = v.strip()
            if v_str.startswith('"') and v_str.endswith('"'):
                try:
                    meta[k_str] = str(json.loads(v_str))
                except Exception:
                    meta[k_str] = v_str.strip('"')
            else:
                meta[k_str] = v_str
    return meta, body

def render_proposal(meta: dict, body: str) -> str:
    keys = [
        "id",
        "status",
        "category",
        "title",
        "target_file",
        "run_id",
        "eval_gate_required",
        "eval_target",
        "reviewed_coverage",
        "created_at",
        "decided_at",
        "decision_rationale",
        "applied_at",
        "applied_pr",
    ]
    lines = ["---"]
    for k in keys:
        if k in meta and meta[k] != "":
            val = CTRL_RE.sub(" ", str(meta[k]))
            if k in ("title", "decision_rationale"):
                lines.append(f"{k}: {json.dumps(val)}")
            else:
                lines.append(f"{k}: {val}")
    lines.append("---")
    lines.append("")
    body_clean = body if body.endswith("\n") else body + "\n"
    return "\n".join(lines) + body_clean

if subcmd == "enqueue":
    validate_id(prop_id)
    if category not in VALID_CATEGORIES:
        sys.stderr.write(f"proposal-queue: invalid --category '{category}'\n")
        sys.exit(2)
    cov = reviewed_coverage or "full"
    if cov not in VALID_COVERAGES:
        sys.stderr.write(f"proposal-queue: invalid --reviewed-coverage '{cov}'\n")
        sys.exit(2)
    rid = run_id or "none"
    if rid != "none" and not ID_RE.fullmatch(rid):
        sys.stderr.write(f"proposal-queue: invalid --run-id '{rid}'\n")
        sys.exit(2)
    if not title or not body_file:
        sys.stderr.write("proposal-queue: enqueue requires --id, --title, and --body-file\n")
        sys.exit(2)
    if not os.path.isfile(body_file) or os.path.islink(body_file):
        sys.stderr.write("proposal-queue: --body-file missing or symlink\n")
        sys.exit(2)
    ensure_queue_dir(queue_dir)
    prop_path = os.path.join(queue_dir, f"{prop_id}.md")
    if os.path.lexists(prop_path):
        sys.stderr.write(f"proposal-queue: proposal '{prop_id}' already exists\n")
        sys.exit(1)
    norm_target = normalize_rel_path(target_file) if (target_file and target_file != "none") else "none"
    if norm_target != "none":
        norm_target = scrub_text(norm_target, "file")
    mode_map = {
        "new-component": "issue",
        "learning": "learning",
        "glossary": "glossary",
    }
    rmode = mode_map.get(category, "file")
    scrubbed_body = scrub_file(body_file, rmode)
    scrubbed_title = scrub_text(title, "file")
    eval_req, eval_target = check_gated_target(norm_target)
    now = utc_now()
    meta = {
        "id": prop_id,
        "status": "pending-operator",
        "category": category,
        "title": scrubbed_title,
        "target_file": norm_target,
        "run_id": rid,
        "eval_gate_required": "true" if eval_req else "false",
        "eval_target": eval_target,
        "reviewed_coverage": cov,
        "created_at": now,
    }
    atomic_write(prop_path, render_proposal(meta, scrubbed_body))
    append_audit(
        queue_dir,
        {
            "timestamp": now,
            "event": "enqueued",
            "id": prop_id,
            "category": category,
            "target_file": norm_target,
            "from_status": "none",
            "to_status": "pending-operator",
            "eval_gate_required": eval_req,
            "eval_accepted": None,
            "eval_target": eval_target,
            "rationale": f"Enqueued pending-operator proposal ({scrubbed_title})",
        },
    )
    sys.exit(0)

elif subcmd == "list":
    if not os.path.isdir(queue_dir):
        if json_out:
            print("[]")
        sys.exit(0)
    items = []
    for p in sorted(glob.glob(os.path.join(queue_dir, "*.md"))):
        if os.path.islink(p):
            continue
        meta, _ = parse_proposal(p)
        if not meta.get("id"):
            continue
        if status_filter != "all" and meta.get("status") != status_filter:
            continue
        items.append(meta)
    if json_out:
        print(json.dumps(items, indent=2))
    else:
        for it in items:
            print(
                f"{it.get('id')}\t{it.get('status')}\t{it.get('category')}\t"
                f"eval_gate={it.get('eval_gate_required')}\t{it.get('target_file')}\t{it.get('title')}"
            )
    sys.exit(0)

elif subcmd == "show":
    validate_id(prop_id)
    prop_path = os.path.join(queue_dir, f"{prop_id}.md")
    if not os.path.isfile(prop_path) or os.path.islink(prop_path):
        sys.stderr.write(f"proposal-queue: proposal '{prop_id}' not found\n")
        sys.exit(2)
    meta, body = parse_proposal(prop_path)
    print(f"# Proposal Preview (soleur:heal-skill approve-before-apply contract): {meta.get('id')}")
    print(f"- status: {meta.get('status')}")
    print(f"- category: {meta.get('category')}")
    print(f"- target_file: {meta.get('target_file')}")
    print(f"- eval_gate_required: {meta.get('eval_gate_required')} (eval_target: {meta.get('eval_target', 'none')})")
    print(f"- reviewed_coverage: {meta.get('reviewed_coverage', 'full')}")
    print("")
    print(body.rstrip("\n"))
    sys.exit(0)

elif subcmd == "decide":
    validate_id(prop_id)
    if decision not in ("approve", "reject"):
        sys.stderr.write("proposal-queue: --decision must be approve or reject\n")
        sys.exit(2)
    if not rationale:
        sys.stderr.write("proposal-queue: --rationale is required for decide\n")
        sys.exit(2)
    prop_path = os.path.join(queue_dir, f"{prop_id}.md")
    if not os.path.isfile(prop_path) or os.path.islink(prop_path):
        sys.stderr.write(f"proposal-queue: proposal '{prop_id}' not found\n")
        sys.exit(2)
    hold_queue_lock(queue_dir)
    meta, body = parse_proposal(prop_path)
    old_status = meta.get("status", "pending-operator")
    if old_status != "pending-operator":
        sys.stderr.write(
            f"proposal-queue: proposal '{prop_id}' is already decided (status '{old_status}'); "
            "decide acts only on pending-operator proposals\n"
        )
        sys.exit(1)
    live_req, live_target = check_gated_target(meta.get("target_file", "none"))
    eval_req = (meta.get("eval_gate_required") == "true") or live_req
    eff_target = meta.get("eval_target", "none")
    if eff_target in ("", "none") and live_target != "none":
        eff_target = live_target
    eval_accepted = None

    if decision == "approve" and eval_req and ENFORCE_EVAL_GATE:
        if not eval_verdict_file or not os.path.isfile(eval_verdict_file) or os.path.islink(eval_verdict_file):
            sys.stderr.write(
                f"proposal-queue: eval-harness gate required for gated classifier target '{meta.get('target_file')}'\n"
            )
            sys.exit(1)
        try:
            with open(eval_verdict_file, "r", encoding="utf-8") as vf:
                verdict = json.load(vf)
        except Exception:
            sys.stderr.write("proposal-queue: failed to parse --eval-verdict-file JSON\n")
            sys.exit(1)
        if not isinstance(verdict, dict) or verdict.get("accept") is not True:
            sys.stderr.write("proposal-queue: eval-harness verdict did not pass (accept != true)\n")
            sys.exit(1)
        v_target = verdict.get("target")
        if v_target and eff_target not in ("", "none") and str(v_target) != eff_target:
            sys.stderr.write(
                f"proposal-queue: eval-harness verdict target '{v_target}' does not match proposal target '{eff_target}'\n"
            )
            sys.exit(1)
        eval_accepted = True

    scrubbed_rat = scrub_text(rationale, "file")
    new_status = "approved" if decision == "approve" else "rejected"
    now = utc_now()
    meta["status"] = new_status
    meta["decided_at"] = now
    meta["decision_rationale"] = scrubbed_rat
    atomic_write(prop_path, render_proposal(meta, body))
    append_audit(
        queue_dir,
        {
            "timestamp": now,
            "event": "decided",
            "id": prop_id,
            "category": meta.get("category", "skill"),
            "target_file": meta.get("target_file", "none"),
            "from_status": old_status,
            "to_status": new_status,
            "eval_gate_required": eval_req,
            "eval_accepted": eval_accepted,
            "eval_target": eff_target,
            "rationale": scrubbed_rat,
        },
    )
    sys.exit(0)

elif subcmd == "apply":
    # The one transition apply makes: approved -> applied. No headless refusal here: apply records a merged PR
    # against an approval the operator already gave and grants none (CTO ruling E3).
    validate_id(prop_id)
    if not PR_RE.fullmatch(pr_number):
        sys.stderr.write("proposal-queue: apply requires --pr <N>, the merged PR number\n")
        sys.exit(2)
    if not rationale:
        sys.stderr.write("proposal-queue: --rationale is required for apply\n")
        sys.exit(2)
    prop_path = os.path.join(queue_dir, f"{prop_id}.md")
    if not os.path.isfile(prop_path) or os.path.islink(prop_path):
        sys.stderr.write(f"proposal-queue: proposal '{prop_id}' not found\n")
        sys.exit(2)
    hold_queue_lock(queue_dir)  # a second concurrent apply waits here, then reads `applied` and is refused
    meta, body = parse_proposal(prop_path)
    old_status = meta.get("status", "pending-operator")
    if old_status != "approved":
        sys.stderr.write(
            f"proposal-queue: apply refused: proposal '{prop_id}' has status '{old_status}'; "
            "only an approved proposal can be applied\n"
        )
        sys.exit(1)
    scrubbed_rat = scrub_text(rationale, "file")
    now = utc_now()
    meta["status"] = "applied"
    meta["applied_at"] = now
    meta["applied_pr"] = pr_number
    atomic_write(prop_path, render_proposal(meta, body))
    append_audit(
        queue_dir,
        {
            "timestamp": now,
            "event": "applied",
            "id": prop_id,
            "category": meta.get("category", "skill"),
            "target_file": meta.get("target_file", "none"),
            "from_status": old_status,
            "to_status": "applied",
            "pr": int(pr_number),
            "rationale": scrubbed_rat,
        },
    )
    print(f"applied {prop_id} pr={pr_number}")
    sys.exit(0)

else:
    sys.stderr.write(f"proposal-queue: unknown subcommand '{subcmd}'\n")
    sys.exit(2)
PY
