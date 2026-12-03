#!/usr/bin/env bash
# Guard & unit test suite for scripts/gh-org-transfer-snapshot.sh (Ref #13469, #13478).
#
# Drives capture, diff, and assert-hardened-org against a PATH-shimmed `gh` stub with all
# ambient GitHub/Doppler credentials cleared and isolated GH_CONFIG_DIR so no test or mutation
# can reach live APIs. All fixtures use purely synthesized handles (cq-test-fixtures-synthesized-only).

set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

# Clear ambient credentials so a broken stub can never contact live APIs (2026-05-04 learning).
unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN GH_HOST
for _k in $(env | awk -F= '/^DOPPLER_/ {print $1}'); do
  unset "$_k"
done

DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd -P "$DIR/.." && pwd -P)"
SUT="$REPO_ROOT/scripts/gh-org-transfer-snapshot.sh"

# Owning EXIT trap placed before sourcing any helper (lint-trap-tempfile-ownership).
SANDBOX="$(mktemp -d)" || { printf 'FATAL: mktemp -d failed\n' >&2; exit 2; }
trap 'chmod -R u+w "$SANDBOX" 2>/dev/null; rm -rf "$SANDBOX"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

export GH_CONFIG_DIR="$SANDBOX/empty-gh-config"
mkdir -p "$GH_CONFIG_DIR"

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
assert_fixture_dir "$SANDBOX"

CASES=0
PASSES=0
FAILS=0
declare -a FAILURES=()

