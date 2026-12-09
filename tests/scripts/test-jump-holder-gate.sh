#!/usr/bin/env bash
# Guards 4 and 5 of #12867 J-a: tests/scripts/lib/jump-holder-gate.sh (DR-1's verdict, C2) and the DR-1 call
# bastion_replace_jump_refusal in tests/scripts/lib/bastion-host-replace-gate.sh, plus the two repo sweeps over
# every .github/workflows/*.yml.
#
# PROPERTY (Guard 4). A bastion-host-replace run with a server-id pin passes DR-1 only while the committed jump
#   holder is not `bastion`, the live ssh. ingress is not ssh://10.0.1.70:22, and the live read succeeded. Pin `none`
#   (recovery) is exempt and reads nothing. Every workflow that replaces a bastion address calls DR-1 before its apply.
# PROPERTY (Guard 5). No `terraform apply` of apps/web-platform/infra applies a plan that deletes or creates any
#   instance of tls_private_key.ci_ssh unless the verdict is `clear`; a plan that leaves the key alone passes WITHOUT a
#   live read. Every apply of that root is preceded, in its job, by a blocking ci_key_rotation_gate call on the JSON of
#   the very plan file it applies.
#
# HARNESS. tunnel_config_read is replaced by a stub that copies a synthesized config and counts its calls in a file
# (the verdict runs in command substitutions, so a shell counter would not persist). curl, doppler and terraform are
# PATH stubs that log and fail, so nothing here reaches a network; the credential-loader rows give doppler and
# terraform a synthetic answer. The live-read rows set CF_API_TOKEN/TUNNEL_* to synthetic shapes so the loader is
# skipped. Without the read stub the must-PASS row is live-unreadable (row H-stub). Fixtures are synthesized
# (cq-test-fixtures-synthesized-only).
#
# MUTATION ROWS are committed rows that drive the mutated input and assert red (the Guard 4/5 matrices, labelled
# G4-n / G5-n). LIB MUTANTS edit a scratch copy of the gate exactly once and must turn a named row red. H1 replays every
# RED row against neutered gates and requires every one to flip. The floors are printf + exit 1, never fail().
#
# The sweeps are a parser of the workflow YAML (python3 -I, PyYAML's safe loader, the C one when built) plus a bash-aware line scanner over each
# run: body (line continuations joined, comments and heredoc bodies dropped, cd/-chdir/working-directory/env
# resolved). It reads what the runner would run in the literal spellings it knows; it proves no absence.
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
mode, wfdir = sys.argv[1], sys.argv[2]
MARK = re.compile(r"""-replace=['"]?(hcloud_server\.bastion|tls_private_key\.bastion_host_ssh)\b"""
                  r"""|(^|[\s;&|(])(source|\.)\s+\S*bastion-host-replace-gate\.sh""", re.M)
HEREDOC = re.compile(r"""(?<!<)<<-?(?!<)\s*(['"]?)([A-Za-z_][A-Za-z0-9_]*)\1""")
CMDPOS = r"""(?:^|[;&|(!{]|\$\(|\bthen\b|\bdo\b|\belse\b|\bif\b|\btime\b|\s--)\s*!?\s*"""
# terraform itself, or scripts/lib/doppler-read.sh's tf/tfapply modes (they cd to apps/web-platform/infra first).
# An env-assignment prefix (`TF_LOG=x terraform ...`) and a `timeout [-k N] [-s SIG] N` wrapper are read through, and
# `tofu` is terraform (review 2026-12-08, #16). Any other spelling of an apply is APPLYISH below: a violation, not a skip.
WRAP = r"""(?:[A-Za-z_][A-Za-z0-9_]*=(?:"[^"]*"|'[^']*'|[^\s;|&)]*)\s+)*(?:timeout(?:\s+-[ks]\s*[^\s;|&)]+|\s+--[^\s;|&)]+)*\s+[0-9.]+[smhd]?\s+)?"""
TF = re.compile(CMDPOS + WRAP + r"""(?P<kw>(?:terraform|tofu)(?P<chdir>(?:\s+-chdir=(?:"[^"]*"|'[^']*'|[^\s;|&)]+))?)"""
                r"""|(?:bash\s+)?["']?[^\s"']*doppler-read\.sh["']?\s+(?:tf|tfapply))\s+(?P<sub>apply|plan|show)\b""")
CALL = r"""(?:^|[;&|{(]|\bthen\b|\bdo\b|\belse\b)\s*(if\s+!\s*|!\s*)?(?P<kw>%s)\s+("[^"]*"|'[^']*'|[^\s;|&)]+)"""
# A gate call is blocking only in one of two whole-line shapes, which are the only two the tree uses (fix round 2 of
# 2026-12-08: a third round of sibling `!`/`||`/brace spellings showed a list of non-blocking shapes never closes):
#   A  `<gate> <one word> || exit 1`
#   B  `if ! <gate> <one word>; then`, then only `echo ...` lines, then `exit 1`, then `fi`
#   C  `if ! <gate> <one word>; then exit 1; fi` on one line
# Every other spelling of a call is read as NOT blocking, so the apply it precedes is a violation (fail closed).
BLOCK_A = r"""(?:%s)\s+(?:"[^"]*"|'[^']*'|[^\s;|&)"']+)\s*\|\|\s*exit\s+1"""
BLOCK_B = r"""if\s+!\s*(?:%s)\s+(?:"[^"]*"|'[^']*'|[^\s;|&)"']+)\s*;\s*then"""
BLOCK_C = BLOCK_B + r"""\s+exit\s+1\s*;\s*fi"""
# The sweep's contract (fix round 2026-12-08, ruling the class of #16): every apply the shell runs from a run: block is
# either read as a site by TF above or is a violation. An apply is a command word (terraform or tofu at any path, or any
# shell variable: `$TF`, `"${TERRAFORM}"`), then only -options, then `apply`, which is terraform's own grammar. It counts
# in code, in quoted text handed to an evaluator (eval, a shell's -c, ssh, sudo, env, xargs, timeout, doppler run), and in
# a heredoc fed to one (HDAPPLY). Quoted text handed to anything else (echo, an alert function, an assignment) is a
# message. Outside the contract, and owned by review: an apply composed at runtime from parts (`CMD="terraform apply";
# $CMD`), or run from a script file the workflow writes.
# Residuals, stated (verification pass 2026-12-09; a later shape inside one is recorded as "covered by R<n>"):
#   R1. The blocking shapes say how a gate line is written, not whether it is reached. A gate inside an `if` branch, a
#       function never called, a pipeline without pipefail (`{ gate || exit 1; } | tee log`), a subshell whose status is
#       discarded (`( gate || exit 1 ) || true`), after an `exit 0`, or a shape-B body whose "echo line" itself exits 0
#       reads as blocking. Review owns reachability.
#   R2. Quoted text handed to another language's interpreter (`python3 -c 'os.system(...)'`, `node -e`, `perl -e`) is
#       read as a message, not code: the evaluator list is the shell's own.
# (An absolute path such as /usr/local/bin/terraform needs no prefix group: the lookbehind already admits a "/" before the name.)
APPLYISH = re.compile(r"""(?P<kw>(?<![\w-])(?:terraform|tofu)\b|\$\{?[A-Za-z_][A-Za-z0-9_]*\}?"?)(?:\s+-[^\s;|&]*)*\s+(?P<a>apply)\b""")
EVALWORD = r"""(?:[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*(?:eval|(?:\S*/)?(?:ba|z|da|k)?sh|ssh|sudo|su|env|xargs|nohup|timeout|doppler|setsid|script|parallel|watch)\b"""
EVALCMD = re.compile(r"""^\s*""" + EVALWORD)
# Fix round 3 (test-design F1): an evaluator word ANYWHERE unquoted in the command, not only at its start, so a compound
# prefix (`if`, `{`, `!`, `exec`, `time`, `command`, `then`) cannot hide `bash -c '<apply>'` or `eval '<apply>'`.
EVALANY = re.compile(r"""(?:^|(?<=[\s{!(`]))(?P<ev>""" + EVALWORD + r""")""")
# A heredoc opener feeds an evaluator when one is the command (after if/!/then/do) or sits after a pipe.
HDEVAL = re.compile(r"""(?:^|[;&(]|\bif\b|\bthen\b|\bdo\b|!|\|)\s*""" + EVALWORD)
# A write to the saved plan between its gate and its apply swaps the plan the gate graded (fix round 2026-12-08).
WRITECMD = re.compile(r"""(?:^|[;&|(!{]|\$\(|\bthen\b|\bdo\b|\belse\b)\s*(?P<kw>cp|mv|ln|install|rsync|tee|dd)\s""")
REDIR = re.compile(r"""(?<![<>&0-9])[0-9]?>>?\s*(?P<t>"[^"]*"|'[^']*'|[^\s"'<>|;&)]+)""")
GATE = re.compile(CALL % "ci_key_rotation_gate")
DR1 = re.compile(CALL % "bastion_replace_jump_refusal")
CD = re.compile(r"""(?:^|[;&(]|\bthen\b|\bdo\b)\s*(?P<kw>cd|pushd)\s+("[^"]*"|'[^']*'|[^\s;|&)]+)""")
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
        elif c == "#" and (i == 0 or line[i - 1] in " \t;"):
            return line[:i]
        i += 1
    return line

