---
date: 2026-12-20
branch: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
phase: plan verification and design-delta production
---

# Session State — OpenRouter hosted OpenCode

## Current Checkpoint

The brainstorm, spec, research insights, consolidated docs, learning, and original 11-frame wireframe baseline are committed on draft PR #14403. CTO T1–T8/T25, CLO L1–L4, and IaC T23/T24 rulings are recorded. The operator approved conditional BYOK charter terms, but the plan is **not implementation-ready**: CPO/CFO sign-offs and all production holds remain, the design delta is in production with the original preserved, dedicated trackers #14416/#14417 exist but are unenrolled, the full sharp-edges catalogue has been read, and path/guard verification, technical-ruling gate, plan review, bottom-up estimation, and tasks generation are incomplete.

Implementation labels are Phase 0 planning, Phase 1/PR B flag-off synthetic, Phase 2/PR C shared production enablement, Phase 3/PR D OpenRouter production delta, and Phase 4/PR E separately estimated Model 1. **CTO T25 withdrew the 10–18-day envelope and every component range; all phases are UNESTIMATED and no revised numeric range is approved.** The path count is being revalidated after strict boot-proof and encryption-ledger additions. Draft `wbs-estimate.md` computes **57–104 engineering person-days** plus **18–31 separate person-days**, with low confidence and CTO/CFO review pending; it does not change the UNESTIMATED status or approve a schedule. Design/review/QA/compliance/external waiting/full #9773/triggered requalification are separate estimates. IaC T23 selects coherent image plus gated web-2 replacement but holds apply until strict post-apply identity/readiness/file/probe checks are mutation-tested; IaC T24 blocks Phase 4 until one-time-key recovery is proven.

## Components Invoked

`soleur:go`, `soleur:brainstorm`, `soleur:brainstorm-techniques`, `soleur:spec-templates`, `soleur:compound`, `soleur:compound-capture`, `soleur:plan`, `soleur:pencil-setup`, and `soleur:gdpr-gate`; CTO, CPO, CLO, COO, CFO, SpecFlow, and UX assessments. No community artifacts were installed.

## Decisions

- Operator reaffirmed the current phased scope on 2026-12-19: fixed-model synthetic/shared/customer-BYOK phases first, then separately approved Soleur-paid Model 1.
- Operator approved `mistralai/mistral-5-flash` only as a candidate subject to compatibility, legal, and cost verification. CTO found zero occurrences in the complete v2.5.1 snapshot; dated canonical-slug lookups returned 404. CLO L1 blocks the hosted route.
- CTO T1–T8 ruled: hosted-OpenCode-only credential use with dedicated legacy exclusion; explicit versioned config writer and binding provenance; production broker/proxy with atomic per-model-request caps; measured sandbox equivalent only after full evidence; default-zero per-tenant budget and authoritative residency; mandatory Better Stack/Sentry telemetry to `ops@jikigai.com`; conditional Connect customer-organization architecture; measured synthetic task basket before a regression budget.
- IaC T23/T24 ruled: use coherent image plus gated web-2 replacement rather than hot delivery; no new Terraform resources for Phases 1–3; apply is held until strict post-apply identity/readiness/file/probe checks are mutation-tested because the current boot trail is best-effort, skipped web reads exit 0, and bootstrap checks only existence. Phase 4 requires a protected provisioning control plane, purpose-separated encrypted custody, and proven one-time-key replay/recovery before any managed processing.
- CTO T25 withdrew the 10–18-day envelope and every component range. Phases 1–3 are each UNESTIMATED pending one owner and unique work package per capability/acceptance criterion, with shared suites counted once and elapsed schedule derived from the critical path; no revised numeric range is approved.
- CLO L1–L4 ruled BLOCKED. Customer-direct billing does not remove Jikigai from hosted processing. Real/test credentials, customer data, EU-enabled routing, and Model 1 remain blocked pending written evidence and current instruments.
- Operator approved conditional charter terms: up to three named Segment B partners, 30 days from first authorized production, day-14 review, customer-direct payment of all usage including in-flight/late overage, default-zero stop-new-request cap, existing support with five-business-day offboarding target, and evidence + new approval for Model 1.
- Operator chose value-focused UI with required factual notices, CPO accountable owner / CTO technical co-owner / high-priority exception, and **US$0 external-counsel spending for now**. Earlier default-OpenRouter, Soleur-paid usage-fee, invisible-everywhere, and dynamic-routing ideas are preserved only as future challenges T19–T21.
- Founder-check verification returned NO-BLOCK; operator selected **“No check”**, so no `founder_check` block is recorded.
- Operator approved the original 11 Solar Forge / dark-gold wireframes as `design-target-flag-off` only. A revised delta, accessibility review, and flow review are required before implementation; the original artifact must remain unchanged.
- Operator skipped definition edits, constitution promotion, and both deviation proposals. Component/README consolidation was accepted. Archival remains deferred until after `soleur:ship` Phase 6.
- CPO sign-off is conditional GO only for flag-off synthetic work after plan gates; shared enablement is HOLD and customer BYOK/Model 1 are not approved. CFO review is pending before customer financial promises are published.

