#!/usr/bin/env bash
# Guard 1 of #13461, widened by #14331 (its Guard 3): the inert PR-plan fixture apps/web-platform/infra/tests/pr-plan-inert.tfvars
# names exactly the variables that the state-free comparison needs, every value is a placeholder, and only
# scripts/pr-stateless-plan.sh (called by the pull_request `plan` job of infra-validation.yml) reads it. Neither that script
# nor that workflow spells a deploy-channel stem.
#
# PROPERTY. The fixture holds low-entropy placeholders for this root's variables without a default. If an apply ever
# read it, the placeholder webhook secret would be pushed to the hosts. So the closed sets below are over the WHOLE tracked
# tree, not over the files that consume it today.
#
# ROWS (plan Phase 5 step 4; every check is a function of its INPUT FILES, so the mutation rows feed it temporary copies):
#   1  the fixture is tracked and not ignored (`git check-ignore --no-index`: without the flag a tracked path always reads
#      as not ignored); the .gitignore carries the exact negation; the auto-loading siblings (tests/x.auto.tfvars,
#      tests/terraform.tfvars, terraform.tfvars, and the .json forms x.auto.tfvars.json, terraform.tfvars.json,
#      tests/x.auto.tfvars.json) stay ignored; no tracked *.tfvars* file under the root is one the rules ignore.
#   2  the fixture assigns exactly the variables without a default in the root's *.tf files, minus the names that the plan
#      job's credentials step exports as TF_VAR_* (read from the workflow, never typed), plus three named extras:
#      webhook_deploy_secret_next, sentry_dsn, ssh_key_path. Terraform only WARNS on an undeclared var-file name, so this is
#      the only typo defence; and a name of the credentials step would outrank the job's live token. FLOORS: at least 20
#      variables without a default and exactly 5 exported names were parsed.
#   3  the webhook value matches the regex read from the ONE server.tf line `webhook_hmac_shape_ok =` (never file-wide: the
#      `_next` line carries the same regex), and a 31-character copy does not (also catches an empty extraction).
#   4  every value is a placeholder: it contains `placeholder`, and what is left without that word is below 3.0 bits/char.
#      Exempt by exact shape: ids of zeros, the documentation address range; by exact value: sentry_dsn, ssh_key_path and
#      cf_r2_account_id (the public id of the legacy R2 account). Only webhook_deploy_secret_next is empty.
#   5  the script passes the fixture of the base and then of the head on its one `terraform plan` command, and nothing adds to
#      those arguments afterwards. The workflow names neither the fixture nor -var-file. The DSN that the script gives the
#      Sentry output is a DSN of another project on the ingest host of the fixture's sentry_dsn (bastion.tf preconditions).
#      It is the exact placeholder, the only DSN-shaped URL in the script, and on the only line that names the identity DSN.
#      The `if:` of the plan job is pinned by plugins/soleur/test/infra-validation-detect.test.sh (TS18).
#   6  closed sets over `git ls-files`. FLOOR: the walk saw exactly `git ls-files | wc -l` files (derived, never typed).
#      (a) the files naming the fixture path are exactly this suite, the script, its suite pr-stateless-plan.test.sh, the
#          root .gitignore and seo-config-rules.test.ts (its no-tfvars walk exempts the fixture by identity), plus the
#          fixture itself (optional). knowledge-base/ is skipped ONLY for project/plans/, project/specs/ and */archive/ (session
#          artifacts): a runbook naming the fixture path is a violation.
#      (b) every `-var-file` line is the script's single line, this suite, the fixture, a test FILE (suffix
#          `.test.*`/`.spec.*`, never under .github/), or a line of the CLOSED list PINNED_VARFILE (path + exact count).
#          No DIRECTORY exemption: tests/scripts/lib/*.sh is sourced by apply workflows.
#      (c) the tracked *.tfvars* under the root are exactly the fixture.
#      (d) every line naming an auto-loading name (terraform.tfvars, *.auto.tfvars, their .json forms) or a `*.tfvars` glob
#          is in a test file, a .gitignore, the fixture, the CLOSED list PINNED_AUTOLOAD (path + exact count), or is a line of
#          tests/scripts/lib/apply-refusals.sh whose trimmed text equals AUTOLOAD_REFUSAL exactly (the #13737 refusal loop,
#          which both apply steps of apply-web-platform-infra.yml source: exactly 1 such line). This is the read that names
#          neither the fixture nor -var-file: `cat tests/*.tfvars > ci.auto.tfvars`.
#      A closed list reds on an unpinned file (`consumer`), a pinned file whose count moved (`count`), or one with no hit
#      left (`stale`).
#   7  every stem of the `@stems` record in tests/scripts/trio-baseline.tsv occurs 0 times in the workflow and the
#      script, comments included, case-insensitive substring. FLOOR: at least 3 stems parsed.
#
# DISCLOSED RESIDUALS. 6b and 6d skip knowledge-base/ entirely (its prose spells -var-file and tfvars names on ~100 lines);
# only 6a reads runbooks. A `-var-file` or auto-load write inside a `.test.*`/`.spec.*` file is not caught (a test
# file is not run by an apply). A flag or file name built from variables (`"-var""-file"`, `"$X.auto.tfvars"`) or an HCL
# `fileset()` glob that avoids `*.tfvars` is not caught. A comment-only alias spelling in the workflow is not scanned by
# row 7 (the census matches aliases in code lines). A local `--affected` run of a workflow-only diff does not select this
# suite (CI's pull_request.paths does), and an edit to tests/scripts/lib/*.sh alone is not in those paths.
#
# MUTATION MATRIX (Guard 1). Each mutant is a temporary copy fed to the same row functions; each must change from
# "no violation" to the named row(s), and each must LAND (differ from its source):
#   M1 second -var-file consumer of the fixture in apply-web-platform-infra.yml   -> 6a, 6b
#   M2 a glob -var-file in scripts/inngest-key-rotate.sh                           -> 6b
#   M3 a tracked tests/pr-plan-inert.auto.tfvars copy                              -> 6c, 1 (tracked-but-ignored)
#   M4 the script passes only its own side's fixture                             -> 5
#   M5 the fixture's DSN names another ingest host than the script's               -> 5
#   M5c-f another key in the script's DSN; a DSN in a comment; a second DSN on the default's line; the name SENTRY_ID_DSN -> 5
#   M6 the webhook value shortened to 31 characters                                -> 3
#   M7 a `TF_VAR_<stem>` comment line in the workflow                              -> 7
#   M8 an extra assignment / a misspelled name / a dropped name in the fixture     -> 2
#   M8d hcloud_token added to the fixture (it would outrank the live token)       -> 2
#   M8e a new variable without a default in the root                               -> 2
#   M9 the .gitignore negation line deleted                                        -> 1
#   M10 a tracked-file walk that returns zero files                                -> walk floor
#   M11 a 64-character high-entropy webhook value without / with `placeholder`     -> 4 (marker, entropy / entropy)
#   M12 the `_next` value made non-empty                                           -> 4 (empty)
#   M13 the `*.tfvars.json` ignore line deleted                                    -> 1 (sibling)
#   M14 a glob -var-file appended to tests/scripts/lib/stock-preflight-gate.sh     -> 6b (consumer)
#   M15 `cat tests/*.tfvars > ci.auto.tfvars` in apply-web-platform-infra.yml      -> 6d only (consumer)
#   M16 a second auto-load line in a PINNED_AUTOLOAD file                          -> 6d (count)
#   M17 the -var-file line removed from a PINNED_VARFILE file                      -> 6b (stale)
#   M18 a runbook line prescribing the fixture as -var-file                        -> 6a
#   M19 "${args[@]}" dropped from the terraform plan command                       -> 5 (invoke)
#   M20 an argument appended after the fixture loop                                -> 5 (args)
#   M21 seo-config-rules.test.ts stops naming the fixture (its exemption widened)  -> 6a (missing)
#   M22 git_fixture_env refuses (a scratch-repository setup failure)               -> 1 (setup, never a pass)
#   M23 a write appended to the AUTOLOAD_REFUSAL line in apply-refusals.sh          -> 6d (consumer, refusal count)
# Harness: (a) an empty `@stems` record trips the 3-stem floor; (b) a different 64-character [A-Za-z0-9] placeholder webhook
# value PASSES rows 2-4; (c) the same lines in reverse order PASS rows 2-4 (inputs the rows must accept).
#
# This suite holds no credential read shape and spells no stem: stems are read from trio-baseline.tsv at runtime. It is
# registered by presence (ADR-252); it has no run_suite line and no AFFECTED_* block (F7).
#
# ANTI-VACUITY. `cases` moves at every assertion call site; the floor, passes+fails==cases and the verdict are reported by
# printf + exit, never through pass()/fail().
set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_TOP="$(cd "$SCRIPT_DIR/../../.." && pwd)"
cd "$REPO_TOP" || { printf '[FATAL] cannot enter %s\n' "$REPO_TOP" >&2; exit 2; }
# Row 1's scratch repositories take their git environment from the shared helper (a discovery ceiling and a scrubbed
# git environment), so a hook-exported GIT_DIR/GIT_INDEX_FILE cannot retarget them (plugins/soleur/AGENTS.md).
# shellcheck source=../../../plugins/soleur/test/lib/git-fixture-env.sh
source "$REPO_TOP/plugins/soleur/test/lib/git-fixture-env.sh" || { printf '[FATAL] the fixture-env helper did not load\n' >&2; exit 2; }

