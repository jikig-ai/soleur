#!/usr/bin/env bash
# jump-flip-preflight.sh (#12867 J-b, Ruling B, plan U3/U4): the Class R reads before each act of the jump flip, read-only.
#
#   bash scripts/jump-flip-preflight.sh --act <act> [--jb1-pr <n>] [--revert-pr <n>] [--jb2-pr <n>] [--jc-pr <n>] [--since <ISO-Z>]
#   bash scripts/jump-flip-preflight.sh --print-f7 [--workflows-dir <dir>]
#
# The Better Stack and Cloudflare tunnel-connections reads need their credentials in the environment; this script never fetches them. Run it as
#   doppler run -p soleur -c prd_terraform --no-exit-on-missing-only-secrets --only-secrets DOPPLER_PROJECT,DOPPLER_CONFIG,CF_ACCOUNT_ID,CF_TUNNEL_ID,CF_API_TOKEN_TUNNEL_READ,BETTERSTACK_API_TOKEN_READONLY,BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- \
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
# during PASS + 4 h; outside it they are unverified. connector_census reads committed tunnel_connector_holders at
# main's tip and invokes plugins/soleur/scripts/cloudflare-readonly.sh tunnel-connections (failing closed as unverified
# until CF_API_TOKEN_TUNNEL_READ and CF_TUNNEL_ID are provisioned in prd_terraform, or when committed holders > 1
# post-C-b because local preflight lacks Sentry bastion-identity read). UF-b NO_SESSIONS is unverified, never ok.
#
# THE REVERT (revert_branch_green, revert_on_main_green): `git patch-id --verbatim` (whitespace-exact) of the revert PR's diff (gh pr diff)
# must equal that of the inverse of J-b1's change. Before the squash: `git diff <J-b1 head> <merge base>` (the merge
# base from compare main...head), after checking that `git diff <merge base> <J-b1 head>` has the patch-id of J-b1's
# PR diff (gh pr diff). Once --jb1-pr is MERGED: `git diff <squash> <squash>^1`, the diff `git revert <squash>`
# commits. The inverse is a real reverse diff from the local clone's objects (read-only), never the PR text inverted:
# a diff is not symmetric, so inverted text can carry another patch-id. Every local diff is pinned to myers, -U3, the
# algorithm GitHub's PR diff matched on #13684, whatever the clone's diff.algorithm. A mismatch is bad; a diff that
# cannot be read or reads empty, or a commit not in the local clone (git fetch first), is unverified.
#
# JB-EVIDENCE (staleness_tuple, dr2; plan R6, DR-2, Phase 5 step 5). One line per arm dispatch, printed by
# `jump-flip-preflight.sh --record-arm <run_id>` (read-only) and appended by J-b2's PR to
# knowledge-base/engineering/operations/jump-flip-evidence.md (a durable path: ship's archive moves specs/, never
# engineering/operations/). The act reads the file at J-b2's PR head (git show; --jb2-pr), not the working tree.
# Every run-bound field is re-derived from the run on each read and must equal the line, so a hand-typed or stale
# window cannot pass (ruled by CTO agent, 2026-12-10, review D1/D2). At column 0, fields in this order:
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
# JB_ARM_RUN line off this grammar is unverified for both items. Run-bound fields (run_id, started_at = the run's
# run_started_at, completed_at = its last job's completed_at, verdict, the lock and pin hashes at the run's head_sha,
# git_data_fp = the run's own column-0 pin line) must re-derive byte-equal: the run is jump-dial-probe.yml on main,
# workflow_dispatch, attempt 1, this repo; verdict PASS needs a successful run with exactly one column-0
# `SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=PASS reason=ok hops=3 targets=3 ok=3` line, anything else is FAIL.
# server_id, boot_id and ci_ssh_fp are read live by --record-arm (ci_ssh_fp is the one key_fp of the accepts in the
# window; none or two refuses): ci_ssh_fp is a consistency check, its provenance rests on C2.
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
# MAIN'S TIP (review D5): the F7 workflows, the lock and pins, C2's files and the keeper file are read from main's tip
# as GitHub reports it (gh api repos/<repo>/commits/main), extracted with git archive from the local clone; a tip not
# in the clone is unverified (git fetch origin main). Executed readers still run from this checkout.
# TEST SEAM (JFP_TEST=1 only): JFP_ROOT (repo root), JFP_NOW (epoch seconds).
set -uo pipefail
case "$-" in
  *x*)
    if [ -n "${BETTERSTACK_QUERY_PASSWORD:+x}${BS_TOKEN:+x}${BETTERSTACK_API_TOKEN_READONLY:+x}${CF_API_TOKEN_TUNNEL_READ:+x}${CF_API_TOKEN:+x}" ]; then
      printf '[FATAL] jump-flip-preflight: refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac
shopt -s extglob
export LC_ALL=C
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
NOW_PIN=""
if [[ "${JFP_TEST:-}" == 1 ]]; then
  [[ -n "${JFP_ROOT:-}" ]] && ROOT="$JFP_ROOT"
  [[ "${JFP_NOW:-}" =~ ^[0-9]{1,12}$ ]] && NOW_PIN="$JFP_NOW"
fi
_now_s() {
  if [[ -n "$NOW_PIN" ]]; then printf '%s\n' "$NOW_PIN"; else date -u +%s; fi
}
NOW="$(_now_s)"
REPO="jikig-ai/soleur"
WINDOW_START="2026-12-02T01:41:49Z"
EPISODE_MAX_S=14400
SSH_STAGE="Terraform apply (SSH-provisioned resources, over the bridge)"
TUNNEL_WRITE="Terraform apply"
PAR=8
ACTS_RE='^(jb1-merge|jb1-dispatch|jb2-merge|post-flip|post-flip-after|later-act)$'

