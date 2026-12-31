---
title: "Article 33(5) Breach Register — index of personal-data breach determinations"
type: breach-register
date: 2026-09-03
issue: 7717
status: draft-requires-counsel-review
controller: "Jikigai SARL, 25 rue de Ponthieu, 75008 Paris, France — RCS Paris 927 585 729"
related:
  - knowledge-base/legal/article-30-register.md
  - knowledge-base/legal/article-30-2-register.md
  - knowledge-base/legal/statutory-response-catalog.md
  - knowledge-base/legal/compliance-posture.md
  - knowledge-base/legal/audits/2026-06-29-inngest-prd-rls-reachability-gdpr-determination.md
  - knowledge-base/legal/audits/2026-08-06-alpha-tester-controller-processor-determination.md
  - knowledge-base/legal/audits/2026-08-17-clo-ruling-cla-evidence-admin-bypass-7597.md
  - knowledge-base/legal/audits/2026-09-8209-prior-exposure-assessment.md
  - knowledge-base/legal/audits/2026-09-24-8623-c4-render-exposure-assessment.md
  - knowledge-base/legal/audits/2026-09-25-8754-inngest-cloud-firewall-determination.md
  - knowledge-base/legal/audits/2026-09-30-8609-runtime-app-key-exposure-assessment.md
  - knowledge-base/legal/audits/2026-10-28-clo-determination-11303-gated-tier-allowedtools-bypass.md
  - knowledge-base/legal/audits/2026-10-29-clo-determination-11294-random-id-log-exposure-art-4-12.md
  - knowledge-base/legal/audits/2026-10-31-clo-determination-10455-shared-home-sibling-read-art-4-12.md
  - knowledge-base/legal/audits/2026-11-08-clo-reassessment-11294-rotation-incomplete.md
  - knowledge-base/legal/audits/2026-11-08-clo-closing-11294-owner-decision-executed.md
  - knowledge-base/engineering/operations/post-mortems/sentry-phantom-ingest-destination-unreachable-postmortem.md
  - knowledge-base/engineering/architecture/decisions/ADR-075-agent-sandbox-tenant-read-isolation.md
---

# Article 33(5) Breach Register — Jikigai SARL as controller

## Why this is a separate file

GDPR Art. 33(5) requires the controller to document personal-data breaches — the facts, the
effects, and the remedial action taken — so that the supervisory authority can verify
compliance with Art. 33. It is **not** an Art. 30(1) limb. Art. 30(1) enumerates a closed list
of limbs (a)–(g) and breach documentation is not among them, and CNIL practice keeps a
*registre des violations* distinct from the *registre des traitements*. Recording these
determinations inside `knowledge-base/legal/article-30-register.md` would invite the reading
that Jikigai treats Art. 33(5) documentation as an Art. 30 limb — an error that costs
credibility in an Art. 58(1)(a) exchange.

The corpus already carries this separation: `knowledge-base/legal/article-30-2-register.md`
exists as a distinct file for Art. 30(2) processor-capacity records. This file follows that
precedent. See ADR-200.

This register is kept in Jikigai's **controller** capacity, which is the capacity Art. 33(5)
binds. Where Jikigai acts as processor, its duty is the Art. 33(2) duty to notify the
controller without undue delay; processor-capacity records are kept in
`knowledge-base/legal/article-30-2-register.md`. The 2026-08-06 determination is indexed here
because its controller limb (PA-34, PA-35) is the limb the Art. 4(12) finding addresses.

**Not to be confused with #3686.** That issue proposes a durable `security_events` runtime
table citing the same article. That is a *runtime event* surface; this is an index of
*determinations*. They are complementary, and the corpus must not grow two things both called
"the Art. 33(5) register".

## What this register is, and is not

**It is an index, not a transcription.** Art. 33(5) is discharged by the per-incident
documentation itself, which already exists in the canonical files cited in the last column.
Duplicating those files here would mint a second copy that drifts, and this repository's gates
measure *agreement* rather than *truth* — two byte-identical copies of a stale sentence pass
everything. Rows are summaries with stable canonical pointers. **No fenced determination block
is reproduced, and no signed instrument is amended.**

Rows are nonetheless self-sufficient on notifiability: a reader must be able to see, without
opening the source, whether Art. 33 and Art. 34 were engaged and whether any evidentiary limb
came back inconclusive. Art. 33 (supervisory authority) and Art. 34 (data subject) are
**different tests** and are recorded in separate columns; neither is inferred from the other.

## Inclusion predicate

An event is indexed here when **both** limbs hold:

1. a **breach-shaped fact pattern** — an actual or suspected security event touching personal
   data — arose; **and**
2. it was **assessed against Art. 4(12)** and a determination was recorded.

The predicate is conjunctive, and stating it is what makes "every determination" falsifiable
rather than rhetorical.

**Expressly excluded — screening outputs.** A post-incident review generated from
`plugins/soleur/skills/incident/templates/pir.md` carries `art_33_triggered:` frontmatter.
Where that field reads `false` on an availability-only or credential-only incident, it is a
**screening output, not a determination**, and is not indexed. Measured 2026-09-03 on `main`:
**102** post-mortems under `knowledge-base/engineering/operations/post-mortems/` carry
`art_33_triggered`, unchanged at this PR's HEAD. (A repo-wide total is deliberately not quoted:
it counts plans, specs, this ADR and the guard's own source, so any PR discussing the field moves
it — including this one, which moved it too — measured 116 at the merge-base and 123 at HEAD; an earlier revision said 115 to 119, true only mid-branch and not re-measured after ADR-200, the guard and the spec docs landed. The post-mortem count is the figure the
predicate turns on, and it is stable.) Indexing screening outputs would bury five determinations in a hundred routine
negatives.

**Expressly excluded — prospective clearances.** A review concluding that a *planned change*
engages no Art. 33 or Art. 34 duty is not breach documentation: no fact pattern arose. If every
Art. 30 amendment review reciting "this change engages nothing" earned a row, the register
would become a log of routine change approvals and an Art. 58(1)(a) reader could no longer
distinguish incidents from housekeeping — defeating the verification purpose the register
exists to serve.

