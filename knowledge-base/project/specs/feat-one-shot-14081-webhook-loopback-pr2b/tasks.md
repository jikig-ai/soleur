# Implementation Tasks — `#14081` PR 2b (`feat-one-shot-14081-webhook-loopback-pr2b`)

- **Plan:** `knowledge-base/project/plans/2026-12-18-feat-webhook-loopback-narrowing-plan.md`
- **Decisions & Rulings:** `knowledge-base/project/specs/feat-one-shot-14081-webhook-loopback-pr2b/decision-challenges.md`
- **Draft PR:** #14408
- **Last pushed SHA at authoring:** `4843c5909a964c085ab944bb173c96c7a6a0ee15`; the edited-trigger classification receipt is the final planning bookkeeping push
- **Status:** **HOLD — planning only. No listener/product edit, prep-PR merge, production apply/replace/dispatch, or issue closure is authorized.**
- **Operator decisions:** no CPO-4 entry-risk waiver; expanded in-place/manifest/canary package rejected; use `Ref #14081` with delayed closure.
- **CTO re-scope:** immutable host replacement is the only compliant later delivery path; later listener/records diff is capped at 11 files after separate prerequisites and fresh operator authorization.

## Phase 0 — Current Planning Diff

- [x] **0.1** Record the operator's no-waiver, hold-for-re-scope, and `Ref #14081` decisions in `decision-challenges.md`; remove auto-close frontmatter/language.
- [x] **0.2** Record the CTO re-scope: defer the alert file, abandon merged prep, withdraw the in-place deviation/collector/canary/workflow package and two new ledger rows, correct tmpfs/evidence wording, and require immutable replacement later.
- [x] **0.3** Rewrite the plan/tasks around zero current listener edits and a maximum 11-file later listener/records diff; name the alert deferral and unmet web-1/#6964 prerequisites explicitly.
- [x] **0.4** Add the genuine discoverability declaration's 122→123 `BASELINE_DECLARED_PROBES` update and PLACEMENT/TRUTH/NO-SUBSTITUTE comment to `plugins/soleur/test/preflight-discoverability-test.test.ts` in this planning diff, per the CTO follow-up ruling.
- [x] **0.5** Ran targeted G1, full discoverability (179 pass), plan-scope suites (28 pass), Guard Contract, technical-ruling (24 rows), frontmatter/whitespace, PAT scan, and diff checks on exact head `d934bad794dcdc3800a87b876349b45661e1c65b`. All passed; rerun after the state-only receipt commit before push.
- [x] **0.6** Committed and pushed the planning/learning artifacts and test metadata at `5c5fb9f0a88f266c5ecbeb00959fccd5d2db4236`; updated PR #14408 with `Ref #14081`, HOLD status, revised scope, and `## Changelog`. Verified six pushed files, no listener/product file, and both production `apply` jobs skipped. Subsequent receipts classify draft-light and edited-trigger cancellation; no listener/product file was added.

## Phase 1 — Prerequisites Before Any Later Listener Edit

- [ ] **1.1** Obtain green required checks and a fresh bounded health/check read for every current connector holder; re-read the holder set and holder-specific evidence at merge time. No waiver is permitted by the current operator disposition.
- [ ] **1.2** Produce a separate compliant web-1 immutable-replacement design resolving #6964, LUKS/attachment, apex-DNS, pinned-provisioner, and unopened-mapper boot barriers.
- [ ] **1.3** Scope web-2 and web-1 replacement plans with dependent attachments, fresh target-type/location stock, connector safety, and named tested rollback for destroy-landed/create-failed and verification-failed cases.
- [ ] **1.4** Require a released immutable image passing `apps/web-platform/infra/scripts/host-image-coherence-preflight.sh` for the exact apply SHA.
- [ ] **1.5** Prove trigger containment and obtain fresh operator scope approval plus explicit authorization for each production command. Stop if any prerequisite is missing.

## Phase 2 — Later RED Guards (Not Authorized)

- [ ] **2.1** Add the independent semantic bind checker to `apps/web-platform/infra/firewall-9000-deny.test.sh`, with HCL-firewall versus systemd/YAML ownership in the header. Keep parity and digest ownership independent.
- [ ] **2.2** Add compliant controls and wildcard/omitted-`-ip` mutants on each copy plus harness/final-exit mutants. Execute the actual top-level process, assert nonzero for every negative/vacuity/conservation case and zero for controls, and re-derive `FLOOR` from the measured battery.
- [ ] **2.3** Record expected RED against the current wildcard copies before editing them. Do not claim a reproduced current-head final-exit bug; the existing final status test is preserved and mutation-tested.

## Phase 3 — Later Listener and Minimal Records (Not Authorized)

- [ ] **3.1** Change only `apps/web-platform/infra/webhook.service` and its `apps/web-platform/infra/cloud-init.yml` mirror to `-ip 127.0.0.1`; preserve `soleur-wait-ready port 9000 webhook_bound || exit 1` byte-for-byte and all unrelated directives.
- [ ] **3.2** Recompute `SERVICE_SHA256` in `apps/web-platform/infra/infra-config-install.sh` only after the standalone unit is final; run digest/parity/lockstep suites.
- [ ] **3.3** Update only `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh`, `plugins/soleur/skills/postmerge/references/deploy-status-debugging.md`, and `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`, preserving pinned anchors and success output. Leave `betterstack-logs-alerts.tf` and `webhook-tls.test.sh` unchanged; record the alert `incident_cause` deferral.
- [ ] **3.4** Edit only the two existing Stage 3 rows in `scripts/encryption-posture-ledger.json`; add no connection/store row, preserve PQC classifications/disclosures and tmpfs absence, and use directional evidence wording without claiming measured forward X25519 KEX.
- [ ] **3.5** Amend only ADR-346 and `model.c4`; regenerate `model.likec4.json` with `bash scripts/regenerate-c4-model.sh` and run all C4 checks. Do not record the withdrawn in-place deviation as accepted.

## Phase 4 — Later Immutable Delivery and Closure (Not Authorized)

- [ ] **4.1** On the listener merge commit, place `[skip-web-platform-apply]` and `[skip-deploy-fix-apply]` each on its own line; verify both in-place applies skip.
- [ ] **4.2** Explicitly run and verify a normal release to the still-wildcard hosts, including `verify-peer-deploy`; the mutex alone is not ordering proof.
- [ ] **4.3** Prove exact-SHA image coherence, then replace one host at a time: web-2 first only while another live connector holder is proven, web-1 last through the separate compliant #6964 path. Obtain explicit per-command authorization for every replace/dispatch; no rerun/re-push/second attempt is covered.
- [ ] **4.4** Collect post-replacement boot/peer evidence and run a final normal release. Build the per-AC live-evidence matrix bound to exact merge SHA and apply/replace/release run IDs.
- [ ] **4.5** Require fresh holder-specific `via=https:9443`/`peer_sessions` and valid post-restart health rows for every roster host. Account for trailing lookback and never sum overlapping session counts.
- [ ] **4.6** Keep `Ref #14081` open until every required AC row is green; missing, unrun, or red evidence requires action-required handling. Retain #14409/#14367 qualifications and state that alert prose is deferred; never claim runtime residual removal without runtime evidence.
