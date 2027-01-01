---
title: "Counsel review audit - #14436 re-pin (the injector moves from upstream v0.56.0 to our own build v0.65.0-soleur.1, dark): CLO Counsel Review Attestation"
type: counsel-review
date: 2026-12-28
final_read: 2026-12-30
issue: 14436
pr: 14883
related: [11637, 13946, 13322, 14790, 14828, 14829, 14859, 14892, 14893, 14894, 14924, 14940]
head_read: "fc03a93e1dde5b5ab230c912230fdf37d95fdb99, plus the CLO's own uncommitted edits of 2026-12-30 that section 1 names"
merge_base: "13c35752cc988b9d80953742b96140b0e98c1e8a (the merge of PR #14924; main at the time of the read)"
second_head_read: "26869027f5cdc4755c39cc9b0ffcd84801be8f38 (2026-12-29, merge base 31f3b304600ec3bf42c59f5b04fff0558075f162), plus the CLO's edits committed as c25167ed5c"
first_head_read: "688dacc64d8f1ce464793eca25449622750ff10f (2026-12-28, merge base 9db08b09f9f1cf3aae53ab5a697b455717a98c32)"
status: "CONDITIONAL (final read done again on 2026-12-30, after four merges of main: the texts and records pass; the merge is not cleared until the merge-day readings of section 8 are done)"
signed_off_at: null
reviewed_by: "CLO agent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel."
disposition: "BLOCKED for the merge of PR #14883 until M8 is met, the five readings of section 8 are done on the day of the merge, each reads as stated there, and all are in one comment on the pull request. From then on the merge is DISCHARGED under this file, with no further CLO read and no edit here. Any other reading keeps it BLOCKED and comes back to the CLO. This file covers no flag-on. Internal CLO-agent review of draft material, not external legal advice."
brand_survival_threshold: single-user incident
pre_merge_conditions:
  - "M1 - egress-chain-measure.yml is green on the final head: runner-build, premise-probe, session-rows and release-fetch-preflight, with every row run and passed on the new binary. The run is cited in the pull request, and MEASURED.run in iron-proxy-image-pin.test.ts names a run instead of 'pending'. STATE 2026-12-30: met at fc03a93e1d (run 52690955042, 32 probe and 48 session rows); the run on the final head and its citation are owed (reading R1)."
  - "M2 - The image is published by a mode=mirror run that the owner's typed go covers, and a mode=verify-candidate run at least three hours later is green: both index digests equal the pin, both signatures verify, GHCR reads private. Both run ids are in the provenance file. Items 1 and 2 of #14828 are on main before the owner is asked. STATE 2026-12-29: MET."
  - "M3 - The watcher or the build scan reads 0 fixable critical, high and unknown findings and no open advisory on the merge day. Only the owner may accept less. STATE: merge day (reading R2). It read so on 2026-12-29."
  - "M4 - Corrections K1 to K4 of section 4 are in the dependency review and in the MIT notices file. STATE 2026-12-29: MET."
  - "M5 - FLAG_CREDENTIAL_BROKER reads 0 in dev and prd, with no Flagsmith override of credential-broker, at the merge. STATE: merge day (reading R3). It read so on 2026-12-29, except that identity-level overrides were not read."
  - "M6 - The GHCR packages iron-proxy and soleur-web-platform both read private at the merge. STATE: merge day (reading R4). Both read private on 2026-12-29."
  - "M7 - The CLO reads the final head again and changes the status of this file. Until then the pull request stays a draft and auto-merge stays off. STATE: read on 2026-12-29, and again on 2026-12-30 after the merges of main. M7 first said 'after M1 to M6'; three of those can only be read on the merge day, so the CLO replaces a second read by the fixed readings of section 8. Reading R5 holds the head to what was read."
  - "M8 - The text of section 9 is on #13946 before the merge. STATE: owed, by the lead agent."
