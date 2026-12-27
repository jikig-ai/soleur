#!/usr/bin/env bash
# scheduled-keyward-host-watch.test.sh — Guard 8 (`keyward-host-bump` issue lifecycle) and the T9 shape of
# .github/workflows/scheduled-keyward-host-watch.yml (keyward slice B-2, #13890, ADR-341).
#
# The watcher reads external text (go.dev JSON, the module proxy, govulncheck output) and files GitHub issues from
# it. Grep-shaped checks pin spelling, not decisions, so the two decision steps (`scan`, `file`) are extracted with
# PyYAML and executed under the runner's own shell (`bash --noprofile --norc -eo pipefail`) against stub `gh`,
# `curl` and `go` binaries. The stub `gh` REFUSES any argv it was not told to expect (a `--search` dedupe, an
# unknown verb), writing the refusal to a file every row checks.
#
# Static rows (S*) pin the workflow shape the plan names; behavioural rows (B*, C*) run the steps; mutation rows (M*)
# re-run a row against a deliberately broken copy and require it to go RED, so each guard is proved to bite.
#
# Threat model (static + behavioural guard): accidental regression on a repo-owned workflow.
# - Static shape (`shape.py`) pins job/step allowlists, YAML env isolation, zero `go run`, single native `go install`
#   before the arch loop, and `CGO_ENABLED=0 GOOS=linux GOARCH="$arch"` execution of `"$out/bin/govulncheck"` inside it.
# - Behavioural (`run_scan`, `run_file`, `run_lp`) executes the real extracted scripts against argv/env-refusing stubs.
# - Stated residuals: deliberate obfuscation (e.g. `eval`/`bash -c` hiding `go run` behind an unexercised env gate)
#   and third-party action bodies (`actions/checkout`, `actions/setup-go`, `./.github/actions/sentry-heartbeat`) are
#   outside this local test harness and covered by code review + live runner execution.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../../.." && pwd)"
WF="$ROOT/.github/workflows/scheduled-keyward-host-watch.yml"

