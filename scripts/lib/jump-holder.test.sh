#!/usr/bin/env bash
# jump-holder.test.sh — suite for scripts/lib/jump-holder.sh `jump_holder_committed` (#12867 J-a, F1).
#
# The holder is tunnel.tf's `local.jump_holder` (a local since the CTO's 2026-12-08 D2 ruling: no TF_VAR_ channel).
# Three layers:
#   1. Lexer rows: synthesized tunnel.tf fixtures (a bastion holder, two holder lines, a commented line, a nested
#      line, jump_holder_private_ip beside it, a holder outside any locals block, ...) each give the value or a refusal.
#   2. Wire rows over the committed tree: tunnel.tf's role-map index and ssh. service go through local.jump_holder,
#      and no `variable "jump_holder"` exists. Terraform's own evaluation of local.jump_holder is
#      apps/web-platform/infra/tests/jump-holder-role.tftest.hcl (infra-validation runs it), so this suite needs no
#      terraform binary (the test-scripts CI job has none).
#   3. Mutation rows: a mutated copy of the lexer is driven through the fixture whose row pins that guard, and the
#      row's own predicate must go red.
#
# ANTI-VACUITY. `cases` moves at the call site of every assertion helper; the floor and the passes+fails==cases
# identity are checked with printf + exit 1, never through fail().
#
# Auto-globbed by scripts/test-all.sh (`scripts/lib/*.test.sh`).
set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LIB="$REPO_ROOT/scripts/lib/jump-holder.sh"
TUN="$REPO_ROOT/apps/web-platform/infra/tunnel.tf"
VARS="$REPO_ROOT/apps/web-platform/infra/variables.tf"
BRIDGE_ACTION="$REPO_ROOT/.github/actions/cf-tunnel-ssh-bridge/action.yml"
PROBE_SH="$REPO_ROOT/apps/web-platform/infra/scripts/jump-dial-probe.sh"
PQ_KEX_SH="$REPO_ROOT/scripts/followthroughs/ssh-pq-kex-13771.sh"

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '[FAIL] %s\n' "$1" >&2; }

# INSTRUMENT SELF-TEST: drive both verdict helpers once; refuse to continue unless both counters moved.
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" 2>/dev/null
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: self-test left passes=%d fails=%d, expected 1/1.\n' "$passes" "$fails" >&2
  exit 2
fi
passes=0
fails=0

eq() { # <name> <actual> <expected>
  cases=$((cases + 1))
  if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (got [$2], want [$3])"; fi
}
ok() { # <name> <rc>: 0 = holds
  cases=$((cases + 1))
  if [[ "$2" -eq 0 ]]; then pass "$1"; else fail "$1"; fi
}
ST_P="$passes"; ST_F="$fails"; ST_C="$cases"
{
  eq "selftest eq (must fail)" a b
  ok "selftest ok (must fail)" 1
  eq "selftest eq (must pass)" a a
  ok "selftest ok (must pass)" 0
} >/dev/null 2>&1
if [[ "$fails" -ne $((ST_F + 2)) || "$passes" -ne $((ST_P + 2)) || "$cases" -ne $((ST_C + 4)) ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: eq/ok self-test left passes=%d fails=%d cases=%d, expected +2/+2/+4.\n' "$passes" "$fails" "$cases" >&2
  exit 2
fi
passes="$ST_P"; fails="$ST_F"; cases="$ST_C"

harness() { printf '[HARNESS] %s\n' "$1" >&2; exit 2; }
for f in "$LIB" "$TUN" "$VARS" "$BRIDGE_ACTION" "$PROBE_SH" "$PQ_KEX_SH"; do [[ -f "$f" && -r "$f" ]] || harness "missing or unreadable $f"; done

W="$(mktemp -d "${TMPDIR}/jump-holder-test.XXXXXXXX")" || harness "mktemp failed"
trap 'rm -rf "${W:?}"' EXIT

# ── Fixtures: each is a repo root holding apps/web-platform/infra/tunnel.tf ──────────────────────────────────────
fx() { # <name> <tunnel.tf text>
  mkdir -p "$W/fx/$1/apps/web-platform/infra"
  printf '%s\n' "$2" >"$W/fx/$1/apps/web-platform/infra/tunnel.tf"
}
RES='resource "x" "y" {
  name = "z"
}'
fx default_bastion "$RES

locals {
  # jump_holder = \"web-1\"
  // jump_holder = \"web-3\"
  jump_holder            = \"bastion\"
  jump_role_private_ips  = merge({ for k, h in var.web_hosts : k => h.private_ip }, { bastion = local.bastion_private_ip })
  jump_holder_private_ip = local.jump_role_private_ips[local.jump_holder]
}"
fx two_lines "locals {
  jump_holder = \"web-1\"
}

