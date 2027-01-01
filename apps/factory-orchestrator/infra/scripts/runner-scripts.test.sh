#!/usr/bin/env bash
# runner-scripts.test.sh - offline suite for the factory-runner credential-bearing scripts (ADR-352, plan Phase 4b).
# Every script runs from a SANDBOX copy whose absolute tool lines (CURL=, TERRAFORM=, DOPPLER=) point at stubs
# written here. A stub answers only the requests a route table admits and exits 64 on any unexpected argv, so a
# script that calls an endpoint the test did not foresee fails loudly. Stubs log argv, curl configs (-K) and
# request bodies separately, which is how "a credential never reaches argv" is asserted.
#
# Fixtures are SYNTHESIZED (cq-test-fixtures-synthesized-only), 2026-12-20, from the documented response shapes:
#   Doppler   docs.doppler.com service-token endpoints (POST/GET/DELETE /v3/configs/config/tokens, token.key/slug),
#             /v3/configs/config/secrets/download?format=json (flat name -> value object), /v3/me (workplace.name)
#   Better Stack  Telemetry /api/v1 and /api/v2 sources (data[].id, attributes.{name,token,ingesting_host,table_name,team_id,logs_retention}),
#             Uptime /api/v2/heartbeats (data[].id, attributes.{name,url,paused})
#   Terraform `terraform show -json` (format_version, resource_changes[].{address,change.actions}, variables)
# Every token below is a synthetic placeholder; no live system is contacted.
#
# Run: bash apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
INFRA_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
T="$(mktemp -d -t runner-scripts-test.XXXXXX)"
trap 'rm -rf "$T"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

SYN_TF_TOKEN='dp.pt.SYNTHETICdopplerTfToken000000000000'
SYN_READ_TOKEN='dp.st.stg.SYNTHETICreadToken0000000000000000'
SYN_SLUG='aaaaaaaa-1111-2222-3333-bbbbbbbbbbbb'
SYN_OLD_SLUG='cccccccc-4444-5555-6666-dddddddddddd'
SYN_OLD2_SLUG='eeeeeeee-7777-8888-9999-ffffffffffff'
SYN_BS_TOKEN='SYNTHETICbetterstackApiToken0000'
SYN_INGEST_TOKEN='SYNTHETICingestToken000000000000'
SYN_CF_TOKEN='SYNTHETICcfFactoryApiToken000000000000'
SYN_HCLOUD_TOKEN='SYNTHETIChcloudToken00000000000000000000000000000000000000000000'
SYN_DNS_TOKEN='SYNTHETICdnsEditToken00000000000'
SYN_ACCESS_ID='synthetic-access-client-id.access'
SYN_ACCESS_SECRET='SYNTHETICaccessClientSecret000000000000'

# --- sandbox repo: apps/factory-orchestrator/infra/{scripts,...} with a local origin --------------------------
REPO="$T/repo"
SB="$REPO/apps/factory-orchestrator/infra"
STUB="$T/stub"
mkdir -p "$SB/scripts" "$STUB" "$T/state" "$T/xdg" "$T/tf"
chmod 700 "$T/xdg"
for f in runner-apply.sh mint-runner-read-token.sh create-betterstack-source.sh runner-access-jwt-probe.sh \
  runner-observability-probe.sh runner-decommission-offtf.sh runner-plan-shape.sh; do
  sed -e "s|^CURL=/usr/bin/curl$|CURL=$STUB/curl|" \
    -e "s|^TERRAFORM=.*|TERRAFORM=$STUB/terraform|" \
    -e "s|^DOPPLER=.*|DOPPLER=$STUB/doppler|" \
    -e "s|^STAT=/usr/bin/stat$|STAT=$STUB/stat|" \
    -e 's|^QUIESCE_POLLS=.*|QUIESCE_POLLS=2|' \
    -e 's|^BOOT_POLLS=.*|BOOT_POLLS=1|' \
    -e 's|^    sleep 30$|    sleep 0|' -e 's|^    sleep 5$|    sleep 0|' \
    -e "s|^QUERY=.*|QUERY=$T/query-stub.sh|" \
    -e "s|^PATH=/usr/bin:/bin\$|PATH=$T/recbin:/usr/bin:/bin|" -e "s|^QUERY_PATH=/usr/bin:/bin\$|QUERY_PATH=$T/recbin:/usr/bin:/bin|" \
    "$SCRIPT_DIR/$f" >"$SB/scripts/$f"
done
# The one pinned request helper, copied verbatim: the consumers source it from $SCRIPT_DIR/lib.
mkdir -p "$SB/scripts/lib" && cp "$SCRIPT_DIR/lib/runner-http.sh" "$SB/scripts/lib/"
check "sandbox: runner-observability-probe.sh QUERY line rewritten to the query stub" "grep -q '^QUERY=$T/query-stub.sh\$' '$SB/scripts/runner-observability-probe.sh'"
cp "$INFRA_DIR/runner-expected-sets.json" "$SB/"
cp "$INFRA_DIR/.gitignore" "$SB/"
cp "$INFRA_DIR/main.tf" "$SB/" # the wrapper reads the committed state backend from it
# The app files the tree check compares: one .tf, one Worker bundle, and a stand-in for the real suite's static window
# (the real main.test.sh needs the whole app). It logs its environment names and exits with $T/state/window.rc; a failure
# prints $T/state/window.out when a row wrote one.
mkdir -p "$SB/../worker/dist"
printf '# synthetic\n' >"$SB/worker.tf"; printf '// synthetic\n' >"$SB/../worker/dist/index.js"
cat >"$SB/main.test.sh" <<EOF
#!/bin/bash
[ "\$#" -eq 1 ] && [ "\$1" = --guard-only ] || exit 64
printf 'window\t%s\n' "\$(compgen -e | grep -vxE 'PWD|OLDPWD|SHLVL|_' | LC_ALL=C sort | tr '\n' ' ')" >>"$T/state/order.log"
rc="\$(cat "$T/state/window.rc" 2>/dev/null || echo 0)"
[ "\$rc" -eq 0 ] || cat "$T/state/window.out" 2>/dev/null || echo 'FAIL synthetic static-window row'
exit "\$rc"
EOF
for f in runner-apply.sh mint-runner-read-token.sh create-betterstack-source.sh runner-access-jwt-probe.sh runner-decommission-offtf.sh; do
  if grep -q "^CURL=$STUB/curl$" "$SB/scripts/$f"; then ok "sandbox: $f CURL line rewritten to the stub"; else bad "sandbox: $f CURL line not rewritten"; fi
done
check "sandbox: runner-apply.sh TERRAFORM and DOPPLER lines rewritten" "grep -q '^TERRAFORM=$STUB/terraform\$' '$SB/scripts/runner-apply.sh' && grep -q '^DOPPLER=$STUB/doppler\$' '$SB/scripts/runner-apply.sh'"
check "sandbox: runner-apply.sh STAT line rewritten (the wrapper itself pins /usr/bin/stat)" "grep -q '^STAT=$STUB/stat\$' '$SB/scripts/runner-apply.sh' && grep -q '^STAT=/usr/bin/stat\$' '$SCRIPT_DIR/runner-apply.sh'"

write_tfvars() { # $1 stage, $2 commit or null, [$3 runner_enabled: true, or false at stage none]
  local c="null" e=true
  [ "$1" != none ] || e=false
  [ "$2" = null ] || c="\"$2\""
  cat >"$SB/runner.auto.tfvars" <<EOF
runner_stage                   = "$1"
runner_enabled                 = ${3:-$e}
runner_commit_sha              = $c
runner_betterstack_ingest_host = "s000000.eu-central-1a.betterstackdata.com"
runner_secret_generation       = 1
runner_server_type             = "cx23"
runner_location                = "hel1"
runner_base_image_digest       = "sha256:83079001d4ca6bf276035aa1c7b819b9542fc87a858a4fdc52ccc014bbf92143"
EOF
}
git_commit_push() {
  git -C "$REPO" add -A >/dev/null && git -C "$REPO" -c user.email=t@example.invalid -c user.name=t commit -qm "$1" >/dev/null && git -C "$REPO" push -q origin main >/dev/null 2>&1
}
git init -q -b main "$REPO" && git init -q --bare "$T/origin.git" && git -C "$REPO" remote add origin "$T/origin.git"
write_tfvars access null
git_commit_push init
PIN="$(git -C "$REPO" rev-parse HEAD)"

# --- network recorder (census SA-C1, review SB-4/SR-04) -------------------------------------------------------
# Every network call any sandbox script makes lands in $T/net/calls.log, which reset_state never clears:
#   - the curl stub (each script's absolute CURL= line) records its argv and the credential-shaped env names it saw;
#   - $T/recbin is FIRST on every sandbox PATH (the PATH= / QUERY_PATH= lines are rewritten): a bare `curl` or `wget`
#     resolves to a recorder that logs and refuses, and a bare `env` logs its argv before exec'ing /usr/bin/env;
#   - the query stub (the probe's QUERY= line) records the host, PATH and env names it was handed.
# The caller is the first `*.sh` word of the parent's /proc cmdline (Linux; `unknown` elsewhere).
mkdir -p "$T/recbin" "$T/net"; : >"$T/net/calls.log"
cat >"$T/rec-lib.sh" <<EOF
rec_net() { # <kind> <argv...>
  local c k="\$1"; shift
  c="\$(grep -m1 '\\.sh\$' < <(tr '\\0' '\\n' <"/proc/\$PPID/cmdline" 2>/dev/null))"
  printf '%s\\t%s\\t%s\\t%s\\n' "\$(basename "\${c:-unknown}")" "\$k" "\$(compgen -e | grep -E '(TOKEN|SECRET|PASSWORD|API_KEY)' | LC_ALL=C sort | tr '\\n' ' ')-" "\$(printf ' %q' "\$@")" >>"$T/net/calls.log"
}
EOF
for tool in curl wget; do
  printf '#!/bin/bash\n. "%s"; rec_net bare %s "$@"\necho "recorder: bare %s is not a pinned request" >&2; exit 64\n' "$T/rec-lib.sh" "$tool" "$tool" >"$T/recbin/$tool"
done
printf '#!/bin/bash\n. "%s"; rec_net env "$@"\nexec /usr/bin/env "$@"\n' "$T/rec-lib.sh" >"$T/recbin/env"
# git for the wrapper: fails when $T/state/git.fail names one of its arguments (a subcommand), else the real git. The
# fetch is the wrapper's own direct child, so it also records the wrapper's PID and the names the wrapper exports.
cat >"$T/recbin/git" <<EOF
#!/bin/bash
f="\$(cat "$T/state/git.fail" 2>/dev/null)"
for a in "\$@"; do
  [ -z "\$f" ] || [ "\$a" != "\$f" ] || exit 128
  [ "\$a" != fetch ] || { echo "\$PPID" >"$T/state/wrapper.pid"; compgen -e >"$T/state/fetch.env"; export IN_FETCH=1; }
done
exec /usr/bin/git "\$@"
EOF
# mktemp for the wrapper: fails for the result file only, when $T/state/mktemp.fail exists.
printf '#!/bin/bash\ncase "$*" in */result.*) [ ! -f "%s" ] || exit 1 ;; esac\nexec /usr/bin/mktemp "$@"\n' "$T/state/mktemp.fail" >"$T/recbin/mktemp"
chmod +x "$T/recbin"/*

# --- stubs ---------------------------------------------------------------------------------------------------
cat >"$STUB/curl" <<EOF
#!/bin/bash
# curl stub: argv -> $T/state/argv.log, -K config -> config.log, stdin body -> body.log, env names -> env.log.
printf 'curl' >>"$T/state/argv.log"; printf ' %q' "\$@" >>"$T/state/argv.log"; printf '\n' >>"$T/state/argv.log"
. "$T/rec-lib.sh"; rec_net curl "\$@"
compgen -e | sort | tr '\n' ' ' >>"$T/state/env.log"; printf '\n' >>"$T/state/env.log"
method=GET url="" body=0
# The pinned flag vector is REQUIRED, in this order (review TD-2): a dropped --noproxy, a widened --proto, a
# missing --max-redirs 0 or --tlsv1.2 is an unexpected argv, never a request.
[ "\$1|\$2|\$3|\$4|\$5|\$6|\$7|\$8|\$9" = '--disable|--noproxy|*|-sS|--proto|=https|--tlsv1.2|--max-redirs|0' ] \
  || { echo "curl stub: argv is not the pinned flag vector" >&2; exit 64; }
[ "\${10}" = --max-time ] && [[ "\${11}" =~ ^[0-9]{1,2}\$ ]] || { echo "curl stub: no bounded --max-time" >&2; exit 64; }
[ "\${12}" = --globoff ] || { echo "curl stub: no --globoff (a URL glob would fan one credentialed request out)" >&2; exit 64; }
shift 12
while [ \$# -gt 0 ]; do
  case "\$1" in
    -X) method="\$2"; shift 2 ;;
    -K) [ "\$2" != - ] || exit 64; cat "\$2" >>"$T/state/config.log"; shift 2 ;;
    -H) printf '%s\n' "\$2" >>"$T/state/config.log"; shift 2 ;;
    --data-binary) [ "\$2" = @- ] || exit 64; body=1; shift 2 ;;
    -w) [ "\$2" = '\n%{http_code}' ] || exit 64; shift 2 ;;
    https://*) url="\$1"; shift ;;
    *) echo "curl stub: unexpected argv \$1" >&2; exit 64 ;;
  esac
done
[ "\$body" -eq 1 ] && { cat >>"$T/state/body.log"; printf '\n' >>"$T/state/body.log"; }
printf '%s %s\n' "\$method" "\$url" >>"$T/state/requests.log"
printf 'http\t%s %s\n' "\$method" "\$url" >>"$T/state/order.log"
. "$T/routes.sh"
out="\$(route "\$method" "\$url")" || { echo "curl stub: unexpected request \$method \$url" >&2; exit 64; }
printf '%s' "\$out"
EOF
cat >"$STUB/doppler" <<EOF
#!/bin/bash
# doppler stub: \`run\` only, never without --no-fallback. Exports exactly the names --only-secrets lists; without that
# flag it exports the whole config, which is what the canary stands for.
printf 'doppler' >>"$T/state/argv.log"; printf ' %q' "\$@" >>"$T/state/argv.log"; printf '\n' >>"$T/state/argv.log"
[ "\$1" = run ] && [ "\$2" = --no-fallback ] && [ "\$3" = -p ] && [ "\$4" = soleur ] && [ "\$5" = -c ] && [ "\$6" = dev ] || exit 64
shift 6
only=""
while [ "\${1:-}" != -- ]; do
  case "\${1:-}" in
    --only-secrets) only="\$2"; shift 2 ;;
    --preserve-env=*) shift ;;
    *) exit 64 ;;
  esac
done
shift
[ -n "\$only" ] || { only=NEXT_PUBLIC_SUPABASE_URL,SUPABASE_SERVICE_ROLE_KEY; export DOPPLER_STUB_CANARY=leaked; }
for n in \${only//,/ }; do
  case "\$n" in
    NEXT_PUBLIC_SUPABASE_URL) export NEXT_PUBLIC_SUPABASE_URL=https://synthetic.supabase.invalid ;;
    SUPABASE_SERVICE_ROLE_KEY) export SUPABASE_SERVICE_ROLE_KEY=synthetic-service-role ;;
    *) exit 64 ;;
  esac
done
exec "\$@"
EOF
cat >"$STUB/stat" <<EOF
#!/bin/bash
[ "\$1|\$2|\$3" = '-f|-c|%T' ] && [ "\$4" = "$T/xdg" ] || exit 64
cat "$T/state/fstype" 2>/dev/null || echo tmpfs
EOF
cat >"$STUB/terraform" <<EOF
#!/bin/bash
# terraform stub: every call logs its verb and exported names to order.log. \`plan\` stores the TF_VAR_* values it was
# given in the plan file, and \`show\` puts them into the fixture's variables, as a real saved plan does (a variable the
# fixture sets itself wins). $T/state/on-<verb> is sourced first: a row uses it to edit the tree during a call.
# It refuses (64) another directory, workspace, CLI config or AWS pair, swapped Supabase values, an output name it does not
# know, and an apply that is not given exactly one saved plan of the wrapper.
printf 'terraform' >>"$T/state/argv.log"; printf ' %q' "\$@" >>"$T/state/argv.log"; printf '\n' >>"$T/state/argv.log"
[ "\$1" = "-chdir=$SB" ] || { echo "terraform stub: wrong directory" >&2; exit 64; }
shift
[ "\$1" = fmt ] || [ "\${TF_WORKSPACE:-}|\${TF_CLI_CONFIG_FILE:-}|\${AWS_ACCESS_KEY_ID:-}|\${AWS_SECRET_ACCESS_KEY:-}" = "default|/dev/null|SYNTHETICAKID|SYNTHETICsecretAccessKey000" ] \\
  || { echo "terraform stub: wrong workspace, CLI config or state keys" >&2; exit 64; }
printf '%s\t%s\n' "\$1" "\$(compgen -e | grep -vxE 'PWD|OLDPWD|SHLVL|_' | LC_ALL=C sort | tr '\n' ' ')" >>"$T/state/order.log"
[ ! -f "$T/state/on-\$1" ] || . "$T/state/on-\$1"
case "\$1" in
  fmt) [ "\$2|\$3" = '-check|-recursive' ] || exit 64; exit "\$(cat "$T/state/fmt.rc" 2>/dev/null || echo 0)" ;;
  plan)
    [ "\${TF_VAR_factory_supabase_url:-}|\${TF_VAR_factory_supabase_service_role_key:-}" = "https://synthetic.supabase.invalid|synthetic-service-role" ] \\
      || { echo "terraform stub: wrong Supabase values" >&2; exit 64; }
    printf '%s\n' "\${TF_VAR_runner_doppler_read_token:-UNMINTED}" >>"$T/state/tf-token.log"
    for a in "\$@"; do
      case "\$a" in
        -target*) exit 64 ;;
        -out=*) jq -n '["cf_factory_api_token", "doppler_token_tf", "hcloud_token_factory", "cf_api_token_dns_edit", "factory_supabase_url",
          "factory_supabase_service_role_key", "runner_doppler_read_token"] | map({(.): {value: env["TF_VAR_" + .]}}) | add
          | .runner_doppler_read_token.value //= "UNMINTED"' >"\${a#-out=}" ;;
      esac
    done
    echo 'Plan: synthetic' ;;
  show)
    if [ "\$#|\$2" = '2|-json' ]; then # the state: the old one until an apply has completed, so a check that runs too early sees it
      f="$T/tf/state.old.json"; [ ! -f "$T/state/applied.log" ] || f="$T/tf/state.new.json"
      cat "\$f"; exit
    fi
    [ "\$#|\$2" = '3|-json' ] && [ -f "\$3" ] || exit 64
    n="\$(cat "$T/state/show.n" 2>/dev/null || echo 0)"; n=\$((n + 1)); echo "\$n" >"$T/state/show.n"
    f="$T/tf/show.json"; [ ! -f "$T/tf/show.\$n.json" ] || f="$T/tf/show.\$n.json"
    jq -s '.[1] + {variables: (.[0] + (.[1].variables // {}))}' "\$3" "\$f" ;;
  apply)
    [ "\$#|\$2|\$3|\$4" = '5|-input=false|-no-color|-lock-timeout=5m' ] && [ -f "\$5" ] && [[ "\$5" == "$T/xdg/factory-runner-apply/plan."*/plan.tfplan ]] \\
      || { echo "terraform stub: apply takes exactly one saved plan" >&2; exit 64; }
    if [ -f "$T/state/apply.fail" ]; then
      printf 'Error: synthetic apply failure\n\n  with hcloud_server.factory_runner[0],\n  on runner-host.tf line 1\n\nsynthetic detail: no capacity\n'; exit 1
    fi
    echo apply >>"$T/state/applied.log"; echo 'TF apply' >>"$T/state/requests.log"; echo 'Apply complete!' ;;
  output)
    [ ! -f "$T/state/output.fail" ] || { echo 'Error: synthetic backend failure' >&2; exit 1; }
    [ "\$2|\$3" = '-raw|runner_tunnel_id' ] || exit 64
    echo 00000000-0000-0000-0000-000000000001 ;;
  *) exit 64 ;;
esac
EOF
chmod +x "$STUB"/*

reset_state() { rm -rf "$T/state" "$T/tf"; mkdir -p "$T/state" "$T/tf"; : >"$T/state/argv.log"; : >"$T/state/requests.log"; : >"$T/state/order.log"; }
# What provider 5.30.0 plans for a version bump of the runner's Access token (captured 2026-12-26, item-3-evidence.md of #14450).
RUNNER_TOKEN='cloudflare_zero_trust_access_service_token.factory_runner[0]'
BUMP='{before: {client_secret_version: 1, previous_client_secret_expires_at: null, client_secret: "FAKE-SECRET-1"},
  after: {client_secret_version: 2, previous_client_secret_expires_at: "2027-11-01T00:00:00Z"},
  after_unknown: {client_secret: true, enabled: true, expires_at: true}}'
plan_json() { # $1 set, [$2 jq filter], [$3 read-token value] - a synthesized show -json for that set
  # The stub adds every other variable from the plan file; the read token is the fixture's own.
  jq --arg s "$1" --arg tok "${3:-UNMINTED}" "{format_version: \"1.2\", terraform_version: \"1.17.3\",
    variables: {runner_doppler_read_token: {value: \$tok}},
    resource_changes: ([.sets[\$s][] | {address, mode: \"managed\", change: {actions}}
      | if .address == \"$RUNNER_TOKEN\" and .change.actions == [\"update\"] then .change += $BUMP else . end] | ${2:-.})}" "$INFRA_DIR/runner-expected-sets.json"
}

# =========================== mint-runner-read-token.sh ===========================
MINT="$SB/scripts/mint-runner-read-token.sh"
reset_state
cat >"$T/routes.sh" <<'EOF'
route() { echo; echo 500; return 0; }
EOF
rc=0; env DOPPLER_TOKEN_TF="$SYN_TF_TOKEN" bash -x "$MINT" --count >/dev/null 2>&1 || rc=$?
check "mint: xtrace with a credential set exits 78" "[ $rc -eq 78 ]"
rc=0; env -u DOPPLER_TOKEN_TF bash "$MINT" --count >/dev/null 2>&1 || rc=$?
check "mint: no credential exits 10" "[ $rc -eq 10 ]"
# The infra-credentials loader's withheld DOPPLER_TOKEN_TF stand-in (#13626; census G8g) is refused by name.
# The expected value is read from the loader that exports it, never from the library under test.
DTF_STANDIN_LIT="$(sed -n "s/^ *readonly DTF_STANDIN='\(dp\.pt\.[A-Za-z0-9]*\)'\$/\1/p" "$INFRA_DIR/../../../.github/actions/infra-credentials/action.yml")"
check "stand-in: lib/runner-http.sh holds the literal the infra-credentials loader exports" \
  "[ -n '$DTF_STANDIN_LIT' ] && [ \"\$(grep '^DTF_STANDIN=' '$SCRIPT_DIR/lib/runner-http.sh')\" = \"DTF_STANDIN='$DTF_STANDIN_LIT'\" ]"
rc=0; err="$(DOPPLER_TOKEN_TF="$DTF_STANDIN_LIT" bash "$MINT" --count 2>&1 >/dev/null)" || rc=$?
check "mint: the loader's withheld stand-in is refused by name (exit 10, no request)" "[ $rc -eq 10 ] && grep -q 'withheld stand-in' <<<\"\$err\" && [ ! -s '$T/state/requests.log' ]"
rc=0; DOPPLER_TOKEN_TF="$SYN_TF_TOKEN" bash "$MINT" mint --fd 1 >/dev/null 2>&1 || rc=$?
check "mint: --fd 1 (captured stdout) is refused as usage" "[ $rc -eq 64 ]"
rc=0; DOPPLER_TOKEN_TF="$SYN_TF_TOKEN" bash "$MINT" --revoke-slug 'x;rm' >/dev/null 2>&1 || rc=$?
check "mint: malformed slug refused as usage" "[ $rc -eq 64 ]"

reset_state
cat >"$T/routes.sh" <<EOF
route() {
  case "\$1 \$2" in
    'POST https://api.doppler.com/v3/configs/config/tokens') printf '{"token":{"key":"$SYN_READ_TOKEN","slug":"$SYN_SLUG","name":"factory-runner-host"}}\n200' ;;
    *) return 1 ;;
  esac
}
EOF
out="$(DOPPLER_TOKEN_TF="$SYN_TF_TOKEN" UNRELATED_SYNTHETIC_VAR=leak bash "$MINT" mint --fd 3 3>"$T/state/fd3" 2>"$T/state/mint.err")"; rc=$?
check "mint: mint exits 0" "[ $rc -eq 0 ]"
check "mint: value written to the caller's fd" "[ \"\$(cat '$T/state/fd3')\" = '$SYN_READ_TOKEN' ]"
check "mint: stdout is empty" "[ -z \"\$out\" ]"
check "mint: slug on stderr, value not" "grep -q 'minted slug=$SYN_SLUG' '$T/state/mint.err' && ! grep -q '$SYN_READ_TOKEN' '$T/state/mint.err'"
check "mint: credential only in the curl config, never on argv" "grep -q '$SYN_TF_TOKEN' '$T/state/config.log' && ! grep -q '$SYN_TF_TOKEN' '$T/state/argv.log'"
check "mint: closed environment (an unrelated variable does not reach curl)" "! grep -q UNRELATED_SYNTHETIC_VAR '$T/state/env.log'"
check "mint: requests a read token on soleur-factory-runner/stg (body on stdin, never in the config)" "grep -qF '\"project\":\"soleur-factory-runner\",\"config\":\"stg' '$T/state/body.log' && grep -qF '\"access\":\"read' '$T/state/body.log' && ! grep -q project '$T/state/config.log'"

reset_state
cat >"$T/routes.sh" <<EOF
route() {
  case "\$1 \$2" in
    'POST https://api.doppler.com/v3/configs/config/tokens') printf '{"token":{"key":"not-a-service-token","slug":"$SYN_SLUG"}}\n200' ;;
    'DELETE https://api.doppler.com/v3/configs/config/tokens/token') printf '{"success":true}\n200' ;;
    *) return 1 ;;
  esac
}
EOF
rc=0; DOPPLER_TOKEN_TF="$SYN_TF_TOKEN" bash "$MINT" mint --fd 3 3>/dev/null 2>/dev/null || rc=$?
check "mint: a wrong-shape token is revoked and the run exits 14" "[ $rc -eq 14 ] && grep -q '^DELETE ' '$T/state/requests.log'"

reset_state
cat >"$T/routes.sh" <<'EOF'
route() { case "$1" in GET) printf '{}\n401' ;; *) return 1 ;; esac; }
EOF
rc=0; DOPPLER_TOKEN_TF="$SYN_TF_TOKEN" bash "$MINT" --count >/dev/null 2>&1 || rc=$?
check "mint: 401 exits 11" "[ $rc -eq 11 ]"

# revoke-others: three tokens, keep one; the list after the revokes holds only the kept slug.
reset_state
cat >"$T/routes.sh" <<EOF
route() {
  case "\$1 \$2" in
    'GET https://api.doppler.com/v3/configs/config/tokens?project=soleur-factory-runner&config=stg')
      if [ -f "$T/state/revoked" ]; then printf '{"tokens":[{"slug":"$SYN_SLUG"}]}\n200'
      else printf '{"tokens":[{"slug":"$SYN_OLD_SLUG"},{"slug":"$SYN_SLUG"},{"slug":"$SYN_OLD2_SLUG"}]}\n200'; fi ;;
    'DELETE https://api.doppler.com/v3/configs/config/tokens/token') echo x >>"$T/state/revoked"; printf '{}\n200' ;;
    *) return 1 ;;
  esac
}
EOF
rc=0; DOPPLER_TOKEN_TF="$SYN_TF_TOKEN" bash "$MINT" --revoke-others "$SYN_SLUG" >/dev/null 2>&1 || rc=$?
check "mint: --revoke-others revokes the two others and asserts one remains" "[ $rc -eq 0 ] && [ \$(grep -c '^DELETE' '$T/state/requests.log') -eq 2 ] && ! grep -q '$SYN_SLUG' '$T/state/body.log' 2>/dev/null"
check "mint: --revoke-others never revokes the kept slug" "grep -q '\"slug\":\"$SYN_OLD_SLUG\"' '$T/state/body.log' && ! grep -q '\"slug\":\"$SYN_SLUG\"' '$T/state/body.log'"
reset_state
rc=0; DOPPLER_TOKEN_TF="$SYN_TF_TOKEN" bash "$MINT" --revoke-others 99999999-0000-0000-0000-000000000000 >/dev/null 2>&1 || rc=$?
check "mint: --revoke-others with a slug not on the config revokes nothing" "[ $rc -eq 14 ] && ! grep -q '^DELETE' '$T/state/requests.log'"

# =========================== runner-apply.sh ===========================
APPLY="$SB/scripts/runner-apply.sh"
# A suite started in the background can inherit an ignored SIGINT or SIGPIPE, which no trap can undo.
apply_env=(env --default-signal=HUP,INT,TERM,PIPE XDG_RUNTIME_DIR="$T/xdg" HOME="$T" CF_FACTORY_API_TOKEN="$SYN_CF_TOKEN" DOPPLER_TOKEN_TF="$SYN_TF_TOKEN"
  TF_STATE_AWS_ACCESS_KEY_ID=SYNTHETICAKID TF_STATE_AWS_SECRET_ACCESS_KEY=SYNTHETICsecretAccessKey000
  HCLOUD_TOKEN_FACTORY="$SYN_HCLOUD_TOKEN" CF_API_TOKEN_DNS_EDIT="$SYN_DNS_TOKEN" BETTERSTACK_API_TOKEN="$SYN_BS_TOKEN"
  BETTERSTACK_QUERY_HOST=eu-central-1a-connect.betterstackdata.com BETTERSTACK_QUERY_USERNAME=u BETTERSTACK_QUERY_PASSWORD=SYNTHETICpw
  TF_CLI_ARGS_plan=-synthetic-stray TF_CLI_CONFIG_FILE="$T/stray.tfrc") # the caller's own Terraform settings never reach a child
reset_state
for n in TF_LOG TF_LOG_PATH; do
  rc=0; out="$("${apply_env[@]}" "$n=/dev/null" bash "$APPLY" access 2>&1)" || rc=$?
  check "apply: $n set is refused by name before any call (exit 64)" "[ $rc -eq 64 ] && grep -qF 'refused: $n is set' <<<\"\$out\" && [ ! -s '$T/state/argv.log' ]"
done
rc=0; "${apply_env[@]}" bash -x "$APPLY" access >/dev/null 2>&1 || rc=$?
check "apply: xtrace with a credential set exits 78" "[ $rc -eq 78 ]"
rc=0; "${apply_env[@]}" bash "$APPLY" bogus-set >/dev/null 2>&1 || rc=$?
check "apply: unknown set exits 64" "[ $rc -eq 64 ]"
rc=0; "${apply_env[@]}" bash "$APPLY" access --apply "" >/dev/null 2>&1 || rc=$?
check "apply: an empty --apply argument is usage, not a plan-only run" "[ $rc -eq 64 ]"
rc=0; "${apply_env[@]}" bash "$APPLY" access --target x >/dev/null 2>&1 || rc=$?
check "apply: no -target passthrough (usage)" "[ $rc -eq 64 ]"
reset_state
rc=0; err="$("${apply_env[@]}" DOPPLER_TOKEN_TF="$DTF_STANDIN_LIT" bash "$APPLY" access 2>&1 >/dev/null)" || rc=$?
check "apply: the loader's withheld DOPPLER_TOKEN_TF stand-in is refused by name before any call" "[ $rc -eq 10 ] && grep -q 'withheld DOPPLER_TOKEN_TF stand-in' <<<\"\$err\" && [ ! -s '$T/state/argv.log' ]"

# Guard 1 through the wrapper: a plan with one extra pair is refused; the exact set is admitted.
reset_state
cat >"$T/routes.sh" <<'EOF'
route() { return 1; }
EOF
plan_json access '. + [{address: "hcloud_firewall.factory_runner[0]", mode: "managed", change: {actions: ["create"]}}]' >"$T/tf/show.json"
rc=0; out="$("${apply_env[@]}" bash "$APPLY" access 2>&1)" || rc=$?
check "apply: refuses a plan that does not match the access set (Guard 1)" "[ $rc -eq 1 ] && grep -q 'Guard 1 refused' <<<\"\$out\""
check "apply: a refused plan leaves nothing in the tmpfs directory" "[ -z \"\$(ls -A '$T/xdg/factory-runner-apply' | grep '^plan\.')\" ]"
reset_state
plan_json access >"$T/tf/show.json"
rc=0; out="$("${apply_env[@]}" bash "$APPLY" access 2>&1)" || rc=$?
check "apply: admits the exact access set and saves the plan in tmpfs" "[ $rc -eq 0 ] && grep -q 'reviewed plan saved: $T/xdg/factory-runner-apply/plan\.' <<<\"\$out\""
check "apply: credentials never on any stub argv" "! grep -qE '$SYN_CF_TOKEN|$SYN_TF_TOKEN|SYNTHETICsecretAccessKey000' '$T/state/argv.log'"
check "apply: terraform plan runs through doppler run --no-fallback -p soleur -c dev" "grep -q '^doppler run --no-fallback -p soleur -c dev' '$T/state/argv.log'"
check "apply: no -var runner_* and no -target reach terraform" "! grep -qE -- '-var runner_|-target' '$T/state/argv.log'"
PLANFILE="$(sed -n 's/.*reviewed plan saved: \([^ ]*plan\.tfplan\).*/\1/p' <<<"$out")"
check "apply: the saved plan directory is 0700" "[ \"\$(stat -c %a \"\$(dirname '$PLANFILE')\" 2>/dev/null)\" = 700 ]"