pass() {
  PASSES=$((PASSES + 1))
  printf '  PASS: %s\n' "$1"
}
fail() {
  FAILS=$((FAILS + 1))
  FAILURES+=("$1")
  printf '  FAIL: %s\n' "$1"
  [[ $# -lt 2 ]] || printf '        %s\n' "$2"
}
check_eq() { # name expected actual
  CASES=$((CASES + 1))
  if [[ "$2" == "$3" ]]; then
    pass "$1"
  else
    fail "$1" "expected [$2] got [$3]"
  fi
}
check_has() { # name needle haystack
  CASES=$((CASES + 1))
  if grep -qF -- "$2" <<<"$3"; then
    pass "$1"
  else
    fail "$1" "missing [$2] in output"
  fi
}
check_lacks() { # name needle haystack
  CASES=$((CASES + 1))
  if ! grep -qF -- "$2" <<<"$3"; then
    pass "$1"
  else
    fail "$1" "unexpected [$2] found in output"
  fi
}

# Instrument self-test (ADR-193 / guard-vacuity-floor): drive pass() and fail() once and verify both move.
_sp="$PASSES" _sf="$FAILS"
pass "self-test-pass" >/dev/null
fail "self-test-fail" >/dev/null
if (( PASSES != _sp + 1 || FAILS != _sf + 1 || ${#FAILURES[@]} != 1 )); then
  printf 'FATAL: verdict helper self-test failed\n' >&2
  exit 1
fi
PASSES="$_sp" FAILS="$_sf" FAILURES=()

if [[ ! -x "$SUT" ]]; then
  printf '  FAIL: sut-exists-and-executable (%s)\n' "$SUT"
  exit 1
fi

# Build PATH-shimmed `gh` stub.
STUBS="$SANDBOX/stubs"
assert_fixture_dir "$STUBS"
mkdir -p "$STUBS"
cat > "$STUBS/gh" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
printf 'gh %s\n' "$*" >> "${STUB_CALLS:-/dev/null}"
[[ "${1:-}" == "api" ]] || { echo "unexpected gh subcommand: $*" >&2; exit 64; }
shift

endpoint=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --paginate|-i|--include) shift ;;
    -H|--header|-X|--method) shift 2 ;;
    *) endpoint="$1"; shift ;;
  esac
done

case "$endpoint" in
  repos/*/soleur)
    if [[ "${STUB_ADMIN:-true}" != "true" ]]; then
      printf '{"full_name":"%s","default_branch":"main","visibility":"public","allow_auto_merge":true,"delete_branch_on_merge":true,"allow_squash_merge":true,"permissions":{"admin":false,"push":true,"pull":true}}\n' "${endpoint#repos/}"
      exit 0
    fi
    owner="${endpoint#repos/}"; owner="${owner%/soleur}"
    printf '{"id":%s,"node_id":"R_%s","full_name":"%s/soleur","html_url":"https://github.com/%s/soleur","url":"https://api.github.com/repos/%s/soleur","default_branch":"main","visibility":"public","allow_auto_merge":true,"delete_branch_on_merge":true,"allow_squash_merge":true,"created_at":"2026-01-01T00:00:00Z","updated_at":"%s","permissions":{"admin":true,"push":true,"pull":true}}\n' \
      "${STUB_REPO_ID:-101}" "$owner" "$owner" "$owner" "$owner" "${STUB_UPDATED_AT:-2026-12-01T00:00:00Z}"
    ;;
  repos/*/soleur/rulesets)
    if [[ "${STUB_RULESETS_ERR:-0}" != 0 ]]; then
      echo "HTTP 500: Internal Server Error" >&2; exit 1
    fi
    rid1="${STUB_RULESET_ID_1:-14145388}"
    rid2="${STUB_RULESET_ID_2:-13304872}"
    printf '[{"id":%s,"name":"main-protection"},{"id":%s,"name":"tag-protection"}]\n' "$rid1" "$rid2"
    ;;
  repos/*/soleur/rulesets/*)
    rid="${endpoint##*/}"
    if [[ "$rid" == "${STUB_RULESET_ID_1:-14145388}" ]]; then
      bypass='[{"actor_id":1,"actor_type":"RepositoryRole","bypass_mode":"always"}]'
      [[ -n "${STUB_RULESET_BYPASS+x}" ]] && bypass="$STUB_RULESET_BYPASS"
      printf '{"id":%s,"node_id":"RS_1","name":"main-protection","enforcement":"active","target":"branch","updated_at":"%s","bypass_actors":%s,"conditions":{"ref_name":{"include":["~DEFAULT_BRANCH"],"exclude":[]}},"rules":[{"type":"pull_request"}]}\n' \
        "$rid" "${STUB_UPDATED_AT:-2026-12-01T00:00:00Z}" "$bypass"
    else
      printf '{"id":%s,"node_id":"RS_2","name":"tag-protection","enforcement":"active","target":"tag","updated_at":"%s","bypass_actors":[],"conditions":{"ref_name":{"include":["refs/tags/v*"],"exclude":[]}},"rules":[{"type":"deletion"}]}\n' \
        "$rid" "${STUB_UPDATED_AT:-2026-12-01T00:00:00Z}"
    fi
    ;;
  repos/*/soleur/environments)
    if [[ "${STUB_ENV_FALSE:-0}" == 1 ]]; then
      printf '{"total_count":1,"environments":false}\n'
      exit 0
    fi
    if [[ "${STUB_ENV_NO_TOTAL:-0}" == 1 ]]; then
      printf '{"environments":[{"name":"infra-privileged"}]}\n'
      exit 0
    fi
    printf '{"total_count":2,"environments":[{"id":1,"name":"infra-privileged","url":"https://api.github.com/repos/%s/environments/infra-privileged","updated_at":"%s","protection_rules":[{"type":"required_reviewers","reviewers":[{"type":"User","reviewer":{"id":10,"login":"reviewer-alpha"}}]}],"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}]}\n' \
      "${endpoint#repos/}" "${STUB_UPDATED_AT:-2026-12-01T00:00:00Z}"
    printf '{"total_count":2,"environments":[{"id":2,"name":"prod / eu","url":"https://api.github.com/repos/%s/environments/prod%%20%%2F%%20eu","updated_at":"%s","protection_rules":[],"deployment_branch_policy":{"protected_branches":true,"custom_branch_policies":false}}]}\n' \
      "${endpoint#repos/}" "${STUB_UPDATED_AT:-2026-12-01T00:00:00Z}"
    ;;
  repos/*/soleur/environments/infra-privileged/deployment-branch-policies)
    if [[ "${STUB_DROP_MAIN_POLICY:-0}" == 1 ]]; then
      printf '{"total_count":0,"branch_policies":[]}\n'
    elif [[ "${STUB_BP_404:-0}" == 1 ]]; then
      echo "gh: Not Found (HTTP 404)" >&2; exit 1
    else
      printf '{"total_count":1,"branch_policies":[{"id":99,"name":"main","type":"branch"}]}\n'
    fi
    ;;
  repos/*/soleur/environments/prod%20%2F%20eu/deployment-branch-policies)
    printf '{"total_count":0,"branch_policies":[]}\n'
    ;;
  repos/*/soleur/environments/infra-privileged/secrets)
    if [[ "${STUB_ENV_SECRET_DRIFT:-0}" == 1 ]]; then
      printf '{"total_count":2,"secrets":[{"name":"SEC_A","updated_at":"2026-12-01T00:00:00Z"},{"name":"SEC_DRIFT","updated_at":"2026-12-01T00:00:00Z"}]}\n'
    else
      printf '{"total_count":2,"secrets":[{"name":"SEC_A","updated_at":"2026-12-01T00:00:00Z"},{"name":"SEC_B","updated_at":"2026-12-01T00:00:00Z"}]}\n'
    fi
    ;;
  repos/*/soleur/environments/prod%20%2F%20eu/secrets)
    printf '{"total_count":0,"secrets":[]}\n'
    ;;
  repos/*/soleur/actions/secrets)
    if [[ "${STUB_SECRETS_TRUNCATED:-0}" == 1 ]]; then
      printf '{"total_count":3,"secrets":[{"name":"REPO_SEC_1","updated_at":"2026-12-01T00:00:00Z"}]}\n'
      exit 0
    fi
    printf '{"total_count":2,"secrets":[{"name":"REPO_SEC_2","updated_at":"2026-12-01T00:00:00Z"}]}\n'
    printf '{"total_count":2,"secrets":[{"name":"REPO_SEC_1","updated_at":"2026-12-01T00:00:00Z"}]}\n'
    ;;
  repos/*/soleur/actions/variables)
    printf '{"total_count":2,"variables":[{"name":"VAR_B","value":"two","updated_at":"2026-12-01T00:00:00Z"},{"name":"VAR_A","value":"one","updated_at":"2026-12-01T00:00:00Z"}]}\n'
    ;;
  repos/*/soleur/hooks)
    # Two webhooks: one with '@' inside password + query + fragment + secret, one plain URL
    printf '[{"id":55,"active":true,"events":["push"],"config":{"url":"https://user:p@ssword@example.test:8443/hook?token=secret123#fragval","content_type":"json","insecure_ssl":"0","secret":"********"},"updated_at":"2026-12-01T00:00:00Z"},{"id":56,"active":true,"events":["issues"],"config":{"url":"https://plain.example.test/events","content_type":"json","insecure_ssl":"0"},"updated_at":"2026-12-01T00:00:00Z"}]\n'
    ;;
  repos/*/soleur/pages)
    case "${STUB_PAGES_MODE:-404}" in
      404) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
      403) echo "gh: Forbidden (HTTP 403)" >&2; exit 1 ;;
      500-with-404-id) echo "gh: Internal Server Error (HTTP 500, req-404-xyz)" >&2; exit 1 ;;
      200-false-https) printf '{"cname":"docs.soleur.ai","status":"built","https_enforced":false,"source":{"branch":"gh-pages","path":"/"}}\n' ;;
      200) printf '{"cname":"docs.soleur.ai","status":"built","https_enforced":true,"source":{"branch":"gh-pages","path":"/"}}\n' ;;
    esac
    ;;
  repos/*/soleur/immutable-releases)
    case "${STUB_IMMUTABLE_MODE:-200}" in
      200) printf '{"enabled":true,"enforced_by_owner":false}\n' ;;
      404) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
      500) echo "gh: Internal Server Error (HTTP 500)" >&2; exit 1 ;;
    esac
    ;;
  orgs/*)
    case "$endpoint" in
      orgs/*/actions/secrets)
        vis="${STUB_ORG_SECRET_VIS:-selected}"
        printf '{"total_count":2,"secrets":[{"name":"ORG_SEC_OK","visibility":"selected"},{"name":"ORG_SEC_2","visibility":"%s"}]}\n' "$vis"
        ;;
      orgs/*/members?role=admin*)
        val='[{"login":"Admin-Alpha"},{"login":"admin-beta"}]'
        [[ -n "${STUB_ORG_ADMINS+x}" ]] && val="$STUB_ORG_ADMINS"
        printf '%s\n' "$val"
        ;;
      orgs/*/members?filter=2fa_disabled*)
        val='[]'
        [[ -n "${STUB_ORG_2FA_DISABLED+x}" ]] && val="$STUB_ORG_2FA_DISABLED"
        printf '%s\n' "$val"
        ;;
      orgs/*/members*)
        val='[{"login":"Admin-Alpha"},{"login":"admin-beta"}]'
        [[ -n "${STUB_ORG_MEMBERS+x}" ]] && val="$STUB_ORG_MEMBERS"
        printf '%s\n' "$val"
        ;;
      orgs/*/outside_collaborators*)
        printf '[{"login":"ext-collab-1"}]\n'
        ;;
      *)
        printf '{"login":"%s","default_repository_permission":"%s","members_can_create_repositories":%s,"two_factor_requirement_enabled":%s}\n' \
          "${endpoint#orgs/}" "${STUB_ORG_PERM:-none}" "${STUB_ORG_CREATE:-false}" "${STUB_ORG_2FA:-true}"
        ;;
    esac
    ;;
  *)
    echo "unexpected endpoint: $endpoint" >&2
    exit 64
    ;;
