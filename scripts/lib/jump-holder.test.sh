#!/usr/bin/env bash
# jump-holder.test.sh — suite for scripts/lib/jump-holder.sh `jump_holder_committed` (#12867 J-a, F1, R12).
#
# Three layers:
#   1. Lexer rows: synthesized variables.tf fixtures (a default of bastion, two jump_holder blocks, a commented-out
#      default above the real one, a nested default, ...) each give the committed default or a refusal.
#   2. R12 agreement rows: the three `jump_holder_*` locals are read OUT OF tunnel.tf (never restated here), the
#      `file("${path.module}/variables.tf")` operand is swapped for each fixture, and `terraform console` evaluates them
#      in a scratch module. For every fixture the precondition's value and the lexer's must be the same answer, or the
#      precondition's "" exactly where the lexer refuses. No production variable points the regex at another file.
#   3. Mutation rows: a mutated copy of the lexer, or of the extracted regex, is driven through the fixture whose row
#      pins that guard, and the row's own predicate must go red.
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
for f in "$LIB" "$TUN" "$VARS"; do [[ -f "$f" ]] || harness "missing $f"; done
command -v terraform >/dev/null 2>&1 || harness "terraform is not installed (the R12 agreement rows are the property, not an option)"

W="$(mktemp -d "${TMPDIR}/jump-holder-test.XXXXXXXX")" || harness "mktemp failed"
trap 'rm -rf "${W:?}"' EXIT

# ── Fixtures: each is a repo root holding apps/web-platform/infra/variables.tf ───────────────────────────────────
# fx <name> <variables.tf text>
fx() {
  mkdir -p "$W/fx/$1/apps/web-platform/infra"
  printf '%s\n' "$2" >"$W/fx/$1/apps/web-platform/infra/variables.tf"
}
WH_BLOCK='variable "web_hosts" {
  type = map(object({ private_ip = string }))
  default = {
    "web-3" = { private_ip = "10.0.1.12" }
  }
}'
# A realistic block: description, a commented default, a // default, a validation block, then the default.
fx default_bastion "$WH_BLOCK

variable \"jump_holder\" {
  description = \"The jump holder (\${var.x} is not a brace that ends the block).\"
  type        = string
  # default = \"web-1\"
  // default = \"web-3\"
  validation {
    condition     = var.jump_holder == \"bastion\" || contains(keys(var.web_hosts), var.jump_holder)
    error_message = \"unknown holder\"
  }
  default = \"bastion\"
}"
fx two_blocks "$WH_BLOCK

variable \"jump_holder\" {
  default = \"web-1\"
}

variable \"jump_holder\" {
  default = \"bastion\"
}"
fx commented_above "$WH_BLOCK

variable \"jump_holder\" {
  type = string
  # default = \"bastion\"
  default = \"web-1\"
}"
fx nested_ignored "$WH_BLOCK

variable \"jump_holder\" {
  type = string
  validation {
    default = \"bastion\"
  }
  default     = \"web-1\"
}"
fx commented_only "$WH_BLOCK

variable \"jump_holder\" {
  type = string
  # default = \"bastion\"
  // default = \"web-1\"
}"
fx nested_only "$WH_BLOCK

variable \"jump_holder\" {
  validation {
    default = \"bastion\"
  }
}"
fx two_defaults "$WH_BLOCK

variable \"jump_holder\" {
  default = \"web-1\"
  default = \"bastion\"
}"
fx bad_value "$WH_BLOCK

variable \"jump_holder\" {
  default = \"web-x\"
}"
fx no_block "$WH_BLOCK"
fx commented_block "$WH_BLOCK

# variable \"jump_holder\" {
#   default = \"bastion\"
# }
variable \"jump_holder\" {
  default = \"web-2\"
}"
fx trailing_comment "$WH_BLOCK

variable \"jump_holder\" {
  default = \"bastion\" # the holder
}"
fx other_var_default "$WH_BLOCK

variable \"other\" {
  default = \"bastion\"
}

variable \"jump_holder\" {
  default = \"web-1\"
}"
mkdir -p "$W/fx/real/apps/web-platform/infra"
cp "$VARS" "$W/fx/real/apps/web-platform/infra/variables.tf"

