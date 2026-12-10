#!/usr/bin/env bash
# jump-flip-preflight.sh (#12867 J-b, Ruling B, plan U3/U4): the Class R reads before each act of the jump flip, read-only.
#
#   bash scripts/jump-flip-preflight.sh --act <act> [--jb1-pr <n>] [--revert-pr <n>] [--jb2-pr <n>] [--jc-pr <n>] [--since <ISO-Z>]
#   bash scripts/jump-flip-preflight.sh --print-f7 [--workflows-dir <dir>]
#
# The Better Stack reads need their credentials in the environment; this script never fetches them. Run it as
#   doppler run -p soleur -c prd_terraform --only-secrets BETTERSTACK_API_TOKEN_READONLY,BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- \
#     bash scripts/jump-flip-preflight.sh --act <act> ...
# Without them the items that need them print `unverified`. Every other read is `gh` (REST, GraphQL, job logs) or a file.
#
# OUTPUT. One line per item, then one verdict line, nothing else on stdout:
#   SOLEUR_JUMP_PREFLIGHT v=1 act=<a> item=<id> result=<ok|bad|unverified> evidence=<[A-Za-z0-9 .:@=/_+,()-]+>
#   SOLEUR_JUMP_PREFLIGHT v=1 act=<a> verdict=<GO|STOP> ok=<n> bad=<n> unverified=<n>
# GO only when bad=0 and unverified=0. Exit 0 GO, 1 STOP, 2 usage. A source that cannot be read (a gh error, empty or
# misshapen JSON, a missing tool, a missing flag, a missing credential) is `unverified`, never `ok`.
#
# ACTS AND ITEMS (plan `## Measurement`, `## Holds carried to J-b2 and J-c`, U1-U8):
#   jb1-merge     base_check weekdays outage_episode b_pre_1 b_pre_4c revert_branch_green
#   jb1-dispatch  jb1_merged post_merge_push_apply revert_on_main_green b_pre_4c f7_no_inflight
#   jb2-merge     base_check weekdays outage_episode b_pre_1 b_pre_4c rc3 f7_no_inflight dr2 uf_a_before uf_b_before
#                 uf_c_before b_pre_4a c4_12880 arm_pass staleness_tuple guard2_green zero_drift connector_census
#                 c2_refusal_cited r12_tunnel_write
#   post-flip        during_read jc_green uf_a_during uf_c_during                 (gates the UF-d dispatch)
#   post-flip-after  uf_d uf_b_during uf_a_after uf_b_after uf_c_after            (the U5 window, after UF-d)
#   later-act        jc_green jlog_flowing b_pre_4c r12_tunnel_write keeper_green r11_lock_row
# The *_after items read only inside the U5 window: from the later of UF-d PASS and the during PASS + 60 min, to the
# during PASS + 4 h; outside it they are unverified. connector_census has no read-only read yet (it needs a
# tunnel-connections subcommand in plugins/soleur/scripts/cloudflare-readonly.sh): it always prints unverified, so
# jb2-merge stops until it is read by hand. UF-b NO_SESSIONS is unverified, never ok.
#
# THE REVERT (revert_branch_green, revert_on_main_green): `git patch-id --stable` of the revert PR's diff (gh pr diff)
# must equal that of the inverse of J-b1's change. Before the squash: `git diff <J-b1 head> <merge base>` (the merge
# base from compare main...head), after checking that `git diff <merge base> <J-b1 head>` has the patch-id of J-b1's
# PR diff (gh pr diff). Once --jb1-pr is MERGED: `git diff <squash> <squash>^1`, the diff `git revert <squash>`
# commits. The inverse is a real reverse diff from the local clone's objects (read-only), never the PR text inverted:
# a diff is not symmetric, so inverted text can carry another patch-id. Every local diff is pinned to myers, -U3, the
# algorithm GitHub's PR diff matched on #13684, whatever the clone's diff.algorithm. A mismatch is bad; a diff that
# cannot be read or reads empty, or a commit not in the local clone (git fetch first), is unverified.
#
# JB-EVIDENCE (staleness_tuple, dr2; plan R6, DR-2, Phase 5 step 5). Phase 5 writes one line per arm dispatch to
# knowledge-base/project/specs/feat-12867-jump-b-flip/jb-evidence.md, at column 0, fields in this order:
#   JB_ARM_RUN v=1 run_id=<digits> started_at=<YYYY-MM-DDTHH:MM:SSZ> completed_at=<YYYY-MM-DDTHH:MM:SSZ>
#     verdict=<PASS|FAIL> server_id=<digits> boot_id=<32 hex> lock_sha256=<64 hex> bastion_pin_sha256=<64 hex>
#     web2_pin_sha256=<64 hex> git_data_fp=SHA256:<43 base64> ci_ssh_fp=SHA256:<43 base64>
# (one line; wrapped here). Plan R6's tuple maps onto it: bastion server id and boot_id -> server_id, boot_id;
# bastion-jump-inputs.lock -> lock_sha256; web-2 and git-data pins -> web2_pin_sha256, git_data_fp (the arm run's own
# `git_data_pin=present fp=` line, from jump-dial-probe.yml's pin_only step; not git-data-root-key.fingerprint, the
# root login key); ci_ssh pubkey fingerprint -> ci_ssh_fp (the key_fp of the arm run's J-log accept lines).
# bastion_pin_sha256 is kept beside them. lock_sha256 is sha256sum of apps/web-platform/infra/bastion-jump-inputs.lock; a *_pin_sha256
# is the sha256 of the key line (the first non-comment, non-blank line, no newline) of bastion-ssh-host-key.pub or
# web-2-ssh-host-key.pub. The window of a run is [started_at, completed_at]. No file, no JB_ARM_RUN line, or any
# JB_ARM_RUN line off this grammar is unverified for both items.
#   staleness_tuple: the newest PASS line completed at most 7 days ago; its lock and pin hashes equal the files now;
#     its server_id equals the live server (the newest apply-web-platform-infra dispatch run whose
#     bastion_host_replace job ran boot-verify, which must have reported READY; its ##[notice] names the server) and
#     its boot_id equals the live boot (the last `start` that bastion-jump-log-read.sh --since <that run's start>
#     prints); its git_data_fp equals the `git_data_pin=present fp=` line of the newest successful jump-dial-probe.yml
#     run on main (any arm), read with gh run view --log. No PASS line, or an older one, is bad. ci_ssh_fp has no
#     live read: a CI key rotation after the arm is refused at apply time by C2 (ci_key_rotation_gate, ADR-327).
#   dr2: the same READY server and start boot equal the newest PASS line's; the read is taken at least one `alive`
#     interval (1 h) after the last arm run completed; bastion-jump-log-read.sh --since <first arm started_at - 60 s>
#     reads outcome=jump-use reason=none with every EVENT inside a recorded window (one outside is bad: the breach
#     runbook); every accept inside the newest PASS window carries key_fp equal to its ci_ssh_fp (another is bad;
#     no accept there is unverified); soleur-bastion-prd reads paused=false status=up.
#   Both need the Better Stack query credentials (the J-log reads); without them they are unverified.
#
# THE WINDOW (base_check, weekdays, outage_episode; plan `## Measurement`, ADR-327 2026-12-07): bastion-boot-rehearsal
# jobs of infra-validation.yml runs and apply-web-platform-infra.yml dispatch runs created from 2026-12-02T01:41:49Z
# to now (one day per runs query, each under the 1,000-result cap). An execution is a job that concluded success or
# failure, deduplicated on (run_id, started_at). Its verdict is the last `bastion-runcmd-rehearsal: <PASS|FAIL|SKIP|
# PARTIAL>` (or `SKIP (loud): bastion-runcmd-rehearsal:`) line of its log; only a success job whose verdict is PASS is
# green, everything else (FAIL, SKIP, PARTIAL, no verdict line, a failed job) is gate-red. An episode is a maximal run
# of two or more consecutive gate-red executions (by started_at), measured from the last green's end before it to the
# first green's start after it; with no green after it, it is open. Base check: n >= 50, red/n < 10%, no closed
# episode over 4 h, latest execution green. Weekdays: 7 distinct `date -u +%u` values of started_at. Outage episode:
# a closed episode of at most 4 h whose every red logs "with the archive probe failing".
#
# F7 (plan U4; `--print-f7`): derived from .github/workflows, never listed. A member is top-level triggerable (an `on:`
# other than workflow_call alone; a workflow_call-only file counts as its callers, via `uses: ./.github/workflows/`)
# and calls ./.github/actions/cf-tunnel-ssh-bridge, or runs `terraform plan|apply` at apps/web-platform/infra itself
# with the real backend (not an init -backend=false job, not a -refresh=false plan-only step), or holds a workflow- or
# job-level concurrency group terraform-apply-web-platform-host or web-1-swap (an expression counts when it names the
# group as a quoted literal), or is jump-dial-probe.yml.
#
# TEST SEAM (JFP_TEST=1 only): JFP_ROOT (repo root), JFP_NOW (epoch seconds).
set -uo pipefail
shopt -s extglob
export LC_ALL=C
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
NOW="$(date -u +%s)"
if [[ "${JFP_TEST:-}" == 1 ]]; then
  [[ -n "${JFP_ROOT:-}" ]] && ROOT="$JFP_ROOT"
  [[ "${JFP_NOW:-}" =~ ^[0-9]{1,12}$ ]] && NOW="$JFP_NOW"
fi
REPO="jikig-ai/soleur"
WINDOW_START="2026-12-02T01:41:49Z"
EPISODE_MAX_S=14400
SSH_STAGE="Terraform apply (SSH-provisioned resources, over the bridge)"
TUNNEL_WRITE="Terraform apply"
PAR=8
ACTS_RE='^(jb1-merge|jb1-dispatch|jb2-merge|post-flip|post-flip-after|later-act)$'

usage() {
  printf 'usage: jump-flip-preflight.sh --act <jb1-merge|jb1-dispatch|jb2-merge|post-flip|post-flip-after|later-act> [--jb1-pr N] [--revert-pr N] [--jb2-pr N] [--jc-pr N] [--since YYYY-MM-DDTHH:MM:SSZ]\n       jump-flip-preflight.sh --print-f7 [--workflows-dir DIR]\n' >&2
  exit 2
}