PASS=0; FAIL=0; FAILURES=()
pass() { echo "  pass: $1"; PASS=$((PASS+1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); FAILURES+=("$1"); }

finish() {
  echo ""
  echo "Results: $PASS passed, $FAIL failed"
  if [[ "$FAIL" -gt 0 ]]; then
    printf '  - %s\n' "${FAILURES[@]}"
    exit 1
  fi
  exit 0
}

TMP="$(mktemp -d)" || exit 2
trap 'rm -rf "$TMP"' EXIT

echo "=== scheduled-keyward-host-watch (Guard 8, T9) ==="
if [[ ! -f "$WF" ]]; then
  fail "the workflow exists at .github/workflows/scheduled-keyward-host-watch.yml"
  finish
fi

# ── static shape ─────────────────────────────────────────────────────────────────────────────────────────────
# One python checker, called on the real file and on mutated copies (M rows). Prints one line per violated row
# key and exits 1 when any row is violated.
cat > "$TMP/shape.py" <<'PY'
import re, sys, yaml
path = sys.argv[1]
raw = open(path, encoding="utf-8").read()
doc = yaml.safe_load(raw)
on = doc.get("on", doc.get(True))
bad = []
def need(key, cond):
    if not cond: bad.append(key)
head = "\n".join(raw.splitlines()[:5])
need("S1-marker", "<!-- gate-override: new-scheduled-cron-prefer-inngest -->" in head)
crons = [c.get("cron") for c in (on or {}).get("schedule", []) or []]
need("S2-one-daily-cron", len(crons) == 1 and re.fullmatch(r"\d{1,2} \d{1,2} \* \* \*", crons[0] or "") is not None)
need("S2-dispatch", "workflow_dispatch" in (on or {}))
need("S2-no-other-trigger", set((on or {}).keys()) <= {"schedule", "workflow_dispatch"})
need("S2-permissions", doc.get("permissions") == {"contents": "read"})
jobs = doc.get("jobs", {})
need("S3-jobs", set(jobs) == {"watch", "chain-probe", "heartbeat"})
# issues: write on the filing job only (K4.4).
need("S2-issues-write-watch-only", (jobs.get("watch") or {}).get("permissions") == {"contents": "read", "issues": "write"}
     and all("issues" not in ((j or {}).get("permissions") or {}) for n, j in jobs.items() if n != "watch"))
for name, job in jobs.items():
    need(f"S11-timeout-{name}", isinstance(job.get("timeout-minutes"), int) and job["timeout-minutes"] <= 15)
    for st in job.get("steps", []):
        body = st.get("run")
        if body is None: continue
        first = next((l.strip() for l in body.splitlines() if l.strip() and not l.strip().startswith("#")), "")
        need(f"S7-errexit-{name}/{st.get('id') or st.get('name')}", first == "set -euo pipefail")
        need(f"S8-no-expression-in-run-{name}/{st.get('id') or st.get('name')}", "${{" not in body)
def logical_lines(script):
    raw_lines = [l for l in (script or "").splitlines() if l.strip() and not l.lstrip().startswith("#")]
    out = []
    cur = ""
    for l in raw_lines:
        cur = (cur + " " + l.lstrip()) if cur else l.strip()
        if cur.endswith("\\"):
            cur = cur[:-1].rstrip()
        else:
            out.append(cur)
            cur = ""
    if cur:
        out.append(cur)
    return out

def strip_quotes(s):
    return re.sub(r"'[^']*'|\"(?:\\.|[^\"\\])*\"", '""', s)

def strip_inline_comment(s):
    return re.sub(r"\s+#.*$", "", s)

def uses_ok(step_list, allowed_prefixes):
    for st in step_list:
        u = st.get("uses")
        if u is not None and not any(str(u).startswith(p) for p in allowed_prefixes):
            return False
    return True

GO_ENV_FORBIDDEN = {"GOOS", "GOARCH", "GOBIN", "GOENV", "GOFLAGS", "CGO_ENABLED"}
watch = jobs.get("watch", {})
steps = watch.get("steps", [])
ids = [s.get("id") for s in steps]
scan = next((s for s in steps if s.get("id") == "scan"), {})
filing = next((s for s in steps if s.get("id") == "file"), {})
need("S3-watch-steps",
     uses_ok(steps, ("actions/checkout@", "actions/setup-go@"))
     and [s.get("id") for s in steps if "run" in s] == ["scan", "file"])
need("S4-no-go-env-override",
     all(not (GO_ENV_FORBIDDEN & set(((obj or {}).get("env") or {}).keys())) for obj in (doc, watch, scan)))
sb = scan.get("run", "") or ""
sb_lines = logical_lines(sb)
sb_code = "\n".join(sb_lines)
all_run_lines = [l for j in jobs.values() for st in j.get("steps", []) for l in logical_lines(st.get("run") or "")]
need("S4-govulncheck-pinned", "golang.org/x/vuln/cmd/govulncheck@v1.10.0" in sb_code)
need("S4-govulncheck-symbol", "-scan symbol" in sb_code and "-format json" in sb_code)
need("S4-both-arches", re.search(r"^for arch in amd64 arm64; do$", sb_code, re.M) is not None and "GOOS=linux" in sb_code)
GO_RUN_RE = re.compile(r"\bgo\s+(?:-[^\s]+\s+(?:[^-\s]\S*\s+)?)*run\b")
GO_INSTALL_RE = re.compile(r"\bgo\s+(?:-[^\s]+\s+(?:[^-\s]\S*\s+)?)*install\b")
need("S4-no-go-run", all(GO_RUN_RE.search(strip_quotes(l)) is None for l in all_run_lines))
loop_start_idx = next((i for i, l in enumerate(sb_lines) if re.match(r"^for arch in amd64 arm64; do$", l)), None)
install_count_all = sum(len(GO_INSTALL_RE.findall(strip_quotes(l))) for l in all_run_lines)
install_sb_idxs = [i for i, l in enumerate(sb_lines) if GO_INSTALL_RE.search(strip_quotes(l))]
inst_ok = False
if install_count_all == 1 and len(install_sb_idxs) == 1 and loop_start_idx is not None and install_sb_idxs[0] < loop_start_idx:
    toks = strip_inline_comment(sb_lines[install_sb_idxs[0]]).split()
    i = 0
    unsets = set()
    assigns = {}
    if i < len(toks) and toks[i] == "env":
        i += 1
        while i < len(toks):
            if toks[i] == "-u" and i + 1 < len(toks):
                unsets.add(toks[i + 1]); i += 2
            elif "=" in toks[i] and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", toks[i]):
                k, v = toks[i].split("=", 1)
                assigns[k] = v; i += 1
            else:
                break
    inst_ok = (
        {"GOOS", "GOARCH"} <= unsets
        and assigns.get("GOENV") == "off"
        and assigns.get("GOFLAGS") == ""
        and assigns.get("GOBIN") == '"$out/bin"'
        and "GOOS" not in assigns
        and "GOARCH" not in assigns
        and toks[i : i + 3] == ["go", "install", "golang.org/x/vuln/cmd/govulncheck@v1.10.0"]
    )
need("S4-govulncheck-install", inst_ok)
loop_end_idx = None
if loop_start_idx is not None:
    depth = 1
    for i in range(loop_start_idx + 1, len(sb_lines)):
        l = strip_inline_comment(sb_lines[i])
        opens = re.match(r"^(?:for|while|until)\b", l) is not None
        closes = re.search(r"(?:^|[;\s])done(?:\s|$)", l) is not None
        if opens and not closes:
            depth += 1
        elif closes and not opens:
            depth -= 1
            if depth == 0:
                loop_end_idx = i
                break
exec_ok = False
if loop_start_idx is not None and loop_end_idx is not None:
    for raw_l in sb_lines[loop_start_idx + 1 : loop_end_idx]:
        l = strip_inline_comment(raw_l)
        toks = l.split()
        i = 0
        assigns = {}
        while i < len(toks) and "=" in toks[i] and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", toks[i]):
            k, v = toks[i].split("=", 1)
            assigns[k] = v; i += 1
        if (
            assigns.get("CGO_ENABLED") == "0"
            and assigns.get("GOOS") == "linux"
            and assigns.get("GOARCH") == '"$arch"'
            and toks[i : i + 6] == ['"$out/bin/govulncheck"', "-scan", "symbol", "-format", "json", "./..."]
        ):
            exec_ok = True
            break
need("S4-govulncheck-exec-binary", exec_ok)
need("S4-go-dl-json", "https://go.dev/dl/?mode=json" in sb_code)
need("S4-age-latest", "https://proxy.golang.org/filippo.io/age/@latest" in sb_code)
need("S9-file-after-scan", "scan" in ids and "file" in ids and ids.index("file") > ids.index("scan"))
cond = str(filing.get("if", ""))
need("S9-file-if-success", "success()" in cond and "steps.scan.outcome == 'success'" in cond)
need("S9-file-if-never-always", not re.search(r"always\(\)|failure\(\)|cancelled\(\)", cond))
fb = filing.get("run", "") or ""
# Run bodies only: the header comment names `--search` to forbid it.
runs = "\n".join((st.get("run") or "") for j in jobs.values() for st in j.get("steps", []))
need("S10-no-search", "--search" not in runs and "gh search" not in runs)
need("S10-list-endpoint", re.search(r"gh issue list --state open --label keyward-host-bump --limit 200 --json number,title", fb) is not None)
need("S10-label-create", re.search(r"gh label create keyward-host-bump\b[^\n]*--force", fb) is not None)
need("S10-body-file", "--body-file" in fb and "--body " not in fb)
fenv = filing.get("env", {}) or {}
need("S10-token-env", fenv.get("GH_TOKEN") == "${{ github.token }}")
cp = jobs.get("chain-probe", {})
cps = [s for s in cp.get("steps", []) if "run" in s]
# The probe body is apps/keyward/host/live-probe.sh (shared with keyward-host.yml); L rows run it.
cpl = [[l.strip() for l in (s.get("run") or "").splitlines() if l.strip() and not l.strip().startswith("#")] for s in cps]
need("S5-chain-probe", cpl == [["set -euo pipefail", "bash apps/keyward/host/live-probe.sh"]]
     and all("working-directory" not in s for s in cps)
     and uses_ok(cp.get("steps", []), ("actions/checkout@", "actions/setup-go@")))
hb = jobs.get("heartbeat", {})
need("S3-heartbeat-steps",
     uses_ok(hb.get("steps", []), ("actions/checkout@", "./.github/actions/sentry-heartbeat"))
     and all("run" not in s for s in hb.get("steps", [])))
need("S6-needs", sorted(hb.get("needs") or []) == ["chain-probe", "watch"])
need("S6-job-always", "always()" in str(hb.get("if", "")))
hbs = [s for s in hb.get("steps", []) if "sentry-heartbeat" in str(s.get("uses", ""))]
need("S6-one-heartbeat-step", len(hbs) == 1)
if hbs:
    h = hbs[0]
    w = h.get("with", {}) or {}
    need("S6-step-always", "always()" in str(h.get("if", "")))
    need("S6-continue-on-error", h.get("continue-on-error") is True)
    need("S6-slug", w.get("monitor-slug") == "scheduled-keyward-host-watch")
    st = str(w.get("status", ""))
    need("S6-status-allowlist", "needs.watch.result == 'success'" in st and "needs.chain-probe.result == 'success'" in st
         and re.search(r"&&\s*'ok'\s*\|\|\s*'error'", st) is not None and "!=" not in st)
for k in bad: print(k)
sys.exit(1 if bad else 0)
PY

shape_out="$(python3 "$TMP/shape.py" "$WF" 2>&1)"; shape_rc=$?
if [[ "$shape_rc" -eq 0 ]]; then
  pass "S1-S11 static shape (marker, triggers, permissions, jobs, pinned tools, errexit, env-only inputs, filing if:, LIST dedupe, chain probe, heartbeat)"
else
  fail "static shape rows violated: $(tr '\n' ' ' <<<"$shape_out")"
fi

# Mutation rows for the static checker: each edit must turn it RED on the row(s) it names.
replace_once() { # replace_once <src> <dst> <old> <new>
  local src="$1" dst="$2" old="$3" new="$4"
  rm -f "$dst"
  python3 - "$src" "$dst" "$old" "$new" <<'PY'
import sys
src = open(sys.argv[1], encoding="utf-8").read()
old, new = sys.argv[3], sys.argv[4]
assert old in src, f"mutation anchor not found: {old!r}"
open(sys.argv[2], "w", encoding="utf-8").write(src.replace(old, new, 1))
PY
}
check_mutated_shape() { # check_mutated_shape <label> <row-key>...
  local label="$1"; shift
  if [[ "$#" -eq 0 ]]; then
    fail "$label (no row keys given)"
    return
  fi
  local out; out="$(python3 "$TMP/shape.py" "$TMP/mut.yml" 2>&1)"
  local k
  for k in "$@"; do
    if ! grep -qx -- "$k" <<<"$out"; then
      fail "$label (checker stayed green on row $k: $out)"
      return
    fi
  done
  pass "$label"
}
mutate_shape() { # mutate_shape <label> <comma-separated-row-keys> <old=>new>
  local label="$1" keys_csv="$2" expr="$3"
  local old="${expr%%=>*}" new="${expr#*=>}"
  replace_once "$WF" "$TMP/mut.yml" "$old" "$new" || { fail "$label (mutation failed)"; return; }
  local -a keys=()
  IFS=',' read -r -a keys <<<"$keys_csv"
  check_mutated_shape "$label" "${keys[@]}"
}
mutate_shape "M1 filing step reachable when scan was skipped/cancelled (if: always()) is RED" \
  "S9-file-if-never-always" "success() && steps.scan.outcome == 'success'=>always() && steps.scan.outcome == 'success' && success()"
mutate_shape "M2 a --search dedupe is RED" "S10-no-search" "--limit 200 --json number,title=>--limit 200 --search keyward --json number,title"
mutate_shape "M3 a missing label create is RED" "S10-label-create" "gh label create keyward-host-bump=>gh label view keyward-host-bump"
mutate_shape "M4 a denylist heartbeat status is RED" "S6-status-allowlist" "needs.watch.result == 'success'=>needs.watch.result != 'failure'"
mutate_shape "M6 the old inline probe (no PASS-line check) is RED" "S5-chain-probe" "bash apps/keyward/host/live-probe.sh=>go test -tags liveprobe -run TestLiveChain ./internal/wire"
mutate_shape "M7 issues: write back at workflow level is RED" "S2-permissions" $'permissions:\n  contents: read\n\njobs:=>permissions:\n  contents: read\n  issues: write\n\njobs:'
mutate_shape "M9 reverting to go run inside the arch loop is RED on S4-no-go-run and S4-govulncheck-exec-binary" \
  "S4-no-go-run,S4-govulncheck-exec-binary" 'CGO_ENABLED=0 GOOS=linux GOARCH="$arch" "$out/bin/govulncheck"=>GOOS=linux GOARCH="$arch" go run golang.org/x/vuln/cmd/govulncheck@v1.10.0'
mutate_shape "M9b a second go run inside the arch loop after a compliant go install is RED" \
  "S4-no-go-run" $'for arch in amd64 arm64; do=>for arch in amd64 arm64; do\n            GOOS=linux GOARCH="$arch" go run golang.org/x/vuln/cmd/govulncheck@v1.10.0 -scan symbol -format json ./...'
rm -f "$TMP/mut.yml"
if python3 - "$WF" "$TMP/mut.yml" <<'PY'
import sys
lines = open(sys.argv[1], encoding="utf-8").readlines()
inst = [i for i, l in enumerate(lines) if "go install golang.org/x/vuln/cmd/govulncheck@v1.10.0" in l]
loop = [i for i, l in enumerate(lines) if "for arch in amd64 arm64; do" in l]
assert len(inst) == 1 and len(loop) == 1 and inst[0] < loop[0], (inst, loop)
end = inst[0]
while end + 1 < len(lines) and lines[end].rstrip().endswith("\\"):
    end += 1
block = lines[inst[0] : end + 1]
del lines[inst[0] : end + 1]
loop_new = next(i for i, l in enumerate(lines) if "for arch in amd64 arm64; do" in l)
lines[loop_new + 1 : loop_new + 1] = ["  " + b for b in block]
open(sys.argv[2], "w", encoding="utf-8").writelines(lines)
PY
then check_mutated_shape "M10a moving go install after for arch in amd64 arm64 is RED" "S4-govulncheck-install"
else fail "M10a moving go install after for arch in amd64 arm64 is RED (mutation failed)"; fi
mutate_shape "M10b setting GOARCH on go install is RED" \
  "S4-govulncheck-install" 'GOBIN="$out/bin" go install=>GOARCH="$arch" GOBIN="$out/bin" go install'
mutate_shape "M10c a second cross-arch go install inside the loop is RED" \
  "S4-govulncheck-install" $'for arch in amd64 arm64; do=>for arch in amd64 arm64; do\n            GOARCH=arm64 GOBIN="$out/bin" go install golang.org/x/vuln/cmd/govulncheck@v1.10.0'
mutate_shape "M11 commenting out go install is RED on S4-govulncheck-install and S4-govulncheck-pinned" \
  "S4-govulncheck-install,S4-govulncheck-pinned" 'env -u GOOS -u GOARCH GOENV=off GOFLAGS= GOBIN="$out/bin" go install=># env -u GOOS -u GOARCH GOENV=off GOFLAGS= GOBIN="$out/bin" go install'
rm -f "$TMP/mut.yml"
if python3 - "$WF" "$TMP/mut.yml" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
for st in doc["jobs"]["watch"]["steps"]:
    if st.get("id") == "scan":
        st["run"] = "set -euo pipefail\n"
yaml.safe_dump(doc, open(sys.argv[2], "w", encoding="utf-8"), sort_keys=False)
PY
then check_mutated_shape "M14 empty scan step body fails S4-govulncheck-install, S4-govulncheck-pinned, and S4-govulncheck-exec-binary (own dispatch)" "S4-govulncheck-install" "S4-govulncheck-pinned" "S4-govulncheck-exec-binary"
else fail "M14 empty scan step body fails S4-govulncheck-install, S4-govulncheck-pinned, and S4-govulncheck-exec-binary (mutation failed)"; fi

# ── behavioural: the `file` step ─────────────────────────────────────────────────────────────────────────────
python3 - "$WF" "$TMP/file.sh" "$TMP/scan.sh" <<'PY' || { fail "could not extract the scan/file step bodies"; finish; }
import sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["jobs"]["watch"]["steps"]
for sid, out in (("file", sys.argv[2]), ("scan", sys.argv[3])):
    body = [s["run"] for s in steps if s.get("id") == sid]
    assert len(body) == 1, (sid, body)
    open(out, "w").write(body[0])
PY

mkdir -p "$TMP/bin"
# stub gh — routed on argv, refusing anything unexpected. STUB_OPEN: a file of open-issue titles (one per line, may
# contain any bytes). STUB_DEFAULT_LIMIT: how many the list returns when --limit is absent (GitHub's default 30).
# STUB_LIST_FAIL=1: the list call errors.
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
refuse() { printf 'stub-gh: %s\n' "$*" >> "$STUB_ERR"; exit 64; }
case " $* " in *" --search "*|*" search "*) refuse "search is forbidden: $*" ;; esac
arg_after() { local k="$1"; shift; local prev=""; for a in "$@"; do [[ "$prev" == "$k" ]] && { printf '%s' "$a"; return; }; prev="$a"; done; }
case "${1:-} ${2:-}" in
  "label create")
    [[ "${3:-}" == keyward-host-bump && " $* " == *" --force "* ]] || refuse "label create: $*"
    touch "$STUB_STATE/label"; exit 0 ;;
  "issue list")
    [[ "$(arg_after --state "$@")" == open && "$(arg_after --label "$@")" == keyward-host-bump \
       && "$(arg_after --json "$@")" == number,title ]] || refuse "issue list argv: $*"
    [[ "${STUB_LIST_FAIL:-}" == 1 ]] && { echo "gh: Bad Gateway (HTTP 502)" >&2; exit 1; }
    lim="$(arg_after --limit "$@")"; [[ -n "$lim" ]] || lim="${STUB_DEFAULT_LIMIT:-30}"
    python3 - "$STUB_OPEN" "$lim" <<'PY'
