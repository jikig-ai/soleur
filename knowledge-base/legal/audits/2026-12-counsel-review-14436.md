---
title: "Counsel review audit - #14436 (our own iron-proxy build: recipe, build script and owner-gated publish workflow; nothing published, pin unchanged): CLO Counsel Review Attestation"
type: counsel-review
date: 2026-12-27
issue: 14436
pr: 14790
related: [11637, 13946, 13322, 14828, 13857, 14745]
head_read: "604b95e395b651ad36a5ef3c8449be1d62d09fcd"
merge_base: "70f4211764a78ebfb42fd5d44e908d4bacc3897d"
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-27
signed_off_by: "CLO agent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel."
disposition: "DISCHARGED for the merge of PR #14790 once conditions C1 and C2 are met (void if unmerged). It covers no publishing run, no re-pin and no flag-on. Internal CLO-agent attestation on draft material, not external legal advice."
brand_survival_threshold: single-user incident
in_pr_conditions:
  - "C1 - The later_review key of the PR-3b2 audit also points to this file, for trigger 1."
  - "C2 - The PR-3e audit gains a later_review key that points to this file, for trigger 2."
post_merge_conditions:
  - "P1 - The Actions cache entries whose key starts with egress-injector-test- are deleted right after the merge, and the deletion is recorded on #14436."
  - "P2 - Items 1 and 2 of #14828 are on main before the owner is asked for the first mode=mirror run, and before any write to the GHCR package by hand."
re_evaluation_triggers: "1. The re-pin pull request of #14436 (new pin, module licences, MIT notices, the dated addendum to the PR-3e audit). OR 2. A public copy of the image or the binary: a package that reads public, an Actions artifact, an Actions cache entry or a release asset, other than the entries P1 deletes. OR 3. A commit after the head read that changes a licence or legal statement in the records of section 2, or the text of transform.proto below its header. This file and the pointers of C1 and C2 are excepted. OR 4. FLAG_CREDENTIAL_BROKER set to anything but 0, or any Flagsmith override of credential-broker. OR 5. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel)."
later_review: "knowledge-base/legal/audits/2026-12-counsel-review-14436-repin.md (2026-12-28, PR #14883 (#14436): triggers 1 and 3 above fire on the merge of that PR and are answered there, conditionally until its pre-merge conditions are met)"
---

# Counsel review audit - #14436 (PR #14790): CLO Counsel Review Attestation

Required by ship Phase 5.5: the pull request changes one file under `knowledge-base/legal/`, a `later_review` pointer.

**Disclaimer.** Internal CLO-agent attestation on draft material. It is not legal advice, and no outside counsel has reviewed it. The operator retains an optional veto.

**What changes.** The repository gains a recipe, a build script and a publish workflow for our own build of iron-proxy (Apache-2.0). The merge publishes nothing. The pin stays at upstream v0.56.0 and the broker flag stays off.

**Not touched: lawful basis, consent, retention and the LIA.** There is no new processing of personal data, category, recipient, processor or transfer. The diff has no file under `docs/legal/`, its published mirror, `apps/web-platform/lib/legal/` or `apps/web-platform/supabase/`, and does not change the DPIA memo, the notice, the LIA or register PA-43.

## 1. What was read and run

- **Diff:** `git diff origin/main...HEAD` at the head read, for the records in section 2 and the files that implement them.
- **Upstream**, read from GitHub at commit `3d96ce8dd2ca093051b75ccb0c9e5e1db52d1c04`: `transform.proto`, `LICENSE` and the full file list.
- **Tests run by the CLO:** 5 files, 662 tests, all passed: `iron-proxy-image-pin`, the iron-proxy `types`, `hook-service` and `hook-closure`, and `transport-boundary`.
- **Live state, 2026-12-27, about 18:18 UTC:** the GHCR packages `iron-proxy` and `soleur-web-platform` read `private`. `FLAG_CREDENTIAL_BROKER` reads `0` in dev and prd. Flagsmith `credential-broker` is off by default with no segment override. #11637, #13322, #13946, #14436 and #14828 are open.

## 2. The statements against the files

