---
title: "Counsel review audit - #14436 re-pin (the injector moves from upstream v0.56.0 to our own build v0.65.0-soleur.1, dark): CLO Counsel Review Attestation"
type: counsel-review
date: 2026-12-28
final_read: 2026-12-29
issue: 14436
pr: 14883
related: [11637, 13946, 13322, 14790, 14828, 14829, 14859]
head_read: "26869027f5cdc4755c39cc9b0ffcd84801be8f38 (last commit with content: 362b4ca0692fc4a8b4a9d17d4ff7b30ff8bf2d8f), plus the CLO's own uncommitted edits of 2026-12-29 that section 1 names"
merge_base: "31f3b304600ec3bf42c59f5b04fff0558075f162"
first_head_read: "688dacc64d8f1ce464793eca25449622750ff10f (2026-12-28, merge base 9db08b09f9f1cf3aae53ab5a697b455717a98c32)"
status: "CONDITIONAL (final read done on 2026-12-29: the texts and records pass; the merge is not cleared until the merge-day readings of section 8 are done)"
signed_off_at: null
reviewed_by: "CLO agent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel."
disposition: "BLOCKED for the merge of PR #14883 until the five readings of section 8 are done on the day of the merge, each reads as stated there, and all are in one comment on the pull request. From then on the merge is DISCHARGED under this file, with no further CLO read and no edit here. Any other reading keeps it BLOCKED and comes back to the CLO. This file covers no flag-on. Internal CLO-agent review of draft material, not external legal advice."
brand_survival_threshold: single-user incident
pre_merge_conditions:
  - "M1 - egress-chain-measure.yml is green on the final head: runner-build, premise-probe, session-rows and release-fetch-preflight, with every row run and passed on the new binary. The run is cited in the pull request, and MEASURED.run in iron-proxy-image-pin.test.ts names a run instead of 'pending'. STATE 2026-12-29: met at 362b4ca069 (run 52577289861); the run on the final head and its citation are owed (reading R1)."
  - "M2 - The image is published by a mode=mirror run that the owner's typed go covers, and a mode=verify-candidate run at least three hours later is green: both index digests equal the pin, both signatures verify, GHCR reads private. Both run ids are in the provenance file. Items 1 and 2 of #14828 are on main before the owner is asked. STATE 2026-12-29: MET."
  - "M3 - The watcher or the build scan reads 0 fixable critical, high and unknown findings and no open advisory on the merge day. Only the owner may accept less. STATE: merge day (reading R2). It read so on 2026-12-29."
  - "M4 - Corrections K1 to K4 of section 4 are in the dependency review and in the MIT notices file. STATE 2026-12-29: MET."
  - "M5 - FLAG_CREDENTIAL_BROKER reads 0 in dev and prd, with no Flagsmith override of credential-broker, at the merge. STATE: merge day (reading R3). It read so on 2026-12-29, except that identity-level overrides were not read."
  - "M6 - The GHCR packages iron-proxy and soleur-web-platform both read private at the merge. STATE: merge day (reading R4). Both read private on 2026-12-29."
  - "M7 - The CLO reads the final head again and changes the status of this file. Until then the pull request stays a draft and auto-merge stays off. STATE: read on 2026-12-29. M7 first said 'after M1 to M6'; three of those can only be read on the merge day, so the CLO replaces a second read by the fixed readings of section 8. Reading R5 holds the head to what was read."
re_evaluation_triggers: "1. A commit after the head read that changes the pin, the recipe, a licence or legal statement, a file under apps/web-platform/server/ or infra/, or a record of section 2. Excepted: the commit of the CLO's own edits of 2026-12-29, commits without content, and a merge of main as reading R5 describes it. OR 2. A public copy of the image, of the binary or of the web application image: a package that reads public, an Actions artifact, an Actions cache entry or a release asset. OR 3. A new recipe or any other change of the injector's version. OR 4. FLAG_CREDENTIAL_BROKER set to anything but 0, or any Flagsmith override of credential-broker. OR 5. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel)."
---

