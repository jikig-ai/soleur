#!/usr/bin/env bash
# cf-access-deploy-token-mint.test.sh: battery for scripts/cf-access-deploy-token-mint.sh (#12931,
# de-shaped for #9294: the only holders are the two surviving Tier-B Doppler copies).
#
# HARNESS. curl, doppler and gh are PATH stubs over a per-case store. Each refuses any argv it does not
# model (exit 64, refused.log), so an unexpected read (CF_API_TOKEN, say) or write fails the row. Every
# credential is synthesized, including an RSA key generated here. The no-secret assertion reads the
# script's output and every recorded argv of every run.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
SUT="$HERE/scripts/cf-access-deploy-token-mint.sh"
[[ -f "$SUT" ]] || { printf '[FATAL] script under test missing: %s\n' "$SUT" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { printf '[FATAL] jq is required\n' >&2; exit 2; }
command -v openssl >/dev/null 2>&1 || { printf '[FATAL] openssl is required\n' >&2; exit 2; }

SBX="$(mktemp -d -t cf-mint.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 2; }
trap 'rm -rf -- "$SBX"' EXIT INT TERM HUP
TREE="$SBX/tree"
mkdir -p "$SBX/bin" "$SBX/runs" "$TREE/apps/web-platform/infra/scripts" "$TREE/scripts/lib" || exit 2
ln -s "$REPO/scripts/lib/bearer-curl.sh" "$TREE/scripts/lib/bearer-curl.sh" || exit 2
ln -s "$REPO/scripts/lib/doppler-read.sh" "$TREE/scripts/lib/doppler-read.sh" || exit 2
cp "$SUT" "$TREE/apps/web-platform/infra/scripts/mint.sh" || exit 2
MINT="$TREE/apps/web-platform/infra/scripts/mint.sh"

NA=66d4f93f7397f196544e9fe84c3557c2
UUID=11111111-2222-4333-8444-555555555555
export S_MINT="synthetic-mint-token-value" S_ID="synthclientid0123456789.access" S_SECRET="synthclientsecret0123456789abcdef"

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
no() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; if [[ -n "${D:-}" && -f "$D/out" ]]; then sed 's/^/    /' "$D/out" | tail -n 10; fi; }
check() { if [[ "$1" -eq 0 ]]; then ok "$2"; else no "$2"; fi; }
_p=$PASS; _f=$FAIL; ok "instrument probe" >/dev/null; no "instrument probe" >/dev/null
if [[ "$PASS" -ne $((_p + 1)) || "$FAIL" -ne $((_f + 1)) ]]; then printf '[FATAL] instrument\n' >&2; exit 2; fi
PASS=$_p; FAIL=$_f

