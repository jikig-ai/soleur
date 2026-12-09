#!/usr/bin/env bash
# plan-agent-steps.sh -- list a merged plan's agent-run post-merge steps and classify each one (postmerge Phase 5.85).
#
# USAGE
#   plan-agent-steps.sh --merge-sha <sha> --pr <N> --list [--branch <head-branch>]
#
#   Run it from a detached worktree of the merge commit (`git worktree add --detach <tmp> <merge-sha>`). It EXECUTES
#   NOTHING from the plan: it prints one line per step and the caller runs only the `run` lines, byte-identical.
#
# OUTPUT (stdout, exit 0)
#   no plan found                 the merge added no plan and no plan's frontmatter carries `branch: <head-branch>`
#   many: <path> <path>...        more than one candidate plan: nothing runs
#   plan=<path>                   the one selected plan, followed by
#     none                        no step under an agent-run heading, or
#     step=<n> run <cmd>          a step that may run, exactly as printed, or
#     step=<n> skipped=<why>      why: unsafe-main-root | unresolved-placeholder | metachar | unbalanced-quote |
#                                      refused-flag | not-allowlisted | not-in-tree | not-marked
#   Usage errors exit 2. Any other failure (git, an unparseable plan, an internal error) exits non-zero with NOTHING on
#   stdout: the caller reports `classifier-error` and runs nothing (fail closed).
#
# LOOKUP. The plans the merge ADDED under knowledge-base/project/plans (`<sha>^1..<sha>`, renames off, so an archived plan is
#   an add); only when it added none, the plans in the merge tree whose LEADING frontmatter carries `branch: <head-branch>`.
#
# STEPS. Every non-comment line of every ```bash fence under every heading whose text contains both `post-merge` and
#   `agent-run` (case-insensitive; the section ends at the next heading of the same or a higher level). Backslash
#   continuations are joined. Each step is its own `bash -c`, so nothing carries between steps.
#
# CHECKS, in this order (the per-line chokepoint is classify() below):
#   1. substitute `<N>` (the PR number) and `<MAIN_ROOT>` (the main checkout root: the parent of the `.git` common dir;
#      outside [A-Za-z0-9_./-]+ or not a `.git` dir -> unsafe-main-root)
#   2. any other `<...>` -> unresolved-placeholder
#   3. any of ; & | $ ` < > ( ), the expansion characters { } * ? [ ] ~, a backslash or a control character -> metachar
#      (after substitution, so a prefix match cannot smuggle `; terraform apply`)
#   4. a word (after shell-style unquoting) equal to --apply --yes -y --force --confirm --execute --prd, a `--flag=`
#      form of one, or a short-option bundle containing y -> refused-flag
#   5. allowlist: `gh <pr|issue|run|workflow|release|repo|label> <view|list|checks>`; `gh api` with none of
#      -f -F --field --raw-field --input --method -X (attached forms included) and never graphql; a read-only git verb
#      with no option before it and no --output / -O / --open-files-in-pager / --ext-diff / --no-index; or
#      `bash <path>` / a direct `<path>` under plugins/, scripts/ or .claude/ that is a regular file (mode 100644 or
#      100755, no symlink, no `..`) in `git ls-tree <merge-sha>`, whose working copy is byte-identical to that blob
#      (else not-in-tree), and whose header (the leading comment block) carries a `# postmerge-safe` line (else
#      not-marked). Anything else -> not-allowlisted.
set -uo pipefail

usage() {
  printf 'usage: plan-agent-steps.sh --merge-sha <sha> --pr <N> --list [--branch <head-branch>]\n' >&2
  exit 2
}
die() {
  printf 'plan-agent-steps: %s\n' "$1" >&2
  exit 1
}

sha="" pr="" branch="" list=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --merge-sha) [ "$#" -ge 2 ] || usage; sha="$2"; shift 2 ;;
    --pr) [ "$#" -ge 2 ] || usage; pr="$2"; shift 2 ;;
    --branch) [ "$#" -ge 2 ] || usage; branch="$2"; shift 2 ;;
    --list) list=1; shift ;;
    *) usage ;;
  esac
done
[ "$list" -eq 1 ] || usage
[[ "$sha" =~ ^[0-9a-f]{7,64}$ ]] || usage
[[ "$pr" =~ ^[0-9]+$ ]] || usage
if [ -n "$branch" ] && ! [[ "$branch" =~ ^[A-Za-z0-9._/-]+$ ]]; then usage; fi

command -v python3 >/dev/null 2>&1 || die "python3 not found"
if ! top="$(git rev-parse --show-toplevel 2>/dev/null)" || [ -z "$top" ]; then die "not inside a git work tree"; fi
if ! full="$(git -C "$top" rev-parse --verify --quiet "${sha}^{commit}")" || [ -z "$full" ]; then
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

# The plans this merge ADDED. NUL-delimited, renames off (an archived plan is an add), submodules not hidden, and the
# git status is checked: a failed diff is a failure, never "no plan".
if ! git -C "$top" diff --name-only -z --no-renames --ignore-submodules=none --diff-filter=A "${full}^1" "$full" -- knowledge-base/project/plans >"$tmpd/added"; then
  die "git diff of the merge against its first parent failed"
fi

python3 -I - "$top" "$full" "$pr" "$branch" "$main_root" "$tmpd/added" <<'PY'
import os
import re
import shlex
import subprocess
import sys

TOP, SHA, PR, BRANCH, MAIN_ROOT, ADDED = sys.argv[1:7]
PLANS = "knowledge-base/project/plans"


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


def lookup():
    with open(ADDED, "rb") as f:
        raw = f.read()
    added = sorted({p.decode("utf-8", "surrogateescape") for p in raw.split(b"\0") if p})
    cands = [p for p in added if p.endswith(".md")]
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
        cands = sorted(hits)
    return cands