re_evaluation_triggers: "1. A commit after the head read that changes the pin, the recipe, a licence or legal statement, a file under apps/web-platform/server/ or infra/, or a record of section 2. Excepted: what reading R5 allows. OR 2. A public copy of the image, of the binary or of the web application image: a package that reads public, an Actions artifact, an Actions cache entry or a release asset. OR 3. A new recipe or any other change of the injector's version. OR 4. FLAG_CREDENTIAL_BROKER set to anything but 0, or any Flagsmith override of credential-broker. OR 5. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel)."
later_review: "PR #15010 (#14436), ruled by the CLO agent on 2026-12-30: trigger 1 above fires on the merge of that PR, for the row upstream_reviewed (v0.65.0 to v0.67.0) of the provenance file only, and is answered here. The pin, the recipe, the image, the licences and every statement of section 2 stay as they are, so the outcome does not change and no flag-on is covered. From that merge, the server/ and infra/ limb of trigger 1 covers only files that carry, configure or describe the injector, its image or the credential broker, and a change of the row upstream_reviewed alone does not fire it. A new pin still fires triggers 1 and 3.; knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3e.md (2026-12-30, PR #15033 (#14436): triggers 1 and 3 above, on the merge of that PR, for one more removed header, two log fields, one log line and the memo markers, the new recipe and the candidate row; answered in its addendum of that date); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15032.md (2026-12-30, PR #15032 (#11637): trigger 1 above fires on the merge of that PR by its letter only, on 'a legal statement', for two markers in the LIA; the pin, the recipe, the image and the licences do not change; answered there); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15038.md (2026-12-31, PR #15038 (#11637): trigger 1 above fires on the merge of that PR, for a legal statement and memo markers only; the pin, the recipe, the image and the licences do not change; answered there); knowledge-base/legal/audits/2027-01-counsel-review-14893-phase2.md (2027-01-01, PR #15098 (#14893): trigger 1 above fires on the merge of that PR, by its letter only, for files under server/ and infra/; the pin, the recipe, the image and the licences do not change; answered there)"
---

# Counsel review audit - #14436 re-pin (PR #14883): CLO Counsel Review Attestation

Answers trigger 1 of `2026-12-counsel-review-14436.md` and trigger 1 of `2026-12-counsel-review-11637-pr3e.md`. It is AC17 of the plan.

**Disclaimer.** Internal CLO-agent review of draft material. It is not legal advice, and no outside counsel has reviewed it. The operator retains an optional veto.

**What changes.** The injector moves from upstream's v0.56.0 image to `v0.65.0-soleur.1`, our own build of the unmodified upstream commit `aa1d2c01e931209b533f764acf0dc306b1143f90` (three commits after v0.65.0). Every `secrets` rule also asks for `require_tls: true`. The measurement jobs rebuild the binary from the recipe, so no job reads iron-proxy from Docker Hub.

