# Review fix round 7 (second escalated full panel, 8e7d372a7d..c86d565c94, 15 seats)

Third targeted verification escalated to the full class panel over the cumulative fix diff. Seat reports:
/var/tmp/review-13387-fr6-*.md where written; all are summarised in the session scratchpad fr6p/. Scan gate:
`ok engine=mixed files=67 rules=219 findings=184 scanned=16 unscannable=0`; the SAST seat triaged 31
findings on added lines (all test fixtures, intentional SC2016/SC2123, or SC1091 notes) and 153 on untouched
lines. No P1. Three P2s, so this is a fix round; its verification is the first targeted round after this panel.
Rulings are the lead's unless marked CLO.

## Rulings

- R7-1 (P2 user-impact; P3 code-quality). The invite page checks `!isAuthenticated` before the
  email-removed branch, so a signed-out visitor to an anonymised invitation (the kept-workspace path keeps
  it open on purpose) is asked to create an account and only then learns it cannot be accepted. The
  email-removed state is decided before the auth branch and shows the notice with no signup or sign-in
  link. Gating test row: signed out, email removed, no signup link. Copy: "Ask an owner of this workspace
  to send a new one." (the inviter is usually the deleted account). `inviteeEmail` is typed
  `string | null` end to end instead of the `""` sentinel; the duplicated dashboard link shares one
  className.