locals {
  jump_holder = \"bastion\"
}"
fx commented_only "locals {
  # jump_holder = \"bastion\"
  // jump_holder = \"web-1\"
}"
fx commented_one "locals {
  # jump_holder = \"bastion\"
}"
fx nested_ignored "locals {
  m = {
    jump_holder = \"bastion\"
  }
  jump_holder = \"web-2\"
}"
fx nested_only "locals {
  m = {
    jump_holder = \"bastion\"
  }
}"
fx bad_value "locals {
  jump_holder = \"web-x\"
}"
fx none "$RES"
fx trailing_comment "locals {
  jump_holder = \"bastion\" # the holder
}"
fx private_ip_only "locals {
  jump_holder_private_ip = \"bastion\"
}"
fx outside_locals "resource \"x\" \"y\" {
  jump_holder = \"bastion\"
}

locals {
  jump_holder = \"web-1\"
}"
mkdir -p "$W/fx/real/apps/web-platform/infra"
cp "$TUN" "$W/fx/real/apps/web-platform/infra/tunnel.tf"

# jh <lib> <fixture-name> -> JH_OUT (stdout), JH_RC, JH_ERR (stderr)
jh() {
  # shellcheck disable=SC1090
  JH_OUT="$( (source "$1"; jump_holder_committed "$W/fx/$2") 2>"$W/jh.err")"; JH_RC=$?
  JH_ERR="$(cat "$W/jh.err")"
}
# answer <lib> <fixture>: the lexer's value, or REFUSED (nothing on stdout, non-zero rc, a refusal line on stderr).
answer() {
  jh "$1" "$2"
  if [[ "$JH_RC" -eq 0 && -n "$JH_OUT" ]]; then printf '%s' "$JH_OUT"
  elif [[ "$JH_RC" -ne 0 && -z "$JH_OUT" && "$JH_ERR" == *"jump_holder_committed: refused"* ]]; then printf 'REFUSED'
  else printf 'BROKEN(rc=%s out=%s)' "$JH_RC" "$JH_OUT"; fi
}

# ── 1. Lexer rows ──────────────────────────────────────────────────────────────────────────────────────────────
declare -A WANT=(
  [real]=bastion [default_bastion]=bastion [two_lines]=REFUSED [commented_only]=REFUSED [commented_one]=REFUSED [nested_ignored]=web-2
  [nested_only]=REFUSED [bad_value]=REFUSED [none]=REFUSED [trailing_comment]=REFUSED [private_ip_only]=REFUSED
  [outside_locals]=web-1
)
declare -A WHY=(
  [real]="the committed tunnel.tf gives bastion (#12867 / post-G1b #10582 flip-back)"
  [default_bastion]="jump_holder = \"bastion\" beside # and // holder lines and jump_holder_private_ip prints bastion"
  [two_lines]="two holder lines (two locals blocks) refuse"
  [commented_only]="comment-only holder lines refuse"
  [commented_one]="one commented holder line refuses (the mutant row's fixture)"
  [nested_ignored]="a nested map's jump_holder is ignored; the top-level line is read"
  [nested_only]="only a nested jump_holder refuses"
  [bad_value]="a value outside bastion|web-N refuses"
  [none]="no holder line refuses"
  [trailing_comment]="a holder line with a trailing comment is not the holder line"
  [private_ip_only]="jump_holder_private_ip is not the holder"
  [outside_locals]="a jump_holder argument outside any locals block is not read"
)
FIXTURES=(real default_bastion two_lines commented_only commented_one nested_ignored nested_only bad_value none trailing_comment private_ip_only outside_locals)
for n in "${FIXTURES[@]}"; do
  eq "lexer: ${WHY[$n]}" "$(answer "$LIB" "$n")" "${WANT[$n]}"