HDBODY = []  # (heredoc opener line, body line) of the run block being read; see HDAPPLY in events_of
def logical_lines(body):
    out, buf, hd = [], "", None
    del HDBODY[:]
    for raw in body.split("\n"):
        if hd is not None:
            if raw.strip() == hd: hd = None
            else: HDBODY.append((opener, raw))
            continue
        line = (buf + " " + raw.lstrip()) if buf else raw
        if line.rstrip().endswith("\\") and not line.rstrip().endswith("\\\\"):
            buf = line.rstrip()[:-1]; continue
        buf = ""
        line = strip_comment(line)
        if not line.strip(): continue
        m = HEREDOC.search(line)
        if m: hd = m.group(2); opener = line
        out.append(line)
    if buf: out.append(buf)
    return out

def eval_before(line, pos, code):
    """True when an unquoted evaluator word sits in the same command as pos, before it."""
    # `if`/`then`/`do` and `{`/`!` open a command without ; & | , so start at the last ; & | (not at `(`).
    j = pos
    while j > 0 and not (code[j - 1] and line[j - 1] in ";&|"):
        j -= 1
    return any(code[m.start("ev")] for m in EVALANY.finditer(line, j, pos))

def command_text(line, pos, code):
    """The text of the command a position belongs to: back to the last code-position ; & | ( or the line start."""
    i = pos
    while i > 0 and not (code[i - 1] and line[i - 1] in ";&|("):
        i -= 1
    return line[i:pos]

def code_mask(line):
    """True at each offset that the shell reads as code: not inside a quoted string, except inside $( ) there."""
    mask = [False] * len(line); st = ["c"]; i = 0
    while i < len(line):
        c, top = line[i], st[-1]
        mask[i] = top in ("c", "s")
        if c == "\\" and top != "q":
            i += 2; continue
        if top == "q":
            if c == "'": st.pop()
        elif top == "d":
            if c == '"': st.pop()
            elif line.startswith("$(", i): st.append("s"); i += 1
        else:
            if c == "'": st.append("q")
            elif c == '"': st.append("d")
            elif line.startswith("$(", i): st.append("s"); i += 1
            elif c == "(" and top == "s": st.append("s")
            elif c == ")" and top == "s": st.pop()
        i += 1
    return mask

def segment(rest):
    """The argument text of one command: up to the first unquoted | ; & ) and its stdout redirect target."""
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
    seg = rest[:i]
    out = None
    for m in re.finditer(r"""(\d*)(>>?)\s*(&\d+|"[^"]*"|'[^']*'|[^\s"'<>|;&)]+)""", seg):
        if m.group(1) in ("", "1") and not m.group(3).startswith("&"):
            out = m.group(3)
    seg = re.sub(r"""\d*>>?\s*(&\d+|"[^"]*"|'[^']*'|[^\s"'<>|;&)]+)""", " ", seg)
    return seg, out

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

def blocking_at(lines, k, kw):
    """True only when lines[k] is gate shape A, or shape B with its body read to `fi` (see BLOCK_A/BLOCK_B)."""
    t = lines[k].strip()
    if re.fullmatch(BLOCK_A % kw, t) or re.fullmatch(BLOCK_C % kw, t): return True
    if not re.fullmatch(BLOCK_B % kw, t): return False
    j = k + 1
    while j < len(lines) and re.match(r"echo(\s|$)", lines[j].strip()): j += 1
    return j + 1 < len(lines) and lines[j].strip() == "exit 1" and lines[j + 1].strip() == "fi"

