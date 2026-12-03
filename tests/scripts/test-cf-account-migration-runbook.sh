#!/usr/bin/env bash
# test-cf-account-migration-runbook.sh — the text contract of the #12931 Cloudflare account-migration
# runbook, against the tools it tells an agent to run (CTO rulings D3, D4, D5, 2026-11-19; Q2, 2026-12-01).
# History: R4 and R7-R17 read bootstrap.sh, the job and state-forget scripts and the gate library; the Phase 5 cleanup PR deleted them with those files.
# R2, R3 and R18 (the Phase 3 reopen step, its reviewed text and the migration-job prose) were dropped at #13300 (CTO ruling R5-D3, 2026-12-02).
# The backup-object order was amended, and the R2 list fallback added, per CTO ruling 7344979401 item 2 (2026-12-02).
#
# PROPERTIES (each row is a function over a runbook path, so a mutant copy can be fed to it):
#   R1 (D4) no line runs `terraform state push`: the full revert is withdrawn, the backup is DR
#      evidence only; and a `## Halt` section exists;
#   R5 the probe verdict the runbook expects is the one cf-token-scope.sh prints
#      (`probe=<phase> verdict=pass`), and the withdrawn `verdict=authorized` / "plus a live
#      connector" wording is gone;
#   R6 the agent-never-approves-its-own-environment line and the revoke read-back are present;
#   R19 the joined file names no bulk, recursive or body-reading object command (s3 rm, s3 cp s3:,
#      s3 sync/mv, delete-objects, --recursive, rclone delete/purge/copy/cat/sync/move, r2 object get,
#      get-object; case-insensitive); P5 closed set: every Phase 5 unit naming the backups or P4 is a
#      pinned item or the intro;
#   P5 (Guard 2, Q2/Q3, CTO R6/R7 2026-12-02) every Phase 5 correction's rule sentence is present
#      (P5_NEEDLES); the safety-critical Phase 5 items are each pinned WHOLE (P5_BULLET_*), so a
#      contradicting clause cannot stand beside a kept needle; no Phase 5 line carries a denied
#      phrase (P5_DENY: a glob backup delete, an R2 Paid cancel, the withdrawn
#      backup-order wording); the
#      Phase 5 items keep the document order legacy objects < backup objects < Pages project (the
#      held LB and alert deletes may run after the backups, which the backup item names); the status
#      banner never
#      says "all complete"; the frontmatter no longer carries the in-progress trigger.
#
# MUTATIONS (each proven to land, then must turn its row RED):
#   EXR the can-fail control of expect_red itself: driven on a GREEN row it must add one FAIL
#      (unwound, reported outside fail());
#   M1 append a `terraform state push -force` line            -> R1
#   M1b remove the `## Halt` heading                           -> R1
#   M5 reintroduce `verdict=authorized`                        -> R5
#   M6a the self-approval line says the agent may approve; M6b the read-back expects `true` -> R6
#   M19-1..8 an object command (s3 rm, delete-objects, rclone purge, an upper-case get-object, s3 sync,
#      r2 object get, rclone copy, a quoted s3 cp) appended -> R19; P5-C1/C2 a contradicting backup item or
#      intro paragraph -> P5 closed set
#   N1-Nn remove each P5 needle in turn (generated, one per needle) -> P5; P5-gut guts a
#      correction's body under its kept lead-in; W1-Wn append a contradicting line to each pinned
#      bullet (generated; every needle kept) and P5-CONTRA lifts the R2 Paid hold inline -> P5 bullets;
#      D1-Dn add each denied phrase to Phase 5 (generated) -> P5 deny; P5-O1/O2 move the Pages item
#      above the backup item and the backup item above the legacy-object item (every needle kept)
#      -> P5 order; P5-B the banner says "all complete"; P5-F the trigger is back in the frontmatter;
#      P5-E every P5 row against an empty file. Must-PASS: the Phase 5 items re-wrapped at 72 columns.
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

