#!/usr/bin/env bash
# Suite for jump-flip-preflight.sh (#12867 J-b, Ruling B, plan U3/U4): the per-act Class R reads, the base-check window
# arithmetic, the derived F7 set, the line grammar and the fail-closed rule (a source that cannot be read is
# `unverified`, never `ok`). `gh`, Better Stack and the heartbeat reader are stubs; every run id, job id, sha, PR number,
# timestamp and log line below is synthesized. Only the F7 rows read the real .github/workflows (read-only, and the
# mutation rows run on a sandbox copy).
# shellcheck disable=SC2016,SC2319  # single-quoted jq programs and stub bodies are literal text; "$(cond; echo $?)" turns a condition into an rc argument
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"
SUT="$HERE/jump-flip-preflight.sh"
cases=0; passes=0; fails=0
pass() { passes=$((passes + 1)); printf '  PASS: %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL: %s\n' "$1" >&2; }
pass "instrument self-test (pass)"; fail "instrument self-test (fail) - EXPECTED, subtracted below"
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then printf '[FATAL] INSTRUMENT BROKEN\n' >&2; exit 2; fi
passes=0; fails=0
eq() { cases=$((cases + 1)); if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (got [$2], want [$3])"; fi; }
ok() { cases=$((cases + 1)); if [[ "$2" -eq 0 ]]; then pass "$1"; else fail "$1"; fi; }
command -v jq > /dev/null 2>&1 || { printf '[FATAL] jq is required\n' >&2; exit 2; }
python3 -I -c 'import yaml' 2> /dev/null || { printf '[FATAL] python3 with yaml is required\n' >&2; exit 2; }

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
WORK="$(mktemp -d "${TMPDIR}/jfp-test.XXXXXXXX")" || exit 2
assert_fixture_dir "$WORK"
trap 'rm -rf "${WORK:?}"' EXIT

# ── the gh stub: one fixture file per request, keyed on the path (query kept, created= dropped) ─────────────────
STUB="$WORK/bin"; mkdir -p "$STUB"
cat > "$STUB/gh" <<'STUB'
#!/usr/bin/env bash
keyof() { local p; p="$(printf '%s' "$1" | sed -E 's/([?&])created=[^&]*&?/\1/; s/[?&]$//')"; printf '%s' "$p" | LC_ALL=C tr -c 'A-Za-z0-9._-' '_'; }
if [[ "${1:-}" == __key ]]; then keyof "$2"; exit 0; fi
FX="${JFP_FX:?}"
printf '%s\n' "$*" >> "$FX/calls"
[[ -f "$FX/fail_all" ]] && { echo "stub: injected failure" >&2; exit 1; }
jqf=""; key=""
if [[ "${1:-}" == api ]]; then
  shift; path=""; n=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --jq) jqf="$2"; shift 2 ;;
      --paginate|--allow-escape-sequences) shift ;;
      -f) shift 2 ;;
      -F) [[ "$2" == n=* ]] && n="${2#n=}"; shift 2 ;;
      -*) echo "stub: flag refused: $1" >&2; echo "REFUSED $1" >> "$FX/refused"; exit 9 ;;
      *) path="$1"; shift ;;
    esac
  done
  if [[ "$path" == graphql ]]; then key="graphql_$n"; else key="$(keyof "$path")"; fi
elif [[ "${1:-} ${2:-} ${4:-} ${5:-} ${6:-}" == "run view --repo jikig-ai/soleur --log" ]]; then
  key="runlog_$3"
elif [[ "${1:-} ${2:-}" == "pr diff" ]]; then
  key="prdiff_$3"