def events_of(run, wd, env, coe=False):
    ev = []
    lines = logical_lines(subst(run, env))
    for k, line in enumerate(lines):
        found = []
        code = code_mask(line)
        for m in CD.finditer(line):
            if code[m.start("kw")]: found.append((m.start(), "cd", unq(m.group(2))))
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
            seg, out = segment(line[m.end():])
            ws = words(seg)
            found.append((m.start(), m.group("sub"), (eff, ws, out)))
        for m in APPLYISH.finditer(line):
            if m.start("a") in tf_applies: continue
            ct = command_text(line, m.start("kw"), code)
            # A command word quoted on its own (`"$TF" apply`, after if/!/{/VAR=x too) is code, wherever it sits.
            ks = m.start("kw")
            qword = ks > 0 and line[ks - 1] in "\"'" and m.group("kw").endswith(line[ks - 1])
            if not code[ks] and not qword and not EVALCMD.match(ct) and not eval_before(line, ks, code): continue
            found.append((m.start(), "unread", m.group(0)[:80]))
        for m in WRITECMD.finditer(line):
            if not code[m.start("kw")]: continue
            seg, out = segment(line[m.end():])
            ws = words(seg) or []
            dst = [w[3:] for w in ws if w.startswith("of=")] if m.group("kw") == "dd" else positional(ws) if m.group("kw") == "tee" else positional(ws)[-1:]
            for d in dst + ([out] if out else []):
                found.append((m.start(), "write", unq(d)))
        for m in REDIR.finditer(line):
            if code[m.start()] and not m.group("t").startswith("&"):
                found.append((m.start(), "write", unq(m.group("t"))))
        for kind, rx, kw in (("gate", GATE, "ci_key_rotation_gate"), ("dr1", DR1, "bastion_replace_jump_refusal")):
            for m in rx.finditer(line):
                if code[m.start("kw")]:
                    found.append((m.start(), kind, (unq(m.group(3)), blocking_at(lines, k, kw))))
        n0 = len(ev)
        for _, kind, data in sorted(found, key=lambda t: t[0]):
            if kind == "cd":
                wd = norm(data, wd)
                continue
            if kind in ("apply", "plan", "show"):
                (how, arg), ws, out = data
                eff = norm(arg, wd) if how == "chdir" else wd if how == "wd" else ROOT_DIR
                if kind == "apply":
                    if "${{" in eff or eff.startswith("$"):
                        ev.append({"k": "unresolved", "wd": eff}); continue
                    plan = None if ws is None else (positional(ws)[0] if positional(ws) else None)
                    ev.append({"k": "apply", "wd": eff, "plan": norm(plan, eff) if plan else None, "parsed": ws is not None})
                elif kind == "plan" and ws:
                    o = None
                    for j, w in enumerate(ws):
                        if w.startswith("-out="): o = w[5:]
                        elif w == "-out" and j + 1 < len(ws): o = ws[j + 1]
                    if o: ev.append({"k": "planout", "wd": eff, "plan": norm(o, eff)})
                elif kind == "show" and ws and "-json" in ws and out:
                    pos = positional(ws)
                    if pos: ev.append({"k": "show", "wd": eff, "plan": norm(pos[0], eff), "json": norm(out, wd)})
            elif kind == "unread":
                ev.append({"k": "unread", "text": data})
            elif kind == "write":
                ev.append({"k": "write", "plan": norm(data, wd)})
            else:
                arg, blocking = data
                # A gate in a continue-on-error step cannot stop the job (review 2026-12-08, #19).
                ev.append({"k": kind, "wd": wd, "arg": norm(arg, wd) if kind == "gate" else arg, "blocking": blocking and not coe})
        for x in ev[n0:]: x["ln"] = k
        # The show's own `> json` is the FIRST write to its json after it on this line (verifier 2026-12-09, #1: keying the
        # exemption on (step, line) spared every later write on the show's line, and unnamed steps shared one name).
        for a in range(n0, len(ev)):
            if ev[a]["k"] == "show":
                own = next((b for b in range(a + 1, len(ev)) if ev[b]["k"] == "write" and ev[b]["plan"] == ev[a]["json"]), None)
                if own is not None: ev[own]["own"] = True
    # HDAPPLY: an apply in the body of a heredoc fed to an evaluator (bash <<EOF, ssh host <<EOF, ... | bash) is unread.
    for opener, raw in list(HDBODY):
        if not HDEVAL.search(opener): continue
        for m in APPLYISH.finditer(raw):
            ev.append({"k": "unread", "text": "heredoc: " + m.group(0)[:70]})
    return ev

def skippable_from(g, e):
    """A gate step whose own if: the apply's step does not share can be skipped while the apply runs. The one exemption
    is an apply that requires the gate step's success: its if: has no `||` and holds `steps.<gate-id>.outputs.<x> ==
    '<non-empty literal>'` or `steps.<gate-id>.(outcome|conclusion) == 'success'`. A skipped step has empty outputs and
    outcome `skipped`, so neither is true for it (fix round 2: any read of steps.<id>. was exempt)."""
    if g["cond"] in ("", e["cond"]): return False
    sid = re.escape(g["sid"])
    # No `||` and no negation (`!` other than `!=`): a dependency read inside `!( ... )` is true exactly when the gate did
    # not run (verifier 2026-12-09, #2).
    dep = g["sid"] and "||" not in e["cond"] and not re.search(r"!(?!=)", e["cond"]) and re.search(
        r"""\bsteps\.%s\.(?:outputs\.[A-Za-z0-9_-]+\s*==\s*'[^']+'|(?:outcome|conclusion)\s*==\s*'success')""" % sid, e["cond"])
    return not dep

