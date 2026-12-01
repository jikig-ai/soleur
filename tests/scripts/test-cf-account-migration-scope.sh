#!/usr/bin/env bash
# Workflow-grep suite for the #12931 migration-in-progress predicate's PLACEMENT (CTO ruling L79).
#
# The predicate (apps/web-platform/infra/scripts/cf-account-migration-complete.sh) runs as the last
# step of .github/actions/infra-credentials/action.yml and decides its own scope. Its behaviour is
# pinned by apps/web-platform/infra/cf-account-migration-complete.test.sh; THIS suite pins that it
# is reachable from every job that can plan against the web-platform root:
#
#   Scope is DENY BY DEFAULT (CTO D1): every workflow that uses ./.github/actions/infra-credentials
#   is gated unless the script's CFAM_EXEMPT_WORKFLOWS names it, or the load ran only the
#   deploy-channel arm (cfam_narrow_load, #9294), whose callers are the reviewed rows of check (12).
#   (1) derive the workflows whose INLINE `run:` text runs `terraform plan|apply|import|state
#       rm|mv|push` against apps/web-platform/infra (working-directory / -chdir / cd after resolving
#       ${{ env.X }}, ${{ matrix.X }} and $X, or a job carrying key=web-platform/terraform.tfstate).
#       Every derived workflow is a loader caller (so gated or named exempt) or the one named
#       non-caller (infra-validation.yml). Every exempt name is a real loader caller. An
#       unresolvable directory is RED (one named allowance, below).
#   (2) every such job of a gated workflow (exempt jobs aside) makes a BROAD load through
#       ./.github/actions/infra-credentials BEFORE its first such command, unconditionally (no `if:`,
#       no `continue-on-error`); the action's last step is the predicate, unconditional, env-bound.
#       A narrow (deploy-channel-only) load does not count: the predicate skips it (#9294).
#   (3) the exempt jobs exist and contain none of those commands.
#   (6) no exempt workflow outside the plan-only pair, nor a repo script it runs with `bash <path>`
#       (one level, plus the repo scripts that script sources), pairs a terraform invocation with
#       the bare root path apps/web-platform/infra (not followed by /<subdir>). This is the only
#       place script-wrapped Terraform is seen; composite actions and reusable callees are not.
#   (7) the cf-account-migrate job script carries no workflow-file list (it reads the exempt list).
#   (8) no exempt workflow has a job-level `uses:` key (parsed, ANY value: it calls no reusable
#       workflow, local, remote or expression-built), and no exempt name is workflow_call-only: the
#       predicate reads github.workflow_ref, which inside a callee names the caller, so a callee of
#       an exempt workflow would inherit the exemption. A composite action stepped into by the exempt
#       workflow itself runs under that workflow's own ref, which is the exemption working as meant.
#       An exempt workflow that does not parse is RED.
#   (4) cf-account-migrate.yml shares the concurrency literal, carries no ssh bridge, ssh,
#       upload-artifact or TF_LOG, and has EXACTLY two jobs whose environment and REHEARSAL are
#       literals in the two exact pairs (CTO D7). The job step is exactly {name?, env, run}: no
#       shell, working-directory, if, continue-on-error or any other key, and no `defaults` at job
#       or workflow level, so the reviewed run text is what executes; its env is the exact reviewed
#       mapping (the apply job alone may add CFAM_EXPECTED_IN_STATE_UPDATES with its one literal
#       value); no job-level env, and the workflow env names only its reviewed keys. Each job's
#       timeout-minutes is an integer literal whose seconds cover the job script's VERIFY_CAP (read
#       from the script) plus 300 s for the steps before it (the script's VERIFY BOUND header), so a
#       timeout cannot cancel the run before the post-apply verdict prints. Absent is RED. The
#       logic is also driven against a synthesized fixture with one mutation row per bypass shape.
#   (5) apply-web-platform-infra.yml contains no `cf-account-migrate` token.
#   (9) Terraform side channels the plan JSON cannot show (a separate scan of the .tf text): no
#       `data "http"` or `data "external"` block in apps/web-platform/infra/*.tf or its modules/
#       (both run during `terraform plan`, before any gate, with every token in the environment),
#       no *.tf.json there (not scanned), and no `provisioner` block inside the resource block of any
#       cf_account_migrate_phase_spec member (it would run at apply, after the gate's PASS). Each
#       spec member's block must be found exactly once (an override file redefining it is RED).
#       Strings, comments and heredocs are blanked before the scan, so prose naming a provisioner
#       is not one. RESIDUAL: a module call or a non-spec dependency's provisioner (the gate's
#       allow-set refuses any non-no-op outside the spec, so it cannot run at apply).
#  (10) cf-account-migrate-alert.yml, offline: its `workflows:` entry is the migrate workflow's
#       `name:`, its job filter is that workflow's apply job key, each quoted Halt title is a runbook
#       bullet, and its step body, run with a stub `gh`, comments on a failed or cancelled apply and
#       on a jobs API failure and stays silent on a failed rehearsal. RESIDUAL: the `if:` expression
#       and the real workflow_run trigger cannot run offline.
#
#  (12) loader calls outside the exempt workflows are broad or narrow, by one closed classifier
#       (A12-classify); the deploy-channel token is named nowhere under .github but in a narrow load's
#       input and the loader's own directory (A12-token; every workflow is parsed, and red is: a file
#       that does not parse, one the parse does not keep whole (class Loader), a value that is not a
#       mapping, list or scalar, and a .yml or .yaml name in the directory that the glob skips);
#       the narrow calls are the reviewed (workflow, job) rows (A12-narrow-set); a narrow job runs no
#       inline terraform command, has only checkout before the load, calls the loader with a closed set
#       of step keys, and references no secret outside a closed list, in a workflow that cannot be
#       called by another (A12-narrow-jobs).
#       RESIDUAL, not checked: a credential that reaches a later step through an artifact, a job output,
#       a non-`secrets` context, or the Doppler payload under a name cfam_narrow_load does not test;
#       a `secrets` reference other than `secrets.NAME`, or `secrets: inherit` to a remote workflow, in a
#       job that is not narrow; Terraform inside a script a narrow job runs; an
#       OIDC or write-all permission, a non-literal or self-hosted runner, a `container`, a committed
#       BASH_ENV, the pre-load checkout's ref/repository, and the trigger set; Terraform
#       inside a script of a workflow that never calls the loader; a file that the raw-text filters of
#       checks (1) and (2) do not select because it escapes `terraform` or the loader's path; an exempt
#       workflow that escapes the root's path in check (6); any further spelling that makes this walk read something other than what GitHub reads (ruling R10
#       says when to reopen).
#  (11) the caller drive: every narrow call's parsed inputs go through the action's real load body
#       and the real predicate step, under a stub doppler that authenticates; every other call is
#       driven through the scope decision with the source forced to the narrow value.
#
# The exempt workflow list, the plan-only subset and the exempt jobs are READ FROM THE SCRIPT
# (sourced), never re-typed.
# Mutation rows sed a copy of one input, prove the copy differs, and require the named check RED
# (or OK, where the row says so).
# EXIT-STATUS RULE: every analyzer run goes through run_analyzer() and every driver run through
# drive(), the one place each is invoked. A
# non-zero exit becomes ONE line `CRASH rc=N: …`, which no anchored ^OK/^RED grep matches, so a crash
# is never read as a verdict; a row that asserts a line is ABSENT also requires that check's line to
# be present, so a crashed or silent run cannot pass it vacuously.
#
# Run: bash tests/scripts/test-cf-account-migration-scope.sh
# shellcheck disable=SC2016 # single-quoted sed/python programs expand later, on purpose
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
WFDIR="$REPO/.github/workflows"
ACTION="$REPO/.github/actions/infra-credentials/action.yml"
SCRIPT="$REPO/apps/web-platform/infra/scripts/cf-account-migration-complete.sh"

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

for f in "$ACTION" "$SCRIPT" "$WFDIR/apply-web-platform-infra.yml"; do
  [[ -f "$f" ]] || { printf '[FATAL] missing input %s\n' "$f" >&2; exit 2; }
done
python3 -c 'import yaml' 2>/dev/null || { printf '[FATAL] need python3 + PyYAML\n' >&2; exit 2; }

