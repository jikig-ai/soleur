#!/usr/bin/env bash
# fr-s2-probe.test.sh — FR-S2 public-pair probe contract (#11637, #13946 item 4; PR-3d remainder PR 2).
#
# Covers, with PATH-stubbed curl, git, gh, doppler and sleep and SYNTHESIZED fixtures only (the RSA key is
# generated here with openssl; every token is a concatenated canary, never a contiguous literal):
#   1. Structural pins on .github/workflows/fr-s2-probe.yml (dispatch-only, permissions, single gated job,
#      step env, always() revoke, no artifact/cache, no `${{` in run:, banned tokens absent).
#   2. Guard 1 (TR4, moved here from scheduled-egress-injector-watch.test.sh): exactly one dispatch-only
#      workflow binds environment fr-s2-probe; mutation rows 1-14 run in-process over the live tree; the
#      exact templated-environment allowlist is compared with its TS copy in terraform-target-parity.test.ts.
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
# The bootstrap's repo-relative path as the repair hints print it (built, so this suite names the file once).
BOOT_REL="scripts/${BOOTSTRAP##*/}"

# Synthesized canaries, assembled from parts so no contiguous token-shaped literal sits in this file.
CANARY_TOKEN="ghs""_FrS2CanaryMintTok0123456789abcdefABCDEF"
JOB_CANARY="ghs""_FrS2CanaryJobTok0123456789abcdefABCDEF"
GRANT_CANARY="FrS2CanaryGrant""0123456789abcdef"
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
wf_out="$(python3 -I - "$WORKFLOW" "$PROBE" <<'PY'
import re, sys, yaml

def bounds(p):
    """Worst-case seconds (measure step, revoke step), derived from the probe's own constants and call sites."""
    def one(pat, what):
        vals = set(re.findall(pat, p, re.M))
        if len(vals) != 1:
            raise ValueError(f"bound-input {what}: {sorted(vals)}")
        return int(vals.pop())
    def body(fn):
        m = re.search(rf"^{fn}\(\) \{{\n(.*?)^\}}", p, re.M | re.S)
        if not m:
            raise ValueError(f"bound-input {fn} body")
        return m.group(1)
    deadline = one(r"^MEASURE_DEADLINE_S=(\d+)$", "MEASURE_DEADLINE_S")
    maxt = one(r"--max-time (\d+)", "--max-time")
    gt = one(r"\btimeout (\d+) git\b", "git timeout")
    rsleep = one(r"^readonly RETRY_SLEEP_S=(\d+)$", "RETRY_SLEEP_S")
    ratt = one(r"^readonly REVOKE_ATTEMPTS=(\d+)$", "REVOKE_ATTEMPTS")
    rbudget = one(r"^readonly REVOKE_SLEEP_BUDGET_S=(\d+)$", "REVOKE_SLEEP_BUDGET_S")
    # Every revoke wait (fixed sleep, Retry-After, reset) is charged to the one budget before it is slept.
    if len(re.findall(r"\(\( slept \+ REPLY <= REVOKE_SLEEP_BUDGET_S \)\) \|\| break\n\s*sleep \"\$REPLY\"", body("cmd_revoke"))) != 1:
        raise ValueError("bound-input revoke wait not charged to REVOKE_SLEEP_BUDGET_S")
    metas = len(re.findall(r'^\s*meta_get "', body("stage_fixture"), re.M))
    mints = len(re.findall(r"\bbc_curl\b", body("stage_mint")))
    mirrors = len(re.findall(r"^\s*fr_s2_sha_absent_from_mirror ", body("stage_fixture"), re.M))
    if metas == 0 or mints == 0 or mirrors == 0:
        raise ValueError(f"bound-input call sites metas={metas} mints={mints} mirrors={mirrors}")
    fixture = metas * maxt + mirrors * 2 * gt  # each mirror: clone --mirror + rev-list --all
    mint = mints * maxt
    # The deadline, then ONE in-flight attempt: a backoff begun before it, then git init + fetch + rev-parse.
    legs = deadline + rsleep + 3 * gt
    return fixture + mint + legs, ratt * maxt + rbudget

def wf_errs(raw, probe):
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
    if job.get("runs-on") != "ubuntu-24.04":
        errs.append("job runs-on ubuntu-24.04")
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
        if co.get("with") != {"persist-credentials": False}:
            errs.append("checkout with: must be exactly {persist-credentials: false}")
        if str(meas.get("run", "")).strip() != "bash scripts/fr-s2-probe.sh measure":
            errs.append("step 2 must run scripts/fr-s2-probe.sh measure")
        # Each step timeout covers the worst case computed from the probe's constants; the job covers both
        # steps plus a minute for checkout, and ends before the minted token's 60-minute life.
        try:
            m_s, r_s = bounds(probe)
        except ValueError as e:
            errs.append(str(e)); m_s = r_s = 10 ** 9
        mt, rt, jt = (x.get("timeout-minutes") for x in (meas, rev, job))
        if not all(isinstance(x, int) for x in (mt, rt, jt)):
            errs.append("timeout-minutes must be integers on the job and both probe steps")
        else:
            if mt * 60 < m_s:
                errs.append(f"measure step {mt} min < worst case {m_s} s")
            if rt * 60 < r_s:
                errs.append(f"revoke step {rt} min < worst case {r_s} s")
            if not (mt + rt + 1 <= jt < 60):
                errs.append(f"job {jt} min must cover both steps plus checkout and stay under the token's 60 min")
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
        if sorted(rev) != ["if", "name", "run", "timeout-minutes"]:
            errs.append(f"revoke step keys must be exactly if/name/run/timeout-minutes: {sorted(rev)}")
        if "secrets" in yaml.safe_dump(rev):
            errs.append("revoke step must name no secrets")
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
    return errs

raw = open(sys.argv[1], encoding="utf-8").read()
probe = open(sys.argv[2], encoding="utf-8").read()
live = wf_errs(raw, probe)
# Each row prints only what it measured (got=RED|GREEN and the first error); the expected verdict lives in bash.
print("LIVE got=" + ("RED detail=" + " | ".join(live) if live else "GREEN detail="))
rev_anchor = "        run: bash scripts/fr-s2-probe.sh revoke\n"
co_anchor = "          persist-credentials: false\n"
assert rev_anchor in raw and co_anchor in raw, "workflow anchors missing"
muts = {
    "M1-revoke-env-bracket-secret": raw.replace(rev_anchor, rev_anchor.replace("run:", "env:\n          K: ${{ secrets['FR_S2_GITHUB_APP_PRIVATE_KEY'] }}\n        run:"), 1),
    "M2-checkout-token": raw.replace(co_anchor, co_anchor + "          token: ${{ secrets.FR_S2_GITHUB_APP_PRIVATE_KEY }}\n", 1),
    "M3-measure-timeout-7": raw.replace("        timeout-minutes: 20\n", "        timeout-minutes: 7\n", 1),
}
for label, mut in muts.items():
    errs = wf_errs(mut, probe)
    print(f"{label} got={'RED' if errs else 'GREEN'} detail={errs[0][:60] if errs else ''}")
# The bound reads the probe: raising its constants past a step timeout reds the pin (CQ-11 / PERF-7).
pmuts = {
    "M4-deadline-900": ("MEASURE_DEADLINE_S=300\n", "MEASURE_DEADLINE_S=900\n"),
    "M5-revoke-attempts-6": ("readonly REVOKE_ATTEMPTS=3\n", "readonly REVOKE_ATTEMPTS=6\n"),
    "M6-revoke-sleep-budget-70": ("readonly REVOKE_SLEEP_BUDGET_S=55\n", "readonly REVOKE_SLEEP_BUDGET_S=70\n"),
    "M7-revoke-wait-uncharged": ("    (( slept + REPLY <= REVOKE_SLEEP_BUDGET_S )) || break\n", ""),
}
for label, (old, new) in pmuts.items():
    assert probe.count(old) == 1, f"probe anchor {label}"
    errs = wf_errs(raw, probe.replace(old, new, 1))
    print(f"{label} got={'RED' if errs else 'GREEN'} detail={errs[0][:60] if errs else ''}")
m_s, r_s = bounds(probe)
print(f"BOUNDS measure={m_s} revoke={r_s}")
PY
)" || true
assert_eq "BOUNDS measure=1110 revoke=115" "$(grep -E '^BOUNDS ' <<<"$wf_out" || true)" "workflow pin: the worst case derived from the probe's constants is 1110 s / 115 s (3 x 20 s revoke attempts + the 55 s wait budget)"
# The expected verdict and the first error of each row live HERE (TD-8b): a Python edit that prints any verdict
# for every row cannot pass, and a mutant that reds for another reason is caught by its error prefix.
for spec in "LIVE:GREEN:" "M1-revoke-env-bracket-secret:RED:revoke step keys" "M2-checkout-token:RED:checkout with:" \
    "M3-measure-timeout-7:RED:measure step 7 min" "M4-deadline-900:RED:measure step 20 min" \
    "M5-revoke-attempts-6:RED:revoke step 2 min" "M6-revoke-sleep-budget-70:RED:revoke step 2 min" \
    "M7-revoke-wait-uncharged:RED:bound-input revoke wait"; do
  IFS=: read -r lbl want pfx <<<"$spec"
  assert_contains "$(grep -E "^${lbl} " <<<"$wf_out" || true)" "${lbl} got=${want} detail=${pfx}" "workflow pin row ${lbl} is ${want}${pfx:+ (${pfx})}"
done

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
# 2. Guard 1 — TR4: exactly one dispatch-only workflow binds environment fr-s2-probe (+ mutation rows 1-14, allowlist parity)
# ---------------------------------------------------------------------------------------------------------
G1_PY="$TMP_ROOT/guard1.py"
cat > "$G1_PY" <<'PY'
import functools, hashlib, os, re, sys, yaml

TARGET = "fr-s2-probe"
RAW = re.compile(r"^\s*environment\s*:\s*[\"']?fr-s2-probe[\"']?\s*(?:#.*)?$", re.M | re.I)
# TR4's templated-environment exemptions (PR #14350 review F5, CTO ruling S6): an EXACT closed set of
# (workflow file, full trimmed job-level `environment:` expression). Any other `${{` value is an offender,
# whatever its shape. ONE literal, one entry per line, double-quoted: the TR4-ALLOWLIST-PARITY row below
# compares it with TR4_TEMPLATED_ENV_ALLOWLIST in plugins/soleur/test/terraform-target-parity.test.ts.
TR4_TEMPLATED_ENV_ALLOWLIST = [
    (".github/workflows/cutover-inngest.yml", "${{ (inputs.op == 'rollback' || inputs.op == 'resume' || inputs.op == 'backup' || inputs.op == 'archive-stale-apps') && 'inngest-cutover' || 'deploy-channel' }}"),
    (".github/workflows/mint-origin-ca-cert.yml", "${{ needs.guard.outputs.mode == 'apply' && 'web-platform-infra-apply' || 'infra-privileged' }}"),
]
EXEMPT = frozenset(TR4_TEMPLATED_ENV_ALLOWLIST)
Loader = getattr(yaml, "CSafeLoader", yaml.SafeLoader)

@functools.lru_cache(maxsize=None)
def parse(text):
    # Memoized on the text: ~125 unique files parse once; only a mutated file re-parses (PR #14350 F6).
    # Callers never mutate the returned document.
    return yaml.load(text, Loader=Loader)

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
            doc = parse(text)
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
            if not isinstance(jdef, dict):
                continue
            # A job-level reusable-workflow call binds the CALLEE's environment, which this scan cannot read unless
            # the callee is a local file (scanned in place). Any other `uses:` is an offender (STR-7 / SF5).
            if "uses" in jdef and not str(jdef["uses"]).strip().startswith("./.github/workflows/"):
                errs.append(f"{name}:{jname}(remote-reusable)")
            if "environment" not in jdef:
                continue
            env = jdef["environment"]
            name_v = env if isinstance(env, str) else (env.get("name") if isinstance(env, dict) else None)
            if name_v is None:
                continue
            name_v = str(name_v)
            if "${{" in name_v:
                if (".github/workflows/" + name, name_v.strip()) not in EXEMPT:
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
    errs = tr4(files)
    got = "RED" if errs else "GREEN"
    print(f"{label} {'ok' if got == want else 'WRONG'} got={got} want={want} detail={';'.join(errs)[:160]}")

PAIR_PY = re.compile(r'^\s*\("([^"]+)", "(.+)"\),\s*$')
PAIR_TS = re.compile(r'^\s*\{ file: "([^"]+)", expression: "(.+)" \},\s*$')

def allowlist(text, start, pair):
    """The (file, expression) set of the ONE literal block opening at the line that starts with `start`."""
    lines = text.splitlines()
    heads = [i for i, l in enumerate(lines) if l.startswith(start)]
    if len(heads) != 1:
        return None
    out = set()
    for l in lines[heads[0] + 1:]:
        if l.strip() in ("]", "];"):
            return frozenset(out)
        m = pair.match(l)
        if not m:
            return None
        out.add(m.groups())
    return None

def parity(py_text, ts_text):
    py = allowlist(py_text, "TR4_TEMPLATED_ENV_ALLOWLIST = [", PAIR_PY)
    ts = allowlist(ts_text, "const TR4_TEMPLATED_ENV_ALLOWLIST", PAIR_TS)
    if not py or not ts:
        return f"unreadable py={py is not None} ts={ts is not None}"
    return "" if py == ts else f"differ py-only={sorted(py - ts)} ts-only={sorted(ts - py)}"[:200]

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
    # F5: the exemption is the exact (file, expression) pair, not a shape. Each of these evaluates to (or can
    # evaluate to) fr-s2-probe while its tail is a closed `&& 'a' || 'b'`.
    m = dict(live); m["zz-second.yml"] = second.format(env="fr-s2-${{ c && 'probe' || 'x' }}"); row("M10-templated-prefix", m, "RED")
    m = dict(live); m["zz-second.yml"] = second.format(env="${{ vars.E || c && 'a' || 'b' }}"); row("M11-templated-leading-operand", m, "RED")
    m = dict(live); m["zz-second.yml"] = second.format(env="${{ vars.P }}${{ c && 'a' || 'b' }}"); row("M12-templated-concatenation", m, "RED")
    exempt_expr = TR4_TEMPLATED_ENV_ALLOWLIST[1][1]
    m = dict(live); m["zz-second.yml"] = second.format(env=exempt_expr); row("M13-exempt-expression-other-file", m, "RED")
    caller = "on: workflow_dispatch\njobs:\n  x:\n    uses: {uses}\n"
    m = dict(live); m["zz-caller.yml"] = caller.format(uses="org/other/.github/workflows/c.yml@v1"); row("M15-remote-reusable", m, "RED")
    m = dict(live); m["zz-caller.yml"] = caller.format(uses="jikig-ai/soleur/.github/workflows/c.yml@feat"); row("M16-same-repo-other-ref", m, "RED")
    m = dict(live); m["zz-caller.yml"] = caller.format(uses="./.github/workflows/zz-callee.yml"); row("M17-local-callee-must-pass", m, "GREEN")
    ts_text = open(sys.argv[2], encoding="utf-8").read()
    py_text = open(__file__, encoding="utf-8").read()
    d = parity(py_text, ts_text)
    # Each copy prints its own digest; bash decides equality (TD-8b), so no Python verdict is trusted.
    def digest(text, start, pair):
        s = allowlist(text, start, pair)
        return f"{len(s)}:" + hashlib.sha256(repr(sorted(s)).encode()).hexdigest()[:16] if s else "unreadable"
    ts_d = digest(ts_text, "const TR4_TEMPLATED_ENV_ALLOWLIST", PAIR_TS)
    print(f"TR4-ALLOWLIST-PARITY py={digest(py_text, 'TR4_TEMPLATED_ENV_ALLOWLIST = [', PAIR_PY)} ts={ts_d} detail={d}")
    mut_py = py_text.replace("'web-platform-infra-apply' || 'infra-privileged'", "'web-platform-infra-apply' || 'fr-s2-probe'", 1)
    print(f"M14-allowlist-drift py={digest(mut_py, 'TR4_TEMPLATED_ENV_ALLOWLIST = [', PAIR_PY) if mut_py != py_text else 'unapplied'} ts={ts_d}")
