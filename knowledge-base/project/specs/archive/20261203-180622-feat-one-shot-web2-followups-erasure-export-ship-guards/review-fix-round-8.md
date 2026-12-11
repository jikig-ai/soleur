# Review fix round 8 (first targeted re-review after the second escalated panel, c86d565c94..697af05cc1, 16 seats)

Seat reports: /var/tmp/review-13387-fr7-*.md where written; all are summarised in the session scratchpad fr7p/.
Scan gate: `ok engine=mixed files=26 rules=219 findings=107 scanned=6 unscannable=0` (first attempts were
refused: semgrep-core was SIGKILLed while /tmp tmpfs held 12 GB of stale scratch from other sessions; the
operator approved deleting the stale folders, then the gate passed). The SAST seat found the 16 findings on
added lines to be intentional test fixtures. Anti-slop: two pre-existing BRAND-NONZERO-CORNER class strings
(the same strings are on main). gdpr-gate: no schema or new personal data in the round.

No P1. Three P2s, all in "Retiring a web host": the expected plan misses the Inngest host's network
attachment and Redis volume attachment (always replaced with it), the web-2 heartbeat and the deploy
workflow's web-2 steps (one of them fails every later infra apply once web-2 is gone), and the advice to
move the tunnel connector has no working route (the flag reaches a host only at creation, and web-1 cannot
be replaced). That section has drawn P2s in three rounds running while no retirement is planned: a
hand-kept list of what a retirement destroys and replaces will keep being wrong. This is a fix round; its
verification is the second targeted round.

## Rulings

- R8-1 (P2 architecture, deployment x2; P3 deployment). "Retiring a web host" stops prescribing a
  retirement. It states the invariant (ADR-338 item 4: a host leaves `SOLEUR_HOST_ROSTER` only after its
  server and `/workspaces` volume are destroyed and the destruction record is filed) and that retiring a
  web host is not supported until #13458 ships a reviewed dispatch target that derives the destroy and
  replace set from the plan, runs it on the PR head before merge, and handles the tunnel connector. Until
  then the host keeps its roster key and the pooling gate (`A_roster_key_not_web_host`) stays shut. The
  facts the reviewers gathered (the always-replaced Inngest server, network attachment and Redis volume
  attachment; the proxy certificate; the web-2 heartbeat; the deploy workflow's web-2 steps, including
  the SSH forward that exits 1 when web-2 is absent; the tunnel connector reaching a host only at
  creation and web-1 not replaceable) go on #13458. ADR-338 item 31 and the plan follow. The roster-edit
  commands (step 5) stay, as the last step after the destruction record.
- R8-2 (P3 security regression, simplicity, performance). Archive gate: the plain copy's merge flag and
  count come from the same continuation-joined text the substitution copy is built from, so a merge that
  a continuation hides cannot cancel a hidden one. One escape-aware join in the lib (a backslash-newline
  is a continuation only when the backslash is itself unescaped), used by both hooks, run only when the
  command contains a backslash-newline. Rows in both suites: `echo \<NL>gh pr merge 1; GH_TOKEN=$(t) gh pr
  merge 2` and `echo a\\<NL>gh pr merge 5; GH_TOKEN=$(t) gh pr merge 6`.
- R8-3 (P3 code-quality). `_MERGE_END` includes `<` and `>`; rows `gh pr merge>log` in both suites.
- R8-4 (P3 performance, code-quality, pattern, test-design). Stand-down: the `merge` test reads only the
  command (jq where available, the `"command":"..."` field otherwise), not cwd, transcript path or
  description. The archive gate's hook-input-missing path stands down through `hook_stand_down`. The
  scan hook's fallback text says "lib/incidents.sh missing or lacks hook_stand_down". Rows: scan hook with
  `lib/hook-input.sh` absent and with no jq on PATH, each with a non-merge control; readiness exits 1 after
  `unset -f gh_merge_subst_copy` and after `unset _MERGE_END`. One hatch phrase in the archive gate. The
  tails comment says the census readers rely on the gate's terminator having matched. The
  `gh pr merge 5; ...` rows are relabelled as argument-parsing rows.
