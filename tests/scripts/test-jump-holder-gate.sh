#!/usr/bin/env bash
# Guards 4 and 5 of #12867 J-a: tests/scripts/lib/jump-holder-gate.sh (DR-1's verdict, C2) and the DR-1 call
# bastion_replace_jump_refusal in tests/scripts/lib/bastion-host-replace-gate.sh, plus the two repo sweeps over
# every .github/workflows/*.yml.
#
# PROPERTY (Guard 4). A bastion-host-replace run with a server-id pin passes DR-1 only while the committed jump
#   holder is not `bastion`, the live ssh. ingress is not ssh://10.0.1.70:22, and the live read succeeded. Pin `none`
#   (recovery) is exempt and reads nothing. Every workflow that replaces a bastion address calls DR-1 before its apply.
# PROPERTY (Guard 5). No `terraform apply` of apps/web-platform/infra applies a plan that deletes or creates any
#   instance of tls_private_key.ci_ssh or terraform_data.root_authorized_keys, or changes
#   doppler_secret.deploy_ssh_private_key, unless the verdict is `clear`; a plan that leaves the key set alone passes
#   WITHOUT a live read. The gate grades the saved plan by running terraform show itself and records the plan's sha256;
#   ci_key_rotation_bound, the code line directly before every apply of that root, refuses any other bytes (fix round 4).
#   Every apply of that root is preceded, in its job, by a blocking ci_key_rotation_gate on the very saved plan it applies.
#
# HARNESS. tunnel_config_read is replaced by a stub that copies a synthesized config and counts its calls in a file
# (the verdict runs in command substitutions, so a shell counter would not persist). curl, doppler and terraform are
# PATH stubs that log and fail, so nothing here reaches a network; the credential-loader rows give doppler and
# terraform a synthetic answer. terraform's `show -json <saved plan>` prints the fixture JSON the synthesized saved plan
# names (`SYNTHPLAN <json path>` on its first line); STUB_SHOW_RC makes the show fail and STUB_SHOW_MUTATE makes it
# rewrite the plan mid-show. RUNNER_TEMP is a scratch dir, so the binding records stay in it. The live-read rows set
# CF_API_TOKEN/TUNNEL_* to synthetic shapes so the loader is skipped. Without the read stub the must-PASS row is
# live-unreadable (row H-stub). Fixtures are synthesized (cq-test-fixtures-synthesized-only).
#
# MUTATION ROWS are committed rows that drive the mutated input and assert red (the Guard 4/5 matrices, labelled
# G4-n / G5-n). LIB MUTANTS edit a scratch copy of the gate exactly once and must turn a named row red. H1 replays every
# RED row against neutered gates and requires every one to flip. The floors are printf + exit 1, never fail().
#
# The sweeps are a parser of the workflow YAML (python3 -I, PyYAML's safe loader, the C one when built) plus a bash-aware line scanner over each
# run: body (line continuations joined, comments and heredoc bodies dropped, cd/-chdir/working-directory/env
# resolved). It reads what the runner would run in the literal spellings it knows; it proves no absence. Its contract,
# its six rulings and its residuals R1/R2 are stated in the sweep's own header below.
#
# Run:  bash tests/scripts/test-jump-holder-gate.sh
#       bash tests/scripts/test-jump-holder-gate.sh --list-apply-sites   # the R4 apply-site enumeration, then exit
# shellcheck disable=SC2016,SC2030,SC2031,SC2329
# SC2016: jq, python and workflow text are passed literally; SC2030/SC2031: row counters run in subshells on purpose
# (controls and replays unwind with them); SC2329: stubs and helpers reached through "$@" or by name.
set -uo pipefail
# Canonical copy of plugins/soleur/test/test-helpers.sh assert_fixture_dir (byte-identical, #7652).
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
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${DIR}/../.." && pwd)"
case "$ROOT" in /*) : ;; *) printf 'HARNESS: ROOT is not absolute\n' >&2; exit 2 ;; esac
JLIB="${ROOT}/tests/scripts/lib/jump-holder-gate.sh"
RGATE="${ROOT}/tests/scripts/lib/bastion-host-replace-gate.sh"
WFDIR="${ROOT}/.github/workflows"
NAME=test-jump-holder-gate

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL %s\n' "$1"; [[ -z "${2:-}" ]] || printf '       %s\n' "$(head -c 900 <<<"$2")"; }

# INSTRUMENT SELF-TEST (ADR-193): each helper moves its own counter and only it.
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf 'FATAL: INSTRUMENT BROKEN (passes=%d fails=%d after one call each)\n' "$passes" "$fails" >&2
  exit 2
fi
passes=0
fails=0

harness() { printf 'HARNESS: %s\n' "$1" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || harness "jq is required"
command -v python3 >/dev/null 2>&1 || harness "python3 is required"
python3 -I -c 'import yaml' 2>/dev/null || harness "python3 PyYAML is required"
WORK="$(mktemp -d "${TMPDIR}/jhg.XXXXXXXX")" || harness "mktemp failed"
case "$WORK" in /*/jhg.*) : ;; *) harness "mktemp returned '$WORK'" ;; esac
trap 'rm -rf "${WORK:?}"' EXIT

# ── The sweep (python3 -I): modes list | dr1 | c2, over one workflows directory ──────────────────────────────────
SWEEP="$WORK/sweep.py"
cat > "$SWEEP" <<'PY'
import glob, os, posixpath, re, shlex, sys
import yaml

ROOT_DIR = "apps/web-platform/infra"
# Ruling 4's allowlist (fix round 5): the committed terraform roots OTHER than this one. Derived once from the tree as
# every directory holding a tracked *.tf that declares a backend in its terraform {} block, minus ROOT_DIR:
#   git ls-files '*.tf' | xargs grep -lE '^\s*backend\s+"' | xargs -n1 dirname | sort -u
# (a module directory such as apps/web-platform/infra/modules/git-data-userdata declares no backend, so it is not a
# root). Row R4-roots-drift recomputes the list from the tree on every run and fails when it drifts.
OTHER_ROOTS = frozenset([
    "apps/cla-evidence/infra",
    "apps/factory-orchestrator/infra",
    "apps/keyward/infra",
    "apps/web-platform/infra/git-data-root-key",
    "apps/web-platform/infra/inngest-provision-rehearsal",
    "apps/web-platform/infra/lb-staging",
    "apps/web-platform/infra/rung2-rehearsal",
    "apps/web-platform/infra/sentry",
    "infra/github",
    "infra/rundevoo-run",
])
# The KEY roots (#13786, plan Guard 2): committed terraform roots other than ROOT_DIR that declare the CI key set
# (tls_private_key.ci_ssh or doppler_secret.deploy_ssh_private_key). They are NEVER exempt: an apply resolving to one is
# a C2 site like ROOT_DIR's, because nothing below skips a directory that is not in OTHER_ROOTS. Disjoint from
# OTHER_ROOTS; the tree's roots equal OTHER_ROOTS | KEY_ROOTS (row R4-roots-drift), and the declaring roots equal
# KEY_ROOTS | {ROOT_DIR} (row K1-keyroots-declared).
KEY_ROOTS = frozenset([
    "apps/web-platform/infra/ci-ssh-key-root",
])
mode, wfdir = sys.argv[1], sys.argv[2]
if mode == "roots":
    print("\n".join(sorted(OTHER_ROOTS))); sys.exit(0)
if mode == "keyroots":
    print("\n".join(sorted(KEY_ROOTS))); sys.exit(0)
MARK = re.compile(r"""-replace=['"]?(hcloud_server\.bastion|tls_private_key\.bastion_host_ssh)\b"""
                  r"""|(^|[\s;&|(])(source|\.)\s+\S*bastion-host-replace-gate\.sh""", re.M)
HEREDOC = re.compile(r"""(?<!<)<<-?(?!<)\s*(['"]?)([A-Za-z_][A-Za-z0-9_]*)\1""")
CMDPOS = r"""(?:^|[;&|(!{]|\$\(|\bthen\b|\bdo\b|\belse\b|\bif\b|\btime\b|\s--)\s*!?\s*"""
# terraform itself, or scripts/lib/doppler-read.sh's tf/tfapply modes (they cd to apps/web-platform/infra first).
# An env-assignment prefix (`TF_LOG=x terraform ...`) and a `timeout [-k N] [-s SIG] N` wrapper are read through, and
# `tofu` is terraform (review 2026-12-08, #16). Any other spelling of an apply is APPLYISH below: a violation, not a skip.
WRAP = r"""(?:[A-Za-z_][A-Za-z0-9_]*=(?:"[^"]*"|'[^']*'|[^\s;|&)]*)\s+)*(?:timeout(?:\s+-[ks]\s*[^\s;|&)]+|\s+--[^\s;|&)]+)*\s+[0-9.]+[smhd]?\s+)?"""
TF = re.compile(CMDPOS + WRAP + r"""(?P<kw>(?:terraform|tofu)(?P<chdir>(?:\s+-chdir=(?:"[^"]*"|'[^']*'|[^\s;|&)]+))?)"""
                r"""|(?:bash\s+)?["']?[^\s"']*doppler-read\.sh["']?\s+(?:tf|tfapply))\s+(?P<sub>apply|plan)\b""")
CALL = r"""(?:^|[;&|{(]|\bthen\b|\bdo\b|\belse\b)\s*(if\s+!\s*|!\s*)?(?P<kw>%s)\s+("[^"]*"|'[^']*'|[^\s;|&)]+)"""
# A gate call is blocking only in one of three whole-line shapes, which are the only ones the tree uses (fix round 2 of
# 2026-12-08: a third round of sibling `!`/`||`/brace spellings showed a list of non-blocking shapes never closes):
#   A  `<gate> <one word> || exit 1`
#   B  `if ! <gate> <one word>; then`, then only `echo ...` lines, then `exit 1`, then `fi`
#   C  `if ! <gate> <one word>; then exit 1; fi` on one line
# Every other spelling of a call is read as NOT blocking, so the apply it precedes is a violation (fail closed).
BLOCK_A = r"""(?:%s)\s+(?:"[^"]*"|'[^']*'|[^\s;|&)"']+)\s*\|\|\s*exit\s+1"""
BLOCK_B = r"""if\s+!\s*(?:%s)\s+(?:"[^"]*"|'[^']*'|[^\s;|&)"']+)\s*;\s*then"""
BLOCK_C = BLOCK_B + r"""\s+exit\s+1\s*;\s*fi"""
# The binding line (fix round 4): `ci_key_rotation_bound <plan> || exit 1`, exactly, as the code line directly before the
# apply's logical line in the apply's own step.
BOUND_EXACT = re.compile(r"""ci_key_rotation_bound\s+("[^"]*"|'[^']*'|[^\s;|&)"']+)\s*\|\|\s*exit\s+1""")
# F8's plan guard (#12867 C-a, #13894 review ruling E), carried by this sweep because it owns the site set: the code line
# directly before each site's bound is exactly
#   bash "${GITHUB_WORKSPACE}/tests/scripts/lib/bastion-host-replace-gate.sh" connector-guard-plan <the same plan> || exit 1
# (the guard refuses deleting the host of the only live tunnel connector; tests/scripts/test-bastion-host-replace-gate.sh
# owns its behaviour). Checked only where the bound is in place, so a missing bound reports once, as the bound.
# subst() has already removed `${GITHUB_WORKSPACE}/`, so the pin reads the repo-relative path (a workflow spelling the path
# relative would fail closed at run time: bash cannot open it from the root's working directory, and `|| exit 1` stops).
# The sourced function form `bastion_connector_guard_plan <plan> || exit 1` (bastion-host-replace.yml, whose apply step
# sources the library) is accepted as the sourced ci_key_rotation_bound is: whether its definition is reached is R1.
PGUARD_EXACT = re.compile(r"""(?:bash\s+"tests/scripts/lib/bastion-host-replace-gate\.sh"\s+connector-guard-plan|bastion_connector_guard_plan)\s+("[^"]*"|'[^']*'|[^\s;|&)"']+)\s*\|\|\s*exit\s+1""")
PGCALL = re.compile(r"""(?:\bconnector-guard-plan|\bbastion_connector_guard_plan)\s+("[^"]*"|'[^']*'|[^\s;|&)"']+)""")
# The sweep's contract (fix round 2026-12-08, ruling the class of #16; C2 reshaped in fix round 4): every apply the shell
# runs from a run: block is either read as a site by TF above or is a violation. An apply is a command word (terraform or
# tofu at any path, or any shell variable: `$TF`, `"${TERRAFORM}"`), then only -options, then `apply`, which is terraform's
# own grammar. C2 holds for a site when (1) a blocking `ci_key_rotation_gate <saved plan>` (never its .json) on the same
# resolved path precedes it in the job, after the plan's last `plan -out` and after any marketplace action, in a step that
# cannot be skipped apart from the apply's and is not continue-on-error, and (2) the code line directly before the apply's
# logical line in its own step is exactly `ci_key_rotation_bound <the same plan> || exit 1`. The bound refuses at run time
# unless the bytes on disk are the bytes the gate graded (the gate runs terraform show itself), so the sweep models no plan
# JSON and no file write. Outside the contract, and owned by review: an apply composed at runtime from parts
# (`CMD="terraform apply"; $CMD`), or run from a script file the workflow writes.
# Rulings (fix round 4; each binds C2 and DR-1 wherever they share the code):
#   1. Dependency exemption (skippable_from): a gate step with its own if: is exempt only when the apply's if: (with
#      `${{ }}` stripped) has no `||` and one of its top-level `&&`-separated terms fully matches
#      `steps.<gate-id>.outputs.<x> == '<literal>'` or `steps.<gate-id>.(outcome|conclusion) == 'success'`. Any other
#      spelling (a negation, `== false`, `!= true`, format(), a parenthesised term) is skippable.
#   2. After a failure (runs_after_failure): an if: that calls any status function (always, failure, cancelled, success)
#      runs after a failure, unless it is exactly `success()` or `success() && <rest>` where <rest> calls no status
#      function and has no `||`.
#   3. Command position and evaluators, fail closed: quoted text holding an apply is code (an unread apply, a violation)
#      unless the line is a pure message: the command holding the text has the command word echo or printf (or is an
#      assignment, local, export or readonly; widened by command word only: infra_config_red_alert), the line has no pipe
#      (`|`; `||` is a list operator) and no evaluator word at a code position (unquoted, or inside $( ) or backticks; a `|` or an evaluator inside the
#      message's own quotes is prose: six operator messages in the tree name `bash ...` and `doppler run`). A heredoc
#      body holding an apply is code unless the opener's command word is cat (or the opener is `$(cat <<` in an
#      assignment) and the opener line has no `|`. An evaluator word spelled quoted ("bash"), backslashed (\bash) or as a
#      variable followed by -c ($SHELL -c, ${SHELL} -c) is an evaluator.
#   4. Working directory, fail closed (reversed in fix round 5, security P2: a directory string is not the directory
#      the shell is in): every apply is a C2 site UNLESS its resolved directory is a committed terraform root other
#      than this one, named in OTHER_ROOTS, and its directory is certain. It is uncertain when its step uses pushd or
#      popd, a cd inside $( ), ( ) or backticks, or a cd that is not a plain relative literal or not at a command
#      position; when its step sets or names CDPATH (in its run text or its env), makes a symbolic link (ln -s, -sf,
#      -sfn, --symbolic) or copies a directory (cp -r/-R/-a, --recursive, --archive, any rsync), since a CDPATH hop, a
#      link or a copy is a second name for this root; or when the apply's -chdir is absolute, holds a glob, or holds a
#      variable that does not resolve. An absolute -chdir ending in apps/web-platform/infra is this root. A top-level cd
#      or pushd to a plain relative literal still moves the tracked directory (best effort; an uncertain step's applies
#      are sites either way).
#   5. A step whose shell (its own `shell:`, else the job's or workflow's defaults.run.shell) is not bash or sh and whose
#      run text names terraform or tofu is a violation: this scanner reads only the shell.
#   6. Quote removal, fail closed (fix round 5, security P2): each command at a code position (each $( ), ( ) and
#      backtick body read on its own, its parent keeping the word _S_ in its place) is split into words by shlex in posix
#      mode, which removes quotes and backslashes as the shell does (`terraform "apply"`, `ap""ply`, `\apply`,
#      `"terraform" apply`). It is an apply when a word whose basename is terraform or tofu, a shell variable, or a
#      command substitution is followed, past -options only, by the word `apply` (`doppler-read.sh tf|tfapply apply`
#      likewise); a quoted word holding spaces is read again the same way (text handed to an evaluator). A terraform or
#      tofu command word whose subcommand is computed ($X, $( ), a brace or glob) is an unreadable apply. An apply found
#      only after quote removal is a violation wherever its directory is (spell it unquoted), unless the line is a pure
#      message by ruling 3's test. A command shlex cannot split, or one using $'...' or $"..." quoting, that names
#      terraform or tofu is an unreadable apply (a violation). Heredoc bodies that ruling 3 reads as code get the same reading.
#   (Ruling 2 and DR-1 match status functions case-insensitively, as the runner does: fix round 5, security P3. Ruling 1
#   matches no status function; its dependency regex stays case-sensitive, which fails closed.)
# Residuals, stated (verification pass 2026-12-09; a later shape inside one is recorded as "covered by R<n>"):
#   R1. The blocking shapes say how a gate or bound line is written, not whether it is reached. A gate or bound inside an
#       `if` branch, a function never called, a pipeline without pipefail (`{ gate || exit 1; } | tee log`), a subshell
#       whose status is discarded (`( gate || exit 1 ) || true`), after an `exit 0`, or a shape-B body whose "echo line"
#       itself exits 0 reads as blocking. A bound line continuing a list from the line above (`&&`, `||`, `|`) is refused.
#       Review owns reachability.
#   R2. Quoted text handed to another language's interpreter (`python3 -c 'os.system(...)'`, `node -e`, `perl -e`) is
#       read as code only through rulings 3 and 6 (its command word is not echo or printf; its words are dequoted by the
#       shell's rules, not that language's); an apply that language composes from parts is outside the contract. The
#       evaluator list is the shell's own.
#   R3. Closed in #13764 (G1-G6, CTO Ruling T3): all six divergences found in the post-fix-round-5 pass are now closed —
#       redirections interleaved with options between command word and apply (G1), `\<newline>` continuations joined
#       without an injected space on odd trailing backslashes (G2), monotonic cross-step Ruling 4 uncertainty via
#       shlex-dequoted commands and quote-stripped CDPATH/BASH_ENV checks (G3), `eval` nested quoting without whitespace
#       (G4), computed subcommands behind wrappers (G5), and `terraform${IFS}apply` / expansion-suffixed command words
#       (G6). Remaining static-scanner boundary (owned by review alongside R1/R2): runtime-composed command or variable
#       names (`CMD="terraform apply"; $CMD`, `V=CDPATH; export "$V=..."`), or applies/mutations invoked from a script
#       file or external action the workflow runs.
# (An absolute path such as /usr/local/bin/terraform needs no prefix group: the lookbehind already admits a "/" before the name.)
REDIR_OP_BARE = r"""(?:<<<|<<-?|<>|<&|<|>&|>>|>\||>|&>>?)"""
REDIR_OP_FD = r"""(?:\d*(?:<<<|<<-?|<>|<&|<|>&|>>|>\||>)|&>>?)"""
REDIR_TGT = r"""(?:"[^"]*"|'[^']*'|[^\s;|&)<>]+)"""
APPLYISH = re.compile(
    r"""(?P<kw>(?<![\w-])(?:terraform|tofu)\b|\$\{?[A-Za-z_][A-Za-z0-9_]*\}?"?)"""
    r"""(?:\s+-[^\s;|&<>]*|\s+""" + REDIR_OP_FD + r"""\s*""" + REDIR_TGT + r"""|""" + REDIR_OP_BARE + r"""\s*""" + REDIR_TGT + r""")*"""
    r"""\s+(?P<a>apply)\b"""
)
# Ruling 3: an evaluator word, bare, quoted ("bash"), backslashed (\bash), or a variable run with -c ($SHELL -c).
EVALNAME = r"""(?:eval|(?:\S*/)?(?:ba|z|da|k)?sh|ssh|sudo|su|env|xargs|nohup|timeout|doppler|setsid|script|parallel|watch|exec|source)"""
EVALWORD = re.compile(r"""(?:(?<![\w./-])\\?|["'])""" + EVALNAME + r"""(?:["'])?(?![\w./-])|\$\{?[A-Za-z_][A-Za-z0-9_]*\}?["']?\s+-c\b""")
# The message command words. Widened by command word only, never by content (fix round 4 measurement of the tree:
# infra_config_red_alert, scripts/infra-config-red-alert.sh, which files its one argument as issue and Sentry text).
MSGWORD = {"echo", "printf", "local", "export", "readonly", "infra_config_red_alert"}
GATE = re.compile(CALL % "ci_key_rotation_gate")
DR1 = re.compile(CALL % "bastion_replace_jump_refusal")
BOUNDCALL = re.compile(CALL % "ci_key_rotation_bound")
# Ruling 4: every cd/pushd/popd word at a code position; a plain cd is one at a command position with a relative literal.
DIRWORD = re.compile(r"""(?:^|(?<=[\s;&|({!`]))(?P<kw>cd|pushd|popd)(?=$|[\s;&|)`])(?P<arg>\s+(?:"[^"]*"|'[^']*'|[^\s;|&)`]+))?""")
CDPOS = re.compile(r"""(?:^|;|&&|\bthen|\bdo|\belse)\s*$""")
PLAINREL = re.compile(r"""[A-Za-z0-9_.][A-Za-z0-9_./-]*""")
VALOPT = {"-var", "-var-file", "-target", "-replace", "-state", "-state-out", "-backup", "-parallelism", "-lock-timeout", "-out"}

def unq(s):
    s = s.strip()
    if len(s) >= 2 and s[0] == s[-1] and s[0] in "\"'":
        return s[1:-1]
    return s

def subst(text, env):
    text = re.sub(r"\$\{\{\s*env\.([A-Za-z_][A-Za-z0-9_]*)\s*\}\}", lambda m: env.get(m.group(1), m.group(0)), text)
    text = re.sub(r"\$\{GITHUB_WORKSPACE\}/|\$GITHUB_WORKSPACE/", "", text)
    text = re.sub(r"\$\{GITHUB_WORKSPACE\}|\$GITHUB_WORKSPACE\b", ".", text)
    def var(m):
        n = m.group(1) or m.group(2)
        return env[n] if n in env else m.group(0)
    return re.sub(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}|\$([A-Za-z_][A-Za-z0-9_]*)", var, text)

def norm(path, wd):
    p = unq(path)
    if p.startswith(("/", "$", "~")):
        return posixpath.normpath(p)
    return posixpath.normpath(posixpath.join(wd or ".", p))

def strip_comment(line):
    q = None; i = 0
    while i < len(line):
        c = line[i]
        if c == "\\" and q != "'":
            i += 2; continue
        if q:
            if c == q: q = None
        elif c in "\"'":
            q = c
        elif c == "#" and (i == 0 or line[i - 1] in " \t;&|("):
            return line[:i]
        i += 1
    return line

HDBODY = []  # (heredoc opener line, opener offset, body line) of the run block being read; see ruling 3 in events_of
def logical_lines(body):
    out, buf, hd = [], "", None
    del HDBODY[:]
    for raw in body.split("\n"):
        if hd is not None:
            if raw.strip() == hd: hd = None
            else: HDBODY.append((opener, opos, raw))
            continue
        line = strip_comment((buf + raw).rstrip("\r"))
        if (len(line) - len(line.rstrip("\\"))) % 2 == 1:
            buf = line[:-1]; continue
        buf = ""
        if not line.strip(): continue
        m = HEREDOC.search(line)
        if m: hd = m.group(2); opener = line; opos = m.start()
        out.append(line)
    if buf: out.append(buf)
    return out

def scan(line):
    """Two masks over one line: code (the shell reads it as code: not inside quotes, except inside $( ) or backticks
    there) and nested (inside ( ), $( ) or backticks)."""
    code = [False] * len(line); nest = [False] * len(line); st = ["c"]; i = 0
    while i < len(line):
        c, top = line[i], st[-1]
        code[i] = top in ("c", "s", "b")
        nest[i] = any(x in ("s", "b") for x in st)
        if c == "\\" and top != "q":
            if i + 1 < len(line): code[i + 1] = code[i]; nest[i + 1] = nest[i]
            i += 2; continue
        if top == "q":
            if c == "'": st.pop()
        elif top == "d":
            if c == '"': st.pop()
            elif line.startswith("$(", i): st.append("s"); i += 1
            elif c == "`": st.append("b")
        else:
            if c == "'": st.append("q")
            elif c == '"': st.append("d")
            elif c == "`" and top == "b": st.pop()
            elif c == "`": st.append("b")
            elif line.startswith("$(", i): st.append("s"); i += 1
            elif c == "(": st.append("s")
            elif c == ")" and top == "s": st.pop()
        i += 1
    return code, nest

def command_span(line, pos, code):
    """The command a position belongs to: from the last code-position ; & | ( or the line start, to the next one."""
    i = pos
    while i > 0 and not (code[i - 1] and line[i - 1] in ";&|("):
        i -= 1
    j = pos
    while j < len(line) and not (code[j] and line[j] in ";&|)"):
        j += 1
    return line[i:j]

def is_message(line, pos, code):
    """Ruling 3: True only when the line is a pure message about an apply, never one that runs it."""
    return is_message_cmd(line, code, command_span(line, pos, code))

def is_message_cmd(line, code, cmd):
    """is_message for one command's text (ruling 3's test; ruling 6 asks it about a flat command)."""
    # Read on the code mask: a `|` or an evaluator inside the message's own quotes is prose, but one inside $( ) or
    # backticks there, or unquoted, is code (every evaluator spelling of ruling 3 starts at a code position).
    # (`||` is a list operator, not a pipe: `alert "..." "unreachable" || true` is a message.)
    if any(code[i] and line[i + 1:i + 2] != "|" and line[i - 1:i] != "|" for i, c in enumerate(line) if c == "|"): return False
    if any(code[m.start()] for m in EVALWORD.finditer(line)): return False
    try:
        ws = shlex.split(cmd, posix=True)
    except ValueError:
        return False
    while ws and re.match(r"[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=", ws[0]):
        ws = ws[1:]
    return not ws or ws[0] in MSGWORD

def heredoc_is_message(opener, opos):
    """Ruling 3: a heredoc body is text only under a cat opener (or `$(cat <<` in an assignment) on a line with no `|`."""
    if "|" in opener: return False
    code, _ = scan(opener)
    try:
        ws = shlex.split(command_span(opener, opos, code).replace("<<", " <<"), posix=True)
    except ValueError:
        ws = None
    if ws:
        while ws and re.match(r"[A-Za-z_][A-Za-z0-9_]*=", ws[0]) and not ws[0].endswith("$(cat"):
            ws = ws[1:]
        if ws and ws[0] == "cat": return True
    return bool(re.match(r"""\s*(?:local\s+|export\s+|readonly\s+)?[A-Za-z_][A-Za-z0-9_]*="?\$\(cat\s+<<""", opener))

def segment(rest):
    """The argument text of one command: up to the first unquoted | ; & ), with its redirects removed."""
    q = None; i = 0
    while i < len(rest):
        c = rest[i]
        if c == "\\" and q != "'":
            i += 2; continue
        if q:
            if c == q: q = None
        elif c in "\"'":
            q = c
        elif c == "&" and ((i > 0 and rest[i - 1] in "<>") or rest[i + 1:i + 2] == ">"):
            pass
        elif c in "|;&)":
            break
        i += 1
    return re.sub(r"""\d*>>?\s*(&\d+|"[^"]*"|'[^']*'|[^\s"'<>|;&)]+)""", " ", rest[:i])

def words(seg):
    try:
        return shlex.split(seg, posix=True)
    except ValueError:
        return None

def positional(ws):
    pos, skip = [], False
    for w in ws:
        if skip: skip = False; continue
        if w.startswith("-"):
            if w in VALOPT: skip = True
            continue
        pos.append(w)
    return pos

