# Tasks: credential broker PR-3e

Plan: `knowledge-base/project/plans/2026-12-26-feat-credential-broker-pr3e-read-surface-plan.md`. Rulings: `rulings/` beside this file, indexed in `decision-challenges.md`. Tests come first in every phase.

## 0. Preconditions

- [x] 0.1 Merge `origin/main`; re-check #14744, #14436 and #14747 for overlap (merged at 562982a84a; all three open on 2026-12-26; merge again before ship)
- [x] 0.2 Read the ten ruling files and ADR-325's last three amendments
- [x] 0.3 Record the green state of the suites this plan edits and of their neighbours (2026-12-26, 562982a84a: 60 files, 3,223 tests; `transport-boundary` scan 3 timed out once at host load 44 and passed alone, 71 of 71)
- [x] 0.4 Capture flag-off prompt, environment and domains from the merge base (AC 11)

## 1. Upgrade gap (M1)

- [x] 1.1 Failing conformance rows 40f to 40h, run by all three harnesses; the session row is written with 2.8, because #14744 edits the same file
- [x] 1.2 `framingFault` refuses an upgrade request

## 2. Token by stand-in, bounded by path (E5 to E7, N7 to N9)

- [x] 2.1 Test models: secrets stage in `harness-iron-proxy.ts`, `standInAtUpstream` and target comparison in `world.ts`, `path-match.ts` with a self-test
- [x] 2.2 `protocol.ts` schema: stand-in and `repositoryIds`
- [x] 2.3 `secretsPathRules`, the single `replace` entry, the empty-path throw
- [x] 2.4 `repositoryCaseTarget`
- [x] 2.5 `handler.ts`, `hook-service.ts`, `main.ts`: always send `modified_request`; reply guard
- [x] 2.6 Contract text; `memory-peak-container.mjs`
- [x] 2.7 Throwaway probe on a newer official release if #14436 has not landed (K4)
- [x] 2.8 Guard 1 session rows, green on the current pin (needs #14744); Phase 7 waits for them

## 3. Forward and own id (E1 to E4, E8)

- [x] 3.1 `satisfies never` defaults in both adapters; explicit `passthrough` case
- [x] 3.2 `forward` in core, iron-proxy adapter and both harnesses; Cloudflare rejects it by name; `forward` table capability; no body on GET or HEAD
- [x] 3.3 `repository-id` route and its path pattern
- [x] 3.4 Second frozen table of 17 rows, `PR3E_CHANGES`, new-row list; delete `SUBREASON_SPLITS`

## 4. `_method` (E13, L2)

- [x] 4.1 Failing rows and the wider differential generator
- [x] 4.2 `isMethodOverrideQuery(query, method)`

## 5. LFS, release files, npm host, logs (E9, E10, E12, N1 to N3, N13)

- [x] 5.1 `lfs-batch` route, body parser, path pattern, JSON refusals
- [x] 5.2 `BROKER_LIVE_UNCREDENTIALED_DOMAINS`; census permit table
- [x] 5.3 `infra/lfs-get.sh` with its tests; `Dockerfile` step (off PATH); image check in `runner-build`; `test/dockerfile-git-lfs.test.ts`
- [x] 5.4 Session and driver rows, flipped refusals included; pinned row-id lists in `main()`

## 6. Refused sessions and scrubber (N4 to N6, N10, K6 to K8)

- [x] 6.1 Factory rows for every case
- [x] 6.2 `refusedStage`, `OPEN`, `uncredentialedGithubReads`, `allowGithubEgress`
- [x] 6.3 `line-scrub.ts`: nested `audit` fields; 401 at warn in `egress-chain.ts` (Guard 6)
- [x] 6.4 Session rows for refused, open sessions; the added checks in `bwrap-chain-dir`

## 7. Texts (Q1 to Q12, #13618 part 1)

- [x] 7.1 Command check with a minimum count; driver calls `isBashCommandBlocked`
- [x] 7.2 Texts per the final CPO table and round 3; notice hook `publicReads`
- [x] 7.3 Copy deck rows
- [x] 7.4 Copywriter sign-off on every non-superseded row

## 8. Records (L9 to L11, K1 to K13, E17)

- [x] 8.1 B-11 notice, memo, compliance-posture comment
- [x] 8.2 ADR-325 amendment, C4 edits, C4 tests
- [x] 8.3 `credential-broker-alerts.md`

## 9. Prove, attest, merge

- [x] 9.1 #14744 on main; main merged; main still pins v0.56.0 (the owner lifted #14436 for the merge, 2026-12-26)
- [x] 9.2 `egress-chain-measure.yml` green on the reviewed head `f584172264` (run 52037938849: 43 of 43 session rows, 31 of 31 probe rows)
- [x] 9.3 Full code review, fixes, workflow green again
- [x] 9.4 CLO re-screen and attestation with three pointers (`2026-12-counsel-review-11637-pr3e.md`, 2026-12-27)
- [ ] 9.4a At ship: CI and `egress-chain-measure.yml` green on the last head before the PR is marked ready (attestation C1, C2)
- [ ] 9.5 PR body: `Ref` lines, `Closes #13871`, the web-access-off exception, guard-row list
- [ ] 9.6 After the merge: postmerge check, the eight items on #13946, two new issues, #13618 part 1
