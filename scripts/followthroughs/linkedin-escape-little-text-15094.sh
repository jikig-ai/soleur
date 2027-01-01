#!/usr/bin/env bash
# Follow-through verification for #15094: the Little Text mention-markup mangling defect in
# plugins/soleur/skills/community/scripts/linkedin-community.sh is absent.
#
# Why a probe: #15094 tracks that escape_little_text() unconditionally escapes [ ] ( ) and
# cmd_post_content() applies it to all commentary before POST /rest/posts, so Little Text
# mention markup (@[Name](urn:...)) arrives MANGLED (brackets escaped) in the POST body. The
# code fix is scoped to that issue's own cycle; this probe DETECTS ONLY and edits nothing.
#
# DESIGN (CTO ruling 2027-01-01, RULING A; round-2 class fix for the toward-0 fallthrough
# family): the old textual D1/D2 signatures are REPLACED (removed entirely, RULING A(6)) by a
# BEHAVIORAL extract-and-eval check:
#   - extract_fn pulls the column-0-anchored bodies of escape_little_text(),
#     sanitize_commentary(), and cmd_post_content() from ONE read of the target; ONLY those
#     extracted bodies are eval'd, in a subshell, never the whole file (RULING A(1): no
#     top-level code runs). sanitize_commentary is an IN-PATH TEXT TRANSFORM, not a
#     network/credential helper: it is extracted and eval'd like escape_little_text and is
#     NEVER stubbed — a pass-through stub would delete a real transformation from the
#     evaluated path and read a mangling fix as absent (round-1 finding P1-C). If its
#     extraction fails, the probe exits 3, never 0, never a stub.
#   - Stubs are defined BEFORE eval for every network/credential-touching helper the
#     extracted bodies can call (post_request, get_request, require_*, linkedin_authed_curl,
#     handle_response, report_transport_failure, curl, wget, nc — the real dependency set
#     read off the HEAD functions), and re-asserted AFTER eval so nothing the extracted text
#     defines can displace them (RULING A(2)). post_request CAPTURES its arguments per call
#     into namespaced files (post_call.<n>.arg.<i>), so no stale capture survives across
#     calls; the probe makes NO real network call.
#   - Stub-bypass gates (round-1 finding F-6): function stubs catch bare-word helper calls;
#     a PATH shim directory prepended inside the eval subshell flags command/env-prefix and
#     indirect bare-word invocations of the listed network/credential tools (behavioral);
#     a textual gate on the extracted bodies rejects literal absolute-path and
#     /dev/tcp|/dev/udp forms of those tools BEFORE anything evals; a decoy gate rejects any
#     extracted body that (re)defines an in-path function name, so a nested definition
#     cannot displace the real extracted transform from the evaluated path (P1-C class).
#   - The extracted cmd_post_content is invoked with LINKEDIN_ALLOW_POST=true and a --text
#     carrying a probe input marker plus @[Name](urn:li:person:123); the verdict reads the
#     CAPTURED POST BODY — only captured arguments that decode as the JSON request body
#     carrying this run's input marker (positive control, round-1 finding P2-D), never the
#     separator-less concatenation of all arguments:
#       raw unmangled markup present  => defect ABSENT  => exit 0
#       mangled (escaped) form        => defect PRESENT => exit 5
#       anything else / anomaly       => CANNOT ESTABLISH => exit 3, never 0 (RULING A(4)(5))
#     This behaviorally preserves the old D1-and-D2 conjunction: an escaper that still
#     mangles but is no longer called reads 0 (the captured body is raw); a mention-aware
#     escaper reads 0; deletion/rename/unrecognizable reads 3.
#
# Exit semantics (sweep-followthroughs.sh contract; CTO ruling 2027-01-01, decision-challenges
# row 1):
#   0 PASS              the captured POST body carries the raw unmangled mention markup and is
#                       bound to this run's input marker
#   3 CANNOT ESTABLISH target unreadable, a function missing/truncated/unrecognizable, a tool
#                       missing, an eval anomaly, a network/credential helper reached in a
#                       gated form (bare-word stub, PATH-shimmed command/env-prefix or
#                       indirect form, literal absolute-path or /dev/tcp|/dev/udp form), a
#                       decoy definition, or an unrecognized captured shape
#   5 ACTION REQUIRED   the captured POST body carries the mangled mention markup
# Never 1: a present defect is an expected own-cycle-remediation state, not a regression.
# Never a vacuous 0: every path that cannot evaluate the behavioral check exits 3.
#
# EXECUTION-RISK ACCEPTANCE (RULING A, recorded as required): this probe executes whatever
# function body sits at the pinned path on main at sweep time. Accepted because the trust
# boundary is unchanged: the sweeper already executes repo-owned code from the same
# checkout; no env-borne secrets are forwarded (no secrets= clause) and all LINKEDIN_*
# values the probe sets are dummy literals. PRECISE ENFORCEMENT, not overclaim: the
# sweeper's env -i DOES forward HOME, so HOME-resident files (e.g. ~/.netrc) remain READABLE
# by eval'd code — the gates detect network/credential TOOL invocations in the forms listed
# under EVIDENCE (iv), they do not sandbox file reads; every detected anomaly exits 3, never 0.
#
# EVIDENCE (i) extraction integrity: the extracted body must be non-empty, start at the
# column-0 `name() {` anchor, terminate at a column-0 `}`, and pass bash -n (authoritative
# balanced-braces/syntax check — any truncation at a heredoc or pretty-printed jq body
# containing a column-0 `}` leaves the definition unterminated and bash -n rejects it).
# Truncation or anomaly => exit 3.
# EVIDENCE (ii) comment-satisfied signatures: NO code-signature textual limb remains in
# this probe (RULING A(6) removed D1/D2 entirely; the verdict reads only captured runtime
# behavior), so no comment — full-line or trailing — can satisfy a signature. The .test.sh
# trailing-comment worlds pin this behaviorally.
# EVIDENCE (iii) tool preconditions: command -v for every tool the probe depends on; any
# missing => exit 3 (a missing grep can no longer short-circuit signature checks into a
# vacuous 0, because there are no textual signature checks left to short-circuit).
# EVIDENCE (iv) stub-bypass and decoy gates (round-2, F-6/P1-C class) — exactly what is
# enforced, no more: (a) function stubs catch bare-word calls of the stubbed helpers;
# (b) PATH shims (curl wget nc netcat ssh scp sftp ftp telnet openssl git python3 python
# perl ruby node) catch command-builtin-prefix, env-prefix, and variable-indirect bare-word
# invocations of those tools inside the eval'd bodies — the shim flags the call and exits
# 97, it never execs the real binary; (c) a textual gate on the extracted bodies rejects
# literal absolute-path invocations of those tools and /dev/tcp|/dev/udp before eval;
# (d) a decoy gate rejects any extracted body whose lines after its own anchor define an
# in-path function name (escape_little_text / sanitize_commentary / cmd_post_content).
# EVIDENCE (v) body binding (round-2, P2-D): the verdict reads only captured arguments that
# decode (jq -r '.commentary // empty') as a JSON body whose commentary carries the probe
# input marker; endpoints, headers, and every other argument are never read for the verdict,
# and per-call namespaced captures make stale files impossible. A captured shape with no
# such argument reads 3, never 0.
#
# CREDENTIAL POSTURE: none. No secrets= clause; no real network; dummy literal env only.
# TARGET RESOLUTION: $LINKEDIN_COMMUNITY_SCRIPT when set (fixture override for the .test.sh
# suite), else <checkout-root>/plugins/soleur/skills/community/scripts/linkedin-community.sh
# with the root from git rev-parse --show-toplevel (derivable under env -i).
#
# RESIDUAL (stated, not silent; the tracker stays open because only exit 0 closes it):
# (1) a fix that mangles the mention into a form that is neither the raw markup nor a
# recognizable backslash-escaped variant (e.g. bracket deletion) reads CANNOT ESTABLISH (3)
# — fail-safe, human review at re-eval, never a false close. (2) a fix that routes posting
# through a helper function defined elsewhere in the target file (not extracted, not
# stubbed) reads 3 via the command-not-found anomaly gate — fail-safe. (3) the eval runs
# under the probe's own `set -uo pipefail` (no -e); this is required for the behavioral
# semantics and is part of the accepted execution risk above. (4) stub-bypass forms OUTSIDE
# the enforced set of EVIDENCE (iv) are accepted residual: variable-indirect absolute paths,
# unlisted external binaries (they resolve via PATH and run unflagged), and direct file
# reads of HOME-resident files by eval'd code are not detected. (5) a post shape whose body
# argument does not decode as a JSON body carrying the probe input marker (plain-text body,
# signature change, hardcoded body independent of the --text input) reads 3, never 0.
# (6) multi-call post_request shapes are evaluated per call: any captured body with a
# recognizable mangled mention reads 5; all raw reads 0; mixed or unrecognizable reads 3.
#
# RETIREMENT: when #15094 closes and its follow-through label is removed, delete this file,
# linkedin-escape-little-text-15094.test.sh, their scripts/test-all.sh run_suite lines, and
# the plan reference; re-census with `git grep linkedin-escape-little-text-15094`.

