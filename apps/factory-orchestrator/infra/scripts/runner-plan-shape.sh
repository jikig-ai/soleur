#!/usr/bin/env bash
# runner-plan-shape.sh <plan.json> <set> - Guard 1 (ADR-352 D14), the single chokepoint that decides
# whether a saved plan of apps/factory-orchestrator/infra may be applied for a factory-runner stage.
# scripts/runner-apply.sh calls it with `terraform show -json <planfile>`; nothing else applies.
#
# <set> names one committed set in ../runner-expected-sets.json (the file beside this script's
# directory, never a path the caller passes, so one diff cannot edit both the table and the plan):
#   none access host tunnel_up                     the forward stage transitions (Apply 0, A1, A2, A3)
#   steady                                         every other apply from A1 on (CTO ruling F24)
#   host-replace generation-rotation callback-rotation
#   rollback-tunnel_up-to-host rollback-host-to-access rollback-access-to-none
#
# Rule (follows scripts/git-data-rung2-plan-shape.sh, stricter on pairs):
#   - an unparseable plan, a plan without resource_changes, or one with zero rows is refused;
#   - any row carrying a non-null .change.importing is refused (an import plans as no-op or update);
#   - every row whose actions are not exactly ["no-op"] is compared as an (address, actions) pair;
#     ["read"] data rows, ["forget"] rows (a `removed` block) and both replace orders are pairs like
#     any other, so an action Terraform adds later is refused by default;
#   - a named set admits the plan only when its pairs equal the set's pairs exactly; every set but
#     steady must compare at least one pair (vacuity, Guard 1 row 2);
#   - steady admits the plan only when no pair touches a runner_owned resource (any instance key), and no
#     pair deletes or replaces a runner OBLIGATION resource (below; an update or a create is allowed);
#   - steady also judges every non-no-op, non-read row by VALUE, not by HCL spelling (round-2 SB-1/SB-2,
#     the run-time binding the static root window in tests/runner-closed-sets.sh cannot give): it refuses
#     a row with no .type, any module-scoped row, any hcloud_* row, any doppler_* row whose before/after
#     project (doppler_project: name) is the runner project, and any doppler_* row outside runner_owned
#     whose project is unknown at plan time (after_unknown.project == true: fail closed);
#     every other pair is allowed and printed.
# The plan JSON embeds sensitive values (user_data, HMAC secrets) in cleartext, so this script prints
# only addresses and action verbs, never a value.
#
# Exit: 0 admitted | 1 refused (or unparseable) | 64 usage.
set -euo pipefail

