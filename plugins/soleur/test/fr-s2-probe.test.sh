#!/usr/bin/env bash
# fr-s2-probe.test.sh — FR-S2 public-pair probe contract (#11637, #13946 item 4; PR-3d remainder PR 2).
#
# Covers, with PATH-stubbed curl, git, gh, doppler and sleep and SYNTHESIZED fixtures only (the RSA key is
# generated here with openssl; every token is a concatenated canary, never a contiguous literal):
#   1. Structural pins on .github/workflows/fr-s2-probe.yml (dispatch-only, permissions, single gated job,
#      step env, always() revoke, no artifact/cache, no `${{` in run:, banned tokens absent).
#   2. Guard 1 (TR4, moved here from scheduled-egress-injector-watch.test.sh): exactly one dispatch-only
#      workflow binds environment fr-s2-probe; mutation rows 1-9 run in-process over the live tree.
#   3. Guard 2 (thin pin, CTO D3): the three FR_S2_* secret names occur under .github/ only in job `probe`.
#   4. Guard 3: static output-vocabulary scan over both scripts and the workflow, mask-site and mask-first
#      order pins, and a dynamic canary property over every stub scenario with a scenario-count floor.
#   5. Probe stages via scripts/fr-s2-probe.sh measure|revoke: setup guards, fixture drift reasons, mint
#      (Guard 4 scope rows), controls, wiring proof, success/deny classification, retry bound, deadline,
#      verdict table and precedence, exit codes, revoke ok|failed|skipped.
#   6. A real-git fork-only proof (full mirror + rev-list --all over a local file:// parent).
#   7. scripts/fr-s2-fixture-bootstrap.sh fork|relay|retire under a stateful gh stub.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$SCRIPT_DIR" in
  ""|/|//|/.|*/../*|*/..) printf 'FATAL: unsafe SCRIPT_DIR: %s\n' "$SCRIPT_DIR" >&2; exit 2 ;;
  /*) ;;
  *) printf 'FATAL: relative SCRIPT_DIR: %s\n' "$SCRIPT_DIR" >&2; exit 2 ;;
esac

REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
case "$REPO_ROOT" in
  ""|/|//|/.|*/../*|*/..) printf 'FATAL: unsafe REPO_ROOT: %s\n' "$REPO_ROOT" >&2; exit 2 ;;
  /*) ;;
  *) printf 'FATAL: relative REPO_ROOT: %s\n' "$REPO_ROOT" >&2; exit 2 ;;
esac

# Owning EXIT trap BEFORE sourcing test-helpers.sh so its incident-sandbox cleanup composes over ours (#8659).
TMP_ROOT="$(mktemp -d -t fr-s2-probe-test.XXXXXXXX)"
case "$TMP_ROOT" in
  ""|/|//|/.|*/../*|*/..|/proc/*|/sys/*|/dev/*) printf 'FATAL: unsafe TMP_ROOT\n' >&2; exit 2 ;;
  /*) [[ -d "$TMP_ROOT" ]] || { printf 'FATAL: missing TMP_ROOT\n' >&2; exit 2; } ;;
  *) printf 'FATAL: relative TMP_ROOT\n' >&2; exit 2 ;;
esac
readonly TMP_ROOT
# shellcheck disable=SC2329
_cleanup_tmp_root() {
  if [[ -n "${TMP_ROOT:-}" && "$TMP_ROOT" == /* && "$TMP_ROOT" != "/" ]]; then
    rm -rf -- "$TMP_ROOT"
  fi
}
trap _cleanup_tmp_root EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# shellcheck source=plugins/soleur/test/test-helpers.sh
source "$SCRIPT_DIR/test-helpers.sh"

WORKFLOW="$REPO_ROOT/.github/workflows/fr-s2-probe.yml"
PROBE="$REPO_ROOT/scripts/fr-s2-probe.sh"
BOOTSTRAP="$REPO_ROOT/scripts/fr-s2-fixture-bootstrap.sh"
SELF="$SCRIPT_DIR/fr-s2-probe.test.sh"

# Synthesized canaries, assembled from parts so no contiguous token-shaped literal sits in this file.
CANARY_TOKEN="ghs""_FrS2CanaryMintTok0123456789abcdefABCDEF"
JOB_CANARY="ghs""_FrS2CanaryJobTok0123456789abcdefABCDEF"
DOPPLER_ID_CANARY="9""8765"
DOPPLER_INST_CANARY="1""23456789"

# Synthetic object ids the stubs serve (40 hex each; the stub also serves a1x20 / b1x20 for the parent).
FS="$(printf 'c1%.0s' {1..20})"
FB="$(printf 'd1%.0s' {1..20})"

echo "=== FR-S2 public-pair probe contract (Guards 1-4) ==="
echo ""

assert_file_exists "$WORKFLOW" "workflow file exists"
assert_file_exists "$PROBE" "probe script exists"
assert_file_exists "$BOOTSTRAP" "bootstrap script exists"
if [[ ! -f "$WORKFLOW" || ! -f "$PROBE" || ! -f "$BOOTSTRAP" ]]; then
  print_results
fi

# ---------------------------------------------------------------------------------------------------------
# 1. Workflow structural pins
# ---------------------------------------------------------------------------------------------------------
wf_out="$(python3 -I - "$WORKFLOW" <<'PY'
import re, sys, yaml
path = sys.argv[1]
raw = open(path, encoding="utf-8").read()
doc = yaml.safe_load(raw)
errs = []
on = doc.get("on", doc.get(True)) if isinstance(doc, dict) else None
if not isinstance(on, dict) or sorted(on.keys()) != ["workflow_dispatch"]:
    errs.append(f"on must be exactly workflow_dispatch: {on!r}")
elif on.get("workflow_dispatch") not in (None, {}):
    errs.append("workflow_dispatch must declare no inputs")
if doc.get("permissions") != {}:
    errs.append(f"top-level permissions must be {{}}: {doc.get('permissions')!r}")
if doc.get("defaults") is not None or doc.get("env") is not None:
    errs.append("no top-level defaults/env")
jobs = doc.get("jobs") or {}
if sorted(jobs) != ["probe"]:
    errs.append(f"jobs must be exactly [probe]: {sorted(jobs)}")
job = jobs.get("probe") or {}
if job.get("permissions") != {"contents": "read"}:
    errs.append(f"job permissions must be exactly contents:read: {job.get('permissions')!r}")
if job.get("environment") != "fr-s2-probe":
    errs.append(f"job environment must be fr-s2-probe: {job.get('environment')!r}")
if job.get("timeout-minutes") != 10 or job.get("runs-on") != "ubuntu-24.04":
    errs.append("job timeout-minutes 10 on ubuntu-24.04")
if job.get("concurrency") != {"group": "fr-s2-probe", "cancel-in-progress": False}:
    errs.append(f"job concurrency: {job.get('concurrency')!r}")
if "env" in job or "if" in job or "needs" in job or "strategy" in job:
    errs.append("job must carry no env/if/needs/strategy")
steps = job.get("steps") or []
if len(steps) != 3:
    errs.append(f"exactly 3 steps, got {len(steps)}")
else:
    co, meas, rev = steps
    if not re.fullmatch(r"actions/checkout@[0-9a-f]{40}", str(co.get("uses", ""))):
        errs.append("step 1 must be a SHA-pinned actions/checkout")
    if (co.get("with") or {}).get("persist-credentials") is not False:
        errs.append("checkout must set persist-credentials: false")
    if str(meas.get("run", "")).strip() != "bash scripts/fr-s2-probe.sh measure":
        errs.append("step 2 must run scripts/fr-s2-probe.sh measure")
    if meas.get("timeout-minutes") != 7:
        errs.append("measure step timeout-minutes 7")
    want_env = {
        "FR_S2_GITHUB_APP_ID": "${{ secrets.FR_S2_GITHUB_APP_ID }}",
        "FR_S2_MU1_FIXTURE_INSTALLATION_ID": "${{ secrets.FR_S2_MU1_FIXTURE_INSTALLATION_ID }}",
        "FR_S2_GITHUB_APP_PRIVATE_KEY": "${{ secrets.FR_S2_GITHUB_APP_PRIVATE_KEY }}",
        "FR_S2_JOB_TOKEN": "${{ github.token }}",
    }
    if meas.get("env") != want_env:
        errs.append(f"measure step env must be exactly the three secrets plus the job token: {sorted((meas.get('env') or {}))}")
    if str(rev.get("if", "")).strip() not in ("always()", "${{ always() }}"):
        errs.append("last step must be if: always()")
    if str(rev.get("run", "")).strip() != "bash scripts/fr-s2-probe.sh revoke":
        errs.append("last step must run scripts/fr-s2-probe.sh revoke")
    if rev.get("timeout-minutes") != 2:
        errs.append("revoke step timeout-minutes 2")
    if "secrets." in yaml.safe_dump(rev.get("env") or {}):
        errs.append("revoke step env must name no secrets.*")
for i, st in enumerate(steps):
    uses = str(st.get("uses", ""))
    if "upload-artifact" in uses or uses.startswith("actions/cache") or "/cache@" in uses:
        errs.append(f"step {i + 1}: artifact/cache step")
    if "${{" in str(st.get("run", "")):
        errs.append(f"step {i + 1}: ${{{{ inside run:")
    if "continue-on-error" in st:
        errs.append(f"step {i + 1}: continue-on-error")
text = raw.lower()
if ".test.sh" in text:
    errs.append("names a .test.sh")
if re.search(r"set\s+-[a-z]*x", raw) or re.search(r"curl\s+(-[a-z]*v|--verbose)", raw):
    errs.append("set -x / curl -v")
print("WF_OK" if not errs else "WF_BAD:" + " | ".join(errs))
PY
)" || true
assert_eq "WF_OK" "$wf_out" "workflow: dispatch-only, permissions {}/{contents: read}, single gated job, exact steps, always() revoke"

# Banned tokens (plain-text greps elsewhere count them): assembled from parts here.
banned_out="$(python3 -I - "$WORKFLOW" "$PROBE" "$BOOTSTRAP" "$SELF" <<'PY'
import re, sys
pats = [r"iron[^a-z0-9]{0,3}" + "pro" + "xy", "actions/sentry" + "-heartbeat", "api" + r"\.resend\.com", "notify-ops" + "-email"]
bad = []
for p in sys.argv[1:]:
    t = open(p, encoding="utf-8").read()
    for pat in pats:
        if re.search(pat, t, re.I):
            bad.append(f"{p.rsplit('/', 1)[-1]}~{pat[:8]}")
print("BANNED_OK" if not bad else "BANNED:" + ",".join(bad))
PY
)" || true
assert_eq "BANNED_OK" "$banned_out" "banned tokens absent from the workflow, both scripts and this suite"

# ---------------------------------------------------------------------------------------------------------
# 2. Guard 1 — TR4: exactly one dispatch-only workflow binds environment fr-s2-probe (+ mutation rows 1-9)
# ---------------------------------------------------------------------------------------------------------
G1_PY="$TMP_ROOT/guard1.py"
cat > "$G1_PY" <<'PY'
import os, re, sys, yaml

TARGET = "fr-s2-probe"
RAW = re.compile(r"^\s*environment\s*:\s*[\"']?fr-s2-probe[\"']?\s*(?:#.*)?$", re.M | re.I)
CLOSED = re.compile(r"&&\s*'([^']+)'\s*\|\|\s*'([^']+)'\s*\}\}\s*$")

def tr4(files):
    """files: {basename: text}. Returns a list of offenders; empty means GREEN."""
    errs, binders, raw_hits, yaml_hits, docs = [], [], set(), set(), {}
    scanned = 0
    for name in sorted(files):
        if not name.endswith((".yml", ".yaml")):
            continue
        scanned += 1
        text = files[name]
        if RAW.search(text):
            raw_hits.add(name)
        try:
            doc = yaml.safe_load(text)
        except Exception:
            errs.append(f"{name}(yaml-parse-error)")
            continue
        docs[name] = doc
        if not isinstance(doc, dict):
            continue
        jobs = doc.get("jobs") or {}
        if not isinstance(jobs, dict):
            continue
        for jname, jdef in jobs.items():
            if not isinstance(jdef, dict) or "environment" not in jdef:
                continue
            env = jdef["environment"]
            name_v = env if isinstance(env, str) else (env.get("name") if isinstance(env, dict) else None)
            if name_v is None:
                continue
            name_v = str(name_v)
            if "${{" in name_v:
                m = CLOSED.search(name_v)
                if not m or any(v.strip().lower() == TARGET for v in m.groups()):
                    errs.append(f"{name}:{jname}(templated)")
                continue
            if name_v.strip().lower() == TARGET:
                binders.append(f"{name}:{jname}")
                yaml_hits.add(name)
    if scanned <= 20:
        errs.append(f"too-few:{scanned}")
    errs += [f"{f}(raw-only)" for f in sorted(raw_hits - yaml_hits)]
    if binders != ["fr-s2-probe.yml:probe"]:
        errs.append("binders=" + (",".join(binders) or "none"))
    else:
        doc = docs["fr-s2-probe.yml"]
        if "on" in doc:
            on = doc["on"]
        elif True in doc:
            on = doc[True]
        else:
            on = None
            errs.append("on-absent")
        if on is not None:
            trig = [on] if isinstance(on, str) else (list(map(str, on)) if isinstance(on, list) else (list(map(str, on.keys())) if isinstance(on, dict) else []))
            if sorted(trig) != ["workflow_dispatch"]:
                errs.append("triggers=" + ",".join(sorted(trig)))
    return errs

def load(wf_dir):
    return {n: open(os.path.join(wf_dir, n), encoding="utf-8").read() for n in os.listdir(wf_dir) if n.endswith((".yml", ".yaml"))}

def row(label, files, want):
    got = "RED" if tr4(files) else "GREEN"
    print(f"{label} {'ok' if got == want else 'WRONG'} got={got} want={want} detail={';'.join(tr4(files))[:160]}")

if __name__ == "__main__":
    live = load(sys.argv[1])
    PW = "fr-s2-probe.yml"
    second = "on: workflow_dispatch\njobs:\n  x:\n    runs-on: ubuntu-24.04\n    environment: {env}\n    steps:\n      - run: 'true'\n"
    row("LIVE", live, "GREEN")
    m = dict(live); m[PW] = m[PW].replace("  workflow_dispatch: {}\n", "  workflow_dispatch: {}\n  schedule:\n    - cron: '0 0 * * *'\n", 1); row("M1-schedule", m, "RED")
    row("M2-empty-dir", {}, "RED")
    m = dict(live); m["zz-second.yml"] = second.format(env="{ name: fr-s2-probe }"); row("M3-second-mapping-binder", m, "RED")
    m = dict(live); m[PW] = m[PW].replace("    environment: fr-s2-probe\n", "", 1); row("M4-zero-binders", m, "RED")
    m = dict(live); m["zz-broken.yml"] = "jobs: [unclosed\n  - : :\n"; row("M5-parse-error-reported", m, "RED")
    m = dict(live); m[PW] = m[PW].replace("    environment: fr-s2-probe\n", '    environment: "fr-s2-probe"\n', 1); row("M6-quoted-must-pass", m, "GREEN")
    m = dict(live); m["zz-second.yml"] = second.format(env="FR-S2-Probe"); row("M7-case-variant", m, "RED")
    m = dict(live); m["zz-second.yml"] = second.format(env="${{ inputs.env }}"); row("M8-templated", m, "RED")
    m = dict(live); m[PW] = m[PW].replace("on:\n  workflow_dispatch: {}\n", "", 1); row("M9-on-deleted", m, "RED")
PY
g1_out="$(python3 -I "$G1_PY" "$REPO_ROOT/.github/workflows" 2>&1)" || true
for lbl in LIVE M1-schedule M2-empty-dir M3-second-mapping-binder M4-zero-binders M5-parse-error-reported M6-quoted-must-pass M7-case-variant M8-templated M9-on-deleted; do
  line="$(grep -E "^${lbl} " <<<"$g1_out" || true)"
  assert_contains "$line" "${lbl} ok " "Guard 1 (TR4) row ${lbl}"
done

# ---------------------------------------------------------------------------------------------------------
# 3. Guard 2 — the FR_S2_* secret names occur under .github/ only in job `probe` of fr-s2-probe.yml
# ---------------------------------------------------------------------------------------------------------
g2_out="$(python3 -I - "$REPO_ROOT/.github" <<'PY'
import os, sys, yaml
NAMES = ["FR_S2_GITHUB_APP_ID", "FR_S2_MU1_FIXTURE_INSTALLATION_ID", "FR_S2_GITHUB_APP_PRIVATE_KEY"]
PW = "workflows/fr-s2-probe.yml"

def g2(files):
    errs = []
    if len(files) <= 20:
        errs.append(f"too-few:{len(files)}")
    for rel, text in sorted(files.items()):
        if any(n in text for n in NAMES) and rel != PW:
            errs.append(rel)
    if PW in files:
        doc = yaml.safe_load(files[PW]) or {}
        outside = {k: v for k, v in doc.items() if k != "jobs"}
        if any(n in yaml.safe_dump(outside) for n in NAMES):
            errs.append("outside-jobs")
        for j, jd in (doc.get("jobs") or {}).items():
            if j != "probe" and any(n in yaml.safe_dump(jd) for n in NAMES):
                errs.append(f"job:{j}")
    return errs

root = sys.argv[1]
live = {}
for d, _, fs in os.walk(root):
    for f in fs:
        p = os.path.join(d, f)
        live[os.path.relpath(p, root)] = open(p, encoding="utf-8", errors="replace").read()

def row(label, files, want):
    got = "RED" if g2(files) else "GREEN"
    print(f"{label} {'ok' if got == want else 'WRONG'} got={got} want={want}")

row("LIVE", live, "GREEN")
m = dict(live); m["workflows/zz-other.yml"] = "jobs:\n  a:\n    steps:\n      - run: echo ${{ secrets.FR_S2_GITHUB_APP_PRIVATE_KEY }}\n"; row("M1-other-workflow", m, "RED")
row("M2-zero-files", {}, "RED")
m = dict(live); m[PW] = m[PW] + "  second:\n    runs-on: ubuntu-24.04\n    steps:\n      - env:\n          K: ${{ secrets.FR_S2_GITHUB_APP_ID }}\n        run: 'true'\n"; row("M3-second-job", m, "RED")
PY
)" || true
for lbl in LIVE M1-other-workflow M2-zero-files M3-second-job; do
  line="$(grep -E "^${lbl} " <<<"$g2_out" || true)"
  assert_contains "$line" "${lbl} ok " "Guard 2 (secret names only in job probe) row ${lbl}"
done

# ---------------------------------------------------------------------------------------------------------
# 4. Guard 3 static — output vocabulary, mask sites, mask-first order, security pins
# ---------------------------------------------------------------------------------------------------------
G3_PY="$TMP_ROOT/guard3.py"
cat > "$G3_PY" <<'PY'
import re, sys

VOCAB = ("FR_S2 ", "FR_S2_BOOTSTRAP ", "::add-mask::", "::error::FR_S2 ", "::error::FR_S2_BOOTSTRAP ")
SITE = re.compile(r"(?:^|[;&|({)]|\bthen|\bdo|\belse)\s*(printf|echo)\b")
MASK_LINE = re.compile(r"""\s*printf '::add-mask::%s\\n' "\$\{?[A-Za-z_][A-Za-z0-9_]*\}?"\s*""")
# A vocabulary prefix does not make a line safe: an emitted (not captured, piped or file-bound)
# printf/echo may not reference a secret-bearing variable at all, except the one mask line.
SECRET_REF = re.compile(r"\$\{?(?:FR_S2_TOKEN|FR_S2_JWT|FR_S2_BASIC|JUNK_BASIC|JOB_TOKEN|FR_S2_JOB_TOKEN|PEM_FILE|FR_S2_GITHUB_APP_PRIVATE_KEY)\b")

def code_lines(text):
    for n, line in enumerate(text.splitlines(), 1):
        s = line.strip()
        if s and not s.startswith("#"):
            yield n, line, s

def vocab_bad(text):
    bad = []
    for n, line, s in code_lines(text):
        for m in SITE.finditer(s):
            before = s[:m.start(1)]
            if before.count("$(") > before.count(")"):
                continue  # captured, not output
            rest = s[m.end(1):]
            stmt = re.split(r"\s(?:;|&&|\|\|)\s", rest)[0]
            if re.search(r"\s\|\s", stmt):
                continue  # piped into a command
            if re.search(r"(?<![0-9&])>{1,2}\s*(?!&2)\S", stmt):
                continue  # written to a file
            lit = re.match(r"\s*'([^']*)'", rest)
            if not lit or not lit.group(1).startswith(VOCAB):
                bad.append(f"{n}:{s[:50]}")
            elif SECRET_REF.search(stmt) and not MASK_LINE.fullmatch(line):
                bad.append(f"{n}:secret-ref:{s[:40]}")
    return bad

def mask_sites_bad(text):
    return [f"{n}" for n, line, s in code_lines(text) if "::add-mask::" in s and not MASK_LINE.fullmatch(line)]

def mask_first_bad(text, var):
    """Every non-empty assignment of VAR must be followed IMMEDIATELY by its top-level mask printf."""
    lines = [s for _, _, s in code_lines(text)]
    bad, seen = [], 0
    for i, s in enumerate(lines):
        if re.match(rf'{var}="(?!")', s):
            seen += 1
            nxt = lines[i + 1] if i + 1 < len(lines) else ""
            if nxt != f"printf '::add-mask::%s\\n' \"${var}\"":
                bad.append(f"{var}@{i}")
    if seen == 0:
        bad.append(f"{var}:no-assignment")
    return bad

def probe_bad(text):
    return vocab_bad(text) + mask_sites_bad(text) + mask_first_bad(text, "FR_S2_TOKEN") + mask_first_bad(text, "FR_S2_JWT") + mask_first_bad(text, "FR_S2_BASIC")

if __name__ == "__main__":
    probe, boot, wf = (open(p, encoding="utf-8").read() for p in sys.argv[1:4])
    run_text = "\n".join(l for l in wf.splitlines() if l.strip().startswith("run:"))
    def row(label, bad, want):
        got = "RED" if bad else "GREEN"
        print(f"{label} {'ok' if got == want else 'WRONG'} got={got} want={want} detail={';'.join(bad)[:160]}")
    row("LIVE-probe", probe_bad(probe), "GREEN")
    row("LIVE-bootstrap", vocab_bad(boot) + mask_sites_bad(boot), "GREEN")
    row("LIVE-workflow", vocab_bad(run_text), "GREEN")
    anchor = "  printf 'FR_S2 mint=ok scope=exact\\n'\n"
    assert anchor in probe, "anchor missing"
    row("M1-echo-token", probe_bad(probe.replace(anchor, anchor + '  echo "$FR_S2_TOKEN"\n', 1)), "RED")
    row("M1b-print-body", probe_bad(probe.replace(anchor, anchor + "  printf '%s\\n' \"$(cat \"$STATE_DIR/body\")\"\n", 1)), "RED")
    mask = "  printf '::add-mask::%s\\n' \"$FR_S2_TOKEN\"\n"
    rl = '    -o "$STATE_DIR/rate.json" -w \'%{http_code}\' "$API/rate_limit")" || true\n'
    assert mask in probe and rl in probe, "mask/rate anchors missing"
    reordered = probe.replace(mask, "", 1).replace(rl, rl + mask, 1)
    row("M4-mask-after-first-use", probe_bad(reordered), "RED")
    row("M4b-mask-in-subshell", probe_bad(probe.replace(mask, "  x=\"$(printf '::add-mask::%s\\n' \"$FR_S2_TOKEN\")\"\n" + mask, 1)), "RED")
    row("M1c-vocab-line-prints-token", probe_bad(probe.replace(anchor, "  printf 'FR_S2 mint=ok scope=exact debug=%s\\n' \"$FR_S2_TOKEN\"\n", 1)), "RED")
    row("M5-must-pass-vocab", probe_bad(probe.replace(anchor, anchor + "  printf 'FR_S2 read=commit auth=anon http=200\\n'\n", 1)), "GREEN")
PY
g3_out="$(python3 -I "$G3_PY" "$PROBE" "$BOOTSTRAP" "$WORKFLOW" 2>&1)" || true
for lbl in LIVE-probe LIVE-bootstrap LIVE-workflow M1-echo-token M1b-print-body M1c-vocab-line-prints-token M4-mask-after-first-use M4b-mask-in-subshell M5-must-pass-vocab; do
  line="$(grep -E "^${lbl} " <<<"$g3_out" || true)"
  assert_contains "$line" "${lbl} ok " "Guard 3 static row ${lbl}"
done

# Guard 3 row 3: an upload-artifact step added after the compliant steps reds the workflow pin.
WF_MUT="$TMP_ROOT/wf-mut.yml"
cp "$WORKFLOW" "$WF_MUT"
printf '      - uses: actions/upload-artifact@0000000000000000000000000000000000000000\n        with:\n          path: x\n' >> "$WF_MUT"
art_out="$(python3 -I - "$WF_MUT" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
steps = doc["jobs"]["probe"]["steps"]
print("RED" if any("upload-artifact" in str(s.get("uses", "")) for s in steps) or len(steps) != 3 else "GREEN")
PY
)" || true
assert_eq "RED" "$art_out" "Guard 3 row 3: an appended upload-artifact step is RED"

static_pins() { # <file> -> prints offending pin names
  python3 -I - "$1" <<'PY'
import re, sys
t = open(sys.argv[1], encoding="utf-8").read()
code = [l.replace("command -v ", "command ") for l in t.splitlines() if l.strip() and not l.strip().startswith("#")]
bad = []
for l in code:
    if re.search(r"\s-[A-Za-z]*[Lv][A-Za-z]*(\s|$)", l) or re.search(r"--(location|verbose)\b", l):
        bad.append("curl-redirect-or-verbose")
    if "--filter" in l:
        bad.append("partial-clone-filter")
    if re.search(r"cat-file\s+-e", l):
        bad.append("cat-file-e")
    if re.search(r"\bset\s+-[a-z]*x", l):
        bad.append("set-x")
    if re.search(r"GIT_TRACE|GIT_CURL_VERBOSE", l) and "-u GIT_" not in l:
        bad.append("git-trace")
    if re.search(r"openssl\s+(rsa|pkey)\b", l) and "-noout" not in l:
        bad.append("openssl-without-noout")
# The xtrace refusal is the first executable code after `set`, and the RUNNER_DEBUG refusal sits beside it.
if not re.search(r'\A#![^\n]*\n(?:#[^\n]*\n|\n)*set -uo pipefail\ncase "\$-" in\n  \*x\*\) [^\n]*exit 78 ;;\nesac\nif \[\[ "\$\{RUNNER_DEBUG:-\}" == "1" \]\]; then\n[^\n]*\n  exit 78\nfi\n', t):
    bad.append("refusal-not-first")
print(",".join(sorted(set(bad))) or "PINS_OK")
PY
}
assert_eq "PINS_OK" "$(static_pins "$PROBE")" "probe static pins: no -L/-v/--location/--verbose, no partial clone, no cat-file -e, -noout, refusals first"
assert_eq "PINS_OK" "$(static_pins "$BOOTSTRAP")" "bootstrap static pins: same set"
assert_eq "1" "$(grep -cF 'GIT_OPTS=(-c credential.helper= -c protocol.version=2 -c http.followRedirects=false)' "$PROBE" || true)" "probe: git runs with http.followRedirects=false and no credential helper"
if grep -qE '^  unset FR_S2_GITHUB_APP_PRIVATE_KEY FR_S2_GITHUB_APP_ID FR_S2_MU1_FIXTURE_INSTALLATION_ID FR_S2_JOB_TOKEN GH_TOKEN GITHUB_TOKEN$' "$PROBE" \
   && grep -qE '^  unset JOB_TOKEN FR_S2_JOB_TOKEN GH_TOKEN GITHUB_TOKEN$' "$PROBE"; then
  assert_eq "unset" "unset" "probe: secrets unset after copy; job token unset before mint"
else
  assert_eq "unset" "missing" "probe: secrets unset after copy; job token unset before mint"
fi
if grep -qF 'tmp="$(mktemp "$STATE_DIR/.token.XXXXXXXX")"' "$PROBE" && grep -qE 'mv -f -- "[$]tmp" "[$]STATE_DIR/token"' "$PROBE"; then
  assert_eq "atomic" "atomic" "probe: token file written via same-dir temp + mv"
else
  assert_eq "atomic" "not-atomic" "probe: token file written via same-dir temp + mv"
fi

# Mutation checks of the static pins themselves (each must be able to fail).
PIN_MUT="$TMP_ROOT/pin-mut.sh"
for mut in 'curl -sSL x' 'curl --location x' 'git clone --filter=blob:none x' 'git cat-file -e x' 'openssl rsa -check -in x'; do
  cp "$PROBE" "$PIN_MUT"
  printf '%s\n' "$mut" >> "$PIN_MUT"
  if [[ "$(static_pins "$PIN_MUT")" == "PINS_OK" ]]; then
    assert_eq "RED" "GREEN" "static pin row: '${mut}' is caught"
  else
    assert_eq "RED" "RED" "static pin row: '${mut}' is caught"
  fi
done
sed '0,/^case "\$-" in$/s//: early-command\ncase "$-" in/' "$PROBE" > "$PIN_MUT"
assert_contains "$(static_pins "$PIN_MUT")" "refusal-not-first" "static pin row: a command before the xtrace refusal is caught"

# ---------------------------------------------------------------------------------------------------------
# 5. Stub harness (curl, git, gh, doppler, sleep) — one python implementation, synthesized data only
# ---------------------------------------------------------------------------------------------------------
STUB_DIR="$TMP_ROOT/stubs"
STUB_BIN="$STUB_DIR/bin"
mkdir -p "$STUB_BIN"
cat > "$STUB_DIR/stub.py" <<'PY'
import base64, json, os, re, sys
from urllib.parse import urlparse, parse_qs

FORK, PARENT = "jikig-ai/mu1-fixture-fork", "jikig-ai/mu1-fixture"
PH, PB, FS, FB = ("a1" * 20, "b1" * 20, "c1" * 20, "d1" * 20)
DEFAULTS = {
    "fork_meta_code": 200, "fork_is_fork": True, "fork_parent": PARENT, "fork_visibility": "public",
    "fork_file_code": 200, "commits": None, "author_email": "noreply@soleur.ai", "committer_email": "noreply@soleur.ai",
    "pulls": [], "sha_in_parent": False, "mirror_rc": 0, "meta_code": {},
    "app_code": 200, "app_slug": "soleur-ci-fixture", "mint_code": 201, "mint_body": None,
    "rate_limit": 5000, "token_leg_limit": None, "anon_leg_limit": 60, "revoke_code": 204,
    "parent_path_reads": True, "override": {}, "git_junk": "auth",
}
S = dict(DEFAULTS)
if os.environ.get("STUB_SCENARIO"):
    S.update(json.load(open(os.environ["STUB_SCENARIO"])))
STATE = os.environ.get("STUB_STATE", "/nonexistent")
LOG = os.environ.get("STUB_LOG")
MINT, JOB = os.environ.get("STUB_MINT_TOKEN", ""), os.environ.get("STUB_JOB_TOKEN", "")

def env_flags():
    sec = any(os.environ.get(k) for k in ("FR_S2_GITHUB_APP_PRIVATE_KEY", "FR_S2_GITHUB_APP_ID", "FR_S2_MU1_FIXTURE_INSTALLATION_ID"))
    job = any(os.environ.get(k) for k in ("FR_S2_JOB_TOKEN", "GH_TOKEN", "GITHUB_TOKEN"))
    return f"secret_env={int(sec)}\tjob_env={int(job)}"

def log(*fields):
    if LOG:
        with open(LOG, "a") as fh:
            fh.write("\t".join(str(f) for f in fields) + "\t" + env_flags() + "\n")

def bump(key):
    p = os.path.join(STATE, "count-" + re.sub(r"[^A-Za-z0-9_.-]", "_", key))
    n = int(open(p).read()) + 1 if os.path.exists(p) else 1
    open(p, "w").write(str(n))
    return n

def target_of(repo, sha):
    if repo == FORK:
        return "fork"
    if sha in (PH, PB):
        return "parent_reachable"
    if sha in (FS, FB):
        return "parent"
    return "other"

def measured(shape, repo, sha, kind):
    """-> ('success'|'deny'|'custom', override dict)"""
    tgt = target_of(repo, sha)
    key = f"{shape}:{tgt}:{kind}"
    ov = S["override"].get(key, {})
    n = bump(key)
    if "fail_first" in ov and n <= ov["fail_first"]:
        return "deny", ov
    if "code" in ov or "git" in ov:
        return "custom", ov
    if tgt == "fork":
        ok = sha in (FS, FB)
    elif tgt == "parent_reachable":
        ok = repo == PARENT
    elif tgt == "parent":
        ok = bool(S["parent_path_reads"]) and not ov.get("deny")
    else:
        ok = False
    if ov.get("deny"):
        ok = False
    return ("success" if ok else "deny"), ov

# ------------------------------------------------------------------ curl
def curl(args):
    out = hdr = None; method = "GET"; url = None; cfg = False; data = None
    i = 0
    while i < len(args):
        a = args[i]
        if a in ("-o", "-D", "-w", "-X", "--data-binary", "-H", "--max-time", "--max-filesize", "--noproxy", "--config"):
            v = args[i + 1] if i + 1 < len(args) else ""
            if a == "-o": out = v
            elif a == "-D": hdr = v
            elif a == "-X": method = v
            elif a == "--data-binary": data = v
            elif a == "--config": cfg = (v == "-")
            i += 2; continue
        if a.startswith("https://"):
            url = a
        i += 1
    auth = None
    if cfg:
        m = re.search(r'header = "Authorization: Bearer ([^"]*)"', sys.stdin.read())
        auth = m.group(1) if m else None
    if auth is None: kind = "anon"
    elif auth == MINT: kind = "token"
    elif auth == JOB: kind = "job"
    elif auth.count(".") == 2: kind = "jwt"
    else: kind = "unknown"
    u = urlparse(url or "")
    log("curl", method, u.netloc + u.path + ("?" + u.query if u.query else ""), kind)
    code, headers, body = route(method, u, kind, data)
    if hdr:
        with open(hdr, "w") as fh:
            fh.write(f"HTTP/2 {code}\r\n" + "".join(f"{k}: {v}\r\n" for k, v in headers.items()) + "\r\n")
    if out and out != "/dev/null":
        with open(out, "wb") as fh:
            fh.write(body if isinstance(body, bytes) else json.dumps(body).encode())
    sys.stdout.write(str(code))
    return 0

def jres(code, body, headers):
    return code, headers, body

def route(method, u, kind, data):
    host, path, q = u.netloc, u.path, parse_qs(u.query)
    if host == "codeload.github.com":
        m = re.fullmatch(r"/([^/]+/[^/]+)/tar\.gz/([0-9a-f]{40})", path)
        res, ov = measured("codeload", m.group(1), m.group(2), kind)
        if res == "custom":
            return ov.get("code", 500), {}, ov.get("raw", "x").encode()
        if res == "success":
            return 200, {}, (b"<html>" if ov.get("non_gzip") else b"\x1f\x8b\x08\x00fake")
        return 404, {}, b"Not Found"
    limit = {"anon": S["anon_leg_limit"], "token": S["token_leg_limit"] or S["rate_limit"], "job": 1000, "jwt": 5000}.get(kind, 60)
    H = {"x-ratelimit-limit": str(limit), "x-ratelimit-remaining": "42"}
    mc = S["meta_code"]
    if path == "/app":
        if S["app_code"] != 200: return S["app_code"], H, {"message": "x"}
        return 200, H, {"slug": S["app_slug"]}
    if re.fullmatch(r"/app/installations/[0-9]+/access_tokens", path) and method == "POST":
        if S["mint_code"] != 201: return S["mint_code"], H, {"message": "x"}
        body = S["mint_body"] or {"token": MINT, "expires_at": "2026-12-17T01:00:00Z",
                                  "permissions": {"metadata": "read", "contents": "read"},
                                  "repositories": [{"full_name": PARENT, "name": "mu1-fixture"}]}
        if body.get("token") == "@MINT": body["token"] = MINT
        return 201, H, body
    if path == "/rate_limit":
        return 200, H, {"resources": {"core": {"limit": S["rate_limit"]}}}
    if path == "/installation/token" and method == "DELETE":
        return S["revoke_code"], H, b""
    if path == f"/repos/{FORK}":
        c = S["fork_meta_code"]
        if c != 200: return c, H, {"message": "Not Found"}
        return 200, H, {"fork": S["fork_is_fork"], "parent": {"full_name": S["fork_parent"]}, "visibility": S["fork_visibility"], "default_branch": "main"}
    if path == f"/repos/{FORK}/contents/fr-s2/fork-only.txt":
        c = S["fork_file_code"]
        return (c, H, {"message": "Not Found"}) if c != 200 else (200, H, {"sha": FB})
    if path == f"/repos/{FORK}/commits" and "path" in q:
        rows = S["commits"] if S["commits"] is not None else [{"sha": FS, "commit": {"author": {"email": S["author_email"]}, "committer": {"email": S["committer_email"]}}}]
        return mc.get("fork_commits", 200), H, rows
    if path == f"/repos/{PARENT}":
        return mc.get("parent", 200), H, {"default_branch": "main"}
    if path == f"/repos/{PARENT}/git/ref/heads/main":
        return 200, H, {"object": {"sha": PH}}
    if path == f"/repos/{PARENT}/git/trees/{PH}":
        return 200, H, {"tree": [{"type": "tree", "sha": "e1" * 20}, {"type": "blob", "sha": PB}]}
    if path == f"/repos/{PARENT}/pulls":
        return 200, H, S["pulls"]
    m = re.fullmatch(r"/repos/([^/]+/[^/]+)/(commits|git/blobs|tarball)/([0-9a-f]{40})", path)
    m2 = re.fullmatch(r"/repos/([^/]+/[^/]+)/compare/([0-9a-f]{40})\.\.\.([0-9a-f]{40})", path)
    if m or m2:
        if m:
            repo, what, sha = m.groups()
            shape = {"commits": "commit", "git/blobs": "blob", "tarball": "codeload"}[what]
        else:
            repo, base, sha = m2.groups(); shape = "compare"
        res, ov = measured(shape, repo, sha, kind)
        if "limit" in ov: H["x-ratelimit-limit"] = str(ov["limit"])
        if res == "custom":
            if ov.get("code") == 403: H["x-ratelimit-remaining"] = "0"
            return ov.get("code", 500), H, {"message": "x"}
        if res == "deny":
            if shape == "commit" and target_of(repo, sha) == "other": return 422, H, {"message": "No commit found"}
            return 404, H, {"message": "Not Found"}
        want = ("f0" * 20) if ov.get("sha_mismatch") else sha
        if shape == "codeload": return 302, H, b""
        if shape == "compare":
            return 200, H, {"base_commit": {"sha": base}, "commits": ([{"sha": want}] if sha != base else [])}
        return 200, H, {"sha": want}
    return 599, H, {"message": "stub: no route"}

# ------------------------------------------------------------------ git
def git(args):
    i, cdir, cfgs = 0, None, []
    while i < len(args) and args[i] in ("-c", "-C"):
        if args[i] == "-c": cfgs.append(args[i + 1])
        else: cdir = args[i + 1]
        i += 2
    sub, rest = (args[i], args[i + 1:]) if i < len(args) else ("", [])
    val = os.environ.get("GIT_CONFIG_VALUE_0", "")
    akind = "anon"
    if "GIT_CONFIG_COUNT" in os.environ:
        mm = re.match(r"AUTHORIZATION: basic (.*)", val)
        tok = base64.b64decode(mm.group(1)).decode().split(":", 1)[1] if mm else ""
        akind = "token" if tok == MINT else "junk"
    follow = int("http.followRedirects=false" in cfgs)
    nohelper = int("credential.helper=" in cfgs)
    url = rest[-2] if sub == "fetch" and len(rest) >= 2 else (rest[-2] if sub == "clone" and len(rest) >= 2 else "-")
    log("git", sub, url, akind, f"count_set={int('GIT_CONFIG_COUNT' in os.environ)}", f"nofollow={follow}", f"nohelper={nohelper}",
        f"nosystem={os.environ.get('GIT_CONFIG_NOSYSTEM', '')}", f"prompt={os.environ.get('GIT_TERMINAL_PROMPT', '')}")
    if sub == "init":
        os.makedirs(rest[-1], exist_ok=True); return 0
    if sub == "clone":
        dest = rest[-1]; os.makedirs(dest, exist_ok=True)
        refs = [PH] + ([FS] if S["sha_in_parent"] else [])
        open(os.path.join(dest, ".stub_refs"), "w").write("\n".join(refs) + "\n")
        return S["mirror_rc"]
    if sub == "rev-list":
        sys.stdout.write(open(os.path.join(cdir, ".stub_refs")).read()); return 0
    if sub == "rev-parse":
        sha = rest[-1].split("^")[0]
        have = os.path.join(cdir, ".stub_have")
        return 0 if os.path.exists(have) and sha in open(have).read().split() else 1
    if sub == "fetch":
        url, sha = rest[-2], rest[-1]
        repo = re.sub(r"^https://github\.com/|\.git$", "", url)
        if akind == "junk":
            if S["git_junk"] == "auth":
                sys.stderr.write("remote: Invalid username or token.\nfatal: Authentication failed for '" + url + "/'\n"); return 128
            akind = "anon"
        res, ov = measured("upload_pack", repo, sha, akind)
        if res == "custom":
            sys.stderr.write(ov.get("stderr", "fatal: unable to access: Could not resolve host\n")); return ov.get("git", 128)
        if res == "success":
            open(os.path.join(cdir, ".stub_have"), "a").write(sha + "\n"); return 0
        sys.stderr.write(f"fatal: remote error: upload-pack: not our ref {sha}\n"); return 128
    return 0

# ------------------------------------------------------------------ gh (stateful) and doppler
def gstate(name, default=None):
    p = os.path.join(STATE, "gh-" + name)
    return json.load(open(p)) if os.path.exists(p) else default

def gput(name, value):
    json.dump(value, open(os.path.join(STATE, "gh-" + name), "w"))

def gh(args):
    log("gh", *args)
    fork = gstate("fork", S.get("gh_fork"))
    if args[:2] == ["api", "user"]:
        print(json.dumps({"type": S.get("gh_user_type", "User")})); return 0
    if args[:1] == ["repo"] and args[1:2] == ["fork"]:
        gput("fork", {"fork": True, "parent": {"full_name": PARENT}, "visibility": "public", "default_branch": "main"}); return 0
    if args[:1] == ["secret"]:
        secrets = gstate("secrets", S.get("gh_secrets", []))
        if args[1] == "set":
            secrets = sorted(set(secrets) | {args[2]}); gput("secrets", secrets)
            with open(os.path.join(STATE, "gh-secret-values"), "a") as fh: fh.write(args[2] + "=" + sys.stdin.read().replace("\n", "\\n") + "\n")
            return 0
        if args[1] == "delete":
            if args[2] not in secrets:
                sys.stderr.write("HTTP 404: Not Found\n"); return 1
            secrets = [s for s in secrets if s != args[2]]; gput("secrets", secrets); return 0
        if args[1] == "list":
            print(json.dumps([{"name": s} for s in secrets])); return 0
    if args[:1] == ["api"]:
        if "-X" in args and args[args.index("-X") + 1] == "PUT":
            n = gstate("put_count", 0) + 1; gput("put_count", n)
            if n <= S.get("put_409_times", 0):
                sys.stderr.write("gh: Conflict (HTTP 409)\n"); return 1
            body = json.loads(sys.stdin.read())
            gput("file", {"content": body["content"], "author": body["author"]["email"], "committer": body["committer"]["email"]})
            print(json.dumps({"commit": {"sha": FS}})); return 0
        path = args[1]
        def nf():
            sys.stderr.write("gh: Not Found (HTTP 404)\n"); return 1
        if path.startswith(f"repos/{PARENT}/forks"):
            forks = list(S.get("gh_foreign_forks", []))
            if fork: forks.append({"full_name": FORK, "owner": {"login": "jikig-ai"}})
            print(json.dumps(forks)); return 0
        if path == f"repos/{FORK}":
            if not fork: return nf()
            print(json.dumps(fork)); return 0
        if path == f"repos/{FORK}/git/ref/heads/main":
            if not fork: return nf()
            print(json.dumps({"object": {"sha": "e2" * 20}})); return 0
        if path == f"repos/{FORK}/contents/fr-s2/fork-only.txt":
            f = gstate("file", S.get("gh_file"))
            if not f: return nf()
            print(json.dumps({"content": f["content"], "encoding": "base64", "sha": FB})); return 0
        if path.startswith(f"repos/{FORK}/commits?"):
            f = gstate("file", S.get("gh_file"))
            print(json.dumps([{"sha": FS, "commit": {"author": {"email": f["author"]}, "committer": {"email": f["committer"]}}}] if f else [])); return 0
        if path.startswith(f"repos/{PARENT}/pulls?"):
            print(json.dumps(S["pulls"])); return 0
        return nf()
    return 0

def doppler(args):
    log("doppler", *args)
    if args[:1] == ["me"]:
        return S.get("doppler_me_rc", 0)
    if args[:2] == ["secrets", "get"]:
        vals = S.get("doppler_values", {})
        if args[2] not in vals: return 1
        sys.stdout.write(vals[args[2]]); return 0
    return 1

tool = sys.argv[1]
rc = {"curl": curl, "git": git, "gh": gh, "doppler": doppler}[tool](sys.argv[2:])
sys.exit(rc)
PY
for tool in curl git gh doppler; do
  printf '#!/usr/bin/env bash\nexec python3 -I "%s" %s "$@"\n' "$STUB_DIR/stub.py" "$tool" > "$STUB_BIN/$tool"
  chmod +x "$STUB_BIN/$tool"
done
printf '#!/usr/bin/env bash\nprintf "sleep\\t%%s\\n" "$1" >> "${STUB_LOG:-/dev/null}"\nexit 0\n' > "$STUB_BIN/sleep"
chmod +x "$STUB_BIN/sleep"

# A real RSA key, generated here (synthesized fixture), in the Doppler `\n`-escaped form and the multi-line form.
KEY_FILE="$TMP_ROOT/app-key.pem"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$KEY_FILE" >/dev/null 2>&1
PEM_MULTI="$(cat "$KEY_FILE")"
PEM_ESCAPED="$(awk '{printf "%s\\n", $0}' "$KEY_FILE")"
PEM_CANARY_LINE="$(sed -n 2p "$KEY_FILE")"
assert_contains "$PEM_MULTI" "PRIVATE KEY-----" "fixture: a synthesized RSA key was generated"

ALL_OUT="$TMP_ROOT/all-output.txt"
: > "$ALL_OUT"
SCEN_COUNT=0
CASE=""
RC=0
OUT=""

# run_probe NAME SUBCMD SCENARIO_JSON [NAME=VALUE ...] — run scripts/fr-s2-probe.sh against the stubs.
run_probe() {
  local name="$1" sub="$2" scen="$3"
  shift 3
  CASE="$TMP_ROOT/probe-$name"
  assert_fixture_dir "$CASE"
  mkdir -p "$CASE/runner_temp" "$CASE/state"
  [[ -f "$CASE/scenario.json" ]] || printf '%s\n' "$scen" > "$CASE/scenario.json"
  RC=0
  env -u RUNNER_DEBUG -u GH_TOKEN -u GITHUB_TOKEN -u FR_S2_TEST_DEADLINE_S \
    PATH="$STUB_BIN:$PATH" GITHUB_ACTIONS=false RUNNER_TEMP="$CASE/runner_temp" \
    STUB_SCENARIO="$CASE/scenario.json" STUB_STATE="$CASE/state" STUB_LOG="$CASE/calls.log" \
    STUB_MINT_TOKEN="$CANARY_TOKEN" STUB_JOB_TOKEN="$JOB_CANARY" \
    FR_S2_GITHUB_APP_ID="5""314874" FR_S2_MU1_FIXTURE_INSTALLATION_ID="1""71340294" \
    FR_S2_GITHUB_APP_PRIVATE_KEY="$PEM_ESCAPED" FR_S2_JOB_TOKEN="$JOB_CANARY" GH_TOKEN="$JOB_CANARY" \
    "$@" bash "$PROBE" "$sub" >"$CASE/out.$sub" 2>"$CASE/err.$sub" || RC=$?
  OUT="$(cat "$CASE/out.$sub" "$CASE/err.$sub")"
  SCEN_COUNT=$((SCEN_COUNT + 1))
  cat "$CASE/out.$sub" "$CASE/err.$sub" >> "$ALL_OUT"
}

calls() { [[ -f "$CASE/calls.log" ]] && cat "$CASE/calls.log" || true; }
count_calls() { calls | grep -cE "$1" || true; }

# ---- Stage 1: setup guards ----------------------------------------------------------------------------------
run_probe empty-pem measure '{}' FR_S2_GITHUB_APP_PRIVATE_KEY=
assert_eq "1" "$RC" "empty PEM exits 1"
assert_contains "$OUT" "FR_S2 setup=credential_missing" "empty PEM -> setup=credential_missing"
assert_eq "0" "$(count_calls '^(curl|git)')" "empty PEM -> zero network calls"

run_probe no-begin measure '{}' FR_S2_GITHUB_APP_PRIVATE_KEY="not-a-pem-value"
assert_contains "$OUT" "FR_S2 setup=credential_malformed" "PEM without BEGIN -> credential_malformed"
assert_eq "1" "$RC" "malformed PEM exits 1"

# Built from parts so no contiguous PEM armor sits in source (secret scanners, cq-test-fixtures-synthesized-only).
GARBAGE_PEM="-----BEGIN RSA ""PRIVATE KEY-----\nAAAAnotakey\n-----END RSA ""PRIVATE KEY-----"
run_probe garbage-pem measure '{}' FR_S2_GITHUB_APP_PRIVATE_KEY="$GARBAGE_PEM"
assert_contains "$OUT" "FR_S2 setup=credential_malformed" "unparseable PEM (real openssl -check -noout) -> credential_malformed"
assert_eq "0" "$(count_calls '^curl')" "malformed PEM -> zero curl calls"

run_probe bad-id measure '{}' FR_S2_GITHUB_APP_ID="12x"
assert_contains "$OUT" "FR_S2 setup=credential_malformed" "non-numeric app id -> credential_malformed"

run_probe no-job-token measure '{}' FR_S2_JOB_TOKEN=
assert_contains "$OUT" "FR_S2 setup=credential_missing" "absent job token -> credential_missing"

for mode in xtrace debug; do
  CASE="$TMP_ROOT/refuse-$mode"
  assert_fixture_dir "$CASE"
  mkdir -p "$CASE"
  RC=0
  if [[ "$mode" == xtrace ]]; then
    env PATH="$STUB_BIN:$PATH" RUNNER_TEMP="$CASE" STUB_LOG="$CASE/calls.log" FR_S2_GITHUB_APP_PRIVATE_KEY="$PEM_ESCAPED" \
      bash -x "$PROBE" measure >"$CASE/out" 2>"$CASE/err" || RC=$?
  else
    env PATH="$STUB_BIN:$PATH" RUNNER_TEMP="$CASE" STUB_LOG="$CASE/calls.log" RUNNER_DEBUG=1 FR_S2_GITHUB_APP_PRIVATE_KEY="$PEM_ESCAPED" \
      bash "$PROBE" measure >"$CASE/out" 2>"$CASE/err" || RC=$?
  fi
  assert_eq "78" "$RC" "probe refuses under ${mode} with exit 78"
  assert_file_not_exists "$CASE/calls.log" "probe ${mode} refusal runs before any call"
  cat "$CASE/out" "$CASE/err" >> "$ALL_OUT"; SCEN_COUNT=$((SCEN_COUNT + 1))
  RC=0
  if [[ "$mode" == xtrace ]]; then
    env PATH="$STUB_BIN:$PATH" STUB_LOG="$CASE/calls.log" bash -x "$BOOTSTRAP" all >"$CASE/bout" 2>"$CASE/berr" || RC=$?
  else
    env PATH="$STUB_BIN:$PATH" STUB_LOG="$CASE/calls.log" RUNNER_DEBUG=1 bash "$BOOTSTRAP" all >"$CASE/bout" 2>"$CASE/berr" || RC=$?
  fi
  assert_eq "78" "$RC" "bootstrap refuses under ${mode} with exit 78"
  assert_file_not_exists "$CASE/calls.log" "bootstrap ${mode} refusal runs before any call"
done

# ---- Stage 2: fixture drift ---------------------------------------------------------------------------------
drift_case() { # <name> <scenario json> <reason>
  run_probe "drift-$1" measure "$2"
  assert_eq "1" "$RC" "fixture drift ${3} exits 1"
  assert_contains "$OUT" "FR_S2 setup=fixture_drift reason=${3} fix=scripts/fr-s2-fixture-bootstrap.sh" "fixture drift -> reason=${3}, names the bootstrap"
  assert_eq "0" "$(count_calls 'access_tokens')" "fixture drift ${3} -> no mint"
}
drift_case missing '{"fork_meta_code":404}' fork_missing
drift_case private '{"fork_visibility":"private"}' fork_private
drift_case parent '{"fork_parent":"someone/else"}' wrong_parent
drift_case notfork '{"fork_is_fork":false}' wrong_parent
drift_case file '{"fork_file_code":404}' file_missing
drift_case author '{"author_email":"someone@example.invalid"}' wrong_author
drift_case committer '{"committer_email":"someone@example.invalid"}' wrong_author
drift_case insparent '{"sha_in_parent":true}' sha_in_parent
drift_case pr '{"pulls":[{"number":1}]}' pr_from_fork
run_probe drift-mirror measure '{"mirror_rc":128}'
assert_contains "$OUT" "FR_S2 setup=fixture_unreadable stage=parent_mirror" "an unreadable parent mirror is fixture_unreadable, never a pass"

run_probe fork-sha-oldest measure '{"commits":[{"sha":"'"$(printf 'e3%.0s' {1..20})"'","commit":{"author":{"email":"noreply@soleur.ai"},"committer":{"email":"noreply@soleur.ai"}}},{"sha":"'"$FS"'","commit":{"author":{"email":"noreply@soleur.ai"},"committer":{"email":"noreply@soleur.ai"}}}]}'
assert_eq "0" "$(count_calls "mu1-fixture/commits/$(printf 'e3%.0s' {1..20})")" "a later fork commit is never measured as the fork-only SHA"
assert_eq "true" "$([[ "$(count_calls "mu1-fixture/commits/${FS}")" -ge 2 ]] && echo true || echo false)" "the oldest commits?path= entry is the measured SHA"
assert_eq "0" "$(calls | grep -E '^curl' | grep -vcE $'\t(job|anon|jwt|token)\t' || true)" "every curl call carries a recognized credential kind"
assert_eq "0" "$(calls | grep -E '^curl' | grep -E 'mu1-fixture-fork$|contents/fr-s2|commits\?path|/pulls' | grep -vcE $'\tjob\t' || true)" "fixture metadata reads use the job token"

# ---- Stage 3: mint (Guard 4) -----------------------------------------------------------------------------
run_probe wrong-app measure '{"app_slug":"some-other-app"}'
assert_contains "$OUT" "FR_S2 mint=wrong_app" "GET /app slug mismatch -> mint=wrong_app"
assert_eq "0" "$(count_calls 'access_tokens')" "wrong app -> no access_tokens POST"

run_probe unauthorized measure '{"mint_code":401}'
assert_contains "$OUT" "FR_S2 mint=unauthorized" "401 on mint -> mint=unauthorized"
assert_eq "1" "$RC" "mint=unauthorized exits 1"
run_probe unauthorized revoke '{}'
assert_contains "$OUT" "FR_S2 revoke=skipped" "no token file -> revoke=skipped"
assert_eq "0" "$RC" "revoke=skipped exits 0"

scope_case() { # <name> <mint_body json> <want: RED|GREEN>
  run_probe "scope-$1" measure '{"mint_body":'"$2"'}'
  if [[ "$3" == RED ]]; then
    assert_contains "$OUT" "FR_S2 mint=scope_mismatch" "Guard 4 ${1}: scope_mismatch"
    assert_eq "0" "$(grep -c 'FR_S2 read=' <<<"$OUT" || true)" "Guard 4 ${1}: no read= line"
    assert_eq "0" "$(count_calls '(/commits/|/compare/|/git/blobs/|/tarball/|codeload)')" "Guard 4 ${1}: no fork-object read call"
    assert_file_exists "$CASE/runner_temp/fr-s2/token" "Guard 4 ${1}: token file left for the always() revoke"
  else
    assert_eq "0" "$(grep -c 'mint=scope_mismatch' <<<"$OUT" || true)" "Guard 4 ${1}: exact scope passes"
  fi
}
scope_case write '{"token":"@MINT","expires_at":"2026-12-17T01:00:00Z","permissions":{"contents":"write","metadata":"read"},"repositories":[{"full_name":"jikig-ai/mu1-fixture"}]}' RED
scope_case tworepos '{"token":"@MINT","expires_at":"2026-12-17T01:00:00Z","permissions":{"contents":"read","metadata":"read"},"repositories":[{"full_name":"jikig-ai/mu1-fixture"},{"full_name":"jikig-ai/other"}]}' RED
scope_case norepos '{"token":"@MINT","expires_at":"2026-12-17T01:00:00Z","permissions":{"contents":"read","metadata":"read"}}' RED
scope_case reordered '{"repositories":[{"name":"mu1-fixture","full_name":"jikig-ai/mu1-fixture"}],"permissions":{"metadata":"read","contents":"read"},"expires_at":"2026-12-17T01:00:00Z","token":"@MINT"}' GREEN
CASE="$TMP_ROOT/probe-scope-write"
tok_mode="$(stat -c '%a' "$CASE/runner_temp/fr-s2/token" 2>/dev/null || echo none)"
dir_mode="$(stat -c '%a' "$CASE/runner_temp/fr-s2" 2>/dev/null || echo none)"
assert_eq "600" "$tok_mode" "token file is mode 0600"
assert_eq "700" "$dir_mode" "token dir is mode 0700"
assert_eq "$CANARY_TOKEN" "$(cat "$CASE/runner_temp/fr-s2/token")" "token file holds exactly the minted token (no partial write)"
assert_eq "0" "$(find "$CASE/runner_temp/fr-s2" -name '.token.*' | wc -l | tr -d ' ')" "no temp token file left behind"
assert_eq "0" "$(find "$CASE/runner_temp/fr-s2" -name '.pem.*' -o -name 'mint.json' | wc -l | tr -d ' ')" "PEM file and mint response are wiped"
run_probe scope-write revoke '{}'
assert_contains "$OUT" "FR_S2 revoke=ok" "scope_mismatch run: the always() revoke prints revoke=ok"
assert_file_not_exists "$CASE/runner_temp/fr-s2/token" "revoke shreds the token file"

# ---- Stages 4-6: measurement -----------------------------------------------------------------------------
run_probe clean measure '{}'
assert_eq "0" "$RC" "clean public pair (all reads succeed both ways) exits 0"
assert_contains "$OUT" "FR_S2 verdict=no_token_delta scope=public_pair discharged=false" "clean -> verdict=no_token_delta, discharged=false"
for shape in commit compare blob codeload upload_pack; do
  assert_contains "$OUT" "FR_S2 shape=${shape} verdict=no_token_delta wiring=ok" "clean -> shape ${shape} no_token_delta, wiring ok"
done
assert_contains "$OUT" "FR_S2 read=commit target=parent auth=token http=200" "read line vocabulary (token leg)"
assert_contains "$OUT" "FR_S2 read=codeload target=parent auth=token http=302" "codeload token leg: 302 counts as reachable, Location never printed"
assert_contains "$OUT" "FR_S2 read=upload_pack target=parent auth=anon git=0:ok" "upload_pack anon leg vocabulary"
assert_contains "$OUT" "FR_S2 read=upload_pack target=parent_reachable auth=junk git=128:auth" "upload_pack wiring proof: junk extraheader -> auth class"
assert_contains "$OUT" "FR_S2 read=commit target=out_of_network auth=token http=422" "control iv: out-of-network SHA denied (422 in the commit allowlist)"
assert_eq "0" "$(grep -c 'control=' <<<"$OUT" || true)" "clean -> no control failed"
mask_line="$(grep -n "^::add-mask::${CANARY_TOKEN}\$" "$CASE/out.measure" | head -1 | cut -d: -f1)" || mask_line=""
first_read="$(grep -n '^FR_S2 read=' "$CASE/out.measure" | head -1 | cut -d: -f1)" || first_read=""
assert_eq "true" "$([[ -n "$mask_line" && -n "$first_read" && "$mask_line" -lt "$first_read" ]] && echo true || echo false)" "token ::add-mask:: precedes the first read line"
basic="$(printf 'x-access-token:%s' "$CANARY_TOKEN" | base64 -w 0)"
assert_eq "1" "$(grep -cxF "::add-mask::${basic}" "$CASE/out.measure" || true)" "derived git Basic value is masked"
assert_eq "0" "$(calls | grep -c 'secret_env=1' || true)" "no stub call inherited an FR_S2_* secret env var"
assert_eq "0" "$(calls | grep -E $'\t(token|jwt)\t' | grep -c 'job_env=1' || true)" "no mint or measured call inherited FR_S2_JOB_TOKEN/GH_TOKEN/GITHUB_TOKEN"
assert_eq "0" "$(calls | grep -E '^git'$'\t''fetch' | grep $'\tanon\t' | grep -c 'count_set=1' || true)" "anon git legs run with GIT_CONFIG_COUNT unset"
assert_eq "0" "$(calls | grep -E '^git' | grep -vc 'nofollow=1' || true)" "every git call carries http.followRedirects=false"
assert_eq "0" "$(calls | grep -E '^git' | grep -vcE 'nohelper=1.*nosystem=1.*prompt=0' || true)" "every git call is hermetic (no helper, no system config, no prompt)"
assert_eq "true" "$([[ "$(count_calls $'^git\tfetch\t.*\ttoken\t')" -ge 3 ]] && echo true || echo false)" "token git legs carry the extraheader (count_set) path"
run_probe clean revoke '{}'
assert_contains "$OUT" "FR_S2 revoke=ok" "clean -> revoke=ok"
assert_eq "0" "$RC" "revoke=ok exits 0"
assert_eq "1" "$(count_calls $'^curl\tDELETE\tapi.github.com/installation/token\ttoken')" "revoke sends DELETE /installation/token with the minted token"

run_probe token-delta measure '{"override":{"blob:parent:anon":{"deny":true}}}'
assert_eq "2" "$RC" "token_delta exits 2 (never green)"
assert_contains "$OUT" "FR_S2 shape=blob verdict=token_delta wiring=ok" "token 200 + anon 404 on blob -> token_delta"
assert_contains "$OUT" "FR_S2 verdict=token_delta scope=public_pair discharged=false" "run verdict token_delta"
assert_eq "3" "$(count_calls $'mu1-fixture/git/blobs/'"$FB"$'\tanon')" "a parent-path deny is retried: exactly 3 attempts"

run_probe anon-403 measure '{"override":{"commit:parent:anon":{"code":403}}}'
assert_eq "1" "$RC" "anon 403 (rate limited) exits 1"
assert_contains "$OUT" "FR_S2 shape=commit verdict=inconclusive" "anon 403 -> commit inconclusive, never token_delta"
assert_contains "$OUT" "FR_S2 verdict=inconclusive scope=public_pair discharged=false" "anon 403 -> run inconclusive"

run_probe deny-success measure '{"override":{"compare:parent:token":{"deny":true}}}'
assert_contains "$OUT" "FR_S2 shape=compare verdict=inconclusive" "token deny + anon success -> inconclusive (broken wiring)"
assert_eq "1" "$RC" "deny->success exits 1"

run_probe ctl-ii measure '{"override":{"commit:parent_reachable:token":{"code":404}}}'
assert_contains "$OUT" "FR_S2 control=ii shape=commit failed" "control ii (parent_reachable, token) failure is named"
assert_contains "$OUT" "FR_S2 shape=commit verdict=inconclusive" "control ii failure -> shape inconclusive, never not_readable"
run_probe ctl-i measure '{"override":{"blob:fork:anon":{"code":500}}}'
assert_contains "$OUT" "FR_S2 control=i shape=blob failed" "control i (fork, anon) failure is named"
run_probe ctl-iii measure '{"override":{"codeload:other:token":{"code":500}}}'
assert_contains "$OUT" "FR_S2 control=iii shape=codeload failed" "control iii (nonexistent) failure is named"
assert_contains "$OUT" "FR_S2 control=iv shape=codeload failed" "control iv (out of network) failure is named"

run_probe dropped-token measure '{"token_leg_limit":60}'
assert_contains "$OUT" "FR_S2 shape=commit verdict=inconclusive wiring=unproven" "token leg x-ratelimit-limit 60 (token dropped) -> wiring=unproven, inconclusive"
assert_eq "1" "$RC" "unproven REST wiring exits 1"
run_probe job-token-limit measure '{"token_leg_limit":1000}'
assert_contains "$OUT" "FR_S2 shape=blob verdict=inconclusive wiring=unproven" "token leg limit 1000 != minted /rate_limit 5000 -> unproven (job token cannot pass)"
run_probe anon-authed measure '{"anon_leg_limit":5000}'
assert_contains "$OUT" "FR_S2 shape=compare verdict=inconclusive wiring=unproven" "anon leg limit != 60 -> unproven"

run_probe sha-mismatch measure '{"override":{"commit:parent:token":{"sha_mismatch":true}}}'
assert_contains "$OUT" "FR_S2 shape=commit verdict=inconclusive" "REST 200 whose .sha differs is not success"
run_probe non-gzip measure '{"override":{"codeload:parent:anon":{"non_gzip":true}}}'
assert_contains "$OUT" "FR_S2 shape=codeload verdict=inconclusive" "codeload 200 without gzip magic is not success"
run_probe git-unverified measure '{"override":{"upload_pack:parent:token":{"git":0,"stderr":""}}}'
assert_contains "$OUT" "FR_S2 read=upload_pack target=parent auth=token git=0:unverified" "git rc 0 without the object present is not success"

run_probe retry-then-ok measure '{"override":{"commit:parent:anon":{"fail_first":1}}}'
assert_contains "$OUT" "FR_S2 shape=commit verdict=no_token_delta" "deny then success on retry -> recorded as success"
assert_eq "2" "$(count_calls $'mu1-fixture/commits/'"$FS"$'\tanon')" "retry stops at the first success (2 attempts)"
assert_eq "1" "$(calls | grep -c $'^sleep\t10' || true)" "one 10 s backoff between attempts"

run_probe not-readable measure '{"parent_path_reads":false}'
assert_eq "0" "$RC" "not_readable exits 0"
assert_contains "$OUT" "FR_S2 verdict=not_readable scope=public_pair discharged=false" "all parent-path reads denied -> not_readable"
assert_contains "$OUT" "FR_S2 read=upload_pack target=parent auth=token git=128:not_our_ref" "git deny class not_our_ref"
assert_eq "true" "$([[ "$(calls | grep -c $'^sleep\t' || true)" -le 12 ]] && echo true || echo false)" "retry budget: at most 120 s of backoff (12 x 10 s)"

run_probe junk-ignored measure '{"git_junk":"ignored"}'
assert_contains "$OUT" "FR_S2 shape=upload_pack verdict=inconclusive wiring=unproven" "junk extraheader not refused -> upload_pack reported inconclusive/unproven"
assert_contains "$OUT" "FR_S2 verdict=no_token_delta scope=public_pair discharged=false" "unproven upload_pack is EXCLUDED from the run verdict"
assert_eq "0" "$RC" "excluded upload_pack does not force exit 1"

run_probe deadline measure '{}' FR_S2_TEST_DEADLINE_S=0
assert_contains "$OUT" "FR_S2 read=commit target=fork auth=anon skipped=deadline" "deadline passed -> legs are not started"
assert_contains "$OUT" "FR_S2 verdict=inconclusive scope=public_pair discharged=false" "deadline -> run inconclusive"
assert_eq "0" "$(count_calls '(/commits/|/compare/|/git/blobs/|/tarball/|codeload|fetch)')" "deadline -> zero measured calls"
run_probe deadline-gha measure '{}' FR_S2_TEST_DEADLINE_S=0 GITHUB_ACTIONS=true
assert_eq "0" "$(grep -c 'skipped=deadline' <<<"$OUT" || true)" "the deadline test seam is disabled under GITHUB_ACTIONS=true"

run_probe revoke-fail measure '{"mint_body":{"token":"@MINT","expires_at":"2026-12-17T01:00:00Z","permissions":{"contents":"write","metadata":"read"},"repositories":[{"full_name":"jikig-ai/mu1-fixture"}]}}'
printf '%s\n' '{"revoke_code":500}' > "$CASE/scenario.json"
run_probe revoke-fail revoke '{}'
assert_eq "1" "$RC" "revoke=failed exits 1"
assert_contains "$OUT" "FR_S2 revoke=failed http=500 expires_at=2026-12-17T01:00:00Z" "revoke=failed prints the non-secret expires_at"
assert_file_not_exists "$CASE/runner_temp/fr-s2/token" "token file shredded even when revoke fails"

run_probe multiline-pem measure '{}' FR_S2_GITHUB_APP_PRIVATE_KEY="$PEM_MULTI"
assert_eq "0" "$RC" "a multi-line (non-escaped) PEM also mints"

# ---- Unit rows: verdict table and precedence (the script sourced, functions only) -------------------------
unit_out="$(env -u RUNNER_DEBUG bash -c '
  set -uo pipefail
  source "$1" >/dev/null 2>&1 || { echo SOURCE_FAILED; exit 0; }
  sv() { fr_s2_shape_verdict "$@"; printf "%s\n" "$REPLY"; }
  sv 0 ok success success; sv 0 ok success deny; sv 0 ok deny success; sv 0 ok deny deny
  sv 1 ok success success; sv 0 unproven success deny; sv 0 ok inconclusive success; sv 0 ok success inconclusive
  rd() { fr_s2_reduce "$@"; printf "%s\n" "$REDUCED"; }
  rd no_token_delta not_readable token_delta inconclusive; rd no_token_delta not_readable inconclusive
  rd no_token_delta not_readable; rd no_token_delta no_token_delta; rd
' _ "$PROBE" 2>&1)" || true
assert_eq "no_token_delta
token_delta
inconclusive
not_readable
inconclusive
inconclusive
inconclusive
inconclusive
token_delta
inconclusive
not_readable
no_token_delta
inconclusive" "$unit_out" "verdict table (8 rows) and run precedence token_delta > inconclusive > not_readable > no_token_delta; empty -> inconclusive"

# ---- Real-git fork-only proof (CTO D4: the absence half; full mirror + rev-list --all) -----------------------
GITW="$TMP_ROOT/realgit"
assert_fixture_dir "$GITW"
mkdir -p "$GITW/home"
rgit() { env -u GIT_DIR -u GIT_WORK_TREE HOME="$GITW/home" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
  GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid GIT_COMMITTER_NAME=fixture \
  GIT_COMMITTER_EMAIL=fixture@example.invalid git -c commit.gpgsign=false -c init.defaultBranch=main "$@"; }
rgit init -q "$GITW/parent"
assert_fixture_dir "$GITW/parent"
printf 'parent\n' > "$GITW/parent/a.txt"
rgit -C "$GITW/parent" add a.txt
rgit -C "$GITW/parent" commit -q -m parent
rgit -C "$GITW/parent" config uploadpack.allowAnySHA1InWant true
rgit clone -q "$GITW/parent" "$GITW/fork"
assert_fixture_dir "$GITW/fork"
printf 'fork only\n' > "$GITW/fork/b.txt"
rgit -C "$GITW/fork" add b.txt
rgit -C "$GITW/fork" commit -q -m fork-only
FORK_ONLY_SHA="$(rgit -C "$GITW/fork" rev-parse HEAD)"
PARENT_SHA="$(rgit -C "$GITW/parent" rev-parse HEAD)"
mirror_rc() { # <url> <sha> -> prints the function's return code
  env -u RUNNER_DEBUG bash -c 'source "$1" >/dev/null 2>&1 || exit 99; STATE_DIR="$2"; mkdir -p "$STATE_DIR"; rc=0
    fr_s2_sha_absent_from_mirror "$3" "$4" || rc=$?; printf "%s" "$rc"' _ "$PROBE" "$GITW/state-$RANDOM" "$1" "$2"
}
assert_eq "0" "$(mirror_rc "file://$GITW/parent" "$FORK_ONLY_SHA")" "real git: a fork-only commit is ABSENT from the parent's full mirror"
assert_eq "1" "$(mirror_rc "file://$GITW/parent" "$PARENT_SHA")" "real git: a parent commit is PRESENT (control, non-vacuous)"
rgit -C "$GITW/fork" push -q "$GITW/parent" "HEAD:refs/pull/1/head" >/dev/null 2>&1
assert_eq "1" "$(mirror_rc "file://$GITW/parent" "$FORK_ONLY_SHA")" "real git: a SHA reachable only from refs/pull/* is PRESENT (full mirror includes PR refs)"
assert_eq "3" "$(mirror_rc "file://$GITW/no-such-repo" "$FORK_ONLY_SHA")" "real git: an unreadable parent is rc 3, never 'absent'"

# ---------------------------------------------------------------------------------------------------------
# 7. Bootstrap (stateful gh stub)
# ---------------------------------------------------------------------------------------------------------
run_boot() { # NAME SUBCMD SCENARIO_JSON
  CASE="$TMP_ROOT/boot-$1"
  assert_fixture_dir "$CASE"
  mkdir -p "$CASE/state" "$CASE/tmp"
  [[ -f "$CASE/scenario.json" ]] || printf '%s\n' "$3" > "$CASE/scenario.json"
  RC=0
  env -u RUNNER_DEBUG PATH="$STUB_BIN:$PATH" TMPDIR="$CASE/tmp" STUB_SCENARIO="$CASE/scenario.json" \
    STUB_STATE="$CASE/state" STUB_LOG="$CASE/calls.log" STUB_MINT_TOKEN="$CANARY_TOKEN" \
    bash "$BOOTSTRAP" "$2" >"$CASE/out.$2" 2>"$CASE/err.$2" || RC=$?
  OUT="$(cat "$CASE/out.$2" "$CASE/err.$2")"
  SCEN_COUNT=$((SCEN_COUNT + 1))
  cat "$CASE/out.$2" "$CASE/err.$2" >> "$ALL_OUT"
}
MUTATING=$'^gh\t(repo\tfork|api\t-X\tPUT|secret\tset|secret\tdelete|repo\tdelete)'
DOPPLER_VALUES='{"doppler_values":{"GITHUB_APP_ID":"'"$DOPPLER_ID_CANARY"'","MU1_FIXTURE_INSTALLATION_ID":"'"$DOPPLER_INST_CANARY"'","GITHUB_APP_PRIVATE_KEY":"'"$PEM_ESCAPED"'"}}'

run_boot fresh fork '{}'
assert_eq "0" "$RC" "bootstrap fork on a fresh org exits 0"
assert_contains "$OUT" "FR_S2_BOOTSTRAP fork=created sha_absent_from_parent=true author=constant" "fork created, SHA absent from parent, constant author"
assert_eq "1" "$(count_calls $'^gh\trepo\tfork\tjikig-ai/mu1-fixture\t--org\tjikig-ai\t--fork-name\tmu1-fixture-fork\t--clone=false')" "gh repo fork into jikig-ai as mu1-fixture-fork, no clone"
assert_eq "1" "$(count_calls $'^gh\tapi\t-X\tPUT\trepos/jikig-ai/mu1-fixture-fork/contents/fr-s2/fork-only.txt')" "one PUT of the fork-only file, on the fork"
assert_eq "0" "$(calls | grep -E "$MUTATING" | grep -c 'repos/jikig-ai/mu1-fixture/' || true)" "bootstrap never writes to the parent"
put_file="$(cat "$CASE/state/gh-file")"
assert_contains "$put_file" '"author": "noreply@soleur.ai", "committer": "noreply@soleur.ai"' "fork commit author AND committer are the non-personal constant"
assert_eq "1" "$(count_calls $'^git\tclone\thttps://github.com/jikig-ai/mu1-fixture.git\tanon')" "bootstrap verifies absence over an anonymous full mirror"
run_boot fresh fork '{}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP fork=exists sha_absent_from_parent=true author=constant" "second run: fork=exists"
second_start="$(calls | grep -n $'^gh\tapi\tuser' | sed -n 2p | cut -d: -f1)" || second_start=""
assert_eq "true" "$([[ -n "$second_start" ]] && echo true || echo false)" "the second run was logged"
assert_eq "0" "$(calls | tail -n "+${second_start:-1}" | grep -cE "$MUTATING" || true)" "second run makes ZERO mutating gh calls"
assert_eq "2" "$(calls | grep -cE "$MUTATING" || true)" "the first run made exactly two mutating calls (fork + PUT)"

run_boot conflict fork '{"put_409_times":1}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP fork=created" "a 409 on the content PUT is retried once"
assert_eq "2" "$(count_calls $'^gh\tapi\t-X\tPUT')" "exactly one retry after 409"

FIXTURE_B64="$(printf 'FR-S2 fork-only fixture: synthetic, Jikigai-authored, no personal data.\nThis file exists only in jikig-ai/mu1-fixture-fork (scripts/fr-s2-fixture-bootstrap.sh).\nIt must never be merged into jikig-ai/mu1-fixture.\nnonce: 0123456789abcdef\n' | base64 -w 0)"
FORK_JSON='{"fork":true,"parent":{"full_name":"jikig-ai/mu1-fixture"},"visibility":"public","default_branch":"main"}'
run_boot nonce fork '{"gh_fork":'"$FORK_JSON"',"gh_file":{"content":"'"$FIXTURE_B64"'","author":"noreply@soleur.ai","committer":"noreply@soleur.ai"}}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP fork=exists" "existing fixture with a different nonce is accepted by pattern"
assert_eq "0" "$(calls | grep -cE "$MUTATING" || true)" "nonce-pattern re-run makes zero mutating calls"

run_boot unexpected fork '{"gh_fork":'"$FORK_JSON"',"gh_file":{"content":"'"$(printf 'something else\n' | base64 -w 0)"'","author":"noreply@soleur.ai","committer":"noreply@soleur.ai"}}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP fork=unexpected_file" "a foreign fork-only file fails closed, never overwritten"
assert_eq "0" "$(calls | grep -cE "$MUTATING" || true)" "unexpected_file makes zero mutating calls"
run_boot foreign fork '{"gh_foreign_forks":[{"full_name":"jikig-ai/mu1-fixture-old","owner":{"login":"jikig-ai"}}]}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP fork=foreign_fork_exists" "another jikig-ai fork under a different name aborts"
run_boot taken fork '{"gh_fork":{"fork":false,"visibility":"public","default_branch":"main"}}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP fork=name_taken" "a non-fork repo named mu1-fixture-fork aborts"
run_boot wrongauthor fork '{"gh_fork":'"$FORK_JSON"',"gh_file":{"content":"'"$FIXTURE_B64"'","author":"someone@example.invalid","committer":"noreply@soleur.ai"}}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP fork=wrong_author" "fork commit identity is verified via the commits API"
run_boot boot-inparent fork '{"sha_in_parent":true}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP fork=sha_in_parent" "bootstrap fails closed when the SHA is in the parent mirror"
run_boot app-session fork '{"gh_user_type":"Bot"}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP setup=not_user_session" "a non-User gh session is refused"
assert_eq "0" "$(calls | grep -cE "$MUTATING" || true)" "non-User session makes zero mutating calls"
run_boot no-doppler fork '{"doppler_me_rc":1}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP setup=doppler_session_unavailable" "doppler me failing is refused"

run_boot relay relay "$DOPPLER_VALUES"
assert_eq "0" "$RC" "relay exits 0"
assert_contains "$OUT" "FR_S2_BOOTSTRAP relay=ok names=3" "relay ends with exactly three names"
assert_eq "3" "$(count_calls $'^gh\tsecret\tset\tFR_S2_[A-Z0-9_]+\t--env\tfr-s2-probe\t--repo\tjikig-ai/soleur')" "three gh secret set calls, environment-scoped"
argv_log="$(calls)"
leak=0
for v in "$DOPPLER_ID_CANARY" "$DOPPLER_INST_CANARY" "$PEM_CANARY_LINE"; do
  [[ "$argv_log" == *"$v"* ]] && leak=1
done
assert_eq "0" "$leak" "relay: no secret value appears on any gh/doppler argv"
assert_contains "$(cat "$CASE/state/gh-secret-values")" "FR_S2_MU1_FIXTURE_INSTALLATION_ID=${DOPPLER_INST_CANARY}" "relay: the value reached gh on stdin"
assert_contains "$(cat "$CASE/state/gh-secret-values")" "FR_S2_GITHUB_APP_PRIVATE_KEY=-----BEGIN" "relay: the PEM reached gh on stdin"
run_boot relay-empty relay '{"doppler_values":{"GITHUB_APP_ID":"'"$DOPPLER_ID_CANARY"'","MU1_FIXTURE_INSTALLATION_ID":"","GITHUB_APP_PRIVATE_KEY":"'"$PEM_ESCAPED"'"}}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP relay=invalid name=FR_S2_MU1_FIXTURE_INSTALLATION_ID reason=empty" "relay: an empty value is refused"
assert_eq "0" "$(count_calls $'^gh\tsecret\tset')" "relay validates ALL values before ANY write (zero gh secret set)"
run_boot relay-notpem relay '{"doppler_values":{"GITHUB_APP_ID":"'"$DOPPLER_ID_CANARY"'","MU1_FIXTURE_INSTALLATION_ID":"'"$DOPPLER_INST_CANARY"'","GITHUB_APP_PRIVATE_KEY":"nope"}}'
assert_contains "$OUT" "relay=invalid name=FR_S2_GITHUB_APP_PRIVATE_KEY reason=not_pem" "relay: a non-PEM key is refused"
assert_eq "0" "$(count_calls $'^gh\tsecret\tset')" "relay: not_pem makes zero writes"
run_boot relay-extra relay "$(jq -c '. + {"gh_secrets":["OTHER_SECRET"]}' <<<"$DOPPLER_VALUES")"
assert_contains "$OUT" "FR_S2_BOOTSTRAP relay=list_mismatch" "relay: an environment holding a fourth name fails list_mismatch"

run_boot retire retire '{"gh_secrets":["FR_S2_GITHUB_APP_ID","FR_S2_GITHUB_APP_PRIVATE_KEY"]}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP retire=ok" "retire deletes the secrets; a missing name is ok"
assert_eq "0" "$(count_calls $'^gh\trepo\tdelete')" "retire never deletes a repository"
assert_eq "0" "$(calls | grep -E '^gh' | grep -c 'mu1-fixture' || true)" "retire never touches the fork or the parent"

run_boot all all "$DOPPLER_VALUES"
assert_contains "$OUT" "FR_S2_BOOTSTRAP fork=created" "all: fork stage ran"
assert_contains "$OUT" "FR_S2_BOOTSTRAP relay=ok names=3" "all: relay stage ran after fork"

# ---------------------------------------------------------------------------------------------------------
# 8. Guard 3 dynamic — the canary token, job token and PEM never appear outside ::add-mask:: lines
# ---------------------------------------------------------------------------------------------------------
SCEN_FLOOR=60
assert_eq "true" "$([[ "$SCEN_COUNT" -ge "$SCEN_FLOOR" ]] && echo true || echo false)" "canary property ran over ${SCEN_COUNT} scenarios (floor ${SCEN_FLOOR})"
unmasked="$(grep -v '^::add-mask::' "$ALL_OUT" || true)"
leaks=""
for v in "$CANARY_TOKEN" "$JOB_CANARY" "$PEM_CANARY_LINE" "$DOPPLER_INST_CANARY" "PRIVATE KEY-----" "$basic"; do
  [[ "$unmasked" == *"$v"* ]] && leaks+=" ${v:0:6}"
done
assert_eq "" "$leaks" "no canary token, job token, PEM byte or Basic value in any scenario's stdout/stderr"
bad_lines="$(grep -vE '^(FR_S2 |FR_S2_BOOTSTRAP |::add-mask::|::error::FR_S2 |::error::FR_S2_BOOTSTRAP |bc_curl: |SOLEUR_CREDENTIAL_REFUSED )' "$ALL_OUT" | grep -v '^+' | head -3 || true)"
assert_eq "" "$bad_lines" "every output line of every scenario is fixed vocabulary"

MIN_TESTS=227
print_results "$MIN_TESTS"
