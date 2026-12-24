# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-24-bug-browser-error-reports-off-in-production-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14616-browser-sentry-start-20261224T134614Z

### Errors

None open. Limits: deepen-plan ran with two fresh reviewers and a further CLO ruling, not the full fan-out; nothing was built in CI yet; the vitest harness for the real browser SDK is unproven (step 0.2 tests it first).

### Decisions

- No stop before merge on the current design; it becomes one with a file under apps/web-platform/infra, a new secret name or a TC_VERSION bump. The CLO attests the final diff before merge.
- Bundle check in the Dockerfile builder stage, to be proven by one red CI run pushed before the file move.
- Tracing off for visitors, probe only; caps of 5 per error and 50 per page load; no Sentry rule changes.
- Legal text corrections ship in the same PR; the old violation-report stream stops.
- Production is verified by the postmerge agent without operator credentials.

### Components Invoked

soleur:plan, soleur:plan-review, soleur:deepen-plan, CTO, CLO and CPO agents

## Review Phase

- Panel: 14 seats at da5b5f0d3b, all returned. One P1 (published text about viewers of shared links), corrected.
- cto_spawns=2 (the maximum): R1 to R11 at the panel, R12 to R18 in fix round 1. The CLO agent gave L10 to L19 and attested the diff up to 4b47dccdd0; open are the merge day (K5) and CI (K6).
- Fix round 1 (da5b5f0d3b..1b10bdfea1, 10 seats): no P1. Fix round 2 (1b10bdfea1..636b4c7dd5, 10 seats): no P1. The P2 that five seats shared: the approval client dropped the error of an expired session, now reported. Three more P2s went to #14658: seven other places do not report that error, the background renewal swallows it, and middleware reports may not reach Sentry.
- Verification pass (8294285eda, 1 seat): one P1, a route that came with the merge of main was missing in the address test. Fixed with its two P2s and four P3s.
- Escalated panel 1 of 2 (da5b5f0d3b..67e6596c4e, 11 of 11 seats): no P1. Seven seats found the same P2: the fix for V-4 let the label of a page element through when the text starts with the element. Fixed by dropping everything after the start of an element that has a quote. Also fixed: the middleware limit counts per status, two behaviours that no test noticed (the frame report and a passing failure while the session is read), five gaps in plan steps 7.2 to 7.5 and the date rule. To #14658: refusals at renewal other than 429, labels in probe loads. To #14661: the message card and the repository reconnect.
- Escalated panel 2 of 2 (67e6596c4e..4b47dccdd0, 11 of 11 seats): no P1. One P2: typing into the sign-in form does not show that the page hydrated; step 7.3 now reads the attribute that only React writes. Eight test gaps closed. To #14658: a label that itself holds " is not valid JSON" in a text that is cut off keeps its rest (found by four seats, no path to it known; swapping the two steps leaks more), and three older middleware reports without a limit.
- Verification seat after the cap (4b47dccdd0..f4bd78c68c, 1 seat): no P1, no P2. `fix-round-cap: capped escalations=2 cap=2`. Its two P3s are notes for whoever runs step 7.3, and the plan stays as it is:
  - Wait until the page is idle, then type. If the attribute is empty, wait and type once more before calling the page dead: a key pressed before hydration does not reach it.
  - A content-policy message counts only when it is about our own scripts or Sentry, as AC18 says. Any other message is reported and does not keep #14616 open.
- Not changed: `crypto.randomUUID` in the clean-up notice, because every browser that Next 16 supports has it; two comments that name the deleted start file, because AC7 leaves those files alone.
- Left as they are, all P3: two alternating errors never reach the page limit, so each later one costs a clean-up (6.7 ms measured; at 60 errors a second about 40% of a core); the text of a Safari or Firefox stack line can be taken for an email address and be removed, which loses detail and leaks nothing; `web_session_required` after a successful renewal is not reported (L11).
- One test seat deleted `/var/tmp/none`, a path it had written by mistake, without checking whether it had existed before.

## QA Phase

- The plan's scenarios are Given/When/Then rows, covered by the unit suites. The dashboard layout check (`nav-states`) is left to the `e2e` job in CI.
- One production build with made-up values (`next build`, `next start`), opened on `/login` in headless Chromium, every outside request answered or stopped locally:
  - Visitor: hydrated (the `value` attribute equals the typed text), no envelope, none on leaving for `about:blank`, no console error.
  - Visitor with a planted error: exactly one `event` envelope, with the text `planted for <email-redacted> [HTMLElement]`.
  - Probe: exactly one `transaction` envelope within 35 seconds.
- The same script serves steps 7.2 and 7.3 on the live page. Its marker script must skip `about:blank`, where `sessionStorage` is not allowed.

## Operator Constraints

- constraint: no prod apply, workflow dispatch, flag flip or credential change without my typed go
- constraint: never read secrets, never open doppler.json
- constraint: Stop before merging anything that carries a migration or new secret, or changes live approval behaviour
- constraint: Technical questions go to the CTO agent, legal ones to the CLO agent
- constraint: After each merge, post a short dated comment on issue 9601. No public security claim
- constraint: Never describe in public text how the check of issue 14596 could be got around, and never call its first change a security boundary
- constraint: Do not start issues 9543 or 10196
- ci-is-the-gate: CI is the test gate, keep local runs small.