elif [[ "${1:-} ${2:-}" == "pr view" ]]; then
  key="pr_$3"; shift 3
  while [[ $# -gt 0 ]]; do case "$1" in --jq) jqf="$2"; shift 2 ;; --repo|--json) shift 2 ;; *) shift ;; esac; done
else
  echo "REFUSED $*" >> "$FX/refused"; echo "stub: verb refused" >&2; exit 9
fi
f="$FX/api/$key"
if [[ -f "$f.rc" ]]; then echo "stub: injected rc" >&2; exit "$(cat "$f.rc")"; fi
[[ -f "$f" ]] || { echo "stub: no fixture $key" >&2; exit 1; }
if [[ -n "$jqf" ]]; then jq -r "$jqf" "$f"; else cat "$f"; fi
STUB
chmod +x "$STUB/gh"

R=jikig-ai/soleur; A="repos/$R/actions"
key() { "$STUB/gh" __key "$1"; }
fx() { printf '%s\n' "$2" > "$FX/api/$(key "$1")"; }          # <request path> <body>
fxrc() { printf '%s\n' "${2:-1}" > "$FX/api/$(key "$1").rc"; }  # <request path> [rc]: the read fails
fxrm() { rm -f "$FX/api/$(key "$1")"; }                        # the read returns nothing
iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
ep() { date -u -d "$1" +%s; }
NOW_ISO=2026-12-10T12:00:00Z; NOW="$(ep "$NOW_ISO")"
BASE="$(ep 2026-12-02T03:00:00Z)"   # a Wednesday, after the window start 2026-12-02T01:41:49Z

# ── sandbox repo root: synthesized workflows, gate library, test row and the Better Stack / heartbeat stubs ──────
mk_root() { # <root>
  local r="$1"
  mkdir -p "$r/.github/workflows" "$r/tests/scripts/lib" "$r/apps/web-platform/infra/scripts" "$r/scripts/followthroughs"
  cat > "$r/.github/workflows/apply-web-platform-infra.yml" <<'Y'
name: fixture apply
on:
  push:
    branches: [main]
  workflow_dispatch:
jobs:
  apply:
    runs-on: ubuntu-24.04
    steps:
      - uses: ./.github/actions/cf-tunnel-ssh-bridge
      - run: source tests/scripts/lib/jump-holder-gate.sh && ci_key_rotation_gate plan.json
Y
  cat > "$r/.github/workflows/jump-dial-probe.yml" <<'Y'
name: fixture probe
on:
  workflow_dispatch:
jobs:
  probe:
    runs-on: ubuntu-24.04
    steps:
      - run: echo probe
Y
  cat > "$r/.github/workflows/unrelated.yml" <<'Y'
name: fixture unrelated
on:
  push:
jobs:
  x:
    runs-on: ubuntu-24.04
    steps:
      - run: echo hi
Y
  printf 'ci_key_rotation_gate() {\n  :\n}\n' > "$r/tests/scripts/lib/jump-holder-gate.sh"
  printf 'echo "JUMP"\n' > "$r/apps/web-platform/infra/bastion.test.sh"
  printf '# fixture pin\nssh-ed25519 AAAAC3NzaFixtureBastionHostKeyNotReal\n' > "$r/apps/web-platform/infra/bastion-ssh-host-key.pub"
  printf 'ecdsa-sha2-nistp256 AAAAE2VjFixtureWeb2HostKeyNotReal\n' > "$r/apps/web-platform/infra/web-2-ssh-host-key.pub"
  printf '# fixture lock\njump_targets 10.0.1.12 10.0.1.13\nssh_source_ip 10.0.1.13\n' > "$r/apps/web-platform/infra/bastion-jump-inputs.lock"
  mkdir -p "$r/knowledge-base/project/specs/feat-12867-jump-b-flip"
  cp -a "$TPL/.git" "$r/.git"
  cat > "$r/apps/web-platform/infra/arm-heartbeats.sh" <<'S'
[[ "$1" == --status && -n "${BS_TOKEN:-}" ]] || exit 1
f="$JFP_FX/hb_$2"; [[ -f "$f.rc" ]] && exit "$(cat "$f.rc")"
[[ -f "$f" ]] || exit 1
cat "$f"
S
  cat > "$r/scripts/betterstack-query.sh" <<'S'
g=""; while [[ $# -gt 0 ]]; do case "$1" in --grep) g="$2"; shift 2 ;; *) shift ;; esac; done
printf '%s\n' "$g" >> "$JFP_FX/bsq_calls"
k="$(printf '%s' "$g" | LC_ALL=C tr -c 'A-Za-z0-9' '_')"; f="$JFP_FX/bsq_$k"
[[ -f "$f.rc" ]] && exit "$(cat "$f.rc")"
[[ -f "$f" ]] && cat "$f"
exit 0
S
  cat > "$r/scripts/followthroughs/git-data-replication-signal.sh" <<'S'
printf '%s\n' "$*" >> "$JFP_FX/ufb_calls"
[[ -f "$JFP_FX/ufb.rc" ]] && { cat "$JFP_FX/ufb" 2>/dev/null; exit "$(cat "$JFP_FX/ufb.rc")"; }
cat "$JFP_FX/ufb"
S
  cat > "$r/scripts/bastion-jump-log-read.sh" <<'S'
s=""; while [[ $# -gt 0 ]]; do case "$1" in --since) s="$2"; shift 2 ;; *) shift ;; esac; done
printf '%s\n' "$s" >> "$JFP_FX/jlog_calls"
f="$JFP_FX/jlog"; k="$(printf '%s' "$s" | LC_ALL=C tr -c '0-9' '_')"; [[ -f "$JFP_FX/jlog_$k" ]] && f="$JFP_FX/jlog_$k"
cat "$f" 2>/dev/null; exit "$(cat "$f.rc" 2>/dev/null || echo 3)"
S
}

# ── the rehearsal window (base check, weekdays, outage episode) ───────────────────────────────────────────────
reh_reset() { rm -rf "$FX/reh"; mkdir -p "$FX/reh"; : > "$FX/reh/ids_iv"; : > "$FX/reh/ids_disp"; RID=1000; JID=50000; EXLIST=iv; }
ex() { # <start epoch> <G|S|F|A|N> [<run id>] [<job id>]: one bastion-boot-rehearsal execution, 600 s long
  local s="$1" k="$2" rid="${3:-}" jid="${4:-}" c=success line
  if [[ -z "$rid" ]]; then RID=$((RID + 1)); rid=$RID; fi
  if [[ -z "$jid" ]]; then JID=$((JID + 1)); jid=$JID; fi
  case "$k" in
    G) line='bastion-runcmd-rehearsal: PASS (238 assertions, 0 failed)' ;;
    S) line='bastion-runcmd-rehearsal: SKIP (1 of 9 boot rows skipped: B1; 3 assertions skipped, 0 failed)' ;;
    F) c=failure; line='bastion-runcmd-rehearsal: FAIL (row B2 failed)' ;;
    A) c=failure; line="$(iso "$s") SKIP (loud): B1 ADR-188: died at build with the archive probe failing (first: 000; at classification: 000)
$(iso "$s") bastion-runcmd-rehearsal: FAIL (image build declined)" ;;
    N) line='the job ended before a verdict line' ;;
  esac
  printf '{"run_id":%s,"id":%s,"name":"bastion-boot-rehearsal","conclusion":"%s","started_at":"%s","completed_at":"%s"}\n' \
    "$rid" "$jid" "$c" "$(iso "$s")" "$(iso $((s + 600)))" >> "$FX/reh/run.$rid"
  echo "$rid" >> "$FX/reh/ids_$EXLIST"
  printf '%s ##[group]Run bash apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh\n%s %s\n' "$(iso "$s")" "$(iso $((s + 590)))" "$line" > "$FX/api/$(key "$A/jobs/$jid/logs")"
}
series() { # <n> <step s> [<first start>]: n green executions
  local i; for ((i = 0; i < $1; i++)); do ex $(( ${3:-$BASE} + i * $2 )) G; done
}
reh_flush() {
  local f rid ids
  for f in "$FX"/reh/run.*; do
    [[ -f "$f" ]] || continue
    rid="${f##*.}"
    # every run also carries a non-rehearsal job and a cancelled rehearsal re-run (no verdict, no log): both ignored
    { cat "$f"; printf '{"run_id":%s,"id":%s,"name":"validate","conclusion":"failure","started_at":"%s","completed_at":"%s"}\n' "$rid" "$((rid + 900000))" 2026-12-03T00:00:00Z 2026-12-03T00:01:00Z
      printf '{"run_id":%s,"id":%s,"name":"bastion-boot-rehearsal","conclusion":"cancelled","started_at":"%s","completed_at":"%s"}\n' "$rid" "$((rid + 800000))" 2026-12-03T00:00:00Z 2026-12-03T00:01:00Z
    } | jq -s '{jobs: .}' > "$FX/api/$(key "$A/runs/$rid/jobs?filter=all&per_page=100")"
  done
  ids="$(sort -u "$FX/reh/ids_iv" | jq -R 'tonumber | {id: .}' | jq -s '{workflow_runs: .}')"
  fx "$A/workflows/infra-validation.yml/runs?per_page=100" "$ids"
  ids="$(sort -u "$FX/reh/ids_disp" | jq -R 'select(length > 0) | tonumber | {id: .}' | jq -s '{workflow_runs: .}')"
  fx "$A/workflows/apply-web-platform-infra.yml/runs?per_page=100&event=workflow_dispatch" "$ids"
}
# The standard window: 48 greens 3.5 h apart (Wednesday to Tuesday: all seven weekdays), then a two-red archive
# outage episode of 3 h from the last green's end to the next green's start, ending green. 51 executions, 2 red.
reh_std() { # [<episode seconds>] [<red kind>] [<end green: yes|no>]
  local d="${1:-10800}" k="${2:-A}" L
  reh_reset; series 47 12600
  EXLIST=disp; ex $((BASE + 47 * 12600)) G; EXLIST=iv
  L=$((BASE + 47 * 12600 + 600))
  ex $((L + 60)) "$k"; ex $((L + 120)) "$k"
  [[ "${3:-yes}" == yes ]] && ex $((L + d)) G
  reh_flush
}

# ── act fixtures ────────────────────────────────────────────────────────────────────────────────────────────
JOBS_OK='{"jobs":[{"id":7001,"name":"apply","conclusion":"success","steps":[{"name":"Terraform apply","conclusion":"success"},{"name":"Terraform apply (SSH-provisioned resources, over the bridge)","conclusion":"success"}]}]}'
run_obj() { printf '{"id":%s,"status":"%s","conclusion":"%s","head_sha":"%s","created_at":"%s","updated_at":"%s"}' "$@"; }
pr_obj() { # <number> <state> <base> <head ref> <head oid> <mergedAt|null> <merge oid|null> <rollup json>
  jq -n --argjson n "$1" --arg s "$2" --arg b "$3" --arg h "$4" --arg o "$5" --arg m "$6" --arg mo "$7" --argjson c "$8" \
    '{number: $n, state: $s, baseRefName: $b, headRefName: $h, headRefOid: $o, mergedAt: (if $m == "null" then null else $m end),
      mergeCommit: (if $mo == "null" then null else {oid: $mo} end), statusCheckRollup: $c}'
}
GREEN='[{"__typename":"CheckRun","name":"test","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"lint","status":"COMPLETED","conclusion":"SKIPPED"},{"__typename":"StatusContext","context":"cla","state":"SUCCESS"}]'
RED='[{"__typename":"CheckRun","name":"test","status":"COMPLETED","conclusion":"FAILURE"},{"__typename":"StatusContext","context":"cla","state":"SUCCESS"}]'
PENDING='[{"__typename":"CheckRun","name":"test","status":"IN_PROGRESS","conclusion":null}]'
HB_UP() { printf 'name=%s id=101 paused=false status=up period=60 grace=480\n' "$1"; }
JC_PATCH='[{"filename":"apps/web-platform/infra/tunnel.tf","patch":"@@ -1,3 +1,3 @@\n locals {\n-  jump_holder            = \"bastion\"\n+  jump_holder            = \"web-1\"\n }"}]'
bsq_rows_live() { # fresh reporter rows for two hosts
  local t; t="$(date -u -d "@$((NOW - 30))" '+%Y-%m-%d %H:%M:%S').000000"
  printf '{"dt":"%s","raw":"{\\"host_name\\":\\"web-1\\",\\"message\\":\\"agent_sessions_live=0\\"}"}\n{"dt":"%s","raw":"{\\"host_name\\":\\"web-2\\",\\"message\\":\\"agent_sessions_live=0\\"}"}\n' "$t" "$t"
}
bsq_file() { printf '%s' "$1" | LC_ALL=C tr -c 'A-Za-z0-9' '_'; }
UFC_PHRASES=('git-data replication push failed' 'git-data replication shed' 'git-data replication push pin fault' 'git-data replication refused' 'ensure-workspace-repo silent fallback')
uf_fixtures() { # UF-a, UF-b, UF-c all passing
  HB_UP soleur-git-data-prd > "$FX/hb_soleur-git-data-prd"; HB_UP soleur-git-data-host-prd > "$FX/hb_soleur-git-data-host-prd"
  printf 'host=web-1 host_verdict=MARKERS_PRESENT markers=3 reporter_rows=60 live_rows=4 newest_live=0 last_live_age_s=900\nhost=web-2 host_verdict=NO_SESSIONS markers=0 reporter_rows=60 live_rows=0 newest_live=0 last_live_age_s=none\nverdict=MARKERS_PRESENT exit=0 since=fixture\n' > "$FX/ufb"
  bsq_rows_live > "$FX/bsq_$(bsq_file 'agent_sessions_live=')"
  local p; for p in "${UFC_PHRASES[@]}"; do : > "$FX/bsq_$(bsq_file "$p")"; done
}
bpre1_fixtures() {
  fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&status=completed&per_page=1" "{\"workflow_runs\":[$(run_obj 9001 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:40:00Z)]}"
  fx "$A/runs/9001/jobs?filter=latest&per_page=100" "$JOBS_OK"
  fx "$A/workflows/web-platform-release.yml/runs?branch=main&event=push&status=completed&per_page=1" "{\"workflow_runs\":[$(run_obj 9002 completed success 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:30:00Z)]}"
}
f7_fixtures() { # the sandbox F7 set is apply-web-platform-infra.yml and jump-dial-probe.yml: none in flight
  local w s; for w in apply-web-platform-infra.yml jump-dial-probe.yml; do for s in queued in_progress waiting; do
    fx "$A/workflows/$w/runs?status=$s&per_page=1" '{"total_count":0,"workflow_runs":[]}'; done; done
}
# J-b1's change and its revert live in a synthesized repo (plumbing commits, no refs): MB the merge base, JB1H J-b1's
# head, SQ its squash (same tree, parent MB). amb.sh ("fi fi x x if" -> "if fi fi x x") is a pair whose myers diff
# differs from its histogram diff, and whose myers reverse diff differs from the textual inverse of its forward diff:
# a read that inverts the diff text, or diffs with the clone's diff.algorithm (histogram in $WORK/.gitconfig below),
# reads the correct revert as bad. GitHub's PR diff is myers (measured on #13684: myers reproduces its patch-id).
printf '[diff]\n\talgorithm = histogram\n' > "$WORK/.gitconfig"
TPL="$WORK/tpl"; mkdir -p "$TPL/scripts"
tg() { env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_OBJECT_DIRECTORY -u GIT_CONFIG_GLOBAL HOME="$WORK" GIT_CONFIG_NOSYSTEM=1 \
  GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid \
  GIT_AUTHOR_DATE=2026-12-01T00:00:00Z GIT_COMMITTER_DATE=2026-12-01T00:00:00Z git -C "$TPL" "$@"; }
tg init -q
printf 'a\nb\nd\n' > "$TPL/scripts/x.sh"; printf 'keep\n' > "$TPL/scripts/gone.sh"; printf 'fi\nfi\nx\nx\nif\n' > "$TPL/scripts/amb.sh"
tg add -A; MB="$(tg commit-tree "$(tg write-tree)" -m base)"
printf 'a\nB\nc\nd\n' > "$TPL/scripts/x.sh"; rm "$TPL/scripts/gone.sh"; printf 'n1\nn2\n' > "$TPL/scripts/new.sh"; printf 'if\nfi\nfi\nx\nx\n' > "$TPL/scripts/amb.sh"
tg add -A; T2="$(tg write-tree)"; JB1H="$(tg commit-tree "$T2" -p "$MB" -m jb1)"; SQ="$(tg commit-tree "$T2" -p "$MB" -m 'jb1 (squash)')"
gd() { tg -c diff.algorithm="$1" diff --diff-algorithm="$1" --no-color "$2" "$3"; }
gpid() { tg patch-id --stable | cut -c1-40; }
FWD_DIFF="$(gd myers "$MB" "$JB1H")"   # what gh pr diff 500 returns
REV_DIFF="$(gd myers "$JB1H" "$MB")"   # what gh pr diff 501 returns for a correct revert
ok "fixture: the merge base, J-b1's head and the squash are three commits" "$([[ "$MB" =~ ^[0-9a-f]{40}$ && "$JB1H" =~ ^[0-9a-f]{40}$ && "$SQ" =~ ^[0-9a-f]{40}$ && "$JB1H" != "$SQ" ]]; echo $?)"
ok "fixture: amb.sh separates myers from histogram" "$([[ "$(gd myers "$JB1H" "$MB" | gpid)" != "$(gd histogram "$JB1H" "$MB" | gpid)" ]]; echo $?)"
ok "fixture: amb.sh separates the reverse diff from the inverted forward text" "$([[ "$(gd myers "$JB1H" "$MB" | gpid)" != "$(gd myers "$MB" "$JB1H" | sed -e 's/^+/\x01/' -e 's/^-/+/' -e 's/^\x01/-/' | gpid)" ]]; echo $?)"
keyline_sha() { grep -v '^#' "$1" | awk 'NF' | head -n 1 | tr -d '\n' | sha256sum | cut -c1-64; }
BOOT=0123456789abcdef0123456789abcdef
EVID() { printf '%s' "$FX/root/knowledge-base/project/specs/feat-12867-jump-b-flip/jb-evidence.md"; }
GDFP=SHA256:GitDataHostKeyPinFixtureNotRealGitDataHostK   # 43 base64 characters, synthesized
CIFP=SHA256:FixtureFingerprintFixtureFingerprintFixture
arm_line() { # <run id> <started> <completed> <PASS|FAIL> [<server id>] [<boot id>] [<git-data fp>] [<ci_ssh fp>]: one JB_ARM_RUN line from the sandbox's live values
  local i="$FX/root/apps/web-platform/infra"
  printf 'JB_ARM_RUN v=1 run_id=%s started_at=%s completed_at=%s verdict=%s server_id=%s boot_id=%s lock_sha256=%s bastion_pin_sha256=%s web2_pin_sha256=%s git_data_fp=%s ci_ssh_fp=%s\n' \
    "$1" "$2" "$3" "$4" "${5:-4242}" "${6:-$BOOT}" "$(sha256sum "$i/bastion-jump-inputs.lock" | cut -c1-64)" "$(keyline_sha "$i/bastion-ssh-host-key.pub")" "$(keyline_sha "$i/web-2-ssh-host-key.pub")" "${7:-$GDFP}" "${8:-$CIFP}"
}
PROBE_LOG="probe	Read the git-data host-key pin (pin_only)	2026-12-09T10:01:00.0000000Z git_data_pin=present fp=$GDFP"
jlog_for() { # <since> <body> <rc>: what bastion-jump-log-read.sh prints for that --since
  local k; k="$(printf '%s' "$1" | LC_ALL=C tr -c '0-9' '_')"; printf '%s\n' "$2" > "$FX/jlog_$k"; echo "$3" > "$FX/jlog_$k.rc"
}
READY_LOG='2026-12-07T09:20:00.0000000Z bastion-boot-verify: READY — soleur-bastion reported fresh_boot_ready after the run anchor (apply success).
2026-12-07T09:20:03.0000000Z ##[notice]server 4242, fingerprint SHA256:FixtureFingerprintFixtureFingerprintFixture, private IP 10.0.1.70'
dr2_fixtures() { # a READY replace (run 9901) behind a newer plan-only one (9902), its boot in J-log, two arm runs, J-log clean
  fx "$A/workflows/apply-web-platform-infra.yml/runs?event=workflow_dispatch&status=completed&per_page=30" "{\"workflow_runs\":[$(run_obj 9901 completed success 5r1 2026-12-07T09:00:00Z 2026-12-07T09:25:00Z),$(run_obj 9902 completed success 5r2 2026-12-07T12:00:00Z 2026-12-07T12:10:00Z)]}"
  fx "$A/runs/9902/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7912,"name":"bastion_host_replace / bastion_host_replace","conclusion":"success","steps":[]}]}'
  fx "$A/jobs/7912/logs" '2026-12-07T12:05:00.0000000Z plan_only=true: the plan was printed; nothing applied'
  fx "$A/runs/9901/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7921,"name":"bastion_host_replace / bastion-boot-rehearsal","conclusion":"success","steps":[]},{"id":7901,"name":"bastion_host_replace / bastion_host_replace","conclusion":"success","steps":[]}]}'
  fx "$A/jobs/7901/logs" "$READY_LOG"
  jlog_for 2026-12-07T09:00:00Z "WARN 2026-12-07T09:12:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=1796634720000000 event=start cursor=fresh
SOLEUR_JUMP_LOG_VERDICT outcome=no-jump-use reason=start events=0 holes=0 gaps=0 refused=0 rows=40 since=1 until=2" 2
  { printf '# J-b evidence (fixture)\n\n'; arm_line 9301 2026-12-08T09:00:00Z 2026-12-08T09:06:00Z FAIL; arm_line 9311 2026-12-08T10:00:00Z 2026-12-08T10:06:00Z PASS; } > "$(EVID)"
  jlog_for 2026-12-08T08:59:00Z "EVENT 2026-12-08T09:03:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=1 event=accept src=10.0.1.11 key_fp=SHA256:FixtureFingerprintFixtureFingerprintFixture pid=7
EVENT 2026-12-08T10:02:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=2 event=accept src=10.0.1.11 key_fp=$CIFP pid=8
EVENT 2026-12-08T10:03:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=3 event=open dst=10.0.1.12:22
SOLEUR_JUMP_LOG_VERDICT outcome=jump-use reason=none events=3 holes=0 gaps=0 refused=0 rows=90 since=1 until=2" 4
  # the newest successful jump-dial-probe run on main (any arm) and its git-data pin line
  fx "$A/workflows/jump-dial-probe.yml/runs?branch=main&status=success&per_page=1" "{\"workflow_runs\":[$(run_obj 9321 completed success 5p1 2026-12-09T10:00:00Z 2026-12-09T10:05:00Z)]}"
  fx runlog_9321 "$PROBE_LOG"
}
new_fx() { FX="$WORK/fx.$1"; rm -rf "$FX"; mkdir -p "$FX/api"; assert_fixture_dir "$FX"; mk_root "$FX/root"; : > "$FX/calls"; }
base_jb1_merge() {
  new_fx base.jb1-merge; reh_std; bpre1_fixtures
  HB_UP soleur-bastion-prd > "$FX/hb_soleur-bastion-prd"
  fx pr_500 "$(pr_obj 500 OPEN main feat-jb1 "$JB1H" null null "$GREEN")"
  fx pr_501 "$(pr_obj 501 OPEN feat-jb1 revert-jb1 bbbb null null "$GREEN")"
  fx "repos/$R/compare/main...$JB1H" "{\"status\":\"diverged\",\"merge_base_commit\":{\"sha\":\"$MB\"}}"
  fx prdiff_500 "$FWD_DIFF"; fx prdiff_501 "$REV_DIFF"
  printf -- '--jb1-pr\n500\n--revert-pr\n501\n' > "$FX/args"
}
MERGED_AT=2026-12-10T08:00:00Z
base_jb1_dispatch() {
  new_fx base.jb1-dispatch
  fx pr_500 "$(pr_obj 500 MERGED main feat-jb1 "$JB1H" "$MERGED_AT" $SQ "$GREEN")"
  fx pr_501 "$(pr_obj 501 OPEN main revert-jb1 bbbb null null "$GREEN")"
  fx "repos/$R/compare/$SQ...bbbb" '{"status":"ahead","ahead_by":1,"behind_by":0}'
  fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50" "{\"workflow_runs\":[$(run_obj 9101 completed success $SQ 2026-12-10T08:00:30Z 2026-12-10T08:40:00Z)]}"
  fx "$A/runs/9101/jobs?filter=latest&per_page=100" "${JOBS_OK//7001/7101}"
  fx "$A/jobs/7101/logs" '2026-12-10T08:05:00.0000000Z jump_up attempt=1 reason=ok holder=web-1 jump_up_stderr=root@127.0.0.1: Permission denied (publickey).'
  HB_UP soleur-bastion-prd > "$FX/hb_soleur-bastion-prd"; f7_fixtures
  fx prdiff_501 "$REV_DIFF"
  printf -- '--jb1-pr\n500\n--revert-pr\n501\n' > "$FX/args"
}
ARM_PASS='2026-12-08T10:05:00.0000000Z SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=PASS reason=ok hops=3 targets=3 ok=3'
base_jb2_merge() {
  new_fx base.jb2-merge; reh_std; bpre1_fixtures; f7_fixtures; uf_fixtures
  HB_UP soleur-bastion-prd > "$FX/hb_soleur-bastion-prd"
  fx pr_600 "$(pr_obj 600 OPEN main feat-jb2 dddd null null "$GREEN")"
  fx pr_601 "$(pr_obj 601 OPEN feat-jb2 feat-jc eeee null null "$GREEN")"
  fx "repos/$R/pulls/601/files?per_page=100" "$JC_PATCH"
  fx graphql_13116 '{"data":{"repository":{"issueOrPullRequest":{"__typename":"Issue","state":"OPEN","closedByPullRequestsReferences":{"nodes":[]}}}}}'
  fx graphql_12880 '{"data":{"repository":{"issueOrPullRequest":{"__typename":"Issue","state":"OPEN","closedByPullRequestsReferences":{"nodes":[{"number":9,"merged":false}]}}}}}'
  fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9301 completed success 5c1 2026-12-08T10:00:00Z 2026-12-08T10:06:00Z),$(run_obj 9302 completed success 5c2 2026-12-09T10:00:00Z 2026-12-09T10:06:00Z)]}"
  fx "$A/runs/9302/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7302,"name":"probe","conclusion":"success","steps":[]}]}'
  fx "$A/jobs/7302/logs" '2026-12-09T10:05:00.0000000Z SOLEUR_JUMP_DIAL v=1 holder=web-1 verdict=PASS targets=3 ok=3'
  fx "$A/runs/9301/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7301,"name":"probe","conclusion":"success","steps":[]}]}'
  fx "$A/jobs/7301/logs" "$ARM_PASS"
  fx "$A/workflows/scheduled-terraform-drift.yml/runs?status=completed&per_page=1" "{\"workflow_runs\":[$(run_obj 9401 completed success 5d1 2026-12-10T06:00:00Z 2026-12-10T06:10:00Z)]}"
  fx "repos/$R/issues?labels=infra-drift&state=open&per_page=10" '[]'
  dr2_fixtures
  printf -- '--jb2-pr\n600\n--jc-pr\n601\n--since\n2026-12-09T20:00:00Z\n' > "$FX/args"
}
M2=2026-12-10T10:00:00Z
base_post_flip() {
  new_fx base.post-flip; uf_fixtures
  fx pr_600 "$(pr_obj 600 MERGED main feat-jb2 dddd "$M2" 5e2 "$GREEN")"
  fx pr_601 "$(pr_obj 601 OPEN main feat-jc eeee null null "$GREEN")"
  fx "repos/$R/pulls/601/files?per_page=100" "$JC_PATCH"
  fx "repos/$R/compare/main...eeee" '{"status":"ahead","ahead_by":1,"behind_by":0}'
  fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50" "{\"workflow_runs\":[$(run_obj 9501 completed cancelled 5e2 2026-12-10T10:00:10Z 2026-12-10T10:01:00Z),$(run_obj 9502 completed success 5e3 2026-12-10T10:01:10Z 2026-12-10T10:30:00Z)]}"
  fx "$A/runs/9502/jobs?filter=latest&per_page=100" "${JOBS_OK//7001/7502}"
  fx "$A/jobs/7502/logs" '2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=bastion jump_up_stderr=soleur-jump@127.0.0.1: Permission denied (publickey).'
  fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9601 completed success 5e3 2026-12-10T10:40:00Z 2026-12-10T10:45:00Z)]}"
  fx "$A/runs/9601/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7601,"name":"probe","conclusion":"success","steps":[]}]}'
  fx "$A/jobs/7601/logs" '2026-12-10T10:44:00.0000000Z SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS targets=4 ok=4'
  printf -- '--jb2-pr\n600\n--jc-pr\n601\n' > "$FX/args"
}
base_later_act() {
  new_fx base.later-act; bpre1_fixtures
  HB_UP soleur-bastion-prd > "$FX/hb_soleur-bastion-prd"
  fx pr_601 "$(pr_obj 601 OPEN main feat-jc eeee null null "$GREEN")"
  fx "repos/$R/pulls/601/files?per_page=100" "$JC_PATCH"
  fx "repos/$R/compare/main...eeee" '{"status":"ahead","ahead_by":1,"behind_by":0}'
  printf 'EVENT 2026-12-10T11:00:00Z SOLEUR_BASTION_JUMP v=1 role=bastion event=accept\nSOLEUR_JUMP_LOG_VERDICT outcome=jump-use reason=none events=1 holes=0 gaps=0 refused=0 rows=9 since=1 until=2\n' > "$FX/jlog"; echo 4 > "$FX/jlog.rc"
  printf 'name: fixture keeper\non:\n  push:\n    branches: [main]\njobs:\n  k:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: echo keep\n' > "$FX/root/.github/workflows/jump-drain-keeper.yml"
  fx "$A/workflows/jump-drain-keeper.yml/runs?status=completed&per_page=1" "{\"workflow_runs\":[$(run_obj 9701 completed success 5f1 2026-12-10T11:00:00Z 2026-12-10T11:02:00Z)]}"
  printf 'echo "JUMP"\nh="$(jump_holder_committed "$ROOT")"\n' > "$FX/root/apps/web-platform/infra/bastion.test.sh"
  fx "$A/workflows/validate-vector-config.yml/runs?branch=main&status=completed&per_page=1" "{\"workflow_runs\":[$(run_obj 9702 completed success 5f1 2026-12-10T11:00:00Z 2026-12-10T11:05:00Z)]}"
  printf -- '--jc-pr\n601\n' > "$FX/args"
}