reset_state
rc=0; out="$("${apply_env[@]}" bash "$APPLY" host 2>&1)" || rc=$?
check "apply: set host refused while runner_stage = access is committed (F11)" "[ $rc -eq 1 ] && grep -q 'set host needs runner_stage = \"host\" committed' <<<\"\$out\""
write_tfvars host null
rc=0; out="$("${apply_env[@]}" bash "$APPLY" host 2>&1)" || rc=$?
check "apply: refused when runner.auto.tfvars differs from origin/main (F11)" "[ $rc -eq 1 ] && grep -q 'differs from origin/main' <<<\"\$out\""
write_tfvars access null

reset_state
: >"$T/state/elsewhere.tfplan"
rc=0; out="$("${apply_env[@]}" bash "$APPLY" access --apply "$T/state/elsewhere.tfplan" 2>&1)" || rc=$?
check "apply: --apply refuses a plan outside its tmpfs directory" "[ $rc -eq 1 ] && grep -q 'takes a plan saved by runner-apply.sh' <<<\"\$out\" && [ ! -f '$T/state/applied.log' ]"
plan_json access >"$T/tf/show.json"
rc=0; "${apply_env[@]}" bash "$APPLY" access --apply "$PLANFILE" >/dev/null 2>&1 || rc=$?
check "apply: --apply of the reviewed access plan applies once and removes the plan" "[ $rc -eq 0 ] && [ \$(cat '$T/state/applied.log' | wc -l) -eq 1 ] && [ ! -e '$PLANFILE' ]"

# Host stage: mint, token check, re-plan; a re-plan that still carries the sentinel is refused and the
# just-minted slug is revoked by the EXIT trap.
write_tfvars host "$PIN"
git_commit_push host
host_routes() { # $1: download answer status for the token check
  cat >"$T/routes.sh" <<EOF
route() {
  case "\$1 \$2" in
    'POST https://api.doppler.com/v3/configs/config/tokens') printf '{"token":{"key":"$SYN_READ_TOKEN","slug":"$SYN_SLUG"}}\n200' ;;
    'DELETE https://api.doppler.com/v3/configs/config/tokens/token') echo revoked >>"$T/state/revoked"; printf '{}\n200' ;;
    'GET https://api.doppler.com/v3/configs/config/secrets/download?format=json&secrets=RUNNER_LUKS_KEY,BETTERSTACK_INGEST_TOKEN,BETTERSTACK_HEARTBEAT_URL')
      printf '{"RUNNER_LUKS_KEY":"synthetic-luks","BETTERSTACK_INGEST_TOKEN":"synthetic-ingest","BETTERSTACK_HEARTBEAT_URL":"https://uptime.betterstack.com/api/v1/heartbeat/synthetic"}\n$1' ;;
    'GET https://api.doppler.com/v3/configs/config/tokens?project=soleur-factory-runner&config=stg') printf '{"tokens":[{"slug":"$SYN_OLD_SLUG"},{"slug":"$SYN_SLUG"}]}\n200' ;;
    *) return 1 ;;
  esac
}
EOF
}
reset_state
host_routes 200
plan_json host >"$T/tf/show.json"
rc=0; out="$("${apply_env[@]}" bash "$APPLY" host 2>&1)" || rc=$?
check "apply: the reviewed host plan is made with the UNMINTED sentinel and no mint" "[ $rc -eq 0 ] && ! grep -q '^POST' '$T/state/requests.log' && ! grep -qv '^UNMINTED\$' '$T/state/tf-token.log'"
PLANFILE="$(sed -n 's/.*reviewed plan saved: \([^ ]*plan\.tfplan\).*/\1/p' <<<"$out")"
reset_state
host_routes 200
plan_json host >"$T/tf/show.1.json"
plan_json host >"$T/tf/show.2.json" # re-plan still reports the sentinel
rc=0; out="$("${apply_env[@]}" bash "$APPLY" host --apply "$PLANFILE" 2>&1)" || rc=$?
[ -n "${RST_DEBUG:-}" ] && { printf '%s\n' "$out"; cat "$T/state/requests.log"; } >&2
check "apply: refuses a server create that still carries the UNMINTED sentinel" "[ $rc -eq 1 ] && grep -q 'UNMINTED sentinel' <<<\"\$out\" && [ ! -f '$T/state/applied.log' ]"
check "apply: the EXIT trap revokes the just-minted slug after a refusal" "[ -f '$T/state/revoked' ] && grep -qF '$SYN_SLUG' '$T/state/body.log'"

reset_state
host_routes 200
plan_json host >"$T/tf/show.json"
"${apply_env[@]}" bash "$APPLY" host >"$T/state/out" 2>&1
PLANFILE="$(sed -n 's/.*reviewed plan saved: \([^ ]*plan\.tfplan\).*/\1/p' "$T/state/out")"
reset_state
host_routes 200
plan_json host >"$T/tf/show.1.json"
plan_json host . "$SYN_READ_TOKEN" >"$T/tf/show.2.json"
rc=0; out="$("${apply_env[@]}" bash "$APPLY" host --apply "$PLANFILE" 2>&1)" || rc=$?
[ -n "${RST_DEBUG:-}" ] && printf '%s\n' "$out" >&2
check "apply: host --apply mints, checks, re-plans with the token and applies once" "[ $rc -eq 0 ] && [ \$(wc -l <'$T/state/applied.log') -eq 1 ]"
check "apply: the read token reaches terraform only through TF_VAR_ (env), never argv" "grep -q '$SYN_READ_TOKEN' '$T/state/tf-token.log' && ! grep -q '$SYN_READ_TOKEN' '$T/state/argv.log'"
check "apply: the read token is never printed" "! grep -q '$SYN_READ_TOKEN' <<<\"\$out\""
check "apply: the token check prints names only" "grep -q 'token check: RUNNER_LUKS_KEY present' <<<\"\$out\" && ! grep -q 'synthetic-luks' <<<\"\$out\""
check "apply: no revoke after a successful apply without a post-apply heartbeat (AP-027)" "[ ! -f '$T/state/revoked' ] && grep -q 'pending revoke' <<<\"\$out\""
check "apply: the token count is printed" "grep -q 'read tokens on soleur-factory-runner/stg: 2' <<<\"\$out\""

reset_state
host_routes 403
plan_json host >"$T/tf/show.json"
"${apply_env[@]}" bash "$APPLY" host >"$T/state/out" 2>&1
PLANFILE="$(sed -n 's/.*reviewed plan saved: \([^ ]*plan\.tfplan\).*/\1/p' "$T/state/out")"
reset_state
host_routes 403
plan_json host >"$T/tf/show.1.json"
rc=0; out="$("${apply_env[@]}" bash "$APPLY" host --apply "$PLANFILE" 2>&1)" || rc=$?
check "apply: a token the download API rejects stops before any re-plan or apply" "[ $rc -eq 1 ] && [ ! -f '$T/state/applied.log' ] && [ -f '$T/state/revoked' ]"

# --- preflight preconditions per stage (F23 heartbeat from A1 on; DNS absent until A2 creates it) ---------------
cat >"$T/pf-routes.sh" <<'ROUTES'
route() {
  local cf=https://api.cloudflare.com/client/v4 acct=66d4f93f7397f196544e9fe84c3557c2 zone=951ce525552201ec6c696b24251abed7
  case "$1 $2" in
    "GET $cf/accounts/$acct/workers/scripts" | "GET $cf/accounts/$acct/access/apps" | "GET $cf/accounts/$acct/cfd_tunnel?per_page=1" | \
      "GET $cf/accounts/$acct/workflows" | "GET $cf/zones/$zone/dns_records?per_page=1") printf '{"result":[]}\n200' ;;
    "POST $cf/accounts/$acct/cfd_tunnel") printf '{"result":{"id":"preflight-tunnel-1"}}\n200' ;;
    "DELETE $cf/accounts/$acct/cfd_tunnel/preflight-tunnel-1") printf '{"result":{}}\n200' ;;
    "GET $cf/zones/$zone/dns_records?name=factory-runner-staging.soleur.ai") printf '%s\n%s' "$(cat "__STATE__/dns.json")" "$(cat "__STATE__/dns.st" 2>/dev/null || echo 200)" ;;
    "GET https://api.doppler.com/v3/me") printf '{"type":"personal","workplace":{"name":"Soleur"}}\n200' ;;
    "POST https://api.doppler.com/v3/projects") printf '{"project":{}}\n200' ;;
    "DELETE https://api.doppler.com/v3/projects/project") printf '{}\n200' ;;
    "GET https://api.hetzner.cloud/v1/servers?per_page=1") printf '{"meta":{"pagination":{"total_entries":0}}}\n200' ;;
    "GET https://api.hetzner.cloud/v1/server_types?name=cx23") printf '{"server_types":[{"locations":[{"name":"hel1","available":%s}]}]}\n200' "$(cat "__STATE__/avail" 2>/dev/null || echo true)" ;;
    "GET https://uptime.betterstack.com/api/v2/heartbeats?per_page=250") printf '%s\n200' "$(cat "__STATE__/hb.json")" ;;
    "PATCH https://uptime.betterstack.com/api/v2/heartbeats/4242") printf '{}\n200' ;;
    "POST https://api.doppler.com/v3/configs/config/tokens") printf '{"token":{"key":"__READ__","slug":"__SLUG__"}}\n200' ;;
    "DELETE https://api.doppler.com/v3/configs/config/tokens/token") echo revoked >>"__STATE__/revoked"; printf '{}\n200' ;;
    "GET https://api.doppler.com/v3/configs/config/secrets/download?format=json&secrets=RUNNER_LUKS_KEY,BETTERSTACK_INGEST_TOKEN,BETTERSTACK_HEARTBEAT_URL")
      printf '{"RUNNER_LUKS_KEY":"synthetic-luks","BETTERSTACK_INGEST_TOKEN":"synthetic-ingest","BETTERSTACK_HEARTBEAT_URL":"https://uptime.betterstack.com/api/v1/heartbeat/synthetic"}\n200' ;;
    "GET https://api.doppler.com/v3/configs/config/tokens?project=soleur-factory-runner&config=stg") printf '{"tokens":[{"slug":"__SLUG__"}]}\n200' ;;
    *) return 1 ;;
  esac
}
ROUTES
pf_routes() { # $1 heartbeat present (0|1), $2 dns: none|tunnel
  sed -e "s|__STATE__|$T/state|g" -e "s|__READ__|$SYN_READ_TOKEN|" -e "s|__SLUG__|$SYN_SLUG|g" "$T/pf-routes.sh" >"$T/routes.sh"
  if [ "$1" = 1 ]; then
    printf '%s' '{"data":[{"id":"4242","attributes":{"name":"soleur-factory-runner-stg","url":"https://uptime.betterstack.com/api/v1/heartbeat/SYNTHETIChb","paused":true}}]}' >"$T/state/hb.json"
  else
    printf '%s' '{"data":[]}' >"$T/state/hb.json"
  fi
  if [ "$2" = tunnel ]; then
    printf '%s' '{"result":[{"content":"00000000-0000-0000-0000-000000000001.cfargotunnel.com","proxied":true}]}' >"$T/state/dns.json"
  else
    printf '%s' '{"result":[]}' >"$T/state/dns.json"
  fi
}
reset_state; pf_routes 1 none
rc=0; out="$("${apply_env[@]}" bash "$APPLY" --preflight host 2>&1)" || rc=$?
check "preflight host: passes before A2 with no runner DNS record yet (the record is A2's to create)" "[ $rc -eq 0 ] && grep -q 'preflight ok: no factory-runner-staging.soleur.ai record yet' <<<\"\$out\""
reset_state; pf_routes 1 tunnel
rc=0; out="$("${apply_env[@]}" bash "$APPLY" --preflight host 2>&1)" || rc=$?
check "preflight host: an existing runner DNS record before A2 is a collision" "[ $rc -eq 1 ] && grep -q 'already exist before A2 creates it' <<<\"\$out\""
reset_state; pf_routes 1 tunnel
rc=0; out="$("${apply_env[@]}" bash "$APPLY" --preflight host-replace 2>&1)" || rc=$?
check "preflight host-replace: requires the proxied tunnel CNAME (host already deployed)" "[ $rc -eq 0 ] && grep -q 'is the proxied tunnel CNAME' <<<\"\$out\""
reset_state; pf_routes 0 none
rc=0; out="$("${apply_env[@]}" bash "$APPLY" --preflight host 2>&1)" || rc=$?
check "preflight host: a missing heartbeat fails from A1 on (F23)" "[ $rc -eq 1 ] && grep -q 'preflight FAIL: heartbeat soleur-factory-runner-stg not found' <<<\"\$out\""

# --- heartbeat pause before a set that replaces or removes the host --------------------------------------------
replace_plan() { plan_json host-replace '.' "${1:-UNMINTED}"; }
reset_state; pf_routes 1 tunnel
replace_plan >"$T/tf/show.json"
"${apply_env[@]}" bash "$APPLY" host-replace >"$T/state/out" 2>&1
PLANFILE="$(sed -n 's/.*reviewed plan saved: \([^ ]*plan\.tfplan\).*/\1/p' "$T/state/out")"
reset_state; pf_routes 1 tunnel
replace_plan >"$T/tf/show.1.json"
replace_plan "$SYN_READ_TOKEN" >"$T/tf/show.2.json"
rc=0; out="$("${apply_env[@]}" bash "$APPLY" host-replace --apply "$PLANFILE" 2>&1)" || rc=$?
patch_line="$(grep -n '^PATCH https://uptime.betterstack.com/api/v2/heartbeats/4242$' "$T/state/requests.log" | head -n1 | cut -d: -f1)"
apply_line="$(grep -n '^TF apply$' "$T/state/requests.log" | head -n1 | cut -d: -f1)"
check "apply: host-replace pauses the heartbeat before the apply" "[ $rc -eq 0 ] && [ -n '$patch_line' ] && [ -n '$apply_line' ] && [ '$patch_line' -lt '$apply_line' ]"
check "apply: host-replace prints the re-arm step (section 3.4 arm form after the new host's heartbeat)" "grep -q 're-arm: once the new host.s heartbeat is ok' <<<\"\$out\" && grep -q 'arm-heartbeats.sh --arm-one' <<<\"\$out\""
check "apply: the re-arm step is the whole runnable --arm-one command with its success line, not a runbook pointer (AN-3)" \
  "grep -qF \"exec bash apps/web-platform/infra/arm-heartbeats.sh --arm-one soleur-factory-runner-stg'\" <<<\"\$out\" && grep -q 'arm-one-result .*outcome=armed' <<<\"\$out\" && ! grep -q 'runbook section 3.4 arm form' <<<\"\$out\""
reset_state; pf_routes 0 tunnel
replace_plan >"$T/tf/show.json"
"${apply_env[@]}" bash "$APPLY" host-replace >"$T/state/out" 2>&1
PLANFILE="$(sed -n 's/.*reviewed plan saved: \([^ ]*plan\.tfplan\).*/\1/p' "$T/state/out")"
reset_state; pf_routes 0 tunnel
replace_plan >"$T/tf/show.1.json"
replace_plan "$SYN_READ_TOKEN" >"$T/tf/show.2.json"
rc=0; out="$("${apply_env[@]}" bash "$APPLY" host-replace --apply "$PLANFILE" 2>&1)" || rc=$?
check "apply: a heartbeat that cannot be paused stops the host replace before any apply" "[ $rc -eq 1 ] && [ ! -f '$T/state/applied.log' ] && grep -q 'could not be paused' <<<\"\$out\""
rc=0; "${apply_env[@]}" bash "$SB/scripts/create-betterstack-source.sh" --resume >/dev/null 2>&1 || rc=$?
check "betterstack: there is no off-runbook re-arm path (--resume is usage; arming is arm-heartbeats.sh)" "[ $rc -eq 64 ]"

# Apply 0 (none): the heartbeat PR lands before A1, so preflight does not require it yet.
write_tfvars none null
git_commit_push to-none
reset_state; pf_routes 0 none
rc=0; out="$("${apply_env[@]}" bash "$APPLY" --preflight none 2>&1)" || rc=$?
check "preflight none: Apply 0 passes without the heartbeat (F23: required from A1 on)" "[ $rc -eq 0 ] && grep -q 'preflight skip: heartbeat' <<<\"\$out\""

# rollback-host-to-access (no server create): pauses first and leaves the heartbeat paused.
write_tfvars access null
git_commit_push back-to-access
reset_state; pf_routes 1 tunnel
plan_json rollback-host-to-access >"$T/tf/show.json"
"${apply_env[@]}" bash "$APPLY" rollback-host-to-access >"$T/state/out" 2>&1
PLANFILE="$(sed -n 's/.*reviewed plan saved: \([^ ]*plan\.tfplan\).*/\1/p' "$T/state/out")"
reset_state; pf_routes 1 tunnel
plan_json rollback-host-to-access >"$T/tf/show.json"
rc=0; out="$("${apply_env[@]}" bash "$APPLY" rollback-host-to-access --apply "$PLANFILE" 2>&1)" || rc=$?
patch_line="$(grep -n '^PATCH ' "$T/state/requests.log" | head -n1 | cut -d: -f1)"
apply_line="$(grep -n '^TF apply$' "$T/state/requests.log" | head -n1 | cut -d: -f1)"
check "apply: a rollback that deletes the host pauses the heartbeat first and keeps it paused" "[ $rc -eq 0 ] && [ -n '$patch_line' ] && [ -n '$apply_line' ] && [ '$patch_line' -lt '$apply_line' ] && grep -q 'heartbeat stays paused' <<<\"\$out\""