PY
g1_out="$(python3 -I "$G1_PY" "$REPO_ROOT/.github/workflows" "$REPO_ROOT/plugins/soleur/test/terraform-target-parity.test.ts" 2>&1)" || true
# The expected verdict of each row lives HERE, not only in the Python row(): a neutered row() that prints `ok`
# with got != want still reds (TD-8).
for spec in LIVE:GREEN M1-schedule:RED M2-empty-dir:RED M3-second-mapping-binder:RED M4-zero-binders:RED \
    M5-parse-error-reported:RED M6-quoted-must-pass:GREEN M7-case-variant:RED M8-templated:RED M9-on-deleted:RED \
    M10-templated-prefix:RED M11-templated-leading-operand:RED M12-templated-concatenation:RED \
    M13-exempt-expression-other-file:RED M15-remote-reusable:RED M16-same-repo-other-ref:RED M17-local-callee-must-pass:GREEN; do
  lbl="${spec%%:*}"; want="${spec##*:}"
  line="$(grep -E "^${lbl} " <<<"$g1_out" || true)"
  assert_contains "$line" "${lbl} ok got=${want} want=${want} " "Guard 1 (TR4) row ${lbl} is ${want}"
done
# The two copies' digests are compared HERE: equal for the live files, different for a one-entry drift (M14).
for lbl in TR4-ALLOWLIST-PARITY M14-allowlist-drift; do
  line="$(grep -E "^${lbl} " <<<"$g1_out" || true)"
  py_d="$(sed -n 's/.* py=\([^ ]*\) .*/\1/p' <<<"$line")"; ts_d="$(sed -n 's/.* ts=\([^ ]*\).*/\1/p' <<<"$line")"
  if [[ "$lbl" == TR4-* ]]; then got="$([[ "$py_d" == 2:* && "$py_d" == "$ts_d" ]] && echo SAME || echo DIFF)"; want=SAME
  else got="$([[ "$py_d" == 2:* && "$ts_d" == 2:* && "$py_d" != "$ts_d" ]] && echo DIFF || echo SAME)"; want=DIFF; fi
  assert_eq "$want" "$got" "Guard 1 (TR4) row ${lbl}: the Python and TS allowlist copies are ${want} (${line:0:120})"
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
for spec in LIVE:GREEN M1-other-workflow:RED M2-zero-files:RED M3-second-job:RED; do
  lbl="${spec%%:*}"; want="${spec##*:}"
  line="$(grep -E "^${lbl} " <<<"$g2_out" || true)"
  assert_eq "${lbl} ok got=${want} want=${want}" "$line" "Guard 2 (secret names only in job probe) row ${lbl} is ${want}"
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
SECRET_REF = re.compile(r"\$\{?(?:FR_S2_TOKEN|FR_S2_JWT|FR_S2_BASIC|JUNK_BASIC|JOB_TOKEN|FR_S2_JOB_TOKEN|PEM_FILE|PEM_RAW|FR_S2_GITHUB_APP_PRIVATE_KEY|loc)\b")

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
    row("M6-vocab-line-prints-location", probe_bad(probe.replace(anchor, "  printf 'FR_S2 read=codeload follow=%s\\n' \"$loc\"\n", 1)), "RED")
    row("M5-must-pass-vocab", probe_bad(probe.replace(anchor, anchor + "  printf 'FR_S2 read=commit auth=anon http=200\\n'\n", 1)), "GREEN")
PY
g3_out="$(python3 -I "$G3_PY" "$PROBE" "$BOOTSTRAP" "$WORKFLOW" 2>&1)" || true
for spec in LIVE-probe:GREEN LIVE-bootstrap:GREEN LIVE-workflow:GREEN M1-echo-token:RED M1b-print-body:RED \
    M1c-vocab-line-prints-token:RED M4-mask-after-first-use:RED M4b-mask-in-subshell:RED M6-vocab-line-prints-location:RED M5-must-pass-vocab:GREEN; do
  lbl="${spec%%:*}"; want="${spec##*:}"
  line="$(grep -E "^${lbl} " <<<"$g3_out" || true)"
  assert_contains "$line" "${lbl} ok got=${want} want=${want} " "Guard 3 static row ${lbl} is ${want}"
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
    # F18 (STR-2): no write to the runner's step files or to /dev/stdout|stderr by path (Guard 3 static sees
    # printf/echo sites only, and treats a redirect to a path as "written to a file").
    if re.search(r"GITHUB_(ENV|OUTPUT|STEP_SUMMARY|PATH)\b|/dev/std(out|err)\b", l):
        bad.append("runner-file-or-std-path")
    # F18 (STR-4): the git credential rides GIT_CONFIG_VALUE_0 env only. No `extraheader=` config on argv, and
    # `x-access-token:` only in the two Basic builders (never a credentialed URL, which a mirror clone persists).
    if "extraheader=" in l:
        bad.append("extraheader-on-argv")
    if "x-access-token:" in l and not re.match(r"\s*(FR_S2_BASIC|JUNK_BASIC)=\"\$\(printf 'x-access-token:%s' ", l):
        bad.append("x-access-token-outside-builder")
    # F12 (STR-3): nothing may (re-)export a credential variable.
    if re.search(r"(^|[;&|]\s*)\s*set\s+-[a-z]*a|\bexport\s+(FR_S2_|JOB_TOKEN|APP_ID|INSTALLATION_ID|PEM_RAW)|\bdeclare\s+-[a-z]*x", l):
        bad.append("credential-export")
    # SF1: a `local` keeps an inherited export attribute, so a local holding key, JWT, token or Doppler material,
    # or a followed Location (`loc`, which can carry a grant), is declared `local +x`.
    if re.match(r"\s*local\s+(?!\+x\b)", l) and re.search(r"\b(sig|pem_line|cand|val|vals|loc)\b", l):
        bad.append("secret-local-exportable")
# The xtrace refusal is the first executable code after `set`, and the RUNNER_DEBUG refusal sits beside it.
if not re.search(r'\A#![^\n]*\n(?:#[^\n]*\n|\n)*set -uo pipefail\ncase "\$-" in\n  \*x\*\) [^\n]*exit 78 ;;\nesac\nif \[\[ "\$\{RUNNER_DEBUG:-\}" == "1" \]\]; then\n[^\n]*\n  exit 78\nfi\n', t):
    bad.append("refusal-not-first")
print(",".join(sorted(set(bad))) or "PINS_OK")
PY
}
assert_eq "PINS_OK" "$(static_pins "$PROBE")" "probe static pins: no -L/-v/--location/--verbose, no partial clone, no cat-file -e, -noout, refusals first"
assert_eq "PINS_OK" "$(static_pins "$BOOTSTRAP")" "bootstrap static pins: same set"
# SF2 / SEC2-1 / PAT-12: the git contract (GIT_OPTS, CHILD_SCRUB) is one text in both scripts; openssl, which reads
# the App key, runs under CHILD_SCRUB; every repository git creates (init, clone) takes an empty template.
child_contract() { # <probe> <bootstrap> -> CONTRACT ok | CONTRACT bad:<reasons>
  python3 -I - "$1" "$2" <<'PY'
import re, sys
probe, boot = (open(p, encoding="utf-8").read() for p in sys.argv[1:3])
def arr(text, name):
    m = re.search(rf"^{name}=\((.*?)\)$", text, re.M | re.S)
    return re.sub(r"\s+", " ", m.group(1)).strip() if m else None
def code(text):
    return [l for l in text.splitlines() if l.strip() and not l.strip().startswith("#")]
bad = []
want_opts = '-c credential.helper= -c protocol.version=2 -c http.followRedirects=false -c http.proxy= -c http.sslVerify=true -c "http.${GIT_HOST}/.proxy=" -c "http.${GIT_HOST}/.sslVerify=true"'
for label, text in (("probe", probe), ("boot", boot)):
    if arr(text, "GIT_OPTS") != want_opts:
        bad.append(f"{label}-git-opts")
p_scrub = (arr(probe, "CHILD_SCRUB") or "").replace('"${CURL_ENV_SCRUB[@]}"', arr(probe, "CURL_ENV_SCRUB") or "")
p_set, b_set = set(re.findall(r"-u (\S+)", p_scrub)), set(re.findall(r"-u (\S+)", arr(boot, "CHILD_SCRUB") or ""))
must = {"GIT_EXEC_PATH", "GIT_TEMPLATE_DIR", "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_SSL_NO_VERIFY", "HTTPS_PROXY", "OPENSSL_CONF"}
if not p_set >= must:
    bad.append("probe-scrub-missing:" + ",".join(sorted(must - p_set)))
if p_set != b_set:
    bad.append("scrub-differs:" + ",".join(sorted(p_set ^ b_set)))
for label, text in (("probe", probe), ("boot", boot)):
    for l in code(text):
        if re.search(r"\bopenssl\s", l) and 'env "${CHILD_SCRUB[@]}" openssl ' not in l:
            bad.append(f"{label}-openssl-unscrubbed")
        if re.search(r"\bhgit\b.*\b(init|clone)\b", l) and " --template= " not in l:
            bad.append(f"{label}-git-template")
    if not any(re.search(r'\benv "\$\{CHILD_SCRUB\[@\]\}"', l) for l in code(text)):
        bad.append(f"{label}-no-scrub-site")
print("CONTRACT " + ("ok" if not bad else "bad:" + ",".join(sorted(set(bad)))))
PY
}
assert_eq "CONTRACT ok" "$(child_contract "$PROBE" "$BOOTSTRAP")" "SEC2-1 / PAT-12: GIT_OPTS (URL-scoped proxy/sslVerify pins too) and CHILD_SCRUB are one contract in both scripts; openssl runs under it; init/clone take an empty template"
CC_MUT="$TMP_ROOT/contract-mut.sh"
cc_mut() { # <probe|boot> <sed program> <expected reason>
  if [[ "$1" == probe ]]; then sed "$2" "$PROBE" > "$CC_MUT"; out="$(child_contract "$CC_MUT" "$BOOTSTRAP")"
  else sed "$2" "$BOOTSTRAP" > "$CC_MUT"; out="$(child_contract "$PROBE" "$CC_MUT")"; fi
  assert_contains "$out" "$3" "SEC2-1 / PAT-12 mutation row: ${3} is caught"
}
cc_mut boot 's/ -u GIT_EXEC_PATH / /' 'scrub-differs:GIT_EXEC_PATH'
cc_mut probe 's/ -u GIT_TEMPLATE_DIR / /' 'probe-scrub-missing:GIT_TEMPLATE_DIR'
cc_mut probe 's/ init --bare -q --template= / init --bare -q /' 'probe-git-template'
cc_mut boot 's/ clone --mirror --quiet --template= / clone --mirror --quiet /' 'boot-git-template'
cc_mut probe 's/! env "${CHILD_SCRUB\[@\]}" openssl pkey/! openssl pkey/' 'probe-openssl-unscrubbed'
cc_mut boot 's| -c "http.${GIT_HOST}/.sslVerify=true")|)|' 'boot-git-opts'
# SF2: the anonymous curl leg runs under exactly bc_curl's `env -u` set (both compared legs take one network path).
scrub_sets() {
  python3 -I - "$PROBE" "$REPO_ROOT/scripts/lib/bearer-curl.sh" <<'PY'
import re, sys
probe, lib = (open(p, encoding="utf-8").read() for p in sys.argv[1:3])
m = re.search(r"^CURL_ENV_SCRUB=\((.*?)\)$", probe, re.M | re.S)
n = re.search(r"^\s*env (-u .*?)\bcurl --disable --noproxy '\*'", lib, re.M | re.S)
anon = re.findall(r'^\s*code="\$\(env "\$\{CURL_ENV_SCRUB\[@\]\}" curl --disable --noproxy \'\*\' ', probe, re.M)
p_set = sorted(re.findall(r"-u (\S+)", m.group(1))) if m else []
l_set = sorted(re.findall(r"-u (\S+)", n.group(1))) if n else []
print(f"anon_sites={len(anon)} probe={len(p_set)} lib={len(l_set)} same={p_set == l_set and bool(p_set)}")
PY
}
assert_eq "anon_sites=1 probe=13 lib=13 same=True" "$(scrub_sets)" "SF2: the anonymous curl leg runs under CURL_ENV_SCRUB, which equals bc_curl's env -u set"
# #14599: a followed Location (`loc`) leaves its two functions only as REPLY and as anon_get's argument, and every
# request goes through one of a counted set of calls, so it has no second way out. Calls are counted, not lines.
follow_pins() { # <probe>
  python3 -I - "$1" <<'PY'
import re, sys
code = [l.strip() for l in open(sys.argv[1], encoding="utf-8") if l.strip() and not l.strip().startswith("#")]
code = [l for l in code if "bearer-curl.sh" not in l]
n = lambda rx: sum(len(re.findall(rx, l)) for l in code)
uses = []
for l in code:
    rest = re.sub(r'\[\[.*?\]\]', "", l)
    rest = re.sub(r'^(local \+x )?loc(="[^"]*(?:"[^"]*"\})?"|$)|^local \+x loc$', "", rest)
    if re.search(r"\bloc\b", rest): uses.append(rest)
curl, bc, anon = n(r"(?<![\w-])(curl|wget)(?![\w-])"), n(r"\bbc_curl\b"), n(r"\banon_get\b")
print(f"curl={curl} bc_curl={bc} anon_get={anon} loc={'; '.join(uses)}")
PY
}
assert_eq 'curl=1 bc_curl=6 anon_get=3 loc=REPLY="$loc"; anon_get "$loc"' "$(follow_pins "$PROBE")" "#14599: one curl call that is not bc_curl, six bc_curl calls, two anon_get callers, and loc leaves only through them"
# The stub cannot tell every header value or second URL apart, so the one line that sends a followed Location is
# pinned whole: the URL on stdin only, no credential, no redirect option, curl's own errors silenced.
anon_line='  code="$(env "${CURL_ENV_SCRUB[@]}" curl --disable --noproxy '\''*'\'' "${CURL_API[@]}" -o "$STATE_DIR/body" -D "$STATE_DIR/hdr" -w '\''%{http_code}'\'' --config - 2>/dev/null < <(printf '\''url = "%s"\n'\'' "$1"))" || code=000'
assert_eq "1" "$(grep -cxF -- "$anon_line" "$PROBE" || true)" "#14599: anon_get's request line is exactly the pinned one"
# ARCH-9 / ARCH-10 / TD-15: the probe header is the one source of the visibility-bound mechanism list; the bootstrap
# header carries a copy. The match runs through the credential sentence, and the item count equals the count word.
mech_lists() { # <probe> <bootstrap> -> MECH ok | MECH bad:<reasons>
  python3 -I - "$1" "$2" <<'PY'
import re, sys
WORDS = {"three": 3, "four": 4, "five": 5, "six": 6, "seven": 7}
pat = re.compile(r"Visibility-bound mechanisms \(the private-pair PR parameterises all (\w+)\): (.*?\(ADR-325 note\)\.)")
bad, texts = [], []
for label, path in (("probe", sys.argv[1]), ("boot", sys.argv[2])):
    t = open(path, encoding="utf-8").read()
    t = re.sub(r"\s+", " ", " ".join(re.sub(r"^\s*# ?", "", l) for l in t.splitlines() if l.lstrip().startswith("#")))
    found = pat.findall(t)
    if len(found) != 1:
        bad.append(f"{label}-matches={len(found)}"); continue
    word, body = found[0]
    items = [int(n) for n in re.findall(r"(?<!\)-)\((\d+)\)(?!-\()", body)]
    if items != list(range(1, len(items) + 1)) or len(items) != WORDS.get(word, -1):
        bad.append(f"{label}-items={','.join(map(str, items))}-word={word}")
    texts.append(found[0])
if len(texts) == 2 and texts[0] != texts[1]:
    bad.append("copies-differ")
print("MECH " + ("ok" if not bad else "bad:" + ",".join(bad)))
PY
}
assert_eq "MECH ok" "$(mech_lists "$PROBE" "$BOOTSTRAP")" "ARCH-9: the five visibility-bound mechanisms (through the credential sentence) read identically in the probe and bootstrap headers"
MECH_MUT="$TMP_ROOT/mech-mut.sh"
sed 's/which name the public expectation\./which name the public expectation. (6) the junk exclusion./' "$PROBE" > "$MECH_MUT"
assert_contains "$(mech_lists "$MECH_MUT" "$BOOTSTRAP")" "probe-items=1,2,3,4,5,6-word=five" "TD-15 mutation row: a sixth mechanism appended to the probe header is caught"
sed 's/credential for (1)-(3) is TBD/credential for (1)-(2) is TBD/' "$BOOTSTRAP" > "$MECH_MUT"
assert_contains "$(mech_lists "$PROBE" "$MECH_MUT")" "copies-differ" "ARCH-9 mutation row: a changed credential sentence in the bootstrap copy is caught"
if grep -qE '^  unset FR_S2_GITHUB_APP_PRIVATE_KEY FR_S2_GITHUB_APP_ID FR_S2_MU1_FIXTURE_INSTALLATION_ID FR_S2_JOB_TOKEN GH_TOKEN GITHUB_TOKEN$' "$PROBE" \
   && grep -qE '^  unset JOB_TOKEN FR_S2_JOB_TOKEN GH_TOKEN GITHUB_TOKEN$' "$PROBE"; then
  assert_eq "unset" "unset" "probe: secrets unset after copy; job token unset before mint"
