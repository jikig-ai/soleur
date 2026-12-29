---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-02-fix-legal-web2-november-serving-register-plan.md
issue: 13173
---

# Tasks — fix(legal): web-2 November 2026 serving history (#13173)

Source of truth: the plan above. Rulings: `decision-challenges.md` in this directory (CLO D1-D23, CTO C1-C3).

## Phase 1 — Evidence completion and follow-up issues

- [ ] 1.1 Minimised account classification of hashes 511fee92, 7bfce131, aaedd895, 27bb07d9, 45323ff5 (CLO D13/D22: id + created_at only; output hash prefix, class, month; never an id, email or name; fail-closed classes). For an unmatched hash, check git-data erasure-failure rows; on a gap, record an Art. 17 finding and plan Issue D.
- [ ] 1.2 Read PA-36 (g)(3) and its markers; decide open/closed (with PR #8442).
- [ ] 1.3 Read Privacy Policy / GDPR Policy retention and erasure bullets; decide whether they cover the store copy.
- [ ] 1.4 Read 11-18 12:47:47-12:59:19 web-2 rows for 511fee92; decide whether a user message was dropped.
- [ ] 1.5 Read web-2's deployed image at 2026-11-08 against PR #11304.
- [ ] 1.6 Cite M1-M7 from the plan; re-run only a query whose SQL is gone and whose quoted number could have changed.
- [ ] 1.7 File Issues A, B, C (and D if found) with `Ref #13173`; AC7 regex on each body first; `gh issue edit 12986 --add-blocked-by <B>`.

## Phase 2 — In-place corrections

- [ ] 2.1 Register markers (PA-1 (d)/(e)/(g), PA-2 (d)/(e)/(g), PA-2 replication row, PA-8 (e), PA-36 Status, PA-36 (g) opening, (13)/(17) if needed, vendor Hetzner row incl. its 2026-09-15 marker, the L64/L84 (g)(14) cross-reference, PA-28, PA-30); clause E in full once at PA-1 (e). Re-run the status-flip sweep grep from the plan's Sharp Edges first.
- [ ] 2.2 Compliance-posture markers (Hetzner DPA row, TS-1/T-1 rows), `last_updated`, dated comment line.
- [ ] 2.3 breach-register and two LIA "unconfirmed" Updated markers (backticks kept); breach-register §Excluded records 8189 row marker ("the git-data store holds no repository").
- [ ] 2.4 Post-mortem indented line under "No external users." (wording per 1.4; since D36 a dated "Verified 2026-12-02 (#13173)" note: 511fee92 is an owner-controlled alias and the sentence stands).
- [ ] 2.5 DPD "single user-serving host" sentence host-count-agnostic: canonical + mirror + Last Updated lockstep + SHA re-pin.
- [ ] 2.6 Waiver for the new audit in BOTH copies lint check (d) compares: the `NOT_TRANSCRIBED` array in `scripts/lint-legal-registers.sh` and a new row in breach-register `## Excluded records`, plus the dated count restatement (thirty → thirty-one, from the live count); or a breach-register index row instead if 1.4 found a dropped message.
- [ ] 2.7 `model.c4` three description edits; `bash scripts/regenerate-c4-model.sh`; ADR-239 dated addendum.

## Phase 3 — Re-evaluation record

- [ ] 3.1 One `soleur:legal:clo` spawn: confirm classes and branches, draft DPD sentence, finalise markers, write `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` with `status: DRAFT — pending ship Counsel-Review CLO attestation`.

## Phase 4 — Conditional public retention bullets

- [ ] 4.1 Only if 1.2/1.3 require: Privacy Policy + GDPR Policy retention/erasure bullets, mirrors, Last Updated, SHA re-pins; otherwise the audit records why not.

## Phase 5 — Runbook and follow-through

- [ ] 5.1 Gaplessness runbook: release the legal hold, legal post-`ga-overlay` sweep step and count note, standing per-dispatch condition; pointer in `web-host-replace.md`.
- [ ] 5.2 #12910 correction comment (AC7 regex first); confirm #12986 blocked-by B.

## Verification

- [ ] AC1-AC12 from the plan (merge-base diffs; lint, C4 and legal-doc tests green; technical-ruling gate `--branch` PASS).