# jh <lib> <fixture-name> -> JH_OUT (stdout), JH_RC, JH_ERR (stderr)
jh() {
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
  [real]=web-1 [default_bastion]=bastion [two_blocks]=REFUSED [commented_above]=web-1 [nested_ignored]=web-1
  [commented_only]=REFUSED [nested_only]=REFUSED [two_defaults]=REFUSED [bad_value]=REFUSED [no_block]=REFUSED
  [commented_block]=web-2 [trailing_comment]=REFUSED [other_var_default]=web-1
)
declare -A WHY=(
  [real]="the committed variables.tf gives web-1 (J-a holds the value)"
  [default_bastion]="default = \"bastion\" after a description, # and // defaults and a validation block prints bastion"
  [two_blocks]="two variable \"jump_holder\" blocks refuse"
  [commented_above]="a commented-out # default = \"bastion\" above the real default prints the real default"
  [nested_ignored]="a nested block's default is ignored; the top-level default is read"
  [commented_only]="comment-only defaults refuse (no default)"
  [nested_only]="only a nested default refuses (no top-level default)"
  [two_defaults]="two top-level defaults refuse"
  [bad_value]="a value outside bastion|web-N refuses"
  [no_block]="no jump_holder block refuses"
  [commented_block]="a commented-out jump_holder block is not a block"
  [trailing_comment]="a default line with a trailing comment is not the default (the regex twin reads it the same way)"
  [other_var_default]="another variable's top-level default is not read"
)
FIXTURES=(real default_bastion two_blocks commented_above nested_ignored commented_only nested_only two_defaults bad_value no_block commented_block trailing_comment other_var_default)
for n in "${FIXTURES[@]}"; do
  eq "lexer: ${WHY[$n]}" "$(answer "$LIB" "$n")" "${WANT[$n]}"
done
jh "$LIB" two_blocks
eq "lexer: the two-block refusal names its reason on stderr" "$JH_ERR" "jump_holder_committed: refused (blocks=2)"
JH_OUT="$( (source "$LIB"; jump_holder_committed "$W/fx/absent") 2>"$W/jh.err")"; JH_RC=$?
ok "lexer: an absent variables.tf refuses (non-zero, nothing on stdout)" "$([[ "$JH_RC" -ne 0 && -z "$JH_OUT" ]] && grep -qF 'refused (unreadable)' "$W/jh.err"; echo $?)"
JH_OUT="$( (source "$LIB"; jump_holder_committed) 2>/dev/null)"; JH_RC=$?
ok "lexer: no repo-root argument is a usage refusal (rc 2)" "$([[ "$JH_RC" -eq 2 && -z "$JH_OUT" ]]; echo $?)"

# ── 2. R12 agreement: the precondition's regex, read out of tunnel.tf, against the same fixtures ───────────────────
extract_local() { # <name>: the one `<name> = ...` line of tunnel.tf, leading whitespace dropped
  grep -E "^[[:space:]]*$1[[:space:]]*=" "$TUN" | sed -E 's/^[[:space:]]+//'
}
L_BLOCKS="$(extract_local jump_holder_var_blocks)"
L_DEFAULTS="$(extract_local jump_holder_defaults)"
L_COMMITTED="$(extract_local jump_holder_committed)"
eq "R12: tunnel.tf defines each of the three jump_holder locals exactly once" \
  "$(printf '%s\n' "$L_BLOCKS" | grep -c .)$(printf '%s\n' "$L_DEFAULTS" | grep -c .)$(printf '%s\n' "$L_COMMITTED" | grep -c .)" "111"
FILE_OPERAND='file("${path.module}/variables.tf")'
ok "R12: the block regex reads the committed variables.tf through \${path.module} (the operand the rows swap)" \
  "$([[ "$L_BLOCKS" == *"$FILE_OPERAND"* && "$(grep -oF "$FILE_OPERAND" <<<"$L_BLOCKS" | wc -l)" -eq 1 ]]; echo $?)"
ok "R12: the precondition compares var.jump_holder with local.jump_holder_committed" \
  "$(grep -qE '^[[:space:]]*condition[[:space:]]*=[[:space:]]*var\.jump_holder == local\.jump_holder_committed[[:space:]]*$' < <(awk '/^resource "cloudflare_zero_trust_tunnel_cloudflared_config" "web"/,/^}/' "$TUN"); echo $?)"

