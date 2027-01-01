---
feature: feat-one-shot-iron-proxy-repin-v067
plan: knowledge-base/project/plans/archive/20270101-102105-2026-12-30-feat-iron-proxy-repin-v067-plan.md
issue: 14436
lane: cross-domain
---

# Tasks: move the iron-proxy pin to v0.67.0-soleur.1

`Ref #14436`, `Ref #11637`, `Ref #13946`. Never `Closes`. Rulings: `decision-challenges.md` and `rulings/`.
**Holds:** no publishing, no "ready" on PR 2 and no merge of PR 2 without the owner; `FLAG_CREDENTIAL_BROKER` stays off; nothing upstream; counts only for open findings.
Heavy suites run in CI. Exit of each phase: the affected gate, and CI's required `test` check on the pushed head.

## 1. PR 1: recipe (this branch)

- [x] 1.1 Take `BINARY_SHA256` and `INDEX_DIGEST` from the parent session's two builds and scan (AC1); write `v0.67.0-soleur.1.env`; set `candidate`. First commit
- [x] 1.2 Open the draft; read `rehearse` (AC2)

## 2. PR 1: what runs on today's pin (failing test first, each)

- [x] 2.1 Memory load in `rss-budget` and `injector-rss`; record the numbers in `measurements.md`. Then do 3.1 and read both rows on the **new** binary; over budget: Phase 2 item 1 of the plan, before anything else is built
- [x] 2.2 Probe row `listen-port-taken`, before any retry code (AC5)
- [x] 2.3 Port choice, readiness on four ports, one attempt as a function, second attempt, log fields, fake kill behaviour, `port-taken-once` twice
- [x] 2.4 `x-idempotency-key` in `STRIPPED_HEADERS`, the copied lists, rows 55j, 56h and the one beside 23c
- [x] 2.5 Deny list from the shared file in both places, unit comparison, row `deny-cidrs`; workflow path
- [x] 2.6 Rows: silent tunnel, dot segment, trailers, bodies over the cap
- [x] 2.6b Reply check in `guardRequestReply`, with Guard 6; `scrub` for base64 forms and both error lines
- [x] 2.7 Mutations of Guards 1, 3, 4, 6 and the PR 1 part of 2 and 5, each seen RED
- [x] 2.8 ADR-325 amendment, `credential-broker-alerts.md`, comment in the measure workflow
- [x] 2.9 CLO texts: three memo markers, frontmatter key, PR-3e addendum, six pointers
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
- [ ] 4.9 From the review of PR 1: delete the two exit-code checks that the `EGRESS_ROWS` line makes needless in `iron-proxy-image-pin.test.ts` (S2-1); a row for request trailers (nobody judges those header fields yet), and a row for a chunked upload that the client breaks off (expected: no request upstream and no approval card)

## 5. PR 2: finish

- [ ] 5.1 Archive, merge main, all four jobs green, `MEASURED.run`, CLO whole-pull-request read, audit commit
- [ ] 5.2 Owner's second go, for "ready for review"; required checks green
- [ ] 5.3 Merge day: final measurement, watcher on the branch, R1 to R5 in one comment with date and head. Stop. The owner merges

## 6. After the merge

- [ ] 6.1 Release log shows the new sha256; watcher on `main` reads `status=ok`; CLO line in the PR-3e audit
- [ ] 6.2 Note on #14829; notice `b11-v5` as its own pull request

## 7. PR 3: a hard memory limit for each chain, before the switch-on

Tracked on #13946 and in the runbook's flag-on list. Rulings: CTO, fourth and fifth; CPO, the `chain-dead` text.

- [ ] 7.1 The injector starts through `prlimit --data=D`, D = idle `VmData` + (256 MiB - idle `VmHWM`), measured in the runner image on the new binary with the final settings
- [ ] 7.2 The hook checks its own memory on entry to both gRPC methods; over 256 MiB: fault op `memory-limit`, then the end of its group
- [ ] 7.3 Row `body-flood` (50 held bodies: that chain ends, sum at most 512 MiB, a second chain still answers 200); `rss-budget` passes with the limit on, else back to the CTO
- [ ] 7.4 Kill drill in `memory-peak-container.mjs`, with an approved push next to the flood: it runs at the same `choom` score. A second case in which a process outside the chains fills the container
- [ ] 7.5 `chain-dead` notice text (all four parts of the CPO ruling in `decision-challenges.md`), approval deck, tests; CLO read of the fault op and the text
- [ ] 7.6 From the review of PR 1: the error code on `spawn-step-failed`; `step` in the Sentry event, so that `chain-cap` is counted apart from faults; `spawnEgressChain` split up
- [ ] 7.7 `memory.peak` measured with two chains and their CLIs (#13946, item 8)