def load(path):
    with open(path) as f:
        text = f.read()
    try:
        return text, yaml.load(text, Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))  # same safe schema; the C loader is ~10x faster
    except yaml.YAMLError as e:
        return text, e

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
    wdef = ((doc.get("defaults") or {}).get("run") or {}).get("working-directory")
    is_marked = bool(MARK.search(text))
    if is_marked: marked.append(base)
    for jname, job in (doc.get("jobs") or {}).items():
        if not isinstance(job, dict) or not isinstance(job.get("steps"), list): continue
        jenv = dict(wenv); jenv.update({k: str(v) for k, v in (job.get("env") or {}).items()})
        jdef = ((job.get("defaults") or {}).get("run") or {}).get("working-directory") or wdef
        ev = []
        for st in job["steps"]:
            if isinstance(st, dict) and isinstance(st.get("uses"), str) and not st["uses"].startswith("./"):
                # A marketplace action between the gate and the apply can rewrite any file (download-artifact, cache):
                # it restarts the plan, as a write does (fix round 2 of 2026-12-08). Repo-local ./ actions are read
                # by review, not by this sweep.
                ev.append({"k": "uses", "step": st.get("name") or st["uses"], "plan": None, "cond": str(st.get("if", "")).strip(), "sid": ""})
                continue
            if not isinstance(st, dict) or not isinstance(st.get("run"), str): continue
            senv = dict(jenv); senv.update({k: str(v) for k, v in (st.get("env") or {}).items()})
            wd = st.get("working-directory") or jdef or "."
            wd = norm(subst(str(wd), senv), ".")
            coe = str(st.get("continue-on-error", "false")).strip().lower() not in ("false", "")
            cond = str(st.get("if", ""))
            for e in events_of(st["run"], wd, senv, coe):
                e["step"] = st.get("name") or st.get("id") or "<unnamed>"
                e["runs_after_failure"] = bool(re.search(r"\b(always|failure)\(\)|!\s*cancelled\(\)", cond))
                e["cond"] = cond.strip()
                e["sid"] = str(st.get("id") or "")
                ev.append(e)
        for i, e in enumerate(ev):
            where = "%s job=%s step=%r" % (base, jname, e.get("step"))
            if e["k"] == "unread":
                viol.append("C2 %s: an apply the sweep cannot read (%s); spell it terraform [-chdir=<dir>] apply <plan>" % (where, e["text"]))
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
                    viol.append("DR1 %s: the apply's step runs after a failure (always()/failure()/!cancelled()), so a refusing DR-1 does not stop it" % where)
            if not e["parsed"]:
                if mode == "c2": viol.append("C2 %s: the apply's arguments did not parse" % where)
                continue
            if e["wd"] != ROOT_DIR: continue
            sites += 1
            if mode == "list":
                saved = "plan-saved" if e["plan"] else "NO-SAVED-PLAN"
                gated = "-"
            if not e["plan"]:
                if mode == "c2": viol.append("C2 %s: applies %s without a saved plan (convert to plan -out, show -json, gate, apply <plan>)" % (where, ROOT_DIR))
                if mode == "list": print("SITE %s job=%s step=%r plan=- %s" % (base, jname, e["step"], "NO-SAVED-PLAN"))
                continue
            # A new plan -out, any write to the plan file (cp, mv, ln, tee, a redirect), or a marketplace action starts the
            # plan over.
            start = max([j for j in range(i) if (ev[j]["k"] in ("planout", "write") and ev[j]["plan"] == e["plan"]) or ev[j]["k"] == "uses"], default=-1)
            ok = False; other = False; unblocked = False; skippable = False
            for s in range(start + 1, i):
                if ev[s]["k"] != "show" or ev[s]["plan"] != e["plan"]: continue
                for g in range(s + 1, i):
                    if ev[g]["k"] != "gate": continue
                    # A write to the graded JSON between its show and its gate grades a file the apply never reads.
                    # (The show's own `> json` redirect is marked "own" where the line is parsed, so it is not counted.)
                    if any(ev[w]["k"] == "write" and ev[w]["plan"] == ev[s]["json"] and not ev[w].get("own")
                           for w in range(s + 1, g)): continue
                    if ev[g]["arg"] == ev[s]["json"]:
                        if skippable_from(ev[g], e): skippable = True
                        elif ev[g]["blocking"]: ok = True
                        else: unblocked = True
            if not ok:
                other = any(ev[g]["k"] == "gate" for g in range(start + 1, i))
            if mode == "list":
                print("SITE %s job=%s step=%r plan=%s %s" % (base, jname, e["step"], e["plan"], "gated" if ok else "UNGATED"))
            if mode == "c2" and ok and e["runs_after_failure"]:
                viol.append("C2 %s: applies %s in a step whose if: runs after a failure (always()/failure()/!cancelled()), so a refusing gate does not stop it" % (where, e["plan"]))
            if mode == "c2" and not ok:
                why = ("its ci_key_rotation_gate step has an if: the apply's step does not share, so the gate can be skipped" if skippable
                       else "its ci_key_rotation_gate call is not blocking (use `|| exit 1` or `if !`)" if unblocked
                       else "a ci_key_rotation_gate runs on a different plan JSON than the one this apply applies" if other
                       else "no ci_key_rotation_gate on the show -json of the plan it applies precedes it in this job")
                viol.append("C2 %s: applies %s: %s" % (where, e["plan"], why))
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
export PATH="$WORK/bin:$PATH"
export CF_API_TOKEN=SYNTH-ENV-TOKEN TUNNEL_ACCOUNT_ID=fedcba9876543210fedcba9876543210 TUNNEL_ID=aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee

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
P_MISSING="$WORK/plan-missing.json"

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
if [[ "$err" == "jump_holder_verdict: committed-unreadable cause=holder_line_refused("*")" && "$err" != *"no_reason"* && "$err" != *"_)" ]]; then pass "V-cause-reader (fix round 2): committed-unreadable carries the reader's own reason"; else fail "V-cause-reader: want the reader's reason in the cause (got '$err')"; fi
# The wire: THIS repository's committed holder and the REAL generator's address for it (no address literal here).
cases=$((cases + 1))
real_holder="$(source "$ROOT/scripts/lib/jump-holder.sh"; jump_holder_committed "$ROOT" 2>/dev/null)"
real_ip="$(bash "$ROOT/.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh" --print-web-targets | awk -v h="$real_holder" '$1 == h { print $2 }')"
CFG_REAL="$(mkcfg real "ssh://${real_ip}:22")"
: > "$READS"
out="$(STUB_CFG="$CFG_REAL" STUB_READ_RC=0 jump_holder_verdict "$ROOT" 2>/dev/null)"
if [[ -n "$real_ip" && "$out" == clear && "$(nreads)" == 1 ]]; then pass "V-real: this repo's holder (${real_holder}) at the real generator's address (${real_ip}) is clear"; else fail "V-real: want clear for ${real_holder} at '${real_ip}' (got '$out')"; fi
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
if [[ "$rc" -eq 0 && "$out" == *PASS* ]]; then pass "R-root: with no repo-root argument the refusal reads THIS repo's committed holder (from the library's own location, not the cwd)"; else fail "R-root: the default repo root is the library's repo (rc=$rc)" "$out"; fi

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
grow "C-unread: an unreadable plan refuses with no read" ci_key_rotation_gate RED "plan" 0 "$P_GARBAGE" "$REPO_W1"
grow "C-missing: a missing plan refuses with no read" ci_key_rotation_gate RED "plan" 0 "$P_MISSING" "$REPO_W1"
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
if [[ "${JUMP_GATE_CI_KEY_ADDR:-}" == tls_private_key.ci_ssh ]] && grep -qE '^resource "tls_private_key" "ci_ssh" \{$' "$ROOT/apps/web-platform/infra/ci-ssh-key.tf"; then
  pass "A3: the C2 key address equals ci-ssh-key.tf's resource \"tls_private_key\" \"ci_ssh\""
else
  fail "A3: JUMP_GATE_CI_KEY_ADDR must be tls_private_key.ci_ssh, declared in ci-ssh-key.tf"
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

echo "Runbook: ci-ssh-key.tf's rotation recipe gates the saved plan it applies, and the gate half runs"
TFC="$ROOT/apps/web-platform/infra/ci-ssh-key.tf"
GATE_LINE="bash -c 'source tests/scripts/lib/jump-holder-gate.sh && ci_key_rotation_gate \"\$1\"' _ \"\$d/plan.json\""
RB_PLAN='bash "$R" tfapply plan -replace=tls_private_key.ci_ssh -target=tls_private_key.ci_ssh -target=doppler_secret.deploy_ssh_private_key -target=terraform_data.root_authorized_keys -out="$d/tfplan"'
RB_SHOW='bash "$R" tfapply show -json "$d/tfplan" > "$d/plan.json"'
RB_SCOPE='jq -e '"'"'[.resource_changes[] | select(.change.actions != ["no-op"]) | .address] - ["tls_private_key.ci_ssh", "doppler_secret.deploy_ssh_private_key", "terraform_data.root_authorized_keys"] == []'"'"' "$d/plan.json"'
RB_APPLY='bash "$R" tfapply apply "$d/tfplan"'
# rb_line <fixed>: the line number of the ONE comment line of ci-ssh-key.tf carrying <fixed>, or empty (absent or repeated).
rb_line() { local n; n="$(grep -nF -- "$1" "$TFC" | grep -E '^[0-9]+:#' | cut -d: -f1)"; [[ "$n" =~ ^[0-9]+$ ]] && echo "$n"; }
cases=$((cases + 1))
l1="$(rb_line "$RB_PLAN")"; l2="$(rb_line "$RB_SHOW")"; l3="$(rb_line "$RB_SCOPE")"; l4="$(rb_line "$GATE_LINE")"; l5="$(rb_line "$RB_APPLY")"
# One && chain (verification pass 2026-12-09, #4): five consecutive lines, each of the first four ending `&& \`, so a
# refusing scope check or gate stops a pasted block before the apply.
rb_chained() { local l; for l in "$l1" "$l2" "$l3" "$l4"; do sed -n "${l}p" "$TFC" | grep -qE '&& \\$' || return 1; done; }
if [[ -n "$l1" && -n "$l2" && -n "$l3" && -n "$l4" && -n "$l5" ]] && (( l2 == l1 + 1 && l3 == l2 + 1 && l4 == l3 + 1 && l5 == l4 + 1 )) && rb_chained \
   && ! grep -qE '[[:space:]]apply[^"]*-replace=tls_private_key\.ci_ssh' "$TFC" \
   && ! grep -qE '> plan\.json|show -json tfplan' "$TFC" \
   && ! grep -qE '^#[[:space:]]+terraform -chdir' "$TFC"; then
  pass "RB1: ci-ssh-key.tf's rotation recipe runs as one && chain, in order and once each, a -target-scoped tfapply plan, show -json, the scope check, the gate and an apply of that saved file (no unsaved apply -replace, no bare terraform, no plan.json in the repo)"