import json, sys
titles = open(sys.argv[1], encoding="utf-8").read().split("\n") if sys.argv[1] else []
titles = [t for t in titles if t != ""]
print(json.dumps([{"number": i + 1, "title": t} for i, t in enumerate(titles)][: int(sys.argv[2])]))
PY
    exit 0 ;;
  "issue create")
    [[ -f "$STUB_STATE/label" ]] || refuse "issue create before the label exists"
    [[ "$(arg_after --label "$@")" == keyward-host-bump ]] || refuse "create without the label: $*"
    bf="$(arg_after --body-file "$@")"; [[ -n "$bf" && -f "$bf" ]] || refuse "create without --body-file: $*"
    printf '%s\n' "$(arg_after --title "$@")" >> "$STUB_STATE/created"
    cp "$bf" "$STUB_STATE/body.$(wc -l < "$STUB_STATE/created" | tr -d ' ')"
    exit 0 ;;
esac
refuse "unrouted gh call: $*"
STUB
chmod +x "$TMP/bin/gh"

# run_file <findings-titles-file> <open-titles-file> [env...] → rc. One finding per line of the first file.
run_file() {
  local findings="$1" open="$2"; shift 2
  rm -rf "$TMP/state" "$TMP/rt"; mkdir -p "$TMP/state" "$TMP/rt/keyward-watch/findings"
  : > "$TMP/gh.log"; : > "$TMP/stub.err"
  local i=0
  while IFS= read -r t || [[ -n "$t" ]]; do
    i=$((i + 1))
    printf '%s\n' "$t" > "$TMP/rt/keyward-watch/findings/$i.title"
    printf 'detail for %s @someone ```break``` \001\n' "$i" > "$TMP/rt/keyward-watch/findings/$i.detail"
  done < "$findings"
  ( env "$@" GH_LOG="$TMP/gh.log" STUB_ERR="$TMP/stub.err" STUB_STATE="$TMP/state" STUB_OPEN="$open" \
      PATH="$TMP/bin:$PATH" RUNNER_TEMP="$TMP/rt" GH_TOKEN=x GH_REPO=jikig-ai/soleur \
      GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=jikig-ai/soleur GITHUB_RUN_ID=42 \
      GITHUB_STEP_SUMMARY="$TMP/summary" \
      bash --noprofile --norc -eo pipefail "${FILE_BODY:-$TMP/file.sh}" > "$TMP/out.txt" 2>&1 )
}
created() { [[ -f "$TMP/state/created" ]] && wc -l < "$TMP/state/created" | tr -d ' ' || echo 0; }
clean() { [[ ! -s "$TMP/stub.err" ]]; }
why() { printf 'out:%s | stub:%s | gh:%s' "$(tr '\n' ' ' < "$TMP/out.txt")" "$(tr '\n' ' ' < "$TMP/stub.err")" "$(tr '\n' ';' < "$TMP/gh.log")"; }

