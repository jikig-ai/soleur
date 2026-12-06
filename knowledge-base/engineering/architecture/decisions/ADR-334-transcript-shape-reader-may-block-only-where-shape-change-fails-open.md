# ADR-334: A transcript-shape reader may block only where a shape change fails open

## Status

Accepted (2026-11-26; ordinal provisional until merge — re-check the next free number against `origin/main`)

## Context

Claude Code passes `transcript_path` to every hook. The transcript is JSONL in an undocumented,
unversioned record format. Two hooks in this repository read it:

- `.claude/hooks/monitor-supersede-guard.sh` (repo-local, PreToolUse) reads `<task-notification>`
  blocks to tell whether a Monitor is still live. Its header states that because the format "has
  no compatibility contract", fail-open "is only available at the report tier": if the shape
  changed, every task would read NOT-DEAD, so a deny would block every re-arm in the repository.
- `plugins/soleur/hooks/unkept-promise-hook.sh` (plugin, Stop) gained a closing-summary arm on
  2026-11-26. It reads agent launches, turn ends, operator prompts, assistant text and
  notification blocks to decide whether a turn was woken by finished background agents and wrote
  no new text, and in that case BLOCKS once.

Read side by side, the two headers look like they contradict each other: one says a transcript
reader must not deny, the other blocks.

## Decision

The rule is about the FAILURE DIRECTION of a shape change, not about the tier:

- A hook may block (or deny) on transcript-derived facts only when every plausible shape change
  makes it ALLOW. In the closing-summary arm, a changed shape yields no launch (L) or finished
  (T) token, which reads as "not woken", and the hook allows. It can go silent; it cannot go wrong.
- A reader where a shape change produces the blocking answer (the monitor guard, where an
  unreadable notification reads as "still live") stays at the report tier.

Each such reader records, in its own header: the measured harness version (the closing-summary
arm: Claude Code 2.1.332; the plugin's engines floor 2.1.139 is unmeasured), every record shape
it reads, and the cases it fails open on.

The two readers are NOT merged into a shared library. They differ by design (terminal status
set, event bodies, queue-operation records), and a shared library would need parameters exactly
where they differ and would add a source-time failure point to a Stop hook that must fail open.
Instead the plugin suite pins the definitions they share (`blocks`, `header`) as byte-equal after
whitespace normalization and names the intended differences. A third reader of these shapes
would justify extracting the shared core.

No separate off-switch for the arm: `SOLEUR_DISABLE_UNKEPT_PROMISE_HOOK` (set by the web
platform, ADR-093) already covers it, and the arm blocks at most once per stop chain.

## Consequences

- A future hook author has one rule to apply instead of two headers to reconcile.
- The closing-summary arm's coverage depends on an undocumented format and can silently stop
  working on a harness upgrade; nothing in CI can detect that, because the suite's fixtures are
  synthetic. A follow-up to capture a real Stop payload and transcript slice from a live session
  as a pinned fixture is recorded in the PR.
- Ruled by CTO agent, 2026-11-26.
