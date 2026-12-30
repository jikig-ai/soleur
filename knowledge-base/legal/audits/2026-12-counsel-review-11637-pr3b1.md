---
title: "Counsel review audit — #11637 PR-3b1 (credential broker interception core and iron-proxy adapter, dark): DPIA re-screen section 14 item 3 Guard 3 addendum, and verification of the 8.1 diff re-screen conditions"
type: counsel-review
date: 2026-12-10
issue: 11637
pr: 13848
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-10
signed_off_by: "CLO agent function run via subagent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto)"
disposition: "DISCHARGED for the merge of PR #13848, with one in-PR condition, C1, which is NOT met at efc64f3d19 and must land before merge (the restored `isMethodOverrideQuery` refusal is still not a superset of what the function refused at e3e5bfe310). Not external counsel. No user-facing legal document changes: zero diff under docs/legal/, plugins/soleur/docs/pages/legal/ and apps/web-platform/lib/legal/, so no legal-doc-shas re-pin and no TC_VERSION bump. The PR ships dark (FLAG_CREDENTIAL_BROKER=0 in dev and prd; nothing outside server/credential-broker/ and the adapter directory imports intercept.ts), moves no personal data and adds no store. The 4-line DPIA addendum is accurate against the code. 8.1 conditions 1 to 4 are met; the post-batch-2 re-screen under revised condition 5 finds no change that refuses less or injects more; batch-2 condition 3 (C2) is met only in part, which is C1 below. C1 is a code change plus test rows that CI checks; it needs no re-attestation once its rows and its differential test pass."
in_pr_conditions:
  - "C1 — apps/web-platform/server/credential-broker/classify.ts, function `isMethodOverrideQuery`: also check the query as the e3e5bfe310 function read it, so that the refusal is a superset of that function by construction. Copy the e3e5bfe310 `decodePercent` body verbatim into classify.ts as a private `decodePercentRunsLegacy` (each `(?:%[0-9a-fA-F]{2})+` run decoded on its own by `new TextDecoder(\"utf-8\")`, which drops a byte-order mark at the start of each run). Compute `legacy` from the query: `+` read as a space, at most 8 rounds of `decodePercentRunsLegacy` until stable, then `normalize(\"NFKC\").toLowerCase()`. Then return `[s, s.replace(INVISIBLE_CHARS, \"\"), legacy].some(<the existing per-form predicate>)`. Add to the 'is an override' rows in apps/web-platform/test/credential-broker/classify.test.ts: `%E2%80%8Bme%EF%BB%BFthod=x`, `%C2%ADm%EF%BB%BFethod=x`, `-me%EF%BB%BFthod%EF%BB%BF%EF%BB%BFx=1` and `%E2%80%8Bme%25EF%25BB%25BFthod=x`. Add one differential test that copies the e3e5bfe310 `isMethodOverrideQuery` and `decodePercent` verbatim as a test fixture and asserts that every query the fixture refuses is refused by `isMethodOverrideQuery`, over a generated corpus at least as wide as this: prefixes {'', ZWSP, soft hyphen, word joiner, RLM, '-', '_', BOM} taken twice, `method` cut at every position, inserts {'', BOM, two BOMs, double-encoded BOM, `%41` + BOM, ZWSP}, tails {'', 'x', '=1', two BOMs + 'x', '_', '&a=1'}, all percent-encoded. The code shape is the CTO's to choose. The legal requirement is only that the function refuses every query the e3e5bfe310 function refused. Reason: on that corpus HEAD passes 1,460 queries that e3e5bfe310 refused (see section 3.6), so the CLO C2 record 'restored before merge' and revised condition 5's 'the byte-order-mark exception is closed by condition 3' are false at efc64f3d19."