T_GO="keyward-host: Go go1.27.6 is available (pinned go1.27.5)"
T_AGE="keyward-host: filippo.io/age v1.5.0 is available (pinned v1.4.0)"
printf '%s\n%s\n' "$T_GO" "$T_AGE" > "$TMP/f2"
: > "$TMP/none"

# B1 — nothing open: both findings filed with their exact titles, the label created before the first create.
if run_file "$TMP/f2" "$TMP/none" && clean && [[ "$(created)" == 2 ]] \
   && grep -qxF -- "$T_GO" "$TMP/state/created" && grep -qxF -- "$T_AGE" "$TMP/state/created" \
   && [[ "$(grep -n '^label create' "$TMP/gh.log" | head -1 | cut -d: -f1)" -lt "$(grep -n '^issue create' "$TMP/gh.log" | head -1 | cut -d: -f1)" ]]; then
  pass "B1 two findings, nothing open -> two issues with exact titles, label created first"
else fail "B1 $(why)"; fi

# B2 — the same title already open: nothing filed for it.
printf '%s\n' "$T_GO" > "$TMP/open1"
if run_file "$TMP/f2" "$TMP/open1" && clean && [[ "$(created)" == 1 ]] && grep -qxF -- "$T_AGE" "$TMP/state/created"; then
  pass "B2 an open issue with the same title dedupes (only the other finding is filed)"
else fail "B2 $(why)"; fi

# B3 (must-PASS) — the open title differs only in trailing whitespace: still deduped.
printf '%s   \n' "$T_GO" > "$TMP/open2"
printf '%s\n' "$T_GO" > "$TMP/f1"
if run_file "$TMP/f1" "$TMP/open2" && clean && [[ "$(created)" == 0 ]]; then
  pass "B3 the same title with different trailing whitespace dedupes"
else fail "B3 $(why)"; fi

# B4 — 31 open issues, the match at position 31: deduped only because --limit 200 is passed.
python3 - "$TMP/open31" "$T_GO" <<'PY'
import sys
open(sys.argv[1], "w").write("".join(f"keyward-host: unrelated {i}\n" for i in range(30)) + sys.argv[2] + "\n")
PY
if run_file "$TMP/f1" "$TMP/open31" && clean && [[ "$(created)" == 0 ]]; then
  pass "B4 a match at position 31 of the open list dedupes (--limit 200)"
else fail "B4 $(why)"; fi
# M5 — the same row against a copy without --limit 200 must file a duplicate (proves B4 bites).
sed 's/ --limit 200//' "$TMP/file.sh" > "$TMP/file-nolimit.sh"
if FILE_BODY="$TMP/file-nolimit.sh" run_file "$TMP/f1" "$TMP/open31" && [[ "$(created)" == 1 ]]; then
  pass "M5 without --limit 200 the position-31 match is missed (B4 is not vacuous)"
else fail "M5 the no-limit mutant did not file a duplicate: $(why)"; fi

