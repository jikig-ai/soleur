#!/usr/bin/env bash
# Guard suite for the deploy-channel narrow load (#9294) of ./.github/actions/infra-credentials: every
# call of the loader is broad or narrow, the narrow calls are a reviewed set, and a narrow job holds no
# broader credential. The narrow arm reads only the soleur-deploy-channel project, so a narrow job that
# also held a Terraform-state, R2, AWS or broad Doppler credential would defeat the move it exists for.
#
# History: until the #12931 Phase 5 cleanup this file also pinned the account-migration predicate's placement and scope (cf-account-migration-complete.sh, its CFAM_* lists, cf-account-migrate.yml); that machinery was deleted and these checks were trimmed out. The rename/archive of this file is tracked by #13303.
#
#  (12) every loader call in every workflow (no skip) is broad or narrow, by one closed classifier;
#       a loader call the classifier returns None for is red too (A12-classify). The deploy-channel
#       token is named nowhere under .github but in a narrow load's input and the loader's own
#       directory (A12-token; every workflow is parsed, and red is: a file that does not parse, one
#       the parse does not keep whole (class Loader), a value that is not a mapping, list or scalar,
#       and a .yml or .yaml name in the directory that the glob skips). The narrow calls are the
#       reviewed (workflow, job) rows (A12-narrow-set). A narrow job runs no inline terraform command
#       (inline or through the doppler-read.sh broker), has only checkout before the load, calls the
#       loader with a closed set of step keys, and references no secret outside a closed list, in a
#       workflow that cannot be called by another (A12-narrow-jobs).
#       ONE reviewed job is mixed: MIXED_OK maps cutover-inngest.yml/cutover to the secrets it may
#       reference beyond NARROW_SECRETS. It is mixed for more than op=backup: before its narrow load
#       it installs Doppler and, for op=backup, makes a broad load (secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED);
#       its webhook run step binds secrets.DOPPLER_TOKEN on every op; its one gated export step binds
#       secrets.DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE on rollback and resume. MIXED_OK relaxes ONE condition for that job (the steps before the load);
#       its secret list stays closed (NARROW_SECRETS plus its extras), every other condition holds, and
#       it stays counted (A12-floor). A12-mixed-ok: each key is a NARROW_WANT row (so A12-narrow-set's
#       exact multiset is the one source for the row), and each key's extras are EXACTLY the
#       non-NARROW_SECRETS names the job references (an unused extra is RED).
#       A12-arm-token: no parsed string of any workflow, and no other file under .github, spells the
#       retired Inngest arm token's repo secret or its Terraform address. No exception: both were destroyed on
#       2026-12-27 (#12158). RESIDUAL, not checked: a YAML comment in a workflow; an escaped name in any other
#       file; a name built from parts; the token's Doppler name (inngest-cutover-arm); a file behind a symlinked folder; the same token under another resource
#       name or a block in another Terraform root (refused at most by the advisory infra suite).
#       RESIDUAL, not checked: what the soleur-deploy-channel project itself holds (a broad credential
#       seeded there is exported by the narrow arm); a credential that reaches a later step through an
#       artifact, a job output or a non-`secrets` context; a `secrets` reference other than
#       `secrets.NAME`, or `secrets: inherit` to a remote workflow, in a job that is not narrow;
#       Terraform inside a script a narrow job runs; what MIXED_OK's broad load and its extras reach
#       (reviewed by hand); an OIDC or write-all permission, a non-literal or self-hosted runner, a
#       `container`, a committed BASH_ENV, the pre-load checkout's ref/repository, and the trigger set;
#       any further spelling that makes this walk read something other than what GitHub reads (ruling
#       R10 says when to reopen).
#       RESIDUAL, pre-existing shapes tracked by #13339: (1) a second infra-credentials load after
#       the narrow load, fed from env.*; (2) the composite actions mint-infra-app-token and
#       cf-tunnel-*-bridge, fed from env.*; (3) doppler CLI commands after the narrow load; (4) an
#       actions/cache restore after the load; (5) a remote reusable-workflow callee; (6) a new job
#       with `environment: deploy-channel` and no loader call.
#  (11) the load drive: every narrow call's parsed inputs go through the action's real load body under
#       a stub doppler that admits only the narrow project and the deploy-channel token (A11-narrow-call,
#       A11-narrow-count). The load never uses a broad or legacy token passed beside the narrow project,
#       and refuses an empty deploy-channel token before any Doppler call (A11-narrow-refusal); a wrong
#       token fails the load (A11-stub-authenticates).
#
# Mutation rows sed a copy of one input (a workflow, the action, or this suite's analyzer), prove the
# copy differs, and require the named check RED (or OK, where the row says so).
# EXIT-STATUS RULE: every analyzer run goes through run_analyzer() and every driver run through
# drive(), the one place each is invoked. A
# non-zero exit becomes ONE line `CRASH rc=N: …`, which no anchored ^OK/^RED grep matches, so a crash
# is never read as a verdict.
#
# Run: bash tests/scripts/test-cf-account-migration-scope.sh
# shellcheck disable=SC2016 # single-quoted sed/python programs expand later, on purpose
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
WFDIR="$REPO/.github/workflows"
ACTION="$REPO/.github/actions/infra-credentials/action.yml"

PASS=0
FAIL=0
CASES=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
ok() { CASES=$((CASES + 1)); pass "$1"; }
no() { CASES=$((CASES + 1)); fail "$1"; }

_pc_p=$PASS; _pc_f=$FAIL; _pc_c=$CASES
ok "instrument self-test" >/dev/null
no "instrument self-test" >/dev/null
if (( PASS != _pc_p + 1 || FAIL != _pc_f + 1 || CASES != _pc_c + 2 )); then
  printf '[FATAL] instrument self-test: pass()/fail() did not move their counters\n' >&2
  exit 2
fi
PASS=$_pc_p; FAIL=$_pc_f; CASES=$_pc_c

for f in "$ACTION" "$WFDIR/canary-status.yml" "$WFDIR/cutover-inngest.yml" "$WFDIR/apply-github-infra.yml" "$WFDIR/auto-label-security.yml"; do
  [[ -f "$f" ]] || { printf '[FATAL] missing input %s\n' "$f" >&2; exit 2; }
done
python3 -c 'import yaml' 2>/dev/null || { printf '[FATAL] need python3 + PyYAML\n' >&2; exit 2; }

