#!/usr/bin/env bash
# Shared, REFUSING `gh` stub for the registry-host-replace dispatcher's `gate` step (#10650).
# Both suites that execute the gate body install a copy of this file as `gh` on PATH:
#   plugins/soleur/test/registry-host-replace-dispatch-verdict.test.sh   (terraform-free rows)
#   apps/web-platform/infra/registry-render-delta.test.sh                (render rows, needs terraform)
# One stub, so the two harnesses cannot drift on what the gate is allowed to ask.
#
# Not a `*.test.sh`, so no suite auto-glob runs it as a test.
#
# CONTRACT. The stub answers ONLY the requests the gate really makes, with the flags it really
# passes (learning 2026-09-25: a stub must mirror the real CLI's flags):
#   gh run list --workflow=<f> --branch main --status success --limit <n> --json headSha,createdAt --jq <p>
#                                                -> the GATE'S OWN --jq program <p>, run through real
#                                                   jq over $STUB_RUNLIST_JSON (#11488). Running the
#                                                   gate's program, not echoing a canned sha, is what
#                                                   makes its `NONE` (empty list) branch reachable.
#   gh api repos/<r>/compare/<W>...<A>           -> $STUB_COMPARE   (the exact range only)
#   gh api repos/<r>/compare/<W>...refs/heads/main --jq '.status // ""'
#                                                -> {"status":$STUB_MAIN_STATUS} through the same jq
#                                                   (#11488: the `behind` arm's second compare).
#                                                   REFUSED unless STUB_MAIN_STATUS is set, so a row
#                                                   that should never reach the behind arm and does
#                                                   is caught by the $STUB_ERR assertion.
#   gh api repos/<r>/actions/runs/<GITHUB_RUN_ID> --jq .created_at
#                                                -> $STUB_RUN_CREATED (#11488 D1: the `behind` arm
#                                                   reads this run's creation time). REFUSED unless
#                                                   STUB_RUN_CREATED is set, like the route above.
#   gh api repos/<r>/contents/<p>?ref=<ref> --jq .content
#                                                -> base64 of the file, WATERMARK ref only
#   gh api repos/<r>/contents/<p>?ref=<ref> --jq 'select(.type=="file")|.sha'
#                                                -> the git BLOB sha of the file at <ref>
# Everything else (including `gh workflow run`) is REFUSED: exit 64, and the refusal is appended
# to $STUB_ERR, because the gate discards gh's stderr (`2>/dev/null`) and a refusal visible only
# on stderr would be swallowed and the row would pass for the wrong reason. Each harness asserts
# $STUB_ERR is empty after every gate run.
#
# ENV (set by the harness):
#   GH_LOG          every argv, one line per call
#   STUB_ERR        refusal file
#   STUB_WATERMARK  the watermark sha (the default `run list` answer's headSha)
#   STUB_RUNLIST_JSON  the run list `--json headSha,createdAt` array the gate's jq reads
#                   (default: one entry whose headSha is $STUB_WATERMARK)
#   STUB_AFTER      the head sha (the gate's AFTER_SHA)
#   STUB_COMPARE    the compare JSON
#   STUB_BEFORE     tree served for ref == STUB_WATERMARK
#   STUB_HEAD       tree served for ref == STUB_AFTER (blob reads only)
#   STUB_INPUTS     space-separated repo paths the blob route serves (the three render inputs)
# Modelled API failures (NOT refusals: the gate asked the right question). Like real `gh api` on an
# HTTP error, every `gh api` failure prints the error JSON on STDOUT (ignoring --jq) and exits 1, so
# gate code that reads stdout before rc is tested against production's shape, not a friendlier one:
#   STUB_RUNLIST_RC=<n>           `run list` fails with rc <n> (an API error, printing nothing)
#   STUB_MAIN_STATUS=FAIL         the watermark...refs/heads/main compare fails (HTTP 502)
#   STUB_RUN_CREATED=FAIL         the actions/runs/<id> read fails (HTTP 502)
#   STUB_CONTENTS_FAIL=1          every `.content` read fails (HTTP 502)
#   STUB_SHA_FAIL=<path>@<ref>    the blob read of <path> at <ref> fails (HTTP 502), every attempt
#   STUB_SHA_EMPTY="<p>@<ref> ..." the read prints nothing and exits 0 (a symlink/submodule)
#   STUB_SHA_GARBAGE="<p>@<ref> ..." the read prints a non-sha and exits 0
#   (a path in STUB_INPUTS that is absent from the tree answers `Not Found (HTTP 404)`, exit 1)
#
# NULL. Real `gh --jq` prints an EMPTY line for a JSON null where `jq -r` prints `null`, so every
# route that runs a --jq program maps a null result to the empty string (gh_jq below).
#
# The blob sha is computed WITHOUT spawning git (a test that spawns git needs the constructed
# environment from plugins/soleur/AGENTS.md; the pure sha1sum form needs none):
#   sha1("blob <size>\0<bytes>")
case "${GH_LOG:-}" in /*) ;; *) echo "stub: GH_LOG must be an absolute path (got '${GH_LOG:-}')" >&2; exit 2 ;; esac
case "${STUB_ERR:-}" in /*) ;; *) echo "stub: STUB_ERR must be an absolute path (got '${STUB_ERR:-}')" >&2; exit 2 ;; esac
printf '%s\n' "$*" | tee -a "$GH_LOG" >/dev/null
refuse() { printf 'stub: %s\n' "$*" | tee -a "$STUB_ERR" >&2; exit 64; }
# Real `gh api` on an HTTP error: the error JSON on stdout, a summary on stderr, exit 1.
api_fail() {  # $1 = status code, $2 = message
  printf '{"message":"%s","status":"%s"}\n' "$2" "$1"
  echo "gh: $2 (HTTP $1)" >&2
  exit 1
}
# `gh --jq` semantics: strings raw (like `jq -r`), but a JSON null prints an EMPTY line, not `null`.
gh_jq() {  # $1 = the program; stdin = the JSON document
  jq -r "($1) | if . == null then \"\" else . end"
}

if [[ "${1:-} ${2:-}" == "run list" ]]; then
  # Mirror the argv the gate sends, flag by flag; anything else is a refusal (learning 2026-09-25).
  shift 2; jqp=""; seen=""
  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      --workflow=?*) seen="$seen w" ;;
      --branch) [[ "${2:-}" == "main" ]] || refuse "run list --branch '${2:-}' (only main)"; seen="$seen b"; shift ;;
      --status) [[ "${2:-}" == "success" ]] || refuse "run list --status '${2:-}' (only success)"; seen="$seen s"; shift ;;
      --limit) [[ "${2:-}" =~ ^[0-9]+$ ]] || refuse "run list --limit '${2:-}'"; seen="$seen l"; shift ;;
      --json) [[ "${2:-}" == "headSha,createdAt" ]] || refuse "run list --json '${2:-}'"; seen="$seen j"; shift ;;
      --jq) [[ -n "${2:-}" ]] || refuse "run list --jq with no program"; jqp="$2"; seen="$seen q"; shift ;;
      *) refuse "run list with an unexpected argument '$1'" ;;
    esac
    shift
  done
  [[ "$seen" == " w b s l j q" ]] || refuse "run list flags missing or out of order:$seen"
  [[ -n "${STUB_RUNLIST_RC:-}" ]] && { echo "HTTP 502: Bad Gateway" >&2; exit "$STUB_RUNLIST_RC"; }
  # Built with jq, not a `${VAR:-…}` default: a `}` inside that default closes the expansion early.
  json="${STUB_RUNLIST_JSON:-}"
  [[ -n "$json" ]] || json="$(jq -nc --arg w "${STUB_WATERMARK:-}" '[{headSha: $w, createdAt: "2026-01-01T00:00:00Z"}]')"
  gh_jq "$jqp" <<<"$json"; exit $?
fi
[[ "${1:-}" == "api" ]] || refuse "unrouted gh call: $*"

url="${2:-}"
case "$url" in
  */compare/"${STUB_WATERMARK}...refs/heads/main")
    # Ordered BEFORE the generic compare route, which refuses extra args.
    [[ "$#" -eq 4 && "${3:-}" == "--jq" && "${4:-}" == '.status // ""' ]] || refuse "main compare with unexpected args: $*"
    [[ -n "${STUB_MAIN_STATUS:-}" ]] || refuse "main compare asked but STUB_MAIN_STATUS is unset (only the behind arm may ask): $*"
    [[ "$STUB_MAIN_STATUS" == "FAIL" ]] && api_fail 502 "Bad Gateway"
    # Built with --arg, so a status carrying a newline (the annotation-injection row) reaches the
    # gate raw, as an API answer would.
    jq -nc --arg s "$STUB_MAIN_STATUS" '{status: $s}' | gh_jq "$4"; exit $? ;;
  */actions/runs/*)
    [[ "$url" == */actions/runs/"${GITHUB_RUN_ID:-}" && -n "${GITHUB_RUN_ID:-}" ]] || refuse "run read for an unexpected run id: $*"
    [[ "$#" -eq 4 && "${3:-}" == "--jq" && "${4:-}" == ".created_at" ]] || refuse "run read with unexpected args: $*"
    [[ -n "${STUB_RUN_CREATED:-}" ]] || refuse "run read asked but STUB_RUN_CREATED is unset (only the behind arm may ask): $*"
    [[ "$STUB_RUN_CREATED" == "FAIL" ]] && api_fail 502 "Bad Gateway"
    jq -nc --arg c "$STUB_RUN_CREATED" '{id: 1, created_at: $c}' | gh_jq "$4"; exit $? ;;
  */compare/*)
    [[ "$#" -eq 2 ]] || refuse "compare called with unexpected extra args: $*"
    [[ "$url" == *"/compare/${STUB_WATERMARK}...${STUB_AFTER}" ]] || refuse "compare for an unexpected range: $*"
    printf '%s' "$STUB_COMPARE"; exit 0 ;;
  */contents/*)
    [[ "$#" -eq 4 && "${3:-}" == "--jq" ]] || refuse "contents read with unexpected args: $*"
    p="${url#*/contents/}"; ref="${p##*\?ref=}"; p="${p%%\?ref=*}"
    case " ${STUB_INPUTS:-} " in *" $p "*) ;; *) refuse "contents read for an unexpected path '$p'" ;; esac
    case "${4:-}" in
      .content)
        [[ "$ref" == "$STUB_WATERMARK" ]] || refuse "content read for unexpected ref '$ref' (only the watermark's bytes are ever fetched)"
        [[ -n "${STUB_CONTENTS_FAIL:-}" ]] && api_fail 502 "Bad Gateway"
        f="$STUB_BEFORE/$p"
        [[ -f "$f" ]] || refuse "no BEFORE fixture for $p"
        # The real API wraps base64 at 60 columns; the gate pipes `.content` through `base64 -d`.
        base64 -w 60 "$f"; exit 0 ;;
      'select(.type=="file")|.sha')
        case "$ref" in
          "$STUB_WATERMARK") tree="$STUB_BEFORE" ;;
          "$STUB_AFTER") tree="$STUB_HEAD" ;;
          *) refuse "blob read for unexpected ref '$ref'" ;;
        esac
        [[ "${STUB_SHA_FAIL:-}" == "$p@$ref" ]] && api_fail 502 "Bad Gateway"
        # A symlink or submodule makes `select(.type=="file")` print NOTHING and exit 0 (modelled by
        # STUB_SHA_EMPTY); a malformed answer is modelled by STUB_SHA_GARBAGE. Space-separated
        # `<path>@<ref>` lists, so a harness can blank BOTH refs (two empties compare equal).
        case " ${STUB_SHA_EMPTY:-} " in *" $p@$ref "*) exit 0 ;; esac
        case " ${STUB_SHA_GARBAGE:-} " in *" $p@$ref "*) printf 'not-a-sha\n'; exit 0 ;; esac
        f="$tree/$p"
        [[ -f "$f" ]] || api_fail 404 "Not Found"
        { printf 'blob %s\0' "$(wc -c < "$f" | tr -d '[:space:]')"; cat "$f"; } | sha1sum | cut -d' ' -f1
        exit 0 ;;
      *) refuse "contents read with an unexpected --jq program: $4" ;;
    esac ;;
esac
refuse "unrouted gh call: $*"