def flat_texts(line):
    """Ruling 6: the line's code as flat texts. Each $( ), ( ) and backtick body is cut out of its parent, which keeps the
    word _S_ in its place, and is returned on its own, so every text splits into commands with its own quotes balanced."""
    out, bufs, st, i = [], [[]], ["c"], 0
    while i < len(line):
        c, top = line[i], st[-1]
        if c == "\\" and top != "q":
            bufs[-1].append(line[i:i + 2]); i += 2; continue
        opener = None
        if top == "q":
            if c == "'": st.pop()
        elif top == "d":
            if c == '"': st.pop()
            elif line.startswith("$(", i): opener = ("s", 2)
            elif c == "`": opener = ("b", 1)
        else:
            if c == "'": st.append("q")
            elif c == '"': st.append("d")
            elif (c == "`" and top == "b") or (c == ")" and top == "s"):
                st.pop(); out.append("".join(bufs.pop())); bufs[-1].append("_S_"); i += 1; continue
            elif line.startswith("$(", i): opener = ("s", 2)
            elif c in "`(": opener = ("b" if c == "`" else "s", 1)
        if opener:
            st.append(opener[0]); bufs.append([]); i += opener[1]; continue
        bufs[-1].append(c); i += 1
    while len(bufs) > 1: out.append("".join(bufs.pop()))
    out.append("".join(bufs[0]))
    return out

def flat_commands(text):
    """Ruling 6: one flat text split at its unquoted ; | & (a redirect's & is not a split)."""
    out, q, cur, i = [], None, "", 0
    while i < len(text):
        c = text[i]
        if c == "\\" and q != "'":
            cur += text[i:i + 2]; i += 2; continue
        if q:
            if c == q: q = None
        elif c in "\"'": q = c
        elif c in ";|&" and not (c == "&" and (text[i - 1:i] in ("<", ">") or text[i + 1:i + 2] == ">")):
            out.append(cur); cur = ""; i += 1; continue
        cur += c; i += 1
    out.append(cur)
    return [x for x in out if x.strip()]

TFNAME = re.compile(r"""\b(?:terraform|tofu)\b""")
CMDVAR = re.compile(r"""\$\{?[A-Za-z_][A-Za-z0-9_]*\}?|.*_S_.*""")
COMPUTED = re.compile(r"""[$*?\[{]|_S_""")
ASSIGNW = re.compile(r"""[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=""")
REDIR_OP_RE = re.compile(r"^" + REDIR_OP_FD + r"$")
REDIR_ATTACHED_RE = re.compile(r"^" + REDIR_OP_FD + r".+$")
OPT_REDIR_BARE_RE = re.compile(REDIR_OP_BARE + r"$")
TF_REDIR_RE = re.compile(r"^(?:\S*/)?(?:[^/\s]*(?:[$*?\]}]|_S_))?(?:terraform|tofu)(?P<op>" + REDIR_OP_BARE + r")(?P<tgt>.*)$")
TF_EXP_SUF_RE = re.compile(r"(?:^|[$*?\]}]|_S_)(?:terraform|tofu)(?:[$*?\[{]|_S_)")
TF_EXP_PRE_RE = re.compile(r"(?:[$*?\]}]|_S_)(?:terraform|tofu)$")
APPLY_WORD_RE = re.compile(r"^apply(?:\d*" + REDIR_OP_BARE + r".*)?$")

def _deq_split_str(text, depth):
    n = 0
    for ft in flat_texts(text):
        for sub in flat_commands(ft):
            try:
                n += deq_applies(shlex.split(sub, posix=True), depth + 1)
            except ValueError:
                # Quoted prose (an apostrophe) does not split; it counts only when, quotes and backslashes dropped, it
                # reads as an apply.
                if APPLYISH.search(re.sub(r"""["'\\]""", "", sub)): n += 1
    return n

def deq_applies(ws, depth=0):
    """Ruling 6: the applies in a dequoted word list (quoted words holding spaces and eval args read again, two levels deep)."""
    n = 0
    head = cmd_head(ws)
    hb = posixpath.basename(ws[head]) if head < len(ws) else ""
    c_idx, c_str = None, None
    if depth < 2 and head < len(ws):
        if hb == "eval":
            return _deq_split_str(" ".join(ws[head + 1:]), depth)
        if hb == "env":
            es = _env_split_args(ws[head + 1:])
            if es is not None and es[1] is not None:
                try:
                    return deq_applies(shlex.split(es[0], posix=True) + es[1], depth + 1)
                except ValueError:
                    return 1 if APPLYISH.search(re.sub(r"""["'\\]""", "", es[0] + " " + " ".join(es[1]))) else 0
        if hb == "find":
            for sub_ws in _find_exec_cmds(ws[head + 1:]):
                n += deq_applies(sub_ws, depth + 1)
        if hb in SHELL_BINS:
            c_idx, c_str = _shell_c_payload(hb, ws, head)
        elif CMDVAR.fullmatch(ws[head]):
            c_idx, c_str = _shell_c_payload("sh", ws, head)
        if c_str is not None and c_idx is None:
            n += _deq_split_str(c_str, depth)
    for j, w in enumerate(ws):
        b, k, tfw = posixpath.basename(w), None, False
        if j == head:
            m_tfr = TF_REDIR_RE.match(w)
            if b in ("terraform", "tofu"): k, tfw = j + 1, True
            elif m_tfr: k, tfw = (j + 1 if m_tfr.group("tgt") else j + 2), True
            elif b == "doppler-read.sh" and j + 1 < len(ws) and ws[j + 1] in ("tf", "tfapply"): k, tfw = j + 2, True
            elif not re.search(r"\s", w) and TF_EXP_SUF_RE.search(b): n += 1
            elif not re.search(r"\s", w) and TF_EXP_PRE_RE.search(b): k, tfw = j + 1, True
            elif CMDVAR.fullmatch(w): k = j + 1
        elif b == "doppler-read.sh" and hb in ("bash", "sh", "zsh", "dash", "ksh") and j + 1 < len(ws) and ws[j + 1] in ("tf", "tfapply"):
            k, tfw = j + 2, True
        if k is not None:
            while k < len(ws):
                if ws[k].startswith("-"):
                    k += 2 if OPT_REDIR_BARE_RE.search(ws[k]) else 1
                elif REDIR_OP_RE.match(ws[k]): k += 2
                elif REDIR_ATTACHED_RE.match(ws[k]): k += 1
                else: break
            if k < len(ws) and (APPLY_WORD_RE.fullmatch(ws[k]) or (tfw and COMPUTED.search(ws[k]))): n += 1
        if depth < 2 and (j == c_idx or re.search(r"\s", w) or (re.search(r"[;|&]", w) and TFNAME.search(w))):
            n += _deq_split_str(w, depth)
    return n

def ansi_c(cmd):
    """Ruling 6: an unquoted $'...' or $"..." (bash decodes it; shlex does not)."""
    q, i = None, 0
    while i < len(cmd):
        c = cmd[i]
        if c == "\\" and q != "'":
            i += 2; continue
        if q:
            if c == q: q = None
        elif c == "$" and cmd[i + 1:i + 2] in ("'", '"'):
            return True
        elif c in "\"'":
            q = c
        i += 1
    return False

def quoted_apply(cmd):
    """Ruling 6: the command's text when quote removal finds an apply its raw spelling hides (or the command names
    terraform or tofu and cannot be split, or uses $'...' / $"..." quoting), else None."""
    raw = ({m.start("a") for m in APPLYISH.finditer(cmd)}
           | {m.start("sub") for m in TF.finditer(cmd) if m.group("sub") == "apply"})
    text = cmd.strip()[:80]
    if TFNAME.search(cmd) and ansi_c(cmd): return "ansi-c or locale quoting: " + text
    try:
        ws = shlex.split(cmd, posix=True)
    except ValueError:
        return ("unsplittable: " + text) if TFNAME.search(cmd) else None
    return text if deq_applies(ws) > len(raw) else None

def ruling6(line):
    """Ruling 6 over one line: (flat command, reason) for each apply found only after quote removal."""
    return [(cmd, r) for ft in flat_texts(line) for cmd in flat_commands(ft) for r in [quoted_apply(cmd)] if r]

def blocking_at(lines, k, kw):
    """True only when lines[k] is gate shape A or C, or shape B with its body read to `fi` (see BLOCK_A/BLOCK_B)."""
    t = lines[k].strip()
    if re.fullmatch(BLOCK_A % kw, t) or re.fullmatch(BLOCK_C % kw, t): return True
    if not re.fullmatch(BLOCK_B % kw, t): return False
    j = k + 1
    while j < len(lines) and re.match(r"echo(\s|$)", lines[j].strip()): j += 1
    return j + 1 < len(lines) and lines[j].strip() == "exit 1" and lines[j + 1].strip() == "fi"

GIT_RO = frozenset({
    "diff", "fetch", "merge-base", "rev-parse", "status", "log",
    "show", "ls-files", "ls-tree", "cat-file", "describe", "rev-list",
})
GIT_VAL_OPTS = frozenset({"-C", "--git-dir", "--work-tree", "--namespace", "--super-prefix"})
GIT_BOOL_OPTS = frozenset({
    "-p", "--paginate", "-P", "--no-pager", "--no-replace-objects", "--bare",
    "--literal-pathspecs", "--glob-pathspecs", "--noglob-pathspecs", "--icase-pathspecs",
    "--no-optional-locks", "--no-lazy-fetch", "--no-advice",
})
GIT_EXEC_ENV = frozenset({
    "GIT_EXTERNAL_DIFF", "GIT_CONFIG_COUNT", "GIT_CONFIG_PARAMETERS",
    "GIT_CONFIG", "GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM",
    "GIT_EXEC_PATH", "GIT_SSH_COMMAND", "GIT_SSH", "GIT_PAGER",
    "GIT_EDITOR", "GIT_SEQUENCE_EDITOR", "GIT_TEMPLATE_DIR",
    "GIT_ASKPASS", "GIT_PROXY_COMMAND", "GIT_UPLOAD_PACK", "GIT_RECEIVE_PACK",
})
PERSIST_ENV_RE = re.compile(r"\b(?:CDPATH|BASH_ENV|" + "|".join(sorted(GIT_EXEC_ENV)) + r")\b")
RM_SAFE = re.compile(r"""^(?:/tmp|\$RUNNER_TEMP|\$\{RUNNER_TEMP\})/[A-Za-z0-9._/-]+$""")
PERSIST_KW = re.compile(r"""\b(?:ln|cp|mv|rsync|tar|git|rm)\b""")
SHELL_PREFIX = frozenset({"!", "{", "if", "then", "do", "else", "elif", "while", "until", "nohup"})
SHELL_BINS = frozenset({"bash", "sh", "zsh", "dash", "ksh", "su"})
SHELL_VAL_OPTS = frozenset({"--rcfile", "--init-file"})
SU_VAL_OPTS = frozenset({"-s", "--shell", "-g", "--group", "-G", "--supp-group", "-w", "--whitelist-environment", "-u"})
SU_SHORT_VAL = "sgGwu"
# Only options that unconditionally consume the next separate argv token belong here (never GNU optional-arg flags
# such as env --block-signal/--default-signal/--ignore-signal or xargs -l/--max-lines/--replace/--eof).
WRAP_VAL_OPTS = {
    "env": frozenset({"-u", "--unset", "-C", "--chdir", "-a", "--argv0", "--env0-from"}),
    "sudo": frozenset({"-u", "--user", "-g", "--group", "-C", "--close-from", "-D", "--chdir",
                       "-h", "--host", "-p", "--prompt", "-R", "--chroot", "-r", "--role",
                       "-T", "--command-timeout", "-t", "--type", "-U", "--other-user"}),
    "nice": frozenset({"-n", "--adjustment"}),
    "setsid": frozenset(),
    "timeout": frozenset({"-k", "--kill-after", "-s", "--signal"}),
    "xargs": frozenset({"-a", "--arg-file", "-d", "--delimiter", "-E", "-I",
                        "-L", "-n", "--max-args", "-P", "--max-procs",
                        "-s", "--max-chars", "--process-slot-var"}),
}
WRAP_SHORT_VAL = {
    "env": "uCa",
    "sudo": "ugCDhpRrTtU",
    "nice": "n",
    "setsid": "",
    "timeout": "ks",
    "xargs": "adEILnPs",
}

def _takes_val(b, a):
    if a in WRAP_VAL_OPTS[b]: return True
    if a.startswith("-") and not a.startswith("--") and len(a) > 2:
        sv = WRAP_SHORT_VAL[b]
        if a[-1] in sv and not any(ch in sv for ch in a[1:-1]):
            return True
    return False

def _shell_c_payload(b, ws, head):
    """Return (ws_index_or_None, cmd_str) for bash/sh/zsh/dash/ksh/su -c/--command, else (None, None)."""
    items, i = [], head + 1
    while i < len(ws):
        if REDIR_OP_RE.match(ws[i]): i += 2; continue
        if REDIR_ATTACHED_RE.match(ws[i]): i += 1; continue
        items.append((i, ws[i])); i += 1
    if b == "su":
        k = 0
        while k < len(items):
            _, a = items[k]
            if a == "--": break
            if a in ("-c", "--command", "--session-command"):
                return items[k + 1] if k + 1 < len(items) else (None, None)
            if a.startswith(("--command=", "--session-command=")):
                return (None, a.split("=", 1)[1])
            if a in SU_VAL_OPTS:
                k += 2; continue
            if a.startswith("-") and not a.startswith("--") and len(a) > 1:
                if "c" in a[1:]:
                    pos = a.index("c")
                    if not any(ch in SU_SHORT_VAL for ch in a[1:pos]):
                        if pos + 1 < len(a): return (None, a[pos + 1:])
                        return items[k + 1] if k + 1 < len(items) else (None, None)
                if a[-1] in SU_SHORT_VAL and not any(ch in SU_SHORT_VAL for ch in a[1:-1]):
                    k += 2; continue
            k += 1
        return (None, None)
    k, saw_c = 0, False
    while k < len(items):
        _, a = items[k]
        if a in ("--", "-"):
            k += 1; break
        if not a.startswith(("-", "+")) or a == "+":
            break
        if a in SHELL_VAL_OPTS:
            k += 2; continue
        if a.startswith("--"):
            k += 1; continue
        if a.startswith("-") and "c" in a[1:]:
            saw_c = True
        k += 1 + sum(1 for ch in a[1:] if ch in "oO")
    if saw_c and k < len(items):
        return items[k]
    return (None, None)

def _has_env_S(a):
    if a in ("-S", "--split-string") or a.startswith("--split-string="): return True
    if a.startswith("-") and not a.startswith("--") and "S" in a[1:]:
        pos = a.index("S")
        return not any(ch in WRAP_SHORT_VAL["env"] for ch in a[1:pos])
    return False

def _env_split_args(args):
    k = 0
    while k < len(args):
        a = args[k]
        if a == "--": return None
        if a in ("-S", "--split-string"):
            return (args[k + 1], args[k + 2:]) if k + 1 < len(args) else ("", None)
        if a.startswith("--split-string="):
            return (a.split("=", 1)[1], args[k + 1:])
        if _has_env_S(a):
            pos = a.index("S")
            if pos + 1 < len(a): return (a[pos + 1:], args[k + 1:])
            return (args[k + 1], args[k + 2:]) if k + 1 < len(args) else ("", None)
        if _takes_val("env", a): k += 2; continue
        if a.startswith("-"): k += 1; continue
        return None
    return None

def _find_exec_cmds(args):
    out, k = [], 0
    while k < len(args):
        if args[k] in ("-exec", "-execdir", "-ok", "-okdir"):
            k += 1
            sub_ws = []
            while k < len(args) and args[k] not in (";", "+"):
                sub_ws.append(args[k]); k += 1
            if sub_ws: out.append(sub_ws)
        k += 1
    return out

def strip_redirs(args):
    out, i = [], 0
    while i < len(args):
        if REDIR_OP_RE.match(args[i]):
            i += 2; continue
        if REDIR_ATTACHED_RE.match(args[i]):
            i += 1; continue
        out.append(args[i]); i += 1
    return out

def cmd_head(ws):
    i = 0
    while i < len(ws):
        w = ws[i]
        if REDIR_OP_RE.match(w): i += 2; continue
        if REDIR_ATTACHED_RE.match(w): i += 1; continue
        if ASSIGNW.match(w) or w in SHELL_PREFIX or w == "--":
            i += 1; continue
        if w == "case":
            try:
                i = ws.index("in", i + 1) + 1
            except ValueError:
                return i
            if i < len(ws) and (ws[i].endswith(")") or ws[i] == "_S_"):
                i += 1
            continue
        if w.endswith(")"):
            i += 1; continue
        if w == "command":
            j = i + 1
            while j < len(ws):
                a = ws[j]
                if a == "--": j += 1; break
                if a.startswith("-") and a != "-":
                    if not a.startswith("--") and ("v" in a[1:] or "V" in a[1:]):
                        return i
                    j += 1; continue
                break
            i = j; continue
        if w == "builtin":
            i += 1
            if i < len(ws) and ws[i] == "--": i += 1
            continue
        if w == "exec":
            i += 1
            while i < len(ws):
                a = ws[i]
                if a == "--": i += 1; break
                if a == "-a" or (a.startswith("-") and not a.startswith("--") and len(a) > 1 and a[-1] == "a" and set(a[1:-1]) <= {"c", "l"}):
                    i += 2; continue
                if a.startswith("-") and a != "-":
                    i += 1; continue
                break
            continue
        b = posixpath.basename(w)
        if b == "time":
            i += 1
            while i < len(ws):
                a = ws[i]
                if a == "--": i += 1; break
                if a in ("-f", "-o", "--format", "--output"): i += 2; continue
                if a.startswith("-") and a != "-": i += 1; continue
                break
            continue
        if b in WRAP_VAL_OPTS:
            start = i
            i += 1
            while i < len(ws):
                a = ws[i]
                if a == "--": i += 1; break
                if b == "env":
                    if _has_env_S(a): return start
                    if a == "-" or ASSIGNW.match(a): i += 1; continue
                if _takes_val(b, a): i += 2; continue
                if a.startswith("-") and a != "-": i += 1; continue
                break
            if b == "timeout" and i < len(ws):
                i += 1
            continue
        if b == "doppler" and i + 1 < len(ws) and ws[i + 1] == "run":
            try:
                i = ws.index("--", i + 2) + 1
                continue
            except ValueError:
                return i
        return i
    return len(ws)

def git_is_uncertain(args):
    i = 0
    while i < len(args):
        a = args[i]
        if a in GIT_VAL_OPTS:
            if i + 1 >= len(args): return True
            i += 2; continue
        if a.startswith("-C") or any(a.startswith(o + "=") for o in ("--git-dir", "--work-tree", "--namespace", "--super-prefix")):
            i += 1; continue
        if a in GIT_BOOL_OPTS:
            i += 1; continue
        if a.startswith("-"): return True
        return a not in GIT_RO
    return True

def rm_is_uncertain(args):
    targets, opt_done = [], False
    for a in args:
        if not opt_done:
            if a == "--": opt_done = True; continue
            if a.startswith("-") and a != "-": continue
        targets.append(a)
    if not targets: return True
    for t in targets:
        if not RM_SAFE.fullmatch(t) or ".." in t.split("/") or "//" in t or t.endswith("/"):
            return True
    return False

def _persists_ws(ws, depth=0):
    idx = cmd_head(ws)
    if idx >= len(ws): return False
    b = posixpath.basename(ws[idx])
    args = strip_redirs(ws[idx + 1:])
    if depth < 2 and b == "eval":
        rest = " ".join(ws[idx + 1:])
        return any(cmd_persists_uncertain(sub, depth + 1) for ft in flat_texts(rest) for sub in flat_commands(ft))
    if depth < 2 and b == "env":
        es = _env_split_args(ws[idx + 1:])
        if es is None: return False
        if es[1] is None: return True
        try:
            sub_ws = shlex.split(es[0], posix=True) + es[1]
        except ValueError:
            return bool(PERSIST_KW.search(re.sub(r"""["'\\]""", "", es[0] + " " + " ".join(es[1]))))
        return _persists_ws(sub_ws, depth + 1)
    if depth < 2 and b == "find":
        return any(_persists_ws(sub_ws, depth + 1) for sub_ws in _find_exec_cmds(args))
    if depth < 2 and (b in SHELL_BINS or CMDVAR.fullmatch(ws[idx])):
        _, c_str = _shell_c_payload(b if b in SHELL_BINS else "sh", ws, idx)
        if c_str is not None:
            return any(cmd_persists_uncertain(sub, depth + 1) for ft in flat_texts(c_str) for sub in flat_commands(ft))
    if b in ("mv", "rsync", "tar"): return True
    if b == "ln":
        for a in args:
            if a == "--": break
            if a.startswith("--"):
                if a.split("=", 1)[0].startswith("--sy"): return True
            elif a.startswith("-") and a != "-" and "s" in a[1:]:
                return True
        return False
    if b == "cp":
        for a in args:
            if a == "--": break
            if a.startswith("--"):
                if a.split("=", 1)[0].startswith(("--sy", "--rec", "--arc")): return True
            elif a.startswith("-") and a != "-" and re.search(r"[srRa]", a[1:]):
                return True
        return False
    if b == "git":
        for pre in ws[:idx]:
            if ASSIGNW.match(pre) and pre.split("=", 1)[0].rstrip("+") in GIT_EXEC_ENV:
                return True
        return git_is_uncertain(args)
    if b == "rm": return rm_is_uncertain(args)
    return False

def cmd_persists_uncertain(cmd, depth=0):
    try:
        ws = shlex.split(cmd, posix=True)
    except ValueError:
        return bool(PERSIST_KW.search(re.sub(r"""["'\\]""", "", cmd)))
    return _persists_ws(ws, depth)

def step_persists_uncertain(lines, senv=None):
    """Ruling 4 (CTO Ruling T3): step actions that can create or redirect a root path across steps in the job."""
    if any(k in ("CDPATH", "BASH_ENV") or k in GIT_EXEC_ENV for k in (senv or {})): return True
    for line in lines:
        if PERSIST_ENV_RE.search(re.sub(r"""["'\\]""", "", line)): return True
        for ft in flat_texts(line):
            for cmd in flat_commands(ft):
                if cmd_persists_uncertain(cmd): return True
    for opener, opos, raw in HDBODY:
        if PERSIST_ENV_RE.search(re.sub(r"""["'\\]""", "", raw)):
            if "GITHUB_ENV" in re.sub(r"""["'\\]""", "", opener) or not heredoc_is_message(opener, opos):
                return True
        if not heredoc_is_message(opener, opos):
            for ft in flat_texts(raw):
                for cmd in flat_commands(ft):
                    if cmd_persists_uncertain(cmd): return True
    return False

def dir_uncertain(lines):
    """Ruling 4: the step's directory tracking is uncertain."""
    for line in lines:
        code, nest = scan(line)
        for m in DIRWORD.finditer(line):
            ks = m.start("kw")
            if not code[ks]: continue
            if m.group("kw") in ("pushd", "popd") or nest[ks]: return True
            arg = unq(m.group("arg") or "")
            if not PLAINREL.fullmatch(arg) or not CDPOS.search(line[:ks]): return True
    return False

def chdir_eff(arg, wd):
    """The directory of `-chdir=<arg>`, and whether it is uncertain (ruling 4)."""
    a = unq(arg)
    if a.startswith("/"):
        if posixpath.normpath(a).endswith("/" + ROOT_DIR): return ROOT_DIR, False
        return posixpath.normpath(a), True
    if re.search(r"[*?\[]", a) or "$" in a: return norm(a, wd), True
    return norm(a, wd), False

def events_of(run, wd, env, coe=False, job_unc=False):
    ev = []
    lines = logical_lines(subst(run, env))
    persists = step_persists_uncertain(lines, env)
    unc = job_unc or persists or dir_uncertain(lines)
    line_wd = []
    for k, line in enumerate(lines):
        line_wd.append(wd)
        found = []
        code, nest = scan(line)
        for m in DIRWORD.finditer(line):
            ks = m.start("kw")
            if not code[ks] or nest[ks] or m.group("kw") == "popd": continue
            arg = unq(m.group("arg") or "")
            if PLAINREL.fullmatch(arg) and CDPOS.search(line[:ks]) or (m.group("kw") == "pushd" and PLAINREL.fullmatch(arg)):
                found.append((m.start(), "cd", arg))
        tf_applies = set()
        for m in TF.finditer(line):
            if not code[m.start("kw")]: continue
            if m.group("sub") == "apply": tf_applies.add(m.start("sub"))
            # The directory is resolved in event order below, so a `cd` earlier on the same line counts (#17).
            if m.group("kw").startswith(("terraform", "tofu")):
                chdir = (m.group("chdir") or "").strip()
                eff = ("chdir", chdir.split("=", 1)[1]) if chdir else ("wd", None)
            else:
                eff = ("root", None)
            found.append((m.start(), m.group("sub"), (eff, words(segment(line[m.end():])))))
        for m in APPLYISH.finditer(line):
            if m.start("a") in tf_applies: continue
            ks = m.start("kw")
            # A command word quoted on its own (`"$TF" apply`) is code wherever it sits; other quoted text holding an
            # apply is code unless the line is a pure message (ruling 3).
            qword = ks > 0 and line[ks - 1] in "\"'" and m.group("kw").endswith(line[ks - 1])
            if not code[ks] and not qword and is_message(line, ks, code): continue
            found.append((m.start(), "unread", m.group(0)[:80]))
        for cmd, why in ruling6(line):
            # A message inside a { } group or after then/do/else is still a message (ruling 3's test on its own words).
            if not is_message_cmd(line, code, re.sub(r"^\s*(?:(?:\{|then|do|else)\s+)*", "", cmd)):
                found.append((len(line), "quoted", why))
        for kind, rx, kw in (("gate", GATE, "ci_key_rotation_gate"), ("dr1", DR1, "bastion_replace_jump_refusal"),
                             ("bound", BOUNDCALL, "ci_key_rotation_bound")):
            for m in rx.finditer(line):
                if code[m.start("kw")]:
                    found.append((m.start(), kind, (unq(m.group(3)), blocking_at(lines, k, kw))))
        for _, kind, data in sorted(found, key=lambda t: t[0]):
            if kind == "cd":
                wd = norm(data, wd)
                continue
            if kind in ("apply", "plan"):
                (how, arg), ws = data
                cunc = False
                if how == "chdir": eff, cunc = chdir_eff(arg, wd)
                else: eff = wd if how == "wd" else ROOT_DIR
                if kind == "apply":
                    if how == "wd" and ("${{" in eff or eff.startswith("$")):
                        ev.append({"k": "unresolved", "wd": eff}); continue
                    plan = None if ws is None else (positional(ws)[0] if positional(ws) else None)
                    plan = norm(plan, eff) if plan else None
                    ev.append({"k": "apply", "wd": eff, "plan": plan, "parsed": ws is not None, "uncertain": unc or cunc,
                               "bound": bound_before(lines, k, line_wd, plan),
                               "pguard": pguard_before(lines, k, line_wd, plan) if plan else "missing", "line": k})
                elif ws:
                    o = None
                    for j, w in enumerate(ws):
                        if w.startswith("-out="): o = w[5:]
                        elif w == "-out" and j + 1 < len(ws): o = ws[j + 1]
                    if o: ev.append({"k": "planout", "wd": eff, "plan": norm(o, eff)})
            elif kind == "unread":
                ev.append({"k": "unread", "text": data})
            elif kind == "quoted":
                ev.append({"k": "quoted", "text": data})
            else:
                arg, blocking = data
                # A gate in a continue-on-error step cannot stop the job (review 2026-12-08, #19).
                ev.append({"k": kind, "wd": wd, "arg": arg if kind == "dr1" else norm(arg, wd), "raw": arg,
                           "blocking": blocking and not coe, "line": k})
    # Ruling 3: an apply in a heredoc body is code unless the body is a cat message.
    for opener, opos, raw in list(HDBODY):
        if heredoc_is_message(opener, opos): continue
        for m in APPLYISH.finditer(raw):
            ev.append({"k": "unread", "text": "heredoc: " + m.group(0)[:70]})
        for _, why in ruling6(raw):
            ev.append({"k": "quoted", "text": "heredoc: " + why})
    return ev, persists

