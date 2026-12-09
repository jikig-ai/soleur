#!/usr/bin/env bash
# Follow-through probe for WORKSPACE_TREE_ORPHAN_SWEEP_REAP activation on production (#13388, Ref #13821).
#
# Why this exists (wg-pm-class-followthrough-for-operator-dogfood): PR #13821 adds the
# process.env.WORKSPACE_TREE_ORPHAN_SWEEP_REAP read in apps/web-platform/server/workspace-tree-orphan-sweep.ts
# defaulting to false (mode=report_only) without setting WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true in Doppler
# soleur/prd yet. Production activation stays operator-authorized on #13388.
#
# Queries Better Stack Logs (read-only, no SSH) for the latest `workspace_tree_orphan_sweep` stdout line
# per (host in {web-1, web-2}) x (root in {workspaces, worktree}), strictly filtered to real web-platform
# Docker journald stdout rows (CONTAINER_NAME=soleur-web-platform, _SYSTEMD_UNIT=docker.service, PRIORITY=6).
#
# Exit semantics (scripts/sweep-followthroughs.sh):
#   0  = PASS              All 4 (web-1|web-2) x (workspaces|worktree) pairs report mode=reap,
#                          root_proof=ok, paused=0, owner_gone=0, reap_failed=0, errors=0
#   1  = FAIL              Any mode=reap pair reports errors>0, reap_failed>0, root_proof=unverified,
#                          or paused=1
#   2  = NOT YET           At least one pair is in mode=reap (with errors=0, reap_failed=0,
#                          root_proof=ok, paused=0) while awaiting all 4 pairs or next pass owner_gone=0
#   3  = CANNOT ESTABLISH  Missing Better Stack creds, query failure, malformed JSON, or zero web rows
#   5  = ACTION REQUIRED   All observed web-container rows are still in mode=report_only (awaiting
#                          operator-authorized Doppler flip WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true + redeploy)
#   78 = REFUSED           xtrace enabled while Better Stack credentials are set (#7797)
#
# CREDENTIAL POSTURE: BETTERSTACK_QUERY_HOST, BETTERSTACK_QUERY_USERNAME, BETTERSTACK_QUERY_PASSWORD
# (already bound in .github/workflows/scheduled-followthrough-sweeper.yml and Doppler soleur/prd_terraform).
# Zero Doppler write credentials, zero Sentry credentials, zero SSH.
#
# RETIREMENT: Once #13388 is closed (WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true live on web-1 and web-2,
# owner_gone=0 verified, and CLO Step 3 destruction note recorded), close the dedicated follow-through
# tracker and remove its `follow-through` label, delete this file and
# scripts/followthroughs/orphan-sweep-reap-13388.test.sh, remove its ALLOW entry from
# scripts/lint-betterstack-emitter-read.sh, remove the run_suite line from scripts/test-all.sh,
# regenerate scripts/suite-shard-legs.tsv and scripts/suite-durations.tsv via
# `python3 scripts/regenerate-shard-manifest.py --incremental --write`, remove the probe reference from
# knowledge-base/engineering/operations/runbooks/workspace-tree-erasure-reconciler.md, and re-census with
# `git grep orphan-sweep-reap-13388`.

set -uo pipefail

# REFUSE TO RUN UNDER XTRACE (#7797) — must sit directly below `set` (Rule A).
case "$-" in
  *x*)
    if [[ -n "${BETTERSTACK_QUERY_PASSWORD:+x}" || -n "${BETTERSTACK_QUERY_USERNAME:+x}" ]]; then
      printf '[FATAL] refusing to run under xtrace: probe holds Better Stack credentials (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

raw_out=""
err_out=""
# shellcheck disable=SC2329  # invoked via EXIT trap
_on_exit() {
  local rc=$?
  [[ -n "${raw_out:-}" ]] && rm -f "$raw_out"
  [[ -n "${err_out:-}" ]] && rm -f "$err_out"
  case "$rc" in
    0|1|2|3|5|78) ;;
    *) echo "CANNOT ESTABLISH: unexpected exit status $rc"; exit 3 ;;
  esac
}
trap _on_exit EXIT

cannot() {
  echo "CANNOT ESTABLISH: $1"
  exit 3
}

