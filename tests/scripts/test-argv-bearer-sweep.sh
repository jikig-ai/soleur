#!/usr/bin/env bash
# Guard 2 of the argv-bearer sweep (#7843, plan 2026-10-06-chore-sweep-argv-bearer-tokens-
# to-curl-config-stdin): the CONVERSION BATTERY.
#
# PROPERTY. For every followthrough probe that holds a credentialed curl, a run that
# reaches the call records the bearer on curl's STDIN and never in curl's argument list;
# an unusable credential produces zero calls and never the script's PASS outcome; a
# stripped or rejected credential produces the script's TRANSIENT status, never PASS.
#
# THE CHOKEPOINT is a PATH-shim `curl` that every row runs the script under
# (`env -i PATH=<shim>:<symlink dir of needed real tools> HOME TMPDIR`, fail-closed
# gh/doppler/ssh stubs). It records each call to calls/<n>.argv (NUL-delimited) and
# calls/<n>.stdin (a `--data-binary @-` / `-d @-` body goes to calls/<n>.body), models real
# curl (reads stdin ONLY for `--config -`/`-K -`/`-H @-`/`--data-binary @-`/`-d @-`; an
# arity table for flags with values; -o, -D, -w in both the real-newline and `\n` forms;
# exit 22 on HTTP >= 400 with -f/--fail/--fail-with-body; exit 99 `UNMODELLED FLAG` for
# anything outside its table), parses stdin config lines against
# `^header = "[^"\\]*"$` and records INJECTED for any other line, and is AUTH-GATED: 200
# and a canned body only when `Authorization: Bearer <fixture>` arrives, else 401.
#
# INSTRUMENT CONTROLS run first and abort the suite with FATAL (a green battery over a
# blind shim is the failure this suite exists to prevent):
#   C1 a canonical-compliant synthetic probe must be GREEN;
#   C2 an argv-bearer synthetic probe must be RED on the 'token in recorded argv' check;
#   C3 the real-curl ORACLE: `curl --libcurl` against http://127.0.0.1:9/ (nothing
#      listens; no server needed) must show exactly one Authorization header append for
#      the stdin config form and a SECOND CURLOPT_URL for a hostile token
#      (quote + newline + `url = "..."`) -- so the shim's INJECTED model is calibrated to
#      the real tool, not to the author's belief about it.
#
# EVERY DERIVED PROBE ASSERTS THE FULL CONTRACT (bearer on stdin, token in no argv, hostile
# tokens refused, xtrace refusal, 100 KB pipefail). Baseline E (scripts/lint-shell-trace-
# credential-refusal-e.baseline.txt) lists only the deferred host-deployed infra scripts, so a
# followthrough probe reappearing there is itself a failure (population row below).
#
# THE POPULATION IS DERIVED (git ls-files scripts/followthroughs/*.sh holding a
# credentialed curl), never counted: each member must be in exactly one of the dynamic
# manifest, the static-only exclusions (with a justification and a row that goes RED when
# the probe becomes hermetically reachable) or the delegated list (owning test named).
#
# All tokens are SYNTHESIZED. No network, no Doppler, no real credential is ever read.
set -uo pipefail

# STDIN IS CLOSED FOR THE WHOLE SUITE (#11572 item 13). Children inherit this process's stdin, and the S6 stub `docker`
# (written below) drains it unconditionally with `pw="$(cat)"` on every arm: under an open stdin (a terminal, a CI pipe
# that never closes) any call that reaches it without its own piped stdin blocks forever. Other readers of stdin exist too
# (the curl shim cats its body for `@-` and `--config -`); only the `read` loops in this file are all fed by a here-string, a
# file, a process substitution or a pipe. This line gives every child that is not handed its own stdin an immediate EOF.
# The pin rows after `_selftest_report` assert that it stays the FIRST statement after `set -uo pipefail`, and that fd 0
# really is /dev/null at run time.
exec < /dev/null

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT" || { echo "FATAL: cannot cd to $REPO_ROOT" >&2; exit 2; }

pass=0; fail=0; CASES=0

# ONE scratch root, ONE EXIT trap, installed before anything is written under it.
TMPD="$(mktemp -d -t argv-bearer-sweep.XXXXXXXX)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
trap 'rm -rf "$TMPD"' EXIT

# Canonical assert_fixture_dir — byte-identical copy (fixture-scan.py requires
# the verbatim body; see plugins/soleur/test/test-helpers.sh). Every fixture in
# this suite is written under $TMPD and the EXIT trap removes it recursively, so
# a relative or `..`-bearing root would put both the writes and the `rm -rf`
# somewhere other than the scratch dir.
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
assert_fixture_dir "$TMPD"

_report() {
  local label="$1" status="$2" detail="${3:-}"
  if [[ "$status" == "ok" ]]; then
    pass=$((pass + 1)); echo "[ok] $label"
  else
    fail=$((fail + 1)); echo "[FAIL] $label $detail" >&2
  fi
}
# Every row goes through `row`, which counts at the CALL SITE. `pass + fail` is reconciled
# against CASES at the bottom, so a `_report` that silently stops counting cannot hide.
row() { CASES=$((CASES + 1)); _report "$@"; }

# INSTRUMENT SELF-TEST of the pass/fail helper. Both counters are moved only inside
# `_report`; a floor over `pass + fail` is computed from the very helper it backstops
# (measured elsewhere: routing the fail branch into `pass` left a suite green with two
# failing rows). Only driving the helper in BOTH directions can see that. Counters are
# restored so the row count stays exact. Failures are reported with printf + exit, never
# through the helpers they guard.
_selftest_report() {
  local p0=$pass f0=$fail c0=$CASES
  row "instrument self-test: ok moves pass" ok
  if [[ "$pass" -ne $((p0 + 1)) || "$fail" -ne "$f0" ]]; then
    printf '[FATAL] _report ok did not move pass alone (pass %s->%s, fail %s->%s)\n' "$p0" "$pass" "$f0" "$fail" >&2
    exit 2
  fi
  row "instrument self-test: fail moves fail (expected; retracted immediately)" fail
  if [[ "$fail" -ne $((f0 + 1)) || "$pass" -ne $((p0 + 1)) ]]; then
    printf '[FATAL] _report fail did not move fail alone (pass %s->%s, fail %s->%s)\n' "$p0" "$pass" "$f0" "$fail" >&2
    exit 2
  fi
  pass=$p0; fail=$f0; CASES=$c0
}
_selftest_report