- R7-2 (P2 deployment). "Retiring a web host" step 2's expected plan is false for every retirement:
  dropping a key from `var.web_hosts` always replaces `tls_self_signed_cert.proxy_server[0]` (SANs from
  every host, `proxy-tls.tf`) with `doppler_secret.proxy_tls_cert`, and `hcloud_server.inngest` (its
  user_data carries `web_host_private_ips`, `inngest-host.tf`, no `ignore_changes` by design); web-2 is
  also pinned by name in `outputs.tf` and `server.tf`. The full-scope plan runs on the retirement PR's
  head BEFORE merge, so any stop happens before `main` changes. The runbook lists the always-replaces and
  who handles them (the inngest replace is a cron-outage window: maintenance window, as `inngest-host.tf`
  requires), the web-2-pinned resources and outputs the PR must remove or re-point, and keeps "any other
  destroy or replace: stop". Step 5 gives the roster edit as commands: read with `doppler secrets get
  --plain | jq -c .`, `jq -c 'del(.["web-<N>"])'`, `doppler secrets set` with stdout discarded, a
  separate read-back, expected key set = `var.web_hosts` keys; operator go. #13458 gains the replaces.
- R7-3 (P2 CLO; P3 architecture, data-integrity). Article 30 register PA-2 (f) and PA-36 (f) and the
  compliance-posture #13364 row say a failed read reaches the RPC unchecked; false since 0f3609ea7e.
  Replace with: a failed read returns 503 (mirrored to Sentry, op `accept.read-invitation`) and a
  missing row 404, so the RPC is never reached without the check (route, pinned by
  `test/server/workspace-invitation-identity.test.ts`); #13453 stays open for the RPC's own check and
  for revoking at anonymisation. Same wording in both documents; grep plan/ADR/runbooks for the same
  stale clause.
- R7-4 (P3 pattern, data-integrity, security, code-quality). decline-invite has the read-failure skip
  accept-invite had. One `isIntendedInvitee(row, userId, email)` in `server/workspace-invitations.ts`
  used by accept, decline and the invite page; decline gets the same 503 (Sentry,
  `decline.read-invitation`) / 404 handling; both routes reject a non-UUID `invitationId` with 400
  `invalid_body` before the read (caller text never reaches Sentry). One shared test table drives both
  routes. The accept comment "Mirrors decline-invite" becomes true. The 503 row asserts
  `reportSilentFallback` was called with the op; the 404 row asserts it was not; the with-email
  anonymised row is labelled a control.
- R7-5 (P3 user-impact, agent-native, architecture). `invitation_read_failed` joins the transient group
  in `reasonToMessage` and the test's `emitted` list.
- R7-6 (P3 security). Hooks: the `$((...))` branch of the substitution copy keeps a body that holds a
  merge in command position (same check as `$(...)`), so a fake arithmetic merge cannot cancel a real
  hidden one in the count. Row in both suites (`echo $((gh pr merge 1)); GH_TOKEN=$(t) gh pr merge 2`).
- R7-7 (P3 security). The R6-8 / R6-5 shortcuts test the continuation-joined text, not the raw command,
  so `GH_TOKEN=$\<newline>(gh auth token) gh pr merge 5` builds the copy. Row in both suites.
- R7-8 (P3 simplicity, pattern). One terminator: the lib exports `gh_merge_has` (and the end pattern
  `([[:space:];&|)]|$)`), used by both hooks' gates and `gh_merge_count`; rows for
  `gh pr merge 5; echo ok`, `gh pr merge 5&&git pull`, `(gh pr merge 5)`. The archive gate's three
  inline anchors (`_merge_args`, `_operand_hits`, `_inv_hits`) are `${_MERGE_RE}` plus one named tail.
- R7-9 (P3 code-quality, architecture, pattern, simplicity). The archive gate's stand-down call gets the
  scan hook's `declare -F hook_stand_down` guard and printf fallback; both fallback texts say
  "lib/incidents.sh lacks hook_stand_down (out of date)". The scan hook's jq-missing and
  hook-input-missing paths use `hook_stand_down` when defined; `incidents.sh` stops claiming to be the one
  way a hook stands down. The archive gate's hidden-merge deny carries `reason=hidden_merge` and one hatch
  phrase. The README states that the scan hook tests quote-blanked text and the archive gate raw text for
  the stand-down `merge` check. `_n_plain` becomes a flag.
- R7-10 (P3 test-design, performance). Test rows: T53f (mirror of T53e, plain merge first); the R6-6 rows
  assert the deny arm's reason text; `gh_merge_anchor_ready` exits 1 after `unset -f gh_merge_count`;
  the no-re-run check counts gh stub calls instead of grepping one spelling; a perl shim logs when
  `_GH_SUBST_MERGE_RE` is set, so a command with no `$(` never builds the copy (positive control with
  `GH_TOKEN=$(gh auth token) gh pr merge 5`).
- R7-11 (P3 code-quality, architecture, simplicity). `dsar-failure-reason.ts`: the header gives the true
  reason (`dsar-export.ts` imports `notifications.ts`, so the reverse import would cycle, and the split
  keeps account deletion out of the export worker's graph). The reasons are an `as const` tuple with the
  type derived from it; the vocabulary test imports the tuple (no regex parse, no second regex); the
  export test imports from `dsar-failure-reason` and the re-export in `dsar-export.ts` goes.
- R7-12 (P3 test-design, simplicity). Direct-add sentinel: drop the `check-ignore` loop; assert the walk's
  file list is a subset of `git ls-files --cached --others --exclude-standard`.
- R7-13 (P3 pattern). `blobId` calls the existing `gitBlobSha` (one formula); the 187 test uses it.
- R7-14 (P3 migration, deployment, agent-native). Rollback: 195.down's message says "re-land the code,
  or clear abandoned deletions (runbook: Blocking requests)"; Blocking requests gains the 195 case
  (rows with `retained_reason IS NULL`, no co-member, owner still in `auth.users` or `public.users`),
  written with inline `EXISTS` checks because 197.down drops the helper, guarded delete, operator go.
  Dev step: when a dev down refuses on dev ledger rows, dev-only delete of dev's ledger and counter rows
  (operator go) before 196 and 195. The drift-probe dispatch records the time and waits for a
  `workflow_dispatch` run created after it. ":527-528" says the retained row blocks 196.down until #13418
  erases that workspace. Test row for the 195 text.
- R7-15 (CLO P3). `account-delete.ts` step-3.0 comment: the accept route, the RPC's only caller, refuses a
  NULL-email invitation and never calls the RPC on a failed or empty read; #13453 closes it in the
  database.
- R7-16 (P3 git-history). ADR-338 item 30 and this file record two edits R4-1 did not: verify/196 dropped
  its composite-index row (verify files run after every migration; the check moved to verify/197), and
  196.down gained a refusal while 197 is applied. `session-state.md` Work Phase states the applied set
  (195-197 on shared dev, 198 next free).

## Declined

- Dropping `gh_merge_anchor_ready`'s `<rtk-atom>` parameter (simplicity P3): cosmetic; T51d pins the
  source-order failure either way.
- Early exits before the hooks' first perl pass (performance P3, pre-existing, latency only): filed as a
  follow-up with the incidents.sh line-number exemption (architecture P3, pre-existing).
- The `Revoke`/`Cancel` wording (pattern P3): the plan entry says "Cancel (revoke)" once; no code change.

## Filed

- #13465 (pre-existing, data-integrity P3): `anonymise_workspace_invitations` (085) matches only
  `inviter_user_id`, `invitee_user_id` and `revoked_by`, so an invitation sent by email before the
  invitee signed up keeps their email after their account deletion.
- #13466 (pre-existing, architecture and performance P3): boundary-prefix census exempts `incidents.sh` by line
  number; merge hooks run perl before their first cheap exit.

## Units

- U7 (invite UI and routes): R7-1, R7-4, R7-5.
- C7 (hooks): R7-6 to R7-10.
- M7 (code, tests, down file): R7-11, R7-12, R7-13, R7-14 code and test, R7-15.
- D7 (docs, after M7): R7-2, R7-14 runbook, R7-16 ADR.
- L7 (CLO): R7-3.