[[ -n "${BETTERSTACK_QUERY_HOST:-}" ]] || cannot "BETTERSTACK_QUERY_HOST is not set"
[[ -n "${BETTERSTACK_QUERY_USERNAME:-}" ]] || cannot "BETTERSTACK_QUERY_USERNAME is not set"
[[ -n "${BETTERSTACK_QUERY_PASSWORD:-}" ]] || cannot "BETTERSTACK_QUERY_PASSWORD is not set"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" || cannot "could not resolve repo root"
QUERY_SH="${BETTERSTACK_QUERY_SH:-${REPO_ROOT}/scripts/betterstack-query.sh}"
[[ -r "$QUERY_SH" ]] || cannot "betterstack query helper is missing: ${QUERY_SH}"

raw_out="$(mktemp)" || cannot "failed to allocate temp output file"
err_out="$(mktemp)" || cannot "failed to allocate temp stderr file"

query_rc=0
timeout 60 bash "$QUERY_SH" --since 24h --grep 'workspace_tree_orphan_sweep host=' --limit 400 \
  >"$raw_out" 2>"$err_out" || query_rc=$?
(( query_rc == 0 )) || cannot "betterstack query failed (rc=${query_rc})"

# Parse JSONL rows, strictly filtering to real web-platform Docker stdout rows (spoof-resistant).
# Note: Vector may concatenate multiple stdout lines into one journald message (with or without newline),
# so split lines starting with `workspace_tree_orphan_sweep ` on `\n` and directly after `hash_prefixes=...`,
# and parse strictly whitespace-delimited tokens up to `hash_prefixes=` (first-key-wins).
EXPECTED_HOSTS="${ORPHAN_SWEEP_EXPECTED_HOSTS:-web-1,web-2}"
verdict_json=""
jq_rc=0
verdict_json="$(jq -sR --arg hosts "$EXPECTED_HOSTS" '
  ($hosts | split(",") | map(select(length > 0))) as $expected_hosts
  | ($expected_hosts | map(. + ":workspaces", . + ":worktree") | sort) as $expected_keys
  | def parse_sweep_lines(msg):
    [
      (msg | gsub("\r"; "\n") | split("\n")[])
      | select(startswith("workspace_tree_orphan_sweep "))
      | (split("workspace_tree_orphan_sweep ")[1:]) as $parts
      | reduce range(0; $parts | length) as $idx ({ ok: true, out: [] };
          if .ok and ($idx == 0 or ($parts[$idx - 1] | test("^([a-z_]+=[^[:space:]]* )+hash_prefixes=([0-9a-f,]*|pepper_unset)$"))) then
            .out += [$parts[$idx]]
          else
            .ok = false
          end
        )
      | .out[]
      | (split(" ")) as $toks
      | reduce $toks[] as $tok ({ obj: {}, done: false };
          if .done then .
          elif ($tok | test("^[a-z_]+=[^[:space:]]*$")) then
            ($tok | index("=")) as $eq
            | ($tok[:$eq]) as $k
            | ($tok[$eq+1:]) as $v
            | .obj = (if (.obj | has($k)) then .obj else (.obj + { ($k): $v }) end)
            | if $k == "hash_prefixes" then .done = true else . end
          else
            .done = true
          end
        )
      | .obj
    ];

  (split("\n") | map(select(length > 0))) as $lines
  | reduce $lines[] as $line ({ bad: 0, total: 0, rows: [] };
      (try ($line | fromjson) catch "__BAD__") as $obj
      | if $obj == "__BAD__" or ($obj | type) != "object" then
          .bad += 1
        else
          .total += 1
          | (try (($obj.raw // "") | fromjson) catch null) as $r
          | if ($r | type) == "object"
               and $r.CONTAINER_NAME == "soleur-web-platform"
               and $r._SYSTEMD_UNIT == "docker.service"
               and ($r.PRIORITY | tostring) == "6"
               and (($r.message // "") | type) == "string" then
              .rows += [
                parse_sweep_lines($r.message)[]
                | select((.host as $h | $expected_hosts | index($h) != null) and (.root == "workspaces" or .root == "worktree"))
                | . + { dt: (($obj.dt // $r.timestamp // "") | tostring) }
              ]
            else . end
        end
    )
  | if .bad > 0 then
      { status: "malformed", bad: .bad }
    elif (.rows | length) == 0 then
      { status: "empty", total: .total }
    else
      (reduce (.rows | sort_by(.dt))[] as $item ({};
        .[$item.host + ":" + $item.root] = $item
      )) as $latest
      | ($latest | to_entries | map(.value)) as $vals
      | ($vals | map(select(.mode != "reap" and .mode != "report_only"))) as $unknown_mode
      | ($vals | map(select(.mode == "reap"))) as $reap_vals
      | ($vals | map(select(.mode == "report_only"))) as $ro_vals
      | ($reap_vals | map(select(
          ((.errors // "1") | tonumber? // 1) != 0
          or ((.reap_failed // "1") | tonumber? // 1) != 0
          or (.root_proof // "") != "ok"
          or (.paused // "1") != "0"
        ))) as $reap_bad
      | ($reap_vals | map(select(
          ((.errors // "1") | tonumber? // 1) == 0
          and ((.reap_failed // "1") | tonumber? // 1) == 0
          and (.root_proof // "") == "ok"
          and (.paused // "1") == "0"
          and ((.owner_gone // "1") | tonumber? // 1) == 0
        ))) as $reap_clean
      | if ($unknown_mode | length) > 0 then
          {
            status: "unknown_mode",
            unknown_mode: ($unknown_mode | map("\(.host):\(.root)(mode=\(.mode // "missing"))"))
          }
        else
          {
            status: "ok",
            pairs_seen: ($vals | length),
            reap_pairs: ($reap_vals | length),
            report_only_pairs: ($ro_vals | length),
            reap_bad: ($reap_bad | map("\(.host):\(.root)(errors=\(.errors // "?"),reap_failed=\(.reap_failed // "?"),root_proof=\(.root_proof // "?"),paused=\(.paused // "?"),reason=\(.reason // "none"))")),
            reap_clean_keys: ($reap_clean | map("\(.host):\(.root)") | sort),
            expected_clean_keys: $expected_keys,
            all_keys: ($latest | keys | sort)
          }
        end
    end
' "$raw_out" 2>/dev/null)" || jq_rc=$?
(( jq_rc == 0 )) || cannot "failed to parse Better Stack JSONL output (jq rc=${jq_rc})"

status="$(jq -r '.status // "malformed"' <<<"$verdict_json" 2>/dev/null)" || cannot "invalid verdict JSON"
case "$status" in
  malformed)
    cannot "malformed JSON line(s) in Better Stack output"
    ;;
  empty)
    cannot "zero web-platform container workspace_tree_orphan_sweep rows in the last 24h"
    ;;
  unknown_mode)
    unk_summary="$(jq -r '.unknown_mode | join("; ")' <<<"$verdict_json")"
    cannot "unrecognized or missing mode= on latest sweep row(s): ${unk_summary}"
    ;;
  ok) ;;
  *)
    cannot "unexpected parser status: ${status}"
    ;;
esac

reap_bad_count="$(jq -r '.reap_bad | length' <<<"$verdict_json")"
reap_pairs="$(jq -r '.reap_pairs' <<<"$verdict_json")"
report_only_pairs="$(jq -r '.report_only_pairs' <<<"$verdict_json")"
reap_clean_csv="$(jq -r '.reap_clean_keys | join(",")' <<<"$verdict_json")"
expected_clean_csv="$(jq -r '.expected_clean_keys | join(",")' <<<"$verdict_json")"

if (( reap_bad_count > 0 )); then
  bad_summary="$(jq -r '.reap_bad | join("; ")' <<<"$verdict_json")"
  echo "FAIL: mode=reap fault detected on web-platform orphan sweep: ${bad_summary}"
  exit 1
fi

if (( reap_pairs == 0 && report_only_pairs > 0 )); then
  echo "ACTION REQUIRED: all ${report_only_pairs} observed (host,root) pair(s) are still in mode=report_only; awaiting operator-authorized Doppler flip WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true + redeploy (#13388)."
  exit 5
fi

if [[ -n "$expected_clean_csv" && "$reap_clean_csv" == "$expected_clean_csv" ]]; then
  echo "PASS: all expected (host x root) pairs (${expected_clean_csv}) are in mode=reap with root_proof=ok, paused=0, owner_gone=0, reap_failed=0, errors=0."
  exit 0
fi

echo "NOT YET: mode=reap active on ${reap_pairs} pair(s) (clean=[${reap_clean_csv}], report_only=${report_only_pairs}); awaiting all expected pairs (${expected_clean_csv}) clean with owner_gone=0."
exit 2
