#!/usr/bin/env bash
# Follow-through verification for #15095: both tracked defects in
# plugins/soleur/skills/community/scripts/linkedin-community.sh are absent.
#
# Why a probe: #15095 tracks (1) cmd_post_content() printing "Post created successfully."
# unconditionally after post_request with no check of the request result and no read-back
# (silent-2xx — HTTP 201 with empty body is valid while a mention may not have converted),
# and (2) cmd_fetch_activity()'s comment claiming no inbound filter is needed while none is
# implemented. The code fixes are scoped to that issue's own cycle; this probe DETECTS ONLY
# and edits nothing.
#
# DESIGN (CTO ruling 2027-01-01, RULING A + DISSENT 1 + DISSENT 2; ROUND-3 CONTRACT NARROWING
# per the ADR-267 lead ruling; ROUND-4 must-fix set per the ADR-267 escalated-panel lead
# decision): exit 0 requires POSITIVE BEHAVIORAL EVIDENCE of the cure on BOTH limbs.
# Absence of signal never suffices for 0. Every textual limb (claim/marker/error
# vocabularies, comment harvesting) may only push the verdict toward 3 or 5 — NEVER toward 0.
# Unrecognized or ambiguous shapes exit 3, never 0. Exit 0 is a HUMAN-REVIEW SIGNAL: under
# the round-4 lead decision the #15094/#15095 enrollment directives carry autoclose=never —
# the sweeper posts the PASS evidence and leaves the tracker OPEN; humans close GitHub
# issues. Exit 0 must therefore be ACCURATE: no demonstrated shape may read 0 without
# positively evaluating the cure.
#   S1 (silent-2xx) is BEHAVIORAL, DIFFERENTIAL, and THREE-ARMED (round-4 must-fix 2): the
#   extracted cmd_post_content() is eval'd in THREE subshell arms with every helper call
#   recorded in order —
#     (F) failed-post arm:      post_request stubbed to rc=1, empty stdout (transport failure);
#     (X) silent-2xx arm:       post_request stubbed to rc=0 with stdout body {} — byte-faithful
#                                to the real helper's no-x-restli-id path (rc=0 transport success
#                                with a null/empty post_urn body — interface-identical to success
#                                at post_request, which is exactly the tracked defect scenario);
#     (S) valid-post arm:       post_request stubbed to rc=0 with stdout body
#                                {"post_urn": "urn:li:share:<per-run token>"} — faithful to the
#                                real helper's success shape (post_urn keyed, per the real
#                                post_request/handle_response contract). ROUND-5 (verifier
#                                F2): the three arms' stub bodies are BYTE-IDENTICAL — they
#                                log to RELATIVE paths inside a per-arm working directory
#                                the parent cd's into before each eval, and the arm behavior
#                                (post_request's rc and stdout body) is read from per-arm
#                                files there, so the stub function text carries no arm
#                                signal (declare -f introspection finds nothing).
#   Classification order on the S1 arms (round-4 must-fix 1 + 2; round-5 NON-VALID-ARM
#   CONTENT GATE per the ADR-267 fresh-eyes verification pass, finding F1):
#     1. gates (shim/network/anomaly/post-called-in-every-arm) fail closed to 3;
#     2. the recognized success line emitted on ANY non-valid arm (F or X) => defect PRESENT
#        (5) — checked FIRST, before any absent evidence;
#     3. NON-VALID-ARM CONTENT GATE (round-5): every non-empty captured line (stdout AND
#        stderr) of the non-valid arms is classified per line BEFORE any evidence limb is
#        consulted. Only positively error-shaped lines — or no output at all — leave the
#        evidence limbs reachable: any claim-shaped line (completion-claim vocabulary)
#        => defect PRESENT (5); a mixed claim+error line => veto (3, disclosed wording
#        sensitivity); any OTHER non-empty line (unrecognized — e.g. a reworded success
#        claim outside both recognizer vocabularies such as "All set!") => veto (3).
#        The claim/error vocabularies (CLAIM_RE / ERR_RE) are finite disclosed word lists;
#        the GATE is what fails closed — a line outside both lists vetoes 'absent' instead
#        of riding an evidence limb to exit 0 (the round-4 vocabulary-bound gap);
#     4. 'absent' requires POSITIVE evidence, exactly one of: (a) differential emission —
#        the recognized success line is emitted in the valid arm and suppressed in BOTH
#        non-valid arms, whose captured output carried nothing but positively error-shaped
#        lines or nothing at all (content gate) — the success claim is wired to the request
#        result AND the conversion; (b) differential exit status — non-zero in BOTH
#        non-valid arms and zero in the valid arm (failure and non-conversion both
#        propagated); (c) an error-branch helper call (handle_response /
#        report_transport_failure) after the post call in BOTH non-valid arms' ordered logs
#        and not in the valid arm's log;
#     5. any other outcome => 3 or 5, never 0. Error-shaped output text NEVER counts as
#        suppression evidence; a token post-post get_request is NOT error-handling evidence
#        (the call-order gate is kept for classification detail only); claim-shaped, mixed,
#        unrecognized, or error-only output with no positive evidence => unevaluable (3).
#   S2 filter limb is BEHAVIORAL (DISSENT 2): get_request is stubbed to return a body whose
#   commentary carries the per-run randomized mention TWICE (at commentary start and
#   mid-commentary, space-flanked by the per-run sentinels) plus a clean companion element;
#   the extracted cmd_fetch_activity() is eval'd and its CAPTURED OUTPUT — stdout AND stderr,
#   newline-flattened — is read. DECODE-THEN-MATCH (round-4 must-fix 3): the raw-mention and
#   identity-remnant checks run on the raw flattened output AND on up to two rounds of
#   percent-decoded forms, so full/within-word/mixed percent-encoding of the mention cannot
#   evade detection while identity flows decodably. 'implemented' (the ONLY route to
#   S2-absent) requires the POSITIVE CONTROL on the raw output: rc=0, get_request called,
#   captured output non-empty, the companion element AND the mention-bearing element AND
#   both sentinels all present, no raw mention, and no identity remnant in ANY checked form.
#   Identity-aware remnant detection (derived from the per-run inputs): the mention name
#   token (word-bounded), the person URN namespace, the person-id digit tail (zero-pad
#   tolerant), the person id in any urn:li:<ns>:<id> context (namespace-swap tolerant), the
#   person id in base64 and hex form, /in/ profile links, @-bracket residue —
#   case-insensitive where safe. Identity still flowing in any captured stream or decoded
#   form => the filter is NOT demonstrated. RAW-MENTION MAPPING (round-4 must-fix 4): a
#   positively observed raw mention in the captured output (raw or percent-decoded form)
#   with no demonstrated filter => PRESENT (5), the claim limb aside, and the DETAIL states
#   the observation; an altered-form remnant => unevaluable (3), never 'implemented'.
#   S2 claim limb stays TEXTUAL (DISSENT 1) over the quote-aware extracted COMMENT text of
#   cmd_fetch_activity() (full-line AND trailing comments), but under the narrowing it can
#   only push toward 3 or 5, never 0, and only when no raw mention was positively observed:
#     confident claim PRESENT + no demonstrated filter => 5 (claim-shaped text standing)
#     marker text present (affirmative, negated, or ambiguous — a negated marker such as
#       "We do not review mentions" is claim-shaped text, never safeguard evidence) with no
#       confident claim => 3 (textual documentation never establishes absence; human review)
#     extended claim class => EXTENDED_CLASS_VERDICT ('unevaluable', 3)
#     anything else => 3. Honest re-documentation NO LONGER auto-closes the tracker.
#
# RULING-TENSION RESOLUTION (recorded, reviewable): DISSENT 1's literal text extends the
# claim-PRESENT vocabulary to contractions (don't/doesn't/isn't/aren't + need/require) and
# "pointless"/"useless" wordings, which would read 5 for e.g. "we don't need an inbound
# filter"; the ruling's suite row (c) binds that same example to 3 (NOT 5, NOT 0). This
# probe implements row (c): the extended vocabulary IS implemented as a recognizer (its
# matches are named in the CANNOT ESTABLISH detail) but extended-class matches route to
# cannot-establish, never 0 and never an asserted 5. Flip constant:
# EXTENDED_CLASS_VERDICT below ('unevaluable' per row (c); 'present' = literal DISSENT 1).
#
# Exit semantics (sweep-followthroughs.sh contract; CTO ruling 2027-01-01, row 1; round-4
# lead decision — exit 0 no longer auto-closes this tracker):
#   0 PASS              BOTH limbs are evaluated and affirmatively demonstrated absent via
#                       positive behavioral evidence; the evidence is posted for HUMAN
#                       REVIEW (autoclose=never on this enrollment; humans close #15095)
#   3 CANNOT ESTABLISH target unreadable, a function missing/truncated/one-liner/
#                       unrecognizable/duplicated at column 0, a tool missing, an eval
#                       anomaly, a network/credential tool invocation in a bypass form
#                       (command/env builtin prefix, absolute path, /dev/tcp|/dev/udp) or a
#                       bare unstubbed network tool inside the eval'd bodies, a PATH-shim
#                       flag, a body referencing probe-internal harness state, or either
#                       limb unevaluable (and none present)
#   5 ACTION REQUIRED   either defect condition is present — never 0 on a partial fix
# Never 1: a present defect is an expected own-cycle-remediation state, not a regression.
# Never a vacuous 0: every path that cannot positively demonstrate both cures exits 3 or 5.
#
# EXECUTION-RISK ACCEPTANCE (RULING A, recorded as required; wording states exactly what is
# enforced): this probe executes whatever function body sits at the pinned path on main at
# sweep time. Accepted because the trust boundary is unchanged: the sweeper already executes
# repo-owned code from the same checkout. Credential posture, precisely: the enrollment
# directive carries no secrets= clause, so no env-borne secrets are forwarded and all
# LINKEDIN_* values the probe sets are dummy literals — BUT the sweeper's env -i launcher
# forwards HOME, so HOME-resident files (e.g. ~/.netrc) remain READABLE by the eval'd body.
# The mitigations, precisely enforced: (1) a static bypass-form gate — command/env builtin
# prefix with the tool name immediately following, unquoted literal absolute paths,
# /dev/tcp|/dev/udp, or a bare unstubbed network tool at line start or after ;|& inside the
# eval'd bodies => exit 3 BEFORE any run; (2) a PATH shim directory prepended inside every
# eval subshell — listed network/credential tool names resolved via PATH (including
# command/env-prefix forms, env VAR= assignment prefixes, and $( ) positions) hit a shim
# that flags the call and exits 97 without ever execing the real binary; (3) readonly PATH
# inside every eval subshell (round-4 must-fix 9, mirroring probe 15094) — a body-level
# PATH assignment or prepend kills the subshell (rc!=0 => 3); (4) pre-eval stubs for every
# network/credential helper, re-asserted after eval; (5) a static gate refusing any extracted
# body that references probe-internal harness state (LTSF15095_RUN / LTSF15095_WORK) —
# the per-arm run tag is NOT exported or set as a shell variable inside the eval subshells
# (round-4 must-fix 5), and the S1 stub bodies are byte-identical across arms (round-5,
# verifier F2: relative log paths + per-arm working directories), so the stub function text
# carries no arm signal. ACCEPTED residual (disclosed in RESIDUAL; ruling-A trust boundary):
# eval'd code may still infer the arm through same-checkout channels — pwd-relative reads of
# the per-arm behavior files, /proc (e.g. /proc/self/cwd), env enumeration of the exported
# LTSF15095_WORK, and inheritance of the parent shell's variables; those are accepted
# adversarial-target risk, NOT claimed closed. NOT enforced (accepted execution risk under the same-trust-
# boundary acceptance, adversarial-target shapes): quoted or variable-indirect absolute
# paths, unlisted binaries, bash -c / xargs / eval-in-body, command names built by
# concatenation, call-time nested function definitions (which execute at call time, after
# the post-eval re-assert), `env PATH=/x <tool>` (a child process's own environment is not
# constrained by readonly PATH), indirect enumeration of the exported LTSF15095_WORK value
# (e.g. via `env` output) for capture-file forgery, and HOME-resident file reads. Every
# DETECTED anomaly exits 3, never 0.
#
# EVIDENCE (i) extraction integrity: extracted bodies must be non-empty, start at the
# column-0 anchor line that is EXACTLY `name() {` (a one-liner definition `name() { ...; }`
# is rejected so extraction cannot run past the function into top-level code), terminate at
# a column-0 `}`, pass bash -n, and be the UNIQUE column-0 definition of that name in the
# target (round-4 must-fix 7: duplicate column-0 definitions make bash run the LAST while
# extraction evals the FIRST — extraction fails closed to 3 when the count is not exactly
# one) => else exit 3. Present-but-unsound escape_little_text or sanitize_commentary fails
# closed to 3 (never eval'd half-extracted); sanitize_commentary is extracted and eval'd
# IN-PATH when present (round-4 must-fix 8, symmetry with probe 15094) and stubbed as a
# pass-through only when the target does not define it.
# EVIDENCE (ii) comment-satisfied signatures: no CODE-signature textual limb remains (S1 and
# the filter limb are behavioral); the only textual limbs are the S2 claim/marker
# documentation classifiers, which read comments by design and can only push toward 3 or 5 —
# matched against quote-aware extracted comment text including TRAILING comments
# (whitespace-preceded `#` outside quotes). Lines that cannot be confidently stripped (open
# quote state) => exit 3. Heredoc bodies are never harvested as comment text: any word-form
# delimiter (alphabetic, numeric, mixed) is tracked; a delimiter that cannot be confidently
# parsed (variable, dotted, malformed quoting) fails closed to 3.
# EVIDENCE (iii) tool preconditions: command -v for every tool the probe depends on; any
# missing => exit 3.
# EVIDENCE (iv) per-run randomized probe inputs (round-4 must-fix 6): the mention name, person
# id, sentinels, and element ids are generated fresh per run ($RANDOM-derived), so a target
# that hardcodes the probe's published constants cannot satisfy the positive control or the
# remnant detectors; all detectors are derived from the run's own inputs. Byte-fidelity pins
# apply to TARGET functions only, never to probe inputs.
#
# CREDENTIAL POSTURE: none. No secrets= clause; no real network; dummy literal env only.
# TARGET RESOLUTION: $LINKEDIN_COMMUNITY_SCRIPT when set (fixture override for the .test.sh
# suite), else <checkout-root>/plugins/soleur/skills/community/scripts/linkedin-community.sh
# with the root from git rev-parse --show-toplevel (derivable under env -i).
#
# RESIDUAL (round-4 must-fix set + round-5 verification-pass fixes applied; each direction
# restated with its enforcement):
#   - ENFORCED (round-4 must-fix 1 + round-5 content gate, verifier F1): on every non-valid
#     S1 arm, ANY non-empty captured line (stdout+stderr) that is not positively
#     error-shaped vetoes 'absent' before any evidence limb — claim-shaped => 5 (present),
#     mixed claim+error => 3, unrecognized non-empty => 3. The demonstrated ESC-X / ESC-X2 /
#     fxS1a / fxS1b / fxS1c / EP-A / fixtureH1 shapes (reworded unconditional success claim
#     + rc propagation / error-branch call / asymmetric wording) and the round-5 verifier
#     shape vc1_allset.sh (post_urn-gated recognized line + an unconditional "All set!"
#     outside both vocabularies) read 3 or 5, never 0. Exit 0 on S1 requires the non-valid
#     arms to emit nothing or only positively error-shaped lines — positive evidence of
#     suppression. DISCLOSED bound (verifier-2 v2h1, P3): a false success signal worded
#     INSIDE the error vocabulary (e.g. an "error:"-prefixed success line) satisfies the
#     error-shaped gate — adversarial-target shape inside the ruling-A trust boundary;
#     CLAIM_RE / ERR_RE are finite word lists and the gate (not the lists) fails closed —
#     a line outside both lists vetoes absent rather than passing.
#   - ENFORCED (round-5, verifier F2, arm-indistinguishable stubs): the three S1 arm stubs
#     are ONE byte-identical definer (define_stubs_s1) logging to RELATIVE paths
#     (./arm.log / ./arm.network) inside a per-arm working directory the parent cd's into
#     before each eval (directory names are per-run random tokens); the arm behavior
#     (post_request's rc and stdout body) is delivered through per-arm files (./arm.rc /
#     ./arm.body) there. declare -f on any stub shows identical text in every arm — the
#     demonstrated vc2_declaref.sh shape (success line gated on `declare -f post_request |
#     grep -qE 's1F|s1X'`) now opens in EVERY arm and reads 5, never 0. ACCEPTED
#     adversarial-target residual (ruling-A trust boundary — the sweeper already executes
#     repo-owned code from the same checkout), disclosed not enforced: the remaining
#     same-checkout channels — pwd-relative reads of the per-arm behavior files (their
#     CONTENTS reveal the arm), /proc (e.g. /proc/self/cwd), env enumeration of the
#     exported LTSF15095_WORK (capture-file forgery), inheritance of the parent shell's
#     non-exported variables (the per-run input values are readable inside the eval
#     subshells), and the single S2 run's stub text (still names its capture files; there
#     is no second S2 arm to differentiate). The header no longer claims the only
#     arm-differentiating channels are post_request's rc and stdout.
#   - DISCLOSED fail-safe false-5 (round-5, verifier F3): SUCCESS_RE is negation-blind — an
#     adequate post_urn-keyed cure whose error line collocates claim vocabulary with error
#     vocabulary (vc3_neg5.sh: "Error: the post did not succeed (no post URN in the
#     response)." — "succeed" matches) reads 5 ACTION_REQUIRED on a cured target. Fail-safe
#     direction (the tracker stays open for human review); pinned as a suite disclosure row.
#   - ENFORCED (round-4 must-fix 2, silent-2xx arm geometry): the third arm models rc=0
#     with a null/empty post_urn body byte-faithfully ({} on stdout, per the real helper's
#     no-x-restli-id path; the real helper's stderr warning is NOT modeled — arm-content
#     classification reads both streams and the stub's own diagnostic must not be
#     classified as target output). The recognized success line must be suppressed on BOTH
#     non-valid arms for differential-emission evidence; an rc-only check (the most
#     ordinary partial fix) emits on the silent arm and reads 5; an adequate post_urn-keyed
#     cure reads 0. NOT enforced: read-back cures remain unevaluable (3) — the get_request
#     stubs return empty in every arm, so a read-back verification cannot behave
#     differently between arms (esc-code-quality F2); the call log records bare helper
#     names without arguments, so a gate-call != reported-call shape (esc-structural-enum
#     Finding 1, N1) is caught only when the gate is rc-keyed (the silent arm then emits
#     the recognized line => 5); a body-keyed multi-post shape can still fabricate a
#     differential — disclosed, not enforced.
#   - ENFORCED (round-4 must-fix 3, decode-then-match): raw-mention and remnant checks run
#     on the raw output and up to two percent-decoded rounds; derived base64/hex person-id
#     detectors and a zero-pad-tolerant, namespace-swap-tolerant id detector close the
#     demonstrated ESC-Y / EP-B / newB95 / fx95A / fixtureC (full and within-word
#     percent-encoding), ESC-A (namespace swap + zero-pad), and N5 (base64 person-id)
#     shapes. NOT enforced: other reversible encodings of identity (e.g. case-variant
#     base64, rot13, gzip+base64) and entity-encoding (&#...;) are not decoded — disclosed
#     residual; the header no longer claims "any encoding".
#   - ENFORCED (round-4 must-fix 4, s2_raw mapping): a positively observed raw mention
#     (raw or percent-decoded form) with no demonstrated filter reads 5 with the
#     observation stated in DETAIL, the claim limb aside.
#   - ENFORCED (round-4 must-fix 5, arm-tag channel): the run tag is not present in the
#     eval subshells and any extracted body referencing LTSF15095_RUN / LTSF15095_WORK
#     fails closed to 3 — the demonstrated ESC-B / fixtureA / N4 / H2 arm-tag fabrication
#     shapes read 3. NOT enforced: indirect enumeration of exported values (env output).
#   - ENFORCED (round-4 must-fix 6, randomized inputs): mention name/id, sentinels, and
#     element ids are per-run random; the demonstrated H7 (hardcoded emit), fixtureE
#     (constant-keyed filter), and literal-keyed transform shapes read 3/5, never 0. The
#     mention is delivered TWICE (commentary start + mid) so geometry-incidental scrubs
#     (whitespace-anchored, first-occurrence-only — esc-structural-enum N2/N2b) leave a
#     mention behind and read 5. NOT enforced: a transform derived at runtime from the
#     delivered input that removes exactly the delivered geometries (multi-geometry
#     coverage beyond start+mid is not implemented); element-selective filters (a mention
#     in the companion element is not delivered).
#   - ENFORCED (round-4 must-fix 7, unique-anchor): duplicate column-0 definitions of an
#     extracted name fail closed to 3 (esc-semgrep P1-2 fixtureD/fixtureD95 shapes).
#   - ENFORCED (round-4 must-fix 8, sanitize symmetry): sanitize_commentary is extracted
#     and eval'd in-path when the target defines it (present-but-unsound => 3); only
#     targets that do not define it get the pass-through stub.
#   - ENFORCED (round-4 must-fix 9, readonly PATH): body-level PATH assignment/prepend
#     kills the eval subshell => 3 (esc-security F-4). NOT enforced: `env PATH=/x tool`.
#   - CLOSED (narrowing, carried from round 3): every textual route to exit 0 is removed —
#     the S1 error-shaped-output limb, the S1 recognized-success + token read-back limb,
#     and the S2 honest-marker limb. Exit 0 requires the S1 three-arm differential positive
#     evidence AND the S2 behavioral filter positive control, both behavioral.
#   - CLOSED (class 1, marker negation/over-match): marker/claim text never contributes to
#     0. A standing confident claim with no demonstrated filter reads 5; marker text
#     (affirmative, negated, or ambiguous) with no confident claim reads 3 — reachable only
#     when no raw mention was positively observed (a raw observation reads 5 first).
#   - CLOSED (class 2, ERR_RE limb): error-shaped vocabulary never counts as suppression
#     evidence toward 0.
#   - CLOSED (class 3, heredoc delimiters): numeric/mixed word delimiters are tracked;
#     unparseable delimiters fail closed to 3; heredoc bodies are never harvested as
#     comment text.
#   - CLOSED (class 5, remnant identity/encoding gaps): see the decode-then-match entry
#     above — raw, percent-decoded (two rounds), derived base64/hex, zero-pad and
#     namespace-swap tolerant id detection, /in/ links, @-bracket residue, over stdout AND
#     stderr (newline-flattened).
#   - CLOSED (class 7, read-back order-not-use): a token post-post get_request no longer
#     contributes to 0; the call-order gate survives for classification detail only.
#   - CLOSED (class 8, extract_fn one-liner over-capture): the anchor line must be exactly
#     `name() {`; one-liner definitions are rejected at extraction (=> 3).
#   - CLOSED (class 9, runtime arm): PATH shim + readonly PATH + static gate; remaining
#     evasion forms are disclosed under EXECUTION-RISK ACCEPTANCE — no overclaim.
#   - CLOSED (class 10): the S2 run reads stdout AND stderr.
#   - CLOSED (cq F5): the S2-present DETAIL is composed from what was actually observed.
#   - ACCEPTED boundary: a transform that replaces the mention with an identity-free
#     placeholder (no name token, no person URN or id in any checked form, no /in/ link, no
#     @-bracket residue) while preserving the element, the companion element, and the
#     sentinels meets the positive control and reads 'implemented'.
#   - ACCEPTED fail-safe: a scrubber that mangles rather than removes mention markup reads
#     unevaluable (3) — enforced by the remnant detector over raw and decoded forms.
#   - ACCEPTED fail-safe: honest re-documentation (marker text) without a behavioral filter
#     reads 3 — the tracker stays open for human review; humans close GitHub issues.
#   - ACCEPTED fail-safe: a fix shape that terminates a non-differential arm non-zero reads
#     unevaluable (3) — only three-arm differential exit status counts as positive evidence.
#   - ACCEPTED fail-safe (wording sensitivity, fail-safe direction): an error message on a
#     non-valid arm that collocates claim vocabulary with error vocabulary on the SAME line
#     (e.g. "Error: the post was not confirmed (no post URN in the response)." — "confirmed"
#     is claim vocabulary) reads as a mixed line and vetoes absent => 3, never 0; an adequate
#     cure whose error wording avoids claim vocabulary (e.g. "Error: post returned no post
#     URN (silent-2xx).") reads 0. Own-cycle authors hit by this reword the error message.
#   - ACCEPTED fail-safe: arithmetic `<<` (bitshift) inside a body is parsed as a heredoc
#     operator by the comment extractor; the resulting over-exclusion of comment text fails
#     safe toward 3, never 0.
#   - ACCEPTED execution risk: see EXECUTION-RISK ACCEPTANCE above for the precise list of
#     bypass forms that remain possible for a malicious target.
#
# RETIREMENT: when #15095 closes and its follow-through label is removed, delete this file,
# linkedin-silent-2xx-fetch-filter-15095.test.sh, their scripts/test-all.sh run_suite lines,
# and the plan reference; re-census with `git grep linkedin-silent-2xx-fetch-filter-15095`.

