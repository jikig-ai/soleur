#!/usr/bin/env bash
# Pins the custom gitleaks rules in .gitleaks.toml against synthesized
# fixtures (#5079). Two non-obvious decisions are asserted:
#   1. The custom Slack rule is named `soleur-slack-webhook-url` so it ADDS to
#      the default-pack `slack-webhook-url` rule instead of shadowing it —
#      same-id child rules REPLACE default rules under [extend] useDefault,
#      which would silently drop /workflows/ webhook detection and apply our
#      per-rule allowlists to the default rule.
#   2. The second path segment is [A-Z0-9]+ (not hardcoded /B) — Slack does
#      not contractually guarantee a B prefix across webhook generations.
# All fixture URLs are synthesized (cq-test-fixtures-synthesized-only).
# T12/T12c/T12b/T13 pin the path-only `doppler-cli-local-file` rule and the
# .gitignore entries that keep local Doppler CLI files (doppler.json, doppler.env)
# out of git. T12c plants both files in every tracked directory of a temp tree
# and has gitleaks judge them. T12b reads .gitleaks.toml (python3 tomllib) and
# .gitleaksignore; T13 is a `git check-ignore` probe plus a static and a
# behavioural negation scan of the tracked .gitignore files. Neither T12b nor T13 needs a gitleaks binary.
# The T12/T12c fixtures are written at runtime into temp scan roots, never into
# the repo.
# Run via:  bash plugins/soleur/test/gitleaks-rules.test.sh

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
CONFIG="$REPO_ROOT/.gitleaks.toml"

# T8/T9/T10/T11b are pure CONFIG-TEXT assertions, T12b a tomllib config check and
# T13 a git check-ignore probe — they need no binary, so they run unconditionally.
# Only the fixture-driven rows (T1-T7, T11, T12, T12c) require gitleaks. A blanket `exit 0` here used to skip the arity/anchor guards too,
# which meant an allowlist widening could land un-guarded on any runner lacking
# the binary.
#
# RUNNABILITY, not resolvability (#8266). `command -v gitleaks` succeeds on an
# unpinned version-manager shim (mise: "No version is set for shim: gitleaks")
# that exits non-zero on every call — every fixture row then scanned nothing and
# reported a config regression that did not exist. The probe runs the binary.
# `timeout` is optional (stock macOS has neither timeout nor gtimeout): absent,
# the probe runs unbounded rather than misreporting a runnable gitleaks.
SUITE="gitleaks-rules"
# shellcheck source=lib/gitleaks-probe.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib/gitleaks-probe.sh"
gl_probe

# Per-ARM skip, never per-suite. A skipped arm is not a pass: under CI=true the
# suite exits 1 at the end naming every skipped arm (CI installs the pinned
# binary, so a skip there is a broken environment); locally it exits 0 after
# listing them, so an unrunnable host tool is not reported as a config verdict.

