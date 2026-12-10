#!/usr/bin/env bash
#
# Tests for fix-round-seats.sh — the single path→seat map consumed by both the
# `none`-tier panel gating and the post-panel fix-commit targeted round (ADR-267).
#
# The suite needs NO filesystem fixtures for the path→seat map — the SUT is a
# pure argv→stdout function, so every arm is an invocation plus a stdout/stderr
# assertion. The one exception is the generator's --artifact-dir rows (G3), which
# build a throwaway directory of empty seat files under a mktemp -d root.
#
# Mutation axes covered (Guard 1 of the 9399 plan): per-arm membership, the
# code-quality floor on unmatched source, multi-area unions, registry
# validation of emitted AND --finding-seats tokens, the forged-token drop, and
# the empty-diff contract.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$(cd "${DIR}/../scripts" && pwd)/fix-round-seats.sh"
WORKFLOW="$(cd "${DIR}/../workflows" && pwd)/review.workflow.js"
GEN="$(cd "${DIR}/../scripts" && pwd)/review-seats-token.sh"

passes=0
fails=0
# INDEPENDENT case counter (ADR-193): moves in assert(), never in the verdict
# helpers — a counter owned by pass()/fail() dies with the verdict it counts.
CASES=0

pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() {
  fails=$((fails + 1))
  printf '  FAIL %s\n' "$1"
  [[ -n "${2:-}" ]] && printf '       %s\n' "$2"
  return 0
}

assert() {
  CASES=$((CASES + 1))
  if eval "$2"; then
    pass "$1"
  else
    fail "$1" "${3:-$2}"
  fi
}

printf '\n=== fix-round-seats ===\n\n'

[[ -f "$SUT" ]] || {
  printf '\n[FATAL] SUT missing at %s — nothing to test.\n' "$SUT" >&2
  exit 1
}
[[ -f "$WORKFLOW" ]] || {
  printf '\n[FATAL] workflow missing at %s — registry cannot be derived.\n' "$WORKFLOW" >&2
  exit 1
}

# Canonical seat registry, DERIVED — not restated. Agent-type leaves come from
# the workflow's DIMENSIONS registry; the deterministic/non-agent seats the
# workflow carries (shellcheck, anti-slop, gdpr) plus the SKILL-only
# structural-enumeration seat are appended explicitly.
registry() {
  grep -oE "agentType: 'soleur:[a-z:-]+'" "$WORKFLOW" | tr -d "'" | awk -F: '{print $NF}'
  printf '%s\n' shellcheck anti-slop gdpr-gate structural-enumeration code-simplicity-reviewer
}

