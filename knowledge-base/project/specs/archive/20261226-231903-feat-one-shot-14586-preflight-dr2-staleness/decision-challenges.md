# Decisions: preflight dr2 scope and git-data replace check (#14586)

## Decision Classes

| Item | Class | Ruling |
| --- | --- | --- |
| An unfinished apply-web-platform-infra dispatch run | technical | Ruled by CTO agent, 2026-12-26: `unverified` without reading its jobs - it may still apply, and `f7_no_inflight` already reads it as `bad` |
| `git_data_host_create` | technical | Ruled by CTO agent, 2026-12-26: counts like a replace - a birth also produces a host the arm never dialled |
| Re-run attempts | technical | Ruled by CTO agent, 2026-12-26: read `filter=all`, do not refuse on `run_attempt > 1` - `filter=latest` could hide an apply made in attempt 1 |
| A run lacking a git-data job, or a non-skipped job without exactly one apply step (includes a cancelled run with zero jobs) | technical | Ruled by CTO agent, 2026-12-26: `unverified`, cleared by a new arm run - zero jobs also looks like an incomplete API answer |
| What counts as applied, and when | technical | Ruled by CTO agent, 2026-12-26: any step conclusion but `skipped`, ended at or after the arm's `started_at`; a null or unreadable end counts as after; `bad` ahead of `unverified` - a failed or cancelled apply may already have destroyed the host |
| dr2 stays `bad` for a boot that held the jump and was drained | technical | Ruled by CTO agent, 2026-12-26: leave it, name the way out in the header - excusing outside events needs a record of holder periods that does not exist, and could hide a breach |
| `_arm_load` re-derives every line, so expired logs make both items `unverified` from about 2027-03-12 | technical | Ruled by CTO agent, 2026-12-26: follow-up on #14586, due 2027-03-01 - it fails closed, is 11 weeks away, and would loosen a rule in a shared loader |
| Pin both job ids, each job's single apply step (matched by its `Terraform apply (git-data` prefix) and the set of jobs applying `hcloud_server.git_data` to the real workflow | technical | Ruled by CTO agent, 2026-12-26: add the test - a rename fails closed, but a third job would go unseen |
| Review: where dr2's log read starts | technical | Ruled by CTO agent, 2026-12-26: one second after the live boot's start line, `first` dropped - the episode is the boot, and an unread stretch must not read `ok` |
| Review: lines of the live boot at or before its start line | technical | Ruled by CTO agent, 2026-12-26: an event is `bad`, a refused sshd or unknown line `unverified`, a refused kernel line or gap does not block - `start` carries the time of its first successful post, so it can come hours late |
| Review: a web-2 replace or create after the arm | technical | Ruled by CTO agent, 2026-12-26: comment on #14586 under "before the next re-flip to the bastion", limit stated in the header - pre-existing and outside the owner's scope; it blocks a re-flip scheduled before it is fixed |
| Review: a cancelled bastion replace is skipped by `_live_load` | technical | Ruled by CTO agent, 2026-12-26: comment on #14586, same heading, limit stated in the header - pre-existing, and dr2 also needs the bastion heartbeat up |
| Review: D2 of #13763, "every accept in every window" | technical | Ruled by CTO agent, 2026-12-26: superseded by "every accept in every window of the episode" - the owner's issue asks for this scope, and earlier windows can hold a since-rotated key |