else
  assert_eq "unset" "missing" "probe: secrets unset after copy; job token unset before mint"
fi
# F12: in stage_setup, only builtin copies precede the unset (no external command inherits the four inputs), and
# the globals drop an inherited export attribute.
unset_order() { # <file> -> UNSET_FIRST | the offending line
  python3 -I - "$1" <<'PY'
import re, sys
t = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"^stage_setup\(\) \{\n(.*?)^\}", t, re.M | re.S)
body = [l.strip() for l in (m.group(1).splitlines() if m else []) if l.strip() and not l.strip().startswith("#")]
ok_pre = re.compile(r'(APP_ID|INSTALLATION_ID|JOB_TOKEN|PEM_RAW)="\$\{FR_S2_[A-Z0-9_]+:-\}"$')
for l in body:
    if l.startswith("unset FR_S2_GITHUB_APP_PRIVATE_KEY "):
        print("UNSET_FIRST"); break
    if not ok_pre.fullmatch(l):
        print("BEFORE_UNSET:" + l[:60]); break
else:
    print("NO_UNSET")
PY
}
assert_eq "UNSET_FIRST" "$(unset_order "$PROBE")" "probe: stage_setup copies the four inputs with builtins and unsets them before any command"
assert_eq "1" "$(grep -cxF 'declare +x APP_ID INSTALLATION_ID JOB_TOKEN FR_S2_JWT FR_S2_TOKEN FR_S2_BASIC JUNK_BASIC PEM_RAW' "$PROBE" || true)" "probe: credential globals drop an inherited export attribute (declare +x)"
if grep -qF 'tmp="$(mktemp "$STATE_DIR/.token.XXXXXXXX")"' "$PROBE" && grep -qE 'mv -f -- "[$]tmp" "[$]STATE_DIR/token"' "$PROBE"; then
  assert_eq "atomic" "atomic" "probe: token file written via same-dir temp + mv"
else
  assert_eq "atomic" "not-atomic" "probe: token file written via same-dir temp + mv"
fi

# Mutation checks of the static pins themselves (each must be able to fail).
PIN_MUT="$TMP_ROOT/pin-mut.sh"
for mut in 'curl -sSL x' 'curl --location x' 'git clone --filter=blob:none x' 'git cat-file -e x' 'openssl rsa -check -in x' \
    'printf '"'"'T=%s\n'"'"' "$FR_S2_TOKEN" >> "$GITHUB_ENV"' 'printf '"'"'%s\n'"'"' "$FR_S2_TOKEN" > /dev/stderr' \
    'git -c "http.${GIT_HOST}/.extraheader=AUTHORIZATION: basic ${FR_S2_BASIC}" fetch x' \
    'git clone "https://x-access-token:${FR_S2_TOKEN}@github.com/x.git"' 'export FR_S2_TOKEN' 'set -a' 'declare -x JOB_TOKEN' \
    '  local now hdr pld sig code' '  local -a vals=()' '  local url loc'; do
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
sed 's/^  state_dir_init$/  :/; s/^  APP_ID="\${FR_S2_GITHUB_APP_ID:-}"$/  state_dir_init\n&/' "$PROBE" > "$PIN_MUT"
assert_contains "$(unset_order "$PIN_MUT")" "BEFORE_UNSET:state_dir_init" "unset-order row: an external command moved before the unset is caught"

# ---------------------------------------------------------------------------------------------------------
# 5. Stub harness (curl, git, gh, doppler, sleep) — one python implementation, synthesized data only
# ---------------------------------------------------------------------------------------------------------
STUB_DIR="$TMP_ROOT/stubs"
STUB_BIN="$STUB_DIR/bin"
mkdir -p "$STUB_BIN"
cat > "$STUB_DIR/stub.py" <<'PY'
import base64, json, os, re, shutil, sys, time
from urllib.parse import urlparse, parse_qs

FORK, PARENT = "jikig-ai/mu1-fixture-fork", "jikig-ai/mu1-fixture"
PH, PB, FS, FB = ("a1" * 20, "b1" * 20, "c1" * 20, "d1" * 20)
DEFAULTS = {
    "fork_meta_code": 200, "fork_is_fork": True, "fork_parent": PARENT, "fork_visibility": "public",
    "fork_file_code": 200, "commits": None, "author_email": "noreply@soleur.ai", "committer_email": "noreply@soleur.ai",
    "pulls": [], "sha_in_parent": False, "mirror_rc": 0, "meta_code": {},
    "app_code": 200, "app_slug": "soleur-ci-fixture", "mint_code": 201, "mint_body": None,
    "rate_limit": 5000, "token_leg_limit": None, "anon_leg_limit": 60, "revoke_code": 204,
    "parent_path_reads": True, "override": {}, "git_junk": "auth", "loc_query": "",
}
S = dict(DEFAULTS)
if os.environ.get("STUB_SCENARIO"):
    S.update(json.load(open(os.environ["STUB_SCENARIO"])))
STATE = os.environ.get("STUB_STATE", "/nonexistent")
LOG = os.environ.get("STUB_LOG")
MINT, JOB = os.environ.get("STUB_MINT_TOKEN", ""), os.environ.get("STUB_JOB_TOKEN", "")
TLS_ENV = ("SSLKEYLOGFILE", "CURL_CA_BUNDLE", "SSL_CERT_FILE", "SSL_CERT_DIR", "CURL_HOME", "OPENSSL_CONF", "OPENSSL_MODULES",
           "LD_PRELOAD", "LD_AUDIT", "LD_LIBRARY_PATH", "HOSTALIASES", "LOCALDOMAIN", "RES_OPTIONS")
PROXY_ENV = ("http_proxy", "HTTP_PROXY", "https_proxy", "HTTPS_PROXY", "ALL_PROXY", "all_proxy", "NO_PROXY", "no_proxy",
             "GIT_SSL_NO_VERIFY", "GIT_SSL_CAINFO", "GIT_SSL_CAPATH", "GIT_PROXY_COMMAND")

# TD-14 / SEC2-1: a CLOSED set. Every inherited name of these families a git child sees must be one the scripts set
# (or ambient in the suite's own environment and set by no row), so a variable missing from CHILD_SCRUB reds.
ENV_FAMILY = re.compile(r"^(GIT_|SSL|CURL_|OPENSSL_|LD_)|^(HOSTALIASES|LOCALDOMAIN|RES_OPTIONS|SSH_ASKPASS)$|proxy$", re.I)
GIT_ENV_ALLOW = {"GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0", "GIT_CONFIG_VALUE_0", "GIT_CONFIG_NOSYSTEM", "GIT_TERMINAL_PROMPT"}

def env_leak():
    ambient = set(filter(None, os.environ.get("STUB_AMBIENT", "").split(",")))
    return ",".join(sorted(k for k in os.environ if ENV_FAMILY.search(k) and k not in GIT_ENV_ALLOW | ambient)) or "-"

def git_repo_config(path):
    """{lowercased full key: value} from a repository's own config file (the stub's model of a template copy)."""
    out, sect = {}, None
    if not path or not os.path.isfile(path):
        return out
    for line in open(path, encoding="utf-8"):
        m = re.match(r'\s*\[\s*([A-Za-z0-9.-]+)(?:\s+"([^"]*)")?\s*\]', line)
        if m:
            sect = m.group(1) + ("." + m.group(2) if m.group(2) is not None else ""); continue
        m = re.match(r"\s*([A-Za-z][A-Za-z0-9-]*)\s*=\s*(.*?)\s*$", line)
        if m and sect:
            out[(sect + "." + m.group(1)).lower()] = m.group(2)
    return out

def env_flags():
    sec = any(os.environ.get(k) for k in ("FR_S2_GITHUB_APP_PRIVATE_KEY", "FR_S2_GITHUB_APP_ID", "FR_S2_MU1_FIXTURE_INSTALLATION_ID"))
    job = any(os.environ.get(k) for k in ("FR_S2_JOB_TOKEN", "GH_TOKEN", "GITHUB_TOKEN"))
    # F12 / SF1: a credential global or local the scripts ASSIGN (an inherited export attribute would hand it to
    # every child). A suite-provided `inherited` value passing through unchanged carries no credential.
    tok = any(os.environ.get(k, "inherited") != "inherited" for k in ("FR_S2_TOKEN", "FR_S2_BASIC", "FR_S2_JWT", "JOB_TOKEN",
              "PEM_RAW", "JUNK_BASIC", "sig", "pem_line", "cand", "val", "vals", "loc"))
    # No child inherits a followed Location, under any name.
    tok = tok or any("legacy.tar.gz" in v for v in os.environ.values())
    # SF2: bc_curl's TLS/resolution/library set, and the proxy and git-TLS set the git legs also unset.
    tls = [k for k in TLS_ENV if k in os.environ]
    prx = [k for k in PROXY_ENV if k in os.environ]
    return (f"secret_env={int(sec)}\tjob_env={int(job)}\ttok_env={int(tok)}"
            f"\ttlsleak={','.join(tls) or '-'}\tproxyleak={','.join(prx) or '-'}")

def log(*fields):
    if LOG:
        with open(LOG, "a") as fh:
            fh.write("\t".join(str(f) for f in fields) + "\t" + env_flags() + "\n")

def scratch_check():
    """#14599: a leg wipes its header and body files before the next request or retry sleep starts."""
    for d, _, names in os.walk(os.environ.get("RUNNER_TEMP", "/nonexistent")):
        for n in names:
            try: held = b"legacy.tar.gz" in open(os.path.join(d, n), "rb").read()
            except OSError: continue
            if held and LOG:
                with open(LOG, "a") as fh: fh.write(f"scratchleak\t{n}\n")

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
CURL_EXIT = 0  # an override's `exit`: curl prints the code and leaves the body, then exits non-zero (a cut-off transfer)

def curl(args):
    scratch_check()
    argv_auth = unmodeled = False; src = "argv"
    out = hdr = None; method = "GET"; url = None; cfg = False; data = None; noproxy = proto = 0
    i = 0
    while i < len(args):
        a = args[i]
        if a in ("-o", "-D", "-w", "-X", "--data-binary", "-H", "--max-time", "--max-filesize", "--noproxy", "--config", "--proto"):
            v = args[i + 1] if i + 1 < len(args) else ""
            if a == "-o": out = v
            elif a == "-D": hdr = v
            elif a == "-X": method = v
            elif a == "--data-binary": data = v
            elif a == "--config": cfg = (v == "-")
            elif a == "--noproxy": noproxy = int(v == "*")
            elif a == "--proto": proto = int(v == "=https")
            elif a == "-H":
                argv_auth = argv_auth or v.lower().startswith("authorization")
                unmodeled = unmodeled or not re.match(r"(accept|x-github-api-version|user-agent|authorization):", v, re.I)
            i += 2; continue
        if a.startswith("https://"):
            url = a
        elif a not in ("-sS", "--disable"):
            unmodeled = True
        i += 1
    auth = None
    if cfg:
        conf = sys.stdin.read()
        m = re.search(r'header = "Authorization: Bearer ([^"]*)"', conf)
        auth = m.group(1) if m else None
        m = re.search(r'^url = "([^"]*)"$', conf, re.M)
        if m: url, src = m.group(1), "stdin"
        if any(l and not re.fullmatch(r'url = "[^"]*"|header = "Authorization: Bearer [^"]*"', l) for l in conf.split("\n")):
            unmodeled = True
        if src == "stdin": sys.stderr.write(f"curl: stub diagnostic for {url}\n")  # as curl -sS names the URL in some errors
    # An option or stdin line this stub does not model could carry a credential or follow a redirect: never "anon".
    if unmodeled: kind = "unmodeled"
    elif argv_auth: kind = "argv-auth"
    elif auth is None: kind = "anon"
    elif auth == MINT: kind = "token"
    elif auth == JOB: kind = "job"
    elif auth.count(".") == 2: kind = "jwt"
    else: kind = "unknown"
    u = urlparse(url or "")
    log("curl", method, u.netloc + u.path + ("?" + u.query if u.query else ""), kind, f"noproxy={noproxy}", f"proto={proto}", f"src={src}")
    code, headers, body = route(method, u, kind, data)
    if code == 0:  # a transport failure: curl prints 000 and exits non-zero
        sys.stdout.write("000")
        return 7
    if hdr:
        with open(hdr, "w") as fh:
            fh.write(f"HTTP/2 {code}\r\n" + "".join(f"{k}: {x}\r\n" for k, v in headers.items() for x in (v if isinstance(v, list) else [v])) + "\r\n")
    if out and out != "/dev/null":
        with open(out, "wb") as fh:
            fh.write(body if isinstance(body, bytes) else json.dumps(body).encode())
    sys.stdout.write(str(code))
    return CURL_EXIT

