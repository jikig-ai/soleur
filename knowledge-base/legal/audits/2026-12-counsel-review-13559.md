---
title: "Counsel review audit — #13559 (Sentry refused the DSAR workspace-source paging rule; empty trigger group fix): compliance-posture #13366 row note, DSAR failed-job runbook resolve step, Art. 12(3) and Art. 33/34 assessment of the detection gap"
type: counsel-review
date: 2026-12-06
issue: 13559
pr: 13561
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-06
signed_off_by: "CLO agent function run via subagent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto)"
disposition: "DISCHARGED for the merge of PR #13561, with one in-PR condition (C1: the compliance-posture note's window end is aligned to the instrument on #13601, the live rule's dateCreated). Not external counsel. No user-facing legal document changes (zero diff under docs/legal/, plugins/soleur/docs/pages/legal/ and apps/web-platform/lib/legal/), so no legal-doc-shas re-pin and no TC_VERSION bump. The detection gap is a monitoring gap, not a personal data breach; no Art. 12(3) deadline has lapsed, and the earliest one (2027-01-04) is tracked on #13601."
in_pr_conditions:
  - "C1 — knowledge-base/legal/compliance-posture.md, #13366 row, 2026-12-04 (#13559) note: replace 'from 2026-12-04T14:57Z until the rule is read back live no page' with 'from 2026-12-04T14:57Z until the live rule's `dateCreated` no page'. Reason: #13601 counts jobs up to the rule's dateCreated; the note's window must be the window the count measures, and a page can fire between dateCreated and the read-back."
non_blocking:
  - "N1 — The runbook's 'an archived issue pages no later requester' is exact for a plain archive; an archive-until-escalating issue can page again on escalation. The instruction errs in the safe direction (resolve, never archive) and needs no change."
  - "N2 — The workspace-source event carries the tags host and failure_class only, not pin_fault, so a host-key mismatch met only on the DSAR export path was not routed to git-data-host-key-pin-fault during the gap. The same fault on the replication path is tagged pin_fault (git-data-pin-fault.ts, git-data-replication.ts) and routed to that rule, which is one of the 37 legacy rules that still pages (#13563). Recorded for the breach-triage reader, not a condition."
  - "N3 — The paging rule now relies on Sentry treating an empty trigger group as always-triggered. That behaviour is in Sentry's code and tests, not in its public API docs (plan, User-Brand Impact, CPO condition 4). A silent change of meaning would not be detected without a synthetic event; the count on #13601 and the subject-facing failure email are independent of the rule."
re_evaluation_triggers: "1. A non-zero count on #13601 (the operator's action-required issue then lists each Art. 12(3) deadline; any request that cannot be answered by created_at + 1 month needs an Art. 12(3) extension notice sent inside the first month) OR 2. #13601 not counted by 2026-12-28 (one week before the earliest deadline, 2027-01-04) OR 3. Evidence that a workspace-source failure in the gap was a host-key mismatch or other sign of interception (route to recommended-tools.md#breach-notice-triage) OR 4. Any of the 13 Art. 17 legacy rules in #13563 found disabled, drifted or refusing repair OR 5. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel)"
---

# Counsel review audit — #13559 (DSAR workspace-source paging rule)

v1 internal counsel-review attestation under the ship Phase 5.5 gate (`brand_survival_threshold: single-user incident`). Authority: CLO agent function (Soleur-as-tenant-zero v1); operator veto retained; external counsel reserved for the frontmatter re-evaluation triggers. Output is draft material, not legal advice.

**Method.** The two legal-adjacent edits in PR `#13561` (verified against worktree `HEAD` `e2ff545056`) were checked against the implementing Terraform block and the emitting code by resource, function and constant name, never by line number: `apps/web-platform/infra/sentry/issue-alerts.tf` (`sentry_alert.dsar_workspace_source_unavailable`, `sentry_alert.git_data_host_key_pin_fault`), `apps/web-platform/server/dsar-workspace-source.ts` (`UNAVAILABLE_OP`, the `reportSilentFallback` tags), `apps/web-platform/server/notifications.ts` (the `workspace_source_unavailable` email), `knowledge-base/engineering/operations/runbooks/sentry-issue-read.md` (`SENTRY_ISSUE_RO_TOKEN`, `SENTRY_ISSUE_RW_TOKEN`, the `jikigai-eu.sentry.io` host), `scripts/sentry-issue.sh`, `.github/workflows/apply-sentry-infra.yml` (push-to-main on the `infra/sentry/` tree), the plan's `## User-Brand Impact` section, and issues `#13559`, `#13601` and `#13563` (states verified OPEN with `gh issue view` on 2026-12-06). The apply run that refused the rule was triggered by merge commit `8301f2a57f` (PR `#13387`, which introduced the rule and the op). `bash scripts/lint-legal-registers.sh` passes (11 assertions, 0 failed).

## Data-flow table (code-verified baseline for all conclusions below)

