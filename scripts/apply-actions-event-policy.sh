#!/usr/bin/env bash
# apply-actions-event-policy.sh — keep the repository's live Actions event policies equal to
# scripts/actions-event-policy-canonical.json (#13445).
#
# WHY A SCRIPT, NOT TERRAFORM. GitHub blocks `pull_request_target` on public repositories unless a
# repository Actions event policy allows it. The integrations/github provider has no resource for
# these policies (integrations/terraform-provider-github#3725 closed unmerged), so the canonical
# JSON plus this script is the codified source of truth. See infra/github/README.md
# (#actions-event-policies) and the ADR-032 addendum.
#
# MODES (exactly one; anything else prints usage and exits 64 before any gh call):
#   --check  READ-ONLY. GET the live policy set and compare it with the canonical. For each
#            missing/mismatch finding it also prints the write --apply would make
#            (`would POST <name>` / `would update <id> <name>`). For local use only: no workflow
#            runs this script since #13457 (the drift leg checks CLA run outcomes instead).
#   --apply  WRITES. An operator-authorized live write that an agent never runs on its own; a PR
#            that needs it carries `- Hold: Operator-authorizes: bash scripts/apply-actions-event-policy.sh --apply`.
#            POSTs each missing policy, then PUTs the FULL canonical body over each mismatched one,
#            never writes a name that is duplicated live, never deletes anything (unmanaged and
#            parent policies are reported and left alone), stops at the first failed write
#            (exit 2, after listing the writes that already landed; rerunning is safe because the
#            apply is idempotent), and re-checks after writing, exiting with that verdict.
#
# EXIT CODES: 0 clean, 1 drift, 2 unverifiable, 64 usage. Exit 1 means drift and NOTHING else: an
# EXIT trap maps any exit that did not go through finish() (a failed command, a `set -u` abort) to
# `verdict=unverifiable` and exit 2. The last line is always `verdict=<clean|drift|unverifiable>`;
# each finding is one `actions-event-policy: <class> <name>: <detail>` line. Drift classes: missing,
# mismatch, unmanaged, parent (an org/enterprise policy also governing this repo), duplicate-name.
# An unverifiable result is ONE classified line — `actions-event-policy: unverifiable <class>`,
# class token-empty | http=<code> | non-json | count-mismatch | detail-mismatch | internal — and
# never echoes
# response bytes, because the report is posted to a public issue.
#
# READ: GET repos/<repo>/actions/policies?has_parents=true&per_page=100 (total_count must equal the
# number of items, else unverifiable), then one detail GET per Repository-sourced policy; a detail
# whose .id is not the requested id or whose source_type is not Repository is unverifiable
# detail-mismatch. A parent policy is classified from the LIST alone: a repo-path detail GET on an
# org policy id may 404.
#
# COMPARISON: the WHOLE live policy object minus the ignored server metadata keys (id, node_id,
# created_at, updated_at, _links, source, source_type) against the whole canonical policy object
# (which carries none of those keys), after sorting include / exclude / allowed_events and rules by
# type. Any other top-level key, including one GitHub adds later, takes part in the comparison, so
# an unknown live key reads as mismatch. Arrays are sorted, NOT de-duplicated (a repeated event is
# a mismatch). An absent or null exclude equals [].
#
# AUTH: GH_TOKEN from the environment, or GH_TOKEN_FILE naming a caller-created file holding it (keep
# it mode 0600), so the token never sits on an argv. An empty token is
# unverifiable before any call. gh is then pinned to github.com with a private, empty config dir
# (GH_HOST, GH_CONFIG_DIR) and GH_ENTERPRISE_TOKEN / GITHUB_ENTERPRISE_TOKEN are unset, so gh cannot
# fall back to an ambient or enterprise credential. Every request pins X-GitHub-Api-Version below.
# A GitHub App installation token needs repository Administration: write even for --check
# (GET /repos/{owner}/{repo}/actions/policies and .../{policy_id}); with a read grant the GET is
# HTTP 403 (`unverifiable http=403`, run 47282951228). A repo admin's own token (`gh auth token`)
# works for --check.
#
# ROLLBACK (a deliberate act: it restores GitHub's default block for that scope, so the CLA checks
# stop starting and merges stop again):
#   gh api -X DELETE -H "X-GitHub-Api-Version: 2026-03-10" repos/jikig-ai/soleur/actions/policies/<id>
set -euo pipefail
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