# Pin of the `exec < /dev/null` above (Guard 3 of #11572 item 13): it must be the FIRST statement after the first
# `set -uo pipefail`, at column 0 and unconditional. A layout where it sits later, inside a function, an `if` or a `case` arm
# is refused (each of those lets a child be started with the inherited stdin before it runs, or never runs it).
_pin_exec_stdin() { # <suite file>
  awk '
    !s && $0 == "set -uo pipefail" { s = 1; next }
    s && !r && $0 !~ /^[[:space:]]*(#|$)/ { r = 1; ok = ($0 == "exec < /dev/null") }
    END { exit !(s && r && ok) }' "$1"
}
if _pin_exec_stdin "${BASH_SOURCE[0]}"; then row "stdin: the suite closes its stdin (exec < /dev/null) as the first statement after set -uo pipefail" ok
else row "stdin: the suite closes its stdin (exec < /dev/null) as the first statement after set -uo pipefail" fail "the exec line is missing, not first, conditional, or nested"; fi
# Runtime: fd 0 really is /dev/null (the file pin above cannot see an exec that never ran). Without /proc, a read that returns
# EOF at once (rc 1) stands in; an open stdin would time out (rc > 128) instead.
_fd0="$(readlink /proc/self/fd/0 2>/dev/null || true)"
if [[ -z "$_fd0" ]]; then IFS= read -r -t 2 _fd0_line; _fd0_rc=$?; [[ "$_fd0_rc" == 1 ]] && _fd0=/dev/null; fi
if [[ "$_fd0" == /dev/null ]]; then row "stdin: fd 0 is /dev/null at run time" ok
else row "stdin: fd 0 is /dev/null at run time" fail "fd 0 is '$_fd0'"; fi
# Controls: the pin accepts the canonical layout and refuses each broken one (written under the scratch root).
printf '#!/usr/bin/env bash\n# c\nset -uo pipefail\n\n# note\nexec < /dev/null\nX=1\n' > "$TMPD/pin-good.sh"
printf '#!/usr/bin/env bash\nset -uo pipefail\nX=1\nexec < /dev/null\n' > "$TMPD/pin-late.sh"
printf '#!/usr/bin/env bash\nset -uo pipefail\nf() {\nexec < /dev/null\n}\nX=1\n' > "$TMPD/pin-nested.sh"
printf '#!/usr/bin/env bash\nset -uo pipefail\nif false; then\nexec < /dev/null\nfi\nX=1\n' > "$TMPD/pin-conditional.sh"
# A comment above the real `set` that quotes it: an anchor loosened to a substring match would start counting at the comment,
# and then accept the exec line that sits between the comment and the real `set`.
printf '#!/usr/bin/env bash\n# note: set -uo pipefail\nexec < /dev/null\nset -uo pipefail\nX=1\n' > "$TMPD/pin-set-quoted.sh"
printf '#!/usr/bin/env bash\nset -uo pipefail\n exec < /dev/null\nX=1\n' > "$TMPD/pin-exec-indented.sh"
printf '#!/usr/bin/env bash\nset -uo pipefail\nexec < /dev/null || true\nX=1\n' > "$TMPD/pin-exec-trailing.sh"
if _pin_exec_stdin "$TMPD/pin-good.sh"; then row "stdin pin control: the canonical layout (exec first after set, comments and blanks between) is accepted" ok
else row "stdin pin control: the canonical layout (exec first after set, comments and blanks between) is accepted" fail "a good layout was refused"; fi
for _pin_bad in late nested conditional set-quoted; do
  if _pin_exec_stdin "$TMPD/pin-$_pin_bad.sh"; then row "stdin pin control: the $_pin_bad layout is refused" fail "the pin accepted a $_pin_bad layout"
  else row "stdin pin control: the $_pin_bad layout is refused" ok; fi
done
if _pin_exec_stdin "$TMPD/pin-exec-indented.sh" || _pin_exec_stdin "$TMPD/pin-exec-trailing.sh"; then
  row "stdin pin control: an exec line with a leading space, or with trailing text, is refused" fail "the pin accepted an altered exec line"
else row "stdin pin control: an exec line with a leading space, or with trailing text, is refused" ok; fi

# --------------------------------------------------------------------------------------
# TOOLING: the real tools a probe needs, symlinked into ONE dir. curl/gh/doppler/ssh/git are
# deliberately absent: the shim dir supplies curl, and the others are fail-closed stubs.
# --------------------------------------------------------------------------------------
BASH_BIN="$(type -P bash)" || { echo "FATAL: no bash" >&2; exit 2; }
REAL_CURL="$(type -P curl || true)"
[[ -n "$REAL_CURL" ]] || { echo "FATAL: no real curl for the --libcurl oracle (control C3)" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "FATAL: jq is required (every probe parses with it)" >&2; exit 2; }
command -v git >/dev/null 2>&1 || { echo "FATAL: git is required (the population is derived from git ls-files)" >&2; exit 2; }

REALBIN="$TMPD/realbin"; SHIMDIR="$TMPD/shimbin"; SYN="$TMPD/synth"; BODIES="$TMPD/bodies"; ROWS="$TMPD/rows"
for d in "$REALBIN" "$SHIMDIR" "$SYN" "$BODIES" "$ROWS"; do
  assert_fixture_dir "$d"
  mkdir -p "$d"
done
for t in bash cat date grep egrep head tail jq sed tr awk sort uniq wc mktemp rm mkdir env dirname basename cut tee expr sleep readlink ls cp mv xargs true false id uname paste openssl stat; do
  p="$(type -P "$t" || true)"
  [[ -n "$p" ]] && ln -s "$p" "$REALBIN/$t"
done

# THE SHIM. A quoted heredoc so nothing expands at write time; the interpreter line is
# rewritten to the absolute bash afterwards (an `env -i` PATH has no /usr/bin/env guarantee).
cat > "$SHIMDIR/curl" <<'SHIM_EOF'
#!/usr/bin/env bash
# PATH-shim curl for tests/scripts/test-argv-bearer-sweep.sh. Synthesized fixtures only.
set -u
D="${SHIM_DIR:?SHIM_DIR unset}"
mkdir -p "$D/calls"
n=0
[[ -r "$D/counter" ]] && read -r n < "$D/counter"
n=$((n + 1))
printf '%s\n' "$n" > "$D/counter"
C="$D/calls/$n"
printf '%s\0' "$@" > "$C.argv"

unmodelled() {
  printf 'UNMODELLED FLAG: %s\n' "$1" >&2
  printf '%s\n' "$1" >> "$D/unmodelled"
  exit 99
}

args=("$@"); i=0
hdrs=(); urls=(); out=""; dump=""; wfmt=""; failmode=""
use_cfg_stdin=0; use_hdr_stdin=0; body_stdin=""

apply_value() { # $1 flag, $2 value
  case "$1" in
    -H|--header)
      case "$2" in
        @-) use_hdr_stdin=1 ;;
        @*) unmodelled "$1 @file" ;;
        *) hdrs+=("$2") ;;
      esac ;;
    -K|--config)
      if [[ "$2" == "-" ]]; then use_cfg_stdin=1; else unmodelled "$1 <file>"; fi ;;
    -w|--write-out)
      case "$2" in @*) unmodelled "$1 @file" ;; esac
      wfmt="$2" ;;
    -o|--output) out="$2" ;;
    -D|--dump-header) dump="$2" ;;
    -d|--data|--data-binary|--data-raw|--data-urlencode)
      # A body on STDIN (`@-`) is read below, once the whole argv is parsed. `--data-binary @-`
      # keeps CR/LF; `-d/--data @-` strips them, exactly as real curl does (calibrated by
      # control C4 against `curl --libcurl`). A body FILE is not modelled: no probe uses one.
      case "$2" in
        @-) case "$1" in
              --data-binary) body_stdin=binary ;;
              -d|--data) body_stdin=strip ;;
              *) unmodelled "$1 @- (body on stdin)" ;;
            esac ;;
        @*) unmodelled "$1 @file" ;;
      esac ;;
    -X|--request|-m|--max-time|--connect-timeout|--max-redirs|--proto|--proto-redir|--retry|--retry-delay|--retry-max-time|-A|--user-agent|-u|--user|-e|--referer|--noproxy) : ;;
    --url) urls+=("$2") ;;
    *) unmodelled "$1" ;;
  esac
}