ROOT_REL='apps/web-platform/infra'
FIXTURE_REL="$ROOT_REL/tests/pr-plan-inert.tfvars"
SUITE_REL="$ROOT_REL/pr-plan-inert-tfvars.test.sh"
GI_REL="$ROOT_REL/.gitignore"
WF_REL='.github/workflows/infra-validation.yml'
SH_REL='scripts/pr-stateless-plan.sh'
SH_SUITE_REL="$ROOT_REL/pr-stateless-plan.test.sh"
SEO_REL='apps/web-platform/test/seo-config-rules.test.ts'  # exempts the fixture, by identity, from its no-tfvars walk
TSV_REL='tests/scripts/trio-baseline.tsv'
SERVER_REL="$ROOT_REL/server.tf"
NEG_LINE='!tests/pr-plan-inert.tfvars'

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '  PASS: %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL: %s\n' "$1" >&2; }

pass "instrument self-test (pass)"
fail "instrument self-test (fail) - EXPECTED, subtracted below"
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
has() { # <name> <haystack> <needle>: the needle line-prefix occurs in the haystack
  cases=$((cases + 1))
  if [[ $'\n'"$2" == *$'\n'"$3"* ]]; then pass "$1"; else fail "$1 (no [$3] in [$2])"; fi
}
ST_P="$passes"; ST_F="$fails"; ST_C="$cases"
{
  eq "selftest eq (must fail)" "a" "b"
  has "selftest has (must fail)" "x1" "y"
  eq "selftest eq (must pass)" "a" "a"
  has "selftest has (must pass)" $'q\nx1' "x"
} > /dev/null 2>&1
if [[ "$fails" -ne $((ST_F + 2)) || "$passes" -ne $((ST_P + 2)) || "$cases" -ne $((ST_C + 4)) ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: eq/has self-test left passes=%d fails=%d cases=%d, expected +2/+2/+4.\n' "$passes" "$fails" "$cases" >&2
  exit 2
fi
passes="$ST_P"; fails="$ST_F"; cases="$ST_C"

command -v python3 > /dev/null 2>&1 || { printf '[FATAL] python3 is required\n' >&2; exit 2; }
python3 -c 'import yaml' > /dev/null 2>&1 || { printf '[FATAL] PyYAML is required\n' >&2; exit 2; }
for f in "$WF_REL" "$SH_REL" "$GI_REL" "$TSV_REL" "$SERVER_REL"; do
  [[ -f "$f" ]] || { printf 'pr-plan-inert-tfvars: FAIL (input %s is missing)\n' "$f" >&2; exit 1; }
done
# A missing fixture is a hard FAIL, never a skip.
[[ -f "$FIXTURE_REL" ]] || { printf 'pr-plan-inert-tfvars: FAIL (the fixture %s is missing)\n' "$FIXTURE_REL" >&2; exit 1; }

# Canonical assert_fixture_dir - byte-identical copy (fixture-scan.py requires the verbatim body).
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

WORK="$(mktemp -d "${TMPDIR}/pr-plan-inert-tfvars.XXXXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
cleanup() { [[ -n "${WORK:-}" && -d "$WORK" ]] && rm -rf -- "$WORK"; return 0; }
trap cleanup EXIT

# ---------------------------------------------------------------------------------------------------------------------
# Single sources read at runtime
# ---------------------------------------------------------------------------------------------------------------------

read_stems() { # <tsv> -> stems, one per line, from the single ^@stems record
  awk '$1 == "@stems" { n++; s = $2 } END { if (n == 1 && s != "") { k = split(s, a, ","); for (i = 1; i <= k; i++) if (a[i] != "") print a[i] } }' "$1"
}
stem_floor() { # <stems-file> -> violation line when fewer than 3 stems were parsed
  # `got`, never a counter name, and the `if` split across lines: guard-vacuity-floor must not credit this helper as the
  # suite's floor (it did, through a construction accident, so a MIN_CASES floor rewritten to report via fail() stayed
  # green there).
  local got
  got="$(grep -c . "$1")" || true
  if [[ "${got:-0}" -lt 3 ]]
  then
    printf '7 floor: only %s stems parsed (want >= 3)\n' "${got:-0}"
  fi
}

TSV_STEMS="$WORK/stems.txt"
read_stems "$TSV_REL" > "$TSV_STEMS"

# Test FILES by suffix, never a test DIRECTORY: tests/scripts/lib/*.sh is sourced and executed by apply workflows
# (apply-web-platform-infra.yml, apply-deploy-pipeline-fix.yml), so a directory exemption covers production code.
is_test_file() { # <path>
  local base="${1##*/}"
  [[ "$1" != .github/* ]] && [[ "$base" == *.test.* || "$base" == *.spec.* ]]
}

# CLOSED named lists, "path<TAB>exact hit-line count", measured at HEAD 2cd373fac9 outside knowledge-base/ and outside
# test files. A hit in any other file is a violation; a pinned file whose count moved (up or down to 0) is one too.
# 6b, `-var-file`: three non-suffix test files that spell the flag as prose or as a scanner fixture
# (#12867 J-a: test-jump-holder-gate.sh's SW2 apply-site parser lists it among the value-taking options).
PINNED_VARFILE=$'tests/scripts/argv-bearer-sweep/10-s8-s9.sh\t4
tests/scripts/test-apply-github-infra-mint-shape.sh\t1
tests/scripts/test-jump-holder-gate.sh\t1'
# 6d, an auto-loading tfvars name or a *.tfvars glob: ignore rules, docs and walkers that name the pattern to SKIP it.
# Files named .gitignore are exempt by name (an ignore rule reads and writes nothing).
# The apps/factory-orchestrator entries (#14326, ADR-352) name that root's committed runner.auto.tfvars, the staged
# runner_stage selector its wrappers and guards read and write; it is a different root from this fixture's.
PINNED_AUTOLOAD=$'.github/workflows/inngest-provision-rehearsal.yml\t1
apps/factory-orchestrator/README.md\t2
apps/factory-orchestrator/infra/runner-guards.tf\t2
apps/factory-orchestrator/infra/runner-host.tf\t1
apps/factory-orchestrator/infra/runner-variables.tf\t3
apps/factory-orchestrator/infra/scripts/create-betterstack-source.sh\t1
apps/factory-orchestrator/infra/scripts/runner-apply.sh\t5
apps/factory-orchestrator/infra/tests/runner-closed-sets.sh\t11
plugins/soleur/agents/engineering/infra/terraform-architect.md\t1
plugins/soleur/lib/heartbeat-live-reconcile.ts\t1
plugins/soleur/skills/launch-check/scripts/lib/safe-walk.sh\t1
scripts/lib/test-affected-paths.sh\t1'

# 6d, the one exemption by exact TEXT: the auto-load REFUSAL loop in tests/scripts/lib/apply-refusals.sh, which the main
# Terraform apply and its bridge recheck in apply-web-platform-infra.yml both source (#13737; one copy since #13826). It
# names the globs to refuse them, never to read or write one; its recovery text is the script's `rec` (APPLY_RECOVER in
# terraform-target-parity.test.ts), so a wording change there is not an edit here. Any other text on that line (an
# appended `cat … > ci.auto.tfvars`) is no longer this line, so it reds as a consumer.
APPLY_REFUSALS_REL='tests/scripts/lib/apply-refusals.sh'
AUTOLOAD_REFUSAL="$(cat <<'EOF'
for g in terraform.tfvars terraform.tfvars.json '*.auto.tfvars' '*.auto.tfvars.json' override.tf override.tf.json '*_override.tf' '*_override.tf.json'; do m="$(compgen -G "$g")" || continue; printf "::error::Terraform auto-loads %q here, refusing the apply (%s)\n" "$m" "$rec"; exit 1; done
EOF
)"

closed_hits() { # <row> <pinned> <- "path:lineno" lines on stdin -> violations
  awk -v row="$1" -v pinned="$2" '
    BEGIN { k = split(pinned, P, "\n"); for (i = 1; i <= k; i++) if (P[i] != "") { split(P[i], q, "\t"); want[q[1]] = q[2] + 0 } }
    $0 != "" { f = $0; sub(/:[0-9]+$/, "", f); ln = substr($0, length(f) + 2); got[f]++
               if (!(f in want)) printf "%s consumer: %s:%s\n", row, f, ln }
    END { for (f in want) {
            if (!(f in got)) printf "%s stale: %s is pinned but has no hit\n", row, f
            else if (got[f] != want[f]) printf "%s count: %s has %d hit lines (pinned %d)\n", row, f, got[f], want[f] } }'
}

# ---------------------------------------------------------------------------------------------------------------------
# Fixture parsing (rows 2-4)
# ---------------------------------------------------------------------------------------------------------------------

fixture_pairs() { # <fixture> -> "name<TAB>value" per assignment; "!unparsed<TAB>lineno" for any other code line
  # A one-element list of strings counts as its element (admin_ips).
  local line n=0 re='^[[:space:]]*([a-z_][a-z0-9_]*)[[:space:]]*=[[:space:]]*\[?"([^"]*)"\]?[[:space:]]*$'
  while IFS= read -r line || [[ -n "$line" ]]; do
    n=$((n + 1))
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    if [[ "$line" =~ $re ]]; then
      printf '%s\t%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
    else
      printf '!unparsed\t%s\n' "$n"
    fi
  done < "$1"
}
fixture_value() { # <fixture> <name> -> its value (empty when absent)
  fixture_pairs "$1" | awk -F'\t' -v n="$2" '$1 == n { print $2; exit }'
}
fixture_set() { # <in> <out> <name> <new-value>: rewrite one assignment's value into a copy
  awk -v n="$3" -v v="$4" '
    { if (match($0, "^[[:space:]]*" n "[[:space:]]*=")) { print substr($0, 1, RLENGTH) " \"" v "\""; next } print }' "$1" > "$2"
}
entropy() { # <string> -> Shannon entropy in bits/char, 3 decimals
  awk -v s="$1" 'BEGIN { n = length(s); if (n == 0) { printf "0.000\n"; exit }
    for (i = 1; i <= n; i++) c[substr(s, i, 1)]++
    h = 0; for (k in c) { p = c[k] / n; h -= p * log(p) / log(2) } printf "%.3f\n", h }'
}

# Shape regex and the variable it guards: from the ONE `webhook_hmac_shape_ok =` line of a server.tf.
shape_line() { # <server.tf> -> the anchor lines (expect exactly one)
  grep -E '^[[:space:]]*webhook_hmac_shape_ok[[:space:]]*=' "$1" || true
}

# The names without a default in every *.tf of the root (a variable block may sit in any file).
undefaulted() { # <directory> [<extra .tf file>]
  cat "$1"/*.tf ${2:+"$2"} | awk '
    /^variable "/ { split($0, q, "\""); name = q[2]; has = 0; if ($0 ~ /\}[[:space:]]*$/) { if ($0 !~ /default[[:space:]]*=/) print name; name = "" } next }
    name != "" && /^[[:space:]]+default[[:space:]]*=/ { has = 1 }
    name != "" && /^\}/ { if (!has) print name; name = "" }' | sort -u
}
# The TF_VAR_* names that the credentials step of the plan job writes to $GITHUB_ENV, from the PARSED workflow.
exported_names() { # <workflow>
  python3 - "$1" <<'PY'
import re, sys, yaml
steps = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["jobs"]["plan"]["steps"]
runs = [str(s.get("run", "")) for s in steps if s.get("name") == "Tier-A plan credentials (bounded substitutes)"]
print("\n".join(sorted({n for r in runs for n in re.findall(r"printf 'TF_VAR_([a-z0-9_]+)(?:=|<<)", r)})))
PY
}
NAMED_EXTRAS=$'sentry_dsn\nssh_key_path\nwebhook_deploy_secret_next'

r2() { # <fixture> <root directory> <workflow> [<extra .tf file>]
  local fx="$1" root="$2" wf="$3" extra="${4:-}" pairs names expected needed exported n s
  pairs="$(fixture_pairs "$fx")"
  if [[ "$pairs" == *'!unparsed'* ]]; then printf '2 unparsed: a code line that is not one "name = \\"value\\"" assignment\n'; fi
  names="$(printf '%s\n' "$pairs" | awk -F'\t' '$1 != "" && $1 != "!unparsed" { print $1 }' | sort)"
  if [[ -n "$(printf '%s\n' "$names" | uniq -d)" ]]; then printf '2 duplicate assignment\n'; fi
  needed="$(undefaulted "$root" "$extra")"
  exported="$(exported_names "$wf")"
  n="$(printf '%s\n' "$needed" | grep -c .)" || true
  if [[ "$n" -lt 20 ]]; then printf '2 floor: only %s variables without a default parsed (want >= 20)\n' "$n"; fi
  n="$(printf '%s\n' "$exported" | grep -c .)" || true
  if [[ "$n" -ne 5 ]]; then printf '2 floor: %s names exported by the credentials step (want 5)\n' "$n"; fi
  while IFS= read -r s; do
    [[ -n "$s" ]] || continue
    if ! cat "$root"/*.tf | grep -E "^variable \"${s}\"[[:space:]]*\\{" > /dev/null; then printf '2 undeclared: %s\n' "$s"; fi
    if [[ $'\n'"$exported"$'\n' == *$'\n'"$s"$'\n'* ]]; then printf '2 exported: %s would outrank the credentials step\n' "$s"; fi
  done <<< "$names"
  expected="$( { comm -23 <(printf '%s\n' "$needed") <(printf '%s\n' "$exported"); printf '%s\n' "$NAMED_EXTRAS"; } | sort -u)"
  while IFS= read -r s; do [[ -z "$s" ]] || printf '2 missing: %s has no line in the fixture\n' "$s"; done < <(comm -23 <(printf '%s\n' "$expected") <(printf '%s\n' "$names"))
  while IFS= read -r s; do [[ -z "$s" ]] || printf '2 extra: %s does not belong in the fixture\n' "$s"; done < <(comm -13 <(printf '%s\n' "$expected") <(printf '%s\n' "$names"))
}

r3() { # <fixture> <server.tf>
  local fx="$1" srv="$2" anchor n re var v short
  anchor="$(shape_line "$srv")"
  n="$(printf '%s\n' "$anchor" | grep -c .)" || true
  if [[ "$n" -ne 1 ]]; then printf '3 anchor: %s webhook_hmac_shape_ok lines (want 1)\n' "$n"; return 0; fi
  re="$(printf '%s\n' "$anchor" | sed -nE 's/.*regex\("([^"]*)".*/\1/p')"
  re="${re//\\\\/\\}"
  var="$(printf '%s\n' "$anchor" | sed -nE 's/.*var\.([a-z0-9_]+).*/\1/p')"
  if [[ -z "$re" || -z "$var" ]]; then printf '3 extraction: empty regex or variable from the anchor line\n'; return 0; fi
  v="$(fixture_value "$fx" "$var")"
  if ! [[ "$v" =~ $re ]]; then printf '3 value: the webhook value (%d chars) fails the server.tf shape regex\n' "${#v}"; fi
  short="${v:0:31}"
  if [[ "$short" =~ $re ]]; then printf '3 short: a 31-character copy passes the extracted regex (weak or empty regex)\n'; fi
}

r4() { # <fixture>
  local fx="$1" name v rest h
  while IFS=$'\t' read -r name v; do
    [[ -n "$name" && "$name" != '!unparsed' ]] || continue
    if [[ -z "$v" ]]; then
      if [[ "$name" != webhook_deploy_secret_next ]]; then printf '4 empty: %s has no value\n' "$name"; fi
      continue
    fi
    case "$name=$v" in
      webhook_deploy_secret_next=*) printf '4 empty: webhook_deploy_secret_next must stay empty\n'; continue ;;
      ssh_key_path=/tmp/ci_ssh_key.pub | cf_r2_account_id=4d5ba6f096b2686fbdd404167dd4e125) continue ;;
      sentry_dsn=https://0000placeholder0000@placeholder.invalid/1) continue ;;
    esac
    if [[ "$v" =~ ^[0-]+$ || "$v" =~ ^192\.0\.2\.[0-9]+/32$ ]]; then continue; fi
    if [[ "$v" != *placeholder* ]]; then printf '4 marker: %s has a value without the placeholder marker\n' "$name"; fi
    rest="${v//placeholder/}"
    h="$(entropy "$rest")"
    if ! awk -v h="$h" 'BEGIN { exit !(h < 3.0) }'; then printf '4 entropy: %s has %s bits/char beside the marker (want < 3.0)\n' "$name" "$h"; fi
  done < <(fixture_pairs "$fx")
}

# ---------------------------------------------------------------------------------------------------------------------
# Row 5: the one consumer
# ---------------------------------------------------------------------------------------------------------------------

r5() { # <script> <workflow> <fixture>
  python3 - "$1" "$2" "$3" <<'PY'
import re, sys
script, workflow, fixture = (open(p, encoding="utf-8").read() for p in sys.argv[1:4])
code = [l.strip() for l in script.replace("\\\n", " ").split("\n") if not l.strip().startswith("#")]
if code.count('FIXTURE="tests/pr-plan-inert' + '.tfvars"') != 1:
    print("5 name: the script does not name the fixture exactly once")
loop = [
    "for fixture_side in base head; do",
    'if [[ -f "$(side_dir "$fixture_side")/$FIXTURE" ]]; then',
    'args+=("-var-file=$(side_dir "$fixture_side")/$FIXTURE")',
    "fi",
    "done",
]
at = [i for i in range(len(code)) if code[i:i + len(loop)] == loop]
if len(at) != 1:
    print("5 loop: the base-then-head loop occurs %d times in the script (want 1)" % len(at))
if len([l for l in code if "args+=" in l or re.search(r"(^|\s)args=\((?!\))", l)]) != 1:
    print("5 args: something else adds to the plan's arguments")
plans = [l for l in code if re.search(r"terraform_closed\s+\S+\s+plan\s", l)]
if len(plans) != 1 or '"${args[@]}"' not in plans[0]:
    print('5 invoke: the one plan command does not pass "${args[@]}"')
if "pr-plan-inert" + ".tfvars" in workflow or "-var-file" in workflow:
    print("5 workflow: the workflow names the fixture or a -var-file")
dsn = re.compile(r'"https://[A-Za-z0-9]+@([A-Za-z0-9.-]+)/([0-9]+)"')
theirs = [dsn.search(l) for l in fixture.split("\n") if l.startswith("sentry_dsn")]
ours = [dsn.search(l) for l in code if "bastion_identity_dsn" in l]
if len(theirs) != 1 or len(ours) != 1 or not theirs[0] or not ours[0]:
    print("5 dsn: one well-formed DSN in the fixture and one in the script are wanted")
elif theirs[0][1] != ours[0][1] or theirs[0][2] == ours[0][2]:
    print("5 dsn: the two DSNs must share the ingest host and differ in the project")
# F8-I3 exempts the script, so its value is checked here, on the raw text: comments count too.
inert = "https://0000placeholder0000@placeholder.invalid/2"
named = [l for l in script.split("\n") if re.search(r"bastion_identity_dsn|SENTRY_ID_DSN|BASTION_IDENTITY_DSN", l, re.I)]
if len(named) != 1:
    print("5 dsn: %d lines of the script name the identity DSN (want 1)" % len(named))
elif 'bastion_identity_dsn = "%s"' % inert not in named[0]:
    print("5 dsn: the script's default is not the exact placeholder")
urls = re.findall(r"https?://[^\s/\"'@]+@[^\s/\"'@]+/[0-9]+", script, re.I)
if len(urls) != 1:
    print("5 dsn: the script holds %d DSN-shaped URLs (want 1)" % len(urls))
PY
}

# ---------------------------------------------------------------------------------------------------------------------
# Row 6 + walk floor: closed sets over the tracked tree
# ---------------------------------------------------------------------------------------------------------------------

# walk <listing> <override-dir> [<cached-hits> <cached-listing>] -> hits on stdout, "path:lineno:text" for the three
# closed-set needles (the fixture name, `-var-file`, AUTOLOAD_RE); the number of files handed to grep is written to
# $WORK/walk.count. Every listed path is read from the override dir when a copy sits there, else from the checkout. A mutant walk may pass the real walk's hits as a cache: the
# checkout files it did not override are then taken from the cache instead of re-reading ~24k files (only when the cached
# listing covers every one of them; row "M1 cached == full" proves the two agree).
# 6d needle: an auto-loading name (terraform.tfvars, *.auto.tfvars, and their .json forms) or a *.tfvars glob.
AUTOLOAD_RE='\.auto\.tfvars|terraform\.tfvars|\*\.tfvars'
walk() {
  local listing="$1" ovr="$2" cache_hits="${3:-}" cache_listing="${4:-}"
  local ovr_list="$WORK/walk.ovr" ovr_sel="$WORK/walk.sel" base_list="$WORK/walk.base" nb no
  if [[ -n "$ovr" && -d "$ovr" ]]; then
    (cd "$ovr" && find . -type f | sed 's|^\./||') > "$ovr_list"
  else
    : > "$ovr_list"
  fi
  if [[ -s "$ovr_list" ]]; then
    grep -vxF -f "$ovr_list" "$listing" > "$base_list" || true
    grep -xF -f "$ovr_list" "$listing" > "$ovr_sel" || true
    (cd "$ovr" && tr '\n' '\0' < "$ovr_sel" | xargs -0 -r grep -H -n -I -s -E -e 'pr-plan-inert\.tfvars' -e '-var-file' -e "$AUTOLOAD_RE" --) || true
  else
    cp "$listing" "$base_list"
    : > "$ovr_sel"
  fi
  if [[ -n "$cache_hits" && -f "$cache_hits" && -f "$cache_listing" \
        && -z "$(comm -23 <(sort -u "$base_list") <(sort -u "$cache_listing"))" ]]; then
    awk -F: 'NR == FNR { keep[$0] = 1; next } ($1 in keep)' "$base_list" "$cache_hits"
  else
    (tr '\n' '\0' < "$base_list" | xargs -0 -r grep -H -n -I -s -E -e 'pr-plan-inert\.tfvars' -e '-var-file' -e "$AUTOLOAD_RE" --) || true
  fi
  nb="$(grep -c . "$base_list")" || true
  no="$(grep -c . "$ovr_sel")" || true
  printf '%s\n' "$(( ${nb:-0} + ${no:-0} ))" > "$WORK/walk.count"
}

walk_floor() { # <walked> <expected>
  if [[ "$1" -ne "$2" ]]; then printf 'floor: the walk saw %s tracked files, git ls-files lists %s\n' "$1" "$2"; fi
}

# Knowledge-base paths 6a skips: session artifacts (plans, specs) and archives. A runbook is an executed procedure,
# so a runbook naming the fixture path is a violation.
KB_SKIP_6A='^knowledge-base/(project/(plans|specs)/|(.*/)?archive/)'

r6() { # <hits> <listing>
  local hits="$1" listing="$2" f p rest text want n ln
  local -A seen=()
  # (a) the files naming the fixture path, outside the KB_SKIP_6A artifacts
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    seen["$f"]=1
    case "$f" in
      "$FIXTURE_REL"|"$SUITE_REL"|"$SH_REL"|"$SH_SUITE_REL"|"$GI_REL"|"$SEO_REL") : ;;
      *) printf '6a extra: %s names the fixture path\n' "$f" ;;
    esac
  done < <(grep -F 'pr-plan-inert.tfvars' "$hits" | cut -d: -f1 | { grep -vE "$KB_SKIP_6A" || true; } | sort -u)
  for want in "$SUITE_REL" "$SH_REL" "$SH_SUITE_REL" "$GI_REL" "$SEO_REL"; do
    [[ -n "${seen[$want]:-}" ]] || printf '6a missing: %s does not name the fixture path\n' "$want"
  done
  # (b) every -var-file line: the script's one line, test files, or the PINNED_VARFILE closed list
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    f="${p%%:*}"; rest="${p#*:}"; text="${rest#*:}"; ln="${rest%%:*}"
    case "$f" in
      knowledge-base/*|"$SUITE_REL"|"$FIXTURE_REL") continue ;;
      "$SH_REL")
        text="${text#"${text%%[![:space:]]*}"}"
        # shellcheck disable=SC2016  # the script's literal text
        if [[ "$text" != 'args+=("-var-file=$(side_dir "$fixture_side")/$FIXTURE")' ]]; then printf '6b script line: %s\n' "$ln"; fi
        continue ;;
    esac
    if is_test_file "$f"; then continue; fi
    printf '%s:%s\n' "$f" "$ln"
  done < <(grep -F -e '-var-file' "$hits") | closed_hits 6b "$PINNED_VARFILE"
  n="$(grep -F -e '-var-file' "$hits" | awk -F: -v wf="$SH_REL" '$1 == wf { k++ } END { print k + 0 }')"
  if [[ "$n" -ne 1 ]]; then printf '6b script: %s -var-file lines in %s (want 1)\n' "$n" "$SH_REL"; fi
  # (c) the tracked *.tfvars* under the root
  local tv
  tv="$(grep -E "^${ROOT_REL}/(.*/)?[^/]*\\.tfvars[^/]*\$" "$listing" | sort)" || true
  if [[ "$tv" != "$FIXTURE_REL" ]]; then printf '6c tfvars set: [%s]\n' "$(printf '%s' "$tv" | paste -sd, -)"; fi
  # (d) every line naming an auto-loading name or a *.tfvars glob (a copy or concatenation into ci.auto.tfvars reads the
  # fixture with neither the fixture name nor -var-file): test files, .gitignore files, the fixture, or PINNED_AUTOLOAD
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    f="${p%%:*}"; rest="${p#*:}"; text="${rest#*:}"; ln="${rest%%:*}"
    case "$f" in
      knowledge-base/*|"$FIXTURE_REL"|.gitignore|*/.gitignore) continue ;;
    esac
    if is_test_file "$f"; then continue; fi
    [[ "$text" =~ $AUTOLOAD_RE ]] || continue
    if [[ "$f" == "$APPLY_REFUSALS_REL" && "${text#"${text%%[![:space:]]*}"}" == "$AUTOLOAD_REFUSAL" ]]; then continue; fi
    printf '%s:%s\n' "$f" "$ln"
  done < "$hits" | closed_hits 6d "$PINNED_AUTOLOAD"
  n=0
  while IFS= read -r p; do
    f="${p%%:*}"; rest="${p#*:}"; text="${rest#*:}"
    if [[ "$f" == "$APPLY_REFUSALS_REL" && "${text#"${text%%[![:space:]]*}"}" == "$AUTOLOAD_REFUSAL" ]]; then n=$((n + 1)); fi
  done < "$hits"
  if [[ "$n" -ne 1 ]]; then printf '6d refusal: %s exact auto-load refusal lines in %s (want 1: the loop both apply steps source)\n' "$n" "$APPLY_REFUSALS_REL"; fi
}