readonly API_VERSION=2026-03-10
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly CANONICAL="$SCRIPT_DIR/actions-event-policy-canonical.json"

usage() {
  cat >&2 <<'EOF'
usage: apply-actions-event-policy.sh --check | --apply
  --check  read-only drift check of the live Actions event policies against the canonical
  --apply  operator-authorized live write: create/update policies to match the canonical
EOF
}

if [[ $# -ne 1 ]]; then usage; exit 64; fi
case "$1" in
  --check) MODE=check ;;
  --apply) MODE=apply ;;
  *) usage; exit 64 ;;
esac
readonly MODE

# Scratch dir first, so the EXIT trap below owns it from the moment it exists. A failed mktemp is
# unverifiable (exit 2), never the drift exit code.
WORK="$(mktemp -d)" || { printf 'actions-event-policy: unverifiable internal\nverdict=unverifiable\n'; exit 2; }
FINISHED=0
FINAL_RC=2
# shellcheck disable=SC2329 # invoked by the EXIT trap below
on_exit() {
  rm -rf "$WORK"
  if [[ "$FINISHED" -ne 1 ]]; then
    printf 'actions-event-policy: unverifiable internal\n'
    printf 'verdict=unverifiable\n'
    exit 2
  fi
  exit "$FINAL_RC"
}
trap on_exit EXIT

finish() { # <clean|drift|unverifiable>
  case "$1" in
    clean) FINAL_RC=0 ;;
    drift) FINAL_RC=1 ;;
    *) FINAL_RC=2 ;;
  esac
  printf 'verdict=%s\n' "$1"
  FINISHED=1
  exit "$FINAL_RC"
}
unverifiable() { # <class>
  printf 'actions-event-policy: unverifiable %s\n' "$1"
  finish unverifiable
}

# --- auth -----------------------------------------------------------------------------------------
if [[ -n "${GH_TOKEN_FILE:-}" ]]; then
  if [[ ! -r "$GH_TOKEN_FILE" ]]; then unverifiable token-empty; fi
  GH_TOKEN="$(tr -d '\r\n' < "$GH_TOKEN_FILE")"
fi
if [[ -z "${GH_TOKEN:-}" ]]; then unverifiable token-empty; fi
export GH_TOKEN
# Pin gh to github.com with an empty private config dir ($WORK exists, mode 0700 from mktemp -d),
# and drop the enterprise tokens: GH_TOKEN is the only credential gh can use.
mkdir -p "$WORK/gh" || unverifiable internal
export GH_HOST=github.com GH_CONFIG_DIR="$WORK/gh"
unset GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
export GH_PROMPT_DISABLED=1 GH_NO_UPDATE_NOTIFIER=1

command -v gh > /dev/null 2>&1 || unverifiable internal
command -v jq > /dev/null 2>&1 || unverifiable internal

# --- canonical ------------------------------------------------------------------------------------
if ! jq -e '(.repository | type == "string" and test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))
            and (.policies | type == "array" and length > 0)
            and all(.policies[]; (.name | type == "string" and length > 0))' \
     "$CANONICAL" > /dev/null 2>&1; then
  unverifiable internal
fi
jq -r '.repository' "$CANONICAL" > "$WORK/repo.txt" || unverifiable internal
REPO="$(cat "$WORK/repo.txt")"
readonly REPO

# --- gh helpers -----------------------------------------------------------------------------------
http_class() { # <stderr-file> -> http=<code>, the code parsed from gh's "(HTTP nnn)" line
  local code
  code="$(grep -oE 'HTTP [0-9]{3}' "$1" | head -n 1 | grep -oE '[0-9]{3}' || true)"
  printf 'http=%s' "${code:-unknown}"
}

