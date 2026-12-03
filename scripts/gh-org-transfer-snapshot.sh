#!/usr/bin/env bash
# Reusable read-only GitHub org/repo transfer snapshot, fail-closed diff, and org-hardening gate.
# Implements Phase A #13469 (Epic #13478, ADR-329, ADR-241 O0, ADR-340).
#
# Usage:
#   gh-org-transfer-snapshot.sh capture --repo <owner/repo> --out <dir> [--org <org>]
#   gh-org-transfer-snapshot.sh diff --before <dir> --after <dir> [--allow-owner-change <old>:<new>]
#   gh-org-transfer-snapshot.sh assert-hardened-org --snapshot <dir> --expected-admins <csv>
#
# Exit codes:
#   0  = success / empty diff / hardened org verified
#   1  = drift detected (diff) or hardening invariant violated (assert-hardened-org)
#   2  = invalid args, unsafe path, incomplete/truncated/errored capture, or missing MANIFEST.json
#   78 = refused to run under xtrace (#7797)

set -euo pipefail

# REFUSE TO RUN UNDER XTRACE (#7797) — must sit directly below `set` (Rule A).
case "$-" in
  *x*)
    printf '[FATAL] gh-org-transfer-snapshot.sh refuses to run under xtrace (#7797)\n' >&2
    exit 78
    ;;
esac

umask 077

readonly -a REQUIRED_SURFACES=(repo rulesets environments repo-secrets repo-vars webhooks pages immutable-releases)
readonly SCHEMA_VERSION=1

STAGE=""
cleanup() {
  if [[ -n "${STAGE:-}" && -d "$STAGE" ]]; then
    rm -rf "$STAGE"
  fi
}
trap cleanup EXIT

die2() {
  printf 'ERROR: %s\n' "$1" >&2
  exit 2
}

sha256_str() {
  local input="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    printf '%s' "$input" | sha256sum | awk '{print $1}'
  else
    printf '%s' "$input" | shasum -a 256 | awk '{print $1}'
  fi
}

file_mode_octal() {
  stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"
}

assert_outside_git() {
  local target="$1"
  local probe="${target%/}"
  [[ -n "$probe" ]] || probe="/"

  while [[ ! -e "$probe" ]]; do
    local parent="${probe%/*}"
    if [[ "$parent" == "$probe" || -z "$parent" ]]; then
      probe="/"
      break
    fi
    probe="$parent"
  done

  local resolved
  if [[ -d "$probe" ]]; then
    resolved="$(cd -P -- "$probe" && pwd -P)" || die2 "failed to resolve ancestor path: $probe"
  else
    local d="${probe%/*}"
    [[ -n "$d" ]] || d="/"
    resolved="$(cd -P -- "$d" && pwd -P)" || die2 "failed to resolve parent dir: $d"
  fi

  local git_rc=0
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_CEILING_DIRECTORIES \
    git -C "$resolved" rev-parse --git-dir >/dev/null 2>&1 || git_rc=$?
  if (( git_rc == 0 )); then
    die2 "refusing --out inside a git repository or .git directory: $target (resolved: $resolved)"
  fi
}

