---
title: "Counsel review audit - #14436 re-pin (the injector moves from upstream v0.56.0 to our own build v0.65.0-soleur.1, dark): CLO Counsel Review Attestation, on a draft"
type: counsel-review
date: 2026-12-28
issue: 14436
pr: 14883
related: [11637, 13946, 13322, 14790, 14828, 14829, 14859]
head_read: "688dacc64d8f1ce464793eca25449622750ff10f, plus the uncommitted files that section 1 names"
merge_base: "9db08b09f9f1cf3aae53ab5a697b455717a98c32"
status: "CONDITIONAL (CLO-agent review of a draft; not signed off, and no merge is cleared until M1 to M7 are met)"
signed_off_at: null
reviewed_by: "CLO agent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel."
disposition: "BLOCKED for the merge of PR #14883 until M1 to M7 are met. Nothing in the draft itself needs another legal text, consent or register change. This file covers no publishing run and no flag-on. Internal CLO-agent review of draft material, not external legal advice."
brand_survival_threshold: single-user incident
pre_merge_conditions:
  - "M1 - egress-chain-measure.yml is green on the final head: runner-build, premise-probe, session-rows and release-fetch-preflight, with every row run and passed on the new binary. The run is cited in the pull request, and MEASURED.run in iron-proxy-image-pin.test.ts names a run instead of 'pending'."
  - "M2 - The image is published by a mode=mirror run that the owner's typed go covers, and a mode=verify-candidate run at least three hours later is green: both index digests equal the pin, both signatures verify, GHCR reads private. Both run ids are in the provenance file. Items 1 and 2 of #14828 are on main before the owner is asked."
  - "M3 - The watcher or the build scan reads 0 fixable critical, high and unknown findings and no open advisory on the merge day. Only the owner may accept less."
  - "M4 - Corrections K1 to K4 of section 4 are in the dependency review and in the MIT notices file."
  - "M5 - FLAG_CREDENTIAL_BROKER reads 0 in dev and prd, with no Flagsmith override of credential-broker, at the merge."
  - "M6 - The GHCR packages iron-proxy and soleur-web-platform both read private at the merge."
  - "M7 - The CLO reads the final head again, after M1 to M6, and changes the status of this file. Until then the pull request stays a draft and auto-merge stays off."
re_evaluation_triggers: "1. A commit after the head read that changes the pin, the recipe, a licence or legal statement, a file under apps/web-platform/server/ or infra/, or a record of section 2. M7 answers it. OR 2. A public copy of the image, of the binary or of the web application image: a package that reads public, an Actions artifact, an Actions cache entry or a release asset. OR 3. A new recipe or any other change of the injector's version. OR 4. FLAG_CREDENTIAL_BROKER set to anything but 0, or any Flagsmith override of credential-broker. OR 5. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel)."
---

# Counsel review audit - #14436 re-pin (PR #14883): CLO Counsel Review Attestation, on a draft

Answers trigger 1 of `2026-12-counsel-review-14436.md` and trigger 1 of `2026-12-counsel-review-11637-pr3e.md`. It is AC17 of the plan.

**Disclaimer.** Internal CLO-agent review of draft material. It is not legal advice, and no outside counsel has reviewed it. The operator retains an optional veto.

**What changes.** The injector moves from upstream's v0.56.0 image to `v0.65.0-soleur.1`, our own build of the unmodified upstream commit `aa1d2c01e931209b533f764acf0dc306b1143f90` (three commits after v0.65.0). Every `secrets` rule also asks for `require_tls: true`. The measurement jobs rebuild the binary from the recipe, so no job reads iron-proxy from Docker Hub.

**What has not happened on 2026-12-28.** No image of ours is published. No measurement run on the new binary is green. The pull request is a draft.

**Not touched: lawful basis, consent, retention and the LIA.** There is no new personal data, category, recipient, processor or transfer. The diff has no file under `docs/legal/`, its published mirror, `apps/web-platform/lib/legal/` or `apps/web-platform/supabase/`. The notice stays `b11-v3`, and register PA-43 does not change.

## 1. What was read and run

- **Diff:** `git diff origin/main...HEAD` at the head read. PR #14859, which was open at the time, is part of it and is not reviewed here.
- **Uncommitted files:** the new section of the dependency review, `injector-linked-modules-mit.md`, the ADR-325 amendment of 2026-12-28, and the records this review adds.
- **Upstream at the source commit:** `transform.proto`, `LICENSE`, the file list, the comparison with v0.65.0, `internal/hostmatch/rule.go` and `internal/config/upstream_proxy.go`.
- **The binary:** a local build whose sha256 equals the pin's `bbb2bf42d865da33247276affc28f525f15060d61a1d1f195aa4f27b07257dc1`.
- **The 87 linked modules:** each licence class of the table against the root licence texts, and the module archives from `proxy.golang.org`, searched for licence files in subfolders and for prebuilt files.
- **Tests run by the CLO** in the worktree: 17 files, 1636 tests, 1635 passed: `iron-proxy-image-pin`, the iron-proxy adapter, `egress-chain`, the conformance tests and `b11-notice-version`. The one failure is Guard 3 of `iron-proxy-image-pin`. It names `scripts/followthroughs/injector-watch-routing-14436.sh`, a staged file that is not in the head read. That file no longer names the image, so the list of Guard 3 did not change (lead agent, same day).
- **Live state, 2026-12-28, about 15:54 UTC:** the GHCR packages `iron-proxy` and `soleur-web-platform` read `private`; the first was last updated on 2026-12-06. #14436, #13946, #13322, #14828 and #11637 are open. `release-fetch-preflight` failed on the head read. A failure is expected before publishing, but its log was not readable, so the cause was not confirmed.