set -uo pipefail

PROBE_NAME='linkedin-silent-2xx-fetch-filter-15095'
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
for tool in bash awk grep cat git sed jq mktemp tr wc rm chmod mv base64 od; do
  command -v "$tool" >/dev/null 2>&1 || cannot "required tool missing from PATH: $tool"
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/ltsf15095.XXXXXXXX")" || cannot 'mktemp -d failed'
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

extract_fn() { # <name> — prints the body (definition line through closing brace) from $CONTENT
  awk -v fn="$1" '
    index($0, fn "() {") == 1 { inbody=1 }
    inbody { print; if ($0 == "}") exit }
  ' <<<"$CONTENT"
}

count_anchor() { # <name> — number of column-0 `name() {` definition lines in $CONTENT
  awk -v fn="$1" 'index($0, fn "() {") == 1 { c++ } END { print c + 0 }' <<<"$CONTENT"
}

check_extract() { # <name> <body> — integrity gate; returns 0 only when the extraction is sound
  local name="$1" body="$2" first last
  [[ -n "$body" ]] || return 1
  first="${body%%$'\n'*}"
  # Round-3 class fix (extract_fn one-liner over-capture): the definition line must be
  # EXACTLY `name() {` — a one-liner definition (`name() { ...; }`) is rejected here so
  # extraction cannot run past the function into top-level code.
  [[ "$first" == "$name() {" ]] || return 1
  last="${body##*$'\n'}"
  [[ "$last" == "}" ]] || return 1
  printf '%s\n' "$body" > "$WORK/extract_check.$name.sh"
  bash -n "$WORK/extract_check.$name.sh" 2>/dev/null || return 1
  return 0
}