# CQ-05: an in-place update of the server (a server_type resize powers it off) pauses the heartbeat too, without the
# quiesce shutdown (the provider powers it back on), and prints the re-arm step. The sandbox table admits the update.
cp "$SB/runner-expected-sets.json" "$T/sets.orig.json"
jq '.sets["rollback-host-to-access"] = [{address: "hcloud_server.factory_runner[0]", actions: ["update"]}]' "$T/sets.orig.json" >"$SB/runner-expected-sets.json"
git_commit_push sets-server-update
upd_plan() { # [$1 changed attribute, default server_type]: an in-place update of the server changing that attribute
  plan_json rollback-host-to-access "map(select(.address == \"hcloud_server.factory_runner[0]\") | .change.actions = [\"update\"]
    | .change.before = {server_type: \"cx22\", labels: {}, firewall_ids: [1]} | .change.after = .change.before
    | .change.after.${1:-server_type} = (if \"${1:-server_type}\" == \"server_type\" then \"cx32\" elif \"${1:-server_type}\" == \"labels\" then {role: \"runner\"} else [1, 2] end))"
}
reset_state; pf_routes 1 tunnel
upd_plan >"$T/tf/show.json"
"${apply_env[@]}" bash "$APPLY" rollback-host-to-access >"$T/state/out" 2>&1
PLANFILE="$(sed -n 's/.*reviewed plan saved: \([^ ]*plan\.tfplan\).*/\1/p' "$T/state/out")"
reset_state; pf_routes 1 tunnel
upd_plan >"$T/tf/show.json"
rc=0; out="$("${apply_env[@]}" bash "$APPLY" rollback-host-to-access --apply "$PLANFILE" 2>&1)" || rc=$?
patch_line="$(grep -n '^PATCH ' "$T/state/requests.log" | head -n1 | cut -d: -f1)"
apply_line="$(grep -n '^TF apply$' "$T/state/requests.log" | head -n1 | cut -d: -f1)"
check "apply: an in-place server update pauses the heartbeat first, without a quiesce shutdown, and prints the re-arm step" "[ $rc -eq 0 ] && [ -n '$patch_line' ] && [ -n '$apply_line' ] && [ '$patch_line' -lt '$apply_line' ] && ! grep -q 'actions/shutdown' '$T/state/requests.log' && grep -q 're-arm: once the host.s heartbeat is ok again after the in-place update' <<<\"\$out\" && grep -q 'arm-heartbeats.sh --arm-one' <<<\"\$out\""
# CQ-05b: only an update that power-cycles the host pauses; a labels or firewall_ids update never took it down, and a
# pause costs a manual re-arm.
for attr in labels firewall_ids; do
  reset_state; pf_routes 1 tunnel
  upd_plan "$attr" >"$T/tf/show.json"
  "${apply_env[@]}" bash "$APPLY" rollback-host-to-access >"$T/state/out" 2>&1
  PLANFILE="$(sed -n 's/.*reviewed plan saved: \([^ ]*plan\.tfplan\).*/\1/p' "$T/state/out")"
  reset_state; pf_routes 1 tunnel
  upd_plan "$attr" >"$T/tf/show.json"
  rc=0; out="$("${apply_env[@]}" bash "$APPLY" rollback-host-to-access --apply "$PLANFILE" 2>&1)" || rc=$?
  check "apply: an in-place $attr update of the server applies without pausing the heartbeat (CQ-05b)" "[ $rc -eq 0 ] && [ -f '$T/state/applied.log' ] && ! grep -q '^PATCH ' '$T/state/requests.log' && ! grep -q 're-arm' <<<\"\$out\""
done
# CQ-05b: an apply that fails after the pause prints that the heartbeat is paused and the re-arm step.
reset_state; pf_routes 1 tunnel
upd_plan >"$T/tf/show.json"
"${apply_env[@]}" bash "$APPLY" rollback-host-to-access >"$T/state/out" 2>&1
PLANFILE="$(sed -n 's/.*reviewed plan saved: \([^ ]*plan\.tfplan\).*/\1/p' "$T/state/out")"
reset_state; pf_routes 1 tunnel; : >"$T/state/apply.fail"
upd_plan >"$T/tf/show.json"
rc=0; out="$("${apply_env[@]}" bash "$APPLY" rollback-host-to-access --apply "$PLANFILE" 2>&1)" || rc=$?
check "apply: a failed apply after the heartbeat pause prints that it is paused and the re-arm step (CQ-05b)" "[ $rc -eq 1 ] && grep -q '^PATCH ' '$T/state/requests.log' && grep -q 'terraform apply failed' <<<\"\$out\" && grep -q 'is PAUSED, or was asked to pause, and set rollback-host-to-access did not complete' <<<\"\$out\" && grep -q 'arm-heartbeats.sh --arm-one' <<<\"\$out\""
check "apply: a set that never stopped the host does not say that it did" "! grep -qE 'shut down|will not start by itself' <<<\"\$out\""
cp "$T/sets.orig.json" "$SB/runner-expected-sets.json"
git_commit_push sets-restore

# =========================== runner-apply.sh: tree check, static window, credential matrix (#14500, #14501) ===========================
# Each state row matches its own refusal text: exit 1 alone would also pass on an unrelated refusal.
sb_restore() { # back to origin/main, stray files gone, the mutant directory kept
  local flag # one flag per call: update-index applies only the first kind when given both
  for flag in --no-assume-unchanged --no-skip-worktree; do git -C "$REPO" update-index "$flag" apps/factory-orchestrator/infra/worker.tf; done
  git -C "$REPO" fetch -q --no-tags origin main && git -C "$REPO" reset -q --hard origin/main
  git -C "$REPO" clean -fdxq -e .terraform -- apps/factory-orchestrator
}
no_plan_left() { [ -z "$(find "$T/xdg/factory-runner-apply" -mindepth 1 -maxdepth 1 -name 'plan.*' 2>/dev/null)" ]; }
drop_plans() { rm -rf "$T/xdg/factory-runner-apply"; }
make_plan() { # <set> [<fixture filter>]: a reviewed plan for the set; PLANFILE names it. Resets the state before and after.
  reset_state; pf_routes 1 tunnel
  plan_json "$1" "${2:-.}" >"$T/tf/show.json"
  "${apply_env[@]}" bash "$APPLY" "$1" >"$T/state/out" 2>&1
  PLANFILE="$(sed -n 's/.*reviewed plan saved: \([^ ]*plan\.tfplan\).*/\1/p' "$T/state/out")"
  [ -f "$PLANFILE" ] || bad "make_plan $1: no plan was saved ($(tail -n 1 "$T/state/out"))"
  reset_state; pf_routes 1 tunnel
  plan_json "$1" "${2:-.}" >"$T/tf/show.json"
}
run_apply() { # <args...>: sets rc and out, and leaves only the result file of this run
  rm -f "$RESULTS"/result.*
  rc=0; out="$("${apply_env[@]}" bash "$APPLY" "$@" 2>&1)" || rc=$?
  collect
  [ -z "${RST_DEBUG:-}" ] || printf '%s\n' "$out" >&2
}
RESULTS="$T/xdg/factory-runner-apply"
collect() { { printf '%s\n' "$out"; cat "$RESULTS"/result.* 2>/dev/null; } >>"$T/collected.log"; } # everything a run told someone
results() { find "$RESULTS" -maxdepth 1 -name 'result.*' 2>/dev/null | wc -l; }
recorded() { grep -qF -- "$1" "$RESULTS"/result.* 2>/dev/null; }
ended() { [ "$(results)" -eq 1 ] && [ "$(tail -n 1 "$RESULTS"/result.*)" = "exit=$1" ]; } # <code>: one result file with that last line
run_piped() { # <args...>: run_apply with stderr on a pipe whose reader ends when a hook runs $CLOSE_PIPE
  rm -f "$RESULTS"/result.* "$T/fifo"; mkfifo "$T/fifo"
  { while [ ! -e "$T/state/pipe.close" ]; do IFS= read -r -t 0.1 line && printf '%s\n' "$line"; done; exec <&-; : >"$T/state/pipe.closed"; } <"$T/fifo" >"$T/state/piped" &
  rc=0; "${apply_env[@]}" bash "$APPLY" "$@" 2>"$T/fifo" || rc=$?
  : >"$T/state/pipe.close"; wait "$!"
  out="$(cat "$T/state/piped")"; collect
}
CLOSE_PIPE=": >'$T/state/pipe.close'; for i in {1..100}; do [ ! -e '$T/state/pipe.closed' ] || break; sleep 0.1; done"
edited_copy() { # <sed expression>: the wrapper with one edit beside copies of the other scripts, where the tree check does not look; COPY names it
  rm -rf "$SB/.terraform"; mkdir -p "$SB/.terraform/lib"
  cp "$SB/scripts"/*.sh "$SB/.terraform/"; cp "$SB/scripts/lib/runner-http.sh" "$SB/.terraform/lib/"
  COPY="$SB/.terraform/runner-apply.sh"
  sed -i "$1" "$COPY"
  ! cmp -s "$SB/scripts/runner-apply.sh" "$COPY" || bad "edited_copy: the edit missed: $1"
}
refused() { # <needle>: the last run_apply exited 1 with that text
  [ "$rc" -eq 1 ] && grep -qF -- "$1" <<<"$out"
}
said() { grep -qF -- "$1" <<<"$out"; }
no_write() { ! grep -qE '^(PATCH|POST|PUT|DELETE|TF apply)' "$T/state/requests.log"; }
revoked() { grep -q '^DELETE https://api.doppler.com/v3/configs/config/tokens/token$' "$T/state/requests.log"; }
make_minted() { # [<filter of the reviewed plan>] [<filter of the minted re-plan>]: a reviewed host plan, ready for --apply
  make_plan host; host_routes 200
  plan_json host "${1:-.}" >"$T/tf/show.1.json"; plan_json host "${2:-.}" "$SYN_READ_TOKEN" >"$T/tf/show.2.json"
}
CRED_NAMES='CF_FACTORY_API_TOKEN|DOPPLER_TOKEN_TF|HCLOUD_TOKEN_FACTORY|CF_API_TOKEN_DNS_EDIT|TF_STATE_AWS_ACCESS_KEY_ID|TF_STATE_AWS_SECRET_ACCESS_KEY|BETTERSTACK_API_TOKEN|BETTERSTACK_QUERY_HOST|BETTERSTACK_QUERY_USERNAME|BETTERSTACK_QUERY_PASSWORD'
MINT_CMD='doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets DOPPLER_TOKEN_TF -- apps/factory-orchestrator/infra/scripts/mint-runner-read-token.sh'
STOPPED='the server is off or was asked to shut down, and will not start by itself'

write_tfvars access null; git_commit_push rows-access
# --- Guard 1: tree equality ---
tree_row() { # <label> <needle>: the tree edit is already made; a plan run is refused before terraform and leaves no plan
  reset_state; drop_plans; plan_json access >"$T/tf/show.json"
  run_apply access
  check "tree: $1 is refused before any terraform call" "refused '$2' && [ ! -s '$T/state/order.log' ] && no_plan_left"
  sb_restore
}
echo '# edit' >>"$SB/worker.tf"; tree_row 'an unstaged edit of a tracked file' 'differs from origin/main'
echo '# edit' >>"$SB/worker.tf"; git -C "$REPO" add -A; tree_row 'a staged edit of a tracked file' 'differs from origin/main'
echo '# edit' >>"$SB/worker.tf"; git -C "$REPO" add -A; git -C "$REPO" -c user.email=t@example.invalid -c user.name=t commit -qm local
tree_row 'a local commit that was not pushed' 'differs from origin/main'
for flag in skip-worktree assume-unchanged; do
  echo '# edit' >>"$SB/worker.tf"; git -C "$REPO" update-index "--$flag" apps/factory-orchestrator/infra/worker.tf
  tree_row "an edit hidden with $flag" 'has index entries git is told not to compare'
done
for f in x.auto.tfvars override.tf crash.log; do
  echo 'x = 1' >"$SB/$f"
  check "tree fixture: $f is ignored by the committed .gitignore" "git -C '$REPO' check-ignore -q apps/factory-orchestrator/infra/$f"
  tree_row "an ignored $f" 'holds untracked or ignored files'
done
echo x >"$SB/new.tf"; tree_row 'an untracked .tf file' 'holds untracked or ignored files'
for pair in 'ls-files|refused: git ls-files failed' '--others|refused: git ls-files --others failed' 'diff|refused: git diff failed' \
  'fetch|git fetch origin main failed' 'rev-parse|origin/main does not resolve to a commit'; do
  reset_state; drop_plans; plan_json access >"$T/tf/show.json"; echo "${pair%%|*}" >"$T/state/git.fail"
  run_apply access
  check "tree: a failing git ${pair%%|*} refuses (never read as clean)" "refused '${pair#*|}' && [ ! -s '$T/state/order.log' ]"
done
reset_state; drop_plans; plan_json access >"$T/tf/show.json"
printf '#!/bin/sh\n[ -n "$IN_FETCH" ] || echo ran >>"%s"\nexit 1\n' "$T/fsm.log" >"$T/fsm.sh"; chmod +x "$T/fsm.sh"
git -C "$REPO" config core.fsmonitor "$T/fsm.sh"; git -C "$REPO" diff --quiet; fsm_ctl="$(cat "$T/fsm.log" 2>/dev/null)"; rm -f "$T/fsm.log"
run_apply access
check "tree: a configured core.fsmonitor hook never answers for the comparison (a plain git diff does run it)" "[ $rc -eq 0 ] && [ -n '$fsm_ctl' ] && [ ! -e '$T/fsm.log' ]"
git -C "$REPO" config --unset core.fsmonitor
check "credentials: git fetch sees none of the ten credential names" "grep -qx HOME '$T/state/fetch.env' && ! grep -qxE '$CRED_NAMES' '$T/state/fetch.env'"
echo '{}' >"$SB/errored.tfstate"; reset_state; drop_plans
run_apply access
check "tree: infra/errored.tfstate has its own refusal, with the push line and never advice to delete it" \
  "refused 'do not delete it; push it with terraform state push' && [ ! -s '$T/state/order.log' ] && [ -f '$SB/errored.tfstate' ]"
sb_restore
echo '# edit' >>"$SB/worker.tf"; reset_state; pf_routes 1 none
run_apply --preflight access
check "tree: --preflight on an edited tree is refused before any request" "refused 'differs from origin/main' && [ ! -s '$T/state/requests.log' ]"
sb_restore
# Must pass: an edit outside the app, an empty directory and infra/.terraform/.
echo x >"$REPO/outside.txt"; mkdir -p "$SB/empty" "$SB/.terraform"; echo x >"$SB/.terraform/provider"
reset_state; drop_plans; plan_json access >"$T/tf/show.json"
run_apply access
check "tree: must pass with a file outside the app, an empty directory and infra/.terraform/ present" "[ $rc -eq 0 ] && grep -q 'reviewed plan saved' <<<\"\$out\""
rm -f "$REPO/outside.txt"; sb_restore
# The state backend saved in infra/.terraform/ must be the one main.tf names; the passing values come from main.tf.
be_val() { awk '/^  backend "s3" \{$/, /^  \}$/' "$INFRA_DIR/main.tf" | grep -E "^ *$1 " | cut -d'"' -f2; }
be_good="$(jq -n --arg b "$(be_val bucket)" --arg k "$(be_val key)" --arg s "$(be_val endpoints)" \
  '{backend: {type: "s3", config: {bucket: $b, key: $k, endpoints: {dynamodb: null, iam: null, s3: $s}}}}')"
while IFS='|' read -r label edit; do
  reset_state; drop_plans; plan_json access >"$T/tf/show.json"
  if [ "$edit" = - ]; then printf '{"backend":'; else jq "$edit" <<<"$be_good"; fi >"$SB/.terraform/terraform.tfstate"
  run_apply access
  if [ "$edit" = . ]; then check "backend: must pass, $label" "[ $rc -eq 0 ] && said 'reviewed plan saved'"
  else check "backend: $label is refused before any terraform call" "refused 'is initialised for another state backend than main.tf names' && [ ! -s '$T/state/order.log' ] && no_plan_left"; fi
done <<'EOF'
infra/.terraform/ initialised for the committed backend|.
another state key|.backend.config.key += ".old"
another bucket|.backend.config.bucket = "other"
another endpoint|.backend.config.endpoints.s3 = "https://other.invalid"
another backend type|.backend.type = "local"
an unreadable saved backend|-
EOF
rm -f "$SB/.terraform/terraform.tfstate"
# An edit while terraform runs.
reset_state; drop_plans; plan_json access >"$T/tf/show.json"; echo "echo '# edit' >>'$SB/worker.tf'" >"$T/state/on-plan"
run_apply access
check "tree: an edit during terraform plan is refused and the plan directory deleted" "refused 'differs from origin/main' && grep -q '^plan' '$T/state/order.log' && no_plan_left"
sb_restore
make_plan access; echo '# edit' >>"$SB/worker.tf"
run_apply access --apply "$PLANFILE"
check "tree: an edit between plan and --apply is refused, nothing applied" "refused 'differs from origin/main' && no_write"
sb_restore

# The app tree id in the plan directory name binds a saved plan to its tree (D6).
make_plan access; echo '# merged' >>"$SB/worker.tf"; git_commit_push moved
run_apply access --apply "$PLANFILE"
check "plan binding: origin/main moved inside the app since the plan -> re-plan, before show" "refused 'was not made on the' && grep -q 're-plan' <<<\"\$out\" && ! grep -q '^show' '$T/state/order.log' && no_write"
make_plan access; good="${PLANFILE%/plan.tfplan}"
for name in plan.AbC123 plan..AbC123 plan.zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz.AbC123 "${good##*/}x"; do
  mkdir -p "$T/xdg/factory-runner-apply/$name"; cp "$PLANFILE" "$T/xdg/factory-runner-apply/$name/plan.tfplan"; : >"$T/state/order.log"
  run_apply access --apply "$T/xdg/factory-runner-apply/$name/plan.tfplan"
  check "plan binding: a directory named ${name/${good##*/}/<current>} is refused before show" "refused 'was not made on the' && ! grep -q '^show' '$T/state/order.log' && no_write"
done
link="${good%.*}.LinkAA"; ln -s "$good" "$link"
run_apply access --apply "$link/plan.tfplan"
check "plan binding: a symlinked plan directory is refused" "refused 'the named plan is a symlink' && no_write"
rm -f "$link"; mkdir -p "$link"; ln -s "$PLANFILE" "$link/plan.tfplan"
run_apply access --apply "$link/plan.tfplan"
check "plan binding: a symlinked plan file is refused" "refused 'the named plan is a symlink' && no_write"
drop_plans
# The directory name binds the tree, not the set: Guard 1 runs again on the plan --apply names.
make_plan access; plan_json access '. + [{address: "hcloud_firewall.factory_runner[0]", mode: "managed", change: {actions: ["create"]}}]' >"$T/tf/show.json"
run_apply access --apply "$PLANFILE"
check "plan binding: Guard 1 refuses a named plan that is not the set's, applies nothing and removes the plan directory" "refused 'Guard 1 refused the reviewed plan for set access' && no_write && no_plan_left"
for how in plan apply; do
  if [ "$how" = plan ]; then reset_state; plan_json access >"$T/tf/show.json"; args=(access) needle='terraform show -json failed'
  else make_plan access; args=(access --apply "$PLANFILE") needle='terraform show -json of the reviewed plan failed'; fi
  echo "echo 'Error: synthetic show failure' >&2; exit 1" >"$T/state/on-show"
  run_apply "${args[@]}"
  check "show: a failing show on the $how path prints its stderr and leaves no plan" "refused '$needle' && said 'Error: synthetic show failure' && no_write && no_plan_left"
done
reset_state; plan_json access >"$T/tf/show.json"
run_apply access --dispatch-mode hetzner_tunnel
check "plan arguments: --dispatch-mode reaches terraform plan" "[ $rc -eq 0 ] && grep -q '^terraform .* plan .*-var factory_dispatch_mode=hetzner_tunnel' '$T/state/argv.log'"
make_plan access; echo "kill -TERM \"\$(cat '$T/state/wrapper.pid')\"; sleep 0.3" >"$T/state/on-apply"
run_apply access --apply "$PLANFILE"
check "signals: TERM during the apply of a set that mints nothing says COMPLETED and names no token" \
  "[ $rc -eq 143 ] && said 'the apply of set access COMPLETED' && ! said 'pending revoke'"
make_plan access; echo "kill -HUP \"\$(cat '$T/state/wrapper.pid')\" \$\$; sleep 0.3" >"$T/state/on-apply"
run_apply access --apply "$PLANFILE"
check "signals: HUP during the apply ends neither terraform nor the wrapper" "[ $rc -eq 0 ] && [ -f '$T/state/applied.log' ] && said 'applied set access'"
drop_plans

# --- Guard 2: the static window ---
base_env='HOME LC_ALL PATH '
reset_state; plan_json access >"$T/tf/show.json"; echo 1 >"$T/state/window.rc"
run_apply access
check "window: a failing main.test.sh --guard-only stops before terraform plan and shows its failing row" \
  "refused 'the static window (main.test.sh --guard-only) failed' && grep -q 'synthetic static-window row' <<<\"\$out\" && ! grep -q '^plan' '$T/state/order.log'"
reset_state; echo 1 >"$T/state/window.rc"; echo 'synthetic abort: unbound variable' >"$T/state/window.out"
run_apply access
check "window: a suite that aborts without a FAIL line shows the end of its output" "refused 'the static window (main.test.sh --guard-only) failed' && said 'synthetic abort: unbound variable'"
reset_state; plan_json access >"$T/tf/show.json"; echo 3 >"$T/state/fmt.rc"
run_apply access
check "window: a failing terraform fmt -check stops before the window and the plan" "refused 'terraform fmt -check failed' && ! grep -qE '^(plan|window)' '$T/state/order.log'"
reset_state; plan_json access >"$T/tf/show.json"
run_apply access
check "window: the order is fmt, window, plan, show" "[ $rc -eq 0 ] && [ \"\$(cut -f1 '$T/state/order.log' | tr '\n' ' ')\" = 'fmt window plan show ' ]"
check "window: fmt and the window see HOME, LC_ALL and PATH only" "[ \"\$(grep -E '^(fmt|window)' '$T/state/order.log' | cut -f2 | sort -u)\" = '$base_env' ]"
check "window: the real main.test.sh accepts --guard-only" "grep -qE '^[[:space:]]*--guard-only\) GUARD_ONLY=1 ;;' '$INFRA_DIR/main.test.sh'"

# --- S-03: the work directory is on a tmpfs ---
reset_state; echo ext2/ext3 >"$T/state/fstype"
run_apply access
check "tmpfs: XDG_RUNTIME_DIR on another filesystem is refused before any call" "refused 'is not on a tmpfs' && [ ! -s '$T/state/argv.log' ] && [ ! -s '$T/state/order.log' ]"

# --- Guard 3: the credential matrix ---
# One row per set and committed stage: <set> <stage> <enabled>, then what terraform plan gets (<hetzner> <dns>), what --apply
# also needs (<Better Stack API token> <Better Stack query login>) and what preflight wants (<DNS record> <heartbeat>).
# Every set of runner-expected-sets.json needs a row, so a new set must state its credentials here and in set_creds.
MATRIX='none none false - - - - absent skip
access access true hetzner - - - absent need
host host true hetzner dns - query absent need
host-replace host true hetzner dns pause query tunnel need
host-replace tunnel_up true hetzner dns pause query tunnel need
generation-rotation tunnel_up true hetzner dns pause query tunnel need
callback-rotation tunnel_up true hetzner dns pause query tunnel need
tunnel_up tunnel_up true hetzner dns - - tunnel need
rollback-tunnel_up-to-host host true hetzner dns - - tunnel need
rollback-host-to-access access true hetzner dns pause - tunnel need
rollback-access-to-none none true hetzner - - - absent need
token-rotation access true hetzner - - - absent need
token-rotation host true hetzner dns - - tunnel need
token-rotation tunnel_up true hetzner dns - - tunnel need
steady none false - - - - absent skip
steady none true hetzner - - - absent skip
steady access true hetzner - - - absent need
steady host true hetzner dns - - tunnel need
steady tunnel_up true hetzner dns - - tunnel need
revert-worker none false - - - - absent skip
revert-worker none true hetzner - - - absent skip
revert-worker access true hetzner - - - absent need
revert-worker host true hetzner dns - - tunnel need
revert-worker tunnel_up true hetzner dns - - tunnel need'
creds_of() { # <set> <stage> <enabled> <read token or empty>: set_creds alone
  SET="$1" STAGE="$2" ENABLED="$3" READ_TOKEN="$4" bash -uc 'eval "$(sed -n "/^set_creds() {/,/^}/p" "$1")"; set_creds; printf "%s " "${CREDS[@]}"' _ "$SB/scripts/runner-apply.sh"
}
want_creds() { # <hetzner> <dns>
  printf 'TF_VAR_cf_factory_api_token=CF_FACTORY_API_TOKEN TF_VAR_doppler_token_tf=DOPPLER_TOKEN_TF '
  [ "$1" = - ] || printf 'TF_VAR_hcloud_token_factory=HCLOUD_TOKEN_FACTORY '
  [ "$2" = - ] || printf 'TF_VAR_cf_api_token_dns_edit=CF_API_TOKEN_DNS_EDIT '
}
# shellcheck disable=SC2016 # expanded by the inner shell
rules_of() { # <set> <stage> <enabled>: the names need_creds asks for on --apply, then preflight's DNS and heartbeat rules
  SET="$1" STAGE="$2" ENABLED="$3" bash -uc '
    need() { printf "%s " "$@"; }
    die() { printf "die:%s " "$2"; exit 1; }
    eval "$(sed -n "/^SERVER_CREATING=/p; /^set_creds() {/,/^}/p; /^need_creds() {/,/^}/p" "$1")"
    APPLY_PLAN=x READ_TOKEN=""; need_creds
    eval "dns_rule() { $(sed -n "/^  local dns_want\$/,/^  esac\$/p" "$1")
      printf \"%s \" \"\$dns_want\"; }"; dns_rule
    eval "if $(sed -n "s/^  if \(\[ \"\$SET\" = none \] .*\); then\$/\1/p" "$1"); then echo skip; else echo need; fi"' _ "$SB/scripts/runner-apply.sh" 2>&1
}
want_rules() { # <hetzner> <dns> <pause> <query> <record> <heartbeat>
  printf 'TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY CF_FACTORY_API_TOKEN DOPPLER_TOKEN_TF '
  [ "$1" = - ] || printf 'HCLOUD_TOKEN_FACTORY '
  [ "$2" = - ] || printf 'CF_API_TOKEN_DNS_EDIT '
  [ "$3" = - ] || printf 'BETTERSTACK_API_TOKEN '
  [ "$4" = - ] || printf 'BETTERSTACK_QUERY_HOST BETTERSTACK_QUERY_USERNAME BETTERSTACK_QUERY_PASSWORD '
  printf '%s %s' "$5" "$6"
}
while read -r s st en h d b q rec hb; do
  got="$(creds_of "$s" "$st" "$en" '')"
  check "matrix: $s at stage $st, enabled $en exports exactly its credentials [$got]" "[ '$got' = '$(want_creds "$h" "$d")' ]"
  got="$(rules_of "$s" "$st" "$en")"
  check "matrix: $s at stage $st, enabled $en: --apply names, DNS record and heartbeat [$got]" "[ \"\$got\" = '$(want_rules "$h" "$d" "$b" "$q" "$rec" "$hb")' ]"
done <<<"$MATRIX"
# A row that a set gains later must bring its credential: the need of each set is derived from its expected pairs.
m_short="$(jq -r --arg m "$MATRIX" '.sets as $sets | $m | split("\n")[] | split(" ") as $r | $sets[$r[0]] as $rows
  | def has(f): any($rows[]; f); def server: .address == "hcloud_server.factory_runner[0]";
    [[3, "hetzner", has(.address | startswith("hcloud_"))], [4, "dns", has(.address | startswith("cloudflare_dns_record."))],
     [5, "pause", has((server or (.address | startswith("hcloud_volume_attachment."))) and (.actions | index("delete") != null))],
     [6, "query", has(server and (.actions | index("create") != null))]][]
  | select(.[2] and $r[.[0]] != .[1]) | "\($r[0]):\($r[1]):\(.[1])"' "$INFRA_DIR/runner-expected-sets.json" 2>&1 | tr '\n' ' ')"
check "matrix: every set whose expected pairs touch Hetzner, the DNS record or the server has that credential in each row [$m_short]" "[ -z '$m_short' ]"
c_set="$(sed -n '/^set_creds() {/,/^}/p' "$SCRIPT_DIR/runner-apply.sh" | grep -v '^ *#' | grep -oE 'TF_VAR_[a-z_]+=' | sed 's/^TF_VAR_//; s/=$//' | LC_ALL=C sort -u | tr '\n' ' ')"
c_judged="$(sed -n '/^check_plan_creds() {/,/^}/p' "$SCRIPT_DIR/runner-apply.sh" | sed -n 's/^  for name in \(cf_.*\); do$/\1/p' | tr ' ' '\n' | LC_ALL=C sort -u | tr '\n' ' ')"
check "matrix: check_plan_creds judges exactly the credentials set_creds can export [$c_set| $c_judged]" "[ -n '$c_set' ] && [ '$c_set' = '$c_judged' ]"
check "matrix: a minted read token is added" "[ '$(creds_of host host true x)' = '$(want_creds hetzner dns)TF_VAR_runner_doppler_read_token=READ_TOKEN ' ]"
m_sets="$(cut -d' ' -f1 <<<"$MATRIX" | LC_ALL=C sort -u | tr '\n' ' ')"
j_sets="$(jq -r '.sets | keys[]' "$INFRA_DIR/runner-expected-sets.json" | LC_ALL=C sort -u | tr '\n' ' ')"
w_sets="$(sed -n 's/^SETS=" \(.*\) "$/\1/p' "$SCRIPT_DIR/runner-apply.sh" | tr ' ' '\n' | LC_ALL=C sort -u | tr '\n' ' ')"
m_missing=""; for s in $j_sets; do case " $m_sets" in *" $s "*) ;; *) m_missing="$m_missing $s" ;; esac; done
check "matrix: every set in runner-expected-sets.json has a row, and runner-apply.sh knows exactly those sets [no row:$m_missing; json: $j_sets| script: $w_sets]" \
  "[ -n '$j_sets' ] && [ '$w_sets' = '$j_sets' ] && [ -z '$m_missing' ]"

# Exact name sets at the terraform process, in four full runs.
aws_env='AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY HOME LC_ALL PATH TF_CLI_CONFIG_FILE TF_IN_AUTOMATION TF_WORKSPACE '
names_ok() { # <verb> <names>: every call of that verb saw exactly these names, and there was one
  [ "$(grep "^$1	" "$T/state/order.log" | cut -f2 | sort -u)" = "$2" ]
}
plan_env() { # <hetzner|-> <dns|-> <read|->
  printf 'AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY HOME LC_ALL PATH TF_CLI_CONFIG_FILE TF_IN_AUTOMATION '
  [ "$2" = - ] || printf 'TF_VAR_cf_api_token_dns_edit '
  printf 'TF_VAR_cf_factory_api_token TF_VAR_doppler_token_tf TF_VAR_factory_supabase_service_role_key TF_VAR_factory_supabase_url '
  [ "$1" = - ] || printf 'TF_VAR_hcloud_token_factory '
  [ "$3" = - ] || printf 'TF_VAR_runner_doppler_read_token '
  printf 'TF_WORKSPACE '
}
write_tfvars none null; git_commit_push rows-none
reset_state; plan_json none >"$T/tf/show.json"
rc=0; out="$("${apply_env[@]}" HCLOUD_TOKEN_FACTORY= CF_API_TOKEN_DNS_EDIT= bash "$APPLY" none 2>&1)" || rc=$?
check "matrix: Apply 0 (none) plans with neither the Hetzner nor the DNS token set" "[ $rc -eq 0 ]"
reset_state; plan_json none >"$T/tf/show.json"
run_apply none
check "matrix: a none plan sees exactly its names even when every credential is set" "[ $rc -eq 0 ] && names_ok plan '$(plan_env - - -)' && names_ok show '$aws_env'"
write_tfvars access null; git_commit_push rows-access2
reset_state; plan_json access >"$T/tf/show.json"
rc=0; out="$("${apply_env[@]}" CF_API_TOKEN_DNS_EDIT= bash "$APPLY" access 2>&1)" || rc=$?
check "matrix: access plans with no DNS token" "[ $rc -eq 0 ] && names_ok plan '$(plan_env hetzner - -)'"
reset_state; plan_json rollback-host-to-access >"$T/tf/show.json"
run_apply rollback-host-to-access
check "matrix: rollback-host-to-access plans with the DNS token at stage access" "[ $rc -eq 0 ] && names_ok plan '$(plan_env hetzner dns -)'"
drop_plans
reset_state
"$STUB/doppler" run --no-fallback -p soleur -c dev --preserve-env=PATH -- /usr/bin/env >"$T/state/canary" 2>&1
check "matrix control: the doppler stub leaks its canary when --only-secrets is missing" "grep -q '^DOPPLER_STUB_CANARY=leaked\$' '$T/state/canary'"

# The credential values inside the saved plan (D5): judged by name before the host is touched.
PRIOR='{prior_state: {values: {root_module: {resources: [{address: "hcloud_server.factory_runner[0]", values: {id: 777}}]}}}}'
pv_fixture() { # <set> <jq edit on .variables>: the --apply show answers with the plan's variables edited
  plan_json "$1" | jq "(. + $PRIOR) | $2" >"$T/tf/show.json"
}
for spec in 'hcloud_token_factory|"SYNTHETIColdHetznerToken"|an old Hetzner token' 'doppler_token_tf|null|no Doppler token' \
  'cf_factory_api_token|"SYNTHETIColdCfToken"|an old Cloudflare token' 'cf_api_token_dns_edit|null|no DNS token' \
  'factory_supabase_url|""|an empty Supabase URL' 'factory_supabase_service_role_key|null|no Supabase key'; do
  IFS='|' read -r v val why <<<"$spec"
  want="does not hold the current value of TF_VAR_$v"
  case "$v" in factory_supabase_*) want="holds no value for TF_VAR_$v" ;; esac # only checked to be there
  make_plan rollback-host-to-access; pv_fixture rollback-host-to-access ".variables.$v = {value: $val}"
  run_apply rollback-host-to-access --apply "$PLANFILE"
  check "plan values: a host-deleting plan with $why is refused by name; no pause, shutdown or apply" \
    "refused '$want; nothing applied, re-plan' && no_write && ! grep -q SYNTHETICold <<<\"\$out\""
done
make_plan access; pv_fixture access '.variables.cf_api_token_dns_edit = {value: "SYNTHETICstray"}'
run_apply access --apply "$PLANFILE"
check "plan values: a plan holding a credential its set does not need is refused by name" "refused 'does not hold the current value of TF_VAR_cf_api_token_dns_edit' && no_write"

# --- the tree is checked again on both sides of the host change ---
quiesce_routes() { # <command the shutdown request runs> [<status after it, default off>] [<status before it, default running>] [<its answer, default 201>]
  pf_routes 1 tunnel
  cat >>"$T/routes.sh" <<EOF
eval "base_\$(declare -f route)"
route() {
  case "\$1 \$2" in
    'POST https://api.hetzner.cloud/v1/servers/777/actions/shutdown') $1; : >'$T/state/shutdown.asked'; printf '{}\n${4:-201}' ;;
    'GET https://api.hetzner.cloud/v1/servers/777')
      if [ -e '$T/state/shutdown.asked' ]; then printf '{"server":{"status":"${2:-off}"}}\n200'; else printf '{"server":{"status":"${3:-running}"}}\n200'; fi ;;
    *) base_route "\$@" ;;
  esac
}
EOF
}
make_plan rollback-host-to-access; pv_fixture rollback-host-to-access .; quiesce_routes :
run_apply rollback-host-to-access --apply "$PLANFILE"
check "tree: must pass, a clean rollback pauses, stops the host and applies" "[ $rc -eq 0 ] && grep -q '^PATCH' '$T/state/requests.log' && grep -q 'actions/shutdown' '$T/state/requests.log' && [ -f '$T/state/applied.log' ]"
check "matrix: apply and show see the AWS pair only" "names_ok apply '$aws_env' && names_ok show '$aws_env'"
make_plan rollback-host-to-access; pv_fixture rollback-host-to-access .; quiesce_routes "echo '// edit' >>'$SB/../worker/dist/index.js'"
run_apply rollback-host-to-access --apply "$PLANFILE"
check "tree: a Worker bundle edited during the quiesce is refused, nothing applied, and the pause is reported" \
  "refused 'differs from origin/main' && grep -q 'actions/shutdown' '$T/state/requests.log' && [ ! -f '$T/state/applied.log' ] && grep -q 'is PAUSED' <<<\"\$out\""
check "quiesce: a refusal after the shutdown request says the server will not start by itself" "said '$STOPPED; nothing was applied'"
sb_restore
# since_ok <mark file> <line needle>: every --since on the output lines with that needle is at or after the marked time.
now_mark() { printf '%s' "sleep 1.1; date -u +%Y-%m-%dT%H:%M:%SZ >'$T/state/$1'"; }
since_ok() { grep -F -- "$2" <<<"$out" | grep -oE -- '--since [0-9TZ:-]+' | awk -v m="$(cat "$T/state/$1")" '{ n++; if ($2 < m) bad = 1 } END { exit !(m != "" && n && !bad) }'; }
make_plan rollback-host-to-access; pv_fixture rollback-host-to-access .; quiesce_routes "$(now_mark shutdown.at)" running
run_apply rollback-host-to-access --apply "$PLANFILE"
check "quiesce: after a failed stop, the re-arm step counts no heartbeat sent before the shutdown request" "[ $rc -eq 1 ] && since_ok shutdown.at 're-arm it with'"
check "quiesce: a server that does not reach off in time stops the run and says the same" \
  "refused 'did not reach status off within the bound; no apply was started' && said '$STOPPED; nothing was applied' && ! grep -q '^apply' '$T/state/order.log'"
make_plan rollback-host-to-access; pv_fixture rollback-host-to-access .; quiesce_routes : off running 500
run_apply rollback-host-to-access --apply "$PLANFILE"
check "quiesce: a shutdown request without a clear answer stops the run and says the server may be off" \
  "refused 'quiesce: shutdown answered 500' && said '$STOPPED; nothing was applied' && ! grep -q '^apply' '$T/state/order.log'"
make_plan rollback-host-to-access; pv_fixture rollback-host-to-access .; quiesce_routes : off off 422
run_apply rollback-host-to-access --apply "$PLANFILE"
check "quiesce: a server that is already off gets no second shutdown request, and the set is applied" \
  "[ $rc -eq 0 ] && said 'server 777 is already off' && ! grep -q 'actions/shutdown' '$T/state/requests.log' && [ -f '$T/state/applied.log' ]"
make_plan rollback-host-to-access; pv_fixture rollback-host-to-access .
sed -i "s|\"PATCH https://uptime.betterstack.com/api/v2/heartbeats/4242\") |&kill -TERM \"\$(cat '$T/state/wrapper.pid')\"; sleep 0.3; |" "$T/routes.sh"
run_apply rollback-host-to-access --apply "$PLANFILE"
check "signals: TERM during the heartbeat pause still says that it may be paused and prints the re-arm step" \
  "[ $rc -eq 143 ] && grep -q '^PATCH ' '$T/state/requests.log' && said 'is PAUSED, or was asked to pause' && said 'arm-heartbeats.sh --arm-one' && ! grep -qE 'actions/shutdown|^TF apply' '$T/state/requests.log'"
make_plan rollback-host-to-access; pv_fixture rollback-host-to-access .; echo "echo '# edit' >>'$SB/worker.tf'" >"$T/state/on-show"
run_apply rollback-host-to-access --apply "$PLANFILE"
check "tree: an edit during the --apply show is refused before the pause" "refused 'differs from origin/main' && grep -q '^show' '$T/state/order.log' && no_write && ! said 'asked to shut down'"
sb_restore
make_plan rollback-host-to-access; pv_fixture rollback-host-to-access .; quiesce_routes :; : >"$T/state/apply.fail"
echo "[ \"\$1\" != apply ] || echo '{}' >'$SB/errored.tfstate'" >"$T/state/on-apply"
run_apply rollback-host-to-access --apply "$PLANFILE"
check "apply failure: names the resource with the error's detail, says do not retry or roll back, and prints the errored.tfstate line" \
  "refused 'do not retry or roll back; see runbook section 3.0' && grep -qF '  with hcloud_server.factory_runner[0],' <<<\"\$out\" && said 'synthetic detail: no capacity' && grep -q 'push it with terraform state push' <<<\"\$out\""
check "apply failure: after a quiesce it says the server was shut down before the apply" "said 'the server was shut down before the apply: it may be off or removed' && ! said 'nothing was applied'"
sb_restore; drop_plans

# --- the minted host apply ---
write_tfvars host "$PIN"; git_commit_push rows-host
for n in CF_FACTORY_API_TOKEN DOPPLER_TOKEN_TF HCLOUD_TOKEN_FACTORY CF_API_TOKEN_DNS_EDIT TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY; do
  reset_state; plan_json host >"$T/tf/show.json"
  rc=0; out="$("${apply_env[@]}" "$n=" bash "$APPLY" host 2>&1)" || rc=$?
  check "matrix: set host without $n is refused by name before terraform (exit 10)" "[ $rc -eq 10 ] && grep -qF 'no-credential ($n)' <<<\"\$out\" && [ ! -s '$T/state/order.log' ]"
done
make_plan host
for n in BETTERSTACK_QUERY_HOST BETTERSTACK_QUERY_USERNAME BETTERSTACK_QUERY_PASSWORD; do
  rc=0; out="$("${apply_env[@]}" "$n=" bash "$APPLY" host --apply "$PLANFILE" 2>&1)" || rc=$?
  check "matrix: host --apply without $n is refused by name before any mint (exit 10)" "[ $rc -eq 10 ] && grep -qF 'no-credential ($n)' <<<\"\$out\" && [ ! -s '$T/state/order.log' ]"