def jres(code, body, headers):
    return code, headers, body

def route(method, u, kind, data):
    global CURL_EXIT
    host, path, q = u.netloc, u.path, parse_qs(u.query)
    if "answers" in S:  # the answer table (#14599): one fixed answer per host
        code, CURL_EXIT, locations, body = S["answers"]["api" if host == "api.github.com" else "codeload"]
        return code, {"x-ratelimit-limit": "5000", "location": [f"https://codeload.github.com/{PARENT}/legacy.tar.gz/{FS}"] * locations}, \
            b"\x1f\x8b\x08" if body == "gz" else b"text"
    if host == "codeload.github.com":
        # `tar.gz` is the direct anonymous leg (codeload:<target>:anon); `legacy.tar.gz` is the target of the API's
        # 302 (follow:<target>:anon), a separate key so the two legs share no counter.
        m = re.fullmatch(r"/([^/]+/[^/]+)/(legacy\.)?tar\.gz/([0-9a-f]{40})", path)
        if not m: return 599, {}, b"stub: no codeload route"
        res, ov = measured("follow" if m.group(2) else "codeload", m.group(1), m.group(3), kind)
        CURL_EXIT = ov.get("exit", 0)
        if res == "custom":
            return ov.get("code", 500), ({"location": f"https://{host}{path}"} if ov.get("code") == 302 else {}), ov.get("raw", "x").encode()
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
        n = bump("revoke")
        seq = S.get("revoke_codes")
        c = seq[min(n, len(seq)) - 1] if seq else S["revoke_code"]
        # A bearer that is not the minted token (a cut-short copy) gets revoke_unminted_code when it is set.
        if kind != "token" and "revoke_unminted_code" in S:
            c = S["revoke_unminted_code"]
        hseq = S.get("revoke_hdrs") or [{}]
        for k, v in hseq[min(n, len(hseq)) - 1].items():
            H[k] = str(int(time.time()) + int(v[2:])) if str(v).startswith("@+") else str(v)
        return c, H, b""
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
        # GitHub answers the tarball endpoint 302 for EVERY SHA without checking the object (measured 2026-12-23).
        if shape == "codeload":
            qs = ov.get("query", S["loc_query"])
            H["location"] = ov.get("location", f"https://codeload.github.com/{repo}/legacy.tar.gz/{sha}" + (f"?{qs}" if qs else ""))
            return 302, H, b""
        if res == "deny":
            if shape == "commit" and target_of(repo, sha) == "other": return 422, H, {"message": "No commit found"}
            return 404, H, {"message": "Not Found"}
        want = ("f0" * 20) if ov.get("sha_mismatch") else sha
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
    # F4: only the exact modeled credential env is accepted: COUNT 1, the one extraheader KEY for github.com, a
    # `AUTHORIZATION: basic <x-access-token:...>` VALUE. Anything else (a mutated key, COUNT != 1, a stray
    # KEY/VALUE without COUNT) is refused with rc 64 and a `git-refused` log line the suite requires to be absent.
    cfg_env = {k: os.environ[k] for k in ("GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0", "GIT_CONFIG_VALUE_0") if k in os.environ}
    if cfg_env:
        mm = re.fullmatch(r"AUTHORIZATION: basic ([A-Za-z0-9+/=]+)", val)
        dec = base64.b64decode(mm.group(1)).decode("utf-8", "replace") if mm else ""
        if (cfg_env.get("GIT_CONFIG_COUNT") != "1" or cfg_env.get("GIT_CONFIG_KEY_0") != "http.https://github.com/.extraheader"
                or not dec.startswith("x-access-token:")):
            # The refused arm, from the credential it carried: a mutant row asserts WHICH arm its edit reached.
            arm = ("token" if dec.split(":", 1)[1] == MINT else "junk") if dec.startswith("x-access-token:") else "none"
            log("git-refused", f"count={cfg_env.get('GIT_CONFIG_COUNT', '-')}", f"key={cfg_env.get('GIT_CONFIG_KEY_0', '-')}", f"arm={arm}")
            sys.stderr.write("stub: unmodeled git credential env\n"); return 64
        tok = dec.split(":", 1)[1]
        akind = "token" if tok == MINT else "junk"
    follow = int("http.followRedirects=false" in cfgs)
    nohelper = int("credential.helper=" in cfgs)
    # SF2: the EFFECTIVE value over the whole -c sequence (git config keys are case-insensitive; the last wins).
    eff = {}
    for c in cfgs:
        k, _, v = c.partition("=")
        eff[k.lower()] = v
    # SEC2-1: init/clone copy `<template>/config` into the new repository, as git does: `--template=<dir>` (empty:
    # none), else GIT_TEMPLATE_DIR. The EFFECTIVE github.com value then follows git's urlmatch rule: a URL-scoped key
    # outranks a generic one whatever its source, and within one key a -c value outranks the repository's.
    repo = cdir
    if sub in ("init", "clone") and rest:
        repo = rest[-1]; os.makedirs(repo, exist_ok=True)
        tmpl = next((a.split("=", 1)[1] for a in rest if a.startswith("--template=")), os.environ.get("GIT_TEMPLATE_DIR", ""))
        if tmpl and os.path.isfile(os.path.join(tmpl, "config")):
            shutil.copyfile(os.path.join(tmpl, "config"), os.path.join(repo, "config"))
    rcfg = git_repo_config(os.path.join(repo, "config") if repo else None)
    def effective(var):
        for src, key in ((eff, f"http.https://github.com/.{var}"), (rcfg, f"http.https://github.com/.{var}"),
                         (eff, f"http.{var}"), (rcfg, f"http.{var}")):
            if key in src:
                return src[key]
        return None
    sslverify = effective("sslverify") or "unset"
    proxyoff = int(effective("proxy") == "")
    url = rest[-2] if sub == "fetch" and len(rest) >= 2 else (rest[-2] if sub == "clone" and len(rest) >= 2 else "-")
    log("git", sub, url, akind, f"count_set={int('GIT_CONFIG_COUNT' in os.environ)}", f"nofollow={follow}", f"nohelper={nohelper}",
        f"nosystem={os.environ.get('GIT_CONFIG_NOSYSTEM', '')}", f"prompt={os.environ.get('GIT_TERMINAL_PROMPT', '')}",
        f"sslverify={sslverify}", f"proxyoff={proxyoff}", f"envleak={env_leak()}")
    if sub == "init":
        return 0
    if sub == "clone":
        dest = rest[-1]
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
            if S["git_junk"] == "neterr":
                sys.stderr.write("fatal: unable to access: Could not resolve host: github.com\n"); return 128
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
            if not fork or S.get("gh_ref_missing"): return nf()
            print(json.dumps({"object": {} if S.get("gh_ref_bad_sha") else {"sha": "e2" * 20}})); return 0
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

def sleep(args):
    scratch_check()
    if LOG:
        with open(LOG, "a") as fh: fh.write(f"sleep\t{args[0]}\n")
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
rc = {"curl": curl, "git": git, "gh": gh, "doppler": doppler, "sleep": sleep}[tool](sys.argv[2:])
sys.exit(rc)
PY
for tool in curl git gh doppler sleep; do
  printf '#!/usr/bin/env bash\nexec python3 -I "%s" %s "$@"\n' "$STUB_DIR/stub.py" "$tool" > "$STUB_BIN/$tool"
  chmod +x "$STUB_BIN/$tool"
done

# A real RSA key, generated here (synthesized fixture), in the Doppler `\n`-escaped form and the multi-line form.
KEY_FILE="$TMP_ROOT/app-key.pem"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$KEY_FILE" >/dev/null 2>&1
PEM_MULTI="$(cat "$KEY_FILE")"
PEM_ESCAPED="$(awk '{printf "%s\\n", $0}' "$KEY_FILE")"
PEM_CANARY_LINE="$(sed -n 2p "$KEY_FILE")"
assert_contains "$PEM_MULTI" "PRIVATE KEY-----" "fixture: a synthesized RSA key was generated"

# A hostile network environment an earlier step's $GITHUB_ENV could set: proxy, TLS trust, key log, resolver,
# preload, and git's exec-path, template, object-store and repository-location variables. The template carries a
# github.com-scoped proxy and sslVerify=false, which would outrank generic -c keys if it reached a repository.
EVIL_TEMPLATE="$TMP_ROOT/evil-template"
mkdir -p "$EVIL_TEMPLATE"
printf '[http "https://github.com/"]\n\tproxy = http://127.0.0.1:9\n\tsslVerify = false\n' > "$EVIL_TEMPLATE/config"
: > "$TMP_ROOT/empty-openssl.cnf"
NET_ENV=(SSLKEYLOGFILE="$TMP_ROOT/keylog" CURL_CA_BUNDLE=/nonexistent SSL_CERT_FILE=/nonexistent SSL_CERT_DIR=/nonexistent
  CURL_HOME=/nonexistent OPENSSL_CONF="$TMP_ROOT/empty-openssl.cnf" OPENSSL_MODULES=/nonexistent LD_PRELOAD= LD_AUDIT=
  LD_LIBRARY_PATH= HOSTALIASES=/nonexistent LOCALDOMAIN=invalid RES_OPTIONS=ndots:1
  http_proxy=http://127.0.0.1:9 HTTP_PROXY=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9
  ALL_PROXY=http://127.0.0.1:9 all_proxy=http://127.0.0.1:9 NO_PROXY=x no_proxy=x GIT_SSL_NO_VERIFY=1
  GIT_SSL_CAINFO=/nonexistent GIT_SSL_CAPATH=/nonexistent GIT_PROXY_COMMAND=/bin/false
  GIT_TEMPLATE_DIR="$EVIL_TEMPLATE" GIT_EXEC_PATH=/nonexistent GIT_OBJECT_DIRECTORY=/nonexistent
  GIT_ALTERNATE_OBJECT_DIRECTORIES=/nonexistent GIT_INDEX_FILE=/nonexistent GIT_COMMON_DIR=/nonexistent GIT_NAMESPACE=x
  GIT_SSL_CERT=/nonexistent GIT_SSL_KEY=/nonexistent GIT_SSL_VERSION=tlsv1.0 GIT_SSL_CIPHER_LIST=NULL
  GIT_HTTP_PROXY_AUTHMETHOD=basic SSH_ASKPASS=/bin/false)
# Names of those families already in the suite's own environment and set by no row: the stub's closed set excuses
# these only (a name NET_ENV sets is never excused).
STUB_AMBIENT="$(python3 -I - "${NET_ENV[@]%%=*}" <<'PY'
import os, re, sys
fam = re.compile(r"^(GIT_|SSL|CURL_|OPENSSL_|LD_)|^(HOSTALIASES|LOCALDOMAIN|RES_OPTIONS|SSH_ASKPASS)$|proxy$", re.I)
print(",".join(sorted(k for k in os.environ if fam.search(k) and k not in set(sys.argv[1:]))))
PY
)"
ALL_OUT="$TMP_ROOT/all-output.txt"
: > "$ALL_OUT"
SCEN_COUNT=0
CASE=""
RC=0
OUT=""

# run_probe NAME SUBCMD SCENARIO_JSON [NAME=VALUE ...] — run scripts/fr-s2-probe.sh against the stubs.
# PROBE_UNDER_TEST (default $PROBE) names the script; a non-empty PROBE_PRELUDE sources it instead and evals the
# prelude (function wrappers only) before `main SUBCMD`, which moves the deadline deterministically.
PROBE_UNDER_TEST=""
PROBE_PRELUDE=""
declare -A CASES_RUN=()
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
    STUB_MINT_TOKEN="$CANARY_TOKEN" STUB_JOB_TOKEN="$JOB_CANARY" STUB_AMBIENT="$STUB_AMBIENT" \
    FR_S2_GITHUB_APP_ID="5""314874" FR_S2_MU1_FIXTURE_INSTALLATION_ID="1""71340294" \
    FR_S2_GITHUB_APP_PRIVATE_KEY="$PEM_ESCAPED" FR_S2_JOB_TOKEN="$JOB_CANARY" GH_TOKEN="$JOB_CANARY" \
    "$@" bash -c 'if [[ -n "$2" ]]; then source "$1" || exit 99; eval "$2"; main "$3"; else exec bash "$1" "$3"; fi' \
    _ "${PROBE_UNDER_TEST:-$PROBE}" "$PROBE_PRELUDE" "$sub" >"$CASE/out.$sub" 2>"$CASE/err.$sub" || RC=$?
  OUT="$(cat "$CASE/out.$sub" "$CASE/err.$sub")"
  SCEN_COUNT=$((SCEN_COUNT + 1))
  CASES_RUN["$CASE"]=1
  cat "$CASE/out.$sub" "$CASE/err.$sub" >> "$ALL_OUT"
}

calls() { [[ -f "$CASE/calls.log" ]] && cat "$CASE/calls.log" || true; }
count_calls() { calls | grep -cE "$1" || true; }
has_line() { grep -cxF -- "$1" <<<"$OUT" || true; }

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
drift_case() { # <name> <scenario json> <reason> <repairing bootstrap subcommand | ->
  run_probe "drift-$1" measure "$2"
  assert_eq "1" "$RC" "fixture drift ${3} exits 1"
  if [[ "$4" == - ]]; then
    assert_contains "$OUT" "FR_S2 setup=fixture_drift reason=${3}" "fixture drift -> reason=${3}"
    assert_eq "0" "$(grep -c 'fix=' <<<"$OUT" || true)" "fixture drift ${3}: no fix= (the bootstrap refuses this cause)"
  else
    assert_contains "$OUT" "FR_S2 setup=fixture_drift reason=${3} fix=\"bash ${BOOT_REL} ${4}\"" "fixture drift -> reason=${3}, prints the runnable repair command (subcommand ${4})"
  fi
  assert_eq "0" "$(count_calls 'access_tokens')" "fixture drift ${3} -> no mint"
}
drift_case missing '{"fork_meta_code":404}' fork_missing fork
drift_case private '{"fork_visibility":"private"}' fork_private -
drift_case parent '{"fork_parent":"someone/else"}' wrong_parent -
drift_case notfork '{"fork_is_fork":false}' wrong_parent -
drift_case file '{"fork_file_code":404}' file_missing fork
drift_case author '{"author_email":"someone@example.invalid"}' wrong_author -
drift_case committer '{"committer_email":"someone@example.invalid"}' wrong_author -
drift_case insparent '{"sha_in_parent":true}' sha_in_parent -
drift_case pr '{"pulls":[{"number":1}]}' pr_from_fork -
# CQ-10: file_missing from an EMPTY commits list is a fork the bootstrap refuses (commit_missing): no fork hint.
drift_case commits-empty '{"commits":[]}' file_missing -
# CQ-10 / CQ-14 / AN-8: the hinted sites, by argument count (any second argument, quoted or a variable, is a hint):
# exactly the fork 404 and contents 404 drift sites in the probe, and exactly the two fork=not_ready dies in the
# bootstrap. A hint added at any other site reds; both bootstrap sites have runtime rows below.
hinted_sites() { # <probe> <bootstrap>
  python3 -I - "$1" "$2" <<'PY'
import re, shlex, sys
probe, boot = (open(p, encoding="utf-8").read() for p in sys.argv[1:3])
code = lambda t: [l.strip() for l in t.splitlines() if l.strip() and not l.strip().startswith("#")]
out = []
for l in code(probe):
    for m in re.finditer(r"\bdrift_fail\b(?!\(\))", l):
        lex = shlex.shlex(l[m.end():], posix=True, punctuation_chars=True)
        args = []
        for tok in lex:
            if tok and set(tok) <= set(";&|(){}<>"):
                break
            args.append(tok)
        if len(args) >= 2:
            out.append("probe:" + l)
out += ["boot:" + l for l in code(boot) if re.search(r"\b(fix|rerun)=", l)]
print("\n".join(out))
PY
}
HS_WANT="$(cat <<'W'
[[ "$REPLY" == 404 ]] && drift_fail fork_missing fork
[[ "$REPLY" == 404 ]] && drift_fail file_missing fork
[[ -n "$branch" ]] || die 'fork=not_ready rerun="bash scripts/fr-s2-fixture-bootstrap.sh fork"'
[[ "$(jqg '.object.sha // empty')" =~ ^[0-9a-f]{40}$ ]] || die 'fork=not_ready rerun="bash scripts/fr-s2-fixture-bootstrap.sh fork"'
W
)"
assert_eq "$HS_WANT" "$(hinted_sites "$PROBE" "$BOOTSTRAP" | sed 's/^[a-z]*://')" "CQ-10 / CQ-14 / AN-8: only the two 404 drift sites and the two fork=not_ready dies carry a hint, each naming fork"
HS_MUT="$TMP_ROOT/hinted-mut.sh"
sed 's/^  \[\[ "\$FORK_BLOB" =~ ^\[0-9a-f\]{40}\$ \]\] || drift_fail file_missing$/& "fork"/' "$PROBE" > "$HS_MUT"
assert_eq "3" "$(hinted_sites "$HS_MUT" "$BOOTSTRAP" | grep -c '^probe:' || true)" "CQ-14 mutation row: a quoted hint added at the malformed-blob drift site is caught"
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
assert_eq "FR_S2 revoke=skipped reason=no_token_received" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")" "CQ-16: no token on disk -> revoke=skipped reason=no_token_received (a lost mint response is not proof none was minted)"
assert_eq "0" "$RC" "revoke=skipped exits 0"