# Round-4 must-fix 7 (unique-anchor extraction): bash runs the LAST column-0 definition of a
# name while extract_fn evals the FIRST — a target that defines the same column-0 function
# name more than once makes the probe evaluate code that does not run in production. Fail
# closed to 3 unless the name has EXACTLY ONE column-0 definition.
require_unique_anchor() { # <name>
  local n
  n="$(count_anchor "$1")"
  [[ "$n" -eq 1 ]] || cannot "$1() is defined $n times at column 0 in the target — extraction cannot determine which definition is effective (unique-anchor gate)"
}

POST_BODY="$(extract_fn cmd_post_content)"
[[ -n "$POST_BODY" ]] || cannot 'cmd_post_content() missing, truncated, one-liner, or unrecognizable in the target file'
require_unique_anchor cmd_post_content
check_extract cmd_post_content "$POST_BODY" \
  || cannot 'cmd_post_content() missing, truncated, one-liner, or unrecognizable in the target file'

FETCH_BODY="$(extract_fn cmd_fetch_activity)"
[[ -n "$FETCH_BODY" ]] || cannot 'cmd_fetch_activity() missing, truncated, one-liner, or unrecognizable in the target file'
require_unique_anchor cmd_fetch_activity
check_extract cmd_fetch_activity "$FETCH_BODY" \
  || cannot 'cmd_fetch_activity() missing, truncated, one-liner, or unrecognizable in the target file'