else
  fail "RB1: ci-ssh-key.tf's rotation recipe must be tfapply plan -target -> show -json -> scope jq -> ci_key_rotation_gate -> tfapply apply the same file, each once and in that order (lines: $l1 $l2 $l3 $l4 $l5)"
fi
cases=$((cases + 1))
RBK="$ROOT/knowledge-base/engineering/operations/runbooks/bastion-host.md"
if ! grep -qE 'plan -replace=tls_private_key\.ci_ssh|tfapply apply' "$RBK" && grep -qF "\`ci-ssh-key.tf\`'s \"Rotation\" comment" "$RBK"; then
  pass "RB2: the runbook holds no second copy of the rotation recipe and points at ci-ssh-key.tf's Rotation comment"
else
  fail "RB2: runbooks/bastion-host.md must point at ci-ssh-key.tf's Rotation comment and hold no copy of the recipe"
fi
cases=$((cases + 1))
d="$WORK/rb"; mkdir -p "$d"; cp "$P_NOOP" "$d/plan.json"
: > "$READS"
out="$(cd "$ROOT" && d="$d" bash -c "$(printf '%s' "$GATE_LINE")" 2>&1)"; rc=$?
if [[ "$rc" -eq 0 && "$out" == *"PASS"*"no live read"* ]]; then
  pass "RB2: the recipe's gate line runs from the repo root and passes an untouched plan without a read"
else
  fail "RB2: the recipe's gate line must run from the repo root (rc=$rc)" "$out"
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
lmrow "LM3 the instance match narrowed to the bare address" '($x == $k or ($x | startswith($k + "["))); is(.address; $k)' '($x == $k); is(.address; $k)' \
  grow "G5-3 under LM3" ci_key_rotation_gate RED "bastion-live" 1 "$P_INST" "$REPO_W1"
lmrow "LM10 (#21) the bastion-delete count dropped (a replace of the bastion is never read)" '| select(.change.actions | any(. == \"delete\" or . == \"forget\"))] | length' '| select(false)] | length' \
  grow "C-brepl under LM10" ci_key_rotation_gate RED "deletes hcloud_server.bastion" 0 "$P_BREPL" "$REPO_B"
lmrow "LM11 (fix round) the bastion match narrowed to the server" "JUMP_GATE_BASTION_RE='^hcloud_[a-z0-9_]+[.]bastion([[]|\$)'" "JUMP_GATE_BASTION_RE='^hcloud_server[.]bastion([[]|\$)'" \
  grow "C-bnet under LM11" ci_key_rotation_gate RED "deletes hcloud_server_network.bastion" 0 "$P_BNET" "$REPO_B"
lmrow "LM12 (fix round) a present null resource_changes read as absent again" 'then (.resource_changes | type == "array")' 'then ((.resource_changes // []) | type == "array")' \
  grow "C-rcnull under LM12" ci_key_rotation_gate RED "unreadable-plan" 0 "$P_RCNULL" "$REPO_W1"
lmrow "LM4 the committed-bastion short-circuit dropped" '[[ "$committed" == bastion ]]' '[[ "$committed" == nobody ]]' \
  vrow "G4-3 under LM4" "$REPO_B" "$CFG_W1" 0 bastion-committed 0
lmrow "LM5 every ssh. service compared, not only the first: first-only" 'for s in "${arr[@]}"; do' 'for s in "${arr[0]}"; do' \
  vrow "G4-1b under LM5" "$REPO_W1" "$CFG_W1B" 0 bastion-live 1
lmrow "LM6 an empty ssh. route read as clear" '_jhg_say live-unreadable no_ssh_route; return 0; fi' 'echo clear; return 0; fi' \
  vrow "G4-2d under LM6" "$REPO_W1" "$CFG_NOSSH" 0 live-unreadable 1
lmrow "LM7 create dropped from the touched actions" 'any(. == \"delete\" or . == \"create\" or . == \"forget\"))' 'any(. == \"delete\" or . == \"forget\"))' \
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
# A synthetic job: the canonical C2 shape of this root, optionally edited by the caller's sed/python.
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
          terraform show -json tfplan > "$RUNNER_TEMP/plan.json"
          source "${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh"
          ci_key_rotation_gate "$RUNNER_TEMP/plan.json" || exit 1
      - name: Apply
        working-directory: ${{ env.INFRA_DIR }}
        run: |
          echo "::error::terraform apply (synthetic) is spelled in a message, not run"
          doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \
            terraform apply -no-color -input=false -auto-approve tfplan 2>&1 | tf_redact_random_ids
