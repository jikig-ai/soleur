---
title: "CLA pull_request_target workflows refused at startup 2026-12-03"
date: 2026-12-04
incident_pr: 13446
incident_window: "2026-12-03T07:54:05Z → 2026-12-03T10:00:22Z"
recovery_at: "2026-12-03T10:00:22Z"
suspected_change: "GitHub platform change (2026-12-02): pull_request_target blocked by default on public repos with no Actions event policy"
brand_survival_threshold: aggregate pattern
status: resolved
triggers:
  - pull_request_target startup_failure
art_33_triggered: false
art_34_triggered: false
art_33_deadline: "n/a — availability outage of the contributor merge path; no personal data was exposed"
---

## Actor key

- `agent` — Claude Code did this autonomously (no operator ack required).
- `agent-with-ack` — Claude Code did this AFTER operator confirmed via menu option per `hr-menu-option-ack-not-prod-write-auth`.
- `human` — Operator did this directly.
- `platform` — GitHub did this; no Soleur actor was involved.

# Incident Overview

For about two hours on 2026-12-03, GitHub refused every start of the two `pull_request_target` workflows that back the required `cla-check` and `cla-evidence` checks, so no PR could merge. Nothing alerted; the operator noticed the blocked merges.

## Status

resolved — one of `resolved` / `unresolved but ended` / `ongoing`. Mirrors the `status:` frontmatter above; do not introduce a second source of truth.

## Symptom

`cla.yml` and `cla-evidence.yml` runs ended in `startup_failure` with no jobs. The third `pull_request_target` workflow, `dev-ledger-reconcile.yml`, had 2 refused starts on 2026-12-02 (the last at 23:46:35Z) and none inside the window. The run annotation (run 47079195740) read: "GitHub restricts `pull_request_target` on public repositories by default. To allow the event trigger, configure an Actions policy." A refused start creates no check run, so the required CLA checks stayed absent on every PR and the merge button stayed blocked.

## Incident Timeline

- **Start time (detected):** 2026-12-03T07:54:05Z (first refused `cla-evidence.yml` run; `cla.yml` followed at 07:54:06Z)
- **End time (recovered):** 2026-12-03T10:00:22Z (policy 20687 created)
- **Duration (MTTR):** 2h6m

| Actor | Time (UTC) | Action |
|---|---|---|
| platform | 2026-12-02 | GitHub starts blocking `pull_request_target` on public repos that have no Actions event policy (date from the 2026-12-03 learning linked below). |
| platform | 2026-12-02T23:46:35Z | Last of 2 refused `dev-ledger-reconcile.yml` starts that day. |
| platform | 2026-12-03T07:54:05Z | First refused CLA start. Each CLA workflow has 51 refused runs on 2026-12-03. |
| human | 2026-12-03T09:49:40Z | Operator files #13445 after merges stall. |
| platform | 2026-12-03T10:00:17Z | Last refused CLA starts (runs 47081670491, 47081667474), queued before the policy landed. |
| agent-with-ack | 2026-12-03T10:00:22Z | Repository Actions event policy 20687 (CLA pair) created; 20709 (`dev-ledger-reconcile.yml`) follows. |
| agent | 2026-12-04T06:37:54Z | PR #13446 merges: the policies are codified in `scripts/actions-event-policy-canonical.json` with a required static guard. |
| agent | 2026-12-04 | PR #13526 (open when this was written) replaces the never-working live policy probe with a CLA run-outcome check; it closes the detection gap (#13457) once merged. |

## Participants and Systems Involved

Operator (single founder); Claude Code; GitHub Actions (`cla.yml`, `cla-evidence.yml`, `dev-ledger-reconcile.yml`); the repository Actions event policy API.

## Detection (+ MTTD)

- **How detected:** manual — the operator saw blocked merges. No monitor fired: the drift job's twice-daily live policy probe returned HTTP 403 on every run (its GitHub App token held Administration read, the GET needs write), so it could not have seen the missing policy.
- **MTTD (mean time to detect):** Unknown (external/manual report). The operator's issue was filed 1h55m after the first refused start.

## Triggered by

provider — a GitHub platform default change.

## Root-cause hypothesis (triage)

