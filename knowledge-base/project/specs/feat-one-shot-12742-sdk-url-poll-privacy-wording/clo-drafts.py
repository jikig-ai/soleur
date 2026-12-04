"""CLO-drafted edits for #12742 item 7 - CLO agent ruling 2026-12-04 (agent ruling, not counsel advice).

Single source of truth for every byte the work phase writes. Applied by clo-check.py (same directory).
In-PR corrections from the CLO pre-merge read go HERE, then re-apply; never hand-edit the target files.
Each EDITS entry is (path, old, new): an exact substring that must occur exactly once when applied in order.
The Last Updated edit is an insertion after LU_ANCHOR, so whatever entry main carries becomes "Previous: <entry>".
The mirror hero dates (HERO_MIRRORS) are rewritten by regex in clo-check.py.
DATE_BOUND names the spans clo-check.py --date re-dates (publish day, CLO-Q3); Art 30 / ledger / 10479 keep 2026-12-04.
"""

PP_OLD = 'some of that traffic is not TLS-encrypted, including some traffic between our web servers and our job scheduler (a self-hosted Inngest server, whose run-history and event store is described in Section 4.13), and this notice does not say whether the other links are. We are evaluating TLS for those private-network links. *(Added 2026-11-16'

PP_NEW = 'some of that traffic is not TLS-encrypted, and in some conditions this includes traffic between our web servers and our job scheduler (a self-hosted Inngest server, whose run-history and event store is described in Section 4.13), for example from a newly created web server until our first deployment to it completes; this notice does not say whether the other links are. We are evaluating TLS for those private-network links. *(Updated 2026-12-04, ref #12742: this bullet previously read "some of that traffic is not TLS-encrypted, including some traffic between our web servers and our job scheduler".)* *(Added 2026-11-16'

DPD_OLD = 'some of that traffic is not TLS-encrypted, including some traffic between our web servers and our job scheduler (the self-hosted Inngest server described in Sections 2.3(o) and 2.3(aa)), and this document does not say whether the other links are. **FULFILLED as to the Cloudflare-to-origin connection. NOT FULFILLED as to server-to-server transport.** *(Added 2026-11-16'

DPD_NEW = 'some of that traffic is not TLS-encrypted, and in some conditions this includes traffic between our web servers and our job scheduler (the self-hosted Inngest server described in Sections 2.3(o) and 2.3(aa)), for example from a newly created web server until our first deployment to it completes; this document does not say whether the other links are. **FULFILLED as to the Cloudflare-to-origin connection. NOT FULFILLED as to server-to-server transport.** *(Updated 2026-12-04, ref #12742: this item previously read "some of that traffic is not TLS-encrypted, including some traffic between our web servers and our job scheduler".)* *(Added 2026-11-16'

LU_ANCHOR = '**Last Updated:** '

PP_LU_ENTRY = "December 4, 2026 *(Section 11 now says that traffic between our web servers and our job scheduler is not TLS-encrypted in some conditions, for example from a newly created web server until our first deployment to it completes; it previously said, without naming a condition, that some of that traffic is not TLS-encrypted. Section 11 still does not claim TLS for all server-to-server traffic on our hosting provider's private network. **This brings the description up to date with a measured change in how we operate; there is no new purpose, sub-processor, recipient or international transfer.** Ref #12742.)* Previous: "

DPD_LU_ENTRY = 'December 4, 2026 *(Section 8.1(c) now says that traffic between our web servers and our job scheduler is not TLS-encrypted in some conditions, for example from a newly created web server until our first deployment to it completes; it previously said, without naming a condition, that some of that traffic is not TLS-encrypted. The item remains NOT FULFILLED as to server-to-server transport. **This brings the description up to date with a measured change in how we operate; there is no new purpose, sub-processor, recipient or international transfer.** Ref #12742.)* Previous: '

DPA180_OLD = "some of that traffic is not TLS-encrypted, including some traffic between Jikigai's web servers and its job scheduler. Minimum protocol version to be verified before execution."

DPA180_NEW = "some of that traffic is not TLS-encrypted, and in some conditions this includes traffic between Jikigai's web servers and its job scheduler, for example from a newly created web server until Jikigai's first deployment to it completes. Minimum protocol version to be verified before execution."

DPA373_OLD = "some of that traffic is not TLS-encrypted, including some traffic between Jikigai's web servers and its job scheduler; whether other such links are TLS-encrypted is not stated in this draft."

DPA373_NEW = "some of that traffic is not TLS-encrypted, and in some conditions this includes traffic between Jikigai's web servers and its job scheduler, for example from a newly created web server until Jikigai's first deployment to it completes; whether other such links are TLS-encrypted is not stated in this draft."