non_blocking:
  - "N1 — ADR-325, the 'Amendment 2026-12-09 (#11637, PR-3b1)' block still carries, unmarked, the sentence 'A later adapter adds one `harness-*.ts` file and runs the same table; the core and the table do not change for it.' The '2026-12-10 (PR #13848 review)' amendment's item 1 supersedes it, which meets 8.1 condition 3. Both amendments are written in this PR, so neither is on main yet. Recommended, not a condition: put a one-line pointer under the 2026-12-09 block, e.g. '> **Superseded 2026-12-10 (#13848 review):** the adapter sentence above is replaced by item 1 of the 2026-12-10 amendment below.' A reader of that block alone otherwise reads an unqualified 'the core and the table do not change for it' one sentence before the Cloudflare Sandbox mention."
  - "N2 — The DPIA addendum's phrase 'The vendored proto's citation of its Go source module (`github.com/…/iron-proxy`)' is singular. `transform.proto` holds two such paths: the vendoring citation (`github.com/paradigmxyz/iron-proxy`) and the `go_package` option (`github.com/ironsh/iron-proxy/...`). The ellipsis covers both, both are source paths, and both are pinned as negative controls. No change is required."
  - "N3 — My batch-2 C2 prescription ('remove the invisible set ... before both checks') would not have closed the gap C1 closes either. Removing every invisible character also removes the invisible-only prefix that the e3e5bfe310 reading kept. The implementation's two-form reading did better than the prescription and still falls short. A 'restore the old refusal' requirement is best met by keeping the old reading as one of the forms, and that is what C1 prescribes."
  - "N4 — The CTO referral in batch 2 (whether canonical.ts's CTO F53 override rule shares the decoder dependency) is answered: apps/web-platform/server/approval/canonical.ts uses neither `decodePercent` nor a `TextDecoder`, so the byte-order-mark change does not reach it."
re_evaluation_triggers: "1. The PR-3b2 diff re-screen (CLO L-i), owed before PR-3b2 (#13857) merges: A-6, A-5 against the mirror and verify runs, custody, memo section 15, AC-B16, AC-L13b, AC-L14b and AC-L15, plus AC-L7's 'the token must be the session token', which the carrier enforces and which is measured with AC-L15 and B-9. OR 2. Any change to `isMethodOverrideQuery`, `classifyRequest`, `contentEncoding`, the latch in `createInterceptor`, `cacheWholePush` or the fast-forward limits that refuses less or injects more. OR 3. Any change to the Guard 3 constants (`IRON_PROXY_ADAPTER_FILES`, `ALLOWED_PREFIXES`, `ALLOWED_FILES`) or to `IMAGE_REF` that admits a path under server/ or narrows the pattern. OR 4. FLAG_CREDENTIAL_BROKER set to anything but 0 in either environment, which is gated by #13871 and Gate C-5 (task 9.1). OR 5. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel)."
later_review: "knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3e.md (PR #14745 (#11637); trigger 2 above fires on the merge of that PR and is answered there); knowledge-base/legal/audits/2026-12-counsel-review-14892-pr4.md (2026-12-29, PR #14894 (#14892): trigger 2 above fires on the merge of that PR, because `classifyRequest` then attaches the credential to checked GraphQL reads, and is answered there)"
---

# Counsel review audit — #11637 PR-3b1 (PR #13848)

This is the v1 internal counsel-review attestation under the ship Phase 5.5 gate (`COUNSEL_GATE=fire legal=changed`, plan `brand_survival_threshold: single-user incident`, no draft marker). The authority is the CLO agent function (Soleur-as-tenant-zero v1). The operator keeps a veto. External counsel is reserved for the frontmatter re-evaluation triggers. This output is draft material, not legal advice.

## 1. Method

I checked PR #13848 at worktree HEAD `efc64f3d19` (`gh pr view 13848`: OPEN, draft, `headRefOid` equal to HEAD). Code is cited by function, constant or test title, never by line number. `gh issue view` showed #11637, #9859, #13857 and #13871 OPEN on 2026-12-10.