# ---------------------------------------------------------------------------------------------------------------------
# Row 1: tracking and ignore rules
# ---------------------------------------------------------------------------------------------------------------------

# ignored <gitignore> <path>: rc 0 when the root .gitignore given ignores <path> (a scratch repository holds only that file)
ignored() {
  local gi="$1" p="$2" d
  d="$(mktemp -d "$WORK/gi.XXXXXX")" || return 2
  assert_fixture_dir "$d"
  mkdir -p "$d/$ROOT_REL" || return 2
  cp "$gi" "$d/$ROOT_REL/.gitignore" || return 2
  (
    git_fixture_env "$d" || exit 2
    git -C "$d" init -q > /dev/null 2>&1 || exit 2
    git -C "$d" -c core.excludesFile=/dev/null check-ignore -q --no-index -- "$p"
  )
}

r1() { # <gitignore> <listing>
  local gi="$1" listing="$2" s t rc
  grep -qxF "$FIXTURE_REL" "$listing" || printf '1 untracked: the fixture is not in git ls-files\n'
  grep -qxF -- "$NEG_LINE" "$gi" || printf '1 negation: the exact line %s is absent\n' "$NEG_LINE"
  # ignored: 0 ignored, 1 not ignored, anything else a setup failure, which is a violation (never a pass).
  ignored "$gi" "$FIXTURE_REL"; rc=$?
  case $rc in 0) printf '1 ignored: the rules ignore the fixture\n' ;; 1) : ;; *) printf '1 setup: rc=%s for %s\n' "$rc" "$FIXTURE_REL" ;; esac
  for s in "$ROOT_REL/tests/x.auto.tfvars" "$ROOT_REL/tests/terraform.tfvars" "$ROOT_REL/terraform.tfvars" \
           "$ROOT_REL/x.auto.tfvars.json" "$ROOT_REL/terraform.tfvars.json" "$ROOT_REL/tests/x.auto.tfvars.json"; do
    ignored "$gi" "$s"; rc=$?
    case $rc in 0) : ;; 1) printf '1 sibling: %s is no longer ignored\n' "$s" ;; *) printf '1 setup: rc=%s for %s\n' "$rc" "$s" ;; esac
  done
  while IFS= read -r t; do
    [[ -n "$t" ]] || continue
    ignored "$gi" "$t"; rc=$?
    case $rc in 0) printf '1 tracked-but-ignored: %s\n' "$t" ;; 1) : ;; *) printf '1 setup: rc=%s for %s\n' "$rc" "$t" ;; esac
  done < <(grep -E "^${ROOT_REL}/(.*/)?[^/]*\\.tfvars[^/]*\$" "$listing" || true)
}