# ---- step extraction -------------------------------------------------------------------------------------------------
HEAD_RE = re.compile(r"^ {0,3}(#{1,6})(?:[ \t]+(.*?))?[ \t]*$")
FENCE_OPEN_RE = re.compile(r"^[ \t]*(`{3,}|~{3,})(.*)$")


def is_agent_run(title):
    t = title.lower()
    return "post-merge" in t and "agent-run" in t


def extract_steps(text):
    steps = []
    fence = None  # (char, length, collect)
    section = None  # heading level of the matched agent-run section
    pending = None
    for ln in text.split("\n"):
        ln = ln.rstrip("\r")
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
                if cur.endswith("\\"):
                    pending = cur[:-1].rstrip() + " "
                    continue
                pending = None
                steps.append(cur.strip())
            continue
        m = FENCE_OPEN_RE.match(ln)
        if m and not (m.group(1)[0] == "`" and "`" in m.group(2)):
            info = m.group(2).strip().split()
            fence = (m.group(1)[0], len(m.group(1)), section is not None and info[:1] == ["bash"])
            continue
        h = HEAD_RE.match(ln)
        if h:
            level, title = len(h.group(1)), h.group(2) or ""
            if section is not None and level <= section:
                section = None
            if section is None and is_agent_run(title):
                section = level
    if fence is not None:
        raise Fail("unterminated code fence")
    return steps


# ---- classification (the one chokepoint) -----------------------------------------------------------------------------
SAFE_ROOT_RE = re.compile(r"[A-Za-z0-9_./-]+\Z")
PLACEHOLDER_RE = re.compile(r"<[^<>\s]+>")
METACHARS = set(";&|$`<>()") | set("{}*?[]~\\")
REFUSED_LONG = ("--apply", "--yes", "--force", "--confirm", "--execute", "--prd")
GH_GROUPS = {"pr", "issue", "run", "workflow", "release", "repo", "label"}
GH_VERBS = {"view", "list", "checks"}
GH_API_WRITE = {"-f", "-F", "--field", "--raw-field", "--input", "--method", "-X"}
GIT_VERBS = {"log", "show", "diff", "status", "rev-parse", "ls-tree", "ls-files", "cat-file", "merge-base", "describe",
             "blame", "grep", "shortlog", "rev-list", "for-each-ref", "name-rev"}
GIT_BAD_LONG = (("--output", 4), ("--open-files-in-pager", 4), ("--ext-diff", 4), ("--no-index", 6))
SCRIPT_PREFIXES = ("plugins/", "scripts/", ".claude/")
MARKER_RE = re.compile(r"# postmerge-safe(\s|$)")


def refused_flag(toks):
    for t in toks:
        if t in REFUSED_LONG or t == "-y":
            return True
        if any(t.startswith(f + "=") for f in REFUSED_LONG):
            return True
        if re.fullmatch(r"-[A-Za-z]*y[A-Za-z]*", t):
            return True
    return False


def gh_api_ok(args):
    if not args:
        return False
    for t in args:
        if t in GH_API_WRITE or "graphql" in t.lower():
            return False
        if not t.startswith("--") and t[:2] in ("-f", "-F", "-X"):
            return False
        if t.startswith(("--field=", "--raw-field=", "--input=", "--method=")):
            return False
    return True


def git_opt_bad(t):
    name = t.split("=", 1)[0]
    if t.startswith("-O"):
        return True
    return any(len(name) >= n and long.startswith(name) for long, n in GIT_BAD_LONG)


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
    t0 = toks[0]
    if t0 == "gh":
        if len(toks) >= 2 and toks[1] == "api":
            return "run" if gh_api_ok(toks[2:]) else "skipped=not-allowlisted"
        if len(toks) >= 3 and toks[1] in GH_GROUPS and toks[2] in GH_VERBS:
            return "run"
        return "skipped=not-allowlisted"
    if t0 == "git":
        if len(toks) >= 2 and toks[1] in GIT_VERBS and not any(git_opt_bad(t) for t in toks[2:]):
            return "run"
        return "skipped=not-allowlisted"
    if t0 == "bash":
        if len(toks) < 2 or toks[1].startswith("-"):
            return "skipped=not-allowlisted"
        return script_verdict(toks[1])
    if "/" in t0:
        return script_verdict(t0)
    return "skipped=not-allowlisted"


def classify(raw):
    cmd = raw.replace("<N>", PR)
    if "<MAIN_ROOT>" in cmd:
        if not MAIN_ROOT or not SAFE_ROOT_RE.match(MAIN_ROOT):
            return "skipped=unsafe-main-root", None
        cmd = cmd.replace("<MAIN_ROOT>", MAIN_ROOT)
    if PLACEHOLDER_RE.search(cmd):
        return "skipped=unresolved-placeholder", None
    if any(c in METACHARS or ord(c) < 0x20 or ord(c) == 0x7F for c in cmd):
        return "skipped=metachar", None
    try:
        toks = shlex.split(cmd, posix=True)
    except ValueError:
        return "skipped=unbalanced-quote", None
    if not toks:
        return "skipped=not-allowlisted", None
    if refused_flag(toks):
        return "skipped=refused-flag", None
    verdict = allow(toks)
    return verdict, (cmd if verdict == "run" else None)


def main():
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
    steps = extract_steps(text)
    if not steps:
        return out + ["none"]
    for n, raw in enumerate(steps, 1):
        verdict, cmd = classify(raw)
        out.append("step=%d run %s" % (n, cmd) if verdict == "run" else "step=%d %s" % (n, verdict))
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
exit "$rc"