while (( i < ${#args[@]} )); do
  a="${args[i]}"; i=$((i + 1))
  case "$a" in
    --disable|--silent|--show-error|--globoff|--get|--location|--compressed|--http1.1) : ;;
    --fail) failmode=fail ;;
    --fail-with-body) failmode=body ;;
    --*=*) apply_value "${a%%=*}" "${a#*=}" ;;
    --header|--write-out|--output|--dump-header|--request|--data|--data-binary|--data-raw|--data-urlencode|--max-time|--connect-timeout|--max-redirs|--proto|--proto-redir|--retry|--retry-delay|--retry-max-time|--user-agent|--user|--referer|--noproxy|--url|--config)
      (( i < ${#args[@]} )) || unmodelled "$a (missing value)"
      apply_value "$a" "${args[i]}"; i=$((i + 1)) ;;
    --) while (( i < ${#args[@]} )); do urls+=("${args[i]}"); i=$((i + 1)); done ;;
    --*) unmodelled "$a" ;;
    -?*)
      c="${a:1}"
      while [[ -n "$c" ]]; do
        ch="${c:0:1}"; c="${c:1}"
        case "$ch" in
          s|S|g|G|L) : ;;
          f) failmode=fail ;;
          H|w|o|D|X|d|m|K|u|A|e)
            if [[ -n "$c" ]]; then val="$c"; c=""
            else
              (( i < ${#args[@]} )) || unmodelled "-$ch (missing value)"
              val="${args[i]}"; i=$((i + 1))
            fi
            apply_value "-$ch" "$val" ;;
          *) unmodelled "-$ch" ;;
        esac
      done ;;
    *) urls+=("$a") ;;
  esac
done

mode="${SHIM_MODE:-auth}"
case "$mode" in auth|deny|noauth|noread|fail7) : ;; *) unmodelled "SHIM_MODE=$mode" ;; esac
case "${SHIM_AUTH:-bearer}" in bearer|hmac-cf) : ;; *) unmodelled "SHIM_AUTH=${SHIM_AUTH}" ;; esac

# stdin is read ONLY for the forms real curl reads it for.
if [[ -n "$body_stdin" ]]; then
  data="$(cat; printf x)"; data="${data%x}"
  if [[ "${SHIM_MUTATE:-}" != nobody ]]; then
    if [[ "$body_stdin" == strip ]]; then printf '%s' "$data" | tr -d '\r\n' > "$C.body"; else printf '%s' "$data" > "$C.body"; fi
  fi
fi
if (( use_cfg_stdin || use_hdr_stdin )); then
  if [[ "$mode" == noread ]]; then
    : > "$C.stdin-unread"
  else
    data="$(cat; printf x)"; data="${data%x}"
    [[ "${SHIM_MUTATE:-}" == nostdin ]] || printf '%s' "$data" > "$C.stdin"
    lineno=0
    while IFS= read -r line || [[ -n "$line" ]]; do
      lineno=$((lineno + 1))
      [[ -z "$line" || "$line" == \#* ]] && continue
      if (( use_cfg_stdin )); then
        if [[ "$line" =~ ^header\ =\ \"([^\"\\]*)\"$ ]]; then
          hdrs+=("${BASH_REMATCH[1]}")
        else
          # The line CONTENT is never written: it may be the secret itself.
          printf 'INJECTED: stdin config line %s is not a bare header directive\n' "$lineno" >> "$C.injected"
        fi
      else
        if [[ "$line" =~ ^[A-Za-z][A-Za-z0-9-]*:\  ]]; then
          hdrs+=("$line")
        else
          printf 'INJECTED: stdin header line %s is not Name: value\n' "$lineno" >> "$C.injected"
        fi
      fi
    done < <(printf '%s' "$data")
  fi
fi

url="${urls[0]:-}"
hostpart="${url#*://}"; hostpart="${hostpart%%[/?#]*}"; hostpart="${hostpart##*@}"; hostpart="${hostpart%%:*}"
printf '%s\n' "$hostpart" > "$C.host"
# fail7: a transport failure (curl exit 7, connection refused), calibrated against real curl (control C4).
if [[ "$mode" == fail7 ]]; then printf 'curl: (7) Failed to connect\n' >&2; exit 7; fi

have_auth=0
for h in "${hdrs[@]:-}"; do
  [[ -n "${SHIM_FIXTURE_TOKEN:-}" && "$h" == "Authorization: ${SHIM_SCHEME:-Bearer} ${SHIM_FIXTURE_TOKEN}" ]] && have_auth=1
done
# Auth profile `hmac-cf` (S2-C): the deploy-webhook request shape. It is NOT shape-only: the digest is RECOMPUTED here over
# the recorded request body (empty when none was recorded) with SHIM_HMAC_KEY through the REAL openssl, and both Cloudflare
# Access values are compared exactly, so a hard-coded 64-zero digest, a wrong key, a body mismatch or a stale value is a 401.
if [[ "${SHIM_AUTH:-bearer}" == hmac-cf ]]; then
  have_auth=0; sig=""; cfid=""; cfsec=""
  for h in "${hdrs[@]:-}"; do
    case "$h" in
      "X-Signature-256: sha256="*) sig="${h#X-Signature-256: sha256=}" ;;
      "CF-Access-Client-Id: "*) cfid="${h#CF-Access-Client-Id: }" ;;
      "CF-Access-Client-Secret: "*) cfsec="${h#CF-Access-Client-Secret: }" ;;
    esac
  done
  bodyf="$C.body"; [[ -e "$bodyf" ]] || bodyf=/dev/null
  want="$("@REAL_OSSL@" dgst -sha256 -hmac "${SHIM_HMAC_KEY:-}" < "$bodyf" | sed 's/.*= //')"
  [[ -n "${SHIM_HMAC_KEY:-}" && -n "$want" && "$sig" == "$want" && -n "$cfid" && -n "$cfsec" \
     && "$cfid" == "${SHIM_CF_ID:-}" && "$cfsec" == "${SHIM_CF_SECRET:-}" ]] && have_auth=1
fi

case "$mode" in
  deny) status=401 ;;
  noauth|noread) status=200 ;;
  auth) if (( have_auth )); then status=200; else status=401; fi ;;