r7() { # <workflow or script> <stems-file>
  local wf="$1" stems="$2" s k=0 c
  while IFS= read -r s; do
    [[ -n "$s" ]] || continue
    k=$((k + 1))
    c="$(grep -ciF -- "$s" "$wf")" || true
    if [[ "${c:-0}" -ne 0 ]]; then printf '7 stem #%d: %s lines of %s spell it\n' "$k" "$c" "${wf##*/}"; fi
  done < "$stems"
}

# ---------------------------------------------------------------------------------------------------------------------
# REAL TREE
# ---------------------------------------------------------------------------------------------------------------------

echo "=== real tree ==="
LISTING="$WORK/listing.txt"
git -c core.quotePath=false ls-files > "$LISTING"
TRACKED_N="$(git ls-files | wc -l | tr -d ' ')"
HITS="$WORK/hits.txt"
walk "$LISTING" "" > "$HITS"
WALKED="$(cat "$WORK/walk.count")"

eq "1 git ls-files --error-unmatch finds the fixture" "$(git ls-files --error-unmatch -- "$FIXTURE_REL" > /dev/null 2>&1; echo $?)" "0"
# --no-index: without it check-ignore skips a TRACKED path and reports "not ignored" whatever the rules say.
eq "1 git check-ignore --no-index (full repository rules) does not match the fixture" "$(git check-ignore -q --no-index -- "$FIXTURE_REL"; echo $?)" "1"
eq "1 tracking and ignore rules hold" "$(r1 "$GI_REL" "$LISTING")" ""
eq "2 the fixture assigns exactly the names that the cold plan needs" "$(r2 "$FIXTURE_REL" "$ROOT_REL" "$WF_REL")" ""
eq "3 the webhook value fits the server.tf shape regex; a 31-char copy does not" "$(r3 "$FIXTURE_REL" "$SERVER_REL")" ""
eq "4 every value is a low-entropy placeholder" "$(r4 "$FIXTURE_REL")" ""
eq "5 the script passes both fixtures to its one plan; the workflow names neither" "$(r5 "$SH_REL" "$WF_REL" "$FIXTURE_REL")" ""
eq "6 closed sets (a) fixture-path files, (b) -var-file lines, (c) tracked tfvars, (d) auto-load names and globs" "$(r6 "$HITS" "$LISTING")" ""
eq "6 floor: the walk saw exactly the git ls-files count ($TRACKED_N)" "$(walk_floor "$WALKED" "$TRACKED_N")" ""
eq "7 at least 3 stems parsed from @stems" "$(stem_floor "$TSV_STEMS")" ""
eq "7 no stem is spelled anywhere in the workflow or the script" "$(r7 "$WF_REL" "$TSV_STEMS"; r7 "$SH_REL" "$TSV_STEMS")" ""

