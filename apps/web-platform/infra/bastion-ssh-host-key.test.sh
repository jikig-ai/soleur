#!/usr/bin/env bash
# bastion-ssh-host-key.test.sh — the committed bastion host-key pin (#12867 J-a, F5, Guard 3).
#
# PROPERTY. apps/web-platform/infra/bastion-ssh-host-key.pub holds `#` header lines and exactly one ED25519 key line
# with no comment, and `ssh-keygen -lf` of that line prints the PUBLISHED fingerprint below. The published value comes
# from outside the commit (#12867 comment 7485856633: replace run 47843776211's record_pin notice, server 179411088,
# 2026-12-07T14:51Z), so one diff cannot move both the key and its witness unseen.
#
# RED BY DESIGN until the capture (the T2 hold): the draft pin carries the header only, so the committed-pin row fails
# with "no key line". Do not "fix" it with a synthesized key line: run scripts/capture-bastion-host-key.sh.
#
# The other rows (green on the draft):
#   * twins: the bastion.tf pin regex equals write-known-hosts.sh's ssh-ed25519 arm, and the precondition compares the
#     pinned line with trimspace(public_key_openssh) (Guard 3 mutation 4 reds that row);
#   * the verdict function, driven through synthesized pins (keys generated here with ssh-keygen) and through the
#     committed tftest fixtures: each Guard 3 mutation (a different key, two key lines, a trailing comment, a
#     substituted key) is a row that must come out red;
#   * the constants this suite and the tftest repeat are cross-checked against their defining files.
#
# ANTI-VACUITY. `cases` moves at the call site of every assertion helper; the floor and the passes+fails==cases
# identity are checked with printf + exit 1, never through fail().
set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../../.." && pwd)"
PIN="$DIR/bastion-ssh-host-key.pub"
BTF="$DIR/bastion.tf"
WRITER="$ROOT/.github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh"
TFTEST="$DIR/tests/jump-holder-role.tftest.hcl"
FIX="$DIR/tests/fixtures"
# The published fingerprint (source: #12867 comment 7485856633). Cross-checked below against the bastion birth record.
FP_PUBLISHED='SHA256:13Vgres8zzS7Zo0Kcz+m+ZUUlFBjFKAZWYDsGrpbwhU'

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '[FAIL] %s\n' "$1" >&2; }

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
for f in "$PIN" "$BTF" "$WRITER" "$TFTEST" "$FIX/bastion-pin-match.pub" "$FIX/bastion-pin-other.pub" \
  "$FIX/bastion-pin-two-keys.pub" "$FIX/bastion-pin-trailing-comment.pub" "$FIX/bastion-pin-header-only.pub"; do
  [[ -f "$f" ]] || harness "missing $f"
done
command -v ssh-keygen >/dev/null 2>&1 || harness "ssh-keygen is required (the fingerprint row is the property)"
W="$(mktemp -d "${TMPDIR}/bastion-pin-test.XXXXXXXX")" || harness "mktemp failed"
trap 'rm -rf "${W:?}"' EXIT