run() { # $1=label; rest=args — captures stdout, stderr, rc without a subshell race
  local label; label="$1"; : "$label"; shift
  OUT="$(bash "$SUT" "$@" 2>"$TMPERR")"; RC=$?
  ERR="$(cat "$TMPERR")"
}
TMPERR="$(mktemp -t fixseats-err.XXXXXXXX)"
ADIR_ROOT="$(mktemp -d -t fixseats-art.XXXXXXXX)"
case "$ADIR_ROOT" in /*/*) ;; *) printf '[FATAL] bad artifact root %s\n' "$ADIR_ROOT" >&2; exit 2 ;; esac
trap 'rm -f "$TMPERR"; rm -rf "$ADIR_ROOT"' EXIT

# rung: run the generator (review-seats-token.sh) the way run() runs the map.
rung() { # $1=label; rest=args
  local label; label="$1"; : "$label"; shift
  OUT="$(bash "$GEN" "$@" 2>"$TMPERR")"; RC=$?
  ERR="$(cat "$TMPERR")"
}

# ── ARM 1: migration path → data-integrity + data-migration (+ deploy-verify) ──
run mig --files 'apps/web-platform/supabase/migrations/20990101000000_x.sql'
assert "migration path exits 0" '[[ "$RC" -eq 0 ]]' "rc=$RC err=$ERR"
assert "migration path emits data-integrity-guardian" \
  'grep -qx "data-integrity-guardian" <<<"$OUT"' "out=$OUT"
assert "migration path emits data-migration-expert" \
  'grep -qx "data-migration-expert" <<<"$OUT"' "out=$OUT"
assert "migration path emits deployment-verification-agent" \
  'grep -qx "deployment-verification-agent" <<<"$OUT"' "out=$OUT"

# ── ARM 2: floor — an unmatched source path still emits code-quality-analyst ──
# `scripts/lib/` hits no area arm (not web-platform, not plugins/soleur), so the
# only mapped seat is the deterministic SAST one — the floor must still fire.
run floor --files 'scripts/lib/foo.py'
assert "unmatched source emits code-quality floor" \
  '[[ "$RC" -eq 0 ]] && grep -qx "code-quality-analyst" <<<"$OUT"' "rc=$RC out=$OUT"
assert "unmatched source also emits semgrep (source extension)" \
  'grep -qx "semgrep-sast" <<<"$OUT"' "out=$OUT"
# Golden output pins membership AND order AND suppression: nothing else may be
# emitted for a lone unmatched source path.
assert "unmatched source emits EXACTLY code-quality + semgrep, in order" \
  '[[ "$OUT" == $'"'"'code-quality-analyst\nsemgrep-sast'"'"' ]]' "out=$OUT"
assert "unmatched source names the path on stderr (unmapped-paths)" \
  'grep -q "unmapped-paths: scripts/lib/foo.py" <<<"$ERR"' "err=$ERR"

# ── ARM 2b: TypeScript module extensions (.mts, .cts) are source files ────────
# They are also TS_RE members, so the TypeScript reviewer joins the floor (ARM 15).
for ext in mts cts; do
  run "floor-$ext" --files "scripts/lib/foo.$ext"
  assert "unmatched .$ext source emits EXACTLY code-quality + typescript-reviewer + semgrep, in order" \
    '[[ "$RC" -eq 0 && "$OUT" == $'"'"'code-quality-analyst\ntypescript-reviewer\nsemgrep-sast'"'"' ]]' "ext=$ext rc=$RC out=$OUT"
done

# ── ARM 3: multi-area union does not stop at the first member ─────────────────
run multi --files $'plugins/soleur/skills/review/test/fix-round-seats.test.sh\napps/web-platform/supabase/migrations/20990101000000_x.sql'
assert "test file + migration yields BOTH test-design and data-integrity" \
  'grep -qx "test-design-reviewer" <<<"$OUT" && grep -qx "data-integrity-guardian" <<<"$OUT"' "out=$OUT"
assert "test file + .sh extension also yields shellcheck" \
  'grep -qx "shellcheck" <<<"$OUT"' "out=$OUT"

# ── ARM 4: every emitted token resolves against the canonical registry ────────
run reg --files $'apps/web-platform/supabase/migrations/20990101000000_x.sql\napps/web-platform/server/auth.ts\nplugins/soleur/skills/review/test/fix-round-seats.test.sh'
_reg="$(registry | sort -u)"
_bad="$(comm -23 <(sort -u <<<"$OUT") <(printf '%s\n' "$_reg"))"
assert "all emitted seats resolve against the derived registry" \
  '[[ -z "$_bad" ]]' "unregistered: $_bad"

# ── ARM 5: --finding-seats unions the reporting seat ──────────────────────────
run find --files 'docs/guide.md' --finding-seats user-impact-reviewer
assert "finding-seat unions into an otherwise path-empty round" \
  '[[ "$RC" -eq 0 ]] && grep -qx "user-impact-reviewer" <<<"$OUT"' "rc=$RC out=$OUT"

# ── ARM 6: forged / unknown --finding-seats tokens never reach stdout ──────────
run forge --files 'docs/guide.md' --finding-seats $'security-sentinel\nBUG-INJECTED'
assert "newline-forged token is dropped, not echoed" \
  '! grep -qx "BUG-INJECTED" <<<"$OUT"' "out=$OUT"
assert "newline-forged token warns on stderr" \
  'grep -q "unknown-seat:" <<<"$ERR"' "err=$ERR"
assert "the real seat in the same arg survives" \
  'grep -qx "security-sentinel" <<<"$OUT"' "out=$OUT"
run unk --files 'docs/guide.md' --finding-seats 'not-a-seat'
assert "unknown seat name dropped with warning" \
  '[[ "$RC" -eq 0 ]] && ! grep -qx "not-a-seat" <<<"$OUT" && grep -q "unknown-seat: not-a-seat" <<<"$ERR"' \
  "rc=$RC out=$OUT err=$ERR"

# ── ARM 7: empty --files is a distinct exit-0 contract ────────────────────────
run empty --files ''
assert "empty file list exits 0 with empty stdout" \
  '[[ "$RC" -eq 0 && -z "$OUT" ]]' "rc=$RC out=$OUT"
assert "empty file list notes it on stderr" \
  'grep -q "note: empty fix diff" <<<"$ERR"' "err=$ERR"

# NB: sensitive-path fixtures name a NONEXISTENT path on purpose — the
# battery-tag-authorship closure walks filesystem-real path mentions, and a
# fixture naming a file that runs `git fetch`/`pull` would drag it into the
# battery's offender census (measured live: session-sync.ts, 3 offenders).
# ── ARM 8: sensitive path → security-sentinel ─────────────────────────────────
run sens --files 'apps/web-platform/lib/stripe/__fixture__.ts'
assert "sensitive path emits security-sentinel" \
  'grep -qx "security-sentinel" <<<"$OUT"' "out=$OUT"

# ── ARM 9: docs-only path emits no seats (floor is source-only) ───────────────
run docs --files 'README.md'
assert "non-source unmatched path emits nothing" \
  '[[ "$RC" -eq 0 && -z "$OUT" ]]' "rc=$RC out=$OUT"

# ── ARM 10: usage error exits 2 ───────────────────────────────────────────────
run badflag --bogus
assert "unknown flag exits 2" '[[ "$RC" -eq 2 ]]' "rc=$RC"
run noargs
assert "no args exits 2" '[[ "$RC" -eq 2 ]]' "rc=$RC"

# ── ARM 11: every map arm has a presence pin ─────────────────────────────────
# PERSIST isolated (a lib/ path that hits no other arm), PERF, GDPR, and
# ANTISLOP/AGENT_SURFACE each get a fixture — deleting any single arm must red.
run persist --files 'apps/web-platform/lib/util.ts'
assert "persistence lib/ arm emits data-integrity-guardian" \
  'grep -qx "data-integrity-guardian" <<<"$OUT"' "out=$OUT"
run perf --files 'packages/inngest/foo.ts'
assert "perf-arm path emits performance-oracle" \
  'grep -qx "performance-oracle" <<<"$OUT"' "out=$OUT"
run gdprarm --files 'apps/web-platform/lib/auth/x.ts'
assert "gdpr-arm path emits gdpr-gate" \
  'grep -qx "gdpr-gate" <<<"$OUT"' "out=$OUT"
run sloparm --files 'apps/web-platform/components/ui/foo.tsx'
assert "anti-slop+agent-surface arms both fire on a UI path" \
  'grep -qx "anti-slop" <<<"$OUT" && grep -qx "agent-native-reviewer" <<<"$OUT"' "out=$OUT"

# ── ARM 12: comma-separated --files must actually SPLIT ───────────────────────
# SENSITIVE_PATH_RE is ^-anchored, so only the SPLIT second entry can emit
# security-sentinel — the joined line never matches.
run comma --files 'docs/a.md,apps/web-platform/lib/stripe/__fixture__.ts'
assert "comma split is observable (anchored arm on the second entry)" \
  'grep -qx "security-sentinel" <<<"$OUT"' "out=$OUT"

# ── ARM 13: --finding-seats vocabulary normalization ─────────────────────────
# Canonical ids and workflow dimension keys both reduce to leaf names; a forged
# glob token is never pathname-expanded.
run vocab --files 'docs/guide.md' --finding-seats 'soleur:engineering:review:security-sentinel,git-history,code-quality'
assert "canonical id normalizes to leaf" \
  'grep -qx "security-sentinel" <<<"$OUT"' "out=$OUT"
assert "dimension keys normalize to leaves" \
  'grep -qx "git-history-analyzer" <<<"$OUT" && grep -qx "code-quality-analyst" <<<"$OUT"' "out=$OUT"
run dupfs --files 'docs/guide.md' --finding-seats 'security-sentinel,security-sentinel'
assert "duplicate finding-seat dedupes to one line" \
  '[[ "$(grep -c "^security-sentinel$" <<<"$OUT")" -eq 1 ]]' "out=$OUT"
run glob --files '' --finding-seats '*'
assert "a forged glob token cannot expand or reach stdout" \
  '[[ "$RC" -eq 0 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"
# Discriminating: with `set -f` removed, '*' pathname-expands and stderr shows
# the expanded filenames instead of the literal token.
assert "forged glob is reported literally (set -f holds)" \
  'grep -q "unknown-seat: \*" <<<"$ERR"' "err=$ERR"

# ── ARM 14: whitespace-only and CRLF file entries are normalized ──────────────
run blank --files $'  \n\t\n'
assert "whitespace-only --files behaves like empty (no floor, no seats)" \
  '[[ "$RC" -eq 0 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"
# Discriminating: a leading-whitespace path only matches the ^-anchored
# sensitive arm after the leading-trim — removing the trim reds this arm.
run wsanchored --files ' apps/web-platform/lib/stripe/__fixture__.ts'
assert "leading-whitespace path still matches the anchored sensitive arm" \
  'grep -qx "security-sentinel" <<<"$OUT"' "out=$OUT"
# Discriminating: git quote-paths a filename containing spaces; the wrapping
# quote would defeat the ^-anchored sensitive arm without the strip.
run quoted --files '"apps/web-platform/lib/stripe/__fixture__.ts"'
assert "quote-pathed entry still matches the anchored sensitive arm" \
  'grep -qx "security-sentinel" <<<"$OUT"' "out=$OUT"
run crlf --files $'scripts/lib/foo.ts\r'
assert "CR-trailing path still matches the source arm" \
  'grep -qx "code-quality-analyst" <<<"$OUT"' "out=$OUT"

# ── ARM 15: TypeScript arm → typescript-reviewer (issue item 5) ───────────────
# The deterministic test the issue asks for: a TypeScript diff selects the
# TypeScript reviewer and a Ruby diff does not. review/SKILL.md block 14 and the
# workflow's MECHANICAL_SURFACE_RE.hasTypeScript both read this one TS_RE arm.
run tsdiff --files 'src/index.ts'
assert "TypeScript diff selects typescript-reviewer" \
  '[[ "$RC" -eq 0 ]] && grep -qx "typescript-reviewer" <<<"$OUT"' "rc=$RC out=$OUT"
run rbdiff --files $'app/models/user.rb\nGemfile'
assert "Ruby diff does NOT select typescript-reviewer" \
  '[[ "$RC" -eq 0 ]] && ! grep -qx "typescript-reviewer" <<<"$OUT"' "rc=$RC out=$OUT"
for _p in 'components/button.tsx' 'src/esm.mts' 'src/cjs.cts' 'types/env.d.ts' 'tsconfig.json' 'apps/web/tsconfig.build.json'; do
  run tsvariant --files "$_p"
  assert "TypeScript path ${_p} selects typescript-reviewer" \
    'grep -qx "typescript-reviewer" <<<"$OUT"' "path=$_p out=$OUT"
done
# The $ and (^|/) anchors: names that merely CONTAIN .ts / tsconfig must not select.
for _p in 'src/index.js' 'src/index.mjs' 'docs/typescript.md' 'tsconfig.json.example' 'apps/web/jsconfig.json' \
          'tsconfig.tsbuildinfo' 'fixtures/data.tsv' 'dist/index.d.ts.map' '__snapshots__/a.tsx.snap' 'foo-tsconfig.json'; do
  run tsnegative --files "$_p"
  assert "non-TypeScript path ${_p} does NOT select typescript-reviewer" \
    '[[ "$RC" -eq 0 ]] && ! grep -qx "typescript-reviewer" <<<"$OUT"' "path=$_p rc=$RC out=$OUT"
done
# A TypeScript path listed AFTER a non-matching one must still select (the loop
# must not stop at the first member), in both the newline and comma forms.
run tsmixed --files $'app/models/user.rb\nsrc/index.ts'
assert "mixed Ruby-then-TypeScript diff selects typescript-reviewer" \
  'grep -qx "typescript-reviewer" <<<"$OUT"' "out=$OUT"
run tsmixedcomma --files 'app/models/user.rb,src/index.ts'
assert "comma-listed TypeScript path selects typescript-reviewer" \
  'grep -qx "typescript-reviewer" <<<"$OUT"' "out=$OUT"
# The TS arm is NOT an area arm: an otherwise-unmapped .ts file keeps the
# code-quality-analyst floor (setting area=1 in the arm reds this row).
run tsfloor --files 'src/index.ts'
assert "TypeScript arm does not shed the code-quality floor" \
  'grep -qx "code-quality-analyst" <<<"$OUT"' "out=$OUT"
assert "a lone unmatched .ts path emits EXACTLY code-quality + typescript + semgrep, in order" \
  '[[ "$OUT" == $'"'"'code-quality-analyst\ntypescript-reviewer\nsemgrep-sast'"'"' ]]' "out=$OUT"
# .mts/.cts are source files too: a lone one keeps the floor and the SAST seat.
run tsmts --files 'src/esm.mts'
assert "a lone .mts path emits code-quality + typescript + semgrep" \
  '[[ "$OUT" == $'"'"'code-quality-analyst\ntypescript-reviewer\nsemgrep-sast'"'"' ]]' "out=$OUT"
# Fix rounds: the reporting seat returns via --finding-seats in every spelling.
run tsfind --files 'docs/guide.md' --finding-seats 'typescript'
assert "dimension key 'typescript' normalizes to typescript-reviewer" \
  '[[ "$RC" -eq 0 ]] && grep -qx "typescript-reviewer" <<<"$OUT"' "rc=$RC out=$OUT err=$ERR"
run tsfindid --files 'docs/guide.md' --finding-seats 'soleur:engineering:review:typescript-reviewer'
assert "canonical id normalizes to typescript-reviewer" \
  'grep -qx "typescript-reviewer" <<<"$OUT" && ! grep -q "unknown-seat" <<<"$ERR"' "out=$OUT err=$ERR"

# ── ARM 16 (R1-R4): the registry accessors the seats generator reads ──────────
# `--print-registry` and `--resolve-seat` are read-only and need no --files: the
# generator and the post-time check read the registry here, never a copied list.
_lit="$(sed -n "s/^SEAT_REGISTRY='\(.*\)'\$/\1/p" "$SUT")"
run pr --print-registry
assert "R1: --print-registry exits 0 and prints one leaf per line, equal to the SEAT_REGISTRY literal" \
  '[[ "$RC" -eq 0 && -n "$_lit" && "$(tr "\n" " " <<<"$OUT")" == "$_lit " ]]' "rc=$RC out=$OUT lit=$_lit"
assert "R1: --print-registry holds no duplicate and every leaf is in the workflow-derived registry" \
  '[[ -z "$(sort <<<"$OUT" | uniq -d)" && -z "$(comm -23 <(sort -u <<<"$OUT") <(registry | sort -u))" ]]' "out=$OUT"
for _pair in 'security-sentinel:security-sentinel' 'security:security-sentinel' \
             'soleur:engineering:review:architecture-strategist:architecture-strategist' \
             'soleur:engineering:research:git-history-analyzer:git-history-analyzer' \
             'simplicity:code-simplicity-reviewer' 'structural:structural-enumeration' \
             'typescript:typescript-reviewer' 'gdpr-gate:gdpr-gate'; do
  _tok="${_pair%:*}"; _want="${_pair##*:}"
  run rs --resolve-seat "$_tok"
  assert "R2: --resolve-seat '${_tok}' prints '${_want}' and exits 0" \
    '[[ "$RC" -eq 0 && "$OUT" == "$_want" ]]' "rc=$RC out=$OUT"
done
for _tok in 'observability-coverage-reviewer' 'nextjs-react' 'a-leaf-that-is-not-one' ''; do
  run rsu --resolve-seat "$_tok"
  assert "R3: --resolve-seat '${_tok}' (not a registry leaf) prints nothing and exits 1" \
    '[[ "$RC" -eq 1 && -z "$OUT" && -z "$ERR" ]]' "rc=$RC out=$OUT err=$ERR"
done
for _tok in $'security-sentinel\nBUG-INJECTED' 'sec urity-sentinel' '*' '$(touch /x)' 'a;b' $'x\ty'; do
  run rsf --resolve-seat "$_tok"
  assert "R4: forged token ${_tok@Q} is never echoed (stdout and stderr empty, exit 1)" \
    '[[ "$RC" -eq 1 && -z "$OUT" && -z "$ERR" ]]' "rc=$RC out=$OUT err=$ERR"
done
run rsnoval --resolve-seat
assert "R4: --resolve-seat with no value is a usage error (exit 2)" '[[ "$RC" -eq 2 ]]' "rc=$RC"
run vocabalias --files 'docs/guide.md' --finding-seats 'simplicity,structural'
assert "R4: the new aliases also normalize --finding-seats tokens (no unknown-seat warning)" \
  'grep -qx "code-simplicity-reviewer" <<<"$OUT" && grep -qx "structural-enumeration" <<<"$OUT" && ! grep -q "unknown-seat" <<<"$ERR"' "out=$OUT err=$ERR"

# ── ARM 17 (G1-G9): review-seats-token.sh — the seats= generator and --check ──
assert "G9: the generator exists, is executable, starts set -euo pipefail, and pipes into no git or gh" \
  '[[ -x "$GEN" ]] && grep -qx "set -euo pipefail" "$GEN" && ! grep -qE "[|] *(git|gh)([[:space:]]|\$)" "$GEN"' "gen=$GEN"
rung g1 --seats 'code-quality-analyst,security-sentinel' --agents-ran 2
assert "G1: leaf names print in registry order, not input order" \
  '[[ "$RC" -eq 0 && "$OUT" == "seats=security-sentinel, code-quality-analyst" ]]' "rc=$RC out=$OUT err=$ERR"
rung g1b --seats 'security-sentinel,security-sentinel,code-quality-analyst' --agents-ran 2
assert "G1: a repeated input name is deduped (count follows the deduped set)" \
  '[[ "$RC" -eq 0 && "$OUT" == "seats=security-sentinel, code-quality-analyst" ]]' "rc=$RC out=$OUT err=$ERR"
rung g2 --seats 'structural,simplicity,soleur:engineering:review:architecture-strategist,security' --agents-ran 4
assert "G2: dimension keys, aliases and soleur:..:leaf ids all resolve to leaves, in registry order" \
  '[[ "$RC" -eq 0 && "$OUT" == "seats=security-sentinel, architecture-strategist, code-simplicity-reviewer, structural-enumeration" ]]' "rc=$RC out=$OUT err=$ERR"

# G3: --artifact-dir — one seat per returned seat file, stems are dimension keys.
_ad="$ADIR_ROOT/art"; mkdir -p "$_ad"
for _stem in security architecture simplicity structural git-history; do : > "$_ad/${_stem}.md"; done
rung g3 --artifact-dir "$_ad" --agents-ran 5
assert "G3: artifact-dir file stems (dimension keys) print as registry leaves" \
  '[[ "$RC" -eq 0 && "$OUT" == "seats=security-sentinel, git-history-analyzer, architecture-strategist, code-simplicity-reviewer, structural-enumeration" ]]' "rc=$RC out=$OUT err=$ERR"
rung g3b --artifact-dir "$_ad" --seats 'structural-enumeration,git-history,simplicity,architecture-strategist,security-sentinel' --agents-ran 5
assert "G3: --seats and --artifact-dir that name the same set print the same line" \
  '[[ "$RC" -eq 0 && "$OUT" == "$(bash "$GEN" --artifact-dir "$_ad" --agents-ran 5)" ]]' "rc=$RC out=$OUT err=$ERR"
rung g3c --artifact-dir "$_ad" --seats 'security,architecture,simplicity,structural' --agents-ran 4
assert "G3: --seats missing one artifact seat is exit 2 with no stdout" \
  '[[ "$RC" -eq 2 && -z "$OUT" && -n "$ERR" ]]' "rc=$RC out=$OUT err=$ERR"
rung g3d --artifact-dir "$_ad" --seats 'security,architecture,simplicity,structural,git-history,typescript' --agents-ran 6
assert "G3: --seats carrying an extra seat the artifact dir lacks is exit 2" \
  '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"
_ad2="$ADIR_ROOT/art-bad"; mkdir -p "$_ad2"; : > "$_ad2/security.md"; : > "$_ad2/not a seat;rm.md"
rung g3e --artifact-dir "$_ad2" --agents-ran 2
assert "G3: an unknown artifact stem is exit 2 and the stem is printed sanitized" \
  '[[ "$RC" -eq 2 && -z "$OUT" ]] && ! grep -qF ";" <<<"$ERR" && grep -qF "notaseatrm" <<<"$ERR"' "rc=$RC out=$OUT err=$ERR"
rung g3f --artifact-dir "$ADIR_ROOT/does-not-exist" --agents-ran 0
assert "G3: a missing artifact dir is exit 2" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"

# G4: unknown names are exit 2, never echoed raw.
rung g4 --seats 'security-sentinel,observability-coverage-reviewer' --agents-ran 2
assert "G4: an unknown seat is exit 2 naming it, with no seats= line on stdout" \
  '[[ "$RC" -eq 2 && -z "$OUT" ]] && grep -qF "observability-coverage-reviewer" <<<"$ERR"' "rc=$RC out=$OUT err=$ERR"
rung g4b --seats $'security-sentinel,evil\nseats=BUG-INJECTED;x $(touch /x)' --agents-ran 2
assert "G4: a forged seat name is not echoed raw (one stderr line, no metacharacters, nothing on stdout)" \
  '[[ "$RC" -eq 2 && -z "$OUT" && "$(wc -l <<<"$ERR")" -eq 1 ]] && ! grep -qE "[;\$()]" <<<"$ERR"' "rc=$RC out=$OUT err=$ERR"
rung g4c --fix-round-seats 'performance-oracle,not-a-seat' --seats security-sentinel --agents-ran 1
assert "G4: an unknown fix-round seat is exit 2 too" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"

# G5: the + fix rounds (...) clause and the both-lists refusal.
rung g5 --seats 'security-sentinel,code-quality-analyst' --fix-round-seats 'typescript-reviewer,performance-oracle' --agents-ran 2
assert "G5: fix-round seats print in the clause, registry order, after the main list" \
  '[[ "$RC" -eq 0 && "$OUT" == "seats=security-sentinel, code-quality-analyst + fix rounds (performance-oracle, typescript-reviewer)" ]]' "rc=$RC out=$OUT err=$ERR"
rung g5b --seats 'security-sentinel,code-quality-analyst' --fix-round-seats 'security' --agents-ran 2
assert "G5: a seat in both lists is exit 2" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"
rung g5c --seats 'security-sentinel' --fix-round-seats 'performance-oracle,performance,soleur:engineering:review:performance-oracle' --agents-ran 1
assert "G5: a fix-round seat repeated in other spellings is deduped in the clause" \
  '[[ "$RC" -eq 0 && "$OUT" == "seats=security-sentinel + fix rounds (performance-oracle)" ]]' "rc=$RC out=$OUT err=$ERR"

# G6: --agents-ran must equal the main-list count; 0 prints none.
rung g6 --seats 'security-sentinel,code-quality-analyst' --agents-ran 3
assert "G6: --agents-ran above the main-list count is exit 2" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"
rung g6b --seats 'security-sentinel,code-quality-analyst' --agents-ran 1
assert "G6: --agents-ran below the main-list count is exit 2" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"
rung g6c --seats '' --agents-ran 0
assert "G6: no seats with --agents-ran 0 prints seats=none" '[[ "$RC" -eq 0 && "$OUT" == "seats=none" ]]' "rc=$RC out=$OUT err=$ERR"
rung g6d --seats '' --agents-ran 2
assert "G6: no seats with --agents-ran 2 is exit 2" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"
rung g6e --seats 'security-sentinel' --agents-ran two
assert "G6: a non-numeric --agents-ran is exit 2" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"
rung g6f --seats 'security-sentinel,,code-quality-analyst' --agents-ran 2
assert "G6: an empty element inside the csv is exit 2" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"
rung g6g --agents-ran 0
assert "G6: neither --seats nor --artifact-dir is a usage error (exit 2)" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"
rung g6h --bogus
assert "G6: an unknown flag is a usage error (exit 2)" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"

# G7: --check reasons. `chk` prints stdout and returns the script's rc via RC.
chk() { rung chk --check "$@"; }
chk 'security-sentinel, code-quality-analyst'
assert "G7: --check ok prints ok count=<k> and exits 0" '[[ "$RC" -eq 0 && "$OUT" == "ok count=2" ]]' "rc=$RC out=$OUT"
chk 'security-sentinel, code-quality-analyst' --expect-count 2
assert "G7: --check with a matching --expect-count is ok" '[[ "$RC" -eq 0 && "$OUT" == "ok count=2" ]]' "rc=$RC out=$OUT"
chk 'security-sentinel, code-quality-analyst + fix rounds (performance-oracle, typescript-reviewer)' --expect-count 2
assert "G7: the + fix rounds clause is not counted toward N" '[[ "$RC" -eq 0 && "$OUT" == "ok count=2" ]]' "rc=$RC out=$OUT"
chk 'security-sentinel, code-quality-analyst, performance-oracle' --expect-count 2
assert "G7: a fix-round seat moved into the main list reds on count" '[[ "$RC" -eq 1 && "$OUT" == "bad: count=3 expected=2" ]]' "rc=$RC out=$OUT"
chk 'none' --expect-count 0
assert "G7: none with --expect-count 0 is ok count=0" '[[ "$RC" -eq 0 && "$OUT" == "ok count=0" ]]' "rc=$RC out=$OUT"
chk 'none' --expect-count 2
assert "G7: none with --expect-count 2 reds on count" '[[ "$RC" -eq 1 && "$OUT" == "bad: count=0 expected=2" ]]' "rc=$RC out=$OUT"
chk 'security-sentinel, observability-coverage-reviewer'
assert "G7: an unknown token in the main list is bad: unknown-seat:<token>" \
  '[[ "$RC" -eq 1 && "$OUT" == "bad: unknown-seat:observability-coverage-reviewer" ]]' "rc=$RC out=$OUT"
chk 'security-sentinel + fix rounds (performance-oracle, observability-coverage-reviewer)'
assert "G7: an unknown token only in the clause is bad too (the check covers the clause)" \
  '[[ "$RC" -eq 1 && "$OUT" == "bad: unknown-seat:observability-coverage-reviewer" ]]' "rc=$RC out=$OUT"
chk 'security-sentinel, code-quality-analyst, observability-coverage-reviewer'
assert "G7: a valid first token followed by an unknown LAST token is bad (no stop at the first member)" \
  '[[ "$RC" -eq 1 && "$OUT" == "bad: unknown-seat:observability-coverage-reviewer" ]]' "rc=$RC out=$OUT"
chk 'security-sentinel, security-sentinel'
assert "G7: a seat twice in one list is bad: duplicate-seat" '[[ "$RC" -eq 1 && "$OUT" == "bad: duplicate-seat" ]]' "rc=$RC out=$OUT"
chk 'security-sentinel + fix rounds (performance-oracle, performance-oracle)'
assert "G7: a seat twice in the clause is bad: duplicate-seat" '[[ "$RC" -eq 1 && "$OUT" == "bad: duplicate-seat" ]]' "rc=$RC out=$OUT"
chk 'security-sentinel, code-quality-analyst + fix rounds (security-sentinel)'
assert "G7: a seat in both lists is bad: seat-in-both" '[[ "$RC" -eq 1 && "$OUT" == "bad: seat-in-both" ]]' "rc=$RC out=$OUT"
chk 'security-sentinel,code-quality-analyst'
assert "G7: a bare comma without the space is bad: malformed" '[[ "$RC" -eq 1 && "$OUT" == "bad: malformed" ]]' "rc=$RC out=$OUT"
for _mal in '' 'security-sentinel,' 'security-sentinel, ' ', security-sentinel' 'security-sentinel + fix rounds ()' \
            'security-sentinel + fix rounds (performance-oracle' 'security-sentinel + fix rounds (a) + fix rounds (b)' \
            'security-sentinel + fix rounds (performance-oracle) tail' $'security-sentinel\ncode-quality-analyst'; do
  chk "$_mal"
  assert "G7: malformed value ${_mal@Q} is bad: malformed" '[[ "$RC" -eq 1 && "$OUT" == "bad: malformed" ]]' "rc=$RC out=$OUT"
done
chk 'security-sentinel, none'
assert "G7: none inside a list is an unknown token, not a free pass" '[[ "$RC" -eq 1 && "$OUT" == "bad: unknown-seat:none" ]]' "rc=$RC out=$OUT"
chk 'simplicity, security-sentinel'
assert "G7: --check does not alias-normalize (an alias stem in the posted value is unknown)" \
  '[[ "$RC" -eq 1 && "$OUT" == "bad: unknown-seat:simplicity" ]]' "rc=$RC out=$OUT"
chk 'security-sentinel, evil;$(touch /x)'
assert "G7: a forged token in --check is printed sanitized, never raw" \
  '[[ "$RC" -eq 1 && "$OUT" == "bad: unknown-seat:eviltouchx" ]]' "rc=$RC out=$OUT"
rung chkn --check 'security-sentinel' --expect-count x
assert "G7: a non-numeric --expect-count is a usage error (exit 2)" '[[ "$RC" -eq 2 ]]' "rc=$RC out=$OUT err=$ERR"
rung chkm --check
assert "G7: --check with no value is a usage error (exit 2)" '[[ "$RC" -eq 2 ]]' "rc=$RC out=$OUT err=$ERR"

# G8: the generator's output round-trips through --check, and a hand-typed variant of it fails.
rung g8 --seats 'security-sentinel,code-quality-analyst,test-design-reviewer' --fix-round-seats 'performance-oracle' --agents-ran 3
_gen_line="$OUT"; _gen_val="${_gen_line#seats=}"
chk "$_gen_val" --expect-count 3
assert "G8: a generated seats= value passes --check with the same N" '[[ "$RC" -eq 0 && "$OUT" == "ok count=3" ]]' "rc=$RC out=$OUT gen=$_gen_line"
chk "${_gen_val/test-design-reviewer/observability-coverage-reviewer}" --expect-count 3
assert "G8: the same value with one seat swapped for an unregistered one reds" '[[ "$RC" -eq 1 && "$OUT" == "bad: unknown-seat:observability-coverage-reviewer" ]]' "rc=$RC out=$OUT"
rung g8b --seats '' --agents-ran 0
chk "${OUT#seats=}" --expect-count 0
assert "G8: the generated seats=none value passes --check with N=0" '[[ "$RC" -eq 0 && "$OUT" == "ok count=0" ]]' "rc=$RC out=$OUT"

# ── Accounting conservation (ADR-193 #3) — reported directly, never via verdict helpers ──
if [[ $((passes + fails)) -ne "$CASES" ]]; then
  printf '\n[FATAL] accounting: passes+fails (%d) != CASES (%d).\n' \
    "$((passes + fails))" "$CASES" >&2
  printf '\n=== fix-round-seats: %d passed, %d failed (%d assertions) ===\n\n' \
    "$passes" "$fails" "$CASES" >&2
  exit 1
fi

# ── Anti-vacuity floor (ADR-193 #1) — reads the INDEPENDENT counter ───────────
# 38 on main + 25 ARM 15 (TypeScript) rows + 76 ARM 16/17 (registry accessors, seats generator and --check) rows.
FIXSEATS_MIN_ASSERTIONS=139
if (( CASES < FIXSEATS_MIN_ASSERTIONS )); then
  printf '\n[FATAL] anti-vacuity floor: only %d assertion(s) ran, expected >= %d.\n' \
    "$CASES" "$FIXSEATS_MIN_ASSERTIONS" >&2
  printf '\n=== fix-round-seats: %d passed, %d failed (%d assertions) ===\n\n' \
    "$passes" "$fails" "$CASES" >&2
  exit 1
fi

printf '\n=== fix-round-seats: %d passed, %d failed (%d assertions) ===\n\n' \
  "$passes" "$fails" "$CASES"
[[ "$fails" -eq 0 ]]