## Errors

Errors 1–18 from brainstorm/compound are preserved with recovery and prevention in `knowledge-base/project/learnings/workflow-issues/2026-12-18-estimate-scope-double-count-hosted-opencode.md`.

19. **Collision precheck exited 10 for #14404, #13980, and #9773.** Recovery: read every hit; all were the current PR #14403 with `foreign=none`. Prevention: distinguish current-PR self-links from foreign changes. Triage: one-off expected self-collision signal.

20. **No-op `true` commands were emitted while waiting for plan research.** Recovery: stopped and switched to meaningful work/background notifications. Prevention: never issue no-op shell commands while waiting. Triage: recurring wait-discipline misstep.

21. **Refreshed collision precheck found three foreign `test-all.sh` processes in `feat-one-shot-14247-sentry-dataset-errors` (PIDs 4084210, 4084212, 4104984).** Recovery: left them untouched and used affected suites plus CI’s required `test` check. Triage: one-off concurrent-host condition.

22. **Domain review found stale 8–15-day claims and unestimated review/requalification work.** Recovery: normalized a provisional 10–18-day unique-package range and explicit exclusions across artifacts, then CTO T25 withdrew that range and every component range. Prevention: re-sweep effort artifacts after every WBS/review-scope change. Triage: corrected inline; all phases remain UNESTIMATED pending final WBS revalidation.

23. **The required design-delta `.pen` creation failed because Pencil MCP was unavailable, `PEN_CLI_KEY` was unset, and Node spawning returned `ENOENT`.** Recovery: preserved the original, loaded `pencil-setup`, loaded the key from Doppler without printing it, passed the headless dependency check, and confirmed `tools.pencil.read_skill({})` succeeds. The UX lead is now producing the delta at a new path with original-SHA verification. Prevention: verify connector/Node/key health and confirmed save/SHA/frame count before claiming a delta. Triage: connector recovered; artifact verification remains pending.

24. **The first unauthenticated settings probe printed `307` but exited 28 after timeout.** Recovery: investigated with a header probe and an exact HEAD probe; the latter returned `307` with exit 0. Prevention: do not cite a timed-out probe as healthy evidence or use it as the plan command. Triage: corrected inline; the HEAD probe proves only route liveness, not OpenRouter behavior.

25. **CTO T1–T8 and the file census materially expanded the WBS after the 10–18-day envelope was published.** Recovery: initially marked the range unconfirmed, then CTO T25 withdrew it and every component range. All phases are UNESTIMATED pending owner-per-work-package bottom-up estimation; no revised numeric range is approved. Prevention: re-estimate after binding rulings and file census, and never convert file count directly to days. Triage: final estimate remains an open planning gate.

26. **The initial file map prescribed running-web-2 hot delivery before infrastructure review.** Recovery: Terraform architect rejected it; removed hot-trigger/resource edits and selected coherent image plus gated `web_host_replace`, with fresh-boot/probe/parity evidence and one-time-key recovery for Phase 4. Prevention: route running-host configuration and initial-key automation through the Terraform architect before finalizing file maps. Triage: corrected inline; any hot exception needs written CTO reconciliation.

27. **CTO readiness review found that the selected replacement job was not yet proof of a healthy boot.** Recovery: added a strict readiness hold with workflow post-apply proof, strict host name/id/anchor verdicts, installed-file SHA/mode/owner checks, and skipped-read/identity mutations. Best-effort trails and skipped exit 0 are insufficient. Prevention: distinguish selecting an existing workflow from proving its output and require mutation evidence before apply. Triage: apply remains held.

28. **Both pushes reported nine default-branch Dependabot vulnerabilities.** Recovery: verified alert #435 is a pre-existing critical Vite advisory (CVE-2026-140097) opened 2026-12-16, while the pushed commits change documentation only and no lockfile. Prevention: check alert provenance and diff scope before attributing vulnerabilities to the PR; Dependabot already tracks the issue, so do not file a duplicate. Triage: pre-existing and unrelated to this PR.

## Open Questions

- Can CLO L1–L4 evidence and current account-specific instruments be obtained? Missing candidate evidence requires rejection and new explicit operator candidate approval. DPA transition re-review must be automated for 2027-01-03 and 2027-01-10.
- Will CPO approve the exception charter/shared enablement and will CTO/CFO review the draft 57–104-engineering-day WBS plus 18–31 separate person-days and the customer financial terms? Operator approval alone does not clear these holds, and the draft is not an approved estimate.
- Can the required revised delta `.pen` be saved and verified with revised frames 02–11, six refusal variants, accessibility/flow fixes, CLO custody wording, value-focused notices, and the approved BYOK cap state?
- The full sharp-edges catalogue has been read. Final path count, technical-ruling gate, strict boot-proof/observability verification, enrollment of dedicated trackers #14416/#14417 after their probes land, owner-per-work-package bottom-up estimation (no numeric range approved), plan review, and post-review tasks remain incomplete. Do not start `work` while these holds remain.
