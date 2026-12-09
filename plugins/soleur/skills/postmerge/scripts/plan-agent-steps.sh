#!/usr/bin/env bash
# plan-agent-steps.sh -- list, or run, a merged plan's agent-run post-merge steps (postmerge Phase 5.85).
#
# USAGE
#   plan-agent-steps.sh --merge-sha <sha> --pr <N> (--list | --run) [--branch <head-branch>]
#   plan-agent-steps.sh --census     every tracked file under plugins/ scripts/ .claude/ whose header the classifier
#                                    reads as marked (the one predicate, header_marked below), one per line
#   plan-agent-steps.sh --help
#
#   Run it with the current directory inside a detached worktree of the merge commit (`git worktree add --detach <tmp>
#   <merge-sha>`): the installed classifier, run inside the merge tree; the plan and the steps come from that tree.
#   --list executes nothing. --run classifies
#   exactly as --list, then execs each `run` step itself (see RUN).
#
# OUTPUT (stdout, exit 0)
#   no plan found                 the merge added no plan and no plan's frontmatter carries `branch: <head-branch>`
#   many: <path> <path>...        more than one candidate plan: nothing runs
#   plan=<path>                   the one selected plan, followed by
#     none                        no step under an agent-run heading, or
#     none (prose steps: run by hand)  an agent-run section with no ```bash fence, or
#     step=<n> run <cmd>          a step that may run (--run prints it, then the step's output, each line prefixed
#                                 `  | ` so a step cannot forge a result line, then `step=<n> rc=<rc>`), or
#     step=<n> skipped=<why> <cmd>  the plan's own text (control characters as \xNN); why: unsafe-main-root |
#                                 unresolved-placeholder | metachar | unbalanced-quote | refused-flag | not-allowlisted |
#                                 not-in-tree | not-marked | verb-not-allowed | arg-not-allowed
#     ran=<k> failed=<f> skipped=<s>  (--run, when the plan has steps) the last line; a failed step is reported, not fatal
#   Usage errors exit 2. Any other failure (git, an unparseable plan, a plan path holding a control character, an internal
#   error) exits non-zero with NOTHING on stdout and, under --run, before any step runs: the caller reports
#   `classifier-error` (fail closed).
#
# LOOKUP. The plans the merge ADDED under knowledge-base/project/plans (`<sha>^1..<sha>` with rename detection, -M, so a
#   moved plan is a rename, not an add), less any `plans/archive/<YYYYMMDD-HHMMSS>-<name>` whose `plans/<name>` exists at
#   `<sha>^1` (a move edited past rename detection); only when that leaves none, the plans in the merge tree whose LEADING
#   frontmatter carries `branch: <head-branch>`.
#
# STEPS. Every non-comment line of every ```bash fence under every level-3 heading whose text starts `Post-merge (agent-run`
#   (outside HTML comments; the section ends at the next heading of level 1-3). Backslash continuations are joined. An
#   unquoted word-initial `#` starts a comment, as in bash.
#
# CHECKS, in this order (the per-line chokepoint is classify() below):
#   1. substitute `<N>` (the PR number) and `<MAIN_ROOT>` (the main checkout root: the parent of the `.git` common dir;
#      outside [A-Za-z0-9_./-]+ or not a `.git` dir -> unsafe-main-root)
#   2. any other `<...>` -> unresolved-placeholder
#   3. any of ; & | $ ` < > ( ) { } ~, a backslash or a control character anywhere, or * ? [ ] outside quotes -> metachar
#      (after substitution, so a prefix match cannot smuggle `; terraform apply`)
#   4. a word (after shell-style unquoting) equal to --apply --yes -y --force --confirm --execute --prd, a `--flag=`
#      form of one, or a short-option bundle containing y -> refused-flag
#   5. `bash <path>` / a direct `<path>` under plugins/, scripts/ or .claude/ that is a regular file (mode 100644 or
#      100755, no symlink, no `..`) in `git ls-tree <merge-sha>`, whose working copy is byte-identical to that blob
#      (else not-in-tree), and whose header (the leading comment block) carries a `# postmerge-safe` line (else
#      not-marked). Any other command (gh, git, an interpreter) -> not-allowlisted.
#   6. the script's first argument is in its SUBCOMMANDS entry; a marked script with no entry allows none (else
#      verb-not-allowed). proposal-queue.sh: list, show, apply.
#   7. proposal-queue.sh apply carries exactly one `--queue-dir <MAIN_ROOT>/.soleur/retrospective-proposals` and exactly
#      one `--pr <the merged PR>` (else arg-not-allowed): a plan cannot aim apply at another queue or another PR.
#
# RUN. Each `run` step is split into words by the classifier's own shell-style splitter (quotes removed, nothing
#   expanded: no glob, no variable, no tilde) and exec'd as that argv array, never through `bash -c` or eval, from the
#   work-tree root, with HEADLESS_MODE=true exported and stdin from /dev/null. Nothing carries between steps.
set -uo pipefail

