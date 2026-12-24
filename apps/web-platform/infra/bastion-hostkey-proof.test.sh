#!/usr/bin/env bash
# bastion-hostkey-proof.sh — Guard 1 (host-key proof) and the ssh.service start gate (#12867, PR B).
#
# Drives the REAL script under dash (/bin/sh on Ubuntu 24.04) with throwaway keys minted per run
# (ADR-322) and argv-checking stubs for nft and sshd. No docker, no root, no network.
#
#   PROOF  the function is lifted from the script by its exact column-0 header (the G6 awk from
#          git-data-runcmd-rehearsal.test.sh) and run against the G6 matrix: one key ok, reordered
#          dump ok, two/zero keys hostkey_count, wrong key / unreadable pin / empty-vs-empty
#          hostkey_mismatch, ssh-keygen absent ssh_keygen_absent. Row 5 removes the
#          `[ -z "$_hk_want" ] ||` arm from a copy (cmp proves it landed); row 6 neuters the body.
#   WRAP   bastion_proof: sshd -T failure is sshd_t_failed (rc 2); an unreadable pin file is
#          hostkey_mismatch; a pin with trailing blank lines is ok.
#   GATE   bastion_gate refusal words in order (not_armed, chain_absent, gate_env_invalid,
#          chain_not_closed, the proof word), each written to the verdict file;
#          success removes a stale verdict. The good-path chain is a committed `nft list` capture
#          (fixtures/bastion-hostkey-proof/nft-input-chain.txt, nftables 1.0.9 on ubuntu:24.04).
#          Must-FAIL non-canonical inputs: `policy drop` only in a rule comment (one line, or a
#          multi-line comment carrying the header line), an extra accept row (a runcmd append), a
#          printed source the expected address is a prefix of, an env value carrying shell syntax.
#   DISPATCH sourcing with `lib` only defines the functions; with no argument (run, sourced, or a
#          renamed copy) or an unknown mode it exits 64 (an ExecStartPre that lost its mode fails closed); the real
#          `gate` and `proof` arms, on a copy whose fixed paths point at the stubs, pass the
#          gate's rc and verdict through and read the pin; PATH is fixed at the top of the script.
#
# ANTI-VACUITY: instrument self-test; `cases` moves at the call site; floor and conservation are
# reported by printf + exit, never through fail() (ADR-193).
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="${BASTION_PROOF_SUT:-$DIR/bastion-hostkey-proof.sh}"
FIX="$DIR/fixtures/bastion-hostkey-proof/nft-input-chain.txt"

passes=0
fails=0
cases=0
pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '[FAIL] %s\n' "$1"; if [ -n "${2:-}" ]; then printf '       %s\n' "$2"; fi; }

# Instrument self-test: both helpers must move their counters, or nothing below means anything.
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [ "$passes" -ne 1 ] || [ "$fails" -ne 1 ]; then
  printf 'INSTRUMENT BROKEN: pass/fail helpers did not move their counters (passes=%s fails=%s)\n' "$passes" "$fails"
  exit 2
fi
passes=0
fails=0

expect() {  # <name> <want> <got>
  cases=$((cases + 1))
  if [ "$3" = "$2" ]; then pass "$1"; else fail "$1" "want [$2], got [$3]"; fi
}
# The verdict-owning helper is an instrument too: a mismatch must fail and a match must pass.
expect "instrument self-test (expect mismatch)" a b >/dev/null
expect "instrument self-test (expect match)" a a >/dev/null
if [ "$passes" -ne 1 ] || [ "$fails" -ne 1 ] || [ "$cases" -ne 2 ]; then
  printf 'INSTRUMENT BROKEN: expect() did not judge (passes=%s fails=%s cases=%s)\n' "$passes" "$fails" "$cases"
  exit 2
fi
passes=0
fails=0
cases=0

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

for _bin in dash ssh-keygen; do
  if ! command -v "$_bin" >/dev/null 2>&1; then
    printf 'FATAL: %s is required (every row would be vacuous without it)\n' "$_bin"; exit 2
  fi
done
DASH="$(command -v dash)"

W="$(mktemp -d)"
assert_fixture_dir "$W"
trap 'rm -rf "$W"' EXIT

# ── extraction guard ──────────────────────────────────────────────────────────────────────
FN="$W/proof-fn.sh"
awk '/^bastion_hostkey_proof\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$SUT" > "$FN" 2>/dev/null || true
cases=$((cases + 1))
if [ -s "$FN" ] && grep -q 'hostkey_mismatch' "$FN" && [ "$(tail -1 "$FN")" = "}" ]; then
  pass "extraction: bastion_hostkey_proof lifted from the script at column 0"
