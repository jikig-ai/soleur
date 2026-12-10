#!/usr/bin/env bash
# fix-round-seats.sh — the single path→seat map for review fix-commit targeted
# rounds, the `none`-tier panel trigger-gating, AND main-panel path-conditioned
# seats such as typescript-reviewer (ADR-267, amended 2026-11-26). One map, so
# no second prose predicate table can drift from it.
#
# Usage:
#   fix-round-seats.sh --files <newline-or-comma file list> [--finding-seats <seat,...>]
#   fix-round-seats.sh --print-registry
#   fix-round-seats.sh --resolve-seat <token>
#
# The two read-only accessors are how review-seats-token.sh (the Review-Evidence
# `seats=` generator and post-time check) reads the registry: one source of truth,
# no copied seat list. `--print-registry` prints one leaf per line in registry order
# (exit 0). `--resolve-seat` normalizes a token (a `soleur:...:leaf` id, a workflow
# dimension key, or the artifact-file stems `simplicity` and `structural`) and prints
# the registry leaf with exit 0; for any other token it prints NOTHING and exits 1 — a
# model-emitted token is never echoed. Exit 2 when --resolve-seat has no value.
#
# stdout: one seat leaf-name per line, deduped, deterministic order (the
# never-shed safety floor seats emit first).
#
# LEAF→SPAWNABLE-ID MAPPING IS NOT UNIFORM: most review seats resolve to
# `soleur:engineering:review:<leaf>`, but `git-history-analyzer` lives under
# `soleur:engineering:research:` and `shellcheck`/`anti-slop`/`gdpr-gate`/
# `structural-enumeration` are deterministic or SKILL-level seats with no
# spawnable agent id at all — never mechanically prefix the output.
#
# Exit codes:
#   0  seats emitted (or legitimately none: empty --files, or non-source paths
#      that map to no seat)
#   2  usage error
#
# --finding-seats carries the seats that reported the findings being fixed
# (from the dedup ledger — see references/risk-tier-and-fix-rounds.md). Every
# token is validated against the canonical seat registry below; unknown tokens
# are dropped with an `unknown-seat:` stderr warning and NEVER echoed raw —
# the input is model-emitted text, and a forged token carrying whitespace or
# metacharacters must not smuggle an extra output line.
#
# Portability: POSIX/bash only — no timeout, sed -i, readlink -f, stat -c,
# date -d (operator hosts include stock macOS).
set -uo pipefail

usage() {
  cat <<'EOF'
Usage: fix-round-seats.sh --files <newline-or-comma file list> [--finding-seats <seat,...>]

Prints the review seats a fix-commit diff should re-spawn, one per line:
{path-mapped seats} ∪ {--finding-seats} ∪ {conditional seats}. A source-touching
fix never resolves empty — unmatched source files emit the code-quality-analyst
floor. An empty --files list emits nothing plus a `note: empty fix diff` stderr
line (a zero-change round legitimately spawns zero seats).

Read-only accessors (no --files needed):
  --print-registry       print every registry leaf, one per line, in registry order
  --resolve-seat <tok>   print the leaf <tok> normalizes to and exit 0; print nothing and exit 1
                         when it is not a registry leaf

Exit 0 on valid input; exit 2 on usage error.
EOF
}

# Canonical seat registry (leaf names). Registry order IS the emission order —
# the never-shed floor seats come first. The parity guard
# plugins/soleur/test/review-tier-parity.test.ts pins this set against
# review.workflow.js DIMENSIONS/agentType — extend both, never one.
SEAT_REGISTRY='security-sentinel code-quality-analyst git-history-analyzer pattern-recognition-specialist architecture-strategist performance-oracle data-integrity-guardian agent-native-reviewer user-impact-reviewer data-migration-expert deployment-verification-agent code-simplicity-reviewer kieran-rails-reviewer dhh-rails-reviewer typescript-reviewer test-design-reviewer structural-enumeration semgrep-sast shellcheck anti-slop gdpr-gate'

# --finding-seats vocabulary: callers may report seats by workflow DIMENSION
# key or canonical agent id; both normalize to the leaf name here.
dim_to_leaf() {
  case "$1" in
    security)              echo security-sentinel ;;
    git-history)           echo git-history-analyzer ;;
    pattern)               echo pattern-recognition-specialist ;;
    architecture)          echo architecture-strategist ;;
    performance)           echo performance-oracle ;;
    data-integrity)        echo data-integrity-guardian ;;
    agent-native)          echo agent-native-reviewer ;;
    code-quality)          echo code-quality-analyst ;;
    user-impact)           echo user-impact-reviewer ;;
    data-migration)        echo data-migration-expert ;;
    deploy-verify)         echo deployment-verification-agent ;;
    code-simplicity)       echo code-simplicity-reviewer ;;
    simplicity)            echo code-simplicity-reviewer ;;  # review artifact file stem
    structural)            echo structural-enumeration ;;    # review artifact file stem
    rails-kieran)          echo kieran-rails-reviewer ;;
    rails-dhh)             echo dhh-rails-reviewer ;;
    typescript)            echo typescript-reviewer ;;
    test-design)           echo test-design-reviewer ;;
    semgrep)               echo semgrep-sast ;;
    gdpr)                  echo gdpr-gate ;;
    *)                     echo "$1" ;;
  esac
}