api_get() { # <endpoint> <outfile>
  if ! gh api -H "X-GitHub-Api-Version: ${API_VERSION}" "$1" > "$2" 2> "$WORK/gh-stderr" < /dev/null; then
    unverifiable "$(http_class "$WORK/gh-stderr")"
  fi
  if ! jq -e 'type == "object"' "$2" > /dev/null 2>&1; then unverifiable non-json; fi
}

# The normalized comparison form: the whole object minus the ignored server metadata keys, so any
# other top-level key (a new or unknown one included) takes part in the comparison. A non-array
# where an array is expected is left as-is, so a malformed live value compares unequal (mismatch)
# rather than crashing the comparison.
readonly JQ_NORM='
  def srt: if type == "array" then sort else . end;
  def safe: tostring | gsub("[^A-Za-z0-9._-]"; "?") | .[0:100];
  def norm:
    if type != "object" then . else
      del(.id, .node_id, .created_at, .updated_at, ._links, .source, .source_type)
      | if (.conditions | type) == "object" and (.conditions.workflow_path | type) == "object"
        then .conditions.workflow_path |= ((.include |= srt) | (.exclude |= ((. // []) | srt)))
        else . end
      | if (.rules | type) == "array"
        then .rules |= (map(if type == "object" and (.parameters | type) == "object"
                               and (.parameters | has("allowed_events"))
                            then .parameters.allowed_events |= srt else . end)
                        | sort_by(if type == "object" then (.type | tostring) else "" end))
        else . end
    end;'

# classify -> $WORK/findings.tsv, one "<class>\t<name>\t<id or ->\t<detail>" line per finding.
classify() {
  local id shape
  : > "$WORK/findings.tsv"
  api_get "repos/${REPO}/actions/policies?has_parents=true&per_page=100" "$WORK/list.json"
  jq -r '
    if (.total_count | type) != "number" or (.policies | type) != "array"
       or any(.policies[]; type != "object" or (.id | type) != "number"
              or (.name | type) != "string" or (.source_type | type) != "string")
    then "shape"
    elif .total_count != (.policies | length) then "count"
    else "ok" end' "$WORK/list.json" > "$WORK/shape.txt" || unverifiable internal
  shape="$(cat "$WORK/shape.txt")"
  case "$shape" in
    ok) ;;
    count) unverifiable count-mismatch ;;
    *) unverifiable non-json ;;
  esac

  jq -r '.policies[] | select(.source_type == "Repository") | .id' "$WORK/list.json" \
    > "$WORK/repo-ids.txt" || unverifiable internal
  : > "$WORK/detail-files.txt"
  while IFS= read -r id; do
    [[ "$id" =~ ^[0-9]+$ ]] || unverifiable non-json
    api_get "repos/${REPO}/actions/policies/${id}" "$WORK/detail-${id}.json"
    jq -r --argjson id "$id" 'if .id == $id and .source_type == "Repository" then "ok" else "bad" end' \
      "$WORK/detail-${id}.json" > "$WORK/detail-ok.txt" || unverifiable internal
    [[ "$(cat "$WORK/detail-ok.txt")" == ok ]] || unverifiable detail-mismatch
    printf '%s\n' "$WORK/detail-${id}.json" >> "$WORK/detail-files.txt"
  done < "$WORK/repo-ids.txt"

  if [[ -s "$WORK/detail-files.txt" ]]; then
    local -a detail_files=()
    mapfile -t detail_files < "$WORK/detail-files.txt"
    jq -s '.' "${detail_files[@]}" > "$WORK/live.json" || unverifiable internal
  else
    printf '[]\n' > "$WORK/live.json"
  fi

  jq -r --slurpfile canon "$CANONICAL" --slurpfile list "$WORK/list.json" "$JQ_NORM"'
    . as $live
    | ($canon[0].policies) as $want
    | ([$want[].name]) as $names
    | (
        ( $want[] | . as $w
          | [ $live[] | select(.name == $w.name) ] as $m
          | if ($m | length) == 0 then
              ["missing", $w.name, "-", "absent from the live policy set"]
            elif ($m | length) > 1 then
              ["duplicate-name", $w.name, "-",
               "\($m | length) live repository policies carry this name; none is written"]
            elif ($m[0] | norm) != ($w | norm) then
              ($m[0] | norm) as $l | ($w | norm) as $c
              | ["mismatch", $w.name, ($m[0].id | tostring),
                 "live differs from the canonical in: "
                 + ([($l, $c) | keys[]] | unique | map(select($l[.] != $c[.]) | safe) | join(","))]
            else empty end ),
        ( $live[] | . as $p
          | select([$names[] | select(. == $p.name)] | length == 0)
          | ["unmanaged", ($p.name | safe), ($p.id | tostring),
             "a live repository policy the canonical does not declare; never deleted automatically"] ),
        ( $list[0].policies[] | select(.source_type != "Repository")
          | ["parent", (.name | safe), (.id | tostring),
             "source_type=\(.source_type | safe): an inherited policy also governs this repository; never deleted automatically"] )
      )
    | @tsv' "$WORK/live.json" > "$WORK/findings.tsv" || unverifiable internal
}

report() {
  local class name id detail
  while IFS=$'\t' read -r class name id detail; do
    printf 'actions-event-policy: %s %s: %s\n' "$class" "$name" "$detail"
    if [[ "$MODE" == check ]]; then
      case "$class" in
        missing) printf 'actions-event-policy: would POST %s\n' "$name" ;;
        mismatch) printf 'actions-event-policy: would update %s %s\n' "$id" "$name" ;;
      esac
    fi
  done < "$WORK/findings.tsv"
}