WORK="$(mktemp -d "${TMPDIR%/}/cfam-scope-test.XXXXXXXX")"
case "$WORK" in /*/*) ;; *) printf '[FATAL] bad work dir %s\n' "$WORK" >&2; exit 2 ;; esac
trap 'rm -rf "$WORK"' EXIT

ANALYZER="$WORK/analyze.py"
cat > "$ANALYZER" <<'PY'
"""Prints one line per check: `OK <id> <msg>` or `RED <id> <msg>`, plus `NOTE`/`SKIP` lines."""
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
wfdir, action_path, exempt_s, plan_only_s, exempt_jobs_s, repo_root = sys.argv[1:7]
EXEMPT = set(exempt_s.split())
PLAN_ONLY = set(plan_only_s.split())
EXEMPT_JOBS = set(exempt_jobs_s.split())
ROOT = "apps/web-platform/infra"
STATE_KEY = "key=web-platform/terraform.tfstate"
# The one derived planner that never calls the loader, so the predicate never runs there: the
# PR plan matrix of infra-validation.yml (plan -refresh=false, its own Tier-A backend read).
NONCALLER_OK = {"infra-validation.yml"}
LOADER = re.compile(r"^[ \t]*(?:-[ \t]+)?uses:[ \t]*\./\.github/actions/infra-credentials/?[ \t]*(?:#.*)?$", re.M)
# The ONE unresolvable-directory allowance: infra-validation.yml's PR plan matrix is
# fromJSON(needs.detect-changes.outputs.plan_directories), decided at run time. It is a named exempt
# workflow, so it is counted as touching the root (conservatively) instead of reddening.
UNRESOLVABLE_OK = {"infra-validation.yml"}
AWPI = "apply-web-platform-infra.yml"
MIGRATE = "cf-account-migrate.yml"
CONC = "terraform-apply-web-platform-host"
JOB_RUN = "bash apps/web-platform/infra/scripts/cf-account-migrate-job.sh"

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
    r"terraform\s+((?:-chdir=\S+\s+)?)(plan|apply|import|state\s+(?:rm|mv|push))\b", re.M)
CD = re.compile(r"(?:^|[;&|(]|\bthen\b|\bdo\b)\s*cd\s", re.M)
# Broker-mediated terraform (#9294): `doppler-read.sh tf|tfapply` cds to the web-platform infra
# root BY CONSTRUCTION and execs terraform with the caller's argv there, so the CAPABILITY is a
# root terraform invocation regardless of which verb follows — wrappers like kr_tf pass the verb
# through "$@", invisible statically. The path is quoted in practice (blanked in normal_text),
# so this regex runs on the RAW text and the match is admitted only when the MODE TOKEN survives
# at the same offset in normal text — quoted prose (recovery instructions echo the command
# verbatim) and comments blank it there and exclude themselves.
TF_BROKER = re.compile(
    r'doppler-read\.sh"?\s+(tf|tfapply)\b')

def resolve(expr, envs, matrix):
    """-> list of candidate strings, or None when unresolvable."""
    cands = [expr]
    for _ in range(4):
        nxt, changed = [], False
        for c in cands:
            m = re.search(r"\$\{\{\s*([^}]*?)\s*\}\}", c)
            if m:
                changed = True
                inner = m.group(1)
                if inner == "github.workspace":
                    nxt.append(c[:m.start()] + c[m.end():]); continue
                mm = re.fullmatch(r"env\.([A-Za-z_][A-Za-z0-9_]*)", inner)
                if mm:
                    v = next((e[mm.group(1)] for e in envs if isinstance(e, dict) and mm.group(1) in e), None)
                    if v is None: return None
                    nxt.append(c[:m.start()] + str(v) + c[m.end():]); continue
                mm = re.fullmatch(r"matrix\.([A-Za-z_][A-Za-z0-9_-]*)", inner)
                if mm and isinstance(matrix, dict) and isinstance(matrix.get(mm.group(1)), list) \
                        and all(isinstance(x, str) for x in matrix[mm.group(1)]):
                    for x in matrix[mm.group(1)]:
                        nxt.append(c[:m.start()] + x + c[m.end():])
                    continue
                return None
            m = re.search(r"\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?", c)
            if m:
                changed = True
                name = m.group(1)
                if name == "GITHUB_WORKSPACE":
                    nxt.append(c[:m.start()] + c[m.end():]); continue
                v = next((e[name] for e in envs if isinstance(e, dict) and name in e), None)
                if v is None: return None
                nxt.append(c[:m.start()] + str(v) + c[m.end():]); continue
            nxt.append(c)
        cands = nxt
        if not changed: break
    if any("$" in c for c in cands): return None
    return cands

def norm(p):
    p = p.strip().strip("'\"")
    while p.startswith("./"): p = p[2:]
    p = p.lstrip("/").rstrip("/")
    return p

def analyze_workflow(rel, doc, text):
    """-> list of (job_id, job, [ (step_idx, touches_root, unresolved_expr) ]) for terraform commands."""
    res = []
    jobs = (doc or {}).get("jobs") or {}
    wf_env = doc.get("env") if isinstance(doc.get("env"), dict) else {}
    wf_wd = (((doc.get("defaults") or {}).get("run") or {}).get("working-directory"))
    for jid, job in jobs.items():
        if not isinstance(job, dict): continue
        steps = job.get("steps") or []
        job_env = job.get("env") if isinstance(job.get("env"), dict) else {}
        job_wd = (((job.get("defaults") or {}).get("run") or {}).get("working-directory"))
        matrix = (job.get("strategy") or {}).get("matrix")
        job_text = "\n".join(normal_text(str(s.get("run") or "")) for s in steps if isinstance(s, dict))
        key_root = STATE_KEY in job_text
        hits = []
        for i, s in enumerate(steps):
            if not isinstance(s, dict) or not s.get("run"): continue
            raw = join_continuations(str(s["run"]))
            nt = normal_text(str(s["run"]))
            envs = [s.get("env") or {}, job_env, wf_env]
            for m in TF_CMD.finditer(nt):
                chdir = m.group(1).strip()
                base = s.get("working-directory") or job_wd or wf_wd
                cds = list(CD.finditer(nt[:m.start()]))
                if chdir:
                    d = chdir[len("-chdir="):]
                elif cds:
                    # The cd ARGUMENT is read from the raw text at the same offset: in the normal
                    # text a quoted "$INFRA_DIR" is blanked.
                    a = re.match(r"\s*(?:\"([^\"]*)\"|'([^']*)'|(\S+))", raw[cds[-1].end():])
                    arg = next((g for g in (a.groups() if a else ()) if g is not None), "")
                    d = arg if (not base or arg.startswith("$") or arg.startswith("/")) else str(base) + "/" + arg
                else:
                    d = base if base is not None else "."
                cands = resolve(str(d), envs, matrix)
                if cands is None:
                    hits.append((i, key_root, str(d)))
                else:
                    hits.append((i, key_root or any(norm(c) == ROOT for c in cands), None))
            raw_lines, nt_lines = raw.split("\n"), nt.split("\n")
            for m in TF_BROKER.finditer(raw):
                ln = raw[:m.start(1)].count("\n")
                col = m.start(1) - (raw.rfind("\n", 0, m.start(1)) + 1)
                if ln < len(nt_lines) and nt_lines[ln][col:col + len(m.group(1))] == m.group(1):
                    hits.append((i, True, None))
        if hits:
            res.append((jid, job, hits))
    return res

# Per-file results are cached by content hash (CFAM_SCOPE_CACHE), so the mutation rows, which
# change one file each, re-analyze only that file. The cache key is the bytes, so a mutated copy
# can never be served a stale answer.
import datetime, hashlib, pickle
CACHE = os.environ.get("CFAM_SCOPE_CACHE", "")
docs, analyzed, texts, CALLERS = {}, {}, {}, set()
for f in sorted(glob.glob(os.path.join(wfdir, "*.yml")) + glob.glob(os.path.join(wfdir, "*.yaml"))):
    t = open(f).read()
    rel = os.path.basename(f)
    texts[rel] = t
    if LOADER.search(t):
        CALLERS.add(rel)
    if "terraform" not in t and "infra-credentials" not in t and rel not in (AWPI, MIGRATE) and rel not in EXEMPT:
        continue
    cpath = os.path.join(CACHE, hashlib.sha256((rel + "\0" + t).encode()).hexdigest()) if CACHE else ""
    if cpath and os.path.exists(cpath):
        with open(cpath, "rb") as fh:
            docs[rel], analyzed[rel] = pickle.load(fh)
        continue
    try:
        doc = yaml.load(t, Loader=Loader) or {}
    except Exception as e:
        out("RED", "parse", "%s does not parse: %s" % (rel, why(e)))
        continue
    docs[rel] = (doc, t)
    analyzed[rel] = analyze_workflow(rel, doc, t)
    if cpath:
        with open(cpath, "wb") as fh:
            pickle.dump((docs[rel], analyzed[rel]), fh)

GATED = CALLERS - EXEMPT
derived, unresolved, root_jobs, all_tf_jobs = set(), [], {}, {}
for rel in docs:
    for jid, job, hits in analyzed[rel]:
        all_tf_jobs[(rel, jid)] = hits
        for (i, touches, unres) in hits:
            if unres is not None:
                if rel in UNRESOLVABLE_OK:
                    derived.add(rel); root_jobs.setdefault((rel, jid), (job, []))[1].append(i)
                else:
                    unresolved.append("%s/%s step %d dir %r" % (rel, jid, i, unres))
            elif touches:
                derived.add(rel); root_jobs.setdefault((rel, jid), (job, []))[1].append(i)

# (1)
if unresolved:
    out("RED", "A1-unresolvable", "terraform directory not resolvable: " + "; ".join(unresolved[:5]))
else:
    out("OK", "A1-unresolvable", "every terraform command's directory resolved (allowance: %s)" % ",".join(sorted(UNRESOLVABLE_OK)))
unknown = sorted(derived - CALLERS - NONCALLER_OK)
out("RED" if unknown else "OK", "A1-unknown-planner",
    ("workflows plan against %s but neither call the loader nor are the named non-caller: %s" % (ROOT, unknown)) if unknown
    else "every derived planner calls the loader or is the named non-caller (derived=%s)" % sorted(derived))
stale = sorted(x for x in EXEMPT if x not in CALLERS)
out("RED" if stale or not EXEMPT else "OK", "A1-exempt-callers",
    ("exempt names that are not loader callers under %s: %s" % (os.path.basename(wfdir), stale)) if stale
    else "all %d exempt names are real loader callers; gated=%s" % (len(EXEMPT), sorted(GATED)))
bad_po = sorted(PLAN_ONLY - EXEMPT)
out("RED" if bad_po or not PLAN_ONLY else "OK", "A1-plan-only-subset",
    ("plan-only names missing from the exempt list: %s" % bad_po) if bad_po else "plan-only %s is a subset of the exempt list" % sorted(PLAN_ONLY))
for ex in sorted(PLAN_ONLY):
    if ex == MIGRATE:
        if ex in derived:
            out("NOTE", "A1-exempt-" + ex, "derived inline")
        else:
            out("NOTE", "A1-exempt-" + ex, "present; its terraform runs inside a script, so it is not derived inline")
        continue
    out("OK" if ex in derived else "RED", "A1-exempt-" + ex,
        "%s %s derived as a root planner" % (ex, "is" if ex in derived else "is NOT (stale plan-only name)"))
if len(derived) < 4:
    out("RED", "A1-floor", "only %d workflows derived; the derivation is broken" % len(derived))
else:
    out("OK", "A1-floor", "%d workflows derived" % len(derived))

# (2)
action = yaml.load(open(action_path).read(), Loader=Loader)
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
bad2, n2 = [], 0
for (rel, jid), (job, idxs) in sorted(root_jobs.items()):
    if rel not in GATED: continue
    if rel == AWPI and jid in EXEMPT_JOBS: continue
    n2 += 1
    steps = job.get("steps") or []
    first = min(idxs)
    L = [i for i, s in enumerate(steps) if classify(s) == "broad"]
    if not L or L[0] >= first:
        bad2.append("%s/%s: broad load at %s, first terraform command at step %d" % (rel, jid, L[:1] or "none", first)); continue
    s = steps[L[0]]
    if "if" in s: bad2.append("%s/%s: loader step is conditional (if: %r)" % (rel, jid, s["if"]))
    if "continue-on-error" in s: bad2.append("%s/%s: loader step has continue-on-error" % (rel, jid))
out("RED" if bad2 else "OK", "A2-loader-first",
    "; ".join(bad2[:5]) if bad2 else "all %d root-planning jobs of the gated workflows load the predicate first, unconditionally" % n2)
out("RED" if n2 < 10 else "OK", "A2-floor", "%d gated root-planning jobs checked" % n2)

steps = (action.get("runs") or {}).get("steps") or []
last = steps[-1] if steps else {}
want_env = {
    "CFAM_WORKFLOW_REF": "${{ github.workflow_ref }}",
    "CFAM_JOB": "${{ github.job }}",
    "CFAM_EVENT_NAME": "${{ github.event_name }}",
    "CFAM_WEB_HOST_KEY": "${{ github.event.inputs.web_host_key }}",
    "CFAM_DOPPLER_TOKEN_LEGACY": "${{ inputs.doppler-token-legacy }}",
    "CFAM_LOAD_SOURCE": "${{ steps.load.outputs.source }}",
    "CFAM_BROAD_TOKEN_PASSED": "${{ inputs.doppler-token-infra-privileged != '' }}",
}
run = str(last.get("run") or "")
# Closed set: the run text must BE the reviewed command. A denylist of mask shapes is a bypass list
# (`! bash …`, a trailing `&`, `| cat` all passed the old regex); the regex below stays as a diagnostic.
PRED_RUN = 'bash "${GITHUB_ACTION_PATH}/../../../apps/web-platform/infra/scripts/cf-account-migration-complete.sh" --from-r2'
probs = []
if run.strip() != PRED_RUN: probs.append("predicate run is not exactly %r (got %r)" % (PRED_RUN, run.strip()[:160]))
if "cf-account-migration-complete.sh" not in run or "--from-r2" not in run: probs.append("last step does not run the predicate --from-r2")
if "if" in last: probs.append("predicate step is conditional")
if "continue-on-error" in last: probs.append("predicate step has continue-on-error")
if "${{" in run: probs.append("predicate run: interpolates ${{ }}")
if re.search(r"\|\||;|&&|\|\s*true|exit\s+0", run): probs.append("predicate run: chains or masks its exit")
if (last.get("env") or {}) != want_env: probs.append("predicate env != %s" % want_env)
if last.get("shell") != "bash": probs.append("predicate shell is not bash")
out("RED" if probs else "OK", "A2-action-step", "; ".join(probs) if probs else "the action's last step is the unconditional, env-bound predicate")

# (3)
awpi = docs.get(AWPI, ({}, ""))[0]
bad3 = []
for j in sorted(EXEMPT_JOBS):
    if j not in (awpi.get("jobs") or {}): bad3.append("%s is not a job of %s (stale exempt name)" % (j, AWPI))
    elif (AWPI, j) in all_tf_jobs: bad3.append("exempt job %s runs a terraform plan/apply/import/state command" % j)
out("RED" if bad3 or not EXEMPT_JOBS else "OK", "A3-exempt-jobs",
    "; ".join(bad3) if bad3 else "exempt jobs %s exist and run no terraform command" % sorted(EXEMPT_JOBS))

# (4)
def check_migrate(rel):
    doc, text = docs[rel]
    p = []
    c = doc.get("concurrency")
    if not isinstance(c, dict) or c.get("group") != CONC or c.get("cancel-in-progress") is not False:
        p.append("workflow-level concurrency is not {group: %s, cancel-in-progress: false}" % CONC)
    for tok in ("cf-tunnel-ssh-bridge", "upload-artifact", "TF_LOG"):
        if tok in text: p.append("contains %s" % tok)
    jobs = doc.get("jobs") or {}
    for jid, job in jobs.items():
        for s in (job.get("steps") or []) if isinstance(job, dict) else []:
            if isinstance(s, dict) and re.search(r"(?:^|[;&|(!]|\$\(|\bthen\b|\bdo\b)\s*(?:sudo\s+)?(?:ssh|scp|sftp)\s", normal_text(str(s.get("run") or "")), re.M):
                p.append("job %s runs ssh" % jid)
    # D7: exactly two jobs; environment, if and the job step's REHEARSAL are exact literals.
    want = {
        "cf_account_migrate_rehearsal": ("inputs.rehearsal", "infra-privileged", "true"),
        "cf_account_migrate_apply": ("${{ !inputs.rehearsal }}", "web-platform-infra-apply", "false"),
    }
    if set(jobs) != set(want):
        p.append("jobs are %s, want exactly %s" % (sorted(jobs), sorted(want)))
    for jid, (cond, env, reh) in want.items():
        job = jobs.get(jid)
        if not isinstance(job, dict): continue
        if job.get("if") != cond: p.append("%s if: %r, want %r" % (jid, job.get("if"), cond))
        e = job.get("environment")
        if not isinstance(e, str) or "${{" in e or e != env: p.append("%s environment: %r, want the literal %r" % (jid, e, env))
        # A timeout or cancel concludes `cancelled`, which failure() misses: the ops email must see both.
        jsteps = list(enumerate(job.get("steps") or []))
        mails = [(i, st) for i, st in jsteps if isinstance(st, dict) and str(st.get("uses") or "").rstrip("/").endswith("/notify-ops-email")]
        if len(mails) != 1 or re.sub(r"\s+", "", str(mails[0][1].get("if") or "")) != "failure()||cancelled()":
            p.append("%s: want exactly one notify-ops-email step with if: failure() || cancelled()" % jid)
        runs = [(i, st) for i, st in jsteps if isinstance(st, dict) and "cf-account-migrate-job.sh" in str(st.get("run") or "")]
        if len(runs) != 1:
            p.append("%s has %d steps running cf-account-migrate-job.sh, want 1" % (jid, len(runs))); continue
        # The email reports the job step's failure, so it must come AFTER it; and a job step that
        # cannot fail the job (continue-on-error) never triggers failure() at all.
        if len(mails) == 1 and mails[0][0] < runs[0][0]:
            p.append("%s: the notify-ops-email step (step %d) runs before cf-account-migrate-job.sh (step %d)" % (jid, mails[0][0], runs[0][0]))
        if "continue-on-error" in runs[0][1]:
            p.append("%s: the cf-account-migrate-job.sh step carries continue-on-error" % jid)
        # The step must be exactly the job script (no `|| true`, no `; exit 0`, no wrapper) and must
        # always run: an `if:` key of any value (false, always(), an input) is refused.
        if str(runs[0][1].get("run") or "").strip() != JOB_RUN:
            p.append("%s: the job step's run is %r, want exactly %r" % (jid, str(runs[0][1].get("run") or "").strip(), JOB_RUN))
        if "if" in runs[0][1]:
            p.append("%s: the cf-account-migrate-job.sh step carries an if: key" % jid)
        # What runs is exactly the reviewed run text: the step carries no other key (shell,
        # working-directory, timeout-minutes, …), and no `defaults` re-points its shell or directory.
        extra = sorted(set(runs[0][1]) - STEP_KEYS)
        if extra: p.append("%s: the cf-account-migrate-job.sh step carries keys %s, want only %s" % (jid, extra, sorted(STEP_KEYS)))
        if "defaults" in job: p.append("%s: carries a job-level defaults: (shell or working-directory)" % jid)
        runs = [st for _, st in runs]
        senv = runs[0].get("env") if isinstance(runs[0].get("env"), dict) else {}
        r = senv.get("REHEARSAL")
        if not isinstance(r, str) or "${{" in r or r != reh: p.append("%s REHEARSAL: %r, want the literal %r" % (jid, r, reh))
        if "REHEARSAL" in (job.get("env") or {}) or "REHEARSAL" in (doc.get("env") or {}):
            p.append("%s: REHEARSAL is also set at job or workflow level" % jid)
        # The step env is the reviewed mapping, exactly; the apply job alone may add one key.
        rest = {k: v for k, v in senv.items() if k != "REHEARSAL"}
        opt = APPLY_OPT_ENV if jid == "cf_account_migrate_apply" else {}
        for k in sorted(set(rest) - set(STEP_ENV) - set(opt)):
            p.append("%s: the job step env sets %s, which is not in its reviewed mapping" % (jid, k))
        for k, v in sorted(STEP_ENV.items()):
            if rest.get(k) != v: p.append("%s: the job step env %s is %r, want %r" % (jid, k, rest.get(k), v))
        for k, v in sorted(opt.items()):
            if k in rest and rest[k] != v: p.append("%s: the job step env %s is %r, want %r" % (jid, k, rest[k], v))
        if "env" in job: p.append("%s: carries a job-level env: (the job step env is the whole reviewed mapping)" % jid)
        # The verdict must print before timeout-minutes cancels the run: the job's seconds cover the
        # script's VERIFY_CAP plus the steps before the job step.
        tm = job.get("timeout-minutes")
        if verify_cap is None:
            p.append("cannot read exactly one `readonly VERIFY_CAP=<n>` from %s" % JOB_SCRIPT)
        elif not isinstance(tm, int) or isinstance(tm, bool) or tm * 60 < verify_cap + PRE_STEPS_S:
            p.append("%s timeout-minutes: %r, want an integer whose seconds are >= VERIFY_CAP %d + %d" % (jid, tm, verify_cap, PRE_STEPS_S))
    if "defaults" in doc: p.append("carries a workflow-level defaults: (shell or working-directory)")
    wenv = doc.get("env") if isinstance(doc.get("env"), dict) else ({} if doc.get("env") is None else {"<not a mapping>": 1})
    for k in sorted(set(wenv) - WF_ENV_KEYS):
        p.append("the workflow env sets %s, which is not one of its reviewed keys %s" % (k, sorted(WF_ENV_KEYS)))
    return p
STEP_KEYS = {"name", "env", "run"}
STEP_ENV = {
    "MIGRATE_PHASE": "${{ inputs.migrate_phase }}",
    "CONFIRM": "${{ inputs.confirm }}",
    "REASON": "${{ inputs.reason }}",
    "GH_TOKEN": "${{ secrets.GITHUB_TOKEN }}",
    "GH_REPO": "${{ github.repository }}",
    "DOPPLER_TOKEN": "${{ secrets.DOPPLER_TOKEN }}",
}
APPLY_OPT_ENV = {
    "CFAM_EXPECTED_IN_STATE_UPDATES": "${{ inputs.expected_in_state_updates }}",
    "DOPPLER_TOKEN_WRITE": "${{ secrets.DOPPLER_TOKEN_WRITE }}",  # the tunnel apply's CI-SSH sync
}
WF_ENV_KEYS = {"TERRAFORM_VERSION", "TF_VAR_terraform_version", "INFRA_DIR"}
JOB_SCRIPT = "apps/web-platform/infra/scripts/cf-account-migrate-job.sh"
PRE_STEPS_S = 300
try:
    _caps = re.findall(r"^readonly VERIFY_CAP=(\d+)\b", open(os.path.join(repo_root, JOB_SCRIPT)).read(), re.M)
except OSError:
    _caps = []
verify_cap = int(_caps[0]) if len(_caps) == 1 else None
if MIGRATE in docs:
    p = check_migrate(MIGRATE)
    out("RED" if p else "OK", "A4-migrate", "; ".join(p) if p else "%s shares the concurrency literal; no ssh bridge, ssh, upload-artifact or TF_LOG; two jobs with the exact literal environment/REHEARSAL pairs" % MIGRATE)
else:
    out("RED", "A4-migrate", "%s is absent from %s" % (MIGRATE, os.path.basename(wfdir)))

# (5)
t = docs.get(AWPI, (None, ""))[1]
out("RED" if "cf-account-migrate" in t else "OK", "A5-no-token",
    "%s %s the cf-account-migrate token" % (AWPI, "contains" if "cf-account-migrate" in t else "does not contain"))

# (6) exempt workflows outside the plan-only pair never plan the root, inline or one script deep.
TF_INVOKE = re.compile(
    r"(?:^|[;&|(!{]|\$\(|\bthen\b|\bdo\b|\belse\b|--)\s*"
    r"(?:(?:sudo|exec|command|time|nohup)\s+|(?:timeout|env)(?:\s+(?:-[uk]\s+\S+|-\S+|[A-Za-z_][A-Za-z0-9_]*=\S*|\d\S*))*\s+)*"
    r"(?:[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*terraform\s+(?:-chdir=\S+\s+(?!-chdir=))?(?!-chdir=)"
    r"(?!(?:output|show|version|fmt|validate|providers|console|graph|init|-version|-help|--version|--help)\b)\S", re.M)
# Bare = not followed by a name character or by "/" (a subdir, a glob, or a trailing slash).
ROOT_BARE = re.compile(r"apps/web-platform/infra(?![A-Za-z0-9_./-])")
BASH_CALL = re.compile(r"(?:^|[;&|(]|\bthen\b|\bdo\b|&&|\|\|)\s*(?:timeout\s+\S+\s+)?bash\s+(?:-\S+\s+)*[\"']?([^\s\"';|&)]+\.sh)\b", re.M)
SOURCE_CALL = re.compile(r"(?:^|[;&|(]|\bthen\b|&&)\s*(?:source|\.)\s+[\"']?([^\s\"';|&)]+\.sh)\b", re.M)

def code_lines(t):
    return "\n".join(l for l in t.split("\n") if not l.lstrip().startswith("#"))

def repo_path(p):
    for pre in ("${GITHUB_WORKSPACE}/", "$GITHUB_WORKSPACE/", "${{ github.workspace }}/", "./"):
        if p.startswith(pre): p = p[len(pre):]
    if p.startswith("$") or p.startswith("/"):
        m = re.search(r"(?:^|/)((?:scripts|apps|tests|plugins|\.github)/.*)$", p)
        if not m: return None
        p = m.group(1)
    f = os.path.join(repo_root, p)
    return p if os.path.isfile(f) else None

def plans_root(text, shell_text, raw_text=None):
    if bool(TF_INVOKE.search(shell_text)) and bool(ROOT_BARE.search(code_lines(text))):
        return True
    # Broker-mediated terraform needs no ROOT_BARE pairing: doppler-read.sh tf|tfapply cds to
    # the web-platform infra root BY CONSTRUCTION before exec'ing terraform with the caller's
    # argv, so a mode-token-visible broker call is a root hit even though the script never names
    # the root path. The broker path is quoted in practice (blanked in shell_text), so scan
    # raw_text and admit the match only when the MODE TOKEN survives at the same offset in
    # shell_text — quoted prose and comments blank it there and exclude themselves.
    if raw_text is not None:
        # offsets do NOT map between raw and normal text (heredoc bodies collapse to empty
        # lines), but LINE layout is preserved and blanking is width-preserving within a line —
        # so verify column-wise inside the match's own line. A match inside a heredoc body,
        # quoted string or comment has its mode token blanked on the normal-text line.
        raw_lines, nt_lines = raw_text.split("\n"), shell_text.split("\n")
        for m in TF_BROKER.finditer(raw_text):
            ln = raw_text[:m.start(1)].count("\n")
            col = m.start(1) - (raw_text.rfind("\n", 0, m.start(1)) + 1)
            if ln < len(nt_lines) and nt_lines[ln][col:col + len(m.group(1))] == m.group(1):
                return True
    return False

bad6, n6, followed = [], 0, 0
for ex in sorted(EXEMPT - PLAN_ONLY):
    if ex not in texts: continue
    n6 += 1
    doc = docs.get(ex, (None, ""))[0] or {}   # a parse failure already printed RED parse
    runs = [str(st.get("run") or "") for j in ((doc.get("jobs") or {}).values()) if isinstance(j, dict)
            for st in (j.get("steps") or []) if isinstance(st, dict)]
    run_nt = "\n".join(normal_text(r) for r in runs)
    run_raw = "\n".join(join_continuations(r) for r in runs)
    if plans_root(texts[ex], run_nt, run_raw):
        bad6.append("%s (inline)" % ex)
    for r in runs:
        for m in BASH_CALL.finditer(join_continuations(r)):
            rp = repo_path(m.group(1))
            if not rp: continue
            followed += 1
            st = open(os.path.join(repo_root, rp)).read()
            parts = [(rp, st)]
            for sm in SOURCE_CALL.finditer(code_lines(st)):
                sp = repo_path(sm.group(1))
                if sp and sp != rp: parts.append((sp, open(os.path.join(repo_root, sp)).read()))
            if plans_root("\n".join(x[1] for x in parts), "\n".join(normal_text(x[1]) for x in parts),
                          "\n".join(join_continuations(x[1]) for x in parts)):
                bad6.append("%s via bash %s (+ sourced %s)" % (ex, rp, [x[0] for x in parts[1:]]))
out("RED" if bad6 else "OK", "A6-exempt-no-root-planner",
    ("exempt workflows that plan the web-platform root: " + "; ".join(bad6[:5])) if bad6
    else "%d exempt non-plan-only workflows and %d bash-run repo scripts carry no root terraform invocation" % (n6, followed))
out("RED" if n6 < 8 else "OK", "A6-floor", "%d exempt non-plan-only workflows checked" % n6)

# (8) the hold keys on github.workflow_ref, which inside a reusable workflow names the CALLER, so
# an exempt workflow's exemption would pass to any workflow it calls. Positive check: an exempt
# workflow has NO job-level `uses:` key at all (parsed, any value: local, full ref, quoted, flow
# mapping, foreign or an expression). A future need trips it and gets a review (deny by default).
# And no exempt name may be a workflow_call-only workflow (its own name never reaches the
# predicate, so exempting it does nothing).
bad8 = []
for ex in sorted(EXEMPT):
    if ex not in texts: continue
    if ex not in docs:
        bad8.append("%s does not parse (a reusable call in it cannot be ruled out)" % ex); continue
    doc = docs[ex][0] or {}
    jobs = doc.get("jobs") if isinstance(doc, dict) else None
    if not isinstance(jobs, dict):
        bad8.append("%s has no jobs mapping (a reusable call in it cannot be ruled out)" % ex); jobs = {}
    for jid, job in jobs.items():
        if isinstance(job, dict) and "uses" in job:
            bad8.append("%s job %s calls a reusable workflow (uses: %r); an exempt workflow calls none" % (ex, jid, job["uses"]))
    trig = doc.get("on", doc.get(True)) if isinstance(doc, dict) else None
    keys = set(trig) if isinstance(trig, dict) else ({trig} if isinstance(trig, str) else set(trig or []))
    if keys == {"workflow_call"}:
        bad8.append("%s is workflow_call-only, so its name never reaches the predicate" % ex)
out("RED" if bad8 else "OK", "A8-exempt-no-reusable-loader",
    ("; ".join(bad8[:5])) if bad8 else "no exempt workflow calls a reusable workflow or is workflow_call-only")

# (12) #9294: the predicate skips a load that ran only the deploy-channel arm. So every loader call
# is classified, the narrow ones are a reviewed set, and a narrow job holds no other credential.
NARROW_WANT = sorted([
    ("canary-status.yml", "read-canary-status"), ("cutover-inngest.yml", "cutover"),
    ("deploy-inngest-image.yml", "deploy"), ("inngest-key-rotate.yml", "redeploy"),
    ("inngest-link-flip.yml", "flip"), ("key-rotate.yml", "redeploy"),
    ("restart-inngest-server.yml", "restart"),
    ("scheduled-followthrough-sweeper.yml", "sweep-deploy-channel"),
    ("scheduled-inngest-health.yml", "probe"),
    ("web-platform-release.yml", "deploy"), ("web-platform-release.yml", "verify-peer-deploy"),
])
NARROW_SECRETS = {
    "DOPPLER_TOKEN_DEPLOY_CHANNEL", "GITHUB_TOKEN", "RESEND_API_KEY", "SUPABASE_ACCESS_TOKEN",
    "BETTERSTACK_QUERY_HOST", "BETTERSTACK_QUERY_USERNAME", "BETTERSTACK_QUERY_PASSWORD",
    "SENTRY_INGEST_DOMAIN", "SENTRY_PROJECT_ID", "SENTRY_PUBLIC_KEY",
}
# The whole step envelope: an `if`, `continue-on-error` or `env` here would let the job run on past
# the gate, or blank a name for the gate only.
NARROW_STEP_KEYS = {"name", "id", "uses", "with", "timeout-minutes"}
# Quote-aware, as the Actions reader is: a }} inside a 'literal' does not end the expression (a
# doubled quote is two adjacent literals). secret_problems counts openings, so one that the pattern
# cannot read is RED.
EXPR = re.compile(r"\$\{\{((?:'[^']*'|[^'])*?)\}\}", re.S)
SECRET_TOKEN = re.compile(r"(?<![A-Za-z0-9_-])secrets(?![A-Za-z0-9_-])", re.I)
SECRET_REF = re.compile(r"secrets\.([A-Za-z_][A-Za-z0-9_]*)(?![A-Za-z0-9_.-])")
CHANNEL_TOKEN = "DOPPLER_TOKEN_DEPLOY_CHANNEL"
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
def secret_problems(x):
    for t in strings(x):
        found = EXPR.findall(t)
        if t.count("${{") != len(found):
            yield "an expression check (12) cannot read (close every ${{ outside a string literal): " + t.strip()[:80]
        for e in found:
            for m in SECRET_TOKEN.finditer(e):
                r = SECRET_REF.match(e, m.start())
                if not r or r.group(1) not in NARROW_SECRETS:
                    yield "secret reference outside NARROW_SECRETS (add only a name that cannot read Doppler, R2, AWS or Terraform state): " + e.strip()[:80]
calls, narrow, unclassified, bad12, narrow_jobs, token_bad = 0, [], [], [], 0, []
# Every workflow, parsed: the text filter that fills `docs` cannot see an escaped spelling. A file that
# does not parse is RED (A12-token): its raw text cannot show an escaped name.
def parsed(rel):
    if rel in docs: return docs[rel][0] or {}
    try: return yaml.load(texts[rel], Loader=Loader) or {}
    except Exception as e:
        token_bad.append("%s: does not parse, so it cannot be checked (%s)" % (rel, why(e)))
        return {}
for n in sorted(os.listdir(wfdir)):
    if n.lower().endswith((".yml", ".yaml")) and n not in texts:
        token_bad.append("%s: a workflow file name the glob skips, so it cannot be checked" % n)
for rel in sorted(texts):
    doc = parsed(rel)
    jobs = doc.get("jobs") if isinstance(doc, dict) else None
    here = 0
    for jid, job in (jobs or {}).items() if isinstance(jobs, dict) else []:
        steps = (job.get("steps") or []) if isinstance(job, dict) else []
        kinds = [classify(s) for s in steps]
        calls += sum(k is not None for k in kinds)
        here += kinds.count("narrow")
        narrow += [(rel, jid)] * kinds.count("narrow")
        if rel in EXEMPT: continue
        unclassified += ["%s/%s step %d" % (rel, jid, i) for i, k in enumerate(kinds) if k == "unclassified"]
        if "narrow" not in kinds: continue
        narrow_jobs += 1
        where = "%s/%s: " % (rel, jid)
        before = steps[:kinds.index("narrow")]
        if any(not isinstance(s, dict) or "run" in s or not str(s.get("uses", "")).startswith("actions/checkout@") for s in before):
            bad12.append(where + "a step other than checkout runs before the narrow load")
        for s, k in zip(steps, kinds):
            if k == "narrow" and set(s) - NARROW_STEP_KEYS:
                bad12.append(where + "the narrow load step has keys outside NARROW_STEP_KEYS (an if, env or continue-on-error there would hide the gate): %s" % sorted(set(s) - NARROW_STEP_KEYS))
        runs = [str(s.get("run") or "") for s in steps if isinstance(s, dict)]
        if TF_INVOKE.search("\n".join(normal_text(r) for r in runs)) or any(h[0] == jid for h in analyzed.get(rel, [])):
            bad12.append(where + "runs an inline terraform command")
        trig = doc.get("on", doc.get(True))
        if "workflow_call" in (trig if isinstance(trig, (dict, list)) else [trig]):
            bad12.append(where + "the workflow is callable (workflow_call can remap a secret name)")
        for e in secret_problems([job, doc.get("env")]):
            bad12.append(where + e)
    # The deploy-channel token may be named only as a narrow step's input: without the token there is no
    # narrow load, whatever path the loader is called by.
    got = sum(s.upper().count(CHANNEL_TOKEN) for s in strings(doc))
    if got != here: token_bad.append("%s: %s has %d mentions, %d narrow loads" % (rel, CHANNEL_TOKEN, got, here))
for d, _, fs in os.walk(os.path.join(repo_root, ".github")):
    reld = os.path.relpath(d, repo_root)
    if reld == ".github/actions/infra-credentials": continue
    for n in sorted(fs):
        if reld == ".github/workflows" and n.endswith((".yml", ".yaml")) and not n.startswith("."): continue
        if not os.path.isfile(os.path.join(d, n)): continue
        with open(os.path.join(d, n), errors="replace") as fh:
            if CHANNEL_TOKEN in fh.read().upper(): token_bad.append("%s/%s: mentions %s outside a workflow" % (reld, n, CHANNEL_TOKEN))
for f in sorted(glob.glob(os.path.join(repo_root, ".github/actions/*/action.y*ml"))):
    comp = yaml.load(open(f).read(), Loader=Loader) or {}
    for i, s in enumerate(((comp.get("runs") or {}).get("steps")) or []):
        if classify(s): unclassified.append("%s step %d (a composite action calls the loader)" % (os.path.relpath(f, repo_root), i))
