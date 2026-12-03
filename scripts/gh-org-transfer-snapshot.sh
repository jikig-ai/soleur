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

# Canonical absolute-path guard (byte-identical to P1a tracked copies).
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

STAGE=""
cleanup() {
  if [[ -n "${STAGE:-}" && -d "$STAGE" ]]; then
    assert_fixture_dir "$STAGE"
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

count_nonempty_lines() {
  local s="$1"
  if [[ -z "$s" ]]; then
    printf '0'
  else
    printf '%s\n' "$s" | wc -l | tr -d '[:space:]'
  fi
}

strip_trailing_slashes() {
  local p="$1"
  while [[ "$p" != "/" && "$p" == */ ]]; do
    p="${p%/}"
  done
  printf '%s' "$p"
}

assert_outside_git() {
  local target="$1"
  # Anchor relative paths to $PWD so a non-existent relative --out never collapses to '/'.
  if [[ "$target" != /* ]]; then
    target="$PWD/$target"
  fi
  local probe
  probe="$(strip_trailing_slashes "$target")"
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

extract_roster_logins() { # raw_file label -> newline-separated non-empty string logins (fails closed on null/non-string)
  local raw_file="$1" label="$2"
  unpack_bare_array "$raw_file" "$label" | jq -r '
    .[] |
    if (type != "object") or ((.login | type) != "string") or ((.login | length) == 0) then
      error("missing or non-string login in roster")
    else .login end
  '
}

hash_roster_lines() {
  local canon="$1"
  sha256_str "$canon"
}

gh_api_raw() { # out_file err_file gh-api-args...
  local out_file="$1" err_file="$2"
  shift 2
  assert_fixture_dir "$out_file"
  assert_fixture_dir "$err_file"
  local rc=0
  gh api "$@" >"$out_file" 2>"$err_file" || rc=$?
  return "$rc"
}

is_http_404_err() {
  grep -qE 'HTTP 404\b' "$1"
}

unpack_enveloped() { # raw_file key -> writes JSON array to stdout, verifies every page total_count == length
  local raw_file="$1" key="$2"
  jq -s --arg k "$key" '
    if length == 0 then error("empty response stream for " + $k) else . end |
    if any(.[]; type != "object") then error("non-object page in envelope for " + $k) else . end |
    (.[0].total_count) as $tc |
    if ($tc == null) or (($tc | type) != "number") then
      error("missing or non-numeric total_count for " + $k)
    elif any(.[]; (.total_count | type) != "number" or .total_count != $tc) then
      error("inconsistent total_count across pages for " + $k)
    else . end |
    (map(
      if (.[$k] | type) == "array" then .[$k]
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
  assert_fixture_dir "$STAGE"
  local arr_file="$STAGE/wh-arr.json"
  assert_fixture_dir "$arr_file"
  unpack_bare_array "$raw_file" "webhooks" > "$arr_file" || die2 "failed to parse webhooks array"

  local count
  count="$(jq 'length' "$arr_file")" || die2 "failed to read webhooks length"
  local out_items="$STAGE/wh-items.ndjson"
  assert_fixture_dir "$out_items"
  : > "$out_items"

  local i
  for (( i = 0; i < count; i++ )); do
    local url has_secret active events_json content_type insecure_ssl
    url="$(jq -r ".[$i].config.url | if . == null then \"\" elif type == \"string\" then . else error(\"non-string webhook url\") end" "$arr_file")" || die2 "invalid webhook url"
    has_secret="$(jq -r "((.[$i].config.secret != null) and (.[$i].config.secret != \"\"))" "$arr_file")" || die2 "invalid webhook secret field"
    active="$(jq -c ".[$i].active | if type == \"boolean\" then . else error(\"non-boolean webhook active\") end" "$arr_file")" || die2 "invalid webhook active"
    events_json="$(jq -c ".[$i].events | if type == \"array\" then sort else error(\"non-array webhook events\") end" "$arr_file")" || die2 "invalid webhook events"
    content_type="$(jq -r ".[$i].config.content_type | if . == null then \"\" elif type == \"string\" then . else error(\"non-string content_type\") end" "$arr_file")" || die2 "invalid webhook content_type"
    insecure_ssl="$(jq -c ".[$i].config.insecure_ssl" "$arr_file")" || die2 "invalid webhook insecure_ssl"

    # Greedy userinfo consumes up to the last '@' before '/', '?', or '#' so passwords containing '@' never leak.
    local parsed
    parsed="$(jq -n --arg u "$url" '
      ($u | capture("^(?<scheme>[A-Za-z][A-Za-z0-9+.-]*)://(?:(?<userinfo>[^/?#]*)@)?(?<hostport>[^/?#@]+)(?<path>[^?#]*)(?:\\?(?<query>[^#]*))?(?:#(?<fragment>.*))?$")?) as $m |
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
    ')" || die2 "failed to parse webhook url"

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
      --argjson insecure_ssl "$insecure_ssl" \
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
          insecure_ssl: $insecure_ssl,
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
  assert_fixture_dir "$out_dir"
  local dest="$out_dir/${name}.json"
  assert_fixture_dir "$dest"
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

  # Strip trailing slashes BEFORE -L check so '/path/to/symlink/' cannot bypass symlink refusal.
  out="$(strip_trailing_slashes "$out")"
  [[ -n "$out" && "$out" != "/" ]] || die2 "refusing invalid --out path: $out"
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
  out="$(cd -P "$out" && pwd -P)"
  assert_fixture_dir "$out"
  chmod u=rwx,go=,ug-s "$out"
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
  is_admin="$(jq -r 'if (.permissions | type) == "object" and (.permissions.admin | type) == "boolean" then .permissions.admin else false end' "$raw" 2>/dev/null || echo false)"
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
  }' "$raw" > "$tmp" || die2 "invalid repo payload"
  capture_surface "$out" "repo" "$tmp"

  # 2. rulesets.json (full detail per ID preserving bypass_actors, conditions, rules with strict types)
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
      bypass_actors: (if .bypass_actors == null then [] elif (.bypass_actors | type) == "array" then .bypass_actors else error("non-array bypass_actors") end),
      conditions: (if .conditions == null then {} elif (.conditions | type) == "object" then .conditions else error("non-object conditions") end),
      rules: (if .rules == null then [] elif (.rules | type) == "array" then .rules else error("non-array rules") end)
    }' "$raw" >> "$rs_items" || die2 "invalid ruleset ${rid} payload"
  done < <(jq -r '.[].id' "$rs_list")
  jq -s 'sort_by(.name, .target)' "$rs_items" > "$tmp" || die2 "failed to assemble rulesets"
  capture_surface "$out" "rulesets" "$tmp"

  # 3. environments.json (ADR-241 O0: protection_rules, deployment_branch_policy, branch_policies, env-secret names)
  rc=0; gh_api_raw "$raw" "$err" --paginate "repos/${repo}/environments" || rc=$?
  (( rc == 0 )) || die2 "failed to fetch environments: $(cat "$err")"
  local env_arr="$STAGE/envs.json"
  unpack_enveloped "$raw" "environments" > "$env_arr" || die2 "invalid environments payload"
  local env_items="$STAGE/env-items.ndjson"
  : > "$env_items"
  local env_count i
  env_count="$(jq 'length' "$env_arr")" || die2 "failed to read environments length"
  for (( i = 0; i < env_count; i++ )); do
    local env_name env_uri custom_bp bp_json sec_json
    env_name="$(jq -r ".[$i].name" "$env_arr")" || die2 "invalid env name"
    env_uri="$(jq -rn --arg e "$env_name" '$e | @uri')"
    custom_bp="$(jq -r "if (.[$i].deployment_branch_policy | type) == \"object\" then (.[$i].deployment_branch_policy.custom_branch_policies == true) else false end" "$env_arr")"

    rc=0; gh_api_raw "$raw" "$err" --paginate "repos/${repo}/environments/${env_uri}/deployment-branch-policies" || rc=$?
    if (( rc == 0 )); then
      bp_json="$(unpack_enveloped "$raw" "branch_policies")" || die2 "invalid branch_policies for env ${env_name}"
    elif is_http_404_err "$err" && [[ "$custom_bp" != "true" ]]; then
      bp_json="[]"
    else
      die2 "failed to fetch branch_policies for env ${env_name}: $(cat "$err")"
    fi

    rc=0; gh_api_raw "$raw" "$err" --paginate "repos/${repo}/environments/${env_uri}/secrets" || rc=$?
    (( rc == 0 )) || die2 "failed to fetch secrets for env ${env_name}: $(cat "$err")"
    sec_json="$(unpack_enveloped "$raw" "secrets" | jq '[.[].name] | sort')" || die2 "invalid secrets for env ${env_name}"

    jq -c --argjson bp "$bp_json" --argjson secs "$sec_json" ".[$i] | {
      name,
      protection_rules: (if .protection_rules == null then [] elif (.protection_rules | type) == \"array\" then .protection_rules else error(\"non-array protection_rules\") end),
      deployment_branch_policy: (if .deployment_branch_policy == null then null elif (.deployment_branch_policy | type) == \"object\" then .deployment_branch_policy else error(\"non-object deployment_branch_policy\") end),
      branch_policies: (\$bp | map({name, type}) | sort_by(.name, .type)),
      secret_names: \$secs
    }" "$env_arr" >> "$env_items" || die2 "failed to normalize env ${env_name}"
  done
  jq -s 'sort_by(.name)' "$env_items" > "$tmp" || die2 "failed to assemble environments"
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

  # 7. pages.json (explicit HTTP 404 vs 403/500; preserve boolean false without // null corruption)
  rc=0; gh_api_raw "$raw" "$err" "repos/${repo}/pages" || rc=$?
  if (( rc == 0 )); then
    jq '{
      enabled: true,
      cname: (if has("cname") then .cname else null end),
      https_enforced: (if has("https_enforced") then .https_enforced else null end),
      source: (if has("source") then .source else null end)
    }' "$raw" > "$tmp" || die2 "invalid pages payload"
  elif is_http_404_err "$err"; then
    printf '{"enabled":false}\n' > "$tmp"
  else
    die2 "failed to fetch pages (non-404): $(cat "$err")"
  fi
  capture_surface "$out" "pages" "$tmp"

  # 8. immutable-releases.json (explicit HTTP 404 vs non-404, preserving enabled + enforced_by_owner)
  rc=0; gh_api_raw "$raw" "$err" "repos/${repo}/immutable-releases" || rc=$?
  if (( rc == 0 )); then
    jq '{
      enabled: (if (.enabled | type) == "boolean" then .enabled else error("non-boolean enabled") end),
      enforced_by_owner: (if has("enforced_by_owner") and (.enforced_by_owner | type) == "boolean" then .enforced_by_owner else false end)
    }' "$raw" > "$tmp" || die2 "invalid immutable-releases payload"
  elif is_http_404_err "$err"; then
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
    m_canon="$(extract_roster_logins "$raw" "org-members" | canonicalize_handles_from_lines)" || die2 "invalid org member login"
    m_cnt="$(count_nonempty_lines "$m_canon")"

    rc=0; gh_api_raw "$raw" "$err" --paginate "orgs/${org}/members?role=admin" || rc=$?
    (( rc == 0 )) || die2 "failed to fetch org admins: $(cat "$err")"
    a_canon="$(extract_roster_logins "$raw" "org-admins" | canonicalize_handles_from_lines)" || die2 "invalid org admin login"
    a_cnt="$(count_nonempty_lines "$a_canon")"

    rc=0; gh_api_raw "$raw" "$err" --paginate "orgs/${org}/outside_collaborators" || rc=$?
    (( rc == 0 )) || die2 "failed to fetch outside collaborators: $(cat "$err")"
    c_canon="$(extract_roster_logins "$raw" "org-collabs" | canonicalize_handles_from_lines)" || die2 "invalid collaborator login"
    c_cnt="$(count_nonempty_lines "$c_canon")"

    rc=0; gh_api_raw "$raw" "$err" --paginate "orgs/${org}/members?filter=2fa_disabled" || rc=$?
    (( rc == 0 )) || die2 "failed to fetch 2fa_disabled members: $(cat "$err")"
    d_canon="$(extract_roster_logins "$raw" "org-2fa-disabled" | canonicalize_handles_from_lines)" || die2 "invalid 2fa-disabled login"
    d_cnt="$(count_nonempty_lines "$d_canon")"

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
      }' > "$tmp" || die2 "failed to assemble org.json"
    capture_surface "$out" "org" "$tmp"
  fi

  # Write MANIFEST.json ONLY after every required surface succeeded.
  assert_fixture_dir "$out"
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

validate_manifest() { # manifest_path -> prints "true" or "false" for has_org, exits 2 on malformed manifest
  local mpath="$1"
  jq -r --argjson sv "$SCHEMA_VERSION" '
    if (type != "object")
       or (.schema_version != $sv)
       or (.surface_count != 8)
       or ((.has_org | type) != "boolean") then
      error("malformed MANIFEST.json")
    else (.has_org | tostring) end
  ' "$mpath" 2>/dev/null
}

normalize_surface() { # file old_owner new_owner
  local file="$1" old_owner="$2" new_owner="$3"
  # Pure literal replacement via split/join (never regex gsub, which over-matches metacharacters).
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
        if ($old != "" and $new != "") then (split($old) | join($new)) else . end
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
  b_has_org="$(validate_manifest "$before/MANIFEST.json")" || die2 "invalid MANIFEST.json in --before: $before"
  a_has_org="$(validate_manifest "$after/MANIFEST.json")" || die2 "invalid MANIFEST.json in --after: $after"
  [[ "$b_has_org" == "$a_has_org" ]] || die2 "asymmetric org.json presence: before=$b_has_org after=$a_has_org"

  local old_owner="" new_owner=""
  if [[ -n "$owner_change" ]]; then
    if [[ ! "$owner_change" =~ ^([A-Za-z0-9-]+):([A-Za-z0-9-]+)$ ]]; then
      die2 "--allow-owner-change must match <owner>:<owner> with [A-Za-z0-9-]+ handles: $owner_change"
    fi
    old_owner="${BASH_REMATCH[1]}"
    new_owner="${BASH_REMATCH[2]}"
  fi

  STAGE="$(mktemp -d)" || die2 "mktemp -d failed"
  local checked=0 drifted=0 s
  local -a surfaces=("${REQUIRED_SURFACES[@]}")
  [[ "$b_has_org" == "true" ]] && surfaces+=("org")

  for s in "${surfaces[@]}"; do
    [[ -f "$before/${s}.json" ]] || die2 "missing surface ${s}.json in --before"
    [[ -f "$after/${s}.json" ]] || die2 "missing surface ${s}.json in --after"
    normalize_surface "$before/${s}.json" "$old_owner" "$new_owner" > "$STAGE/b-${s}.json" || die2 "corrupted JSON in --before/${s}.json"
    normalize_surface "$after/${s}.json" "$old_owner" "$new_owner" > "$STAGE/a-${s}.json" || die2 "corrupted JSON in --after/${s}.json"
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
  local s_has_org
  s_has_org="$(validate_manifest "$snap/MANIFEST.json")" || die2 "invalid MANIFEST.json in --snapshot: $snap"
  [[ "$s_has_org" == "true" ]] || die2 "snapshot MANIFEST.json reports has_org=false: $snap"

  local canon_admins="" rc=0
  canon_admins="$(printf '%s' "$expected_csv" | tr ',' '\n' | canonicalize_handles_from_lines)" || rc=$?
  (( rc == 0 )) || die2 "invalid handle in --expected-admins: $expected_csv"
  [[ -n "$canon_admins" ]] || die2 "--expected-admins produced empty admin roster"

  local expected_count expected_hash
  expected_count="$(count_nonempty_lines "$canon_admins")"
  expected_hash="$(hash_roster_lines "$canon_admins")"

  local org_json="$snap/org.json"
  local violations=0

  local def_perm can_create tfa_req tfa_dis all_vis_cnt actual_cnt actual_hash
  def_perm="$(jq -r '.default_repository_permission' "$org_json")" || die2 "corrupted org.json"
  can_create="$(jq -r '.members_can_create_repositories' "$org_json")" || die2 "corrupted org.json"
  tfa_req="$(jq -r '.two_factor_requirement_enabled' "$org_json")" || die2 "corrupted org.json"
  tfa_dis="$(jq -r '.two_factor_disabled_count' "$org_json")" || die2 "corrupted org.json"
  all_vis_cnt="$(jq -r '[.org_secrets[] | select(.visibility == "all")] | length' "$org_json")" || die2 "corrupted org.json"
  actual_cnt="$(jq -r '.admin_count' "$org_json")" || die2 "corrupted org.json"
  actual_hash="$(jq -r '.admin_roster_sha256' "$org_json")" || die2 "corrupted org.json"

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