esac
[[ "${SHIM_MUTATE:-}" == noauth ]] && status=200
[[ -n "${SHIM_STATUS:-}" ]] && status="$SHIM_STATUS"
# SHIM_GATED_DIR/<host> (#12868): a hostname behind Cloudflare Access. No header at all gets Access's own stamped 403; a
# request that carries headers gets that file as its body.
gated=""; [[ -n "${SHIM_GATED_DIR:-}" && -f "${SHIM_GATED_DIR}/${hostpart}" ]] && gated="${SHIM_GATED_DIR}/${hostpart}"
if [[ -n "$gated" && "${#hdrs[@]}" -eq 0 ]]; then status=403; fi

if (( status == 200 )) || (( status < 400 )); then
  if [[ -n "$gated" ]]; then body="$(cat "$gated")"
  elif [[ -n "${SHIM_BODY_FILE:-}" ]]; then body="$(cat "$SHIM_BODY_FILE"; printf x)"; body="${body%x}"
  else body='{"data":[]}'; fi
else
  body='{"detail":"Invalid token"}'
fi

expand_w() {
  local s="$1" o=""
  while [[ -n "$s" ]]; do
    case "$s" in
      '%{http_code}'*) o+="$status"; s="${s#'%{http_code}'}" ;;
      '%{'*) unmodelled "-w ${s%%\}*}}" ;;
      '%%'*) o+="%"; s="${s#%%}" ;;
      '\n'*) o+=$'\n'; s="${s#\\n}" ;;
      '\r'*) o+=$'\r'; s="${s#\\r}" ;;
      '\t'*) o+=$'\t'; s="${s#\\t}" ;;
      '\\'*) o+='\'; s="${s#\\\\}" ;;
      *) o+="${s:0:1}"; s="${s:1}" ;;
    esac
  done
  printf '%s' "$o"
}

failed=0
if (( status >= 400 )) && [[ -n "$failmode" ]]; then failed=1; fi

hdr_block="HTTP/2 ${status}"$'\r\n'
[[ -n "${SHIM_LINK_HEADER:-}" ]] && hdr_block+="link: ${SHIM_LINK_HEADER}"$'\r\n'
[[ -n "$gated" && "$status" == 403 ]] && hdr_block+="cf-access-domain: ${hostpart}"$'\r\n'
hdr_block+=$'\r\n'
if [[ -n "$dump" ]]; then
  if [[ "$dump" == "-" ]]; then printf '%s' "$hdr_block"; else printf '%s' "$hdr_block" > "$dump"; fi
fi
if (( failed )) && [[ "$failmode" == fail ]]; then
  :
elif [[ -n "$out" ]]; then
  printf '%s' "$body" > "$out"
else
  printf '%s' "$body"
fi
[[ -n "$wfmt" ]] && expand_w "$wfmt"
if (( failed )); then
  printf 'curl: (22) The requested URL returned error: %s\n' "$status" >&2
  exit 22
fi
exit 0
SHIM_EOF
sed -i "1s|.*|#!${BASH_BIN}|" "$SHIMDIR/curl"
chmod +x "$SHIMDIR/curl"
# `jq` shim: records its argv (a `jq --arg pw "$PW"` regression is invisible to the curl shim: jq's own
# argv is world-readable too) and then runs the real jq. Passthrough, so every probe is unchanged.
REAL_JQ="$(type -P jq)"
cat > "$SHIMDIR/jq" <<'JQ_EOF'
#!/usr/bin/env bash
D="${SHIM_DIR:-}"
if [[ -n "$D" ]]; then
  mkdir -p "$D/jq"; n=0
  [[ -r "$D/jq/counter" ]] && read -r n < "$D/jq/counter"
  n=$((n + 1)); printf '%s\n' "$n" > "$D/jq/counter"
  printf '%s\0' "$@" > "$D/jq/$n.argv"
fi
exec "@REAL_JQ@" "$@"
JQ_EOF
sed -i "1s|.*|#!${BASH_BIN}|; s|@REAL_JQ@|${REAL_JQ}|" "$SHIMDIR/jq"
chmod +x "$SHIMDIR/jq"
for t in gh doppler ssh; do
  printf '#!%s\nset -u\nprintf "%%s\\n" "%s" >> "${SHIM_DIR:-/dev/null}/unexpected"\nprintf "UNEXPECTED CALL to %s (fail-closed stub)\\n" >&2\nexit 97\n' "$BASH_BIN" "$t" "$t" > "$SHIMDIR/$t"
  chmod +x "$SHIMDIR/$t"
done

# The ONE fixture credential. Synthesized, never a real value.
FIXTURE_TOKEN="synthetic-fixture-token-0001"

