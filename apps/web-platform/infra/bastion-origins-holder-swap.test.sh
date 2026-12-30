#!/usr/bin/env bash
# bastion-origins-holder-swap.test.sh (#12867 C-a, F15, Guard 3 row 6): local.bastion_connector_origins is holder-free.
#
# The jump holder is a Terraform local with no override channel (tunnel.tf, `jump_holder = "<bastion|web-N>"`, CTO
# ruling D2), so the repo's own `terraform test` can only plan the committed holder (web-1). This suite proves the
# other two holders in a SANDBOX copy of the module:
#   * holder "bastion": tests/fixtures/holder-swap/holder-bastion.tftest.hcl. The origins still equal
#     bastion-connector-origins.lock, with and without bastion in var.tunnel_connector_holders. A derivation that
#     reads local.jump_holder / local.jump_holder_private_ip turns the ssh. row into 10.0.1.70:22 and reds here.
#   * holder "web-2": tests/fixtures/holder-swap/holder-web2.tftest.hcl. Holders {web-2, bastion} fail BOTH F15
#     preconditions (the tunnel config and hcloud_server.bastion); holders {web-2} pass.
#   * a moved deploy. origin (#13894 review, ruling H): tests/fixtures/holder-swap/origin-moved.tftest.hcl, with the
#     sandbox's tunnel_origin_deploy port rewritten 9000 -> 9001. Holders {web-2, bastion} fail the tunnel config's
#     origin precondition; the default holders plan.
#
# For each holder the sandbox's one committed `  jump_holder = "..."` line is rewritten, then READ BACK through
# scripts/lib/jump-holder.sh's jump_holder_committed (the reader the bridge, DR-1 and C2 use): a readback other than
# the rewritten value is a FAIL, and that holder's terraform run does not start. The sandbox's tests/ holds only the
# one fixture (prefixed with the mock_provider and variables blocks of tests/bastion-jump-locals.tftest.hcl, i.e.
# everything before its first run block), so the repo's own tftest files never run here and the fixtures never run
# in the repo (`terraform test` does not read tests/fixtures/).
#
# RUNNER NEEDS: terraform and network to registry.terraform.io for `terraform init -backend=false` (the same init
# infra-validation.yml runs), unless this module's .terraform/providers already holds every provider version
# .terraform.lock.hcl pins, which it then reads as a read-only -plugin-dir. A missing terraform is a FAIL, never a
# skip. Nothing here touches a live API: every provider is mocked by the prepended blocks.
#
# ANTI-VACUITY. `cases` moves at every assertion's CALL SITE, independently of pass()/fail(); the floor and the
# passes+fails == cases identity are reported by printf + exit 1, never through fail() (ADR-193).
set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../../.." && pwd)"
FIX="$DIR/tests/fixtures/holder-swap"
PREAMBLE_SRC="$DIR/tests/bastion-jump-locals.tftest.hcl"
HOLDER_LIB="$ROOT/scripts/lib/jump-holder.sh"

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '[FAIL] %s\n' "$1" >&2; }

# INSTRUMENT SELF-TEST: pass() moves passes once (left in, subtracted at the floor); fail() moves fails, measured in a
# subshell so the real counter stays 0.
pass "instrument self-test (pass)"
if [[ "$passes" -ne 1 || "$fails" -ne 0 ]] || ! ( fail "instrument self-test (fail) - EXPECTED, in a subshell" 2>/dev/null; [[ "$fails" -eq 1 ]] ); then
  printf '[FATAL] INSTRUMENT BROKEN: pass()/fail() do not move their counters (passes=%d fails=%d).\n' "$passes" "$fails" >&2
  exit 2
fi

eq() { # <name> <actual> <expected>
  cases=$((cases + 1))
  if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (got [$2], want [$3])"; fi
}

harness() { printf '[HARNESS] %s\n' "$1" >&2; exit 2; }
for f in "$FIX/holder-bastion.tftest.hcl" "$FIX/holder-web2.tftest.hcl" "$FIX/origin-moved.tftest.hcl" "$PREAMBLE_SRC" "$HOLDER_LIB" "$DIR/tunnel.tf" "$DIR/bastion-connector-origins.lock" "$DIR/.terraform.lock.hcl"; do
  [[ -s "$f" ]] || harness "missing $f"
done

# terraform is the property, so its absence is a FAIL (exit 1), never a skip.
if ! command -v terraform >/dev/null 2>&1; then
  printf 'bastion-origins-holder-swap: FAIL (terraform is not on PATH; this suite cannot be skipped)\n' >&2
  exit 1
fi

