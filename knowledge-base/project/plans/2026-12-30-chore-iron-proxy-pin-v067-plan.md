---
title: "chore: move the injector pin to our own build v0.67.0-soleur.1"
date: 2026-12-30
slug: chore-iron-proxy-pin-v067
type: chore
priority: high
domain: engineering
lane: cross-domain
branch: feat-iron-proxy-pin-v067
issue: 14436
related_issues: [14436, 11637, 13946, 14829]
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# chore: move the injector pin to our own build v0.67.0-soleur.1

This is the second pull request of the re-pin. Its content is planned, reviewed and ruled in the plan of the first one, which is merged (#15033):

- Plan: `knowledge-base/project/plans/archive/20270101-102105-2026-12-30-feat-iron-proxy-repin-v067-plan.md`, **Phases 3 to 5** and **AC9 to AC24**.
- Tasks: sections 3 to 6 of `knowledge-base/project/specs/archive/20270101-102105-feat-one-shot-iron-proxy-repin-v067/tasks.md`, 4.9 included.
- Rulings of the CTO, CLO and CPO agents: `rulings/` and `decision-challenges.md` in the same folder. Where a plan is shorter than a ruling, the ruling decides.

`Ref #14436`, `Ref #11637`, `Ref #13946`. Never `Closes`. `FLAG_CREDENTIAL_BROKER` stays off in dev and prd, before and after. Nothing is posted to the upstream project. Findings that are still open in the pin: counts only.

## What is different from the plan as written

- The branch was made from `main` **after** #15033 merged, so the one rebase of Phase 3 step 3 is not needed. From here only merges of main.
- #15033 changed two things that the plan's numbers do not show: two chains per host instead of four, and the injector's Go memory setting. The budgets are 512 MiB for hook and injector together and 256 MiB for the injector alone.
- Also owed here: two runbook bullets that are done (the switch-on order of ADR-325, and the route of the findings monitor), and the citation of `upstream_reviewed` in `knowledge-base/legal/audits/2026-12-counsel-review-14436-repin.md`.

## User-Brand Impact

- **If this lands broken, the user experiences:** a web-platform release that stops at "Fetch and verify the egress injector binary", so fixes stop reaching `app.soleur.ai`. Later, with the flag on: an approved comment, issue or pull request that GitHub creates twice; a session whose GitHub access is gone after one failed hook call; or GitHub errors that nobody explains.
- **If this leaks, the user's workflow is exposed via:** the injector binary in the production image. Once the flag is on, it reads the user's GitHub traffic, private code included, and adds the user's GitHub credential to requests. A tampered or wrongly built one could hand both to someone else.
- **Brand-survival threshold:** single-user incident

The CPO agent signed off with conditions on 2026-12-30, for both pull requests and not for a flag-on.

## Operator Holds

- Hold: Operator-authorizes: gh workflow run iron-proxy-image-mirror.yml --ref main -f mode=mirror -f index_digest=sha256:1b36447abeabed5496f6e6766024bbfe48b919fb35d129680a6a3e4070f3e00a
- Hold: Operator-reserved: the owner clicks the waiting `approve` job of the publishing run; no agent approves it
- Hold: Operator-authorizes: gh pr ready <number of this pull request>
- Hold: Operator-reserved: the owner merges this pull request by hand; auto-merge is never armed on it