# ── F7 ────────────────────────────────────────────────────────────────────────────────────────────────────────
f7_set() { # <workflows dir>: member file names (basename), sorted, one per line; non-zero when it cannot derive
  [[ -d "$1" ]] || return 1
  python3 -I - "$1" <<'PY'
import glob, os, re, sys
try:
    import yaml
except Exception:
    sys.exit(3)
wfdir = sys.argv[1]
ROOT = "apps/web-platform/infra"
GROUPS = ("terraform-apply-web-platform-host", "web-1-swap")
BRIDGE = "./.github/actions/cf-tunnel-ssh-bridge"
NAMED = ("jump-dial-probe.yml",)
ROOT_RE = re.compile(r'(?<![\w./-])' + re.escape(ROOT) + r'(?![\w.-]|/[\w.-])')
TF_RE = re.compile(r'\bterraform\b[^\n]*?\s(plan|apply)\b')
INIT_RE = re.compile(r'\bterraform\b[^\n]*?\sinit\b')
def code(run):  # comments dropped, continuation lines joined
    return "\n".join(l for l in str(run).replace("\\\n", " ").splitlines() if not l.strip().startswith("#"))
def expand(s, env):
    s = str(s)
    for _ in range(3):
        s = re.sub(r'\$\{\{\s*env\.(\w+)\s*\}\}', lambda m: str(env.get(m.group(1), m.group(0))), s)
        s = re.sub(r'\$\{(\w+)\}|\$(\w+)', lambda m: str(env.get(m.group(1) or m.group(2), m.group(0))), s)
    return s
def group_hit(c):
    g = c.get("group") if isinstance(c, dict) else c
    if g is None: return False
    g = str(g).strip()
    return g in GROUPS or ("${{" in g and any("'" + n + "'" in g for n in GROUPS))
def triggers(d):
    on = d.get("on", d.get(True))
    if isinstance(on, str): return {on}
    if isinstance(on, (list, dict)): return set(on)
    return set()
def flat(v):
    if isinstance(v, dict):
        for x in v.values(): yield from flat(x)
    elif isinstance(v, list):
        for x in v: yield from flat(x)
    elif v is not None: yield str(v)
def tf_job(d, job):
    env0 = dict(d.get("env") or {}); env0.update(job.get("env") or {})
    mvals = list(flat((job.get("strategy") or {}).get("matrix") or {}))
    wd0 = ((job.get("defaults") or {}).get("run") or {}).get("working-directory") \
        or ((d.get("defaults") or {}).get("run") or {}).get("working-directory") or ""
    steps = [s for s in (job.get("steps") or []) if isinstance(s, dict)]
    inits = [l for s in steps for l in code(s.get("run", "")).splitlines() if INIT_RE.search(l)]
    if inits and all("-backend=false" in l for l in inits): return False
    for s in steps:
        if "run" not in s: continue
        env = dict(env0); env.update(s.get("env") or {})
        tf = [l for l in code(s["run"]).splitlines() if TF_RE.search(l)]
        if not tf: continue
        if not any(re.search(r'\sapply\b', l) for l in tf) and all("-refresh=false" in l for l in tf): continue
        wd = s.get("working-directory") or wd0
        where = [expand(wd, env), expand(code(s["run"]), env)]
        if re.search(r'\$\{\{\s*matrix\.', str(wd)): where += mvals
        if any(ROOT_RE.search(w) for w in where): return True
    return False
direct, callers, trig = {}, {}, {}
for p in sorted(glob.glob(os.path.join(wfdir, "*.yml")) + glob.glob(os.path.join(wfdir, "*.yaml"))):
    name = os.path.basename(p)
    try:
        with open(p) as fh: d = yaml.safe_load(fh)
    except Exception:
        print("unparseable: " + name, file=sys.stderr); sys.exit(4)
    if not isinstance(d, dict): continue
    trig[name] = triggers(d)
    hit = name in NAMED or group_hit(d.get("concurrency"))
    for job in (d.get("jobs") or {}).values():
        if not isinstance(job, dict): continue
        u = job.get("uses")
        if isinstance(u, str) and u.startswith("./.github/workflows/"):
            callers.setdefault(os.path.basename(u.split("@")[0]), set()).add(name)
        if group_hit(job.get("concurrency")): hit = True
        if any(isinstance(s, dict) and str(s.get("uses", "")).split("@")[0].rstrip("/") == BRIDGE for s in job.get("steps") or []): hit = True
        if tf_job(d, job): hit = True
    direct[name] = hit
def roots(n, seen=()):
    if n in seen: return set()
    out = {n} if trig.get(n, set()) - {"workflow_call"} else set()
    for c in callers.get(n, ()): out |= roots(c, seen + (n,))
    return out
members = set()
for n, h in direct.items():
    if h: members |= roots(n)
for m in sorted(members): print(m)
PY
}

