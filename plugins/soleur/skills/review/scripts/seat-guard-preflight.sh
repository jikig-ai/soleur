#!/usr/bin/env bash
# seat-guard-preflight.sh — does the session's LOADED plugin root register the ADR-339 review-seat guard?
#
# Usage: seat-guard-preflight.sh --loaded-root <path> [--authority-root <path> | --expected-authority-digest <sha256>] [--registry-file <path>] [--tool-surface-file <path>]
#
# The lead runs this before any review seat spawn batch (ja-lc-02; CTO rulings T1, D2, D5). It passes
# the session's loaded plugin root (${CLAUDE_PLUGIN_ROOT}, substituted when the skill loads, so it
# names the copy the hooks came from). Which COPY of this script runs (D2): in this repository
# (decided by `git remote get-url origin` naming jikig-ai/soleur) the lead pipes origin/main's blob to
# `bash -s -- --loaded-root …`; elsewhere it runs the loaded copy. The worktree copy never runs: it
# is code under review, and the lead holds gh and Doppler.
#
# Output: exactly one stdout line, and every line carries loaded=<path>:
#   SEAT_GUARD_DISABLED reason=kill-switch loaded=<p>                              exit 0
#   SEAT_GUARD_INACTIVE reason=no-loaded-root loaded=                              exit 1
#   SEAT_GUARD_INACTIVE reason=no-jq loaded=<p>                                    exit 1
#   SEAT_GUARD_INACTIVE reason=unreadable-hooks-json loaded=<p>                    exit 1
#   SEAT_GUARD_INACTIVE reason=unregistered loaded=<p>                             exit 1
#   SEAT_GUARD_INACTIVE reason=missing-script loaded=<p>                           exit 1
#   SEAT_GUARD_INACTIVE reason=stale-root missing=<b1,…,b5> loaded=<p>             exit 1
#   SEAT_GUARD_ACTIVE loaded=<p> reference=origin-main|none                        exit 0
#   SEAT_GUARD_ACTIVE coverage=opencode-runtime loaded=<p> reference=<trusted> config=<sha256> authority=<sha256> registry=<sha256> exit 0
# Exit 2 only on an internal or usage error (no verdict line).
# Selection: CLAUDECODE presence keeps the legacy path; otherwise OPENCODE unset is legacy,
# exactly 1 selects the enhanced path, and every other nonempty value is INACTIVE.
#
# Checks, first failure wins:
#   - SOLEUR_DISABLE_REVIEW_SEAT_GUARD=1 (exactly 1, as the guard reads it) -> DISABLED. The lead still
#     runs the canary probe (D5): this script reads its own call's env, which a prefix can fake.
#   - An empty --loaded-root (the substitution did not happen) -> no-loaded-root.
#   - No jq -> no-jq: the guard itself needs jq and perl (review-seat-guard.sh DEPENDENCIES), so a host
#     without jq has no working guard either.
#   - <loaded-root>/hooks/hooks.json missing or not valid JSON -> unreadable-hooks-json.
#   - No PreToolUse command whose script basename is review-seat-guard.sh under a matcher that admits
#     Bash -> unregistered. A PostToolUse-only or a Write|Edit registration does not count, nor a
#     command that names the guard only as text (the executed word is something else: `echo …`,
#     `true # …`, `bash -c "…" …`).
#   - Registered, but <loaded-root>/hooks/review-seat-guard.sh is absent or zero-byte -> missing-script.
#   - Reference = `git show origin/main:plugins/soleur/hooks/hooks.json` from the current directory
#     (origin/main, never the worktree file, so a branch that adds a hook does not fail its own
#     review). Any (event, script basename) pair the reference registers and the loaded root lacks
#     -> stale-root, naming the first five basenames. Basenames, so ${CLAUDE_PLUGIN_ROOT} and
#     ${SOLEUR_PLUGIN_ROOT} spellings compare equal. ANY failure of that read (no remote, no such
#     path on a customer's origin/main, a master/trunk default, not a git repo, an unparseable blob)
#     skips the comparison and reads reference=none; it never reads as INACTIVE.
#
# REMAINING BLIND SPOT, stated: this script reads FILES. A root pulled after session start compares
# equal here while the session still runs the old hook set (Claude Code registers plugin hooks when
# the session loads the plugin). The canary probe seat is the run-time check; never proceed on this
# line alone.
#
# Read-only. No network, no gh, no writes. Layer 7 (operator's or customer's self-hosted CLI): the
# verdict is the stdout line in the session transcript.
set -uo pipefail