WORK="$(mktemp -d "${TMPDIR%/}/narrow-load-test.XXXXXXXX")"
case "$WORK" in /*/*) ;; *) printf '[FATAL] bad work dir %s\n' "$WORK" >&2; exit 2 ;; esac
trap 'rm -rf "$WORK"' EXIT

ANALYZER="$WORK/analyze.py"
cat > "$ANALYZER" <<'PY'
"""argv: <workflows dir> <action.yml> <repo root>. Prints one line per check: `OK <id> <msg>` or `RED <id> <msg>`."""
import os, re, sys, glob
import yaml

class Loader(getattr(yaml, "CSafeLoader", yaml.SafeLoader)):
    """A file this loader cannot read whole does not parse: no key may be lost to another (YAML 1.1
    equal keys, a shadowed merge), and a scalar's tag must be !!str or what its plain text resolves to.
    A tagged collection is left to strings()."""
    def construct_mapping(self, node, deep=False):
        m = super().construct_mapping(node, deep=deep)
        if len(m) != len(node.value):
            raise yaml.constructor.ConstructorError(None, None, "a mapping loses a key", node.start_mark)
        return m
    def construct_scalar(self, node):
        if not isinstance(node, yaml.ScalarNode) or node.tag not in (
                "tag:yaml.org,2002:str", self.resolve(yaml.ScalarNode, node.value, (True, False))):
            raise yaml.constructor.ConstructorError(None, None, "an explicit tag changes a value", node.start_mark)
        return super().construct_scalar(node)
def why(e): return " ".join((str(e) or repr(e)).split())[:200]  # any constructor error, ValueError included
wfdir, action_path, repo_root = sys.argv[1:4]

def out(kind, cid, msg): print("%s %s %s" % (kind, cid, msg))

def join_continuations(body):
    return re.sub(r"\\\n", " ", body)

def normal_text(body):
    """Shell text outside quotes, comments and heredoc bodies; `$( … )` inside double quotes kept.
    Same length and line layout as join_continuations(body), so offsets map back to the raw text."""
    body = join_continuations(body)
    st, heredoc = ["n"], None
    lines = body.split("\n")
    text_out = []
    pending_tags = []
    for line in lines:
        if heredoc:
            if line.strip() == heredoc[0] or (heredoc[1] and line.lstrip("\t") == heredoc[0]):
                heredoc = None
            text_out.append("")
            continue
        buf = []
        i, n = 0, len(line)
        while i < n:
            c = line[i]
            top = st[-1]
            if top in ("n", "sub"):
                if c == "#" and (i == 0 or line[i - 1] in " \t;&|("):
                    break
                if c == "'":
                    st.append("s"); buf.append(" "); i += 1; continue
                if c == '"':
                    st.append("d"); buf.append(" "); i += 1; continue
                if top == "sub" and c == ")":
                    st.pop(); buf.append(c); i += 1; continue
                if line.startswith("$(", i):
                    st.append("sub"); buf.append("$("); i += 2; continue
                m = re.match(r"<<(-?)\s*['\"]?([A-Za-z_][A-Za-z0-9_]*)['\"]?", line[i:])
                if m and not line.startswith("<<<", i) and (i == 0 or line[i - 1] != "<"):
                    pending_tags.append((m.group(2), m.group(1) == "-"))
                    buf.append(" " * len(m.group(0))); i += len(m.group(0)); continue
                buf.append(c); i += 1; continue
            if top == "s":
                if c == "'":
                    st.pop()
                buf.append(" "); i += 1; continue
            if top == "d":
                if c == "\\" and i + 1 < n:
                    buf.append("  "); i += 2; continue
                if c == '"':
                    st.pop(); buf.append(" "); i += 1; continue
                if line.startswith("$(", i):
                    st.append("sub"); buf.append("$("); i += 2; continue
                buf.append(" "); i += 1; continue
        text_out.append("".join(buf))
        if pending_tags and st[-1] in ("n", "sub"):
            heredoc = pending_tags[0]; pending_tags = []
    return "\n".join(text_out)

TF_CMD = re.compile(
    r"(?:^|[;&|(!]|\$\(|\bthen\b|\bdo\b|\belse\b|--)\s*(?:[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*(?:timeout\s+\S+\s+)?"
    r"terraform\s+(?:-chdir=\S+\s+)?(?:plan|apply|import|state\s+(?:rm|mv|push))\b", re.M)
# Broker-mediated terraform (#9294): `doppler-read.sh tf|tfapply` cds to the web-platform infra
# root BY CONSTRUCTION and execs terraform with the caller's argv there, so the CAPABILITY is a
# root terraform invocation regardless of which verb follows — wrappers like kr_tf pass the verb
# through "$@", invisible statically. The path is quoted in practice (blanked in normal_text),
# so this regex runs on the RAW text and the match is admitted only when the MODE TOKEN survives
# at the same offset in normal text — quoted prose (recovery instructions echo the command
# verbatim) and comments blank it there and exclude themselves.
TF_BROKER = re.compile(
    r'doppler-read\.sh"?\s+(tf|tfapply)\b')

def analyze_workflow(doc):
    """-> the ids of the jobs with a run step that holds an inline terraform command (TF_CMD) or an
    admitted doppler-read.sh broker call (TF_BROKER), in whatever directory it runs."""
    res = []
    for jid, job in ((doc or {}).get("jobs") or {}).items():
        if not isinstance(job, dict): continue
        for s in job.get("steps") or []:
            if not isinstance(s, dict) or not s.get("run"): continue
            raw = join_continuations(str(s["run"]))
            nt = normal_text(str(s["run"]))
            nt_lines = nt.split("\n")
            def admitted(m):
                ln = raw[:m.start(1)].count("\n")
                col = m.start(1) - (raw.rfind("\n", 0, m.start(1)) + 1)
                return ln < len(nt_lines) and nt_lines[ln][col:col + len(m.group(1))] == m.group(1)
            if TF_CMD.search(nt) or any(admitted(m) for m in TF_BROKER.finditer(raw)):
                res.append(jid); break
    return res

# A cache of scan() in NARROW_SCOPE_CACHE, keyed by content (the whole analyzer, the action's bytes, the
# file's name and bytes), so the mutation rows, which change one file each, redo only that file. A mutated
# copy of any of them never gets an answer computed without the mutation.
import datetime, hashlib, pickle
CACHE = os.environ.get("NARROW_SCOPE_CACHE", "")
SELF = open(os.path.abspath(__file__), "rb").read()
ACTION_TEXT = open(action_path).read()
def cached(name, parts, fn):
    """fn(), or its stored value for the same <name> and byte strings (each hashed with its length)."""
    if not CACHE: return fn()
    h = hashlib.sha256()
    for p in parts: h.update(b"%d:" % len(p)); h.update(p)
    path = os.path.join(CACHE, name + "." + h.hexdigest())
    if os.path.exists(path):
        with open(path, "rb") as fh: return pickle.load(fh)
    v = fn()
    with open(path, "wb") as fh: pickle.dump(v, fh)
    return v
def read_doc(t):
    """-> (doc, why it does not parse or None, analyze_workflow's jobs when the text can hold terraform)"""
    try: doc = yaml.load(t, Loader=Loader) or {}
    except Exception as e: return {}, why(e), []
    return doc, None, analyze_workflow(doc) if "terraform" in t or "infra-credentials" in t else []
raws = {}
for f in sorted(glob.glob(os.path.join(wfdir, "*.yml")) + glob.glob(os.path.join(wfdir, "*.yaml"))):
    with open(f, "rb") as fh: raws[os.path.basename(f)] = fh.read()
def text(rel):
    with open(os.path.join(wfdir, rel)) as fh: return fh.read()
def parsed(rel): return read_doc(text(rel))

action = yaml.load(ACTION_TEXT, Loader=Loader)
inputs = set((action.get("inputs") or {}).keys())
CANON = "./.github/actions/infra-credentials"
NARROW_WITH = {"doppler-project": "soleur-deploy-channel",
               "doppler-token-deploy-channel": "${{ secrets.DOPPLER_TOKEN_DEPLOY_CHANNEL }}"}
def classify(step):
    """None: not a loader call. Else broad | narrow | unclassified. Actions input names are
    case-insensitive, so a key that is not a declared input EXACTLY is unclassified."""
    uses = str(step.get("uses") or "").strip() if isinstance(step, dict) else ""
    if "infra-credentials" not in uses.lower(): return None
    w = step.get("with")
    w = {} if w is None else w
    if uses != CANON or not isinstance(w, dict) or set(w) - inputs: return "unclassified"
    if w == NARROW_WITH: return "narrow"
    if w.get("doppler-project") in (None, "", "soleur-infra-privileged"):
        return "broad"
    return "unclassified"
def loader_uses(step):
    """classify()'s input test, restated: a step whose parsed `uses` names the loader. A loader call
    that classify() returns None for is unclassified (A12-classify), so a classifier regression cannot
    drop calls from every count below without a red line."""
    return isinstance(step, dict) and "infra-credentials" in str(step.get("uses") or "").lower()

TF_INVOKE = re.compile(
    r"(?:^|[;&|(!{]|\$\(|\bthen\b|\bdo\b|\belse\b|--)\s*"
    r"(?:(?:sudo|exec|command|time|nohup)\s+|(?:timeout|env)(?:\s+(?:-[uk]\s+\S+|-\S+|[A-Za-z_][A-Za-z0-9_]*=\S*|\d\S*))*\s+)*"
    r"(?:[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*terraform\s+(?:-chdir=\S+\s+(?!-chdir=))?(?!-chdir=)"
    r"(?!(?:output|show|version|fmt|validate|providers|console|graph|init|-version|-help|--version|--help)\b)\S", re.M)

# (12) #9294: the narrow arm reads only the deploy-channel project. So every loader call is
# classified, the narrow ones are a reviewed set, and a narrow job holds no other credential.
NARROW_WANT = sorted([
    ("canary-status.yml", "read-canary-status"), ("cutover-inngest.yml", "cutover"),
    ("deploy-inngest-image.yml", "deploy"), ("inngest-key-rotate.yml", "redeploy"),
    ("inngest-link-flip.yml", "flip"), ("key-rotate.yml", "redeploy"),
    ("restart-inngest-server.yml", "restart"),
    ("scheduled-followthrough-sweeper.yml", "sweep-deploy-channel"),
    ("scheduled-inngest-health.yml", "probe"),
    ("web-platform-release.yml", "deploy"), ("web-platform-release.yml", "verify-peer-deploy"),
    ("web-worktree-flush.yml", "count"),
])
# The ONE reviewed mixed job, mapped to the secrets it may reference beyond NARROW_SECRETS. Before its
# narrow load, cutover-inngest.yml/cutover installs Doppler and, for op=backup, makes a broad load
# (secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED). It is mixed on more ops than backup: its webhook run step
# binds secrets.DOPPLER_TOKEN on every op, and its one gated export step binds
# secrets.DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE on rollback and resume. MIXED_OK relaxes ONE condition of A12-narrow-jobs for it (the steps before the narrow load);
# its secret list stays closed (NARROW_SECRETS plus exactly these extras) and every other condition
# holds. A12-mixed-ok: each key is a reviewed NARROW_WANT row, and each key's extras are EXACTLY the
# non-NARROW_SECRETS names that job references (an unused extra is RED too).
MIXED_OK = {("cutover-inngest.yml", "cutover"): {"DOPPLER_TOKEN_INFRA_PRIVILEGED", "DOPPLER_TOKEN", "DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE"}}
NARROW_SECRETS = {
    "DOPPLER_TOKEN_DEPLOY_CHANNEL", "GITHUB_TOKEN", "RESEND_API_KEY", "SUPABASE_ACCESS_TOKEN",
    "BETTERSTACK_QUERY_HOST", "BETTERSTACK_QUERY_USERNAME", "BETTERSTACK_QUERY_PASSWORD",
    "SENTRY_INGEST_DOMAIN", "SENTRY_PROJECT_ID", "SENTRY_PUBLIC_KEY",
}
# The whole step envelope: an `if`, `continue-on-error` or `env` here would let the job run on past a
# skipped or failed load, or blank a name the load reads.
NARROW_STEP_KEYS = {"name", "id", "uses", "with", "timeout-minutes"}
# Quote-aware, as the Actions reader is: a }} inside a 'literal' does not end the expression (a
# doubled quote is two adjacent literals). secret_problems counts openings, so one that the pattern
# cannot read is RED.
EXPR = re.compile(r"\$\{\{((?:'[^']*'|[^'])*?)\}\}", re.S)
SECRET_TOKEN = re.compile(r"(?<![A-Za-z0-9_-])secrets(?![A-Za-z0-9_-])", re.I)
SECRET_REF = re.compile(r"secrets\.([A-Za-z_][A-Za-z0-9_]*)(?![A-Za-z0-9_.-])")
CHANNEL_TOKEN = "DOPPLER_TOKEN_DEPLOY_CHANNEL"
ARM_NAMES = ("DOPPLER_TOKEN_INNGEST_ARM", "INNGEST_ARM_WRITE")
def names_arm(s):
    u = s.upper()
    return any(n in u for n in ARM_NAMES)
def strings(x):
    if isinstance(x, dict):
        for k, v in x.items():
            yield from strings(k); yield from strings(v)
    elif isinstance(x, list):
        for v in x: yield from strings(v)
    elif isinstance(x, str):
        yield x
    elif x is not None and not isinstance(x, (bool, int, float, datetime.date)):  # a datetime is a date
        # A tagged collection (!!set, !!pairs, !!omap) or !!binary hides its values from this walk, and
        # the runner ignores the tag: fail closed as an unreadable expression and an extra token mention.
        yield "${{ unreadable YAML value, " + CHANNEL_TOKEN
def secret_names(x):
    """The names x references as secrets.NAME."""
    return {r.group(1) for t in strings(x) for e in EXPR.findall(t)
            for m in SECRET_TOKEN.finditer(e) for r in [SECRET_REF.match(e, m.start())] if r}
def secret_problems(x, allowed):
    """Every secrets reference must be secrets.NAME with NAME in allowed; an unreadable expression is red."""
    for t in strings(x):
        found = EXPR.findall(t)
        if t.count("${{") != len(found):
            yield "an expression check (12) cannot read (close every ${{ outside a string literal): " + t.strip()[:80]
        for e in found:
            for m in SECRET_TOKEN.finditer(e):
                r = SECRET_REF.match(e, m.start())
                if not r or r.group(1) not in allowed:
                    yield "secret reference outside NARROW_SECRETS and the job's MIXED_OK extras (add only a name that cannot read Doppler, R2, AWS or Terraform state): " + e.strip()[:80]
def scan(rel):
    """One workflow's share of every count and list below: a function of this file, the action's inputs,
    the workflow's name and its text, and nothing else (its result is cached on exactly those)."""
    calls, narrow, unclassified, bad12, narrow_jobs, token_bad, mixed_used, arm_bad = 0, [], [], [], 0, [], {}, []
    # Every workflow, parsed: a text filter cannot see an escaped spelling. A file that does not parse is
    # RED (A12-token): its raw text cannot show an escaped name.
    doc, bad, tf_jobs = parsed(rel)
    if bad: token_bad.append("%s: does not parse, so it cannot be checked (%s)" % (rel, bad))
    jobs = doc.get("jobs") if isinstance(doc, dict) else None
    here = 0
    for jid, job in (jobs or {}).items() if isinstance(jobs, dict) else []:
        steps = (job.get("steps") or []) if isinstance(job, dict) else []
        kinds = [classify(s) for s in steps]
        calls += sum(k is not None for k in kinds)
        here += kinds.count("narrow")
        narrow += [(rel, jid)] * kinds.count("narrow")
        unclassified += ["%s/%s step %d" % (rel, jid, i) for i, k in enumerate(kinds) if k == "unclassified"]
        unclassified += ["%s/%s step %d (classify() returned None for a loader call)" % (rel, jid, i)
                         for i, (s, k) in enumerate(zip(steps, kinds)) if k is None and loader_uses(s)]
        if "narrow" not in kinds: continue
        narrow_jobs += 1
        mixed = (rel, jid) in MIXED_OK
        if mixed: mixed_used[(rel, jid)] = secret_names([job, doc.get("env")]) - NARROW_SECRETS
        where = "%s/%s: " % (rel, jid)
        before = steps[:kinds.index("narrow")]
        if not mixed and any(not isinstance(s, dict) or "run" in s or not str(s.get("uses", "")).startswith("actions/checkout@") for s in before):
            bad12.append(where + "a step other than checkout runs before the narrow load")
        for s, k in zip(steps, kinds):
            if k == "narrow" and set(s) - NARROW_STEP_KEYS:
                bad12.append(where + "the narrow load step has keys outside NARROW_STEP_KEYS (an if, env or continue-on-error there would hide a skipped or failed load): %s" % sorted(set(s) - NARROW_STEP_KEYS))
        runs = [str(s.get("run") or "") for s in steps if isinstance(s, dict)]
        if TF_INVOKE.search("\n".join(normal_text(r) for r in runs)) or jid in tf_jobs:
            bad12.append(where + "runs an inline terraform command")
        trig = doc.get("on", doc.get(True))
        if "workflow_call" in (trig if isinstance(trig, (dict, list)) else [trig]):
            bad12.append(where + "the workflow is callable (workflow_call can remap a secret name)")
        for e in secret_problems([job, doc.get("env")], NARROW_SECRETS | MIXED_OK.get((rel, jid), set())):
            bad12.append(where + e)
    # The deploy-channel token may be named only as a narrow step's input: without the token there is no
    # narrow load, whatever path the loader is called by.
    got = sum(s.upper().count(CHANNEL_TOKEN) for s in strings(doc))
    if any(names_arm(s) for s in strings(doc)): arm_bad.append(rel)
    if got != here: token_bad.append("%s: %s has %d mentions, %d narrow loads" % (rel, CHANNEL_TOKEN, got, here))
    return calls, narrow, unclassified, bad12, narrow_jobs, token_bad, mixed_used, arm_bad, bad
calls, narrow, unclassified, bad12, narrow_jobs, token_bad, mixed_used, arm_bad = 0, [], [], [], 0, [], {}, []
for n in sorted(os.listdir(wfdir)):
    if n.lower().endswith((".yml", ".yaml")) and n not in raws:
        token_bad.append("%s: a workflow file name the glob skips, so it cannot be checked" % n)
for rel in sorted(raws):
    r = cached("scan", [SELF, ACTION_TEXT.encode(), rel.encode(), raws[rel]], lambda: scan(rel))
    calls += r[0]; narrow += r[1]; unclassified += r[2]; bad12 += r[3]; narrow_jobs += r[4]
    token_bad += r[5]; mixed_used.update(r[6]); arm_bad += r[7]
    if r[8] and re.search(b"terraform|infra-credentials", raws[rel]):
        out("RED", "parse", "%s does not parse: %s" % (rel, r[8]))
for d, _, fs in os.walk(os.path.join(repo_root, ".github")):
    reld = os.path.relpath(d, repo_root)
    loader = reld == ".github/actions/infra-credentials"  # it names the deploy-channel token; nothing may name the arm token
    for n in sorted(fs):
        if reld == ".github/workflows" and n.endswith((".yml", ".yaml")) and not n.startswith("."): continue
        if not os.path.isfile(os.path.join(d, n)): continue
        with open(os.path.join(d, n), errors="replace") as fh:
            raw = fh.read().upper()
            if names_arm(raw): arm_bad.append("%s/%s" % (reld, n))
            if CHANNEL_TOKEN in raw and not loader: token_bad.append("%s/%s: mentions %s outside a workflow" % (reld, n, CHANNEL_TOKEN))
for f in sorted(glob.glob(os.path.join(repo_root, ".github/actions/*/action.y*ml"))):
    comp = yaml.load(open(f).read(), Loader=Loader) or {}
    for i, s in enumerate(((comp.get("runs") or {}).get("steps")) or []):
        if classify(s): unclassified.append("%s step %d (a composite action calls the loader)" % (os.path.relpath(f, repo_root), i))