- R8-5 (P3 legal, code-quality). `invite/[token]/page.tsx` comment: the routes keep the user-id leg and
  refuse before the RPC, whose email check is NULL for an anonymised row (#13453).
- R8-6 (P3 user-impact, pattern). The signed-out email-removed card gets a neutral link to `/` and hides
  the expiry line; its element id is `invite-unavailable-notice`. The gating test keeps its check that no
  link points to sign-up or sign-in. As implemented the link goes to `https://soleur.ai` ("Learn about
  Soleur", as the shared-document error card does): `/` redirects a signed-out visitor to `/login`.
  R8-2's first row: once joined, `echo \<NL>gh pr merge 1` is an echo, so PR 2 is the only real merge;
  the row asserts the archive gate checks PR 2 (it checked PR 1 at HEAD) rather than a hidden-merge deny.
- R8-7 (P3 simplicity, pattern, performance). One `readInvitationForIdentity` in
  `server/workspace-invitations.ts` does the read, the PGRST116 split, the Sentry report and the 503/404
  for both routes; decline looks up the caller's email only when the invitation has one. The shared table
  stays the pin.
- R8-8 (P3 simplicity, pattern). `git-blob-id.ts` stops claiming to be the only copy; the content
  vendor-drift test imports `gitBlobSha` from it. The server's `gitBlobSha` stays separate on purpose (a
  fake does not share the formula of the code under test), and the comment says so.
- R8-9 (P3 architecture). `dsar-failure-reason.ts` leads with the runtime reason (account deletion stays
  out of the export worker's import graph) and calls the other a type-only cycle.
- R8-10 (P3 migration, data-integrity, deployment, test-design). Rollback runbook: the 195 cleanup runs
  at any point before 195.down (after 196.down, drop the `retained_reason` conjunct); it drops the
  co-member condition (no reconciler version picks up a request whose owner still exists); "the deletion
  did not complete: the owner's rows still exist"; before the delete, record each affected request
  (`requested_at` and a hashed id) on the revert-period issue so the deletion is retried after the code
  re-lands. Drift probe: `t0` taken 60 seconds early, the watched run may be the cron's dispatch (either
  reads dev after the downs), and a `cancelled` conclusion re-runs the poll. A contract-test row requires
  the guards on every production DELETE in the runbook and `-c dev` on the dev-only delete.
- R8-11 (P3 test-design). Direct-add sentinel: the walk runs against a temporary git repo holding an
  ignored `dist/x.ts` naming the RPC, with an un-ignored copy as the positive control.

## Declined

- Splitting `isIntendedInvitee` into a client-safe leaf module (architecture, advisory): every caller is
  server-side.

## Filed

- #13481: `pre-merge-rebase.sh` keeps a third merge anchor outside `lib/gh-merge-anchor.sh` (pattern P3,
  pre-existing).

## Units

- U8 (invite): R8-5, R8-6, R8-7.
- C8 (hooks): R8-2, R8-3, R8-4.
- M8 (code and tests): R8-8, R8-9, R8-11.
- D8 (docs and the reconciler contract test): R8-1, R8-10.

## Verification (second targeted round, 697af05cc1..241232d6c8, 15 seats)

Scan gate: `ok engine=mixed files=21 rules=219 findings=104 scanned=6 unscannable=0`; the SAST seat found the 10
findings on added lines to be test fixtures or intentional shellcheck codes. Every ruling landed (git-history
seat). No P1 or P2 from any seat, so the review closes here; a fix now would be a third targeted round and
escalate to the full panel again, for P3s only. The P3s are filed:

- #13486: the accept-invite email's workspace name (pre-existing on `main`; R8-7 made the wrong shape a declared
  type), `readInvitationForIdentity` column typing, the accessible-description assertion, the
  `repo-wide-suites.ts` comment.
- #13487: the rollback cleanup's earliest safe point, the public hashed ids (CLO to rule), the re-land follow-up
  step, an exact-WHERE contract test, and conditional wording for the pooling gate.
- #13456 (comments 7385241914, 7385248629): the continuation join's quote, heredoc and split-word residuals in the
  archive gate, the unused replacement parameter, and `gh pr merge>log 5` losing its PR number.