else
  fail "extraction: could not lift bastion_hostkey_proof from $SUT" \
       "every PROOF row would be vacuous; the script is absent, the function was renamed, or lost its closing brace at column 0"
  printf '\n%s passed, %s failed (%s assertions) — extraction failed, stopping\n' "$passes" "$fails" "$cases"
  exit 1
fi
cases=$((cases + 1))
if [ -s "$FIX" ] && grep -qxF $'\t\ttype filter hook input priority filter; policy drop;' "$FIX" \
   && grep -qxF $'\t\tip saddr 10.0.1.12 ip daddr 10.0.1.70 tcp dport 22 accept comment "soleur-egress: ssh.service"' "$FIX"; then
  pass "fixture: the committed nft capture holds the base-chain header and the connector row"
else
  fail "fixture: $FIX is missing or lacks the captured header/connector lines" "every GATE good-path row would test an invented chain"
fi

ssh-keygen -q -t ed25519 -N "" -C "" -f "$W/a"
ssh-keygen -q -t ed25519 -N "" -C "" -f "$W/b"

# ── PROOF (Guard 1 rows 1-6) ──────────────────────────────────────────────────────────────
cat > "$W/proof-run.sh" <<'RUN'
. "$1"
_out=$(bastion_hostkey_proof "$(cat "$2")" "$(cat "$3")"); _rc=$?
printf '%s %s\n' "$_rc" "$_out"
RUN
proof_case() {  # <name> <want> <dump-printf> <pubfile> [fn]
  printf '%b' "$3" > "$W/dump"
  expect "PROOF $1" "$2" "$("$DASH" "$W/proof-run.sh" "${5:-$FN}" "$W/dump" "$4" 2>&1 | tail -1)"
}
proof_case "must-PASS: one hostkey, matching fingerprint" "0 ok" "port 22\nhostkey $W/a\npasswordauthentication no\n" "$W/a.pub"
proof_case "must-PASS: sshd -T lines reordered" "0 ok" "hostkey $W/a\npermitrootlogin no\nport 22\n" "$W/a.pub"
proof_case "row 1: two hostkey lines" "1 hostkey_count" "hostkey $W/a\nhostkey $W/b\n" "$W/a.pub"
proof_case "row 2: zero hostkey lines" "1 hostkey_count" "port 22\n" "$W/a.pub"
proof_case "row 3: pin is another key" "1 hostkey_mismatch" "hostkey $W/a\n" "$W/b.pub"
proof_case "row 3b: unparsable pin (/dev/null)" "1 hostkey_mismatch" "hostkey $W/a\n" "/dev/null"
proof_case "row 4: missing hostkey path + empty pin" "1 hostkey_mismatch" "hostkey $W/nonexistent\n" "/dev/null"

# row 5: the empty-pin arm is load-bearing — removed from a copy, row 4's input reads ok.
# shellcheck disable=SC2016  # literal $ is the point
sed 's/\[ -z "\$_hk_want" \] || //' "$FN" > "$W/no-empty-want.sh"
printf 'hostkey %s\n' "$W/nonexistent" > "$W/dump"
_m5="$("$DASH" "$W/proof-run.sh" "$W/no-empty-want.sh" "$W/dump" /dev/null 2>&1 | tail -1)"
cases=$((cases + 1))
if ! cmp -s "$FN" "$W/no-empty-want.sh" && [ "$_m5" = "0 ok" ]; then
  pass "PROOF row 5: removing the empty-pin arm turns row 4's input into ok (arm is load-bearing)"
else
  fail "PROOF row 5: the arm mutation did not flip row 4" "got [$_m5]; mutation landed: $(cmp -s "$FN" "$W/no-empty-want.sh" && echo no || echo yes)"
fi

# ssh-keygen absent is could-not-measure (rc 2). PATH holds only what the function and runner need.
mkdir -p "$W/nokg"
for _b in grep cut cat tail; do ln -sf "$(command -v "$_b")" "$W/nokg/$_b"; done
printf 'hostkey %s\n' "$W/a" > "$W/dump"
expect "PROOF: ssh-keygen absent" "2 ssh_keygen_absent" \
  "$(PATH="$W/nokg" "$DASH" "$W/proof-run.sh" "$FN" "$W/dump" "$W/a.pub" 2>&1 | tail -1)"