# shellcheck source=../../../scripts/lib/jump-holder.sh
. "$HOLDER_LIB"

WORK="$(mktemp -d -t soleur-run.$$.XXXXXXXX)" || harness "mktemp failed"
trap 'rm -rf "${WORK:?}"' EXIT

# The repo's own committed holder reads back (the sandbox rewrites a copy; the repo file is never edited).
REPO_TUNNEL_SUM="$(sha256sum "$DIR/tunnel.tf" | cut -d' ' -f1)"
REPO_HOLDER="$(jump_holder_committed "$ROOT" 2>"$WORK/repo-holder.err")"
eq "the repo's committed jump holder reads back through jump_holder_committed" "$([[ "$REPO_HOLDER" =~ ^(bastion|web-[0-9]+)$ ]] && echo valid || echo "invalid:$REPO_HOLDER $(cat "$WORK/repo-holder.err")")" valid

# The mock/variables preamble: everything before the first run block of the repo's bastion tftest file.
PREAMBLE="$WORK/preamble.hcl"
awk '/^run "/{exit} {print}' "$PREAMBLE_SRC" > "$PREAMBLE"
eq "the preamble carries mocked providers, one variables block and no run block" \
  "$([[ "$(grep -c '^mock_provider "' "$PREAMBLE")" -ge 1 ]] && echo mocks)/$(grep -c '^variables {' "$PREAMBLE")/$(grep -c '^run "' "$PREAMBLE")" "mocks/1/0"