cat >"$SBX/bin/doppler" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
D="${STUB_DIR:?}"
v=""
if [[ " $* " == *" secrets set "* ]]; then v="$(cat)"; fi
no() { printf 'doppler %s\n' "$*" >>"$D/refused.log"; exit 64; }
printf 'doppler %s\n' "$*" >>"$D/argv.log"
key() { printf '%s/store/%s__%s__%s' "$D" "$1" "$2" "$3"; }
if [[ $# -eq 7 && "$1 $2 $3 $4 $6" == "secrets --only-names --json -p -c" ]]; then
  [[ ! -f "$D/nolist.$5.$7" ]] || exit 1
  ( shopt -s nullglob; for f in "$D/store/${5}__${7}__"*; do printf '%s\n' "${f##*__}"; done ) | jq -Rn '[inputs | {(.): {}}] | add // {}'
  exit 0
fi
if [[ $# -eq 9 && "$1 $2 $4 $5 $6 $8" == "secrets get --plain --raw -p -c" ]]; then
  case "$7/$9/$3" in
    soleur/prd_terraform/CF_API_TOKEN_ACCESS_MINT|soleur/prd_terraform/CF_API_TOKEN_ACCESS_MINT_NEXT|*/CF_ACCESS_CLIENT_ID|*/CF_ACCESS_CLIENT_SECRET) ;;
    *) no "$@" ;;
  esac
  f="$(key "$7" "$9" "$3")"
  printf '%s %s %s\n' "$7" "$9" "$3" >>"$D/reads.log"
  [[ -f "$f" ]] || exit 1
  cat "$f"; printf '\n'; exit 0
fi
if [[ $# -eq 9 && "$1 $2 $4 $5 $6 $8" == "secrets set --silent --no-interactive -p -c" ]]; then
  case "$3" in CF_ACCESS_CLIENT_ID|CF_ACCESS_CLIENT_SECRET) ;; *) no "$@" ;; esac
  [[ ! -f "$D/setfail.$7.$9.$3" ]] || exit 1
  if [[ -f "$D/corrupt.$7.$9.$3" ]]; then v="corrupted-value"; fi
  printf '%s' "$v" >"$(key "$7" "$9" "$3")"
  printf '%s %s %s\n' "$7" "$9" "$3" >>"$D/writes.log"
  exit 0
fi
no "$@"
STUB
cat >"$SBX/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >>"${STUB_DIR:?}/refused.log"
exit 64
STUB
cat >"$SBX/bin/curl" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
D="${STUB_DIR:?}"
no() { printf 'curl %s\n' "$*" >>"$D/refused.log"; exit 64; }
method=GET; url=""; cfg=0; data=""; prev=""
for a in "$@"; do
  case "$prev" in -X) method="$a" ;; -d) data="$a" ;; --config) [[ "$a" == - ]] && cfg=1 ;; esac
  [[ "$a" == https://* ]] && url="$a"
  prev="$a"
done
printf 'curl %s\n' "$*" >>"$D/argv.log"
[[ "$cfg" -eq 1 ]] || no "$@"
hdr="$(cat)"
printf '%s %s\n' "$method" "$url" >>"$D/calls.log"
reply() { if [[ -f "$D/reply.$1" ]]; then cat "$D/reply.$1"; else printf '%s\n%s' "$2" "$3"; fi; exit 0; }
CF=https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/access/service_tokens
case "$method $url" in
  "GET $CF?per_page=100")
    [[ "$hdr" == "header = \"Authorization: Bearer $S_MINT\"" ]] || no "(not the mint token)"
    reply cflist '{"success":true,"result":[{"id":"99999999-2222-4333-8444-555555555555","name":"unrelated"}],"result_info":{"total_count":1}}' 200 ;;
  "POST $CF")
    [[ "$hdr" == "header = \"Authorization: Bearer $S_MINT\"" ]] || no "(not the mint token)"
    jq -e '. == {name:"github-actions-deploy",duration:"8760h"}' <<<"$data" >/dev/null || no "(bad mint body)"
    reply cfmint "$(jq -nc --arg i "$S_ID" --arg s "$S_SECRET" '{success:true,result:{id:"11111111-2222-4333-8444-555555555555",name:"github-actions-deploy",client_id:$i,client_secret:$s}}')" 200 ;;
  *) no "$@" ;;
esac
STUB
chmod +x "$SBX/bin/"*

CASE_N=0
new_case() {
  CASE_N=$((CASE_N + 1))
  D="$SBX/runs/$CASE_N-${1//[^A-Za-z0-9_-]/_}"
  mkdir -p "$D/store" "$D/ghsec" || exit 2
  : >"$D/argv.log"; : >"$D/calls.log"; : >"$D/writes.log"
  put soleur prd_terraform CF_API_TOKEN_ACCESS_MINT "$S_MINT"
  put soleur-infra-privileged prd CF_ACCESS_CLIENT_ID old-id
  put soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET old-secret
  put soleur-deploy-channel prd CF_ACCESS_CLIENT_ID old-id
  put soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET old-secret
  put soleur prd SOME_OTHER_KEY x
  put soleur dev SOME_OTHER_KEY x
}
put() { printf '%s' "$4" >"$D/store/${1}__${2}__${3}"; } # defined after new_case binds D
run() { env -u GH_TOKEN -u GITHUB_TOKEN PATH="$SBX/bin:$PATH" STUB_DIR="$D" bash "$MINT" "$@" >"$D/out" 2>&1; RC=$?; }
has() { grep -qF -- "$1" "$D/out"; }
n_writes() { grep -c . "$D/writes.log"; }
minted() { grep -c "^POST https://api.cloudflare.com" "$D/calls.log"; }
val() { cat "$D/store/${1}__${2}__${3}" 2>/dev/null; }

printf '\n[dry run]\n'
new_case dry; run
r=1; [[ "$RC" -eq 0 ]] && has 'verdict=dry-run' && [[ "$(minted)" -eq 0 && "$(n_writes)" -eq 0 ]] && r=0
check "$r" "the default is a dry run: no mint and no write"
r=1; has 'holder=soleur-infra-privileged/prd' && has 'holder=soleur-deploy-channel/prd' && ! has 'holder=soleur/prd_terraform' && ! has 'holder=github:' && r=0
check "$r" "the dry run names exactly the two surviving Tier-B holders"
r=1; ! grep -q 'api.github.com' "$D/calls.log" && r=0
check "$r" "the dry run uses no GitHub API path"

