# Decision challenges (plan-review)

These are the Taste and User-Challenge findings from the 2026-12-06 plan-review panel that are not auto-applied. Technical forks went to the CTO, who issued binding re-ruling C1–C8 (recorded in the plan's D table). They are not listed here.

## 1. Taste (money): dedicated Cloudflare account if the custody audit fails

- **Raised by:** the CTO (D1 dissent), the architecture reviewer and the terraform-architect.
- **Case:** keyward could stay on the Soleur account, but every credential that can edit Workers, mint tokens or edit Pages on that account also controls the key. If the custody audit (run before act 1) finds a CI-held credential that cannot be narrowed, keyward has to move to a dedicated Cloudflare account. That account would need its own domain, at about $10/year. This is outside the operator's approval of roughly $5/month for the Workers paid plan.
- **Kept (default):** stay on the Soleur account, and narrow any flagged credential.
- **Decide at act 1, only if the audit flags something:** narrow the credential, or move keyward to a dedicated account and accept the domain spend.

## 2. Taste (scope): app outage message and tester template in slice B

- **Raised by:** the CPO, as a sign-off condition.
- **Case:** when git-data is offline, the web app should show "temporarily unavailable, the operator has been alerted" instead of a generic error. A ready-to-send message for alpha testers should accompany it.
- **Kept (default):** added to slice B, with a `.pen` wireframe first.
- **Decide:** keep this in slice B, or split it into its own UI issue.