## 2. The statements against the files

| Statement | Checked against | Result |
|---|---|---|
| Provenance: digest, tag and binary sha256 are those of the recipe | `v0.65.0-soleur.1.env`, `fetch-iron-proxy-binary.sh`, the app `Dockerfile` | True |
| Unmodified upstream commit, three commits after v0.65.0 | Upstream's comparison reads 3 ahead; the recipe and `Dockerfile` apply no patch | True |
| `transform.proto`: the text below the header is unchanged; upstream has no NOTICE file at that commit | Identical from `syntax` on to upstream's file and to main's; upstream's file list holds only `LICENSE` | True |
| ADR-325, provenance: nothing reads iron-proxy from Docker Hub | Test mode of the fetch script calls `iron-proxy-build.sh`; `upstream_repo` is gone; the guard refuses a Docker Hub name in the fetch script and in the measure workflow | True from the merge |
| No copy in an Actions artifact or cache | No upload, cache or `setup-go` step in the mirror, measure and watch workflows; the runner build does not push | True |
| ADR-325: with `require_tls` the rule does not match a request that did not arrive inside TLS | `MatchesRequest` in `rule.go`; `renderInjectorConfig` | True by reading; the row is owed (M1) |
| Dependency review: 87 linked modules, their counts by licence, none under GPL, LGPL or AGPL | The module list of the binary and the root licence texts | True for the root texts; see K1 to K3 |
| Dependency review: three modules with prebuilt WebAssembly, size and sha256 of `core.wasm` | The module archives; all four files are found byte for byte in the binary | True |
| MIT notices: each text is unchanged | All 18 texts equal the licence file read for that module | True |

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

## 4. Corrections owed in the two files this review does not own (M4)

- **K1. Dependency review, licence table: parts under another licence.** The table reads the root licence file of each module. Four modules also hold linked packages under BSD-3-Clause with their own licence file: `aws-sdk-go-v2` (`internal/sync/singleflight`), `smithy-go` (`internal/sync/singleflight` and the `stdlib` JSON package), `go-jose/v4` (`json`) and `golang-lru/v2` (`simplelru/LICENSE_list`). Name them.
- **K2. PostgreSQL.** The `go-pgquery` module also carries a PostgreSQL copyright file (`internal/cparser/COPYRIGHT`), and `libpg_query.so` is built from that code. Say so in the dependency review, and add that text to the notices file.
- **K3. The Go standard library** (Go 1.27.5, BSD-3-Clause) is linked too and is no row of a module list. Add one sentence.
- **K4. `core.wasm` and the bus factor.** Add that the third-party contents of `core.wasm` are not known, so the MIT file of the module does not settle them. Replace "The bus factor of 1 ... unchanged" with words that say it was not measured again.

Applied by the lead agent on 2026-12-28 in both files. The CLO checks them at the final read (M7).

## 5. Earlier attestations

- **#14436, PR #14790.** Trigger 1 fires on the merge and is answered here. Trigger 3 fires for the changed licence records and is answered by sections 2 to 4. Trigger 2 has not fired: both packages read private. P2 becomes part of M2. **P1:** on 2026-12-28 the Actions cache list shows no entry whose key starts with `egress-injector-test-`. Who or what removed the last one is not known, and no deletion is recorded on #14436. The record of that reading is still owed there.
- **PR-3e.** Trigger 1 fires on the merge, and trigger 2 on its last limb. Answered by the addendum of 2026-12-28 in that file. The re-check is part done.
- **PR-3b2, trigger 1:** does not re-open. `server/egress-chain.ts` changes, but it refuses no less, injects less and emits no new field. Trigger 3 has not fired.
- **PR-3b1, trigger 3:** not fired. The diff changes none of `IRON_PROXY_ADAPTER_FILES`, `ALLOWED_PREFIXES`, `ALLOWED_FILES` and `IMAGE_REF`.
- **PR-3c, trigger 1:** does not re-open. Admission, retention, erasure and the public texts do not change.
- **DPIA memo.** Section 19 and five markers. Section 18 item 10 is part done; no trigger of section 9 fires.
- **French counsel pack (D7-02b).** Part A names v0.56.0 in three places. A frontmatter key asks for the correction before it is sent.

## 6. What this file does not cover

- **The publishing run.** It is the owner's decision (#14829). It cannot be fully undone.
- **Any flag-on, in dev or in production.** #13946 stays open and blocks it.
- **Deleting the v0.56.0 copies** (#13322), and any message to the upstream project.

## 7. Not verified

- The measurement rows on the new binary, and CI on any head after the head read.
- The flag in Doppler and in Flagsmith: not read for this review. The last reading by the CLO is that of 2026-12-27, in `2026-12-counsel-review-14436.md` (M5).
- The scan with 0 findings: taken from the record on #14436.
- The package list and licences of the base image: taken from the dependency review.
- Whether the binary opens a connection of its own (gate B-9).
- What third-party code `core.wasm` holds.
- That the module archives were read with the checksum database on: stated by the author of the notices file.

**Overall: CONDITIONAL. The merge of PR #14883 is not cleared until M1 to M7 are met.** The draft may stay open and its jobs may run.