USAGE='usage: plan-agent-steps.sh --merge-sha <sha> --pr <N> (--list | --run) [--branch <head-branch>]
       plan-agent-steps.sh --census
       plan-agent-steps.sh --help'
usage() {
  printf 'plan-agent-steps: %s\n%s\n' "$1" "$USAGE" >&2
  exit 2
}
die() {
  printf 'plan-agent-steps: %s\n' "$1" >&2
  exit 1
}

sha="" pr="" branch="" mode=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help) printf '%s\nSee the header of this script for the output contract.\n' "$USAGE"; exit 0 ;;
    --merge-sha | --pr | --branch)
      [ "$#" -ge 2 ] || usage "$1 requires a value"
      case "$1" in --merge-sha) sha="$2" ;; --pr) pr="$2" ;; *) branch="$2" ;; esac
      shift 2 ;;
    --list | --run | --census) [ -z "$mode" ] || usage "only one of --list, --run, --census"; mode="${1#--}"; shift ;;
    *) usage "unknown argument: $1" ;;
  esac
done
[ -n "$mode" ] || usage "one of --list, --run, --census is required"
if [ "$mode" = census ]; then
  [ -z "$sha$pr$branch" ] || usage "--census takes no other argument"
else
  [[ "$sha" =~ ^[0-9a-f]{7,64}$ ]] || usage "--merge-sha must be 7-64 lowercase hex: $sha"
  [[ "$pr" =~ ^[0-9]+$ ]] || usage "--pr must be a number: $pr"
  if [ -n "$branch" ] && ! [[ "$branch" =~ ^[A-Za-z0-9._/-]+$ ]]; then usage "--branch must match [A-Za-z0-9._/-]+: $branch"; fi
fi

command -v python3 >/dev/null 2>&1 || die "python3 not found"
if ! top="$(git rev-parse --show-toplevel 2>/dev/null)" || [ -z "$top" ]; then die "not inside a git work tree"; fi
if [ "$mode" = census ]; then
  full=""
elif ! full="$(git -C "$top" rev-parse --verify --quiet "${sha}^{commit}")" || [ -z "$full" ]; then
  die "merge sha $sha is not a commit"
fi
if ! common="$(git -C "$top" rev-parse --path-format=absolute --git-common-dir)" || [ -z "$common" ]; then
  die "cannot resolve the git common dir"
fi
# The main checkout root is the parent of a `.git` common dir; any other layout (a bare or separate git dir) has none,
# and every step naming <MAIN_ROOT> is then skipped rather than pointed somewhere unintended.
main_root=""
case "$common" in */.git) main_root="${common%/.git}" ;; esac

if ! tmpd="$(mktemp -d 2>/dev/null)" || [ -z "$tmpd" ]; then die "cannot create a temp dir"; fi
trap 'rm -rf "$tmpd"' EXIT

# The plans this merge ADDED. NUL-delimited, renames detected (-M) and so excluded by --diff-filter=A (a plan merely moved
# by this merge was merged before), submodules not hidden, and the git status is checked: a failed diff is a failure,
# never "no plan".
: >"$tmpd/added" || die "cannot write the added-plans list"
if [ "$mode" != census ] && ! git -C "$top" diff --name-only -z -M --ignore-submodules=none --diff-filter=A "${full}^1" "$full" -- knowledge-base/project/plans >"$tmpd/added"; then
  die "git diff of the merge against its first parent failed"
