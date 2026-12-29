---
title: "CLO determination — browser content-policy violation reports addressed to the older Jikigai Sentry organisation (#14616)"
type: clo-attestation
date: 2026-12-24
issue: 14616
pr: 14646
related: [9601, 9304]
attestation-authority: clo
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1, 2026-12-24)"
signed_off_at: 2026-12-24
signed_off_by: "CLO agent (attestation authority for the Soleur-as-tenant-zero v1 posture; operator retains an optional veto). Not outside counsel."
disposition: "NOT A PERSONAL-DATA BREACH under Art. 4(12) on the facts known. A gap in minimisation, notice and record accuracy. No Art. 33 duty and no Art. 34 duty. Indexed as the 2026-12-24 row of the breach register."
awareness_anchor: "2026-12-24 — the live response header of the sign-in page, read during plan review of #14616"
art_33_triggered: false
art_34_triggered: false
art_33_deadline: "not due — no duty arose on the facts known. A fresh 72 hours run from awareness of any evidence named under 'When to reopen'."
open_limbs: "One, INCONCLUSIVE: whether Sentry accepted or kept any of these reports after 2026-05-21. Not measured."
exposure_window: "Possible window: 2026-03-28 (commit 90b5b7fd54; the date the setting was populated was not checked) until the release of PR #14646. Still open at the date of this record."
---

# CLO determination — #14616 content-policy violation reports to the older Sentry organisation

The CLO agent wrote this record. It is a v1 internal position and draft material, not legal advice. No outside counsel has read it.

## Verdict

**Not a personal-data breach under Art. 4(12) on the facts known. Art. 33: No. Art. 34: No.**

It is a gap in three things: data minimisation (Art. 5(1)(c)), notice (Art. 13) and the accuracy of the Article 30 register. One question stays open and is not needed for the verdict: whether Sentry kept any report after 2026-05-21.

## The facts

- **What was sent.** The content policy of app.soleur.ai carried a `report-uri`. When a browser blocked something on a page, the browser itself posted a report to that address.
- **What a report can hold.** The full page address with its query string, the referring address, the blocked address and the policy. A page address can hold a token, an identifier or a document name. Sentry also sees the IP address and the user agent as part of the connection.
- **No cleaning by us.** The browser posts these reports without passing through our code, so none of our filters applied.
- **Where they went.** The older `jikigai` Sentry organisation, number `4511123328466944`, at Sentry's German ingest host. PA-8 (d) records that Sentry cancelled that organisation on 2026-05-21.
- **Whom it concerns.** Anyone who loaded a page of app.soleur.ai on which the browser blocked something, signed in or not. No number is known.
- **When.** The code dates from commit `90b5b7fd54` (2026-03-28). It reads an optional setting. The date on which that setting was populated was not checked.

## What was checked for this record

| Check | Result |
|---|---|
| Live header of `/login`, read by the CLO agent on 2026-12-24 at 15:31 UTC | It still names organisation `4511123328466944` at the German ingest host |
| `git show 90b5b7fd54` | The option in `buildCspHeader` and its use in `middleware.ts` came with this commit |
| `buildCspHeader` and `middleware.ts` on the PR branch | No `report-uri` and no option for one. The old setting is no longer read |
| `apps/web-platform/test/middleware.csp.test.ts` | Passes with the old setting still stored: no reporting directive and no report-only header |

## Assessment

1. **The recipient was not a third party.** Both organisations belonged to Jikigai. Sentry confirmed this in writing on 2026-05-19 (2026-05-16 row of the breach register). Sentry was and is the processor for this activity.
2. **No other reader is known.** After the cancellation nobody at Jikigai could read that organisation, and nothing shows that anyone else could.
3. **No transfer outside the EU is known.** The address is Sentry's German ingest host.
4. **No loss that matters to a person.** Nobody relied on these reports, so their loss harms no data subject.

So there was no unauthorised disclosure and no unauthorised access on the facts known. Sending more data than needed, without saying so, to one's own processor is a fault under Art. 5(1)(c) and Art. 13. It is not by itself a breach of Art. 4(12).

**What this record does not say.** It does not say that no report was sent, or that Sentry deleted them. Neither was measured.

## Why it is indexed

There is a real fact pattern, it was assessed against Art. 4(12), and it is the tail of an event that is already in the register. The 2026-05-16 row covered the reports of our own code, which moved to `jikigai-eu`. It did not cover the reports that the browser sends by itself.

## What is done

- PR #14646 removes the `report-uri`. The policy itself stays enforced. The stream ends with the release of that PR, not with its merge.
- Privacy Policy 5.10 (correction note) tells people about it. PA-8 (d) is amended.
- If the PR does not merge, the stream goes on. This record then stands with an open window, and the header has to be changed another way without delay.

## What is owed

| Item | Owner | When |
|---|---|---|
| Ask Sentry whether the older organisation accepted or kept any violation report after 2026-05-21, and ask for deletion | follow-up issue of plan step 6.4; the CLO agent drafts, the operator sends | the issue exists before #14616 is closed |
| Add the end of the window to the register row | postmerge agent | when the live header no longer has a `report-uri` |

## When to reopen

Assess again at once, with the 72 hours counted from awareness, if:

1. Sentry says that somebody outside Jikigai or Sentry could read the older organisation, or that its number was given to another customer.
2. Sentry says that such reports were stored outside the EU.
3. There is evidence that a token from such a report was used.

An answer from Sentry that it kept nothing, or that it deleted what it had, closes the open limb. It does not need a new determination, only a dated note here and in the register row.