LOADED_ROOT=""
AUTHORITY_ROOT=""
EXPECTED_AUTHORITY_DIGEST=""
REGISTRY_FILE=""
TOOL_SURFACE_FILE=""
usage_err() {
  printf 'seat-guard-preflight: %s (usage: --loaded-root <path> [--authority-root <path> | --expected-authority-digest <sha256>] [--registry-file <path>] [--tool-surface-file <path>])\n' "$1" >&2
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --loaded-root)
      if [[ $# -lt 2 ]]; then LOADED_ROOT=""; shift; else LOADED_ROOT="$2"; shift 2; fi ;;
    --loaded-root=*) LOADED_ROOT="${1#--loaded-root=}"; shift ;;
    --authority-root)
      [[ $# -ge 2 && -n "$2" ]] || usage_err "--authority-root requires a value"
      AUTHORITY_ROOT="$2"; shift 2 ;;
    --authority-root=*)
      AUTHORITY_ROOT="${1#--authority-root=}"
      [[ -n "$AUTHORITY_ROOT" ]] || usage_err "--authority-root requires a value"
      shift ;;
    --expected-authority-digest)
      [[ $# -ge 2 && -n "$2" ]] || usage_err "--expected-authority-digest requires a value"
      EXPECTED_AUTHORITY_DIGEST="$2"; shift 2 ;;
    --expected-authority-digest=*)
      EXPECTED_AUTHORITY_DIGEST="${1#--expected-authority-digest=}"
      [[ -n "$EXPECTED_AUTHORITY_DIGEST" ]] || usage_err "--expected-authority-digest requires a value"
      shift ;;
    --registry-file)
      [[ $# -ge 2 && -n "$2" ]] || usage_err "--registry-file requires a value"
      REGISTRY_FILE="$2"; shift 2 ;;
    --registry-file=*)
      REGISTRY_FILE="${1#--registry-file=}"
      [[ -n "$REGISTRY_FILE" ]] || usage_err "--registry-file requires a value"
      shift ;;
    --tool-surface-file)
      [[ $# -ge 2 && -n "$2" ]] || usage_err "--tool-surface-file requires a value"
      TOOL_SURFACE_FILE="$2"; shift 2 ;;
    --tool-surface-file=*)
      TOOL_SURFACE_FILE="${1#--tool-surface-file=}"
      [[ -n "$TOOL_SURFACE_FILE" ]] || usage_err "--tool-surface-file requires a value"
      shift ;;
    -h|--help)
      if [[ -n "${BASH_SOURCE[0]:-}" && -r "${BASH_SOURCE[0]}" ]]; then
        sed -n '2,22p' "${BASH_SOURCE[0]}" 2>/dev/null | sed 's/^# \{0,1\}//'
      else
        printf 'Usage: seat-guard-preflight.sh --loaded-root <path> [--authority-root <path> | --expected-authority-digest <sha256>] [--registry-file <path>] [--tool-surface-file <path>]\n'
      fi
      exit 0 ;;
    *)
      usage_err "unknown argument $1" ;;
  esac
done
if [[ -n "$AUTHORITY_ROOT" && -n "$EXPECTED_AUTHORITY_DIGEST" ]]; then
  usage_err "--authority-root and --expected-authority-digest are mutually exclusive"
fi
# Strip one trailing slash so loaded=<p> echoes the root the caller named, not a variant.
[[ "$LOADED_ROOT" == */ && "$LOADED_ROOT" != "/" ]] && LOADED_ROOT="${LOADED_ROOT%/}"

inactive() { # <reason-and-detail>
  printf 'SEAT_GUARD_INACTIVE %s loaded=%s\n' "$1" "$LOADED_ROOT"
  exit 1
}