printf '\n[apply]\n'
new_case apply; run --apply
r=1; [[ "$RC" -eq 0 ]] && has "verdict=ok token_id=$UUID" && r=0
check "$r" "--apply mints and prints the token UUID"
r=1
for h in "soleur-infra-privileged prd" "soleur-deploy-channel prd"; do
  # shellcheck disable=SC2086 # two words: project and config
  [[ "$(val $h CF_ACCESS_CLIENT_ID)" == "$S_ID" && "$(val $h CF_ACCESS_CLIENT_SECRET)" == "$S_SECRET" ]] || r=2
done
[[ "$r" -eq 1 ]] && r=0
check "$r" "both surviving Tier-B Doppler holders hold the new pair, byte-exact"
r=1; [[ ! -e "$D/ghval.CF_ACCESS_CLIENT_ID" && ! -e "$D/ghval.CF_ACCESS_CLIENT_SECRET" ]] && r=0
check "$r" "the GitHub repository secrets are not written"
r=1; [[ "$(n_writes)" -eq 4 ]] && r=0
check "$r" "exactly four writes (two Tier-B Doppler holders, two names each)"
r=1; [[ ! -e "$D/store/soleur__prd__CF_ACCESS_CLIENT_ID" && ! -e "$D/store/soleur__dev__CF_ACCESS_CLIENT_ID" ]] && r=0
check "$r" "a config holding neither name is not written"
r=1; [[ "$(grep -c 'verify=digest' "$D/out")" -eq 4 && "$(grep -c 'verify=updated_at' "$D/out")" -eq 0 ]] && r=0
check "$r" "each Tier-B Doppler write is verified by digest; no GitHub write exists"
r=1; ! grep -q 'secret set .*--body' "$D/argv.log" && ! grep -q 'secrets set .*--value' "$D/argv.log" && r=0
check "$r" "no value is passed by flag to gh or doppler"

new_case legacy; put soleur prd_terraform CF_ACCESS_CLIENT_ID old-id; put soleur prd_terraform CF_ACCESS_CLIENT_SECRET old-secret; run --apply
r=1; [[ "$RC" -eq 0 && "$(val soleur prd_terraform CF_ACCESS_CLIENT_SECRET)" == "old-secret" && "$(n_writes)" -eq 4 ]] && r=0
check "$r" "a legacy prd_terraform copy is never rewritten"
new_case next; rm "$D/store/soleur__prd_terraform__CF_API_TOKEN_ACCESS_MINT"; put soleur prd_terraform CF_API_TOKEN_ACCESS_MINT_NEXT "$S_MINT"; run --apply
r=1; [[ "$RC" -eq 0 ]] && has "verdict=ok token_id=$UUID" && r=0
check "$r" "the mint token staged as _NEXT (the Phase 0 hand-off) is used"