# ── arguments ─────────────────────────────────────────────────────────────────────────────────────────────────
ACT=""; JB1=""; REV=""; JB2=""; JC=""; SINCE=""; PRINT_F7=0; WFDIR=""
num() { [[ "${1:-}" =~ ^[0-9]{1,7}$ ]] || usage; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --act) [[ $# -ge 2 ]] || usage; ACT="$2"; shift 2 ;;
    --jb1-pr) num "${2:-}"; JB1="$2"; shift 2 ;;
    --revert-pr) num "${2:-}"; REV="$2"; shift 2 ;;
    --jb2-pr) num "${2:-}"; JB2="$2"; shift 2 ;;
    --jc-pr) num "${2:-}"; JC="$2"; shift 2 ;;
    --since) [[ "${2:-}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || usage; SINCE="$2"; shift 2 ;;
    --print-f7) PRINT_F7=1; shift ;;
    --workflows-dir) [[ $# -ge 2 && -n "$2" ]] || usage; WFDIR="$2"; shift 2 ;;
    *) usage ;;
  esac
done
if [[ "$PRINT_F7" == 1 ]]; then
  [[ -z "$ACT" ]] || usage
  out="$(f7_set "${WFDIR:-$ROOT/.github/workflows}")" || { echo "jump-flip-preflight: the F7 set could not be derived" >&2; exit 1; }
  [[ -z "$out" ]] || sed -E 's/\.ya?ml$//' <<< "$out"
  exit 0
fi
[[ -z "$WFDIR" && "$ACT" =~ $ACTS_RE ]] || usage

TMPD="$(mktemp -d "${TMPDIR:-/var/tmp}/jfp.XXXXXXXX")" || { echo "jump-flip-preflight: mktemp failed" >&2; exit 2; }
case "$TMPD" in /*/*) : ;; *) echo "jump-flip-preflight: bad temp dir" >&2; exit 2 ;; esac
trap 'rm -rf "${TMPD:?}"' EXIT

# ── emission ──────────────────────────────────────────────────────────────────────────────────────────────────
N_OK=0; N_BAD=0; N_UNV=0; ITEM=""; EMITTED=0
emit() { # <result> <evidence>: once per item
  [[ "$EMITTED" == 0 ]] || return 0
  local r="$1" ev
  ev="$(printf '%s' "$2" | tr -c 'A-Za-z0-9 .:@=/_+,()-' '_')"; ev="${ev:0:240}"; [[ -n "$ev" ]] || ev=none
  case "$r" in ok) N_OK=$((N_OK + 1)) ;; bad) N_BAD=$((N_BAD + 1)) ;; *) r=unverified; N_UNV=$((N_UNV + 1)) ;; esac
  printf 'SOLEUR_JUMP_PREFLIGHT v=1 act=%s item=%s result=%s evidence=%s\n' "$ACT" "$ITEM" "$r" "$ev"
  EMITTED=1
}
ok() { emit ok "$1"; }
bad() { emit bad "$1"; }
unv() { emit unverified "$1"; }
item() { # <id> <function> [args]
  ITEM="$1"; EMITTED=0; local fn="$2"; shift 2
  "$fn" "$@"
  [[ "$EMITTED" == 1 ]] || unv "the check produced no result"
}

# ── read helpers ──────────────────────────────────────────────────────────────────────────────────────────────
_iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
_epoch() { [[ "${1:-}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] && date -u -d "$1" +%s 2> /dev/null; }
_api() { # <path> <jq over the slurped pages>: non-zero on a gh error, an empty body or a jq error (use error() for shape)
  local raw
  raw="$(gh api --paginate "$1" 2> /dev/null)" || return 1
  [[ -n "${raw//[[:space:]]/}" ]] || return 1
  jq -rs "$2" <<< "$raw" 2> /dev/null
}
_api1() { # as _api, first page only: for a newest-run (per_page=1) or a total_count read, which --paginate would walk to the end
  local raw
  raw="$(gh api "$1" 2> /dev/null)" || return 1
  [[ -n "${raw//[[:space:]]/}" ]] || return 1
  jq -rs "$2" <<< "$raw" 2> /dev/null
}
RUNS_Q='if length > 0 and all(.[]; (.workflow_runs | type) == "array") then [.[].workflow_runs[]] else error("shape") end'
_latest_run() { # <workflow file> <query>: "id status conclusion head_sha updated_at" of the newest run, or nothing
  _api1 "repos/$REPO/actions/workflows/$1/runs?$2" "$RUNS_Q | .[0] // empty | [.id, .status, (.conclusion // \"none\"), .head_sha, (.updated_at // \"\")] | @tsv"
}
_runs_asc() { # <workflow file> <query>: runs oldest first, "id status conclusion head_sha created_at updated_at"
  _api "repos/$REPO/actions/workflows/$1/runs?$2" "$RUNS_Q | sort_by(.created_at) | .[] | [.id, .status, (.conclusion // \"none\"), .head_sha, .created_at, (.updated_at // \"\")] | @tsv"
}
_jobs() { # <run id> -> $TMPD/jobs.<id>.json (an array of jobs); non-zero when unreadable
  local out
  out="$(_api "repos/$REPO/actions/runs/$1/jobs?filter=latest&per_page=100" 'if all(.[]; (.jobs | type) == "array") then [.[].jobs[]] else error("shape") end')" || return 1
  printf '%s\n' "$out" > "$TMPD/jobs.$1.json"
}
_step() { # <run id> <step name>: that step's conclusions across the run's jobs, one per line
  jq -r --arg n "$2" '.[] | .steps[]? | select(.name == $n) | (.conclusion // "none")' "$TMPD/jobs.$1.json"
}
_run_logs() { # <run id>: the logs of its concluded jobs, concatenated, in $TMPD/log.<id>; non-zero when any is unreadable
  local id="$1" jid
  _jobs "$id" || return 1
  : > "$TMPD/log.$id"
  while read -r jid; do
    [[ "$jid" =~ ^[0-9]+$ ]] || return 1
    gh api --allow-escape-sequences "repos/$REPO/actions/jobs/$jid/logs" >> "$TMPD/log.$id" 2> /dev/null || return 1
  done < <(jq -r '.[] | select(.conclusion == "success" or .conclusion == "failure") | .id' "$TMPD/jobs.$id.json")
  return 0
}
_pr() { # <n>: the PR JSON in $TMPD/pr.<n>.json; non-zero when unreadable
  local out
  out="$(gh pr view "$1" --repo "$REPO" --json number,state,baseRefName,headRefName,headRefOid,mergedAt,mergeCommit,statusCheckRollup 2> /dev/null)" || return 1
  jq -e '.number and .state' > /dev/null 2>&1 <<< "$out" || return 1
  printf '%s\n' "$out" > "$TMPD/pr.$1.json"
}
_prf() { jq -r "$2 // empty" "$TMPD/pr.$1.json"; }
_checks() { # <n>: "ok|bad|pending|none <summary>" over statusCheckRollup
  jq -r '(.statusCheckRollup // []) as $c
    | if ($c | length) == 0 then "none checks=0" else
      ($c | map(if .__typename == "StatusContext" then
          (if .state == "SUCCESS" then "g" elif (.state == "PENDING" or .state == "EXPECTED") then "p" else "r" end)
        else
          (if (.status // "COMPLETED") != "COMPLETED" then "p"
           elif ((.conclusion // "") | IN("SUCCESS", "NEUTRAL", "SKIPPED")) then "g" else "r" end) end)) as $s
      | (if ($s | index("r")) then "bad" elif ($s | index("p")) then "pending" else "ok" end)
        + " checks=\($s | length) red=\($s | map(select(. == "r")) | length) pending=\($s | map(select(. == "p")) | length)"
      end' "$TMPD/pr.$1.json" 2> /dev/null
}
_green() { # <n> <label>: 0 when every check is green (summary in GREEN_S); else emits bad/unverified and returns 1
  local c; GREEN_S=""
  c="$(_checks "$1")" || { unv "$2 pr=$1 checks unreadable"; return 1; }
  case "${c%% *}" in
    ok) GREEN_S="${c#* }"; return 0 ;;
    bad) bad "$2 pr=$1 ${c#* }"; return 1 ;;
    *) unv "$2 pr=$1 checks not all concluded (${c})"; return 1 ;;
  esac
}
_sets_web1() { # <n>: 0 when the PR's tunnel.tf patch sets the holder to web-1, 1 when not, 2 when unreadable
  local p
  p="$(_api "repos/$REPO/pulls/$1/files?per_page=100" 'if all(.[]; type == "array") then [.[][]] | .[] | select(.filename == "apps/web-platform/infra/tunnel.tf") | (.patch // "") else error("shape") end')" || return 2
  grep -qE '^\+  jump_holder[[:space:]]*=[[:space:]]*"web-1"[[:space:]]*$' <<< "$p"
}
_merged() { # <n>: sets M_AT and M_SHA; emits and returns 1 when the PR is unreadable or not merged
  M_AT=""; M_SHA=""
  _pr "$1" || { unv "pr=$1 unreadable"; return 1; }
  local st; st="$(_prf "$1" .state)"
  [[ "$st" == MERGED ]] || { bad "pr=$1 state=${st:-none}, not merged"; return 1; }
  M_AT="$(_prf "$1" .mergedAt)"; M_SHA="$(_prf "$1" .mergeCommit.oid)"
  _epoch "$M_AT" > /dev/null && [[ "$M_SHA" =~ ^[0-9a-f]{3,40}$ ]] || { unv "pr=$1 merge time or commit unreadable"; return 1; }
}
_gdiff() { # <from> <to>: the diff GitHub shows (myers, 3 lines of context, renames), whatever the clone's diff config
  git -C "$ROOT" -c diff.algorithm=myers -c diff.renames=true -c diff.noprefix=false -c diff.mnemonicPrefix=false \
    diff --diff-algorithm=myers -U3 --inter-hunk-context=0 --no-ext-diff --no-textconv --no-color "$1" "$2" 2> /dev/null
}
_have() { git -C "$ROOT" cat-file -e "$1^{commit}" 2> /dev/null; }
_pid() { # stdin: a diff -> its `git patch-id --stable` (40 hex), or nothing
  git patch-id --stable 2> /dev/null | awk 'NR == 1 && $1 ~ /^[0-9a-f]{40}$/ { print $1 }'
}
_revert_pid() { # <revert pr> <J-b1 pr>: "ok|bad|unv <evidence>" comparing the revert's patch-id with the inverse's
  local rd rp ip src st sq h mb wd wp
  rd="$(gh pr diff "$1" --repo "$REPO" 2> /dev/null)" || { echo "unv revert pr=$1 diff unreadable"; return; }
  rp="$(_pid <<< "$rd")"; [[ -n "$rp" ]] || { echo "unv revert pr=$1 diff empty or not a diff"; return; }
  _pr "$2" || { echo "unv J-b1 pr=$2 unreadable"; return; }
  st="$(_prf "$2" .state)"
  if [[ "$st" == MERGED ]]; then
    sq="$(_prf "$2" .mergeCommit.oid)"
    [[ "$sq" =~ ^[0-9a-f]{7,40}$ ]] || { echo "unv J-b1 pr=$2 merged but its squash commit is unreadable"; return; }
    _have "$sq" && _have "$sq^1" || { echo "unv squash ${sq:0:10} is not in the local clone (git fetch origin main)"; return; }
    src="git revert of squash ${sq:0:10}"; ip="$(_gdiff "$sq" "$sq^1" | _pid)"
  else
    h="$(_prf "$2" .headRefOid)"
    [[ "$h" =~ ^[0-9a-f]{7,40}$ ]] || { echo "unv J-b1 pr=$2 head unreadable"; return; }
    mb="$(_api1 "repos/$REPO/compare/main...$h" '.[0].merge_base_commit.sha // error("shape")')" || { echo "unv J-b1 pr=$2 merge base unreadable"; return; }
    [[ "$mb" =~ ^[0-9a-f]{40}$ ]] || { echo "unv J-b1 pr=$2 merge base unreadable"; return; }
    _have "$h" && _have "$mb" || { echo "unv J-b1 head ${h:0:10} or merge base ${mb:0:10} is not in the local clone (git fetch)"; return; }
    wd="$(gh pr diff "$2" --repo "$REPO" 2> /dev/null)" || { echo "unv J-b1 pr=$2 diff unreadable"; return; }
    wp="$(_pid <<< "$wd")"; [[ -n "$wp" ]] || { echo "unv J-b1 pr=$2 diff empty or not a diff"; return; }
    [[ "$(_gdiff "$mb" "$h" | _pid)" == "$wp" ]] || { echo "unv the local ${mb:0:10}..${h:0:10} does not reproduce J-b1 pr=$2 diff (patch_id ${wp:0:12})"; return; }
    src="reverse of J-b1 pr=$2 diff"; ip="$(_gdiff "$h" "$mb" | _pid)"
  fi
  [[ -n "$ip" ]] || { echo "unv $src: the reverse diff is empty"; return; }
  if [[ "$rp" == "$ip" ]]; then echo "ok patch_id=${rp:0:12} equals the $src"
  else echo "bad revert pr=$1 patch_id=${rp:0:12} differs from the $src (${ip:0:12}); if a later main commit changed the context of these hunks this is a false STOP: rebuild the revert on main"; fi
}
_bsq_env() { [[ -n "${BETTERSTACK_QUERY_HOST:-}" && -n "${BETTERSTACK_QUERY_USERNAME:-}" && -n "${BETTERSTACK_QUERY_PASSWORD:-}" ]]; }
NO_BSQ="Better Stack query credentials not in the environment (run under doppler run -p soleur -c prd_terraform)"
_hb() { # <monitor name>: "ok|bad|unv <evidence>" from arm-heartbeats.sh --status (read-only)
  local tok="${BS_TOKEN:-${BETTERSTACK_API_TOKEN_READONLY:-}}" out line
  [[ -n "$tok" ]] || { echo "unv $1: no Better Stack API token in the environment (BETTERSTACK_API_TOKEN_READONLY)"; return; }
  out="$(BS_TOKEN="$tok" env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc "$ROOT/apps/web-platform/infra/arm-heartbeats.sh" --status "$1" 2> /dev/null)" \
    || { echo "unv $1: status read failed"; return; }
  line="$(grep -E "^name=$1 id=[0-9]+ paused=(true|false) status=[a-z]+( |$)" <<< "$out" | tail -n 1)"
  [[ -n "$line" ]] || { echo "unv $1: no status line"; return; }
  local p s; p="$(sed -E 's/.* paused=([a-z]+).*/\1/' <<< "$line")"; s="$(sed -E 's/.* status=([a-z]+).*/\1/' <<< "$line")"
  if [[ "$p" == false && "$s" == up ]]; then echo "ok $1 paused=false status=up"; else echo "bad $1 paused=$p status=$s"; fi
}
_emit3() { # "<ok|bad|unv> <evidence>"
  case "${1%% *}" in ok) ok "${1#* }" ;; bad) bad "${1#* }" ;; *) unv "${1#* }" ;; esac
}

