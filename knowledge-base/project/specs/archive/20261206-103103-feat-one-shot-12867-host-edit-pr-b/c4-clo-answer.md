# C4 — CLO answer: breach-notification duty through the jump path (2026-12-05)

Asked of `soleur:legal:clo` (read-only) for PR #13428, plan condition C4.

> Yes. If an attacker used the jump path to reach a web host or the git-data host (both hold users'
> personal data and repositories, and the CI key is root on the web hosts), that would be a personal
> data breach under Art. 4(12) GDPR. Art. 33 notice to the CNIL would be due within 72 hours of becoming
> aware of it, unless the breach is unlikely to result in a risk. Root access to stored repositories would
> rarely meet that exception. Art. 34 notice to users would follow if the risk is high. A compromise of the
> bastion alone, with no onward access, is a security incident but not by itself a personal data breach:
> per the encryption ledger, the bastion holds only operational secrets and no user data, and it relays SSH
> traffic it cannot decrypt.
>
> This PR adds a new route into hosts that are already in scope. It adds no new data, purpose, processor
> or location. The bastion runs on Hetzner, which is already listed as a processor (Privacy Policy §5.7),
> and our breach scenarios already cover "compromise of the Hetzner server" (GDPR Policy §11.2(b)). SSH is
> encrypted end to end, so the in-transit statements in Privacy Policy §11 stay true. The existing incident
> process is enough: GDPR Policy §11, Data Protection Disclosure §7.2, the breach access-log runbook and the
> breach register. **Nothing has to change before merge.**

Documents relied on: `docs/legal/gdpr-policy.md` §11, `docs/legal/data-protection-disclosure.md` §7.2,
`docs/legal/privacy-policy.md` §5.7 and §11,
`knowledge-base/engineering/operations/runbooks/breach-access-log-investigation.md`,
`scripts/encryption-posture-ledger.json`, the ADR-327 2026-12-05 addendum.

Non-blocking note for the jump PR (the first real users of this path): the breach access-log runbook
starts the 72-hour clock on evidence of access; with root on a data-holding host the logs may not rule
access out, so the jump PR should add a "jump-path or CI-key compromise" trigger to that runbook.

Follow-up filed: #13598 (the jump PR adds the runbook trigger).