set -uo pipefail

PROBE_NAME='linkedin-escape-little-text-15094'
DETAIL=''

emit() { # <verdict-word> <exit-code>; DETAIL carries the lines after the first
  printf 'FOLLOWTHROUGH-PROBE %s verdict=%s\n' "$PROBE_NAME" "$1"
  [[ -z "$DETAIL" ]] || printf '%s\n' "$DETAIL"
  exit "$2"
}

cannot() { # <reason>
  DETAIL="CANNOT ESTABLISH: $1"
  emit CANNOT_ESTABLISH 3
}

# --- RULING EVIDENCE (iii): tool preconditions ------------------------------------------------
# Every tool the probe depends on (directly, or through the extracted bodies it evals).
for tool in bash awk grep cat git sed jq mktemp tr wc rm chmod; do
  command -v "$tool" >/dev/null 2>&1 || cannot "required tool missing from PATH: $tool"
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/ltlt15094.XXXXXXXX")" || cannot 'mktemp -d failed'
trap 'rm -rf -- "$WORK"' EXIT

# --- resolve and read the target ONCE -------------------------------------------------------

if [[ -n "${LINKEDIN_COMMUNITY_SCRIPT:-}" ]]; then
  TARGET="$LINKEDIN_COMMUNITY_SCRIPT"