# run_probe <rowname> <script> [NAME=value ...]  -> RUN_RC, $ROWS/<rowname>/{stdout,stderr,shim/}
# RUN_FLAGS (array) holds extra `bash` flags for this one call (e.g. -x). Every run is under
# `env -i`, so the only environment a probe sees is the one spelled out here.
RUN_RC=0; RUN_ROW=""; RUN_FLAGS=(); RUN_ARGS=(); RUN_EXTRA_PATH=""
run_probe() {
  local name="$1" script="$2"; shift 2
  RUN_ROW="$ROWS/$name"
  assert_fixture_dir "$RUN_ROW"
  mkdir -p "$RUN_ROW/home" "$RUN_ROW/tmp" "$RUN_ROW/shim"
  (
    cd "$RUN_ROW" || exit 99
    env -i PATH="${RUN_EXTRA_PATH:+$RUN_EXTRA_PATH:}$SHIMDIR:$REALBIN" HOME="$RUN_ROW/home" TMPDIR="$RUN_ROW/tmp" \
      SHIM_DIR="$RUN_ROW/shim" SHIM_FIXTURE_TOKEN="$FIXTURE_TOKEN" "$@" \
      "$BASH_BIN" ${RUN_FLAGS[@]+"${RUN_FLAGS[@]}"} "$script" ${RUN_ARGS[@]+"${RUN_ARGS[@]}"} < /dev/null > "$RUN_ROW/stdout" 2> "$RUN_ROW/stderr"
  )
  RUN_RC=$?
}

