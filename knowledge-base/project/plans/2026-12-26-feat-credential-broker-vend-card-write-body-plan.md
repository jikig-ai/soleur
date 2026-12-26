---
title: "feat(web): show the body of a GitHub write on the credential broker's approval card"
type: feat
date: 2026-12-26
slug: feat-credential-broker-vend-card-write-body
branch: feat-one-shot-13872-vend-card-write-body
issue: 13872
closes: 13872
priority: medium
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(web): show the body of a GitHub write on the credential broker's approval card

Ref #11637. Ref #13618. Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Overview

When an agent asks to use the workspace's GitHub access for a write such as a pull request or an issue comment, the Owner's approval card names the endpoint and a fingerprint of the content, but not the content. This change puts the content on the card, as plain text, tied to the same bytes the approval binds. The credential-broker flag stays off everywhere.

In short:

1. The exact request text becomes one more field of the hashed action. The builder refuses it unless its sha256 equals the fingerprint of the bytes that will be forwarded, so a mismatch cannot be created, stored, shown or approved.
2. The card shows every member of that text by name (title, branches, description, comment). A request with anything the card cannot name, or cannot show whole, is refused before a card exists. There is no "fingerprint only" card any more.
3. The text is now stored and sent somewhere new, so a CLO ruling was taken first: permitted, on conditions listed below.
4. **No database migration, no flag change and no production write other than the merge.** No workflow file and nothing under `plugins/` changes, so the merge starts only the normal web deploy.

## Problem Statement

`renderVendView` (`apps/web-platform/server/approval/render.ts`) shows a REST write as method, path, query and `sha256 <hex>`, under "Not shown. Your approval covers only a body with this fingerprint:". The approval does bind that exact body, but the Owner cannot read what they approve, and the text is written by an agent that may have read hostile content. One approval can publish that text under the workspace's GitHub connection, also on a public repository (CPO ruling P3 on PR #13848, finding F-UI-5).

## Research Insights

### Where the bytes are today

| Hop | What it holds | After this change |
|---|---|---|
| iron-proxy to the per-session hook process | the full body, in memory | unchanged |
| `classify.ts`, `rest-write` | hashes exactly those bytes (`body_sha256`) and keeps their length | also decodes them and keeps the text |
| hook to dispatcher, fd 3 (`createVend`) | kind, host, fields, a length | the fields now include the text (new crossing, same host) |
| `approval_request.canonical_action` (jsonb) | the fields, no body | the fields include the text (new storage) |
| dispatcher to browser (chat card, re-send after reload, landing page) | the rendered view, no body | the rendered members (new recipient of this text: the Owner, or the verified requester) |
| dispatcher to hook (`listLive`) | ids, status, hash | unchanged: `projectLiveApproval` strips the action |
| push, email, stored inbox title, logs, Sentry | no action text | unchanged |

**Does the fingerprint cover exactly those bytes?** Yes. `body_sha256` is computed over the array that `body()` returned, and adapter obligation 2 makes those the forwarded bytes. The hook (`decideVend`) and the dispatcher (`createVendApprovalRequestForDispatch`) each rebuild the action with `canonicalizeVendAction` and the same HMAC, and `readStoredApproval` re-hashes a stored action before anything is rendered.

### Measured

- The parser rule of T4 was run over 19 body cases and four 65 KB worst cases on Node 26 (scratch script, indicative; production is Node 24, and the Phase 1 timing test is the evidence): plain, `\u`-escaped and nested duplicate keys, `__proto__`, `constructor`, U+0000, a lone surrogate, a BOM, `null`, `"true"` for a boolean, invalid and overlong UTF-8 are all refused. Slowest accepted body 1.5 ms; 9,000 keys refused in 8.5 ms; 60,000 nested brackets refused in 6.2 ms.
- A 65 KB body made only of escaped quotes gives a channel frame of 130,075 bytes, against `MAX_FRAME_BYTES` of 262,144.
- Decoding with `fatal: true, ignoreBOM: true` and encoding again reproduced the input for every one of 20,000 random byte strings that decoded.

### Premise Validation

#13872, #11637 and #13618 are open. The body is absent from every render path on `origin/main`, so this is a build, not a repair. `collision-precheck.sh 13872` returns only this branch's own draft #14747. PR-3e is draft #14745, with no files pushed (read 2026-12-26). No ADR rejects showing the content; ADR-309's addenda of 2026-11-29 and 2026-12-07 record "`body_sha256` and no body" as the shape at the time. `BoundValue` in the card does not bound a single long line (it scrolls on newline count only), so it cannot be reused as is.

### Property List

1. An Owner can read, before deciding, every value the write sends to GitHub.
2. What the card shows is derived from the same text the approval's hash binds; a mismatch is refused.
3. Content that cannot be shown whole never yields a card that could be approved.
4. Agent text cannot act as markup, load anything, hide characters, or pass for Soleur's own words.
5. The text reaches nobody and nothing beyond the CLO's ruled scope.

### Cut List

- Raw JSON view: property 1 is met by naming every member; refusing unknown members covers the rest (T4, T9).
- JSON tokenizer: `JSON.parse` plus a key count already finds duplicates (T4).
- Gating Approve on scrolling, whitespace detectors, styled markers: no property (T5, T6).
- A larger channel frame, a new RPC, a new table or column, a new hash version: existing parts carry it (T1, T3, T10).
- After plan review: a change to `channel-client.ts` `send`, a second cap in `vend-create.ts`, card texts on the wire, a bottom fade, new mutation-battery rows, production row counts before merge (T16, T19, T23, L12).
- A fingerprint-only fallback card: breaks property 3 (T2).

### Institutional learnings applied