# Byte-identical mirror of preflight Check 6 Step 6.1's SENSITIVE_PATH_RE (the
# canonical literal lives in plugins/soleur/skills/preflight/SKILL.md). The
# parity test pins this copy against the canonical one — edit together or not
# at all.
SENSITIVE_PATH_RE='^(apps/web-platform/(server|supabase|app/api|middleware\.ts$)|apps/web-platform/lib/(stripe|auth|byok|security-headers|csp|log-sanitize|safe-session|safe-return-to|supabase)|apps/web-platform/lib/(legal|auth)/|apps/[^/]+/infra/|.+/doppler[^/]*\.(yml|yaml|sh)$|\.github/workflows/.*(doppler|secret|token|deploy|release|version-bump|web-platform|infra-validation|cla|cf-token|linkedin-token).*\.ya?ml$)'

# Byte-identical mirror of the gdpr-gate canonical path regex (source of truth:
# plugins/soleur/skills/gdpr-gate/SKILL.md `## Path globs (canonical)`).
GDPR_PATH_RE='^(apps/web-platform/supabase/migrations/|apps/web-platform/lib/auth/|apps/web-platform/server/.*auth.*\.(ts|tsx|js)|apps/web-platform/app/api/.*\.(ts|tsx)$|.*\.sql$)'

SOURCE_RE='\.(ts|tsx|js|jsx|rb|py|go|rs|swift|kt|java|c|cpp|cs|php|sh|bash|zsh|mjs|cjs|mts|cts)$'
MIGRATION_RE='(/migrations/|/migrate/|\.sql$)'
PERSIST_RE='(apps/web-platform/(server|supabase|lib)/)'
PERF_RE='(apps/web-platform/(server|supabase)/|inngest|cron|queue|worker|bench|perf)'
AGENT_SURFACE_RE='(apps/web-platform/(app|components)/|plugins/soleur/(agents|skills|commands|docs)/)'
TEST_RE='(\.test\.|\.spec\.|_test\.|_spec\.|(^|/)test_[^/]*\.py$|__tests__/|(^|/)tests?/|(^|/)spec/|Tests\.swift$|\.e2e\.[jt]sx?$|(^|/)e2e/|\.cy\.)'
SHELL_RE='\.(sh|bash|zsh)$'
# TypeScript sources and tsconfig files → typescript-reviewer (the review SKILL.md
# conditional block 14 and the workflow's hasTypeScript both read this arm).
TS_RE='(\.(ts|tsx|mts|cts)$|(^|/)tsconfig(\.[^/]+)?\.json$)'
ANTISLOP_RE='(apps/web-platform/(app|components)/.*\.(tsx|jsx|css)$|apps/web-platform/server/.*\.(ts|tsx)$|plugins/soleur/docs/.*\.(njk|css)$)'

FILES_SEEN=""
FILES_GIVEN=0
FINDING_SEATS=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --files)
      [[ $# -ge 2 ]] || { echo "fix-round-seats: --files needs a value" >&2; exit 2; }
      FILES_SEEN="$2"; FILES_GIVEN=1; shift 2 ;;
    --finding-seats)
      [[ $# -ge 2 ]] || { echo "fix-round-seats: --finding-seats needs a value" >&2; exit 2; }
      FINDING_SEATS="$2"; shift 2 ;;
    --print-registry)
      for _s in $SEAT_REGISTRY; do printf '%s\n' "$_s"; done
      exit 0 ;;
    --resolve-seat)
      [[ $# -ge 2 ]] || { echo "fix-round-seats: --resolve-seat needs a value" >&2; exit 2; }
      # Same normalization as --finding-seats below. Silent on a miss: the token is
      # model-emitted text and must never reach stdout or stderr.
      _tok="$(dim_to_leaf "${2##*:}")"
      for _s in $SEAT_REGISTRY; do
        if [[ "$_tok" == "$_s" ]]; then printf '%s\n' "$_s"; exit 0; fi
      done
      exit 1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "fix-round-seats: unknown argument '$1'" >&2; exit 2 ;;
  esac
done
[[ "$FILES_GIVEN" -eq 1 ]] || { usage >&2; exit 2; }

if [[ -z "$FILES_SEEN" ]]; then
  echo "note: empty fix diff" >&2
fi

# Emit at most once per seat: newline-ANCHORED membership, never substring —
# a future seat name that is a substring of another must not dedup-fail.
SEATS=$'\n'
add() { case "$SEATS" in *$'\n'"$1"$'\n'*) ;; *) SEATS="${SEATS}${1}"$'\n' ;; esac; }
has() { case "$SEATS" in *$'\n'"$1"$'\n'*) return 0 ;; *) return 1 ;; esac; }

