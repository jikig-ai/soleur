#!/usr/bin/env bash
# Suite for jump-flip-preflight.sh (#12867 J-b, Ruling B, plan U3/U4): the per-act Class R reads, the base-check window
# arithmetic, the derived F7 set, the line grammar and the fail-closed rule (a source that cannot be read is
# `unverified`, never `ok`). `gh`, Better Stack and the heartbeat reader are stubs; every run id, job id, sha, PR number,
# timestamp and log line below is synthesized. Only the F7 rows and the #14586 pin read the real .github/workflows (read-only, and the
# mutation rows run on a sandbox copy).
# shellcheck disable=SC2016,SC2319  # single-quoted jq programs and stub bodies are literal text; "$(cond; echo $?)" turns a condition into an rc argument
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"
SUT="$HERE/jump-flip-preflight.sh"
cases=0; passes=0; fails=0
pass() { passes=$((passes + 1)); printf '  PASS: %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL: %s\n' "$1" >&2; }
pass "instrument self-test (pass)"; fail "instrument self-test (fail) - EXPECTED, subtracted below"
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then printf '[FATAL] INSTRUMENT BROKEN\n' >&2; exit 2; fi
passes=0; fails=0
eq() { cases=$((cases + 1)); if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (got [$2], want [$3])"; fi; }
ok() { cases=$((cases + 1)); if [[ "$2" -eq 0 ]]; then pass "$1"; else fail "$1"; fi; }
# eq/ok decide every row, so they get their own self-test: each must fail a false case and pass a true one
eq "instrument self-test (eq, false) - EXPECTED, subtracted below" a b; ok "instrument self-test (ok, false) - EXPECTED, subtracted below" 1
eq "instrument self-test (eq, true)" a a; ok "instrument self-test (ok, true)" 0
if [[ "$passes" -ne 2 || "$fails" -ne 2 || "$cases" -ne 4 ]]; then printf '[FATAL] INSTRUMENT BROKEN (eq/ok)\n' >&2; exit 2; fi
passes=0; fails=0; cases=0
command -v jq > /dev/null 2>&1 || { printf '[FATAL] jq is required\n' >&2; exit 2; }
python3 -I -c 'import yaml' 2> /dev/null || { printf '[FATAL] python3 with yaml is required\n' >&2; exit 2; }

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
WORK="$(mktemp -d "${TMPDIR}/jfp-test.XXXXXXXX")" || exit 2
assert_fixture_dir "$WORK"
trap 'wait; rm -rf "${WORK:?}"' EXIT   # wait: a fatal exit inside a rows batch leaves rows writing here

# ── the gh stub: one fixture file per request, keyed on the path (query kept, created= dropped) ─────────────────
STUB="$WORK/bin"; mkdir -p "$STUB"
keyof() { # <request path>: KEY, its fixture file name; no fork, since one act makes up to 170 gh calls. The stub gets this same definition.
  local LC_ALL=C p="$1" pre rest
  pre="${p%%[?&]created=*}"
  if [[ "$pre" != "$p" ]]; then
    rest="${p:${#pre}+9}"
    if [[ "$rest" == *'&'* ]]; then rest="${rest#*&}"; else rest=""; fi
    p="$pre${p:${#pre}:1}$rest"
  fi
  p="${p%[?&]}"; KEY="${p//[^A-Za-z0-9._-]/_}"
}
{ printf '#!%s\n' "$(PATH=/usr/bin:/bin command -v bash)"; declare -f keyof; cat <<'STUB'; } > "$STUB/gh"
FX="${JFP_FX:?}"
printf '%s\n' "$*" >> "$FX/calls"
# #12867 PR 2: a Sentry fixture VALUE in gh's own environment is a leak (the preflight unexports/unsets them at the top)
mapfile -d '' _env < /proc/$$/environ 2> /dev/null
[[ "${_env[*]}" == *fixture-sentry-* || "${_env[*]}" == *fixture-inherited-actions* ]] && printf 'gh\n' >> "$FX/sentry_leaked"
[[ -f "$FX/fail_all" ]] && { echo "stub: injected failure" >&2; exit 1; }
jqf=""; key=""
if [[ "${1:-}" == api ]]; then
  shift; path=""; n=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --jq) jqf="$2"; shift 2 ;;
      --paginate|--allow-escape-sequences) shift ;;
      -f) shift 2 ;;
      -F) [[ "$2" == n=* ]] && n="${2#n=}"; shift 2 ;;
      -*) echo "stub: flag refused: $1" >&2; echo "REFUSED $1" >> "$FX/refused"; exit 9 ;;
      *) path="$1"; shift ;;
    esac
  done
  if [[ "$path" == graphql ]]; then key="graphql_$n"; else keyof "$path"; key="$KEY"; fi
elif [[ "${1:-} ${2:-} ${4:-} ${5:-} ${6:-}" == "run view --repo jikig-ai/soleur --log" ]]; then
  key="runlog_$3"
elif [[ "${1:-} ${2:-}" == "pr diff" ]]; then
  key="prdiff_$3"
elif [[ "${1:-} ${2:-}" == "pr view" ]]; then
  key="pr_$3"; shift 3
  while [[ $# -gt 0 ]]; do case "$1" in --jq) jqf="$2"; shift 2 ;; --repo|--json) shift 2 ;; *) shift ;; esac; done
else
  echo "REFUSED $*" >> "$FX/refused"; echo "stub: verb refused" >&2; exit 9
fi
f="$FX/api/$key"
for _ff in "$f".fail.[0-9][0-9]; do
  [[ -f "$_ff" ]] || continue
  _used="$f.used.$$.${_ff##*.}"
  mv "$_ff" "$_used" 2> /dev/null || continue
  _tok="$(cat "$_used")"; rm -f "$_used"
  case "$_tok" in
    empty) exit 0 ;;
    partial:*) printf '%s\n' "${_tok#partial:}"; exit 1 ;;
    *) echo "stub: injected transient rc=${_tok:-1}" >&2; exit "${_tok:-1}" ;;
  esac
done
if [[ -f "$f.rc" ]]; then echo "stub: injected rc" >&2; exit "$(cat "$f.rc")"; fi
[[ -f "$f" ]] || { echo "stub: no fixture $key" >&2; exit 1; }
if [[ -n "$jqf" ]]; then exec jq -r "$jqf" "$f"; else IFS= read -r -d '' body < "$f"; printf '%s' "$body"; fi
exit 0
STUB
chmod +x "$STUB/gh"
# #12867 PR 2: a curl stub (F22, F27). bc_curl's real transport reaches it; it refuses any host but de.sentry.io, logs the
# URL and the -o path, records yes/no only for (a) its own environment keys within the reader allowlist (plus the `_` and
# SHLVL that bash itself writes into every child it starts), (b) any fixture secret value in its environment or argv,
# (c) the stdin bearer being the RO token; then writes the fixture body to -o and prints the fixture code for -w. Its
# paths are absolute (written in here) because the reader subshell unexports JFP_FX; it never records bearer bytes.
cat > "$STUB/curl" <<CURLSTUB
#!/usr/bin/env bash
L='$WORK/fx.row'
CURLSTUB
cat >> "$STUB/curl" <<'CURLSTUB'
url=""; out=""; w=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o|--output) out="${2:-}"; shift 2 ;;
    -w|--write-out) w="${2:-}"; shift 2 ;;
    https://*|http://*) url="$1"; shift ;;
    *) shift ;;
  esac
done
h="${url#*://}"; h="${h%%/*}"
if [[ "$h" != de.sentry.io ]]; then printf 'refused host=%s\n' "$h" >> "$L/curl_refused"; exit 64; fi
printf '%s\n' "$url" >> "$L/sentry_calls"
printf '%s\n' "$out" >> "$L/sentry_out"
mapfile -d '' _e < /proc/$$/environ
mapfile -d '' _c < /proc/$$/cmdline
k=yes; for kv in "${_e[@]}"; do case "${kv%%=*}" in PATH|LC_ALL|TMPDIR|HOME|SHLVL|_) ;; *) k=no ;; esac; done
se=no; [[ "${_e[*]}" == *fixture-* ]] && se=yes
sa=no; [[ "${_c[*]}" == *fixture-* ]] && sa=yes
cfg="$(cat)"; b=no; [[ "$cfg" == *'Authorization: Bearer fixture-sentry-ro"'* ]] && b=yes
printf 'keys_in_allowlist=%s secret_in_env=%s secret_in_argv=%s bearer_on_stdin=%s\n' "$k" "$se" "$sa" "$b" >> "$L/curl_iso"
[[ -n "$out" ]] && cat "$L/sentry_body" > "$out" 2> /dev/null
[[ -n "$w" ]] && printf '%s' "$(cat "$L/sentry_code" 2> /dev/null || echo 200)"
exit 0
CURLSTUB
chmod +x "$STUB/curl"
STUB_SLEEP="$WORK/bin-sleep"; mkdir -p "$STUB_SLEEP"
cat > "$STUB_SLEEP/sleep" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "${1:-}" >> "${JFP_SLEEP_LOG:?}"
STUB
chmod +x "$STUB_SLEEP/sleep"

R=jikig-ai/soleur; A="repos/$R/actions"
key() { local KEY; keyof "$1"; printf '%s' "$KEY"; }
fx() { local KEY; keyof "$1"; printf '%s\n' "$2" > "$FX/api/$KEY"; }          # <request path> <body>
fxrc() { printf '%s\n' "${2:-1}" > "$FX/api/$(key "$1").rc"; }  # <request path> [rc]: the read fails
fxrm() { rm -f "$FX/api/$(key "$1")"; }                        # the read returns nothing
fxfail_seq() { # <request path> <tok1> [tok2 ...]: append per-attempt transient failure tokens (FIFO, 01..99)
  assert_fixture_dir "$FX"
  local k tok n=1 nn
  k="$(key "$1")"; shift
  printf -v nn '%02d' "$n"
  while [[ -f "$FX/api/$k.fail.$nn" ]]; do
    n=$((n + 1))
    [[ "$n" -gt 99 ]] && { printf '[FATAL] fxfail_seq: >99 tokens for %s\n' "$k" >&2; exit 2; }
    printf -v nn '%02d' "$n"
  done
  for tok in "$@"; do
    [[ "$n" -gt 99 ]] && { printf '[FATAL] fxfail_seq: >99 tokens for %s\n' "$k" >&2; exit 2; }
    printf -v nn '%02d' "$n"
    printf '%s\n' "$tok" > "$FX/api/$k.fail.$nn"
    n=$((n + 1))
  done
}
fxfail() { # <request path> <count> [token=1]: queue <count> transient failures for <request path>
  local p="$1" count="$2" tok="${3:-1}" i args=()
  for ((i = 0; i < count; i++)); do args+=("$tok"); done
  (( ${#args[@]} == 0 )) || fxfail_seq "$p" "${args[@]}"
}
iso() { TZ=UTC0 printf '%(%Y-%m-%dT%H:%M:%SZ)T' "$1"; }
ep() { date -u -d "$1" +%s; }
NOW_ISO=2026-12-10T12:00:00Z; NOW="$(ep "$NOW_ISO")"
BASE="$(ep 2026-12-02T03:00:00Z)"   # a Wednesday, after the window start 2026-12-02T01:41:49Z

# ── sandbox repo root: synthesized workflows, gate library, test row and the Better Stack / heartbeat stubs ──────
mk_root() { # <root>
  local r="$1"
  mkdir -p "$r/.github/workflows" "$r/tests/scripts/lib" "$r/apps/web-platform/infra/scripts" "$r/scripts/followthroughs"
  cat > "$r/.github/workflows/apply-web-platform-infra.yml" <<'Y'
name: fixture apply
on:
  push:
    branches: [main]
  workflow_dispatch:
jobs:
  apply:
    runs-on: ubuntu-24.04
    steps:
      - uses: ./.github/actions/cf-tunnel-ssh-bridge
      - run: |
          source tests/scripts/lib/jump-holder-gate.sh
          ci_key_rotation_gate plan.json || exit 1
Y
  cat > "$r/.github/workflows/jump-dial-probe.yml" <<'Y'
name: fixture probe
on:
  workflow_dispatch:
jobs:
  probe:
    runs-on: ubuntu-24.04
    steps:
      - run: echo probe
Y
  cat > "$r/.github/workflows/unrelated.yml" <<'Y'
name: fixture unrelated
on:
  push:
jobs:
  x:
    runs-on: ubuntu-24.04
    steps:
      - run: echo hi
Y
  printf 'ci_key_rotation_gate() {\n  :\n}\n' > "$r/tests/scripts/lib/jump-holder-gate.sh"
  printf 'echo "JUMP"\n' > "$r/apps/web-platform/infra/bastion.test.sh"
  printf '# fixture pin\nssh-ed25519 AAAAC3NzaFixtureBastionHostKeyNotReal\n' > "$r/apps/web-platform/infra/bastion-ssh-host-key.pub"
  printf 'ecdsa-sha2-nistp256 AAAAE2VjFixtureWeb2HostKeyNotReal\n' > "$r/apps/web-platform/infra/web-2-ssh-host-key.pub"
  printf '# fixture lock\njump_targets 10.0.1.12 10.0.1.13\nssh_source_ip 10.0.1.13\n' > "$r/apps/web-platform/infra/bastion-jump-inputs.lock"
  mkdir -p "$r/knowledge-base/engineering/operations"
  cp -a "$TPL/.git" "$r/.git"
  cat > "$r/apps/web-platform/infra/arm-heartbeats.sh" <<'S'
[[ "$1" == --status && -n "${BS_TOKEN:-}" ]] || exit 1
f="$JFP_FX/hb_$2"; [[ -f "$f.rc" ]] && exit "$(cat "$f.rc")"
[[ -f "$f" ]] || exit 1
cat "$f"
S
  mkdir -p "$r/plugins/soleur/scripts"
  cat > "$r/plugins/soleur/scripts/ci-head-verdict.sh" <<'S'
printf '%s\n' "$*" >> "$JFP_FX/chv_calls"
f="$JFP_FX/chv_$2"; if [[ -f "$f" ]]; then cat "$f"; else echo "SOLEUR_CI_HEAD_VERDICT state=full-decided pr=$2 sha=0 run=1 reason=run-failure"; fi
S
  cat > "$r/scripts/betterstack-query.sh" <<'S'
printf '%s\n' "$*" >> "$JFP_FX/bsq_argv"
g=""; while [[ $# -gt 0 ]]; do case "$1" in --grep) g="$2"; shift 2 ;; *) shift ;; esac; done
printf '%s\n' "$g" >> "$JFP_FX/bsq_calls"
LC_ALL=C; f="$JFP_FX/bsq_${g//[^A-Za-z0-9]/_}"
[[ -f "$f.rc" ]] && exit "$(cat "$f.rc")"
[[ -f "$f" ]] && cat "$f"
exit 0
S
  cat > "$r/scripts/followthroughs/git-data-replication-signal.sh" <<'S'
printf '%s\n' "$*" >> "$JFP_FX/ufb_calls"
[[ -f "$JFP_FX/ufb.rc" ]] && { cat "$JFP_FX/ufb" 2>/dev/null; exit "$(cat "$JFP_FX/ufb.rc")"; }
cat "$JFP_FX/ufb"
S
  cat > "$r/scripts/bastion-jump-log-read.sh" <<'S'
s=""; u=""; while [[ $# -gt 0 ]]; do case "$1" in --since) s="$2"; shift 2 ;; --until) u="$2"; shift 2 ;; *) shift ;; esac; done
printf '%s\n' "$s" >> "$JFP_FX/jlog_calls"
f="$JFP_FX/jlog"; k="$(printf '%s' "$s" | LC_ALL=C tr -c '0-9' '_')"; [[ -f "$JFP_FX/jlog_$k" ]] && f="$JFP_FX/jlog_$k"
[[ ! "$u" > 2026-12-10T12:00:00Z && -f "$f.no-until" ]] && { cat "$f.no-until"; exit 2; }   # what the real reader prints without an end past the suite's clock
cat "$f" 2>/dev/null; exit "$(cat "$f.rc" 2>/dev/null || echo 3)"
S
  assert_fixture_dir "$r"
  printf '# fixture lock\ntunnel_connector_holders 1\n' > "$r/apps/web-platform/infra/tunnel-connector-holders.lock"
  cat > "$r/apps/web-platform/infra/variables.tf" <<'TF'
variable "tunnel_connector_holders" {
  description = "Tunnel connector holders fixture (\"bastion\" optional)."
  type        = set(string)
  default     = ["web-2"]
  validation {
    condition     = alltrue([for k in var.tunnel_connector_holders : can(regex("^(bastion|web-[0-9]+)$", k))])
    error_message = "fixture"
  }
}
TF
  cat > "$r/plugins/soleur/scripts/cloudflare-readonly.sh" <<'S'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$JFP_FX/cf_calls"
for _v in BETTERSTACK_API_TOKEN_READONLY BETTERSTACK_QUERY_HOST BETTERSTACK_QUERY_USERNAME BETTERSTACK_QUERY_PASSWORD BS_TOKEN CF_API_TOKEN CF_API_TOKEN_ZONE_SETTINGS CF_API_TOKEN_RULESETS CF_API_TOKEN_PAGERULES_READ CF_API_TOKEN_AUDIT CF_API_TOKEN_ANALYTICS_READ CF_ZONE_ID; do
  [[ -z "${!_v:-}" ]] || printf '%s\n' "$_v" >> "$JFP_FX/cf_leaked_env"
done
mapfile -d '' _cf_proc < /proc/$$/environ 2> /dev/null
[[ "${_cf_proc[*]}" == *fixture-sentry-* || "${_cf_proc[*]}" == *fixture-inherited-actions* ]] && printf 'SENTRY_VALUE\n' >> "$JFP_FX/cf_leaked_env"
_cf_env="$(env)"
if [[ "${PS4:-}" != '+ ' ]] || grep -q '^PS4=' <<< "$_cf_env"; then
  printf 'PS4\n' >> "$JFP_FX/cf_leaked_env"
fi
for _v in DOPPLER_PROJECT DOPPLER_CONFIG CF_ACCOUNT_ID CF_TUNNEL_ID CF_API_TOKEN_TUNNEL_READ; do
  [[ -z "${!_v:-}" ]] || printf '%s=%s\n' "$_v" "${!_v}" >> "$JFP_FX/cf_passed_env"
done
[[ $# -eq 1 && "$1" == tunnel-connections ]] || { echo "cloudflare-readonly: usage" >&2; exit 64; }
if [[ -f "$JFP_FX/fail_all" || -f "$JFP_FX/no_cf_cred" ]]; then
  printf 'cloudflare-readonly: tunnel-connections unverified - no-credential (CF_API_TOKEN_TUNNEL_READ)\n'
  exit 10
fi
if [[ -f "$JFP_FX/cf_tunnel.rc" ]]; then
  [[ -f "$JFP_FX/cf_tunnel" ]] && cat "$JFP_FX/cf_tunnel"
  exit "$(cat "$JFP_FX/cf_tunnel.rc")"
fi
if [[ ! -f "$JFP_FX/cf_tunnel" ]]; then
  printf 'cloudflare-readonly: tunnel-connections unverified - no-credential (CF_API_TOKEN_TUNNEL_READ)\n'
  exit 10
fi
cat "$JFP_FX/cf_tunnel"
S
  chmod +x "$r/plugins/soleur/scripts/cloudflare-readonly.sh"
}

# ── the rehearsal window (base check, weekdays, outage episode) ───────────────────────────────────────────────
reh_reset() { assert_fixture_dir "$FX"; rm -rf "$FX/reh"; mkdir -p "$FX/reh"; : > "$FX/reh/ids_iv"; : > "$FX/reh/ids_disp"; RID=1000; JID=50000; EXLIST=iv; EXEV=push; EXBR=main; }
ex() { # <start epoch> <G|S|F|A|N> [<run id>] [<job id>]: one bastion-boot-rehearsal execution, 600 s long
  local s="$1" k="$2" rid="${3:-}" jid="${4:-}" c=success line
  if [[ -z "$rid" ]]; then RID=$((RID + 1)); rid=$RID; fi
  if [[ -z "$jid" ]]; then JID=$((JID + 1)); jid=$JID; fi
  case "$k" in
    G) line='bastion-runcmd-rehearsal: PASS (238 assertions, 0 failed)' ;;
    S) line='bastion-runcmd-rehearsal: SKIP (1 of 9 boot rows skipped: B1; 3 assertions skipped, 0 failed)' ;;
    F) c=failure; line='bastion-runcmd-rehearsal: FAIL (row B2 failed)' ;;
    A) c=failure; line="$(iso "$s") SKIP (loud): B1 ADR-188: died at build with the archive probe failing (first: 000; at classification: 000)
$(iso "$s") bastion-runcmd-rehearsal: FAIL (image build declined)" ;;
    N) line='the job ended before a verdict line' ;;
  esac
  printf '{"run_id":%s,"id":%s,"name":"bastion-boot-rehearsal","conclusion":"%s","started_at":"%s","completed_at":"%s"}\n' \
    "$rid" "$jid" "$c" "$(iso "$s")" "$(iso $((s + 600)))" >> "$FX/reh/run.$rid"
  printf '%s\t%s\t%s\n' "$rid" "$([[ "$EXLIST" == disp ]] && echo workflow_dispatch || echo "$EXEV")" "$EXBR" >> "$FX/reh/ids_$EXLIST"
  printf '%s ##[group]Run bash apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh\n%s %s\n' "$(iso "$s")" "$(iso $((s + 590)))" "$line" > "$FX/api/$(key "$A/jobs/$jid/logs")"
}
series() { # <n> <step s> [<first start>]: n green executions, one per run, or REH_PER_RUN to a run (a re-run lists every attempt's job)
  local i per="${REH_PER_RUN:-1}"
  for ((i = 0; i < $1; i++)); do
    (( i % per )) || RID=$((RID + 1))
    ex $(( ${3:-$BASE} + i * $2 )) G "$RID"
  done
}
reh_flush() {
  local f rid ids
  for f in "$FX"/reh/run.*; do
    [[ -f "$f" ]] || continue
    rid="${f##*.}"
    # every run also carries a non-rehearsal job and a cancelled rehearsal re-run (no verdict, no log): both ignored
    { cat "$f"; printf '{"run_id":%s,"id":%s,"name":"validate","conclusion":"failure","started_at":"%s","completed_at":"%s"}\n' "$rid" "$((rid + 900000))" 2026-12-03T00:00:00Z 2026-12-03T00:01:00Z
      printf '{"run_id":%s,"id":%s,"name":"bastion-boot-rehearsal","conclusion":"cancelled","started_at":"%s","completed_at":"%s"}\n' "$rid" "$((rid + 800000))" 2026-12-03T00:00:00Z 2026-12-03T00:01:00Z
    } | jq -s '{jobs: .}' > "$FX/api/$(key "$A/runs/$rid/jobs?filter=all&per_page=100")"
  done
  ids="$(sort -u "$FX/reh/ids_iv" | jq -R 'select(length > 0) | split("\t") | {id: (.[0] | tonumber), event: .[1], head_branch: .[2], head_repository: {full_name: "jikig-ai/soleur"}}' | jq -s '{workflow_runs: .}')"
  fx "$A/workflows/infra-validation.yml/runs?per_page=100" "$ids"
  ids="$(sort -u "$FX/reh/ids_disp" | jq -R 'select(length > 0) | split("\t") | {id: (.[0] | tonumber), event: .[1], head_branch: .[2], head_repository: {full_name: "jikig-ai/soleur"}}' | jq -s '{workflow_runs: .}')"
  fx "$A/workflows/apply-web-platform-infra.yml/runs?per_page=100&event=workflow_dispatch" "$ids"
}
# The standard window: 48 greens 3.5 h apart (Wednesday to Tuesday: all seven weekdays), then a two-red archive
# outage episode of 3 h from the last green's end to the next green's start, ending green. 51 executions, 2 red.
reh_std() { # [<episode seconds>] [<red kind>] [<end green: yes|no>]
  local d="${1:-10800}" k="${2:-A}" L
  reh_reset; series 47 12600
  EXLIST=disp; ex $((BASE + 47 * 12600)) G; EXLIST=iv
  L=$((BASE + 47 * 12600 + 600))
  ex $((L + 60)) "$k"; EXEV=pull_request EXBR=feat-x ex $((L + 90)) "$k"; ex $((L + 120)) "$k"
  [[ "${3:-yes}" == yes ]] && ex $((L + d)) G
  reh_flush
}

# ── act fixtures ────────────────────────────────────────────────────────────────────────────────────────────
JOBS_OK='{"jobs":[{"id":7001,"name":"apply","conclusion":"success","steps":[{"name":"Terraform apply","conclusion":"success"},{"name":"Terraform apply (SSH-provisioned resources, over the bridge)","conclusion":"success"},{"name":"Terraform plan (allow-list, non-SSH resources only)","conclusion":"success"}]}]}'
APPLY_LOG_NO_CHANGES=$'2026-12-10T09:10:00.0000000Z No changes. Your infrastructure matches the configuration.\n2026-12-10T09:35:00.0000000Z \033[0m\033[1m\033[32mNo changes.\033[0m\033[1m Your infrastructure matches the configuration.\033[0m'
run_obj() { printf '{"id":%s,"status":"%s","conclusion":"%s","head_sha":"%s","created_at":"%s","updated_at":"%s","event":"%s","head_branch":"main","head_repository":{"full_name":"jikig-ai/soleur"}}' "$1" "$2" "$3" "$4" "$5" "$6" "${7:-push}"; }
pr_obj() { # <number> <state> <base> <head ref> <head oid> <mergedAt|null> <merge oid|null> <rollup json>
  jq -n --argjson n "$1" --arg s "$2" --arg b "$3" --arg h "$4" --arg o "$5" --arg m "$6" --arg mo "$7" --argjson c "$8" \
    '{number: $n, state: $s, baseRefName: $b, headRefName: $h, headRefOid: $o, mergedAt: (if $m == "null" then null else $m end),
      mergeCommit: (if $mo == "null" then null else {oid: $mo} end), statusCheckRollup: $c}'
}
GREEN='[{"__typename":"CheckRun","name":"test","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"lint","status":"COMPLETED","conclusion":"SKIPPED"},{"__typename":"StatusContext","context":"cla","state":"SUCCESS"}]'
RED='[{"__typename":"CheckRun","name":"test","status":"COMPLETED","conclusion":"FAILURE"},{"__typename":"StatusContext","context":"cla","state":"SUCCESS"}]'
PENDING='[{"__typename":"CheckRun","name":"test","status":"IN_PROGRESS","conclusion":null}]'
HB_UP() { printf 'name=%s id=101 paused=false status=up period=60 grace=480\n' "$1"; }
JC_PATCH='[{"filename":"apps/web-platform/infra/tunnel.tf","patch":"@@ -1,3 +1,3 @@\n locals {\n-  jump_holder            = \"bastion\"\n+  jump_holder            = \"web-1\"\n }"}]'
bsq_rows_live() { # fresh reporter rows for two hosts
  local t; t="$(date -u -d "@$((NOW - 30))" '+%Y-%m-%d %H:%M:%S').000000"
  printf '{"dt":"%s","raw":"{\\"CONTAINER_NAME\\":\\"soleur-web-platform\\",\\"_SYSTEMD_UNIT\\":\\"docker.service\\",\\"host_name\\":\\"soleur-web-platform\\",\\"message\\":\\"agent_sessions_live=0\\"}"}\n{"dt":"%s","raw":"{\\"CONTAINER_NAME\\":\\"soleur-web-platform\\",\\"_SYSTEMD_UNIT\\":\\"docker.service\\",\\"host_name\\":\\"soleur-web-2\\",\\"message\\":\\"agent_sessions_live=0\\"}"}\n' "$t" "$t"
}
bsq_file() { printf '%s' "$1" | LC_ALL=C tr -c 'A-Za-z0-9' '_'; }
UFC_PHRASES=('git-data replication push failed' 'git-data replication shed' 'git-data replication push pin fault' 'git-data replication refused' 'ensure-workspace-repo silent fallback')
uf_fixtures() { # UF-a, UF-b, UF-c all passing
  HB_UP soleur-git-data-prd > "$FX/hb_soleur-git-data-prd"; HB_UP soleur-git-data-host-prd > "$FX/hb_soleur-git-data-host-prd"
  printf 'host=web-1 host_verdict=MARKERS_PRESENT markers=3 reporter_rows=60 live_rows=4 newest_live=0 last_live_age_s=900\nhost=web-2 host_verdict=MARKERS_PRESENT markers=2 reporter_rows=60 live_rows=3 newest_live=0 last_live_age_s=600\nverdict=MARKERS_PRESENT exit=0 since=fixture\n' > "$FX/ufb"
  bsq_rows_live > "$FX/bsq_$(bsq_file 'agent_sessions_live=')"
  local p; for p in "${UFC_PHRASES[@]}"; do : > "$FX/bsq_$(bsq_file "$p")"; done
}
bpre1_fixtures() {
  fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z)]}"
  fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z)]}"
  fx "$A/runs/9001/jobs?filter=latest&per_page=100" "$JOBS_OK"
  fx "$A/jobs/7001/logs" "$APPLY_LOG_NO_CHANGES"
  fx "$A/workflows/web-platform-release.yml/runs?branch=main&event=push&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9002 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:30:00Z)]}"
}
f7_fixtures() { # the sandbox F7 set is apply-web-platform-infra.yml and jump-dial-probe.yml: none in flight
  local w s; for w in apply-web-platform-infra.yml jump-dial-probe.yml; do for s in requested queued pending waiting in_progress; do
    fx "$A/workflows/$w/runs?status=$s&per_page=1" '{"total_count":0,"workflow_runs":[]}'; done; done
}
# J-b1's change and its revert live in a synthesized repo (plumbing commits, no refs): MB the merge base, JB1H J-b1's
# head, SQ its squash (same tree, parent MB). amb.sh ("fi fi x x if" -> "if fi fi x x") is a pair whose myers diff
# differs from its histogram diff, and whose myers reverse diff differs from the textual inverse of its forward diff:
# a read that inverts the diff text, or diffs with the clone's diff.algorithm (histogram in $WORK/.gitconfig below),
# reads the correct revert as bad. GitHub's PR diff is myers (measured on #13684: myers reproduces its patch-id).
printf '[diff]\n\talgorithm = histogram\n' > "$WORK/.gitconfig"
TPL="$WORK/tpl"; mkdir -p "$TPL/scripts"
tg() { env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_OBJECT_DIRECTORY -u GIT_CONFIG_GLOBAL HOME="$WORK" GIT_CONFIG_NOSYSTEM=1 \
  GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid \
  GIT_AUTHOR_DATE=2026-12-01T00:00:00Z GIT_COMMITTER_DATE=2026-12-01T00:00:00Z git -C "$TPL" "$@"; }
tg init -q
printf 'a\nb\nd\n' > "$TPL/scripts/x.sh"; printf 'keep\n' > "$TPL/scripts/gone.sh"; printf 'fi\nfi\nx\nx\nif\n' > "$TPL/scripts/amb.sh"
tg add -A; MB="$(tg commit-tree "$(tg write-tree)" -m base)"
printf 'a\nB\nc\nd\n' > "$TPL/scripts/x.sh"; rm "$TPL/scripts/gone.sh"; printf 'n1\nn2\n' > "$TPL/scripts/new.sh"; printf 'if\nfi\nfi\nx\nx\n' > "$TPL/scripts/amb.sh"
tg add -A; T2="$(tg write-tree)"; JB1H="$(tg commit-tree "$T2" -p "$MB" -m jb1)"; SQ="$(tg commit-tree "$T2" -p "$MB" -m 'jb1 (squash)')"
mkdir -p "$TPL/apps/web-platform/infra"; printf 'jump_holder_committed\n' > "$TPL/apps/web-platform/infra/bastion.test.sh"
tg add -A; R11C="$(tg commit-tree "$(tg write-tree)" -p "$SQ" -m 'r11 row')"
mkdir -p "$TPL/apps/web-platform/infra"; printf 'no freeze row\n' > "$TPL/apps/web-platform/infra/bastion.test.sh"
tg add -A; R11N="$(tg commit-tree "$(tg write-tree)" -p "$SQ" -m 'no r11 row')"
gd() { tg -c diff.algorithm="$1" diff --diff-algorithm="$1" --no-color "$2" "$3"; }
gpid() { tg patch-id --verbatim | cut -c1-40; }
FWD_DIFF="$(gd myers "$MB" "$JB1H")"   # what gh pr diff 500 returns
REV_DIFF="$(gd myers "$JB1H" "$MB")"   # what gh pr diff 501 returns for a correct revert
ok "fixture: the merge base, J-b1's head and the squash are three commits" "$([[ "$MB" =~ ^[0-9a-f]{40}$ && "$JB1H" =~ ^[0-9a-f]{40}$ && "$SQ" =~ ^[0-9a-f]{40}$ && "$JB1H" != "$SQ" ]]; echo $?)"
ok "fixture: amb.sh separates myers from histogram" "$([[ "$(gd myers "$JB1H" "$MB" | gpid)" != "$(gd histogram "$JB1H" "$MB" | gpid)" ]]; echo $?)"
ok "fixture: amb.sh separates the reverse diff from the inverted forward text" "$([[ "$(gd myers "$JB1H" "$MB" | gpid)" != "$(gd myers "$MB" "$JB1H" | sed -e 's/^+/\x01/' -e 's/^-/+/' -e 's/^\x01/-/' | gpid)" ]]; echo $?)"
keyline_sha() { grep -v '^#' "$1" | awk 'NF' | head -n 1 | tr -d '\n' | sha256sum | cut -c1-64; }
BOOT=0123456789abcdef0123456789abcdef
EVID() { printf '%s' "$FX/root/knowledge-base/engineering/operations/jump-flip-evidence.md"; }
rg() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_OBJECT_DIRECTORY -u GIT_CONFIG_GLOBAL HOME="$WORK" GIT_CONFIG_NOSYSTEM=1 GIT_INDEX_FILE="$FX/snap.idx" \
  GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid \
  GIT_AUTHOR_DATE=2026-12-01T00:00:00Z GIT_COMMITTER_DATE=2026-12-01T00:00:00Z git -C "$FX/root" "$@"; }