YML
}
fx() { # <python edit of s, or ""> -> a workflows dir holding the canonical job, edited exactly once
  local d; d="$(fxdir)"
  assert_fixture_dir "$d"
  canon_job > "$d/synth.yml"
  if [[ -n "$1" ]]; then
    python3 -I - "$d/synth.yml" "$1" <<'PY' || harness "fixture edit did not land: $1"
import sys
p, code = sys.argv[1], sys.argv[2]
s = open(p).read(); before = s; n = 0
exec(code)
if n != 1 or s == before: sys.exit(1)
open(p, "w").write(s)
PY
  fi
  printf '%s' "$d"
}
echo "Sweep (2) C2: the synthetic matrix"
swrow "SW-c2-canon: the canonical plan -out, show -json, blocking gate, apply <plan> passes" c2 "$(fx '')" 0 "SITES=1 " "VIOLATION "
swrow "G5-5: an apply of this root with no preceding gate call" c2 "$(fx 'n = s.count("ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1"); s = s.replace("ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1", "true")')" 1 "no ci_key_rotation_gate"
swrow "G5-6: the gate runs on a different plan JSON than the one applied" c2 "$(fx 'n = s.count("ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\""); s = s.replace("ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\"", "ci_key_rotation_gate \"$RUNNER_TEMP/other.json\"")')" 1 "different plan JSON"
swrow "G5-6b: the show -json reads a different plan file than the one applied" c2 "$(fx 'n = s.count("show -json tfplan >"); s = s.replace("show -json tfplan >", "show -json tfplan-old >")')" 1 "different plan JSON"
swrow "C2-unsaved: an apply with no saved plan (positional) is refused" c2 "$(fx 'n = s.count("-auto-approve tfplan 2>&1"); s = s.replace("-auto-approve tfplan 2>&1", "-auto-approve -target=cloudflare_load_balancer_monitor.web 2>&1")')" 1 "without a saved plan"
swrow "C2-replan: a new plan -out of the same file between the gate and the apply" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Replan\n        working-directory: ${{ env.INFRA_DIR }}\n        run: terraform plan -out=tfplan\n      - name: Apply\n")')" 1 "no ci_key_rotation_gate"
swrow "C2-unblocked: a bare gate call (its refusal not acted on) is refused" c2 "$(fx 'n = s.count(" || exit 1\n"); s = s.replace(" || exit 1\n", "\n")')" 1 "not blocking"
swrow "C2-ifnot: the if ! form is blocking and passes" c2 "$(fx 'n = s.count("ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1"); s = s.replace("ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1", "if ! ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\"; then exit 1; fi")')" 0 "SITES=1 " "VIOLATION "
swrow "C2-after: the gate moved AFTER the apply" c2 "$(fx 'a = "      - name: Gate\n"; b = "      - name: Apply\n"; i, j = s.index(a), s.index(b); n = 1; s = s[:i] + s[j:] + s[i:j]')" 1 "no ci_key_rotation_gate"
swrow "C2-chdir: an apply of this root by -chdir from the repo root is a site and needs the gate" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: terraform -chdir=apps/web-platform/infra apply -auto-approve tfplan2\n      - name: Apply\n")')" 1 "apps/web-platform/infra/tfplan2"
swrow "C2-cd: an apply after cd into this root is a site" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: |\n          cd apps/web-platform/infra\n          terraform apply tfplan3\n      - name: Apply\n")')" 1 "apps/web-platform/infra/tfplan3"
swrow "C2-other-root: an apply of a sub-root (apps/web-platform/infra/sentry) is not this root's site" c2 "$(fx 'n = s.count("INFRA_DIR: apps/web-platform/infra\n"); s = s.replace("INFRA_DIR: apps/web-platform/infra\n", "INFRA_DIR: apps/web-platform/infra/sentry\n")')" 0 "SITES=0 " "VIOLATION "
swrow "C2-heredoc: a terraform apply line inside a heredoc body is text, not a site" c2 "$(fx 'n = s.count("          echo \"::error::terraform apply (synthetic)"); s = s.replace("          echo \"::error::terraform apply (synthetic)", "          cat <<EOF\n          terraform apply -auto-approve\n          EOF\n          echo \"::error::terraform apply (synthetic)")')" 0 "SITES=1 " "VIOLATION "
swrow "C2-other-job: a gate in ANOTHER job does not cover the apply" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "  other:\n    runs-on: ubuntu-24.04\n    steps:\n      - name: Apply\n")')" 1 "job=other"
swrow "C2-env: an apply behind a VAR= prefix is a site (#16)" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: TF_LOG=info terraform -chdir=apps/web-platform/infra apply tfplanE\n      - name: Apply\n")')" 1 "apps/web-platform/infra/tfplanE"
swrow "C2-timeout: an apply under timeout -k N S is a site (#16)" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: timeout -k 5 600 terraform -chdir=apps/web-platform/infra apply tfplanT\n      - name: Apply\n")')" 1 "apps/web-platform/infra/tfplanT"
swrow "C2-tofu: a tofu apply is a site (#16)" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: tofu -chdir=apps/web-platform/infra apply tfplanO\n      - name: Apply\n")')" 1 "apps/web-platform/infra/tfplanO"
swrow "C2-tfvar: an apply through an unresolved \$TFBIN cannot be read and reds (#16)" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: $TFBIN apply tfplanV\n      - name: Apply\n")')" 1 "cannot read"
swrow "C2-subshell: an apply after cd inside ( ) is a site (#17)" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: ( cd apps/web-platform/infra && terraform apply tfplanS )\n      - name: Apply\n")')" 1 "apps/web-platform/infra/tfplanS"
swrow "C2-pushd: an apply after pushd is a site (#17)" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: pushd apps/web-platform/infra; terraform apply tfplanP\n      - name: Apply\n")')" 1 "apps/web-platform/infra/tfplanP"
swrow "C2-inputs-wd: an apply whose working-directory is an unresolved expression reds (#17)" c2 "$(fx 'n = s.count("      - name: Apply\n        working-directory: ${{ env.INFRA_DIR }}\n"); s = s.replace("      - name: Apply\n        working-directory: ${{ env.INFRA_DIR }}\n", "      - name: Apply\n        working-directory: ${{ inputs.dir }}\n")')" 1 "does not resolve"
swrow "C2-coe: a gate step with continue-on-error is not blocking (#19)" c2 "$(fx 'n = s.count("      - name: Gate\n"); s = s.replace("      - name: Gate\n", "      - name: Gate\n        continue-on-error: true\n")')" 1 "not blocking"
swrow "C2-always: an apply step with if: always() runs past a refusing gate (#19)" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply\n        if: always()\n")')" 1 "runs after a failure"
swrow "C2-qtf (fix round): a quoted variable command word is read, and unread is a violation" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: |\n          \"$TF\" -chdir=apps/web-platform/infra apply tfplanQ\n      - name: Apply\n")')" 1 "cannot read"
swrow "C2-tfname (fix round): a variable without TF in its name is a command word too" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: $TERRAFORM apply tfplanT\n      - name: Apply\n")')" 1 "cannot read"
swrow "C2-abspath (fix round): terraform at an absolute path is read as an apply" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: /usr/local/bin/terraform -chdir=apps/web-platform/infra apply tfplanA\n      - name: Apply\n")')" 1 "cannot read"
swrow "C2-bashc (fix round): an apply in quoted text handed to bash -c is a violation" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: bash -c \x27terraform -chdir=apps/web-platform/infra apply -auto-approve\x27\n      - name: Apply\n")')" 1 "cannot read"
swrow "C2-eval (fix round): an apply in quoted text handed to eval is a violation" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: eval \"terraform -chdir=apps/web-platform/infra apply tfplanV\"\n      - name: Apply\n")')" 1 "cannot read"
swrow "C2-heredoc (fix round): an apply in a heredoc fed to bash is a violation" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: |\n          bash <<\x27EOS\x27\n          terraform -chdir=apps/web-platform/infra apply tfplanH\n          EOS\n      - name: Apply\n")')" 1 "heredoc"
swrow "C2-msg (fix round, must-PASS): an apply named in an assignment or alert argument is a message" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: LEVER=\"run terraform apply tfplan by hand\"; notify \"$LEVER\" \"terraform -chdir=x apply\"\n      - name: Apply\n")')" 0 ""
swrow "C2-ortrue (fix round): a gate under || true is not blocking" c2 "$(fx 'n = s.count("          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1\n"); s = s.replace("          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1\n", "          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || true\n")')" 1 "not blocking"
swrow "C2-exit0 (fix round): a gate under || exit 0 is not blocking" c2 "$(fx 'n = s.count("          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1\n"); s = s.replace("          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1\n", "          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 0\n")')" 1 "not blocking"
swrow "C2-orblock (fix round 2): a gate under || { echo; exit 1; } is not one of the blocking shapes" c2 "$(fx 'n = s.count("          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1\n"); s = s.replace("          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1\n", "          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || { echo refused; exit 1; }\n")')" 1 "not blocking"
swrow "C2-gateif (fix round): a gate step with an if: the apply does not share can be skipped" c2 "$(fx 'n = s.count("      - name: Gate\n"); s = s.replace("      - name: Gate\n", "      - name: Gate\n        if: inputs.skip != \x27yes\x27\n")')" 1 "can be skipped"
swrow "C2-gatedep (fix round, must-PASS): an apply whose if: reads the gate step's outputs depends on it" c2 "$(fx 'n = s.count("      - name: Gate\n"); s = s.replace("      - name: Gate\n", "      - name: Gate\n        id: gate\n        if: inputs.go == \x27yes\x27\n").replace("      - name: Apply\n", "      - name: Apply\n        if: steps.gate.outcome == \x27success\x27\n")')" 0 ""
swrow "C2-cpswap (fix round): a cp onto the plan after its gate swaps the graded plan" c2 "$(fx 'n = s.count("          echo \"::error::terraform apply (synthetic)"); s = s.replace("          echo \"::error::terraform apply (synthetic)", "          cp \"$RUNNER_TEMP/other.tfplan\" tfplan\n          echo \"::error::terraform apply (synthetic)")')" 1 "no ci_key_rotation_gate on the show -json"
swrow "C2-bang (fix round 2): a bare ! gate is not blocking (errexit ignores a negated command)" c2 "$(fx 'n = s.count("          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1\n"); s = s.replace("          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1\n", "          ! ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\"\n")')" 1 "not blocking"
swrow "C2-ifnoexit (fix round 2): if ! gate with a body that does not exit is not blocking" c2 "$(fx 'n = s.count("          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1\n"); s = s.replace("          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1\n", "          if ! ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\"; then\n            echo refused\n          fi\n")')" 1 "not blocking"
swrow "C2-exitq (fix round 2): || { echo; exit $?; } exits 0 and is not blocking" c2 "$(fx 'n = s.count("          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1\n"); s = s.replace("          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1\n", "          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || { echo refused; exit $?; }\n")')" 1 "not blocking"
swrow "C2-ifblock (fix round 2, must-PASS): the multi-line if ! form with echo lines then exit 1 is blocking" c2 "$(fx 'n = s.count("          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1\n"); s = s.replace("          ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\" || exit 1\n", "          if ! ci_key_rotation_gate \"$RUNNER_TEMP/plan.json\"; then\n            echo \"::error::refused\"\n            exit 1\n          fi\n")')" 0 "SITES=1 " "VIOLATION "
swrow "C2-ifq (fix round 2): a quoted command word after if is read as an apply" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: if \"$TF\" -chdir=apps/web-platform/infra apply tfplanQ; then :; fi\n      - name: Apply\n")')" 1 "cannot read"
swrow "C2-depne (fix round 2): an apply if: that reads the gate step but is true when it was skipped does not depend on it" c2 "$(fx 'n = s.count("      - name: Gate\n"); s = s.replace("      - name: Gate\n", "      - name: Gate\n        id: gate\n        if: inputs.go == \x27yes\x27\n").replace("      - name: Apply\n", "      - name: Apply\n        if: steps.gate.outcome != \x27failure\x27\n")')" 1 "can be skipped"
swrow "C2-jsonswap (fix round 2): a write to the graded JSON between its show and its gate" c2 "$(fx 'n = s.count("          source \"${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh\"\n"); s = s.replace("          source \"${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh\"\n", "          cp \"$RUNNER_TEMP/other.json\" \"$RUNNER_TEMP/plan.json\"\n          source \"${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh\"\n")')" 1 ""
swrow "C2-ifbashc (fix round 3): bash -c behind if ! still hands its quoted apply to an evaluator" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: if ! bash -c \x27terraform -chdir=apps/web-platform/infra apply -auto-approve\x27; then echo no; fi\n      - name: Apply\n")')" 1 "cannot read"
swrow "C2-bracebashc (fix round 3): bash -c inside a { } group" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: |\n          { bash -c \x27terraform -chdir=apps/web-platform/infra apply -auto-approve\x27; }\n      - name: Apply\n")')" 1 "cannot read"
swrow "C2-timeeval (fix round 3): eval behind time" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: time eval \x27terraform -chdir=apps/web-platform/infra apply -auto-approve\x27\n      - name: Apply\n")')" 1 "cannot read"
swrow "C2-execbashc (fix round 3): bash -c behind exec" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: exec bash -c \x27terraform -chdir=apps/web-platform/infra apply -auto-approve\x27\n      - name: Apply\n")')" 1 "cannot read"
swrow "C2-planredir (fix round 3): a redirect onto the saved plan between its show and its gate" c2 "$(fx 'n = s.count("          source \"${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh\"\n"); s = s.replace("          source \"${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh\"\n", "          cat other.tfplan > tfplan\n          source \"${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh\"\n")')" 1 ""
swrow "C2-samelinecp (verification pass): a cp onto the graded JSON on the show's own line" c2 "$(fx 'n = s.count("          terraform show -json tfplan > \"$RUNNER_TEMP/plan.json\"\n"); s = s.replace("          terraform show -json tfplan > \"$RUNNER_TEMP/plan.json\"\n", "          terraform show -json tfplan > \"$RUNNER_TEMP/plan.json\"; cp /tmp/x.json \"$RUNNER_TEMP/plan.json\"\n")')" 1 ""
swrow "C2-stderrnull (verification pass, must PASS): a 2>/dev/null on the show line is not a write to the JSON" c2 "$(fx 'n = s.count("          terraform show -json tfplan > \"$RUNNER_TEMP/plan.json\"\n"); s = s.replace("          terraform show -json tfplan > \"$RUNNER_TEMP/plan.json\"\n", "          terraform show -json tfplan 2>/dev/null > \"$RUNNER_TEMP/plan.json\"\n")')" 0 ""
swrow "C2-negdep (verification pass): a gate dependency read inside a negation does not exempt a skippable gate" c2 "$(fx 'n = s.count("      - name: Gate\n"); s = s.replace("      - name: Gate\n", "      - name: Gate\n        id: gate\n        if: inputs.go == \x27yes\x27\n").replace("      - name: Apply\n", "      - name: Apply\n        if: \"!(steps.gate.outcome == \x27success\x27)\"\n")')" 1 "can be skipped"
swrow "C2-backtick (verification pass): bash -c inside backticks hands its quoted apply to an evaluator" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: |\n          out=`bash -c \"terraform -chdir=apps/web-platform/infra apply -auto-approve\"`\n      - name: Apply\n")')" 1 "cannot read"
swrow "C2-artifact (fix round 2): a marketplace action between the gate and the apply restarts the plan" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - uses: actions/download-artifact@v4\n        with:\n          path: apps/web-platform/infra\n      - name: Apply\n")')" 1 "no ci_key_rotation_gate"
swrow "C2-hdtimeout (fix round 2): an apply in a heredoc piped to timeout bash is a violation" c2 "$(fx 'n = s.count("      - name: Apply\n"); s = s.replace("      - name: Apply\n", "      - name: Apply2\n        run: |\n          cat <<\x27EOS\x27 | timeout 60 bash\n          terraform -chdir=apps/web-platform/infra apply tfplanH\n          EOS\n      - name: Apply\n")')" 1 "heredoc"

