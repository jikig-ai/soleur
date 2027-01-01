---
title: "Counsel review audit - #11637 PR-3e (credential broker: reads without a credential, wider credentialed reads, refused sessions, dark): CLO Counsel Review Attestation"
type: counsel-review
date: 2026-12-27
issue: 11637
pr: 14745
epic: 9842
related: [13871, 13946, 13618, 13872, 14436]
head_read: "6bf9ed712ecc275ea3b516ef891331feb299cc00"
merge_base: "a6fb2cd4cf8aef3a419c38732791d58a8f220057 (the merge of PR #14747; main at the time of the read)"
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-27
signed_off_by: "CLO agent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel."
disposition: "CLEAR for the merge of PR #14745 (PR-3e of #11637) with the broker flag off, once conditions C1 to C5 are met (void if unmerged). It covers no flag-on, in dev or in production: #13946 stays open and blocks it. One defect is known and accepted for this merge (VC-1, section 6); no sentence of the notice or the DPIA memo is false because of it. Internal CLO-agent attestation on draft material, not external legal advice."
brand_survival_threshold: single-user incident
in_pr_conditions:
  - "C1 - CI is green on the pushed final head, which is the head read plus this file and the three later_review pointers."
  - "C2 - egress-chain-measure.yml is green on that last head, with every session row and every probe row run and passed on iron-proxy v0.56.0, before the PR is marked ready. The run is cited in the PR body."
  - "C3 - The records listed in section 7 are on #13946 when the PR merges, VC-1 among them as blocking before any flag-on, dev included."
  - "C4 - The flag still reads 0 in dev and prd with no Flagsmith override at the merge, and main still pins v0.56.0. If a new pin reaches main first, the original order of ruling L13 applies again."
  - "C5 - The date of the notice and of its b11-v3 history entry is the UTC day of the merge. Changing those two dates and nothing else needs no new attestation."
re_evaluation_triggers: "1. Any change of the iron-proxy version. It is answered by the CLO re-check recorded on #13946, as a dated addendum to this file. OR 2. A commit after the head read that changes the DPIA memo, the notice, the LIA, PA-43, or a file under apps/web-platform/server/credential-broker/, server/egress-adapters/, server/egress-chain*, server/cc-dispatcher.ts, server/agent-runner-sandbox-config.ts or infra/lfs-get.sh, if it refuses less, attaches the credential to more, sends more, logs more or changes a legal statement. This file, the three pointers, the two dates of C5 and a mechanical merge of main are excepted. OR 3. FLAG_CREDENTIAL_BROKER set to anything but 0, any Flagsmith override of credential-broker, or a first row in a PA-43 table. OR 4. A host added to BROKER_LIVE_UNCREDENTIALED_DOMAINS, ENTITLED_EGRESS_DOMAINS or the inject hosts, or a stage of OPEN in cc-dispatcher.ts that changes from closed to open. OR 5. A bound that drops, merges or samples the refusal line. OR 6. A measurement of a signed link that contradicts residual R7. OR 7. State C, a member of an enrolled workspace who is not Jikigai personnel, the first arms-length account, a deployment outside the EEA or a regulated-industry customer (external counsel)."
later_review: "knowledge-base/legal/audits/2026-12-counsel-review-14436.md (2026-12-27, PR #14790 (#14436): trigger 2 above fires on the merge of that PR, for the licence header of `transform.proto` only, and is answered there); knowledge-base/legal/audits/2026-12-counsel-review-14892-pr1.md (2026-12-28, PR #14898 (#14892): trigger 2 above fires on the merge of that PR, for one more refused address, its refusal line and the marker in memo section 18 item 1, and is answered there); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr14924.md (2026-12-29, PR #14924 (#11637): trigger 2 above, on the merge of that PR, for the unreadable-flag rule and the legal texts that go with it; answered there); knowledge-base/legal/audits/2026-12-counsel-review-14892-pr4.md (2026-12-29, PR #14894 (#14892): trigger 2 above fires on the merge of that PR, for GraphQL reads that are checked, rewritten and sent with the credential, their refusal lines, memo section 19 and notice `b11-v4`, and is answered there); knowledge-base/legal/audits/2026-12-counsel-review-14893-phase1.md (2026-12-29, PR #14940 (#14893): trigger 2 above fires on the merge of that PR, for one more report, four more refusal subreasons and the marker in memo section 15 item 8, and is answered there); knowledge-base/legal/audits/2026-12-counsel-review-14436-repin.md (2026-12-28, PR #14883 (#14436): triggers 1 and 2 above fire on the merge of that PR; answered there and in the addendum of 2026-12-28 below); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15032.md (2026-12-30, PR #15032 (#11637): trigger 2 above fires on the merge of that PR, on 'changes a legal statement' only, for two markers in the LIA; answered there); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15038.md (2026-12-31, PR #15038 (#11637): trigger 2 above fires on the merge of that PR, on 'changes a legal statement' only; answered there)"
addendum_2026_12_28: "PR #14883 (#14436), conditioned on its merge (void if unmerged): trigger 1 fires, because the injector moves from v0.56.0 to our own build v0.65.0-soleur.1. The CLO re-check recorded on #13946 is PART DONE. The new image is published and verified (2026-12-29). Green rows on the final head, the deploy and one correction in the next notice version are owed. The signed body is unchanged. No flag-on is covered."
addendum_2026_12_30: "PR #15033 (#14436), conditioned on its merge (void if unmerged; flag stays 0): trigger 2 fires, because the dispatcher logs one new line and two new fields, memo markers change legal statements, and a session whose first start failed can get its chain on a second start. The hook also removes X-Idempotency-Key and checks the body it sends on, the injector's deny list grows, and at most two sessions per server hold a chain at once. Trigger 1 does not fire: the pin does not move. The signed body is unchanged. No flag-on is covered."
---

