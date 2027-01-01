#!/usr/bin/env bash
# Follow-through verification for #15094: the Little Text mention-markup mangling defect in
# plugins/soleur/skills/community/scripts/linkedin-community.sh is absent.
#
# Why a probe: #15094 tracks that escape_little_text() unconditionally escapes [ ] ( ) and
# cmd_post_content() applies it to all commentary before POST /rest/posts, so Little Text
# mention markup (@[Name](urn:...)) arrives MANGLED (brackets escaped) in the POST body. The
# code fix is scoped to that issue's own cycle; this probe DETECTS ONLY and edits nothing.
#
# DESIGN (CTO ruling 2027-01-01, RULING A; round-2 class fix; ROUND-3 CONTRACT NARROWING per
# the ADR-267 lead ruling on decision-challenges rows 11/12): exit 0 requires POSITIVE
# behavioral evidence of the cure — absence of signal never suffices, every textual limb may
# only push the verdict toward 3 or 5, and unrecognized or ambiguous shapes exit 3, never 0.
# Only exit 0 closes the tracker; humans close GitHub issues — that is the safety net.
# The behavioral check is extract-and-eval:
#   - extract_fn pulls the column-0-anchored bodies of escape_little_text(),
#     sanitize_commentary(), cmd_post_content(), post_request(), and linkedin_authed_curl()
#     from ONE read of the target; ONLY those extracted bodies are eval'd, in a subshell,
#     never the whole file (RULING A(1): no top-level code runs). sanitize_commentary,
#     post_request, and linkedin_authed_curl are IN-PATH code on the request-body path, not
#     network leaves: they are extracted and eval'd like escape_little_text and are NEVER
#     stubbed — a pass-through stub would delete a real transformation from the evaluated
#     path and read a mangling fix as absent (round-1 P1-C; round-2 class 6 demonstrated the
#     same hole with the mangling relocated into the stubbed post_request). If any
#     extraction fails, the probe exits 3, never 0, never a stub.
#   - The ONLY stub on the request path is the true network boundary: the curl binary call
#     itself (plus wget/nc). The boundary stub records the exact wire payload (-d argument)
#     of EVERY call into per-call namespaced files (wire_call.<n>.*), so the captured payload
#     IS the POST body — body-ness is structural, not inferred from JSON-ness or from marker
#     presence (round-2 class 11). It never execs the real binary; the probe makes NO real
#     network call. Credential helpers (require_*, _bearer_ok) and response-side helpers
#     (handle_response, report_transport_failure) remain stubbed; any reach of the latter
#     two is flagged as an anomaly (3).
#   - Stubs are defined BEFORE eval and re-asserted AFTER eval (RULING A(2)).
#   - Stub-bypass gates (round-1 F-6, round-2 class 9): function stubs catch bare-word
#     helper calls; a PATH shim directory prepended inside the eval subshell flags
#     command/env-prefix and indirect bare-word invocations of the listed network/credential
#     tools; PATH is made READONLY inside the subshell so a body-level standalone/exported
#     PATH reassignment cannot shadow the shims (the assignment kills the subshell, rc!=0,
#     anomaly gate => 3); a textual gate on the extracted bodies rejects literal
#     absolute-path invocations of those tools (any quoting: bare, single-, double-quoted,
#     backticked) and /dev/tcp|/dev/udp forms BEFORE anything evals; a decoy gate rejects
#     any extracted body that (re)defines an in-path OR stubbed function name at ANY
#     position (including shared-line definitions — round-2 class 4), so a nested definition
#     cannot displace the real extracted transform or a stub from the evaluated path.
#   - Extraction integrity (round-2 class 8): the definition line must be EXACTLY
#     `name() {` at column 0 — a one-liner definition (`name() { ...; }`) is rejected at the
#     anchor (it would otherwise over-capture the extraction and execute top-level target
#     code at eval) — and the body must terminate at a column-0 `}` and pass bash -n.
#   - The extracted cmd_post_content is invoked with LINKEDIN_ALLOW_POST=true and a --text
#     carrying a probe input marker plus @[Name](urn:li:person:123); the verdict reads the
#     CAPTURED WIRE BODY at the boundary, per call, MANGLED FORMS FIRST (round-2 class 12):
#       any recognizable mangle shape (backslash-escaped mention incl. escaped-@,
#         bracket-deletion, entity/percent-encoding) in any captured wire body
#                                => defect PRESENT  => exit 5 (mangled wins over raw)
#       every captured wire body carries the raw exact markup AND this run's input marker
#                                => defect ABSENT   => exit 0 (positive control)
#       anything else / mixed / unrecognizable / anomaly
#                                => CANNOT ESTABLISH => exit 3, never 0 (RULING A(4)(5))
#
# Exit semantics (sweep-followthroughs.sh contract; CTO ruling 2027-01-01, decision-challenges
# row 1):
#   0 PASS              every captured POST wire body carries the raw unmangled mention markup
#                       and is bound to this run's input marker (positive behavioral evidence)
#   3 CANNOT ESTABLISH target unreadable, a function missing/truncated/unrecognizable
#                       (incl. one-liner definitions), a tool missing, an eval anomaly, a
#                       network/credential helper reached in a gated form, a decoy definition,
#                       or an unrecognized/mixed captured shape
#   5 ACTION REQUIRED   a captured POST wire body carries the mention markup in a recognizable
#                       mangled form
# Never 1: a present defect is an expected own-cycle-remediation state, not a regression.
# Never a vacuous 0: every path that cannot affirmatively demonstrate the cure exits 3 or 5.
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
# EVIDENCE (i) extraction integrity: each extracted body must be non-empty, start at a line
# that is EXACTLY the column-0 `name() {` anchor (one-liner and annotated anchors are
# rejected — round-2 class 8), terminate at a column-0 `}`, and pass bash -n. Truncation or
# anomaly => exit 3.
# EVIDENCE (ii) comment-satisfied signatures: NO code-signature textual limb remains in
# this probe (RULING A(6) removed D1/D2 entirely; the verdict reads only captured runtime
# behavior), so no comment — full-line or trailing — can satisfy a signature. The .test.sh
# trailing-comment worlds pin this behaviorally.
# EVIDENCE (iii) tool preconditions: command -v for every tool the probe depends on; any
# missing => exit 3.
# EVIDENCE (iv) stub-bypass and decoy gates — exactly what is enforced, no more:
# (a) function stubs catch bare-word calls of the stubbed helpers;
# (b) PATH shims (curl wget nc netcat ssh scp sftp ftp telnet openssl git python3 python
#     perl ruby node) catch command-builtin-prefix, env-prefix, and variable-indirect
#     bare-word invocations of those tools inside the eval'd bodies — the shim flags the
#     call and exits 97, it never execs the real binary; PATH is readonly inside the eval
#     subshell, so standalone or exported body-level PATH reassignment kills the subshell
#     (rc!=0 => anomaly gate => 3) instead of shadowing the shims;
# (c) a textual gate on the extracted bodies rejects literal absolute-path invocations of
#     those tools — bare, single-quoted, double-quoted, or backticked — and /dev/tcp|/dev/udp
#     before eval;
# (d) a decoy gate rejects any extracted body whose lines after its own anchor define an
#     in-path function name (escape_little_text / sanitize_commentary / cmd_post_content /
#     post_request / linkedin_authed_curl) or a stubbed name (curl / wget / nc / get_request /
#     require_* / _bearer_ok / handle_response / report_transport_failure) at ANY position,
#     including shared-line definitions.
# EVIDENCE (v) body binding (round-3, classes 6/11/12): post_request and linkedin_authed_curl
# are extracted and eval'd in-path; the only stub on the request path is the curl binary
# call. The boundary stub records the exact -d wire payload of every call, per call, into
# namespaced files — the captured payload IS the POST body, so body-ness and marker-binding
# resolve structurally. The verdict evaluates EVERY captured wire body, mangled forms first:
# any recognizable mangle shape => 5 (mangled wins, per call and across calls); all bodies
# raw exact markup + this run's input marker => 0; mixed or unrecognizable => 3.
#
# CREDENTIAL POSTURE: none. No secrets= clause; no real network; dummy literal env only.
# TARGET RESOLUTION: $LINKEDIN_COMMUNITY_SCRIPT when set (fixture override for the .test.sh
# suite), else <checkout-root>/plugins/soleur/skills/community/scripts/linkedin-community.sh
# with the root from git rev-parse --show-toplevel (derivable under env -i).
#
# RESIDUAL (stated, not silent; the tracker stays open because only exit 0 closes it, and
# humans close GitHub issues — that is the safety net):
# (1) a fix that mangles the mention into a form that is neither the raw markup nor one of
#     the recognizable mangle shapes of EVIDENCE (v) (e.g. a profile-link rewrite, an
#     identity-preserving placeholder, a fold-split mention) reads CANNOT ESTABLISH (3) —
#     fail-safe, human review at re-eval, never a false close.
# (2) transforms relocated into helpers that are NOT extracted remain unevaluated:
#     get_request is a pass-through stub (return 0) — a shape that routes posting through
#     it captures no wire body and reads 3; handle_response / report_transport_failure are
#     stubbed and ANY reach is flagged => 3; require_* and _bearer_ok are credential-helper
#     stubs (they guard credentials, they never transform the body; _bearer_ok's HEAD
#     definition is a one-liner, which extraction rejects, so it is stubbed rather than
#     extracted).
# (3) the eval runs under the probe's own `set -uo pipefail` (no -e); this is required for
#     the behavioral semantics and is part of the accepted execution risk above.
# (4) stub-bypass forms OUTSIDE the enforced set of EVIDENCE (iv) are accepted execution
#     risk under RULING A's recorded trust boundary, NOT detected: temporary env-prefix PATH
#     assignment (`PATH=/x command curl`), `env PATH=/x curl`, variable-indirect absolute
#     paths (`c=/usr/bin; $c/curl`), unlisted external binaries, absolute paths constructed
#     at runtime (concatenation, $(), eval) that avoid the textual gate's literal forms,
#     bash -c / xargs wrappers that resolve unlisted names, direct reads of HOME-resident
#     files by eval'd code, and forgery of the $WORK capture files by eval'd code
#     (LTLT15094_WORK is exported so the PATH shims can find it). Standalone or exported
#     PATH reassignment IS blocked (readonly PATH, EVIDENCE (iv)(b)).
# (5) call-time nested definitions constructed DYNAMICALLY (eval, concatenated names)
#     evade the textual decoy gate — accepted adversarial residual; textual nested
#     definitions at any position (including shared-line) of in-path or stubbed names are
#     rejected => 3 (EVIDENCE (iv)(d)).
# (6) extraction over-capture via a MULTI-LINE definition whose closing brace is not at
#     column 0 can still swallow following top-level code when the swallowed region defines
#     no in-path or stubbed name — adversarial malformed-target shape; one-liner definitions
#     are rejected at the anchor (EVIDENCE (i)).
# (7) boundary payload recognition covers -d / --data / --data-binary / --data-raw as
#     SEPARATE arguments; joined (-dDATA) or other payload flags (--json, --upload-file)
#     capture no body => 3. A boundary call with no request-body payload is flagged as an
#     unexpected shape => 3.
# (8) multi-call post shapes are evaluated per call from the per-call boundary captures (no
#     stale files: fresh WORK per run, namespaced per call): any mangled => 5; all
#     raw+marked => 0; mixed or unrecognizable => 3.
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
for tool in bash awk grep cat git sed jq mktemp tr wc rm chmod tail; do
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