# ---------------------------------------------------------------------------------------------------------------------
# MUTATION MATRIX (temporary copies, same row functions)
# ---------------------------------------------------------------------------------------------------------------------

echo "=== mutation matrix ==="
landed() { # <name> <original> <mutant>
  eq "$1 landed (the mutant differs from its source)" "$(cmp -s "$2" "$3"; echo $?)" "1"
}
M="$WORK/m"; mkdir -p "$M"
FX_WEBHOOK_VAR="$(shape_line "$SERVER_REL" | sed -nE 's/.*var\.([a-z0-9_]+).*/\1/p')"
STEM0_LC="$(head -n 1 "$TSV_STEMS" | tr '[:upper:]' '[:lower:]')"

# M1: a second consumer of the fixture in apply-web-platform-infra.yml
O1="$M/o1"; mkdir -p "$O1/.github/workflows"
cp .github/workflows/apply-web-platform-infra.yml "$O1/.github/workflows/apply-web-platform-infra.yml"
printf '          terraform apply -var-file=tests/pr-plan-inert.tfvars\n' >> "$O1/.github/workflows/apply-web-platform-infra.yml"
landed "M1" .github/workflows/apply-web-platform-infra.yml "$O1/.github/workflows/apply-web-platform-infra.yml"
walk "$LISTING" "$O1" "$HITS" "$LISTING" > "$M/h1"
# The cache is an optimisation, never a different answer: one full uncached re-walk of the same mutant must agree.
walk "$LISTING" "$O1" > "$M/h1.full"
eq "M1 the cached mutant walk equals a full re-walk ($(grep -c . "$M/h1") hit lines)" "$(cmp -s <(sort "$M/h1") <(sort "$M/h1.full"); echo $?)" "0"
OUT="$(r6 "$M/h1" "$LISTING")"
has "M1 RED on 6a (a second file names the fixture)" "$OUT" "6a extra: .github/workflows/apply-web-platform-infra.yml"
has "M1 RED on 6b (a -var-file outside the script)" "$OUT" "6b consumer: .github/workflows/apply-web-platform-infra.yml"

