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

M_PA1 = ' **[Superseded 2026-12-04 (#12742), as to "including events sent to the job scheduler, is not TLS-encrypted" in the 2026-10-15 marker above and "some of it, including the Inngest `sdk_url` poll between the web hosts and the job scheduler (#10538), is not TLS-encrypted" in the 2026-11-13 marker above: traffic between the web hosts and the job scheduler is not TLS-encrypted in some conditions; those conditions, where and for which builds it is TLS-encrypted, and the measurements are recorded at PA-13 (g)(14). Other private-network links stay as recorded. See Privacy Policy Section 11. This marker fires on the merge of PR #13531.]**'

M_PA234 = ' **[Superseded 2026-12-04 (#12742), as to "some of it, including the Inngest `sdk_url` poll between the web hosts and the job scheduler (#10538), is not TLS-encrypted" in the 2026-11-13 marker above: traffic between the web hosts and the job scheduler is not TLS-encrypted in some conditions; those conditions, where and for which builds it is TLS-encrypted, and the measurements are recorded at PA-13 (g)(14). Other private-network links stay as recorded. See Privacy Policy Section 11. This marker fires on the merge of PR #13531.]**'

M_PA13 = ' **[Superseded 2026-12-04 (#12742), as to "over plain HTTP on the Hetzner private network, with no TLS" and "The event key (in the `/e/<key>` path) also crosses that hop in clear, and so does the signing key as the bearer on the app\'s run-list reads" in item (14), and as to "the Inngest `sdk_url` poll between the web hosts and the job scheduler stays plain HTTP on the private network (#10538)" in the 2026-11-13 marker above: traffic between the web hosts and the job scheduler is not TLS-encrypted in some conditions; those conditions, where and for which builds it is TLS-encrypted, and the measurements are set out in (i) and (ii). (i) Web app to scheduler (ledger row \'web-platform app (web hosts) -> dedicated inngest host\'): TLS 1.2+ to the scheduler\'s TLS terminator on port 8443 since 2026-10-26; the app verifies the terminator\'s certificate against a pinned self-signed certificate (CA:FALSE, SAN IP:10.0.1.40) that `NODE_EXTRA_CA_CERTS` adds to Node\'s default trust store and, with the `INNGEST_LINK_TLS` flag set, fails the deployment rather than downgrading (`resolve_inngest_link` in `apps/web-platform/infra/ci-deploy.sh`). It is still plain HTTP to port 8288 in four conditions (code and configuration read 2026-12-04, not a wire capture): a newly created web host\'s first container, which `apps/web-platform/infra/cloud-init.yml` starts with the plain-HTTP address, until the first deployment to that host; a deployment that finds the `INNGEST_LINK_TLS` flag cleanly absent, or its `pending:` lease lapsed; the scheduler\'s legacy port-8288 listener, which still accepts connections from the web hosts\' private addresses (`apps/web-platform/infra/cloud-init-inngest.yml`, counter `legacy_8288`); and the web hosts\' Inngest probes, which fall back to plain HTTP to port 8288 when `/mnt/data/inngest-link/inngest-link.env` is missing or invalid (`_link_env_resolve` in `apps/web-platform/infra/inngest-registry-probe.sh` and `apps/web-platform/infra/inngest-doublefire-probe.sh`). In the first three, the event payloads listed in this item, the event key and the hashed signing key (`signkey-prod-<sha256>`, the bearer on the app\'s run-list reads; `hashSigningKey` in `apps/web-platform/lib/inngest/list-runs.ts`) cross in clear. The probes send a GraphQL query with no key and receive the function registry or run metadata (run id, function id, status and times), with no user content. 12 packets reached the legacy listener on 2026-11-16 (breach register, 2026-11-17 row: not a personal data breach; #12887). Clearing the `INNGEST_LINK_TLS` flag as a standing state (`inngest-link-flip.yml` action=off, which removes the flag and redeploys on plain HTTP, or deleting the Doppler secret, after which the next web deployment resolves `http_default`) makes plain HTTP the normal state of this limb and corrects this marker, Privacy Policy Section 11, Data Protection Disclosure Section 8.1(c) and the DPA template the same day. (ii) Scheduler to web app, the `sdk_url` poll (ledger row \'dedicated inngest host -> web-platform app sdk_url poll\'): `https://app.soleur.ai/api/inngest` through Cloudflare, over TLS on both hops, since the 2026-12-02 inngest-host-replace (inferred from a configuration read; first measured by the 2026-12-03T14:18:05Z probe row). Until the 2026-12-03T14:03Z archive of the private app rows, the errored private app row also received a plain-HTTP poll on the private network; that poll was measured as stopped after the archive (#12742 comments 7380826902 and 7383483658), and on the host serving from 2026-12-04 the probe listed only the public URL (#12742 comment 7406161806). The scheduler\'s certificate check toward the Cloudflare edge is measured per Inngest build and server architecture, and holds only for the builds that ledger row records as verified; a CLI version change, a non-amd64 server type or a trust-store override re-opens it until re-measured. The poll carries an HMAC signature and no user content; Cloudflare terminates TLS and sees it in plaintext. A private-URL app row re-created later would bring back a plain-HTTP poll on the private network on each 60 s tick while that row errors. Other private-network links stay as recorded, including the plain-HTTP registry pulls (accepted to 2027-01-31, #10136). See Privacy Policy Section 11. This marker fires on the merge of PR #13531.]**'

