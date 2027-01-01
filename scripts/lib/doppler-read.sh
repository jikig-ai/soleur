#!/usr/bin/env bash
# Generic Doppler machinery shared by the credential-consumer scripts (#9294 PR-B, D-2).
#
# A `doppler secrets get` whose name arrives as a variable, and any `doppler run` /
# `secrets download` of a trio-carrying project/config pair, is a counted read
# shape ONLY in a file that names the deploy-channel trio. This sibling names no
# trio member, so its generic reads sit outside the censused surface by
# construction — keep it that way: do not name WEBHOOK_DEPLOY_SECRET or
# CF_ACCESS_CLIENT_* here.
#
# Every mode fails CLOSED: a missing argument, a failed Doppler read, or an empty
# fetched value is a non-zero exit BEFORE the target command runs — a degraded
# read never executes as success (review: code-quality-analyst P1).
#
# Modes (DOPPLER_TOKEN comes from the caller's env, as before):
#   hash <project> <config> <name>   sha256 of the value on stdout; the key
#                                  exists only on the pipe into sha256sum.
#   get  <project> <config> <name>   the value itself on stdout (--plain).
#   tf   <terraform args...>         terraform under the prd_terraform tf-var
#                                  injection (the caller's env wins under
#                                  --preserve-env); cds to the web-platform
#                                  root first, so the lever is spelled
#                                  root-relative like the other modes. Note:
#                                  --name-transformer tf-var renames AWS_* to
#                                  TF_VAR_aws_* and never supplies S3 backend
#                                  credentials; callers must already hold the
#                                  Tier-B TF_STATE_AWS_* pair in AWS_* (via
#                                  ./.github/actions/infra-credentials in CI,
#                                  or explicit export locally — never
#                                  prd_terraform's Tier-A AWS_* pair, which
#                                  reads only soleur-terraform-state-pr-readable
#                                  after #14331 O3). For operator-local runs,
#                                  prefer tfapply.
#   tfapply <terraform args...>      the canonical OPERATOR state-writing lever:
#                                  exports the Tier-B AWS state pair, then nests
#                                  three loaders, outermost first: the isolated
#                                  R2 project soleur-r2-account-tokens/prd (the
#                                  authoritative CF_API_TOKEN_R2* copies,
#                                  #13623-B), soleur-infra-privileged/prd, then
#                                  soleur/prd_terraform; then runs terraform from
#                                  the web-platform root. Refuses first (a names
#                                  listing; no value is printed, stored or
#                                  exported) unless the R2 project holds exactly
#                                  CF_API_TOKEN_R2 and CF_API_TOKEN_R2_SOLEUR
#                                  besides Doppler's DOPPLER_PROJECT, _CONFIG and
#                                  _ENVIRONMENT metadata.
#   bs   <command> [args...]         run <command> with BETTERSTACK_QUERY_{HOST,
#                                  USERNAME,PASSWORD} injected from soleur/
#                                  prd_terraform via targeted gets for the names
#                                  the caller's env does not already carry (the
#                                  exact set scripts/betterstack-query.sh and
#                                  its callers need).
#   run  <project> <config> <command> [args...]
#                                  run <command> with the full <project>/<config>
#                                  secret set in env — the generic bulk-read
#                                  form, for steps whose target needs prd env.
#                                  Serves only the projects its callers use
#                                  (soleur, soleur-deploy-channel); refuses
#                                  every other project.
set -u -o pipefail
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles live credentials and -x would print them (see #7797)\n' >&2; exit 78 ;;
esac
if [[ "${SHELLOPTS:-}" == *xtrace* ]]; then
  printf '[FATAL] refusing to run with SHELLOPTS=xtrace: this script handles live credentials (see #7797)\n' >&2; exit 78
fi
_mode="${1:-}"
case "$_mode" in
  hash|get)
    [ "$#" -eq 4 ] || { printf 'doppler-read.sh: %s wants <project> <config> <name>\n' "$_mode" >&2; exit 2; }
    ;;
  tf|tfapply)
    [ "$#" -ge 2 ] || { printf 'doppler-read.sh: %s wants <terraform args...>\n' "$_mode" >&2; exit 2; }
    ;;
  bs)
    [ "$#" -ge 2 ] || { printf 'doppler-read.sh: bs wants <command> [args...]\n' >&2; exit 2; }
    ;;
  run)
    [ "$#" -ge 4 ] || { printf 'doppler-read.sh: run wants <project> <config> <command> [args...]\n' >&2; exit 2; }
    ;;
  *)
    printf 'doppler-read.sh: unknown mode %s\n' "${_mode:-<none>}" >&2
    exit 2
    ;;
