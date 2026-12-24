#!/usr/bin/bash
# TEST ONLY. The sandbox binary that real-SDK suites give the CLI, so that they run OUR shim and can prove it.
#
# From 2.1.346 on the CLI ignores PATH for bwrap and takes it from /etc/claude-code/managed-settings.json. A suite that puts the shim
# on PATH would then test the system bwrap and stay green. scripts/install-test-bwrap-wrapper.sh writes this file with the two paths
# below filled in, and an admin file that names it; test/helpers/bwrap-log.ts reads the records.
# It must never reach an image or a host: infra/sandbox-hardening-contract.sh fails if it does.
#
#   SOLEUR_TEST_BWRAP_LOG        directory for one record per call; unset = no record
#   SOLEUR_TEST_BWRAP_UNSHIMMED  1 = run the system bwrap WITHOUT the shim, for the one control arm that needs it
set -u
SHIM='@SHIM@'
BPF='@BPF@'
filter=set
if [ -z "${SOLEUR_BWRAP_SECCOMP_BPF:-}" ]; then
  filter=unset
  export SOLEUR_BWRAP_SECCOMP_BPF="$BPF"
fi
mode=shim
if [ "${SOLEUR_TEST_BWRAP_UNSHIMMED:-}" = 1 ]; then mode=unshimmed; fi

refuse() { # a lost record would read as "the CLI never came here"
  echo "bwrap-test-wrapper: cannot write a record" >&2
  exit 65
}
if [ -n "${SOLEUR_TEST_BWRAP_LOG:-}" ]; then
  umask_was="$(umask)"
  umask 077
  rec="$(mktemp "/${SOLEUR_TEST_BWRAP_LOG#/}/call.XXXXXXXXXX")" || refuse # lint-trap-ownership: ok the record must outlive this process (it ends in exec); the suite deletes its directory
  umask "$umask_was"
  {
    printf 'mode=%s filter=%s\0' "$mode" "$filter"
    next=''
    for arg in "$@"; do
      # `--setenv NAME VALUE`: keep the name only, a value can be a credential.
      case "$next" in
        name) next=value ;;
        value) next=''; arg='<dropped>' ;;
        *) if [ "$arg" = --setenv ]; then next=name; fi ;;
      esac
      printf '%s\0' "$arg"
    done
  } > "$rec" || refuse
  mv "$rec" "$rec.done" || refuse
fi

if [ "$mode" = unshimmed ]; then exec /usr/bin/bwrap "$@"; fi
exec "$SHIM" "$@"