# ── running ─────────────────────────────────────────────────────────────────────────────────────────────────
run_sut() { # [args]: OUT, RC (stderr to $FX/err)
  local e=(PATH="$STUB:/usr/bin:/bin" HOME="$WORK" JFP_TEST=1 JFP_ROOT="$FX/root" JFP_NOW="$NOW" JFP_FX="$FX")
  [[ -f "$FX/no_bs_token" ]] || e+=(BS_TOKEN=fixture-token-not-a-secret)
  [[ -f "$FX/no_bsq" ]] || e+=(BETTERSTACK_QUERY_HOST=fixture.invalid BETTERSTACK_QUERY_USERNAME=fixture BETTERSTACK_QUERY_PASSWORD=fixture-pw)
  OUT="$(env -i "${e[@]}" "$BASH" "$SUT" "$@" 2> "$FX/err")"; RC=$?
}
act_run() { local a=(); [[ -f "$FX/args" ]] && mapfile -t a < "$FX/args"; run_sut --act "$1" "${a[@]}"; }
res() { sed -n "s/^SOLEUR_JUMP_PREFLIGHT v=1 act=[a-z0-9-]* item=$1 result=\([a-z]*\) evidence=.*/\1/p" <<< "$OUT" | head -n 1; }
evid() { sed -n "s/^SOLEUR_JUMP_PREFLIGHT v=1 act=[a-z0-9-]* item=$1 result=[a-z]* evidence=//p" <<< "$OUT" | head -n 1; }
verdict() { sed -n 's/^SOLEUR_JUMP_PREFLIGHT v=1 act=[a-z0-9-]* verdict=\([A-Z]*\) .*/\1/p' <<< "$OUT"; }
counts() { sed -n 's/^SOLEUR_JUMP_PREFLIGHT v=1 act=[a-z0-9-]* verdict=[A-Z]* \(ok=[0-9]* bad=[0-9]* unverified=[0-9]*\)$/\1/p' <<< "$OUT"; }
items() { sed -n 's/^SOLEUR_JUMP_PREFLIGHT v=1 act=[a-z0-9-]* item=\([a-z0-9_]*\) .*/\1/p' <<< "$OUT" | tr '\n' ' '; }
ACTS="jb1-merge|jb1-dispatch|jb2-merge|post-flip|post-flip-after|later-act"
GRAMMAR="^SOLEUR_JUMP_PREFLIGHT v=1 act=($ACTS) (item=[a-z0-9_]+ result=(ok|bad|unverified) evidence=[A-Za-z0-9 .:@=/_+,()-]+|verdict=(GO|STOP) ok=[0-9]+ bad=[0-9]+ unverified=[0-9]+)$"
grammar_ok() { # every stdout line matches, the verdict line is last and once
  [[ -n "$OUT" ]] || return 1
  ! grep -vqE "$GRAMMAR" <<< "$OUT" || return 1
  [[ "$(grep -cE '^SOLEUR_JUMP_PREFLIGHT v=1 act=[a-z0-9-]+ verdict=' <<< "$OUT")" == 1 ]] && tail -n 1 <<< "$OUT" | grep -qE '^SOLEUR_JUMP_PREFLIGHT v=1 act=[a-z0-9-]+ verdict=(GO|STOP) '
}
fresh() { local b="$WORK/fx.base.$1"; FX="$WORK/fx.row"; rm -rf "$FX"; cp -a "$b" "$FX"; assert_fixture_dir "$FX"; : > "$FX/calls"; rm -f "$FX/refused"; }
# <act> <item> <want result> <label> <mutation...>: the item reads as wanted, and the act cannot GO
row() {
  local act="$1" it="$2" want="$3" label="$4"; shift 4
  fresh "$act"; "$@"; act_run "$act"
  eq "$act: $it $want: $label" "$(res "$it")/$(verdict)/$RC" "$want/STOP/1"
}
all_ok() { # <act> <want verdict> <want rc> <want counts> <want items>
  fresh "$1"; act_run "$1"
  eq "$1: the all-ok fixture reads $2 (rc $3)" "$(verdict)/$RC" "$2/$3"
  eq "$1: counts" "$(counts)" "$4"
  eq "$1: the item set is the plan's list for the act" "$(items)" "$5"
  ok "$1: every line matches the grammar (no stray output)" "$(grammar_ok; echo $?)"
  ok "$1: no mutating or unknown gh call" "$([[ ! -s "$FX/refused" ]]; echo $?)"
  # a newest-run or total_count read is per_page=1: --paginate there walks every page of the workflow's history
  ok "$1: no --paginate on a first-page (per_page=1) read" "$(! grep -qE -- '--paginate .*per_page=1([^0-9]|$)' "$FX/calls"; echo $?)"
}

