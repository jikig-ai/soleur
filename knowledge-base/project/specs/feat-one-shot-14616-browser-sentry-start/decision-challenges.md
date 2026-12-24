# Decisions for #14616 (browser Sentry start)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 file shape | technical | Ruled by CTO agent, 2026-12-24: `git mv` to `instrumentation-client.ts`, helpers stay exported there, new string scrub in `lib/sentry-url-sanitize.ts` - a split adds churn and no gain |
| D2 bundle check | technical | Ruled by CTO agent, 2026-12-24: in the Dockerfile builder stage, fail closed, no skip switch, synthetic DSN in CI, proven by fixtures and one red CI run - warn-only would recreate the bug |
| D3 release tag | technical | Ruled by CTO agent, 2026-12-24: add both build arguments to the builder stage in this PR - without them browser events carry no release |
| D4 scrub width | technical | Ruled by CTO agent, 2026-12-24: one string scrub over the whole event, `extra` included, `tags` excluded, `conversationId` kept - follows CLO conditions C4 to C6 |
| D5 alert rules | technical | Ruled by CTO agent, 2026-12-24: change nothing under `infra/sentry/`; the vendor default rule is out of scope (#7142) - an edit there triggers a production apply |
| D6 noise and quota | technical | Ruled by CTO agent, 2026-12-24: drop only unhandled extension errors; cap 5 per key and 50 per page load - wider filters would hide our own failures |
| D7 tracing sample | technical | Ruled by CTO agent, 2026-12-24 (second ruling): filter the tracing integration out for visitors, rate undefined, armed only by the probe marker - a rate of 0 still adds trace headers |
| D8 ADR-259 and #9178 | technical | Ruled by CTO agent, 2026-12-24: amend ADR-259, keep `adopting`; take #9178 off the sweeper before any probe runs - it would report a false pass |
| D9 stored-data proof | technical | Ruled by CTO agent, 2026-12-24: a new profile in the existing sweeper script, enrolled on #14616, reads one marked `/login` pageload - no operator credential and no mail |
| D10 stop before merge | technical | Ruled by CTO agent, 2026-12-24: none applies; a `TC_VERSION` bump or a file under `infra/` would be one |
| L1 may browser reports start | technical | Ruled by CLO agent, 2026-12-24: proceed with conditions C1 to C7 - legitimate interest, and the strictly-necessary exemption for error reports only |
| L2 published text | technical | Ruled by CLO agent, 2026-12-24: the current text is not true; the wording in `legal-texts.md` ships in the same PR |
| L3 earlier period, March to September 2026 | technical | Ruled by CLO agent, 2026-12-24: record it in PA8, the LIA and the public correction note; a gap in minimisation and notice, not a personal data breach |
| L4 count of stored browser events before merge | technical | Ruled by CLO agent, 2026-12-24: if the query cannot run, use the neutral retention sentence - it cannot run here without a token or a dispatch |
| L5 reading the probe marker | technical | Ruled by CLO agent, 2026-12-24: accepted without consent, if nothing derived from it leaves a visitor's device |
| L6 terms version | technical | Ruled by CLO agent, 2026-12-24: `TC_VERSION` stays 2.6.2, no new acceptance |