# ── Twins ──────────────────────────────────────────────────────────────────────────────────────────────────────
# The writer's ED25519 arm (`RE='^ssh-ed25519 ...$'` after the `ssh-ed25519\ *)` case label).
RE_WRITER="$(awk '/^[[:space:]]*ssh-ed25519\\ \*\)/{f=1} f && /^[[:space:]]*RE=/{print; exit}' "$WRITER" | sed -E "s/^[[:space:]]*RE='(.*)'[[:space:]]*\$/\\1/")"
PIN_LINE="$(grep -E '^[[:space:]]*bastion_pinned_host_key[[:space:]]*=' "$BTF")"
RE_TF="$(grep -oE 'regexall\("\(\?m\)\^ssh-ed25519 [^"]*"' <<<"$PIN_LINE" | sed -E 's/^regexall\("\(\?m\)//; s/"$//')"
ok "twin: write-known-hosts.sh has an ssh-ed25519 arm regex [$RE_WRITER]" "$([[ "$RE_WRITER" == '^ssh-ed25519 '* ]]; echo $?)"
eq "twin: bastion.tf's pinned-key regex equals write-known-hosts.sh's ssh-ed25519 arm" "$RE_TF" "$RE_WRITER"
eq "twin: bastion.tf defines local.bastion_pinned_host_key once" "$(printf '%s\n' "$PIN_LINE" | grep -c .)" 1
ok "twin: the pinned-key local reads var.bastion_pin_path inside the module" \
  "$([[ "$(grep -oF 'file("${path.module}/${var.bastion_pin_path}")' <<<"$PIN_LINE" | wc -l)" -eq 2 ]]; echo $?)"

# precondition_rows <bastion.tf>: how many preconditions of hcloud_server.bastion compare the pin with the Terraform key.
COND_RE='^[[:space:]]*condition[[:space:]]*=[[:space:]]*local\.bastion_pinned_host_key == trimspace\(tls_private_key\.bastion_host_ssh\.public_key_openssh\)[[:space:]]*$'
precondition_rows() { awk '/^resource "hcloud_server" "bastion" \{/,/^\}/' "$1" | grep -cE "$COND_RE"; }
eq "precondition: hcloud_server.bastion compares the pinned line with trimspace(public_key_openssh), once" "$(precondition_rows "$BTF")" 1
MSG="$(awk '/^resource "hcloud_server" "bastion" \{/,/^\}/' "$BTF" | grep -A1 -E "$COND_RE" | grep -E '^[[:space:]]*error_message' )"
ok "precondition: the message names the capture script and interpolates nothing (it never prints a key)" \
  "$([[ "$MSG" == *'scripts/capture-bastion-host-key.sh --expect-fingerprint'* && "$MSG" != *'${'* ]]; echo $?)"
# Guard 3 mutation 4: the condition replaced by `true`.
sed -E 's/^([[:space:]]*condition[[:space:]]*=[[:space:]]*)local\.bastion_pinned_host_key == trimspace\(tls_private_key\.bastion_host_ssh\.public_key_openssh\)/\1true/' "$BTF" >"$W/m4.tf"
ok "mutation 4 (the condition becomes true): landed, and the precondition row goes red" \
  "$(! cmp -s "$BTF" "$W/m4.tf" && [[ "$(precondition_rows "$W/m4.tf")" -eq 0 ]]; echo $?)"

# ── The verdict ────────────────────────────────────────────────────────────────────────────────────────────────
# pin_verdict <pin-file> <expected-fingerprint> -> "ok" or the first refusal: no key line | key count N | key shape |
# fingerprint <fp> is not the published one. Key lines are what write-known-hosts.sh counts (not blank, not `#`).
pin_verdict() {
  local lines n line fp
  lines="$(awk '{ gsub(/\r/, "") } /^[[:space:]]*(#|$)/ { next } { print }' "$1")"
  if [[ -z "$lines" ]]; then n=0; else n="$(grep -c '' <<<"$lines")"; fi
  if [[ "$n" -eq 0 ]]; then printf 'no key line'; return; fi
  if [[ "$n" -ne 1 ]]; then printf 'key count %s' "$n"; return; fi
  line="$lines"
  [[ $line =~ $RE_WRITER ]] || { printf 'key shape'; return; }
  fp="$(printf '%s\n' "$line" | ssh-keygen -lf - 2>/dev/null | awk '{ print $2 }')"
  [[ "$fp" == "$2" ]] || { printf 'fingerprint %s is not the published one' "${fp:-<none>}"; return; }
  printf 'ok'
}
[[ -n "$RE_WRITER" ]] || harness "the writer's ssh-ed25519 regex was not found; every verdict below would be vacuous"

# Synthesized keys, generated here and discarded with the scratch dir.
ssh-keygen -q -t ed25519 -N '' -C '' -f "$W/a" >/dev/null || harness "ssh-keygen failed"
ssh-keygen -q -t ed25519 -N '' -C '' -f "$W/b" >/dev/null || harness "ssh-keygen failed"
ssh-keygen -q -t ecdsa -b 256 -N '' -C '' -f "$W/e" >/dev/null || harness "ssh-keygen failed"
KA="$(cut -d' ' -f1,2 "$W/a.pub")"; KB="$(cut -d' ' -f1,2 "$W/b.pub")"; KE="$(cut -d' ' -f1,2 "$W/e.pub")"
FPA="$(ssh-keygen -lf "$W/a.pub" | awk '{ print $2 }')"
HDR=$'# a synthesized pin\n# second header line\n'
printf '%s%s\n# trailing header\n' "$HDR" "$KA" >"$W/match.pub"
printf '%s%s\n' "$HDR" "$KB" >"$W/other.pub"
printf '%s%s\n%s\n' "$HDR" "$KA" "$KB" >"$W/two.pub"
printf '%s%s synthesized@fixture\n' "$HDR" "$KA" >"$W/comment.pub"
printf '%s' "$HDR" >"$W/header.pub"
printf '%s%s\n' "$HDR" "$KE" >"$W/ecdsa.pub"
printf '%s  %s\n' "$HDR" "$KA" >"$W/indent.pub"
eq "verdict Must-PASS: the matching key with extra header lines" "$(pin_verdict "$W/match.pub" "$FPA")" ok
eq "verdict mutation 1: a different valid ED25519 key" "$(pin_verdict "$W/other.pub" "$FPA")" "fingerprint $(ssh-keygen -lf "$W/b.pub" | awk '{ print $2 }') is not the published one"
eq "verdict mutation 2: a compliant key line, then a second key line" "$(pin_verdict "$W/two.pub" "$FPA")" "key count 2"
eq "verdict mutation 3: a key line with a trailing comment" "$(pin_verdict "$W/comment.pub" "$FPA")" "key shape"
eq "verdict: an ECDSA key line is not an ED25519 pin" "$(pin_verdict "$W/ecdsa.pub" "$FPA")" "key shape"
eq "verdict: an indented key line is refused (no leading whitespace)" "$(pin_verdict "$W/indent.pub" "$FPA")" "key shape"
eq "verdict: the header-only shape is 'no key line'" "$(pin_verdict "$W/header.pub" "$FPA")" "no key line"
# Guard 3 mutation 5: the committed key line substituted with another valid key. Keep only the committed header
# (comment and blank lines), then add the other key: appending to the pin passed only while it was header-only, and
# after the T2 capture it read as "key count 2" instead of the fingerprint row this mutation exists to exercise.
grep -E '^(#|[[:space:]]*$)' "$PIN" >"$W/substituted.pub" || true; printf '%s\n' "$KA" >>"$W/substituted.pub"
eq "verdict mutation 5: the committed pin with a substituted valid key fails the published-fingerprint row" \
  "$(pin_verdict "$W/substituted.pub" "$FP_PUBLISHED")" "fingerprint $FPA is not the published one"

# The committed tftest fixtures are synthesized pins of the same shapes; the tftest's override key is the match fixture's.
FIX_KEY="$(awk '!/^#/ && NF' "$FIX/bastion-pin-match.pub")"
FIX_FP="$(printf '%s\n' "$FIX_KEY" | ssh-keygen -lf - 2>/dev/null | awk '{ print $2 }')"
eq "fixtures: bastion-pin-match.pub passes the verdict against its own fingerprint" "$(pin_verdict "$FIX/bastion-pin-match.pub" "$FIX_FP")" ok
ok "fixtures: bastion-pin-other.pub is a different valid key" "$([[ "$(pin_verdict "$FIX/bastion-pin-other.pub" "$FIX_FP")" == "fingerprint SHA256:"*" is not the published one" ]]; echo $?)"
eq "fixtures: bastion-pin-two-keys.pub holds two key lines" "$(pin_verdict "$FIX/bastion-pin-two-keys.pub" "$FIX_FP")" "key count 2"
eq "fixtures: bastion-pin-trailing-comment.pub has a mis-shaped key line" "$(pin_verdict "$FIX/bastion-pin-trailing-comment.pub" "$FIX_FP")" "key shape"
eq "fixtures: bastion-pin-header-only.pub holds no key line" "$(pin_verdict "$FIX/bastion-pin-header-only.pub" "$FIX_FP")" "no key line"
ok "fixtures: no fixture key is the published bastion key" \
  "$(r=0; for f in "$FIX"/bastion-pin-*.pub; do [[ "$(pin_verdict "$f" "$FP_PUBLISHED")" == ok ]] && r=1; done; echo "$r")"
OVR_KEY="$(grep -E '^[[:space:]]*public_key_openssh[[:space:]]*=' "$TFTEST" | sed -E 's/^[^"]*"//; s/\\n"[[:space:]]*$//')"
eq "fixtures: the tftest's tls override key equals bastion-pin-match.pub's key line" "$OVR_KEY" "$FIX_KEY"
# Guard 3 run order on 1.10.5 (CTO CI-1, #13782): a seed apply of tls_private_key.bastion_host_ssh precedes the first
# run that expects hcloud_server.bastion to fail, which plans the other-key fixture against the seeded key.
SEED_BEFORE_PIN="$(awk '/^run "/{r=$0; body=""} {body=body"\n"$0} /^}/{ if (body ~ /expect_failures = \[hcloud_server\.bastion\]/) { print seen_seed "|" body; exit } if (body ~ /command = apply/ && body ~ /tls_private_key\.bastion_host_ssh/ && body !~ /hcloud_server\.bastion/) seen_seed=1 }' "$TFTEST")"
ok "tftest: a seed apply of tls_private_key.bastion_host_ssh precedes the first bastion-failure plan on the other-key fixture" \
  "$([[ "$SEED_BEFORE_PIN" == 1'|'* && "$SEED_BEFORE_PIN" == *'command = plan'* && "$SEED_BEFORE_PIN" == *'tests/fixtures/bastion-pin-other.pub'* ]]; echo $?)"

