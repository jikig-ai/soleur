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
while [[ $# -gt 0 ]]; do
  case "$1" in
    --loaded-root)
      if [[ $# -lt 2 ]]; then LOADED_ROOT=""; shift; else LOADED_ROOT="$2"; shift 2; fi ;;
    --loaded-root=*) LOADED_ROOT="${1#--loaded-root=}"; shift ;;
    --authority-root)
      if [[ $# -lt 2 ]]; then AUTHORITY_ROOT=""; shift; else AUTHORITY_ROOT="$2"; shift 2; fi ;;
    --authority-root=*) AUTHORITY_ROOT="${1#--authority-root=}"; shift ;;
    --expected-authority-digest)
      if [[ $# -lt 2 ]]; then EXPECTED_AUTHORITY_DIGEST=""; shift; else EXPECTED_AUTHORITY_DIGEST="$2"; shift 2; fi ;;
    --expected-authority-digest=*) EXPECTED_AUTHORITY_DIGEST="${1#--expected-authority-digest=}"; shift ;;
    --registry-file)
      if [[ $# -lt 2 ]]; then REGISTRY_FILE=""; shift; else REGISTRY_FILE="$2"; shift 2; fi ;;
    --registry-file=*) REGISTRY_FILE="${1#--registry-file=}"; shift ;;
    --tool-surface-file)
      if [[ $# -lt 2 ]]; then TOOL_SURFACE_FILE=""; shift; else TOOL_SURFACE_FILE="$2"; shift 2; fi ;;
    --tool-surface-file=*) TOOL_SURFACE_FILE="${1#--tool-surface-file=}"; shift ;;
    -h|--help)
      sed -n '2,22p' "${BASH_SOURCE[0]}" 2>/dev/null | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *)
      printf 'seat-guard-preflight: unknown argument %s (usage: --loaded-root <path> [--authority-root <path> | --expected-authority-digest <sha256>] [--registry-file <path>] [--tool-surface-file <path>])\n' "$1" >&2
      exit 2 ;;
  esac
done
# Strip one trailing slash so loaded=<p> echoes the root the caller named, not a variant.
[[ "$LOADED_ROOT" == */ && "$LOADED_ROOT" != "/" ]] && LOADED_ROOT="${LOADED_ROOT%/}"

inactive() { # <reason-and-detail>
  printf 'SEAT_GUARD_INACTIVE %s loaded=%s\n' "$1" "$LOADED_ROOT"
  exit 1
}

GENERATOR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../scripts" && pwd)/sync-opencode-adapter.ts"

authority_bundle() {
  local root="$1"
  timeout 10 bun -e '
    const { expectedOpenCodeAdapter, walkAgents } = await import(process.argv[1]);
    const root = process.argv[2];
    const text = expectedOpenCodeAdapter(root).get("opencode/opencode.json");
    if (text === undefined) throw new Error("missing generated runtime document");
    const document = JSON.parse(text);
    const agents = walkAgents(root).map(({ path, id }) => ({ path, id }));
    process.stdout.write(JSON.stringify({ document, agents }));
  ' "$GENERATOR" "$root" 2>/dev/null
}

projection_digest() {
  jq -cS '{bashGuards,agentClassifications,defaultPolicy}' "$1" | sha256sum | cut -d' ' -f1
}

canonical_root() {
  (cd "$1" 2>/dev/null && pwd -P)
}

