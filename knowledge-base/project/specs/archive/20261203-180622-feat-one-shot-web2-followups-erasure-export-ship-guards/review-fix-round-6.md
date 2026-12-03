# Review fix round 6 (second targeted re-review, 0f9bfc79d2..77c96b07b3, 14 seats)

Second targeted round after the escalated full panel. Seat reports: /var/tmp/review-13387-fr5-*.md where
written; all are summarised in the session scratchpad fr5p/. Scan gate: `ok files=16 findings=82
scanned=6 unscannable=0`; the SAST seat found all 82 false positives (6 on added lines, test-only).
CI on f80bb4610e: tenant-integration and rls-authz-fuzz green (197 restore confirmed); Infra
Validation's deploy-script legs fail identically on main (pre-existing); the CI test aggregate fails
on the draft-light skip of the webplat legs (full run at ready).

Two P2s remain, so this is a fix round; its verification is the third round and escalates to the full
class panel over the cumulative fix diff. Rulings are the lead's unless marked CLO.

## Rulings

- R6-1 (P2 user-impact). The Team settings page calls `invite.invitee_email.charAt(0)` on every
  pending invitation; anonymisation (085) nulls `invitee_email` on the deleting user's invitations,
  and R5-1 leaves those pending on the kept path (main does too: the crash is reachable today through
  an invitee's deletion). A co-owner opening Settings > Team gets the error boundary and cannot revoke
  the row that causes it. Fix inline: `invitee_email: string | null`, a neutral placeholder label for a
  removed invitee, the Revoke action kept; a component test with a NULL row; every other consumer of
  `invitee_email` checked for the same assumption. Plan User-Brand Impact entry; note on #13453.
- R6-2 (P2 agent-native, deployment; P3 architecture, agent-native, deployment). Host retirement:
  ADR-338 item 4 (CLO) lets a host leave the roster only after a destruction record for its disk. The
  only gate for dropping the key is (b): server and volume destroyed in the retirement change, the
  volume confirmed gone (`terraform state list` shows no `hcloud_volume.workspaces["web-N"]`; the
  Hetzner volume list shows no `soleur-web-platform-data-web-N`), and the item-4 destruction record
  filed in the shape of `knowledge-base/legal/audits/workspaces-plaintext-destruction-record.md`.
  The old (a) query becomes a read taken before the destroy. Name the real destroy path (operator-local
  full-scope plan/apply in `apps/web-platform/infra` under the Doppler `prd_terraform` config, with the
  expected destroys listed); `apply-web-platform-infra.yml` has no retire target. "Keep the key" names
  its exit and states that the pooling gate (`A_roster_key_not_web_host`) stays shut until then.
  ADR-338 item 31 agrees with item 4.
- R6-3 (P3 code-quality, simplicity, architecture, security, test-design). The substitution copy keeps
  a `$(...)` body only when the body holds a `gh ... pr merge` in command position, not the substring
  `merge`. Rows in both suites: `BASE=$(git merge-base HEAD origin/main) gh pr merge 5`,
  `GH_TOKEN=$(<~/.merge_token) gh pr merge 5`, and `x=$(gh pr merge 5) && GH_TOKEN=$(gh auth token)
  gh pr merge 6` (specific reason / notice). The lib header lists `${X// /}` as a residual.
- R6-4 (P3 security, architecture). Scan hook: the plain copies' merge segment is never replaced by a
  substitution copy's. When the substitution copies hold more merges than the plain copies and the
  plain copies hold at least one, the hook denies ("merge one PR per command": the hidden merge cannot
  be scanned). The substitution copies supply the segment only when both plain segments are empty.
  Rows for both orders, with the dirty PR first.
- R6-5 (P3 security, architecture, performance, simplicity). Archive gate: no self re-run. In one
  process: plain copy has no merge and the substitution copy has one, so judge the substitution copy;
  substitution copy has more merges than the plain copy, so deny through the existing multi-merge rule.
  The substitution block runs only when the command contains both `merge` and `$(`. The network-budget
  comment and T93 describe a single census again.
- R6-6 (P3 security). Archive gate `_repo_pointers_all_parsed`: a repo or host operand containing `$`
  or a backtick is not parsed, so the merge reaches the deny arm instead of the proven-foreign exit
  (closes `GH_HOST=$(...)`, `GH_REPO=x/$(...)` and the pre-existing `GH_HOST=$H`). Row.
- R6-7 (P3 pattern, simplicity, security, agent-native, test-design). One stand-down helper in
  `lib/incidents.sh` (loaded before the anchor lib, so it exists when the anchor lib does not):
  bracketed prefix, `systemMessage` with the remedy (restore the lib from main or fix the source order;
  do not merge until the hook runs), a `printf` fallback when `jq` fails, and `emit_incident` with an
  empty command (no raw command text in the incident file). The archive gate stands down only for a
  command containing `merge`. The lib exports the merge regex and a merge counter; both hooks use them
  instead of inline copies. Rows: source order wrong (`gh_merge_anchor_ready` exits 1), the scan suite's
  lib-hidden control stubs `gh` and asserts the deny verdict, the archive suite's hidden-second-merge
  row asserts its specific reason. Term "quote-token copy" for `$_SCAN_Q`; stale comment at the
  segment fallback fixed.
- R6-8 (P3 performance). Scan hook: with no `$(` in the command the substitution copies equal the
  plain copies (no perl forks); the merge count is computed only after the gate opens.
- R6-9 (P3 code-quality, data-integrity). DSAR runbooks: every re-queue and the oversize UPDATE add
  `AND user_id IS NOT NULL`; the read-only SELECT returns `user_id IS NULL AS account_deleted`. The
  `failed-update-unknown` row's `completed` branch checks the bundle exists first (the worker removed it
  when its re-read saw `running`); when missing, a guarded `SET status = 'failed' ... WHERE status =
  'completed' RETURNING id`, then the re-queue. A sibling vocabulary block: every `dsar-export-*` op and
  every failure reason appears backticked in `dsar-export-failed-job.md`.
