#!/usr/bin/env bash
#
# Drift guard for the "Inngest cutover-flip unit went silent" Better Stack Logs alert
# (apps/web-platform/infra/betterstack-logs-alerts.tf,
# logtail_exploration_alert.inngest_cutover_flip_silent) — #11820.
#
# WHAT THE ALERT IS FOR. After the flip-token split the cutover-flip unit runs `doppler run` under its
# own read/write Doppler token, so a revoked, rotated-alone or invalid flip token fails the unit before
# any script code runs, on every 30 s timer start. The throttled `noop-*` liveness row (one per
# CUTOVER_NOOP_THROTTLE_S, journald tag `inngest-cutover-flip`) then stops arriving as a JSON row. The
# same silence covers a boot-time flip-file write abort and the LUKS key-continuity probe, which only
# runs from the unit's terminal arms.
#
# HOW THE .tf IS READ: TWO VIEWS THAT MUST AGREE (#12726 review rounds 1 and 2). Terraform ignores `#`, `//`
# and `/* ... */` comments and sends a heredoc body as literal text, so a raw-text read alone can be shown a
# decoy that Terraform never evaluates: a `/* value = 0 */` above the real `value = 1`, or a pristine SQL
# heredoc inside `/* */` or inside another heredoc's body above a reverted one. The alerts file is therefore
# read through the shared lexer tests/scripts/lib/hcl-effective-text.sh (the chokepoint
# betterstack-alert-structure.test.sh uses; line count kept). strip_comments drops whole-line and `/* */`
# comments and KEEPS trailing `#` / `//` comments; blank_heredocs then blanks heredoc bodies and closers.
# Every anchor (the predicate opener, the runbook URL) and every definition / consumer /
# name-literal / operator / code-view header count reads that CODE view; the two flip blocks are cut from it
# by the lib's depth-aware block_of. These read the RAW file instead: the predicate's heredoc BODY (Terraform
# sends it whole; the lexer would blank a `#` line inside it), the subset rows S1-S5, the two-view rows
# (RAW_P_N, RAW_HDR_N, the span row, the raw half of each pin row, the raw lifecycle scan and the raw
# template ban).
#
# CONTRACT. The lexer is not Terraform (it does not track `${ }` depth, #12917; its heredoc marker is
# `[A-Za-z_][A-Za-z0-9_]*` where HCL's may hold a `-`; its closer match is ASCII where Terraform trims
# Unicode space), and three review rounds each found a construct it mis-models. So the guard does not chase
# shapes: the alerts file must stay inside a SUBSET of HCL the lexer models exactly, file-wide, and any line
# outside it reds (lead ruling R-subset, 2026-11-18):
#   S1  no `/*` anywhere in the raw file, so there is no block comment for the two to disagree on;
#   S2  every `${` / `%{` (and `$${` / `%%{`) closes on its own line, and its body holds no `"`, `#`, `/`,
#       `<`, `{`, `}` or `\`, so an interpolation cannot move where a "string" or a comment starts;
#   S3  every `<<` is in a whole-line `#` comment or on a canonical `key = <<-MARKER` opener line (marker
#       `[A-Za-z_][A-Za-z0-9_]*`, nothing after it), and the two raw flip blocks hold no `<<` at all;
#   S4  every line that starts with `resource` or `data` is the canonical `resource "type" "name" {` (no
#       escaped, unquoted or commented label), so a header Terraform reads is one the header rows count;
#   S5  a byte outside tab / 0x20-0x7e sits only on a whole-line `#` comment or a single-line
#       `key = "..."` string, so no heredoc closer can be one Terraform's TrimSpace sees and the lexer does not.
# Inside the subset strip_comments / blank_heredocs equal Terraform's reading (every comment, string and
# heredoc boundary falls where Terraform puts it), so the two-view, cardinality and span rows grade what
# Terraform evaluates. They stay as defense in depth: each pinned key (ALERT_PINS and the exploration pins)
# must hold in the RAW text AND in the effective text, with exactly-one raw cardinality: one raw line for
# the SQL local, exactly 2 raw column-0 flip headers, raw and effective blocks spanning the same
# lines (the raw block ends at its first column-0 `}`, the effective one at brace depth 0, so any early
# column-0 `}` reds), exactly one raw line per pinned key of each flip block (equal to its pin), no
# count/for_each/lifecycle/ignore_changes/provider/dynamic in either view, and no `${` / `%{` in the raw flip
# text but the one runbook-URL interpolation.
#
# The other infra *.tf are not subset-checked, and need not be: HCL parses each file alone, so a comment or a
# heredoc cannot span files and a desync in another file cannot change how the alerts file reads. What such a
# desync could do is hide a second definition of a flip local or resource from this guard's other-file scan,
# and Terraform refuses that ("Duplicate local value definition", "Duplicate resource ... configuration") unless
# the file is an override file, which betterstack-alert-structure.test.sh row 12 refuses (row 13 refuses a
# symlinked file). A desync that SHOWS the scan an extra definition or header only reds.
#
# RESIDUALS (not covered by this guard, each with its owner):
#   * the shared lexer does not track `${ }` depth (#12917): the subset rows make that unreachable IN THIS
#     FILE; the lexer's other consumers stay exposed (#12917);
#   * symlinked, `*override.tf`, `*override.tf.json` and `*.tf.json` files:
#     betterstack-alert-structure.test.sh rows 12-13 (this guard's other-file scan reads `*.tf` only,
#     following symlinks);
#   * a decoy in the apply workflow above the MAIN plan's first plan line (structural review A18,
#     pre-existing);
#   * the evaluator itself: the retired canary fired once (below), which does not show continued evaluation; no
#     live positive control remains;
#   * a skipped or killed apply (structural review A19) and live drift after it (structural review A21).
#
# WHAT THIS FILE PROTECTS, and why each row exists:
#   * The tag is PINNED TO THE EMITTER: `readonly LOG_TAG=` is read from inngest-cutover-flip.sh, so a
#     one-sided retag in the .tf reds here instead of silently disarming the alert.
#   * The predicate is compared WHOLE, whitespace-normalised. Since #12726 it is ADR-218's host-count
#     canon with a roster of one: the value is
#       greatest(toInt64(1) - toInt64(count(DISTINCT JSONExtractString(raw, 'host_name'))), 0)
#     (1 = the production host sent no object row in the window, 0 = healthy), over tag AND the pinned
#     production host AND `JSONType(raw,'message') = 'Object'`, with no GROUP BY (an aggregate without
#     one always returns one row, so a fully dark window reads 1, not "no data"). The JSONType conjunct
#     is the discriminator (CTO ruling, 2026-11-02): the flip rows carry an OBJECT-typed `message`, the
#     doppler error lines under the same tag carry a STRING one. The value expression, the roster
#     literal and the absence of GROUP BY each have their own row, so each revert reds for its own reason.
#     The whitespace normalisation runs under LC_ALL=C, and the predicate and the two flip blocks must be
#     PLAIN ASCII (tab, newline, 0x20-0x7e): Terraform's replace(..., "/\\s+/", " ") collapses only ASCII
#     whitespace (RE2 `\s`), so a U+3000 a locale-aware [[:space:]] would collapse here would ship raw.
#   * The PINNED TRIPLE (CTO F4, ADR-218 2026-11-17): `operator = "higher_than"`,
#     `value = 0`, `on_missing_data = "treat_as_zero"`. The evaluator has read 0 on every `lower_than`
#     silence alert measured in this account (#11869, #12180, #12726), so the inverted shape makes that
#     zero read healthy. There is no family-wide pin; this guard pins its own alert. Operator counts read
#     the effective text, so a WHOLE-LINE comment that records the old shape stays green (a trailing
#     `# was lower_than` on the operator line still reds) and a second executable operator line reds.
#   * The window is checked against the emitter: query_period must hold at least three throttle
#     intervals, or one late row would page.
#   * The paging semantics (check 300, query 900, confirmation 0, recovery 900, email only,
#     critical_alert=false, the free/paid escalation ternary) and the ARMED state (`paused = false`).
#   * SINGLE SOURCE. The bootstrap's host appears exactly once in the production predicate; the SQL local is
#     DEFINED exactly once, in the alerts file, and nowhere else under apps/web-platform/infra/ (locals are
#     module-global, so a second definition in another .tf would be the one in force) and has exactly 1
#     consumer (its exploration); the production name literal appears exactly twice (exploration + alert); and
#     the `inngest_cutover_flip_silent*` resource headers number exactly 2 across every infra *.tf. That count
#     reads the CODE view: a header in a whole-line or `/* */` comment or in a heredoc body does not count,
#     one behind a same-line `/* */` does (not anchored to line start); the raw alerts file must also hold
#     exactly 2 column-0 flip headers under ANY label suffix (the CONTRACT above), so a second pair cannot return
#     under any `inngest_cutover_flip_silent*` label.
#   * A throwaway canary pair, `inngest_cutover_flip_silent_canary` (#12726), ran the production query against a
#     host no machine has. PR 12865 added it. Run 44427650696 (push of PR 12704) first applied it: its Terraform apply
#     step succeeded 2026-11-19T00:17:32Z-00:17:37Z, and the run went red later, at the deploy-status probe. The vendor
#     alert `created_at` is 2026-11-19T00:17:34Z; incident 1054716397 `started_at` 2026-11-19T00:14:59Z precedes it
#     (cause unmeasured, consistent with window back-dating). The incident was still open, `resolved_at` null, at the one
#     read on 2026-11-30. That the evaluator delivered a non-zero value is an inference; the discriminating control is the
#     production alert, inverted in the same apply, which had opened no incident at that read. It shows the canary fired
#     once and does not show continued evaluation. PR 13218 removed the pair from the config (tracker #12878). Its two bare -target= lines
#     stay in the apply workflow until the cleanup PR. G4c requires the targets in 13218's own diff; after merge, the
#     Phase 4-5 procedure plus the #12878 probe hold that window, not this guard.
#   * CLOSED KEY SET. One row per flip block lists every code line as a path-qualified key or block header, from the
#     raw and the effective text, and compares it to a literal: an attribute the pin rows do not name (a narrowing
#     `where_condition`, a moved `date_range_from`, another escalation key) reds. A line the row cannot read prints `?`.
#   * Both resources are in the apply workflow's MAIN plan -target= allowlist (terraform-target-parity
#     covers terraform_data only, so this guard is the only enforcement for logtail resources).
#   * The incident text says the alert is EXPECTED during an owner-authorized replace (no suppression
#     is built; it stays open on #11820), the runbook section names the alert, the standing-alarms table
#     names it, and infra-validation.yml runs this guard in a blocking step.
#
# WHAT THIS FILE DOES NOT PROVE: that the alert is unpaused IN PRODUCTION (set by the merge apply), that the
# evaluator still delivers a non-zero value for this predicate shape (the retired canary fired once, on
# 2026-11-19), why the evaluator read 0 under `lower_than` (INFERRED, ADR-218
# 2026-11-05), nor that a real row reaches Better Stack. It compares values one diff can edit together —
# consistency, not integrity.
#
# Mutation rows live at the bottom. Each COPIES one source file into a scratch dir, mutates the COPY, and
# re-runs this guard against it through the FLIPSILENT_GUARD_* overrides. No tracked file is written.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$DIR/../../../.." && pwd)"
TF="${FLIPSILENT_GUARD_TF:-$REPO/apps/web-platform/infra/betterstack-logs-alerts.tf}"
WF="${FLIPSILENT_GUARD_WF:-$REPO/.github/workflows/apply-web-platform-infra.yml}"
EM="${FLIPSILENT_GUARD_EM:-$REPO/apps/web-platform/infra/inngest-cutover-flip.sh}"
RB="${FLIPSILENT_GUARD_RB:-$REPO/knowledge-base/engineering/operations/runbooks/inngest-server.md}"
LQ="${FLIPSILENT_GUARD_LQ:-$REPO/knowledge-base/engineering/operations/runbooks/betterstack-log-query.md}"
IV="${FLIPSILENT_GUARD_IV:-$REPO/.github/workflows/infra-validation.yml}"
BS="${FLIPSILENT_GUARD_BS:-$REPO/apps/web-platform/infra/inngest-bootstrap.sh}"
# The tree the definition count and the resource-header count read (every infra *.tf; the alerts
# file itself is always read through $TF, so a TF override is never double-counted).
INFRA="${FLIPSILENT_GUARD_INFRA:-$REPO/apps/web-platform/infra}"

pass=0; fail=0; FAILED=()
ok() { pass=$((pass + 1)); printf '[ok] %s\n' "$1"; }
no() { fail=$((fail + 1)); FAILED+=("$1"); printf '[FAIL] %s\n' "$1"; }