echo "Sweep (1) DR-1: the synthetic matrix"
DR_FIX_OK='n = s.count("          source \"${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh\"\n"); s = s.replace("          source \"${GITHUB_WORKSPACE}/tests/scripts/lib/jump-holder-gate.sh\"\n", "          source \"${GITHUB_WORKSPACE}/tests/scripts/lib/bastion-host-replace-gate.sh\"\n          bastion_replace_jump_refusal \"$EXPECTED_ID\" || exit 1\n")'
swrow "SW-dr1-canon: a workflow that sources the replace gate and calls DR-1 before its apply passes" dr1 "$(fx "$DR_FIX_OK")" 0 "MARKED synth.yml" "VIOLATION "
swrow "G4-5: a second workflow with -replace='hcloud_server.bastion' and no DR-1 call" dr1 "$(fx 'n = s.count("-target=cloudflare_load_balancer_monitor.web 2>&1"); s = s.replace("-target=cloudflare_load_balancer_monitor.web 2>&1", "-replace='"'"'hcloud_server.bastion'"'"' 2>&1")')" 1 "no blocking bastion_replace_jump_refusal"
swrow "G4-5b: -replace=tls_private_key.bastion_host_ssh with no DR-1 call" dr1 "$(fx 'n = s.count("-target=cloudflare_load_balancer_monitor.web 2>&1"); s = s.replace("-target=cloudflare_load_balancer_monitor.web 2>&1", "-replace=tls_private_key.bastion_host_ssh 2>&1")')" 1 "no blocking bastion_replace_jump_refusal"
swrow "G4-5c: sourcing bastion-host-replace-gate.sh with no DR-1 call" dr1 "$(fx 'n = s.count("lib/jump-holder-gate.sh"); s = s.replace("lib/jump-holder-gate.sh", "lib/bastion-host-replace-gate.sh")')" 1 "no blocking bastion_replace_jump_refusal"
swrow "G4-4: reorder, the DR-1 call moved after the apply step" dr1 "$(fx "$DR_FIX_OK"'
a = "      - name: Gate\n"; b = "      - name: Apply\n"; i, j = s.index(a), s.index(b); s = s[:i] + s[j:] + s[i:j]')" 1 "no blocking bastion_replace_jump_refusal"
swrow "DR-gateif (fix round 2): a DR-1 step with an if: the apply does not share can be skipped" dr1 "$(fx "$DR_FIX_OK"'
s = s.replace("      - name: Gate\n", "      - name: Gate\n        if: inputs.go == \x27yes\x27\n")')" 1 "no blocking bastion_replace_jump_refusal"
swrow "DR-always (fix round 2): an apply under if: always() runs past a refusing DR-1" dr1 "$(fx "$DR_FIX_OK"'
s = s.replace("      - name: Apply\n", "      - name: Apply\n        if: always()\n")')" 1 "runs after a failure"
swrow "DR-unblocked: a bare DR-1 call is not blocking" dr1 "$(fx 'n = s.count("lib/jump-holder-gate.sh\"\n"); s = s.replace("lib/jump-holder-gate.sh\"\n", "lib/bastion-host-replace-gate.sh\"\n          bastion_replace_jump_refusal \"$EXPECTED_ID\"\n")')" 1 "no blocking bastion_replace_jump_refusal"
swrow "DR-comment: a comment naming the gate file does not mark a workflow" dr1 "$(fx 'n = s.count("          set -euo pipefail\n"); s = s.replace("          set -euo pipefail\n", "          set -euo pipefail\n          # see tests/scripts/lib/bastion-host-replace-gate.sh\n")')" 0 "MARKED=0 " "VIOLATION "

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

