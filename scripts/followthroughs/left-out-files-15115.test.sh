#!/usr/bin/env bash
# Harness for left-out-files-15115.sh. Exit 0 closes the tracker, and only the notice to the user may do that: every row must
# end in 2, 3, 5 or 78. curl is a stub on PATH that checks its arguments; the answers are synthesized.
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$HERE/left-out-files-15115.sh"
fails=0 checks=0
pass() { printf '  PASS: %s\n' "$1"; checks=$((checks + 1)); }
fail() { printf '  FAIL: %s\n' "$1" >&2; fails=$((fails + 1)); checks=$((checks + 1)); }
pass "self-test" >/dev/null; fail "self-test" 2>/dev/null
if [[ "$checks" -ne 2 || "$fails" -ne 1 ]]; then echo "[FATAL] instrument self-test failed" >&2; exit 2; fi
fails=0 checks=0

[[ -x "$SUT" ]] || { echo "FATAL: probe not executable at $SUT" >&2; exit 1; }
WORK="$(mktemp -d)" || { echo "FATAL: mktemp failed" >&2; exit 1; }
trap 'rm -rf "$WORK" 2>/dev/null' EXIT
mkdir "$WORK/bin"

cat > "$WORK/bin/curl" <<'STUB'
#!/usr/bin/env bash
config="$(cat)"   # drained first, so that the writer never gets EPIPE
[[ "$config" == 'header = "Authorization: Bearer synthetic-token"' ]] || exit 64
[[ "$*" != *synthetic-token* ]] || exit 64
url="${!#}"
for want in "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/?dataset=errors&" "&start=${STUB_START}&end=20" "project%3Aweb-platform%20environment%3Aproduction" "&field=count()"; do
  [[ "$url" == *"$want"* ]] || exit 64
done
case "$url" in
  *op%3Akb-sync.other-repository-left-out*"&field=tags%5Bop%5D&"*) [[ "$url" == *feature%3Asession-sync* ]] || exit 64; name=left ;;
  *op%3Aforwarded*"&field=tags%5Bhost%5D&"*) name=forwarded ;;
  *reason%3A%5Bcopy_behind%2Ccopy_diverged%2Ccopy_update_failed%5D*"&field=tags%5Breason%5D&"*) name=stopped ;;
  *"&field=environment&"*) name=any ;;
  *) exit 64 ;;
esac
[[ "${STUB_FAIL:-}" != "$name" ]] || exit 28
cat "$STUB_DIR/$name"
[[ "${STUB_500:-}" != "$name" ]] && printf '\nHTTP_STATUS:200' || printf '\nHTTP_STATUS:500'
STUB
chmod +x "$WORK/bin/curl"

answer() { printf '%s' "$2" > "$WORK/$1"; }
clean() {
  answer left '{"data":[]}'
  answer any '{"data":[{"environment":"production","count()":41}]}'
  answer forwarded '{"data":[{"tags[host]":"web-1","count()":3},{"tags[host]":"web-2","count()":2}]}'
  answer stopped '{"data":[{"tags[reason]":"copy_behind","count()":1}]}'
}
WARNED='{"data":[{"tags[op]":"kb-sync.other-repository-left-out","count()":2}]}'

# run <want rc> <want text> <description> <days since the start> [env assignments...]
run() {
  local want_rc="$1" want="$2" desc="$3" start rc=0; shift 3
  start=$(($(date -u +%s) - $1 * 86400 - 60)); shift
  OUT="$(env PATH="$WORK/bin:$PATH" STUB_DIR="$WORK" STUB_START="$(date -u -d "@$start" '+%Y-%m-%dT%H:%M:%SZ')" \
    SENTRY_ACTIONS_RO_TOKEN=synthetic-token FT_LEFT_OUT_START_EPOCH="$start" "$@" bash "$SUT" 2>&1)" || rc=$?
  if [[ "$rc" -eq "$want_rc" && "$OUT" == *"$want"* && "$OUT" != *synthetic-token* ]]; then
    pass "$desc (exit=$rc)"
  else
    fail "$desc -- rc=$rc want=$want_rc '$want' :: ${OUT:0:300}"
  fi
}