- **Legal-path diff:** `git diff origin/main...HEAD -- knowledge-base/legal/` adds four lines to `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`: the `addendum_2026_12_10` frontmatter key, and a `Superseded 2026-12-10` blockquote under section 14 item 3. Nothing under `docs/legal/`, `plugins/soleur/docs/pages/legal/` or `apps/web-platform/lib/legal/` changes.
- **Rulings verified:** `knowledge-base/project/specs/archive/20261210-132822-feat-credential-broker-pr3b-11637/rulings/review-1-clo-ruling.md`, section "8.1 diff re-screen" (conditions 1 to 5), and `rulings/review-2-clo-ruling.md`, section "8.1 disposition after batch 2" (conditions 1 to 3 and the revised condition 5). Rows L2, 8.1, C1 and C2 are in `decision-challenges.md`.
- **Tests run at HEAD:** `vitest run` over `test/infra/iron-proxy-image-pin.test.ts`, `test/credential-broker/classify.test.ts`, `dark-boundary.test.ts`, `transport-boundary.test.ts`, `conformance/run.test.ts` and `egress-policy.test.ts`. Result: 6 files, 1,110 tests passed.
- **Independent checks, run in the session scratchpad, with no tracked file edited:**
  - The approved `IMAGE_REF`, run in node over the five adapter files, clean and with in-memory plants.
  - A differential test of HEAD's `isMethodOverrideQuery`, imported through `tsx` with the repository tsconfig, against the e3e5bfe310 body copied verbatim.
- **Register lint:** `bash scripts/lint-legal-registers.sh` reported `11 assertion(s), 0 failed` before this file was written. This file avoids the determination-shaped producer pattern.

## 2. Data-protection questions this PR raises

This PR raises these questions only as far as a dark merge does.