def bound_before(lines, k, line_wd, plan):
    """The binding check (fix round 4): the code line directly before the apply's logical line, in its step."""
    if k == 0: return "missing"
    t = lines[k - 1].strip()
    code, _ = scan(lines[k - 1])
    calls = [m for m in BOUNDCALL.finditer(lines[k - 1]) if code[m.start("kw")]]
    if not calls: return "missing"
    if norm(unq(calls[0].group(3)), line_wd[k - 1]) != plan: return "otherplan"
    if not BOUND_EXACT.fullmatch(t): return "unblocking"
    if k >= 2 and re.search(r"(&&|\|)\s*$", lines[k - 2]): return "chained"
    return "ok"

def pguard_before(lines, k, line_wd, plan):
    """F8's plan guard: the code line directly before the bound (lines[k - 1]), in the apply's step."""
    if k < 2: return "missing"
    t = lines[k - 2].strip()
    code, _ = scan(lines[k - 2])
    calls = [m for m in PGCALL.finditer(lines[k - 2]) if code[m.start()]]
    if not calls: return "missing"
    if norm(unq(calls[0].group(1)), line_wd[k - 2]) != plan: return "otherplan"
    if not PGUARD_EXACT.fullmatch(t): return "unblocking"
    if k >= 3 and re.search(r"(&&|\|)\s*$", lines[k - 3]): return "chained"
    return "ok"

# Status functions match case-insensitively (fix round 5, security P3): the runner looks them up OrdinalIgnoreCase.
AFTER_FAIL_FN = re.compile(r"""\b(always|failure|cancelled|success)\s*\(""", re.I)
def strip_expr(cond):
    c = cond.strip()
    m = re.fullmatch(r"\$\{\{(.*)\}\}", c, re.S)
    return (m.group(1) if m else c).strip()

def runs_after_failure(cond):
    """Ruling 2."""
    c = strip_expr(cond)
    if not AFTER_FAIL_FN.search(c): return False
    if re.fullmatch(r"success\(\s*\)", c, re.I): return False
    m = re.fullmatch(r"success\(\s*\)\s*&&(?P<rest>.+)", c, re.S | re.I)
    if m and not AFTER_FAIL_FN.search(m.group("rest")) and "||" not in m.group("rest"): return False
    return True

def top_and_terms(c):
    """The top-level `&&`-separated terms of an expression (outside quotes and parentheses)."""
    terms, depth, q, cur, i = [], 0, None, "", 0
    while i < len(c):
        ch = c[i]
        if q:
            if ch == q: q = None
        elif ch == "'": q = ch
        elif ch == "(": depth += 1
        elif ch == ")": depth -= 1
        elif depth == 0 and c.startswith("&&", i):
            terms.append(cur); cur = ""; i += 2; continue
        cur += ch; i += 1
    terms.append(cur)
    return [t.strip() for t in terms]

def skippable_from(g, e):
    """A gate step whose own if: the apply's step does not share can be skipped while the apply runs. Ruling 1 states the
    one exemption: an apply whose if: requires the gate step's success."""
    if g["cond"] in ("", e["cond"]): return False
    if not g["sid"]: return True
    c = strip_expr(e["cond"])
    if "||" in c: return True
    sid = re.escape(g["sid"])
    dep = re.compile(r"""steps\.%s\.(?:outputs\.[A-Za-z0-9_-]+\s*==\s*'[^']+'|(?:outcome|conclusion)\s*==\s*'success')""" % sid)
    return not any(dep.fullmatch(t) for t in top_and_terms(c))

def load(path):
    with open(path) as f:
        text = f.read()
    try:
        return text, yaml.load(text, Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))  # same safe schema; the C loader is ~10x faster
    except yaml.YAMLError as e:
        return text, e

def shell_of(*levels):
    for s in levels:
        if s: return str(s).split()[0] if str(s).split() else ""
    return "bash"

files = sorted(glob.glob(os.path.join(wfdir, "*.yml")))
if not files:
    print("UNREADABLE no workflow files in " + wfdir); sys.exit(3)
sites = 0; viol = []; marked = []; nfiles = 0; dr1_sites = 0
for path in files:
    base = os.path.basename(path)
    text, doc = load(path)
    if not isinstance(doc, dict):
        viol.append("%s: UNPARSEABLE workflow (%s)" % (base, doc)); continue
    nfiles += 1
    wenv = {k: str(v) for k, v in (doc.get("env") or {}).items()}
    wruns = (doc.get("defaults") or {}).get("run") or {}
    wdef = wruns.get("working-directory")
    is_marked = bool(MARK.search(text))
    if is_marked: marked.append(base)
    for jname, job in (doc.get("jobs") or {}).items():
        if not isinstance(job, dict) or not isinstance(job.get("steps"), list): continue
        jenv = dict(wenv); jenv.update({k: str(v) for k, v in (job.get("env") or {}).items()})
        jruns = (job.get("defaults") or {}).get("run") or {}
        jdef = jruns.get("working-directory") or wdef
        ev = []
        job_unc = False
        for si, st in enumerate(job["steps"]):
            if isinstance(st, dict) and isinstance(st.get("uses"), str) and not st["uses"].startswith("./"):
                # A marketplace action between the gate and the apply can rewrite any file (download-artifact, cache):
                # it restarts the plan, as a plan -out does (fix round 2 of 2026-12-08). Repo-local ./ actions are read
                # by review, not by this sweep.
                ev.append({"k": "uses", "step": st.get("name") or st["uses"], "si": si, "plan": None,
                           "cond": str(st.get("if", "")).strip(), "sid": ""})
                continue
            if not isinstance(st, dict) or not isinstance(st.get("run"), str): continue
            sname = st.get("name") or st.get("id") or "<unnamed>"
            sh = shell_of(st.get("shell"), jruns.get("shell"), wruns.get("shell"))
            if posixpath.basename(sh) not in ("bash", "sh") and re.search(r"\b(terraform|tofu)\b", st["run"]):
                viol.append("C2 %s job=%s step=%r: a step whose shell is %r names terraform or tofu; this sweep reads only bash or sh (ruling 5)" % (base, jname, sname, sh))
                viol.append("DR1 %s job=%s step=%r: a step whose shell is %r names terraform or tofu; this sweep reads only bash or sh (ruling 5)" % (base, jname, sname, sh))
                continue
            senv = dict(jenv); senv.update({k: str(v) for k, v in (st.get("env") or {}).items()})
            wd = st.get("working-directory") or jdef or "."
            wd = norm(subst(str(wd), senv), ".")
            coe = str(st.get("continue-on-error", "false")).strip().lower() not in ("false", "")
            cond = str(st.get("if", ""))
            step_ev, step_persists = events_of(st["run"], wd, senv, coe, job_unc)
            if step_persists:
                job_unc = True
            for e in step_ev:
                e["step"] = sname
                e["si"] = si
                e["runs_after_failure"] = runs_after_failure(cond)
                e["cond"] = cond.strip()
                e["sid"] = str(st.get("id") or "")
                ev.append(e)
        for i, e in enumerate(ev):
            where = "%s job=%s step=%r" % (base, jname, e.get("step"))
            if e["k"] == "unread":
                viol.append("C2 %s: an apply the sweep cannot read (%s); spell it terraform [-chdir=<dir>] apply <plan> (ruling 3)" % (where, e["text"]))
                continue
            if e["k"] == "quoted":
                viol.append("C2 %s: an apply spelled with shell quoting or escapes, read only after quote removal (%s); spell it unquoted: terraform [-chdir=<dir>] apply <plan> (ruling 6)" % (where, e["text"]))
                continue
            if e["k"] == "unresolved":
                viol.append("C2 %s: an apply whose working directory does not resolve (%s); give it a literal or env working-directory" % (where, e["wd"]))
                continue
            if e["k"] != "apply": continue
            if is_marked:
                dr1_sites += 1
                # DR-1 owes the same step rules as C2 (fix round 2): its step must not be skippable apart from the apply,
                # and the apply must not run after a failure.
                good = [x for x in ev[:i] if x["k"] == "dr1" and x["blocking"] and not skippable_from(x, e)]
                if not good:
                    viol.append("DR1 %s: a workflow that replaces a bastion address applies with no blocking bastion_replace_jump_refusal (in a step the apply cannot run without) before it in this job" % where)
                elif e["runs_after_failure"]:
                    viol.append("DR1 %s: the apply's step runs after a failure (an if: calling a status function, ruling 2), so a refusing DR-1 does not stop it" % where)
            if not e["parsed"]:
                if mode == "c2": viol.append("C2 %s: the apply's arguments did not parse" % where)
                continue
            if e["wd"] in OTHER_ROOTS and not e["uncertain"]: continue
            sites += 1
            tag = ("" if e["wd"] == ROOT_DIR else " (a site by ruling 4: its directory is uncertain)" if e["uncertain"]
                   else " (a site by ruling 4: %s is not a listed other terraform root)" % e["wd"])
            if not e["plan"]:
                if mode == "c2": viol.append("C2 %s: applies %s without a saved plan (convert to plan -out, gate, bound, apply <plan>)%s" % (where, e["wd"], tag))
                if mode == "list": print("SITE %s job=%s step=%r plan=- %s" % (base, jname, e["step"], "NO-SAVED-PLAN"))
                continue
            # A new plan -out of the same file, or a marketplace action, starts the plan over.
            start = max([j for j in range(i) if (ev[j]["k"] == "planout" and ev[j]["plan"] == e["plan"]) or ev[j]["k"] == "uses"], default=-1)
            gates = [ev[g] for g in range(start + 1, i) if ev[g]["k"] == "gate"]
            mine = [g for g in gates if g["arg"] == e["plan"]]
            ok = any(g["blocking"] and not skippable_from(g, e) for g in mine)
            bound = e["bound"]
            if bound == "missing":
                bounds = [x for x in ev if x["k"] == "bound" and x["arg"] == e["plan"]]
                if any(x["si"] == e["si"] for x in bounds): bound = "notadjacent"
                elif bounds: bound = "otherstep"
            if mode == "list":
                print("SITE %s job=%s step=%r plan=%s %s%s" % (base, jname, e["step"], e["plan"], "gated" if ok and bound == "ok" else "UNGATED", tag))
            if mode != "c2": continue
            if ok and e["runs_after_failure"]:
                viol.append("C2 %s: applies %s in a step whose if: runs after a failure (a status function, ruling 2), so a refusing gate does not stop it" % (where, e["plan"]))
            if not ok:
                why = ("its ci_key_rotation_gate step has an if: the apply's step does not share, so the gate can be skipped (ruling 1)" if any(g["blocking"] and skippable_from(g, e) for g in mine)
                       else "its ci_key_rotation_gate call is not blocking (use `|| exit 1` or `if !`)" if mine
                       else "the job's ci_key_rotation_gate takes the plan's JSON, not the saved plan it applies" if any(g["raw"].endswith(".json") for g in gates)
                       else "a ci_key_rotation_gate runs on a different saved plan than the one this apply applies" if gates
                       else "no ci_key_rotation_gate on the saved plan it applies precedes it in this job")
                viol.append("C2 %s: applies %s: %s%s" % (where, e["plan"], why, tag))
            if bound != "ok":
                why = {"missing": "no `ci_key_rotation_bound <plan> || exit 1` binds it: the code line before the apply's logical line must be that call",
                       "notadjacent": "its ci_key_rotation_bound is not the code line directly before the apply's logical line",
                       "otherstep": "its ci_key_rotation_bound is in another step (it must be the code line directly before the apply, in the apply's step)",
                       "otherplan": "the ci_key_rotation_bound directly before it names another plan",
                       "unblocking": "the ci_key_rotation_bound directly before it is not exactly `ci_key_rotation_bound <plan> || exit 1`",
                       "chained": "the ci_key_rotation_bound directly before it continues a list from the line above (&&, || or |), so it may not run"}[bound]
                viol.append("C2 %s: applies %s: %s%s" % (where, e["plan"], why, tag))
            elif e["pguard"] != "ok":
                why = {"missing": "no F8 plan guard: the code line before its ci_key_rotation_bound must be `bash \"${GITHUB_WORKSPACE}/tests/scripts/lib/bastion-host-replace-gate.sh\" connector-guard-plan <plan> || exit 1`",
                       "otherplan": "the F8 plan guard before its bound names another plan",
                       "unblocking": "the F8 plan guard before its bound is not exactly `bash \"${GITHUB_WORKSPACE}/tests/scripts/lib/bastion-host-replace-gate.sh\" connector-guard-plan <plan> || exit 1`",
                       "chained": "the F8 plan guard before its bound continues a list from the line above (&&, || or |), so it may not run"}[e["pguard"]]
                viol.append("C2 %s: applies %s: %s (#13894 ruling E)%s" % (where, e["plan"], why, tag))
        # A gate given a .json is a violation wherever it sits (fix round 4: the gate grades only a saved plan).
        if mode == "c2":
            for x in ev:
                if x["k"] == "gate" and x["raw"].endswith(".json"):
                    viol.append("C2 %s job=%s step=%r: ci_key_rotation_gate %s is given a .json argument; pass the saved plan (the gate runs terraform show itself)" % (base, jname, x["step"], x["raw"]))
if mode == "list":
    print("FILES=%d SITES=%d" % (nfiles, sites)); sys.exit(0)
want = "DR1 " if mode == "dr1" else "C2 "
mine = [v for v in viol if v.startswith(want) or "UNPARSEABLE" in v]
for v in mine: print("VIOLATION " + v)
for m in marked: print("MARKED " + m)
print("FILES=%d SITES=%d DR1_SITES=%d MARKED=%d VIOLATIONS=%d" % (nfiles, sites, dr1_sites, len(marked), len(mine)))
sys.exit(1 if mine else 0)
PY

if [[ "${1:-}" == --list-apply-sites ]]; then
  python3 -I "$SWEEP" list "$WFDIR"
  exit $?
fi

# ── PATH stubs: nothing here reaches a network ───────────────────────────────────────────────────────────────────
mkdir -p "$WORK/bin"
EXT_LOG="$WORK/ext.log"; : > "$EXT_LOG"
for t in curl doppler terraform; do
  cat > "$WORK/bin/$t" <<SH
