#!/usr/bin/env bash
# Sweep open `follow-through` issues, parse the soleur:followthrough
# directive in their bodies, and run the referenced verification script
# when the earliest-check timestamp has passed. Close the issue with a
# PASS comment on script exit 0; comment FAIL and leave open on exit 1;
# comment ACTION REQUIRED and leave open on exit 5 (notify-only: a human should
# look; it NEVER closes, and on an already-closed issue it comments without
# reopening; an open tracker is commented on at every sweep until the label is
# removed); comment TRANSIENT and leave open on any other exit (2 reads NOT YET,
# 3 CANNOT ESTABLISH).
#
# Convention: knowledge-base/engineering/operations/runbooks/followthrough-convention.md
#
# Required env:
#   GH_TOKEN  — GitHub token with issues:write
#
# Optional env:
#   GH_REPO   — repo (defaults to current)
#   DRY_RUN   — set to 1 to skip close/comment, only print actions
#
# All other env vars listed in the directive's `secrets=` clause are
# expected to be present in the calling environment (the workflow YAML
# is responsible for selectively exposing them).

set -euo pipefail

# Refuse unconditionally, not behind a `${VAR:+x}` hatch: the forwarded-secret
# set is determined at RUNTIME by each issue's `secrets=` clause, so no literal
# name exists for a hatch to test and it would be open by construction.
# Measured -- the pre-S2 invocation (`env -i PATH=... NAME=<value> ... "$script"`)
# traced as
#   ++ env -i PATH=... SENTRY_ACTIONS_RO_TOKEN=<value> scripts/followthroughs/<probe>
# putting every secret this sweeper forwards onto one line, which then reaches a
# public issue comment. The hop is now a name-only launcher (FT_LAUNCHER below), so
# the traced line carries the NAMES, but the refusal stays: the launcher's environment
# (the export that precedes it) is still the credential channel, and a traced `export`
# or substitution around it is one edit from a leak. To debug a probe, trace the probe
# itself: xtrace is not inherited across this child invocation (the launcher rebuilds
# the environment from scratch), so tracing the sweeper never showed the probe's
# execution anyway.
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script forwards live credentials and -x would print them (see #7797)\n' >&2; exit 78 ;;
esac

REPO="${GH_REPO:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}"
DRY_RUN="${DRY_RUN:-0}"
SCRIPTS_ROOT="scripts/followthroughs"

# --- Closed-set (reopen path) bounds, #6698 ---------------------------------
# How far back to look for prematurely-closed follow-throughs. Bounded so the
# closed query stays cheap and the sweeper does not re-litigate ancient history.
CLOSED_LOOKBACK_DAYS="${CLOSED_LOOKBACK_DAYS:-14}"
# Validate before it reaches `date -d`, which accepts natural language ("next
# friday", "-1 year") and would silently produce a nonsense window.
if ! [[ "$CLOSED_LOOKBACK_DAYS" =~ ^[0-9]+$ ]] || (( CLOSED_LOOKBACK_DAYS < 1 )); then
  printf '::error::CLOSED_LOOKBACK_DAYS must be a positive integer (got %q)\n' "$CLOSED_LOOKBACK_DAYS" >&2
  exit 2
fi
# Per-probe wall-clock cap, in seconds (CTO ruling 2026-10-29, Ref #11215). One slow probe used to be
# able to eat the whole job: runs 40776246270, 40702857885 and 40587723911 were cancelled at the
# 15-minute job ceiling with four probes (the #9728 draft-light soak, pr-battery-gate-saving-9323,
# ci-push-dedupe-soak-9512, bearer-curl-s4-first-runs-9905) taking 1.5-5 minutes EACH. A probe that
# outlives this cap is killed and reported as CANNOT ESTABLISH (exit 3) with its script name logged,
# so the sweep reaches the trackers behind it. Validated before use: `timeout 0` DISABLES the cap and
# `timeout abc` errors out of the hop with rc 125, which would read as a probe verdict.
FT_PROBE_TIMEOUT="${FT_PROBE_TIMEOUT:-300}"
if ! [[ "$FT_PROBE_TIMEOUT" =~ ^[0-9]+$ ]] || (( FT_PROBE_TIMEOUT < 1 )); then
  printf '::error::FT_PROBE_TIMEOUT must be a positive integer number of seconds (got %q)\n' "$FT_PROBE_TIMEOUT" >&2
  exit 2
fi
# Its OWN limit. Deliberately NOT achieved by widening the open query to
# `--state all`: that shares one 50-item budget between the two sets, so a burst
# of closed issues would silently starve the open set the sweeper's primary job
# depends on.
CLOSED_LIMIT="${CLOSED_LIMIT:-30}"
# Stateless reopen bound — see closed_precheck. After this many sweeper reopens
# the issue needs a human, not another automated reopen.
REOPEN_MAX="${REOPEN_MAX:-3}"

now_epoch=$(date -u +%s)

# --- Deploy-channel partition (#9294 PR-B, CTO ruling D-1) -----------------
# FT_ARM selects which side of the partition this invocation serves:
#   sweep           (default) skips every tracker whose `secrets=` names a trio
#                   member — the legacy arm no longer carries the trio.
#   deploy-channel  serves ONLY trackers whose `secrets=` is a non-empty subset
#                   of the trio set — the only arm bound to the main-only
#                   deploy-channel environment whose loader exports them.
# The trio set itself is derived HERE from the `@stems` record of
# tests/scripts/trio-baseline.tsv — single-sourced, so neither this script nor
# the workflow file re-names the family. The parse is fail-closed on BOTH
# arms: exactly one `^@stems` record, comma-separated names each matching
# `^[A-Z][A-Z0-9_]*$`, no duplicates — anything else exits non-zero.
FT_ARM="${FT_ARM:-sweep}"

TRIO_BASELINE_TSV="${TRIO_BASELINE_TSV:-tests/scripts/trio-baseline.tsv}"
declare -A TRIO_SET=()
load_trio_set() {
  local LC_ALL=C
  local _stems_count
  _stems_count=$(awk '$1 == "@stems" { n++ } END { print n + 0 }' "$TRIO_BASELINE_TSV" 2>/dev/null || echo 0)
  if [[ "$_stems_count" != "1" ]]; then
    printf '::error::sweep-followthroughs: %s must carry exactly one @stems record (found %s) — the deploy-channel partition refuses to open\n' "$TRIO_BASELINE_TSV" "$_stems_count" >&2
    exit 2
  fi
  local _stems_csv _stem_count=0 _stem
  _stems_csv=$(awk '$1 == "@stems" { print $2; exit }' "$TRIO_BASELINE_TSV")
  local -a _stems_names=()
  IFS=',' read -r -a _stems_names <<<"$_stems_csv"
  for _stem in "${_stems_names[@]}"; do
    _stem="${_stem//[[:space:]]/}"
    if ! [[ "$_stem" =~ ^[A-Z][A-Z0-9_]*$ ]]; then
      printf '::error::sweep-followthroughs: @stems name %q in %s is malformed (want ^[A-Z][A-Z0-9_]*$) — refusing to partition open\n' "$_stem" "$TRIO_BASELINE_TSV" >&2
      exit 2
    fi
    if [[ -n "${TRIO_SET[$_stem]+x}" ]]; then
      printf '::error::sweep-followthroughs: @stems name %q is duplicated in %s — refusing to partition open\n' "$_stem" "$TRIO_BASELINE_TSV" >&2
      exit 2
    fi
    TRIO_SET["$_stem"]=1
    _stem_count=$((_stem_count + 1))
  done
  if (( _stem_count < 1 )); then
    printf '::error::sweep-followthroughs: the @stems record in %s names no credentials — refusing to partition open\n' "$TRIO_BASELINE_TSV" >&2
    exit 2
  fi
}
# Partition counters, read by the run-level verdict tail. SKIPPED counts
# partition-skips on either arm; HOMELESS counts trackers whose secrets= mixes
# trio and non-trio names (skipped by BOTH arms); DECLARED/RAN are the
# deploy-channel coverage accounting (open-mode claims vs probes executed).
PARTITION_SKIPPED=0
PARTITION_HOMELESS=0
TRIO_DECLARED=0
TRIO_RAN=0
SCRIPT_REFUSAL=0

log()  { printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }
fail() { printf '[%s] ERROR: %s\n' "$(date -u +%H:%M:%S)" "$*" >&2; }

# The probe launcher (argv-bearer sweep S2, D6), run as `python3 -I -c "$FT_LAUNCHER" SCRIPT EARLIEST NAME...`.
# It rebuilds EXACTLY the environment the old `env -i PATH=<FHS default> HOME=.. NAME=value.. SOLEUR_FT_EARLIEST=..`
# built -- nothing else survives -- reading each NAME's value from its OWN environment and execve()ing the
# probe. The values are never an argument of any process. Written without single quotes (it lives in one).
#  * `-I` ignores PYTHON* variables and the user site, so the interpreter cannot be steered by the
#    forwarded environment; `os.environb` is bytes, so a non-UTF-8 value cannot raise.
#  * Python ignores SIGPIPE and SIGXFSZ, and an ignored signal SURVIVES exec: restore both so the probe
#    sees the disposition `env` would have handed it (a probe piping into a closed reader must die, not spin).
#  * A name missing from the environment is a hard stop (126), not a silent skip: the sweeper validated
#    and exported it a moment ago, so absence means the hop is broken and the probe must not run half-armed.
#  * An exec failure maps to the codes `env` used (127 not found, 126 otherwise) so the sweeper reads the
#    same TRANSIENT verdict it always did and no Python traceback reaches a public tracker comment.
#  * ANY other exception (BaseException, minus the launcher own SystemExit) also exits 126 with the
#    exception TYPE only, never its value or a traceback: an escaped exception exits 1, and on the
#    closed set rc 1 means "verification FAILED -> reopen the tracker".
#  * Edge cases where the launcher DELIBERATELY DIFFERS from `env` (measured, coreutils 9.11), pinned by
#    rows S2D-7: a probe with no shebang fails execve with ENOEXEC (126, no shell fallback) whereas
#    `env -i ./noshebang` falls back to /bin/sh and exits 0; execve does NO PATH search whereas `env`
#    searches PATH for a slash-less name (the launcher exits 127); an unset HOME is a missing
#    forwarded name (126). Neither difference is reachable: row S2D-10 pins a shebang and the exec bit
#    on every committed probe, and every probe path is the canonical scripts/followthroughs/<name>
#    (contains a slash) after the realpath check in run_one.
FT_LAUNCHER='import os, signal, sys
def run():
    script, earliest, names = sys.argv[1], sys.argv[2], sys.argv[3:]
    src = os.environb
    env = {b"PATH": b"/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"}
    for n in names:
        k = os.fsencode(n)
        if k not in src:
            sys.stderr.write("launcher: forwarded name %s is not in the sweeper environment\n" % n)
            sys.exit(126)
        env[k] = src[k]
    env[b"SOLEUR_FT_EARLIEST"] = os.fsencode(earliest)
    for s in (signal.SIGPIPE, signal.SIGXFSZ):
        signal.signal(s, signal.SIG_DFL)
    os.execve(script, [script], env)
try:
    run()
except SystemExit:
    raise
except OSError as e:
    sys.stderr.write("launcher: cannot exec %s: %s\n" % (sys.argv[1], e.strerror))
    sys.exit(127 if e.errno == 2 else 126)
except BaseException as e:
    sys.stderr.write("launcher: internal failure before exec (%s)\n" % type(e).__name__)
    sys.exit(126)
'

# Parse a single directive from an issue body. Stdin = body text.
# Writes lines: `KEY VALUE` for script/earliest/secrets, or nothing if no
# directive is present. Multiple directives in one body → only the FIRST
# is honored; the parser emits a synthetic `__sweeper_meta__
# multi_directive_count <N>` line so the bash caller can log a warning.
# The `__sweeper_meta__` key shape is a private contract with run_one;
# future directive fields MUST NOT use that name.
#
# Fenced markdown code blocks (lines starting with three backticks, the
# canonical GitHub-flavored markdown form) are skipped wholesale. This
# closes the residual where a directive copy-pasted into a ```html``` fence
# at column 1 would otherwise satisfy the anchored start-range regex.
# Guard 3 (#7946): is this `secrets=` token a name the sweeper may forward? Two checks,
# both BEFORE any `${!name}` expansion (an author-controlled subscript would otherwise
# be evaluated -- see the loop in run_one). `LC_ALL=C` pins the bracket range: under a
# non-C collation `[A-Z]` admits lowercase letters, so `path` would pass as an identifier.
# The denylist refuses names whose forwarding would change how `env -i` runs the probe
# (PATH/HOME are pinned by the sweeper itself; the rest are read by bash before the
# script's first line) and the exported-function encoding.
# Prints nothing; exit 0 = forwardable, 1 = malformed, 2 = reserved.
valid_secret_name() {
  local LC_ALL=C
  local name="$1"
  [[ "$name" =~ ^[A-Z][A-Z0-9_]*$ ]] || return 1
  case "$name" in
    PATH|HOME|IFS|BASH_ENV|ENV|SHELLOPTS|BASHOPTS|PS4|CDPATH|LD_*|BASH_FUNC_*) return 2 ;;
    # The sweeper's own channel to the probe (SOLEUR_FT_EARLIEST below; SOLEUR_FT_WINDOW and
    # SOLEUR_FT_LIMIT are read by probes as operator overrides). A directive must not be able to
    # name one in `secrets=`: forwarding is last-assignment-wins, so a directive-supplied copy
    # placed after ours would hand the probe a horizon the sweeper did not gate on -- which is
    # the whole defect this channel closes. Reserved, so the attempt is REFUSED loudly instead.
    SOLEUR_FT_*) return 2 ;;
  esac
  return 0
}