| Surface | What happens | What reaches the operator | What reaches the subject | What is public |
|---|---|---|---|---|
| DSAR export cannot read the workspace source (`dsar-workspace-source.ts`) | No archive is built; the job fails with `failure_reason = 'workspace_source_unavailable'` in `dsar_export_jobs` | One Sentry event, op `dsar-workspace-source-unavailable`, tags `host` and `failure_class` (no path, no content) | The `workspace_source_unavailable` email from `notifications.ts`: request again later, else write to `legal@jikigai.com`. Sent by the app, independent of Sentry | Nothing |
| Paging rule, 2026-12-04T14:57Z to the live rule's `dateCreated` | The rule did not exist: Sentry refused its trigger set at create (HTTP 400, apply run 47359405259) | No page from this rule. Sentry's built-in high-priority workflow was not measured | Unchanged (email above) | Nothing |
| Paging rule after `#13561` merges and `apply-sentry-infra.yml` applies it | `trigger_conditions = []` fires on every event; the action filter `tagged_event op eq dsar-workspace-source-unavailable` selects; `frequency_minutes = 48` throttles per issue; email to `issue_owners`, fallthrough `ActiveMembers`. Fires only while the issue is unresolved or regresses from resolved | At most one email per issue per 48 minutes; one email can cover several subjects | Unchanged | Nothing |
| Gap measurement (`#13601`) | Operator counts `dsar_export_jobs` rows with that failure reason between 2026-12-04T14:57Z and the rule's `dateCreated`, locally through Doppler-scoped access | Job ids stay in the operator's terminal and are re-enqueued from there | Re-enqueued export | The count only; never job ids, never a subject |

## Legal analysis (derived from the data-flow table)

1. **What the gap is.** A loss of the operator's detection signal for one failure class of the Art. 15/20 self-serve export. The export failed closed (no partial archive), and the subject was told in-band that it failed. No personal data was disclosed, altered or lost because of the missing rule.
2. **Art. 12(3) (one-month response).** The clock runs from receipt of each request. The failure email does not answer the request and asking the subject to request again does not restart the clock, so each failed request in the window stays owed from its original `created_at`. The window opened on 2026-12-04; the earliest deadline is 2027-01-04 and none has lapsed on the date of this review. The obligation is protected by the count on `#13601` (taken from `dsar_export_jobs`, not from pages, which is correct because one page can cover several subjects) and, for a non-zero count, an operator-assigned `action-required` issue listing each deadline by count. Where an affected request cannot be answered in the month, Art. 12(3) allows an extension of two further months only with notice to the subject, with reasons, inside the first month (re-evaluation trigger 1).
3. **Art. 33/34 (breach notification).** The missing rule is not a personal data breach under Art. 4(12) and starts no 72-hour clock. An unavailable store is an availability event to be judged on its own facts, not by this record; a non-transient `failure_class` (host-key mismatch, unauthorized) met during the gap is the one case that could indicate a security incident, and it would go to `knowledge-base/legal/recommended-tools.md#breach-notice-triage` (re-evaluation trigger 3; see N2 for how that signal is routed).
4. **Public-repo discipline.** Both edits and `#13601` post only a count. No job id or subject is named in this PR, in this audit, or in the issues read.

## Per-artifact verification

| Artifact | Claims checked | Checked against | Verdict |
|---|---|---|---|
| `knowledge-base/legal/compliance-posture.md`, `#13366` row, `2026-12-04 (#13559)` note | Merge-conditioned ("effective on the merge of PR #13561"); rule never created; HTTP 400 at create, apply run 47359405259; window start 2026-12-04T14:57Z; built-in workflow not measured; one page can cover several subjects; affected requests listed from `dsar_export_jobs` (`failure_reason = 'workspace_source_unavailable'`); count posted on `#13601`, job ids never on a public issue; Art. 12(3) `action-required` issue for a non-zero count; close condition unchanged | `issue-alerts.tf`, `dsar-workspace-source.ts`, `#13559`, `#13601`, `#13561` body, merge commit `8301f2a57f` | **TRUE, with C1.** The window end "until the rule is read back live" is wider than the instrument on `#13601`, which ends at the live rule's `dateCreated` |
| `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md`, `workspace_source_unavailable` row | Resolve, never archive; read-only GET of issues by `op` with `SENTRY_ISSUE_RO_TOKEN`; resolve PUT with `SENTRY_ISSUE_RW_TOKEN`, flagged as a production write needing the go; confirm outcome in `dsar_export_jobs`, not by waiting for a page; rule live once `apply-sentry-infra.yml` applies it after `#13561` merges; one page per issue per 48 minutes | `issue-alerts.tf` (`frequency_minutes = 48`, `trigger_conditions = []`), `sentry-issue-read.md`, `scripts/sentry-issue.sh`, `apply-sentry-infra.yml` | **TRUE** (see N1) |
| `apps/web-platform/infra/sentry/issue-alerts.tf`, `dsar_workspace_source_unavailable` | Only `trigger_conditions` changes to `[]`; action filter, action and throttle unchanged | `git diff origin/main...HEAD` | **TRUE** (see N3) |
| Untouched legal instruments | Zero diff under `docs/legal/`, `plugins/soleur/docs/pages/legal/`, `apps/web-platform/lib/legal/` | `git diff --name-only origin/main...HEAD` | **TRUE** — no SHA re-pin, no `TC_VERSION` bump |

## Decision record

**Decision:** **DISCHARGED** for the merge of PR `#13561`, with one in-PR condition, C1 (frontmatter `in_pr_conditions`). Both records describe the rule, its timing and what is posted publicly accurately, apart from the window end corrected by C1. The detection gap affects no Art. 12(3) deadline yet and is not an Art. 33/34 event; the residual obligation is the count on `#13601`, due well before 2027-01-04.

## External counsel re-review triggers

Re-evaluation triggers 1 to 4 re-open this review internally. Trigger 5 (first arms-length account, EEA-out, regulated industry) escalates to external counsel.