#!/usr/bin/env bash
printf '%s %s\n' "$t" "\$*" >> "$EXT_LOG"
case "\${STUB_LOADER:-off}/$t/\$*" in
  on/doppler/"secrets get CF_API_TOKEN -p soleur -c prd_terraform --plain --raw") printf 'SYNTH-LOADED-TOKEN'; exit 0 ;;
  on/terraform/*" output -raw cf_tunnel_id") printf '11111111-2222-3333-4444-555555555555'; exit 0 ;;
  on/terraform/*" output -raw cf_tunnel_account_id") printf '0123456789abcdef0123456789abcdef'; exit 0 ;;
esac
exit 97
SH
  chmod +x "$WORK/bin/$t"
done
# terraform show -json <saved plan> (fix round 4: the gate runs it itself). The synthesized saved plan's first line is
# `SYNTHPLAN <fixture json>`; the show prints that JSON. STUB_SHOW_RC fails the show; STUB_SHOW_MUTATE appends to the plan
# file while "showing" it (the plan changed during the show).
cat > "$WORK/bin/terraform" <<SH
#!/usr/bin/env bash
printf '%s %s\n' terraform "\$*" >> "$EXT_LOG"
a=("\$@"); if [[ "\${a[0]:-}" == -chdir=* ]]; then cd "\${a[0]#-chdir=}" || exit 94; a=("\${a[@]:1}"); fi
if [[ "\${a[0]:-} \${a[1]:-}" == "show -json" && \${#a[@]} -eq 3 ]]; then
  [[ -n "\${STUB_SHOW_MUTATE:-}" ]] && printf 'mutated\n' >> "\${a[2]}"
  [[ "\${STUB_SHOW_RC:-0}" -eq 0 ]] || exit "\$STUB_SHOW_RC"
  read -r tag src < "\${a[2]}" || exit 96
  [[ "\$tag" == SYNTHPLAN ]] || exit 95
  cat "\$src"; exit
fi
case "\${STUB_LOADER:-off}/\$*" in
  on/*" output -raw cf_tunnel_id") printf '11111111-2222-3333-4444-555555555555'; exit 0 ;;
  on/*" output -raw cf_tunnel_account_id") printf '0123456789abcdef0123456789abcdef'; exit 0 ;;
esac
exit 97
SH
export PATH="$WORK/bin:$PATH"
export RUNNER_TEMP="$WORK/rt"; mkdir -p "$RUNNER_TEMP"
export CF_API_TOKEN=SYNTH-ENV-TOKEN TUNNEL_ACCOUNT_ID=fedcba9876543210fedcba9876543210 TUNNEL_ID=aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee

# H-resolve (ja-te-04 part A): every external client the gate can call resolves to its logging stub before the first
# gate call. Compared with the literal $WORK/bin/<name> path, never `command -v` merely succeeding, so a host with no
# real doppler cannot pass it vacuously; the message names the first client that does not resolve.
cases=$((cases + 1))
h_resolve_miss=""
for t in curl doppler terraform; do
  if [[ "$(command -v "$t" 2>/dev/null || true)" != "$WORK/bin/$t" ]]; then
    h_resolve_miss="$t -> $(command -v "$t" 2>/dev/null || echo '<unresolved>')"
    break
  fi
done
if [[ -z "$h_resolve_miss" ]]; then
  pass "H-resolve: curl, doppler and terraform resolve to the suite's logging stubs in \$WORK/bin"
else
  fail "H-resolve: an external client does not resolve to its stub (first: $h_resolve_miss)"
fi
unset h_resolve_miss

# ── The libraries under test ─────────────────────────────────────────────────────────────────────────────────────
LIB_PRESENT=0
if [[ -f "$JLIB" && -f "$RGATE" ]]; then
  # shellcheck source=tests/scripts/lib/bastion-host-replace-gate.sh
  source "$RGATE"
  declare -F jump_holder_verdict >/dev/null && declare -F ci_key_rotation_gate >/dev/null \
    && declare -F bastion_replace_jump_refusal >/dev/null && LIB_PRESENT=1
fi
# RED until the libraries exist: every row then fails on the stub, never skips.
if [[ "$LIB_PRESENT" != 1 ]]; then
  jump_holder_verdict() { echo "NOT-IMPLEMENTED"; return 99; }
  ci_key_rotation_gate() { echo "ci_key_rotation_gate: NOT IMPLEMENTED"; return 99; }
  bastion_replace_jump_refusal() { echo "bastion_replace_jump_refusal: NOT IMPLEMENTED"; return 99; }
fi

READS="$WORK/reads.log"
STUB_CFG=""
STUB_READ_RC=0
# The read stub: records what the verdict handed it, then copies the fixture config (or fails with STUB_READ_RC).
install_read_stub() {
  tunnel_config_read() {
    printf 'read token=%s acct=%s tun=%s\n' "${CF_API_TOKEN:-}" "${TUNNEL_ACCOUNT_ID:-}" "${TUNNEL_ID:-}" >> "$READS"
    # The real helper's input refusal (121), so a loader that hands it nothing cannot read as clear.
    [[ -n "${CF_API_TOKEN:-}" && "${TUNNEL_ACCOUNT_ID:-}" =~ ^[0-9a-f]{32}$ && "${TUNNEL_ID:-}" =~ ^[0-9a-fA-F-]{36}$ ]] || return 121
    [[ "${STUB_READ_RC:-0}" -eq 0 ]] || return "$STUB_READ_RC"
    cp "$STUB_CFG" "${1:?}"
  }
}
install_read_stub
nreads() { grep -c '^read ' "$READS" 2>/dev/null || true; }

# ── Synthesized fixtures ─────────────────────────────────────────────────────────────────────────────────────────
# A fixture repo root: tunnel.tf holding the committed holder line(s), and a stand-in for the bridge generator's
# --print-web-targets (the verdict reads the holder's address from <root>/.github/actions/cf-tunnel-ssh-bridge/
# write-ssh-config.sh). The stand-in's addresses are synthetic (#12910: no live web-1 literal); row V-real drives the
# real generator against this repository.
mkrepo() { # <name> <tunnel.tf body> -> path of a fixture repo root
  local d="$WORK/repo-$1" g
  mkdir -p "$d/apps/web-platform/infra" "$d/.github/actions/cf-tunnel-ssh-bridge" || harness "mkdir $d"
  printf '%s\n' "$2" > "$d/apps/web-platform/infra/tunnel.tf"
  g="$d/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh"
  printf '%s\n' '[[ "${1:-}" == --print-web-targets ]] || exit 2' 'printf "web-1 10.0.1.12 2231\nweb-2 10.0.1.11 2232\n"' > "$g"
  printf '%s' "$d"
}
holder_tf() { printf 'locals {\n  jump_holder = "%s"\n}\n' "$1"; }
REPO_W1="$(mkrepo w1 "$(holder_tf web-1)")"
REPO_W2="$(mkrepo w2 "$(holder_tf web-2)")"
REPO_B="$(mkrepo b "$(holder_tf bastion)")"
REPO_BAD="$(mkrepo bad "$(holder_tf web-1; holder_tf bastion)")"
REPO_W9="$(mkrepo w9 "$(holder_tf web-9)")"
REPO_NONE="$WORK/repo-none"; mkdir -p "$REPO_NONE"
mkcfg() { # <name> <ssh-service...> -> a tunnel configurations body with one ssh. rule per service
  local f="$WORK/cfg-$1.json" s rules='[{"hostname":"deploy.example.test","service":"http://10.0.1.12:9000"}'
  shift
  for s in "$@"; do rules+=",{\"hostname\":\"ssh.example.test\",\"service\":\"$s\"}"; done
  rules+=',{"service":"http_status:404"}]'
  jq -n --argjson r "$rules" '{success: true, errors: [], result: {config: {ingress: $r}}}' > "$f" || harness "cfg $1"
  printf '%s' "$f"
}
CFG_W1="$(mkcfg w1 'ssh://10.0.1.12:22')"
CFG_W2="$(mkcfg w2 'ssh://10.0.1.11:22')"
CFG_B="$(mkcfg b 'ssh://10.0.1.70:22')"
CFG_W1B="$(mkcfg w1b 'ssh://10.0.1.12:22' 'ssh://10.0.1.70:22')"
CFG_NOSSH="$(mkcfg nossh)"
CFG_B71="$(mkcfg b71 'ssh://10.0.1.71:22')"
CFG_BPORT="$(mkcfg bport 'ssh://10.0.1.70:2222')"
CFG_NOPORT="$(mkcfg noport 'ssh://10.0.1.70')"
CFG_TCP="$(mkcfg tcp 'tcp://10.0.1.70:22')"
CFG_OTHER="$(mkcfg other 'ssh://10.0.1.99:22')"
CFG_W1X="$(mkcfg w1x 'ssh://10.0.1.12:22' 'ssh://10.0.1.99:22')"

mkplan() { # <name> <resource_changes json> -> a plan JSON
  local f="$WORK/plan-$1.json"
  jq -n --argjson rc "$2" '{format_version: "1.2", resource_changes: $rc}' > "$f" || harness "plan $1"
  printf '%s' "$f"
}
rc_entry() { printf '{"address":"%s","type":"tls_private_key","name":"%s","change":{"actions":%s}}' "$1" "$2" "$3"; }
OTHER='{"address":"hcloud_firewall.web","type":"hcloud_firewall","name":"web","change":{"actions":["update"]}}'
P_NOKEY="$(mkplan nokey "[$OTHER]")"
P_NOOP="$(mkplan noop "[$(rc_entry tls_private_key.ci_ssh ci_ssh '["no-op"]'),$OTHER]")"
P_REPL="$(mkplan repl "[$(rc_entry tls_private_key.ci_ssh ci_ssh '["delete","create"]')]")"
P_CBD="$(mkplan cbd "[$(rc_entry tls_private_key.ci_ssh ci_ssh '["create","delete"]')]")"
P_DEL="$(mkplan del "[$(rc_entry tls_private_key.ci_ssh ci_ssh '["delete"]')]")"
P_INST="$(mkplan inst "[$(rc_entry tls_private_key.ci_ssh ci_ssh '["no-op"]'),$(rc_entry 'tls_private_key.ci_ssh[\"second\"]' ci_ssh '["create"]')]")"
P_DEPOSED="$(mkplan deposed "[$(rc_entry tls_private_key.ci_ssh ci_ssh '["no-op"]'),$(jq -cn '{address: "tls_private_key.ci_ssh", type: "tls_private_key", name: "ci_ssh", deposed: "00000001", change: {actions: ["delete"]}}')]")"
P_PREFIX="$(mkplan prefix "[$(rc_entry tls_private_key.ci_ssh_other ci_ssh_other '["delete","create"]')]")"
P_READ="$(mkplan read "[$(rc_entry tls_private_key.ci_ssh ci_ssh '["read"]')]")"
P_EMPTY="$(mkplan empty '[]')"
P_BREPL="$(mkplan brepl "[$(rc_entry hcloud_server.bastion bastion '["delete","create"]')]")"
P_BBIRTH="$(mkplan bbirth "[$(rc_entry hcloud_server.bastion bastion '["create"]')]")"
P_BUPD="$(mkplan bupd "[$(rc_entry hcloud_server.bastion bastion '["update"]')]")"
# Fix round 2026-12-08: the bastion's network attachment and firewall attachment cut the jump too.
P_BNET="$(mkplan bnet "[$(rc_entry hcloud_server_network.bastion bastion '["delete","create"]')]")"
P_BFWA="$(mkplan bfwa "[$(rc_entry hcloud_firewall_attachment.bastion bastion '["delete"]')]")"
# Fix round 4: an hcloud_*.bastion address NOT in bastion-resources.txt, so only the type-prefix rule matches it (LM11).
P_BVOL="$(mkplan bvol "[$(rc_entry hcloud_volume.bastion bastion '["delete"]')]")"
printf '{"format_version":"1.2","resource_changes":null}\n' > "$WORK/plan-rcnull.json"; P_RCNULL="$WORK/plan-rcnull.json"
printf '{"format_version":"1.2","resource_changes":false}\n' > "$WORK/plan-rcfalse.json"; P_RCFALSE="$WORK/plan-rcfalse.json"
printf '{"resource_changes":[]}\n' > "$WORK/plan-bare.json"; P_BARE="$WORK/plan-bare.json"
printf '{"format_version":"1.0"}\n' > "$WORK/plan-state.json"; P_STATE="$WORK/plan-state.json"
printf '{"format_version":"1.2","resource_changes":[{"address":"tls_private_key.ci_ssh_v2","previous_address":"tls_private_key.ci_ssh","change":{"actions":["delete","create"]}}]}\n' > "$WORK/plan-kmoved.json"; P_KMOVED="$WORK/plan-kmoved.json"
printf '{"format_version":"1.2","resource_changes":[{"address":"tls_private_key.ci_ssh","change":{"actions":["forget"]}}]}\n' > "$WORK/plan-kforget.json"; P_KFORGET="$WORK/plan-kforget.json"
printf '{"format_version":"1.2","resource_changes":[{"address":"hcloud_server.jumphost","previous_address":"hcloud_server.bastion","change":{"actions":["delete","create"]}}]}\n' > "$WORK/plan-bmoved.json"; P_BMOVED="$WORK/plan-bmoved.json"
printf '{"format_version":"1.2","resource_changes":[{"address":"tls_private_key.bastion_host_ssh","change":{"actions":["delete","create"]}}]}\n' > "$WORK/plan-bhk.json"; P_BHK="$WORK/plan-bhk.json"
printf '{"resource_changes":null}\n' > "$WORK/plan-barenull.json"; P_BARENULL="$WORK/plan-barenull.json"
printf '{"format_version":"1.2","planned_values":{"root_module":{}},"applyable":false}\n' > "$WORK/plan-norc.json"; P_NORC="$WORK/plan-norc.json"
printf '{}\n' > "$WORK/plan-obj.json"; P_OBJ="$WORK/plan-obj.json"
printf '{"format_version":"1.2","resource_changes":{"a":1}}\n' > "$WORK/plan-rcobj.json"; P_RCOBJ="$WORK/plan-rcobj.json"
printf 'not json' > "$WORK/plan-garbage.json"; P_GARBAGE="$WORK/plan-garbage.json"
# The key set (fix round 4): the Doppler copy changes on any action but no-op/read; the authorized_keys append when replaced.
ks_entry() { printf '{"address":"%s","change":{"actions":%s}}' "$1" "$2"; }
P_KSUPD="$(mkplan ksupd "[$(ks_entry doppler_secret.deploy_ssh_private_key '["update"]')]")"
P_KSNOOP="$(mkplan ksnoop "[$(ks_entry doppler_secret.deploy_ssh_private_key '["no-op"]'),$(ks_entry terraform_data.root_authorized_keys '["no-op"]')]")"
P_KAREPL="$(mkplan karepl "[$(ks_entry terraform_data.root_authorized_keys '["delete","create"]')]")"
# Fix round 5 (test-design round 4): the secret replaced, the secret only read, and a moved{} rename of each new member.
P_KSREPL="$(mkplan ksrepl "[$(ks_entry doppler_secret.deploy_ssh_private_key '["delete","create"]')]")"
P_KSREAD="$(mkplan ksread "[$(ks_entry doppler_secret.deploy_ssh_private_key '["read"]')]")"
printf '{"format_version":"1.2","resource_changes":[{"address":"terraform_data.authorized_keys_moved","previous_address":"terraform_data.root_authorized_keys","change":{"actions":["delete","create"]}}]}\n' > "$WORK/plan-kamoved.json"; P_KAMOVED="$WORK/plan-kamoved.json"
printf '{"format_version":"1.2","resource_changes":[{"address":"doppler_secret.deploy_key_moved","previous_address":"doppler_secret.deploy_ssh_private_key","change":{"actions":["update"]}}]}\n' > "$WORK/plan-ksmoved.json"; P_KSMOVED="$WORK/plan-ksmoved.json"
J_NOOP="$P_NOOP"; J_REPL="$P_REPL"
# Every gate row grades a SAVED plan (fix round 4): a synthesized stand-in whose first line names the fixture JSON the
# terraform stub's show prints. The JSON paths stay in J_* for the rows that hand the gate a .json.
saved() { local f; f="$WORK/saved-$(basename "$1" .json)"; printf 'SYNTHPLAN %s\n' "$1" > "$f"; printf '%s' "$f"; }
for v in P_NOKEY P_NOOP P_REPL P_CBD P_DEL P_INST P_DEPOSED P_PREFIX P_READ P_EMPTY P_BREPL P_BBIRTH P_BUPD P_BNET P_BFWA \
         P_BVOL P_RCNULL P_RCFALSE P_BARE P_STATE P_KMOVED P_KFORGET P_BMOVED P_BHK P_BARENULL P_NORC P_OBJ P_RCOBJ P_GARBAGE \
         P_KSUPD P_KSNOOP P_KAREPL P_KSREPL P_KSREAD P_KAMOVED P_KSMOVED; do
  printf -v "$v" '%s' "$(saved "${!v}")"
done
P_MISSING="$WORK/saved-missing"

# ── Row helpers (each owns a verdict; CONTROLS below drive each with a must-fail input) ──────────────────────────
RED_ROWS=()
# vrow <label> <repo> <cfg> <read-rc> <want-verdict> <want-reads>
vrow() {
  local label="$1" repo="$2" out n
  cases=$((cases + 1))
  : > "$READS"
  out="$(STUB_CFG="$3" STUB_READ_RC="$4" jump_holder_verdict "$repo" 2>/dev/null)"
  n="$(nreads)"
  if [[ "$out" == "$5" && "$n" == "$6" ]]; then pass "$label"; else fail "$label (want verdict '$5' with $6 read(s), got '$out' with $n)"; fi
}
# grow <label> <fn> <PASS|RED> <substring> <reads> <args...>: a gate function's rc, an ABORT line naming <substring>, the read count
grow() {
  local label="$1" fn="$2" want="$3" msg="$4" wr="$5" out rc n ok=1
  shift 5
  cases=$((cases + 1))
  : > "$READS"
  [[ "$want" == RED ]] && RED_ROWS+=("$label|$fn|$msg|$wr|${STUB_CFG}|${STUB_READ_RC}|$*")
  out="$("$fn" "$@" 2>&1)"; rc=$?
  n="$(nreads)"
  if [[ "$want" == PASS ]]; then
    [[ "$rc" -eq 0 && "$out" == *PASS* && "$out" != *ABORT* ]] || ok=0
  else
    [[ "$rc" -eq 1 && "$out" == *"ABORT"* && "$out" == *"$msg"* ]] || ok=0
  fi
  [[ "$wr" == any || "$n" == "$wr" ]] || ok=0
  if [[ "$ok" == 1 ]]; then pass "$label"; else fail "$label (want $want${msg:+ naming '$msg'} with $wr read(s); rc=$rc reads=$n)" "$out"; fi
}
# The read stub's inputs ride globals for grow (they are not arguments of the gates).
with() { STUB_CFG="$1"; STUB_READ_RC="$2"; }

echo "Guard 4: jump_holder_verdict"
vrow "V-clear: committed web-1, live ssh://10.0.1.12:22 (a non-bastion holder address; fixtures use web-3 per the #12910 convention) is clear after ONE read" "$REPO_W1" "$CFG_W1" 0 clear 1
vrow "V-pass (must-PASS): committed web-2, live ssh://10.0.1.11:22 is clear" "$REPO_W2" "$CFG_W2" 0 clear 1
vrow "G4-1: committed web-1, live ssh://10.0.1.70:22 is bastion-live" "$REPO_W1" "$CFG_B" 0 bastion-live 1
vrow "G4-1b: a second ssh. rule naming the bastion after a compliant first is bastion-live" "$REPO_W1" "$CFG_W1B" 0 bastion-live 1
vrow "G4-2: the tunnel read exits non-zero (curl 7) is live-unreadable" "$REPO_W1" "$CFG_W1" 7 live-unreadable 1
vrow "G4-2b: the API answered success != true (120) is live-unreadable" "$REPO_W1" "$CFG_W1" 120 live-unreadable 1
vrow "G4-2c: the read refused its input (121) is live-unreadable" "$REPO_W1" "$CFG_W1" 121 live-unreadable 1
vrow "G4-2d: a config with NO ssh. rule is live-unreadable (an absent route attests nothing)" "$REPO_W1" "$CFG_NOSSH" 0 live-unreadable 1
vrow "G4-3: committed bastion is bastion-committed and the read is never attempted" "$REPO_B" "$CFG_W1" 0 bastion-committed 0
vrow "G4-3b: two jump_holder lines (the committed value unreadable) is committed-unreadable, no read" "$REPO_BAD" "$CFG_W1" 0 committed-unreadable 0
vrow "G4-3c: no tunnel.tf is committed-unreadable, no read" "$REPO_NONE" "$CFG_W1" 0 committed-unreadable 0
vrow "G4-3d: a committed holder that is no generator web target (web-9) is committed-unreadable, no read" "$REPO_W9" "$CFG_W1" 0 committed-unreadable 0
# Fail closed on every service that is not exactly the committed holder's (review 2026-12-08: data-integrity, security).
vrow "V-exact: ssh://10.0.1.71:22 (neither the holder nor the bastion) is live-unexpected, never clear" "$REPO_W1" "$CFG_B71" 0 live-unexpected 1
vrow "V-exact: ssh://10.0.1.70:2222 is live-unexpected, never clear" "$REPO_W1" "$CFG_BPORT" 0 live-unexpected 1
vrow "V-spelling: ssh://10.0.1.70 (no port) is live-unexpected, never clear" "$REPO_W1" "$CFG_NOPORT" 0 live-unexpected 1
vrow "V-spelling: tcp://10.0.1.70:22 is live-unexpected, never clear" "$REPO_W1" "$CFG_TCP" 0 live-unexpected 1
vrow "V-other: an unknown address ssh://10.0.1.99:22 is live-unexpected" "$REPO_W1" "$CFG_OTHER" 0 live-unexpected 1
vrow "V-second: a second ssh. rule with an unknown address after the holder's is live-unexpected" "$REPO_W1" "$CFG_W1X" 0 live-unexpected 1
cases=$((cases + 1))
: > "$READS"
err="$(STUB_CFG="$CFG_W1" STUB_READ_RC=7 jump_holder_verdict "$REPO_W1" 2>&1 >/dev/null)"
if [[ "$err" == "jump_holder_verdict: live-unreadable cause=tunnel_config_read_rc=7" ]]; then pass "V-cause: a failed read names its measured cause on stderr (the helper's code)"; else fail "V-cause: want the cause line for rc 7 (got '$err')"; fi
cases=$((cases + 1))
err="$(STUB_CFG="$CFG_W1" STUB_READ_RC=0 jump_holder_verdict "$REPO_W1" 2>&1 >/dev/null)"
if [[ -z "$err" ]]; then pass "V-cause-clear: clear prints no cause line"; else fail "V-cause-clear: clear must print nothing on stderr (got '$err')"; fi
cases=$((cases + 1))
err="$(jump_holder_verdict "$REPO_B" 2>&1 >/dev/null)"
if [[ "$err" == "jump_holder_verdict: bastion-committed cause=committed_holder=bastion" ]]; then pass "V-cause-bcommitted (fix round 2): bastion-committed prints its cause line too"; else fail "V-cause-bcommitted: want the cause line (got '$err')"; fi
cases=$((cases + 1))
err="$(TMPDIR=/nonexistent-jhg jump_holder_verdict "$REPO_B" 2>&1 >/dev/null)"
if [[ "$err" == "jump_holder_verdict: bastion-committed cause=committed_holder=bastion" ]]; then pass "V-tmpdir (verification pass): an unwritable TMPDIR does not turn a readable holder into committed-unreadable"; else fail "V-tmpdir: want the bastion-committed cause with TMPDIR unwritable (got '$err')"; fi
cases=$((cases + 1))
out="$(bash -c 'set -euo pipefail; source "$1"; jump_holder_verdict "$2" 2>/dev/null; echo "after=$?"' _ "$ROOT/tests/scripts/lib/jump-holder-gate.sh" "$REPO_BAD" 2>/dev/null)"
if [[ "$out" == $'committed-unreadable\nafter=0' ]]; then pass "V-errexit (verification pass): a refused holder under set -euo pipefail prints its verdict and returns"; else fail "V-errexit: under set -euo pipefail want 'committed-unreadable' then after=0 (got '${out//$'\n'/|}')"; fi
cases=$((cases + 1))
err="$(jump_holder_verdict "$REPO_BAD" 2>&1 >/dev/null)"
if [[ "$err" == "jump_holder_verdict: committed-unreadable cause=holder_line_refused(holder_lines=2)" ]]; then pass "V-cause-reader (fix round 2; exact in fix round 4): committed-unreadable carries the reader's own reason"; else fail "V-cause-reader: want cause=holder_line_refused(holder_lines=2) (got '$err')"; fi
cases=$((cases + 1))
err="$( jump_holder_committed() { printf 'jump_holder_committed: refused (%s)\n' 'a b/c;$(x)|0123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890' >&2; return 1; }
        jump_holder_verdict "$REPO_W1" 2>&1 >/dev/null )"
if [[ "$err" == "jump_holder_verdict: committed-unreadable cause=holder_line_refused(a_b_c___x__012345678901234567890123456789012345678901234567890123456789012345678)" ]]; then
  pass "V-cause-sanitize (fix round 4): a reader reason is cut to 80 characters of [A-Za-z0-9=._-], every other character _"
else
  fail "V-cause-sanitize: want the sanitized, cut reason (got '$err')"
fi
# The wire: THIS repository's committed holder and the REAL generator's address for it (no address literal here).
# (#12867 J-b2) Works for both admissible committed holders: when bastion is committed, verdict is bastion-committed
# with zero live reads; when a web host is committed, verdict is clear with one live read against that host's IP.
cases=$((cases + 1))
real_holder="$(source "$ROOT/scripts/lib/jump-holder.sh"; jump_holder_committed "$ROOT" 2>/dev/null)"
if [[ "$real_holder" == bastion ]]; then
  CFG_REAL="$CFG_B"
  : > "$READS"
  out="$(STUB_CFG="$CFG_REAL" STUB_READ_RC=0 jump_holder_verdict "$ROOT" 2>/dev/null)"
  if [[ "$out" == bastion-committed && "$(nreads)" == 0 ]]; then pass "V-real: this repo's committed holder (bastion) is bastion-committed with zero live reads"; else fail "V-real: want bastion-committed with 0 reads for bastion (got '$out', reads=$(nreads))"; fi
else
  real_ip="$(bash "$ROOT/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh" --print-web-targets | awk -v h="$real_holder" '$1 == h { print $2 }')"
  CFG_REAL="$(mkcfg real "ssh://${real_ip}:22")"
  : > "$READS"
  out="$(STUB_CFG="$CFG_REAL" STUB_READ_RC=0 jump_holder_verdict "$ROOT" 2>/dev/null)"
  if [[ -n "$real_ip" && "$out" == clear && "$(nreads)" == 1 ]]; then pass "V-real: this repo's holder (${real_holder}) at the real generator's address (${real_ip}) is clear"; else fail "V-real: want clear for ${real_holder} at '${real_ip}' (got '$out')"; fi
fi
cases=$((cases + 1))
out="$(set -x; jump_holder_verdict "$REPO_W1" 2>/dev/null)"
if [[ "$out" == live-unreadable ]]; then pass "V-xtrace: under xtrace the verdict reads no credential and is live-unreadable"; else fail "V-xtrace: under xtrace the verdict must be live-unreadable (got '$out')"; fi

echo "Guard 4: the credential loader (the verifier's reads) and no leak"
cases=$((cases + 1))
: > "$READS"; : > "$EXT_LOG"
out="$(unset CF_API_TOKEN TUNNEL_ACCOUNT_ID TUNNEL_ID; STUB_LOADER=on STUB_CFG="$CFG_W1" STUB_READ_RC=0 jump_holder_verdict "$REPO_W1" 2>/dev/null)"
if [[ "$out" == clear ]] && grep -qxF 'read token=SYNTH-LOADED-TOKEN acct=0123456789abcdef0123456789abcdef tun=11111111-2222-3333-4444-555555555555' "$READS" \
   && grep -qxF 'doppler secrets get CF_API_TOKEN -p soleur -c prd_terraform --plain --raw' "$EXT_LOG" \
   && grep -qxF "terraform -chdir=${REPO_W1}/apps/web-platform/infra output -raw cf_tunnel_id" "$EXT_LOG" \
   && grep -qxF "terraform -chdir=${REPO_W1}/apps/web-platform/infra output -raw cf_tunnel_account_id" "$EXT_LOG"; then
  pass "L1: with no credential in the environment the verdict reads CF_API_TOKEN from doppler prd_terraform and the tunnel ids from terraform output, and hands them to the read"
else
  fail "L1: the loader reads (doppler prd_terraform CF_API_TOKEN, terraform output cf_tunnel_id/cf_tunnel_account_id)" "out=$out reads=$(cat "$READS") ext=$(cat "$EXT_LOG")"
fi
cases=$((cases + 1))
: > "$READS"; : > "$EXT_LOG"
out="$(unset CF_API_TOKEN TUNNEL_ACCOUNT_ID TUNNEL_ID; export STUB_LOADER=on; STUB_CFG="$CFG_W1" STUB_READ_RC=0; jump_holder_verdict "$REPO_W1" >/dev/null 2>&1; printf '%s|%s|%s' "${CF_API_TOKEN-unset}" "${TUNNEL_ID-unset}" "${TUNNEL_ACCOUNT_ID-unset}")"
if [[ "$out" == "unset|unset|unset" ]]; then pass "L2: the loaded credential does not leak into the caller's shell"; else fail "L2: the loaded credential leaked into the caller ($out)"; fi
cases=$((cases + 1))
: > "$READS"; : > "$EXT_LOG"
out="$(unset CF_API_TOKEN TUNNEL_ACCOUNT_ID TUNNEL_ID; STUB_CFG="$CFG_W1" STUB_READ_RC=0 jump_holder_verdict "$REPO_W1" 2>/dev/null)"
if [[ "$out" == live-unreadable ]]; then pass "L3: a loader whose doppler and terraform reads fail is live-unreadable, never clear"; else fail "L3: failed credential reads must be live-unreadable (got '$out')"; fi
cases=$((cases + 1))
: > "$READS"; : > "$EXT_LOG"
out="$(STUB_LOADER=on STUB_CFG="$CFG_W1" STUB_READ_RC=0 jump_holder_verdict "$REPO_W1" 2>/dev/null)"
if [[ "$out" == clear && ! -s "$EXT_LOG" ]] && grep -qxF 'read token=SYNTH-ENV-TOKEN acct=fedcba9876543210fedcba9876543210 tun=aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee' "$READS"; then
  pass "L4: a credential already in the environment is used as is (no doppler, no terraform)"
else
  fail "L4: env credential used without loader calls" "reads=$(cat "$READS") ext=$(cat "$EXT_LOG")"
fi
cases=$((cases + 1))
: > "$EXT_LOG"
# shellcheck source=tests/scripts/lib/bastion-host-replace-gate.sh
out="$(source "$RGATE"; STUB_LOADER=off jump_holder_verdict "$REPO_W2" 2>/dev/null)"
if [[ "$out" == live-unreadable ]] && grep -q '^curl .*api.cloudflare.com/client/v4/accounts/fedcba9876543210fedcba9876543210/cfd_tunnel/aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee/configurations' "$EXT_LOG"; then
  pass "H-stub: without the read stub the must-PASS case is live-unreadable (the real read met the failing curl stub: the PASS rows depend on the read stub, and nothing reached a network)"
else
  fail "H-stub: without the stub the must-PASS case must be live-unreadable through the curl stub (got '$out')" "$(cat "$EXT_LOG")"
fi

echo "Guard 4: bastion_replace_jump_refusal (DR-1)"
PIN=61234567
with "$CFG_W2" 0
grow "R-pass (must-PASS): pin, committed web-2, live ssh://10.0.1.11:22 passes after one read" bastion_replace_jump_refusal PASS "" 1 "$PIN" "$REPO_W2"
with "$CFG_B" 0
grow "G4-1: pin, committed web-1, live bastion refuses naming bastion-live" bastion_replace_jump_refusal RED "bastion-live" 1 "$PIN" "$REPO_W1"
grow "R-none: pin none (recovery) passes with NO read even while the live ingress names the bastion" bastion_replace_jump_refusal PASS "" 0 none "$REPO_W1"
grow "R-none-b: pin none passes with no read even while the committed holder is bastion" bastion_replace_jump_refusal PASS "" 0 none "$REPO_B"
with "$CFG_W1" 7
grow "G4-2: pin, the tunnel read fails, refuses naming live-unreadable" bastion_replace_jump_refusal RED "live-unreadable" 1 "$PIN" "$REPO_W1"
with "$CFG_W1" 0
grow "G4-3: pin, committed bastion refuses without a read" bastion_replace_jump_refusal RED "bastion-committed" 0 "$PIN" "$REPO_B"
grow "G4-3b: pin, committed value unreadable refuses without a read" bastion_replace_jump_refusal RED "committed-unreadable" 0 "$PIN" "$REPO_BAD"
grow "R-tail: every refusal ends NOTHING HAS BEEN DESTROYED" bastion_replace_jump_refusal RED "NOTHING HAS BEEN DESTROYED" 0 "$PIN" "$REPO_B"
grow "R-pin: a malformed pin refuses without a read" bastion_replace_jump_refusal RED "pin argument malformed" 0 "12a" "$REPO_W1"
grow "R-pin-empty: an empty pin refuses without a read" bastion_replace_jump_refusal RED "pin argument malformed" 0 "" "$REPO_W1"
cases=$((cases + 1))
out="$(jump_holder_verdict() { :; }; bastion_replace_jump_refusal "$PIN" "$REPO_W1" 2>&1)"; rc=$?
if [[ "$rc" -eq 1 && "$out" == *ABORT*"<empty verdict>"* ]]; then pass "G4-6: the verdict function prints nothing: the empty verdict refuses"; else fail "G4-6: an empty verdict must refuse (rc=$rc)" "$out"; fi
cases=$((cases + 1))
out="$(jump_holder_verdict() { echo cleared; }; bastion_replace_jump_refusal "$PIN" "$REPO_W1" 2>&1)"; rc=$?
if [[ "$rc" -eq 1 && "$out" == *ABORT* ]]; then pass "G4-6b: an unknown verdict word (cleared) refuses: only the exact word clear passes"; else fail "G4-6b: an unknown verdict must refuse (rc=$rc)" "$out"; fi
cases=$((cases + 1))
: > "$READS"
out="$(cd "$WORK" && STUB_CFG="$CFG_REAL" STUB_READ_RC=0 bastion_replace_jump_refusal "$PIN" 2>&1)"; rc=$?
if [[ "$real_holder" == bastion ]]; then
  if [[ "$rc" -eq 1 && "$out" == *ABORT*bastion-committed* && "$(nreads)" == 0 ]]; then pass "R-root: with no repo-root argument the refusal reads THIS repo's committed holder (bastion -> ABORT bastion-committed, 0 reads)"; else fail "R-root: the default repo root is the library's repo (rc=$rc, reads=$(nreads))" "$out"; fi
else
  if [[ "$rc" -eq 0 && "$out" == *PASS* ]]; then pass "R-root: with no repo-root argument the refusal reads THIS repo's committed holder (from the library's own location, not the cwd)"; else fail "R-root: the default repo root is the library's repo (rc=$rc)" "$out"; fi
fi

echo "Guard 5: ci_key_rotation_gate (C2)"
with "$CFG_B" 0
grow "G5-4: a plan that leaves the key no-op passes with NO read (live bastion, never consulted)" ci_key_rotation_gate PASS "" 0 "$P_NOOP" "$REPO_B"
grow "C-nokey: a plan without the key at all passes with no read" ci_key_rotation_gate PASS "" 0 "$P_NOKEY" "$REPO_B"
grow "C-empty: an empty resource_changes passes with no read" ci_key_rotation_gate PASS "" 0 "$P_EMPTY" "$REPO_B"
grow "C-prefix: tls_private_key.ci_ssh_other replaced is not the key (no read)" ci_key_rotation_gate PASS "" 0 "$P_PREFIX" "$REPO_B"
grow "C-read: a data read action on the key is not a delete or create (no read)" ci_key_rotation_gate PASS "" 0 "$P_READ" "$REPO_B"
grow "C-bbirth (#21): a bastion create alone (birth, recovery) deletes nothing and passes with no read" ci_key_rotation_gate PASS "" 0 "$P_BBIRTH" "$REPO_B"
grow "C-bupd (#21): an in-place bastion update deletes nothing and passes with no read" ci_key_rotation_gate PASS "" 0 "$P_BUPD" "$REPO_B"
with "$CFG_W1" 0
grow "G5-1: the key replaced while the committed holder is bastion refuses" ci_key_rotation_gate RED "bastion-committed" 0 "$P_REPL" "$REPO_B"
grow "C-brepl (#21): a plan replacing hcloud_server.bastion while the committed holder is bastion refuses, naming the server" ci_key_rotation_gate RED "deletes hcloud_server.bastion" 0 "$P_BREPL" "$REPO_B"
grow "C-bnet (fix round): replacing the bastion's network attachment while the committed holder is bastion refuses, naming it" ci_key_rotation_gate RED "deletes hcloud_server_network.bastion" 0 "$P_BNET" "$REPO_B"
grow "C-bfwa (fix round): deleting the bastion's firewall attachment while the committed holder is bastion refuses, naming it" ci_key_rotation_gate RED "deletes hcloud_firewall_attachment.bastion" 0 "$P_BFWA" "$REPO_B"
grow "C-bvol (fix round 4): a new hcloud_*.bastion resource outside the table (hcloud_volume.bastion) deleted refuses, naming it" ci_key_rotation_gate RED "deletes hcloud_volume.bastion" 0 "$P_BVOL" "$REPO_B"
with "$CFG_W1" 7
grow "G5-2: the key replaced and the read fails refuses" ci_key_rotation_gate RED "live-unreadable" 1 "$P_REPL" "$REPO_W1"
with "$CFG_B" 0
grow "G5-3: a no-op on the key then a create on a second instance address refuses (every instance)" ci_key_rotation_gate RED "bastion-live" 1 "$P_INST" "$REPO_W1"
grow "C-deposed: a deposed instance's delete refuses" ci_key_rotation_gate RED "bastion-live" 1 "$P_DEPOSED" "$REPO_W1"
grow "C-cbd: create-before-destroy on the key refuses" ci_key_rotation_gate RED "bastion-live" 1 "$P_CBD" "$REPO_W1"
grow "C-del: a bare delete of the key refuses" ci_key_rotation_gate RED "bastion-live" 1 "$P_DEL" "$REPO_W1"
with "$CFG_W1" 0
grow "C-pass (must-PASS): the key replaced while the verdict is clear passes after one read" ci_key_rotation_gate PASS "" 1 "$P_REPL" "$REPO_W1"
grow "C-bpass (#21, must-PASS): the bastion replaced while the verdict is clear passes after one read" ci_key_rotation_gate PASS "" 1 "$P_BREPL" "$REPO_W1"
grow "C-unread: an unreadable plan refuses with no read" ci_key_rotation_gate RED "unreadable-plan" 0 "$P_GARBAGE" "$REPO_W1"
grow "C-missing: a missing plan refuses with no read" ci_key_rotation_gate RED "unreadable-plan: the saved plan" 0 "$P_MISSING" "$REPO_W1"
grow "C-norc: a real zero-change plan (terraform show -json omits resource_changes) passes with no read" ci_key_rotation_gate PASS "" 0 "$P_NORC" "$REPO_W1"
grow "C-notplan: a JSON object with no format_version is not a plan and refuses" ci_key_rotation_gate RED "unreadable-plan" 0 "$P_OBJ" "$REPO_W1"
grow "C-rcobj: a resource_changes that is not a list refuses" ci_key_rotation_gate RED "unreadable-plan" 0 "$P_RCOBJ" "$REPO_W1"
grow "C-rcnull (fix round): a present null resource_changes is not an absent one and refuses" ci_key_rotation_gate RED "unreadable-plan" 0 "$P_RCNULL" "$REPO_W1"
grow "C-rcfalse (fix round): a present false resource_changes refuses" ci_key_rotation_gate RED "unreadable-plan" 0 "$P_RCFALSE" "$REPO_W1"
grow "C-bare (fix round 2): a list with no format_version is not a plan and refuses" ci_key_rotation_gate RED "unreadable-plan" 0 "$P_BARE" "$REPO_W1"
grow "C-state (fix round 2): show -json of STATE (format_version only, no planned_values) refuses" ci_key_rotation_gate RED "unreadable-plan" 0 "$P_STATE" "$REPO_W1"
with "$CFG_B" 0
grow "C-kmoved (fix round 2): a moved{} rename of the key plus a replace reads live" ci_key_rotation_gate RED "bastion-live" 1 "$P_KMOVED" "$REPO_W1"
grow "C-kforget (fix round 2): a forget of the key counts as a delete" ci_key_rotation_gate RED "bastion-live" 1 "$P_KFORGET" "$REPO_W1"
grow "C-bmoved (fix round 2): a renamed bastion server (previous_address) replaced reads live" ci_key_rotation_gate RED "bastion-live" 1 "$P_BMOVED" "$REPO_W1"
grow "C-bhk (fix round 2): a bastion-resources.txt address not named bastion (the host key) replaced reads live" ci_key_rotation_gate RED "bastion-live" 1 "$P_BHK" "$REPO_W1"
with "$CFG_W1" 0
cases=$((cases + 1))
out="$(ci_key_rotation_gate "$P_BARE" "$REPO_W1" 2>&1)"
if [[ "$out" =~ ^::error::ci_key_rotation_gate:\ ABORT ]]; then pass "C-annot (fix round 2): an ABORT is a ::error:: annotation at line start"; else fail "C-annot: want ^::error::ci_key_rotation_gate: ABORT (got '${out:0:120}')"; fi
grow "C-barenull (fix round): a null resource_changes without format_version refuses" ci_key_rotation_gate RED "unreadable-plan" 0 "$P_BARENULL" "$REPO_W1"
grow "C-tail: a refusal ends This apply has not run." ci_key_rotation_gate RED "This apply has not run." 0 "$P_REPL" "$REPO_B"
with "$CFG_W1" 7
grow "C-remedy: a live-unreadable refusal names the failing read, not the drain" ci_key_rotation_gate RED "do not drain on this verdict alone" 1 "$P_REPL" "$REPO_W1"
with "$CFG_W1" 0
cases=$((cases + 1))
out="$(jump_holder_verdict() { :; }; ci_key_rotation_gate "$P_REPL" "$REPO_W1" 2>&1)"; rc=$?
if [[ "$rc" -eq 1 && "$out" == *ABORT*"<empty verdict>"* ]]; then pass "C-empty-verdict: an empty verdict refuses"; else fail "C-empty-verdict: an empty verdict must refuse (rc=$rc)" "$out"; fi

echo "Guard 5: the key set, the run-time show and the binding (fix round 4)"
with "$CFG_B" 0
grow "K-secret: a doppler_secret.deploy_ssh_private_key update (the stored key changed) reads live and refuses" ci_key_rotation_gate RED "changes doppler_secret.deploy_ssh_private_key (" 1 "$P_KSUPD" "$REPO_W1"
grow "K-authkeys: terraform_data.root_authorized_keys replaced (it is replaced exactly when the key is) reads live and refuses" ci_key_rotation_gate RED "changes terraform_data.root_authorized_keys (" 1 "$P_KAREPL" "$REPO_W1"
grow "K-noop (must-PASS): a no-op doppler_secret and authorized_keys pass with no read" ci_key_rotation_gate PASS "" 0 "$P_KSNOOP" "$REPO_W1"
grow "K-secret-repl (fix round 5): doppler_secret.deploy_ssh_private_key replaced reads live and refuses" ci_key_rotation_gate RED "changes doppler_secret.deploy_ssh_private_key (" 1 "$P_KSREPL" "$REPO_W1"
grow "K-secret-read (fix round 5, must-PASS): doppler_secret.deploy_ssh_private_key only read passes with no read" ci_key_rotation_gate PASS "" 0 "$P_KSREAD" "$REPO_W1"
grow "K-authkeys-moved (fix round 5): terraform_data.root_authorized_keys renamed (previous_address) and replaced reads live" ci_key_rotation_gate RED "changes terraform_data.authorized_keys_moved (" 1 "$P_KAMOVED" "$REPO_W1"
grow "K-secret-moved (fix round 5): doppler_secret.deploy_ssh_private_key renamed (previous_address) and updated reads live" ci_key_rotation_gate RED "changes doppler_secret.deploy_key_moved (" 1 "$P_KSMOVED" "$REPO_W1"
with "$CFG_W1" 0
grow "B-json: a .json argument is refused before any show (the gate grades only a saved plan)" ci_key_rotation_gate RED "json-argument: pass the saved plan" 0 "$J_NOOP" "$REPO_W1"
grow "B-dash: a plan path starting with - is refused" ci_key_rotation_gate RED "bad-argument" 0 "-json" "$REPO_W1"
export STUB_SHOW_RC=3
grow "B-showfail: a failing terraform show -json refuses as unreadable" ci_key_rotation_gate RED "unreadable-plan: terraform show -json" 0 "$P_NOOP" "$REPO_W1"
unset STUB_SHOW_RC
cp "$P_NOOP" "$WORK/saved-mut"
export STUB_SHOW_MUTATE=1
grow "B-changed: a saved plan rewritten while terraform show reads it refuses" ci_key_rotation_gate RED "changed-during-show" 0 "$WORK/saved-mut" "$REPO_W1"
unset STUB_SHOW_MUTATE
cases=$((cases + 1))
B1="$WORK/saved-bind"; cp "$P_NOOP" "$B1"
out="$(ci_key_rotation_gate "$B1" "$REPO_W1" 2>&1)"; rc=$?
rec="$RUNNER_TEMP/jump-gate-bind/$(printf '%s' "$(cd "$(dirname "$B1")" && pwd -P)/$(basename "$B1")" | sha256sum | cut -d' ' -f1)"
if [[ "$rc" -eq 0 && -f "$rec" && "$(cat "$rec")" == "$(sha256sum < "$B1" | cut -d' ' -f1)" && "$(stat -c %a "${rec%/*}")" == 700 ]]; then
  pass "B-record: a PASS records the plan's sha256 at jump-gate-bind/<sha256 of its absolute path>, in a mode-700 directory"
else
  fail "B-record: want the plan's sha256 in $rec (rc=$rc)" "$out"
fi
grow "B-bound (must-PASS): the bound passes the very file the gate graded" ci_key_rotation_bound PASS "" 0 "$B1"
cp "$P_REPL" "$B1"
grow "B-cpswap: a cp onto the plan after its gate leaves the bound changed" ci_key_rotation_bound RED "ABORT — changed:" 0 "$B1"
B2="$WORK/saved-redir"; cp "$P_NOOP" "$B2"; ci_key_rotation_gate "$B2" "$REPO_W1" >/dev/null 2>&1
printf 'SYNTHPLAN %s\n' "$J_REPL" > "$B2"
grow "B-redir: a redirect onto the plan after its gate leaves the bound changed" ci_key_rotation_bound RED "ABORT — changed:" 0 "$B2"
cp "$P_NOOP" "$WORK/saved-never"
grow "B-unbound: a plan no gate passed on this path is unbound" ci_key_rotation_bound RED "ABORT — unbound:" 0 "$WORK/saved-never"
B3="$WORK/saved-refused"; cp "$P_NOOP" "$B3"; ci_key_rotation_gate "$B3" "$REPO_W1" >/dev/null 2>&1
cp "$P_REPL" "$B3"; ci_key_rotation_gate "$B3" "$REPO_B" >/dev/null 2>&1
cp "$P_NOOP" "$B3"
grow "B-refusal-clears: a refusing gate removes the record of an earlier pass on the same path" ci_key_rotation_bound RED "ABORT — unbound:" 0 "$B3"
mkdir -p "$WORK/rt-bad"; : > "$WORK/rt-bad/jump-gate-bind"
export RUNNER_TEMP="$WORK/rt-bad"
grow "B-unrecorded: a record that cannot be written refuses the PASS" ci_key_rotation_gate RED "unrecorded" 0 "$P_NOOP" "$REPO_W1"
export RUNNER_TEMP="$WORK/rt"
cases=$((cases + 1))
: > "$EXT_LOG"
# The plan is passed RELATIVE to the caller's directory and -chdir names another one: terraform reads its arguments after
# changing directory (the stub does the same), so only the absolute path reaches the plan.
mkdir -p "$WORK/chd"
out="$(cd "$(dirname "$P_NOOP")" && JUMP_GATE_CHDIR="$WORK/chd" ci_key_rotation_gate "$(basename "$P_NOOP")" "$REPO_W1" 2>&1)"; rc=$?
if [[ "$rc" -eq 0 ]] && grep -qxF "terraform -chdir=$WORK/chd show -json $(cd "$(dirname "$P_NOOP")" && pwd -P)/$(basename "$P_NOOP")" "$EXT_LOG"; then
  pass "B-chdir: with JUMP_GATE_CHDIR the gate runs terraform -chdir=<dir> show -json <absolute plan path> (a relative plan argument still reads)"
else
  fail "B-chdir: want terraform -chdir=$WORK/chd show -json <absolute path> (rc=$rc)" "$out $(cat "$EXT_LOG")"
fi

echo "Anchor: the bastion address against bastion.tf"
cases=$((cases + 1))
tf_ip="$(sed -nE 's/^[[:space:]]*bastion_private_ip[[:space:]]*=[[:space:]]*"([0-9.]+)"[[:space:]]*$/\1/p' "$ROOT/apps/web-platform/infra/bastion.tf")"
if [[ "$(grep -c . <<<"$tf_ip")" -eq 1 && -n "$tf_ip" && "${JUMP_GATE_BASTION_SSH_SERVICE:-}" == "ssh://${tf_ip}:22" ]]; then
  pass "A1: JUMP_GATE_BASTION_SSH_SERVICE (${JUMP_GATE_BASTION_SSH_SERVICE}) is ssh://<bastion.tf local.bastion_private_ip>:22"
else
  fail "A1: the gate's bastion address must be ssh://<bastion.tf local.bastion_private_ip>:22 (bastion.tf: '${tf_ip}', gate: '${JUMP_GATE_BASTION_SSH_SERVICE:-<unset>}')"
fi
cases=$((cases + 1))
if [[ "$(grep -cE '^[[:space:]]*bastion_private_ip[[:space:]]*=' "$ROOT/apps/web-platform/infra/bastion.tf")" -eq 1 && "$(grep -cF '10.0.1.70' "$JLIB" 2>/dev/null)" -eq 1 ]]; then
  pass "A2: bastion.tf defines local.bastion_private_ip once and the gate spells 10.0.1.70 exactly once"
else
  fail "A2: one definition in bastion.tf and one spelling in the gate"
fi
cases=$((cases + 1))
if [[ "${JUMP_GATE_CI_KEY_ADDR:-}" == tls_private_key.ci_ssh \
      && "${JUMP_GATE_CI_SECRET_ADDR:-}" == doppler_secret.deploy_ssh_private_key \
      && "${JUMP_GATE_CI_AUTHKEYS_ADDR:-}" == terraform_data.root_authorized_keys ]] \
   && grep -qE '^resource "tls_private_key" "ci_ssh" \{$' "$ROOT/apps/web-platform/infra/ci-ssh-key.tf" \
   && grep -qE '^resource "doppler_secret" "deploy_ssh_private_key" \{$' "$ROOT/apps/web-platform/infra/ci-ssh-key.tf" \
   && grep -qE '^resource "terraform_data" "root_authorized_keys" \{$' "$ROOT/apps/web-platform/infra/ci-ssh-key.tf" \
   && [[ -d "$ROOT/apps/web-platform/infra/modules" ]] \
   && ! grep -rqE --include='*.tf' '^[[:space:]]*resource[[:space:]]+("tls_private_key"[[:space:]]+"ci_ssh"|"doppler_secret"[[:space:]]+"deploy_ssh_private_key"|"terraform_data"[[:space:]]+"root_authorized_keys")[[:space:]]*\{' "$ROOT/apps/web-platform/infra/modules"; then
  pass "A3: the three C2 key-set addresses equal ci-ssh-key.tf's declarations and no module under apps/web-platform/infra/modules/ declares any of the three C2 key-set resources"
else
  fail "A3: JUMP_GATE_CI_{KEY,SECRET,AUTHKEYS}_ADDR must match ci-ssh-key.tf declarations and zero module copies of the three C2 key-set resources may exist under apps/web-platform/infra/modules/"
fi
cases=$((cases + 1))
if grep -qE '^resource "tls_private_key" "bastion_host_ssh" \{$' "$ROOT/apps/web-platform/infra/bastion.tf" \
   && grep -qF '_BGC_KEY_ADDR="tls_private_key.bastion_host_ssh"' "$ROOT/tests/scripts/lib/bastion-gate-common.sh"; then
  pass "A4: R10's key address (bastion-gate-common.sh _BGC_KEY_ADDR) is bastion.tf's resource \"tls_private_key\" \"bastion_host_ssh\""
else
  fail "A4: R10's key address must equal bastion.tf's host key resource"
fi
cases=$((cases + 1))
if ! grep -rqE '^variable "jump_holder"' "$ROOT/apps/web-platform/infra"/*.tf; then
  pass "A5: no variable \"jump_holder\" exists in the infra root (the holder is a local: no TF_VAR_ override channel)"
else
  fail "A5: a variable \"jump_holder\" reopens the TF_VAR_ override channel (CTO 2026-12-08, D2)"
fi

echo "Runbook: ci-ssh-key.tf's rotation recipe gates and binds the saved plan it applies, and the gate half runs"
TFC="$ROOT/apps/web-platform/infra/ci-ssh-key.tf"
# The five recipe lines, each pinned whole (grep -xF, fix round 4): a `|| true` or any other edit of a line reds RB1.
RB_L1='#   bash "$R" tfapply plan -replace=tls_private_key.ci_ssh -target=tls_private_key.ci_ssh -target=doppler_secret.deploy_ssh_private_key -target=terraform_data.root_authorized_keys -out="$d/tfplan" && \'
RB_L2='#   bash "$R" tfapply show -json "$d/tfplan" > "$d/plan.json" && \'
RB_L3='#   jq -e '"'"'[.resource_changes[] | select(.change.actions != ["no-op"]) | .address] - ["tls_private_key.ci_ssh", "doppler_secret.deploy_ssh_private_key", "terraform_data.root_authorized_keys"] == []'"'"' "$d/plan.json" && \'
RB_L4='#   TUNNEL_ID="$(bash "$R" tfapply output -raw cf_tunnel_id)" TUNNEL_ACCOUNT_ID="$(bash "$R" tfapply output -raw cf_tunnel_account_id)" JUMP_GATE_CHDIR=apps/web-platform/infra bash -c '"'"'source tests/scripts/lib/jump-holder-gate.sh && ci_key_rotation_gate "$1" && ci_key_rotation_bound "$1"'"'"' _ "$d/tfplan" && \'
RB_L5='#   bash "$R" tfapply apply "$d/tfplan"'
# rb_line <exact line>: the line number of the ONE line of ci-ssh-key.tf equal to it, or empty (absent or repeated).
rb_line() { local n; n="$(grep -nxF -- "$1" "$TFC" | cut -d: -f1)"; [[ "$n" =~ ^[0-9]+$ ]] && echo "$n"; }
cases=$((cases + 1))
l1="$(rb_line "$RB_L1")"; l2="$(rb_line "$RB_L2")"; l3="$(rb_line "$RB_L3")"; l4="$(rb_line "$RB_L4")"; l5="$(rb_line "$RB_L5")"
# One && chain (verification pass 2026-12-09, #4): five consecutive lines, the first four ending `&& \` (inside the pin).
if [[ -n "$l1" && -n "$l2" && -n "$l3" && -n "$l4" && -n "$l5" ]] && (( l2 == l1 + 1 && l3 == l2 + 1 && l4 == l3 + 1 && l5 == l4 + 1 )) \
   && ! grep -qE '[[:space:]]apply[^"]*-replace=tls_private_key\.ci_ssh' "$TFC" \
   && ! grep -qE '> plan\.json|show -json tfplan' "$TFC" \
   && ! grep -qE '^#[[:space:]]+terraform -chdir' "$TFC"; then
  pass "RB1: ci-ssh-key.tf's rotation recipe is exactly the five pinned lines, consecutive and once each: a -target-scoped tfapply plan, show -json, the scope check, the gate and bound on the saved plan, and an apply of that file"
else
  fail "RB1: ci-ssh-key.tf's rotation recipe must be exactly the pinned tfapply plan -> show -json -> scope jq -> ci_key_rotation_gate + ci_key_rotation_bound -> tfapply apply lines, consecutive (lines: $l1 $l2 $l3 $l4 $l5)"
fi
cases=$((cases + 1))
RBK="$ROOT/knowledge-base/engineering/operations/runbooks/bastion-host.md"
if ! grep -qE 'plan -replace=tls_private_key\.ci_ssh|tfapply apply' "$RBK" && grep -qF "\`ci-ssh-key.tf\`'s \"Rotation\" comment" "$RBK"; then
  pass "RB2: the runbook holds no second copy of the rotation recipe and points at ci-ssh-key.tf's Rotation comment"
else
  fail "RB2: runbooks/bastion-host.md must point at ci-ssh-key.tf's Rotation comment and hold no copy of the recipe"
fi
cases=$((cases + 1))
# The gate half of the committed line 4, run as written from the repo root (its credential reads are left out).
GATE_HALF="${RB_L4#*cf_tunnel_account_id)\" }"; GATE_HALF="${GATE_HALF% && \\}"
d="$WORK/rb"; mkdir -p "$d"; cp "$P_NOOP" "$d/tfplan"
: > "$READS"; : > "$EXT_LOG"
out="$(cd "$ROOT" && d="$d" bash -c "$GATE_HALF" 2>&1)"; rc=$?
if [[ "$rc" -eq 0 && "$GATE_HALF" == JUMP_GATE_CHDIR=* && "$out" == *"ci_key_rotation_gate: PASS"*"no live read"*"ci_key_rotation_bound: PASS"* ]] \
   && grep -qxF "terraform -chdir=apps/web-platform/infra show -json $d/tfplan" "$EXT_LOG"; then
  pass "RB3: the recipe's gate-and-bound half runs from the repo root, shows the saved plan through -chdir and passes an untouched plan without a read"
else
  fail "RB3: the recipe's gate-and-bound half must run from the repo root (rc=$rc)" "$out $(cat "$EXT_LOG")"
fi

# ── Lib mutants: one exact edit in a scratch copy of the gate must turn the named row RED ────────────────────────
echo "Lib mutants"
LMUT=0
lm_build() { # <from> <to> -> LM_LIB (the mutated copy, in a scratch tree beside copies of its two scripts/lib sources)
  LMUT=$((LMUT + 1))
  local d="$WORK/lm$LMUT"
  assert_fixture_dir "$d"
  mkdir -p "$d/tests/scripts/lib" "$d/scripts/lib" || return 1
  cp "$ROOT/scripts/lib/jump-holder.sh" "$d/scripts/lib/" || return 1
  cp "$ROOT/scripts/lib/tunnel-config-read.sh" "$d/scripts/lib/" || return 1
  # The bastion table rides with the copy (fix round 4: without it every mutant graded `unevaluated`, so a gate row
  # turned red for that reason and not for the mutation; control LM-identity below pins it).
  cp "$ROOT/tests/scripts/lib/bastion-resources.txt" "$d/tests/scripts/lib/" || return 1
  [[ "$LIB_PRESENT" == 1 ]] || return 1
  python3 -I - "$JLIB" "$d/tests/scripts/lib/jump-holder-gate.sh" "$1" "$2" <<'PY' || return 1
import sys
s, d, a, b = sys.argv[1:]
t = open(s).read()
if t.count(a) != 1: sys.exit(1)
open(d, "w").write(t.replace(a, b))
PY
  cmp -s "$JLIB" "$d/tests/scripts/lib/jump-holder-gate.sh" && return 1
  LM_LIB="$d/tests/scripts/lib/jump-holder-gate.sh"
}
# lmrow <label> <from> <to> <row-helper and its args...>: the row, run against the mutant, must FAIL
lmrow() {
  local label="$1" from="$2" to="$3" r
  shift 3
  cases=$((cases + 1))
  if ! lm_build "$from" "$to"; then fail "lib mutation did not land: $label"; return; fi
  # shellcheck source=/dev/null
  r="$( source "$LM_LIB"; install_read_stub; passes=0; fails=0; RED_ROWS=(); "$@" >/dev/null 2>&1; printf '%s %s' "$passes" "$fails" )"
  if [[ "$r" == "0 1" ]]; then pass "lib mutation caught: $label"; else fail "lib mutation SURVIVED: $label (row passes/fails=$r)"; fi
}
lmrow "LM1 the bastion address changed to 10.0.1.71" 'ssh://10.0.1.70:22' 'ssh://10.0.1.71:22' \
  vrow "G4-1 under LM1" "$REPO_W1" "$CFG_B" 0 bastion-live 1
lmrow "LM2 the untouched-key short-circuit dropped (the gate always reads)" '[[ "$touched" -eq 0 && "$bdel" -eq 0 ]]' '[[ "$touched" -lt 0 && "$bdel" -eq 0 ]]' \
  grow "G5-4 under LM2" ci_key_rotation_gate PASS "" 0 "$P_NOOP" "$REPO_W1"
lmrow "LM3 the instance match narrowed to the bare address" '($x == $k or ($x | startswith($k + "["))); def on($k)' '($x == $k); def on($k)' \
  grow "G5-3 under LM3" ci_key_rotation_gate RED "bastion-live" 1 "$P_INST" "$REPO_W1"
lmrow "LM10 (#21) the bastion-delete count dropped (a replace of the bastion is never read)" '| select(.change.actions | any(. == \"delete\" or . == \"forget\"))] | length' '| select(false)] | length' \
  grow "C-brepl under LM10" ci_key_rotation_gate RED "deletes hcloud_server.bastion" 0 "$P_BREPL" "$REPO_B"
lmrow "LM11 (fix round) the bastion match narrowed to the server" "JUMP_GATE_BASTION_RE='^hcloud_[a-z0-9_]+[.]bastion([[]|\$)'" "JUMP_GATE_BASTION_RE='^hcloud_server[.]bastion([[]|\$)'" \
  grow "C-bvol under LM11" ci_key_rotation_gate RED "deletes hcloud_volume.bastion" 0 "$P_BVOL" "$REPO_B"
lmrow "LM12 (fix round) a present null resource_changes read as absent again" 'then (.resource_changes | type == "array")' 'then ((.resource_changes // []) | type == "array")' \
  grow "C-rcnull under LM12" ci_key_rotation_gate RED "unreadable-plan" 0 "$P_RCNULL" "$REPO_W1"
lmrow "LM4 the committed-bastion short-circuit dropped" '[[ "$committed" == bastion ]]' '[[ "$committed" == nobody ]]' \
  vrow "G4-3 under LM4" "$REPO_B" "$CFG_W1" 0 bastion-committed 0
lmrow "LM5 every ssh. service compared, not only the first: first-only" 'for s in "${arr[@]}"; do' 'for s in "${arr[0]}"; do' \
  vrow "G4-1b under LM5" "$REPO_W1" "$CFG_W1B" 0 bastion-live 1
lmrow "LM6 an empty ssh. route read as clear" '_jhg_say live-unreadable no_ssh_route; return 0; fi' 'echo clear; return 0; fi' \
  vrow "G4-2d under LM6" "$REPO_W1" "$CFG_NOSSH" 0 live-unreadable 1
lmrow "LM7 create dropped from the touched actions" '. == "delete" or . == "create" or . == "forget"' '. == "delete" or . == "forget"' \
  grow "G5-3 under LM7" ci_key_rotation_gate RED "bastion-live" 1 "$P_INST" "$REPO_W1"
lmrow "LM8 the holder-address comparison dropped (any non-bastion service read as clear)" '[[ "$s" == "$want" ]] || bad=1' 'true' \
  vrow "V-other under LM8" "$REPO_W1" "$CFG_OTHER" 0 live-unexpected 1
lmrow "LM9 an absent resource_changes refused again" 'else has("planned_values") end)' 'else false end)' \
  grow "C-norc under LM9" ci_key_rotation_gate PASS "" 0 "$P_NORC" "$REPO_W1"

# ── The sweeps (python3 -I) over every .github/workflows/*.yml ───────────────────────────────────────────────────
# swrow <label> <dr1|c2> <workflows-dir> <0|1 want rc> <substring of the output, or ""> [forbidden substring]
swrow() {
  local label="$1" m="$2" d="$3" want="$4" sub="$5" nope="${6:-}" out rc
  cases=$((cases + 1))
  out="$(python3 -I "$SWEEP" "$m" "$d" 2>&1)"; rc=$?
  if [[ "$rc" -eq "$want" && ( -z "$sub" || "$out" == *"$sub"* ) && ( -z "$nope" || "$out" != *"$nope"* ) ]]; then
    pass "$label"
  else
    fail "$label (want rc=$want${sub:+ naming '$sub'}; rc=$rc)" "$out"
  fi
}
FX=0
fxdir() { FX=$((FX + 1)); mkdir -p "$WORK/wf$FX"; printf '%s' "$WORK/wf$FX"; }
# A synthetic job: the canonical C2 shape of this root (fix round 4: the gate on the saved plan, the bound on the line
# directly before the apply), edited by fxr's exact replacements.
canon_job() {
  cat <<'YML'
name: synth
on: workflow_dispatch
env:
  INFRA_DIR: apps/web-platform/infra
jobs:
  apply:
    runs-on: ubuntu-24.04
    steps:
      - name: Plan
        working-directory: ${{ env.INFRA_DIR }}
        run: |
          doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \
            terraform plan -no-color -input=false -out=tfplan \
              -target=cloudflare_load_balancer_monitor.web 2>&1 | tf_redact_random_ids
      - name: Gate
        working-directory: ${{ env.INFRA_DIR }}
        run: |
          set -euo pipefail
          source "${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh"
          ci_key_rotation_gate tfplan || exit 1
      - name: Apply
        working-directory: ${{ env.INFRA_DIR }}
        run: |
          echo "::error::terraform apply (synthetic) is spelled in a message, not run"
          source "$GITHUB_WORKSPACE/tests/scripts/lib/jump-holder-gate.sh"
          bash "${GITHUB_WORKSPACE}/tests/scripts/lib/bastion-host-replace-gate.sh" connector-guard-plan tfplan || exit 1
          ci_key_rotation_bound tfplan || exit 1
          doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \
            terraform apply -no-color -input=false -auto-approve tfplan 2>&1 | tf_redact_random_ids
YML
}
fxr() { # <old> <new> [<old> <new> ...] -> a workflows dir holding the canonical job, each <old> (exactly once) replaced in order
  local d; d="$(fxdir)"
  assert_fixture_dir "$d"
  canon_job > "$d/synth.yml"
  python3 -I - "$d/synth.yml" "$@" <<'PY' || harness "fixture edit did not land: $*"
import sys
p, args = sys.argv[1], sys.argv[2:]
s = open(p).read()
for a, b in zip(args[0::2], args[1::2]):
    if s.count(a) != 1: sys.exit(1)
    s = s.replace(a, b)
open(p, "w").write(s)
PY
  printf '%s' "$d"
}
GATE_L=$'          ci_key_rotation_gate tfplan || exit 1\n'
BOUND_L=$'          ci_key_rotation_bound tfplan || exit 1\n'
APPLY_H=$'      - name: Apply\n'
GATE_H=$'      - name: Gate\n'
SRC_GATE=$'          source "${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh"\n'
ECHO_L=$'          echo "::error::terraform apply (synthetic) is spelled in a message, not run"\n'
APPLY_BLOCK="$(canon_job | sed -n '/^      - name: Apply$/,$p')"$'\n'
GATEDEP_H=$'      - name: Gate\n        id: gate\n        if: inputs.go == \'yes\'\n'
s2() { # [wd=<working-directory>] <run lines...>: fxr with an Apply2 step holding those lines inserted before Apply
  local wd="" l body=""
  if [[ "$1" == wd=* ]]; then wd="        working-directory: ${1#wd=}"$'\n'; shift; fi
  for l in "$@"; do body+="          ${l}"$'\n'; done
  fxr "$APPLY_H" "      - name: Apply2"$'\n'"${wd}        run: |"$'\n'"${body}${APPLY_H}"
}
APPLYQ="'terraform -chdir=apps/web-platform/infra apply -auto-approve'"
echo "Sweep (2) C2: the synthetic matrix"
swrow "SW-c2-canon: the canonical plan -out, blocking gate on the saved plan, bound, apply <plan> passes" c2 "$(fxr)" 0 "SITES=1 " "VIOLATION "
swrow "G5-5: an apply of this root with no preceding gate call" c2 "$(fxr "$GATE_L" $'          true\n')" 1 "no ci_key_rotation_gate on the saved plan"
swrow "G5-6: the gate runs on a different saved plan than the one applied" c2 "$(fxr "$GATE_L" $'          ci_key_rotation_gate tfplan-old || exit 1\n')" 1 "different saved plan"
swrow "G5-6b (fix round 4): a gate given the plan's .json does not gate the apply of the saved plan" c2 "$(fxr "$GATE_L" $'          ci_key_rotation_gate tfplan.json || exit 1\n')" 1 "takes the plan's JSON, not the saved plan it applies"
swrow "G5-6c (fix round 4): a gate given a .json is a violation even with no apply after it" c2 "$(fxr "$GATE_L" $'          ci_key_rotation_gate tfplan.json || exit 1\n' "$APPLY_BLOCK" "")" 1 "ci_key_rotation_gate tfplan.json is given a .json argument"
swrow "C2-unsaved: an apply with no saved plan (positional) is refused" c2 "$(fxr "-auto-approve tfplan 2>&1" "-auto-approve -target=cloudflare_load_balancer_monitor.web 2>&1")" 1 "without a saved plan"
swrow "C2-replan: a new plan -out of the same file between the gate and the apply" c2 "$(fxr "$APPLY_H" $'      - name: Replan\n        working-directory: ${{ env.INFRA_DIR }}\n        run: terraform plan -out=tfplan\n'"$APPLY_H")" 1 "no ci_key_rotation_gate on the saved plan"
swrow "C2-unblocked: a bare gate call (its refusal not acted on) is refused" c2 "$(fxr "$GATE_L" $'          ci_key_rotation_gate tfplan\n')" 1 "not blocking"
swrow "C2-ifnot: the if ! form is blocking and passes" c2 "$(fxr "$GATE_L" $'          if ! ci_key_rotation_gate tfplan; then exit 1; fi\n')" 0 "SITES=1 " "VIOLATION "
swrow "C2-after: the gate step moved AFTER the apply" c2 "$(fxr "$APPLY_BLOCK" "" "$GATE_H" "${APPLY_BLOCK}${GATE_H}")" 1 "no ci_key_rotation_gate on the saved plan"
swrow "C2-chdir: an apply of this root by -chdir from the repo root is a site and needs the gate" c2 "$(s2 'terraform -chdir=apps/web-platform/infra apply -auto-approve tfplan2')" 1 "apps/web-platform/infra/tfplan2"
swrow "C2-cd: an apply after cd into this root is a site" c2 "$(s2 'cd apps/web-platform/infra' 'terraform apply tfplan3')" 1 "apps/web-platform/infra/tfplan3"
swrow "C2-other-root: an apply of a sub-root (apps/web-platform/infra/sentry) is not this root's site" c2 "$(fxr $'INFRA_DIR: apps/web-platform/infra\n' $'INFRA_DIR: apps/web-platform/infra/sentry\n')" 0 "SITES=0 " "VIOLATION "
swrow "C2-heredoc: a terraform apply line inside a cat heredoc body is text, not a site" c2 "$(fxr "$ECHO_L" $'          cat <<EOF\n          terraform apply -auto-approve\n          EOF\n'"$ECHO_L")" 0 "SITES=1 " "VIOLATION "
swrow "C2-other-job: a gate in ANOTHER job does not cover the apply" c2 "$(fxr "$APPLY_H" $'  other:\n    runs-on: ubuntu-24.04\n    steps:\n'"$APPLY_H")" 1 "job=other"
swrow "C2-env: an apply behind a VAR= prefix is a site (#16)" c2 "$(s2 'TF_LOG=info terraform -chdir=apps/web-platform/infra apply tfplanE')" 1 "apps/web-platform/infra/tfplanE"
swrow "C2-timeout: an apply under timeout -k N S is a site (#16)" c2 "$(s2 'timeout -k 5 600 terraform -chdir=apps/web-platform/infra apply tfplanT')" 1 "apps/web-platform/infra/tfplanT"
swrow "C2-tofu: a tofu apply is a site (#16)" c2 "$(s2 'tofu -chdir=apps/web-platform/infra apply tfplanO')" 1 "apps/web-platform/infra/tfplanO"
swrow "C2-tfvar: an apply through an unresolved \$TFBIN cannot be read and reds (#16)" c2 "$(s2 '$TFBIN apply tfplanV')" 1 "cannot read"
swrow "C2-subshell (ruling 4): an apply after cd inside ( ) is a site of uncertain directory" c2 "$(s2 '( cd apps/web-platform/infra && terraform apply tfplanS )')" 1 "applies tfplanS: a ci_key_rotation_gate runs on a different saved plan than the one this apply applies (a site by ruling 4"
swrow "C2-pushd: an apply after pushd is a site (#17)" c2 "$(s2 'pushd apps/web-platform/infra; terraform apply tfplanP')" 1 "apps/web-platform/infra/tfplanP"
swrow "C2-inputs-wd: an apply whose working-directory is an unresolved expression reds (#17)" c2 "$(fxr "${APPLY_H}"$'        working-directory: ${{ env.INFRA_DIR }}\n' "${APPLY_H}"$'        working-directory: ${{ inputs.dir }}\n')" 1 "does not resolve"
swrow "C2-coe: a gate step with continue-on-error is not blocking (#19)" c2 "$(fxr "$GATE_H" "${GATE_H}"$'        continue-on-error: true\n')" 1 "not blocking"
swrow "C2-always: an apply step with if: always() runs past a refusing gate (#19)" c2 "$(fxr "$APPLY_H" "${APPLY_H}"$'        if: always()\n')" 1 "runs after a failure"
swrow "C2-qtf (fix round): a quoted variable command word is read, and unread is a violation" c2 "$(s2 '"$TF" -chdir=apps/web-platform/infra apply tfplanQ')" 1 "cannot read"
swrow "C2-tfname (fix round): a variable without TF in its name is a command word too" c2 "$(s2 '$TERRAFORM apply tfplanT')" 1 "cannot read"
swrow "C2-abspath (fix round): terraform at an absolute path is read as an apply" c2 "$(s2 '/usr/local/bin/terraform -chdir=apps/web-platform/infra apply tfplanA')" 1 "cannot read"
swrow "C2-bashc (fix round): an apply in quoted text handed to bash -c is a violation" c2 "$(s2 "bash -c $APPLYQ")" 1 "cannot read"
swrow "C2-eval (fix round): an apply in quoted text handed to eval is a violation" c2 "$(s2 'eval "terraform -chdir=apps/web-platform/infra apply tfplanV"')" 1 "cannot read"
swrow "C2-heredoc (fix round): an apply in a heredoc fed to bash is a violation" c2 "$(s2 "bash <<'EOS'" 'terraform -chdir=apps/web-platform/infra apply tfplanH' 'EOS')" 1 "heredoc"
swrow "C2-msg (fix round, must-PASS): an apply named in an assignment and an echo argument is a message" c2 "$(s2 'LEVER="run terraform apply tfplan by hand"; echo "$LEVER" "terraform -chdir=x apply"')" 0 "SITES=1 " "VIOLATION "
swrow "C2-ortrue (fix round): a gate under || true is not blocking" c2 "$(fxr "$GATE_L" $'          ci_key_rotation_gate tfplan || true\n')" 1 "not blocking"
swrow "C2-exit0 (fix round): a gate under || exit 0 is not blocking" c2 "$(fxr "$GATE_L" $'          ci_key_rotation_gate tfplan || exit 0\n')" 1 "not blocking"
swrow "C2-orblock (fix round 2): a gate under || { echo; exit 1; } is not one of the blocking shapes" c2 "$(fxr "$GATE_L" $'          ci_key_rotation_gate tfplan || { echo refused; exit 1; }\n')" 1 "not blocking"
swrow "C2-gateif (fix round): a gate step with an if: the apply does not share can be skipped" c2 "$(fxr "$GATE_H" "${GATE_H}"$'        if: inputs.skip != \'yes\'\n')" 1 "can be skipped"
swrow "C2-gatedep (fix round, must-PASS): an apply whose if: reads the gate step's outcome depends on it" c2 "$(fxr "$GATE_H" "$GATEDEP_H" "$APPLY_H" "${APPLY_H}"$'        if: steps.gate.outcome == \'success\'\n')" 0 "SITES=1 " "VIOLATION "
swrow "C2-bang (fix round 2): a bare ! gate is not blocking (errexit ignores a negated command)" c2 "$(fxr "$GATE_L" $'          ! ci_key_rotation_gate tfplan\n')" 1 "not blocking"
swrow "C2-ifnoexit (fix round 2): if ! gate with a body that does not exit is not blocking" c2 "$(fxr "$GATE_L" $'          if ! ci_key_rotation_gate tfplan; then\n            echo refused\n          fi\n')" 1 "not blocking"
swrow "C2-exitq (fix round 2): || { echo; exit \$?; } exits 0 and is not blocking" c2 "$(fxr "$GATE_L" $'          ci_key_rotation_gate tfplan || { echo refused; exit $?; }\n')" 1 "not blocking"
swrow "C2-ifblock (fix round 2, must-PASS): the multi-line if ! form with echo lines then exit 1 is blocking" c2 "$(fxr "$GATE_L" $'          if ! ci_key_rotation_gate tfplan; then\n            echo "::error::refused"\n            exit 1\n          fi\n')" 0 "SITES=1 " "VIOLATION "
swrow "C2-ifq (fix round 2): a quoted command word after if is read as an apply" c2 "$(s2 'if "$TF" -chdir=apps/web-platform/infra apply tfplanQ; then :; fi')" 1 "cannot read"
swrow "C2-depne (fix round 2): an apply if: that reads the gate step but is true when it was skipped does not depend on it" c2 "$(fxr "$GATE_H" "$GATEDEP_H" "$APPLY_H" "${APPLY_H}"$'        if: steps.gate.outcome != \'failure\'\n')" 1 "can be skipped"
swrow "C2-negdep (verification pass): a gate dependency read inside a negation does not exempt a skippable gate" c2 "$(fxr "$GATE_H" "$GATEDEP_H" "$APPLY_H" "${APPLY_H}"$'        if: "!(steps.gate.outcome == \'success\')"\n')" 1 "can be skipped"
swrow "C2-ifbashc (fix round 3): bash -c behind if ! still hands its quoted apply to an evaluator" c2 "$(s2 "if ! bash -c $APPLYQ; then echo no; fi")" 1 "cannot read"
swrow "C2-bracebashc (fix round 3): bash -c inside a { } group" c2 "$(s2 "{ bash -c $APPLYQ; }")" 1 "cannot read"
swrow "C2-timeeval (fix round 3): eval behind time" c2 "$(s2 "time eval $APPLYQ")" 1 "cannot read"
swrow "C2-execbashc (fix round 3): bash -c behind exec" c2 "$(s2 "exec bash -c $APPLYQ")" 1 "cannot read"
swrow "C2-backtick (verification pass): bash -c inside backticks hands its quoted apply to an evaluator" c2 "$(s2 'out=`bash -c "terraform -chdir=apps/web-platform/infra apply -auto-approve"`')" 1 "cannot read"
swrow "C2-artifact (fix round 2): a marketplace action between the gate and the apply restarts the plan" c2 "$(fxr "$APPLY_H" $'      - uses: actions/download-artifact@v4\n        with:\n          path: apps/web-platform/infra\n'"$APPLY_H")" 1 "no ci_key_rotation_gate on the saved plan"
swrow "C2-hdtimeout (fix round 2): an apply in a heredoc piped to timeout bash is a violation" c2 "$(s2 "cat <<'EOS' | timeout 60 bash" 'terraform -chdir=apps/web-platform/infra apply tfplanH' 'EOS')" 1 "heredoc"
swrow "C2-cp-runtime (fix round 4, must-PASS): a cp onto the plan between gate and bound is the bound's to refuse at run time (B-cpswap), not the sweep's" c2 "$(fxr "$ECHO_L" "$ECHO_L"$'          cp "$RUNNER_TEMP/other.tfplan" tfplan\n')" 0 "SITES=1 " "VIOLATION "
echo "Sweep (2) C2: the binding line (fix round 4)"
swrow "C2-nobound: an apply with no ci_key_rotation_bound before it" c2 "$(fxr "$BOUND_L" "")" 1 'no `ci_key_rotation_bound <plan> || exit 1` binds it'
swrow "C2-boundgap: a code line between the bound and the apply" c2 "$(fxr "$BOUND_L" "${BOUND_L}"$'          echo between\n')" 1 "is not the code line directly before the apply's logical line"
swrow "C2-boundother: the bound names another plan" c2 "$(fxr "$BOUND_L" $'          ci_key_rotation_bound tfplan-other || exit 1\n')" 1 "names another plan"
swrow "C2-boundtrue: ci_key_rotation_bound <plan> || true does not stop the apply" c2 "$(fxr "$BOUND_L" $'          ci_key_rotation_bound tfplan || true\n')" 1 "is not exactly"
swrow "C2-boundstep: the bound in the gate's step, not the apply's" c2 "$(fxr "$BOUND_L" "" "$GATE_L" "${GATE_L}${BOUND_L}")" 1 "in another step"
swrow "C2-boundexit0 (fix round 5): ci_key_rotation_bound <plan> || exit 0 does not stop the apply" c2 "$(fxr "$BOUND_L" $'          ci_key_rotation_bound tfplan || exit 0\n')" 1 "is not exactly"
swrow "C2-boundchain: a bound that continues a list from the line above (true ||) may not run" c2 "$(fxr "$BOUND_L" $'          true ||\n'"$BOUND_L")" 1 "continues a list"
swrow "C2-boundcomment (must-PASS): a comment and a blank line between the bound and the apply are skipped" c2 "$(fxr "$BOUND_L" "${BOUND_L}"$'\n          # the apply\n')" 0 "SITES=1 " "VIOLATION "
echo "Sweep (2) C2: F8's plan guard before the bound (#13894 ruling E)"
PG_L=$'          bash "${GITHUB_WORKSPACE}/tests/scripts/lib/bastion-host-replace-gate.sh" connector-guard-plan tfplan || exit 1\n'
swrow "C2-noguard: an apply whose bound has no F8 plan guard before it" c2 "$(fxr "$PG_L" "")" 1 "no F8 plan guard"
swrow "C2-guardother: the plan guard names another plan" c2 "$(fxr "$PG_L" "${PG_L/tfplan ||/tfplan-other ||}")" 1 "F8 plan guard before its bound names another plan"
swrow "C2-guardtrue: connector-guard-plan <plan> || true does not stop the apply" c2 "$(fxr "$PG_L" "${PG_L/exit 1/true}")" 1 "F8 plan guard before its bound is not exactly"
swrow "C2-guardexit0: connector-guard-plan <plan> || exit 0 does not stop the apply" c2 "$(fxr "$PG_L" "${PG_L/exit 1/exit 0}")" 1 "F8 plan guard before its bound is not exactly"
swrow "C2-guardsourced (must-PASS): the sourced function form bastion_connector_guard_plan <plan> || exit 1 is a guard" c2 "$(fxr "$PG_L" $'          bastion_connector_guard_plan tfplan || exit 1\n')" 0 "SITES=1 " "VIOLATION "
swrow "C2-guardafter: the plan guard between the bound and the apply breaks the binding" c2 "$(fxr "$PG_L" "" "$BOUND_L" "${BOUND_L}${PG_L}")" 1 "is not the code line directly before the apply's logical line"
swrow "C2-guardchain: a plan guard continuing a list from the line above (true ||) may not run" c2 "$(fxr "$PG_L" $'          true ||\n'"$PG_L")" 1 "F8 plan guard before its bound continues a list"
swrow "C2-guardstep: the plan guard in the gate's step, not the apply's" c2 "$(fxr "$PG_L" "" "$GATE_L" "${GATE_L}${PG_L}")" 1 "no F8 plan guard"
swrow "C2-guardcomment (must-PASS): a comment between the plan guard and the bound is skipped" c2 "$(fxr "$PG_L" "${PG_L}"$'          # C2 binds next\n')" 0 "SITES=1 " "VIOLATION "
echo "Sweep rulings 1-5 (fix round 4; C2 and DR-1)"
for c in "steps.gate.outcome == 'success' == false" "steps.gate.outcome == 'success' != true" "(steps.gate.outcome == 'success') == false" \
         "format('{0}', steps.gate.outcome == 'success') == 'false'" "steps.gate.outputs.ok == 'yes' == false"; do
  swrow "R1-eqfalse: the apply's if: \"$c\" is true when the gate was skipped" c2 "$(fxr "$GATE_H" "$GATEDEP_H" "$APPLY_H" "${APPLY_H}        if: \"${c}\""$'\n')" 1 "so the gate can be skipped (ruling 1)"
done
swrow "R1-and (must-PASS): steps.gate.outcome == 'success' && inputs.x != 'no' depends on the gate" c2 "$(fxr "$GATE_H" "$GATEDEP_H" "$APPLY_H" "${APPLY_H}"$'        if: "steps.gate.outcome == \'success\' && inputs.x != \'no\'"\n')" 0 "SITES=1 " "VIOLATION "
swrow "R1-wrapped (must-PASS): the dependency inside \${{ }} depends on the gate" c2 "$(fxr "$GATE_H" "$GATEDEP_H" "$APPLY_H" "${APPLY_H}"$'        if: ${{ steps.gate.outputs.ok == \'yes\' }}\n')" 0 "SITES=1 " "VIOLATION "
swrow "R1-or: a dependency joined by || does not exempt" c2 "$(fxr "$GATE_H" "$GATEDEP_H" "$APPLY_H" "${APPLY_H}"$'        if: "steps.gate.outcome == \'success\' || inputs.force"\n')" 1 "so the gate can be skipped (ruling 1)"
swrow "R1-andor: dependency && x || y does not exempt (&& binds tighter, so y alone runs the apply)" c2 "$(fxr "$GATE_H" "$GATEDEP_H" "$APPLY_H" "${APPLY_H}"$'        if: "steps.gate.outcome == \'success\' && inputs.go == \'yes\' || inputs.force"\n')" 1 "so the gate can be skipped (ruling 1)"
for c in "!success()" "cancelled() == false" "success() || !success()"; do
  swrow "R2: the apply's if: \"$c\" runs after a failure" c2 "$(fxr "$APPLY_H" "${APPLY_H}        if: \"${c}\""$'\n')" 1 "runs after a failure (a status function, ruling 2)"
done
swrow "R2-successand (must-PASS): success() && inputs.go == 'yes' does not run after a failure" c2 "$(fxr "$APPLY_H" "${APPLY_H}"$'        if: "success() && inputs.go == \'yes\'"\n')" 0 "SITES=1 " "VIOLATION "
swrow "R2-successand-status: success() && !cancelled() runs after a failure" c2 "$(fxr "$APPLY_H" "${APPLY_H}"$'        if: "success() && !cancelled()"\n')" 1 "runs after a failure (a status function, ruling 2)"
# Fix round 5 (security P3): the runner matches status functions case-insensitively, so the sweep does.
swrow "R2-ci-always: the apply's if: \${{ Always() }} runs after a failure" c2 "$(fxr "$APPLY_H" "${APPLY_H}"$'        if: ${{ Always() }}\n')" 1 "runs after a failure (a status function, ruling 2)"
swrow "R2-ci-failure: the apply's if: \${{ FAILURE() || true }} runs after a failure" c2 "$(fxr "$APPLY_H" "${APPLY_H}"$'        if: ${{ FAILURE() || true }}\n')" 1 "runs after a failure (a status function, ruling 2)"
swrow "R2-ci-depalways: a gate dependency && Always() is exempt by ruling 1 but runs after a failure" c2 "$(fxr "$GATE_H" "$GATEDEP_H" "$APPLY_H" "${APPLY_H}"$'        if: "steps.gate.outputs.ok == \'x\' && Always()"\n')" 1 "runs after a failure (a status function, ruling 2)"
swrow "R2-ci-success (must-PASS): SUCCESS() alone is success()" c2 "$(fxr "$APPLY_H" "${APPLY_H}"$'        if: ${{ SUCCESS() }}\n')" 0 "SITES=1 " "VIOLATION "
swrow "R2-ci-successand (must-PASS): SUCCESS() && inputs.go == 'yes' is success() && <rest>" c2 "$(fxr "$APPLY_H" "${APPLY_H}"$'        if: "SUCCESS() && inputs.go == \'yes\'"\n')" 0 "SITES=1 " "VIOLATION "
swrow "R3-bracehd: an apply in a heredoc under { bash <<EOS" c2 "$(s2 "{ bash <<'EOS'" 'terraform -chdir=apps/web-platform/infra apply tfplanH' 'EOS' '}')" 1 "heredoc"
swrow "R3-timehd: an apply in a heredoc under time bash <<EOS" c2 "$(s2 "time bash <<'EOS'" 'terraform -chdir=apps/web-platform/infra apply tfplanH' 'EOS')" 1 "heredoc"
swrow "R3-echopipe: echo '<apply>' | bash" c2 "$(s2 "echo $APPLYQ | bash")" 1 "cannot read"
swrow "R3-qbash: \"bash\" -c '<apply>'" c2 "$(s2 "\"bash\" -c $APPLYQ")" 1 "cannot read"
swrow "R3-bsbash: \\bash -c '<apply>'" c2 "$(s2 "\\bash -c $APPLYQ")" 1 "cannot read"
swrow "R3-shellc: \$SHELL -c '<apply>'" c2 "$(s2 "\$SHELL -c $APPLYQ")" 1 "cannot read"
swrow "R3-echo-qbash: echo \"\$(\"bash\" -c '<apply>')\": a quoted evaluator inside \$( ) in a message" c2 "$(s2 "echo \"\$(\"bash\" -c $APPLYQ)\"")" 1 "cannot read"
swrow "R3-echo-bsbash: echo \"\$(\\bash -c '<apply>')\"" c2 "$(s2 "echo \"\$(\\bash -c $APPLYQ)\"")" 1 "cannot read"
swrow "R3-echo-shellc: echo \"\$(\${SHELL} -c '<apply>')\"" c2 "$(s2 "echo \"\$(\${SHELL} -c $APPLYQ)\"")" 1 "cannot read"
swrow "R3-echopipe-py: echo '<apply>' | python3 - (a pipe into a non-shell reader is not a message)" c2 "$(s2 "echo $APPLYQ | python3 -")" 1 "cannot read"
swrow "R3-bt-bash: echo \"\`bash -c '<apply>'\`\" (an evaluator in backticks inside the message)" c2 "$(s2 "echo \"\`bash -c $APPLYQ\`\"")" 1 "cannot read"
swrow "R3-bt-qbash: echo \"\`\"bash\" -c '<apply>'\`\" (a quoted evaluator in backticks)" c2 "$(s2 "echo \"\`\"bash\" -c $APPLYQ\`\"")" 1 "cannot read"
swrow "R3-bt-bsbash: echo \"\`\\bash -c '<apply>'\`\" (a backslashed evaluator in backticks)" c2 "$(s2 "echo \"\`\\bash -c $APPLYQ\`\"")" 1 "cannot read"
swrow "R3-bt-shellc: echo \"\`\${SHELL} -c '<apply>'\`\" (a variable evaluator in backticks)" c2 "$(s2 "echo \"\`\${SHELL} -c $APPLYQ\`\"")" 1 "cannot read"
swrow "R3-notify: quoted apply text handed to a command outside the message words is code" c2 "$(s2 'notify "terraform -chdir=apps/web-platform/infra apply tfplanN"')" 1 "cannot read"
swrow "R3-msg (must-PASS): echo and printf naming terraform apply, with bash and | inside their own quotes, are messages" c2 "$(s2 'echo "::notice::terraform apply ran; read it with bash scripts/x.sh | tee log"' "printf '%s\\n' \"terraform -chdir=apps/web-platform/infra apply is the operator's lever\"")" 0 "SITES=1 " "VIOLATION "
swrow "R3-catassign (must-PASS): a \$(cat <<EOF) body in an assignment is text" c2 "$(s2 "MSG=\"\$(cat <<'EOF'" 'terraform -chdir=apps/web-platform/infra apply -auto-approve' 'EOF' ')"')" 0 "SITES=1 " "VIOLATION "
swrow "R4-subcd: an apply after \$(cd ../../.. && pwd) stays in this root (the substitution's cd moves nothing)" c2 "$(s2 'wd=${{ env.INFRA_DIR }}' 'ROOT="$(cd ../../.. && pwd)"' 'terraform apply tfplanX')" 1 "applies apps/web-platform/infra/tfplanX:"
swrow "R4-subcd-only: a cd inside \$( ) makes the step's applies sites (ruling 4)" c2 "$(s2 'X="$(cd apps/web-platform/infra && pwd)"' 'terraform apply tfplanY')" 1 "applies tfplanY: a ci_key_rotation_gate runs on a different saved plan than the one this apply applies (a site by ruling 4"
swrow "R4-parencd: an apply after ( cd ../../.. && ls ) stays in this root" c2 "$(s2 'wd=${{ env.INFRA_DIR }}' '( cd ../../.. && ls )' 'terraform apply tfplanZ')" 1 "applies apps/web-platform/infra/tfplanZ:"
swrow "R4-pushdpopd: a step using pushd/popd makes its applies sites" c2 "$(s2 'pushd /tmp' 'popd' 'terraform apply tfplanQ')" 1 "applies tfplanQ: a ci_key_rotation_gate runs on a different saved plan than the one this apply applies (a site by ruling 4"
swrow "R4-pushd-only: a pushd to a plain relative directory still makes the step's applies sites" c2 "$(s2 'pushd apps' 'terraform apply tfplanQ')" 1 "applies apps/tfplanQ: a ci_key_rotation_gate runs on a different saved plan than the one this apply applies (a site by ruling 4"
swrow "R4-subcd-semi: a cd after ; inside ( ) makes the step's applies sites" c2 "$(s2 '(true; cd apps/web-platform/infra)' 'terraform apply tfplanY')" 1 "applies tfplanY: a ci_key_rotation_gate runs on a different saved plan than the one this apply applies (a site by ruling 4"
swrow "R4-subcd-semi-stay: a cd after ; inside \$( ) moves nothing (the apply stays in this root)" c2 "$(s2 'wd=${{ env.INFRA_DIR }}' 'ROOT="$(true; cd ../../.. && pwd)"' 'terraform apply tfplanX')" 1 "applies apps/web-platform/infra/tfplanX:"
swrow "R4-abschdir: an absolute -chdir elsewhere is a site" c2 "$(s2 'terraform -chdir=/tmp/elsewhere apply tfplanA')" 1 "applies /tmp/elsewhere/tfplanA: a ci_key_rotation_gate runs on a different saved plan than the one this apply applies (a site by ruling 4"
swrow "R4-abschdir-root: an absolute -chdir ending in apps/web-platform/infra is this root" c2 "$(s2 'terraform -chdir=/home/runner/work/x/x/apps/web-platform/infra apply tfplanR')" 1 "applies apps/web-platform/infra/tfplanR:"
swrow "R4-globchdir: a globbed -chdir is a site" c2 "$(s2 'terraform -chdir=apps/*/infra apply tfplanG')" 1 "applies apps/*/infra/tfplanG: a ci_key_rotation_gate runs on a different saved plan than the one this apply applies (a site by ruling 4"
swrow "R4-varchdir: a -chdir through an unresolved variable is a site" c2 "$(s2 'terraform -chdir="$SOME_DIR" apply tfplanV')" 1 "applies \$SOME_DIR/tfplanV: a ci_key_rotation_gate runs on a different saved plan than the one this apply applies (a site by ruling 4"
swrow "R4-cdvar: a cd to an unresolved variable makes the step's applies sites" c2 "$(s2 'cd "$SOMEWHERE"' 'terraform apply tfplanW')" 1 "applies tfplanW: a ci_key_rotation_gate runs on a different saved plan than the one this apply applies (a site by ruling 4"
swrow "R4-condcd: a cd after || (not at a command position) makes the step's applies sites" c2 "$(s2 'true || cd apps/web-platform/infra' 'terraform apply tfplanC')" 1 "applies tfplanC: a ci_key_rotation_gate runs on a different saved plan than the one this apply applies (a site by ruling 4"
# Ruling 4 reversed (fix round 5, security P2): every apply is a site unless its directory is a listed other root and
# certain; a CDPATH, a symbolic link or a directory copy makes a listed root's name uncertain.
R4U="(a site by ruling 4: its directory is uncertain)"
R4D="a ci_key_rotation_gate runs on a different saved plan than the one this apply applies"
swrow "R4-cdpath: CDPATH turns cd infra in a listed root's parent into this root" c2 "$(s2 'wd=apps/keyward' 'export CDPATH=../web-platform' 'cd infra' 'terraform apply tfplanK')" 1 "applies apps/keyward/infra/tfplanK: ${R4D} ${R4U}"
swrow "R4-cdpath-env: a CDPATH in the step's env makes its applies sites" c2 "$(fxr "$APPLY_H" $'      - name: Apply2\n        working-directory: apps/keyward\n        env:\n          CDPATH: ../web-platform\n        run: |\n          cd infra\n          terraform apply tfplanK\n'"$APPLY_H")" 1 "applies apps/keyward/infra/tfplanK: ${R4D} ${R4U}"
swrow "R4-ln-cd: a symbolic link to this root under a listed root's name, then cd" c2 "$(s2 'rm -rf infra/github && ln -s ../apps/web-platform/infra infra/github' 'cd infra/github' 'terraform apply tfplanL')" 1 "applies infra/github/tfplanL: ${R4D} ${R4U}"
swrow "R4-ln-chdir: ln -sfn to this root under a listed root's name, then -chdir" c2 "$(s2 'ln -sfn "$PWD/apps/web-platform/infra" infra/github' 'terraform -chdir=infra/github apply tfplanL')" 1 "applies infra/github/tfplanL: ${R4D} ${R4U}"
swrow "R4-cpr: cp -r of this root over a listed root, then -chdir" c2 "$(s2 'cp -r apps/web-platform/infra/. infra/github/' 'terraform -chdir=infra/github apply tfplanC')" 1 "applies infra/github/tfplanC: ${R4D} ${R4U}"
swrow "R4-cpa: cp -a of this root over a listed root" c2 "$(s2 'cp -a apps/web-platform/infra/. infra/github/' 'terraform -chdir=infra/github apply tfplanC')" 1 "applies infra/github/tfplanC: ${R4D} ${R4U}"
swrow "R4-rsync: rsync of this root over a listed root" c2 "$(s2 'rsync -a apps/web-platform/infra/ infra/github/' 'terraform -chdir=infra/github apply tfplanC')" 1 "applies infra/github/tfplanC: ${R4D} ${R4U}"
swrow "R4-cpfile (must-PASS): a plain file cp leaves a listed root's apply certain (not a site)" c2 "$(s2 'cp README.md infra/github/' 'terraform -chdir=infra/github apply tfplan')" 0 "SITES=1 " "VIOLATION "
swrow "R4-listed (must-PASS): an apply of a listed other root (infra/github) is not a site" c2 "$(s2 'terraform -chdir=infra/github apply tfplan')" 0 "SITES=1 " "VIOLATION "
swrow "R4-unlisted: an apply of a directory that is no listed root (a module dir) is a site" c2 "$(s2 'terraform -chdir=apps/web-platform/infra/modules/git-data-userdata apply tfplanM')" 1 "applies apps/web-platform/infra/modules/git-data-userdata/tfplanM: ${R4D} (a site by ruling 4: apps/web-platform/infra/modules/git-data-userdata is not a listed other terraform root)"
# Roots and key roots (#13786, plan Guard 2). keyroots.py reads a sweep file's OTHER_ROOTS and KEY_ROOTS and a tree:
#   drift <sweep.py> <tree>  -> "ok", or "drift: ..." (the tree's backend roots minus ROOT_DIR != OTHER | KEY), or
#                               "overlap: ..." (a root in both lists). Equality, never a subset.
#   decl  <sweep.py> <tree>  -> "ok N", or "decl: ..." when the directories whose *.tf or *.tf.json declare
#                               tls_private_key.ci_ssh or doppler_secret.deploy_ssh_private_key are not exactly
#                               KEY_ROOTS | {ROOT_DIR}, or "floor: ..." when fewer than KEY_FLOOR declare (own dispatch:
#                               an empty scan is not a clean scan). KEY_FLOOR is 2 (the main root and ci-ssh-key-root);
#                               M4 lowers it to 1 when the main root's copy goes.
KEYROOTS="$WORK/keyroots.py"
cat > "$KEYROOTS" <<'PY'
import json, os, re, subprocess, sys
KEY_FLOOR = 2
mode, sweep, tree = sys.argv[1], sys.argv[2], sys.argv[3]
SKIP = (".git", "node_modules", ".terraform", ".worktrees")
def lst(m):
    r = subprocess.run([sys.executable, "-I", sweep, m, "-"], capture_output=True, text=True)
    if r.returncode != 0: print("unreadable: sweep %s rc=%d" % (m, r.returncode)); sys.exit(0)
    return set(x for x in r.stdout.split("\n") if x)