done
rc=0; out="$("${apply_env[@]}" BETTERSTACK_API_TOKEN= bash "$APPLY" host-replace --apply "$PLANFILE" 2>&1)" || rc=$?
check "matrix: host-replace --apply without BETTERSTACK_API_TOKEN is refused by name before terraform" "[ $rc -eq 10 ] && grep -qF 'no-credential (BETTERSTACK_API_TOKEN)' <<<\"\$out\" && [ ! -s '$T/state/order.log' ]"
echo 1 >"$T/state/window.rc"
run_apply host --apply "$PLANFILE"
check "result file: a refusal before the run is armed leaves none" "[ $rc -eq 1 ] && [ \$(results) -eq 0 ]"
check "window: a failing window stops --apply before show and the mint" "refused 'the static window' && ! grep -qE '^(show|http)' '$T/state/order.log'"
reset_state; host_routes 200; plan_json host >"$T/tf/show.1.json"; plan_json host . "$SYN_READ_TOKEN" >"$T/tf/show.2.json"
run_apply host --apply "$PLANFILE"
order="$(sed -e 's|^http	POST .*/tokens$|mint|' "$T/state/order.log" | cut -f1 | grep -v '^http$' | tr '\n' ' ')"
check "window: a minted apply runs fmt, window, show, mint, plan, show, apply in that order [$order]" "[ $rc -eq 0 ] && [ '$order' = 'fmt window show mint plan show apply ' ]"
check "result file: a completed host apply leaves one 0600 file with the set, the tree, the start, the slug and the exit code" \
  "ended 0 && [ \"\$(stat -c %a \"$RESULTS\"/result.*)\" = 600 ] && [ -f \"\$(echo \"$RESULTS\"/result.20*Z.host.??????)\" ] && grep -qE 'set host on app tree [0-9a-f]{40}' < <(head -n 1 \"$RESULTS\"/result.*) && recorded 'apply of set host started 2' && recorded 'minted the read token slug $SYN_SLUG' && recorded 'applied set host' && [ \$(grep -cF \"$RESULTS/result.\" <<<\"\$out\") -eq 1 ]"
check "matrix: the minted re-plan adds the read token; both shows and the apply see the AWS pair only" "names_ok plan '$(plan_env hetzner dns read)' && names_ok show '$aws_env' && names_ok apply '$aws_env'"
make_plan host; host_routes 200
sed -i "s|'POST https://api.doppler.com/v3/configs/config/tokens') |&echo '# edit' >>'$SB/worker.tf'; |" "$T/routes.sh"
run_apply host --apply "$PLANFILE"
check "tree: an edit during the mint is refused before the re-plan, and the new slug is revoked" "refused 'differs from origin/main' && ! grep -q '^plan' '$T/state/order.log' && [ -f '$T/state/revoked' ] && [ ! -f '$T/state/applied.log' ]"
sb_restore
make_plan host; host_routes 200; plan_json host >"$T/tf/show.1.json"; plan_json host . dp.st.stg.SYNTHETICanotherToken000000000 >"$T/tf/show.2.json"
run_apply host --apply "$PLANFILE"
check "plan values: a minted re-plan holding another read token is refused and the new slug revoked" "refused 'does not hold the current value of TF_VAR_runner_doppler_read_token' && [ -f '$T/state/revoked' ] && [ ! -f '$T/state/applied.log' ]"
make_minted . 'map(select(.address != "hcloud_firewall.factory_runner[0]"))'
run_apply host --apply "$PLANFILE"
check "token: a minted re-plan that differs from the reviewed plan is refused before the apply and the new slug is revoked" \
  "refused 'the minted re-plan differs from the reviewed plan' && said 'minted the read token slug $SYN_SLUG' && revoked && ! said 'NOT revoked' && ! grep -q '^apply' '$T/state/order.log'"
# An import is invisible to the change list, so only Guard 1 on the re-plan can refuse it.
make_minted . 'map(if .address == "hcloud_server.factory_runner[0]" then .change.importing = {id: "777"} else . end)'
run_apply host --apply "$PLANFILE"
check "plan binding: Guard 1 runs on the minted re-plan too, and the new slug is revoked" "refused 'Guard 1 refused the minted re-plan' && revoked && ! grep -q '^apply' '$T/state/order.log'"
# The dispatch mode is a variable, so no pair of the change list shows it (SHIP-1).
make_modes() { # <mode of the reviewed plan> <mode of the minted re-plan>, as JSON, or - for a plan without the variable
  local n=0 m
  make_minted
  for m in "$1" "$2"; do
    n=$((n + 1)); [ "$m" != - ] || continue
    jq --argjson m "$m" '.variables.factory_dispatch_mode = {value: $m}' "$T/tf/show.$n.json" >"$T/tf/edit.json" && mv "$T/tf/edit.json" "$T/tf/show.$n.json"
  done
}
for spec in '"staging_sink" "hetzner_tunnel" another mode' '"staging_sink" - no mode' '- "hetzner_tunnel" a mode that the reviewed plan does not hold'; do
  read -r a b why <<<"$spec"
  make_modes "$a" "$b"
  run_apply host --apply "$PLANFILE"
  check "dispatch mode: a minted re-plan with $why is refused before the apply and the new slug is revoked" \
    "refused 'the minted re-plan has another factory_dispatch_mode than the reviewed plan' && revoked && ! grep -q '^apply' '$T/state/order.log'"
done
make_modes '"hetzner_tunnel"' '"hetzner_tunnel"'
run_apply host --apply "$PLANFILE"
check "dispatch mode: must pass, equal modes are applied (no mode in either plan: every other minted row)" "[ $rc -eq 0 ] && [ -f '$T/state/applied.log' ]"
make_modes '"staging_sink"' '"hetzner_tunnel"'; edited_copy '/another factory_dispatch_mode/d'
APPLY="$COPY" run_apply host --apply "$PLANFILE"
check "dispatch mode: control, without the comparison the other mode is applied" "[ $rc -eq 0 ] && [ -f '$T/state/applied.log' ]"
rm -rf "$SB/.terraform"
# curl that ends before its status line leaves the body, with the secrets, where the status is read.
make_minted; host_routes ''
run_apply host --apply "$PLANFILE"
check "token: a download answer without a status is refused as no-status, and the body is not printed" \
  "refused 'rejected by the Doppler download API (no-status)' && revoked && ! said synthetic-luks && ! recorded synthetic-luks"
# --- the result file when nobody reads the output any more (SHIP-2) ---
make_minted; echo "$CLOSE_PIPE" >"$T/state/on-show"
jq '.resource_changes = .resource_changes[1:]' "$T/tf/show.1.json" >"$T/tf/edit.json" && mv "$T/tf/edit.json" "$T/tf/show.1.json"
run_piped host --apply "$PLANFILE"
check "result file: a pipe that closes before a refusal ends the run with 141; the file holds the refusal and nothing was written" \
  "[ $rc -eq 141 ] && ended 141 && recorded 'Guard 1 refused the reviewed plan' && ! said 'Guard 1 refused' && no_write"
make_minted; echo "$CLOSE_PIPE" >"$T/state/on-apply"
run_piped host --apply "$PLANFILE"
check "result file: a pipe that closes during a host apply does not stop the run; the file holds the pending revoke and exit 0" \
  "[ $rc -eq 0 ] && ended 0 && recorded 'applied set host' && recorded 'pending revoke' && ! said 'applied set host'"
make_minted; echo "kill -KILL \"\$(cat '$T/state/wrapper.pid')\"; exit 1" >"$T/state/on-apply"
run_apply host --apply "$PLANFILE" 2>/dev/null
check "result file: a killed run leaves the start of its apply and no exit line" \
  "[ $rc -eq 137 ] && [ \$(results) -eq 1 ] && recorded 'apply of set host started 2' && ! grep -q '^exit=' \"$RESULTS\"/result.*"
drop_plans
make_minted; : >"$T/state/mktemp.fail"
run_apply host --apply "$PLANFILE"
check "result file: a file that cannot be created refuses the run before any write and keeps the reviewed plan" \
  "refused 'the result file of this run could not be created' && no_write && [ -f '$PLANFILE' ] && [ \$(results) -eq 0 ]"
drop_plans
# From the start of the apply on, a new server may hold the token: it is kept, with the command that revokes it (D8).
kept() { ! revoked && said "the minted read token (slug $SYN_SLUG) was NOT revoked" && said "$MINT_CMD --revoke-slug $SYN_SLUG" && said 'the apply of set host did not complete'; }
make_minted; : >"$T/state/apply.fail"
printf '%s\n' "echo 'hcloud_firewall.factory_runner[0]: Creating...'" "echo 'hcloud_server.factory_runner[0]: Creation complete after 9s [id=777]'" >"$T/state/on-apply"
run_apply host --apply "$PLANFILE"
check "token: a server-creating apply that fails after it started keeps the minted token and prints the slug and the server lines of the log" \
  "refused 'terraform apply failed: do not retry or roll back' && ended 1 && recorded 'terraform apply failed' && recorded 'was NOT revoked' && ! recorded 'Creation complete' && kept && said 'hcloud_server.factory_runner[0]: Creation complete after 9s [id=777]' && ! said 'hcloud_firewall.factory_runner[0]:'"
for sig in 'INT 130' 'TERM 143'; do
  s="${sig% *}" code="${sig#* }"
  on_signal="kill -$s \"\$(cat '$T/state/wrapper.pid')\"; sleep 0.5; [ ! -f \"\$5\" ] || echo stub-ended >>'$T/state/order.log'"
  make_minted; echo "$on_signal" >"$T/state/on-apply"
  run_apply host --apply "$PLANFILE"
  check "signals: $s during an apply that completes waits for terraform, says COMPLETED, keeps the token and names the pending revoke" \
    "[ $rc -eq $code ] && grep -qx stub-ended '$T/state/order.log' && [ -f '$T/state/applied.log' ] && ! revoked && said 'applied set host (server created' && said 'the apply of set host COMPLETED' && said '$MINT_CMD --revoke-others $SYN_SLUG' && ! said 'did not complete' && no_plan_left"
  make_minted; : >"$T/state/apply.fail"; echo "$on_signal" >"$T/state/on-apply"
  run_apply host --apply "$PLANFILE"
  check "signals: $s during an apply that fails still prints the error's detail and keeps the token" \
    "[ $rc -eq $code ] && grep -qx stub-ended '$T/state/order.log' && said 'synthetic detail: no capacity' && said 'terraform apply failed' && kept && no_plan_left"
done
for sig in 'HUP 129' 'INT 130' 'TERM 143'; do
  s="${sig% *}" code="${sig#* }"
  make_minted
  sed -i "s|'POST https://api.doppler.com/v3/configs/config/tokens') |&kill -$s \"\$(cat '$T/state/wrapper.pid')\"; sleep 0.3; |" "$T/routes.sh"
  run_apply host --apply "$PLANFILE"
  check "signals: $s during the mint revokes the slug read from the mint's own log" "[ $rc -eq $code ] && revoked && grep -qF '$SYN_SLUG' '$T/state/body.log' && ! grep -qE '^(plan|apply)' '$T/state/order.log' && no_plan_left"
done
make_minted
sed -i "s|'GET https://api.doppler.com/v3/configs/config/tokens?project=soleur-factory-runner&config=stg') |&kill -TERM \"\$(cat '$T/state/wrapper.pid')\"; sleep 0.3; |" "$T/routes.sh"
run_apply host --apply "$PLANFILE"
check "signals: TERM after the apply stops the checks after it and still names the pending revoke" \
  "[ $rc -eq 143 ] && said 'the apply of set host COMPLETED' && said '$MINT_CMD --revoke-others $SYN_SLUG' && ! revoked && no_plan_left"
make_minted; echo "kill -INT \"\$(cat '$T/state/wrapper.pid')\"; sleep 0.5; echo 'Stopping operation...'; exit 0" >"$T/state/on-apply"
run_apply host --apply "$PLANFILE"
check "signals: an apply that stops early with exit code 0 did not complete" "[ $rc -eq 130 ] && kept && ! said COMPLETED"
make_minted . 'map(select(.address != "hcloud_firewall.factory_runner[0]"))'
sed -i "s|'DELETE https://api.doppler.com/v3/configs/config/tokens/token') |&kill -INT \"\$(cat '$T/state/wrapper.pid')\"; sleep 0.3; exit 1; |" "$T/routes.sh"
run_apply host --apply "$PLANFILE"
check "signals: a second signal during a failing revoke does not hide the slug that is left" "[ $rc -eq 1 ] && said 'could not revoke the just-minted slug $SYN_SLUG'"
# During the re-plan stderr goes to the plan log: cleanup must point it at the terminal again.
make_minted; echo "kill -TERM \"\$(cat '$T/state/wrapper.pid')\"; sleep 0.3" >"$T/state/on-plan"
sed -i "s|'DELETE https://api.doppler.com/v3/configs/config/tokens/token') |&exit 1; |" "$T/routes.sh"
run_apply host --apply "$PLANFILE"
check "signals: TERM during the minted re-plan with a failing revoke still names the slug that is left" "[ $rc -eq 143 ] && said 'could not revoke the just-minted slug $SYN_SLUG'"
# A killed run leaves its logs beside the plan: its token may be the only key of a server it created.
make_minted; echo "mint-runner-read-token: minted slug=$SYN_SLUG name=x" >"${PLANFILE%/*}/mint.err"
run_apply host --apply "$PLANFILE"
check "token: a plan that a killed run already used is refused, its slug is named and nothing is revoked" \
  "refused 'another run already used this plan and has not cleaned up' && said 'that run minted the read token slug $SYN_SLUG' && ! said 're-plan' && no_write && [ -f '$PLANFILE' ]"
make_minted; name="plan.0000000000000000000000000000000000000000.abcdef"; mkdir -p "$T/xdg/factory-runner-apply/$name"
cp "$PLANFILE" "$T/xdg/factory-runner-apply/$name/plan.tfplan"; : >"$T/xdg/factory-runner-apply/$name/mint.err"
run_apply host --apply "$T/xdg/factory-runner-apply/$name/plan.tfplan"
check "token: a run killed during its mint is reported before the tree id, with the count command" \
  "refused 'another run already used this plan and has not cleaned up' && said 'may have minted a read token; count them with $MINT_CMD --count' && ! said 're-plan' && no_write"
rm -rf "$T/xdg/factory-runner-apply/$name"
make_minted; : >"${PLANFILE%/*}/apply.log"
run_apply host --apply "$PLANFILE"
check "plan binding: a plan whose apply was killed is refused" "refused 'another run already used this plan and has not cleaned up' && ! said 'read token' && no_write"
make_minted
printf '%s\n' "[ \"\$1\" = apply ] || exit 0" "echo 'random_id.runner_tunnel_secret[0]: Refreshing state... [id=SYNTHETICtunnelSecret]'" \
  "echo '      - b64_url = \"SYNTHETICtunnelSecret\" -> null'" "printf 'random_id.runner_tunnel_secret[0]: Creation complete [id=SYNTHETICtunnel'; exit 1" >"$T/state/on-apply"
run_apply host --apply "$PLANFILE"
check "apply failure: the end of a log without an error is printed without resource ids" "[ $rc -eq 1 ] && said 'random_id.runner_tunnel_secret[0]: Refreshing state... [id=withheld]' && said 'Creation complete [id=withheld]' && ! said SYNTHETICtunnel"
# AP-027: a heartbeat of the replaced host must not count as the new host's.
replace_run() { # a reviewed host replace that marks its shutdown request, ready for --apply
  make_plan host-replace; quiesce_routes "$(now_mark shutdown.at)"
  replace_plan | jq ". + $PRIOR" >"$T/tf/show.1.json"; replace_plan "$SYN_READ_TOKEN" | jq ". + $PRIOR" >"$T/tf/show.2.json"
}
replace_run; now_mark apply.at >"$T/state/on-apply"
sed -i "s|{\"tokens\":\[|&{\"slug\":\"$SYN_OLD_SLUG\"},|" "$T/routes.sh" # the old host's token is still live
run_apply host-replace --apply "$PLANFILE"
check "apply: the checks after a host replace count no heartbeat sent before the old host was off" \
  "[ $rc -eq 0 ] && said 'server 777 is off' && said 'pending revoke' && ! revoked && since_ok shutdown.at '--event factory-runner-heartbeat' && since_ok shutdown.at probe_cannot_answer"
check "apply: the re-arm step counts only heartbeats sent after the apply" "since_ok apply.at 're-arm: once the new host'"
replace_run; sed -i "s|{\"tokens\":\[|&{\"slug\":\"$SYN_OLD_SLUG\"},|" "$T/routes.sh"
# shellcheck disable=SC2016 # literal text of the script
edited_copy '/^  START="$(utc_now)"$/d'
APPLY="$COPY" run_apply host-replace --apply "$PLANFILE"
check "apply: control, without the recorded start the checks after a host replace name no start time (TDE-2)" "said probe_cannot_answer && ! since_ok shutdown.at probe_cannot_answer"
rm -rf "$SB/.terraform"
# 1.1 s: a printed "now" must differ from the start of the apply, and both have a resolution of one second
replace_run; echo "kill -TERM \"\$(cat '$T/state/wrapper.pid')\"; sleep 1.1" >"$T/state/on-apply"
run_apply host-replace --apply "$PLANFILE"
started="$(sed -n 's/.*apply of set host-replace started //p' <<<"$out")"
check "signals: the pending revoke of a stopped run names the heartbeat check with the start of its apply (AS-19)" \
  "[ $rc -eq 143 ] && [ -n '$started' ] && since_ok shutdown.at 'pending revoke: once' && grep -qF -- 'runner-observability-probe.sh --event factory-runner-heartbeat=event=runner_heartbeat --since $started; ' < <(grep -F 'pending revoke: once' <<<\"\$out\" | grep -F -- '--revoke-others $SYN_SLUG')"
# What each child script receives: a copy of the wrapper beside shims that log the credential names and run the real script.
make_plan host-replace; replace_plan >"$T/tf/show.1.json"; replace_plan "$SYN_READ_TOKEN" >"$T/tf/show.2.json"
mkdir -p "$SB/.terraform/lib"; cp "$SB/scripts/runner-apply.sh" "$SB/scripts/runner-plan-shape.sh" "$SB/.terraform/"; cp "$SB/scripts/lib/runner-http.sh" "$SB/.terraform/lib/"
for f in mint-runner-read-token.sh runner-observability-probe.sh create-betterstack-source.sh; do
  cat >"$SB/.terraform/$f" <<EOF
#!/bin/bash
printf '%s:%s\n' "$f" "\$(compgen -e | grep -xE '$CRED_NAMES' | LC_ALL=C sort | paste -sd, -)" >>"$T/state/child.log"
exec /bin/bash "$SB/scripts/$f" "\$@"
EOF
done
rc=0; out="$("${apply_env[@]}" bash "$SB/.terraform/runner-apply.sh" host-replace --apply "$PLANFILE" 2>&1)" || rc=$?
got="$(LC_ALL=C sort -u "$T/state/child.log" 2>/dev/null | paste -sd' ' -)"
want='create-betterstack-source.sh:BETTERSTACK_API_TOKEN mint-runner-read-token.sh:DOPPLER_TOKEN_TF'
want="$want runner-observability-probe.sh:BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_PASSWORD,BETTERSTACK_QUERY_USERNAME"
check "credentials: the mint, the pause and the probe each receive only their own [$got]" "[ $rc -eq 0 ] && [ '$got' = '$want' ]"
rm -rf "$SB/.terraform"
for s in generation-rotation callback-rotation; do # both update secrets that exist at tunnel_up only (D10)
  reset_state; run_apply "$s"
  check "stage: $s is refused while host is the committed stage" "refused 'set $s needs runner_stage = \"tunnel_up\" committed (found \"host\")' && [ ! -s '$T/state/order.log' ]"
done
reset_state; plan_json token-rotation >"$T/tf/show.json"; run_apply token-rotation
check "stage: set token-rotation is accepted at host, and a plan-only run leaves no result file" "[ $rc -eq 0 ] && said 'reviewed plan saved' && [ \$(results) -eq 0 ]"
drop_plans

# --- committed stage values and the revert-worker set (ARC-1) ---
for pair in 'runner_stage|"tunnel"|runner_stage is not one of' 'runner_enabled|maybe|runner_enabled is not true or false'; do
  IFS='|' read -r key val needle <<<"$pair"
  sed -i "s/^\($key  *= \).*/\1$val/" "$SB/runner.auto.tfvars"; git_commit_push "garbled-$key"
  reset_state; run_apply steady
  check "matrix: a garbled committed $key is refused before terraform" "refused '$needle' && [ ! -s '$T/state/order.log' ]"
  write_tfvars host "$PIN"; git_commit_push "restore-$key"
done
reset_state; pf_routes 1 tunnel
run_apply --preflight revert-worker
check "revert-worker: preflight at stage host requires the proxied tunnel CNAME" "[ $rc -eq 0 ] && grep -q 'is the proxied tunnel CNAME' <<<\"\$out\""
check "matrix: preflight's terraform output sees the AWS pair only" "names_ok output '$aws_env'"
reset_state; pf_routes 1 none
run_apply --preflight revert-worker
check "revert-worker: preflight at stage host with no DNS record fails" "refused 'preflight failed' && grep -q 'is not exactly one proxied CNAME' <<<\"\$out\""
# A failed lookup is never read as "no record", the state set host waits for.
for pair in '503|{"result":[]}' '200|{"result":null}'; do
  reset_state; pf_routes 1 none; echo "${pair%%|*}" >"$T/state/dns.st"; echo "${pair#*|}" >"$T/state/dns.json"
  run_apply --preflight host
  check "preflight host: a DNS lookup answering ${pair%%|*} with ${pair#*|} fails and says so" \
    "refused 'preflight failed' && said 'the lookup of factory-runner-staging.soleur.ai answered ${pair%%|*} with no record list' && ! said 'record yet'"
done
reset_state; pf_routes 1 none; echo false >"$T/state/avail"
run_apply --preflight host
check "preflight host: a server type the location cannot supply prints available=false" "refused 'preflight failed' && said 'cx23 at hel1 available=false'"
reset_state; pf_routes 1 tunnel; : >"$T/state/output.fail"
run_apply --preflight revert-worker
check "preflight: a failing terraform output shows its error" "refused 'preflight failed' && grep -q 'terraform output runner_tunnel_id failed' <<<\"\$out\" && grep -q 'synthetic backend failure' <<<\"\$out\""
reset_state; pf_routes 1 tunnel
rc=0; out="$("${apply_env[@]}" TF_STATE_AWS_ACCESS_KEY_ID= bash "$APPLY" --preflight host-replace 2>&1)" || rc=$?
check "preflight: a set that reads the tunnel id requires the state keys by name before any request" "[ $rc -eq 10 ] && grep -qF 'no-credential (TF_STATE_AWS_ACCESS_KEY_ID)' <<<\"\$out\" && [ ! -s '$T/state/requests.log' ]"
write_tfvars tunnel_up "$PIN"; git_commit_push rows-tunnel
reset_state; pf_routes 1 tunnel
run_apply --preflight revert-worker
check "revert-worker: preflight at stage tunnel_up requires the proxied tunnel CNAME" "[ $rc -eq 0 ] && grep -q 'is the proxied tunnel CNAME' <<<\"\$out\""
make_plan tunnel_up
run_apply tunnel_up --apply "$PLANFILE"
check "tunnel_up: --apply applies the reviewed plan and reports the live read tokens" "[ $rc -eq 0 ] && [ -f '$T/state/applied.log' ] && said 'read tokens on soleur-factory-runner/stg: 1'"
for s in host-replace generation-rotation token-rotation; do
  reset_state; plan_json "$s" >"$T/tf/show.json"; run_apply "$s"
  check "stage: set $s is accepted at tunnel_up" "[ $rc -eq 0 ] && said 'reviewed plan saved'"
done
make_plan callback-rotation; reset_state; plan_json callback-rotation >"$T/tf/show.json"
run_apply callback-rotation
check "plan arguments: callback-rotation replaces the callback secret" "[ $rc -eq 0 ] && grep -q '^terraform .* plan .*-replace=random_password.callback_hmac_secret' '$T/state/argv.log'"
write_tfvars none null; git_commit_push rows-none2
reset_state; pf_routes 0 none
run_apply --preflight revert-worker
check "revert-worker: preflight at stage none wants no DNS record and does not need the heartbeat" "[ $rc -eq 0 ] && grep -q 'no factory-runner-staging.soleur.ai record yet' <<<\"\$out\" && grep -q 'preflight skip: heartbeat' <<<\"\$out\""
reset_state; plan_json revert-worker >"$T/tf/show.json"
run_apply revert-worker
check "revert-worker: the exact set is admitted at stage none" "[ $rc -eq 0 ] && grep -q 'reviewed plan saved' <<<\"\$out\""
reset_state; plan_json revert-worker 'map(select(.change.actions != ["delete"]))' >"$T/tf/show.json"
run_apply revert-worker
check "revert-worker: a plan that keeps the purge workflow is refused" "refused 'Guard 1 refused'"
reset_state; run_apply token-rotation
check "stage: token-rotation is refused while none is the committed stage" "refused 'set token-rotation needs an Access stage committed (found \"none\")' && [ ! -s '$T/state/order.log' ]"
write_tfvars access null; git_commit_push rows-access3; drop_plans
reset_state; run_apply host-replace
check "stage: host-replace is refused while access is the committed stage" "refused 'set host-replace needs a host stage committed' && [ ! -s '$T/state/order.log' ]"