out("RED" if unclassified else "OK", "A12-classify",
    ("loader calls that are neither broad (doppler-project absent, empty or soleur-infra-privileged, declared inputs only) nor exactly the two narrow inputs: " + "; ".join(unclassified[:5])) if unclassified
    else "every loader call outside the exempt workflows is broad or narrow")
out("RED" if token_bad else "OK", "A12-token", ("a token outside a narrow load step, or a file that cannot be checked: " + "; ".join(token_bad[:5])) if token_bad
    else "the deploy-channel token appears only as a narrow load's input")
narrow.sort()
extra = [p for p in sorted(set(narrow)) if narrow.count(p) > NARROW_WANT.count(p)]
missing = [p for p in sorted(set(NARROW_WANT)) if NARROW_WANT.count(p) > narrow.count(p)]
out("RED" if narrow != NARROW_WANT else "OK", "A12-narrow-set",
    ("extra=%s missing=%s: edit NARROW_WANT, and the 11 in A11-narrow-count, only after checking the job needs no Terraform state" % (extra, missing))
    if narrow != NARROW_WANT else "the %d narrow calls are the reviewed rows" % len(narrow))
out("RED" if bad12 else "OK", "A12-narrow-jobs", "; ".join(bad12[:5]) if bad12
    else "%d narrow jobs run no inline terraform and reference only the closed secret list" % narrow_jobs)