else
  ROOT="$(git rev-parse --show-toplevel 2>/dev/null)"
  [[ -n "$ROOT" ]] || cannot 'the checkout root does not resolve (git rev-parse --show-toplevel failed)'
  TARGET="$ROOT/plugins/soleur/skills/community/scripts/linkedin-community.sh"
fi

[[ -r "$TARGET" ]] || cannot "target file is not readable: $TARGET"
[[ -f "$TARGET" ]] || cannot "target is not a regular file: $TARGET"

CONTENT="$(cat -- "$TARGET")" || cannot "reading $TARGET failed"
[[ -n "$CONTENT" ]] || cannot "target file is empty: $TARGET"

# --- extract with integrity gate (RULING EVIDENCE (i)) ----------------------------------------
# Content-anchored extraction: the definition line starts at column 0 with `<name>() {` and
# the body runs through the first line that is exactly `}`.

extract_fn() { # <name> — prints the body (definition line through closing brace) from $CONTENT
  awk -v fn="$1" '
    index($0, fn "() {") == 1 { inbody=1 }
    inbody { print; if ($0 == "}") exit }
  ' <<<"$CONTENT"
}

check_extract() { # <name> <body> — integrity gate; returns 0 only when the extraction is sound
  local name="$1" body="$2" first last
  [[ -n "$body" ]] || return 1                       # missing or empty
  first="${body%%$'\n'*}"
  [[ "$first" == "$name() {"* ]] || return 1         # column-0 anchor
  last="${body##*$'\n'}"
  [[ "$last" == "}" ]] || return 1                   # must terminate at a column-0 }
  printf '%s\n' "$body" > "$WORK/extract_check.$name.sh"
  bash -n "$WORK/extract_check.$name.sh" 2>/dev/null || return 1  # balanced braces / syntax
  return 0
}

ESC_BODY="$(extract_fn escape_little_text)"
check_extract escape_little_text "$ESC_BODY" \
  || cannot 'escape_little_text() missing, truncated, or unrecognizable in the target file'

SAN_BODY="$(extract_fn sanitize_commentary)"
check_extract sanitize_commentary "$SAN_BODY" \
  || cannot 'sanitize_commentary() missing, truncated, or unrecognizable in the target file (in-path text transform: fail safe to 3, never stubbed to identity)'

POST_BODY="$(extract_fn cmd_post_content)"
check_extract cmd_post_content "$POST_BODY" \
  || cannot 'cmd_post_content() missing, truncated, or unrecognizable in the target file'

# --- decoy gate (EVIDENCE (iv)(d), P1-C class): no extracted body may (re)define an in-path
# function name after its own anchor line — a nested definition would displace the real
# extracted transform from the evaluated path and could read a mangling fix as absent. ---
for fn in escape_little_text sanitize_commentary cmd_post_content; do
  if awk 'NR > 1 && $0 ~ /^[[:space:]]*(function[[:space:]]+)?(escape_little_text|sanitize_commentary|cmd_post_content)[[:space:]]*[(]?[)]?[[:space:]]*[{]/ { found=1 } END { exit(found ? 0 : 1) }' \
       "$WORK/extract_check.$fn.sh"; then
    cannot "the extracted $fn() body contains a nested definition of an in-path function — the evaluated path cannot be trusted (decoy shape)"
  fi