clean; run 5 "the notice of #15115 was due by 2027-01-15" "14 days without a warning: the notice is due" 14
clean; answer any '{"data":[]}'; run 5 "the notice of #15115 was due" "the notice is due, whatever the control says" 14
clean; run 2 "NOT YET" "13 days without a warning" 13
clean; run 2 "per host: web-1 3, web-2 2; not brought up, per reason: copy_behind 1" "the counts for #15006" 1
clean; answer forwarded '{"data":[]}'; answer stopped '{"data":[]}'; run 2 "per host: none; not brought up, per reason: none" "no count is said as none" 1
clean; answer left "$WARNED"; run 5 "ACTION REQUIRED: 2 warning(s)" "a warning on the first day" 1
clean; answer left "$WARNED"; run 5 "ACTION REQUIRED: 2 warning(s)" "a warning comes before the reminder" 45
clean; answer left "$WARNED"; answer any '{"data":[]}'; run 5 "ACTION REQUIRED" "a warning counts whatever the control says" 30
clean; answer any '{"data":[]}'; run 3 "CANNOT ESTABLISH: Sentry has no event" "no event of the app at all" 13
for name in left any forwarded stopped; do
  clean; run 3 "CANNOT ESTABLISH: the Sentry query" "the query for '$name' times out" 30 STUB_FAIL="$name"
  clean; run 3 "CANNOT ESTABLISH: the Sentry query" "the query for '$name' answers 500" 30 STUB_500="$name"
  clean; answer "$name" '{"detail":"no"}'; run 3 "CANNOT ESTABLISH: the Sentry query" "the query for '$name' has no data" 30
done
clean; answer left '{"data":[{"tags[op]":"x","count()":"2"}]}'; run 3 "CANNOT ESTABLISH" "a count that is no number" 30
clean; answer left '{"data":[{"tags[op]":"x"}]}'; run 3 "CANNOT ESTABLISH" "a row without a count" 30
clean; answer forwarded '{"data":[{"tags[host]":"a @b\n<!-- x","count()":1}]}'; run 2 "per host: a??b???--?x 1" "a value is cut down to plain characters" 1
clean; run 3 "CANNOT ESTABLISH: SENTRY_ACTIONS_RO_TOKEN" "no token" 30 SENTRY_ACTIONS_RO_TOKEN=
clean; run 3 "CANNOT ESTABLISH: SENTRY_ACTIONS_RO_TOKEN" "a token with a quote" 30 'SENTRY_ACTIONS_RO_TOKEN=a"b'
clean; run 3 "in the future" "a start in the future" -2
clean; run 3 "is not in the checkout" "a start that is no number" 30 FT_LEFT_OUT_START_EPOCH=soon
rc=0; OUT="$(SENTRY_ACTIONS_RO_TOKEN=synthetic-token bash -x "$SUT" 2>&1)" || rc=$?
if [[ "$rc" -eq 78 && "$OUT" != *synthetic-token* ]]; then pass "xtrace is refused (exit=78)"; else fail "xtrace -- rc=$rc"; fi

# Without the override, the start is the commit that added the file: a later commit does not move it.
REPO="$WORK/repo"
g() { env -i PATH="$PATH" HOME="$WORK" GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=a GIT_AUTHOR_EMAIL=a@example.invalid GIT_COMMITTER_NAME=a GIT_COMMITTER_EMAIL=a@example.invalid \
  GIT_COMMITTER_DATE="${AT:-}" git -C "$REPO" "$@"; }
mkdir "$REPO"; g init -q; cp "$SUT" "$REPO/check.sh"; g add check.sh
AT="2026-11-01T00:00:00Z" g commit -qm add; echo '# later' >> "$REPO/check.sh"; AT="2026-12-01T00:00:00Z" g commit -qam later
clean; rc=0
OUT="$(env PATH="$WORK/bin:$PATH" STUB_DIR="$WORK" STUB_START="2026-11-01T00:00:00Z" SENTRY_ACTIONS_RO_TOKEN=synthetic-token bash "$REPO/check.sh" 2>&1)" || rc=$?
if [[ "$rc" -eq 5 && "$OUT" == since=2026-11-01T00:00:00Z* ]]; then pass "the start is the commit that added the file"; else fail "the start -- rc=$rc :: ${OUT:0:300}"; fi

# The names it asks for are the ones the server sends.
WEB="$HERE/../../apps/web-platform/server"
if [[ -d "$WEB" ]]; then
  for want in 'op: "kb-sync.other-repository-left-out"|session-sync.ts' 'feature: "store-catch-up"|git-data-availability.ts' 'op: "forwarded"|git-data-availability.ts'; do
    if grep -qF "${want%|*}" "$WEB/${want#*|}"; then pass "the server sends ${want%|*}"; else fail "the server no longer sends ${want%|*}"; fi
  done
fi

echo "checks=$checks fails=$fails"
if [[ "$checks" -lt 33 ]]; then
  printf 'FATAL: only %s checks ran\n' "$checks" >&2
  exit 1
fi
[[ "$fails" -eq 0 ]]