# M2: a glob -var-file (no fixture name) in scripts/inngest-key-rotate.sh
O2="$M/o2"; mkdir -p "$O2/scripts"
cp scripts/inngest-key-rotate.sh "$O2/scripts/inngest-key-rotate.sh"
printf '  terraform plan -var-file=tests/*.tfvars\n' >> "$O2/scripts/inngest-key-rotate.sh"
landed "M2" scripts/inngest-key-rotate.sh "$O2/scripts/inngest-key-rotate.sh"
walk "$LISTING" "$O2" "$HITS" "$LISTING" > "$M/h2"
OUT="$(r6 "$M/h2" "$LISTING")"
has "M2 RED on 6b (a glob -var-file outside the script)" "$OUT" "6b consumer: scripts/inngest-key-rotate.sh"
eq "M2 is not caught by 6a (no fixture name), so 6b is what turns it red" "$(printf '%s\n' "$OUT" | grep -c '^6a extra')" "0"

# M3: a tracked auto-loading copy of the fixture
O3="$M/o3"; mkdir -p "$O3/$ROOT_REL/tests"
cp "$FIXTURE_REL" "$O3/$ROOT_REL/tests/pr-plan-inert.auto.tfvars"
L3="$M/listing3.txt"; { cat "$LISTING"; printf '%s\n' "$ROOT_REL/tests/pr-plan-inert.auto.tfvars"; } > "$L3"
landed "M3" "$LISTING" "$L3"
walk "$L3" "$O3" "$HITS" "$LISTING" > "$M/h3"
has "M3 RED on 6c (a second tracked tfvars under the root)" "$(r6 "$M/h3" "$L3")" "6c tfvars set:"
has "M3 RED on 1 (a tracked file the rules ignore)" "$(r1 "$GI_REL" "$L3")" "1 tracked-but-ignored: $ROOT_REL/tests/pr-plan-inert.auto.tfvars"

# replaced <source> <copy> <old> <new>: one exact edit (an absent anchor leaves the copy equal, and `landed` reds)
replaced() {
  python3 - "$@" <<'PY'
import sys
src, out, old, new = sys.argv[1:5]
text = open(src, encoding="utf-8").read()
open(out, "w", encoding="utf-8").write(text.replace(old, new, 1))
PY
}
# M4: each side planned with its own fixture only
S4="$M/s4.sh"
replaced "$SH_REL" "$S4" 'for fixture_side in base head; do' 'for fixture_side in "$side"; do'
landed "M4" "$SH_REL" "$S4"
has "M4 RED on 5 (the base-then-head loop is gone)" "$(r5 "$S4" "$WF_REL" "$FIXTURE_REL")" "5 loop:"

# M5: the fixture's DSN on another ingest host; the workflow passing the fixture itself again
F5="$M/fx5.tfvars"
replaced "$FIXTURE_REL" "$F5" '@placeholder.invalid/1' '@other.invalid/1'
landed "M5" "$FIXTURE_REL" "$F5"
has "M5 RED on 5 (the bastion's precondition would refuse the pair)" "$(r5 "$SH_REL" "$WF_REL" "$F5")" "5 dsn: the two"
W5="$M/wf5.yml"
{ cat "$WF_REL"; printf '# -var-file=tests/pr-plan-inert.tfvars\n'; } > "$W5"
has "M5b RED on 5 (the workflow names the fixture)" "$(r5 "$SH_REL" "$W5" "$FIXTURE_REL")" "5 workflow:"
# M5c to M5f: F8-I3 of tests/scripts/test-bastion-host-replace-gate.sh does not read the script, so row 5 must see each of
# these. The key and the project are synthetic.
D5='https://a1b2c3d4a1b2c3d4a1b2c3d4a1b2c3d4@ingest.example/77'
S5C="$M/s5c.sh"
replaced "$SH_REL" "$S5C" '0000placeholder0000@placeholder.invalid/2' 'a1b2c3d4a1b2c3d4a1b2c3d4a1b2c3d4@placeholder.invalid/2'
landed "M5c" "$SH_REL" "$S5C"
has "M5c RED on 5 (another key on the placeholder host)" "$(r5 "$S5C" "$WF_REL" "$FIXTURE_REL")" "5 dsn: the script's default is not the exact placeholder"
S5D="$M/s5d.sh"
{ cat "$SH_REL"; printf '# %s\n' "$D5"; } > "$S5D"
landed "M5d" "$SH_REL" "$S5D"
has "M5d RED on 5 (a DSN in a comment that does not name the output)" "$(r5 "$S5D" "$WF_REL" "$FIXTURE_REL")" "5 dsn: the script holds 2 DSN-shaped URLs"
S5E="$M/s5e.sh"
replaced "$SH_REL" "$S5E" '@placeholder.invalid/2"' "@placeholder.invalid/2\" # ${D5/@/:legacy@}"
landed "M5e" "$SH_REL" "$S5E"
has "M5e RED on 5 (a second DSN, in the old key:secret form, on the default's line)" "$(r5 "$S5E" "$WF_REL" "$FIXTURE_REL")" "5 dsn: the script holds 2 DSN-shaped URLs"
S5F="$M/s5f.sh"
# shellcheck disable=SC2016  # the mutant's literal text
{ cat "$SH_REL"; printf '%s\n' 'echo "$SENTRY_ID_DSN"'; } > "$S5F"
landed "M5f" "$SH_REL" "$S5F"
has "M5f RED on 5 (the other spelling that F8-I3 knows)" "$(r5 "$S5F" "$WF_REL" "$FIXTURE_REL")" "5 dsn: 2 lines of the script name the identity DSN"

