---
title: "Tasks: gh commands that use GraphQL, with the credential broker on"
issue: 14892
branch: feat-broker-graphql-repo-check
plan: knowledge-base/project/plans/2026-12-28-feat-credential-broker-graphql-repo-check-plan.md
lane: cross-domain
---

# Tasks

Order: PR 1 and PR 3 at the same time, PR 2 merged after PR 1, PR 4 after PR 3's gate and after PRs 1 and 2. Tests come first in each phase. The
broker flag stays 0 in dev and prd. Rulings and draft texts: `plan-rulings.md` beside this file.

## PR 1: gh 2.108.0 (new branch from main)

- [ ] 1.1 Failing tests: `dockerfile-gh-install.test.ts` (Guard 3), prompt flag, `GH_TELEMETRY`, refused `event-subscriptions`
- [ ] 1.2 Dockerfile: `.deb` download, sha256, version check, comment with the update rule
- [ ] 1.3 `measure.test.sh`: the same `.deb` and sha256
- [ ] 1.4 Live prompt: `--allow-escape-sequences` on the log, diff and file commands; copy deck
- [ ] 1.5 `agent-env.ts`: `GH_TELEMETRY=false`
- [ ] 1.6 Hook refuses `GET /event-subscriptions`; session row
- [ ] 1.7 Bring over the learning (`d2c56e4be4`) and the checklist line (`6a189bf398`)
- [ ] 1.8 CPO approves the prompt text
- [ ] 1.9 Guard 3 mutation rows, review, ship with `Ref #14892`
- [ ] 1.10 After the deploy: does the daily image scan recognise this gh package?

## PR 2: pull requests over REST (new branch from main, merged after PR 1)

- [ ] 2.1 Failing tests: texts, prompt, row `sdk-open-pull-request` with its six cases
- [ ] 2.2 `OPEN_PR` constant, live-prompt bullet, the two checks before the command, `no-approval` text
- [ ] 2.3 Correct `kb-sync-held-agent-line.ts` and `egress-chain-notice-hook.ts`
- [ ] 2.4 Workflow path `vend-rest-body.ts`; copy deck
- [ ] 2.5 CPO approval, then copywriter sign-off; two-cards note on #13618
- [ ] 2.6 Review, ship with `Ref #14892`

## PR 3: token reach (new branch from main)

- [ ] 3.1 `graphql-reach.mjs`: eight checks, two controls, fixed output, no answers printed
- [ ] 3.2 Temporary dispatch job `graphql-reach`
- [ ] 3.3 Synthetic public issue with private links; look at it signed out; project card
- [ ] 3.4 Confirm the targets, dispatch from the branch, read the result
- [ ] 3.5 Remove the links, close the issues, remove the job
- [ ] 3.6 ADR-325 "Measured outcome"; a decision for each check on #14892
- [ ] 3.7 Review, ship with `Ref #14892`

## Gate

- [ ] G.1 Checks 2 and 3 pass, and the other failures have their decision (plan, PR 3 table)

## PR 4: checked and rewritten reads (this branch, #14894)

- [ ] 4.1 Merge main; `capture-gh-queries.sh` and the captures
- [ ] 4.2 Failing tests: each construct, each refusal, table census, every `--json` field
- [ ] 4.3 `graphql-fields.ts`
- [ ] 4.4 `graphql-read.ts`
- [ ] 4.5 Verdict union, classifier, interceptor, stand-in scan
- [ ] 4.6 `handler.ts`, `guardRequestReply`, Cloudflare adapter, sandbox-trial adapter
- [ ] 4.7 Path rule and its copy; bundle admission; Guard 8 package list
- [ ] 4.8 Subreasons on both sides in one commit; conformance rows and freeze entries
- [ ] 4.9 Refusal texts, live prompt, copy deck; CPO, then copywriter
- [ ] 4.10 Rows `sdk-graphql-stub`, `sdk-graphql-refusals`, `pc-graphql-reads`; job permissions
- [ ] 4.11 `rss-budget` burst; lower the limits if it exceeds the budget
- [ ] 4.12 Mutation rows of Guards 1 and 2
- [ ] 4.13 ADR-325 amendment, C4 texts and generated model, runbook row
- [ ] 4.14 Every legal record in the CLO's table; `b11-v4`
- [ ] 4.15 Review with the user-impact reviewer, QA
- [ ] 4.16 CLO attestation on the final head
- [ ] 4.17 Ship with `Closes #14892`; comments on #13946 and #9853