| Statement | Checked against | Result |
|---|---|---|
| `transform.proto` header: the text below it is unchanged; copyright line; Apache-2.0; no NOTICE file upstream | The text from `syntax` on is identical to upstream's and to main's. Upstream's `LICENSE` carries the same copyright line, and its file list has no NOTICE. The named licence file exists | True |
| The same header: embedded as text in the hook bundle and read by tests | `transformProtoPlugin` in `build-egress-bundles.mjs`; `loadTransformService(TRANSFORM_PROTO)` in `main.ts`; `VENDORED_TRANSFORM_PROTO_SHA256` matches the file | True |
| Pointer in the PR-3b2 audit: the sentence on private reproduction of `transform.proto` is superseded | The marker under obligation 11 of the dependency review. This repository is public, so the file is distributed and Apache-2.0 section 4 applies. The signed body of the audit is unchanged | True |
| Dependency review: unmodified upstream commit, no fork, no SBOM and no attestation, `LICENSE` in the image, distroless base by digest | `--check-upstream` and the source step in `iron-proxy-build.sh`; `--provenance=false --sbom=false`; the `Dockerfile` and recipe `v0.65.0-soleur.1.env` | True |
| Dependency review: no copy in an Actions artifact, cache or release asset | No upload or cache step in the mirror, measure and watch workflows; the pull request removes the three cache steps. The cache entries that exist hold upstream's own public v0.56.0 bytes (P1) | True once P1 is done |
| Dependency review, item 7: 14 lines and 311 lines in 14 files; nothing contradicted | Both patterns run again | True |
| Provenance: nothing published by this pull request; publishing never moves the pin; no mode writes the v0.56.0 pin | The pin digest and tag, `fetch-iron-proxy-binary.sh` and the app `Dockerfile` are unchanged. `publish-ghcr`, `sign-ghcr` and `mirror-zot` run only on a `mode=mirror` dispatch from main and act on the candidate | True |
| Runbook and provenance: the owner's click comes first; signing is the only job with `id-token: write` | Job `approve` and its live check; `iron-proxy-publish-approval-environment.tf`; the permissions of `sign-ghcr` | True |
| Runbook: a public package is answered by the owner's deletion, then a CLO ruling (L6 (b)) before anything is written again | `assert_ghcr_private` and `refuse_visibility` in the engine. The last section states the ruling; two other paths do not yet repeat it | True there; the gap is #14828 (P2) |

**The gap in #14828.** The CLO ruled on 2026-12-27 that this pull request may merge first. The ruling duty binds even where a step of the runbook omits it, and an unknown reason for a deletion counts as public.

**Linked Go modules.** The missing MIT notices stay an accepted low risk while every copy is private. The re-pin pull request records each licence and adds the notices.

## 3. Earlier attestations

- **PR-3b2, trigger 1: it does not re-open.** The trigger names any file under `server/egress-adapters/`, but only if the change refuses less, injects more or emits a field that memo section 15 item 4 does not list. Here only comment lines change. The protocol text is identical and the parser ignores comments, so none of the three happens. The pointer in the PR-3b2 audit did not say this; C1 adds it.
- **PR-3b2, trigger 3:** not fired, both packages read `private`.
- **PR-3e, trigger 2: it fires on the merge, on its last limb only.** The new header changes a licence statement in a file under `server/egress-adapters/`. Answered by section 2. Nothing is refused less, attached to more, sent or logged more. C2 adds the pointer.
- **PR-3e, trigger 1:** not fired, the iron-proxy version in use is unchanged. The re-pin fires it.
- **PR-3b1, trigger 3:** not fired. `ALLOWED_FILES` gains build, scan and test files, none under `server/`. `IRON_PROXY_ADAPTER_FILES`, `ALLOWED_PREFIXES` and `IMAGE_REF` are unchanged.

## 4. Not verified

- CI on the final head, and the text of the pull request body.
- The external readings in the dependency review (deps.dev, the privacy page of the Go services) and the package list of the base image: taken from the record.
- The image itself: the CLO did not build it.

**Overall: DISCHARGED for the merge of PR #14790, subject to C1 and C2.** P1 and P2 bind after the merge.