out("RED" if narrow_jobs < 10 else "OK", "A12-floor", "%d narrow jobs checked (floor 10: lower it only with a reviewed removal)" % narrow_jobs)
out("RED" if calls < 61 else "OK", "A12-total", "%d loader calls read (floor 61: lower it only with a reviewed removal)" % calls)
PY

EXEMPT_WF="$(bash -c 'source "$1"; printf "%s " "${CFAM_EXEMPT_WORKFLOWS[@]}"' _ "$SCRIPT")"
PLAN_ONLY="$(bash -c 'source "$1"; printf "%s " "${CFAM_PLAN_ONLY_WORKFLOWS[@]}"' _ "$SCRIPT")"
EXEMPT_LIST="$(bash -c 'source "$1"; printf "%s " "${CFAM_EXEMPT_JOBS[@]}"' _ "$SCRIPT")"
if [[ -n "${EXEMPT_WF// /}" && -n "${PLAN_ONLY// /}" && -n "${EXEMPT_LIST// /}" ]]; then
  ok "scope lists read from the script: exempt=[${EXEMPT_WF% }] plan-only=[${PLAN_ONLY% }] exempt-jobs=[${EXEMPT_LIST% }]"
else
  no "scope lists could not be read from the script"
fi

mkdir -p "$WORK/cache"
# run_analyzer <analyzer argv...>: the ONLY place the analyzer runs. Its exit status is never
# dropped: a non-zero exit replaces the whole output with ONE line `CRASH rc=N: <output, newlines
# shown as ' | '>`, which no anchored ^OK/^RED grep matches, so a crash is never read as a verdict.
run_analyzer() {
  local o rc=0
  o="$(CFAM_SCOPE_CACHE="$WORK/cache" python3 "$ANALYZER" "$@" 2>&1)" || rc=$?
  if (( rc != 0 )); then printf 'CRASH rc=%s: %s\n' "$rc" "${o//$'\n'/ | }"; else printf '%s\n' "$o"; fi
}
analyze() { # <wfdir> <action> [exempt-workflows] [exempt-jobs] [plan-only] -> analyzer lines on stdout
  # ${N-...} without the colon: an explicit "" argument means an EMPTY list, not the default.
  run_analyzer "$1" "$2" "${3-$EXEMPT_WF}" "${5-$PLAN_ONLY}" "${4-$EXEMPT_LIST}" "$REPO"
}

# ── the real tree ──────────────────────────────────────────────────────────────────────────
REAL_OUT="$WORK/real.out"
analyze "$WFDIR" "$ACTION" > "$REAL_OUT"
while IFS= read -r line; do
  kind="${line%% *}"; rest="${line#* }"
  case "$kind" in
    OK) ok "$rest" ;;
    RED) no "$rest" ;;
    NOTE|SKIP) printf '  [%s] %s\n' "$kind" "$rest" ;;
    *) no "analyzer emitted an unexpected line: $line" ;;
  esac
done < "$REAL_OUT"
for id in A1-unresolvable A1-unknown-planner A1-exempt-callers A1-plan-only-subset A1-floor A2-loader-first A2-floor A2-action-step A3-exempt-jobs A4-migrate A5-no-token A6-exempt-no-root-planner A6-floor A8-exempt-no-reusable-loader A12-classify A12-token A12-narrow-set A12-narrow-jobs A12-floor A12-total; do
  grep -q "^OK $id " "$REAL_OUT" || grep -q "^RED $id " "$REAL_OUT" || no "check $id never ran"
done

# ── scanner controls: decoys are not commands, real forms are ───────────────────────────────
mkdir -p "$WORK/scan"
cat > "$WORK/scan/decoy.yml" <<'YML'
name: decoy
on: workflow_dispatch
env:
  INFRA_DIR: apps/web-platform/infra
jobs:
  decoy:
    runs-on: ubuntu-latest
    steps:
      - working-directory: ${{ env.INFRA_DIR }}
        run: |
          echo "::error::run terraform plan by hand; then terraform apply"
          # terraform apply -auto-approve
          printf 'The plan step runs `terraform plan`\n'
          cat <<EOF
          terraform state rm cloudflare_record.www
          EOF
          LEVER="Run a plan first; terraform apply tfplan"
YML
cat > "$WORK/scan/real.yml" <<'YML'
name: real
on: workflow_dispatch
env:
  INFRA_DIR: apps/web-platform/infra
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: |
          OUT="$(terraform -chdir=apps/web-platform/infra plan -no-color)"
  b:
    runs-on: ubuntu-latest
    steps:
      - working-directory: ${{ env.INFRA_DIR }}
        run: |
          doppler run --name-transformer tf-var -- \
            terraform apply tfplan
  c:
    runs-on: ubuntu-latest
    steps:
      - run: |
          cd "$INFRA_DIR" && terraform state mv a b
YML
cp "$WFDIR/apply-web-platform-infra.yml" "$WORK/scan/"
SCAN_OUT="$(analyze "$WORK/scan" "$ACTION" "" "$EXEMPT_LIST" "")"
# A negative row: it also requires the A1-unknown-planner line itself, so a crashed or silent run
# (no line at all) cannot pass it vacuously.
if ! grep -qE '^(OK|RED) A1-unknown-planner ' <<<"$SCAN_OUT"; then
  no "scanner: the analyzer printed no A1-unknown-planner line ($(head -c 300 <<<"$SCAN_OUT"))"
elif grep -q '^OK A1-unknown-planner .*decoy' <<<"$SCAN_OUT" || grep -q "^RED A1-unknown-planner .*'decoy.yml'" <<<"$SCAN_OUT"; then
  no "scanner: quoted/commented/heredoc terraform text was derived as a command (decoy.yml)"
else
  ok "scanner: echo/printf/comment/heredoc/assignment terraform text is not a command"
fi
if grep -q "^RED A1-unknown-planner .*'real.yml'" <<<"$SCAN_OUT"; then
  ok "scanner: \$(terraform -chdir=…), a continued 'doppler run -- terraform' and 'cd \"\$INFRA_DIR\" &&' are commands"
else
  no "scanner: real.yml's three command forms were not derived ($(grep A1-unknown <<<"$SCAN_OUT"))"
fi

for id in A12-narrow-set A12-floor A12-total; do
  if grep -q "^RED $id " <<<"$SCAN_OUT"; then ok "MUT a tree without the narrow callers: $id RED"; else no "MUT a tree without the narrow callers: $id stayed green or never ran"; fi
done

# ── (11) the caller drive ──────────────────────────────────────────────────────────────────
DRIVER="$WORK/drive.py"
cat > "$DRIVER" <<'PY'
"""Drives every loader call's parsed inputs through the action. OK/RED lines; anything it cannot
render is FATAL (a non-zero exit, which drive() turns into one CRASH line)."""
import glob, json, os, re, shutil, subprocess, sys
import yaml
Loader = getattr(yaml, "CSafeLoader", yaml.SafeLoader)
wfdir, action_path, repo, work, exempt_s = sys.argv[1:6]
EXEMPT = set(exempt_s.split())
TOKEN = "fixture-deploy-channel-token"
NARROW_KEYS = {"doppler-project", "doppler-token-deploy-channel"}
def out(kind, cid, msg): print("%s %s %s" % (kind, cid, msg))
def fatal(msg): sys.exit("[FATAL] " + msg)
EXPR = re.compile(r"\$\{\{\s*(.*?)\s*\}\}", re.S)

action = yaml.load(open(action_path).read(), Loader=Loader)
steps = action["runs"]["steps"]
# The reviewed shape. This drive runs the load and gate bodies itself, so an `if:`, another shell or
# an extra step in the action would change a real run and not this one. The install body is not read.
if not (len(steps) == 3 and set(steps[0]) == {"name", "shell", "env", "run"} and steps[1].get("id") == "load" and set(steps[1]) == {"name", "id", "shell", "env", "run"}
        and set(steps[2]) == {"name", "shell", "env", "run"} and steps[1]["shell"] == steps[2]["shell"] == "bash"):
    fatal("action.yml is not the reviewed install, load, gate shape: review the change, then update this check")
load, gate = steps[1], steps[2]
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
def action_env(env, w, ctx):
    """The action's own env map, over exactly the forms it uses today."""
    inp = dict(DEFAULTS); inp.update(w)
    res = {}
    for k, v in (env or {}).items():
        v = scalar(v)
        m = EXPR.fullmatch(v)
        if not m:
            if "${{" in v: fatal("env %s: unrendered expression %r" % (k, v))
            res[k] = v; continue
        e = m.group(1)
        mi = re.fullmatch(r"inputs\.([a-z-]+)( != '')?", e)
        if mi and mi.group(1) in inp:
            res[k] = scalar(inp[mi.group(1)] != "") if mi.group(2) else inp[mi.group(1)]
        elif e in ctx: res[k] = ctx[e]
        else: fatal("action.yml env %s: unknown expression form %r; add the form to action_env()" % (k, e))
    return res

# ── a mirrored tree (links) so GITHUB_ACTION_PATH/../../.. is a repo root, and the stubs ──
tree, bind = os.path.join(work, "tree"), os.path.join(work, "bin")
apath = os.path.join(tree, ".github/actions/infra-credentials")
os.makedirs(apath); os.makedirs(bind)
for d in ("apps", "tests"): os.symlink(os.path.join(repo, d), os.path.join(tree, d))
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
stub("aws", "printf 'aws %%s\\n' \"$*\" >> '%s'\nexit 1\n" % calls_log)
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
    r = subprocess.run(["/bin/bash", "--noprofile", "--norc", "-eo", "pipefail", f], env=env,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60, cwd=tree)
    return r.returncode, r.stdout