# --- extract with integrity gate (RULING EVIDENCE (i); round-2 class 8) -----------------------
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
  [[ "$first" == "$name() {" ]] || return 1          # EXACT column-0 anchor: a one-liner
                                                    # `name() { ...; }` or an annotated anchor
                                                    # is rejected (class 8: one-liners
                                                    # over-capture and run top-level code)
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

POSTREQ_BODY="$(extract_fn post_request)"
check_extract post_request "$POSTREQ_BODY" \
  || cannot 'post_request() missing, truncated, or unrecognizable in the target file (in-path request helper, round-3 class 6/11: extracted and evaluated in-path like the text transforms — fail safe to 3, never stubbed to a pass-through that would hide body construction)'

AUTHCURL_BODY="$(extract_fn linkedin_authed_curl)"
check_extract linkedin_authed_curl "$AUTHCURL_BODY" \
  || cannot 'linkedin_authed_curl() missing, truncated, or unrecognizable in the target file (in-path transport wrapper: only the curl/wget binary call below it is stubbed)'

# --- decoy gate (EVIDENCE (iv)(d), round-2 class 4): no extracted body may (re)define an
# in-path OR stubbed function name after its own anchor line, at ANY position (including
# shared-line definitions) — a nested definition would displace the real extracted transform
# or a stub from the evaluated path and could read a mangling fix as absent. ---
DECOY_NAMES='escape_little_text sanitize_commentary cmd_post_content post_request linkedin_authed_curl curl wget nc get_request require_jq require_credentials require_org_credentials _bearer_ok handle_response report_transport_failure'
DECOY_NAMES_RE=''
for t in $DECOY_NAMES; do DECOY_NAMES_RE="${DECOY_NAMES_RE:+$DECOY_NAMES_RE|}$t"; done
DECOY_RE='(^|[^A-Za-z0-9_])(function[[:space:]]+)?('"$DECOY_NAMES_RE"')[[:space:]]*(\(\))?[[:space:]]*\{'
for fn in escape_little_text sanitize_commentary cmd_post_content post_request linkedin_authed_curl; do
  if awk 'NR > 1' "$WORK/extract_check.$fn.sh" | grep -qE "$DECOY_RE"; then
    cannot "the extracted $fn() body contains a nested (re)definition of an in-path or stubbed function name (any position, incl. shared-line) — the evaluated path cannot be trusted (decoy shape)"
  fi