# B5 — a finding title carrying a control character and U+2028/U+2029 is filed stripped.
printf 'keyward-host: Go go1.27.6\033[31m is available\xe2\x80\xa8 (pinned go1.27.5)\xe2\x80\xa9\n' > "$TMP/fctl"
if run_file "$TMP/fctl" "$TMP/none" && clean && [[ "$(created)" == 1 ]] \
   && ! LC_ALL=C grep -q $'[\x01-\x1f\x7f]' "$TMP/state/created" \
   && ! grep -q $'\xe2\x80\xa8\|\xe2\x80\xa9' "$TMP/state/created"; then
  pass "B5 control characters and U+2028/U+2029 are stripped from a filed title"
else fail "B5 $(why) created=[$(od -c "$TMP/state/created" 2>/dev/null | head -3 | tr '\n' ' ')]"; fi

# B6 — a finding that differs from an open title only in a stripped character does not file twice.
printf 'keyward-host: Go go1.27.6 is available\xe2\x80\xa8 (pinned go1.27.5)\n' > "$TMP/open3"
if run_file "$TMP/f1" "$TMP/open3" && clean && [[ "$(created)" == 0 ]]; then
  pass "B6 an open title differing only in a stripped character dedupes"
else fail "B6 $(why)"; fi

# B7 — the dedupe read fails: the step fails closed and files nothing.
if run_file "$TMP/f2" "$TMP/none" STUB_LIST_FAIL=1; then fail "B7 a failed dedupe read was treated as nothing open"
elif [[ "$(created)" == 0 ]] && clean; then pass "B7 a failed dedupe read fails the step and files nothing"
else fail "B7 $(why)"; fi

# B8 — two findings with the same title in one run file once.
printf '%s\n%s\n' "$T_GO" "$T_GO" > "$TMP/fdup"
if run_file "$TMP/fdup" "$TMP/none" && clean && [[ "$(created)" == 1 ]]; then
  pass "B8 a title repeated within one run is filed once"
else fail "B8 $(why)"; fi

# B9 — the body: tool output fenced, backticks neutralised, no live @-mention, length-capped.
run_file "$TMP/f1" "$TMP/none" >/dev/null 2>&1
b="$TMP/state/body.1"
if [[ -f "$b" ]] && grep -q '^```text$' "$b" && ! grep -q '```break```' "$b" && ! grep -qE '(^|[^`])@someone' "$b" \
   && [[ "$(wc -c < "$b")" -le 6000 ]] && ! LC_ALL=C grep -q $'\x01' "$b"; then
  pass "B9 body fences tool output, neutralises backticks and @-mentions, strips control bytes, stays capped"
else fail "B9 body=[$(head -c 600 "$b" 2>/dev/null | tr '\n' '|')]"; fi

# B10 — zero findings: no list, no label, no create (the step is a no-op).
if run_file "$TMP/none" "$TMP/none" && clean && [[ ! -s "$TMP/gh.log" ]]; then
  pass "B10 zero findings -> no gh call at all"
else fail "B10 $(why)"; fi

# ── behavioural: the `scan` step ─────────────────────────────────────────────────────────────────────────────
# Stubs: curl serves fixture bodies by URL, go serves a govulncheck JSON stream per GOARCH, and both refuse argv they
# were not told to expect. The step runs from a sandbox apps/keyward/host carrying a go.mod in the real shape.
cat > "$TMP/bin/curl" <<'STUB'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >> "$GH_LOG"
out=""; url=""; prev=""
for a in "$@"; do [[ "$prev" == -o ]] && out="$a"; case "$a" in https://*) url="$a" ;; esac; prev="$a"; done
[[ " $* " == *" --proto =https "* ]] || { printf 'stub-curl: no --proto =https: %s\n' "$*" >> "$STUB_ERR"; exit 64; }
case "$url" in
  "https://go.dev/dl/?mode=json") src="$FIX_GODL" ;;
  "https://proxy.golang.org/filippo.io/age/@latest") src="$FIX_AGE" ;;
  *) printf 'stub-curl: unexpected url %s\n' "$url" >> "$STUB_ERR"; exit 64 ;;
esac
[[ -n "$out" ]] || { printf 'stub-curl: no -o\n' >> "$STUB_ERR"; exit 64; }
cp "$src" "$out"
STUB
cat > "$TMP/bin/go" <<'STUB'
#!/usr/bin/env bash
printf 'go GOOS=%s GOARCH=%s GOENV=%s GOFLAGS=%s GOBIN=%s %s\n' "${GOOS:-}" "${GOARCH:-}" "${GOENV:-}" "${GOFLAGS:-}" "${GOBIN:-}" "$*" >> "$GH_LOG"
if [[ "${1:-}" == run ]]; then
  printf 'stub-go: go run is forbidden: %s\n' "$*" >> "$STUB_ERR"
  if [[ -n "${GOARCH:-}" && "${GOARCH}" != amd64 ]]; then
    echo "fork/exec /tmp/go-build/b001/exe/govulncheck: exec format error" >&2
    exit 1
  fi
  if [[ "${STUB_GO_RUN_EXEC_HOST:-0}" == 1 && "${GOARCH:-amd64}" == amd64 \
        && "$*" == "run golang.org/x/vuln/cmd/govulncheck@v1.10.0 -scan symbol -format json ./..." ]]; then
    cat "$FIX_VULN_DIR/amd64.json"
    exit 0
  fi
  exit 64
fi
[[ "$*" == "install golang.org/x/vuln/cmd/govulncheck@v1.10.0" ]] \
  || { printf 'stub-go: unexpected argv: %s\n' "$*" >> "$STUB_ERR"; exit 64; }
[[ -z "${GOOS:-}" && -z "${GOARCH:-}" ]] \
  || { printf 'stub-go: go install must run native (GOOS=%s GOARCH=%s)\n' "${GOOS:-}" "${GOARCH:-}" >> "$STUB_ERR"; exit 64; }
[[ "${GOENV:-}" == off && -z "${GOFLAGS:-}" ]] \
  || { printf 'stub-go: go install requires GOENV=off and empty GOFLAGS (GOENV=%s GOFLAGS=%s)\n' "${GOENV:-}" "${GOFLAGS:-}" >> "$STUB_ERR"; exit 64; }
[[ "${GOBIN:-}" == "$RUNNER_TEMP/keyward-watch/bin" ]] \
  || { printf 'stub-go: go install requires isolated GOBIN=%s/keyward-watch/bin (got %s)\n' "$RUNNER_TEMP" "${GOBIN:-}" >> "$STUB_ERR"; exit 64; }
if [[ "${FIX_INSTALL_RC:-0}" != 0 ]]; then
  printf '%s\n' "${FIX_INSTALL_ERR:-go: install failed}" >&2
  exit "$FIX_INSTALL_RC"
fi
if [[ "${FIX_INSTALL_NO_BIN:-0}" == 1 ]]; then
  [[ -z "${FIX_INSTALL_ERR:-}" ]] || printf '%s\n' "$FIX_INSTALL_ERR" >&2
  exit 0
fi
mkdir -p "$GOBIN"
if [[ "${FIX_INSTALL_BAD_BIN:-}" == dir ]]; then
  [[ -z "${FIX_INSTALL_ERR:-}" ]] || printf '%s\n' "$FIX_INSTALL_ERR" >&2
  mkdir -p "$GOBIN/govulncheck"
  exit 0