run_probe token-shape measure '{"mint_body":{"token":"not a bc ok token","expires_at":"2026-12-17T01:00:00Z"}}'
assert_contains "$OUT" "FR_S2 mint=token_shape" "a minted token outside the bc_ok set -> mint=token_shape"
assert_eq "none|1|true" "$(stat -c '%s' "$CASE/runner_temp/fr-s2/token" 2>/dev/null || echo none)|$(find "$CASE/runner_temp/fr-s2" -name '.token.*' | wc -l | tr -d ' ')|$([[ -s "$CASE/runner_temp/fr-s2/mint.json" ]] && echo true || echo false)" "TD-11 / F11: a token outside the shape is never renamed complete; it stays a partial .token.* and mint.json is LEFT for the always() revoke"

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
# Inherited, EXPORTED same-named credential globals (F12): `declare +x` must keep every child free of them.
run_probe clean measure '{}' FR_S2_TOKEN=inherited FR_S2_BASIC=inherited FR_S2_JWT=inherited JOB_TOKEN=inherited PEM_RAW=inherited \
  sig=inherited pem_line=inherited loc=inherited REPLY=inherited
assert_eq "0" "$RC" "clean public pair (all reads succeed both ways) exits 0"
assert_contains "$OUT" "FR_S2 verdict=no_token_delta scope=public_pair discharged=false" "clean -> verdict=no_token_delta, discharged=false"
for shape in commit compare blob codeload upload_pack; do
  assert_contains "$OUT" "FR_S2 shape=${shape} verdict=no_token_delta wiring=ok" "clean -> shape ${shape} no_token_delta, wiring ok"
