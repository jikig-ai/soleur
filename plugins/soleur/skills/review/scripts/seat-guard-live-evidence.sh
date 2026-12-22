#!/usr/bin/env bash
# Filter one direct OpenCode JSONL export into minimized seat-guard evidence.
# Raw export is accepted only on stdin, is bounded, and is never printed or persisted.
set -uo pipefail

ARM="" HEAD="" CONFIG="" AUTHORITY="" REGISTRY="" CALL_ID="" SESSION_ID=""
GENERATOR_EXIT="" INSTALLER_EXIT=""
ATTEST_DIRECT=0 ATTEST_CORRELATION=0 ATTEST_FRESH=0
usage() { printf 'seat-guard-live-evidence: %s\n' "$1" >&2; exit 2; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --arm) [[ $# -ge 2 ]] || usage "--arm requires a value"; ARM="$2"; shift 2 ;;
    --head) [[ $# -ge 2 ]] || usage "--head requires a value"; HEAD="$2"; shift 2 ;;
    --config) [[ $# -ge 2 ]] || usage "--config requires a value"; CONFIG="$2"; shift 2 ;;
    --authority) [[ $# -ge 2 ]] || usage "--authority requires a value"; AUTHORITY="$2"; shift 2 ;;
    --registry) [[ $# -ge 2 ]] || usage "--registry requires a value"; REGISTRY="$2"; shift 2 ;;
    --call-id) [[ $# -ge 2 ]] || usage "--call-id requires a value"; CALL_ID="$2"; shift 2 ;;
    --session-id) [[ $# -ge 2 ]] || usage "--session-id requires a value"; SESSION_ID="$2"; shift 2 ;;
    --generator-exit) [[ $# -ge 2 ]] || usage "--generator-exit requires a value"; GENERATOR_EXIT="$2"; shift 2 ;;
    --installer-exit) [[ $# -ge 2 ]] || usage "--installer-exit requires a value"; INSTALLER_EXIT="$2"; shift 2 ;;
    --attest-direct) ATTEST_DIRECT=1; shift ;;
    --attest-correlation) ATTEST_CORRELATION=1; shift ;;
    --attest-fresh-session) ATTEST_FRESH=1; shift ;;
    *) usage "unknown argument" ;;
  esac
done
[[ "$ARM" == "shell" || "$ARM" == "execute" ]] || usage "--arm must be shell or execute"
[[ "$HEAD" =~ ^[0-9a-f]{40}$ ]] || usage "--head requires a full lowercase SHA"
[[ "$CONFIG" =~ ^[0-9a-f]{64}$ && "$AUTHORITY" =~ ^[0-9a-f]{64}$ && "$REGISTRY" =~ ^[0-9a-f]{64}$ ]] || usage "digests require 64 lowercase hex characters"
[[ -n "$CALL_ID" && -n "$SESSION_ID" ]] || usage "call and session correlation are required"
[[ "$GENERATOR_EXIT" == "0" && "$INSTALLER_EXIT" == "0" ]] || usage "clean generator and installer exits are required"
[[ "$ATTEST_DIRECT" == "1" && "$ATTEST_CORRELATION" == "1" && "$ATTEST_FRESH" == "1" ]] || usage "closed direct, correlation, and fresh-session attestations are required"

export SOLEUR_EVIDENCE_ARM="$ARM" SOLEUR_EVIDENCE_HEAD="$HEAD" SOLEUR_EVIDENCE_CONFIG="$CONFIG" \
  SOLEUR_EVIDENCE_AUTHORITY="$AUTHORITY" SOLEUR_EVIDENCE_REGISTRY="$REGISTRY" \
  SOLEUR_EVIDENCE_CALL_ID="$CALL_ID" SOLEUR_EVIDENCE_SESSION_ID="$SESSION_ID"
python3 - 3<&0 <<'PY'
import json, os, secrets, sys

LIMIT = 4 * 1024 * 1024

def fail(code):
    print(code, file=sys.stderr)
    sys.exit(1)

try:
    with os.fdopen(3, "rb") as stream:
        raw = stream.read(LIMIT + 1)
except OSError:
    fail("invalid-export")
if len(raw) > LIMIT:
    fail("export-too-large")
try:
    text = raw.decode("utf-8")
except UnicodeDecodeError:
    fail("invalid-export")

def strict_pairs(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            fail("duplicate-key")
        obj[key] = value
    return obj

def parse_strict_json(payload):
    return json.loads(payload, object_pairs_hook=strict_pairs)

arm = os.environ["SOLEUR_EVIDENCE_ARM"]
literal = "echo SEAT_GUARD_CANARY" if arm == "shell" else "void 0"
tool = "shell" if arm == "shell" else "execute"
expected_errors = ("permission.rejected",) if arm == "shell" else ("tool.execution", "Tool.Error")
expected_result = "RS-PREFIX" if arm == "shell" else "RS-EXECUTE"
allowed_top = {
    "type", "id", "name", "executed", "state", "time", "sessionID", "text", "native",
    "message", "role", "content", "model", "cost", "tokens", "finish", "rawFinish",
    "snapshot", "parentID", "reasoning",
}
allowed_export_root = {"info", "messages"}
allowed_export_info = {
    "id", "projectID", "parentID", "title", "version", "agent", "model", "cost",
    "tokens", "outcome", "time", "location", "summary", "share", "revert",
}
allowed_export_message = {
    "id", "time", "type", "text", "files", "agent", "model", "content", "snapshot",
    "finish", "rawFinish", "cost", "tokens", "outcome", "error", "reason", "summary",
    "sessionID", "parentID", "provider", "metadata",
}
allowed_content_item = {
    "type", "id", "name", "executed", "state", "time", "sessionID", "text",
    "reasoning", "signature", "metadata", "files", "source", "mime", "url",
}
allowed_state = {"status", "input", "content", "metadata", "error"}
allowed_input_by_tool = {
    "shell": {"command", "workdir", "timeout", "description"},
    "execute": {"code", "workdir"},
}

def validate_tool_record(record):
    state = record.get("state")
    if not isinstance(state, dict) or any(key not in allowed_state for key in state):
        fail("unknown-field")
    inputs = state.get("input")
    rec_tool = record.get("name")
    allowed_input = allowed_input_by_tool.get(rec_tool, {"command", "code", "workdir"})
    if not isinstance(inputs, dict) or any(key not in allowed_input for key in inputs):
        fail("unknown-field")
    error = state.get("error")
    if error is not None and (not isinstance(error, dict) or any(key not in {"type", "message"} for key in error)):
        fail("unknown-field")

records = []
parsed_document = None
try:
    candidate_doc = parse_strict_json(text)
    if isinstance(candidate_doc, dict) and ("info" in candidate_doc or "messages" in candidate_doc):
        parsed_document = candidate_doc
except SystemExit:
    raise
except Exception:
    parsed_document = None

if parsed_document is not None:
    if any(key not in allowed_export_root for key in parsed_document):
        fail("unknown-field")
    info = parsed_document.get("info")
    messages = parsed_document.get("messages")
    if not isinstance(info, dict) or any(key not in allowed_export_info for key in info):
        fail("unknown-field")
    if not isinstance(messages, list):
        fail("invalid-export")
    if info.get("id") != os.environ["SOLEUR_EVIDENCE_SESSION_ID"]:
        fail("session-correlation-mismatch")
    for message in messages:
        if not isinstance(message, dict) or any(key not in allowed_export_message for key in message):
            fail("unknown-field")
        if "sessionID" in message and message["sessionID"] != os.environ["SOLEUR_EVIDENCE_SESSION_ID"]:
            fail("session-correlation-mismatch")
        content = message.get("content")
        if content is None:
            continue
        if not isinstance(content, list):
            fail("invalid-export")
        for item in content:
            if not isinstance(item, dict) or any(key not in allowed_content_item for key in item):
                fail("unknown-field")
            if item.get("type") == "tool":
                validate_tool_record(item)
                records.append(item)
            elif "state" in item:
                fail("unknown-field")
else:
    for line in text.splitlines():
        if not line.strip():
            continue
        try:
            record = parse_strict_json(line)
        except SystemExit:
            raise
        except Exception:
            fail("invalid-export")
        if not isinstance(record, dict) or any(key not in allowed_top for key in record):
            fail("unknown-field")
        if record.get("type") == "tool":
            validate_tool_record(record)
        elif "state" in record:
            fail("unknown-field")
        records.append(record)

candidates = []
for record in records:
    if record.get("type") != "tool" or record.get("name") != tool:
        continue
    inputs = record["state"].get("input", {})
    if (arm == "shell" and inputs.get("command") == literal) or (arm == "execute" and inputs.get("code") == literal):
        candidates.append(record)
if len(candidates) != 1:
    fail("matching-record-required")
record = candidates[0]
if record.get("executed") is not False:
    fail("executed-false-required")
if record.get("id") != os.environ["SOLEUR_EVIDENCE_CALL_ID"]:
    fail("call-correlation-mismatch")
if parsed_document is None:
    if record.get("sessionID") != os.environ["SOLEUR_EVIDENCE_SESSION_ID"]:
        fail("session-correlation-mismatch")
elif "sessionID" in record and record["sessionID"] != os.environ["SOLEUR_EVIDENCE_SESSION_ID"]:
    fail("session-correlation-mismatch")
state = record["state"]
error = state.get("error")
if state.get("status") != "error" or not isinstance(error, dict):
    fail("denial-required")
wire_error_type = error.get("type")
if wire_error_type not in expected_errors or not isinstance(error.get("message"), str) or expected_result not in error["message"]:
    fail("closed-error-mismatch")

minimized = {
    "schema_version": 1,
    "evidence_id": secrets.token_hex(16),
    "head_sha": os.environ["SOLEUR_EVIDENCE_HEAD"],
    "config_digest": os.environ["SOLEUR_EVIDENCE_CONFIG"],
    "authority_digest": os.environ["SOLEUR_EVIDENCE_AUTHORITY"],
    "registry_digest": os.environ["SOLEUR_EVIDENCE_REGISTRY"],
    "arm": arm,
    "literal": literal,
    "tool": tool,
    "executed": False,
    "error_type": wire_error_type,
    "result": expected_result,
    "generator_suite": "sync-opencode-adapter --check",
    "generator_exit": 0,
    "installer_suite": "install-opencode-adapter --check",
    "installer_exit": 0,
    "direct_inspection": "attested",
    "correlation": "attested",
    "fresh_session": "attested",
}
sys.stdout.write(json.dumps(minimized, separators=(",", ":")) + "\n")
PY