out("RED" if unclassified else "OK", "A12-classify",
    ("loader calls that are neither broad (doppler-project absent, empty or soleur-infra-privileged, declared inputs only) nor exactly the two narrow inputs: " + "; ".join(unclassified[:5])) if unclassified
    else "every loader call in every workflow is broad or narrow")
out("RED" if token_bad else "OK", "A12-token", ("a token outside a narrow load step, or a file that cannot be checked: " + "; ".join(token_bad[:5])) if token_bad
    else "the deploy-channel token appears only as a narrow load's input")
out("RED" if arm_bad else "OK", "A12-arm-token", ("%s is spelled by: " % " or ".join(ARM_NAMES) + "; ".join(arm_bad[:5])) if arm_bad
    else "no workflow string and no other file under .github spells the retired Inngest arm token's secret or address")
narrow.sort()
extra = [p for p in sorted(set(narrow)) if narrow.count(p) > NARROW_WANT.count(p)]
missing = [p for p in sorted(set(NARROW_WANT)) if NARROW_WANT.count(p) > narrow.count(p)]
out("RED" if narrow != NARROW_WANT else "OK", "A12-narrow-set",
    ("extra=%s missing=%s: edit NARROW_WANT, and the 12 in A11-narrow-count, only after checking the job needs no Terraform state" % (extra, missing))
    if narrow != NARROW_WANT else "the %d narrow calls are the reviewed rows" % len(narrow))