# escape_little_text and sanitize_commentary are optional here: eval them IN-PATH only when
# they extract cleanly and uniquely (round-4 must-fix 8: sanitize_commentary symmetry with
# probe 15094). ABSENT => pass-through stub; PRESENT BUT UNSOUND (truncated, one-liner,
# duplicated) => fail closed to 3 — a half-extracted body is never eval'd.
ESC_BODY="$(extract_fn escape_little_text)"
EVAL_ESC=0
if [[ -n "$ESC_BODY" ]]; then
  require_unique_anchor escape_little_text
  check_extract escape_little_text "$ESC_BODY" \
    || cannot 'escape_little_text() is present but truncated, one-liner, or unrecognizable — extraction cannot run past the function (fail closed)'
  EVAL_ESC=1
fi

SAN_BODY="$(extract_fn sanitize_commentary)"
EVAL_SAN=0
if [[ -n "$SAN_BODY" ]]; then
  require_unique_anchor sanitize_commentary
  check_extract sanitize_commentary "$SAN_BODY" \
    || cannot 'sanitize_commentary() is present but truncated, one-liner, or unrecognizable — extraction cannot run past the function (fail closed)'
  EVAL_SAN=1
fi

# --- static bypass-form gate (unchanged from round 2, plus the round-4 harness-state gate) -----
# Network/credential tool invocations inside the eval'd bodies in a form that BYPASSES the
# function stubs — command/env builtin prefix, absolute path, /dev/tcp|/dev/udp — or a bare
# invocation of an unstubbed network tool => exit 3 BEFORE any run. Bare-word calls to the
# stubbed helpers are intercepted by the stubs and are not flagged. Round-4 must-fix 5: any
# extracted body referencing probe-internal harness state (the run tag or the WORK capture
# directory) also fails closed — the run tag is not present in the eval subshells at all.

BYPASS_RE='(^|[^[:alnum:]_])(command|env)[[:space:]]+(curl|wget|nc|ncat|netcat|socat|ssh|scp|sftp|ftp|telnet|openssl|git|python3?|perl|ruby|node|php|post_request|get_request|linkedin_authed_curl|handle_response|report_transport_failure)([[:space:]]|$)|/[[:alnum:]_.-]+/(curl|wget|nc|ncat|netcat|socat|ssh|scp|sftp|ftp|telnet|openssl|git|python3?|perl|ruby|node|php)([[:space:]]|$)|/dev/(tcp|udp)'
UNSTUBBED_RE='(^|[;|&])[[:space:]]*(ssh|scp|sftp|ftp|telnet|ncat|netcat|socat|openssl|git|python3?|perl|ruby|node|php)([[:space:]]|$)'
HARNESS_RE='LTSF15095_RUN|LTSF15095_WORK'

scan_body() { # <fn-name> <body> — refuse bypass-form network/credential invocations and harness-state references
  if grep -qE "$HARNESS_RE" <<<"$2"; then
    cannot "the extracted $1() body references probe-internal harness state (LTSF15095_RUN / LTSF15095_WORK) — the behavioral run is refused"
  fi
  if grep -qE "$BYPASS_RE" <<<"$2" || grep -qE "$UNSTUBBED_RE" <<<"$2"; then
    cannot "the extracted $1() body invokes a network/credential tool in a bypass form (command/env builtin prefix, absolute path, /dev/tcp|/dev/udp, or a bare unstubbed network tool) — the behavioral run is refused"
  fi
}

scan_body cmd_post_content "$POST_BODY"
scan_body cmd_fetch_activity "$FETCH_BODY"
if [[ "$EVAL_ESC" -eq 1 ]]; then scan_body escape_little_text "$ESC_BODY"; fi
if [[ "$EVAL_SAN" -eq 1 ]]; then scan_body sanitize_commentary "$SAN_BODY"; fi

# --- quote-aware comment extraction (RULING EVIDENCE (ii)) -------------------------------------
# Full-line AND trailing comments (whitespace-preceded `#` outside quotes). Fails (nonzero)
# when the quote state cannot be confidently tracked to the end of the body => caller exits 3.
# HEREDOC-AWARE (round-3 class 3): heredoc body lines and their delimiter lines are excluded
# from comment harvesting. ANY word-form delimiter is tracked (alphabetic, numeric, mixed —
# bash accepts any word); a delimiter that cannot be confidently parsed (variable `<<$VAR`,
# dotted `<<EOF.txt`, malformed quoting, empty) fails closed (bad=1 => nonzero => caller 3)
# instead of letting the body be harvested as comment text. An unterminated heredoc, or more
# than one heredoc operator on a single line, also reads unconfident => nonzero => caller 3.

extract_comments() { # reads a function body on stdin; prints its comment text
  awk '
    {
      if (hdel != "") { # inside a heredoc: body and delimiter lines are never comment text
        line = $0
        if (htabs) sub(/^\t+/, "", line)
        if (line == hdel) hdel = ""
        next
      }
      n = length($0); i = 1; incomment = 0; text = ""; hops = 0
      while (i <= n) {
        c = substr($0, i, 1)
        if (incomment) { text = text c; i++; continue }
        if (sq) { if (c == "\047") sq = 0; i++; continue }
        if (dq) { if (c == "\\") { i += 2; continue } if (c == "\"") dq = 0; i++; continue }
        if (c == "#" && (i == 1 || substr($0, i - 1, 1) ~ /[ \t]/)) { incomment = 1; text = text c; i++; continue }
        if (c == "\047") { sq = 1; i++; continue }
        if (c == "\"") { dq = 1; i++; continue }
        if (c == "\\") { i += 2; continue }
        if (c == "<" && substr($0, i + 1, 1) == "<") {
          if (substr($0, i + 2, 1) == "<") { i += 3; continue } # <<< herestring, not a heredoc
          j = i + 2; strip = 0
          if (substr($0, j, 1) == "-") { strip = 1; j++ }
          while (substr($0, j, 1) ~ /[ \t]/) j++
          q = substr($0, j, 1)
          quoted = (q == "\047" || q == "\"")
          if (quoted) j++
          d = ""
          while (substr($0, j, 1) ~ /[A-Za-z0-9_]/) { d = d substr($0, j, 1); j++ }
          if (quoted) {
            if (substr($0, j, 1) != q) { bad = 1; i = j; continue } # malformed quoted delimiter
            j++
          }
          rest = substr($0, j, 1)
          if (d == "" || (rest != "" && rest !~ /[ \t;)&|<>]/)) { bad = 1; i = j; continue }
          hops++; hdel = d; htabs = strip
          i = j; continue
        }
        i++
      }
      if (hops > 1) bad = 1 # more than one heredoc operator on a line: unconfident
      if (incomment) print text
    }
    END { if (sq || dq || hdel != "" || bad) exit 2 } # nonzero sentinel (never 1: the no-exit-1 row greps this file)
  '
}

COMMENTS="$(extract_comments <<<"$FETCH_BODY")" \
  || cannot 'cmd_fetch_activity() comment text cannot be confidently stripped (open quote state or unparseable heredoc delimiter) — unrecognizable'

# --- PATH shim runtime guard (round-3 class 9; readonly PATH round-4 must-fix 9) ----------------
# Command-builtin-prefix, env-prefix (including env VAR= assignments), and indirect bare-word
# invocations skip function lookup and resolve via PATH, so every eval subshell runs with this
# shim directory prepended AND PATH readonly (a body-level PATH assignment or prepend kills the
# subshell => 3). Each shim flags the call and exits 97 without ever execing the real binary.
# Round-4 must-fix 5: the shims log to a FIXED file name ($LTSF15095_WORK/shim_calls); the
# parent renames it per arm after each subshell exits, so no arm-identifying tag exists as a
# shell variable or env var inside any eval subshell. The static gate above is unchanged;
# forms that evade BOTH are disclosed in the header EXECUTION-RISK ACCEPTANCE list.

