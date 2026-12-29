# Decisions: #12868 step 4 PR 1 (bastion origins and start rule)

Two technical forks, sent to the CTO agent on 2026-12-29 (binding; it read the code only, no live state).

| # | Fork | Class | Ruling |
|---|---|---|---|
| 1 | How the replace route proves the new connector | technical | Ruled by CTO agent, 2026-12-29: a check of its own after READY, below |
| 2 | Whether the start-rule alert pages | technical | Ruled by CTO agent, 2026-12-29: it pages (`issue_owners` with `ActiveMembers`), below |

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
`tunnel_origin_probe`. `event_frequency_count` with value 0 over 1 h, never `first_seen_event` (all boot stages share one issue
group). A `frequency_minutes` no other rule uses. Reason: a boot-stage warning is sent once, and nothing else names the origin.
Dissent, kept: the web-platform DSN is public, so a forged event can page or use up the throttle window; the route check does
not depend on this rule.