# --------------------------------------------------------------------------------------
# EVALUATION. Sets EV_FAILED to a space-separated list of failed check NAMES (empty = GREEN),
# so a mutation row can assert WHICH check fired, not merely that something did.
#   calls-below-min      fewer calls to the manifest hosts than min_calls
#   bearer-not-on-stdin  a call to a manifest host whose stdin did not carry the bearer
#   token-in-argv        the token marker appears in ANY recorded argv
#   token-in-jq-argv     the token marker appears in ANY recorded jq argv (the jq shim)
#   injected             the shim recorded an INJECTED stdin line
#   unexpected-host      a call to a host outside the manifest
#   unexpected-tool      a gh/doppler/ssh stub was called
#   unmodelled-flag      the probe used a curl flag the shim does not model
#   token-in-output      the token marker is in the probe's stdout or stderr
#   bash-error           a `<script>: line N:` bash error in stderr
# --------------------------------------------------------------------------------------
EV_FAILED=""; EV_CALLS=0; EV_HOST_CALLS=0
count_calls() { # <rowdir> -> sets EV_CALLS
  local f; EV_CALLS=0
  for f in "$1"/shim/calls/*.argv; do [[ -e "$f" ]] && EV_CALLS=$((EV_CALLS + 1)); done
  return 0
}
evaluate() { # <rowdir> <hosts-regex> <min_calls> <token-or-marker> [scheme, default Bearer]
  local row="$1" hosts="$2" min="$3" tok="$4" scheme="${5:-Bearer}" f c h
  EV_FAILED=""; EV_HOST_CALLS=0; count_calls "$row"
  for f in "$row"/shim/calls/*.argv; do
    [[ -e "$f" ]] || continue
    c="${f%.argv}"; h=""
    [[ -r "$c.host" ]] && h="$(<"$c.host")"
    if [[ "$h" =~ ^(${hosts})$ ]]; then
      EV_HOST_CALLS=$((EV_HOST_CALLS + 1))
      if ! { [[ -r "$c.stdin" ]] && { grep -qxF -- "header = \"Authorization: $scheme $tok\"" "$c.stdin" || grep -qxF -- "Authorization: $scheme $tok" "$c.stdin"; }; }; then
        EV_FAILED+=" bearer-not-on-stdin"
      fi
    else
      EV_FAILED+=" unexpected-host"
    fi
    grep -aqF -- "$tok" "$f" && EV_FAILED+=" token-in-argv"
    [[ -s "$c.injected" ]] && EV_FAILED+=" injected"
  done
  for f in "$row"/shim/jq/*.argv; do
    [[ -e "$f" ]] || continue
    grep -aqF -- "$tok" "$f" && EV_FAILED+=" token-in-jq-argv"
  done
  (( EV_HOST_CALLS < min )) && EV_FAILED+=" calls-below-min"
  [[ -e "$row/shim/unexpected" ]] && EV_FAILED+=" unexpected-tool"
  [[ -e "$row/shim/unmodelled" ]] && EV_FAILED+=" unmodelled-flag"
  if grep -aqF -- "$tok" "$row/stdout" "$row/stderr" 2>/dev/null; then EV_FAILED+=" token-in-output"; fi
  if grep -aqE ': line [0-9]+: ' "$row/stderr" 2>/dev/null; then EV_FAILED+=" bash-error"; fi
  # de-duplicate, keep order
  EV_FAILED="$(printf '%s\n' $EV_FAILED | awk '!s[$0]++' | paste -sd' ' -)"
  return 0
}
has_check() { [[ " $EV_FAILED " == *" $1 "* ]]; }

# A TRANSIENT-style outcome: rc 2, never PASS, a TRANSIENT marker on stderr, no bash error.
transient_outcome() { # <rowdir> <rc>
  local row="$1" rc="$2"
  [[ "$rc" -eq 2 ]] || return 1
  grep -q '^PASS' "$row/stdout" && return 1
  grep -q 'TRANSIENT' "$row/stderr" || return 1
  grep -aqE ': line [0-9]+: ' "$row/stderr" && return 1
  return 0
}

# --------------------------------------------------------------------------------------
# SYNTHETIC PROBES. Modelled on the followthrough probes (xtrace refusal, token guard,
# curl, TRANSIENT/PASS/FAIL contract). Variants are assembled from fragments so each
# mutation differs from the canonical in exactly one place.
# --------------------------------------------------------------------------------------
SYN_HOST='synthetic\.example\.test'
SYN_URL='https://synthetic.example.test/api/0/ok'
synth_head() {
  cat <<'EOF'
#!/usr/bin/env bash
set -uo pipefail
case "$-" in
  *x*)
    if [ -n "${SYNTH_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to run under xtrace with a live credential set (SYNTH_TOKEN).\n' >&2
      exit 78
    fi
    ;;
esac
EOF
}
synth_guard() {
  cat <<'EOF'
_bearer_ok() { local LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
if ! _bearer_ok "${SYNTH_TOKEN:-}"; then echo "TRANSIENT: token unusable" >&2; exit 2; fi
EOF
}
synth_tail() {
  cat <<'EOF'
rc=$?
if [[ "$rc" -ne 0 ]]; then echo "TRANSIENT: curl rc=$rc" >&2; exit "$rc"; fi
HTTP_STATUS=$(printf '%s' "$RESP" | sed -n 's/^HTTP_STATUS://p' | tr -d '[:space:]')
BODY=$(printf '%s' "$RESP" | sed '$d')
if [[ "$HTTP_STATUS" != "200" ]]; then echo "TRANSIENT: API returned $HTTP_STATUS" >&2; exit 2; fi
N=$(printf '%s' "$BODY" | jq -r '.data | length // 0' 2>/dev/null)
if ! [[ "$N" =~ ^[0-9]+$ ]]; then echo "TRANSIENT: unparseable body" >&2; exit 2; fi
if [[ "$N" -eq 0 ]]; then echo "PASS: 0 events"; exit 0; fi
echo "FAIL: $N events"; exit 1
EOF
}
# call fragments (each ends the `RESP=` assignment; synth_tail starts with `rc=$?`)
synth_call() { # <variant>
  case "$1" in
    canonical) cat <<EOF
RESP=\$(curl --disable --noproxy '*' -sS -w '\nHTTP_STATUS:%{http_code}' \\
  --config - -H "Accept: application/json" \\
  "$SYN_URL" \\
  < <(printf 'header = "Authorization: Bearer %s"\n' "\${SYNTH_TOKEN}"))
EOF
    ;;
    argv) cat <<EOF
RESP=\$(curl --disable --noproxy '*' -sS -w '\nHTTP_STATUS:%{http_code}' \\
  -H "Authorization: Bearer \${SYNTH_TOKEN}" -H "Accept: application/json" \\
  "$SYN_URL")
EOF
    ;;
    pipe) cat <<EOF
RESP=\$(printf 'header = "Authorization: Bearer %s"\n' "\${SYNTH_TOKEN}" | curl --disable --noproxy '*' -sS -w '\nHTTP_STATUS:%{http_code}' \\
  --config - -H "Accept: application/json" \\
  "$SYN_URL")
EOF
    ;;
    hdrfile) cat <<EOF
RESP=\$(printf 'Authorization: Bearer %s\n' "\${SYNTH_TOKEN}" | curl --disable --noproxy '*' -sS -w '\nHTTP_STATUS:%{http_code}' \\
  -H @- -H "Accept: application/json" \\
  "$SYN_URL")
EOF
    ;;
    wrapper) cat <<EOF
synth_curl() {
  _bearer_ok "\${SYNTH_TOKEN:-}" || { echo "synth_curl: token unusable" >&2; return 2; }
  curl --disable --noproxy '*' "\$@" --config - \\
    < <(printf 'header = "Authorization: Bearer %s"\n' "\${SYNTH_TOKEN}")
}
RESP=\$(synth_curl -sS -w '\nHTTP_STATUS:%{http_code}' -H "Accept: application/json" "$SYN_URL")
EOF
    ;;
    two-curls-second-argv) cat <<EOF
FIRST=\$(curl --disable --noproxy '*' -sS -o /dev/null -w '%{http_code}' \\
  --config - "$SYN_URL" \\
  < <(printf 'header = "Authorization: Bearer %s"\n' "\${SYNTH_TOKEN}"))
RESP=\$(curl --disable --noproxy '*' -sS -w '\nHTTP_STATUS:%{http_code}' \\
  -H "Authorization: Bearer \${SYNTH_TOKEN}" "$SYN_URL")
EOF
    ;;
    bot) cat <<EOF
RESP=\$(curl --disable --noproxy '*' -sS -w '\nHTTP_STATUS:%{http_code}' \\
  --config - -H "Accept: application/json" \\
  "$SYN_URL" \\
  < <(printf 'header = "Authorization: Bot %s"\n' "\${SYNTH_TOKEN}"))
EOF
    ;;
    *) echo "FATAL: unknown synth variant $1" >&2; exit 2 ;;
  esac
}
make_synth() { # <variant> [noguard] -> path
  local v="$1" guard="${2:-guard}" p="$SYN/synth-$1${2:+-$2}.sh"
  { synth_head; [[ "$guard" == noguard ]] || synth_guard; synth_call "$v"; synth_tail; } > "$p"
  printf '%s\n' "$p"
}

# canned bodies
printf '%s' '{"data":[]}' > "$BODIES/sentry_empty.json"
printf '%s' '{"data":[{"title":"synthetic","timestamp":"2026-10-01T00:00:00"}]}' > "$BODIES/sentry_events.json"
printf '%s' "[{\"dateAdded\":\"$(date -u -d '1 day ago' +%Y-%m-%dT%H:%M:%SZ)\",\"status\":\"ok\"}]" > "$BODIES/checkins.json"
printf '%s' '[{"relname":"user_concurrency_slots","autovacuum_count":142,"stats_reset":null},{"relname":"mint_rate_window","autovacuum_count":50,"stats_reset":null},{"relname":"runtime_mint_intent","autovacuum_count":49,"stats_reset":null}]' > "$BODIES/autovac.json"
printf '%s' '[{"relname":"user_concurrency_slots","n_tup_upd":7635,"n_tup_ins":700,"stats_reset":null}]' > "$BODIES/slots.json"
printf '%s' '{"data":[{"attributes":{"name":"soleur-web-zot-consumer-web-1","status":"up"}},{"attributes":{"name":"soleur-web-nic-guard-web-1","status":"up"}},{"attributes":{"name":"soleur-git-data-prd","status":"up"}},{"attributes":{"name":"soleur-web-zot-consumer-web-2","status":"up"}},{"attributes":{"name":"soleur-web-nic-guard-web-2","status":"up"}}]}' > "$BODIES/bs_up.json"

# =====================================================================================
# STRUCTURAL PREAMBLE (#13099): the split-driver invariant. The fragments under
# tests/scripts/argv-bearer-sweep/ are SOURCED by this driver and share this process's
# counters, scratch root, shim and helpers; they are NOT independently runnable. The
# population is DERIVED (every entry of the directory, any suffix, tracked or not, united
# with git ls-files), never counted by hand: the canonical physical block below must be
# exactly one `source <path>` line per entry, contiguous and in order, every entry a regular
# file that parses, or the suite reds before any fragment runs. The exact
# `section_rows` counts and the pass+fail/CASES conservation then say that every row ran and that the
# counters agree; a plain `exit 0` inside a fragment is caught by the EXIT trap (no verdict, no rc 0).
# NOT covered, stated so nobody assumes it: a balanced swap in one section (a row removed and another added),
# a fragment put back to an older version together with its count, a fragment replaced by a new one in the same PR,
# a new row called in a pipe or a subshell (its count and its failure stay there; the count of the section does not move),
# a fragment that redefines a helper, assigns a counter or sets VERDICT_REACHED, a `source`
# spelled another way outside the block (`.`, `./`), and a block moved into shell control flow
# or a heredoc with the count padded back; a fragment that replaces the EXIT trap and then exits, that
# `exec`s or that sets noexec; an early exit in the driver above this block, which still runs under the
# cleanup-only trap. The check is embedded here rather than registered as a
# separate suite so the manifest check cannot drift from the only supported entry point.
# =====================================================================================
VERDICT_REACHED=0
_sweep_exit() { # <rc>: the EXIT trap. A run that never reached the verdict may not exit 0.
  local rc="$1"
  if [[ "$rc" -eq 0 && "${VERDICT_REACHED:-0}" -ne 1 ]]; then
    rc=2
    printf 'FATAL: the sweep ended before its verdict (an early exit 0, or a signal)\n' >&2
  fi
  [[ -z "${TMPD:-}" ]] || rm -rf "$TMPD"
  exit "$rc"
}
trap '_sweep_exit "$?"' EXIT
_structure_lists() { # <entries> <`N:source path` lines>: prints why the block is not exactly the entries, or nothing
  local want have first last n
  n="$(grep -c . <<<"$1" || true)"
  want="$(sed 's/^/source /' <<<"$1")"
  have="$(cut -d: -f2- <<<"$2")"
  if [[ "$n" -eq 0 ]]; then echo "the fragment population is empty"; return; fi
  if [[ "$have" != "$want" ]]; then echo "the source block is not the directory listing: $(diff <(printf '%s\n' "$want") <(printf '%s\n' "$have") | grep '^[<>]' | head -n 3 | tr '\n' ' ' || true)"; return; fi
  first="$(head -n 1 <<<"$2" | cut -d: -f1)"; last="$(tail -n 1 <<<"$2" | cut -d: -f1)"
  if [[ "$((last - first + 1))" -ne "$n" ]]; then echo "the source block is not contiguous (lines $first to $last for $n fragments)"; fi
}
_structure_entry() { # <path>: prints why the entry cannot be a fragment, or nothing
  if [[ -L "$1" || ! -f "$1" ]]; then echo "$1 is not a regular file"
  elif ! bash -n "$1" 2>/dev/null; then echo "$1 does not parse"; fi
}
# Controls, reported with printf + exit, never through `row`: each check must refuse its doctored input and accept the good one.
_sc_bad=""
_sc() { # <want: refuse|accept> <name> <output>
  if [[ "$1" == refuse && -z "$3" ]] || [[ "$1" == accept && -n "$3" ]]; then _sc_bad+=" $2"; fi
}
_sc_two=$'a.sh\nb.sh'
_sc accept good "$(_structure_lists "$_sc_two" $'7:source a.sh\n8:source b.sh')"
_sc refuse empty "$(_structure_lists '' '')"
_sc refuse unsourced "$(_structure_lists "$_sc_two" '7:source a.sh')"
_sc refuse extra "$(_structure_lists a.sh $'7:source a.sh\n8:source b.sh')"
_sc refuse order "$(_structure_lists "$_sc_two" $'7:source b.sh\n8:source a.sh')"
_sc refuse twice "$(_structure_lists a.sh $'7:source a.sh\n8:source a.sh')"
_sc refuse gap "$(_structure_lists "$_sc_two" $'7:source a.sh\n9:source b.sh')"
_sc refuse trailing "$(_structure_lists "$_sc_two" $'7:source a.sh || true\n8:source b.sh')"
mkdir -p "$TMPD/structure/dir.sh"
printf 'echo hi\n' > "$TMPD/structure/good.sh"
printf 'echo hi\nif then\n' > "$TMPD/structure/tail.sh"
ln -s good.sh "$TMPD/structure/link.sh"
_sc accept regular "$(_structure_entry "$TMPD/structure/good.sh")"
for _sc_f in tail link dir absent; do _sc refuse "$_sc_f" "$(_structure_entry "$TMPD/structure/$_sc_f.sh")"; done
for _sc_f in '0 0 2' '0 1 0' '3 0 3' '3 1 3'; do
  read -r _sc_rc _sc_v _sc_want <<<"$_sc_f"
  _sc_got=0
  ( TMPD="$TMPD/structure/dir.sh"; VERDICT_REACHED="$_sc_v"; trap '_sweep_exit "$?"' EXIT; exit "$_sc_rc" ) 2>/dev/null || _sc_got=$?
  if [[ "$_sc_got" -ne "$_sc_want" ]]; then _sc_bad+=" exit-$_sc_rc-verdict-$_sc_v=$_sc_got"; fi
done
if [[ -n "$_sc_bad" ]]; then
  printf 'FATAL: a structural check misread its control:%s\n' "$_sc_bad" >&2
  exit 2
fi
_structure_dir=tests/scripts/argv-bearer-sweep
_structure_entries="$({ git ls-files "$_structure_dir/"; find "$_structure_dir" -mindepth 1; } | LC_ALL=C sort -u)"
_structural_mismatch="$(_structure_lists "$_structure_entries" "$(grep -nE "^source $_structure_dir/" "$REPO_ROOT/tests/scripts/test-argv-bearer-sweep.sh" || true)")"
while IFS= read -r _sc_f; do
  _sc_got="$(_structure_entry "$_sc_f")"
  _structural_mismatch+="${_sc_got:+$_sc_got; }"
done <<<"$_structure_entries"
if [[ -n "$_structural_mismatch" ]]; then
  row "structure: the driver physically contains exactly the fragment directory, once each, contiguously and in canonical order" fail "$_structural_mismatch"
  printf 'FATAL: structural fragment mismatch: %s\n' "$_structural_mismatch" >&2
  exit 2
fi
row "structure: the driver physically contains exactly the fragment directory, once each, contiguously and in canonical order" ok
unset _structure_dir _structure_entries _structural_mismatch _sc_bad _sc_two _sc_f _sc_rc _sc_v _sc_want _sc_got

# EXACT ROW COUNTS, ONE LINE PER SECTION. The driver closes its own rows here, before the source block, and each fragment ends
# with its own `section_rows <file name without .sh> <rows>`, so two PRs that add rows to different sections change different
# lines. A PR that adds or removes a row sets the count of that section to the measured one and names its issue on that line.
# On a merge conflict in a fragment keep the rows of both sides, run the sweep and take the count it prints; never take one
# side's whole file. The change log of the single total this replaced (730 to 834) is in git: the comments above
# `EXPECTED_TESTS=834` in this file at 5d1979f7b8.
SECTION_NAMES=$'\n'; SECTION_MARK=0; SECTION_BAD=""
section_rows() { # <section> <rows>: the exact number of rows run since the previous call
  local ran=$((pass + fail - SECTION_MARK))
  SECTION_MARK=$((pass + fail)); SECTION_NAMES+="$1"$'\n'
  [[ "$ran" -eq "$2" ]] || SECTION_BAD+="  $1: $ran rows ran, its section_rows line says $2"$'\n'
}
sections_missing() { # <names that ran, each on its own line, newline first> <name>...: prints the names that did not run
  local ran="$1" name; shift
  for name in "$@"; do [[ "$ran" == *$'\n'"$name"$'\n'* ]] || printf '%s\n' "$name"; done
}
# Controls, in a subshell because they move the counters, and reported with printf + exit: a wrong count and a missing name must
# be seen, and a right count and a complete list must not.
if ! ( pass=2; fail=1
       section_rows good 3; [[ -z "$SECTION_BAD" && -z "$(sections_missing "$SECTION_NAMES" good)" ]] || exit 1
       pass=4; section_rows short 3; [[ "$SECTION_BAD" == "  short: 2 rows ran, its section_rows line says 3"$'\n' ]] || exit 1
       pass=6; SECTION_BAD=""; section_rows long 1; [[ -n "$SECTION_BAD" ]] || exit 1
       [[ "$(sections_missing "$SECTION_NAMES" good gone short)" == gone ]] ); then
  printf '[FAIL] harness: section_rows or sections_missing misread its control\n' >&2
  exit 1
fi
section_rows driver 9  # last changed at #13099

source tests/scripts/argv-bearer-sweep/01-controls-stages-2-4-s2a-backup.sh
source tests/scripts/argv-bearer-sweep/02-s2a-hmac.sh
source tests/scripts/argv-bearer-sweep/03-s2b-s2c.sh
source tests/scripts/argv-bearer-sweep/04-s3-workflow.sh
source tests/scripts/argv-bearer-sweep/05-s4-through-guard2-row12.sh
source tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh
source tests/scripts/argv-bearer-sweep/07-s5-apply-registry.sh
source tests/scripts/argv-bearer-sweep/08-s6-heartbeat.sh
source tests/scripts/argv-bearer-sweep/09-s7-markdown.sh
source tests/scripts/argv-bearer-sweep/10-s8-s9.sh

# =====================================================================================
# VERDICT. The section checks and the conservation check are reported with printf + exit 1, never
# through the helpers they guard.
# =====================================================================================
# Conservation: `row` counts at the call site, `_report` counts the verdict. If they diverge the
# helper stopped counting (or a row bypassed it). A function over its three counters so a control can
# drive it with a doctored set: a check that can be disabled while the suite stays green is no check.
check_conservation() { # <pass> <fail> <cases>: rc 1 (and a message) when pass+fail != cases
  if [[ "$(($1 + $2))" -ne "$3" ]]; then
    printf '[FAIL] harness: pass+fail=%s but %s rows were dispatched -- the reporting helper stopped counting\n' "$(($1 + $2))" "$3" >&2
    return 1
  fi
  return 0
}
# The control runs in a subshell (stderr discarded) with counters that do NOT reconcile, and with a set that
# does; reported with printf + exit, never through `row`/`_report` (the helpers under test).
cc_bad=0; cc_good=0
( check_conservation 3 0 4 ) > /dev/null 2>&1 && cc_bad=1
( check_conservation 3 1 4 ) > /dev/null 2>&1 && cc_good=1
if [[ "$cc_bad" -ne 0 || "$cc_good" -ne 1 ]]; then
  printf '[FAIL] harness: the conservation check accepted a doctored counter (accepted-mismatch=%s accepted-match=%s)\n' "$cc_bad" "$cc_good" >&2
  exit 1
fi
echo "=== $pass passed, $fail failed ==="
check_conservation "$pass" "$fail" "$CASES" || exit 1

# Every mismatch is collected, then printed once: a run takes minutes, so one mismatch must not hide the next. A fragment whose
# `section_rows` line did not run is named from the directory listing. The number of sections is a literal, because a fragment
# deleted together with its `source` line leaves no other trace.
EXPECTED_SECTIONS=11
_sections=(driver)
for _sc_f in "$REPO_ROOT"/tests/scripts/argv-bearer-sweep/*; do _sc_f="${_sc_f##*/}"; _sections+=("${_sc_f%.sh}"); done
while IFS= read -r _sc_f; do
  [[ -z "$_sc_f" ]] || SECTION_BAD+="  $_sc_f: no section_rows line ran under this name (the line is gone or carries another name, or the fragment returned before it)"$'\n'
