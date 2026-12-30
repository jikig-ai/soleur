---
lane: cross-domain
issue: 12668
plan: knowledge-base/project/plans/2026-12-30-fix-cc-sandbox-read-only-github-token-plan.md
---

# Tasks: read-only GitHub token for the web conversation's command line

Write the failing tests first in every phase. The plan holds the detail; rulings are in `decision-challenges.md`.

## 0. Measure before coding

- [x] 0.1 Write `apps/web-platform/scripts/spike/probe-readonly-installation-token.ts`.
- [x] 0.2 Run it with the plan's command (production customer App; disposable repositories of our own) and save the output to `phase0-probe.md` in this directory.
- [x] 0.3 Return to the CTO if an installation lacks a key, a read fails, or a write is not refused.

## 1. The shell's token

- [ ] 1.1 Permission check on GitHub's reply in `generateInstallationToken`, before the cache write; revoke, report, throw.
- [ ] 1.2 `expectRepository` option, part of the cache key.
- [ ] 1.3 `mintStatus` and `mintReason` on mint errors, never `status`.
- [ ] 1.4 `CC_SANDBOX_TOKEN_PERMISSIONS` and the read-only, one-repository mint in `cc-dispatcher.ts`; no retry on failure.
- [ ] 1.5 `mint-gh-token` mirror: null first, status and reason as tags.
- [ ] 1.6 Exclude `github` and `GITHUB_TOKEN` for both runners; unconditional delete on the cc runner.

## 2. The server's own git

- [ ] 2.1 `gitWithInstallationAuth`: read by default, write only for `push`; same map in `workspace.ts`.
- [ ] 2.2 Update the push-site census and the residual rows.

## 3. The approved push

Part A, always:

- [ ] 3.1 Bind the named branch's commit in the approval gate; refuse `main`, `master` and invalid names before a card.
- [ ] 3.2 `PushBranchRefError` in `gate-flow.ts`, with a text the agent can act on for a missing branch.
- [ ] 3.3 Tool description, `canonical.ts` comment, held-files line.
- [ ] 3.4 Do not register the tool when the installation does not own the repository.
- [ ] 3.5 One prompt line per reason when the tool is missing; none suggests Disconnect without naming the loss.

Part B, one separate commit, only when row P3 in `decision-challenges.md` quotes the owner's acceptance:

- [ ] 3.6 Remove the web-access condition from the registrar, the Settings route and the held line.
- [ ] 3.7 Record the controller decision in ADR-309 with the CLO's text. Without the acceptance: open a follow-up PR instead.

## 4. Text

- [ ] 4.1 New module `server/cc-github-shell-text.ts` with the directive and the CPO's messages.
- [ ] 4.2 Push addendum, auth-status sentence, failure directive, routine directive, "restores read-only `gh`", broker text.
- [ ] 4.3 Product text: `PUSH_DISCLOSURE`, Connected Services intro, routines and tour.
- [ ] 4.4 Pending approval, expired token and "not on GitHub yet" texts.
- [ ] 4.5 One prompt test per session kind.

## 5. Visibility

- [ ] 5.1 `server/bash-github-refusal.ts` and its debounced event.
- [ ] 5.2 Two Sentry rules, their contract test, `alert-reference.json` and the README count.
- [ ] 5.3 `scripts/followthroughs/readonly-shell-token-12668.sh`; raise `BASELINE_DECLARED_PROBES`.

## 6. Records

- [ ] 6.1 File the deferred issues, including the breach-register determination, the push card and the 24-hour follow-through tracker.
- [ ] 6.2 ADR-309 and ADR-050 addenda, `model.c4`, Article 30 register.
- [ ] 6.3 Run every Guard Contract mutation and record the results in `guard-mutations.md`; retile the approval mutation rows and their five pins.
- [ ] 6.4 CLO check of the final code; attestation ends in DISCHARGED.
- [ ] 6.5 PR body: `Closes #12668`, what stops working, residuals, Phase 0 output.

## 7. After deploy

- [ ] 7.1 Run the probe script against production (AC15).
- [ ] 7.2 Check the follow-through tracker's result after 24 hours (AC16).