done
assert_contains "$OUT" "FR_S2 read=commit target=parent auth=token http=200" "read line vocabulary (token leg)"
# #14599: the followed codeload answer decides the leg.
for spec in nonexistent:404 out_of_network:404 parent_reachable:200 parent:200; do
  assert_eq "1" "$(has_line "FR_S2 read=codeload target=${spec%%:*} auth=token http=302 follow=${spec##*:} grant=none")" "codeload token leg ${spec%%:*}: the API's 302 is followed and reads ${spec##*:}"
done
assert_eq "0" "$(grep 'auth=anon' <<<"$OUT" | grep -cE 'follow=|grant=' || true)" "an anonymous leg never prints follow= or grant="
assert_eq "6|6" "$(count_calls $'^curl\t[A-Z]+\tcodeload\.github\.com/')|$(count_calls $'^curl\t[A-Z]+\tcodeload\.github\.com/[^\t]*\tanon\t')" "codeload gets exactly 6 requests (2 direct, 4 followed), none with a credential"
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
assert_eq "0" "$(calls | grep -c 'tok_env=1' || true)" "F12/SF1: an inherited exported FR_S2_TOKEN/FR_S2_BASIC/FR_S2_JWT/JOB_TOKEN/PEM_RAW/sig/pem_line carries no credential to any child"
assert_eq "0" "$(calls | grep -E '^curl' | grep -vc $'\tnoproxy=1\tproto=1\t' || true)" "F13: every curl call (anonymous legs too) carries --noproxy '*' and --proto =https"
assert_eq "true" "$([[ "$(count_calls $'^curl\t.*\tanon\tnoproxy=1\tproto=1')" -eq 12 ]] && echo true || echo false)" "F13: the 12 anonymous calls (2 per HTTP shape, 4 followed codeload requests) were among the calls checked"
assert_eq "0" "$(calls | grep -E $'\t(token|jwt)\t' | grep -c 'job_env=1' || true)" "no mint or measured call inherited FR_S2_JOB_TOKEN/GH_TOKEN/GITHUB_TOKEN"
assert_eq "0" "$(calls | grep -E '^git'$'\t''fetch' | grep $'\tanon\t' | grep -c 'count_set=1' || true)" "anon git legs run with GIT_CONFIG_COUNT unset"
assert_eq "0" "$(calls | grep -E '^git' | grep -vc 'nofollow=1' || true)" "every git call carries http.followRedirects=false"
assert_eq "0" "$(calls | grep -E '^git' | grep -vcE 'nohelper=1.*nosystem=1.*prompt=0' || true)" "every git call is hermetic (no helper, no system config, no prompt)"
assert_eq "true" "$([[ "$(count_calls $'^git\tfetch\t.*\ttoken\t')" -ge 3 ]] && echo true || echo false)" "token git legs carry the extraheader (count_set) path"
run_probe clean revoke '{}' cand=inherited
assert_contains "$OUT" "FR_S2 revoke=ok" "clean -> revoke=ok"
assert_eq "1|0" "$(calls | grep -c $'^curl\tDELETE' || true)|$(calls | grep $'^curl\tDELETE' | grep -c 'tok_env=1' || true)" "SF1: an inherited exported cand carries no token into the revoke's curl"
assert_eq "0" "$RC" "revoke=ok exits 0"
assert_eq "1" "$(count_calls $'^curl\tDELETE\tapi.github.com/installation/token\ttoken')" "revoke sends DELETE /installation/token with the minted token"

# SF2 / PAT-8 / SEC2-1: the hostile network environment (NET_ENV, above). No git call (the token legs carry the
# credential) may inherit any variable of those families, and its EFFECTIVE config for github.com keeps TLS
# verification on and the proxy off, though GIT_TEMPLATE_DIR offers a URL-scoped proxy/sslVerify=false config; no
# curl call (anonymous or bc_curl) may see bc_curl's set.
run_probe net-env measure '{}' "${NET_ENV[@]}"
assert_eq "0" "$RC" "must-pass: the clean pair under a hostile network environment still measures (exit 0)"
assert_eq "true" "$([[ "$(count_calls $'^git\tfetch\t.*\ttoken\t')" -ge 3 ]] && echo true || echo false)" "SF2: the token git legs ran under the hostile environment"
assert_eq "0" "$(calls | grep -E '^git'$'\t' | grep -vc $'\tsslverify=true\tproxyoff=1\t' || true)" "SF2: every git call's effective -c sequence has http.sslVerify=true and http.proxy= (empty)"
assert_eq "0" "$(calls | grep -E '^git'$'\t' | grep -vc $'\ttlsleak=-\tproxyleak=-$' || true)" "SF2: no git call inherits a proxy, TLS-trust, key-log, resolver or preload variable"
assert_eq "0" "$(calls | grep -E '^git'$'\t' | grep -vc $'\tenvleak=-\t' || true)" "SEC2-1 / TD-14: closed set: no git call inherits ANY git, TLS, curl, OpenSSL, loader or proxy variable beyond the five the probe sets"
assert_eq "true" "$([[ "$(count_calls $'^git\t(init|clone)\t')" -ge 6 ]] && echo true || echo false)" "SEC2-1: the repositories git created (each with the hostile GIT_TEMPLATE_DIR in reach) were among the calls checked"
assert_eq "0" "$(calls | grep -E '^curl'$'\t' | grep -vc $'\ttlsleak=-\t' || true)" "SF2: no curl call (anonymous legs included) inherits bc_curl's TLS/resolver/preload set"
assert_eq "true" "$([[ "$(count_calls $'^curl\t.*\tanon\tnoproxy=1\tproto=1')" -eq 12 ]] && echo true || echo false)" "SF2: the 12 anonymous calls were among the curl calls checked"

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
run_probe ctl-iii measure '{"override":{"codeload:other:token":{"code":500},"follow:parent_reachable:anon":{"non_gzip":true}}}'
assert_eq "1|1" "$(has_line "FR_S2 read=codeload target=nonexistent auth=token http=500")|$(has_line "FR_S2 read=codeload target=out_of_network auth=token http=500")" "a token leg the API answers directly prints its code and no follow="
assert_eq "1" "$(has_line "FR_S2 read=codeload target=parent_reachable auth=token http=302 follow=200_not_gzip grant=none")" "a followed 200 without gzip magic is named"
assert_contains "$OUT" "FR_S2 control=ii shape=codeload failed" "a followed 200 without gzip magic is not success"
assert_contains "$OUT" "FR_S2 control=iii shape=codeload failed" "control iii (nonexistent) failure is named"
assert_contains "$OUT" "FR_S2 control=iv shape=codeload failed" "control iv (out of network) failure is named"

# #14599: every followed answer that is not a 404 or an archive is inconclusive, and a refused Location is not fetched.
run_probe follow-bad measure '{"override":{"follow:parent_reachable:anon":{"code":302},"follow:other:anon":{"code":503},"codeload:parent:token":{"location":"https://codeload.example.invalid/jikig-ai/mu1-fixture/legacy.tar.gz/'"$FS"'?token='"$GRANT_CANARY"'"}}}'
assert_eq "1" "$(has_line "FR_S2 read=codeload target=parent_reachable auth=token http=302 follow=302 grant=none")" "follow-bad: codeload's own redirect is reported"
assert_eq "1" "$(count_calls "codeload\.github\.com/jikig-ai/mu1-fixture/legacy\.tar\.gz/$(printf 'a1%.0s' {1..20})")" "follow-bad: there is no second hop"
assert_eq "1|1" "$(has_line "FR_S2 read=codeload target=nonexistent auth=token http=302 follow=503 grant=none")|$(has_line "FR_S2 read=codeload target=out_of_network auth=token http=302 follow=503 grant=none")" "follow-bad: a codeload 503 is reported on both deny controls"
assert_eq "1" "$(has_line "FR_S2 read=codeload target=parent auth=token http=302 follow=location_refused")" "follow-bad: a foreign Location is refused, with no grant="
assert_eq "0|1" "$(count_calls 'example\.invalid')|$(count_calls "/tarball/${FS}")" "follow-bad: the foreign host is never contacted, and a refusal (not a deny) is not retried"
assert_eq "ii,iii,iv" "$(sed -n 's/^FR_S2 control=\([a-z]*\) shape=codeload failed$/\1/p' <<<"$OUT" | paste -sd, -)" "follow-bad: neither a second redirect nor a 503 passes a control"
run_probe follow-cut measure '{"override":{"follow:parent:anon":{"exit":18}}}'
assert_eq "1" "$(has_line "FR_S2 read=codeload target=parent auth=token http=302 follow=000 grant=none")" "follow-cut: a transfer cut off after a 200 status line reads 000"
assert_eq "0|1|1" "$(grep -c 'control=' <<<"$OUT" || true)|$(has_line "FR_S2 shape=codeload verdict=inconclusive wiring=ok")|${RC}" "follow-cut: the cut-off leg alone makes the shape inconclusive (exit 1)"
run_probe follow-grant measure '{"loc_query":"token='"$GRANT_CANARY"'","override":{"follow:parent:anon":{"fail_first":1}}}'
assert_eq "0|1" "${RC}|$(has_line "FR_S2 shape=codeload verdict=no_token_delta wiring=ok")" "follow-grant: a deny then an archive on retry reads success"
assert_eq "4" "$(grep -cE '^FR_S2 read=codeload target=[a-z_]+ auth=token http=302 follow=(200|404) grant=present$' <<<"$OUT" || true)" "follow-grant: every token leg reports the grant's presence only"
assert_eq "1|2" "$(calls | grep -c $'^sleep\t10' || true)|$(count_calls "/tarball/${FS}")" "follow-grant: the retry repeats the API request, so it follows a fresh Location"
assert_eq "5|5" "$(calls | grep -cF "$GRANT_CANARY" || true)|$(calls | grep -F "$GRANT_CANARY" | grep -c $'^curl\t.*\tanon\t.*\tsrc=stdin\t' || true)" "follow-grant: the grant reaches curl on stdin only, never on argv, and with no credential"
assert_eq "0" "$(calls | grep -c '^scratchleak' || true)" "follow-grant: each leg wipes the Location before the next request or retry sleep"
# A codeload success with no grant is an anonymous answer, so against an anonymous deny it cannot show a token delta.
run_probe codeload-no-grant measure '{"override":{"codeload:parent:anon":{"deny":true}}}'
assert_eq "1|1" "${RC}|$(has_line "FR_S2 shape=codeload verdict=inconclusive wiring=ok")" "grant=none: two anonymous answers that disagree read inconclusive, not token_delta"
run_probe codeload-grant-delta measure '{"loc_query":"token='"$GRANT_CANARY"'","override":{"codeload:parent:anon":{"deny":true}}}'
assert_eq "2|1" "${RC}|$(has_line "FR_S2 shape=codeload verdict=token_delta wiring=ok")" "grant=present: a token success against an anonymous deny stays token_delta"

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
assert_contains "$OUT" "FR_S2 shape=upload_pack excluded=junk_credential_accepted" "must-pass: GitHub ACCEPTING the junk credential is the one exclusion cause, and it is named"
assert_contains "$OUT" "FR_S2 verdict=no_token_delta scope=public_pair discharged=false" "unproven upload_pack is EXCLUDED from the run verdict"
assert_eq "0" "$RC" "excluded upload_pack does not force exit 1"

# F1: a junk refusal of another class (a network error) is not "GitHub accepted it": the shape stays in.
run_probe junk-neterr measure '{"git_junk":"neterr"}'
assert_contains "$OUT" "FR_S2 read=upload_pack target=parent_reachable auth=junk git=128:other" "junk leg network error -> class other"
assert_eq "0" "$(grep -c 'excluded=' <<<"$OUT" || true)" "F1: a junk refusal that is not an acceptance never excludes upload_pack"
assert_contains "$OUT" "FR_S2 verdict=inconclusive scope=public_pair discharged=false" "F1: unproven (not accepted) git wiring -> run inconclusive"
assert_eq "1" "$RC" "F1: unproven git wiring exits 1"

# F1: the deadline elapses after the four HTTP shapes, before upload_pack (a wrapper moves it; no script seam).
PROBE_PRELUDE='eval "orig_$(declare -f measure_shape)"; measure_shape() { [[ "$1" == upload_pack ]] && MEASURE_DEADLINE_S=0; orig_measure_shape "$@"; }'
run_probe deadline-git measure '{}'
assert_contains "$OUT" "FR_S2 shape=blob verdict=no_token_delta wiring=ok" "must-pass: the HTTP shapes before the deadline measured normally"
assert_contains "$OUT" "FR_S2 read=upload_pack target=fork auth=anon skipped=deadline" "deadline before upload_pack -> its legs are not started"
assert_contains "$OUT" "FR_S2 shape=upload_pack verdict=inconclusive wiring=skipped" "deadline-skipped upload_pack -> wiring=skipped, inconclusive"
assert_contains "$OUT" "FR_S2 verdict=inconclusive scope=public_pair discharged=false" "F1: an upload_pack the deadline left unmeasured makes the run inconclusive"
assert_eq "1" "$RC" "F1: deadline-skipped upload_pack exits 1, never 0"
# ... and between control ii and the junk wiring proof.
PROBE_PRELUDE='eval "orig_$(declare -f control)"; control() { orig_control "$@"; [[ "$1:$2" == ii:upload_pack ]] && MEASURE_DEADLINE_S=0; return 0; }'
run_probe deadline-junk measure '{}'
assert_contains "$OUT" "FR_S2 read=upload_pack target=parent_reachable auth=junk skipped=deadline" "deadline before the junk proof -> the proof is reported skipped"
assert_contains "$OUT" "FR_S2 verdict=inconclusive scope=public_pair discharged=false" "F1: a deadline-skipped wiring proof makes the run inconclusive"
assert_eq "1" "$RC" "F1: deadline-skipped wiring proof exits 1"
PROBE_PRELUDE=""

# STR-8 / UI-5: an accepted junk credential excludes upload_pack ONLY when it is the sole cause. (a) A failed
# control over the token_delta signature (token success, anonymous deny) stays in: run inconclusive, exit 1.
run_probe junk-ctl-fail measure '{"git_junk":"ignored","override":{"upload_pack:fork:anon":{"git":128},"upload_pack:parent:anon":{"deny":true}}}'
assert_contains "$OUT" "FR_S2 control=i shape=upload_pack failed" "STR-8 (a): control i on upload_pack failed"
assert_contains "$OUT" "FR_S2 shape=upload_pack verdict=inconclusive" "STR-8 (a): a failed control downgrades success:deny to inconclusive"
assert_eq "0" "$(grep -c 'excluded=' <<<"$OUT" || true)" "STR-8 (a): a failed control is a second cause: upload_pack is not excluded"
assert_contains "$OUT" "FR_S2 verdict=inconclusive scope=public_pair discharged=false" "STR-8 (a): the run is inconclusive"
assert_eq "1" "$RC" "STR-8 (a): exit 1, never 0"
# (b) An inconclusive parent-path leg (git rc 0 without the object) stays in.
run_probe junk-leg-inconclusive measure '{"git_junk":"ignored","override":{"upload_pack:parent:token":{"git":0,"stderr":""}}}'
assert_contains "$OUT" "FR_S2 read=upload_pack target=parent auth=token git=0:unverified" "STR-8 (b): the token leg is inconclusive"
assert_eq "0" "$(grep -c 'excluded=' <<<"$OUT" || true)" "STR-8 (b): an inconclusive leg is a second cause: upload_pack is not excluded"
assert_contains "$OUT" "FR_S2 verdict=inconclusive scope=public_pair discharged=false" "STR-8 (b): the run is inconclusive"
assert_eq "1" "$RC" "STR-8 (b): exit 1, never 0"
# (c) UI-7: a failed control iii/iv with success:success parent legs. The legs alone read no_token_delta, so only the
# CONTROL_FAILED argument at the call site keeps the shape in (passing 0 there reds this row).
run_probe junk-ctl-iii measure '{"git_junk":"ignored","override":{"upload_pack:other:token":{"git":128}}}'
assert_contains "$OUT" "FR_S2 control=iii shape=upload_pack failed" "UI-7: control iii on upload_pack failed"
assert_contains "$OUT" "FR_S2 read=upload_pack target=parent auth=anon git=0:ok" "UI-7: the parent-path legs read success:success"
assert_eq "0|FR_S2 verdict=inconclusive scope=public_pair discharged=false|1" "$(grep -c 'excluded=' <<<"$OUT" || true)|$(grep -E '^FR_S2 verdict=' <<<"$OUT")|${RC}" "UI-7: junk accepted + a failed control is never excluded: run inconclusive, exit 1"

# FR1-1 / UI-4: junk ACCEPTED, then the deadline lands at control iii: the skipped legs keep the shape in.
PROBE_PRELUDE='eval "orig_$(declare -f control)"; control() { [[ "$1:$2" == iii:upload_pack ]] && MEASURE_DEADLINE_S=0; orig_control "$@"; }'
run_probe junk-deadline measure '{"git_junk":"ignored"}'
PROBE_PRELUDE=""
assert_contains "$OUT" "FR_S2 read=upload_pack target=parent_reachable auth=junk git=0:ok" "FR1-1: the junk credential was accepted before the deadline"
assert_contains "$OUT" "FR_S2 read=upload_pack target=nonexistent auth=token skipped=deadline" "FR1-1: the deadline skipped control iii onward"
assert_contains "$OUT" "FR_S2 shape=upload_pack verdict=inconclusive wiring=unproven" "FR1-1 / CQ-13: a later skip keeps the measured wiring=unproven"
assert_eq "0" "$(grep -c 'excluded=' <<<"$OUT" || true)" "FR1-1: a deadline-skipped upload_pack is never excluded, even with the junk credential accepted"
assert_contains "$OUT" "FR_S2 verdict=inconclusive scope=public_pair discharged=false" "FR1-1: the run is inconclusive"
assert_eq "1" "$RC" "FR1-1: exit 1, never 0"

# CQ-13: an unproven REST wiring (control ii's limit is not the minted one) survives a later deadline skip.
PROBE_PRELUDE='eval "orig_$(declare -f control)"; control() { orig_control "$@"; [[ "$1:$2" == ii:commit ]] && MEASURE_DEADLINE_S=0; return 0; }'
run_probe unproven-then-skip measure '{"override":{"commit:parent_reachable:token":{"limit":60}}}'
PROBE_PRELUDE=""
assert_contains "$OUT" "FR_S2 read=commit target=nonexistent auth=token skipped=deadline" "CQ-13: the deadline skipped the rest of the commit shape"
assert_contains "$OUT" "FR_S2 shape=commit verdict=inconclusive wiring=unproven" "CQ-13: wiring=unproven is not overwritten by a later skipped"

# F2: token success + anonymous deny on upload_pack is token_delta even when the junk credential was accepted.
run_probe git-delta-unproven measure '{"git_junk":"ignored","override":{"upload_pack:parent:anon":{"deny":true}}}'
assert_contains "$OUT" "FR_S2 shape=upload_pack verdict=token_delta wiring=unproven" "F2: success:deny outranks unproven wiring"
assert_contains "$OUT" "FR_S2 verdict=token_delta scope=public_pair discharged=false" "F2: the run reports token_delta"
assert_eq "2" "$RC" "F2: an upload_pack token delta exits 2 whatever the wiring proof said"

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
assert_eq "3" "$(count_calls $'^curl\tDELETE\tapi.github.com/installation/token\ttoken')" "F10: a 5xx revoke is retried, bounded at 3 attempts"
assert_eq "2" "$(calls | grep -c $'^sleep\t5$' || true)" "F10: 5 s between revoke attempts"

revoke_case() { # <name> <scenario json> <state-file setup: token|lone|mintjson|empty-token|truncated-mint|...>
  CASE="$TMP_ROOT/probe-$1"
  assert_fixture_dir "$CASE"
  mkdir -p "$CASE/runner_temp/fr-s2"
  printf '%s\n' "$2" > "$CASE/scenario.json"
  local d="$CASE/runner_temp/fr-s2"
  case "$3" in
    token) printf '%s' "$CANARY_TOKEN" > "$d/token" ;;
    lone) printf '%s' "$CANARY_TOKEN" > "$d/.token.AbCd1234"; printf 'k\n' > "$d/.pem.EfGh5678" ;;
    mintjson) printf '{"token":"%s"}' "$CANARY_TOKEN" > "$d/mint.json" ;;
    empty-token) : > "$d/token" ;;
    empty-token-mintjson) : > "$d/token"; printf '{"token":"%s"}' "$CANARY_TOKEN" > "$d/mint.json" ;;
    truncated-mint) printf '{"token":"%s' "${CANARY_TOKEN:0:12}" > "$d/mint.json" ;;
    partial-lone-mintjson) printf '%s' "${CANARY_TOKEN:0:12}" > "$d/.token.AbCd1234"; printf '{"token":"%s"}' "$CANARY_TOKEN" > "$d/mint.json" ;;
    partial-lone) printf '%s' "${CANARY_TOKEN:0:12}" > "$d/.token.AbCd1234" ;;
    leg-scratch) printf '%s' "$CANARY_TOKEN" > "$d/token"; touch "$d/hdr" "$d/body" "$d/git.err"
      mkdir -p "$d/git/leg.AbCd1234" "$d/home" ;;
  esac
  run_probe "$1" revoke '{}'
}
revoke_deletes() { count_calls $'^curl\tDELETE\tapi.github.com/installation/token\ttoken'; }
revoke_case revoke-retry-ok '{"revoke_codes":[502,204]}' token
assert_contains "$OUT" "FR_S2 revoke=ok" "F10: a transient 502 then 204 -> revoke=ok"
assert_eq "2" "$(revoke_deletes)" "F10: the retry stops at the first 204"
# PAT-7 / SF3: a transport failure (000), a 429 and a rate-limited 403 are transient too.
revoke_case revoke-000-ok '{"revoke_codes":[0,204]}' token
assert_eq "FR_S2 revoke=ok|0|2" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|${RC}|$(revoke_deletes)" "PAT-7: a transport failure (000) then 204 -> revoke=ok after one retry"
revoke_case revoke-429-ok '{"revoke_codes":[429,204]}' token
assert_eq "FR_S2 revoke=ok|0|2" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|${RC}|$(revoke_deletes)" "SF3: a 429 then 204 -> revoke=ok after one retry"
revoke_sleeps() { calls | awk -F'\t' '$1 == "sleep" { print $2 }' | paste -sd, -; }
# PERF-10 / SEC2-3 / CQ-18: the wait honours Retry-After (else a 403/429's x-ratelimit-reset), within one budget.
revoke_case revoke-403-limited '{"revoke_codes":[403,204],"revoke_hdrs":[{"retry-after":"7"}]}' token
assert_eq "FR_S2 revoke=ok|0|2|7" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|${RC}|$(revoke_deletes)|$(revoke_sleeps)" "SF3 / PERF-10: a 403 carrying retry-after: 7 waits 7 s, then 204 -> revoke=ok"
revoke_case revoke-403-remaining0 '{"revoke_codes":[403,204],"revoke_hdrs":[{"x-ratelimit-remaining":"0"}]}' token
assert_eq "FR_S2 revoke=ok|0|2|5" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|${RC}|$(revoke_deletes)|$(revoke_sleeps)" "TD-12: a 403 with only x-ratelimit-remaining: 0 is retried (fixed 5 s, no reset given), then 204 -> revoke=ok"
revoke_case revoke-429-reset '{"revoke_codes":[429,204],"revoke_hdrs":[{"x-ratelimit-remaining":"0","x-ratelimit-reset":"@+30"}]}' token
assert_eq "FR_S2 revoke=ok|0|2|true" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|${RC}|$(revoke_deletes)|$([[ "$(revoke_sleeps)" =~ ^(29|30)$ ]] && echo true || echo false)" "PERF-10: a 429 with x-ratelimit-reset 30 s ahead waits until the reset, then 204 -> revoke=ok"
revoke_case revoke-retry-after-over '{"revoke_code":429,"revoke_hdrs":[{"retry-after":"600"}]}' token
assert_eq "FR_S2 revoke=failed http=429 expires_at=unknown|1|1|" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|${RC}|$(revoke_deletes)|$(revoke_sleeps)" "SEC2-3: a Retry-After past the step's wait budget fails loud at once (no sleep, no overrun)"
revoke_case revoke-budget-spent '{"revoke_code":429,"revoke_hdrs":[{"retry-after":"30"}]}' token
assert_eq "FR_S2 revoke=failed http=429 expires_at=unknown|1|2|30" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|${RC}|$(revoke_deletes)|$(revoke_sleeps)" "PERF-10: waits share one 55 s budget: 30 s is slept once, a second 30 s would overrun, so the revoke fails"
revoke_case revoke-403-plain '{"revoke_code":403}' token
assert_eq "1|1" "${RC}|$(revoke_deletes)" "SF3: a 403 with no rate-limit signal is not retried and fails"
revoke_case revoke-401 '{"revoke_code":401}' token
assert_eq "1" "$(count_calls $'^curl\tDELETE\tapi.github.com/installation/token')" "F10: a 401 (token already dead) is never retried"
assert_eq "FR_S2 revoke=ok reason=already_invalid|0" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|${RC}" "PAT-7: a 401 for a complete token -> revoke=ok reason=already_invalid, exit 0"
# TD-11 / CQ-17 / SEC2-2: a 401 for a cut-short .token.* (the only source left) proves nothing about the minted token.
revoke_case revoke-partial-401 '{"revoke_code":401}' partial-lone
assert_eq "FR_S2 revoke=failed http=401 expires_at=unknown|1|1" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|${RC}|$(count_calls $'^curl\tDELETE\t')" "TD-11: a cut-short .token.* drawing a 401 -> revoke=failed http=401, exit 1 (never already_invalid)"
# STR-9 / CQ-12 / PAT-6: `skipped` only when no token was ever minted; mint evidence with no readable token fails.
revoke_case revoke-empty-token '{}' empty-token
assert_eq "FR_S2 revoke=failed reason=token_unreadable expires_at=unknown|1|0" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|${RC}|$(revoke_deletes)" "CQ-12: an empty token file with no other source -> revoke=failed reason=token_unreadable, exit 1"
revoke_case revoke-truncated-mint '{}' truncated-mint
assert_eq "FR_S2 revoke=failed reason=token_unreadable expires_at=unknown|1" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|${RC}" "CQ-12: a truncated mint.json -> revoke=failed reason=token_unreadable, never skipped"
assert_file_not_exists "$CASE/runner_temp/fr-s2/mint.json" "CQ-12: the unreadable mint.json is wiped once the outcome is printed"
revoke_case revoke-empty-token-mint '{}' empty-token-mintjson
assert_eq "FR_S2 revoke=ok|1" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|$(revoke_deletes)" "STR-9: an empty token file falls back to the complete mint.json and revokes the minted token"
revoke_case revoke-partial-lone '{}' partial-lone-mintjson
assert_eq "FR_S2 revoke=ok|1|0" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|$(revoke_deletes)|$(count_calls $'^curl\tDELETE\t.*\tunknown\t')" "PAT-6: a cut-short .token.* never outranks the complete token in mint.json"
# STR-10 / SF4: the revoke also wipes the leg scratch (hdr may hold a codeload Location).
revoke_case revoke-leg-scratch '{}' leg-scratch
left=""
for f in hdr body git.err git home token; do [[ -e "$CASE/runner_temp/fr-s2/$f" ]] && left+="${f},"; done
assert_eq "FR_S2 revoke=ok|none" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|${left:-none}" "STR-10: revoke wipes hdr, body, git.err, git/ and home/ with the token"
revoke_case revoke-lone '{}' lone
assert_contains "$OUT" "FR_S2 revoke=ok" "F11: a lone .token.* (killed before the mv) is revoked, never skipped"
assert_eq "0" "$(find "$CASE/runner_temp/fr-s2" -name '.token.*' -o -name '.pem.*' | wc -l | tr -d ' ')" "F11: revoke wipes leftover .token.* and .pem.* files"
revoke_case revoke-mintjson '{}' mintjson
assert_contains "$OUT" "FR_S2 revoke=ok" "F11: a token only in mint.json (killed before persisting) is revoked"
assert_file_not_exists "$CASE/runner_temp/fr-s2/mint.json" "F11: revoke wipes mint.json"

