#!/usr/bin/env bash
# test-cf-account-migration-runbook.sh — the text contract of the #12931 Cloudflare account-migration
# runbook, against the tools it tells an agent to run (CTO rulings D3, D4, D5, 2026-11-19; Q2, 2026-12-01).
# History: R4 and R7-R17 read bootstrap.sh, the job and state-forget scripts and the gate library; the Phase 5 cleanup PR deleted them with those files.
#
# PROPERTIES (each row is a function over a runbook path, so a mutant copy can be fed to it):
#   R1 (D4) no line runs `terraform state push`: the full revert is withdrawn, the backup is DR
#      evidence only; and a `## Halt` section exists;
#   R2 (D5) in the Phase 3 reopen step the `git log … -- apps/web-platform/infra` line and the
#      scheduled-terraform-drift read both come BEFORE the `apply_target=manual-rerun` dispatch;
#   R3 (D3, as ruled 2026-11-29) the reopen step is exactly the reviewed text (R3_BLOCK: no
#      `cloudflare_ruleset.cache_shared_binaries` action, any action on it is a stop), no other line
#      names that ruleset by its literal name, the freeze bullet says it is live, and the
#      redirects-dns expectation says the cache rule is not in that phase;
#   R5 the probe verdict the runbook expects is the one cf-token-scope.sh prints
#      (`probe=<phase> verdict=pass`), and the withdrawn `verdict=authorized` / "plus a live
#      connector" wording is gone;
#   R6 the agent-never-approves-its-own-environment line and the revoke read-back are present;
#   R18 the hold list, wait anchor, precedence, owner labels and the tunnel-phase app-record read;
#   P5 (Guard 2, Q2/Q3) every Phase 5 correction's rule sentence is present (P5_NEEDLES); the
#      Phase 5 deletes run legacy objects < backup objects < Pages project; the status banner never
#      says "all complete"; the frontmatter no longer carries the in-progress trigger.
#
# MUTATIONS (each proven to land, then must turn its row RED):
#   M1 append a `terraform state push -force` line            -> R1
#   M2 move the manual-rerun dispatch above the git-log line   -> R2
#   M3 the review expectation allows an action on the cache ruleset; M3b the dispatch expectation
#      does; M3c the stop is dropped; M3d the withdrawn create is back; M3e an update is accepted after
#      the stop; M3f the dispatch carves one out; M3g a mention outside the step; M3h not-in-phase; M3i the freeze bullet's live claim;
#      M3j two fence commands joined on one line; M3k a plan already missing (b) passes;
#      M3l the plan's author pin drops; M3m the invariant's zero-row rule drops;
#      M3n a newer drift plan passes; M3o an empty drift id passes -> R3
#   M5 reintroduce `verdict=authorized`                        -> R5
#   T1-T12 remove each R18 sentence in turn -> R18.
#   N1-Nn remove each P5 needle in turn (generated, one per needle) -> P5; P5-gut guts a
#      correction's body under its kept lead-in; P5-O1/O2 move the Pages item above the backup item
#      and the backup item above the legacy-object item (every needle kept) -> P5 order; P5-B the
#      banner says "all complete"; P5-F the trigger is back in the frontmatter; P5-E every P5 row
#      against an empty file. Must-PASS: the Phase 5 items re-wrapped at 72 columns.
set -uo pipefail
export LC_ALL=C

REPO_ROOT="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel 2>/dev/null)" || { echo "HARNESS: not in a git work tree" >&2; exit 2; }
RUNBOOK="${REPO_ROOT}/knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md"
SCOPE_TOOL="${REPO_ROOT}/plugins/soleur/skills/cf-token-scope/scripts/cf-token-scope.sh"
[[ -r "$RUNBOOK" && -r "$SCOPE_TOOL" ]] || { echo "HARNESS: runbook or cf-token-scope.sh missing" >&2; exit 2; }

PASS=0; FAIL=0
pass() { PASS=$((PASS + 1)); echo "  [ok] $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  [FAIL] $1" >&2; }
check() { if [[ "$2" -eq 0 ]]; then pass "$1"; else fail "$1"; fi; }

check "instrument self-test (pass arm)" 0 >/dev/null
check "instrument self-test (fail arm)" 1 >/dev/null 2>&1
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then echo "INSTRUMENT SELF-TEST FAILED" >&2; exit 2; fi
PASS=0; FAIL=0

