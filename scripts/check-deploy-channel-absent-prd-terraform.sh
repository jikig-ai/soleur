#!/usr/bin/env bash
# scripts/check-deploy-channel-absent-prd-terraform.sh -- names-only absence check (#13587, epic #10390).
#
# WHAT IT PROVES. No name of the deploy-channel credential family is present in the Doppler config
# soleur/prd_terraform (the branch-reachable Terraform credential config). The family is DERIVED at run time from
# the single `@stems` record of tests/scripts/trio-baseline.tsv: a listed name is in the family when it matches
# ^(TF_VAR_)?(<stem>)(_[A-Za-z0-9]+)*$ case-insensitively for any stem (the census family; `_NEXT` and any later
# suffix included). This file spells no stem. The other production consumer of the record is
# scripts/sweep-followthroughs.sh (load_trio_set); a stem edit moves both.
#
# WHO RUNS IT. The `deploy-channel-absent-check` job of .github/workflows/scheduled-terraform-drift.yml (Inngest-
# dispatched twice daily, main only). Lineage: CTO ruling F6 of the archived #13461 spec; rulings F2-F8 and D1-D6 in
# knowledge-base/project/specs/archive/20261206-183359-feat-one-shot-10390-health-bun-kb-semantic-names-only/decision-challenges.md.
#
# THE LISTING IS NAMES ONLY, AND THE TOKEN CAN READ EVERY VALUE. DOPPLER_TOKEN reaches the CLI through the
# environment only (never argv, never a login or configure call), and jq runs with it removed from its environment
# (`env -u`). The CLI runs with HOME and its config dir pointed at
# a throwaway directory under RUNNER_TEMP and its version check off. Its stdout flows into ONE jq filter in the same
# pipeline, so no value ever sits in a shell variable or on disk: only the key list reaches the scratch file. Its
# stderr is discarded and replaced by a fixed slug. Every member's value must be exactly {} (the runtime catch for a
# dropped --only-names or a CLI behaviour change), and every key a whole-string identifier (\A...\z: jq's `$` also
# matches before a trailing newline, so a key ending in a newline would otherwise pass; an embedded newline already
# fails); anything else is could-not-read with nothing echoed.
# The token is unset straight after the listing. The script's own stderr is closed at the top (after `set +x`), so no
# bash runtime or job-status line reaches the log; LC_ALL=C makes the case folding locale-independent.
#
# CLOSED VOCABULARY. Every byte this script prints goes through emit(), the ONLY printer and the ONLY writer of
# GITHUB_OUTPUT. `--vocabulary` prints the allowlist regexes (one per line); the first-run log probe
# scripts/followthroughs/deploy-channel-first-run-log-13587.sh reads it, so the two cannot drift.
#   stdout: at most one ::error::/::notice:: slug line, then exactly one summary line
#     deploy-channel-absent-check verdict=<clean|present|could-not-read> names_listed=<n> matched=<names|->
#   GITHUB_OUTPUT (when set): verdict=, names_listed=, matched=, and reason=<slug> (the one slug of this run, from the
#     closed slug set; the drift workflow's could-not-perform filer prints it as the issue's `Cause:`)
#   exit: 0 clean, 1 present, 2 could-not-read. The EXIT trap publishes could-not-read only when no verdict was written.
#
# Local run (owner-run, read-only; Linux, bash >= 4 with coreutils `timeout`), a read token for soleur/prd_terraform
# read from a non-echoing source in a subshell, never inline on the command line:
#   ( read -rs DOPPLER_TOKEN && export DOPPLER_TOKEN && bash scripts/check-deploy-channel-absent-prd-terraform.sh )
# Suites: scripts/check-deploy-channel-absent-prd-terraform.test.sh (behaviour, stub doppler) and
#         plugins/soleur/test/deploy-channel-absent-check.test.sh (job wiring and this file's static shape).
# RETIREMENT: when the @stems record is retired, delete this file and its suite
# scripts/check-deploy-channel-absent-prd-terraform.test.sh, the drift job deploy-channel-absent-check, the wiring suite
# plugins/soleur/test/deploy-channel-absent-check.test.sh, the probe
# scripts/followthroughs/deploy-channel-first-run-log-13587.sh and its suite; the scripts/test-all.sh run_suite lines of
# the two scripts/ suites (the wiring suite has none); the scripts/lib/test-affected-paths.sh arrays and the
# scripts/suite-durations.tsv and scripts/suite-shard-legs.tsv rows of all three suites; the section "Names-only absence
# check" of knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md
# (#names-only-absence-check-13587); and the row in infra-credential-tiers-8209.md. Re-census with
# `git grep deploy-channel-absent`.