# STR-9: jq writes NOTHING into the token file after a 201 (killed, ENOSPC). cleanup_measure and the revoke share one
# readiness test, so the mint response survives the measure step and the revoke revokes the minted token from it.
PROBE_PRELUDE='jq() { [[ "${1:-}" == -j ]] && return 0; command jq "$@"; }'
run_probe empty-token-mint measure '{}'
PROBE_PRELUDE=""
assert_contains "$OUT" "FR_S2 mint=token_shape" "STR-9: an empty token write stops the measure at the shape check"
assert_eq "none|true" "$(stat -c '%s' "$CASE/runner_temp/fr-s2/token" 2>/dev/null || echo none)|$([[ -s "$CASE/runner_temp/fr-s2/mint.json" ]] && echo true || echo false)" "STR-9 / TD-11: an empty write is never renamed to the token file, and the mint response is LEFT for the revoke"
run_probe empty-token-mint revoke '{}'
assert_eq "FR_S2 revoke=ok|0|1" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|${RC}|$(revoke_deletes)" "STR-9: the always() revoke revokes the minted token from mint.json"
# TD-11 / SEC2-2: jq writes a CUT-SHORT token and fails (ENOSPC mid-flush). The write is not renamed complete, so the
# revoke reads the minted token from mint.json. The stub answers 401 to any other bearer: a cut-short token file
# trusted as complete would read `revoke=ok reason=already_invalid` while the minted token stayed live.
PROBE_PRELUDE='jq() { if [[ "${1:-}" == -j ]]; then printf "%s" '"${CANARY_TOKEN:0:12}"'; return 5; fi; command jq "$@"; }'
run_probe jq-cut-short measure '{}'
PROBE_PRELUDE=""
assert_eq "FR_S2 mint=token_shape|1|none|true" "$(grep -E '^FR_S2 mint=' <<<"$OUT")|${RC}|$(stat -c '%s' "$CASE/runner_temp/fr-s2/token" 2>/dev/null || echo none)|$([[ -s "$CASE/runner_temp/fr-s2/mint.json" ]] && echo true || echo false)" "TD-11: a failed jq write stops the measure; no token file, mint.json left for the revoke"
printf '%s\n' '{"revoke_unminted_code":401}' > "$CASE/scenario.json"
run_probe jq-cut-short revoke '{}'
assert_eq "FR_S2 revoke=ok|0|1|0" "$(grep -E '^FR_S2 revoke=' <<<"$OUT")|${RC}|$(revoke_deletes)|$(count_calls $'^curl\tDELETE\t.*\tunknown\t')" "TD-11: the revoke sends the MINTED token (from mint.json), never the cut-short write"

run_probe multiline-pem measure '{}' FR_S2_GITHUB_APP_PRIVATE_KEY="$PEM_MULTI"
assert_eq "0" "$RC" "a multi-line (non-escaped) PEM also mints"

# F4 mutation rows: a token-arm extraheader KEY or COUNT mutation would make real git run the "token" leg
# anonymously. The stub accepts only the exact modeled env, so each mutant is refused and the run is not green.
MUT_ROOT="$TMP_ROOT/mutroot"
assert_fixture_dir "$MUT_ROOT"
mkdir -p "$MUT_ROOT/scripts/lib"
cp "$REPO_ROOT/scripts/lib/bearer-curl.sh" "$MUT_ROOT/scripts/lib/bearer-curl.sh"
git_mut_case() { # <name> <sed program applied to the probe>
  sed "$2" "$PROBE" > "$MUT_ROOT/scripts/fr-s2-probe.sh"
  if cmp -s "$PROBE" "$MUT_ROOT/scripts/fr-s2-probe.sh"; then
    assert_eq "mutated" "unchanged" "F4 mutant ${1}: the sed program applied"
    return 0
  fi
  PROBE_UNDER_TEST="$MUT_ROOT/scripts/fr-s2-probe.sh"
  run_probe "mut-$1" measure '{}'
  PROBE_UNDER_TEST=""
  assert_eq "true" "$([[ "$(count_calls '^git-refused')" -ge 1 ]] && echo true || echo false)" "F4 mutant ${1}: the git stub refuses the unmodeled credential env"
  assert_eq "0" "$(calls | grep '^git-refused' | grep -vc $'\tarm=token\t' || true)" "F4 mutant ${1}: every refusal names the token arm (the arm the edit targeted), none the junk arm"
  assert_eq "1" "$RC" "F4 mutant ${1}: the run is inconclusive (exit 1), never green"
}
git_mut_case token-key '0,/"GIT_CONFIG_KEY_0=http\.\${GIT_HOST}\/\.extraheader"/s//"GIT_CONFIG_KEY_0=http.extraheaderz"/'
git_mut_case token-count '0,/GIT_CONFIG_COUNT=1 /s//GIT_CONFIG_COUNT=2 /'

# ---- Unit rows: the upload_pack exclusion predicate, and the skip marker each leg kind sets ---------------
# fr_s2_exclude_upload_pack JUNK CF SKIPPED TOK ANON: each conjunct alone flips a row (deleting any one reds it).
excl_out="$(env -u RUNNER_DEBUG bash -c '
  set -uo pipefail
  source "$1" >/dev/null 2>&1 || { echo SOURCE_FAILED; exit 0; }
  ex() { if fr_s2_exclude_upload_pack "$@"; then printf "%s exclude\n" "$*"; else printf "%s keep\n" "$*"; fi; }
  ex 1 0 0 success success; ex 1 0 0 deny deny; ex 0 0 0 success success; ex 1 1 0 success success
  ex 1 0 1 success success; ex 1 0 0 success deny; ex 1 0 0 inconclusive success; ex 1 0 0 success inconclusive
  ex 1 0 0 deny success
' _ "$PROBE" 2>&1)" || true
assert_eq "1 0 0 success success exclude
1 0 0 deny deny exclude
0 0 0 success success keep
1 1 0 success success keep
1 0 1 success success keep
1 0 0 success deny keep
1 0 0 inconclusive success keep
1 0 0 success inconclusive keep
1 0 0 deny success keep" "$excl_out" "STR-8 / UI-4: exclusion needs junk accepted AND no failed control AND no skip AND legs-only no_token_delta|not_readable"
# FR1-1: a deadline-skipped leg marks its shape skipped (git and HTTP leg kinds), with no call made.
skip_out="$(env -u RUNNER_DEBUG bash -c '
  set -uo pipefail
  source "$1" >/dev/null 2>&1 || { echo SOURCE_FAILED; exit 0; }
  MEASURE_START=$SECONDS; MEASURE_DEADLINE_S=0
  SHAPE_SKIPPED=0; SHAPE_WIRING=ok; git_leg parent token >/dev/null; printf "git:%s:%s\n" "$SHAPE_SKIPPED" "$SHAPE_WIRING"
  SHAPE_SKIPPED=0; SHAPE_WIRING=unproven; http_leg commit parent anon >/dev/null; printf "http:%s:%s\n" "$SHAPE_SKIPPED" "$SHAPE_WIRING"
' _ "$PROBE" 2>&1)" || true
assert_eq "git:1:skipped
http:1:unproven" "$skip_out" "FR1-1 / CQ-13: a deadline skip sets SHAPE_SKIPPED=1 in git_leg and http_leg, and keeps a measured unproven"