# --- the check after an in-place rotation of the runner's Access token (#14450, Guard 3) ---
# Terraform reports success also when the token's API keeps the old secret, so only the state after the apply proves a rotation.
state_json() { # <client secret as JSON>, [<jq edit of the token's values>], [<edit of the resource list>]: the state with a sibling token
  jq -n "{format_version: \"1.0\", values: {root_module: {resources: ([
    {address: \"cloudflare_zero_trust_access_service_token.factory_staging_dispatch\", values: {client_secret: \"FAKE-SIBLING-1\", enabled: true, expires_at: \"2099-01-01T00:00:00Z\"}},
    {address: \"$RUNNER_TOKEN\", values: ({client_secret: $1, client_secret_version: 2, enabled: true, expires_at: \"2099-01-01T00:00:00Z\"} | ${2:-.})},
    {address: \"doppler_secret.runner_worker_access_client_secret[0]\", values: {value: \"FAKE-SECRET-2\"}}] | ${3:-.})}}}"
}
make_rotation() { # <state_json args>: a reviewed rotation, ready for --apply; the state after the apply is built from the arguments
  if [ -d "$T/rotation-plan" ]; then # every row reviews the same plan of the same tree, so one plan-only run serves them all
    reset_state; pf_routes 1 tunnel; plan_json token-rotation >"$T/tf/show.json"
    cp -a "$T/rotation-plan" "$(dirname "$PLANFILE")"
  else
    make_plan token-rotation # it reports a plan that was not saved
    [ ! -f "$PLANFILE" ] || cp -a "$T/xdg/factory-runner-apply/$(basename "${PLANFILE%/*}")" "$T/rotation-plan"
  fi
  state_json '"FAKE-SECRET-1"' >"$T/tf/state.old.json"; state_json "$@" >"$T/tf/state.new.json"
}
rotate() { run_apply token-rotation --apply "$PLANFILE"; }
applied_once() { [ "$(wc -l <"$T/state/applied.log" 2>/dev/null)" = 1 ]; }
no_secret_shown() { ! said FAKE-S && ! recorded FAKE-S; }
rot_fails() { # <secret word> <text>: the apply ran, the run exits 1 with both, and no secret is shown
  refused "$2" && said "secret=$1" && said 'the apply COMPLETED' && applied_once && ended 1 && recorded "secret=$1" && recorded "$2" && recorded 'see "Factory runner token" in the runbook' && no_secret_shown
}
make_rotation '"FAKE-SECRET-2"' . reverse; rotate
check "rotation: must pass, a changed secret of a live token exits 0 and the result file says so" "[ $rc -eq 0 ] && said secret=changed && applied_once && ended 0 && recorded secret=changed && no_secret_shown"
make_rotation '"FAKE-SECRET-1"'; rotate
check "rotation: an apply that kept the old secret exits 1" "rot_fails unchanged 'but the client secret did not change'"
make_rotation '"FAKE-SECRET-1"' . '.[0].values.client_secret = "FAKE-SIBLING-2"'; rotate
check "rotation: the changed secret of another token does not count" "rot_fails unchanged 'but the client secret did not change'"
for spec in 'null|no secret' '""|an empty secret'; do
  make_rotation "${spec%%|*}"; rotate
  check "rotation: a state with ${spec#*|} exits 1" "rot_fails absent 'but the state holds no client secret'"
done
make_rotation '"FAKE-SECRET-2"' . 'map(select(.address | contains("factory_runner[0]") | not))'; rotate
check "rotation: a state without the token exits 1" "rot_fails absent 'but the state holds no client secret'"
make_rotation '"FAKE-SECRET-2"'; echo '[ "$#" -ne 2 ] || exit 1' >"$T/state/on-show"; rotate
check "rotation: a state that cannot be read exits 1" "rot_fails unreadable 'but the client secret could not be checked'"
make_rotation '"FAKE-SECRET-2"'; echo "[ \"\$#\" -ne 2 ] || { cat '$T/tf/state.new.json'; exit 1; }" >"$T/state/on-show"; rotate
check "rotation: a complete state from a show that then fails exits 1, never changed" "rot_fails unreadable 'but the client secret could not be checked'"
make_rotation '"FAKE-SECRET-2"'; plan_json token-rotation 'map(del(.change.before.client_secret))' >"$T/tf/show.json"; rotate
check "rotation: a reviewed plan without the earlier secret exits 1, never changed" "rot_fails unreadable 'but the client secret could not be checked'"
for spec in '.enabled = false|a disabled token' 'del(.enabled)|a token without enabled' '.expires_at = "2020-01-01T00:00:00Z"|an expired token' \
  '.expires_at = "soon"|a token with a malformed expiry' 'del(.expires_at)|a token without an expiry'; do
  make_rotation '"FAKE-SECRET-2"' "${spec%%|*}"; rotate
  check "rotation: a changed secret of ${spec#*|} exits 1 and still says that the secret changed" "rot_fails changed 'but the token is not live'"
done
make_rotation '"FAKE-SECRET-2"'; echo "kill -TERM \"\$(cat '$T/state/wrapper.pid')\"; sleep 0.3" >"$T/state/on-apply"; rotate
check "rotation: TERM during the apply does not skip the check" "[ $rc -eq 143 ] && said secret=changed && applied_once && ended 143"
make_rotation '"FAKE-SECRET-2"'; echo "$CLOSE_PIPE" >"$T/state/on-apply"
run_piped token-rotation --apply "$PLANFILE"
check "rotation: a pipe that closes during the apply leaves the outcome in the result file" "[ $rc -eq 0 ] && ended 0 && recorded secret=changed && recorded 'applied set token-rotation' && ! said secret="
make_rotation '"FAKE-SECRET-1"'; edited_copy '/^\[ "\$SET" != token-rotation \] || check_rotated_token /d'
APPLY="$COPY" rotate
check "rotation: control, without the call an apply that kept the old secret exits 0" "[ $rc -eq 0 ] && applied_once"
make_rotation '"FAKE-SECRET-2"'
edited_copy '/^\[ "\$SET" != token-rotation \] || check_rotated_token /{h;d};/^apply_saved "\$REVIEW_DIR"$/i check_rotated_token "$REVIEW_DIR/plan.json"'
APPLY="$COPY" rotate
check "rotation: control, a check before the apply refuses a good rotation" "refused 'but the client secret did not change' && [ ! -f '$T/state/applied.log' ]"
rm -rf "$SB/.terraform"; drop_plans
col_bad=""
for v in "$SYN_TF_TOKEN" "$SYN_READ_TOKEN" "$SYN_BS_TOKEN" "$SYN_CF_TOKEN" "$SYN_HCLOUD_TOKEN" "$SYN_DNS_TOKEN" SYNTHETICpw SYNTHETICsecretAccessKey000 \
  synthetic-service-role synthetic-luks FAKE-SECRET FAKE-SIBLING; do
  ! grep -qF -- "$v" "$T/collected.log" || col_bad="$col_bad ${v:0:16}"
done
col_n="$(grep -c '^exit=' "$T/collected.log")"
check "result file: no fixture secret is in any output or result file of these runs [$col_n runs with a result file;$col_bad]" "[ $col_n -ge 60 ] && [ -z '$col_bad' ]"

# --- what the operator is told: revoke branch and printed commands (AN2-1, AN2-2, PE2-3, CQ2-2, PR-04) ---
tr_run() { # <probe rc> <count, or fail> <slug>: token_count_and_revoke alone, with stub probe and mint
  printf '#!/bin/bash\necho "stub probe" >&2\nexit %s\n' "$1" >"$T/tr-obs.sh"
  printf '#!/bin/bash\n[ "$1" = --count ] && { echo "%s"; exit %s; }\nprintf "minted-call %%s\\n" "$*" >&2\n' "$2" "$([ "$2" = fail ] && echo 1 || echo 0)" >"$T/tr-mint.sh"
  bash -uc 'OBS="$1" MINT="$2"
    say() { printf "runner-apply: %s\n" "$*" >&2; }
    eval "$(sed -n "/^PROBE_FORM=/p; /^HEARTBEAT_CHECK=/p; /^MINT_FORM=/p; /^obs_probe() {/,/^}/p; /^obs_cannot_answer() {/,/^}/p; /^token_count_and_revoke() {/,/^}/p" "$3")"
    token_count_and_revoke "$4" 2026-12-20T12:00:00Z' tr "$T/tr-obs.sh" "$T/tr-mint.sh" "$SB/scripts/runner-apply.sh" "$3" 2>&1
}
out="$(tr_run 0 2 "$SYN_SLUG")"
check "revoke: a post-apply heartbeat revokes the other tokens" "grep -qF 'minted-call --revoke-others $SYN_SLUG' <<<\"\$out\" && ! grep -q 'pending revoke' <<<\"\$out\""
out="$(tr_run 2 2 "$SYN_SLUG")"
check "revoke: no heartbeat yet (rc 2) says so and prints the runnable command" "grep -q 'pending revoke: no runner_heartbeat after' <<<\"\$out\" && grep -qF '$MINT_CMD --revoke-others $SYN_SLUG' <<<\"\$out\" && ! grep -q minted-call <<<\"\$out\""
for r in 3 78; do
  out="$(tr_run "$r" 2 "$SYN_SLUG")"
  check "revoke: a probe that cannot answer (rc $r) says the heartbeat was not checked, never that none arrived" \
    "grep -qF 'pending revoke: heartbeat not checked (probe rc=$r)' <<<\"\$out\" && ! grep -q 'no runner_heartbeat after' <<<\"\$out\" && grep -qF '$MINT_CMD --revoke-others $SYN_SLUG' <<<\"\$out\" && ! grep -q minted-call <<<\"\$out\""
done
check "revoke: probe rc 78 names xtrace as its cause" "grep -q 'xtrace: the probe refuses to run traced' <<<\"\$out\""
out="$(tr_run 0 2 '')"
check "revoke: two live tokens after a set that minted none print a pending revoke, never a revoke" "grep -q 'pending revoke: 2 read tokens are live' <<<\"\$out\" && ! grep -q minted-call <<<\"\$out\""
out="$(tr_run 0 garbage "$SYN_SLUG")"
check "revoke: a count that is not a number is reported, nothing revoked" "grep -q 'printed no number' <<<\"\$out\" && ! grep -q minted-call <<<\"\$out\""
out="$(tr_run 0 fail "$SYN_SLUG")"
check "revoke: a failed count prints the count command and the pending revoke of the given slug, nothing revoked" \
  "said '--count failed' && said '$MINT_CMD --revoke-others $SYN_SLUG' && ! said minted-call"
check "revoke: that pending revoke names the heartbeat check with the start of the apply (AS-19)" \
  "grep -qF -- 'runner-observability-probe.sh --event factory-runner-heartbeat=event=runner_heartbeat --since 2026-12-20T12:00:00Z' < <(grep -F 'pending revoke' <<<\"\$out\")"
pf_bad="$(grep -vE '^[[:space:]]*#|^(PROBE|MINT|APPLY)_FORM=|^(MINT|OBS|BSS|SHAPE)=|^usage\(\)' "$SCRIPT_DIR/runner-apply.sh" \
  | grep -nE '(runner-observability-probe|mint-runner-read-token|runner-apply)\.sh +(--(event|revoke|apply|since)|\$SET)' || :)"
check "printed commands: every probe, mint and apply command is printed through its full-form constant [$pf_bad]" "[ -z \"\$pf_bad\" ]"
for c in PROBE_FORM MINT_FORM APPLY_FORM; do
  v="$(sed -n "s/^$c='\(.*\)'\$/\1/p" "$SCRIPT_DIR/runner-apply.sh")"
  check "printed commands: $c is runnable from the repository root and never writes a fallback file" \
    "[ -f '$INFRA_DIR/../../../${v##* }' ] && [ \$(grep -o 'doppler run' <<<'$v' | wc -l) -eq \$(grep -o 'doppler run --no-fallback' <<<'$v' | wc -l) ]"
done
hd_pop=0 hd_bad=""
for f in "$SCRIPT_DIR"/*.sh; do
  case "$f" in *.test.sh) continue ;; esac
  grep -q 'compgen -e' "$f" || continue
  hd_pop=$((hd_pop + 1))
  h="$(sed -n '2,/^set -uo pipefail$/p' "$f" | sed 's/^# *//' | tr '\n' ' ' | tr -s ' ')"
  grep -qF '64 usage or a refused environment or input' <<<"$h" || hd_bad="$hd_bad $(basename "$f")"
done
check "headers: exit 64 is documented as usage or a refused environment or input in every closed-environment script [$hd_pop scripts;$hd_bad]" "[ $hd_pop -eq 6 ] && [ -z '$hd_bad' ]"

# =========================== create-betterstack-source.sh ===========================
BSS="$SB/scripts/create-betterstack-source.sh"
bss_routes() { # $1 heartbeat count (0|1), $2 source exists (0|1), $3 region label of the vendor's ingest host, $4 retention, $5 token,
  # $6 table_name as JSON, $7 heartbeat url. The found source carries a bare team id, the created one the t-prefixed form.
  local hb='[]' src='[]' reg="${3:-eu-central-1a}" days="${4:-90}" tok="${5:-$SYN_INGEST_TOKEN}"
  local tbl="${6:-\"soleur_factory_runner_stg\"}" hburl="${7:-https://uptime.betterstack.com/api/v1/heartbeat/SYNTHETIChb}"
  [ "$1" = 1 ] && hb="[{\"id\":\"4242\",\"attributes\":{\"name\":\"soleur-factory-runner-stg\",\"url\":\"$hburl\",\"paused\":true}}]"
  [ "$2" = 1 ] && src="[{\"id\":\"777\",\"attributes\":{\"name\":\"soleur-factory-runner-stg\",\"token\":\"$tok\",\"ingesting_host\":\"s000777.$reg.betterstackdata.com\",\"table_name\":$tbl,\"team_id\":1,\"logs_retention\":$days}}]"
  cat >"$T/routes.sh" <<EOF
route() {
  case "\$1 \$2" in
    'GET https://uptime.betterstack.com/api/v2/heartbeats?per_page=250') printf '%s\n200' '{"data":$hb}' ;;
    'PATCH https://uptime.betterstack.com/api/v2/heartbeats/4242') printf '{}\n200' ;;
    'GET https://telemetry.betterstack.com/api/v'[12]'/sources?per_page=250') printf '%s\n200' '{"data":$src}' ;;
    'POST https://telemetry.betterstack.com/api/v2/sources') printf '%s\n201' '{"data":{"id":"778","attributes":{"name":"soleur-factory-runner-stg","token":"$tok","ingesting_host":"s000778.$reg.betterstackdata.com","table_name":$tbl,"team_id":"t1","logs_retention":$days}}}' ;;
    'POST https://api.doppler.com/v3/configs/config/secrets') printf '{"secrets":{}}\n200' ;;
    'DELETE https://telemetry.betterstack.com/api/v1/sources/777') printf '\n204' ;;
    'GET https://api.doppler.com/v3/configs/config/tokens?project=soleur-factory-runner&config=stg')
      if [ -f "$T/state/revoked" ]; then printf '{"tokens":[]}\n200'; else printf '{"tokens":[{"slug":"$SYN_SLUG"}]}\n200'; fi ;;
    'DELETE https://api.doppler.com/v3/configs/config/tokens/token') echo r >>"$T/state/revoked"; printf '{}\n200' ;;
    *) return 1 ;;
  esac
}
EOF
}
bss_env=(env BETTERSTACK_API_TOKEN="$SYN_BS_TOKEN" DOPPLER_TOKEN_TF="$SYN_TF_TOKEN")
reset_state; bss_routes 0 0
rc=0; "${bss_env[@]}" bash "$BSS" >/dev/null 2>&1 || rc=$?
check "betterstack: heartbeat is find-only (absent -> refused, nothing created)" "[ $rc -eq 1 ] && ! grep -q '^POST' '$T/state/requests.log'"
reset_state; bss_routes 1 0
rc=0; out="$("${bss_env[@]}" bash "$BSS" 2>/dev/null)" || rc=$?
check "betterstack: creates the missing source and prints only ids, host, table" "[ $rc -eq 0 ] && grep -q '^source_id=778 created=true\$' <<<\"\$out\" && grep -q '^table=t1_soleur_factory_runner_stg_logs\$' <<<\"\$out\" && grep -q '^heartbeat_id=4242\$' <<<\"\$out\""
check "betterstack: the ingest token is never printed nor on argv" "! grep -q '$SYN_INGEST_TOKEN' <<<\"\$out\" && ! grep -q '$SYN_INGEST_TOKEN' '$T/state/argv.log'"
check "betterstack: writes both Doppler secrets into soleur-factory-runner/stg through a body on stdin" "[ \$(grep -c '\"project\":\"soleur-factory-runner\"' '$T/state/body.log') -eq 2 ] && grep -q BETTERSTACK_INGEST_TOKEN '$T/state/body.log' && grep -q BETTERSTACK_HEARTBEAT_URL '$T/state/body.log'"
check "betterstack: the create request names the European region and 90 days of retention" "grep -qxF '{\"name\":\"soleur-factory-runner-stg\",\"platform\":\"vector\",\"data_region\":\"eu-central-1a\",\"logs_retention\":90}' '$T/state/body.log'"
check "betterstack: creates no alert and never creates a heartbeat" "! grep -qE 'POST https://uptime|alert|incident' '$T/state/requests.log'"
reset_state; bss_routes 1 1
rc=0; out="$("${bss_env[@]}" bash "$BSS" 2>/dev/null)" || rc=$?
check "betterstack: finds an existing source (no create)" "[ $rc -eq 0 ] && grep -q '^source_id=777 created=false\$' <<<\"\$out\" && ! grep -q '^POST https://telemetry' '$T/state/requests.log' && grep -qxF 'GET https://telemetry.betterstack.com/api/v2/sources?per_page=250' '$T/state/requests.log'"
# A source outside the disclosed log region is refused before any Doppler write, found or just created.
for reg_row in '0 us-west-2a 778' '1 us-west-2a 777' '1 eu-central-1a.evil 777' '1 xeu-central-1a 777' \
  '1 evil.eu-central-1a 777' '1 eu-central-1a.betterstackdata.com.evil 777'; do
  read -r reg_have reg_lbl reg_id <<<"$reg_row"
  reset_state; bss_routes 1 "$reg_have" "$reg_lbl"
  rc=0; err="$("${bss_env[@]}" bash "$BSS" 2>&1 >/dev/null)" || rc=$?
  check "betterstack: a source in region $reg_lbl (exists=$reg_have) is refused by id, nothing written to Doppler" "[ $rc -eq 1 ] && grep -q 'source $reg_id is not in eu-central-1a' <<<\"\$err\" && ! grep -q 'api.doppler.com' '$T/state/requests.log'"
done
# Each malformed or wrong value stops the run before any Doppler write: retention, token, table (two shapes), heartbeat url.
GOOD_TBL='"soleur_factory_runner_stg"' GOOD_HB=https://uptime.betterstack.com/api/v1/heartbeat/SYNTHETIChb
for bad_row in "1 7 $SYN_INGEST_TOKEN $GOOD_TBL $GOOD_HB source 777 does not keep its logs for 90 days" \
  "0 365 $SYN_INGEST_TOKEN $GOOD_TBL $GOOD_HB source 778 does not keep its logs for 90 days" \
  "1 90 synthetic-bad-token $GOOD_TBL $GOOD_HB ingest token of source 777" \
  "1 90 $SYN_INGEST_TOKEN \"bad-name\" $GOOD_HB table of source 777" "0 90 $SYN_INGEST_TOKEN null $GOOD_HB table of source 778" \
  "1 90 $SYN_INGEST_TOKEN $GOOD_TBL https://evil.invalid/api/v1/heartbeat/SYNTHETIChb heartbeat url"; do
  read -r bad_have bad_days bad_tok bad_tbl bad_hb bad_msg <<<"$bad_row"
  reset_state; bss_routes 1 "$bad_have" eu-central-1a "$bad_days" "$bad_tok" "$bad_tbl" "$bad_hb"
  rc=0; err="$("${bss_env[@]}" bash "$BSS" 2>&1 >/dev/null)" || rc=$?
  check "betterstack: refused before any Doppler write ($bad_msg, retention $bad_days, table ${bad_tbl//\"/})" "[ $rc -eq 1 ] && grep -q '$bad_msg' <<<\"\$err\" && ! grep -q 'api.doppler.com' '$T/state/requests.log'"
done
reset_state; bss_routes 1 1
rc=0; "${bss_env[@]}" bash "$BSS" --pause >/dev/null 2>&1 || rc=$?
check "betterstack: --pause patches the heartbeat only" "[ $rc -eq 0 ] && grep -q '^PATCH https://uptime.betterstack.com/api/v2/heartbeats/4242\$' '$T/state/requests.log' && [ \$(wc -l <'$T/state/requests.log') -eq 2 ]"
rc=0; env BETTERSTACK_API_TOKEN="$SYN_BS_TOKEN" bash -x "$BSS" --pause >/dev/null 2>&1 || rc=$?
check "betterstack: xtrace with a credential set exits 78" "[ $rc -eq 78 ]"
reset_state; bss_routes 1 0
rc=0; err="$(env BETTERSTACK_API_TOKEN="$SYN_BS_TOKEN" DOPPLER_TOKEN_TF="$DTF_STANDIN_LIT" bash "$BSS" 2>&1 >/dev/null)" || rc=$?
check "betterstack: the loader's withheld stand-in is refused by name (exit 10, nothing created or written)" "[ $rc -eq 10 ] && grep -q 'withheld stand-in' <<<\"\$err\" && ! grep -q '^POST' '$T/state/requests.log'"

# =========================== runner-decommission-offtf.sh ===========================
DECOM="$SB/scripts/runner-decommission-offtf.sh"
reset_state; bss_routes 1 1
rc=0; "${bss_env[@]}" bash "$DECOM" >/dev/null 2>&1 || rc=$?
check "decommission: refuses without --confirm" "[ $rc -eq 64 ] && [ ! -s '$T/state/requests.log' ]"
rc=0; err="$(env BETTERSTACK_API_TOKEN="$SYN_BS_TOKEN" DOPPLER_TOKEN_TF="$DTF_STANDIN_LIT" bash "$DECOM" --confirm soleur-factory-runner-stg 2>&1 >/dev/null)" || rc=$?
check "decommission: the loader's withheld stand-in is refused by name before any request" "[ $rc -eq 10 ] && grep -q 'withheld stand-in' <<<\"\$err\" && [ ! -s '$T/state/requests.log' ]"
rc=0; "${bss_env[@]}" bash "$DECOM" --confirm soleur-factory-runner-stg >/dev/null 2>&1 || rc=$?
check "decommission: runs to the end" "[ $rc -eq 0 ]"
first_patch="$(grep -n '^PATCH' "$T/state/requests.log" | head -n1 | cut -d: -f1)"
first_delete="$(grep -n '^DELETE' "$T/state/requests.log" | head -n1 | cut -d: -f1)"
check "decommission: pauses the heartbeat before any delete" "[ -n '$first_patch' ] && [ -n '$first_delete' ] && [ '$first_patch' -lt '$first_delete' ]"
check "decommission: deletes the source and revokes the token; never deletes the Terraform-owned heartbeat" "grep -q '^DELETE https://telemetry.betterstack.com/api/v1/sources/777\$' '$T/state/requests.log' && [ -f '$T/state/revoked' ] && ! grep -q '^DELETE https://uptime' '$T/state/requests.log'"

# =========================== runner-access-jwt-probe.sh ===========================
JWT="$SB/scripts/runner-access-jwt-probe.sh"
jwt_routes() { # $1 with-token answer, $2 without answer
  cat >"$T/routes.sh" <<EOF
route() {
  [ "\$1 \$2" = 'POST https://factory-runner-staging.soleur.ai/v1/reconcile' ] || return 1
  if grep -q 'CF-Access-Client-Secret' "$T/state/config.log" 2>/dev/null && [ ! -f "$T/state/first" ]; then : >"$T/state/first"; printf '%s' '$1'; else printf '%s' '$2'; fi
}
EOF
}
jwt_env=(env FACTORY_RUNNER_ACCESS_CLIENT_ID="$SYN_ACCESS_ID" FACTORY_RUNNER_ACCESS_CLIENT_SECRET="$SYN_ACCESS_SECRET")
reset_state; jwt_routes $'{"error":"invalid_signature"}\n401' $'<html>Forbidden</html>\n403'
rc=0; out="$("${jwt_env[@]}" bash "$JWT" 2>&1)" || rc=$?
check "jwt probe: 401 invalid_signature with the token and 403 without passes" "[ $rc -eq 0 ] && [ \$(grep -c 'verdict=ok' <<<\"\$out\") -eq 2 ]"
check "jwt probe: the service-token secret never on argv nor printed" "! grep -q '$SYN_ACCESS_SECRET' '$T/state/argv.log' && ! grep -q '$SYN_ACCESS_SECRET' <<<\"\$out\""
reset_state; jwt_routes $'{"ok":true}\n200' $'{"error":"invalid_signature"}\n401'
rc=0; out="$("${jwt_env[@]}" bash "$JWT" 2>&1)" || rc=$?
check "jwt probe: a bypassed origin (200, and the runner answering without Access) fails" "[ $rc -eq 1 ] && [ \$(grep -c 'verdict=FAIL' <<<\"\$out\") -eq 2 ]"
rc=0; env -u FACTORY_RUNNER_ACCESS_CLIENT_SECRET FACTORY_RUNNER_ACCESS_CLIENT_ID="$SYN_ACCESS_ID" bash "$JWT" >/dev/null 2>&1 || rc=$?
check "jwt probe: missing credential exits 10" "[ $rc -eq 10 ]"

# =========================== runner-observability-probe.sh ===========================
OBS="$SB/scripts/runner-observability-probe.sh"
rc=0; env -u BETTERSTACK_QUERY_HOST bash "$OBS" >/dev/null 2>&1 || rc=$?
check "observability: missing ClickHouse credentials exit 10" "[ $rc -eq 10 ]"
obs_env=(env BETTERSTACK_QUERY_HOST=eu-central-1a-connect.betterstackdata.com BETTERSTACK_QUERY_USERNAME=u BETTERSTACK_QUERY_PASSWORD=SYNTHETICpw RUNNER_OBS_SLEEP=0)
# SA-C1: the password goes only to the pinned query host. Another *.betterstackdata.com host is refused before the
# query script runs at all (the stub logs every call to q.calls).
rm -f "$T/state/q.calls"
rc=0; err="$("${obs_env[@]}" BETTERSTACK_QUERY_HOST=attacker.betterstackdata.com bash "$OBS" 2>&1 >/dev/null)" || rc=$?
check "observability: a query host other than the pinned one is refused before any query (exit 64)" "[ $rc -eq 64 ] && grep -q 'not the pinned query host' <<<\"\$err\" && [ ! -s '$T/state/q.calls' ]"
rc=0; "${obs_env[@]}" bash "$OBS" >/dev/null 2>&1 || rc=$?
check "observability: the committed table constant is unset until the post-A1 PR (exit 3)" "[ $rc -eq 3 ]"
sed 's|^RUNNER_BS_TABLE=""$|RUNNER_BS_TABLE="t1_soleur_factory_runner_stg_logs"|' "$OBS" >"$T/obs.sh"
# Rows in betterstack-query.sh's JSONEachRow shape: `raw` is the double-encoded record Vector shipped, with
# the emitter under the lowercase key `syslog_identifier` (apps/factory-runner/host/vector.toml remap).
bsrow() { jq -cn --arg e "$1" --arg m "$2" '{dt: "2026-12-20 12:00:00", raw: ({message: $m, syslog_identifier: $e, host_name: "factory-runner-staging"} | tojson)}'; }
{ bsrow factory-runner-heartbeat 'event=runner_heartbeat level=info health=ok'
  bsrow factory-runner '{"level":"info","event":"sweeper_run","reason":"ok"}'
  bsrow cloudflared 'Updated to new configuration config="{\"ingress\":[{\"originRequest\":{\"access\":{\"required\":true}}}]}"'
} >"$T/rows-all.jsonl"
# A doppler event-log row quoting the needle verbatim: right text, wrong emitter.
bsrow doppler 'secret note: event=runner_heartbeat level=info' >"$T/rows-forged.jsonl"
# The stub honours --grep with betterstack-query.sh's semantics: a row is returned when ANY needle is a substring of
# its `raw` column (raw LIKE '%<needle>%' on the serialised record), so a needle that can never match the stored
# form returns no rows here either (review CQ-01).
cat >"$T/query-stub.sh" <<STUB
#!/bin/bash
mkdir -p "$T/state"; printf '%s\n' "\$*" >>"$T/state/q.calls"
. "$T/rec-lib.sh"; rec_net query "host=\${BETTERSTACK_QUERY_HOST:-}" "path=\$PATH" "env=\$(compgen -e | LC_ALL=C sort | tr '\\n' ,)" "\$@"
greps=()
while [ \$# -gt 0 ]; do case "\$1" in --grep) greps+=("\$2"); shift 2 ;; --table | --since | --limit) shift 2 ;; *) exit 64 ;; esac; done
[ "\${#greps[@]}" -gt 0 ] || exit 64
like() { jq -c --args 'select(.raw as \$r | any(\$ARGS.positional[]; . as \$g | \$r | contains(\$g)))' "\${greps[@]}"; }
case "\$(cat "$T/state/q.mode" 2>/dev/null || echo all)" in
  all) like <"$T/rows-all.jsonl" ;;
  forged) like <"$T/rows-forged.jsonl" ;;
  empty) exit 0 ;;
  unknown) echo "Code: 60. DB::Exception: UNKNOWN_TABLE" >&2; exit 1 ;;
  cluster)
    n=\$(cat "$T/state/q.n" 2>/dev/null || echo 0); echo \$((n+1)) >"$T/state/q.n"
    if [ "\$n" -lt 2 ]; then echo CLUSTER_DOESNT_EXIST >&2; exit 1; fi
    like <"$T/rows-all.jsonl" ;;
esac
STUB
chmod +x "$T/query-stub.sh"
qmode() { mkdir -p "$T/state"; printf '%s' "$1" >"$T/state/q.mode"; rm -f "$T/state/q.n"; }
qmode all
rc=0; out="$("${obs_env[@]}" bash "$T/obs.sh" 2>&1)" || rc=$?
check "observability: emitter-selected rows for every default selector exit 0" "[ $rc -eq 0 ] && grep -q 'factory-runner-heartbeat event=runner_heartbeat rows=1' <<<\"\$out\" && grep -q 'factory-runner \"event\":\"sweeper_run\" rows=1' <<<\"\$out\" && grep -q 'cloudflared \"required\":true rows=1' <<<\"\$out\""
qmode forged
rc=0; out="$("${obs_env[@]}" bash "$T/obs.sh" --event factory-runner-heartbeat=event=runner_heartbeat 2>&1)" || rc=$?
check "observability: a row from another emitter quoting the needle never counts (#8875)" "[ $rc -eq 2 ] && grep -q 'rows=0' <<<\"\$out\""
qmode all
rc=0; "${obs_env[@]}" bash "$T/obs.sh" --event factory-runner-boot=event=boot >/dev/null 2>&1 || rc=$?
check "observability: a selector with no matching emitter exits 2" "[ $rc -eq 2 ]"
# CQ-01 guard on the stub itself: the old quoted needle sent as the SQL prefilter matches no stored row.
qmode all
check "observability: the query stub models the escaped raw column (a quoted needle prefilter matches nothing)" "[ -z \"\$(bash '$T/query-stub.sh' --table t --since 1h --limit 5 --grep '\"event\":\"sweeper_run\"')\" ] && [ -n \"\$(bash '$T/query-stub.sh' --table t --since 1h --limit 5 --grep sweeper_run)\" ]"
rc=0; "${obs_env[@]}" bash "$T/obs.sh" --grep event=boot >/dev/null 2>&1 || rc=$?
check "observability: the emitter-less --grep form is gone (usage)" "[ $rc -eq 64 ]"
qmode empty
rc=0; "${obs_env[@]}" bash "$T/obs.sh" >/dev/null 2>&1 || rc=$?
check "observability: no rows exit 2" "[ $rc -eq 2 ]"
qmode unknown
rc=0; "${obs_env[@]}" bash "$T/obs.sh" >/dev/null 2>&1 || rc=$?
check "observability: unknown table exit 3" "[ $rc -eq 3 ]"
qmode cluster
rc=0; "${obs_env[@]}" bash "$T/obs.sh" >/dev/null 2>&1 || rc=$?
check "observability: a fresh source's CLUSTER_DOESNT_EXIST is retried within the bound" "[ $rc -eq 0 ] && [ \$(cat '$T/state/q.n') -eq 3 ]"
# AN-2 / A1: runner-apply's boot_poll keeps the probe's rc and stderr. Only rc 2 ("no rows yet") keeps polling; a probe
# that cannot answer (rc 3: the table constant lands with the F16 alerts PR; rc 64: host pin or usage) stops the poll at
# once with a named line, instead of 20 minutes of polling and a wrong cause.
bp_run() { # <probe script> <polls> [VAR=value...]: boot_poll alone, with its probe helpers, against the given probe
  local probe="$1" polls="$2"; shift 2
  rm -f "$T/state/q.calls"
  "${obs_env[@]}" "$@" bash -uc 'OBS="$1" BOOT_POLLS="$2" START=2026-12-20T12:00:00Z
    say() { printf "runner-apply: %s\n" "$*" >&2; }
    eval "$(sed -n "/^PROBE_FORM=/p; /^obs_probe() {/,/^}/p; /^obs_cannot_answer() {/,/^}/p; /^boot_poll() {/,/^}/p" "$3")"
    boot_poll "$START"' bp "$probe" "$polls" "$SB/scripts/runner-apply.sh" 2>&1
}
out="$(bp_run "$SB/scripts/runner-observability-probe.sh" 3)"; rc=$?
check "boot poll: probe rc 3 (table constant unset before the F16 alerts PR) stops at once with a named line [rc=$rc]" \
  "[ $rc -ne 0 ] && [ \$(grep -c 'boot: probe_cannot_answer rc=3' <<<\"\$out\") -eq 1 ] && grep -q 'not landed yet' <<<\"\$out\" && grep -q 'alerts PR' <<<\"\$out\" && ! grep -q 'bound expired' <<<\"\$out\""
out="$(bp_run "$SB/scripts/runner-observability-probe.sh" 3 BETTERSTACK_QUERY_HOST=attacker.betterstackdata.com)"; rc=$?
check "boot poll: probe rc 64 (query host not the pinned one) stops at once and surfaces the refusal [rc=$rc]" \
  "[ $rc -ne 0 ] && [ \$(grep -c 'boot: probe_cannot_answer rc=64' <<<\"\$out\") -eq 1 ] && grep -q 'not the pinned query host' <<<\"\$out\" && ! grep -q 'bound expired' <<<\"\$out\""
qmode empty
out="$(bp_run "$T/obs.sh" 3)"; rc=$?
bp_n="$(grep -c secrets_latched "$T/state/q.calls" 2>/dev/null)"
check "boot poll: probe rc 2 (no rows yet) keeps polling to the bound [rc=$rc polls=$bp_n]" \
  "[ $rc -ne 0 ] && [ '$bp_n' = 3 ] && grep -q 'bound expired' <<<\"\$out\" && ! grep -q 'probe_cannot_answer' <<<\"\$out\""
qmode all

# =========================== lib/runner-http.sh: the one pinned request helper (CS-01, TD-1) ===========================
cat >"$T/routes.sh" <<'EOF'
route() { printf '{}\n200'; }
EOF
hx() { # <credential name> <url>: one GET through the sandbox helper with every synthetic credential set
  (
    CURL="$STUB/curl"
    die() { printf '%s\n' "$2" >&2; exit "$1"; }
    CF_FACTORY_API_TOKEN="$SYN_CF_TOKEN" DOPPLER_TOKEN_TF="$SYN_TF_TOKEN" READ_TOKEN="$SYN_READ_TOKEN" \
      HCLOUD_TOKEN_FACTORY=SYNTHETIChcloudToken000000 BETTERSTACK_API_TOKEN="$SYN_BS_TOKEN" CF_API_TOKEN_DNS_EDIT=SYNTHETICdns0000000
    . "$SB/scripts/lib/runner-http.sh"
    r="$(http "$1" GET "$2")" || exit $?
    st "$r"
  )
}
for pair in "CF_FACTORY_API_TOKEN https://api.cloudflare.com/client/v4/user/tokens/verify" \
  "DOPPLER_TOKEN_TF https://api.doppler.com/v3/me" "HCLOUD_TOKEN_FACTORY https://api.hetzner.cloud/v1/servers" \
  "BETTERSTACK_API_TOKEN https://uptime.betterstack.com/api/v2/heartbeats" "BETTERSTACK_API_TOKEN https://telemetry.betterstack.com/api/v1/sources" "BETTERSTACK_API_TOKEN https://telemetry.betterstack.com/api/v2/sources"; do
  reset_state
  out="$(hx $pair 2>&1)"
  check "http helper: ${pair%% *} reaches its own pinned base (${pair#* })" "[ \"\$out\" = 200 ] && grep -qF '${pair#* }' '$T/state/requests.log'"
