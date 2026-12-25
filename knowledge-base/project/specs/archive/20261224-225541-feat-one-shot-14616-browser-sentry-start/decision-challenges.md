# Decisions for #14616 (browser Sentry start)

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| D1 file shape | technical | Ruled by CTO agent, 2026-12-24: `git mv` to `instrumentation-client.ts`, the helpers and the new string scrub live there; `lib/sentry-url-sanitize.ts` only gains `/api/kb/share/` - a split adds churn and no gain (amended at review to match the code) |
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
| R1 noticing that browser reports stop | technical | Ruled by CTO agent, 2026-12-24: name `--url` in the postmerge skill now; a recurring live check is one follow-up issue - only a live request shows a dead key or a used-up quota |
| R2 keep the `--url` mode | technical | Ruled by CTO agent, 2026-12-24: uphold D9 and ruling (d) - it is the only answer that needs no browser |
| R3 what the bundle check proves | technical | Ruled by CTO agent, 2026-12-24: correct the wording, name `enabled: false` as the supported rollback, do not detect `enabled` in built text - minified code changes with the compiler |
| R4 default message of a browser report | technical | Ruled by CTO agent, 2026-12-24: put the op in it, in the browser helper only - the SDK drops a message that equals the one before it and does not compare tags |
| R5 a fixed event when the clean-up throws | technical | Ruled by CTO agent, 2026-12-24: do it if the CLO allows it - a clean-up that fails everywhere is the silent state of #14616 again |
| R6 a mark on the 50th event | technical | Ruled by CTO agent, 2026-12-24: tag `cap=page-load` and correct the plan row - otherwise a loop reads as unrelated reports and then silence |
| R7 reports about a signed-out answer | technical | Ruled by CTO agent, 2026-12-24: removing a report call does not change approval behaviour; if the CLO agrees, drop them through one shared error type, and keep `refresh_failed` and `web_session_required` - those two mean that a renewal failed |
| R8 address lists | technical | Ruled by CTO agent, 2026-12-24: a census test over every dynamic address, through `scrubString`; the list stays in the start file; server events and document names are the second follow-up issue - it changes every server event |
| R9 import gate | technical | Ruled by CTO agent, 2026-12-24: no config change, one import test - the runner does not scan the start file, so a rule would catch nothing |
| R10 simplifications | technical | Ruled by CTO agent, 2026-12-24: none in the filter - 18 lines saved are not worth changing a reviewed privacy filter |
| R11 tags, ingest host, bundle size | technical | Ruled by CTO agent, 2026-12-24: field rules for tags now; the narrower ingest host goes with the recurring check; the size is accepted - a mistake in the host would silence every report |
| L10 texts after the second review | technical | Ruled by CLO agent, 2026-12-24: correct the statement about viewers of shared links, name tokens and document names in the correction note, add the timing sample, and say that violation reports stop with the app release - the texts must be true on the day they are published |
| L11 expected answers | technical | Ruled by CLO agent, 2026-12-24: no report for a wrong or expired code, a sign-in rate limit, an ended session or a settled invitation; in the approval client all three signed-out reasons go, which supersedes the exception in R7 - an answer the service gives by design is not a fault |
| L12 fixed notice after a failed clean-up | technical | Ruled by CLO agent, 2026-12-24: allowed, built new, once per page load, counted toward the 50 - it reports a fault of our own filter |
| L13 typing entries in the trail | technical | Ruled by CLO agent, 2026-12-24: drop them in code - they do not help to find a fault |
| R12 a renewal that a fault stopped | technical | Ruled by CTO agent, 2026-12-24: report it again at all three places through one check, `isSessionFault` - the auth client deletes the session for a 429, a 500 and an unreadable answer too, and calls none of them retryable |
| R13 the middleware does not read the auth error | technical | Ruled by CTO agent, 2026-12-24: fix it here, one report under `mw_auth.error` with a fixed text - this PR removes the browser report that showed it |
| R14 the mail limit of the whole project | technical | Ruled by CTO agent, 2026-12-24: report it from the browser if the CLO agrees - the service has another text for one person's waiting time, and our server never sees the call |
| R15 the logo report | technical | Ruled by CTO agent, 2026-12-24: drop it, and let the logo route report a failed read - an image error cannot tell a sign-out from a fault |
| R16 the sign-out report | technical | Ruled by CTO agent, 2026-12-24: use the check of R12 for the error that `signOut()` returns - the local clean-up still runs for every error |
| R17 captures that skip the helpers | technical | Ruled by CTO agent, 2026-12-24: drop `SignedOutError` in `beforeSend` too - one line covers direct captures and unhandled rejections |
| R18 thrown values that are not errors | technical | Ruled by CTO agent, 2026-12-24: a text goes as its type, and `code`, `name` and `status` only when short - the clean-up cannot recognise names in free text |
| L14 no issue number in the note on the sub-processors page | technical | Ruled by CLO agent, 2026-12-24: accepted - the reference has no legal role |
| L15 the mail limit of the whole project | technical | Ruled by CLO agent, 2026-12-24: may be reported when the answer proves that it is that limit - a limit that stops everyone is our fault, not an expected answer |
| L16 a renewal that a fault stopped | technical | Ruled by CLO agent, 2026-12-24: fits C10 and replaces "all three reasons" in L11 - a fault that ends a session is no sign-out |
| L17 the logo report | technical | Ruled by CLO agent, 2026-12-24: drop it - an image error gives no cause |
| L18 consent shown as withdrawn when it is not | technical | Ruled by CLO agent, 2026-12-24: its own issue before the merge, P2, due 2027-01-15 - it is older, and the record on the server stays correct |
| L19 the final diff | technical | Ruled by CLO agent, 2026-12-24: attested at 8294285eda, extended to 4b47dccdd0 (section 14 of the counsel record) on conditions K5 and K6 - the approved texts are in place word for word, and the two sentences changed in round 2 are more exact |
| L20 the raw workspace id in server reports | technical | Ruled by CLO agent, 2026-12-24: its own issue before the merge (#14662), P1, due 2027-01-08 - older, and this PR neither causes nor widens it |
| P1 plan sign-off by the CPO | operator (scope) | Approved by CPO agent, 2026-12-24, with nine conditions, all taken into the plan; nothing is open for the operator |
| P2 move #14616 from "Post-MVP / Later" to the milestone of its epic | operator (priority) | Suggested by the CPO agent; not needed for this PR and not done |

Review finding DI-2 (the report about a bad chat frame does not say which field failed) got no ruling. The schema is a union, so its error names no field: the path was empty in every bad frame tried. The report now sends the frame type and the error code only.