set +x
exec 2>/dev/null
unset BASH_ENV ENV
export -n SHELLOPTS 2>/dev/null
set -uo pipefail
export LC_ALL=C

VERDICT_WRITTEN=0
WORK=""

SLUGS="deploy_channel_listing_failed deploy_channel_listing_unparseable deploy_channel_listing_not_names_only"
SLUGS+=" deploy_channel_stems_unparseable deploy_channel_name_present deploy_channel_check_incomplete"
SLUGS+=" deploy_channel_names_absent"

emit() {
  case "$1" in
    summary)
      # summary <verdict> <names_listed> <matched> [<reason slug>]; a field that fails validation degrades to
      # could-not-read; a reason outside the closed slug set is not written.
      local v="$2" n="$3" m="$4" r="${5:-}"
      case "$v" in clean | present | could-not-read) : ;; *) v="could-not-read" ;; esac
      [[ "$n" =~ ^[0-9]+$ ]] || n=0
      [[ "$m" =~ ^(-|[A-Za-z0-9_]+(,[A-Za-z0-9_]+)*)$ ]] || m="-"
      [[ -n "$r" && " $SLUGS " == *" $r "* ]] || r=""
      printf 'deploy-channel-absent-check verdict=%s names_listed=%s matched=%s\n' "$v" "$n" "$m"
      if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
        printf 'verdict=%s\nnames_listed=%s\nmatched=%s\n' "$v" "$n" "$m" >>"$GITHUB_OUTPUT"
        if [[ -n "$r" ]]; then printf 'reason=%s\n' "$r" >>"$GITHUB_OUTPUT"; fi
      fi
      VERDICT_WRITTEN=1
      ;;
    deploy_channel_listing_failed | deploy_channel_listing_unparseable | deploy_channel_listing_not_names_only | \
      deploy_channel_stems_unparseable | deploy_channel_name_present | deploy_channel_check_incomplete)
      printf '::error::%s\n' "$1"
      ;;
    deploy_channel_names_absent)
      printf '::notice::%s\n' "$1"
      ;;
    vocabulary)
      # vocabulary <family regex>: the allowlist, one ERE per line.
      local s
      printf '%s\n' "^deploy-channel-absent-check verdict=(clean|present|could-not-read) names_listed=[0-9]+ matched=(-|$2(,$2)*)\$"
      for s in deploy_channel_listing_failed deploy_channel_listing_unparseable deploy_channel_listing_not_names_only \
        deploy_channel_stems_unparseable deploy_channel_name_present deploy_channel_check_incomplete; do
        printf '%s\n' "^::error::${s}\$"
      done
      printf '%s\n' "^::notice::deploy_channel_names_absent\$"
      ;;
  esac
}

# shellcheck disable=SC2329 # invoked by the EXIT trap
on_exit() {
  if [[ -n "$WORK" && -d "$WORK" ]]; then rm -rf -- "$WORK"; fi
  if [[ "$VERDICT_WRITTEN" != 1 && "${VOCAB_MODE:-0}" != 1 ]]; then
    emit deploy_channel_check_incomplete
    emit summary could-not-read 0 - deploy_channel_check_incomplete
  fi
}
trap on_exit EXIT
trap 'exit 2' TERM INT HUP

finish() { # finish <verdict> <names_listed> <matched> [<slug>]
  unset DOPPLER_TOKEN
  if [[ -n "${4:-}" ]]; then emit "$4"; fi
  emit summary "$1" "$2" "$3" "${4:-}"
  case "$1" in clean) exit 0 ;; present) exit 1 ;; *) exit 2 ;; esac
}

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TRIO_BASELINE_TSV="${TRIO_BASELINE_TSV:-$REPO_ROOT/tests/scripts/trio-baseline.tsv}"