def walk():
    for d, dirs, fs in os.walk(tree):
        dirs[:] = [x for x in dirs if x not in SKIP]
        for f in fs:
            yield d, f
other, key = lst("roots"), lst("keyroots")
if mode == "drift":
    roots = set()
    for d, f in walk():
        if f.endswith(".tf") and re.search(r'^\s*backend\s+"', open(os.path.join(d, f), errors="replace").read(), re.M):
            roots.add(os.path.relpath(d, tree))
    roots.discard("apps/web-platform/infra")
    if other & key: print("overlap: %s" % ",".join(sorted(other & key))); sys.exit(0)
    union = other | key
    if roots != union:
        print("drift: tree-only=%s lists-only=%s" % (",".join(sorted(roots - union)) or "-", ",".join(sorted(union - roots)) or "-"))
        sys.exit(0)
    print("ok %d" % len(roots)); sys.exit(0)
HCL = re.compile(r'^\s*resource\s+"(tls_private_key"\s+"ci_ssh|doppler_secret"\s+"deploy_ssh_private_key)"', re.M)
def json_declares(doc):
    rs = doc.get("resource") if isinstance(doc, dict) else None
    for r in (rs if isinstance(rs, list) else [rs]):
        if not isinstance(r, dict): continue
        for ty, nm in (("tls_private_key", "ci_ssh"), ("doppler_secret", "deploy_ssh_private_key")):
            v = r.get(ty)
            for b in (v if isinstance(v, list) else [v]):
                if isinstance(b, dict) and nm in b: return True
    return False