done

# --- stub-bypass textual gate (EVIDENCE (iv)(c), F-6): literal absolute-path invocations of
# network/credential tools and /dev/tcp|/dev/udp in the extracted bodies are rejected BEFORE
# eval — absolute paths bypass both function stubs and PATH shims. ---
NET_TOOLS='curl wget nc netcat ssh scp sftp ftp telnet openssl git python3 python perl ruby node'
NET_TOOLS_RE=''
for t in $NET_TOOLS; do NET_TOOLS_RE="${NET_TOOLS_RE:+$NET_TOOLS_RE|}$t"; done
BYPASS_RE='(^|[[:space:];|&(="])/[^[:space:]]*/('"$NET_TOOLS_RE"')([^A-Za-z0-9_]|$)|/dev/(tcp|udp)'
ALL_BODIES="$ESC_BODY
$SAN_BODY
$POST_BODY"
if grep -qE "$BYPASS_RE" <<<"$ALL_BODIES"; then
  cannot "the extracted bodies invoke a network/credential tool via a literal absolute path or /dev/tcp|/dev/udp (stub-bypass form): $(grep -m1 -E "$BYPASS_RE" <<<"$ALL_BODIES")"
fi

# --- PATH shims (EVIDENCE (iv)(b), F-6): command-builtin-prefix, env-prefix, and indirect
# bare-word invocations skip function lookup and resolve via PATH, so the eval subshell runs
# with this shim directory prepended; each shim flags the call and exits 97 without ever
# execing the real binary. ---
SHIMDIR="$(mktemp -d "$WORK/shimbin.XXXXXXXX")" || cannot 'mktemp -d for the PATH shim directory failed'
BASH_BIN="$(command -v bash)"
LTLT15094_WORK="$WORK"
export LTLT15094_WORK
for t in $NET_TOOLS; do
  {
    printf '#!%s\n' "$BASH_BIN"
    printf 'printf "%%s\\n" "%s invoked via PATH (stub-bypass form: command/env prefix or indirect bare-word)" >> "$LTLT15094_WORK/network_calls"\n' "$t"
    printf 'exit 97\n'
  } > "$SHIMDIR/$t" || cannot "writing the PATH shim for $t failed"
  chmod +x "$SHIMDIR/$t" || cannot "chmod the PATH shim for $t failed"
done

# --- behavioral run: capture what cmd_post_content actually posts ------------------------------

MENTION='@[Name](urn:li:person:123)'
MARKER='LTLT15094INPUTMARKER' # probe input marker: the positive control tying the captured body to this run's --text input

# Dummy literal environment for the extracted body (no env-borne secrets are forwarded; these
# are probe-owned literals, mirroring what main() would have validated).
LINKEDIN_ALLOW_POST=true
LINKEDIN_PERSON_URN='123'
LINKEDIN_POST_MAX_LENGTH=3000
LINKEDIN_ACCESS_TOKEN='probe-dummy-token'
LINKEDIN_ORG_ACCESS_TOKEN='probe-dummy-token'
LINKEDIN_ORG_ID='123'
export LINKEDIN_ALLOW_POST LINKEDIN_PERSON_URN LINKEDIN_POST_MAX_LENGTH \
       LINKEDIN_ACCESS_TOKEN LINKEDIN_ORG_ACCESS_TOKEN LINKEDIN_ORG_ID

define_stubs() { # network/credential helpers: capture, flag, and NEVER reach the real thing
  post_request() { # capture arguments per call (namespaced; no stale file survives), succeed
    local n=0 i=0 a
    [[ -f "$WORK/post_calls" ]] && n="$(< "$WORK/post_calls")"
    n=$((n + 1))
    printf '%s' "$n" > "$WORK/post_calls"
    for a in "$@"; do
      i=$((i + 1))
      printf '%s' "$a" > "$WORK/post_call.$n.arg.$i"
    done
    printf '%s' "$i" > "$WORK/post_call.$n.argc"
    printf '{}'
    return 0
  }
  get_request() { return 0; } # sanctioned read helper, stubbed; no record write (round-1 F6: the get_calls write was dead — nothing read it)
  require_jq() { :; }
  require_credentials() { :; }
  require_org_credentials() { :; }
  linkedin_authed_curl() { printf 'linkedin_authed_curl\n' >> "$WORK/network_calls"; return 97; }
  handle_response() { printf 'handle_response\n' >> "$WORK/network_calls"; return 97; }
  report_transport_failure() { printf 'report_transport_failure\n' >> "$WORK/network_calls"; return 97; }
  curl() { printf 'curl\n' >> "$WORK/network_calls"; return 97; }
  wget() { printf 'wget\n' >> "$WORK/network_calls"; return 97; }
  nc() { printf 'nc\n' >> "$WORK/network_calls"; return 97; }
}

