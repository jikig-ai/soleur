---
title: "A runbook row that prescribes a future test is a guard, and several of mine could pass with the defect live"
date: 2026-12-30
category: test-failures
module: knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md
issue: 14436
pr: 15010
tags: [runbook, test-design, vacuous-test, iron-proxy, review, retry]
---

# Learning: a prescribed test row needs the same proof as a written one (`#14436`)

## Problem

PR #15010 only records a review of three upstream releases. Its runbook table says which test rows the next re-pin of the egress injector must
bring. No test code changed, so the rows looked harmless. The review found that several of them could be green while the defect they
name is live:

| Prescribed row, first form | Why it could pass anyway |
|---|---|
| "drop a reused HTTP/1.1 connection in the middle of a write: exactly one send" | Go repeats a write only if it carries `Idempotency-Key` or `X-Idempotency-Key`, and only when the server closes before the first reply byte. The row named neither, and the test server offers HTTP/2 first |
| "`injector-rss` and `rss-budget` are green" | their load keeps about 3 MiB of a 32 MiB buffer in use |
| "a body over the cap: no upstream request" | a smaller, older cap for GraphQL gives the same result |
| "a row for such a server name" | no expected result; a refused CONNECT or an untrusted CA looks the same |

The second round found one more: the row did not say where it runs. In the probe, the stand-in hook has its own list of removed headers, so the row would
never read the production list.

## Solution

Each row now names what makes it fail: the header, the moment, the protocol, the refusal reason, the hook that must be in the path, the overlap of
the requests, and a control (the same row without the fix sees two requests; the same client with an allowed name completes the handshake).

Go's rule was read from the source of the version in use, not from memory:

- HTTP/1.1, `net/http` `shouldRetryRequest` and `isReplayable`: a reused connection, a body that can be rewound, and an idempotent method or
  one of the two headers. When nothing was written yet, it repeats any request whose body can be rewound.
- HTTP/2, `canRetryError` in Go 1.27.5: an unusable connection, a GOAWAY that excludes the stream, or `REFUSED_STREAM`. In each case the server did not
  process the request.

## Key insight

A sentence that tells a later agent which test to write is a guard that has not been built yet. Ask of it what you would ask of a test: *name the run
in which this row is green and the defect is live.* If you can name one, the row lacks a condition or a control.

A second one: the bullet that says which release to take needed three rewrites, because the earlier wordings named an end state ("by the deadline") instead of an
order of attempts. "Start at once, try these three in order, take the first that passes both checks, ask when all fail" has no gap between the states.

## Session errors

- **Prescribed rows that could pass with the defect live.** Recovery: conditions and controls added after two review rounds. **Prevention:** the question
  above, asked before the review. `plan-sharp-edges.md` asked for controls in specific cases, none for a prescribed future row; it now has a line for that.
- **A start trigger that named no usable release in two reachable states, then steps that could not be done in order.** Recovery: CTO rulings and a
  ordered list of attempts. **Prevention:** walk each trigger as a state machine (finding fixed by the toolchain, by a release, only on main, by nothing).
- **An edit script stopped on its own wrong assertion after it had written the first of two files.** Recovery: the second edit was run alone.
  **Prevention:** compute and check every edit first, write all files last.
- **A push stalled for three minutes on the network.** Recovery: the process was stopped and the push repeated. **Prevention:** run `git push` under `timeout`,
  then read the remote head with `git ls-remote`.
- **Two hook refusals:** a commit whose path was in a variable, and a push in one command with a merge check. Recovery: literal path; scan, push and
  check as separate steps. **Prevention:** already enforced by the hooks.
- **Two suites hit a time limit on a busy machine.** Recovery: both were run again to the end. **Prevention:** none needed; a timeout was not read as a pass.
- **A turn ended with pipeline steps of my own still open.** Recovery: the Stop hook sent me back. **Prevention:** already enforced by that hook.

## Related

- `knowledge-base/project/learnings/2026-11-05-fix-rounds-catch-defects-the-fix-introduced-vacuous-arm-first-element-and-honest-bound-wording.md`
- `knowledge-base/project/learnings/2026-11-07-a-pin-whose-harness-runs-only-arg-two-passes-vacuously.md`
