---
title: "chore(infra): record the soleur-bastion birth (AC9, expense ledger)"
type: chore
date: 2026-11-28
slug: chore-bastion-birth-bookkeeping
branch: feat-one-shot-12866-bastion-birth-bookkeeping
issue: 12866
lane: cross-domain
brand_survival_threshold: none
---

# chore(infra): record the soleur-bastion birth (AC9, expense ledger)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

Deepened 2026-11-28, kept at MINIMAL. AC1 to AC5 were measured on the committed tree. Review (546885e658) changed some of the replacement texts below; the committed files are authoritative.
The broad agent fan-out was not run for a five-file text change; the CFO and CTO rulings are the independent reads.

## Overview

`soleur-bastion` was born and verified ready on 2026-11-28. The records still say it is unborn and unbilled.
This change corrects the records. No infrastructure, workflow or code changes. The PR body says
`Ref #12866`, never a closing keyword: #12866 stays open while #12879 is open.

## Research Insights

- **Premise Validation.** #12866 and #12879 are OPEN (`gh issue view`). Runs 46194582583 (head `71cbf50efa`) and
  46196464336 (head `852b086502`) both concluded `success`. The evidence values come from the lead's log read and match the #12866 comments of 2026-11-28.
- **Price basis agrees.** ADR-327 addendum 2026-11-18 says EUR 5.99 per month, the runbook says the same, the owner's
  go accepted EUR 5.99, and the ledger is 5.49 + 0.50 = 5.99. In USD: 5.93 + 0.54 = 6.47 (5.99 × 1.08 = 6.469).
  The amounts do not change.
- **The expiry checker is already red.** On the unmodified tree `scripts/expenses-verify-by-check.sh` prints
  `candidates=35 parsed_ok=35 expired=30 anomalies=0` and exits 1, all pre-existing and none a bastion row. The check
  here is "same counts, no bastion row in EXPIRED", not exit 0. Its test suite passes 11/11.
- **Precedent for the date.** The CPX22 registry row (`active | 2026-08-10`) carries its start date in that column.
- **Property List.** (P1) The archived plan's AC9 states what happened and where the proof is. (P2) The ledger, and the
  cost model derived from it, count the bastion. (P3) No live doc outside #13111's reach denies the host exists.