out("RED" if bad12 else "OK", "A12-narrow-jobs", "; ".join(bad12[:5]) if bad12
    else "%d narrow jobs run no inline terraform and reference only the closed secret list (reviewed mixed job: %s)" % (narrow_jobs, sorted(MIXED_OK)))
mixed_bad = ["%s/%s is not a reviewed narrow row in NARROW_WANT" % k for k in sorted(set(MIXED_OK) - set(NARROW_WANT))]
mixed_bad += ["%s/%s: extras %s, but the job references %s outside NARROW_SECRETS" % (k + (sorted(v), sorted(mixed_used.get(k, set()))))
              for k, v in sorted(MIXED_OK.items()) if v != mixed_used.get(k, set())]
out("RED" if mixed_bad else "OK", "A12-mixed-ok", "; ".join(mixed_bad[:5]) if mixed_bad
    else "MIXED_OK %s: each key is a reviewed narrow row and its extras are exactly the job's other secrets" % sorted(MIXED_OK))
out("RED" if narrow_jobs < 10 else "OK", "A12-floor", "%d narrow jobs checked (floor 10: lower it only with a reviewed removal)" % narrow_jobs)
# 58 when measured (#10582 G1b PR-C: 59 less the 1 call the retired ci_ssh_token_replace job held; earlier 61 less 2 at #12931 Phase 5).
out("RED" if calls < 58 else "OK", "A12-total", "%d loader calls read (floor 58: lower it only with a reviewed removal)" % calls)
PY

mkdir -p "$WORK/cache"
# run_analyzer <wfdir> <action> <repo root>: the ONLY place the analyzer runs (ANA=<copy> runs a
# mutated copy). Its exit status is never dropped: a non-zero exit replaces the whole output with ONE
# line `CRASH rc=N: <output, newlines shown as ' | '>`, which no anchored ^OK/^RED grep matches, so a
# crash is never read as a verdict.
run_analyzer() {
  local o rc=0
  o="$(NARROW_SCOPE_CACHE="$WORK/cache" python3 "${ANA:-$ANALYZER}" "$@" 2>&1)" || rc=$?
  if (( rc != 0 )); then printf 'CRASH rc=%s: %s\n' "$rc" "${o//$'\n'/ | }"; else printf '%s\n' "$o"; fi
}
analyze() { run_analyzer "$1" "$2" "${3:-$REPO}"; } # <wfdir> <action> [repo root]

# ── the real tree ──────────────────────────────────────────────────────────────────────────
REAL_OUT="$WORK/real.out"
analyze "$WFDIR" "$ACTION" > "$REAL_OUT"
while IFS= read -r line; do
  kind="${line%% *}"; rest="${line#* }"
  case "$kind" in
    OK) ok "$rest" ;;
    RED) no "$rest" ;;
    *) no "analyzer emitted an unexpected line: $line" ;;
  esac
done < "$REAL_OUT"
for id in A12-classify A12-token A12-arm-token A12-narrow-set A12-narrow-jobs A12-mixed-ok A12-floor A12-total; do
  grep -q "^OK $id " "$REAL_OUT" || grep -q "^RED $id " "$REAL_OUT" || no "check $id never ran"
done

# ── (11) the load drive ────────────────────────────────────────────────────────────────────
DRIVER="$WORK/drive.py"
cat > "$DRIVER" <<'PY'
"""Drives every narrow loader call's parsed inputs through the action's real load body. OK/RED lines;
anything it cannot render is FATAL (a non-zero exit, which drive() turns into one CRASH line)."""
import glob, json, os, re, shutil, subprocess, sys
import yaml
Loader = getattr(yaml, "CSafeLoader", yaml.SafeLoader)
wfdir, action_path, work, real_action_path = sys.argv[1:5]
TOKEN = "fixture-deploy-channel-token"
NARROW_KEYS = {"doppler-project", "doppler-token-deploy-channel"}
def out(kind, cid, msg): print("%s %s %s" % (kind, cid, msg))
def fatal(msg): sys.exit("[FATAL] " + msg)
EXPR = re.compile(r"\$\{\{\s*(.*?)\s*\}\}", re.S)

# (#13696, T2) Single-source RULED_SHELL from the pristine repo action.yml (never the mutated
# candidate action_path) so shell upgrades in infra-credentials/action.yml do not require a 5th
# hardcoded literal here while mutated-shell drive_row checks still fail closed.
real_action = yaml.load(open(real_action_path).read(), Loader=Loader)
real_steps = real_action["runs"]["steps"]
RULED_SHELL = real_steps[1].get("shell") if len(real_steps) == 2 else None
if not (isinstance(RULED_SHELL, str) and RULED_SHELL.startswith("/usr/bin/env ")
        and real_steps[0].get("shell") == RULED_SHELL and "{0}" in RULED_SHELL):
    fatal("pristine action.yml shell is not a hardened /usr/bin/env launch string")