base_jb1_merge; base_jb1_dispatch; base_jb2_merge; base_post_flip; base_later_act
rm -rf "$WORK/fx.base.post-flip-after"; cp -a "$WORK/fx.base.post-flip" "$WORK/fx.base.post-flip-after"

echo "=== all-ok per act ==="
JB1M_ITEMS="base_check weekdays outage_episode b_pre_1 b_pre_4c revert_branch_green "
JB1D_ITEMS="jb1_merged post_merge_push_apply revert_on_main_green b_pre_4c f7_no_inflight "
JB2_ITEMS="base_check weekdays outage_episode b_pre_1 b_pre_4c rc3 f7_no_inflight dr2 uf_a_before uf_b_before uf_c_before b_pre_4a c4_12880 arm_pass staleness_tuple guard2_green zero_drift connector_census c2_refusal_cited r12_tunnel_write "
POST_ITEMS="during_read jc_green uf_a_during uf_c_during "
POSTA_ITEMS="uf_d uf_b_during uf_a_after uf_b_after uf_c_after "
LATER_ITEMS="jc_green jlog_flowing b_pre_4c r12_tunnel_write keeper_green r11_lock_row "
all_ok jb1-merge GO 0 "ok=6 bad=0 unverified=0" "$JB1M_ITEMS"
all_ok jb1-dispatch GO 0 "ok=5 bad=0 unverified=0" "$JB1D_ITEMS"
# jb2-merge cannot GO from this script: the connector census has no read-only read yet (it needs a tunnel-connections
# subcommand in cloudflare-readonly.sh), so it prints unverified on every run and the act stops until it is read by hand.
all_ok jb2-merge STOP 1 "ok=19 bad=0 unverified=1" "$JB2_ITEMS"
fresh jb2-merge; act_run jb2-merge
eq "jb2-merge: the connector census is the only unverified item" "$(grep -E 'result=unverified' <<< "$OUT" | sed 's/.* item=\([a-z0-9_]*\) .*/\1/' | tr '\n' ' ')" "connector_census "
all_ok post-flip GO 0 "ok=4 bad=0 unverified=0" "$POST_ITEMS"
all_ok post-flip-after GO 0 "ok=5 bad=0 unverified=0" "$POSTA_ITEMS"
all_ok later-act GO 0 "ok=6 bad=0 unverified=0" "$LATER_ITEMS"
fresh jb1-merge; act_run jb1-merge
eq "jb1-merge: base_check evidence counts the window" "$(evid base_check | grep -oE 'n=[0-9]+ red=[0-9]+')" "n=51 red=2"
ok "jb1-merge: the rehearsal read covers the apply-web-platform-infra dispatch runs too" "$(grep -q 'apply-web-platform-infra.yml/runs?per_page=100&event=workflow_dispatch&created=' "$FX/calls"; echo $?)"
ok "jb1-merge: the window starts at 2026-12-02T01:41:49Z" "$(grep -q 'infra-validation.yml/runs?per_page=100&created=2026-12-02T01:41:49Z\.\.' "$FX/calls"; echo $?)"