**State on 2026-12-30.** The image is published and verified. Main has been merged in four times since the read of 2026-12-29 (PR #14706, #14894, #14940 and #14924, with what lay between them). The measurement is green on the head read. The pin on `main` has not moved, and the pull request is a draft.

**Not touched: lawful basis, consent, retention and the LIA.** There is no new personal data, category, recipient, processor or transfer. The diff has no file under `docs/legal/`, its published mirror, `apps/web-platform/lib/legal/` or `apps/web-platform/supabase/`. This pull request does not change the internal notice, whose current version is `b11-v4` since PR #14894, or the Article 30 register.

## 1. What was read and run

**Final read, 2026-12-30, after the merges of main.** Why it was needed: main and this pull request had changed the same places in ADR-325 and the DPIA memo, so reading R5 of 2026-12-29 did not hold.

- **Diff:** `git diff 13c35752cc...HEAD` at `fc03a93e1d`, and how the lead agent resolved the conflicts of the four merges. In the legal files, every line of main is unchanged; this pull request only adds lines, and entries at the end of two `later_review` lists. Our memo addendum moved from section 19 to section 20.
- **Unchanged since 2026-12-29:** the pin and its record, the recipe, the fetch script, the dependency review and the notices file. Main changed two things beside them: the version of `cloudflared` in the mirror workflow, and a licence file of `graphql` in the app `Dockerfile`.
- **Code:** `renderInjectorConfig` puts `require_tls: true` on all five rules, the new one for `POST /graphql` included. That is still the only code change under `apps/web-platform/server/`; the rest there is comments.
- **Texts of main, read against the new version:** memo section 19, the markers of PR #14894, #14940 and #14924, and notice `b11-v4` sections 1.1 and 1.2. The result is in memo section 20 items 3 and 4.
- **Run 52690955042, with its log:** all four jobs green at `fc03a93e1d`; 32 of 32 probe rows and 48 of 48 session rows passed, none skipped; the binary sha256 is the pin's in every job; the release fetch read the published image at GHCR by its digest. Runs 52630364584 (`0ec8de6545`) and 52669929924 (`78baa26e27`): the same counts, all passed.
- **Upstream's source** at both commits: `internal/proxy/proxy.go` and `internal/transform/audit.go`, for the refusals before the hook. This corrects one point of 2026-12-29 (next list, last bullet).
- **Live state, about 06:10 UTC:** both GHCR packages read `private`; those three runs have no Actions artifact; no Actions cache key names the injector or iron-proxy.
- **Tests run by the CLO** in the worktree, with the CLO's edits in place: 3 files, 677 tests, all passed (`iron-proxy-image-pin`, `egress-chain` and the notice version).
- **Edited by the CLO:** this file; memo section 20 with its frontmatter key and three of its markers; the PR-3e addendum; and a pointer to this file in the four attestations that section 5 names last.

**Read of 2026-12-29.** Its numbers stand for that day.

- **Diff:** `git diff origin/main...HEAD` at `26869027f5`: infra, server, `Dockerfile`, workflows, ADR-325, the dependency review, the runbooks and the legal records. The recipe, the build script, the mirror engine and the cosign identities have not changed since the first read. The merges of main before it are not reviewed here.
- **Runs, with their logs:** 52577289861 and 52574143962 (measurement), 52495373986 (mirror), 52559541572 (verify-candidate) and 52584013693 (watcher on this branch).
- **Licence files:** five module archives read again from `proxy.golang.org` (section 4).
- **Tests run by the CLO** in the worktree, with the CLO's edits in place: 4 files, 692 tests, all passed (`iron-proxy-image-pin`, the adapter's `types`, `egress-chain` and the notice version).
- **Live state, about 18:20 UTC:** both GHCR packages read `private`. The four measurement and publishing runs have no Actions artifact. No Actions cache key names the injector or iron-proxy. The assets of the 30 newest releases hold no binary.
- **Edited by the CLO:** this file, memo section 20 with its frontmatter key and the marker under section 15 item 12, and the table in the PR-3e addendum. They now say which limbs are met.
- **Review notes left open:** the 18 P3 notes of the last fix round were read. None makes a legal statement false. One has a legal side: the "Undo" list of the runbook does not name `transform.proto`. After a rollback its header would name the wrong source commit, so a rollback must restore that header too.
- **New behaviour of the binary, not measured:** the dependency review names three changes that reach a session. None makes a sentence of the DPIA memo or of notice `b11-v3` false (memo section 20 item 3). They stay open on #13946 for any flag-on. **Corrected 2026-12-30:** the 400 for a path with a dot segment is not new. By upstream's source, v0.56.0 already answered so, before the hook. New are wider forms, more such checks, and the injector's own log line for each.

**First read, 2026-12-28, at `688dacc64d`.**