# row 6: the rows DISCRIMINATE — with the body replaced by `return 0`, rows 1 and 3 pass through.
printf 'bastion_hostkey_proof() {\n  return 0\n}\n' > "$W/neutered.sh"
printf 'hostkey %s\nhostkey %s\n' "$W/a" "$W/b" > "$W/dump"
_n1="$("$DASH" "$W/proof-run.sh" "$W/neutered.sh" "$W/dump" "$W/a.pub" 2>&1 | tail -1)"
printf 'hostkey %s\n' "$W/a" > "$W/dump"
_n3="$("$DASH" "$W/proof-run.sh" "$W/neutered.sh" "$W/dump" "$W/b.pub" 2>&1 | tail -1)"
cases=$((cases + 1))
if [ "${_n1%% *}" = 0 ] && [ "${_n3%% *}" = 0 ]; then
  pass "PROOF row 6: a neutered proof lets rows 1 and 3 through (the harness drives the real function)"
else
  fail "PROOF row 6: the neutered proof did not pass rows 1 and 3" "got [$_n1] [$_n3]"
fi

# ── stubs (argv-checked: an unexpected argv exits 64 and names itself on stderr) ─────────────
cat > "$W/stub-nft" <<'STUB'
#!/bin/sh
[ "$*" = "list chain inet soleur_bastion input" ] || { echo "stub-nft: unexpected argv [$*]" >&2; exit 64; }
[ -n "${STUB_NFT_OUT-}" ] && cat "$STUB_NFT_OUT"
exit "${STUB_NFT_RC:-0}"
STUB
cat > "$W/stub-sshd" <<'STUB'
#!/bin/sh
[ "$*" = "-T" ] || { echo "stub-sshd: unexpected argv [$*]" >&2; exit 64; }
cat "$STUB_SSHD_DUMP"
exit "${STUB_SSHD_RC:-0}"
STUB
chmod +x "$W/stub-nft" "$W/stub-sshd"

# Runners load the whole script inside a function called with NO arguments, so the dispatch sees
# an empty $1 (dash's `.` uses the function's positional parameters).
cat > "$W/wrap-run.sh" <<'RUN'
_sut=$1; shift
_load() { . "$_sut"; }
_load lib
_out=$(bastion_proof "$@"); _rc=$?
printf '%s %s\n' "$_rc" "$_out"
RUN
cat > "$W/gate-run.sh" <<'RUN'
_sut=$1; shift
_load() { . "$_sut"; }
_load lib
bastion_gate "$@"; _rc=$?
printf '%s\n' "$_rc"
RUN

# ── KEX (Guard 2: bastion_kex_proof) ─────────────────────────────────────────────────────
KEX_FN="$W/kex-fn.sh"
awk '/^bastion_kex_proof\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$SUT" > "$KEX_FN" 2>/dev/null || true
cases=$((cases + 1))
if [ -s "$KEX_FN" ] && grep -q 'kex_not_pq' "$KEX_FN" && [ "$(tail -1 "$KEX_FN")" = "}" ]; then
  pass "extraction: bastion_kex_proof lifted from the script at column 0"
else
  fail "extraction: could not lift bastion_kex_proof from $SUT" \
       "bastion_kex_proof is absent, renamed, or lost its closing brace at column 0"
fi

cat > "$W/kex-run.sh" <<'RUN'
. "$1"
_out=$(bastion_kex_proof "$(cat "$2")"); _rc=$?
printf '%s %s\n' "$_rc" "$_out"
RUN
kex_case() {  # <name> <want> <dump-printf>
  printf '%b' "$3" > "$W/kex-dump"
  expect "KEX $1" "$2" "$("$DASH" "$W/kex-run.sh" "$KEX_FN" "$W/kex-dump" 2>&1 | tail -1)"
}
kex_case "must-PASS: mlkem768x25519-sha256 first with sntrup761 and classical fallback" "0 ok" \
  "port 22\nkexalgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256\n"
kex_case "must-PASS: non-canonical mixed-case mlkem768x25519-sha256" "0 ok" \
  "KexAlgorithms MLKEM768x25519-SHA256\n"
kex_case "must-PASS: leading spaces, tabs, and CRLF with mlkem768x25519-sha256" "0 ok" \
  "  KexAlgorithms\t\tMLKEM768X25519-SHA256,curve25519-sha256\r\n"
kex_case "must-PASS: single mlkem768x25519-sha256 token" "0 ok" \
  "kexalgorithms mlkem768x25519-sha256\n"