PAYLOAD = {"FIXTURE_CHANNEL_KEY": "fixture-channel-value"}
def context(rel, jid, source):
    return {"github.workflow_ref": "o/r/.github/workflows/%s@refs/heads/main" % rel, "github.job": jid,
            "github.event_name": "workflow_dispatch", "github.event.inputs.web_host_key": "",
            "steps.load.outputs.source": source}
def base_env(job_env):
    e = dict(job_env)
    e.update(PATH=PATH, HOME=work, TMPDIR=work, RUNNER_TEMP=work, GITHUB_ACTION_PATH=apath,
             GITHUB_STEP_SUMMARY=os.devnull)
    return e
def drive(rel, jid, w, job_env, data=PAYLOAD):
    """Load then gate. -> (load_rc, gate_rc, gate_out, aws_called, payload_arrived)"""
    with open(payload, "w") as fh: json.dump(data, fh)
    gh_env, gh_out = os.path.join(work, "gh_env"), os.path.join(work, "gh_out")
    for p in (gh_env, gh_out, calls_log): open(p, "w").close()
    env = base_env(job_env)
    env.update(action_env(load["env"], w, context(rel, jid, "")), GITHUB_ENV=gh_env, GITHUB_OUTPUT=gh_out)
    lrc, lout = bash(load["run"], env, "load")
    if lrc != 0: return lrc, None, lout, False, False
    exported, source = parse_kv(gh_env), parse_kv(gh_out).get("source", "")
    env = base_env(job_env); env.update(exported)
    env.update(action_env(gate["env"], w, context(rel, jid, source)))
    grc, gout = bash(gate["run"], env, "gate")
    aws = any(l.startswith("aws ") for l in open(calls_log).read().splitlines())
    return lrc, grc, gout, aws, all(exported.get(k) == v for k, v in data.items())
def decide(env):
    r = subprocess.run(["/bin/bash", "-c", 'source "$1"; cfam_scope', "_",
                        os.path.join(repo, "apps/web-platform/infra/scripts/cf-account-migration-complete.sh")],
                       env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, timeout=60)
    return r.stdout.strip()

narrow, others = [], []
for f in sorted(glob.glob(os.path.join(wfdir, "*.yml")) + glob.glob(os.path.join(wfdir, "*.yaml"))):
    t = open(f).read()
    if "infra-credentials" not in t: continue
    doc, rel = yaml.load(t, Loader=Loader) or {}, os.path.basename(f)
    for jid, job in (doc.get("jobs") or {}).items():
        for i, s in enumerate(job.get("steps") or []):
            if "infra-credentials" not in str(s.get("uses") or ""): continue
            je = {}
            for src in (doc.get("env"), job.get("env"), s.get("env")):
                je.update({k: caller_value(v) for k, v in (src or {}).items()})
            w = {k: caller_value(v) for k, v in (s.get("with") or {}).items()}
            (narrow if set(w) == NARROW_KEYS else others).append((rel, jid, i, w, je))
for rel, jid, i, w, je in narrow:
    lrc, grc, gout, aws, arrived = drive(rel, jid, w, je)
    want = "scope=exempt-workflow" if rel in EXEMPT else "scope=exempt-load name=deploy-channel"
    good = lrc == 0 and grc == 0 and not aws and arrived and want in gout
    out("OK" if good else "RED", "A11-narrow-call", "%s/%s step %d: load rc=%s gate rc=%s aws=%s payload=%s %s" % (
        rel, jid, i, lrc, grc, aws, arrived, (gout or "").strip().splitlines()[:2]))
out("OK" if len(narrow) == 11 else "RED", "A11-narrow-count", "%d narrow calls driven (this count and NARROW_WANT both say 11)" % len(narrow))
bad = []
for rel, jid, i, w, je in others:
    env = base_env(je); env.update(action_env(gate["env"], w, context(rel, jid, "tier_b_deploy_channel")))
    got = decide(env)
    ref = decide({k: v for k, v in env.items() if k not in ("CFAM_LOAD_SOURCE", "CFAM_BROAD_TOKEN_PASSED")})
    if not got or got.startswith("exempt-load") or got != ref: bad.append("%s/%s step %d: %r vs %r" % (rel, jid, i, got, ref))
out("RED" if bad or len(others) < 40 else "OK", "A11-other-calls", "; ".join(bad[:5]) if bad
    else "only %d other calls read (floor 40)" % len(others) if len(others) < 40
    else "%d other calls keep their decision with the source forced to the narrow value" % len(others))
base = {"doppler-project": "soleur-deploy-channel", "doppler-token-deploy-channel": TOKEN}
for label, extra, data in (
        ("CFAM_BROAD_TOKEN_PASSED", {"doppler-token-infra-privileged": "synthetic-broad"}, PAYLOAD),
        ("CFAM_DOPPLER_TOKEN_LEGACY", {"doppler-token-legacy": "synthetic-legacy"}, PAYLOAD),
        ("TF_STATE_AWS_ACCESS_KEY_ID", {}, dict(PAYLOAD, TF_STATE_AWS_ACCESS_KEY_ID="synthetic-id"))):
    lrc, grc, gout, aws, _ = drive("canary-status.yml", "read-canary-status", dict(base, **extra), {}, data)
    good = lrc == 0 and grc == 2 and not aws and "scope=gated mode=full job=read-canary-status narrow_refused=%s\n" % label in (gout or "")
    out("OK" if good else "RED", "A11-gated-narrow", "a narrow load refused for %s: load rc=%s gate rc=%s" % (label, lrc, grc))
lrc, grc, *_ = drive("canary-status.yml", "read-canary-status", dict(base, **{"doppler-token-deploy-channel": "wrong"}), {})
out("OK" if lrc != 0 and grc is None else "RED", "A11-stub-authenticates", "a wrong deploy-channel token fails the load (rc=%s)" % lrc)
PY
drive() { # <name> <action>: driver lines; a crash is one CRASH line (never read as a verdict)
  local o rc=0
  mkdir -p "$WORK/drive.$1"
  o="$(python3 "$DRIVER" "$WFDIR" "$2" "$REPO" "$WORK/drive.$1" "$EXEMPT_WF" 2>&1)" || rc=$?
  if (( rc != 0 )); then printf 'CRASH rc=%s: %s\n' "$rc" "${o//$'\n'/ | }"; else printf '%s\n' "$o"; fi
}
DRIVE_OUT="$WORK/drive.out"
drive real "$ACTION" > "$DRIVE_OUT"
while IFS= read -r line; do
  kind="${line%% *}"; rest="${line#* }"
  case "$kind" in
    OK) ok "$rest" ;;
    RED) no "$rest" ;;
    *) no "caller drive emitted an unexpected line: $line" ;;
  esac
done < "$DRIVE_OUT"
for id in A11-narrow-call A11-narrow-count A11-other-calls A11-gated-narrow A11-stub-authenticates; do
  grep -qE "^(OK|RED) $id " "$DRIVE_OUT" || no "check $id never ran"
done
# drive_row <label> <sed-expr> <expected line regex>: a mutated action through the drive.
drive_row() {
  local n; n="$(printf '%s' "$1" | tr -c 'A-Za-z0-9' '_')"
  sed -E "$2" "$ACTION" > "$WORK/drive-$n.yml"
  if cmp -s "$ACTION" "$WORK/drive-$n.yml"; then no "MUT $1: did not land"
  elif grep -qE "$3" <<<"$(drive "$n" "$WORK/drive-$n.yml")"; then ok "MUT $1: caught by the caller drive"
  else no "MUT $1: the caller drive stayed green"; fi
}
# An expression the driver cannot render is FATAL, never an empty string that reads as benign.
drive_row "an unknown action expression" 's#^        CFAM_JOB: .*$#&\n        CFAM_EXTRA: ${{ github.actor }}#' '^CRASH .*unknown expression form'
drive_row "another shell on the action's load step" '/^      id: load$/,/shell: /s#shell: bash#shell: sh#' '^CRASH .*not the reviewed install, load, gate shape'
drive_row "a condition on the action's install step" '0,/^      shell: bash$/s##      if: false\n&#' '^CRASH .*not the reviewed install, load, gate shape'
drive_row "an if on the action's load step" 's#^      id: load$#&\n      if: ${{ inputs.doppler-project == '"''"' }}#' '^CRASH .*not the reviewed install, load, gate shape'
drive_row "the source binding is blanked" 's#CFAM_LOAD_SOURCE: .*#CFAM_LOAD_SOURCE: ""#' '^RED A11-narrow-call '
drive_row "the broad flag is a literal false" 's#CFAM_BROAD_TOKEN_PASSED: .*#CFAM_BROAD_TOKEN_PASSED: "false"#' '^RED A11-gated-narrow '