printf '\n[refused before the mint]\n'
refused_clean() { [[ "$RC" -eq 1 && "$(minted)" -eq 0 && "$(n_writes)" -eq 0 ]] && has "verdict=refuse reason=$1"; }
new_case no-mint; rm "$D/store/soleur__prd_terraform__CF_API_TOKEN_ACCESS_MINT"; run --apply
refused_clean mint-token-missing; check "$?" "no mint token -> refused"
new_case both-mint; put soleur prd_terraform CF_API_TOKEN_ACCESS_MINT_NEXT other; run --apply
refused_clean mint-token-ambiguous; check "$?" "both the key and its _NEXT -> refused"
new_case nolist-tf; : >"$D/nolist.soleur.prd_terraform"; run --apply
refused_clean holders-unreadable; check "$?" "an unreadable prd_terraform names listing -> refused before the mint"
new_case nolist-deploy; : >"$D/nolist.soleur-deploy-channel.prd"; run --apply
refused_clean holders-unreadable; check "$?" "an unreadable deploy-channel holder -> refused before the mint"
new_case nolist-req; : >"$D/nolist.soleur-infra-privileged.prd"; run --apply
refused_clean holders-unreadable; check "$?" "an unreadable required holder -> refused"
new_case exists; printf '%s\n200' '{"success":true,"result":[{"id":"aaaaaaaa-2222-4333-8444-555555555555","name":"github-actions-deploy"}],"result_info":{"total_count":1}}' >"$D/reply.cflist"; run --apply
refused_clean token-exists; check "$?" "a token of that name already exists -> refused"
r=1; has 'id=aaaaaaaa-2222-4333-8444-555555555555' && r=0; check "$r" "the refusal names the existing token's UUID"
new_case trunc; printf '%s\n200' '{"success":true,"result":[],"result_info":{"total_count":101}}' >"$D/reply.cflist"; run --apply
refused_clean token-list-truncated; check "$?" "a truncated token list -> refused (absence not proven)"
new_case cflist403; printf '%s\n403' '{"success":false}' >"$D/reply.cflist"; run --apply
refused_clean token-list-unreadable; check "$?" "the mint token cannot list service tokens -> refused"
printf '\n[the mint itself]\n'
new_case post500; printf '%s\n500' '{"success":false}' >"$D/reply.cfmint"; run --apply
r=1; [[ "$RC" -eq 1 && "$(n_writes)" -eq 0 ]] && has 'verdict=refuse reason=mint-failed' && r=0
check "$r" "the mint POST fails -> refused, nothing written"
new_case post-noid; printf '%s\n200' "$(jq -nc --arg i "$S_ID" --arg s "$S_SECRET" '{success:true,result:{name:"github-actions-deploy",client_id:$i,client_secret:$s}}')" >"$D/reply.cfmint"; run --apply
r=1; [[ "$RC" -eq 1 && "$(n_writes)" -eq 0 ]] && has 'reason=mint-response-invalid' && ! grep -qF -- "$S_SECRET" "$D/out" && r=0
check "$r" "a mint response with no UUID -> refused, nothing written, no value printed"
new_case post-nosecret; printf '%s\n200' "$(jq -nc --arg i "$S_ID" '{success:true,result:{id:"11111111-2222-4333-8444-555555555555",name:"github-actions-deploy",client_id:$i}}')" >"$D/reply.cfmint"; run --apply
r=1; [[ "$RC" -eq 1 && "$(n_writes)" -eq 0 ]] && has 'reason=mint-response-invalid' && has "token_id=$UUID" && r=0
check "$r" "a mint response with no secret -> refused, and the orphan token's UUID is named"

printf '\n[partial failure] names exactly what was written\n'
W1='soleur-infra-privileged/prd:CF_ACCESS_CLIENT_ID'; W2='soleur-infra-privileged/prd:CF_ACCESS_CLIENT_SECRET'
W3='soleur-deploy-channel/prd:CF_ACCESS_CLIENT_ID'; W4='soleur-deploy-channel/prd:CF_ACCESS_CLIENT_SECRET'
new_case part-set; : >"$D/setfail.soleur-deploy-channel.prd.CF_ACCESS_CLIENT_ID"; run --apply
r=1; [[ "$RC" -eq 1 ]] && has "verdict=partial action=first-mint token_id=$UUID written=$W1,$W2 failed=$W3 not_attempted=$W4" && r=0
check "$r" "a refused Doppler write: the first-mint partial line carries action=first-mint and the written, failed and not-attempted holders are exact"
new_case part-digest; : >"$D/corrupt.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 ]] && has "written=$W1 failed=$W2 not_attempted=$W3,$W4" && has 'cause=digest-mismatch' && r=0
check "$r" "a Doppler read-back whose digest differs stops the run at that holder"
r=1; has 'delete token' && has "$UUID" && r=0
check "$r" "the partial failure says how to recover (delete the token, re-run)"
# #13382 review: the corrupt fixture above only ever hit the privileged holder, so a mismatch ignored for the
# deploy-channel holder alone stayed green. The #13187 holder must be compared too.
new_case part-digest-deploy; : >"$D/corrupt.soleur-deploy-channel.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 ]] && has "written=$W1,$W2,$W3 failed=$W4 not_attempted=" && has 'cause=digest-mismatch' && r=0
check "$r" "a corrupted deploy-channel read-back (#13187 holder) stops the run at that holder too"
# ...and each read-back reads the holder it just wrote: a read-back from the privileged copy would compare a value
# with itself and never see the deploy-channel write.
new_case readback-target; run --apply
r=1; [[ "$RC" -eq 0 && -s "$D/reads.log" ]] && r=0
while read -r wp wc wk; do grep -qx "$wp $wc $wk" "$D/reads.log" || r=1; done <"$D/writes.log"
[[ "$(grep -c '^soleur-deploy-channel prd CF_ACCESS_CLIENT_' "$D/reads.log")" -ge 2 ]] || r=1
check "$r" "every holder written is read back from that same holder (deploy-channel included)"

