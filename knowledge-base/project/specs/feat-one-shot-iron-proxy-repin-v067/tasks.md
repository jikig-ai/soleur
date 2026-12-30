---
feature: feat-one-shot-iron-proxy-repin-v067
plan: knowledge-base/project/plans/2026-12-30-feat-iron-proxy-repin-v067-plan.md
issue: 14436
lane: cross-domain
---

# Tasks: move the iron-proxy pin to v0.67.0-soleur.1

`Ref #14436`, `Ref #11637`, `Ref #13946`. Never `Closes`. Rulings: `decision-challenges.md` and `rulings/`.
**Holds:** no publishing, no "ready" on PR 2 and no merge of PR 2 without the owner; `FLAG_CREDENTIAL_BROKER` stays off; nothing upstream; counts only for open findings.
Heavy suites run in CI. Exit of each phase: the affected gate, and CI's required `test` check on the pushed head.

## 1. PR 1: recipe (this branch)

- [ ] 1.1 Take `BINARY_SHA256` and `INDEX_DIGEST` from the parent session's two builds and scan (AC1); write `v0.67.0-soleur.1.env`; set `candidate`. First commit
- [ ] 1.2 Open the draft; read `rehearse` (AC2)

## 2. PR 1: what runs on today's pin (failing test first, each)

- [ ] 2.1 Memory load in `rss-budget` and `injector-rss`; record the numbers in `measurements.md`. Then do 3.1 and read both rows on the **new** binary; over budget: Phase 2 item 1 of the plan, before anything else is built
- [ ] 2.2 Probe row `listen-port-taken`, before any retry code (AC5)
- [ ] 2.3 Port choice, readiness on four ports, one attempt as a function, second attempt, log fields, fake kill behaviour, `port-taken-once` twice
- [ ] 2.4 `x-idempotency-key` in `STRIPPED_HEADERS`, the copied lists, rows 55j, 56h and the one beside 23c
- [ ] 2.5 Deny list from the shared file in both places, unit comparison, row `deny-cidrs`; workflow path
- [ ] 2.6 Rows: silent tunnel, dot segment, trailers, bodies over the cap
- [ ] 2.6b Reply check in `guardRequestReply`, with Guard 6; `scrub` for base64 forms and both error lines
- [ ] 2.7 Mutations of Guards 1, 3, 4, 6 and the PR 1 part of 2 and 5, each seen RED
- [ ] 2.8 ADR-325 amendment, `credential-broker-alerts.md`, comment in the measure workflow
- [ ] 2.9 CLO texts: three memo markers, frontmatter key, PR-3e addendum, six pointers
- [ ] 2.10 Hold record moved to PR 2's branch, on the owner's word (Phase 3 of the plan). Review, archive, last measurement, full CLO read, merge, watch the release and the infra apply; comment on #13946 (notice texts; no limit on held large requests)

## 3. PR 2 as a draft, then publishing

- [ ] 3.1 Branch `feat-iron-proxy-pin-v067` from PR 1's head **right after 2.1**; first commit is its own plan with the four holds; open as a draft; `record_hold`; pin copies; read the two memory rows
- [ ] 3.2 After PR 1 merges: the one rebase, then the three measurement jobs green (AC9, AC10)
- [ ] 3.3 Read and record the whole upstream diff; no go before 2027-01-02 06:31 UTC; CLO licence read (AC11); approval environment and deletion check (AC12)
- [ ] 3.4 Owner's typed go naming the digest; dispatch; owner clicks; at least 3 hours later `verify-candidate` (AC13)

## 4. PR 2: content

- [ ] 4.1 Pin copies in one commit; "Previous pin" and the v0.56.0 sections; `MEASURED`; proto header and its hash
- [ ] 4.2 503 expectations; failed-hook-call row with the relay
- [ ] 4.3 `replay-upstream.mjs`, replay row, `replay-key-passes`, `REFUSED_STREAM`, server-name row; workflow path for the notice hook
- [ ] 4.4 `body-cap-plus-one` and every text that says "cut"
- [ ] 4.5 Licences: notices file for both builds, dependency review
- [ ] 4.6 Runbook: "Undo" rehearsed and rewritten, table emptied, flag-on list, "Rebase"
- [ ] 4.7 ADR-325 amendment, `model.c4` (two texts), regenerated JSON, C4 suites
- [ ] 4.8 Legal records of PR 2; L1 sentence on #13946 before the merge

## 5. PR 2: finish

- [ ] 5.1 Archive, merge main, all four jobs green, `MEASURED.run`, CLO whole-pull-request read, audit commit
- [ ] 5.2 Owner's second go, for "ready for review"; required checks green
- [ ] 5.3 Merge day: final measurement, watcher on the branch, R1 to R5 in one comment with date and head. Stop. The owner merges

## 6. After the merge

- [ ] 6.1 Release log shows the new sha256; watcher on `main` reads `status=ok`; CLO line in the PR-3e audit
- [ ] 6.2 Note on #14829; notice `b11-v5` as its own pull request