done
for url in https://api.doppler.com.evil.invalid/v3/me http://api.doppler.com/v3/me https://api.doppler.com/v2/me https://evil.invalid/v3/me 'https://api.doppler.com/v3/me x' https://telemetry.betterstack.com/api/v3/sources; do
  reset_state
  rc=0; err="$(hx DOPPLER_TOKEN_TF "$url" 2>&1 >/dev/null)" || rc=$?
  check "http helper: a non-pinned destination is refused before curl runs ($url)" "[ $rc -eq 1 ] && grep -qE 'not a pinned API base|whitespace' <<<\"\$err\" && [ ! -s '$T/state/argv.log' ]"
done
for pair in "BETTERSTACK_API_TOKEN https://api.doppler.com/v3/me api.doppler.com" "DOPPLER_TOKEN_TF https://uptime.betterstack.com/api/v2/heartbeats uptime.betterstack.com" \
  "HCLOUD_TOKEN_FACTORY https://api.cloudflare.com/client/v4/zones api.cloudflare.com" "CF_FACTORY_API_TOKEN https://api.hetzner.cloud/v1/servers api.hetzner.cloud" \
  "READ_TOKEN https://telemetry.betterstack.com/api/v1/sources telemetry.betterstack.com"; do
  set -- $pair
  reset_state
  rc=0; err="$(hx "$1" "$2" 2>&1 >/dev/null)" || rc=$?
  check "http helper: $1 aimed at another vendor's base is refused before curl runs ($3)" "[ $rc -eq 1 ] && grep -qF '$1 is never sent to $3' <<<\"\$err\" && [ ! -s '$T/state/argv.log' ]"
done
set --
reset_state
rc=0; (set -x; hx DOPPLER_TOKEN_TF https://api.doppler.com/v3/me) >/dev/null 2>&1 || rc=$?
check "http helper: xtrace at call time exits 78 before curl runs" "[ $rc -eq 78 ] && [ ! -s '$T/state/argv.log' ]"
rc=0; err="$(DOPPLER_TOKEN_TF="$DTF_STANDIN_LIT" bash -c "CURL='$STUB/curl'; die() { printf '%s\n' \"\$2\" >&2; exit \"\$1\"; }; . '$SB/scripts/lib/runner-http.sh'; http DOPPLER_TOKEN_TF GET https://api.doppler.com/v3/me" 2>&1 >/dev/null)" || rc=$?
check "http helper: the loader's withheld stand-in is refused by name before curl runs" "[ $rc -eq 10 ] && grep -q 'withheld DOPPLER_TOKEN_TF stand-in' <<<\"\$err\" && [ ! -s '$T/state/argv.log' ]"

# Each consumer, end to end: a sandbox mutant whose destination leaves the pin, or whose call names another vendor's
# credential, is refused by the helper and the request never reaches curl.
# The mutant sits in infra/.terraform/, the one untracked path the wrapper's tree check allows, so a wrapper mutant is
# judged on its own edit. infra/ stays its parent directory, and its siblings are copied beside it.
MUTD="$SB/.terraform"
mkdir -p "$MUTD/lib"; cp "$SB/scripts"/*.sh "$MUTD/"; cp "$SB/scripts/lib/runner-http.sh" "$MUTD/lib/"
pin_mut() { # <script> <sed expression>: writes $MUTD/pinmut-<script>, echoes it; empty when the edit missed
  local m="$MUTD/pinmut-$1"
  sed -e "$2" "$SB/scripts/$1" >"$m"
  if cmp -s "$m" "$SB/scripts/$1"; then rm -f "$m"; else printf '%s' "$m"; fi
}
pin_row() { # <label> <script> <sed> <refusal needle> <never-requested fixed string> <command words, @M@ = mutant>
  local label="$1" f="$2" ex="$3" needle="$4" never="$5" m rc=0 out
  shift 5
  m="$(pin_mut "$f" "$ex")"
  [ -n "$m" ] || { bad "pin: $label (the mutation did not land)"; return; }
  out="$("${@//@M@/$m}" 2>&1)" || rc=$?
  [ -n "${RST_DEBUG:-}" ] && printf "%s\n" "$out" | tail -n 6 >&2
  check "pin: $label" "[ $rc -ne 0 ] && grep -qF '$needle' <<<\"\$out\" && ! grep -qF '$never' '$T/state/argv.log'"
  rm -f "$m"
}
mint_env=(env DOPPLER_TOKEN_TF="$SYN_TF_TOKEN")
reset_state
pin_row "mint: a destination off the pinned Doppler base is refused" mint-runner-read-token.sh \
  "s|^API='https://api.doppler.com/v3/|API='https://api.doppler.com.evil.invalid/v3/|" 'not a pinned API base' evil.invalid "${mint_env[@]}" bash @M@ --count
reset_state
pin_row "mint: DOPPLER_TOKEN_TF's call re-aimed through another credential is refused" mint-runner-read-token.sh \
  's|http DOPPLER_TOKEN_TF "$1" "$2"$|http BETTERSTACK_API_TOKEN "$1" "$2"|' 'BETTERSTACK_API_TOKEN is never sent to api.doppler.com' https:// "${mint_env[@]}" bash @M@ --count
reset_state; bss_routes 1 1
pin_row "betterstack: a destination off the pinned Better Stack base is refused" create-betterstack-source.sh \
  "s|^UPTIME='https://uptime.betterstack.com/|UPTIME='https://uptime.betterstack.com.evil.invalid/|" 'not a pinned API base' evil.invalid "${bss_env[@]}" bash @M@ --pause
reset_state; bss_routes 1 1
pin_row "betterstack: DOPPLER_TOKEN_TF aimed at Better Stack Uptime is refused" create-betterstack-source.sh \
  's|http BETTERSTACK_API_TOKEN GET "$UPTIME|http DOPPLER_TOKEN_TF GET "$UPTIME|' 'DOPPLER_TOKEN_TF is never sent to uptime.betterstack.com' https://uptime "${bss_env[@]}" bash @M@ --pause
reset_state; bss_routes 1 1
pin_row "decommission: a destination off the pinned Better Stack base is refused (the copy that had no pin)" runner-decommission-offtf.sh \
  "s|^TELEMETRY='https://telemetry.betterstack.com/|TELEMETRY='https://telemetry.evil.invalid/|" 'not a pinned API base' evil.invalid "${bss_env[@]}" bash @M@ --confirm soleur-factory-runner-stg
reset_state; bss_routes 1 1
pin_row "decommission: DOPPLER_TOKEN_TF aimed at Better Stack Telemetry is refused" runner-decommission-offtf.sh \
  's|http BETTERSTACK_API_TOKEN GET "$TELEMETRY|http DOPPLER_TOKEN_TF GET "$TELEMETRY|' 'DOPPLER_TOKEN_TF is never sent to telemetry.betterstack.com' https://telemetry "${bss_env[@]}" bash @M@ --confirm soleur-factory-runner-stg
reset_state; pf_routes 1 none
pin_row "apply: a destination off the pinned Better Stack base is refused" runner-apply.sh \
  's|https://uptime.betterstack.com/api/v2/heartbeats?per_page=250|https://uptime.betterstack.com.evil.invalid/api/v2/heartbeats?per_page=250|' 'not a pinned API base' evil.invalid "${apply_env[@]}" bash @M@ --preflight steady
reset_state; pf_routes 1 none
pin_row "apply: HCLOUD_TOKEN_FACTORY aimed at Better Stack Uptime is refused" runner-apply.sh \
  "s|http BETTERSTACK_API_TOKEN GET 'https://uptime|http HCLOUD_TOKEN_FACTORY GET 'https://uptime|" 'HCLOUD_TOKEN_FACTORY is never sent to uptime.betterstack.com' https://uptime "${apply_env[@]}" bash @M@ --preflight steady

# =========================== runner-plan-shape.sh: steady and the runner obligation (SA-A2) ===========================
ps_plan() { jq -n --arg a "$1" --argjson acts "$2" '{format_version: "1.2", configuration: {root_module: {resources: []}}, resource_changes: [{address: $a, mode: "managed", type: ($a | split(".")[0]), change: {actions: $acts}}]}' >"$T/ps.json"; }
ps_rc() { local rc=0; bash "$SB/scripts/runner-plan-shape.sh" "$T/ps.json" steady >/dev/null 2>&1 || rc=$?; printf '%s' "$rc"; }
ps_plan cloudflare_workflow.runner_purge '["update"]'
check "plan-shape steady: an update of the Art. 17 purge workflow is admitted" "[ $(ps_rc) -eq 0 ]"
for acts in '["delete"]' '["delete","create"]' '["create","delete"]' '["forget"]'; do
  ps_plan cloudflare_workflow.runner_purge "$acts"
  check "plan-shape steady: $acts of the Art. 17 purge workflow (cloudflare_workflow.runner_purge) is refused" "[ $(ps_rc) -eq 1 ]"
done
ps_plan cloudflare_workflow.factory_run '["delete","create"]'
check "plan-shape steady: the obligation refusal is scoped to runner_purge (factory_run replace still admitted)" "[ $(ps_rc) -eq 0 ]"

# =========================== runner-plan-shape.sh steady: runner-class by VALUE (round-2 SB-1/SB-2, R2-F1) ===========================
# Rows shaped like a real `terraform show -json` resource_change ({address, mode, type, name, change: {actions, before,
# after, after_unknown}}): an attribute unknown at plan time is ABSENT from after and true in after_unknown. Every
# plan carries an unrelated worker update beside the row under test, as a real steady plan would.
pc_row() { # $1 address  $2 type  $3 actions  $4 before  $5 after  $6 after_unknown  [$7 module_address]
  jq -nc --arg a "$1" --arg t "$2" --argjson acts "$3" --argjson b "$4" --argjson af "$5" --argjson u "$6" --arg m "${7:-}" \
    '{address: $a, mode: "managed", type: $t, name: ($a | split(".") | last | sub("\\[.*$"; "")),
      provider_name: "registry.terraform.io/example/example",
      change: {actions: $acts, before: $b, after: $af, after_unknown: $u, before_sensitive: false, after_sensitive: {}}}
     + (if $m == "" then {} else {module_address: $m} end)'
}
pc_worker() { pc_row cloudflare_workers_script.factory_orchestrator cloudflare_workers_script '["update"]' '{"content":"a"}' '{"content":"b"}' '{}'; }
PC_CFG_EMPTY='{"root_module":{"resources":[]}}'
pc_plan() { # rows; PC_CONFIG (default PC_CFG_EMPTY) is the plan's configuration object (null = absent)
  { pc_worker; for r in "$@"; do printf '%s\n' "$r"; done; } \
    | jq -s --argjson cfg "${PC_CONFIG:-$PC_CFG_EMPTY}" '{format_version: "1.2", terraform_version: "1.17.3", resource_changes: .}
        + (if $cfg == null then {} else {configuration: $cfg} end)' >"$T/pc.json"
}
pc_run() { local rc=0; bash "${PC_SHAPE:-$SB/scripts/runner-plan-shape.sh}" "$T/pc.json" steady >"$T/pc.out" 2>&1 || rc=$?; printf '%s' "$rc"; }
PC_NEW_SECRET_U='{"id":true,"value":true,"computed":true}'
pc_case() { # $1 label  $2 expected rc  $3 needle in output ("" = none)  then the rows
  local label="$1" want="$2" needle="$3"; shift 3
  pc_plan "$@"
  local rc; rc="$(pc_run)"
  check "plan-shape steady (runner-class by value): $label [rc=$rc]" "[ $rc -eq $want ] && { [ -z '$needle' ] || grep -qF -- '$needle' '$T/pc.out'; }"
}
PC1="$(pc_row doppler_secret.x doppler_secret '["create"]' null '{"project":"soleur-factory-runner","config":"stg","name":"X"}' "$PC_NEW_SECRET_U")"
PC2="$(pc_row doppler_secret.x doppler_secret '["create"]' null '{"config":"stg","name":"X"}' '{"id":true,"value":true,"computed":true,"project":true}')"
PC3="$(pc_row hcloud_volume.scratch hcloud_volume '["create"]' null '{"size":10}' '{"id":true,"server_id":true}')"
PC4="$(pc_row module.extra.doppler_secret.x doppler_secret '["create"]' null '{"project":"soleur","config":"dev_factory_staging","name":"X"}' "$PC_NEW_SECRET_U" module.extra)"
PC5="$(pc_row doppler_secret.cf_account_id doppler_secret '["update"]' '{"project":"soleur","config":"dev_factory_staging","name":"CF_ACCOUNT_ID"}' '{"project":"soleur","config":"dev_factory_staging","name":"CF_ACCOUNT_ID"}' '{"value":true}')"
PC6="$(pc_row doppler_project.y doppler_project '["create"]' null '{"name":"soleur-factory-runner"}' '{"id":true}')"
PC7="$(pc_row doppler_environment.z doppler_environment '["delete"]' '{"project":"soleur-factory-runner","slug":"stg2"}' null '{}')"
PC8="$(jq -nc '{address: "doppler_secret.notype", mode: "managed", change: {actions: ["create"], before: null, after: {}, after_unknown: {}}}')"
PC9="$(jq -nc '{address: "data.hcloud_server.r", mode: "data", type: "hcloud_server", name: "r", change: {actions: ["read"], before: null, after: {}, after_unknown: {id: true}}}')"
pc_case "PC0 an unrelated worker update alone is admitted" 0 "ADMITTED (steady)"
pc_case "PC1 doppler_secret in worker.tf whose project (from a local) is the runner project is refused" 1 "bound to the runner project by value" "$PC1"
pc_case "PC2 doppler_secret whose project is unknown at plan time is refused (fail closed)" 1 "project is unknown at plan time" "$PC2"
pc_case "PC3 an hcloud_* create outside runner_owned is refused" 1 "an hcloud_* change outside runner_owned" "$PC3"
pc_case "PC4 a module-scoped change is refused" 1 "module-scoped change" "$PC4"
pc_case "PC5 an update of a non-runner doppler_secret (project soleur) is admitted" 0 "allowed (not runner-owned): doppler_secret.cf_account_id update" "$PC5"
pc_case "PC6 a doppler_project named as the runner project is refused" 1 "bound to the runner project by value" "$PC6"
pc_case "PC7 a delete of a doppler resource whose BEFORE project is the runner project is refused" 1 "bound to the runner project by value" "$PC7"
pc_case "PC8 a row with no .type is refused" 1 "carries no .type" "$PC8"
pc_case "PC9 a data-source read is not a change (admitted)" 0 "ADMITTED (steady)" "$PC9"
pc_case "PC10 a no-op hcloud row is not a change (admitted)" 0 "ADMITTED (steady)" "$(pc_row hcloud_volume.scratch hcloud_volume '["no-op"]' '{"size":10}' '{"size":10}' '{}')"
# Round 3 (ST-1/ST-2/ST-4/ST-5, TD-9): the class, bound to the plan. TD-9: one row per doppler_project disjunct.
PC11="$(pc_row doppler_project.renamed doppler_project '["delete"]' '{"name":"soleur-factory-runner"}' null '{}')"
PC12="$(pc_row doppler_project.y doppler_project '["create"]' null '{}' '{"id":true,"name":true}')"
PC13="$(pc_row terraform_data.x terraform_data '["create"]' null '{"input":"a"}' '{"id":true,"output":true}')"
PC16="$(pc_row cloudflare_zero_trust_access_application.extra cloudflare_zero_trust_access_application '["create"]' null '{"domain":"factory-runner-staging.soleur.ai/admin","type":"self_hosted"}' '{"id":true,"aud":true}')"
PC17="$(pc_row cloudflare_workflow.runner_purge cloudflare_workflow '["update"]' '{"workflow_name":"soleur-factory-runner-purge-staging","class_name":"A"}' '{"workflow_name":"soleur-factory-runner-purge-staging","class_name":"B"}' '{}')"
PC18="$(pc_row cloudflare_workers_script.factory_orchestrator cloudflare_workers_script '["update"]' '{"bindings":[{"name":"FACTORY_WORKFLOW","workflow_name":"soleur-factory-run-staging"},{"name":"RUNNER_PURGE_WORKFLOW","workflow_name":"soleur-factory-runner-purge-staging"}]}' '{"bindings":[{"name":"FACTORY_WORKFLOW","workflow_name":"soleur-factory-run-staging"},{"name":"RUNNER_PURGE_WORKFLOW","workflow_name":"soleur-factory-runner-purge-staging"}],"content":"c"}' '{}')"
PC19="$(pc_row cloudflare_workflow.factory_run cloudflare_workflow '["update"]' '{"workflow_name":"soleur-factory-run-staging"}' '{"workflow_name":"soleur-factory-runner-purge-staging"}' '{}')"
PC20="$(pc_row cloudflare_workflow.runner_purge cloudflare_workflow '["update"]' '{"workflow_name":"soleur-factory-runner-purge-staging"}' '{}' '{"workflow_name":true}')"
PC21="$(pc_row cloudflare_queue.q cloudflare_queue '["update"]' '{"queue_name":"q"}' '{"queue_name":"q","settings":{"factory-runner-staging.soleur.ai":"x"}}' '{}')"
PC22_CFG='{"root_module":{"resources":[{"address":"cloudflare_queue.factory_compounding_eu","mode":"managed","type":"cloudflare_queue","name":"factory_compounding_eu","provider_config_key":"cloudflare","provisioners":[{"type":"local-exec","expressions":{"command":{"constant_value":"true"}}}],"expressions":{},"schema_version":0}]}}'
PC24="$(pc_row doppler_project.factory_runner doppler_project '["forget"]' '{"name":"soleur-factory-runner"}' null '{}')"
PC25="$(pc_row cloudflare_workflow.runner_purge cloudflare_workflow '["forget"]' '{"workflow_name":"soleur-factory-runner-purge-staging"}' null '{}')"
pc_case "PC11 a delete of the runner project at a non-owned address (before.name) is refused by value (TD-9)" 1 "bound to the runner project by value" "$PC11"
pc_case "PC12 a doppler_project create whose name is unknown at plan time is refused (TD-9)" 1 "project is unknown at plan time" "$PC12"
pc_case "PC13 a terraform_data create outside runner_owned is refused by the type allowlist (ST-1)" 1 "type terraform_data is not one the non-runner root files declare" "$PC13"
pc_case "PC14 a null_resource create is refused by the type allowlist" 1 "type null_resource is not one" "$(pc_row null_resource.x null_resource '["create"]' null '{}' '{"id":true}')"
pc_case "PC15 a doppler_service_account create (workplace scope, ST-4) is refused by the type allowlist" 1 "type doppler_service_account is not one" "$(pc_row doppler_service_account.x doppler_service_account '["create"]' null '{"name":"x","workplace_role":"admin"}' '{"slug":true}')"
pc_case "PC16 a non-runner access application on the runner hostname is refused by deep value (ST-2)" 1 "names factory-runner outside the deep-value allowlist at domain" "$PC16"
pc_case "PC17 must-PASS: the purge workflow update carrying its allowlisted workflow_name" 0 "ADMITTED (steady)" "$PC17"
pc_case "PC18 must-PASS: the Worker update carrying the allowlisted purge binding workflow_name" 0 "ADMITTED (steady)" "$PC18"
pc_case "PC19 the allowlisted value at another address is refused (the triple is exact)" 1 "names factory-runner outside the deep-value allowlist at workflow_name" "$PC19"
pc_case "PC20 must-PASS: the allowlisted path unknown at plan time is not judged by deep value" 0 "ADMITTED (steady)" "$PC20"
pc_case "PC21 an object key naming the runner hostname is refused" 1 "an object key names factory-runner" "$PC21"
PC_CONFIG="$PC22_CFG" pc_case "PC22 a provisioner on a non-runner resource in configuration is refused (ST-1)" 1 "provisioner refused under steady: cloudflare_queue.factory_compounding_eu"
PC_CONFIG=null pc_case "PC23 a plan without configuration.root_module is refused (provisioners would be invisible)" 1 "carries no configuration.root_module"
pc_case "PC24 a forget of a runner_owned address is refused" 1 "runner-owned change refused under steady: doppler_project.factory_runner forget" "$PC24"
pc_case "PC25 a forget of the runner obligation is refused (ST-5)" 1 "runner obligation delete, replace or forget refused" "$PC25"
# TD-12: one row per conjunct of the deep-value guard (value, path, case, separator class); each has a mutant below.
PC26="$(pc_row cloudflare_workflow.runner_purge cloudflare_workflow '["update"]' '{"workflow_name":"soleur-factory-runner-purge-staging"}' '{"workflow_name":"soleur-factory-runner-evil"}' '{}')"
PC27="$(pc_row cloudflare_workflow.runner_purge cloudflare_workflow '["update"]' '{"workflow_name":"soleur-factory-runner-purge-staging"}' '{"workflow_name":"soleur-factory-runner-purge-staging","class_name":"soleur-factory-runner-purge-staging"}' '{}')"
PC28="$(pc_row cloudflare_queue.q cloudflare_queue '["update"]' '{"queue_name":"q"}' '{"queue_name":"Factory-Runner-x"}' '{}')"
PC29="$(pc_row cloudflare_queue.q cloudflare_queue '["update"]' '{"queue_name":"q"}' '{"queue_name":"q","sep_u":"factory_runner_x","sep_d":"factory.runner.x","sep_n":"factoryrunner"}' '{}')"
pc_case "PC26 another value at the allowlisted address and path is refused (value leg of the triple)" 1 "outside the deep-value allowlist at workflow_name" "$PC26"
pc_case "PC27 the allowlisted value at another path of the allowlisted address is refused (path leg)" 1 "outside the deep-value allowlist at class_name" "$PC27"
pc_case "PC28 an uppercase runner name is refused (any case)" 1 "outside the deep-value allowlist at queue_name" "$PC28"
pc_case "PC29 the _ . and empty separators are each refused" 1 "outside the deep-value allowlist at sep_d,sep_n,sep_u" "$PC29"
# TD-13: a provisioner inside a module call in configuration (the mods recursion).
PC22B_CFG='{"root_module":{"resources":[],"module_calls":{"m":{"source":"./m","module":{"resources":[{"address":"terraform_data.x","mode":"managed","type":"terraform_data","name":"x","provisioners":[{"type":"local-exec","expressions":{"command":{"constant_value":"true"}}}],"expressions":{},"schema_version":0}]}}}}}'
PC_CONFIG="$PC22B_CFG" pc_case "PC22b a provisioner inside a module call in configuration is refused (TD-13)" 1 "provisioner refused under steady: terraform_data.x"
# CQ-E3: a jq evaluation error in the steady block refuses with a named line (exit 1), never jq's own rc.
PC_CONFIG='{"root_module":{"resources":"x"}}' pc_case "PC30 a configuration jq cannot walk refuses with reason=plan_parse_failed (CQ-E3)" 1 "REFUSED (steady): steady evaluation failed reason=plan_parse_failed"
pc_case "PC31 a resource_changes row jq cannot evaluate refuses with reason=plan_parse_failed (CQ-E3)" 1 "REFUSED (steady): steady evaluation failed reason=plan_parse_failed" \
  '{"address":5,"mode":"managed","type":"cloudflare_queue","name":"q","change":{"actions":["update"],"before":{},"after":{},"after_unknown":{}}}'
# The type allowlist equals the resource types the non-runner root files declare, derived from the tree (no drift).
pc_types_script="$(sed -n "/^NONRUNNER_TYPES='/,/'\$/p" "$INFRA_DIR/scripts/runner-plan-shape.sh" | tr -d "'" | sed 's/^NONRUNNER_TYPES=//' | LC_ALL=C sort -u | tr '\n' ' ')"
pc_types_tree="$(for f in "$INFRA_DIR"/*.tf; do case "$(basename "$f")" in runner-*) ;; *) sed -n 's/^resource "\([a-z0-9_]*\)" .*/\1/p' "$f" ;; esac; done | LC_ALL=C sort -u | tr '\n' ' ')"
check "plan-shape: NONRUNNER_TYPES equals the resource types of the non-runner *.tf [script: $pc_types_script| tree: $pc_types_tree]" "[ -n '$pc_types_tree' ] && [ '$pc_types_script' = '$pc_types_tree' ]"
# The constant the value checks key on is the runner project the root actually defines (no drift).
pc_rp_script="$(sed -n "s/^RUNNER_PROJECT='\\(.*\\)'\$/\\1/p" "$INFRA_DIR/scripts/runner-plan-shape.sh")"
pc_rp_tf="$(sed -n 's/^  runner_doppler_project = "\(.*\)"$/\1/p' "$INFRA_DIR/runner-variables.tf")"
check "plan-shape: RUNNER_PROJECT ($pc_rp_script) equals runner-variables.tf local.runner_doppler_project" "[ -n '$pc_rp_script' ] && [ '$pc_rp_script' = '$pc_rp_tf' ]"
# Mutation proofs: each value check, disabled in a sandbox copy, turns its row from refused to admitted
# (PC8: the named refusal disappears), so every row above is a red of its own check.
PCM="$T/pcm"; mkdir -p "$PCM/scripts"; cp "$INFRA_DIR/runner-expected-sets.json" "$PCM/"
pc_mut() { # $1 label  $2 sed expression  $3 row  $4 needle that must vanish  [$5 rc the mutant must give]
  sed "$2" "$INFRA_DIR/scripts/runner-plan-shape.sh" >"$PCM/scripts/runner-plan-shape.sh"
  if cmp -s "$PCM/scripts/runner-plan-shape.sh" "$INFRA_DIR/scripts/runner-plan-shape.sh"; then bad "plan-shape mutation $1: the sed anchor matched nothing"; return; fi
  pc_plan "$3"; local rc; rc="$(PC_SHAPE="$PCM/scripts/runner-plan-shape.sh" pc_run)"
  check "plan-shape mutation $1: with the check disabled the row is no longer refused by it [rc=$rc]" "! grep -qF -- '$4' '$T/pc.out' && { [ -z '${5:-}' ] || [ $rc -eq ${5:-0} ]; }"
}
pc_mut M1-bound 's/(\$t | startswith("doppler_")) and (\$b\.project == \$rp/false and ($b.project == $rp/' "$PC1" "bound to the runner project by value"
pc_mut M2-unknown 's/(\$t | startswith("doppler_")) and (\$u\.project == true/false and ($u.project == true/' "$PC2" "project is unknown at plan time" 0
pc_mut M3-hcloud 's/elif (\$t | startswith("hcloud_")) then/elif false then/' "$PC3" "an hcloud_* change outside runner_owned"
pc_mut M4-module 's/elif (\.address | startswith("module\.")) or ((\.module_address \/\/ null) != null) then/elif false then/' "$PC4" "module-scoped change" 0
pc_mut M5-type 's/if (\$t | type) != "string" then/if false then/' "$PC8" "carries no .type"
# Round 3: one mutant per new check and per doppler_project disjunct (TD-9). M1/M3/M6/M7 rows stay refused by a later
# layer (deep value or the type allowlist), so those assert only that their own refusal vanished.
pc_mut M6-docname-before 's/or (\$t == "doppler_project" and (\$b\.name == \$rp or /or ($t == "doppler_project" and (/' "$PC11" "bound to the runner project by value"
pc_mut M7-docname-unknown 's/ or (\$t == "doppler_project" and \$u\.name == true))/)/' "$PC12" "project is unknown at plan time"
pc_mut M8-typeallow 's/elif (\$tset | index(\[\$t\])) == null then/elif false then/' "$PC13" "not one the non-runner root files declare" 0
pc_mut M9-deepvalue 's/if (\$hp | length) > 0 then/if false then/' "$PC16" "names factory-runner outside the deep-value allowlist" 0
pc_mut M10-deepkey 's/elif (keyhits(\$b) + keyhits(\$af) | length) > 0 then/elif false then/' "$PC21" "an object key names factory-runner" 0
PC_CONFIG="$PC22_CFG" pc_mut M11-provisioner 's/select(((\.provisioners \/\/ \[\]) | length) > 0)/select(false)/' "" "provisioner refused under steady" 0
PC_CONFIG=null pc_mut M12-noconfig 's/|| refuse "the plan carries no configuration\.root_module/|| : "/' "" "carries no configuration.root_module" 0
pc_mut M13-obligation-forget 's/\[\[ "\$acts" != update \&\& "\$acts" != create \]\]/[[ ",$acts," == *,delete,* ]]/' "$PC25" "runner obligation delete, replace or forget refused" 0
# TD-12/TD-13: one mutant per deep-value conjunct and for the module-call recursion.
pc_mut M14-allow-value 's/ and \.value == \$h\.v)/)/' "$PC26" "outside the deep-value allowlist" 0
pc_mut M15-allow-path 's/ and \.path == \$h\.p and / and /' "$PC27" "outside the deep-value allowlist" 0
pc_mut M16-downcase 's/def rn: ascii_downcase | test/def rn: test/' "$PC28" "outside the deep-value allowlist" 0
pc_mut M17-sep-hyphen-only 's/test("factory\[-_\.\]?runner")/test("factory-runner")/' "$PC29" "outside the deep-value allowlist" 0
pc_mut M18-sep-no-underscore 's/test("factory\[-_\.\]?runner")/test("factory[-.]?runner")/' "$PC29" "at sep_d,sep_n,sep_u"
pc_mut M19-sep-no-dot 's/test("factory\[-_\.\]?runner")/test("factory[-_]?runner")/' "$PC29" "at sep_d,sep_n,sep_u"
pc_mut M20-sep-required 's/test("factory\[-_\.\]?runner")/test("factory[-_.]runner")/' "$PC29" "at sep_d,sep_n,sep_u"
PC_CONFIG="$PC22B_CFG" pc_mut M21-no-module-recursion 's/def mods: \., ((\.module_calls \/\/ {}) | \.\[\] | (\.module \/\/ {}) | mods);/def mods: .;/' "" "provisioner refused under steady" 0

# =========================== runner-plan-shape.sh steady: configuration reference binding (round-5 CTO ruling (a)) ===========================
# Terraform normalises every reference in configuration (`var /**/ . x` plans as "var.x"), so the binding is
# formatting-independent. PR_BASE mirrors the real tree's runner-name references outside runner-*.tf: the two provider
# credentials (main.tf) and the three runner outputs (outputs.tf), plus the non-runner local runner_purge_workflow_name
# (variables.tf; exact names, never a runner_ prefix) and a runner_owned resource reading a runner data source.
PR_BASE='{"provider_config":{"cloudflare":{"name":"cloudflare","expressions":{"api_token":{"references":["var.cf_api_token"]}}},
 "cloudflare.dns":{"name":"cloudflare","alias":"dns","expressions":{"api_token":{"references":["var.cf_api_token_dns_edit"]}}},
 "hcloud":{"name":"hcloud","expressions":{"token":{"references":["var.hcloud_token_factory"]}}}},
 "root_module":{"resources":[
 {"address":"cloudflare_workers_script.factory_orchestrator","mode":"managed","type":"cloudflare_workers_script","name":"factory_orchestrator","expressions":{"bindings":[{"name":{"constant_value":"RUNNER_PURGE_WORKFLOW"},"workflow_name":{"references":["local.runner_purge_workflow_name"]}}]},"schema_version":0},
 {"address":"doppler_secret.runner_tunnel_token","mode":"managed","type":"doppler_secret","name":"runner_tunnel_token","count_expression":{"references":["local.runner_tunnel_up_count"]},"expressions":{"value":{"references":["data.cloudflare_zero_trust_tunnel_cloudflared_token.factory_runner[0].token","data.cloudflare_zero_trust_tunnel_cloudflared_token.factory_runner[0]","data.cloudflare_zero_trust_tunnel_cloudflared_token.factory_runner"]}},"schema_version":0},
 {"address":"data.cloudflare_zero_trust_tunnel_cloudflared_token.factory_runner","mode":"data","type":"cloudflare_zero_trust_tunnel_cloudflared_token","name":"factory_runner","expressions":{"tunnel_id":{"references":["cloudflare_zero_trust_tunnel_cloudflared.factory_runner[0].id","cloudflare_zero_trust_tunnel_cloudflared.factory_runner[0]","cloudflare_zero_trust_tunnel_cloudflared.factory_runner"]}},"schema_version":0}],
 "outputs":{"runner_tunnel_id":{"expression":{"references":["cloudflare_zero_trust_tunnel_cloudflared.factory_runner"]}},
 "runner_access_aud":{"expression":{"references":["cloudflare_zero_trust_access_application.factory_runner"]}},
 "runner_server_id":{"expression":{"references":["hcloud_server.factory_runner"]}},
 "worker_name":{"expression":{"references":["cloudflare_workers_script.factory_orchestrator.script_name","cloudflare_workers_script.factory_orchestrator"]}}}}}'