( # subshell: ONLY the extracted bodies are eval'd (RULING A(1)); stubs before AND after eval
  PATH="$SHIMDIR:$PATH" # F-6: shim directory first so command/env-prefix forms hit the shims
  define_stubs
  eval "$ESC_BODY"
  eval "$SAN_BODY"
  eval "$POST_BODY"
  define_stubs # re-assert: nothing the extracted text defined may displace a stub
  cmd_post_content --text "probe $MARKER $MENTION text"
) >"$WORK/run.out" 2>"$WORK/run.err"
run_rc=$?

# --- anomaly gates (RULING A(5)): every anomaly exits 3, never 0 -------------------------------

[[ ! -f "$WORK/network_calls" ]] \
  || cannot "a network/credential helper was reached in a gated form (stub or PATH shim): $(grep -m1 . "$WORK/network_calls")"

if grep -qE 'command not found|unbound variable|syntax error' "$WORK/run.err"; then
  cannot "the extracted body hit an anomaly: $(grep -m1 -E 'command not found|unbound variable|syntax error' "$WORK/run.err")"
fi

[[ "$run_rc" -eq 0 ]] \
  || cannot "the extracted cmd_post_content exited nonzero ($run_rc) under the probe harness"

[[ -f "$WORK/post_calls" ]] \
  || cannot 'cmd_post_content did not call post_request — no captured POST body exists (unrecognizable shape)'

# --- verdict: read the CAPTURED POST BODY, bound to this run's input (EVIDENCE (v), P2-D) ------
# Only captured arguments that decode as the JSON request body carrying this run's input marker
# are POST bodies; endpoints, headers, and every other argument are never read for the verdict.
# Captures are namespaced per post_request call, so no stale file survives across calls.

ncalls="$(< "$WORK/post_calls")"
body_count=0
c=0
while [[ "$c" -lt "$ncalls" ]]; do
  c=$((c + 1))
  argc="$(< "$WORK/post_call.$c.argc")"
  i=0
  while [[ "$i" -lt "$argc" ]]; do
    i=$((i + 1))
    dec="$(jq -r '.commentary // empty' < "$WORK/post_call.$c.arg.$i" 2>/dev/null)"
    if [[ -n "$dec" ]] && grep -qF "$MARKER" <<<"$dec"; then
      body_count=$((body_count + 1))
      printf '%s' "$dec" > "$WORK/body.$body_count"
    fi
  done
done

if [[ "$body_count" -eq 0 ]]; then
  cannot 'no captured post_request argument decodes as a JSON POST body carrying the probe input marker — unrecognizable captured shape (the verdict reads the POST body only)'
fi

# Per captured body: raw markup wins (defect absent for that body); else a recognizable
# backslash-escaped mangled form means defect present; anything else is unrecognizable.
mangled_re='@\\{0,2}\[Name\\{0,2}\]\\{0,2}\(urn:li:person:123\\{0,2}\)'
any_mangled=0
raw_count=0
b=0
while [[ "$b" -lt "$body_count" ]]; do
  b=$((b + 1))
  if grep -qF "$MENTION" < "$WORK/body.$b"; then
    raw_count=$((raw_count + 1))
  elif grep -qE "$mangled_re" < "$WORK/body.$b"; then
    any_mangled=1
  fi
done

if [[ "$any_mangled" -eq 1 ]]; then
  DETAIL="ACTION REQUIRED: the captured POST body mangles the Little Text mention markup before POST /rest/posts (behavioral check).
- post_request arguments captured per call; a captured POST body bound to the probe input carries the mention in escaped (mangled) form, not the raw markup
Next: the code fix is tracked on #15094 and lands in that issue's own cycle; this probe detects only."
  emit ACTION_REQUIRED 5
fi

if [[ "$raw_count" -eq "$body_count" ]]; then
  DETAIL="PASS: the captured POST body carries the raw unmangled mention markup ($MENTION verbatim) and is bound to this run's input marker; the mangling defect is behaviorally absent."
  emit PASS 0
fi

cannot 'a captured POST body bound to the probe input carries the mention markup in neither raw nor a recognizable mangled form (or only some captured bodies do)'