- `2026-07-05-invisible-char-neutralization-strip-by-unicode-category-not-enumeration.md`: reuse `revealInvisible` (category-based) and test each family.
- `2026-10-13-a-heuristic-scorer-over-attacker-text-needs-a-cost-bound-and-a-bypass-model-before-its-first-green.md`: a worst-case timing test at the cap is permanent.
- `2026-12-24-wire-preserving-json-stubs-and-rfc8259-unicode-escape-split.md`: fixtures are literal bytes, never re-serialized; include `\u`-escaped keys.
- `2026-05-07-typed-optional-field-wire-drop-caught-by-user-impact-reviewer.md`: assert the field at every hop, not only at both ends.
- `2026-11-08-a-credentialed-helper-must-run-its-verified-copy-and-a-refactor-strands-the-batteries-that-guard-it.md`: re-drive the Guard 1 rows anchored in `canonical.ts` after it changes, and check that the new body rule does not mask them (T16).
- `2026-10-13-a-sibling-session-shipped-the-same-fix-while-i-planned-and-review-found-it-three-hours-later.md`: repeat the collision check at the start of work and before merge (PR-3e).

### Stack skills and community check

`soleur:typescript-node` and `soleur:nextjs-react` apply (`stack=nextjs`). `soleur:ai-elements` does not (`AI_CHAT_SCREEN=no reason=no-ai-sdk`). No community skill was installed; `emiliaprotocol/emilia-protocol` treats the same problem and escapes free text the same way.

## Research Reconciliation: Issue and Brief vs. Codebase

| Claim | Reality | Plan response |
|---|---|---|
| "pull request, issue comment and so on" | The allowlist admits exactly two writes: `POST /repos/{r}/pulls` and `POST /repos/{r}/issues/{n}/comments` (`VEND_REST_ENDPOINTS`) | Both get a member table; a new endpoint without one does not compile |
| "or a safe rendering of it" (issue) | The body is JSON; raw, it is one line full of `\n` escapes | Decoded members, plain text (T4) |
| "handle long and non-text bodies" | Transport cap is 3 MiB; channel frame 256 KiB; JSON validity is not checked today | 64 KiB cap; anything not shown whole is refused (T2, T3) |
| "Do not rewrite existing strings" | `helper.body` starts "Not shown.", which becomes untrue | A new key replaces its use; the old constant stays byte-identical and unused, for PR-3e to retire (T7) |

## Rulings

All are rows of `knowledge-base/project/specs/feat-one-shot-13872-vend-card-write-body/decision-challenges.md`. No operator question is open.

- **CLO (L1-L13), 2026-12-26; L1-L9 taken before the design was fixed.** Storing the text in `canonical_action` for kind `rest`, moving it from the hook to the dispatcher, and showing it to an Owner or the verified requester are permitted. Retention: 30 days after the terminal state, cleared at once for the requester's rows on account erasure, backups as today. Conditions: one stored copy (the exact text), at most 128 KiB, a refused body leaves only a closed-set reason, inert text only, notice `b11-v2`, memo addendum, attestation, and the no-leak test. No full DPIA for state B.
- **CTO (T1-T23), 2026-12-26.** Field shape, refusal instead of fallback, 64 KiB, decoded closed member set, bounded box, wire shape, ADR addenda, one PR, no production write. T16-T23 amend earlier rows after plan review; the later row wins.
- **CPO (P1-P7), 2026-12-26.** Approved with conditions C1-C6; sign-off stands on the finished plan.

## Proposed Solution

### What the Owner sees

| Case | Card |
|---|---|
| Pull request | Title, From branch, Into branch, Draft, Let maintainers edit, Description, each on its own labelled row |
| Comment | Comment |
| Description or comment text | Plain text in a box that is always bounded and scrolls by mouse, touch and keyboard. Directly under the box, always: its number of lines and characters, and that the rest is reached by scrolling. So a cut box never looks complete |
| Bidi, zero-width, control characters | Visible `<U+XXXX>` codes. Tab, line feed and CRLF act as white space |
| Markdown, HTML, links, images | The literal characters. Nothing is rendered or loaded |
| Description not sent / sent empty / sent as the word "none" | "No description in this request." / "The description is included but empty." / the word in the box, with its size line. The first two are a different element, so typed text cannot imitate them |
| Draft or maintainer setting not sent | "Not set. GitHub decides." |
| `head` is `user:branch` | The full value, plus a line saying the part before the colon is a GitHub account |
| Over 64 KiB, not UTF-8 (binary), not a JSON object, empty body, duplicate, unknown or missing member, wrong type | No card. The write is refused and the agent is told why, and told to tell the user |
| Content missing from the view (older server, fault) | A line saying the content can't be shown here; no Approve; Deny stays (T12) |
| Requester who is not an Owner | The same content, no buttons (unchanged rule) |
| Another member | The redacted card (unchanged) |
| Decided, used or expired | The content, until the existing 30-day removal |

### How the shown text is tied to the approval

One leaf module, `apps/web-platform/server/approval/vend-rest-body.ts`, is used by the classifier, the schema and the renderer, so they cannot disagree. It imports nothing at run time; `canonical.ts` imports it, never the reverse (a cycle there would break the eight live tools at load).

```ts
export const VEND_REST_BODY_CAP_BYTES = 65_536; // raw UTF-8 bytes of the JSON body
export type VendRestBody =
  | { endpoint: "pull-request"; title: string; head: string; base: string; body?: string; draft?: boolean; maintainerCanModify?: boolean }
  | { endpoint: "issue-comment"; body: string };
/** The exact text, or null. Fatal UTF-8; a BOM is kept, so JSON refuses it. */
export function decodeVendRestBody(bytes: Uint8Array): string | null;
/** The members, or null for anything the card could not show whole, an unknown template included. Never throws, never echoes. */
export function parseVendRestBody(template: VendRestTemplate, text: string): VendRestBody | null;
export function isStorable(v: unknown): boolean; // moved from canonical.ts, unchanged
```