# Counsel review audit - #11637 PR-3e (PR #14745): CLO Counsel Review Attestation

This attestation is required by DPIA memo section 18 item 12 and by ship Phase 5.5 for `brand_survival_threshold: single-user incident`. It covers the CLO rulings filed under `rulings/` in the spec directory `feat-one-shot-11637-pr3e-broker-read-surface` (below `knowledge-base/project/specs/`, or its `archive/` after the merge).

**Disclaimer.** Internal CLO-agent attestation on draft material. It is not legal advice, and no outside counsel has reviewed it. The operator retains an optional veto.

**What changes.** With the broker on, the approval hook gives one of three answers: attach the credential, send the request on without one, or refuse. Reads by repository id and Git LFS downloads of the session's own repositories get the credential. A session whose broker is refused can still reach GitHub without a token from Soleur. The flag is off, so none of this runs in production.

## 1. What was read and run

- **Head and base.** `git rev-parse HEAD` gave `6bf9ed712ecc275ea3b516ef891331feb299cc00`. `git merge-base origin/main HEAD` gave `a6fb2cd4cf8aef3a419c38732791d58a8f220057`, which `git ls-remote` also gave for main. PR #14747 merged on 2026-12-27 at 01:25 UTC from head `2ca494aba0`, the head the CLO ruled on.
- **Issues** (`gh issue view`, 2026-12-27): #11637, #13871, #13946, #13618 and #14436 are open.
- **Tests run by the CLO at the head read:** 14 files, 1437 tests, all passed. They are `b11-notice-version`, `classify`, `intercept`, `verdict-freeze`, `dark-boundary`, `vend-body-no-leak`, `line-scrub`, `protocol`, the iron-proxy `handler` and `hook-service`, `legal-doc-consistency`, `cc-dispatcher-real-factory`, `iron-proxy-image-pin` and `copy-deck`.
- **Reported by the lead agent, not re-run:** 5854 tests in 133 files, `tsc` and lint at `f584172264`; a review with 0 open P1 or P2.
- Code is cited by symbol or test title.