Files that are determination-shaped under the CI guard's pinned pattern but fall outside this
predicate are **not silently dropped**: each carries a committed `NOT_TRANSCRIBED` waiver with
a reason, listed under §Excluded records below and checked by
`scripts/lint-legal-registers.sh`, which is registered in `scripts/test-all.sh` and is
**BLOCKING** as of 2026-09-07 (#7787): a finding fails the required `test` context. It landed
advisory for one merge cycle and was promoted on measured evidence -- zero findings across that
window, including two substantive legal amendments. The rc=2 asymmetry is unchanged by the
promotion: an "I cannot decide" was always a hard failure and still is, which is what keeps a
broken corpus distinguishable from a clean one. The control is real and its enforcement level is
stated rather than implied.

## Provenance — why this file is dated 2026-09-03

Each determination below was made and documented **at the time of its event**, in the canonical
file cited in its last column. Until this register was created they were discoverable only by
knowing which incident to look for — enumerable in principle, not in practice.

Creating this index is an **Art. 5(2) accountability improvement**. Accountability means being
able to *demonstrate* compliance, and documentation that cannot be enumerated cannot be
demonstrated on request. The delay in creating the index is recorded here rather than elided.

**It is not an Art. 33(5) breach.** That article prescribes no register form; per-incident
documentation discharges it, and that documentation existed throughout. It is not an Art. 30
gap either — the Art. 30(1) limbs are closed and breach documentation is not among them.

**This file alters, revisits and re-dates nothing.** Every determination stands exactly as
made and signed. Where a row records a correction, the correction is an annotation appended to
the canonical record under its own dated marker, never an edit to signed text.

## Index of determinations

| Date | Event | PA(s) touched | Awareness anchor (Art. 33(1) clock origin) | Determination | Art. 33 engaged? | Art. 34 engaged? | Evidentiary limbs inconclusive? | Canonical source |
|---|---|---|---|---|---|---|---|---|
| 2026-05-15 | Art. 5(2) accountability evidence for PA-8 was regenerated against the US shadow org `jikigai-us`: the audit script's region probe returned the first host to answer `/users/me/`, which was `sentry.io`, while the IaC tfstate stayed pinned to that US cluster. The artifact was then cited by PA-8 as the DE-residency evidence, raising a suspected unlawful third-country transfer | PA-8 | 2026-05-15 — surfaced by the audit artifact itself: its own `**API host:** sentry.io` line prompted the residency review recorded in the same file's §Correction (2026-05-15) | Not a notifiable breach. No personal data left the EEA: user-event ingest is DE-bound, anchored by the production DSN cluster substring `o4511123328466944.ingest.de.sentry.io` (the authoritative residency signal per learning `2026-05-15-sentry-dsn-cluster-substring-authoritative-residency.md`). What the US cluster held was monitor and alert-rule metadata, not personal data. Remediated in PR #3863: the `SENTRY_API_HOST` default flipped to `de.sentry.io`, the probe loop reversed, and a fail-closed residency-mismatch detector added that refuses to emit an artifact when the probed host disagrees with the DSN cluster | No | No | **Partially — on the accountability limb only, not on notifiability.** The Art. 33 determination is closed on its own facts. What remains open is the Art. 5(2) *evidence*: this artifact was generated from the wrong cluster and its replacement is pending at **#3861** (Phase A2 cluster surgery), after which a regenerated `sentry-migration-audit-<post-fix-date>.md` becomes the load-bearing §5(2) artifact and PA-8's pointer is updated | `knowledge-base/legal/audits/sentry-migration-audit-2026-05-15.md` |
| 2026-05-16 | Sentry phantom-ingest: prd runtime error/event envelopes POSTed for ~49 days to an org the operator could not, at the time, enumerate or administer | PA-8 | 2026-05-16T12:50:00Z — surfaced externally/manually during A2 brainstorm prereq verification, **not by any monitor**; MTTD ~49 days from DSN introduction 2026-03-28T18:03:00Z | Not a notifiable breach. Phase 9 (2026-05-19) reattributed the apparent non-ownership to an internal `SENTRY_AUTH_TOKEN` membership-scope defect: Sentry support confirmed in writing that **both** `jikigai` and `jikigai-eu` are owned by the operator's user and that all audit-log actions in both were performed by it. No third-party recipient, no cross-controller transfer, no sub-processor outside operator control | No | No | **No.** Phase 9 (2026-05-19) closed both questions this cell previously left open. **Ownership:** Sentry support confirmed in writing that `jikigai` and `jikigai-eu` are both owned by the operator's user and that every audit-log action in both was performed by it. **Enumeration:** the affected population is **10** operator-adjacent accounts (founders, team, bot, internal QA, and 2 friends-of-team test signups under operator instruction), matching Art. 30 PA-8 §(d). The one residual an earlier revision recorded here — the granular causal mechanism at theory state T3 — is also closed: **T3 was RESOLVED 2026-05-21 and promoted to T4** (post-mortem frontmatter `t3_resolved_at: "2026-05-21T07:00:00Z"`, `t3_mechanism: "T4-internal-integration-proxy-user-membership-boundary"`; evidence at `knowledge-base/legal/audits/2026-05-21-sentry-token-t3-resolution.md`), the mechanism being the Internal Integration proxy-user membership scope in superposition with the `eu.sentry.io` `activeorg` slug-rewrite bug. **No evidentiary limb remains open on this determination.** One discrepancy inside the source is recorded here because it is visible to anyone who opens it, and it is **not** an open limb: the PIR's §Summary reads "operator + 8 operator-adjacent accounts … plus 2 friends-of-team test signups" — eleven — against the ten its §Authenticated app user paragraph and its frontmatter both give. 8 + 2 = 10 exactly, so the surplus of one is the **operator**, counted separately from the founders who already contain him; the 2 signups are counted once. Neither the Art. 33 nor the Art. 34 conclusion turns on it. | `knowledge-base/engineering/operations/post-mortems/sentry-phantom-ingest-destination-unreachable-postmortem.md` |
| 2026-06-29 | RLS disabled on 14 public tables of Supabase project `soleur-inngest-prd` (`pigsfuxruiopinouvjwy`); PostgREST public schema reachable in principle by any holder of the project anon key. Tables can embed event payloads, step I/O and tenant identifiers incl. `event_user` and `worker_ip`. Exposure window 2026-06-17 → 2026-06-29 (~12 days) | Not attributed to a Processing Activity in the source. PA-8 §(g) now carries the Art. 33 evidentiary-chain limitation this determination motivated | 2026-06-22 — Supabase security advisor flagged `rls_disabled_in_public` | REACHABILITY-ONLY, no notifiable breach. No Art. 4(12) breach arose. Rests **primarily on the absent exploitation precondition** — this project's anon key was never published in any client bundle or commit (clean tree + full git-history pickaxe) — not on absence of access evidence. DISCHARGED | No | No | **Yes** — the access-log dimension is INCONCLUSIVE and expressly **not certified clean** for 2026-06-17 → ~2026-06-27. Two annotations narrow it further: the 2026-08-26 addendum established `edge_logs` is uninstrumented on this project so its zero was never evidence; the 2026-09-03 addendum established that `auth_logs` is instrumented (weak positive value) and that `postgrest_logs`, the source that records REST traffic, was never queried, and that window is recorded as not established to be recoverable (no retrieval was attempted and no probe is cited; see the 2026-09-03 addendum at the canonical record) | `knowledge-base/legal/audits/2026-06-29-inngest-prd-rls-reachability-gdpr-determination.md` |
| 2026-08-06 | Operator ran Soleur agents against an alpha tester's repository content under a Jikigai Anthropic API key, at the tester's request, with no Art. 28(3) instrument in place | PA-34 and PA-35 (controller limb); record P-1 in the Art. 30(2) register (processor limb) | 2026-08-06 — same-day session-scope reconstruction of the run; the source gives no separate awareness moment and states expressly that no notification clock is running | Not a personal-data breach under Art. 4(12): the finding fails on the **security** limb, being a lawfulness-and-documentation failure of a different defect class. **Contested, and recorded as such** — the source preserves the contrary argument that the processing can be argued into "unauthorised" within Art. 4(12) and records that argument as **not frivolous**, and states in terms that it does not conclude nothing happened | No — contested; see the preserved counter-argument in the source | No — contested, as above | **Yes — and it is an evidentiary limb, not a workflow one.** The source records at §7 that a directory listing surfaced French business-register (RNE) *pouvoirs* sample data, which names **company officers — natural persons** (the source's own `data_subjects` frontmatter says so). The transcript shows these as a directory listing **with no evidence their contents were read, and it cannot positively exclude a partial read**; the source states that this does not convert into a clean bill of health and that the tester-facing message must not claim no personal data was involved. That is the material open limb. An earlier draft recorded a document-workflow point instead (frontmatter status vs `BLOCKED`), which is not an evidentiary limb — and which the source pre-empts at its header: v1 CLO attestation is *internal*, `draft-requires-counsel-review` refers to *external* counsel, and `BLOCKED` is a disposition on conditions C1-C9. The three are consistent by design | `knowledge-base/legal/audits/2026-08-06-alpha-tester-controller-processor-determination.md` |
| 2026-09-03 | Two live API tokens (`SENTRY_AUTH_TOKEN`, `BETTERSTACK_API_TOKEN_READONLY`, both Doppler `soleur/prd_terraform`) were rendered in cleartext into an agent session transcript by `bash -x`, which echoes commands after expansion. Exposure channel bounded to the operator's own session and the Anthropic agent context | PA-8 | 2026-09-03T15:33:16Z — detected on sight by the operator and filed as #7797 `priority/p0-critical`; no monitor surfaced it, and none could — the leak is a legitimate value rendered into a legitimate stream | **REACHABILITY-ONLY, no notifiable breach — FINAL (read limb closed by decision 2026-09-14, #7945).** Art. 4(12) limb 1 (breach of security) is **conceded**: an Art. 32(1)(b) confidentiality measure failed. Limb 2 (unauthorised access or disclosure) is **not established** — no unauthorised recipient of the credential is established. The post-mortem's original ground ("no personal data reached the transcript") is **withdrawn** as answering the wrong question: Art. 4(12) reaches *access to* personal data, and PA-8 §(g) records that the Sentry read path surfaces `message`/`breadcrumb`/`tag`/`user.*` values the `sentry-scrub.ts` key-name scrub does NOT remove. The conclusion survives on the catalog's standing rule that **reachability alone does not start the Art. 33 clock**. The two halves are recorded **asymmetrically**: Better Stack closed 2026-09-03T20:10Z (revoked, read-only); Sentry **still live at ≥4 days**, org read *and* write. **Superseded 2026-09-08:** the Sentry half closed 2026-09-08T10:34Z (token revoked and replaced; §Corrections — 2026-09-08). Disposition FINAL applied in-cell 2026-09-14; reasoning at the canonical source's 2026-09-14 addendum | No — final (by decision 2026-09-14) | No — assessed on its own facts (Art. 34 requires *high* risk; Art. 34(3)(a) available on the `userIdHash` path). If the §Re-opener of the determination's 2026-09-14 addendum fires (no limb is open since 2026-09-14), Art. 34 is **re-run, not inherited** | **Yes — read limb INCONCLUSIVE-BY-DECISION 2026-09-14** (closed; no instrument will be run; not a CLEAN, not exhaustion). Write limb CLEAN 2026-09-08 on the event classes the org audit log records. The three earlier states of this cell are the 2026-09-03 text quoted in §Corrections — 2026-09-08 and §Corrections — 2026-09-14 below; reasoning at the canonical source's 2026-09-14 addendum | `knowledge-base/legal/audits/2026-09-07-clo-determination-7797-credential-exposure-art-4-12.md` |
| 2026-08-17 | `cla-evidence` required status check failed (exit 127, `bun: command not found`) blocking all PRs; an admin bypass was used to land the repair PR #7597 on a surface PA-7 §(c) confirms processes personal data | PA-7, expressly **unchanged** — purposes, categories, recipients, retention and TOMs are untouched by a transient CI outage | 2026-08-16T23:38Z — first failing run of the `Record allowlist-bypass` step. The source records the failure onset and states no separate awareness moment; the determination is dated 2026-08-17 | No Art. 33 notification duty. Art. 4(12) requires destruction, loss, alteration, unauthorised disclosure of or access to personal data processed; **a record that was never created is not a record that was lost**. Confidentiality and integrity of the existing R2 store were untouched throughout and Object Lock held. APPROVED / DISCHARGED | No | **Not stated in source** — the source makes no Art. 34 finding, and its Art. 33 finding is not read as covering one | No — exposure was **measured** NIL, not assumed | `knowledge-base/legal/audits/2026-08-17-clo-ruling-cla-evidence-admin-bypass-7597.md` |
| 2026-09-23 | Four privileged credentials held in Doppler `soleur/prd_terraform` — `DOPPLER_TOKEN_TF` (a workplace **personal** token reading every Doppler project, the isolated `soleur-git-data-root` included), `CF_API_TOKEN_R2` (account-wide R2), `HCLOUD_TOKEN` (read/write Hetzner, which is root on any host through rescue, rebuild or a volume re-attach, and, through a server built from a retained root-disk snapshot, the contents of that disk; widened in-cell 2026-09-28, #8734) and a `GITHUB_APP_PRIVATE_KEY` of the soleur-ai App (3 installations, 2 outside `jikig-ai`) — were reachable by naming the repository-level CI secret `DOPPLER_TOKEN` from a workflow on any ref of the **public** repository `jikig-ai/soleur`, because `prd_terraform` is a branch config of `prd`. Two further paths reached the git-data root key: the repository secret `DOPPLER_TOKEN_GIT_DATA_ROOT`, and the state object `web-platform/git-data-root-key/terraform.tfstate`, which the `prd_terraform` R2 backend keys read. Exposure window **open-ended at the near end** until limb L5 dates it | PA-36 and PA-2 (the personal data ultimately reachable through the credentials); PA-12 §(g) records the Terraform-credential custody measures this work supersedes; the Cross-Cutting Secrets-management qualification carries the same reach | 2026-09-22 — the measurement session recorded in `knowledge-base/project/plans/archive/20261013-051752-2026-09-22-feat-evict-privileged-terraform-credentials-plan.md` (§Measurements, M1–M12). No monitor surfaced it and none could: every read is a legitimate read by a legitimate holder | **REACHABILITY-ONLY — an Art. 33 ASSESSMENT, not a presumed breach. PROVISIONAL.** Follows the 2026-06-29 row's precedent and the standing rule that reachability alone does not start the Art. 33 clock. It **departs** from 2026-06-29 on one material point, and the departure is recorded rather than inherited: that determination rested primarily on an **absent exploitation precondition** (a never-published key), and **no such ground is available here** — the credentials were live and nameable throughout. What bounds this matter instead is the **reachable class**: **write collaborators on `jikig-ai/soleur`, plus GitHub Apps installed on it holding `contents:write`**. Fork pull requests never received secrets. Remediation is the #8209 / ADR-241 tiering plus a required rotation of every reachable credential | No — on the facts established to date; re-opens with a FRESH 72h from awareness of any evidence of use | No — assessed on its own facts; Art. 34 is **re-run, not inherited**, if a limb flips. **Art. 33(2) processor notification to the two third-party installers of the soleur-ai App applies if the finding flips**, and that duty is not conditioned on the Art. 33(1) risk threshold | **Yes — all five, and none run in full (one L3 sub-limb run 2026-09-28, #8734).** (L1) the read-only GitHub non-`main` run census — counts and run ids only, never a value — which **must be gathered BEFORE operator steps O12 and O13 because Actions logs and run records expire at 90 days**; (L2) Doppler access logs for `prd_terraform` and `prd`; (L3) Hetzner rescue/rebuild/volume-attach actions, and a server built from a retained root-disk snapshot (image 411798619, #8734; widened in-cell 2026-09-28). Its image-use sub-limb was run 2026-09-28 and is CLEAN within [2026-07-23T15:34:04Z, 2026-09-28T08:01:45Z], the instant the image was deleted; the `web-probes-read` token-read limb and L3 as a whole stay INCONCLUSIVE; (L4) the Cloudflare account audit log; (L5) the start of the exposure window from the `prd_terraform` secret history. The org audit-log API is an Enterprise Cloud surface: if it refuses, that is recorded API-UNAVAILABLE and INCONCLUSIVE, never as clean | `knowledge-base/legal/audits/2026-09-8209-prior-exposure-assessment.md` |
| 2026-09-23 | Outbound-email refusal errors (2026-06-09 until the merge of PR #8617) carried the recipient address, and offline review-gate notifications carried the address and a 240-character body preview, to disclosed processors: journald on the web host, Better Stack, Sentry (issue titles) and Resend | PA-28 | 2026-09-23 — the #8532 plan review traced the refusal path from `outbound-compliance.ts` to the three log sinks; the offline-notification path was found by the PR #8617 review panel the same day | **Not a breach** under Art. 4(12) (CLO determination, 2026-09-23): every recipient is a processor under DPA and there was no unauthorised access. It is a transparency and data-minimisation defect, remediated by PR #8617 (from its merge) and a Sentry purge of the refusal issues owed after the merge; Better Stack, journald and the Resend copies expire on their disclosed bounds, with one exception: the four Hetzner snapshot images of web-1's root disk taken 2026-06-18 to 2026-07-23 copy the journal as it stood on those dates, fall inside no disclosed bound, and persist until deleted. Their disposition and hard expiry (2026-10-06) are recorded under #8532. Recorded in PA-28 §(c) (2026-09-23 amendment, #8617) and in the privacy-policy, GDPR-policy and DPD correction notices of 2026-09-23 | No | No — no breach, so no Art. 34 question arises | No | `knowledge-base/legal/article-30-register.md` |
| 2026-09-24 | The web-platform C4 re-render (`c4-render.ts`, `runLikeC4`) spawned `likec4@1.50.0` with `cwd` = the tenant workspace's diagrams directory, so a `likec4.config.{js,cjs,mjs,ts,cts,mts}` placed there by the tenant (a commit) or by the tenant's agent (an untracked write) would **execute** as the app container's user on the next `.c4` save, and a JSON config's `include.paths` or a symlink would pull another directory's sources into a model committed to the tenant's repository. A same-uid child could read the server's process environment (production secrets) and other tenants' checkouts under `/workspaces`. Exposure window opens 2026-06-05T11:40:39Z (deploy dispatch of the #4965 release; corrected in-cell 2026-09-24 from 11:41:52Z, the run's completion, moving no render) and closes on the production deploy carrying PR #8687, **which has not merged at the date of this row**. In sub-window A (to 2026-06-16T13:54:22Z, release of #5416) the `PUT /api/kb/c4/[...path]` route checked **no flag** | PA-2 (other tenants' workspace files on the serving web host); repository content of connected users reachable through the App key in the server environment. No Art. 30 change | 2026-09-23T16:12:36Z — the filing of #8623 by the #8542 follow-up review audit, which measured config execution on the CLI invocation shape. No monitor surfaced it and none could: a render that executes a config is, to every instrument, a render | **REACHABILITY-ONLY — an Art. 33 ASSESSMENT, not a presumed breach. PROVISIONAL. No evidence of use found.** Follows the 2026-06-29 row's precedent and the 2026-09-23 #8209 row's form; reachability alone does not start the Art. 33 clock. Reachable class: every authenticated account with a ready workspace and a connected repository in sub-window A; after it, only the `role == dev` cohort (`c4-visualizer` ON only for that segment, one Flagsmith version since 2026-06-04T07:42Z, 0 identity overrides; `c4-edit` has no Flagsmith feature and resolves OFF for everyone). L1 and L2 were **run** 2026-09-24, read-only, counts only: 3 installations and 33 repositories scanned by true tree modes at default-branch HEAD, in default-branch history and at every branch tip, and `jikig-ai/soleur` at all refs, found **0** configs, **0** symlinks and **0** gitlinks at every point read (positive controls recorded at the source). The App-attributed writer commits, read on every branch with no path filter, bound the renders of tenant content actually run to **exactly 3** (3 `.c4` save commits and 3 re-render commits, paired in the same request; corrected in-cell 2026-09-24 from "at least 2 and at most 3", which a path-filtered listing that omits no-change commits had produced), in one third-party repository, all in sub-window A, over a committed tree that was clean at every commit; none since the `c4-edit` gate. Remediation is PR #8687 (ADR-050 2026-09-24 amendment). Precautionary secret rotation considered and **not required** on these facts | No — on the facts established to date; re-opens with a FRESH 72h from awareness of any evidence of use, which also makes rotation of every secret the server process held **required** | No — assessed on its own facts; Art. 34 is **re-run, not inherited**, if a limb flips. **Art. 33(2) processor notification to each affected controller applies if the finding flips**, and that duty is not conditioned on the Art. 33(1) risk threshold | **Yes — two limbs not run, five sub-limbs unable to answer.** (L3) untracked content in the worktree at each render: not observable from GitHub, not readable without host access, and not expected to be recoverable; bounded by the 3 renders above. (L4) Sentry `feature: c4-rerender` and `c4_write` log telemetry: not run, retention for sub-window A not established. Sub-limbs: the Flagsmith project audit endpoint answered `count: 0` on a mutated project (cannot answer); edge identity overrides are unversioned; the Doppler `prd` config log starts 2026-06-30 and carries no secret names; `users.role` has no history; and two repositories could not be read (one connected repository no installation can see, whose only workspace is a non-`dev` account created after sub-window A; one listed repository returning 404) | `knowledge-base/legal/audits/2026-09-24-8623-c4-render-exposure-assessment.md` |
| 2026-09-25 | The declared zero-rule deny-all cloud firewall `hcloud_firewall.inngest` (Hetzner firewall 11269127) was attached to no dedicated Inngest host for three intervals (2026-07-09→07-31, 2026-08-12→09-09, 2026-09-09→at least 09-25, the last including live host 167310350). SSH (TCP 22, key-only) was reachable from the internet. `:8288`/`:8289` were filtered by host-local nftables (installed on every host by design; its load measured on the live host only — L2), and Redis was bound to loopback — **Restored 2026-09-27 (#8754):** the third interval closed at about 2026-09-27 14:56 UTC, when `inngest-host-replace` run 36327637204 deleted server 167310350 and created server 167651172 with the firewall applied at creation. Measured through the Hetzner API at about 15:02 UTC: firewall 11269127 is `applied` on server 167651172, and its `applied_to` lists that server | PA-13 and the activities whose events or run state the dedicated Inngest store holds (named: PA-14, PA-16, PA-17, PA-21, PA-22, PA-27, PA-31; not a closed list — a flip re-derives it before any Art. 33(2) notice) | 2026-09-25, Hetzner API measurement. The condition was recorded earlier as an accepted residual (infrastructure comment, 2026-07-08) and during the 2026-07-27/28 incident response (apply run 30623984560), but was not assessed against Art. 4(12) until now | **NO PERSONAL-DATA BREACH ESTABLISHED.** This is an Art. 32 control failure and a record inaccuracy. No data-bearing surface became internet-reachable, and there is no indicator of use: from 2026-08-12 to the 2026-09-25 read, the host's shipped sshd log records no successful login, only rejected attempts. **PROVISIONAL on L3:** the key authorised on the host was treated as exposed from 2026-07-27 until its 2026-07-28 rotation, and whether a root session in that interval could reach personal data (directly or through credentials provisioned to the host) is not yet established; it closes on the July incident's own determination (#8867). Remediation is the #8754 binding at server creation (`hcloud_server.inngest.firewall_ids`), effective for hosts born after its merge; the live host gains it at its next replace — **Restored 2026-09-27 (#8754):** the binding is measured in force on the replacement host (see the Event cell). The determination is unchanged and stays PROVISIONAL on L3 (#8867) | No | No | **Yes.** L1 for interval 1 only: sshd auth history for 2026-07-09 to 2026-07-31 cannot be recovered (not shipped off-host before 2026-07-28; the 2026-07-30 host shipped no rows; the replaced hosts' journals are gone). L1 is RESOLVED for interval 2 and for interval 3 up to the 2026-09-25 read (Better Stack, 2026-09-25: 0 `Accepted publickey`, 0 `session opened` from `soleur-inngest`); the rest of interval 3 is read when the restored marker is appended. L2: nftables load was measured on the live host only — **Restored 2026-09-27 (#8754):** the interval-3 tail was read in Better Stack for 2026-09-25T00:00Z to 2026-09-27T15:10Z. It found 0 sshd `Accepted publickey` and 0 `session opened` from `soleur-inngest`. The 5 phrase matches from that host are Inngest event-log rows (`SYSLOG_IDENTIFIER=doppler`), not sshd rows. L1 is RESOLVED for interval 2 and for the whole of interval 3 | `knowledge-base/legal/audits/2026-09-25-8754-inngest-cloud-firewall-determination.md` |
| 2026-09-30 | The soleur-ai App's **runtime** private key (`GITHUB_APP_PRIVATE_KEY` in Doppler `soleur/prd`, ADR-241 residual R1) was readable by every repository-secret Doppler token that resolves `prd` or a `prd_*` branch config, from a workflow on any ref of the **public** repository `jikig-ai/soleur`, and through the branch-readable deploy channel (#6129). The App holds `administration`, `contents`, `secrets`, `actions` and `pull_requests` write (3 installations at 2026-09-30, 2 outside `jikig-ai`; 4 installations at 2026-12-16, 3 outside `jikig-ai`; counts only, no external identities); `administration:write` reached the deployment-branch policies enforcing ADR-241 Tier B. Distinct from the `prd_terraform` key indexed in the 2026-09-23 #8209 row. **Closed windows (2026-12-17, #8609 PR #14314):** Key A (`key/3392063`, `soleur/prd`) evicted at `2026-12-16T17:11:39Z` (R6) and proven `401` at GitHub at `2026-12-17T09:03:28Z` (R7; window `2026-05-29T15:15:46Z` → `2026-12-17T09:03:28Z`); Key B (`key/4715426`, born `2026-10-03T19:54:00Z` before G1 `#9294`, G1b `#10582`, and G2 `#9295` closed) rotated to post-G1/G1b/G2 Key C (`key/5876068`, born `2026-12-16T17:16:55Z`) + Token 2 (`dcdce505-9a7e-47a8-85bd-dc7e07d8adf5`) on `web-1` and `web-2` and proven `401` at `2026-12-17T09:04:43Z` (R9; window `2026-10-03T19:54:00Z` → `2026-12-17T09:04:43Z`); Token 1 revoked `09:09:05Z`; 1-hour Sentry `dataset=errors` mint-failure watch `0` events (`09:03:28Z`–`10:05:48Z`); R8/G4 passed (`1` App key, `1` read token, `0` attachments) | Repository content of connected users on non-`jikig-ai` installations (toward whose installers Jikigai is processor; 3 non-`jikig-ai` installations present before window close, counts only); PA-12 (the branch-protection state the App's `administration:write` reaches); PA-36 and PA-2 through the Tier-B boundary the key could defeat (the #8209 row's credentials). PA-12 §(g)(3) and Cross-Cutting Secrets management carry dated 2026-12-17 R1 closure markers landing with PR #14314 (conditioned on merge; void if unmerged; non-R1 residuals `#9277` and `#14265` remain open) | 2026-09-22 — the #8209 measurement session recorded in `knowledge-base/project/plans/archive/20261013-051752-2026-09-22-feat-evict-privileged-terraform-credentials-plan.md` (§Measurements, M1–M12), which recorded this key's reachability as residual R1. #8609 was filed from it on 2026-09-23. No monitor surfaced it and none could: every read is a legitimate read by a legitimate holder | **REACHABILITY-ONLY — an Art. 33 ASSESSMENT, not a presumed breach. FINAL (by decision 2026-12-17).** Follows the 2026-06-29 precedent, the 2026-09-23 #8209 row, and the 2026-09-14 #7945 finality-by-decision precedent, and departs from 2026-06-29 on the same point as the #8209 row: there is **no absent exploitation precondition**, because retired Keys A and B were live and nameable throughout their exposure windows. Bounded by the reachable class (**write/maintain/admin collaborators on `jikig-ai/soleur` plus GitHub Apps installed on it holding `contents:write`**; fork pull requests never received secrets). **No notification is made** (controller decision 2026-09-30; DC-1 voluntary courtesy notice explicitly closed by operator decision 2026-12-17 across all 3 non-`jikig-ai` installations present before window close: **no voluntary notice sent**). Remediation closes R1 on the merge of PR #14314 (`ADR-241` D2 and D10 → `accepted`, conditioned on merge; void if unmerged) | No — FINAL by controller decision 2026-12-17 on the facts established across K0–K4; re-opens with a FRESH 72h from awareness of any evidence of unauthorized use of retired Keys A or B | No — assessed on its own facts; Art. 34 is **re-run, not inherited**, if a limb flips. **If evidence of unauthorized use surfaces, Art. 33(2) processor notification (across every affected non-`jikig-ai` installation) and Data Protection Disclosure §7.2 notice both apply**, neither conditioned on the Art. 33(1) risk threshold | **Yes — closed by controller decision 2026-12-17 as `INCONCLUSIVE-BY-DECISION` (never certified `CLEAN`, per `#7945` precedent).** (K0) **CLEAN**: pre-delete inventory showed only expected Keys A & B (`0` unattributed), R0 + closing installation sets recorded, Keys A & B proven `401`, R8/G4 verified `1` App key (`key/5876068`), `1` read token, `0` attachments, 1-hour Sentry watch `0` mint failures; (K1) **K1 CLEAN within [2026-07-14, 2026-12-16T17:12:00Z] (ATTRIBUTION RESULT ONLY: not a finding that no run resolved a prd token, that the App key was unused, or that no breach occurred)** across the 2026-10-12 addendum and the 2026-12-16 closing census (`49,693` non-`main` runs across 54 workflows, `0` fork runs, `0` fork PRs, `0` unresolved SHAs, `0` outside-allowlist actors) — pre-`2026-07-14` outside 90-day retention is `INCONCLUSIVE-BY-DECISION`; (K2) K2(a) Doppler read-access logs `API-UNAVAILABLE — INCONCLUSIVE-BY-DECISION`, K2(b) config logs recorded cleanly (`soleur/prd` 201 retained entries through R6 delete, pre-`2026-09-24` `INCONCLUSIVE-BY-DECISION`; `soleur-github-app/prd` complete 6-entry lifecycle); (K3) K3(a) org audit log HTTP 404 `API-UNAVAILABLE — INCONCLUSIVE-BY-DECISION`, K3(b) all 5 Tier-B environments verified `main`-only post-`401` (current state only; prior rewrite-and-restore `INCONCLUSIVE-BY-DECISION`); (K4) third-party installation-token issuance across all 3 non-`jikig-ai` installations unobservable by Jikigai — closed `INCONCLUSIVE-BY-DECISION` | `knowledge-base/legal/audits/2026-09-30-8609-runtime-app-key-exposure-assessment.md` |
| 2026-10-28 | In the hosted legacy agent runner the SDK `allowedTools` list pre-approved every gated-tier platform tool, so the review gate was not enforced for agent email, push, PR, issue, workflow, share, autonomy, deletion and CRM writes. Exposure runs from each tool's introduction (first pre-approval on `main` 2026-04-06T14:43:48Z) to the fix: PR #11304 entered `main` 2026-10-27T20:17:39Z, and the exposure ends no later than 2026-10-28T17:53Z for the host that answered `/health` at the post-merge check (host unidentified, serving start not dated); `soleur-web-2` is UNOBSERVED and unconfirmed. [**Updated 2026-12-02 (#13173), as to "`soleur-web-2` is UNOBSERVED and unconfirmed":** web-2 had no route to users before 2026-11-01T04:12Z and logged no request-driven row before 2026-11-08T14:38:32Z, so it served none of this window; the determination is unchanged; see the 2026-12 counsel review (`knowledge-base/legal/audits/2026-12-counsel-review-13173.md`). When web-2 began serving on 2026-11-08 it ran the same release image as web-1 (first seen on both hosts at 2026-11-08T05:36Z), built after PR #11304 merged on 2026-10-27.] No gated action is shown to have run against a user's intent | PA-28 and PA-30 (their approval-gate statements did not hold in the window; corrected in-cell 2026-10-28); PA-4 and PA-17 make no approval claim and are unchanged | 2026-10-27T10:14:19Z — issue #11303 filed (anchors the vulnerability, not a breach) | **REACHABILITY-ONLY, no notifiable breach on present evidence — SIGNED-OFF PROVISIONAL, NOT certified clean, and the no-clock position is time-boxed (operator decisions by 2026-11-04, lapse 2026-11-11 forces a re-ruling).** Caveat to the label: unlike the 2026-06-29 row, the exploitation precondition (a model emitting an unintended tool call) is NOT shown absent here. Art. 32 control-effectiveness gap, conceded; no Art. 4(12) event established. Per-limb verdicts (email: no evidence of a send, INCONCLUSIVE for the residual before about 2026-07-30; KB share INCONCLUSIVE; GitHub, deletion, other writes NOT MEASURED; autonomy measured, not discriminating; CRM measured small, not closed) and the evidence for each are in the canonical record | No | No | **Yes** — see the canonical record's §Instruments for owners and dates; the GitHub limb needs an operator decision, and that decision is necessary but not sufficient, before anything touches customer installations | `knowledge-base/legal/audits/2026-10-28-clo-determination-11303-gated-tier-allowedtools-bypass.md` |
| 2026-10-29 | Terraform printed the `id` of twelve `random_id` resources, which is the key material in base64url, into the Actions logs of the **public** repository `jikig-ai/soleur`, and into public issue bodies and bot comments. The twelve are the Inngest signing, event and manual-trigger secrets (prd and dev), the dedicated Inngest host's signing and event keys, `github_webhook_secret`, `egress_audit_ingest_token`, `kb_drift_ingest_signing_key` and `tunnel_secret` (`random_password` ids print `none` and are not exposed). Census 2026-10-29, counts only: 686 of 1,433 enumerated runs carry value-shaped lines (680 production, 6 rehearsal), the earliest at the 90-day retention horizon and the latest 2026-10-29T07:37Z, so printing was still occurring; the same values sit in 732 `github-actions[bot]` comments and 74 issue bodies, including a drift ledger issue commented on at 2026-10-29T06:02Z. Containment executed 2026-10-31/11-01 (686 hit run logs deleted; 498 PR bot comments deleted; 74 issue bodies and 234 issue comments redacted in place; the redacted items' edit history survives). Rotation at the 2026-11-08 re-assessment: 9 of the 12 values rotated complete — `egress_audit_ingest_token` completed 2026-11-08T07:24Z (run `42457579433`; the run's readback raced Doppler propagation and reported a false failure, the previous value verified absent by direct read) and `github_webhook_secret` completed 2026-11-08T07:34Z (run `42458754890`; App webhook secret patched agent-side, 26 gap-window deliveries redelivered), both receipts posted during the assessment window; the prd signing/event pair retired as dead values (state removal #11293); `tunnel_secret` awaiting the owner's roll-forward decision; no printed value remains usable. Rotation recorded complete 2026-11-08 via the owner's roll-forward decision (tunnel replaced, web-2 rebuilt, run `42513176800`); the matter closed by decision the same day | None established. The keys sit in front of the Inngest execution plane, the GitHub webhook receiver, the egress-audit and KB-drift ingests and the deploy tunnel; no PA-level personal-data access through any of them is shown. PA mapping is not re-derived in the record | 2026-10-27T09:31:36Z — issue #11294 filed (conservative; no earlier awareness is established; no monitor surfaced it) | **SECURITY INCIDENT, NOT a presumed notifiable personal-data breach — SIGNED-OFF PROVISIONAL, draft v1 internal CLO attestation, not external counsel advice.** Art. 4(12) first limb (breach of security) satisfied; second limb (unauthorised access to personal data) not established. Reachability alone does not start the Art. 33 clock (7797 standing rule), applied to a **weaker case**: the readers who could see the logs are any GitHub account holder able to view a public repository's Actions logs, and GitHub's log-access rules are unverified. Art. 33(5) internal record only. DPD §7.2 and alpha annex §8.1 not engaged unless a personal-data breach is signed. Order: redaction fix first (logs and the issue and comment filing paths), then census and owner-authorised deletion (containment of the window only), then rotation route and owner-gated rotation, `tunnel_secret` last in its own window (the printed value is probably not the live tunnel secret; a real rotation takes the deploy, CI SSH and registry-push paths offline, end-user traffic is unaffected) | No — on the facts established to date; re-opens with a FRESH 72h from awareness of any evidence that an exposed key was used by a party outside its holders | No — assessed on its own facts; re-run, not inherited, if a limb flips | **Yes — all four closed by decision at the 2026-11-08 closing, none certified clean.** (E1) run to its coverage limits — per-job verdict committed 2026-11-04 (#12105), 686 hit run logs deleted; horizon, NOLOG, artifact and earlier-attempt residuals stand; (E2) partly run for the dedicated pair (the 2026-11-02 A6 record), the remaining signals not run — INCONCLUSIVE, closed by decision (instrumentation continues at #11928); (E3) who viewed the logs, **no instrument, inconclusive by nature** — closed by decision; (E4) contained, not erased — edit history of the redacted items stays public; residual open limb: the tracker rescan found 4 comments on #10835 still carrying raw `random_id` values (tracked at #11711). Rotation recorded complete 2026-11-08: 9 of 12 values rotated, the prd pair retired dead (state removal #11293), `tunnel_secret` rolled forward on the owner's 2026-11-08 decision (tunnel replaced, web-2 rebuilt, run `42513176800`); no usable printed value remains | `knowledge-base/legal/audits/2026-10-29-clo-determination-11294-random-id-log-exposure-art-4-12.md`; 2026-11-08 re-assessment: `knowledge-base/legal/audits/2026-11-08-clo-reassessment-11294-rotation-incomplete.md`; 2026-11-08 closing: `knowledge-base/legal/audits/2026-11-08-clo-closing-11294-owner-decision-executed.md` |
| 2026-10-31 | A test with the real vendored CLI and synthesized tenants (PR #11689, issue #10455) measured that a sibling tenant's sandbox can read, in the shared HOME, the other tenant's session metadata files (the CLI's writer puts its workspace identifier, session identifier and working directory in them; the test reads back only the messaging socket path), a peer-protocol key file, shell snapshot files and the account state file. The other tenant's prompt text and tool output were not readable in that test, and no credential was (a decoy key and an API stub, not real credentials). `history.jsonl`, `debug`, `todos` and `tasks` were not produced by the CLI mode used and are **unmeasured**; the production HOME was **not inspected**, and no purge of already-persisted shared data has been performed or sized | Hosted agent session processing (the per-session isolation entry); PA mapping is not re-derived in the record | 2026-10-31 — the measurement in PR #11689. Antecedent: the 2026-10-09 arm-F ruling, which recorded no row because no Art. 4(12) event occurred (#9871 was a deploy-availability incident touching no personal-data limb). Exposure window start undated | **REACHABILITY-ONLY, PROVISIONAL — draft v1 internal CLO attestation, not external counsel advice.** Art. 4(12) first limb (a confidentiality-measure gap) conceded; second limb (unauthorised access to personal data) not established. Reachability alone does not start the Art. 33 clock (7797 standing rule). The workspace identifier is pseudonymous personal data. A counts-only, metadata-only census of the production HOME needs the operator's authorisation and does not gate the PR | No — on the facts established to date; re-opens with a FRESH 72h from awareness of evidence of an actual sibling read (and Art. 33(2) notice to the controller is owed without the risk threshold where Jikigai is processor) | No — assessed on its own facts | **Yes.** (E1) the production-HOME census, not run; (E2) whether any read occurred, no instrument exists; (E3) the content of the `name` field and of the peer key file, unmeasured | `knowledge-base/legal/audits/2026-10-31-clo-determination-10455-shared-home-sibling-read-art-4-12.md` |
| 2026-11-03 | In the inner `Bash` sandbox of hosted agent sessions, the `/proc` deny declared in the sandbox configuration was not realized in the assembled sandbox command: the vendored command ended by binding the container's procfs back over the deny (ADR-075 addendum 2026-10-08, #9723). The realization was changed afterwards (ADR-075 addenda 2026-10-11 and 2026-10-12; ADR-272 Note 2026-10-08). **Assessed window, not a finding:** the assessed window starts at the first production enablement of the sandbox (PR #1559, merged 2026-04-05T22:01Z; the deny entry itself is declared from 2026-03-29, #1282); the period before it is not assessed here, and whether `Bash` ran unsandboxed earlier is not established. It ends at the first production image carrying the changed handling, about 2026-10-09T04:52Z (approximate; per host not established). The defective command shape is repo-evidenced from the in-image fixture capture merged 2026-07-03 (#5928); earlier presence is not established. The later interval in which every sandboxed spawn was refused at mount setup, before any command ran, is not assessed here; its per-host extent is not established (`knowledge-base/engineering/operations/post-mortems/agent-sandbox-proc-mount-eperm-postmortem.md`). The inferred interval in which hosted `Bash` calls failed for a different cause (2026-10-06 to 2026-10-18; `knowledge-base/engineering/operations/post-mortems/hosted-agent-bash-apply-seccomp-userns-eperm-postmortem.md`) is not relied on to shorten the window. The 2026-10-11 compliance-posture statements on Art. 4(12) and on the preserved posture are not adopted here: for the window assessed here this row's determination governs, and this record makes no determination for the later interval; the premise of the preserved-posture statement is corrected by ADR-075 addendum 2026-10-12. The window is scoped to the inner `Bash` tier: the file-tool tier's reach of the shared `/proc` is continuing and is carried by the Art. 32 entry on shared heap, shared procfs and shared network, not ended by the end date, and no review date is set for it here (its revisit trigger is in that entry). No read of a sibling process environment is observed in the window; none was sought or instrumented | Hosted agent session processing (the per-session isolation entry); PA mapping is not re-derived in the record, and the controller or processor capacity is mixed and not re-derived | 2026-10-07T19:14Z — issue #9723 filed from an audit finding (anchors the vulnerability only; no monitor surfaced it) | **REACHABILITY-ONLY, PROVISIONAL — draft v1 internal CLO attestation, not external counsel advice; no breach is determined and none is excluded.** Art. 4(12) first limb (a confidentiality-measure gap in the inner `Bash` tier) conceded; second limb (unauthorised access to personal data) not established. Reachability alone does not start the Art. 33 clock (7797 standing rule). Recorded measurements of whether a sibling process environment was readable differ: hand-built bubblewrap runs saw host processes and, in one configuration, read the launcher's environment, while the real-SDK run saw three process ids and no environment carrying the key (ADR-272 Measurements and its amendment #10445); no measurement exists in the production image during the window. The reachable class is concurrent same-user processes in the container, including a prompt-injected agent session; the class of processes is not enumerated here and is not asserted to be limited to session processes. What a process environment can hold, at a generic level, is credentials and session identifiers of the session's user, as the ADRs already say. This record does not assert that no arms-length user existed in the window. No rotation is performed by this record. Whether to rotate secrets as a precaution, independently of any breach determination, is a separate engineering and operator decision that this record neither makes nor excludes. **Flip conditions (each starts a FRESH 72h from awareness of that evidence):** evidence of an actual read of a sibling process environment; use of a held credential by a party that does not hold it. On a flip: rotation of every secret the server process held (2026-09-24 row precedent), Art. 33(2) processor notice without the risk threshold where Jikigai is processor, and external counsel. **Re-open conditions (this assessment is re-run, and no clock starts on these alone, because reachability alone does not start the Art. 33 clock):** a measurement of a readable environment in the production image during the window; limb E1 finding commands that name another process's `/proc` path (re-assessed for an actual read, which if established moves to the flip conditions); an arms-length user found in the window (the external-counsel trigger is met). The production-image re-open condition would need a rebuilt historical image and may never be obtainable. Owner: CLO; re-review when the account classification (E4) is decided (operator decisions due 2026-11-04) and at the next quarterly register review. Data subjects and records are not quantified (no instrument). The determination is recorded in this row; the canonical source carries the facts and the remedy only. The CLO review of this record is the CLO Review Record section of the decision-challenges file of the plan for issue #9851. The assessment post-dates the anchor because it is owed under the epic's Stage 0 legal record (#9842), and the 2026-10-09 ruling named it as owed | No — for the inner `Bash` tier window (2026-04-05 to about 2026-10-09), on the facts established to date; the file-tool tier has no Art. 33(5) assessment in this record; re-opens with a FRESH 72h from awareness of evidence of an actual read of a sibling process environment or of a held credential used by a party that does not hold it (the flip conditions of the determination cell); its re-open conditions re-run this assessment and start no clock by themselves | No — for the inner `Bash` tier window (2026-04-05 to about 2026-10-09); not run, as no personal-data breach is established; run fresh, not inherited, if a limb flips | **Yes.** (E1) an indirect instrument over retained session records for procfs paths, not run: it processes conversation content, needs the controller's authorisation and a basis ruling, and a zero from it would read *not found in retained records*, never *none*; (E2) whether any read occurred in the assessed window, where no instrument exists for a read of a sibling environment; (E3) no production-image measurement during the window; (E4) the classification of accounts as Jikigai-controlled or arms-length is unverified (instrument U-1 of the 2026-10-28 determination, whose dated decisions are due 2026-11-04; U-1 is defined for that determination's population and window, and its extension to this window is not assumed) | `knowledge-base/engineering/architecture/decisions/ADR-075-agent-sandbox-tenant-read-isolation.md` |
| 2026-11-17 | 12 TCP packets (any flags; payload not measured) reached the dedicated Inngest host's plaintext legacy :8288 listener from the web hosts' private IPs between the tls-health readings at 2026-11-16T12:04:32Z and 12:09:34Z (`legacy_8288` 0 -> 12, flat since; leg 1, ledger row 5, whose `does_not_defend` discloses the new-host residual and that the legacy listener stays open and counted). Cause not verified: it coincides with the web-2 host replace (run 43862798565). Packet contents not measured. Issue #12887. | None established. The packets reached the Inngest execution plane from the controller's own web hosts; no PA-level personal-data access by anyone outside the controller is shown. | 2026-11-17T17:07Z — CTO agent read-only measurement of the tls-health rows (not a monitor) | **NOT a personal data breach on the measured facts** (CLO agent determination 2026-11-17, not external counsel advice; posted on #12887 comment 6955805845). The only members of the private network 10.0.1.0/24 are the controller's own five servers (Hetzner read-only enumeration 2026-11-17T17:04Z; membership during the event window not measured, the reopen trigger applies); nothing shows unauthorised access or disclosure; Hetzner runs the network as processor. Key rotation is not legally required on these facts and is the CTO's call (#10540). Reopens on any later evidence of a foreign peer, or exposure of the network, during 2026-11-16T12:04-12:10Z. | No — on the measured facts | No — on the measured facts | **Yes** — what the packets contained (by code read they may carry `INNGEST_EVENT_KEY` and event payloads, which can include personal data) and the cause were not measured | `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md` |
| 2026-12-02 | Re-evaluation, filed late, of the 2026-07 counsel-review triggers for web-2's November 2026 serving (weight 1 from 2026-11-08T14:38:32Z to 2026-11-16T11:58:21Z and from 2026-11-18T12:44:04Z to 14:08:06Z) and the git-data store live since 2026-11-05. Five events assessed: (1) a fail-closed git-data write-deny on web-2, 2026-11-18T12:59:18Z; (2) an inbound-email metadata delivery outage, about 20 Resend deliveries failing `inngest.send` on both hosts on 2026-11-11 and 2026-11-12, all processed later; (3) stale store copies after a failed web-1 push (2026-11-17) and a failed remote configuration (2026-11-16), web-1 keeping the data; (4) a host-local agent resume file for one owner conversation, written on web-2 and lost to web-1 after Serve 1; (5) the 2026-11-16 destruction of web-2's root disk in the server replace, which held the working copies of the workspaces it had served (not LUKS-encrypted; contents never measured) | PA-1, PA-2, PA-36, PA-27 (inbound email) | 2026-12-02 — late re-evaluation by the CLO agent (the trigger fired 2026-11-05 and 2026-11-08 with no re-evaluation; process gap #13352) | **NO PERSONAL-DATA BREACH; Art. 32 disclosure-accuracy gap (ruling D27: the working copy on the unencrypted root disk, public text qualified 2026-12-02) and Art. 30 record inaccuracy (corrected in-cell 2026-12-02).** The write-deny was the access control working; the email events were processed later; web-1 kept the data behind the stale copies; the resume file is not the user's message history; the root-disk destruction was the controller's decision executed by Hetzner under the AVV. CLO agent determination, not external counsel advice | No | No | **Yes** — the contents of web-2's root disk before its destruction and whether the redeploy checkpoint pushed every change first (the 2026-11-16 delta), attachments, and request metadata (inferred only; no access log) | `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` |
| 2026-12-24 | Browser content-security-policy violation reports from app.soleur.ai were addressed to the older Jikigai Sentry org `4511123328466944`, which PA-8 (d) records as cancelled on 2026-05-21. Reports are posted by the browser, were not filtered by us, and can contain the full page address. Possible window: 2026-03-28 (commit `90b5b7fd54`; the date the setting was populated was not checked) until the release of the #14616 PR. Tail of the 2026-05-16 row | PA-8 | 2026-12-24, live response header read during plan review of #14616 | Not a personal data breach on the facts known: the destination was the controller's own account at its existing processor, DE region, and no other reader is known. Recorded as a gap in minimisation, notice and record accuracy | No | No | Yes: whether Sentry accepted or kept reports after 2026-05-21 was not established | `knowledge-base/legal/audits/2026-12-24-csp-report-destination-determination-14616.md` |
| 2026-12-29 | Setup copy of a disconnected repository kept without a time limit: repository setup clones the repository into `/workspaces/<workspaceId>` on the web host that handles it, and a disconnect handled by the other web host leaves that clone in place, although the disconnect dialog says that the workspace files will be removed. A redeploy does not remove it, and the published text did not mention it. Possible since 2026-11-08, when web-2 first served user traffic (serving windows in the 2026-12-02 row); both web hosts have served since 2026-12-09 (`cf-lb-overlay.yml` run 48387775795). Whether any such copy exists is not measured. Issues #14806 and #14949 | PA-2, PA-17 | 2026-12-29, CLO agent reading of the code and the live logs for the ruling. The source states no separate awareness moment | Not a personal data breach: nothing was disclosed, lost or altered without authority; it is excess retention on the same encrypted volume. Retention without a limit after a disconnect does not meet Art. 5(1)(e): an open defect, to be closed by 2027-01-12, or earlier on a trigger the source names. The determination covers the setup copy only. CLO agent ruling (Addendum 3), internal v1, not external counsel | No | **Not stated in source**: the source makes no Art. 34 finding, and its Art. 33 finding is not read as covering one | **Yes**: whether any leftover setup copy exists; a count per host is due by 2027-01-12 | `knowledge-base/legal/audits/2026-12-29-clo-ruling-14806-unsaved-copies-across-deploy.md` |

**Two cells are load-bearing and must not be "tidied" by a later editor.** The Art. 34 cell on
the 2026-08-17 row reads *Not stated in source* because no Art. 34 text exists there; writing
"No" would mint a finding nobody made. And the 2026-08-06 row's Art. 33 / Art. 34 cells carry
the contest, because the register's evidentiary value depends on showing an authority the
argument that was preserved *against* the holding, not only the holding.

## Excluded records (`NOT_TRANSCRIBED`)

These files match the CI guard's determination-shaped pattern under
`knowledge-base/legal/audits/` and are **not indexed**. Each carries a committed reason, so
nothing is silently dropped.

**Two dispositions, and they are not the same claim — and as of 2026-09-04 only one of them is
live.** All **thirty-eight** rows below are *assessed and outside* the inclusion predicate; for the 12668 row that is said of the file, on limb 2 only, while the event it mentions is undecided (#15004) (the count was last restated 2026-12-30, #12668 (thirty-seven plus the 12668 counsel review), and before that 2026-12-29, #13779 (thirty-six plus the 13779 Wave 4 PQC counsel review), and before that 2026-12-25, #14491 (thirty-five plus the 14491 counsel review), and before that 2026-12-24, #14404 (thirty-four plus the 14404 Stage-2.5b counsel review), and before that 2026-12-22, #14388 (thirty-three plus the 14388 counsel review), and before that 2026-12-20, #13199 (thirty-two plus the 13199 P6 counsel review), and before that 2026-12-18, #13634 (thirty-one plus the 13634 counsel review), and before that 2026-12-06, #13559 (thirty plus the 13559 counsel review), and before that 2026-10-13, #8209 (twenty-nine plus the K1 census addendum), and before that 2026-10-09, #9873 (twenty-eight plus the arm-F elevation CLO ruling), and before that 2026-10-06, #9601 (twenty-seven plus the 9601 counsel review), and before that 2026-09-29, #8634, against a table then at twenty-six rows plus this entry (the prior "nineteen" itself stood against twenty-six); earlier revisions read "sixteen" against a table that already held seventeen, and "thirteen" against a table that already held fifteen). An earlier
revision of this paragraph carried a second disposition, **undetermined**, for two Sentry audits
surfaced when the producer pattern was widened on 2026-09-03. Both were ruled on 2026-09-03 in
§Rulings on the two waivers recorded as pending, and attested 2026-09-04 at
`knowledge-base/legal/audits/2026-09-03-clo-attestation-7717-art-33-5-register.md`:
`audits/sentry-migration-audit-2026-05-15.md` was ruled **into** the index and is the 2026-05-15
row above, and `audits/2026-05-17-sentry-ingest-window-auth-users-audit.md` stays waived on a held
ground. The principle the earlier paragraph stated — that a register must not assert a disposition
it has not reached — is why the pendency was recorded rather than guessed, and it is retained here
as the standing rule for the next row. The machine-readable waiver list lives in
`scripts/lint-legal-registers.sh`; this section is its human-readable mirror.

| File | Reason for exclusion |
|---|---|
| `knowledge-base/legal/audits/2026-05-12-gdpr-gate-plan-phase-2-7-outcome.md` | No Art. 4(12) assessment: the file never cites Art. 4(12), matched the pattern solely on one `Art. 33` occurrence, and its non-notifiable statement is expressly attributed to *the operator's framing* rather than recorded as a controller determination. Indexing it would launder a framing into a determination. The underlying matter is a disclosure-timing lag, not a security event (#7717) |
| `knowledge-base/legal/audits/2026-06-counsel-review-5103.md` | No event and no determination: the sole `Art. 33` occurrence verifies the accuracy of a statutory-deadline catalog entry, not a fact pattern. A regex false positive (#7717) |
| `knowledge-base/legal/audits/2026-08-counsel-review-7440.md` | Express Art. 4(12) assessment, but of a **prospective** PA-8 amendment with no fact pattern — nothing was destroyed, lost, altered or disclosed. There is no breach documentation to index, and a row would dilute the register with routine change approvals (#7717) |
| `knowledge-base/legal/audits/2026-05-17-sentry-ingest-window-auth-users-audit.md` | Not a determination of its own, and the ground is **held, not pending**: this file is evidence *inside* an already-indexed determination. Its frontmatter classifies it `art-30-5-accountability-evidence` and its `incident_pir` names the very post-mortem the 2026-05-16 row indexes; what it records is a population count. Indexing it would enter one incident twice. Its match on the producer is a filing-posture reference ("CNIL Art 33 filing posture per brainstorm Decision #10"), not a fact pattern assessed against Art. 4(12) — true, but the thinner of the two grounds. Ruled 2026-09-03 (#7717, §B1/§A9), attested 2026-09-04 (#7791) |
| `knowledge-base/legal/audits/2026-09-07-clo-attestation-7786-off-host-log-claims.md` | Not a determination: the **CLO attestation of PR #7881** (#7786 / #6474), produced under the ship Phase 5.5 Counsel-Review CLO-Attestation Gate. It quotes Art. 4(12) and Art. 33 only to record that the Better Stack log-aggregation role addition was NOT an Art. 4(12) personal-data breach and therefore triggered no Art. 33/34 notification -- a determination that NO event occurred, about a disclosed processing change rather than about a fact pattern. Indexing it would put a non-event in a breach register. Cited #7786 |
| `knowledge-base/legal/audits/2026-09-03-clo-attestation-7717-art-33-5-register.md` | Not a determination: the **CLO attestation of this register** (#7791), attested 2026-09-04 under the ship Phase 5.5 Counsel-Review CLO-Attestation Gate. It quotes Art. 4(12) and Art. 33(5) in order to rule on the register's representation of each indexed determination, and so matches the producer pattern, but it assesses no fact pattern and records no controller determination of its own. Same disposition as `audits/2026-09-counsel-review-7717.md`; every future attestation of this register needs the same waiver — a known cost of scoping the producer to `audits/**`, not a defect (#7791, #7717) |
| `knowledge-base/legal/audits/2026-09-counsel-review-7717.md` | Not a determination: the **counsel review of this register**, added 2026-09-03 under the ship Phase 5.5 gate. It quotes Art. 4(12) and Art. 33(5) throughout in order to rule on the predicate, and so matches the producer pattern, but it assesses no fact pattern and records no controller determination. Every future counsel review of this register will need the same waiver — that is a known cost of scoping the producer to `audits/**`, not a defect (#7717) |
| `knowledge-base/legal/audits/2026-09-counsel-review-7625.md` | Not a determination: the **counsel review for the Art. 30 PA-7 amendment** (#7625), added 2026-09-04 under the ship Phase 5.5 gate. It cites Art. 4(12) only to record the *negative* — that an Art. 30(1) record-keeping incompleteness is not a personal-data breach and triggers no Art. 33/34 duty — and assesses no fact pattern: nothing was destroyed, lost, altered or disclosed. Same disposition as the #7440 row above: assessed and outside the inclusion predicate (#7717) |
| `knowledge-base/legal/audits/2026-09-counsel-review-8043.md` | Not a determination: the **counsel review of the Art. 30 PA-36 entry** (#8043 / PR #8052), added 2026-09-12 under the ship Phase 5.5 gate. Its Art. 33/34 mention is the audit frontmatter recording that **no** trigger exists — the git-data host is unborn and holds no data — so there is no event, no fact pattern and no controller determination to transcribe. Same disposition as the #7717 and #7625 rows above: assessed and outside the inclusion predicate (#8043) [**Updated 2026-12-02 (#13173), as to "the git-data host is unborn and holds no data":** the host was born 2026-09-14 and the store has held repositories since 2026-11-05T14:28:35Z (`article-30-register.md`, PA-36 Status marker of 2026-12-02 (#13173)); this row's disposition is unchanged, because it records the determination at its date.] |
| `knowledge-base/legal/audits/2026-09-13-clo-attestation-8119-harness-neutral.md` | Not a determination: the **CLO attestation of PR #8119** (harness-neutral plugin copy, `TC_VERSION` 2.5.1), produced under the ship Phase 5.5 Counsel-Review CLO-Attestation Gate. It quotes Art. 33/34 only to record the NEGATIVE — that a description change of the Plugin introduces no new processing purpose and no new sub-processor, so no Art. 4(12) event and no notification duty. Indexing it would put a non-event in a breach register. Same disposition as the `2026-09-07-clo-attestation-7786-off-host-log-claims.md` and `2026-09-counsel-review-7947.md` rows. Citing #8119. |
| `knowledge-base/legal/audits/2026-09-03-clo-review-7622-pa7-r2-evidence-layer.md` | Not a determination: a **retrospective record**, written 2026-09-03, of the 2026-08-20 CLO review of PR #7622. It matches the producer because it transcribes that review's §(d) finding, which cites Art. 4(12) in order to conclude the omission was **not** a breach — Cloudflare was contractually covered throughout the omission window, so what was incomplete was the Art. 30 record of a lawfully-safeguarded transfer, not the safeguard. The citation is quoted history, not a determination made here (#7717) |
| `knowledge-base/legal/audits/2026-09-counsel-review-7791.md` | Not a determination: the **counsel review of the CLO attestation of this register** (#7791 / PR #7838), signed 2026-09-06 under the ship Phase 5.5 gate. It quotes Art. 4(12) and Art. 33(5) in order to rule on the attestation, on the re-issued 2026-09-03 review and on the deletion of the superseded implementation record, and so matches the producer pattern, but it assesses no fact pattern and records no controller determination of its own. Same disposition as the `audits/2026-09-counsel-review-7717.md` and `audits/2026-09-03-clo-attestation-7717-art-33-5-register.md` rows above; every future review or attestation of this register needs the same waiver — a known cost of scoping the producer to `audits/**`, not a defect (#7791, #7717) |
| `knowledge-base/legal/audits/2026-09-04-betterstack-source-split-7772.md` | Not a determination, and it matches the producer pattern only by **ruling one out**: the CLO ruling on the #7772 Better Stack Logs source split states in terms that no Art. 33/34 assessment arises. The split is a re-partitioning of one processor's storage — same recipient (Better Stack s.r.o.), same team `520508`, same cluster — and **no data has flowed to the new source**, because the `soleur-git-data` server has never been provisioned. A prospective PA-8 amendment with no fact pattern and no event: nothing was destroyed, lost, altered, disclosed or accessed. Same disposition and same reasoning as the `2026-08-counsel-review-7440.md` row above. Assessed and outside the inclusion predicate — not undetermined. Citing #7772. |
| `knowledge-base/legal/audits/2026-09-08-clo-attestation-7500-zot-last-err-redaction.md` | Not a determination, and it matches the producer pattern by **ruling one out**: the **CLO attestation of the #7500 / ADR-211 `zot_last_err` redaction change**, produced 2026-09-08 under the ship Phase 5.5 Counsel-Review CLO-Attestation Gate. It cites Art. 4(12), Art. 33 and Art. 34 in order to record the NEGATIVE — the public GitHub-issue egress of PA-8 telemetry was read in full (100 of 100 comments, the entire corpus that egress has ever produced) and carried no Art. 4(1) personal data and no credential value, so limb 1 of this register's inclusion predicate is not satisfied and no Art. 4(12) event occurred. The second half of the file closes an Art. 30(1)(d) **recipients-limb omission** — the public egress was recorded nowhere in the Art. 30 register — which is a record-keeping incompleteness of the same class as the `2026-09-03-clo-review-7622-pa7-r2-evidence-layer.md` row above, not a breach. Indexing it would put a non-event in a breach register. Same disposition as the `2026-09-07-clo-attestation-7786-off-host-log-claims.md` row. Citing #7500. |
| `knowledge-base/legal/audits/2026-09-counsel-review-7947.md` | Not a determination: the **counsel review of the PA-8 §(g) / PA-31 §(g) browser-snapshot-credential-guard amendment** (#7947 / PR #7975), signed 2026-09-09 under the ship Phase 5.5 Counsel-Review CLO-Attestation Gate. It quotes Art. 4(12) and Art. 33 only to record the NEGATIVE — that preventive hardening of an Art. 32(1)(b) control introduces no processing, produces no fact pattern, and so engages neither Art. 33 nor Art. 34. The one historical event it cites (the 2026-05-19 Sentry token-scope probe) is corroboration that the mechanism is a realized class and was adjudicated on its own already-filed record; this review does not reopen it. Same shape and same disposition as the `2026-08-counsel-review-7440.md`, `2026-09-counsel-review-7625.md` and `2026-09-07-clo-attestation-7786-off-host-log-claims.md` rows above (#7947) |
| `knowledge-base/legal/audits/2026-09-14-clo-attestation-7980-playwright-mcp-redact-proxy.md` | Not a determination: the **CLO attestation of the #7980 Playwright-MCP snapshot redaction proxy** (the PA-8 §(g) / PA-31 §(g) amendments), produced 2026-09-14 under the ship Phase 5.5 Counsel-Review CLO-Attestation Gate. It quotes Art. 4(12), Art. 33 and Art. 34 only to record the NEGATIVE — a control landing (Art. 32(1)(b) confidentiality, Art. 32(1)(d) effectiveness) introduces no processing, and the PA-31 narrowing it records (a raw accessibility tree the fleet's `browser_navigate` wrote under cwd, one `Read` away from Anthropic-bound content, before `--snapshot-mode none` landed on the overlay) is exposure-shaped topology over a seeded fixture account whose only egress ceiling is a registered processor, so limb 1 of this register's inclusion predicate is not satisfied and no Art. 4(12) event occurred. The one evidentiary limb it leaves open (historical fire transcripts not read) does not bear on that conclusion and is recorded in the attestation. Indexing it would put a non-event in a breach register. Same disposition as the `2026-09-counsel-review-7947.md` row above, whose `#7980 lands` trigger it discharges. Citing #7980. |
| `knowledge-base/legal/audits/2026-09-counsel-review-8189.md` | Not a determination: the **counsel review of the Art. 30 PA-36 §(g)(13) root-key TOM** (#8189 / PR #8206), added 2026-09-15 under the ship Phase 5.5 gate. Its Art. 33/34 mention is the audit frontmatter recording that **no** trigger exists — the git-data store holds no repository — so there is no event, no fact pattern and no controller determination to transcribe. Same disposition as the #8043 row above: assessed and outside the inclusion predicate (#8189) [**Updated 2026-12-02 (#13173), as to "the git-data store holds no repository":** the store has held repositories since 2026-11-05T14:28:35Z (see the PA-36 Status marker of 2026-12-02 (#13173) in `article-30-register.md`); this row's disposition is unchanged, because it records the 8189 audit's determination at its date.] |
| `knowledge-base/legal/audits/2026-09-counsel-review-8159.md` | Not a determination: the **counsel review of the provider-operated-session disclosure floor** (#8159 / PR #8155), added 2026-09-16 under the ship Phase 5.5 gate — three-doc scope paragraphs, the Art. 30 scope-test bracket and the compliance-posture row for the Devin Cloud parity change. Its Art. 33/34 mention is the audit frontmatter recording that **no** trigger exists — a documentation-scoping change destroys, loses, alters and discloses nothing — so there is no event, no fact pattern and no controller determination to transcribe. Same disposition as the #8043 and #8189 rows above: assessed and outside the inclusion predicate (#8159) |
| `knowledge-base/legal/audits/2026-09-15-clo-ruling-dpa-schedule-4-tom-4-rls-posture.md` | Not a determination: the **CLO ruling on DPA template Schedule 4 TOM category 4** (PR #8197). It quotes Art. 4(12), Art. 33 and Art. 34 only to record the NEGATIVE — that a TOM description naming an RLS predicate the schema does not carry is an Art. 28(3)(c) NOTICE defect and not a personal-data breach, because the deployed control (RLS enabled, zero policies, service-role-only) is MORE restrictive than the text described, so no confidentiality, integrity or availability limb is engaged. It assesses no fact pattern and the instrument was unexecuted at correction, so nobody relied on the defective text. Indexing it would enter a non-event in a breach register. Same disposition as the 2026-09-07-clo-attestation-7786 and 2026-09-08-clo-attestation-7500 rows. Cited PR #8197 |
| `knowledge-base/legal/audits/2026-09-counsel-review-8205.md` | Not a determination: the **counsel review of the #8205 Devin hook-matcher audit** (PA-8/PA-31 §(g) dated clarifications and the compliance-posture IN-PROGRESS row, PR #8214), produced under the ship Phase 5.5 Counsel-Review CLO-Attestation Gate. Its Art. 33/34 mention is the audit frontmatter recording that **no** trigger exists — an absent preventive control on one harness destroys, loses, alters and discloses nothing — so there is no event, no fact pattern and no controller determination to transcribe. Same disposition as the #8043, #8189 and #8159 rows above: assessed and outside the inclusion predicate (#8205) |
| `knowledge-base/legal/audits/2026-09-counsel-review-8248.md` | Not a determination: the **counsel review of the ADR-142 additive LUKS cutover apparatus** for the Inngest Redis AOF store (Art. 30 PA-13/PA-21/PA-22 brackets and the encryption-posture ledger rows, #6894 / PR #8248), produced under the ship Phase 5.5 Counsel-Review CLO-Attestation Gate. Its Art. 33/34 mention is the audit frontmatter recording that **no** trigger exists — the merge creates an empty raw volume and copies nothing, and the later cutover is a controller-internal security-measure transition, not an Art. 4(12) event — so there is no event, no fact pattern and no controller determination to transcribe. Same disposition as the #8043, #8189, #8159 and #8205 rows above: assessed and outside the inclusion predicate (#6894) |
| `knowledge-base/legal/audits/2026-09-counsel-review-7226.md` | Not a determination: the **counsel review (CLO-agent attestation) of the #7226 / PR #8511 SSH host-key pinning amendments** (PA-36 (g)(14), the (g)(11) and PA-1/PA-2 markers, the #6588 addendum). Its one Art. 33 mention is a **prospective** re-evaluation trigger — a future web-1 host-key mismatch that neither a wrong capture nor a legitimate re-key explains is routed to breach-notice triage — so it assesses no fact pattern, records no event and makes no controller determination. Same class as the `audits/2026-09-counsel-review-8043.md` and `audits/2026-08-counsel-review-7440.md` waivers. Citing #7226 |
| `knowledge-base/legal/audits/2026-09-counsel-review-5274.md` | Not a determination: the **counsel review (CLO-agent attestation) of the PA-36 (g) 2026-09-24 MECHANISM-ONLY markers and `plaintext_journal` addendum** (#5274 / PR #8711: the git-data plaintext count reads the retained volume through a non-persistent dm snapshot), produced under the ship Phase 5.5 Counsel-Review CLO-Attestation Gate. Its Art. 33/34 mention records that **no** trigger exists — the motivating step-3 FATAL was a fail-closed refusal that wrote nothing to the volume and sent nothing off the host — so there is no event, no fact pattern and no controller determination to transcribe. Same disposition as the #8043, #8189 and #7226 rows above: assessed and outside the inclusion predicate (#5274) |
| `knowledge-base/legal/audits/2026-09-counsel-review-8754.md` | Not a determination: the **ship Phase 5.5 counsel review (CLO-agent attestation) of the #8754 inngest cloud-firewall records** (PR #8831). The determination it attests is indexed separately as this register's 2026-09-25 row (`knowledge-base/legal/audits/2026-09-25-8754-inngest-cloud-firewall-determination.md`). |
| `knowledge-base/legal/audits/2026-09-counsel-review-8918.md` | Not a determination: the **counsel review (CLO-agent attestation) of the #8918 `pending_checkout_sessions` legal lockstep** (migration 144 + the four legal docs, DSAR exclusion, PA-3 markers, PR #9115). Its Art. 33/34 mentions record that **no** trigger exists — a transient operational claim-table introduction destroys, loses, alters and discloses nothing — so there is no event, no fact pattern and no controller determination to transcribe. Same disposition as the #8043, #8189 and #5274 rows above: assessed and outside the inclusion predicate (#8918). |
| `knowledge-base/legal/audits/2026-09-counsel-review-9034.md` | Not a determination: the **ship Phase 5.5 counsel review (CLO-agent attestation) of the #8978 / PR #9034 legal-doc lockstep amendments** (the bounded DSAR re-authentication technical-behavior note across the three published docs, their mirrors and `compliance-posture.md`). Its Art. 33/34 mentions are the frontmatter recording that **no** trigger exists — a documentation-and-timeout change destroys, loses, alters and discloses nothing — so there is no event, no fact pattern and no controller determination to transcribe. Same class as the `2026-09-counsel-review-8043`, `-8189`, `-8159`, `-8205`, `-8248`, `-7226` and `-5274` rows above; citing #8978. |
| `knowledge-base/legal/audits/2026-09-counsel-reattestation-8634.md` | Not a determination: the CLO re-attestation discharging #8634 — it records that row D5 of `2026-09-counsel-review-8189.md`'s forward claim was superseded by ADR-239. Its Art. 33/34 mentions are the frontmatter fields recording that NO trigger exists — recording a supersession of a dated attestation assesses no fact pattern and makes no Art. 4(12) determination (#8634) |
| `knowledge-base/legal/audits/2026-10-counsel-review-9601.md` | Not a determination: the **counsel review** (CLO attestation under the ship Phase 5.5 gate, 2026-10-06) of an Art. 32 technical-measure entry in the Art. 30 register (the Anthropic API key withheld from sandboxed Bash). It assesses no fact pattern and makes no Art. 4(12) determination; its Art. 33 mention states that a readable-token residual is not a breach and starts no clock, which is a scoping statement, not an event. Same class as the 8043 and 8189 counsel-review rows; citing #9601 |
| `knowledge-base/legal/audits/2026-10-09-clo-ruling-arm-f-elevation-disposition.md` | Not a determination: the **CLO ruling on the arm-F elevation-arm disposition** (#9873 / PR #9896). Its Art. 4(12) and Art. 33(5) mentions record that **no** event occurred — a mechanism-choice decision (drop the setuid arm, keep the wrap flag-off) assesses no fact pattern, and #9871 is named in the ruling itself as a deploy-availability incident touching no personal-data limb. Indexing it would enter a non-event in a breach register. Same class as the `2026-10-counsel-review-9601.md` row; citing #9873 |
| `knowledge-base/legal/audits/2026-10-12-8209-k1-nonmain-run-census-addendum.md` | Not a determination: the **CLO addendum** recording a read-only attribution census of non-main GitHub runs, evidence *inside* the already-indexed 2026-09-23 #8209 and 2026-09-30 #8609 rows. Its Art. 33/34 mentions state that this census starts no clock; it closes no limb and records no controller decision. Revisit at the 2026-10-24 re-ruling (#9066), where any closure or flip is indexed on the existing rows. Citing #8209 |
| `knowledge-base/legal/audits/2026-12-counsel-review-13559.md` | Not a determination: the **counsel review (CLO-agent attestation) of PR #13561** (the Sentry paging rule `dsar-workspace-source-unavailable`, which Sentry refused at create; the compliance-posture `#13366` note; the DSAR failed-job runbook step), produced 2026-12-06 under the ship Phase 5.5 Counsel-Review CLO-Attestation Gate. It cites Art. 4(12) and Art. 33/34 only to record the **negative** as to the event it assesses: a missing alert rule is a loss of the operator's detection signal, not a security event touching personal data, and nothing was destroyed, lost, altered, disclosed or accessed because of it, so limb 1 of the inclusion predicate is not met. It makes **no** determination on any store-unavailability event behind an affected export: that is counted on #13601, and a host-key or interception signal found there goes to breach-notice triage and, if assessed, is indexed as its own row (the audit's re-evaluation trigger 3). Same class as the `2026-09-counsel-review-7625.md` and `2026-10-counsel-review-9601.md` rows; citing #13559 |
| `knowledge-base/legal/audits/2026-12-counsel-review-13634.md` | Not a determination: the **counsel review (CLO-agent attestation) of PR #14358's one legal-record change**, the 2026-12-18 Superseded marker on the (g) TOMs (Art. 32) row of Processing Activity 36 in `article-30-register.md`, with its sibling `encryption-posture-ledger.json` rows and the ADR-198 addendum, checked against the `--no-fallback` flag on the two git-data first-boot `doppler run` calls in `cloud-init-git-data.yml`; produced 2026-12-18 under the ship Phase 5.5 Counsel-Review CLO-Attestation Gate. The PR's inngest-host Doppler calls change no legal record and were not assessed. It cites Art. 4(12) and Art. 33/34 only to record the **negative**: the Doppler fallback file that may sit on a git-data system disk beside the baked token is an unmeasured TOM gap inside the residual recorded and owner-accepted on 2026-12-06 (#8620). The PA-36 volume holds personal data; what is absent is any known event against it. No access to `GIT_DATA_LUKS_KEY` or the volume is known or suspected; that rests on there being no record or signal of one, not on a log review, so limb 1 of the inclusion predicate (actual or suspected) is not met. No on-host result for the file is recorded; the probe is open on #14371. Any actual or suspected access to the key or the volume, any compromise of a git-data host, or a git-data system-disk copy outside the controller's control goes to breach-notice triage and, if assessed, is written in a new `audits/` file and indexed as its own row, never as an addendum to this file and never by reopening this waiver, which is keyed on this path. Same class as the `2026-12-counsel-review-13559.md`, `2026-10-counsel-review-9601.md` and `2026-09-counsel-review-8189.md` rows; citing #13634 and #14371 |
| `knowledge-base/legal/audits/2026-12-counsel-review-13199-p6.md` | Not a determination: the **counsel review (CLO-agent attestation) of PR #14284** (`#13199` P6 `soleur-cla-evidence` R2 cross-account move under Model B and `Closes #14141` dead `iam.tf` token retirement), produced 2026-12-17 under the ship Phase 5.5 Counsel-Review CLO-Attestation Gate. It cites Art. 4(12) and Art. 33/34 only to record the **negative** — a planned, controller-directed account migration within the same authorized processor (`Cloudflare, Inc.`) followed by a documented T+30 duplicate-copy decommission under an equivalent verified 10-year R2 Lock Rule destroys, loses, alters, and discloses nothing, so limb 1 of the inclusion predicate is not met and no personal-data breach occurred. Its one prospective Art. 33 mention is a re-evaluation trigger (an `L6b` public-access finding or unauthorized access during live cutover routes immediately to 72-hour breach-notice triage as its own record). Same class as the `2026-09-counsel-review-8248.md`, `2026-09-counsel-review-7226.md`, and `2026-12-counsel-review-13559.md` rows; citing #13199 |
| `knowledge-base/legal/audits/2026-12-counsel-review-14388.md` | Not a determination: the **pre-merge counsel review (CLO-agent attestation) of PR #14560, which records the Inngest host's unencrypted system disk in Processing Activity 13 (g)(13) and Processing Activity 14 (f) of the Art. 30 register and in two encryption-posture ledger rows**, produced 2026-12-22. It cites Art. 4(12) and Art. 33/34 only to record the **negative**: the Inngest host's system disk is not encrypted and holds the passphrase of the encrypted Redis volume beside it, which is a gap in a technical measure recorded as open and not accepted. The volume holds personal data; what is absent is any known event against it. No access to `INNGEST_REDIS_LUKS_KEY`, the disk or the volume is known or suspected; that rests on there being no record or signal of one, not on a log review, so limb 1 of the inclusion predicate (actual or suspected) is not met. No on-host result for the Doppler fallback file is recorded; it is open on #14370. Any actual or suspected access to the key or the volume, any compromise of the Inngest host, or a copy of its system disk outside the controller's control goes to breach-notice triage and, if assessed, is written in a new `audits/` file and indexed as its own row, never as an addendum here: this waiver is keyed on the path. Same class as the `2026-12-counsel-review-13634.md` and `2026-12-counsel-review-13199-p6.md` rows; citing #14388 and #14370 |
| `knowledge-base/legal/audits/2026-12-counsel-review-14404-stage25b.md` | Not a determination: the **pre-merge CLO counsel review of PR #14629 (#14404 Stage-2.5b dark prep: migration 212, W38 offboarding + Art. 17(3)(e) legal-hold pause, dark-at-merge DSAR metadata lockstep, and W40 support templates)**, produced 2026-12-24. Its sole Art. 33 mention verifies that the W40 operator template STOP banner stays outside fenced customer blocks and that CET/CEST non-SLA targets stay subordinate to GDPR statutory clocks; flags remain off with zero customer data or security event, so no Art. 4(12) fact pattern exists. Same class as the `2026-12-counsel-review-13199-p6.md` and `2026-12-counsel-review-14388.md` rows; citing #14404 |
| `knowledge-base/legal/audits/2026-12-counsel-review-14491.md` | Not a determination: the **pre-merge CLO counsel review of #14491 (prior OpenCode session OpenRouter/Mistral account classification & D10 guardrail confirmation; Ref #14415, #14404, #8159)**, produced 2026-12-25. It cites Art. 4(12) and Art. 33/34 only to record the **negative**: per the founder's verbatim 2026-12-25 classification, the historical parallel OpenCode session was an intentional operator dev run on public repository code and synthetic dev prompts with zero customer or third-party personal data (credit exhaustion is a billing limit, not a security failure), so neither a security event nor a customer/third-party personal-data object arose and Limb 1 of the inclusion predicate is not met. Any future evidence of customer, third-party, or non-public personal data or unauthorized credential access routes immediately to 72-hour breach-notice triage as a new `audits/` determination and index row (never by reopening this path-keyed waiver). Same class as the `2026-12-counsel-review-13559.md` and `2026-12-counsel-review-14404-stage25b.md` rows; citing #14491 |
| `knowledge-base/legal/audits/2026-12-29-counsel-review-13779-pqc-wave4.md` | Not a determination: the **pre-merge CLO counsel-review attestation of PR #14961 (#13779, Ref #13780 — Wave 4 Post-Quantum Cryptography: CLA archival SHA-512 `chain-anchor.json`, Keyward `v2` contract/static tests & `2027-06-30` alarm, ADR-343 C5/C1 public-claim guard, `P1`–`P11` ledger rows, internal Art. 30 / draft DPA TOMs 1/2/13 updates, and `#13780` Founder-Stated Check `FALSE / NOT MET` reconciliation)**, produced 2026-12-29. It cites Art. 4(12) and Art. 33/34 only to record the **negative** — preventive cryptographic integrity controls, CI claim guards, and internal governance documentation destroy, lose, alter, and disclose no personal data (`chain-anchor.json` holds aggregate file digests and month metadata only, zero contributor PII; offline `re-timestamp-pq` wires no live TSA; zero edits to `docs/legal/*`), so Limb 1 of the inclusion predicate is not met and no breach occurred. Any future unauthorized disclosure or PII inclusion in `chain-anchor.json` or live TSA wiring (`#14966`) routes to 72-hour breach-notice triage as a new `audits/` determination and index row (never by reopening this path-keyed waiver). Same class as the `2026-12-counsel-review-13199-p6.md` and `2026-12-counsel-review-14491.md` rows; citing #13779 |
| `knowledge-base/legal/audits/2026-12-counsel-review-12668.md` | Not a determination: the **counsel review (CLO-agent attestation) of PR #14988** (#12668, the GitHub token with read permissions only in the shell of web conversations; PA-2 and the cross-cutting measures of the Art. 30 register amended), produced 2026-12-30. It is excluded on **limb 2 of the inclusion predicate only**: it records no Art. 4(12) determination. It does **not** rule on limb 1 and is **not a finding that no breach occurred**. Whether the token before #12668, which had write permissions on every repository of the installation, was a personal-data breach is **undecided**: that determination is open on #15004, due by 2027-01-13. The review says it saw no sign of misuse in the material it read, which is not a search for one. Its one Art. 33 mention is a re-evaluation trigger: any sign that such a token was misused starts breach triage at once. The determination of #15004 is written in a new `audits/` file and, if it meets the inclusion predicate, indexed as its own row, never as an addendum here: this waiver is keyed on the path and covers no other record. Unlike the counsel-review rows above, it records no negative; citing #12668 and #15004 |

## Register maintenance

- **Custodian:** Soleur CLO role, per ADR-200. The `clo` agent maintains this register at ship
  time; `/soleur:incident` routes here for the `art_33_triggered: true` case.
- **Canonical-source column format (machine-readable — do not restyle).** The last column
  carries only backticked repo-relative paths (at least one). Annotation records of the
  same determination (re-assessments, addenda, corrections, closing records) join the same
  row's cell under an unbackticked `; <YYYY-MM-DD> <kind>:` label, while a NEW
  determination for a different event gets a NEW row. The cell text holds no `|`.
  `scripts/lint-legal-registers.sh` strips the backticks and resolves each path against
  the working tree; a row whose pointer does not resolve is an assertion failure — which, since the 2026-09-07 promotion to blocking (#7787), **fails the required `test` context**. During the preceding advisory window it was reported as a warning and did not block; a fail-closed refusal (rc=2) blocked throughout and still does, and that asymmetry is what the promotion deliberately left untouched. Stated precisely because this is the bullet a maintainer reads before restyling the column. A determination register
  whose pointers rot is worse than none.
- **Verified 2026-09-04 (#7791) — the 2026-05-15 row's accountability residual is recorded on a
  ground that is now spent, and the surviving ground is narrower.** That row's evidentiary cell
  says the §5(2) replacement artifact is *"pending at #3861 (Phase A2 cluster surgery)"*,
  transcribing its canonical record's own §Correction. **#3861 is CLOSED as COMPLETED
  (2026-05-21T08:29:21Z)**, and a DE-cluster regeneration exists at
  `knowledge-base/legal/audits/sentry-migration-audit-2026-05-17.md` — org `jikigai-eu`, probed
  host `jikigai-eu.sentry.io`, DSN cluster `de`, no orphans — which is the shape the fail-closed
  residency detector shipped in PR #3863 admits. What has **not** happened is the second half of
  that record's own commitment: Art. 30 PA-8 §(c) still points at the template
  `sentry-migration-audit-<YYYY-MM-DD>.md`, so no file is recorded as *the* load-bearing §5(2)
  artifact. The residual is therefore a **pointer-pinning** gap, not a missing-artifact gap, and
  the row's Art. 33 and Art. 34 determinations are untouched by it on either reading. The cell is
  left as written because it is an accurate summary of its canonical record. Tracked at #7847.
- **Review cadence:** on every new determination, and on the Art. 30 register's quarterly
  review.
- **Withdrawn open item — the 2026-08-06 "status divergence" was not one.** An earlier revision
  of this register recorded that source as internally divergent and asserted "a performed CLO
  internal sign-off". The source contains **zero** occurrences of `signed.off` / `SIGNED-OFF` /
  `attested` and no `signed_off_at` / `signed_off_by` frontmatter — unlike the 2026-06-29 and
  2026-08-17 sources, which carry both. Its §Disposition says the CLO agent **performs** this v1
  internal sign-off, which allocates authority rather than recording that one occurred. The
  source's header already reconciles the apparent conflict: v1 attestation is *internal*,
  `draft-requires-counsel-review` refers to *external* counsel re-review, and `BLOCKED` is a
  disposition on conditions C1-C9. The register had invented a defect and attributed an
  unrecorded act to the CLO role.
- **Verified 2026-09-03 — the Sentry post-mortem's compliance item is discharged.** That file
  carries an unticked checkbox for "Update PA8 §5(2) … add a positive disclosure of the
  2026-03-28 → 2026-05-16 phantom-ingest window", while a later line reports it recorded via a
  PR-2 UPDATE block. The register entry is present: Art. 30 PA-8 §(d) carries a dated
  2026-05-19 UPDATE block disclosing and then superseding the window. The checkbox is stale;
  the obligation is met.

## Non-scope — the Supabase log surface carries no retention measure

**No retention technical-and-organisational measure is recorded for the Supabase log surface,
and this is deliberate.** What was measured on 2026-08-26 is revocable, vendor-controlled
retrievability through an instrument concurrently proven untrustworthy for this purpose: the
Management API log endpoint returns HTTP 200 with `error: null` over windows it silently
truncates non-monotonically, and it does not enforce its own documented 24-hour range cap.
Recording that as a technical measure would claim a control the controller does not hold.

What is recorded instead is the **limitation**, at Art. 30 PA-8 §(g), together with the
durable-sink remediation named as open at **#5697**. Recording a measured limitation is what
Art. 5(2) looks like when the news is bad, and it is a stronger posture than a measure that
would not survive scrutiny.

The 2026-06-29 determination's own FOLLOW-UP condition already reached this conclusion — it
asks for retention to be extended *or* logs shipped to durable storage, and a longer
vendor-side retained span satisfies neither limb. This register is not creating a new
judgement; it is recording one that was already made.

Evidence: `knowledge-base/engineering/operations/references/supabase-management-api-log-contract.md`;
ADR-197; `knowledge-base/project/specs/archive/20261013-051752-feat-one-shot-supabase-analytics-logs-endpoint-migration/archive/20260902-200523-session-state.md`.

## Counsel-review corrections — 2026-09-03 (#7717, PR #7782)

Appended by the CLO agent under the ship Phase 5.5 Counsel-Review CLO-Attestation Gate. The
review's audit is `knowledge-base/legal/audits/2026-09-counsel-review-7717.md` and its overall
disposition is **BLOCKED**. Nothing above is overwritten; each correction quotes the text it
supersedes, because a register that corrects itself by silent edit is a register a reader cannot
diff against a prior export.

> **Superseded 2026-09-03 (#7717):** in §Inclusion predicate, the sentence *"Measured 2026-09-03
> on `main`: **102** post-mortems under `knowledge-base/engineering/operations/post-mortems/`
> carry `art_33_triggered`, unchanged at this PR's HEAD"*, and its parenthetical *"measured 116 at
> the merge-base and 123 at HEAD"*. Re-measured at review against merge-base `9c9a485` and this
> branch's HEAD: **104** post-mortem files carry the field at the merge-base and **104** at HEAD
> (103 read `false`; one reads `"superseded-by-Phase-9"`). Repo-wide the figures are **118** at
> the merge-base and **126** at HEAD. The "unchanged at HEAD" observation stands; the four numbers
> do not. The argument is unaffected — the exclusion of screening outputs does not turn on the
> exact count — but a paragraph whose whole point is faulting an earlier revision for quoting
> unre-measured figures must not itself quote unre-measured figures. The same **102** also appears
> in ADR-200, in the header of `scripts/lint-legal-registers.sh`, and in Art. 30 counsel-review
> item 12; all four are wrong by the same two.

<!-- -->
> **Superseded 2026-09-03 (#7717):** in the 2026-05-16 row, the opening of the "Evidentiary limbs
> inconclusive?" cell reading *"**Partially — and narrower than the pre-Phase-9 record
> suggests.**"*. That cell answers its own column twice, in opposite directions: it opens
> **Partially**, then states *"**No — corrected twice, and the second correction was also
> wrong.**"*, then closes *"**No evidentiary limb remains open on this determination**"*. The
> correct headline answer is **No**. What the "Partially" clause actually carries is a discrepancy
> inside the source's own prose, which is not an open evidentiary limb, and it is retained below
> as that. A determination register must not hand a supervisory authority two answers to one
> question inside one cell — the half-applied replacement that leaves both drafts standing is a
> known defect class here (#7349).

<!-- -->
> **Superseded 2026-09-03 (#7717):** in the same cell, the clause *"which double-counts the 2
> signups already inside the 10"*. The observation that the source disagrees with itself is
> correct; the arithmetic names the wrong element. The post-mortem's §Summary (L150) reads
> "operator + 8 operator-adjacent accounts (founders, team, bot, internal QA / test) plus 2
> friends-of-team test signups" — eleven — against the ten its L144 paragraph and its L29
> frontmatter both give. 8 + 2 = 10 exactly, so the surplus of one is the **operator**, counted
> separately from the founders who already contain him. The 2 signups are counted once.

<!-- -->
> **Superseded 2026-09-03 (#7717):** the §Excluded records preamble reading *"Four rows are
> *assessed and outside* the inclusion predicate. Two — the 2026-05-15 and 2026-05-17 Sentry
> audits ... are **undetermined**, pending the CLO ruling requested at #7791, and are marked as
> such in their reason cells."* Two things moved under it. The counts are now **five assessed
> and outside, one ruled into the index and not yet moved there** — the table gained a seventh
> row for this review's own audit file, which is determination-shaped to the producer and is
> not a determination. And the pendency is discharged: the rulings are immediately below, so no
> row is undetermined any more. The preamble's *principle* — that a register must not assert a
> disposition it has not reached — is exactly right and is why the pendency was recorded rather
> than guessed.

<!-- -->
> **Superseded 2026-09-04 (#7791) — CLO attestation.** The 2026-09-03 marker immediately above
> quotes the §Excluded records preamble as reading *"Four rows are assessed and outside…"*. **No
> such text is in this file.** The preamble was edited to *"Six rows…"* in the same change that
> added the seventh and eighth waiver rows, so that marker's quotation identifies nothing a reader
> can diff against — the append-only discipline failing on the one paragraph a correction was
> quoting. It is recorded here rather than tidied. Two of its figures are also spent: the table now
> carries **eight** rows, and the row ruled into the index **has been moved** —
> `audits/sentry-migration-audit-2026-05-15.md` is the 2026-05-15 row of §Index of determinations,
> and its waiver is gone from both copies of the waiver set. Measured 2026-09-04:
> `bash scripts/lint-legal-registers.sh` → exit 0, `7 assertion(s), 0 failed (registers=4 rows=5
> produced=12 waived=8 waiver-parity=ok)`.

<!-- -->
> **Applied in-cell 2026-09-04 (#7791) — CLO attestation.** Corrections **C2** and **C3** were
> recorded as supersessions on 2026-09-03 but were never applied to the cell they correct. Until
> today the 2026-05-16 row's "Evidentiary limbs inconclusive?" cell still opened **Partially**,
> still answered **No** twice more, and still carried the arithmetic C3 falsified — a correction
> that leaves both drafts standing, which is the #7349 half-applied-replacement defect reproduced
> inside the instrument that names it. The cell now carries a single headline **No** and attributes
> the source's internal discrepancy to the operator, per C2 and C3. Both blockquotes above are
> undisturbed and remain the record of what the cell said before. **RATIFIED and OVERRULED, in
> part:** the pre-landing correction of this cell against its source is **ratified as to
> direction** — the drafted cell cited the post-mortem's pre-Phase-9 *"No arms-length
> external-party exposure has been positively confirmed"*, a sentence Phase 9 superseded on both
> its limbs, and removing it was right. It is **overruled as to the cell it produced**, which named
> T3 as an open residual that the same section had already resolved. That question was put to this
> attestation expressly by the record it supersedes, and this is its answer.

### Rulings on the two waivers recorded as pending

Two §Excluded records rows read **"Disposition pending CLO ruling (#7791)"**. That pendency is
discharged here. #7791 stays open for the attestation itself.

<!-- -->
> **Corrected 2026-09-04 (#7791) — CLO attestation.** The paragraph above opens by quoting two
> §Excluded records rows as reading *"Disposition pending CLO ruling (#7791)"*. **No row ever
> contained that string** — verified at `origin/main`, at `5d8a12736`, and at HEAD, where the only
> occurrence in this file is the quotation itself. What the two rows actually carried was a pendency
> expressed in their own words: the 2026-05-15 row recorded that limb 2 "is a legal call", and the
> 2026-05-17 row said "Confirm alongside the row above at #7791". The *substance* is right — both
> were pending and both were ruled below — but a counsel annotation that quotes text no reader can
> find is the same defect as the marker at §Counsel-review corrections that quotes a preamble
> reading "Four rows are". Two instances in one file is a pattern, not an accident: **quote by
> identifier and section, or quote the bytes.** Recorded rather than edited, because the paragraph
> is signed 2026-09-03 text.

**`audits/2026-05-17-sentry-ingest-window-auth-users-audit.md` — WAIVER UPHELD, on a stronger
ground than the one recorded.** The recorded reason — a filing-posture reference, not a fact
pattern — is true but thin, and thin reasons are what get re-litigated. The operative ground is
that the file is *evidence inside an already-indexed determination*: its frontmatter classifies it
`art-30-5-accountability-evidence`, its `incident_pir` names the very post-mortem the 2026-05-16
row indexes, and what it records is a population count, not a determination of its own. Indexing
it would enter one incident twice.

**`audits/sentry-migration-audit-2026-05-15.md` — WAIVER NOT SUSTAINED. This is the blocking
finding.** Its recorded reason is that the file "states no Art. 4(12) assessment, so whether it
satisfies the inclusion predicate's second limb is a legal call". The call is made here: **limb 2
is substantive, not citational.** A determination is an assessment of whether a personal-data
breach within the meaning of Art. 4(12) occurred. It does not become one by quoting the article
number and it does not stop being one by omitting it. Making a register's completeness a function
of a drafter's citation habit is the failure mode Art. 33(5) exists to prevent.

That reading is already load-bearing in this register, which is what makes the present allocation
inconsistent rather than merely arguable: **the 2026-05-16 row's own canonical source never cites
Art. 4(12) either** — verified at review, the post-mortem contains no occurrence of `4(12)`,
`Art. 4` or `Article 4` — yet it is indexed, and `scripts/lint-legal-registers.sh` pins it by
literal path so that nothing can remove it. One predicate cannot admit that file and exclude
`sentry-migration-audit-2026-05-15.md`, which records a controller-voice notifiability
determination in terms — *"No personal data left the EEA. Article 33 (72-hour breach
notification) does not trigger"* — on a suspected unlawful third-country transfer, which is a
fact pattern limb 1 expressly reaches ("an actual **or suspected** security event touching
personal data"), and which carries the remedial action Art. 33(5)'s triad asks for (the three
fixes shipped in PR #3863).

**The remediation is not applied here, deliberately.** That file must be indexed as its own row,
or excluded on a ground that is *held* rather than pending — and either change has to land in the
index table and in the guard's `NOT_TRANSCRIBED` array in the same commit, or assertion (d) reds
on the very parity it exists to protect. Rewriting a live gate's declared set inside a counsel
annotation is how the two copies drift; it is left to the PR. Whether the file earns its own row
or is recorded as subsumed by the 2026-05-16 row is a drafting call the reviewer does not make for
the author — the two matters share a root cause (the `jikigai-us` shadow org) but differ in
surface, and either treatment is defensible. Silence is not. **Until that lands, this register is
incomplete against its own stated predicate, and this paragraph is the record of it.**

<!-- -->
> **DISCHARGED 2026-09-04 (#7791) — CLO attestation.** The paragraph immediately above closes
> *"Until that lands, this register is incomplete against its own stated predicate, and this
> paragraph is the record of it."* **That landed.** `audits/sentry-migration-audit-2026-05-15.md`
> is indexed as the 2026-05-15 row of §Index of determinations, and its `NOT_TRANSCRIBED` waiver is
> removed from both copies of the waiver set in the same commit — which is what the paragraph
> required and what assertion (d) exists to enforce. The drafting call the review expressly left to
> the author was made: **its own row**, not subsumption under the 2026-05-16 row. The two matters
> share the `jikigai-us` shadow org as root cause but differ in surface — runtime event ingest
> versus §5(2) accountability-evidence generation — they carry different awareness anchors, and
> subsumption would have left a controller-voice notifiability determination discoverable only by
> reading a cell about a different incident. **B1 is CLOSED.** **R1 is CLOSED**:
> `knowledge-base/legal/compliance-posture.md`'s Vendor DPA Status row for Better Stack s.r.o. now
> reads *"NOT EXECUTED — no Art. 28(3) instrument recorded"* under a dated correction quoting the
> superseded `PENDING`, matching the Art. 30 Vendor Mapping verbatim; re-verified independently on
> 2026-09-04 rather than carried over. The register's completeness claim now has no known
> counter-example inside the gate's producer scope. The three limits recorded at §What this review
> could not resolve are undisturbed, and `status: draft-requires-counsel-review` **stays** —
> external counsel promotes it, not this attestation.

<!-- -->
> **Corrected and re-measured 2026-09-06 (#7791, PR #7838) — counsel review
> `knowledge-base/legal/audits/2026-09-counsel-review-7791.md`.** Three things, and the first is
> substantive.
>
> **(1) The marker immediately above is wrong on one clause, and two sibling instruments already
> say so.** It closes *"The three limits recorded at §What this review could not resolve are
> undisturbed."* They are not three. **Limits 2 and 3 are undisturbed; limit 1 — whether
> `audits/sentry-migration-audit-2026-05-15.md` warrants its own row — is RESOLVED**, in this
> register's favour, by the same act that marker records: the file is the 2026-05-15 row of §Index
> of determinations. Both the 2026-09-03 counsel review (§Discharge on re-issue) and the 2026-09-04
> attestation (§What this attestation does not do) state the corrected position and both note that
> saying all three were undisturbed was an error. This copy did not get that correction. Recorded
> here rather than edited, because the paragraph above is a dated 2026-09-04 annotation. **Nothing
> about the register's completeness moves**: the marker claimed *less* than the register is
> entitled to, not more.
>
> **(2) The guard's figures moved under this register, and the markers above are dated
> measurements, not live status.** After a rebase onto `origin/main`, PR #7805 independently added
> a ninth waiver — `audits/2026-09-04-betterstack-source-split-7772.md` — to both copies of the
> waiver set, and the counsel review named above adds a tenth for itself. So the 2026-09-04 marker
> in §Counsel-review corrections reading *"the table now carries **eight** rows"* and quoting
> `produced=12 waived=8`, and its neighbour narrating *"the seventh and eighth waiver rows"*, are
> **left verbatim as records of the tree they measured**. The live figures are the ones in this
> section's own scaffolding: **§Excluded records carries ten rows**, the `NOT_TRANSCRIBED` array
> carries the identical ten paths, and the preamble was corrected in place from *nine* to *ten*
> in this change — the one in-place edit here, permitted because a count in living scaffolding is a
> summary, not an instrument, and recorded in this sentence so it is not silent.
> **Measured 2026-09-06:** `bash scripts/lint-legal-registers.sh` → exit 0, `7 assertion(s),
> 0 failed (registers=4 rows=5 produced=14 waived=10 waiver-parity=ok)`.
>
> **(3) `status: draft-requires-counsel-review` at line 6 is untouched and stays**, byte-identical
> to `origin/main`. The 2026-09-06 review's disposition is DISCHARGED, and a DISCHARGED internal
> review does not promote that field either. External counsel promotes it.

---

> **DRAFT — This document was generated by AI and requires professional legal review before use. It does not constitute legal advice.**

## Corrections — 2026-09-08 (#7797, PR #7944)

Same append-only convention as the 2026-09-03 section above: the 2026-09-03 row
is left exactly as written, and each superseded clause is quoted here with what
replaced it. All four corrections concern the Sentry half of that row; the Better
Stack half is unchanged.

<!-- -->
> **Superseded 2026-09-08 (#7797):** in the 2026-09-03 row, the open-limb cell
> states *"neither the Sentry token last-used timestamp nor the org audit log has
> been pulled, so 'no evidence of use by any third party' is asserted, not
> measured."* The org audit log **was pulled** on 2026-09-08 with coverage from
> 2026-09-03T15:18:39Z (before the incident cutoff) to 2026-09-07T17:59:51Z: 96
> in-window entries, every one attributable to our own Terraform IaC proxy user.
> The **write/integrity limb is CLEAN, measured**. The read limb remains
> INCONCLUSIVE because audit logs do not record reads.

<!-- -->
> **Superseded 2026-09-08 (#7797):** in the same cell, *"The instrument is
> additionally **degraded**: a 2026-09-07 liveness probe run while preparing the
> determination overwrote the last-used scalar with a controller use. Capture
> must precede rotation — deletion destroys the datum"* is **withdrawn in full**.
> Sentry exposes no last-used field for personal tokens on any surface reachable
> to the controller — not the token list, not the per-token Edit view, and not
> `GET /api/0/api-tokens/` under session auth. There was no scalar to overwrite,
> so nothing was degraded, and the capture-before-rotation ordering it imposed
> could not have been satisfied. The self-criticism was entered without verifying
> that the field it named existed.

<!-- -->
> **Superseded 2026-09-08 (#7797):** in the same cell, *"Sentry **still live at
> ≥4 days**"*. The leaked token (`terraform-apply-sentry-iac-prd`, id `6680231`)
> was **revoked 2026-09-08T10:34Z** and replaced. Final exposure window
> 2026-09-03T15:30Z → 2026-09-08T10:34Z, approximately **4 days 19 hours**.

<!-- -->
> **Superseded 2026-09-08 (#7797):** in the same cell, the capability *"org read
> *and* write"* is **refined, not reversed** — read-and-write was correct as far
> as it went. The token in fact carried **admin**: `org:admin`, `event:admin`,
> `project:admin`, `team:admin`, `org:integrations`, reaching member management,
> integrations and project deletion. The Art. 4(12) severity assessment should be
> read against that scope set.

**Disposition unchanged.** The row stays `REACHABILITY-ONLY, no notifiable breach
— PROVISIONAL`, and `art_33_triggered` stays `false`: the integrity limb closed
CLEAN and the read limb did not close at all. The one remaining instrument is
vendor support, tracked at **#7945**. If it returns a third-party read, Art. 33
is re-run from awareness of **that** finding, on a fresh 72h clock — not
retroactively from the 2026-09-03 anchor.

> **Superseded 2026-09-14 (#7945, PR #8153):** "Disposition unchanged … PROVISIONAL" and "the one remaining instrument is vendor support, tracked at #7945" describe the state before the operator declined that instrument. The row's disposition is now FINAL (read limb INCONCLUSIVE-BY-DECISION); see the next section.

## Corrections — 2026-09-14 (#7945, PR #8153)

Applied **in-cell** on the 2026-09-03 row, per the 2026-09-04 (#7791) convention:
the blockquotes below quote what each cell said before and what it says now, and
they are the record; the row itself now carries the new text. This section
records a **controller decision**, not a new measurement. Canonical reasoning:
`knowledge-base/legal/audits/2026-09-07-clo-determination-7797-credential-exposure-art-4-12.md`,
2026-09-14 addendum.

<!-- -->
> **Superseded 2026-09-14 (#7945) — applied in-cell:** the "Evidentiary limbs
> inconclusive?" cell opened *"**Yes — the Art. 33(1) likelihood limb.** The
> blocking access investigation … has **not been run**"* (with the 2026-09-08
> corrections above narrowing it to the read limb behind "the one remaining
> instrument", vendor support). On 2026-09-14 the operator **declined** that
> instrument; it was not attempted and no contact with Sentry was made. The cell
> now reads: *"**Yes — read limb INCONCLUSIVE-BY-DECISION 2026-09-14** (closed; no
> instrument will be run; not a CLEAN, not exhaustion). Write limb CLEAN
> 2026-09-08 on the event classes the org audit log records."* It stays **Yes**:
> "provisional" (will an instrument still run?) and "inconclusive" (was it
> measured?) are separate axes, as the 2026-06-29 row — FINAL, with its
> access-log dimension "INCONCLUSIVE and expressly **not certified clean**" —
> already shows.

<!-- -->
> **Superseded 2026-09-14 (#7945) — applied in-cell:** the "Determination"
> cell's headline *"**REACHABILITY-ONLY, no notifiable breach — PROVISIONAL.**"*
> now reads *"**REACHABILITY-ONLY, no notifiable breach — FINAL (read limb closed
> by decision 2026-09-14, #7945).**"*, and the "Art. 33 engaged?" cell's *"No —
> provisional"* now reads *"No — final (by decision 2026-09-14)"*.
> `art_33_triggered` and `art_34_triggered` stay `false`. Why the label drops,
> and why no Art. 33(1) duty arises, is stated once, at the canonical source's
> 2026-09-14 addendum (§Why the disposition drops "provisional"; §Why no
> Art. 33(1) duty arises on this record); the re-opener is its §Re-opener.

**Standing rule this section applies.** The register must not assert a
disposition it has not reached (§Excluded records). A limb closed by decision is
recorded as closed by decision, with the ground's thinness in the same cell —
not upgraded to CLEAN because the outcome is the same, and not left
"provisional" because that would misstate the state.

## Corrections — 2026-09-24 (#8623, PR #8687)

These corrections are applied **in-cell** on the 2026-09-24 row, following the 2026-09-04 (#7791)
convention. The blockquotes below quote what each cell said before and what it says now. The
blockquotes are the record, and the row itself carries the new text. This section records a
**re-measurement**, not a new finding. The canonical reasoning is in
`knowledge-base/legal/audits/2026-09-24-8623-c4-render-exposure-assessment.md`, §Addendum —
2026-09-24 (review reconciliation). The row was added in PR #8687, and these corrections land
with the same PR.

<!-- -->
> **Superseded 2026-09-24 (#8623, PR #8687) — applied in-cell:** the "Determination" cell read
> *"The App-attributed writer commits bound the renders of tenant content actually run to **at
> least 2 and at most 3**"*. Those figures came from a path-filtered commit listing. That listing
> omits commits that change no file, and three of the six in-window writer commits change no
> file. The upper bound of 3 was the repository's total save count, not its in-window count. The
> cell now reads *"bound the renders … to **exactly 3** (3 `.c4` save commits and 3 re-render
> commits, paired in the same request …)"*.

<!-- -->
> **Superseded 2026-09-24 (#8623, PR #8687) — applied in-cell:** the "Event" cell's *"Exposure
> window opens 2026-06-05T11:41:52Z (release of #4965)"* now opens at **2026-06-05T11:40:39Z**.
> That is when the release run dispatched the deploy webhook. The earlier time was the run's
> completion. The new container began serving no later than 11:41:49Z, when the health and
> version check passed. No writer commit falls in the 73 seconds between the two times, so no
> render moves.

<!-- -->
> **Superseded 2026-09-24 (#8623, PR #8687) — applied in-cell:** in the "Evidentiary limbs
> inconclusive?" cell, *"bounded by the 2-3 renders above"* now reads *"bounded by the 3 renders
> above"*. The cell stays **Yes**. L3 and L4 remain NOT RUN, and the five sub-limbs remain
> INCONCLUSIVE.

**Determination unchanged.** The row stays **REACHABILITY-ONLY** and **PROVISIONAL**, and both
the Art. 33 and Art. 34 cells stay **No**. The exposure window closes on the production deploy
that follows the merge of PR #8687, and the merge alone does not close it. That deploy had not
happened at the date of this section.

## Corrections — 2026-09-28 (#8734, PR #9098)

These corrections are applied **in-cell** on the 2026-09-23 #8209 row (the four `prd_terraform`
credentials), following the 2026-09-04 (#7791) convention. The blockquotes below quote what each
cell said before and what it says now. The blockquotes are the record, and the row itself carries
the new text. This section records a **widened route and one sub-limb result**, not a new finding.
The canonical reasoning is in `knowledge-base/legal/audits/2026-09-8209-prior-exposure-assessment.md`,
§Addendum — 2026-09-28 (#8734). The evidence record is
<https://github.com/jikig-ai/soleur/issues/8734#issuecomment-5865894224>.

<!-- -->
> **Superseded 2026-09-28 (#8734) — applied in-cell:** the "Event" cell described `HCLOUD_TOKEN`
> as *"read/write Hetzner, which is root on any host through rescue, rebuild or a volume
> re-attach"*. That undercounted the routes. Hetzner snapshot image `411798619`, a copy of web-1's
> root disk taken 2026-07-23, held `soleur/prd` secret values, and any `HCLOUD_TOKEN` holder could
> have built a server from it and read that disk. The cell now reads *"… through rescue, rebuild
> or a volume re-attach, and, through a server built from a retained root-disk snapshot, the
> contents of that disk"*.

<!-- -->
> **Superseded 2026-09-28 (#8734) — applied in-cell:** in the "Evidentiary limbs inconclusive?"
> cell, *"(L3) Hetzner rescue/rebuild/volume-attach actions"* now also names the fourth route, *"a
> server built from a retained root-disk snapshot (image 411798619, #8734)"*. The same cell records
> that the image-use sub-limb was run 2026-09-28 and is **CLEAN within [2026-07-23T15:34:04Z,
> 2026-09-28T08:01:45Z]**, the instant the image was deleted, and that the `web-probes-read`
> token-read limb and L3 as a whole stay **INCONCLUSIVE**. The evidence (every server action,
> deleted servers included, pulled before and after the DELETE) is at the canonical source's
> addendum, §3.

<!-- -->
> **Superseded 2026-09-28 (#8734) — applied in-cell:** the same cell's opening *"**Yes — all five,
> and none yet run.**"* now reads *"**Yes — all five, and none run in full (one L3 sub-limb run
> 2026-09-28, #8734).**"* It stays **Yes**: one sub-limb run CLEAN does not close L3, because
> volume attach and detach actions and two `enable_rescue` actions on other servers are
> unattributed, and nothing before 2026-07-03 is covered.

**Annotation, not an in-cell edit — the second 2026-09-23 row (PA-28).** That row's Determination
cell says the four Hetzner snapshot images of web-1's root disk taken 2026-06-18 to 2026-07-23
"persist until deleted", and that their disposition is recorded under #8532. That disposition is
carried by #8532 and the unmerged PR #8626, not by the Art. 30 register on this branch, so the cell
is left as written. `411798619` was deleted 2026-09-28T08:01:45Z. Read during planning on 2026-09-28,
before that deletion, it was the only snapshot image in the project, so none of the images that
row describes persists.

**An owed assessment, recorded so it is not lost.** The `web-probes-read` token-read limb is
INCONCLUSIVE, and the token could read the service-role key, BYOK and Stripe values in
`soleur/prd`. No record in `knowledge-base/legal/` assesses that route under Art. 4(12) and
Art. 33, and this register has no row for it. #9122 is framed as a value-rotation determination.
The assessment is owed, either in #9122 widened to Art. 33, or in its own record with a row here.

**Determination unchanged.** The #8209 row stays **REACHABILITY-ONLY** and **PROVISIONAL**, and
both the Art. 33 and Art. 34 cells stay **No**. No Art. 33 or Art. 34 change follows from this
section. An image use that could not be attributed would have started a fresh 72h clock. None was
found.

## Annotations — 2026-09-30 (#8609, PR #9263)

This section lands with PR #9263, together with the 2026-09-30 row above. It edits no cell.

**Annotation, not an in-cell edit — the 2026-09-23 #8209 row (the four `prd_terraform`
credentials).** That row's "Event" cell names "a `GITHUB_APP_PRIVATE_KEY` of the soleur-ai App (3
installations, 2 outside `jikig-ai`)". That is the **distinct** key `prd_terraform` overrides, and
the cell is accurate, so it is left as written. The soleur-ai **runtime** key in the root config
`prd`, ADR-241 residual R1, is not within that row. It is indexed separately as the 2026-09-30 row,
because its read paths are wider (every `prd`/`prd_*` repository-secret token and the deploy
channel), its window may start earlier, and it is closed by a different rotation.

Three couplings between the two rows, recorded so neither row is read alone:

1. **The 2026-09-30 row's K0 precedes the #8209 row's O13 App-key delete.** O13 deletes the
   `prd_terraform` key's row on the App settings page, and the delete destroys that row's added
   date. K0 reads every key row, so K0 is also the only evidence of when the `prd_terraform` key was
   created.
2. **One reachable-class enumeration serves both rows.** The principals are the same. A single
   dated run, recorded in both canonical sources, discharges that part of #8209 L1 and of #8609 K1.
3. **Data Protection Disclosure §7.2 is not named in the #8209 row.** Its "Art. 34 engaged?" cell
   names Art. 33(2) as the duty that applies if the finding flips. The published §7.2 promise to
   affected Users would apply as well. The cell is not edited, because it accurately summarises its
   canonical source. The gap is recorded in that source's §Addendum — 2026-09-30 (#8609), which is
   conditioned on the merge of PR #9263.

**Determination unchanged.** The #8209 row stays **REACHABILITY-ONLY** and **PROVISIONAL**, and both
its Art. 33 and Art. 34 cells stay **No**.

## Corrections — 2026-11-08 (#11294 re-assessment, PR #12387)

These corrections are applied **in-cell** on the 2026-10-29 #11294 row, following the
2026-09-04 (#7791) convention: the blockquotes below quote what each cell said before, and
they are the record; the row itself now carries the new text. This section records the CLO's
2026-11-08 **re-assessment**, not a new finding. The canonical record is
`knowledge-base/legal/audits/2026-11-08-clo-reassessment-11294-rotation-incomplete.md`,
which the row's canonical-source cell now cites alongside the 2026-10-29 determination.

<!-- -->
> **Superseded 2026-11-08 (#11294) — applied in-cell:** the "Event" cell's rotation
> clause, landed earlier on this same branch, read *"Rotation at the 2026-11-08
> re-assessment: 7 of the 12 values rotated complete; the prd signing/event pair retired
> as dead values (state removal #11293); egress_audit_ingest_token rotated with the
> previous value still accepted (clear leg open); github_webhook_secret not yet
> dispatched; tunnel_secret awaiting the owner's roll-forward decision. Rotation not
> recorded complete; re-assessment re-armed for 2026-11-15"*. Two completion receipts
> posted on #11711 during the assessment window superseded the tally before this PR
> merged: `egress_audit_ingest_token` completed 2026-11-08T07:24Z (run `42457579433` —
> the run's readback raced Doppler propagation and reported a false failure, the previous
> value verified absent by direct read) and `github_webhook_secret` completed
> 2026-11-08T07:34Z (run `42458754890`). The cell now carries the corrected 9-of-12 state
> with no printed value usable; rotation is still not recorded complete because
> `tunnel_secret` awaits the owner's decision, and the re-assessment stays armed for
> 2026-11-15.

<!-- -->
> **Superseded 2026-11-08 (#11294) — applied in-cell:** the "Event" cell closed with
> *"Containment and rotation are owner-gated and not yet done"*. Containment has since been
> executed (2026-10-31/11-01) and rotation is partly done; the cell now records the
> 2026-11-08 rotation state in full.

<!-- -->
> **Superseded 2026-11-08 (#11294) — applied in-cell:** the "Evidentiary limbs inconclusive?"
> cell read *"**Yes — all four, none closed.** (E1) the run-log census: 17 workflows
> enumerated, 7 sampled, runs past the 90-day horizon and earlier attempts of re-run runs
> lost or unscanned, a closing re-pull due after the fix; (E2) the use-of-key signals
> (Inngest runs without an app origin, serve-route signature anomalies, unknown webhook
> delivery ids, unexpected trigger-cron calls, ingest rows from unknown sources, Cloudflare
> tunnel connectors and audit log), not run; (E3) who viewed the logs, **no instrument,
> inconclusive by nature**; (E4) copies in public issue bodies and bot comments, not yet
> contained"*. It stays **Yes**: E1 is run to its coverage limits, E2 is partly run and
> INCONCLUSIVE, E3 is inconclusive by nature, and E4 is contained, not erased.

**Determination unchanged.** The 2026-10-29 #11294 row stays **SECURITY INCIDENT, NOT a
presumed notifiable personal-data breach — SIGNED-OFF PROVISIONAL**, and both its Art. 33
and Art. 34 cells stay **No**. The 2026-11-08 re-assessment found no evidence of use of an
exposed key by a party outside its holders, so no fresh 72-hour clock starts; the
re-assessment re-arms for 2026-11-15 if rotation is still not recorded complete.

## Corrections — 2026-11-08 (#11294 closing)

These corrections are applied **in-cell** on the 2026-10-29 #11294 row, following the
2026-09-04 (#7791) convention: the blockquotes below quote what each cell said before, and
they are the record; the row itself now carries the new text. This section records the CLO's
2026-11-08 **closing** on the executed owner decision — the matter is closed by decision, the
determination is unchanged. The canonical record is
`knowledge-base/legal/audits/2026-11-08-clo-closing-11294-owner-decision-executed.md`,
which the row's canonical-source cell now cites alongside the determination and the
re-assessment.

<!-- -->
> **Superseded 2026-11-08 (#11294) — applied in-cell:** the "Event" cell closed with
> *"Rotation not recorded complete; re-assessment re-armed for 2026-11-15"*. The owner
> ruled roll-forward on `tunnel_secret` and execution completed the same day — rotation is
> recorded complete and the armed re-assessment is cancelled as moot.

<!-- -->
> **Superseded 2026-11-08 (#11294) — applied in-cell:** the "Evidentiary limbs inconclusive?"
> cell read *"**Yes — all four, none certified clean.** (E1) run to its coverage limits —
> per-job verdict committed 2026-11-04 (#12105), 686 hit run logs deleted; horizon, NOLOG,
> artifact and earlier-attempt residuals stand; (E2) partly run for the dedicated pair (the
> 2026-11-02 A6 record), the remaining signals not run — INCONCLUSIVE; (E3) who viewed the
> logs, **no instrument, inconclusive by nature**; (E4) contained, not erased — edit history
> of the redacted items stays public"*. The limbs are now closed by decision at the
> 2026-11-08 closing — E2/E3 INCONCLUSIVE, never certified clean — and the cell records the
> completed rotation and the #10835 rescan residual.

**Determination unchanged.** The 2026-10-29 #11294 row stays **SECURITY INCIDENT, NOT a
presumed notifiable personal-data breach — SIGNED-OFF PROVISIONAL, closed by decision
2026-11-08**, and both its Art. 33 and Art. 34 cells stay **No**. The re-opener survives
closing: evidence of use of an exposed key by a party outside its holders starts a fresh
72-hour clock from awareness.

## Corrections — 2026-12-17 (#8609)

These corrections are applied **in-cell** on the 2026-09-30 #8609 row (register, compliance-posture,
Article 30, and ADR-241 state transitions conditioned on the merge of PR #14314; void if unmerged),
following the 2026-09-04 (#7791) and 2026-09-14 (#7945) conventions: the blockquotes below quote
what each cell said before, and the canonical closure addendum is appended to
`knowledge-base/legal/audits/2026-09-30-8609-runtime-app-key-exposure-assessment.md`
(`## Addendum — 2026-12-17 (#8609)`). Also note that `#8209`'s pointer to residual R1 (in
`## Annotations — 2026-09-30 (#8609, PR #9263)` annotating the 2026-09-23 row, and in
`knowledge-base/legal/audits/2026-09-8209-prior-exposure-assessment.md` §Conditions / residual actions
and §Addendum — 2026-09-30 (#8609)) is discharged on the merge of PR #14314 (conditioned on merge;
void if unmerged).

<!-- -->
> **Superseded 2026-12-17 (#8609) — applied in-cell:** the "Event" cell stated *"Exposure window
> **open-ended at the near end** until limb K0 or K2(b) dates it, and still open at the date of
> this row"*. Both runtime keys that existed during the branch-reachable period are now evicted and
> proven `401` at GitHub: Key A (`key/3392063`, `2026-05-29T15:15:46Z` → `2026-12-17T09:03:28Z`,
> evicted from `soleur/prd` at `2026-12-16T17:11:39Z`) and Key B (`key/4715426`,
> `2026-10-03T19:54:00Z` → `2026-12-17T09:04:43Z`), replaced by post-G1/G1b/G2 Key C
> (`key/5876068`, born `2026-12-16T17:16:55Z`) and Token 2 (`dcdce505-9a7e-47a8-85bd-dc7e07d8adf5`),
> with Token 1 revoked and the 1-hour Sentry watch at `0` mint failures.

<!-- -->
> **Superseded 2026-12-17 (#8609) — applied in-cell:** the "Determination" cell read
> *"**REACHABILITY-ONLY — an Art. 33 ASSESSMENT, not a presumed breach. PROVISIONAL.** ... a
> voluntary courtesy notice to the two third-party installers is operator decision DC-1, open, and
> the default is no notice."* and the "Art. 33" cell read *"No — on the facts established to date;
> re-opens with a FRESH 72h ... or of an App key row that cannot be attributed (K0)"*. Per explicit
> controller decisions recorded 2026-12-17, the determination moves from `PROVISIONAL` → **`FINAL
> (by decision 2026-12-17)`** (following the `#7945` finality-by-decision precedent; the *"no absent
> exploitation precondition"* caveat is preserved in-cell), DC-1 is closed as **no voluntary notice
> sent** across all 3 non-`jikig-ai` installations present before window close (counts only), and
> the Art. 33 cell moves to *"No — FINAL by controller decision 2026-12-17 on the facts established
> across K0–K4; re-opens with a FRESH 72h ..."*.

<!-- -->
> **Superseded 2026-12-17 (#8609) — applied in-cell:** the "Evidentiary limbs inconclusive?" cell
> opened *"**Yes — all five, and none run.**"*. All observable limbs have now been run and recorded
> in the 2026-12-17 addendum (K0 CLEAN; `K1 CLEAN within [2026-07-14, 2026-12-16T17:12:00Z] (ATTRIBUTION RESULT ONLY: not a finding that no run resolved a prd token, that the App key was unused, or that no breach occurred)`;
> K2(b) config logs recorded; K3(b) all 5 Tier-B environments verified `main`-only post-`401`). The
> cell **remains `Yes`** because K4 (across all 3 non-`jikig-ai` installations), K2(a), K3(a),
> pre-`2026-07-14` K1, pre-`2026-09-24` K2(b), and K3(b) historical state are closed as
> **`INCONCLUSIVE-BY-DECISION`**, never certified `CLEAN`.

**Disposition & re-opener.** Conditioned on the merge of PR #14314 (void if unmerged), the
2026-09-30 #8609 row moves to **`REACHABILITY-ONLY — FINAL (by decision 2026-12-17)`**, with Art. 33
and Art. 34 both remaining **No**. The re-opener survives finality: any evidence of unauthorized use
of retired Keys A or B starts a fresh 72-hour Art. 33(1) clock from awareness and engages Art. 33(2)
(across every affected non-`jikig-ai` installation) and Data Protection Disclosure §7.2.
