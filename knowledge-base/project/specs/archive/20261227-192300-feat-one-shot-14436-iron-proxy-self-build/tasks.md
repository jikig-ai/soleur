---
feature: feat-one-shot-14436-iron-proxy-self-build
plan: knowledge-base/project/plans/archive/20261227-192300-2026-12-27-feat-iron-proxy-self-build-and-repin-plan.md
issue: 14436
lane: cross-domain
---

# Tasks: build iron-proxy ourselves and move the pin

`Ref #14436`, `Ref #11637`, `Ref #13946`. Never `Closes`. Rulings: `decision-challenges.md`.
**Holds:** no `mode=mirror` run without the owner's typed go and click; `FLAG_CREDENTIAL_BROKER` stays off; nothing upstream.

## 1. PR 1: build and publish path (this branch, PR #14790)

- [x] 1.1 Write failing rows for Guards B1 to B5; rewrite existing Guards 2, 2b, 2c, 2d for the new jobs and modes; extend Guard 3's two lists
- [x] 1.2 Recipe `v0.65.0-soleur.1.env`, shared Dockerfile (static, no code generation or mounts), `scripts/iron-proxy-build.sh` (`--version` only behind the flag)
- [x] 1.3 Pin table rows `candidate` and `upstream_reviewed`
- [x] 1.4 Shared classifier `scripts/lib/injector-image-cve.jq`; package listing check; Grype pin equality; logs with counts only
- [x] 1.5 Engine: `publish-ghcr`, `sign-ghcr`, `verify-candidate`; one selection block; tag read before the push; still-candidate check; tag pattern accepts `-soleur.N`; visibility self-test removed
- [x] 1.6 Mirror workflow: `approve`, `publish-ghcr`, `sign-ghcr`, `mirror-zot`, `verify`, `verify-candidate`; `index_digest` input; new `rehearse` without a token and with the upstream-ancestry check; trigger paths; concurrency group; fan-out ledger
- [x] 1.7 Approval environment `.tf` (`can_admins_bypass = false`), `-target=` lines, target-parity rows
- [x] 1.8 Measure workflow: remove the three cache steps and `injector-key`; trigger paths
- [x] 1.9 Watcher: tag suffix, canary, upstream review check; compare the v0.56.0 split with 15 and 43
- [x] 1.10 Records: ADR-325 amendment, C4 (`model.c4`, `views.c4`, JSON), rebuild runbook, alert runbook row, pin rotation runbook, dependency-review addenda, `transform.proto` licence line and hash, PR-3b2 pointer
- [ ] 1.11 AC1 to AC7 green on the final head, `egress-chain-measure.yml` included

## 2. PR 2 as a stacked draft

- [ ] 2.1 New branch on top of PR 1; open as a **draft**; never arm auto-merge
- [ ] 2.2 Pin, sha256 copies, tag, `MEASURED`, `candidate` = `none`, "Previous pin" section
- [ ] 2.3 Tie `mirror_tag`, `digest` and `binary_sha256` to the recipe (Guard B1 row 8); Guard 5's two file lists; stub build script for its test-mode rows
- [ ] 2.4 Remove `upstream_repo` and Docker Hub; test mode rebuilds from the recipe; buildx step in three jobs
- [ ] 2.5 `require_tls: true` on every `secrets` rule; second renderer, harness type, exact-rule test
- [ ] 2.6 Two rows: plain HTTP refused by the hook (session), `require-tls-plain-http` with control (premise)
- [ ] 2.7 Records of the re-pin (CLO wording, AC17), C4, comments; follow-through script and tracker
- [ ] 2.9 CLO ruling on linked modules: record each linked module's licence from its source, matched to the built image's package listing; add the MIT notices to this repository; name the prebuilt `core.wasm` (in `github.com/ironsh/onepassword-sdk-go`, not in upstream itself)
- [ ] 2.10 Re-vendor `transform.proto` with its new version, commit and hash; update the provenance sentence "None is published by PR #14790"
- [ ] 2.8 `runner-build`, `premise-probe`, `session-rows` green with no skipped row (AC8)

## 3. Merge PR 1, then the owner gate

- [ ] 3.1 Merge PR 1; watch the infra apply and release; read the environment live (AC9)
- [ ] 3.2 Delete the `egress-injector-test-*` cache entries; tell the owner (AC10)
- [ ] 3.2b Merge the small pull request for #14828 (items 1 and 2 at least) before 3.3 **and before any write to the GHCR package by hand** (CLO ruling 2026-12-27; wording in #14828)
- [ ] 3.3 **STOP: ask the owner for a typed go**, with a plain summary (what is published, what could go wrong, how to undo), the digest and the command `gh workflow run iron-proxy-image-mirror.yml --ref main -f mode=mirror -f index_digest=sha256:<digest>`
- [ ] 3.4 Dispatch; owner clicks `approve`; follow the failure table; record step, run id and next action on #14436 at each wait (AC11)
- [ ] 3.5 At least 3 hours later: `mode=verify-candidate` (AC12)

## 4. Merge PR 2

- [ ] 4.1 Rebase onto main; everything green, `release-fetch-preflight` included (AC14, AC15)
- [ ] 4.2 Merge day: watcher on the branch reads 0, 0, 0 (AC16); otherwise hold
- [ ] 4.3 Check AC13; mark ready; the agent merges by hand; watch the release (AC18, first part)

## 5. After

- [ ] 5.1 Watcher by hand; first scheduled check-in ok (AC18, second part)
- [ ] 5.2 PR 3: route the monitor
- [ ] 5.3 Draft the upstream proposal; **STOP: owner sees text and account first**
- [ ] 5.4 Confirm both flag readings are off (AC19)

## Added after the CTO ruling on the flag-off time

- [x] Rebuild runbook: the flag-on row with its clock, weekend contact, exact flag commands and the exit 4 path (plan, question 4).
- [x] Confirm from `flip.sh` whether each enabled workspace needs its own `--org` flip before the runbook merges. It does: `prd off` leaves the members of `credential-broker-orgs` enabled and keeps the Doppler mirror at 1 (`compute_role_prd_off_mirror_value`).
- [x] Record the flag-on conditions on #13946: the two from the CTO rulings, then the full list.