# The sandbox mirrors the repo layout jump_holder_committed reads (<root>/apps/web-platform/infra/tunnel.tf). Every
# tracked-or-not file of the module is copied except .terraform (provider binaries, read below as -plugin-dir).
SB="$WORK/root"
SBI="$SB/apps/web-platform/infra"
mkdir -p "$SBI" || harness "mkdir failed"
(cd "$DIR" && tar --exclude=./.terraform -cf - .) | (cd "$SBI" && tar -xf -) || harness "could not copy the module"
rm -f "$SBI"/tests/*.tftest.hcl

# A read-only -plugin-dir when the local .terraform already holds every locked provider version; else the registry.
INIT_ARGS=(-backend=false -input=false -lockfile=readonly -no-color)
PLUGINS="$DIR/.terraform/providers"
have_all=1
while read -r addr ver; do
  [[ -d "$PLUGINS/$addr/$ver" ]] || have_all=0
done < <(awk '/^provider "/{gsub(/"/, "", $2); a=$2} /^  version  *=/{gsub(/"/, "", $3); print a, $3}' "$DIR/.terraform.lock.hcl")
if [[ "$have_all" -eq 1 && -d "$PLUGINS" ]]; then INIT_ARGS+=("-plugin-dir=$PLUGINS"); fi

tf() { # tf <args...>: terraform in the sandbox module, scrubbed environment, bounded.
  (cd "$SBI" && env -i PATH="$PATH" HOME="${HOME:-$WORK}" TMPDIR="$TMPDIR" TF_IN_AUTOMATION=1 CHECKPOINT_DISABLE=1 \
    timeout -k 5 300 terraform "$@")
}
tf init "${INIT_ARGS[@]}" > "$WORK/init.out" 2>&1
INIT_RC=$?
eq "terraform init -backend=false in the sandbox ($([[ "${INIT_ARGS[*]}" == *plugin-dir* ]] && echo local plugin dir || echo registry))" "$INIT_RC" 0
[[ "$INIT_RC" -eq 0 ]] || tail -20 "$WORK/init.out" >&2

# swap <holder> <fixture> <expected run names...>
swap() {
  local holder="$1" fixture="$2" changed rb rc r
  shift 2
  cp "$SBI/tunnel.tf" "$WORK/tunnel.before"
  sed -E 's/^(  jump_holder[ \t]*=[ \t]*)"(bastion|web-[0-9]+)"([ \t]*)$/\1"'"$holder"'"\3/' "$WORK/tunnel.before" > "$SBI/tunnel.tf"
  changed="$(diff "$WORK/tunnel.before" "$SBI/tunnel.tf" | grep -c '^>' || true)"
  eq "holder $holder: the rewrite changes exactly the one jump_holder line" "$changed" "$([[ "$holder" == "$REPO_HOLDER" ]] && echo 0 || echo 1)"
  rb="$(jump_holder_committed "$SB" 2>&1)"
  eq "holder $holder: jump_holder_committed reads the sandbox's rewritten value back" "$rb" "$holder"
  # A wrong readback already failed above; this holder's terraform rows are then missing, so the floor fires too.
  [[ "$rb" == "$holder" ]] || return
  rm -f "$SBI"/tests/*.tftest.hcl
  cat "$PREAMBLE" "$FIX/$fixture" > "$SBI/tests/$fixture"
  tf test -no-color > "$WORK/test-$holder.out" 2>&1
  rc=$?
  eq "holder $holder: terraform test over $fixture exits 0" "$rc" 0
  for r in "$@"; do
    eq "holder $holder: run \"$r\" passes" "$(grep -cE "^  run \"$r\"\.\.\. pass\$" "$WORK/test-$holder.out")" 1
  done
  eq "holder $holder: the summary counts exactly the $# fixture runs" "$(grep -E '^(Success|Failure)!' "$WORK/test-$holder.out")" "Success! $# passed, 0 failed."
  [[ "$rc" -eq 0 ]] || grep -E '^\s*run "|Error:|error_message|^  on |condition' "$WORK/test-$holder.out" | head -40 >&2
}

swap bastion holder-bastion.tftest.hcl holder_is_bastion origins_equal_the_lock accept_web2_and_bastion
swap web-2 holder-web2.tftest.hcl holder_is_web2 reject_web2_and_bastion_while_jump_on_web2 accept_web2_alone

# move <local>: the committed holder back, that origin's port rewritten, the origin fixture run.
move() {
  local rc r name="$1" key=web-1
  shift
  [[ "$name" == tunnel_origin_deploy_web_2 ]] && key=web-2
  cp "$DIR/tunnel.tf" "$WORK/tunnel.before"
  sed -E 's/^(  '"$name"'[ \t]*=[ \t]*"https:\/\/\$\{var\.web_hosts\["'"$key"'"\]\.private_ip\}):9443"$/\1:9001"/' "$WORK/tunnel.before" > "$SBI/tunnel.tf"
  eq "origin moved: the rewrite changes exactly the one $name line" "$(diff "$WORK/tunnel.before" "$SBI/tunnel.tf" | grep -c '^>' || true)" 1
  rm -f "$SBI"/tests/*.tftest.hcl
  { cat "$PREAMBLE"; sed "s/local\.tunnel_origin_deploy\b/local.$name/g" "$FIX/origin-moved.tftest.hcl"; } > "$SBI/tests/origin-moved.tftest.hcl"
  tf test -no-color > "$WORK/test-origin.out" 2>&1
  rc=$?
  eq "origin moved: terraform test over origin-moved.tftest.hcl exits 0" "$rc" 0
  for r in "$@"; do
    eq "origin moved: run \"$r\" passes" "$(grep -cE "^  run \"$r\"\.\.\. pass\$" "$WORK/test-origin.out")" 1
  done
  eq "origin moved: the summary counts exactly the $# fixture runs" "$(grep -E '^(Success|Failure)!' "$WORK/test-origin.out")" "Success! $# passed, 0 failed."
  [[ "$rc" -eq 0 ]] || grep -E '^\s*run "|Error:|error_message|^  on |condition' "$WORK/test-origin.out" | head -40 >&2
}
for origin in tunnel_origin_deploy tunnel_origin_deploy_web_1 tunnel_origin_deploy_web_2; do
  move "$origin" reject_moved_deploy_origin_with_bastion accept_moved_deploy_origin_without_bastion
done

eq "the repo's tunnel.tf is untouched (only the sandbox copy was rewritten)" "$(sha256sum "$DIR/tunnel.tf" | cut -d' ' -f1)" "$REPO_TUNNEL_SUM"

# Floor: 3 global rows + 2 holders x 7 (rewrite, readback, rc, 3 runs, summary) + 3 moved origins x 5 (rewrite, rc, 2 runs,
# summary) + the untouched row = 33.
SELFTEST_PASSES=1
MIN_ASSERTIONS=33
if [[ $((passes + fails - SELFTEST_PASSES)) -lt "$MIN_ASSERTIONS" ]]; then
  printf 'bastion-origins-holder-swap: FAIL (only %d assertions ran; floor %d)\n' "$((passes + fails - SELFTEST_PASSES))" "$MIN_ASSERTIONS" >&2
  exit 1
fi
if [[ $((passes + fails - 1)) -ne "$cases" ]]; then
  printf 'bastion-origins-holder-swap: FAIL (verdicts %d != cases %d: an assertion lost its verdict)\n' "$((passes + fails - 1))" "$cases" >&2
  exit 1
fi
printf 'bastion-origins-holder-swap: %d passed, %d failed (%d assertions)\n' "$((passes - 1))" "$fails" "$cases"
[[ "$fails" -eq 0 ]]