# console_answer <fixture> [blocks-line] [defaults-line]: the precondition's committed value for the fixture, or "".
console_answer() {
  local fxf="$W/fx/$1/apps/web-platform/infra/variables.tf" b="${2:-$L_BLOCKS}" d="${3:-$L_DEFAULTS}" m="$W/mod-$1"
  rm -rf "$m"; mkdir -p "$m"
  [[ -f "$fxf" ]] || { printf 'NOFILE'; return; }
  printf 'locals {\n  %s\n  %s\n  %s\n}\n' "${b/"$FILE_OPERAND"/"file(\"$fxf\")"}" "$d" "$L_COMMITTED" >"$m/main.tf"
  local out
  out="$(cd "$m" && printf '%s\n' 'local.jump_holder_committed' | timeout 120 env CHECKPOINT_DISABLE=1 terraform console -no-color 2>&1)" || { printf 'CONSOLE-ERR'; return; }
  printf '%s' "$out"
}
# agree <lexer-answer> <console-answer>: same value, or REFUSED against "".
agree() { [[ "$2" == "\"$1\"" || ( "$1" == REFUSED && "$2" == '""' ) ]]; }
for n in "${FIXTURES[@]}"; do
  la="$(answer "$LIB" "$n")"; ca="$(console_answer "$n")"
  ok "R12 agreement ($n): lexer [$la] and the tunnel.tf regex [$ca] give the same answer" "$(agree "$la" "$ca"; echo $?)"
done

# ── 3. Mutation rows ───────────────────────────────────────────────────────────────────────────────────────────
# mut_lib <name> <python edits s>: a mutated copy of the lexer; FATAL when the edit does not land.
mut_lib() {
  python3 -I - "$LIB" "$W/$1.sh" "$2" <<'PY' || harness "lexer mutation $1 did not land"
import sys
s = open(sys.argv[1]).read(); old = s
exec(sys.argv[3])
assert s != old
open(sys.argv[2], "w").write(s)
PY
}
# A row's predicate goes red on the mutant: the mutant's answer for that fixture is not the row's want.
mut_row() { # <label> <mutant> <fixture>
  local got; got="$(answer "$W/$2.sh" "$3")"
  ok "mutant $1: row [$3] goes red (mutant answers [$got], the row wants [${WANT[$3]}])" "$([[ "$got" != "${WANT[$3]}" ]]; echo $?)"
}
mut_lib m_blocks 's = s.replace("if (blocks != 1)", "if (blocks < 1)", 1)'
mut_row "the block-count refusal dropped" m_blocks two_blocks
mut_lib m_indent 's = s.replace("/^  default[ \\t]*=", "/^[ \\t]*default[ \\t]*=", 1)'
mut_row "the two-space (top-level) anchor loosened to any indent" m_indent nested_ignored
mut_lib m_comment 's = s.replace("/^  default[ \\t]*=", "/^  (# |\\/\\/ )?default[ \\t]*=", 1)'
mut_row "a commented default admitted" m_comment commented_above
mut_lib m_value 's = s.replace("\"(bastion|web-[0-9]+)\"", "\"([^\"]+)\"", 1)'
mut_row "the value set dropped" m_value bad_value
mut_lib m_count 's = s.replace("if (n != 1)", "if (n < 1)", 1)'
mut_row "the default-count refusal dropped" m_count two_defaults
mut_lib m_scope 's = s.replace("inb == 1 && blocks == 1 && match", "match", 1)'
mut_row "the default read outside the block" m_scope other_var_default
# The regex side: a mutated extracted local must break agreement on the fixture that pins it.
R_INDENT="${L_DEFAULTS/'(?m)^  default'/'(?m)^[ \\t]*default'}"
ok "R12 regex mutant (indent anchor loosened) landed" "$([[ "$R_INDENT" != "$L_DEFAULTS" ]]; echo $?)"
ok "R12 regex mutant (indent anchor loosened): the nested-default agreement row goes red" \
  "$(! agree "$(answer "$LIB" nested_ignored)" "$(console_answer nested_ignored "$L_BLOCKS" "$R_INDENT")"; echo $?)"
R_BRACE="${L_BLOCKS/'(.*?)^\\}$'/'([^}]*?)^\\}$'}"
ok "R12 regex mutant (single-brace body) landed" "$([[ "$R_BRACE" != "$L_BLOCKS" ]]; echo $?)"
ok "R12 regex mutant (single-brace body, the form the deepen pass measured never matching past a validation block): the default-bastion agreement row goes red" \
  "$(! agree "$(answer "$LIB" default_bastion)" "$(console_answer default_bastion "$R_BRACE" "$L_DEFAULTS")"; echo $?)"

# ── Anti-vacuity floor ───────────────────────────────────────────────────────────────────────────────────────────
MIN_CASES=42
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