# ── the rehearsal window ──────────────────────────────────────────────────────────────────────────────────────
_reh_job() { # <repo> <job id> <tmp>: one log read -> <tmp>/rv/<id>.v "id<TAB>verdict<TAB>archive" or <id>.err
  local f="$3/rv/$2.log" v a
  if ! gh api --allow-escape-sequences "repos/$1/actions/jobs/$2/logs" > "$f" 2> /dev/null || [[ ! -s "$f" ]]; then
    : > "$3/rv/$2.err"; rm -f "$f"; return 0
  fi
  v="$(grep -aoE 'SKIP \(loud\): bastion-runcmd-rehearsal:|bastion-runcmd-rehearsal: (PASS|FAIL|SKIP|PARTIAL)' "$f" | tail -n 1)"
  case "$v" in *loud*) v=SKIP ;; "") v=NONE ;; *) v="${v##* }" ;; esac
  a="$(grep -ac 'with the archive probe failing' "$f")"
  printf '%s\t%s\t%s\n' "$2" "$v" "${a:-0}" > "$3/rv/$2.v"; rm -f "$f"
}
_reh_runs() { # <repo> <run id> <tmp>: the run's concluded rehearsal jobs -> <tmp>/rj/<id>, or <id>.err
  local raw
  if raw="$(gh api --paginate "repos/$1/actions/runs/$2/jobs?filter=all&per_page=100" 2> /dev/null)" && [[ -n "${raw//[[:space:]]/}" ]] \
    && jq -rs 'if all(.[]; (.jobs | type) == "array") then .[].jobs[] | select(.name | test("bastion-boot-rehearsal"))
        | select(.conclusion == "success" or .conclusion == "failure") | [.run_id, .id, .started_at, .completed_at, .conclusion] | @tsv
      else error("shape") end' <<< "$raw" > "$3/rj/$2" 2> /dev/null; then
    return 0
  fi
  : > "$3/rj/$2.err"
}
export -f _reh_job _reh_runs
REH=""; REH_OUT=""
_reh_load() { # sets REH (ok or err:<why>) and REH_OUT (the metrics line); once per run
  [[ -n "$REH" ]] && return 0
  REH="err:the runs list is unreadable"
  local ids="$TMPD/reh.ids" ws d nd e wfq out
  : > "$ids"; mkdir -p "$TMPD/rj" "$TMPD/rv"
  ws="$(_epoch "$WINDOW_START")" || return 0
  for wfq in "infra-validation.yml/runs?per_page=100" "apply-web-platform-infra.yml/runs?per_page=100&event=workflow_dispatch"; do
    d="$ws"
    while (( d <= NOW )); do
      nd=$(( (d / 86400 + 1) * 86400 )); e=$(( nd - 1 < NOW ? nd - 1 : NOW ))
      out="$(_api "repos/$REPO/actions/workflows/$wfq&created=$(_iso "$d")..$(_iso "$e")" "$RUNS_Q | .[].id")" || return 0
      [[ -z "$out" ]] || printf '%s\n' "$out" >> "$ids"
      d="$nd"
    done
  done
  sort -u -o "$ids" "$ids"
  grep -qE '^[0-9]+$' "$ids" || { REH="err:no runs in the window"; return 0; }
  grep -vqE '^[0-9]+$' "$ids" && { REH="err:a run id is malformed"; return 0; }
  xargs -P "$PAR" -I{} bash -c '_reh_runs "$1" "$2" "$3"' _ "$REPO" {} "$TMPD" < "$ids"
  if compgen -G "$TMPD/rj/*.err" > /dev/null; then REH="err:the jobs of $(find "$TMPD/rj" -name '*.err' | wc -l | tr -d ' ') run(s) are unreadable"; return 0; fi
  find "$TMPD/rj" -type f -exec cat {} + 2> /dev/null | awk -F'\t' 'NF == 5 && !seen[$1 FS $3]++' > "$TMPD/reh.jobs"
  [[ -s "$TMPD/reh.jobs" ]] || { REH="err:no bastion-boot-rehearsal executions in the window"; return 0; }
  cut -f2 "$TMPD/reh.jobs" | xargs -P "$PAR" -I{} bash -c '_reh_job "$1" "$2" "$3"' _ "$REPO" {} "$TMPD"
  if compgen -G "$TMPD/rv/*.err" > /dev/null; then REH="err:$(find "$TMPD/rv" -name '*.err' | wc -l | tr -d ' ') job log(s) are unreadable"; return 0; fi
  REH_OUT="$(python3 -I - "$TMPD/reh.jobs" "$TMPD/rv" "$WINDOW_START" "$EPISODE_MAX_S" 2> /dev/null <<'PY'
import datetime, os, sys
jobs, vdir, ws, maxep = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
def ep(s): return int(datetime.datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc).timestamp())
W = ep(ws); rows = []
for ln in open(jobs):
    rid, jid, st, ct, concl = ln.rstrip("\n").split("\t")
    jv, verdict, arch = open(os.path.join(vdir, jid + ".v")).read().rstrip("\n").split("\t")
    s, c = ep(st), ep(ct)
    if s < W: continue
    rows.append((s, int(rid), c, not (concl == "success" and verdict == "PASS"), int(arch) > 0))
rows.sort()
n = len(rows); red = sum(1 for r in rows if r[3]); eps = []; i = 0
while i < n:
    if not rows[i][3]: i += 1; continue
    j = i
    while j < n and rows[j][3]: j += 1
    if j - i >= 2:
        start = rows[i - 1][2] if i > 0 else rows[i][0]
        eps.append((None if j >= n else rows[j][0] - start, all(r[4] for r in rows[i:j])))
    i = j
closed = [e[0] for e in eps if e[0] is not None]
outage = [e[0] for e in eps if e[0] is not None and e[1] and e[0] <= maxep]
wd = sorted({datetime.datetime.fromtimestamp(r[0], datetime.timezone.utc).isoweekday() for r in rows})
print("n=%d red=%d latest=%s episodes=%d max_episode_s=%d open_episode=%d weekdays=%s outage_episodes=%d outage_s=%d" % (
    n, red, "none" if n == 0 else ("red" if rows[-1][3] else "green"), len(eps), max(closed, default=0),
    int(any(e[0] is None for e in eps)), "".join(map(str, wd)) or "none", len(outage), min(outage, default=-1)))
PY
)" || { REH="err:the window could not be computed"; return 0; }
  [[ "$REH_OUT" =~ ^n=[0-9]+\ red=[0-9]+\  ]] || { REH="err:the window could not be computed"; return 0; }
  REH=ok
}
_rv() { sed -nE "s/.*(^| )$1=([^ ]*).*/\2/p" <<< "$REH_OUT"; }

it_base_check() {
  _reh_load; [[ "$REH" == ok ]] || { unv "${REH#err:}"; return; }
  local n red lat mx op why=""
  n="$(_rv n)"; red="$(_rv red)"; lat="$(_rv latest)"; mx="$(_rv max_episode_s)"; op="$(_rv open_episode)"
  [[ "$n" -gt 0 ]] || { unv "no executions in the window"; return; }
  local pct; pct="$(awk -v r="$red" -v n="$n" 'BEGIN { printf "%.1f", 100 * r / n }')"
  local ev="n=$n red=$red pct=$pct max_episode_s=$mx open_episode=$op latest=$lat since=$WINDOW_START"
  [[ "$n" -ge 50 ]] || why+=" n<50"
  (( red * 10 < n )) || why+=" rate>=10%"
  [[ "$mx" -le "$EPISODE_MAX_S" ]] || why+=" episode>4h"
  [[ "$op" == 0 && "$lat" == green ]] || why+=" open(latest=$lat)"
  if [[ -z "$why" ]]; then ok "$ev"; else bad "$ev:$why"; fi
}
it_weekdays() {
  _reh_load; [[ "$REH" == ok ]] || { unv "${REH#err:}"; return; }
  local w; w="$(_rv weekdays)"
  [[ "$(_rv n)" -gt 0 ]] || { unv "no executions in the window"; return; }
  if [[ "$w" == 1234567 ]]; then ok "weekdays=$w (UTC ISO weekdays of started_at)"; else bad "weekdays=$w need 1234567"; fi
}
it_outage_episode() {
  _reh_load; [[ "$REH" == ok ]] || { unv "${REH#err:}"; return; }
  [[ "$(_rv n)" -gt 0 ]] || { unv "no executions in the window"; return; }
  if [[ "$(_rv outage_episodes)" -ge 1 ]]; then ok "archive-outage episodes ended within 4 h=$(_rv outage_episodes) shortest_s=$(_rv outage_s)"
  else bad "no closed archive-outage episode of at most 4 h (episodes=$(_rv episodes) open_episode=$(_rv open_episode))"; fi
}

