# Review fix round 5 (targeted re-review of round 4, eb39207ec0..0f9bfc79d2, 15 seats)

First targeted round after the escalated full panel. Seat reports: /var/tmp/review-13387-fr4-*.md where
written; all are summarised in the session scratchpad fr4p/. Scan gate: `ok files=34 findings=93
scanned=9 unscannable=0`; the SAST seat found all 93 false positives and noted `.sql` is outside the
scanner's classified inputs (read by the migration, data-integrity and security seats instead).
Rulings are the lead's unless marked CLO.

## Already fixed

- R5-0 (P1, migration seat). CI run 47097347601 applied 197 to shared dev at 1d7414dd8e (blob
  86d0e9b5); the L4 commit then edited one header comment. Restored byte-identical and pinned by blob
  in the 197 shape test (f80bb4610e). From here on, a forward migration that any CI run has applied is
  frozen, comments included; changes ship as a new number. Down and verify files are not ledgered.

## Rulings

- R5-1 (P2 code-quality; P3 data-integrity, architecture). Workspaces can have several owners (ADR-073,
  mig 117; 075 lets any owner invite, including role `owner`), so revoking every pending invitation of
  the workspace on the kept-workspace path cancels co-owners' invitations, and the comment's premise
  ("only an owner creates one" = the deleted user) is false. 197 is frozen, so the predicate cannot
  change there. Ruling: account-delete calls `revoke_invitations_and_read_members` on the SOLO path
  only (no other member at step 1.2: no co-owner exists, so every pending invitation of the workspace
  is the deleting user's or an anonymised inviter's). The kept-workspace path makes no step-3.0 call:
  the request is already RETAINED at step 1.3 and nothing on that path is reaped. The invitations the
  deleting user sent to the kept workspace stay pending with the invitee email nulled by
  anonymisation, which is the pre-existing 090 bypass already tracked in #13453 (whose fix closes it
  for every path); #13453 gains that note. #13418 gains: its erase condition must require
  `workspace_tree_erasure_user_rows_gone` and must also cover retained requests whose workspace has
  no member left. Comments, ADR-338, the plan, runbooks and the legal texts (PP 4.16, GDPR 3.18,
  DPD 10.3(b), mirrors, register rows) say the revoke runs when no other member remains. The 197
  function's database COMMENT and header item 8 overclaim and cannot change; ADR-338 records that.
- R5-2 (P2 security). An unquoted `$(...)` or `$((...))` in an assignment value or launcher argument
  escapes both merge hooks with no scan and no notice (`GH_TOKEN=$(gh auth token) gh pr merge 5`,
  `env GH_TOKEN=$(...) gh pr merge 5`, `timeout $((60)) gh pr merge 5`). The shared lib normalises
  each non-nested `$(...)`/`$((...))` to one placeholder word in a copy that the entry gate also
  matches (either copy opens the gate). Rows for the three forms in both hook suites.
- R5-3 (P3 architecture, agent-native, test-design, pattern, simplicity). The lib-missing / wrong
  source order branch exits 0 with stderr only. Move the check into the lib as
  `gh_merge_anchor_ready`; each hook, when it fails, calls `emit_incident` when loaded and prints a
  `systemMessage` before exit 0. One row per suite with the lib hidden. The lib header names only the
  two consumers and lists `ship-unpushed-commits-gate.sh`, `pre-merge-rebase.sh` and `guardrails.sh`
  as keeping their own anchor without gh global flags (follow-up issue). The scan hook prints a
  notice when a command holds more than one merge (only the first is scanned); test row. The
  boundary-prefix census comment points at the lib.
- R5-4 (P2 deployment; P3 agent-native). "Retiring a web host": a web-N (N >= 2) host keeps
  `/workspaces` on `hcloud_volume.workspaces[key]` with `prevent_destroy`, so destroying the server
  does not erase the copy. Before the roster drop, every open owner-gone request must carry the
  retiring host's done row (open_ages `missing_host_keys` no longer names it), or the server and its
  volume are destroyed together in the retirement PR and the volume is confirmed gone; a detached or
  state-removed volume is not destroyed. Name `var.web_hosts`, `apply-web-platform-infra.yml`, the
  `[ack-destroy]` steer and lb-weight-gate Condition A. ADR-338 mirrors.
- R5-5 (P3 user-impact). DSAR: an errored `failed` UPDATE whose re-read finds `failed` sends the
  failure email even when account deletion wrote it (`account_deleted_during_export`). The re-read
  selects `failure_reason` and skips the email for that reason; test row.