- **Tables.** The member tables live in the leaf. `VEND_REST_ENDPOINTS` and its matcher stay in `canonical.ts`, where battery rows anchor; the row literals and the text inside the predicate stay byte-identical, because G1-CV16 to CV23 anchor on them. One function returns the matched row's `path` template, `isVendRestEndpoint` becomes a wrapper over it, and that template is the key of the member tables (`VendRestTemplate` is its type, by `import type`; `satisfies` makes an endpoint without a table a compile error). At run time a template without a table gives null, never a `TypeError`: a throw inside the zod refinement would escape `safeParse`, and under G1-CV16 exactly that row exists.
- **Parser.** `JSON.parse`; a plain object; the number of string tokens followed by a colon equals the number of own keys (finds a duplicate, `\u`-escaped spellings included). The count runs after `JSON.parse` succeeded and consumes whole string tokens from left to right (`"(?:[^"\\]|\\.)*"`), so a quoted colon inside a value is never counted; every member known, required ones present, types exact; every decoded string storable (no U+0000, well formed, so no two values can look alike as a replacement glyph); `title` 1-256, `head` and `base` 1-255 code points, no `\p{Cc}`.
- **`classify.ts` (`rest-write`):** cap, decode, parse, then `body: text` beside `body_sha256`.
- **`canonical.ts`, `rest` arm:** `body: z.string()` required, and one refinement that stops at the first failure: endpoint, byte length at most the cap, `sha256(utf8(body)) === body_sha256`, parse not null. The builder, `isHashableAction` and `readStoredApproval` all pass through it. `CANONICAL_VERSION` stays 1.
- **`render.ts`:** `renderVendView` builds `vend.body` from the parser and throws if it returns null; the emitter reports that, and a stored row reads `unverifiable`. Nothing is stored in decoded form.

What the card leaves out is JSON white space, escape spelling and member order. They change the fingerprint, not what GitHub receives as values.

### Refusals

| Condition | Reason / subreason | Where |
|---|---|---|
| REST body over 64 KiB | `body-too-large` / `body-over-card-cap` | `classify.ts`; for bodies cut at the 3 MiB transport cap, `intercept.ts` step 3, route `rest-write`, only when the bytes received exceed 64 KiB (L10) |
| Not UTF-8, BOM, not JSON, empty, not an object, duplicate, unknown or missing member, wrong type, control character or empty `title`, `head` or `base` | `invalid-action` / `body-not-showable` | `classify.ts` |
| An unreadable body (`complete: false`, small) | `body-too-large`, no subreason, as today | `intercept.ts` step 3 |
| sha256 mismatch (cannot come from `classify`) | `invalid-action` | `canonicalizeVendAction`, both processes |

`body-over-card-cap` and `body-not-showable` join `VEND_INTERCEPT_SUBREASONS`, `CHANNEL_SUBREASONS` and the `Classification` type. A refused body makes no approval read, RPC, row or card, and no log line carries its text or size.

### Channel

No change. `encodeFrame` checks the encoded size before anything is written, and valid JSON at the cap at most doubles, so the largest frame is about half of `MAX_FRAME_BYTES`. A test pins `2 * VEND_REST_BODY_CAP_BYTES + 8 KiB <= MAX_FRAME_BYTES`.

### Wire and card

`vend.body = { endpoint: "pull-request" | "issue-comment", entries }`. Entries are a union on `kind`:

- `line { label, text, helper: string | null }`
- `box { label, text, helper: string }` (the size line, computed by the server; never null)
- `note { label, text }` (fixed server text only)

Mirrored in `lib/types.ts` and `lib/ws-zod-schemas.ts` (strict, optional key, `entries` non-empty). The card takes the heading, the intro and the pull-request sentence from `VEND_CARD_COPY`. `rows[]` is unchanged except for the helper key of the fingerprint row. The text is not copied into `view.fields`. In `approval-request-card.tsx` a vend-only `VendBody` renders after the bound rows; values are React text nodes through `revealInvisible`; `BoundValue` is not touched.

**Versions.** A tab opened before the deploy drops a frame with the new key until it is reloaded (ADR-309 addendum (f)). The hook ships in the dispatcher's image, so those two cannot differ. Two web hosts can: old code rejects a row with `body`, new code one without. Both fail closed. Rule for flag-on, recorded in ADR-309 and on #13946: flag on only when every web host runs this release; flag off before a rollback past it.

## New strings (hand-off to PR-3e, #13618 and draft #14745)

Every existing string stays byte-identical. PR-3e owns final wording; these are additions only, each with a row in the copy deck.

| Key in `VEND_CARD_COPY` (or agent text) | Text |
|---|---|
| `label.prTitle` / `prHead` / `prBase` / `prDraft` | Title / From branch / Into branch / Draft |
| `label.prMaintainerEdits` / `prDescription` / `comment` | Let maintainers edit / Description / Comment |
| `bodyBlock.heading` | What your agent asked to post |
| `bodyBlock.intro` | Written by your agent and shown as plain text. A hidden character appears as a code such as <U+200B>. Anyone who can open this repository on GitHub can read what is posted there. |
| `bodyBlock.prScope` | This approval covers opening the pull request only. It does not review the changes on the branch, and the branch can still change. |
| `bodyBlock.yes` / `no` / `notSet` | Yes / No / Not set. GitHub decides. |
| `bodyBlock.descriptionAbsent` | No description in this request. |
| `bodyBlock.descriptionEmpty` / `commentEmpty` | The description is included but empty. / The comment is empty. |
| `bodyBlock.size(lines, chars)` | {n} lines, {m} characters in total. If the text is longer than the box, scroll inside it to read the rest. (singular: 1 line, 1 character) |
| `bodyBlock.headOwner` | The part before the colon is the GitHub account or organization this branch comes from. |
| `bodyBlock.missing` | This card can't show what your agent asked to post, so it can't be approved here. Reload to try again. If this message stays, let the request expire and ask your agent again. |
| `helper.bodyFingerprint` (drawn under the hash, as today) | An approval covers only a body with the fingerprint above. |
| agent, `body-too-large` / `body-over-card-cap` | This request's JSON body is larger than 64 KiB, including JSON escaping, the most the Owner's approval card can show in full, so no new approval card was shown. The Owner's GitHub access was not used for this request. Tell the user. Shorten the text and ask again; do not split it into several requests unless the user asks. |
| agent, `invalid-action` / `body-not-showable` | The Owner's approval card can show only a plain UTF-8 JSON object for this request, so no new approval card was shown. A pull request takes `title`, `head`, `base` and optionally `body`, `draft` and `maintainer_can_modify`; a comment takes `body` only. Each member may appear once, as text (true or false for `draft` and `maintainer_can_modify`). The Owner's GitHub access was not used for this request. Tell the user. If the request needs any other member, do not drop it and do not retry. Otherwise correct the request and retry once; if it is refused again, stop. |