F = 'This marker fires on the merge of PR #12737.]**'

M_PA1 = ' **[Superseded 2026-12-04 (#12742), as to "including events sent to the job scheduler, is not TLS-encrypted" in the 2026-10-15 marker above and "some of it, including the Inngest `sdk_url` poll between the web hosts and the job scheduler (#10538), is not TLS-encrypted" in the 2026-11-13 marker above: traffic between the web hosts and the job scheduler is TLS-encrypted in the normal state and is not TLS-encrypted in some conditions; the conditions and the measurements are recorded at PA-13 (g)(14). Other private-network links stay as recorded. See Privacy Policy Section 11. This marker fires on the merge of PR #13531.]**'

M_PA234 = ' **[Superseded 2026-12-04 (#12742), as to "some of it, including the Inngest `sdk_url` poll between the web hosts and the job scheduler (#10538), is not TLS-encrypted" in the 2026-11-13 marker above: traffic between the web hosts and the job scheduler is TLS-encrypted in the normal state and is not TLS-encrypted in some conditions; the conditions and the measurements are recorded at PA-13 (g)(14). Other private-network links stay as recorded. See Privacy Policy Section 11. This marker fires on the merge of PR #13531.]**'

M_PA13 = ' **[Superseded 2026-12-04 (#12742), as to "over plain HTTP on the Hetzner private network, with no TLS" and "The event key (in the `/e/<key>` path) also crosses that hop in clear, and so does the signing key as the bearer on the app\'s run-list reads" in item (14), and as to "the Inngest `sdk_url` poll between the web hosts and the job scheduler stays plain HTTP on the private network (#10538)" in the 2026-11-13 marker above: traffic between the web hosts and the job scheduler is TLS-encrypted in the normal state and is not TLS-encrypted in some conditions. (i) Web app to scheduler (ledger row \'web-platform app (web hosts) -> dedicated inngest host\'): TLS 1.2+ to the scheduler\'s TLS terminator on port 8443 since 2026-10-26; the app verifies the terminator\'s certificate against a single pinned CA and, with the `INNGEST_LINK_TLS` flag set, fails the deployment rather than downgrading (`resolve_inngest_link` in `apps/web-platform/infra/ci-deploy.sh`). It is still plain HTTP to port 8288 in three conditions (code and configuration read 2026-12-04, not a wire capture): a newly created web host\'s first container, which `apps/web-platform/infra/cloud-init.yml` starts with the plain-HTTP address, until the first deployment to that host; a deployment that finds the `INNGEST_LINK_TLS` flag cleanly absent, or its `pending:` lease lapsed; and the scheduler\'s legacy port-8288 listener, which still accepts connections from the web hosts\' private addresses (`apps/web-platform/infra/cloud-init-inngest.yml`, counter `legacy_8288`). In those conditions the event payloads listed in this item, the event key and the signing key cross in clear. 12 packets reached the legacy listener on 2026-11-16 (breach register, 2026-11-17 row: not a personal data breach; #12887). (ii) Scheduler to web app, the `sdk_url` poll (ledger row \'dedicated inngest host -> web-platform app sdk_url poll\'): `https://app.soleur.ai/api/inngest` through Cloudflare, over TLS on both hops, since the 2026-12-02 inngest-host-replace (inferred from a configuration read; first measured by the 2026-12-03T14:18:05Z probe row). Until the 2026-12-03T14:03Z archive of the private app rows, the errored private app row also received a plain-HTTP poll on the private network; that poll was measured as stopped after the archive (#12742 comments 7380826902 and 7383483658), and on the host serving from 2026-12-04 the probe listed only the public URL (#12742 comment 7406161806). The scheduler\'s certificate check toward the Cloudflare edge is measured per Inngest build and server architecture, and holds only for the builds that ledger row records as verified; a CLI version change, a non-amd64 server type or a trust-store override re-opens it until re-measured. The poll carries an HMAC signature and no user content; Cloudflare terminates TLS and sees it in plaintext. A private-URL app row re-created later would bring back a plain-HTTP poll on the private network on each 60 s tick while that row errors. Other private-network links stay as recorded, including the plain-HTTP registry pulls (accepted to 2027-01-31, #10136). See Privacy Policy Section 11. This marker fires on the merge of PR #13531.]**'

CC_ANCHOR = 'The line "TLS 1.2+ enforced everywhere" is still not asserted. This marker fires on the merge of PR #12737.'