esac
case "$_mode" in
  hash)
    shift
    # Exit-code contract (the caller's cause classes depend on it): the inner
    # read's exit code is propagated (124/137 read as a timeout downstream), a
    # successful-but-EMPTY value is exit 3, and only exit 0 prints the hash.
    _rc=0
    _v="$(doppler secrets get "$3" --plain --raw -p "$1" -c "$2" 2>/dev/null)" || _rc=$?
    [ "$_rc" -eq 0 ] || {
      printf 'doppler-read.sh: hash read failed (project %s config %s)\n' "$1" "$2" >&2; exit "$_rc"; }
    [ -n "$_v" ] || {
      printf 'doppler-read.sh: hash read empty (project %s config %s)\n' "$1" "$2" >&2; exit 3; }
    printf '%s' "$_v" | sha256sum | cut -c1-64
    ;;
  get)
    shift
    _rc=0
    _v="$(doppler secrets get "$3" --plain --raw -p "$1" -c "$2" 2>/dev/null)" || _rc=$?
    [ "$_rc" -eq 0 ] || {
      printf 'doppler-read.sh: get read failed (project %s config %s)\n' "$1" "$2" >&2; exit "$_rc"; }
    [ -n "$_v" ] || {
      printf 'doppler-read.sh: get read empty (project %s config %s)\n' "$1" "$2" >&2; exit 3; }
    printf '%s\n' "$_v"
    ;;
  tf)
    shift
    # Resolve the lib dir ABSOLUTE before the cd — $0 is relative to the caller's cwd.
    _libd="$(cd "$(dirname "$0")" && pwd)"
    cd "$_libd/../../apps/web-platform/infra" || {
      printf 'doppler-read.sh: web-platform infra root is missing\n' >&2; exit 1; }
    # Pin the canonical app-domain base BEFORE the bulk injection: prd_terraform is a
    # branch-writable config, and under --name-transformer tf-var a planted APP_DOMAIN_BASE
    # there would arrive as TF_VAR_app_domain_base and redirect the credentialed webhook
    # traffic terraform's push-infra-config hook sends. --preserve-env means this exported
    # outer value wins over any injected one; the value itself comes from committed
    # variables.tf via the fail-closed derivation, never from a runtime store
    # (security-sentinel P1, #13006 review). An unused-by-this-root TF_VAR is inert.
    TF_VAR_app_domain_base="$(bash "$_libd/../derive-app-domain-base.sh")" || {
      printf 'doppler-read.sh: app-domain-base derivation failed\n' >&2; exit 1; }
    export TF_VAR_app_domain_base
    exec doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform "$@"
    ;;
  tfapply)
    shift
    # Same cwd/domain pin as tf, then the two pieces the prose form repeatedly
    # dropped: the bare AWS state backend pair and the outer loaders (the isolated
    # R2 project, then infra-privileged). Targeted gets put the AWS values in the
    # process environment only; neither value is ever an argv member.
    _libd="$(cd "$(dirname "$0")" && pwd)"
    cd "$_libd/../../apps/web-platform/infra" || {
      printf 'doppler-read.sh: web-platform infra root is missing\n' >&2; exit 1; }
    # tfapply is the canonical state-writing lever, not a generic Terraform shell: every
    # input must come from the three loaders or from this wrapper's explicit pins. Drop
    # inherited TF_VAR_* first; otherwise a stale operator value silently wins under every
    # --preserve-env layer. The tf mode deliberately does not do this because key-rotate
    # uses an exported TF_VAR_egress_audit_ingest_token_previous shadow as part of its
    # rotation contract.
    while IFS= read -r _tfv; do unset "$_tfv"; done < <(compgen -v TF_VAR_)
    # The R2 layer's name set, before terraform runs. Under --preserve-env nesting a name
    # ABSENT from soleur-r2-account-tokens/prd falls through to soleur-infra-privileged,
    # where a re-added copy would win, and any EXTRA name there shadows the same name in the
    # inner layers — both silently. The CI loader refuses both (r2_account_tokens_absent,
    # r2_account_tokens_unexpected_keys); this operator lever mirrors it: the set, minus
    # the metadata names a listing returns, must be exactly the two R2 tokens. Those are
    # EXACT names, not a prefix: DOPPLER_PROJECT, DOPPLER_CONFIG and DOPPLER_ENVIRONMENT,
    # the three of the loader's META_NAMES that Doppler generates in every config. Any other
    # DOPPLER_* name is an extra and is refused like one: stored there, it would sit in the
    # outermost layer and shadow the real value (the Terraform provider token held in
    # soleur-infra-privileged) or reconfigure the inner doppler CLIs (DOPPLER_API_HOST and
    # the other CLI settings). Names are sanitised like the loader's key list. The CLI may
    # fetch values to build the listing, but no value is printed, stored or exported here.
    command -v jq >/dev/null 2>&1 || {
      printf 'doppler-read.sh: tfapply refused (r2_names_unreadable): jq is required for the soleur-r2-account-tokens/prd names check. Fix: install jq.\n' >&2; exit 1; }
    _r2_json="$(doppler secrets --only-names --json -p soleur-r2-account-tokens -c prd 2>/dev/null)" || {
      printf 'doppler-read.sh: tfapply refused (r2_names_unreadable): could not list the names in soleur-r2-account-tokens/prd. Run `doppler secrets --only-names -p soleur-r2-account-tokens -c prd` to see Doppler'"'"'s reason (not logged in, no access to the project, network).\n' >&2; exit 1; }
    _r2_names="$(printf '%s' "$_r2_json" | jq -r 'if type == "object" then keys[] else error("shape") end' 2>/dev/null)" || {
      printf 'doppler-read.sh: tfapply refused (r2_names_unreadable): soleur-r2-account-tokens/prd names list is not a JSON object. Run `doppler secrets --only-names -p soleur-r2-account-tokens -c prd` to see Doppler'"'"'s reason.\n' >&2; exit 1; }
    _r2_names="$(printf '%s\n' "$_r2_names" | grep -v -x -e DOPPLER_PROJECT -e DOPPLER_CONFIG -e DOPPLER_ENVIRONMENT -e '' | tr -c 'A-Za-z0-9_\n' '?' | LC_ALL=C sort)"
    if [ "$_r2_names" != "$(printf 'CF_API_TOKEN_R2\nCF_API_TOKEN_R2_SOLEUR')" ]; then
      printf 'doppler-read.sh: tfapply refused (r2_names_mismatch): soleur-r2-account-tokens/prd must hold exactly CF_API_TOKEN_R2 and CF_API_TOKEN_R2_SOLEUR (plus the DOPPLER_PROJECT, DOPPLER_CONFIG and DOPPLER_ENVIRONMENT metadata); it holds: %s. A missing name would fall through to soleur-infra-privileged, where a re-added copy would win, and an extra one (any other DOPPLER_* name included) would shadow the inner layers. Fix: re-mint a missing token into that project (CF_API_TOKEN_R2: section "Rotation" row 2 of infra-credential-tiers-8209.md; CF_API_TOKEN_R2_SOLEUR: the RE-MINT block in scripts/followthroughs/r2-soleur-token-expiry-13505.sh) or delete the extra name(s). No value was printed, stored or exported, and terraform did not run.\n' \
        "$(printf '%s' "$_r2_names" | paste -sd, - | sed 's/^$/<none>/')" >&2
      exit 1
    fi
    TF_VAR_app_domain_base="$(bash "$_libd/../derive-app-domain-base.sh")" || {
      printf 'doppler-read.sh: app-domain-base derivation failed\n' >&2; exit 1; }
    export TF_VAR_app_domain_base
    _aws_id="$(doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd --plain 2>/dev/null)" || {
      printf 'doppler-read.sh: AWS state key read failed\n' >&2; exit 1; }
    _aws_secret="$(doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --plain 2>/dev/null)" || {
      printf 'doppler-read.sh: AWS state secret read failed\n' >&2; exit 1; }
    [ -n "$_aws_id" ] && [ -n "$_aws_secret" ] || {
      printf 'doppler-read.sh: AWS state pair read empty\n' >&2; exit 1; }
    # Layer order is load-bearing: under --preserve-env the FIRST layer to set a name wins,
    # so the isolated R2 project is outermost and its TF_VAR_cf_api_token_r2* beat any copy
    # in soleur-infra-privileged/prd. R2-O4 (#13623) deleted the broad copies on 2026-12-10;
    # the order still guards against a re-added one. scripts/lib/doppler-read.test.sh reads
    # this order off the exec line.
    AWS_ACCESS_KEY_ID="$_aws_id" AWS_SECRET_ACCESS_KEY="$_aws_secret" \
      exec doppler run --preserve-env -p soleur-r2-account-tokens -c prd --name-transformer tf-var -- \
        doppler run --preserve-env -p soleur-infra-privileged -c prd --name-transformer tf-var -- \
          doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform "$@"
    ;;
  bs)
    shift
    _missing=""
    for _n in BETTERSTACK_QUERY_HOST BETTERSTACK_QUERY_USERNAME BETTERSTACK_QUERY_PASSWORD; do
      [ -n "${!_n:+x}" ] || _missing="$_missing $_n"
    done
    for _n in $_missing; do
      # Targeted single-name --plain gets (the shape the replaced call sites
      # used). A failed read or an empty value is a hard non-zero BEFORE the
      # command runs — never an empty-credential success. Batching the missing
      # names into one multi-name --json get (review: performance-oracle) is
      # deliberately not done here: the multi-name output shape is unverified
      # against a live server and this path is ops-critical cutover machinery.
      _v="$(doppler secrets get "$_n" -p soleur -c prd_terraform --plain 2>/dev/null)" || {
        printf 'doppler-read.sh: bs read failed (soleur/prd_terraform)\n' >&2; exit 1; }
      [ -n "$_v" ] || {
        printf 'doppler-read.sh: bs read empty for a required name\n' >&2; exit 1; }
      export "$_n=$_v"
    done
    exec "$@"
    ;;
  run)
    shift
    _p="$1"; _c="$2"; shift 2
    # run carries no --preserve-env (so canonical prd values beat stale caller ones). An
    # ALLOWLIST of the projects its callers use (`git grep -n 'doppler-read.sh run'`), exact
    # strings, so a case variant or a trailing slash is refused too. A second guard only: the
    # CI guard is census G8h + G1e, which confine named and dynamic bindings of the broad
    # Doppler token to the loader and G8h's reviewed non-loader shapes (mint broad shape,
    # local workflow_call pass-through, presence boolean).
    # It covers run alone; get and hash still accept the Tier-B projects because the runbook's
    # R2 checks read them (infra-credential-tiers-8209.md).
    case "$_p" in
      soleur|soleur-deploy-channel) ;;
      *)
        printf 'doppler-read.sh: run refused (privileged_project): %s is not a project run serves (soleur, soleur-deploy-channel). run has no --preserve-env, so pointed at a Tier-B project it would replace the loader'"'"'s withheld Terraform provider token stand-in, or deliver the R2 account tokens, in a job that never opted in. Use the infra-credentials loader opt-in (doppler-token-tf / r2-account-tokens) or the tfapply mode instead.\n' "$_p" >&2
        exit 2 ;;
    esac
    exec doppler run -p "$_p" -c "$_c" -- "$@"
    ;;
esac