- **Diff:** `git diff origin/main...HEAD`. PR #14859, which was open at the time, was part of it and was not reviewed here.
- **Upstream at the source commit:** `transform.proto`, `LICENSE`, the file list, the comparison with v0.65.0, `internal/hostmatch/rule.go` and `internal/config/upstream_proxy.go`.
- **The binary:** a local build whose sha256 equals the pin's `bbb2bf42d865da33247276affc28f525f15060d61a1d1f195aa4f27b07257dc1`.
- **The 87 linked modules:** each licence class of the table against the root licence texts, and the module archives from `proxy.golang.org`, searched for licence files in subfolders and for prebuilt files.
- **Tests:** 17 files, 1636 tests, 1635 passed. The one failure was Guard 3 of `iron-proxy-image-pin`, on a staged file that no longer names the image.

## 2. The statements against the files

| Statement | Checked against | Result |
|---|---|---|
| Provenance: digest, tag and binary sha256 are those of the recipe | `v0.65.0-soleur.1.env`, `fetch-iron-proxy-binary.sh`, the app `Dockerfile` | True |
| Unmodified upstream commit, three commits after v0.65.0 | Upstream's comparison reads 3 ahead; the recipe and `Dockerfile` apply no patch | True |
| `transform.proto`: the text below the header is unchanged; upstream has no NOTICE file at that commit | Identical from `syntax` on to upstream's file and to main's; upstream's file list holds only `LICENSE` | True |
| ADR-325, provenance: nothing reads iron-proxy from Docker Hub | Test mode of the fetch script calls `iron-proxy-build.sh`; `upstream_repo` is gone; the guard refuses a Docker Hub name in the fetch script and in the measure workflow | True from the merge |
| No copy in an Actions artifact or cache | No upload, cache or `setup-go` step in the mirror, measure and watch workflows; the runner build does not push; the live lists of 2026-12-29 (section 1) | True |
| Provenance, publishing record: digests, signatures, identity, scan, visibility, times and gap | The logs of runs 52495373986 and 52559541572 | True |
| ADR-325 and memo section 20 item 6: when a stub hook refuses a plain-HTTP request inside a CONNECT, the injector opens no connection | The row `require-tls-plain-http` in run 52577289861: `403, 0 connections` | True for that form only, as both texts say |
| ADR-325: with `require_tls` the rule does not match a request that did not arrive inside TLS | `MatchesRequest` in `rule.go`; `renderInjectorConfig` | True. The probe row `require-tls-plain-http` shows it on the pinned binary: with the key the token stays out, without it the token goes out |
| Dependency review: 87 linked modules, their counts by licence, none under GPL, LGPL or AGPL | The module list of the binary and the root licence texts | True, with K1 to K3 applied |
| Dependency review: three modules with prebuilt WebAssembly, size and sha256 of `core.wasm` | The module archives; all four files are found byte for byte in the binary | True |
| MIT and PostgreSQL notices: each text is unchanged | All 18 MIT texts equal the licence file read for that module (2026-12-28); the PostgreSQL text equals `internal/cparser/COPYRIGHT` (2026-12-29) | True |

## 3. Licences: what binds now, and what binds if a copy becomes public

The recipe, the notices and the source references are in a public repository. None of them is a copy of the binary.

