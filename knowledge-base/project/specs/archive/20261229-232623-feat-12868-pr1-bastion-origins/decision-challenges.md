# Decisions: #12868 step 4 PR 1 (bastion origins and start rule)

Two technical forks, sent to the CTO agent on 2026-12-29 (binding; it read the code only, no live state).

| Item | Class | Ruling |
|---|---|---|
| 1: How the replace route proves the new connector | technical | Ruled by CTO agent, 2026-12-29: a check of its own after READY, below |
| 2: Whether the start-rule alert pages | technical | Ruled by CTO agent, 2026-12-29: it pages (`issue_owners` with `ActiveMembers`), below |

## Fork 1: the connector check on the replace route

READY says nothing about the connector: the probe and the unit start warn without failing the boot.

- **Order:** `verify`, `cancel_poweroff`, `record_pin`, the connector check, `summary`, so a cancel in the poll never loses the
  pin. It runs on `!cancelled() && steps.verify.outcome == 'success'`. The condition of `cancel_poweroff` does not change.
- **Lock:** the function reads `tunnel-connector-holders.lock`. One holder records `not_a_holder`; an unreadable lock fails.
- **Pass:** at least one `tunnel_origin_probe` whose detail ends `missing=none` (`_emit` retries once, so "exactly one" could
  fail a good host); a well-formed connector id sent at or after the anchor; no `tunnel_connector_install`, `_probe`, `_start`
  or `_degraded` event (each fails at once); a `tunnel_connector_id` warning fails only when no valid id followed it; one more
  clean read about 30 s later.
- **Reads:** filtered on the server by stage and `host_id`; a full page is unread. An `unread` server id is looked up again
  with the pre-apply ids, else the check fails as unread; never bound by the host name alone. The id comes from
  `_bhrg_cg_sent_id` through a subcommand of the gate file. Only the id's first 8 characters are printed (public repository).
- **On failure:** the run is red, the host is NOT powered off, the pin is recorded. A connector on fewer origins still reaches
  `deploy.`, so a power-off would remove working redundancy.
- **Budget:** `timeout-minutes: 5` on the step, 300 s added to the kernel-currency replace row, the job stays at 61.
- **Summary:** a missing, failed, cancelled or unexplained outcome is red and says "host READY and running, connector not
  proven". "A green run means" names the connector. `_bbv_file_alert` is not called: its "did not reach ready" would be false.
- **Rejected:** folding it into the READY verdict (powers off a healthy host); a warning only (breaks the plan).
- **Dissent, kept:** with one live connector and no bastion id the F8 guard can refuse the next replace, and powering the
  bastion off is its documented way out. That stays a separate act on the owner's typed go; the failure text points to it.

## Fork 2: the start-rule alert

Exactly five stages: `tunnel_connector_install`, `_probe`, `_start`, `_id`, `_degraded`; never `tunnel_connector` or
`tunnel_origin_probe`. An empty trigger list (amended by the review ruling below; the first ruling said `event_frequency_count`,
which Sentry refuses), never `first_seen_event` (all boot stages share one issue group). A `frequency_minutes` no other rule uses. Reason: a boot-stage warning is sent once, and nothing else names the origin.
Dissent, kept: the web-platform DSN is public, so a forged event can page or use up the throttle window; the route check does
not depend on this rule.

## Review rulings (2026-12-29, on the full review panel's three dissents)

| Item | Class | Ruling |
|---|---|---|
| 3: Fork 2's trigger: Sentry refuses `event_frequency_count` on every create (#13559) | technical | Ruled by CTO agent, 2026-12-29: amended to `trigger_conditions = []`; an empty group always fires, so the stage filter is the only scope and `frequency_minutes = 65` throttles it |
| 4: The connector may start without the registry, against ADR-114 I1 | technical | Ruled by CTO agent, 2026-12-29: upheld. Requiring it would keep a working `deploy.` connector off whenever the registry is unreachable. ADR-114 I1 is amended, ADR-327 has the residual, the runbook has the case "only the bastion cannot reach it" |
| 5: V-4's texts said a bastion replace does not help | technical | Ruled by CTO agent, 2026-12-29: amended. They name the bastion rehearsal, which passes when the bastion is off or newer than the live connector; with no bastion server the guard says so (`absent`, web targets only) and claims no Sentry read |
| 6: The verification seat found two wrong runbook remedies and an id sender that could outlast its unit's 60 s start limit | technical | Ruled by CTO agent, 2026-12-29: fix all four findings in one commit, then the full panel again. The sender's wait is bounded to 20 s (about 57 s with two sends): the script is baked into `user_data`, so a later fix would need another replace. Dissent, kept: a refused local port now gets about 10 s of retries, not 20 |

## Ship ruling (2026-12-29)

| Item | Class | Ruling |
|---|---|---|
| 7: The step plan's probe reads a hostname that PR 2 creates, so preflight Check 10 cannot pass here | technical | Ruled by CTO agent, 2026-12-29: leave the plan path out of the PR body, record Check 10 as skipped with the hand-run result (curl exit 6), and say so in the body. PR 2's probe stays as it is and must pass after that PR's apply. Dissent, kept: a skip is quieter than a declared waiver, so the PR body and the ship summary must both name it |