# M6: the webhook value shortened to 31 characters
F6="$M/fx6.tfvars"
V0="$(fixture_value "$FIXTURE_REL" "$FX_WEBHOOK_VAR")"
fixture_set "$FIXTURE_REL" "$F6" "$FX_WEBHOOK_VAR" "${V0:0:31}"
landed "M6" "$FIXTURE_REL" "$F6"
has "M6 RED on 3 (a 31-character webhook value)" "$(r3 "$F6" "$SERVER_REL")" "3 value:"

# M7: a TF_VAR_<stem> comment line in the workflow
W7="$M/wf7.yml"
{ cat "$WF_REL"; printf '# TF_VAR_%s\n' "$STEM0_LC"; } > "$W7"
landed "M7" "$WF_REL" "$W7"
has "M7 RED on 7 (a comment spells a stem)" "$(r7 "$W7" "$TSV_STEMS")" "7 stem #1:"

# M8: an extra assignment, a misspelled name, a dropped name, the live token's name, a new variable without a default
F8A="$M/fx8a.tfvars"
{ cat "$FIXTURE_REL"; printf 'extra_inert_name = "0000placeholder"\n'; } > "$F8A"
landed "M8a" "$FIXTURE_REL" "$F8A"
OUT="$(r2 "$F8A" "$ROOT_REL" "$WF_REL")"
has "M8a RED on 2 (an extra assignment)" "$OUT" "2 extra: extra_inert_name"
has "M8a RED on 2 (and it is undeclared)" "$OUT" "2 undeclared: extra_inert_name"
F8B="$M/fx8b.tfvars"
sed -E "s/^${FX_WEBHOOK_VAR}_next([[:space:]]*=)/${FX_WEBHOOK_VAR}_nxet\\1/" "$FIXTURE_REL" > "$F8B"
landed "M8b" "$FIXTURE_REL" "$F8B"
OUT="$(r2 "$F8B" "$ROOT_REL" "$WF_REL")"
has "M8b RED on 2 (a misspelled name is undeclared)" "$OUT" "2 undeclared: ${FX_WEBHOOK_VAR}_nxet"
has "M8b RED on 2 (and the right name is missing)" "$OUT" "2 missing: ${FX_WEBHOOK_VAR}_next"
F8C="$M/fx8c.tfvars"
grep -vE '^resend_api_key ' "$FIXTURE_REL" > "$F8C" || true
landed "M8c" "$FIXTURE_REL" "$F8C"
has "M8c RED on 2 (a needed name has no line)" "$(r2 "$F8C" "$ROOT_REL" "$WF_REL")" "2 missing: resend_api_key"
F8D="$M/fx8d.tfvars"
{ cat "$FIXTURE_REL"; printf 'hcloud_token = "0000placeholder"\n'; } > "$F8D"
landed "M8d" "$FIXTURE_REL" "$F8D"
has "M8d RED on 2 (the live token's name in the fixture)" "$(r2 "$F8D" "$ROOT_REL" "$WF_REL")" "2 exported: hcloud_token"
T8E="$M/new.tf"
printf 'variable "brand_new_token" {\n  type      = string\n  sensitive = true\n}\n' > "$T8E"
has "M8e RED on 2 (a new variable without a default)" "$(r2 "$FIXTURE_REL" "$ROOT_REL" "$WF_REL" "$T8E")" "2 missing: brand_new_token"
has "M8f RED on 2 (a renamed credentials step exports nothing)" "$(replaced "$WF_REL" "$M/wf8.yml" 'name: Tier-A plan credentials (bounded substitutes)' 'name: x'; r2 "$FIXTURE_REL" "$ROOT_REL" "$M/wf8.yml")" "2 floor: 0 names exported"

# M9: the .gitignore negation deleted
G9="$M/gitignore9"
grep -vxF -- "$NEG_LINE" "$GI_REL" > "$G9" || true
landed "M9" "$GI_REL" "$G9"
OUT="$(r1 "$G9" "$LISTING")"
has "M9 RED on 1 (the exact negation line is absent)" "$OUT" "1 negation:"
has "M9 RED on 1 (the rules now ignore the fixture)" "$OUT" "1 ignored:"

# M22: the scratch repository cannot be built; row 1 must report a setup failure, never read it as "not ignored"
has "M22 RED on 1 (a setup failure is a violation, not a pass)" \
  "$( git_fixture_env() { return 2; }; r1 "$GI_REL" "$LISTING" )" "1 setup: rc=2 for $FIXTURE_REL"

# M10: a walk that checked nothing
L10="$M/listing10.txt"; : > "$L10"
landed "M10" "$LISTING" "$L10"
walk "$L10" "" > "$M/h10"
W10="$(cat "$WORK/walk.count")"
has "M10 RED on the walk floor (0 files walked)" "$(walk_floor "$W10" "$TRACKED_N")" "floor: the walk saw 0 tracked files"

# M11: a high-entropy webhook value with no placeholder marker (built at runtime; it fits the shape regex, so only row 4 sees it)
F11="$M/fx11.tfvars"
HI="$(printf '%s' {a..z} {A..Z} {0..9} a b)"
fixture_set "$FIXTURE_REL" "$F11" "$FX_WEBHOOK_VAR" "$HI"
landed "M11" "$FIXTURE_REL" "$F11"
OUT="$(r4 "$F11")"
has "M11 RED on 4 (the marker arm: a value without placeholder)" "$OUT" "4 marker:"
has "M11 RED on 4 (the entropy arm: a value at or above 3.0 bits/char)" "$OUT" "4 entropy:"

F11B="$M/fx11b.tfvars"
fixture_set "$FIXTURE_REL" "$F11B" "$FX_WEBHOOK_VAR" "placeholder$HI"
landed "M11b" "$FIXTURE_REL" "$F11B"
has "M11b RED on 4 (the marker does not excuse a high-entropy value)" "$(r4 "$F11B")" "4 entropy: $FX_WEBHOOK_VAR"

# M12: the empty _next value made non-empty
F12="$M/fx12.tfvars"
fixture_set "$FIXTURE_REL" "$F12" "${FX_WEBHOOK_VAR}_next" "0000placeholder0000"
landed "M12" "$FIXTURE_REL" "$F12"
has "M12 RED on 4 (the _next value must stay empty)" "$(r4 "$F12")" "4 empty: webhook_deploy_secret_next"

# M13: the *.tfvars.json ignore line deleted
G13="$M/gitignore13"
grep -vxF -- '*.tfvars.json' "$GI_REL" > "$G13" || true
landed "M13" "$GI_REL" "$G13"
has "M13 RED on 1 (an auto-loading .json sibling is no longer ignored)" "$(r1 "$G13" "$LISTING")" "1 sibling: $ROOT_REL/x.auto.tfvars.json"

# M14: a glob -var-file in a tests/scripts/lib file that an apply workflow sources (no directory exemption)
O14="$M/o14"; mkdir -p "$O14/tests/scripts/lib"
cp tests/scripts/lib/stock-preflight-gate.sh "$O14/tests/scripts/lib/stock-preflight-gate.sh"
# shellcheck disable=SC2016  # the ${...} is the mutant's literal text, never expanded here
printf '%s\n' 'terraform apply -var-file="${VARFILE:-tests/*.tfvars}"' >> "$O14/tests/scripts/lib/stock-preflight-gate.sh"
landed "M14" tests/scripts/lib/stock-preflight-gate.sh "$O14/tests/scripts/lib/stock-preflight-gate.sh"
walk "$LISTING" "$O14" "$HITS" "$LISTING" > "$M/h14"
has "M14 RED on 6b (a -var-file in an apply-sourced tests/ library)" "$(r6 "$M/h14" "$LISTING")" "6b consumer: tests/scripts/lib/stock-preflight-gate.sh:"

# M15: the fixture concatenated into an auto-loading name (neither the fixture name nor -var-file)
O15="$M/o15"; mkdir -p "$O15/.github/workflows"
cp .github/workflows/apply-web-platform-infra.yml "$O15/.github/workflows/apply-web-platform-infra.yml"
printf '          ( cd apps/web-platform/infra && cat tests/*.tfvars > ci.auto.tfvars )\n' >> "$O15/.github/workflows/apply-web-platform-infra.yml"
landed "M15" .github/workflows/apply-web-platform-infra.yml "$O15/.github/workflows/apply-web-platform-infra.yml"
walk "$LISTING" "$O15" "$HITS" "$LISTING" > "$M/h15"
OUT="$(r6 "$M/h15" "$LISTING")"
has "M15 RED on 6d (a write to an auto-loading name)" "$OUT" "6d consumer: .github/workflows/apply-web-platform-infra.yml:"
eq "M15 is not caught by 6a or 6b, so 6d is what turns it red" "$(printf '%s\n' "$OUT" | grep -c '^6[ab] ')" "0"