usage() { printf 'usage: runner-plan-shape.sh <plan.json> <set>\n' >&2; exit 64; }
[[ $# -eq 2 ]] || usage
PLAN="$1"
SET="$2"
[[ "$SET" =~ ^[a-z_-]{1,40}$ ]] || usage

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETS_FILE="$SCRIPT_DIR/../runner-expected-sets.json"

# Runner obligations outside runner_owned: cloudflare_workflow.runner_purge (worker.tf) is the Art. 17 purge
# workflow, ungated by ruling (T7/F6/F19), so it is in no stage set; a delete or replace of it drops in-flight purge
# instances, so steady refuses one (review SA-A2). An update (a new script version) stays admitted.
OBLIGATIONS='cloudflare_workflow.runner_purge'
# The runner's Doppler project (runner-variables.tf local.runner_doppler_project; runner-scripts.test.sh pins parity).
RUNNER_PROJECT='soleur-factory-runner'

refuse() { printf 'runner-plan-shape: REFUSED (%s): %s\n' "$SET" "$1" >&2; exit 1; }

command -v jq >/dev/null 2>&1 || refuse "jq is not installed"
[[ -r "$SETS_FILE" ]] || refuse "cannot read runner-expected-sets.json"
jq -e --arg s "$SET" '.sets | has($s)' "$SETS_FILE" >/dev/null 2>&1 || usage
[[ -r "$PLAN" ]] || refuse "cannot read the plan JSON"

if ! jq -e 'type == "object" and (.resource_changes | type == "array")' "$PLAN" >/dev/null 2>&1; then
  refuse "unparseable plan JSON or no resource_changes array; an unreadable plan is never read as a clean one"
fi
if jq -e '.resource_changes | length == 0' "$PLAN" >/dev/null; then
  refuse "the plan has zero resource_changes rows (a plan of this root always lists its resources)"
fi

imports="$(jq -r '.resource_changes[] | select((.change.importing // null) != null) | .address' "$PLAN")"
if [[ -n "$imports" ]]; then
  while IFS= read -r a; do printf 'runner-plan-shape: import refused: %s\n' "$a" >&2; done <<<"$imports"
  refuse "the plan imports existing objects"
fi

# One line per compared pair: <address>[ deposed]<TAB><actions joined by ,>, sorted.
actual="$(jq -r '.resource_changes[]
  | select(.change.actions != ["no-op"])
  | "\(.address)\(if (.deposed // null) != null then " deposed" else "" end)\t\(.change.actions | join(","))"' "$PLAN" | LC_ALL=C sort)"

if [[ "$SET" == steady ]]; then
  owned="$(jq -r '.runner_owned[]' "$SETS_FILE")"
  bad=0
  # Runner-class by value: one "<address>[ deposed]<TAB><reason>" line per refused row. In a real
  # `terraform show -json`, an attribute unknown at plan time is ABSENT from .after and true in .after_unknown.
  classbad="$(jq -r --arg rp "$RUNNER_PROJECT" --slurpfile sets "$SETS_FILE" '
    def obj(x): if (x | type) == "object" then x else {} end;
    $sets[0].runner_owned as $owned
    | .resource_changes[]
    | select(.change.actions != ["no-op"] and .change.actions != ["read"])
    | "\(.address)\(if (.deposed // null) != null then " deposed" else "" end)" as $a
    | (.address | sub("\\[.*$"; "")) as $base
    | (.type // null) as $t
    | obj(.change.before) as $b | obj(.change.after) as $af | obj(.change.after_unknown) as $u
    | if ($t | type) != "string" then "\($a)\tthe row carries no .type (not a terraform show -json resource_change)"
      elif (.address | startswith("module.")) or ((.module_address // null) != null) then "\($a)\ta module-scoped change (a module call carries values past the root window)"
      elif any($owned[]; . == $base) then empty
      elif ($t | startswith("hcloud_")) then "\($a)\tan hcloud_* change outside runner_owned (hcloud is runner-class by type)"
      elif ($t | startswith("doppler_")) and ($b.project == $rp or $af.project == $rp
             or ($t == "doppler_project" and ($b.name == $rp or $af.name == $rp))) then "\($a)\ta doppler resource bound to the runner project by value"
      elif ($t | startswith("doppler_")) and ($u.project == true or ($t == "doppler_project" and $u.name == true)) then "\($a)\ta doppler resource whose project is unknown at plan time (fail closed: it could be the runner project)"
      else empty end' "$PLAN")"
  while IFS=$'\t' read -r addr why; do
    [[ -n "$addr" ]] || continue
    printf 'runner-plan-shape: runner-class change refused under steady: %s: %s\n' "$addr" "$why" >&2
    bad=1
  done <<<"$classbad"
  classaddrs="$(cut -f1 <<<"$classbad")"
  while IFS=$'\t' read -r addr acts; do
    [[ -n "$addr" ]] || continue
    base="${addr%% deposed}"
    base="${base%%\[*}"
    if [[ -n "$classbad" ]] && grep -Fqx -- "$addr" <<<"$classaddrs"; then
      continue
    elif grep -Fqx -- "$base" <<<"$owned"; then
      printf 'runner-plan-shape: runner-owned change refused under steady: %s %s\n' "$addr" "$acts" >&2
      bad=1
    elif grep -Fqx -- "$base" <<<"$OBLIGATIONS" && [[ ",$acts," == *,delete,* ]]; then
      printf 'runner-plan-shape: runner obligation delete or replace refused under steady: %s %s\n' "$addr" "$acts" >&2
      bad=1
    else
      printf 'runner-plan-shape: allowed (not runner-owned): %s %s\n' "$addr" "$acts"
    fi
  done <<<"$actual"
  [[ "$bad" -eq 0 ]] || refuse "steady admits zero changes to runner-owned or runner-class rows and no delete or replace of a runner obligation"
  printf 'runner-plan-shape: ADMITTED (steady): no runner-owned change\n'
  exit 0
fi

expected="$(jq -r --arg s "$SET" '.sets[$s][] | "\(.address)\t\(.actions | join(","))"' "$SETS_FILE" | LC_ALL=C sort)"
[[ -n "$expected" ]] || refuse "the committed set is empty"
[[ -n "$actual" ]] || refuse "zero compared pairs: the plan changes nothing this set expects"

if [[ "$actual" != "$expected" ]]; then
  while IFS= read -r line; do
    [[ -n "$line" ]] && printf 'runner-plan-shape: unexpected: %s\n' "${line/$'\t'/ }" >&2
  done < <(LC_ALL=C comm -23 <(printf '%s\n' "$actual") <(printf '%s\n' "$expected"))
  while IFS= read -r line; do
    [[ -n "$line" ]] && printf 'runner-plan-shape: missing: %s\n' "${line/$'\t'/ }" >&2
  done < <(LC_ALL=C comm -13 <(printf '%s\n' "$actual") <(printf '%s\n' "$expected"))
  refuse "the plan's (address, actions) pairs differ from the committed set"
fi

# An empty committed set is a valid admission (0 pairs), and grep -c exits 1 on zero matches.
count="$(printf '%s\n' "$actual" | grep -c .)" || true
printf 'runner-plan-shape: ADMITTED (%s): %s pair(s) equal the committed set\n' "$SET" "$count"
while IFS=$'\t' read -r addr acts; do printf '  %s %s\n' "$addr" "$acts"; done <<<"$actual"
