# Decision challenges — feat-12867-jump-b-flip

Plan-review consolidation, 2026-12-08. Technical forks went to the CTO agent (R1-R13); only non-technical items are
recorded here.

## Taste — applied, surfaced for the owner

- **No founder-facing status message for the flip** (CPO, sign-off yes-with-changes). The app path and `deploy.`
  webhook releases do not use `ssh.`; the worst founder-visible effect is delayed fixes, bounded by the stop rule.
  Applied in `## User-Brand Impact`. Reverse by asking for a status-page note at J-b2's merge.

## Operator question — asked at J-b2's go, not now

- **Pre-authorize J-c's merge, conditional on the stop rule?** (CTO devex finding 4). Without it, a red "during" read
  waits for a typed go while CI SSH is down. This is an authorization choice, so it stays with the owner.

## Considered and overruled by CTO ruling (not open)

- Drop J-b1 entirely (DHH P0): reversed by CTO R1/R2.
- Start UF-d automatically without a typed go (DHH P2): kept as a typed go per the session's binding constraint; the
  go is bundled with J-b2's merge (CTO devex finding 5).