The CPO agreed every string above (P1, P4, P7). The intro's audience sentence must never become "only people who can open this repository" (L13).

**Coordination with PR-3e.** It may edit `lib/approval-copy.ts`, the copy deck, the DPIA memo and possibly the notice. This PR only adds keys and deck rows. For the memo, L7 applies: the first PR to merge takes section 17, frontmatter keys carry the issue number, and this PR owns every sentence about the REST body. Whoever merges second rebases. At the start of work, post one comment on #13618 that lists the new keys, the now-unused `helper.body`, and that #13872 blocks flag-on until this merges (C4, C6).

## Files to Edit

Code, under `apps/web-platform/`:

- `server/approval/canonical.ts`: `body` field, one refinement, endpoint key from the matcher, `isStorable` import, header comment
- `server/approval/render.ts`: `VendView.body`, fingerprint helper key
- `server/credential-broker/classify.ts`: cap, decode, parse, field, `Classification` subreasons
- `server/credential-broker/intercept.ts`: step 3 subreason for a REST write
- `server/credential-broker/vend-agent-text.ts`: two texts
- `server/credential-broker/vend-audit-keys.ts`: two subreasons
- `server/credential-broker/b1-notice-version.ts`: `b11-v2`
- `server/egress-chain/protocol.ts`: `CHANNEL_SUBREASONS`
- `lib/approval-copy.ts`: new keys only
- `lib/types.ts`, `lib/ws-zod-schemas.ts`: `vend.body`
- `components/chat/approval-request-card.tsx`: `VendBody`, the T12 guard

Tests, under `apps/web-platform/test/`:

- `approval/`: `canonical-vend.test.ts`, `vend-view-completeness.test.tsx`, `wire-parity.test.ts`, `vend-card-emit.test.ts`, `copy-deck.test.ts`, `render-sink-scan.test.ts` (readers of `fields.body`), `hash-key.test.ts`, `landing-page.test.tsx`
- `components/`: `approval-vend-card.test.tsx`, `approval-landing.test.tsx`
- `credential-broker/`: `classify.test.ts`, `intercept.test.ts`, `vend-create.test.ts`, `vend-decision.test.ts`, `vend-agent-text.test.ts`, `vend-audit.test.ts` (pins the subreason list), `channel-deps.test.ts`, `session-scope.test.ts`, `dark-boundary.test.ts` and `transport-boundary.test.ts` (leaf pins), `b1-seam.test.ts`, `b11-notice-version.test.ts` (its drift row hard-codes `b11-v2`; it becomes `b11-v3`)
- `credential-broker/conformance/`: `cases.ts`, `row-ids.test.ts`, `verdict-freeze.test.ts` (never `verdicts-87db69acd1.ts`)
- `egress-chain/protocol.test.ts`, `egress-adapters/iron-proxy/channel-client.test.ts`, `egress-adapters/iron-proxy/hook-closure.test.ts` (28 to 29 files)
- `infra/egress-chain/session-rows.ts` (its REST write must carry a valid body)
- `rls-fuzz/approval-request-vend-surfaces.integration.test.ts` (sweep and erasure clear a row that holds a body)

Records:

- `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`: new section and `addendum_2026_12_26_13872` key; `Superseded` markers at section 2 (the `approval_request` row and the 2026-12-11 marker), gate B-5, R1, R4, section 15 item 2, section 12 limb (vi) with the on-state toggle copy, Q-1
- `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`: `b11-v2`, section 1.2, history entry
- `knowledge-base/legal/legitimate-interest-assessments/2026-12-credential-broker-b1-b11-stores-lia.md`: dated re-read note
- `knowledge-base/legal/article-30-register.md`: PA-43 scope note, (b), (g)(4) and Maintenance item 20(b), each with a Superseded marker; (c) stays
- `knowledge-base/legal/compliance-posture.md`: the PR-3c row (version, and the two published `b11-v1` pointers owed before the first notice row) and the C-5 row
- `knowledge-base/engineering/architecture/decisions/ADR-309-durable-action-bound-approval-requests.md`, `ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`: addenda
- `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `model.likec4.json` (regenerated)
- `knowledge-base/product/design/approvals/credential-vend-copy-deck.md`: a row per new string; the "REST, Body" row marked superseded in use, its text kept
- `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`: the two subreasons, which page nobody

## Files to Create

- `apps/web-platform/server/approval/vend-rest-body.ts`
- `apps/web-platform/test/approval/vend-rest-body.test.ts`
- `apps/web-platform/test/credential-broker/vend-body-no-leak.test.ts`
- `knowledge-base/legal/audits/2026-12-counsel-review-13872.md` (written by the CLO agent on the reviewed head)
- `knowledge-base/product/design/approvals/vend-card-write-body.pen` and its screenshots (moved from this branch's `wireframes/` spec folder)

**Not touched (L6):** `docs/legal/**` and mirrors, `TC_VERSION`, the DPA, PA-2, PA-8, PA-37, PA-38, `BROKER_LIVE_PROMPT_ADDENDUM`, `channel-client.ts`, `vend-create.ts`, `.github/**`, `plugins/**`, `test/approval-guard1-mutation.test.sh`, every migration, every flag.

## Open Code-Review Overlap

None. 103 open `code-review` issues were searched for ten of the planned paths.

## Implementation Phases

### Phase 0: Preconditions

- Repeat the collision check: `collision-precheck.sh 13872`, `git log origin/main -- apps/web-platform/lib/approval-copy.ts knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`, and the file list of draft #14745.
- Re-read every file in Files to Edit; the anchors named here are symbols, not line numbers.

### Phase 1: Failing tests first

- `vend-rest-body.test.ts` with literal byte fixtures: every row of the "What the Owner sees" and "Refusals" tables, the cap and cap plus one, multi-byte text at the cap, a description that itself quotes JSON (`\"title\": \"x\"`) and must be accepted, a template without a member table (null, no throw), and a worst-case timing row (under 250 ms, a generous bound for a shared host).
- Six named rule tests (T16), each fixture breaking exactly one rule: sha256 equality, closed member set, duplicate count, storable decoded string, schema cap, fatal decoding. The storable-string test goes through `canonicalizeVendAction`, which has no storability check of its own. Each is driven red once by removing its rule; the result goes to `session-state.md`.
- `canonical-vend.test.ts`: "a body field throws in both kinds" becomes: required on `rest`, still refused on `git-push`; a one-character change with the old sha256 throws; an unparsable body with a correct sha256 throws; tool-call hash vectors unchanged. The must-refuse path, method, host and query tests keep their names, take a valid body and also assert `isVendRestEndpoint(...) === false`, so the body rule cannot hide a battery mutant.
- `vend-view-completeness.test.tsx`: each member changed alone changes the card; `body` joins the field-list pin.

### Phase 2: Binding (parser, schema, classifier)

- `vend-rest-body.ts`, `canonical.ts`, `classify.ts`, `intercept.ts` step 3, the two subreasons on both sides, the two agent texts.
- Update every REST fixture to a valid body. In `conformance/cases.ts` (L10): row 19 keeps its ID and `pending` verdict with a valid 64 KiB body and says which cap; new refused rows for the old 3 MiB body, 64 KiB + 1 and a not-showable body; row 7a gains the subreason through `SUBREASON_SPLITS` (its `from` may be null); rows 7b, 19b and 20 keep null; row 46 gets a complete pull request body; rows 39a-39e keep `placeholder-position`, because step 3 runs first.
- Run battery rows G1-CV1 to CV23 and G1-VC1 to VC5 locally; every one must still be killed.

### Phase 3: The card

- `render.ts`, `lib/types.ts`, `lib/ws-zod-schemas.ts`, `lib/approval-copy.ts`, `VendBody`, the T12 guard (only for `vend.kind === "rest"`; a tool-call card keeps its render and its Approve).
- Box: height at most `min(18rem, 50dvh)`, `overflow-y: auto`, no `overscroll-behavior: contain`, `tabIndex=0`, `role="region"`, an accessible label with the field name; the size line outside it; the block last in the bound area, outside any `aria-live` area. Tab order: box, Deny, Approve. The existing `broker_off` focus move stays.
- Compare a rendered screenshot with the committed wireframe frames.

### Phase 4: No leak, retention, cost

- `vend-body-no-leak.test.ts`: a marker in every member at once, driven through one create, one RPC error whose message and details contain it, one render or send failure, and a table of refusals. Absent from every pino line at every level, Sentry event, audit line, push, email, stored and enriched inbox title, `inbox_list` result, agent text and dispatcher-to-hook frame. In the browser: a malformed card frame that holds the marker is dropped, and the Sentry payload does not contain it. Positive control: the marker is in the card frame.
- Sweep and erasure on a row that holds a body.
- `enrichApprovalInboxRows` timed with 100 rows of 64 KiB: record the figure, assert only 10 s. Over 250 ms adds an item to #13946 (T22).

### Phase 5: Records

- DPIA memo, notice v2 with the version constant, LIA note, register token, posture rows, ADR-309 and ADR-325 addenda, C4, copy deck, wireframe move. Every legal text is conditioned: "takes effect on the merge of PR #14747; describes production only from the first flag-on".
- The notice's old version is quoted in more places than change: run `git grep -n 'b11-v1' -- knowledge-base/legal docs/legal` and match each hit to L11 (changes, or stays as a historical or example mention).

### Phase 6: Gates

- Pre-ready checks, the ratchet lane and any workflow-consumer suites it selects. CI's required checks on the pushed head are the gate for the full battery.
- `egress-chain-measure.yml` green on the reviewed head.
- CLO attestation on the reviewed head.
- Flag check: `FLAG_CREDENTIAL_BROKER=0` in dev and prd, zero Flagsmith overrides (read-only).
- Write the red-drive results, the inbox figure, the flag check, the run URL and the attestation path to `session-state.md`, from which `ship` fills the PR body.
- Add the pre-flag-on items to #13946: battery rows for the body rules (T16), the version and rollback rule (T20), the notice count with v2 for anyone holding v1 (L12), the two published `b11-v1` pointers (L11), the agent prompt gap (T15), and the inbox cost if it applies.

## Production effects

- **Writes on or after merge: none other than the merge and its normal web deploy.** No migration, flag, Doppler or Terraform change. `canonical_action` is checked only as a jsonb object (migration 198), and `b11-v2` satisfies the existing CHECK of migration 202. No planned file matches the path filters of the Sentry or infrastructure apply workflows, and none is under `plugins/soleur/`, so no plugin release starts (T16).
- **Production reads before merge:** the flag check only. The notice count moved to the flag-on list (L12); the REST-row count was cut (T23).

## Alternative Approaches Considered

| Alternative | Why not |
|---|---|
| Send the text in the live card frame only, never store it | An Owner who is away, reloads or opens the inbox link gets a card without it |
| Keep it in dispatcher memory for the hour | Lost on deploy and on another host |
| Store it only while pending | Needs a migration and breaks the re-hash of decided rows |
| Exact raw JSON on the card | One long line of escapes; a non-technical Owner cannot read it |
| Fingerprint-only card with a warning when the body can't be shown | An injected agent can trigger it at will |
| Truncate with "more text not shown" | An approval would cover text nobody saw |

## Infrastructure (IaC)

None. No new resource, host, secret or vendor.

## Architecture Decision (ADR/C4)

### ADR

No new ADR (T8). Amend in this PR:

- **ADR-309, addendum (Ref #13872):** the vend's REST action carries the exact body text beside its sha256, equality is part of the schema, and a body the card cannot show whole is refused. Supersedes "`body_sha256` and no body" (2026-11-29 addendum). Records the version and rollback rule (T20) and the accepted residuals: T6, P6, the pre-deploy tab, and that the card omits JSON white space, escape spelling and member order.
- **ADR-325, amendment:** the `createVend` frame now carries REST body text from the hook to the dispatcher; nothing carries it back. The 2026-12-15 item that names the notice version gets a marker.

### C4 views

All three model files were read for the approval path. The Owner (`founder`), GitHub, the `approvalStore`, `egressHook` and `egressInjector` elements and their edges are modelled, and no actor, system, store or edge is added. Edits: the `egressHook` description (what `createVend` carries), the `approvalStore` description (it still says eight gated tools only; add that a vend REST row holds the write's text), and the `b11-v1` token in the `views.c4` dynamic step. Regenerate `model.likec4.json` and run the two C4 tests.

### Sequencing

True at merge, dark until the flag: the addenda say so.

## User-Brand Impact

- **If this lands broken, the user experiences:** an approval card on the chat or on `/dashboard/approvals/[id]` that hides, cuts or misstates the text of a pull request or comment, so an Owner approves words they never saw and they appear under their GitHub connection.
- **If this leaks, the user's data is exposed via:** the `approval_request.canonical_action` column, the card's WebSocket frame, or a log or Sentry event carrying the pull request or comment text to someone other than the Owner or the requester.
- **Brand-survival threshold:** single-user incident
- **Threshold decision (challengeable):** one wrongly approved public post is enough to break one customer's trust, so the tier does not wait for a pattern.

Artifact and vector pairs for `soleur:engineering:review:user-impact-reviewer`:

- chat card, long text cut without saying so: the size line and the box tests
- landing page, content missing: the T12 guard
- refusal the Owner never hears about: the agent texts tell the user on the first refusal
- text in telemetry: `vend-body-no-leak.test.ts`
- text in the inbox row or a notification: the same test

CPO sign-off: given at plan time with conditions C1-C6 (P1).

## GDPR / Compliance

Regulated surface (an existing store gains a new data class). The CLO rulings L1-L13 answer the gate: lawful basis Art. 6(1)(b), and 6(1)(f) for staff and third parties; no new recipient, sub-processor or transfer; retention and erasure as PA-38; no Art. 9 intent, though free text can contain anything an agent writes, bounded by the same access and 30 days. PA-38 itself is amended at Gate B-8, not here. Draft material, v1 internal sign-off, not external legal advice.

## Observability

```yaml
liveness_signal:
  what: "the existing warn line 'credential-vend refused' (hook, through the dispatcher), with subreason body-over-card-cap or body-not-showable; 'credential-vend vended' is info, host journal only"
  cadence: "per request, only while the broker flag is on"
  alert_target: "none for the two new subreasons, by design (CTO T21): one Sentry issue per reason and subreason pair, no email"
  configured_in: "apps/web-platform/server/credential-broker/vend-audit.ts; the paged pairs stay in apps/web-platform/infra/sentry/issue-alerts.tf, unchanged"
error_reporting:
  destination: "Sentry web-platform project through the existing vend refusal event"
  fail_loud: "reason and subreason tags with their own fingerprint; the agent tells the user on the first refusal"
failure_modes:
  - mode: "an agent keeps sending bodies the card cannot show"
    detection: "refusal events from the hook with one of the two new subreasons"
    alert_route: "none by design; visible as its own Sentry issue"
  - mode: "hook and dispatcher disagree on an action"
    detection: "approval-unavailable with subreason hash-divergence, or invalid-action from createVend with no subreason"
    alert_route: "credential-vend-refused for hash-divergence; invalid-action pages nobody (both ship in one image and fail closed)"
  - mode: "a stored row no longer passes the schema"
    detection: "the approval-reattach-failed Sentry event, and the landing page's cannot-be-shown text"
    alert_route: "none; Sentry event only"
  - mode: "the card has no content to show"
    detection: "the vend card emit failure event; the card itself draws no Approve and says so"
    alert_route: "none; Sentry event only"
logs:
  where: "pino to Better Stack through the existing pipeline; never the body or its size"
  retention: "as the existing Better Stack source"
discoverability_test:
  command: "grep -oh body-over-card-cap apps/web-platform/server/egress-chain/protocol.ts"
  expected_output: "body-over-card-cap"
```

In-surface probe for the blind surface (the per-session hook): the refusal is emitted by the hook, and its reason and subreason separate too long, not showable, wrong content type, wrong encoding and stand-in misuse in one event. The discoverability command proves only that the channel accepts the value; with the flag off there is no live signal to read.

## Guard Contract

### Guard 1 — the shown text is the bound text

**Property.** No vend REST action can be hashed, stored, read back or rendered unless its `body` is the exact text of the bytes behind `body_sha256` and every member of it is on the card.

**Assembly.** The chokepoint is the `rest` arm of `VEND_SCHEMA`, reached by `canonicalizeVendAction` (hook and dispatcher) and by `isHashableAction` (every `computeActionHash` and `readStoredApproval` call). The second chokepoint is `renderVendView`, the only builder of `vend.body`, reading the same parser. Any third reader of `fields.body` is a defect; `render-sink-scan.test.ts` gains a source scan for readers of the field.

**Threat model.** Accidental drift by a later edit. Someone who edits the guard and its test together is out of scope.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | drop the sha256 equality refinement | RED |
| 2 | accept an unknown member (open the closed set) | RED |
| 3 | drop the duplicate-key count | RED |
| 4 | drop the storable check on decoded strings | RED |
| 5 | drop the byte cap in the schema | RED |
| 6 | `fatal: true` becomes `false` in the decoder | RED |
| 7 | `renderVendView` skips the last entry after a compliant first (second member lost) | RED |
| 8 | the completeness test's member list is emptied (own dispatch: it must report a count of zero as a failure) | RED |
| 9 | make `body` optional in the schema | RED |

All nine are driven once by hand at work time and recorded in `session-state.md`. Rows 1-6 each have a named unit test (T16); battery rows for them are a pre-flag-on item on #13946.

**Harness rows.** Suite edit that must go RED: build the fixtures with `JSON.stringify` of a parsed object instead of literal bytes (the duplicate-key and escape cases vanish, and the case-count pin fails). Must-PASS inputs that are not the canonical one: a body with legal white space between tokens, `\u003c` escapes and a different member order; a comment in Arabic and one with emoji.

**Anchor.** The stored value is the fingerprint, and it is checked against the text itself, not against a file in this commit. For the strings, the copy deck is the second record.

### Guard 2 — the text reaches nobody else

**Property.** The write's text appears only in the action row, the `createVend` frame and the card view of an Owner or the verified requester.

**Assembly.** Every sink the vend path can reach: `logger`, `reportApprovalOp` and `captureException` paths, `auditFields`, `notifyApprovalRequested`, `renderApprovalInboxTitle`, `inbox_list`, `VEND_AGENT_TEXT`, and each dispatcher-to-hook message. The test captures the transports, not a list of call sites.

**Threat model.** Accidental drift by a later edit, as in Guard 1.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | log the canonical action in the create error path | RED |
| 2 | `projectLiveApproval` returns the whole row | RED |
| 3 | the inbox title appends the pull request title after the compliant path text | RED |
| 4 | the redacted view for another member keeps `vend.body` | RED |
| 5 | the capture taps nothing (own dispatch: the positive control finds no marker in the card frame or captured lines are zero) | RED |

**Harness rows.** Suite edit that must go RED: remove the marker from the request fixture (the positive control fails). Must-PASS input: a body whose text names a path and a repository that legitimately appear in the inbox title.

**Anchor.** None stored; the test compares live output.

## Encryption Posture

No new store and no new connection: the text joins `approval_request` in Supabase, and crosses the existing in-host socketpair and the existing TLS WebSocket. Detection does not fire.

## Domain Review

**Domains relevant:** Legal, Engineering, Product

### Legal

**Status:** reviewed
**Assessment:** see Rulings (L1-L13). Permitted on conditions; its merge conditions are carried in the acceptance criteria.

### Engineering

**Status:** reviewed
**Assessment:** see Rulings (T1-T23).

### Product/UX Gate

**Tier:** blocking
**Decision:** reviewed
**Agents invoked:** soleur:product:spec-flow-analyzer, soleur:product:cpo, soleur:product:design:ux-design-lead
**Skipped specialists:** soleur:marketing:copywriter (CPO ruling P5: #13618 owns the sign-off and blocks flag-on)
**Pencil available:** yes

#### Findings

- CPO: approved with conditions C1-C6; sign-off confirmed on the finished plan (P7).
- Spec-flow: 13 gaps. Closed here: content missing from the view (T12), control characters and length in titles (T15), the heading on settled cards, the over-3-MiB text (T14), copy details. Accepted: identical inbox rows (P6), the pre-deploy tab (ADR-309 (f)), another-person requester's card staying old after an HTTP decision (ADR-309 2026-12-24 (c), older than this change), the agent prompt (T15, recorded on #13946).
- Wireframes: seven frames in `knowledge-base/project/specs/feat-one-shot-13872-vend-card-write-body/wireframes/vend-card-write-body.pen` (A pull request in chat, B long comment on the landing page, C hidden characters, D absent, empty and "none" descriptions, E 390 px, F requester, G content missing). Ready for async review; the PNG exports beside it are untracked by `.gitignore` and are moved with the `.pen` in Phase 5. **Location:** the planning session could write only under `plans/` and `specs/`, so the new `.pen` is committed in the spec folder and not yet under `knowledge-base/product/design/`, where `deepen-plan` Phase 4.9 looks. That gate's path match is met only by the existing card file this design extends, `knowledge-base/product/design/approvals/credential-vend-approval.pen`; the move in Phase 5 closes the gap.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "the credential broker's approval card must show the body of a GitHub write (pull request, issue comment and so on) before an Owner approves it, not only a fingerprint" [brief] | Phases 2-3 | mapped |
| 2 | "Show the body, or a safe rendering of it, on the card before the core ships with the card." [issue #13872] | Phases 2-3 | mapped |
| 3 | "render it safely as text" [brief] | Phase 3, `VendBody` | mapped |
| 4 | "handle long and non-text bodies" [brief] | Phase 2 refusals, Phase 3 box | mapped |
| 5 | "make sure what is shown is exactly what the approval binds" [brief] | Guard 1, `canonical.ts` | mapped |
| 6 | "If the body would have to be stored or sent somewhere new, get a CLO ruling first." [brief] | Rulings L1-L9, Phase 5 | mapped |
| 7 | "Do not rewrite existing strings; coordinate any new ones with it." [brief] | New strings section, AC 12 | mapped |
| 8 | "The broker flag stays off everywhere." [brief] | Production effects, AC 15 | mapped |
| 9 | "Ask me before any production write other than the merge itself." [brief] | Production effects: none planned | mapped |
| 10 | "CI is the gate for the full battery only; the pre-ready checks, the ratchet lane and its selected workflow-consumer suites still run." [brief] | Phase 6 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Parser, schema, classifier (Phase 2) | asks 1-5 | asked |
| Card block and wire shape (Phase 3) | asks 1-4 | asked |
| Step 3 subreason (T14) | ask 4 | asked |
| No-leak, retention and inbox-cost tests (Phase 4) | — | inferred — justification: merge conditions 1 and 6 of the CLO ruling that ask 6 required, and CTO T22 |
| DPIA memo, notice v2, LIA, register, posture, attestation | ask 6 | asked |
| ADR-309 and ADR-325 addenda, C4 | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable`; the recorded "no body" would be false |
| Six rule tests and the Guard 1 re-run | ask 5 | asked |
| Runbook line, #13946 items | — | inferred — justification: the runbook lists which refusals page, and the flag-on conditions of T15, T16, T20, L11 and L12 need one place |
| Copy deck rows, #13618 comment | ask 7 | asked |
| Wireframe | — | inferred — justification: `wg-ui-feature-requires-pen-wireframe` |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: about 50 | Estimated changed lines: about 1,500, of which about 400 are product code
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — the seam would be code and tests first, legal records second. Not taken: ruled one PR by CTO (T9) and required by CLO (L6), because notice v1 and the memo state "no body stored" and would be false between the two merges.

## Acceptance Criteria

### Functional

- [ ] AC1. A pull request card and a comment card show every member of the request body by name, on the chat card and on the landing page.
- [ ] AC2. `fields.body` is required on `rest`, refused on `git-push`, and refused unless its sha256 equals `body_sha256`; a stored row with a changed body reads `unverifiable`.
- [ ] AC3. Changing any one member of the body changes the rendered card (completeness test, with a pinned member count).
- [ ] AC4. Every row of the Refusals table refuses with its reason and subreason, with zero approval reads, RPCs, rows and cards.
- [ ] AC5. The cap holds at 65,536 bytes and refuses 65,537 in the classifier and in the schema, without parsing the oversized text; the worst-case body at the cap crosses the channel and the channel stays open.
- [ ] AC6. The box is always bounded and keyboard-scrollable, the size line is always present and correct (one long line, 500 blank lines then text, singular forms), and the whole text is in the DOM.
- [ ] AC7. HTML, markdown, link and image text creates no element and no request; bidi, zero-width and control characters show as codes.
- [ ] AC8. Description absent, empty and the word "none" render as three different structures; an unset Draft or Let maintainers edit says "Not set. GitHub decides."; an empty comment says so; text typed to equal a fixed sentence renders in the box. The account helper shows when `head` contains `:` and not otherwise; the pull-request sentence shows on pull requests only.
- [ ] AC9. A pending `rest` view without `vend.body` draws no Approve on either layout, keeps Deny, and says why; a stored REST row without a body reads `unverifiable` with no Approve; a `git-push` view never carries `vend.body`; a tool-call card renders and approves as before.
- [ ] AC10. A viewer who is neither Owner nor requester receives no content.

### Non-functional

- [ ] AC11. The no-leak test passes with its positive control; sweep and account erasure clear a row that holds a body.
- [ ] AC12. Every existing string is unchanged: `git diff -U0 origin/main...HEAD -- apps/web-platform/lib/approval-copy.ts | grep -E '^-' | grep -vE '^--- (a/|/dev/null)'` prints nothing, and the existing agent-text pins in `vend-agent-text.test.ts` pass unedited. Every new string equals its copy deck row (`copy-deck.test.ts`), and #13618 has a comment that lists them.
- [ ] AC13. Each of the six rule tests went red when its rule was removed; battery rows G1-CV1 to CV23 and G1-VC1 to VC5 are still killed; `verdicts-87db69acd1.ts` has no diff.
- [ ] AC14. Notice `b11-v2`, `B11_NOTICE_VERSION` and the pin test agree; the DPIA memo has its new section and markers; ADR-309, ADR-325 and C4 are amended and the two C4 tests pass; `git diff --name-only origin/main...HEAD -- docs/legal plugins .github apps/web-platform/supabase/migrations` prints nothing.
- [ ] AC15. The PR body records: flag 0 in dev and prd with zero overrides, the inbox figure, the green `egress-chain-measure.yml` run on the reviewed head, the CLO attestation, the reload note for open tabs, the items added to #13946 and #13618, and `Closes #13872`, `Ref #11637`, `Ref #13618`.

## Test Scenarios

- (unit) Given `{"title":"t","head":"f","base":"main","body":"a","\u0062ody":"b"}`, when classified, then `invalid-action` / `body-not-showable` and no dep is called.
- (unit) Given a comment of 65,536 bytes of JSON in one line, when rendered, then one box, one size line, the full text in the DOM.
- (unit) Given a comment with U+202E and `<script>`, when rendered, then `<U+202E>` and the literal tag are visible and no element is created.
- (unit) Given a stored row whose `body` was changed by one character, when read, then `unverifiable` and no Approve.
- (integration) Given a pull request approved by an Owner, when the agent retries the identical bytes, then the approval is consumed once; when one byte of white space differs, then a new request is made.
- (integration) Given a terminal row older than 30 days that holds a body, when the sweep runs, then `canonical_action` is null.
- (integration, on demand) `egress-chain-measure.yml` session rows: a REST write with a valid body through the real chain.
- Property: for every accepted body, decoding and encoding reproduce the hashed bytes, and every member value is a substring of the rendered card after marker substitution.

## Risks

| Risk | Mitigation |
|---|---|
| GitHub acts on something in the body that the card does not show | Closed member set; unknown members refused; if evidence appears, add the raw text (T4 dissent) |
| Legitimate long pull requests are refused | 64 KiB is the order of size of GitHub's own limit, and the agent is told to shorten. Raising the cap needs a larger channel frame, so it goes back to the CTO |
| `gh api -f draft=true` sends the string "true" | Refused with a text that names the expected type |
| PR-3e merges first and touches the same memo or deck | Rules in the coordination paragraph; rebase, then re-run copy and version tests |
| Guard 1 anchors move in `canonical.ts`, or the body rule hides a mutant | Run the named rows locally; the must-refuse tests also assert the endpoint matcher directly |
| The leaf and `canonical.ts` import each other | The leaf has type-only imports; its import list is pinned |

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, holds only a stand-in, or omits the threshold fails `deepen-plan` Phase 4.6.
- `helper.body` must stay in the file unused. A lint or a reviewer may want to delete it; PR-3e retires it.
- `vend-rest-body.ts` is bundled into the hook: no logger, no Supabase client, no run-time import.
- Do not raise `MAX_FRAME_BYTES` to make a test pass.
- A merged notice version is never edited; a second change takes `b11-v3`.

## References

- Rulings: `knowledge-base/project/specs/feat-one-shot-13872-vend-card-write-body/decision-challenges.md`
- Card contract: `knowledge-base/product/design/approvals/credential-vend-copy-deck.md`, `credential-vend-approval.pen`
- ADR-309, ADR-311, ADR-325; DPIA memo sections 2, 6, 7, 12, 15, 16
- PR #13848 (PR-3b1), #13948 (PR-3c); drafts #14745 (PR-3e), #14747 (this)