canonicalize_handles_from_lines() {
  # Reads newline-separated logins from stdin, validates ^[A-Za-z0-9-]+$,
  # lowercases, deduplicates, and sorts with LC_ALL=C.
  local line trimmed lowered
  local -a cleaned=()
  while IFS= read -r line || [[ -n "$line" ]]; do
    trimmed="$(printf '%s' "$line" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
    [[ -n "$trimmed" ]] || continue
    if [[ ! "$trimmed" =~ ^[A-Za-z0-9-]+$ ]]; then
      return 2
    fi
    lowered="$(printf '%s' "$trimmed" | tr '[:upper:]' '[:lower:]')"
    cleaned+=("$lowered")
  done
  if (( ${#cleaned[@]} == 0 )); then
    return 0
  fi
  printf '%s\n' "${cleaned[@]}" | LC_ALL=C sort -u
}

hash_roster_lines() {
  local canon="$1"
  if [[ -z "$canon" ]]; then
    sha256_str ""
  else
    sha256_str "$canon"
  fi
}

gh_api_raw() { # out_file err_file gh-api-args...
  local out_file="$1" err_file="$2"
  shift 2
  local rc=0
  gh api "$@" >"$out_file" 2>"$err_file" || rc=$?
  return "$rc"
}

unpack_enveloped() { # raw_file key -> writes JSON array to stdout, verifies non-null total_count == length
  local raw_file="$1" key="$2"
  jq -s --arg k "$key" '
    if length == 0 then error("empty response stream for " + $k) else . end |
    (.[0].total_count) as $tc |
    if ($tc == null) or (($tc | type) != "number") then
      error("missing or non-numeric total_count for " + $k)
    else . end |
    (map(
      if .[$k] == null then []
      elif (.[$k] | type) == "array" then .[$k]
      else error("expected array for " + $k + ", got " + (.[$k] | type))
      end
    ) | add // []) as $items |
    if ($items | length) != $tc then
      error("pagination count mismatch for " + $k + ": got " + (($items | length) | tostring) + ", expected total_count=" + ($tc | tostring))
    else $items end
  ' "$raw_file"
}

unpack_bare_array() { # raw_file label -> writes JSON array to stdout
  local raw_file="$1" label="$2"
  jq -s --arg l "$label" '
    if length == 0 then error("empty response stream for " + $l) else . end |
    map(
      if type == "array" then .
      else error("expected array for " + $l + ", got " + type)
      end
    ) | add // []
  ' "$raw_file"
}

sanitize_webhooks_json() { # raw_array_json_file -> sanitized JSON array on stdout
  local raw_file="$1"
  local arr_file="$STAGE/wh-arr.json"
  unpack_bare_array "$raw_file" "webhooks" > "$arr_file" || die2 "failed to parse webhooks array"

  local count
  count="$(jq 'length' "$arr_file")"
  local out_items="$STAGE/wh-items.ndjson"
  : > "$out_items"

  local i
  for (( i = 0; i < count; i++ )); do
    local url has_secret active events_json content_type
    url="$(jq -r ".[$i].config.url // \"\"" "$arr_file")"
    has_secret="$(jq -r "((.[$i].config.secret != null) and (.[$i].config.secret != \"\"))" "$arr_file")"
    active="$(jq -r ".[$i].active" "$arr_file")"
    events_json="$(jq -c ".[$i].events // [] | sort" "$arr_file")"
    content_type="$(jq -r ".[$i].config.content_type // \"\"" "$arr_file")"

    local parsed
    parsed="$(jq -n --arg u "$url" '
      ($u | capture("^(?<scheme>[A-Za-z][A-Za-z0-9+.-]*)://(?:(?<userinfo>[^/@]*)@)?(?<hostport>[^/?#]+)(?<path>[^?#]*)(?:\\?(?<query>[^#]*))?(?:#(?<fragment>.*))?$")?) as $m |
      if $m == null then
        {url_sanitized: "", userinfo: "", query: "", fragment: ""}
      else
        {
          url_sanitized: ($m.scheme + "://" + $m.hostport + ($m.path // "")),
          userinfo: ($m.userinfo // ""),
          query: ($m.query // ""),
          fragment: ($m.fragment // "")
        }
      end
    ')"

    local url_sanitized userinfo query fragment
    url_sanitized="$(jq -r '.url_sanitized' <<<"$parsed")"
    userinfo="$(jq -r '.userinfo' <<<"$parsed")"
    query="$(jq -r '.query' <<<"$parsed")"
    fragment="$(jq -r '.fragment' <<<"$parsed")"

    local ui_hash="" q_hash="" f_hash=""
    [[ -n "$userinfo" ]] && ui_hash="$(sha256_str "$userinfo")"
    [[ -n "$query" ]] && q_hash="$(sha256_str "$query")"
    [[ -n "$fragment" ]] && f_hash="$(sha256_str "$fragment")"

    jq -n \
      --argjson active "$active" \
      --argjson events "$events_json" \
      --arg url_sanitized "$url_sanitized" \
      --arg content_type "$content_type" \
      --argjson has_secret "$has_secret" \
      --arg ui_hash "$ui_hash" \
      --arg q_hash "$q_hash" \
      --arg f_hash "$f_hash" \
      '{
        active: $active,
        events: $events,
        config: {
          url_sanitized: $url_sanitized,
          content_type: $content_type,
          has_secret: $has_secret,
          userinfo_sha256: (if $ui_hash == "" then null else $ui_hash end),
          query_sha256: (if $q_hash == "" then null else $q_hash end),
          fragment_sha256: (if $f_hash == "" then null else $f_hash end)
        }
      }' >> "$out_items"
  done

  jq -s 'sort_by(.config.url_sanitized, (.events | join(",")))' "$out_items"
}

capture_surface() { # out_dir name content_file
  local out_dir="$1" name="$2" src="$3"
  local dest="$out_dir/${name}.json"
  jq -S . "$src" > "$dest" || die2 "failed to write surface ${name}.json"
  chmod 0600 "$dest"
}

cmd_capture() {
  local repo="" out="" org=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --repo) [[ $# -ge 2 ]] || die2 "--repo requires a value"; repo="$2"; shift 2 ;;
      --out)  [[ $# -ge 2 ]] || die2 "--out requires a value"; out="$2"; shift 2 ;;
      --org)  [[ $# -ge 2 ]] || die2 "--org requires a value"; org="$2"; shift 2 ;;
      *) die2 "unknown capture flag: $1" ;;
    esac
  done
  [[ -n "$repo" && "$repo" == */* ]] || die2 "capture requires --repo <owner/repo>"
  [[ -n "$out" ]] || die2 "capture requires --out <dir>"

  # Refuse symlink, pre-existing non-empty dir, or anything inside git worktree / .git dir.
  [[ ! -L "$out" ]] || die2 "refusing symlink --out: $out"
  if [[ -e "$out" ]]; then
    [[ -d "$out" ]] || die2 "--out exists and is not a directory: $out"
    if [[ -n "$(ls -A "$out" 2>/dev/null)" ]]; then
      die2 "refusing pre-existing non-empty --out directory: $out"
    fi
  fi
  assert_outside_git "$out"

  STAGE="$(mktemp -d)" || die2 "mktemp -d failed"
  mkdir -p "$out"
  chmod 0700 "$out"
  local mode
  mode="$(file_mode_octal "$out")"
  [[ "$mode" == "700" ]] || die2 "expected mode 700 on $out, got $mode"
  # Re-verify after mkdir -p to close TOCTOU.
  assert_outside_git "$out"

  local raw="$STAGE/raw.json" err="$STAGE/err.txt" tmp="$STAGE/surface.json" rc=0

  # 1. repo.json + admin permission gate
  rc=0; gh_api_raw "$raw" "$err" "repos/${repo}" || rc=$?
  (( rc == 0 )) || die2 "failed to fetch repos/${repo}: $(cat "$err")"
  local is_admin
  is_admin="$(jq -r '.permissions.admin // false' "$raw" 2>/dev/null || echo false)"
  [[ "$is_admin" == "true" ]] || die2 "admin permission required on ${repo} (.permissions.admin != true)"
  jq '{
    full_name,
    default_branch,
    visibility,
    allow_auto_merge,
    delete_branch_on_merge,
    allow_squash_merge,
    allow_merge_commit,
    allow_rebase_merge,
    permissions
  }' "$raw" > "$tmp"
  capture_surface "$out" "repo" "$tmp"

  # 2. rulesets.json (full detail per ID preserving bypass_actors, conditions, rules)
  rc=0; gh_api_raw "$raw" "$err" --paginate "repos/${repo}/rulesets" || rc=$?
  (( rc == 0 )) || die2 "failed to fetch rulesets: $(cat "$err")"
  local rs_list="$STAGE/rs-list.json"
  unpack_bare_array "$raw" "rulesets" > "$rs_list" || die2 "invalid rulesets payload"
  local rs_items="$STAGE/rs-items.ndjson"
  : > "$rs_items"
  local rid
  while IFS= read -r rid; do
    [[ -n "$rid" ]] || continue
    rc=0; gh_api_raw "$raw" "$err" "repos/${repo}/rulesets/${rid}" || rc=$?
    (( rc == 0 )) || die2 "failed to fetch ruleset ${rid}: $(cat "$err")"
    jq -c '{
      name,
      target,
      enforcement,
      bypass_actors: (.bypass_actors // []),
      conditions: (.conditions // {}),
      rules: (.rules // [])
    }' "$raw" >> "$rs_items"
  done < <(jq -r '.[].id' "$rs_list")
  jq -s 'sort_by(.name)' "$rs_items" > "$tmp"
  capture_surface "$out" "rulesets" "$tmp"

  # 3. environments.json (ADR-241 O0: protection_rules, deployment_branch_policy, branch_policies, env-secret names)
  rc=0; gh_api_raw "$raw" "$err" --paginate "repos/${repo}/environments" || rc=$?
  (( rc == 0 )) || die2 "failed to fetch environments: $(cat "$err")"
  local env_arr="$STAGE/envs.json"
  unpack_enveloped "$raw" "environments" > "$env_arr" || die2 "invalid environments payload"
  local env_items="$STAGE/env-items.ndjson"
  : > "$env_items"
  local env_count i
  env_count="$(jq 'length' "$env_arr")"
  for (( i = 0; i < env_count; i++ )); do
    local env_name env_uri bp_json sec_json
    env_name="$(jq -r ".[$i].name" "$env_arr")"
    env_uri="$(jq -rn --arg e "$env_name" '$e | @uri')"

    rc=0; gh_api_raw "$raw" "$err" --paginate "repos/${repo}/environments/${env_uri}/deployment-branch-policies" || rc=$?
    if (( rc == 0 )); then
      bp_json="$(unpack_enveloped "$raw" "branch_policies")" || die2 "invalid branch_policies for env ${env_name}"
    elif grep -qF "404" "$err"; then
      bp_json="[]"
    else
      die2 "failed to fetch branch_policies for env ${env_name}: $(cat "$err")"
    fi

    rc=0; gh_api_raw "$raw" "$err" --paginate "repos/${repo}/environments/${env_uri}/secrets" || rc=$?
    (( rc == 0 )) || die2 "failed to fetch secrets for env ${env_name}: $(cat "$err")"
    sec_json="$(unpack_enveloped "$raw" "secrets" | jq '[.[].name] | sort')" || die2 "invalid secrets for env ${env_name}"

    jq -c --argjson bp "$bp_json" --argjson secs "$sec_json" ".[$i] | {
      name,
      protection_rules: (.protection_rules // []),
      deployment_branch_policy: (.deployment_branch_policy // null),
      branch_policies: (\$bp | map({name, type}) | sort_by(.name, .type)),
      secret_names: \$secs
    }" "$env_arr" >> "$env_items"
  done
  jq -s 'sort_by(.name)' "$env_items" > "$tmp"
  capture_surface "$out" "environments" "$tmp"

  # 4. repo-secrets.json (names only)
  rc=0; gh_api_raw "$raw" "$err" --paginate "repos/${repo}/actions/secrets" || rc=$?
  (( rc == 0 )) || die2 "failed to fetch repo secrets: $(cat "$err")"
  unpack_enveloped "$raw" "secrets" | jq '[.[].name] | sort' > "$tmp" || die2 "invalid repo secrets payload"
  capture_surface "$out" "repo-secrets" "$tmp"

  # 5. repo-vars.json (names + values)
  rc=0; gh_api_raw "$raw" "$err" --paginate "repos/${repo}/actions/variables" || rc=$?
  (( rc == 0 )) || die2 "failed to fetch repo variables: $(cat "$err")"
  unpack_enveloped "$raw" "variables" | jq '[.[] | {name, value}] | sort_by(.name)' > "$tmp" || die2 "invalid repo variables payload"
  capture_surface "$out" "repo-vars" "$tmp"

  # 6. webhooks.json (sanitized: no plaintext userinfo, query, fragment, or config.secret)
  rc=0; gh_api_raw "$raw" "$err" --paginate "repos/${repo}/hooks" || rc=$?
  (( rc == 0 )) || die2 "failed to fetch webhooks: $(cat "$err")"
  sanitize_webhooks_json "$raw" > "$tmp"
  capture_surface "$out" "webhooks" "$tmp"

  # 7. pages.json (explicit 404 vs 403/500)
  rc=0; gh_api_raw "$raw" "$err" "repos/${repo}/pages" || rc=$?
  if (( rc == 0 )); then
    jq '{enabled: true, cname: (.cname // null), https_enforced: (.https_enforced // null), source: (.source // null)}' "$raw" > "$tmp"
  elif grep -qF "404" "$err"; then
    printf '{"enabled":false}\n' > "$tmp"
  else
    die2 "failed to fetch pages (non-404): $(cat "$err")"
  fi
  capture_surface "$out" "pages" "$tmp"

  # 8. immutable-releases.json (explicit 404 vs non-404, preserving enabled + enforced_by_owner)
  rc=0; gh_api_raw "$raw" "$err" "repos/${repo}/immutable-releases" || rc=$?
  if (( rc == 0 )); then
    jq '{enabled: (.enabled // false), enforced_by_owner: (.enforced_by_owner // false)}' "$raw" > "$tmp"
  elif grep -qF "404" "$err"; then
    printf '{"enabled":false,"enforced_by_owner":false}\n' > "$tmp"
  else
    die2 "failed to fetch immutable-releases (non-404): $(cat "$err")"
  fi
  capture_surface "$out" "immutable-releases" "$tmp"

  # 9. Optional org.json (minimized: counts + SHA-256 hashes of canonicalized rosters; zero raw logins)
  local has_org=false
  if [[ -n "$org" ]]; then
    has_org=true
    rc=0; gh_api_raw "$raw" "$err" "orgs/${org}" || rc=$?
    (( rc == 0 )) || die2 "failed to fetch orgs/${org}: $(cat "$err")"
    local org_meta="$STAGE/org-meta.json"
    cp "$raw" "$org_meta"

    rc=0; gh_api_raw "$raw" "$err" --paginate "orgs/${org}/actions/secrets" || rc=$?
    (( rc == 0 )) || die2 "failed to fetch org secrets: $(cat "$err")"
    local org_secs
    org_secs="$(unpack_enveloped "$raw" "secrets" | jq '[.[] | {name, visibility}] | sort_by(.name)')" || die2 "invalid org secrets payload"

    local m_canon a_canon c_canon d_canon
    local m_cnt a_cnt c_cnt d_cnt

    rc=0; gh_api_raw "$raw" "$err" --paginate "orgs/${org}/members" || rc=$?
    (( rc == 0 )) || die2 "failed to fetch org members: $(cat "$err")"
    m_canon="$(unpack_bare_array "$raw" "org-members" | jq -r '.[].login' | canonicalize_handles_from_lines)" || die2 "invalid org member login"
    m_cnt="$([[ -z "$m_canon" ]] && echo 0 || printf '%s\n' "$m_canon" | wc -l | tr -d ' ')"

    rc=0; gh_api_raw "$raw" "$err" --paginate "orgs/${org}/members?role=admin" || rc=$?
    (( rc == 0 )) || die2 "failed to fetch org admins: $(cat "$err")"
    a_canon="$(unpack_bare_array "$raw" "org-admins" | jq -r '.[].login' | canonicalize_handles_from_lines)" || die2 "invalid org admin login"
    a_cnt="$([[ -z "$a_canon" ]] && echo 0 || printf '%s\n' "$a_canon" | wc -l | tr -d ' ')"

    rc=0; gh_api_raw "$raw" "$err" --paginate "orgs/${org}/outside_collaborators" || rc=$?
    (( rc == 0 )) || die2 "failed to fetch outside collaborators: $(cat "$err")"
    c_canon="$(unpack_bare_array "$raw" "org-collabs" | jq -r '.[].login' | canonicalize_handles_from_lines)" || die2 "invalid collaborator login"
    c_cnt="$([[ -z "$c_canon" ]] && echo 0 || printf '%s\n' "$c_canon" | wc -l | tr -d ' ')"

    rc=0; gh_api_raw "$raw" "$err" --paginate "orgs/${org}/members?filter=2fa_disabled" || rc=$?
    (( rc == 0 )) || die2 "failed to fetch 2fa_disabled members: $(cat "$err")"
    d_canon="$(unpack_bare_array "$raw" "org-2fa-disabled" | jq -r '.[].login' | canonicalize_handles_from_lines)" || die2 "invalid 2fa-disabled login"
    d_cnt="$([[ -z "$d_canon" ]] && echo 0 || printf '%s\n' "$d_canon" | wc -l | tr -d ' ')"

    jq -n \
      --slurpfile meta "$org_meta" \
      --argjson org_secrets "$org_secs" \
      --argjson member_count "$m_cnt" \
      --arg member_roster_sha256 "$(hash_roster_lines "$m_canon")" \
      --argjson admin_count "$a_cnt" \
      --arg admin_roster_sha256 "$(hash_roster_lines "$a_canon")" \
      --argjson outside_collaborator_count "$c_cnt" \
      --arg outside_collaborator_roster_sha256 "$(hash_roster_lines "$c_canon")" \
      --argjson two_factor_disabled_count "$d_cnt" \
      --arg two_factor_disabled_roster_sha256 "$(hash_roster_lines "$d_canon")" \
      '{
        login: $meta[0].login,
        default_repository_permission: $meta[0].default_repository_permission,
        members_can_create_repositories: $meta[0].members_can_create_repositories,
        two_factor_requirement_enabled: $meta[0].two_factor_requirement_enabled,
        org_secrets: $org_secrets,
        member_count: $member_count,
        member_roster_sha256: $member_roster_sha256,
        admin_count: $admin_count,
        admin_roster_sha256: $admin_roster_sha256,
        outside_collaborator_count: $outside_collaborator_count,
        outside_collaborator_roster_sha256: $outside_collaborator_roster_sha256,
        two_factor_disabled_count: $two_factor_disabled_count,
        two_factor_disabled_roster_sha256: $two_factor_disabled_roster_sha256
      }' > "$tmp"
    capture_surface "$out" "org" "$tmp"
  fi

  # Write MANIFEST.json ONLY after every required surface succeeded.
  local ts
  ts="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  jq -n \
    --argjson schema_version "$SCHEMA_VERSION" \
    --argjson surface_count "${#REQUIRED_SURFACES[@]}" \
    --argjson has_org "$has_org" \
    --arg repo "$repo" \
    --arg org "$org" \
    --arg captured_at "$ts" \
    '{
      schema_version: $schema_version,
      surface_count: $surface_count,
      has_org: $has_org,
      repo: $repo,
      org: (if $org == "" then null else $org end),
      captured_at: $captured_at
    }' > "$out/MANIFEST.json"
  chmod 0600 "$out/MANIFEST.json"

  printf 'CAPTURED: %s (%d repo surfaces, has_org=%s) -> %s\n' "$repo" "${#REQUIRED_SURFACES[@]}" "$has_org" "$out"
}

normalize_surface() { # file old_owner new_owner
  local file="$1" old_owner="$2" new_owner="$3"
  jq -S --arg old "$old_owner" --arg new "$new_owner" '
    def norm:
      if type == "object" then
        with_entries(
          select(.key | IN("created_at","updated_at","id","node_id","url","html_url") | not)
          | .value |= norm
        )
      elif type == "array" then
        map(norm)
      elif type == "string" then
        if ($old != "" and $new != "") then gsub($old; $new) else . end
      else .
      end;
    norm
  ' "$file"
}

cmd_diff() {
  local before="" after="" owner_change=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --before) [[ $# -ge 2 ]] || die2 "--before requires a value"; before="$2"; shift 2 ;;
      --after)  [[ $# -ge 2 ]] || die2 "--after requires a value"; after="$2"; shift 2 ;;
      --allow-owner-change) [[ $# -ge 2 ]] || die2 "--allow-owner-change requires old:new"; owner_change="$2"; shift 2 ;;
      *) die2 "unknown diff flag: $1" ;;
    esac
  done
  [[ -n "$before" && -n "$after" ]] || die2 "diff requires --before <dir> and --after <dir>"
  [[ -f "$before/MANIFEST.json" ]] || die2 "missing MANIFEST.json in --before: $before"
  [[ -f "$after/MANIFEST.json" ]] || die2 "missing MANIFEST.json in --after: $after"

  # Fail closed if REQUIRED_SURFACES census is empty or truncated.
  (( ${#REQUIRED_SURFACES[@]} == 8 )) || die2 "vacuous REQUIRED_SURFACES count: expected 8, got ${#REQUIRED_SURFACES[@]}"

  local b_has_org a_has_org
  b_has_org="$(jq -r '.has_org' "$before/MANIFEST.json")"
  a_has_org="$(jq -r '.has_org' "$after/MANIFEST.json")"
  [[ "$b_has_org" == "$a_has_org" ]] || die2 "asymmetric org.json presence: before=$b_has_org after=$a_has_org"

  local old_owner="" new_owner=""
  if [[ -n "$owner_change" ]]; then
    [[ "$owner_change" == *:* ]] || die2 "--allow-owner-change must be <old>:<new>"
    old_owner="${owner_change%%:*}"
    new_owner="${owner_change#*:}"
    [[ -n "$old_owner" && -n "$new_owner" ]] || die2 "--allow-owner-change must have non-empty old and new"
  fi

  STAGE="$(mktemp -d)" || die2 "mktemp -d failed"
  local checked=0 drifted=0 s
  local -a surfaces=("${REQUIRED_SURFACES[@]}")
  [[ "$b_has_org" == "true" ]] && surfaces+=("org")

  for s in "${surfaces[@]}"; do
    [[ -f "$before/${s}.json" ]] || die2 "missing surface ${s}.json in --before"
    [[ -f "$after/${s}.json" ]] || die2 "missing surface ${s}.json in --after"
    normalize_surface "$before/${s}.json" "$old_owner" "$new_owner" > "$STAGE/b-${s}.json"
    normalize_surface "$after/${s}.json" "$old_owner" "$new_owner" > "$STAGE/a-${s}.json"
    if [[ "$s" != "org" ]]; then
      checked=$((checked + 1))
    fi
    if ! diff -u "$STAGE/b-${s}.json" "$STAGE/a-${s}.json" > "$STAGE/d-${s}.diff"; then
      printf 'DRIFT: %s\n' "$s"
      cat "$STAGE/d-${s}.diff"
      drifted=$((drifted + 1))
    fi
  done

  (( checked == 8 )) || die2 "checked surface count mismatch: got $checked, expected 8"
  if (( drifted > 0 )); then
    printf 'FAIL: drift detected across %d surface(s)\n' "$drifted"
    exit 1
  fi
  printf 'PASS: empty diff across %d repo surfaces\n' "$checked"
  exit 0
}

cmd_assert_hardened_org() {
  local snap="" expected_csv=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --snapshot) [[ $# -ge 2 ]] || die2 "--snapshot requires a value"; snap="$2"; shift 2 ;;
      --expected-admins) [[ $# -ge 2 ]] || die2 "--expected-admins requires a CSV value"; expected_csv="$2"; shift 2 ;;
      *) die2 "unknown assert-hardened-org flag: $1" ;;
    esac
  done
  [[ -n "$snap" ]] || die2 "assert-hardened-org requires --snapshot <dir>"
  [[ -n "$expected_csv" ]] || die2 "assert-hardened-org requires --expected-admins <csv>"
  [[ -f "$snap/MANIFEST.json" && -f "$snap/org.json" ]] || die2 "snapshot missing MANIFEST.json or org.json: $snap"

  local canon_admins="" rc=0
  canon_admins="$(printf '%s' "$expected_csv" | tr ',' '\n' | canonicalize_handles_from_lines)" || rc=$?
  (( rc == 0 )) || die2 "invalid handle in --expected-admins: $expected_csv"
  [[ -n "$canon_admins" ]] || die2 "--expected-admins produced empty admin roster"

  local expected_count expected_hash
  expected_count="$(printf '%s\n' "$canon_admins" | wc -l | tr -d ' ')"
  expected_hash="$(hash_roster_lines "$canon_admins")"

  local org_json="$snap/org.json"
  local violations=0

  local def_perm can_create tfa_req tfa_dis all_vis_cnt actual_cnt actual_hash
  def_perm="$(jq -r '.default_repository_permission' "$org_json")"
  can_create="$(jq -r '.members_can_create_repositories' "$org_json")"
  tfa_req="$(jq -r '.two_factor_requirement_enabled' "$org_json")"
  tfa_dis="$(jq -r '.two_factor_disabled_count' "$org_json")"
  all_vis_cnt="$(jq -r '[.org_secrets[] | select(.visibility == "all")] | length' "$org_json")"
  actual_cnt="$(jq -r '.admin_count' "$org_json")"
  actual_hash="$(jq -r '.admin_roster_sha256' "$org_json")"

  if [[ "$def_perm" != "none" ]]; then
    printf 'VIOLATION: default_repository_permission=%s (want none)\n' "$def_perm"
    violations=$((violations + 1))
  fi
  if [[ "$can_create" != "false" ]]; then
    printf 'VIOLATION: members_can_create_repositories=%s (want false)\n' "$can_create"
    violations=$((violations + 1))
  fi
  if [[ "$tfa_req" != "true" ]]; then
    printf 'VIOLATION: two_factor_requirement_enabled=%s (want true)\n' "$tfa_req"
    violations=$((violations + 1))
  fi
  if [[ "$tfa_dis" != "0" ]]; then
    printf 'VIOLATION: two_factor_disabled_count=%s (want 0)\n' "$tfa_dis"
    violations=$((violations + 1))
  fi
  if [[ "$all_vis_cnt" != "0" ]]; then
    printf 'VIOLATION: org_secrets with visibility=all count=%s (want 0)\n' "$all_vis_cnt"
    violations=$((violations + 1))
  fi
  if [[ "$actual_cnt" != "$expected_count" || "$actual_hash" != "$expected_hash" ]]; then
    printf 'VIOLATION: admin roster mismatch (count=%s want=%s, hash=%s want=%s)\n' \
      "$actual_cnt" "$expected_count" "$actual_hash" "$expected_hash"
    violations=$((violations + 1))
  fi

  if (( violations > 0 )); then
    printf 'FAIL: org hardening check failed with %d violation(s)\n' "$violations"
    exit 1
  fi
  printf 'PASS: org hardened (6/6 Art. 32 invariants verified, admin_count=%s)\n' "$actual_cnt"
  exit 0
}

subcmd="${1:-}"
[[ -n "$subcmd" ]] || die2 "usage: $0 <capture|diff|assert-hardened-org> [options]"
shift

case "$subcmd" in
  capture) cmd_capture "$@" ;;
  diff) cmd_diff "$@" ;;
  assert-hardened-org) cmd_assert_hardened_org "$@" ;;
  *) die2 "unknown subcommand: $subcmd" ;;
esac
