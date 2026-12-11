set -eo pipefail
# xtrace refusal (#7797): PR_TOKEN is a live installation token. Must be the first
# statement after `set` (lint-shell-trace-credential-refusal Rule A).
case "$-" in
  *x*)
    if [ -n "${PR_TOKEN:+x}${GATE_TOKEN:+x}" ]; then
      echo "::error::bot-pr-with-synthetic-checks: refusing to trace with a live credential set (see #7797)"
      exit 78
    fi
    ;;
esac
# git's trace channels print the request, including the push Authorization header.
unset GIT_TRACE GIT_TRACE_PACKET GIT_TRACE_PERFORMANCE GIT_TRACE_SETUP \
  GIT_TRACE_CURL GIT_TRACE_CURL_NO_DATA GIT_TRACE_REDACT GIT_TRACE2 \
  GIT_TRACE2_PERF GIT_TRACE2_EVENT GIT_CURL_VERBOSE GIT_HTTP_TRACE_AUTH_HEADER
# The push header is a shell variable only; an inherited exported one would reach every child.
unset _hdr _pr _gate
# Identity refusals run BEFORE the no-change exit so a misconfigured caller fails on an
# unchanged week too, not only on the week it matters (#9454 item 4). The canonical-body
# _bearer_ok copy (alphabet [A-Za-z0-9._~+/=-]) is the credential class bearer-curl.sh judges.
_bearer_ok() { local LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
if ! _bearer_ok "${PR_TOKEN:-}"; then
  echo "::error::bot-pr-with-synthetic-checks: pr-token is empty or not a bearer token (value not shown). Mint it in the caller's job with ./.github/actions/mint-infra-app-token (ADR-285)."
  exit 1
fi
if ! _bearer_ok "${GATE_TOKEN:-}"; then
  echo "::error::bot-pr-with-synthetic-checks: gh-token is empty or not a bearer token (value not shown)."
  exit 1
fi
if [[ "$PR_TOKEN" == "$GATE_TOKEN" ]]; then
  echo "::error::bot-pr-with-synthetic-checks: pr-token must not be the workflow token; a PR authored and armed as the workflow token had held runs and no merge_group runs on 2026-10-11 (#9454 item 4, ADR-285)."
  exit 1
fi
# Early copy of the off-main refusal below: a non-main run exits here, before any no-change exit.
if [ "${GITHUB_REF:-}" != "refs/heads/main" ]; then
  echo "::error::bot-pr-with-synthetic-checks must run from refs/heads/main (got '${GITHUB_REF:-unset}')."
  exit 1
fi
# Keep both tokens in unexported shell variables and drop them from the environment, so the
# gitleaks download, the repo lint scripts and any git hook never inherit a credential. A bare
# gh call has no token and fails; PR writes go through gh_app, check-runs through gh_gate.
_pr="$PR_TOKEN"
_gate="$GATE_TOKEN"
unset PR_TOKEN GATE_TOKEN GH_TOKEN
gh_app() { GH_TOKEN="$_pr" gh "$@"; }
gh_gate() { GH_TOKEN="$_gate" gh "$@"; }
# Normalize boolean inputs at the boundary. Composite-action inputs are
# always strings; lowercase + hard-reject any non-{true,false} value so
# callers passing 'True'/'1'/'yes' fail loud. (Architecture review #4.)
DRAFT=$(printf '%s' "${DRAFT:-false}" | tr '[:upper:]' '[:lower:]')
SKIP_AUTO_MERGE=$(printf '%s' "${SKIP_AUTO_MERGE:-false}" | tr '[:upper:]' '[:lower:]')
case "$DRAFT" in
  true|false) ;;
  *) echo "::error::draft must be 'true' or 'false' (got: $DRAFT)"; exit 1 ;;
esac
case "$SKIP_AUTO_MERGE" in
  true|false) ;;
  *) echo "::error::skip-auto-merge must be 'true' or 'false' (got: $SKIP_AUTO_MERGE)"; exit 1 ;;
esac
# Validate payload-like inputs up-front so failure is loud, not silent.
if [[ "$PR_BODY" == *$'\n'* ]]; then
  echo "::error::pr-body must be single-line"
  exit 1