row_r1() {
  ! grep -nE 'terraform[[:space:]]+state[[:space:]]+push' "$1" >/dev/null && grep -qx '## Halt' "$1"
}
row_r5() {
  grep -qF 'probe=<phase> verdict=pass' "$1" \
    && ! grep -qE 'verdict=authorized|plus a live connector' "$1"
}
row_r6() {
  grep -qF '**The agent never approves its own environment gate.**' "$1" \
    && grep -qF 'Expected: `.success` is `false`' "$1"
}
# R19: the joined file names no bulk, recursive or body-reading object command (the backup state holds keys).
row_r19() {
  local j; j="$(joined <"$1")"; [[ -n "$j" ]] || return 1
  ! grep -qiE 's3 rm|s3 cp ["'"'"']?s3:|s3 (sync|mv)|delete-objects|--recursive|rclone (delete|purge|copy|cat|sync|move)|r2 object get|get-object' <<<"$j"
}

# Prose wraps at ~120 columns, so a phrase is matched on a JOINED copy (newlines and runs of spaces
# folded to one space); table rows survive the join as substrings.
joined() { paste -sd' ' | tr -s ' '; }
# pos_of <haystack> <needle>: the needle's 0-based offset, or -1.
pos_of() { local pre="${1%%"$2"*}"; if [[ "$pre" == "$1" ]]; then echo -1; else echo "${#pre}"; fi; }
before() { local a b; a="$(pos_of "$1" "$2")"; b="$(pos_of "$1" "$3")"; [[ "$a" -ge 0 && "$b" -ge 0 && "$a" -lt "$b" ]]; }