esac
STUB
chmod +x "$STUBS/gh"

run_sut() { # env vars via caller; args -> sets LAST_RC, LAST_OUT
  LAST_RC=0
  LAST_OUT="$(PATH="$STUBS:$PATH" bash "$SUT" "$@" 2>&1)" || LAST_RC=$?
}

# ---- 1. Xtrace refusal (Rule A) -------------------------------------------------------
_rc=0; PATH="$STUBS:$PATH" GH_TOKEN=stub_tok bash -x "$SUT" capture --repo jikig-ai/soleur --out "$SANDBOX/xtrace-out" >/dev/null 2>&1 || _rc=$?
check_eq "xtrace-refused-rc-78" "78" "$_rc"
check_eq "xtrace-refused-no-dir" "no" "$([[ -e "$SANDBOX/xtrace-out" ]] && echo yes || echo no)"

# ---- 2. Path safety: git worktree (abs + rel), .git dir, symlink (+ trailing slash), non-empty ---
run_sut capture --repo jikig-ai/soleur --out "$REPO_ROOT/tmp-forbidden-snap"
check_eq "refuse-inside-git-worktree-rc2" "2" "$LAST_RC"
check_eq "refuse-inside-git-worktree-no-write" "no" "$([[ -e "$REPO_ROOT/tmp-forbidden-snap" ]] && echo yes || echo no)"

