# Decision challenges: #14911

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Mechanism: two git variables, or a step timeout plus a second checkout step | technical | Ruled by CTO agent, 2026-12-29: the two variables - they turn a silent stall into a failed fetch, which checkout already retries |
| Values of the two variables | technical | Ruled by CTO agent, 2026-12-29: limit 1000 and time 60 - a limit of 1 misses a server that only sends keepalives, and 60 s is six times the longest measured silence |
| Placement in ci.yml and the pin that forbids a workflow env | technical | Ruled by CTO agent, 2026-12-29: workflow level, and the pin allows exactly these two keys and values - its original protection stays |
| Which other required-check workflows are in this PR | technical | Ruled by CTO agent, 2026-12-29: pr-quality-guards, secret-scan and vendor-pin-verify are in, merge-queue-cla-synthetics is exempt - each produces a queue context through a checkout, and the exempt file is pinned by hash |
| tenant-integration, apply-sentry-infra and apply-rundevoo-infra | technical | Ruled by CTO agent, 2026-12-29: exempt by name with one follow-up issue (replaces an earlier ruling to include them) - editing them starts Doppler reads that nobody has authorized |
| Guard home and behavioural test | technical | Ruled by CTO agent, 2026-12-29: a static case in the merge_group coverage suite, no behavioural row - a behavioural row would test git, not this repo |
| ADR line | technical | Ruled by CTO agent, 2026-12-29: a dated addendum in ADR-270 - it owns queue removals and already records this failure |
| Authorize a later PR that edits the three exempt workflow files, which starts one dev-config and two production-config Doppler reads in CI | operator (production-mutating) | Not needed for this PR. The follow-up issue carries the request |