fi
if (( ${#CHANGE_SUMMARY} > 60000 )); then
  echo "::error::change-summary exceeds GitHub 60KB check-run summary cap"
  exit 1
fi
# Parse newline-separated add-paths into an array. Drops blank lines
# and preserves spaces in individual paths. The trailing `--` in the
# git add call stops option parsing so a path beginning with `-`
# cannot be misread as a flag.
PATHS=()
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  PATHS+=("$line")
done <<< "$ADD_PATHS"
if (( ${#PATHS[@]} == 0 )); then
  echo "::error::add-paths is empty"
  exit 1
fi
# --- #6049 safe-surface allowlist (explicit enumeration) ---
# This action fabricates a green `secret-guards` for bot PRs — the
# umbrella required context whose members include the `gitleaks scan`
# and `lint fixture content` gates (#12089 folded the five secret-scan
# contexts; the member names below are pre-fold context names, kept
# because the scans they name are what this preflight reproduces). It may therefore only add artifacts whose content it can
# ACTUALLY scan with a real gitleaks run below. `.gitleaks.toml`
# allowlists the knowledge-base/{plans,specs,references}/** and
# learnings/** subtrees, so a real gitleaks pass over them finds nothing
# and the earned-green would be a fabrication after all. Reject anything
# outside the two real artifacts — fail loud (NOT a bare "markdown under
# knowledge-base/" predicate, which would be gitleaks-blind AND reject
# the rule-metrics `.json` caller).
#
# ⚠ #6103 / ADR-092 PREFLIGHT-TODO (rule-body-lint fabrication ceiling):
# `rule-body-lint` is a member of the required `guards-ruleset` context
# this action FABRICATES a green for (via required-checks.txt). That
# is sound ONLY because no AGENTS.rules.md path is in
# ALLOWED_PATHS below, so no bot PR can weaken a hard-rule body under the
# fabricated green. BEFORE adding any AGENTS.rules.md path here
# (the #6038 auto-proposer will need AGENTS.rules.md — its TARGET_ALLOW_RE),
# you MUST first reproduce `python3 scripts/lint-rule-bodies.py --check
# --base <merge-base>` over the bot diff in a Phase-4 preflight step (same
# earned-green pattern as the real gitleaks run below) and fail loud on a
# BLOCK. Extending ALLOWED_PATHS to an AGENTS path without that
# reproduction silently defeats the body-weakening gate for bot PRs.
#
# ⚠ #6882 / ADR-139 — the ALLOWED_PATHS ∩ SCAN_DIRS test. The two notes
# above (and the sentry-destroy-required note in required-checks.txt)
# rely on the guarded surface being UNREACHABLE from ALLOWED_PATHS. That
# argument is per-gate and must be RE-DERIVED, never inherited: it does
# NOT hold for `credential-path-guard` (a `guards-ruleset` member),
# whose scanner walks tracked *.md
# under plugins/ and knowledge-base/ — which includes weakness-digest.md
# below. Its green is therefore EARNED by a real scan in the Phase-4
# ceiling, not argued. Before adding ANY path here, re-derive the
# intersection for EVERY content-scoped required check, and note that
# reachability can also widen without touching this array — a change to
# a generator's OUTPUT FORMAT (e.g. weakness-miner.sh emitting learning
# titles instead of bare basenames) moves the other input silently.
#
# `test` is content-scoped too since #6907: it aggregates the
# encryption-posture sweep, whose surface is the ledger, every *.tf,
# every file under apps/*/infra/, all markdown files under docs/legal/
# and their published mirrors under plugins/soleur/docs/pages/legal/
# (#8620, #13767), knowledge-base/legal/compliance-posture.md,
# knowledge-base/operations/expenses.md, and code files cited by
# enforced_at / app-layer-envelope evidence (#13767, ADR-343). That
# sweep's surface is disjoint from {weakness-digest.md} today. The whole `test` surface is NOT: since
# #12348 it also holds lint-cve-safe-status, which scans knowledge-base/
# wholesale (on diffs the oracle lane does not skip), and the same lint
# runs as the always-on `guards-ruleset` member `cve-safe-status`. The
# credential-path overlap is via `guards-ruleset`, not `test`. So the
# digest is reachable from BOTH contexts and those parts of their greens
# are EARNED by real runs in the Phase-4 ceiling below. Re-derive the
# intersection before adding a path here.
ALLOWED_PATHS=(
  "knowledge-base/project/weakness-digest.md"
)
for p in "${PATHS[@]}"; do
  allowed=false
  for a in "${ALLOWED_PATHS[@]}"; do
    [[ "$p" == "$a" ]] && { allowed=true; break; }
  done
  if [[ "$allowed" != "true" ]]; then
    echo "::error::add-path '$p' is not in the bot-PR safe-surface allowlist (${ALLOWED_PATHS[*]}). #6049 content-safety ceiling: the action can only earn a real gitleaks/lint-fixture green for paths it can actually scan; .gitleaks.toml allowlists plans/specs/references/learnings so a real scan there is blind. Add a Phase-4 preflight that can scan this path, then extend ALLOWED_PATHS."
    exit 1
  fi
done
# Commit identity is the soleur-infra App's, the same pair the pin-bump script pins
# (bump-inngest-bootstrap-pin.sh BOT_NAME/BOT_EMAIL): the PR author, the pusher and the
# commit author are then one identity (ADR-285). cla.yml allowlists soleur-infra[bot].
git config user.name "soleur-infra[bot]"
git config user.email "335404629+soleur-infra[bot]@users.noreply.github.com"
# Each staged path must be a regular file: a symlink or directory at an allowlisted
# path would stage a tree the string-equality allowlist above never looked at.
for p in "${PATHS[@]}"; do
  if [[ ! -f "$p" || -L "$p" ]]; then
    echo "::error::add-path '$p' is not a regular file (missing, a directory or a symlink); refusing to stage it."
    exit 1
  fi
done
git add -- "${PATHS[@]}"
if git diff --cached --quiet; then
  echo "No changes to commit"
  exit 0
fi
# --- #6049 content-safety ceiling (Tier 2, MANDATORY) ---
# Because the synthetic set now fabricates a green for `secret-guards`
# — whose members include `gitleaks scan` AND `lint fixture content` —
# the action must EARN both scans over its own
# staged diff before creating the PR. Any finding => fail loud, no
# branch pushed, no PR, no synthetics. Tier 1 (push-protection only)
# was REJECTED: it misses this repo's custom .gitleaks.toml rules +
# the entire lint-fixture-content PII class. (security-sentinel)
#
# gitleaks: pinned install (3rd site) — version + SHA256 MUST match
# secret-scan.yml and ci.yml test-scripts (enforced by
# required-checks-canonical-parity.test.sh Test 5). Scans the STAGED
# index only (`git --pre-commit --staged`) with the repo .gitleaks.toml
# (auto-loaded at repo root), mirroring secret-scan.yml's engine.
GITLEAKS_VERSION="8.24.2"
GITLEAKS_SHA256="fa0500f6b7e41d28791ebc680f5dd9899cd42b58629218a5f041efa899151a8e"
GITLEAKS_DIR="$(mktemp -d)"
curl --fail --retry 5 --retry-all-errors -sSLo "${GITLEAKS_DIR}/gitleaks.tgz" \
  "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"
echo "${GITLEAKS_SHA256}  ${GITLEAKS_DIR}/gitleaks.tgz" | sha256sum -c -
tar -xzf "${GITLEAKS_DIR}/gitleaks.tgz" -C "${GITLEAKS_DIR}" gitleaks
chmod +x "${GITLEAKS_DIR}/gitleaks"
if ! "${GITLEAKS_DIR}/gitleaks" git --pre-commit --staged --redact --no-banner --exit-code 1; then
  echo "::error::gitleaks found a secret-shaped string in the bot diff — refusing to create the PR or post synthetics (#6049 content-safety ceiling)."
  exit 1
fi
# lint fixture content: emails / prod Supabase refs / prod UUIDs — a
# class gitleaks does NOT cover and whose CI scope excludes the digest
# paths. Fail loud if node is unavailable rather than silently skipping
# a security gate.
if ! command -v node >/dev/null 2>&1; then
  echo "::error::node not found — cannot run lint-fixture-content over the bot diff (#6049 ceiling requires it)."
  exit 1
fi
if ! node apps/web-platform/scripts/lint-fixture-content.mjs "${PATHS[@]}"; then
  echo "::error::lint-fixture-content found a PII/prod-ref string in the bot diff — refusing to create the PR or post synthetics (#6049 content-safety ceiling)."
  exit 1
fi
# --- #12276 earned green for `waiver-discipline` (a `secret-guards` member) ---
# Same earned-green obligation as credential-path below: the member reads
# diff CONTENT, and the old "unreachable by construction" note in
# required-checks.txt leaned on weakness-digest.md never containing the
# token — but that file is generator-emitted (weakness-miner.sh), so the
# argument was a claim about today's output format. Mirror the member's
# own predicate (secret-scan.yml `waiver-discipline` member) over the
# staged diff: an added `gitleaks:allow` line without an
# `issue:#NNN <reason>` trailer fails loud, so the synthetic green is
# earned regardless of what the digest's format becomes. Parity Test 9.
violations=$(git diff --cached --unified=0 -- \
    ':!.github/workflows/secret-scan.yml' \
    ':!apps/web-platform/scripts/lint-fixture-content.mjs' \
    ':!.gitleaks.toml' \
    ':!AGENTS.md' \
    ':!knowledge-base/**' \
  | grep -E '^\+' \
  | grep -v '^\+\+\+ ' \
  | grep -E '(#|//)\s*gitleaks:allow\b' \
  | grep -vE '^\+\s*(#|//)' \
  | grep -vE '`[^`]*gitleaks:allow' \
  | grep -vE 'issue:#[0-9]+\s+\S{3,}' || true)
if [[ -n "$violations" ]]; then
  echo "::error::gitleaks:allow waivers MUST include 'issue:#NNN <reason>' trailer (reason >= 3 chars) — refusing to create the PR or post synthetics (#12276 earned green for waiver-discipline)." >&2
  echo "Offending lines:" >&2
  echo "$violations" >&2
  exit 1
fi
# --- #6882 earned green for `credential-path-guard` (a `guards-ruleset` member, ADR-139) ---
# A resolvable home-relative path to a real credential file makes Claude
# Code's harness auto-attach that file into model context when the doc
# loads — the vector that leaked a live Doppler token into transcripts.
#
# `credential-path-guard` is a member of the required `guards-ruleset`
# context, so the synthetic posted below is unconditional. Unlike `rule-body-lint` (#6103) and
# `sentry-destroy-required` (#6589) — whose fabricated greens are sound
# because their guarded surfaces sit OUTSIDE ALLOWED_PATHS — this gate's
# SCAN_DIRS (tracked *.md under plugins/ + knowledge-base/) INCLUDES
# knowledge-base/project/weakness-digest.md, which IS in ALLOWED_PATHS.
# ALLOWED_PATHS ∩ SCAN_DIRS is NON-empty, so the green must be EARNED
# here rather than argued from unreachability. Deleting this block
# fabricates a pass over a reachable surface; parity test 8 enforces it.
#
# Every ALLOWED_PATHS member is now .md (rule-metrics.json left the array with
# #8377, which untracked it — a bot PR can no longer stage it at all). Passing the
# full "${PATHS[@]}" stays correct: the scanner filters by extension itself, so the
# call does not depend on the array being .md-only and does not need revisiting if a
# non-.md path is added back.
if ! command -v python3 >/dev/null 2>&1; then
  echo "::error::python3 not found — cannot run lint-credential-path-literals over the bot diff (#6882 earned green requires it)."
  exit 1
fi
if ! python3 scripts/lint-credential-path-literals.py "${PATHS[@]}"; then
  echo "::error::lint-credential-path-literals found a resolvable credential-file path in the bot diff — refusing to create the PR or post synthetics (#6882 earned green)."
  exit 1
fi
# --- #12348 earned green for the `test` part held by lint-cve-safe-status (ADR-322) ---
# scripts/lint-cve-safe-status.py scans every knowledge-base/ index entry as the
# always-on `guards-ruleset` member `cve-safe-status`, and in the `test` sweep on
# diffs the oracle lane does not skip. ALLOWED_PATHS (weakness-digest.md) sits
# inside that surface, so both synthetic greens below must be earned here, not
# argued. --paths reads the STAGED blob of each entry (git add ran above), which
# is exactly what the commit below records. --paths accepts knowledge-base/
# paths ONLY (any other path is a usage error, exit 2): before adding a path
# outside knowledge-base/ to ALLOWED_PATHS, pass this arm only the KB subset.
# python3 presence is checked by the #6882 arm above. `-I` stops python3 reading
# PYTHON* variables, user site-packages and the script's own directory. Parity
# Test 11 pins this arm, its placement after `git add` and before the push, and its exit.
if ! python3 -I scripts/lint-cve-safe-status.py --paths "${PATHS[@]}"; then
  echo "::error::lint-cve-safe-status did not pass over the bot diff (exit 1: an advisory id beside a listed status word, or a file it refuses to read; exit 2: it could not run — see its output above) — refusing to create the PR or post synthetics (#12348 earned green)."
  exit 1
fi
# Refuse off-main runs (#6907 review). The branch below is cut from the
# ref the workflow checked out, and ALLOWED_PATHS bounds only what THIS
# step stages, not the PR diff. A workflow_dispatch on any other branch
# would carry that branch's commits into a PR whose every required
# check (including `test`, which now holds the encryption-posture sweep)
# is fabricated green below — the unreachability argument would not hold.
if [ "${GITHUB_REF:-}" != "refs/heads/main" ]; then
  echo "::error::bot-pr-with-synthetic-checks must run from refs/heads/main (got '${GITHUB_REF:-unset}'): an off-main branch would ship its own commits under fabricated required checks."
  exit 1
fi
DATE_SUFFIX="$(date -u +%Y-%m-%d)"
BRANCH="${BRANCH_PREFIX}${DATE_SUFFIX}"
# The App token reaches git as a per-command extra header (the form actions/checkout
# uses, built newline-free), never on an argument list and never in .git/config; the
# caller's checkout keeps no credential (persist-credentials: false), so the header
# is the only one.
_hdr="Authorization: basic $(printf '%s' "x-access-token:${_pr}" | base64 -w0)"
git_remote() {
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.https://github.com/.extraheader \
    GIT_CONFIG_VALUE_0="$_hdr" git "$@"
}
# A same-day re-run finds the branch a failed earlier run left behind, and a plain push
# would then be rejected as non-fast-forward with only raw git output. Name the recovery.
ls_rc=0
git_remote ls-remote --exit-code --heads origin "refs/heads/${BRANCH}" >/dev/null 2>&1 || ls_rc=$?
case "$ls_rc" in
  2) : ;;
  0)
    echo "::error::branch ${BRANCH} already exists on origin (an earlier run today pushed it). Close its PR if any, then delete it: gh api -X DELETE repos/${REPO}/git/refs/heads/${BRANCH} — or let the next scheduled run take a new date-suffixed branch."
    exit 1
    ;;
  *)
    echo "::error::could not check origin for branch ${BRANCH} (git ls-remote rc=${ls_rc}); refusing to push blind."
    exit 1
    ;;
esac
git checkout -b "$BRANCH"
git commit -m "$COMMIT_MESSAGE"
git_remote push -u origin "$BRANCH"
# Pass PR body via --body-file so multi-line content would round-trip
# cleanly if the single-line guard is ever relaxed.
BODY_FILE=$(mktemp)
printf '%s' "$PR_BODY" > "$BODY_FILE"
# Build args array so the conditional --draft flag does not become a
# quoted empty arg (would land in the title with `gh pr create --draft ""`).
PR_CREATE_ARGS=(
  --title "${PR_TITLE_PREFIX} ${DATE_SUFFIX}"
  --body-file "$BODY_FILE"
  --base main
  --head "$BRANCH"
)
if [[ "$DRAFT" == "true" ]]; then
  PR_CREATE_ARGS+=(--draft)
fi
gh_app pr create "${PR_CREATE_ARGS[@]}"
rm -f "$BODY_FILE"
# Apply labels (no-op when LABELS is empty). Labels must pre-exist —
# caller's responsibility per CHANGELOG.md v2.
if [[ -n "$LABELS" ]]; then
  while IFS= read -r label; do
    [[ -z "$label" ]] && continue
    gh_app pr edit "$BRANCH" --add-label "$label"
  done <<< "$LABELS"
fi
COMMIT_SHA=$(git rev-parse HEAD)
# Synthetic checks — satisfies CI Required + CLA Required rulesets on
# main. Use the Checks API (/check-runs), NOT Statuses API; rulesets
# require Check Runs from integration_id 15368. PRs authored as
# the workflow token don't re-trigger CI, and the rulesets match integration 15368 (the
# workflow token), so each required check is posted here under gh-token.
#
# CHECK_NAMES is DERIVED from scripts/required-checks.txt (the SSOT) —
# NOT hardcoded. #6049 fixed the drift where a hardcoded 6-name array
# fell behind the ruleset's 16 always-run 15368 contexts and every bot
# PR stalled at mergeState=BLOCKED forever. The file-vs-file parity test
# (plugins/soleur/test/required-checks-canonical-parity.test.sh) keeps
# the SSOT ≡ the canonical ruleset JSON, and a composite→SSOT guard in
# the same test catches any future re-hardcode here. `CodeQL` is NOT a
# required check (advisory since #9454: the merge queue is adopted and
# CodeQL cannot report on `merge_group`), so it is in no required set and
# not in the SSOT. If it is ever re-tightened (GHAS 57789) it stays out of
# the SSOT — a 15368 synthetic cannot satisfy a GHAS-bound gate.
#
# Parser: leading-`#`-only comment rule (kept in sync with
# scripts/lint-bot-synthetic-completeness.sh) — preserves multi-word
# names ("skill-security-scan PR gate") and `#`-bearing names ("waiver
# discipline (issue:#NNN trailer)"); NEVER `tr -d '[:space:]'`.
REQUIRED_CHECKS_FILE="scripts/required-checks.txt"
if [[ ! -f "$REQUIRED_CHECKS_FILE" ]]; then
  echo "::error::${REQUIRED_CHECKS_FILE} not found — the repo must be checked out before this action so CHECK_NAMES can be derived from the SSOT. Refusing to post an empty (deadlocking) synthetic set."
  exit 1
fi
input_rc=0
python3 - "$REQUIRED_CHECKS_FILE" 2>/dev/null <<'PYEOF' || input_rc=$?
import sys
try:
    data = open(sys.argv[1], "rb").read()
except OSError:
    sys.exit(5)
if b"\0" in data:
    sys.exit(1)
if data and not data.endswith(b"\n"):
    sys.exit(2)
try:
    data.decode("utf-8")
except UnicodeDecodeError:
    sys.exit(4)
PYEOF
if [[ "$input_rc" -eq 1 ]]; then
  echo "::error::required-checks population contains a NUL byte" >&2
  exit 1
fi
if [[ "$input_rc" -eq 2 ]]; then
  echo "::error::required-checks population has an unterminated final line" >&2
  exit 1
fi
if [[ "$input_rc" -eq 4 ]]; then
  echo "::error::required-checks population is not valid UTF-8" >&2
  exit 1
fi
if [[ "$input_rc" -ne 0 ]]; then
  echo "::error::could not validate the required-checks population byte input" >&2
  exit 1
fi
# Check names are byte-oriented measurement keys. Pin the parser to the
# C locale so Unicode whitespace stays exact data here just as it does in
# the wallclock watch/parity comparator; otherwise C.UTF-8 trims it away.
export LC_ALL=C
CHECK_NAMES=()
while IFS= read -r rcline; do
  [[ "$rcline" =~ ^[[:space:]]*# ]] && continue
  rcline="${rcline#"${rcline%%[![:space:]]*}"}"
  rcline="${rcline%"${rcline##*[![:space:]]}"}"
  if [[ "$rcline" == \"*\" ]]; then rcline="${rcline#\"}"; rcline="${rcline%\"}"; fi
  [[ -z "$rcline" ]] && continue
  CHECK_NAMES+=("$rcline")
done < "$REQUIRED_CHECKS_FILE"
if (( ${#CHECK_NAMES[@]} == 0 )); then
  echo "::error::no synthetic check names parsed from ${REQUIRED_CHECKS_FILE}" >&2
  exit 1
fi
duplicate_count="$(printf '%s\n' "${CHECK_NAMES[@]}" | sort | uniq -d | wc -l | tr -d ' ')"
if (( duplicate_count > 0 )); then
  echo "::error::required-checks population contains duplicate logical check names" >&2
  exit 1
fi
# Post one check-run per name, exactly once. cla-check / cla-evidence
# carry custom output titles/summaries via a `case`; all others share
# the generic change-summary. Sourcing from ONE list means no name is
# double-posted and no hardcoded block can silently diverge from the SSOT.
for check in "${CHECK_NAMES[@]}"; do
  case "$check" in
    cla-check)
      OUT_TITLE="CLA pre-approved"
      OUT_SUMMARY="Bot PR author (the soleur-infra App or github-actions[bot]) is in CLA allowlist"
      ;;
    cla-evidence)
      OUT_TITLE="CLA evidence not applicable"
      OUT_SUMMARY="Bot-authored PR — no CLA-signed contributions to attest."
      ;;
    *)
      OUT_TITLE="Bot PR"
      OUT_SUMMARY="${CHANGE_SUMMARY}"
      ;;
  esac
  if ! gh_gate api "repos/${REPO}/check-runs" \
    -f name="$check" \
    -f head_sha="$COMMIT_SHA" \
    -f status=completed \
    -f conclusion=success \
    -f "output[title]=${OUT_TITLE}" \
    -f "output[summary]=${OUT_SUMMARY}" >/dev/null 2>&1; then
    echo "::error::posting synthetic check-run failed; gh response output is suppressed because it can echo check names" >&2
    exit 1
  fi
done
if [[ "$SKIP_AUTO_MERGE" != "true" ]]; then
  gh_app pr merge "$BRANCH" --squash --auto
fi