kex_case "row 1a: missing kexalgorithms line" "1 kex_not_pq" \
  "port 22\nhostkey $W/a\n"
kex_case "row 1b: classical-first curve25519-sha256" "1 kex_not_pq" \
  "kexalgorithms curve25519-sha256,mlkem768x25519-sha256\n"
kex_case "row 1c: Wave-1 regression sntrup761x25519-sha512@openssh.com first" "1 kex_not_pq" \
  "kexalgorithms sntrup761x25519-sha512@openssh.com,mlkem768x25519-sha256,curve25519-sha256\n"
kex_case "row 1d: bare sntrup761x25519-sha512 first" "1 kex_not_pq" \
  "kexalgorithms sntrup761x25519-sha512,curve25519-sha256\n"
kex_case "row 2a: duplicate kexalgorithms (compliant first, classical second)" "1 kex_not_pq" \
  "kexalgorithms mlkem768x25519-sha256\nkexalgorithms curve25519-sha256\n"
kex_case "row 2b: duplicate kexalgorithms (both compliant)" "1 kex_not_pq" \
  "kexalgorithms mlkem768x25519-sha256\nkexalgorithms mlkem768x25519-sha256,curve25519-sha256\n"
kex_case "row 3a: prefix-spoofed token" "1 kex_not_pq" \
  "kexalgorithms mlkem768x25519-sha256-fake,curve25519-sha256\n"
kex_case "row 3b: trailing garbage (NF != 2)" "1 kex_not_pq" \
  "kexalgorithms mlkem768x25519-sha256 extra\n"
kex_case "row 3c: empty kexalgorithms value (NF == 1)" "1 kex_not_pq" \
  "kexalgorithms   \n"

# ── WRAP (bastion_proof) ──────────────────────────────────────────────────────────────────
printf 'port 22\nhostkey %s\nkexalgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256\n' "$W/a" > "$W/dump-good"
wrap_case() {  # <name> <want> <sshd-rc> <pin> [dump]
  expect "WRAP $1" "$2" "$(STUB_SSHD_DUMP="${5:-$W/dump-good}" STUB_SSHD_RC="$3" "$DASH" "$W/wrap-run.sh" "$SUT" "$W/stub-sshd" "$4" 2>&1 | tail -1)"
}
wrap_case "must-PASS: stub sshd -T + matching pin" "0 ok" 0 "$W/a.pub"
{ cat "$W/a.pub"; printf '\n\n'; } > "$W/a-trailing.pub"
wrap_case "must-PASS: pin with trailing blank lines" "0 ok" 0 "$W/a-trailing.pub"
wrap_case "sshd -T exits 1" "2 sshd_t_failed" 1 "$W/a.pub"
wrap_case "pin file absent" "1 hostkey_mismatch" 0 "$W/no-such-pin"

# Single-word stdout contract + KEX integration in bastion_proof
cat > "$W/wrap-raw.sh" <<'RUN'
_sut=$1; shift
_load() { . "$_sut"; }
_load lib
bastion_proof "$@"
RUN
_bp_lines="$(STUB_SSHD_DUMP="$W/dump-good" STUB_SSHD_RC=0 "$DASH" "$W/wrap-raw.sh" "$SUT" "$W/stub-sshd" "$W/a.pub" 2>/dev/null)"
expect "WRAP must-PASS: bastion_proof emits single-word ok (no duplicate line)" "1:ok" "$(printf '%s\n' "$_bp_lines" | wc -l | tr -d ' '):$_bp_lines"

printf 'port 22\nhostkey %s\nKexAlgorithms mlkem768x25519-sha256\n' "$W/a" > "$W/dump-mlkem"
wrap_case "must-PASS: non-canonical mixed-case mlkem768x25519-sha256" "0 ok" 0 "$W/a.pub" "$W/dump-mlkem"

printf 'port 22\nhostkey %s\nkexalgorithms curve25519-sha256,sntrup761x25519-sha512\n' "$W/a" > "$W/dump-classical"
_bp_kex="$(STUB_SSHD_DUMP="$W/dump-classical" STUB_SSHD_RC=0 "$DASH" "$W/wrap-raw.sh" "$SUT" "$W/stub-sshd" "$W/a.pub" 2>/dev/null)"; _bp_kex_rc=$?
expect "WRAP kex_not_pq: valid hostkey + classical-first kexalgorithms emits single-word kex_not_pq" \
  "1:1:kex_not_pq" "$_bp_kex_rc:$(printf '%s\n' "$_bp_kex" | wc -l | tr -d ' '):$_bp_kex"