- R6-10 (P3 user-impact, code-quality, data-integrity, migration, legal, architecture, pattern,
  simplicity). The step-3.0 comment, the ledger JSDoc, ADR-338 items 29-30 and register PA-2 (f) /
  PA-36 (f): the revoke covers every pending invitation of a workspace being erased; "no other member"
  is measured at step 1.2, so a co-owner who joins during the drain loses invitations sent in that
  window, and a former co-owner's still-pending invitations are revoked too (no migration revokes a
  removed member's invitations). Correct, because the workspace is being erased; the stated reason
  changes, not the behaviour. `account-delete.ts` imports `DSAR_ACCOUNT_DELETED_FAILURE_REASON` (typed
  as a `DsarExportFailureReason`) if the import boundary allows; the one-element `["solo"]` loop in the
  account-delete test is inlined; one term, "kept-workspace path".
- R6-11 (P3 test-design, security). Direct-add sentinel: walk tracked files (`git ls-files`), so
  build output never counts; the table-write pattern includes `update`.
- R6-12 (P3 migration, data-integrity, pattern). Down refusal messages: 195 says "re-land the code;
  nothing finalizes while it is reverted"; 197 says "wait until the member leaves, or re-land the code
  (its finalize marks the request retained)". Test rows. Runbook Rollback: a blocking row whose owner
  still exists (an abandoned deletion) is listed separately with `workspace_tree_erasure_user_rows_gone`
  and removed with a guarded statement (`NOT ..._user_rows_gone(workspace_id) AND retained_reason IS
  NULL`, operator-authorized); a dev step (run the merge commit's down files on dev in the same order,
  delete dev's three tracking rows, expected drift-probe output). ADR-338 item 30 says 195, 196 and
  197 are frozen; `blobId` moves to a test helper and 195 gains its pin (16f99aaa).
- R6-13 (P3 agent-native). Late-member runbook row: no restore source exists; the member's next
  session on that host re-clones from the remote, and unpushed local work there is lost. The 30-day rule
  reads `extra.retained` from the Sentry event (or "more than one line, or any event with
  `extra.retained > 1`"). The vocabulary contract test adds the status probe's verdict words.
- R6-14 (P3 deployment). Plan AC-P6 freshness threshold `< interval '75 minutes'` (1 h refresh window
  plus two ticks), with the reason.
- R6-15 (CLO; P3 legal, data-integrity). PP 4.16 / GDPR 3.18 / DPD 10.3(b) + mirrors: an invitation
  left open stays usable until it expires, and whoever accepts it joins the workspace and can see what
  is kept for its members (ref #13453). The late-joiner clause says confirmation records "written
  before the request was marked as kept" (PA-39 (f) wording), in every place it appears. Item 18 names
  the record of what counts as controlled by Jikigai (#12983 / PA-1 (e)) and states how the owner
  workspace's "team member" co-members are classed; the backstop query also counts retained requests.

## Declined

- Exporting the vocabulary words as `as const` lists and typing every emit site (simplicity P3): the
  regex derivation has floors, a negative control and the R6-13 additions; a type migration across the
  reconciler is out of proportion here.
- Reducing the scan hook to the two substitution copies (simplicity P3): R6-4 needs the plain copies
  for the segment; R6-8 removes the cost.

## Units

- U6 (UI): R6-1 code and tests.
- C6 (hooks): R6-3 to R6-8.
- B6 (DSAR): R6-9.
- M6 (erasure code, tests, down files): R6-10 code and tests, R6-11, R6-12 code and tests.
- D6 (docs, after M6): R6-2, R6-10 ADR, R6-12 runbook and ADR, R6-13, R6-14, R6-1 plan entry.
- L6 (CLO, after M6): R6-10 register, R6-15, the #13453 note for R6-1.