enhanced_preflight() {
  command -v python3 >/dev/null 2>&1 || inactive "reason=no-python3"
  command -v jq >/dev/null 2>&1 || inactive "reason=no-jq"
  command -v timeout >/dev/null 2>&1 || inactive "reason=no-timeout"
  SOLEUR_PF_LOADED_ROOT="$LOADED_ROOT" \
  SOLEUR_PF_AUTHORITY_ROOT="$AUTHORITY_ROOT" \
  SOLEUR_PF_EXPECTED_DIGEST="$EXPECTED_AUTHORITY_DIGEST" \
  SOLEUR_PF_REGISTRY_FILE="$REGISTRY_FILE" \
  SOLEUR_PF_TOOL_SURFACE_FILE="$TOOL_SURFACE_FILE" \
  python3 - <<'PY'
import hashlib, json, os, re, stat, subprocess, sys

MAX_FILE_BYTES = 4 * 1024 * 1024
MAX_AGENTS = 256
MAX_GUARDS = 32
MAX_REGISTRY_ENTRIES = 1024
ADAPTER_GUARD_IDS = {
    "browser-snapshot-credential-guard",
    "destructive-command-guard",
    "review-seat-guard",
}
ADAPTER_ABSENT_GUARD_IDS = {"operator-stage-approval"}
BUILT_IN_CLASSIFICATIONS = [
    {"opencodeId": "build", "canonicalId": None, "class": "main"},
    {"opencodeId": "plan", "canonicalId": None, "class": "main"},
    {"opencodeId": "general", "canonicalId": None, "class": "non-review"},
    {"opencodeId": "explore", "canonicalId": None, "class": "non-review"},
    {"opencodeId": "compaction", "canonicalId": None, "class": "internal-non-review"},
    {"opencodeId": "title", "canonicalId": None, "class": "internal-non-review"},
    {"opencodeId": "summary", "canonicalId": None, "class": "internal-non-review"},
]

loaded_root = os.environ["SOLEUR_PF_LOADED_ROOT"]
authority_root = os.environ["SOLEUR_PF_AUTHORITY_ROOT"]
expected_digest = os.environ["SOLEUR_PF_EXPECTED_DIGEST"]
registry_file = os.environ["SOLEUR_PF_REGISTRY_FILE"]
tool_surface_file = os.environ["SOLEUR_PF_TOOL_SURFACE_FILE"]


def inactive(reason):
    sys.stdout.write(f"SEAT_GUARD_INACTIVE reason={reason} loaded={loaded_root}\n")
    sys.exit(1)


def read_bounded_bytes(path, limit=MAX_FILE_BYTES):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise OSError("not a regular file")
        chunks = []
        total = 0
        while total <= limit:
            chunk = os.read(fd, min(65536, limit + 1 - total))
            if not chunk:
                break
            chunks.append(chunk)
            total += len(chunk)
        if total > limit:
            raise ValueError("file exceeds bound")
        return b"".join(chunks)
    finally:
        os.close(fd)


def assert_real_subdir(root, name):
    full = os.path.join(root, name)
    st = os.lstat(full)
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
        raise OSError(f"non-directory or symlink subdir: {name}")
    return full


def path_contains(parent, child):
    try:
        rel = os.path.relpath(child, parent)
    except ValueError:
        return False
    return rel == "." or (rel != ".." and not rel.startswith(".." + os.sep) and not os.path.isabs(rel))


def admits_bash(matcher):
    if not isinstance(matcher, str):
        return False
    if matcher in ("", "*"):
        return True
    if re.fullmatch(r"[A-Za-z0-9_|]+", matcher):
        return "Bash" in matcher.split("|")
    try:
        return re.search(matcher, "Bash") is not None
    except re.error:
        return False


def canonical_bundle(root):
    agents_dir = assert_real_subdir(root, "agents")
    agents = []

    def walk(directory):
        for entry in sorted(os.scandir(directory), key=lambda e: e.name):
            if entry.is_symlink():
                raise ValueError("symlink in agents")
            if entry.is_dir(follow_symlinks=False):
                walk(entry.path)
            elif entry.is_file(follow_symlinks=False) and entry.name.endswith(".md"):
                rel = "agents/" + os.path.relpath(entry.path, agents_dir).replace("\\", "/")
                if not re.fullmatch(r"agents/[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)*\.md", rel):
                    raise ValueError("invalid agent path")
                if len(agents) >= MAX_AGENTS:
                    raise ValueError("too many agents")
                opencode_id = rel[len("agents/") : -len(".md")]
                canonical_id = "soleur:" + opencode_id.replace("/", ":")
                is_review = canonical_id.startswith("soleur:engineering:review:") or (
                    canonical_id == "soleur:engineering:research:git-history-analyzer"
                )
                agents.append(
                    {
                        "path": rel,
                        "id": canonical_id,
                        "opencodeId": opencode_id,
                        "class": "review" if is_review else "non-review",
                    }
                )

    walk(agents_dir)
    agents.sort(key=lambda a: a["id"])

    hooks_dir = assert_real_subdir(root, "hooks")
    hooks_doc = json.loads(read_bounded_bytes(os.path.join(hooks_dir, "hooks.json")).decode("utf-8"))
    if not isinstance(hooks_doc, dict) or not isinstance(hooks_doc.get("hooks"), dict):
        raise ValueError("malformed hooks.json")
    pre_tool = hooks_doc["hooks"].get("PreToolUse")
    if not isinstance(pre_tool, list):
        raise ValueError("missing PreToolUse")

    guards = []
    seen_guards = set()
    for reg in pre_tool:
        if not isinstance(reg, dict):
            raise ValueError("malformed PreToolUse entry")
        if not admits_bash(reg.get("matcher", "")):
            continue
        hook_list = reg.get("hooks")
        if not isinstance(hook_list, list):
            raise ValueError("malformed hooks list")
        for h in hook_list:
            if not isinstance(h, dict) or not isinstance(h.get("command"), str):
                raise ValueError("malformed hook command")
            m = re.search(r"hooks/([a-z0-9-]+)\.sh", h["command"])
            if m is None:
                raise ValueError("unsupported guard command")
            gid = m.group(1)
            if gid in ADAPTER_ABSENT_GUARD_IDS:
                continue
            if gid not in ADAPTER_GUARD_IDS:
                raise ValueError("unclassified guard")
            if gid in seen_guards:
                raise ValueError("duplicate guard")
            seen_guards.add(gid)
            guards.append({"id": gid, "script": f"hooks/{gid}.sh"})

    if seen_guards != ADAPTER_GUARD_IDS or len(guards) > MAX_GUARDS:
        raise ValueError("missing required guards")

    classifications = list(BUILT_IN_CLASSIFICATIONS) + [
        {"opencodeId": a["opencodeId"], "canonicalId": a["id"], "class": a["class"]} for a in agents
    ]
    classifications.sort(key=lambda c: c["opencodeId"])
    if len({c["opencodeId"] for c in classifications}) != len(classifications):
        raise ValueError("duplicate classification id")

    return {
        "document": {
            "bashGuards": guards,
            "agentClassifications": classifications,
            "defaultPolicy": "deny-unclassified",
        },
        "agents": [{"id": a["id"], "path": a["path"]} for a in agents],
    }


def canonical_projection(doc):
    return {
        "agentClassifications": [
            {"canonicalId": c["canonicalId"], "class": c["class"], "opencodeId": c["opencodeId"]}
            for c in doc["agentClassifications"]
        ],
        "bashGuards": [{"id": g["id"], "script": g["script"]} for g in doc["bashGuards"]],
        "defaultPolicy": doc["defaultPolicy"],
    }


def projection_digest(doc):
    raw = json.dumps(canonical_projection(doc), sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    return hashlib.sha256(raw).hexdigest()


if expected_digest and re.fullmatch(r"[0-9a-f]{64}", expected_digest) is None:
    inactive("malformed-authority-digest")

if not os.path.isdir(loaded_root):
    inactive("no-loaded-root")
loaded_physical = os.path.realpath(loaded_root)

if os.path.exists(os.path.join(loaded_root, ".soleur-vendored.json")) and not authority_root and not expected_digest:
    inactive("authority-unverified")

if authority_root:
    if not os.path.isdir(authority_root):
        inactive("authority-unverified")
    authority_physical = os.path.realpath(authority_root)
    if (
        authority_physical == loaded_physical
        or path_contains(loaded_physical, authority_physical)
        or path_contains(authority_physical, loaded_physical)
    ):
        inactive("authority-unverified")

try:
    opencode_dir = assert_real_subdir(loaded_root, "opencode")
    runtime_config_path = os.path.join(opencode_dir, "opencode.json")
    runtime_bytes = read_bounded_bytes(runtime_config_path)
    runtime_doc = json.loads(runtime_bytes.decode("utf-8"))
except Exception:
    inactive("unreadable-runtime-config")

if (
    not isinstance(runtime_doc, dict)
    or "bashGuards" not in runtime_doc
    or "agentClassifications" not in runtime_doc
    or "defaultPolicy" not in runtime_doc
):
    inactive("missing-runtime-binding")

def valid_runtime_doc(doc):
    if sorted(doc.keys()) != ["agentClassifications", "bashGuards", "defaultPolicy", "instructions", "skills"]:
        return False
    if doc["defaultPolicy"] != "deny-unclassified":
        return False
    for key in ("skills", "instructions"):
        val = doc[key]
        if not isinstance(val, list) or len(val) == 0 or any(not isinstance(x, str) or not x for x in val):
            return False
    guards = doc["bashGuards"]
    if not isinstance(guards, list) or len(guards) == 0:
        return False
    for g in guards:
        if not isinstance(g, dict) or sorted(g.keys()) != ["id", "script"]:
            return False
        if not isinstance(g["id"], str) or not g["id"] or not isinstance(g["script"], str) or not g["script"]:
            return False
    classes = doc["agentClassifications"]
    if not isinstance(classes, list) or len(classes) == 0:
        return False
    for c in classes:
        if not isinstance(c, dict) or sorted(c.keys()) != ["canonicalId", "class", "opencodeId"]:
            return False
        if not isinstance(c["opencodeId"], str) or not c["opencodeId"]:
            return False
        if c["canonicalId"] is not None and (not isinstance(c["canonicalId"], str) or not c["canonicalId"]):
            return False
        if c["class"] not in ("main", "non-review", "review", "internal-non-review"):
            return False
    return True

if not valid_runtime_doc(runtime_doc):
    inactive("malformed-runtime-config")

try:
    hooks_dir = assert_real_subdir(loaded_root, "hooks")
except Exception:
    inactive("missing-script")

for g in runtime_doc["bashGuards"]:
    script = g["script"]
    if not script.startswith("hooks/") or "/" in script[len("hooks/") :]:
        inactive("malformed-runtime-config")
    script_path = os.path.join(hooks_dir, script[len("hooks/") :])
    try:
        fd = os.open(script_path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        try:
            st = os.fstat(fd)
            if not stat.S_ISREG(st.st_mode) or st.st_size <= 0 or st.st_size > MAX_FILE_BYTES:
                inactive("missing-script")
        finally:
            os.close(fd)
    except OSError:
        inactive("missing-script")

try:
    local_bundle = canonical_bundle(loaded_root)
except Exception:
    inactive("malformed-authority")

exp_doc = local_bundle["document"]
ag = sorted(g["id"] for g in runtime_doc["bashGuards"])
eg = sorted(g["id"] for g in exp_doc["bashGuards"])
ai = sorted(c["opencodeId"] for c in runtime_doc["agentClassifications"])
ei = sorted(c["opencodeId"] for c in exp_doc["agentClassifications"])

if set(ag) - set(eg) or set(ai) - set(ei):
    inactive("extra-authority-tuple")
if set(eg) - set(ag) or set(ei) - set(ai):
    inactive("missing-authority-tuple")
if runtime_doc["bashGuards"] != exp_doc["bashGuards"]:
    if {g["id"]: g["script"] for g in runtime_doc["bashGuards"]} == {g["id"]: g["script"] for g in exp_doc["bashGuards"]}:
        inactive("guard-order-drift")
    inactive("swapped-authority-tuple")
if runtime_doc["agentClassifications"] != exp_doc["agentClassifications"]:
    actual_map = {c["opencodeId"]: (c["canonicalId"], c["class"]) for c in runtime_doc["agentClassifications"]}
    exp_map = {c["opencodeId"]: (c["canonicalId"], c["class"]) for c in exp_doc["agentClassifications"]}
    if actual_map == exp_map:
        inactive("stale-authority")
    inactive("swapped-authority-tuple")
if runtime_doc["defaultPolicy"] != exp_doc["defaultPolicy"]:
    inactive("stale-authority")

try:
    manifest_dir = assert_real_subdir(loaded_root, ".claude-plugin")
    manifest_doc = json.loads(read_bounded_bytes(os.path.join(manifest_dir, "agents.manifest.json")).decode("utf-8"))
except Exception:
    inactive("malformed-manifest")

if (
    not isinstance(manifest_doc, dict)
    or manifest_doc.get("schemaVersion") != 1
    or manifest_doc.get("plugin") != "soleur"
    or not isinstance(manifest_doc.get("agents"), list)
    or manifest_doc.get("count") != len(manifest_doc["agents"])
):
    inactive("malformed-manifest")
for entry in manifest_doc["agents"]:
    if not isinstance(entry, dict) or sorted(entry.keys()) != ["description", "id", "model", "name", "path"]:
        inactive("malformed-manifest")
manifest_pairs = sorted(({"id": e["id"], "path": e["path"]} for e in manifest_doc["agents"]), key=lambda x: x["id"])
if manifest_pairs != local_bundle["agents"]:
    inactive("stale-manifest")

authority_digest = projection_digest(runtime_doc)
if authority_root:
    try:
        auth_bundle = canonical_bundle(authority_root)
    except Exception:
        inactive("authority-unverified")
    if canonical_projection(runtime_doc) != canonical_projection(auth_bundle["document"]) or manifest_pairs != auth_bundle["agents"]:
        inactive("stale-authority")
    reference = "authority-root"
elif expected_digest:
    if authority_digest != expected_digest:
        inactive("stale-authority")
    reference = "expected-digest"
else:
    try:
        proc = subprocess.run(
            ["git", "show", "origin/main:plugins/soleur/opencode/opencode.json"],
            capture_output=True,
            timeout=10,
            check=False,
        )
        if proc.returncode != 0 or len(proc.stdout) > MAX_FILE_BYTES:
            inactive("reference-unverified")
        ref_doc = json.loads(proc.stdout.decode("utf-8"))
        if not isinstance(ref_doc, dict) or not valid_runtime_doc(ref_doc):
            inactive("reference-unverified")
    except Exception:
        inactive("reference-unverified")
    if canonical_projection(runtime_doc) != canonical_projection(ref_doc):
        inactive("stale-reference")
    reference = "origin-main"

if registry_file:
    try:
        reg_bytes = read_bounded_bytes(registry_file)
    except ValueError:
        inactive("malformed-registry")
    except OSError:
        inactive("unreadable-registry")
else:
    try:
        proc = subprocess.run(
            ["opencode", "debug", "agents"],
            capture_output=True,
            timeout=10,
            check=False,
        )
        if proc.returncode != 0:
            inactive("unreadable-registry")
        reg_bytes = proc.stdout
        if len(reg_bytes) > MAX_FILE_BYTES:
            inactive("malformed-registry")
    except Exception:
        inactive("unreadable-registry")

try:
    registry = json.loads(reg_bytes.decode("utf-8"))
except Exception:
    inactive("malformed-registry")

if not isinstance(registry, list) or len(registry) > MAX_REGISTRY_ENTRIES:
    inactive("malformed-registry")
reg_map = {}
for item in registry:
    if (
        not isinstance(item, dict)
        or not isinstance(item.get("id"), str)
        or not item["id"]
        or item.get("mode") not in ("primary", "subagent")
        or type(item.get("hidden")) is not bool
    ):
        inactive("malformed-registry")
    if item["id"] in reg_map:
        inactive("duplicate-registry-id")
    reg_map[item["id"]] = (item["mode"], item["hidden"])

for expected_entry in runtime_doc["agentClassifications"]:
    oid = expected_entry["opencodeId"]
    if oid not in reg_map:
        inactive("registry-missing-id")
for expected_entry in runtime_doc["agentClassifications"]:
    oid = expected_entry["opencodeId"]
    cls = expected_entry["class"]
    want_mode = "primary" if cls in ("main", "internal-non-review") else "subagent"
    want_hidden = cls == "internal-non-review"
    if reg_map[oid] != (want_mode, want_hidden):
        inactive("registry-mode-mismatch")

registry_canonical = (
    json.dumps(registry, sort_keys=True, separators=(",", ":"), ensure_ascii=False) + "\n"
).encode("utf-8")
registry_digest = hashlib.sha256(registry_canonical).hexdigest()

if tool_surface_file:
    surface_path = tool_surface_file
else:
    xdg_state = os.environ.get("XDG_STATE_HOME") or ""
    home = os.environ.get("HOME") or ""
    state_base = xdg_state if xdg_state else (os.path.join(home, ".local", "state") if home else "")
    if not state_base:
        inactive("unsupported-tool-surface")
    root_tag = hashlib.sha256(loaded_physical.encode("utf-8")).hexdigest()[:16]
    surface_path = os.path.join(state_base, "soleur", f"opencode-tool-surface-{root_tag}.json")

try:
    surface_bytes = read_bounded_bytes(surface_path)
except FileNotFoundError:
    inactive("unsupported-tool-surface")
except Exception:
    inactive("malformed-tool-surface")

try:
    surface_doc = json.loads(surface_bytes.decode("utf-8"))
except Exception:
    inactive("malformed-tool-surface")

if (
    not isinstance(surface_doc, dict)
    or sorted(surface_doc.keys()) != ["attestation", "configDigest", "hostVersion", "status", "tool"]
    or not isinstance(surface_doc["tool"], str)
    or not isinstance(surface_doc["status"], str)
    or not isinstance(surface_doc["attestation"], str)
    or not isinstance(surface_doc["hostVersion"], str)
    or not surface_doc["hostVersion"]
    or not isinstance(surface_doc["configDigest"], str)
    or re.fullmatch(r"[0-9a-f]{64}", surface_doc["configDigest"]) is None
):
    inactive("malformed-tool-surface")

if (
    surface_doc["tool"] != "execute.before"
    or surface_doc["status"] != "supported"
    or surface_doc["attestation"] != "direct-host-registration"
):
    inactive("unsupported-tool-surface")

config_digest = hashlib.sha256(runtime_bytes).hexdigest()
if surface_doc["configDigest"] != config_digest:
    inactive("stale-tool-surface")

sys.stdout.write(
    f"SEAT_GUARD_ACTIVE coverage=opencode-runtime loaded={loaded_root} reference={reference} "
    f"config={config_digest} authority={authority_digest} registry={registry_digest}\n"
)
sys.exit(0)
PY
}

if [[ "${SOLEUR_DISABLE_REVIEW_SEAT_GUARD-}" == "1" ]]; then
  printf 'SEAT_GUARD_DISABLED reason=kill-switch loaded=%s\n' "$LOADED_ROOT"
  exit 0
fi

[[ -n "$LOADED_ROOT" ]] || inactive "reason=no-loaded-root"

if [[ -z "${CLAUDECODE+x}" && -n "${OPENCODE:-}" ]]; then
  [[ "$OPENCODE" == "1" ]] || inactive "reason=unsupported-opencode-value"
  enhanced_preflight
  exit $?
fi

if ! command -v jq >/dev/null 2>&1; then
  printf 'seat-guard-preflight: jq not found on PATH; the review-seat guard needs it too. install jq, then /reload-plugins.\n' >&2
  inactive "reason=no-jq"
fi

HOOKS_JSON="$LOADED_ROOT/hooks/hooks.json"

# (event, basename) pairs, one "event<TAB>basename" per line, from a hooks.json document on stdin.
# Every event, every entry, every hooks[].command. The basename is the last path component of the
# first word that names a script file (.sh/.bash/.py/.js/.mjs/.cjs/.ts), quotes stripped; failing
# that, of the first word that is not an interpreter.
# shellcheck disable=SC2016  # jq program, not shell
PAIRS_JQ='
  def script_base:
    [ splits("[[:space:]]+") | gsub("[\"\\x27]"; "") | select(length > 0) ] as $w
    | ( [ $w[] | select(test("\\.(sh|bash|py|js|mjs|cjs|ts)$")) ] | first )
      // ( [ $w[] | select(test("^(bash|sh|env|python3?|node|bun)$") | not) ] | first )
      // ""
    | split("/") | last;
  .hooks // {} | to_entries[]
  | .key as $ev
  | (.value // [])[]?
  | (.hooks // [])[]?
  | select(type == "object" and (.command | type) == "string")
  | "\($ev)\t\(.command | script_base)"
'

# Does a PreToolUse entry whose matcher admits Bash carry a command with basename review-seat-guard.sh?
# Matcher semantics (Claude Code): empty or "*" matches every tool; a value of only word characters
# and "|" is an exact-name list; anything else is a regex. An invalid regex admits nothing.
# shellcheck disable=SC2016  # jq program, not shell
GUARD_JQ='
  def script_base:
    [ splits("[[:space:]]+") | gsub("[\"\\x27]"; "") | select(length > 0) ] as $w
    | ( [ $w[] | select(test("\\.(sh|bash|py|js|mjs|cjs|ts)$")) ] | first )
      // ( [ $w[] | select(test("^(bash|sh|env|python3?|node|bun)$") | not) ] | first )
      // ""
    | split("/") | last;
  # The word the command EXECUTES: the first word that is neither an interpreter nor an option.
  # So `echo review-seat-guard.sh`, `true # …/review-seat-guard.sh` and
  # `bash -c "exit 0" review-seat-guard.sh` name the guard as text only and do not count (SS-03).
  def exec_base:
    [ splits("[[:space:]]+") | gsub("[\"\\x27]"; "") | select(length > 0) ] as $w
    | ( [ $w[] | select(test("^(bash|sh|env|python3?|node|bun)$|^-") | not) ] | first ) // ""
    | split("/") | last;
  def admits_bash:
    (.matcher // "") as $m
    | if ($m | type) != "string" then false
      elif $m == "" or $m == "*" then true
      elif ($m | test("^[A-Za-z0-9_|]+$")) then ($m | split("|") | index("Bash")) != null
      else (try ("Bash" | test($m)) catch false)
      end;
  [ (.hooks.PreToolUse // [])[]?
    | select(type == "object" and admits_bash)
    | (.hooks // [])[]?
    | select(type == "object" and (.command | type) == "string")
    | .command | exec_base
    | select(. == "review-seat-guard.sh") ]
  | length > 0
'

[[ -f "$HOOKS_JSON" ]] || inactive "reason=unreadable-hooks-json"
if ! LOADED_PAIRS="$(jq -r "$PAIRS_JQ" < "$HOOKS_JSON" 2>/dev/null)"; then
  inactive "reason=unreadable-hooks-json"
fi
if ! REGISTERED="$(jq -r "$GUARD_JQ" < "$HOOKS_JSON" 2>/dev/null)"; then
  inactive "reason=unreadable-hooks-json"
fi
[[ "$REGISTERED" == "true" ]] || inactive "reason=unregistered"
# -s, not -f: a zero-byte guard script runs and allows everything.
[[ -s "$LOADED_ROOT/hooks/review-seat-guard.sh" ]] || inactive "reason=missing-script"

# Reference: origin/main's hooks.json, read from the current directory. Any failure -> none.
REFERENCE="none"
if REF_DOC="$(git show origin/main:plugins/soleur/hooks/hooks.json 2>/dev/null)" \
  && REF_PAIRS="$(jq -r "$PAIRS_JQ" <<<"$REF_DOC" 2>/dev/null)"; then
  REFERENCE="origin-main"
  missing=""
  seen=","
  n=0
  while IFS= read -r pair; do
    [[ -n "$pair" ]] || continue
    if ! grep -qxF -- "$pair" <<<"$LOADED_PAIRS"; then
      base="${pair#*$'\t'}"
      case "$seen" in *",$base,"*) continue ;; esac
      seen="$seen$base,"
      n=$((n + 1))
      if (( n <= 5 )); then missing="${missing:+$missing,}$base"; fi
    fi
  done <<<"$REF_PAIRS"
  if (( n > 0 )); then
    inactive "reason=stale-root missing=$missing"
  fi
fi

printf 'SEAT_GUARD_ACTIVE loaded=%s reference=%s\n' "$LOADED_ROOT" "$REFERENCE"
exit 0