done
jh "$LIB" two_lines
eq "lexer: the two-line refusal names its reason on stderr" "$JH_ERR" "jump_holder_committed: refused (holder_lines=2)"
# shellcheck disable=SC1090
JH_OUT="$( (source "$LIB"; jump_holder_committed "$W/fx/absent") 2>"$W/jh.err")"; JH_RC=$?
ok "lexer: an absent tunnel.tf refuses (non-zero, nothing on stdout)" "$([[ "$JH_RC" -ne 0 && -z "$JH_OUT" ]] && grep -qF 'refused (unreadable)' "$W/jh.err"; echo $?)"
# shellcheck disable=SC1090
JH_OUT="$( (source "$LIB"; jump_holder_committed) 2>/dev/null)"; JH_RC=$?
[[ "$JH_RC" -eq 2 && -z "$JH_OUT" ]]; _rc=$?
ok "lexer: no repo-root argument is a usage refusal (rc 2)" "$_rc"
# A caller under set -e still gets the documented refusal line and rc 1 (review 2026-12-08, code-quality).
out="$(bash -ec 'source "$1"; jump_holder_committed "$2" || echo "rc=$?"' _ "$LIB" "$W/fx/two_lines" 2>&1)"
eq "lexer: under a caller's set -e a refusal prints its reason and returns 1" "$out" "jump_holder_committed: refused (holder_lines=2)
rc=1"

# ── 2. Wire rows over the committed tree ────────────────────────────────────────────────────────────────────────
ok "wire: tunnel.tf indexes the role map with local.jump_holder" \
  "$(grep -qE '^  jump_holder_private_ip[[:space:]]*=[[:space:]]*local\.jump_role_private_ips\[local\.jump_holder\][[:space:]]*$' "$TUN"; echo $?)"
ok "wire: local.tunnel_origin_ssh is ssh://\${local.jump_holder_private_ip}:22 (#12867 C-a named the origin)" \
  "$(grep -qE '^  tunnel_origin_ssh[[:space:]]*=[[:space:]]*"ssh://\$\{local\.jump_holder_private_ip\}:22"[[:space:]]*$' "$TUN"; echo $?)"
ok "wire: the ssh. ingress service is local.tunnel_origin_ssh" \
  "$(grep -qE '^[[:space:]]+service[[:space:]]*=[[:space:]]*local\.tunnel_origin_ssh[[:space:]]*$' "$TUN"; echo $?)"
ok "wire: no variable \"jump_holder\" in the infra root (no TF_VAR_ override channel)" \
  "$(! grep -qE '^variable "jump_holder"' "$REPO_ROOT"/apps/web-platform/infra/*.tf; echo $?)"
[[ "$(grep -lE '^  jump_holder[[:space:]]*=' "$REPO_ROOT"/apps/web-platform/infra/*.tf | wc -l)" -eq 1 ]]; _rc=$?
ok "wire: local.jump_holder is defined in tunnel.tf only (Terraform refuses a duplicate local; the reader reads tunnel.tf)" "$_rc"
# Five production copies of the holder syntax regex (bastion|web-[0-9]+) (#13764).
# Each check anchors at ^[[:space:]]* on active statement syntax (never matching commented-out lines; cq-assert-anchor-not-bare-token).
# shellcheck disable=SC2016
ok "wire: holder-lexer copy 1/5 (scripts/lib/jump-holder.sh) pins (bastion|web-[0-9]+)" \
  "$(grep -qE '^[[:space:]]*inb == 1 && match\(\$0, /\^  jump_holder\[ \\t\]\*=\[ \\t\]\*"\(bastion\|web-\[0-9\]\+\)"\[ \\t\]\*\$/\) \{[[:space:]]*$' "$LIB"; echo $?)"
ok "wire: holder-lexer copy 2/5 (apps/web-platform/infra/variables.tf) pins (bastion|web-[0-9]+)" \
  "$(grep -qE '^[[:space:]]*condition[[:space:]]*=[[:space:]]*alltrue\(\[for k in var\.tunnel_connector_holders : can\(regex\("\^\(bastion\|web-\[0-9\]\+\)\$", k\)\)\]\) &&' "$VARS"; echo $?)"