CC_ANCHOR = 'The line "TLS 1.2+ enforced everywhere" is still not asserted. This marker fires on the merge of PR #12737.'

M_CC = '\n  > **Superseded 2026-12-04 (#12742)**, as to "including event payloads sent to the dedicated Inngest host, port 8288 (INNGEST_BASE_URL), is not TLS-encrypted" in the 2026-10-15 note above and "some of it, including the Inngest `sdk_url` poll between the web hosts and the job scheduler (#10538), is not TLS-encrypted" in the 2026-11-13 note above: traffic between the web hosts and the job scheduler is not TLS-encrypted in some conditions; those conditions, where and for which builds it is TLS-encrypted, and the measurements are recorded at PA-13 (g)(14). Not asserted: TLS for all server-to-server traffic on the Hetzner private network; some of it is not TLS-encrypted, including the plain-HTTP registry pulls (accepted to 2027-01-31, #10136). The line "TLS 1.2+ enforced everywhere" is still not asserted. This marker fires on the merge of PR #13531.'

LEDGER_OLD = 'The published documents over-disclose this leg as not TLS-encrypted until #12742 item 7 (CLO).'

LEDGER_NEW = 'No published document claims TLS for this leg\'s hop 1 (the dedicated inngest host to the Cloudflare edge); hop 2 is the published Cloudflare-to-origin claim, anchored on the \'Cloudflare edge -> web hosts origin\' row. As to scheduler traffic, Privacy Policy Section 11 and DPD 8.1(c) say only that traffic between the web servers and the job scheduler is not TLS-encrypted in some conditions, which covers a re-created private-URL app row (#12742 item 7; CLO agent ruling 2026-12-04).'

CR_Q4_OLD = 'and the DPA template and register equivalents"'

CR_Q4_NEW = 'and the DPA template and register equivalents [Superseded 2026-12-04 (#12742), as to Q-4 being open: discharged on the merge of PR #13531, which carries the revised wording; see 2026-12-counsel-review-12742.md. If PR #13531 closes unmerged, Q-4 stays open.]"'

CR_Q4_BODY_OLD = 'Q-2 to Q-6 stay open as written.'

CR_Q4_BODY_NEW = 'Q-2 to Q-6 stay open as written.\n  >\n  > **Superseded 2026-12-04 (#12742), as to Q-4 in "Q-1 to Q-6, as listed in the frontmatter `open_follow_ups`" and in "Q-2 to Q-6 stay open as written" above:** Q-4 is discharged on the merge of PR #13531, which carries the revised wording; see `2026-12-counsel-review-12742.md`. If PR #13531 closes unmerged, Q-4 stays open.'

CR_Q3_OLD = "Q-3: the owner's own words for the 2026-11-13 new acceptance, on #12742 (owner-pending; an agent cannot supply them)"

CR_Q3_NEW = "Q-3: the owner's own words for the 2026-11-13 new acceptance, on #12742 (owner-pending; an agent cannot supply them) [Superseded 2026-12-04 (#12742), as to 'on #12742': PR #13531 closes #12742; on its merge Q-3 moves to #10538, where the 2026-11-13 acceptance was posted (comment 6846245981), and #10538 stays open until Q-3 is recorded. If PR #13531 closes unmerged, Q-3 stays on #12742. See 2026-12-counsel-review-12742.md.]"

CR_Q3_BODY_OLD = "- Q-3 in particular: the owner's own signed words for the 2026-11-13 acceptance are pending and go on #12742.\n"

CR_Q3_BODY_NEW = "- Q-3 in particular: the owner's own signed words for the 2026-11-13 acceptance are pending and go on #12742.\n\n  > **Superseded 2026-12-04 (#12742), as to \"go on #12742\":** PR #13531 closes #12742. On its merge, Q-3 moves to #10538, where the 2026-11-13 acceptance was posted (comment 6846245981), and #10538 stays open until Q-3 is recorded. If PR #13531 closes unmerged, Q-3 stays on #12742.\n\n"

CR_ADD_OLD ='from its old wording \'(2026-11-20) without an owner-typed record\'"]'

