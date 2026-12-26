# Tasks: credential broker PR-3e

Plan: `knowledge-base/project/plans/2026-12-26-feat-credential-broker-pr3e-read-surface-plan.md`. Rulings: `rulings/` beside this file, indexed in `decision-challenges.md`. Tests come first in every phase.

## 0. Preconditions

- [ ] 0.1 Merge `origin/main`; re-check #14744, #14436 and #14747 for overlap
- [ ] 0.2 Read the seven ruling files and ADR-325's last three amendments
- [ ] 0.3 Record the green state of the suites this plan edits

## 1. Upgrade gap (M1)

- [ ] 1.1 Failing core, conformance and probe rows
- [ ] 1.2 `framingFault` refuses an upgrade request

## 2. Token by stand-in, bounded by path (E5 to E7, N7 to N9)

- [ ] 2.1 Test models: `world.ts` (Basic, header key case, decoded path rules, target comparison), `harness-iron-proxy.ts`, one path matcher with a self-test
- [ ] 2.2 `protocol.ts` schema: stand-in and `repositoryIds`
- [ ] 2.3 `secretsPathRules`, the single `replace` entry, the empty-path throw
- [ ] 2.4 `repositoryCaseTarget`
- [ ] 2.5 `handler.ts`, `hook-service.ts`, `main.ts`: always send `modified_request`; reply guard
- [ ] 2.6 Contract text; `memory-peak-container.mjs`
- [ ] 2.7 Throwaway probe on a newer official release if #14436 has not landed (K4)

## 3. Forward and own id (E1 to E4, E8)

- [ ] 3.1 `satisfies never` defaults in both adapters; explicit `passthrough` case
- [ ] 3.2 `forward` in core, adapters and both harnesses
- [ ] 3.3 `repository-id` route and its path pattern
- [ ] 3.4 Second frozen table, `PR3E_CHANGES`, new-row list; delete `SUBREASON_SPLITS`

## 4. `_method` (E13, L2)

- [ ] 4.1 Failing rows and the wider differential generator
- [ ] 4.2 `isMethodOverrideQuery(query, method)`

## 5. LFS, release files, npm host, logs (E9, E10, E12, N1 to N3, N13)

- [ ] 5.1 `lfs-batch` route, body parser, path pattern, JSON refusals
- [ ] 5.2 `BROKER_LIVE_UNCREDENTIALED_DOMAINS`; census permit table
- [ ] 5.3 `Dockerfile` `git-lfs`; image check in `runner-build`; `test/dockerfile-git-lfs.test.ts`
- [ ] 5.4 Session and driver rows, flipped refusals included

## 6. Refused sessions and scrubber (N4 to N6, N10, K6 to K8)

- [ ] 6.1 Factory rows for every case
- [ ] 6.2 `refusedStage`, `OPEN`, `uncredentialedGithubReads`, `allowGithubEgress`
- [ ] 6.3 `line-scrub.ts`: nested `audit` fields; 401 at warn

## 7. Texts (Q1 to Q8, #13618 part 1)

- [ ] 7.1 Command check with a minimum count; driver calls `isBashCommandBlocked`
- [ ] 7.2 Texts per the final CPO table; notice hook `publicReads`
- [ ] 7.3 Copy deck rows
- [ ] 7.4 Copywriter sign-off on every non-superseded row

## 8. Records (L9 to L11, K1 to K8, E17)

- [ ] 8.1 B-11 notice, memo, compliance-posture comment
- [ ] 8.2 ADR-325 amendment, C4 edits, C4 tests
- [ ] 8.3 `credential-broker-alerts.md`

## 9. Prove, attest, merge

- [ ] 9.1 #14744 and #14436 on main; merge main; pin check passes
- [ ] 9.2 `egress-chain-measure.yml` green on the final head, every row run
- [ ] 9.3 CLO re-screen and attestation with three pointers
- [ ] 9.4 PR body: `Ref` lines, `Closes #13871`, the web-access-off exception, guard-row list
- [ ] 9.5 After the merge: postmerge check, the seven items on #13946, two new issues, #13618 part 1