printf 'port 22\nhostkey %s\n' "$W/a" > "$W/dump-nokex"
wrap_case "kex_not_pq: valid hostkey + missing kexalgorithms" "1 kex_not_pq" 0 "$W/a.pub" "$W/dump-nokex"
wrap_case "precedence: wrong pin + classical kex fails with hostkey_mismatch first" "1 hostkey_mismatch" 0 "$W/b.pub" "$W/dump-classical"

for _b in install awk; do
  if command -v "$_b" >/dev/null 2>&1; then ln -sf "$(command -v "$_b")" "$W/nokg/$_b"; fi
done
cat > "$W/wrap-nokg.sh" <<'RUN'
_sut=$1; _nokg=$2; shift 2
_load() { . "$_sut"; }
_load lib
PATH="$_nokg"
export PATH
_out=$(bastion_proof "$@"); _rc=$?
printf '%s %s\n' "$_rc" "$_out"
RUN
expect "WRAP precedence: ssh-keygen absent preserves rc=2 even with classical kex" "2 ssh_keygen_absent" \
  "$(STUB_SSHD_DUMP="$W/dump-classical" STUB_SSHD_RC=0 "$DASH" "$W/wrap-nokg.sh" "$SUT" "$W/nokg" "$W/stub-sshd" "$W/a.pub" 2>&1 | tail -1)"

sed 's/bastion_kex_proof "\$_bp_dump"/echo ok/' "$SUT" > "$W/proof-nokex-call.sh"
cases=$((cases + 1))
_mkx="$(STUB_SSHD_DUMP="$W/dump-classical" STUB_SSHD_RC=0 "$DASH" "$W/wrap-run.sh" "$W/proof-nokex-call.sh" "$W/stub-sshd" "$W/a.pub" 2>&1 | tail -1)"
if ! cmp -s "$SUT" "$W/proof-nokex-call.sh" && [ "$_mkx" = "0 ok" ]; then
  pass "WRAP dispatch mutation: bypassing bastion_kex_proof lets classical-first dump pass"
else
  fail "WRAP dispatch mutation: bypassing bastion_kex_proof did not flip classical-first dump" "got [$_mkx]; mutation landed: $(cmp -s "$SUT" "$W/proof-nokex-call.sh" && echo no || echo yes)"
fi

# ── GATE ──────────────────────────────────────────────────────────────────────────────────
: > "$W/armed"
printf 'SSH_SOURCE_IP=10.0.1.12\nBASTION_PRIVATE_IP=10.0.1.70\n' > "$W/gate.env"
VERD="$W/run/soleur/ssh-gate.verdict"

# gate_case <name> <want-rc> <want-verdict|ABSENT> <chain-file> [nft-rc] [armed] [env] [dump]
gate_case() {
  local name=$1 wrc=$2 wv=$3 chain=$4 nrc=${5:-0} armed=${6:-$W/armed} env=${7:-$W/gate.env} dump=${8:-$W/dump-good}
  local rc v
  rc="$(STUB_NFT_OUT="$chain" STUB_NFT_RC="$nrc" STUB_SSHD_DUMP="$dump" \
        "$DASH" "$W/gate-run.sh" "$SUT" "$W/stub-nft" "$W/stub-sshd" "$armed" "$W/a.pub" "$env" "$VERD" 2>"$W/gate.err" | tail -1)"
  if [ -f "$VERD" ]; then v="$(cat "$VERD")"; else v=ABSENT; fi
  if grep -q 'unexpected argv' "$W/gate.err"; then rc="stub-argv-miss: $(head -1 "$W/gate.err")"; fi
  expect "GATE $name" "$wrc $wv" "$rc $v"
}
derive() {  # <out> <sed-expr>
  sed "$2" "$FIX" > "$W/$1"
  cases=$((cases + 1))
  if cmp -s "$FIX" "$W/$1"; then fail "derive $1: the edit did not land" "sed [$2] left the fixture unchanged"; else pass "derive $1: edit landed"; fi
}