echo "Sweeps over the repository's workflows"
swrow "SW1 (DR-1): every workflow that replaces a bastion address calls bastion_replace_jump_refusal before its apply" dr1 "$WFDIR" 0 "MARKED bastion-host-replace.yml" "VIOLATION "
cases=$((cases + 1))
c2out="$(python3 -I "$SWEEP" c2 "$WFDIR" 2>&1)"; c2rc=$?
c2sites="$(sed -nE 's/.* SITES=([0-9]+) .*/\1/p' <<<"$c2out")"
MIN_SITES=24  # measured 2026-12-07 with --list-apply-sites (the R4 enumeration in ja-evidence-r4.md); a sweep that stops finding sites fails here
if [[ "$c2rc" -eq 0 && "${c2sites:-0}" -ge "$MIN_SITES" ]]; then
  pass "SW2 (C2): every terraform apply of apps/web-platform/infra (${c2sites} sites, floor ${MIN_SITES}) is preceded in its job by a blocking ci_key_rotation_gate on the JSON of the plan it applies"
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
MIN_RED=31  # the literal number of grow RED rows above (never derived; review 2026-12-08: 23 -> 19, six R10 rows gone with the function, C-norc now PASS, C-notplan/C-rcobj/C-remedy added; then +1 C-brepl for #21); fix round 1 of 2026-12-08: +4 (C-bnet, C-bfwa, C-rcnull, C-rcfalse), +1 C-barenull; fix round 2: +6 (C-bare now RED, C-state, C-kmoved, C-kforget, C-bmoved, C-bhk)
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
control "swrow: a violating fixture wanted green" swrow ctl c2 "$(fx 'n = s.count(" || exit 1\n"); s = s.replace(" || exit 1\n", "\n")')" 0 ""
control "swrow: right rc, wrong substring" swrow ctl c2 "$(fx '')" 0 "NO-SUCH-TEXT"
control "lmrow: a behaviour-identical mutant SURVIVES" lmrow ctl 'JUMP_GATE_CI_KEY_ADDR="tls_private_key.ci_ssh"' "JUMP_GATE_CI_KEY_ADDR='tls_private_key.ci_ssh'" vrow x "$REPO_W2" "$CFG_W2" 0 clear 1
if [[ "$(h1_replay 0)" == "0 ${#RED_ROWS[@]}" ]]; then
  printf '%s: FAIL (CONTROL H1: the replay failed every RED row against the REAL gates)\n' "$NAME" >&2
  exit 1
fi

echo
MIN_CASES=170  # the literal assertion count (never derived from the rows; review 2026-12-08: 97 -> 104, then +9 sweep rows C2-env..C2-always for #16/#17/#19; then +5 for #21: C-bbirth, C-bupd, C-brepl, C-bpass, LM10; fix round 2026-12-08: +19 (C-bnet, C-bfwa, C-rcnull, C-rcfalse, LM11, LM12, and 13 C2 contract rows)); fix round 2 of 2026-12-08: 139 -> 158 (+8 gate rows: C-state, C-kmoved, C-kforget, C-bmoved, C-bhk, C-annot, V-cause-bcommitted, V-cause-reader; +11 sweep rows: C2-bang..C2-hdtimeout, DR-gateif, DR-always); then +1 RB2 (the runbook holds no second rotation recipe) -> 159; fix round 3: +5 (C2-ifbashc, C2-bracebashc, C2-timeeval, C2-execbashc, C2-planredir) -> 164; verification pass: +3 (C2-samelinecp, C2-stderrnull, C2-negdep) -> 167, +1 C2-backtick -> 168, +1 V-tmpdir -> 169, +1 V-errexit -> 170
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
