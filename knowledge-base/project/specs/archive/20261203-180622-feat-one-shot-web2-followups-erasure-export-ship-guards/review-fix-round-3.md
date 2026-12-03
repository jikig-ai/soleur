# Review fix round 3 (fix-round panel on e1cf398eeb..850a275566, 11 seats)

Seat reports: /var/tmp/review-13387-fr2-*.md where the seat could write one; agent-native and
legal-compliance-auditor are summarised in the session scratchpad (fr2/). Rulings are the lead's
(hr-technical-fork-is-not-an-operator-question) unless marked CLO.

## Rulings

- R3-1 (hosts table only written on reap; data-integrity P2, migration P2, performance P2,
  architecture P3). A heartbeat: new service-role RPC `touch_workspace_tree_erasure_host(p_host_key)`
  in migration 196, written cheaply (plain `UPDATE ... WHERE host_key = $1 AND last_seen_at <
  now() - interval '1 hour'`, then `INSERT ... ON CONFLICT (host_key) DO NOTHING`; never
  `ON CONFLICT DO UPDATE ... WHERE`). The reconciler calls it at the start of every tick once the
  host identity is verified and the key matches `^web-[0-9]+$`, before the roster checks, the
  pause and the root proof. A heartbeat failure is a `reasons=` word, never a tick abort. The
  finalize guard window stays 24 h. Integration row: an outside host seen only through its
  heartbeat makes a stale-roster finalize return 0. ADR-338 item 14 and the 196 header say
  "running ticks", not "reaped".
- R3-2 (paused tick skips the age read; agent-native P2, deployment P2). Step 5 (age read and
  the 20d/28d escalations, `request-stale-owner`) is read-only and runs on paused ticks too,
  with the pause reason as `last_reason`. Comments in the reconciler and feature-flags and the
  ADR-338 line corrected. Test: paused tick plus an owner-gone request older than 20 days sends
  `escalation-20d`.
- R3-3 (escalations do not reach the probe; deployment P3). The tick line's `reasons=` gains
  `escalation_20d`, `escalation_28d` and `stale_owner` when those fire, so the probe reports
  DEGRADED; runbook rows added.
- R3-4 (DSAR claim stamp failure leads to an unfenced failed write; code-quality P2). With no
  stamped token the worker writes nothing to the row: it logs, mirrors to Sentry and leaves the
  row to the startup reset. Test: the stamp throws while another worker's token is on the row;
  nothing is written and no email goes out.
- R3-5 (member joins after the step-3.0 re-read; data-integrity P3, migration P3, code-quality
  P3, user-impact P3, legal P3). Close the window, then cover the residue:
  (a) before the step-3.0 re-read, account-delete revokes the pending invitations of its own
  workspace (`workspace_id = userId`), if the accept path refuses a non-pending invitation under
  a row lock (verify migration 075/090 before relying on it; if it does not, say so and skip (a));
  a revoke failure refuses the deletion, as a membership-read failure does.
  (b) finalize (or the reconciler) marks a request retained with `workspace_has_members` when the
  owner's user rows are gone and a member row exists, so no request stays open forever and
  `request-stale-owner` stops firing for it.
  (c) migration 196's down file also refuses while a non-retained request has a member row.
  Legal wording follows what (a) actually achieves (CLO).
- R3-6 (canary predicate; architecture P3, code-quality P3). host-identity exports
  `isProdHostRun(env)`; the reconciler decides "prod web run" from it alone. Test: prod env,
  verified `web-host-key`, id `hetzner-3` reaches identity-unverified with a tick line.
- R3-7 (`service_unavailable` prints `root=ok`; agent-native P3). Set `root=skipped`; test row.
- R3-8 (DSAR residue; performance P3 x2, code-quality P3 x2, test-design P3 x2, user-impact P3).
  Completed-update error re-reads the row under this worker's token and, when completed, sends
  the ready email and returns. `bundlePathHeldElsewhere` takes the claim token: keep only on
  `completed`, or `running` under another token; remove on `delivered`, `expired`, `failed`. The
  ready and failed emails are bounded at 15 s. The `rowCallSignal` comment is narrowed to the
  calls inside `runExport`; the claim call stays unbounded on purpose (performance seat: a
  cancelled claim that committed strands the job). The README skips the co-member line for the
  `shared_with_members` case. The strict fakes refuse unexpected `select()` column lists. Tests:
  catch-path `released`, held-elsewhere read error, re-claim during upload.
- R3-9 (merge hook residue; security P3 x3, code-quality P3). One continuation-joined copy of
  `$SCAN` feeds the entry gate, `MERGE_SEG` and `PR_REF`. The `cd` check decodes the first word
  of each segment and admits `command`, `eval`, `builtin` and `env -C`/`--chdir`. `MERGE_SEG_Q`
  is anchored in command position as `ship-kb-archive-gate.sh` `_merge_args` does. Comments say
  only what the code does.
- R3-10 (R5 `run_name_unbound` says the path is spent; agent-native, code-quality, deployment
  P3). That arm drops the spent-path suffix and says to fix the run-name template; test row.
- R3-11 (account-delete log carriers; security P3, architecture P3). The warn lines in the
  erasure path that log a raw `userId` or a full `userIdHash` move to the hash prefix where the
  logger call is in this PR's scope; the comment and the PA-39 (c) sentence name exactly what
  each line carries.
- R3-12 (worktree-manager tests; test-design P3 x2). U12d (move-back also refused, no nested
  partial left); the `rm`/`mv` stubs match the modelled argv and refuse anything else.
- R3-13 (runbook and ADR; deployment P3 x8, agent-native P3 x4, migration P3 x2, data-integrity
  P3, architecture P3). `extra.cause` per reason; flip preview only after the create write;
  rollback step 5 deletes only the tracking row of a down file that exited 0; state when the down
  files refuse; a revert-period step (tracking issue with open count and oldest age, D28 cure);
  the counter override set inside the session (`SET ...`), not `PGOPTIONS` through the pooler;
  the status probe taken from the merge commit after a revert; bearer token on curl's stdin
  config; the retained-count query also returns `rolbypassrls` and treats false as unknown;
  `root_skipped` row; ROOT_UNVERIFIED and PAUSED rows point at both reason tables;
  `request-stale-owner` causes including a member row; during a Flagsmith outage the stop is a
  redeploy (fresh process starts paused).
- R3-14 (legal; legal-compliance-auditor P2 + P3 x3, user-impact P3, CLO). Compliance-posture
  row #13366 says an unreadable store fails the job with `workspace_source_unavailable` and emails
  the subject. The L2 replacement promise goes into that row's close condition. A lawful-basis
  sentence for the retained row (PA-39, GDPR §10 item 14, migration 196 header), marked as a CLO
  working position. The "gains one while the deletion runs" wording matches R3-5 (a). #13419 gains
  the "ask before you delete" pointer for the shared-workspace dialog.

## Declined

- Moving the held pause value into the flags module (architecture P3): two consumers with
  different hold semantics; the runbook states the outage stop instead.
- Timeout on the DSAR claim RPC (code-quality P3): see R3-8.

## Units

- A3 (erasure code): R3-1, R3-2, R3-3, R3-5 (a)(b)(c), R3-6, R3-7, R3-11, with tests.
- B3 (DSAR): R3-4, R3-8, with tests.
- C3 (hooks/scripts): R3-9, R3-10, R3-12, with tests.
- D3 (docs, after A3): R3-13 and the ADR-338 lines.
- L3 (CLO, after A3): R3-14.