action = yaml.load(open(action_path).read(), Loader=Loader)
steps = action["runs"]["steps"]
# The reviewed shape: install, then load. This drive runs the load body itself, so an `if:`, another
# shell or an extra step in the action would change a real run and not this one. The install body is
# not read. (#13627) Both steps' shell must match the ruled launch string, and the body runs under
# that string, split on whitespace with {0} replaced, as infra-credentials.test.sh's shell_argv does.
if not (len(steps) == 2 and set(steps[0]) == {"name", "shell", "env", "run"} and steps[1].get("id") == "load"
        and set(steps[1]) == {"name", "id", "shell", "env", "run"}
        and steps[0]["shell"] == RULED_SHELL and steps[1]["shell"] == RULED_SHELL):
    fatal("action.yml is not the reviewed install, load shape: review the change, then update this check")
load = steps[1]
LOAD_ARGV = load["shell"].split()
DEFAULTS = {k: str((v or {}).get("default", "")) for k, v in action["inputs"].items()}

def scalar(v): return {True: "true", False: "false", None: ""}.get(v, str(v)) if isinstance(v, (bool, type(None))) else str(v)
def caller_value(v):
    """A caller-side with/env value: our token, synthetic secrets, empty vars, anything else non-empty."""
    def sub(m):
        e = m.group(1)
        if e == "secrets.DOPPLER_TOKEN_DEPLOY_CHANNEL": return TOKEN
        if re.fullmatch(r"secrets\.[A-Za-z_][A-Za-z0-9_]*", e): return "synthetic-" + e[8:].lower()
        if re.fullmatch(r"vars\.[A-Za-z_][A-Za-z0-9_]*", e): return ""
        return "expression-value"
    return EXPR.sub(sub, scalar(v))
def action_env(env, w):
    """The load step's own env map, over exactly the form it uses today (`${{ inputs.NAME }}`)."""
    inp = dict(DEFAULTS); inp.update(w)
    res = {}
    for k, v in (env or {}).items():
        v = scalar(v)
        m = EXPR.fullmatch(v)
        if not m:
            if "${{" in v: fatal("env %s: unrendered expression %r" % (k, v))
            res[k] = v; continue
        mi = re.fullmatch(r"inputs\.([a-z][a-z0-9-]*)", m.group(1))
        if mi and mi.group(1) in inp: res[k] = inp[mi.group(1)]
        else: fatal("action.yml env %s: unknown expression form %r; add the form to action_env()" % (k, m.group(1)))
    return res

# ── the stub doppler: it serves the payload only for the narrow project's exact argv and token ──
bind = os.path.join(work, "bin")
os.makedirs(bind)
calls_log, payload = os.path.join(work, "calls"), os.path.join(work, "payload.json")
def stub(name, body):
    p = os.path.join(bind, name)
    with open(p, "w") as fh: fh.write("#!/bin/bash\nset -u\n" + body)
    os.chmod(p, 0o755)
stub("doppler", """printf 'doppler %%s\\n' "$*" >> '%s'
[[ "$*" == "secrets download --no-file --format json -p soleur-deploy-channel -c prd" ]] || exit 64
[[ "${DOPPLER_TOKEN:-}" == '%s' ]] || exit 64
cat '%s'
""" % (calls_log, TOKEN, payload))
PATH = ":".join([bind, os.path.dirname(shutil.which("jq") or fatal("need jq")), "/usr/bin", "/bin"])

def parse_kv(path):
    res, lines, i = {}, open(path).read().split("\n"), 0
    while i < len(lines):
        m = re.fullmatch(r"([A-Za-z_][A-Za-z0-9_]*)<<(.+)", lines[i])
        if m:
            j = lines.index(m.group(2), i + 1)
            res[m.group(1)] = "\n".join(lines[i + 1:j]); i = j + 1; continue
        if "=" in lines[i]:
            k, v = lines[i].split("=", 1); res[k] = v
        i += 1
    return res
def bash(body, env, n):
    f = os.path.join(work, n + ".sh")
    with open(f, "w") as fh: fh.write(body)
    r = subprocess.run([f if t == "{0}" else t for t in LOAD_ARGV], env=env,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60, cwd=work)
    return r.returncode, r.stdout

PAYLOAD = {"FIXTURE_CHANNEL_KEY": "fixture-channel-value"}
def drive(w, job_env, data=PAYLOAD):
    """The load step. -> (rc, output, source, payload_arrived, doppler_called)"""
    with open(payload, "w") as fh: json.dump(data, fh)
    gh_env, gh_out = os.path.join(work, "gh_env"), os.path.join(work, "gh_out")
    for p in (gh_env, gh_out, calls_log): open(p, "w").close()
    env = dict(job_env)
    env.update(PATH=PATH, HOME=work, TMPDIR=work, RUNNER_TEMP=work, GITHUB_STEP_SUMMARY=os.devnull)
    env.update(action_env(load["env"], w), GITHUB_ENV=gh_env, GITHUB_OUTPUT=gh_out)
    rc, o = bash(load["run"], env, "load")
    exported, source = parse_kv(gh_env), parse_kv(gh_out).get("source", "")
    called = any(l.startswith("doppler ") for l in open(calls_log).read().splitlines())
    return rc, o, source, all(exported.get(k) == v for k, v in data.items()), called
def tail(o): return (o or "").strip().splitlines()[-2:]

narrow = []
for f in sorted(glob.glob(os.path.join(wfdir, "*.yml")) + glob.glob(os.path.join(wfdir, "*.yaml"))):
    t = open(f).read()
    if "infra-credentials" not in t: continue
    doc, rel = yaml.load(t, Loader=Loader) or {}, os.path.basename(f)
    for jid, job in (doc.get("jobs") or {}).items():
        for i, s in enumerate(job.get("steps") or []):
            if "infra-credentials" not in str(s.get("uses") or ""): continue
            w = {k: caller_value(v) for k, v in (s.get("with") or {}).items()}
            if set(w) != NARROW_KEYS: continue
            je = {}
            for src in (doc.get("env"), job.get("env"), s.get("env")):
                je.update({k: caller_value(v) for k, v in (src or {}).items()})
            narrow.append((rel, jid, i, w, je))
for rel, jid, i, w, je in narrow:
    rc, o, source, arrived, _ = drive(w, je)
    good = rc == 0 and source == "tier_b_deploy_channel" and arrived
    out("OK" if good else "RED", "A11-narrow-call", "%s/%s step %d: load rc=%s source=%s payload=%s%s" % (
        rel, jid, i, rc, source or "-", arrived, "" if good else " %s" % tail(o)))
out("OK" if len(narrow) == 12 else "RED", "A11-narrow-count", "%d narrow calls driven (this count and NARROW_WANT both say 12)" % len(narrow))
# The load's own refusals on the narrow arm (the stub admits only the deploy-channel token, so a load
# that used the broad or legacy token fails here).
base = {"doppler-project": "soleur-deploy-channel", "doppler-token-deploy-channel": TOKEN}
for name, val in (("doppler-token-infra-privileged", "synthetic-broad"), ("doppler-token-legacy", "synthetic-legacy")):
    rc, o, source, arrived, _ = drive(dict(base, **{name: val}), {})
    good = rc == 0 and source == "tier_b_deploy_channel" and arrived and "are not used to load" in o
    out("OK" if good else "RED", "A11-narrow-refusal", "a %s passed beside the narrow project is not used to load: load rc=%s source=%s%s" % (
        name, rc, source or "-", "" if good else " %s" % tail(o)))
rc, o, source, _, called = drive(dict(base, **{"doppler-token-deploy-channel": ""}), {})
good = rc != 0 and "verdict=no_credential_source" in o and not called and not source
out("OK" if good else "RED", "A11-narrow-refusal", "an empty deploy-channel token is refused before any Doppler call, with no fallback: load rc=%s doppler_called=%s" % (rc, called))
rc, *_ = drive(dict(base, **{"doppler-token-deploy-channel": "wrong"}), {})
out("OK" if rc != 0 else "RED", "A11-stub-authenticates", "a wrong deploy-channel token fails the load (rc=%s)" % rc)
PY
drive() { # <name> <action>: driver lines; a crash is one CRASH line (never read as a verdict)
  local o rc=0
  mkdir -p "$WORK/drive.$1"
  o="$(python3 "$DRIVER" "$WFDIR" "$2" "$WORK/drive.$1" "$ACTION" 2>&1)" || rc=$?
  if (( rc != 0 )); then printf 'CRASH rc=%s: %s\n' "$rc" "${o//$'\n'/ | }"; else printf '%s\n' "$o"; fi
}
DRIVE_OUT="$WORK/drive.out"
drive real "$ACTION" > "$DRIVE_OUT"
while IFS= read -r line; do
  kind="${line%% *}"; rest="${line#* }"
  case "$kind" in
    OK) ok "$rest" ;;
    RED) no "$rest" ;;
    *) no "load drive emitted an unexpected line: $line" ;;
  esac