M_CC = '\n  > **Superseded 2026-12-04 (#12742)**, as to "including event payloads sent to the dedicated Inngest host, port 8288 (INNGEST_BASE_URL), is not TLS-encrypted" in the 2026-10-15 note above and "some of it, including the Inngest `sdk_url` poll between the web hosts and the job scheduler (#10538), is not TLS-encrypted" in the 2026-11-13 note above: traffic between the web hosts and the job scheduler is TLS-encrypted in the normal state and is not TLS-encrypted in some conditions; the conditions and the measurements are recorded at PA-13 (g)(14). Not asserted: TLS for all server-to-server traffic on the Hetzner private network; some of it is not TLS-encrypted, including the plain-HTTP registry pulls (accepted to 2027-01-31, #10136). The line "TLS 1.2+ enforced everywhere" is still not asserted. This marker fires on the merge of PR #13531.'

LEDGER_OLD = 'The published documents over-disclose this leg as not TLS-encrypted until #12742 item 7 (CLO).'

LEDGER_NEW = 'No published document claims TLS for this leg: Privacy Policy Section 11 and DPD 8.1(c) say only that traffic between the web servers and the job scheduler is not TLS-encrypted in some conditions, which covers a re-created private-URL app row (#12742 item 7; CLO agent ruling 2026-12-04).'

CR_Q4_OLD = 'and the DPA template and register equivalents"'

CR_Q4_NEW = 'and the DPA template and register equivalents [Superseded 2026-12-04 (#12742), as to Q-4 being open: discharged on the merge of PR #13531, which carries the revised wording; see 2026-12-counsel-review-12742.md. If PR #13531 closes unmerged, Q-4 stays open.]"'

CR_ADD_OLD = 'from its old wording \'(2026-11-20) without an owner-typed record\'"]'

CR_ADD_NEW = 'from its old wording \'(2026-11-20) without an owner-typed record\'", "2026-12-04 Q-4 discharge marker (#12742; fires on the merge of PR #13531): see the Q-4 bracket in open_follow_ups and 2026-12-counsel-review-12742.md"]'

PP = "docs/legal/privacy-policy.md"
PP_M = "plugins/soleur/docs/pages/legal/privacy-policy.md"
DPD = "docs/legal/data-protection-disclosure.md"
DPD_M = "plugins/soleur/docs/pages/legal/data-protection-disclosure.md"
DPA = "knowledge-base/legal/data-processing-agreement-template.md"
A30 = "knowledge-base/legal/article-30-register.md"
LEDGER = "scripts/encryption-posture-ledger.json"
CR10479 = "knowledge-base/legal/audits/2026-11-counsel-review-10479.md"
HERO_MIRRORS = [PP_M, DPD_M]

EDITS = [
 (PP, PP_OLD, PP_NEW), (PP_M, PP_OLD, PP_NEW),
 (DPD, DPD_OLD, DPD_NEW), (DPD_M, DPD_OLD, DPD_NEW),
 (PP, LU_ANCHOR, LU_ANCHOR + PP_LU_ENTRY), (PP_M, LU_ANCHOR, LU_ANCHOR + PP_LU_ENTRY),
 (DPD, LU_ANCHOR, LU_ANCHOR + DPD_LU_ENTRY), (DPD_M, LU_ANCHOR, LU_ANCHOR + DPD_LU_ENTRY),
 (DPA, DPA180_OLD, DPA180_NEW), (DPA, DPA373_OLD, DPA373_NEW),
 (A30, F + " (2) Encryption at rest at storage layer", F + M_PA1 + " (2) Encryption at rest at storage layer"),
 (A30, F + " (2) Encryption at rest (Supabase managed). (3) Supabase Row", F + M_PA234 + " (2) Encryption at rest (Supabase managed). (3) Supabase Row"),
 (A30, F + " **[Added 2026-10-15 (#10136): the Stripe webhook's", F + M_PA234 + " **[Added 2026-10-15 (#10136): the Stripe webhook's"),
 (A30, F + " `noindex` meta tag on shared pages", F + M_PA234 + " `noindex` meta tag on shared pages"),
 (A30, "corrects this marker and Privacy Policy Section 11 the same day. " + F + " |", "corrects this marker and Privacy Policy Section 11 the same day. " + F + M_PA13 + " |"),
 (A30, CC_ANCHOR, CC_ANCHOR + M_CC),
 (LEDGER, LEDGER_OLD, LEDGER_NEW),
 (CR10479, CR_Q4_OLD, CR_Q4_NEW), (CR10479, CR_ADD_OLD, CR_ADD_NEW),
]

DATE_BOUND = {"PP_NEW", "DPD_NEW", "PP_LU_ENTRY", "DPD_LU_ENTRY"}