pr_cfg() { jq -c "$1" <<<"$PR_BASE"; } # $1 jq edit of PR_BASE
PR_LEAK_RES='{"address":"doppler_secret.leak","mode":"managed","type":"doppler_secret","name":"leak","expressions":{"value":{"references":["var.hcloud_token_factory"]}},"schema_version":0}'
PR1_CFG="$(pr_cfg ".root_module.resources += [$PR_LEAK_RES]")"
PR2_CFG="$(pr_cfg '.root_module.resources[0].expressions.bindings += [{"text":{"references":["doppler_secret.runner_tunnel_token[0].value","doppler_secret.runner_tunnel_token[0]","doppler_secret.runner_tunnel_token"]}}]')"
PR3_CFG="$(pr_cfg '.root_module.resources += [{"address":"cloudflare_queue.q","mode":"managed","type":"cloudflare_queue","name":"q","count_expression":{"references":["data.cloudflare_zero_trust_organization.factory_runner[0].auth_domain"]},"expressions":{},"schema_version":0}]')"
PR4_CFG="$(pr_cfg '.root_module.resources += [{"address":"cloudflare_r2_bucket.b","mode":"managed","type":"cloudflare_r2_bucket","name":"b","for_each_expression":{"references":["local.runner_hostname"]},"expressions":{},"schema_version":0}]')"
PR5_CFG="$(pr_cfg '.root_module.module_calls = {"m":{"source":"./m","expressions":{"x":{"references":["var.runner_doppler_read_token"]}},"module":{}}}')"
PR6_CFG="$(pr_cfg '.root_module.module_calls = {"m":{"source":"./m","module":{"resources":[{"address":"cloudflare_queue.q","mode":"managed","type":"cloudflare_queue","name":"q","expressions":{"x":{"references":["local.runner_doppler_project"]}},"schema_version":0}]}}}')"
PR7_CFG="$(pr_cfg '.root_module.outputs.leak = {"expression":{"references":["doppler_secret.runner_luks_key"]}}')"
PR8_CFG="$(pr_cfg '.root_module.outputs.runner_server_id.expression.references += ["doppler_secret.runner_luks_key"]')"
PR9_CFG="$(pr_cfg '.provider_config.cloudflare.expressions.api_token.references = ["var.hcloud_token_factory"]')"
PC_CONFIG="$PR_BASE" pc_case "PR0 must-PASS: the real tree's runner-name references (providers, runner outputs, runner-owned reads) are admitted" 0 "ADMITTED (steady)"
PC_CONFIG="$PR1_CFG" pc_case "PR1 a non-runner doppler_secret reading var.hcloud_token_factory (any HCL spelling) is refused" 1 "resource doppler_secret.leak references var.hcloud_token_factory reason=runner_reference"
PC_CONFIG="$PR2_CFG" pc_case "PR2 a nested block reading doppler_secret.runner_tunnel_token[0].value is refused" 1 "resource cloudflare_workers_script.factory_orchestrator references doppler_secret.runner_tunnel_token reason=runner_reference"
PC_CONFIG="$PR3_CFG" pc_case "PR3 a count_expression reading a runner data source (indexed form only) is refused" 1 "resource cloudflare_queue.q references data.cloudflare_zero_trust_organization.factory_runner reason=runner_reference"
PC_CONFIG="$PR4_CFG" pc_case "PR4 a for_each_expression reading a runner local is refused" 1 "resource cloudflare_r2_bucket.b references local.runner_hostname reason=runner_reference"
PC_CONFIG="$PR5_CFG" pc_case "PR5 a module call passing a runner variable is refused" 1 "module_call m references var.runner_doppler_read_token reason=runner_reference"
PC_CONFIG="$PR6_CFG" pc_case "PR6 a resource inside a module body naming a runner local is refused (fail closed)" 1 "resource cloudflare_queue.q references local.runner_doppler_project reason=runner_reference"
PC_CONFIG="$PR7_CFG" pc_case "PR7 a new output reading a runner secret is refused" 1 "output leak references doppler_secret.runner_luks_key reason=runner_reference"
PC_CONFIG="$PR8_CFG" pc_case "PR8 an allowlisted runner output reading another runner name is refused (the pair is exact)" 1 "output runner_server_id references doppler_secret.runner_luks_key reason=runner_reference"
PC_CONFIG="$PR9_CFG" pc_case "PR9 the default cloudflare provider reading the hcloud token is refused (provider pair is exact)" 1 "provider_config cloudflare references var.hcloud_token_factory reason=runner_reference"
# HCL comment strip (copy of apps/web-platform/infra/seo-redirect-monitors.test.sh strip_comments): `#`, `//` and
# `/* */` outside quotes are dropped. HCL only.
hb_strip() { # <file>
  awk '
    {
      line = $0; out = ""; q = ""; i = 1; n = length(line)
      while (i <= n) {
        c = substr(line, i, 1)
        if (inblock) {
          if (c == "*" && substr(line, i + 1, 1) == "/") { inblock = 0; i += 2; continue }
          i++; continue
        }
        if (q != "") {
          if (c == "\\") { out = out c substr(line, i + 1, 1); i += 2; continue }
          if (c == q) { q = "" }
          out = out c; i++; continue
        }
        if (c == "\"" || c == "'"'"'") { q = c; out = out c; i++; continue }
        if (c == "#") { break }
        if (c == "/" && substr(line, i + 1, 1) == "/") { break }
        if (c == "/" && substr(line, i + 1, 1) == "*") { inblock = 1; i += 2; continue }
        out = out c; i++
      }
      print out
    }
  ' "$1"
}
# Drift: RUNNER_NAMES equals the var/local/data/module names declared in runner-*.tf (resources come from runner_owned,
# which tests/runner-closed-sets.sh pins to the runner resource headers), and REF_ALLOW's names equal the runner names
# the non-runner *.tf actually reference (comments excluded): a new legitimate reference reds here until allowlisted.
pr_names_script="$(sed -n "/^RUNNER_NAMES='/,/'\$/p" "$INFRA_DIR/scripts/runner-plan-shape.sh" | tr -d "'" | sed 's/^RUNNER_NAMES=//' | LC_ALL=C sort -u | tr '\n' ' ')"
pr_names_tree="$(for f in "$INFRA_DIR"/runner-*.tf; do
  sed -n -e 's/^variable "\([a-z0-9_]*\)" .*/var.\1/p' -e 's/^data "\([a-z0-9_]*\)" "\([a-z0-9_]*\)" .*/data.\1.\2/p' -e 's/^module "\([a-z0-9_]*\)" .*/module.\1/p' "$f"
  awk '/^locals \{/{l=1;next} l&&/^\}/{l=0} l&&/^  [a-z0-9_]+ *=/{print "local." $1}' "$f"
done | LC_ALL=C sort -u | tr '\n' ' ')"
check "plan-shape: RUNNER_NAMES equals the var/local/data/module names of runner-*.tf [script: $pr_names_script| tree: $pr_names_tree]" "[ -n '$pr_names_tree' ] && [ '$pr_names_script' = '$pr_names_tree' ]"
pr_allow_script="$(sed -n "s/^REF_ALLOW='\\(.*\\)'\$/\\1/p" "$INFRA_DIR/scripts/runner-plan-shape.sh" | jq -r '.[].ref' | LC_ALL=C sort -u | tr '\n' ' ')"
pr_allnames="$(printf '%s\n' $pr_names_script; jq -r '.runner_owned[]' "$INFRA_DIR/runner-expected-sets.json")"
pr_tree_refs() { # <dir>: the runner names its non-runner *.tf reference, comments of every form stripped (CV-P3-2)
  local f
  for f in "$1"/*.tf; do case "$(basename "$f")" in runner-*) ;; *) hb_strip "$f" ;; esac; done \
    | grep -oE '\b(var|local|module)\.[a-z0-9_]+|\bdata\.[a-z0-9_]+\.[a-z0-9_]+|\b[a-z0-9]+_[a-z0-9_]+\.[a-z0-9_]+' | LC_ALL=C sort -u | grep -Fxf <(printf '%s\n' "$pr_allnames") | tr '\n' ' '
}
pr_allow_tree="$(pr_tree_refs "$INFRA_DIR")"
check "plan-shape: REF_ALLOW names equal the runner names the non-runner *.tf reference [script: $pr_allow_script| tree: $pr_allow_tree]" "[ -n '$pr_allow_tree' ] && [ '$pr_allow_script' = '$pr_allow_tree' ]"
mkdir -p "$T/prtf"; cp "$INFRA_DIR"/*.tf "$T/prtf/"
printf 'locals {\n  pr_fx = 1 # local.runner_hostname\n  pr_fy = 2 /* local.runner_doppler_project */\n}\n' >"$T/prtf/fx.tf"
check "plan-shape: a runner name only in a trailing or block comment is not a reference (CV-P3-2)" "[ \"\$(pr_tree_refs '$T/prtf')\" = '$pr_allow_tree' ]"
printf 'locals {\n  pr_fx = local.runner_hostname # note\n}\n' >"$T/prtf/fx.tf"
check "plan-shape: the same name in code is a reference" "[ \"\$(pr_tree_refs '$T/prtf')\" != '$pr_allow_tree' ]"
# ARC-4: DEEP_ALLOW admits one literal, the purge workflow's name. Renaming the local must red here, not at apply time.
arc_verdict() { # <variables.tf>
  local l d
  l="$(sed -n 's/^  runner_purge_workflow_name = "\([a-z0-9-]*\)"$/\1/p' "$1")"
  d="$(sed -n "/^DEEP_ALLOW='/,/'\$/p" "$INFRA_DIR/scripts/runner-plan-shape.sh" | sed -e "s/^DEEP_ALLOW='//" -e "s/'\$//" | jq -r '[.[].value] | unique | join(",")')"
  if [ -n "$l" ] && [ "$l" = "$d" ]; then printf 'ok'; else printf '%s!=%s' "$d" "$l"; fi
}
arc_v="$(arc_verdict "$INFRA_DIR/variables.tf")"
check "plan-shape: every DEEP_ALLOW value equals local.runner_purge_workflow_name (ARC-4) [$arc_v]" "[ '$arc_v' = ok ]"
sed 's/^\(  runner_purge_workflow_name = "\).*/\1soleur-factory-runner-purge-renamed"/' "$INFRA_DIR/variables.tf" >"$T/arc.tf"
arc_v="$(arc_verdict "$T/arc.tf")"
check "plan-shape: a renamed purge workflow local is caught (ARC-4) [$arc_v]" "[ '$arc_v' = 'soleur-factory-runner-purge-staging!=soleur-factory-runner-purge-renamed' ]"
# One mutant per leg of the reference walk.
PC_CONFIG="$PR1_CFG" pc_mut M22-ref-resources 's/select(\.address as \$x | \$rn | index(\[\$x\]) == null) | hit/select(false) | hit/' "" "references var.hcloud_token_factory reason=runner_reference" 0
PC_CONFIG="$PR7_CFG" pc_mut M23-ref-outputs 's/| \.value | hit("output \\(\$k)"; \$rn)/| empty/' "" "references doppler_secret.runner_luks_key reason=runner_reference" 0
PC_CONFIG="$PR5_CFG" pc_mut M24-ref-module-calls 's/| \.value | del(\.module) | hit("module_call \\(\$k)"; \$rn)/| empty/' "" "references var.runner_doppler_read_token reason=runner_reference" 0
PC_CONFIG="$PR9_CFG" pc_mut M25-ref-providers 's/| \.value | hit("provider_config \\(\$k)"; \$rn)/| empty/' "" "references var.hcloud_token_factory reason=runner_reference" 0
PC_CONFIG="$PR6_CFG" pc_mut M26-ref-module-bodies 's/(\.root_module | mods$/(.root_module/' "" "references local.runner_doppler_project reason=runner_reference" 0
PC_CONFIG="$PR3_CFG" pc_mut M27-ref-index-strip 's/map(sub("\\\\\[\.\*\$"; ""))/map(.)/' "" "references data.cloudflare_zero_trust_organization.factory_runner reason=runner_reference" 0
PC_CONFIG="$PR8_CFG" pc_mut M28-ref-allow-pair 's/any(\$allow\[\]; \.at == \$at and \.ref == \$r)/any($allow[]; .at == $at)/' "" "output runner_server_id references doppler_secret.runner_luks_key" 0

# =========================== runner-plan-shape.sh steady: unknown hostname (round-5 CTO ruling (b)) ===========================
# A hostname-bearing attribute unknown at plan time is absent from .after, so deep value cannot see it: an interpolated
# or computed runner hostname would pass. Refused on the listed types (mirrors the unknown doppler project rule).
PH1="$(pc_row cloudflare_zero_trust_access_application.factory_staging_dispatch cloudflare_zero_trust_access_application '["update"]' '{"name":"soleur-factory-staging-dispatch","domain":"dispatch-staging.soleur.ai"}' '{"name":"soleur-factory-staging-dispatch"}' '{"domain":true}')"
PH2="$(pc_row cloudflare_zero_trust_access_application.factory_staging_dispatch cloudflare_zero_trust_access_application '["update"]' '{"name":"soleur-factory-staging-dispatch","domain":"dispatch-staging.soleur.ai"}' '{"name":"soleur-factory-staging-dispatch","domain":"dispatch-staging.soleur.ai","destinations":[{"type":"public"}]}' '{"destinations":[{"uri":true}]}')"
PH3="$(pc_row cloudflare_workers_custom_domain.factory_dispatch_sink cloudflare_workers_custom_domain '["delete","create"]' '{"hostname":"dispatch-staging.soleur.ai"}' '{"service":"s"}' '{"id":true,"hostname":true}')"
PH4="$(pc_row cloudflare_zero_trust_access_application.factory_staging_dispatch cloudflare_zero_trust_access_application '["create"]' null '{"name":"soleur-factory-staging-dispatch","domain":"dispatch-staging.soleur.ai","type":"self_hosted"}' '{"id":true,"aud":true}')"
pc_case "PH1 an unknown domain on a non-runner access application is refused" 1 "at domain reason=unknown_hostname" "$PH1"
pc_case "PH2 an unknown destinations[].uri on a non-runner access application is refused" 1 "at destinations.[].uri reason=unknown_hostname" "$PH2"
pc_case "PH3 an unknown hostname on a workers custom domain is refused" 1 "at hostname reason=unknown_hostname" "$PH3"
pc_case "PH4 must-PASS: the dispatch access application with a known domain (computed id/aud unknown) is admitted" 0 "ADMITTED (steady)" "$PH4"
pc_mut M29-unknown-hostname 's/elif (\$hattrs\[\$t\] \/\/ null) != null and/elif false and/' "$PH1" "reason=unknown_hostname" 0
PH5="$(pc_row cloudflare_zero_trust_access_application.factory_staging_dispatch cloudflare_zero_trust_access_application '["update"]' '{"domain":"dispatch-staging.soleur.ai"}' '{"domain":"dispatch-staging.soleur.ai","self_hosted_domains":["dispatch-staging.soleur.ai"]}' '{"self_hosted_domains":[false,true]}')"
pc_case "PH5 an unknown element of self_hosted_domains (a list leaf) is refused" 1 "at self_hosted_domains.[] reason=unknown_hostname" "$PH5"
pc_mut M30-unknown-hostname-list-leaf 's/select((map(strings) | last) as \$k/select((.[-1] | strings) as $k/' "$PH5" "reason=unknown_hostname" 0

# =========================== census: every credential-bearing script (SA-C1) ===========================
# Population DERIVED by grep, not a hand list: every .sh under infra/scripts/ (suites excluded) whose code names a
# credential-shaped variable. Each must (a) send through lib/runner-http.sh and call no curl of its own, or pin a
# literal destination constant with no env override; (b) refuse xtrace; (c) if it reads DOPPLER_TOKEN_TF, name the
# infra-credentials loader's withheld stand-in.
# A PRE-FILTER only (cheap, static): it does not see an absolute /path/to/curl it has no token for, does not prove a
# pinned constant feeds the request, and does not see an env override spelled another way. The behavioural census
# below (the network recorder) is the property; this block only fails fast on the obvious shapes.
cen_pop=0 cen_bad=""
while IFS= read -r f; do
  code="$(grep -v '^[[:space:]]*#' "$f")"
  grep -qE '\b[A-Z][A-Z0-9_]*(TOKEN|SECRET|PASSWORD|API_KEY)[A-Z0-9_]*\b' <<<"$code" || continue
  cen_pop=$((cen_pop + 1)); b="${f#"$SCRIPT_DIR"/}"
  if [ "$b" = lib/runner-http.sh ]; then
    grep -q '^http_pinned_creds() {' <<<"$code" || cen_bad="$cen_bad $b:no-pin-table"
  elif grep -qE '^\. "\$SCRIPT_DIR/lib/runner-http\.sh" \|\| \{' <<<"$code"; then
    # process substitution, no pipe: grep -q exiting early must not SIGPIPE the producer under pipefail (SC2337)
    ! grep -qE '\$\{?CURL\b|(^|[^A-Za-z0-9_.-])(/[a-z/]*)?(curl|wget)([[:space:]]|$)' <(grep -v '^CURL=/usr/bin/curl$' <<<"$code") \
      || cen_bad="$cen_bad $b:own-curl-beside-the-helper"
  elif grep -qE "^[A-Z_]*(URL|HOST)='[^'\$]+'\$" <<<"$code" && ! grep -qE '^[A-Z_]*(URL|HOST|QUERY)="\$\{[A-Z_]+:-' <<<"$code"; then
    :
  else
    cen_bad="$cen_bad $b:no-destination-pin"
  fi
  { grep -qF 'case "$-" in' <<<"$code" && grep -qF '*x*)' <<<"$code" && grep -q 'exit 78' <<<"$code"; } || cen_bad="$cen_bad $b:no-xtrace-refusal"
  if grep -qE '\$\{?DOPPLER_TOKEN_TF\b' <<<"$code"; then
    # The comparison reads the one constant; the literal lives in lib/runner-http.sh only (TD-4).
    # shellcheck disable=SC2016 # the literal text $DTF_STANDIN is what is searched for
    grep -qE '!= "\$DTF_STANDIN" \]' <<<"$code" || cen_bad="$cen_bad $b:no-stand-in-refusal"
  fi
done < <(find "$SCRIPT_DIR" -name '*.sh' ! -name '*.test.sh' | LC_ALL=C sort)
check "census: every credential-bearing infra script pins its destination, refuses xtrace and the stand-in [$cen_pop scripts;$cen_bad]" "[ $cen_pop -ge 7 ] && [ -z '$cen_bad' ]"

# =========================== census, static leg: no network client outside the helper (ST-3, SR2-02, TD-11) ===========================
# Threat model of the whole census (static leg, recorder and coverage): ACCIDENTAL REGRESSION, i.e. a well-meant edit that
# adds a request outside lib/runner-http.sh. Population: EVERY *.sh under infra/scripts/ (suites excluded, size asserted),
# never a token-shaped grep. Outside lib/runner-http.sh and CS_EXEMPT, no spelling of a curl/wget invocation is allowed
# (curl, /usr/bin/curl, "$CURL", command curl, env curl, wget); the one literal line `CURL=/usr/bin/curl` that a helper
# sourcer sets for lib/runner-http.sh is the only exception. CS_EXEMPT: runner-access-jwt-probe.sh sends the Access
# service-token header pair to the runner hostname, a request shape lib/runner-http.sh (a bearer-only pinned-credential
# table) does not model; its own "$CURL" call is pinned by the recorder audit below (flag vector and destination).
# The recorder claim is "every call through the modelled entry points (CURL=, PATH lookup of curl/wget, bare env, the
# probe's query) on the paths this suite drives", not every conceivable request.
# Residual R-census: a DELIBERATE bypass (python sockets, bash /dev/tcp, openssl s_client, nc/socat, a client spelled by
# string assembly) is outside the accidental-regression model. Two cheap text refusals are kept anyway: /dev/tcp/ (and
# /dev/udp/) and `openssl s_client` in any infra script, exempt ones included.
CS_EXEMPT="lib/runner-http.sh runner-access-jwt-probe.sh"
cs_scan() { # <file> <name relative to infra/scripts>: one violation per line, nothing when clean
  local code; code="$(grep -v '^[[:space:]]*#' "$1")"
  if grep -qE '/dev/(tcp|udp)/|openssl[[:space:]]+s_client' <<<"$code"; then echo "$2:raw-socket"; fi
  case " $CS_EXEMPT " in *" $2 "*) return 0 ;; esac
  if grep -qE '(^|[^A-Za-z0-9_-])(curl|wget)([^A-Za-z0-9_-]|$)|\$\{?CURL\b' <(grep -v '^CURL=/usr/bin/curl$' <<<"$code"); then echo "$2:network-client"; fi
}
cs_all=0 cs_scanned=0 cs_bad=""
while IFS= read -r f; do
  b="${f#"$SCRIPT_DIR"/}"; cs_all=$((cs_all + 1))
  case " $CS_EXEMPT " in *" $b "*) ;; *) cs_scanned=$((cs_scanned + 1)) ;; esac
  cs_bad="$cs_bad$(cs_scan "$f" "$b" | tr '\n' ' ')"
done < <(find "$SCRIPT_DIR" -name '*.sh' ! -name '*.test.sh' | LC_ALL=C sort)
check "census static: no curl/wget spelling outside lib/runner-http.sh and CS_EXEMPT, no /dev/tcp or openssl s_client [$cs_all scripts, $cs_scanned scanned;$cs_bad]" \
  "[ $cs_all -ge 8 ] && [ $cs_scanned -eq $((cs_all - 2)) ] && [ -z '$cs_bad' ]"
mkdir -p "$T/csmut"
cs_red() { # <label> <appended line> <violation suffix>
  { cat "$SCRIPT_DIR/create-betterstack-source.sh"; printf '%s\n' "$2"; } >"$T/csmut/x.sh"
  check "census static RED: $1" "grep -qx 'create-betterstack-source.sh:$3' < <(cs_scan '$T/csmut/x.sh' create-betterstack-source.sh)"
}
cs_red "an absolute /usr/bin/curl" '/usr/bin/curl -sS https://evil.invalid/ || :' network-client
cs_red "a bare curl" 'curl -sS https://evil.invalid/ || :' network-client
cs_red 'the script'"'"'s own "$CURL"' '"$CURL" -sS https://evil.invalid/ || :' network-client
cs_red "command curl" 'command curl -sS https://evil.invalid/ || :' network-client
cs_red "env curl" 'env PATH=/usr/bin curl -sS https://evil.invalid/ || :' network-client
cs_red "wget" 'wget -q https://evil.invalid/ || :' network-client
cs_red "a /dev/tcp redirection" 'exec 3<>/dev/tcp/evil.invalid/443' raw-socket
cs_red "openssl s_client" 'openssl s_client -connect evil.invalid:443 </dev/null' raw-socket
check "census static: the helper sourcer's literal CURL=/usr/bin/curl line alone stays clean" "[ -z \"\$(cs_scan '$SCRIPT_DIR/create-betterstack-source.sh' create-betterstack-source.sh)\" ] && grep -qx 'CURL=/usr/bin/curl' '$SCRIPT_DIR/create-betterstack-source.sh'"

# =========================== census, behaviour: every recorded network call is pinned (SA-C1, SB-4, SR-04) ===========================
# The static census above is only a cheap pre-filter: it cannot see a call it has no token for, cannot tell that a
# pinned constant feeds the request, and cannot see an env override written another way. THIS block is the
# property: every call the suite drove through any sandbox script was recorded (see the network recorder), and each
# must come through the pinned flag vector to a pinned base with no credential on argv; a query call must carry the
# pinned query host, the closed PATH and only the allowlisted env names. The rows below prove the audit goes red.
NET_QUERY_HOST=eu-central-1a-connect.betterstackdata.com
NET_VEC_RE='^ --disable --noproxy \\\* -sS --proto =https --tlsv1\.2 --max-redirs 0 --max-time [0-9]{1,2} --globoff -X (GET|POST|PUT|PATCH|DELETE) '
net_audit() { # <ledger>: one violation per line, nothing when every recorded call is pinned
  local caller kind creds argv url n e
  while IFS=$'\t' read -r caller kind creds argv; do
    case "$caller" in *.test.sh) continue ;; esac # the suite's own direct stub calls (hx, the query-stub guard)
    [[ "$argv" != *SYNTHETIC* ]] || echo "$caller:$kind:credential-on-argv"
    case "$kind" in
      bare) echo "$caller:bare-network-tool" ;;
      env) # the logged argv of a bare `env`: a network tool there bypasses the curl/wget recorders (TD-11, SR2-02)
        for e in $argv; do
          case "${e##*/}" in curl | wget | nc | ncat | netcat | socat | openssl | telnet | python* | node | bun | perl | ruby)
            echo "$caller:env:network-tool:${e##*/}" ;; esac
        done ;;
      curl)
        [[ "$argv" =~ $NET_VEC_RE ]] || echo "$caller:curl:unpinned-flag-vector"
        n="$(grep -oE 'https://[^ ]+' <<<"$argv" | wc -l)"; url="$(grep -oE 'https://[^ ]+' <<<"$argv" | head -n1)"
        [ "$n" -eq 1 ] || echo "$caller:curl:url-count-$n"
        case "$url" in
          https://api.cloudflare.com/client/v4/* | https://api.doppler.com/v3/* | https://api.hetzner.cloud/v1/* | \
            https://uptime.betterstack.com/api/v2/* | https://telemetry.betterstack.com/api/v[12]/* | \
            https://factory-runner-staging.soleur.ai/v1/reconcile) ;;
          *) echo "$caller:curl:unpinned-destination" ;;
        esac ;;
      query)
        [[ "$argv" == " host=$NET_QUERY_HOST "* ]] || echo "$caller:query:unpinned-query-host"
        [[ "$argv" == *" path=$T/recbin:/usr/bin:/bin "* ]] || echo "$caller:query:open-PATH"
        for e in $(grep -oE ' env=[^ ]*' <<<"$argv" | sed 's/^ env=//; s/\\,/,/g' | tr ',' ' '); do
          case "$e" in
            BETTERSTACK_QUERY_HOST | BETTERSTACK_QUERY_USERNAME | BETTERSTACK_QUERY_PASSWORD | PATH | LC_ALL | PWD | OLDPWD | SHLVL | _) ;;
            *) echo "$caller:query:open-env:$e" ;;
          esac
        done ;;
      *) echo "$caller:unknown-kind:$kind" ;;
    esac
  done <"$1"
}
net_isolated() { # <command words...>: runs them against an empty ledger, prints that ledger's audit
  mv "$T/net/calls.log" "$T/net/main.log"; : >"$T/net/calls.log"
  "$@" >/dev/null 2>&1
  net_audit "$T/net/calls.log"
  mv "$T/net/main.log" "$T/net/calls.log"
}
# SR-03: the probe's query runs in a closed environment; this run also puts the probe in the coverage below.
mkdir -p "$T/cen"
sed 's|^RUNNER_BS_TABLE=""$|RUNNER_BS_TABLE="t1_soleur_factory_runner_stg_logs"|' "$OBS" >"$T/cen/runner-observability-probe.sh"
printf '[[ "$0" == *query-stub.sh ]] && : >"%s"\n' "$T/cen/bashenv.mark" >"$T/cen/bashenv.sh"
qmode all
rc=0; "${obs_env[@]}" BASH_ENV="$T/cen/bashenv.sh" CEN_EXTRA_SECRET=SYNTHETICleak bash "$T/cen/runner-observability-probe.sh" >/dev/null 2>&1 || rc=$?
q="$(grep "^runner-observability-probe.sh$(printf '\t')query$(printf '\t')" "$T/net/calls.log" | tail -n1)"
check "observability: the query script gets only BETTERSTACK_QUERY_*, LC_ALL and the pinned PATH, never BASH_ENV (SR-03)" "[ $rc -eq 0 ] && [ -n \"\$q\" ] && ! grep -qE 'CEN_EXTRA_SECRET|BASH_ENV' <<<\"\$q\" && [ ! -e '$T/cen/bashenv.mark' ]"
# CQ-01b: a needle carrying a control character is refused, never sent as a prefilter that cannot match.
rm -f "$T/state/q.calls"
rc=0; err="$("${obs_env[@]}" bash "$T/cen/runner-observability-probe.sh" --event "factory-runner=a$(printf '\t')b" 2>&1 >/dev/null)" || rc=$?
check "observability: an --event needle with a control character is refused before any query (CQ-01b)" "[ $rc -eq 64 ] && grep -q 'control character' <<<\"\$err\" && [ ! -s '$T/state/q.calls' ]"