usage() {
  printf 'usage: jump-flip-preflight.sh --act <jb1-merge|jb1-dispatch|jb2-merge|post-flip|post-flip-after|later-act> [--jb1-pr N] [--revert-pr N] [--jb2-pr N] [--jc-pr N] [--since YYYY-MM-DDTHH:MM:SSZ]\n       jump-flip-preflight.sh --print-f7 [--workflows-dir DIR]\n       jump-flip-preflight.sh --record-arm RUN_ID\n' >&2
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
ACT=""; JB1=""; REV=""; JB2=""; JC=""; SINCE=""; PRINT_F7=0; WFDIR=""; RECORD=""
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
    --record-arm) [[ "${2:-}" =~ ^[0-9]{1,20}$ ]] || usage; RECORD="$2"; shift 2 ;;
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
[[ -n "$RECORD" ]] && { [[ -z "$ACT$WFDIR" ]] || usage; ACT=record-arm; }
[[ -z "$WFDIR" && ( "$ACT" =~ $ACTS_RE || -n "$RECORD" ) ]] || usage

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
_latest_concluded() { # as _latest_run over the newest 20, skipping cancelled and skipped runs (a superseded push is not a verdict)
  _api1 "repos/$REPO/actions/workflows/$1/runs?$2&per_page=20" "$RUNS_Q | map(select(.conclusion != \"cancelled\" and .conclusion != \"skipped\")) | .[0] // empty | [.id, .status, (.conclusion // \"none\"), .head_sha, (.updated_at // \"\")] | @tsv"
}
TAB=$'\t'
_line_t() { # <job-log line>: the epoch of its leading timestamp (fraction dropped), or nothing
  local t; t="$(sed -nE 's/^([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\.[0-9]+)?Z .*/\1Z/p' <<< "$1")"; _epoch "$t"
}
LOG_TS='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z ' # a job-log line starts with its timestamp; a producer's line follows it at column 0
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
  out="$(gh pr view "$1" --repo "$REPO" --json number,state,isDraft,baseRefName,headRefName,headRefOid,mergedAt,mergeCommit,statusCheckRollup 2> /dev/null)" || return 1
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
  # A draft runs only the draft-light set (the `test` check is red by design), so it is never green here; a PR with no
  # `test` check has not run the full battery; a red `test` alone is read through ci-head-verdict.sh, the one CI-state
  # resolver (ADR-276 S3), because a stale `test` row can outlive its re-run (ruled by CTO agent, 2026-12-10, D3).
  local c reds v; GREEN_S=""
  [[ "$(jq -r '.isDraft // false' "$TMPD/pr.$1.json" 2> /dev/null)" == false ]] \
    || { unv "$2 pr=$1 is a draft: the full battery runs only after gh pr ready $1 (owner's go)"; return 1; }
  jq -e '[(.statusCheckRollup // [])[] | select(.__typename == "CheckRun" and .name == "test")] | length > 0' "$TMPD/pr.$1.json" > /dev/null 2>&1 \
    || { unv "$2 pr=$1 has no test check: the full battery has not reported"; return 1; }
  c="$(_checks "$1")" || { unv "$2 pr=$1 checks unreadable"; return 1; }
  case "${c%% *}" in
    ok) GREEN_S="${c#* }"; return 0 ;;
    bad) : ;;
    *) unv "$2 pr=$1 checks not all concluded (${c})"; return 1 ;;
  esac
  reds="$(jq -r '[(.statusCheckRollup // [])[] | select(if .__typename == "StatusContext" then (.state | IN("SUCCESS", "PENDING", "EXPECTED") | not)
      else ((.status // "COMPLETED") == "COMPLETED" and ((.conclusion // "") | IN("SUCCESS", "NEUTRAL", "SKIPPED") | not)) end) | (.name // .context)] | unique | join(",")' "$TMPD/pr.$1.json" 2> /dev/null)"
  [[ "$reds" == test ]] || { bad "$2 pr=$1 ${c#* } red: ${reds:-unread}"; return 1; }
  v="$(bash "$ROOT/plugins/soleur/scripts/ci-head-verdict.sh" verdict "$1" --repo "$REPO" 2> /dev/null | tail -n 1)"
  case "$v" in
    "SOLEUR_CI_HEAD_VERDICT state=full-decided "*" reason="@(green-test|run-success)) GREEN_S="${c#* } test=${v##* }"; return 0 ;;
    "SOLEUR_CI_HEAD_VERDICT state=full-decided "*" reason="@(run-failure|run-timed-out)) bad "$2 pr=$1 test red: ${v#SOLEUR_CI_HEAD_VERDICT }"; return 1 ;;
    *) unv "$2 pr=$1 test red, CI head verdict undecided: ${v:-no verdict line}"; return 1 ;;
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
  [[ "$(_prf "$1" .baseRefName)" == main ]] || { bad "pr=$1 merged into $(_prf "$1" .baseRefName), not main"; return 1; }
  M_AT="$(_prf "$1" .mergedAt)"; M_SHA="$(_prf "$1" .mergeCommit.oid)"
  _epoch "$M_AT" > /dev/null && [[ "$M_SHA" =~ ^[0-9a-f]{3,40}$ ]] || { unv "pr=$1 merge time or commit unreadable"; return 1; }
}
_gdiff() { # <from> <to>: the diff GitHub shows (myers, 3 lines of context, renames), whatever the clone's diff config
  git -C "$ROOT" -c diff.algorithm=myers -c diff.renames=true -c diff.noprefix=false -c diff.mnemonicPrefix=false \
    diff --diff-algorithm=myers -U3 --inter-hunk-context=0 --no-ext-diff --no-textconv --no-color "$1" "$2" 2> /dev/null
}
_have() { git -C "$ROOT" cat-file -e "$1^{commit}" 2> /dev/null; }
MAIN_ST=""; MAIN_SHA=""; MAIN_DIR=""
_main_load() { # once: main's tip (as GitHub reports it) extracted to $MAIN_DIR; MAIN_ST "ok|unv <why>"
  [[ -n "$MAIN_ST" ]] && return
  MAIN_SHA="$(gh api "repos/$REPO/commits/main" --jq .sha 2> /dev/null)"
  [[ "$MAIN_SHA" =~ ^[0-9a-f]{40}$ ]] || { MAIN_ST="unv main's tip sha is unreadable"; return; }
  _have "$MAIN_SHA" || { MAIN_ST="unv main's tip ${MAIN_SHA:0:10} is not in the local clone (git fetch origin main)"; return; }
  MAIN_DIR="$TMPD/main"; mkdir -p "$MAIN_DIR"
  local p ps=()   # a path main does not carry is absent from the extract (the readers report it), not an extract failure
  for p in .github/workflows apps/web-platform/infra tests/scripts/lib/jump-holder-gate.sh; do
    git -C "$ROOT" cat-file -e "$MAIN_SHA:$p" 2> /dev/null && ps+=("$p")
  done
  [[ " ${ps[*]} " == *" .github/workflows "* ]] && git -C "$ROOT" archive "$MAIN_SHA" "${ps[@]}" 2> /dev/null | tar -x -C "$MAIN_DIR" 2> /dev/null \
    || { MAIN_ST="unv main's tip ${MAIN_SHA:0:10} could not be extracted (its workflows, infra and the C2 library)"; return; }
  MAIN_ST="ok main=${MAIN_SHA:0:10}"
}
_pid() { # stdin: a diff -> its `git patch-id --verbatim` (40 hex), or nothing; --stable would ignore whitespace (YAML indent)
  git patch-id --verbatim 2> /dev/null | awk 'NR == 1 && $1 ~ /^[0-9a-f]{40}$/ { print $1 }'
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
      # one row per run: id, event, branch (a fork's run is not this repo's rehearsal); CAP when the day hit the API's
      # 1,000-result ceiling, which would truncate the window silently (ruled by CTO agent, 2026-12-10, D9)
      out="$(_api "repos/$REPO/actions/workflows/$wfq&created=$(_iso "$d")..$(_iso "$e")" "(if any(.[]; (.total_count // 0) >= 1000) then \"CAP\" else empty end), ($RUNS_Q | .[] | select(.head_repository.full_name == \"$REPO\") | [.id, (.event // \"\"), (.head_branch // \"\")] | @tsv)")" || return 0
      grep -qx CAP <<< "$out" && { REH="err:a day of $wfq holds 1000+ runs (the API's result cap), so the window cannot be read whole"; return 0; }
      [[ -z "$out" ]] || printf '%s\n' "$out" >> "$ids"
      d="$nd"
    done
  done
  sort -u -o "$ids" "$ids"
  grep -q . "$ids" || { REH="err:no runs in the window"; return 0; }
  awk -F'\t' '!(NF == 3 && $1 ~ /^[0-9]+$/ && $2 ~ /^[a-z_]+$/ && $3 != "") { b = 1 } END { exit !b }' "$ids" && { REH="err:a run row is malformed"; return 0; }
  cut -f1 "$ids" | sort -u | xargs -P "$PAR" -I{} bash -c '_reh_runs "$1" "$2" "$3"' _ "$REPO" {} "$TMPD"
  if compgen -G "$TMPD/rj/*.err" > /dev/null; then REH="err:the jobs of $(find "$TMPD/rj" -name '*.err' | wc -l | tr -d ' ') run(s) are unreadable"; return 0; fi
  find "$TMPD/rj" -type f -exec cat {} + 2> /dev/null | awk -F'\t' 'NF == 5 && !seen[$1 FS $3]++' > "$TMPD/reh.jobs"
  [[ -s "$TMPD/reh.jobs" ]] || { REH="err:no bastion-boot-rehearsal executions in the window"; return 0; }
  cut -f2 "$TMPD/reh.jobs" | xargs -P "$PAR" -I{} bash -c '_reh_job "$1" "$2" "$3"' _ "$REPO" {} "$TMPD"
  if compgen -G "$TMPD/rv/*.err" > /dev/null; then REH="err:$(find "$TMPD/rv" -name '*.err' | wc -l | tr -d ' ') job log(s) are unreadable"; return 0; fi
  REH_OUT="$(python3 -I - "$TMPD/reh.jobs" "$TMPD/rv" "$WINDOW_START" "$EPISODE_MAX_S" "$ids" 2> /dev/null <<'PY'
import datetime, os, sys
jobs, vdir, ws, maxep, idf = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5]
def ep(s): return int(datetime.datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc).timestamp())
runs = {}
for ln in open(idf):
    rid, ev, br = ln.rstrip("\n").split("\t")
    runs[int(rid)] = (ev, br)
W = ep(ws); allrows = []
for ln in open(jobs):
    rid, jid, st, ct, concl = ln.rstrip("\n").split("\t")
    jv, verdict, arch = open(os.path.join(vdir, jid + ".v")).read().rstrip("\n").split("\t")
    s, c = ep(st), ep(ct)
    if s < W: continue
    ev, br = runs[int(rid)]
    allrows.append((s, int(rid), c, not (concl == "success" and verdict == "PASS"), int(arch) > 0, br, ev in ("push", "schedule", "workflow_dispatch") and br == "main"))
allrows.sort()
def episodes(rows):
    out = []; i = 0; n = len(rows)
    while i < n:
        if not rows[i][3]: i += 1; continue
        j = i
        while j < n and rows[j][3]: j += 1
        if j - i >= 2:
            start = rows[i - 1][2] if i > 0 else rows[i][0]
            out.append((None if j >= n else rows[j][0] - start, all(r[4] for r in rows[i:j]), len({r[5] for r in rows[i:j]})))
        i = j
    return out
# the rate, the open-episode and weekday reads count main's own runs (push, schedule, dispatch); the outage episode
# reads every same-repo run, and counts only when its reds come from 2+ branches: a real archive outage reaches every
# branch running then, one author's pushes cannot (ruled by CTO agent, 2026-12-10, D10)
rows = [r for r in allrows if r[6]]
n = len(rows); red = sum(1 for r in rows if r[3]); eps = episodes(rows)
closed = [e[0] for e in eps if e[0] is not None]
outage = [e[0] for e in episodes(allrows) if e[0] is not None and e[1] and e[2] >= 2 and e[0] <= maxep]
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
  a="$(_latest_concluded apply-web-platform-infra.yml 'branch=main&event=push&status=completed')" || { unv "push-apply runs unreadable"; return; }
  [[ -n "$a" ]] || { unv "no concluded (non-cancelled) push-apply run on main"; return; }
  read -r aid _ acon asha _ <<< "$a"
  _jobs "$aid" || { unv "push-apply run=$aid jobs unreadable"; return; }
  c="$(_step "$aid" "$SSH_STAGE" | tr '\n' ' ')"; c="${c% }"
  r="$(_latest_concluded web-platform-release.yml 'branch=main&event=push&status=completed')" || { unv "web-platform release runs unreadable"; return; }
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
  # a red push-apply after the merge means merge the revert (Class R); the probe fallback is the arm dispatch's own
  # bridge step, read before any rehearsal dial, so a later rehearsal failure there does not decide this read
  [[ "$src" == bridge-run || "$con" == success ]] || { bad "$ev (a red push-apply after the merge: merge the revert)"; return; }
  if [[ "$3" == 1 ]]; then
    local c; c="$(_step "$id" "$SSH_STAGE" | tr '\n' ' ')"; c="${c% }"
    ev+=" ssh_stage=${c:-absent}"
    [[ "$c" == success ]] || { bad "$ev"; return; }
  fi
  # Optional kex= token emitted by .github/actions/cf-tunnel-ssh-bridge/action.yml (Jump up-check)
  # using scripts/lib/jump-dial.sh › jump_dial_check()'s closed KEX grammar (also matches `unknown`);
  # fenced strictly before jump_up_stderr= so untrusted remote stderr cannot forge a match (CTO ruling T1, #14023).
  local kex_opt='(kex=[A-Za-z0-9][A-Za-z0-9._-]*(@[A-Za-z0-9][A-Za-z0-9._-]*)? )?'
  local hs; hs="$(grep -aoE "${LOG_TS}jump_up attempt=[0-9]+ reason=ok holder=[a-z0-9-]+ ${kex_opt}jump_up_stderr=" "$TMPD/log.$id" | sed -nE "s|.* holder=([a-z0-9-]+) ${kex_opt}jump_up_stderr=\$|\1|p" | sort -u | tr '\n' ' ')"
  if [[ "$hs" == "$2 " ]]; then
    JU_T="$(_line_t "$(grep -aoE "${LOG_TS}jump_up attempt=[0-9]+ reason=ok holder=$2 ${kex_opt}jump_up_stderr=" "$TMPD/log.$id" | tail -n 1)")"
    [[ -n "$JU_T" ]] || { unv "$ev jump_up line time unreadable"; return; }
    ok "$ev jump_up reason=ok holder=$2 at $(_iso "$JU_T")"
  else
    local seen; seen="$(grep -aoE "${LOG_TS}jump_up attempt=[0-9]+ reason=[a-z_0-9]+ holder=[a-z0-9-]+" "$TMPD/log.$id" | tail -n 1)"
    bad "$ev no single jump_up reason=ok holder=$2 (ok holders: ${hs:-none}; last: ${seen#* })"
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
  _main_load; [[ "${MAIN_ST%% *}" == ok ]] || { _emit3 "$MAIN_ST"; return; }
  members="$(f7_set "$MAIN_DIR/.github/workflows")" || { unv "the F7 set could not be derived (main=${MAIN_SHA:0:10})"; return; }
  [[ -n "$members" ]] || { unv "the derived F7 set is empty"; return; }
  while read -r m; do
    n=$((n + 1))
    for s in requested queued pending waiting in_progress; do
      c="$(_api1 "repos/$REPO/actions/workflows/$m/runs?status=$s&per_page=1" '.[0].total_count // error("shape")')"
      if [[ ! "$c" =~ ^[0-9]+$ ]]; then err+=" ${m%.y*ml}:$s"; elif (( c > 0 )); then busy+=" ${m%.y*ml}:$s=$c"; fi
    done
  done <<< "$members"
  if [[ -n "$busy" ]]; then bad "f7=$n main=${MAIN_SHA:0:10} in flight:$busy"
  elif [[ -n "$err" ]]; then unv "f7=$n main=${MAIN_SHA:0:10} unreadable:$err"
  else ok "f7=$n main=${MAIN_SHA:0:10} none requested, queued, pending, waiting or in_progress"; fi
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
EVID_REL="knowledge-base/engineering/operations/jump-flip-evidence.md"
ISO_RE='[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z'
ARM_RE="^JB_ARM_RUN v=1 run_id=[0-9]{1,20} started_at=$ISO_RE completed_at=$ISO_RE verdict=(PASS|FAIL) server_id=[0-9]{1,20} boot_id=[0-9a-f]{32} lock_sha256=[0-9a-f]{64} bastion_pin_sha256=[0-9a-f]{64} web2_pin_sha256=[0-9a-f]{64} git_data_fp=SHA256:[A-Za-z0-9+/]{43} ci_ssh_fp=SHA256:[A-Za-z0-9+/]{43}$"
ALIVE_S=3600
_af() { sed -nE "s/.* $1=([^ ]*).*/\1/p" <<< "$2"; } # <field> <JB_ARM_RUN line>
_blob_sha() { git -C "$ROOT" show "$1:$2" 2> /dev/null | sha256sum | cut -c1-64; }   # <commit> <path>: a missing blob hashes empty
_blob_keyline_sha() { # <commit> <path>: the key line's sha256, or nothing
  local k; k="$(git -C "$ROOT" show "$1:$2" 2> /dev/null | grep -v '^#' | awk 'NF' | head -n 1)"; [[ -n "$k" ]] || return 1
  printf '%s' "$k" | sha256sum | cut -c1-64
}
_arm_derive() { # <run id>: "ok <run-bound fields, line order>" or "unv <why>", from the run itself (review D2)
  local id="$1" r path br ev st con att rs sha hr ct n v pass gd
  r="$(_api1 "repos/$REPO/actions/runs/$id" '.[0] | [.path, .head_branch, .event, .status, (.conclusion // "none"), (.run_attempt | tostring), (.run_started_at // ""), .head_sha, (.head_repository.full_name // "")] | @tsv')" \
    || { echo "unv arm run=$id unreadable"; return; }
  IFS=$'\t' read -r path br ev st con att rs sha hr <<< "$r"
  [[ "$path" == .github/workflows/jump-dial-probe.yml && "$br" == main && "$ev" == workflow_dispatch && "$st" == completed && "$att" == 1 && "$hr" == "$REPO" ]] \
    || { echo "unv arm run=$id is not a first-attempt jump-dial-probe dispatch on main (path=$path branch=$br event=$ev status=$st attempt=$att)"; return; }
  _epoch "$rs" > /dev/null || { echo "unv arm run=$id run_started_at unreadable"; return; }
  _jobs "$id" || { echo "unv arm run=$id jobs unreadable"; return; }
  ct="$(jq -r '[.[] | .completed_at // empty] | sort | last // empty' "$TMPD/jobs.$id.json")"
  _epoch "$ct" > /dev/null || { echo "unv arm run=$id has no job completed_at"; return; }
  _run_logs "$id" || { echo "unv arm run=$id logs unreadable"; return; }
  pass="$(grep -acE "${LOG_TS}SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=PASS reason=ok hops=3 targets=3 ok=3\$" "$TMPD/log.$id")"
  if [[ "$con" == success && "$pass" == 1 ]]; then v=PASS; else v=FAIL; fi
  gd="$(grep -aoE "${LOG_TS}git_data_pin=present fp=SHA256:[A-Za-z0-9+/]{43}\$" "$TMPD/log.$id" | sed -E 's/.*fp=//' | sort -u)"
  [[ -n "$gd" && "$gd" != *$'\n'* ]] || { echo "unv arm run=$id has no single git_data_pin=present line"; return; }
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] && _have "$sha" || { echo "unv arm run=$id head ${sha:0:10} is not in the local clone (git fetch origin main)"; return; }
  local i=apps/web-platform/infra lk bp wp
  git -C "$ROOT" cat-file -e "$sha:$i/bastion-jump-inputs.lock" 2> /dev/null || { echo "unv arm run=$id: no bastion-jump-inputs.lock at ${sha:0:10}"; return; }
  lk="$(_blob_sha "$sha" "$i/bastion-jump-inputs.lock")"
  bp="$(_blob_keyline_sha "$sha" "$i/bastion-ssh-host-key.pub")" && wp="$(_blob_keyline_sha "$sha" "$i/web-2-ssh-host-key.pub")" \
    || { echo "unv arm run=$id: a pin file has no key line at ${sha:0:10}"; return; }
  echo "ok run_id=$id started_at=$rs completed_at=$ct verdict=$v lock_sha256=$lk bastion_pin_sha256=$bp web2_pin_sha256=$wp git_data_fp=$gd"
}
_arm_bound() { # <JB_ARM_RUN line>: its run-bound fields in _arm_derive's order
  local l="$1" f o=""
  for f in run_id started_at completed_at verdict lock_sha256 bastion_pin_sha256 web2_pin_sha256 git_data_fp; do o+=" $f=$(_af "$f" "$l")"; done
  printf '%s' "${o# }"
}
_keyline_sha() { [[ -f "$1" ]] || return 1; local k; k="$(grep -v '^#' "$1" | awk 'NF' | head -n 1)"; [[ -n "$k" ]] || return 1; printf '%s' "$k" | sha256sum | cut -c1-64; }
# The shared reads, once per run: ARM_ST "ok|unv|bad <evidence>", ARM_LINES, ARM_PASS (newest PASS line);
# LIVE_ST "ok|unv|bad <evidence>", LIVE_SERVER, LIVE_BOOT, READY_RUN.
ARM_ST=""; LIVE_ST=""
_arm_load() {
  [[ -n "$ARM_ST" ]] && return
  local l h txt a b d
  [[ -n "$JB2" ]] || { ARM_ST="unv no --jb2-pr given (the evidence is read at J-b2's head)"; return; }
  _pr "$JB2" || { ARM_ST="unv J-b2 pr=$JB2 unreadable"; return; }
  h="$(_prf "$JB2" .headRefOid)"
  [[ "$h" =~ ^[0-9a-f]{40}$ ]] && _have "$h" || { ARM_ST="unv J-b2 head ${h:0:10} is not in the local clone (git fetch origin pull/$JB2/head)"; return; }
  txt="$(git -C "$ROOT" show "$h:$EVID_REL" 2> /dev/null)" || { ARM_ST="unv $EVID_REL is not at J-b2's head ${h:0:10} (J-b2 appends the --record-arm lines)"; return; }
  ARM_LINES="$(grep -E '^JB_ARM_RUN( |$)' <<< "$txt")"
  [[ -n "$ARM_LINES" ]] || { ARM_ST="unv $EVID_REL at ${h:0:10} holds no JB_ARM_RUN line"; return; }
  while IFS= read -r l; do
    [[ "$l" =~ $ARM_RE ]] && a="$(_epoch "$(_af started_at "$l")")" && b="$(_epoch "$(_af completed_at "$l")")" \
      || { ARM_ST="unv a JB_ARM_RUN line in $EVID_REL is off the grammar (run_id=$(_af run_id "$l" | tr -cd '0-9'))"; return; }
    (( a <= b && b <= NOW )) || { ARM_ST="unv JB_ARM_RUN run_id=$(_af run_id "$l") has started_at after completed_at, or completed_at in the future"; return; }
    d="$(_arm_derive "$(_af run_id "$l")")"
    [[ "${d%% *}" == ok ]] || { ARM_ST="$d"; return; }
    [[ "${d#ok }" == "$(_arm_bound "$l")" ]] || { ARM_ST="unv JB_ARM_RUN run_id=$(_af run_id "$l") does not match the run (re-record with --record-arm)"; return; }
  done <<< "$ARM_LINES"
  ARM_PASS="$(grep ' verdict=PASS ' <<< "$ARM_LINES" | while IFS= read -r l; do printf '%s %s\n' "$(_epoch "$(_af completed_at "$l")")" "$l"; done | sort -n | tail -n 1 | cut -d' ' -f2-)"
  [[ -n "$ARM_PASS" ]] || { ARM_ST="bad no PASS arm run in $EVID_REL ($(grep -c . <<< "$ARM_LINES") recorded)"; return; }
  ARM_ST="ok run_id=$(_af run_id "$ARM_PASS")"
}
_live_load() { # the READY replace's server id and the live boot_id
  [[ -n "$LIVE_ST" ]] && return
  LIVE_SERVER=""; LIVE_BOOT=""; READY_RUN=""; READY_T=""; BOOT_T=""
  _bsq_env || { LIVE_ST="unv $NO_BSQ"; return; }
  local runs id cr jid log found=""
  runs="$(_api "repos/$REPO/actions/workflows/apply-web-platform-infra.yml/runs?event=workflow_dispatch&status=completed&per_page=100&created=>=$(_iso $((NOW - 90 * 86400)))" "$RUNS_Q | sort_by(.created_at) | reverse | .[] | [.id, .created_at] | @tsv")" \
    || { LIVE_ST="unv apply-web-platform-infra dispatch runs unreadable"; return; }
  while IFS=$'\t' read -r id cr; do
    [[ "$id" =~ ^[0-9]+$ ]] || continue
    _jobs "$id" || { LIVE_ST="unv run=$id jobs unreadable"; return; }
    jid="$(jq -r '.[] | select(.name == "bastion_host_replace / bastion_host_replace" and (.conclusion == "success" or .conclusion == "failure")) | .id' "$TMPD/jobs.$id.json" | head -n 1)"
    [[ "$jid" =~ ^[0-9]+$ ]] || continue
    log="$(gh api --allow-escape-sequences "repos/$REPO/actions/jobs/$jid/logs" 2> /dev/null)" || { LIVE_ST="unv run=$id bastion_host_replace log unreadable"; return; }
    grep -aqE "${LOG_TS}(##\[error\])?bastion-boot-verify: " <<< "$log" || continue   # plan_only, or stopped before the apply
    found=1
    grep -aqE "${LOG_TS}bastion-boot-verify: READY " <<< "$log" || { LIVE_ST="bad the latest bastion replace run=$id did not report READY"; return; }
    LIVE_SERVER="$(grep -aoE "${LOG_TS}##\[notice\]server [0-9]+, fingerprint " <<< "$log" | sed -E 's/.*server ([0-9]+), .*/\1/' | sort -u)"
    [[ "$LIVE_SERVER" =~ ^[0-9]+$ ]] || { LIVE_ST="unv READY run=$id names no single server id (${LIVE_SERVER//$'\n'/,})"; return; }
    [[ -n "$LIVE_SERVER" ]] || { LIVE_ST="unv READY run=$id names no server id"; return; }
    READY_RUN="$id"; READY_T="$(_epoch "$cr")"; break
  done <<< "$runs"
  [[ -n "$found" ]] || { LIVE_ST="unv no bastion replace with boot-verify in the apply-web-platform-infra dispatch runs of the last 90 days (the log retention)"; return; }
  local out
  out="$(bash "$ROOT/scripts/bastion-jump-log-read.sh" --since "$cr" 2> /dev/null)"
  grep -qE '^SOLEUR_JUMP_LOG_VERDICT outcome=(jump-use|no-jump-use|not-flowing) ' <<< "$out" || { LIVE_ST="unv the J-log boot read since $cr gave no verdict"; return; }
  LIVE_BOOT="$(grep -aE '^WARN [^ ]+ SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=[0-9a-f]{32} ts=[0-9]+ event=start ' <<< "$out" | tail -n 1 | sed -E 's/.* boot_id=([0-9a-f]{32}) .*/\1/')"
  [[ -n "$LIVE_BOOT" ]] || { LIVE_ST="unv no J-log start line since the READY run=$id ($cr)"; return; }
  BOOT_T="$(_epoch "$(grep -aE "^WARN [^ ]+ SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$LIVE_BOOT ts=[0-9]+ event=start " <<< "$out" | tail -n 1 | cut -d' ' -f2)")"
  [[ -n "$READY_T" && -n "$BOOT_T" ]] || { LIVE_ST="unv the READY run's or the live boot's time is unreadable"; return; }
  LIVE_ST="ok ready_run=$READY_RUN server=$LIVE_SERVER boot=${LIVE_BOOT:0:12}"
}
it_staleness_tuple() {
  _arm_load; [[ "${ARM_ST%% *}" == ok ]] || { _emit3 "$ARM_ST"; return; }
  _main_load; [[ "${MAIN_ST%% *}" == ok ]] || { _emit3 "$MAIN_ST"; return; }
  local l="$ARM_PASS" i="$MAIN_DIR/apps/web-platform/infra" age h w=""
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
  gd="$(grep -aoE "^[^${TAB}]*${TAB}[^${TAB}]*${TAB}${LOG_TS#^}git_data_pin=present fp=SHA256:[A-Za-z0-9+/]{43}\$" <<< "$lg" | sed -E 's/.*fp=//' | sort -u)"
  [[ "$gd" != *$'\n'* ]] || { unv "jump-dial-probe run=$pid log names more than one git-data fp"; return; }
  [[ -n "$gd" ]] || { unv "jump-dial-probe run=$pid log has no git_data_pin=present line"; return; }
  [[ "$gd" == "$(_af git_data_fp "$l")" ]] || { bad "git-data pin changed since run_id=$(_af run_id "$l"): probe run=$pid fp=$gd; re-dispatch"; return; }
  _live_load; [[ "${LIVE_ST%% *}" == ok ]] || { _emit3 "$LIVE_ST"; return; }
  [[ "$LIVE_SERVER" == "$(_af server_id "$l")" ]] || w+=" server_id(live $LIVE_SERVER)"
  [[ "$LIVE_BOOT" == "$(_af boot_id "$l")" ]] || w+=" boot_id(live ${LIVE_BOOT:0:12})"
  (( READY_T < $(_epoch "$(_af started_at "$l")") && BOOT_T < $(_epoch "$(_af started_at "$l")") )) || w+=" replace_or_boot_after_arm"
  [[ -z "$w" ]] || { bad "changed since run_id=$(_af run_id "$l"):$w; re-dispatch"; return; }
  ok "run_id=$(_af run_id "$l") PASS $((age / 3600)) h ago; lock, pins, git-data fp (probe run=$pid), server=$LIVE_SERVER, boot=${LIVE_BOOT:0:12} equal; ci_ssh_fp not read live: a rotation is refused at apply by C2 ci_key_rotation_gate"
}
it_dr2() {
  _arm_load; [[ "${ARM_ST%% *}" == ok ]] || { _emit3 "$ARM_ST"; return; }
  local l="$ARM_PASS" last first since out v ev t e outside="" w win
  _live_load; [[ "${LIVE_ST%% *}" == ok ]] || { _emit3 "$LIVE_ST"; return; }
  [[ "$LIVE_SERVER" == "$(_af server_id "$l")" && "$LIVE_BOOT" == "$(_af boot_id "$l")" ]] \
    || { bad "READY run=$READY_RUN server=$LIVE_SERVER boot=${LIVE_BOOT:0:12} is not the tuple's (server=$(_af server_id "$l") boot=$(_af boot_id "$l" | cut -c1-12))"; return; }
  (( READY_T < $(_epoch "$(_af started_at "$l")") && BOOT_T < $(_epoch "$(_af started_at "$l")") )) \
    || { bad "the READY run=$READY_RUN or the live boot started after the PASS arm run_id=$(_af run_id "$l") began: re-dispatch"; return; }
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
    [[ "$rest" == *" event=accept "* ]] || continue
    t="$(_epoch "$ev")"
    (( t >= pa && t <= pb )) && acc=$((acc + 1))
    [[ " $rest " == *" key_fp=$cfp "* ]] || wrong+=" $ev:$(sed -nE 's/.* key_fp=([^ ]*).*/\1/p' <<< "$rest")"
  done < <(grep -E '^EVENT ' <<< "$out")
  [[ -z "$wrong" ]] || { bad "accept(s) in the arm windows with a key other than ci_ssh_fp $cfp:$wrong"; return; }
  [[ "$v" == *" reason=none" ]] || { unv "the J-log arm read since $since is not covered ($v)"; return; }
  [[ "$v" == "outcome=jump-use reason=none" ]] || { bad "J-log since $since shows no jump use over the arm windows ($v)"; return; }
  (( acc > 0 )) || { unv "no accept line inside the newest PASS window run_id=$(_af run_id "$l"), so ci_ssh_fp is not proven"; return; }
  local hb; hb="$(_hb soleur-bastion-prd)"
  [[ "${hb%% *}" == ok ]] || { _emit3 "$hb"; return; }
  ok "READY run=$READY_RUN server=$LIVE_SERVER boot=${LIVE_BOOT:0:12} equal the tuple; $acc accept(s) in the PASS window carry ci_ssh_fp (provenance: C2); J-log since $since $v, $(grep -c '^EVENT ' <<< "$out") events inside $(grep -c . <<< "$win") arm window(s); ${hb#ok }"
}
it_connector_census() {
  _main_load; [[ "${MAIN_ST%% *}" == ok ]] || { _emit3 "$MAIN_ST"; return; }
  local lockf="$MAIN_DIR/apps/web-platform/infra/tunnel-connector-holders.lock"
  local vtf="$MAIN_DIR/apps/web-platform/infra/variables.tf"
  [[ -f "$lockf" ]] || { unv "tunnel-connector-holders.lock absent at main=${MAIN_SHA:0:10}"; return; }
  local lock_lines lock_n lock_re='^tunnel_connector_holders ([1-9][0-9]{0,3})$'
  lock_lines="$(grep -vE '^[[:space:]]*(#|$)' "$lockf")"
  [[ -n "$lock_lines" && "$lock_lines" != *$'\n'* && "$lock_lines" =~ $lock_re ]] \
    || { unv "tunnel-connector-holders.lock malformed at main=${MAIN_SHA:0:10}"; return; }
  lock_n="${BASH_REMATCH[1]}"
  [[ -f "$vtf" ]] || { unv "variables.tf absent at main=${MAIN_SHA:0:10}"; return; }
  local tf_parsed tf_n holders_csv
  tf_parsed="$(python3 -I - "$vtf" 2> /dev/null <<'PY'
import re, sys

try:
    src = open(sys.argv[1], encoding="utf-8").read()
except Exception:
    sys.exit(1)

heredoc_re = re.compile(r'<<(-?)([A-Za-z_][A-Za-z0-9_-]*)\r?\n')
out = []
i, n = 0, len(src)
in_str = False
while i < n:
    c = src[i]
    if in_str:
        out.append(c)
        if c == "\\" and i + 1 < n:
            out.append(src[i + 1])
            i += 2
            continue
        if c == '"':
            in_str = False
        i += 1
    elif c == '"':
        in_str = True
        out.append(c)
        i += 1
    elif c == "#" or (c == "/" and i + 1 < n and src[i + 1] == "/"):
        while i < n and src[i] != "\n":
            i += 1
    elif c == "/" and i + 1 < n and src[i + 1] == "*":
        end = src.find("*/", i + 2)
        if end == -1:
            sys.exit(2)
        nl = src[i:end + 2].count("\n")
        out.append(" " if nl == 0 else "\n" * nl)
        i = end + 2
    elif c == "<" and i + 1 < n and src[i + 1] == "<":
        hm = heredoc_re.match(src, i)
        if hm:
            indented = hm.group(1) == "-"
            tag = hm.group(2)
            j = hm.end()
            closed = False
            while j < n:
                nl_idx = src.find("\n", j)
                if nl_idx == -1:
                    line = src[j:]
                    next_j = n
                else:
                    line = src[j:nl_idx]
                    next_j = nl_idx + 1
                if line.endswith("\r"):
                    line = line[:-1]
                cand = line.lstrip(" \t") if indented else line
                j = next_j
                if cand == tag:
                    closed = True
                    break
            if not closed:
                sys.exit(2)
            out.append('""' + "\n" * src[i:j].count("\n"))
            i = j
        else:
            out.append(c)
            i += 1
    else:
        out.append(c)
        i += 1
if in_str:
    sys.exit(2)
clean = "".join(out)

var_re = re.compile(r'variable\s+"tunnel_connector_holders"\s*\{')
blocks = []
depth = 0
in_str = False
i, n = 0, len(clean)
while i < n:
    c = clean[i]
    if in_str:
        if c == "\\" and i + 1 < n:
            i += 2
            continue
        if c == '"':
            in_str = False
        i += 1
        continue
    if c == '"':
        in_str = True
        i += 1
        continue
    if depth == 0 and (i == 0 or not (clean[i - 1].isalnum() or clean[i - 1] in ("_", "-"))):
        m = var_re.match(clean, i)
        if m:
            open_idx = m.end() - 1
            j = m.end()
            bdepth = 1
            bin_str = False
            while j < n and bdepth > 0:
                ch = clean[j]
                if bin_str:
                    if ch == "\\" and j + 1 < n:
                        j += 2
                        continue
                    if ch == '"':
                        bin_str = False
                    j += 1
                    continue
                if ch == '"':
                    bin_str = True
                elif ch == "{":
                    bdepth += 1
                elif ch == "}":
                    bdepth -= 1
                j += 1
            if bdepth != 0:
                sys.exit(2)
            blocks.append(clean[open_idx + 1:j - 1])
            i = j
            continue
    if c == "{":
        depth += 1
    elif c == "}":
        depth -= 1
        if depth < 0:
            sys.exit(2)
    i += 1
if in_str or depth != 0:
    sys.exit(2)

if len(blocks) != 1:
    sys.exit(3)
body = blocks[0]

def_re = re.compile(r'default\s*=')
defaults = []
depth = 0
in_str = False
i, n = 0, len(body)
while i < n:
    c = body[i]
    if in_str:
        if c == "\\" and i + 1 < n:
            i += 2
            continue
        if c == '"':
            in_str = False
        i += 1
        continue
    if c == '"':
        in_str = True
        i += 1
        continue
    if depth == 0 and (i == 0 or not (body[i - 1].isalnum() or body[i - 1] in ("_", "-"))):
        m = def_re.match(body, i)
        if m:
            defaults.append(m.end())
            i = m.end()
            continue
    if c == "{":
        depth += 1
    elif c == "}":
        depth -= 1
        if depth < 0:
            sys.exit(3)
    i += 1
if in_str or depth != 0:
    sys.exit(3)

if len(defaults) != 1:
    sys.exit(3)
p = defaults[0]
while p < n and body[p].isspace():
    p += 1
if p >= n or body[p] != "[":
    sys.exit(4)
p += 1
items = []
while p < n:
    while p < n and body[p].isspace():
        p += 1
    if p >= n:
        sys.exit(4)
    if body[p] == "]":
        p += 1
        break
    if body[p] != '"':
        sys.exit(4)
    p += 1
    buf = []
    closed = False
    while p < n:
        ch = body[p]
        if ch == '"':
            closed = True
            p += 1
            break
        if ch == "\\" or ch == "\n":
            sys.exit(4)
        buf.append(ch)
        p += 1
    if not closed:
        sys.exit(4)
    items.append("".join(buf))
    while p < n and body[p].isspace():
        p += 1
    if p >= n:
        sys.exit(4)
    if body[p] == ",":
        p += 1
        continue
    if body[p] == "]":
        p += 1
        break
    sys.exit(4)
else:
    sys.exit(4)

while p < n and body[p] in " \t\r":
    p += 1
if p < n and body[p] != "\n":
    sys.exit(4)

if not items or len(set(items)) != len(items):
    sys.exit(5)
holder_re = re.compile(r'^(?:bastion|web-[0-9]+)$')
if not all(holder_re.match(x) for x in items):
    sys.exit(5)
print("%d %s" % (len(items), ",".join(items)))
PY
  )" || { unv "variables.tf tunnel_connector_holders unreadable at main=${MAIN_SHA:0:10}"; return; }
  read -r tf_n holders_csv <<< "$tf_parsed"
  [[ "$tf_n" =~ ^[1-9][0-9]{0,3}$ && -n "$holders_csv" ]] \
    || { unv "variables.tf tunnel_connector_holders unreadable at main=${MAIN_SHA:0:10}"; return; }
  if [[ "$lock_n" != "$tf_n" ]]; then
    bad "committed tunnel-connector-holders.lock (n=$lock_n) disagrees with variables.tf default ($holders_csv) at main=${MAIN_SHA:0:10}"
    return
  fi
  if (( lock_n > 1 )); then
    unv "committed tunnel_connector_holders=$holders_csv (n=$lock_n) at main=${MAIN_SHA:0:10}: post-C-b local preflight lacks Sentry bastion-identity read for F5 attribution"
    return
  fi
  if [[ "$holders_csv" != web-2 ]]; then
    bad "committed tunnel_connector_holders=$holders_csv at main=${MAIN_SHA:0:10}, want web-2"
    return
  fi
  local cf_ro="$ROOT/plugins/soleur/scripts/cloudflare-readonly.sh"
  [[ -x "$cf_ro" ]] || { unv "cloudflare-readonly.sh missing or not executable"; return; }
  local out rc=0
  out="$(env -u SHELLOPTS -u BASH_ENV -u BASHOPTS -u PS4 \
    -u BETTERSTACK_API_TOKEN_READONLY -u BETTERSTACK_QUERY_HOST \
    -u BETTERSTACK_QUERY_USERNAME -u BETTERSTACK_QUERY_PASSWORD \
    -u BS_TOKEN -u CF_API_TOKEN \
    -u CF_API_TOKEN_ZONE_SETTINGS -u CF_API_TOKEN_RULESETS \
    -u CF_API_TOKEN_PAGERULES_READ -u CF_API_TOKEN_AUDIT \
    -u CF_API_TOKEN_ANALYTICS_READ -u CF_ZONE_ID \
    "$cf_ro" tunnel-connections 2> /dev/null; r=$?; printf '.'; exit "$r")" || rc=$?
  out="${out%.}"
  if [[ "$rc" -ne 0 ]]; then
    local l1="${out%%$'\n'*}" reason=""
    local reason_re='^cloudflare-readonly: tunnel-connections unverified - ([a-z-]+)($| \()'
    if [[ "$rc" == 64 ]]; then
      reason="refused-source-or-id"
    elif [[ "$rc" == 78 ]]; then
      reason="xtrace"
    elif [[ "$l1" =~ $reason_re ]]; then
      reason="${BASH_REMATCH[1]}"
    else
      reason="unknown"
    fi
    unv "cloudflare-readonly tunnel-connections rc=$rc reason=$reason"
    return
  fi
  [[ "$out" == *$'\n' ]] || { unv "cloudflare-readonly tunnel-connections stdout not newline-terminated"; return; }
  local body="${out%$'\n'}" l1 l2
  [[ "$body" == *$'\n'* ]] || { unv "cloudflare-readonly tunnel-connections stdout is not 2 lines"; return; }
  l1="${body%%$'\n'*}"
  l2="${body#*$'\n'}"
  [[ "$l1" == "cloudflare-readonly: tunnel-connections ok" && -n "$l2" && "$l2" != *$'\n'* ]] \
    || { unv "cloudflare-readonly tunnel-connections stdout is not 2 valid lines"; return; }
  jq -es 'length == 1 and (.[0] | type == "object" and (keys | sort) == ["connector_count","connectors","subcommand"] and .subcommand == "tunnel-connections" and (.connector_count | type == "number" and . == floor and . >= 0 and (tostring | test("\\A(0|[1-9][0-9]*)\\z"))) and (.connectors | type) == "array" and (.connectors | length) == .connector_count and all(.connectors[]; type == "object" and (keys | sort) == ["client_id","colos","conn_count","opened_at"] and (.client_id | type == "string" and test("\\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\z")) and (.colos | type == "array" and length >= 1 and all(.[]; type == "string" and test("\\A([A-Za-z]{3}[0-9]{0,2}|invalid)\\z"))) and (.conn_count | type == "number" and . == floor and . >= 1 and (tostring | test("\\A[1-9][0-9]*\\z"))) and (.opened_at == null or (.opened_at | type == "string" and test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]{1,9})?Z\\z")))))' <<< "$l2" > /dev/null 2>&1 \
    || { unv "cloudflare-readonly tunnel-connections JSON failed schema validation"; return; }
  local n
  n="$(jq -r '.connector_count' <<< "$l2" 2> /dev/null)" || { unv "cloudflare-readonly tunnel-connections connector_count unreadable"; return; }
  [[ "$n" =~ ^(0|[1-9][0-9]*)$ ]] || { unv "cloudflare-readonly tunnel-connections connector_count malformed ($n)"; return; }
  if [[ "$n" == 0 ]]; then
    bad "live=0 expected=1 holder=web-2 main=${MAIN_SHA:0:10}: tunnel serves nothing"
  elif (( n > 1 )); then
    local cids
    cids="$(jq -r '[.connectors[].client_id] | join(",")' <<< "$l2" 2> /dev/null)" || { unv "cloudflare-readonly tunnel-connections client_ids unreadable"; return; }
    [[ -n "$cids" ]] || { unv "cloudflare-readonly tunnel-connections client_ids empty"; return; }
    bad "live=$n expected=1 holder=web-2 main=${MAIN_SHA:0:10} client_ids=$cids"
  elif [[ "$n" == 1 ]]; then
    local row cid colos conns opened
    row="$(jq -r '.connectors[0] | [.client_id, (.colos | join(",")), (.conn_count | tostring), (.opened_at // "none")] | @tsv' <<< "$l2" 2> /dev/null)" \
      || { unv "cloudflare-readonly tunnel-connections connector row unreadable"; return; }
    IFS=$'\t' read -r cid colos conns opened <<< "$row"
    [[ -n "$cid" && -n "$colos" && -n "$conns" && -n "$opened" ]] \
      || { unv "cloudflare-readonly tunnel-connections connector row incomplete"; return; }
    ok "live=1 expected=1 holder=web-2 (F5 elimination main=${MAIN_SHA:0:10}) client_id=$cid colos=$colos conns=$conns opened_at=$opened"
  else
    unv "unexpected connector_count=$n"
  fi
}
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
it_during_read() { _during_eval; local r ev; r="$(sed -nE 's/^SOLEUR_JUMP_PREFLIGHT v=1 act=[^ ]+ item=[^ ]+ result=([a-z]+) evidence=.*/\1/p' <<< "$DUR" | head -n 1)"; ev="$(sed -nE 's/^SOLEUR_JUMP_PREFLIGHT v=1 act=[^ ]+ item=[^ ]+ result=[a-z]+ evidence=//p' <<< "$DUR" | head -n 1)"; emit "${r:-unverified}" "${ev:-no result}"; }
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
    v="$(grep -aoE "${LOG_TS}SOLEUR_JUMP_DIAL v=1 holder=[a-z0-9-]+ verdict=[A-Z]+ targets=[0-9]+ ok=[0-9]+\$" "$TMPD/log.$id" | sed -E 's/^[^ ]+ //' | sort -u)"
    [[ "$v" != *$'\n'* ]] || { UFD="bad probe run=$id prints more than one verdict line"; return; }
    if [[ -z "$v" ]]; then
      [[ "$con" == success ]] && continue
      UFD="bad probe run=$id conclusion=$con with no verdict line (a failed dial since the flip)"; return
    fi
    if [[ "$v" == "SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS targets=4 ok=4" && "$con" == success ]]; then
      UFD_T="$(_line_t "$(grep -aoE "${LOG_TS}SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS targets=4 ok=4\$" "$TMPD/log.$id" | tail -n 1)")"
      [[ -n "$UFD_T" ]] || { UFD="unv probe run=$id verdict line time unreadable"; return; }
      _during_eval
      if [[ -z "$DUR_T" ]]; then UFD="unv probe run=$id PASS, but the during PASS time is unread (stop trigger 4 needs it)"
      elif (( UFD_T > DUR_T + 3600 )); then UFD="bad probe run=$id PASS at $(_iso "$UFD_T"), later than the during PASS + 1 h ($(_iso $((DUR_T + 3600)))): stop trigger 4"
      else UFD="ok probe run=$id $v"; fi
    else UFD="bad probe run=$id conclusion=$con $v"; fi
    return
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
  [[ -n "$v" ]] || { unv "the replication signal printed no verdict"; return; }
  # per host in scope (plan U5): the overall verdict reads MARKERS_PRESENT when one host has markers and the other none
  local h hv hs="" nm=0 zero="" other=""
  if [[ "$v" == ZERO_MARKERS_WITH_SESSIONS ]] || grep -qE '^host=(web-1|web-2) host_verdict=ZERO_MARKERS_WITH_SESSIONS( |$)' <<< "$out"; then
    bad "zero markers with sessions since=$since (overall $v; $(grep -oE '^host=[a-z0-9-]+ host_verdict=[A-Z_]+' <<< "$out" | tr '\n' ' '))"; return
  fi
  for h in web-1 web-2; do
    hv="$(grep -oE "^host=$h host_verdict=[A-Z_]+( |\$)" <<< "$out")"
    [[ "$(grep -c . <<< "$hv")" == 1 ]] || { unv "the replication signal printed $(grep -c . <<< "$hv") host=$h line(s), want 1 (since=$since)"; return; }
    hv="${hv#*host_verdict=}"; hv="${hv% }"; hs+=" $h=$hv"
    case "$hv" in MARKERS_PRESENT) nm=$((nm + 1)) ;; ZERO_MARKERS_WITH_SESSIONS) zero+=" $h" ;; *) other+=" $h=$hv" ;; esac
  done
  if [[ -n "$zero" ]]; then bad "zero markers with sessions on$zero since=$since (overall $v)"
  elif [[ "$nm" == 2 ]]; then ok "both hosts MARKERS_PRESENT since=$since (overall $v)"
  else unv "since=$since$hs: each host must read MARKERS_PRESENT (an N/A host needs its proving read printed)"; fi
}
# Keep only rows the web-platform app container wrote (journald-stamped CONTAINER_NAME and _SYSTEMD_UNIT, which a
# `logger` sender or a foreign row quoting the phrase cannot set): every phrase below and agent_sessions_live= are
# emitted by apps/web-platform/server. The canary container is kept so a hit during a deploy is never dropped.
# SYSLOG_IDENTIFIER is docker's short container id here, so it cannot anchor the read. Non-zero when undecodable.
_bs_web_rows() {
  jq -c 'select(.raw != null) | (.raw | fromjson? // null) as $r | select(($r | type) == "object"
    and ($r.CONTAINER_NAME | IN("soleur-web-platform", "soleur-web-platform-canary")) and $r._SYSTEMD_UNIT == "docker.service")' 2> /dev/null
}
UFC_PHRASES=('git-data replication push failed' 'git-data replication shed' 'git-data replication push pin fault' 'git-data replication refused' 'ensure-workspace-repo silent fallback')
it_uf_c() { # <phase>
  [[ "$1" == after ]] && { _after_gate || return; }
  local since rows now_s ages p n hits=""
  since="$(_uf_since "$1" 24h)"
  [[ -n "$since" ]] || { unv "no J-b2 merge time (--jb2-pr)"; return; }
  _bsq_env || { unv "$NO_BSQ"; return; }
  rows="$(bash "$ROOT/scripts/betterstack-query.sh" --since "$since" --grep 'agent_sessions_live=' --limit 400 2> /dev/null)" || { unv "the control read failed"; return; }
  rows="$(_bs_web_rows <<< "$rows")" || { unv "the control read did not decode"; return; }
  # Sample query-time UTC epoch (not startup $NOW) so a multi-minute base_check does not make live rows look future-dated (#14069, CTO ruling 2026-12-13).
  now_s="$(_now_s)"
  ages="$(jq -rs --argjson now "$now_s" 'map({h: ((.raw | fromjson? | .host_name) // "" | if IN("soleur-web-platform", "soleur-inngest-prd") then "web-1"
        elif . == "soleur-web-2" then "web-2" else "" end), t: (.dt | sub("\\.[0-9]+$"; "") | strptime("%Y-%m-%d %H:%M:%S") | mktime)})
      | map(select(.h != "")) | group_by(.h) | map("\(.[0].h)=\($now - (map(.t) | max))") | join(" ")' <<< "$rows" 2> /dev/null)" || { unv "the control read did not decode"; return; }
  [[ -n "$ages" ]] || { unv "the control read is empty (a failed read prints nothing too)"; return; }
  [[ " $ages" == *" web-1="* && " $ages" == *" web-2="* ]] || { unv "the control read is missing a host (want web-1 and web-2; got $ages)"; return; }
  for p in $ages; do [[ "${p#*=}" =~ ^-?[0-9]+$ && "${p#*=}" -lt 120 ]] || { unv "the control read is stale: newest row age_s $ages"; return; }
    [[ "${p#*=}" -ge -60 ]] || { unv "a control row is $(( -${p#*=} )) s in the future: this clock is behind, so freshness is unproven (age_s $ages)"; return; }; done
  for p in "${UFC_PHRASES[@]}"; do
    rows="$(bash "$ROOT/scripts/betterstack-query.sh" --since "$since" --grep "$p" --limit 400 2> /dev/null)" || { unv "the read for '$p' failed"; return; }
    rows="$(_bs_web_rows <<< "$rows")" || { unv "the read for '$p' did not decode"; return; }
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
    v="$(grep -aoE "${LOG_TS}SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=[A-Z]+ reason=[a-z0-9_]+ hops=[0-9]+ targets=[0-9]+ ok=[0-9]+\$" "$TMPD/log.$id" | sed -E 's/^[^ ]+ //' | sort -u)"
    [[ "$v" != *$'\n'* ]] || { bad "probe run=$id prints more than one rehearsal verdict"; return; }
    if [[ -z "$v" ]]; then
      [[ "$con" == success ]] && continue   # a holder-arm run
      unv "probe run=$id conclusion=$con with no rehearsal verdict line (newest run unread: re-dispatch)"; return
    fi
    if [[ "$v" == *" verdict=PASS reason=ok "* && "$con" == success ]]; then ok "probe run=$id created=$cr $v"; else bad "probe run=$id created=$cr conclusion=$con $v"; fi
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
it_zero_drift() { # Plan P2 fail-closed against apps/web-platform/infra per-merge push-apply reachability closure (#14069, CTO ruling 2026-12-13)
  local r id _st con _sha cr up job_info jcon plan_con step_con email_con issues_json n inum icr ibody iauth comments_json plan_json plan_ts plan_body cr_ep ts_ep wf tf_dir out ov_rc
  r="$(_api1 "repos/$REPO/actions/workflows/scheduled-terraform-drift.yml/runs?branch=main&status=completed&per_page=20" \
    "$RUNS_Q | map(select(.conclusion != \"cancelled\" and .conclusion != \"skipped\")) | .[0] // empty | [.id, .status, (.conclusion // \"none\"), .head_sha, (.created_at // \"\"), (.updated_at // \"\")] | @tsv")" \
    || { unv "drift runs unreadable"; return; }
  [[ -n "$r" ]] || { unv "no concluded drift run on main"; return; }
  IFS=$'\t' read -r id _st con _sha cr up <<< "$r"
  [[ "$con" == success ]] || { bad "drift run=$id conclusion=$con"; return; }
  _jobs "$id" || { unv "drift run=$id jobs unreadable"; return; }
  job_info="$(jq -r '
    [ .[] | select(.name == "drift-check (apps/web-platform/infra)") ] as $js
    | if ($js | length) != 1 then "ERR_JOB_\($js | length)"
      else
        ($js[0].steps // []) as $st
        | ([ $st[] | select(.name == "Terraform plan (drift detection)") ]) as $ps
        | ([ $st[] | select(.name == "Create or update drift issue") ]) as $ss
        | ([ $st[] | select(.name == "Prepare email content") ]) as $es
        | if ($ps | length) != 1 then "ERR_PLAN_\($ps | length)"
          elif ($ss | length) != 1 then "ERR_STEP_\($ss | length)"
          elif ($es | length) != 1 then "ERR_EMAIL_\($es | length)"
          else "\($js[0].conclusion // "none")\t\($ps[0].conclusion // "none")\t\($ss[0].conclusion // "none")\t\($es[0].conclusion // "none")" end
      end' "$TMPD/jobs.$id.json" 2> /dev/null)" || { unv "drift run=$id jobs shape unreadable"; return; }
  case "$job_info" in
    ERR_JOB_*) unv "drift run=$id drift-check (apps/web-platform/infra) job count=${job_info#ERR_JOB_} (want 1)"; return ;;
    ERR_PLAN_*) unv "drift run=$id Terraform plan (drift detection) step count=${job_info#ERR_PLAN_} (want 1)"; return ;;
    ERR_STEP_*) unv "drift run=$id Create or update drift issue step count=${job_info#ERR_STEP_} (want 1)"; return ;;
    ERR_EMAIL_*) unv "drift run=$id Prepare email content step count=${job_info#ERR_EMAIL_} (want 1)"; return ;;
  esac
  IFS=$'\t' read -r jcon plan_con step_con email_con <<< "$job_info"
  [[ "$jcon" == success ]] || { bad "drift run=$id drift-check (apps/web-platform/infra) conclusion=$jcon"; return; }
  [[ "$plan_con" == success ]] || { unv "drift run=$id Terraform plan (drift detection) step conclusion=$plan_con"; return; }
  case "$step_con" in
    skipped|success) : ;;
    *) unv "drift run=$id Create or update drift issue step conclusion=$step_con"; return ;;
  esac
  issues_json="$(_api "repos/$REPO/issues?labels=infra-drift&state=open&per_page=100" \
    'if all(.[]; type == "array") then [.[][] | select((has("pull_request") | not) and .title == "infra: drift detected in web-platform")] else error("shape") end')" \
    || { unv "infra-drift issues unreadable"; return; }
  n="$(jq -r 'length' <<< "$issues_json" 2> /dev/null)" || { unv "infra-drift issues count unreadable"; return; }
  if [[ "$step_con" == skipped ]]; then
    # scheduled-terraform-drift.yml exits 0 from plan step even on terraform plan exit_code=1; Prepare email content runs iff exit_code != 0.
    [[ "$email_con" == skipped ]] || { unv "drift run=$id Create or update drift issue=skipped but Prepare email content=$email_con (plan did not exit 0)"; return; }
    if [[ "$n" == 0 ]]; then
      ok "drift run=$id conclusion=success at $up; web-platform plan clean (step=skipped); open web-platform drift issues=0"
    else
      bad "drift run=$id web-platform plan clean (step=skipped) but open web-platform drift issues=$n"
    fi
    return
  fi
  if [[ "$n" == 0 ]]; then
    unv "drift run=$id Create or update drift issue=success but 0 open web-platform drift issues found"
    return
  elif [[ "$n" != 1 ]]; then
    bad "drift run=$id expected 1 open web-platform drift issue, found $n"
    return
  fi
  inum="$(jq -r '.[0].number // empty' <<< "$issues_json" 2> /dev/null)"
  icr="$(jq -r '.[0].created_at // empty' <<< "$issues_json" 2> /dev/null)"
  ibody="$(jq -r '.[0].body // ""' <<< "$issues_json" 2> /dev/null)"
  iauth="$(jq -r 'if ((.[0].user.login // "") == "github-actions[bot]" and (.[0].user.type // "") == "Bot") then "bot" else "other" end' <<< "$issues_json" 2> /dev/null)"
  [[ "$inum" =~ ^[0-9]+$ ]] || { unv "drift issue number unreadable"; return; }
  comments_json="$(_api "repos/$REPO/issues/$inum/comments?per_page=100" \
    'if all(.[]; type == "array") then [.[][]] else error("shape") end')" \
    || { unv "drift issue #$inum comments unreadable"; return; }
  # Public repo: trust only github-actions[bot] (type Bot) drift comments and (when no bot drift comment exists) a bot-authored issue body.
  plan_json="$(jq -c --arg icr "$icr" --arg ibody "$ibody" --arg iauth "$iauth" '
    ([ .[] | select((.user.login // "") == "github-actions[bot]" and (.user.type // "") == "Bot"
        and ((.body // "") | startswith("Drift still present as of ")))
        | {ts: (.created_at // ""), body: (.body // "")} ]
      + (if $iauth == "bot" then [{ts: $icr, body: $ibody}] else [] end))
    | sort_by(.ts) | last // {ts: "", body: ""}' <<< "$comments_json" 2> /dev/null)" || { unv "drift issue #$inum comment selection failed"; return; }
  plan_ts="$(jq -r '.ts' <<< "$plan_json" 2> /dev/null)"
  plan_body="$(jq -r '.body' <<< "$plan_json" 2> /dev/null)"
  cr_ep="$(_epoch "$cr")" || { unv "drift run=$id created_at unreadable ($cr)"; return; }
  ts_ep="$(_epoch "$plan_ts")" || { unv "drift issue #$inum has no bot-authored drift report with valid timestamp (run=$id created=$cr)"; return; }
  [[ "$ts_ep" -ge "$cr_ep" ]] || { unv "drift issue #$inum newest bot drift report $plan_ts predates drift run=$id $cr (comment post may have failed)"; return; }
  _main_load; [[ "${MAIN_ST%% *}" == ok ]] || { _emit3 "$MAIN_ST"; return; }
  wf="$MAIN_DIR/.github/workflows/apply-web-platform-infra.yml"
  tf_dir="$MAIN_DIR/apps/web-platform/infra"
  [[ -f "$wf" && -d "$tf_dir" ]] || { unv "apply-web-platform-infra.yml or apps/web-platform/infra absent at main=${MAIN_SHA:0:10}"; return; }
  ov_rc=0
  out="$(python3 -I - "$wf" "$tf_dir" 3<<< "$plan_body" 2> /dev/null <<'PY'
import glob, os, re, sys

try:
    import yaml
except Exception:
    print("UNV pyyaml unavailable")
    sys.exit(3)

wf_path, tf_dir = sys.argv[1], sys.argv[2]
try:
    with os.fdopen(3, encoding="utf-8") as f3:
        plan_txt = f3.read().replace("\r\n", "\n")
except Exception:
    print("UNV drift plan unreadable")
    sys.exit(3)
if not plan_txt:
    print("UNV drift plan unreadable")
    sys.exit(3)
if "<summary>Plan output (truncated)" in plan_txt:
    print("UNV drift plan marked truncated in summary")
    sys.exit(3)

m_det = re.search(r'<summary>Plan output</summary>\s*```[^\n]*\n(.*?)```', plan_txt, re.S)
if m_det:
    block = m_det.group(1)
else:
    m_f = re.search(r'```[^\n]*\n(.*?)```', plan_txt, re.S)
    if not m_f:
        print("UNV drift plan missing fenced Plan output block")
        sys.exit(3)
    block = m_f.group(1)

plan_lines = list(re.finditer(
    r'(?m)^Plan: (?:(\d+) to import, )?(\d+) to add, (\d+) to change, (\d+) to destroy(?:, (\d+) to forget)?\.\s*$',
    block
))
if len(plan_lines) != 1:
    print(f"UNV drift plan missing exact Plan: summary line (found {len(plan_lines)}, possible truncation)")
    sys.exit(3)
pm = plan_lines[0]
want_add, want_chg, want_des = int(pm.group(2)), int(pm.group(3)), int(pm.group(4))
want_fgt = int(pm.group(5)) if pm.group(5) is not None else 0

act_m = re.search(r'(?m)^Terraform will perform the following actions:\s*$', block)
if not act_m or act_m.end() > pm.start():
    print("UNV drift plan missing Terraform actions header")
    sys.exit(3)
actions_sec = block[act_m.end():pm.start()]

ADDR = r'[A-Za-z0-9_.-]+(?:\[[^\]]+\])?(?:\.[A-Za-z0-9_.-]+(?:\[[^\]]+\])?)*'
HDR_RES = [
    (re.compile(rf'^  # ({ADDR}) will be created\s*$'), (1, 0, 0, 0)),
    (re.compile(rf'^  # ({ADDR}) will be updated in-place\s*$'), (0, 1, 0, 0)),
    (re.compile(rf'^  # ({ADDR}) will be destroyed\s*$'), (0, 0, 1, 0)),
    (re.compile(rf'^  # ({ADDR}) (?:is tainted, so (?:it )?)?must be replaced\s*$'), (1, 0, 1, 0)),
    (re.compile(rf'^  # ({ADDR}) \(deposed object [A-Za-z0-9_-]+\) will be destroyed\s*$'), (0, 0, 1, 0)),
    (re.compile(rf'^  # ({ADDR}) will no longer be managed by Terraform, but will not be destroyed\s*$'), (0, 0, 0, 1)),
    (re.compile(rf'^  # ({ADDR}) has moved to ({ADDR})\s*$'), (0, 0, 0, 0)),
    (re.compile(rf'^  # ({ADDR}) will be read during apply\s*$'), (0, 0, 0, 0)),
]
drifting = set()
got_add = got_chg = got_des = got_fgt = 0
for line in actions_sec.splitlines():
    if not line.startswith("  # "):
        continue
    if line.startswith("  # ("):
        continue
    matched = False
    for rx, (da, dc, dd, df) in HDR_RES:
        hm = rx.match(line)
        if hm:
            matched = True
            if (da, dc, dd, df) != (0, 0, 0, 0) or "has moved to" in line:
                drifting.add(re.sub(r'\[[^\]]*\]', '', hm.group(1)))
                if hm.lastindex and hm.lastindex >= 2:
                    drifting.add(re.sub(r'\[[^\]]*\]', '', hm.group(2)))
            got_add += da; got_chg += dc; got_des += dd; got_fgt += df
            break
    if not matched:
        print(f"UNV unrecognized plan action header: {line[:80]}")
        sys.exit(3)

if (got_add, got_chg, got_des, got_fgt) != (want_add, want_chg, want_des, want_fgt):
    print(f"UNV plan header count mismatch got={got_add}/{got_chg}/{got_des}/{got_fgt} want={want_add}/{want_chg}/{want_des}/{want_fgt}")
    sys.exit(3)
drifting = sorted(drifting)
if not drifting:
    print("UNV drift plan parsed 0 planned resource addresses")
    sys.exit(3)

try:
    wf_doc = yaml.safe_load(open(wf_path, encoding="utf-8"))
except Exception:
    print("UNV apply-web-platform-infra.yml YAML unreadable")
    sys.exit(3)

apply_job = (wf_doc or {}).get("jobs", {}).get("apply")
if not isinstance(apply_job, dict):
    print("UNV apply job absent in apply-web-platform-infra.yml")
    sys.exit(3)

targets = set()
for step in apply_job.get("steps") or []:
    if not isinstance(step, dict):
        continue
    run = step.get("run")
    if not run:
        continue
    stripped = [l for l in str(run).splitlines() if not l.lstrip().startswith("#")]
    joined = "\n".join(stripped).replace("\\\n", " ")
    for line in joined.splitlines():
        ls = line.strip()
        if re.match(r'^(?:echo|printf)\b', ls):
            continue
        for seg in re.split(r'(?:&&|\|\||;|\|)', ls):
            ss = seg.strip()
            if re.match(r'^(?:echo|printf)\b', ss):
                continue
            cm = re.search(r'(?:^|\s(?:--\s*)?)terraform\s+(plan|apply)\b(.*)$', ss)
            if not cm:
                continue
            verb, rest = cm.group(1), cm.group(2)
            found = [
                re.sub(r'\[[^\]]*\]', '', m.group(1) or m.group(2) or m.group(3))
                for m in re.finditer(r'-target=(?:"([^"]+)"|\'([^\']+)\'|([^\s\\]+))', rest)
            ]
            if found:
                targets.update(found)
            elif verb == "plan" or not re.search(r'(?:^|\s)[A-Za-z0-9_./-]*tfplan(?:\s|$)', rest):
                print(f"UNV untargeted terraform {verb} command in apply job")
                sys.exit(3)

if not targets:
    print("UNV apply job yielded 0 -target= entries")
    sys.exit(3)

tf_files = sorted(glob.glob(os.path.join(tf_dir, "*.tf")))
if not tf_files:
    print("UNV no .tf files under apps/web-platform/infra")
    sys.exit(3)

heredoc_re = re.compile(r'<<(-?)([A-Za-z_][A-Za-z0-9_-]*)\r?\n')

def extract_heredoc_interps(text):
    res, i, n = [], 0, len(text)
    while i < n:
        if text[i] == "$" and i + 1 < n and text[i + 1] == "$":
            res.append("  "); i += 2; continue
        if text[i] == "$" and i + 1 < n and text[i + 1] == "{":
            j, depth, in_s = i + 2, 1, False
            while j < n and depth > 0:
                ch = text[j]
                if in_s:
                    if ch == "\\" and j + 1 < n:
                        j += 2; continue
                    if ch == '"':
                        in_s = False
                    j += 1
                else:
                    if ch == '"':
                        in_s = True; j += 1
                    elif ch == "{":
                        depth += 1; j += 1
                    elif ch == "}":
                        depth -= 1; j += 1
                    else:
                        j += 1
            if depth != 0:
                raise ValueError("unclosed heredoc interpolation")
            inner = text[i + 2:j - 1]
            res.append(" " + re.sub(r'[\{\}\(\)\[\]"]', ' ', inner) + " ")
            i = j; continue
        res.append("\n" if text[i] == "\n" else " ")
        i += 1
    return "".join(res)

def lex_hcl(src):
    out, stack, i, n = [], [], 0, len(src)
    while i < n:
        c = src[i]
        mode = stack[-1] if stack else None
        if mode == "str":
            if c == "\\" and i + 1 < n:
                out.append("  "); i += 2; continue
            if c == "$" and i + 1 < n and src[i + 1] == "$":
                out.append("  "); i += 2; continue
            if c == "$" and i + 1 < n and src[i + 1] == "{":
                stack.append(["interp", 0]); out.append("  "); i += 2; continue
            if c == '"':
                stack.pop(); out.append('"' if not stack else " "); i += 1; continue
            if c in "{}()[]":
                out.append(" "); i += 1; continue
            out.append(c); i += 1; continue
        if c == '"':
            stack.append("str"); out.append('"' if len(stack) == 1 else " "); i += 1; continue
        if c == "#" or (c == "/" and i + 1 < n and src[i + 1] == "/"):
            while i < n and src[i] != "\n":
                i += 1
            continue
        if c == "/" and i + 1 < n and src[i + 1] == "*":
            end = src.find("*/", i + 2)
            if end == -1:
                raise ValueError("unclosed block comment")
            nl = src[i:end + 2].count("\n")
            out.append(" " if nl == 0 else "\n" * nl)
            i = end + 2; continue
        if isinstance(mode, list):
            if c == "{":
                mode[1] += 1; out.append(" "); i += 1; continue
            if c == "}":
                if mode[1] == 0:
                    stack.pop(); out.append(" "); i += 1; continue
                mode[1] -= 1; out.append(" "); i += 1; continue
            if c in "()[]":
                out.append(" "); i += 1; continue
            out.append(c); i += 1; continue
        if c == "<" and i + 1 < n and src[i + 1] == "<":
            hm = heredoc_re.match(src, i)
            if hm:
                indented, tag, j, body_lines, closed = hm.group(1) == "-", hm.group(2), hm.end(), [], False
                while j < n:
                    nl_idx = src.find("\n", j)
                    line = src[j:] if nl_idx == -1 else src[j:nl_idx]
                    next_j = n if nl_idx == -1 else nl_idx + 1
                    line_s = line[:-1] if line.endswith("\r") else line
                    j = next_j
                    if (line_s.lstrip(" \t") if indented else line_s) == tag:
                        closed = True; break
                    body_lines.append(line_s)
                if not closed:
                    raise ValueError("unclosed heredoc")
                out.append('"' + extract_heredoc_interps("\n".join(body_lines)) + '"\n')
                i = j; continue
        out.append(c); i += 1
    if stack:
        raise ValueError("unclosed string or interpolation")
    return "".join(out)

def find_block_end(s, open_idx):
    depth, in_str, i, n = 0, False, open_idx, len(s)
    while i < n:
        c = s[i]
        if in_str:
            if c == '"':
                in_str = False
            i += 1
        elif c == '"':
            in_str = True; i += 1
        elif c == "{":
            depth += 1; i += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return i
            i += 1
        else:
            i += 1
    raise ValueError("unclosed brace")

def parse_locals_block(lb):
    defs, i, n, depth, in_str, cur_name, cur_start = {}, 0, len(lb), 0, False, None, 0
    while i < n:
        c = lb[i]
        if in_str:
            if c == '"':
                in_str = False
            i += 1; continue
        if c == '"':
            in_str = True; i += 1; continue
        if depth == 0 and (i == 0 or lb[i - 1] == "\n"):
            am = re.match(r'[ \t]*([A-Za-z_][A-Za-z0-9_-]*)[ \t]*=(?!=)', lb[i:])
            if am:
                if cur_name is not None:
                    defs[cur_name] = lb[cur_start:i]
                cur_name, cur_start = am.group(1), i + am.end()
                i += am.end(); continue
        if c in "{[(":
            depth += 1
        elif c in "}])":
            depth -= 1
            if depth < 0:
                raise ValueError("negative depth in locals")
        i += 1
    if depth != 0 or in_str:
        raise ValueError("unbalanced locals block")
    if cur_name is not None:
        defs[cur_name] = lb[cur_start:n]
    return defs

blocks, local_defs, moved_edges = {}, {}, {}
try:
    for p in tf_files:
        clean = lex_hcl(open(p, encoding="utf-8").read())
        for m in re.finditer(r'(?m)^(resource|data)\s+"([^"]+)"\s+"([^"]+)"\s*\{', clean):
            end = find_block_end(clean, m.end() - 1)
            addr = f"{m.group(2)}.{m.group(3)}" if m.group(1) == "resource" else f"data.{m.group(2)}.{m.group(3)}"
            blocks[addr] = clean[m.end():end]
        for m in re.finditer(r'(?m)^module\s+"([^"]+)"\s*\{', clean):
            end = find_block_end(clean, m.end() - 1)
            blocks[f"module.{m.group(1)}"] = clean[m.end():end]
        for m in re.finditer(r'(?m)^locals\s*\{', clean):
            end = find_block_end(clean, m.end() - 1)
            local_defs.update(parse_locals_block(clean[m.end():end]))
        for m in re.finditer(r'(?m)^moved\s*\{', clean):
            end = find_block_end(clean, m.end() - 1)
            mb = clean[m.end():end]
            fm = re.search(rf'(?m)^\s*from\s*=\s*({ADDR})', mb)
            tm = re.search(rf'(?m)^\s*to\s*=\s*({ADDR})', mb)
            if fm and tm:
                fa = re.sub(r'\[[^\]]*\]', '', fm.group(1))
                ta = re.sub(r'\[[^\]]*\]', '', tm.group(1))
                moved_edges.setdefault(fa, set()).add(ta)
                moved_edges.setdefault(ta, set()).add(fa)
except Exception as e:
    print(f"UNV tf parse failed ({e})")
    sys.exit(3)

known_res = set(blocks.keys())
ref_re = re.compile(r'\b(data\.[A-Za-z0-9_]+\.[A-Za-z0-9_-]+|module\.[A-Za-z0-9_-]+|local\.[A-Za-z_][A-Za-z0-9_-]*|[A-Za-z][A-Za-z0-9_]*\.[A-Za-z0-9_-]+)\b')
closure, seen_locals, queue = set(targets), set(), [("res", t) for t in targets]
while queue:
    kind, cur = queue.pop(0)
    if kind == "res":
        if cur.startswith("module."):
            print(f"UNV reachable module {cur} child resources unwalked")
            sys.exit(3)
        for nxt in moved_edges.get(cur, ()):
            if nxt not in closure:
                closure.add(nxt)
                queue.append(("res", nxt))
        body = blocks.get(cur, "")
    else:
        body = local_defs[cur]
    for m in ref_re.finditer(body):
        tok = m.group(1)
        if tok.startswith("local."):
            lk = tok[6:]
            if lk not in local_defs:
                print(f"UNV missing local.{lk} referenced by {kind}:{cur}")
                sys.exit(3)
            if lk not in seen_locals:
                seen_locals.add(lk)
                queue.append(("loc", lk))
        elif tok in known_res and tok not in closure:
            closure.add(tok)
            queue.append(("res", tok))

overlap = sorted(d for d in drifting if d in closure)
if overlap:
    print(f"BAD {len(overlap)} {','.join(overlap)}")
    sys.exit(1)
print(f"OK {len(drifting)} {len(closure)}")
PY
)" || ov_rc=$?
  case "$out" in
    "OK "*)
      if [[ "$ov_rc" != 0 ]]; then
        unv "drift run=$id issue=$inum per-merge closure helper exited non-zero ($ov_rc)"
        return
      fi
      local dn cn; read -r _ dn cn <<< "$out"
      ok "drift run=$id conclusion=success at $up; issue=$inum excluded_drift=$dn per_merge_closure=$cn overlap=0 main=${MAIN_SHA:0:10}" ;;
    "BAD "*)
      local on ocsv; read -r _ on ocsv <<< "$out"
      bad "drift run=$id issue=$inum per-merge overlap ($on): $ocsv" ;;
    "UNV "*)
      unv "drift run=$id issue=$inum ${out#UNV }" ;;
    *)
      unv "drift run=$id issue=$inum per-merge closure check failed (rc=$ov_rc)" ;;
  esac
}
it_c2_refusal_cited() {
  _main_load; [[ "${MAIN_ST%% *}" == ok ]] || { _emit3 "$MAIN_ST"; return; }
  local lib="$MAIN_DIR/tests/scripts/lib/jump-holder-gate.sh" wf="$MAIN_DIR/.github/workflows/apply-web-platform-infra.yml"
  [[ -f "$lib" && -f "$wf" ]] || { unv "jump-holder-gate.sh or apply-web-platform-infra.yml absent"; return; }
  grep -qE '^ci_key_rotation_gate\(\)' "$lib" || { bad "ci_key_rotation_gate is not defined in tests/scripts/lib/jump-holder-gate.sh"; return; }
  local n; n="$(grep -cE '^[[:space:]]*ci_key_rotation_gate [A-Za-z0-9_.-]+ \|\| exit 1[[:space:]]*$' "$wf")"
  if [[ "$n" -gt 0 ]]; then ok "C2 ci_key_rotation_gate defined and called in apply-web-platform-infra.yml ($n call sites) main=${MAIN_SHA:0:10}"
  else bad "ci_key_rotation_gate is not called by apply-web-platform-infra.yml"; fi
}
it_r12_tunnel_write() {
  local a c
  a="$(_latest_concluded apply-web-platform-infra.yml 'branch=main&event=push&status=completed')" || { unv "push-apply runs unreadable"; return; }
  [[ -n "$a" ]] || { unv "no concluded (non-cancelled) push-apply run on main"; return; }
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
  _main_load; [[ "${MAIN_ST%% *}" == ok ]] || { _emit3 "$MAIN_ST"; return; }
  [[ -f "$MAIN_DIR/.github/workflows/jump-drain-keeper.yml" ]] || { unv "the keeper workflow jump-drain-keeper.yml is not on main (${MAIN_SHA:0:10}) yet (J-b2)"; return; }
  local r; r="$(_latest_concluded jump-drain-keeper.yml 'branch=main&status=completed')" || { unv "keeper runs unreadable"; return; }
  [[ -n "$r" ]] || { unv "no concluded keeper run on main"; return; }
  read -r id _ con _ up <<< "$r"
  if [[ "$con" == success ]]; then ok "keeper run=$id success at $up"; else bad "keeper run=$id conclusion=$con"; fi
}
it_r11_lock_row() { # bastion.test.sh runs in infra-validation's deploy-script-tests legs (ruled by CTO agent, 2026-12-10, D8)
  local runs id sha jobs jid jc lg m n res jcon
  runs="$(_api1 "repos/$REPO/actions/workflows/infra-validation.yml/runs?branch=main&event=push&status=completed&per_page=20" "$RUNS_Q | .[] | [.id, .head_sha] | @tsv")" \
    || { unv "infra-validation main push runs unreadable"; return; }
  while IFS=$'\t' read -r id sha; do
    [[ "$id" =~ ^[0-9]+$ && "$sha" =~ ^[0-9a-f]{7,40}$ ]] || continue
    _jobs "$id" || { unv "infra-validation run=$id jobs unreadable"; return; }
    jobs="$(jq -r '.[] | select(.name | startswith("deploy-script-tests (")) | select(.conclusion != "skipped") | [.id, (.conclusion // "none")] | @tsv' "$TMPD/jobs.$id.json")"
    [[ -n "$jobs" ]] || continue   # a pr_duplicate run skips the legs
    _have "$sha" || { unv "infra-validation run=$id sha ${sha:0:10} is not in the local clone (git fetch origin main)"; return; }
    grep -q 'jump_holder_committed' <<< "$(git -C "$ROOT" show "$sha:apps/web-platform/infra/bastion.test.sh" 2> /dev/null)" \
      || { unv "the R11 JUMP freeze row (bastion.test.sh reading jump_holder_committed) is not on main at ${sha:0:10} yet (J-b2)"; return; }
    n=0; res=""; jcon=""
    while IFS=$'\t' read -r jid jc; do
      [[ "$jid" =~ ^[0-9]+$ ]] || { unv "infra-validation run=$id: a deploy-script-tests job id is malformed"; return; }
      lg="$(gh api --allow-escape-sequences "repos/$REPO/actions/jobs/$jid/logs" 2> /dev/null)" || { unv "infra-validation run=$id job=$jid log unreadable"; return; }
      m="$(tr -d '\r' <<< "$lg" | grep -aoE "${LOG_TS}(PASS|RED) +apps/web-platform/infra/bastion\.test\.sh\$")" || continue
      n=$((n + $(grep -c . <<< "$m"))); res="$(sed -E 's/^[^ ]+ ([A-Z]+) .*/\1/' <<< "$m" | tail -n 1)"; jcon="$jc"
    done <<< "$jobs"
    [[ "$n" == 1 ]] || { unv "infra-validation run=$id sha=${sha:0:10}: $n bastion.test.sh result line(s), want exactly 1"; return; }
    if [[ "$res" == PASS && "$jcon" == success ]]; then ok "R11 row on main at ${sha:0:10}; infra-validation run=$id PASS apps/web-platform/infra/bastion.test.sh"
    elif [[ "$res" == RED ]]; then bad "R11 row on main at ${sha:0:10}; infra-validation run=$id RED apps/web-platform/infra/bastion.test.sh"
    else unv "infra-validation run=$id: bastion.test.sh PASS on a job that concluded $jcon"; fi
    return
  done <<< "$runs"
  unv "none of the newest 20 infra-validation main push runs ran deploy-script-tests"
}

# ── --record-arm: print one JB_ARM_RUN line for J-b2's PR to append (read-only) ─────────────────────────────
record_arm() {
  local d id="$RECORD" since out fps l
  d="$(_arm_derive "$id")"; [[ "${d%% *}" == ok ]] || { echo "jump-flip-preflight: --record-arm: ${d#* }" >&2; exit 1; }
  _live_load; [[ "${LIVE_ST%% *}" == ok ]] || { echo "jump-flip-preflight: --record-arm: ${LIVE_ST#* }" >&2; exit 1; }
  local f a b; f="${d#ok }"; a="$(_epoch "$(_af started_at " $f")")"; b="$(_epoch "$(_af completed_at " $f")")"
  since="$(_iso $((a - 60)))"
  out="$(bash "$ROOT/scripts/bastion-jump-log-read.sh" --since "$since" 2> /dev/null)"
  grep -qE '^SOLEUR_JUMP_LOG_VERDICT outcome=' <<< "$out" || { echo "jump-flip-preflight: --record-arm: the J-log read since $since gave no verdict" >&2; exit 1; }
  fps="$(while read -r _ ev rest; do
      [[ "$rest" == *" event=accept "* ]] || continue
      t="$(_epoch "$ev")" && (( t >= a && t <= b )) && sed -nE 's/.* key_fp=(SHA256:[A-Za-z0-9+/]{43})( .*|$)/\1/p' <<< "$rest "
    done < <(grep -E '^EVENT ' <<< "$out") | sort -u)"
  [[ -n "$fps" && "$fps" != *$'\n'* ]] || { echo "jump-flip-preflight: --record-arm: want exactly one accept key_fp in run=$id's window, got $(grep -c . <<< "$fps")" >&2; exit 1; }
  l="JB_ARM_RUN v=1 $(sed -E 's/ lock_sha256=/ server_id='"$LIVE_SERVER"' boot_id='"$LIVE_BOOT"' lock_sha256=/' <<< "$f") ci_ssh_fp=$fps"
  [[ "$l" =~ $ARM_RE ]] || { echo "jump-flip-preflight: --record-arm: the derived line is off the grammar" >&2; exit 1; }
  printf '%s\n' "$l"; exit 0
}
[[ "$ACT" == record-arm ]] && record_arm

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