SB="$(mktemp -d -t cfam-runbook.XXXXXXXX)" || { echo "HARNESS: mktemp failed" >&2; exit 2; }
trap 'rm -rf "$SB"' EXIT

# The reopen step: from its bold title to the next numbered step.
reopen_block() { awk '/\*\*Reopen the routine path\*\*/{on=1} on && /^7\. /{exit} on' "$1"; }

row_r1() {
  ! grep -nE 'terraform[[:space:]]+state[[:space:]]+push' "$1" >/dev/null && grep -qx '## Halt' "$1"
}
row_r2() {
  local b gl dr mr
  b="$(reopen_block "$1")"; [[ -n "$b" ]] || return 1
  gl="$(grep -nF 'git log --oneline <PR1-merge-sha>..origin/main -- apps/web-platform/infra' <<<"$b" | head -1 | cut -d: -f1)"
  dr="$(grep -nF 'gh run list --workflow scheduled-terraform-drift.yml' <<<"$b" | head -1 | cut -d: -f1)"
  mr="$(grep -nF 'apply_target=manual-rerun' <<<"$b" | head -1 | cut -d: -f1)"
  [[ -n "$gl" && -n "$dr" && -n "$mr" && "$gl" -lt "$mr" && "$dr" -lt "$mr" ]]
}
# The reviewed text of the whole reopen step. Sentence needles let a contradicting sentence stand beside
# them (an "accept one update" after the stop passed), so the step is compared whole.
R3_BLOCK="$(cat <<'R3EOF'
6. **Reopen the routine path** (CTO ruling D5). `Agent:` first, in this order, and post every output on #12931:

   ```bash
   git fetch --no-tags origin main
   git log --oneline <PR1-merge-sha>..origin/main -- apps/web-platform/infra
   gh run list --workflow scheduled-terraform-drift.yml --branch main --limit 1 --json databaseId,createdAt   # <drift-id>
   D='<drift-id>'
   gh run view "$D" --json attempt,status,conclusion
   read -r S T U < <(gh run view "$D" --json headSha,createdAt,updatedAt --jq '"\(.headSha) \(.createdAt) \(.updatedAt)"')
   : "${S:?}" "${T:?}" "${U:?}"
   git log --oneline "${S:?}..origin/main" -- apps/web-platform/infra .github/workflows/apply-web-platform-infra.yml .github/actions tests/scripts/lib scripts/lib scripts/check-cloudflare-token-drift.sh scripts/tunnel-connector-census.sh
   git grep -l terraform-apply-web-platform-host origin/main -- .github/workflows | sed 's|.*/||' | while read -r w; do
     echo "$w"; gh run list --workflow "$w" --created ">=$(date -u -d '35 days ago' +%F)" --limit 1000 --json databaseId,event,status,updatedAt \
       --jq '"\(length) rows", (.[]|select(.status!="completed" or .updatedAt>="'"$T"'"))' </dev/null || echo STOP
   done
   gh api 'repos/jikig-ai/soleur/issues/10835/comments?since='"$T"'&per_page=100' --jq '.[]|select(.user.login=="github-actions[bot]" and .created_at==.updated_at and .created_at>="'"$T"'" and .created_at<="'"$U"'")|.id,(.body|split("\n")[]|select(test("^ *# [a-z][a-z0-9_]*\\.|^Plan: ")))'
   ```

   Expected: the log lists only #12931 commits (anything else is a merge-freeze exception the owner must review).
   **Invariant: from the reviewed drift run's creation to the dispatch, no apply of this root, no merge on the second
   `git log`'s paths, and no Doppler or provider change that feeds this root, the remint runbook's section 9 key delete
   included.** The drift run is `attempt` 1, `completed`, `success`; the drift run list still prints `<drift-id>`, and a
   newer drift run is a re-review; the second `git log` prints nothing; the workflow list names
   `apply-web-platform-infra.yml`, and every workflow prints a row count below 1000 and no row; the comment read prints one id, the plan's `#` address lines and one `Plan:` line. Anything else, or an error,
   is a stop: start over with a new drift run and review. Not covered: an apply outside Actions, a workflow outside this
   concurrency group, the gap between re-check and start, a Doppler or provider change nobody reported (no read checks
   it; stage 2 has no guard); an operator-login filter does not prove a person typed. The drift run is an
   Inngest-dispatched one (06:00 or 18:00 UTC), or a dispatch on its own typed go. The plan is exactly:

   - (a) standing, never executed here: replace `hcloud_server` and `hcloud_server_network` `.git_data` and `.inngest`,
     `hcloud_volume_attachment.git_data_luks` and `.inngest_redis_luks`; update
     `hcloud_firewall_attachment.git_data`; create `terraform_data.host_kernel_marker_install` and `_web2` (held,
     #12386);
   - (b) executed by the dispatch's SSH stage on live web hosts: replace `terraform_data.cron_egress_firewall`,
     `luks_monitor_install`, `zot_consumer_probe_install` (web-1), `egress_gateway_web2`, `nonlocal_bind_sysctl_web2`
     (web-2).

   A missing (a) or (b) item is a stop and needs a CTO ruling; any other address or verb, or any `hcloud_server.web` action, is a stop.
   It carries no `cloudflare_ruleset.cache_shared_binaries` action (created by run 46215948868).
   Any action on it is a stop. #13149's fix is merged first, with `[skip-web-platform-apply]` alone on its line in the
   squash body (Phase 1's rule and body check; an unskipped `apply` may have written); every other push-path merge before
   step 6 is green: Merge freeze. The share-revoke `200` of step 5 is posted. The SSH stage applies without a pause, so
   this review is its only gate (CTO ruling 2026-11-29). The owner reviews every output in one new, unedited #12931
   comment whose first line is `D5-REOPEN-REVIEW drift=<drift-id>` and which names the (b) list; the agent may draft it
   but never posts it. The read prints exactly one; otherwise stop:

   ```bash
   D='<drift-id>'
   U="$(gh run view "$D" --json updatedAt --jq .updatedAt)"
   gh api 'repos/jikig-ai/soleur/issues/12931/comments?since='"${U:?}"'&per_page=100' --jq '.[]|select(.user.login=="deruelle" and .created_at==.updated_at and .created_at>"'"${U:?}"'")|select((.body|split("\n")[0]|rtrimstr("\r"))=="D5-REOPEN-REVIEW drift='"${D:?}"'")|.html_url,.body'
   ```

   Just before the dispatch, `Agent:` reads it, re-runs `git fetch` and every read with the same id. The dispatched run's
   `headSha` must equal the checked `origin/main`; otherwise stop and post. `Operator-authorizes:`

   ```bash
   gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=manual-rerun -f reason='#12931 reopen'
   ```

   The predicate has been true since the tunnel apply. Expected: green end to end, SSH stage run, not skipped;
   the plan in its log carries no `cloudflare_ruleset.cache_shared_binaries` action; stage 1 (the first
   apply) plans no resource change; stage 2 (the SSH stage) carries only (b). The job cannot be stopped on its plan. Its
   guards halt stage 1 on a destroy and their other listed cases, and do not cover stage 2; any other violation is found
   afterwards: stop, post, no re-dispatch. Step 6 is green, and the freeze ends, only when the dispatched run
   is green and the first drift run created after it completes shows exactly (a), 8 to add, 1 to change, 6 to destroy,
   read as above. That run is the one this prints (`null` means wait):

   ```bash
   gh run list --workflow scheduled-terraform-drift.yml --branch main --limit 20 --json databaseId,createdAt --jq '[.[]|select(.createdAt>"<dispatched run updatedAt>")]|last'
   ```

   Anything else is posted and needs a CTO ruling.
R3EOF
)"
row_r3() {
  # 4 mentions: the freeze bullet, the redirects-dns expectation, the reopen step twice.
  [[ "$(reopen_block "$1")" == "$R3_BLOCK" ]] \
    && [[ "$(grep -o 'cache_shared_binaries' "$1" | wc -l)" -eq 4 ]] \
    && grep -qF '`cloudflare_ruleset.cache_shared_binaries` is live (run 46215948868' "$1" \
    && grep -qF '`cache_shared_binaries` is not in this phase (CTO ruling D3)' "$1"
}
row_r5() {
  grep -qF 'probe=<phase> verdict=pass' "$1" \
    && ! grep -qE 'verdict=authorized|plus a live connector' "$1"
}
row_r6() {
  grep -qF '**The agent never approves its own environment gate.**' "$1" \
    && grep -qF 'Expected: `.success` is `false`' "$1"
}

# Prose wraps at ~120 columns, so a phrase is matched on a JOINED copy (newlines and runs of spaces
# folded to one space); table rows survive the join as substrings.
joined() { paste -sd' ' | tr -s ' '; }
# pos_of <haystack> <needle>: the needle's 0-based offset, or -1.
pos_of() { local pre="${1%%"$2"*}"; if [[ "$pre" == "$1" ]]; then echo -1; else echo "${#pre}"; fi; }
before() { local a b; a="$(pos_of "$1" "$2")"; b="$(pos_of "$1" "$3")"; [[ "$a" -ge 0 && "$b" -ge 0 && "$a" -lt "$b" ]]; }

# R18: the prose half of the same contract, on a joined copy.
R18_NEEDLES=(
  'Output `accept-unobserved` passes. `observe-first`, `edited`, `unreadable` and empty all hold.'
  'The check proves an admin account posted, not that a person did; the environment approval remains the human control.'
  'A real difference wins over `NO-VERDICT`.'
  'The wait runs from the apply job'"'"'s completion, whichever way it ended'
  '.jobs[] | select(.name == "cf_account_migrate_apply") | .completedAt'
  'A later snapshot would hold post-write answers, so save nothing. Post `dns-answers=unverified baseline-lost`'
  'If it persists, `Operator-authorizes:` a rehearsal.'
  '`VALUE` is `null` for `comment` and `priority`, `[]` for `tags`, and `false` for `proxied`'
  'Re-rehearse, then re-dispatch the same phase.'
  '`unnormalized <addr>`: rehearse, then re-dispatch the phase whose spec lists `<addr>`.'
  '`cloudflare_record.app` an import that plans the admitted `import-normalize` update'
  'pinned, read live after the plan and re-read after the apply exactly as the `redirects-dns` records are'
)
row_r18() {
  local j k bad=0
  j="$(joined <"$1")"
  for k in "${R18_NEEDLES[@]}"; do
    grep -qF -- "$k" <<<"$j" || { echo "    runbook lacks: $k" >&2; bad=1; }
  done
  ! grep -qF 'a pure import' <<<"$j" || { echo "    the pure-import sentence is back" >&2; bad=1; }
  ! grep -qF 'At least 360 s after `applied=true`' <<<"$j" || { echo "    the wait is anchored on applied=true" >&2; bad=1; }
  [[ "$bad" -eq 0 ]]
}

# --- Guard 2: the Phase 5 corrections (#12931 cleanup PR, rulings Q2, Q3, Q15) ----------------------
# One rule sentence per correction, never a lead-in: gutting a correction under its kept lead-in
# removes its needle. Each needle occurs once, so its generated mutant removes the only copy.
P5_NEEDLES=(
  'is a historical record and fails if run; read a deleted file with `git show "$(git log --diff-filter=D -1 --format=%H -- <path>)^:<path>"`.'
  'not listed on the legacy account; the id answers `1001` there since 2026-11-30'
  'Historical since 2026-12-01: the Phase 5 cleanup deleted the predicate, so this red can no longer occur.'
  '`CF_API_TOKEN_SOLEUR_ACCT` revoked 2026-11-22 (id `07db8f84`, #12931 comment 7087295084), so its 2026-12-18 expiry no longer matters (7319991809). - 0a: `CF_API_TOKEN_PREV` revoked 2026-11-26 (7193709692). - 0b: the three `_PREV` tokens revoked 2026-11-26 (7203873359). - The three old-login read tokens revoked 2026-11-28 (7245693878). - `CF_API_TOKEN_PURGE_PREV` revoked 2026-11-29 (7256533675). - The Origin CA token `34acd675` revoked 2026-11-29 (7257399572, 7257413799, 7257469010).'
  'A local run needs the state pair from `soleur-infra-privileged/prd` (`TF_STATE_AWS_*` exported as `AWS_*`; `prd_terraform` no longer reads the state) and `APP_DOMAIN_BASE` from `scripts/derive-app-domain-base.sh`; without them it exits 1 before any check. Filter `::add-mask::` lines from its output'
  'Token revocations: done; the record is under Phase 0'
  '#12931 comment 7279031839 (a GET-only capture, 2026-11-30T12:50:48Z to 12:51:42Z) is the record of what the legacy account held. Every delete below first does a `GET` of that object by id and posts it, then deletes, then posts the read-back.'
  'The `ssh` and `registry` Access apps (and their policies) carry the OLD zone id, so an account filter misses them: a CTO ruling precedes their deletion'
  'a `1001`, `404` or an empty list is NOT a revocation: it stays open as "unverified" and needs its own read, in a session signed in to the old account, before any revoke'
  '`R2 Paid` hosts the Terraform state: never cancel it before #13199 completes'
  'deleted LAST of the account objects, after every other legacy delete, before only the Pages project.'
  'the GET-before-delete must show `580147db…` and `soleur-docs.pages.dev`'
  'own go whose text names the legacy account id `4d5ba6f0…` and states the deletion may release `soleur-docs.pages.dev`; never while bradley/nora still serve the old `www` CNAME to it'
  'only the tunnel phase'"'"'s plan ever passed `-var=cf_migration_import_app=true`, and the Phase 5 cleanup deleted that variable with the migration workflow.'
  '"Revert copy not sound" is a stop for a CTO ruling, never a copy either way'
  'since 2026-11-30 the OLD read proves nothing (the old zone answers `1001`), so this is a stop for a CTO ruling'
)
row_p5() {
  local j k bad=0
  j="$(joined <"$1")"
  for k in "${P5_NEEDLES[@]}"; do
    grep -qF -- "$k" <<<"$j" || { echo "    runbook lacks: $k" >&2; bad=1; }
  done
  [[ "$bad" -eq 0 ]]
}
# The Phase 5 section, from its heading to the next H2, read as one joined block.
phase5_text() { awk '/^## Phase 5 /{on=1; print; next} on && /^## /{exit} on' "$1"; }
P5_LEGACY='`Operator-authorizes:` legacy-account objects'
P5_BACKUP='`Operator-authorizes:` the pre-migration backup objects'
P5_PAGES='`Operator-authorizes:` the legacy Pages project `soleur-docs`'
row_p5_order() {
  local s; s="$(phase5_text "$1" | joined)"; [[ -n "$s" ]] || return 1
  before "$s" "$P5_LEGACY" "$P5_BACKUP" && before "$s" "$P5_BACKUP" "$P5_PAGES"
}
# The banner: the lines between the H1 and the first H2.
banner_text() { awk '/^# Runbook: /{on=1; next} on && /^## /{exit} on' "$1"; }
row_p5_banner() {
  local b; b="$(banner_text "$1" | joined)"
  grep -qF '**Status (2026-12-01).** Phases 0-4 are complete' <<<"$b" && ! grep -qiF 'all complete' <<<"$b"
}
frontmatter() { awk 'NR == 1 && $0 == "---" {on=1; next} on && $0 == "---" {exit} on' "$1"; }
row_p5_frontmatter() {
  local f; f="$(frontmatter "$1")"
  grep -qx 'triggers:' <<<"$f" && ! grep -qF 'verdict=cf-account-migration-in-progress' <<<"$f"
}

echo "== the tool side of R5 =="
grep -qxF 'echo "probe=$PROFILE verdict=pass"' "$SCOPE_TOOL"
check "cf-token-scope.sh prints the run line probe=<profile> verdict=pass" $?
grep -qF -- '--staged' "$SCOPE_TOOL" && grep -qF 'redirects-dns' "$SCOPE_TOOL" && grep -qF 'zone-rest' "$SCOPE_TOOL"
check "cf-token-scope.sh has --staged and the redirects-dns and zone-rest profiles" $?

echo "== the runbook =="
row_r1 "$RUNBOOK"; check "R1 no terraform state push line; a Halt section exists (D4)" $?
row_r2 "$RUNBOOK"; check "R2 git-log and drift-plan reads precede the manual-rerun dispatch (D5)" $?
row_r3 "$RUNBOOK"; check "R3 reopen step expects no cache_shared_binaries action (D3, ruled 2026-11-29)" $?
row_r5 "$RUNBOOK"; check "R5 the expected probe verdict is the tool's; withdrawn wording gone" $?
row_r6 "$RUNBOOK"; check "R6 no self-approval line and the revoke read-back are present" $?
row_r18 "$RUNBOOK"; check "R18 the hold list, wait anchor, precedence, owner labels and the tunnel-phase app-record read" $?
row_p5 "$RUNBOOK"; check "P5 every Phase 5 correction's rule sentence is present (${#P5_NEEDLES[@]} needles, Q2/Q3/Q15)" $?
row_p5_order "$RUNBOOK"; check "P5 order: legacy-account objects, then backup objects, then the Pages project" $?
row_p5_banner "$RUNBOOK"; check "P5 the status banner is present and never says all complete (Q3)" $?
row_p5_frontmatter "$RUNBOOK"; check "P5 the frontmatter has triggers and no in-progress trigger (Q3)" $?

echo "== mutations =="
mutate() { # <label> <dst> — perl program on stdin
  local label="$1" dst="$2" prog; prog="$(cat)"
  cp "$RUNBOOK" "$dst"; perl -0777 -pi -e "$prog" "$dst"
  if cmp -s "$dst" "$RUNBOOK"; then fail "mutation ${label} did not land"; return 1; fi
  pass "mutation ${label} landed"
}
expect_red() { # <label> <row> <file>
  if "$2" "$3" 2>/dev/null; then fail "$1 stayed GREEN"; else pass "$1 turns its row RED"; fi
}
if mutate M1 "$SB/m1.md" <<'PERL'; then
s{\z}{\nterraform state push -force backup.tfstate\n}
PERL
  expect_red "M1 (state push line added)" row_r1 "$SB/m1.md"
fi
if mutate M2 "$SB/m2.md" <<'PERL'; then
s{(   git[ ]fetch --no-tags origin main\n)}{   gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=manual-rerun -f reason='#12931 reopen'\n$1}
PERL
  expect_red "M2 (manual-rerun moved above the reads)" row_r2 "$SB/m2.md"
fi
if mutate M3 "$SB/m3.md" <<'PERL'; then
s{It carries no (`cloudflare_ruleset\.cache_shared_binaries` action)}{It may carry one $1}
PERL
  expect_red "M3 (the review expectation allows a cache ruleset action)" row_r3 "$SB/m3.md"
fi
if mutate M3b "$SB/m3b.md" <<'PERL'; then
s{(the plan in its log carries )no(\s+`cloudflare_ruleset\.cache_shared_binaries` action)}{$1one$2}
PERL
  expect_red "M3b (the dispatch expectation allows a cache ruleset action)" row_r3 "$SB/m3b.md"
fi
if mutate M3c "$SB/m3c.md" <<'PERL'; then
s{Any action on it is a stop\. }{}
PERL
  expect_red "M3c (the stop on a cache ruleset action is dropped)" row_r3 "$SB/m3c.md"
fi
if mutate M3d "$SB/m3d.md" <<'PERL'; then
s{(Any action on it is a stop\.)}{$1 Expect one `cloudflare_ruleset.cache_shared_binaries` create.}
PERL
  expect_red "M3d (the withdrawn create expectation is back)" row_r3 "$SB/m3d.md"
fi
if mutate M3e "$SB/m3e.md" <<'PERL'; then
s{(Any action on it is a stop\.)}{$1 An in-place update of it is expected; accept it.}
PERL
  expect_red "M3e (an update is accepted after the stop)" row_r3 "$SB/m3e.md"
fi
if mutate M3f "$SB/m3f.md" <<'PERL'; then
s{(the plan in its log carries no `cloudflare_ruleset\.cache_shared_binaries` action)}{$1 other than one update}
PERL
  expect_red "M3f (the dispatch expectation carves out an update)" row_r3 "$SB/m3f.md"
fi
if mutate M3g "$SB/m3g.md" <<'PERL'; then
s{\z}{\nStep 6 creates `cache_shared_binaries` once.\n}
PERL
  expect_red "M3g (a new mention outside the step)" row_r3 "$SB/m3g.md"
fi
if mutate M3h "$SB/m3h.md" <<'PERL'; then
s{is not in this phase \(CTO ruling D3\)}{is created in this phase}
PERL
  expect_red "M3h (redirects-dns no longer excludes the cache rule)" row_r3 "$SB/m3h.md"
fi
if mutate M3i "$SB/m3i.md" <<'PERL'; then
s{(`cloudflare_ruleset\.cache_shared_binaries`) is live}{$1 is created by the step 6 manual-rerun}
PERL
  expect_red "M3i (the freeze bullet says step 6 creates it)" row_r3 "$SB/m3i.md"
fi
if mutate M3j "$SB/m3j.md" <<'PERL'; then
s{(   git fetch --no-tags origin main)\n   (git log --oneline <PR1)}{$1 $2}
PERL
  expect_red "M3j (two fence commands joined on one line)" row_r3 "$SB/m3j.md"
fi
if mutate M3k "$SB/m3k.md" <<'PERL'; then
s{A missing \(a\) or \(b\) item is a stop and needs a CTO ruling}{Fewer is fine}
PERL
  expect_red "M3k (a plan already missing (b) passes)" row_r3 "$SB/m3k.md"
fi
if mutate M3l "$SB/m3l.md" <<'PERL'; then
s{\.user\.login=="github-actions\[bot\]" and }{}
PERL
  expect_red "M3l (any account's comment can be the plan)" row_r3 "$SB/m3l.md"
fi
if mutate M3m "$SB/m3m.md" <<'PERL'; then
s{prints a row count below 1000 and no row;}{prints a row count below 1000;}
PERL
  expect_red "M3m (an apply after the plan is accepted)" row_r3 "$SB/m3m.md"
fi
if mutate M3n "$SB/m3n.md" <<'PERL'; then
s{; the drift run list still prints `<drift-id>`, and a\n   newer drift run is a re-review}{}
PERL
  expect_red "M3n (a newer drift plan no longer forces a re-review)" row_r3 "$SB/m3n.md"
fi
if mutate M3o "$SB/m3o.md" <<'PERL'; then
s{"\$\{D:\?\}"}{"\$D"}g
PERL
  expect_red "M3o (the owner-review read can run with an empty drift id)" row_r3 "$SB/m3o.md"
fi
if mutate M5 "$SB/m5.md" <<'PERL'; then
s{probe=<phase> verdict=pass}{probe=<phase> verdict=authorized}
PERL
  expect_red "M5 (verdict=authorized reintroduced)" row_r5 "$SB/m5.md"
fi
# T1..T12: removing any one sentence of the R18 text contract turns R18 red (matched across line wraps).
i=0
for k in "${R18_NEEDLES[@]}"; do
  i=$((i + 1)); f="$SB/t$i.md"
  NEEDLE="$k" perl -0777 -pe 'my $n = quotemeta($ENV{NEEDLE}); $n =~ s/\\ /\\s+/g; s/$n/MUTATED/' "$RUNBOOK" >"$f"
  if cmp -s "$f" "$RUNBOOK"; then fail "mutation T$i did not land"; continue; fi
  pass "mutation T$i landed"
  expect_red "T$i (the R18 sentence is removed: ${k:0:40})" row_r18 "$f"
done
# N1..Nn: removing any one P5 needle turns P5 red (generated: a new needle cannot ship without its mutant).
i=0; HALT_STOP_MUTANT=""
for k in "${P5_NEEDLES[@]}"; do
  i=$((i + 1)); f="$SB/n$i.md"
  NEEDLE="$k" perl -0777 -pe 'my $n = quotemeta($ENV{NEEDLE}); $n =~ s/\\ /\\s+/g; s/$n//' "$RUNBOOK" >"$f"
  if cmp -s "$f" "$RUNBOOK"; then fail "mutation N$i did not land"; continue; fi
  pass "mutation N$i landed"
  expect_red "N$i (the P5 needle is removed: ${k:0:40})" row_p5 "$f"
  [[ "$k" != *'"Revert copy not sound" is a stop'* ]] || HALT_STOP_MUTANT="$f"
done
# The Halt-stop mutant keeps the NEW/OLD table: only the stop sentence went, and the row still reds.
[[ -n "$HALT_STOP_MUTANT" ]] && grep -qF '| `CF_API_TOKEN_PURGE` | `zones/951ce525552201ec6c696b24251abed7` |' "$HALT_STOP_MUTANT"
check "the Halt-stop mutant keeps the NEW/OLD table" $?
if mutate P5-gut "$SB/p5gut.md" <<'PERL'; then
s{(^- Old-zone Origin CA certificate:)[^\n]*\n(?:  [^\n]*\n)*}{$1 see #12931.\n}m
PERL
  grep -qF -- '- Old-zone Origin CA certificate: see #12931.' "$SB/p5gut.md"; check "P5-gut mutant keeps the lead-in" $?
  expect_red "P5-gut (a correction's body gutted under its kept lead-in)" row_p5 "$SB/p5gut.md"
fi
if mutate P5-O1 "$SB/p5o1.md" <<'PERL'; then
s{(^- `Operator-authorizes:` the pre-migration backup objects.*?\n)(^- `Operator-authorizes:` the legacy Pages project.*?\n)(?=^- )}{$2$1}ms
PERL
  row_p5 "$SB/p5o1.md"; check "P5-O1 mutant keeps every needle (only the order moved)" $?
  expect_red "P5-O1 (the Pages project moved above the backup objects)" row_p5_order "$SB/p5o1.md"
fi
if mutate P5-O2 "$SB/p5o2.md" <<'PERL'; then
s{(^- `Operator-authorizes:` legacy-account objects)(.*?)(^- `Operator-authorizes:` the pre-migration backup objects.*?\n)(?=^- )}{$3$1$2}ms
PERL
  row_p5 "$SB/p5o2.md"; check "P5-O2 mutant keeps every needle (only the order moved)" $?
  expect_red "P5-O2 (the backup objects moved above the legacy-account objects)" row_p5_order "$SB/p5o2.md"
fi
if mutate P5-B "$SB/p5b.md" <<'PERL'; then
s{(\*\*Status \(2026-12-01\)\.\*\*) Phases 0-4 are complete}{$1 Phases 0-4 are complete and the migration is all complete. Phases 0-4 are complete}
PERL
  expect_red "P5-B (the banner says all complete)" row_p5_banner "$SB/p5b.md"
fi
if mutate P5-F "$SB/p5f.md" <<'PERL'; then
s{^triggers:\n}{triggers:\n  - verdict=cf-account-migration-in-progress\n}m
PERL
  expect_red "P5-F (the in-progress trigger restored to the frontmatter)" row_p5_frontmatter "$SB/p5f.md"
fi
# P5-E dispatch: every P5 row against an empty file.
: >"$SB/empty.md"
for r in row_p5 row_p5_order row_p5_banner row_p5_frontmatter; do expect_red "P5-E ($r on an empty file)" "$r" "$SB/empty.md"; done
# Must-PASS: the Phase 5 items re-wrapped at 72 columns (a non-canonical but equivalent layout).
perl -0777 -MText::Wrap=wrap -pe '$Text::Wrap::columns = 72; $Text::Wrap::huge = "overflow"; $Text::Wrap::unexpand = 0;
  s{(^## Phase 5 [^\n]*\n)(.*?)(?=^## )}{my ($h, $b) = ($1, $2); $b =~ s/\n  (?=\S)/ /g;
    $h . join("\n", map { /^- / ? wrap("", "  ", $_) : $_ } split(/\n/, $b, -1))}mse' "$RUNBOOK" >"$SB/rewrap.md"
if cmp -s "$SB/rewrap.md" "$RUNBOOK"; then fail "the Phase 5 re-wrap did not land"; else
  pass "the Phase 5 re-wrap landed"
  row_p5 "$SB/rewrap.md" && row_p5_order "$SB/rewrap.md" && row_p5_banner "$SB/rewrap.md" && row_p5_frontmatter "$SB/rewrap.md"
  check "P5 rows stay GREEN on the Phase 5 items re-wrapped at 72 columns" $?
fi
TOTAL=$((PASS + FAIL)); FLOOR=124
if [[ "$TOTAL" -lt "$FLOOR" ]]; then
  printf '  [FAIL] anti-vacuity floor: only %s assertions ran, floor is %s\n' "$TOTAL" "$FLOOR" >&2
  echo "Total: ${TOTAL} assertions, $((FAIL + 1)) failed"; exit 1
fi
echo "Total: ${TOTAL} assertions, ${FAIL} failed"
[[ "$FAIL" -eq 0 ]]