printf '\n[inputs]\n'
new_case badarg; run --force
r=1; [[ "$RC" -eq 2 && ! -s "$D/calls.log" && "$(n_writes)" -eq 0 ]] && r=0
check "$r" "an unknown argument exits 2 and touches nothing"
new_case ci-ssh-first-mint; run --target ci-ssh
r=1; [[ "$RC" -eq 2 && ! -s "$D/calls.log" && "$(n_writes)" -eq 0 ]] && r=0
check "$r" "--target ci-ssh without --rotate-secret exits 2 (refuses unused first-mint path)"
new_case ci-ssh-first-mint-apply; run --target=ci-ssh --apply
r=1; [[ "$RC" -eq 2 && ! -s "$D/calls.log" && "$(n_writes)" -eq 0 ]] && r=0
check "$r" "--target=ci-ssh --apply without --rotate-secret exits 2 and touches nothing"
new_case bad-target; run --target unknown
r=1; [[ "$RC" -eq 2 && ! -s "$D/calls.log" && "$(n_writes)" -eq 0 ]] && r=0
check "$r" "an unknown --target value exits 2 and touches nothing"
new_case explicit-deploy-dry; run --target deploy
r=1; [[ "$RC" -eq 0 ]] && has 'verdict=dry-run action=first-mint holders=2' && [[ "$(minted)" -eq 0 && "$(n_writes)" -eq 0 ]] && r=0
check "$r" "explicit --target deploy matches default dry-run behavior"
new_case xtrace
env PATH="$SBX/bin:$PATH" STUB_DIR="$D" bash -x "$MINT" --apply >"$D/out" 2>&1; RC=$?
r=1; [[ "$RC" -eq 78 && ! -s "$D/argv.log" ]] && r=0
check "$r" "xtrace refuses (78) before any call"

printf '\n[readers] the deploy pair in GitHub workflows\n'
# #13006 (#9294 PR-B, acceptance criterion 1) moved every reader of the pair off the repository secrets onto the
# infra-credentials Doppler loader, so no workflow reads the repository secret pair. Readers that
# load soleur-infra-privileged (apply-deploy-pipeline-fix, apply-web-platform-infra, git-data-cutover) or
# soleur-deploy-channel/prd read a holder this script writes (#13187). These rows pin the reader topology per workflow file.
D=""  # no case directory: a FAIL here must not print the previous case's output (see no())
WF="$REPO/.github/workflows"
# Any repository-secret bind of the pair, in either expression form, in any workflow or composite action.
binds="$(grep -rlsE --include='*.yml' --include='*.yaml' \
  "secrets([.]|\[[[:space:]]*['\"])CF_ACCESS_CLIENT_(ID|SECRET)" "$WF" "$REPO/.github/actions" | sort)"
r=1; [[ -z "$binds" ]] && r=0
check "$r" "no workflow or action binds the repository secret pair (every reader moved to the infra-credentials loader, #13006)${binds:+ (binds:${binds//$'\n'/ })}"
readers="$(grep -lE 'CF_ACCESS_CLIENT_ID|bash[[:space:]]+\.github/actions/dispatch-web-redeploy/track\.sh|uses:[[:space:]]*\./\.github/actions/dispatch-web-redeploy' "$WF"/*.yml | sort)"
noload=""
while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  grep -qE '^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*\./\.github/actions/infra-credentials[[:space:]]*$' "$f" || noload+=" ${f##*/}"
done <<<"$readers"
r=1; [[ -n "$readers" && -z "$noload" && "$(grep -c . <<<"$readers")" -ge 8 ]] && r=0
check "$r" "every workflow reading the pair (directly or via dispatch-web-redeploy) loads it through infra-credentials, at least 8 (readers: $(grep -c . <<<"$readers"))${noload:+ (no loader:$noload)}"

printf '\n[no secret anywhere]\n'
leaks=""
for d in "$SBX"/runs/*/; do
  for v in "$S_MINT" "$S_ID" "$S_SECRET"; do
    if grep -qF -- "$v" "$d/out" "$d/argv.log" 2>/dev/null; then leaks+=" ${d%/}"; break; fi
  done
done
r=1; [[ -z "$leaks" ]] && r=0
check "$r" "no credential value in the output or any recorded argv of any run${leaks:+ (leaked in:${leaks##*/})}"
bad=""
for d in "$SBX"/runs/*/; do if [[ -s "$d/refused.log" ]]; then bad+=" ${d%/}"; fi; done
r=1; [[ -z "$bad" ]] && r=0
check "$r" "no stub refused an unmodeled call in any run${bad:+ (in:${bad##*/})}"

printf '\ncf-access-deploy-token-mint: %d passed, %d failed\n' "$PASS" "$FAIL"
MIN_CASES=39
if [[ "$((PASS + FAIL))" -lt "$MIN_CASES" ]]; then
  printf '[VACUITY] only %d cases ran, floor %d\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