found = set()
for d, f in walk():
    p = os.path.join(d, f)
    if f.endswith(".tf"):
        if HCL.search(open(p, errors="replace").read()): found.add(os.path.relpath(d, tree))
    elif f.endswith(".tf.json"):
        try: doc = json.load(open(p))
        except ValueError: print("decl: unparseable %s" % os.path.relpath(p, tree)); sys.exit(0)
        if json_declares(doc): found.add(os.path.relpath(d, tree))
want = key | {"apps/web-platform/infra"}
if len(found) < KEY_FLOOR: print("floor: %d declaring root(s), floor %d" % (len(found), KEY_FLOOR)); sys.exit(0)
if found != want:
    print("decl: declaring=%s want=%s" % (",".join(sorted(found)), ",".join(sorted(want)))); sys.exit(0)
print("ok %d" % len(found))
PY
krow() { # <label> <mode> <sweep.py> <tree> <want-prefix> [keyroots.py]
  local out
  cases=$((cases + 1))
  out="$(python3 -I "${6:-$KEYROOTS}" "$2" "$3" "$4" 2>&1)"
  if [[ "$out" == "$5"* ]]; then pass "$1"; else fail "$1 (want '$5...')" "$out"; fi
}
krow "R4-roots-drift: the tree's terraform roots with a backend, minus this root, equal OTHER_ROOTS | KEY_ROOTS, and the two lists are disjoint" drift "$SWEEP" "$ROOT" "ok "
krow "K1-keyroots-declared: the roots declaring tls_private_key.ci_ssh or doppler_secret.deploy_ssh_private_key (*.tf and *.tf.json) are exactly KEY_ROOTS plus this root (floor 2)" decl "$SWEEP" "$ROOT" "ok "
cases=$((cases + 1))
if grep -qE '^resource "tls_private_key" "ci_ssh" \{$' "$ROOT/apps/web-platform/infra/ci-ssh-key-root/key.tf" \
   && grep -qE '^resource "doppler_secret" "deploy_ssh_private_key" \{$' "$ROOT/apps/web-platform/infra/ci-ssh-key-root/key.tf" \
   && [[ "${JUMP_GATE_CI_KEY_ADDR:-}" == tls_private_key.ci_ssh && "${JUMP_GATE_CI_SECRET_ADDR:-}" == doppler_secret.deploy_ssh_private_key ]]; then
  pass "K2-name-pin: ci-ssh-key-root/key.tf declares the gate's JUMP_GATE_CI_KEY_ADDR and JUMP_GATE_CI_SECRET_ADDR by the same names (A3 pins the main root)"