# Pure-bash helpers (no pipes): has LITERAL TEXT -> TEXT contains LITERAL; cnt LITERAL TEXT -> occurrences.
has() { [[ "$2" == *"$1"* ]]; }
cnt() { local t="${2//"$1"/}"; printf '%s' $(( (${#2} - ${#t}) / ${#1} )); }

# Byte-identical to the ghcr-blocked-alert copy (the P1b assert_fixture_dir shape): a cd-failed
# override yields EMPTY and would root every read at /.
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
assert_fixture_dir "$TF"; assert_fixture_dir "$WF"; assert_fixture_dir "$EM"; assert_fixture_dir "$RB"; assert_fixture_dir "$LQ"; assert_fixture_dir "$IV"; assert_fixture_dir "$BS"; assert_fixture_dir "$INFRA"
[ -d "$INFRA" ] || { printf '[FATAL] not a directory: %s\n' "$INFRA" >&2; exit 2; }

# INSTRUMENT SELF-TEST — both helpers must move their own counter before any verdict is trusted.
_p0=$pass; _f0=$fail
{ ok "self-test"; no "self-test"; } >/dev/null
if [ "$pass" -ne $((_p0 + 1)) ] || [ "$fail" -ne $((_f0 + 1)) ] || [ "${#FAILED[@]}" -ne 1 ]; then
  printf '[FATAL] instrument self-test: ok()/no() did not each move their counter\n' >&2; exit 2
fi
pass=$_p0; fail=$_f0; FAILED=()

for f in "$TF" "$WF" "$EM" "$RB" "$LQ" "$IV" "$BS"; do
  [ -r "$f" ] || { printf '[FATAL] unreadable: %s\n' "$f" >&2; exit 2; }
done

# The shared HCL lexer, resolved from the REPO ROOT as its other consumers do (the lib's one home, never a copy
# next to this suite): strip_comments drops whole-line and `/* */` comments, keeps trailing `#` / `//` comments
# and keeps the line count.
HCL_LIB="$REPO/tests/scripts/lib/hcl-effective-text.sh"
[ -f "$HCL_LIB" ] || { printf '[FATAL] shared HCL lexer not found at %s\n' "$HCL_LIB" >&2; exit 2; }
# shellcheck source=../../../../tests/scripts/lib/hcl-effective-text.sh
. "$HCL_LIB" || { printf '[FATAL] could not source %s\n' "$HCL_LIB" >&2; exit 2; }

# The EFFECTIVE text of the alerts file (whole-line and `/* */` comments gone, trailing comments kept, line
# count kept), and its CODE view (heredoc bodies and closers blanked too), which every anchor and every count
# below reads but the RAW ones the header lists (the predicate body, the subset rows S1-S5, RAW_P_N,
# RAW_HDR_N, the span row, the raw halves of the pin rows, the lifecycle scan and the template ban).
TF_EFF="$(strip_comments "$TF")"
[ -n "$TF_EFF" ] || { printf '[FATAL] strip_comments produced no text for %s\n' "$TF" >&2; exit 2; }
TF_CODE="$(blank_heredocs <<< "$TF_EFF")"
# The predicate heredoc: its opener is the FIRST one in the CODE view (a decoy inside `/* */` or inside
# another heredoc's body is not), and its body is read RAW from the file from that line on: Terraform sends a
# heredoc body whole.
SQL_LN="$(awk '/^[[:space:]]*inngest_cutover_flip_silent_sql[[:space:]]*=[[:space:]]*<<-SQL[[:space:]]*$/{print NR; exit}' <<< "$TF_CODE")"
LOCAL_SQL=""
[ -n "$SQL_LN" ] && LOCAL_SQL="$(awk -v s="$SQL_LN" 'NR <= s {next} /^[[:space:]]*SQL[[:space:]]*$/{exit} {print}' "$TF")"
# Layout-independent view: every run of whitespace is one space, and no space sits inside a
# parenthesis pair (the resource collapses it the same way). LC_ALL=C: [[:space:]] is then ASCII only, as RE2's `\s`.
SQL_1="$(tr '\n' ' ' <<< "$LOCAL_SQL" | LC_ALL=C sed 's/[[:space:]][[:space:]]*/ /g; s/( /(/g; s/ )/)/g; s/^ //; s/ $//')"
# The two flip blocks in the CODE view (none of them holds a heredoc, so on the pristine tree this is the
# effective text), each cut by BRACE DEPTH with the lib's block_of, as every other lib consumer cuts a block
# (betterstack-alert-structure.test.sh block_text): a column-0 `}` in real code then ends nothing early here,
# so the span row below sees the raw block stop short of it.
eff_blk() { block_of "$TF" "$1" "$2" | blank_heredocs; }
ALERT="$(eff_blk logtail_exploration_alert inngest_cutover_flip_silent)"
EXPL="$(eff_blk logtail_exploration inngest_cutover_flip_silent)"
# The same two blocks and the SQL local in the RAW file, for the two-view rows (the header's CONTRACT).
# raw_blk stays lexer-free on purpose: it ends at the first column-0 `}`, whatever that `}` is.
raw_blk() { awk -v h="$1" 'index($0, h) == 1 {f=1} f{print} f&&/^\}/{exit}' "$TF"; }
ALERT_RAW="$(raw_blk 'resource "logtail_exploration_alert" "inngest_cutover_flip_silent" {')"
EXPL_RAW="$(raw_blk 'resource "logtail_exploration" "inngest_cutover_flip_silent" {')"
SQL_RAW=""
[ -n "$SQL_LN" ] && SQL_RAW="$(awk -v s="$SQL_LN" 'NR < s {next} {print} NR > s && /^[[:space:]]*SQL[[:space:]]*$/{exit}' "$TF")"
# Every OTHER infra *.tf that could define or declare a flip local or resource, in its CODE view. Terraform locals and
# resources are module-global, so a definition or a header in another file counts as much as one in the alerts file.
# One grep lists the candidates (the fixed name is never split by a comment: a comment ends an identifier, and inside a
# "string" nothing is a comment), then only those few are lexed; .terraform/ is never walked. The alerts file itself
# is always read through $TF, so a TF override is never double-counted. `-R` follows a symlinked *.tf (Terraform loads
# one), and a grep error (rc 2: an unreadable file) is FATAL, never read as "no other definition".
OTHER_TF_CODE=""
_grc=0; _cands="$(grep -RlF --include='*.tf' --exclude-dir=.terraform -- 'inngest_cutover_flip_silent' "$INFRA")" || _grc=$?
if [ "$_grc" -ge 2 ]; then
  printf '[FATAL] grep exited %s listing the infra *.tf that name a flip local or resource under %s\n' "$_grc" "$INFRA" >&2; exit 2
fi
while IFS= read -r _tf; do
  [ -n "$_tf" ] || continue
  OTHER_TF_CODE+="$(strip_comments "$_tf" | blank_heredocs)"$'\n'
done <<< "$(grep -vxF -- "$INFRA/betterstack-logs-alerts.tf" <<< "$_cands")"
# Bounded at the first `rc=` line-start — the plan step's own `rc=${PIPESTATUS[0]}` capture.
# The old `rc=$?` terminator never matched it, so the slice silently ran to EOF (#11899).
MAIN_PLAN="$(awk '/^[[:space:]]*terraform plan -no-color/{f=1} f{print} f&&/^[[:space:]]*rc=/{exit}' "$WF")"

# Whole-line assertions anchored at both ends, with the lib's one trailing-comment grammar B4_TAIL (an optional
# trailing `#` / `//` comment, as pin_bad below); greps over captured variables read HERE-STRINGS,
# never `printf … | grep -q` (pipefail + early-match SIGPIPE fails a negated check OPEN).
line_in() { grep -qE "^[[:space:]]*$2${B4_TAIL}" <<< "$1"; }
top_in() { grep -qE "^  $2${B4_TAIL}" <<< "$1"; }
blk_in() { grep -qE "^    $2${B4_TAIL}" <<< "$1"; }

[ -n "$LOCAL_SQL" ] \
  && ok "the predicate local is a heredoc this guard can read" \
  || no "inngest_cutover_flip_silent_sql: heredoc not found — every predicate row below would be vacuous"
# PLAIN ASCII ONLY: Terraform's replace(..., "/\\s+/", " ") is RE2, whose `\s` is [\t\n\f\r ] and nothing else, so a
# Unicode separator (U+3000, U+00A0 ...) in the predicate ships raw in sql_query while a locale-aware [[:space:]]
# would have collapsed it in every row here. The raw heredoc body and the two flip blocks: tab, newline, 0x20-0x7e.
_nonascii=""
for _v in LOCAL_SQL ALERT EXPL; do
  LC_ALL=C grep -q $'[^\t -~]' <<< "${!_v}" && _nonascii="$_nonascii $_v"
done
if [ -n "$LOCAL_SQL" ] && [ -z "$_nonascii" ]; then
  ok "the predicate heredoc and the two flip resource blocks are plain ASCII (tab, newline, 0x20-0x7e)"
else
  no "a byte outside plain ASCII (tab, newline, 0x20-0x7e) sits in the flip predicate or a flip resource block (${_nonascii# }) — Terraform's RE2 \\s does not collapse it, so it would ship raw in sql_query"
fi

# ── the HCL subset (lead ruling R-subset, 2026-11-18; the header's CONTRACT) ─────────────────────────────
# Five rows over the WHOLE raw alerts file, every byte-class match under LC_ALL=C. Inside S1-S5 the lexer's comment,
# string and heredoc boundaries are Terraform's, so every effective-view row below grades what Terraform evaluates.
# lines_of: stdin `N:text` (grep -n) -> "COUNT, at line(s) N N ...", at most 8 line numbers; empty when stdin is empty.
lines_of() { awk -F: '{ n++; if (n <= 8) l = l " " $1 } END { if (n) printf "%d, at line%s%s%s", n, (n > 1 ? "s" : ""), l, (n > 8 ? " ..." : "") }'; }
S1_BAD="$(LC_ALL=C grep -nF '/*' "$TF" | lines_of)"
[ -z "$S1_BAD" ] \
  && ok "subset S1: no /* anywhere in the raw alerts file (no block comment for the lexer and Terraform to disagree on)" \
  || no "subset S1: the raw alerts file holds a /* (${S1_BAD}) — a block comment the lexer opens or misses can hide real code from Terraform or from this guard"
# S2: strip every well-formed one-line interpolation, then any `${` / `%{` left is one that spans a line or whose body
# holds a quote, a comment opener, a heredoc opener, a nested brace or an escape.
S2_N="$(LC_ALL=C grep -cE '[$%]\{' "$TF")"
S2_BAD="$(LC_ALL=C sed -E 's/[$%]\{[^"#/<{}\\]*\}//g' "$TF" | LC_ALL=C grep -nE '[$%]\{' | lines_of)"
[ -z "$S2_BAD" ] \
  && ok "subset S2: each of the ${S2_N} interpolation lines closes every \${ / %{ on its own line with no quote, #, /, <, brace or backslash in its body" \
  || no "subset S2: a \${ or %{ does not close on its own line or carries a quote, #, /, <, brace or backslash in its body (${S2_BAD}) — the lexer does not track \${ } depth (#12917), so it can end a string or open a comment Terraform does not"
S3_OPEN_RE='^[0-9]+:[[:space:]]*[a-z0-9_]+[[:space:]]*=[[:space:]]*<<-?[A-Za-z_][A-Za-z0-9_]*$'
S3_BAD="$(LC_ALL=C grep -n '<<' "$TF" | LC_ALL=C grep -vE '^[0-9]+:[[:space:]]*#' | LC_ALL=C grep -vE "$S3_OPEN_RE" | lines_of)"
S3_FLIP=""
for _b in ALERT_RAW EXPL_RAW; do has '<<' "${!_b}" && S3_FLIP+=" ${_b}"; done
[ -z "$S3_BAD" ] && [ -z "$S3_FLIP" ] \
  && ok "subset S3: every << is in a whole-line # comment or on a canonical 'key = <<-MARKER' opener line, and no raw flip block holds a <<" \
  || no "subset S3: a << is neither in a whole-line # comment nor a canonical 'key = <<-MARKER' opener line (${S3_BAD:-none}), or sits in a raw flip block (${S3_FLIP# }) — a heredoc the lexer does not see (a marker with a -, an opener after a call or a comma) is code to this guard and a string to Terraform"
S4_BAD="$(LC_ALL=C grep -nE '^[[:space:]]*(resource|data)([^A-Za-z0-9_-]|$)' "$TF" | LC_ALL=C grep -vE '^[0-9]+:(resource|data) "[a-z0-9_]+" "[a-z0-9_]+" \{$' | lines_of)"
[ -z "$S4_BAD" ] \
  && ok "subset S4: every resource / data line is the canonical column-0 'resource \"type\" \"name\" {' form" \
  || no "subset S4: a resource / data line is not the canonical column-0 'resource \"type\" \"name\" {' form (${S4_BAD}) — an escaped, unquoted or commented label is the same Terraform address but no header row counts it"
S5_BAD="$(LC_ALL=C grep -n $'[^\t -~]' "$TF" | LC_ALL=C grep -vE '^[0-9]+:[[:space:]]*#' | LC_ALL=C grep -vE '^[0-9]+:[[:space:]]*[a-z0-9_]+[[:space:]]*=[[:space:]]*"([^"\\]|\\.)*"[[:space:]]*$' | lines_of)"
[ -z "$S5_BAD" ] \
  && ok "subset S5: every byte outside tab / 0x20-0x7e sits on a whole-line # comment or a single-line key = \"...\" string" \
  || no "subset S5: a byte outside tab / 0x20-0x7e sits on a line that is neither a whole-line # comment nor a single-line key = \"...\" string (${S5_BAD}) — Terraform trims Unicode space around a heredoc closer (bytes.TrimSpace) and the lexer does not, so a U+00A0 closer ends a heredoc for one of them only"

# ── the emitter: the tag and the cadence are READ, not retyped ────────────────────────────────
EMIT_TAG="$(sed -n 's/^readonly LOG_TAG="\([^"]*\)".*/\1/p' "$EM" | head -1)"
if [ "$EMIT_TAG" = "inngest-cutover-flip" ]; then
  ok "inngest-cutover-flip.sh logs under readonly LOG_TAG=inngest-cutover-flip; the tag is captured from it"
else
  no "inngest-cutover-flip.sh no longer defines readonly LOG_TAG=inngest-cutover-flip (got '${EMIT_TAG:-<none>}') — the alert would silently stop matching"
fi
# The host_name the alert pins is the literal the bootstrap renders into Vector's @@HOST_NAME@@ sentinel for
# the inngest host: read it from there, so a host rename that leaves the .tf behind reds here.
BS_HOST="$(sed -n "s/^[[:space:]]*sed -i 's|@@HOST_NAME@@|\([^|]*\)|g'.*/\1/p" "$BS" | head -1)"
if [ -n "$BS_HOST" ] && grep -qF "JSONExtractString(raw, 'host_name') = '${BS_HOST}'" <<< "$(tr '\n' ' ' <<< "$LOCAL_SQL" | LC_ALL=C sed 's/[[:space:]][[:space:]]*/ /g')"; then
  ok "the alert pins host_name = '${BS_HOST}', the literal inngest-bootstrap.sh renders into Vector's @@HOST_NAME@@"
else
  no "the alert's host_name pin does not match the inngest host literal inngest-bootstrap.sh renders (got '${BS_HOST:-<none>}')"
fi
THROTTLE="$(sed -n 's/^NOOP_THROTTLE_S="\${CUTOVER_NOOP_THROTTLE_S:-\([0-9][0-9]*\)}".*/\1/p' "$EM" | head -1)"
if [ -n "$THROTTLE" ]; then
  ok "the emitter's noop throttle default is ${THROTTLE} s (read from NOOP_THROTTLE_S)"
else
  no "could not read the emitter's NOOP_THROTTLE_S default — the window-vs-cadence row below would be vacuous"
fi

# ── the predicate, compared whole ─────────────────────────────────────────────────────────────
# ADR-218's host-count canon with a roster of one (#12726): the egress_gw_probe_silent_sql form with the roster
# constant 1. Canaries of that form fired (egress incident 1048213461, this predicate's own 1054716397), so the flip
# alert stays on the proven form.
EXPECT_VALUE="greatest(toInt64(1) - toInt64(count(DISTINCT JSONExtractString(raw, 'host_name'))), 0) AS value"
EXPECT_SQL="SELECT toDateTime({{end_time}}) AS time, ${EXPECT_VALUE} FROM {{source}} WHERE dt BETWEEN {{start_time}} AND {{end_time}}"
EXPECT_SQL+=" AND JSONExtractString(raw, 'SYSLOG_IDENTIFIER') IN ('${EMIT_TAG}')"
EXPECT_SQL+=" AND JSONExtractString(raw, 'host_name') = 'soleur-inngest-prd'"
EXPECT_SQL+=" AND JSONType(raw, 'message') = 'Object'"
if [ -n "$EMIT_TAG" ] && [ "$SQL_1" = "$EXPECT_SQL" ]; then
  ok "the predicate equals the string built from the emitter's own tag (tag + pinned host + object-typed message, one aggregate, dt column)"
else
  no "the predicate is not the expected string (missing-host count over tag + pinned host + object-typed message, no GROUP BY, dt column)"
fi
# Rows 3, 4 and 5 of the mutation matrix each break the whole-SQL row above; each also has its OWN row here, so a
# battery row proves the revert it names, not merely "the SQL changed".
grep -qE "greatest\(toInt64\([0-9]+\) - toInt64\(count\(DISTINCT JSONExtractString\(raw, 'host_name'\)\)\), 0\) AS value" <<< "$SQL_1" \
  && ok "the value expression is the missing-host count: greatest(toInt64(N) - toInt64(count(DISTINCT host_name)), 0)" \
  || no "the value expression is not the missing-host count greatest(toInt64(N) - toInt64(count(DISTINCT host_name)), 0) — a row count reads 0 as silent and the evaluator's 0 would page"
grep -qF "greatest(toInt64(1) - toInt64(count(DISTINCT " <<< "$SQL_1" \
  && ok "the roster literal is toInt64(1): one production Inngest host, so a dark window reads exactly 1" \
  || no "the roster literal is not toInt64(1) — toInt64(0) would read 0 forever (never pages), a larger roster would page on a healthy host"
if grep -qiE '(^|[^A-Za-z_])GROUP[[:space:]]+BY([^A-Za-z_]|$)' <<< "$LOCAL_SQL"; then
  no "the predicate carries a GROUP BY — a fully dark window would return no row (no data) instead of the value 1"
else
  ok "the predicate has no GROUP BY (an aggregate without one always returns one row, so a dark window reads 1)"
fi
# A roster of one is ONE host literal: it must occur exactly once in the flattened predicate, and be the host
# inngest-bootstrap.sh renders (read above).
if [ -n "$BS_HOST" ] && [ "$(grep -oF "'${BS_HOST}'" <<< "$SQL_1" | wc -l)" -eq 1 ]; then
  ok "'${BS_HOST}' appears exactly once in the flattened production predicate (the roster constant counts exactly that one host)"
else
  no "the production predicate does not carry the bootstrap host '${BS_HOST:-<none>}' exactly once — a second occurrence is a second condition on the one host the roster constant counts"
fi
grep -qF "JSONExtractString(raw, 'SYSLOG_IDENTIFIER') IN ('${EMIT_TAG}')" <<< "$SQL_1" \
  && ok "the tag conjunct: SYSLOG_IDENTIFIER IN (the emitter's tag) - written as IN so the key-probe alert's own tag equality stays the only equality form in the file" \
  || no "the SYSLOG_IDENTIFIER conjunct is missing or altered"
grep -qF "JSONExtractString(raw, 'host_name') = 'soleur-inngest-prd'" <<< "$SQL_1" \
  && ok "the host conjunct pins the production Inngest host (a web or dev host cannot satisfy it)" \
  || no "the host_name = 'soleur-inngest-prd' conjunct is missing or altered"
grep -qF "JSONType(raw, 'message') = 'Object'" <<< "$SQL_1" \
  && ok "the discriminator: the message is an OBJECT (the doppler error lines under the same tag are strings)" \
  || no "the JSONType(raw,'message') = 'Object' discriminator is missing or altered — a failing unit's own doppler error lines would keep the alert green"
if grep -qiE '(^|[^A-Za-z_])NOT([^A-Za-z_]|$)|!=|<>' <<< "$LOCAL_SQL"; then
  no "the predicate carries a negation — an unreadable row would read as a liveness row"
else
  ok "the predicate has no negation"
fi

EXPL_QRY="$(awk '/^  query \{/{f=1} f{print} f&&/^  \}/{exit}' <<< "$EXPL")"
EXPL_VAR="$(awk '/^  variable \{/{f=1} f{print} f&&/^  \}/{exit}' <<< "$EXPL")"
blk_in "$EXPL_QRY" 'sql_query[[:space:]]*=[[:space:]]*replace\(trimspace\(local\.inngest_cutover_flip_silent_sql\), "/\\\\s\+/", " "\)' \
  && ok "the exploration carries THIS predicate, collapsed to one line (the sibling's perpetual-diff rule)" \
  || no "the exploration does not carry local.inngest_cutover_flip_silent_sql as its sql_query"
blk_in "$EXPL_VAR" 'values[[:space:]]*=[[:space:]]*\[local\.vector_prd_source_id\]' \
  && ok "the exploration reads the prd Vector source" \
  || no "the exploration's source variable is not local.vector_prd_source_id"
[ "$(grep -cE '^  query \{' <<< "$EXPL")" -eq 1 ] && [ "$(grep -cE '^  variable \{' <<< "$EXPL")" -eq 1 ] \
  && blk_in "$EXPL_QRY" 'source_variable[[:space:]]*=[[:space:]]*"source"' \
  && blk_in "$EXPL_QRY" 'query_type[[:space:]]*=[[:space:]]*"sql_expression"' \
  && blk_in "$EXPL_VAR" 'name[[:space:]]*=[[:space:]]*"source"' \
  && ok "the exploration has exactly one query and one variable block, wired source_variable=source -> variable source" \
  || no "the exploration's query/variable wiring is not exactly one sql_expression query reading variable \"source\""

[ -n "$ALERT" ] && ok "logtail_exploration_alert.inngest_cutover_flip_silent exists (exact header)" \
  || no "logtail_exploration_alert.inngest_cutover_flip_silent is missing"
top_in "$ALERT" 'exploration_id[[:space:]]*=[[:space:]]*logtail_exploration\.inngest_cutover_flip_silent\.id' \
  && ok "the alert watches ITS OWN exploration" \
  || no "the alert's exploration_id is not logtail_exploration.inngest_cutover_flip_silent.id"
top_in "$ALERT" 'name[[:space:]]*=[[:space:]]*"soleur-inngest-cutover-flip-silent-prd"' \
  && top_in "$EXPL" 'name[[:space:]]*=[[:space:]]*"soleur-inngest-cutover-flip-silent-prd"' \
  && ok "both are named soleur-inngest-cutover-flip-silent-prd" \
  || no "the exploration/alert name drifted from soleur-inngest-cutover-flip-silent-prd"
# The pinned triple (CTO F4): each attribute its own row, so mutation rows 1 and 2 and A4 red for their own reason.
top_in "$ALERT" 'alert_type[[:space:]]*=[[:space:]]*"threshold"' \
  && ok "the production alert is a threshold alert" \
  || no "the production alert is not alert_type = threshold"
top_in "$ALERT" 'operator[[:space:]]*=[[:space:]]*"higher_than"' \
  && ok "the production alert pages on higher_than: the evaluator's stuck 0 reads healthy, a missing host (1) pages" \
  || no "the production alert's operator is not higher_than — under lower_than the evaluator's stuck 0 opens a false incident (#11869, #12726)"
top_in "$ALERT" 'value[[:space:]]*=[[:space:]]*0' \
  && ok "the production alert's threshold value is 0 (any missing host pages)" \
  || no "the production alert's value is not 0 — with a one-host roster any other threshold never pages"
top_in "$ALERT" 'on_missing_data[[:space:]]*=[[:space:]]*"treat_as_zero"' \
  && ok "treat_as_zero kept (CTO R2): a no-data read is 0 = healthy; a dark window is caught by the aggregate, which returns 1" \
  || no "on_missing_data is not treat_as_zero"
# Operator lines are counted over the blocks as read (code view: whole-line and `/* */` comments already blank, a
# trailing comment kept): a whole-line comment recording the old shape is allowed (mutation row M18), a second
# executable operator line or a lower_than anywhere in the executable text of the alert is not (a trailing
# `# was lower_than` on a code line counts as executable text and reds).
if [ "$(grep -cE '^[[:space:]]*operator[[:space:]]*=' <<< "$ALERT")" -eq 1 ] \
   && ! grep -qF 'lower_than' <<< "$ALERT"; then
  ok "exactly one executable operator line in the production alert, and no lower_than in its executable text"
else
  no "the production alert has more than one executable operator line, or lower_than appears in its executable text"
fi
top_in "$ALERT" 'paused[[:space:]]*=[[:space:]]*false' \
  && ok "paused = false on its own line — the alert is armed (re-armed under #9927 step D2-1a / #12221 decision 2; was paused under the #11869 false positive)" \
  || no "the alert is not armed (paused = false on its own line) — the #9927 D2-1a re-arm must not be lost silently"
top_in "$ALERT" 'email[[:space:]]*=[[:space:]]*true' \
  && top_in "$ALERT" 'push[[:space:]]*=[[:space:]]*false' \
  && top_in "$ALERT" 'call[[:space:]]*=[[:space:]]*false' \
  && top_in "$ALERT" 'sms[[:space:]]*=[[:space:]]*false' \
  && top_in "$ALERT" 'critical_alert[[:space:]]*=[[:space:]]*false' \
  && ok "email = true, push/call/sms/critical_alert = false (an alert that fires during every owner-authorized replace must not page)" \
  || no "the channel set drifted from email-only with critical_alert=false"
top_in "$ALERT" 'confirmation_period[[:space:]]*=[[:space:]]*0' \
  && top_in "$ALERT" 'check_period[[:space:]]*=[[:space:]]*300' \
  && top_in "$ALERT" 'query_period[[:space:]]*=[[:space:]]*900' \
  && top_in "$ALERT" 'recovery_period[[:space:]]*=[[:space:]]*900' \
  && ok "check 300 / query 900 / recovery 900 with no confirmation delay (the 900 s ceiling every recent alert stays within)" \
  || no "the paging windows drifted from check 300 / query 900 / confirmation 0 / recovery 900"
QP="$(sed -n 's/^  query_period[[:space:]]*=[[:space:]]*\([0-9][0-9]*\).*/\1/p' <<< "$ALERT" | head -1)"
if [ -n "$THROTTLE" ] && [ -n "$QP" ] && [ "$QP" -ge $((THROTTLE * 3)) ]; then
  ok "the ${QP} s window holds at least three of the emitter's ${THROTTLE} s noop intervals (one late row cannot page)"
else
  no "the query window (${QP:-<none>} s) is shorter than three of the emitter's noop intervals (${THROTTLE:-<none>} s)"
fi
# Both flip blocks, in BOTH views: a `"${"/*"}"` makes the lexer open a comment Terraform does not have,
# so a real lifecycle block can be missing from the effective text only; a raw hit can only be a false red,
# never a false green.
if grep -qE '^[[:space:]]*(count|for_each|lifecycle|ignore_changes|provider|dynamic)\b' \
     <<< "$ALERT"$'\n'"$EXPL"$'\n'"$ALERT_RAW"$'\n'"$EXPL_RAW"; then
  no "a flip resource block carries count/for_each/lifecycle/ignore_changes/provider/dynamic in its raw or effective text — the resource could silently not exist, never reconcile or bind another provider"
else
  ok "no count/for_each/lifecycle/ignore_changes/provider/dynamic in the raw or effective text of the two flip blocks (each exists and reconciles)"
fi
line_in "$ALERT" 'policy_id[[:space:]]*=[[:space:]]*var\.betterstack_paid_tier \? tonumber\(betteruptime_policy\.uptime\[0\]\.id\) : null' \
  && line_in "$ALERT" 'team_name[[:space:]]*=[[:space:]]*var\.betterstack_paid_tier \? null : "Your team"' \
  && ok "the escalation target is the free/paid ternary every sibling uses (ADR-218)" \
  || no "the escalation_target drifted from the sibling ternary"
# No suppression exists, so the alert MUST tell the reader it is expected during a replace. Both incident_cause greps walk
# ONE string from its opening quote (an escaped quote stays inside it), so text that sits in a later string literal of an
# expression does not count.
grep -qE '^  incident_cause[[:space:]]*=[[:space:]]*"([^"\\]|\\.)*EXPECTED during an owner-authorized inngest-host-replace' <<< "$ALERT" \
  && ok "the incident text says the alert is EXPECTED during an owner-authorized inngest-host-replace" \
  || no "the incident text no longer says the alert fires during an owner-authorized replace (no suppression is built)"

# The whole value, the section's exact anchor, then the end of the line: another anchor under the same prefix or a
# ternary suffix reds.
RB_URL_RE='^[[:space:]]*inngest_cutover_flip_silent_runbook_url[[:space:]]*=[[:space:]]*"https://github\.com/jikig-ai/soleur/blob/main/knowledge-base/engineering/operations/runbooks/inngest-server\.md#flip-token-split-adr-282-addendum-2026-10-30-9927-item-4"'"${B4_TAIL}"
grep -qE '^  incident_cause[[:space:]]*=[[:space:]]*"([^"\\]|\\.)*[Rr]unbook: \$\{local\.inngest_cutover_flip_silent_runbook_url\}"[[:space:]]*$' <<< "$ALERT" \
  && blk_in "$ALERT" 'runbook[[:space:]]*=[[:space:]]*local\.inngest_cutover_flip_silent_runbook_url' \
  && grep -qE "$RB_URL_RE" <<< "$TF_CODE" \
  && ok "incident_cause and metadata.runbook carry the alert's runbook URL (the email is what a reader acts on)" \
  || no "the incident has no clickable inngest-server.md Flip-token split runbook URL"

# The name ends at a non-identifier character: the runbooks also name the retired `..._silent_canary`, and a record of
# that pair must not stand in for the production alert.
grep -qF '### Flip-token split' "$RB" && grep -qE '(^|[^A-Za-z0-9_])inngest_cutover_flip_silent([^A-Za-z0-9_-]|$)' "$RB" \
  && ok "the runbook's Flip-token split section exists and names the alert" \
  || no "the runbook no longer names inngest_cutover_flip_silent under its Flip-token split section"
grep -qE 'logtail_exploration_alert\.inngest_cutover_flip_silent([^A-Za-z0-9_-]|$)' "$LQ" \
  && ok "betterstack-log-query.md's standing-alarms table names the alert" \
  || no "the standing-alarms row in betterstack-log-query.md is missing"

# The slice must have terminated ON the capture line (count-compare over its last line):
# a deleted or renamed rc= capture re-opens the silent run-to-EOF overshoot (#11899).
[ "$(printf '%s\n' "$MAIN_PLAN" | tail -1 | grep -cE '^[[:space:]]*rc=\$\{PIPESTATUS\[0\]\}$')" -eq 1 ] \
  && ok "MAIN_PLAN is bounded: its last line is the plan step's rc= capture" \
  || no "MAIN_PLAN does not end on the plan step's rc= capture — the slice overshoots past the step or the capture moved"
grep -qE '^[[:space:]]*-target=logtail_exploration\.inngest_cutover_flip_silent \\$' <<< "$MAIN_PLAN" \
  && grep -qE '^[[:space:]]*-target=logtail_exploration_alert\.inngest_cutover_flip_silent \\$' <<< "$MAIN_PLAN" \
  && ok "both resources are in the push-triggered MAIN plan's -target= allowlist (an untargeted resource is never applied)" \
  || no "one or both -target= lines are missing — the alert would never exist in Better Stack"

# ── single source: one definition, one consumer, one pair (a second pair cannot return under any
# `inngest_cutover_flip_silent*` label) ────
# Locals are module-global: a definition in ANY infra *.tf is in force, so the SQL local must be defined exactly once,
# in the alerts file, and nowhere else.
DEF_P_RE='(^|[^A-Za-z0-9_.])inngest_cutover_flip_silent_sql[[:space:]]*=([^=]|$)'
DEF_P_TF="$(grep -cE "$DEF_P_RE" <<< "$TF_CODE")"
DEF_P_ELSE="$(grep -cE "$DEF_P_RE" <<< "$OTHER_TF_CODE")"
if [ "$DEF_P_TF" -eq 1 ] && [ "$DEF_P_ELSE" -eq 0 ]; then
  ok "inngest_cutover_flip_silent_sql is defined exactly once, in the alerts file, and in no other infra *.tf"
else
  no "the flip SQL local is defined other than exactly once (alerts file ${DEF_P_TF}, want 1; other infra *.tf ${DEF_P_ELSE}, want 0) — the definition in force may not be the one this guard reads"
fi
P_CONS="$(grep -oE 'local\.inngest_cutover_flip_silent_sql([^A-Za-z0-9_]|$)' <<< "$TF_CODE" | wc -l)"
[ "$P_CONS" -eq 1 ] \
  && ok "the production local has exactly 1 consumer (its exploration)" \
  || no "the SQL local's consumer count drifted (got ${P_CONS}, want 1) — the exploration reads another local or a decoy consumer exists"
if [ "$(grep -oF '"soleur-inngest-cutover-flip-silent-prd"' <<< "$TF_CODE" | wc -l)" -eq 2 ]; then
  ok "the production name literal appears exactly twice (exploration + alert)"
else
  no "the production name literal does not appear exactly twice — a decoy pair carries the name"
fi
if [ "$(grep -cE '^[[:space:]]*exploration_id[[:space:]]*=[[:space:]]*logtail_exploration\.inngest_cutover_flip_silent\.id[[:space:]]*$' <<< "$TF_CODE")" -eq 1 ]; then
  ok "the flip exploration is watched by exactly one alert"
else
  no "the flip exploration is watched by a number of alerts other than one"
fi
# Counted over the CODE view of the alerts file plus the other infra *.tf (OTHER_TF_CODE, one grep, no per-file walk):
# a header Terraform never sees (commented out) does not count; one behind a same-line `/* */` does (not line-anchored).
HDR_RE='resource "logtail_exploration(_alert)?" "inngest_cutover_flip_silent[A-Za-z0-9_-]*"'
HDR_N=$(( $(grep -oE "$HDR_RE" <<< "$TF_CODE" | wc -l) + $(grep -oE "$HDR_RE" <<< "$OTHER_TF_CODE" | wc -l) ))
[ "$HDR_N" -eq 2 ] \
  && ok "exactly 2 inngest_cutover_flip_silent* resource headers in the effective text of every infra *.tf (1 alert, 1 exploration)" \
  || no "the inngest_cutover_flip_silent* resource header count is ${HDR_N}, want 2 (1 alert + 1 exploration)"

# ── two-view agreement (#12726 review round 2; the CONTRACT in the header) ─────────────────────────
# Every way the lexer can disagree with Terraform needs the line Terraform reads AND the decoy the guard reads
# to both exist as text. So each pinned fact must hold in the RAW file as well as in the effective view, with
# exactly one raw line: whichever of the two lines the lexer shows, the raw count sees both and reds.
RAW_P_N="$(grep -cE '^[[:space:]]*inngest_cutover_flip_silent_sql[[:space:]]*=' "$TF")"
[ "$RAW_P_N" -eq 1 ] \
  && ok "the raw alerts file holds exactly one production SQL local line" \
  || no "the raw alerts file does not hold exactly one production SQL local line (got ${RAW_P_N}) — a copy Terraform never evaluates can stand in for the real one"
RAW_HDR_N="$(grep -cE '^resource "logtail_exploration(_alert)?" "inngest_cutover_flip_silent[A-Za-z0-9_-]*" \{' "$TF")"
[ "$RAW_HDR_N" -eq 2 ] \
  && ok "the raw alerts file holds exactly 2 column-0 flip resource headers (as the effective count does)" \
  || no "the raw alerts file does not hold exactly 2 column-0 flip resource headers (got ${RAW_HDR_N}) — a copy Terraform never evaluates can stand in for a real block"
# The raw and the effective block must span the SAME lines (both views keep the line count, and both start at
# the one column-0 header the row above admits). The raw block ends at its first column-0 `}` and the effective
# one at brace depth 0 (block_of), so a column-0 `}` before the real closer, in a `/* */` comment, a heredoc body
# or real code, ends the raw block early; without this row every line below it would be graded by one view alone.
SPAN_BAD=""
for _b in ALERT EXPL; do
  _r="${_b}_RAW"
  { [ -n "${!_b}" ] && [ "$(wc -l <<< "${!_b}")" -eq "$(wc -l <<< "${!_r}")" ]; } || SPAN_BAD+=" ${_b}"
done
[ -z "$SPAN_BAD" ] \
  && ok "the raw and the effective text of each of the two flip blocks span the same lines" \
  || no "the raw and the effective text of a flip block span different lines (${SPAN_BAD# }) — a column-0 } before the real closer (in a comment, a heredoc or real code) cuts the raw block short, so the lines below it escape the raw rows"
# pin_bad TEXT KEY ERE [KEY ERE ...] -> the keys that are not EXACTLY ONE `KEY =` line (any indent) whose
# value matches ERE, an optional trailing `#` / `//` comment allowed (the lib's B4_TAIL, as line_in / top_in / blk_in).
# Pure bash, one mapfile, no fork per key.
pin_bad() {
  local -a L; local k re r n line val bad=""
  mapfile -t L <<< "$1"; shift
  while [ $# -ge 2 ]; do
    k="$1"; re="$2"; shift 2; n=0; val=""
    r="^[[:space:]]*${k}[[:space:]]*="
    for line in "${L[@]}"; do [[ $line =~ $r ]] && { n=$((n + 1)); val="$line"; }; done
    r="^[[:space:]]*${k}[[:space:]]*=[[:space:]]*${re}${B4_TAIL}"
    if [ "$n" -ne 1 ]; then bad+=" ${k}(${n} lines)"; elif ! [[ $val =~ $r ]]; then bad+=" ${k}(not the pin)"; fi
  done
  printf '%s' "${bad# }"
}
# pin_row LABEL RAW EFFECTIVE KEY ERE ... -> one row per block over both views.
pin_row() {
  local label="$1" raw="$2" eff="$3" br be; shift 3
  br="$(pin_bad "$raw" "$@")"; be="$(pin_bad "$eff" "$@")"
  if [ -n "$raw" ] && [ -n "$eff" ] && [ -z "$br" ] && [ -z "$be" ]; then
    ok "the ${label} block: each of its $(($# / 2)) pinned keys is exactly one line equal to its pin in both the raw and the effective text"
  else
    no "the ${label} block: a pinned key is not exactly one line equal to its pin in the raw or the effective text (raw: ${br:-ok}; effective: ${be:-ok}) — the guard may be reading a line Terraform never evaluates"
  fi
}
ALERT_PINS=(alert_type '"threshold"' operator '"higher_than"' value '0' check_period '300' query_period '900'
  confirmation_period '0' recovery_period '900' on_missing_data '"treat_as_zero"' paused 'false' email 'true'
  push 'false' call 'false' sms 'false' critical_alert 'false'
  policy_id 'var\.betterstack_paid_tier \? tonumber\(betteruptime_policy\.uptime\[0\]\.id\) : null'
  team_name 'var\.betterstack_paid_tier \? null : "Your team"'
  runbook 'local\.inngest_cutover_flip_silent_runbook_url')
pin_row "production alert" "$ALERT_RAW" "$ALERT" "${ALERT_PINS[@]}" \
  exploration_id 'logtail_exploration\.inngest_cutover_flip_silent\.id' \
  name '"soleur-inngest-cutover-flip-silent-prd"'
pin_row "production exploration" "$EXPL_RAW" "$EXPL" \
  team_name '"Your team"' chart_type '"line_chart"' variable_type '"source"' \
  sql_query 'replace\(trimspace\(local\.inngest_cutover_flip_silent_sql\), "/\\\\s\+/", " "\)' \
  values '\[local\.vector_prd_source_id\]'
# CLOSED KEY SET (PR 13218 review). The pin rows grade the keys they name; these two rows grade that there is no OTHER
# key. blk_keys: stdin one block -> every code line as `path.key`, `map:path` (a `key = {` line) or `block:path` (a
# `label {` line), sorted, duplicates kept. A blank line or a whole-line `#` / `//` comment prints nothing. Any other
# line (a one-line nested block, a quoted key, a continuation, a heredoc body, text after the last closer) prints `?`,
# so the row fails closed. A heredoc or a multi-line value is outside the set by design: no flip block holds one. A
# trailing comment on a header or closer line is one such line: it reds with "a key no pin row names" and fails closed.
blk_keys() {
  awk '
    function path(k,   i, q) { q = ""; for (i = 1; i <= d; i++) q = q st[i] "."; return q k }
    NR == 1 && /^resource "[a-z0-9_]+" "[a-z0-9_]+" \{$/ { open = 1; next }
    /^[[:space:]]*$/ || /^[[:space:]]*(#|\/\/)/ { next }
    !open { print "?"; next }
    /^[[:space:]]*\}[[:space:]]*$/ { if (d > 0) d--; else open = 0; next }
    { k = $0; sub(/^[[:space:]]+/, "", k) }
    k ~ /^[A-Za-z_][A-Za-z0-9_-]*[[:space:]]*=[[:space:]]*\{$/ { sub(/[[:space:]]*=.*$/, "", k); print "map:" path(k); st[++d] = k; next }
    k ~ /^[A-Za-z_][A-Za-z0-9_-]*[[:space:]]*=[^=]/ { sub(/[[:space:]]*=.*$/, "", k); print path(k); next }
    k ~ /^[A-Za-z_][A-Za-z0-9_-]*[[:space:]]*\{$/ { sub(/[[:space:]]*\{$/, "", k); print "block:" path(k); st[++d] = k; next }
    { print "?" }
    END { if (open || d > 0) print "?" }' | LC_ALL=C sort
}
# keys_diff WANT GOT -> `+key` (extra) and `-key` (missing), both sorted lists; empty when they are equal.
keys_diff() {
  [ "$1" = "$2" ] && return 0
  local x="" l
  while IFS= read -r l; do [ -n "$l" ] && x+=" +$l"; done <<< "$(LC_ALL=C comm -13 <(printf '%s\n' "$1") <(printf '%s\n' "$2"))"
  while IFS= read -r l; do [ -n "$l" ] && x+=" -$l"; done <<< "$(LC_ALL=C comm -23 <(printf '%s\n' "$1") <(printf '%s\n' "$2"))"
  printf '%s' "${x# }"
}
# keys_row LABEL RAW EFFECTIVE WANT-KEY ... -> one row per block over both views.
keys_row() {
  local label="$1" raw="$2" eff="$3" want dr de; shift 3
  want="$(printf '%s\n' "$@" | LC_ALL=C sort)"
  dr="$(keys_diff "$want" "$(blk_keys <<< "$raw")")"; de="$(keys_diff "$want" "$(blk_keys <<< "$eff")")"
  if [ -n "$raw" ] && [ -n "$eff" ] && [ $# -gt 0 ] && [ -z "$dr" ] && [ -z "$de" ]; then
    ok "the ${label} block holds exactly its $# known keys and block headers in both the raw and the effective text"
  else
    no "the ${label} block: its key set is not the closed set (raw: ${dr:-ok}; effective: ${de:-ok}) — a key no pin row names can narrow, move or re-route what the block does"
  fi
}
keys_row "production alert" "$ALERT_RAW" "$ALERT" \
  exploration_id name alert_type operator value check_period query_period confirmation_period recovery_period \
  on_missing_data paused email push call sms critical_alert incident_cause \
  map:metadata metadata.runbook \
  block:escalation_target escalation_target.policy_id escalation_target.team_name
keys_row "production exploration" "$EXPL_RAW" "$EXPL" \
  name team_name block:chart chart.chart_type \
  block:query query.query_type query.source_variable query.sql_query \
  block:variable variable.name variable.variable_type variable.values
# No template sequence in the raw flip text but the one runbook-URL interpolation (in incident_cause):
# the lexer does not track `${ }` depth (#12917), so a quote or a comment opener inside one can desync it from
# Terraform.
RAW_FLIP="$ALERT_RAW"$'\n'"$EXPL_RAW"$'\n'"$SQL_RAW"
RB_INTERP='${local.inngest_cutover_flip_silent_runbook_url}'
RB_INTERP_N="$(cnt "$RB_INTERP" "$RAW_FLIP")"
_tmpl_rest="${RAW_FLIP//"$RB_INTERP"/}"
if [ -n "$SQL_RAW" ] && [ "$RB_INTERP_N" -eq 1 ] && ! has '${' "$_tmpl_rest" && ! has '%{' "$_tmpl_rest"; then
  ok "the raw text of the two flip blocks and the SQL local carries no \${ or %{ but the one runbook-URL interpolation"
else
  no "the raw flip text (two blocks + the SQL local) does not carry the one runbook-URL interpolation and no other template sequence (\${ or %{; runbook interpolations ${RB_INTERP_N}, want 1) — an interpolation can hide a string or a comment from the lexer"
fi

# This guard only runs in CI if infra-validation.yml runs it, and re-runs on a runbook edit.
IV_PR="$(awk '/^  pull_request:$/{p=1;next} p&&/^  [a-z_]+:/{exit} p{print}' "$IV")"
if [ "$(grep -cxF '      - "knowledge-base/engineering/operations/runbooks/inngest-server.md"' <<< "$IV_PR")" -eq 1 ]; then
  ok "infra-validation.yml's pull_request paths list the runbook"
else
  no "infra-validation.yml's pull_request paths no longer list the inngest-server.md runbook — a docs-only edit would not re-run this guard"
fi

# This suite is registered (a suite that never runs guards nothing): an uncommented step, once.
REG_RUN='        run: bash apps/web-platform/test/infra/inngest-cutover-flip-silent-alert.test.sh'
if [ "$(cnt "$REG_RUN"$'\n' "$(cat "$IV")"$'\n')" -eq 1 ]; then
  ok "this suite is registered in infra-validation.yml (exactly one uncommented run step)"
else
  no "infra-validation.yml does not run inngest-cutover-flip-silent-alert.test.sh exactly once"
fi

# A CI-dead guard must not pass. The step: no continue-on-error, no `if:`, and ONLY the keys name + run (a `shell:`,
# `env:`, `working-directory:` ... on it can neuter or redirect the run without being `if`/`continue-on-error`). The
# HOSTING JOB is derived from the step's position (the last job header above the registered run line, a header with a
# trailing comment or a quoted id included), never named here, and is read WHOLE (header, steps, anything after them:
# YAML key order is free): its `if:` must be exactly one line and the one known literal, `continue-on-error` must appear
# nowhere in it (a post-steps copy counts — job keys may sit anywhere in the block), its `needs`/`runs-on` must be the
# known literals, and its own keys are the known set (no `defaults`, `env`, `container`, `strategy`, `services` ...).
# The workflow itself must carry no top-level `defaults:` and no seam env axis in executable text: fragments, not
# literals (#11899) — a runtime-composed name ("MUT_""SKIP", a *_GUARD_* prefix built from quoted pieces) or a
# shell-injection env (BASH_ENV/SHELLOPTS/BASHOPTS) reaches the step with no literal ever present. The only DYNAMIC
# channel — a $GITHUB_ENV/$GITHUB_PATH write or a job-local defaults: inside the hosting job — is banned inside the
# derived JOB_BLOCK (an empty slice reds the composite below, so the ban cannot pass vacuously). Comments are ignored.
# hdr LINE -> the job id when LINE is a `jobs:`-level key header (`  id:`, `  "id":`, `  id: # note`), else "".
AWK_HDR='function hdr(l,   n) { if (l ~ /^  [\047"]?[A-Za-z0-9_-]+[\047"]?:[ \t]*(#.*)?$/) { n = l; sub(/^  [\047"]?/, "", n); sub(/[\047"]?:.*$/, "", n); return n } return "" }'
STEP_BLOCK="$(awk -v r="$REG_RUN" "$AWK_HDR"'
  function flush() { if (blk != "" && index(blk, r "\n") > 0) printf "%s", blk; blk = "" }
  /^      - / || hdr($0) != "" { flush() }
  { if ($0 !~ /^[[:space:]]*#/) blk = blk $0 "\n" }
  END { flush() }' "$IV")"
HOST_JOB="$(awk -v r="$REG_RUN" "$AWK_HDR"'{ h = hdr($0); if (h != "") j = h } $0 == r { print j; exit }' "$IV")"
JOB_BLOCK=""
[ -n "$HOST_JOB" ] && JOB_BLOCK="$(awk -v j="$HOST_JOB" "$AWK_HDR"'{ h = hdr($0) } h != "" && h == j { f = 1; print; next } f && h != "" { exit } f && !/^[[:space:]]*#/ { print }' "$IV")"
JOB_IF="$(awk '/^    if:/ { print }' <<<"$JOB_BLOCK")"
JOB_IF_N="$(awk '/^    if:/ { n++ } END { print n + 0 }' <<<"$JOB_BLOCK")"
JOB_COE_N="$(awk '/^    continue-on-error:/ { n++ } END { print n + 0 }' <<<"$JOB_BLOCK")"
JOB_NEEDS="$(awk '/^    needs:/ { print }' <<<"$JOB_BLOCK")"
JOB_RUNS_ON="$(awk '/^    runs-on:/ { print }' <<<"$JOB_BLOCK")"
# Key allowlists: the step is `- name:` + `run:`; the job is the known set. Anything else (or an unrecognised line shape) is listed.
STEP_BAD="$(awk -v allow=" name run " 'NF == 0 { next } { k = "?" }
  /^      - [A-Za-z_-]+:/ { k = $0; sub(/^      - /, "", k); sub(/:.*/, "", k) }
  /^        [A-Za-z_-]+:/ { k = $0; sub(/^        /, "", k); sub(/:.*/, "", k) }
  index(allow, " " k " ") == 0 { print k }' <<<"$STEP_BLOCK")"
JOB_BAD="$(awk -v allow=" name needs if runs-on permissions timeout-minutes steps " '/^    [A-Za-z_-]+:/ { k = $0; sub(/^    /, "", k); sub(/:.*/, "", k); if (index(allow, " " k " ") == 0) print k }' <<<"$JOB_BLOCK")"
IV_CODE="$(awk '!/^[[:space:]]*#/' "$IV")"
WF_BAD=""
[[ $'\n'"$IV_CODE" == *$'\ndefaults:'* ]] && WF_BAD="$WF_BAD top-level-defaults"
_seam_frag=""
for _frag in 'MUT_' '_SKIP' 'GUARD' 'BASH_ENV' 'SHELLOPTS' 'BASHOPTS'; do
  has "$_frag" "$IV_CODE" && _seam_frag="$_seam_frag ${_frag}-fragment"
done
[ -n "$_seam_frag" ] && WF_BAD="$WF_BAD suite-seam-in-workflow:$_seam_frag"
if [ -z "$JOB_BLOCK" ]; then
  WF_BAD="$WF_BAD job-slice-empty"
else
  _job_seam=""
  has 'GITHUB_ENV' "$JOB_BLOCK" && _job_seam="$_job_seam GITHUB_ENV"
  has 'GITHUB_PATH' "$JOB_BLOCK" && _job_seam="$_job_seam GITHUB_PATH"
  has 'defaults:' "$JOB_BLOCK" && _job_seam="$_job_seam defaults:"
  [ -n "$_job_seam" ] && WF_BAD="$WF_BAD job-scope-env-write:$_job_seam"
fi
if [ -n "$STEP_BLOCK" ] && [[ "$STEP_BLOCK" != *continue-on-error* ]] && ! [[ "$STEP_BLOCK" =~ $'\n'[[:space:]]+if: ]] && ! [[ "$STEP_BLOCK" =~ ^[[:space:]]*-[[:space:]]+if: ]] \
   && [ -z "$STEP_BAD" ] && [ -n "$HOST_JOB" ] && [ -n "$JOB_BLOCK" ] && [[ "$JOB_BLOCK" != *continue-on-error* ]] && [ "$JOB_COE_N" -eq 0 ] && [ -z "$JOB_BAD" ] && [ -z "$WF_BAD" ] \
   && [ "$JOB_IF_N" -eq 1 ] && [ "$JOB_IF" = "    if: needs.detect-changes.outputs.pr_duplicate != 'true'" ] \
   && [ "$JOB_NEEDS" = "    needs: detect-changes" ] && [ "$JOB_RUNS_ON" = "    runs-on: ubuntu-24.04" ]; then
  ok "the registered step has only name+run keys (no if:/continue-on-error:/env:/shell:/...), its hosting job '$HOST_JOB' (derived from the run line's position, never hardcoded) has exactly the one known if:, the known needs/runs-on literals, the known key set and no continue-on-error anywhere in the block, and no seam fragment, top-level or job-local defaults:, or GITHUB_ENV/GITHUB_PATH channel reaches it: the guard cannot be skipped, non-blocking, redirected or env-muted"
else
  no "infra-validation.yml: the registered step or its hosting job '$HOST_JOB' is conditional, non-blocking, redirected or extra-keyed (step keys beyond name/run: '${STEP_BAD//$'\n'/ }'; job keys beyond name/needs/if/runs-on/permissions/timeout-minutes/steps: '${JOB_BAD//$'\n'/ }'; workflow flags:${WF_BAD:- none}; '^    if:' count=$JOB_IF_N want 1 literal; '^    continue-on-error:' count=$JOB_COE_N want 0 over the whole block; needs='${JOB_NEEDS:-<none>}'; runs-on='${JOB_RUNS_ON:-<none>}'), or the step/job could not be located"
fi

echo ""
echo "=== inngest-cutover-flip-silent-alert guard: $pass passed, $fail failed ==="
if [ "$fail" -gt 0 ]; then
  printf 'FAILED: %s\n' "${FAILED[@]}" >&2
  exit 1
fi
# PRESENCE FLOOR, then EXACT. The floor keeps its -lt and its literal directly above the `if`
# (scripts/guard-vacuity-floor.test.sh slices that pair and runs it with every helper neutered); the exact check beside
# it makes a row added without its count red too. Both report by printf and exit 2: the battery grades an inner rc 1 as
# a CAUGHT mutation.
_ran=$((pass + fail))
PRESENCE_ROWS=58
if [ "$_ran" -lt "$PRESENCE_ROWS" ]; then
  printf '[FATAL] presence assertion floor: %s ran, floor %s\n' "$_ran" "$PRESENCE_ROWS" >&2
  exit 2
fi
if [ "$_ran" -ne "$PRESENCE_ROWS" ]; then
  printf '[FATAL] presence rows: %s ran, %s expected — a row was added without updating PRESENCE_ROWS\n' "$_ran" "$PRESENCE_ROWS" >&2
  exit 2
fi

# ── Mutation rows: each must make a row above RED ─────────────────────────────────────────────
# OUTER RUN ONLY. Each row copies ONE source file into $MUT_DIR, mutates the copy, and re-runs this
# guard with MUT_SKIP=1 and the matching FLIPSILENT_GUARD_* override pointing at the copy.
SELF="$DIR/$(basename "${BASH_SOURCE[0]}")"
MUT_ROWS_EXPECTED=111
SELFTEST_ROWS=1
if [ -z "${MUT_SKIP:-}" ]; then
  MUT_DIR="$(mktemp -d -t flipsilentalert.XXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 2; }
  trap 'rm -rf "$MUT_DIR"' EXIT
  assert_fixture_dir "$MUT_DIR"

  # INSTRUMENT CONTROL — the inner run against the PRISTINE tree must exit 0, or every row below
  # would grade a broken invocation as "mutation RED".
  ctl_rc=0; MUT_SKIP=1 bash "$SELF" >"$MUT_DIR/control.log" 2>&1 || ctl_rc=$?
  if [ "$ctl_rc" -ne 0 ]; then
    printf '[FATAL] instrument control: the inner run exited %s on the PRISTINE tree — the battery cannot be trusted:\n' "$ctl_rc" >&2
    sed 's/^/    /' "$MUT_DIR/control.log" >&2; exit 2
  fi

  # land <copy> <python-program-on-s>: apply one mutation to a COPY. Exit 0 only when the program ran AND changed the
  # file; an anchor that matches nothing (an assert, a .index miss) or a no-op program exits non-zero.
  land() {
    MUT_PROG="$2" python3 - "$1" <<'PY'
import os, re, sys
p = sys.argv[1]
orig = open(p, encoding="utf-8").read()
s = orig
def sql_replace(s, old, new):
    # The first occurrence AFTER the predicate local's opening line: other alerts in this file carry
    # identical conjuncts earlier on.
    i = s.index("  inngest_cutover_flip_silent_sql = <<-SQL")
    j = s.index(old, i)
    return s[:j] + new + s[j + len(old):]
def blk(s, rtype, label):
    # The [start, end) span of ONE resource block, from its exact header to its own closing brace: a mutation
    # anchored here cannot land on one of the other alerts in the file.
    i = s.index('resource "%s" "%s" {\n' % (rtype, label))
    return i, s.index("\n}\n", i) + 3
def blk_set(s, rtype, label, attr, new_line):
    i, j = blk(s, rtype, label)
    b, n = re.subn(r"(?m)^  %s[ \t]*=.*$" % re.escape(attr), lambda m: new_line, s[i:j], count=1)
    assert n == 1, "attribute %s not found in %s.%s" % (attr, rtype, label)
    return s[:i] + b + s[j:]
def blk_after(s, rtype, label, attr, extra):
    # Insert EXTRA (whole lines) after the block's top-level ATTR line.
    i, j = blk(s, rtype, label)
    m = re.search(r"(?m)^  %s[ \t]*=.*\n" % re.escape(attr), s[i:j])
    assert m, "attribute %s not found in %s.%s" % (attr, rtype, label)
    k = i + m.end()
    return s[:k] + extra + s[k:]
def blk_sub(s, rtype, label, old, new):
    # Replace OLD, which must occur exactly once inside ONE resource block, with NEW.
    i, j = blk(s, rtype, label)
    assert s[i:j].count(old) == 1, "%r not exactly once in %s.%s" % (old, rtype, label)
    return s[:i] + s[i:j].replace(old, new) + s[j:]
# The flip alert labels the shadow rows walk. A ONE-tuple: without the comma the loop would iterate characters.
FLIP_ALERTS = ("inngest_cutover_flip_silent",)
def sql_span(s):
    # The [start, end) span of the production predicate local, from its opening line through its closer line.
    i = s.index("  inngest_cutover_flip_silent_sql = <<-SQL\n")
    return i, s.index("\n  SQL\n", i) + len("\n  SQL\n")
# The runbook line of the flip alert's metadata map plus the map's closer (rows R16, R17, R23 and R26 anchor on it).
RBL = "    runbook = local.inngest_cutover_flip_silent_runbook_url\n  }\n"
# The closing lines of the flip alert: the escalation_target's team_name, its closer and the resource closer.
ESC_END = "    team_name = var.betterstack_paid_tier ? null : \"Your team\"\n  }\n}\n"
exec(os.environ["MUT_PROG"])
assert s != orig, "mutation produced no change"
open(p, 'w', encoding="utf-8").write(s)
PY
  }

  # mutate <want: RED|PASS> <label> <TF|WF|IV|EM|RB|LQ|BS|INFRATF> <expected [FAIL] substring, "" for PASS>
  #        <python-program-on-s>
  mutate() {
    local want="$1" label="$2" which="$3" expect="$4" prog="$5" src copy ov var rc=0
    local ilog="$MUT_DIR/inner.log"
    case "$which" in
      TF) src="$TF"; copy="$MUT_DIR/betterstack-logs-alerts.tf" ;;
      WF) src="$WF"; copy="$MUT_DIR/apply-web-platform-infra.yml" ;;
      IV) src="$IV"; copy="$MUT_DIR/infra-validation.yml" ;;
      EM) src="$EM"; copy="$MUT_DIR/inngest-cutover-flip.sh" ;;
      RB) src="$RB"; copy="$MUT_DIR/inngest-server.md" ;;
      LQ) src="$LQ"; copy="$MUT_DIR/betterstack-log-query.md" ;;
      BS) src="$BS"; copy="$MUT_DIR/inngest-bootstrap.sh" ;;
      # INFRATF: a fresh scratch tree holding ONE planted (initially empty) *.tf; the override is the tree (the
      # definition and header counts read *.tf only).
      INFRATF) rm -rf "$MUT_DIR/infra"; mkdir -p "$MUT_DIR/infra" || { printf '[FATAL] mutate: mkdir failed\n' >&2; exit 2; }
             src=/dev/null; copy="$MUT_DIR/infra/planted.tf" ;;
      *) printf '[FATAL] mutate: unknown target %s\n' "$which" >&2; exit 2 ;;
    esac
    ov="$copy"; var="$which"
    [ "$which" = INFRATF ] && { ov="$MUT_DIR/infra"; var=INFRA; }
    cp "$src" "$copy" || { printf '[FATAL] mutate: cp %s failed\n' "$src" >&2; exit 2; }
    land "$copy" "$prog" || { no "mutation '$label' did not land (anchor drifted)"; MUT_ROWS_RUN=$((MUT_ROWS_RUN + 1)); return 0; }
    env "FLIPSILENT_GUARD_${var}=$ov" MUT_SKIP=1 bash "$SELF" >"$ilog" 2>&1 || rc=$?
    case "$want:$rc" in
      RED:1)
        if grep -qF -- "[FAIL] $expect" "$ilog"; then
          ok "mutation RED: $label"
        else
          no "mutation RED for the WRONG reason (no '[FAIL] $expect' line): $label"
        fi ;;
      RED:0)  no "mutation SURVIVED: $label — the rows above pin nothing" ;;
      PASS:0) ok "must-PASS edit stays green: $label" ;;
      PASS:*) no "must-PASS edit went red (inner rc=$rc): $label — the guard over-fits" ;;
      *)      no "mutation UNRESOLVED (inner rc=$rc, not an assertion): $label — instrument, not evidence" ;;
    esac
    MUT_ROWS_RUN=$((MUT_ROWS_RUN + 1))
  }

  # INSTRUMENT SELF-TEST (a presence row, not a battery row): the landing step must REFUSE a program that matches
  # nothing, a program that changes nothing and a block attribute that does not exist, and accept a real edit.
  # Without it, a battery row whose anchor drifted could be graded on an unmutated copy.
  cp "$TF" "$MUT_DIR/selftest.tf" || { printf '[FATAL] self-test: cp failed\n' >&2; exit 2; }
  st_miss=0; land "$MUT_DIR/selftest.tf" 'old = "NO-SUCH-ANCHOR-12726"
assert s.count(old) == 1' 2>/dev/null || st_miss=$?
  st_noop=0; land "$MUT_DIR/selftest.tf" 'pass' 2>/dev/null || st_noop=$?
  st_blk=0; land "$MUT_DIR/selftest.tf" 's = blk_set(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "no_such_attribute_12726", "x")' 2>/dev/null || st_blk=$?
  st_hit=0; land "$MUT_DIR/selftest.tf" 's = s + "\n"' || st_hit=$?
  if [ "$st_miss" -ne 0 ] && [ "$st_noop" -ne 0 ] && [ "$st_blk" -ne 0 ] && [ "$st_hit" -eq 0 ]; then
    ok "instrument self-test: the landing step refuses a non-matching anchor (rc $st_miss), a no-op program (rc $st_noop) and a missing block attribute (rc $st_blk), and lands a real edit"
  else
    no "instrument self-test: the landing step graded a non-landing mutation as landed (miss rc $st_miss, no-op rc $st_noop, missing-attribute rc $st_blk, want all non-zero; real edit rc $st_hit, want 0)"
  fi
  MUT_ROWS_RUN=0

  # CONTROL FOR mutate(), the verdict owner of every battery row. It is driven with five wrong inputs and must call no()
  # for each, with that arm's own text, and never ok(): a RED row whose edit changes nothing the guard reads, a RED row
  # whose edit reds another row than the one it names, a must-PASS row whose edit reds, a row whose anchor is gone (the
  # edit does not land), and a row whose inner run stops on a [FATAL] (rc 2: an emptied alerts file). Reported by printf
  # and exit, not by ok()/no(), so a mutate() that always passes still stops the suite. The counters are restored: these
  # are not battery rows.
  _cp=$pass; _cf=$fail; _cl=("${FAILED[@]+"${FAILED[@]}"}")
  {
    mutate RED "CTL-SURVIVOR" TF "no such row" 's = s + "\n# control: a comment the guard does not read\n"'
    mutate RED "CTL-WRONG-REASON" TF "the production alert's value is not 0" \
      's = blk_set(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "operator", "  operator            = \"lower_than\"")'
    mutate PASS "CTL-MUST-PASS-RED" TF "" \
      's = blk_set(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "value", "  value               = 1")'
    mutate RED "CTL-DID-NOT-LAND" TF "no such row" 'old = "NO-SUCH-ANCHOR-13218"
assert s.count(old) == 1
s = s.replace(old, "x")'
    mutate RED "CTL-UNRESOLVED" TF "no such row" 's = ""'
  } >"$MUT_DIR/ctl.log" 2>&1
  if [ "$pass" -ne "$_cp" ] || [ "$fail" -ne $((_cf + 5)) ] || [ "$MUT_ROWS_RUN" -ne 5 ] || [ "${#FAILED[@]}" -ne $((${#_cl[@]} + 5)) ] \
     || ! grep -qF '[FAIL] mutation SURVIVED: CTL-SURVIVOR' "$MUT_DIR/ctl.log" \
     || ! grep -qF "[FAIL] mutation RED for the WRONG reason (no '[FAIL] the production alert's value is not 0' line): CTL-WRONG-REASON" "$MUT_DIR/ctl.log" \
     || ! grep -qF '[FAIL] must-PASS edit went red (inner rc=1): CTL-MUST-PASS-RED' "$MUT_DIR/ctl.log" \
     || ! grep -qF "[FAIL] mutation 'CTL-DID-NOT-LAND' did not land (anchor drifted)" "$MUT_DIR/ctl.log" \
     || ! grep -qF '[FAIL] mutation UNRESOLVED (inner rc=2, not an assertion): CTL-UNRESOLVED' "$MUT_DIR/ctl.log"; then
    printf '[FATAL] mutate() control: want five no() verdicts (survivor, wrong reason, must-PASS red, not landed, unresolved) and no ok(); got ok +%s, no +%s, rows %s:\n' \
      $((pass - _cp)) $((fail - _cf)) "$MUT_ROWS_RUN" >&2
    sed 's/^/    /' "$MUT_DIR/ctl.log" >&2; exit 2
  fi
  pass=$_cp; fail=$_cf; FAILED=("${_cl[@]+"${_cl[@]}"}"); MUT_ROWS_RUN=0

  # A1 — the object-typed discriminator is dropped: the failing unit's own doppler lines keep it green.
  mutate RED "A1 the JSONType object discriminator is dropped (a string doppler error line would count as liveness)" TF \
    "the JSONType(raw,'message') = 'Object' discriminator is missing" \
    's = sql_replace(s, "\n      AND JSONType(raw, \x27message\x27) = \x27Object\x27", "")'
  # A2 — the host pin is dropped: a web or dev host emitting the tag could satisfy the alert.
  mutate RED "A2 the host_name pin is dropped (another host's rows could satisfy the alert)" TF \
    "the host_name = 'soleur-inngest-prd' conjunct is missing" \
    's = sql_replace(s, "\n      AND JSONExtractString(raw, \x27host_name\x27) = \x27soleur-inngest-prd\x27", "")'
  # A3 — a -target= line is dropped from the apply allowlist.
  mutate RED "A3 the alert is dropped from the apply allowlist" WF \
    "one or both -target= lines are missing" \
    'old = "              -target=logtail_exploration_alert.inngest_cutover_flip_silent \\\n"
assert s.count(old) == 1
s = s.replace(old, "")'
  # A4 — on_missing_data is no longer treat_as_zero: a fully dark window would not read as 0.
  mutate RED "A4 on_missing_data is no longer treat_as_zero" TF \
    "on_missing_data is not treat_as_zero" \
    'import re
m = re.search(r"(resource \"logtail_exploration_alert\" \"inngest_cutover_flip_silent\" \{.*?\n  on_missing_data\s*=\s*)\"treat_as_zero\"", s, re.S)
assert m
s = s[:m.end(1)] + "\"keep_last_value\"" + s[m.end():]'
  # A5 — the guard's OWN dispatch: the run: step goes non-blocking in infra-validation.yml.
  mutate RED "A5 the guard step becomes non-blocking (continue-on-error)" IV \
    "infra-validation.yml: the registered step or its hosting job" \
    'old = "        run: bash apps/web-platform/test/infra/inngest-cutover-flip-silent-alert.test.sh\n"
assert s.count(old) == 1
s = s.replace(old, "        continue-on-error: true\n" + old)'
  # A7 — the emitter is retagged while the .tf is untouched (the alert would silently stop matching).
  mutate RED "A7 the emitter's LOG_TAG is retagged (the .tf tag is read from it)" EM \
    "inngest-cutover-flip.sh no longer defines readonly LOG_TAG" \
    'old = "readonly LOG_TAG=\"inngest-cutover-flip\""
assert s.count(old) == 1
s = s.replace(old, "readonly LOG_TAG=\"inngest-cutover-flop\"")'
  # A8 — the emitter's noop throttle grows past a third of the window (one late row would page).
  mutate RED "A8 the noop throttle default grows to 600 s (the 900 s window no longer holds three intervals)" EM \
    "the query window (900 s) is shorter than three of the emitter" \
    'old = "NOOP_THROTTLE_S=\"${CUTOVER_NOOP_THROTTLE_S:-300}\""
assert s.count(old) == 1
s = s.replace(old, "NOOP_THROTTLE_S=\"${CUTOVER_NOOP_THROTTLE_S:-600}\"")'
  # A9 — the runbook stops naming the alert.
  mutate RED "A9 the runbook no longer names the alert (a record naming the retired canary must not stand in for it)" RB \
    "the runbook no longer names inngest_cutover_flip_silent" \
    'import re
s, n = re.subn(r"\binngest_cutover_flip_silent\b", "inngest_cutover_flip_gone", s)
assert n >= 1
s = s + "\n`logtail_exploration_alert.inngest_cutover_flip_silent_canary` was retired.\n"'
  # A10 — the standing-alarms row disappears from the log-query runbook.
  mutate RED "A10 the standing-alarms row is removed (a record naming the retired canary must not stand in for it)" LQ \
    "the standing-alarms row in betterstack-log-query.md is missing" \
    'import re
s, n = re.subn(r"logtail_exploration_alert\.inngest_cutover_flip_silent\b", "logtail_exploration_alert.inngest_cutover_flip_gone", s)
assert n >= 1
s = s + "\n`logtail_exploration_alert.inngest_cutover_flip_silent_canary` was retired.\n"'
  # A11 — the incident text stops warning that the alert fires during a replace.
  mutate RED "A11 the incident text no longer says the alert is expected during a replace" TF \
    "the incident text no longer says the alert fires during an owner-authorized replace" \
    'old = "EXPECTED during an owner-authorized inngest-host-replace"
assert s.count(old) == 1
s = s.replace(old, "possible during a host change")'
  # A12 — the host literal in the bootstrap changes while the .tf pin is untouched.
  mutate RED "A12 the inngest host literal in inngest-bootstrap.sh changes (the .tf pin is read against it)" BS \
    "the alert's host_name pin does not match the inngest host literal" \
    'old = "sed -i \x27s|@@HOST_NAME@@|soleur-inngest-prd|g\x27"
assert s.count(old) == 1
s = s.replace(old, "sed -i \x27s|@@HOST_NAME@@|soleur-inngest-prod|g\x27")'
  # A13 - the alert is re-paused: the armed declaration this guard pins is lost silently.
  mutate RED "A13 paused flips back to true (the #9927 D2-1a re-arm is silently lost)" TF \
    "the alert is not armed" \
    'import re
m = re.search(r"(resource \"logtail_exploration_alert\" \"inngest_cutover_flip_silent\" \{.*?\n  paused\s*=\s*)false", s, re.S)
assert m
s = s[:m.end(1)] + "true" + s[m.end():]'
  # Must-PASS: layout is not part of the contract (the resource flattens the predicate with
  # replace(…, "/\\s+/", " ")).
  mutate PASS "A6 every heredoc line is re-indented far deeper (layout is not part of the contract)" TF \
    "" \
    'import re
i = s.index("  inngest_cutover_flip_silent_sql = <<-SQL")
j = s.index("\n  SQL\n", i)
head, rest = s[i:j].split("\n", 1)
s = s[:i] + head + "\n" + re.sub(r"(?m)^\s+", "                    ", rest) + s[j:]'
  # A14–A19 — workflow seam rows (#11899): composed/injected env names and the job-scope channel.
  mutate RED "A14 a runtime-composed MUT_SKIP name reaches the workflow (no literal present)" IV \
    "infra-validation.yml: the registered step or its hosting job" \
    'old = "        run: bash apps/web-platform/test/infra/inngest-cutover-flip-silent-alert.test.sh\n"
assert s.count(old) == 1
s = s.replace(old, old + "          echo \"MUT_\"\"SKIP=1\" >> \"$GITHUB_ENV\"\n")'
  mutate RED "A15 a GUARD-fragmented env name reaches the workflow's executable text" IV \
    "infra-validation.yml: the registered step or its hosting job" \
    'old = "        run: bash apps/web-platform/test/infra/inngest-cutover-flip-silent-alert.test.sh\n"
assert s.count(old) == 1
s = s.replace(old, old + "        env:\n          FOO_GUARD_X: /dev/null\n")'
  mutate RED "A16 a BASH_ENV shell-injection env reaches the workflow" IV \
    "infra-validation.yml: the registered step or its hosting job" \
    'old = "        run: bash apps/web-platform/test/infra/inngest-cutover-flip-silent-alert.test.sh\n"
assert s.count(old) == 1
s = s.replace(old, old + "        env:\n          BASH_ENV: /tmp/x\n")'
  mutate RED "A17 a GITHUB_ENV write inside the suite's own job (the only dynamic env channel)" IV \
    "infra-validation.yml: the registered step or its hosting job" \
    'old = "        run: bash apps/web-platform/test/infra/inngest-cutover-flip-silent-alert.test.sh\n"
assert s.count(old) == 1
s = s.replace(old, old + "          echo \"FOO=1\" >> \"$GITHUB_ENV\"\n")'
  mutate PASS "A18 the same GITHUB_ENV write lands in the plan: job (another job's writes are out of scope)" IV \
    "" \
    'old = "  plan:\n"
assert s.count(old) == 1
s = s.replace(old, old + "          echo \"FOO=1\" >> \"$GITHUB_ENV\"\n")'
  mutate RED "A19 the suite's run line is removed (the registration count and the job slice both lose it)" IV \
    "infra-validation.yml does not run inngest-cutover-flip-silent-alert.test.sh exactly once" \
    'old = "        run: bash apps/web-platform/test/infra/inngest-cutover-flip-silent-alert.test.sh\n"
assert s.count(old) == 1
s = s.replace(old, "")'
  # A24–A29 — CI-dead shape rows (#11899 clientip-dialect convergence): the step/job key
  # allowlists, the dash-line - if:, post-steps job keys, and a top-level defaults:.
  mutate RED "A24 the registered step gains an env: key (a step key beyond name+run)" IV \
    "infra-validation.yml: the registered step or its hosting job" \
    'old = "        run: bash apps/web-platform/test/infra/inngest-cutover-flip-silent-alert.test.sh\n"
assert s.count(old) == 1
s = s.replace(old, old + "        env:\n          FOO: /dev/null\n")'
  mutate RED "A25 the hosting job gains an env: key (a job key beyond the known set)" IV \
    "infra-validation.yml: the registered step or its hosting job" \
    'old = "  deploy-script-tests-fixed:\n    needs: detect-changes\n    if: needs.detect-changes.outputs.pr_duplicate != \x27true\x27\n    runs-on: ubuntu-24.04\n"
assert s.count(old) == 1
s = s.replace(old, old + "    env:\n      FOO: /dev/null\n")'
  mutate RED "A26 the registered step's dash line becomes - if: (conditional step at the - dash position)" IV \
    "infra-validation.yml: the registered step or its hosting job" \
    'old = "      - name: Run Inngest cutover-flip silence alert drift guard (#11820)\n"
assert s.count(old) == 1
s = s.replace(old, "      - if: false\n        name: Run Inngest cutover-flip silence alert drift guard (#11820)\n")'
  mutate RED "A27 a job-level continue-on-error sits AFTER the job's steps (YAML key order is free)" IV \
    "infra-validation.yml: the registered step or its hosting job" \
    'old = "          fi\n\n  # Aggregator (#8736): the single verdict"
assert s.count(old) == 1
s = s.replace(old, "          fi\n    continue-on-error: true\n\n  # Aggregator (#8736): the single verdict")'
  mutate RED "A28 a second job-level if: sits after the job's steps (the ^    if: count must stay exactly one)" IV \
    "infra-validation.yml: the registered step or its hosting job" \
    'old = "          fi\n\n  # Aggregator (#8736): the single verdict"
assert s.count(old) == 1
s = s.replace(old, "          fi\n    if: false\n\n  # Aggregator (#8736): the single verdict")'
  mutate RED "A29 the workflow gains a top-level defaults: (a run.shell or env default would reach every job)" IV \
    "infra-validation.yml: the registered step or its hosting job" \
    'old = "\nenv:\n  TERRAFORM_VERSION"
assert s.count(old) == 1
s = s.replace(old, "\ndefaults:\n  run:\n    shell: bash\nenv:\n  TERRAFORM_VERSION")'
  # A20–A23 — the bounded MAIN_PLAN slice (#11899): the overshoot shapes and the terminator itself.
  mutate RED "A20 the alert's -target= lines are moved below the plan step's rc= capture" WF \
    "one or both -target= lines are missing" \
    'old = "              -target=logtail_exploration.inngest_cutover_flip_silent \\\n              -target=logtail_exploration_alert.inngest_cutover_flip_silent \\\n"
assert s.count(old) == 1
s = s.replace(old, "")
anchor = "          rc=${PIPESTATUS[0]}\n"
i = s.index(anchor)
s = s[:i] + anchor + old + s[i:]'
  mutate RED "A21 the plan step's rc= capture is deleted (the slice re-overshoots silently)" WF \
    "MAIN_PLAN does not end on the plan step" \
    'i = s.index("            terraform plan -no-color")
old = "          rc=${PIPESTATUS[0]}\n"
j = s.index(old, i)
s = s[:j] + s[j + len(old):]'
  mutate PASS "A22 a second terraform plan block with decoy -target= lines sits after the real step" WF \
    "" \
    'anchor = "          rc=${PIPESTATUS[0]}\n"
i = s.index(anchor)
s = s[:i] + anchor + "            terraform plan -no-color -input=false \\\n              -target=logtail_exploration.decoy_nope \\\n          rc=${PIPESTATUS[0]}\n" + s[i:]'
  mutate RED "A23 the rc= capture is renamed to plan_rc= (the line-start terminator misses)" WF \
    "MAIN_PLAN does not end on the plan step" \
    'i = s.index("            terraform plan -no-color")
old = "          rc=${PIPESTATUS[0]}\n"
j = s.index(old, i)
s = s[:j] + "          plan_rc=${PIPESTATUS[0]}\n" + s[j + len(old):]'
  # ── #12726 matrix (plan Guard Contract rows 1-18; rows 12 and 13 are A1 and A5 above, row 10b's production
  # half is A4; the canary-only rows left with the pair in PR 13218). Every attribute edit is anchored to ITS OWN
  # resource block (blk_set/blk_after), so it cannot land on another alert and SURVIVE for the wrong reason.
  mutate RED "M1 the production operator reverts to lower_than" TF \
    "the production alert's operator is not higher_than" \
    's = blk_set(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "operator", "  operator            = \"lower_than\"")'
  mutate RED "M2 the production value reverts to 1" TF \
    "the production alert's value is not 0" \
    's = blk_set(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "value", "  value               = 1")'
  mutate RED "M3 the value expression reverts to count(*)" TF \
    "the value expression is not the missing-host count" \
    's = sql_replace(s, "greatest(toInt64(1) - toInt64(count(DISTINCT JSONExtractString(raw, \x27host_name\x27))), 0) AS value", "count(*) AS value")'
  mutate RED "M4 a GROUP BY time is appended to the production SQL" TF \
    "the predicate carries a GROUP BY" \
    'old = "\n      AND JSONType(raw, \x27message\x27) = \x27Object\x27\n"
s = sql_replace(s, old, old + "    GROUP BY time\n")'
  mutate RED "M5 the roster literal toInt64(1) becomes toInt64(0) (the value would be 0 forever)" TF \
    "the roster literal is not toInt64(1)" \
    's = sql_replace(s, "greatest(toInt64(1)", "greatest(toInt64(0)")'
  mutate RED "M8c the production exploration's sql_query points at another local" TF \
    "the exploration does not carry local.inngest_cutover_flip_silent_sql as its sql_query" \
    's = blk_sub(s, "logtail_exploration", "inngest_cutover_flip_silent", "local.inngest_cutover_flip_silent_sql", "local.relay_probe_silent_sql")'
  mutate RED "M9b the production alert's recovery_period drifts (900 -> 1800)" TF \
    "the paging windows drifted" \
    's = blk_set(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "recovery_period", "  recovery_period     = 1800")'
  mutate RED "M14 a third inngest_cutover_flip_silent* resource block is added behind a same-line /* */ comment (still counts)" TF \
    "the inngest_cutover_flip_silent* resource header count is 3" \
    's = s + "\n/* superseded */ resource \"logtail_exploration_alert\" \"inngest_cutover_flip_silent_old\" {\n}\n"'
  mutate PASS "M14p a commented-out inngest_cutover_flip_silent* header does not count (Terraform never sees it)" TF \
    "" \
    's = s + "\n# resource \"logtail_exploration_alert\" \"inngest_cutover_flip_silent_old\" {\n"'
  mutate RED "M14a the production alert's name changes (the mirror lookup keys on it)" TF \
    "the exploration/alert name drifted from soleur-inngest-cutover-flip-silent-prd" \
    's = blk_set(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "name", "  name           = \"soleur-inngest-cutover-flip-prd\"")'
  mutate RED "M14b a decoy exploration + alert pair under another label carries the production name" TF \
    "the production name literal does not appear exactly twice" \
    's = s + "\nresource \"logtail_exploration\" \"inngest_flip_decoy\" {\n  name = \"soleur-inngest-cutover-flip-silent-prd\"\n}\n\nresource \"logtail_exploration_alert\" \"inngest_flip_decoy\" {\n  exploration_id = logtail_exploration.inngest_flip_decoy.id\n  name           = \"soleur-inngest-cutover-flip-silent-prd\"\n}\n"'
  mutate PASS "M17 the production SQL is reflowed across different line breaks and indentation" TF \
    "" \
    's = sql_replace(s, "\n      AND JSONType(raw, \x27message\x27) = \x27Object\x27", " AND JSONType(raw, \x27message\x27) = \x27Object\x27")
s = sql_replace(s, "AS time, greatest(", "AS time,\n          greatest(")'
  mutate PASS "M18 a comment line inside the production alert block records the old lower_than shape" TF \
    "" \
    's = blk_after(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "on_missing_data", "  # The old shape was operator = \"lower_than\", value = 1 (#11869, #12726).\n")'
  # ── review round 1 (#12726): what Terraform evaluates is not the raw text. Each row below SURVIVED the raw-text
  # guard (green on the mutated copy); each now reds for the row that reads the effective text.
  mutate RED "R1 a second, one-line definition of the production SQL local is appended to the alerts file (the alerts-file half of the definition row; R21 is the other-file half)" TF \
    "the flip SQL local is defined other than exactly once (alerts file 2, want 1; other infra *.tf 0, want 0)" \
    's = s + "\nlocals { inngest_cutover_flip_silent_sql = \"SELECT 1 AS value\" }\n"'
  mutate RED "R2 a pristine copy of the predicate heredoc sits in /* */ above the real local, which reverts to count(*)" TF \
    "the value expression is not the missing-host count" \
    'i, j = sql_span(s)
decoy = "  /*\n" + s[i:j] + "  */\n"
s = sql_replace(s, "greatest(toInt64(1) - toInt64(count(DISTINCT JSONExtractString(raw, \x27host_name\x27))), 0) AS value", "count(*) AS value")
s = s[:i] + decoy + s[i:]'
  mutate RED "R3 value = 0 is wrapped in /* */ above a real value = 1 (it can never page)" TF \
    "the production alert's value is not 0" \
    'for label in FLIP_ALERTS:
    s = blk_sub(s, "logtail_exploration_alert", label, "  value               = 0\n", "  /*\n  value               = 0\n  */\n  value               = 1\n")'
  mutate RED "R4 operator = higher_than is wrapped in /* */ above a /**/-prefixed interpolated lower_than" TF \
    "the production alert's operator is not higher_than" \
    'for label in FLIP_ALERTS:
    s = blk_sub(s, "logtail_exploration_alert", label, "  operator            = \"higher_than\"\n", "  /*\n  operator            = \"higher_than\"\n  */\n  /**/operator = \"lower_${\"\"}than\"\n")'
  mutate RED "R5 a U+3000 replaces the space in = Object (a locale-aware [[:space:]] collapses it, Terraform's RE2 \\s does not)" TF \
    "a byte outside plain ASCII (tab, newline, 0x20-0x7e) sits in the flip predicate" \
    's = sql_replace(s, "= \x27Object\x27", "=　\x27Object\x27")'
  # Rows whose check no battery row named before (test-design F2): neutering any of these checkers left the outer run
  # green at its floor. Each row below expects THAT checker's own [FAIL] text.
  mutate RED "R6 a second executable operator line (an interpolated lower_than) follows the real one in the production block" TF \
    "the production alert has more than one executable operator line" \
    's = blk_after(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "operator", "  operator            = \"lower_${\"\"}than\"\n")'
  mutate RED "R7 a third flip resource header is planted in ANOTHER infra .tf (the other-file half of the header count)" INFRATF \
    "the inngest_cutover_flip_silent* resource header count is 3" \
    's = "resource \"logtail_exploration_alert\" \"inngest_cutover_flip_silent_decoy\" {\n}\n"'
  mutate RED "R8 the production exploration's source drifts to a literal source id (it would read another source)" TF \
    "the exploration's source variable is not local.vector_prd_source_id" \
    's = blk_sub(s, "logtail_exploration", "inngest_cutover_flip_silent", "values        = [local.vector_prd_source_id]", "values        = [\"1234567\"]")'
  mutate RED "R9 the production alert's escalation team drifts from the sibling ternary" TF \
    "the escalation_target drifted from the sibling ternary" \
    's = blk_sub(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "team_name = var.betterstack_paid_tier ? null : \"Your team\"", "team_name = var.betterstack_paid_tier ? null : \"Other team\"")'
  mutate RED "R10 an extra consumer of the production SQL local is declared" TF \
    "the SQL local's consumer count drifted (got 2, want 1)" \
    's = s + "\nlocals {\n  inngest_cutover_flip_silent_extra = local.inngest_cutover_flip_silent_sql\n}\n"'
  # The `terraform fmt` padding before `=` is not part of the contract: a doc comment that re-aligns a group stays green.
  mutate PASS "R11 a comment line follows value = 0, with the = re-aligned as terraform fmt does (padding tolerance)" TF \
    "" \
    's = blk_sub(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "  alert_type          = \"threshold\"\n  operator            = \"higher_than\"\n  value               = 0\n", "  alert_type = \"threshold\"\n  operator   = \"higher_than\"\n  value      = 0\n  # The window below is the 900 s ceiling.\n")'
  # ── review round 2 (#12726): the effective view desynced from Terraform. Each of R13-R20 (R15 since retired) SURVIVED the
  # round-1 guard (c5e36bc6be, green on the mutated copy); R19 and R20 are the only rows that prove the raw
  # cardinality rows, with a decoy the lexer shows as code while it hides the real text. See the CONTRACT.
  mutate RED "R13 a pristine copy of the predicate local sits in an unrelated <<-EOT heredoc above the real local, which reverts to count(*)" TF \
    "the value expression is not the missing-host count" \
    'i, j = sql_span(s)
decoy = "  flip_silent_doc = <<-EOT\n" + s[i:j] + "  EOT\n\n"
s = sql_replace(s, "greatest(toInt64(1) - toInt64(count(DISTINCT JSONExtractString(raw, \x27host_name\x27))), 0) AS value", "count(*) AS value")
s = s[:i] + decoy + s[i:]'
  mutate RED "R14 a pristine copy of the production alert block sits in a <<-EOT heredoc above the real block, which is re-paused" TF \
    "the alert is not armed" \
    'i, j = blk(s, "logtail_exploration_alert", "inngest_cutover_flip_silent")
decoy = "locals {\n  flip_silent_alert_doc = <<-EOT\n" + s[i:j] + "  EOT\n}\n\n"
s = blk_set(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "paused", "  paused = true")
s = s[:i] + decoy + s[i:]'
  mutate RED "R16 a \${\"#\"} heredoc in metadata carries a decoy value = 0 while the real value is 1 (it can never page)" TF \
    "the production alert block: a pinned key is not exactly one line equal to its pin" \
    'for label in FLIP_ALERTS:
    s = blk_sub(s, "logtail_exploration_alert", label, "  value               = 0\n", "  value               = 1\n")
    s = blk_sub(s, "logtail_exploration_alert", label, RBL, "    runbook = local.inngest_cutover_flip_silent_runbook_url\n    note = join(\"${\"#\"}\", [<<-EOT\n  value               = 0\n  EOT\n    ])\n  }\n")'
  mutate RED "R17 a \"\${\"/*\"}\" note hides a real lifecycle { ignore_changes = all } from the lexer" TF \
    "a flip resource block carries count/for_each/lifecycle/ignore_changes/provider/dynamic" \
    'for label in FLIP_ALERTS:
    s = blk_sub(s, "logtail_exploration_alert", label, RBL, "    runbook = local.inngest_cutover_flip_silent_runbook_url\n    note    = \"${\"/*\"}\"\n  }\n  lifecycle {\n    ignore_changes = all\n  }\n  # */ }\n")'
  mutate RED "R18 value = length(\"\${\"\\\"\"}\") /* opens a comment the lexer does not see: Terraform reads 1, the guard reads value = 0" TF \
    "the raw flip text (two blocks + the SQL local) does not carry the one runbook-URL interpolation and no other template sequence (\${ or %{; runbook interpolations 1, want 1)" \
    'for label in FLIP_ALERTS:
    s = blk_sub(s, "logtail_exploration_alert", label, "  value               = 0\n", "  value               = length(\"${\"\\\"\"}\") /*\n  value               = 0\n  */\n")'
  mutate RED "R19 a \${\"#\"} heredoc shows the lexer a pristine predicate local while a \${\"/*\"} hides the real one, reverted to count(*)" TF \
    "the raw alerts file does not hold exactly one production SQL local line (got 2)" \
    'i, j = sql_span(s)
decoy = "  flip_note = join(\"${\"#\"}\", [<<-EOT\n" + s[i:j] + "  EOT\n  ])\n  flip_hide = {\n    note = \"${\"/*\"}\"\n  }\n"
s = sql_replace(s, "greatest(toInt64(1) - toInt64(count(DISTINCT JSONExtractString(raw, \x27host_name\x27))), 0) AS value", "count(*) AS value")
i, j = sql_span(s)
s = s[:i] + decoy + s[i:j] + "  # */\n" + s[j:]'
  mutate RED "R20 a \${\"#\"} heredoc shows the lexer a pristine production alert block while a \${\"/*\"} hides the real one, re-paused" TF \
    "the raw alerts file does not hold exactly 2 column-0 flip resource headers (got 3)" \
    'i, j = blk(s, "logtail_exploration_alert", "inngest_cutover_flip_silent")
decoy = "locals {\n  flip_note = join(\"${\"#\"}\", [<<-EOT\n" + s[i:j] + "  EOT\n  ])\n}\n\nlocals {\n  flip_hide = {\n    note = \"${\"/*\"}\"\n  }\n}\n\n"
s = blk_set(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "paused", "  paused = true")
i, j = blk(s, "logtail_exploration_alert", "inngest_cutover_flip_silent")
s = s[:i] + decoy + s[i:j] + "# */\n" + s[j:]'
  mutate RED "R21 another infra .tf defines the production SQL local while the alerts file is pristine (the other-file half of the definition row)" INFRATF \
    "the flip SQL local is defined other than exactly once (alerts file 1, want 1; other infra *.tf 1, want 0)" \
    's = "locals {\n  inngest_cutover_flip_silent_sql = \"SELECT 1 AS value\"\n}\n"'
  mutate PASS "R22 a trailing comment follows value = 0, as terraform fmt lays it out (the only guard of B4_TAIL over-fit)" TF \
    "" \
    's = blk_sub(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "  value               = 0\n", "  value               = 0 # 0 = the production host reported\n")'
  # Verifier pass (#12726): a column-0 } inside a /* */ comment cut the raw block short, and the R16/R17 tricks
  # below it showed the effective view value = 0 while Terraform reads value = 1 (fmt-stable; 63/63 green at
  # 2fbc05a017). Since round 3 the subset rows S1-S3 red it before the span row does, so it now expects S1; the span
  # row's own proof is R30 (no /*, no <<, no interpolation: a shape inside the subset).
  mutate RED "R23 a column-0 } inside a comment cuts the raw block short above an R16/R17 value shadow (it can never page)" TF \
    "subset S1: the raw alerts file holds a /*" \
    'VAL = "  value               = 0\n"
CUT = "  /*\n  value = 0\n}\n  */\n"
NOTES = "    note2 = join(\"${\"#\"}\", [<<-EOT\n  value               = 0\n  EOT\n    ])\n    note = \"${\"/*\"}\"\n"
for lab in FLIP_ALERTS:
    s = blk_sub(s, "logtail_exploration_alert", lab, VAL, "")
    s = blk_sub(s, "logtail_exploration_alert", lab, "  metadata = {\n" + RBL, CUT + "  metadata = {\n" + RBL.replace("  }\n", NOTES + "  }\n") + "  value = 1\n  # */\n")'
  # ── review round 3 (#12726, lead ruling R-subset): each of R24-R29 SURVIVED the 9f52edd540 guard (64/64 green on
  # the mutated copy) and now reds for the subset row or the depth-aware block cut it names.
  mutate RED "R24 a length() whose interpolation holds an escaped quote ends in /* in a locals block OUTSIDE the flip text, and a # */ after the production alert closes it: Terraform reads no production alert, the lexer reads it whole" TF \
    "subset S1: the raw alerts file holds a /*" \
    'H = "resource \"logtail_exploration_alert\" \"inngest_cutover_flip_silent\" {\n"
assert s.count(H) == 1
i = s.index(H)
s = s[:i] + "locals {\n  zz_note = length(\"${\"\\\"\"}\") /*\n}\n\n" + s[i:]
i, j = blk(s, "logtail_exploration_alert", "inngest_cutover_flip_silent")
s = s[:j] + "# */\n}\n" + s[j:]'
  mutate RED "R25 the same escaped-quote /* hides the real production SQL local from Terraform while an interpolated /* hides a one-line locals { production local = SELECT 1 } from the lexer (the alert runs another query)" TF \
    "subset S2: a \${ or %{ does not close on its own line or carries a quote" \
    'i, j = sql_span(s)
s = s[:i] + "  zz_note = length(\"${\"\\\"\"}\") /*\n" + s[i:j] + "  # */\n" + s[j:]
H = "resource \"logtail_exploration\" \"inngest_cutover_flip_silent\" {\n"
assert s.count(H) == 1
i = s.index(H)
s = s[:i] + "locals {\n  zz_hide = \"${\"/*\"}\"\n}\nlocals { inngest_cutover_flip_silent_sql = \"SELECT 1 AS value\" }\n# */\n\n" + s[i:]'
  mutate RED "R26 a <<-EO-T heredoc (HCL allows a - in the marker; the lexer does not) holds a decoy value = 0 and a column-0 } at the end of the alert, with the real value = 1 after it (it can never page)" TF \
    "subset S3: a << is neither in a whole-line # comment nor a canonical" \
    'VAL = "  value               = 0\n"
META = "  metadata = {\n" + RBL + "\n"
for lab in FLIP_ALERTS:
    i, j = blk(s, "logtail_exploration_alert", lab)
    b = s[i:j]
    assert b.count(VAL) == 1 and b.count(META) == 1 and b.endswith("\n}\n"), lab
    b = b.replace(VAL, "").replace(META, "")
    b = b[:-2] + "\n  metadata = {\n    runbook = local.inngest_cutover_flip_silent_runbook_url\n    note    = <<-EO-T\n  value               = 0\n}\nEO-T\n  }\n  value = 1\n}\n"
    s = s[:i] + b + s[j:]'
  mutate RED "R27 R20 (an interpolated-# heredoc shows a pristine production alert, an interpolated /* hides the real re-paused one) with the real header label escaped (silen\\u0074: the same Terraform address, no header row counts it)" TF \
    "subset S4: a resource / data line is not the canonical column-0" \
    'i, j = blk(s, "logtail_exploration_alert", "inngest_cutover_flip_silent")
decoy = "locals {\n  flip_note = join(\"${\"#\"}\", [<<-EOT\n" + s[i:j] + "  EOT\n  ])\n}\n\nlocals {\n  flip_hide = {\n    note = \"${\"/*\"}\"\n  }\n}\n\n"
s = blk_set(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "paused", "  paused = true")
i, j = blk(s, "logtail_exploration_alert", "inngest_cutover_flip_silent")
b = s[i:j].replace("\"inngest_cutover_flip_silent\" {", "\"inngest_cutover_flip_silen\\u0074\" {", 1)
s = s[:i] + decoy + b + "# */\n" + s[j:]'
  mutate RED "R28 the alert's escalation_target closes at column 0 and count = 0 follows before the real closer (both views used to stop at that }, so the alert would not exist)" TF \
    "a flip resource block carries count/for_each/lifecycle/ignore_changes/provider/dynamic" \
    'for lab in FLIP_ALERTS:
    s = blk_sub(s, "logtail_exploration_alert", lab, ESC_END, ESC_END.replace("\n  }\n}\n", "\n}\n  count = 0\n}\n"))'
  mutate RED "R29 a U+00A0 heredoc closer (Terraform trims it, the lexer does not) hides from every code-view count a third flip resource that carries the production name" TF \
    "subset S5: a byte outside tab / 0x20-0x7e sits on a line" \
    's = s + "\nlocals {\n  flip_doc = <<-EOT\n\u00a0EOT\n}\n\nresource \"logtail_exploration_alert\" \"inngest_cutover_flip_silent_shadow\" {\n  name = \"soleur-inngest-cutover-flip-silent-prd\"\n}\n\nlocals {\n  flip_doc2 = <<-ZZZ\nEOT\nZZZ\n}\n"'
  # Rows whose term no battery row proved (test-design round 3, P3-2 and P3-3): each expects that term's own text.
  mutate RED "R30 the alert's escalation_target closes at column 0 right above the real closer (inside the subset; only the span row sees the raw block stop one line short)" TF \
    "the raw and the effective text of a flip block span different lines" \
    'for lab in FLIP_ALERTS:
    s = blk_sub(s, "logtail_exploration_alert", lab, ESC_END, ESC_END.replace("\n  }\n}\n", "\n}\n}\n"))'
  mutate RED "R32 a %{ if } directive whose condition holds a quoted # ends in /* in a locals block outside the flip text, and a # */ after the production alert closes it (the %{ half of S2)" TF \
    "subset S2: a \${ or %{ does not close on its own line or carries a quote" \
    'H = "resource \"logtail_exploration_alert\" \"inngest_cutover_flip_silent\" {\n"
assert s.count(H) == 1
i = s.index(H)
s = s[:i] + "locals {\n  zz_note = length(\"%{ if \"#\" == \"\" }x%{ endif }\") /*\n}\n\n" + s[i:]
i, j = blk(s, "logtail_exploration_alert", "inngest_cutover_flip_silent")
s = s[:j] + "# */\n}\n" + s[j:]'
  # Verifier 3 (#12726): HCL's heredoc opener is '<<' '-'? Ident Newline, so trailing spaces after the marker
  # make it no opener for Terraform while the lexer opens one; and a lone CR or a second token on a
  # 'key = "..."' line must not earn the S5 string exemption.
  mutate RED "R33 a heredoc opener with trailing spaces after its marker (no opener to HCL, one to the lexer)" TF \
     "subset S3: a << is neither in a whole-line # comment nor a canonical" \
     's = s + "\nlocals {\n  zz_a = <<-EOT  \n  x\nEOT\n  zz_b = 1\n}\n"'
  mutate RED "R34 a lone CR splits a 'key = \"...\"' line into two tokens and a non-ASCII byte rides the second" TF \
     "subset S5: a byte outside tab / 0x20-0x7e sits on a line that is neither" \
     's = s + "\nlocals {\n  zz_a = \"x\"\r  zz_b = \"\u00e9\"\n}\n"'
  # ── PR 13218: one row per surviving check that had none (each expects THAT check's own [FAIL] text).
  mutate RED "N1 a second 'soleur-inngest-prd' conjunct joins the predicate (the one-host roster pins exactly one literal)" TF \
    "the production predicate does not carry the bootstrap host 'soleur-inngest-prd' exactly once" \
    'old = "\n      AND JSONType(raw, \x27message\x27) = \x27Object\x27"
s = sql_replace(s, old, "\n      AND JSONExtractString(raw, \x27host\x27) = \x27soleur-inngest-prd\x27" + old)'
  mutate RED "N2 the runbook URL interpolation is dropped from incident_cause" TF \
    "the raw flip text (two blocks + the SQL local) does not carry the one runbook-URL interpolation and no other template sequence (\${ or %{; runbook interpolations 0, want 1)" \
    's = blk_sub(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "Runbook: ${local.inngest_cutover_flip_silent_runbook_url}", "Runbook: inngest-server.md")'
  mutate RED "N3 a canonical note = <<-EOT heredoc sits in the production metadata (only the flip-block half of S3 sees it)" TF \
    "subset S3: a << is neither in a whole-line # comment nor a canonical 'key = <<-MARKER' opener line (none), or sits in a raw flip block (ALERT_RAW)" \
    's = blk_sub(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", RBL, RBL.replace("  }\n", "    note = <<-EOT\n      x\n    EOT\n  }\n"))'
  mutate RED "N4 the predicate local's heredoc opener is renamed (the guard can no longer read the predicate)" TF \
    "inngest_cutover_flip_silent_sql: heredoc not found" \
    'old = "  inngest_cutover_flip_silent_sql = <<-SQL\n"
assert s.count(old) == 1
s = s.replace(old, "  inngest_cutover_flip_silent_sql = <<-QRY\n")'
  mutate RED "N5 the emitter's noop throttle default is renamed (the window-vs-cadence row would be vacuous)" EM \
    "could not read the emitter's NOOP_THROTTLE_S default" \
    'old = "NOOP_THROTTLE_S=\"${CUTOVER_NOOP_THROTTLE_S:-300}\""
assert s.count(old) == 1
s = s.replace(old, "NOOP_EVERY_S=\"${CUTOVER_NOOP_THROTTLE_S:-300}\"")'
  mutate RED "N6 the time column reads start_time (only the whole-predicate comparison sees it)" TF \
    "the predicate is not the expected string" \
    's = sql_replace(s, "SELECT toDateTime({{end_time}}) AS time", "SELECT toDateTime({{start_time}}) AS time")'
  mutate RED "N7 the SYSLOG_IDENTIFIER conjunct is dropped (any object row of the host would hold the alert green)" TF \
    "the SYSLOG_IDENTIFIER conjunct is missing or altered" \
    's = sql_replace(s, "\n      AND JSONExtractString(raw, \x27SYSLOG_IDENTIFIER\x27) IN (\x27inngest-cutover-flip\x27)", "")'
  mutate RED "N8 a negated conjunct joins the predicate" TF \
    "the predicate carries a negation" \
    'old = "\n      AND JSONType(raw, \x27message\x27) = \x27Object\x27"
s = sql_replace(s, old, old + "\n      AND JSONExtractString(raw, \x27unit\x27) != \x27x\x27")'
  mutate RED "N9 the exploration's query reads another variable (source_variable drifts)" TF \
    "the exploration's query/variable wiring is not exactly one sql_expression query" \
    's = blk_sub(s, "logtail_exploration", "inngest_cutover_flip_silent", "source_variable = \"source\"", "source_variable = \"other\"")'
  mutate RED "N10 the production alert block is renamed away" TF \
    "logtail_exploration_alert.inngest_cutover_flip_silent is missing" \
    'old = "resource \"logtail_exploration_alert\" \"inngest_cutover_flip_silent\" {\n"
assert s.count(old) == 1
s = s.replace(old, "resource \"logtail_exploration_alert\" \"inngest_cutover_flip_gone\" {\n")'
  mutate RED "N11 the production alert watches another exploration" TF \
    "the alert's exploration_id is not logtail_exploration.inngest_cutover_flip_silent.id" \
    's = blk_set(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "exploration_id", "  exploration_id = logtail_exploration.relay_probe_silent.id")'
  mutate RED "N12 the production alert is no longer a threshold alert" TF \
    "the production alert is not alert_type = threshold" \
    's = blk_set(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "alert_type", "  alert_type          = \"relative\"")'
  mutate RED "N13 a trailing # was lower_than follows the one operator line (the lower_than half of the operator row)" TF \
    "the production alert has more than one executable operator line, or lower_than appears in its executable text" \
    's = blk_set(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "operator", "  operator            = \"higher_than\" # was lower_than")'
  mutate RED "N14 push turns on (an alert that fires during every owner-authorized replace would page)" TF \
    "the channel set drifted from email-only" \
    's = blk_set(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "push", "  push           = true")'
  mutate RED "N15 the runbook URL local leaves the Flip-token split section" TF \
    "the incident has no clickable inngest-server.md Flip-token split runbook URL" \
    'old = "runbooks/inngest-server.md#flip-token-split-adr-282-addendum-2026-10-30-9927-item-4\""
assert s.count(old) == 1
s = s.replace(old, "runbooks/inngest-server.md#top\"")'
  mutate RED "N16 a second alert watches the flip exploration under another name" TF \
    "the flip exploration is watched by a number of alerts other than one" \
    's = s + "\nresource \"logtail_exploration_alert\" \"inngest_flip_second\" {\n  exploration_id = logtail_exploration.inngest_cutover_flip_silent.id\n  name           = \"soleur-inngest-flip-second-prd\"\n}\n"'
  mutate RED "N21 a third column-0 flip header under another label suffix (the raw count's label regex stays wide)" TF \
    "the raw alerts file does not hold exactly 2 column-0 flip resource headers (got 3)" \
    's = s + "\nresource \"logtail_exploration\" \"inngest_cutover_flip_silent_v2\" {\n}\n"'
  mutate RED "N17 the production exploration's team_name drifts (the exploration pin row)" TF \
    "the production exploration block: a pinned key is not exactly one line equal to its pin in the raw or the effective text (raw: team_name(not the pin); effective: team_name(not the pin))" \
    's = blk_set(s, "logtail_exploration", "inngest_cutover_flip_silent", "team_name", "  team_name = \"Other team\"")'
  mutate RED "N18 the production exploration's chart_type drifts (the exploration pin row)" TF \
    "the production exploration block: a pinned key is not exactly one line equal to its pin in the raw or the effective text (raw: chart_type(not the pin); effective: chart_type(not the pin))" \
    's = blk_sub(s, "logtail_exploration", "inngest_cutover_flip_silent", "chart_type = \"line_chart\"", "chart_type = \"bar_chart\"")'
  mutate RED "N19 the production exploration's variable_type drifts (the exploration pin row)" TF \
    "the production exploration block: a pinned key is not exactly one line equal to its pin in the raw or the effective text (raw: variable_type(not the pin); effective: variable_type(not the pin))" \
    's = blk_sub(s, "logtail_exploration", "inngest_cutover_flip_silent", "variable_type = \"source\"", "variable_type = \"string\"")'
  mutate RED "N20 the runbook leaves infra-validation.yml's pull_request paths (a docs-only edit would not re-run this guard)" IV \
    "infra-validation.yml's pull_request paths no longer list the inngest-server.md runbook" \
    'old = "      - \"knowledge-base/engineering/operations/runbooks/inngest-server.md\"\n"
assert s.count(old) >= 1
s = s.replace(old, "")'
  # ── PR 13218 review round 1: the closed key set (K1-K10), then the halves of three composite rows that had no row.
  mutate RED "K1 a date_range_from joins the production exploration's top level (the chart window moves)" TF \
    "the production exploration block: its key set is not the closed set (raw: +date_range_from; effective: +date_range_from)" \
    's = blk_after(s, "logtail_exploration", "inngest_cutover_flip_silent", "team_name", "  date_range_from = \"now-5m\"\n")'
  mutate RED "K2 a settings key joins the exploration's chart block" TF \
    "the production exploration block: its key set is not the closed set (raw: +chart.settings; effective: +chart.settings)" \
    's = blk_sub(s, "logtail_exploration", "inngest_cutover_flip_silent", "    chart_type = \"line_chart\"\n", "    chart_type = \"line_chart\"\n    settings   = \"{}\"\n")'
  mutate RED "K3 a where_condition joins the exploration's query block (the query could match nothing)" TF \
    "the production exploration block: its key set is not the closed set (raw: +query.where_condition; effective: +query.where_condition)" \
    's = blk_sub(s, "logtail_exploration", "inngest_cutover_flip_silent", "    source_variable = \"source\"\n", "    source_variable = \"source\"\n    where_condition = \"1 = 0\"\n")'
  mutate RED "K4 a default_values key joins the exploration's variable block" TF \
    "the production exploration block: its key set is not the closed set (raw: +variable.default_values; effective: +variable.default_values)" \
    's = blk_sub(s, "logtail_exploration", "inngest_cutover_flip_silent", "    variable_type = \"source\"\n", "    variable_type = \"source\"\n    default_values = [\"1\"]\n")'
  mutate RED "K5 a policy_name joins the alert's escalation_target (it could page nobody)" TF \
    "the production alert block: its key set is not the closed set (raw: +escalation_target.policy_name; effective: +escalation_target.policy_name)" \
    's = blk_sub(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", ESC_END, ESC_END.replace("  }\n}\n", "    policy_name = \"nobody\"\n  }\n}\n"))'
  mutate RED "K6 a second key joins the alert's metadata map" TF \
    "the production alert block: its key set is not the closed set (raw: +metadata.zz; effective: +metadata.zz)" \
    's = blk_sub(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", RBL, RBL.replace("  }\n", "    zz = \"x\"\n  }\n"))'
  mutate RED "K7 a one-line nested block joins the exploration (a line the key set cannot read prints ?)" TF \
    "the production exploration block: its key set is not the closed set (raw: +?; effective: +?)" \
    's = blk_after(s, "logtail_exploration", "inngest_cutover_flip_silent", "team_name", "  zz { aa = 1 }\n")'
  mutate PASS "K8 a whole-line comment is added inside the exploration's query block (the key set reads code lines only)" TF \
    "" \
    's = blk_sub(s, "logtail_exploration", "inngest_cutover_flip_silent", "    source_variable = \"source\"\n", "    # where_condition = \"1 = 0\" is not set here.\n    source_variable = \"source\"\n")'
  mutate RED "K9 a /* */ around a zz key inside the alert (Terraform reads no key; only the raw half of the key set sees the lines)" TF \
    "the production alert block: its key set is not the closed set (raw: +? +? +zz; effective: ok)" \
    's = blk_after(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "paused", "  /*\n  zz = 1\n  */\n")'
  mutate RED "K10 an empty multi-line block joins the exploration (its header is a key of its own)" TF \
    "the production exploration block: its key set is not the closed set (raw: +block:zz; effective: +block:zz)" \
    's = blk_after(s, "logtail_exploration", "inngest_cutover_flip_silent", "team_name", "  zz {\n  }\n")'
  mutate RED "N22 the exploration is dropped from the apply allowlist (the exploration half of the -target row; A3 is the alert half)" WF \
    "one or both -target= lines are missing" \
    'old = "              -target=logtail_exploration.inngest_cutover_flip_silent \\\n"
assert s.count(old) == 1
s = s.replace(old, "")'
  mutate RED "N23 the exploration's query_type drifts (the query_type half of the wiring row)" TF \
    "the exploration's query/variable wiring is not exactly one sql_expression query" \
    's = blk_sub(s, "logtail_exploration", "inngest_cutover_flip_silent", "query_type      = \"sql_expression\"", "query_type      = \"tail\"")'
  mutate RED "N24 the exploration's variable is renamed (the variable-name half of the wiring row)" TF \
    "the exploration's query/variable wiring is not exactly one sql_expression query" \
    's = blk_sub(s, "logtail_exploration", "inngest_cutover_flip_silent", "    name          = \"source\"", "    name          = \"other\"")'
  mutate RED "N25 the runbook URL points at another anchor under the same flip-token-split prefix" TF \
    "the incident has no clickable inngest-server.md Flip-token split runbook URL" \
    'old = "#flip-token-split-adr-282-addendum-2026-10-30-9927-item-4\""
assert s.count(old) == 1
s = s.replace(old, "#flip-token-split-nope\"")'
  mutate RED "N26 a ternary follows the runbook URL literal (Terraform would send another value)" TF \
    "the incident has no clickable inngest-server.md Flip-token split runbook URL" \
    'old = "#flip-token-split-adr-282-addendum-2026-10-30-9927-item-4\"\n"
assert s.count(old) == 1
s = s.replace(old, old[:-1] + " == \"\" ? \"x\" : \"y\"\n")'
  # The two incident_cause greps stay inside one string: an expression in front of it decides what is sent. The expression
  # starts with a string literal on purpose: a grep that only anchors the first quote (`".*`) reads past it and stays green.
  mutate RED "N27 a string-led ternary puts an empty string in front of the incident text (the EXPECTED-during-a-replace half)" TF \
    "the incident text no longer says the alert fires during an owner-authorized replace" \
    's = blk_sub(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "  incident_cause = \"", "  incident_cause = \"a\" == \"a\" ? \"\" : \"")'
  mutate RED "N28 a string-led ternary puts an empty string in front of the incident text (the runbook-URL half)" TF \
    "the incident has no clickable inngest-server.md Flip-token split runbook URL" \
    's = blk_sub(s, "logtail_exploration_alert", "inngest_cutover_flip_silent", "  incident_cause = \"", "  incident_cause = \"a\" == \"a\" ? \"\" : \"")'
fi

if [ -z "${MUT_SKIP:-}" ] && [ "${MUT_ROWS_RUN:-0}" -ne "$MUT_ROWS_EXPECTED" ]; then
  printf '[FATAL] mutation rows: %s ran, %s expected — a row was added or dropped without updating MUT_ROWS_EXPECTED\n' "${MUT_ROWS_RUN:-0}" "$MUT_ROWS_EXPECTED" >&2; exit 2
fi
# Floor self-reference (accepted residual, #11899): a row-count decrement landing alongside a
# row deletion stays green — PRESENCE_ROWS/MUT_ROWS_EXPECTED are two-write-site constants.
_floor=$((PRESENCE_ROWS))
# The outer run adds the instrument self-test row (outer-only, not a battery row) and the battery.
[ -z "${MUT_SKIP:-}" ] && _floor=$((PRESENCE_ROWS + SELFTEST_ROWS + MUT_ROWS_EXPECTED))
_ran=$((pass + fail))
# Instrument failures exit 2, never 1: the battery grades an inner rc 1 as a CAUGHT mutation.
if [ "$_ran" -lt "$_floor" ]; then printf '[FATAL] assertion floor: %s ran, floor %s\n' "$_ran" "$_floor" >&2; exit 2; fi
if [ "$_ran" -ne "$_floor" ]; then printf '[FATAL] assertions: %s ran, %s expected\n' "$_ran" "$_floor" >&2; exit 2; fi
if [ "${#FAILED[@]}" -ne "$fail" ]; then printf '[FATAL] ledger %s != fail counter %s\n' "${#FAILED[@]}" "$fail" >&2; exit 2; fi
printf '\n=== inngest-cutover-flip-silent-alert: %s passed, %s failed (%s assertions, floor %s) ===\n' "$pass" "$fail" "$_ran" "$_floor"
[ "$fail" -eq 0 ]