# ── Stems: the same parse as scripts/sweep-followthroughs.sh load_trio_set (the record separates `@stems` from its
# list with whitespace, so it is read as awk's $2). Exactly one record, >= 3 comma-separated stems, each
# ^[A-Z][A-Z0-9_]*$, no duplicates. That validation admits no regex metacharacter, so a stem is used in the family
# pattern as it is (no escaping step).
STEMS=()
load_stems() {
  local LC_ALL=C count csv stem
  local -a raw=()
  [[ -r "$TRIO_BASELINE_TSV" ]] || return 1
  count="$(awk '$1 == "@stems" { n++ } END { print n + 0 }' "$TRIO_BASELINE_TSV" 2>/dev/null)" || return 1
  [[ "$count" == "1" ]] || return 1
  csv="$(awk '$1 == "@stems" { print $2; exit }' "$TRIO_BASELINE_TSV" 2>/dev/null)" || return 1
  IFS=',' read -r -a raw <<<"$csv"
  for stem in "${raw[@]}"; do
    stem="${stem//[[:space:]]/}"
    [[ "$stem" =~ ^[A-Z][A-Z0-9_]*$ ]] || return 1
    local seen
    for seen in "${STEMS[@]}"; do [[ "$seen" != "$stem" ]] || return 1; done
    STEMS+=("$stem")
  done
  (( ${#STEMS[@]} >= 3 )) || return 1
}

# The family regex in a case-insensitive ERE spelling (each letter as [Xx]), for --vocabulary.
ci() {
  local s="$1" out="" ch i
  for ((i = 0; i < ${#s}; i++)); do
    ch="${s:i:1}"
    if [[ "$ch" =~ [A-Za-z] ]]; then out+="[${ch^^}${ch,,}]"; else out+="$ch"; fi
  done
  REPLY="$out"
}

if [[ "${1:-}" == "--vocabulary" ]]; then
  VOCAB_MODE=1
  load_stems || exit 2
  alt=""
  for stem in "${STEMS[@]}"; do ci "$stem"; alt+="${alt:+|}${REPLY}"; done
  ci "TF_VAR_"
  emit vocabulary "(${REPLY})?(${alt})(_[A-Za-z0-9]+)*"
  exit 0
fi

if ! load_stems; then
  finish could-not-read 0 - deploy_channel_stems_unparseable
fi

# ── Scratch: a throwaway HOME and CLI config dir, and the key-list file, all under RUNNER_TEMP; removed by the traps.
# TMPDIR is pointed at RUNNER_TEMP first so `mktemp -t` (which can only yield an absolute path) lands there.
export TMPDIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
WORK="$(mktemp -d -t dcac.XXXXXX 2>/dev/null)"
case "$WORK" in
  /*/*) : ;;
  *) finish could-not-read 0 - deploy_channel_listing_failed ;;
esac
mkdir -p "$WORK/home" "$WORK/config" 2>/dev/null || finish could-not-read 0 - deploy_channel_listing_failed
KEYS="$WORK/keys"
export HOME="$WORK/home" DOPPLER_CONFIG_DIR="$WORK/config" DOPPLER_ENABLE_VERSION_CHECK=false

# ── The listing: ONE pipeline, statuses read on the very next line. The jq program reads the whole stream as text,
# so non-JSON is classified instead of crashing: "@U" unparseable (not JSON, not an object, zero names, a name that is
# not an identifier), "@N" not names-only (any value other than {}), else the sorted keys.
# shellcheck disable=SC2016 # the single-quoted program is jq's; $d is a jq variable, not a shell one
timeout -k 5 60 doppler secrets --only-names --json -p soleur -c prd_terraform 2>/dev/null |
  env -u DOPPLER_TOKEN jq -Rrs '(try fromjson catch null) as $d
    | if ($d | type) != "object" or ($d | length) == 0 then "@U"
      elif ($d | keys | all(test("\\A[A-Za-z_][A-Za-z0-9_]*\\z")) | not) then "@U"
      elif ($d | all(.[]; . == {})) then ($d | keys[])
      else "@N" end' 2>/dev/null >"$KEYS"
ps=("${PIPESTATUS[@]}")
unset DOPPLER_TOKEN

if [[ "${ps[0]}" != "0" ]]; then
  # 124/137 (timeout) land here too.
  finish could-not-read 0 - deploy_channel_listing_failed
fi
if [[ "${ps[1]:-1}" != "0" ]]; then
  finish could-not-read 0 - deploy_channel_listing_unparseable
fi
first="$(head -n 1 "$KEYS" 2>/dev/null)" || first=""
case "$first" in
  "" | "@U") finish could-not-read 0 - deploy_channel_listing_unparseable ;;
  "@N") finish could-not-read 0 - deploy_channel_listing_not_names_only ;;
esac

# ── Match every key against every stem's family.
n=0
matched=""
while IFS= read -r key; do
  [[ -n "$key" ]] || continue
  n=$((n + 1))
  up="${key^^}"
  for stem in "${STEMS[@]}"; do
    if [[ "$up" =~ ^(TF_VAR_)?(${stem})(_[A-Z0-9]+)*$ ]]; then
      matched+="${matched:+,}${key}"
      break
    fi
  done
done <"$KEYS"

if (( n == 0 )); then
  finish could-not-read 0 - deploy_channel_listing_unparseable
fi
if [[ -n "$matched" ]]; then
  finish present "$n" "$matched" deploy_channel_name_present
fi
finish clean "$n" - deploy_channel_names_absent