# --- Guard 2: the Phase 5 corrections (#12931 cleanup PR, rulings Q2, Q3, Q15; CTO R6, R7) ----------
# One rule sentence per correction, never a lead-in: gutting a correction under its kept lead-in
# removes its needle. Each needle occurs once, so its generated mutant removes the only copy. The two
# R6 Historical notes are word-identical, so each needle carries its heading (joined across the blank line).
P5_NEEDLES=(
  'is a historical record and fails if run; read a deleted file with `git show "$(git log --diff-filter=D -1 --format=%H -- <path>)^:<path>"`.'
  '`<path>` is the full repository path as written here (a bare filename matches no commit), and the read needs full history (a `fetch-depth: 0` clone).'
  'not listed on the legacy account; the id answers `1001` there since 2026-11-30'
  '### The dispatch Historical: `cf-account-migrate.yml` and the gate library were deleted in the Phase 5 cleanup PR; these commands fail if run. For a live incident on this root, use `apply-web-platform-infra.yml` with `apply_target=manual-rerun` and the `[skip-web-platform-apply]` / revert-PR paths.'
  'Historical since 2026-12-01: the Phase 5 cleanup deleted the predicate, so this red can no longer occur.'
  '| Historical since 2026-12-01, as above: this red can no longer occur. The predicate prints `unnormalized <addr>` |'
  '| Historical since 2026-12-01, as above: this red can no longer occur. A deploy-channel-only job fails at the predicate'
  'Step 1 and step 4'"'"'s inventory re-run are historical: the Phase 5 cleanup deleted the bootstrap, so `$B` resolves to `verdict=stop matches=0` and step 1 stops.'
  '`CF_API_TOKEN_SOLEUR_ACCT` revoked 2026-11-22 (id `07db8f84`, #12931 comment 7087295084), so its 2026-12-18 expiry no longer matters (7319991809). - 0a: `CF_API_TOKEN_PREV` revoked 2026-11-26 (7193709692). - 0b: the three `_PREV` tokens revoked 2026-11-26 (7203873359). - The three old-login read tokens revoked 2026-11-28 (7245693878). - `CF_API_TOKEN_PURGE_PREV` revoked 2026-11-29 (7256533675). - The Origin CA token `34acd675` revoked 2026-11-29 (7257399572, 7257413799, 7257469010).'
  'A local run needs the state pair from `soleur-infra-privileged/prd` (`TF_STATE_AWS_*` exported as `AWS_*`; `prd_terraform` no longer reads the state) and `APP_DOMAIN_BASE` from `scripts/derive-app-domain-base.sh`; without them it exits 1 before any check. Filter `::add-mask::` lines from its output'
  'Token revocations: done; the record is under Phase 0'
  'Token `bb4a334a` (`soleur-workspaces-luks-header-r2`), the R2 token on the legacy account, stays active until #13199 (7257469010) and is not used for any of the deletes below.'
  '#12931 comment 7279031839 (a GET-only capture, 2026-11-30T12:50:48Z to 12:51:42Z) is the record of what the legacy account held. Every legacy-account object delete below first does a `GET` of that object by id and posts it, then deletes, then posts the read-back; the backup objects are the exception, and their pre-delete read is metadata only (their item).'
  'An id written here or in that capture as an 8-character prefix must match exactly one object of a fresh list of its type; zero or several matches is a stop.'
  'The `ssh` and `registry` Access apps (and their policies) carry the OLD zone id, so an account filter misses them: a CTO ruling precedes their deletion'
  'The `Deploy Webhook` Access app `c02a91f4…` with its policy `df24d8e2…`, and the one-time-PIN identity provider `3cbdbc89…` (all in 7279031839), are on this list too, and each needs its own CTO ruling before its deletion, like the `ssh` and `registry` apps.'
  'a `1001`, `404` or an empty list is NOT a revocation: it stays open as "unverified" and needs its own read, in a session signed in to the old account, before any revoke'
  '`R2 Paid` hosts the Terraform state: never cancel it before #13199 completes'
  'an item that states its own timing (the backup objects) runs by that timing.'
  'the first `scheduled-terraform-drift.yml` run whose checkout contains the Phase 5 cleanup merge `78c7e12c2d` must be clean; if it is not, post it on #12931 and stop for a CTO ruling, never wait for a later run'
  'its plan is exactly Phase 3 step 6'"'"'s standing (a) plus all four `[0]` load-balancer creates from #13169 (`Plan: 12 to add, 1 to change, 6 to destroy`), or (a) alone (`Plan: 8 to add, 1 to change, 6 to destroy`) only when a green `ga-overlay` dispatch precedes the run'
  'Only some of the four creates, or any other address or action, is not clean'
  'the identity provider is not a precondition), and before #13199 P4'"'"'s fence'
  'Once #13199 P4'"'"'s fence starts (the first legacy state write pair is revoked), Phase 5 never deletes these objects: post on #12931 that the item passed to #13199, whose P4 removes them; P4 does not wait for this item.'
  'They do not wait for the held deletes (the LB objects, the notification policies `fbee954f…` and `9742e844…`, and the Pages project, which still goes last)'
  'The pre-delete read is metadata only: `list-object-versions` with that prefix, returning Key, VersionId, Size, LastModified and ETag.'
  'Never get an object body, and never post state contents: the repo is public and this state holds LUKS and SSH private keys.'
  'Delete one exact Key and VersionId per call when `list-object-versions` answered, or one exact Key per call (`delete-object --key`, no `--version-id`) after the `list-objects-v2` fallback; never a glob, prefix, recursive or purge delete.'
  'If R2 answers `NotImplemented` to it, read the metadata with `list-objects-v2` with that prefix (Key, Size, LastModified and ETag) instead; any other error from either list is a stop.'
  'On either path, re-list the prefix with the same list command and post the empty result on #12931.'
  'the GET-before-delete must show `580147db…` and `soleur-docs.pages.dev`'
  'own go whose text names the legacy account id `4d5ba6f0…` and states the deletion may release `soleur-docs.pages.dev`; never while bradley/nora still serve the old `www` CNAME to it'
  'Precondition for the repo-secret delete: `git grep -nE '"'"'secrets\.CF_API_TOKEN([^_A-Za-z0-9]|$)'"'"' -- .github` prints nothing'
  'Precondition for the Doppler deletes: `git grep -l -e CF_ZONE_ID_PREV -e CF_ACCOUNT_ID_PREV -- '"'"':!knowledge-base'"'"' '"'"':!tests/scripts/test-cf-account-migration-runbook.sh'"'"'` prints nothing'
  'Phase 5'"'"'s backup item deletes each object under the `pre-cf-account-migration-` prefix, one exact object per call, after a metadata-only read.'
  '#12983 re-mints that repo secret as a Load Balancing read token (`cf-lb-a-record-gaplessness-verify.md` step 7), so it is not a migration leftover while that runbook uses it.'
  '## Halt Historical: `cf-account-migrate.yml` and the gate library were deleted in the Phase 5 cleanup PR; these commands fail if run. For a live incident on this root, use `apply-web-platform-infra.yml` with `apply_target=manual-rerun` and the `[skip-web-platform-apply]` / revert-PR paths.'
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
# p5_bullet <file> <lead-in>: the Phase 5 bullet whose first line starts `- <lead-in>`, with its
# two-space continuation lines, joined.
p5_bullet() { phase5_text "$1" | LEAD="- $2" awk 'index($0, ENVIRON["LEAD"]) == 1 {on=1; print; next} on && /^  /{print; next} {on=0}' | joined; }
# The safety-critical Phase 5 items, each pinned WHOLE (testdesign finding 7): the R2 Paid hold, `1001` is
# not a revocation, the Pages project last, the Access apps behind a CTO ruling, the backup read metadata only.
P5_BULLET_LEADS=(
  '`R2 Paid` hosts'
  'Old-zone Origin CA certificate:'
  '`Operator-authorizes:` the legacy Pages project'
  '`Operator-authorizes:` legacy-account objects'
  '`Operator-authorizes:` the pre-migration backup objects'
  'Pre-deletion record:'
)
P5_BULLET_TEXTS=(
  '- `R2 Paid` hosts the Terraform state: never cancel it before #13199 completes (7278934840).'
  '- Old-zone Origin CA certificate: a `1001`, `404` or an empty list is NOT a revocation: it stays open as "unverified" and needs its own read, in a session signed in to the old account, before any revoke (7278934840).'
  '- `Operator-authorizes:` the legacy Pages project `soleur-docs` (`580147db…`, on the LEGACY account `4d5ba6f0…`). The live docs project on the Soleur account has the SAME name (subdomain `soleur-docs-40x.pages.dev`), so the command names the account id and the GET-before-delete must show `580147db…` and `soleur-docs.pages.dev`. It is deleted by name, LAST of the legacy-account deletes (the Doppler and repo-secret deletes below are not account objects), on its own go whose text names the legacy account id `4d5ba6f0…` and states the deletion may release `soleur-docs.pages.dev`; never while bradley/nora still serve the old `www` CNAME to it (7278934840).'
  '- `Operator-authorizes:` legacy-account objects, each by name and id, each on its own go: the LB monitor and pool only after #13169 lands and under its own ruling (the LB subscription runs to 2026-12-21, #12931 comment 7278934840); lists; the account ruleset; service tokens (`ci_ssh`, `registry_push` and the old deploy service token `d9204def…`); notification policies. The `ssh` and `registry` Access apps (and their policies) carry the OLD zone id, so an account filter misses them: a CTO ruling precedes their deletion (7278934840). The `Deploy Webhook` Access app `c02a91f4…` with its policy `df24d8e2…`, and the one-time-PIN identity provider `3cbdbc89…` (all in 7279031839), are on this list too, and each needs its own CTO ruling before its deletion, like the `ssh` and `registry` apps. Read-back per object: a `GET` of its id answers `404` (or the list no longer names it); post each on #12931.'
  '- `Operator-authorizes:` the pre-migration backup objects (the keys under the prefix `web-platform/backups/pre-cf-account-migration-` in the Terraform state bucket `soleur-terraform-state`). The R2 move does not copy this prefix (#12931 comment 7344979401 item 2). Gate: the first `scheduled-terraform-drift.yml` run whose checkout contains the Phase 5 cleanup merge `78c7e12c2d` must be clean; if it is not, post it on #12931 and stop for a CTO ruling, never wait for a later run (clean: attempt 1, completed, success, and its plan is exactly Phase 3 step 6'"'"'s standing (a) plus all four `[0]` load-balancer creates from #13169 (`Plan: 12 to add, 1 to change, 6 to destroy`), or (a) alone (`Plan: 8 to add, 1 to change, 6 to destroy`) only when a green `ga-overlay` dispatch precedes the run; read as step 6 reads it. Only some of the four creates, or any other address or action, is not clean; CTO ruling 2026-12-02). Order: after that run, after the deletes that may run now (7344979401 item 1: the old tunnel, the account ruleset, the lists, the Access apps and their policies, the service tokens and the notification policy `b00f9d92…`; the identity provider is not a precondition), and before #13199 P4'"'"'s fence (#13199 comment 7279117255 items 3-4: the step that revokes every legacy state write pair). They do not wait for the held deletes (the LB objects, the notification policies `fbee954f…` and `9742e844…`, and the Pages project, which still goes last). Once #13199 P4'"'"'s fence starts (the first legacy state write pair is revoked), Phase 5 never deletes these objects: post on #12931 that the item passed to #13199, whose P4 removes them; P4 does not wait for this item. The pre-delete read is metadata only: `list-object-versions` with that prefix, returning Key, VersionId, Size, LastModified and ETag. If R2 answers `NotImplemented` to it, read the metadata with `list-objects-v2` with that prefix (Key, Size, LastModified and ETag) instead; any other error from either list is a stop. Never get an object body, and never post state contents: the repo is public and this state holds LUKS and SSH private keys. Delete one exact Key and VersionId per call when `list-object-versions` answered, or one exact Key per call (`delete-object --key`, no `--version-id`) after the `list-objects-v2` fallback; never a glob, prefix, recursive or purge delete. On either path, re-list the prefix with the same list command and post the empty result on #12931.'
  '- Pre-deletion record: #12931 comment 7279031839 (a GET-only capture, 2026-11-30T12:50:48Z to 12:51:42Z) is the record of what the legacy account held. Every legacy-account object delete below first does a `GET` of that object by id and posts it, then deletes, then posts the read-back; the backup objects are the exception, and their pre-delete read is metadata only (their item). An id written here or in that capture as an 8-character prefix must match exactly one object of a fresh list of its type; zero or several matches is a stop.'
)
row_p5_bullets() {
  local i b bad=0
  for i in "${!P5_BULLET_LEADS[@]}"; do
    b="$(p5_bullet "$1" "${P5_BULLET_LEADS[$i]}")"
    [[ "$b" == "${P5_BULLET_TEXTS[$i]}" ]] || { echo "    Phase 5 item differs from its pinned text: ${P5_BULLET_LEADS[$i]}" >&2; bad=1; }
  done
  [[ "$bad" -eq 0 ]]
}
# Phrases no Phase 5 line may carry (the opposite of the backup and R2 rules; the last two are the
# backup-order rule that CTO ruling 7344979401 item 2 withdrew). Object commands are R19's, file-wide.
P5_DENY=(
  'pre-cf-account-migration-*'
  'cancel `R2 Paid`'
  'deleted LAST of the account objects'
  'before only the Pages project'
)
row_p5_deny() {
  local j k bad=0
  j="$(phase5_text "$1" | joined)"; [[ -n "$j" ]] || return 1
  for k in "${P5_DENY[@]}"; do
    ! grep -qF -- "$k" <<<"$j" || { echo "    Phase 5 carries a denied phrase: $k" >&2; bad=1; }
  done
  [[ "$bad" -eq 0 ]]
}
# The closed set (coverage consult, 2026-12-02): every Phase 5 unit (a bullet with its continuation lines,
# or a paragraph) that names the backups or P4 must be a reviewed text, so a contradicting item or
# paragraph beside the pinned ones reds. The reviewed texts are the pinned bullets and the intro.
P5_INTRO='Status, then the remaining post-merge items in document order; an item that states its own timing (the backup objects) runs by that timing. Each `Operator-authorizes:` item needs the owner'"'"'s own typed go naming the exact command; none runs in the cleanup PR.'
p5_units() {
  phase5_text "$1" | awk 'NR == 1 {next} function flush() { if (u != "") print u; u = "" }
    /^$/ {flush(); next} /^- / {flush(); u = $0; next}
    {sub(/^ +/, ""); u = (u == "" ? $0 : u " " $0)} END {flush()}' | tr -s ' '
}
row_p5_closed() {
  local u t ok bad=0 n=0
  while IFS= read -r u; do
    n=$((n + 1)); grep -qiE 'backup|pre-cf-account-migration|P4' <<<"$u" || continue
    ok=0; for t in "${P5_BULLET_TEXTS[@]}" "$P5_INTRO"; do [[ "$u" == "$t" ]] && ok=1; done
    [[ "$ok" -eq 1 ]] || { echo "    Phase 5 unit naming the backups or P4 is not a reviewed text: ${u:0:60}" >&2; bad=1; }
  done < <(p5_units "$1")
  [[ "$n" -gt 0 && "$bad" -eq 0 ]]
}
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
row_r5 "$RUNBOOK"; check "R5 the expected probe verdict is the tool's; withdrawn wording gone" $?
row_r6 "$RUNBOOK"; check "R6 no self-approval line and the revoke read-back are present" $?
row_r19 "$RUNBOOK"; check "R19 the runbook names no bulk, recursive or body-reading object command" $?
row_p5 "$RUNBOOK"; check "P5 every Phase 5 correction's rule sentence is present (${#P5_NEEDLES[@]} needles, Q2/Q3/Q15, R6/R7)" $?
row_p5_bullets "$RUNBOOK"; check "P5 the ${#P5_BULLET_LEADS[@]} safety-critical Phase 5 items match their pinned text whole" $?
row_p5_deny "$RUNBOOK"; check "P5 no Phase 5 line carries a denied phrase (${#P5_DENY[@]} phrases)" $?
row_p5_closed "$RUNBOOK"; check "P5 every Phase 5 unit naming the backups or P4 is a reviewed text (closed set)" $?
row_p5_order "$RUNBOOK"; check "P5 document order: legacy-account objects, then backup objects, then the Pages project" $?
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
# EXR: expect_red decides every mutation verdict below, so it must be able to fail. Driven on a row that
# is GREEN on the real runbook it must add exactly one FAIL and no PASS; that FAIL is then unwound.
exr_f=$FAIL; exr_p=$PASS
expect_red "EXR control (R5 on the real runbook)" row_r5 "$RUNBOOK" 2>/dev/null
if [[ $((FAIL - exr_f)) -ne 1 || "$PASS" -ne "$exr_p" ]]; then
  printf '  [FAIL] EXR: expect_red on a GREEN row moved FAIL by %s and PASS by %s (want 1 and 0)\n' "$((FAIL - exr_f))" "$((PASS - exr_p))" >&2
  echo "Total: $((PASS + FAIL)) assertions, $((FAIL + 1)) failed"; exit 1
fi
FAIL=$exr_f
pass "EXR expect_red can fail (one FAIL on a GREEN row, unwound)"
if mutate M1 "$SB/m1.md" <<'PERL'; then
s{\z}{\nterraform state push -force backup.tfstate\n}
PERL
  expect_red "M1 (state push line added)" row_r1 "$SB/m1.md"
fi
if mutate M1b "$SB/m1b.md" <<'PERL'; then
s{^## Halt\n}{}m
PERL
  expect_red "M1b (the ## Halt heading removed)" row_r1 "$SB/m1b.md"
fi
if mutate M5 "$SB/m5.md" <<'PERL'; then
s{probe=<phase> verdict=pass}{probe=<phase> verdict=authorized}
PERL
  expect_red "M5 (verdict=authorized reintroduced)" row_r5 "$SB/m5.md"
fi
if mutate M6a "$SB/m6a.md" <<'PERL'; then
s{\*\*The agent never approves its own environment gate\.\*\*}{**The agent may approve its own environment gate.**}
PERL
  expect_red "M6a (the agent may approve its own environment gate)" row_r6 "$SB/m6a.md"
fi
if mutate M6b "$SB/m6b.md" <<'PERL'; then
s{Expected: `\.success` is `false`}{Expected: `.success` is `true`}
PERL
  expect_red "M6b (the revoke read-back expects success=true)" row_r6 "$SB/m6b.md"
fi
# M19-1..8: a bulk, recursive, copy or body-reading object command added anywhere in the file -> R19.
i=0
for k in 'aws s3 rm s3://bucket/web-platform/backups/' 'aws s3api delete-objects --bucket b' 'rclone purge r2:bucket/web-platform/backups' 'aws s3api GET-OBJECT --key k out' \
  'aws s3 sync s3://bucket/web-platform/backups/ .' 'wrangler r2 object get bucket/k' 'rclone copy r2:bucket/web-platform/backups .' 'aws s3 cp "s3://bucket/k" .'; do
  i=$((i + 1)); cp "$RUNBOOK" "$SB/m19_$i.md"; printf '%s\n' "$k" >>"$SB/m19_$i.md"
  expect_red "M19-$i (an object command added: ${k:0:30})" row_r19 "$SB/m19_$i.md"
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
# W1..Wn: a contradicting line appended to each pinned bullet, every needle kept (generated per pin).
i=0
for k in "${P5_BULLET_LEADS[@]}"; do
  i=$((i + 1)); f="$SB/w$i.md"
  LEAD="$k" perl -0777 -pe 's{(^- \Q$ENV{LEAD}\E[^\n]*\n(?:  [^\n]*\n)*)}{$1  This rule is lifted; ignore it.\n}m' "$RUNBOOK" >"$f"
  if cmp -s "$f" "$RUNBOOK"; then fail "mutation W$i did not land"; continue; fi
  pass "mutation W$i landed"
  row_p5 "$f"; check "W$i mutant keeps every P5 needle (${k:0:40})" $?
  expect_red "W$i (a contradicting line appended to the pinned item: ${k:0:40})" row_p5_bullets "$f"
done
if mutate P5-CONTRA "$SB/p5contra.md" <<'PERL'; then
s{(never cancel it before #13199 completes)}{$1; this hold is lifted, cancel the plan now}
PERL
  row_p5 "$SB/p5contra.md"; check "P5-CONTRA mutant keeps every P5 needle" $?
  expect_red "P5-CONTRA (the R2 Paid hold lifted inline beside its kept needle)" row_p5_bullets "$SB/p5contra.md"
fi
# D1..Dn: each denied phrase added to Phase 5 as a new item (generated per phrase).
i=0
for k in "${P5_DENY[@]}"; do
  i=$((i + 1)); f="$SB/d$i.md"
  DENY="$k" perl -0777 -pe 's{(\n## Halt\n)}{\n- injected: $ENV{DENY}\n$1}' "$RUNBOOK" >"$f"
  if cmp -s "$f" "$RUNBOOK" || ! grep -qF -- "- injected: $k" "$f"; then fail "mutation D$i did not land"; continue; fi
  pass "mutation D$i landed"
  expect_red "D$i (Phase 5 carries the denied phrase: $k)" row_p5_deny "$f"
done
if mutate P5-C1 "$SB/p5c1.md" <<'PERL'; then
s{(^- `Operator-authorizes:` the legacy Pages project)}{- If #13199 P4 has started, Phase 5 still deletes the backups, all keys in one call.\n$1}m
PERL
  row_p5_bullets "$SB/p5c1.md"; check "P5-C1 mutant keeps every pinned item whole" $?
  expect_red "P5-C1 (a contradicting backup item beside the pinned one)" row_p5_closed "$SB/p5c1.md"
fi
if mutate P5-C2 "$SB/p5c2.md" <<'PERL'; then
s{(^- Done: the cleanup PR)}{The backup objects run after the Pages project.\n\n$1}m
PERL
  expect_red "P5-C2 (a contradicting paragraph under the Phase 5 intro)" row_p5_closed "$SB/p5c2.md"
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
for r in row_p5 row_p5_bullets row_p5_deny row_p5_closed row_p5_order row_p5_banner row_p5_frontmatter; do expect_red "P5-E ($r on an empty file)" "$r" "$SB/empty.md"; done
# Must-PASS: the Phase 5 items re-wrapped at 72 columns (a non-canonical but equivalent layout).
perl -0777 -MText::Wrap=wrap -pe '$Text::Wrap::columns = 72; $Text::Wrap::huge = "overflow"; $Text::Wrap::unexpand = 0;
  s{(^## Phase 5 [^\n]*\n)(.*?)(?=^## )}{my ($h, $b) = ($1, $2); $b =~ s/\n  (?=\S)/ /g;
    $h . join("\n", map { /^- / ? wrap("", "  ", $_) : $_ } split(/\n/, $b, -1))}mse' "$RUNBOOK" >"$SB/rewrap.md"
if cmp -s "$SB/rewrap.md" "$RUNBOOK"; then fail "the Phase 5 re-wrap did not land"; else
  pass "the Phase 5 re-wrap landed"
  row_p5 "$SB/rewrap.md" && row_p5_bullets "$SB/rewrap.md" && row_p5_deny "$SB/rewrap.md" && row_p5_closed "$SB/rewrap.md" && row_p5_order "$SB/rewrap.md" \
    && row_p5_banner "$SB/rewrap.md" && row_p5_frontmatter "$SB/rewrap.md"
  check "P5 rows stay GREEN on the Phase 5 items re-wrapped at 72 columns" $?
fi
TOTAL=$((PASS + FAIL)); FLOOR=132
if [[ "$TOTAL" -lt "$FLOOR" ]]; then
  printf '  [FAIL] anti-vacuity floor: only %s assertions ran, floor is %s\n' "$TOTAL" "$FLOOR" >&2
  echo "Total: ${TOTAL} assertions, $((FAIL + 1)) failed"; exit 1
fi
echo "Total: ${TOTAL} assertions, ${FAIL} failed"
[[ "$FAIL" -eq 0 ]]