# shellcheck disable=SC2016
ok "wire: holder-lexer copy 3/5 (.github/actions/cf-tunnel-ssh-bridge/action.yml) pins (bastion|web-[0-9]+)" \
  "$(grep -qE '^[[:space:]]*if ! \[\[ "\$holder" =~ \^\(bastion\|web-\[0-9\]\+\)\$ \]\]; then[[:space:]]*$' "$BRIDGE_ACTION"; echo $?)"
# shellcheck disable=SC2016
ok "wire: holder-lexer copy 4/5 (apps/web-platform/infra/scripts/jump-dial-probe.sh) pins (bastion|web-[0-9]+)" \
  "$(grep -qE '^[[:space:]]*if \[\[ "\$a" == jump && "\$\{#hosts\[@\]\}" -eq 1 && "\$b" =~ \^\(bastion\|web-\[0-9\]\+\)\$ \]\]; then holder="\$b"; fi[[:space:]]*$' "$PROBE_SH"; echo $?)"
eq "wire: holder-lexer copy 5/5 (scripts/followthroughs/ssh-pq-kex-13771.sh) pins holder=(bastion|web-[0-9]+) in both regexes" \
  "$(grep -cE '^[[:space:]]*r"holder=\(bastion\|web-\[0-9\]\+\) "[[:space:]]*$' "$PQ_KEX_SH")" 2

# ── 3. Mutation rows ───────────────────────────────────────────────────────────────────────────────────────────
mut_lib() { # <name> <python edits s>: a mutated copy of the lexer; FATAL when the edit does not land.
  python3 -I - "$LIB" "$W/$1.sh" "$2" <<'PY' || harness "lexer mutation $1 did not land"
import sys
s = open(sys.argv[1]).read(); old = s
exec(sys.argv[3])
assert s != old
open(sys.argv[2], "w").write(s)
PY
}
mut_row() { # <label> <mutant> <fixture>: the mutant's answer for that fixture is not the row's want
  local got; got="$(answer "$W/$2.sh" "$3")"
  ok "mutant $1: row [$3] goes red (mutant answers [$got], the row wants [${WANT[$3]}])" "$([[ "$got" != "${WANT[$3]}" ]]; echo $?)"
}
mut_lib m_count 's = s.replace("if (n != 1)", "if (n < 1)", 1)'
mut_row "the line-count refusal dropped" m_count two_lines
mut_lib m_indent 's = s.replace("/^  jump_holder[ \\t]*=", "/^[ \\t]*jump_holder[ \\t]*=", 1)'
mut_row "the two-space (top-level) anchor loosened to any indent" m_indent nested_ignored
mut_lib m_comment 's = s.replace("/^  jump_holder[ \\t]*=", "/^  (# |\\/\\/ )?jump_holder[ \\t]*=", 1)'
mut_row "a commented holder line admitted" m_comment commented_one
mut_lib m_value 's = s.replace("\"(bastion|web-[0-9]+)\"", "\"([^\"]+)\"", 1)'
mut_row "the value syntax dropped" m_value bad_value
mut_lib m_scope 's = s.replace("inb == 1 && match", "match", 1)'
mut_row "the holder read outside a locals block" m_scope outside_locals
mut_lib m_word 's = s.replace("/^  jump_holder[ \\t]*=", "/^  jump_holder[a-z_]*[ \\t]*=", 1)'
mut_row "the name widened to jump_holder_*" m_word private_ip_only

# ── Anti-vacuity floor ───────────────────────────────────────────────────────────────────────────────────────────
MIN_CASES=32
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'jump-holder: FAIL (only %d assertions ran; floor %d - the suite may have been truncated)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf 'jump-holder: FAIL (passes %d + fails %d != cases %d - a helper stopped counting)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'jump-holder: FAIL (%d assertions, %d failed)\n' "$cases" "$fails" >&2
  exit 1
fi
printf 'jump-holder: PASS (%d assertions, 0 failed)\n' "$cases"
