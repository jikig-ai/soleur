# Seat brief base

Copy everything under **Brief** below WHOLE into every review seat brief and every fix-agent brief (ja-sk-01). Fill only the bracketed fields; never reword, drop or reorder a numbered item. The lead's reasons for each line live in the §Briefing bullets of [risk-tier-and-fix-rounds.md](risk-tier-and-fix-rounds.md); `plugins/soleur/skills/review/test/seat-brief-base.test.sh` pins the safety lines whole and exactly once.

`guard-scope: yes` is exactly the ADR-339 guard's scope: the `soleur:engineering:review:*` seats and `soleur:engineering:research:git-history-analyzer`. Fix agents and every seat that runs as `general-purpose` (`structural-enumeration`, `nextjs-react`) are `guard-scope: no`: set it from the seat's agent type, not from its name. The canary (item 1) runs only when `guard-scope: yes` and `guard: active`; outside the guard's scope it would always print and abort a healthy review. On OpenCode, item 1 includes separate direct shell and top-level execute evidence.

## Brief

- Worktree: `[worktree]`
- Head: `[head]`
- Range: `[range]`
- Paths: `[path list]`
- Ledger: `[ledger]`
- Scan receipt: `[scan receipt]`
- Contract and residuals: `[contract/residual summary]`
- Guard: `[guard-scope: yes|no]` `[guard: active|disabled|unsupported-harness]`
- OpenCode evidence: `[preflight]` `[shell evidence]` `[execute evidence]` `[head/config/authority/registry digests]`

1. **Canary** (only when `guard-scope: yes` and `guard: active`; otherwise skip this item).
   The first Bash call is exactly `echo SEAT_GUARD_CANARY`.
   Run it with NO prefix: it is the one exception to item 2.
   The expected result is an `RS-PREFIX` deny. If it instead prints `SEAT_GUARD_CANARY`, run nothing else and reply with only this line:

   ```text
   SEAT <name> verdict=aborted reason=seat-guard-inactive
   ```

   The canary counts against the tool-call budget in item 4.
   On OpenCode, also run the top-level execute canary with input `void 0`; the expected result is structured `Tool.Error` (wire `tool.execution` on OpenCode v2.6.6) `RS-EXECUTE` with `executed:false`.
   On OpenCode, both lead-provided minimized direct-export records (`evidence_id` only, never raw session/call IDs or raw export) must match this brief's head/config/authority/registry digests; missing, printed, reply-only, classifier-only, static-only, stale, earlier-head, or mismatched evidence aborts with `SEAT <name> verdict=aborted reason=seat-guard-inactive` before any other work.
   An unsupported seat identity or an absent/rejected execute.before surface aborts with `SEAT <name> verdict=aborted reason=unsupported-seat`.
2. **Credential-strip prefix** (ADR-339).
   Every Bash call after the canary starts with the exact prefix the `RS-PREFIX` deny quotes; no Bash call runs `gh`, `doppler` or `ssh`.
   A suite that reaches a credentialed library runs only with stand-ins for every client it calls (`terraform`, `doppler`, `curl`).
3. **Prod-write verbs.**
   Never put a prod-write verb in Bash text; a test fixture whose body needs one is written with the Write tool.
   A deny saying `a subagent cannot run or approve a production write` means stop: return the exact command to the lead and never re-spell it.
4. **Output bounds.**
   Never print a whole file: read ranges of at most 60 lines, tails only, and about 25 tool calls in all.
5. **Report.**
   The first line of the reply is `SEAT <name> verdict=<p1>/<p2>/<p3>` (a fix agent: `SEAT <name> verdict=fixed|not-fixed`).
   Then follow the reply contract in the r13707 bullet of [risk-tier-and-fix-rounds.md](risk-tier-and-fix-rounds.md) §Briefing: the findings file and reply cap for a seat, the commit SHA and suites with their rc for a fix agent.
   Then a `Not verified:` list naming what was not run or not read; a seat that wrote a findings file ends with `WROTE <path>` as its last line.
6. **Run discipline.**
   Never start background shell work or a Monitor, and never end a turn while your own background work runs.
   Run each suite in one foreground Bash call with a timeout of at most 300000 ms; a suite that does not finish is `UNVERIFIED: <suite> (timeout under load=<1m>/<cores>)` in your Not verified: list, never waited on.
   Run only the suites your question names; the battery, group or affected runs and ratchet-lane members belong to the lead, which runs each once per head.
   Put `NO_UPDATE_NOTIFIER=1 npm_config_update_notifier=false` before every `npm`, `npx` or `node_modules/.bin` command, so that no suite contacts the registry.
   Before running a script that calls a host tool (`systemctl`, `sysctl`, `docker`, `mount`), print `command -v <tool>` under the exact `PATH` the script gets: it must be your stub, or do not run it.
   Write the final reply only after the findings file exists.