# apply_writes -> POST every missing policy, then PUT every mismatched one. Returns the number of
# writes made via WRITES. Stops at the first failure.
WRITES=0
apply_writes() {
  local wanted class name id detail method endpoint body n=0
  local -a landed=()
  for wanted in missing mismatch; do
    while IFS=$'\t' read -r class name id detail; do
      [[ "$class" == "$wanted" ]] || continue
      n=$((n + 1))
      body="$WORK/body-${n}.json"
      jq --arg n "$name" '.policies[] | select(.name == $n)' "$CANONICAL" > "$body" || unverifiable internal
      [[ -s "$body" ]] || unverifiable internal
      if [[ "$class" == missing ]]; then
        method=POST
        endpoint="repos/${REPO}/actions/policies"
      else
        [[ "$id" =~ ^[0-9]+$ ]] || unverifiable internal
        method=PUT
        endpoint="repos/${REPO}/actions/policies/${id}"
      fi
      if ! gh api -X "$method" -H "X-GitHub-Api-Version: ${API_VERSION}" --input "$body" "$endpoint" \
           > "$WORK/write-out.json" 2> "$WORK/gh-stderr" < /dev/null; then
        if ((${#landed[@]} == 0)); then
          printf 'actions-event-policy: writes landed before the failure: none\n'
        else
          printf 'actions-event-policy: writes landed before the failure: %s\n' "${landed[*]}"
        fi
        printf 'actions-event-policy: write failed: %s %s (rerun --apply; it is idempotent)\n' "$method" "$name"
        unverifiable "$(http_class "$WORK/gh-stderr")"
      fi
      if [[ "$method" == POST ]]; then
        printf 'actions-event-policy: applied: POST %s\n' "$name"
        landed+=("POST:${name}")
      else
        printf 'actions-event-policy: applied: PUT %s %s\n' "$id" "$name"
        landed+=("PUT:${id}:${name}")
      fi
      WRITES=$((WRITES + 1))
    done < "$WORK/findings.tsv"
  done
}

# --- main -----------------------------------------------------------------------------------------
classify
report
if [[ "$MODE" == apply ]]; then
  apply_writes
  if [[ "$WRITES" -gt 0 ]]; then
    printf 'actions-event-policy: re-checking after %d write(s)\n' "$WRITES"
    classify
    report
  fi
fi
if [[ -s "$WORK/findings.tsv" ]]; then finish drift; fi
finish clean