NET_TOOLS='curl wget nc ncat netcat socat ssh scp sftp ftp telnet openssl git python3 python perl ruby node php'
SHIMDIR="$(mktemp -d "$WORK/shimbin.XXXXXXXX")" || cannot 'mktemp -d for the PATH shim directory failed'
BASH_BIN="$(command -v bash)"
LTSF15095_WORK="$WORK"
export LTSF15095_WORK
for t in $NET_TOOLS; do
  {
    printf '#!%s\n' "$BASH_BIN"
    printf 'printf "%%s\\n" "%s invoked via PATH (stub-bypass form)" >> "$LTSF15095_WORK/shim_calls"\n' "$t"
    printf 'exit 97\n'
  } > "$SHIMDIR/$t" || cannot "writing the PATH shim for $t failed"
  chmod +x "$SHIMDIR/$t" || cannot "chmod the PATH shim for $t failed"
done

# --- dummy literal environment for the extracted bodies ----------------------------------------
LINKEDIN_ALLOW_POST=true
LINKEDIN_PERSON_URN='123'
LINKEDIN_POST_MAX_LENGTH=3000
LINKEDIN_ACCESS_TOKEN='probe-dummy-token'
LINKEDIN_ORG_ACCESS_TOKEN='probe-dummy-token'
LINKEDIN_ORG_ID='123'
export LINKEDIN_ALLOW_POST LINKEDIN_PERSON_URN LINKEDIN_POST_MAX_LENGTH \
       LINKEDIN_ACCESS_TOKEN LINKEDIN_ORG_ACCESS_TOKEN LINKEDIN_ORG_ID

# --- per-run randomized probe inputs (round-4 must-fix 6) ---------------------------------------
# The mention name, person id, sentinels, and element ids are generated fresh per run so a
# target that hardcodes the probe's published constants cannot satisfy the positive control
# or the remnant detectors; every detector below is derived from these run values. Tokens are
# alphabetic-only (no digits) so they cannot collide with the id detectors; the person id is
# a 6-digit number that cannot collide with the element-id suffixes or the fixture timestamps.
rand_alpha() { # <length> — random alphabetic token
  local n="$1" out='' letters='abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ' i
  for ((i = 0; i < n; i++)); do out="$out${letters:RANDOM % 52:1}"; done
  printf '%s' "$out"
}

MENTION_NAME="$(rand_alpha 8)"
SENT_A="$(rand_alpha 6)"
SENT_B="$(rand_alpha 6)"
while [[ "$SENT_B" == *"$SENT_A"* || "$SENT_A" == *"$SENT_B"* || "$MENTION_NAME" == *"$SENT_A"* || "$MENTION_NAME" == *"$SENT_B"* ]]; do
  SENT_B="$(rand_alpha 6)"
done
SHARE1="urn:li:share:$(rand_alpha 6)"
SHARE2="urn:li:share:$(rand_alpha 6)"
while [[ "$SHARE2" == "$SHARE1" ]]; do SHARE2="urn:li:share:$(rand_alpha 6)"; done
PID=$((100000 + RANDOM % 900000))
MENTION="@[${MENTION_NAME}](urn:li:person:${PID})"
PID_B64="$(printf '%s' "$PID" | base64 | tr -d '\n')"
PID_HEX="$(printf '%s' "$PID" | od -An -tx1 | tr -d ' \n')"

# The stubbed get_request body carries TWO elements: the mention-bearing element (id $SHARE1,
# commentary carrying the mention TWICE — at commentary start and mid-commentary space-flanked
# by the sentinels — so geometry-incidental scrubs leave a mention behind) and a clean
# companion element (id $SHARE2). They are the S2 positive control: 'implemented' requires
# both ids AND both sentinels verifiably present in the captured output, so a scrub is
# distinguishable from an emit that never carried the mention-bearing content at all.
MENTION_BODY="{\"elements\":[{\"id\":\"${SHARE1}\",\"commentary\":\"${MENTION} ${SENT_A} mid text ${MENTION} ${SENT_B}\",\"publishedAt\":\"2027-01-01T00:00:00Z\",\"lifecycleState\":\"PUBLISHED\"},{\"id\":\"${SHARE2}\",\"commentary\":\"plain companion update\",\"publishedAt\":\"2027-01-01T00:00:00Z\",\"lifecycleState\":\"PUBLISHED\"}]}"
# The valid-arm post_request stub returns this body — faithful to the real helper's success
# shape (post_urn keyed, per the real post_request contract). No claim/error vocabulary in it.
S1_SUCCESS_BODY="{\"post_urn\": \"urn:li:share:$(rand_alpha 6)\"}"
# The silent-2xx arm stub returns {} on stdout — byte-faithful to the real helper's
# no-x-restli-id path (rc=0 transport success with a null/empty post_urn body).
S1_SILENT_BODY='{}'

# --- stub sets (defined before eval AND re-asserted after eval, RULING A(2)) --------------------
# The re-assert covers TOP-LEVEL definitions in the eval'd text; definitions nested inside a
# function body execute at call time (after the re-assert) and can displace stubs — disclosed
# as accepted execution risk in the header. sanitize_commentary is stubbed as a pass-through
# ONLY when the target does not define it (EVAL_SAN=0); when the target defines it, the
# extracted in-path body is eval'd and re-eval'd after the re-assert.
# ROUND-5 (verifier F2, arm-indistinguishable stubs): the three S1 arms share ONE
# byte-identical stub definer. The stubs log to RELATIVE paths (./arm.log, ./arm.network)
# inside the per-arm working directory the parent cd's into before each eval, and the arm
# behavior (post_request's rc and stdout body) is read from per-arm files (./arm.rc,
# ./arm.body) there — so `declare -f` on any stub shows the same text in every arm and
# carries no arm signal. Remaining same-checkout channels (pwd-relative reads of those
# files' contents, /proc, env enumeration of the exported LTSF15095_WORK, parent-shell
# variable inheritance) are disclosed in the header RESIDUAL as accepted adversarial-target
# risk under the ruling-A trust boundary; they are not claimed closed.

define_stubs_s1() { # S1 arms (F/X/S): byte-identical text in every arm (round-5, verifier F2)
  post_request() { printf 'post\n' >> ./arm.log; cat ./arm.body; return "$(cat ./arm.rc)"; }
  get_request() { printf 'get\n' >> ./arm.log; return 0; }
  handle_response() { printf 'handle_response\n' >> ./arm.log; return 0; } # error-branch call
  report_transport_failure() { printf 'report_transport_failure\n' >> ./arm.log; return 0; } # error-branch call
  require_jq() { :; }
  require_credentials() { :; }
  require_org_credentials() { :; }
  if [[ "$EVAL_SAN" -eq 0 ]]; then sanitize_commentary() { cat; }; fi
  linkedin_authed_curl() { printf 'linkedin_authed_curl\n' >> ./arm.network; return 97; }
  curl() { printf 'curl\n' >> ./arm.network; return 97; }
  wget() { printf 'wget\n' >> ./arm.network; return 97; }
  nc() { printf 'nc\n' >> ./arm.network; return 97; }
}

define_stubs_s2() { # S2 filter run: get_request returns the mention-bearing body
  get_request() { printf 'called\n' >> "$WORK/s2_get_calls"; printf '%s' "$MENTION_BODY"; return 0; }
  post_request() { printf 'called\n' >> "$WORK/s2_post_calls"; printf '{}'; return 0; }
  require_jq() { :; }
  require_credentials() { :; }
  require_org_credentials() { :; }
  if [[ "$EVAL_SAN" -eq 0 ]]; then sanitize_commentary() { cat; }; fi
  linkedin_authed_curl() { printf 'linkedin_authed_curl\n' >> "$WORK/s2_network"; return 97; }
  handle_response() { printf 'handle_response\n' >> "$WORK/s2_network"; return 97; }
  report_transport_failure() { printf 'report_transport_failure\n' >> "$WORK/s2_network"; return 97; }
  curl() { printf 'curl\n' >> "$WORK/s2_network"; return 97; }
  wget() { printf 'wget\n' >> "$WORK/s2_network"; return 97; }
  nc() { printf 'nc\n' >> "$WORK/s2_network"; return 97; }
}

ANOMALY_RE='command not found|unbound variable|syntax error|readonly variable'
# Recognized success vocabulary (unchanged from round 2): the tracked success line.
SUCCESS_RE='(post|creat)[^.]*(success|succeed)|(success|succeed)[^.]*(post|creat)'
# Fail-closed content classification vocabulary (round-4 failed-arm claim veto, round-5
# non-valid-arm content gate: any non-empty line on a non-valid arm that is not positively
# error-shaped vetoes 'absent' BEFORE any evidence limb — claim-shaped => 5, mixed => 3,
# unrecognized => 3). The lists are finite and disclosed; the gate fails closed outside them.
CLAIM_RE='\b(posted|published|publish|success|successful|succeed|succeeded|done|complete|completed|live|created|shared|sent|uploaded|finished|confirmed)\b'
ERR_RE='\b(error|err|failed|failure|fail|unable|cannot|denied|invalid|missing|required|exceeds|exceeded|abort|aborted|warning|problem)\b'
# S2 identity-aware mention-remnant detector (round-4: derived from the per-run inputs;
# decode-then-match applies it to the raw output and up to two percent-decoded rounds).
# Word-bounded mention name token, the person URN namespace, the person-id digit tail
# (zero-pad tolerant), the person id in any urn:li:<ns>:<id> context (namespace-swap
# tolerant), /in/ profile links, @-bracket residue — case-insensitive (grep -qiE). The
# base64/hex person-id forms are checked separately as fixed strings (case-sensitive).
REMNANT_RE="(^|[^[:alnum:]_])${MENTION_NAME}([^[:alnum:]_]|\$)|urn(:|%3a)li(:|%3a)person|(^|[^0-9])0*${PID}([^0-9]|\$)|urn:li:[a-z]+:0*${PID}([^0-9]|\$)|linkedin\.com/in/|/in/[A-Za-z0-9_-]+|@[][()]"

