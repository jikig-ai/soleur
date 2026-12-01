# Decision challenges - feat-one-shot-inngest-first-boot-doppler-retry

Plan: `knowledge-base/project/plans/2026-12-01-fix-inngest-first-boot-doppler-retry-plan.md`

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 which retry variant | technical | Ruled by CTO agent, 2026-12-01: `-m 60 --retry 5 --retry-all-errors`, drop `rm /tmp/doppler.tar.gz` and `chmod +x`, keep the sha256 check line, Doppler line only - the only variant measured to pass the 384 B floor with a per-attempt bound (388 B); given in the brief, re-measured |
| T2 checksum line does not stop the install (no errexit in runcmd) | technical | Ruled by CTO agent, 2026-12-01: include the one-line join `sha256sum -c - && tar ...`; the registry template is out of scope, one follow-up or #10431 - same line, 0 B, stops an unverified archive running as root. Dissent: scope growth in an authorized-exactly PR. Not built by default, see S1 |
| S1 add the T2 join to this PR | operator (scope) | Add the join from T2 to this PR, beyond the brief's "nothing else is in scope". Default if not answered: left out, follow-up issue filed instead |
|  |  | **Answered by operator, 2026-12-01, during review of PR #13292: add the join.** Review showed `-m 60` gives the missing join a new trigger (a cut-off last attempt installs a truncated binary reported as installed). Built: one-line join, 388 B headroom re-measured, DD-R5 + rendered row |
| T3 test placement | technical | Ruled by CTO agent, 2026-12-01: append to `cloud-init-inngest-bootstrap.test.sh` (supersedes the first ruling for `inngest-host.test.sh`) - an `inngest*` file starts the credentialed mint workflow on merge and this file matches none of its paths. Dissent: `inngest-host.test.sh` is the more natural home |
| T4 brand-survival threshold | technical | Ruled by CTO agent, 2026-12-01: `aggregate pattern` - a failure stops the only scheduler for all users at once, no individual's data is touched. Dissent: PR 13256 used `none` |