elif [[ "${FIX_INSTALL_BAD_BIN:-}" == nonexec ]]; then
  [[ -z "${FIX_INSTALL_ERR:-}" ]] || printf '%s\n' "$FIX_INSTALL_ERR" >&2
  printf '#!/usr/bin/env bash\n' > "$GOBIN/govulncheck"
  chmod 644 "$GOBIN/govulncheck"
  exit 0
fi
cat > "$GOBIN/govulncheck" <<'GVSTUB'
#!/usr/bin/env bash
printf 'govulncheck CGO_ENABLED=%s GOOS=%s GOARCH=%s %s\n' "${CGO_ENABLED:-}" "${GOOS:-}" "${GOARCH:-}" "$*" >> "$GH_LOG"
[[ "$*" == "-scan symbol -format json ./..." ]] \
  || { printf 'stub-govulncheck: unexpected argv: %s\n' "$*" >> "$STUB_ERR"; exit 64; }
[[ "${CGO_ENABLED:-}" == 0 ]] \
  || { printf 'stub-govulncheck: CGO_ENABLED=%s\n' "${CGO_ENABLED:-}" >> "$STUB_ERR"; exit 64; }
[[ "${GOOS:-}" == linux ]] \
  || { printf 'stub-govulncheck: GOOS=%s\n' "${GOOS:-}" >> "$STUB_ERR"; exit 64; }
case "${GOARCH:-}" in
  amd64|arm64) ;;
  *) printf 'stub-govulncheck: GOARCH=%s\n' "${GOARCH:-}" >> "$STUB_ERR"; exit 64 ;;
esac
[[ "${FIX_VULN_RC:-0}" == 0 ]] || { printf '%s\n' "${FIX_VULN_ERR:-govulncheck: internal error}" >&2; exit "$FIX_VULN_RC"; }
cat "$FIX_VULN_DIR/${GOARCH}.json"
GVSTUB
chmod +x "$GOBIN/govulncheck"
STUB
chmod +x "$TMP/bin/curl" "$TMP/bin/go"

SB="$TMP/sb/apps/keyward/host"; mkdir -p "$SB"
printf 'module soleur/keyward-host\n\ngo 1.27.5\n\nrequire filippo.io/age v1.4.0\n\nrequire (\n\tgolang.org/x/sys v0.47.0 // indirect\n)\n' > "$SB/go.mod"
mkdir -p "$TMP/fx"
CFG='{"config":{"protocol_version":"v1.0.0","scanner_name":"govulncheck","scan_level":"symbol"}}'
printf '%s\n' "$CFG" > "$TMP/fx/clean.json"
printf '[{"version":"go1.27.5","stable":true},{"version":"go1.26.9","stable":true}]\n' > "$TMP/fx/godl-current.json"
printf '[{"version":"go1.27.6","stable":true},{"version":"go1.26.10","stable":true}]\n' > "$TMP/fx/godl-patch.json"
printf '[{"version":"go1.29.1","stable":true},{"version":"go1.28.4","stable":true}]\n' > "$TMP/fx/godl-eol.json"
printf '[{"version":"go1.27.6\\u2028@evil","stable":true}]\n' > "$TMP/fx/godl-hostile.json"
printf '{"Version":"v1.4.0","Time":"2026-01-01T00:00:00Z"}\n' > "$TMP/fx/age-current.json"
printf '{"Version":"v1.5.0","Time":"2026-11-01T00:00:00Z"}\n' > "$TMP/fx/age-new.json"
vuln_fixture() { # vuln_fixture <dir> <osv-id> — a symbol-level (reachable) finding on both arches
  mkdir -p "$1"
  for a in amd64 arm64; do
    { printf '%s\n' "$CFG"
      printf '{"osv":{"id":"%s","summary":"crypto/tls: a bad thing @mention ```x```"}}\n' "$2"
      printf '{"finding":{"osv":"%s","trace":[{"module":"stdlib","package":"crypto/tls","function":"Dial"}]}}\n' "$2"
      printf '{"finding":{"osv":"GO-2026-9999","trace":[{"module":"golang.org/x/sys"}]}}\n'
    } > "$1/$a.json"
  done
}
mkdir -p "$TMP/fx/vclean"; cp "$TMP/fx/clean.json" "$TMP/fx/vclean/amd64.json"; cp "$TMP/fx/clean.json" "$TMP/fx/vclean/arm64.json"
vuln_fixture "$TMP/fx/vreach" "GO-2026-4321"
vuln_fixture "$TMP/fx/vbadid" "GO-2026-12a<script>"
mkdir -p "$TMP/fx/vempty"; : > "$TMP/fx/vempty/amd64.json"; : > "$TMP/fx/vempty/arm64.json"