# A directive token that FAILED validation is author-controlled bytes. It is quoted into
# the tracker comment only through this: every byte outside a small safe class becomes
# `?`, and the result is capped, so a crafted token cannot close the backtick span,
# open an HTML comment (the directive grammar) or pad the comment.
sanitize_name_for_comment() {
  printf '%s' "$1" | tr -c 'A-Za-z0-9_.-' '?' | head -c 64
}

# FENCE PREDICATE (#7490). `/^[ ]?[ ]?[ ]?(```|~~~)/` is CommonMark's "up to three leading
# spaces", spelled without an interval expression. The safe spelling is NOT a repair for a live
# break: measured 2026-09-18 against mawk 1.3.4 (the ubuntu-24.04 dialect, built from source
# because neither mawk nor a container was available locally), BOTH spellings return
# fenced_seen=1 on a 3-space-indented fence, and a line whose literal bytes are ` {0,3}``` ` is
# NOT matched by the interval form -- so mawk honours intervals and the "silently matches the
# literal bytes" failure is unreachable on today's runner. What the safe form buys is
# independence from that version fact (mawk gained intervals in 1.3.4; 1.3.3 did not), and it
# is this repo's standing convention -- `scripts/followthroughs/zot-last-err-redact-7500.sh`
# states it verbatim and `git grep -nE "awk.*\{[0-9],[0-9]\}" -- scripts/ .claude/hooks/`
# returns zero hits. `[[:space:]]` is banned here for the same reason.
#
# FENCE LENGTH IS TRACKED because a fence closes only on a run of the SAME character at least
# as long as the opener; a shorter run, or the other character, is content. Without that, a
# four-backtick block quoting a three-backtick example toggles `fence` on its inner line and
# every subsequent classification inverts.
#
# THE DIRECTIVE ANCHOR STAYS COLUMN-0 (`/^<!-- *soleur:followthrough/`) because that is what
# run_one honours. Widening it here would make a body the sweeper skips look enrolled.
parse_directive() {
  awk '
    BEGIN { in_dir = 0; seen = 0; closing = 0; fence = 0; fence_ch = ""; fence_len = 0; fenced_seen = 0; dir_fence = 0 }
    { sub(/\r$/, "") }  # a CRLF body (web-editor paste) must not leave `\r` glued to the last token
    # A FENCE CANNOT OPEN INSIDE AN UNTERMINATED DIRECTIVE. `<!-- ... -->` is an HTML comment;
    # its continuation lines are directive content, not markdown. Without this guard a stray
    # ``` between `script=` and `earliest=` in the canonical MULTI-LINE body -- the shape
    # `plugins/soleur/skills/ship/SKILL.md` emits and `plugins/soleur/test/fixtures/
    # followthrough-directive/expected-issue-body.md` pins -- toggles `fence`, and the
    # `fence { next }` below then swallows `earliest=` AND the closing `-->`. The directive is
    # still honoured on its surviving `script=`, `earliest` renders through `${earliest:-now}`,
    # the soak gate is skipped, and the tracker CLOSES PASS ON DAY 0. Measured 2026-09-18
    # against the shipped sweeper with a matched control: the identical body without the stray
    # fence line correctly reports `earliest=2099-01-01T00:00:00Z not yet reached -- skipping`.
    # The anomaly is counted and reported rather than swallowed: the directive now parses
    # correctly, but the body is still malformed and the author should be told.
    in_dir && /^[ ]?[ ]?[ ]?(```|~~~)/ { dir_fence++; next }
    /^[ ]?[ ]?[ ]?(```|~~~)/ {
      fl = $0
      sub(/^[ ]+/, "", fl)
      fc = substr(fl, 1, 1)
      fn = 0
      while (substr(fl, fn + 1, 1) == fc) fn++
      if (!fence) { fence = 1; fence_ch = fc; fence_len = fn; next }
      if (fc == fence_ch && fn >= fence_len) { fence = 0; fence_ch = ""; fence_len = 0; next }
      next
    }
    # The increment sits on the DIRECTIVE line inside a fence, never on the delimiter: 19 of
    # the 56 open trackers carry a fence and no directive, and a delimiter-keyed counter would
    # report every one of them as fenced-only.
    fence && /^<!-- *soleur:followthrough/ { fenced_seen++ }
    fence { next }
    /^<!-- *soleur:followthrough/ {
      seen++
      if (seen == 1) in_dir = 1
    }
    # End-of-directive check MUST run BEFORE the in_dir body block, because
    # the body block gsub(/-->/, "") strips the closing marker from $0 in
    # place, which would prevent /-->/ from matching on the same line. Set
    # a flag here, apply it in a post-body block.
    /-->/ && in_dir {
      closing = 1
    }
    in_dir {
      gsub(/^<!-- *soleur:followthrough/, "")
      gsub(/-->/, "")
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^script=/)   { sub(/^script=/, "", $i);   print "script "   $i }
        if ($i ~ /^earliest=/) { sub(/^earliest=/, "", $i); print "earliest " $i }
        if ($i ~ /^secrets=/)  { sub(/^secrets=/, "", $i);  print "secrets "  $i }
        if ($i ~ /^autoclose=/) { sub(/^autoclose=/, "", $i); print "autoclose " $i }
      }
    }
    closing { in_dir = 0; closing = 0 }
    END {
      if (seen > 1) print "__sweeper_meta__ multi_directive_count " seen
      # Only when NO directive was honoured: a fenced EXAMPLE beside a real directive is the
      # documented authoring shape and must stay silent.
      if (seen == 0 && fenced_seen > 0) print "__sweeper_meta__ fenced_directive_count " fenced_seen
      if (fence) print "__sweeper_meta__ fence_unbalanced 1"
      if (dir_fence > 0) print "__sweeper_meta__ directive_fence_interrupted " dir_fence
    }
  '
}