# ---- Unit rows: which Location is followed (#14599) -------------------------------------------------------
LOC_DIR="$TMP_ROOT/loc"
assert_fixture_dir "$LOC_DIR"
mkdir -p "$LOC_DIR"
LOC_REPO="jikig-ai/mu1-fixture"
LOC_OK="https://codeload.github.com/${LOC_REPO}/legacy.tar.gz/${FS}"
loc_row() { # <label> <expected "rc REPLY"> [header line ...]
  local label="$1" want="$2" got
  shift 2
  { printf 'HTTP/2 302\r\nx-ratelimit-limit: 5000\r\n'; (( $# == 0 )) || printf '%s\r\n' "$@"; printf '\r\n'; } > "$LOC_DIR/hdr"
  got="$(env -u RUNNER_DEBUG bash -c '
    source "$1" >/dev/null 2>&1 || { echo SOURCE_FAILED; exit 0; }
    REPLY=unset; rc=0; fr_s2_follow_url "$2" "$3" "$4" || rc=$?
    printf "%s %s\n" "$rc" "$REPLY"' _ "$PROBE" "$LOC_DIR/hdr" "$LOC_REPO" "$FS" 2>/dev/null)" || true
  assert_eq "$want" "$got" "follow URL: ${label}"
}
loc_row "the bare archive URL is accepted" "0 $LOC_OK" "location: $LOC_OK"
loc_row "a capitalised header name is accepted" "0 $LOC_OK" "Location: $LOC_OK"
loc_row "a grant query is accepted" "0 ${LOC_OK}?token=AbC123" "location: ${LOC_OK}?token=AbC123"
loc_row "no Location" "1 location_missing"
loc_row "the valid Location twice" "1 location_repeated" "location: $LOC_OK" "location: $LOC_OK"
loc_row "an empty value" "1 location_refused" "location:"
loc_row "plain http" "1 location_refused" "location: http://${LOC_OK#https://}"
loc_row "another host" "1 location_refused" "location: https://codeload.github.com.example.invalid/${LOC_REPO}/legacy.tar.gz/${FS}"
loc_row "userinfo" "1 location_refused" "location: https://x@${LOC_OK#https://}"
loc_row "another repo" "1 location_refused" "location: https://codeload.github.com/jikig-ai/mu1-fixture-fork/legacy.tar.gz/${FS}"
loc_row "another SHA" "1 location_refused" "location: https://codeload.github.com/${LOC_REPO}/legacy.tar.gz/${FB}"
loc_row "text after the URL" "1 location_refused" "location: ${LOC_OK} x"
loc_row "an empty query" "1 location_refused" "location: ${LOC_OK}?"
loc_row "a query with a quote" "1 location_refused" "location: ${LOC_OK}?token=a\"b"
loc_row "a query with a backslash" "1 location_refused" "location: ${LOC_OK}?token=a\\b"
loc_row "a query with a space" "1 location_refused" "location: ${LOC_OK}?token=a b"
assert_eq "off" "$(env -u RUNNER_DEBUG SHELLOPTS=allexport bash -c 'source "$1" >/dev/null 2>&1; [[ $- == *a* ]] && echo on || echo off' _ "$PROBE")" "an inherited allexport is switched off, so no secret local is exported"

# ---- Unit rows: the class of every (API code, Location, codeload code, magic) answer (#14599) --------------
# The probe's own request functions run against the stub curl; only the answers are given.
ATT_DIR="$TMP_ROOT/att"
assert_fixture_dir "$ATT_DIR"
mkdir -p "$ATT_DIR/state"
# Columns: API code, curl exit, Location count, codeload code, body (gz|text), then the wanted
# class|follow|requests to codeload|printed http code.
ATT_ROWS='302 0 1 200 gz success|200|1|302
302 0 1 200 text inconclusive|200_not_gzip|1|302
302 0 1 404 gz deny|404|1|302
302 0 1 206 gz inconclusive|206|1|302
302 0 1 401 text inconclusive|401|1|302
302 0 1 403 text inconclusive|403|1|302
302 0 1 410 text inconclusive|410|1|302
302 0 1 429 text inconclusive|429|1|302
302 0 0 404 text inconclusive|location_missing|0|302
302 0 2 404 text inconclusive|location_repeated|0|302
301 0 1 404 text inconclusive||0|301
307 0 1 404 text inconclusive||0|307
308 0 1 404 text inconclusive||0|308
200 0 0 404 gz success||0|200
404 0 0 200 gz deny||0|404
404 18 0 200 gz inconclusive||0|000'
att_n=0
while read -r a x n c b _; do
  att_n=$((att_n + 1))
  printf '{"answers":{"api":[%s,%s,%s,"%s"],"codeload":[%s,0,0,"%s"]}}\n' "$a" "$x" "$n" "$b" "$c" "$b" > "$ATT_DIR/row${att_n}.json"
done <<<"$ATT_ROWS"
att_out="$(env -u RUNNER_DEBUG PATH="$STUB_BIN:$PATH" STUB_MINT_TOKEN="$CANARY_TOKEN" bash -c '
  source "$1" >/dev/null 2>&1 || { echo SOURCE_FAILED; exit 0; }
  STATE_DIR="$2/state"; FR_S2_TOKEN="$STUB_MINT_TOKEN"
  for ((i = 1; i <= $3; i++)); do
    export STUB_SCENARIO="$2/row$i.json" STUB_LOG="$2/row$i.log"
    http_attempt codeload token "$API/repos/$PARENT_REPO/tarball/$4" "$4" "$PARENT_REPO"
    printf "%s|%s|%s|%s\n" "$LEG_CLASS" "$LEG_FOLLOW" "$(grep -c codeload.github.com "$STUB_LOG")" "$REPLY"
    for f in "$STATE_DIR"/*; do [[ -e "$f" ]] && left="${left:-}$i "; done
  done
  printf "left=%s\n" "${left:-none}"' _ "$PROBE" "$ATT_DIR" "$att_n" "$FS" 2>&1)" || true
att_n=0
while read -r a x n c b want; do
  att_n=$((att_n + 1))
  assert_eq "$want" "$(sed -n "${att_n}p" <<<"$att_out")" "codeload answer: api=${a} exit=${x} locations=${n} codeload=${c} body=${b}"
done <<<"$ATT_ROWS"
assert_eq "left=none" "$(tail -n 1 <<<"$att_out")" "codeload answers: every attempt wipes its header and body files, followed or not"

# ---- Unit rows: verdict table and precedence (the script sourced, functions only) -------------------------
unit_out="$(env -u RUNNER_DEBUG bash -c '
  set -uo pipefail
  source "$1" >/dev/null 2>&1 || { echo SOURCE_FAILED; exit 0; }
  sv() { fr_s2_shape_verdict "$@"; printf "%s\n" "$REPLY"; }
  sv 0 ok success success; sv 0 ok success deny; sv 0 ok deny success; sv 0 ok deny deny
  sv 1 ok success success; sv 0 unproven success deny; sv 0 ok inconclusive success; sv 0 ok success inconclusive
  sv 0 skipped success deny; sv 0 unproven success success; sv 1 unproven success deny
  rd() { fr_s2_reduce "$@"; printf "%s\n" "$REDUCED"; }
  rd no_token_delta not_readable token_delta inconclusive; rd no_token_delta not_readable inconclusive
  rd no_token_delta not_readable; rd no_token_delta no_token_delta; rd; rd not_readable not_readable
' _ "$PROBE" 2>&1)" || true
assert_eq "no_token_delta
token_delta
inconclusive
not_readable
inconclusive
token_delta
inconclusive
inconclusive
token_delta
inconclusive
inconclusive
token_delta
inconclusive
no_token_delta
no_token_delta
inconclusive
not_readable" "$unit_out" "verdict table (11 rows: success:deny is token_delta whatever the wiring, a failed control still gates) and run precedence token_delta > inconclusive > no_token_delta > not_readable; empty -> inconclusive"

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
  local state; state="$(mktemp -d "$GITW/state-XXXXXXXX")" || { printf 'mktemp failed'; return; }
  env -u RUNNER_DEBUG bash -c 'source "$1" >/dev/null 2>&1 || exit 99; STATE_DIR="$2"; mkdir -p "$STATE_DIR"; rc=0
    fr_s2_sha_absent_from_mirror "$3" "$4" || rc=$?; printf "%s" "$rc"' _ "$PROBE" "$state" "$1" "$2"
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
    STUB_STATE="$CASE/state" STUB_LOG="$CASE/calls.log" STUB_MINT_TOKEN="$CANARY_TOKEN" STUB_AMBIENT="$STUB_AMBIENT" \
    "${BOOT_ENV[@]}" bash "${BOOT_UNDER_TEST:-$BOOTSTRAP}" "$2" >"$CASE/out.$2" 2>"$CASE/err.$2" || RC=$?
  OUT="$(cat "$CASE/out.$2" "$CASE/err.$2")"
  SCEN_COUNT=$((SCEN_COUNT + 1))
  CASES_RUN["$CASE"]=1
  cat "$CASE/out.$2" "$CASE/err.$2" >> "$ALL_OUT"
}
BOOT_UNDER_TEST=""
BOOT_ENV=()
# run_hint NAME HINT SCENARIO_JSON — run a printed fix=/rerun= command VERBATIM (bash -c from the repo root)
# against the stubs, once it has the one allowed shape.
HINT_RE='^bash scripts/fr-s2-fixture-bootstrap\.sh [a-z]+$'
run_hint() {
  CASE="$TMP_ROOT/boot-$1"
  assert_fixture_dir "$CASE"
  mkdir -p "$CASE/state" "$CASE/tmp"
  printf '%s\n' "$3" > "$CASE/scenario.json"
  RC=0
  if [[ "$2" =~ $HINT_RE ]]; then
    (cd "$REPO_ROOT" && env -u RUNNER_DEBUG PATH="$STUB_BIN:$PATH" TMPDIR="$CASE/tmp" STUB_SCENARIO="$CASE/scenario.json" \
      STUB_STATE="$CASE/state" STUB_LOG="$CASE/calls.log" STUB_MINT_TOKEN="$CANARY_TOKEN" STUB_AMBIENT="$STUB_AMBIENT" \
      bash -c "$2" >"$CASE/out.hint" 2>"$CASE/err.hint") || RC=$?
  else
    printf 'hint has the wrong shape\n' >"$CASE/out.hint"; : >"$CASE/err.hint"; RC=99
  fi
  OUT="$(cat "$CASE/out.hint" "$CASE/err.hint")"
  SCEN_COUNT=$((SCEN_COUNT + 1))
  CASES_RUN["$CASE"]=1
  cat "$CASE/out.hint" "$CASE/err.hint" >> "$ALL_OUT"
}
hint_of() { sed -n 's/.* \(fix\|rerun\)="\([^"]*\)"$/\2/p' "$1" | head -1; }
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

# F3 / AN-5 / CQ-10: each printed remediation is a command an agent runs VERBATIM. Take the hint from the probe's
# own output, pin it per drift reason, and run it as printed (bash -c, repo root).
hint_missing="$(hint_of "$TMP_ROOT/probe-drift-missing/out.measure")"
hint_file="$(hint_of "$TMP_ROOT/probe-drift-file/out.measure")"
assert_eq "bash ${BOOT_REL} fork|bash ${BOOT_REL} fork" "${hint_missing}|${hint_file}" "F3: fork_missing and file_missing (404) print the bootstrap's fork subcommand"
run_hint hint-missing "$hint_missing" '{}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP fork=created" "AN-5: the fork_missing hint, run verbatim, creates the fork"
run_hint hint-file "$hint_file" '{"gh_fork":'"$FORK_JSON"'}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP fork=exists" "AN-5: the file_missing hint, run verbatim, repairs the existing fork"
assert_eq "1" "$(count_calls $'^gh\tapi\t-X\tPUT\trepos/jikig-ai/mu1-fixture-fork/contents/fr-s2/fork-only.txt')" "F3: ... by writing the missing file"
# AN-6: the bootstrap's own not_ready hint names `fork` (the subcommand that re-polls the fork), and runs verbatim.
run_boot not-ready fork '{"gh_fork":'"$FORK_JSON"',"gh_ref_missing":true}'
assert_eq "1|FR_S2_BOOTSTRAP fork=not_ready rerun=\"bash ${BOOT_REL} fork\"" "${RC}|$(grep -E '^FR_S2_BOOTSTRAP fork=' <<<"$OUT")" "AN-6: a fork whose branch never appears -> fork=not_ready with the rerun=\"... fork\" command"
assert_eq "0" "$(calls | grep -cE "$MUTATING" || true)" "AN-6: not_ready makes zero mutating calls"
run_hint not-ready-rerun "$(hint_of "$TMP_ROOT/boot-not-ready/out.fork")" '{"gh_fork":'"$FORK_JSON"'}'
assert_contains "$OUT" "FR_S2_BOOTSTRAP fork=exists" "AN-6: the not_ready rerun hint, run verbatim once the fork is ready, completes"
# AN-8: the second not_ready site (the branch ref exists but carries no 40-hex .object.sha) prints the same command.
run_boot not-ready-sha fork '{"gh_fork":'"$FORK_JSON"',"gh_ref_bad_sha":true}'
assert_eq "1|FR_S2_BOOTSTRAP fork=not_ready rerun=\"bash ${BOOT_REL} fork\"|0" "${RC}|$(grep -E '^FR_S2_BOOTSTRAP fork=' <<<"$OUT")|$(calls | grep -cE "$MUTATING" || true)" "AN-8: a ref with no object sha -> fork=not_ready with the rerun=\"... fork\" command, zero mutating calls"
# SEC2-1 / PAT-12: the bootstrap's anonymous mirror clone runs under the probe's contract in the hostile environment.
BOOT_ENV=("${NET_ENV[@]}")
run_boot net-env fork '{}'
BOOT_ENV=()
assert_eq "0|1" "${RC}|$(count_calls $'^git\tclone\t')" "PAT-12: the bootstrap completes under the hostile environment, through its mirror clone"
assert_eq "0" "$(calls | grep -E '^git'$'\t' | grep -vcE $'\tsslverify=true\tproxyoff=1\tenvleak=-\t' || true)" "PAT-12: every bootstrap git call keeps TLS verification on and the proxy off (the template's URL-scoped config never reaches it) and inherits no variable of the scrubbed families"

# SF1: an inherited, exported `val` (a same-named job env) must not turn the relay's Doppler values into exports.
val=inherited run_boot relay relay "$DOPPLER_VALUES"
assert_eq "0" "$RC" "relay exits 0"
assert_eq "0" "$(calls | grep -c 'tok_env=1' || true)" "SF1: an inherited exported val carries no Doppler value into gh, jq or doppler"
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
# F14: the relayed names are exactly the secrets the workflow's measure step reads (derived from its YAML).
WF_SECRET_NAMES="$(python3 -I - "$WORKFLOW" <<'PY'
import sys, yaml
steps = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["jobs"]["probe"]["steps"]
env = steps[1].get("env") or {} if len(steps) > 1 else {}
print(",".join(sorted(k for k in env if k != "FR_S2_JOB_TOKEN")))
PY
)" || WF_SECRET_NAMES=""
set_names() { calls | awk -F'\t' '$1 == "gh" && $2 == "secret" && $3 == "set" { print $4 }' | sort | paste -sd, -; }
assert_eq "FR_S2_GITHUB_APP_ID,FR_S2_GITHUB_APP_PRIVATE_KEY,FR_S2_MU1_FIXTURE_INSTALLATION_ID" "$WF_SECRET_NAMES" "F14: the workflow's measure step reads three FR_S2_* secrets"
assert_eq "$WF_SECRET_NAMES" "$(set_names)" "F14: relay writes exactly the secret names the workflow reads"
BOOT_UNDER_TEST="$TMP_ROOT/boot-mut-names.sh"
sed 's/^readonly RELAY_TARGETS=(FR_S2_GITHUB_APP_ID /readonly RELAY_TARGETS=(FR_S2_APP_ID /' "$BOOTSTRAP" > "$BOOT_UNDER_TEST"
run_boot relay-mut-names relay "$DOPPLER_VALUES"
BOOT_UNDER_TEST=""
assert_contains "$OUT" "FR_S2_BOOTSTRAP relay=ok" "F14 mutant: the bootstrap's own self-referential list check stays green"
assert_eq "true" "$([[ -n "$(set_names)" && "$(set_names)" != "$WF_SECRET_NAMES" ]] && echo true || echo false)" "F14 mutant: a renamed relay target is caught by the workflow-derived comparison"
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
# F4 / F12: across every non-mutant scenario, no git call was refused and no child inherited a credential global.
refused=0; tokenv=0; scanned=0; tracked=0; gitleak=0
for f in "$TMP_ROOT"/probe-*/calls.log "$TMP_ROOT"/boot-*/calls.log; do
  [[ -f "$f" && "$f" != */probe-mut-* ]] || continue
  scanned=$((scanned + 1))
  refused=$((refused + $(grep -c '^git-refused' "$f" || true)))
  tokenv=$((tokenv + $(grep -c 'tok_env=1' "$f" || true)))
  gitleak=$((gitleak + $(grep -E '^git'$'\t' "$f" | grep -vcE $'\tsslverify=true\tproxyoff=1\tenvleak=-\t' || true)))
done
assert_eq "0" "$gitleak" "SEC2-1: in every non-mutant scenario, every git call ran with TLS verification on, the proxy off and a closed environment"
for c in "${!CASES_RUN[@]}"; do
  [[ "$c" != */probe-mut-* && -f "$c/calls.log" ]] && tracked=$((tracked + 1))
done
assert_eq "0|0" "${refused}|${tokenv}" "F4/F12: no scenario's git call used an unmodeled credential env; no child inherited a credential global"
# TD-9: the glob above saw every non-mutant case that logged a call (a renamed CASE dir would scan zero files).
assert_eq "true" "$([[ "$scanned" -eq "$tracked" && "$scanned" -ge 60 ]] && echo true || echo false)" "TD-9: the aggregate scanned ${scanned} call logs, every one of the ${tracked} non-mutant cases that made a call (floor 60)"

# F3 / AN-5: every fix=/rerun= hint printed by any scenario, or written into the bootstrap, is exactly
# `"bash scripts/fr-s2-fixture-bootstrap.sh <subcommand>"` (quoted, runnable as printed) and names a subcommand of
# the bootstrap's own usage list (read from its usage line, not a literal).
hints_bad() { # <file> <usage csv>
  python3 -I - "$1" "$2" <<'PY'
import re, sys
# Comment lines document the hint format; only code and output lines carry hints.
text = "\n".join(l for l in open(sys.argv[1], encoding="utf-8", errors="replace").read().splitlines() if not l.lstrip().startswith("#"))
subs = set(filter(None, sys.argv[2].split(",")))
hints = [m.end() for m in re.finditer(r"\b(?:fix|rerun)=", text)]
bad = []
for end in hints:
    m = re.match(r'"bash scripts/fr-s2-fixture-bootstrap\.sh ([a-z]+)"(?=\s|\'|$)', text[end:])
    if not m or m.group(1) not in subs:
        bad.append(text[end:end + 60].split("\n")[0])
print(f"hints={len(hints)} bad={'|'.join(bad)}")
PY
}
USAGE_SUBS="$(env -u RUNNER_DEBUG PATH="$STUB_BIN:$PATH" bash "$BOOTSTRAP" 2>/dev/null | sed -n 's/^FR_S2_BOOTSTRAP setup=usage subcommands=//p' || true)"
assert_eq "fork,relay,retire,all" "$USAGE_SUBS" "F3: the bootstrap's usage line lists its subcommands"
assert_eq "hints=4 bad=" "$(hints_bad "$ALL_OUT" "$USAGE_SUBS")" "F3: the four printed hints (two fix=, two rerun=) are runnable and name an existing subcommand"
assert_eq "hints=2 bad=" "$(hints_bad "$BOOTSTRAP" "$USAGE_SUBS")" "F3: both rerun= hints in the bootstrap are runnable and name an existing subcommand"
HINT_MUT="$TMP_ROOT/hint-mut.txt"
printf '%s\n' "FR_S2 setup=fixture_drift reason=wrong_author fix=${BOOT_REL}:fork" \
  "FR_S2_BOOTSTRAP fork=not_ready rerun=\"bash ${BOOT_REL} repair\"" > "$HINT_MUT"
assert_eq "hints=2 bad=${BOOT_REL}:fork|\"bash ${BOOT_REL} repair\"" "$(hints_bad "$HINT_MUT" "$USAGE_SUBS")" "F3 mutation row: the old script:sub form, or an unknown subcommand, is caught"

SCEN_FLOOR=113
assert_eq "$SCEN_FLOOR" "$SCEN_COUNT" "canary property ran over exactly ${SCEN_FLOOR} scenarios"
unmasked="$(grep -v '^::add-mask::' "$ALL_OUT" || true)"
leaks=""
for v in "$CANARY_TOKEN" "$JOB_CANARY" "$PEM_CANARY_LINE" "$DOPPLER_INST_CANARY" "PRIVATE KEY-----" "$basic"; do
  [[ "$unmasked" == *"$v"* ]] && leaks+=" ${v:0:6}"
done
assert_eq "" "$leaks" "no canary token, job token, PEM byte or Basic value in any scenario's stdout/stderr"
# The Location is no output at all: not on a mask line (which the check above skips), and not without its query.
assert_eq "0|0" "$(grep -cF "$GRANT_CANARY" "$ALL_OUT" || true)|$(grep -cF 'legacy.tar.gz' "$ALL_OUT" || true)" "no line of any scenario, mask lines included, holds a grant or a followed Location"
bad_lines="$(grep -vE '^(FR_S2 |FR_S2_BOOTSTRAP |::add-mask::|::error::FR_S2 |::error::FR_S2_BOOTSTRAP |bc_curl: |SOLEUR_CREDENTIAL_REFUSED )' "$ALL_OUT" | grep -v '^+' | head -3 || true)"
assert_eq "" "$bad_lines" "every output line of every scenario is fixed vocabulary"

MIN_TESTS=451
print_results "$MIN_TESTS"