floor_needed=0
UNMAPPED=""
# Split on newlines AND commas. The while loop is heredoc-fed (not piped) so it
# does NOT run in a subshell — SEATS/floor_needed/UNMAPPED survive it.
while IFS= read -r f; do
  f="${f%$'\r'}"
  f="${f#"${f%%[![:space:]]*}"}"  # leading whitespace
  f="${f%"${f##*[![:space:]]}"}"  # trailing whitespace
  f="${f#\"}"; f="${f%\"}"        # quote-path wrapping (spaces/non-ASCII in git --name-only)
  [[ -n "$f" ]] || continue
  area=0
  if grep -qE "$MIGRATION_RE" <<<"$f"; then
    add data-integrity-guardian; add data-migration-expert; add deployment-verification-agent
    area=1
  fi
  if grep -qE "$PERSIST_RE" <<<"$f"; then add data-integrity-guardian; area=1; fi
  if grep -qE "$SENSITIVE_PATH_RE" <<<"$f"; then add security-sentinel; area=1; fi
  if grep -qE "$GDPR_PATH_RE" <<<"$f"; then add gdpr-gate; area=1; fi
  if grep -qE "$ANTISLOP_RE" <<<"$f"; then add anti-slop; area=1; fi
  if grep -qE "$AGENT_SURFACE_RE" <<<"$f"; then add agent-native-reviewer; area=1; fi
  if grep -qE "$PERF_RE" <<<"$f"; then add performance-oracle; area=1; fi
  if grep -qE "$TEST_RE" <<<"$f"; then add test-design-reviewer; area=1; fi
  # Deliberately NOT an area arm: a stack-convention seat does not replace the
  # code-quality-analyst floor for an otherwise-unmapped TypeScript file, so such a
  # file still prints on the `unmapped-paths:` line (it has no AREA seat).
  if grep -qE "$TS_RE" <<<"$f"; then add typescript-reviewer; fi
  if grep -qE "$SHELL_RE" <<<"$f"; then
    add shellcheck
  elif grep -qE "$SOURCE_RE" <<<"$f"; then
    add semgrep-sast
  fi
  if grep -qE "$SOURCE_RE" <<<"$f"; then
    # The floor guards "a source fix with no judgment seat". Deterministic
    # seats (semgrep/shellcheck) do NOT satisfy it — they are scanners, not
    # reviewers; only an area arm (a judgment seat) exempts the floor.
    [[ "$area" -eq 1 ]] || { floor_needed=1; UNMAPPED="${UNMAPPED}${UNMAPPED:+,}${f}"; }
  fi
done <<EOF_FILES
$(printf '%s\n' "$FILES_SEEN" | tr ',' '\n')
EOF_FILES

if [[ "$floor_needed" -eq 1 ]]; then
  add code-quality-analyst
  printf 'unmapped-paths: %s\n' "$UNMAPPED" >&2
fi

# --finding-seats: normalized (canonical `soleur:…:leaf` ids and workflow
# dimension keys both reduce to leaf names), then validated against the
# registry; unknown tokens are dropped with a sanitized stderr warning and
# never echoed raw to stdout. `set -f` kills pathname expansion, so a forged
# `*`/`?`/glob token cannot expand into cwd filenames mid-validation.
_ctx_lib="$(cd "${BASH_SOURCE[0]%/*}/../../../scripts/lib" 2>/dev/null && pwd -P)/context-sanitize.sh"
_ctx_lib="${_ctx_lib:-/nonexistent/context-sanitize.sh}"
# shellcheck source=/dev/null
[[ -r "$_ctx_lib" ]] && . "$_ctx_lib" || true
# Ambient-locale [:cntrl:] on purpose — mirrors technical-ruling-gate.sh: a C-pinned
# fallback could strip less than the pre-change site under UTF-8 locales (C1 range).
declare -F soleur_ctx_sanitize >/dev/null 2>&1 \
  || soleur_ctx_sanitize() { tr -d '[:cntrl:]'; }
if [[ -n "$FINDING_SEATS" ]]; then
  set -f
  for tok in $(printf '%s' "$FINDING_SEATS" | tr ',' ' '); do
    tok="$(dim_to_leaf "${tok##*:}")"
    for s in $SEAT_REGISTRY; do
      if [[ "$tok" == "$s" ]]; then add "$tok"; continue 2; fi
    done
    printf 'unknown-seat: %s\n' "$(printf '%s' "$tok" | soleur_ctx_sanitize)" >&2
  done
  set +f
fi

# Emit in registry order (floor seats first), deduped.
for s in $SEAT_REGISTRY; do
  if has "$s"; then printf '%s\n' "$s"; fi
done
exit 0