done < <(sections_missing "$SECTION_NAMES" "${_sections[@]}")
_sections_ran="$(grep -c . <<<"$SECTION_NAMES" || true)"
[[ "$_sections_ran" -eq "$EXPECTED_SECTIONS" ]] \
  || SECTION_BAD+="  $_sections_ran section_rows lines ran, EXPECTED_SECTIONS is $EXPECTED_SECTIONS (one for the driver and one per fragment; change it only when a fragment was added or removed on purpose)"$'\n'
[[ $((pass + fail)) -eq "$SECTION_MARK" ]] \
  || SECTION_BAD+="  $((pass + fail - SECTION_MARK)) rows ran after the last section_rows line"$'\n'
if [[ -n "$SECTION_BAD" ]]; then
  printf 'SECTION ROWS: the rows that ran are not the rows the section_rows lines state:\n%s' "$SECTION_BAD" >&2
  printf 'Fewer rows than stated, and you removed none: rows were skipped, find out why. Rows added or removed on purpose: set that number on the section_rows line at the end of tests/scripts/argv-bearer-sweep/<name>.sh (for "driver": in tests/scripts/test-argv-bearer-sweep.sh) and name the issue there.\n' >&2
  exit 1
fi

if [[ "$(trap -p EXIT)" != *_sweep_exit* ]]; then
  printf '[FAIL] harness: the EXIT trap was replaced during the run\n' >&2
  exit 1
fi
VERDICT_REACHED=1
[[ "$fail" -eq 0 ]]