else
  fail "K2-name-pin: ci-ssh-key-root/key.tf must declare resource \"tls_private_key\" \"ci_ssh\" and resource \"doppler_secret\" \"deploy_ssh_private_key\", the names the gate matches"
fi
# Guard 2 mutation rows. sweepmut <python edit of s> copies the sweep with one edit (which must land). Its own mktemp
# directory, never fxdir: fxdir's counter does not survive the $( ) subshell, so the next fixture row would reuse (and
# inherit) whatever was left in the directory.
sweepmut() {
  local d; d="$(mktemp -d "$WORK/g2sw.XXXXXXXX")" || harness "mktemp"
  python3 -I - "$SWEEP" "$d/sweep.py" "$1" <<'PY' || harness "sweep edit did not land: $1"
import sys
src, dst, code = sys.argv[1:4]
s = open(src).read(); before = s
exec(code)
if s == before: sys.exit(1)
open(dst, "w").write(s)
PY
  printf '%s' "$d/sweep.py"
}
krow "G2-1: ci-ssh-key-root added to OTHER_ROOTS too reds the drift row (disjointness)" drift \
  "$(sweepmut 's = s.replace("    \"infra/rundevoo-run\",\n])", "    \"infra/rundevoo-run\",\n    \"apps/web-platform/infra/ci-ssh-key-root\",\n])", 1)')" "$ROOT" "overlap: apps/web-platform/infra/ci-ssh-key-root"
SW_NOKEY="$(sweepmut 's = s.replace("    \"apps/web-platform/infra/ci-ssh-key-root\",\n])", "])", 1)')"
krow "G2-2: ci-ssh-key-root removed from KEY_ROOTS reds the drift row (tree == OTHER | KEY)" drift "$SW_NOKEY" "$ROOT" "drift: tree-only=apps/web-platform/infra/ci-ssh-key-root"
KR_SUBSET="$WORK/keyroots-subset.py"
python3 -I - "$KEYROOTS" "$KR_SUBSET" <<'PY' || harness "keyroots subset edit did not land"
import sys
s = open(sys.argv[1]).read(); t = s.replace("    if roots != union:", "    if not union.issubset(roots):", 1)
if t == s: sys.exit(1)
open(sys.argv[2], "w").write(t)
PY
krow "G2-2-harness: with the drift comparison weakened to issubset, KEY_ROOTS without ci-ssh-key-root still reds through the declaration row" decl "$SW_NOKEY" "$ROOT" "decl: declaring=apps/web-platform/infra,apps/web-platform/infra/ci-ssh-key-root" "$KR_SUBSET"
# A synthesized tree (cq-test-fixtures-synthesized-only): the main root and ci-ssh-key-root declaring the key, each with
# a backend, plus every OTHER_ROOTS directory with a backend so the drift row has a whole tree to compare.
KT="$WORK/ktree"
mkdir -p "$KT/apps/web-platform/infra/ci-ssh-key-root"
printf 'terraform {\n  backend "s3" {}\n}\nresource "tls_private_key" "ci_ssh" {\n  algorithm = "ED25519"\n}\n' > "$KT/apps/web-platform/infra/main.tf"
printf 'terraform {\n  backend "s3" {}\n}\nresource "doppler_secret" "deploy_ssh_private_key" {\n  name = "X"\n}\n' > "$KT/apps/web-platform/infra/ci-ssh-key-root/main.tf"
while IFS= read -r r; do mkdir -p "$KT/$r"; printf 'terraform {\n  backend "s3" {}\n}\n' > "$KT/$r/main.tf"; done < <(python3 -I "$SWEEP" roots -)
krow "G2-3-control (must-PASS): the synthesized tree with only the two key roots declaring passes" decl "$SWEEP" "$KT" "ok 2"
printf 'resource "tls_private_key" "ci_ssh" {\n  algorithm = "ED25519"\n}\n' > "$KT/apps/keyward/infra/extra.tf"
krow "G2-3-tf: tls_private_key.ci_ssh declared in a second root listed in OTHER_ROOTS (extra.tf) reds the declaration row" decl "$SWEEP" "$KT" "decl: declaring=apps/keyward/infra,"
rm -f "$KT/apps/keyward/infra/extra.tf"
printf '{"resource": {"tls_private_key": {"ci_ssh": {"algorithm": "ED25519"}}}}\n' > "$KT/apps/keyward/infra/extra.tf.json"
krow "G2-3-json: the same declaration as extra.tf.json reds the declaration row" decl "$SWEEP" "$KT" "decl: declaring=apps/keyward/infra,"
rm -f "$KT/apps/keyward/infra/extra.tf.json"
KR_EMPTY="$WORK/keyroots-empty.py"
python3 -I - "$KEYROOTS" "$KR_EMPTY" <<'PY' || harness "keyroots empty edit did not land"
import sys
s = open(sys.argv[1]).read(); t = s.replace("want = key | {", "found = set()\nwant = key | {", 1)
if t == s: sys.exit(1)
open(sys.argv[2], "w").write(t)
PY
krow "G2-5: a declaration scan that returns the empty set reds on its floor (own dispatch)" decl "$SWEEP" "$ROOT" "floor: 0 declaring root(s), floor 2" "$KR_EMPTY"
mkdir -p "$KT/apps/newthing/infra"; printf 'terraform {\n  backend "s3" {}\n}\n' > "$KT/apps/newthing/infra/main.tf"
krow "G2-mustpass: an unrelated new root with a backend, added to OTHER_ROOTS, passes the drift row" drift \
  "$(sweepmut 's = s.replace("    \"infra/rundevoo-run\",\n])", "    \"infra/rundevoo-run\",\n    \"apps/newthing/infra\",\n])", 1)')" "$KT" "ok "
krmut() { # <python edit of s over a copy of apply-ci-ssh-key-root.yml> -> dir (its own mktemp dir, as sweepmut's)
  local d; d="$(mktemp -d "$WORK/g2wf.XXXXXXXX")" || harness "mktemp"
  cp "$WFDIR/apply-ci-ssh-key-root.yml" "$d/" || harness "copy apply-ci-ssh-key-root.yml"
  python3 -I - "$d/apply-ci-ssh-key-root.yml" "$1" <<'PY' || harness "key-root workflow edit did not land: $1"
import sys
p, code = sys.argv[1], sys.argv[2]
s = open(p).read(); before = s
exec(code)
if s == before: sys.exit(1)
open(p, "w").write(s)
PY
  printf '%s' "$d"
}
swrow "G2-4: apply-ci-ssh-key-root.yml without its gate line reds (the key root's apply is a site, never exempt)" c2 "$(krmut 'import re; s = re.sub(r"\n *ci_key_rotation_gate \"\$RUNNER_TEMP/tfplan\" \|\| exit 1", "", s, count=1)')" 1 "apply-ci-ssh-key-root.yml job=apply"
swrow "R4-plaincd (must-PASS): a plain relative cd into another root is tracked, not a site" c2 "$(s2 'cd apps/web-platform/infra/sentry' 'terraform apply tfplan')" 0 "SITES=1 " "VIOLATION "
# Ruling 6 (fix round 5, security P2): shell quote removal on the command word and the subcommand.
R6W='wd=${{ env.INFRA_DIR }}'
R6Q="read only after quote removal ("
swrow "R6-dq: terraform \"apply\"" c2 "$(s2 "$R6W" 'terraform "apply" -auto-approve')" 1 "${R6Q}terraform \"apply\" -auto-approve); spell it unquoted"
swrow "R6-sq: terraform 'apply'" c2 "$(s2 "$R6W" "terraform 'apply' -auto-approve")" 1 "${R6Q}terraform 'apply' -auto-approve)"
swrow "R6-bs: terraform \\apply" c2 "$(s2 "$R6W" 'terraform \apply -auto-approve')" 1 "${R6Q}terraform \\apply -auto-approve)"
swrow "R6-concat: terraform ap\"\"ply" c2 "$(s2 "$R6W" 'terraform ap""ply -auto-approve')" 1 "${R6Q}terraform ap\"\"ply -auto-approve)"
swrow "R6-qword: \"terraform\" apply" c2 "$(s2 "$R6W" '"terraform" apply -auto-approve')" 1 "${R6Q}\"terraform\" apply -auto-approve)"
swrow "R6-chdir: terraform -chdir=. \"apply\" in this root" c2 "$(s2 "$R6W" 'terraform -chdir=. "apply" -auto-approve')" 1 "${R6Q}terraform -chdir=. \"apply\" -auto-approve)"
swrow "R6-tofu: tofu ap\\ply" c2 "$(s2 "$R6W" 'tofu ap\ply -auto-approve')" 1 "${R6Q}tofu ap\\ply -auto-approve)"
swrow "R6-evalq: bash -c 'terraform \"apply\"' (a quoted word read again)" c2 "$(s2 "$R6W" "bash -c 'terraform \"apply\" -auto-approve'")" 1 "${R6Q}bash -c 'terraform \"apply\" -auto-approve')"
swrow "R6-subst: echo \"\$(terraform \"apply\")\" (a substitution body read on its own)" c2 "$(s2 "$R6W" 'echo "$(terraform "apply" -auto-approve)"')" 1 "${R6Q}terraform \"apply\" -auto-approve)"
swrow "R6-heredoc: terraform \"apply\" in a heredoc fed to bash" c2 "$(s2 "$R6W" "bash <<'EOS'" 'terraform "apply" -auto-approve' 'EOS')" 1 "${R6Q}heredoc: terraform \"apply\" -auto-approve)"
swrow "R6-dread: doppler-read.sh tfapply \"apply\"" c2 "$(s2 'bash "${GITHUB_WORKSPACE}/scripts/lib/doppler-read.sh" tfapply "apply" tfplan')" 1 "${R6Q}bash \"scripts/lib/doppler-read.sh\" tfapply \"apply\" tfplan)"
swrow "R6-computed: terraform \"\$SUB\" (a computed subcommand) is an unreadable apply" c2 "$(s2 "$R6W" 'terraform "$SUB" tfplan')" 1 "${R6Q}terraform \"\$SUB\" tfplan)"
swrow "R6-ansic: terraform \$'apply' (ANSI-C quoting) is an unreadable apply" c2 "$(s2 "$R6W" "terraform \$'apply' -auto-approve")" 1 "${R6Q}ansi-c or locale quoting: terraform \$'apply' -auto-approve)"
swrow "R6-unsplit: a command naming terraform that shlex cannot split is an unreadable apply" c2 "$(s2 "$R6W" 'terraform ap"ply')" 1 "${R6Q}unsplittable: terraform ap\"ply)"
swrow "R6-msg (must-PASS): an echo naming \"terraform\" 'apply' stays a message" c2 "$(s2 "$R6W" 'echo "::notice::run" "terraform" '"'apply'"' "by hand"' '{ echo "terraform" '"'apply'"' "is the lever, web-2'"'"'s too"; }')" 0 "SITES=1 " "VIOLATION "
swrow "R5-python: a shell: python step naming terraform is a violation" c2 "$(fxr "$APPLY_H" $'      - name: Apply2\n        shell: python\n        run: print("terraform")\n'"$APPLY_H")" 1 "names terraform or tofu; this sweep reads only bash or sh (ruling 5)"
swrow "R5-default: a job whose defaults.run.shell is pwsh reds its terraform steps" c2 "$(fxr $'    runs-on: ubuntu-24.04\n    steps:\n' $'    runs-on: ubuntu-24.04\n    defaults:\n      run:\n        shell: pwsh\n    steps:\n')" 1 "a step whose shell is 'pwsh' names terraform"

# R3 residuals closed in #13764 (G1-G6, CTO Ruling T3).
echo "Sweep R3 residuals closed (#13764 G1-G6)"
s_xstep() { # <prep-run-lines...>: insert Prep step followed by an OTHER_ROOTS apply step before Apply
  local l body=""
  for l in "$@"; do body+="          ${l}"$'\n'; done
  fxr "$APPLY_H" "      - name: Prep"$'\n'"        run: |"$'\n'"${body}      - name: OtherApply"$'\n'"        run: terraform -chdir=infra/github apply tfplanO"$'\n'"${APPLY_H}"
}
# G1: redirection before apply (attached, spaced, quoted, no-space, option-attached) + message control.
swrow "R3-G1-attached: terraform 2>/dev/null apply is an unread apply" c2 "$(s2 "$R6W" 'terraform 2>/dev/null apply tfplanG1')" 1 "cannot read"
swrow "R3-G1-spaced: terraform 2> /dev/null -chdir=... apply is an unread apply" c2 "$(s2 'terraform 2> /dev/null -chdir=apps/web-platform/infra apply tfplanG1')" 1 "cannot read"
swrow "R3-G1-quoted: terraform 2>/dev/null \"apply\" is caught after quote removal" c2 "$(s2 "$R6W" 'terraform 2>/dev/null "apply" tfplanG1')" 1 "${R6Q}terraform 2>/dev/null \"apply\" tfplanG1)"
swrow "R3-G1-nospace: terraform>/dev/null apply is an unread apply" c2 "$(s2 "$R6W" 'terraform>/dev/null apply tfplanG1')" 1 "cannot read"
swrow "R3-G1-nospace-quoted: terraform>/dev/null \"apply\" pins TF_REDIR_RE in deq_applies" c2 "$(s2 "$R6W" 'terraform>/dev/null "apply" tfplanG1')" 1 "${R6Q}terraform>/dev/null \"apply\" tfplanG1)"
swrow "R3-G1-spaced-quoted: terraform 2> /dev/null \"apply\" pins REDIR_OP_RE in deq_applies" c2 "$(s2 "$R6W" 'terraform 2> /dev/null "apply" tfplanG1')" 1 "${R6Q}terraform 2> /dev/null \"apply\" tfplanG1)"
swrow "R3-G1-opt-redir: terraform -chdir=...>/dev/null \"apply\" with space after > is caught" c2 "$(s2 'terraform -chdir=apps/web-platform/infra> /dev/null "apply" tfplanG1')" 1 "${R6Q}terraform -chdir=apps/web-platform/infra> /dev/null \"apply\" tfplanG1)"
swrow "R3-G1-apply-redir: terraform \"apply\">/dev/null tfplan is caught after quote removal" c2 "$(s2 "$R6W" 'terraform "apply">/dev/null tfplanG1')" 1 "${R6Q}terraform \"apply\">/dev/null tfplanG1)"
swrow "R3-G1-apply-redir-fd: terraform \"apply\"2>/dev/null tfplan is caught after quote removal" c2 "$(s2 "$R6W" 'terraform "apply"2>/dev/null tfplanG1')" 1 "${R6Q}terraform \"apply\"2>/dev/null tfplanG1)"
swrow "R3-G1-msg (must-PASS): echo naming terraform 2>/dev/null apply stays a message" c2 "$(s2 "$R6W" 'echo "run terraform 2>/dev/null apply tfplan by hand"')" 0 "SITES=1 " "VIOLATION "
# G2: \<newline> inside a word, odd/even trailing backslash parity, comments before continuation, trailing space after \.
swrow "R3-G2-split-sub: terraform ap\\<newline>ply joins without space and is caught as a site" c2 "$(s2 "$R6W" $'terraform ap\\' 'ply tfplanG2')" 1 "applies apps/web-platform/infra/tfplanG2:"
swrow "R3-G2-split-cmd: terra\\<newline>form apply joins without space and is caught as a site" c2 "$(s2 "$R6W" $'terra\\' 'form apply tfplanG2')" 1 "applies apps/web-platform/infra/tfplanG2:"
swrow "R3-G2-triple-bs: odd trailing backslashes (\\\\\\) continue the logical line" c2 "$(s2 "$R6W" $'echo "\\\\\\' '" && terraform apply tfplanG2')" 1 "applies apps/web-platform/infra/tfplanG2:"
swrow "R3-G2-even-bs: even trailing backslashes (\\\\) end the line so a following apply is caught" c2 "$(s2 "$R6W" $'echo ok\\\\' 'terraform apply tfplanG2')" 1 "applies apps/web-platform/infra/tfplanG2:"
swrow "R3-G2-comment-bs: a # comment ending in \\ does not continue and swallow a following apply" c2 "$(s2 "$R6W" $'# harmless comment \\' 'terraform apply tfplanG2')" 1 "applies apps/web-platform/infra/tfplanG2:"
swrow "R3-G2-trailing-space-bs: \\ followed by a trailing space does not continue and swallow a following apply" c2 "$(s2 "$R6W" $'echo ok\\ ' 'terraform apply tfplanG2')" 1 "applies apps/web-platform/infra/tfplanG2:"
# G3: cross-step Ruling 4 uncertainty (CTO Ruling T3) + read-only git / safe rm controls.
swrow "R3-G3-cdpath-env: step 1 writing CDPATH to GITHUB_ENV makes step 2 other-root apply uncertain" c2 "$(s_xstep 'echo "CDPATH=../web-platform" >> "$GITHUB_ENV"')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-cdpath-quoted: step 1 spelling CDP\"\"ATH makes step 2 other-root apply uncertain" c2 "$(s_xstep 'export CDP""ATH=../web-platform')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-heredoc-cdpath: step 1 heredoc writing CDPATH to GITHUB_ENV makes step 2 other-root apply uncertain" c2 "$(s_xstep 'cat <<EOF >> "$GITHUB_ENV"' 'CDPATH=../web-platform' 'EOF')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-bashenv: step 1 writing BASH_ENV to GITHUB_ENV makes step 2 other-root apply uncertain" c2 "$(s_xstep 'echo "BASH_ENV=/tmp/hook.sh" >> "$GITHUB_ENV"')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-bashenv-senv: step 1 BASH_ENV in step env makes step 2 other-root apply uncertain" c2 "$(fxr "$APPLY_H" $'      - name: Prep\n        env:\n          BASH_ENV: /tmp/hook.sh\n        run: "true"\n      - name: OtherApply\n        run: terraform -chdir=infra/github apply tfplanO\n'"$APPLY_H")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-ln-abbr: step 1 ln --sym (GNU prefix) makes step 2 other-root apply uncertain" c2 "$(s_xstep 'ln --sym ../apps/web-platform/infra infra/github')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-cp-abbr: step 1 cp --rec (GNU prefix) makes step 2 other-root apply uncertain" c2 "$(s_xstep 'cp --rec apps/web-platform/infra/. infra/github/')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-cp-sym: step 1 cp -s makes step 2 other-root apply uncertain" c2 "$(s_xstep 'cp -s apps/web-platform/infra/main.tf infra/github/')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-mv: step 1 mv makes step 2 other-root apply uncertain" c2 "$(s_xstep 'mv apps/web-platform/infra infra/github')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-tar: step 1 tar makes step 2 other-root apply uncertain" c2 "$(s_xstep 'tar xf bundle.tar')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-command-p: step 1 command -p ln -s makes step 2 other-root apply uncertain" c2 "$(s_xstep 'command -p ln -s ../apps/web-platform/infra infra/github')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-time-p: step 1 time -p cp -r makes step 2 other-root apply uncertain" c2 "$(s_xstep 'time -p cp -r apps/web-platform/infra infra/github')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-exec-a: step 1 exec -a foo ln -s makes step 2 other-root apply uncertain" c2 "$(s_xstep 'exec -a foo ln -s ../apps/web-platform/infra infra/github')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-sudo-g: step 1 sudo -g root ln -s makes step 2 other-root apply uncertain" c2 "$(s_xstep 'sudo -g root ln -s ../apps/web-platform/infra infra/github')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-sudo-n: step 1 sudo -n mv makes step 2 other-root apply uncertain" c2 "$(s_xstep 'sudo -n mv apps/web-platform/infra infra/github')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-sudo-k: step 1 sudo -k ln -s makes step 2 other-root apply uncertain" c2 "$(s_xstep 'sudo -k ln -s ../apps/web-platform/infra infra/github')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-env-S: step 1 env -S mv makes step 2 other-root apply uncertain" c2 "$(s_xstep "env -S 'mv apps/web-platform/infra infra/github'")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-timeout-sig: step 1 timeout --signal TERM 5 ln -s makes step 2 other-root apply uncertain" c2 "$(s_xstep 'timeout --signal TERM 5 ln -s ../apps/web-platform/infra infra/github')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-xargs: step 1 xargs -I{} ln -s makes step 2 other-root apply uncertain" c2 "$(s_xstep "printf '%s\\n' infra/github | xargs -I{} ln -s ../apps/web-platform/infra {}")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-xargs-l: step 1 xargs -l ln -s (optional-arg flag) makes step 2 other-root apply uncertain" c2 "$(s_xstep "printf '%s\\n' infra/github | xargs -l ln -s ../apps/web-platform/infra")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-env-blocksig: step 1 env --block-signal ln -s (optional-arg flag) makes step 2 other-root apply uncertain" c2 "$(s_xstep 'env --block-signal ln -s ../apps/web-platform/infra infra/github')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-find-exec: step 1 find -exec cp -r makes step 2 other-root apply uncertain" c2 "$(s_xstep 'find apps/web-platform/infra -maxdepth 0 -exec cp -r {} infra/github \;')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-case: step 1 case x in x) ln -s makes step 2 other-root apply uncertain" c2 "$(s_xstep 'case x in x) ln -s ../apps/web-platform/infra infra/github;; esac')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-bash-ec: step 1 bash -ec ln -s makes step 2 other-root apply uncertain" c2 "$(s_xstep "bash -ec 'rm -rf infra/github && ln -s ../apps/web-platform/infra infra/github'")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-bash-lc: step 1 bash -lc mv makes step 2 other-root apply uncertain" c2 "$(s_xstep "bash -lc 'mv apps/web-platform/infra infra/github'")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-bash-O: step 1 bash -O extglob -c ln -s makes step 2 other-root apply uncertain" c2 "$(s_xstep "bash -O extglob -c 'ln -s ../apps/web-platform/infra infra/github'")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-bash-rcfile: step 1 bash --rcfile /dev/null -c ln -s makes step 2 other-root apply uncertain" c2 "$(s_xstep "bash --rcfile /dev/null -c 'ln -s ../apps/web-platform/infra infra/github'")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-bash-oe: step 1 bash -oe pipefail -c ln -s makes step 2 other-root apply uncertain" c2 "$(s_xstep "bash -oe pipefail -c 'ln -s ../apps/web-platform/infra infra/github'")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-su-s: step 1 su -s /bin/bash -c ln -s makes step 2 other-root apply uncertain" c2 "$(s_xstep "su -s /bin/bash -c 'ln -s ../apps/web-platform/infra infra/github'")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-eval: step 1 eval ln -s makes step 2 other-root apply uncertain" c2 "$(s_xstep "eval 'ln -s ../apps/web-platform/infra infra/github'")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-git-pull: step 1 git pull (non-read-only) makes step 2 other-root apply uncertain" c2 "$(s_xstep 'git pull --ff-only')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-git-alias: step 1 git -c alias.status=... makes step 2 other-root apply uncertain" c2 "$(s_xstep "git -c alias.status='!ln -s a b' status")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-git-fsmonitor: step 1 git -c core.fsmonitor=... makes step 2 other-root apply uncertain" c2 "$(s_xstep "git -c core.fsmonitor='ln -s a b' status")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-git-execpath: step 1 git --exec-path=... makes step 2 other-root apply uncertain" c2 "$(s_xstep 'git --exec-path=/tmp status')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-git-extdiff: step 1 GIT_EXTERNAL_DIFF=... git diff makes step 2 other-root apply uncertain" c2 "$(s_xstep "GIT_EXTERNAL_DIFF='ln -s a b' git diff")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-git-cfgcount: step 1 GIT_CONFIG_COUNT=1 ... git status makes step 2 other-root apply uncertain" c2 "$(s_xstep "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.fsmonitor GIT_CONFIG_VALUE_0='ln -s a b' git status")" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-git-computed: step 1 git \"\$SUB\" makes step 2 other-root apply uncertain" c2 "$(s_xstep 'git "$SUB"')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-rm-outside: step 1 rm outside /tmp or RUNNER_TEMP makes step 2 other-root apply uncertain" c2 "$(s_xstep 'rm -rf infra/github')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-rm-traversal: step 1 rm /tmp/../infra/github fails path traversal check" c2 "$(s_xstep 'rm -f /tmp/../infra/github')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-rm-glob: step 1 rm /tmp/* fails glob check" c2 "$(s_xstep 'rm -f /tmp/*')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-rm-empty: step 1 rm -f with 0 target args fails closed" c2 "$(s_xstep 'rm -f')" 1 "applies infra/github/tfplanO: ${R4D} ${R4U}"
swrow "R3-G3-ro-git (must-PASS): step 1 read-only git (past -C) keeps step 2 other-root apply certain" c2 "$(s_xstep 'git -C "${GITHUB_WORKSPACE}" merge-base --is-ancestor a b' 'git fetch --no-tags --depth=1 origin main' 'git diff --quiet FETCH_HEAD')" 0 "SITES=1 " "VIOLATION "
swrow "R3-G3-safe-rm (must-PASS): step 1 literal /tmp and RUNNER_TEMP rm keeps step 2 other-root apply certain" c2 "$(s_xstep 'rm -f /tmp/sentry-plan.out "$RUNNER_TEMP/tfplan" "${RUNNER_TEMP}/post.json"')" 0 "SITES=1 " "VIOLATION "
# G4: eval nested quoting without whitespace + compound command inside bash -c + message control.
swrow "R3-G4-eval-dq: eval terraform '\"apply\"' is caught after quote removal" c2 "$(s2 "$R6W" 'eval terraform '\''"apply"'\'' tfplan')" 1 "${R6Q}eval terraform '\"apply\"' tfplan)"
swrow "R3-G4-eval-sq: eval terraform \"'apply'\" is caught after quote removal" c2 "$(s2 "$R6W" 'eval terraform "'"'apply'"'" tfplan')" 1 "${R6Q}eval terraform \"'apply'\" tfplan)"
swrow "R3-G4-bashc-compound: bash -c 'true;terraform \"apply\"' splits compound command and catches apply" c2 "$(s2 "$R6W" "bash -c 'true;terraform \"apply\" -auto-approve tfplan'")" 1 "${R6Q}bash -c 'true;terraform \"apply\" -auto-approve tfplan')"
swrow "R3-G4-eval-msg (must-PASS): echo naming eval terraform \"apply\" stays a message" c2 "$(s2 "$R6W" 'echo '\''run eval terraform "apply" tfplan'\''')" 0 "SITES=1 " "VIOLATION "
# G5: computed subcommand behind a wrapper + non-command argument control + message control.
swrow "R3-G5-nice: nice terraform \"\${SUB:-apply}\" is caught" c2 "$(s2 "$R6W" 'nice terraform "${SUB:-apply}" tfplan')" 1 "${R6Q}nice terraform \"\${SUB:-apply}\" tfplan)"
swrow "R3-G5-tofu-wrap: nice -n 5 tofu \"\$CMD\" is caught" c2 "$(s2 "$R6W" 'nice -n 5 tofu "$CMD" tfplan')" 1 "${R6Q}nice -n 5 tofu \"\$CMD\" tfplan)"
swrow "R3-G5-xargs-l-tf: xargs -l terraform \"apply\" (optional-arg flag) is caught" c2 "$(s2 "$R6W" "printf '%s\\n' tfplan | xargs -l terraform \"apply\"")" 1 "${R6Q}xargs -l terraform \"apply\")"
swrow "R3-G5-env-blocksig-tf: env --block-signal terraform \"apply\" (optional-arg flag) is caught" c2 "$(s2 "$R6W" 'env --block-signal terraform "apply" tfplan')" 1 "${R6Q}env --block-signal terraform \"apply\" tfplan)"
swrow "R3-G5-noncmd-arg (must-PASS): grep terraform \"\$LOGFILE\" is not a terraform command" c2 "$(s2 "$R6W" 'grep terraform "$LOGFILE"')" 0 "SITES=1 " "VIOLATION "
swrow "R3-G5-msg (must-PASS): echo naming nice terraform \"\${SUB:-apply}\" stays a message" c2 "$(s2 "$R6W" 'echo '\''nice terraform "${SUB:-apply}"'\''')" 0 "SITES=1 " "VIOLATION "
# G6: terraform${IFS}apply / expansion-prefixed or -suffixed command word + benign prefix control.
swrow "R3-G6-ifs: terraform\${IFS}apply is caught" c2 "$(s2 "$R6W" 'terraform${IFS}apply tfplan')" 1 "${R6Q}terraform\${IFS}apply tfplan)"
swrow "R3-G6-prefix-ifs: \${EMPTY:-}terraform\${IFS}apply is caught" c2 "$(s2 "$R6W" '${EMPTY:-}terraform${IFS}apply -auto-approve tfplan')" 1 "${R6Q}\${EMPTY:-}terraform\${IFS}apply -auto-approve tfplan)"
swrow "R3-G6-bashc-ifs: bash -c 'terraform\${IFS}apply' is caught" c2 "$(s2 "$R6W" "bash -c 'terraform\${IFS}apply'")" 1 "${R6Q}bash -c 'terraform\${IFS}apply')"
swrow "R3-G6-bashc-prefix-ifs: bash -c '\${EMPTY:-}terraform\${IFS}apply' is caught" c2 "$(s2 "$R6W" "bash -c '\${EMPTY:-}terraform\${IFS}apply'")" 1 "${R6Q}bash -c '\${EMPTY:-}terraform\${IFS}apply')"
swrow "R3-G6-tofu-ifs: /usr/local/bin/tofu\$IFS\"apply\" is caught" c2 "$(s2 "$R6W" '/usr/local/bin/tofu$IFS"apply"')" 1 "${R6Q}/usr/local/bin/tofu\$IFS\"apply\")"
swrow "R3-G6-subst-sep: terraform\$(printf ' ')apply is caught" c2 "$(s2 "$R6W" "terraform\$(printf ' ')apply tfplan")" 1 "${R6Q}terraform_S_apply tfplan)"
swrow "R3-G6-benign (must-PASS): terraform-docs and terraform_data are not expansion-suffixed applies" c2 "$(s2 "$R6W" 'terraform-docs markdown . && echo "terraform_data.root_authorized_keys"')" 0 "SITES=1 " "VIOLATION "