done

# --- stub-bypass textual gate (EVIDENCE (iv)(c), F-6/class 9): literal absolute-path
# invocations of network/credential tools (bare, single-quoted, double-quoted, backticked)
# and /dev/tcp|/dev/udp in the extracted bodies are rejected BEFORE eval — absolute paths
# bypass both function stubs and PATH shims. ---
NET_TOOLS='curl wget nc netcat ssh scp sftp ftp telnet openssl git python3 python perl ruby node'
NET_TOOLS_RE=''
for t in $NET_TOOLS; do NET_TOOLS_RE="${NET_TOOLS_RE:+$NET_TOOLS_RE|}$t"; done
BYPASS_RE='(^|[[:space:];|&(="'\''`])/[^[:space:]]*/('"$NET_TOOLS_RE"')([^A-Za-z0-9_]|$)|/dev/(tcp|udp)'
ALL_BODIES="$ESC_BODY
$SAN_BODY
$POST_BODY
$POSTREQ_BODY
$AUTHCURL_BODY"
if grep -qE "$BYPASS_RE" <<<"$ALL_BODIES"; then
  cannot "the extracted bodies invoke a network/credential tool via a literal absolute path (any quoting) or /dev/tcp|/dev/udp (stub-bypass form): $(grep -m1 -E "$BYPASS_RE" <<<"$ALL_BODIES")"
fi

# --- PATH shims (EVIDENCE (iv)(b), F-6/class 9): command-builtin-prefix, env-prefix, and
# indirect bare-word invocations skip function lookup and resolve via PATH, so the eval
# subshell runs with this shim directory prepended and PATH readonly; each shim flags the
# call and exits 97 without ever execing the real binary. ---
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
MARKER='LTLT15094INPUTMARKER' # probe input marker: the positive control tying a captured wire body to this run's --text input

# Dummy literal environment for the extracted bodies (no env-borne secrets are forwarded; these
# are probe-owned literals, mirroring what main() would have validated). LINKEDIN_API and
# LINKEDIN_API_VERSION are top-level readonly assignments in the target — NOT eval'd (RULING
# A(1)) — so the probe supplies dummy literals for them here.
LINKEDIN_ALLOW_POST=true
LINKEDIN_PERSON_URN='123'
LINKEDIN_POST_MAX_LENGTH=3000
LINKEDIN_ACCESS_TOKEN='probe-dummy-token'
LINKEDIN_ORG_ACCESS_TOKEN='probe-dummy-token'
LINKEDIN_ORG_ID='123'
LINKEDIN_API='https://api.linkedin.com'
LINKEDIN_API_VERSION='202602'
export LINKEDIN_ALLOW_POST LINKEDIN_PERSON_URN LINKEDIN_POST_MAX_LENGTH \
       LINKEDIN_ACCESS_TOKEN LINKEDIN_ORG_ACCESS_TOKEN LINKEDIN_ORG_ID \
       LINKEDIN_API LINKEDIN_API_VERSION

define_stubs() { # the TRUE network boundary (the curl/wget binary call) + credential and
                 # response-side helpers: capture, flag, and NEVER reach the real thing
  curl() { # BOUNDARY STUB (round-3 class 6/11): record the exact wire payload of EVERY call,
           # per call, namespaced; never exec the real binary
    local n=0 i=0 a prev='' payload='' hasbody=0
    [[ -f "$WORK/wire_calls" ]] && n="$(< "$WORK/wire_calls")"
    n=$((n + 1))
    printf '%s' "$n" > "$WORK/wire_calls"
    for a in "$@"; do
      i=$((i + 1))
      printf '%s' "$a" > "$WORK/wire_call.$n.arg.$i"
      case "$prev" in
        -d|--data|--data-binary|--data-raw) payload="${payload:+$payload&}$a"; hasbody=1 ;;
      esac
      prev="$a"
    done
    printf '%s' "$i" > "$WORK/wire_call.$n.argc"
    printf '%s' "$hasbody" > "$WORK/wire_call.$n.hasbody"
    if [[ "$hasbody" -eq 1 ]]; then
      printf '%s' "$payload" > "$WORK/wire_call.$n.body"
    else
      # a boundary call with no request-body payload is an unexpected shape: flag it (fail-safe)
      printf 'curl invoked with no -d request-body payload (unexpected boundary shape)\n' >> "$WORK/network_calls"
    fi
    # canned success response: body line + status line (callers parse the last line as the code)
    printf '{"probe_stub":true}\n201\n'
    return 0
  }
  wget() { printf 'wget\n' >> "$WORK/network_calls"; return 97; }
  nc() { printf 'nc\n' >> "$WORK/network_calls"; return 97; }
  get_request() { return 0; } # sanctioned read helper, stubbed; not on the POST-body path (round-1 F6: no dead record write)
  require_jq() { :; }
  require_credentials() { :; }
  require_org_credentials() { :; }
  _bearer_ok() { return 0; } # credential-shape guard, stubbed (its HEAD definition is a one-liner, which extraction rejects); it never transforms the body
  handle_response() { printf 'handle_response\n' >> "$WORK/network_calls"; return 97; }
  report_transport_failure() { printf 'report_transport_failure\n' >> "$WORK/network_calls"; return 97; }
}

( # subshell: ONLY the extracted bodies are eval'd (RULING A(1)); stubs before AND after eval
  PATH="$SHIMDIR:$PATH" # F-6: shim directory first so command/env-prefix forms hit the shims
  readonly PATH # class 9: a body-level standalone/exported PATH reassignment cannot shadow
                # the shims — the assignment kills the subshell (rc!=0) => anomaly gate => 3
  define_stubs
  eval "$ESC_BODY"
  eval "$SAN_BODY"
  eval "$POST_BODY"
  eval "$POSTREQ_BODY"
  eval "$AUTHCURL_BODY"
  define_stubs # re-assert: nothing the extracted text defined may displace a stub
  cmd_post_content --text "probe $MARKER $MENTION text"
) >"$WORK/run.out" 2>"$WORK/run.err"
run_rc=$?

# --- anomaly gates (RULING A(5)): every anomaly exits 3, never 0 -------------------------------

[[ ! -f "$WORK/network_calls" ]] \
  || cannot "a network/credential helper was reached in a gated form (stub, PATH shim, or unexpected boundary shape): $(grep -m1 . "$WORK/network_calls")"

if grep -qE 'command not found|unbound variable|syntax error' "$WORK/run.err"; then
  cannot "the extracted body hit an anomaly: $(grep -m1 -E 'command not found|unbound variable|syntax error' "$WORK/run.err")"
fi

[[ "$run_rc" -eq 0 ]] \
  || cannot "the extracted cmd_post_content exited nonzero ($run_rc) under the probe harness"

[[ -f "$WORK/wire_calls" ]] \
  || cannot 'no network-boundary call was captured — cmd_post_content never reached the transport boundary (unrecognizable shape)'

# --- verdict: read the CAPTURED WIRE BODY at the network boundary (EVIDENCE (v), classes
# 6/11/12). post_request and linkedin_authed_curl were eval'd in-path; the -d payload captured
# at the curl boundary stub IS the POST body. Every call is evaluated from its own namespaced
# capture (no stale files). MANGLED FORMS ARE CHECKED FIRST: any recognizable mangle shape =>
# 5 (mangled wins over raw, per call and across calls); raw exact markup counts toward 0 only
# with the positive control tying that wire body to this run's input marker; anything else => 3.

ncalls="$(< "$WORK/wire_calls")"
body_count=0
c=0
while [[ "$c" -lt "$ncalls" ]]; do
  c=$((c + 1))
  [[ -f "$WORK/wire_call.$c.hasbody" ]] \
    || cannot "boundary capture $c lacks its metadata file (corrupt capture)"
  [[ "$(< "$WORK/wire_call.$c.hasbody")" -eq 1 ]] || continue # no -d payload: not a request body
  [[ -f "$WORK/wire_call.$c.body" ]] \
    || cannot "boundary capture $c claims a request body but has no payload file (corrupt capture)"
  body_count=$((body_count + 1))
done

[[ "$body_count" -gt 0 ]] \
  || cannot 'no captured boundary call carries a request-body payload (-d) — no POST body exists to evaluate (unrecognizable shape)'

# Recognizable mangle shapes (class 12). BS_RE: the mention span with at least one
# backslash-escaped special char (covers the backslash-escaped mention and the escaped-@
# neutralization; zero-or-more backslashes at the other positions, so JSON-doubled and
# jq-decoded forms both match). BRDEL_RE: bracket-deletion residue. ENC_RE: entity/percent-
# encoded mention forms.
BS_RE='(\\+@\\*\[Name\\*\]\\*\(urn:li:person:123\\*\)|\\*@\\+\[Name\\*\]\\*\(urn:li:person:123\\*\)|\\*@\\*\[Name\\+\]\\*\(urn:li:person:123\\*\)|\\*@\\*\[Name\\*\]\\+\(urn:li:person:123\\*\)|\\*@\\*\[Name\\*\]\\*\(urn:li:person:123\\+\))'
BRDEL_RE='@Name[^A-Za-z0-9]{0,4}urn:li:person:123'
ENC_RE='(@(%[0-9A-Fa-f]{2}|&#[0-9]+;|&[A-Za-z]{2,};)Name|(%40|&#64;|&commat;)\\*(\[|%5[Bb]|&#91;|&lbrack;)Name|@\\*\[Name\\*\]\\*\(urn[^)]{0,60}(%3[Aa]|&#[0-9]+;|&[A-Za-z]{2,};)[^)]{0,60}\))'

mangled_any=0
unrecognizable=0
raw_marked=0
c=0
while [[ "$c" -lt "$ncalls" ]]; do
  c=$((c + 1))
  [[ "$(< "$WORK/wire_call.$c.hasbody")" -eq 1 ]] || continue
  wire="$(cat "$WORK/wire_call.$c.body")"
  dec="$(jq -r '.commentary // empty' < "$WORK/wire_call.$c.body" 2>/dev/null)"
  evaltext="$wire
$dec"
  if grep -qE "$BS_RE" <<<"$evaltext" || grep -qE "$BRDEL_RE" <<<"$evaltext" || grep -qE "$ENC_RE" <<<"$evaltext"; then
    mangled_any=1 # mangled wins: checked before the raw form, per call and across calls
  elif grep -qF "$MENTION" <<<"$evaltext"; then
    if grep -qF "$MARKER" <<<"$evaltext"; then
      raw_marked=$((raw_marked + 1))
    else
      unrecognizable=1 # raw markup but NOT tied to this run's input marker (positive control fails)
    fi
  else
    unrecognizable=1 # neither raw nor a recognizable mangle shape
  fi
done

if [[ "$mangled_any" -eq 1 ]]; then
  DETAIL="ACTION REQUIRED: a captured POST wire body mangles the Little Text mention markup before POST /rest/posts (behavioral check at the network boundary).
- post_request and linkedin_authed_curl were extracted and eval'd in-path; the exact -d wire payload was captured per call at the curl boundary stub; a captured body carries the mention in a recognizable mangled form, not the raw markup
Next: the code fix is tracked on #15094 and lands in that issue's own cycle; this probe detects only."
  emit ACTION_REQUIRED 5
fi

if [[ "$unrecognizable" -eq 1 ]]; then
  cannot 'a captured POST wire body carries the mention markup in neither raw nor a recognizable mangled form, or carries raw markup without the input marker of this run, or only some captured bodies do (mixed/unrecognizable shape)'
fi

if [[ "$raw_marked" -eq "$body_count" ]]; then
  DETAIL="PASS: every captured POST wire body carries the raw unmangled mention markup ($MENTION verbatim) and is bound to this run's input marker; the mangling defect is behaviorally absent."
  emit PASS 0
fi

cannot 'a captured POST wire body is raw but not bound to the input marker of this run (positive control fails)'