PASS=0
FAIL=0
fail() {
  echo "  FAIL: $1"
  FAIL=$((FAIL + 1))
}
pass() {
  echo "  pass: $1"
  PASS=$((PASS + 1))
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Fixture URLs are assembled from parts at runtime so no contiguous
# secret-shaped literal exists in this source file (GitHub push protection
# and the repo's own gitleaks scan would both flag it otherwise).
SLACK_BASE="https://hooks.slack"
SLACK_BASE="${SLACK_BASE}.com"
FAKE_TOKEN="aaaabbbbccccdddd"
FAKE_TOKEN="${FAKE_TOKEN}eeeeffff"
DC_BASE="https://discord"
DC_BASE="${DC_BASE}.com/api/webhooks"
# 64 synthesized chars built by repetition — no >16-char contiguous literal.
DC_TOKEN="SYNTH$(printf 'aBc9%.0s' {1..14})xyz"
# Same split-literal reason as above: this file is NOT in the
# database-url-with-password path allowlist, so a contiguous credential-shaped
# DSN literal here trips our own rule. Only the angle-bracket placeholder form
# `postgres://<user>:<pw>@host` is safe to write out in full.
# BOTH schemes are assembled at runtime. Interpolating a shell variable into the
# password position does NOT make a line safe: `$`, `{` and `}` all sit inside the
# rule's password class `[^@/\s]+`, so a scheme+user+$VAR+@host line still matches.
# Keep every DSN in this file either fully assembled at runtime or in the
# angle-bracket placeholder form.
PG="postgres"
PGQL="${PG}ql://"
PG="${PG}://"
# The REAL password tail in a multi-@ DSN (#6723): everything after the first
# '@' up to the host. Split for the same reason as the literals above.
SEC_TAIL="Xq7vNp2"
SEC_TAIL="${SEC_TAIL}LmWd4"
# Scheme variants (T7d/T7e), assembled for the same reason as the literals above.
PG_DRV1="${PGQL%://}"; PG_DRV1="${PG_DRV1}+psycopg2://"
PG_DRV2="${PGQL%://}"; PG_DRV2="${PG_DRV2}+asyncpg://"
PG_CAPS="Post"; PG_CAPS="${PG_CAPS}gres://"
PG_UPPER="POST"; PG_UPPER="${PG_UPPER}GRES://"

# The token-drift harness's invented Cloudflare Access service-token secret
# (#7071) and a same-shape sibling used as the value-dimension control. Split
# into 8-char chunks for the same reason as the literals above, with one extra
# constraint: `generic-api-key` matches `<kw>[:=]` followed by 16+ chars of
# [A-Za-z0-9_-], so a 16-char chunk on a `*_SECRET=` line is already a finding.
# 8-char chunks stay under that floor, and appends interpolate `${...}` — `$`,
# `{` and `}` all sit OUTSIDE the rule's secret class, so an append line cannot
# match either. The variable names are deliberately keyword-free for the same
# reason. This file is NOT the path the #7071 carve-out is scoped to, so a
# contiguous literal here would be a real finding, not an allowlisted one.
DRIFT_VAL="fedcba98"; DRIFT_VAL="${DRIFT_VAL}76543210"
DRIFT_VAL="${DRIFT_VAL}${DRIFT_VAL}"; DRIFT_VAL="${DRIFT_VAL}${DRIFT_VAL}"
OTHER_VAL="0f1e2d3c"; OTHER_VAL="${OTHER_VAL}4b5a6978"
OTHER_VAL="${OTHER_VAL}${OTHER_VAL}"; OTHER_VAL="${OTHER_VAL}${OTHER_VAL}"
# The path the carve-out is scoped to, assembled so this line is not itself the
# thing under test when someone greps for it.
DRIFT_PATH="scripts/check-cloudflare-token-drift.test.sh"

# scan_rules <fixture-line> -> newline-separated RuleIDs that fired
scan_rules() {
  local fixture_dir="$TMP/scan.$RANDOM"
  mkdir -p "$fixture_dir"
  printf '%s\n' "$1" > "$fixture_dir/fixture.txt"
  gl_run 120 gitleaks dir "$fixture_dir" --config "$CONFIG" --no-banner \
    --report-format json --report-path "$fixture_dir/report.json" >/dev/null 2>&1
  gl_run 30 jq -r '.[].RuleID' "$fixture_dir/report.json" 2>/dev/null | sort -u
}

# scan_rules_at <scan-root-relative-path> <fixture-line>
#   -> sets SCAN_RULES to the newline-separated RuleIDs that fired.
#
# Distinct from scan_rules because `paths` allowlist entries are matched against
# the scan-root-relative path, and scan_rules always writes `fixture.txt` — so a
# path-scoped carve-out is structurally INVISIBLE to it. T11 tests the
# path/value INTERACTION, so it needs control over both halves.
#
# Returns through a GLOBAL, not stdout, and callers must invoke it DIRECTLY —
# never as `x=$(scan_rules_at …)`. Command substitution runs the callee in a
# SUBSHELL, which discards every effect except stdout: the per-call sequence
# counter this helper first used was incremented there, so the increment was
# thrown away, all four T11 rows scanned ONE accumulating tree, and each
# must-FIRE row passed off a SIBLING row's fixture — three green positive
# controls that could not see the mutation they existed to catch (measured: the
# path-anchor and path-widening mutants both stayed green). A subshell would
# also swallow the FATAL `exit 2` below, turning a fixture error into a verdict
# about the config.
#
# The report is written OUTSIDE the scan root: a report.json landing inside the
# tree being scanned is a fixture the next assertion never asked for.
#
# The `cd "$root" && gitleaks dir .` shape is LOAD-BEARING and not a style
# choice. gitleaks reports `File` relative to the target it was given, so
# `gitleaks dir "$root"` emits ABSOLUTE paths and every `^`-anchored `paths`
# entry silently stops matching — measured: the #7071 row read as a config
# regression when the config was correct and the harness was not. CI invokes
# `gitleaks dir .` from the repo root, so mirroring that is what makes an
# anchored entry mean here what it means in CI. Subshelled so CWD cannot leak
# into a later row.
#
# SCAN_OK is 1 only when the scan produced a parseable JSON array report. A
# must-NOT-fire row reads it, so a scan that never ran (missing binary, broken
# config, no report) is a FAIL rather than a vacuous "nothing fired".
#
# scan_rules_at_bytes <rel> <printf-format> is the byte-writing variant: the
# content is a printf FORMAT, so it can carry a NUL byte, which a bash variable
# cannot. It keeps the one-file self-check and adds a NUL-landed check.
SCAN_OK=0
scan_rules_at() { _scan_rules_at_mode text "$1" "$2"; }
scan_rules_at_bytes() { _scan_rules_at_mode bytes "$1" "$2"; }
_scan_rules_at_mode() {
  local mode="$1" rel="$2" content="$3" root report nfiles
  SCAN_RULES=""
  SCAN_OK=0
  root=$(mktemp -d "$TMP/root.XXXXXXXX") \
    || { echo "FATAL: scan_rules_at could not create a scan root" >&2; exit 2; }
  # Derived from the unique root, so it is unique too, and it sits beside the
  # root rather than inside it.
  report="${root}.report.json"
  mkdir -p "$root/$(dirname "$rel")" \
    || { echo "FATAL: scan_rules_at mkdir failed for $rel" >&2; exit 2; }
  if [[ "$mode" == "bytes" ]]; then
    # shellcheck disable=SC2059  # the format IS the fixture (a NUL needs printf escapes)
    printf "$content" > "$root/$rel" \
      || { echo "FATAL: scan_rules_at write failed for $rel" >&2; exit 2; }
    if [[ "$(tr -cd '\000' < "$root/$rel" | wc -c | tr -d ' ')" == "0" ]]; then
      echo "FATAL: scan_rules_at_bytes wrote no NUL byte for $rel" >&2
      exit 2
    fi
  else
    printf '%s\n' "$content" > "$root/$rel" \
      || { echo "FATAL: scan_rules_at write failed for $rel" >&2; exit 2; }
  fi
  # Isolation self-check. Exactly one fixture per scan root is the property that
  # makes a must-FIRE row mean anything; without it a row can pass off a
  # neighbour's file. Fail as a FIXTURE error, never as a verdict about the SUT.
  nfiles=$(find "$root" -type f | wc -l | tr -d ' ')
  if [[ "$nfiles" != "1" ]]; then
    echo "FATAL: scan root holds $nfiles files, expected 1 — T11 fixtures are leaking across rows" >&2
    exit 2
  fi
  ( cd "$root" && gl_run 120 gitleaks dir . --config "$CONFIG" --no-banner \
      --report-format json --report-path "$report" >/dev/null 2>&1 )
  SCAN_RULES=$(gl_run 30 jq -r '.[].RuleID' "$report" 2>/dev/null | sort -u)
  if gl_run 30 jq -e 'type == "array"' "$report" >/dev/null 2>&1; then
    SCAN_OK=1
  fi
}

echo "=== gitleaks custom-rule fixture tests ==="

DOPPLER_RULE="doppler-cli-local-file"
# Verdict floors (T12 inside the gitleaks block, T13 below). EXPECTED stays empty
# for an arm that did not run; the floor block before the results line checks them.
T12_VERDICTS=0
T12_EXPECTED=""
T13_VERDICTS=0
T13_EXPECTED=""
# T12c records one verdict per row (4 rows) and the size of its planted tree;
# the floor block pins both, so deleting the block or its population line reds.
T12C_VERDICTS=0
T12C_PLANTED_N=0
# T13's negation probes and the count of tracked .gitignore files its scan read.
T13_NEG_VERDICTS=0
t13_gi_read=0
# T12b's completeness floor: the checker's row count when this was written
# (2 rule rows + 8 global-allowlist paths entries). Rows may be added, never
# removed without lowering this in the same change. A local skip (no tomllib)
# sets T12B_SKIPPED=1, which releases the floor.
T12B_MIN_ROWS=10
T12B_SKIPPED=0
t12b_rows=0
t12b_rc=0

# Probe population shared by T12c, T12b and T13: every tracked directory
# (ancestors included, derived from git ls-files, never hand-listed). The floor
# block at the end of the suite fails a population under 50, so it cannot go empty.
TRACKED_DIRS_FILE="$TMP/tracked-dirs.txt"
git -C "$REPO_ROOT" -c core.quotePath=false ls-files \
  | awk -F/ 'NF > 1 { p = $1; print p; for (i = 2; i < NF; i++) { p = p "/" $i; print p } }' \
  | sort -u > "$TRACKED_DIRS_FILE"
TRACKED_DIR_COUNT=$(wc -l < "$TRACKED_DIRS_FILE" | tr -d ' ')
echo ""

if [[ "$HAVE_GITLEAKS" == "1" ]]; then

echo "T1: canonical /services/ Slack webhook fires BOTH rules (no default shadowing)"
rules=$(scan_rules "${SLACK_BASE}/services/T0000FAKE/B0000FAKE/${FAKE_TOKEN}")
if grep -qx 'soleur-slack-webhook-url' <<<"$rules"; then
  pass "soleur-slack-webhook-url fires"
else
  fail "soleur-slack-webhook-url must fire (got: ${rules:-<none>})"
fi
if grep -qx 'slack-webhook-url' <<<"$rules"; then
  pass "default-pack slack-webhook-url still live (rename did not shadow it)"
else
  fail "default-pack slack-webhook-url must also fire (got: ${rules:-<none>})"
fi

echo "T2: non-B second segment still detected by the custom rule"
rules=$(scan_rules "${SLACK_BASE}/services/T0000FAKE/XQ99ZZ11Y/${FAKE_TOKEN}")
if grep -qx 'soleur-slack-webhook-url' <<<"$rules"; then
  pass "non-B segment fires soleur-slack-webhook-url"
else
  fail "non-B segment must fire soleur-slack-webhook-url (got: ${rules:-<none>})"
fi

echo "T3: /workflows/ webhook covered by the unshadowed default rule"
rules=$(scan_rules "${SLACK_BASE}/workflows/T0000FAKE/A0000FAKE/11111111/${FAKE_TOKEN}")
if grep -qx 'slack-webhook-url' <<<"$rules"; then
  pass "/workflows/ URL fires default slack-webhook-url"
else
  fail "/workflows/ URL must fire the default rule (got: ${rules:-<none>})"
fi

echo "T4: Discord webhook rule still fires"
rules=$(scan_rules "${DC_BASE}/000000000000000001/${DC_TOKEN}")
if grep -qx 'discord-webhook-url' <<<"$rules"; then
  pass "discord-webhook-url fires"
else
  fail "discord-webhook-url must fire (got: ${rules:-<none>})"
fi

echo "T5: benign content fires nothing"
rules=$(scan_rules 'release notes link: https://github.com/jikig-ai/soleur/releases/tag/v1.0.0')
if [[ -z "$rules" ]]; then
  pass "no rule fires on benign content"
else
  fail "benign content must not fire (got: $rules)"
fi

echo "T6: documentation placeholder shapes stay allowlisted (#6706)"
# The shapes the rule is MEANT to permit. This is the pre-existing allowlist —
# #6706 deliberately does NOT widen it (see T7's note).
for ph in "user:password" "USER:PASSWORD" "postgres:secret" "<user>:<pw>" "user:***"; do
  rules=$(scan_rules "${PG}${ph}@db.example.com")
  if grep -qx 'database-url-with-password' <<<"$rules"; then
    fail "placeholder ${ph} must stay allowlisted (rule fired)"
  else
    pass "placeholder ${ph} quiet"
  fi
done

echo "T7: real credentials still fire — one VARIED dimension per row (#6706)"
# T7 is also T6's POSITIVE CONTROL. T6 is a pure must-not-fire block, so it
# passes vacuously whenever the scanner is degraded (e.g. `jq` missing =>
# scan_rules returns empty for every input, so every T6 row "passes"). T7 is the
# must-fire half that goes loud in exactly that case. Do not delete or skip T7
# without replacing that control, or T6 silently becomes a permanent no-op.
#
# Each row holds every dimension at a known-good value and varies exactly ONE.
# Sampling a single point per dimension is what makes a guard like this vacuous:
# with all rows sharing one host/scheme/user, mutating the rule's host class,
# dropping `postgresql://`, or adding a password length floor each leave the
# suite fully green while real credentials go undetected.
REALPW="Xk9tR2m"          # split so no contiguous credential literal lives here
REALPW="${REALPW}Qw7vLp4Zc"
for row in \
  "USER-side|${PG}postgres:${REALPW}@db.example.com" \
  "host|${PG}user:${REALPW}@prod.internal.corp" \
  "scheme-ql|${PGQL}user:${REALPW}@db.example.com" \
  "short-password|${PG}user:pw2@db.example.com" \
  "placeholder-prefix-only|${PG}user:pass-but-longer@db.example.com" \
  ; do
  label="${row%%|*}"
  fixture="${row#*|}"
  rules=$(scan_rules "$fixture")
  if grep -qx 'database-url-with-password' <<<"$rules"; then
    pass "real credential still fires (${label})"
  else
    fail "real credential MUST fire (${label}) — rule regex or allowlist over-matches"
  fi
done

echo "T7b: multi-@ credentials fire (#6723 — the bypass this rule change closes)"
# Every real URL parser takes userinfo to the LAST '@'. The old rule's password
# class stopped at the FIRST '@', and the allowlist entry was an unanchored
# SEARCH against that truncated match — so a real password containing '@' put a
# placeholder prefix (`user:password@`) at the start of the match and silenced
# the whole finding. Measured: all four were silenced before this change.
#
#   <scheme>://user:password@<REAL>@db.prod.example.com
#                ^^^^^^^^^^^^ allowlist matched this substring
#                             ^^^^^^ ...while THIS was the actual password
#
# The scheme is written `<scheme>` rather than spelled out: the rule is
# keyword-gated on the literal `postgres://`, so a spelled-out example here
# would make this very comment a finding under the widened rule — the trap
# this PR exists to close, re-entering through the file that documents it.
for row in \
  "multi-at-password|${PG}user:password@${SEC_TAIL}@db.prod.example.com/appdb" \
  "multi-at-user|${PG}<anything>:password@${SEC_TAIL}@db.prod.example.com" \
  "multi-at-secret|${PG}user:secret@${SEC_TAIL}@db.example.com" \
  "multi-at-redacted|${PG}user:***@${SEC_TAIL}@db.example.com" \
  ; do
  label="${row%%|*}"
  fixture="${row#*|}"
  rules=$(scan_rules "$fixture")
  if grep -qx 'database-url-with-password' <<<"$rules"; then
    pass "multi-@ credential fires (${label})"
  else
    fail "multi-@ credential MUST fire (${label}) — #6723 bypass is open"
  fi
done

echo "T7d: scheme variants fire (case-insensitive + SQLAlchemy/asyncpg +driver)"
# Both were measured rc=0 (undetected) before this change. The keyword prefilter
# is the load-bearing half: it runs BEFORE the regex, so `keywords =
# ["postgres://"]` suppressed `postgresql+psycopg2://` no matter how correct the
# regex was — a fix that widened only the regex would have been silently vacuous.
for row in \
  "sqlalchemy-driver|${PG_DRV1}svc_prod:${SEC_TAIL}@db.prod.internal/appdb" \
  "asyncpg-driver|${PG_DRV2}svc_prod:${SEC_TAIL}@db.prod.internal/appdb" \
  "capitalised-scheme|${PG_CAPS}svc_prod:${SEC_TAIL}@db.prod.internal/appdb" \
  "upper-scheme|${PG_UPPER}svc_prod:${SEC_TAIL}@db.prod.internal/appdb" \
  ; do
  label="${row%%|*}"
  fixture="${row#*|}"
  rules=$(scan_rules "$fixture")
  if grep -qx 'database-url-with-password' <<<"$rules"; then
    pass "scheme variant fires (${label})"
  else
    fail "scheme variant MUST fire (${label}) — check the keywords prefilter, not just the regex"
  fi
done

echo "T7e: placeholders stay quiet under the case-insensitive rule"
# The allowlist is anchored `^...$`; widening the rule with (?i) without
# mirroring (?i) here would make a capitalised placeholder a finding.
for row in \
  "placeholder-capitalised|${PG_CAPS}USER:PASSWORD@host" \
  "placeholder-driver|${PG_DRV1}user:password@host" \
  ; do
  label="${row%%|*}"
  fixture="${row#*|}"
  rules=$(scan_rules "$fixture")
  if grep -qx 'database-url-with-password' <<<"$rules"; then
    fail "placeholder MUST stay quiet (${label}) — allowlist did not mirror the rule's widening"
  else
    pass "placeholder stays quiet (${label})"
  fi
done

echo "T7c: bracket-userinfo credentials fire (regression net for the widened class)"
# These are the reason this PR does NOT ship the fix proposed in #6723's body.
# Widening the password class to `[^/\s]+` lets '@' and ':' live inside the
# password. The issue's candidate kept an `<[^>]+>` placeholder branch, which
# ALSO permits '@' and ':' — so an entire real credential fits inside what the
# allowlist certifies as "a placeholder":
#
#   <scheme>://user:<admin:R3alPassw0rd@prod.db.internal>@x.com
#                   ^-------- allowlisted as a "placeholder" --------^
#
# Measured: all three are DETECTED today and SILENCED by the issue's candidate —
# it would have made the gate strictly worse for them, the same defect class that
# got the earlier widening reverted, re-entering through a different branch.
# The shipped form hardens both branches to `<[^>@:]+>`. These rows are the
# guard: they go RED against the unhardened candidate.
for row in \
  "bracket-userinfo-colon|${PG}user:<admin:${REALPW}@prod.db.internal>@x.com" \
  "bracket-userinfo-plain|${PG}user:<${REALPW}@prod-db.internal.corp>@localhost" \
  "bracket-userinfo-port|${PG}user:<admin:${REALPW}@prod.db.internal>@x.com:5432/appdb" \
  ; do
  label="${row%%|*}"
  fixture="${row#*|}"
  rules=$(scan_rules "$fixture")
  if grep -qx 'database-url-with-password' <<<"$rules"; then
    pass "bracket-userinfo credential fires (${label})"
  else
    fail "bracket-userinfo credential MUST fire (${label}) — allowlist bracket branch permits @ or :"
  fi
done

echo "T11: the token-drift secret carve-out is value AND path scoped (#7071)"
# The carve-out silences ONE invented 64-hex Access service-token secret in ONE
# file. `condition = "AND"` is what makes that true, and each row below varies
# exactly one dimension so a collapse in either direction goes RED:
#
#   row 1  must NOT fire — the case the carve-out exists for
#   row 2  must FIRE     — same path, different value. Goes RED if the AND
#                          degrades to OR (the default), which would blind the
#                          whole file to generic-api-key.
#   row 3  must FIRE     — same value, sibling path under scripts/. Goes RED if
#                          the entry is ever widened to `scripts/.*\.test\.sh$`.
#   row 4  must FIRE     — same value, laundering parent dir. Goes RED if the
#                          path entry's leading ^ is dropped: gitleaks matches
#                          `paths` as a SEARCH, so unanchored, any parent
#                          directory carries the exemption with it.
#
# Row 1 alone would be a pure must-not-fire block — vacuous the moment the
# scanner degrades (jq missing => every row "passes"). Rows 2-4 are its positive
# control; do not delete them without replacing that control.
# Every scan_rules_at call below is a DIRECT invocation reading SCAN_RULES —
# see the helper's contract for why `$(scan_rules_at …)` is forbidden here.
drift_fixture() { printf 'FIX_SECRET="%s"' "$1"; }

scan_rules_at "$DRIFT_PATH" "$(drift_fixture "$DRIFT_VAL")"
if grep -qx 'generic-api-key' <<<"$SCAN_RULES"; then
  fail "the carved-out fixture value MUST stay quiet at $DRIFT_PATH (got: ${SCAN_RULES:-<none>})"
else
  pass "carved-out fixture value quiet at its own path"
fi

# NOT covered by these rows, deliberately and with the measurement recorded at the entry in
# .gitleaks.toml: the DELIMITER dimension. `FIX_SECRET="<fixture>.<other>"` at the exempt
# path is still silenced, because the rule's secret class is `[A-Za-z0-9_\-]` so the capture
# ends at the `.` and the anchored value matches exactly. A must-FIRE row for it was written
# and then removed — not because the case is uninteresting, but because the only fix
# (regexTarget = "line") no-ops in `gitleaks git` diff mode and would disable the carve-out
# in the exact scan CI runs on a PR. Pinning a gap as if it were closed is worse than
# recording it; the structural fix is to stop needing the carve-out at all.
for row in \
  "different-value-same-path|${DRIFT_PATH}|${OTHER_VAL}" \
  "same-value-sibling-path|scripts/check-some-other-thing.test.sh|${DRIFT_VAL}" \
  "same-value-laundered-parent|evil/${DRIFT_PATH}|${DRIFT_VAL}" \
  ; do
  label="${row%%|*}"
  rest="${row#*|}"
  relpath="${rest%%|*}"
  value="${rest#*|}"
  scan_rules_at "$relpath" "$(drift_fixture "$value")"
  if grep -qx 'generic-api-key' <<<"$SCAN_RULES"; then
    pass "still fires (${label})"
  else
    fail "MUST still fire (${label}) — the #7071 carve-out has collapsed from value-AND-path to a whole-file or whole-value exemption"
  fi
done

echo "T12: a local Doppler CLI file is flagged by path alone"
# Path-only rule: the finding must not depend on contents. Every must-fire row
# asserts the rule is the ONLY one that fired, so a content rule cannot stand in
# for it. Two rows sit under directories the existing allowlists cover, so a
# later directory-wide allowlist widening reds here. Every row records one
# verdict through _t12; the floor at the end of the suite checks the count
# against the row lists, so a row that stops reporting cannot read as green.
DOPPLER_FIXTURE='{"synthesized_fixture": true, "purpose": "path-only rule test"}'
T12_FIRE=("doppler.json" "a/b/doppler.json" "Doppler.json" "DOPPLER.JSON" "a!doppler.json" "doppler.env" "cfg/DOPPLER.ENV")
T12_FIRE_ALLOWLISTED=("apps/web-platform/test/__synthesized__/doppler.json" "knowledge-base/project/specs/example/doppler.json")
T12_SINGLE_ROWS=2  # the content-independence row and the NUL-byte row below
T12_NOFIRE=(".doppler.yaml" "doppler.yaml" ".doppler.json" "doppler.json.bak" "notdoppler.json" "dopplerXjson" "x/my-doppler.json" "x/my_doppler.json" "x/doppler.env.bak" ".doppler.env" "x/x.env" "x/d.json")
# Known miss, pinned: the inherited default gitleaks allowlist exempts
# node_modules/ (and bower_components/, some vendor/ subdirs), so the rule does
# not fire there. Pinned so a default-pack change shows up here; if this row
# reds, update "Path-only rules" in secret-scanning.md and move it to T12_FIRE.
T12_KNOWN_MISS=("node_modules/x/doppler.json")
T12_EXPECTED=$(( ${#T12_FIRE[@]} + ${#T12_FIRE_ALLOWLISTED[@]} + T12_SINGLE_ROWS + ${#T12_NOFIRE[@]} + ${#T12_KNOWN_MISS[@]} ))
_t12() { T12_VERDICTS=$((T12_VERDICTS + 1)); "$@"; }
# _t12_nofire <rel> <reason-if-it-fires>
_t12_nofire() {
  scan_rules_at "$1" "$DOPPLER_FIXTURE"
  if [[ "$SCAN_OK" != "1" ]]; then
    _t12 fail "$1: the scan produced no report, so 'did not fire' would be vacuous"
  elif grep -qx "$DOPPLER_RULE" <<<"$SCAN_RULES"; then
    _t12 fail "$1 must NOT fire $DOPPLER_RULE — $2"
  else
    _t12 pass "$1 does not fire $DOPPLER_RULE"
  fi
}
for rel in "${T12_FIRE[@]}"; do
  scan_rules_at "$rel" "$DOPPLER_FIXTURE"
  if [[ "$SCAN_RULES" == "$DOPPLER_RULE" ]]; then
    _t12 pass "$rel fires $DOPPLER_RULE (and nothing else)"
  else
    _t12 fail "$rel must fire exactly $DOPPLER_RULE (got: ${SCAN_RULES:-<none>})"
  fi
done
for rel in "${T12_FIRE_ALLOWLISTED[@]}"; do
  scan_rules_at "$rel" "$DOPPLER_FIXTURE"
  if [[ "$SCAN_RULES" == "$DOPPLER_RULE" ]]; then
    _t12 pass "$rel fires $DOPPLER_RULE under an allowlisted directory"
  else
    _t12 fail "$rel must fire $DOPPLER_RULE (got: ${SCAN_RULES:-<none>}) — an allowlist now covers this path; scope the widening so it excludes doppler.json"
  fi
done
scan_rules_at "cfg/doppler.json" "{}"
if [[ "$SCAN_RULES" == "$DOPPLER_RULE" ]]; then
  _t12 pass "cfg/doppler.json with different content still fires (content-independent)"
else
  _t12 fail "cfg/doppler.json with content {} must fire $DOPPLER_RULE (got: ${SCAN_RULES:-<none>})"
fi
scan_rules_at_bytes "bin/doppler.json" 'synth\000fixture'
if [[ "$SCAN_RULES" == "$DOPPLER_RULE" ]]; then
  _t12 pass "bin/doppler.json with a NUL byte fires in dir mode (the backstop for content diff scans treat as binary)"
else
  _t12 fail "bin/doppler.json with NUL content must fire $DOPPLER_RULE in dir mode (got: ${SCAN_RULES:-<none>})"
fi
for rel in "${T12_NOFIRE[@]}"; do
  _t12_nofire "$rel" "the path pattern is wider than the basenames doppler.json/doppler.env"
done
for rel in "${T12_KNOWN_MISS[@]}"; do
  _t12_nofire "$rel" "pinned known miss (inherited default allowlist) changed; update the Path-only rules limits in secret-scanning.md and move this row to T12_FIRE"
done

echo "T12c: gitleaks itself flags doppler.json and doppler.env planted in every tracked directory"
# T12b judges the global allowlists with Python re, which only approximates Go
# RE2. Here gitleaks is the judge: ONE dir scan over a synthesized tree holding
# <d>/doppler.json and <d>/doppler.env (content {}) for the root and every
# tracked directory d, so an allowlist entry covering any tracked directory
# reds whatever regex dialect it is written in. Measured at about 2 s for
# ~8.4k files on 8.24.2, so the whole population is planted, not a sample.
# Expected misses are exactly the planted files under a directory the inherited
# default-pack allowlist exempts (T12C_DEFAULT_PACK_RX): the missed set under
# that regex must EQUAL the planted set under it, and any other miss fails.
# Four rows, always all four (an absent report leaves the found set empty, so
# the miss rows red too); T12C_VERDICTS and T12C_PLANTED_N feed the floor block.
_t12c() { T12C_VERDICTS=$((T12C_VERDICTS + 1)); "$@"; }
T12C_ROOT="$TMP/t12c-tree"
T12C_PLANTED="$TMP/t12c-planted.txt"
T12C_REPORT="$TMP/t12c-report.json"
T12C_DEFAULT_PACK_RX='(^|/)(node_modules|bower_components)(/|$)|(^|/)vendor/(bundle|ruby)(/|$)|(^|/)(v?env|virtualenv)/lib(64)?(/|$)|(^|/)site-packages(/|$)|\.dist-info(/|$)|(^|/)\.gem/'
{
  printf '%s\n' "doppler.json" "doppler.env"
  awk '{ print $0 "/doppler.json"; print $0 "/doppler.env" }' "$TRACKED_DIRS_FILE"
} | LC_ALL=C sort -u > "$T12C_PLANTED"
T12C_PLANTED_N=$(wc -l < "$T12C_PLANTED" | tr -d ' ')
mkdir -p "$T12C_ROOT" || { echo "FATAL: T12c could not create its scan root" >&2; exit 2; }
( cd "$T12C_ROOT" && tr '\n' '\0' < "$TRACKED_DIRS_FILE" | xargs -0 mkdir -p -- ) \
  || { echo "FATAL: T12c could not create the synthesized directory tree" >&2; exit 2; }
while IFS= read -r rel; do
  printf '{}\n' > "$T12C_ROOT/$rel" || { echo "FATAL: T12c write failed for $rel" >&2; exit 2; }
done < "$T12C_PLANTED"
t12c_t0=$SECONDS
( cd "$T12C_ROOT" && gl_run 300 gitleaks dir . --config "$CONFIG" --no-banner \
    --report-format json --report-path "$T12C_REPORT" >/dev/null 2>&1 )
t12c_secs=$((SECONDS - t12c_t0))
: > "$TMP/t12c-found.txt"
if ! command -v jq >/dev/null 2>&1; then
  _t12c fail "T12c: jq is not installed, so the report of the $T12C_PLANTED_N-file scan cannot be read"
elif ! gl_run 30 jq -e 'type == "array"' "$T12C_REPORT" >/dev/null 2>&1; then
  _t12c fail "T12c: the scan of $T12C_PLANTED_N planted files produced no JSON report"
else
  _t12c pass "T12c: gitleaks wrote a JSON report for $T12C_PLANTED_N planted files (scan took ${t12c_secs}s)"
  gl_run 60 jq -r --arg r "$DOPPLER_RULE" '.[] | select(.RuleID == $r) | .File' "$T12C_REPORT" \
    | sed 's|^\./||' | LC_ALL=C sort > "$TMP/t12c-found.txt"
fi
t12c_dupes=$(LC_ALL=C uniq -d "$TMP/t12c-found.txt")
LC_ALL=C comm -23 "$T12C_PLANTED" <(LC_ALL=C uniq "$TMP/t12c-found.txt") > "$TMP/t12c-missed.txt"
{ grep -E "$T12C_DEFAULT_PACK_RX" "$T12C_PLANTED" || true; } > "$TMP/t12c-pack-planted.txt"
{ grep -E "$T12C_DEFAULT_PACK_RX" "$TMP/t12c-missed.txt" || true; } > "$TMP/t12c-pack-missed.txt"
t12c_expected=$(wc -l < "$TMP/t12c-pack-planted.txt" | tr -d ' ')
t12c_bad=$({ grep -vE "$T12C_DEFAULT_PACK_RX" "$TMP/t12c-missed.txt" || true; } | head -n 5)
if [[ -n "$t12c_bad" ]]; then
  _t12c fail "T12c: gitleaks does not flag these planted files (an allowlist covers them; first 5): $(tr '\n' ' ' <<<"$t12c_bad")"
else
  _t12c pass "T12c: every planted file outside default-pack directories fires $DOPPLER_RULE"
fi
if cmp -s "$TMP/t12c-pack-planted.txt" "$TMP/t12c-pack-missed.txt"; then
  _t12c pass "T12c: the tolerated misses are exactly the $t12c_expected planted file(s) under default-pack directories"
else
  _t12c fail "T12c: the tolerated misses ($(wc -l < "$TMP/t12c-pack-missed.txt" | tr -d ' ')) differ from the planted files under default-pack directories ($t12c_expected) — T12C_DEFAULT_PACK_RX or the inherited default allowlist changed: $(diff "$TMP/t12c-pack-planted.txt" "$TMP/t12c-pack-missed.txt" | head -n 5 | tr '\n' ' ')"
fi
if [[ -n "$t12c_dupes" ]]; then
  _t12c fail "T12c: $DOPPLER_RULE fired more than once for: $(head -n 5 <<<"$t12c_dupes" | tr '\n' ' ')"
else
  _t12c pass "T12c: every flagged file has exactly one $DOPPLER_RULE finding"
fi

else
  # One SKIP line per fixture arm, so the operator sees exactly which
  # behavioural rows did not run (the config-text guards below still do).
  for arm in T1 T2 T3 T4 T5 T6 T7 T7b T7d T7e T7c T11 T12 T12c; do
    _skip_arm "$SUITE: $arm" "$GITLEAKS_REASON"
  done
fi  # HAVE_GITLEAKS

echo "T8: the placeholder allowlist stays a SINGLE entry"
# Arity guard. Every behavioural row above tests the SHAPE of one regex; none can
# see a SECOND array element being appended. That is the cheapest real escape:
# generalising the Supabase-CLI loopback carve-out into a broad
# `postgres://postgres:<anything>@` branch silences production credentials while
# T6/T7 stay entirely green. Block-scoped with an explicit `[[rules]]` terminator
# so a sibling rule's `regexes` line cannot be swallowed into the count.
db_block=$(awk '/^id = "database-url-with-password"/{f=1; next} f && /^\[\[rules\]\]/{exit} f{print}' "$CONFIG")
regexes_line=$(grep '^  regexes = ' <<<"$db_block" || true)
regexes_count=$(grep -c '^  regexes = ' <<<"$db_block" || true)
# 2 triple-quote runs == exactly one '''...''' element.
quote_runs=$(grep -o "'''" <<<"$regexes_line" | wc -l | tr -d ' ')
if [[ "$regexes_count" == "1" && "$quote_runs" == "2" ]]; then
  pass "database-url-with-password carries exactly one regexes entry"
else
  fail "expected 1 regexes line holding 1 entry; got lines=${regexes_count} quote_runs=${quote_runs} (2 == one entry)"
fi

echo "T9: the placeholder allowlist entry stays FULLY ANCHORED and @/:-free"
# Behavioural rows cannot see the anchors being dropped while the sampled rows
# coincidentally survive. Allowlist `regexes` match the SECRET (the whole rule
# match, there being no secretGroup), so an unanchored entry is a SEARCH: a
# placeholder prefix anywhere inside a real credential silences it — precisely
# the #6723 bypass. Both anchors are load-bearing; removing either must go RED.
#
# The bracket branches must also exclude '@' and ':'. With the widened password
# class those characters are legal inside the password, so a bare `<[^>]+>`
# lets a whole credential masquerade as a placeholder (see T7c). Guarding the
# anchors alone would not catch that.
# Scope every assertion below to the `regexes` LINE, never the whole rule block.
# The block also holds the `paths` line, whose last entry ends `...\.md$'''` — so
# a block-scoped end-anchor check matches THAT and passes even when the regexes
# entry is unanchored. (Observed: this exact false pass, on the first run of this
# guard. A guard that matches a sibling line is the defect this PR exists to fix.)
# `^` must come FIRST. An inline flag group may follow it: the rule became
# case-insensitive with the +driver / capitalised-scheme widening (T7d), and the
# allowlist has to mirror that or a capitalised PLACEHOLDER becomes a finding
# (T7e). `^` has no case, so anchor-then-flag is equivalent to anchor-only and
# keeps this guard exactly as strict — the flag cannot be used to smuggle the
# anchor away.
if grep -qE "^  regexes = \['''\^(\(\?i\))?postgres" <<<"$regexes_line"; then
  pass "allowlist entry is start-anchored (^)"
else
  fail "allowlist entry MUST start with ^ — unanchored, a placeholder prefix inside a real credential silences it (#6723)"
fi
if grep -qE "\\\$'''\]$" <<<"$regexes_line"; then
  pass "allowlist entry is end-anchored (\$)"
else
  fail "allowlist entry MUST end with \$ — without it the entry matches a prefix of a longer credential"
fi
bracket_unsafe=$(grep -c '<\[^>\]+>' <<<"$regexes_line" || true)
if [[ "$bracket_unsafe" == "0" ]]; then
  pass "no bare <[^>]+> branch (brackets exclude @ and :)"
else
  fail "found $bracket_unsafe bare <[^>]+> branch(es) — with the widened password class a whole credential fits inside the brackets (T7c)"
fi

echo "T10: the database-url-with-password PATHS allowlist stays pinned"
# Nothing guarded `paths` before this. T6-T9 are all fixture- or regex-shaped,
# and scan_rules writes every fixture to `fixture.txt`, where no realistic path
# entry can ever match — so appending e.g. '''plugins/soleur/.*\.md$''' would
# blind an entire subtree to this rule while every other row stayed green.
# Pinned to the shipped count; widening it is a deliberate, visible edit.
EXPECTED_PATHS=13
paths_line=$(grep '^  paths = ' <<<"$db_block" || true)
paths_count=$(grep -o "'''" <<<"$paths_line" | wc -l | tr -d ' ')
paths_entries=$((paths_count / 2))
if [[ "$paths_entries" == "$EXPECTED_PATHS" ]]; then
  pass "paths allowlist holds exactly $EXPECTED_PATHS entries"
else
  fail "paths allowlist entry count changed: expected $EXPECTED_PATHS, got $paths_entries — widening this blinds whole subtrees to the DSN rule; update EXPECTED_PATHS deliberately"
fi
# The review-skill carve-out is the one path entry added for #6723. Its leading
# ^ is load-bearing: gitleaks matches path entries as a SEARCH against the
# scan-root-relative path, so unanchored, ANY parent directory launders a real
# DSN (measured: evil/plugins/soleur/skills/review/SKILL.md silenced).
if grep -qF "'''^plugins/soleur/skills/review/SKILL\\.md\$'''" <<<"$paths_line"; then
  pass "review-skill path carve-out is anchored ^...\$"
else
  fail "review-skill path carve-out must be anchored '^plugins/soleur/skills/review/SKILL\\.md\$' — unanchored, any parent dir launders a real DSN"
fi

echo "T11b: the #7071 generic-api-key carve-out stays single-entry and AND-scoped"
# The arity half of T11. T11's fixture rows all test the SHAPE of the two
# entries; none can see a SECOND element being appended to either array, which
# is the cheapest real escape — one extra path or one extra regex widens the
# exemption while every T11 row stays green. Block-scoped from the rule's `id`
# line to the next `[[rules]]` so a sibling rule's lines cannot be counted.
gak_block=$(awk '/^id = "generic-api-key"/{f=1; next} f && /^\[\[rules\]\]/{exit} f{print}' "$CONFIG")

# `condition` is load-bearing and has no safe default here: gitleaks defaults to
# OR, under which the path entry alone blinds the entire file to this rule. T11
# row 2 catches that behaviourally; this is the direct pin, and it survives on a
# runner with no gitleaks binary.
cond_count=$(grep -c '^  condition = "AND"$' <<<"$gak_block" || true)
if [[ "$cond_count" == "1" ]]; then
  pass "carve-out declares exactly one condition = \"AND\""
else
  fail "expected exactly 1 'condition = \"AND\"' line in the generic-api-key rule; got ${cond_count} — without it gitleaks defaults to OR and the path entry alone blinds the whole file"
fi

# 2 triple-quote runs == exactly one '''...''' element, matching T8/T10's idiom.
drift_paths_line=$(grep '^  paths = ' <<<"$gak_block" | grep -F 'check-cloudflare-token-drift' || true)
drift_paths_runs=$(grep -o "'''" <<<"$drift_paths_line" | wc -l | tr -d ' ')
# 0 runs and 4+ runs are different failures and must not share a message: 0 means
# the carve-out's paths line is gone or no longer names the fixture at all, 4+
# means a second entry was appended. Reporting the second wording for the first
# sends the reader looking for an entry that is not there.
if [[ "$drift_paths_runs" == "2" ]]; then
  pass "carve-out paths array holds exactly one entry"
elif [[ "$drift_paths_runs" == "0" ]]; then
  fail "no paths line in the generic-api-key rule names check-cloudflare-token-drift — the #7071 carve-out was removed or its path predicate was rewritten"
else
  fail "carve-out paths array must hold exactly 1 entry; got quote_runs=${drift_paths_runs} (2 == one entry) — a second path entry widens the exemption invisibly to T11"
fi
if grep -qF "'''^scripts/check-cloudflare-token-drift\\.test\\.sh\$'''" <<<"$drift_paths_line"; then
  pass "carve-out path entry is anchored ^...\$"
else
  fail "carve-out path entry must be exactly '^scripts/check-cloudflare-token-drift\\.test\\.sh\$' — gitleaks matches paths as a SEARCH, so unanchored, any parent dir carries the exemption (T11 row 4)"
fi

# The generic-api-key rule has exactly one `regexes` line — the carve-out's.
gak_regexes_line=$(grep '^  regexes = ' <<<"$gak_block" || true)
gak_regexes_count=$(grep -c '^  regexes = ' <<<"$gak_block" || true)
gak_regexes_runs=$(grep -o "'''" <<<"$gak_regexes_line" | wc -l | tr -d ' ')
if [[ "$gak_regexes_count" == "1" && "$gak_regexes_runs" == "2" ]]; then
  pass "carve-out regexes array holds exactly one entry"
else
  fail "expected 1 regexes line holding 1 entry in the generic-api-key rule; got lines=${gak_regexes_count} quote_runs=${gak_regexes_runs} (2 == one entry)"
fi
# Allowlist `regexes` match the captured SECRET. Unanchored, this value as a prefix of a
# longer CAPTURED TOKEN would silence it.
#
# Note the measured LIMIT of this anchor, spelled out at the entry in .gitleaks.toml: it
# bounds the captured token, not the credential on the line, so material appended after a
# non-[A-Za-z0-9_-] delimiter is still silenced. That residual is documented rather than
# guarded because the only mechanism that closes it — regexTarget = "line" — no-ops in
# `gitleaks git` diff mode (Line is null there), which is the mode CI's BASE..HEAD range
# scan runs, so adopting it would disable the carve-out entirely and redden the scan.
if grep -qE "^  regexes = \['''\^[a-f0-9]{64}\\\$'''\]$" <<<"$gak_regexes_line"; then
  pass "carve-out regex entry is a fully-anchored ^<64 hex>\$ literal"
else
  fail "carve-out regex entry must be a fully-anchored '^<64 hex>\$' literal — unanchored or widened, it silences any credential carrying the fixture value as a captured-token prefix (#6723 class)"
fi

echo "T12b: the doppler-cli-local-file rule stays path-only and no global allowlist covers it"
# Behavioural rows sample paths; they cannot see a content gate or an allowlist
# scoped to a directory no row samples. tomllib reads the real TOML, so a legacy
# [rules.allowlist], an inline allowlists=, a key placed before id or a '[' in a
# multi-line string cannot hide from it the way they hid from a text extractor.
# Like the other tomllib suites it needs python3 >= 3.11; under CI=true a missing
# tomllib is a FAIL, never a skip.
if ! command -v python3 >/dev/null 2>&1 || ! python3 -c 'import tomllib' >/dev/null 2>&1; then
  if [[ "${CI:-}" == "true" ]]; then
    fail "T12b needs python3 >= 3.11 (tomllib) and CI=true forbids skipping it"
  else
    echo "SKIP — $SUITE: T12b — python3 >= 3.11 (tomllib) not available"
    SKIPPED_ARMS+=("$SUITE: T12b")
    T12B_SKIPPED=1
  fi
else
  t12b_out=$(python3 - "$CONFIG" "$TRACKED_DIRS_FILE" "$DOPPLER_RULE" <<'PY'
import re, sys, tomllib, warnings

# A pattern Python only WARNS about (a POSIX class such as [[:alpha:]] reads as
# a "possible nested set") is an error here, so it cannot compile to something
# that silently matches nothing.
warnings.simplefilter("error")

cfg_path, dirs_path, rule_id = sys.argv[1], sys.argv[2], sys.argv[3]

def row(ok, msg):
    print(("ok" if ok else "bad") + "\t" + msg)

try:
    with open(cfg_path, "rb") as fh:
        cfg = tomllib.load(fh)
except (OSError, tomllib.TOMLDecodeError) as exc:
    row(False, f".gitleaks.toml does not parse as TOML ({exc})")
    sys.exit(0)

rules = [r for r in cfg.get("rules", []) if r.get("id") == rule_id]
row(len(rules) == 1, f"exactly one [[rules]] block has id {rule_id} (found {len(rules)})")
want = ["description", "id", "path", "tags"]
for r in rules:
    keys = sorted(r.keys())
    row(keys == want,
        f"{rule_id} key set is exactly {{id, description, path, tags}} (got {{{', '.join(keys)}}}) "
        "— no regex, keywords, entropy, secretGroup, allowlist or allowlists")

# Global allowlists: the legacy top-level [allowlist] table and every [[allowlists]]
# table. Python re only APPROXIMATES gitleaks' Go RE2: it is compiled with
# re.ASCII so \w, \d, \s and \b keep RE2's ASCII meaning, POSIX classes ([[:...:]])
# are refused outright, and anything Python cannot compile (or warns about) is a
# FAIL, never a skip. Residual divergence remains (RE2-only syntax such as \z or
# \pN, and Python-only constructs RE2 rejects), so T12c, which plants the files
# and asks gitleaks itself, is the authoritative check whenever the binary runs.
with open(dirs_path, encoding="utf-8") as fh:
    dirs = [""] + [ln.rstrip("\n") for ln in fh if ln.strip()]
probes = [f"{d}/{n}" if d else n for d in dirs for n in ("doppler.json", "doppler.env")]
tables = []
if isinstance(cfg.get("allowlist"), dict):
    tables.append(("[allowlist]", cfg["allowlist"]))
for i, t in enumerate(cfg.get("allowlists", []) or []):
    tables.append((f"[[allowlists]] #{i + 1}", t))
for name, table in tables:
    for pat in table.get("paths", []) or []:
        if "[[:" in pat:
            row(False, f"{name} paths entry {pat!r} uses a POSIX class, which Python re cannot judge")
            continue
        try:
            rx = re.compile(pat, re.ASCII)
        except Exception as exc:  # re.error, a promoted FutureWarning, or anything else
            row(False, f"{name} paths entry {pat!r} does not compile cleanly in Python re ({exc})")
            continue
        hits = [p for p in probes if rx.search(p)]
        row(not hits,
            f"{name} paths entry {pat!r} covers no doppler.json/doppler.env in {len(dirs)} directories"
            + (f" (covers {len(hits)}, e.g. {hits[0]})" if hits else ""))
PY
) || t12b_rc=$?
  t12b_rows=0
  while IFS=$'\t' read -r verdict msg; do
    [[ -z "$verdict" ]] && continue
    t12b_rows=$((t12b_rows + 1))
    if [[ "$verdict" == "ok" ]]; then pass "$msg"; else fail "$msg"; fi
  done <<<"$t12b_out"
  # Completeness (checker exit code and row count) is asserted in the floor
  # block at the end of the suite.
fi
# _ignore_lines_for_rule: reads .gitleaksignore bytes on stdin and prints each
# line gitleaks would honour for the rule, normalized. Mirrors gitleaks' own
# parse: a last line without a newline still counts, CR is dropped, leading
# whitespace is trimmed, a line is skipped only when the TRIMMED line starts
# with '#' (a '#' later in the line, even inside the path, does not comment it
# out), then ":<rule>:" is matched anywhere in it. Each normalization step has
# its own row below: the trailing trim covers blanks only, so a CR survives to
# the printed line unless the CR line removes it.
_ignore_lines_for_rule() {
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line//$'\r'/}"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:blank:]]}"}"
    if [[ -n "$line" && "$line" != '#'* && "$line" == *":${DOPPLER_RULE}:"* ]]; then
      printf '%s\n' "$line"
    fi
  done
  return 0
}
# The parser itself, driven by synthesized lines (none of them is a real
# fingerprint). Fields: want|feed|label|exact printed line|input. A count row
# passes only when the parser prints EXACTLY the expected normalized line, so
# dropping the CR strip, a trim or the no-newline read reds a named row. feed
# "nl" appends a newline (here-string); "raw" feeds the bytes as they are.
T12B_FP="cfg/doppler.json:${DOPPLER_RULE}:0"
for t12b_case in \
  "count|nl|trailing space|${T12B_FP}|${T12B_FP}   " \
  "count|nl|CRLF|${T12B_FP}|${T12B_FP}"$'\r' \
  "count|nl|'#' inside the path|a#b/doppler.json:${DOPPLER_RULE}:0|a#b/doppler.json:${DOPPLER_RULE}:0" \
  "count|nl|leading space|${T12B_FP}|   ${T12B_FP}" \
  "count|raw|no trailing newline|${T12B_FP}|${T12B_FP}" \
  "skip|nl|comment line||# ${T12B_FP}" \
  "skip|nl|indented comment line||   # ${T12B_FP}" \
  ; do
  t12b_want="${t12b_case%%|*}";   t12b_rest="${t12b_case#*|}"
  t12b_feed="${t12b_rest%%|*}";   t12b_rest="${t12b_rest#*|}"
  t12b_label="${t12b_rest%%|*}";  t12b_rest="${t12b_rest#*|}"
  t12b_exact="${t12b_rest%%|*}";  t12b_line="${t12b_rest#*|}"
  if [[ "$t12b_feed" == "raw" ]]; then
    t12b_got=$(printf '%s' "$t12b_line" | _ignore_lines_for_rule)
  else
    t12b_got=$(_ignore_lines_for_rule <<<"$t12b_line")
  fi
  if [[ "$t12b_got" == "$t12b_exact" ]]; then
    pass "T12b .gitleaksignore parser: a $t12b_label line is treated as gitleaks treats it ($t12b_want)"
  else
    fail "T12b .gitleaksignore parser: a $t12b_label line must be a $t12b_want printing exactly '${t12b_exact}' (got '$(printf '%q' "$t12b_got")') — it no longer mirrors gitleaks' parse"
  fi
done
doppler_ignore_lines=0
if [[ -f "$REPO_ROOT/.gitleaksignore" ]]; then
  doppler_ignore_lines=$(_ignore_lines_for_rule < "$REPO_ROOT/.gitleaksignore" | wc -l | tr -d ' ')
fi
if [[ "$doppler_ignore_lines" == "0" ]]; then
  pass ".gitleaksignore holds no $DOPPLER_RULE fingerprint"
else
  fail ".gitleaksignore names $DOPPLER_RULE ${doppler_ignore_lines} time(s) — a fingerprint without a commit SHA silences one path in every commit; remove the file from history; never fingerprint this rule"
fi

echo "T13: a tracked .gitignore ignores doppler.json and doppler.env in every directory"
# git check-ignore is the oracle git itself uses. Population: d/doppler.json and
# d/doppler.env for the root and every tracked directory d, plus one synthetic
# child of every directory holding a tracked .gitignore (a nested pattern such
# as !*/doppler.json governs subdirectories no tracked file sits in). One
# --stdin call answers all of them; -z keeps the parse exact; -n prints the
# misses too. A row passes only when a NON-negated pattern from a TRACKED
# .gitignore decides it (not .git/info/exclude, not a personal global ignore:
# core.excludesFile=/dev/null). Any tracked .gitignore may decide it, so a
# harmless nested *.json does not false-red.
TRACKED_GITIGNORES=$(git -C "$REPO_ROOT" -c core.quotePath=false ls-files -- .gitignore '*/.gitignore')
# Independent count of tracked .gitignore files (a different pathspec and query
# than the list above): the floor block uses it for T13's literal minimum and
# for the negation scan's read count.
T13_GITIGNORE_COUNT=$(git -C "$REPO_ROOT" ls-files -- '*.gitignore' | wc -l | tr -d ' ')
T13_PROBES="$TMP/t13-probes"
{
  printf '%s\n' "doppler.json" "doppler.env"
  awk '{ print $0 "/doppler.json"; print $0 "/doppler.env" }' "$TRACKED_DIRS_FILE"
  while IFS= read -r g; do
    [[ -z "$g" ]] && continue
    gd="${g%.gitignore}"
    printf '%s\n' "${gd}t13-probe-child/doppler.json" "${gd}t13-probe-child/doppler.env"
  done <<<"$TRACKED_GITIGNORES"
} > "$T13_PROBES"
# The last three catch a widened root entry whose text no longer names doppler
# (*.env, d*.json): they are then decided by the root source:line itself.
T13_NOT_IGNORED=(".doppler.yaml" "doppler.yaml" ".doppler.json" "doppler.json.bak" "dopplerXjson" "my-doppler.json" "my_doppler.json" "doppler.env.bak" ".doppler.env" "x.env" "d.json")
T13_EXPECTED=$(( $(wc -l < "$T13_PROBES" | tr -d ' ') + ${#T13_NOT_IGNORED[@]} ))
# _t13_probe <probe-list-file> <out-file> -> rc of git check-ignore (0/1 answer, >1 broken)
_t13_probe() {
  local rc=0
  tr '\n' '\0' < "$1" \
    | git -C "$REPO_ROOT" -c core.excludesFile=/dev/null check-ignore --no-index -v -n -z --stdin > "$2" 2>/dev/null \
    || rc=$?
  return "$rc"
}
t13_rc=0
T13_ROOT_JSON_DECIDER=""
T13_ROOT_ENV_DECIDER=""
_t13_probe "$T13_PROBES" "$TMP/t13-out" || t13_rc=$?
if [[ "$t13_rc" -gt 1 ]]; then
  fail "T13: git check-ignore exited $t13_rc — the oracle could not answer"
else
  t13_bad=0
  while IFS= read -r -d '' src && IFS= read -r -d '' ln && IFS= read -r -d '' pat && IFS= read -r -d '' path; do
    T13_VERDICTS=$((T13_VERDICTS + 1))
    # The source:line deciding the ROOT probes. The must-not arm below fails any
    # row decided by the same line, so widening the root entry (say to *.json)
    # reds even though the widened pattern no longer names doppler.
    if [[ -n "$src" && "$path" == "doppler.json" ]]; then T13_ROOT_JSON_DECIDER="$src:$ln"; fi
    if [[ -n "$src" && "$path" == "doppler.env" ]]; then T13_ROOT_ENV_DECIDER="$src:$ln"; fi
    why=""
    if [[ -z "$src" ]]; then
      why="no ignore pattern matches"
    elif [[ "$pat" == '!'* ]]; then
      why="the deciding pattern is negated ($src: $pat)"
    elif [[ $'\n'"$TRACKED_GITIGNORES"$'\n' != *$'\n'"$src"$'\n'* ]]; then
      why="decided by $src, which is not a tracked .gitignore"
    fi
    if [[ -n "$why" ]]; then
      t13_bad=$((t13_bad + 1))
      [[ "$t13_bad" -gt 10 ]] || fail "$path must be ignored by a non-negated tracked .gitignore pattern — $why"
    fi
  done < "$TMP/t13-out"
  if [[ "$t13_bad" -gt 10 ]]; then
    fail "T13: $((t13_bad - 10)) more probe(s) are not ignored by a non-negated tracked .gitignore pattern"
  elif [[ "$t13_bad" == "0" ]]; then
    pass "T13: all $T13_VERDICTS probe(s) over $TRACKED_DIR_COUNT tracked directories are ignored by a non-negated tracked .gitignore pattern"
  fi
fi
# Must NOT be ignored by the doppler entries. A row fails when the deciding
# pattern names doppler, or when it is the very source:line that decides the
# root doppler.json/doppler.env probes (a widened root entry). An unrelated
# future rule (say *.bak) on another line cannot false-red.
printf '%s\n' "${T13_NOT_IGNORED[@]}" > "$TMP/t13-not-probes"
t13_rc=0
_t13_probe "$TMP/t13-not-probes" "$TMP/t13-not-out" || t13_rc=$?
if [[ "$t13_rc" -gt 1 ]]; then
  fail "T13 (must-not-ignore): git check-ignore exited $t13_rc — the oracle could not answer"
else
  while IFS= read -r -d '' src && IFS= read -r -d '' ln && IFS= read -r -d '' pat && IFS= read -r -d '' path; do
    T13_VERDICTS=$((T13_VERDICTS + 1))
    if [[ -n "$src" && "$pat" != '!'* ]] \
       && { grep -qi doppler <<<"$pat" || [[ "$src:$ln" == "$T13_ROOT_JSON_DECIDER" || "$src:$ln" == "$T13_ROOT_ENV_DECIDER" ]]; }; then
      fail "$path must NOT be ignored by a doppler entry ($src:$ln: $pat) — the entry is wider than the basenames doppler.json/doppler.env"
    else
      pass "$path is not ignored by a doppler pattern"
    fi
  done < "$TMP/t13-not-out"
fi
# Negations. The probes above only reach directories that exist in the index
# (plus one synthetic child per .gitignore), so a negation aimed at an untracked
# subdirectory (!local/doppler.json, or a wildcard such as !local/*.json) slips
# past them. Two checks over every tracked .gitignore:
#  - static: no line negates a pattern naming doppler (any case);
#  - behavioural: for every negation line (leading '!'), probe doppler.json and
#    doppler.env in the directory it targets (the .gitignore's directory plus
#    the pattern's literal directory part, each glob segment replaced by "x")
#    with the same check-ignore oracle, and fail any probe left un-ignored.
# The scan's read count is pinned to an independent ls-files count, and the
# behavioural probe count to an independent `git grep` count of negation lines,
# in the floor block.
_negated_doppler_lines() { grep -inE '^[[:space:]]*!.*doppler' || true; }
if [[ -n "$(_negated_doppler_lines <<<'!local/doppler.json')" ]]; then
  pass "T13 negation scan flags a synthesized !local/doppler.json line"
else
  fail "T13 negation scan must flag a synthesized !local/doppler.json line — the matcher is broken, so the scan below proves nothing"
fi
# _negation_probe_dir <gitignore-dir-prefix> <negation-line> -> the probe dir
# ("" for the repository root), glob segments replaced by a literal "x".
_negation_probe_dir() {
  local pat="${2#!}" dir="" seg out="" segs=()
  pat="${pat%"${pat##*[![:blank:]]}"}"
  pat="${pat#/}"
  if [[ "$pat" == */ ]]; then dir="${pat%/}"; elif [[ "$pat" == */* ]]; then dir="${pat%/*}"; fi
  # read -a, not an unquoted expansion: a '*' segment must never pathname-expand.
  [[ -n "$dir" ]] && IFS=/ read -r -a segs <<<"$dir"
  for seg in "${segs[@]+"${segs[@]}"}"; do
    [[ -z "$seg" ]] && continue
    if [[ "$seg" == *[\*\?\[]* ]]; then seg="x"; fi
    out+="$seg/"
  done
  out="$1$out"
  printf '%s\n' "${out%/}"
}
t13_neg_dir_rows=0
for t13_case in "|!local/*.json|local" "infra/|!a/**/b/*.json|infra/a/x/b" "|!*.json|" "apps/|!/cfg/|apps/cfg"; do
  t13_gd="${t13_case%%|*}"; t13_rest="${t13_case#*|}"
  t13_got=$(_negation_probe_dir "$t13_gd" "${t13_rest%%|*}")
  if [[ "$t13_got" == "${t13_rest#*|}" ]]; then
    t13_neg_dir_rows=$((t13_neg_dir_rows + 1))
  else
    fail "T13 negation probe-dir derivation: '${t13_rest%%|*}' in '${t13_gd:-<root>}' must probe '${t13_rest#*|}' (got '$t13_got')"
  fi
done
if [[ "$t13_neg_dir_rows" == "4" ]]; then
  pass "T13 negation probe-dir derivation maps 4 synthesized negations to their target directories"
fi
t13_neg_hits=""
: > "$TMP/t13-neg-probes"
while IFS= read -r -d '' g; do
  t13_gi_read=$((t13_gi_read + 1))
  hit=$(_negated_doppler_lines < "$REPO_ROOT/$g")
  if [[ -n "$hit" ]]; then t13_neg_hits+="$g:$(head -n 1 <<<"$hit") "; fi
  gd="${g%.gitignore}"
  while IFS= read -r negl || [[ -n "$negl" ]]; do
    negl="${negl%$'\r'}"
    [[ "$negl" == '!'* ]] || continue
    nd=$(_negation_probe_dir "$gd" "$negl")
    printf '%s\n' "${nd:+$nd/}doppler.json" "${nd:+$nd/}doppler.env" >> "$TMP/t13-neg-probes"
  done < "$REPO_ROOT/$g"
done < <(git -C "$REPO_ROOT" -c core.quotePath=false ls-files -z -- '*.gitignore' '.gitignore')
# Independent source for the behavioural probe count (pinned in the floor block).
T13_NEG_LINES=$(git -C "$REPO_ROOT" grep -h -E '^!' -- '*.gitignore' | wc -l | tr -d ' ')
if [[ -z "$t13_neg_hits" ]]; then
  pass "T13: no tracked .gitignore line negates a doppler entry"
else
  fail "T13: tracked .gitignore line(s) negate a doppler entry: $t13_neg_hits— a negation re-includes the file somewhere the probes cannot reach"
fi
t13_rc=0
_t13_probe "$TMP/t13-neg-probes" "$TMP/t13-neg-out" || t13_rc=$?
if [[ "$t13_rc" -gt 1 ]]; then
  fail "T13 (negation probes): git check-ignore exited $t13_rc — the oracle could not answer"
else
  t13_neg_bad=""
  while IFS= read -r -d '' src && IFS= read -r -d '' ln && IFS= read -r -d '' pat && IFS= read -r -d '' path; do
    T13_NEG_VERDICTS=$((T13_NEG_VERDICTS + 1))
    if [[ -z "$src" || "$pat" == '!'* ]] \
       || [[ $'\n'"$TRACKED_GITIGNORES"$'\n' != *$'\n'"$src"$'\n'* ]]; then
      t13_neg_bad+="$path (${src:-no pattern}${src:+:$ln: $pat}) "
    fi
  done < "$TMP/t13-neg-out"
  if [[ -z "$t13_neg_bad" ]]; then
    pass "T13: doppler.json/doppler.env stay ignored in the $((T13_NEG_VERDICTS / 2)) director(ies) a tracked negation targets"
  else
    fail "T13: a tracked negation re-includes a local Doppler file: $(head -c 600 <<<"$t13_neg_bad")"
  fi
fi

# CI fail-on-skip contract, asserted against the epilogue's REAL BYTES. That
# contract is the only thing stopping the skipped arms from reading as green on a
# runner without gitleaks, and nothing asserted it — a refactor of the tail would
# drop it silently and the shard would stay green. Extracted between the markers
# and driven through a three-row truth table, so a mutation to the SHIPPED code
# (not a copy) reds.
_t_ci_contract() {
  local body rc
  body=$(awk '/^# >>> ci-contract-epilogue$/{f=1;next} /^# <<< ci-contract-epilogue$/{f=0} f' "${BASH_SOURCE[0]}")
  if [[ -z "${body//[[:space:]]/}" ]]; then
    fail "CI fail-on-skip contract — epilogue markers matched nothing — the extraction is broken, not the contract"
    return
  fi
  rc=0; ( set +e; eval 'SKIPPED_ARMS=(x); CI=true; PASS=1; FAIL=0'"
$body" ) >/dev/null 2>&1 || rc=$?
  if [[ "$rc" != 1 ]]; then fail "CI fail-on-skip contract — CI=true with skips did not exit 1"; return; fi
  rc=0; ( set +e; eval 'SKIPPED_ARMS=(x); unset CI; PASS=1; FAIL=0'"
$body" ) >/dev/null 2>&1 || rc=$?
  if [[ "$rc" == 1 ]]; then fail "CI fail-on-skip contract — a local skip (no CI) exited 1"; return; fi
  rc=0; ( set +e; eval 'SKIPPED_ARMS=(); CI=true; PASS=1; FAIL=0'"
$body" ) >/dev/null 2>&1 || rc=$?
  if [[ "$rc" == 1 ]]; then fail "CI fail-on-skip contract — CI=true with no skips exited 1"; return; fi
  pass "CI fail-on-skip contract (3-row truth table on the real epilogue)"
}
_t_ci_contract

# Verdict floors (R12). Reported by printf to stderr + exit 1, never through
# pass/fail: a row loop that stops reporting would otherwise leave nothing red.
# Each floor that compares a counter binds its threshold on the line directly
# above its `if`, so scripts/guard-vacuity-floor.test.sh can slice it out and
# prove it fires on its own. Every ${VAR:-default} form falls back to a value
# that FAILS its floor (t12b_rc -> 1, T13_NEG_LINES -> -1, HAVE_GITLEAKS -> 1)
# or is preceded by an explicit unset check (T12B_MIN_ROWS): an arm that never
# set its threshold is held to the floor, not let off.
#
# Literal T12 floor: 24 rows when it was written. Rows may be added, never
# removed, so the self-referential equality below cannot shrink with its lists.
T12_MIN_VERDICTS=24
t12_min=$(( ${HAVE_GITLEAKS:-1} == 1 ? T12_MIN_VERDICTS : 0 ))
if [[ "$T12_VERDICTS" -lt "$t12_min" ]]; then
  printf '[FATAL] assertion floor: T12 recorded only %s verdict(s); the literal floor is %s\n' "$T12_VERDICTS" "$t12_min" >&2
  exit 1
fi
if [[ -n "$T12_EXPECTED" && "$T12_VERDICTS" != "$T12_EXPECTED" ]]; then
  printf '[FATAL] assertion floor: T12 recorded %s verdict(s); its row lists define %s\n' "$T12_VERDICTS" "$T12_EXPECTED" >&2
  exit 1
fi
# At least one doppler.env must-fire row, checked by value, so dropping the
# .env rows cannot hide behind a rule narrowed back to doppler.json.
t12_env_rows=0
if [[ "$HAVE_GITLEAKS" == "1" ]]; then
  t12_env_rows=$(printf '%s\n' "${T12_FIRE[@]}" | { grep -ciE '(^|[/!])doppler\.env$' || true; })
fi
if [[ "$HAVE_GITLEAKS" == "1" && "$t12_env_rows" == "0" ]]; then
  printf '[FATAL] assertion floor: T12_FIRE holds no doppler.env row, so the .env half of the rule is untested\n' >&2
  exit 1
fi
# T12c: exactly its four rows whenever gitleaks ran, and a planted tree of at
# least doppler.json + doppler.env for the root and every tracked directory
# (TRACKED_DIR_COUNT is derived apart from the planted list).
T12C_WANT_VERDICTS=4
t12c_want=$(( ${HAVE_GITLEAKS:-1} == 1 ? T12C_WANT_VERDICTS : 0 ))
if [[ "$T12C_VERDICTS" -lt "$t12c_want" || "$T12C_VERDICTS" -gt "$t12c_want" ]]; then
  printf '[FATAL] assertion floor: T12c recorded %s verdict(s); it must record exactly %s\n' "$T12C_VERDICTS" "$t12c_want" >&2
  exit 1
fi
t12c_planted_min=$(( ${HAVE_GITLEAKS:-1} == 1 ? 2 * ${TRACKED_DIR_COUNT:-50} + 2 : 0 ))
if [[ "${T12C_PLANTED_N:-0}" -lt "$t12c_planted_min" ]]; then
  printf '[FATAL] assertion floor: T12c planted only %s file(s); 2 x %s tracked directories + 2 at the root is %s\n' "${T12C_PLANTED_N:-0}" "${TRACKED_DIR_COUNT:-50}" "$t12c_planted_min" >&2
  exit 1
fi
# T12b completeness: the tomllib checker exited 0 and reported at least its
# literal row count. The threshold must be set; an unset one is a red, not a 0.
if [[ -z "${T12B_MIN_ROWS:-}" ]]; then
  printf '[FATAL] assertion floor: T12B_MIN_ROWS is unset, so the T12b completeness floor has no threshold\n' >&2
  exit 1
fi
t12b_min=$(( ${T12B_SKIPPED:-0} == 1 ? 0 : ${T12B_MIN_ROWS:-1} ))
t12b_status="${t12b_rc:-1}"
if [[ "$t12b_rows" -lt "$t12b_min" || "$t12b_status" != "0" ]]; then
  printf '[FATAL] assertion floor: the T12b checker exited %s after only %s row(s) (floor %s), so the check did not run to completion\n' "$t12b_status" "$t12b_rows" "$t12b_min" >&2
  exit 1
fi
if [[ -n "$T13_EXPECTED" && "$T13_VERDICTS" != "$T13_EXPECTED" ]]; then
  printf '[FATAL] assertion floor: T13 recorded %s verdict(s); its probe lists define %s\n' "$T13_VERDICTS" "$T13_EXPECTED" >&2
  exit 1
fi
# T13 minimum from sources independent of the probe list it iterates: two
# probes per tracked directory, two at the root, two per tracked .gitignore
# (the synthetic child), and the literal must-not row count (11 when written).
T13_NOT_MIN_ROWS=11
t13_min=$(( 2 * ${TRACKED_DIR_COUNT:-50} + 2 + 2 * ${T13_GITIGNORE_COUNT:-2} + T13_NOT_MIN_ROWS ))
if [[ "$T13_VERDICTS" -lt "$t13_min" ]]; then
  printf '[FATAL] assertion floor: T13 recorded only %s verdict(s); its independent minimum is %s\n' "$T13_VERDICTS" "$t13_min" >&2
  exit 1
fi
# The negation scan read every tracked .gitignore (independent ls-files count),
# and there is more than one, so a narrowed pathspec reds.
t13_gi_want="${T13_GITIGNORE_COUNT:-2}"
if [[ "$t13_gi_read" -le 1 || "$t13_gi_read" != "$t13_gi_want" ]]; then
  printf '[FATAL] assertion floor: the T13 negation scan read %s tracked .gitignore file(s); ls-files counts %s (and must count more than 1)\n' "$t13_gi_read" "$t13_gi_want" >&2
  exit 1
fi
# Two behavioural negation probes per negation line, counted apart by git grep.
t13_neg_want=$(( 2 * ${T13_NEG_LINES:--1} ))
if [[ "$T13_NEG_VERDICTS" -lt "$t13_neg_want" || "$T13_NEG_VERDICTS" -gt "$t13_neg_want" ]]; then
  printf '[FATAL] assertion floor: T13 recorded %s negation-probe verdict(s); 2 per tracked negation line is %s\n' "$T13_NEG_VERDICTS" "$t13_neg_want" >&2
  exit 1
fi
if [[ "$TRACKED_DIR_COUNT" -lt 50 ]]; then
  printf '[FATAL] assertion floor: the tracked-directory population for T12c/T12b/T13 is only %s (< 50), so their sweeps are near-vacuous\n' "$TRACKED_DIR_COUNT" >&2
  exit 1
fi

echo ""
echo "=== Results: $PASS/$((PASS + FAIL)) passed, $FAIL failed, ${#SKIPPED_ARMS[@]} arm(s) skipped ==="
# >>> ci-contract-epilogue
if [[ "${#SKIPPED_ARMS[@]}" -gt 0 ]]; then
  echo "Skipped arms (gitleaks not runnable):"
  printf '  - %s\n' "${SKIPPED_ARMS[@]}"
  if [[ "${CI:-}" == "true" ]]; then
    echo "FAIL: ${#SKIPPED_ARMS[@]} arm(s) skipped under CI=true — CI installs the pinned gitleaks 8.24.2, so every arm above must run there."
    exit 1
  fi
fi
# <<< ci-contract-epilogue
if [[ "$FAIL" -gt 0 ]]; then exit 1; fi