snap() { # the sandbox root's working tree as a commit in its own clone (a separate index); non-zero without a clone
  [[ -d "$FX/root/.git" ]] || return 1
  rg add -A > /dev/null 2>&1 && rg commit-tree "$(rg write-tree)" -m snapshot
}
sync_root() { # main's tip and J-b2's head are the working tree as it stands when the act runs (review D1, D5)
  local s p="$FX/api/pr_600" ap
  s="$(snap)" || return 0
  printf '{"sha":"%s"}\n' "$s" > "$FX/api/$(key "repos/$R/commits/main")"
  [[ -f "$p" ]] && jq -c --arg s "$s" '.headRefOid = $s' "$p" > "$p.n" && mv "$p.n" "$p"
  for ap in \
    "$FX/api/$(key "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&status=completed&per_page=20")" \
    "$FX/api/$(key "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20")"; do
    if [[ -f "$ap" ]] && grep -q '"head_sha":"5a5a"' "$ap"; then
      assert_fixture_dir "$ap"
      sed "s/\"head_sha\":\"5a5a\"/\"head_sha\":\"$s\"/g" "$ap" > "$ap.n" && mv "$ap.n" "$ap"
    fi
  done
  return 0
}
GDFP=SHA256:GitDataHostKeyPinFixtureNotRealGitDataHostK   # 43 base64 characters, synthesized
CIFP=SHA256:FixtureFingerprintFixtureFingerprintFixture
arm_run_fx() { # <run id> <started> <completed> <PASS|FAIL> <git-data fp>: the jump-dial-probe dispatch run the line re-derives from
  local h c=failure lg; h="$(snap)" || h=0000000000000000000000000000000000000000
  [[ "$4" == PASS ]] && c=success
  fx "$A/runs/$1" "{\"id\":$1,\"path\":\".github/workflows/jump-dial-probe.yml\",\"head_branch\":\"main\",\"event\":\"workflow_dispatch\",\"status\":\"completed\",\"conclusion\":\"$c\",\"run_attempt\":1,\"run_started_at\":\"$2\",\"head_sha\":\"$h\",\"head_repository\":{\"full_name\":\"jikig-ai/soleur\"}}"
  fx "$A/runs/$1/jobs?filter=latest&per_page=100" "{\"jobs\":[{\"id\":8$1,\"name\":\"pin\",\"conclusion\":\"success\",\"completed_at\":\"$2\",\"steps\":[]},{\"id\":9$1,\"name\":\"probe\",\"conclusion\":\"$c\",\"completed_at\":\"$3\",\"steps\":[]}]}"
  fx "$A/jobs/8$1/logs" "${2%Z}.0000000Z git_data_pin=present fp=$5"
  lg="${2%Z}.0000000Z rehearsal starting"; [[ "$4" == PASS ]] && lg+=$'\n'"${3%Z}.0000000Z SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=PASS reason=ok hops=3 targets=3 ok=3"
  fx "$A/jobs/9$1/logs" "$lg"
}
arm_line() { # <run id> <started> <completed> <PASS|FAIL> [<server id>] [<boot id>] [<git-data fp>] [<ci_ssh fp>]: one JB_ARM_RUN line from the sandbox's live values
  local i="$FX/root/apps/web-platform/infra"
  arm_run_fx "$1" "$2" "$3" "$4" "${7:-$GDFP}"
  printf 'JB_ARM_RUN v=1 run_id=%s started_at=%s completed_at=%s verdict=%s server_id=%s boot_id=%s lock_sha256=%s bastion_pin_sha256=%s web2_pin_sha256=%s git_data_fp=%s ci_ssh_fp=%s\n' \
    "$1" "$2" "$3" "$4" "${5:-4242}" "${6:-$BOOT}" "$(sha256sum "$i/bastion-jump-inputs.lock" | cut -c1-64)" "$(keyline_sha "$i/bastion-ssh-host-key.pub")" "$(keyline_sha "$i/web-2-ssh-host-key.pub")" "${7:-$GDFP}" "${8:-$CIFP}"
}
PROBE_LOG="probe	Read the git-data host-key pin (pin_only)	2026-12-09T10:01:00.0000000Z git_data_pin=present fp=$GDFP"
jlog_for() { # <since> <body> <rc>: what bastion-jump-log-read.sh prints for that --since
  local k; k="$(printf '%s' "$1" | LC_ALL=C tr -c '0-9' '_')"; printf '%s\n' "$2" > "$FX/jlog_$k"; echo "$3" > "$FX/jlog_$k.rc"
}
jl() { printf '%s/jlog_%s' "$FX" "$(printf '%s' 2026-12-07T09:12:01Z | LC_ALL=C tr -c '0-9' '_')"; }   # the arm read's fixture (since the live boot + 1 s)
READY_LOG='2026-12-07T09:20:00.0000000Z bastion-boot-verify: READY — soleur-bastion reported fresh_boot_ready after the run anchor (apply success).
2026-12-07T09:20:03.0000000Z ##[notice]server 4242, fingerprint SHA256:FixtureFingerprintFixtureFingerprintFixture, private IP 10.0.1.70'
GDQ="$A/workflows/apply-web-platform-infra.yml/runs?event=workflow_dispatch&per_page=100"
BRQ="$A/workflows/apply-web-platform-infra.yml/runs?event=workflow_dispatch&status=completed&per_page=100"
runs_all() { local IFS=,; printf '{"total_count":%d,"workflow_runs":[%s]}' $# "$*"; } # <run>...: a complete run list
BR_AP='Terraform apply (bastion replace)'; BR_BIRTH='Terraform apply (bastion birth)'
br_job() { # <job id> <conclusion> <runner id|null> [<step name>=<conclusion>]...: the replace job as the jobs API lists it
  local o="{\"id\":$1,\"name\":\"bastion_host_replace / bastion_host_replace\",\"conclusion\":\"$2\",\"runner_id\":$3" s=""; shift 3
  while [[ $# -gt 0 ]]; do s+="${s:+,}{\"name\":\"${1%=*}\",\"conclusion\":\"${1##*=}\"}"; shift; done
  printf '%s,"steps":[%s]}' "$o" "$s"
}
BR_REH='{"id":7921,"name":"bastion_host_replace / bastion-boot-rehearsal","conclusion":"success","runner_id":10,"steps":[]}'
br_jobs() { local r="$1" IFS=,; shift; fx "$A/runs/$r/jobs?filter=all&per_page=30" "{\"total_count\":$#,\"jobs\":[$*]}"; } # <run> <job>...
br_birth() { local j; j="$(br_job "$@")"; printf '%s' "${j/bastion_host_replace \/ bastion_host_replace/bastion_host_create / bastion_host_create}"; } # as br_job, the birth job
dr2_fixtures() { # a READY replace (run 9901) behind a newer plan-only one (9902), its boot in J-log, two arm runs, J-log clean
  fx "$BRQ" "$(runs_all "$(run_obj 9901 completed success 5r1 2026-12-07T09:00:00Z 2026-12-07T09:25:00Z)" "$(run_obj 9902 completed success 5r2 2026-12-07T12:00:00Z 2026-12-07T12:10:00Z)")"
  # the git-data apply read lists every dispatch run; both were last updated before the arm runs, so neither's jobs are read
  fx "$GDQ" "$(runs_all "$(run_obj 9901 completed success 5r1 2026-12-07T09:00:00Z 2026-12-07T09:25:00Z)" "$(run_obj 9902 completed success 5r2 2026-12-07T12:00:00Z 2026-12-07T12:10:00Z)")"
  br_jobs 9902 "$(br_job 7912 success 12 "$BR_AP=skipped")"
  br_jobs 9901 "$BR_REH" "$(br_job 7901 success 11 "$BR_AP=success")"
  fx "$A/jobs/7901/logs" "$READY_LOG"
  jlog_for 2026-12-07T09:00:00Z "EVENT 2026-12-08T09:03:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=1 event=accept src=10.0.1.11 key_fp=$CIFP pid=7
WARN 2026-12-07T09:12:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=1796634720000000 event=start cursor=fresh
SOLEUR_JUMP_LOG_VERDICT outcome=jump-use reason=tail-unproven events=0 holes=0 gaps=0 refused=0 rows=40 since=1 until=1796904000" 2
  { printf '# J-b evidence (fixture)\n\n'; arm_line 9401 2026-12-08T09:00:00Z 2026-12-08T09:06:00Z FAIL; arm_line 9311 2026-12-08T10:00:00Z 2026-12-08T10:06:00Z PASS; } > "$(EVID)"
  jlog_for 2026-12-07T09:12:01Z "EVENT 2026-12-08T09:03:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=1 event=accept src=10.0.1.11 key_fp=$CIFP pid=7
EVENT 2026-12-08T10:02:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=2 event=accept src=10.0.1.11 key_fp=$CIFP pid=8
EVENT 2026-12-08T10:03:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=3 event=open dst=10.0.1.12:22
SOLEUR_JUMP_LOG_VERDICT outcome=jump-use reason=none events=3 holes=0 gaps=0 refused=0 rows=90 since=1 until=1796904000" 4
  # the newest successful jump-dial-probe run on main (any arm) and its git-data pin line
  fx "$A/workflows/jump-dial-probe.yml/runs?branch=main&status=success&per_page=1" "{\"workflow_runs\":[$(run_obj 9321 completed success 5p1 2026-12-09T10:00:00Z 2026-12-09T10:05:00Z)]}"
  fx runlog_9321 "$PROBE_LOG"
}
new_fx() { FX="$WORK/fx.$1"; rm -rf "$FX"; mkdir -p "$FX/api"; assert_fixture_dir "$FX"; mk_root "$FX/root"; : > "$FX/calls"; }
base_jb1_merge() {
  new_fx base.jb1-merge; reh_std; bpre1_fixtures
  HB_UP soleur-bastion-prd > "$FX/hb_soleur-bastion-prd"
  fx pr_500 "$(pr_obj 500 OPEN main feat-jb1 "$JB1H" null null "$GREEN")"
  fx pr_501 "$(pr_obj 501 OPEN feat-jb1 revert-jb1 bbbb null null "$GREEN")"
  fx "repos/$R/compare/main...$JB1H" "{\"status\":\"diverged\",\"merge_base_commit\":{\"sha\":\"$MB\"}}"
  fx prdiff_500 "$FWD_DIFF"; fx prdiff_501 "$REV_DIFF"
  printf -- '--jb1-pr\n500\n--revert-pr\n501\n' > "$FX/args"
}
MERGED_AT=2026-12-10T08:00:00Z
base_jb1_dispatch() {
  new_fx base.jb1-dispatch
  fx pr_500 "$(pr_obj 500 MERGED main feat-jb1 "$JB1H" "$MERGED_AT" $SQ "$GREEN")"
  fx pr_501 "$(pr_obj 501 OPEN main revert-jb1 bbbb null null "$GREEN")"
  fx "repos/$R/compare/$SQ...bbbb" '{"status":"ahead","ahead_by":1,"behind_by":0}'
  fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50" "{\"workflow_runs\":[$(run_obj 9101 completed success $SQ 2026-12-10T08:00:30Z 2026-12-10T08:40:00Z)]}"
  fx "$A/runs/9101/jobs?filter=latest&per_page=100" "${JOBS_OK//7001/7101}"
  fx "$A/jobs/7101/logs" '2026-12-10T08:05:00.0000000Z jump_up attempt=1 reason=ok holder=web-1 kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=root@127.0.0.1: Permission denied (publickey).'
  HB_UP soleur-bastion-prd > "$FX/hb_soleur-bastion-prd"; f7_fixtures
  fx prdiff_501 "$REV_DIFF"
  printf -- '--jb1-pr\n500\n--revert-pr\n501\n' > "$FX/args"
}
ARM_PASS='2026-12-08T10:05:00.0000000Z SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=PASS reason=ok hops=3 targets=3 ok=3'
CF_CID1="11111111-2222-3333-4444-555555555555"
CF_CID2="aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
CF_OK_JSON="{\"subcommand\":\"tunnel-connections\",\"connector_count\":1,\"connectors\":[{\"client_id\":\"$CF_CID1\",\"colos\":[\"hel01\"],\"opened_at\":\"2026-12-10T09:00:00Z\",\"conn_count\":4}]}"
cf_tunnel_ok() { # [<json line>]
  assert_fixture_dir "$FX"
  rm -f "$FX/cf_tunnel.rc"
  local j="$CF_OK_JSON"
  [[ $# -ge 1 ]] && j="$1"
  printf 'cloudflare-readonly: tunnel-connections ok\n%s\n' "$j" > "$FX/cf_tunnel"
}
cf_tunnel_raw() { # <raw stdout> [<rc>]
  assert_fixture_dir "$FX"
  printf '%s' "$1" > "$FX/cf_tunnel"
  if [[ -n "${2:-}" ]]; then printf '%s\n' "$2" > "$FX/cf_tunnel.rc"; else rm -f "$FX/cf_tunnel.rc"; fi
}
base_jb2_merge() {
  # the same 51 executions as jb1-merge's window in 11 runs, not 51: these rows read the other 17 items, jb1-merge's the window
  new_fx base.jb2-merge; REH_PER_RUN=8 reh_std; bpre1_fixtures; f7_fixtures; uf_fixtures; cf_tunnel_ok
  HB_UP soleur-bastion-prd > "$FX/hb_soleur-bastion-prd"
  fx pr_600 "$(pr_obj 600 OPEN main feat-jb2 dddd null null "$GREEN")"
  fx pr_601 "$(pr_obj 601 OPEN feat-jb2 feat-jc eeee null null "$GREEN")"
  fx "repos/$R/pulls/601/files?per_page=100" "$JC_PATCH"
  fx graphql_13116 '{"data":{"repository":{"issueOrPullRequest":{"__typename":"Issue","state":"OPEN","closedByPullRequestsReferences":{"nodes":[]}}}}}'
  fx graphql_12880 '{"data":{"repository":{"issueOrPullRequest":{"__typename":"Issue","state":"OPEN","closedByPullRequestsReferences":{"nodes":[{"number":9,"merged":false}]}}}}}'
  fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9301 completed success 5c1 2026-12-08T10:00:00Z 2026-12-08T10:06:00Z),$(run_obj 9302 completed success 5c2 2026-12-09T10:00:00Z 2026-12-09T10:06:00Z)]}"
  fx "$A/runs/9302/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7302,"name":"probe","conclusion":"success","steps":[]}]}'
  fx "$A/jobs/7302/logs" '2026-12-09T10:05:00.0000000Z SOLEUR_JUMP_DIAL v=1 holder=web-1 verdict=PASS targets=3 ok=3'
  fx "$A/runs/9301/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7301,"name":"probe","conclusion":"success","steps":[]}]}'
  fx "$A/jobs/7301/logs" "$ARM_PASS"
  dr2_fixtures
  printf -- '--jb2-pr\n600\n--jc-pr\n601\n--since\n2026-12-09T20:00:00Z\n' > "$FX/args"
}
M2=2026-12-10T10:00:00Z
base_post_flip() {
  new_fx base.post-flip; uf_fixtures
  fx pr_600 "$(pr_obj 600 MERGED main feat-jb2 dddd "$M2" 5e2 "$GREEN")"
  fx pr_601 "$(pr_obj 601 OPEN main feat-jc eeee null null "$GREEN")"
  fx "repos/$R/pulls/601/files?per_page=100" "$JC_PATCH"
  fx "repos/$R/compare/main...eeee" '{"status":"ahead","ahead_by":1,"behind_by":0}'
  fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50" "{\"workflow_runs\":[$(run_obj 9501 completed cancelled 5e2 2026-12-10T10:00:10Z 2026-12-10T10:01:00Z),$(run_obj 9502 completed success 5e3 2026-12-10T10:01:10Z 2026-12-10T10:30:00Z)]}"
  fx "$A/runs/9502/jobs?filter=latest&per_page=100" "${JOBS_OK//7001/7502}"
  fx "$A/jobs/7502/logs" '2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=soleur-jump@127.0.0.1: Permission denied (publickey).'
  fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9601 completed success 5e3 2026-12-10T10:40:00Z 2026-12-10T10:45:00Z)]}"
  fx "$A/runs/9601/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7601,"name":"probe","conclusion":"success","steps":[]}]}'
  fx "$A/jobs/7601/logs" '2026-12-10T10:44:00.0000000Z SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS targets=4 ok=4'
  printf -- '--jb2-pr\n600\n--jc-pr\n601\n' > "$FX/args"
}
IVR="$A/workflows/infra-validation.yml/runs?branch=main&event=push&status=completed&per_page=20"
r11_fixtures() { # <sha>: a pr_duplicate run (legs skipped) newer than a run whose leg 1 ran bastion.test.sh
  fx "$IVR" "{\"workflow_runs\":[$(run_obj 9711 completed success "$1" 2026-12-10T11:30:00Z 2026-12-10T11:40:00Z),$(run_obj 9702 completed success "$1" 2026-12-10T11:00:00Z 2026-12-10T11:25:00Z)]}"
  fx "$A/runs/9711/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7711,"name":"deploy-script-tests (1/4)","conclusion":"skipped","steps":[]}]}'
  fx "$A/runs/9702/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7721,"name":"deploy-script-tests (1/4)","conclusion":"success","steps":[]},{"id":7722,"name":"deploy-script-tests (2/4)","conclusion":"success","steps":[]},{"id":7723,"name":"validate","conclusion":"success","steps":[]}]}'
  fx "$A/jobs/7721/logs" '2026-12-10T11:10:00.0000000Z PASS apps/web-platform/infra/bastion-runcmd.test.sh
2026-12-10T11:11:00.0000000Z PASS apps/web-platform/infra/bastion.test.sh'
  fx "$A/jobs/7722/logs" '2026-12-10T11:10:00.0000000Z PASS apps/web-platform/infra/other.test.sh'
}
base_later_act() {
  new_fx base.later-act; bpre1_fixtures
  HB_UP soleur-bastion-prd > "$FX/hb_soleur-bastion-prd"
  fx pr_601 "$(pr_obj 601 OPEN main feat-jc eeee null null "$GREEN")"
  fx "repos/$R/pulls/601/files?per_page=100" "$JC_PATCH"
  fx "repos/$R/compare/main...eeee" '{"status":"ahead","ahead_by":1,"behind_by":0}'
  printf 'EVENT 2026-12-10T11:00:00Z SOLEUR_BASTION_JUMP v=1 role=bastion event=accept\nSOLEUR_JUMP_LOG_VERDICT outcome=jump-use reason=none events=1 holes=0 gaps=0 refused=0 rows=9 since=1 until=1796904000\n' > "$FX/jlog"; echo 4 > "$FX/jlog.rc"
  printf 'name: fixture keeper\non:\n  push:\n    branches: [main]\njobs:\n  k:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo keep\n' > "$FX/root/.github/workflows/jump-drain-keeper.yml"
  fx "$A/workflows/jump-drain-keeper.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9701 completed success 5f1 2026-12-10T11:00:00Z 2026-12-10T11:02:00Z)]}"
  printf 'echo "JUMP"\nh="$(jump_holder_committed "$ROOT")"\n' > "$FX/root/apps/web-platform/infra/bastion.test.sh"
  r11_fixtures "$R11C"
  printf -- '--jc-pr\n601\n' > "$FX/args"
}

# ── running ─────────────────────────────────────────────────────────────────────────────────────────────────
run_sut() { # [args]: OUT, RC (stderr to $FX/err)
  local e=(PATH="$STUB:/usr/bin:/bin" HOME="$WORK" JFP_TEST=1 JFP_ROOT="$FX/root" JFP_NOW="$NOW" JFP_FX="$FX")
  [[ -f "$FX/no_bs_token" ]] || e+=(BS_TOKEN=fixture-token-not-a-secret BETTERSTACK_API_TOKEN_READONLY=fixture-bs-ro-token)
  [[ -f "$FX/no_bsq" ]] || e+=(BETTERSTACK_QUERY_HOST=fixture.invalid BETTERSTACK_QUERY_USERNAME=fixture BETTERSTACK_QUERY_PASSWORD=fixture-pw)
  e+=(CF_API_TOKEN=fixture-broad-cf-token CF_API_TOKEN_ZONE_SETTINGS=fixture-cf-zs CF_API_TOKEN_RULESETS=fixture-cf-rs CF_API_TOKEN_PAGERULES_READ=fixture-cf-pr CF_API_TOKEN_AUDIT=fixture-cf-au CF_API_TOKEN_ANALYTICS_READ=fixture-cf-an CF_ZONE_ID=fixture-cf-zone 'PS4=+fixture-ps4: ')
  [[ -f "$FX/no_cf_cred" ]] || e+=(DOPPLER_PROJECT=soleur DOPPLER_CONFIG=prd_terraform CF_ACCOUNT_ID=00000000000000000000000000000000 CF_TUNNEL_ID=11111111-1111-1111-1111-111111111111 CF_API_TOKEN_TUNNEL_READ=fixture-cf-tunnel-read)
  # #12867 PR 2: every run carries the Sentry fixture values, a canary and fixture temp dirs, so every run proves isolation
  [[ -f "$FX/no_sentry_cred" ]] || e+=(SENTRY_ISSUE_RO_TOKEN=fixture-sentry-ro)
  e+=(SENTRY_ISSUE_RW_TOKEN=fixture-sentry-rw SENTRY_AUTH_TOKEN=fixture-sentry-auth SENTRY_API_TOKEN=fixture-sentry-api
    SENTRY_ACTIONS_RO_TOKEN=fixture-inherited-actions ZZ_CANARY=fixture-canary TMPDIR="$FX/tmp" RUNNER_TEMP="$FX/runner_temp")
  [[ -f "$FX/only_item" ]] && e+=(JFP_ONLY_ITEM="$(cat "$FX/only_item")")
  if [[ -f "$FX/env_extra" ]]; then local x; while IFS= read -r x; do e+=("$x"); done < "$FX/env_extra"; fi   # later entries win in env -i
  mkdir -p "$FX/tmp" "$FX/runner_temp"
  sync_root
  OUT="$(env -i "${e[@]}" "$BASH" "$SUT" "$@" 2> "$FX/err")"; RC=$?
}
act_run() { local a=(); [[ -f "$FX/args" ]] && mapfile -t a < "$FX/args"; run_sut --act "$1" "${a[@]}"; }
res() { sed -n "s/^SOLEUR_JUMP_PREFLIGHT v=1 act=[a-z0-9-]* item=$1 result=\([a-z]*\) evidence=.*/\1/p" <<< "$OUT" | head -n 1; }
evid() { sed -n "s/^SOLEUR_JUMP_PREFLIGHT v=1 act=[a-z0-9-]* item=$1 result=[a-z]* evidence=//p" <<< "$OUT" | head -n 1; }
verdict() { sed -n 's/^SOLEUR_JUMP_PREFLIGHT v=1 act=[a-z0-9-]* verdict=\([A-Z]*\) .*/\1/p' <<< "$OUT"; }
msha() { jq -r .sha "$FX/api/$(key "repos/$R/commits/main")" | cut -c1-10; }   # main's tip as the act read it (sync_root)
counts() { sed -n 's/^SOLEUR_JUMP_PREFLIGHT v=1 act=[a-z0-9-]* verdict=[A-Z]* \(ok=[0-9]* bad=[0-9]* unverified=[0-9]*\)$/\1/p' <<< "$OUT"; }
items() { sed -n 's/^SOLEUR_JUMP_PREFLIGHT v=1 act=[a-z0-9-]* item=\([a-z0-9_]*\) .*/\1/p' <<< "$OUT" | tr '\n' ' '; }
ACTS="jb1-merge|jb1-dispatch|jb2-merge|post-flip|post-flip-after|later-act"
GRAMMAR="^SOLEUR_JUMP_PREFLIGHT v=1 act=($ACTS) (item=[a-z0-9_]+ result=(ok|bad|unverified) evidence=[A-Za-z0-9 .:@=/_+,()-]+|verdict=(GO|STOP) ok=[0-9]+ bad=[0-9]+ unverified=[0-9]+)$"
grammar_ok() { # every stdout line matches, the verdict line is last and once
  [[ -n "$OUT" ]] || return 1
  ! grep -vqE "$GRAMMAR" <<< "$OUT" || return 1
  [[ "$(grep -cE '^SOLEUR_JUMP_PREFLIGHT v=1 act=[a-z0-9-]+ verdict=' <<< "$OUT")" == 1 ]] && grep -qE '^SOLEUR_JUMP_PREFLIGHT v=1 act=[a-z0-9-]+ verdict=(GO|STOP) ' <<< "$(tail -n 1 <<< "$OUT")"
}
fresh() {
  [[ "${ROWS_ON:-0}" == 0 || -n "${ROW_FX:-}" ]] || { printf '[FATAL] a non-row fixture inside a rows batch\n' >&2; exit 2; }
  local b="$WORK/fx.base.$1"; FX="${ROW_FX:-$WORK/fx.row}"; rm -rf "$FX"; cp -a "$b" "$FX"; assert_fixture_dir "$FX"; : > "$FX/calls"; rm -f "$FX/refused"
}
# <act> <item> <want result> <label> <mutation...>: the item reads as wanted, and the act cannot GO
row() {
  local act="$1" it="$2" want="$3" label="$4" n; shift 4
  if [[ "$ROWS_ON" == 1 ]]; then
    n=${#ROW_LABEL[@]}; ROW_LABEL+=("$act: $it $want: $label"); ROW_WANT+=("$want/STOP/1")
    (( n < ROW_JOBS )) || wait -n || true
    ( ROW_FX="$WORK/fx.row.$n"; fresh "$act"; "$@"; act_run "$act"
      printf '%s' "$(res "$it")/$(verdict)/$RC" > "$WORK/rows/$n"; rm -rf "${ROW_FX:?}" ) &
    return
  fi
  fresh "$act"; "$@"; act_run "$act"
  eq "$act: $it $want: $label" "$(res "$it")/$(verdict)/$RC" "$want/STOP/1"
}
# Between rows_begin and rows_end only `row` calls: each runs in its own subshell on its own fixture copy, ROW_JOBS at a
# time, and rows_end judges them in order. A row whose subshell died left no result and fails. OUT, RC and FX are
# unusable after a batch, so a row whose evidence is read next stays outside one.
ROWS_ON=0; ROW_LABEL=(); ROW_WANT=(); ROW_JOBS="$(nproc 2> /dev/null || echo 1)"; (( ROW_JOBS <= 4 )) || ROW_JOBS=4
rows_begin() { ROWS_ON=1; ROW_LABEL=(); ROW_WANT=(); rm -rf "$WORK/rows"; mkdir -p "$WORK/rows"; }
rows_end() {
  local i got
  wait; ROWS_ON=0; OUT="(rows batch)"; RC="batch"; FX="$WORK/no-fixture-after-a-rows-batch"
  for i in "${!ROW_LABEL[@]}"; do
    got="(the row's subshell left no result)"; [[ ! -f "$WORK/rows/$i" ]] || got="$(< "$WORK/rows/$i")"
    eq "${ROW_LABEL[i]}" "$got" "${ROW_WANT[i]}"
  done
}
all_ok() { # <act> <want verdict> <want rc> <want counts> <want items>
  fresh "$1"; act_run "$1"
  eq "$1: the all-ok fixture reads $2 (rc $3)" "$(verdict)/$RC" "$2/$3"
  eq "$1: counts" "$(counts)" "$4"
  eq "$1: the item set is the plan's list for the act" "$(items)" "$5"
  ok "$1: every line matches the grammar (no stray output)" "$(grammar_ok; echo $?)"
  ok "$1: no mutating or unknown gh call" "$([[ ! -s "$FX/refused" ]]; echo $?)"
  # a newest-run or total_count read is per_page=1: --paginate there walks every page of the workflow's history
  ok "$1: no --paginate on a first-page (per_page=1) read" "$(! grep -qE -- '--paginate .*per_page=1([^0-9]|$)' "$FX/calls"; echo $?)"
}

base_jb1_merge; base_jb1_dispatch; base_jb2_merge; base_post_flip; base_later_act
rm -rf "$WORK/fx.base.post-flip-after"; cp -a "$WORK/fx.base.post-flip" "$WORK/fx.base.post-flip-after"

echo "=== all-ok per act ==="
JB1M_ITEMS="base_check weekdays outage_episode b_pre_1 b_pre_4c revert_branch_green "
JB1D_ITEMS="jb1_merged post_merge_push_apply revert_on_main_green b_pre_4c f7_no_inflight "
JB2_ITEMS="base_check weekdays outage_episode b_pre_1 b_pre_4c rc3 f7_no_inflight dr2 uf_a_before uf_b_before uf_c_before b_pre_4a c4_12880 arm_pass staleness_tuple guard2_green zero_drift connector_census c2_refusal_cited r12_tunnel_write "
POST_ITEMS="during_read jc_green uf_a_during uf_c_during "
POSTA_ITEMS="uf_d uf_b_during uf_a_after uf_b_after uf_c_after "
LATER_ITEMS="jc_green jlog_flowing b_pre_4c r12_tunnel_write keeper_green r11_lock_row "
all_ok jb1-merge GO 0 "ok=6 bad=0 unverified=0" "$JB1M_ITEMS"
all_ok jb1-dispatch GO 0 "ok=5 bad=0 unverified=0" "$JB1D_ITEMS"
all_ok jb2-merge GO 0 "ok=20 bad=0 unverified=0" "$JB2_ITEMS"
all_ok post-flip GO 0 "ok=4 bad=0 unverified=0" "$POST_ITEMS"
all_ok post-flip-after GO 0 "ok=5 bad=0 unverified=0" "$POSTA_ITEMS"
all_ok later-act GO 0 "ok=6 bad=0 unverified=0" "$LATER_ITEMS"
fresh jb1-merge; act_run jb1-merge
eq "jb1-merge: base_check evidence counts the window" "$(evid base_check | grep -oE 'n=[0-9]+ red=[0-9]+')" "n=51 red=2"
ok "jb1-merge: the rehearsal read covers the apply-web-platform-infra dispatch runs too" "$(grep -q 'apply-web-platform-infra.yml/runs?per_page=100&event=workflow_dispatch&created=' "$FX/calls"; echo $?)"
ok "jb1-merge: the window starts at 2026-12-02T01:41:49Z" "$(grep -q 'infra-validation.yml/runs?per_page=100&created=2026-12-02T01:41:49Z\.\.' "$FX/calls"; echo $?)"

echo "=== jb1-merge: each item bad, each item unreadable ==="
m_reh_open() { reh_std 10800 A no; }
m_reh_6days() { reh_reset; series 50 8640; reh_flush; }
m_reh_noarch() { reh_std 10800 F; }
m_ssh_skipped() { fx "$A/runs/9001/jobs?filter=latest&per_page=100" "$(jq -c '.jobs[0].steps[1].conclusion = "skipped"' <<< "$JOBS_OK")"; }
m_release_red() { fx "$A/workflows/web-platform-release.yml/runs?branch=main&event=push&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9002 completed failure 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:30:00Z)]}"; }
m_hb_paused() { printf 'name=soleur-bastion-prd id=101 paused=true status=paused period=60 grace=480\n' > "$FX/hb_soleur-bastion-prd"; }
m_revert_red() { fx pr_501 "$(pr_obj 501 OPEN feat-jb1 revert-jb1 bbbb null null "$RED")"; }
m_revert_pending() { fx pr_501 "$(pr_obj 501 OPEN feat-jb1 revert-jb1 bbbb null null "$PENDING")"; }
m_runs_err() { fxrc "$A/workflows/infra-validation.yml/runs?per_page=100"; }
m_log_err() { fxrc "$A/jobs/50003/logs"; }
m_jobs_empty() { fx "$A/runs/1003/jobs?filter=all&per_page=100" ''; }
m_apply_err() { fxrc "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&status=completed&per_page=20"; }
m_apply_none() { fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&status=completed&per_page=20" '{"workflow_runs":[]}'; }
m_no_token() { touch "$FX/no_bs_token"; }
m_hb_err() { echo 1 > "$FX/hb_soleur-bastion-prd.rc"; }
m_hb_garbage() { echo 'something else' > "$FX/hb_soleur-bastion-prd"; }
m_drop_flag() { sed -i "/^--$1\$/,+1d" "$FX/args"; }
m_pr_err() { fxrc "pr_$1"; }
rows_begin
row jb1-merge base_check bad "the latest execution is red (an open episode)" m_reh_open
row jb1-merge weekdays bad "six weekdays" m_reh_6days
row jb1-merge outage_episode bad "the only episode's reds do not log the archive probe failing" m_reh_noarch
row jb1-merge b_pre_1 bad "the SSH stage was skipped" m_ssh_skipped
row jb1-merge b_pre_1 bad "the web-platform release is red" m_release_red
row jb1-merge b_pre_4c bad "the monitor is paused" m_hb_paused
row jb1-merge revert_branch_green bad "a red check" m_revert_red
row jb1-merge revert_branch_green unverified "a pending check" m_revert_pending
for it in base_check weekdays outage_episode; do
  row jb1-merge "$it" unverified "the runs list is unreadable" m_runs_err
  row jb1-merge "$it" unverified "one job log is unreadable" m_log_err
  row jb1-merge "$it" unverified "one run's jobs read is empty" m_jobs_empty
done
row jb1-merge b_pre_1 unverified "the push-apply list is unreadable" m_apply_err
row jb1-merge b_pre_1 unverified "no push-apply run on main" m_apply_none
row jb1-merge b_pre_4c unverified "no Better Stack token in the environment" m_no_token
row jb1-merge b_pre_4c unverified "the status read fails" m_hb_err
row jb1-merge b_pre_4c unverified "the status read prints no status line" m_hb_garbage
row jb1-merge revert_branch_green unverified "--revert-pr missing" m_drop_flag revert-pr
row jb1-merge revert_branch_green unverified "the PR read fails" m_pr_err 501
rows_end

echo "=== base check boundaries ==="
brow() { # <label> <want base_check> <mutation...>
  local label="$1" want="$2"; shift 2
  fresh jb1-merge; "$@"; act_run jb1-merge
  eq "base_check: $label" "$(res base_check)" "$want"
}
b_n() { reh_reset; series "$1" 12600; reh_flush; }
b_rate() { # <n> <reds>: isolated FAIL reds at every 9th execution, latest green
  local n="$1" r="$2" i k=0 step=6000; reh_reset
  for ((i = 0; i < n; i++)); do if (( k < r && i % 9 == 4 )); then ex $((BASE + i * step)) F; k=$((k + 1)); else ex $((BASE + i * step)) G; fi; done
  reh_flush
}
b_skips() { # 50 executions, 5 isolated SKIP verdicts (a green job conclusion)
  local i; reh_reset; for ((i = 0; i < 50; i++)); do if (( i % 9 == 4 && i < 45 )); then ex $((BASE + i * 12600)) S; else ex $((BASE + i * 12600)) G; fi; done; reh_flush
}
b_noverdict() { local i; reh_reset; for ((i = 0; i < 50; i++)); do if (( i % 9 == 4 && i < 45 )); then ex $((BASE + i * 12600)) N; else ex $((BASE + i * 12600)) G; fi; done; reh_flush; }
b_dup() { # <unique n>: plus a re-listed copy of one job (same run_id, same started_at, another job id)
  reh_reset; series "$1" 12600
  ex "$BASE" G 1001 59999; reh_flush
}
b_prewindow() { reh_reset; series 49 12600; ex "$(ep 2026-12-01T20:00:00Z)" G; reh_flush; }
brow "49 executions is bad" bad b_n 49
brow "50 executions is ok" ok b_n 50
brow "9.9% gate-red (10 of 101) is ok" ok b_rate 101 10
brow "10% gate-red (10 of 100) is bad" bad b_rate 100 10
brow "an episode of exactly 4 h is ok" ok reh_std 14400
brow "an episode of 4 h + 1 s is bad" bad reh_std 14401
brow "an open episode is bad" bad reh_std 10800 A no
brow "SKIP counts as gate-red (5 of 50 is 10%)" bad b_skips
brow "a green job with no verdict line counts as gate-red" bad b_noverdict
brow "a duplicate (run_id, started_at) job counts once (49 + 1 copy is 49)" bad b_dup 49
fresh jb1-merge; b_dup 50; act_run jb1-merge
eq "base_check: 50 + 1 copy counts 50" "$(res base_check)/$(evid base_check | grep -oE 'n=[0-9]+')" "ok/n=50"
brow "an execution started before 2026-12-02T01:41:49Z is not counted (49 + 1 early)" bad b_prewindow
fresh jb1-merge; reh_std 14400; act_run jb1-merge
eq "outage_episode: an archive episode of exactly 4 h qualifies" "$(res outage_episode)" "ok"
fresh jb1-merge; reh_std 14401; act_run jb1-merge
eq "outage_episode: an archive episode of 4 h + 1 s does not" "$(res outage_episode)" "bad"
fresh jb1-merge; reh_std 10800 A no; act_run jb1-merge
eq "outage_episode: an open episode has not ended" "$(res outage_episode)" "bad"

echo "=== weekdays ==="
fresh jb1-merge; reh_reset; series 50 8640; reh_flush; act_run jb1-merge
eq "weekdays: 6 distinct UTC weekdays is bad" "$(res weekdays)/$(evid weekdays | grep -oE 'weekdays=[0-9]+')" "bad/weekdays=134567"
fresh jb1-merge; reh_reset; series 50 12600; reh_flush; act_run jb1-merge
eq "weekdays: 7 distinct UTC weekdays is ok" "$(res weekdays)/$(evid weekdays | grep -oE 'weekdays=[0-9]+')" "ok/weekdays=1234567"

echo "=== jb1-dispatch: each item bad, each item unreadable ==="
m_jb1_open() { fx pr_500 "$(pr_obj 500 OPEN main feat-jb1 "$JB1H" null null "$GREEN")"; }
m_jumpup_mismatch() { fx "$A/jobs/7101/logs" '2026-12-10T08:05:00.0000000Z jump_up attempt=6 reason=hostkey_mismatch holder=web-1'; }
m_jumpup_bastion() { fx "$A/jobs/7101/logs" '2026-12-10T08:05:00.0000000Z jump_up attempt=1 reason=ok holder=bastion'; }
m_no_push_run() { fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50" '{"workflow_runs":[]}'; fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&per_page=50" '{"workflow_runs":[]}'; }
m_push_running() { fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50" "{\"workflow_runs\":[$(run_obj 9101 in_progress null $SQ 2026-12-10T08:00:30Z 2026-12-10T08:40:00Z)]}"; }
m_push_err() { fxrc "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50"; }
m_push_log_err() { fxrc "$A/jobs/7101/logs"; }
m_rev_behind() { fx "repos/$R/compare/$SQ...bbbb" '{"status":"diverged","ahead_by":1,"behind_by":2}'; }
m_rev_base() { fx pr_501 "$(pr_obj 501 OPEN feat-jb1 revert-jb1 bbbb null null "$GREEN")"; }
m_cmp_err() { fxrc "repos/$R/compare/$SQ...bbbb"; }
m_f7_busy() { fx "$A/workflows/jump-dial-probe.yml/runs?status=in_progress&per_page=1" '{"total_count":1,"workflow_runs":[{"id":1}]}'; }
m_f7_err() { fxrc "$A/workflows/apply-web-platform-infra.yml/runs?status=waiting&per_page=1"; }
m_f7_empty() { rm -f "$FX"/root/.github/workflows/*.yml; }
rows_begin
row jb1-dispatch jb1_merged bad "the J-b1 PR is still open" m_jb1_open
row jb1-dispatch post_merge_push_apply bad "the push-apply's up-check reads hostkey_mismatch" m_jumpup_mismatch
row jb1-dispatch post_merge_push_apply bad "the up-check names a holder other than web-1" m_jumpup_bastion
row jb1-dispatch revert_on_main_green bad "the revert is not rebuilt on the squash" m_rev_behind
row jb1-dispatch revert_on_main_green bad "the revert's base is not main" m_rev_base
row jb1-dispatch revert_on_main_green bad "a red check" m_revert_red
row jb1-dispatch b_pre_4c bad "the monitor is paused" m_hb_paused
row jb1-dispatch f7_no_inflight bad "an F7 run is in progress" m_f7_busy
row jb1-dispatch jb1_merged unverified "--jb1-pr missing" m_drop_flag jb1-pr
row jb1-dispatch jb1_merged unverified "the PR read fails" m_pr_err 500
row jb1-dispatch post_merge_push_apply unverified "--jb1-pr missing" m_drop_flag jb1-pr
row jb1-dispatch post_merge_push_apply unverified "no push-apply and no later bridge run yet" m_no_push_run
row jb1-dispatch post_merge_push_apply unverified "the push-apply is still running" m_push_running
row jb1-dispatch post_merge_push_apply unverified "the runs list is unreadable" m_push_err
row jb1-dispatch post_merge_push_apply unverified "the job log is unreadable" m_push_log_err
row jb1-dispatch revert_on_main_green unverified "--revert-pr missing" m_drop_flag revert-pr
row jb1-dispatch revert_on_main_green unverified "the compare read fails" m_cmp_err
row jb1-dispatch b_pre_4c unverified "no Better Stack token" m_no_token
row jb1-dispatch f7_no_inflight unverified "one in-flight read fails" m_f7_err
row jb1-dispatch f7_no_inflight unverified "the derived F7 set is empty" m_f7_empty
rows_end
fresh jb1-dispatch
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50" '{"workflow_runs":[]}'
fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&per_page=50" "{\"workflow_runs\":[$(run_obj 9801 completed failure $SQ 2026-12-10T08:30:00Z 2026-12-10T08:35:00Z)]}"
fx "$A/runs/9801/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7801,"name":"probe","conclusion":"failure","steps":[]}]}'
fx "$A/jobs/7801/logs" '2026-12-10T08:31:00.0000000Z jump_up attempt=1 reason=ok holder=web-1 kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x'
act_run jb1-dispatch
eq "post_merge_push_apply: with no push-apply, the first bridge run after the squash is read (U3)" "$(res post_merge_push_apply)" "ok"

echo "=== jb2-merge: each item bad, each item unreadable ==="
m_jc_closed() { fx pr_601 "$(pr_obj 601 CLOSED feat-jb2 feat-jc eeee null null "$GREEN")"; }
m_jc_unstacked() { fx pr_601 "$(pr_obj 601 OPEN main feat-jc eeee null null "$GREEN")"; }
m_jc_noweb1() { fx "repos/$R/pulls/601/files?per_page=100" '[{"filename":"README.md","patch":"+x"}]'; }
m_jc_files_err() { fxrc "repos/$R/pulls/601/files?per_page=100"; }
m_hb_gd_down() { printf 'name=soleur-git-data-prd id=102 paused=false status=down period=60 grace=480\n' > "$FX/hb_soleur-git-data-prd"; }
m_ufb_zero() { printf 'host=web-1 host_verdict=ZERO_MARKERS_WITH_SESSIONS markers=0\nverdict=ZERO_MARKERS_WITH_SESSIONS exit=1 since=x\n' > "$FX/ufb"; echo 1 > "$FX/ufb.rc"; }
m_ufb_nosess() { printf 'verdict=NO_SESSIONS exit=4 since=x\n' > "$FX/ufb"; echo 4 > "$FX/ufb.rc"; }
m_ufb_unclean() { printf 'verdict=READ_UNCLEAN exit=2 since=x\n' > "$FX/ufb"; echo 2 > "$FX/ufb.rc"; }
m_ufc_hit() { printf '{"dt":"2026-12-10 11:00:00.000000","raw":"{\\"CONTAINER_NAME\\":\\"soleur-web-platform\\",\\"_SYSTEMD_UNIT\\":\\"docker.service\\",\\"message\\":\\"git-data replication shed\\"}"}\n' > "$FX/bsq_$(bsq_file 'git-data replication shed')"; }
m_ufc_overlay_other() { printf '{"dt":"2026-12-10 11:00:00.000000","raw":"{\\"CONTAINER_NAME\\":\\"soleur-web-platform\\",\\"_SYSTEMD_UNIT\\":\\"docker.service\\",\\"op\\":\\"clone\\",\\"message\\":\\"ensure-workspace-repo silent fallback\\"}"}\n' > "$FX/bsq_$(bsq_file 'ensure-workspace-repo silent fallback')"; }
m_ufc_overlay_hit() { printf '{"dt":"2026-12-10 11:00:00.000000","raw":"{\\"CONTAINER_NAME\\":\\"soleur-web-platform\\",\\"_SYSTEMD_UNIT\\":\\"docker.service\\",\\"op\\":\\"git-data-overlay\\",\\"message\\":\\"ensure-workspace-repo silent fallback\\"}"}\n' > "$FX/bsq_$(bsq_file 'ensure-workspace-repo silent fallback')"; }
m_ufc_stale() { local t; t="$(date -u -d "@$((NOW - 600))" '+%Y-%m-%d %H:%M:%S').000000"; printf '{"dt":"%s","raw":"{\\"CONTAINER_NAME\\":\\"soleur-web-platform\\",\\"_SYSTEMD_UNIT\\":\\"docker.service\\",\\"host_name\\":\\"web-1\\"}"}\n' "$t" > "$FX/bsq_$(bsq_file 'agent_sessions_live=')"; }
m_ufc_control_empty() { : > "$FX/bsq_$(bsq_file 'agent_sessions_live=')"; }
m_ufc_err() { echo 1 > "$FX/bsq_$(bsq_file 'git-data replication refused').rc"; }
# A row the web-platform container did not write (no journald container stamp): a `logger` sender quoting the phrase.
m_ufc_hit_foreign() { printf '{"dt":"2026-12-10 11:00:00.000000","raw":"{\\"message\\":\\"git-data replication shed\\"}"}\n' > "$FX/bsq_$(bsq_file 'git-data replication shed')"; }
m_ufc_hit_canary() { printf '{"dt":"2026-12-10 11:00:00.000000","raw":"{\\"CONTAINER_NAME\\":\\"soleur-web-platform-canary\\",\\"_SYSTEMD_UNIT\\":\\"docker.service\\",\\"message\\":\\"git-data replication shed\\"}"}\n' > "$FX/bsq_$(bsq_file 'git-data replication shed')"; }
m_ufc_control_foreign() { local t; t="$(date -u -d "@$((NOW - 30))" '+%Y-%m-%d %H:%M:%S').000000"; printf '{"dt":"%s","raw":"{\\"host_name\\":\\"soleur-web-platform\\",\\"message\\":\\"agent_sessions_live=0\\"}"}\n{"dt":"%s","raw":"{\\"host_name\\":\\"soleur-web-2\\",\\"message\\":\\"agent_sessions_live=0\\"}"}\n' "$t" "$t" > "$FX/bsq_$(bsq_file 'agent_sessions_live=')"; }
m_no_bsq() { touch "$FX/no_bsq"; }
m_ufb_err() { echo 64 > "$FX/ufb.rc"; : > "$FX/ufb"; }
m_13116_merged() { fx graphql_13116 '{"data":{"repository":{"issueOrPullRequest":{"__typename":"Issue","state":"CLOSED","closedByPullRequestsReferences":{"nodes":[{"number":13999,"merged":true}]}}}}}'; }
m_arm_fail() { fx "$A/jobs/7301/logs" '2026-12-08T10:05:00.0000000Z SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=FAIL reason=bastion_refused hops=3 targets=3 ok=0'; }
m_arm_none() { fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9302 completed success 5c2 2026-12-09T10:00:00Z 2026-12-09T10:06:00Z)]}"; }
m_jb2_red() { fx pr_600 "$(pr_obj 600 OPEN main feat-jb2 dddd null null "$RED")"; }
m_drift_red() { fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9001 completed failure 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z)]}"; }
m_drift_plan_skip() { fx "$A/runs/9001/jobs?filter=latest&per_page=100" "$(jq -c '.jobs[0].steps[2].conclusion = "skipped"' <<< "$JOBS_OK")"; }
m_drift_planned_changes() { fx "$A/jobs/7001/logs" $'2026-12-10T09:10:00.0000000Z Plan: 1 to add, 0 to change, 0 to destroy.\n2026-12-10T09:35:00.0000000Z No changes. Your infrastructure matches the configuration.'; }
m_drift_plan_with_two_nc() { fx "$A/jobs/7001/logs" $'2026-12-10T09:10:00.0000000Z No changes. Your infrastructure matches the configuration.\n2026-12-10T09:20:00.0000000Z Plan: 1 to add, 0 to change, 0 to destroy.\n2026-12-10T09:35:00.0000000Z No changes. Your infrastructure matches the configuration.'; }
m_drift_one_nochanges() { fx "$A/jobs/7001/logs" '2026-12-10T09:10:00.0000000Z No changes. Your infrastructure matches the configuration.'; }
m_drift_three_nochanges() { fx "$A/jobs/7001/logs" $'2026-12-10T09:10:00.0000000Z No changes. Your infrastructure matches the configuration.\n2026-12-10T09:20:00.0000000Z No changes. Your infrastructure matches the configuration.\n2026-12-10T09:35:00.0000000Z No changes. Your infrastructure matches the configuration.'; }
m_drift_nonhex_sha() { fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9001 completed success HEAD 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z)]}"; }
m_drift_stale() { fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9001 completed success 5a5a 2026-12-09T09:00:00Z 2026-12-09T09:40:00Z)]}"; }
m_drift_future() { fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9001 completed success 5a5a 2026-12-10T12:00:00Z 2026-12-10T12:05:00Z)]}"; }
m_drift_infra_diff() {
  local prev; prev="$(snap)"
  fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9001 completed success "$prev" 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z)]}"
  printf '# post-apply infra edit\n' >> "$FX/root/apps/web-platform/infra/bastion.test.sh"
}
m_drift_excluded_diff() {
  local prev; prev="$(snap)"
  fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9001 completed success "$prev" 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z)]}"
  mkdir -p "$FX/root/apps/web-platform/infra/rung2-rehearsal"
  printf '# excluded rehearsal path\n' > "$FX/root/apps/web-platform/infra/rung2-rehearsal/note.txt"
}
m_drift_unknown_sha() { fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9001 completed success deadbeefdeadbeefdeadbeefdeadbeefdeadbeef 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z)]}"; }
m_drift_log_err() { fxrc "$A/jobs/7001/logs"; }
m_c2_uncalled() { sed -i '/ci_key_rotation_gate/d' "$FX/root/.github/workflows/apply-web-platform-infra.yml"; }
m_c2_absent() { rm -f "$FX/root/tests/scripts/lib/jump-holder-gate.sh"; }
m_tunnel_red() { fx "$A/runs/9001/jobs?filter=latest&per_page=100" "$(jq -c '.jobs[0].steps[0].conclusion = "failure"' <<< "$JOBS_OK")"; }
m_gql_err() { fxrc "graphql_$1"; }
rows_begin
row jb2-merge base_check bad "an open episode" m_reh_open
row jb2-merge weekdays bad "six weekdays" m_reh_6days
row jb2-merge outage_episode bad "no archive-outage episode" m_reh_noarch
row jb2-merge b_pre_1 bad "the SSH stage was skipped" m_ssh_skipped
row jb2-merge b_pre_4c bad "the monitor is paused" m_hb_paused
row jb2-merge rc3 bad "J-c is closed" m_jc_closed
row jb2-merge rc3 bad "J-c is not stacked on J-b2" m_jc_unstacked
row jb2-merge rc3 bad "J-c's diff does not set web-1" m_jc_noweb1
row jb2-merge f7_no_inflight bad "an F7 run is in progress" m_f7_busy
row jb2-merge uf_a_before bad "a git-data monitor is down" m_hb_gd_down
row jb2-merge uf_b_before bad "ZERO_MARKERS_WITH_SESSIONS" m_ufb_zero
row jb2-merge uf_c_before bad "a replication-shed row" m_ufc_hit
row jb2-merge uf_c_before bad "a replication-shed row from the canary container" m_ufc_hit_canary
row jb2-merge uf_c_before bad "an overlay fallback row with op=git-data-overlay" m_ufc_overlay_hit
row jb2-merge arm_pass bad "the newest rehearsal verdict is FAIL" m_arm_fail
row jb2-merge guard2_green bad "J-b2 has a red check" m_jb2_red
row jb2-merge zero_drift bad "the latest push-apply run concluded failure" m_drift_red
row jb2-merge zero_drift bad "the non-SSH allow-list plan step was skipped" m_drift_plan_skip
row jb2-merge zero_drift bad "the tunnel apply step failed" m_tunnel_red
row jb2-merge zero_drift bad "the SSH apply step was skipped" m_ssh_skipped
row jb2-merge zero_drift bad "the push-apply log planned changes" m_drift_planned_changes
row jb2-merge zero_drift bad "the push-apply log planned changes alongside 2 No changes lines" m_drift_plan_with_two_nc
row jb2-merge zero_drift bad "the push-apply log has only 1 No changes line" m_drift_one_nochanges
row jb2-merge zero_drift bad "the push-apply log has 3 No changes lines" m_drift_three_nochanges
row jb2-merge zero_drift bad "the push-apply run is older than 24 h" m_drift_stale
row jb2-merge zero_drift bad "an infra path changed after the push-apply sha" m_drift_infra_diff
row jb2-merge c2_refusal_cited bad "the gate is defined but the apply workflow does not call it" m_c2_uncalled
row jb2-merge r12_tunnel_write bad "the tunnel write failed" m_tunnel_red
rows_end
fresh jb2-merge; m_ufc_overlay_other; act_run jb2-merge
eq "uf_c_before: an overlay fallback row of another op is not counted" "$(res uf_c_before)" "ok"
fresh jb2-merge; m_ufc_hit_foreign; act_run jb2-merge
eq "uf_c_before: a phrase row the web-platform container did not write is not counted" "$(res uf_c_before)" "ok"
rows_begin
row jb2-merge base_check unverified "the runs list is unreadable" m_runs_err
row jb2-merge b_pre_1 unverified "the push-apply list is unreadable" m_apply_err
row jb2-merge b_pre_4c unverified "no Better Stack token" m_no_token
row jb2-merge rc3 unverified "--jc-pr missing" m_drop_flag jc-pr
row jb2-merge rc3 unverified "the J-c files read fails" m_jc_files_err
row jb2-merge f7_no_inflight unverified "one in-flight read fails" m_f7_err
row jb2-merge uf_a_before unverified "no Better Stack token" m_no_token
row jb2-merge uf_b_before unverified "--since missing (the owner-attested session start)" m_drop_flag since
row jb2-merge uf_b_before unverified "NO_SESSIONS holds" m_ufb_nosess
row jb2-merge uf_b_before unverified "READ_UNCLEAN holds" m_ufb_unclean
row jb2-merge uf_b_before unverified "the reader fails with no verdict" m_ufb_err
row jb2-merge uf_b_before unverified "no Better Stack query credentials" m_no_bsq
row jb2-merge uf_c_before unverified "no Better Stack query credentials" m_no_bsq
row jb2-merge uf_c_before unverified "the control read is stale" m_ufc_stale
row jb2-merge uf_c_before unverified "the control read is empty" m_ufc_control_empty
row jb2-merge uf_c_before unverified "the control rows carry no web-platform container stamp" m_ufc_control_foreign
row jb2-merge uf_c_before unverified "a phrase read fails" m_ufc_err
row jb2-merge b_pre_4a unverified "a PR closing #13116 merged (its DR-1 call is cited by hand)" m_13116_merged
row jb2-merge b_pre_4a unverified "the read fails" m_gql_err 13116
row jb2-merge c4_12880 unverified "the read fails" m_gql_err 12880
row jb2-merge arm_pass unverified "no rehearsal verdict in the last 7 days" m_arm_none
row jb2-merge guard2_green unverified "--jb2-pr missing" m_drop_flag jb2-pr
row jb2-merge zero_drift unverified "the push-apply logs are unreadable" m_drift_log_err
row jb2-merge zero_drift unverified "the push-apply sha is absent from the local clone" m_drift_unknown_sha
row jb2-merge zero_drift unverified "the push-apply sha is a non-40-hex revspec (HEAD)" m_drift_nonhex_sha
row jb2-merge zero_drift unverified "the push-apply updated_at is in the future" m_drift_future
row jb2-merge c2_refusal_cited unverified "the gate library is absent" m_c2_absent
row jb2-merge r12_tunnel_write unverified "the push-apply list is unreadable" m_apply_err
rows_end

echo "=== post-flip: each item bad, each item unreadable ==="
m_during_ssh_skip() { fx "$A/runs/9502/jobs?filter=latest&per_page=100" "$(jq -c '.jobs[0].steps[1].conclusion = "skipped"' <<< "${JOBS_OK//7001/7502}")"; }
m_during_web1() { fx "$A/jobs/7502/logs" '2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=web-1'; }
m_jc_behind() { fx "repos/$R/compare/main...eeee" '{"status":"diverged","ahead_by":1,"behind_by":3}'; }
m_ufd_fail() { fx "$A/jobs/7601/logs" '2026-12-10T10:44:00.0000000Z SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=FAIL targets=4 ok=3'; }
m_ufd_none() { fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&status=completed&per_page=20" '{"workflow_runs":[]}'; }
m_hb_gd_err() { echo 1 > "$FX/hb_soleur-git-data-host-prd.rc"; }
m_early() { NOW_SAVE="$NOW"; NOW="$(ep 2026-12-10T11:00:00Z)"; }
m_late() { NOW_SAVE="$NOW"; NOW="$(ep 2026-12-10T14:31:00Z)"; }
m_jb2_err() { fxrc pr_600; }
rows_begin
row post-flip during_read bad "the SSH stage was skipped" m_during_ssh_skip
row post-flip during_read bad "the up-check names web-1" m_during_web1
row post-flip jc_green bad "J-c is behind main" m_jc_behind
row post-flip jc_green bad "J-c's diff does not set web-1" m_jc_noweb1
rows_end
m_revert_red_jc() { fx pr_601 "$(pr_obj 601 OPEN main feat-jc eeee null null "$RED")"; }
rows_begin
row post-flip jc_green bad "J-c has a red check" m_revert_red_jc
row post-flip-after uf_d bad "UF-d FAIL" m_ufd_fail
row post-flip uf_a_during bad "a git-data monitor is down" m_hb_gd_down
row post-flip-after uf_b_during bad "ZERO_MARKERS_WITH_SESSIONS" m_ufb_zero
row post-flip uf_c_during bad "a replication-shed row" m_ufc_hit
row post-flip-after uf_a_after bad "a git-data monitor is down" m_hb_gd_down
row post-flip-after uf_c_after bad "a replication-shed row" m_ufc_hit
row post-flip-after uf_b_after bad "ZERO_MARKERS_WITH_SESSIONS" m_ufb_zero
row post-flip-after uf_d unverified "--jb2-pr missing" m_drop_flag jb2-pr
row post-flip uf_a_during unverified "the status read fails" m_hb_gd_err
row post-flip uf_c_during unverified "a phrase read fails" m_ufc_err
row post-flip during_read unverified "--jb2-pr missing" m_drop_flag jb2-pr
row post-flip during_read unverified "the J-b2 read fails" m_jb2_err
rows_end
m_push_running_post() { fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50" "{\"workflow_runs\":[$(run_obj 9502 in_progress null 5e3 2026-12-10T10:01:10Z 2026-12-10T10:30:00Z)]}"; }
rows_begin
row post-flip during_read unverified "the push-apply is still running" m_push_running_post
row post-flip jc_green unverified "--jc-pr missing" m_drop_flag jc-pr
row post-flip-after uf_d unverified "no probe run since the flip" m_ufd_none
row post-flip uf_a_during unverified "no Better Stack token" m_no_token
row post-flip-after uf_b_during unverified "NO_SESSIONS holds" m_ufb_nosess
row post-flip uf_c_during unverified "no Better Stack query credentials" m_no_bsq
row post-flip-after uf_a_after unverified "UF-d not PASS yet" m_ufd_none
row post-flip-after uf_b_after unverified "UF-d not PASS yet" m_ufd_none
row post-flip-after uf_c_after unverified "UF-d not PASS yet" m_ufd_none
row post-flip-after uf_a_after unverified "earlier than during PASS + 60 min" m_early
NOW="${NOW_SAVE:-$NOW}"
row post-flip-after uf_c_after unverified "later than during PASS + 4 h (not taken in time)" m_late
rows_end
NOW="${NOW_SAVE:-$NOW}"

echo "=== later-act: each item bad, each item unreadable ==="
m_jlog_stale() { printf 'SOLEUR_JUMP_LOG_VERDICT outcome=not-flowing reason=stale events=0 holes=0 gaps=0 refused=0 rows=3 since=1 until=1796904000\n' > "$FX/jlog"; echo 2 > "$FX/jlog.rc"; }
m_jlog_noverdict() { printf 'SOLEUR_JUMP_LOG_VERDICT outcome=no-verdict reason=query-failed\n' > "$FX/jlog"; echo 3 > "$FX/jlog.rc"; }
m_keeper_red() { fx "$A/workflows/jump-drain-keeper.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9701 completed failure 5f1 2026-12-10T11:00:00Z 2026-12-10T11:02:00Z)]}"; }
m_keeper_absent() { rm -f "$FX/root/.github/workflows/jump-drain-keeper.yml"; }
m_keeper_err() { fxrc "$A/workflows/jump-drain-keeper.yml/runs?branch=main&status=completed&per_page=20"; }
m_r11_red() { fx "$A/jobs/7721/logs" '2026-12-10T11:11:00.0000000Z RED  apps/web-platform/infra/bastion.test.sh'; }
m_r11_absent() { r11_fixtures "$R11N"; }
m_jc_err() { fxrc pr_601; }
rows_begin
row later-act jc_green bad "J-c is behind main" m_jc_behind
row later-act jlog_flowing bad "J-log is stale" m_jlog_stale
row later-act b_pre_4c bad "the monitor is paused" m_hb_paused
row later-act r12_tunnel_write bad "the tunnel write failed" m_tunnel_red
row later-act keeper_green bad "the keeper's latest run is red" m_keeper_red
row later-act r11_lock_row bad "bastion.test.sh is RED in infra-validation's deploy-script-tests on main" m_r11_red
row later-act jc_green unverified "the J-c read fails" m_jc_err
row later-act jlog_flowing unverified "the reader returns no verdict" m_jlog_noverdict
row later-act jlog_flowing unverified "no Better Stack query credentials" m_no_bsq
row later-act b_pre_4c unverified "no Better Stack token" m_no_token
row later-act r12_tunnel_write unverified "no push-apply run on main" m_apply_none
row later-act keeper_green unverified "the keeper workflow does not exist yet" m_keeper_absent
row later-act keeper_green unverified "the keeper runs read fails" m_keeper_err
row later-act r11_lock_row unverified "the R11 freeze row does not exist yet" m_r11_absent
rows_end

echo "=== the revert's patch-id (git patch-id --verbatim) ==="
m_rev_same() { fx prdiff_501 "$FWD_DIFF"; }
m_rev_other() { fx prdiff_501 "${REV_DIFF/+keep/+kept}"; }
m_prdiff_err() { fxrc "prdiff_$1"; }
m_mb_err() { fxrc "repos/$R/compare/main...$JB1H"; }
m_no_clone() { rm -rf "$FX/root/.git"; }
m_witness_off() { fx prdiff_500 "${FWD_DIFF/+n2/+n3}"; }
rows_begin
row jb1-merge revert_branch_green bad "the revert's diff is J-b1's own diff, not its inverse" m_rev_same
row jb1-merge revert_branch_green bad "the revert's diff differs by one line" m_rev_other
row jb1-merge revert_branch_green unverified "the revert's diff read fails" m_prdiff_err 501
row jb1-merge revert_branch_green unverified "J-b1's diff read fails" m_prdiff_err 500
row jb1-merge revert_branch_green unverified "the merge base read fails" m_mb_err
row jb1-merge revert_branch_green unverified "the commits are not in the local clone" m_no_clone
row jb1-merge revert_branch_green unverified "the local pair does not reproduce J-b1's PR diff" m_witness_off
row jb1-merge revert_branch_green unverified "--jb1-pr missing (no diff to invert)" m_drop_flag jb1-pr
rows_end
row jb1-dispatch revert_on_main_green bad "the revert's diff is not git revert of the squash" m_rev_other
ok "jb1-dispatch: a patch-id mismatch names the context false STOP (rebuild the revert on main)" "$(grep -q 'rebuild the revert on main' <<< "$(evid revert_on_main_green)"; echo $?)"
rows_begin
row jb1-dispatch revert_on_main_green bad "the revert's diff is J-b1's own diff" m_rev_same
row jb1-dispatch revert_on_main_green unverified "the squash is not in the local clone" m_no_clone
row jb1-dispatch revert_on_main_green unverified "the revert's diff read fails" m_prdiff_err 501
rows_end
fresh jb1-merge; fx pr_500 "$(pr_obj 500 MERGED main feat-jb1 "$JB1H" "$MERGED_AT" "$SQ" "$GREEN")"; fxrc prdiff_500; fxrc "repos/$R/compare/main...$JB1H"; act_run jb1-merge
eq "jb1-merge: once J-b1 is merged the squash is reverted (no PR diff or merge base read)" "$(res revert_branch_green)" "ok"
fresh jb1-merge; act_run jb1-merge
ok "jb1-merge: the evidence names the patch-id" "$(grep -qE 'patch_id=[0-9a-f]{12}' <<< "$(evid revert_branch_green)"; echo $?)"

echo "=== staleness_tuple and dr2 (jump-flip-evidence.md JB_ARM_RUN lines at J-b2's head) ==="
m_ev_missing() { rm -f "$(EVID)"; }
m_ev_nolines() { printf '# J-b evidence\nnothing recorded yet\n' > "$(EVID)"; }
m_ev_old_grammar() { arm_line 9312 2026-12-08T10:10:00Z 2026-12-08T10:12:00Z FAIL | sed 's/ git_data_fp=.*//' >> "$(EVID)"; }
m_ev_short_fp() { arm_line 9312 2026-12-08T10:10:00Z 2026-12-08T10:12:00Z FAIL 4242 "$BOOT" "$GDFP" "${CIFP%?}" >> "$(EVID)"; }
m_ev_swapped() { arm_line 9312 2026-12-08T10:10:00Z 2026-12-08T10:12:00Z FAIL | sed -E 's/ (git_data_fp=[^ ]+) (ci_ssh_fp=[^ ]+)$/ \2 \1/' >> "$(EVID)"; }
m_probe_none() { fx "$A/workflows/jump-dial-probe.yml/runs?branch=main&status=success&per_page=1" '{"workflow_runs":[]}'; }
m_probe_err() { fxrc "$A/workflows/jump-dial-probe.yml/runs?branch=main&status=success&per_page=1"; }
m_probe_log_err() { fxrc runlog_9321; }
m_probe_log_noline() { fx runlog_9321 "probe	Read the git-data host-key pin (pin_only)	2026-12-09T10:01:00.0000000Z ::error title=jump-dial-probe::verdict=git_data_host_key_unavailable"; }
m_gd_moved() { fx runlog_9321 "${PROBE_LOG/GitDataHostKeyPin/GitDataHostKeyNew}"; }
m_no_pass_accept() { local k; k="$(jl)"; grep -v 'T10:02:00Z' "$k" > "$k.t"; mv "$k.t" "$k"; }
m_ci_other() { local k; k="$(jl)"; sed -i "/T10:02:00Z/s/key_fp=[^ ]*/key_fp=SHA256:AnotherCiKeyFixtureAnotherCiKeyFixtureAnoth/" "$k"; }
m_ci_recorded_other() { { arm_line 9401 2026-12-08T09:00:00Z 2026-12-08T09:06:00Z FAIL; arm_line 9311 2026-12-08T10:00:00Z 2026-12-08T10:06:00Z PASS 4242 "$BOOT" "$GDFP" SHA256:AnotherCiKeyFixtureAnotherCiKeyFixtureAnoth; } > "$(EVID)"; }
m_ev_malformed() { printf 'JB_ARM_RUN v=1 run_id=9311 started_at=2026-12-08T10:00:00Z verdict=PASS\n' >> "$(EVID)"; }
m_ev_failonly() { { arm_line 9401 2026-12-08T09:00:00Z 2026-12-08T09:06:00Z FAIL; } > "$(EVID)"; }
m_ev_old() { { arm_line 9311 2026-12-03T10:00:00Z 2026-12-03T10:06:00Z PASS; } > "$(EVID)"; }
m_lock_moved() { printf 'jump_targets 10.0.1.12 10.0.1.13 10.0.1.14\n' >> "$FX/root/apps/web-platform/infra/bastion-jump-inputs.lock"; }
m_pin_moved() { printf 'ssh-ed25519 AAAAC3NzaAnotherFixtureKeyNotReal\n' > "$FX/root/apps/web-platform/infra/bastion-ssh-host-key.pub"; }
m_w2_moved() { printf 'ecdsa-sha2-nistp256 AAAAE2VjAnotherWeb2KeyNotReal\n' > "$FX/root/apps/web-platform/infra/web-2-ssh-host-key.pub"; }
m_replaced() { { arm_line 9401 2026-12-08T09:00:00Z 2026-12-08T09:06:00Z FAIL 4141; arm_line 9311 2026-12-08T10:00:00Z 2026-12-08T10:06:00Z PASS 4141; } > "$(EVID)"; }
m_reboot() { { arm_line 9401 2026-12-08T09:00:00Z 2026-12-08T09:06:00Z FAIL 4242 ffffffffffffffffffffffffffffffff; arm_line 9311 2026-12-08T10:00:00Z 2026-12-08T10:06:00Z PASS 4242 ffffffffffffffffffffffffffffffff; } > "$(EVID)"; }
m_no_ready() { fx "$BRQ" "$(runs_all "$(run_obj 9902 completed success 5r2 2026-12-07T12:00:00Z 2026-12-07T12:10:00Z)")"; }
m_ready_err() { fxrc "$A/workflows/apply-web-platform-infra.yml/runs?event=workflow_dispatch&status=completed&per_page=100"; }
m_ready_log_err() { fxrc "$A/jobs/7901/logs"; }
m_no_start() { jlog_for 2026-12-07T09:00:00Z 'SOLEUR_JUMP_LOG_VERDICT outcome=no-jump-use reason=none events=0 holes=0 gaps=0 refused=0 rows=40 since=1 until=1796904000' 0; }
m_event_outside() { jlog_for 2026-12-07T09:12:01Z "EVENT 2026-12-08T09:03:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=1 event=accept src=10.0.1.11 key_fp=SHA256:FixtureFingerprintFixtureFingerprintFixture pid=7
EVENT 2026-12-08T11:30:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=3 event=accept src=10.0.1.11 key_fp=SHA256:FixtureFingerprintFixtureFingerprintFixture pid=9
SOLEUR_JUMP_LOG_VERDICT outcome=jump-use reason=none events=2 holes=0 gaps=0 refused=0 rows=90 since=1 until=1796904000" 4; }
m_no_use() { jlog_for 2026-12-07T09:12:01Z 'SOLEUR_JUMP_LOG_VERDICT outcome=no-jump-use reason=none events=0 holes=0 gaps=0 refused=0 rows=90 since=1 until=1796904000' 0; }
m_log_gap() { jlog_for 2026-12-07T09:12:01Z 'SOLEUR_JUMP_LOG_VERDICT outcome=jump-use reason=gap events=2 holes=0 gaps=1 refused=0 rows=90 since=1 until=1796904000' 2; }
m_arm_recent() { NOW_SAVE="$NOW"; NOW="$(ep 2026-12-08T10:30:00Z)"; }
rows_begin
row jb2-merge staleness_tuple unverified "jump-flip-evidence.md does not exist" m_ev_missing
row jb2-merge staleness_tuple unverified "no JB_ARM_RUN line" m_ev_nolines
row jb2-merge staleness_tuple unverified "a malformed JB_ARM_RUN line" m_ev_malformed
row jb2-merge staleness_tuple unverified "a line in the old grammar (no git_data_fp, ci_ssh_fp)" m_ev_old_grammar
row jb2-merge staleness_tuple unverified "a ci_ssh_fp of 42 characters" m_ev_short_fp
row jb2-merge staleness_tuple unverified "the fields out of order" m_ev_swapped
row jb2-merge staleness_tuple unverified "no successful jump-dial-probe run on main" m_probe_none
row jb2-merge staleness_tuple unverified "the probe runs read fails" m_probe_err
row jb2-merge staleness_tuple unverified "the probe log read fails" m_probe_log_err
row jb2-merge staleness_tuple unverified "the probe log has no git_data_pin line" m_probe_log_noline
row jb2-merge staleness_tuple bad "the git-data pin changed since the arm run" m_gd_moved
rows_end
fresh jb2-merge; act_run jb2-merge
ok "staleness_tuple: the ok evidence says a ci_ssh rotation is refused at apply by C2 (ci_key_rotation_gate)" "$(grep -q 'C2 ci_key_rotation_gate' <<< "$(evid staleness_tuple)"; echo $?)"
ok "staleness_tuple: the probe log is read with gh run view --log" "$(grep -qx 'run view 9321 --repo jikig-ai/soleur --log' "$FX/calls"; echo $?)"
rows_begin
row jb2-merge staleness_tuple unverified "no Better Stack query credentials (the live boot_id is a J-log read)" m_no_bsq
row jb2-merge staleness_tuple unverified "no READY replace run found" m_no_ready
row jb2-merge staleness_tuple unverified "the runs read fails" m_ready_err
row jb2-merge staleness_tuple unverified "the READY job log is unreadable" m_ready_log_err
row jb2-merge staleness_tuple unverified "no start line for the boot in J-log" m_no_start
row jb2-merge staleness_tuple bad "only a FAIL arm run is recorded" m_ev_failonly
row jb2-merge staleness_tuple bad "the newest PASS is over 7 days old" m_ev_old
row jb2-merge staleness_tuple bad "the lock changed since the arm run" m_lock_moved
row jb2-merge staleness_tuple bad "the bastion pin changed" m_pin_moved
row jb2-merge staleness_tuple bad "the web-2 pin changed" m_w2_moved
row jb2-merge staleness_tuple bad "the bastion was replaced since (server id)" m_replaced
row jb2-merge staleness_tuple bad "the bastion rebooted since (boot_id)" m_reboot
row jb2-merge dr2 unverified "jump-flip-evidence.md does not exist" m_ev_missing
row jb2-merge dr2 unverified "a malformed JB_ARM_RUN line" m_ev_malformed
row jb2-merge dr2 unverified "a line in the old grammar (no git_data_fp, ci_ssh_fp)" m_ev_old_grammar
row jb2-merge dr2 unverified "no accept line inside the newest PASS window" m_no_pass_accept
row jb2-merge dr2 bad "an accept in the PASS window carries another key_fp than ci_ssh_fp" m_ci_other
row jb2-merge dr2 bad "the recorded ci_ssh_fp is not the key the arm run used" m_ci_recorded_other
row jb2-merge dr2 unverified "no Better Stack query credentials" m_no_bsq
row jb2-merge dr2 unverified "no READY replace run found" m_no_ready
row jb2-merge dr2 unverified "the J-log read is not covered (reason=gap)" m_log_gap
row jb2-merge dr2 unverified "the read is under one alive interval after the last arm run" m_arm_recent
NOW="${NOW_SAVE:-$NOW}"
row jb2-merge dr2 bad "the READY server is not the tuple's" m_replaced
row jb2-merge dr2 bad "the READY boot is not the tuple's" m_reboot
row jb2-merge dr2 bad "a jump event outside every recorded arm window" m_event_outside
row jb2-merge dr2 bad "J-log shows no jump use over the arm windows" m_no_use
row jb2-merge dr2 bad "the monitor is paused" m_hb_paused
rows_end
fresh jb2-merge; act_run jb2-merge
ok "dr2: the boot read is --since the READY run's start, the arm read --since one second after the live boot's start line" "$(grep -qx 2026-12-07T09:00:00Z "$FX/jlog_calls" && grep -qx 2026-12-07T09:12:01Z "$FX/jlog_calls"; echo $?)"

echo "=== fail closed: a failing source never reads ok ==="
for act in jb1-merge jb1-dispatch jb2-merge post-flip post-flip-after later-act; do
  fresh "$act"; touch "$FX/fail_all" "$FX/no_bs_token" "$FX/no_bsq"; act_run "$act"
  # c2_refusal_cited reads repo files only; it has no external source to fail.
  oks="$(grep 'result=ok ' <<< "$OUT" | grep -v ' item=c2_refusal_cited ' | sed 's/.* item=\([a-z0-9_]*\) .*/\1/' | tr '\n' ' ')"
  eq "$act: with every gh read failing and no Better Stack credentials, no item reads ok" "$oks" ""
  eq "$act: ... and the verdict is STOP" "$(verdict)/$RC" "STOP/1"
  ok "$act: ... and every line still matches the grammar" "$(grammar_ok; echo $?)"
done
fresh jb1-merge; for f in "$FX"/api/*; do : > "$f"; done; act_run jb1-merge
eq "jb1-merge: every gh read returning nothing gives no ok from a gh-read item" "$(grep 'result=ok ' <<< "$OUT" | grep -v -e ' item=b_pre_4c ' | wc -l | tr -d ' ')/$(verdict)" "0/STOP"

echo "=== usage ==="
FX="$WORK/fx.usage"; rm -rf "$FX"; mkdir -p "$FX/api"; mk_root "$FX/root"
run_sut --act jb3-merge; eq "an unknown act is a usage error (exit 2), nothing printed" "$RC/$OUT" "2/"
run_sut; eq "no --act is a usage error" "$RC" "2"
run_sut --act jb1-merge --bogus 1; eq "an unknown flag is a usage error" "$RC" "2"
run_sut --act jb1-merge --revert-pr 'x;y'; eq "a non-numeric PR number is a usage error" "$RC" "2"
run_sut --act jb2-merge --since 'yesterday'; eq "a --since that is not ISO-Z is a usage error" "$RC" "2"
ok "the act names are exactly the six" "$([[ "$(sed -n 's/^ACTS_RE=.\^(\(.*\))\$.$/\1/p' "$SUT")" == "$ACTS" ]]; echo $?)"
ok "the seams sit behind JFP_TEST=1" "$([[ "$(grep -c 'JFP_TEST:-' "$SUT")" == 1 ]]; echo $?)"
FX="$WORK/fx.seam"; rm -rf "$FX"; mkdir -p "$FX/api"; : > "$FX/calls"
out="$(env -i PATH="$STUB:/usr/bin:/bin" HOME="$WORK" JFP_ROOT="$FX/root" JFP_FX="$FX" "$BASH" "$SUT" --print-f7 2>/dev/null)"
eq "without JFP_TEST=1, JFP_ROOT is ignored (the real workflows are read)" "$(wc -l <<< "$out" | tr -d ' ')" "14"

echo "=== F7: derived from .github/workflows (plan U4) ==="
F7_WANT="apply-deploy-pipeline-fix apply-web-platform-infra cf-lb-overlay git-data-cutover inngest-key-rotate inngest-provision-rehearsal jump-dial-probe key-rotate scheduled-terraform-drift web-platform-release web-worktree-flush web1-mgmt-failover workspaces-luks-cutover workspaces-luks-verify "
pin14() { [[ "$(grep -c . <<< "$1")" == 14 && "$(tr '\n' ' ' <<< "$1")" == "$F7_WANT" ]]; }
f7() { env -i PATH=/usr/bin:/bin HOME="$WORK" "$BASH" "$SUT" --print-f7 "$@" 2> "$WORK/f7.err"; }
REAL="$(f7)"; RC=$?
eq "--print-f7 over the real repo exits 0" "$RC" "0"
eq "--print-f7 over the real repo prints the 14 members, sorted" "$(tr '\n' ' ' <<< "$REAL")" "$F7_WANT"
eq "the F7 count is pinned at 14" "$(grep -c . <<< "$REAL")" "14"
ok "the pin row is green over the real repo" "$(pin14 "$REAL"; echo $?)"
SBX="$WORK/wf"; rm -rf "$SBX"; mkdir -p "$SBX"; assert_fixture_dir "$SBX"; cp -a "$REPO_ROOT/.github/workflows/." "$SBX/"
eq "(control) the sandbox copy derives the same 14" "$(f7 --workflows-dir "$SBX" | tr '\n' ' ')" "$F7_WANT"
cat > "$SBX/zz-swap-sharer.yml" <<'Y'
name: fixture swap sharer
on:
  workflow_dispatch:
jobs:
  s:
    runs-on: ubuntu-24.04
    concurrency:
      group: web-1-swap
    steps:
      - run: echo shares the swap group only
Y
OUT15="$(f7 --workflows-dir "$SBX")"
eq "(a) a new workflow that only shares concurrency.group web-1-swap is counted (15)" "$(grep -c . <<< "$OUT15")/$(grep -cx zz-swap-sharer <<< "$OUT15")" "15/1"
ok "(a) ... and the pin row goes red" "$(! pin14 "$OUT15"; echo $?)"
rm -f "$SBX/zz-swap-sharer.yml"
cat > "$SBX/zz-callee.yml" <<'Y'
name: fixture callee
on:
  workflow_call:
jobs:
  c:
    runs-on: ubuntu-24.04
    steps:
      - uses: ./.github/actions/cf-tunnel-ssh-bridge
Y
cat > "$SBX/zz-caller.yml" <<'Y'
name: fixture caller
on:
  workflow_dispatch:
jobs:
  call:
    uses: ./.github/workflows/zz-callee.yml
Y
OUTC="$(f7 --workflows-dir "$SBX")"
eq "(b) a workflow_call-only bridge user maps to its caller, not itself" "$(grep -cx zz-caller <<< "$OUTC")/$(grep -cx zz-callee <<< "$OUTC")/$(grep -c . <<< "$OUTC")" "1/0/15"
rm -f "$SBX/zz-callee.yml" "$SBX/zz-caller.yml"
eq "(c) infra-validation stays out over the real file" "$(f7 --workflows-dir "$SBX" | grep -cx infra-validation)" "0"
python3 -I - "$SBX/infra-validation.yml" <<'PY'
import sys, yaml
p = sys.argv[1]; d = yaml.safe_load(open(p))
for name, job in d["jobs"].items():
    m = (job.get("strategy") or {}).get("matrix")
    if isinstance(m, dict) and "directory" in m: m["directory"] = ["apps/web-platform/infra"]
yaml.safe_dump(d, open(p, "w"), sort_keys=False)
PY
ok "(c) the mutation landed (a static apps/web-platform/infra matrix in infra-validation)" "$(grep -q -- '- apps/web-platform/infra$' "$SBX/infra-validation.yml"; echo $?)"
eq "(c) infra-validation stays out with a static root matrix (its plan is -refresh=false, its init -backend=false on push)" "$(f7 --workflows-dir "$SBX" | grep -cx infra-validation)" "0"
cat > "$SBX/zz-real-plan.yml" <<'Y'
name: fixture real plan
on:
  workflow_dispatch:
jobs:
  p:
    runs-on: ubuntu-24.04
    steps:
      - run: terraform init -input=false
        working-directory: apps/web-platform/infra
      - run: terraform plan -input=false -out=tfplan
        working-directory: apps/web-platform/infra
Y
eq "(c, control) a real-backend plan at the root is counted" "$(f7 --workflows-dir "$SBX" | grep -cx zz-real-plan)" "1"
cat > "$SBX/zz-sub-plan.yml" <<'Y'
name: fixture sub-root plan
on:
  workflow_dispatch:
jobs:
  p:
    runs-on: ubuntu-24.04
    steps:
      - run: terraform plan -input=false
        working-directory: apps/web-platform/infra/sentry
Y
eq "(c, control) a plan at a sub-root is not" "$(f7 --workflows-dir "$SBX" | grep -cx zz-sub-plan)" "0"
EMPTY="$WORK/wf-empty"; mkdir -p "$EMPTY"
OUT0="$(f7 --workflows-dir "$EMPTY")"; RC=$?
eq "(d) an empty workflows dir derives 0 members" "$RC/$(grep -c . <<< "$OUT0")" "0/0"
ok "(d) ... and the pin row goes red (anti-vacuity)" "$(! pin14 "$OUT0"; echo $?)"
f7 --workflows-dir "$WORK/does-not-exist" > /dev/null; RC=$?
ok "a missing workflows dir fails (non-zero), never an empty set" "$([[ "$RC" -ne 0 ]]; echo $?)"
printf 'on: [push\n' > "$EMPTY/broken.yml"
f7 --workflows-dir "$EMPTY" > /dev/null; RC=$?
ok "an unparseable workflow fails the derivation (non-zero)" "$([[ "$RC" -ne 0 ]]; echo $?)"
# A TAB after a key: read with libyaml, refused without it, never skipped. The probe uses f7's own python.
TABD="$WORK/wf-tab"; mkdir -p "$TABD"
printf 'name: fixture tab key\non:\tpush\njobs:\n  s:\n    runs-on: ubuntu-24.04\n    concurrency:\n      group: web-1-swap\n    steps:\n      - run: echo tab\n' > "$TABD/tab-key.yml"
OUTT="$(f7 --workflows-dir "$TABD")"; RC=$?
if env -i PATH=/usr/bin:/bin python3 -I -c 'import yaml; yaml.CSafeLoader' 2> /dev/null; then
  eq "a workflow with a TAB after a key is listed (libyaml)" "$RC/$OUTT" "0/tab-key"
else ok "a workflow with a TAB after a key is refused (no libyaml), never skipped" "$([[ "$RC" -ne 0 ]] && grep -qF 'unparseable: tab-key.yml' "$WORK/f7.err"; echo $?)"; fi


echo "=== review rows (PR #13763): newest-verdict, provenance, boundary and fixture-shape ==="
PR_RUNS="$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&status=completed&per_page=20"
R9301="$(run_obj 9301 completed success 5c1 2026-12-08T10:00:00Z 2026-12-08T10:06:00Z)"; R9302="$(run_obj 9302 completed success 5c2 2026-12-09T10:00:00Z 2026-12-09T10:06:00Z)"
x_newer_arm() { # <conclusion> <log body>: a run 9303 newer than the PASS run 9301
  fx "$PR_RUNS" "{\"workflow_runs\":[$R9301,$R9302,$(run_obj 9303 completed "$1" 5c3 2026-12-09T12:00:00Z 2026-12-09T12:06:00Z)]}"
  fx "$A/runs/9303/jobs?filter=latest&per_page=100" "{\"jobs\":[{\"id\":7303,\"name\":\"probe\",\"conclusion\":\"$1\",\"steps\":[]}]}"
  fx "$A/jobs/7303/logs" "$2"
}
fresh jb2-merge; x_newer_arm failure '2026-12-09T12:05:00.0000000Z SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=FAIL reason=holder_not_web_1 hops=0 targets=0 ok=0'; act_run jb2-merge
eq "X1 arm_pass: a newer FAIL reason=holder_not_web_1 (a word with a digit) is read, not skipped for the older PASS" "$(res arm_pass)" "bad"
RH_REASONS_LIVE="$(sed -n 's/^RH_REASONS="\(.*\)"$/\1/p' "$REPO_ROOT/apps/web-platform/infra/scripts/jump-dial-probe.sh")"
ok "X1b fixture: the probe's closed reason set is readable" "$([[ "$RH_REASONS_LIVE" == *holder_not_web_1* ]]; echo $?)"
for rr in $RH_REASONS_LIVE; do
  [[ "$rr" == ok ]] && continue
  fresh jb2-merge; x_newer_arm failure "2026-12-09T12:05:00.0000000Z SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=FAIL reason=$rr hops=0 targets=0 ok=0"; act_run jb2-merge
  eq "X1c arm_pass: a newer FAIL reason=$rr (every word in the probe's RH_REASONS) is read" "$(res arm_pass)" "bad"
done
fresh jb2-merge; x_newer_arm failure '2026-12-09T12:05:00.0000000Z SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=FAIL reason=bastion_refused hops=3 targets=3 ok=0'; act_run jb2-merge
eq "X2 arm_pass: the NEWEST rehearsal verdict decides (older PASS, newer FAIL)" "$(res arm_pass)" "bad"
fresh jb2-merge; x_newer_arm failure '2026-12-09T12:05:00.0000000Z ##[error]Process completed with exit code 5.'; act_run jb2-merge
eq "X2b arm_pass: a newer red run with no verdict line is not skipped for the older PASS" "$(res arm_pass)" "unverified"
fresh jb2-merge; x_newer_arm failure '2026-12-09T12:05:00.0000000Z SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=PASS reason=ok hops=3 targets=3 ok=3'; act_run jb2-merge
eq "X2c arm_pass: a PASS line in a red run is not a PASS" "$(res arm_pass)" "bad"
fresh jb2-merge; x_newer_arm success '2026-12-09T12:04:00.0000000Z   HEAD_MSG: SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=PASS reason=ok hops=3 targets=3 ok=3'
fx "$A/jobs/7301/logs" '2026-12-08T10:05:00.0000000Z SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=FAIL reason=bastion_refused hops=3 targets=3 ok=0'; act_run jb2-merge
eq "X2d arm_pass: an indented free-text echo of a PASS line is not a verdict (the real FAIL decides)" "$(res arm_pass)" "bad"
fresh jb2-merge; fx "$PR_RUNS" "{\"workflow_runs\":[$(run_obj 9301 completed success 5c1 2026-12-02T10:00:00Z 2026-12-02T10:06:00Z)]}"; act_run jb2-merge
eq "X3 arm_pass: a PASS created 8 days ago is not in the last 7 days" "$(res arm_pass)" "unverified"
fresh jb2-merge; { printf '# x\n'; arm_line 9311 2026-12-08T10:00:00Z 2026-12-08T10:06:00Z PASS; arm_line 9305 2026-12-08T07:00:00Z 2026-12-08T07:06:00Z PASS 4141; } > "$(EVID)"; act_run jb2-merge
eq "X4 staleness_tuple: the newest PASS by completed_at is read (an older PASS on another server listed last)" "$(res staleness_tuple)" "ok"
x_replace_newest() { # <log body>: a newer failed bastion replace 9903
  fx "$BRQ" "$(runs_all "$(run_obj 9901 completed success 5r1 2026-12-07T09:00:00Z 2026-12-07T09:25:00Z)" "$(run_obj 9902 completed success 5r2 2026-12-07T12:00:00Z 2026-12-07T12:10:00Z)" "$(run_obj 9903 completed failure 5r3 2026-12-07T15:00:00Z 2026-12-07T15:30:00Z)")"
  br_jobs 9903 "$(br_job 7903 failure 13 "$BR_AP=success")"
  fx "$A/jobs/7903/logs" "$1"
  jlog_for 2026-12-07T15:00:00Z "WARN 2026-12-07T15:12:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=1 event=start cursor=fresh
SOLEUR_JUMP_LOG_VERDICT outcome=no-jump-use reason=start events=0 holes=0 gaps=0 refused=0 rows=40 since=1 until=1796904000" 2
}
fresh jb2-merge; x_replace_newest '2026-12-07T15:20:00.0000000Z ##[error]bastion-boot-verify: the Hetzner server lookup failed (HTTP 500, or no servers array in the answer).'; act_run jb2-merge
eq "X5 staleness_tuple: the newest bastion replace whose boot-verify did not report READY is bad" "$(res staleness_tuple)" "bad"
ok "X5 ... on the boot-verify read, not for want of a verdict" "$(grep -q 'run=9903 did not report READY' <<< "$(evid staleness_tuple)"; echo $?)"
fresh jb2-merge; x_replace_newest '2026-12-07T15:19:00.0000000Z   REASON: bastion-boot-verify: READY x ##[notice]server 4242, fingerprint y
2026-12-07T15:20:00.0000000Z ##[error]bastion-boot-verify: the Hetzner server lookup failed (HTTP 500, or no servers array in the answer).'; act_run jb2-merge
eq "X5b staleness_tuple: a dispatch reason echoing READY and a server notice does not make a failed replace READY" "$(res staleness_tuple)" "bad"
fresh jb2-merge; k="$(jl)"; sed -i -e 's/2026-12-08T09:03:00Z/2026-12-08T09:00:00Z/' -e 's/2026-12-08T10:02:00Z/2026-12-08T10:06:00Z/' "$k"; act_run jb2-merge
eq "X6 dr2: EVENTs exactly at started_at and completed_at are inside the window" "$(res dr2)" "ok"
fresh jb2-merge; k="$(jl)"; sed -i -e 's/2026-12-08T09:03:00Z/2026-12-08T09:06:01Z/' "$k"; act_run jb2-merge
eq "X6b dr2: an EVENT one second after a window's completed_at is outside it" "$(res dr2)" "bad"
for s in requested queued pending; do
  fresh jb1-dispatch; fx "$A/workflows/jump-dial-probe.yml/runs?status=$s&per_page=1" '{"total_count":1,"workflow_runs":[{"id":1}]}'; act_run jb1-dispatch
  eq "X7 f7_no_inflight: a $s F7 run is in flight" "$(res f7_no_inflight)" "bad"
done
x_reh_tail() { local L; reh_reset; series 47 12600; EXLIST=disp; ex $((BASE + 47 * 12600)) G; EXLIST=iv; L=$((BASE + 47 * 12600 + 600)); "$@"; reh_flush; }
x_mixed() { ex $((L + 60)) A; EXEV=pull_request EXBR=feat-y ex $((L + 120)) F; ex $((L + 10800)) G; }
x_single() { ex $((L + 60)) A; ex $((L + 10800)) G; }
fresh jb1-merge; x_reh_tail x_mixed; act_run jb1-merge
eq "X8 outage_episode: an episode with a red that does not log the archive probe is not an archive outage" "$(res outage_episode)" "bad"
fresh jb1-merge; x_reh_tail x_single; act_run jb1-merge
eq "X9 outage_episode: one isolated archive red is not an episode" "$(res outage_episode)" "bad"
fresh jb1-merge; fx "$A/workflows/infra-validation.yml/runs?per_page=100" "$(jq -c '.workflow_runs |= map(.head_repository.full_name = "someone/fork")' "$FX/api/$(key "$A/workflows/infra-validation.yml/runs?per_page=100")")"
fx "$A/workflows/apply-web-platform-infra.yml/runs?per_page=100&event=workflow_dispatch" '{"workflow_runs":[]}'; act_run jb1-merge
eq "X9b base_check: runs from a fork are not this repo's rehearsals" "$(res base_check)" "unverified"
fresh jb2-merge; fx "$PR_RUNS" "{\"workflow_runs\":[$R9302]}
{\"workflow_runs\":[$R9301]}"; act_run jb2-merge
eq "X11 arm_pass: a run on the second page of a paginated runs list is read" "$(res arm_pass)" "ok"
fresh post-flip; fx pr_601 "$(pr_obj 601 OPEN feat-jb2 feat-jc eeee null null "$GREEN")"; act_run post-flip
eq "X12 jc_green: J-c whose base is not main is bad" "$(res jc_green)" "bad"
fresh post-flip-after; fx "$A/jobs/7601/logs" '2026-12-10T10:44:00.0000000Z SOLEUR_JUMP_DIAL v=1 holder=web-1 verdict=PASS targets=3 ok=3'; act_run post-flip-after
eq "X13 uf_d: a PASS by holder web-1 is not UF-d" "$(res uf_d)" "bad"
x_ufd_two() { # <newer conclusion> <newer log>
  fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9600 completed success 5e3 2026-12-10T10:20:00Z 2026-12-10T10:25:00Z),$(run_obj 9601 completed "$1" 5e3 2026-12-10T10:40:00Z 2026-12-10T10:45:00Z)]}"
  fx "$A/runs/9600/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7600,"name":"probe","conclusion":"success","steps":[]}]}'
  fx "$A/jobs/7600/logs" '2026-12-10T10:24:00.0000000Z SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS targets=4 ok=4'
  fx "$A/runs/9601/jobs?filter=latest&per_page=100" "{\"jobs\":[{\"id\":7601,\"name\":\"probe\",\"conclusion\":\"$1\",\"steps\":[]}]}"
  fx "$A/jobs/7601/logs" "$2"
}
fresh post-flip-after; x_ufd_two failure '2026-12-10T10:44:00.0000000Z SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=FAIL targets=4 ok=3'; act_run post-flip-after
eq "X14 uf_d: the newest probe verdict decides (older PASS, newer FAIL)" "$(res uf_d)" "bad"
fresh post-flip-after; x_ufd_two failure '2026-12-10T10:44:00.0000000Z ##[error]Process completed with exit code 1.'; act_run post-flip-after
eq "X14b uf_d: a newer red probe run with no verdict line since the flip is bad" "$(res uf_d)" "bad"
fresh post-flip-after; fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9601 completed success 5e3 2026-12-10T11:40:00Z 2026-12-10T11:45:00Z)]}"
fx "$A/jobs/7601/logs" '2026-12-10T11:20:01.0000000Z SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS targets=4 ok=4'; act_run post-flip-after
eq "X14c uf_d: a PASS one second later than the during PASS + 1 h is stop trigger 4" "$(res uf_d)" "bad"
ok "X14c uf_d: the evidence names stop trigger 4" "$(grep -q 'stop trigger 4' <<< "$(evid uf_d)"; echo $?)"
fresh post-flip-after; fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9601 completed success 5e3 2026-12-10T11:15:00Z 2026-12-10T11:30:00Z)]}"
fx "$A/jobs/7601/logs" '2026-12-10T11:20:00.0000000Z SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS targets=4 ok=4'; act_run post-flip-after
eq "X14d uf_d: a PASS exactly at the during PASS + 1 h is in time" "$(res uf_d)" "ok"

echo "=== review rows: the jump_up read ==="
fresh jb1-dispatch; fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50" "{\"workflow_runs\":[$(run_obj 9101 completed failure $SQ 2026-12-10T08:00:30Z 2026-12-10T08:40:00Z)]}"; act_run jb1-dispatch
eq "N1 post_merge_push_apply: a red push-apply that printed jump_up reason=ok is bad (merge the revert)" "$(res post_merge_push_apply)" "bad"
fresh jb1-dispatch; fx "$A/jobs/7101/logs" '2026-12-10T08:01:00.0000000Z   HEAD_MSG: jump_up attempt=1 reason=ok holder=web-1 jump_up_stderr=x
2026-12-10T08:05:00.0000000Z jump_up attempt=6 reason=hostkey_mismatch holder=web-1 jump_up_stderr=x'; act_run jb1-dispatch
eq "N2 post_merge_push_apply: an indented commit-message echo of reason=ok is not the bridge's line" "$(res post_merge_push_apply)" "bad"
fresh post-flip; fx "$A/jobs/7502/logs" '2026-12-10T10:01:00.0000000Z jump_up attempt=1 reason=ok holder=bastion jump_up_stderr=x
2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=web-1 jump_up_stderr=x'; act_run post-flip
eq "N3 during_read: two reason=ok lines naming different holders is not a single holder" "$(res during_read)" "bad"
fresh jb1-dispatch; fx pr_500 "$(pr_obj 500 MERGED release feat-jb1 "$JB1H" "$MERGED_AT" $SQ "$GREEN")"; act_run jb1-dispatch
eq "N4 jb1_merged: a J-b1 merged into a branch other than main is bad" "$(res jb1_merged)" "bad"

# #14023: optional kex=<alg> token (post-#13965) + legacy pre-#13965 compatibility + _jump_up_read() JU_T drift + forgery fence
fresh jb1-dispatch; fx "$A/jobs/7101/logs" '2026-12-10T08:05:00.0000000Z jump_up attempt=1 reason=ok holder=web-1 jump_up_stderr=x'; act_run jb1-dispatch
eq "K1 post_merge_push_apply: legacy pre-#13965 jump_up line without kex= stays ok" "$(res post_merge_push_apply)" "ok"
fresh post-flip; fx "$A/jobs/7502/logs" '2026-12-10T10:15:00.0000000Z jump_up attempt=1 reason=ok holder=bastion jump_up_stderr=x'; act_run post-flip
eq "K2 during_read: legacy pre-#13965 jump_up line without kex= stays ok" "$(res during_read)" "ok"
ok "K2 during_read: legacy line timestamp is extracted into evidence" "$(grep -q 'at 2026-12-10T10:15:00Z' <<< "$(evid during_read)"; echo $?)"
fresh post-flip-after; fx "$A/jobs/7502/logs" '2026-12-10T10:15:00.0000000Z jump_up attempt=1 reason=ok holder=bastion jump_up_stderr=x'; act_run post-flip-after
eq "K3 uf_d: legacy pre-#13965 during line feeds post-flip-after stop trigger 4 cleanly" "$(res uf_d)" "ok"
eq "K3 uf_a_after: legacy pre-#13965 during line feeds post-flip-after U5 window cleanly" "$(res uf_a_after)" "ok"
for kex_tok in mlkem768x25519-sha256 unknown; do
  fresh jb1-dispatch; fx "$A/jobs/7101/logs" "2026-12-10T08:05:00.0000000Z jump_up attempt=1 reason=ok holder=web-1 kex=${kex_tok} jump_up_stderr=x"; act_run jb1-dispatch
  eq "K4 post_merge_push_apply: accepts kex=${kex_tok}" "$(res post_merge_push_apply)" "ok"
  fresh post-flip; fx "$A/jobs/7502/logs" "2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=${kex_tok} jump_up_stderr=x"; act_run post-flip
  eq "K4 during_read: accepts kex=${kex_tok}" "$(res during_read)" "ok"
done
fresh post-flip; fx "$A/jobs/7502/logs" '2026-12-10T10:19:00.0000000Z jump_up attempt=1 reason=unreachable holder=bastion kex=unknown jump_up_stderr=timeout
2026-12-10T10:20:00.0000000Z jump_up attempt=2 reason=hostkey_mismatch holder=bastion kex=unknown jump_up_stderr=Host key verification failed.
2026-12-10T10:21:00.0000000Z jump_up attempt=3 reason=ok holder=bastion kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=soleur-jump@127.0.0.1: Permission denied (publickey).'; act_run post-flip
eq "K5 during_read: multi-attempt retry ending in reason=ok with kex= is ok" "$(res during_read)" "ok"
ok "K5 during_read: multi-attempt retry uses the reason=ok timestamp" "$(grep -q 'at 2026-12-10T10:21:00Z' <<< "$(evid during_read)"; echo $?)"
fresh post-flip; fx "$A/jobs/7502/logs" '2026-12-10T10:15:00.0000000Z jump_up attempt=1 reason=ok holder=bastion jump_up_stderr=x
2026-12-10T10:20:00.0000000Z jump_up attempt=2 reason=ok holder=bastion kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x'; act_run post-flip
eq "K6 during_read: two reason=ok lines for the same holder across legacy+kex= formats are ok" "$(res during_read)" "ok"
ok "K6 during_read: same-holder multiple ok lines take the latest timestamp" "$(grep -q 'at 2026-12-10T10:20:00Z' <<< "$(evid during_read)"; echo $?)"
fresh post-flip; fx "$A/jobs/7502/logs" $'2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x\r'; act_run post-flip
eq "K7a during_read: CRLF job log with non-empty jump_up_stderr= is ok" "$(res during_read)" "ok"
fresh post-flip; fx "$A/jobs/7502/logs" $'2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=\r'; act_run post-flip
eq "K7b during_read: CRLF job log with empty jump_up_stderr= is ok" "$(res during_read)" "ok"
k_valid='2026-12-10T10:15:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x'
k_drift_rows=(
  'malformed kex=foo=bar|2026-12-10T10:25:00.0000000Z jump_up attempt=2 reason=ok holder=bastion kex=foo=bar jump_up_stderr=x'
  'duplicate kex= tokens|2026-12-10T10:25:00.0000000Z jump_up attempt=2 reason=ok holder=bastion kex=unknown kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x'
  'missing jump_up_stderr=|2026-12-10T10:25:00.0000000Z jump_up attempt=2 reason=ok holder=bastion kex=sntrup761x25519-sha512@openssh.com'
  'indented HEAD_MSG echo|2026-12-10T10:25:00.0000000Z   HEAD_MSG: jump_up attempt=2 reason=ok holder=bastion kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x'
)
for k_row in "${k_drift_rows[@]}"; do
  k_lbl="${k_row%%|*}"; k_bad="${k_row#*|}"
  fresh post-flip; fx "$A/jobs/7502/logs" "${k_valid}"$'\n'"${k_bad}"; act_run post-flip
  eq "K8 during_read: valid line + later ${k_lbl} stays ok" "$(res during_read)" "ok"
  ok "K8 during_read: JU_T ignores later ${k_lbl} and keeps 10:15:00Z" "$(grep -q 'at 2026-12-10T10:15:00Z' <<< "$(evid during_read)"; echo $?)"
done
fresh post-flip; fx "$A/jobs/7502/logs" '2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=web-1 kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x'; act_run post-flip
eq "K9 during_read: single wrong holder with kex= is bad" "$(res during_read)" "bad"
ok "K9 during_read: single wrong holder with kex= reports ok holders: web-1" "$(grep -q 'ok holders: web-1' <<< "$(evid during_read)"; echo $?)"
fresh post-flip; fx "$A/jobs/7502/logs" '2026-12-10T10:15:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x
2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=web-1 jump_up_stderr=x'; act_run post-flip
eq "K10a during_read: mixed holders (bastion with kex= + web-1 legacy) is bad" "$(res during_read)" "bad"
ok "K10a during_read: mixed holders evidence lists both bastion and web-1" "$(grep -q 'ok holders: bastion web-1' <<< "$(evid during_read)"; echo $?)"
fresh post-flip; fx "$A/jobs/7502/logs" '2026-12-10T10:15:00.0000000Z jump_up attempt=1 reason=ok holder=bastion jump_up_stderr=x
2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=web-1 kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x'; act_run post-flip
eq "K10b during_read: mixed holders (bastion legacy + web-1 with kex=) is bad" "$(res during_read)" "bad"
ok "K10b during_read: mixed holders evidence lists both bastion and web-1" "$(grep -q 'ok holders: bastion web-1' <<< "$(evid during_read)"; echo $?)"
k_neg_rows=(
  'empty kex=|2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex= jump_up_stderr=x'
  'leading hyphen in kex=|2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=-foo jump_up_stderr=x'
  'trailing empty @ in kex=|2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=foo@ jump_up_stderr=x'
  'space inside kex=|2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=foo bar jump_up_stderr=x'
  'equals inside kex=|2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=foo=bar jump_up_stderr=x'
  'leading @ in kex=|2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=@openssh.com jump_up_stderr=x'
  'double @ in kex=|2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=a@b@c jump_up_stderr=x'
  $'raw ANSI ESC in kex=|2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=foo\x1bbar jump_up_stderr=x'
  $'raw non-ASCII in kex=|2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=foo\xc3\xa9bar jump_up_stderr=x'
  $'pre-stderr CR after kex=|2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=unknown\r jump_up_stderr=x'
  'duplicate kex= tokens|2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=unknown kex=sntrup761x25519-sha512@openssh.com jump_up_stderr=x'
  'extra token after kex=|2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=unknown extra=1 jump_up_stderr=x'
  'missing jump_up_stderr= with kex=|2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=sntrup761x25519-sha512@openssh.com'
  'unanchored indented echo with kex=|2026-12-10T10:20:00.0000000Z   HEAD_MSG: jump_up attempt=1 reason=ok holder=bastion kex=unknown jump_up_stderr=x'
)
for k_row in "${k_neg_rows[@]}"; do
  k_lbl="${k_row%%|*}"; k_bad="${k_row#*|}"
  fresh post-flip; fx "$A/jobs/7502/logs" "$k_bad"; act_run post-flip
  eq "K11 during_read: rejects ${k_lbl}" "$(res during_read)" "bad"
done
fresh post-flip; fx "$A/jobs/7502/logs" '2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=hostkey_mismatch holder=bastion kex=unknown jump_up_stderr=jump_up attempt=1 reason=ok holder=bastion kex=unknown jump_up_stderr=x'; act_run post-flip
eq "K12a during_read: forged reason=ok inside jump_up_stderr= of failed attempt is bad" "$(res during_read)" "bad"
fresh post-flip; fx "$A/jobs/7502/logs" '2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion kex=unknown jump_up_stderr= holder=web-1 jump_up_stderr=x'; act_run post-flip
eq "K12b during_read: forged holder=web-1 inside jump_up_stderr= of valid bastion line is ignored (ok)" "$(res during_read)" "ok"

echo "=== review rows: patch-id, run selection, pins, C2 ==="
fresh jb1-merge; fx prdiff_501 "$(sed 's/^+b$/+b  /' <<< "$REV_DIFF")"; act_run jb1-merge
ok "N5 fixture: the whitespace-only revert really differs from the true one" "$([[ "$(sed 's/^+b$/+b  /' <<< "$REV_DIFF")" != "$REV_DIFF" ]]; echo $?)"
eq "N5 revert_branch_green: a revert that differs from the inverse only in whitespace is bad (--verbatim)" "$(res revert_branch_green)" "bad"
fresh jb1-merge; fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9003 completed cancelled 5a5b 2026-12-10T10:00:00Z 2026-12-10T10:01:00Z),$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z)]}"; act_run jb1-merge
eq "N6 b_pre_1: a newer cancelled push-apply is skipped for the newest concluded one" "$(res b_pre_1)" "ok"
ok "N6 b_pre_1: the evidence names the concluded run" "$(grep -q 'run=9001 ' <<< "$(evid b_pre_1)"; echo $?)"
fresh jb2-merge; printf '# fixture pin, key removed\n' > "$FX/root/apps/web-platform/infra/bastion-ssh-host-key.pub"; act_run jb2-merge
eq "N7 staleness_tuple: a pin file with no key line is unreadable, not the empty hash" "$(res staleness_tuple)" "unverified"
fresh jb2-merge; printf 'name: x\non:\n  push:\njobs:\n  a:\n    runs-on: ubuntu-24.04\n    steps:\n      # ci_key_rotation_gate tfplan || exit 1\n      - run: echo nothing\n' > "$FX/root/.github/workflows/apply-web-platform-infra.yml"; act_run jb2-merge
eq "N8 c2_refusal_cited: a comment naming the gate is not a call site" "$(res c2_refusal_cited)" "bad"
fresh jb2-merge; fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9003 completed cancelled 5a5b 2026-12-10T10:00:00Z 2026-12-10T10:01:00Z),$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z)]}"; act_run jb2-merge
eq "N9 zero_drift: the apply read is main-only and skips a cancelled run" "$(res zero_drift)" "ok"
ok "N9 zero_drift: the apply runs read is filtered to main completed" "$(grep -q 'apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20' "$FX/calls"; echo $?)"
fresh jb2-merge; m_drift_excluded_diff; act_run jb2-merge
eq "T1-amended zero_drift: excluded rehearsal path diff after push-apply stays ok" "$(res zero_drift)" "ok"

echo "=== CTO 2026-12-13 Fork-1: per_page=30 fallback in _reh_runs and _jobs ==="
fresh jb2-merge
fx "$A/runs/1001/jobs?filter=all&per_page=30" "$(cat "$FX/api/$(key "$A/runs/1001/jobs?filter=all&per_page=100")")"
fxrc "$A/runs/1001/jobs?filter=all&per_page=100"
act_run jb2-merge
eq "Fork-1 _reh_runs: per_page=100 failure falls back to per_page=30 (base_check ok)" "$(res base_check)" "ok"
eq "Fork-1 _reh_runs: ... weekdays ok" "$(res weekdays)" "ok"
eq "Fork-1 _reh_runs: ... outage_episode ok" "$(res outage_episode)" "ok"
ok "Fork-1 _reh_runs: per_page=30 endpoint was actually queried" "$(grep -q 'runs/1001/jobs?filter=all&per_page=30' "$FX/calls"; echo $?)"

fresh jb2-merge
fxrc "$A/runs/1001/jobs?filter=all&per_page=100"
fxrc "$A/runs/1001/jobs?filter=all&per_page=30"
act_run jb2-merge
eq "Fork-1 _reh_runs: both per_page=100 and per_page=30 failing stays unverified" "$(res base_check)" "unverified"

fresh jb2-merge
fxrc "$A/runs/1001/jobs?filter=all&per_page=100"
fx "$A/runs/1001/jobs?filter=all&per_page=30" '{"not_jobs":123}'
act_run jb2-merge
eq "Fork-1 _reh_runs: malformed JSON on per_page=30 fallback stays unverified" "$(res base_check)" "unverified"

fresh jb2-merge
fx "$A/runs/9001/jobs?filter=latest&per_page=30" "$(cat "$FX/api/$(key "$A/runs/9001/jobs?filter=latest&per_page=100")")"
fxrc "$A/runs/9001/jobs?filter=latest&per_page=100"
act_run jb2-merge
eq "Fork-1 _jobs: per_page=100 failure falls back to per_page=30 (b_pre_1 ok)" "$(res b_pre_1)" "ok"
eq "Fork-1 _jobs: ... zero_drift ok" "$(res zero_drift)" "ok"
eq "Fork-1 _jobs: ... r12_tunnel_write ok" "$(res r12_tunnel_write)" "ok"
ok "Fork-1 _jobs: per_page=30 endpoint was actually queried" "$(grep -q 'runs/9001/jobs?filter=latest&per_page=30' "$FX/calls"; echo $?)"

fresh jb2-merge
fxrc "$A/runs/9001/jobs?filter=latest&per_page=100"
fxrc "$A/runs/9001/jobs?filter=latest&per_page=30"
act_run jb2-merge
eq "Fork-1 _jobs: both per_page=100 and per_page=30 failing stays unverified (b_pre_1)" "$(res b_pre_1)" "unverified"
eq "Fork-1 _jobs: ... zero_drift unverified" "$(res zero_drift)" "unverified"

fresh jb2-merge
fxrc "$A/runs/9001/jobs?filter=latest&per_page=100"
fx "$A/runs/9001/jobs?filter=latest&per_page=30" "$(printf '%s\n%s' "$JOBS_OK" "$JOBS_OK")"
act_run jb2-merge
eq "Fork-1 _jobs: duplicate job id across paginated per_page=30 pages deduplicates cleanly" "$(res zero_drift)" "ok"

echo "=== CTO 2026-12-13 Fork-2: zero_drift accepts manual-rerun, skips entrypoint_audit, rejects mutating non-apply ==="
JOBS_MANUAL_RERUN='{"jobs":[{"id":7099,"name":"preflight","conclusion":"success","steps":[]},{"id":7010,"name":"apply","conclusion":"success","steps":[{"name":"Terraform apply","conclusion":"success"},{"name":"Terraform apply (SSH-provisioned resources, over the bridge)","conclusion":"success"},{"name":"Terraform plan (allow-list, non-SSH resources only)","conclusion":"success"}]},{"id":7098,"name":"entrypoint_audit","conclusion":"skipped","steps":[]}]}'
JOBS_ENTRYPOINT_AUDIT='{"jobs":[{"id":7199,"name":"preflight","conclusion":"success","steps":[]},{"id":7198,"name":"entrypoint_audit","conclusion":"success","steps":[]},{"id":7197,"name":"apply","conclusion":"skipped","steps":[]}]}'
JOBS_MUTATING_REG='{"jobs":[{"id":7299,"name":"preflight","conclusion":"success","steps":[]},{"id":7298,"name":"registry_host_replace","conclusion":"success","steps":[]},{"id":7297,"name":"apply","conclusion":"skipped","steps":[]}]}'
JOBS_MUTATING_BASTION='{"jobs":[{"id":7399,"name":"preflight","conclusion":"success","steps":[]},{"id":7398,"name":"bastion_host_replace / bastion_host_replace","conclusion":"success","steps":[]},{"id":7397,"name":"apply","conclusion":"skipped","steps":[]}]}'
JOBS_PREFLIGHT_FAIL='{"jobs":[{"id":7499,"name":"preflight","conclusion":"failure","steps":[]},{"id":7497,"name":"apply","conclusion":"skipped","steps":[]}]}'
JOBS_MANUAL_RERUN_FAIL='{"jobs":[{"id":7099,"name":"preflight","conclusion":"success","steps":[]},{"id":7010,"name":"apply","conclusion":"failure","steps":[{"name":"Terraform apply","conclusion":"failure"}]}]}'

m_zd_setup_manual_rerun() {
  fx "$A/runs/9010/jobs?filter=latest&per_page=100" "$JOBS_MANUAL_RERUN"
  fx "$A/jobs/7099/logs" '2026-12-10T10:01:00.0000000Z preflight ok'
  fx "$A/jobs/7010/logs" "$APPLY_LOG_NO_CHANGES"
}

fresh jb2-merge
m_drift_planned_changes
m_zd_setup_manual_rerun
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9010 completed success 5a5a 2026-12-10T10:00:00Z 2026-12-10T10:15:00Z workflow_dispatch),$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z push)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: green manual-rerun workflow_dispatch newer than mutating push is ok" "$(res zero_drift)" "ok"
ok "Fork-2 zero_drift: evidence names dispatch run=9010 and event=workflow_dispatch" "$(grep -q 'run=9010 event=workflow_dispatch ' <<< "$(evid zero_drift)"; echo $?)"

fresh jb2-merge
m_zd_setup_manual_rerun
fx "$A/runs/9020/jobs?filter=latest&per_page=100" "$JOBS_ENTRYPOINT_AUDIT"
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9020 completed success 5a5a 2026-12-10T10:30:00Z 2026-12-10T10:35:00Z workflow_dispatch),$(run_obj 9010 completed success 5a5a 2026-12-10T10:00:00Z 2026-12-10T10:15:00Z workflow_dispatch)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: read-only entrypoint_audit newer than green manual-rerun is skipped (ok)" "$(res zero_drift)" "ok"

fresh jb2-merge
fx "$A/runs/9020/jobs?filter=latest&per_page=100" "$JOBS_ENTRYPOINT_AUDIT"
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9020 completed success 5a5a 2026-12-10T10:30:00Z 2026-12-10T10:35:00Z workflow_dispatch),$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z push)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: read-only entrypoint_audit newer than green push is skipped (ok)" "$(res zero_drift)" "ok"
ok "Fork-2 zero_drift: evidence cites event=push for selected push run" "$(grep -q 'run=9001 event=push ' <<< "$(evid zero_drift)"; echo $?)"

fresh jb2-merge
m_zd_setup_manual_rerun
fx "$A/runs/9030/jobs?filter=latest&per_page=100" "$JOBS_MUTATING_REG"
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9030 completed success 5a5a 2026-12-10T10:30:00Z 2026-12-10T10:40:00Z workflow_dispatch),$(run_obj 9010 completed success 5a5a 2026-12-10T10:00:00Z 2026-12-10T10:15:00Z workflow_dispatch)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: mutating registry_host_replace newer than green manual-rerun is bad" "$(res zero_drift)" "bad"
ok "Fork-2 zero_drift: evidence names registry_host_replace" "$(grep -q 'registry_host_replace' <<< "$(evid zero_drift)"; echo $?)"

fresh jb2-merge
fx "$A/runs/9031/jobs?filter=latest&per_page=100" "$JOBS_MUTATING_BASTION"
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9031 completed success 5a5a 2026-12-10T10:30:00Z 2026-12-10T10:40:00Z workflow_dispatch),$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z push)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: mutating bastion_host_replace newer than green push is bad" "$(res zero_drift)" "bad"
ok "Fork-2 zero_drift: evidence names bastion_host_replace" "$(grep -q 'bastion_host_replace' <<< "$(evid zero_drift)"; echo $?)"

fresh jb2-merge
fx "$A/runs/9032/jobs?filter=latest&per_page=100" "$JOBS_PREFLIGHT_FAIL"
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9032 completed failure 5a5a 2026-12-10T10:30:00Z 2026-12-10T10:32:00Z workflow_dispatch),$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z push)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: failed preflight dispatch newer than green push is bad" "$(res zero_drift)" "bad"

fresh jb2-merge
fx "$A/runs/9010/jobs?filter=latest&per_page=100" "$JOBS_MANUAL_RERUN_FAIL"
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9010 completed failure 5a5a 2026-12-10T10:00:00Z 2026-12-10T10:15:00Z workflow_dispatch),$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z push)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: failed manual-rerun newer than green push is bad" "$(res zero_drift)" "bad"

fresh jb2-merge
m_zd_setup_manual_rerun
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9005 completed failure 5a5a 2026-12-10T10:30:00Z 2026-12-10T10:35:00Z push),$(run_obj 9010 completed success 5a5a 2026-12-10T10:00:00Z 2026-12-10T10:15:00Z workflow_dispatch)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: failed push newer than green manual-rerun is bad" "$(res zero_drift)" "bad"

fresh jb2-merge
m_zd_setup_manual_rerun
fx "$A/jobs/7010/logs" $'2026-12-10T10:05:00.0000000Z Plan: 1 to add, 0 to change, 0 to destroy.\n2026-12-10T10:10:00.0000000Z No changes. Your infrastructure matches the configuration.'
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9010 completed success 5a5a 2026-12-10T10:00:00Z 2026-12-10T10:15:00Z workflow_dispatch)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: manual-rerun with plan_n=1 is bad" "$(res zero_drift)" "bad"

fresh jb2-merge
m_zd_setup_manual_rerun
fx "$A/jobs/7010/logs" '2026-12-10T10:05:00.0000000Z No changes. Your infrastructure matches the configuration.'
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9010 completed success 5a5a 2026-12-10T10:00:00Z 2026-12-10T10:15:00Z workflow_dispatch)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: manual-rerun with nc_n!=2 is bad" "$(res zero_drift)" "bad"

fresh jb2-merge
m_zd_setup_manual_rerun
fx "$A/runs/9010/jobs?filter=latest&per_page=100" "$(jq -c '.jobs[1].steps[2].conclusion = "skipped"' <<< "$JOBS_MANUAL_RERUN")"
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9010 completed success 5a5a 2026-12-10T10:00:00Z 2026-12-10T10:15:00Z workflow_dispatch)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: manual-rerun with skipped allow-list plan step is bad" "$(res zero_drift)" "bad"

fresh jb2-merge
m_zd_setup_manual_rerun
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9010 completed success 5a5a 2026-12-09T09:00:00Z 2026-12-09T09:40:00Z workflow_dispatch)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: stale manual-rerun (>86400s) is bad" "$(res zero_drift)" "bad"

fresh jb2-merge
m_zd_setup_manual_rerun
prev_zd="$(snap)"
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9010 completed success "$prev_zd" 2026-12-10T10:00:00Z 2026-12-10T10:15:00Z workflow_dispatch)]}"
printf '# post-manual-rerun infra edit\n' >> "$FX/root/apps/web-platform/infra/bastion.test.sh"
act_run jb2-merge
eq "Fork-2 zero_drift: infra diff after manual-rerun sha is bad" "$(res zero_drift)" "bad"

fresh jb2-merge
fxrc "$A/runs/9020/jobs?filter=latest&per_page=100"
fxrc "$A/runs/9020/jobs?filter=latest&per_page=30"
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9020 completed success 5a5a 2026-12-10T10:30:00Z 2026-12-10T10:35:00Z workflow_dispatch),$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z push)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: unreadable jobs on dispatch candidate is unverified" "$(res zero_drift)" "unverified"

fresh jb2-merge
fx "$A/runs/9020/jobs?filter=latest&per_page=100" "$JOBS_ENTRYPOINT_AUDIT"
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9020 completed success 5a5a 2026-12-10T10:30:00Z 2026-12-10T10:35:00Z workflow_dispatch)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: only read-only entrypoint_audit dispatches in window is unverified" "$(res zero_drift)" "unverified"

fresh jb2-merge
fx "$A/runs/1001/jobs?filter=all&per_page=30" "$(cat "$FX/api/$(key "$A/runs/1001/jobs?filter=all&per_page=100")")"
fx "$A/runs/1001/jobs?filter=all&per_page=100" '{"not_jobs":123}'
act_run jb2-merge
eq "Fork-1 _reh_runs: malformed JSON on per_page=100 falls back cleanly to per_page=30 (base_check ok)" "$(res base_check)" "ok"

fresh jb2-merge
fx "$A/runs/9001/jobs?filter=latest&per_page=100" '{"jobs":[{"name":"apply","conclusion":"success","steps":[]}]}'
fx "$A/runs/9001/jobs?filter=latest&per_page=30" '{"jobs":[{"id":7001,"name":"","conclusion":"success","steps":[]}]}'
act_run jb2-merge
eq "Fork-1 _jobs: missing job id or empty job name fails shape check closed (zero_drift unverified)" "$(res zero_drift)" "unverified"

fresh jb2-merge
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[{\"id\":9040,\"status\":\"completed\",\"conclusion\":\"success\",\"head_sha\":\"5a5a\",\"created_at\":\"2026-12-10T10:30:00Z\",\"updated_at\":\"2026-12-10T10:35:00Z\",\"event\":\"workflow_dispatch\",\"head_branch\":\"main\",\"head_repository\":{\"full_name\":\"someone-else/soleur\"}},$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z push)]}"
act_run jb2-merge
eq "Fork-2 zero_drift: fork-repo dispatch is ignored for same-repo push" "$(res zero_drift)" "ok"

fresh jb2-merge
fx "$A/runs/9041/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7501,"name":"preflight","conclusion":"success","steps":[]},{"id":7502,"name":"apply","conclusion":"skipped","steps":[]},{"id":7503,"name":"entrypoint_audit","conclusion":"skipped","steps":[]}]}'
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9041 completed success 5a5a 2026-12-10T10:30:00Z 2026-12-10T10:32:00Z workflow_dispatch),$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z push)]}"
act_run jb2-merge
eq "Fork-2 P1 zero_drift: preflight-only dispatch with entrypoint_audit skipped is bad (not skipped)" "$(res zero_drift)" "bad"

fresh jb2-merge
fx "$A/runs/9042/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7511,"name":"preflight","conclusion":"success","steps":[]},{"id":7512,"name":"entrypoint_audit","conclusion":"failure","steps":[]},{"id":7513,"name":"apply","conclusion":"skipped","steps":[]}]}'
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9042 completed failure 5a5a 2026-12-10T10:30:00Z 2026-12-10T10:35:00Z workflow_dispatch),$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z push)]}"
act_run jb2-merge
eq "Fork-2 P1 zero_drift: failed entrypoint_audit dispatch is bad (not skipped)" "$(res zero_drift)" "bad"

fresh jb2-merge
fx "$A/runs/9043/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7521,"name":"preflight","conclusion":"success","steps":[]},{"id":7522,"name":"registry_host_replace","conclusion":"cancelled","steps":[]},{"id":7523,"name":"apply","conclusion":"skipped","steps":[]}]}'
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9043 completed cancelled 5a5a 2026-12-10T10:30:00Z 2026-12-10T10:35:00Z workflow_dispatch),$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z push)]}"
act_run jb2-merge
eq "Fork-2 P1/P2 zero_drift: cancelled mutating workflow_dispatch newer than green push is bad" "$(res zero_drift)" "bad"

fresh jb2-merge
fx "$A/runs/9044/jobs?filter=latest&per_page=100" "$JOBS_MUTATING_BASTION"
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z push),$(run_obj 9044 completed success 5a5a 2026-12-10T08:00:00Z 2026-12-10T10:40:00Z workflow_dispatch)]}"
act_run jb2-merge
eq "Fork-2 P2 zero_drift: reviewer-gated mutating dispatch (older created_at, newer updated_at) is bad" "$(res zero_drift)" "bad"

echo "=== review rows: timestamps and clock ==="
fresh post-flip-after; fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50" "{\"workflow_runs\":[$(run_obj 9501 completed cancelled 5e2 2026-12-10T10:00:10Z 2026-12-10T10:01:00Z),$(run_obj 9502 completed success 5e3 2026-12-10T10:01:10Z 2026-12-10T16:30:00Z)]}"; act_run post-flip-after
eq "N10 uf_a_after: a re-run that moves the during run's updated_at does not move the U5 window (the jump_up line's own time is read)" "$(res uf_a_after)" "ok"
fresh post-flip; t="$(date -u -d "@$((NOW + 600))" '+%Y-%m-%d %H:%M:%S').000000"
printf '{"dt":"%s","raw":"{\\"CONTAINER_NAME\\":\\"soleur-web-platform\\",\\"_SYSTEMD_UNIT\\":\\"docker.service\\",\\"host_name\\":\\"soleur-web-platform\\",\\"message\\":\\"agent_sessions_live=0\\"}"}\n' "$t" >> "$FX/bsq_$(bsq_file 'agent_sessions_live=')"; act_run post-flip
eq "N11 uf_c_during: a control row 10 minutes in the future (this clock behind) does not prove freshness" "$(res uf_c_during)" "unverified"
# T2: _now() refreshes inside it_uf_c after betterstack-query.sh returns (when JFP_NOW is not pinned), so an 8-min base_check does not make fresh control rows appear in the future.
fresh jb2-merge
T2_BIN="$FX/t2bin"; mkdir -p "$T2_BIN"; echo 0 > "$FX/t2_adv"; REAL_DATE="$(command -v date)"
cat > "$T2_BIN/date" <<DATE_STUB
#!/usr/bin/env bash
if [[ "\$*" == "-u +%s" ]]; then
  if [[ "\$(cat "$FX/t2_adv" 2>/dev/null)" == 1 ]]; then echo $((NOW + 480)); else echo $NOW; fi
  exit 0
fi
exec "$REAL_DATE" "\$@"
DATE_STUB
chmod +x "$T2_BIN/date"
t2_row="$(date -u -d "@$((NOW + 450))" '+%Y-%m-%d %H:%M:%S').000000"
printf '{"dt":"%s","raw":"{\\"CONTAINER_NAME\\":\\"soleur-web-platform\\",\\"_SYSTEMD_UNIT\\":\\"docker.service\\",\\"host_name\\":\\"soleur-web-platform\\",\\"message\\":\\"agent_sessions_live=0\\"}"}\n{"dt":"%s","raw":"{\\"CONTAINER_NAME\\":\\"soleur-web-platform\\",\\"_SYSTEMD_UNIT\\":\\"docker.service\\",\\"host_name\\":\\"soleur-web-2\\",\\"message\\":\\"agent_sessions_live=0\\"}"}\n' "$t2_row" "$t2_row" > "$FX/bsq_$(bsq_file 'agent_sessions_live=')"
sed -i "1i echo 1 > \"$FX/t2_adv\"" "$FX/root/scripts/betterstack-query.sh"
sync_root
mapfile -t _t2_args < "$FX/args"
OUT="$(env -i PATH="$T2_BIN:$STUB:/usr/bin:/bin" HOME="$WORK" JFP_TEST=1 JFP_ROOT="$FX/root" JFP_FX="$FX" \
  BS_TOKEN=fixture-token-not-a-secret BETTERSTACK_API_TOKEN_READONLY=fixture-bs-ro-token \
  BETTERSTACK_QUERY_HOST=fixture.invalid BETTERSTACK_QUERY_USERNAME=fixture BETTERSTACK_QUERY_PASSWORD=fixture-pw \
  DOPPLER_PROJECT=soleur DOPPLER_CONFIG=prd_terraform CF_ACCOUNT_ID=00000000000000000000000000000000 \
  CF_TUNNEL_ID=11111111-1111-1111-1111-111111111111 CF_API_TOKEN_TUNNEL_READ=fixture-cf-tunnel-read \
  "$BASH" "$SUT" --act jb2-merge "${_t2_args[@]}" 2> "$FX/err")"
eq "T2 uf_c_before: refreshes _now after betterstack-query.sh so +450s live rows after an 8-min scan pass" "$(res uf_c_before)" "ok"


echo "=== review rows: CTO rulings D3, D6, D8, D9, D10 ==="
fresh jb1-merge; fx pr_501 "$(jq '.isDraft = true' <<< "$(pr_obj 501 OPEN feat-jb1 revert-jb1 bbbb null null "$GREEN")")"; act_run jb1-merge
eq "D3 revert_branch_green: a draft revert PR is unverified (the full battery runs only once ready)" "$(res revert_branch_green)" "unverified"
ok "D3 ... and the evidence names the owner's gh pr ready" "$(grep -q 'gh pr ready 501' <<< "$(evid revert_branch_green)"; echo $?)"
fresh jb1-merge; fx pr_501 "$(pr_obj 501 OPEN feat-jb1 revert-jb1 bbbb null null '[{"__typename":"StatusContext","context":"cla","state":"SUCCESS"}]')"; act_run jb1-merge
eq "D3 revert_branch_green: no test check at all is unverified" "$(res revert_branch_green)" "unverified"
fresh jb2-merge; fx pr_600 "$(pr_obj 600 OPEN main feat-jb2 dddd null null "$RED")"; echo 'SOLEUR_CI_HEAD_VERDICT state=full-decided pr=600 sha=dddd run=9 reason=green-test' > "$FX/chv_600"; act_run jb2-merge
eq "D3 guard2_green: a stale red test row whose CI head verdict is green-test reads ok" "$(res guard2_green)" "ok"
fresh jb2-merge; fx pr_600 "$(pr_obj 600 OPEN main feat-jb2 dddd null null "$RED")"; echo 'SOLEUR_CI_HEAD_VERDICT state=pending-full pr=600 sha=dddd run=none reason=queued' > "$FX/chv_600"; act_run jb2-merge
eq "D3 guard2_green: a red test row with an undecided CI head verdict is unverified" "$(res guard2_green)" "unverified"
fresh jb2-merge; fx pr_600 "$(pr_obj 600 OPEN main feat-jb2 dddd null null '[{"__typename":"CheckRun","name":"test","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"lint","status":"COMPLETED","conclusion":"FAILURE"}]')"
echo 'SOLEUR_CI_HEAD_VERDICT state=full-decided pr=600 sha=dddd run=9 reason=green-test' > "$FX/chv_600"; act_run jb2-merge
eq "D3 guard2_green: a red check other than test is bad, whatever the CI head verdict" "$(res guard2_green)" "bad"
m_ufb_one_nosess() { printf 'host=web-1 host_verdict=MARKERS_PRESENT markers=3\nhost=web-2 host_verdict=NO_SESSIONS markers=0\nverdict=MARKERS_PRESENT exit=0 since=x\n' > "$FX/ufb"; }
m_ufb_one_host() { printf 'host=web-1 host_verdict=MARKERS_PRESENT markers=3\nverdict=MARKERS_PRESENT exit=0 since=x\n' > "$FX/ufb"; }
m_ufb_web2_zero() { printf 'host=web-1 host_verdict=MARKERS_PRESENT markers=3\nhost=web-2 host_verdict=ZERO_MARKERS_WITH_SESSIONS markers=0\nverdict=MARKERS_PRESENT exit=0 since=x\n' > "$FX/ufb"; }
fresh jb2-merge; m_ufb_one_nosess; act_run jb2-merge
eq "D6 uf_b_before: overall MARKERS_PRESENT with web-2 NO_SESSIONS holds (per host)" "$(res uf_b_before)" "unverified"
fresh jb2-merge; m_ufb_one_host; act_run jb2-merge
eq "D6 uf_b_before: a missing host line is unverified" "$(res uf_b_before)" "unverified"
fresh jb2-merge; m_ufb_web2_zero; act_run jb2-merge
eq "D6 uf_b_before: web-2 zero markers with sessions is bad even under an overall MARKERS_PRESENT" "$(res uf_b_before)" "bad"
# web-2 N/A (#12867, plan U5: "N/A (LB weight 0 ...) needs its proving read printed, else unverified"; CTO ruling 2026-12-31)
W2R="$A/workflows/cf-lb-overlay.yml/runs?event=workflow_dispatch&per_page=100"
w2_run() { # <id> <status> <conclusion> <created> <updated> [branch] [attempt]
  jq -c --arg b "${6:-main}" --argjson n "${7:-1}" '.head_branch = $b | .run_attempt = $n' <<< "$(run_obj "$1" "$2" "$3" 5a5a "$4" "$5" workflow_dispatch)"
}
w2_runs() { fx "$W2R" "$(runs_all "$@")"; }
w2_jobs() { # <run id> <job> <conclusion> [apply step conclusion] [completed_at]: the whole job list, the other arms skipped
  local j o="{\"id\":${1}1,\"name\":\"lb_enabled_gate\",\"conclusion\":\"success\",\"steps\":[]},{\"id\":${1}2,\"name\":\"$2\",\"conclusion\":\"$3\",\"completed_at\":\"${5:-2026-12-09T18:04:50Z}\",\"steps\":[{\"name\":\"Terraform apply (the graded tfplan)\",\"conclusion\":\"${4:-success}\"}]}" n=2
  for j in ga_pool_update ga_overlay ga_monitor_fix ga_monitor_https staging_teardown; do
    [[ "$j" == "$2" ]] || { n=$((n + 1)); o+=",{\"id\":$1$n,\"name\":\"$j\",\"conclusion\":\"skipped\",\"completed_at\":\"${5:-2026-12-09T18:04:50Z}\",\"steps\":[]}"; }
  done
  fx "$A/runs/$1/jobs?filter=latest&per_page=100" "{\"total_count\":$n,\"jobs\":[$o]}"
  fx "$A/jobs/${1}1/logs" '2026-12-09T18:01:00.0000000Z gate open'
}
w2_log() { # <run id> <mode> <weight>
  fx "$A/jobs/${1}2/logs" "2026-12-09T18:02:00.0000000Z   POOL_UPDATE_MODE: $2
2026-12-09T18:02:00.0000000Z   WEB2_LB_WEIGHT: $3"
}
w2_ufb() { printf 'host=web-1 host_verdict=%s markers=1 reporter_rows=960 live_rows=1\nhost=web-2 host_verdict=%s markers=0 reporter_rows=960 live_rows=0 %snewest_live=0\nverdict=MARKERS_PRESENT exit=0 since=x\n' "$1" "$2" "${3-reporter_minutes=960 }" > "$FX/ufb"; }
w2_since() { sed -i "/^--since\$/{n;s/.*/$1/}" "$FX/args"; }
W2_DRAIN="$(w2_run 9801 completed success 2026-12-09T18:00:00Z 2026-12-09T18:05:00Z)"
m_w2_drained() { w2_ufb MARKERS_PRESENT NO_SESSIONS; w2_runs "$W2_DRAIN"; w2_jobs 9801 ga_pool_update success; w2_log 9801 drain 0; }
fresh jb2-merge; m_w2_drained; act_run jb2-merge
eq "NA uf_b_before: web-2 NO_SESSIONS behind a proven drain is ok, and the act can GO" "$(res uf_b_before)/$(verdict)" "ok/GO"
ok "NA ... and the evidence prints the proving read" "$(grep -q 'web-1 MARKERS_PRESENT, web-2=N/A weight=0 run=9801 web2_minutes=960/960' <<< "$(evid uf_b_before)"; echo $?)"
ok "NA ... every line still matches the grammar, with no refused gh call" "$(grammar_ok && [[ ! -s "$FX/refused" ]]; echo $?)"
fresh post-flip-after; m_w2_drained; act_run post-flip-after
eq "NA uf_b_during and uf_b_after: the same proof counts after the merge" "$(res uf_b_during)/$(res uf_b_after)/$(verdict)" "ok/ok/GO"
fresh jb2-merge; echo uf_b_before > "$FX/only_item"; act_run jb2-merge
ok "NA with both hosts MARKERS_PRESENT the overlay runs are not read" "$(! grep -q cf-lb-overlay "$FX/calls"; echo $?)"
fresh jb2-merge; m_w2_drained; w2_runs "$(w2_run 9802 completed success 2026-12-09T18:30:00Z 2026-12-09T18:31:00Z)" "$W2_DRAIN"; w2_jobs 9802 staging_teardown success; echo uf_b_before > "$FX/only_item"; act_run jb2-merge
eq "NA a newer run whose production arms were all skipped is passed over" "$(res uf_b_before)" "ok"
# a fork's pull_request run can carry the head branch name main, the job names and the log lines; it cannot be a dispatch
ok "NA the run list holds dispatches only, and goes back 92 days" "$(grep -qF 'cf-lb-overlay.yml/runs?event=workflow_dispatch&per_page=100&created=>=2026-09-09T12:00:00Z' "$FX/calls"; echo $?)"
na_ok() { # <label> <mutation...>: uf_b_before alone, still ok
  local l="$1"; shift; fresh jb2-merge; m_w2_drained; "$@"; echo uf_b_before > "$FX/only_item"; act_run jb2-merge; eq "NA ok: $l" "$(res uf_b_before)" "ok"; }
m_w2_made() { w2_runs "$(w2_run 9801 completed success "$1" 2026-12-09T18:05:00Z)"; }
m_w2_rows() { [[ -z "$2" ]] || w2_since "$2"; w2_ufb MARKERS_PRESENT NO_SESSIONS "$1"; }
na_ok "the drain was created exactly 31 days ago" m_w2_made 2026-11-09T12:00:00Z
na_ok "10 of 960 minutes missing" m_w2_rows "reporter_minutes=950 " ""
na_ok "30 minutes, none missing" m_w2_rows "reporter_minutes=30 " 2026-12-10T11:30:00Z
na_ok "6 of 120 minutes missing (5 percent)" m_w2_rows "reporter_minutes=114 " 2026-12-10T10:00:00Z
# the signal read takes 180 s: 32 minutes with a row is 1 missing of 33 at its start, 4 of 36 at its end
fresh jb2-merge; m_w2_drained; m_w2_rows "reporter_minutes=32 " 2026-12-10T11:27:00Z; W2_BIN="$FX/w2bin"; mkdir -p "$W2_BIN"
printf '#!/usr/bin/env bash\n[[ "$*" == "-u +%%s" ]] || exec %s "$@"\n[[ -f "%s/w2_read" ]] && echo %s || echo %s\n' "$(command -v date)" "$FX" "$((NOW + 180))" "$NOW" > "$W2_BIN/date"; chmod +x "$W2_BIN/date"
sed -i "1i : > \"$FX/w2_read\"" "$FX/root/scripts/followthroughs/git-data-replication-signal.sh"
printf '%s\n' JFP_NOW= "PATH=$W2_BIN:$STUB:/usr/bin:/bin" > "$FX/env_extra"; echo uf_b_before > "$FX/only_item"; act_run jb2-merge
ok "NA minutes that pass during a slow read count as missing" "$(grep -q 'web2_minutes=32/36, want' <<< "$(evid uf_b_before)"; echo $?)"
m_w2_hosts() { m_w2_drained; w2_ufb "$1" "$2"; }
m_w2_serve() { m_w2_drained; w2_log 9801 serve 1; }
m_w2_both_weights() { m_w2_drained; fx "$A/jobs/98012/logs" "2026-12-09T18:02:00.0000000Z   POOL_UPDATE_MODE: drain
2026-12-09T18:02:00.0000000Z   WEB2_LB_WEIGHT: 0
2026-12-09T18:02:01.0000000Z   WEB2_LB_WEIGHT: 1"; }
m_w2_no_weight() { m_w2_drained; fx "$A/jobs/98012/logs" '2026-12-09T18:02:00.0000000Z   POOL_UPDATE_MODE: drain'; }
m_w2_serve_mode() { m_w2_drained; w2_log 9801 serve 0; }
m_w2_newer() { # <status> <conclusion> <job conclusion>: a newer production run
  m_w2_drained; w2_runs "$(w2_run 9803 "$1" "$2" 2026-12-09T19:00:00Z 2026-12-09T19:05:00Z)" "$W2_DRAIN"; w2_jobs 9803 ga_pool_update "$3"; w2_log 9803 serve 1; }
m_w2_newer_other() { m_w2_newer completed success success; w2_jobs 9803 ga_monitor_fix success success 2026-12-09T19:04:50Z; w2_log 9803 drain 0; }
m_w2_old_in_flight() { m_w2_drained; w2_runs "$W2_DRAIN" "$(w2_run 9800 in_progress null 2026-12-05T10:00:00Z 2026-12-09T17:00:00Z)"; }
m_w2_old_rerun() { m_w2_drained; w2_runs "$W2_DRAIN" "$(w2_run 9800 completed success 2026-12-05T10:00:00Z 2026-12-09T19:00:00Z main 2)"; }
m_w2_rerun() { m_w2_drained; w2_runs "$(w2_run 9801 completed success 2026-12-09T18:00:00Z 2026-12-09T18:05:00Z main 2)"; }
m_w2_branch() { m_w2_drained; w2_runs "$(w2_run 9801 completed success 2026-12-09T18:00:00Z 2026-12-09T18:05:00Z feat-x)"; }
m_w2_failed() { m_w2_drained; w2_runs "$(w2_run 9801 completed failure 2026-12-09T18:00:00Z 2026-12-09T18:05:00Z)"; w2_jobs 9801 ga_pool_update failure; }
m_w2_apply_skip() { m_w2_drained; w2_jobs 9801 ga_pool_update success skipped; }
m_w2_late_drain() { m_w2_drained; w2_runs "$(w2_run 9801 completed success 2026-12-09T19:58:00Z 2026-12-09T20:00:00Z)"; }
m_w2_newer_jobs() { m_w2_newer completed success success; fx "$A/runs/9803/jobs?filter=latest&per_page=100" "$1"; }
m_w2_newer_unread() { m_w2_newer completed success success; fxrc "$A/runs/9803/jobs?filter=latest&per_page=100"; }
m_w2_newer_arm() { m_w2_newer completed success success; w2_jobs 9803 "$1" success; }
m_w2_newer_again() { m_w2_drained; w2_runs "$(w2_run 9802 completed success 2026-12-09T18:30:00Z 2026-12-09T18:31:00Z main 2)" "$W2_DRAIN"; w2_jobs 9802 staging_teardown success; }
m_w2_oldest_first() { m_w2_newer completed success success; w2_runs "$W2_DRAIN" "$(w2_run 9803 completed success 2026-12-09T19:00:00Z 2026-12-09T19:05:00Z)"; }
m_w2_old_at() { m_w2_drained; w2_runs "$W2_DRAIN" "$(w2_run 9800 completed success 2026-12-05T10:00:00Z "$1")"; }
m_w2_run_red() { m_w2_drained; w2_runs "$(w2_run 9801 completed failure 2026-12-09T18:00:00Z 2026-12-09T18:05:00Z)"; }
m_w2_harmless_only() { m_w2_drained; w2_runs "$(w2_run 9802 completed success 2026-12-09T18:30:00Z 2026-12-09T18:31:00Z)"; w2_jobs 9802 staging_teardown success; }
m_w2_no_end() { m_w2_drained; w2_jobs 9801 ga_pool_update success success none; }
m_w2_too_old() { m_w2_drained; m_w2_made 2026-11-09T11:59:59Z; }
m_w2_gap() { m_w2_drained; m_w2_rows "$1" "$2"; }
m_w2_none() { m_w2_drained; w2_runs; }
m_w2_short() { m_w2_drained; fx "$W2R" "{\"total_count\":2,\"workflow_runs\":[$W2_DRAIN]}"; }
m_w2_err() { m_w2_drained; "$1" "$2"; }
m_w2_no_jobs() { m_w2_drained; fx "$A/runs/9801/jobs?filter=latest&per_page=100" '{"total_count":0,"jobs":[]}'; }
only() { printf '%s\n' "$1" > "$FX/only_item"; shift; "$@"; }   # <item> <mutation...>: the act reads that item alone
rows_begin
row jb2-merge uf_b_before unverified "NA never for web-1: web-1 NO_SESSIONS, web-2 MARKERS_PRESENT" only uf_b_before m_w2_hosts NO_SESSIONS MARKERS_PRESENT
row jb2-merge uf_b_before unverified "NA needs web-1 MARKERS_PRESENT (web-1 PENDING)" only uf_b_before m_w2_hosts PENDING NO_SESSIONS
row jb2-merge uf_b_before unverified "NA never for web-2 PENDING" only uf_b_before m_w2_hosts MARKERS_PRESENT PENDING
row jb2-merge uf_b_before unverified "NA never for web-2 READ_UNCLEAN" only uf_b_before m_w2_hosts MARKERS_PRESENT READ_UNCLEAN
row jb2-merge uf_b_before bad "NA never for web-2 ZERO_MARKERS_WITH_SESSIONS" only uf_b_before m_w2_hosts MARKERS_PRESENT ZERO_MARKERS_WITH_SESSIONS
row jb2-merge uf_b_before unverified "NA the newest pool update set weight 1" only uf_b_before m_w2_serve
row jb2-merge uf_b_before unverified "NA the run logs weight 0 and weight 1" only uf_b_before m_w2_both_weights
row jb2-merge uf_b_before unverified "NA the run logs no weight" only uf_b_before m_w2_no_weight
row jb2-merge uf_b_before unverified "NA the run's mode is not drain" only uf_b_before m_w2_serve_mode
row jb2-merge uf_b_before unverified "NA a newer serve run" only uf_b_before m_w2_newer completed success success
row jb2-merge uf_b_before unverified "NA a newer failed pool update" only uf_b_before m_w2_newer completed failure failure
row jb2-merge uf_b_before unverified "NA a newer cancelled pool update" only uf_b_before m_w2_newer completed cancelled cancelled
row jb2-merge uf_b_before unverified "NA a newer run waiting for approval" only uf_b_before m_w2_newer waiting null null
row jb2-merge uf_b_before unverified "NA a newer run of another production arm" only uf_b_before m_w2_newer_other
row jb2-merge uf_b_before unverified "NA an older run is in flight again" only uf_b_before m_w2_old_in_flight
row jb2-merge uf_b_before unverified "NA an older run was re-run after the drain" only uf_b_before m_w2_old_rerun
row jb2-merge uf_b_before unverified "NA the drain itself was re-run" only uf_b_before m_w2_rerun
row jb2-merge uf_b_before unverified "NA the drain did not run from main" only uf_b_before m_w2_branch
row jb2-merge uf_b_before unverified "NA the drain failed" only uf_b_before m_w2_failed
row jb2-merge uf_b_before unverified "NA the drain's apply step was skipped" only uf_b_before m_w2_apply_skip
row jb2-merge uf_b_before unverified "NA --since is not later than the drain's end" only uf_b_before m_w2_late_drain
row jb2-merge uf_b_before unverified "NA no overlay run in the window" only uf_b_before m_w2_none
row jb2-merge uf_b_before unverified "NA the run list is incomplete" only uf_b_before m_w2_short
row jb2-merge uf_b_before unverified "NA the run list is unreadable" only uf_b_before m_w2_err fxrc "$W2R"
row jb2-merge uf_b_before unverified "NA the drain's jobs are unreadable" only uf_b_before m_w2_err fxrc "$A/runs/9801/jobs?filter=latest&per_page=100"
row jb2-merge uf_b_before unverified "NA the drain lists no job" only uf_b_before m_w2_no_jobs
row jb2-merge uf_b_before unverified "NA the drain's log is unreadable" only uf_b_before m_w2_err fxrc "$A/jobs/98012/logs"
row jb2-merge uf_b_before unverified "NA a newer run's jobs are unreadable" only uf_b_before m_w2_newer_unread
row jb2-merge uf_b_before unverified "NA a newer run lists no job" only uf_b_before m_w2_newer_jobs '{"total_count":0,"jobs":[]}'
row jb2-merge uf_b_before unverified "NA a newer run's job list is short" only uf_b_before m_w2_newer_jobs '{"total_count":7,"jobs":[{"id":98031,"name":"lb_enabled_gate","conclusion":"success","steps":[]},{"id":98033,"name":"ga_pool_update","conclusion":"skipped","steps":[]}]}'
row jb2-merge uf_b_before unverified "NA a newer run's whole list does not name the pool job" only uf_b_before m_w2_newer_jobs '{"total_count":1,"jobs":[{"id":98031,"name":"lb_enabled_gate","conclusion":"success","steps":[]}]}'
row jb2-merge uf_b_before unverified "NA a newer run of the overlay arm" only uf_b_before m_w2_newer_arm ga_overlay
row jb2-merge uf_b_before unverified "NA a newer run of the monitor arm" only uf_b_before m_w2_newer_arm ga_monitor_https
row jb2-merge uf_b_before unverified "NA a newer staging run on its second attempt" only uf_b_before m_w2_newer_again
row jb2-merge uf_b_before unverified "NA the newer serve run is listed last" only uf_b_before m_w2_oldest_first
row jb2-merge uf_b_before unverified "NA an older run changed in the second the drain job ended" only uf_b_before m_w2_old_at 2026-12-09T18:04:50Z
row jb2-merge uf_b_before unverified "NA the pool job passed and the run failed" only uf_b_before m_w2_run_red
row jb2-merge uf_b_before unverified "NA only a staging run in the window" only uf_b_before m_w2_harmless_only
row jb2-merge uf_b_before unverified "NA the drain job's end is unreadable" only uf_b_before m_w2_no_end
row jb2-merge uf_b_before unverified "NA the drain is a second more than 31 days old" only uf_b_before m_w2_too_old
row jb2-merge uf_b_before unverified "NA 11 of 960 minutes missing" only uf_b_before m_w2_gap 'reporter_minutes=949 ' ''
row jb2-merge uf_b_before unverified "NA 29 minutes only" only uf_b_before m_w2_gap 'reporter_minutes=29 ' 2026-12-10T11:31:00Z
row jb2-merge uf_b_before unverified "NA 7 of 120 minutes missing (over 5 percent)" only uf_b_before m_w2_gap 'reporter_minutes=113 ' 2026-12-10T10:00:00Z
row jb2-merge uf_b_before unverified "NA no minute count for web-2" only uf_b_before m_w2_gap '' ''
row post-flip-after uf_b_during unverified "NA a newer serve run" only uf_b_during m_w2_newer completed success success
row post-flip-after uf_b_after unverified "NA a newer serve run" only uf_b_after m_w2_newer completed success success
rows_end
fresh jb2-merge; t="$(date -u -d "@$((NOW - 30))" '+%Y-%m-%d %H:%M:%S').000000"
printf '{"dt":"%s","raw":"{\\"CONTAINER_NAME\\":\\"soleur-web-platform\\",\\"_SYSTEMD_UNIT\\":\\"docker.service\\",\\"host_name\\":\\"soleur-web-platform\\",\\"message\\":\\"agent_sessions_live=0\\"}"}\n{"dt":"%s","raw":"{\\"CONTAINER_NAME\\":\\"soleur-web-platform\\",\\"_SYSTEMD_UNIT\\":\\"docker.service\\",\\"host_name\\":\\"soleur-other\\",\\"message\\":\\"agent_sessions_live=0\\"}"}\n' "$t" "$t" > "$FX/bsq_$(bsq_file 'agent_sessions_live=')"; act_run jb2-merge
eq "D9 uf_c_before: a control read with no web-2 row is unverified (an unknown host does not stand in)" "$(res uf_c_before)" "unverified"
fresh jb2-merge; t="$(date -u -d "@$((NOW - 30))" '+%Y-%m-%d %H:%M:%S').000000"
printf '{"dt":"%s","raw":"{\\"CONTAINER_NAME\\":\\"soleur-web-platform\\",\\"_SYSTEMD_UNIT\\":\\"docker.service\\",\\"host_name\\":\\"soleur-inngest-prd\\",\\"message\\":\\"agent_sessions_live=0\\"}"}\n{"dt":"%s","raw":"{\\"CONTAINER_NAME\\":\\"soleur-web-platform\\",\\"_SYSTEMD_UNIT\\":\\"docker.service\\",\\"host_name\\":\\"soleur-web-2\\",\\"message\\":\\"agent_sessions_live=0\\"}"}\n' "$t" "$t" > "$FX/bsq_$(bsq_file 'agent_sessions_live=')"; act_run jb2-merge
eq "D9 uf_c_before: soleur-inngest-prd maps to web-1 (the signal script's mapping)" "$(res uf_c_before)" "ok"
fresh jb1-merge; f1="$FX/api/$(key "$A/workflows/infra-validation.yml/runs?per_page=100")"; jq -c '.total_count = 1000' "$f1" > "$f1.n" && mv "$f1.n" "$f1"; act_run jb1-merge
eq "D9 base_check: a day at the API's 1,000-result cap is unverified, not a truncated window" "$(res base_check)" "unverified"
ok "D9 ... and the evidence names the cap" "$(grep -q 'result cap' <<< "$(evid base_check)"; echo $?)"
x_one_branch() { ex $((L + 60)) A; ex $((L + 120)) A; ex $((L + 10800)) G; }
x_pr_reds() { EXEV=pull_request EXBR=feat-y ex $((L + 60)) F; EXEV=pull_request EXBR=feat-y ex $((L + 120)) F; EXEV=pull_request EXBR=feat-z ex $((L + 150)) F; ex $((L + 10800)) G; }
fresh jb1-merge; x_reh_tail x_one_branch; act_run jb1-merge
eq "D10 outage_episode: an archive episode on one branch only is not an outage" "$(res outage_episode)" "bad"
fresh jb1-merge; x_reh_tail x_pr_reds; act_run jb1-merge
eq "D10 base_check: reds on pull_request branches do not count in main's rate or open episode" "$(grep -oE 'n=[0-9]+ red=[0-9]+' <<< "$(evid base_check)")" "n=49 red=0"
fresh later-act; fx "$IVR" '{"workflow_runs":[]}'; act_run later-act
eq "D8 r11_lock_row: no main push run that ran the legs is unverified" "$(res r11_lock_row)" "unverified"
fresh later-act; fx "$A/jobs/7722/logs" '2026-12-10T11:10:00.0000000Z PASS apps/web-platform/infra/bastion.test.sh'; act_run later-act
eq "D8 r11_lock_row: two result lines for bastion.test.sh is unverified" "$(res r11_lock_row)" "unverified"
fresh later-act; fx "$A/jobs/7721/logs" '2026-12-10T11:11:00.0000000Z   HEAD_MSG: PASS apps/web-platform/infra/bastion.test.sh
2026-12-10T11:11:01.0000000Z RED  apps/web-platform/infra/bastion.test.sh'; act_run later-act
eq "D8 r11_lock_row: an indented echo of PASS does not hide the RED" "$(res r11_lock_row)" "bad"


echo "=== review rows: CTO rulings D1, D2, D5 ==="
SYNC_DEF="$(declare -f sync_root)"
fresh jb2-merge; act_run jb2-merge
ok "D1 the evidence is read at J-b2's head, from the durable path" "$([[ "$(res staleness_tuple)" == ok && "$(res dr2)" == ok ]]; echo $?)"
fresh jb2-merge; mv "$(EVID)" "$FX/root/knowledge-base/jb-evidence.md"; act_run jb2-merge
eq "D1 staleness_tuple: lines at the old specs-style path only are unverified" "$(res staleness_tuple)" "unverified"
fresh jb2-merge; act_run_head_pinned() { jq -c '.headRefOid = "1111111111111111111111111111111111111111"' "$FX/api/pr_600" > "$FX/x" && mv "$FX/x" "$FX/api/pr_600"; }
sync_root() { :; }; act_run_head_pinned; act_run jb2-merge
eq "D1 staleness_tuple: J-b2's head not in the local clone is unverified" "$(res staleness_tuple)" "unverified"
ok "D1 ... and the evidence names the fetch" "$(grep -q 'git fetch origin pull/600/head' <<< "$(evid staleness_tuple)"; echo $?)"
unset -f sync_root act_run_head_pinned
eval "$SYNC_DEF"
fresh jb2-merge; sed -i -E 's/(run_id=9311 started_at=)2026-12-08T10:00:00Z/\12026-12-08T09:58:00Z/' "$(EVID)"; act_run jb2-merge
eq "D2 staleness_tuple: a hand-edited started_at no longer matches the run (unverified)" "$(res staleness_tuple)" "unverified"
ok "D2 ... and the evidence says re-record" "$(grep -q 're-record with --record-arm' <<< "$(evid staleness_tuple)"; echo $?)"
fresh jb2-merge; sed -i -E 's/(run_id=9401 .* verdict=)FAIL/\1PASS/' "$(EVID)"; act_run jb2-merge
eq "D2 dr2: a FAIL run recorded as PASS is unverified" "$(res dr2)" "unverified"
fresh jb2-merge; fx "$A/runs/9311" "$(jq -c '.event = "push"' "$FX/api/$(key "$A/runs/9311")")"; act_run jb2-merge
eq "D2 staleness_tuple: a line naming a run that is not a jump-dial-probe dispatch is unverified" "$(res staleness_tuple)" "unverified"
fresh jb2-merge; fx "$A/runs/9311" "$(jq -c '.run_attempt = 2' "$FX/api/$(key "$A/runs/9311")")"; act_run jb2-merge
eq "D2 staleness_tuple: a re-run attempt is unverified" "$(res staleness_tuple)" "unverified"
fresh jb2-merge; fx "$A/jobs/99311/logs" "2026-12-08T10:06:00.0000000Z SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=PASS reason=ok hops=3 targets=3 ok=3
2026-12-08T10:06:01.0000000Z SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=PASS reason=ok hops=3 targets=3 ok=3"; act_run jb2-merge
eq "D2 staleness_tuple: two PASS verdict lines re-derive FAIL, so the PASS line does not match" "$(res staleness_tuple)" "unverified"
fresh jb2-merge; fx "$A/jobs/99311/logs" "2026-12-08T10:06:00.0000000Z   echo SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=PASS reason=ok hops=3 targets=3 ok=3"; act_run jb2-merge
eq "D2 staleness_tuple: an indented echo of the verdict is not a PASS" "$(res staleness_tuple)" "unverified"
fresh jb2-merge; sed -i -E 's/^(JB_ARM_RUN .*run_id=9311 started_at=)2026-12-08T10:00:00Z( completed_at=)2026-12-08T10:06:00Z/\12026-12-08T10:06:00Z\22026-12-08T10:00:00Z/' "$(EVID)"; act_run jb2-merge
eq "D2 staleness_tuple: started_at after completed_at is unverified" "$(res staleness_tuple)" "unverified"
fresh jb2-merge; jlog_for 2026-12-07T09:12:01Z "EVENT 2026-12-08T09:03:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=1 event=accept src=10.0.1.11 key_fp=SHA256:AnotherCiKeyFixtureAnotherCiKeyFixtureAnoth pid=7
EVENT 2026-12-08T10:02:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=2 event=accept src=10.0.1.11 key_fp=$CIFP pid=8
EVENT 2026-12-08T10:03:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=3 event=open dst=10.0.1.12:22
SOLEUR_JUMP_LOG_VERDICT outcome=jump-use reason=none events=3 holes=0 gaps=0 refused=0 rows=90 since=1 until=1796904000" 4; act_run jb2-merge
eq "D2 dr2: an accept with another key in the FAIL arm's window is bad (every window, not only the PASS one)" "$(res dr2)" "bad"
fresh jb2-merge; fx "$A/workflows/apply-web-platform-infra.yml/runs?event=workflow_dispatch&status=completed&per_page=100" "$(jq -c '.workflow_runs |= map(if .id == 9901 then .created_at = "2026-12-08T10:01:00Z" else . end)' "$FX/api/$(key "$A/workflows/apply-web-platform-infra.yml/runs?event=workflow_dispatch&status=completed&per_page=100")")"
jlog_for 2026-12-08T10:01:00Z "WARN 2026-12-08T10:03:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=1 event=start cursor=fresh
SOLEUR_JUMP_LOG_VERDICT outcome=no-jump-use reason=start events=0 holes=0 gaps=0 refused=0 rows=40 since=1 until=1796904000" 2; act_run jb2-merge
eq "D2 staleness_tuple: a replace that started after the PASS arm began is bad" "$(res staleness_tuple)" "bad"
eq "D2 dr2: ... and dr2 is bad too" "$(res dr2)" "bad"
fresh jb2-merge; jlog_for 2026-12-08T09:59:00Z "EVENT 2026-12-08T10:02:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=2 event=accept src=10.0.1.11 key_fp=$CIFP pid=8
SOLEUR_JUMP_LOG_VERDICT outcome=jump-use reason=none events=1 holes=0 gaps=0 refused=0 rows=9 since=1 until=1796904000" 4
run_sut --record-arm 9311
eq "D2 --record-arm prints the line the act then accepts" "$OUT" "$(arm_line 9311 2026-12-08T10:00:00Z 2026-12-08T10:06:00Z PASS)"
eq "D2 --record-arm exits 0" "$RC" "0"
ok "D2 --record-arm makes no write call" "$([[ ! -s "$FX/refused" ]]; echo $?)"
fresh jb2-merge; jlog_for 2026-12-08T09:59:00Z "EVENT 2026-12-08T10:02:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=2 event=accept src=10.0.1.11 key_fp=$CIFP pid=8
EVENT 2026-12-08T10:03:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=3 event=accept src=10.0.1.11 key_fp=SHA256:AnotherCiKeyFixtureAnotherCiKeyFixtureAnoth pid=9
SOLEUR_JUMP_LOG_VERDICT outcome=jump-use reason=none events=2 holes=0 gaps=0 refused=0 rows=9 since=1 until=1796904000" 4
run_sut --record-arm 9311
eq "D2 --record-arm refuses two accept keys in the window" "$RC:$OUT" "1:"
fresh jb2-merge; run_sut --record-arm 9311 --act jb2-merge
eq "D2 --record-arm with --act is a usage error" "$RC" "2"
fresh jb1-dispatch; fxrm "repos/$R/commits/main"; sync_root() { :; }; act_run jb1-dispatch
eq "D5 f7_no_inflight: main's tip unreadable is unverified" "$(res f7_no_inflight)" "unverified"
unset -f sync_root; eval "$SYNC_DEF"
fresh jb1-dispatch; sync_root() { printf '{"sha":"2222222222222222222222222222222222222222"}\n' > "$FX/api/$(key "repos/$R/commits/main")"; }; act_run jb1-dispatch
eq "D5 f7_no_inflight: main's tip not in the local clone is unverified" "$(res f7_no_inflight)" "unverified"
ok "D5 ... and the evidence names the fetch" "$(grep -q 'git fetch origin main' <<< "$(evid f7_no_inflight)"; echo $?)"
unset -f sync_root; eval "$SYNC_DEF"
fresh jb1-dispatch; act_run jb1-dispatch
ok "D5 f7_no_inflight: the evidence names main's tip" "$(grep -qE 'main=[0-9a-f]{10} ' <<< "$(evid f7_no_inflight)"; echo $?)"

fresh jb2-merge; sync_root; sync_root() { :; }; m_c2_uncalled; m_lock_moved; act_run jb2-merge
eq "D5 c2_refusal_cited reads main's tip, not the working tree (the call is gone only locally)" "$(res c2_refusal_cited)" "ok"
eq "D5 staleness_tuple reads the lock at main's tip, not the working tree's edit" "$(res staleness_tuple)" "ok"
unset -f sync_root; eval "$SYNC_DEF"

# #14586, "Before the next re-flip to the bastion". only_item keeps each row to the one item it is about.
one() { printf '%s\n' "$1" > "$FX/only_item"; act_run jb2-merge; }   # after fresh, which wipes only_item
echo "=== review rows: #14586 dr2 reads one episode (the newest PASS line's server and boot) ==="
OBOOT=ffffffffffffffffffffffffffffffff
fresh jb2-merge; arm_line 9201 2026-12-07T10:00:00Z 2026-12-07T10:06:00Z FAIL 4141 >> "$(EVID)"; one dr2
eq "#14586 dr2: an earlier line of another server is out of scope (ok)" "$(res dr2)" "ok"
ok "#14586 dr2: ... and the arm read still starts one second after the live boot" "$(grep -qx 2026-12-07T09:12:01Z "$FX/jlog_calls"; echo $?)"
fresh jb2-merge; arm_line 9201 2026-12-05T10:00:00Z 2026-12-05T10:06:00Z FAIL 4141 >> "$(EVID)"
sed -i '1i EVENT 2026-12-07T15:00:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id='"$BOOT"' ts=1 event=open dst=10.0.1.12:22' "$(jl)"; one dr2
eq "#14586 dr2: an event between the live boot and its first arm run is bad" "$(res dr2)" "bad"
fresh jb2-merge; { arm_line 9502 2026-12-10T11:24:00Z 2026-12-10T11:30:00Z FAIL; cat "$(EVID)"; } > "$FX/ev.t"; mv "$FX/ev.t" "$(EVID)"; one dr2
eq "#14586 dr2: a FAIL line of this server and boot that ended 30 min ago, listed first, reopens the one-hour wait" "$(res dr2)" "unverified"
fresh jb2-merge; arm_line 9503 2026-12-08T11:00:00Z 2026-12-08T11:06:00Z FAIL >> "$(EVID)"
sed -i '/T10:03:00Z/a EVENT 2026-12-08T11:02:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id='"$BOOT"' ts=4 event=open dst=10.0.1.12:22' "$(jl)"; one dr2
eq "#14586 dr2: an event inside a FAIL window after the PASS one is inside the episode (ok)" "$(res dr2)" "ok"
ok "#14586 dr2: ... and that event was read" "$(grep -q ' 4 events inside 3 arm window' <<< "$(evid dr2)"; echo $?)"
dr2_early() { # <tag> <boot_id> <rest>: one more line in the boot read, two minutes before the live boot's start line
  jlog_for 2026-12-07T09:00:00Z "$1 2026-12-07T09:10:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$2 ts=1 $3
WARN 2026-12-07T09:12:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=1796634720000000 event=start cursor=fresh
SOLEUR_JUMP_LOG_VERDICT outcome=not-flowing reason=start events=0 holes=0 gaps=0 refused=0 rows=40 since=1 until=1796904000" 2; one dr2
}
fresh jb2-merge; dr2_early EVENT "$BOOT" "event=open dst=10.0.1.12:22"
eq "#14586 dr2: an event of the live boot before its start line is bad" "$(res dr2)" "bad"
ok "#14586 dr2: ... and the evidence names it" "$(grep -q '2026-12-07T09:10:00Z' <<< "$(evid dr2)"; echo $?)"
fresh jb2-merge; dr2_early EVENT "$OBOOT" "event=open dst=10.0.1.12:22"
eq "#14586 dr2: an event of another boot before that start line is out of scope (ok)" "$(res dr2)" "ok"
fresh jb2-merge; dr2_early WARN "$BOOT" "event=refused unit=ssh"
eq "#14586 dr2: a refused sshd line before the start line is unverified" "$(res dr2)" "unverified"
fresh jb2-merge; dr2_early WARN "$BOOT" "event=refused unit=kernel"
eq "#14586 dr2: a refused kernel line before the start line does not block (ok)" "$(res dr2)" "ok"
fresh jb2-merge; dr2_early WARN "$BOOT" "event=refused unit=unknown"
eq "#14586 dr2: a refused unknown line before the start line is unverified" "$(res dr2)" "unverified"
fresh jb2-merge; dr2_early WARN "$BOOT" "event=gap since=unknown"
eq "#14586 dr2: a gap before the start line does not block (ok)" "$(res dr2)" "ok"
fresh jb2-merge; m_ci_other; dr2_early WARN "$BOOT" "event=refused unit=ssh"
eq "#14586 dr2: a refused line before the start line does not hide an accept with another key (bad)" "$(res dr2)" "bad"
fresh jb2-merge; arm_line 9504 2026-12-07T09:09:00Z 2026-12-07T09:11:00Z FAIL >> "$(EVID)"; dr2_early EVENT "$BOOT" "event=open dst=10.0.1.12:22"
eq "#14586 dr2: an event before the start line is bad inside a recorded window too" "$(res dr2)" "bad"
fresh jb2-merge; sed -i 's/ until=[0-9]*$/ until=1796724359/' "$(jl)"; one dr2
eq "#14586 dr2: a log proven to one second before the last arm run's end is unverified" "$(res dr2)" "unverified"
ok "#14586 dr2: ... and the evidence says how far it reaches" "$(grep -q 'proven up to 1796724359' <<< "$(evid dr2)"; echo $?)"
fresh jb2-merge; sed -i 's/ until=[0-9]*$/ until=1796724360/' "$(jl)"; one dr2
eq "#14586 dr2: a log proven to the last arm run's end is ok" "$(res dr2)" "ok"
fresh jb2-merge; jlog_for 2026-12-07T09:12:01Z 'SOLEUR_JUMP_LOG_VERDICT outcome=no-jump-use reason=none events=0 holes=0 gaps=0 refused=0 rows=9 since=1 until=1796634800' 0; one dr2
eq "#14586 dr2: a log that stops before the first arm run is unverified, not bad" "$(res dr2)" "unverified"
for it in dr2 staleness_tuple; do
  fresh jb2-merge; k="$FX/jlog_$(printf '%s' 2026-12-07T09:00:00Z | tr -c '0-9' '_')"; cp "$k" "$k.no-until"
  sed -i "/ event=start /a WARN 2026-12-10T11:50:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$OBOOT ts=2 event=start cursor=resumed" "$k"; one "$it"
  eq "#14586 $it: a reboot ten minutes ago, its start line newer than every other line, is bad" "$(res "$it")" "bad"
done
fresh jb2-merge; jlog_for 2026-12-07T09:00:00Z "EVENT 2026-12-07T09:12:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=1 event=open dst=10.0.1.12:22
$(cat "$FX/jlog_$(printf '%s' 2026-12-07T09:00:00Z | tr -c '0-9' '_')")" 2; one dr2
eq "#14586 dr2: an event in the start line's own second is bad" "$(res dr2)" "bad"
fresh jb2-merge; { arm_line 9201 2026-12-07T10:00:00Z 2026-12-07T10:06:00Z FAIL 4141; arm_line 9501 2026-12-10T11:24:00Z 2026-12-10T11:30:00Z FAIL 4242 "$OBOOT"; } >> "$(EVID)"; one dr2
eq "#14586 dr2: a line of another boot that ended 30 min ago does not reopen the one-hour wait (ok)" "$(res dr2)" "ok"
fresh jb2-merge; arm_line 9202 2026-12-08T11:00:00Z 2026-12-08T11:06:00Z FAIL 4141 >> "$(EVID)"
jlog_for 2026-12-07T09:12:01Z "EVENT 2026-12-08T10:02:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=2 event=accept src=10.0.1.11 key_fp=$CIFP pid=8
EVENT 2026-12-08T11:02:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=4 event=accept src=10.0.1.11 key_fp=$CIFP pid=9
SOLEUR_JUMP_LOG_VERDICT outcome=jump-use reason=none events=2 holes=0 gaps=0 refused=0 rows=90 since=1 until=1796904000" 4; one dr2
eq "#14586 dr2: an event inside another server's window only is bad" "$(res dr2)" "bad"
ok "#14586 dr2: ... and the evidence names the event and the scope" \
  "$(grep -q 'outside every recorded arm window of this server and boot, or up to its start line (breach runbook.*: 2026-12-08T11:02:00Z' <<< "$(evid dr2)"; echo $?)"

echo "=== review rows: #14586 staleness_tuple refuses a git-data or web-host apply that ended after the arm began (10:00:00Z) ==="
GD_REPL='Terraform apply (git-data-host -replace) — post-apply backstop'; GD_BIRTH='Terraform apply (git-data birth)'
GW_REPL='Terraform apply (web-host replace)'; GW_BIRTH='Terraform apply (web-host birth)'
gd_job() { # <job> <job conclusion> [<step conclusion> <end|null>]: the job, with its apply step when given
  local st="$GD_REPL" te="${4:-null}" steps=""
  case "$1" in git_data_host_create) st="$GD_BIRTH" ;; web_host_replace) st="$GW_REPL" ;; web_host_create) st="$GW_BIRTH" ;; esac
  [[ "$te" == null ]] || te="\"$te\""
  [[ $# -lt 3 ]] || steps="{\"name\":\"Terraform init\",\"conclusion\":\"success\",\"completed_at\":\"2026-12-08T10:01:00Z\"},{\"name\":\"$st\",\"conclusion\":\"$3\",\"completed_at\":$te}"
  printf '{"id":%s,"name":"%s","conclusion":"%s","steps":[%s]}' "$(cksum <<< "$*" | cut -d' ' -f1)" "$1" "$2" "$steps"   # one id per distinct job
}
GD_X='{"id":2,"name":"apply","conclusion":"skipped","steps":[]}'
GW="$(gd_job web_host_replace skipped),$(gd_job web_host_create skipped)"
gd_jobs() { local id="$1" f="$2" IFS=,; shift 2; fx "$A/runs/$id/jobs?filter=$f&per_page=30" "{\"total_count\":$(($# + 3)),\"jobs\":[$GD_X,$GW,$*]}"; } # <run> <all|latest> <job>...
gd_runs() { fx "$GDQ" "$(runs_all "$@")"; }
gd_run() { run_obj "$1" "${2:-completed}" "${3:-success}" 5g1 "${4:-2026-12-08T09:50:00Z}" "${5:-2026-12-08T10:30:00Z}"; } # <run> [status] [conclusion] [created] [updated]
gd_one() { gd_runs "$(gd_run 9910)"; gd_jobs 9910 all "$@"; }   # one completed run with these jobs
gd_want() { # <want> <evidence ERE> <label>
  one staleness_tuple
  eq "#14586 staleness_tuple $1: $3" "$(res staleness_tuple)" "$1"
  ok "#14586 ... evidence: $3" "$(grep -qE -- "$2" <<< "$(evid staleness_tuple)"; echo $?)"
}
GW_N='\(host key not read, counted as web-2\)'
gd_read() { ok "#14586 ... and run 9910's jobs were read" "$(grep -q 'runs/9910/jobs?filter=all' "$FX/calls"; echo $?)"; }
GD_R0="$(gd_job git_data_host_replace skipped)"; GD_C0="$(gd_job git_data_host_create skipped)"
GD_R1="$(gd_job git_data_host_replace success success 2026-12-08T10:20:00Z)"
GD_BAD='git_data_host_replace applied after the arm run began: run=9910 end='; GD_OK='equal, no host apply since'; GD_JU='run=9910 git-data or web-host jobs unreadable'
fresh jb2-merge; gd_want ok "$GD_OK" "no dispatch run since the arm"
ok "#14586 staleness_tuple: the dispatch runs are read from 90 days back, all pages" \
  "$(grep -qE -- '--paginate .*event=workflow_dispatch&per_page=100&created=>=2026-09-11T12:00:00Z' "$FX/calls"; echo $?)"
fresh jb2-merge; gd_one "$GD_R1" "$GD_C0"
gd_want bad "${GD_BAD}2026-12-08T10:20:00Z" "a replace applied at 10:20"
fresh jb2-merge; gd_one "$(gd_job git_data_host_replace failure success 2026-12-08T10:20:00Z)" "$GD_C0"
gd_want bad "$GD_BAD" "the apply succeeded and its job failed"
fresh jb2-merge; gd_one "$(gd_job git_data_host_replace failure failure 2026-12-08T10:20:00Z)" "$GD_C0"
gd_want bad "$GD_BAD" "the apply itself failed"
fresh jb2-merge; gd_one "$(gd_job git_data_host_replace success skipped 2026-12-08T10:20:00Z)" "$GD_C0"
gd_want ok "$GD_OK" "plan_only (apply step skipped, job success)"; gd_read
fresh jb2-merge; gd_one "$(gd_job git_data_host_replace failure skipped 2026-12-08T10:20:00Z)" "$GD_C0"
gd_want ok "$GD_OK" "the job failed before its apply (step skipped)"; gd_read
fresh jb2-merge; gd_one "$(gd_job git_data_host_replace success success 2026-12-08T09:59:59Z)" "$GD_C0"
gd_want ok "$GD_OK" "the apply ended one second before the arm, its run after"; gd_read
fresh jb2-merge; gd_runs "$(gd_run 9910 completed success 2026-12-08T09:50:00Z 2026-12-08T10:00:00Z)"; gd_jobs 9910 all "$(gd_job git_data_host_replace success success 2026-12-08T10:00:00Z)" "$GD_C0"
gd_want bad "${GD_BAD}2026-12-08T10:00:00Z" "the apply and its run ended the second the arm began"
fresh jb2-merge; gd_one "$(gd_job git_data_host_replace cancelled cancelled null)" "$GD_C0"
gd_want bad "${GD_BAD}none" "an apply with no end time"
fresh jb2-merge; gd_one "$(gd_job git_data_host_replace success success 0001-01-01T00:00:00Z)" "$GD_C0"
gd_want bad "${GD_BAD}0001-01-01T00:00:00Z" "an apply whose end is a zero date"
fresh jb2-merge; gd_runs "$(gd_run 9910 completed success 2026-12-08T09:50:00Z 0001-01-01T00:00:00Z)"; gd_jobs 9910 all "$GD_R1" "$GD_C0"
gd_want bad "$GD_BAD" "a run whose update time is a zero date is not skipped"
fresh jb2-merge; gd_one "$GD_R0" "$(gd_job git_data_host_create success success 2026-12-08T10:20:00Z)"
gd_want bad "git_data_host_create applied after the arm run began: run=9910" "a create applied at 10:20"
fresh jb2-merge; gd_one "$GD_R1" "$GD_C0" "$(gd_job git_data_host_replace success skipped 2026-12-08T10:25:00Z)" "$GD_C0"
gd_jobs 9910 latest "$(gd_job git_data_host_replace success skipped 2026-12-08T10:25:00Z)" "$GD_C0"
gd_want bad "$GD_BAD" "attempt 1 applied, attempt 2 did not"
fresh jb2-merge; gd_runs "$(gd_run 9910)"; fx "$A/runs/9910/jobs?filter=all&per_page=30" "{\"total_count\":6,\"jobs\":[$GD_R0,$GD_C0,$GW]}
{\"total_count\":6,\"jobs\":[$GD_R1,$GD_C0]}"
gd_want bad "$GD_BAD" "the attempt that applied is on the second jobs page"
fresh jb2-merge; gd_runs "$(gd_run 9910)"; fx "$A/runs/9910/jobs?filter=all&per_page=30" "{\"total_count\":6,\"jobs\":[$GD_R0,$GD_C0,$GW]}
{\"total_count\":6,\"jobs\":[${GD_R0/\"id\":/\"id\":9},${GD_C0/\"id\":/\"id\":9}]}"
gd_want ok "$GD_OK" "two whole jobs pages without an apply"
ok "#14586 staleness_tuple: the jobs are read from all pages" "$(grep -qE -- '--paginate .*runs/9910/jobs\?filter=all' "$FX/calls"; echo $?)"
fresh jb2-merge; gd_one "$GD_R0" "$GD_C0" "$(gd_job web_host_replace success success 2026-12-08T09:55:00Z)" "$(gd_job web_host_create failure failure 2026-12-08T10:20:00Z)"
gd_want bad "web_host_create $GW_N applied after the arm run began: run=9910 end=2026-12-08T10:20:00Z" "a web-host replace before the arm, then a failed create after it, in one run"
fresh jb2-merge; gd_one "$GD_R0" "$GD_C0" "$(gd_job web_host_replace success success 2026-12-08T10:20:00Z)"
gd_want bad "web_host_replace $GW_N applied after the arm run began: run=9910 end=2026-12-08T10:20:00Z, if it was web-2 merge its new key pin first, then record a new arm run" "a web-host replace applied at 10:20, whichever host it was"
fresh jb2-merge; gd_runs "$(gd_run 9910)"; fx "$A/runs/9910/jobs?filter=all&per_page=30" "{\"total_count\":4,\"jobs\":[$GD_X,$(gd_job web_host_replace skipped),$GD_R0,$GD_C0]}"
gd_want unverified "$GD_JU" "one of the two web-host jobs is missing from the run"
fresh jb2-merge; gd_runs "$(gd_run 9910 | sed -E 's/"updated_at":"[^"]*"/"updated_at":null/')"; gd_jobs 9910 all "$GD_R1" "$GD_C0"
gd_want bad "$GD_BAD" "a run with no update time is not skipped"
fresh jb2-merge; gd_runs "$(gd_run 9909 completed success 2026-12-08T09:40:00Z)" "$(gd_run 9910)"
gd_jobs 9909 all "$(gd_job git_data_host_replace success skipped 2026-12-08T09:45:00Z)" "$GD_C0"; gd_jobs 9910 all "$GD_R1" "$GD_C0"
gd_want bad "$GD_BAD" "a plan_only run first, the replace in a later run"
fresh jb2-merge; gd_runs "$(gd_run 9909 in_progress none 2026-12-08T09:40:00Z)" "$(gd_run 9910)"; gd_jobs 9910 all "$GD_R1" "$GD_C0"
gd_want bad "$GD_BAD" "an unfinished run first does not hide the replace"
fresh jb2-merge; gd_runs "$(gd_run 9910 waiting none 2026-12-08T09:50:00Z 2026-12-08T09:51:00Z)"
gd_want unverified "dispatch run=9910 is waiting, let it end, or cancel it while it waits for approval and then record a new arm run" "a waiting run last updated before the arm"
fresh jb2-merge; gd_runs "$(gd_run 9910 in_progress none 2026-12-08T09:50:00Z 2026-12-08T09:51:00Z)"
gd_want unverified "dispatch run=9910 is in_progress" "a run in progress last updated before the arm"
fresh jb2-merge; gd_runs "$(gd_run 9909 waiting none 2026-12-08T09:40:00Z)" "$(gd_run 9910)"; gd_jobs 9910 all "$GD_R0" "$GD_C0"
gd_want unverified "dispatch run=9909 is waiting" "a clean run does not clear an unfinished one before it"
fresh jb2-merge; gd_runs "$(gd_run 9909 completed success 2026-12-08T09:40:00Z)" "$(gd_run 9910)"; gd_jobs 9910 all "$GD_R0" "$GD_C0"
gd_want unverified "run=9909 git-data or web-host jobs unreadable" "a clean run does not clear an unreadable one before it"
fresh jb2-merge; fxrc "$GDQ"
gd_want unverified "dispatch runs unreadable" "the runs read fails"
fresh jb2-merge; gd_runs
gd_want unverified "dispatch runs unreadable" "an empty runs list"
fresh jb2-merge; gd_one "$GD_R1" "$GD_C0"; fxrc "$A/runs/9910/jobs?filter=all&per_page=30"
gd_want unverified "$GD_JU" "the jobs read fails"
fresh jb2-merge; gd_one "$GD_C0"
gd_want unverified "$GD_JU" "no replace job in the run"
fresh jb2-merge; gd_one "$GD_R0"
gd_want unverified "$GD_JU" "no create job in the run"
fresh jb2-merge; gd_one "$(gd_job git_data_host_replace success)" "$GD_C0"
gd_want unverified "$GD_JU" "a targeted job without its apply step"
fresh jb2-merge; gd_one "$GD_R1" "$(gd_job git_data_host_replace cancelled)" "$GD_C0"
gd_want bad "$GD_BAD" "attempt 1 applied, attempt 2 was cancelled with no steps"
fresh jb2-merge; gd_one "$(gd_job git_data_host_replace cancelled)" "$GD_R1" "$GD_C0"
gd_want bad "$GD_BAD" "the same two attempts listed the other way round"
fresh jb2-merge; gd_one "$(gd_job git_data_host_replace success skipped 2026-12-08T10:20:00Z | sed "s/\"steps\":\[/&{\"name\":\"$GD_BIRTH\",\"conclusion\":\"skipped\",\"completed_at\":null},/")" "$GD_C0"
gd_want unverified "$GD_JU" "two matching apply steps in one job"
fresh jb2-merge; gd_runs "$(gd_run 9910)"; fx "$A/runs/9910/jobs?filter=all&per_page=30" "{\"total_count\":5,\"jobs\":[$GD_R0,$GD_C0,$GW]}"
gd_want unverified "$GD_JU" "fewer jobs than the answer's own total_count"
fresh jb2-merge; gd_runs "$(gd_run 9910)"; fx "$A/runs/9910/jobs?filter=all&per_page=30" "{\"jobs\":[$GD_R0,$GD_C0,$GW]}"
gd_want unverified "$GD_JU" "an answer without total_count"
# The names above are fixtures; this compares the script's own with every real workflow. For git-data the host, its LUKS
# volume and its host key count, and so does every resource that depends on one of them (a target plans those too), read
# from the Terraform root. For a web host only hcloud_server.web itself counts. Only `run:` text is read: a target inside
# a called script or a composite action, an apply with no target, and a second host-changing step under another name next
# to the known apply step are not seen; nor is a bare hcloud_server.web followed by anything but the line's end, an option,
# a redirect, a pipe, `;`, `&` or `)`, because message lines name the class too.
# One exception (#14762, PR #14804, CTO ruling 2026-12-27): the per-merge `apply` job targets git-data's LUKS volume to
# update it in place. That changes no server, address, host key or attachment, so a rehearsal stays valid. inplace() holds
# only while that exact line is the job's one hit and the same step stops with exit 1 on any other action on the volume.
gd_pin() { # <root>: the git-data and web-host job names of the script and of the workflows under this root
  python3 - "$SUT" "$1" <<'PY'
import glob, os, re, sys, yaml
rd = lambda p: re.sub(r"(?m)^\s*#.*$", "", open(p, encoding="utf-8").read())
q = re.search(r"^GD_Q='(.*?)'$", open(sys.argv[1], encoding="utf-8").read(), re.S | re.M)
if not q: sys.exit("no GD_Q")
want = sorted(set(re.findall(r'\.name == "(\w+)"', q[1]))); pre = tuple(re.findall(r'startswith\("([^"]+)"\)', q[1]))
res = {}
for f in glob.glob(sys.argv[2] + "/apps/web-platform/infra/*.tf"):
    for m in re.finditer(r'^resource "(\w+)" "(\w+)" \{\n(.*?)^\}', rd(f), re.S | re.M): res[f"{m[1]}.{m[2]}"] = m[3]
hosts, n = {"hcloud_server.git_data", "hcloud_volume.git_data_luks", "tls_private_key.git_data_host_ssh"}, 0
seeds = len(hosts)
while n != len(hosts):
    n = len(hosts); hosts |= {a for a, b in res.items() if any(re.search(re.escape(h) + r"\b", b) for h in hosts)}
# a web host: an instance, or the whole class as a real argument (a message that only names the class does not count)
web = r"""hcloud_server\.web(?:\[|["']?\s*(?:\\?$|-[a-z]|2?>|[&;)|]))"""
hit = re.compile(r"""-(?:target|replace)[= ]['"]?(?:(?:%s)\b|%s)""" % ("|".join(map(re.escape, sorted(hosts))), web))
vol = "-target=hcloud_volume.git_data_luks \\"
halt = re.compile(r"""^if \[\[ "\$git_data_volume_changes" -gt 0 \]\]; then\n(?:  (?:echo|grep) .*\n)*  exit 1\nfi$""", re.M)
def code(s): return [l.rstrip() for l in str(s.get("run", "")).splitlines() if not l.lstrip().startswith("#")]
def inplace(f, jid, j, steps):
    if (os.path.basename(f), jid) != ("apply-web-platform-infra.yml", "apply"): return False
    hits = [(s, i) for s in steps for i, l in enumerate(code(s)) if hit.search(l)]
    if len(hits) != 1 or "continue-on-error" in j: return False
    s, i = hits[0]; ls = code(s)
    return ("continue-on-error" not in s and ls[i].strip() == vol and bool(halt.search("\n".join(ls[i:])))
            and not any(l.lstrip().startswith("terraform apply") for l in ls))
got, bad = [], []
for f in sorted(glob.glob(sys.argv[2] + "/.github/workflows/*.y*ml")):
    for jid, j in (yaml.safe_load(open(f, encoding="utf-8")).get("jobs") or {}).items():
        steps = j.get("steps") or []
        if any(hit.search(l) for s in steps for l in code(s)) and not inplace(f, jid, j, steps):
            got.append(os.path.basename(f) + ":" + j.get("name", jid))
            if sum(str(s.get("name", "")).startswith(pre) for s in steps) != 1: bad.append(jid)
print("script=%s dependents=%s workflow=%s not-one-apply-step=%s" % (",".join(want), "yes" if n > seeds else "no", ",".join(sorted(got)), ",".join(bad)))
PY
}
W=apply-web-platform-infra.yml
GD_FOUR="script=git_data_host_create,git_data_host_replace,web_host_create,web_host_replace dependents=yes"
eq "#14586 the workflow jobs that apply git-data's host, a resource that depends on it, or a web host are the script's four, each with one matching apply step (the push apply's in-place volume update excepted)" \
  "$(gd_pin "$REPO_ROOT")" "$GD_FOUR workflow=$W:git_data_host_create,$W:git_data_host_replace,$W:web_host_create,$W:web_host_replace not-one-apply-step="
GDT="$WORK/gdpin"; mkdir -p "$GDT/.github/workflows" "$GDT/apps/web-platform"; assert_fixture_dir "$GDT"; ln -s "$REPO_ROOT/apps/web-platform/infra" "$GDT/apps/web-platform/infra"
cat > "$GDT/.github/workflows/other.yml" <<'YML'
jobs:
  dependent: {steps: [{run: "terraform apply -target hcloud_server_network.git_data"}]}
  luks: {steps: [{run: "terraform apply -replace='hcloud_volume.git_data_luks'"}]}
  hostkey: {steps: [{run: "terraform apply -replace='tls_private_key.git_data_host_ssh'"}]}
  web_class: {steps: [{run: "terraform apply -replace=hcloud_server.web -input=false"}]}
  web_class_eol: {steps: [{run: "terraform apply -target='hcloud_server.web' \\\n  -input=false"}]}
  web_pipe: {steps: [{run: "terraform apply -target=hcloud_server.web 2>&1 | tee log"}]}
  web_semi: {steps: [{run: "(terraform apply -target=hcloud_server.web; echo done)"}]}
  web_instance: {steps: [{run: "terraform apply -target='hcloud_server.web[\"web-2\"]'"}]}
  web_message: {steps: [{run: "echo a -target=hcloud_server.web change is pending"}]}
YML
eq "#14586 control: jobs in another file that target only a dependent, git-data's volume or key, or a web host in five forms, are seen; a message is not" \
  "$(gd_pin "$GDT")" "$GD_FOUR workflow=other.yml:dependent,other.yml:hostkey,other.yml:luks,other.yml:web_class,other.yml:web_class_eol,other.yml:web_instance,other.yml:web_pipe,other.yml:web_semi not-one-apply-step=dependent,luks,hostkey,web_class,web_class_eol,web_pipe,web_semi,web_instance"
# The exception's controls: one edit each to a copy of the real workflow's `apply` job. A mutant that did not land prints
# why instead of a job list, so its row is red too.
gd_mut() { # <mutation> [<file name>]: gd_pin over a copy of the real workflow with that one edit
  local d="$WORK/gdmut-$1-${2:-$W}"; assert_fixture_dir "$d"; mkdir -p "$d/.github/workflows" "$d/apps/web-platform"
  ln -s "$REPO_ROOT/apps/web-platform/infra" "$d/apps/web-platform/infra"
  python3 - "$REPO_ROOT/.github/workflows/$W" "$1" "$d/.github/workflows/${2:-$W}" <<'PY' && gd_pin "$d"
import re, sys
src, name, out = sys.argv[1:]
t = open(src, encoding="utf-8").read()
a = t.index("\n  apply:\n") + 1; b = a + 9 + re.search(r"^  \w+:$", t[a + 9:], re.M).start(); job = t[a:b]
pad = " " * 14; vol = pad + "-target=hcloud_volume.git_data_luks \\\n"
halt = re.search(r'''^ {10}if \[\[ "\$git_data_volume_changes" -gt 0 \]\]; then\n.*?^ {10}fi\n''', job, re.S | re.M)[0]
ssh = pad + "-target=terraform_data.git_data_probe_install \\\n"
M = {
  "none": ("", ""),
  "replace-instead": (vol, vol.replace("-target", "-replace")),
  "replace-as-well": (vol, vol + vol.replace("-target", "-replace")),
  "add-network": (vol, vol + pad + "-target=hcloud_server_network.git_data \\\n"),
  "add-attachment": (vol, vol + pad + "-target=hcloud_volume_attachment.git_data_luks \\\n"),
  "host-same-line": (vol, vol.replace(" \\\n", " -target=hcloud_server.git_data \\\n")),
  "add-web-host": (vol, vol + pad + "-target='hcloud_server.web[\"web-2\"]' \\\n"),
  "halt-removed": (halt, ""),
  "halt-commented": (halt, re.sub(r"(?m)^ {10}", " " * 10 + "# ", halt)),
  "halt-no-exit": (halt, halt.replace("            exit 1\n", "")),
  "halt-exit-0": (halt, halt.replace("            exit 1\n", "            exit 0\n")),
  "halt-threshold": (halt, halt.replace("-gt 0", "-gt 999")),
  "ssh-step-too": (ssh, ssh + vol),
  "job-soft-fail": ("  apply:\n", "  apply:\n    continue-on-error: true\n"),
  "other-job": ("  apply:\n", "  applyx:\n"),
}
old, new = M[name]
if name != "none":
    if old == new or job.count(old) != 1: print("mutant %s did not land (%d)" % (name, job.count(old))); sys.exit(1)
    job = job.replace(old, new)
open(out, "w", encoding="utf-8").write(t[:a] + job + t[b:])
PY
}
GD_REAL="$W:git_data_host_create,$W:git_data_host_replace,$W:web_host_create,$W:web_host_replace"
eq "#14762 control: an unedited copy of the workflow keeps the exception" "$(gd_mut none)" "$GD_FOUR workflow=$GD_REAL not-one-apply-step="
for m in replace-instead replace-as-well add-network add-attachment host-same-line add-web-host halt-removed halt-commented \
  halt-no-exit halt-exit-0 halt-threshold ssh-step-too job-soft-fail; do
  eq "#14762 control: the push apply job is listed again after the edit $m" "$(gd_mut "$m")" "$GD_FOUR workflow=$W:apply,$GD_REAL not-one-apply-step=apply"
done
eq "#14762 control: the same target under another job key is listed" "$(gd_mut other-job)" "$GD_FOUR workflow=$W:applyx,$GD_REAL not-one-apply-step=applyx"
eq "#14762 control: the same job in another file is listed" "$(gd_mut none other.yml)" \
  "$GD_FOUR workflow=other.yml:apply,${GD_REAL//$W/other.yml} not-one-apply-step=apply"

echo "=== review rows: #14586 a completed bastion replace that may have applied and has no boot verdict is bad ==="
fx_jq() { local v; v="$(jq -ce "$2" "$FX/api/$(key "$1")")" || { fail "fx_jq $2"; return; }; fx "$1" "$v"; } # <url> <jq edit>: change one fixture answer
br_want() { # <want> <evidence ERE> <label> <log of 7903> <job>...: run 9903, newer than the READY run 9901, with these jobs; 7904's log says READY
  local want="$1" ere="$2" l="$3" g="$4"; shift 4
  fresh jb2-merge; x_replace_newest "$g"; br_jobs 9903 "$@"; fx "$A/jobs/7904/logs" "$BR_RDY"
  gd_want "$want" "$ere" "$l"
}
BR_NOV='replace or birth run=9903 may have applied and gave no usable boot verdict, only a newer READY replace or birth clears it \(bastion-host.md: failed replace, partial or not-ready birth\), then record a new arm run'
BR_NOBV='2026-12-07T15:19:00.0000000Z the job stopped here'; BR_RDY="${READY_LOG//2026-12-07T09/2026-12-07T15}"
BR_C1="$(br_job 7903 cancelled 13 "$BR_AP=success")"; BR_R2="$(br_job 7904 success 14 "$BR_AP=success")"
fresh jb2-merge; x_replace_newest "$BR_NOBV"; fx "$A/runs/9903/jobs?filter=all&per_page=30" "{\"total_count\":2,\"jobs\":[$(br_job 7904 failure 14 "$BR_AP=skipped")]}
{\"total_count\":2,\"jobs\":[$BR_C1]}"
gd_want bad "$BR_NOV" "attempt 1 cancelled after its apply (on the second page), attempt 2 refused"
br_want bad "$BR_NOV" "timed out inside its apply" "$BR_NOBV" "$(br_job 7903 timed_out 13 "$BR_AP=cancelled")"
br_want bad "$BR_NOV" "a lost runner: a failed job with no steps and no boot-verify line" "$BR_NOBV" "$(br_job 7903 failure 13)"
br_want bad "$BR_NOV" "cancelled with a runner and no steps" "$BR_NOBV" "$(br_job 7903 cancelled 13)"
br_want bad "$BR_NOV" "a success with no steps and no runner is not a job that never ran" "$BR_NOBV" "$(br_job 7903 success 0)"
br_want bad "$BR_NOV" "a success with only a cancelled set-up step is not one either" "$BR_NOBV" "$(br_job 7903 success 13 'Set up job=cancelled')"
br_want bad "$BR_NOV" "cancelled with only a finished set-up step listed" "$BR_NOBV" "$(br_job 7903 cancelled 13 'Set up job=success')"
br_want bad "$BR_NOV" "cancelled after its boot-verify printed READY" "$BR_RDY" "$BR_C1"
br_want bad "$BR_NOV" "attempt 1 cancelled after its apply, attempt 2 applied and READY" "$BR_NOBV" "$BR_C1" "$BR_R2"
br_want bad "$BR_NOV" "the same two attempts listed the other way round" "$BR_NOBV" "$BR_R2" "$BR_C1"
fresh jb2-merge; x_replace_newest "$BR_NOBV"; assert_fixture_dir "$FX"; : > "$FX/api/$(key "$A/jobs/7903/logs")"
gd_want unverified "run=9903 bastion job log unreadable or empty" "an empty job log"
br_want bad "$BR_NOV" "a birth without a boot verdict" "$BR_NOBV" "$(br_birth 7903 failure 13 "$BR_BIRTH=success")"
fresh jb2-merge; x_replace_newest "$READY_LOG"; br_jobs 9903 "$(br_birth 7903 success 13 "$BR_BIRTH=success")"
fx "$A/jobs/7901/logs" "${READY_LOG/server 4242/server 4141}"
gd_want ok "$GD_OK" "a READY birth after the replace names the live server"
BR_NS="$(jq -c 'del(.steps, .runner_id)' <<< "$(br_job 7903 failure 0)")"; BR_NC="$(jq -c '.conclusion = null' <<< "$BR_C1")"
BR_NN="${BR_C1/bastion_host_replace \/ bastion_host_replace/}"
while IFS='|' read -r k l; do   # job lists that are not a whole, well-formed answer
  fresh jb2-merge; x_replace_newest "$BR_NOBV"; fx "$A/runs/9903/jobs?filter=all&per_page=30" "$k"
  gd_want unverified "run=9903 jobs unreadable" "$l"
done <<ROWS
{"total_count":2,"jobs":[$BR_REH]}|the bastion job is missing, fewer jobs than total_count
{"jobs":[$BR_REH]}|the bastion job is missing, no total_count
{"total_count":2,"jobs":[$BR_REH,$BR_REH]}|the bastion job is missing, another one listed twice
{"total_count":1,"jobs":[$BR_NN]}|a job with an empty name
{"total_count":1,"jobs":[$BR_NC]}|a job with no conclusion
{"total_count":1,"jobs":[$BR_NS]}|a job with no step list
ROWS
fresh jb2-merge; rl=()
for k in "9900 08" "9901 09" "9904 10" "9905 11" "9906 12" "9907 13" "9908 14"; do rl+=("$(run_obj "${k% *}" completed success 5r1 "2026-12-07T${k#* }:00:00Z" "2026-12-07T${k#* }:25:00Z")"); done
fx "$BRQ" "$(runs_all "${rl[@]}")"; br_jobs 9908   # superseded while it waited: no jobs at all
br_jobs 9907 "$(br_job 7907 failure 17 "$BR_AP=skipped")"; br_jobs 9906 "$(br_job 7906 cancelled 0)"; br_jobs 9905 "$(br_job 7905 failure null)"
br_jobs 9904 "$(br_job 7904 cancelled 14 'Set up job=cancelled')"; br_jobs 9900 "$(br_job 7900 cancelled 10 "$BR_AP=cancelled")"
gd_want ok "$GD_OK" "five newer runs that never ran their apply, and one before the READY run cut short"
ok "#14586 ... and the five newer job lists were read" "$([[ "$(grep -oE 'runs/990[4-8]/jobs\?filter=all' "$FX/calls" | sort -u | grep -c .)" == 5 ]]; echo $?)"
# run lists that are not whole, in each of the two reads; without the check each one reads ok
while IFS='|' read -r e l; do
  fresh jb2-merge; x_replace_newest "$BR_NOBV"; fx_jq "$BRQ" "${e//@/2}"
  gd_want unverified "apply-web-platform-infra dispatch runs unreadable" "the bastion read's run list: $l"
  fresh jb2-merge; gd_runs "$(gd_run 9909 completed success 2026-12-08T08:00:00Z 2026-12-08T08:10:00Z)" "$(gd_run 9910)"; fx_jq "$GDQ" "${e//@/1}"
  gd_want unverified "dispatch runs unreadable" "the host apply read's run list: $l"
done <<'ROWS'
del(.workflow_runs[@])|the newest run is missing
.workflow_runs[@] = .workflow_runs[0]|the newest run is missing, another one listed twice
del(.workflow_runs[@], .total_count)|the newest run is missing, and so is total_count
.workflow_runs[@].id = null|the newest run has no id
.workflow_runs[@].created_at = null|the newest run has no date
.workflow_runs[@].created_at = "0001-01-01T00:00:00Z"|the newest run has a zero date
ROWS
fresh jb2-merge; x_replace_newest "$BR_NOBV"; f="$(jq -c '.workflow_runs = .workflow_runs[:2]' "$FX/api/$(key "$BRQ")")"; fx_jq "$BRQ" '.workflow_runs = .workflow_runs[2:]'
fx "$BRQ" "$f
$(cat "$FX/api/$(key "$BRQ")")"
gd_want bad "run=9903 may have applied and gave no usable boot verdict" "the newest run is on the second page of the run list"
# job lists that are not whole, in the host apply read: a second attempt's job is missing behind another one listed twice
fresh jb2-merge; gd_one "$GD_R0" "$GD_C0" "$GD_C0"
gd_want unverified "$GD_JU" "a job listed twice hides a missing one"
br_pin() { # <root>: BR_Q's "<caller> / <called>" jobs and their apply steps, against the workflows under this root
  python3 - "$SUT" "$1" <<'PY'
import glob, os, re, sys, yaml
q = re.search(r"^BR_Q='(.*?)'$", open(sys.argv[1], encoding="utf-8").read(), re.S | re.M)
if not q: sys.exit("no BR_Q")
wf = {os.path.basename(f): yaml.safe_load(open(f, encoding="utf-8")).get("jobs") or {} for f in glob.glob(sys.argv[2] + "/.github/workflows/*.y*ml")}
known, out = set(), []
for caller, called, step in re.findall(r'"(\w+) / (\w+)": "(Terraform [^"]+)"', q[1]):
    a = wf["apply-web-platform-infra.yml"][caller]; f = os.path.basename(a.get("uses", "")); b = wf.get(f, {}).get(called, {}); known.add((f, called))
    applies = [s.get("name") for s in b.get("steps") or [] if str(s.get("name", "")).startswith("Terraform apply (")]
    out.append("%s=%s:%s%s" % (caller, f, "one" if applies == [step] else ",".join(map(str, applies)), "+renamed" if "name" in a or "name" in b else ""))
hit = re.compile(r"""-(?:target|replace)[= ]['"]?(?:hcloud_server\.bastion|tls_private_key\.bastion_host_ssh)\b""")
other = sorted(f"{f}:{jid}" for f, js in wf.items() for jid, j in js.items() if (f, jid) not in known
               and any(hit.search(l) for s in j.get("steps") or [] for l in str(s.get("run", "")).splitlines() if not l.lstrip().startswith("#")))
print(" ".join(out), "other=" + ",".join(other))
PY
}
eq "#14586 the bastion replace and birth jobs, each with its one apply step, are the workflows', and no other job targets the bastion" \
  "$(br_pin "$REPO_ROOT")" "bastion_host_replace=bastion-host-replace.yml:one bastion_host_create=bastion-host-create.yml:one other="
BRT="$WORK/brpin"; mkdir -p "$BRT/.github/workflows"; assert_fixture_dir "$BRT"
python3 - "$REPO_ROOT/.github/workflows" "$BRT/.github/workflows" <<'PY'
import sys, yaml
src, dst = sys.argv[1:]
def put(f, edit):
    d = yaml.safe_load(open(f"{src}/{f}", encoding="utf-8")); edit(d["jobs"]); yaml.safe_dump({"jobs": d["jobs"]}, open(f"{dst}/{f}", "w", encoding="utf-8"))
def rename(js):
    for s in js["bastion_host_replace"]["steps"]:
        if s.get("name") == "Terraform apply (bastion replace)": s["name"] = "Terraform apply (bastion rebuild)"
put("bastion-host-replace.yml", rename)
put("bastion-host-create.yml", lambda js: js["bastion_host_create"]["steps"].append({"name": "Terraform apply (bastion retry)", "run": "true"}))
put("apply-web-platform-infra.yml", lambda js: (js["bastion_host_create"].update(name="Birth"),
    js.update(rebuild={"steps": [{"run": "terraform plan -replace='hcloud_server.bastion' -out=p"}]}, rekey={"steps": [{"run": "terraform plan -replace=tls_private_key.bastion_host_ssh"}]})))
PY
eq "#14586 control: a renamed apply step, a second one, a renamed job and other jobs on the bastion or its host key are seen" \
  "$(br_pin "$BRT")" "bastion_host_replace=bastion-host-replace.yml:Terraform apply (bastion rebuild) bastion_host_create=bastion-host-create.yml:Terraform apply (bastion birth),Terraform apply (bastion retry)+renamed other=apply-web-platform-infra.yml:rebuild,apply-web-platform-infra.yml:rekey"

echo "=== connector_census (#13859): committed holders + cloudflare-readonly tunnel-connections ==="
m_cf_lock() { assert_fixture_dir "$FX"; printf '%s\n' "$1" > "$FX/root/apps/web-platform/infra/tunnel-connector-holders.lock"; }
m_cf_lock_rm() { assert_fixture_dir "$FX"; rm -f "$FX/root/apps/web-platform/infra/tunnel-connector-holders.lock"; }
m_cf_vtf() { assert_fixture_dir "$FX"; printf '%s\n' "$1" > "$FX/root/apps/web-platform/infra/variables.tf"; }
m_cf_vtf_rm() { assert_fixture_dir "$FX"; rm -f "$FX/root/apps/web-platform/infra/variables.tf"; }
m_cf_ro_rm() { assert_fixture_dir "$FX"; rm -f "$FX/root/plugins/soleur/scripts/cloudflare-readonly.sh"; }
m_cf_ro_nox() { assert_fixture_dir "$FX"; chmod -x "$FX/root/plugins/soleur/scripts/cloudflare-readonly.sh"; }
m_cf_no_cred() { assert_fixture_dir "$FX"; touch "$FX/no_cf_cred"; }
m_cf_holders_2() {
  m_cf_lock 'tunnel_connector_holders 2'
  m_cf_vtf 'variable "tunnel_connector_holders" {
  type    = set(string)
  default = ["web-2", "bastion"]
}'
}
m_cf_holder_web3() {
  m_cf_lock 'tunnel_connector_holders 1'
  m_cf_vtf 'variable "tunnel_connector_holders" {
  type    = set(string)
  default = ["web-3"]
}'
}
m_cf_multiline_hcl() {
  m_cf_vtf '# leading comment
variable "other_var" {
  default = ["web-3"]
}
variable "tunnel_connector_holders" {
  description = "holders with \"bastion\" and {braces}"
  type        = set(string)
  /* block comment
     default = ["web-3"] */
  default     = [
    # hash comment
    "web-2", // inline comment
  ]
  validation {
    condition     = true
    error_message = "ok"
  }
}'
}

m_cf_heredoc_hcl() {
  m_cf_vtf 'variable "preceding" {
  description = <<EOF
{
default = ["web-3"]
/* unclosed comment and "unclosed quote
EOF
  default = "ok"
}
variable "tunnel_connector_holders" {
  description = <<-EOT
    { braces inside indented heredoc
    default = ["web-3"]
    /* block comment marker
  EOT
  my-default = ["web-3"]
  default    = ["web-2"]
}'
}
m_cf_inline_block_comment_hcl() {
  m_cf_vtf 'variable/*c*/"tunnel_connector_holders"/*c*/{
  default/*c*/=/*c*/["web-2"]
}'
}
m_cf_unclosed_after_hcl() {
  m_cf_vtf 'variable "tunnel_connector_holders" {
  default = ["web-2"]
}
variable "trailing_unclosed" {'
}
m_cf_unterminated_heredoc_hcl() {
  # Split the heredoc marker so static shell-heredoc scanners (guard-vacuity-floor.test.sh) do not treat it as an unclosed shell heredoc.
  m_cf_vtf "$(printf 'variable "tunnel_connector_holders" {\n  description = %s%s\n  default = ["web-2"]\n}' '<<' 'EOF')"
}

fresh jb2-merge; act_run jb2-merge
eq "connector_census: 1 connector on web-2 is ok and jb2-merge is GO" "$(res connector_census)/$(verdict)/$RC" "ok/GO/0"
eq "connector_census: ok evidence cites F5 elimination, client_id, colos, conns, opened_at (exact, n=1 byte-unchanged)" \
  "$(evid connector_census)" "live=1 expected=1 holder=web-2 (F5 elimination main=$(msha)) client_id=$CF_CID1 colos=hel01 conns=4 opened_at=2026-12-10T09:00:00Z"
eq "connector_census: wrapper invoked with tunnel-connections only" "$(cat "$FX/cf_calls")" "tunnel-connections"
ok "connector_census: env -u strips Better Stack creds, CF_API_TOKEN, unused CF_API_TOKEN_*, CF_ZONE_ID, PS4 before exec" "$([[ ! -s "$FX/cf_leaked_env" ]]; echo $?)"
eq "connector_census: env -u preserves DOPPLER_PROJECT, DOPPLER_CONFIG, CF_ACCOUNT_ID, CF_TUNNEL_ID, CF_API_TOKEN_TUNNEL_READ" \
  "$(cat "$FX/cf_passed_env")" \
  $'DOPPLER_PROJECT=soleur\nDOPPLER_CONFIG=prd_terraform\nCF_ACCOUNT_ID=00000000000000000000000000000000\nCF_TUNNEL_ID=11111111-1111-1111-1111-111111111111\nCF_API_TOKEN_TUNNEL_READ=fixture-cf-tunnel-read'

fresh jb2-merge
cf_tunnel_ok "{\"subcommand\":\"tunnel-connections\",\"connector_count\":1,\"connectors\":[{\"client_id\":\"$CF_CID1\",\"colos\":[\"hel01\"],\"opened_at\":\"2026-12-12T10:00:01.05Z\",\"conn_count\":4}]}"
act_run jb2-merge
eq "connector_census: fractional-second opened_at is ok" "$(res connector_census)" "ok"
eq "connector_census: fractional-second opened_at preserved in evidence (exact)" "$(evid connector_census)" "live=1 expected=1 holder=web-2 (F5 elimination main=$(msha)) client_id=$CF_CID1 colos=hel01 conns=4 opened_at=2026-12-12T10:00:01.05Z"

fresh jb2-merge
cf_tunnel_ok "{\"subcommand\":\"tunnel-connections\",\"connector_count\":1,\"connectors\":[{\"client_id\":\"$CF_CID1\",\"colos\":[\"hel0\",\"ams01\"],\"opened_at\":null,\"conn_count\":4}]}"
act_run jb2-merge
eq "connector_census: opened_at null with 2 colos is ok" "$(res connector_census)" "ok"
eq "connector_census: opened_at null prints opened_at=none and both colos (exact)" "$(evid connector_census)" "live=1 expected=1 holder=web-2 (F5 elimination main=$(msha)) client_id=$CF_CID1 colos=hel0,ams01 conns=4 opened_at=none"

fresh jb2-merge; m_cf_multiline_hcl; act_run jb2-merge
eq "connector_census: multi-line HCL with comments and trailing comma is ok" "$(res connector_census)" "ok"
fresh jb2-merge; m_cf_heredoc_hcl; act_run jb2-merge
eq "connector_census: HCL with normal/indented heredocs and hyphenated identifier parses cleanly" "$(res connector_census)" "ok"
fresh jb2-merge; m_cf_inline_block_comment_hcl; act_run jb2-merge
eq "connector_census: HCL with single-line /*comment*/ between tokens parses cleanly" "$(res connector_census)" "ok"

row jb2-merge connector_census bad "0 live connectors" cf_tunnel_ok '{"subcommand":"tunnel-connections","connector_count":0,"connectors":[]}'
ok "connector_census: 0 connectors evidence cites live=0" "$(grep -q 'live=0 expected=1 holder=web-2' <<< "$(evid connector_census)"; echo $?)"
row jb2-merge connector_census bad "2 live connectors" cf_tunnel_ok "{\"subcommand\":\"tunnel-connections\",\"connector_count\":2,\"connectors\":[{\"client_id\":\"$CF_CID1\",\"colos\":[\"hel01\"],\"opened_at\":\"2026-12-10T09:00:00Z\",\"conn_count\":2},{\"client_id\":\"$CF_CID2\",\"colos\":[\"ams01\"],\"opened_at\":\"2026-12-10T09:05:00Z\",\"conn_count\":2}]}"
ok "connector_census: 2 connectors evidence cites live=2 and both client_ids" "$(grep -q "live=2 expected=1 holder=web-2 .* client_ids=$CF_CID1,$CF_CID2" <<< "$(evid connector_census)"; echo $?)"
rows_begin
row jb2-merge connector_census bad "lock count disagrees with variables.tf default" m_cf_lock 'tunnel_connector_holders 2'
row jb2-merge connector_census bad "committed single holder is web-3, not web-2" m_cf_holder_web3
rows_end

row jb2-merge connector_census bad "committed 2-holder post-C-b state (web-2, bastion) with one live connector (#12867 PR 2)" m_cf_holders_2
eq "connector_census: 2-holder with one live connector reads live=1 expected=2 (no Sentry read)" \
  "$(evid connector_census)/$([[ -s "$FX/sentry_calls" ]] && echo read || echo none)" "live=1 expected=2 holders=bastion,web-2 main=$(msha) client_ids=11111111 opened_at=2026-12-10T09:00:00Z/none"
rows_begin
row jb2-merge connector_census unverified "tunnel-connector-holders.lock absent" m_cf_lock_rm
row jb2-merge connector_census unverified "tunnel-connector-holders.lock malformed (zero)" m_cf_lock 'tunnel_connector_holders 0'
row jb2-merge connector_census unverified "tunnel-connector-holders.lock malformed (two lines)" m_cf_lock $'tunnel_connector_holders 1\ntunnel_connector_holders 1'
row jb2-merge connector_census unverified "variables.tf absent" m_cf_vtf_rm
row jb2-merge connector_census unverified "variables.tf missing tunnel_connector_holders block" m_cf_vtf 'variable "other" { default = ["web-2"] }'
row jb2-merge connector_census unverified "variables.tf duplicate holder entry" m_cf_vtf 'variable "tunnel_connector_holders" { default = ["web-2", "web-2"] }'
row jb2-merge connector_census unverified "variables.tf non-string default element" m_cf_vtf 'variable "tunnel_connector_holders" { default = [1] }'
row jb2-merge connector_census unverified "variables.tf multiple default attributes" m_cf_vtf $'variable "tunnel_connector_holders" {\n  default = ["web-2"]\n  default = ["web-2"]\n}'
row jb2-merge connector_census unverified "variables.tf unclosed brace after target block" m_cf_unclosed_after_hcl
row jb2-merge connector_census unverified "variables.tf unterminated heredoc" m_cf_unterminated_heredoc_hcl
row jb2-merge connector_census unverified "cloudflare-readonly.sh missing" m_cf_ro_rm
row jb2-merge connector_census unverified "cloudflare-readonly.sh not executable" m_cf_ro_nox
rows_end
row jb2-merge connector_census unverified "wrapper exit 10 no-credential" m_cf_no_cred
ok "connector_census: exit 10 extracts leading reason token without parenthetical text" \
  "$(ev="$(evid connector_census)"; [[ "$ev" == "cloudflare-readonly tunnel-connections rc=10 reason=no-credential" ]]; echo $?)"
row jb2-merge connector_census unverified "wrapper exit 11 token-lacks-scope" cf_tunnel_raw $'cloudflare-readonly: tunnel-connections unverified - token-lacks-scope\n' 11
eq "connector_census: exit 11 reason" "$(evid connector_census)" "cloudflare-readonly tunnel-connections rc=11 reason=token-lacks-scope"
row jb2-merge connector_census unverified "wrapper exit 14 bad-response (shape)" cf_tunnel_raw $'cloudflare-readonly: tunnel-connections unverified - bad-response (shape)\n' 14
eq "connector_census: exit 14 reason" "$(evid connector_census)" "cloudflare-readonly tunnel-connections rc=14 reason=bad-response"
row jb2-merge connector_census unverified "wrapper exit 64 refused" cf_tunnel_raw '' 64
eq "connector_census: exit 64 reason" "$(evid connector_census)" "cloudflare-readonly tunnel-connections rc=64 reason=refused-source-or-id"
row jb2-merge connector_census unverified "wrapper exit 78 xtrace" cf_tunnel_raw '' 78
eq "connector_census: exit 78 reason" "$(evid connector_census)" "cloudflare-readonly tunnel-connections rc=78 reason=xtrace"
row jb2-merge connector_census unverified "wrapper exit 126 unknown" cf_tunnel_raw $'unexpected error text\n' 126
eq "connector_census: exit 126 reason fallback is unknown" "$(evid connector_census)" "cloudflare-readonly tunnel-connections rc=126 reason=unknown"
rows_begin
row jb2-merge connector_census unverified "rc=0 non-newline-terminated stdout" cf_tunnel_raw $'cloudflare-readonly: tunnel-connections ok\n'"$CF_OK_JSON"
row jb2-merge connector_census unverified "rc=0 1-line stdout" cf_tunnel_raw $'cloudflare-readonly: tunnel-connections ok\n'
row jb2-merge connector_census unverified "rc=0 empty stdout" cf_tunnel_raw ''
row jb2-merge connector_census unverified "rc=0 wrong line-1 header" cf_tunnel_raw $'cloudflare-readonly: ssl-mode ok\n'"$CF_OK_JSON"$'\n'
row jb2-merge connector_census unverified "3-line stdout" cf_tunnel_raw $'cloudflare-readonly: tunnel-connections ok\n{"subcommand":"tunnel-connections","connector_count":1,"connectors":[{"client_id":"11111111-2222-3333-4444-555555555555","colos":["hel01"],"opened_at":"2026-12-10T09:00:00Z","conn_count":1}]}\nextra\n'
row jb2-merge connector_census unverified "trailing blank line" cf_tunnel_raw $'cloudflare-readonly: tunnel-connections ok\n{"subcommand":"tunnel-connections","connector_count":1,"connectors":[{"client_id":"11111111-2222-3333-4444-555555555555","colos":["hel01"],"opened_at":"2026-12-10T09:00:00Z","conn_count":1}]}\n\n'
row jb2-merge connector_census unverified "malformed JSON on line 2" cf_tunnel_raw $'cloudflare-readonly: tunnel-connections ok\nnot-json\n'
row jb2-merge connector_census unverified "multi-JSON concatenated on line 2" cf_tunnel_ok "{\"subcommand\":\"tunnel-connections\",\"connector_count\":1,\"connectors\":[{\"client_id\":\"$CF_CID1\",\"colos\":[\"hel01\"],\"opened_at\":\"2026-12-10T09:00:00Z\",\"conn_count\":1}]}{\"extra\":true}"
row jb2-merge connector_census unverified "extra key origin_ip on connector" cf_tunnel_ok "{\"subcommand\":\"tunnel-connections\",\"connector_count\":1,\"connectors\":[{\"client_id\":\"$CF_CID1\",\"colos\":[\"hel01\"],\"opened_at\":\"2026-12-10T09:00:00Z\",\"conn_count\":1,\"origin_ip\":\"198.51.100.1\"}]}"
row jb2-merge connector_census unverified "wrong subcommand in JSON" cf_tunnel_ok "{\"subcommand\":\"ssl-mode\",\"connector_count\":1,\"connectors\":[{\"client_id\":\"$CF_CID1\",\"colos\":[\"hel01\"],\"opened_at\":\"2026-12-10T09:00:00Z\",\"conn_count\":1}]}"
row jb2-merge connector_census unverified "float-formatted connector_count (0.0)" cf_tunnel_ok '{"subcommand":"tunnel-connections","connector_count":0.0,"connectors":[]}'
row jb2-merge connector_census unverified "float-formatted conn_count (1.0)" cf_tunnel_ok "{\"subcommand\":\"tunnel-connections\",\"connector_count\":1,\"connectors\":[{\"client_id\":\"$CF_CID1\",\"colos\":[\"hel01\"],\"opened_at\":\"2026-12-10T09:00:00Z\",\"conn_count\":1.0}]}"
row jb2-merge connector_census unverified "connector_count disagrees with connectors length" cf_tunnel_ok "{\"subcommand\":\"tunnel-connections\",\"connector_count\":1,\"connectors\":[{\"client_id\":\"$CF_CID1\",\"colos\":[\"hel01\"],\"opened_at\":\"2026-12-10T09:00:00Z\",\"conn_count\":1},{\"client_id\":\"$CF_CID2\",\"colos\":[\"ams01\"],\"opened_at\":\"2026-12-10T09:00:00Z\",\"conn_count\":1}]}"
row jb2-merge connector_census unverified "invalid client_id (uppercase UUID)" cf_tunnel_ok '{"subcommand":"tunnel-connections","connector_count":1,"connectors":[{"client_id":"11111111-2222-3333-4444-55555555555A","colos":["hel01"],"opened_at":"2026-12-10T09:00:00Z","conn_count":1}]}'
row jb2-merge connector_census unverified "empty colos array" cf_tunnel_ok "{\"subcommand\":\"tunnel-connections\",\"connector_count\":1,\"connectors\":[{\"client_id\":\"$CF_CID1\",\"colos\":[],\"opened_at\":\"2026-12-10T09:00:00Z\",\"conn_count\":1}]}"
row jb2-merge connector_census unverified "invalid colos entry" cf_tunnel_ok "{\"subcommand\":\"tunnel-connections\",\"connector_count\":1,\"connectors\":[{\"client_id\":\"$CF_CID1\",\"colos\":[\"198.51.100.1\"],\"opened_at\":\"2026-12-10T09:00:00Z\",\"conn_count\":1}]}"
row jb2-merge connector_census unverified "non-positive conn_count (0)" cf_tunnel_ok "{\"subcommand\":\"tunnel-connections\",\"connector_count\":1,\"connectors\":[{\"client_id\":\"$CF_CID1\",\"colos\":[\"hel01\"],\"opened_at\":\"2026-12-10T09:00:00Z\",\"conn_count\":0}]}"
row jb2-merge connector_census unverified "invalid opened_at timestamp" cf_tunnel_ok "{\"subcommand\":\"tunnel-connections\",\"connector_count\":1,\"connectors\":[{\"client_id\":\"$CF_CID1\",\"colos\":[\"hel01\"],\"opened_at\":\"not-a-timestamp\",\"conn_count\":1}]}"
rows_end

fresh jb2-merge; sync_root; sync_root() { :; }; m_cf_holder_web3; m_cf_lock 'tunnel_connector_holders 2'; act_run jb2-merge
eq "D5 connector_census reads tunnel-connector-holders.lock and variables.tf at main's tip, not the working tree" "$(res connector_census)" "ok"
unset -f sync_root; eval "$SYNC_DEF"

echo "=== connector_census two holders (#12867 PR 2): Cloudflare + _live_load + the guard reader _bhrg_cg_sent_id ==="
# Committed holders {bastion, web-2}: the bastion's connector is its latest identity event for the READY server
# (bastion-identity, dataset=errors), read by the production replace guard's own reader from a REAL lib copy through
# the REAL bearer-curl.sh into the curl stub; web-2 is the other live connector by elimination. Rows run filtered to
# connector_census (JFP_ONLY_ITEM, JFP_TEST only) except S1 and the rewritten 2-holder row above. Synthesized ids only.
CB=b0000000-0000-4000-8000-00000000000b; CC=c0000000-0000-4000-8000-00000000000c
CD=d0000000-0000-4000-8000-00000000000d; CT=b0000000-ffff-4000-8000-0000000000ff
conn() { local o=null; [[ "$2" != null ]] && o="\"$2\""; printf '{"client_id":"%s","colos":["hel01"],"opened_at":%s,"conn_count":2}' "$1" "$o"; }
cf_conns() { local j; j="$(IFS=,; printf '%s' "$*")"; cf_tunnel_ok "{\"subcommand\":\"tunnel-connections\",\"connector_count\":$#,\"connectors\":[$j]}"; }
cf_two() { cf_conns "$(conn "$1" "$2")" "$(conn "$3" "$4")"; }   # <id1> <opened1> <id2> <opened2>
srow() { jq -cn --arg t "$1" --arg h "$2" --arg d "$3" '{timestamp: $t, stage: "tunnel_connector", host_name: "soleur-bastion", host_id: $h, detail: $d}'; }
sentry_rows() { assert_fixture_dir "$FX"; printf '{"data":%s}\n' "$1" > "$FX/sentry_body"; }   # <json array of srow>
nreads() { if [[ -f "$FX/sentry_calls" ]]; then grep -c . < "$FX/sentry_calls"; else echo 0; fi; }
stubcalls() { if [[ -s "$FX/calls" || -s "$FX/cf_calls" || -s "$FX/sentry_calls" || -s "$FX/curl_refused" ]]; then echo called; else echo none; fi; }
leaks() { cat "$FX/sentry_leaked" "$FX/cf_leaked_env" 2> /dev/null | sort -u | tr '\n' ' '; }
CENSUS2_OK='live=2 expected=2 bastion=b0000000 bastion_opened_at=2026-12-10T08:00:00Z web2_by_elimination=c0000000 web2_opened_at=2026-12-10T07:00:00Z server=4242 sent_at=2026-12-10T09:00:00Z main=@MAIN@'
CENSUS2_ISO='keys_in_allowlist=yes secret_in_env=no secret_in_argv=no bearer_on_stdin=yes'
two_holder_base() {
  local f missing=""
  rm -rf "$WORK/fx.base.two"; cp -a "$WORK/fx.base.jb2-merge" "$WORK/fx.base.two"; FX="$WORK/fx.base.two"; assert_fixture_dir "$FX"
  for f in tests/scripts/lib/bastion-host-replace-gate.sh tests/scripts/lib/plan-gate-preamble.sh tests/scripts/lib/bastion-gate-common.sh \
    tests/scripts/lib/bastion-resources.txt scripts/lib/jump-holder.sh scripts/lib/tunnel-config-read.sh scripts/tunnel-connector-census.sh \
    scripts/lib/bearer-curl.sh; do
    if [[ -f "$REPO_ROOT/$f" ]]; then mkdir -p "$(dirname "$FX/root/$f")"; cp "$REPO_ROOT/$f" "$FX/root/$f"; else missing+=" $f"; fi
  done
  eq "two holders fixture: the guard lib closure and the REAL bearer-curl.sh are copied from the repo; mk_root's C2 stub is kept" \
    "${missing:-none}/$(grep -c . "$FX/root/tests/scripts/lib/jump-holder-gate.sh")" "none/3"
  m_cf_holders_2
  cf_two "$CB" 2026-12-10T08:00:00Z "$CC" 2026-12-10T07:00:00Z
  sentry_rows "[$(srow 2026-12-10T09:00:00+00:00 4242 "connector_id=$CB MARKER-ok-7f3a"),$(srow 2026-12-09T09:00:00+00:00 4242 "connector_id=$CD")]"
  echo 200 > "$FX/sentry_code"
  echo connector_census > "$FX/only_item"
}
two_holder_base
# <label> <want result> <want evidence, @MAIN@ = main's tip sha10> <want Sentry reads> <mutation...>
crow() {
  local label="$1" want="$2" wev="$3" wn="$4"; shift 4
  fresh two; "$@"; act_run jb2-merge
  eq "census2 $label: result (filtered to connector_census)" "$(res connector_census)/$(items)" "$want/connector_census "
  eq "census2 $label: evidence (exact)" "$(evid connector_census)" "${wev//@MAIN@/$(msha)}"
  eq "census2 $label: Sentry reads, and no curl to another host" "$(nreads)/$([[ -s "$FX/curl_refused" ]] && echo refused || echo clean)" "$wn/clean"
}
m_ser() { local j; j="$(IFS=,; printf "%s" "$*")"; sentry_rows "[$j]"; }
m_touch() { assert_fixture_dir "$FX"; touch "$FX/$1"; }
m_env() { assert_fixture_dir "$FX"; printf '%s\n' "$@" >> "$FX/env_extra"; }
m_lib() { assert_fixture_dir "$FX"; printf '%s\n' "$1" > "$FX/root/tests/scripts/lib/bastion-host-replace-gate.sh"; }
m_two_vtf() { m_cf_lock "tunnel_connector_holders $1"; m_cf_vtf "variable \"tunnel_connector_holders\" {
  type    = set(string)
  default = $2
}"; }

# S1: full act; the label names the guard reader so a rename (#13789, #14301) reads as this row
fresh two; rm -f "$FX/only_item"; act_run jb2-merge
eq "census2 S1 (guard reader _bhrg_cg_sent_id, real lib copy): ok and jb2-merge GO" "$(res connector_census)/$(verdict)/$RC" "ok/GO/0"
eq "census2 S1: evidence (exact; F14 keys, 8-char prefixes, web2_by_elimination)" "$(evid connector_census)" "${CENSUS2_OK//@MAIN@/$(msha)}"
eq "census2 S1: exactly one Sentry request through _bhrg_cg_sent_id, no curl to another host" "$(nreads)/$([[ -s "$FX/curl_refused" ]] && echo refused || echo clean)" "1/clean"
eq "census2 S1: the request is the guard's dataset=errors identity query for the READY server (host, path, dataset, statsPeriod, decoded query)" \
  "$(python3 -I -c 'import sys, urllib.parse as p
u = p.urlsplit(sys.argv[1]); q = p.parse_qs(u.query)
print(u.scheme, u.netloc, u.path, q.get("dataset"), q.get("statsPeriod"), q.get("query"))' "$(head -n 1 "$FX/sentry_calls" 2> /dev/null)" 2> /dev/null)" \
  "https de.sentry.io /api/0/organizations/jikigai-eu/events/ ['errors'] ['72h'] ['project:bastion-identity stage:tunnel_connector host_name:soleur-bastion host_id:4242']"
eq "census2 S1: curl's own environ keys are within the allowlist, no fixture secret in its environ or argv, the RO bearer arrives on stdin" "$(cat "$FX/curl_iso" 2> /dev/null)" "$CENSUS2_ISO"
eq "census2 S1: gh and cloudflare-readonly saw no Sentry value" "$(leaks)" ""
ok "census2 S1: the reader's -o body sits in the preflight's trap-cleaned temp dir under TMPDIR (not RUNNER_TEMP, not TMPDIR itself)" \
  "$(o="$(head -n 1 "$FX/sentry_out" 2> /dev/null)"; r="${o#"$FX/tmp/"}"; [[ "$o" == "$FX/tmp/"* && "$r" =~ ^jfp\.[A-Za-z0-9]{8}/bhrg-sentry\.[A-Za-z0-9]{8}$ ]]; echo $?)"
eq "census2 S1: TMPDIR and RUNNER_TEMP are empty after the run" "$(find "$FX/tmp" "$FX/runner_temp" -mindepth 1 2> /dev/null | head -n 1)" ""
ok "census2 S1: the planted detail marker reaches neither stdout nor stderr" "$(! grep -qE 'MARKER-[a-z]+-7f3a' "$FX/err" && ! grep -qE 'MARKER-[a-z]+-7f3a' <<< "$OUT"; echo $?)"

crow "S2 no SENTRY_ISSUE_RO_TOKEN" unverified "SENTRY_ISSUE_RO_TOKEN not in the environment (no-credential, add it to the header doppler --only-secrets list)" 0 m_touch no_sentry_cred
crow "S4 no identity for the READY server in 72 h" bad "bastion_no_identity_72h server=4242 ready_run=9901 live=b0000000,c0000000" 1 \
  m_ser "$(srow 2026-12-10T09:00:00+00:00 9999 "connector_id=$CB")"
crow "S5a latest identity not live, a live connector opened after it (9-digit fraction)" bad \
  "bastion_identity_stale sent=d0000000 sent_at=2026-12-10T09:00:00Z live=b0000000,c0000000 opened_at=2026-12-10T08:00:00Z,2026-12-10T09:30:00Z server=4242" 1 \
  eval 'm_ser "$(srow 2026-12-10T09:00:00+00:00 4242 "connector_id=$CD")"; cf_two "$CB" 2026-12-10T08:00:00Z "$CC" 2026-12-10T09:30:00.123456789Z'
crow "S5b latest identity not live, both live connectors opened before it" bad \
  "bastion_sent_id_not_live sent=d0000000 sent_at=2026-12-10T09:00:00Z live=b0000000,c0000000 opened_at=2026-12-10T08:00:00Z,2026-12-10T07:00:00Z server=4242" 1 \
  m_ser "$(srow 2026-12-10T09:00:00+00:00 4242 "connector_id=$CD MARKER-detail-7f3a")" "$(srow 2026-12-10T08:30:00+00:00 4242 "connector_id=$CB")"
ok "census2 S5b: the planted detail marker reaches neither stdout nor stderr" "$(! grep -qE 'MARKER-[a-z]+-7f3a' "$FX/err" && ! grep -qE 'MARKER-[a-z]+-7f3a' <<< "$OUT"; echo $?)"
crow "S6 a prefix twin of the bastion id is live, not the id" bad \
  "bastion_sent_id_not_live sent=b0000000 sent_at=2026-12-10T09:00:00Z live=b0000000,c0000000 opened_at=2026-12-10T08:00:00Z,2026-12-10T07:00:00Z server=4242" 1 \
  cf_two "$CT" 2026-12-10T08:00:00Z "$CC" 2026-12-10T07:00:00Z
crow "S8 the READY run list is unreadable" unverified "bastion server id unread: apply-web-platform-infra dispatch runs unreadable" 0 \
  fxrc "$A/workflows/apply-web-platform-infra.yml/runs?event=workflow_dispatch&status=completed&per_page=100"
crow "S8b the latest replace ran boot-verify but did not report READY" bad "bastion_replace_not_ready run=9901 (bastion-host.md: Recovering a failed replace)" 0 \
  fx "$A/jobs/7901/logs" '2026-12-07T09:20:00.0000000Z ##[error]bastion-boot-verify: TIMEOUT soleur-bastion did not report fresh_boot_ready'
crow "S8d the latest replace was cancelled after its apply" bad "bastion_replace_not_ready run=9901 (bastion-host.md: Recovering a failed replace)" 0 \
  br_jobs 9901 "$(br_job 7901 cancelled 11 "$BR_AP=success")"
crow "S8c no Better Stack query credentials" unverified "bastion server id unread: $(sed -n 's/^NO_BSQ="\(.*\)"$/\1/p' "$SUT")" 0 m_touch no_bsq
crow "S9 Sentry HTTP 500" unverified "bastion identity read failed cause=http_500_or_no_data_array" 1 \
  eval 'echo 500 > "$FX/sentry_code"; printf "{\"detail\":\"MARKER-body-7f3a\"}\n" > "$FX/sentry_body"'
ok "census2 S9: the planted body marker reaches neither stdout nor stderr" "$(! grep -qE 'MARKER-[a-z]+-7f3a' "$FX/err" && ! grep -qE 'MARKER-[a-z]+-7f3a' <<< "$OUT"; echo $?)"
crow "S9b an identity event without its detail column" unverified "bastion identity read failed cause=columns_missing" 1 \
  eval 'm_ser "$(srow 2026-12-10T09:00:00+00:00 4242 "connector_id=$CB")" "$(srow 2026-12-10T08:00:00+00:00 4242 "connector_id=$CB" | jq -c "del(.detail)")"'
crow "S10 the identity event time is unreadable (+01:00)" unverified "bastion identity event time unreadable" 1 \
  m_ser "$(srow 2026-12-10T09:00:00+01:00 4242 "connector_id=$CB")"
crow "C2 one live connector" bad "live=1 expected=2 holders=bastion,web-2 main=@MAIN@ client_ids=11111111 opened_at=2026-12-10T09:00:00Z" 0 cf_tunnel_ok
crow "C3 three live connectors containing the bastion id" bad \
  "live=3 expected=2 holders=bastion,web-2 main=@MAIN@ client_ids=b0000000,c0000000,d0000000 opened_at=2026-12-10T08:00:00Z,2026-12-10T07:00:00Z,2026-12-10T06:00:00Z" 0 \
  cf_conns "$(conn "$CB" 2026-12-10T08:00:00Z)" "$(conn "$CC" 2026-12-10T07:00:00Z)" "$(conn "$CD" 2026-12-10T06:00:00Z)"
crow "U2 the guard lib no longer defines _bhrg_cg_sent_id" unverified "identity reader unavailable (guard lib _bhrg_cg_sent_id)" 0 \
  sed -i 's/^_bhrg_cg_sent_id() {/_bhrg_cg_sent_id_renamed() {/' "$WORK/fx.row/root/tests/scripts/lib/bastion-host-replace-gate.sh"
crow "U3 duplicate client ids" unverified "client_ids not distinct (Cloudflare API anomaly, re-run)" 0 cf_two "$CB" 2026-12-10T08:00:00Z "$CB" 2026-12-10T07:00:00Z
crow "U4a the reader prints a near-miss line (trailing field)" unverified "identity reader output malformed" 0 \
  m_lib "_bhrg_cg_sent_id() { printf '%s\\n' '$CB 1796893200 x'; }"
crow "U4b the reader prints a valid line then a second line" unverified "identity reader output malformed" 0 \
  m_lib "_bhrg_cg_sent_id() { printf '%s\\n' '$CB 1796893200' none; }"
crow "U5 bearer-curl.sh absent" unverified "bastion identity read failed cause=bearer_curl_unloaded" 0 rm -f "$WORK/fx.row/root/scripts/lib/bearer-curl.sh"
crow "F2 holders name two web hosts" bad "committed tunnel_connector_holders=web-2,web-3 at main=@MAIN@ name more than one web host (variables.tf validation)" 0 \
  m_two_vtf 2 '["web-2", "web-3"]'
crow "F3 three holders with two web hosts" bad "committed tunnel_connector_holders=bastion,web-2,web-3 at main=@MAIN@ name more than one web host (variables.tf validation)" 0 \
  m_two_vtf 3 '["bastion", "web-2", "web-3"]'
crow "F4 holders bastion and web-3" bad "committed tunnel_connector_holders=bastion,web-3 at main=@MAIN@, want bastion,web-2" 0 m_two_vtf 2 '["bastion", "web-3"]'
# R1 (review structural S1): the two-holder branch is reached only from lock_n == 2; with committed {web-2} the n=1
# branch judges the same two live connectors (the bastion's identity is readable) and never attributes them
crow "R1 committed web-2 only, two live connectors including the bastion's identity" bad \
  "live=2 expected=1 holder=web-2 main=@MAIN@ client_ids=$CB,$CC" 0 m_two_vtf 1 '["web-2"]'
# R2 (review TD-1): the prefix twin in the second position
crow "R2 a prefix twin of the bastion id is live in the second position" bad \
  "bastion_sent_id_not_live sent=b0000000 sent_at=2026-12-10T09:00:00Z live=c0000000,b0000000 opened_at=2026-12-10T07:00:00Z,2026-12-10T08:00:00Z server=4242" 1 \
  cf_two "$CC" 2026-12-10T07:00:00Z "$CT" 2026-12-10T08:00:00Z
# R3 (review DI-1/TD): a live connector opened in the same second as the send is not after it (F19 is strict)
crow "R3 a live connector opened in the same second as the send" bad \
  "bastion_sent_id_not_live sent=d0000000 sent_at=2026-12-10T09:00:00Z live=b0000000,c0000000 opened_at=2026-12-10T08:00:00Z,2026-12-10T09:00:00Z server=4242" 1 \
  eval 'm_ser "$(srow 2026-12-10T09:00:00+00:00 4242 "connector_id=$CD")"; cf_two "$CB" 2026-12-10T08:00:00Z "$CC" 2026-12-10T09:00:00Z'
# R4, R5 (review TD-2): with two faults the earlier F4 verdict wins over the missing token
crow "R4 three live connectors and no SENTRY_ISSUE_RO_TOKEN" bad \
  "live=3 expected=2 holders=bastion,web-2 main=@MAIN@ client_ids=b0000000,c0000000,d0000000 opened_at=2026-12-10T08:00:00Z,2026-12-10T07:00:00Z,2026-12-10T06:00:00Z" 0 \
  eval 'm_touch no_sentry_cred; cf_conns "$(conn "$CB" 2026-12-10T08:00:00Z)" "$(conn "$CC" 2026-12-10T07:00:00Z)" "$(conn "$CD" 2026-12-10T06:00:00Z)"'
crow "R5 the latest replace did not report READY and no SENTRY_ISSUE_RO_TOKEN" bad "bastion_replace_not_ready run=9901 (bastion-host.md: Recovering a failed replace)" 0 \
  eval 'm_touch no_sentry_cred; fx "$A/jobs/7901/logs" "2026-12-07T09:20:00.0000000Z ##[error]bastion-boot-verify: TIMEOUT soleur-bastion did not report fresh_boot_ready"'
# R6, R7 (review security S1 / CQ-1): a guard lib that turns on allexport, or marks the bound name for export, cannot
# export the token to the reader's children
crow "R6 the guard lib turns on allexport" unverified "identity reader refused: xtrace or allexport on after loading the guard lib" 0 \
  m_lib "set -a; _bhrg_cg_sent_id() { printf '%s\\n' '$CB 1796893200'; }"
crow "R7 must-PASS the guard lib marks SENTRY_ACTIONS_RO_TOKEN for export; the reader's child does not see it" ok "$CENSUS2_OK" 0 \
  m_lib "export SENTRY_ACTIONS_RO_TOKEN; _bhrg_cg_sent_id() { if grep -q '^SENTRY_ACTIONS_RO_TOKEN=' < <(env); then echo LEAK; else printf '%s\\n' '$CB 1796893200'; fi; }"
crow "P1 must-PASS non-canonical (bastion first, lock comments, connectors listed bastion-second)" ok "$CENSUS2_OK" 1 \
  eval 'm_two_vtf 2 "[\"bastion\", \"web-2\"]"; m_cf_lock "$(printf "# fixture lock\n# holders: bastion and web-2\ntunnel_connector_holders 2")"; cf_two "$CC" 2026-12-10T07:00:00Z "$CB" 2026-12-10T08:00:00Z'
crow "P2 must-PASS the J-log read fails after READY (READY_RUN, not LIVE_ST)" ok "$CENSUS2_OK" 1 \
  rm -f "$WORK/fx.row/jlog_2026_12_07_09_00_00_" "$WORK/fx.row/jlog_2026_12_07_09_00_00_.rc"
crow "P3 must-PASS worst-case length (9-digit fractions, 12-digit server id; the main= tail survives the 240 cap)" ok \
  "${CENSUS2_OK/server=4242/server=424242424242}" 1 \
  eval 'fx "$A/jobs/7901/logs" "${READY_LOG//server 4242,/server 424242424242,}"; m_ser "$(srow 2026-12-10T09:00:00.123456+00:00 424242424242 "connector_id=$CB")"; cf_two "$CB" 2026-12-10T08:00:00.123456789Z "$CC" 2026-12-10T07:00:00.987654321Z'
crow "X6 S1 under SHELLOPTS=allexport" ok "$CENSUS2_OK" 1 m_env SHELLOPTS=allexport
eq "census2 X6: under allexport curl still sees only allowlisted keys and no fixture secret; gh and cloudflare saw no Sentry value" "$(cat "$FX/curl_iso" 2> /dev/null)/$(leaks)" "$CENSUS2_ISO/"
crow "BF S1 with imported printf and bc_curl functions" ok "$CENSUS2_OK" 1 \
  m_env "BASH_FUNC_printf%%=() { : > '$WORK/fx.row/bf_printf'; builtin printf \"\$@\"; }" "BASH_FUNC_bc_curl%%=() { : > '$WORK/fx.row/bf_bc_curl'; return 1; }"
eq "census2 BF: the imported functions never ran (removed on the first line after the xtrace refusal)" "$(ls "$FX"/bf_* 2> /dev/null | wc -l | tr -d ' ')/$(cat "$FX/curl_iso" 2> /dev/null)" "0/$CENSUS2_ISO"
crow "P4 must-PASS an imported harmless which function does not STOP the run" ok "$CENSUS2_OK" 1 m_env 'BASH_FUNC_which%%=() { command -v "$@"; }'
al_line="$(awk '/^_census_sent_id\(\) \{/{p=1} p{print} p&&/^\}/{exit}' "$SUT" | grep -E '^[[:space:]]*[A-Za-z_|]+\) ;;[[:space:]]*$' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
eq "census2 AL: the reader subshell's export allowlist is exactly PATH|LC_ALL|TMPDIR (F27, full-line match)" "$al_line" "PATH|LC_ALL|TMPDIR) ;;"
# T1: JFP_ONLY_ITEM (and an inherited ONLY_ITEM) without JFP_TEST=1 filters nothing (F33); every source fails, sleeps are stubbed
fresh two; touch "$FX/fail_all"; : > "$FX/sleeps"
OUT="$(env -i PATH="$STUB_SLEEP:$STUB:/usr/bin:/bin" HOME="$WORK" JFP_ONLY_ITEM=connector_census ONLY_ITEM=connector_census JFP_FX="$FX" JFP_SLEEP_LOG="$FX/sleeps" \
  "$BASH" "$SUT" --act jb2-merge --jb2-pr 600 2> "$FX/err")"
eq "census2 T1: without JFP_TEST=1 the item filter is ignored (every jb2-merge item emits)" "$(items)/$([[ -s "$FX/curl_refused" ]] && echo refused || echo clean)" "$JB2_ITEMS/clean"
# T2, T2b (F32): the JFP_TEST seam refuses a live-looking credential or a doppler run before any read
for t2_name in SENTRY_ISSUE_RO_TOKEN BETTERSTACK_QUERY_PASSWORD BS_TOKEN BETTERSTACK_API_TOKEN_READONLY CF_API_TOKEN_TUNNEL_READ CF_API_TOKEN; do
  fresh two; m_env "$t2_name=live-looking-not-a-secret"; act_run jb2-merge
  eq "census2 T2: JFP_TEST=1 with a live-looking $t2_name exits 78, prints nothing, calls no stub" "$RC/$OUT/$(stubcalls)/$(grep -c "($t2_name)" "$FX/err")" "78//none/1"
done
fresh two; m_env DOPPLER_ENVIRONMENT=prd; act_run jb2-merge
eq "census2 T2b: JFP_TEST=1 under a doppler run (DOPPLER_ENVIRONMENT set) exits 78, prints nothing, calls no stub" "$RC/$OUT/$(stubcalls)" "78//none"

echo "=== Bounded retry in _reh_job, _reh_runs, _run_logs and fast whitespace check ==="
# Scenario 1: _reh_job transient HTTP 500 recovery (1 fail -> 200 OK)
fresh jb1-merge
fxfail "$A/jobs/50003/logs" 1
act_run jb1-merge
eq "retry _reh_job: 1 transient failure recovers (base_check/weekdays/outage_episode/verdict/rc)" \
  "$(res base_check)/$(res weekdays)/$(res outage_episode)/$(verdict)/$RC" "ok/ok/ok/GO/0"
eq "retry _reh_job: job 50003 fetched exactly twice" "$(grep -cF "jobs/50003/logs" "$FX/calls")" "2"

# Scenario 2: _reh_job 2 mixed transient failures (rc=1, empty -> attempt 3 succeeds)
fresh jb1-merge
fxfail_seq "$A/jobs/50003/logs" 1 empty
act_run jb1-merge
eq "retry _reh_job: 2 mixed transient failures (rc=1, empty) recover on attempt 3" "$(res base_check)/$(verdict)/$RC" "ok/GO/0"
eq "retry _reh_job: job 50003 fetched exactly 3 times" "$(grep -cF "jobs/50003/logs" "$FX/calls")" "3"

# Scenario 3: _reh_job exhaustion (3 failures) fails closed to unverified
fresh jb1-merge
fxfail "$A/jobs/50003/logs" 3
act_run jb1-merge
eq "retry _reh_job: 3 failures exhaust and fail closed (unverified/STOP)" \
  "$(res base_check)/$(res weekdays)/$(res outage_episode)/$(verdict)/$RC" "unverified/unverified/unverified/STOP/1"
ok "retry _reh_job: exhaustion evidence names 1 job log unreadable" "$(grep -q '1 job log(s) are unreadable' <<< "$(evid base_check)"; echo $?)"
eq "retry _reh_job: exhausted job 50003 fetched exactly 3 times" "$(grep -cF "jobs/50003/logs" "$FX/calls")" "3"

# Scenario 4: _reh_runs transient failure recovery across rounds (preserving per_page 100 -> 30 -> 100)
fresh jb1-merge
fxfail "$A/runs/1001/jobs?filter=all&per_page=100" 1
act_run jb1-merge
eq "retry _reh_runs: round-1 100+30 fail recovers on round-2 per_page=100" \
  "$(res base_check)/$(res weekdays)/$(res outage_episode)/$(verdict)/$RC" "ok/ok/ok/GO/0"
eq "retry _reh_runs: run 1001 query sequence is exact 100 -> 30 -> 100" \
  "$(grep -F "runs/1001/jobs?" "$FX/calls" | sed -nE 's/.*per_page=([0-9]+).*/\1/p' | tr '\n' ',')" "100,30,100,"

# Scenario 5: _reh_runs recovery on round 3 per_page=30 on a non-first run (1004)
fresh jb1-merge
fx "$A/runs/1004/jobs?filter=all&per_page=30" "$(cat "$FX/api/$(key "$A/runs/1004/jobs?filter=all&per_page=100")")"
fxrc "$A/runs/1004/jobs?filter=all&per_page=100"
fxfail "$A/runs/1004/jobs?filter=all&per_page=30" 2
act_run jb1-merge
eq "retry _reh_runs: non-first run 1004 recovers on round-3 per_page=30" "$(res base_check)/$(verdict)/$RC" "ok/GO/0"
eq "retry _reh_runs: run 1004 queried per_page=100 3 times and per_page=30 3 times" \
  "$(grep -cF "runs/1004/jobs?filter=all&per_page=100" "$FX/calls")/$(grep -cF "runs/1004/jobs?filter=all&per_page=30" "$FX/calls")" "3/3"

# Scenario 6: _reh_runs exhaustion fails closed to unverified
fresh jb1-merge
fxrc "$A/runs/1001/jobs?filter=all&per_page=100"
fxrc "$A/runs/1001/jobs?filter=all&per_page=30"
act_run jb1-merge
eq "retry _reh_runs: 3-round exhaustion fails closed (unverified/STOP)" "$(res base_check)/$(verdict)/$RC" "unverified/STOP/1"
ok "retry _reh_runs: exhaustion evidence names 1 run unreadable" "$(grep -q 'the jobs of 1 run(s) are unreadable' <<< "$(evid base_check)"; echo $?)"
eq "retry _reh_runs: exhausted run 1001 queried 3 times each for per_page=100 and per_page=30" \
  "$(grep -cF "runs/1001/jobs?filter=all&per_page=100" "$FX/calls")/$(grep -cF "runs/1001/jobs?filter=all&per_page=30" "$FX/calls")" "3/3"

# Scenario 7: _run_logs transient recovery + partial & empty staging isolation on multi-job zero_drift (jb2-merge)
fresh jb2-merge
m_zd_setup_manual_rerun
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&status=completed&per_page=20" \
  "{\"workflow_runs\":[$(run_obj 9010 completed success 5a5a 2026-12-10T10:00:00Z 2026-12-10T10:15:00Z workflow_dispatch)]}"
fxfail_seq "$A/jobs/7010/logs" \
  "partial:2026-12-10T09:10:00.0000000Z No changes. Your infrastructure matches the configuration." \
  empty
act_run jb2-merge
eq "retry _run_logs: partial+empty failed attempts isolated by staging (zero_drift ok)" "$(res zero_drift)" "ok"
eq "retry _run_logs: job 7099 fetched once and job 7010 fetched 3 times" \
  "$(grep -cF "jobs/7099/logs" "$FX/calls")/$(grep -cF "jobs/7010/logs" "$FX/calls")" "1/3"

# Scenario 8: _run_logs exhaustion and 0-byte log fail closed to unverified (single-job & multi-job, jb1-dispatch)
fresh jb1-dispatch
fxfail "$A/jobs/7101/logs" 3
act_run jb1-dispatch
eq "retry _run_logs: 3 failures exhaust and fail closed (post_merge_push_apply unverified)" \
  "$(res post_merge_push_apply)/$(verdict)/$RC" "unverified/STOP/1"
eq "retry _run_logs: exhausted job 7101 fetched 3 times" "$(grep -cF "jobs/7101/logs" "$FX/calls")" "3"

fresh jb1-dispatch
fxfail "$A/jobs/7101/logs" 3 empty
act_run jb1-dispatch
eq "retry _run_logs: 3 empty 0-byte responses fail closed (post_merge_push_apply unverified)" \
  "$(res post_merge_push_apply)/$(verdict)/$RC" "unverified/STOP/1"
eq "retry _run_logs: empty job 7101 fetched 3 times" "$(grep -cF "jobs/7101/logs" "$FX/calls")" "3"

fresh jb1-dispatch
fx "$A/runs/9101/jobs?filter=latest&per_page=100" \
  '{"jobs":[{"id":7100,"name":"preflight","conclusion":"success","steps":[]},{"id":7101,"name":"apply","conclusion":"success","steps":[{"name":"Terraform apply","conclusion":"success"},{"name":"Terraform apply (SSH-provisioned resources, over the bridge)","conclusion":"success"},{"name":"Terraform plan (allow-list, non-SSH resources only)","conclusion":"success"}]}]}'
fx "$A/jobs/7100/logs" '2026-12-10T08:01:00.0000000Z preflight ok'
fxfail "$A/jobs/7101/logs" 3
act_run jb1-dispatch
eq "retry _run_logs: multi-job exhaustion on second job fails closed (unverified)" \
  "$(res post_merge_push_apply)/$(verdict)/$RC" "unverified/STOP/1"
eq "retry _run_logs: multi-job fetched job 7100 once and exhausted job 7101 3 times" \
  "$(grep -cF "jobs/7100/logs" "$FX/calls")/$(grep -cF "jobs/7101/logs" "$FX/calls")" "1/3"

# Scenario 9: Discriminating whitespace-only response rejection in _api, _api1, and _reh_runs
fresh post-flip
fx "repos/$R/pulls/601/files?per_page=100" $' \t\n\r '
act_run post-flip
eq "whitespace _api: whitespace-only PR files response fails closed as unverified (not bad)" "$(res jc_green)" "unverified"

fresh later-act
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&status=completed&per_page=20" $' \t\n\r '
act_run later-act
eq "whitespace _api1: whitespace-only runs response fails closed as unverified (r12_tunnel_write)" "$(res r12_tunnel_write)" "unverified"

fresh jb2-merge
fx "$A/runs/9311" $' \t\n\r '
run_sut --record-arm 9311
eq "whitespace _api1: --record-arm 9311 rejects whitespace-only run JSON (rc=1)" "$RC" "1"
ok "whitespace _api1: --record-arm 9311 reports unreadable (not wrong-workflow)" "$(grep -q 'arm run=9311 unreadable' "$FX/err"; echo $?)"

fresh jb1-merge
fx "$A/runs/1003/jobs?filter=all&per_page=100" $' \t\n\r '
fx "$A/runs/1003/jobs?filter=all&per_page=30" $' \t\n\r '
act_run jb1-merge
eq "whitespace _reh_runs: whitespace-only jobs response fails closed (unverified)" "$(res base_check)" "unverified"
ok "whitespace _reh_runs: exhaustion evidence names 1 run unreadable" "$(grep -q 'the jobs of 1 run(s) are unreadable' <<< "$(evid base_check)"; echo $?)"
eq "whitespace _reh_runs: run 1003 queried 3 times each for per_page=100 and per_page=30" \
  "$(grep -cF "runs/1003/jobs?filter=all&per_page=100" "$FX/calls")/$(grep -cF "runs/1003/jobs?filter=all&per_page=30" "$FX/calls")" "3/3"

eq "whitespace static: zero O(N^2) //[:space:]/ substitutions remain in SUT" \
  "$(grep -c '//\[\[:space:\]\]/' "$SUT" || true)" "0"
eq "whitespace static: _api and _api1 gate with [[ \"\$raw\" =~ [^[:space:]] ]] || return 1" \
  "$(grep -vE '^[[:space:]]*#' "$SUT" | grep -cF '[[ "$raw" =~ [^[:space:]] ]] || return 1')" "2"
eq "whitespace static: _reh_runs gates with && [[ \"\$raw\" =~ [^[:space:]] ]]" \
  "$(grep -vE '^[[:space:]]*#' "$SUT" | grep -cF '&& [[ "$raw" =~ [^[:space:]] ]]')" "1"

# Scenario 10: Second-member transient recovery and exhaustion in _reh_job
fresh jb1-merge
fxfail "$A/jobs/50004/logs" 1
act_run jb1-merge
eq "retry _reh_job: second member 50004 transient failure recovers (base_check ok)" "$(res base_check)/$(verdict)/$RC" "ok/GO/0"
eq "retry _reh_job: first member 50001 fetched once and second member 50004 twice" \
  "$(grep -cF "jobs/50001/logs" "$FX/calls")/$(grep -cF "jobs/50004/logs" "$FX/calls")" "1/2"

fresh jb1-merge
fxfail "$A/jobs/50004/logs" 3
act_run jb1-merge
eq "retry _reh_job: second member 50004 exhaustion fails closed (unverified)" "$(res base_check)/$(verdict)/$RC" "unverified/STOP/1"
eq "retry _reh_job: first member 50001 fetched once and exhausted second member 50004 3 times" \
  "$(grep -cF "jobs/50001/logs" "$FX/calls")/$(grep -cF "jobs/50004/logs" "$FX/calls")" "1/3"

# Scenario 11 (review P3): _reh_runs transient empty recovery across rounds
fresh jb1-merge
fxfail "$A/runs/1001/jobs?filter=all&per_page=100" 1 empty
act_run jb1-merge
eq "retry _reh_runs: transient empty on round-1 recovers on round-2 per_page=100" "$(res base_check)/$(verdict)/$RC" "ok/GO/0"
eq "retry _reh_runs: transient empty query sequence is exact 100 -> 30 -> 100" \
  "$(grep -F "runs/1001/jobs?" "$FX/calls" | sed -nE 's/.*per_page=([0-9]+).*/\1/p' | tr '\n' ',')" "100,30,100,"

# Scenario 12 (review P2-2): _reh_runs rejects non-numeric job id before _reh_job path interpolation
fresh jb1-merge
fx "$A/runs/1001/jobs?filter=all&per_page=100" '{"jobs":[{"run_id":1001,"id":"../escape","name":"bastion-boot-rehearsal","conclusion":"success","started_at":"2026-12-02T03:00:00Z","completed_at":"2026-12-02T03:10:00Z"}]}'
fx "$A/runs/1001/jobs?filter=all&per_page=30" '{"jobs":[{"run_id":1001,"id":"../escape","name":"bastion-boot-rehearsal","conclusion":"success","started_at":"2026-12-02T03:00:00Z","completed_at":"2026-12-02T03:10:00Z"}]}'
act_run jb1-merge
eq "security _reh_runs: non-numeric job id fails closed as unverified" "$(res base_check)/$(verdict)/$RC" "unverified/STOP/1"

# Scenario 13 (review P2-3): cross-worker circuit breaker bounds systemic outage calls in _reh_runs and _reh_job
fresh jb1-merge
for _rid in $(seq 1001 1051); do fxrc "$A/runs/$_rid/jobs?filter=all&per_page=100"; fxrc "$A/runs/$_rid/jobs?filter=all&per_page=30"; done
act_run jb1-merge
_cb_runs_calls="$(grep -cF 'runs/' "$FX/calls" || true)"
eq "circuit-breaker _reh_runs: systemic outage fails closed (unverified/STOP)" "$(res base_check)/$(verdict)/$RC" "unverified/STOP/1"
ok "circuit-breaker _reh_runs: systemic outage bounds calls below 306 unbreakered retries (got $_cb_runs_calls < 200)" "$([[ "$_cb_runs_calls" -lt 200 ]]; echo $?)"

fresh jb1-merge
for _jid in $(seq 50001 50051); do fxrc "$A/jobs/$_jid/logs"; done
act_run jb1-merge
_cb_jobs_calls="$(grep -cF 'jobs/500' "$FX/calls" || true)"
eq "circuit-breaker _reh_job: systemic outage fails closed (unverified/STOP)" "$(res base_check)/$(verdict)/$RC" "unverified/STOP/1"
ok "circuit-breaker _reh_job: systemic outage bounds calls below 153 unbreakered retries (got $_cb_jobs_calls < 110)" "$([[ "$_cb_jobs_calls" -lt 110 ]]; echo $?)"

# Scenario 14 (review P2-4): sleep backoff and JFP_RETRY_SLEEP export/seam mutation coverage
fresh jb1-merge
fxfail "$A/jobs/50003/logs" 3
: > "$FX/sleeps"
env -i PATH="$STUB_SLEEP:$STUB:/usr/bin:/bin" HOME="$WORK" JFP_TEST=1 JFP_ROOT="$FX/root" JFP_NOW="$NOW" JFP_FX="$FX" JFP_SLEEP_LOG="$FX/sleeps" \
  "$BASH" "$SUT" --act jb1-merge --jb1-pr 500 --revert-pr 501 > /dev/null 2>&1 || true
eq "backoff seam _reh_job: JFP_TEST=1 exports JFP_RETRY_SLEEP=0 to workers (0 sleeps)" "$(tr '\n' ',' < "$FX/sleeps")" ""

fresh jb1-merge
fxrc "$A/runs/1001/jobs?filter=all&per_page=100"
fxrc "$A/runs/1001/jobs?filter=all&per_page=30"
: > "$FX/sleeps"
env -i PATH="$STUB_SLEEP:$STUB:/usr/bin:/bin" HOME="$WORK" JFP_TEST=1 JFP_ROOT="$FX/root" JFP_NOW="$NOW" JFP_FX="$FX" JFP_SLEEP_LOG="$FX/sleeps" \
  "$BASH" "$SUT" --act jb1-merge --jb1-pr 500 --revert-pr 501 > /dev/null 2>&1 || true
eq "backoff seam _reh_runs: JFP_TEST=1 exports JFP_RETRY_SLEEP=0 to workers (0 sleeps)" "$(tr '\n' ',' < "$FX/sleeps")" ""

fresh jb2-merge
fxfail "$A/jobs/89311/logs" 3
: > "$FX/sleeps"
_prod_rc=0
env -i PATH="$STUB_SLEEP:$STUB:/usr/bin:/bin" HOME="$WORK" JFP_RETRY_SLEEP=0 JFP_FX="$FX" JFP_SLEEP_LOG="$FX/sleeps" \
  "$BASH" "$SUT" --record-arm 9311 > /dev/null 2> "$FX/err" || _prod_rc=$?
eq "backoff prod _run_logs: without JFP_TEST=1, ambient JFP_RETRY_SLEEP=0 is ignored and sleeps 1,2 (no trailing sleep)" \
  "$_prod_rc/$(tr '\n' ',' < "$FX/sleeps")" "1/1,2,"

# #7797: under xtrace, a live Better Stack, Cloudflare or Sentry credential in the environment is refused before anything
# runs (exit 78). Each run is a clean env -i on the two-holder fixture (stub PATH, JFP_TEST seam, --act jb2-merge), so a
# missing refusal would reach the stubs, never the real gh, Cloudflare or Sentry (#12867 PR 2, F34).
XT_ERR="$WORK/xtrace.err"
xt_run() { # [<NAME=value>] <bash> -x <sut> [args...]: in a clean environment; rc in xt_rc, stderr in $XT_ERR
  fresh two; sync_root; mkdir -p "$FX/tmp"
  env -i PATH="$STUB_SLEEP:$STUB:/usr/bin:/bin" HOME="$WORK" JFP_TEST=1 JFP_ROOT="$FX/root" JFP_NOW="$NOW" JFP_FX="$FX" \
    JFP_SLEEP_LOG="$FX/sleeps" TMPDIR="$FX/tmp" "$@" > /dev/null 2> "$XT_ERR"; xt_rc=$?
}
for xt_var in BETTERSTACK_QUERY_PASSWORD BS_TOKEN BETTERSTACK_API_TOKEN_READONLY CF_API_TOKEN_TUNNEL_READ CF_API_TOKEN \
  SENTRY_ISSUE_RO_TOKEN SENTRY_ISSUE_RW_TOKEN SENTRY_AUTH_TOKEN SENTRY_API_TOKEN SENTRY_ACTIONS_RO_TOKEN; do
  xt_run "$xt_var=fixture-xtrace-not-a-secret" "$BASH" -x "$SUT" --act jb2-merge --jb2-pr 600 --jc-pr 601
  eq "#7797 xtrace with $xt_var set is refused (exit 78)" "$xt_rc" "78"
  ok "#7797 ... and the refusal is the first thing traced: no value reaches stderr ($xt_var)" "$(grep -q 'fixture-xtrace-not-a-secret' "$XT_ERR"; [[ $? -ne 0 ]]; echo $?)"
  eq "#7797 ... and no stub was called ($xt_var)" "$(stubcalls)" "none"
done
xt_run "$BASH" -x "$SUT"
eq "#7797 xtrace with no credential set is not refused (usage error, exit 2), and no stub was called" "$xt_rc/$(stubcalls)" "2/none"

# Regression (#12867): it_uf_c control read (agent_sessions_live=) uses bounded 10m/60 window (no --no-archive),
# while all 5 UFC_PHRASES fault reads keep the full soak --since window and --limit 400.
fresh jb2-merge
act_run jb2-merge
_ctrl_argv="$(grep -F 'agent_sessions_live=' "$FX/bsq_argv" | head -n 1 || true)"
eq "uf_c_before control read passes bounded --since 10m --limit 60 (no --no-archive)" \
  "$_ctrl_argv" "--since 10m --grep agent_sessions_live= --limit 60"
_fault_24h="$(grep -F -v 'agent_sessions_live=' "$FX/bsq_argv" | grep -cE '^--since 24h --grep .+ --limit 400$' || true)"
eq "uf_c_before fault reads keep full --since 24h --limit 400 across all 5 phrases" "$_fault_24h" "5"

fresh post-flip
act_run post-flip
_ctrl_during="$(grep -F 'agent_sessions_live=' "$FX/bsq_argv" | head -n 1 || true)"
eq "uf_c_during control read passes bounded --since 10m --limit 60" \
  "$_ctrl_during" "--since 10m --grep agent_sessions_live= --limit 60"
_fault_during="$(grep -F -v 'agent_sessions_live=' "$FX/bsq_argv" | grep -cE '^--since 2026-12-10T10:00:00Z --grep .+ --limit 400$' || true)"
eq "uf_c_during fault reads keep merge-time --since and --limit 400 across all 5 phrases" "$_fault_during" "5"

# zero_drift's :(exclude) set must equal the main push apply's `!apps/web-platform/infra/<root>/**` negations, both read
# from the real files: a sub-root the push apply does not route (a dispatch-only root) cannot reach the main root's
# No-changes plan, so a diff there is not drift; the next such root added to one list and not the other reds here.
zd_wf="$(python3 -I -c '
import re, sys, yaml
w = yaml.safe_load(open(sys.argv[1]))
on = w.get(True) or w.get("on") or {}
for p in ((on.get("push") or {}).get("paths") or []):
    m = re.fullmatch(r"!(apps/web-platform/infra/[A-Za-z0-9_.-]+)/\*\*", str(p))
    if m:
        print(m.group(1))
' "$REPO_ROOT/.github/workflows/apply-web-platform-infra.yml" | LC_ALL=C sort | paste -sd, -)"
# The extraction reads ONLY the it_zero_drift() body (its opening line to the first column-0 `}`), so exclude text
# elsewhere in the file (a dead heredoc, a comment block, another function) cannot answer for the live diff.
zd_excl() { # <preflight file> -> the sorted, comma-joined :(exclude) paths inside it_zero_drift()
  awk '/^it_zero_drift\(\) \{/{p=1} p{print} p&&/^\}/{exit}' "$1" | grep -oE "^[[:space:]]+':\(exclude\)[^']+' " \
    | sed -E "s/^[[:space:]]+':\(exclude\)([^']+)' $/\1/" | LC_ALL=C sort | paste -sd, -
}
zd_sut="$(zd_excl "$SUT")"
ok "zero_drift parity: the push apply's sub-root negations were read (non-empty)" "$([[ -n "$zd_wf" ]]; echo $?)"
eq "zero_drift parity: the preflight's :(exclude) set equals apply-web-platform-infra.yml's push.paths !apps/web-platform/infra/<root>/** negations" "$zd_sut" "$zd_wf"
# Mutant: the git-data-root-key exclude moved out of it_zero_drift into a dead heredoc after it. A whole-file read would
# still see four; the scoped read sees three and reds.
ZD_MUT="$WORK/zd-mut-preflight.sh"
grep -vxF "    ':(exclude)apps/web-platform/infra/git-data-root-key' \\" "$SUT" > "$ZD_MUT"
printf '%s\n' ": <<'DEAD'" "    ':(exclude)apps/web-platform/infra/git-data-root-key' \\" "DEAD" >> "$ZD_MUT"
zd_whole="$(grep -oE "^[[:space:]]+':\(exclude\)[^']+' " "$ZD_MUT" | sed -E "s/^[[:space:]]+':\(exclude\)([^']+)' $/\1/" | LC_ALL=C sort | paste -sd, -)"
ok "zero_drift parity mutant landed: the exclude line left it_zero_drift, a 3-line dead heredoc holds it (net +2 lines), and a whole-file read still sees the full set" \
  "$([[ "$(($(wc -l < "$SUT") - $(wc -l < "$ZD_MUT")))" == -2 && "$zd_whole" == "$zd_wf" ]]; echo $?)"
ok "zero_drift parity mutant: with that exclude only in a dead heredoc, the scoped read differs from the push negations (RED)" \
  "$([[ "$(zd_excl "$ZD_MUT")" != "$zd_wf" ]]; echo $?)"

echo
MIN_CASES=1009
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'jump-flip-preflight: FAIL (only %d assertions; floor %d)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then printf 'jump-flip-preflight: FAIL (accounting)\n' >&2; exit 1; fi
if [[ "$fails" -gt 0 ]]; then printf 'jump-flip-preflight: FAIL (%d of %d failed)\n' "$fails" "$cases" >&2; exit 1; fi
printf '%d assertions passed\njump-flip-preflight: PASS\n' "$cases"