| Hypothesis | Supporting evidence | Disconfirming evidence | Status |
|---|---|---|---|
| GitHub's new default block on `pull_request_target` for repos with no Actions event policy | Run annotation names the default block; `GET repos/jikig-ai/soleur/actions/policies` returned `total_count: 0`; starts resumed as soon as policy 20687 existed | Not disconfirming, but unexplained: both CLA workflows also had refused starts on 2026-11-09 (33 each) and 2026-11-16 (3 each), and `dev-ledger-reconcile.yml` on both days. Their annotations are not readable through the API, so whether they share this cause is unknown | confirmed for this window |
| A workflow-file change on `main` broke the CLA workflows | — | Both CLA workflows were refused within one second of each other; `dev-ledger-reconcile.yml`, also untouched, was refused the day before; no CLA workflow edit in the window | rejected |

## Resolution

Two repository Actions event policies were created (20687 for the CLA pair, 20709 for `dev-ledger-reconcile.yml`), each one `restrict_action_events` rule scoped by `conditions.workflow_path`. PR #13446 codified them with `scripts/apply-actions-event-policy.sh` and the required guard `scripts/lint-actions-event-policy.py`. PRs whose CLA starts were refused during the window still show absent checks; recovering them is the runbook in `infra/github/README.md#cla-startup-failure-recovery` (it matched #13438, #13428 and #12833).

## Recovery verification

No refused CLA start after 2026-12-03T10:00:17Z. A read-only run of `scripts/cla-startup-failure-check.sh` at 2026-12-04T11:47:13Z reported `drift` for exactly the 4 in-window refusals per workflow in its 26h window, newest at 10:00:17Z, and a second run at 2026-12-04T12:30:07Z reported `clean` (rc 0). Both runs used the script from the PR #13526 branch; it is not on `main` until that PR merges.

---

# Incident Post-Mortem Analysis

## Root Cause(s) — 5-Whys

1. Why could no PR merge? The required `cla-check` and `cla-evidence` checks never appeared.
2. Why did they not appear? Their workflows were refused at startup, and a refused start creates no check run.
3. Why were they refused? GitHub began blocking `pull_request_target` on public repos with no Actions event policy, and the repo had none.
4. Why was there no policy? The trigger had always run without one; the platform change was not tracked, and the Terraform provider has no Actions-policy resource.
5. Why did nothing alert? The only check aimed at this surface (the drift job's live policy probe) needed an Administration-write token and 403'd on every run, and nothing watched CLA run outcomes.

## Versions of Components

- **Version(s) that triggered the outage:** GitHub platform default change, 2026-12-02 (no repo commit)
- **Version(s) that restored the service:** live policies 20687 / 20709 at 2026-12-03T10:00Z; codified in PR #13446

## Impact details

### Services Impacted

The contributor merge path on jikig-ai/soleur (CLA checks) and `dev-ledger-reconcile.yml`. No product service, data store or user-facing app was affected.

### Customer Impact (by role)

- Prospect: none
- Authenticated app user: none
- Legal-document signer: CLA signers could not get a CLA check on their PR during the window; PRs opened then need a re-run
- Admin via Access: none
- Billing customer: none
- OAuth installation owner: none

### Revenue Impact

Unknown / N/A

### Team Impact

All merges to `main` paused for about two hours; three PRs still carry absent CLA checks until re-run.

## Lessons Learned

### Where we got lucky

The block hit during working hours and the operator noticed quickly; the window was short enough that few external PRs were opened.

### What went well

The run annotation named the cause directly, and the scoped policy fix was a single API write. The fix was codified with a required guard the next morning.

### What went wrong

No monitor watched CLA run outcomes, and the one probe aimed at the policy surface had never worked (403 on every run). Nothing read CLA run outcomes before this incident either, so the earlier refused starts on 2026-11-09 and 2026-11-16 were outside every check's view. A single policy turned out to lift GitHub's default block repo-wide, so the guard, not the policy scope, is the real control.

## Action Items & Follow-ups

| Issue | Action | Status |
|---|---|---|
| #13457 | Detect CLA `startup_failure` with a `GITHUB_TOKEN` run-outcome check (to be closed by PR #13526) | open |
| #13480 | Migrate `cla`, `cla-evidence` and `dev-ledger-reconcile` off `pull_request_target` | open |
| #13550 | Extend the check to failure, queued-then-cancelled and action_required run states | open |
| #13528 | Watch `dev-ledger-reconcile` `pull_request_target` runs for `startup_failure` | open |
| #13538 | Per-leg liveness for the shared drift Sentry monitor | open |