iso_to_epoch() {
  # GNU date; portable enough for ubuntu-latest runner. Empty stdin → 0.
  local iso="$1"
  [[ -z "$iso" ]] && { echo 0; return; }
  date -u -d "$iso" +%s 2>/dev/null || echo 0
}

# Marker embedded in every sweeper-authored reopen comment. Counting these
# bounds the reopen loop WITHOUT any persistent state — the script is stateless
# and runs its verification under `env -i`, so an in-process counter cannot
# survive between sweeps. GitHub's own comment history is the state.
# The containment, as a NAMED UNIT so it can be driven directly. It shipped as
# an inline pipeline inside run_one, which `DRY_RUN` returns before reaching --
# so the security control had zero test coverage while the numeric constant
# beside it had three assertions.
#
# Reads $1, writes the sanitized text. Three neutralisations, each keyed on a
# marker this file actually reads back:
#   * `<!--`  -- the reopen marker's opening lexeme, and the directive grammar.
#   * a run of five or more backticks -- collapsed to four, so no output line
#     can close the five-backtick fence the bodies below open.
#   * the PASS heading's prefix -- `closed_precheck` matches it with
#     `startswith`, so probe output is inert only POSITIONALLY today. A later
#     relaxation to `contains` (the same jq expression already uses `contains`
#     four lines down) would make it forgeable by any probe's stdout, and the
#     other two rules would not catch it.
sanitize_probe_output() {
  printf '%s' "$1" \
    | sed -e 's/<!--/<!- -/g' \
          -e 's/`\{5,\}/````/g' \
          -e 's/### Sweeper run:/### Sweeper-run:/g' \
          -e 's/### Sweeper reopen:/### Sweeper-reopen:/g'
}

readonly SWEEPER_REOPEN_MARKER="<!-- soleur:sweeper-reopen -->"
# The PASS block the sweeper writes when it closes an issue itself.
readonly SWEEPER_PASS_HEADING="### Sweeper run: PASS"

# Decide whether a CLOSED follow-through issue is a reopen candidate.
# Returns 0 to proceed, 1 to skip. Runs BEFORE the verification script so a
# skipped issue costs one cheap read instead of a full script execution.
closed_precheck() {
  local issue_num="$1"
  local comments_json rc=0
  # ‼️ stderr is captured SEPARATELY, not folded in with `2>&1`. gh writes
  # routine noise to stderr while exiting 0 (e.g. its own "A new release of gh
  # is available" notice); folding that into the JSON makes every jq below
  # parse-fail. Because run_one is invoked as `run_one … || fail` and this
  # function under `if !`, errexit is suppressed throughout — so an empty
  # `reopens` would satisfy `0 >= REOPEN_MAX` as false and PROCEED, defeating
  # both the cap and the PASS guard simultaneously in a function whose whole
  # contract is to fail closed.
  local err_file
  err_file=$(mktemp -t followthrough-gh-err.XXXXXXXX)
  comments_json=$(gh issue view "$issue_num" --repo "$REPO" --json comments 2>"$err_file") || rc=$?
  rm -f "$err_file"
  if (( rc != 0 )); then
    # FAIL-CLOSED. Without the comment history we can neither bound the reopen
    # loop nor tell our own PASS closure apart from someone else's — reopening
    # blind is how this becomes a daily flapping loop.
    fail "issue #$issue_num: could not read comments (rc=$rc) — skipping closed-set evaluation"
    return 1
  fi
  # Fail closed on unparseable JSON too — same reasoning as a non-zero exit.
  if ! printf '%s' "$comments_json" | jq -e '.comments' >/dev/null 2>&1; then
    fail "issue #$issue_num: comment payload is not parseable JSON — skipping closed-set evaluation"
    return 1
  fi

  # Do not re-litigate a closure the sweeper itself justified. This is
  # EVIDENCE-based, not ACTOR-based: it still catches a premature close by any
  # actor (operator, agent, a `Closes #N` in prose, or the sweeper on a
  # different day), while leaving the sweeper's own PASS alone. Without it,
  # every correctly-closed issue would be re-verified daily for the whole
  # recency window and reopened the moment its condition regressed — one
  # follow-through would silently become a permanent monitor.
  #
  # ‼️ Scan ALL comments, not just `.comments[-1]`. A positional check is
  # defeated by any single trailing comment from anyone — an operator note, the
  # triage bot, a linked-discussion reply — which silently re-arms daily
  # re-verification on exactly the issues humans have touched.
  #
  # ‼️ ACTOR + EVIDENCE, not evidence alone. The reasoning above is right that the check must not
  # be actor-based in the sense of "who closed the issue" — a premature close by ANY actor must
  # still be re-verified. But the EVIDENCE it keys on has to be unforgeable, and on a PUBLIC repo
  # a body prefix is not: any GitHub user can post a comment starting `### Sweeper run: PASS` on
  # any of the ~100 follow-through issues and permanently disable re-verification for it. That is
  # the second half of #7448 — a forged probe verdict closes the issue, and the sweeper's own PASS
  # block then stops the reopen path from ever re-litigating it, laundering the forgery into the
  # evidence trail. Requiring the comment to be authored by the workflow actor keeps the
  # evidence-based intent and makes the evidence authentic.
  #
  # EXACT logins, not a `^github-actions` prefix. A prefix would also admit a user-registered
  # login such as `github-actions-evil`, which is a valid GitHub username shape — reintroducing
  # the forgery through the control meant to stop it. Both renderings are listed because the two
  # API surfaces disagree and either could reach this code: GraphQL (`gh --json comments`, what
  # this script uses) reports `github-actions`; REST reports `github-actions[bot]`. Measured on
  # #7296 today, both forms, same comment.
  local sweeper_passes
  sweeper_passes=$(printf '%s' "$comments_json" \
    | jq --arg h "$SWEEPER_PASS_HEADING" '[.comments[]
        | select((.author.login // "") as $l
                 | $l == "github-actions" or $l == "github-actions[bot]")
        | select(.body | startswith($h))] | length')
  if (( sweeper_passes > 0 )); then
    log "issue #$issue_num: carries the sweeper's own PASS block — not re-litigating"
    return 1
  fi

  # Same actor gate as the PASS guard above, and for the same reason. The marker is an INVISIBLE
  # HTML comment and the cap is 3, so without this any GitHub user posts three innocuous-looking
  # comments each secretly carrying it and the sweeper permanently refuses to reopen that issue —
  # the outcome this whole change exists to prevent, by a stealthier route than a forged verdict.
  local reopens
  reopens=$(printf '%s' "$comments_json" \
    | jq --arg m "$SWEEPER_REOPEN_MARKER" '[.comments[]
        | select((.author.login // "") as $l
                 | $l == "github-actions" or $l == "github-actions[bot]")
        | select(.body | contains($m))] | length')
  if (( reopens >= REOPEN_MAX )); then
    # ::error:: rather than a bare log: this is the give-up branch. Past the cap
    # the sweeper permanently abandons a still-failing verification, and a plain
    # stdout line in a green workflow run is read by nobody.
    printf '::error::sweeper reopen cap reached for issue #%s (%sx, cap=%s) — verification still fails and no further reopen will be attempted; needs a human\n' \
      "$issue_num" "$reopens" "$REOPEN_MAX"
    return 1
  fi
  return 0
}

run_one() {
  local issue_num="$1"
  local body="$2"
  # "open"  — the close path: PASS closes the issue.
  # "closed" — the reopen path: FAIL reopens it. A prematurely-closed
  #            follow-through is otherwise invisible to the sweeper forever,
  #            because it only ever listed `--state open`.
  local mode="${3:-open}"

  local script earliest secrets autoclose
  local fenced_count=0
  local fence_unbalanced=0
  local dir_fence_interrupted=0
  while read -r key val; do
    # First-wins, not last-wins: a directive line containing multiple
    # `script=`/`earliest=`/`secrets=` tokens (e.g.,
    # `<!-- soleur:followthrough script=a.sh script=b.sh -->`) emits one
    # KEY VALUE line per matching field in the awk for-loop. Without the
    # `-z` guard the bash loop would take the LAST value, which is the
    # same multi-directive bypass that Gap 2 closed across directives.
    case "$key" in
      script)   [[ -z "${script:-}" ]]   && script="$val" ;;
      earliest) [[ -z "${earliest:-}" ]] && earliest="$val" ;;
      secrets)  [[ -z "${secrets:-}" ]]  && secrets="$val" ;;
      autoclose) [[ -z "${autoclose:-}" ]] && autoclose="$val" ;;
      __sweeper_meta__)
        # val shape: "<meta_kind> <args>". Decode whitespace-tolerantly via
        # `read` so a future parser-side reformat does not silently break
        # the consumer; fallthrough log fires for unknown meta_kind so an
        # additive parser change cannot quietly no-op here.
        local meta_kind meta_args
        read -r meta_kind meta_args <<<"$val"
        case "$meta_kind" in
          multi_directive_count)
            log "issue #$issue_num: multi-directive body: $meta_args directives found, honoring first only"
            ;;
          fenced_directive_count)
            fenced_count="$meta_args"
            ;;
          fence_unbalanced)
            fence_unbalanced=1
            ;;
          directive_fence_interrupted)
            dir_fence_interrupted="$meta_args"
            ;;
          *)
            log "issue #$issue_num: unknown __sweeper_meta__ kind '$meta_kind' (val='$val') — ignoring"
            ;;
        esac
        ;;
    esac
  done < <(printf '%s' "$body" | parse_directive)

  # autoclose= directive attribute (escalated-panel consensus, PR #15103 review):
  # optional, default auto — every existing tracker keeps current behavior.
  # never = the sweeper posts the PASS evidence comment and leaves the issue OPEN
  # for human closure (used for regulated-data trackers where detector precision
  # cannot be proven; see followthrough-convention.md). An unrecognized value
  # fails safe to never — a safety attribute must not fail open on a typo.
  autoclose="${autoclose:-auto}"
  case "$autoclose" in
    auto|never) ;;
    *)
      log "issue #$issue_num: unrecognized autoclose='$autoclose' — failing safe to never (human closure required)"
      autoclose="never"
      ;;
  esac

  if [[ -z "${script:-}" ]]; then
    # A DIRECTIVE THAT EXISTS BUT SITS INSIDE A CODE FENCE IS NOT A MISSING DIRECTIVE (#7490).
    # The fence skip is deliberate (#4200 Gap 3: a fenced EXAMPLE must not enrol a tracker),
    # but its failure mode was silence — `no directive — skipping`, indistinguishable from a
    # tracker nobody ever wrote a directive for. Six of 56 open trackers were dead this way,
    # all authored from the ship skill's own template, which emitted the fenced form. The
    # oldest had been quiet since 2026-06.
    #
    # This mirrors MISSING_SECRET exactly, INCLUDING the absence of dedup: the population is
    # zero once the six bodies are unfenced, so a readback would rate-limit an empty stream,
    # and MISSING_SECRET — the shape this copies — comments every run. A general per-verdict
    # dedup is tracked separately; it changes the contract for every enrolled probe.
    #
    # NO AUTHOR-CONTROLLED BYTES REACH THE COMMENT. run_one gets the issue number and body,
    # never the title; on a fenced-only body the extraction block never runs, so there is no
    # directive token to quote; and the count is awk-generated and printed with `%d`. If a
    # future revision quotes the offending line back "for clarity", that line is arbitrary
    # body bytes — it must go through sanitize_probe_output and never before the heading, or a
    # body whose fenced line begins `### Sweeper run: PASS` produces a github-actions-authored
    # comment the closed-set PASS readback accepts.
    if [[ "${fenced_count:-0}" -gt 0 && "$mode" == "open" ]]; then
      log "issue #$issue_num: directive found INSIDE A CODE FENCE ($fenced_count) — not honored"
      FENCED_DIRECTIVE=1
      printf '::error::sweep-followthroughs: issue #%s: its soleur:followthrough directive is inside a code fence (%d occurrence(s)); the sweeper skips fenced blocks, so this tracker has never been evaluated.\n' \
        "$issue_num" "${fenced_count:-0}" >&2
      local fenced_msg
      fenced_msg="### Sweeper run: DIRECTIVE INSIDE CODE FENCE ($(date -u +%FT%TZ))