# Counsel review audit - #14436 re-pin (PR #14883): CLO Counsel Review Attestation

Answers trigger 1 of `2026-12-counsel-review-14436.md` and trigger 1 of `2026-12-counsel-review-11637-pr3e.md`. It is AC17 of the plan.

**Disclaimer.** Internal CLO-agent review of draft material. It is not legal advice, and no outside counsel has reviewed it. The operator retains an optional veto.

**What changes.** The injector moves from upstream's v0.56.0 image to `v0.65.0-soleur.1`, our own build of the unmodified upstream commit `aa1d2c01e931209b533f764acf0dc306b1143f90` (three commits after v0.65.0). Every `secrets` rule also asks for `require_tls: true`. The measurement jobs rebuild the binary from the recipe, so no job reads iron-proxy from Docker Hub.

**State on 2026-12-29.** The image is published and verified. The measurement is green on the last commit with content. The pin on `main` has not moved, and the pull request is a draft.

**Not touched: lawful basis, consent, retention and the LIA.** There is no new personal data, category, recipient, processor or transfer. The diff has no file under `docs/legal/`, its published mirror, `apps/web-platform/lib/legal/` or `apps/web-platform/supabase/`. The notice stays `b11-v3`, and register PA-43 does not change.

## 1. What was read and run

**Final read, 2026-12-29.**

- **Diff:** `git diff origin/main...HEAD` at `26869027f5`: infra, server, `Dockerfile`, workflows, ADR-325, the dependency review, the runbooks and the legal records. The recipe, the build script, the mirror engine and the cosign identities have not changed since the first read. The merges of main in between are not reviewed here.
- **Runs, with their logs:** 52577289861 and 52574143962 (measurement), 52495373986 (mirror), 52559541572 (verify-candidate) and 52584013693 (watcher on this branch).
- **Licence files:** five module archives read again from `proxy.golang.org` (section 4).
- **Tests run by the CLO** in the worktree, with the CLO's edits in place: 4 files, 692 tests, all passed (`iron-proxy-image-pin`, the adapter's `types`, `egress-chain` and the notice version).
- **Live state, about 18:20 UTC:** both GHCR packages read `private`. The four measurement and publishing runs have no Actions artifact. No Actions cache key names the injector or iron-proxy. The assets of the 30 newest releases hold no binary.
- **Edited by the CLO:** this file, memo section 19 with its frontmatter key and the marker under section 15 item 12, and the table in the PR-3e addendum. They now say which limbs are met.
- **Review notes left open:** the 18 P3 notes of the last fix round were read. None makes a legal statement false. One has a legal side: the "Undo" list of the runbook does not name `transform.proto`. After a rollback its header would name the wrong source commit, so a rollback must restore that header too.
- **New behaviour of the binary, not measured:** the dependency review names three changes that reach a session. None makes a sentence of the DPIA memo or of notice `b11-v3` false (memo section 19 item 3). They stay open on #13946 for any flag-on.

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
| ADR-325 and memo section 19 item 6: when a stub hook refuses a plain-HTTP request inside a CONNECT, the injector opens no connection | The row `require-tls-plain-http` in run 52577289861: `403, 0 connections` | True for that form only, as both texts say |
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
- **DPIA memo.** Section 19 and five markers. Section 18 item 10 is part done; no trigger of section 9 fires.
- **French counsel pack (D7-02b).** Part A names v0.56.0 in three places. A frontmatter key asks for the correction before it is sent.

## 6. What this file does not cover