_rel_rc=0; (cd "$REPO_ROOT" && PATH="$STUBS:$PATH" bash "$SUT" capture --repo jikig-ai/soleur --out "tmp-rel-forbidden-snap" >/dev/null 2>&1) || _rel_rc=$?
check_eq "refuse-relative-inside-git-rc2" "2" "$_rel_rc"
check_eq "refuse-relative-inside-git-no-write" "no" "$([[ -e "$REPO_ROOT/tmp-rel-forbidden-snap" ]] && echo yes || echo no)"

GIT_DIR_REAL="$(git -C "$REPO_ROOT" rev-parse --git-dir)"
[[ "$GIT_DIR_REAL" == /* ]] || GIT_DIR_REAL="$REPO_ROOT/$GIT_DIR_REAL"
run_sut capture --repo jikig-ai/soleur --out "$GIT_DIR_REAL/tmp-forbidden-snap"
check_eq "refuse-inside-dotgit-rc2" "2" "$LAST_RC"

mkdir -p "$SANDBOX/real-target"
ln -s "$SANDBOX/real-target" "$SANDBOX/sym-out"
run_sut capture --repo jikig-ai/soleur --out "$SANDBOX/sym-out"
check_eq "refuse-symlink-out-rc2" "2" "$LAST_RC"
run_sut capture --repo jikig-ai/soleur --out "$SANDBOX/sym-out/"
check_eq "refuse-symlink-trailing-slash-rc2" "2" "$LAST_RC"

mkdir -p "$SANDBOX/nonempty-out"
printf 'stale\n' > "$SANDBOX/nonempty-out/stale.txt"
run_sut capture --repo jikig-ai/soleur --out "$SANDBOX/nonempty-out"
check_eq "refuse-nonempty-out-rc2" "2" "$LAST_RC"

# ---- 3. Capture happy path (8 repo surfaces + org.json + perms + webhook scrub) -------
BEFORE="$SANDBOX/before"
run_sut capture --repo jikig-ai/soleur --org soleur-ai --out "$BEFORE"
check_eq "capture-before-rc0" "0" "$LAST_RC"
check_eq "capture-manifest-exists" "yes" "$([[ -f "$BEFORE/MANIFEST.json" ]] && echo yes || echo no)"
check_eq "capture-manifest-surfaces-8" "8" "$(jq -r '.surface_count' "$BEFORE/MANIFEST.json")"
check_eq "capture-manifest-has-org-true" "true" "$(jq -r '.has_org' "$BEFORE/MANIFEST.json")"

dir_mode="$(stat -c %a "$BEFORE" 2>/dev/null || stat -f %Lp "$BEFORE")"
file_mode="$(stat -c %a "$BEFORE/MANIFEST.json" 2>/dev/null || stat -f %Lp "$BEFORE/MANIFEST.json")"
check_eq "capture-dir-mode-0700" "700" "$dir_mode"
check_eq "capture-file-mode-0600" "600" "$file_mode"

# Rulesets preserve all 3 top-level PUT keys
check_eq "rulesets-has-3-keys" "true" "$(jq -r '.[0] | (has("bypass_actors") and has("conditions") and has("rules"))' "$BEFORE/rulesets.json")"
# @uri-encoded env name captured cleanly
check_eq "env-uri-encoded-captured" "2" "$(jq -r 'length' "$BEFORE/environments.json")"
check_eq "env-space-slash-present" "prod / eu" "$(jq -r '.[1].name' "$BEFORE/environments.json")"
# Pages 404 normalized after admin check; boolean false preserved on 200
check_eq "pages-404-disabled" "false" "$(jq -r '.enabled' "$BEFORE/pages.json")"
STUB_PAGES_MODE="200-false-https" run_sut capture --repo jikig-ai/soleur --out "$SANDBOX/pages-false-https"
check_eq "pages-https-enforced-false-preserved" "false" "$(jq -r '.https_enforced' "$SANDBOX/pages-false-https/pages.json")"
# Immutable releases preserves both enabled and enforced_by_owner
check_eq "immutable-releases-enabled" "true" "$(jq -r '.enabled' "$BEFORE/immutable-releases.json")"
check_eq "immutable-releases-enforced-by-owner" "false" "$(jq -r '.enforced_by_owner' "$BEFORE/immutable-releases.json")"
# Webhook sanitization: '@' inside password does NOT leak; plain URL kept clean
wh_body="$(cat "$BEFORE/webhooks.json")"
check_eq "webhook-url-sanitized-at-in-pass" "https://example.test:8443/hook" "$(jq -r '.[0].config.url_sanitized' "$BEFORE/webhooks.json")"
check_eq "webhook-has-secret-true" "true" "$(jq -r '.[0].config.has_secret' "$BEFORE/webhooks.json")"
check_eq "webhook-hashes-present" "true" "$(jq -r '.[0].config | ((.userinfo_sha256|length)==64 and (.query_sha256|length)==64 and (.fragment_sha256|length)==64)' "$BEFORE/webhooks.json")"
check_eq "webhook-plain-url-preserved" "https://plain.example.test/events" "$(jq -r '.[1].config.url_sanitized' "$BEFORE/webhooks.json")"
check_eq "webhook-plain-no-secret" "false" "$(jq -r '.[1].config.has_secret' "$BEFORE/webhooks.json")"
check_lacks "webhook-no-plaintext-pass" "ssword" "$wh_body"
check_lacks "webhook-no-plaintext-token" "secret123" "$wh_body"
check_lacks "webhook-no-plaintext-frag" "fragval" "$wh_body"
# Minimized org.json: zero raw logins
org_body="$(cat "$BEFORE/org.json")"
check_lacks "org-no-raw-login-alpha" "admin-alpha" "$(printf '%s' "$org_body" | tr '[:upper:]' '[:lower:]')"
check_lacks "org-no-raw-login-beta" "admin-beta" "$(printf '%s' "$org_body" | tr '[:upper:]' '[:lower:]')"

# ---- 4. Capture fail-closed error conditions (all exit 2, zero MANIFEST.json) ---------
STUB_ADMIN=false run_sut capture --repo jikig-ai/soleur --out "$SANDBOX/err-noadmin"
check_eq "capture-noadmin-rc2" "2" "$LAST_RC"
check_eq "capture-noadmin-no-manifest" "no" "$([[ -f "$SANDBOX/err-noadmin/MANIFEST.json" ]] && echo yes || echo no)"

STUB_ENV_FALSE=1 run_sut capture --repo jikig-ai/soleur --out "$SANDBOX/err-env-false"
check_eq "capture-env-false-rc2" "2" "$LAST_RC"
check_eq "capture-env-false-no-manifest" "no" "$([[ -f "$SANDBOX/err-env-false/MANIFEST.json" ]] && echo yes || echo no)"

STUB_ENV_NO_TOTAL=1 run_sut capture --repo jikig-ai/soleur --out "$SANDBOX/err-env-nototal"
check_eq "capture-env-nototal-rc2" "2" "$LAST_RC"

STUB_SECRETS_TRUNCATED=1 run_sut capture --repo jikig-ai/soleur --out "$SANDBOX/err-truncated"
check_eq "capture-truncated-secrets-rc2" "2" "$LAST_RC"

STUB_PAGES_MODE=403 run_sut capture --repo jikig-ai/soleur --out "$SANDBOX/err-pages-403"
check_eq "capture-pages-403-rc2" "2" "$LAST_RC"

STUB_PAGES_MODE="500-with-404-id" run_sut capture --repo jikig-ai/soleur --out "$SANDBOX/err-pages-500-404id"
check_eq "capture-pages-500-with-404-id-not-downgraded" "2" "$LAST_RC"

STUB_BP_404=1 run_sut capture --repo jikig-ai/soleur --out "$SANDBOX/err-bp-404-custom"
check_eq "capture-custom-bp-404-aborts-rc2" "2" "$LAST_RC"

STUB_IMMUTABLE_MODE=500 run_sut capture --repo jikig-ai/soleur --out "$SANDBOX/err-immut-500"
check_eq "capture-immutable-500-rc2" "2" "$LAST_RC"

STUB_RULESETS_ERR=1 run_sut capture --repo jikig-ai/soleur --out "$SANDBOX/err-rulesets-500"
check_eq "capture-rulesets-500-rc2" "2" "$LAST_RC"

STUB_ORG_MEMBERS='[{"login":null}]' run_sut capture --repo jikig-ai/soleur --org soleur-ai --out "$SANDBOX/err-null-login"
check_eq "capture-null-login-aborts-rc2" "2" "$LAST_RC"

# ---- 5. Diff: non-canonical must-PASS + drift & vacuity failures ----------------------
AFTER="$SANDBOX/after"
STUB_REPO_ID=999 STUB_RULESET_ID_1=88881 STUB_RULESET_ID_2=88882 STUB_UPDATED_AT="2026-12-03T12:00:00Z" \
  run_sut capture --repo soleur-ai/soleur --org soleur-ai --out "$AFTER"
check_eq "capture-after-rc0" "0" "$LAST_RC"

run_sut diff --before "$BEFORE" --after "$AFTER" --allow-owner-change jikig-ai:soleur-ai
check_eq "diff-noncanonical-pass-rc0" "0" "$LAST_RC"
check_has "diff-noncanonical-pass-msg" "PASS: empty diff across 8 repo surfaces" "$LAST_OUT"

# Regex metachars in --allow-owner-change must be rejected (exit 2)
run_sut diff --before "$BEFORE" --after "$AFTER" --allow-owner-change '.*:soleur-ai'
check_eq "diff-regex-owner-change-rejected-rc2" "2" "$LAST_RC"

# Missing or malformed MANIFEST.json -> exit 2
NO_MAN="$SANDBOX/no-manifest"
cp -R "$AFTER" "$NO_MAN"
rm -f "$NO_MAN/MANIFEST.json"
run_sut diff --before "$BEFORE" --after "$NO_MAN" --allow-owner-change jikig-ai:soleur-ai
check_eq "diff-missing-manifest-rc2" "2" "$LAST_RC"

BAD_MAN="$SANDBOX/bad-manifest"
cp -R "$AFTER" "$BAD_MAN"
printf '{}\n' > "$BAD_MAN/MANIFEST.json"
run_sut diff --before "$BEFORE" --after "$BAD_MAN" --allow-owner-change jikig-ai:soleur-ai
check_eq "diff-empty-manifest-rc2" "2" "$LAST_RC"

# Asymmetric org.json -> exit 2
AFTER_NO_ORG="$SANDBOX/after-no-org"
run_sut capture --repo soleur-ai/soleur --out "$AFTER_NO_ORG"
run_sut diff --before "$BEFORE" --after "$AFTER_NO_ORG" --allow-owner-change jikig-ai:soleur-ai
check_eq "diff-asymmetric-org-rc2" "2" "$LAST_RC"

# ADR-241 O0 drift: missing main branch policy -> exit 1 naming environments
AFTER_DROP_POL="$SANDBOX/after-drop-pol"
STUB_DROP_MAIN_POLICY=1 run_sut capture --repo soleur-ai/soleur --org soleur-ai --out "$AFTER_DROP_POL"
run_sut diff --before "$BEFORE" --after "$AFTER_DROP_POL" --allow-owner-change jikig-ai:soleur-ai
check_eq "diff-o0-policy-drift-rc1" "1" "$LAST_RC"
check_has "diff-o0-policy-drift-names-env" "environments" "$LAST_OUT"

# Multi-member drift: second env secret changed after compliant first -> exit 1 naming environments
AFTER_SEC_DRIFT="$SANDBOX/after-sec-drift"
STUB_ENV_SECRET_DRIFT=1 run_sut capture --repo soleur-ai/soleur --org soleur-ai --out "$AFTER_SEC_DRIFT"
run_sut diff --before "$BEFORE" --after "$AFTER_SEC_DRIFT" --allow-owner-change jikig-ai:soleur-ai
check_eq "diff-second-secret-drift-rc1" "1" "$LAST_RC"
check_has "diff-second-secret-drift-names-env" "environments" "$LAST_OUT"

# Ruleset bypass_actors drift -> exit 1 naming rulesets
AFTER_RS_DRIFT="$SANDBOX/after-rs-drift"
STUB_RULESET_BYPASS='[]' run_sut capture --repo soleur-ai/soleur --org soleur-ai --out "$AFTER_RS_DRIFT"
run_sut diff --before "$BEFORE" --after "$AFTER_RS_DRIFT" --allow-owner-change jikig-ai:soleur-ai
check_eq "diff-ruleset-bypass-drift-rc1" "1" "$LAST_RC"
check_has "diff-ruleset-bypass-drift-names-rs" "rulesets" "$LAST_OUT"

# ---- 6. assert-hardened-org (all 6 Art. 32 invariants + canonical CSV) ----------------
run_sut assert-hardened-org --snapshot "$BEFORE" --expected-admins "Admin-Beta, admin-alpha , admin-beta"
check_eq "hardened-org-canonical-pass-rc0" "0" "$LAST_RC"

STUB_ORG_PERM="read" run_sut capture --repo jikig-ai/soleur --org soleur-ai --out "$SANDBOX/bad-perm"
run_sut assert-hardened-org --snapshot "$SANDBOX/bad-perm" --expected-admins "admin-alpha,admin-beta"
check_eq "hardened-org-bad-perm-rc1" "1" "$LAST_RC"

STUB_ORG_CREATE=true run_sut capture --repo jikig-ai/soleur --org soleur-ai --out "$SANDBOX/bad-create"
run_sut assert-hardened-org --snapshot "$SANDBOX/bad-create" --expected-admins "admin-alpha,admin-beta"
check_eq "hardened-org-bad-create-rc1" "1" "$LAST_RC"

STUB_ORG_2FA=false run_sut capture --repo jikig-ai/soleur --org soleur-ai --out "$SANDBOX/bad-2fa"
run_sut assert-hardened-org --snapshot "$SANDBOX/bad-2fa" --expected-admins "admin-alpha,admin-beta"
check_eq "hardened-org-bad-2fa-rc1" "1" "$LAST_RC"

STUB_ORG_2FA_DISABLED='[{"login":"no2fa-user"}]' run_sut capture --repo jikig-ai/soleur --org soleur-ai --out "$SANDBOX/bad-2fa-cnt"
run_sut assert-hardened-org --snapshot "$SANDBOX/bad-2fa-cnt" --expected-admins "admin-alpha,admin-beta"
check_eq "hardened-org-bad-2fa-count-rc1" "1" "$LAST_RC"

STUB_ORG_SECRET_VIS="all" run_sut capture --repo jikig-ai/soleur --org soleur-ai --out "$SANDBOX/bad-vis"
run_sut assert-hardened-org --snapshot "$SANDBOX/bad-vis" --expected-admins "admin-alpha,admin-beta"
check_eq "hardened-org-second-secret-vis-all-rc1" "1" "$LAST_RC"

run_sut assert-hardened-org --snapshot "$BEFORE" --expected-admins "admin-alpha,other-admin"
check_eq "hardened-org-admin-mismatch-rc1" "1" "$LAST_RC"

run_sut assert-hardened-org --snapshot "$BEFORE" --expected-admins " , "
check_eq "hardened-org-invalid-csv-rc2" "2" "$LAST_RC"

# ---- 7. Mutation battery (Guard 1 vacuity & dispatch checks) --------------------------
MUT1="$SANDBOX/mut-empty-surfaces.sh"
sed 's/^readonly -a REQUIRED_SURFACES=.*/readonly -a REQUIRED_SURFACES=()/' "$SUT" > "$MUT1"
chmod +x "$MUT1"
_m1_rc=0; _m1_out="$(PATH="$STUBS:$PATH" bash "$MUT1" diff --before "$BEFORE" --after "$AFTER" --allow-owner-change jikig-ai:soleur-ai 2>&1)" || _m1_rc=$?
check_eq "mutant-empty-required-surfaces-aborts-rc2" "2" "$_m1_rc"
check_has "mutant-empty-required-surfaces-reason" "vacuous REQUIRED_SURFACES" "$_m1_out"

# ---- Anti-vacuity floor (ADR-193 & guard-vacuity-floor.test.sh: direct printf + exit 1) ---
if (( PASSES + FAILS != CASES )) || (( FAILS != ${#FAILURES[@]} )); then
  printf '[FATAL] verdict accounting broken (%d+%d != %d)\n' "$PASSES" "$FAILS" "$CASES" >&2
  exit 1
fi
MIN_CASES=68
if (( CASES < MIN_CASES )); then
  printf '[FATAL] anti-vacuity assertion floor: only %d cases ran, floor is %d\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if (( CASES > MIN_CASES )); then
  printf '[FATAL] anti-vacuity assertion floor: %d cases ran, expected exact %d (update MIN_CASES)\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
printf '\n%d passed, %d failed (%d cases)\n' "$PASSES" "$FAILS" "$CASES"
if (( FAILS > 0 )); then
  exit 1
fi
printf 'ALL TESTS PASSED\n'
exit 0