done < "$DRIVE_OUT"
for id in A11-narrow-call A11-narrow-count A11-narrow-refusal A11-stub-authenticates; do
  grep -qE "^(OK|RED) $id " "$DRIVE_OUT" || no "check $id never ran"
done
# drive_row <label> <sed-expr> <expected line regex>: a mutated action through the drive.
drive_row() {
  local n; n="$(printf '%s' "$1" | tr -c 'A-Za-z0-9' '_')"
  sed -E "$2" "$ACTION" > "$WORK/drive-$n.yml"
  if cmp -s "$ACTION" "$WORK/drive-$n.yml"; then no "MUT $1: did not land"
  elif grep -qE "$3" <<<"$(drive "$n" "$WORK/drive-$n.yml")"; then ok "MUT $1: caught by the load drive"
  else no "MUT $1: the load drive stayed green"; fi
}
# drive_row must be able to fail: a landed mutation whose expected line the drive never prints, and a
# sed that does not land.
_pc_p=$PASS; _pc_f=$FAIL; _pc_c=$CASES
drive_row "control drive wrong verdict" 's#^        DP_PROJECT: .*#        DP_PROJECT: soleur-infra-privileged#' '^OK A11-never-printed ' >/dev/null
drive_row "control drive no-op"         's#^NO SUCH LINE$#x#' '.' >/dev/null
if (( PASS != _pc_p || FAIL != _pc_f + 2 || CASES != _pc_c + 2 )); then
  printf '[FATAL] drive_row passed a row that must fail\n' >&2
  exit 2
fi
PASS=$_pc_p; FAIL=$_pc_f; CASES=$_pc_c
# An expression the driver cannot render is FATAL, never an empty string that reads as benign.
drive_row "an unknown action expression" 's#^        DP_PROJECT: .*$#&\n        DP_EXTRA: ${{ github.actor }}#' '^CRASH .*unknown expression form'
drive_row "another shell on the action's load step" '/^      id: load$/,/shell: /s#shell: /usr/bin/env -u .*#shell: sh#' '^CRASH .*not the reviewed install, load shape'
drive_row "the load step back on the builtin bash" '/^      id: load$/,/shell: /s#shell: /usr/bin/env -u .*#shell: bash#' '^CRASH .*not the reviewed install, load shape'
drive_row "a condition on the action's install step" '0,/^      shell: \/usr\/bin\/env -u .*$/s##      if: false\n&#' '^CRASH .*not the reviewed install, load shape'
drive_row "an if on the action's load step" 's#^      id: load$#&\n      if: ${{ inputs.doppler-project == '"''"' }}#' '^CRASH .*not the reviewed install, load shape'
drive_row "an extra step in the action" 's#^    - name: Install Doppler CLI \(pinned\)$#    - name: extra\n      shell: bash\n      run: "true"\n&#' '^CRASH .*not the reviewed install, load shape'
drive_row "the project binding is a literal" 's#^        DP_PROJECT: .*#        DP_PROJECT: soleur-infra-privileged#' '^RED A11-narrow-call '
drive_row "the deploy-channel token binding is blanked" 's#^        DP_DEPLOY_CHANNEL: .*#        DP_DEPLOY_CHANNEL: ""#' '^RED A11-narrow-call '
# Each conjunct of the A11 verdicts: the payload reaches GITHUB_ENV, the notice names the unused broad
# token, and the empty-token refusal comes before any Doppler call.
drive_row "the narrow arm's export loop writes nowhere" 's#^            \} >> "\$GITHUB_ENV"$#            } >> /dev/null#' '^RED A11-narrow-call '
drive_row "the narrow arm drops the not-used-to-load notice" 's#^( +)echo "::notice title=infra-privileged::doppler-project=soleur-deploy-channel selects the narrow arm.*$#\1:#' '^RED A11-narrow-refusal a doppler-token-'
drive_row "a Doppler call precedes the empty-token refusal" 's#^( +)if \[\[ -z "\$\{DP_DEPLOY_CHANNEL:-\}" \]\]; then$#\1DOPPLER_TOKEN="$DP_DEPLOY_CHANNEL" doppler secrets download --no-file --format json -p soleur-deploy-channel -c prd >/dev/null 2>\&1 || true\n&#' '^RED A11-narrow-refusal an empty deploy-channel token'