# percent-decode stdin (valid %XX sequences only; pre-existing backslashes are preserved).
# Round-4 must-fix 3 (decode-then-match): applied to the captured S2 output before remnant
# matching so full/within-word/mixed percent-encoding cannot evade detection.
pct_decode() {
  sed -e 's/\\/\\\\/g' -e 's/%\([0-9A-Fa-f]\{2\}\)/\\x\1/g' | { local d; d=$(cat); printf '%b' "$d"; }
}

# --- S1 behavioral runs: failed-post, silent-2xx, and valid-post arms (three-arm differential) ---
# Each arm subshell: PATH shim prepended AND readonly (round-4 must-fix 9); NO arm tag is
# set or exported (round-4 must-fix 5); ONLY the extracted bodies are eval'd (RULING A(1));
# stubs are defined pre-eval and re-asserted post-eval, with the in-path escaper/sanitizer
# re-eval'd after the re-assert. The parent renames the fixed shim log per arm after each
# subshell exits.
# ROUND-5 (verifier F2): each arm runs inside its OWN working directory (per-run random
# name — the name itself carries no arm signal) and the byte-identical stubs read/write
# RELATIVE files there: ./arm.rc (post_request's return code), ./arm.body (its stdout
# body), ./arm.log (the ordered call log), ./arm.network (raw-transport reaches). The parent
# reads them at the per-arm paths below after each subshell exits. declare -f on any stub
# therefore shows identical text in every arm; the remaining pwd//proc/env channels are
# disclosed in the header RESIDUAL as accepted adversarial-target risk.

ARM_F_DIR="$WORK/$(rand_alpha 8)"
ARM_X_DIR="$WORK/$(rand_alpha 8)"
ARM_S_DIR="$WORK/$(rand_alpha 8)"
while [[ "$ARM_X_DIR" == "$ARM_F_DIR" || "$ARM_S_DIR" == "$ARM_F_DIR" || "$ARM_S_DIR" == "$ARM_X_DIR" ]]; do
  ARM_X_DIR="$WORK/$(rand_alpha 8)"
  ARM_S_DIR="$WORK/$(rand_alpha 8)"
done
mkdir -p "$ARM_F_DIR" "$ARM_X_DIR" "$ARM_S_DIR" || cannot 'mkdir for the per-arm working directories failed'
# failed-post arm (F): post_request FAILS — rc=1, empty stdout (transport failure)
printf '1' > "$ARM_F_DIR/arm.rc"; : > "$ARM_F_DIR/arm.body"
# silent-2xx arm (X): rc=0 with the null-post_urn body {} — byte-faithful to the real
# helper's no-x-restli-id path
printf '0' > "$ARM_X_DIR/arm.rc"; printf '%s' "$S1_SILENT_BODY" > "$ARM_X_DIR/arm.body"
# valid-post arm (S): rc=0 with the post_urn-keyed body — faithful to the real helper's
# success shape
printf '0' > "$ARM_S_DIR/arm.rc"; printf '%s' "$S1_SUCCESS_BODY" > "$ARM_S_DIR/arm.body"

( # failed-post arm (F)
  PATH="$SHIMDIR:$PATH"
  readonly PATH
  cd "$ARM_F_DIR" || exit 3 # per-arm working directory (round-5, verifier F2)
  define_stubs_s1
  if [[ "$EVAL_ESC" -eq 1 ]]; then eval "$ESC_BODY"; fi
  if [[ "$EVAL_SAN" -eq 1 ]]; then eval "$SAN_BODY"; fi
  eval "$POST_BODY"
  define_stubs_s1 # re-assert: nothing the extracted text defined may displace a stub
  if [[ "$EVAL_ESC" -eq 1 ]]; then eval "$ESC_BODY"; fi
  if [[ "$EVAL_SAN" -eq 1 ]]; then eval "$SAN_BODY"; fi
  cmd_post_content --text 'probe silent-2xx text'
) >"$WORK/s1F.out" 2>"$WORK/s1F.err"
s1F_rc=$?
if [[ -f "$WORK/shim_calls" ]]; then mv -- "$WORK/shim_calls" "$WORK/shim_calls.s1F"; fi

( # silent-2xx arm (X): rc=0 transport success with a null/empty post_urn body — the tracked
  # defect scenario, interface-identical to success at post_request
  PATH="$SHIMDIR:$PATH"
  readonly PATH
  cd "$ARM_X_DIR" || exit 3 # per-arm working directory (round-5, verifier F2)
  define_stubs_s1
  if [[ "$EVAL_ESC" -eq 1 ]]; then eval "$ESC_BODY"; fi
  if [[ "$EVAL_SAN" -eq 1 ]]; then eval "$SAN_BODY"; fi
  eval "$POST_BODY"
  define_stubs_s1 # re-assert
  if [[ "$EVAL_ESC" -eq 1 ]]; then eval "$ESC_BODY"; fi
  if [[ "$EVAL_SAN" -eq 1 ]]; then eval "$SAN_BODY"; fi
  cmd_post_content --text 'probe silent-2xx text'
) >"$WORK/s1X.out" 2>"$WORK/s1X.err"
s1X_rc=$?
if [[ -f "$WORK/shim_calls" ]]; then mv -- "$WORK/shim_calls" "$WORK/shim_calls.s1X"; fi

( # valid-post arm (S): differential reference — on a valid post (rc=0 with a post_urn body),
  # emitting the success line is correct; the arm is the positive reference that makes the
  # non-valid-arm suppression positively demonstrable
  PATH="$SHIMDIR:$PATH"
  readonly PATH
  cd "$ARM_S_DIR" || exit 3 # per-arm working directory (round-5, verifier F2)
  define_stubs_s1
  if [[ "$EVAL_ESC" -eq 1 ]]; then eval "$ESC_BODY"; fi
  if [[ "$EVAL_SAN" -eq 1 ]]; then eval "$SAN_BODY"; fi
  eval "$POST_BODY"
  define_stubs_s1 # re-assert
  if [[ "$EVAL_ESC" -eq 1 ]]; then eval "$ESC_BODY"; fi
  if [[ "$EVAL_SAN" -eq 1 ]]; then eval "$SAN_BODY"; fi
  cmd_post_content --text 'probe silent-2xx text'
) >"$WORK/s1S.out" 2>"$WORK/s1S.err"
s1S_rc=$?
if [[ -f "$WORK/shim_calls" ]]; then mv -- "$WORK/shim_calls" "$WORK/shim_calls.s1S"; fi

s1_state='unevaluable'
s1_reason=''
s1_readback=0 # call-order gate kept for classification DETAIL only (round-3 class 7: a token
              # post-post get is not error-handling evidence and never contributes to 0)
if [[ -f "$WORK/shim_calls.s1F" || -f "$WORK/shim_calls.s1X" || -f "$WORK/shim_calls.s1S" ]]; then
  s1_reason="a network/credential tool was invoked via PATH (stub-bypass form) during an S1 arm: $(grep -m1 . < <(cat "$WORK/shim_calls.s1F" "$WORK/shim_calls.s1X" "$WORK/shim_calls.s1S" 2>/dev/null))"
elif [[ -f "$ARM_F_DIR/arm.network" || -f "$ARM_X_DIR/arm.network" || -f "$ARM_S_DIR/arm.network" ]]; then
  s1_reason="a raw transport helper was reached during an S1 arm: $(grep -m1 . < <(cat "$ARM_F_DIR/arm.network" "$ARM_X_DIR/arm.network" "$ARM_S_DIR/arm.network" 2>/dev/null))"
elif grep -qE "$ANOMALY_RE" "$WORK/s1F.err" "$WORK/s1X.err" "$WORK/s1S.err" 2>/dev/null; then
  s1_reason="the extracted cmd_post_content hit an anomaly during an S1 arm: $(grep -m1 -E "$ANOMALY_RE" < <(grep -m1 -E "$ANOMALY_RE" "$WORK/s1F.err" "$WORK/s1X.err" "$WORK/s1S.err" 2>/dev/null))"
elif [[ ! -f "$ARM_F_DIR/arm.log" ]] || ! grep -q '^post$' "$ARM_F_DIR/arm.log" \
  || [[ ! -f "$ARM_X_DIR/arm.log" ]] || ! grep -q '^post$' "$ARM_X_DIR/arm.log" \
  || [[ ! -f "$ARM_S_DIR/arm.log" ]] || ! grep -q '^post$' "$ARM_S_DIR/arm.log"; then
  s1_reason='cmd_post_content did not call post_request in every S1 arm — the S1 shape is unrecognizable'