- R5-6 (P3 code-quality, agent-native). DSAR runbook: the `dsar-export-failed-update-unknown` row
  says the aborted UPDATE may commit after the re-read: `failed` → send the failure email by hand or
  re-queue; `completed` → send the ready email; nothing is owed only for `pending`, `delivered` or
  another claim. The re-queue is one guarded statement run through Doppler
  (`... WHERE id = '<job-id>' AND status = 'running' AND started_at < now() - interval '30 minutes'
  RETURNING id`, one row expected), not a dashboard UPDATE; the redeploy command is named.
- R5-7 (P3 test-design, architecture, security, legal). The direct-add sentinel: each named RPC must
  exist as `CREATE ... FUNCTION public.<name>` in the migrations (the phantom
  `add_workspace_member_attestation` goes); the walk covers every source root except node_modules,
  test, e2e, .next, with a positive control; a pattern for `.from("workspace_members").insert|upsert`;
  a migration-text row that the latest `invite_workspace_member` still requires `role = 'owner'` (it
  is granted to `authenticated`, so a browser can call it).
- R5-8 (P3 test-design, migration). The rls-fuzz 197 down-guard row gains the missing arms (a
  non-retained request with no member row passes; the owner's own member row only passes), and its
  positive control asserts first, inside the transaction, that no other such row exists (skip with a
  message when shared-dev residue does).
- R5-9 (P3 pattern). A 197 shape-test row that the member half of owner-gone is textually identical in
  `list_open`, `owner_gone` and `open_ages` (197 is frozen; the test pins the three copies).
- R5-10 (P3 deployment). The 197 down refusal message stops telling the operator to "run finalize";
  it says to wait until the member leaves or the reconciler marks the request retained. Runbook step
  agrees.
- R5-11 (docs; P3 deployment, user-impact, data-integrity, agent-native, performance, git-history,
  security). Plan Rollback: the App slice names verify/195-197, and item 4 says a slice revert removes
  the migration and verify files (runbook steps 3 and 5 agree). AC-P1 requires `RECONCILER_OK`; new
  AC-P6 reads the hosts table freshness through `ro_query`. Plan User-Brand Impact and the reconciler
  runbook: the 24 h `request-stale-owner` claim covers the solo path only. Runbook row for
  `request-retained-late-member`: an action (30-day retained count above one, or #13453 open:
  investigate the join path) and the per-host divergence (hosts that already reaped lack the tree;
  restore or re-clone there). ADR-338: item 9 says the helper runs once per row (not inlined); item
  24 names the real direct-add RPC; the 196 header is historical (objects it lists live in 197); the
  197 function COMMENT overclaims. A contract test asserts every closed reason word, Sentry kind and
  cause appears backticked in the runbook.
- R5-12 (CLO; P3 legal). Compliance posture and register PA-2 (f) / PA-36 (f): a member can join after
  the last read through a new invitation or an owner's direct add over PostgREST
  (`invite_workspace_member` is granted to `authenticated`); finalize marks either retained. PP 4.16 /
  GDPR 3.18 / DPD 10.3(k) + mirrors: for a late joiner the confirmation records of servers that had
  already deleted their copy are kept with the retained row; item 18 (a) covers them. Item 18's
  trigger reads "an account not controlled by Jikigai", with a count-only backstop query. R5-1's
  wording change.
- R5-13 (P3 simplicity). One line at the late-commit ready branch stating that nothing after the
  ready email can throw. `timestamptzKey`'s `seconds` is renamed `epochMs`.

## Declined

- Replacing `timestamptzKey` with a server-side claim filter, and merging the failed-path re-read with
  `bundlePathHeldElsewhere`'s read (simplicity, pattern, performance P3): a rare cleanup path; the
  PostgREST spelling is pinned by the test fake; R5-13 fixes the misleading name.
- Dropping `revoked` from the wrapper's validation (simplicity P3): a malformed answer fails closed by
  design; the field is part of the 197 contract.
- Shortening the step-3.0 comment and the unverified-path helper (simplicity P3): cosmetic; R5-1
  rewrites that comment anyway.
- A signal when the kept path's members all leave before reap (data-integrity, architecture P3):
  with R5-1 the kept path makes no read; #13418 carries the condition.
- `retained_partial` from finalize (data-integrity P3): 197 is frozen; the runbook row (R5-11) states
  the divergence.
- Alert rules for `dsar-export-claim-stamp` and `dsar-export-failed-update-unknown` (agent-native P3):
  stays a disclosed gap in the PR body; Terraform alert rules ride a separate infra apply.

## Units

- M5 (erasure TS and tests): R5-1 code and tests, R5-7, R5-8, R5-9, R5-10.
- B5 (DSAR): R5-5, R5-6, R5-13.
- C5 (hooks): R5-2, R5-3.
- D5 (docs, after M5): R5-4, R5-11, R5-1 doc follow-through.
- L5 (CLO, after M5): R5-12, R5-1 legal follow-through, the #13453 and #13418 comments.