## 2. Dark posture

| Control | Read | Result |
|---|---|---|
| `FLAG_CREDENTIAL_BROKER`, `soleur/dev` | by the CLO, `doppler secrets get`, 2026-12-27T01:38:39Z | `0` |
| `FLAG_CREDENTIAL_BROKER`, `soleur/prd` | same | `0` |
| Flagsmith `credential-broker` (id 317934) | by the CLO, `flag-list` script, same time | `default_enabled: false`; segment overrides dev `[]`, prd `[]` |
| PA-43 tables | by the lead agent, see "Notice" below | 0 rows |

**Notice.** `b11-v3` is a new version, so nothing here depends on whether anyone received `b11-v1` or `b11-v2`. Admission requires the exact current version. On 2026-12-27 at 01:37 UTC, a read-only count by the lead agent of this session (a `BEGIN TRANSACTION READ ONLY` database session) found 0 rows in `credential_broker_b1_workspaces`, `credential_broker_b1_personnel` and `credential_broker_b11_notices`, in dev and in prd. Once PR #14745 is merged the text of `b11-v3` is not edited; any change takes the next version. The first delivery records the git blob hash of the text sent.

## 3. Version of the injector

**Version proven.** This attestation rests on iron-proxy v0.56.0, index digest `sha256:727da0cc35a6d73ed2913a38d56c4b9b4476c075149492e4fbf75552e83361ff`, the version `iron-proxy-image.provenance.md` pins on main at the attested head. `egress-chain-measure.yml` run [52037938849](https://github.com/jikig-ai/soleur/actions/runs/52037938849) on `f584172264` finished green with all 43 session rows and 31 probe rows run. It proves nothing about any other version. The probe on v0.65.0 counts for no gate.

**Known vulnerabilities.** On 2026-12-26 the pinned version has 2 open advisories and fixable critical and high CVEs (2 critical, 55 high; daily watch run 51951702062). They do not block this merge: the flag reads 0 in dev and prd, no Flagsmith override is on, and no production path starts the injector while the flag is off. PR #14745 changes neither the pin nor the flag. They block any flag-on in production, the gate B-2 run included.

**Order.** L13 first required the re-pin of #14436 on main. The owner lifted that condition on 2026-12-26, in these words: "yes", typed in answer to "Do you want me to merge PR #14745 into main on iron-proxy v0.56.0 once the final review pass, local checks, CLO sign-off and QA pass, which deploys the web app with the broker flag off, and leave the proof on the new version as a condition for turning the flag on?" The words are recorded in `decision-challenges.md` of the spec directory; the CLO has them from that record and from the lead agent. L13 was amended by the CLO ruling of 2026-12-26.

**Re-opens.** Any change of the iron-proxy version re-opens this attestation. It is answered by the re-check recorded on #13946.

**Step 5 of the order (a green run on the final head) is met for this attestation, on one condition.** The CLO read the run's log: each of the 74 rows reports `verdict=pass`, `b3-real-output-scrub` and `core-dump-limits` among them. After `f584172264` no server, infra, workflow or legal file changed. The later commits change ADR-325, a learning, a review-skill reference, the copy deck and one run id in `iron-proxy-image-pin.test.ts`. Step 7 still requires the run on the last head (C2).

## 4. The legal texts against the code

### DPIA memo, section 18 and its markers

File: `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`

| Statement | Checked against | Result |
|---|---|---|
| 18.1: three answers; any error refuses | `BrokerVerdict` in `intercept-contract.ts`; `handleTransformRequest` and `guardRequestReply`, whose default and catch arms reject | True |
| 18.1: most other reads on three hosts go on without a credential; the listed ones are refused | `forwardOr`, `neverForwards`, `FORWARD_HOSTS`, `classifyRequest` | True; see VC-1 in section 6 |
| 18.1: five headers removed on a forward; four removed and `Authorization` replaced with the credential | `FORWARD_STRIPPED_HEADERS`, `STRIPPED_HEADERS`, the `inject` arm of `handleTransformRequest` | True |
| 18.1: GraphQL and WebSocket upgrades refused | `matchPolicy`, `framingFault` | True |
| 18.2: a forward and a credentialed read write no vend line and no approval row | `audit.vended` is called only in `decideVend`, after an approval is consumed; the `forward` arm of `createInterceptor` | True |
| 18.2, 15.4: the scrubbed line reads host, status and method from `audit`; a 401 on an inject host is logged at warn, once in 5 minutes per host and method; no new field | `scrubChildLine`, `AUDIT_KEYS`, `isDue`, `github401LoggedAt`, `MIRROR_DEBOUNCE_MS`; test "a 401 from an inject host is logged at warn, whatever level the child gave it; no other status and no other host is" | True |
| 18.2: `refused-session-egress` holds conversation id, stage and a boolean, at info | the `log.info` call beside `uncredentialedGithubReads` in `cc-dispatcher.ts` | True |
| 18.3: reads by numeric id; Git LFS batch for a download only; one kept copy per extension | `matchPolicy` (`repository-id`), `isLfsDownloadBatch`, `infra/lfs-get.sh` | True |
| 18.4: the uncredentialed hosts | `BROKER_LIVE_UNCREDENTIALED_DOMAINS` | True |
| 18.5, 18.9: which refused sessions stay open, and what ends them | `OPEN` and `uncredentialedGithubReads` in `cc-dispatcher.ts`; `resolveBrokerPosture`; session rows `refused-open-reads` and `refused-open-web-off` | True. That the forwarder ends at the next dispatch rests on the reading of the code for the review ruling; it was not read again |
| 18.6: `_method` in a query value no longer refuses on GET and HEAD, in a key it does; the changes are listed | `isMethodOverrideQuery`, `keyHoldsMethod`, `verdict-freeze.test.ts` | True |
| 15.8, 15.10, 15.11: ids in the handshake; stand-in replaced on path rules; the configuration file | `ChannelSessionSchema`, `secretsPathRules`, `renderInjectorConfig`, `writeSecret` (mode 0600 under `EGRESS_CHAIN_ROOT`) | True |
| 15.2: what a live row and the other replies carry | `liveRow`, `createOutcome`, `consumeResult` in `protocol.ts` | True |
| 18.12: no trigger of section 9 fires, conclusion unchanged | the rulings of this PR, and the changed text against the points above | Confirmed |

The markers stand at section 2, Q-1 (section 6), gate B-10 (section 7), R3 and R6 (section 8), section 15 items 2, 4, 8, 10 and 11, section 16 item 4 and section 17 item 8, as the frontmatter key says. Each leaves the older text as written.

**Verdict:** approved as written.

### Internal notice `b11-v3`

File: `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`

- Sections 1.1, 1.2, 1.4 and 2.7 say in plain words what the table above confirms. The bullet on the hook and the configuration file matches `renderInjectorConfig`, the forwarder sign-in included.
- The gateway fields match `logformat soleur_json` in `egress-gateway-squid.conf`. The shorter database record matches register PA-37 (c) and (d).
- The exception for an unreadable flag matches `resolveBrokerPosture`, which returns `OFF` when the read fails and the environment mirror is 0.
- `B11_NOTICE_VERSION`, the frontmatter and every place that names the current version read `b11-v3`.
- The covenant in section 1.3 is byte-identical to the one on main.

**Verdict:** approved as written.

### LIA section 9, register PA-43 and compliance posture

- The LIA note is the text ruled on 2026-12-27. The stores gain no column, purpose, reader or retention change, and no migration changes.
- PA-43 gains four version-token markers and nothing else. PA-2, PA-8, PA-37 and PA-38 wait for gate B-8.
- The posture comment and row match the memo. The duty to drop the version token from the GDPR Policy and the DPD stands.

**Verdict:** approved as written.

### What did not change (gate A-4)

`git diff --name-only origin/main...HEAD` lists no file under `docs/legal/`, its published mirror, `apps/web-platform/lib/legal/` or `apps/web-platform/supabase/`, and not `web-egress-disclosure.ts`. DPA Schedule 4 item 18 is untouched. Gate A-4 holds.

## 5. Earlier attestations

- **PR-3b1**, trigger 2 fires on the merge of PR #14745: `isMethodOverrideQuery` and `classifyRequest` refuse less and attach the credential to more. Answered by section 4: a `_method` in a query value on GET and HEAD, the reads sent without a credential, reads by id and Git LFS downloads. Its counsel condition C1 is replaced for query values on those two methods only.
- **PR-3b2**, trigger 1 fires for the same reasons. No hook, router or proxy line gains a field that section 15 item 4, as marked, does not list. `refused-session-egress` is a dispatcher line, recorded in section 18 item 2.
- **PR-3c**, triggers 1 and 4 fire: legal files change, and the notice version moves on to `b11-v3`. Answered by section 4.
- **Correction to the PR-3c attestation.** Its bullet on `"credential-vend vended"` says "reads included". That was wrong when it was signed: at `3e75b6535a` too, the line was written only after an approval was used. A read writes none. The signed body stays as it is; its `later_review` key points here.

## 6. Known points, weighed

**VC-1, one address shape that is not refused.** `GET https://github.com/a/b/c%3Bx.git/git-receive-pack%20` goes on without a credential. The CLO reproduced it with `classifyRequest` at the head read. ADR-325, PR-3e item 1, and item 6 of `clo-attestation-notes.md` say that such an address never forwards. For this shape (three path parts, an escaped mark in the `.git` part and another in a later part) those two sentences are not true.

- **The notice and the memo stay true.** The notice says that "most" other reads are sent without a credential. Memo 18.1 refuses an address that is on the Git LFS API or is a git endpoint. A GitHub repository address has two parts, owner and name, so an address with three is neither. The two-part addresses that the CLO tried with such marks, for the session's own repository and for another one, are refused.
- **No one is put at risk by it here.** It is a GET, and no credential goes with it. With the flag off it does not run.
- **Accepted for this merge.** It need not be fixed first. It blocks any flag-on, dev included (C3). The fix must make the ADR sentence true, or the sentence must be corrected. How GitHub answers the address was not measured.

**VC-2, the marker in memo section 6.** Confirmed. It is edit K6 of `rulings/clo-review-ruling.md`: Q-1, which K6 names, stands in section 6. Its present wording is edit M2 of `rulings/clo-merge-14747-ruling.md`. The markers in section 2, section 7 and section 8 are K4, K1, and K5 with K2. The plan's "Exceptions" line is too short; that is a working record and changes nothing here.

**Refusal lines without a bound.** No legal text claims one. Any later bound that drops, merges or samples the line comes to the CLO first.

**Signed links.** Their lifetime and storage host are not measured, and no text gives a number. The measurement is owed before any flag-on.

## 7. Records owed on #13946 at the merge (C3)

1. The conditions of `rulings/clo-pin-hold-ruling.md` section 3: the re-pin deployed, the vulnerability bar, the green rows on the new version, gate A-5 again, the CLO re-check, B-2 after all of these, and the routed alert of the daily watch.
2. VC-1, blocking before any flag-on, dev included.
3. The measurement of one Git LFS, one Actions log and one Actions artifact link, without recording a link.
4. `b11-v3`, not `b11-v2`, recorded for every member, and its text frozen with its blob hash at first delivery.
5. The version token dropped from the GDPR Policy and the DPD before the first notice row is written.
6. The refusal lines without a bound, and the missing production signal of `lfs-get`.
7. Before state C: the stale toggle copy (gate C-4) and residual R9.

The lead agent's draft comment for #13946, as read on 2026-12-27, holds all seven.

## 8. Not verified

- CI and the measurement on the last head: still to finish (C1, C2).
- The database count and the owner's words: taken from the lead agent and the repository record.
- The live answers of GitHub, and the behaviour of any iron-proxy version but v0.56.0.
- Retention at Better Stack and Sentry, and the visibility of the two container packages: not read again.

**Overall: CLEAR for the merge of PR #14745 with the broker flag off, subject to C1 to C5.** It covers no flag-on.

## Addendum, 2026-12-28 (#14436, PR #14883): the injector's version changes

Ruled by CLO agent, 2026-12-28. Appended; the signed body above is not edited. It takes effect on the merge of PR #14883 and is void if that PR does not merge. The PR is a draft at this date. Amended 2026-12-29 and 2026-12-30, before the merge: the table gives the state on 2026-12-30.

**Triggers.** Trigger 1 fires on that merge: the injector moves from v0.56.0 to `v0.65.0-soleur.1`, our own build of the unmodified upstream commit `aa1d2c01e931209b533f764acf0dc306b1143f90` (three commits after v0.65.0). Trigger 2 fires with it, on its last limb only: the DPIA memo gains markers and section 20, and the header of `transform.proto` names the new commit. In our own code, nothing is refused less, attached to more, sent or logged more. What the injector itself does differently falls under trigger 1 and is described in the dependency review (`knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md`). The one code change under `server/` adds `require_tls: true` to each `secrets` rule, which attaches the credential to less.

**What section 3 now covers.** "Version proven" stands for v0.56.0 and for nothing else. It is no proof for the new version.

**The re-check, against the list on #13946.**

| Condition | State on 2026-12-30 |
|---|---|
| Memo section 18, its markers and the notice read against the new version | Done by reading on 2026-12-28, at head `688dacc64d8f1ce464793eca25449622750ff10f`. No sentence of `b11-v3` became false. After main brought PR #14894, PR #14940 and PR #14924, memo section 19, their markers and notice `b11-v4`, the current version, were read on 2026-12-30 at head `fc03a93e1d`. One sentence of `b11-v4` is too wide, with v0.56.0 too; the next notice version corrects it before any flag-on. See memo section 20 items 3 and 4 (d) |
| `require_tls` on every rule, with a test | Done: `renderInjectorConfig`; the exact rules in `egress-chain.test.ts`; the rows `plain-http-refused` and `require-tls-plain-http` passed in run 52574143962. Memo section 20 item 6 says what they show and what they do not |
| Every probe and session row green on the final head | Owed. The newest run that the CLO read is 52690955042 of 2026-12-30 at head `fc03a93e1d`: 32 of 32 probe rows and 48 of 48 session rows, the three GraphQL rows of PR #14894 included. At least the commit of this amendment follows. Earlier green runs, with 45 session rows: 52574143962 and 52577289861 |
| Gate A-5 again: mirror run, verify run at least three hours later, packages private, dependency and licence review | Done on 2026-12-29, with effect from the merge. Mirror run 52495373986 and `verify-candidate` run 52559541572, 6 h 01 min later, are green, and the package `iron-proxy` read private in both. The corrections to the review were applied on 2026-12-28. The CLO read both logs and the corrections on 2026-12-29 |
| The re-pin on main and deployed | Owed |
| No open advisory and no fixable critical or high finding, or a written ruling | Owed on merge day. The `rehearse` run 52202035801 of 2026-12-28 is reported on #14436 as reading 0; the CLO did not read that scan. The scan in mirror run 52495373986 of 2026-12-29 reads `total=0`, and watcher run 52584013693 of the same day reads 0 findings and no open advisory (both logs read by the CLO). Neither replaces the reading on merge day |

**What closes it.** Once all rows of the table are done, the CLO adds one dated line here with the run ids and says that the re-check is done. Until that line stands, trigger 1 is answered for the merge only, and no flag-on in production may rest on this attestation. VC-1 (section 6) and the other records of section 7 stay open.

## Addendum, 2026-12-30 (#14436, PR #15033): one more removed header, one more start, a longer deny list

Ruled by CLO agent, 2026-12-30. The signed body is not edited. Takes effect on the merge of PR #15033; void if unmerged. Read by the CLO on 2026-12-31 at head `6b28d297c2a2671c6e1c6d56971385f1bc8e7ecf`: discharged for the merge, with the flag off. Trigger 2 fires on "logs more" and on "changes a legal statement". Read strictly, it also fires on "refuses less" and "attaches the credential to more", for one case only: a session whose first start failed can now get its chain. `STRIPPED_HEADERS` gains `x-idempotency-key`. The dispatcher can start a chain a second time; it then writes `spawn-retry`, or `spawn-step-failed` with `attempts` and `reason` (memo section 15 item 4). The injector's deny list grows. For a request in a live chain, nothing is refused less, nothing more is sent to GitHub, and no request gets the credential that did not get it before. A session that gets its chain on the second start has the same admission, token, repositories and rules as on the first, so the outcome does not change. This also answers the same limbs in the audits whose `later_review` points here. Two changes refuse more. First, `guardRequestReply` now also refuses a request when the body it would send on is not, byte for byte, the one that came, or when the one that came is over 3 MiB. A GraphQL read is still compared with the body that its verdict wrote. The hook already refuses a body over 3 MiB earlier, so this is a second check, and it adds no log field. Second, at most two sessions per server hold a chain at once, where it was four. One more session gets the existing refusal (`spawn-failed`, step `chain-cap`), with no new field. What such a session can still reach is in memo section 18 item 5. Row 18.1 of section 4 gives the counts at its head read; from this merge they are six on a forward, and five beside the replaced `Authorization`. Trigger 1 does not fire: the pin does not move. The same PR adds the recipe `v0.67.0-soleur.1` and names it as `candidate`. That publishes nothing, and it answers triggers 1 and 3 of the re-pin audit for this PR only. Notice `b11-v4` section 1.1 then misses one header name. Less is sent than it says, and the next version adds the name before any flag-on. Notice `b11-v4` section 1.2 then misses one line and two fields; the next version adds them before any flag-on. No flag-on is covered.

## Addendum, 2027-01-01 (#14436): the injector moves to `v0.67.0-soleur.1`

Ruled by CLO agent (2026-12-30 rulings L1, L3, L4, L5, L6 and third ruling; finalized in the new audit file at the whole-PR read of `feat-iron-proxy-pin-v067`). Appended; the signed body above is not edited. Takes effect on the merge of the `feat-iron-proxy-pin-v067` pull request; void if unmerged.

**Triggers.** Trigger 1 fires on that merge: the injector moves from `v0.65.0-soleur.1` to `v0.67.0-soleur.1`, our own build of the unmodified upstream commit `8c03328e7be5884f43b12afd72e83c7114ba8100` (tag `v0.67.0`). Trigger 2 fires on its last limb: the DPIA memo gains markers under section 20 items 1, 4 (d) and 7 plus section 21, PA-44 (f) reflects the owner's 2026-12-30 decision on the `v0.56.0` copies, and `transform.proto`'s header names the new commit. In our own server code, only comment wording changes (removing "cuts" in `proto.ts` and `translate.ts`).

**Re-check.** The re-check of section 18 item 10 / memo section 20 item 4 is owed again for `v0.67.0-soleur.1` (green measurement on the final head, publishing and verification, whole-PR CLO read in the new audit file `2027-01-counsel-review-14436-repin-v067.md`, deploy, and the next notice version `b11-v5` with the L1 sentence). No flag-on is covered.
