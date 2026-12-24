# Decisions for #14616 (browser Sentry start)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 file shape | technical | Ruled by CTO agent, 2026-12-24: `git mv` to `instrumentation-client.ts`, helpers stay exported there, new string scrub in `lib/sentry-url-sanitize.ts` - a split adds churn and no gain |
| D2 bundle check | technical | Ruled by CTO agent, 2026-12-24: in the Dockerfile builder stage, the whole DSN, the version and the SHA must each be in a script every page loads; fail closed, no skip switch, placeholder values in CI, proven by fixtures and one red CI run - warn-only would recreate the bug |
| D3 release tag | technical | Ruled by CTO agent, 2026-12-24: add both build arguments to the builder stage and fail on empty or `dev` - a lost argument would otherwise pass silently |
| D4 scrub width | technical | Ruled by CTO agent, 2026-12-24: one string scrub over the whole event, `extra` included, a whole-value `conversationId` kept - follows the CLO conditions |
| D5 alert rules | technical | Ruled by CTO agent, 2026-12-24: change nothing under `infra/sentry/`; the vendor default rule is out of scope (#7142) - an edit there triggers a production apply |
| D6 noise and quota | technical | Ruled by CTO agent, 2026-12-24: cap 5 per key and 50 per page load; no extension filter - no such noise was measured, and stack parsing is fragile |
| D7 tracing sample | technical | Ruled by CTO agent, 2026-12-24: no tracing integration for visitors; the probe uses a sampler function - a rate of 0 still adds trace headers, and a rate of 1 loses to the server's decision |
| D8 ADR-259 and #9178 | technical | Ruled by CTO agent, 2026-12-24: amend ADR-259, keep `adopting`; take #9178 off the sweeper before any probe runs - it would report a false pass |
| D9 production proof | technical | Ruled by CTO agent, 2026-12-24: no stored-data follow-through; the postmerge agent closes #14616 on a 200 with the right release, organisation and project - the longer proof would not cover a stored error either |
| D10 content-policy violation reports | technical | Ruled by CTO agent, 2026-12-24: remove the option from the middleware and the policy builder; leave the stored setting alone - blocking is unchanged and nobody reads the old organisation |
| D11 SDK internal error events | technical | Ruled by CTO agent, 2026-12-24: strip their address, trail and extra fields in a `beforeSendEvent` handler, no transport wrap - they skip `beforeSend` |
| D12 stop before merge | technical | Ruled by CTO agent, 2026-12-24: none applies; a `TC_VERSION` bump, a new secret or a file under `infra/` would be one |
| L1 may browser reports start | technical | Ruled by CLO agent, 2026-12-24: proceed with conditions C1 to C10 - legitimate interest, and the strictly-necessary exemption for error reports only |
| L2 published text | technical | Ruled by CLO agent, 2026-12-24: the current text is not true; the wording in `legal-texts.md` ships in the same PR |
| L3 earlier browser reports, March to September 2026 | technical | Ruled by CLO agent, 2026-12-24: record them in PA8, the LIA and the public correction note - a gap in minimisation and notice, not a personal data breach |
| L4 count of stored browser events before merge | technical | Ruled by CLO agent, 2026-12-24: if the query cannot run, use the neutral retention sentence - it cannot run here without a token or a dispatch |
| L5 reading the probe marker | technical | Ruled by CLO agent, 2026-12-24: accepted without consent, if nothing derived from it leaves a visitor's device |
| L6 terms version | technical | Ruled by CLO agent, 2026-12-24: `TC_VERSION` stays 2.6.2, no new acceptance |
| L7 past violation reports to the old organisation | technical | Ruled by CLO agent, 2026-12-24: one breach-register row and a determination file; not a breach on the facts known - whether Sentry kept any report stays open and gets its own issue |
| L8 rollback | technical | Ruled by CLO agent, 2026-12-24: roll back the start in code only; the corrections and the header change stay - a full revert would republish false text |
| L9 reports without a plain failure | technical | Ruled by CLO agent, 2026-12-24: stop the `installed: false` report, keep six others, widen the wording to "fails, takes far too long or does not work as expected" - an expected outcome or a count does not pass the strictly-necessary test |
| P1 plan sign-off by the CPO | operator (scope) | Approved by CPO agent, 2026-12-24, with nine conditions, all taken into the plan; nothing is open for the operator |
| P2 move #14616 from "Post-MVP / Later" to the milestone of its epic | operator (priority) | Suggested by the CPO agent; not needed for this PR and not done |