CR_ADD_NEW = 'from its old wording \'(2026-11-20) without an owner-typed record\'", "2026-12-04 Q-4 discharge and Q-3 re-home markers (#12742; fire on the merge of PR #13531): see the Q-3 and Q-4 brackets in open_follow_ups, the two 2026-12-04 blockquotes under Open conditions carried, and 2026-12-counsel-review-12742.md"]'

HOP_HEAD = ' **[Superseded 2026-12-04 (#12742), as to "'

HOP_TAIL = '" in the 2026-10-15 note above: what that note lists crosses the link between the web hosts and the job scheduler, which is not TLS-encrypted in some conditions; those conditions, where and for which builds it is TLS-encrypted, and the measurements are recorded at PA-13 (g)(14). This marker fires on the merge of PR #13531.]**'

# L1 (2026-12-04 panel): one marker under each 2026-10-15 "plain-HTTP hop" note; each anchor is the full note, unique on origin/main
# (PA-16 and PA-21 carry the same note text, so their anchors add the bytes that follow the cell).
N_PA3 = "**[Added 2026-10-15 (#10136): the Stripe webhook's `finance.payment_failed` event payload crosses the plain-HTTP hop described at PA-13 (g)(14), when it is sent (it is sent only with an active scope grant); provenance as there.]**"
N_PA17 = '**[Added 2026-10-15 (#10136): the GitHub webhook event payloads cross the plain-HTTP hop described at PA-13 (g)(14); it is not asserted that any redaction at the route covers every event; provenance as there.]**'
N_SPAWN = '**[Added 2026-10-15 (#10136): the `agent.spawn.requested` event crosses the plain-HTTP hop described at PA-13 (g)(14); provenance as there.]**'
N_PA22 = '**[Added 2026-10-15 (#10136): the `agent.spawn.requested` event crosses the plain-HTTP hop described at PA-13 (g)(14) and, on failure only, a forwarded copy of the original event plus the error message also crosses it (contents of the message not asserted); provenance as there.]**'
N_PA27 = '**[Added 2026-10-15 (#10136): the `email/inbound.received` event crosses the plain-HTTP hop described at PA-13 (g)(14); provenance as there.]**'
N_PA29 = '**[Added 2026-10-15 (#10136): for manual runs, the run event crosses the plain-HTTP hop described at PA-13 (g)(14); the payloads of scheduled runs are not asserted; provenance as there.]**'
AFTER_PA16 = ' |\n\nADR-034'
AFTER_PA21 = ' |\n\n---\n\n## Processing Activity 22'

M_HOP_PA3 = HOP_HEAD + "the Stripe webhook's `finance.payment_failed` event payload crosses the plain-HTTP hop described at PA-13 (g)(14)" + HOP_TAIL
M_HOP_PA17 = HOP_HEAD + 'the GitHub webhook event payloads cross the plain-HTTP hop described at PA-13 (g)(14)' + HOP_TAIL
M_HOP_SPAWN = HOP_HEAD + 'the `agent.spawn.requested` event crosses the plain-HTTP hop described at PA-13 (g)(14)' + HOP_TAIL
M_HOP_PA22 = HOP_HEAD + 'the `agent.spawn.requested` event crosses the plain-HTTP hop described at PA-13 (g)(14)" and "a forwarded copy of the original event plus the error message also crosses it' + HOP_TAIL
M_HOP_PA27 = HOP_HEAD + 'the `email/inbound.received` event crosses the plain-HTTP hop described at PA-13 (g)(14)' + HOP_TAIL
M_HOP_PA29 = HOP_HEAD + 'for manual runs, the run event crosses the plain-HTTP hop described at PA-13 (g)(14)' + HOP_TAIL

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
 (A30, N_PA3, N_PA3 + M_HOP_PA3), (A30, N_PA17, N_PA17 + M_HOP_PA17),
 (A30, N_SPAWN + AFTER_PA16, N_SPAWN + M_HOP_SPAWN + AFTER_PA16), (A30, N_SPAWN + AFTER_PA21, N_SPAWN + M_HOP_SPAWN + AFTER_PA21),
 (A30, N_PA22, N_PA22 + M_HOP_PA22), (A30, N_PA27, N_PA27 + M_HOP_PA27), (A30, N_PA29, N_PA29 + M_HOP_PA29),
 (LEDGER, LEDGER_OLD, LEDGER_NEW),
 (CR10479, CR_Q4_OLD, CR_Q4_NEW), (CR10479, CR_ADD_OLD, CR_ADD_NEW),
 (CR10479, CR_Q4_BODY_OLD, CR_Q4_BODY_NEW), (CR10479, CR_Q3_OLD, CR_Q3_NEW), (CR10479, CR_Q3_BODY_OLD, CR_Q3_BODY_NEW),
]

DATE_BOUND = {"PP_NEW", "DPD_NEW", "PP_LU_ENTRY", "DPD_LU_ENTRY"}