# ── mutation rows ──────────────────────────────────────────────────────────────────────────
WF_FILES=()
for f in "$WFDIR"/*.yml "$WFDIR"/*.yaml; do [[ -e "$f" ]] && WF_FILES+=("$f"); done
# mirror <name>: a workflows dir of symlinks to the real files, so one file can be replaced.
mirror() {
  local d="$WORK/mut/$1"
  mkdir -p "$d/wf"
  # One ln for all of them: the basenames of one directory's files are distinct.
  (( ${#WF_FILES[@]} )) && ln -s "${WF_FILES[@]}" "$d/wf/"
  printf '%s' "$d"
}
# mut_row <label> <check-id> <workflow file> <sed-expr> [RED|OK, default RED]
mut_row() {
  local label="$1" id="$2" file="$3" expr="$4" want="${5:-RED}" d src dst o
  d="$(mirror "$(printf '%s' "$label" | tr -c 'A-Za-z0-9' '_')")"
  src="$WFDIR/$file"; dst="$d/wf/$file"; rm -f "$dst"
  if ! sed -E "$expr" "$src" > "$dst.tmp" || [[ "$want" == OK && ! -s "$dst.tmp" ]]; then no "MUT $label: the sed failed"; return; fi
  mv "$dst.tmp" "$dst"
  if cmp -s "$src" "$dst"; then no "MUT $label: the mutation did not land (cmp identical)"; return; fi
  # A crash that printed RED is not a kill: run_analyzer turns it into one CRASH line.
  o="$(analyze "$d/wf" "$ACTION")"
  if grep -q "^$want $id " <<<"$o"; then ok "MUT $label: $id $want"; else no "MUT $label: $id is not $want or crashed ($(grep -m1 -E " $id |^CRASH " <<<"$o"))"; fi
}
# ana_row <label> <check-id> <sed-expr> [RED|OK, default RED]: a mutated copy of the ANALYZER over the
# real workflows (the harness rows: a classifier stub, a MIXED_OK that names no reviewed row).
ana_row() {
  local label="$1" id="$2" expr="$3" want="${4:-RED}" f o
  f="$WORK/ana-$(printf '%s' "$label" | tr -c 'A-Za-z0-9' '_').py"
  if ! sed -E "$expr" "$ANALYZER" > "$f"; then no "MUT $label: the sed failed"; return; fi
  if cmp -s "$ANALYZER" "$f"; then no "MUT $label: the mutation did not land (cmp identical)"; return; fi
  o="$(ANA="$f" run_analyzer "$WFDIR" "$ACTION" "$REPO")"
  if grep -q "^$want $id " <<<"$o"; then ok "MUT $label: $id $want"; else no "MUT $label: $id is not $want or crashed ($(grep -m1 -E " $id |^CRASH " <<<"$o"))"; fi
}
# mut_row and ana_row must be able to fail: the wrong verdict, a sed that errors, a sed that does not
# land, and one that blanks the file.
DATE_SED='s#^jobs:$#env: {D: 2026-01-01, T: 2026-01-01T00:00:00Z}\njobs:#'
_pc_p=$PASS; _pc_f=$FAIL; _pc_c=$CASES
mut_row "control wrong verdict" A12-token auto-label-security.yml "$DATE_SED" RED >/dev/null
mut_row "control sed error"     A12-narrow-set canary-status.yml 's#x' RED >/dev/null 2>&1
mut_row "control blank file"    A12-token auto-label-security.yml 'd' OK >/dev/null
mut_row "control no-op"         A12-token auto-label-security.yml 's#^NO SUCH LINE$#x#' OK >/dev/null
ana_row "control analyzer wrong verdict" A12-mixed-ok 's#^MIXED_OK = .*$#&\nassert True#' RED >/dev/null
ana_row "control analyzer sed error"     A12-mixed-ok 's#x' RED >/dev/null 2>&1
ana_row "control analyzer no-op"         A12-mixed-ok 's#^NO SUCH LINE$#x#' OK >/dev/null
if (( PASS != _pc_p || FAIL != _pc_f + 7 || CASES != _pc_c + 7 )); then
  printf '[FATAL] mut_row or ana_row passed a row that must fail\n' >&2
  exit 2
fi
PASS=$_pc_p; FAIL=$_pc_f; CASES=$_pc_c

# Guard 1 (#12931 Phase 5 plan): MIXED_OK is the one escape, it does not travel to another job, and it
# cannot name a job outside the reviewed narrow rows.
mut_row "a narrow job takes the cutover mixed shape (a broad load binding DOPPLER_TOKEN_INFRA_PRIVILEGED before the narrow load)" A12-narrow-jobs canary-status.yml 's#^( +)- name: Load deploy-channel credentials$#\1- name: Load Tier-B infra credentials\n\1  uses: ./.github/actions/infra-credentials\n\1  with:\n\1    doppler-token-infra-privileged: ${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}\n&#'
# An empty workflows dir: zero loader calls read is a broken walk, never a green one.
mkdir -p "$WORK/empty-wf"
if [[ -z "$(find "$WFDIR" -maxdepth 1 -name '*.y*ml' -print -quit)" || -n "$(find "$WORK/empty-wf" -mindepth 1 -print -quit)" ]]; then
  no "MUT an empty workflows dir: did not land"
else
  o="$(analyze "$WORK/empty-wf" "$ACTION")"
  for id in A12-total A12-narrow-set A12-floor; do
    if grep -q "^RED $id " <<<"$o"; then ok "MUT an empty workflows dir: $id RED"; else no "MUT an empty workflows dir: $id stayed green or crashed ($(grep -m1 -E " $id |^CRASH " <<<"$o"))"; fi
  done
fi
mut_row "a broad caller gains a second, narrow load" A12-narrow-set apply-github-infra.yml 's#^( +)doppler-token-legacy: \$\{\{ secrets\.DOPPLER_TOKEN \}\}$#&\n      - uses: ./.github/actions/infra-credentials\n        with: {doppler-project: soleur-deploy-channel, doppler-token-deploy-channel: "${{ secrets.DOPPLER_TOKEN_DEPLOY_CHANNEL }}"}#'
mut_row "the reviewed mixed job loses its narrow load" A12-narrow-set cutover-inngest.yml '/^      - name: Load deploy-channel credentials$/,/^          doppler-token-deploy-channel: /d'
MIXED_X='s#^MIXED_OK = \{\("cutover-inngest\.yml", "cutover"\): #MIXED_OK = {("cutover-inngest.yml", "cutover-x"): #'
ana_row "MIXED_OK names a job outside NARROW_WANT" A12-mixed-ok "$MIXED_X"
ana_row "MIXED_OK names a job outside NARROW_WANT, so cutover loses its escape" A12-narrow-jobs "$MIXED_X"
ana_row "MIXED_OK lists an extra the cutover job does not use" A12-mixed-ok 's#"DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE"\}\}$#"DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE", "DOPPLER_TOKEN_UNUSED"}}#'
# The mixed job's secret list stays closed, and every condition but the steps before the load holds for it.
mut_row "the mixed cutover job serializes every secret" A12-narrow-jobs cutover-inngest.yml 's#^  cutover:$#&\n    env: {X: "${{ toJSON(secrets) }}"}#'
mut_row "the mixed cutover job binds DOPPLER_TOKEN_WRITE" A12-narrow-jobs cutover-inngest.yml 's#^  cutover:$#&\n    env: {X: "${{ secrets.DOPPLER_TOKEN_WRITE }}"}#'
mut_row "the mixed cutover job runs terraform plan" A12-narrow-jobs cutover-inngest.yml 's#^          doppler-token-deploy-channel: \$\{\{ secrets\.DOPPLER_TOKEN_DEPLOY_CHANNEL \}\}$#&\n      - run: terraform plan#'
mut_row "the mixed cutover workflow becomes callable" A12-narrow-jobs cutover-inngest.yml 's#^on:$#on:\n  workflow_call:#'
ana_row "classify() returns None for every step" A12-classify 's#^def classify\(step\):$#&\n    return None#'
# Must-PASS: the other documented input order is the same narrow call.
INPUT_ORDER='/^          doppler-project: soleur-deploy-channel$/d; s#^(          doppler-token-deploy-channel: .*)$#\1\n          doppler-project: soleur-deploy-channel#'
mut_row "a narrow call spells its inputs in the other order" A12-classify   canary-status.yml "$INPUT_ORDER" OK
mut_row "a narrow call in the other input order is still a reviewed row" A12-narrow-set canary-status.yml "$INPUT_ORDER" OK
mut_row "a narrow job runs terraform through the doppler-read.sh broker" A12-narrow-jobs canary-status.yml '$a\      - run: bash scripts/doppler-read.sh tf plan'

# #9294: the narrow load, on canary-status.yml, the smallest narrow caller.
mut_row "a narrow project becomes an expression"     A12-classify         canary-status.yml      's#doppler-project: soleur-deploy-channel#doppler-project: ${{ inputs.p }}#'
mut_row "both narrow inputs are spelled in another case" A12-classify   canary-status.yml      's#doppler-project: soleur-deploy-channel#Doppler-Project: soleur-deploy-channel#; s#doppler-token-deploy-channel:#Doppler-Token-Deploy-Channel:#'
mut_row "the loader path gains a trailing slash"     A12-classify         canary-status.yml      's#uses: \./\.github/actions/infra-credentials$#&/#'
mut_row "a job env aliases the deploy-channel token" A12-token            canary-status.yml      's#^  read-canary-status:$#&\n    env: {X: "${{ secrets.doppler_token_deploy_channel }}"}#'
mut_row "an escaped loader call in a workflow without one" A12-narrow-set auto-label-security.yml 's#^jobs:$#jobs:\n  smuggle:\n    runs-on: ubuntu-latest\n    steps:\n      - uses: "./.github/actions/infra\\x2dcredentials"\n        with: {doppler-project: soleur-deploy-channel, doppler-token-deploy-channel: "${{ secrets.\\x44OPPLER_TOKEN_DEPLOY_CHANNEL }}"}#'
mut_row "an unparseable file hides an escaped loader call" A12-token auto-label-security.yml 's#^jobs:$#jobs:\n  smuggle:\n    runs-on: ubuntu-latest\n    env: {EQ: =}\n    steps:\n      - uses: "./.github/actions/infra\\x2dcredentials"\n        with: {doppler-project: soleur-deploy-channel, doppler-token-deploy-channel: "${{ secrets.\\x44OPPLER_TOKEN_DEPLOY_CHANNEL }}"}#'
mut_row "a scanner error hides an escaped loader call" A12-token auto-label-security.yml 's#^jobs:$#jobs:\n  smuggle:\n    runs-on: ubuntu-latest\n    env: {A: @b}\n    steps:\n      - uses: "./.github/actions/infra\\x2dcredentials"\n        with: {doppler-project: soleur-deploy-channel, doppler-token-deploy-channel: "${{ secrets.\\x44OPPLER_TOKEN_DEPLOY_CHANNEL }}"}#'
# A date scalar is readable, so it must stay OK.
mut_row "a date scalar in a workflow"                A12-token            auto-label-security.yml "$DATE_SED" OK
mut_row "two date keys read as one"                  A12-token            auto-label-security.yml 's#^jobs:$#env: {2026-01-01T00:00:00Z: "${{ secrets.X }}", 2026-01-01T00:00:00.0Z: x}\njobs:#'
mut_row "a merge key is shadowed"                    A12-token            auto-label-security.yml 's#^jobs:$#env: {<<: {X: "${{ secrets.X }}"}, X: a}\njobs:#'
mut_row "a tag changes a scalar"                     A12-token            auto-label-security.yml 's#^jobs:$#env: {X: !!null "${{ secrets.X }}"}\njobs:#'
DOT="$(mirror dot_named_workflow)"
ln -s "$WFDIR/auto-label-security.yml" "$DOT/wf/.x.yml"
if grep -q '^RED A12-token .*\.x\.yml' <<<"$(analyze "$DOT/wf" "$ACTION")"; then ok "MUT a dot-named workflow: A12-token RED"; else no "MUT a dot-named workflow stayed green or crashed"; fi
mut_row "a tagged collection hides a job env"        A12-narrow-jobs      canary-status.yml      's#^  read-canary-status:$#&\n    env: !!set {X: "${{ secrets.DOPPLER_TOKEN }}"}#'
mut_row "a tagged step hides a narrow call"          A12-token            auto-label-security.yml 's#^jobs:$#jobs:\n  smuggle:\n    runs-on: ubuntu-latest\n    steps:\n      - !!set {uses: ./.github/actions/infra-credentials, with: {doppler-project: soleur-deploy-channel}}#'
mut_row "a workflow without a loader names the token" A12-token           auto-label-security.yml 's#^jobs:$#env: {X: "${{ secrets.doppler_token_deploy_channel }}"}\njobs:#'
mut_row "a narrow call gains the legacy token"       A12-classify         canary-status.yml      's#^( +)doppler-project: soleur-deploy-channel#&\n\1doppler-token-legacy: x#'
mut_row "a narrow job env gains a Doppler token"     A12-narrow-jobs      canary-status.yml      's#^  read-canary-status:$#&\n    env: {X: "${{ secrets.DOPPLER_TOKEN }}"}#'
mut_row "the workflow env serializes every secret"   A12-narrow-jobs      canary-status.yml      's#^jobs:$#env: {X: "${{ toJSON(secrets) }}"}\njobs:#'
mut_row "the workflow env indexes a secret"          A12-narrow-jobs      canary-status.yml      "s#^jobs:\$#env: {X: \"\${{ secrets['DOPPLER_TOKEN'] }}\"}\njobs:#"
mut_row "a }} literal hides a secret"                A12-narrow-jobs      canary-status.yml      "s#^  read-canary-status:\$#&\n    env: {X: \"\${{ format('{{0}}{0}', secrets.DOPPLER_TOKEN) }}\"}#"
mut_row "an unterminated literal hides a secret"     A12-narrow-jobs      canary-status.yml      "s#^  read-canary-status:\$#&\n    env: {X: \"\${{ 'a || secrets.DOPPLER_TOKEN }}\"}#"
mut_row "a step after the load binds a secret"       A12-narrow-jobs      canary-status.yml      's#^      - name: Read /hooks/deploy-status .*$#&\n        env: {X: "${{ secrets.DOPPLER_TOKEN }}"}#'
mut_row "the narrow load step gets continue-on-error" A12-narrow-jobs     canary-status.yml      's#^( +)uses: \./\.github/actions/infra-credentials$#&\n\1continue-on-error: true#'
mut_row "the narrow load step blanks a name"         A12-narrow-jobs      canary-status.yml      's#^( +)uses: \./\.github/actions/infra-credentials$#&\n\1env: {TF_STATE_AWS_ACCESS_KEY_ID: ""}#'
mut_row "the narrow load step becomes conditional"   A12-narrow-jobs      canary-status.yml      's#^( +)uses: \./\.github/actions/infra-credentials$#&\n\1if: ${{ github.actor }}#'
mut_row "a narrow job runs terraform destroy"        A12-narrow-jobs      canary-status.yml      '$a\      - run: terraform destroy'
mut_row "another action precedes the narrow load"    A12-narrow-jobs      canary-status.yml      's#^( +)- name: Load deploy-channel credentials$#\1- uses: actions/cache@v4\n&#'
mut_row "a step precedes the narrow load"            A12-narrow-jobs     canary-status.yml      's#^( +)- name: Load deploy-channel credentials$#\1- run: echo X=1 >> "$GITHUB_ENV"\n&#'
mut_row "a narrow workflow becomes callable"         A12-narrow-jobs      canary-status.yml      's#^on:$#on:\n  workflow_call:#'
mut_row "a second narrow call in a reviewed job"     A12-narrow-set       canary-status.yml      's#^( +)- name: Read /hooks/deploy-status .*$#\1- uses: ./.github/actions/infra-credentials\n\1  with: {doppler-project: soleur-deploy-channel, doppler-token-deploy-channel: "${{ secrets.DOPPLER_TOKEN_DEPLOY_CHANNEL }}"}\n&#'
mut_row "a second narrow job is appended"            A12-narrow-set       canary-status.yml      's#^jobs:$#jobs:\n  smuggle:\n    runs-on: ubuntu-latest\n    steps:\n      - uses: "./.github/actions/infra-credentials"\n        with: {doppler-project: soleur-deploy-channel, doppler-token-deploy-channel: "${{ secrets.DOPPLER_TOKEN_DEPLOY_CHANNEL }}"}#'

# #12158: a workflow that is not in any trigger list of the infra suites reads the arm token.
mut_row "a workflow reads the arm token"             A12-arm-token        auto-label-security.yml 's#^jobs:$#env: {X: "${{ secrets.DOPPLER_TOKEN_INNGEST_ARM }}"}\njobs:#'
mut_row "a workflow reads the arm token by an escaped name" A12-arm-token auto-label-security.yml 's#^jobs:$#env: {X: "${{ secrets.doppler_token_inngest\\x5farm }}"}\njobs:#'
# The two `-target` lines that #14793 removed, each put back after the first `-target` line of the apply workflow.
mut_row "the apply workflow targets the arm token's secret again" A12-arm-token apply-web-platform-infra.yml '0,/^( +)-target=[^ ]+ \\$/s##&\n\1-target=github_actions_secret.doppler_token_inngest_arm \\#'
mut_row "the apply workflow targets the arm token again" A12-arm-token apply-web-platform-infra.yml '0,/^( +)-target=[^ ]+ \\$/s##&\n\1-target=doppler_service_token.inngest_arm_write \\#'

# The .github walk reads the repo root, which no row above replaces.
mkdir -p "$WORK/walk/.github/actions/w" "$WORK/walk/.github/actions/infra-credentials"
for f in w/x.sh infra-credentials/y.sh; do
  printf 'echo "$%s"\n' doppler_token_deploy_channel doppler_token_inngest_arm > "$WORK/walk/.github/actions/$f"
done
o="$(run_analyzer "$WFDIR" "$ACTION" "$WORK/walk")"
if grep -q "^RED A12-token .*actions/w/x.sh: mentions DOPPLER_TOKEN_DEPLOY_CHANNEL outside a workflow" <<<"$o"; then ok "MUT a file beside the workflows names the token: A12-token RED"; else no "MUT a file beside the workflows names the token: stayed green ($(grep -m1 -E ' A12-token |^CRASH' <<<"$o"))"; fi
if grep -q "^RED A12-arm-token .*actions/w/x.sh" <<<"$o" && grep -q "^RED A12-arm-token .*actions/infra-credentials/y.sh" <<<"$o"; then ok "MUT an action's script and the loader's own folder name the arm token: A12-arm-token RED"; else no "MUT an action's script and the loader's own folder name the arm token: stayed green ($(grep -m1 -E ' A12-arm-token |^CRASH' <<<"$o"))"; fi

# ── verdict ────────────────────────────────────────────────────────────────────────────────
printf '\ntest-cf-account-migration-scope.sh: %s passed, %s failed (%s cases)\n' "$PASS" "$FAIL" "$CASES"
if (( PASS + FAIL != CASES )); then
  printf 'CONSERVATION FAILED: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
# 82 rows ran when measured (2026-12-02): the 74 of the #12931 Phase 5 trim, plus the PR #13300 review
# rows (four on the mixed cutover job, one unused MIXED_OK extra, three A11 conjunct drive rows).
# 82 -> 83 (2026-12-07, #13627): the load step back on the builtin bash is refused. Measured: 83 ran.
# 83 -> 87 (#14686): the A12-arm-token check and its three mutation rows.
# 87 -> 89 (#14793): the two rows that put the old -target lines of the arm secret and the arm token back. 88 ran when
# measured with the first row; the second adds one.
MIN_ASSERTIONS=89
TOTAL=$((PASS + FAIL))
if [[ "$TOTAL" -lt "$MIN_ASSERTIONS" ]]; then
  printf 'ANTI-VACUITY FLOOR: only %s assertions ran, floor is %s\n' "$TOTAL" "$MIN_ASSERTIONS" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
exit 0