gate_case "must-PASS: armed, captured chain, matching key" 0 ABSENT "$FIX"
printf 'hostkey_mismatch\n' > "$VERD"
gate_case "must-PASS: a stale verdict is removed on success" 0 ABSENT "$FIX"
rm -rf "$W/run"
gate_case "marker absent" 1 not_armed "$FIX" 0 "$W/no-armed"
expect "GATE: a refusal with the verdict directory absent creates it" "yes" "$([ -d "$W/run/soleur" ] && echo yes || echo no)"
expect "GATE: the verdict file is 0644 (the heartbeat reads it as root with no capabilities)" 644 "$(stat -c %a "$VERD" 2>/dev/null)"
gate_case "nft list exits 1" 1 chain_absent /dev/null 1
derive accept.txt 's/policy drop;/policy accept;/'
gate_case "policy accept" 1 chain_not_closed "$W/accept.txt"
derive nohook.txt '/type filter hook input/d'
gate_case "regular chain (no hook line)" 1 chain_not_closed "$W/nohook.txt"
derive comment.txt 's/policy drop;/policy accept;/; /iif "lo"/a\		tcp dport 1 accept comment "type filter hook input priority filter; policy drop;"'
gate_case "must-FAIL: policy drop only inside a rule comment" 1 chain_not_closed "$W/comment.txt"
derive mlcomment.txt 's/policy drop;/policy accept;/; /iif "lo"/a\		tcp dport 1 accept comment "x\
type filter hook input priority filter; policy drop;\
y"'
gate_case "must-FAIL: a multi-line comment carrying the policy-drop header (policy accept chain)" 1 chain_not_closed "$W/mlcomment.txt"
derive m5.txt '/udp sport 67/a\		tcp dport 22 counter accept'
gate_case "must-FAIL: an extra open tcp/22 accept row (a runcmd append to the baseline)" 1 chain_not_closed "$W/m5.txt"
derive extra.txt '/iif "lo"/a\		tcp dport 443 accept comment "soleur-egress: nftables.service"'
gate_case "must-FAIL: any extra accept row" 1 chain_not_closed "$W/extra.txt"
derive tail.txt '$a\
		tcp dport 22 accept'
gate_case "must-FAIL: a line after the chain's closing brace" 1 chain_not_closed "$W/tail.txt"
derive tws.txt 's/$/ \t/'
gate_case "must-PASS: trailing spaces and tabs on every line (trimmed)" 0 ABSENT "$W/tws.txt"
derive noconn.txt '/tcp dport 22/d'
gate_case "connector row missing" 1 chain_not_closed "$W/noconn.txt"
derive othersrc.txt 's/saddr 10\.0\.1\.12 /saddr 10.0.1.13 /'
gate_case "connector row from another source" 1 chain_not_closed "$W/othersrc.txt"
derive otherdst.txt 's/daddr 10\.0\.1\.70 /daddr 10.0.1.71 /'
gate_case "connector row to another destination" 1 chain_not_closed "$W/otherdst.txt"
derive wider.txt 's/ tcp dport 22 accept/ tcp dport 22 counter accept/'
gate_case "connector row carrying an extra statement" 1 chain_not_closed "$W/wider.txt"
derive second.txt '/saddr 10\.0\.1\.12 /i\		ip saddr 10.0.1.13 ip daddr 10.0.1.70 tcp dport 22 accept comment "soleur-egress: ssh.service"'
gate_case "must-FAIL: the right row second, after another tcp/22 row" 1 chain_not_closed "$W/second.txt"
printf 'BASTION_PRIVATE_IP=10.0.1.70\nSSH_SOURCE_IP=10.0.1.12' > "$W/nonl.env"
gate_case "must-PASS: env file whose last line has no newline" 0 ABSENT "$FIX" 0 "" "$W/nonl.env"
printf 'SSH_SOURCE_IP=10.0.1.1\nBASTION_PRIVATE_IP=10.0.1.70\n' > "$W/prefix.env"
gate_case "must-FAIL: expected source is a prefix of the printed one (10.0.1.1 vs 10.0.1.12)" 1 chain_not_closed "$FIX" 0 "" "$W/prefix.env"
: > "$W/empty.env"
gate_case "empty gate env file" 1 gate_env_invalid "$FIX" 0 "" "$W/empty.env"
printf 'BASTION_PRIVATE_IP=10.0.1.70\n' > "$W/nosrc.env"
gate_case "gate env without SSH_SOURCE_IP" 1 gate_env_invalid "$FIX" 0 "" "$W/nosrc.env"
printf 'SSH_SOURCE_IP=10.0.1.12\n' > "$W/nodst.env"
gate_case "gate env without BASTION_PRIVATE_IP" 1 gate_env_invalid "$FIX" 0 "" "$W/nodst.env"
gate_case "gate env file absent" 1 gate_env_invalid "$FIX" 0 "" "$W/no-such.env"
# shellcheck disable=SC2016  # literal $ is the point
printf 'SSH_SOURCE_IP=$(touch %s)\nBASTION_PRIVATE_IP=10.0.1.70\n' "$W/canary" > "$W/shell.env"
gate_case "must-FAIL: env value carrying shell syntax" 1 gate_env_invalid "$FIX" 0 "" "$W/shell.env"
expect "GATE: the gate env file is parsed, never sourced (canary not created)" "absent" "$([ -e "$W/canary" ] && echo present || echo absent)"
printf 'SSH_SOURCE_IP=10.0.1.12.5\nBASTION_PRIVATE_IP=10.0.1.70\n' > "$W/fivedot.env"
gate_case "gate env with a five-octet address" 1 gate_env_invalid "$FIX" 0 "" "$W/fivedot.env"
# Fixed malformed addresses, independent of any path (the shell-syntax row above depends on $W).
_bi=0
for _bad in a.b.c.d .10.0.1.1 10.0.1.1. 10..0.1; do
  _bi=$((_bi + 1))
  printf 'SSH_SOURCE_IP=%s\nBASTION_PRIVATE_IP=10.0.1.70\n' "$_bad" > "$W/bad$_bi.env"
  gate_case "gate env with a malformed address [$_bad]" 1 gate_env_invalid "$FIX" 0 "" "$W/bad$_bi.env"
