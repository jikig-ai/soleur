#!/usr/bin/env bash
# flush-count-fixture.sh — SOURCE it from the repo root. The `flush_count` object as the host writes it: ci-deploy.sh's own reducer, run
# over synthetic root results, so a reader is never tested against a shape that no host sends (#12870).
#
# flush_count_fixture <totals edit, jq> [<reason: the root had no result> [<edit of the finished object, jq>]]
# One root, on web-3, started at 1000 and finished at 1600 (epoch seconds).
flush_count_fixture() {
  local src="" root=""
  src="$(sed -n '/^flush_count_reduce() {$/,/^}$/p' apps/web-platform/infra/ci-deploy.sh)"
  [[ "$src" == *"finished_at"* ]] || { echo "flush-count-fixture: the reducer was not found in ci-deploy.sh" >&2; return 1; }
  root="$(jq -nc --arg r "${2:-}" "{listed: 5, system: 1, clean: 5, flushed: 0, settled: 0, unflushed: 0, reflog_only_commits: 0, outside_worktrees: 0, ignored_trees: 0,
    index_locks: 0, tmp_packs: 0, backup_pending: 0, overlay_pending: 0, bytes: 9} | ${1:-.}
    | if \$r == \"\" then {generation: \"first-boot\", totals: .} else {generation: \"first-boot\", reason: \$r} end")" || return 1
  (
    eval "$src"
    # shellcheck disable=SC2034 # read by the reducer
    HOST_KEY=web-3
    flush_count_reduce $'first-boot\t/g/worktrees\t/x' /g/worktrees 1000 0 <<<"$root"
  ) | jq -c ".finished_at = 1600 | ${3:-.}"
}