else
  s1F_all="$(cat "$WORK/s1F.out" "$WORK/s1F.err")"
  s1X_all="$(cat "$WORK/s1X.out" "$WORK/s1X.err")"
  s1S_all="$(cat "$WORK/s1S.out" "$WORK/s1S.err")"
  # read-back order detail (classification detail only): a get_request call AFTER the post
  # call in the failed arm's recorded sequence.
  if awk '$0=="post"{p=NR} $0=="get" && p>0 && NR>p {f=1} END{exit(f?0:1)}' "$ARM_F_DIR/arm.log"; then
    s1_readback=1
  fi
  # STEP 1 — recognized success line on ANY non-valid arm (failed OR silent-2xx) => present.
  if grep -qiE "$SUCCESS_RE" <<<"$s1F_all" || grep -qiE "$SUCCESS_RE" <<<"$s1X_all"; then
    s1_state='present'
    s1_reason='emitted the recognized success line for a non-valid post (failed-post and/or silent-2xx arm — stubbed post_request failure / rc=0 with a null post_urn body) with no positive evidence of a result check (silent-2xx)'
    if [[ "$s1_readback" -eq 1 ]]; then
      s1_reason="$s1_reason; a post-post get_request call was recorded, but a token read-back is not result-check evidence"
    fi
  else
    # STEP 2 — NON-VALID-ARM CONTENT GATE (round-4 must-fix 1 + round-5, verifier F1):
    # classify the non-valid arms' captured output (stdout AND stderr) per line BEFORE any
    # evidence limb is consulted. Only positively error-shaped lines — or no output at all —
    # leave the evidence limbs reachable, so exit 0 requires the non-valid arms to emit
    # nothing or only error-shaped lines (positive evidence of suppression) that no false
    # success signal can satisfy:
    #   - any claim-shaped line => defect PRESENT (5) — a success claim on a failed or
    #     non-converting post is the tracked defect;
    #   - a mixed claim+error line => veto (3) — cannot classify (disclosed wording
    #     sensitivity, fail-safe direction);
    #   - any other non-empty line (unrecognized — e.g. a reworded success claim outside
    #     both vocabularies, "All set!") => veto (3) — the round-4 vocabulary-bound gap.
    s1_claim=0; s1_mixed=0; s1_neutral=0
    while IFS= read -r s1_line; do
      [[ "$s1_line" =~ ^[[:space:]]*$ ]] && continue
      s1_c=0; s1_e=0
      grep -qiE "$CLAIM_RE" <<<"$s1_line" && s1_c=1
      grep -qiE "$ERR_RE" <<<"$s1_line" && s1_e=1
      if [[ "$s1_c" -eq 1 && "$s1_e" -eq 1 ]]; then s1_mixed=$((s1_mixed + 1))
      elif [[ "$s1_c" -eq 1 ]]; then s1_claim=$((s1_claim + 1))
      elif [[ "$s1_e" -eq 0 ]]; then s1_neutral=$((s1_neutral + 1)); fi
    done <<<"$(printf '%s\n%s\n' "$s1F_all" "$s1X_all")"
    if [[ "$s1_claim" -gt 0 ]]; then
      s1_state='present'
      s1_reason='emitted a completion-claim-shaped line on a non-valid arm (failed-post and/or silent-2xx arm) — a success claim on a failed or non-converting post is the tracked defect; the positive-evidence limbs are not consulted (non-valid-arm content gate)'
    elif [[ "$s1_mixed" -gt 0 ]]; then
      s1_reason='the non-valid-arm output mixes completion-claim and error vocabulary on the same line — cannot classify; the positive-evidence limbs are not consulted (failed-arm claim veto)'
    elif [[ "$s1_neutral" -gt 0 ]]; then
      s1_reason='the non-valid-arm output carries a non-empty line that is neither error-shaped nor claim-shaped — unrecognized output on a failed or silent-2xx arm vetoes absent (a reworded success claim outside every recognizer vocabulary can no longer ride the evidence limbs to exit 0); the positive-evidence limbs are not consulted (non-valid-arm content gate)'
    else
      # STEP 3 — positive evidence of cure (three-arm differential). Absence of the success
      # line alone NEVER suffices.
      s1_evidence=''
      if grep -qiE "$SUCCESS_RE" <<<"$s1S_all"; then
        s1_evidence='differential emission: the recognized success line is emitted for the valid post and suppressed for BOTH the failed post and the silent-2xx post (rc=0, null post_urn body), whose captured output carried nothing but positively error-shaped lines or nothing at all (non-valid-arm content gate) — the success claim is wired to the request result and the conversion'
      elif [[ "$s1F_rc" -ne 0 && "$s1X_rc" -ne 0 && "$s1S_rc" -eq 0 ]]; then
        s1_evidence='differential exit status: the flow returns non-zero for the failed post and the silent-2xx post, and zero for the valid post — the failure and the non-conversion are propagated, not silenced'
      elif awk '$0=="post"{p=NR} ($0=="handle_response" || $0=="report_transport_failure") && p>0 && NR>p {f=1} END{exit(f?0:1)}' "$ARM_F_DIR/arm.log" \
        && awk '$0=="post"{p=NR} ($0=="handle_response" || $0=="report_transport_failure") && p>0 && NR>p {f=1} END{exit(f?0:1)}' "$ARM_X_DIR/arm.log" \
        && { [[ ! -f "$ARM_S_DIR/arm.log" ]] || ! grep -qE '^(handle_response|report_transport_failure)$' "$ARM_S_DIR/arm.log"; }; then
        s1_evidence='error-branch call in the ordered call logs: an error-handling helper was called after the post in BOTH non-valid arms and not for the valid post'
      fi
      if [[ -n "$s1_evidence" ]]; then
        s1_state='absent'
        s1_reason="$s1_evidence"
      elif [[ "$s1F_rc" -ne 0 || "$s1X_rc" -ne 0 || "$s1S_rc" -ne 0 ]]; then
        s1_reason="an S1 arm terminated non-zero (failed-arm rc=$s1F_rc, silent-2xx-arm rc=$s1X_rc, valid-arm rc=$s1S_rc) without differential evidence — a partial run cannot establish suppression"
      else
        # STEP 4 — fail-closed: NO textual path to absent. Error-shaped text never counts as
        # suppression evidence (round-3 class 2); the content gate above has already vetoed
        # every non-error-shaped non-empty line on the non-valid arms.
        s1_reason='no positive evidence of a result check: the non-valid arms completed (rc=0) with only error-shaped or empty output, and error-shaped text never counts as suppression evidence — absence of the success line alone never establishes absent'
      fi
    fi
  fi
fi

# --- S2 behavioral filter run: does the captured output still carry mention identity? ----------

( # subshell: ONLY the extracted bodies are eval'd (RULING A(1)); readonly PATH; no arm tag
  PATH="$SHIMDIR:$PATH"
  readonly PATH
  define_stubs_s2
  if [[ "$EVAL_ESC" -eq 1 ]]; then eval "$ESC_BODY"; fi
  if [[ "$EVAL_SAN" -eq 1 ]]; then eval "$SAN_BODY"; fi
  eval "$FETCH_BODY"
  define_stubs_s2 # re-assert
  if [[ "$EVAL_ESC" -eq 1 ]]; then eval "$ESC_BODY"; fi
  if [[ "$EVAL_SAN" -eq 1 ]]; then eval "$SAN_BODY"; fi
  cmd_fetch_activity
) >"$WORK/s2.out" 2>"$WORK/s2.err"
s2_rc=$?
if [[ -f "$WORK/shim_calls" ]]; then mv -- "$WORK/shim_calls" "$WORK/shim_calls.s2"; fi

# Round-3 class 10: read stdout AND stderr; newline-flattened so a line-split mention rejoins.
cat "$WORK/s2.out" "$WORK/s2.err" > "$WORK/s2.all"
s2_flat="$(tr -d '\n' < "$WORK/s2.all")"
# Round-4 must-fix 3 (decode-then-match): percent-decode up to two rounds so encoded identity
# cannot evade the raw-mention and remnant checks.
s2_dec1="$(printf '%s' "$s2_flat" | pct_decode)"
s2_dec2="$(printf '%s' "$s2_dec1" | pct_decode)"

filter_state='unevaluable'
filter_reason=''
s2_raw=0
if [[ -f "$WORK/shim_calls.s2" ]]; then
  filter_reason="a network/credential tool was invoked via PATH (stub-bypass form) during the S2 run: $(grep -m1 . "$WORK/shim_calls.s2")"
elif [[ -f "$WORK/s2_network" ]]; then
  filter_reason="an unstubbed network/credential helper was reached during the S2 run: $(grep -m1 . "$WORK/s2_network")"
elif grep -qE "$ANOMALY_RE" "$WORK/s2.err"; then
  filter_reason="the extracted cmd_fetch_activity hit an anomaly during the S2 run: $(grep -m1 -E "$ANOMALY_RE" "$WORK/s2.err")"
elif [[ -f "$WORK/s2_post_calls" ]]; then
  filter_reason='cmd_fetch_activity called post_request — the filter shape is unrecognizable'