echo "=== jb1-merge: each item bad, each item unreadable ==="
m_reh_open() { reh_std 10800 A no; }
m_reh_6days() { reh_reset; series 50 8640; reh_flush; }
m_reh_noarch() { reh_std 10800 F; }
m_ssh_skipped() { fx "$A/runs/9001/jobs?filter=latest&per_page=100" "$(jq -c '.jobs[0].steps[1].conclusion = "skipped"' <<< "$JOBS_OK")"; }
m_release_red() { fx "$A/workflows/web-platform-release.yml/runs?branch=main&event=push&status=completed&per_page=1" "{\"workflow_runs\":[$(run_obj 9002 completed failure 5a5a 2026-12-10T09:00:00Z 2026-12-10T09:30:00Z)]}"; }
m_hb_paused() { printf 'name=soleur-bastion-prd id=101 paused=true status=paused period=60 grace=480\n' > "$FX/hb_soleur-bastion-prd"; }
m_revert_red() { fx pr_501 "$(pr_obj 501 OPEN feat-jb1 revert-jb1 bbbb null null "$RED")"; }
m_revert_pending() { fx pr_501 "$(pr_obj 501 OPEN feat-jb1 revert-jb1 bbbb null null "$PENDING")"; }
m_runs_err() { fxrc "$A/workflows/infra-validation.yml/runs?per_page=100"; }
m_log_err() { fxrc "$A/jobs/50003/logs"; }
m_jobs_empty() { fx "$A/runs/1003/jobs?filter=all&per_page=100" ''; }
m_apply_err() { fxrc "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&status=completed&per_page=1"; }
m_apply_none() { fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&status=completed&per_page=1" '{"workflow_runs":[]}'; }
m_no_token() { touch "$FX/no_bs_token"; }
m_hb_err() { echo 1 > "$FX/hb_soleur-bastion-prd.rc"; }
m_hb_garbage() { echo 'something else' > "$FX/hb_soleur-bastion-prd"; }
m_drop_flag() { sed -i "/^--$1\$/,+1d" "$FX/args"; }
m_pr_err() { fxrc "pr_$1"; }
row jb1-merge base_check bad "the latest execution is red (an open episode)" m_reh_open
row jb1-merge weekdays bad "six weekdays" m_reh_6days
row jb1-merge outage_episode bad "the only episode's reds do not log the archive probe failing" m_reh_noarch
row jb1-merge b_pre_1 bad "the SSH stage was skipped" m_ssh_skipped
row jb1-merge b_pre_1 bad "the web-platform release is red" m_release_red
row jb1-merge b_pre_4c bad "the monitor is paused" m_hb_paused
row jb1-merge revert_branch_green bad "a red check" m_revert_red
row jb1-merge revert_branch_green unverified "a pending check" m_revert_pending
for it in base_check weekdays outage_episode; do
  row jb1-merge "$it" unverified "the runs list is unreadable" m_runs_err
  row jb1-merge "$it" unverified "one job log is unreadable" m_log_err
  row jb1-merge "$it" unverified "one run's jobs read is empty" m_jobs_empty
done
row jb1-merge b_pre_1 unverified "the push-apply list is unreadable" m_apply_err
row jb1-merge b_pre_1 unverified "no push-apply run on main" m_apply_none
row jb1-merge b_pre_4c unverified "no Better Stack token in the environment" m_no_token
row jb1-merge b_pre_4c unverified "the status read fails" m_hb_err
row jb1-merge b_pre_4c unverified "the status read prints no status line" m_hb_garbage
row jb1-merge revert_branch_green unverified "--revert-pr missing" m_drop_flag revert-pr
row jb1-merge revert_branch_green unverified "the PR read fails" m_pr_err 501

echo "=== base check boundaries ==="
brow() { # <label> <want base_check> <mutation...>
  local label="$1" want="$2"; shift 2
  fresh jb1-merge; "$@"; act_run jb1-merge
  eq "base_check: $label" "$(res base_check)" "$want"
}
b_n() { reh_reset; series "$1" 12600; reh_flush; }
b_rate() { # <n> <reds>: isolated FAIL reds at every 9th execution, latest green
  local n="$1" r="$2" i k=0 step=6000; reh_reset
  for ((i = 0; i < n; i++)); do if (( k < r && i % 9 == 4 )); then ex $((BASE + i * step)) F; k=$((k + 1)); else ex $((BASE + i * step)) G; fi; done
  reh_flush
}
b_skips() { # 50 executions, 5 isolated SKIP verdicts (a green job conclusion)
  local i; reh_reset; for ((i = 0; i < 50; i++)); do if (( i % 9 == 4 && i < 45 )); then ex $((BASE + i * 12600)) S; else ex $((BASE + i * 12600)) G; fi; done; reh_flush
}
b_noverdict() { local i; reh_reset; for ((i = 0; i < 50; i++)); do if (( i % 9 == 4 && i < 45 )); then ex $((BASE + i * 12600)) N; else ex $((BASE + i * 12600)) G; fi; done; reh_flush; }
b_dup() { # <unique n>: plus a re-listed copy of one job (same run_id, same started_at, another job id)
  reh_reset; series "$1" 12600
  ex "$BASE" G 1001 59999; reh_flush
}
b_prewindow() { reh_reset; series 49 12600; ex "$(ep 2026-12-01T20:00:00Z)" G; reh_flush; }
brow "49 executions is bad" bad b_n 49
brow "50 executions is ok" ok b_n 50
brow "9.9% gate-red (10 of 101) is ok" ok b_rate 101 10
brow "10% gate-red (10 of 100) is bad" bad b_rate 100 10
brow "an episode of exactly 4 h is ok" ok reh_std 14400
brow "an episode of 4 h + 1 s is bad" bad reh_std 14401
brow "an open episode is bad" bad reh_std 10800 A no
brow "SKIP counts as gate-red (5 of 50 is 10%)" bad b_skips
brow "a green job with no verdict line counts as gate-red" bad b_noverdict
brow "a duplicate (run_id, started_at) job counts once (49 + 1 copy is 49)" bad b_dup 49
fresh jb1-merge; b_dup 50; act_run jb1-merge
eq "base_check: 50 + 1 copy counts 50" "$(res base_check)/$(evid base_check | grep -oE 'n=[0-9]+')" "ok/n=50"
brow "an execution started before 2026-12-02T01:41:49Z is not counted (49 + 1 early)" bad b_prewindow
fresh jb1-merge; reh_std 14400; act_run jb1-merge
eq "outage_episode: an archive episode of exactly 4 h qualifies" "$(res outage_episode)" "ok"
fresh jb1-merge; reh_std 14401; act_run jb1-merge
eq "outage_episode: an archive episode of 4 h + 1 s does not" "$(res outage_episode)" "bad"
fresh jb1-merge; reh_std 10800 A no; act_run jb1-merge
eq "outage_episode: an open episode has not ended" "$(res outage_episode)" "bad"

echo "=== weekdays ==="
fresh jb1-merge; reh_reset; series 50 8640; reh_flush; act_run jb1-merge
eq "weekdays: 6 distinct UTC weekdays is bad" "$(res weekdays)/$(evid weekdays | grep -oE 'weekdays=[0-9]+')" "bad/weekdays=134567"
fresh jb1-merge; reh_reset; series 50 12600; reh_flush; act_run jb1-merge
eq "weekdays: 7 distinct UTC weekdays is ok" "$(res weekdays)/$(evid weekdays | grep -oE 'weekdays=[0-9]+')" "ok/weekdays=1234567"

echo "=== jb1-dispatch: each item bad, each item unreadable ==="
m_jb1_open() { fx pr_500 "$(pr_obj 500 OPEN main feat-jb1 "$JB1H" null null "$GREEN")"; }
m_jumpup_mismatch() { fx "$A/jobs/7101/logs" '2026-12-10T08:05:00.0000000Z jump_up attempt=6 reason=hostkey_mismatch holder=web-1'; }
m_jumpup_bastion() { fx "$A/jobs/7101/logs" '2026-12-10T08:05:00.0000000Z jump_up attempt=1 reason=ok holder=bastion'; }
m_no_push_run() { fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50" '{"workflow_runs":[]}'; fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&per_page=50" '{"workflow_runs":[]}'; }
m_push_running() { fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50" "{\"workflow_runs\":[$(run_obj 9101 in_progress null $SQ 2026-12-10T08:00:30Z 2026-12-10T08:40:00Z)]}"; }
m_push_err() { fxrc "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50"; }
m_push_log_err() { fxrc "$A/jobs/7101/logs"; }
m_rev_behind() { fx "repos/$R/compare/$SQ...bbbb" '{"status":"diverged","ahead_by":1,"behind_by":2}'; }
m_rev_base() { fx pr_501 "$(pr_obj 501 OPEN feat-jb1 revert-jb1 bbbb null null "$GREEN")"; }
m_cmp_err() { fxrc "repos/$R/compare/$SQ...bbbb"; }
m_f7_busy() { fx "$A/workflows/jump-dial-probe.yml/runs?status=in_progress&per_page=1" '{"total_count":1,"workflow_runs":[{"id":1}]}'; }
m_f7_err() { fxrc "$A/workflows/apply-web-platform-infra.yml/runs?status=waiting&per_page=1"; }
m_f7_empty() { rm -f "$FX"/root/.github/workflows/*.yml; }
row jb1-dispatch jb1_merged bad "the J-b1 PR is still open" m_jb1_open
row jb1-dispatch post_merge_push_apply bad "the push-apply's up-check reads hostkey_mismatch" m_jumpup_mismatch
row jb1-dispatch post_merge_push_apply bad "the up-check names a holder other than web-1" m_jumpup_bastion
row jb1-dispatch revert_on_main_green bad "the revert is not rebuilt on the squash" m_rev_behind
row jb1-dispatch revert_on_main_green bad "the revert's base is not main" m_rev_base
row jb1-dispatch revert_on_main_green bad "a red check" m_revert_red
row jb1-dispatch b_pre_4c bad "the monitor is paused" m_hb_paused
row jb1-dispatch f7_no_inflight bad "an F7 run is in progress" m_f7_busy
row jb1-dispatch jb1_merged unverified "--jb1-pr missing" m_drop_flag jb1-pr
row jb1-dispatch jb1_merged unverified "the PR read fails" m_pr_err 500
row jb1-dispatch post_merge_push_apply unverified "--jb1-pr missing" m_drop_flag jb1-pr
row jb1-dispatch post_merge_push_apply unverified "no push-apply and no later bridge run yet" m_no_push_run
row jb1-dispatch post_merge_push_apply unverified "the push-apply is still running" m_push_running
row jb1-dispatch post_merge_push_apply unverified "the runs list is unreadable" m_push_err
row jb1-dispatch post_merge_push_apply unverified "the job log is unreadable" m_push_log_err
row jb1-dispatch revert_on_main_green unverified "--revert-pr missing" m_drop_flag revert-pr
row jb1-dispatch revert_on_main_green unverified "the compare read fails" m_cmp_err
row jb1-dispatch b_pre_4c unverified "no Better Stack token" m_no_token
row jb1-dispatch f7_no_inflight unverified "one in-flight read fails" m_f7_err
row jb1-dispatch f7_no_inflight unverified "the derived F7 set is empty" m_f7_empty
fresh jb1-dispatch
fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50" '{"workflow_runs":[]}'
fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&per_page=50" "{\"workflow_runs\":[$(run_obj 9801 completed failure $SQ 2026-12-10T08:30:00Z 2026-12-10T08:35:00Z)]}"
fx "$A/runs/9801/jobs?filter=latest&per_page=100" '{"jobs":[{"id":7801,"name":"probe","conclusion":"failure","steps":[]}]}'
fx "$A/jobs/7801/logs" '2026-12-10T08:31:00.0000000Z jump_up attempt=1 reason=ok holder=web-1 jump_up_stderr=x'
act_run jb1-dispatch
eq "post_merge_push_apply: with no push-apply, the first bridge run after the squash is read (U3)" "$(res post_merge_push_apply)" "ok"

echo "=== jb2-merge: each item bad, each item unreadable ==="
m_jc_closed() { fx pr_601 "$(pr_obj 601 CLOSED feat-jb2 feat-jc eeee null null "$GREEN")"; }
m_jc_unstacked() { fx pr_601 "$(pr_obj 601 OPEN main feat-jc eeee null null "$GREEN")"; }
m_jc_noweb1() { fx "repos/$R/pulls/601/files?per_page=100" '[{"filename":"README.md","patch":"+x"}]'; }
m_jc_files_err() { fxrc "repos/$R/pulls/601/files?per_page=100"; }
m_hb_gd_down() { printf 'name=soleur-git-data-prd id=102 paused=false status=down period=60 grace=480\n' > "$FX/hb_soleur-git-data-prd"; }
m_ufb_zero() { printf 'host=web-1 host_verdict=ZERO_MARKERS_WITH_SESSIONS markers=0\nverdict=ZERO_MARKERS_WITH_SESSIONS exit=1 since=x\n' > "$FX/ufb"; echo 1 > "$FX/ufb.rc"; }
m_ufb_nosess() { printf 'verdict=NO_SESSIONS exit=4 since=x\n' > "$FX/ufb"; echo 4 > "$FX/ufb.rc"; }
m_ufb_unclean() { printf 'verdict=READ_UNCLEAN exit=2 since=x\n' > "$FX/ufb"; echo 2 > "$FX/ufb.rc"; }
m_ufc_hit() { printf '{"dt":"2026-12-10 11:00:00.000000","raw":"{\\"message\\":\\"git-data replication shed\\"}"}\n' > "$FX/bsq_$(bsq_file 'git-data replication shed')"; }
m_ufc_overlay_other() { printf '{"dt":"2026-12-10 11:00:00.000000","raw":"{\\"op\\":\\"clone\\",\\"message\\":\\"ensure-workspace-repo silent fallback\\"}"}\n' > "$FX/bsq_$(bsq_file 'ensure-workspace-repo silent fallback')"; }
m_ufc_overlay_hit() { printf '{"dt":"2026-12-10 11:00:00.000000","raw":"{\\"op\\":\\"git-data-overlay\\",\\"message\\":\\"ensure-workspace-repo silent fallback\\"}"}\n' > "$FX/bsq_$(bsq_file 'ensure-workspace-repo silent fallback')"; }
m_ufc_stale() { local t; t="$(date -u -d "@$((NOW - 600))" '+%Y-%m-%d %H:%M:%S').000000"; printf '{"dt":"%s","raw":"{\\"host_name\\":\\"web-1\\"}"}\n' "$t" > "$FX/bsq_$(bsq_file 'agent_sessions_live=')"; }
m_ufc_control_empty() { : > "$FX/bsq_$(bsq_file 'agent_sessions_live=')"; }
m_ufc_err() { echo 1 > "$FX/bsq_$(bsq_file 'git-data replication refused').rc"; }
m_no_bsq() { touch "$FX/no_bsq"; }
m_ufb_err() { echo 64 > "$FX/ufb.rc"; : > "$FX/ufb"; }
m_13116_merged() { fx graphql_13116 '{"data":{"repository":{"issueOrPullRequest":{"__typename":"Issue","state":"CLOSED","closedByPullRequestsReferences":{"nodes":[{"number":13999,"merged":true}]}}}}}'; }
m_arm_fail() { fx "$A/jobs/7301/logs" '2026-12-08T10:05:00.0000000Z SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=FAIL reason=bastion_refused hops=3 targets=3 ok=0'; }
m_arm_none() { fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&status=completed&per_page=20" "{\"workflow_runs\":[$(run_obj 9302 completed success 5c2 2026-12-09T10:00:00Z 2026-12-09T10:06:00Z)]}"; }
m_jb2_red() { fx pr_600 "$(pr_obj 600 OPEN main feat-jb2 dddd null null "$RED")"; }
m_drift_red() { fx "$A/workflows/scheduled-terraform-drift.yml/runs?status=completed&per_page=1" "{\"workflow_runs\":[$(run_obj 9401 completed failure 5d1 2026-12-10T06:00:00Z 2026-12-10T06:10:00Z)]}"; }
m_drift_issue() { fx "repos/$R/issues?labels=infra-drift&state=open&per_page=10" '[{"number":77}]'; }
m_drift_err() { fxrc "repos/$R/issues?labels=infra-drift&state=open&per_page=10"; }
m_c2_uncalled() { sed -i '/ci_key_rotation_gate/d' "$FX/root/.github/workflows/apply-web-platform-infra.yml"; }
m_c2_absent() { rm -f "$FX/root/tests/scripts/lib/jump-holder-gate.sh"; }
m_tunnel_red() { fx "$A/runs/9001/jobs?filter=latest&per_page=100" "$(jq -c '.jobs[0].steps[0].conclusion = "failure"' <<< "$JOBS_OK")"; }
m_gql_err() { fxrc "graphql_$1"; }
row jb2-merge base_check bad "an open episode" m_reh_open
row jb2-merge weekdays bad "six weekdays" m_reh_6days
row jb2-merge outage_episode bad "no archive-outage episode" m_reh_noarch
row jb2-merge b_pre_1 bad "the SSH stage was skipped" m_ssh_skipped
row jb2-merge b_pre_4c bad "the monitor is paused" m_hb_paused
row jb2-merge rc3 bad "J-c is closed" m_jc_closed
row jb2-merge rc3 bad "J-c is not stacked on J-b2" m_jc_unstacked
row jb2-merge rc3 bad "J-c's diff does not set web-1" m_jc_noweb1
row jb2-merge f7_no_inflight bad "an F7 run is in progress" m_f7_busy
row jb2-merge uf_a_before bad "a git-data monitor is down" m_hb_gd_down
row jb2-merge uf_b_before bad "ZERO_MARKERS_WITH_SESSIONS" m_ufb_zero
row jb2-merge uf_c_before bad "a replication-shed row" m_ufc_hit
row jb2-merge uf_c_before bad "an overlay fallback row with op=git-data-overlay" m_ufc_overlay_hit
row jb2-merge arm_pass bad "the newest rehearsal verdict is FAIL" m_arm_fail
row jb2-merge guard2_green bad "J-b2 has a red check" m_jb2_red
row jb2-merge zero_drift bad "the latest drift run is red" m_drift_red
row jb2-merge zero_drift bad "an open infra-drift issue" m_drift_issue
row jb2-merge c2_refusal_cited bad "the gate is defined but the apply workflow does not call it" m_c2_uncalled
row jb2-merge r12_tunnel_write bad "the tunnel write failed" m_tunnel_red
fresh jb2-merge; m_ufc_overlay_other; act_run jb2-merge
eq "uf_c_before: an overlay fallback row of another op is not counted" "$(res uf_c_before)" "ok"
row jb2-merge base_check unverified "the runs list is unreadable" m_runs_err
row jb2-merge b_pre_1 unverified "the push-apply list is unreadable" m_apply_err
row jb2-merge b_pre_4c unverified "no Better Stack token" m_no_token
row jb2-merge rc3 unverified "--jc-pr missing" m_drop_flag jc-pr
row jb2-merge rc3 unverified "the J-c files read fails" m_jc_files_err
row jb2-merge f7_no_inflight unverified "one in-flight read fails" m_f7_err
row jb2-merge uf_a_before unverified "no Better Stack token" m_no_token
row jb2-merge uf_b_before unverified "--since missing (the owner-attested session start)" m_drop_flag since
row jb2-merge uf_b_before unverified "NO_SESSIONS holds" m_ufb_nosess
row jb2-merge uf_b_before unverified "READ_UNCLEAN holds" m_ufb_unclean
row jb2-merge uf_b_before unverified "the reader fails with no verdict" m_ufb_err
row jb2-merge uf_b_before unverified "no Better Stack query credentials" m_no_bsq
row jb2-merge uf_c_before unverified "no Better Stack query credentials" m_no_bsq
row jb2-merge uf_c_before unverified "the control read is stale" m_ufc_stale
row jb2-merge uf_c_before unverified "the control read is empty" m_ufc_control_empty
row jb2-merge uf_c_before unverified "a phrase read fails" m_ufc_err
row jb2-merge b_pre_4a unverified "a PR closing #13116 merged (its DR-1 call is cited by hand)" m_13116_merged
row jb2-merge b_pre_4a unverified "the read fails" m_gql_err 13116
row jb2-merge c4_12880 unverified "the read fails" m_gql_err 12880
row jb2-merge arm_pass unverified "no rehearsal verdict in the last 7 days" m_arm_none
row jb2-merge guard2_green unverified "--jb2-pr missing" m_drop_flag jb2-pr
row jb2-merge zero_drift unverified "the issue read fails" m_drift_err
row jb2-merge c2_refusal_cited unverified "the gate library is absent" m_c2_absent
row jb2-merge r12_tunnel_write unverified "the push-apply list is unreadable" m_apply_err

echo "=== post-flip: each item bad, each item unreadable ==="
m_during_ssh_skip() { fx "$A/runs/9502/jobs?filter=latest&per_page=100" "$(jq -c '.jobs[0].steps[1].conclusion = "skipped"' <<< "${JOBS_OK//7001/7502}")"; }
m_during_web1() { fx "$A/jobs/7502/logs" '2026-12-10T10:20:00.0000000Z jump_up attempt=1 reason=ok holder=web-1'; }
m_jc_behind() { fx "repos/$R/compare/main...eeee" '{"status":"diverged","ahead_by":1,"behind_by":3}'; }
m_ufd_fail() { fx "$A/jobs/7601/logs" '2026-12-10T10:44:00.0000000Z SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=FAIL targets=4 ok=3'; }
m_ufd_none() { fx "$A/workflows/jump-dial-probe.yml/runs?event=workflow_dispatch&branch=main&status=completed&per_page=20" '{"workflow_runs":[]}'; }
m_hb_gd_err() { echo 1 > "$FX/hb_soleur-git-data-host-prd.rc"; }
m_early() { NOW_SAVE="$NOW"; NOW="$(ep 2026-12-10T11:00:00Z)"; }
m_late() { NOW_SAVE="$NOW"; NOW="$(ep 2026-12-10T14:31:00Z)"; }
m_jb2_err() { fxrc pr_600; }
row post-flip during_read bad "the SSH stage was skipped" m_during_ssh_skip
row post-flip during_read bad "the up-check names web-1" m_during_web1
row post-flip jc_green bad "J-c is behind main" m_jc_behind
row post-flip jc_green bad "J-c's diff does not set web-1" m_jc_noweb1
m_revert_red_jc() { fx pr_601 "$(pr_obj 601 OPEN main feat-jc eeee null null "$RED")"; }
row post-flip jc_green bad "J-c has a red check" m_revert_red_jc
row post-flip-after uf_d bad "UF-d FAIL" m_ufd_fail
row post-flip uf_a_during bad "a git-data monitor is down" m_hb_gd_down
row post-flip-after uf_b_during bad "ZERO_MARKERS_WITH_SESSIONS" m_ufb_zero
row post-flip uf_c_during bad "a replication-shed row" m_ufc_hit
row post-flip-after uf_a_after bad "a git-data monitor is down" m_hb_gd_down
row post-flip-after uf_c_after bad "a replication-shed row" m_ufc_hit
row post-flip-after uf_b_after bad "ZERO_MARKERS_WITH_SESSIONS" m_ufb_zero
row post-flip-after uf_d unverified "--jb2-pr missing" m_drop_flag jb2-pr
row post-flip uf_a_during unverified "the status read fails" m_hb_gd_err
row post-flip uf_c_during unverified "a phrase read fails" m_ufc_err
row post-flip during_read unverified "--jb2-pr missing" m_drop_flag jb2-pr
row post-flip during_read unverified "the J-b2 read fails" m_jb2_err
m_push_running_post() { fx "$A/workflows/apply-web-platform-infra.yml/runs?branch=main&event=push&per_page=50" "{\"workflow_runs\":[$(run_obj 9502 in_progress null 5e3 2026-12-10T10:01:10Z 2026-12-10T10:30:00Z)]}"; }
row post-flip during_read unverified "the push-apply is still running" m_push_running_post
row post-flip jc_green unverified "--jc-pr missing" m_drop_flag jc-pr
row post-flip-after uf_d unverified "no probe run since the flip" m_ufd_none
row post-flip uf_a_during unverified "no Better Stack token" m_no_token
row post-flip-after uf_b_during unverified "NO_SESSIONS holds" m_ufb_nosess
row post-flip uf_c_during unverified "no Better Stack query credentials" m_no_bsq
row post-flip-after uf_a_after unverified "UF-d not PASS yet" m_ufd_none
row post-flip-after uf_b_after unverified "UF-d not PASS yet" m_ufd_none
row post-flip-after uf_c_after unverified "UF-d not PASS yet" m_ufd_none
row post-flip-after uf_a_after unverified "earlier than during PASS + 60 min" m_early
NOW="${NOW_SAVE:-$NOW}"
row post-flip-after uf_c_after unverified "later than during PASS + 4 h (not taken in time)" m_late
NOW="${NOW_SAVE:-$NOW}"

echo "=== later-act: each item bad, each item unreadable ==="
m_jlog_stale() { printf 'SOLEUR_JUMP_LOG_VERDICT outcome=not-flowing reason=stale events=0 holes=0 gaps=0 refused=0 rows=3 since=1 until=2\n' > "$FX/jlog"; echo 2 > "$FX/jlog.rc"; }
m_jlog_noverdict() { printf 'SOLEUR_JUMP_LOG_VERDICT outcome=no-verdict reason=query-failed\n' > "$FX/jlog"; echo 3 > "$FX/jlog.rc"; }
m_keeper_red() { fx "$A/workflows/jump-drain-keeper.yml/runs?status=completed&per_page=1" "{\"workflow_runs\":[$(run_obj 9701 completed failure 5f1 2026-12-10T11:00:00Z 2026-12-10T11:02:00Z)]}"; }
m_keeper_absent() { rm -f "$FX/root/.github/workflows/jump-drain-keeper.yml"; }
m_keeper_err() { fxrc "$A/workflows/jump-drain-keeper.yml/runs?status=completed&per_page=1"; }
m_r11_red() { fx "$A/workflows/validate-vector-config.yml/runs?branch=main&status=completed&per_page=1" "{\"workflow_runs\":[$(run_obj 9702 completed failure 5f1 2026-12-10T11:00:00Z 2026-12-10T11:05:00Z)]}"; }
m_r11_absent() { printf 'echo "JUMP"\n' > "$FX/root/apps/web-platform/infra/bastion.test.sh"; }
m_jc_err() { fxrc pr_601; }
row later-act jc_green bad "J-c is behind main" m_jc_behind
row later-act jlog_flowing bad "J-log is stale" m_jlog_stale
row later-act b_pre_4c bad "the monitor is paused" m_hb_paused
row later-act r12_tunnel_write bad "the tunnel write failed" m_tunnel_red
row later-act keeper_green bad "the keeper's latest run is red" m_keeper_red
row later-act r11_lock_row bad "the row's workflow is red on main" m_r11_red
row later-act jc_green unverified "the J-c read fails" m_jc_err
row later-act jlog_flowing unverified "the reader returns no verdict" m_jlog_noverdict
row later-act jlog_flowing unverified "no Better Stack query credentials" m_no_bsq
row later-act b_pre_4c unverified "no Better Stack token" m_no_token
row later-act r12_tunnel_write unverified "no push-apply run on main" m_apply_none
row later-act keeper_green unverified "the keeper workflow does not exist yet" m_keeper_absent
row later-act keeper_green unverified "the keeper runs read fails" m_keeper_err
row later-act r11_lock_row unverified "the R11 freeze row does not exist yet" m_r11_absent

echo "=== the revert's patch-id (git patch-id --stable) ==="
m_rev_same() { fx prdiff_501 "$FWD_DIFF"; }
m_rev_other() { fx prdiff_501 "${REV_DIFF/+keep/+kept}"; }
m_prdiff_err() { fxrc "prdiff_$1"; }
m_mb_err() { fxrc "repos/$R/compare/main...$JB1H"; }
m_no_clone() { rm -rf "$FX/root/.git"; }
m_witness_off() { fx prdiff_500 "${FWD_DIFF/+n2/+n3}"; }
row jb1-merge revert_branch_green bad "the revert's diff is J-b1's own diff, not its inverse" m_rev_same
row jb1-merge revert_branch_green bad "the revert's diff differs by one line" m_rev_other
row jb1-merge revert_branch_green unverified "the revert's diff read fails" m_prdiff_err 501
row jb1-merge revert_branch_green unverified "J-b1's diff read fails" m_prdiff_err 500
row jb1-merge revert_branch_green unverified "the merge base read fails" m_mb_err
row jb1-merge revert_branch_green unverified "the commits are not in the local clone" m_no_clone
row jb1-merge revert_branch_green unverified "the local pair does not reproduce J-b1's PR diff" m_witness_off
row jb1-merge revert_branch_green unverified "--jb1-pr missing (no diff to invert)" m_drop_flag jb1-pr
row jb1-dispatch revert_on_main_green bad "the revert's diff is not git revert of the squash" m_rev_other
ok "jb1-dispatch: a patch-id mismatch names the context false STOP (rebuild the revert on main)" "$(evid revert_on_main_green | grep -q 'rebuild the revert on main'; echo $?)"
row jb1-dispatch revert_on_main_green bad "the revert's diff is J-b1's own diff" m_rev_same
row jb1-dispatch revert_on_main_green unverified "the squash is not in the local clone" m_no_clone
row jb1-dispatch revert_on_main_green unverified "the revert's diff read fails" m_prdiff_err 501
fresh jb1-merge; fx pr_500 "$(pr_obj 500 MERGED main feat-jb1 "$JB1H" "$MERGED_AT" "$SQ" "$GREEN")"; fxrc prdiff_500; fxrc "repos/$R/compare/main...$JB1H"; act_run jb1-merge
eq "jb1-merge: once J-b1 is merged the squash is reverted (no PR diff or merge base read)" "$(res revert_branch_green)" "ok"
fresh jb1-merge; act_run jb1-merge
ok "jb1-merge: the evidence names the patch-id" "$(evid revert_branch_green | grep -qE 'patch_id=[0-9a-f]{12}'; echo $?)"

echo "=== staleness_tuple and dr2 (jb-evidence.md JB_ARM_RUN lines) ==="
m_ev_missing() { rm -f "$(EVID)"; }
m_ev_nolines() { printf '# J-b evidence\nnothing recorded yet\n' > "$(EVID)"; }
m_ev_old_grammar() { arm_line 9312 2026-12-08T10:10:00Z 2026-12-08T10:12:00Z FAIL | sed 's/ git_data_fp=.*//' >> "$(EVID)"; }
m_ev_short_fp() { arm_line 9312 2026-12-08T10:10:00Z 2026-12-08T10:12:00Z FAIL 4242 "$BOOT" "$GDFP" "${CIFP%?}" >> "$(EVID)"; }
m_ev_swapped() { arm_line 9312 2026-12-08T10:10:00Z 2026-12-08T10:12:00Z FAIL | sed -E 's/ (git_data_fp=[^ ]+) (ci_ssh_fp=[^ ]+)$/ \2 \1/' >> "$(EVID)"; }
m_probe_none() { fx "$A/workflows/jump-dial-probe.yml/runs?branch=main&status=success&per_page=1" '{"workflow_runs":[]}'; }
m_probe_err() { fxrc "$A/workflows/jump-dial-probe.yml/runs?branch=main&status=success&per_page=1"; }
m_probe_log_err() { fxrc runlog_9321; }
m_probe_log_noline() { fx runlog_9321 "probe	Read the git-data host-key pin (pin_only)	2026-12-09T10:01:00.0000000Z ::error title=jump-dial-probe::verdict=git_data_host_key_unavailable"; }
m_gd_moved() { fx runlog_9321 "${PROBE_LOG/GitDataHostKeyPin/GitDataHostKeyNew}"; }
m_no_pass_accept() { local k; k="$FX/jlog_$(printf '%s' 2026-12-08T08:59:00Z | tr -c '0-9' '_')"; grep -v 'T10:02:00Z' "$k" > "$k.t"; mv "$k.t" "$k"; }
m_ci_other() { local k; k="$FX/jlog_$(printf '%s' 2026-12-08T08:59:00Z | tr -c '0-9' '_')"; sed -i "/T10:02:00Z/s/key_fp=[^ ]*/key_fp=SHA256:AnotherCiKeyFixtureAnotherCiKeyFixtureAnoth/" "$k"; }
m_ci_recorded_other() { { arm_line 9301 2026-12-08T09:00:00Z 2026-12-08T09:06:00Z FAIL; arm_line 9311 2026-12-08T10:00:00Z 2026-12-08T10:06:00Z PASS 4242 "$BOOT" "$GDFP" SHA256:AnotherCiKeyFixtureAnotherCiKeyFixtureAnoth; } > "$(EVID)"; }
m_ev_malformed() { printf 'JB_ARM_RUN v=1 run_id=9311 started_at=2026-12-08T10:00:00Z verdict=PASS\n' >> "$(EVID)"; }
m_ev_failonly() { { arm_line 9301 2026-12-08T09:00:00Z 2026-12-08T09:06:00Z FAIL; } > "$(EVID)"; }
m_ev_old() { { arm_line 9311 2026-12-03T10:00:00Z 2026-12-03T10:06:00Z PASS; } > "$(EVID)"; jlog_for 2026-12-03T09:59:00Z "$(cat "$FX/jlog_$(printf '%s' 2026-12-08T08:59:00Z | tr -c '0-9' '_')")" 4; }
m_lock_moved() { printf 'jump_targets 10.0.1.12 10.0.1.13 10.0.1.14\n' >> "$FX/root/apps/web-platform/infra/bastion-jump-inputs.lock"; }
m_pin_moved() { printf 'ssh-ed25519 AAAAC3NzaAnotherFixtureKeyNotReal\n' > "$FX/root/apps/web-platform/infra/bastion-ssh-host-key.pub"; }
m_w2_moved() { printf 'ecdsa-sha2-nistp256 AAAAE2VjAnotherWeb2KeyNotReal\n' > "$FX/root/apps/web-platform/infra/web-2-ssh-host-key.pub"; }
m_replaced() { { arm_line 9301 2026-12-08T09:00:00Z 2026-12-08T09:06:00Z FAIL 4141; arm_line 9311 2026-12-08T10:00:00Z 2026-12-08T10:06:00Z PASS 4141; } > "$(EVID)"; }
m_reboot() { { arm_line 9301 2026-12-08T09:00:00Z 2026-12-08T09:06:00Z FAIL 4242 ffffffffffffffffffffffffffffffff; arm_line 9311 2026-12-08T10:00:00Z 2026-12-08T10:06:00Z PASS 4242 ffffffffffffffffffffffffffffffff; } > "$(EVID)"; }
m_no_ready() { fx "$A/workflows/apply-web-platform-infra.yml/runs?event=workflow_dispatch&status=completed&per_page=30" "{\"workflow_runs\":[$(run_obj 9902 completed success 5r2 2026-12-07T12:00:00Z 2026-12-07T12:10:00Z)]}"; }
m_ready_err() { fxrc "$A/workflows/apply-web-platform-infra.yml/runs?event=workflow_dispatch&status=completed&per_page=30"; }
m_ready_log_err() { fxrc "$A/jobs/7901/logs"; }
m_no_start() { jlog_for 2026-12-07T09:00:00Z 'SOLEUR_JUMP_LOG_VERDICT outcome=no-jump-use reason=none events=0 holes=0 gaps=0 refused=0 rows=40 since=1 until=2' 0; }
m_event_outside() { jlog_for 2026-12-08T08:59:00Z "EVENT 2026-12-08T09:03:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=1 event=accept src=10.0.1.11 key_fp=SHA256:FixtureFingerprintFixtureFingerprintFixture pid=7
EVENT 2026-12-08T11:30:00Z SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=3 event=accept src=10.0.1.11 key_fp=SHA256:FixtureFingerprintFixtureFingerprintFixture pid=9
SOLEUR_JUMP_LOG_VERDICT outcome=jump-use reason=none events=2 holes=0 gaps=0 refused=0 rows=90 since=1 until=2" 4; }
m_no_use() { jlog_for 2026-12-08T08:59:00Z 'SOLEUR_JUMP_LOG_VERDICT outcome=no-jump-use reason=none events=0 holes=0 gaps=0 refused=0 rows=90 since=1 until=2' 0; }
m_log_gap() { jlog_for 2026-12-08T08:59:00Z 'SOLEUR_JUMP_LOG_VERDICT outcome=jump-use reason=gap events=2 holes=0 gaps=1 refused=0 rows=90 since=1 until=2' 2; }
m_arm_recent() { NOW_SAVE="$NOW"; NOW="$(ep 2026-12-08T10:30:00Z)"; }
row jb2-merge staleness_tuple unverified "jb-evidence.md does not exist" m_ev_missing
row jb2-merge staleness_tuple unverified "no JB_ARM_RUN line" m_ev_nolines
row jb2-merge staleness_tuple unverified "a malformed JB_ARM_RUN line" m_ev_malformed
row jb2-merge staleness_tuple unverified "a line in the old grammar (no git_data_fp, ci_ssh_fp)" m_ev_old_grammar
row jb2-merge staleness_tuple unverified "a ci_ssh_fp of 42 characters" m_ev_short_fp
row jb2-merge staleness_tuple unverified "the fields out of order" m_ev_swapped
row jb2-merge staleness_tuple unverified "no successful jump-dial-probe run on main" m_probe_none
row jb2-merge staleness_tuple unverified "the probe runs read fails" m_probe_err
row jb2-merge staleness_tuple unverified "the probe log read fails" m_probe_log_err
row jb2-merge staleness_tuple unverified "the probe log has no git_data_pin line" m_probe_log_noline
row jb2-merge staleness_tuple bad "the git-data pin changed since the arm run" m_gd_moved
fresh jb2-merge; act_run jb2-merge
ok "staleness_tuple: the ok evidence says a ci_ssh rotation is refused at apply by C2 (ci_key_rotation_gate)" "$(evid staleness_tuple | grep -q 'C2 ci_key_rotation_gate'; echo $?)"
ok "staleness_tuple: the probe log is read with gh run view --log" "$(grep -qx 'run view 9321 --repo jikig-ai/soleur --log' "$FX/calls"; echo $?)"
row jb2-merge staleness_tuple unverified "no Better Stack query credentials (the live boot_id is a J-log read)" m_no_bsq
row jb2-merge staleness_tuple unverified "no READY replace run found" m_no_ready
row jb2-merge staleness_tuple unverified "the runs read fails" m_ready_err
row jb2-merge staleness_tuple unverified "the READY job log is unreadable" m_ready_log_err
row jb2-merge staleness_tuple unverified "no start line for the boot in J-log" m_no_start
row jb2-merge staleness_tuple bad "only a FAIL arm run is recorded" m_ev_failonly
row jb2-merge staleness_tuple bad "the newest PASS is over 7 days old" m_ev_old
row jb2-merge staleness_tuple bad "the lock changed since the arm run" m_lock_moved
row jb2-merge staleness_tuple bad "the bastion pin changed" m_pin_moved
row jb2-merge staleness_tuple bad "the web-2 pin changed" m_w2_moved
row jb2-merge staleness_tuple bad "the bastion was replaced since (server id)" m_replaced
row jb2-merge staleness_tuple bad "the bastion rebooted since (boot_id)" m_reboot
row jb2-merge dr2 unverified "jb-evidence.md does not exist" m_ev_missing
row jb2-merge dr2 unverified "a malformed JB_ARM_RUN line" m_ev_malformed
row jb2-merge dr2 unverified "a line in the old grammar (no git_data_fp, ci_ssh_fp)" m_ev_old_grammar
row jb2-merge dr2 unverified "no accept line inside the newest PASS window" m_no_pass_accept
row jb2-merge dr2 bad "an accept in the PASS window carries another key_fp than ci_ssh_fp" m_ci_other
row jb2-merge dr2 bad "the recorded ci_ssh_fp is not the key the arm run used" m_ci_recorded_other
row jb2-merge dr2 unverified "no Better Stack query credentials" m_no_bsq
row jb2-merge dr2 unverified "no READY replace run found" m_no_ready
row jb2-merge dr2 unverified "the J-log read is not covered (reason=gap)" m_log_gap
row jb2-merge dr2 unverified "the read is under one alive interval after the last arm run" m_arm_recent
NOW="${NOW_SAVE:-$NOW}"
row jb2-merge dr2 bad "the READY server is not the tuple's" m_replaced
row jb2-merge dr2 bad "the READY boot is not the tuple's" m_reboot
row jb2-merge dr2 bad "a jump event outside every recorded arm window" m_event_outside
row jb2-merge dr2 bad "J-log shows no jump use over the arm windows" m_no_use
row jb2-merge dr2 bad "the monitor is paused" m_hb_paused
fresh jb2-merge; act_run jb2-merge
ok "dr2: the boot read is --since the READY run's start, the arm read --since the first arm run less 60 s" "$(grep -qx 2026-12-07T09:00:00Z "$FX/jlog_calls" && grep -qx 2026-12-08T08:59:00Z "$FX/jlog_calls"; echo $?)"

echo "=== fail closed: a failing source never reads ok ==="
for act in jb1-merge jb1-dispatch jb2-merge post-flip post-flip-after later-act; do
  fresh "$act"; touch "$FX/fail_all" "$FX/no_bs_token" "$FX/no_bsq"; act_run "$act"
  # c2_refusal_cited reads repo files only; it has no external source to fail.
  oks="$(grep 'result=ok ' <<< "$OUT" | grep -v ' item=c2_refusal_cited ' | sed 's/.* item=\([a-z0-9_]*\) .*/\1/' | tr '\n' ' ')"
  eq "$act: with every gh read failing and no Better Stack credentials, no item reads ok" "$oks" ""
  eq "$act: ... and the verdict is STOP" "$(verdict)/$RC" "STOP/1"
  ok "$act: ... and every line still matches the grammar" "$(grammar_ok; echo $?)"
done
fresh jb1-merge; for f in "$FX"/api/*; do : > "$f"; done; act_run jb1-merge
eq "jb1-merge: every gh read returning nothing gives no ok from a gh-read item" "$(grep 'result=ok ' <<< "$OUT" | grep -v -e ' item=b_pre_4c ' | wc -l | tr -d ' ')/$(verdict)" "0/STOP"

echo "=== usage ==="
FX="$WORK/fx.usage"; rm -rf "$FX"; mkdir -p "$FX/api"; mk_root "$FX/root"
run_sut --act jb3-merge; eq "an unknown act is a usage error (exit 2), nothing printed" "$RC/$OUT" "2/"
run_sut; eq "no --act is a usage error" "$RC" "2"
run_sut --act jb1-merge --bogus 1; eq "an unknown flag is a usage error" "$RC" "2"
run_sut --act jb1-merge --revert-pr 'x;y'; eq "a non-numeric PR number is a usage error" "$RC" "2"
run_sut --act jb2-merge --since 'yesterday'; eq "a --since that is not ISO-Z is a usage error" "$RC" "2"
ok "the act names are exactly the six" "$([[ "$(sed -n 's/^ACTS_RE=.\^(\(.*\))\$.$/\1/p' "$SUT")" == "$ACTS" ]]; echo $?)"
ok "the seams sit behind JFP_TEST=1" "$([[ "$(grep -c 'JFP_TEST:-' "$SUT")" == 1 ]]; echo $?)"
FX="$WORK/fx.seam"; rm -rf "$FX"; mkdir -p "$FX/api"; : > "$FX/calls"
out="$(env -i PATH="$STUB:/usr/bin:/bin" HOME="$WORK" JFP_ROOT="$FX/root" JFP_FX="$FX" "$BASH" "$SUT" --print-f7 2>/dev/null)"
eq "without JFP_TEST=1, JFP_ROOT is ignored (the real workflows are read)" "$(wc -l <<< "$out" | tr -d ' ')" "12"

echo "=== F7: derived from .github/workflows (plan U4) ==="
F7_WANT="apply-deploy-pipeline-fix apply-web-platform-infra cf-lb-overlay git-data-cutover inngest-key-rotate inngest-provision-rehearsal jump-dial-probe key-rotate scheduled-terraform-drift web-platform-release workspaces-luks-cutover workspaces-luks-verify "
pin12() { [[ "$(grep -c . <<< "$1")" == 12 && "$(tr '\n' ' ' <<< "$1")" == "$F7_WANT" ]]; }
f7() { env -i PATH=/usr/bin:/bin HOME="$WORK" "$BASH" "$SUT" --print-f7 "$@" 2> "$WORK/f7.err"; }
REAL="$(f7)"; RC=$?
eq "--print-f7 over the real repo exits 0" "$RC" "0"
eq "--print-f7 over the real repo prints the 12 members, sorted" "$(tr '\n' ' ' <<< "$REAL")" "$F7_WANT"
eq "the F7 count is pinned at 12" "$(grep -c . <<< "$REAL")" "12"
ok "the pin row is green over the real repo" "$(pin12 "$REAL"; echo $?)"
SBX="$WORK/wf"; rm -rf "$SBX"; mkdir -p "$SBX"; assert_fixture_dir "$SBX"; cp -a "$REPO_ROOT/.github/workflows/." "$SBX/"
eq "(control) the sandbox copy derives the same 12" "$(f7 --workflows-dir "$SBX" | tr '\n' ' ')" "$F7_WANT"
cat > "$SBX/zz-swap-sharer.yml" <<'Y'
name: fixture swap sharer
on:
  workflow_dispatch:
jobs:
  s:
    runs-on: ubuntu-24.04
    concurrency:
      group: web-1-swap
    steps:
      - run: echo shares the swap group only
Y
OUT13="$(f7 --workflows-dir "$SBX")"
eq "(a) a new workflow that only shares concurrency.group web-1-swap is counted (13)" "$(grep -c . <<< "$OUT13")/$(grep -cx zz-swap-sharer <<< "$OUT13")" "13/1"
ok "(a) ... and the pin row goes red" "$(! pin12 "$OUT13"; echo $?)"
rm -f "$SBX/zz-swap-sharer.yml"
cat > "$SBX/zz-callee.yml" <<'Y'
name: fixture callee
on:
  workflow_call:
jobs:
  c:
    runs-on: ubuntu-24.04
    steps:
      - uses: ./.github/actions/cf-tunnel-ssh-bridge
Y
cat > "$SBX/zz-caller.yml" <<'Y'
name: fixture caller
on:
  workflow_dispatch:
jobs:
  call:
    uses: ./.github/workflows/zz-callee.yml
Y
OUTC="$(f7 --workflows-dir "$SBX")"
eq "(b) a workflow_call-only bridge user maps to its caller, not itself" "$(grep -cx zz-caller <<< "$OUTC")/$(grep -cx zz-callee <<< "$OUTC")/$(grep -c . <<< "$OUTC")" "1/0/13"
rm -f "$SBX/zz-callee.yml" "$SBX/zz-caller.yml"
eq "(c) infra-validation stays out over the real file" "$(f7 --workflows-dir "$SBX" | grep -cx infra-validation)" "0"
python3 -I - "$SBX/infra-validation.yml" <<'PY'
import sys, yaml
p = sys.argv[1]; d = yaml.safe_load(open(p))
for name, job in d["jobs"].items():
    m = (job.get("strategy") or {}).get("matrix")
    if isinstance(m, dict) and "directory" in m: m["directory"] = ["apps/web-platform/infra"]
yaml.safe_dump(d, open(p, "w"), sort_keys=False)
PY
ok "(c) the mutation landed (a static apps/web-platform/infra matrix in infra-validation)" "$(grep -q -- '- apps/web-platform/infra$' "$SBX/infra-validation.yml"; echo $?)"
eq "(c) infra-validation stays out with a static root matrix (its plan is -refresh=false, its init -backend=false on push)" "$(f7 --workflows-dir "$SBX" | grep -cx infra-validation)" "0"
cat > "$SBX/zz-real-plan.yml" <<'Y'
name: fixture real plan
on:
  workflow_dispatch:
jobs:
  p:
    runs-on: ubuntu-24.04
    steps:
      - run: terraform init -input=false
        working-directory: apps/web-platform/infra
      - run: terraform plan -input=false -out=tfplan
        working-directory: apps/web-platform/infra
Y
eq "(c, control) a real-backend plan at the root is counted" "$(f7 --workflows-dir "$SBX" | grep -cx zz-real-plan)" "1"
cat > "$SBX/zz-sub-plan.yml" <<'Y'
name: fixture sub-root plan
on:
  workflow_dispatch:
jobs:
  p:
    runs-on: ubuntu-24.04
    steps:
      - run: terraform plan -input=false
        working-directory: apps/web-platform/infra/sentry
Y
eq "(c, control) a plan at a sub-root is not" "$(f7 --workflows-dir "$SBX" | grep -cx zz-sub-plan)" "0"
EMPTY="$WORK/wf-empty"; mkdir -p "$EMPTY"
OUT0="$(f7 --workflows-dir "$EMPTY")"; RC=$?
eq "(d) an empty workflows dir derives 0 members" "$RC/$(grep -c . <<< "$OUT0")" "0/0"
ok "(d) ... and the pin row goes red (anti-vacuity)" "$(! pin12 "$OUT0"; echo $?)"
f7 --workflows-dir "$WORK/does-not-exist" > /dev/null; RC=$?
ok "a missing workflows dir fails (non-zero), never an empty set" "$([[ "$RC" -ne 0 ]]; echo $?)"
printf 'on: [push\n' > "$EMPTY/broken.yml"
f7 --workflows-dir "$EMPTY" > /dev/null; RC=$?
ok "an unparseable workflow fails the derivation (non-zero)" "$([[ "$RC" -ne 0 ]]; echo $?)"

echo
MIN_CASES=291
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'jump-flip-preflight: FAIL (only %d assertions; floor %d)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then printf 'jump-flip-preflight: FAIL (accounting)\n' >&2; exit 1; fi
if [[ "$fails" -gt 0 ]]; then printf 'jump-flip-preflight: FAIL (%d of %d failed)\n' "$fails" "$cases" >&2; exit 1; fi
printf '%d assertions passed\njump-flip-preflight: PASS\n' "$cases"