# run_scan <godl> <age> <vulndir> [env...] → rc; findings land in $TMP/rt/keyward-watch/findings
run_scan() {
  local godl="$1" age="$2" vdir="$3"; shift 3
  rm -rf "$TMP/rt"; mkdir -p "$TMP/rt"; : > "$TMP/gh.log"; : > "$TMP/stub.err"; : > "$TMP/ghout"
  ( cd "$SB" && env "$@" GH_LOG="$TMP/gh.log" STUB_ERR="$TMP/stub.err" PATH="$TMP/bin:$PATH" RUNNER_TEMP="$TMP/rt" \
      GITHUB_OUTPUT="$TMP/ghout" GITHUB_STEP_SUMMARY="$TMP/summary" \
      FIX_GODL="$TMP/fx/$godl" FIX_AGE="$TMP/fx/$age" FIX_VULN_DIR="$TMP/fx/$vdir" \
      bash --noprofile --norc -eo pipefail "${SCAN_BODY:-$TMP/scan.sh}" > "$TMP/out.txt" 2>&1 )
}
count() { sed -n 's/^count=//p' "$TMP/ghout" | tail -1; }
titles() { cat "$TMP"/rt/keyward-watch/findings/*.title 2>/dev/null; }

if run_scan godl-current.json age-current.json vclean && clean && [[ "$(count)" == 0 ]] \
   && [[ "$(grep -c '^go GOOS= GOARCH= GOENV=off GOFLAGS= GOBIN=.* install golang\.org/x/vuln/cmd/govulncheck@v1\.10\.0$' "$TMP/gh.log")" == 1 ]] \
   && [[ "$(grep -cxF 'govulncheck CGO_ENABLED=0 GOOS=linux GOARCH=amd64 -scan symbol -format json ./...' "$TMP/gh.log")" == 1 ]] \
   && [[ "$(grep -cxF 'govulncheck CGO_ENABLED=0 GOOS=linux GOARCH=arm64 -scan symbol -format json ./...' "$TMP/gh.log")" == 1 ]]; then
  pass "C1 everything current -> count=0, govulncheck installed once native and ran once each for linux/amd64 and linux/arm64"
else fail "C1 $(why)"; fi

if run_scan godl-patch.json age-current.json vclean && clean && [[ "$(count)" == 1 ]] && [[ "$(titles)" == "$T_GO" ]]; then
  pass "C2 a newer Go patch for the pinned minor -> one finding with the fixed-template title"
else fail "C2 $(why) titles=[$(titles)]"; fi

if run_scan godl-eol.json age-current.json vclean && clean && [[ "$(count)" == 1 ]] \
   && [[ "$(titles)" == "keyward-host: pinned Go go1.27.5 is out of support" ]]; then
  pass "C3 the pinned minor absent from go.dev's supported set -> out-of-support finding"
else fail "C3 $(why) titles=[$(titles)]"; fi

if run_scan godl-current.json age-new.json vclean && clean && [[ "$(count)" == 1 ]] && [[ "$(titles)" == "$T_AGE" ]]; then
  pass "C4 a newer filippo.io/age -> one finding"
else fail "C4 $(why) titles=[$(titles)]"; fi

if run_scan godl-current.json age-current.json vreach && clean && [[ "$(count)" == 1 ]] \
   && [[ "$(titles)" == "keyward-host: govulncheck GO-2026-4321 is reachable" ]]; then
  pass "C5 a reachable symbol on both arches -> ONE finding; a module-only finding is not filed"
else fail "C5 $(why) titles=[$(titles)]"; fi

if run_scan godl-current.json age-current.json vbadid; then fail "C6 a reachable finding whose id fails the regex parsed to zero findings and the step stayed green"
elif clean && [[ -z "$(titles)" ]] \
     && grep -qF '::error::govulncheck reported 1 reachable finding(s) and none carries a GO-YYYY-NNNN id' "$TMP/out.txt"; then
  pass "C6 a non-empty reachable report that parses to zero valid findings fails the step (own dispatch)"
else fail "C6 $(why)"; fi

if run_scan godl-current.json age-current.json vclean FIX_VULN_RC=1 FIX_VULN_ERR=$'::error::vuln-inj\x01\n  ::warning::vuln-indented\xe2\x80\xa8line\xe2\x80\xa9'; then
  fail "C7 a govulncheck tool error was green"
else
  grep -v -xF '::error::govulncheck linux/amd64 exited 1' "$TMP/out.txt" > "$TMP/out-rest.txt" || true
  if clean && grep -qxF '::error::govulncheck linux/amd64 exited 1' "$TMP/out.txt" \
     && ! LC_ALL=C grep -q $'\x01' "$TMP/out.txt" \
     && ! LC_ALL=C grep -q $'\xe2\x80\xa8\|\xe2\x80\xa9' "$TMP/out.txt" \
     && ! grep -q '^[[:space:]]*::' "$TMP/out-rest.txt" \
     && grep -qxF '  | ::error::vuln-inj' "$TMP/out-rest.txt" \
     && grep -qxF '  |   ::warning::vuln-indentedline' "$TMP/out-rest.txt"; then
    pass "C7 a govulncheck tool error fails loud and neutralizes ::, control bytes, and U+2028/U+2029"
  else fail "C7 $(why)"; fi
fi

if run_scan godl-current.json age-current.json vempty; then fail "C8 an empty govulncheck report (no config message) was green"
elif clean && grep -qF '::error::govulncheck linux/amd64 wrote no report' "$TMP/out.txt"; then
  pass "C8 a govulncheck run that wrote no report fails the step"
else fail "C8 $(why)"; fi

if run_scan godl-hostile.json age-current.json vclean; then fail "C9 a go.dev version failing ^go1\\.N\\.N\$ was accepted"
elif [[ -z "$(titles)" ]]; then pass "C9 a hostile go.dev version token is never used in a title; the step fails"
else fail "C9 $(why) titles=[$(titles)]"; fi

# C10 (must-PASS non-canonical) — polluted ambient GOOS/GOARCH/GOENV/GOFLAGS/GOBIN does not cross-compile install or pollute ambient GOBIN.
rm -rf "$TMP/polluted-gobin" && mkdir -p "$TMP/polluted-gobin"
if run_scan godl-current.json age-current.json vclean GOOS=darwin GOARCH=arm64 GOENV=/nonexistent/go/env GOFLAGS=-mod=vendor GOBIN="$TMP/polluted-gobin" \
   && clean && [[ "$(count)" == 0 ]] && [[ ! -e "$TMP/polluted-gobin/govulncheck" ]] \
   && [[ "$(grep -c '^go GOOS= GOARCH= GOENV=off GOFLAGS= GOBIN=.* install golang\.org/x/vuln/cmd/govulncheck@v1\.10\.0$' "$TMP/gh.log")" == 1 ]] \
   && [[ "$(grep -cxF 'govulncheck CGO_ENABLED=0 GOOS=linux GOARCH=amd64 -scan symbol -format json ./...' "$TMP/gh.log")" == 1 ]] \
   && [[ "$(grep -cxF 'govulncheck CGO_ENABLED=0 GOOS=linux GOARCH=arm64 -scan symbol -format json ./...' "$TMP/gh.log")" == 1 ]]; then
  pass "C10 polluted ambient GOOS/GOARCH/GOENV/GOFLAGS/GOBIN -> install stays native/isolated and scans both linux arches"
else fail "C10 $(why)"; fi

# C11 — go install failure fails loud with sanitized stderr (control bytes + U+2028/U+2029 stripped, leading-space :: neutralized) and never runs govulncheck.
if run_scan godl-current.json age-current.json vclean FIX_INSTALL_RC=1 FIX_INSTALL_ERR=$'::error::injected\x01\n  ::warning::indented\xe2\x80\xa8sep\xe2\x80\xa9'; then
  fail "C11 a failing go install stayed green"
else
  grep -v -xF '::error::go install govulncheck exited 1' "$TMP/out.txt" > "$TMP/out-rest.txt" || true
  if clean && grep -q '^go .* install ' "$TMP/gh.log" && ! grep -q '^govulncheck ' "$TMP/gh.log" \
     && grep -qxF '::error::go install govulncheck exited 1' "$TMP/out.txt" \
     && ! LC_ALL=C grep -q $'\x01' "$TMP/out.txt" \
     && ! LC_ALL=C grep -q $'\xe2\x80\xa8\|\xe2\x80\xa9' "$TMP/out.txt" \
     && ! grep -q '^[[:space:]]*::' "$TMP/out-rest.txt" \
     && grep -qxF '  | ::error::injected' "$TMP/out-rest.txt" \
     && grep -qxF '  |   ::warning::indentedsep' "$TMP/out-rest.txt"; then
    pass "C11 go install failure fails loud, neutralizes ::, control bytes, and U+2028/U+2029, and stops before govulncheck"
  else fail "C11 $(why)"; fi
fi

# C12 — go install exiting 0 without an executable regular file (missing, directory, non-executable) fails loud, prints sanitized install log, and never runs govulncheck.
c12_ok=true
for c12_case in "FIX_INSTALL_NO_BIN=1" "FIX_INSTALL_BAD_BIN=dir" "FIX_INSTALL_BAD_BIN=nonexec"; do
  if run_scan godl-current.json age-current.json vclean "$c12_case" FIX_INSTALL_ERR=$'::warning::install-note'; then
    c12_ok=false; break
  fi
  if ! clean || ! grep -q '^go .* install ' "$TMP/gh.log" || grep -q '^govulncheck ' "$TMP/gh.log" \
     || ! grep -qF '::error::go install govulncheck produced no executable' "$TMP/out.txt" \
     || ! grep -qxF '  | ::warning::install-note' "$TMP/out.txt"; then
    c12_ok=false; break
  fi
done
if [[ "$c12_ok" == true ]]; then
  pass "C12 missing, directory, or non-executable govulncheck fails loud with sanitized install output before scan"
else fail "C12 $(why)"; fi

# M12 — behavioural mutation: reverting the loop to go run reproduces run 49692200108's exec format error on arm64.
if replace_once "$TMP/scan.sh" "$TMP/scan-gorun.sh" \
     'CGO_ENABLED=0 GOOS=linux GOARCH="$arch" "$out/bin/govulncheck"' \
     'GOOS=linux GOARCH="$arch" go run golang.org/x/vuln/cmd/govulncheck@v1.10.0'; then
  if SCAN_BODY="$TMP/scan-gorun.sh" run_scan godl-current.json age-current.json vclean STUB_GO_RUN_EXEC_HOST=1; then
    fail "M12 go run mutant stayed green"
  elif grep -qxF '::error::govulncheck linux/arm64 exited 1' "$TMP/out.txt" \
       && grep -qF 'exec format error' "$TMP/out.txt" \
       && grep -qF 'stub-go: go run is forbidden' "$TMP/stub.err"; then
    pass "M12 go run mutant fails with exec format error on arm64 and records stub refusal"
  else fail "M12 $(why)"; fi
else fail "M12 go run mutant (mutation failed)"; fi

# M13 — behavioural mutation: removing -u GOOS -u GOARCH lets ambient cross-arch env fail go install.
if replace_once "$TMP/scan.sh" "$TMP/scan-nounset.sh" 'env -u GOOS -u GOARCH ' 'env '; then
  if SCAN_BODY="$TMP/scan-nounset.sh" run_scan godl-current.json age-current.json vclean GOOS=darwin GOARCH=arm64; then
    fail "M13 mutant without -u GOOS -u GOARCH stayed green under ambient cross-arch env"
  elif grep -qxF '::error::go install govulncheck exited 64' "$TMP/out.txt" \
       && grep -qF 'stub-go: go install must run native' "$TMP/stub.err"; then
    pass "M13 mutant without -u GOOS -u GOARCH fails under ambient cross-arch env (C10 bites)"
  else fail "M13 $(why)"; fi
else fail "M13 mutant without -u GOOS -u GOARCH (mutation failed)"; fi

# ── behavioural: apps/keyward/host/live-probe.sh (both chain-probe jobs, K4.1) ──────────────────────────────────
# A stub go on PATH: `mod verify` exits LP_VERIFY_RC; `test` must carry the exact argv, prints LP_OUT, exits
# LP_TEST_RC. No network: the real go never runs.
LP="$ROOT/apps/keyward/host/live-probe.sh"
mkdir -p "$TMP/lpbin"
cat > "$TMP/lpbin/go" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$LP_LOG"
case "$*" in
  "mod verify") exit "${LP_VERIFY_RC:-0}" ;;
  "test -count=1 -tags liveprobe -run ^TestLiveChain\$ -v ./internal/wire") printf '%b' "$LP_OUT"; exit "${LP_TEST_RC:-0}" ;;
esac
printf 'stub-go: unexpected argv: %s\n' "$*" >&2; exit 64
STUB
chmod +x "$TMP/lpbin/go"
run_lp() { # run_lp <script> <go-test-output> [env...] -> rc
  local script="$1" out="$2"; shift 2
  : > "$TMP/lp.log"
  env "$@" LP_LOG="$TMP/lp.log" LP_OUT="$out" PATH="$TMP/lpbin:$PATH" bash "$script" > "$TMP/lp.out" 2>&1
}
lpwhy() { printf 'out:%s | go:%s' "$(tr '\n' ' ' < "$TMP/lp.out")" "$(tr '\n' ';' < "$TMP/lp.log")"; }
LP_PASS='=== RUN   TestLiveChain\n--- PASS: TestLiveChain (0.42s)\nPASS\nok  \tsoleur/keyward-host/internal/wire\t0.5s\n'
LP_NONE='testing: warning: no tests to run\nPASS\nok  \tsoleur/keyward-host/internal/wire\t0.01s [no tests to run]\n'
LP_NEAR='=== RUN   TestLiveChainX\n--- PASS: TestLiveChainX (0.10s)\n    --- PASS: TestLiveChain/sub (0.01s)\nPASS\n'

if [[ ! -f "$LP" ]]; then fail "L0 apps/keyward/host/live-probe.sh exists"
else
  if run_lp "$LP" "$LP_PASS" && [[ "$(head -1 "$TMP/lp.log")" == "mod verify" ]] && [[ "$(wc -l < "$TMP/lp.log" | tr -d ' ')" == 2 ]]; then
    pass "L1 live-probe: go mod verify, then the exact go test argv; the --- PASS: TestLiveChain line -> rc 0"
  else fail "L1 $(lpwhy)"; fi
  if run_lp "$LP" "$LP_NONE"; then fail "L2 live-probe accepted a run with no --- PASS: TestLiveChain line: $(lpwhy)"
  elif grep -qF 'TestLiveChain did not report --- PASS' "$TMP/lp.out"; then pass "L2 live-probe: go test rc 0 without the PASS line -> non-zero"
  else fail "L2 $(lpwhy)"; fi
  if run_lp "$LP" "$LP_NEAR"; then fail "L3 live-probe accepted a near-miss PASS line (renamed test / subtest only): $(lpwhy)"
  else pass "L3 live-probe: a renamed test's or a subtest's PASS line does not count"; fi
  # PASS line present but rc 1: only the rc check can refuse this.
  if run_lp "$LP" "$LP_PASS" LP_TEST_RC=1; then fail "L4 live-probe: go test rc 1 with a PASS line was green: $(lpwhy)"
  elif grep -qxF 'live-probe: go test exited 1' "$TMP/lp.out"; then pass "L4 live-probe: go test rc 1 -> non-zero even with the PASS line"
  else fail "L4 $(lpwhy)"; fi
  if run_lp "$LP" "$LP_PASS" LP_VERIFY_RC=1; then fail "L5 live-probe: a failing go mod verify was green"
  elif ! grep -q '^test ' "$TMP/lp.log"; then pass "L5 live-probe: go mod verify failure stops before go test"
  else fail "L5 go test ran after a failed go mod verify: $(lpwhy)"; fi
  # M8: without the PASS-line grep the L2 input goes green, so L2 is not vacuous.
  mkdir -p "$TMP/lpsb"; grep -v -e 'grep -qxF' -e 'did not report' "$LP" > "$TMP/lpsb/live-probe.sh"
  if run_lp "$TMP/lpsb/live-probe.sh" "$LP_NONE"; then pass "M8 a live-probe copy without the PASS-line check accepts the no-tests run (L2 bites)"
  else fail "M8 the mutant without the PASS-line check still refused: $(lpwhy)"; fi
fi

finish