# M16: a second auto-load line in a PINNED file (the count arm of the closed list)
O16="$M/o16"; mkdir -p "$O16/plugins/soleur/skills/launch-check/scripts/lib"
cp plugins/soleur/skills/launch-check/scripts/lib/safe-walk.sh "$O16/plugins/soleur/skills/launch-check/scripts/lib/safe-walk.sh"
# shellcheck disable=SC2016  # literal mutant text
printf '%s\n' 'cp "$F" terraform.tfvars' >> "$O16/plugins/soleur/skills/launch-check/scripts/lib/safe-walk.sh"
landed "M16" plugins/soleur/skills/launch-check/scripts/lib/safe-walk.sh "$O16/plugins/soleur/skills/launch-check/scripts/lib/safe-walk.sh"
walk "$LISTING" "$O16" "$HITS" "$LISTING" > "$M/h16"
has "M16 RED on 6d (a pinned file gained a hit line)" "$(r6 "$M/h16" "$LISTING")" "6d count: plugins/soleur/skills/launch-check/scripts/lib/safe-walk.sh has 2 hit lines (pinned 1)"

# M17: a pinned -var-file file that lost its hit (the stale arm of the closed list)
O17="$M/o17"; mkdir -p "$O17/tests/scripts"
grep -vF -e '-var-file' tests/scripts/test-apply-github-infra-mint-shape.sh > "$O17/tests/scripts/test-apply-github-infra-mint-shape.sh" || true
landed "M17" tests/scripts/test-apply-github-infra-mint-shape.sh "$O17/tests/scripts/test-apply-github-infra-mint-shape.sh"
walk "$LISTING" "$O17" "$HITS" "$LISTING" > "$M/h17"
has "M17 RED on 6b (a pinned entry with no hit is stale)" "$(r6 "$M/h17" "$LISTING")" "6b stale: tests/scripts/test-apply-github-infra-mint-shape.sh"

# M18: a runbook prescribing the fixture (knowledge-base/ is skipped by 6a only for plans, specs and archives)
RB='knowledge-base/engineering/operations/runbooks/inngest-luks-cutover-6894.md'
if [[ -f "$RB" ]]; then
  O18="$M/o18"; mkdir -p "$O18/${RB%/*}"
  cp "$RB" "$O18/$RB"
  printf '    terraform apply -var-file=tests/pr-plan-inert.tfvars\n' >> "$O18/$RB"
  landed "M18" "$RB" "$O18/$RB"
  walk "$LISTING" "$O18" "$HITS" "$LISTING" > "$M/h18"
  has "M18 RED on 6a (a runbook names the fixture path)" "$(r6 "$M/h18" "$LISTING")" "6a extra: $RB"
else
  # A checkout without knowledge-base/ (a sandbox copy) cannot build this mutant; fail loudly, never skip silently.
  eq "M18 needs $RB (absent in this checkout)" "absent" "present"
  eq "M18 landed (not built)" "absent" "present"
fi

# M21: the seo-config-rules.test.ts exemption is widened so it no longer names the fixture (e.g. a tests/ prefix check)
O21="$M/o21"; mkdir -p "$O21/${SEO_REL%/*}"
grep -v 'pr-plan-inert\.tfvars' "$SEO_REL" > "$O21/$SEO_REL" || true
landed "M21" "$SEO_REL" "$O21/$SEO_REL"
walk "$LISTING" "$O21" "$HITS" "$LISTING" > "$M/h21"
has "M21 RED on 6a (a required reader stopped naming the fixture)" "$(r6 "$M/h21" "$LISTING")" "6a missing: $SEO_REL does not name the fixture path"

# M19: the plan command no longer passes the arguments
S19="$M/s19.sh"
replaced "$SH_REL" "$S19" ' "${args[@]}" 2>&1' ' 2>&1'
landed "M19" "$SH_REL" "$S19"
has "M19 RED on 5 (the plan command drops \"\${args[@]}\")" "$(r5 "$S19" "$WF_REL" "$FIXTURE_REL")" "5 invoke:"

# M20: an argument appended after the loop
S20="$M/s20.sh"
replaced "$SH_REL" "$S20" '  log_fence_open
  terraform_closed "$dir" init' '  args+=("-var=x=1")
  log_fence_open
  terraform_closed "$dir" init'
landed "M20" "$SH_REL" "$S20"
has "M20 RED on 5 (something else adds to the arguments)" "$(r5 "$S20" "$WF_REL" "$FIXTURE_REL")" "5 args:"

# M23: a write appended to the AUTOLOAD_REFUSAL line (the exemption is by exact text, so the line is a consumer again)
O23="$M/o23"; mkdir -p "$O23/tests/scripts/lib"
python3 - "$APPLY_REFUSALS_REL" "$O23/$APPLY_REFUSALS_REL" <<'PY'
import sys
src = open(sys.argv[1], encoding="utf-8").read()
old = "refusing the apply (%s)\\n\" \"$m\" \"$rec\"; exit 1; done\n"
assert src.count(old) == 1
open(sys.argv[2], "w", encoding="utf-8").write(src.replace(old, old[:-1] + "; cat tests/*.tfvars > ci.auto.tfvars\n", 1))
PY
landed "M23" "$APPLY_REFUSALS_REL" "$O23/$APPLY_REFUSALS_REL"
walk "$LISTING" "$O23" "$HITS" "$LISTING" > "$M/h23"
OUT="$(r6 "$M/h23" "$LISTING")"
has "M23 RED on 6d (a write appended to the exempt refusal line is a consumer)" "$OUT" "6d consumer: $APPLY_REFUSALS_REL:"
has "M23 RED on 6d (the exact refusal count drops to 0)" "$OUT" "6d refusal: 0 exact auto-load refusal lines"

echo "=== harness rows ==="
# (a) an empty @stems record trips the floor of 3
T_A="$M/tsv_a.tsv"
sed -E 's/^@stems[[:space:]].*$/@stems /' "$TSV_REL" > "$T_A"
landed "Ha" "$TSV_REL" "$T_A"
read_stems "$T_A" > "$M/stems_a.txt"
has "Ha an empty @stems record trips the 3-stem floor" "$(stem_floor "$M/stems_a.txt")" "7 floor: only 0 stems parsed"

# (b) a non-canonical 64-character placeholder webhook value must PASS rows 2-4
F_B="$M/fx_b.tfvars"
fixture_set "$FIXTURE_REL" "$F_B" "$FX_WEBHOOK_VAR" "00000000000000000000000000000000000000000000000000000placeholder"
landed "Hb" "$FIXTURE_REL" "$F_B"
eq "Hb passes row 2" "$(r2 "$F_B" "$ROOT_REL" "$WF_REL")" ""
eq "Hb passes row 3" "$(r3 "$F_B" "$SERVER_REL")" ""
eq "Hb passes row 4" "$(r4 "$F_B")" ""

# (c) the lines in another order must PASS
F_C="$M/fx_c.tfvars"
tac "$FIXTURE_REL" > "$F_C"
landed "Hc" "$FIXTURE_REL" "$F_C"
eq "Hc passes rows 2-5" "$(r2 "$F_C" "$ROOT_REL" "$WF_REL"; r3 "$F_C" "$SERVER_REL"; r4 "$F_C"; r5 "$SH_REL" "$WF_REL" "$F_C")" ""

echo
# MIN_CASES is the measured count; a `-lt` floor (only a removed assertion trips it), moved up by hand when rows are added.
MIN_CASES=93
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'pr-plan-inert-tfvars: FAIL (only %d assertions ran; floor %d - the suite may have been truncated)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf 'pr-plan-inert-tfvars: FAIL (accounting: passes+fails=%d != cases=%d; a verdict helper was neutered)\n' "$((passes + fails))" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'pr-plan-inert-tfvars: FAIL (%d of %d assertions failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf '%d assertions passed\n' "$cases"
printf 'pr-plan-inert-tfvars: PASS\n'