done
printf 'hostkey %s\n' "$W/b" > "$W/dump-b"
gate_case "proof mismatch (sshd serves the other key)" 1 hostkey_mismatch "$FIX" 0 "" "" "$W/dump-b"
printf 'hostkey %s\nhostkey %s\n' "$W/a" "$W/b" > "$W/dump-two"
gate_case "proof: two host keys" 1 hostkey_count "$FIX" 0 "" "" "$W/dump-two"
expect "GATE: the refusal names the verdict on stderr for the journal" "yes" \
  "$(grep -q 'hostkey_count' "$W/gate.err" && echo yes || echo no)"
gate_case "proof: classical-first kexalgorithms refused and written to verdict" 1 kex_not_pq "$FIX" 0 "" "" "$W/dump-classical"
gate_case "proof: missing kexalgorithms refused and written to verdict" 1 kex_not_pq "$FIX" 0 "" "" "$W/dump-nokex"
printf 'kex_not_pq\n' > "$VERD"
gate_case "must-PASS: stale kex_not_pq verdict removed on subsequent passing gate (mixed-case mlkem768x25519-sha256)" 0 ABSENT "$FIX" 0 "" "" "$W/dump-mlkem"

# Vacuity: with the check body neutered to `return 0`, the not_armed input is let through.
awk '{print} /^_bastion_gate_check\(\) \{/{print "  return 0"}' "$SUT" > "$W/gate-neutered.sh"
cases=$((cases + 1))
_vrc="$(STUB_NFT_OUT="$FIX" STUB_SSHD_DUMP="$W/dump-good" "$DASH" "$W/gate-run.sh" "$W/gate-neutered.sh" \
        "$W/stub-nft" "$W/stub-sshd" "$W/no-armed" "$W/a.pub" "$W/gate.env" "$VERD" 2>/dev/null | tail -1)"
if ! cmp -s "$SUT" "$W/gate-neutered.sh" && [ "$_vrc" = 0 ]; then
  pass "GATE vacuity: a neutered check lets not_armed through (the harness drives the real gate)"
else
  fail "GATE vacuity: the neutered gate did not pass the not_armed input" "rc [$_vrc]; mutation landed: $(cmp -s "$SUT" "$W/gate-neutered.sh" && echo no || echo yes)"
fi

# ── DISPATCH ──────────────────────────────────────────────────────────────────────────────
cat > "$W/load-only.sh" <<'RUN'
_sut=$1
_load() { . "$_sut"; }
_load lib
command -v bastion_gate >/dev/null && command -v bastion_proof >/dev/null && printf 'defined %s %s %s\n' "$PATH" "${LC_ALL-UNSET}" "${GREP_OPTIONS-UNSET}"
RUN
expect "DISPATCH: sourcing with lib runs nothing and defines the functions; PATH, LC_ALL=C, and unset GREP_OPTIONS are fixed" \
  "defined /usr/sbin:/usr/bin:/sbin:/bin C UNSET" \
  "$(PATH="$W/nokg:/usr/bin:/bin" LC_ALL=en_US.UTF-8 GREP_OPTIONS=--color=always "$DASH" "$W/load-only.sh" "$SUT" 2>&1)"