# ── items ─────────────────────────────────────────────────────────────────────────────────────────────────────
it_b_pre_1() {
  local a r c
  a="$(_latest_run apply-web-platform-infra.yml 'branch=main&event=push&status=completed&per_page=1')" || { unv "push-apply runs unreadable"; return; }
  [[ -n "$a" ]] || { unv "no completed push-apply run on main"; return; }
  read -r aid _ acon asha _ <<< "$a"
  _jobs "$aid" || { unv "push-apply run=$aid jobs unreadable"; return; }
  c="$(_step "$aid" "$SSH_STAGE" | tr '\n' ' ')"; c="${c% }"
  r="$(_latest_run web-platform-release.yml 'branch=main&event=push&status=completed&per_page=1')" || { unv "web-platform release runs unreadable"; return; }
  [[ -n "$r" ]] || { unv "no completed web-platform release push run on main"; return; }
  read -r rid _ rcon _ _ <<< "$r"
  local ev="push-apply run=$aid sha=${asha:0:10} conclusion=$acon ssh_stage=${c:-absent} release run=$rid conclusion=$rcon"
  if [[ "$acon" == success && "$c" == success && "$rcon" == success ]]; then ok "$ev"; else bad "$ev"; fi
}
it_b_pre_4c() { _emit3 "$(_hb soleur-bastion-prd)"; }
it_revert_branch_green() {
  [[ -n "$REV" ]] || { unv "no --revert-pr given"; return; }
  _pr "$REV" || { unv "pr=$REV unreadable"; return; }
  local st; st="$(_prf "$REV" .state)"
  [[ "$st" == OPEN ]] || { bad "revert pr=$REV state=$st"; return; }
  [[ -n "$JB1" ]] || { unv "no --jb1-pr given (the diff the revert must invert)"; return; }
  local p; p="$(_revert_pid "$REV" "$JB1")"
  [[ "${p%% *}" == ok ]] || { _emit3 "$p"; return; }
  _green "$REV" revert || return
  ok "revert pr=$REV open ${p#ok } $GREEN_S"
}
it_jb1_merged() {
  [[ -n "$JB1" ]] || { unv "no --jb1-pr given"; return; }
  _merged "$JB1" || return
  ok "pr=$JB1 merged=$M_AT squash=${M_SHA:0:10}"
}
_jump_up_read() { # <pr> <holder> <need ssh stage: 0|1> <probe fallback: 0|1>: sets JU_T (completion epoch) on ok
  JU_T=""
  _merged "$1" || return
  local runs line id st con sha cr up src=push-apply
  runs="$(_runs_asc apply-web-platform-infra.yml "branch=main&event=push&per_page=50&created=>=$M_AT")" || { unv "push-apply runs unreadable"; return; }
  line="$(awk -F'\t' '$3 != "cancelled"' <<< "$runs" | head -n 1)"
  if [[ -z "$line" && "$4" == 1 ]]; then
    src=bridge-run
    runs="$(_runs_asc jump-dial-probe.yml "event=workflow_dispatch&branch=main&per_page=50&created=>=$M_AT")" || { unv "no push-apply; probe runs unreadable"; return; }
    line="$(awk -F'\t' '$3 != "cancelled"' <<< "$runs" | head -n 1)"
  fi
  [[ -n "$line" ]] || { unv "no push-apply run (or later bridge run) since the squash at $M_AT"; return; }
  IFS=$'\t' read -r id st con sha cr up <<< "$line"
  [[ "$st" == completed ]] || { unv "$src run=$id status=$st (not concluded)"; return; }
  _run_logs "$id" || { unv "$src run=$id logs unreadable"; return; }
  local ev="$src run=$id sha=${sha:0:10} conclusion=$con"
  if [[ "$3" == 1 ]]; then
    local c; c="$(_step "$id" "$SSH_STAGE" | tr '\n' ' ')"; c="${c% }"
    ev+=" ssh_stage=${c:-absent}"
    [[ "$c" == success ]] || { bad "$ev"; return; }
  fi
  if grep -aqE "jump_up ([a-z_]+=[^ ]* )*reason=ok holder=$2( |\$)" "$TMPD/log.$id"; then
    JU_T="$(_epoch "$up")"; ok "$ev jump_up reason=ok holder=$2"
  else
    local seen; seen="$(grep -aoE 'jump_up ([a-z_]+=[^ ]* )*reason=[a-z_]+ holder=[a-z0-9-]+' "$TMPD/log.$id" | tail -n 1)"
    bad "$ev no jump_up reason=ok holder=$2 (last: ${seen:-none})"
  fi
}
it_post_merge_push_apply() { [[ -n "$JB1" ]] || { unv "no --jb1-pr given"; return; }; _jump_up_read "$JB1" web-1 0 1; }
it_revert_on_main_green() {
  [[ -n "$REV" ]] || { unv "no --revert-pr given"; return; }
  [[ -n "$JB1" ]] || { unv "no --jb1-pr given (the squash the revert must sit on)"; return; }
  _merged "$JB1" || return
  _pr "$REV" || { unv "pr=$REV unreadable"; return; }
  local st b h cmp s
  st="$(_prf "$REV" .state)"; b="$(_prf "$REV" .baseRefName)"; h="$(_prf "$REV" .headRefOid)"
  [[ "$st" == OPEN ]] || { bad "revert pr=$REV state=$st"; return; }
  [[ "$b" == main ]] || { bad "revert pr=$REV base=$b, not main"; return; }
  [[ "$h" =~ ^[0-9a-f]{3,40}$ ]] || { unv "revert pr=$REV head unreadable"; return; }
  cmp="$(_api "repos/$REPO/compare/$M_SHA...$h" '.[0].status // error("shape")')" || { unv "compare squash...revert unreadable"; return; }
  [[ "$cmp" == ahead || "$cmp" == identical ]] || { bad "revert pr=$REV is not rebuilt on the squash ${M_SHA:0:10} (compare=$cmp)"; return; }
  local p; p="$(_revert_pid "$REV" "$JB1")"
  [[ "${p%% *}" == ok ]] || { _emit3 "$p"; return; }
  _green "$REV" revert || return
  ok "revert pr=$REV open base=main on squash ${M_SHA:0:10} ${p#ok } $GREEN_S"
}
it_f7_no_inflight() {
  local m s c busy="" err="" n=0 members
  members="$(f7_set "$ROOT/.github/workflows")" || { unv "the F7 set could not be derived"; return; }
  [[ -n "$members" ]] || { unv "the derived F7 set is empty"; return; }
  while read -r m; do
    n=$((n + 1))
    for s in queued in_progress waiting; do
      c="$(_api1 "repos/$REPO/actions/workflows/$m/runs?status=$s&per_page=1" '.[0].total_count // error("shape")')"
      if [[ ! "$c" =~ ^[0-9]+$ ]]; then err+=" ${m%.y*ml}:$s"; elif (( c > 0 )); then busy+=" ${m%.y*ml}:$s=$c"; fi
    done
  done <<< "$members"
  if [[ -n "$busy" ]]; then bad "f7=$n in flight:$busy"
  elif [[ -n "$err" ]]; then unv "f7=$n unreadable:$err"
  else ok "f7=$n none queued, in_progress or waiting"; fi
}
it_rc3() {
  [[ -n "$JC" && -n "$JB2" ]] || { unv "needs --jc-pr and --jb2-pr"; return; }
  _pr "$JC" || { unv "J-c pr=$JC unreadable"; return; }
  _pr "$JB2" || { unv "J-b2 pr=$JB2 unreadable"; return; }
  local st b hr s rc=0
  st="$(_prf "$JC" .state)"; b="$(_prf "$JC" .baseRefName)"; hr="$(_prf "$JB2" .headRefName)"
  [[ "$st" == OPEN ]] || { bad "J-c pr=$JC state=$st"; return; }
  [[ -n "$hr" && "$b" == "$hr" ]] || { bad "J-c pr=$JC base=$b is not J-b2's head $hr"; return; }
  _sets_web1 "$JC" || rc=$?
  [[ "$rc" == 2 ]] && { unv "J-c pr=$JC files unreadable"; return; }
  [[ "$rc" == 0 ]] || { bad "J-c pr=$JC diff does not set jump_holder web-1"; return; }
  _green "$JC" J-c || return
  ok "J-c pr=$JC open, stacked on $hr, sets web-1, $GREEN_S"
}
it_jc_green() {
  [[ -n "$JC" ]] || { unv "no --jc-pr given"; return; }
  _pr "$JC" || { unv "J-c pr=$JC unreadable"; return; }
  local st b h behind s rc=0
  st="$(_prf "$JC" .state)"; b="$(_prf "$JC" .baseRefName)"; h="$(_prf "$JC" .headRefOid)"
  [[ "$st" == OPEN ]] || { bad "J-c pr=$JC state=$st"; return; }
  [[ "$b" == main ]] || { bad "J-c pr=$JC base=$b, not main"; return; }
  _sets_web1 "$JC" || rc=$?
  [[ "$rc" == 2 ]] && { unv "J-c pr=$JC files unreadable"; return; }
  [[ "$rc" == 0 ]] || { bad "J-c pr=$JC diff is empty or does not set jump_holder web-1"; return; }
  [[ "$h" =~ ^[0-9a-f]{3,40}$ ]] || { unv "J-c pr=$JC head unreadable"; return; }
  behind="$(_api "repos/$REPO/compare/main...$h" '.[0].behind_by // error("shape")')" || { unv "compare main...J-c unreadable"; return; }
  [[ "$behind" =~ ^[0-9]+$ ]] || { unv "compare main...J-c unreadable"; return; }
  [[ "$behind" == 0 ]] || { bad "J-c pr=$JC is behind main by $behind"; return; }
  _green "$JC" J-c || return
  ok "J-c pr=$JC open on main, sets web-1, behind_by=0, $GREEN_S"
}
EVID_REL="knowledge-base/project/specs/feat-12867-jump-b-flip/jb-evidence.md"
ISO_RE='[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z'
ARM_RE="^JB_ARM_RUN v=1 run_id=[0-9]{1,20} started_at=$ISO_RE completed_at=$ISO_RE verdict=(PASS|FAIL) server_id=[0-9]{1,20} boot_id=[0-9a-f]{32} lock_sha256=[0-9a-f]{64} bastion_pin_sha256=[0-9a-f]{64} web2_pin_sha256=[0-9a-f]{64} git_data_fp=SHA256:[A-Za-z0-9+/]{43} ci_ssh_fp=SHA256:[A-Za-z0-9+/]{43}$"
ALIVE_S=3600
_af() { sed -nE "s/.* $1=([^ ]*).*/\1/p" <<< "$2"; } # <field> <JB_ARM_RUN line>
_keyline_sha() { [[ -f "$1" ]] || return 1; grep -v '^#' "$1" | awk 'NF' | head -n 1 | tr -d '\n' | sha256sum | cut -c1-64; }
# The shared reads, once per run: ARM_ST "ok|unv|bad <evidence>", ARM_LINES, ARM_PASS (newest PASS line);
# LIVE_ST "ok|unv|bad <evidence>", LIVE_SERVER, LIVE_BOOT, READY_RUN.
ARM_ST=""; LIVE_ST=""
_arm_load() {
  [[ -n "$ARM_ST" ]] && return
  local f="$ROOT/$EVID_REL" l
  [[ -f "$f" ]] || { ARM_ST="unv $EVID_REL does not exist (Phase 5 writes it at the arm dispatch)"; return; }
  ARM_LINES="$(grep -E '^JB_ARM_RUN( |$)' "$f")"
  [[ -n "$ARM_LINES" ]] || { ARM_ST="unv $EVID_REL holds no JB_ARM_RUN line"; return; }
  while IFS= read -r l; do
    [[ "$l" =~ $ARM_RE ]] && _epoch "$(_af started_at "$l")" > /dev/null && _epoch "$(_af completed_at "$l")" > /dev/null \
      || { ARM_ST="unv a JB_ARM_RUN line in $EVID_REL is off the grammar (run_id=$(_af run_id "$l" | tr -cd '0-9'))"; return; }
  done <<< "$ARM_LINES"
  ARM_PASS="$(grep ' verdict=PASS ' <<< "$ARM_LINES" | while IFS= read -r l; do printf '%s %s\n' "$(_epoch "$(_af completed_at "$l")")" "$l"; done | sort -n | tail -n 1 | cut -d' ' -f2-)"
  [[ -n "$ARM_PASS" ]] || { ARM_ST="bad no PASS arm run in $EVID_REL ($(grep -c . <<< "$ARM_LINES") recorded)"; return; }
  ARM_ST="ok run_id=$(_af run_id "$ARM_PASS")"
}
_live_load() { # the READY replace's server id and the live boot_id
  [[ -n "$LIVE_ST" ]] && return
  LIVE_SERVER=""; LIVE_BOOT=""; READY_RUN=""
  _bsq_env || { LIVE_ST="unv $NO_BSQ"; return; }
  local runs id cr jid log found=""
  runs="$(_api1 "repos/$REPO/actions/workflows/apply-web-platform-infra.yml/runs?event=workflow_dispatch&status=completed&per_page=30" "$RUNS_Q | sort_by(.created_at) | reverse | .[] | [.id, .created_at] | @tsv")" \
    || { LIVE_ST="unv apply-web-platform-infra dispatch runs unreadable"; return; }
  while IFS=$'\t' read -r id cr; do
    [[ "$id" =~ ^[0-9]+$ ]] || continue
    _jobs "$id" || { LIVE_ST="unv run=$id jobs unreadable"; return; }
    jid="$(jq -r '.[] | select(.name == "bastion_host_replace / bastion_host_replace" and (.conclusion == "success" or .conclusion == "failure")) | .id' "$TMPD/jobs.$id.json" | head -n 1)"
    [[ "$jid" =~ ^[0-9]+$ ]] || continue
    log="$(gh api --allow-escape-sequences "repos/$REPO/actions/jobs/$jid/logs" 2> /dev/null)" || { LIVE_ST="unv run=$id bastion_host_replace log unreadable"; return; }
    grep -aq 'bastion-boot-verify: ' <<< "$log" || continue   # plan_only, or stopped before the apply
    found=1
    grep -aq 'bastion-boot-verify: READY' <<< "$log" || { LIVE_ST="bad the latest bastion replace run=$id did not report READY"; return; }
    LIVE_SERVER="$(grep -aoE '##\[notice\]server [0-9]+, fingerprint' <<< "$log" | tail -n 1 | tr -cd '0-9')"
    [[ -n "$LIVE_SERVER" ]] || { LIVE_ST="unv READY run=$id names no server id"; return; }
    READY_RUN="$id"; break
  done <<< "$runs"
  [[ -n "$found" ]] || { LIVE_ST="unv no bastion replace with boot-verify in the last 30 apply-web-platform-infra dispatch runs"; return; }
  local out
  out="$(bash "$ROOT/scripts/bastion-jump-log-read.sh" --since "$cr" 2> /dev/null)"
  grep -qE '^SOLEUR_JUMP_LOG_VERDICT outcome=(jump-use|no-jump-use|not-flowing) ' <<< "$out" || { LIVE_ST="unv the J-log boot read since $cr gave no verdict"; return; }
  LIVE_BOOT="$(grep -aE '^WARN [^ ]+ SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=[0-9a-f]{32} ts=[0-9]+ event=start ' <<< "$out" | tail -n 1 | sed -E 's/.* boot_id=([0-9a-f]{32}) .*/\1/')"
  [[ -n "$LIVE_BOOT" ]] || { LIVE_ST="unv no J-log start line since the READY run=$id ($cr)"; return; }
  LIVE_ST="ok ready_run=$READY_RUN server=$LIVE_SERVER boot=${LIVE_BOOT:0:12}"
}
it_staleness_tuple() {
  _arm_load; [[ "${ARM_ST%% *}" == ok ]] || { _emit3 "$ARM_ST"; return; }
  local l="$ARM_PASS" i="$ROOT/apps/web-platform/infra" age h w=""
  age=$(( NOW - $(_epoch "$(_af completed_at "$l")") ))
  (( age <= 7 * 86400 )) || { bad "newest PASS run_id=$(_af run_id "$l") is $((age / 3600)) h old (over 7 days): re-dispatch"; return; }
  h="$(sha256sum "$i/bastion-jump-inputs.lock" 2> /dev/null | cut -c1-64)"; [[ -n "$h" ]] || { unv "bastion-jump-inputs.lock unreadable"; return; }
  [[ "$h" == "$(_af lock_sha256 "$l")" ]] || w+=" lock"
  h="$(_keyline_sha "$i/bastion-ssh-host-key.pub")"; [[ -n "$h" ]] || { unv "bastion-ssh-host-key.pub unreadable"; return; }
  [[ "$h" == "$(_af bastion_pin_sha256 "$l")" ]] || w+=" bastion_pin"
  h="$(_keyline_sha "$i/web-2-ssh-host-key.pub")"; [[ -n "$h" ]] || { unv "web-2-ssh-host-key.pub unreadable"; return; }
  [[ "$h" == "$(_af web2_pin_sha256 "$l")" ]] || w+=" web2_pin"
  [[ -z "$w" ]] || { bad "changed since run_id=$(_af run_id "$l"):$w; re-dispatch"; return; }
  local pr pid lg gd
  pr="$(_latest_run jump-dial-probe.yml 'branch=main&status=success&per_page=1')" || { unv "jump-dial-probe runs unreadable"; return; }
  [[ -n "$pr" ]] || { unv "no successful jump-dial-probe run on main (the git-data pin read)"; return; }
  read -r pid _ <<< "$pr"
  [[ "$pid" =~ ^[0-9]+$ ]] || { unv "jump-dial-probe run id unreadable"; return; }
  lg="$(gh run view "$pid" --repo "$REPO" --log 2> /dev/null)" || { unv "jump-dial-probe run=$pid log unreadable"; return; }
  gd="$(grep -aoE 'git_data_pin=present fp=SHA256:[A-Za-z0-9+/]{43}' <<< "$lg" | tail -n 1)"; gd="${gd##*fp=}"
  [[ -n "$gd" ]] || { unv "jump-dial-probe run=$pid log has no git_data_pin=present line"; return; }
  [[ "$gd" == "$(_af git_data_fp "$l")" ]] || { bad "git-data pin changed since run_id=$(_af run_id "$l"): probe run=$pid fp=$gd; re-dispatch"; return; }
  _live_load; [[ "${LIVE_ST%% *}" == ok ]] || { _emit3 "$LIVE_ST"; return; }
  [[ "$LIVE_SERVER" == "$(_af server_id "$l")" ]] || w+=" server_id(live $LIVE_SERVER)"
  [[ "$LIVE_BOOT" == "$(_af boot_id "$l")" ]] || w+=" boot_id(live ${LIVE_BOOT:0:12})"
  [[ -z "$w" ]] || { bad "changed since run_id=$(_af run_id "$l"):$w; re-dispatch"; return; }
  ok "run_id=$(_af run_id "$l") PASS $((age / 3600)) h ago; lock, pins, git-data fp (probe run=$pid), server=$LIVE_SERVER, boot=${LIVE_BOOT:0:12} equal; ci_ssh_fp not read live: a rotation is refused at apply by C2 ci_key_rotation_gate"
}
it_dr2() {
  _arm_load; [[ "${ARM_ST%% *}" == ok ]] || { _emit3 "$ARM_ST"; return; }
  local l="$ARM_PASS" last first since out v ev t e outside="" w win
  _live_load; [[ "${LIVE_ST%% *}" == ok ]] || { _emit3 "$LIVE_ST"; return; }
  [[ "$LIVE_SERVER" == "$(_af server_id "$l")" && "$LIVE_BOOT" == "$(_af boot_id "$l")" ]] \
    || { bad "READY run=$READY_RUN server=$LIVE_SERVER boot=${LIVE_BOOT:0:12} is not the tuple's (server=$(_af server_id "$l") boot=$(_af boot_id "$l" | cut -c1-12))"; return; }
  last="$(while IFS= read -r w; do _epoch "$(_af completed_at "$w")"; done <<< "$ARM_LINES" | sort -n | tail -n 1)"
  first="$(while IFS= read -r w; do _epoch "$(_af started_at "$w")"; done <<< "$ARM_LINES" | sort -n | head -n 1)"
  (( NOW >= last + ALIVE_S )) || { unv "too early: the arm read opens one alive interval after the last arm run, at $(_iso $((last + ALIVE_S)))"; return; }
  since="$(_iso $((first - 60)))"
  out="$(bash "$ROOT/scripts/bastion-jump-log-read.sh" --since "$since" 2> /dev/null)"
  v="$(grep -oE '^SOLEUR_JUMP_LOG_VERDICT outcome=[a-z-]+ reason=[a-z-]+' <<< "$out" | tail -n 1)"; v="${v#SOLEUR_JUMP_LOG_VERDICT }"
  [[ -n "$v" && "$v" != "outcome=no-verdict"* ]] || { unv "the J-log arm read since $since gave no verdict"; return; }
  win="$(while IFS= read -r w; do printf '%s %s\n' "$(_epoch "$(_af started_at "$w")")" "$(_epoch "$(_af completed_at "$w")")"; done <<< "$ARM_LINES")"
  while read -r _ ev _; do
    t="$(_epoch "$ev")" || { unv "a J-log EVENT time is unreadable"; return; }
    e=1; while read -r a b; do (( t >= a && t <= b )) && { e=0; break; }; done <<< "$win"
    [[ "$e" == 0 ]] || outside+=" $ev"
  done < <(grep -E '^EVENT ' <<< "$out")
  [[ -z "$outside" ]] || { bad "jump event(s) outside every recorded arm window:$outside (breach runbook)"; return; }
  local pa pb cfp acc=0 wrong=""
  pa="$(_epoch "$(_af started_at "$l")")"; pb="$(_epoch "$(_af completed_at "$l")")"; cfp="$(_af ci_ssh_fp "$l")"
  while read -r _ ev rest; do
    t="$(_epoch "$ev")"; (( t >= pa && t <= pb )) || continue
    [[ "$rest" == *" event=accept "* ]] || continue
    acc=$((acc + 1))
    [[ " $rest " == *" key_fp=$cfp "* ]] || wrong+=" $ev:$(sed -nE 's/.* key_fp=([^ ]*).*/\1/p' <<< "$rest")"
  done < <(grep -E '^EVENT ' <<< "$out")
  [[ -z "$wrong" ]] || { bad "accept(s) in the PASS window run_id=$(_af run_id "$l") with a key other than ci_ssh_fp $cfp:$wrong"; return; }
  [[ "$v" == *" reason=none" ]] || { unv "the J-log arm read since $since is not covered ($v)"; return; }
  [[ "$v" == "outcome=jump-use reason=none" ]] || { bad "J-log since $since shows no jump use over the arm windows ($v)"; return; }
  (( acc > 0 )) || { unv "no accept line inside the newest PASS window run_id=$(_af run_id "$l"), so ci_ssh_fp is not proven"; return; }
  local hb; hb="$(_hb soleur-bastion-prd)"
  [[ "${hb%% *}" == ok ]] || { _emit3 "$hb"; return; }
  ok "READY run=$READY_RUN server=$LIVE_SERVER boot=${LIVE_BOOT:0:12} equal the tuple; $acc accept(s) in the PASS window carry ci_ssh_fp; J-log since $since $v, $(grep -c '^EVENT ' <<< "$out") events inside $(grep -c . <<< "$win") arm window(s); ${hb#ok }"
}
it_connector_census() { unv "needs a read-only tunnel-connections subcommand in plugins/soleur/scripts/cloudflare-readonly.sh; issue to be filed"; }
_uf_since() { # <phase> <before window>: prints the --since for the phase, or nothing
  if [[ "$1" == before ]]; then printf '%s' "$2"; return; fi
  [[ -n "$JB2" ]] || return 0
  _pr "$JB2" || return 0
  [[ "$(_prf "$JB2" .state)" == MERGED ]] && _prf "$JB2" .mergedAt
}
DUR=""; DUR_T=""; UFD=""; UFD_T=""
_during_eval() {
  [[ -n "$DUR" ]] && return
  local save_item="$ITEM" save_em="$EMITTED"
  ITEM=during_read; EMITTED=0
  DUR="$( [[ -n "$JB2" ]] || { unv "no --jb2-pr given"; exit 0; }; _jump_up_read "$JB2" bastion 1 0; printf 'T=%s\n' "$JU_T")"
  DUR_T="$(sed -n 's/^T=//p' <<< "$DUR")"; DUR="$(grep -v '^T=' <<< "$DUR")"
  ITEM="$save_item"; EMITTED="$save_em"
}
it_during_read() { _during_eval; local r ev; r="$(sed -n 's/.* result=\([a-z]*\) .*/\1/p' <<< "$DUR")"; ev="$(sed -n 's/.* evidence=//p' <<< "$DUR")"; emit "${r:-unverified}" "${ev:-no result}"; }
_ufd_eval() {
  [[ -n "$UFD" ]] && return
  UFD="unv"; local runs id st con sha cr up v=""
  [[ -n "$JB2" ]] || { UFD="unv no --jb2-pr given"; return; }
  _pr "$JB2" || { UFD="unv J-b2 pr=$JB2 unreadable"; return; }
  [[ "$(_prf "$JB2" .state)" == MERGED ]] || { UFD="unv J-b2 pr=$JB2 not merged"; return; }
  local mat; mat="$(_prf "$JB2" .mergedAt)"
  runs="$(_runs_asc jump-dial-probe.yml "event=workflow_dispatch&branch=main&status=completed&per_page=20&created=>=$mat")" || { UFD="unv probe runs unreadable"; return; }
  local me; me="$(_epoch "$mat")" || { UFD="unv J-b2 merge time unreadable"; return; }
  while IFS=$'\t' read -r id st con sha cr up; do
    [[ "$id" =~ ^[0-9]+$ ]] || continue
    [[ "$(_epoch "$cr")" -ge "$me" ]] 2> /dev/null || continue
    _run_logs "$id" || { UFD="unv probe run=$id logs unreadable"; return; }
    v="$(grep -aoE 'SOLEUR_JUMP_DIAL v=1 holder=[a-z0-9-]+ verdict=[A-Z]+ targets=[0-9]+ ok=[0-9]+' "$TMPD/log.$id" | tail -n 1)"
    if [[ -n "$v" ]]; then
      if [[ "$v" == "SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS targets=4 ok=4" ]]; then UFD="ok probe run=$id $v"; UFD_T="$(_epoch "$up")"
      else UFD="bad probe run=$id $v"; fi
      return
    fi
  done < <(tac <<< "$runs")
  UFD="unv no jump-dial-probe verdict since the flip at $mat"
}
it_uf_d() { _ufd_eval; _emit3 "$UFD"; }
_after_gate() { # 0 when the "after" read may be taken now; else emits unverified
  _during_eval; _ufd_eval
  [[ -n "$DUR_T" && "$UFD" == ok* && -n "$UFD_T" ]] || { unv "after: needs the during PASS and UF-d PASS first"; return 1; }
  local open=$(( DUR_T + 3600 > UFD_T ? DUR_T + 3600 : UFD_T )) close=$(( DUR_T + 14400 ))
  (( NOW >= open )) || { unv "after: too early, opens at $(_iso "$open")"; return 1; }
  (( NOW <= close )) || { unv "after: not taken by $(_iso "$close") (during PASS + 4 h); holds"; return 1; }
}
it_uf_a() { # <phase>
  [[ "$1" == after ]] && { _after_gate || return; }
  local a b; a="$(_hb soleur-git-data-prd)"; b="$(_hb soleur-git-data-host-prd)"
  if [[ "${a%% *}" == bad || "${b%% *}" == bad ]]; then bad "${a#* }; ${b#* }"
  elif [[ "${a%% *}" == ok && "${b%% *}" == ok ]]; then ok "${a#* }; ${b#* }"
  else unv "${a#* }; ${b#* }"; fi
}
it_uf_b() { # <phase>
  [[ "$1" == after ]] && { _after_gate || return; }
  local since out v
  since="$(_uf_since "$1" "$SINCE")"
  [[ -n "$since" ]] || { if [[ "$1" == before ]]; then unv "no --since given (the owner-attested session start)"; else unv "no J-b2 merge time (--jb2-pr)"; fi; return; }
  _bsq_env || { unv "$NO_BSQ"; return; }
  out="$(bash "$ROOT/scripts/followthroughs/git-data-replication-signal.sh" --since "$since" 2> /dev/null)"
  v="$(grep -oE '^verdict=[A-Z_]+ exit=[0-9]+' <<< "$out" | tail -n 1)"; v="${v%% exit=*}"; v="${v#verdict=}"
  case "$v" in
    MARKERS_PRESENT) ok "verdict=MARKERS_PRESENT since=$since $(grep -oE '^host=[a-z0-9-]+ host_verdict=[A-Z_]+' <<< "$out" | tr '\n' ' ')" ;;
    ZERO_MARKERS_WITH_SESSIONS) bad "verdict=ZERO_MARKERS_WITH_SESSIONS since=$since" ;;
    "") unv "the replication signal printed no verdict" ;;
    *) unv "verdict=$v since=$since holds (an N/A host needs its proving read printed)" ;;
  esac
}
UFC_PHRASES=('git-data replication push failed' 'git-data replication shed' 'git-data replication push pin fault' 'git-data replication refused' 'ensure-workspace-repo silent fallback')
it_uf_c() { # <phase>
  [[ "$1" == after ]] && { _after_gate || return; }
  local since rows ages p n hits=""
  since="$(_uf_since "$1" 24h)"
  [[ -n "$since" ]] || { unv "no J-b2 merge time (--jb2-pr)"; return; }
  _bsq_env || { unv "$NO_BSQ"; return; }
  rows="$(bash "$ROOT/scripts/betterstack-query.sh" --since "$since" --grep 'agent_sessions_live=' --limit 400 2> /dev/null)" || { unv "the control read failed"; return; }
  ages="$(jq -rs --argjson now "$NOW" 'map({h: ((.raw | fromjson? | .host_name) // "unknown"), t: (.dt | sub("\\.[0-9]+$"; "") | strptime("%Y-%m-%d %H:%M:%S") | mktime)})
      | group_by(.h) | map("\(.[0].h)=\($now - (map(.t) | max))") | join(" ")' <<< "$rows" 2> /dev/null)" || { unv "the control read did not decode"; return; }
  [[ -n "$ages" ]] || { unv "the control read is empty (a failed read prints nothing too)"; return; }
  for p in $ages; do [[ "${p#*=}" =~ ^-?[0-9]+$ && "${p#*=}" -lt 120 ]] || { unv "the control read is stale: newest row age_s $ages"; return; }; done
  for p in "${UFC_PHRASES[@]}"; do
    rows="$(bash "$ROOT/scripts/betterstack-query.sh" --since "$since" --grep "$p" --limit 400 2> /dev/null)" || { unv "the read for '$p' failed"; return; }
    if [[ "$p" == 'ensure-workspace-repo silent fallback' ]]; then n="$(grep -c 'git-data-overlay' <<< "$rows")"; else n="$(grep -c . <<< "$rows")"; fi
    [[ "$n" == 0 ]] || hits+=" ${p// /_}=$n"
  done
  if [[ -n "$hits" ]]; then bad "since=$since rows:$hits"; else ok "since=$since control age_s $ages; zero rows for all ${#UFC_PHRASES[@]} phrases"; fi
}
_closers() { # <n>: "issue <merged closer numbers>" or "pr <merged>", or non-zero
  gh api graphql -F n="$1" -f query='query($n:Int!){repository(owner:"jikig-ai",name:"soleur"){issueOrPullRequest(number:$n){__typename ... on Issue{state closedByPullRequestsReferences(first:50,includeClosedPrs:true){nodes{number merged}}} ... on PullRequest{state merged}}}}' 2> /dev/null \
    | jq -er '.data.repository.issueOrPullRequest | if .__typename == "PullRequest" then "pr \(.merged)"
        elif .__typename == "Issue" then "issue " + ([.closedByPullRequestsReferences.nodes[] | select(.merged) | .number | tostring] | join(","))
        else error("shape") end' 2> /dev/null
}
it_unmerged_or_cited() { # <n> <what to cite>
  local c; c="$(_closers "$1")" || { unv "#$1 unreadable"; return; }
  case "$c" in
    "issue "|"pr false") ok "#$1: no merged PR (${c%% *})" ;;
    "issue "*) unv "#$1 closed by merged PR(s) ${c#issue }: cite $2 by hand" ;;
    "pr true") unv "#$1 merged: cite $2 by hand" ;;
    *) unv "#$1 unreadable" ;;
  esac
}
it_b_pre_4a() { it_unmerged_or_cited 13116 "its DR-1 call"; }
it_c4_12880() { it_unmerged_or_cited 12880 "that the allowlist admits 10.0.1.10 and 10.0.1.70"; }
it_arm_pass() {
  local runs id st con sha cr up v lim=$(( NOW - 7 * 86400 ))
  runs="$(_runs_asc jump-dial-probe.yml "event=workflow_dispatch&branch=main&status=completed&per_page=20&created=>=$(_iso "$lim")")" || { unv "probe runs unreadable"; return; }
  while IFS=$'\t' read -r id st con sha cr up; do
    [[ "$id" =~ ^[0-9]+$ ]] || continue
    [[ "$(_epoch "$cr")" -ge "$lim" ]] 2> /dev/null || continue
    _run_logs "$id" || { unv "probe run=$id logs unreadable"; return; }
    v="$(grep -aoE 'SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=[A-Z]+ reason=[a-z_]+ hops=[0-9]+ targets=[0-9]+ ok=[0-9]+' "$TMPD/log.$id" | tail -n 1)"
    [[ -n "$v" ]] || continue
    if [[ "$v" == *" verdict=PASS reason=ok "* ]]; then ok "probe run=$id created=$cr $v"; else bad "probe run=$id created=$cr $v"; fi
    return
  done < <(tac <<< "$runs")
  unv "no SOLEUR_JUMP_REHEARSAL verdict in the last 7 days"
}
it_guard2_green() {
  [[ -n "$JB2" ]] || { unv "no --jb2-pr given"; return; }
  _pr "$JB2" || { unv "J-b2 pr=$JB2 unreadable"; return; }
  _green "$JB2" J-b2 || return
  ok "J-b2 pr=$JB2 head $(_prf "$JB2" .headRefOid | cut -c1-10) $GREEN_S"
}
it_zero_drift() {
  local r n
  r="$(_latest_run scheduled-terraform-drift.yml 'status=completed&per_page=1')" || { unv "drift runs unreadable"; return; }
  [[ -n "$r" ]] || { unv "no completed drift run"; return; }
  n="$(_api "repos/$REPO/issues?labels=infra-drift&state=open&per_page=10" 'if all(.[]; type == "array") then [.[][]] | length else error("shape") end')" || { unv "infra-drift issues unreadable"; return; }
  read -r id _ con _ up <<< "$r"
  if [[ "$con" == success && "$n" == 0 ]]; then ok "drift run=$id conclusion=success at $up; open infra-drift issues=0"
  else bad "drift run=$id conclusion=$con; open infra-drift issues=$n"; fi
}
it_c2_refusal_cited() {
  local lib="$ROOT/tests/scripts/lib/jump-holder-gate.sh" wf="$ROOT/.github/workflows/apply-web-platform-infra.yml"
  [[ -f "$lib" && -f "$wf" ]] || { unv "jump-holder-gate.sh or apply-web-platform-infra.yml absent"; return; }
  grep -qE '^ci_key_rotation_gate\(\)' "$lib" || { bad "ci_key_rotation_gate is not defined in tests/scripts/lib/jump-holder-gate.sh"; return; }
  local n; n="$(grep -c 'ci_key_rotation_gate' "$wf")"
  if [[ "$n" -gt 0 ]]; then ok "C2 ci_key_rotation_gate defined and called in apply-web-platform-infra.yml ($n refs)"
  else bad "ci_key_rotation_gate is not called by apply-web-platform-infra.yml"; fi
}
it_r12_tunnel_write() {
  local a c
  a="$(_latest_run apply-web-platform-infra.yml 'branch=main&event=push&status=completed&per_page=1')" || { unv "push-apply runs unreadable"; return; }
  [[ -n "$a" ]] || { unv "no completed push-apply run on main"; return; }
  read -r aid _ acon asha _ <<< "$a"
  _jobs "$aid" || { unv "push-apply run=$aid jobs unreadable"; return; }
  c="$(_step "$aid" "$TUNNEL_WRITE" | tr '\n' ' ')"; c="${c% }"
  if [[ "$c" == success ]]; then ok "push-apply run=$aid sha=${asha:0:10} tunnel write (Terraform apply)=success"
  else bad "push-apply run=$aid sha=${asha:0:10} conclusion=$acon tunnel write (Terraform apply)=${c:-absent}"; fi
}
it_jlog_flowing() {
  _bsq_env || { unv "$NO_BSQ"; return; }
  local out rc=0 v
  out="$(bash "$ROOT/scripts/bastion-jump-log-read.sh" --since "$(date -u -d "@$(( NOW - 7200 ))" '+%Y-%m-%d %H:%M:%S')" 2> /dev/null)" || rc=$?
  v="$(grep -oE '^SOLEUR_JUMP_LOG_VERDICT outcome=[a-z-]+ reason=[a-z-]+' <<< "$out" | tail -n 1)"
  case "$v" in
    *" reason=none") ok "${v#SOLEUR_JUMP_LOG_VERDICT } rc=$rc (last 2 h)" ;;
    *" reason="@(tail-unproven|stale|start|gap|refused|hole)) bad "${v#SOLEUR_JUMP_LOG_VERDICT } rc=$rc" ;;
    *) unv "J-log read gave no verdict (rc=$rc ${v#SOLEUR_JUMP_LOG_VERDICT })" ;;
  esac
}
it_keeper_green() {
  [[ -f "$ROOT/.github/workflows/jump-drain-keeper.yml" ]] || { unv "the keeper workflow jump-drain-keeper.yml does not exist yet (J-b2)"; return; }
  local r; r="$(_latest_run jump-drain-keeper.yml 'status=completed&per_page=1')" || { unv "keeper runs unreadable"; return; }
  [[ -n "$r" ]] || { unv "no completed keeper run"; return; }
  read -r id _ con _ up <<< "$r"
  if [[ "$con" == success ]]; then ok "keeper run=$id success at $up"; else bad "keeper run=$id conclusion=$con"; fi
}
it_r11_lock_row() {
  local t="$ROOT/apps/web-platform/infra/bastion.test.sh"
  [[ -f "$t" ]] && grep -q 'jump_holder_committed' "$t" || { unv "the R11 JUMP freeze row (bastion.test.sh reading jump_holder_committed) does not exist yet (J-b2)"; return; }
  local r; r="$(_latest_run validate-vector-config.yml 'branch=main&status=completed&per_page=1')" || { unv "validate-vector-config runs unreadable"; return; }
  [[ -n "$r" ]] || { unv "no completed validate-vector-config run on main"; return; }
  read -r id _ con _ _ <<< "$r"
  if [[ "$con" == success ]]; then ok "R11 row present; validate-vector-config run=$id success on main"; else bad "R11 row present; validate-vector-config run=$id conclusion=$con"; fi
}