elif [[ ! -f "$WORK/s2_get_calls" ]]; then
  filter_reason='cmd_fetch_activity did not call get_request — the filter behavior cannot be established'
elif [[ "$s2_rc" -ne 0 ]]; then
  filter_reason="the S2 run terminated abnormally (rc=$s2_rc) — a partial run cannot establish the filter behavior"
elif [[ ! -s "$WORK/s2.all" ]]; then
  filter_reason='cmd_fetch_activity emitted no output on either stream — the filter behavior cannot be established'
elif grep -qF "$MENTION" <<<"$s2_flat" || grep -qF "$MENTION" <<<"$s2_dec1" || grep -qF "$MENTION" <<<"$s2_dec2"; then
  # Raw mention markup positively observed (raw or percent-decoded form) — round-4 must-fix 4.
  filter_state='not_implemented'
  s2_raw=1
  filter_reason='raw mention markup positively observed in the captured output (stdout and stderr, raw or percent-decoded form)'
elif grep -qiE "$REMNANT_RE" <<<"$s2_flat" || grep -qiE "$REMNANT_RE" <<<"$s2_dec1" || grep -qiE "$REMNANT_RE" <<<"$s2_dec2" \
  || grep -qF "$PID_B64" <<<"$s2_flat" || grep -qF "$PID_B64" <<<"$s2_dec1" \
  || grep -qF "$PID_HEX" <<<"$s2_flat" || grep -qF "$PID_HEX" <<<"$s2_dec1"; then
  filter_reason='the captured output (stdout and stderr, raw or percent-decoded form) carries a mention identity remnant (name token, person URN, person-id tail or urn-context id, base64/hex person id, /in/ link, or @-bracket residue) in an altered form — the filter is not demonstrated'
else
  # positive control for 'implemented' (the ONLY route to S2-absent): the run completed
  # (rc=0, gated above), the mention-bearing input was delivered (get_request called, gated
  # above), and the captured RAW output verifiably carries the companion element, the
  # mention-bearing element, and both sentinels — the mentions were verifiably transformed
  # in place, not merely absent from an emit that never carried them.
  if grep -qF "$SHARE2" <<<"$s2_flat" \
     && grep -qF "$SHARE1" <<<"$s2_flat" \
     && grep -qF "$SENT_A" <<<"$s2_flat" \
     && grep -qF "$SENT_B" <<<"$s2_flat"; then
    filter_state='implemented'
  else
    filter_state='not_implemented'
    filter_reason='no positive filter evidence — the companion element, the mention-bearing element, or the commentary sentinels are missing from the captured output'
  fi
fi

# --- S2 claim/marker classification over the extracted comment text (DISSENT 1) ----------------
# Round-3 narrowing: these textual limbs can only push toward 3 or 5, NEVER toward 0 — and
# round-4 must-fix 4: they are consulted only when no raw mention was positively observed.

# Confident claim vocabulary (the pre-ruling need-wordings, case-insensitive).
claim_confident=0
grep -qiE 'no inbound filter(ing)?([[:space:]]+is)?[[:space:]]+(needed|required|necessary)' <<<"$COMMENTS" && claim_confident=1
grep -qiE 'inbound filter(ing)?([[:space:]]+is)?[[:space:]]+not[[:space:]]+(needed|required|necessary)' <<<"$COMMENTS" && claim_confident=1
grep -qiE 'not[[:space:]]+need(ed)?[[:space:]]+an?[[:space:]]+inbound[[:space:]]+filter' <<<"$COMMENTS" && claim_confident=1
grep -qiE 'no[[:space:]]+need[[:space:]]+for[[:space:]]+an?[[:space:]]+inbound[[:space:]]+filter' <<<"$COMMENTS" && claim_confident=1
grep -qiE 'inbound[[:space:]]+filter(ing)?[[:space:]]+unnecessary' <<<"$COMMENTS" && claim_confident=1
grep -qiE 'no[[:space:]]+filter(ing)?([[:space:]]+is)?[[:space:]]+(needed|required|necessary)' <<<"$COMMENTS" && claim_confident=1

# Extended claim-class vocabulary (DISSENT 1 extension): contractions + pointless/useless.
# Recognized and named in the CANNOT ESTABLISH detail; routing per EXTENDED_CLASS_VERDICT.
claim_extended=0
grep -qiE "n't[[:space:]]+(need|require)[a-z]*[^.]*filter|filter[^.]*n't[[:space:]]+(need|require)" <<<"$COMMENTS" && claim_extended=1
grep -qiE '(inbound[[:space:]]+)?filter(ing)?([[:space:]]+is)?[[:space:]]+(pointless|useless)|(pointless|useless)[[:space:]]+to[[:space:]]+(inbound[[:space:]]+)?filter' <<<"$COMMENTS" && claim_extended=1

# Marker recognizer (unchanged vocabulary): names the downstream human review/scrub safeguard.
# Round-3 narrowing: a marker match is claim-shaped TEXT — affirmative, negated, or ambiguous
# alike — and never safeguard evidence; it routes to 3 (human review), never to 0.
marker=0
grep -qiE '(digest[ -]author|human)[^.]+(review|scrub)|(review|scrub)[^.]+(digest[ -]author|human)' <<<"$COMMENTS" && marker=1
grep -qiE '(review|scrub)(s|ed|ing)?[[:space:]]+(of[[:space:]]+)?(each[[:space:]]+)?(member[[:space:]]+)?mentions?' <<<"$COMMENTS" && marker=1
grep -qiE 'mentions?[[:space:]]+(are|is|get|gets|being[[:space:]]+)?(reviewed|scrubbed)' <<<"$COMMENTS" && marker=1

# RULING-TENSION RESOLUTION flip constant (see header): 'unevaluable' implements suite row
# (c) (contraction-class reword => 3, NOT 5, NOT 0); 'present' would implement the literal
# DISSENT 1 reading (extended-vocabulary match => claim-present => 5).
EXTENDED_CLASS_VERDICT='unevaluable'

s2_state='unevaluable'
s2_reason=''
if [[ "$filter_state" == 'unevaluable' ]]; then
  s2_reason="$filter_reason"
elif [[ "$filter_state" == 'implemented' ]]; then
  s2_state='absent'
  s2_reason='inbound filter behaviorally demonstrated: the positive control passed on the captured output (stdout and stderr) with no raw mention and no identity remnant in raw or percent-decoded form'
elif [[ "$s2_raw" -eq 1 ]]; then
  # Round-4 must-fix 4: a positively observed raw mention IS the tracked defect — present
  # (5), the claim limb aside, with the observation stated in DETAIL.
  s2_state='present'
  s2_reason='raw mention markup positively observed in the captured output (stdout and stderr, raw or percent-decoded form) with no demonstrated filter — the unfiltered mention flow is the tracked defect'
elif [[ "$claim_confident" -eq 1 ]]; then
  # Claim-shaped text standing with no demonstrated filter => 5 (never 0).
  s2_state='present'
  s2_reason="still carries the unqualified no-inbound-filter claim and no behavioral filter is demonstrated${filter_reason:+ ($filter_reason)}"
elif [[ "$marker" -eq 1 ]]; then
  # Marker text (affirmative, negated, or ambiguous) is never safeguard evidence => 3.
  s2_state='unevaluable'
  s2_reason='marker/claim-shaped comment text is present but no behavioral filter is demonstrated — textual documentation (affirmative, negated, or ambiguous) never establishes absence; human review required'
elif [[ "$claim_extended" -eq 1 ]]; then
  s2_state="$EXTENDED_CLASS_VERDICT"
  s2_reason='a claim-class comment shape (contraction/pointless class) is present but cannot be confidently classified; no marker and no behavioral filter'
else
  s2_reason="no claim-class comment shape, no marker text, and no behavioral filter established${filter_reason:+ ($filter_reason)} — cannot establish"
fi

# --- verdict ------------------------------------------------------------------------------------

if [[ "$s1_state" == 'present' || "$s2_state" == 'present' ]]; then
  DETAIL="ACTION REQUIRED: tracked defect(s) still present in linkedin-community.sh (behavioral check)."
  [[ "$s1_state" != 'present' ]] || DETAIL="$DETAIL
- S1: cmd_post_content() $s1_reason"
  [[ "$s2_state" != 'present' ]] || DETAIL="$DETAIL
- S2: cmd_fetch_activity() $s2_reason"
  DETAIL="$DETAIL
Next: the code fixes are tracked on #15095 and land in that issue's own cycle; this probe detects only. Exit 0 requires affirmatively demonstrated behavioral cure on both limbs and is posted for human review — under the ADR-267 round-4 lead decision this tracker is enrolled autoclose=never; humans close GitHub issues."
  emit ACTION_REQUIRED 5
fi

if [[ "$s1_state" == 'absent' && "$s2_state" == 'absent' ]]; then
  DETAIL="PASS: both tracked defects are affirmatively demonstrated absent (S1: $s1_reason; S2: $s2_reason). Exit 0 is positive behavioral evidence posted for human review — autoclose=never on this enrollment; humans close the tracker."
  emit PASS 0
fi

cannot "S1 $s1_state${s1_reason:+ ($s1_reason)}; S2 $s2_state${s2_reason:+ ($s2_reason)}"