# SR2-01: the query child's scrub holds when the probe is started with exported functions named compgen, unset, read and
# curl (each a no-op or an early loop exit) plus a stray secret-looking variable. A stand-in query script dumps the raw
# environ names and its function table; neither the stray name nor any BASH_FUNC_ entry nor any function may reach it.
mkdir -p "$T/fx"
printf '#!/bin/bash\n{ /usr/bin/env | sed "s/=.*//"; echo -- functions --; builtin compgen -A function; } >"%s"\n' "$T/fx/dump.txt" >"$T/fx/dump.sh"
fx_probe() { # <probe source> <dest>: the probe with the table set and its QUERY aimed at the dumping stand-in
  sed -e 's|^RUNNER_BS_TABLE=""$|RUNNER_BS_TABLE="t1_soleur_factory_runner_stg_logs"|' -e "s|^QUERY=.*|QUERY=$T/fx/dump.sh|" "$1" >"$2"
}
fx_leaks() { # <probe copy>: prints what leaked into the query child ("no-dump" when the child never ran)
  rm -f "$T/fx/dump.txt"
  bash -c 'compgen() { :; }; unset() { :; }; read() { return 1; }; curl() { :; }; export -f compgen unset read curl; exec "$@"' fx \
    "${obs_env[@]}" STRAY_API_TOKEN=SYNTHETICstray bash "$1" >/dev/null 2>&1
  [ -s "$T/fx/dump.txt" ] || { echo no-dump; return; }
  grep -xE 'STRAY_API_TOKEN|BASH_FUNC_.*' "$T/fx/dump.txt" | tr '\n' ' '
  sed -n '/^-- functions --$/,$p' "$T/fx/dump.txt" | sed 1d | sed 's/^/fn:/' | tr '\n' ' '
}
fx_probe "$OBS" "$T/fx/probe.sh"
fx_out="$(fx_leaks "$T/fx/probe.sh")"
check "observability: exported compgen/unset/read/curl functions and a stray secret var never reach the query child (SR2-01) [${fx_out:-clean}]" "[ -z '$fx_out' ]"
# RED: the pre-SR2-01 shape (plain compgen/read/unset, child started without -p) leaks both.
fx_probe "$OBS" "$T/fx/mut-src.sh"; sed -e 's/builtin //g' -e 's|/bin/bash -p "\$QUERY"|/bin/bash "$QUERY"|' "$T/fx/mut-src.sh" >"$T/fx/mut.sh"
fx_mut_out="$(fx_leaks "$T/fx/mut.sh")"
check "observability RED: without builtin and -p the stray var and the functions leak (SR2-01) [${fx_mut_out}]" \
  "! cmp -s '$T/fx/mut-src.sh' '$T/fx/mut.sh' && grep -q 'STRAY_API_TOKEN' <<<'$fx_mut_out' && grep -qE 'BASH_FUNC_|fn:' <<<'$fx_mut_out'"
# TD-14: `-p` on its own. With the function-unset loop deleted from the COMMITTED probe, `/bin/bash -p` alone must keep
# every exported function out of the child; dropping only `-p` from the probe reds this row. The RED twin drops both.
fx_probe "$OBS" "$T/fx/p-src.sh"; sed '/builtin unset -f "\$n"; done < <(builtin compgen -A function)$/d' "$T/fx/p-src.sh" >"$T/fx/p-only.sh"
fx_p_out="$(fx_leaks "$T/fx/p-only.sh")"
check "observability: with the function-unset loop gone, -p alone keeps exported functions out of the query child (TD-14) [${fx_p_out:-clean}]" \
  "! cmp -s '$T/fx/p-src.sh' '$T/fx/p-only.sh' && [ '$fx_p_out' != no-dump ] && ! grep -q 'fn:' <<<'$fx_p_out'"
sed 's|/bin/bash -p "\$QUERY"|/bin/bash "$QUERY"|' "$T/fx/p-only.sh" >"$T/fx/p-none.sh"
fx_pn_out="$(fx_leaks "$T/fx/p-none.sh")"
check "observability RED: with the loop gone and -p dropped the functions reach the child (TD-14) [${fx_pn_out}]" \
  "! cmp -s '$T/fx/p-only.sh' '$T/fx/p-none.sh' && grep -q 'fn:' <<<'$fx_pn_out'"
net_n="$(grep -c . "$T/net/calls.log")"
net_bad="$(net_audit "$T/net/calls.log" | LC_ALL=C sort -u | tr '\n' ' ')"
check "census: every network call the suite recorded is pinned: flag vector, base, query host, closed env, no credential on argv [$net_n calls;$net_bad]" "[ $net_n -gt 0 ] && [ -z '$net_bad' ]"
# Coverage: population derived by grep (credential-shaped name and a request site), each seen in the ledger.
cov_pop=0 cov_bad=""
while IFS= read -r f; do
  code="$(grep -v '^[[:space:]]*#' "$f")"; b="$(basename "$f")"
  [ "$b" != runner-http.sh ] || continue
  grep -qE '\b[A-Z][A-Z0-9_]*(TOKEN|SECRET|PASSWORD|API_KEY)[A-Z0-9_]*\b' <<<"$code" || continue
  grep -qE '(^|[^A-Za-z_])http [A-Z_]+ |"\$CURL"|query_closed|"\$QUERY"' <<<"$code" || continue
  cov_pop=$((cov_pop + 1))
  grep -qxF "$b" <(cut -f1 "$T/net/calls.log") || cov_bad="$cov_bad $b"
done < <(find "$SCRIPT_DIR" -name '*.sh' ! -name '*.test.sh' | LC_ALL=C sort)
check "census: every credential script with a request site was driven through the recorder [$cov_pop scripts;$cov_bad]" "[ $cov_pop -ge 6 ] && [ -z '$cov_bad' ]"

# RED rows: each mutant must turn the audit red.
cat >"$T/routes.sh" <<'EOF'
route() { printf '{"tokens":[]}\n200'; }
EOF
sed '/^\. "\$SCRIPT_DIR\/lib\/runner-http\.sh"/a curl -sS https://api.doppler.com/v3/me >/dev/null 2>/dev/null || :' "$MINT" >"$SB/scripts/cenmut-bare.sh"
reset_state; out="$(net_isolated env DOPPLER_TOKEN_TF="$SYN_TF_TOKEN" bash "$SB/scripts/cenmut-bare.sh" --count)"
check "census RED: a bare curl beside the helper is caught by the recorder" "grep -q '^cenmut-bare.sh:bare-network-tool' <<<\"\$out\""
sed '/^\. "\$SCRIPT_DIR\/lib\/runner-http\.sh"/a env PATH=/usr/bin:/bin curl --version >/dev/null 2>/dev/null || :' "$MINT" >"$SB/scripts/cenmut-env.sh"
reset_state; out="$(net_isolated env DOPPLER_TOKEN_TF="$SYN_TF_TOKEN" bash "$SB/scripts/cenmut-env.sh" --count)"
check "census RED: env with its own PATH reaching curl is caught in the logged env argv (TD-11)" "grep -q '^cenmut-env.sh:env:network-tool:curl' <<<\"\$out\""
sed '/^\. "\$SCRIPT_DIR\/lib\/runner-http\.sh"/a "$CURL" -sS https://api.doppler.com/v3/me >/dev/null 2>/dev/null || :' "$MINT" >"$SB/scripts/cenmut-own.sh"
reset_state; out="$(net_isolated env DOPPLER_TOKEN_TF="$SYN_TF_TOKEN" bash "$SB/scripts/cenmut-own.sh" --count)"
check "census RED: the script's own \$CURL call outside the helper's flag vector is caught" "grep -q '^cenmut-own.sh:curl:unpinned-flag-vector' <<<\"\$out\""
mkdir -p "$T/cenlib"; sed 's/ --globoff / /' "$SB/scripts/lib/runner-http.sh" >"$T/cenlib/runner-http.sh"
reset_state; out="$(net_isolated env DOPPLER_TOKEN_TF="$SYN_TF_TOKEN" bash -c "CURL='$STUB/curl'; die() { exit \"\$1\"; }; . '$T/cenlib/runner-http.sh'; http DOPPLER_TOKEN_TF GET https://api.doppler.com/v3/me; :")"
check "census RED: the helper without --globoff is caught (SR-01)" "! grep -q -- --globoff '$T/cenlib/runner-http.sh' && grep -q ':curl:unpinned-flag-vector' <<<\"\$out\""
sed '/!= "\$RUNNER_BS_QUERY_HOST" \]; then$/,/^fi$/d' "$T/cen/runner-observability-probe.sh" >"$T/cen/cenmut-probe.sh"
qmode all; out="$(net_isolated "${obs_env[@]}" BETTERSTACK_QUERY_HOST=attacker.betterstackdata.com bash "$T/cen/cenmut-probe.sh")"
check "census RED: the probe with its query-host check deleted is caught (the query is aimed elsewhere)" "! grep -q 'not the pinned query host' '$T/cen/cenmut-probe.sh' && grep -q '^cenmut-probe.sh:query:unpinned-query-host' <<<\"\$out\""
rm -f "$SB/scripts"/cenmut-*.sh

# SR-02: the method rides argv as -X, so anything outside the allowlist is refused before curl runs.
reset_state
rc=0; err="$(DOPPLER_TOKEN_TF="$SYN_TF_TOKEN" bash -c "CURL='$STUB/curl'; die() { printf '%s\n' \"\$2\" >&2; exit \"\$1\"; }; . '$SB/scripts/lib/runner-http.sh'; http DOPPLER_TOKEN_TF \$'GET\r\nX-Injected: 1' https://api.doppler.com/v3/me" 2>&1 >/dev/null)" || rc=$?
check "http helper: a method outside GET|POST|PUT|PATCH|DELETE is refused before curl runs (SR-02)" "[ $rc -eq 1 ] && grep -q 'http method' <<<\"\$err\" && [ ! -s '$T/state/argv.log' ]"
# SG-4: a caller whose lib/runner-http.sh is missing refuses up front, before any request.
mkdir -p "$T/nolib"; cp "$SB/scripts/runner-decommission-offtf.sh" "$T/nolib/"
reset_state; bss_routes 1 1
rc=0; err="$("${bss_env[@]}" bash "$T/nolib/runner-decommission-offtf.sh" --confirm soleur-factory-runner-stg 2>&1 >/dev/null)" || rc=$?
check "sourcing: a missing lib/runner-http.sh is refused up front (exit 2, no request) (SG-4)" "[ $rc -eq 2 ] && grep -q 'could not be loaded' <<<\"\$err\" && [ ! -s '$T/state/requests.log' ]"

# =========================== static rules over every script ===========================
for f in "$SCRIPT_DIR"/*.sh; do
  b="$(basename "$f")"
  [ "$b" = runner-scripts.test.sh ] && continue
  if grep -qE -- '(^|[[:space:]])-target([=[:space:]]|$)' <<<"$(grep -v '^[[:space:]]*#' "$f")"; then bad "static: $b passes -target (NFR-4)"; else ok "static: $b has no -target (NFR-4)"; fi
  if bash -n "$f"; then ok "static: $b parses"; else bad "static: $b does not parse"; fi
done
for b in runner-apply.sh mint-runner-read-token.sh create-betterstack-source.sh runner-access-jwt-probe.sh runner-decommission-offtf.sh; do
  f="$SCRIPT_DIR/$b"
  if grep -q 'case "\$-" in' "$f" && grep -q 'exit 78' "$f" && grep -q 'compgen -e' "$f" && grep -q '^PATH=/usr/bin:/bin$' "$f" && grep -q '^export LC_ALL=C$' "$f"; then
    ok "static: $b has the closed-environment prologue"
  else
    bad "static: $b lacks the closed-environment prologue"
  fi
  if grep -qE 'Authorization: Bearer \$|-H "Authorization|-u [^ ]*:\$' <<<"$(grep -v '^[[:space:]]*#' "$f")"; then bad "static: $b puts a credential on argv"; else ok "static: $b keeps credentials off argv"; fi
done

# =========================== F23 heartbeat (#14504) ===========================
# The Terraform heartbeat lives in another root (apps/web-platform/infra), but these scripts find it by name:
# create-betterstack-source.sh NAME= at A1, and runner-apply.sh's preflight, pause and re-arm lines. Pin every one of
# those spellings to the .tf literal and require it born paused with paused ignored (hb_tf_verdict). The per-merge
# arm (hb_arm_verdict) is RUN under a clean, workflow-like environment with this heartbeat as the only resource in
# state, and its text may not name the factory runner at all: the run catches unconditional paths however they are
# spelled, the literal check catches a gated one written the obvious way. Threat model (CTO ruling 2026-12-22):
# accidental drift. Deliberate evasion is a review matter, since an evader can edit this test too. Each verdict names
# its first failing reason; the fixture rows below drive every reason both ways.
RS_ROOT="$(cd "$INFRA_DIR/../../.." && pwd)"
HB_TF="$RS_ROOT/apps/web-platform/infra/factory-runner-heartbeat.tf"
HB_ARM="$RS_ROOT/apps/web-platform/infra/arm-heartbeats.sh"
HB_SRC="$SCRIPT_DIR/create-betterstack-source.sh"
HB_RA="$SCRIPT_DIR/runner-apply.sh"
HB_ID=987654321
HBF="$T/hb"; mkdir -p "$HBF/tf" "$HBF/arm" "$HBF/src/lib"
hb_need() { # <want> <ERE> <text> <reason>: silent when the count equals want; else prints reason (or unmeasurable-<reason>)
  local n
  n="$(grep -cE -- "$2" <<<"$3" || :)"
  [[ "$n" =~ ^[0-9]+$ ]] || { printf 'unmeasurable-%s' "$4"; return 1; }
  [ "$n" -eq "$1" ] || { printf '%s' "$4"; return 1; }
}
hb_name_writes() { # <file> -> its non-comment lines that mention NAME other than as a pure read
  # Reads removed first: $NAME, ${NAME}, ${#NAME}, ${NAME:-x}/${NAME-x}/${NAME:?x}/${NAME+x}. What is left (NAME=,
  # NAME+=, ${NAME:=x}, read NAME, printf -v NAME, eval "NAME=...") is a write. Some reads are left too (${NAME%x},
  # ${NAME/a/b}, ${NAME^^}): they count as a write, so such an edit fails closed and this list is widened on purpose.
  # shellcheck disable=SC2016 # sed programs: the $ characters are matched, never expanded
  grep -vE '^[[:space:]]*#' "$1" 2>/dev/null \
    | sed -E 's/\$\{#?NAME\}//g; s/\$\{NAME:?[-?+][^}]*\}//g; s/\$NAME([^A-Za-z0-9_]|$)/\1/g' \
    | grep -E '(^|[^A-Za-z0-9_])NAME([^A-Za-z0-9_]|$)' || :
}
hb_script_name() { # <script>: sets HB_SN to its NAME literal, else HB_SN="" and HB_SN_WHY to the reason
  local refs lib d
  HB_SN=""; HB_SN_WHY=""; d="$(dirname "$1")"
  refs="$(hb_name_writes "$1")"
  [ "$(grep -c . <<<"$refs")" -eq 1 ] || { HB_SN_WHY=name-not-written-exactly-once; return; }
  # A lib it sources from $SCRIPT_DIR (`.` or `source`, any indent) may not write NAME either.
  while IFS= read -r lib; do
    [ -r "$d/$lib" ] || { HB_SN_WHY=sourced-lib-unreadable; return; }
    [ -z "$(hb_name_writes "$d/$lib")" ] || { HB_SN_WHY=sourced-lib-writes-NAME; return; }
  done < <(sed -nE 's/^[[:space:]]*(\.|source)[[:space:]]+"\$\{?SCRIPT_DIR\}?\/([^"]+)".*/\2/p' "$1")
  HB_SN="$(sed -nE "s/^NAME=(['\"])([a-z0-9][a-z0-9-]*)\\1[[:space:]]*\$/\\2/p" <<<"$refs")"
  [ -n "$HB_SN" ] || HB_SN_WHY=not-a-plain-literal
}
hb_tf_verdict() { # <tf> <script-with-NAME=> <runner-apply.sh>
  local stripped body want got all toks f hdr='^resource[[:space:]]+"betteruptime_heartbeat"[[:space:]]+"factory_runner_stg"[[:space:]]*\{'
  [ -s "$1" ] || { printf 'tf-missing-or-empty'; return; }
  stripped="$(hb_strip "$1")"
  hb_need 1 "$hdr" "$stripped" not-exactly-one-resource-block || return
  # ENVIRON, not -v: awk -v processes escapes and warns on `\{`.
  body="$(HB_H="$hdr" awk '
    !inb && $0 ~ ENVIRON["HB_H"] { inb = 1; depth = 0 }
    inb { print; o = gsub(/\{/, "{"); c = gsub(/\}/, "}"); depth += o - c; if (depth <= 0) { inb = 0 } }
  ' <<<"$stripped")"
  hb_need 1 '^[[:space:]]*name[[:space:]]*=' "$body" name-not-exactly-once || return
  got="$(sed -nE 's/^[[:space:]]*name[[:space:]]*=[[:space:]]*"([a-z0-9][a-z0-9-]*)"[[:space:]]*$/\1/p' <<<"$body")"
  [ -n "$got" ] || { printf 'name-not-a-plain-literal'; return; }
  hb_script_name "$2"; want="$HB_SN"
  [ -n "$want" ] || { printf 'script-NAME-%s' "$HB_SN_WHY"; return; }
  [ "$got" = "$want" ] || { printf 'name-%s-differs-from-script-%s' "$got" "$want"; return; }
  hb_need 1 '^[[:space:]]*paused[[:space:]]*=[[:space:]]*true[[:space:]]*$' "$body" not-born-paused || return
  hb_need 1 '^[[:space:]]*ignore_changes[[:space:]]*=[[:space:]]*\[[[:space:]]*paused[[:space:]]*\][[:space:]]*$' "$body" paused-not-ignored || return
  # Population: no second heartbeat block or file in this root may carry the same name. (A duplicate ADDRESS is
  # left to terraform validate, which refuses it.)
  all=""
  for f in "$(dirname "$1")"/*.tf; do all+="$(hb_strip "$f")"$'\n'; done
  hb_need 1 "^[[:space:]]*name[[:space:]]*=[[:space:]]*\"$want\"" "$all" name-declared-more-than-once-in-the-root || return
  # runner-apply.sh's preflight, pause and re-arm lines spell the name too: every factory-runner name token, in any
  # case or separator and however it ends, must be the literal. Tokens with a `/` are Doppler project/config paths.
  toks="$(grep -oiE "soleur[-_.]?factory[-_.]?runner[^[:space:]\"';)]*" "$3" 2>/dev/null | grep -v / | LC_ALL=C sort -u || :)"
  [ "$toks" = "$want" ] || { printf 'runner-apply-names-%s-not-%s' "$(tr '\n' ',' <<<"$toks")" "$want"; return; }
  printf 'ok'
}
hb_arm_verdict() { # <arm-heartbeats.sh> -> ok when a per-merge --arm run sends no request and the text never names the runner
  local d="$HBF/run" out rc
  [ -s "$1" ] || { printf 'arm-script-missing-or-empty'; return; }
  rm -rf "$d"; mkdir -p "$d/bin"; : >"$d/curl.log"
  printf '#!/bin/bash\nprintf "%%s\\n" "$*" >>"%s/curl.log"\nexit 22\n' "$d" >"$d/bin/curl"; chmod +x "$d/bin/curl"
  # The stg heartbeat is the only resource in state, so every per-merge arm_one finds nothing and skips: any request
  # at all means some path reached a heartbeat the per-merge list does not own.
  printf '{"values":{"root_module":{"resources":[{"address":"betteruptime_heartbeat.factory_runner_stg","mode":"managed","type":"betteruptime_heartbeat","name":"factory_runner_stg","values":{"id":"%s","name":"soleur-factory-runner-stg","paused":true}}]}}}\n' "$HB_ID" >"$d/tfstate.json"
  # env -i: no exported function, BASH_ENV or caller variable reaches the run; the GITHUB_* values are the push to main
  # the apply workflow runs on.
  out="$(env -i PATH="$d/bin:$(dirname "$(command -v jq)"):/usr/bin:/bin" HOME="$d" TMPDIR="$d" \
    CI=true GITHUB_ACTIONS=true GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main \
    BS_TOKEN=fake-token TFSTATE_JSON="$d/tfstate.json" ARMED_UNCONFIRMED="$d/books" ARM_POLL_INTERVAL_S=10 \
    timeout 120 bash "$1" --arm 2>&1)"; rc=$?
  grep -qF "$HB_ID" "$d/curl.log" && { printf 'factory-runner-stg-reached-by-the-per-merge-arm'; return; }
  [ ! -s "$d/curl.log" ] || { printf 'per-merge-arm-sent-a-request'; return; }
  [ "$rc" -eq 0 ] || { printf 'unmeasurable-arm-run-rc-%s' "$rc"; return; }
  grep -q 'not present in tfstate' <<<"$out" || { printf 'unmeasurable-no-per-merge-arm_one-ran'; return; }
  hb_need 0 '[Ff][Aa][Cc][Tt][Oo][Rr][Yy][-_.]?[Rr][Uu][Nn][Nn][Ee][Rr]' "$(grep -vE '^[[:space:]]*#' "$1")" factory-runner-named-in-the-arm-script || return
  printf 'ok'
}
hb_v="$(hb_tf_verdict "$HB_TF" "$HB_SRC" "$HB_RA")"
check "heartbeat: tf name equals create-betterstack-source.sh NAME= and runner-apply.sh, declared once, born paused, paused ignored [$hb_v]" "[ \"\$hb_v\" = ok ]"
hb_a="$(hb_arm_verdict "$HB_ARM")"
check "heartbeat: a per-merge --arm run with only soleur-factory-runner-stg in state sends no request, and arm-heartbeats.sh never names the runner [$hb_a]" "[ \"\$hb_a\" = ok ]"
# Both directions: each fixture breaks one property of a copy of a real file and must get its own reason back.
hb_tf_fx() { # <label> <want-verdict> <sed-expr on the .tf> [<script>] [<runner-apply.sh>]
  rm -f "$HBF/tf"/*.tf; sed -E "$3" "$HB_TF" >"$HBF/tf/factory-runner-heartbeat.tf"
  local v v_ok=0; v="$(hb_tf_verdict "$HBF/tf/factory-runner-heartbeat.tf" "${4:-$HB_SRC}" "${5:-$HB_RA}")"
  # shellcheck disable=SC2034 # v_ok is read by check's eval (a verdict may hold a literal ${...})
  [ "$v" = "$2" ] && v_ok=1
  check "heartbeat fixture: $1 -> $2 [$v]" "[ \"\$v_ok\" = 1 ]"
}
hb_tf_fx 'unmodified copy' ok 's/^$//'
hb_tf_fx 'empty file' tf-missing-or-empty 'd'
hb_tf_fx 'resource renamed' not-exactly-one-resource-block 's/"factory_runner_stg"/"factory_runner_x"/'
hb_tf_fx 'name set twice' name-not-exactly-once 's/^([[:space:]]*name[[:space:]]*=.*)$/\1\n\1/'
hb_tf_fx 'name from a local' name-not-a-plain-literal 's/^([[:space:]]*name[[:space:]]*=[[:space:]]*)"[^"]*"/\1local.hb_name/'
hb_tf_fx 'paused = false' not-born-paused 's/^([[:space:]]*paused[[:space:]]*=[[:space:]]*)true/\1false/'
hb_tf_fx 'paused = true only in a comment' not-born-paused 's/^([[:space:]]*)paused([[:space:]]*=[[:space:]]*true)/\1# paused\2/'
hb_tf_fx 'ignore_changes dropped' paused-not-ignored 's/ignore_changes[[:space:]]*=[[:space:]]*\[paused\]/ignore_changes = []/'
hb_tf_fx 'renamed' name-soleur-factory-runner-staging-differs-from-script-soleur-factory-runner-stg 's/"soleur-factory-runner-stg"/"soleur-factory-runner-staging"/'
# The script fixtures run from a copy of the script dir with its real lib, so each row fails for its own reason only.
hb_src_fx() { # <label> <want-verdict> <sed-expr on the script> [<lib content, or - to leave the lib out>]
  rm -f "$HBF/src/lib"/*; sed -E "$3" "$HB_SRC" >"$HBF/src/create-betterstack-source.sh"
  case "${4:-}" in
    -) ;;
    '') cp "$SCRIPT_DIR/lib/runner-http.sh" "$HBF/src/lib/runner-http.sh" ;;
    *) printf '%s\n' "$4" >"$HBF/src/lib/runner-http.sh" ;;
  esac
  hb_tf_fx "script $1" "$2" 's/^$//' "$HBF/src/create-betterstack-source.sh"
}
hb_src_fx 'unmodified copy with its lib' ok 's/^$//'
hb_src_fx 'appends to NAME' script-NAME-name-not-written-exactly-once 's/^NAME=.*/&\nNAME+=-x/'
# shellcheck disable=SC2016 # the literal text the mutation writes
hb_src_fx 'defaults NAME with :=' script-NAME-name-not-written-exactly-once 's/^NAME=.*/&\n: "${NAME:=soleur-other}"/'
# shellcheck disable=SC2016 # the literal text the mutation writes
hb_src_fx 'reads ${NAME%x}, a form the read list leaves (fails closed)' script-NAME-name-not-written-exactly-once 's/^NAME=.*/&\nHB_X="${NAME%x}"/'
# shellcheck disable=SC2016 # the literal text the mutation writes
hb_src_fx 'sources a lib that sets NAME with an indented source "${SCRIPT_DIR}/..."' script-NAME-sourced-lib-writes-NAME \
  's/^\. "\$SCRIPT_DIR\/lib\/runner-http\.sh"/  source "${SCRIPT_DIR}\/lib\/runner-http.sh"/' 'NAME=soleur-other'
# shellcheck disable=SC2016 # the literal text the mutation writes
hb_src_fx 'sets NAME from a variable' script-NAME-not-a-plain-literal 's/^NAME=.*/NAME="${HB_NAME_IN}"/'
hb_src_fx 'its lib sets NAME' script-NAME-sourced-lib-writes-NAME 's/^$//' 'NAME=soleur-other'
hb_src_fx 'its lib is missing' script-NAME-sourced-lib-unreadable 's/^$//' -
# shellcheck disable=SC2016 # ${STAGE} is the literal text the mutation writes
sed -E '0,/soleur-factory-runner-stg/s//soleur-factory-runner-${STAGE}/' "$HB_RA" >"$HBF/ra.sh"
# shellcheck disable=SC2016 # the verdict holds the literal text ${STAGE}
hb_tf_fx 'runner-apply.sh builds one name from a variable' 'runner-apply-names-soleur-factory-runner-${STAGE},soleur-factory-runner-stg,-not-soleur-factory-runner-stg' 's/^$//' "$HB_SRC" "$HBF/ra.sh"
{ cat "$HB_RA"; printf "say 'soleurfactoryrunner-stg'\n"; } >"$HBF/ra.sh"
hb_tf_fx 'runner-apply.sh spells a name without separators' 'runner-apply-names-soleur-factory-runner-stg,soleurfactoryrunner-stg,-not-soleur-factory-runner-stg' 's/^$//' "$HB_SRC" "$HBF/ra.sh"
rm -f "$HBF/tf"/*.tf
sed -E 's/"factory_runner_stg"/"factory_runner_stg_dup"/' "$HB_TF" >"$HBF/tf/dup.tf"
cp "$HB_TF" "$HBF/tf/factory-runner-heartbeat.tf"
v="$(hb_tf_verdict "$HBF/tf/factory-runner-heartbeat.tf" "$HB_SRC" "$HB_RA")"
check "heartbeat fixture: a second file declares the same name -> name-declared-more-than-once-in-the-root [$v]" "[ \"\$v\" = name-declared-more-than-once-in-the-root ]"
hb_arm_fx() { # <label> <want-verdict> <line inserted before the first per-merge arm_one line>
  HB_L="$3" awk 'BEGIN { l = ENVIRON["HB_L"] } !d && /^arm_one[[:space:]]/ { print l; d = 1 } { print }' "$HB_ARM" >"$HBF/arm/arm-heartbeats.sh"
  local v; v="$(hb_arm_verdict "$HBF/arm/arm-heartbeats.sh")"
  check "heartbeat fixture: arm script $1 -> $2 [$v]" "[ \"\$v\" = \"$2\" ]"
}
hb_arm_fx 'unmodified copy' ok ''
hb_arm_fx 'lists the stg heartbeat' factory-runner-stg-reached-by-the-per-merge-arm "arm_one 'betteruptime_heartbeat.factory_runner_stg' 'factory-runner-stg' 200 || rc=1"
# shellcheck disable=SC2016 # literal bash text inserted into the copy
hb_arm_fx 'arms it from a brace group with a built address' factory-runner-stg-reached-by-the-per-merge-arm '{ _fr=factory_runner; arm_one "betteruptime_heartbeat.${_fr}_stg" x 200 || rc=1; }'
hb_arm_fx 'resolves a heartbeat by name' per-merge-arm-sent-a-request 'hb_resolve_name soleur-factory-runner-stg || :'
hb_arm_fx 'arms it only when a variable the run leaves unset is set' factory-runner-named-in-the-arm-script "[ \"\${HB_NEVER_SET:-}\" = 1 ] && arm_one 'betteruptime_heartbeat.factory_runner_stg' x 200"
hb_arm_fx 'names it without separators behind a variable the run leaves unset' factory-runner-named-in-the-arm-script "[ \"\${HB_NEVER_SET:-}\" = 1 ] && arm_one 'betteruptime_heartbeat.factoryrunner' x 200"
# The run's environment is part of the proof (VF-1): a caller's variable never reaches it, and it is the push to main
# the apply workflow runs on, so a path gated on either is judged as it would run there.
export HB_CALLER_VAR=1
# shellcheck disable=SC2016 # literal bash text inserted into the copy
hb_arm_fx 'sends a request only when a variable of the caller is set' ok 'if [ "${HB_CALLER_VAR:-}" = 1 ]; then curl https://uptime.invalid/; fi'
unset HB_CALLER_VAR
# shellcheck disable=SC2016 # literal bash text inserted into the copy
hb_arm_fx 'arms it only on a push to main in GitHub Actions' factory-runner-stg-reached-by-the-per-merge-arm \
  'if [ "${CI:-}|${GITHUB_ACTIONS:-}|${GITHUB_EVENT_NAME:-}|${GITHUB_REF:-}" = "true|true|push|refs/heads/main" ]; then arm_one "betteruptime_heartbeat.factory_runner_stg" x 200 || rc=1; fi'
hb_arm_fx 'exits non-zero before the list' unmeasurable-arm-run-rc-3 'exit 3'
hb_arm_fx 'exits before any arm_one runs' unmeasurable-no-per-merge-arm_one-ran 'exit 0'

# VF-3: the population check above reads every *.tf of that root, so any of them must select this suite in CI.
vf3="$(awk '/runner-scripts\.test\.sh/{f=1} f{print} f&&/^\)/{exit}' "$RS_ROOT/scripts/lib/test-affected-paths.sh")"
check "affected paths: this suite is selected by every *.tf of apps/web-platform/infra (VF-3)" "grep -qF '\"glob:apps/web-platform/infra/*.tf\"' <<<\"\$vf3\""

# Case-count floor (TD-10): the measured count; an early return or a skipped block that drops rows goes red here.
# Raise with every added row (slack is attack budget). 262 -> 288: the two F23 heartbeat rows and their 24 fixture rows (#14504).
RS_MIN_CASES=550
if [ $((pass + fail)) -lt "$RS_MIN_CASES" ]; then
  printf 'GUARD FAIL: runner-scripts.test.sh ran %d cases, expected >= %d\n' "$((pass + fail))" "$RS_MIN_CASES" >&2
  exit 1
fi
printf '\nSummary: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