| Part | While every copy is private | If a copy becomes public |
|---|---|---|
| Apache-2.0 modules and their NOTICE files | Nothing more. Section 4 applies to distribution | The licence text, and the notices of the Apache modules that have a NOTICE file: aws-sdk-go-v2, smithy-go, wazero, grpc and yaml.v3 |
| BSD modules, and the Go standard library | Nothing more. The terms apply to redistribution | Each copyright notice and licence text with the binary |
| MPL-2.0, the 11 `hashicorp` modules | Nothing more. Section 3 applies to distribution | Section 3.2: the source of these modules at the linked versions is available, and recipients are told how to get it |
| MIT modules | The text asks for its notice in all copies. The notices are kept in this repository; the image itself does not carry them. Accepted as a low risk | The notices go with the copy itself |
| PostgreSQL code in `libpg_query.so` | Its licence also says "in all copies". Same treatment as MIT, so its notice joins the file (K2) | The notice goes with the copy itself |
| `core.wasm` (1Password's prebuilt core) | Nothing more. The module's licence is MIT. What third-party code is inside is not known | No public copy before its third-party notices are known, or it is left out of the build |
| Base image packages, some GPL-2.0 or MPL-2.0 | Nothing more | Their source duties too |

- **A public copy needs a new CLO ruling first** (L3, L6 (b)). This list is what that ruling has to settle. It is not a permission.
- **The web application image counts as a copy.** The app `Dockerfile` puts the binary into it, without iron-proxy's `LICENSE` or any of these notices. So the same rule holds for `jikig-ai/soleur-web-platform`: it stays private.

## 4. Corrections in the two files this review does not own (M4): met

- **K1. Dependency review, licence table: parts under another licence.** The table reads the root licence file of each module. Four modules also hold linked packages under BSD-3-Clause with their own licence file: `aws-sdk-go-v2` (`internal/sync/singleflight`), `smithy-go` (`internal/sync/singleflight` and the `stdlib` JSON package), `go-jose/v4` (`json`) and `golang-lru/v2` (`simplelru/LICENSE_list`). Name them.
- **K2. PostgreSQL.** The `go-pgquery` module also carries a PostgreSQL copyright file (`internal/cparser/COPYRIGHT`), and `libpg_query.so` is built from that code. Say so in the dependency review, and add that text to the notices file.
- **K3. The Go standard library** (Go 1.27.5, BSD-3-Clause) is linked too and is no row of a module list. Add one sentence.
- **K4. `core.wasm` and the bus factor.** Add that the third-party contents of `core.wasm` are not known, so the MIT file of the module does not settle them. Replace "The bus factor of 1 ... unchanged" with words that say it was not measured again.

**Checked by the CLO on 2026-12-29: all four are in.** K1: the dependency review names the five places, and each has its own BSD-3-Clause file in the module archive. K2: it names the PostgreSQL code, and the notices file holds the text, equal to the module's file. K3: the sentence is there. K4: it says that the third-party contents of `core.wasm` are not known, and that the bus factor was not measured again.

## 5. Earlier attestations

- **#14436, PR #14790.** Trigger 1 fires on the merge and is answered here. Trigger 3 fires for the changed licence records and is answered by sections 2 to 4. Trigger 2 has not fired: both packages read private. P2 became part of M2 and is met. **P1:** on 2026-12-28 the Actions cache list shows no entry whose key starts with `egress-injector-test-`. Who or what removed the last one is not known. The reading is recorded on #14436 (2026-12-28), and the list still shows none on 2026-12-29.
- **PR-3e.** Trigger 1 fires on the merge, and trigger 2 on its last limb. Answered by the addendum of 2026-12-28 in that file. The re-check is part done.
- **PR-3b2, trigger 1:** does not re-open. `server/egress-chain.ts` changes, but it refuses no less, injects less and emits no new field. Trigger 3 has not fired.
- **PR-3b1, trigger 3:** not fired. The diff changes none of `IRON_PROXY_ADAPTER_FILES`, `ALLOWED_PREFIXES`, `ALLOWED_FILES` and `IMAGE_REF`.
- **PR-3c, trigger 1:** does not re-open. Admission, retention, erasure and the public texts do not change.
- **On 2026-12-30, after the merges:** the answers above stand. Nothing that main brought changes them.
- **#14892 PR 1, #14892 PR 4, #14893 phase 1 and PR #14924 (four files).** Trigger 1 of each fires on the merge, on its limb about a changed legal statement, or on a text that it names (memo section 15 item 10, for PR #14924). The change is the memo's markers and section 20: the injector's version, and TLS as a further condition for the credential. No other limb fires: nothing is refused less, sent, rewritten or logged more by our code, no push rule or handshake field changes, `secretsPathRules` returns the same rules, and the rule for an unreadable flag does not change. The measurement that `2026-12-counsel-review-14892-pr4.md` rests on was made with v0.56.0; run 52690955042 repeats it on the new binary. Trigger 3 of the PR #14924 file does not fire: our build records no personal data (register PA-44). Each of the four has a pointer to this file.
- **Register PA-44** (from PR #14924) needs no change. It already says that our image has no attestation and that the v0.56.0 copies stay until the owner decides (#14829, item 3). Its ground for keeping them is weaker from this merge: they are no longer the pin, only a way back. So the owner has to be asked before the first production use of the broker, as limb (f) says.
- **DPIA memo.** Section 20 and five markers. Section 18 item 10 is part done; no trigger of section 9 fires.
- **French counsel pack (D7-02b).** Part A names v0.56.0 in three places. A frontmatter key asks for the correction before it is sent.

## 6. What this file does not cover

- **The decision to publish.** It was the owner's (#14829), and it cannot be fully undone. This file only checks the result (M2).
- **Any flag-on, in dev or in production.** #13946 stays open and blocks it.
- **Deleting the v0.56.0 copies** (#14829, item 3; until 2026-12-30 also #13322, now closed), and any message to the upstream project.

## 7. Not verified

- On 2026-12-30: the flag, Flagsmith and the watcher were not read. The checks of `fc03a93e1d` had not all finished. `deploy-script-tests (1/4)` was red there. On the head before it, the log of that check shows a count of the word `web-1` above its ceiling, which this pull request does not touch, and the same workflow is red on main. It is no legal point.
- The full test battery on any head after `362b4ca069`. On `362b4ca069` the full battery is green in CI run 52577276671, dispatched by hand on the branch (its test legs and `test` passed; five draft, dedupe and oracle jobs were skipped). The pull request's own required check `test` is still red, because a draft skips its legs; its log says "full battery owed at ready".
- The flag in Doppler and in Flagsmith: read by the lead agent on 2026-12-29 at 18:19 UTC, not by the CLO. That script does not read identity-level overrides.
- The owner's typed go: taken from the lead agent's record on #14436. The CLO read the owner's approval of the waiting job in the GitHub API.
- A clean static scan: the scan gate refused one file by timeout, so none is claimed.
- The package list and licences of the base image: taken from the dependency review.
- Whether the binary opens a connection of its own (gate B-9).
- What third-party code `core.wasm` holds.
- That the module archives were read with the checksum database on: stated by the author of the notices file.

## 8. The conditions, and what is still to be read on the merge day

| Condition | State on 2026-12-30 | Basis |
|---|---|---|
| M1 | Met at `fc03a93e1d`; owed on the final head | Run 52690955042 (section 1). `MEASURED.run` names run 52574143962, green at `55ca83fc4f`. It is older than the three GraphQL rows, but its digest is the pin's and M1 asks for a run id only, so it may stay |
| M2 | **Met** | Mirror run 52495373986 ended at 10:03:27 UTC, and `verify-candidate` run 52559541572 started at 16:05:21 UTC, 6 h 01 min later. Both digests equal the pin, both signatures verify, GHCR read private, and both ids are in the provenance file. Items 1 and 2 of #14828 reached main with PR #14859 on 2026-12-29 at 00:03:52 UTC, before the run was created at 09:53:31 UTC and in the commit it ran on |
| M3 | Merge day | Newest reading: watcher run 52612859450 of 2026-12-29, 21:01 UTC, on this branch: `status=ok`, 0 findings at every severity, no open advisory. Two newer upstream releases are not reviewed yet and are inside the time limit |
| M4 | **Met** | Section 4 |
| M5 | Merge day | Lead agent's reading of 2026-12-29: `0` in dev and prd, feature off by default, no segment override |
| M6 | Merge day | GitHub API, 2026-12-30: both `private` |
| M7 | Read done | This file. The readings below replace a further read |
| M8 | Owed | Section 9 |

**The readings.** The lead agent makes R1 to R5 on the day of the merge (UTC), on the head that will be merged, and puts them with their times in one comment on PR #14883. The owner checks that the comment has all five and that each reads as stated, and then merges by hand. If the merge moves to another day, or the head changes, all five are made again.

| Reading | What must be read | Where |
|---|---|---|
| R1 (M1) | `egress-chain-measure.yml` green in all four jobs on that head; every probe row and every session row `verdict=pass`, no other verdict. Today that is 32 and 48; if a merge of main adds rows, they count too, and fewer rows is not a pass. The pull request description cites that run | The run's log |
| R2 (M3) | `status=ok`, `cve_fixable_critical`, `cve_fixable_high` and `cve_fixable_unknown` at 0, and `ghsa_open_count=0`. A run of an earlier day does not count. Only the owner may accept less, in writing | A new run of `scheduled-egress-injector-watch.yml` on the branch |
| R3 (M5) | `FLAG_CREDENTIAL_BROKER` is `0` in dev and in prd; `credential-broker` is off by default and has no override in either environment: no segment override **and no identity override** | Doppler and Flagsmith, read only |
| R4 (M6) | `iron-proxy` and `soleur-web-platform` both `private` | The GitHub API; the watcher's line shows the same |
| R5 (M7) | After `fc03a93e1d` the head has only what the list below allows. Anything else goes back to the CLO first | `git log`, `git show --remerge-diff` and `git diff` |

**What R5 allows after `fc03a93e1d`:**

1. The commit of the CLO's edits of 2026-12-30 (the files that section 1 names).
2. Commits without content.
3. The three corrections of the list below, in those words, in that commit or in one of their own.
4. A merge of main that leaves the pin, the recipe, the fetch script and the licence texts as they are, and has no conflict in a named file. **Named files** are: the provenance file, the recipe folder, the fetch script, the app `Dockerfile`, the MIT notices file, the dependency review, ADR-325, every file under `apps/web-platform/server/` or `apps/web-platform/infra/`, and every file that this pull request changes under `knowledge-base/legal/`. One conflict in them is allowed: in a `later_review` list, when all entries of both sides are kept word for word.

A merge that item 4 allows can still bring a new text about the broker. The lead agent then names those files in the comment with the readings. Reading them against the new version is owed before a flag-on (memo section 20 item 4 (c)), not before this merge.

**Corrections in engineering documents, not required before the merge:**

- Provenance file, "Previous pin": `(#13322)` becomes `(#14829, item 3)`.
- Dependency review, AP-012 table, row 2: "Tracked in #13322." becomes "Tracked in #14829, item 3."
- Dependency review, "Changed behaviour from v0.56.0": "a path with dot segments gets the injector's own 400 before the hook" becomes "a path with a dot segment behind a backslash or before a `;` gets the injector's own 400 before the hook, as v0.56.0 already did for the plain form, and the injector now writes its own log line for each such 400".

All required checks must also be green after the pull request is marked ready, because the pull request's own checks run the full battery only then; the run dispatched by hand (section 7) does not replace it. GitHub enforces that; it is no reading of this file. Auto-merge stays off.

## 9. The text for #13946 (M8)

> **From the CLO's read of the injector re-pin (#14883), 2026-12-30.**
>
> - [ ] **Blocks any flag-on, dev included.** The next notice version (condition C5 of #14893 phase 1) also corrects section 1.2 item 3 of `b11-v4`. "A refused request writes the refusal line and the injector's own line" holds only when the hook refuses. Add: "A few malformed requests are refused by the injector before the hook sees them, for example because the path holds a dot segment; these write only the injector's own line."
> - [ ] **Blocks any flag-on in production, the B-2 run included.** The re-check of the DPIA memo on the new injector version is closed only after a green measurement on the final head, the deploy and that notice version (memo section 20 item 4). It now covers memo section 19 and `b11-v4`.
> - Correction to the note of 2026-12-29, 17:13 UTC: the injector's own 400 for a path with a dot segment is not new. v0.56.0 did the same for the plain form, before the hook. New are wider forms and the injector's own log line.

**Overall: CONDITIONAL. The texts and records pass. The merge of PR #14883 is not cleared today; it is cleared when M8 is met and R1 to R5 are done and read as stated.** It covers no flag-on.