fi

# Classify everything first. Under --run the words of each `run` step land NUL-delimited in $tmpd/argv/<n>; nothing
# executes until the classifier has exited 0, so a classifier failure runs no step at all.
mkdir "$tmpd/argv" || die "cannot create the argv dir"
python3 -I - "$mode" "$top" "$full" "$pr" "$branch" "$main_root" "$tmpd/added" "$tmpd/argv" >"$tmpd/out" <<'PY'
import os
import re
import shlex
import subprocess
import sys

MODE, TOP, SHA, PR, BRANCH, MAIN_ROOT, ADDED, ARGV_DIR = sys.argv[1:9]
PLANS = "knowledge-base/project/plans"
ARCHIVED_RE = re.compile(re.escape(PLANS) + r"/archive/\d{8}-\d{6}-([^/]+)\Z")
CONTROL_RE = re.compile(r"[\x00-\x1f\x7f]")


class Fail(Exception):
    pass


def git(*args, ok=(0,)):
    p = subprocess.run(["git", "-C", TOP, *args], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if p.returncode not in ok:
        raise Fail("git %s exited %d: %s" % (args[0], p.returncode, p.stderr.decode("utf-8", "replace").strip()[:200]))
    return p.returncode, p.stdout


def blob(path):
    return git("cat-file", "blob", "%s:%s" % (SHA, path))[1]


# ---- lookup ----------------------------------------------------------------------------------------------------------
def frontmatter_branch(text):
    lines = text.split("\n")
    if not lines or lines[0].rstrip("\r") != "---":
        return None
    for ln in lines[1:]:
        ln = ln.rstrip("\r")
        if ln == "---":
            return None
        m = re.match(r"branch:\s*(.*?)\s*$", ln)
        if m:
            v = m.group(1)
            if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'":
                v = v[1:-1]
            return v
    return None


def in_parent(path):
    return bool(git("ls-tree", "-z", SHA + "^1", "--", path)[1])


def is_archived_move(path):
    # plans/archive/<YYYYMMDD-HHMMSS>-<name> whose plans/<name> already existed: a move edited past -M, not a new plan.
    m = ARCHIVED_RE.match(path)
    return m is not None and in_parent(PLANS + "/" + m.group(1))


def safe_paths(paths):
    for p in paths:
        if CONTROL_RE.search(p):
            raise Fail("plan path with a control character: %r" % p[:120])
    return paths


def lookup():
    with open(ADDED, "rb") as f:
        raw = f.read()
    added = sorted({p.decode("utf-8", "surrogateescape") for p in raw.split(b"\0") if p})
    cands = safe_paths([p for p in added if p.endswith(".md")])
    cands = [p for p in cands if not is_archived_move(p)]
    if not cands and BRANCH:
        rc, out = git("grep", "-l", "-z", "-F", "-e", BRANCH, SHA, "--", PLANS, ok=(0, 1))
        hits = []
        if rc == 0:
            prefix = SHA + ":"
            for h in out.split(b"\0"):
                if not h:
                    continue
                h = h.decode("utf-8", "surrogateescape")
                if not h.startswith(prefix):
                    raise Fail("unexpected git grep line %r" % h[:120])
                h = h[len(prefix):]
                if h.endswith(".md") and frontmatter_branch(blob(h).decode("utf-8", "replace")) == BRANCH:
                    hits.append(h)
        cands = safe_paths(sorted(hits))
    return cands


# ---- step extraction -------------------------------------------------------------------------------------------------
HEAD_RE = re.compile(r"^ {0,3}(#{1,6})(?:[ \t]+(.*?))?[ \t]*$")
FENCE_OPEN_RE = re.compile(r"^[ \t]*(`{3,}|~{3,})(.*)$")


AGENT_RUN_LEVEL = 3
AGENT_RUN_PREFIX = "Post-merge (agent-run"


def is_agent_run(level, title):
    # Exactly the documented form: a `### ` heading whose text STARTS `Post-merge (agent-run`. A `##` of that text, a
    # `###` nested under it, and a feature heading that merely names the words do not open a section.
    return level == AGENT_RUN_LEVEL and title.startswith(AGENT_RUN_PREFIX)


def comment_after(line, inside):
    """Whether an HTML comment is open at the end of `line`, given whether one was open at its start."""
    i = 0
    while True:
        j = line.find("-->" if inside else "<!--", i)
        if j < 0:
            return inside
        i, inside = j + (3 if inside else 4), not inside


def extract_steps(text):
    steps = []
    fence = None  # (char, length, collect)
    section = None  # heading level of the matched agent-run section
    pending = None
    matched = bash_fence = in_comment = False
    for ln in text.split("\n"):
        ln = ln.rstrip("\r")
        if fence is None and in_comment:
            # Inside an HTML comment (a reviewer reading the rendered plan never sees it): no heading, no fence.
            in_comment = comment_after(ln, True)
            continue
        if fence is not None:
            m = re.match(r"^[ \t]*(`{3,}|~{3,})[ \t]*$", ln)
            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= fence[1]:
                if pending is not None:
                    raise Fail("a backslash continuation runs into the closing fence")
                fence = None
                continue
            if fence[2]:
                s = ln.strip()
                if pending is None:
                    if s == "" or s.startswith("#"):
                        continue
                    cur = s
                else:
                    cur = pending + s
                # FR-1: as in bash, a comment ends at its physical line, so a `\` inside a comment does not
                # continue the step; test the comment-stripped physical line, never the joined text.
                if strip_comment(s).endswith("\\"):
                    pending = strip_comment(cur)[:-1].rstrip() + " "
                    continue
                pending = None
                steps.append(cur.strip())
            continue
        m = FENCE_OPEN_RE.match(ln)
        if m and not (m.group(1)[0] == "`" and "`" in m.group(2)):
            info = m.group(2).strip().split()
            fence = (m.group(1)[0], len(m.group(1)), section is not None and info[:1] == ["bash"])
            bash_fence = bash_fence or fence[2]
            continue
        h = HEAD_RE.match(ln)
        if h:
            level, title = len(h.group(1)), h.group(2) or ""
            if section is not None and level <= section:
                section = None
            if section is None and is_agent_run(level, title):
                section = level
                matched = True
        in_comment = comment_after(ln, False)
    if fence is not None:
        raise Fail("unterminated code fence")
    return steps, matched and not bash_fence


# ---- classification (the one chokepoint) -----------------------------------------------------------------------------
SAFE_ROOT_RE = re.compile(r"[A-Za-z0-9_./-]+\Z")
PLACEHOLDER_RE = re.compile(r"<[^<>\s]+>")
METACHARS = set(";&|$`<>(){}~\\")  # refused anywhere, quoted or not
GLOBCHARS = set("*?[]")  # refused outside quotes; --run never expands them, but unquoted they read as a pattern
REFUSED_LONG = ("--apply", "--yes", "--force", "--confirm", "--execute", "--prd")
SCRIPT_PREFIXES = ("plugins/", "scripts/", ".claude/")
# The subcommands (first argument) each marked script may run with. A marked script with no entry runs none.
PQ = "plugins/soleur/skills/session-retrospective-compound/scripts/proposal-queue.sh"
SUBCOMMANDS = {
    PQ: {"list", "show", "apply"},
}
MARKER_RE = re.compile(r"# postmerge-safe(\s|$)")


def only_value(args, flag):
    """The word after `flag` when `flag` appears exactly once and has a value; None otherwise."""
    idx = [i for i, a in enumerate(args) if a == flag]
    if len(idx) != 1 or idx[0] + 1 >= len(args):
        return None
    return args[idx[0] + 1]


def args_pinned(path, args):
    # SEC-1: apply rewrites <queue-dir>/<id>.md and appends an audit row, so the plan may aim it only at the main
    # checkout's queue and only at the PR being verified. list and show read the queue and are not pinned.
    if path != PQ or args[0] != "apply":
        return True
    if not MAIN_ROOT or any(a.startswith(("--queue-dir=", "--pr=")) for a in args):
        return False
    return only_value(args, "--queue-dir") == MAIN_ROOT + "/.soleur/retrospective-proposals" and only_value(args, "--pr") == PR


def refused_flag(toks):
    for t in toks:
        if t in REFUSED_LONG or t == "-y":
            return True
        if any(t.startswith(f + "=") for f in REFUSED_LONG):
            return True
        if re.fullmatch(r"-[A-Za-z]*y[A-Za-z]*", t):
            return True
    return False


def has_metachar(cmd):
    quote = None
    for c in cmd:
        if c in METACHARS or ord(c) < 0x20 or ord(c) == 0x7F:
            return True
        if quote is not None:
            if c == quote:
                quote = None
        elif c in "'\"":
            quote = c
        elif c in GLOBCHARS:
            return True
    return False


def header_marked(data):
    for ln in data.decode("utf-8", "replace").split("\n"):
        s = ln.strip()
        if s and not s.startswith("#"):
            return False
        if MARKER_RE.match(s):
            return True
    return False


def script_verdict(path):
    if not path.startswith(SCRIPT_PREFIXES):
        return "skipped=not-allowlisted"
    if any(seg in ("", ".", "..") for seg in path.split("/")):
        return "skipped=not-in-tree"
    _, out = git("ls-tree", "-z", SHA, "--", path)
    entries = [e for e in out.split(b"\0") if e]
    if len(entries) != 1:
        return "skipped=not-in-tree"
    meta, _, name = entries[0].partition(b"\t")
    parts = meta.split()
    if name.decode("utf-8", "surrogateescape") != path or len(parts) != 3:
        return "skipped=not-in-tree"
    mode, kind, oid = (p.decode() for p in parts)
    if kind != "blob" or mode not in ("100644", "100755"):
        return "skipped=not-in-tree"
    data = git("cat-file", "blob", oid)[1]
    wc = os.path.join(TOP, path)
    if os.path.islink(wc) or not os.path.isfile(wc):
        return "skipped=not-in-tree"
    with open(wc, "rb") as f:
        if f.read() != data:
            return "skipped=not-in-tree"
    if not header_marked(data):
        return "skipped=not-marked"
    return "run"


def allow(toks):
    if toks[0] == "bash":
        if len(toks) < 2 or toks[1].startswith("-"):
            return "skipped=not-allowlisted"
        path, args = toks[1], toks[2:]
    elif "/" in toks[0]:
        path, args = toks[0], toks[1:]
    else:
        return "skipped=not-allowlisted"
    verdict = script_verdict(path)
    if verdict != "run":
        return verdict
    if not args or args[0] not in SUBCOMMANDS.get(path, ()):
        return "skipped=verb-not-allowed"
    if not args_pinned(path, args):
        return "skipped=arg-not-allowed"
    return "run"


def strip_comment(line):
    """Drop an unquoted word-initial `#` and the rest of the line, as bash does; a mid-word or quoted `#` is literal."""
    quote, prev = None, " "
    for i, c in enumerate(line):
        if quote is not None:
            if c == quote:
                quote = None
        elif c in "'\"":
            quote = c
        elif c == "#" and prev in " \t":
            return line[:i].rstrip()
        prev = c
    return line


def printable(text):
    return "".join("\\x%02x" % ord(c) if ord(c) < 0x20 or ord(c) == 0x7F else c for c in text)


def classify(raw):
    cmd = strip_comment(raw).replace("<N>", PR)
    if "<MAIN_ROOT>" in cmd:
        if not MAIN_ROOT or not SAFE_ROOT_RE.match(MAIN_ROOT):
            return "skipped=unsafe-main-root", None, None
        cmd = cmd.replace("<MAIN_ROOT>", MAIN_ROOT)
    if PLACEHOLDER_RE.search(cmd):
        return "skipped=unresolved-placeholder", None, None
    if has_metachar(cmd):
        return "skipped=metachar", None, None
    try:
        toks = shlex.split(cmd, posix=True)
    except ValueError:
        return "skipped=unbalanced-quote", None, None
    if not toks:
        return "skipped=not-allowlisted", None, None
    if refused_flag(toks):
        return "skipped=refused-flag", None, None
    verdict = allow(toks)
    return (verdict, cmd, toks) if verdict == "run" else (verdict, None, None)


def census():
    # Every tracked file under the script prefixes that header_marked() -- the classifier's own predicate -- reads as
    # marked. git grep for the bare word is only a superset prefilter; the predicate decides.
    rc, out = git("grep", "-l", "-z", "-F", "-e", "postmerge-safe", "--", *(p.rstrip("/") for p in SCRIPT_PREFIXES), ok=(0, 1))
    marked = []
    for p in out.split(b"\0") if rc == 0 else []:
        if not p:
            continue
        p = p.decode("utf-8", "surrogateescape")
        wc = os.path.join(TOP, p)
        if os.path.islink(wc) or not os.path.isfile(wc):
            continue
        with open(wc, "rb") as f:
            if header_marked(f.read()):
                marked.append(printable(p))
    return sorted(marked)


def main():
    if MODE == "census":
        return census()
    cands = lookup()
    if not cands:
        return ["no plan found"]
    if len(cands) > 1:
        return ["many: " + " ".join(cands)]
    plan = cands[0]
    try:
        text = blob(plan).decode("utf-8")
    except UnicodeDecodeError:
        raise Fail("plan %s is not UTF-8" % plan)
    out = ["plan=" + plan]
    steps, prose_only = extract_steps(text)
    if not steps:
        return out + ["none (prose steps: run by hand)" if prose_only else "none"]
    for n, raw in enumerate(steps, 1):
        verdict, cmd, toks = classify(raw)
        if verdict != "run":
            # AN-1: the step's own text rides on the skip line, so the report can name what did not run.
            out.append("step=%d %s %s" % (n, verdict, printable(raw)))
            continue
        out.append("step=%d run %s" % (n, cmd))
        # The argv --run execs: the same words classify() checked, one NUL after each (a word cannot hold a NUL:
        # control characters are refused above).
        with open(os.path.join(ARGV_DIR, str(n)), "wb") as f:
            f.write(b"".join(t.encode("utf-8", "surrogateescape") + b"\0" for t in toks))
    return out


try:
    lines = main()
except Fail as e:
    sys.stderr.write("plan-agent-steps: %s\n" % e)
    sys.exit(1)
except Exception as e:  # fail closed: an internal error prints nothing on stdout
    sys.stderr.write("plan-agent-steps: internal error: %s: %s\n" % (type(e).__name__, e))
    sys.exit(3)
sys.stdout.write("".join(ln + "\n" for ln in lines))
sys.stdout.flush()
PY
rc=$?
[ "$rc" -eq 0 ] || exit "$rc"
out="$(cat "$tmpd/out")" || die "cannot read the classifier output"

if [ "$mode" != run ]; then
  [ -z "$out" ] || printf '%s\n' "$out"
  exit 0
fi

# --run: exec each `run` step as its argv array; no word is parsed by a shell again, so nothing expands.
set -f
cd "$top" || die "cannot enter $top"
export HEADLESS_MODE=true
ran=0 failed=0 skipped=0
run_re='^step=([0-9]+) run '
skip_re='^step=[0-9]+ skipped='
while IFS= read -r line; do
  if [[ "$line" =~ $run_re ]]; then
    n="${BASH_REMATCH[1]}"
    [ -f "$tmpd/argv/$n" ] || die "no argv recorded for step $n"
    argv=()
    while IFS= read -r -d '' w; do argv+=("$w"); done <"$tmpd/argv/$n"
    [ "${#argv[@]}" -gt 0 ] || die "empty argv for step $n"
    printf '%s\n' "$line"
    # Every line the step prints (stdout and stderr) is prefixed, so no step output can read as a result line.
    "${argv[@]}" </dev/null 2>&1 | awk '{ print "  | " $0 }'
    src="${PIPESTATUS[0]}"
    ran=$((ran + 1))
    [ "$src" -eq 0 ] || failed=$((failed + 1))
    printf 'step=%s rc=%s\n' "$n" "$src"
  else
    if [[ "$line" =~ $skip_re ]]; then skipped=$((skipped + 1)); fi
    printf '%s\n' "$line"
  fi
done <<<"$out"
if [ $((ran + skipped)) -gt 0 ]; then printf 'ran=%s failed=%s skipped=%s\n' "$ran" "$failed" "$skipped"; fi
exit 0