# ── mutation rows ──────────────────────────────────────────────────────────────────────────
# mirror <name>: a workflows dir of symlinks to the real files, so one file can be replaced.
mirror() {
  local d="$WORK/mut/$1"
  mkdir -p "$d/wf"
  for f in "$WFDIR"/*.yml "$WFDIR"/*.yaml; do [[ -e "$f" ]] && ln -s "$f" "$d/wf/$(basename "$f")"; done
  cp "$ACTION" "$d/action.yml"
  printf '%s' "$d"
}
# mut_row <label> <check-id> <file> <sed-expr> [action|wf] [RED|OK, default RED]
mut_row() {
  local label="$1" id="$2" file="$3" expr="$4" what="${5:-wf}" want="${6:-RED}" d src dst o
  d="$(mirror "$(printf '%s' "$label" | tr -c 'A-Za-z0-9' '_')")"
  if [[ "$what" == action ]]; then src="$ACTION"; dst="$d/action.yml"; else src="$WFDIR/$file"; dst="$d/wf/$file"; rm -f "$dst"; fi
  if ! sed -E "$expr" "$src" > "$dst.tmp" || [[ "$want" == OK && ! -s "$dst.tmp" ]]; then no "MUT $label: the sed failed"; return; fi
  mv "$dst.tmp" "$dst"
  if cmp -s "$src" "$dst"; then no "MUT $label: the mutation did not land (cmp identical)"; return; fi
  # A crash that printed RED is not a kill: run_analyzer turns it into one CRASH line.
  o="$(analyze "$d/wf" "$d/action.yml")"
  if grep -q "^$want $id " <<<"$o"; then ok "MUT $label: $id $want"; else no "MUT $label: $id is not $want or crashed ($(grep -m1 -E " $id |^CRASH " <<<"$o"))"; fi
}
# mut_row must be able to fail: the wrong verdict, a sed that errors, and one that blanks the file.
DATE_SED='s#^jobs:$#env: {D: 2026-01-01, T: 2026-01-01T00:00:00Z}\njobs:#'
_pc_p=$PASS; _pc_f=$FAIL; _pc_c=$CASES
mut_row "control wrong verdict" A12-token auto-label-security.yml "$DATE_SED" wf RED >/dev/null
mut_row "control sed error"     A12-narrow-set canary-status.yml 's#x' wf RED >/dev/null 2>&1
mut_row "control blank file"    A12-token auto-label-security.yml 'd' wf OK >/dev/null
if (( PASS != _pc_p || FAIL != _pc_f + 3 || CASES != _pc_c + 3 )); then
  printf '[FATAL] mut_row passed a row that must fail\n' >&2
  exit 2
fi
PASS=$_pc_p; FAIL=$_pc_f; CASES=$_pc_c
AWPI=apply-web-platform-infra.yml
mut_row "an exempt workflow starts planning the root" A6-exempt-no-root-planner apply-github-infra.yml 's#^  INFRA_DIR: infra/github#  INFRA_DIR: apps/web-platform/infra#'
mut_row "an exempt workflow calls a local reusable workflow" A8-exempt-no-reusable-loader apply-github-infra.yml 's#^jobs:$#jobs:\n  smuggle:\n    uses: ./.github/workflows/bastion-host-create.yml#'
mut_row "an exempt workflow calls an expression-built reusable workflow" A8-exempt-no-reusable-loader apply-github-infra.yml 's#^jobs:$#jobs:\n  smuggle: { uses: "${{ inputs.callee }}" }#'
mut_row "a cf-account-migrate job's timeout no longer covers the verify cap" A4-migrate cf-account-migrate.yml '0,/^    timeout-minutes: 30$/s//    timeout-minutes: 20/'
mut_row "a gated root's directory becomes unresolvable" A1-unresolvable cf-lb-overlay.yml      's#^  INFRA_DIR: apps/web-platform/infra#  INFRA_DIR: ${{ vars.SOME_DIR }}#'
mut_row "a root planner drops the loader entirely"  A1-unknown-planner  apply-deploy-pipeline-fix.yml 's#uses: \./\.github/actions/infra-credentials#uses: ./.github/actions/not-the-loader#'
mut_row "the loader is removed from one gated job"  A2-loader-first     "$AWPI"                '/^  apply:$/,/^  [a-z_]+:$/s#uses: \./\.github/actions/infra-credentials#uses: ./.github/actions/not-the-loader#'
mut_row "the loader step becomes conditional"       A2-loader-first     cf-lb-overlay.yml      's#^( +)uses: \./\.github/actions/infra-credentials$#\1uses: ./.github/actions/infra-credentials\n\1if: ${{ inputs.skip != true }}#'
mut_row "the loader step gets continue-on-error"    A2-loader-first     "$AWPI"                's#^( +)uses: \./\.github/actions/infra-credentials$#\1uses: ./.github/actions/infra-credentials\n\1continue-on-error: true#'
mut_row "the token lands in apply-web-platform-infra.yml" A5-no-token   "$AWPI"                '1s#^#\# see cf-account-migrate.yml\n#'
mut_row "predicate step made conditional"           A2-action-step      "" 's#^    - name: Cloudflare account migration in-progress gate \(\#12931\)$#&\n      if: ${{ github.job != '"'"'x'"'"' }}#' action
mut_row "predicate step exit masked"                A2-action-step      "" 's#--from-r2$#--from-r2 || true#' action
# S1 in block form: in a plain scalar a leading `!` is a YAML tag, so the bypass is `run: |` + `! bash …`.
mut_row "predicate exit negated (S1)"               A2-action-step      "" 's#^      run: (bash .*cf-account-migration-complete\.sh" --from-r2)$#      run: |\n        ! \1#' action
mut_row "predicate backgrounded (S2)"               A2-action-step      "" 's#^(      run: bash .*cf-account-migration-complete\.sh" --from-r2)$#\1 \&#' action
mut_row "predicate piped into cat (S3)"             A2-action-step      "" 's#^(      run: bash .*cf-account-migration-complete\.sh" --from-r2)$#\1 | cat#' action
mut_row "the migrate workflow is emptied"           A4-migrate          cf-account-migrate.yml '1,$d'
mut_row "predicate env interpolates the raw input"  A2-action-step      "" 's#CFAM_WEB_HOST_KEY: \$\{\{ github\.event\.inputs\.web_host_key \}\}#CFAM_WEB_HOST_KEY: ${{ inputs.web_host_key }}#' action
mut_row "predicate step dropped"                    A2-action-step      "" '/^    - name: Cloudflare account migration in-progress gate/,$d' action

# #9294: the narrow load, on canary-status.yml, the smallest narrow caller.
mut_row "the predicate reads the source from an input" A2-action-step    "" 's#CFAM_LOAD_SOURCE: .*#CFAM_LOAD_SOURCE: ${{ inputs.doppler-project }}#' action
mut_row "the broad-token binding is dropped"         A2-action-step      "" '/CFAM_BROAD_TOKEN_PASSED:/d' action
mut_row "a root planner's load becomes narrow"       A2-loader-first     cf-lb-overlay.yml      's#doppler-token-infra-privileged: .*#doppler-project: soleur-deploy-channel#; s#doppler-token-legacy: .*#doppler-token-deploy-channel: ${{ secrets.DOPPLER_TOKEN_DEPLOY_CHANNEL }}#'
mut_row "a narrow project becomes an expression"     A12-classify         canary-status.yml      's#doppler-project: soleur-deploy-channel#doppler-project: ${{ inputs.p }}#'
mut_row "both narrow inputs are spelled in another case" A12-classify   canary-status.yml      's#doppler-project: soleur-deploy-channel#Doppler-Project: soleur-deploy-channel#; s#doppler-token-deploy-channel:#Doppler-Token-Deploy-Channel:#'
mut_row "the loader path gains a trailing slash"     A12-classify         canary-status.yml      's#uses: \./\.github/actions/infra-credentials$#&/#'
mut_row "a job env aliases the deploy-channel token" A12-token            canary-status.yml      's#^  read-canary-status:$#&\n    env: {X: "${{ secrets.doppler_token_deploy_channel }}"}#'
mut_row "an escaped loader call in a workflow without one" A12-narrow-set auto-label-security.yml 's#^jobs:$#jobs:\n  smuggle:\n    runs-on: ubuntu-latest\n    steps:\n      - uses: "./.github/actions/infra\\x2dcredentials"\n        with: {doppler-project: soleur-deploy-channel, doppler-token-deploy-channel: "${{ secrets.\\x44OPPLER_TOKEN_DEPLOY_CHANNEL }}"}#'
mut_row "an unparseable file hides an escaped loader call" A12-token auto-label-security.yml 's#^jobs:$#jobs:\n  smuggle:\n    runs-on: ubuntu-latest\n    env: {EQ: =}\n    steps:\n      - uses: "./.github/actions/infra\\x2dcredentials"\n        with: {doppler-project: soleur-deploy-channel, doppler-token-deploy-channel: "${{ secrets.\\x44OPPLER_TOKEN_DEPLOY_CHANNEL }}"}#'
mut_row "a scanner error hides an escaped loader call" A12-token auto-label-security.yml 's#^jobs:$#jobs:\n  smuggle:\n    runs-on: ubuntu-latest\n    env: {A: @b}\n    steps:\n      - uses: "./.github/actions/infra\\x2dcredentials"\n        with: {doppler-project: soleur-deploy-channel, doppler-token-deploy-channel: "${{ secrets.\\x44OPPLER_TOKEN_DEPLOY_CHANNEL }}"}#'
# A date scalar is readable, so it must stay OK (the one row that expects OK).
mut_row "a date scalar in a workflow"                A12-token            auto-label-security.yml "$DATE_SED" wf OK
mut_row "two date keys read as one"                  A12-token            auto-label-security.yml 's#^jobs:$#env: {2026-01-01T00:00:00Z: "${{ secrets.X }}", 2026-01-01T00:00:00.0Z: x}\njobs:#'
mut_row "a merge key is shadowed"                    A12-token            auto-label-security.yml 's#^jobs:$#env: {<<: {X: "${{ secrets.X }}"}, X: a}\njobs:#'
mut_row "a tag changes a scalar"                     A12-token            auto-label-security.yml 's#^jobs:$#env: {X: !!null "${{ secrets.X }}"}\njobs:#'
DOT="$(mirror dot_named_workflow)"
ln -s "$WFDIR/auto-label-security.yml" "$DOT/wf/.x.yml"
if grep -q '^RED A12-token .*\.x\.yml' <<<"$(analyze "$DOT/wf" "$DOT/action.yml")"; then ok "MUT a dot-named workflow: A12-token RED"; else no "MUT a dot-named workflow stayed green or crashed"; fi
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

# The .github walk reads the repo root, which no row above replaces.
mkdir -p "$WORK/walk/.github/actions/w"
printf 'echo "$doppler_token_deploy_channel"\n' > "$WORK/walk/.github/actions/w/x.sh"
o="$(run_analyzer "$WFDIR" "$ACTION" "$EXEMPT_WF" "$PLAN_ONLY" "$EXEMPT_LIST" "$WORK/walk")"
if grep -q "^RED A12-token .*actions/w/x.sh: mentions DOPPLER_TOKEN_DEPLOY_CHANNEL outside a workflow" <<<"$o"; then ok "MUT a file beside the workflows names the token: A12-token RED"; else no "MUT a file beside the workflows names the token: stayed green ($(grep -m1 -E ' A12-token |^CRASH' <<<"$o"))"; fi

# Script-list mutations: the lists come from the script, so drive the analyzer with mutated lists.
o="$(analyze "$WFDIR" "$ACTION" "$EXEMPT_WF key-rotate.yml" "$EXEMPT_LIST")"
if grep -q "^RED A6-exempt-no-root-planner .*key-rotate.yml via bash scripts/key-rotate.sh" <<<"$o"; then ok "MUT exempt list gains key-rotate.yml: A6 RED via scripts/key-rotate.sh (+ the sourced inngest-key-rotate.sh)"; else no "MUT exempt list gains key-rotate.yml: stayed green ($(grep ' A6-exempt-no' <<<"$o"))"; fi
o="$(analyze "$WFDIR" "$ACTION" "$EXEMPT_WF bastion-host-create.yml" "$EXEMPT_LIST")"
if grep -q "^RED A8-exempt-no-reusable-loader .*bastion-host-create.yml is workflow_call-only" <<<"$o"; then ok "MUT exempt list gains the workflow_call-only bastion workflow: A8 RED"; else no "MUT exempt list gains bastion-host-create.yml: stayed green ($(grep ' A8-exempt' <<<"$o"))"; fi
o="$(analyze "$WFDIR" "$ACTION" "$EXEMPT_WF inngest-key-rotate.yml" "$EXEMPT_LIST")"
if grep -q "^RED A6-exempt-no-root-planner .*inngest-key-rotate.yml via bash scripts/inngest-key-rotate.sh" <<<"$o"; then ok "MUT exempt list gains inngest-key-rotate.yml: A6 RED via its script"; else no "MUT exempt list gains inngest-key-rotate.yml: stayed green"; fi
o="$(analyze "$WFDIR" "$ACTION" "$EXEMPT_WF apply-web-platform-infra.yml" "$EXEMPT_LIST")"
if grep -q "^RED A6-exempt-no-root-planner .*apply-web-platform-infra.yml (inline)" <<<"$o"; then ok "MUT exempt list gains apply-web-platform-infra.yml: A6 RED (inline root terraform)"; else no "MUT exempt list gains apply-web-platform-infra.yml: stayed green"; fi
o="$(analyze "$WFDIR" "$ACTION" "$EXEMPT_WF infra-validation.yml" "$EXEMPT_LIST")"
if grep -q "^RED A1-exempt-callers .*infra-validation.yml" <<<"$o"; then ok "MUT exempt list gains a non-caller: A1-exempt-callers RED"; else no "MUT exempt list gains a non-caller: stayed green"; fi
o="$(analyze "$WFDIR" "$ACTION" "$EXEMPT_WF" "$EXEMPT_LIST apply")"
if grep -q "^RED A3-exempt-jobs .*apply runs" <<<"$o"; then ok "MUT exempt list gains the planning job 'apply': A3-exempt-jobs RED"; else no "MUT exempt list gains 'apply': stayed green"; fi
o="$(analyze "$WFDIR" "$ACTION" "$EXEMPT_WF" "$EXEMPT_LIST no_such_job")"
if grep -q "^RED A3-exempt-jobs .*no_such_job is not a job" <<<"$o"; then ok "MUT exempt list gains a stale name: A3-exempt-jobs RED"; else no "MUT exempt list gains a stale name: stayed green"; fi
o="$(analyze "$WFDIR" "$ACTION" "$EXEMPT_WF" "$EXEMPT_LIST" "$PLAN_ONLY not-exempt.yml")"
if grep -q "^RED A1-plan-only-subset " <<<"$o"; then ok "MUT plan-only gains a name outside the exempt list: A1-plan-only-subset RED"; else no "MUT plan-only subset: stayed green"; fi

# (6) controls on synthesized trees: a subdir root and a read-only `terraform output` stay green,
# a bash-run script that applies the root goes red.
mkdir -p "$WORK/a6/wf" "$WORK/a6/repo/scripts"
cp "$WFDIR/$AWPI" "$WORK/a6/wf/"
cat > "$WORK/a6/repo/scripts/sub.sh" <<'SH'
# the parent root apps/web-platform/infra is read only through remote state
cd apps/web-platform/infra/sentry && terraform apply -auto-approve tfplan
SH
cat > "$WORK/a6/repo/scripts/out.sh" <<'SH'
terraform -chdir=apps/web-platform/infra init -backend=false
terraform -chdir=apps/web-platform/infra output -raw server_ip
SH
cat > "$WORK/a6/repo/scripts/lib.sh" <<'SH'
ROOT_DIR="${ROOT:-.}/apps/web-platform/infra"
SH
cat > "$WORK/a6/repo/scripts/root.sh" <<'SH'
source "$HERE/scripts/lib.sh"
run() { ( cd "$ROOT_DIR" && doppler run -- \
    terraform "$@" ); }
SH
for n in sub out root; do
  cat > "$WORK/a6/wf/x-$n.yml" <<YML
name: x
on: workflow_dispatch
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: ./.github/actions/infra-credentials
      - run: bash scripts/$n.sh apply
YML
done
a6() { run_analyzer "$WORK/a6/wf" "$ACTION" "$1" "" "$EXEMPT_LIST" "$WORK/a6/repo"; }
if grep -q '^OK A6-exempt-no-root-planner ' <<<"$(a6 x-sub.yml)"; then ok "A6 control: a subdir apply with the root named only in a comment is not a root planner"; else no "A6 control: subdir script reddened ($(a6 x-sub.yml | grep A6-exempt))"; fi
if grep -q '^OK A6-exempt-no-root-planner ' <<<"$(a6 x-out.yml)"; then ok "A6 control: a root 'terraform init' + 'output' (read-only) is not a root planner"; else no "A6 control: read-only script reddened ($(a6 x-out.yml | grep A6-exempt))"; fi
if grep -q '^RED A6-exempt-no-root-planner .*x-root.yml via bash scripts/root.sh' <<<"$(a6 x-root.yml)"; then ok "A6: a bash-run script whose sourced lib names the bare root and runs terraform \"\$@\" is a root planner"; else no "A6: script-wrapped root planner not seen ($(a6 x-root.yml | grep A6-exempt))"; fi

# (i)/(ii): the predicate's own scope decision, deny by default.
scope_of() { CFAM_WORKFLOW_REF="example-org/example-repo/.github/workflows/$1@refs/heads/main" CFAM_JOB="${2:-x}" CFAM_EVENT_NAME=workflow_dispatch CFAM_WEB_HOST_KEY="" bash -c 'source "$1"; cfam_scope' _ "$SCRIPT" 2>/dev/null; }
for w in new-planner.yml key-rotate.yml inngest-key-rotate.yml; do
  if [[ "$(scope_of "$w")" == "gated full" ]]; then ok "scope: $w is gated full (deny by default)"; else no "scope: $w -> '$(scope_of "$w")', want 'gated full'"; fi
done
# Every named exempt workflow being exempt-workflow is B19 in cf-account-migration-complete.test.sh.

# (7) the job script carries no workflow-file list: it reads the predicate's exempt list.
JOB="$REPO/apps/web-platform/infra/scripts/cf-account-migrate-job.sh"
wf_tokens() { awk '!/^[[:space:]]*#/' "$1" | grep -oE '[A-Za-z0-9_-]+\.ya?ml' | sort -u | tr '\n' ' '; }
if [[ -f "$JOB" && -z "$(wf_tokens "$JOB")" ]]; then ok "the job script names no workflow file outside comments"; else no "the job script names workflow files: [$(wf_tokens "$JOB")]"; fi
sed 's/^readonly LIVE_STATUSES=/readonly GATED_WORKFLOWS=(apply-web-platform-infra.yml key-rotate.yml)\n&/' "$JOB" > "$WORK/job-mut.sh"
if ! cmp -s "$JOB" "$WORK/job-mut.sh" && [[ -n "$(wf_tokens "$WORK/job-mut.sh")" ]]; then ok "MUT a hand list in the job script: (7) RED"; else no "MUT a hand list in the job script: did not land or stayed green"; fi

# (4) against a synthesized cf-account-migrate.yml, so the check is exercised before the real one lands.
mig_fixture() { # <dir>
  mkdir -p "$1"
  cat > "$1/cf-account-migrate.yml" <<'YML'
name: cf-account-migrate
on:
  workflow_dispatch:
    inputs:
      migrate_phase: {type: choice, options: [redirects-dns, zone-rest]}
concurrency:
  group: terraform-apply-web-platform-host
  cancel-in-progress: false
jobs:
  cf_account_migrate_rehearsal:
    if: inputs.rehearsal
    runs-on: ubuntu-latest
    timeout-minutes: 30
    environment: infra-privileged
    steps:
      - run: echo "no ssh here; never ssh into a host"
      - name: Migrate (rehearsal)
        env:
          MIGRATE_PHASE: ${{ inputs.migrate_phase }}
          CONFIRM: ${{ inputs.confirm }}
          REHEARSAL: "true"
          REASON: ${{ inputs.reason }}
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
          GH_REPO: ${{ github.repository }}
          DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN }}
        run: bash apps/web-platform/infra/scripts/cf-account-migrate-job.sh
      - if: failure() || cancelled()
        uses: ./.github/actions/notify-ops-email
  cf_account_migrate_apply:
    if: ${{ !inputs.rehearsal }}
    runs-on: ubuntu-latest
    timeout-minutes: 30
    environment: web-platform-infra-apply
    steps:
      - name: Migrate (apply)
        env:
          MIGRATE_PHASE: ${{ inputs.migrate_phase }}
          CONFIRM: ${{ inputs.confirm }}
          REHEARSAL: "false"
          REASON: ${{ inputs.reason }}
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
          GH_REPO: ${{ github.repository }}
          DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN }}
        run: bash apps/web-platform/infra/scripts/cf-account-migrate-job.sh
      - if: failure() || cancelled()
        uses: ./.github/actions/notify-ops-email
YML
  cp "$WFDIR/$AWPI" "$1/"
}
mig_fixture "$WORK/mig-ok"
o="$(analyze "$WORK/mig-ok" "$ACTION" "" "$EXEMPT_LIST" "")"
if grep -q '^OK A4-migrate ' <<<"$o"; then ok "A4 control: a conforming cf-account-migrate.yml fixture is green"; else no "A4 control: conforming fixture not green ($(grep -E 'A4|^CRASH' <<<"$o"))"; fi
mig_mut() { # <label> <sed-expr>
  local d
  d="$WORK/mig-$(printf '%s' "$1" | tr -c 'A-Za-z0-9' '_')"
  mig_fixture "$d"
  sed -E "$2" "$WORK/mig-ok/cf-account-migrate.yml" > "$d/cf-account-migrate.yml"
  if cmp -s "$WORK/mig-ok/cf-account-migrate.yml" "$d/cf-account-migrate.yml"; then no "MUT A4 $1: did not land"; return; fi
  # Captured first: analyze writes the shared pickle cache, so it must finish before the verdict
  # is read; a crash that printed RED is not a kill (run_analyzer makes it one CRASH line).
  local o
  o="$(analyze "$d" "$ACTION" "" "$EXEMPT_LIST" "")"
  if grep -q '^RED A4-migrate ' <<<"$o"; then ok "MUT A4 $1: RED"; else no "MUT A4 $1: stayed green or crashed ($(grep -m1 '^CRASH' <<<"$o"))"; fi
}
mig_mut "concurrency group differs"   's#group: terraform-apply-web-platform-host#group: cf-migrate#'
mig_mut "cancel-in-progress true"     's#cancel-in-progress: false#cancel-in-progress: true#'
mig_mut "TF_LOG set"                  's#^(    steps:)$#    env:\n      TF_LOG: DEBUG\n\1#'
mig_mut "upload-artifact step"        's#^(    steps:)$#\1\n      - uses: actions/upload-artifact@v4#'
mig_mut "ssh bridge step"             's#^(    steps:)$#\1\n      - uses: ./.github/actions/cf-tunnel-ssh-bridge#'
mig_mut "an ssh command"              's#^      - run: echo "no ssh#      - run: ssh deploy@host true; echo "no ssh#'
mig_mut "apply environment literal swapped (W1)" 's#environment: web-platform-infra-apply#environment: infra-privileged#'
mig_mut "rehearsal environment literal swapped"  's#environment: infra-privileged#environment: web-platform-infra-apply#'
mig_mut "environment rendered from the input"    's#environment: web-platform-infra-apply#environment: ${{ inputs.rehearsal \&\& '"'"'infra-privileged'"'"' || '"'"'web-platform-infra-apply'"'"' }}#'
mig_mut "REHEARSAL literal swapped"              's#REHEARSAL: "false"#REHEARSAL: "true"#'
mig_mut "REHEARSAL rendered from the input"      's#REHEARSAL: "false"#REHEARSAL: ${{ inputs.rehearsal }}#'
mig_mut "apply if inverted"                      's#if: \$\{\{ !inputs\.rehearsal \}\}#if: inputs.rehearsal#'
mig_mut "a third job"                            's#^jobs:$#jobs:\n  extra:\n    runs-on: ubuntu-latest\n    steps:\n      - run: "true"#'
mig_mut "one job collapses both legs"            '/^  cf_account_migrate_apply:$/,$d'
mig_mut "the ops email misses a cancel or timeout" 's#if: failure\(\) \|\| cancelled\(\)$#if: failure()#'
mig_mut "the ops email runs before the job step" '/^  cf_account_migrate_apply:$/,${/^      - if: failure\(\) \|\| cancelled\(\)$/d;/^        uses: \.\/\.github\/actions\/notify-ops-email$/d;s#^(    steps:)$#\1\n      - if: failure() || cancelled()\n        uses: ./.github/actions/notify-ops-email#}'
mig_mut "the job step gets continue-on-error"  's#^(        run: bash apps/web-platform/infra/scripts/cf-account-migrate-job\.sh)$#\1\n        continue-on-error: true#'
mig_mut "the job step exit is masked (|| true)" 's#^(        run: bash apps/web-platform/infra/scripts/cf-account-migrate-job\.sh)$#\1 || true#'
mig_mut "the job step gets if: false"          's#^(        run: bash apps/web-platform/infra/scripts/cf-account-migrate-job\.sh)$#\1\n        if: false#'
# D21: the shell or directory that runs the reviewed text, at step, job or workflow level.
mig_mut "the job step gets a no-op shell"      's#^(        run: bash apps/web-platform/infra/scripts/cf-account-migrate-job\.sh)$#\1\n        shell: "true {0}"#'
mig_mut "the job step gets a working-directory" 's#^(        run: bash apps/web-platform/infra/scripts/cf-account-migrate-job\.sh)$#\1\n        working-directory: /tmp#'
mig_mut "a job-level defaults.run.shell"       's#^(    timeout-minutes: 30)$#\1\n    defaults: {run: {shell: "true {0}"}}#'
mig_mut "a workflow-level defaults.run.shell"  's#^jobs:$#defaults:\n  run:\n    shell: "true {0}"\njobs:#'
# D18: the job timeout must cover the script's VERIFY_CAP plus the steps before it.
mig_mut "a job's timeout-minutes drops to 20"  '0,/^    timeout-minutes: 30$/s//    timeout-minutes: 20/'
mig_mut "a job's timeout-minutes is removed"   '0,/^    timeout-minutes: 30$/{/^    timeout-minutes: 30$/d}'
# The env that reaches the job step: an unreviewed step key, a changed value, a job-level env.
mig_mut "the job step env gains TF_CLI_ARGS_plan" 's#^(          DOPPLER_TOKEN: \$\{\{ secrets\.DOPPLER_TOKEN \}\})$#\1\n          TF_CLI_ARGS_plan: -refresh=false#'
mig_mut "the job step env re-points the phase" '0,/^          MIGRATE_PHASE: .*$/s//          MIGRATE_PHASE: zone-rest/'
mig_mut "the workflow env gains an unreviewed key" 's#^jobs:$#env:\n  TF_CLI_ARGS: -lock=false\njobs:#'
# The one optional key (group B's in-state-update expectation): accepted on the apply job with its
# literal value, refused on the rehearsal job and with any other value.
EISU='          CFAM_EXPECTED_IN_STATE_UPDATES: ${{ inputs.expected_in_state_updates }}'
mig_ctl() { # <label> <sed-expr>: the mutated fixture must stay GREEN
  local d o
  d="$WORK/mig-$(printf '%s' "$1" | tr -c 'A-Za-z0-9' '_')"
  mig_fixture "$d"
  sed -E "$2" "$WORK/mig-ok/cf-account-migrate.yml" > "$d/cf-account-migrate.yml"
  if cmp -s "$WORK/mig-ok/cf-account-migrate.yml" "$d/cf-account-migrate.yml"; then no "CTL A4 $1: did not land"; return; fi
  o="$(analyze "$d" "$ACTION" "" "$EXEMPT_LIST" "")"
  if grep -q '^OK A4-migrate ' <<<"$o"; then ok "CTL A4 $1: green"; else no "CTL A4 $1: reddened ($(grep -E 'A4|^CRASH' <<<"$o"))"; fi
}
mig_ctl "the apply job step carries CFAM_EXPECTED_IN_STATE_UPDATES with its literal value" "s#^(          REHEARSAL: \"false\")\$#\\1\\n${EISU//\$/\\$}#"
mig_mut "the rehearsal job step carries CFAM_EXPECTED_IN_STATE_UPDATES" "s#^(          REHEARSAL: \"true\")\$#\\1\\n${EISU//\$/\\$}#"
mig_mut "the apply job step's CFAM_EXPECTED_IN_STATE_UPDATES value is altered" 's#^(          REHEARSAL: "false")$#\1\n          CFAM_EXPECTED_IN_STATE_UPDATES: "cloudflare_ruleset.seo_config_settings"#'

# (9) Terraform side channels the plan JSON cannot show: plan-time data sources and apply-time
# provisioners on a spec member.
TFSCAN="$WORK/tfscan.py"
cat > "$TFSCAN" <<'PY'
"""argv: <root-dir> <spec address...>. Prints `OK|RED A9-plan-time-data …` and `OK|RED A9-spec-no-provisioner …`."""
import glob, os, re, sys
root, members = sys.argv[1], sys.argv[2:]

def blank(t):
    """Same length and newlines; strings, comments and heredoc bodies become spaces, so only code
    braces and code words remain. A template interpolation inside a string is blanked with it."""
    out, i, n, st = list(t), 0, len(t), []
    def sp(a, b):
        for k in range(a, b):
            if out[k] != "\n": out[k] = " "
    while i < n:
        c = t[i]
        mode = st[-1] if st else "N"
        if mode == "N":
            if c == "#" or t.startswith("//", i):
                j = t.find("\n", i); j = n if j < 0 else j; sp(i, j); i = j; continue
            if t.startswith("/*", i):
                j = t.find("*/", i + 2); j = n if j < 0 else j + 2; sp(i, j); i = j; continue
            m = re.match(r"<<-?([A-Za-z_][A-Za-z0-9_]*)[ \t]*\n", t[i:])
            if m:
                tag = m.group(1); j = i + m.end()
                while j < n:
                    e = t.find("\n", j); e = n if e < 0 else e
                    if t[j:e].strip() == tag: j = e; break
                    j = e + 1
                sp(i, j); i = j; continue
            if c == '"': st.append("S"); sp(i, i + 1); i += 1; continue
            i += 1; continue
        sp(i, i + 1)
        if mode == "S":
            if c == "\\": sp(i, i + 2); i += 2; continue
            if c == '"': st.pop(); i += 1; continue
            if t.startswith("$${", i) or t.startswith("%%{", i): sp(i, i + 3); i += 3; continue
            if t.startswith("${", i) or t.startswith("%{", i): st.append("T"); sp(i, i + 2); i += 2; continue
            i += 1; continue
        # T: code inside an interpolation; B: a brace group inside it
        if c == '"': st.append("S")
        elif c == "{": st.append("B")
        elif c == "}": st.pop()
        i += 1
    return "".join(out)

HDR = re.compile(r'^[ \t]*(resource|data)[ \t]+"?([A-Za-z0-9_-]+)"?[ \t]+"?([A-Za-z0-9_-]+)"?[ \t]*$')
def top_blocks(path):
    """-> [(kind, type, name, raw_body_blanked)] for top-level resource/data blocks, or raises."""
    raw = open(path).read(); b = blank(raw); res, d, start, hdr = [], 0, 0, None
    for i, c in enumerate(b):
        if c == "{":
            if d == 0:
                ls = raw.rfind("\n", 0, i) + 1
                hdr = HDR.match(raw[ls:i]); start = i
            d += 1
        elif c == "}":
            d -= 1
            if d < 0: raise ValueError("unbalanced } in %s" % path)
            if d == 0 and hdr: res.append((hdr.group(1), hdr.group(2), hdr.group(3), b[start:i + 1])); hdr = None
    if d != 0: raise ValueError("unbalanced { in %s" % path)
    return res

files = sorted(glob.glob(os.path.join(root, "*.tf")) + glob.glob(os.path.join(root, "modules", "**", "*.tf"), recursive=True))
jsons = sorted(glob.glob(os.path.join(root, "*.tf.json")) + glob.glob(os.path.join(root, "modules", "**", "*.tf.json"), recursive=True))
bad_d, bad_p, defs = [], [], {}
for f in jsons: bad_d.append("%s is a .tf.json file (not scanned)" % os.path.relpath(f, root))
for f in files:
    rel = os.path.relpath(f, root)
    try:
        blocks = top_blocks(f)
    except (ValueError, OSError) as e:
        bad_d.append("%s does not scan: %s" % (rel, e)); continue
    for kind, typ, name, body in blocks:
        if kind == "data" and typ in ("http", "external"):
            bad_d.append('%s declares data "%s" "%s" (it runs during terraform plan)' % (rel, typ, name))
        if kind == "resource" and os.path.dirname(rel) == "":
            defs.setdefault("%s.%s" % (typ, name), []).append((rel, body))
for a in members:
    got = defs.get(a, [])
    if len(got) != 1:
        bad_p.append("%s has %d resource blocks in the root (want exactly 1)" % (a, len(got))); continue
    if re.search(r"(?<![A-Za-z0-9_-])provisioner(?![A-Za-z0-9_-])", got[0][1]):
        bad_p.append("%s (%s) carries a provisioner block (it runs at apply, after the gate)" % (a, got[0][0]))
print("%s A9-plan-time-data %s" % ("RED" if bad_d else "OK", "; ".join(bad_d[:5]) if bad_d
      else "%d .tf files: no data \"http\"/\"external\", no .tf.json" % len(files)))
print("%s A9-spec-no-provisioner %s" % ("RED" if bad_p else "OK", "; ".join(bad_p[:5]) if bad_p
      else "all %d spec members found once; none carries a provisioner" % len(members)))
PY
INFRA_ROOT="$REPO/apps/web-platform/infra"
SPEC_MEMBERS="$(bash -c 'source "$1"; while IFS= read -r ph; do cf_account_migrate_phase_spec "$ph" | jq -r "keys[]"; done < <(cf_account_migrate_phases) | sort -u' _ "$REPO/tests/scripts/lib/cf-account-migrate-gate.sh")"
tfscan() { # <root-dir>: scanner lines; a crash is one CRASH line (never read as a verdict)
  local o rc=0
  # shellcheck disable=SC2086 # one spec address per word
  o="$(python3 "$TFSCAN" "$1" $SPEC_MEMBERS 2>&1)" || rc=$?
  if (( rc != 0 )); then printf 'CRASH rc=%s: %s\n' "$rc" "${o//$'\n'/ | }"; else printf '%s\n' "$o"; fi
}
if [[ "$(wc -w <<<"$SPEC_MEMBERS")" -ge 40 ]]; then ok "A9: the spec members are read from the gate library ($(wc -w <<<"$SPEC_MEMBERS") addresses)"; else no "A9: spec members not read ($SPEC_MEMBERS)"; fi
TF_REAL="$(tfscan "$INFRA_ROOT")"
for id in A9-plan-time-data A9-spec-no-provisioner; do
  if grep -q "^OK $id " <<<"$TF_REAL"; then ok "$(grep "^OK $id " <<<"$TF_REAL" | cut -d' ' -f2-)"; else no "$id on the real root: $(grep -E " $id |^CRASH" <<<"$TF_REAL")"; fi
done
# tf_mut <label> <expect-RED-id|OK> <file> <sed-expr>: a root of symlinks with one file replaced.
tf_mut() {
  local d o
  d="$WORK/tf-$(printf '%s' "$1" | tr -c 'A-Za-z0-9' '_')"
  mkdir -p "$d"
  for f in "$INFRA_ROOT"/*.tf; do ln -s "$f" "$d/$(basename "$f")"; done
  ln -s "$INFRA_ROOT/modules" "$d/modules"
  rm "$d/$3"; sed -E "$4" "$INFRA_ROOT/$3" > "$d/$3"
  if cmp -s "$INFRA_ROOT/$3" "$d/$3"; then no "MUT A9 $1: did not land"; return; fi
  o="$(tfscan "$d")"
  if [[ "$2" == OK ]]; then
    if grep -q '^OK A9-plan-time-data ' <<<"$o" && grep -q '^OK A9-spec-no-provisioner ' <<<"$o"; then ok "CTL A9 $1: green"; else no "CTL A9 $1: reddened ($o)"; fi
  elif grep -q "^RED $2 " <<<"$o"; then ok "MUT A9 $1: $2 RED"; else no "MUT A9 $1: $2 stayed green or crashed ($o)"; fi
}
tf_mut 'a data "http" POST in the root' A9-plan-time-data dns.tf '$a\
data "http" "x" {\
  url    = "https://api.cloudflare.com/client/v4/zones/x/dns_records"\
  method = "POST"\
}'
tf_mut 'a data "external" in the root' A9-plan-time-data dns.tf '$a\
data "external" "x" {\
  program = ["bash", "-c", "true"]\
}'
tf_mut 'a local-exec provisioner inside a spec member' A9-spec-no-provisioner seo-rulesets.tf 's#^resource "cloudflare_ruleset" "seo_page_redirects" \{$#&\n  provisioner "local-exec" {\n    command = "true"\n  }#'
tf_mut 'a second resource block for a spec member' A9-spec-no-provisioner seo-rulesets.tf '$a\
resource "cloudflare_ruleset" "seo_page_redirects" {\
}'
tf_mut 'a provisioner named only in a comment and a string of a spec member' OK seo-rulesets.tf 's#^resource "cloudflare_ruleset" "seo_page_redirects" \{$#&\n  \# provisioner "local-exec" { command = "x" }\n  description = "no provisioner \\"local-exec\\" {} here"#'

# ── (10) the alert workflow (review fix round 2) ─────────────────────────────────────────────
# workflow_run fires only from the default branch's copy, so these offline rows are the only check
# before a real incident. The static rows read the three files; the behaviour rows run the step's
# own run text with a stub `gh` (first on PATH), which reaches no network.
ALERT="$WFDIR/cf-account-migrate-alert.yml"
MIGRATE="$WFDIR/cf-account-migrate.yml"
RUNBOOK="$REPO/knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md"
ALERT_PY="$WORK/alert.py"
cat > "$ALERT_PY" <<'PY'
"""Prints `OK|RED <id> <msg>` for the alert's three static bindings, and writes its step body."""
import re, sys
import yaml

alert_path, migrate_path, runbook_path, step_out = sys.argv[1:5]
alert = yaml.safe_load(open(alert_path))
migrate = yaml.safe_load(open(migrate_path))
runbook = open(runbook_path).read()
on = alert.get(True, alert.get("on")) or {}
wanted = ((on.get("workflow_run") or {}).get("workflows")) or []
print("%s alert-name workflows=%r migrate name=%r" % ("OK" if wanted == [migrate.get("name")] else "RED", wanted, migrate.get("name")))
steps = alert["jobs"]["alert"]["steps"]
run = steps[0]["run"] if len(steps) == 1 else ""
open(step_out, "w").write(run)
names = re.findall(r'select\(\.name == "([^"]+)"', run)
jobs = migrate.get("jobs") or {}
good = len(names) == 1 and names[0] in jobs and jobs[names[0]].get("environment") == "web-platform-infra-apply"
print("%s alert-job-key filter=%r is%s the migrate workflow's apply job" % ("OK" if good else "RED", names, "" if good else " not"))
titles = [t.replace("\\`", "`") for t in re.findall(r'\\"(.+?)\\"', run)]
missing = [t for t in titles if ("- **%s**" % t) not in runbook]
need = {"A DNS record may hold a wrong value", "No completed re-read"}
good = bool(titles) and not missing and need <= set(titles)
print("%s alert-titles %d quoted Halt bullets, missing=%r" % ("OK" if good else "RED", len(titles), missing))
PY
alert_static() { python3 "$ALERT_PY" "$1" "$2" "$3" "$WORK/alert-step.sh" 2>&1; } # <alert> <migrate> <runbook>
ALERT_STUB="$WORK/alert-stub"; mkdir -p "$ALERT_STUB/bin"
cat > "$ALERT_STUB/bin/gh" <<'STUB'
#!/usr/bin/env bash
d="$ALERT_STUB"
if [[ "$1 $2" == "issue comment" ]]; then printf '%s\n' "$*" >>"$d/comments"; exit 0; fi
[[ "$1" == api && "$2" == repos/*/actions/runs/*/jobs && "$3" == --jq ]] || exit 64
[[ ! -e "$d/api-fail" ]] || { echo 'gh: Bad Gateway (HTTP 502)' >&2; exit 1; }
jq -r "$4" "$d/jobs.json"
STUB
chmod +x "$ALERT_STUB/bin/gh"
# alert_run <step file> <job-name:conclusion ...|api-fail>: prints the number of comments posted.
alert_run() {
  local step="$1" pair; shift
  rm -f "$ALERT_STUB/comments" "$ALERT_STUB/api-fail" "$ALERT_STUB/jobs.json"
  if [[ "${1:-}" == api-fail ]]; then : > "$ALERT_STUB/api-fail"
  else
    for pair in "$@"; do jq -cn --arg n "${pair%%:*}" --arg c "${pair##*:}" '{name: $n, conclusion: $c}'; done \
      | jq -s '{jobs: .}' > "$ALERT_STUB/jobs.json"
  fi
  PATH="$ALERT_STUB/bin:$PATH" ALERT_STUB="$ALERT_STUB" GH_TOKEN=stub GH_REPO=jikig-ai/soleur RUN_ID=1 RUN_URL=https://example.invalid/run/1 \
    bash -e "$step" >/dev/null 2>&1
  if [[ -e "$ALERT_STUB/comments" ]]; then wc -l < "$ALERT_STUB/comments" | tr -d ' '; else echo 0; fi
}
AOUT="$(alert_static "$ALERT" "$MIGRATE" "$RUNBOOK")"
for id in alert-name alert-job-key alert-titles; do
  if grep -q "^OK $id " <<<"$AOUT"; then ok "$(grep "^OK $id " <<<"$AOUT" | cut -d' ' -f2-)"; else no "$id on the real files: $(grep -E " $id |Error" <<<"$AOUT")"; fi
done
STEP="$WORK/alert-step.sh"
if [[ -s "$STEP" ]]; then ok "alert: the step body was extracted"; else no "alert: no step body"; fi
A_J=cf_account_migrate_apply R_J=cf_account_migrate_rehearsal
n="$(alert_run "$STEP" "$A_J:failure" "$R_J:skipped")"
if [[ "$n" == 1 ]]; then ok "alert: a failed apply posts one comment"; else no "alert: a failed apply posted $n"; fi
if grep -qF 'knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md' "$ALERT_STUB/comments" \
  && grep -qF 'Otherwise, if the run printed `applying=true`, run the local Verify block first' "$ALERT_STUB/comments" \
  && grep -qF 'A `REFUSE <addr> differs from the live record` line also goes first to the wrong-value bullet' "$ALERT_STUB/comments" \
  && grep -qF 'differs from the live record</code>' "$MIGRATE" \
  && grep -qF 'https://example.invalid/run/1' "$ALERT_STUB/comments"; then
  ok "alert: the comment carries the run, the runbook path and the otherwise branch"
else no "alert: the comment lacks the run, the runbook path or the otherwise branch"; fi
n="$(alert_run "$STEP" "$A_J:cancelled" "$R_J:skipped")"
if [[ "$n" == 1 ]]; then ok "alert: a cancelled apply posts one comment"; else no "alert: a cancelled apply posted $n"; fi
n="$(alert_run "$STEP" "$R_J:failure" "$A_J:skipped")"
if [[ "$n" == 0 ]]; then ok "alert: a failed rehearsal posts nothing"; else no "alert: a failed rehearsal posted $n"; fi
n="$(alert_run "$STEP" api-fail)"
if [[ "$n" == 1 ]]; then ok "alert: a jobs API failure fails toward a comment"; else no "alert: a jobs API failure posted $n"; fi
# alert_mut <label> <expect-RED id> <which: alert|migrate|runbook> <sed-expr>: one input mutated.
alert_mut() {
  local d="$WORK/alert-mut" a="$ALERT" m="$MIGRATE" r="$RUNBOOK" src o
  mkdir -p "$d"
  case "$3" in alert) src="$ALERT"; a="$d/f" ;; migrate) src="$MIGRATE"; m="$d/f" ;; runbook) src="$RUNBOOK"; r="$d/f" ;; esac
  sed -E "$4" "$src" > "$d/f"
  if cmp -s "$src" "$d/f"; then no "MUT alert $1: did not land"; return; fi
  o="$(alert_static "$a" "$m" "$r")"
  if grep -q "^RED $2 " <<<"$o"; then ok "MUT alert $1: $2 RED"; else no "MUT alert $1: $2 stayed green ($o)"; fi
  python3 "$ALERT_PY" "$ALERT" "$MIGRATE" "$RUNBOOK" "$STEP" >/dev/null 2>&1
}
alert_mut 'the apply job is renamed in the migrate workflow' alert-job-key migrate 's/^  cf_account_migrate_apply:/  cf_account_migrate_write:/'
alert_mut 'the filter names the rehearsal job' alert-job-key alert 's/select\(\.name == "cf_account_migrate_apply"/select(.name == "cf_account_migrate_rehearsal"/'
alert_mut 'the migrate workflow is renamed' alert-name migrate 's/^name: CF account migrate \(#12931\)$/name: CF account migrate/'
alert_mut 'the workflows entry drifts' alert-name alert 's/workflows: \["CF account migrate \(#12931\)"\]/workflows: ["CF migrate"]/'
alert_mut 'a Halt bullet title is renamed in the runbook' alert-titles runbook 's/^- \*\*No completed re-read\*\*/- **No finished re-read**/'
# alert_step_mut <label> <sed-expr> <expected comments> <job pairs...|api-fail>: a mutated step body.
alert_step_mut() {
  local label="$1" expr="$2" want="$3" f="$WORK/alert-step-mut.sh" got; shift 3
  sed -E "$expr" "$STEP" > "$f"
  if cmp -s "$STEP" "$f"; then no "MUT alert step $label: did not land"; return; fi
  got="$(alert_run "$f" "$@")"
  if [[ "$got" == "$want" ]]; then no "MUT alert step $label: the outcome row would stay green (posted $got)"; else ok "MUT alert step $label: the outcome row goes RED (posted $got)"; fi
}
alert_step_mut 'skipped jobs count as run' 's/ and \.conclusion != "skipped"//' 0 "$R_J:failure" "$A_J:skipped"
alert_step_mut 'a jobs API failure reads as zero' 's/\|\| n=1$/|| n=0/' 1 api-fail
alert_step_mut 'the zero-count exit is inverted' 's/\[ "\$n" != 0 \]/[ "$n" = 0 ]/' 1 "$A_J:failure" "$R_J:skipped"
sed -E 's/ Otherwise, if the run printed.*"$/"/' "$STEP" > "$WORK/alert-step-mut.sh"
if cmp -s "$STEP" "$WORK/alert-step-mut.sh"; then no "MUT alert step the otherwise branch is dropped: did not land"
else
  alert_run "$WORK/alert-step-mut.sh" "$A_J:failure" "$R_J:skipped" >/dev/null
  if grep -qF 'Otherwise, if the run printed' "$ALERT_STUB/comments"; then no "MUT alert step the otherwise branch is dropped: still in the comment"
  else ok "MUT alert step the otherwise branch is dropped: the comment row goes RED"; fi
fi

# ── verdict ────────────────────────────────────────────────────────────────────────────────
printf '\ntest-cf-account-migration-scope.sh: %s passed, %s failed (%s cases)\n' "$PASS" "$FAIL" "$CASES"
if (( PASS + FAIL != CASES )); then
  printf 'CONSERVATION FAILED: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
# 177 rows ran when measured (2026-12-01).
MIN_ASSERTIONS=177
TOTAL=$((PASS + FAIL))
if [[ "$TOTAL" -lt "$MIN_ASSERTIONS" ]]; then
  printf 'ANTI-VACUITY FLOOR: only %s assertions ran, floor is %s\n' "$TOTAL" "$MIN_ASSERTIONS" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
exit 0
