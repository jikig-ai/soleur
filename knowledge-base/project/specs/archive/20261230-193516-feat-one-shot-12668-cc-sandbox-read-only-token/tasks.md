---
lane: cross-domain
issue: 12668
plan: knowledge-base/project/plans/archive/20261230-193516-2026-12-30-fix-cc-sandbox-read-only-github-token-plan.md
---

# Tasks: read-only GitHub token for the web conversation's command line

Write the failing tests first in every phase. The plan holds the detail; rulings are in `decision-challenges.md`.

## 0. Measure before coding

- [x] 0.1 Write `apps/web-platform/scripts/spike/probe-readonly-installation-token.ts`.
- [x] 0.2 Run it with the plan's command (production customer App; disposable repositories of our own) and save the output to `phase0-probe.md` in this directory.
- [x] 0.3 Return to the CTO if an installation lacks a key, a read fails, or a write is not refused.

## 1. The shell's token

- [x] 1.1 Permission check on GitHub's reply in `generateInstallationToken`, before the cache write; revoke, report, throw.
- [x] 1.2 `expectRepository` option, part of the cache key.
- [x] 1.3 `mintStatus` and `mintReason` on mint errors, never `status`.
- [x] 1.4 `CC_SANDBOX_TOKEN_PERMISSIONS` and the read-only, one-repository mint in `cc-dispatcher.ts`; no retry on failure.
- [x] 1.5 `mint-gh-token` mirror: null first, status and reason as tags.
- [x] 1.6 Exclude `github` and `GITHUB_TOKEN` for both runners; unconditional delete on the cc runner.

## 2. The server's own git

- [x] 2.1 `gitWithInstallationAuth`: read by default, write only for `push`; same map in `workspace.ts`.
- [x] 2.2 Update the push-site census and the residual rows.

## 3. The approved push

Part A, always:

- [x] 3.1 Bind the named branch's commit in the approval gate; refuse `main`, `master` and invalid names before a card.
- [x] 3.2 `PushBranchRefError` in `gate-flow.ts`, with a text the agent can act on for a missing branch.
- [x] 3.3 Tool description, `canonical.ts` comment, held-files line.
- [x] 3.4 Do not register the tool when the installation does not own the repository.
- [x] 3.5 One prompt line per reason when the tool is missing; none suggests Disconnect without naming the loss.

Part B, one separate commit, only when row P3 in `decision-challenges.md` quotes the owner's acceptance:

- [ ] 3.6 Remove the web-access condition from the registrar, the Settings route and the held line. Not built: P3 has no owner acceptance; #15001 carries it.
- [ ] 3.7 Record the controller decision in ADR-309 with the CLO's text. Without the acceptance: open a follow-up PR instead. Follows #15001.

## 4. Text

- [x] 4.1 New module `server/cc-github-shell-text.ts` with the directive and the CPO's messages.
- [x] 4.2 Push addendum, auth-status sentence, failure directive, routine directive, "restores read-only `gh`", broker text.
- [x] 4.3 Product text: `PUSH_DISCLOSURE`, Connected Services intro, routines and tour.
- [x] 4.4 Pending approval, expired token and "not on GitHub yet" texts.
- [x] 4.5 One prompt test per session kind.

## 5. Visibility

- [x] 5.1 `server/bash-github-refusal.ts` and its debounced event.
- [x] 5.2 Two Sentry rules, their contract test, `alert-reference.json` and the README count.
- [x] 5.3 `scripts/followthroughs/readonly-shell-token-12668.sh`; raise `BASELINE_DECLARED_PROBES`.

## 6. Records

- [x] 6.1 File the deferred issues, including the breach-register determination, the push card and the 24-hour follow-through tracker.
- [x] 6.2 ADR-309 and ADR-050 addenda, `model.c4`, Article 30 register.
- [x] 6.3 Run every Guard Contract mutation and record the results in `guard-mutations.md`; retile the approval mutation rows and their five pins.
- [x] 6.4 CLO check of the final code; attestation ends in DISCHARGED.
- [x] 6.5 PR body: `Closes #12668`, what stops working, residuals, Phase 0 output.

## 7. After deploy

- [ ] 7.1 Run the probe script against production (AC15).
- [ ] 7.2 Check the follow-through tracker's result after 24 hours (AC16).