echo "Sweep (1) DR-1: the synthetic matrix"
DR_SRC=$'          source "${GITHUB_WORKSPACE}/tests/scripts/lib/bastion-host-replace-gate.sh"\n'
DR_OK=("$SRC_GATE" "${DR_SRC}"$'          bastion_replace_jump_refusal "$EXPECTED_ID" || exit 1\n')
swrow "SW-dr1-canon: a workflow that sources the replace gate and calls DR-1 before its apply passes" dr1 "$(fxr "${DR_OK[@]}")" 0 "MARKED synth.yml" "VIOLATION "
swrow "G4-5: a second workflow with -replace='hcloud_server.bastion' and no DR-1 call" dr1 "$(fxr "-target=cloudflare_load_balancer_monitor.web 2>&1" "-replace='hcloud_server.bastion' 2>&1")" 1 "no blocking bastion_replace_jump_refusal"
swrow "G4-5b: -replace=tls_private_key.bastion_host_ssh with no DR-1 call" dr1 "$(fxr "-target=cloudflare_load_balancer_monitor.web 2>&1" "-replace=tls_private_key.bastion_host_ssh 2>&1")" 1 "no blocking bastion_replace_jump_refusal"
swrow "G4-5c: sourcing bastion-host-replace-gate.sh with no DR-1 call" dr1 "$(fxr "$SRC_GATE" "$DR_SRC")" 1 "no blocking bastion_replace_jump_refusal"
swrow "G4-4: reorder, the DR-1 step moved after the apply step" dr1 "$(fxr "${DR_OK[@]}" "$APPLY_BLOCK" "" "$GATE_H" "${APPLY_BLOCK}${GATE_H}")" 1 "no blocking bastion_replace_jump_refusal"
swrow "DR-gateif (fix round 2): a DR-1 step with an if: the apply does not share can be skipped" dr1 "$(fxr "${DR_OK[@]}" "$GATE_H" "${GATE_H}"$'        if: inputs.go == \'yes\'\n')" 1 "no blocking bastion_replace_jump_refusal"
swrow "DR-always (fix round 2): an apply under if: always() runs past a refusing DR-1" dr1 "$(fxr "${DR_OK[@]}" "$APPLY_H" "${APPLY_H}"$'        if: always()\n')" 1 "runs after a failure"
swrow "DR-unblocked: a bare DR-1 call is not blocking" dr1 "$(fxr "$SRC_GATE" "${DR_SRC}"$'          bastion_replace_jump_refusal "$EXPECTED_ID"\n')" 1 "no blocking bastion_replace_jump_refusal"
swrow "DR-comment: a comment naming the gate file does not mark a workflow" dr1 "$(fxr $'          set -euo pipefail\n' $'          set -euo pipefail\n          # see tests/scripts/lib/bastion-host-replace-gate.sh\n')" 0 "MARKED=0 " "VIOLATION "
swrow "DR-eqfalse (ruling 1): a DR-1 step skipped while the apply's if: (dep) == false holds" dr1 "$(fxr "${DR_OK[@]}" "$GATE_H" "$GATEDEP_H" "$APPLY_H" "${APPLY_H}"$'        if: "(steps.gate.outcome == \'success\') == false"\n')" 1 "no blocking bastion_replace_jump_refusal"
swrow "DR-dep (ruling 1, must-PASS): an apply whose if: requires the DR-1 step's success" dr1 "$(fxr "${DR_OK[@]}" "$GATE_H" "$GATEDEP_H" "$APPLY_H" "${APPLY_H}"$'        if: steps.gate.outcome == \'success\'\n')" 0 "MARKED synth.yml" "VIOLATION "
swrow "DR-ci-always (fix round 5): an apply under if: \${{ Always() }} runs past a refusing DR-1" dr1 "$(fxr "${DR_OK[@]}" "$APPLY_H" "${APPLY_H}"$'        if: ${{ Always() }}\n')" 1 "an if: calling a status function, ruling 2"
swrow "DR-notsuccess (ruling 2): an apply under if: !success() runs past a refusing DR-1" dr1 "$(fxr "${DR_OK[@]}" "$APPLY_H" "${APPLY_H}"$'        if: "!success()"\n')" 1 "an if: calling a status function, ruling 2"

echo "Sweep (1) DR-1 over the REAL bastion-host-replace.yml, mutated"
wfmut() { # <python edit of s over a copy of bastion-host-replace.yml> -> dir
  local d; d="$(fxdir)"
  cp "$WFDIR/bastion-host-replace.yml" "$d/" || harness "copy"
  python3 -I - "$d/bastion-host-replace.yml" "$1" <<'PY' || harness "real-workflow edit did not land: $1"
import sys
p, code = sys.argv[1], sys.argv[2]
s = open(p).read(); before = s; n = 0
exec(code)
if n < 1 or s == before: sys.exit(1)
open(p, "w").write(s)
PY
  printf '%s' "$d"
}
swrow "DR-real-drop: bastion-host-replace.yml with every DR-1 call removed reds" dr1 "$(wfmut 'import re; s, n = re.subn(r"bastion_replace_jump_refusal ", "true ", s)')" 1 "bastion-host-replace.yml job=bastion_host_replace"
swrow "DR-real-after: the DR-1 calls renamed so only a call AFTER the apply remains reds" dr1 "$(wfmut 'import re; s, n = re.subn(r"bastion_replace_jump_refusal ", "true ", s); s = s.replace("          echo \"replace applied.", "          bastion_replace_jump_refusal \"$EXPECTED_ID\" || exit 1\n          echo \"replace applied.", 1)')" 1 "bastion-host-replace.yml job=bastion_host_replace"
swrow "C2-real-drop: bastion-host-replace.yml without its C2 call reds" c2 "$(wfmut 'import re; s, n = re.subn(r"ci_key_rotation_gate ", "true ", s)')" 1 "bastion-host-replace.yml job=bastion_host_replace"
swrow "C2-real-nobound (fix round 4): bastion-host-replace.yml without its bound line reds" c2 "$(wfmut 'import re; s, n = re.subn(r"\n *ci_key_rotation_bound \"\$PLAN_DIR/tfplan\" \|\| exit 1", "", s)')" 1 "binds it"
swrow "C2-real-noguard (#13894 ruling E): bastion-host-replace.yml without its F8 plan guard reds" c2 "$(wfmut 'import re; s, n = re.subn(r"\n *bastion_connector_guard_plan \"\$PLAN_DIR/tfplan\" \|\| exit 1", "", s)')" 1 "no F8 plan guard"

echo "Sweeps over the repository's workflows"
swrow "SW1 (DR-1): every workflow that replaces a bastion address calls bastion_replace_jump_refusal before its apply" dr1 "$WFDIR" 0 "MARKED bastion-host-replace.yml" "VIOLATION "
cases=$((cases + 1))
c2out="$(python3 -I "$SWEEP" c2 "$WFDIR" 2>&1)"; c2rc=$?
c2sites="$(sed -nE 's/.* SITES=([0-9]+) .*/\1/p' <<<"$c2out")"
MIN_SITES=24  # measured 2026-12-07 with --list-apply-sites (the R4 enumeration in ja-evidence-r4.md), and again in fix round 4 (ruling 4 added no site) and fix round 5 (the reversed ruling 4 added none: the 12 other applies in the tree resolve to listed roots); a sweep that stops finding sites fails here
if [[ "$c2rc" -eq 0 && "${c2sites:-0}" -ge "$MIN_SITES" ]]; then
  pass "SW2 (C2): every terraform apply of apps/web-platform/infra (${c2sites} sites, floor ${MIN_SITES}) is preceded in its job by a blocking ci_key_rotation_gate on the saved plan it applies and bound on the code line before it"
else
  fail "SW2 (C2): rc=${c2rc}, sites=${c2sites:-?} (floor ${MIN_SITES}); $(grep -c '^VIOLATION' <<<"$c2out") ungated site(s):"
  grep '^VIOLATION' <<<"$c2out" | sed 's/^VIOLATION C2 /       /' | head -80
fi
cases=$((cases + 1))
dr1sites="$(python3 -I "$SWEEP" dr1 "$WFDIR" 2>&1 | sed -nE 's/.* DR1_SITES=([0-9]+) .*/\1/p')"
if [[ "${dr1sites:-0}" -ge 1 ]]; then pass "SW1-nonvacuous: the DR-1 sweep graded ${dr1sites} apply site(s) in marked workflows"; else fail "SW1-nonvacuous: the DR-1 sweep graded no apply site"; fi

# ── H1: every RED row flips against neutered gates ───────────────────────────────────────────────────────────────
echo "H1 (neutered gates)"
h1_replay() { # <0|1 neuter>: every RED row re-run -> "passes fails"
  ( if [[ "$1" == 1 ]]; then
      bastion_replace_jump_refusal() { echo "neutered: PASS"; return 0; }
      ci_key_rotation_gate() { echo "neutered: PASS"; return 0; }
      ci_key_rotation_bound() { echo "neutered: PASS"; return 0; }
    fi
    passes=0; fails=0; cases=0
    for r in "${RED_ROWS[@]}"; do
      IFS='|' read -r l fn m wr cfg rrc args <<<"$r"
      STUB_CFG="$cfg"; STUB_READ_RC="$rrc"
      read -ra a <<<"$args"
      grow "$l" "$fn" RED "$m" "$wr" "${a[@]}" >/dev/null
    done
    printf '%s %s' "$passes" "$fails" )
}
MIN_RED=46  # the literal number of grow RED rows above (never derived; review 2026-12-08: 23 -> 19, six R10 rows gone with the function, C-norc now PASS, C-notplan/C-rcobj/C-remedy added; then +1 C-brepl for #21); fix round 1 of 2026-12-08: +4 (C-bnet, C-bfwa, C-rcnull, C-rcfalse), +1 C-barenull; fix round 2: +6 (C-bare now RED, C-state, C-kmoved, C-kforget, C-bmoved, C-bhk); fix round 4: +12 (K-secret, K-authkeys, B-json, B-dash, B-showfail, B-changed, B-cpswap, B-redir, B-unbound, B-refusal-clears, B-unrecorded, C-bvol); fix round 5: +3 (K-secret-repl, K-authkeys-moved, K-secret-moved) -> 46
h1="$(h1_replay 1)"
cases=$((cases + 1))
if [[ "${#RED_ROWS[@]}" -eq "$MIN_RED" && "$h1" == "0 ${#RED_ROWS[@]}" ]]; then
  pass "H1: all ${#RED_ROWS[@]} RED rows fail against neutered gates"
else
  fail "H1: RED rows=${#RED_ROWS[@]} (want ${MIN_RED}), neutered passes/fails=${h1}"
fi

# ── CONTROLS: every verdict-owning helper must still reject a must-fail input ────────────────────────────────────
control() { # <label> <helper> <args...>
  local label="$1" r; shift
  r="$( passes=0; fails=0; cases=0; RED_ROWS=(); "$@" >/dev/null 2>&1; printf '%s %s' "$passes" "$fails" )"
  if [[ "$r" != "0 1" ]]; then
    printf '%s: FAIL (CONTROL %s: the helper did not reject a must-fail input; passes/fails=%s)\n' "$NAME" "$label" "$r" >&2
    exit 1
  fi
}
control "vrow: wrong verdict" vrow ctl "$REPO_W1" "$CFG_W1" 0 bastion-live 1
control "vrow: right verdict, wrong read count" vrow ctl "$REPO_W1" "$CFG_W1" 0 clear 0
control "grow: RED wanted, the gate passed" grow ctl ci_key_rotation_gate RED "" any "$P_NOOP" "$REPO_W1"
control "grow: PASS wanted, the gate refused" grow ctl ci_key_rotation_gate PASS "" any "$P_GARBAGE" "$REPO_W1"
control "grow: right rc, wrong message" grow ctl ci_key_rotation_gate RED "NO-SUCH-TEXT" any "$P_GARBAGE" "$REPO_W1"
control "grow: right verdict, wrong read count" grow ctl ci_key_rotation_gate PASS "" 1 "$P_NOOP" "$REPO_W1"
control "swrow: a violating fixture wanted green" swrow ctl c2 "$(fxr "$GATE_L" $'          ci_key_rotation_gate tfplan\n')" 0 ""
control "swrow: right rc, wrong substring" swrow ctl c2 "$(fxr)" 0 "NO-SUCH-TEXT"
control "lmrow: a behaviour-identical gate mutant SURVIVES a gate PASS row (LM-identity: the copy grades)" lmrow ctl 'JUMP_GATE_CI_AUTHKEYS_ADDR="terraform_data.root_authorized_keys"' "JUMP_GATE_CI_AUTHKEYS_ADDR='terraform_data.root_authorized_keys'" grow x ci_key_rotation_gate PASS "" 0 "$P_BUPD" "$REPO_W1"
control "lmrow: a behaviour-identical mutant SURVIVES" lmrow ctl 'JUMP_GATE_CI_KEY_ADDR="tls_private_key.ci_ssh"' "JUMP_GATE_CI_KEY_ADDR='tls_private_key.ci_ssh'" vrow x "$REPO_W2" "$CFG_W2" 0 clear 1
if [[ "$(h1_replay 0)" == "0 ${#RED_ROWS[@]}" ]]; then
  printf '%s: FAIL (CONTROL H1: the replay failed every RED row against the REAL gates)\n' "$NAME" >&2
  exit 1
fi

echo
MIN_CASES=377  # the literal assertion count (never derived from the rows; review 2026-12-08: 97 -> 104, then +9 sweep rows C2-env..C2-always for #16/#17/#19; then +5 for #21: C-bbirth, C-bupd, C-brepl, C-bpass, LM10; fix round 2026-12-08: +19 (C-bnet, C-bfwa, C-rcnull, C-rcfalse, LM11, LM12, and 13 C2 contract rows)); fix round 2 of 2026-12-08: 139 -> 158 (+8 gate rows: C-state, C-kmoved, C-kforget, C-bmoved, C-bhk, C-annot, V-cause-bcommitted, V-cause-reader; +11 sweep rows: C2-bang..C2-hdtimeout, DR-gateif, DR-always); then +1 RB2 (the runbook holds no second rotation recipe) -> 159; fix round 3: +5 (C2-ifbashc, C2-bracebashc, C2-timeeval, C2-execbashc, C2-planredir) -> 164; verification pass: +3 (C2-samelinecp, C2-stderrnull, C2-negdep) -> 167, +1 C2-backtick -> 168, +1 V-tmpdir -> 169, +1 V-errexit -> 170; fix round 4 (run-time binding, rulings 1-5): -5 retired with the JSON/write modelling (C2-cpswap, C2-jsonswap, C2-planredir, C2-samelinecp, C2-stderrnull; their run-time equivalents are B-cpswap, B-redir, B-changed), +68: 15 gate-library (K-secret, K-authkeys, K-noop, B-json, B-dash, B-showfail, B-changed, B-record, B-bound, B-cpswap, B-redir, B-unbound, B-refusal-clears, B-unrecorded, B-chdir), C-bvol, V-cause-sanitize, 9 binding sweep rows (C2-cp-runtime, C2-nobound, C2-boundgap, C2-boundother, C2-boundtrue, C2-boundstep, C2-boundchain, C2-boundcomment, C2-real-nobound), 8 ruling-1 (R1-eqfalse x5, R1-and, R1-wrapped, R1-or), 5 ruling-2 (R2 x3, R2-successand, R2-successand-status), 12 ruling-3 (R3-bracehd, R3-timehd, R3-echopipe, R3-qbash, R3-bsbash, R3-shellc, R3-echo-qbash, R3-echo-bsbash, R3-echo-shellc, R3-notify, R3-msg, R3-catassign), 11 ruling-4 (R4-subcd, R4-subcd-only, R4-parencd, R4-pushdpopd, R4-abschdir, R4-abschdir-root, R4-globchdir, R4-varchdir, R4-cdvar, R4-plaincd, R4-condcd), 2 ruling-5 (R5-python, R5-default), 3 DR-1 (DR-eqfalse, DR-dep, DR-notsuccess), G5-6c -> 233; then +9 from the mutation check (each row the only one telling a guard from its mutant): R1-andor, R3-echopipe-py, R3-bt-bash, R3-bt-qbash, R3-bt-bsbash, R3-bt-shellc, R4-pushd-only, R4-subcd-semi, R4-subcd-semi-stay -> 242; fix round 5 (rulings 6 and reversed 4, case-insensitive status functions, test-design gaps): +37 -> 279: 4 gate-library (K-secret-repl, K-secret-read, K-authkeys-moved, K-secret-moved; C-missing and C-unread now name their verdict, no count change), C2-boundexit0, 6 case-insensitive (R2-ci-always, R2-ci-failure, R2-ci-depalways, R2-ci-success, R2-ci-successand, DR-ci-always), 11 reversed ruling-4 (R4-cdpath, R4-cdpath-env, R4-ln-cd, R4-ln-chdir, R4-cpr, R4-cpa, R4-rsync, R4-cpfile, R4-listed, R4-unlisted, R4-roots-drift), 15 ruling-6 (R6-dq, R6-sq, R6-bs, R6-concat, R6-qword, R6-chdir, R6-tofu, R6-evalq, R6-subst, R6-heredoc, R6-dread, R6-computed, R6-ansic, R6-unsplit, R6-msg); J-a retro bundle (ja-te-04 part A): +1 H-resolve (the three PATH stubs resolve from $WORK/bin) -> 280; #13894 review (ruling E): +10, F8 plan-guard sweep rows C2-noguard..C2-guardcomment and C2-real-noguard -> 290; #13764 P3 sweep (R3 G1-G6 closed, CTO Ruling T3): +37 (R3-G1 x5, R3-G2 x4, R3-G3 x18, R3-G4 x3, R3-G5 x3, R3-G6 x4) -> 327; #13764 fix round 1 (GH-1, SEC-01/02, CQ-3/4/5/7, TD-1/7): +25 (R3-G1 x3, R3-G2 x2, R3-G3 x17, R3-G4 x1, R3-G5 x1, R3-G6 x1; R3-G2-even-bs made non-vacuous) -> 352; #13764 fix round 2 (SEC-F1-01/02, VER-2/3, CQ-F1-2): +14 (R3-G1 x2, R3-G3 x8, R3-G5 x2, R3-G6 x2) -> 366; #13786 (plan Guard 2, KEY_ROOTS): +11 (K1-keyroots-declared, K2-name-pin, G2-1, G2-2, G2-2-harness, G2-3-control, G2-3-tf, G2-3-json, G2-4, G2-5, G2-mustpass; R4-roots-drift rewritten in place) -> 377
if [[ "$cases" -ne "$MIN_CASES" ]]; then
  printf '%s: FAIL (%d assertions ran; want exactly %d)\n' "$NAME" "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf '%s: FAIL (accounting: passes+fails=%d != cases=%d)\n' "$NAME" "$((passes + fails))" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf '%s: FAIL (%d of %d assertions failed)\n' "$NAME" "$fails" "$cases" >&2
  exit 1
fi
printf '%s: PASS (%d assertions, 0 failed)\n' "$NAME" "$cases"