- **Cut List.** ADR-327 birth addendum (the dated record is still true; no decision is made). C4 edit (collides with
  #13111). Re-deriving the cost-model Totals, break-even and margin sections (next monthly review).

### Other live mentions of the bastion's state (grep outside `archive/`)

| Place | Action |
|---|---|
| `runbooks/bastion-host.md`, "State in 2a: declared, not born" | correct here |
| `scripts/encryption-posture-ledger.json`, `bastion.baked_credentials_on_host` `live_verification` | correct here |
| `finance/cost-model.md`, Product COGS | add two lines here |
| `diagrams/model.c4` bastion description and generated `model.likec4.json` | leave; carried by #13111 (it edits the same line and regenerates the JSON) |
| ADR-327 addenda 2026-11-18 and 2026-11-20 | leave; dated, never say "unborn", "Until 2b merges" is still true |
| Learnings naming #12866; the ledger's Hetzner limits table (measured 2026-07-26) | leave; dated records |
| `web-host-bound-state-census.md`, `infra-credential-tiers-8209.md`, cve-exposure host-state test | leave; none states the birth status falsely |
| runbook "Replace route ... does not exist yet" | leave; true until #12879 |

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing; no user-facing artifact reads these files. The owner would read a wrong burn figure or a runbook denying a live host.
- **If this leaks, the user's data / workflow / money is exposed via:** no new exposure. The fingerprint is of a public host key, and the private IP is already in the repo.
- **Brand-survival threshold:** none
- **Threshold decision (challengeable):** docs and ledger text only, with no runtime reader.

threshold: none, reason: every touched path is a record; the one JSON file is read only by a CI lint that this change re-runs.

## Observability

One edited file (`scripts/encryption-posture-ledger.json`) is not markdown; nothing here runs in production.

```yaml
liveness_signal:
  what: "CI lint of the posture ledger (ci.yml, lint-encryption-posture.py)"
  cadence: "per PR"
  alert_target: "red CI check"
  configured_in: ".github/workflows/ci.yml"
error_reporting:
  destination: "CI job log"
  fail_loud: "the lint exits non-zero and names the failing row"
failure_modes:
  - mode: "live_verification no longer matches the available/unavailable shape"
    detection: "lint-encryption-posture.py"
    alert_route: "red CI check on the PR"
logs:
  where: "GitHub Actions run log"
  retention: "GitHub default"
discoverability_test:
  command: grep -c "born 2026-11-28 (bastion-host-create run 46196464336)" scripts/encryption-posture-ledger.json
  expected_output: "1"
```

## Files to Edit

Five tracked files; the first two are the task, the other three are the ruled minimum that stops live records being false.

1. `knowledge-base/project/plans/archive/20261119-111207-2026-11-17-feat-dedicated-bastion-host-gated-routes-plan.md`.
   Change `- [ ] AC9.` to `- [x] AC9.`, leave the existing AC9 sentences unchanged (including "#12866 closes when the
   birth reads ready and #12879 has merged"), and append inside the same list item:

   ```text
     **Done 2026-11-28.** Rehearsal: run 46194582583 (`plan_only=true`, commit `71cbf50efa`), plan 5 to add, 0 to
     change, 0 to destroy, `bastion_host_birth_gate` PASS, stopped before any apply. Birth: run 46196464336
     (`plan_only=false`, commit `852b086502`), apply 5 added, 0 changed, 0 destroyed; the trail reads
     `fresh_boot_ready` for `soleur-bastion`, `verdict=ready`. Host key fingerprint
     `SHA256:13Vgres8zzS7Zo0Kcz+m+ZUUlFBjFKAZWYDsGrpbwhU`, private IP 10.0.1.70. The ledger rows flipped to
     `active` in PR #13140. #12866 stays open: #12879 has not merged.
   ```

2. `knowledge-base/operations/expenses.md`. Frontmatter `last_updated: 2026-11-28`. Amounts and both
   `<!-- estimate verify_by=2027-01-15 ... -->` markers stay byte-identical. In both bastion rows,
   `| approved-not-billing | - |` becomes `| active | 2026-11-28 |`. Prose:
   - CX23 row: replace from `**PHANTOM until provision:**` through `**Billing begins at provision.**` with

     ```text
     **BORN 2026-11-28, billing since (was PHANTOM):** created by the reviewer-gated `bastion-host-create` dispatch, run 46196464336 (commit 852b086502, apply 5 added, verdict=ready); the owner's typed go on that dispatch accepted EUR 5.99/mo for this row plus the IPv4 row below (ADR-327 addendum 2026-11-18; the ADR's original EUR 4–5 estimate was low).
     ```

   - IPv4 row: replace `**PHANTOM until provision** — an IPv4 cannot exist without its host (row above).` with

     ```text
     **Billing since 2026-11-28 (was PHANTOM)**, created with its host (row above, run 46196464336).
     ```

3. `knowledge-base/finance/cost-model.md` (CFO). Frontmatter `last_updated: 2026-11-28`; `last_reviewed` unchanged. After the `Hetzner Primary IPv4 (inngest)` row add:

   ```text
   | Hetzner CX23 (bastion) | 5.93 [expenses.md@2026-11-28] | `expenses.md` (ADR-327, #12866; catalog estimate) |
   | Hetzner Primary IPv4 (bastion) | 0.54 [expenses.md@2026-11-28] | `expenses.md` (#12866; catalog estimate) |
   ```

   Subtotal row becomes `| **Subtotal Product COGS** | **367.04 [expenses.md@2026-11-28]** | |`. After the
   `**2026-11-16 Better Stack correction.**` blockquote, a blank line, then:

   ```text
   > **2026-11-28 bastion (#12866).** Line-and-anchor update: COGS **360.57 → 367.04** (+1.79%), all-in
   > floor **≥1,300.42 → ≥1,306.89**. Counts unchanged: COGS 8 at $49 and $48; all-in 27 at $49, 28 at $48.
   > After the pending Responder cut: 333.04 (7 at both) and ≥1,272.89 (26 / 27). Earlier notes'
   > projections exclude this +6.47. The retired 0.62 Inngest line remains; Totals and the sections below
   > keep their prior basis until the next monthly review.
   ```

4. `knowledge-base/engineering/operations/runbooks/bastion-host.md` (CTO). Replace the whole `- **State in 2a:** ...` line with:
   `- **State:** born 2026-11-28 (run 46196464336, verdict=ready). Never dispatch a second birth.`

5. `scripts/encryption-posture-ledger.json` (CTO). Store `bastion.baked_credentials_on_host`, `live_verification` becomes:
   `unavailable:no inbound path to the bastion in step 2a (sshd masked, zero-rule Hetzner firewall); born 2026-11-28 (bastion-host-create run 46196464336), which opened no inbound path`

## Files to Create

None beyond this plan and its spec directory.

## Open Code-Review Overlap

None (checked against open `code-review` issues, 2026-11-28).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Tick AC9 in knowledge-base/project/plans/archive/... with evidence" | File 1 | mapped |
| 2 | "flip rows ... from approved-not-billing to active, date 2026-11-28, correct the PHANTOM prose, bump last_updated, keep the verify_by estimate markers; run scripts/expenses-verify-by-check.sh (and its test)" | File 2, AC3, AC4 | mapped |
| 3 | "Comment on #12866 (post-merge, done by the lead) that it stays open until #12879 lands." | AC7 | mapped |
| 4 | "Decide whether this PR adds bastion lines/re-derives subtotals, or leaves it, and why." | File 3 | mapped |
| 5 | "any OTHER live document that still says the bastion is unborn / not billing ... Keep it minimal." | mentions table, Files 4 and 5, AC8 | mapped |
| 6 | "the price basis ... cross-check ADR-327" | Research Insights | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Files 1 and 2 | asks 1–2 | asked |
| File 3 | ask 4 | asked |
| Files 4 and 5 | ask 5: "State which need a factual correction" | asked |

### Split Assessment

- Subsystems touched: 2 — `knowledge-base`, `scripts`
- Planned files: 5 | Estimated changed lines: 30
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge

- [x] AC1. `grep -c '^- \[ \] AC' <archived plan>` prints 0, and the AC9 item carries both run IDs, both commits, the
  fingerprint, the IP and the sentence that #12866 closes when the birth reads ready and #12879 has merged.
- [x] AC2. `grep -cE '^\| Hetzner (CX23|Primary IPv4) \(bastion\) \|.*\| active \| 2026-11-28 \|' knowledge-base/operations/expenses.md`
  prints 2, and neither row matches `PHANTOM until provision`, `Excluded from current burn` or `Billing begins`.
- [x] AC3. `bash scripts/expenses-verify-by-check.sh` prints `candidates=35 parsed_ok=35 expired=30 anomalies=0` and
  no `(bastion)` line. It exits 1, as on main (30 older rows). The counts assume a 2026-11-28 run; on or after
  2026-12-01 (UTC) the 2026-11-30 marker also expires, so compare against main on the same day.
- [x] AC4. `bash scripts/expenses-verify-by-check.test.sh` reports 11/11 passed.
- [x] AC5. `python3 scripts/lint-encryption-posture.py` reports PASS, and
  `awk '/^### Product COGS/{f=1} /Subtotal Product COGS/{f=0} f' knowledge-base/finance/cost-model.md | awk -F'|' '$3 ~ /^ [0-9]/{split($3,a," "); s+=a[1]; n++} END{print n, s}'`
  prints `24 367.04` (main prints `22 360.57`).
- [x] AC6. The diff outside `plans/2026-11-28-*` and the branch's `specs/` directory touches only the five files above.
- [x] AC6b. The PR body says `Ref #12866` and has no closing keyword for it (set and checked at ship).

### Post-merge (done by the lead, no operator step)

- [ ] AC7. A comment on #12866 says the record is in, and that the issue stays open until #12879 lands.
- [ ] AC8. An unchecked item commented on #12879 (not on #13111, which is another session's PR) carries what #13111 must
  pick up: (a) in `model.c4` replace `DECLARED, NOT YET BORN: ... Once born it has no role:` with
  `BORN 2026-11-28 (bastion-host-create run 46196464336, fresh_boot_ready). It has no role:` and regenerate
  `model.likec4.json`; (b) keep the new runbook `State` line and the HALT section's post-birth paragraph when merging main;
  (c) drop "the birth is gated on #12942" from #13111's runbook section and ADR-327 addendum, since the birth is done.
  If #13111 is abandoned, #12866, still open, takes the C4 text.

## Domain Review

**Domains relevant:** Finance, Engineering

### Finance

**Status:** reviewed
**Assessment:** CFO, 2026-11-28: add two COGS lines and move the subtotal (a subtotal that does not sum, or omitted
active spend, is false; #8285 was a 0.2% overstatement, this is a 1.8% understatement). COGS, flat-rate. No break-even
count changes. Totals wait for the monthly review. Out of scope: workspaces-luks (1.24, active) has no COGS line.
Watch: when web-2's rows (+22.83) bill, COGS reaches 9 users at $48 and needs a full re-derivation.

### Engineering

**Status:** reviewed
**Assessment:** CTO, 2026-11-28: correct the runbook and the posture ledger here, carry the C4 text on #13111, leave ADR-327.
Delivery change at review: the ruling's comment on #13111 is posted on #12879 only, because one-shot does not comment on another session's PR; what it carries is unchanged.

Product: not relevant (no UI surface in the file list).

## Test Scenarios

- Given the edited ledger, when the expiry checker runs, then its counts equal main's and no bastion row is listed.
- Given the edited posture ledger, when its lint runs, then it passes.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold fails `deepen-plan` Phase 4.6.
- Do not read the checker's exit 1 as a regression, and do not clear the 30 older markers here.
- Edit the ledger rows by exact string: each is one long table line, and a `|` in the prose breaks the row.
- #13111 may merge first. Then rebase onto it, and fold the C4 text in here only if it still says NOT YET BORN.