This tracker's \`soleur:followthrough\` directive sits inside a code fence, so the sweeper has **never evaluated it** — a fenced directive is treated as an example, not an enrolment (#4200).

Fix: edit the issue body so the \`<!-- soleur:followthrough ... -->\` line sits at **column 0, outside any fence**. Remove only the fence delimiters; leave the directive itself unchanged."
      if [[ "${fence_unbalanced:-0}" == "1" ]]; then
        fenced_msg="$fenced_msg

This body's code fences are also **unbalanced** — an earlier fence is never closed, so the directive may be swallowed by a block that looks closed in the rendered view. Check the fence delimiters above the directive, not just the ones around it."
      fi
      if [[ -n "${FENCED_FILE:-}" ]]; then
        printf '%s\n' "$issue_num" >> "$FENCED_FILE"
      fi
      if [[ "$DRY_RUN" == "1" ]]; then
        log "issue #$issue_num: DRY_RUN — would comment: directive inside code fence ($fenced_count)"
        return 0
      fi
      if ! printf '%s' "$fenced_msg" | gh issue comment "$issue_num" --repo "$REPO" --body-file -; then
        # The run is already going red; this makes a LOST COMMENT visible in the annotations
        # too, so "red run, silent tracker" is not the outcome. Same arm as MISSING_SECRET's.
        fail "issue #$issue_num: fenced-directive comment post failed"
        printf '::warning::sweep-followthroughs: issue #%s: the DIRECTIVE INSIDE CODE FENCE comment could not be posted; the tracker was not told\n' "$issue_num" >&2
      fi
      return 0
    fi
    if [[ "${fenced_count:-0}" -gt 0 ]]; then
      # CLOSED mode (the only way to reach here with a fenced count): logged, not commented,
      # and NOT added to the no-directive list. A fenced tracker is not a directive-less one,
      # and the reopen path has no verdict to post.
      log "issue #$issue_num: directive found INSIDE A CODE FENCE ($fenced_count) — closed mode, not commented"
      return 0
    fi
    log "issue #$issue_num: no directive — skipping"
    # Visibility: aggregate no-directive issues into the end-of-sweep
    # summary. Without this, an issue filed without a directive (per the
    # 2026-05-21 incident where #4244/#4245/#4246 all shipped directive-less)
    # silently never gets evaluated. The summary surfaces the gap so the
    # operator can either backfill the directive or close the issue as
    # wontfix. Path: $NO_DIRECTIVE_FILE if set by main(), else no-op.
    #
    # The append sits in the NON-fenced arm on purpose: a fenced tracker has its own summary
    # section, and one tracker appearing under both "missing directive" and "fenced" would
    # double-count `no_directive=N` and tell the operator two different things to do.
    if [[ -n "${NO_DIRECTIVE_FILE:-}" ]]; then
      printf '%s\n' "$issue_num" >> "$NO_DIRECTIVE_FILE"
    fi
    return 0
  fi

  log "issue #$issue_num: directive found (script=$script earliest=${earliest:-now} secrets=${secrets:-none})"

  # An unbalanced fence AFTER a valid directive does not change the verdict — the directive was
  # honoured — but it is worth naming, because the next edit to that body may fall inside the
  # block that was never closed. A warning, never a run-level flag.
  if [[ "${fence_unbalanced:-0}" == "1" ]]; then
    printf '::warning::sweep-followthroughs: issue #%s: its directive was honored, but the body has an unbalanced code fence; a later edit could fall inside the unclosed block and silently un-enrol the tracker.\n' "$issue_num" >&2
  fi

  # A fence delimiter INSIDE the directive's own lines. The parser now ignores it (a `<!-- -->`
  # comment is not markdown), so `earliest=` survives and the verdict is correct — but before
  # that guard existed this shape erased `earliest=`, `${earliest:-now}` skipped the soak gate
  # entirely, and the tracker closed PASS on day 0. Name it so the body gets cleaned rather
  # than left one parser change away from that behaviour again. A warning, never a run-level flag.
  if [[ "${dir_fence_interrupted:-0}" != "0" ]]; then
    printf '::warning::sweep-followthroughs: issue #%s: %s code-fence delimiter(s) sit INSIDE the soleur:followthrough directive. They are ignored and the directive was parsed in full, but remove them — the directive is an HTML comment, not a fenced block.\n' "$issue_num" "$dir_fence_interrupted" >&2
  fi

  # Path safety: script MUST canonicalize to a path under
  # scripts/followthroughs/. Use realpath rather than a bare prefix-match —
  # a path that traverses out of the allowlist root via `..` would satisfy
  # a naïve case-glob but is rejected after canonicalization. `-m` accepts
  # non-existent paths (the on-disk check below handles missing scripts
  # with a clearer error). `|| true` guards against realpath failures on
  # exotic input: empty $canon fails the case-glob → REJECT.
  #
  # Symlinks are rejected BEFORE canonicalization: realpath follows
  # symlinks, so an attacker-controlled symlink under scripts/followthroughs/
  # would canonicalize to its target outside the allowlist and get rejected
  # (good) but more importantly, a symlink TARGETING another committed
  # script in the repo (e.g. a privileged terraform-apply wrapper) would
  # have its existence/executability checks pass against the symlink. The
  # cheapest defense is to refuse symlinks under the allowlist root.
  if [[ -L "$script" ]]; then
    SCRIPT_REFUSAL=1
    fail "issue #$issue_num: script path '$script' is a symlink — refusing to run"
    return 2
  fi
  local canon
  canon=$(realpath -m --relative-to="$PWD" "$script" 2>/dev/null || true)
  # Reject embedded newlines in the canonical path: `realpath -m` happily
  # round-trips a path containing \n, and the case-glob's prefix match
  # would still accept the canonical-form's first line. Defense-in-depth
  # on top of the case-glob.
  if [[ "$canon" == *$'\n'* ]]; then
    SCRIPT_REFUSAL=1
    fail "issue #$issue_num: script path '$script' contains embedded newline — refusing to run"
    return 2
  fi
  case "$canon" in
    "$SCRIPTS_ROOT"/*) script="$canon" ;;
    *)
      SCRIPT_REFUSAL=1
      fail "issue #$issue_num: script path '$script' escapes $SCRIPTS_ROOT/ — refusing to run"
      return 2
      ;;
  esac

  # Earliest gate — applies to BOTH sets.
  #
  # ‼️ THE CLOSED SET MUST NOT BYPASS THIS. An earlier draft of #6698 bypassed
  # it, reasoning that a closed follow-through already asserts "verified" so its
  # predicate should be evaluated immediately. That is wrong, because it
  # misreads what exit 1 means to a soak probe. The probes use exit 1 for "still
  # soaking", NOT for "closed prematurely" — e.g.
  # `scripts/followthroughs/workspaces-luks-soak-6604.sh` documents
  # `1 = FAIL (still soaking, ...)` and refuses a day-0 PASS "regardless of the
  # directive earliest=". So bypassing the gate makes every legitimately-closed
  # issue whose soak has not yet elapsed look prematurely closed, and the sweeper
  # reopens it — overriding the operator. Measured 2026-07-19: #6604
  # (earliest=07-25), #6416 (07-22) and #6462 (07-29) were all closed COMPLETED
  # with a future `earliest`, and a bypassing sweep would have reopened all three
  # that night.
  #
  # The bypass was also unnecessary. Its stated motivation was that #6657
  # (closed 07-18, earliest=07-25) would "leave the query window before its own
  # earliest elapsed" — true only for a recency window shorter than the ~7-day
  # gap. `CLOSED_LOOKBACK_DAYS` is 14, so #6657 stays a candidate until 08-01 and
  # is evaluated from 07-25 onward with the gate intact. Keeping the gate costs
  # the reopen path nothing and removes the whole override class.
  local earliest_epoch
  earliest_epoch=$(iso_to_epoch "${earliest:-}")
  if (( now_epoch < earliest_epoch )); then
    log "issue #$issue_num: earliest=$earliest not yet reached (now=$(date -u +%FT%TZ)) — skipping"
    return 0
  fi

  if [[ "$mode" == "closed" ]]; then
    if ! closed_precheck "$issue_num"; then
      return 0
    fi
  fi

  # Deploy-channel partition (#9294 PR-B, D-1). Placed after the earliest gate
  # and the closed precheck so a not-yet-due or not-a-candidate tracker is not
  # counted as served-or-homeless either way. A tracker with no `secrets=` is
  # non-trio by definition. `sweep` skips any tracker naming a trio member —
  # its job env no longer carries them, and a Guard-3 REQUIRED-SECRET-MISSING
  # red on every one is exactly the noise this flag exists to eliminate.
  # `deploy-channel` runs a tracker iff `secrets=` is a NON-EMPTY SUBSET of the
  # trio set; a `secrets=` mixing trio and non-trio names is skipped by BOTH
  # arms — homeless — and counted for the run-level coverage red.
  local _trio_hit=0 _trio_mixed=0
  if [[ -n "${secrets:-}" ]]; then
    local -a _p_names=()
    IFS=',' read -r -a _p_names <<<"$secrets"
    local _pn
    for _pn in "${_p_names[@]}"; do
      _pn="${_pn//[[:space:]]/}"
      [[ -z "$_pn" ]] && continue
      if [[ -n "${TRIO_SET[$_pn]+x}" ]]; then _trio_hit=1; else _trio_mixed=1; fi
    done
  fi
  if [[ "$FT_ARM" == "sweep" ]]; then
    if [[ "$_trio_hit" == "1" ]]; then
      log "issue #$issue_num: partition-skip — secrets= names a deploy-channel credential; the sweep-deploy-channel arm serves it"
      PARTITION_SKIPPED=$((PARTITION_SKIPPED + 1))
      return 0
    fi
  else
    if [[ "$_trio_hit" != "1" ]]; then
      log "issue #$issue_num: partition-skip — secrets= names no deploy-channel credential; the sweep arm serves it"
      PARTITION_SKIPPED=$((PARTITION_SKIPPED + 1))
      return 0
    fi
    if [[ "$_trio_mixed" == "1" ]]; then
      log "issue #$issue_num: partition-skip — secrets= mixes deploy-channel and other names: HOMELESS, no arm can serve it"
      printf '::error::sweep-followthroughs: issue #%s: its secrets= clause mixes deploy-channel and non-deploy-channel names — no arm can serve a mixed clause; split the directive\n' "$issue_num" >&2
      PARTITION_HOMELESS=$((PARTITION_HOMELESS + 1))
      return 0
    fi
    if [[ "$mode" == "open" ]]; then
      TRIO_DECLARED=$((TRIO_DECLARED + 1))
    fi
  fi

  # Only after the partition decision: filesystem existence/executability. A missing
  # trio tracker must count as DECLARED before this return, and SCRIPT_REFUSAL reds
  # the run even when another tracker runs — otherwise a typoed path is invisible.
  if [[ ! -f "$script" ]]; then
    SCRIPT_REFUSAL=1
    fail "issue #$issue_num: script '$script' missing in repo HEAD — leaving issue open"
    return 0
  fi
  if [[ ! -x "$script" ]]; then
    SCRIPT_REFUSAL=1
    fail "issue #$issue_num: script '$script' not executable — leaving issue open"
    return 0
  fi

  # Build the env allowlist. Default = nothing. Only vars named in
  # `secrets=` are passed through to the script.
  #
  # PATH is pinned to the FHS default rather than forwarded from the
  # parent environment: forwarding the workflow runner's PATH (which may
  # be augmented with tool-cache or actions-runner-prefix dirs) defeats
  # the purpose of `env -i`. The verification scripts under
  # scripts/followthroughs/ should not depend on caller-side PATH state.
  #
  # THE HOP IS A NAME-ONLY LAUNCHER (argv-bearer sweep S2, D6). The old form was
  # `env -i PATH=... NAME=<value> ... "$script"`, which put every forwarded secret in `env`'s
  # /proc/<pid>/cmdline (world-readable) until `env` called exec. Now this loop collects NAMES only;
  # FT_LAUNCHER (below) reads each value from its own environment and execve()s the probe with the
  # exact environment `env -i` built. Names travel on argv, values never do.
  local -a fwd_names=()
  # Guard 3 (#7946). Three properties of this loop, each measured absent before it:
  #   (a) VALIDATE BEFORE EXPANDING. `${!name+x}` on an author-controlled `name` evaluates
  #       an array subscript, so a directive `secrets=a[$(cmd)]` ran `cmd` inside this job
  #       with every forwarded secret in its env. `valid_secret_name` runs first, and a
  #       token that fails it reaches the comment only through sanitize_name_for_comment.
  #   (b) SET-BUT-EMPTY IS MISSING. `${{ secrets.X }}` resolves to "" when the repo secret
  #       is absent or the reference is misspelled; the old set-ness test forwarded "" and
  #       every probe TRANSIENTed under a green run.
  #   (c) LOUD. The old branch was `fail …; return 0`: stderr only, no comment, run green
  #       -- a tracker whose directive named a retired credential was never told. Now: one
  #       comment on the tracker naming every missing/malformed name and the fix, an
  #       ::error:: annotation (also under DRY_RUN, where only the comment is suppressed),
  #       and MISSING_SECRET=1 so the run goes red after the sweep completes (the same
  #       shape as TRUNCATED_SWEEP). It sits after the earliest gate and the closed
  #       precheck but BEFORE the script runs and before the exit-code verdict split, so
  #       a closed-within-lookback tracker naming a retired credential is commented on too.
  local -a missing_lines=()
  if [[ -n "${secrets:-}" ]]; then
    IFS=',' read -r -a secret_names <<<"$secrets"
    for name in "${secret_names[@]}"; do
      name="${name// /}"
      [[ -z "$name" ]] && continue
      local vrc=0
      valid_secret_name "$name" || vrc=$?
      if (( vrc == 1 )); then
        missing_lines+=("- \`$(sanitize_name_for_comment "$name")\` — malformed secret name (must match \`^[A-Z][A-Z0-9_]*$\`); refused before any expansion")
        continue
      elif (( vrc == 2 )); then
        missing_lines+=("- \`${name}\` — reserved name: the sweeper never forwards it")
        continue
      fi
      if [[ -z "${!name+x}" ]]; then
        missing_lines+=("- \`${name}\` — not set in the workflow env")
        continue
      fi
      if [[ -z "${!name}" ]]; then
        missing_lines+=("- \`${name}\` — bound but empty: the repo secret is absent or the \`secrets.\` reference in the workflow is misspelled")
        continue
      fi
      fwd_names+=("$name")
    done
  fi
  if (( ${#missing_lines[@]} > 0 )); then
    local missing_msg
    missing_msg="### Sweeper run: REQUIRED SECRET MISSING ($(date -u +%FT%TZ))
\`$script\` was **not** run — its directive's \`secrets=\` clause names credential(s) the sweep cannot forward:

$(printf '%s\n' "${missing_lines[@]}")

Fix: add the name to the \`env:\` block of \`.github/workflows/scheduled-followthrough-sweeper.yml\` (bound from a repo secret that exists), or correct the directive's \`secrets=\` clause."
    printf '::error::sweep-followthroughs: issue #%s: required secret missing or malformed in its directive (%s name(s); see the comment on the tracker)\n' \
      "$issue_num" "${#missing_lines[@]}" >&2
    MISSING_SECRET=1
    if [[ "$DRY_RUN" == "1" ]]; then
      log "issue #$issue_num: DRY_RUN — would comment: required secret missing (${#missing_lines[@]} name(s))"
      return 0
    fi
    if ! printf '%s' "$missing_msg" | gh issue comment "$issue_num" --repo "$REPO" --body-file -; then
      # The run is already going red (MISSING_SECRET=1); this makes the LOST COMMENT
      # visible in the annotations too, so "red run, silent tracker" is not the outcome.
      fail "issue #$issue_num: missing-secret comment post failed"
      printf '::warning::sweep-followthroughs: issue #%s: the REQUIRED SECRET MISSING comment could not be posted; the tracker was not told\n' "$issue_num" >&2
    fi
    return 0
  fi

  # ONE CLOCK FOR BOTH HALVES. A probe that measures how long it has been parked needs the same
  # `earliest` this sweep gated on at line ~530. Before this, probes re-derived it from a copy in
  # their own file header -- a second copy of an issue-body value, which drifts the moment a body
  # directive is re-baselined or a second tracker enrols the same script with its own `earliest=`.
  # Forwarded unconditionally (it is not a secret, and `${earliest:-}` may legitimately be empty:
  # a probe treats an empty/unparseable value as "no clock" and never escalates on it). Appended
  # Set by the launcher AFTER the forwarded names, so ours is the last assignment the probe sees,
  # independent of the reserved-name refusal above -- two mechanisms, because only one of them is
  # a validator. `earliest` is a directive date, not a secret, so it rides argv.
  log "issue #$issue_num: running $script"
  local rc=0
  local out probe_t0=$SECONDS probe_elapsed
  # The subshell exports the already-validated names (HOME first: the launcher forwards it like a
  # secret) so a name that is set but not exported still reaches the launcher's environment, then
  # execs the launcher. `export` with no operand would print every exported variable WITH its
  # value, so the operand list is never empty (HOME is always in it). Subshell, so the sweeper's
  # own environment is unchanged and the launcher's stdout/stderr feed `out` exactly as `env`'s did.
  out=$(
    export -- HOME ${fwd_names[@]+"${fwd_names[@]}"}
    # `timeout` (no --foreground) runs the launcher in its own process group and signals that group on
    # expiry, so a probe's curl/gh/sleep children die with it; a survivor would otherwise keep this
    # command substitution's pipe open and hold the sweep. KNOWN RESIDUAL: a descendant that leaves the
    # group (setsid) or a daemon that outlives the probe still holds the pipe; no probe does either today.
    # `-k 10` escalates to SIGKILL for a probe that traps TERM. It execs the launcher exactly as before,
    # so the name-only contract holds.
    exec timeout -k 10 "$FT_PROBE_TIMEOUT" python3 -I -c "$FT_LAUNCHER" "$script" "${earliest:-}" HOME ${fwd_names[@]+"${fwd_names[@]}"} 2>&1
  ) || rc=$?
  probe_elapsed=$(( SECONDS - probe_t0 ))
  log "issue #$issue_num: $script exit=$rc"
  if [[ "$FT_ARM" == "deploy-channel" ]]; then
    TRIO_RAN=$((TRIO_RAN + 1))
  fi
  # 124 = timeout expired; 137 = it had to escalate to SIGKILL (a probe ignoring TERM). Both are only a
  # timeout when the wall clock agrees: a probe that wraps its own `timeout` and exits 124/137 early, or
  # is OOM-killed (137), is a different verdict and must not be relabelled as the sweeper's cap.
  if (( rc == 124 || rc == 137 )) && (( probe_elapsed >= FT_PROBE_TIMEOUT )); then
    # Map it to 3 (CANNOT ESTABLISH): the probe could
    # not establish a verdict inside the cap, which is neither a PASS/FAIL nor a transient crash. The
    # script name is logged on its own line so the run log answers "which probe is slow" without a
    # timestamp diff, and appended to $out so the tracker comment says why there is no probe output.
    log "issue #$issue_num: $script TIMED OUT after ${FT_PROBE_TIMEOUT}s (rc $rc -> 3, CANNOT ESTABLISH)"
    out="${out:+$out
}sweeper: $script did not finish within ${FT_PROBE_TIMEOUT}s and was killed (CANNOT ESTABLISH)"
    rc=3
  fi

  # STRIP SHELL-TRACE LINES BEFORE THIS OUTPUT REACHES A PUBLIC COMMENT (#7797).
  # `$out` is posted verbatim into a GitHub issue comment below, and issue-comment
  # bodies do NOT pass through the Actions runner's secret masker -- that masking
  # is applied to the runner's LOG stream, not to an API payload, so a value that
  # IS registered still lands in a comment unmasked. (Every probe secret here does
  # come from `secrets.*`; an earlier draft of this comment claimed they are
  # fetched at runtime via doppler, which is false and would mislead the next
  # reader about why the strip is needed.) So this is the one
  # genuinely unmasked channel in the sweep, and one strip here protects every
  # probe rather than relying on 76 scripts each carrying a correct preamble.
  #
  # `^\+` and not `^\+ `: bash prefixes nested trace lines with `++ `, `+++ `,
  # and so on, so anchoring on the single-space form would let every nested line
  # through -- which is exactly where a credential bound inside a function or a
  # command substitution surfaces.
  out=$(printf '%s' "$out" | grep -v '^+' || true)

  # TWO CONTAINMENT FIXES, in the same place and for the same reason: whatever a
  # probe writes is republished VERBATIM under the `github-actions` identity, and
  # the sweeper reads two of its own control markers back out of comments
  # authored by that identity (the reopen marker, by substring; the PASS prefix).
  # The author gate closes direct forgery. It does not close LAUNDERING —
  # content that reaches a probe's stdout is re-emitted under the trusted
  # identity — and #7922's probe is the first one that reads third-party
  # controlled content at all.
  #
  # 1. An HTML comment opener is neutralised. `<!-- soleur:followthrough ... -->`
  #    is the directive grammar this sweeper parses; a probe that emitted one
  #    would be writing sweeper control syntax into a public issue.
  # 2. The fence is raised to five backticks and any run of five-or-more in the
  #    output is reduced to four, so no output line can close the fence. A bare
  #    three-backtick line otherwise ends the code block and lets everything
  #    after it render as markdown — which is where a forged marker would go.
  #
  # One strip here protects every probe, rather than relying on 80 scripts each
  # carrying a correct preamble.
  out="$(sanitize_probe_output "$out")"

  local trimmed_out
  trimmed_out=$(printf '%s' "$out" | tail -c 4000)

  local verdict body_msg action
  if [[ "$mode" == "closed" ]]; then
    # ‼️ INVERTED SEMANTICS. On the closed set the only actionable verdict is
    # FAIL: the issue asserts "verified" but its own predicate disagrees, so the
    # closure was premature.
    case "$rc" in
      1)
        verdict="FAIL"
        action="reopen"
        body_msg="### Sweeper reopen: verification FAILED ($(date -u +%FT%TZ))
$SWEEPER_REOPEN_MARKER
This issue was closed, but \`$script\` still exits 1 — the close criteria are **not** met. Reopening so it is not silently lost.

<details><summary>Output (last 4 KB)</summary>

\`\`\`\`\`
$trimmed_out
\`\`\`\`\`

</details>"
        ;;
      0)
        # FULL no-op — comment included. run_one's open path comments
        # UNCONDITIONALLY before deciding to close; reusing that here would post
        # a fresh "still recovered" comment on every correctly-closed issue,
        # every day, forever. The reopen cap bounds REOPENS, not comments, so
        # this needs its own guard.
        log "issue #$issue_num: closed and verification passes — no action, no comment"
        return 0
        ;;
      5)
        # ACTION REQUIRED on a CLOSED issue: COMMENT, do not reopen. The open path
        # learned exit 5; this one did not, so a 5 fell into the TRANSIENT catch-all
        # below and posted nothing (#8657). That silently discarded the one verdict
        # class whose whole purpose is to need a human: ghcr-read-retired-8036.sh
        # uses exit 5 for cosign verdicts that NO Sentry rule matches, so the sweeper
        # comment is its only notification — and that probe's own header argues leg 3
        # must live on an OPEN tracker precisely because a closed one cannot carry it.
        # Comment rather than reopen: 5 is "a human should look", not "the thing that
        # closed this regressed" (that is 1, above).
        action="comment"; verdict="ACTION REQUIRED"
        # The body is set HERE, not left to the shared tail: this arm used to set only the action,
        # so the tail expanded an unset body_msg (an unbound variable under set -u, with set -e
        # suppressed by the caller's `|| fail`) and then reopened the issue anyway, because the
        # reopen below ran for every action. A probe that exits 5 on a hand-closed tracker still
        # carrying the label (the probe's own retirement path) was therefore reopened daily.
        body_msg="### Sweeper run: ACTION REQUIRED (exit 5, $(date -u +%FT%TZ))
Script: \`$script\` exited 5 on this CLOSED issue. Not reopening: 5 means a human should look. Remove the \`follow-through\` label to stop these comments.

<details><summary>Output (last 4 KB)</summary>

\`\`\`\`\`
$trimmed_out
\`\`\`\`\`

</details>"
        ;;
      *)
        # TRANSIENT on a closed issue: no action AND no comment. A flaky probe
        # must not accrete daily noise on an issue that is already closed.
        #
        # ONE EXCEPTION IS LOG-ONLY: a probe that refused its credential (the value-free
        # SOLEUR_CREDENTIAL_REFUSED marker on its output) would otherwise be indistinguishable from a
        # flaky probe here, so a rotted secret on a closed tracker stayed invisible. One run-log line
        # names it (no comment, no reopen: the policy above is unchanged); `$out` is the sanitized
        # output, so the marker line is the probe's own and carries no credential.
        if [[ "$out" == *SOLEUR_CREDENTIAL_REFUSED* ]]; then
          log "issue #$issue_num: closed, probe REFUSED its credential (SOLEUR_CREDENTIAL_REFUSED, exit $rc) — re-mint it; no comment on a closed tracker"
        fi
        log "issue #$issue_num: closed, verification TRANSIENT (exit $rc) — no action, no comment"
        return 0
        ;;
    esac

    if [[ "$DRY_RUN" == "1" ]]; then
      log "issue #$issue_num: DRY_RUN — would $action with verdict=$verdict"
      # The sanitized tail (trace-stripped, fence-neutralised; and the Actions log, unlike
      # a comment body, IS behind the runner's secret masker) — a dry-run dispatch is the
      # documented rotation check, and a verdict without its reason cannot be acted on.
      log "issue #$issue_num: DRY_RUN — output tail: $(printf '%s' "$trimmed_out" | tail -c 600 | tr '\n' ' ')"
      return 0
    fi

    printf '%s' "$body_msg" | gh issue comment "$issue_num" --repo "$REPO" --body-file -
    # Only the reopen action reopens: exit 5 comments and leaves the issue closed.
    # A failed reopen is the ONLY failure surface for this path — surface it as
    # a workflow annotation rather than letting the caller's `|| fail` swallow
    # it into the log.
    if [[ "$action" == "reopen" ]] && ! gh issue reopen "$issue_num" --repo "$REPO"; then
      printf '::error::sweeper failed to reopen issue #%s (verification exits 1 but the issue stays closed)\n' "$issue_num"
      return 1
    fi
    log "issue #$issue_num: verdict=$verdict action=$action"
    return 0
  fi

  case "$rc" in
    0)
      verdict="PASS"
      if [[ "${autoclose:-auto}" == "never" ]]; then
        body_msg="$SWEEPER_PASS_HEADING ($(date -u +%FT%TZ))
Script: \`$script\` exited 0. Positive-evidence cure signal recorded.

Per this tracker's directive (autoclose=never) the sweeper does NOT auto-close:
this PASS evidence is posted for human review — a human closes the issue.

<details><summary>Output (last 4 KB)</summary>

\`\`\`\`\`
$trimmed_out
\`\`\`\`\`

</details>"
        action="comment"
      else
        body_msg="$SWEEPER_PASS_HEADING ($(date -u +%FT%TZ))
Script: \`$script\` exited 0. Auto-closing per follow-through convention.

<details><summary>Output (last 4 KB)</summary>

\`\`\`\`\`
$trimmed_out
\`\`\`\`\`

</details>"
        action="close"
      fi
      ;;
    1)
      verdict="FAIL"
      body_msg="### Sweeper run: FAIL ($(date -u +%FT%TZ))
Script: \`$script\` exited 1. Leaving issue open; the close criteria are not met.

<details><summary>Output (last 4 KB)</summary>

\`\`\`\`\`
$trimmed_out
\`\`\`\`\`

</details>"
      action="comment"
      ;;
    *)
      # A STATIC rc -> WORD MAP. The heading is the only thing an operator sees
      # without expanding the <details> fold, and it used to read
      # "TRANSIENT ... Treating as transient" for EVERY non-0/1 code -- so a
      # probe's actionable verdict rendered as reassurance, and its prose
      # actively contradicted it. The words are literals chosen here, never
      # probe-authored text, so nothing escapes the containment above.
      case "$rc" in
        2) verdict="NOT YET" ;;
        3) verdict="CANNOT ESTABLISH" ;;
        5) verdict="ACTION REQUIRED" ;;
        *) verdict="TRANSIENT" ;;
      esac
      case "$rc" in
        2|3|5) _disposition="Leaving the issue open. See the probe's own output below for what to do." ;;
        *)     _disposition="Treating as transient; leaving issue open for next sweep." ;;
      esac
      body_msg="### Sweeper run: $verdict (exit $rc, $(date -u +%FT%TZ))
Script: \`$script\` exited $rc. $_disposition

<details><summary>Output (last 4 KB)</summary>

\`\`\`\`\`
$trimmed_out
\`\`\`\`\`

</details>"
      action="comment"
      ;;
  esac

  if [[ "$DRY_RUN" == "1" ]]; then
    log "issue #$issue_num: DRY_RUN — would $action with verdict=$verdict"
    log "issue #$issue_num: DRY_RUN — output tail: $(printf '%s' "$trimmed_out" | tail -c 600 | tr '\n' ' ')"
    return 0
  fi

  printf '%s' "$body_msg" | gh issue comment "$issue_num" --repo "$REPO" --body-file -
  if [[ "$action" == "close" ]]; then
    gh issue close "$issue_num" --repo "$REPO"
  fi

  log "issue #$issue_num: verdict=$verdict action=$action"
}

# Set when the open-issue listing filled its page. Raised as the job's verdict
# at the end of main(), AFTER every reachable tracker has been swept -- failing
# early would skip the probes this sweep can still run.
TRUNCATED_SWEEP=0
# Guard 3 (#7946): set inside run_one when a directive names a secret the env cannot
# forward; read beside TRUNCATED_SWEEP after main returns, for the same reason.
MISSING_SECRET=0
FENCED_DIRECTIVE=0

main() {
  log "sweep start (repo=$REPO dry_run=$DRY_RUN)"

  # Tmpfile collects issue numbers that lack the soleur:followthrough
  # directive. End-of-sweep summary surfaces them (closes #4244/#4245/#4246
  # class — issues filed without a directive that the sweeper silently
  # never evaluates).
  NO_DIRECTIVE_FILE=$(mktemp -t followthrough-no-directive.XXXXXXXX.txt)
  export NO_DIRECTIVE_FILE
  FENCED_FILE=$(mktemp -t followthrough-fenced.XXXXXXXX.txt)
  export FENCED_FILE
  trap 'rm -f "$NO_DIRECTIVE_FILE" "$FENCED_FILE"' EXIT

  # OPEN_LIMIT was 50 against 51 live open trackers (measured 2026-09-07), and
  # `gh issue list` returns NEWEST FIRST -- so the OLDEST tracker was silently
  # never swept. Its failure signature is the ABSENCE of a daily comment, which
  # is indistinguishable from a healthy quiet probe, so nothing surfaced it.
  #
  # Raising the number alone would re-create the same silent failure at a higher
  # count, which is why the truncation DETECTOR below matters more than the
  # value: a full page means there may be more, and that is now said out loud
  # rather than being the state in which trackers disappear.
  local OPEN_LIMIT=200
  local issues_json
  issues_json=$(gh issue list --repo "$REPO" --label follow-through --state open --limit "$OPEN_LIMIT" --json number,body)
  local count
  count=$(printf '%s' "$issues_json" | jq 'length')
  log "found $count open follow-through issues"
  if [[ "$count" -ge "$OPEN_LIMIT" ]]; then
    # This SETS A FLAG rather than only annotating. `::error::` renders on the
    # run page but does not change the job's status, so a truncated sweep would
    # report success -- and the whole failure mode here is that a never-swept
    # tracker is indistinguishable from a quiet one. A green run with an
    # annotation nobody opens is the same silence one layer up. The sweep still
    # completes first; the verdict is raised at the end of main().
    TRUNCATED_SWEEP=1
    printf '::error::sweep-followthroughs: the open follow-through set filled the page (%s >= %s). Trackers beyond it were NOT swept, and a never-swept tracker looks exactly like a quiet one. Raise OPEN_LIMIT or paginate.\n' \
      "$count" "$OPEN_LIMIT" >&2
  fi

  local i
  for i in $(seq 0 $((count - 1))); do
    local num body
    num=$(printf '%s' "$issues_json" | jq -r ".[$i].number")
    body=$(printf '%s' "$issues_json" | jq -r ".[$i].body")
    run_one "$num" "$body" || fail "issue #$num: run_one returned non-zero (continuing)"
  done

  # --- Closed set: the reopen path (#6698) ----------------------------------
  # A follow-through can be closed while its condition is still unrecovered —
  # by the operator, an agent session, or a `Closes #N` that GitHub's keyword
  # parser matched in descriptive PR prose. Before this, the sweeper listed
  # `--state open` ONLY, so any such premature close was permanently invisible
  # and could never be reopened.
  #
  # Single pinned `--search` form: mixing `--search` with `--label`/`--state` is
  # gh-version-sensitive (gh folds them into search qualifiers), so all three
  # qualifiers live inside the search string.
  local closed_since
  closed_since=$(date -u -d "${CLOSED_LOOKBACK_DAYS} days ago" +%F 2>/dev/null || date -u +%F)
  local closed_json closed_rc=0
  closed_json=$(gh issue list --repo "$REPO" --state closed \
    --search "label:follow-through closed:>=${closed_since}" \
    --limit "$CLOSED_LIMIT" --json number,body,stateReason 2>&1) || closed_rc=$?
  if (( closed_rc != 0 )); then
    # ::error:: not a bare log: `fail` only prints to stderr, so a permanently
    # broken reopen path would leave the daily workflow green forever.
    printf '::error::closed-set query failed (rc=%s) — the follow-through reopen path did not run this sweep\n' "$closed_rc"
    fail "closed-set query failed (rc=$closed_rc) — skipping reopen path this sweep"
  else
    local closed_count
    closed_count=$(printf '%s' "$closed_json" | jq 'length')
    log "found $closed_count closed follow-through issue(s) since $closed_since"
    local j
    for j in $(seq 0 $((closed_count - 1))); do
      local cnum cbody creason
      cnum=$(printf '%s' "$closed_json" | jq -r ".[$j].number")
      cbody=$(printf '%s' "$closed_json" | jq -r ".[$j].body")
      creason=$(printf '%s' "$closed_json" | jq -r ".[$j].stateReason // \"\"")
      # NOT_PLANNED is a deliberate wontfix. Reopening it would override a human
      # decision, which is the opposite of what this path is for.
      # Only an explicit COMPLETED closure is a reopen candidate. NOT_PLANNED is
      # a deliberate wontfix, and a NULL reason (issues closed before GitHub
      # introduced close reasons, or via some API paths) is unknown provenance —
      # neither is evidence of a premature close, so both are left alone.
      if [[ "$creason" != "COMPLETED" ]]; then
        log "issue #$cnum: closed as ${creason:-<no-reason>} (not COMPLETED) — leaving closed"
        continue
      fi
      run_one "$cnum" "$cbody" closed || fail "issue #$cnum: closed-set run_one returned non-zero (continuing)"
    done
  fi

  # No-directive summary. If any issues lacked the directive, emit a
  # structured warning section that bubbles to the workflow summary.
  local no_dir_count=0
  if [[ -s "$NO_DIRECTIVE_FILE" ]]; then
    no_dir_count=$(wc -l < "$NO_DIRECTIVE_FILE" | tr -d '[:space:]')
  fi
  if [[ "$no_dir_count" -gt 0 ]]; then
    log "WARN: $no_dir_count open follow-through issue(s) have no soleur:followthrough directive:"
    while IFS= read -r issue_num; do
      log "  - #$issue_num — needs directive or close as wontfix"
    done < "$NO_DIRECTIVE_FILE"
    # Emit to GITHUB_STEP_SUMMARY if running in CI so it appears in the
    # workflow run page without forcing the operator to scroll the log.
    if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
      {
        printf '### ⚠️ Follow-through issues missing directive (%d)\n\n' "$no_dir_count"
        printf 'These issues carry the `follow-through` label but no `<!-- soleur:followthrough ... -->` block. The sweeper cannot evaluate them — they will rot open until manually addressed.\n\n'
        while IFS= read -r issue_num; do
          printf -- '- [#%s](https://github.com/%s/issues/%s)\n' "$issue_num" "$REPO" "$issue_num"
        done < "$NO_DIRECTIVE_FILE"
        printf '\nResolve each by either (a) adding the directive (see `plugins/soleur/skills/ship/SKILL.md` §Phase 7 Step 3.5.A-F), or (b) closing as wontfix with rationale.\n'
      } >> "$GITHUB_STEP_SUMMARY"
    fi
  fi

  # Fenced-directive summary. Its own section, and its own count: a tracker here is NOT in the
  # no-directive list (the append moved into run_one's non-fenced arm), because "you forgot to
  # write a directive" and "your directive is fenced" have different fixes.
  local fenced_count_total=0
  if [[ -n "${FENCED_FILE:-}" && -s "$FENCED_FILE" ]]; then
    fenced_count_total=$(wc -l < "$FENCED_FILE" | tr -d '[:space:]')
  fi
  if [[ "$fenced_count_total" -gt 0 ]]; then
    log "WARN: $fenced_count_total open follow-through issue(s) carry a directive inside a code fence:"
    while IFS= read -r issue_num; do
      log "  - #$issue_num — unfence the directive (column 0, outside any fence)"
    done < "$FENCED_FILE"
    if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
      {
        printf '### ⚠️ Follow-through directives inside a code fence (%d)\n\n' "$fenced_count_total"
        printf 'These issues DO carry a `soleur:followthrough` directive, but it sits inside a code fence, and the sweeper skips fenced blocks (a fenced directive is an example, not an enrolment). They have never been evaluated.\n\n'
        while IFS= read -r issue_num; do
          printf -- '- [#%s](https://github.com/%s/issues/%s)\n' "$issue_num" "$REPO" "$issue_num"
        done < "$FENCED_FILE"
        printf '\nFix each by moving the `<!-- soleur:followthrough ... -->` line to column 0 outside any fence; remove only the fence delimiters.\n'
      } >> "$GITHUB_STEP_SUMMARY"
    fi
  fi

  log "sweep done (no_directive=$no_dir_count fenced_directive=$fenced_count_total)"
}