| Question | Answer for this PR | Evidence |
|---|---|---|
| New processing of personal data | None in production. The core (`createInterceptor` in `intercept.ts`) and the adapter are imported by nothing outside `server/credential-broker/` and `server/egress-adapters/iron-proxy/`. The flag is 0 in dev and prd. | Importer grep over `server/`, `lib/` and `app/`; `dark-boundary.test.ts` passes |
| New store or retention period | None. No migration, no table and no new log sink. The vend audit lines and `createVend` approval rows are reachable only through the dark core. | `git diff --stat` shows no `supabase/` change |
| Lawful basis, Art. 6(1)(f) | Not engaged by this merge. The future processing (approval-gated credential injection) is screened in the DPIA re-screen, states B and C, and in Gate C-5 (#11637 task 9.1). This PR changes neither. | DPIA re-screen 2026-11-18, `conclusion` (state A: dark, flag-off merge) |
| Consent | Not engaged. Nothing user-facing changes, and no card or text reaches a user. | PR body "User-Brand Impact" |
| The one live change | The action-hash key read moves to `server/approval/hash-key.ts`. Hashes are byte-identical, and a known-answer test pins them. No change in what is hashed or stored. | `computeActionHashWithKey` in `canonical.ts`; PR body "Constraint 4" |
| Published wording | None changes (ADR-311 Decision 6). | Zero legal-doc diff |

## 3. Per-condition verdicts

### 3.1 Condition 1 (L1, as widened by batch-2 C1): the Guard 3 list — MET

Evidence: `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts`, describe "Guard 3 — A-5 scope: only reviewed files name the image or its digest".

- **Exact-path constant.** `IRON_PROXY_ADAPTER_FILES` holds exactly `handler.ts`, `route.ts`, `translate.ts`, `types.ts` and `transform.proto` under `apps/web-platform/server/egress-adapters/iron-proxy/`. That directory holds no other file.
- **Exact-path test.** The test "under server/, only the five iron-proxy adapter source files are admitted, by exact path" asserts that the paths under `server/` across `ALLOWED_FILES` and `IRON_PROXY_ADAPTER_FILES` equal the constant exactly.
- **No prefix reaches `server/`.** `reachesServer` matches the batch-2 text, with its five planted positives and the `serverless/` negative. `ALLOWED_PREFIXES` holds three entries: `knowledge-base/`, the spike directory and `test/egress-adapters/iron-proxy/`. None reaches `server/`.
- **Test side.** The adapter test prefix and the five named test files are admitted. The guard reported two more test files, `conformance/cases.ts` and `git-reply-real-git.test.ts`, and both are admitted by name as L1 allowed.
- **The image-reference pattern.** `IMAGE_REF` in the test "no iron-proxy adapter source file names an image reference, a registry path or the pin digest" is byte-identical to the batch-2 approved construction. I extracted both and ran `diff` with leading whitespace stripped, and the output was empty. Its 12 positive and 7 negative controls are the approved lists.
- **The five files are clean.** Run in node with the pin hex parsed from `iron-proxy-image.provenance.md` (`727da0cc35a6…`), the pattern returns null on all five files.
- **Mutation.** In memory, I appended each of `ironsh/iron-proxy:0.56.0`, `quay.io/ironsh/iron-proxy`, `ghcr.io/jikig-ai/iron-proxy@sha256:<pin>` and the bare pin hex to each file. All 20 plants matched.
- **The memo sentence correction** is in the DPIA blockquote word for word (section 4).

### 3.2 Condition 2 (L2): AC-L7 reworded in place — MET

- **The plan.** In `knowledge-base/project/plans/archive/20261210-132822-2026-12-05-feat-credential-broker-pr3b-topology-plan.md`, AC-L7 carries the L2 text verbatim, from "or a POST to `…/git-receive-pack` with no content encoding whose whole body is the 4 bytes `0000`" through "it is never pending". It is tagged "[Reworded in place 2026-12-10, CLO L2 citing L-j …]".
- **The record.** `decision-challenges.md` has a new L2 row that cites L-j, and the L-j row is not rewritten.
- **The code.** The code matches the reworded text. In `classifyRequest`, case `receive-pack`, discovery requires `encoding === "identity" && isFlushOnly(input.body)`. A gzipped `0000` is `invalid-action` / `receive-pack`, and `unmatched` is `unclassified` before any approval read.

### 3.3 Condition 3: the ADR-325 adapter sentence — MET (N1 recommended)

`knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`, section "Amendment — 2026-12-10 (PR #13848 review)", item 1, supersedes the sentence. Its replacement reads: "Rows its carrier cannot express are tagged with the capability it lacks … Whether a later carrier passes the rest is unmeasured." That is the substance of the condition. The superseded sentence still stands unmarked in the 2026-12-09 block (N1).

The ADR diff has no data-location or placement word. I grepped the added lines for EU, EEA, US, region, location, placement, residency, jurisdiction and "pass the table", and none matched. The 2026-12-09 block names Cloudflare Sandbox only as "a possible later interception point, untested, owned by #9859 Arm D".

### 3.4 Condition 4: the PR body's "Does not carry to Cloudflare" list, against AC-L14a — MET

`gh pr view 13848 --json body` has a section "Does not carry to Cloudflare" with 13 items that match the ADR list.

- **The one Cloudflare sentence** in the summary reads: "Cloudflare Sandbox is a possible later interception point, untested, owned by #9859 Arm D."
- **No pass claim.** No sentence says or implies that Cloudflare passes, or would pass, the table. The table text says: "Whether a later carrier passes the rest is unmeasured."
- **No placement word next to Cloudflare.** No data-location word appears near any Cloudflare mention. The body's two "placement" hits are in CTO ruling summaries (F87, F97) about where code sits, and the L-b summary says "PR-3b builds nothing on Cloudflare and sends it nothing".

### 3.5 Revised condition 5: re-screen of the commits after batch 2 — no change refuses less or injects more

Batch 2 was read at `e3521bb373`. The first-parent commits after it that touch `server/` are `0dcfd324d7`, `9b56a10f8a` and `5c0238a8e1`. The merge `efc64f3d19` brings in main and changes no file under `server/credential-broker/`, `server/approval/` or `server/egress-adapters/` relative to the branch.

| Commit | Files (server) | Change | Class |
|---|---|---|---|
| `5c0238a8e1` | classify.ts, egress-policy.ts, intercept-contract.ts, intercept.ts | `codeload-read` renamed to `archive-read`, and `CODELOAD_HOST` to `ARCHIVE_HOST`; comments. `GITHUB_INJECT_HOSTS` in `inject-hosts.ts` still lists `codeload.github.com`, the same as main. Same rule, methods, tail and query. | Rename only |
| `9b56a10f8a` | egress-policy.ts | Comment on `looseName`'s 3 rounds | Wording only |
| `9b56a10f8a` | fast-forward.ts, intercept.ts | `cacheWholePush` caches a push's `fast_forward` values all together or not at all. It used to cache partially. The cache now holds less, and an uncached push is computed identically on every attempt. No inject path changes, and no hashed field becomes less conservative. | Refuses-equal (hash stability improved) |
| `0dcfd324d7` | classify.ts | `isMethodOverrideQuery` gains the stripped form (C2; see 3.6). A receive-pack refusal now carries subreason `receive-pack`, `too-many-updates` or `push-option`, with the same `invalid-action` reason and the same outcome. | Refuses more; label only |
| `0dcfd324d7` | intercept.ts | The intercept-level `isIdentityEncoded` refusal is removed in favour of classify's `contentEncoding` (simplicity S4). I checked each non-deny outcome of `classifyRequest` that leaves `decoded` undefined (rest-read, archive-read, upload-pack-advert, identity upload-pack, receive-pack-advert, identity receive-pack, rest-write). Each requires `contentEncoding(...) === "identity"`, which holds exactly when no header is present or one header is exactly `identity`. That is the same predicate over the same `headerValues`. | Refuses-equal |
| `0dcfd324d7` | intercept.ts | Latch (CTO T6): after `decideVend`, a set latch now refuses every outcome, including `pending` and pass-on. A flag-off/off answer is always `session-restart-required`, where it used to be `flag-off` when the flag had not been seen on. Both are denials. | Refuses more; label only |
| `0dcfd324d7` | intercept.ts | Stand-in (security FR-S3): any `credentialStandIn` other than `undefined` or a printable-ASCII string refuses `internal` / `stand-in`. A non-string used to switch the scan off. | Refuses more |
| `0dcfd324d7` | fast-forward.ts | `FF_MAX_INFLATED_BYTES` drops from 64 MiB to 16 MiB, and `FF_MAX_PACK_OBJECTS` from 50,000 to 10,000. More packs read `unknown`, which is the conservative direction already cleared in batch 2. `isZeroCommitSha` replaces `/^0+$/`, which is the same predicate. | Conservative |
| `0dcfd324d7` | receive-pack.ts | Local aliases `OID_ANY` and `isZero` are inlined as `COMMIT_SHA_RE` and `isZeroCommitSha` | Rename only |
| `0dcfd324d7` | git-reply.ts, `internalReply`, `gitLegOf` | Reply rendering only. The verdict's outcome, reason and audit line are unchanged, and the `200` git reply never counts as forwarded. | Reply only |
| `0dcfd324d7` | adapter handler.ts | CTO T1: any inject with a non-empty body forwards the scanned `body()` bytes (`modified_request`). This narrows what can differ from what was scanned. The header folding now imports the core's `normalizeHeaderName`, which has the same body as the adapter's old local copy. | Refuses-equal; forwarded bytes tightened |
| `0dcfd324d7` | vend-create.ts, vend-decision.ts, vend-rpc.ts, vend-audit-keys.ts, vend-agent-text.ts | Subreasons typed to the closed `VendSubreason` set and filtered through `vendSubreason` | Audit and text only |

### 3.6 Batch-2 condition 3 (C2): the `isMethodOverrideQuery` refusal restored — MET IN PART; in-PR condition C1

**What is met.** Each part below is present at HEAD:

- `INVISIBLE_CHARS` is exported once from `egress-policy.ts` and shared with `looseName`.
- `isMethodOverrideQuery` tests both `s` and `s.replace(INVISIBLE_CHARS, "")`.
- `classify.test.ts` holds the rows for `_meth%EF%BB%BFod=DELETE` and `_meth%E2%80%8Bod=DELETE`, plus five more invisible-character rows.

All of these pass.

**What is not met.** The requirement was that the function again refuse everything it refused at e3e5bfe310. It does not.

- **How the old reading worked.** The e3e5bfe310 reading dropped a byte-order mark only where it began a percent-escape run, and it kept every other invisible character.
- **Why neither HEAD form matches it.** HEAD's two forms keep every byte-order mark, or remove every invisible character. When a name's only non-alphanumeric prefix is invisible and a run-leading byte-order mark sits inside `method`, the old reading saw `<invisible>method`, which is a prefixed `method` and refused. HEAD's raw form sees `method` split by U+FEFF. Its stripped form sees a bare `method`, which has no prefix and passes.

Results, HEAD `isMethodOverrideQuery` imported via `tsx` against the e3e5bfe310 body copied verbatim:

| Query | e3e5bfe310 | HEAD | HEAD + legacy form (C1) |
|---|---|---|---|
| `%E2%80%8Bme%EF%BB%BFthod=x` | refused | **passes** | refused |
| `%C2%ADm%EF%BB%BFethod=x` | refused | **passes** | refused |
| `-me%EF%BB%BFthod%EF%BB%BF%EF%BB%BFx=1` | refused | **passes** | refused |
| `%E2%80%8Bme%25EF%25BB%25BFthod=x` | refused | **passes** | refused |
| Targeted corpus (C1's generator) | — | 1,460 old-refused queries pass | 0 |

**Reachability.** `parseRequestTarget` admits these targets: they are ASCII `\x21-\x7e`, with no `;`, `#` or `\`, and every `%` is followed by two hex digits. So a GET or HEAD with such a query, to an allowlisted repository, would be injected as a read once the flag is on.

**Exposure.** The practical exposure is nil. The PR is dark. A read becomes a write only if GitHub treats a parameter name like `​m﻿ethod` as `_method`, and nothing suggests it does.

**Why this is still a condition.** Batch 2 refused to record "only refuses more" while one path refuses less, and it recorded C2 as "restored before merge". That record is false at HEAD. C1 restores the property by construction (frontmatter `in_pr_conditions`), and its differential test keeps it true.

## 4. The DPIA addendum against the code (task 2)

The 4-line addendum is ACCURATE.

- **Frontmatter `addendum_2026_12_10`.** It is conditioned on the merge ("superseded on the merge of PR #13848"), and it is not written in the past tense. Its claim "five iron-proxy adapter source files admitted by exact path, none naming the image or the pin digest" matches `IRON_PROXY_ADAPTER_FILES` and the clean `IMAGE_REF` run in 3.1. "Gate A-5 and its mirror limb unchanged" also holds: no production configuration names the image, and the provenance file still records no green mirror and verify pair.
- **The section 14 item 3 blockquote,** sentence by sentence:
  - **Effect date.** "takes effect on the merge of PR #13848": conditioned.
  - **What the list holds.** The five paths are named exactly as in the constant. "that adapter's tests and conformance harness" covers the prefix `test/egress-adapters/iron-proxy/`, `harness-iron-proxy.ts`, `run.test.ts`, the three guard tests, `cases.ts` and `git-reply-real-git.test.ts`. All are tests, and none is shipped to a host.
  - **No image reference.** "None names an image reference, a registry path or the pin digest" is true: the pattern is null on all five files. The one registry-like strings are the two `github.com` source-module paths in `transform.proto`, which are not registry paths (N2).
  - **What the guard checks.** The sentence on the guard's spellings lists the pattern's alternatives:
    - the name with any tag or digest: the third alternative;
    - the name under any registry host: the fourth, with source-code hosts excepted;
    - Docker Hub's `ironsh/` namespace: the fifth;
    - the pin digest: the hex.

    It makes no completeness claim beyond "the spellings it checks".
  - **No production importer.** "No production module imports the five files" is true: nothing outside the adapter directory imports them, and the core imports no adapter file (`transport-boundary.test.ts`).
  - **Host configuration.** "'No file on that list configures a production host to pull or run the image' stands" is true. The five files are TypeScript and a vendored proto, and the test "no allowlisted path is production configuration, except the pin file, this workflow and tests" passes.
  - **Gate A-5.** "the limb is met only by the PR that first references the image in production configuration (PR-3b2 of #11637)" matches item 3's mirror limb.

## 5. Per-artifact verdicts

| Artifact | Verdict |
|---|---|
| `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md` (`addendum_2026_12_10` + section 14 item 3 blockquote) | APPROVED as written |
| `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` (Guard 3) | APPROVED (8.1 condition 1; batch-2 condition 2) |
| `knowledge-base/project/plans/archive/20261210-132822-2026-12-05-feat-credential-broker-pr3b-topology-plan.md` AC-L7 | APPROVED (8.1 condition 2) |
| ADR-325 amendments 2026-12-09 and 2026-12-10 | APPROVED (8.1 condition 3); N1 recommended |
| PR #13848 body | APPROVED (8.1 condition 4, AC-L14a) |
| `server/credential-broker/` and `server/egress-adapters/iron-proxy/` production diff after batch 2 | APPROVED under revised condition 5, except `isMethodOverrideQuery` |
| `server/credential-broker/classify.ts` `isMethodOverrideQuery` | CONDITION C1, unmet at `efc64f3d19` |

**Overall: DISCHARGED for the merge of PR #13848, on in-PR condition C1.** The merge is not cleared from the legal side until C1's code, its four rows and its differential test are on the PR head and pass. No re-attestation is needed for that. The operator merge hold (`Operator-authorizes: merging PR-3b1`, #13900) is separate and unaffected.

## Record: C1 landed (2026-12-10, coordinator)

C1 is implemented as the audit prescribes. In `apps/web-platform/server/credential-broker/classify.ts`, `isMethodOverrideQuery` now reads the query in three forms: as decoded, with the invisible characters removed, and as the e3e5bfe310 decoder read it. The third form uses a private `decodePercentRunsLegacy`, a word-for-word copy of the e3e5bfe310 `decodePercent` with one `TextDecoder` per escape run.

`apps/web-platform/test/credential-broker/classify.test.ts` adds the four queries above to the "is an override" rows. It also adds a differential test that copies the e3e5bfe310 reading word for word as its fixture and asserts that HEAD refuses every query that reading refuses, over the targeted corpus. That corpus has more than 1,000 refused queries, the test asserts that floor, and none is lost.

The test was red before the change (4 rows and the differential test failed) and is green after it. The broker and adapter suites pass: 27 files, 1,375 tests. N1 is applied: a reader's note directly after ADR-325's 2026-12-09 amendment (outside the quoted text, which is unchanged) points to item 1 of the 2026-12-10 amendment. Per the disposition, CI checks C1 from here; no re-attestation is owed.

## Record: escalated review changes to the refusal (2026-12-10, coordinator)

The escalated review of PR #13848 made four changes to classification: three to `isMethodOverrideQuery` and its input, and one to the upload-pack route. Each only refuses more, or leaves the refusal set unchanged, so under condition 5 none reopens the re-screen:

- A request-target longer than `MAX_REQUEST_TARGET_CHARS` (16 KiB, `egress-policy.ts`) is refused as `request-target`. This bounds the floor's per-run decoding on agent bytes (performance P2).
- A query key named after an override header (`x-http-method-override`, `x-http-method`, `x-method-override`, compared as header names) is refused as `method-override` (structural map row 4).
- The three readings now run in order and stop at the first that shows an override. The refusal set is the same union.
- The upload-pack POST (`classifyRequest`, `case "upload-pack"`) needs exactly one `Content-Type: application/x-git-upload-pack-request`; any other or none is refused as `content-type` (structural map row 6: a form body, which a Rack-style server reads for `_method` on a POST, never reaches a credential). The real-git test checks that git's own upload-pack POST still classifies as a read.

The `decodePercentRunsLegacy` floor is unchanged. The differential test gained a `%` prefix (the cross-round case) and a count of queries only the floor refuses; the `"%j is an override"` rows gained one row per step all three readings share (the `;`/`&` split, NFKC, 4 to 8 nested escapes) and the header-named keys.