# ── acts ──────────────────────────────────────────────────────────────────────────────────────────────────────
case "$ACT" in
  jb1-merge)
    item base_check it_base_check; item weekdays it_weekdays; item outage_episode it_outage_episode
    item b_pre_1 it_b_pre_1; item b_pre_4c it_b_pre_4c; item revert_branch_green it_revert_branch_green ;;
  jb1-dispatch)
    item jb1_merged it_jb1_merged; item post_merge_push_apply it_post_merge_push_apply
    item revert_on_main_green it_revert_on_main_green; item b_pre_4c it_b_pre_4c; item f7_no_inflight it_f7_no_inflight ;;
  jb2-merge)
    item base_check it_base_check; item weekdays it_weekdays; item outage_episode it_outage_episode
    item b_pre_1 it_b_pre_1; item b_pre_4c it_b_pre_4c; item rc3 it_rc3; item f7_no_inflight it_f7_no_inflight
    item dr2 it_dr2; item uf_a_before it_uf_a before; item uf_b_before it_uf_b before; item uf_c_before it_uf_c before
    item b_pre_4a it_b_pre_4a; item c4_12880 it_c4_12880; item arm_pass it_arm_pass; item staleness_tuple it_staleness_tuple
    item guard2_green it_guard2_green; item zero_drift it_zero_drift; item connector_census it_connector_census
    item c2_refusal_cited it_c2_refusal_cited; item r12_tunnel_write it_r12_tunnel_write ;;
  post-flip)
    item during_read it_during_read; item jc_green it_jc_green
    item uf_a_during it_uf_a during; item uf_c_during it_uf_c during ;;
  post-flip-after)
    item uf_d it_uf_d; item uf_b_during it_uf_b during
    item uf_a_after it_uf_a after; item uf_b_after it_uf_b after; item uf_c_after it_uf_c after ;;
  later-act)
    item jc_green it_jc_green; item jlog_flowing it_jlog_flowing; item b_pre_4c it_b_pre_4c
    item r12_tunnel_write it_r12_tunnel_write; item keeper_green it_keeper_green; item r11_lock_row it_r11_lock_row ;;
esac
if [[ "$N_BAD" == 0 && "$N_UNV" == 0 && "$N_OK" -gt 0 ]]; then v=GO; rc=0; else v=STOP; rc=1; fi
printf 'SOLEUR_JUMP_PREFLIGHT v=1 act=%s verdict=%s ok=%s bad=%s unverified=%s\n' "$ACT" "$v" "$N_OK" "$N_BAD" "$N_UNV"
exit "$rc"