# Allow tests to source this script without running main().
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  # Executed path only: the arm selector and the @stems derivation are
  # fail-closed exits, which a sourcing test shell must never take. Tests load
  # the set explicitly via load_trio_set or seed TRIO_SET directly.
  case "$FT_ARM" in
    sweep|deploy-channel) ;;
    *)
      printf '::error::sweep-followthroughs: FT_ARM must be "sweep" or "deploy-channel" (got %q) — refusing to partition open\n' "$FT_ARM" >&2
      exit 2
      ;;
  esac
  load_trio_set
  main "$@"
  # RUN-LEVEL VERDICTS. Raised here so the sweep completes first: every tracker the page DID
  # reach is still swept, and only then does the run go red. A green run carrying an annotation
  # is the silence these detectors exist to break.
  #
  # EVERY flag is evaluated and EVERY annotation is printed BEFORE the single `exit 1`. The
  # previous form returned inside each arm, so a truncated page suppressed the missing-secret
  # and fenced-directive annotations entirely — the operator saw one cause and fixed it, and
  # the others reappeared the next day looking new. An early exit in the first arm is exactly
  # the mutation row 19 of the Guard 2 matrix restores.
  run_verdict=0
  # Partition summary on BOTH arms (D-1: skip decisions must be visible), then
  # the coverage assertions: a mixed secrets= is homeless by construction, and
  # a deploy-channel arm that ran zero of the trio trackers it declared is a
  # silent gap made red.
  if [[ "$FT_ARM" == "deploy-channel" ]]; then
    printf '[%s] partition summary (arm=deploy-channel): served=%s declared=%s homeless=%s partition_skipped=%s\n' \
      "$(date -u +%H:%M:%S)" "$TRIO_RAN" "$TRIO_DECLARED" "$PARTITION_HOMELESS" "$PARTITION_SKIPPED"
  else
    printf '[%s] partition summary (arm=sweep): partition_skipped=%s\n' \
      "$(date -u +%H:%M:%S)" "$PARTITION_SKIPPED"
  fi
  if [[ "$PARTITION_HOMELESS" -gt 0 ]]; then
    printf '::error::sweep-followthroughs: FAILING THE RUN because %s tracker(s) declare deploy-channel credentials in a secrets= clause no arm can serve (mixed clauses are homeless by construction).\n' "$PARTITION_HOMELESS" >&2
    run_verdict=1
  fi
  if [[ "$FT_ARM" == "deploy-channel" && "$TRIO_DECLARED" -gt 0 && "$TRIO_RAN" -eq 0 ]]; then
    printf '::error::sweep-followthroughs: FAILING THE RUN because %s open tracker(s) declare deploy-channel credentials but this arm ran zero of them — a declared-but-unserved trio tracker is silent credential rot.\n' "$TRIO_DECLARED" >&2
    run_verdict=1
  fi
  if [[ "$TRUNCATED_SWEEP" == "1" ]]; then
    printf '::error::sweep-followthroughs: FAILING THE RUN because the open follow-through page was full; some trackers were not swept at all.\n' >&2
    run_verdict=1  # truncation-verdict
  fi
  if [[ "$SCRIPT_REFUSAL" == "1" ]]; then
    printf '::error::sweep-followthroughs: FAILING THE RUN because at least one enrolled followthrough script was missing, non-executable, or outside the committed allowlist root — an unrunnable tracker is silent follow-through rot.\n' >&2
    run_verdict=1
  fi
  if [[ "$MISSING_SECRET" == "1" ]]; then
    printf '::error::sweep-followthroughs: FAILING THE RUN because at least one tracker directive names a secret the workflow env does not carry (see the comment posted on that tracker).\n' >&2
    run_verdict=1
  fi
  if [[ "$FENCED_DIRECTIVE" == "1" ]]; then
    printf '::error::sweep-followthroughs: FAILING THE RUN because at least one tracker carries a soleur:followthrough directive inside a code fence and has therefore never been evaluated (see the comment posted on that tracker).\n' >&2
    run_verdict=1
  fi
  if [[ "$run_verdict" == "1" ]]; then
    exit 1
  fi
fi