"$DASH" "$SUT" gaet > "$W/disp.out" 2>&1; _drc=$?
expect "DISPATCH: an unknown mode exits 64 (an ExecStartPre typo fails closed)" 64 "$_drc"
"$DASH" "$SUT" > "$W/disp0.out" 2>&1; _drc=$?
expect "DISPATCH: run as a command with no argument it exits 64 (a lost mode fails closed)" 64 "$_drc"
cp "$SUT" "$W/renamed-copy"
"$DASH" "$W/renamed-copy" > /dev/null 2>&1; _drc=$?
expect "DISPATCH: a renamed copy run with no argument also exits 64 (no name test)" 64 "$_drc"
printf '. "%s"\necho reached\n' "$SUT" > "$W/src-noarg.sh"
_dout=$("$DASH" "$W/src-noarg.sh" 2>/dev/null); _drc=$?
expect "DISPATCH: sourced with no argument it exits 64 before anything after it runs" "64 " "$_drc $_dout"
# The real arms, on a copy whose six fixed paths point at the stubs (same file name, so $0 matches).
mkdir -p "$W/dcopy"
DC="$W/dcopy/bastion-hostkey-proof.sh"
sed -e "s#/usr/sbin/nft#$W/stub-nft#g" -e "s#/usr/sbin/sshd#$W/stub-sshd#g" \
    -e "s#/var/lib/soleur/ssh-armed#$W/d-armed#g" -e "s#/etc/soleur/bastion-ssh-pin#$W/d-pin#g" \
    -e "s#/etc/soleur/bastion-ssh-gate.env#$W/gate.env#g" -e "s#/run/soleur/ssh-gate.verdict#$W/d-run/ssh-gate.verdict#g" \
    "$SUT" > "$DC"
_landed=yes
for _p in /usr/sbin/nft /usr/sbin/sshd /var/lib/soleur/ssh-armed /etc/soleur/bastion-ssh-pin \
          /etc/soleur/bastion-ssh-gate.env /run/soleur/ssh-gate.verdict; do
  grep -qF "$_p" "$SUT" || _landed="no: $_p absent from the SUT"
  ! grep -qF "$_p" "$DC" || _landed="no: $_p survived in the copy"
done
expect "DISPATCH: the six fixed paths were rewritten in the copy" yes "$_landed"
cp "$W/a.pub" "$W/d-pin"
rm -f "$W/d-armed"
STUB_NFT_OUT="$FIX" STUB_SSHD_DUMP="$W/dump-good" "$DASH" "$DC" gate > /dev/null 2>&1; _drc=$?
expect "DISPATCH: gate arm passes the refusal through (rc and verdict)" "1 not_armed" "$_drc $(cat "$W/d-run/ssh-gate.verdict" 2>/dev/null)"
: > "$W/d-armed"
STUB_NFT_OUT="$FIX" STUB_SSHD_DUMP="$W/dump-good" "$DASH" "$DC" gate > /dev/null 2>&1; _drc=$?
expect "DISPATCH: gate arm passes success through (rc 0, verdict removed)" "0 ABSENT" "$_drc $([ -e "$W/d-run/ssh-gate.verdict" ] && echo PRESENT || echo ABSENT)"
_dout=$(STUB_SSHD_DUMP="$W/dump-good" "$DASH" "$DC" proof 2>/dev/null); _drc=$?
expect "DISPATCH: proof arm reads the pin and passes rc through" "0 ok" "$_drc $_dout"
rm -f "$W/d-pin"
_dout=$(STUB_SSHD_DUMP="$W/dump-good" "$DASH" "$DC" proof 2>/dev/null); _drc=$?
expect "DISPATCH: proof arm with the pin absent refuses" "1 hostkey_mismatch" "$_drc $_dout"

# Floor and conservation — printf + exit, never through fail(). Threshold is the literal below.
if [ "$cases" -lt 99 ]; then
  printf 'FLOOR: only %s assertions ran (expected at least 99) — rows were lost\n' "$cases"; exit 1
fi
if [ $((passes + fails)) -ne "$cases" ]; then
  printf 'CONSERVATION: passes(%s) + fails(%s) != cases(%s) — a verdict was discarded\n' "$passes" "$fails" "$cases"; exit 1
fi
printf '\n%s passed, %s failed (%s assertions)\n' "$passes" "$fails" "$cases"
[ "$fails" -eq 0 ]
