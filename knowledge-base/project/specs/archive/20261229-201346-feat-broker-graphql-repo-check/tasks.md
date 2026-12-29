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

- [x] 1.1 Failing tests: `dockerfile-gh-install.test.ts` (Guard 3), prompt flag, `GH_TELEMETRY`, refused `event-subscriptions`
- [x] 1.2 Dockerfile: `.deb` download, sha256, version check, comment with the update rule
- [x] 1.3 `measure.test.sh`: the same `.deb` and sha256
- [x] 1.4 Live prompt: `--allow-escape-sequences` on the log, diff and file commands; copy deck
- [x] 1.5 `agent-env.ts`: `GH_TELEMETRY=false`; `FLAG0_ENV_BASE` in `cc-dispatcher-real-factory.test.ts`
- [x] 1.6 Hook refuses `GET /event-subscriptions` (`classify.ts`); session row; CLO rules on the extra audit lines
- [x] 1.7 Bring over the two learnings of 2026-12-28 (`d2c56e4be4` and the one on query limits) and the checklist line (`6a189bf398`)
- [x] 1.8 CPO approves the prompt text
- [x] 1.9 Guard 3 mutation rows, review, ship with `Ref #14892`
- [x] 1.10 After the deploy: does the daily image scan recognise this gh package?

## PR 2: pull requests over REST (new branch from main, merged after PR 1)

- [x] 2.1 Failing tests: texts, prompt, row `sdk-open-pull-request` with its six cases
- [x] 2.2 `OPEN_PR` constant, live-prompt bullet, the two checks before the command, `no-approval` text
- [x] 2.3 Correct `kb-sync-held-agent-line.ts` and `egress-chain-notice-hook.ts`
- [x] 2.4 Workflow path `vend-rest-body.ts`; copy deck
- [x] 2.5 CPO approval, then copywriter sign-off; two-cards note on #13618
- [x] 2.6 Review, ship with `Ref #14892`

## PR 3: token reach (new branch from main)

- [x] 3.1 `capture-gh-queries.sh` and the captures of gh 2.108.0; `graphql-reach.mjs`: eight checks on the rewritten captures, two controls, fixed
      output, no answers printed
- [x] 3.2 Temporary dispatch job `graphql-reach`
- [x] 3.3 Synthetic public issue with private links; look at it signed out; project card
- [x] 3.4 Confirm the targets, dispatch from the branch, read the result
- [x] 3.5 Remove the links, close the issues, remove the job
- [x] 3.6 ADR-325 "Measured outcome"; a decision for each check on #14892
- [x] 3.7 Review, ship with `Ref #14892`

## Gate

- [x] G.1 Checks 2 and 3 pass, and the other failures have their decision (plan, PR 3 table)

## PR 4: checked and rewritten reads (this branch, #14894)

- [x] 4.0 Read "Changes to PR 4 after the token test and the reviews" in the plan; the CLO confirms the closed list of rewrites
- [x] 4.1 Merge main (with PRs 1 and 3)
- [x] 4.2 `gh pr checks` end to end, tests first: rewriter, `request-checks.ts`, verdict union, classifier, interceptor, stand-in scan
- [x] 4.3 `handler.ts`, `guardRequestReply`, Cloudflare adapter, sandbox-trial adapter
- [x] 4.4 Path rule and its copy; bundle admission; Guard 8 package list; MIT notice; subreasons on both sides in one commit
- [x] 4.5 That command on real GitHub, and `rss-budget` with the burst and the fragment bomb; fix the limits
- [x] 4.6 Failing tests: each construct, each refusal, table census, every `--json` field, token headroom
- [x] 4.7 The whole table in `graphql-fields.ts` and `graphql-read.ts`
- [x] 4.8 Conformance rows and freeze entries
- [x] 4.9 Refusal texts, live prompt, copy deck; CPO, then copywriter
  From the last panel on PR 2 (#14908, 2026-12-29). None is live while the broker is off.
  - [x] 4.9.1 Percent codes for every `gh api` address, `tarball/<ref>` and `contents/<path>` too, with `?` as `%3F` (SEC-6, PAT-2)
  - [x] 4.9.2 Quote the three values of `lfs-get <oid> <size> <ext>` (SEC-5)
  - [x] 4.9.3 "names the Owner" must not match GitHub's "already exists for <owner>:<branch>" (ARCH-7, AP-1)
  - [x] 4.9.4 A second check that fails is not "no pull request is open" (AP-2)
  - [x] 4.9.5 Commit first, on a feature branch, before the look for new commits (UI-15, AP-3)
  - [x] 4.9.6 The test "every refusal names the Owner or Soleur" loops over `REFUSALS`: it reads 38 of 63 texts (TD-10, TS-5, PAT-4, CQ-10, SIMP-4, ARCH-8, AP-4)
  - [x] 4.9.7 Copy deck note for `977fa0afdb` and its sign-off; "every path is quoted" excludes `> <file>.tgz` (CQ-8, CQ-9, PAT-3)
  - [x] 4.9.8 `session-rows.ts`: move the comment "The file that holds a branch" to `branchFile` (CQ-11)
  - [x] 4.9.9 (PR #14903, V-1) Correct `2026-12-29-my-probe-took-a-missing-field-for-a-hidden-one.md`, "Problem": in the first version a redirect and a wrong field name in the query were `inconclusive`, not hidden. Only a field missing from the answer and a target that does not exist passed.
  - [x] 4.9.10 (CTO, 2026-12-29) `changed-path-readers.test.sh`, `secret_scan_rows`: one comment says "three" special names, there are four; another says other pattern directories have no row, but `knowledge-base/project/learnings/` has one. In `egress-chain-measure.yml`, "43 rows" is the count of 2026-12-28; there are 44 now.
- [x] 4.10 Rows `sdk-graphql-stub`, `sdk-graphql-refusals`, `pc-graphql-reads`; job permissions
- [x] 4.11 `rss-budget` again with the whole table
- [x] 4.12 Mutation rows of Guards 1 and 2
- [x] 4.13 ADR-325 amendment, C4 texts and generated model, runbook row
- [x] 4.14 Every legal record in the CLO's table; `b11-v4`
- [x] 4.15 Review with the user-impact reviewer, QA
- [x] 4.16 CLO attestation on the final head, with the `later_review` pointers in the PR-3b1, PR-3b2, PR-3c and PR-3e attestations
- [ ] 4.17 Ship with `Closes #14892`; comments on #13946 and #9853