enhanced_preflight() {
  local runtime_config="$LOADED_ROOT/opencode/opencode.json"
  command -v jq >/dev/null 2>&1 || inactive "reason=no-jq"
  command -v bun >/dev/null 2>&1 || inactive "reason=no-bun"
  command -v sha256sum >/dev/null 2>&1 || inactive "reason=no-sha256sum"
  command -v timeout >/dev/null 2>&1 || inactive "reason=no-timeout"
  [[ -n "$EXPECTED_AUTHORITY_DIGEST" && ! "$EXPECTED_AUTHORITY_DIGEST" =~ ^[0-9a-f]{64}$ ]] && inactive "reason=malformed-authority-digest"
  if [[ -f "$LOADED_ROOT/.soleur-vendored.json" && -z "$AUTHORITY_ROOT" && -z "$EXPECTED_AUTHORITY_DIGEST" ]]; then
    inactive "reason=authority-unverified"
  fi
  local loaded_physical authority_physical
  if ! loaded_physical="$(canonical_root "$LOADED_ROOT")"; then
    inactive "reason=no-loaded-root"
  fi
  if [[ -n "$AUTHORITY_ROOT" ]]; then
    if ! authority_physical="$(canonical_root "$AUTHORITY_ROOT")"; then
      inactive "reason=authority-unverified"
    fi
    [[ "$authority_physical" != "$loaded_physical" ]] || inactive "reason=authority-unverified"
    case "$authority_physical/" in "$loaded_physical/"*) inactive "reason=authority-unverified" ;; esac
    case "$loaded_physical/" in "$authority_physical/"*) inactive "reason=authority-unverified" ;; esac
  fi

  [[ -f "$runtime_config" ]] || inactive "reason=unreadable-runtime-config"
  jq empty "$runtime_config" 2>/dev/null || inactive "reason=unreadable-runtime-config"
  jq -e 'type == "object" and has("bashGuards") and has("agentClassifications") and has("defaultPolicy")' \
    "$runtime_config" >/dev/null 2>&1 || inactive "reason=missing-runtime-binding"
  jq -e '
    type == "object" and
    ((keys | sort) == ["agentClassifications","bashGuards","defaultPolicy","instructions","skills"]) and
    (.defaultPolicy == "deny-unclassified") and
    (.skills | type == "array" and length > 0 and all(.[]; type == "string" and length > 0)) and
    (.instructions | type == "array" and length > 0 and all(.[]; type == "string" and length > 0)) and
    (.bashGuards | type == "array" and length > 0 and all(.[];
      type == "object" and ((keys | sort) == ["id","script"]) and
      (.id | type == "string" and length > 0) and (.script | type == "string" and length > 0))) and
    (.agentClassifications | type == "array" and length > 0 and all(.[];
      type == "object" and ((keys | sort) == ["canonicalId","class","opencodeId"]) and
      (.opencodeId | type == "string" and length > 0) and
      (.canonicalId == null or (.canonicalId | type == "string" and length > 0)) and
      (.class == "main" or .class == "non-review" or .class == "review" or .class == "internal-non-review")))
  ' "$runtime_config" >/dev/null 2>&1 || inactive "reason=malformed-runtime-config"

  local script
  while IFS= read -r script; do
    [[ -s "$LOADED_ROOT/$script" ]] || inactive "reason=missing-script"
  done < <(jq -r '.bashGuards[].script' "$runtime_config")

  local local_bundle
  if ! local_bundle="$(authority_bundle "$LOADED_ROOT")" || [[ ${#local_bundle} -gt 1048576 ]]; then
    inactive "reason=malformed-authority"
  fi
  local local_reason
  if ! local_reason="$(jq -rn --slurpfile actual "$runtime_config" --argjson expected "$local_bundle" '
    $actual[0] as $a | $expected as $e |
    ($a.bashGuards | map(.id) | sort) as $ag |
    ($e.document.bashGuards | map(.id) | sort) as $eg |
    ($a.agentClassifications | map(.opencodeId) | sort) as $ai |
    ($e.document.agentClassifications | map(.opencodeId) | sort) as $ei |
    if (($ag - $eg) | length > 0) or (($ai - $ei) | length > 0) then "extra-authority-tuple"
    elif (($eg - $ag) | length > 0) or (($ei - $ai) | length > 0) then "missing-authority-tuple"
    elif $a.bashGuards != $e.document.bashGuards then
      if ($a.bashGuards | map({key:.id,value:.script}) | from_entries) ==
         ($e.document.bashGuards | map({key:.id,value:.script}) | from_entries)
      then "guard-order-drift" else "swapped-authority-tuple" end
    elif $a.agentClassifications != $e.document.agentClassifications then
      if ($a.agentClassifications | map({key:.opencodeId,value:{canonicalId:.canonicalId,class:.class}}) | from_entries) ==
         ($e.document.agentClassifications | map({key:.opencodeId,value:{canonicalId:.canonicalId,class:.class}}) | from_entries)
      then "stale-authority" else "swapped-authority-tuple" end
    elif $a.defaultPolicy != $e.document.defaultPolicy then "stale-authority"
    else "ok" end
  ')"; then
    inactive "reason=malformed-authority"
  fi
  [[ "$local_reason" == "ok" ]] || inactive "reason=$local_reason"

  local manifest_reason
  if ! manifest_reason="$(jq -rn --slurpfile manifest "$LOADED_ROOT/.claude-plugin/agents.manifest.json" --argjson expected "$local_bundle" '
    $manifest[0] as $m | $expected.agents as $agents |
    if $m.schemaVersion != 1 or $m.plugin != "soleur" then "malformed-manifest"
    elif ($m.agents | type) != "array" then "malformed-manifest"
    elif any($m.agents[]; type != "object" or ((keys | sort) != ["description","id","model","name","path"])) then "malformed-manifest"
    elif $m.count != ($m.agents | length) then "malformed-manifest"
    elif ($m.agents | map({id:.id,path:.path}) | sort_by(.id)) !=
         ($agents | map({id:.id,path:.path}) | sort_by(.id)) then "stale-manifest"
    else "ok" end
  ')"; then
    inactive "reason=malformed-manifest"
  fi
  [[ "$manifest_reason" == "ok" ]] || inactive "reason=$manifest_reason"

  local reference="" authority_digest
  authority_digest="$(projection_digest "$runtime_config")"
  if [[ -n "$AUTHORITY_ROOT" ]]; then
    local authority_bundle_json
    if ! authority_bundle_json="$(authority_bundle "$AUTHORITY_ROOT")" || [[ ${#authority_bundle_json} -gt 1048576 ]]; then
      inactive "reason=authority-unverified"
    fi
    if ! jq -n --slurpfile actual "$runtime_config" --slurpfile manifest "$LOADED_ROOT/.claude-plugin/agents.manifest.json" --argjson expected "$authority_bundle_json" -e '
      $actual[0] as $a | $manifest[0] as $m | $expected as $e |
      ($a | {bashGuards,agentClassifications,defaultPolicy}) == ($e.document | {bashGuards,agentClassifications,defaultPolicy}) and
      (($m.agents | map({id:.id,path:.path}) | sort_by(.id)) == ($e.agents | map({id:.id,path:.path}) | sort_by(.id)))
    ' >/dev/null 2>&1; then
      inactive "reason=stale-authority"
    fi
    reference="authority-root"
  elif [[ -n "$EXPECTED_AUTHORITY_DIGEST" ]]; then
    [[ "$authority_digest" == "$EXPECTED_AUTHORITY_DIGEST" ]] || inactive "reason=stale-authority"
    reference="expected-digest"
  else
    local reference_document
    if ! reference_document="$(git show origin/main:plugins/soleur/opencode/opencode.json 2>/dev/null)" ||
      ! jq -e . <<<"$reference_document" >/dev/null 2>&1; then
      inactive "reason=reference-unverified"
    fi
    if ! jq -n --slurpfile actual "$runtime_config" --argjson reference "$reference_document" -e '
      $actual[0] as $a | $reference as $r |
      ($a | {bashGuards,agentClassifications,defaultPolicy}) == ($r | {bashGuards,agentClassifications,defaultPolicy})
    ' >/dev/null 2>&1; then
      inactive "reason=stale-reference"
    fi
    reference="origin-main"
  fi

  local registry_json registry_reason
  if [[ -n "$REGISTRY_FILE" ]]; then
    [[ -f "$REGISTRY_FILE" ]] || inactive "reason=unreadable-registry"
    registry_json="$(cat "$REGISTRY_FILE")"
  else
    if ! registry_json="$(timeout 10 opencode debug agents 2>/dev/null)"; then
      inactive "reason=unreadable-registry"
    fi
  fi
  [[ ${#registry_json} -le 4194304 ]] || inactive "reason=malformed-registry"
  if ! registry_reason="$(jq -rn --argjson registry "$registry_json" '
    $registry as $r |
    def valid: type == "object" and
      (.id | type == "string" and length > 0) and
      (.mode == "primary" or .mode == "subagent") and
      (.hidden | type == "boolean");
    if ($r | type) != "array" then "malformed-registry"
    elif any($r[]; valid | not) then "malformed-registry"
    elif ($r | group_by(.id) | map(select(length > 1)) | length) > 0 then "duplicate-registry-id"
    else "ok" end
  ')"; then
    inactive "reason=malformed-registry"
  fi
  [[ "$registry_reason" == "ok" ]] || inactive "reason=$registry_reason"

  local registry_missing registry_wrong
  registry_missing="$(jq -n --slurpfile config "$runtime_config" --argjson registry "$registry_json" '
    $config[0].agentClassifications as $expected | $registry as $actual |
    [$expected[] | .opencodeId as $id | select(($actual | map(select(.id == $id)) | length) == 0) | $id]
  ')"
  [[ "$registry_missing" == "[]" ]] || inactive "reason=registry-missing-id"
  registry_wrong="$(jq -n --slurpfile config "$runtime_config" --argjson registry "$registry_json" '
    $config[0].agentClassifications as $expected | $registry as $actual |
    [$expected[] | . as $e | ($actual | map(select(.id == $e.opencodeId)) | .[0]) as $a |
      select($a == null or $a.mode != (if ($e.class == "main" or $e.class == "internal-non-review") then "primary" else "subagent" end)
        or $a.hidden != ($e.class == "internal-non-review")) | $e.opencodeId]
  ')"
  [[ "$registry_wrong" == "[]" ]] || inactive "reason=registry-mode-mismatch"
  local registry_digest
  registry_digest="$(jq -cS . <<<"$registry_json" | sha256sum | cut -d' ' -f1)"

  local surface_file="${TOOL_SURFACE_FILE:-$LOADED_ROOT/opencode/tool-surface.json}"
  [[ -f "$surface_file" ]] || inactive "reason=unsupported-tool-surface"
  jq empty "$surface_file" 2>/dev/null || inactive "reason=malformed-tool-surface"
  jq -e '
    type == "object" and
    ((keys | sort) == ["attestation","configDigest","hostVersion","status","tool"]) and
    (.tool | type == "string") and (.status | type == "string") and
    (.attestation | type == "string") and (.hostVersion | type == "string" and length > 0) and
    (.configDigest | type == "string" and test("^[0-9a-f]{64}$"))
  ' "$surface_file" >/dev/null 2>&1 || inactive "reason=malformed-tool-surface"
  jq -e '.tool == "execute.before" and .status == "supported" and .attestation == "direct-host-registration"' \
    "$surface_file" >/dev/null 2>&1 || inactive "reason=unsupported-tool-surface"
  local config_digest surface_digest
  config_digest="$(sha256sum "$runtime_config" | cut -d' ' -f1)"
  surface_digest="$(jq -r '.configDigest' "$surface_file")"
  [[ "$surface_digest" == "$config_digest" ]] || inactive "reason=stale-tool-surface"

  printf 'SEAT_GUARD_ACTIVE coverage=opencode-runtime loaded=%s reference=%s config=%s authority=%s registry=%s\n' \
    "$LOADED_ROOT" "$reference" "$config_digest" "$authority_digest" "$registry_digest"
  return 0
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