# ── Constants against their defining sources ──────────────────────────────────────────────────────────────────
BIP="$(grep -E '^[[:space:]]*bastion_private_ip[[:space:]]*=[[:space:]]*"' "$BTF" | sed -E 's/.*"([^"]+)".*/\1/')"
eq "constant: bastion.tf's local.bastion_private_ip literal is 10.0.1.70 (the address the birth record names)" "$BIP" "10.0.1.70"
BIRTH="$(cd "$ROOT" && git grep -h -F "$FP_PUBLISHED" -- 'knowledge-base/project/plans/archive/*bastion*' 2>/dev/null | grep -F "$BIP" | head -1)"
ok "constant: the published fingerprint is the one the archived bastion birth record pins beside $BIP" "$([[ -n "$BIRTH" ]]; echo $?)"
ok "constant: the published fingerprint is a SHA256 fingerprint (43 base64 characters)" "$([[ "$FP_PUBLISHED" =~ ^SHA256:[A-Za-z0-9+/]{43}$ ]]; echo $?)"

# ── The committed pin header ──────────────────────────────────────────────────────────────────────────────────
HEADER="$(grep -E '^#' "$PIN")"
ok "header: names ADR-327, the capture script and the fingerprint source comment" \
  "$([[ "$HEADER" == *ADR-327* && "$HEADER" == *scripts/capture-bastion-host-key.sh* && "$HEADER" == *7485856633* ]]; echo $?)"
ok "header: holds no fingerprint (the test computes it)" "$(! grep -qE 'SHA256:' <<<"$HEADER"; echo $?)"
ok "header: every non-key line is a comment or blank" "$(! grep -q . < <(awk '!/^#/ && NF && !/^ssh-ed25519 /' "$PIN"); echo $?)"

# ── THE PROPERTY: the committed pin (red with "no key line" until the capture) ───────────────────────────────
V="$(pin_verdict "$PIN" "$FP_PUBLISHED")"
eq "committed pin: exactly one ED25519 key line whose fingerprint is the published $FP_PUBLISHED" "$V" ok

# ── Anti-vacuity floor ───────────────────────────────────────────────────────────────────────────────────────────
MIN_CASES=30
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'bastion-ssh-host-key: FAIL (only %d assertions ran; floor %d - the suite may have been truncated)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf 'bastion-ssh-host-key: FAIL (passes %d + fails %d != cases %d - a helper stopped counting)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'bastion-ssh-host-key: FAIL (%d assertions, %d failed)\n' "$cases" "$fails" >&2
  exit 1
fi
printf 'bastion-ssh-host-key: PASS (%d assertions, 0 failed)\n' "$cases"