- **The decision to publish.** It was the owner's (#14829), and it cannot be fully undone. This file only checks the result (M2).
- **Any flag-on, in dev or in production.** #13946 stays open and blocks it.
- **Deleting the v0.56.0 copies** (#13322), and any message to the upstream project.

## 7. Not verified

- CI on any head after `362b4ca069`. On `362b4ca069` the full battery is green in CI run 52577276671, dispatched by hand on the branch (its test legs and `test` passed; five draft, dedupe and oracle jobs were skipped). The pull request's own required check `test` is still red, because a draft skips its legs; its log says "full battery owed at ready".
- The flag in Doppler and in Flagsmith: read by the lead agent on 2026-12-29 at 18:19 UTC, not by the CLO. That script does not read identity-level overrides.
- The owner's typed go: taken from the lead agent's record on #14436. The CLO read the owner's approval of the waiting job in the GitHub API.
- A clean static scan: the scan gate refused one file by timeout, so none is claimed.
- The package list and licences of the base image: taken from the dependency review.
- Whether the binary opens a connection of its own (gate B-9).
- What third-party code `core.wasm` holds.
- That the module archives were read with the checksum database on: stated by the author of the notices file.

## 8. The conditions, and what is still to be read on the merge day

| Condition | State on 2026-12-29 | Basis |
|---|---|---|
| M1 | Met at `362b4ca069`; owed on the final head | Run 52577289861: four jobs green, 32 of 32 probe rows and 45 of 45 session rows passed, none skipped. The binary sha256 is the pin's in every job, and the release fetch read the signed GHCR copy. `MEASURED.run` names run 52574143962, green at `55ca83fc4f` |
| M2 | **Met** | Mirror run 52495373986 ended at 10:03:27 UTC, and `verify-candidate` run 52559541572 started at 16:05:21 UTC, 6 h 01 min later. Both digests equal the pin, both signatures verify, GHCR read private, and both ids are in the provenance file. Items 1 and 2 of #14828 reached main with PR #14859 on 2026-12-29 at 00:03:52 UTC, before the run was created at 09:53:31 UTC and in the commit it ran on |
| M3 | Merge day | Watcher run 52584013693 on this branch: `status=ok`, 0 findings at every severity, no open advisory. Two newer upstream releases are not reviewed yet and are inside the time limit |
| M4 | **Met** | Section 4 |
| M5 | Merge day | Lead agent's reading: `0` in dev and prd, feature off by default, no segment override |
| M6 | Merge day | GitHub API and the watcher: both `private` |
| M7 | Read done | This file. The readings below replace a second read |

**The readings.** The lead agent makes R1 to R5 on the day of the merge (UTC), on the head that will be merged, and puts them with their times in one comment on PR #14883. The owner checks that the comment has all five and that each reads as stated, and then merges by hand. If the merge moves to another day, or the head changes, all five are made again.

| Reading | What must be read | Where |
|---|---|---|
| R1 (M1) | `egress-chain-measure.yml` green in all four jobs on that head; every probe row and every session row `verdict=pass`, no other verdict. Today that is 32 and 45; if a merge of main adds rows, they count too, and fewer rows is not a pass. The pull request description cites that run | The run's log |
| R2 (M3) | `status=ok`, `cve_fixable_critical`, `cve_fixable_high` and `cve_fixable_unknown` at 0, and `ghsa_open_count=0`. A run of an earlier day does not count. Only the owner may accept less, in writing | A new run of `scheduled-egress-injector-watch.yml` on the branch |
| R3 (M5) | `FLAG_CREDENTIAL_BROKER` is `0` in dev and in prd; `credential-broker` is off by default and has no override in either environment: no segment override **and no identity override** | Doppler and Flagsmith, read only |
| R4 (M6) | `iron-proxy` and `soleur-web-platform` both `private` | The GitHub API; the watcher's line shows the same |
| R5 (M7) | After `26869027f5` the head has only: the commit of the CLO's edits, commits without content, and merges of main. Such a merge had no conflict in a file that trigger 1 names, and it leaves the pin, the recipe and the licence texts as they are. Anything else goes back to the CLO first | `git log` and `git diff` |

All required checks must also be green after the pull request is marked ready, because the pull request's own checks run the full battery only then; the run dispatched by hand (section 7) does not replace it. GitHub enforces that; it is no reading of this file. Auto-merge stays off.

**Overall: CONDITIONAL. The texts and records pass. The merge of PR #14883 is not cleared today; it is cleared when R1 to R5 are done and read as stated.**
