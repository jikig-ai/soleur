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
4. **No database migration, no flag change and no production write other than the merge.** No workflow file and nothing under `plugins/` changes, so the merge writes production only through the normal web deploy (`infra-validation.yml` also runs on main; it writes nothing).

## Enhancement Summary

**Deepened on:** 2026-12-26. **Seats:** security, test design, user impact, a verification pass over the plan's claims, one advisor consult. Before them, plan review by simplicity, TypeScript, architecture and sharp-edges seats. Not run: the deepen-plan skill's other agents and per-skill sub-agents, because the host is shared and their areas (Rails, migrations, infrastructure) are not touched.

What changed:

1. Hidden text could still pass the card: 3,741 invisible code points were not marked. Fixed in the shared helper (T25).
2. The natural form of the duplicate-key check takes 5.5 s on a hostile 64 KiB body and would block the dispatcher. The exact safe form is now written down (T30).
3. Several planned tests could not have failed, because another check hid the rule under test. Each now has a fixture and an entry point that isolates it.
4. One failing card would have dropped every later card on reload, live ones included (T28).
5. Branch names and the content type follow the stricter rules the card's promise needs (T26, T27).

Open, recorded on #13946: after a Deny, the same content can be asked again at once with a trivial change (T29, P11: blocks flag-on).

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

#13872, #11637 and #13618 are open. The body is absent from every render path on `origin/main`, so this is a build, not a repair. `collision-precheck.sh 13872` returns only this branch's own draft #14747. PR-3e is draft #14745, with no files pushed (read 2026-12-26). No ADR rejects showing the content; ADR-309's addendum of 2026-11-19 records "`body_sha256` and no body" as the shape at the time. `BoundValue` in the card does not bound a single long line (it scrolls on newline count only), so it cannot be reused as is.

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

All are rows of `knowledge-base/project/specs/archive/20261226-185219-feat-one-shot-13872-vend-card-write-body/decision-challenges.md`. No operator question is open.

- **CLO (L1-L13), 2026-12-26; L1-L9 taken before the design was fixed.** Storing the text in `canonical_action` for kind `rest`, moving it from the hook to the dispatcher, and showing it to an Owner or the verified requester are permitted. Retention: 30 days after the terminal state, cleared at once for the requester's rows on account erasure, backups as today. Conditions: one stored copy (the exact text), at most 128 KiB, a refused body leaves only a closed-set reason, inert text only, notice `b11-v2`, memo addendum, attestation, and the no-leak test. No full DPIA for state B.
- **CTO (T1-T30), 2026-12-26.** Field shape, refusal instead of fallback, 64 KiB, decoded closed member set, bounded box, wire shape, ADR addenda, one PR, no production write. T16-T30 amend earlier rows after plan review and the deepen pass; the later row wins.
- **CPO (P1-P11), 2026-12-26.** Approved with conditions C1-C6; sign-off stands on the finished plan.

## Proposed Solution

### What the Owner sees

| Case | Card |
|---|---|
| Pull request | Title, From branch, Into branch, Draft, Let maintainers edit, Description, each on its own labelled row |
| Comment | Comment |
| Description or comment text | Plain text in a box that is always bounded and scrolls by mouse, touch and keyboard. Directly under the box, always: its number of lines and characters, and that the rest is reached by scrolling. So a cut box never looks complete |
| Bidi, zero-width, control and every other default-ignorable character | Visible `<U+XXXX>` codes (T25 closes a gap of 3,741 code points in the shared helper). Tab, line feed and CRLF act as white space |
| Markdown, HTML, links, images | The literal characters. Nothing is rendered or loaded |
| Description not sent / sent empty / sent as the word "none" | "No description in this request." / "The description is included but empty." / the word in the box, with its size line. The first two are a different element, so typed text cannot imitate them |
| Draft or maintainer setting not sent | "Not set. GitHub decides." |
| `head` is `user:branch` | The full value, plus a line saying the part before the colon is a GitHub account |
| Over 64 KiB, not UTF-8 (binary), not a JSON object, empty body, duplicate, unknown or missing member, wrong type | No card. The write is refused and the agent is told why, and told to tell the user |
| Content missing from the view (older server, fault) | A line saying the content can't be shown here; no Approve; Deny stays (T12). For an Owner, no "If you approve" line and no "One-time" footer. Below the line: the `broker_off` alert, else the approving-unavailable note, else nothing; a stale alert always stays, without its footer (P8) |
| Requester who is not an Owner | The same content, no buttons (unchanged rule) |
| Another member | The redacted card (unchanged) |
| Decided, used or expired | The content, in the open chat and on the Owner's landing page, until the existing 30-day removal. After a reload the chat re-sends only pending and approved cards, so a requester who is not an Owner cannot reopen it (P9) |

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
- **Parser.** `JSON.parse`; a plain object; the number of string tokens followed by a colon equals the number of own keys (finds a duplicate, `\u`-escaped spellings included). The count runs after `JSON.parse` succeeded, with exactly `/"(?:[^"\\]|\\.)*"(\s*:)?/g`, counting group 1 (T30). It consumes whole string tokens from left to right, so a quoted colon inside a value is never counted. The colon group is optional on purpose, and a comment beside it says why: with a required colon the scan is quadratic (measured at 64 KiB: 5.5 s against 0.8 ms), and the dispatcher runs it for every user. The parser discards the caught `JSON.parse` error, whose text can quote the source; every member known, required ones present, types exact; every decoded string storable (no U+0000, well formed, so no two values can look alike as a replacement glyph); `title` 1-256 code points, no `\p{Cc}`; `head` and `base` match `/^[\x21-\x7e]{1,255}$/`, the rule pushes already have (T26). The parser has no cap of its own; every entry checks the cap first.
- **`classify.ts` (`rest-write`):** content type (T27), cap, decode, parse, then `body: text` beside `body_sha256`. The content type must be one header by folded name whose raw lowercased name is exactly `content-type`, with the value `application/json`, optionally `; charset=utf-8` or `"utf-8"` with spaces and tabs only; anything else is the existing `content-type` refusal. `headerValues` does not change.
- **`canonical.ts`, `rest` arm:** `body: z.string()` required, and one refinement that stops at the first failure: endpoint, byte length at most the cap, `sha256(utf8(body)) === body_sha256`, parse not null. The builder, `isHashableAction` and `readStoredApproval` all pass through it. `CANONICAL_VERSION` stays 1.
- **`render.ts`:** `renderVendView` builds `vend.body` from the parser and throws a static message, with no `cause`, if it returns null; the emitter reports that, and a stored row reads `unverifiable`.
- **`reattach.ts` (T28):** the view is built in its own small `try` just before the send; a throw reports `reattachFailed` and the loop continues, so one bad row cannot drop the live tool-call cards after it. The loop body is not re-indented, because battery rows anchor in this file. Nothing is stored in decoded form.

What the card leaves out is JSON white space, escape spelling and member order. They change the fingerprint, not what GitHub receives as values. Because of that, an agent can send the same content again after a Deny with one more space and get a new card, although the denied text promises an hour. True today; recorded, pinned by a test, and a flag-on blocker on #13946 (T29, P11).

### Refusals

| Condition | Reason / subreason | Where |
|---|---|---|
| REST body over 64 KiB | `body-too-large` / `body-over-card-cap` | `classify.ts`; for bodies cut at the 3 MiB transport cap, `intercept.ts` step 3, route `rest-write`, only when the bytes received exceed 64 KiB (L10) |
| Not UTF-8, BOM, not JSON, empty, not an object, duplicate, unknown or missing member, wrong type, control character in `title`, non-ASCII or space in `head` or `base`, or an empty one | `invalid-action` / `body-not-showable` | `classify.ts` |
| Content type not exactly JSON, or an underscore spelling of the header | `invalid-action` / `content-type`, as today | `classify.ts` |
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
| agent, `body-too-large` / `body-over-card-cap` | This request's JSON body is larger than 64 KiB, the most the Owner's approval card can show in full, so no new approval card was shown. The size includes JSON escaping: some tools write each `<`, `>` and `&` as a six-character code, which makes the body larger. The Owner's GitHub access was not used for this request. Tell the user. Shorten the text and retry once; if it is refused again, stop. Do not split it into several requests unless the user asks. |
| agent, `invalid-action` / `body-not-showable` | The Owner's approval card can show only a plain UTF-8 JSON object for this request, so no new approval card was shown. A pull request takes `title`, `head`, `base` and optionally `body`, `draft` and `maintainer_can_modify`; a comment takes `body` only. Each member may appear once, as text (true or false for `draft` and `maintainer_can_modify`). `title` must be one line of 1 to 256 characters, not only spaces, with no tab, line break or other control character; a title read from a file often ends with a line break, so remove it. `head` and `base` must be printable ASCII without spaces; if the branch's real name is not, do not retry. The Owner's GitHub access was not used for this request. Tell the user. If the request needs any other member, do not drop it and do not retry. Otherwise correct the request and retry once; if it is refused again, stop. |

The CPO agreed every string above (P1, P4, P7, P10). The intro's audience sentence must never become "only people who can open this repository" (L13).

**Coordination with PR-3e.** It may edit `lib/approval-copy.ts`, the copy deck, the DPIA memo and possibly the notice. This PR only adds keys and deck rows. For the memo, L7 applies: the first PR to merge takes section 17, frontmatter keys carry the issue number, and this PR owns every sentence about the REST body. Whoever merges second rebases. At the start of work, post one comment on #13618 that lists the new keys, the now-unused `helper.body`, that #13872 blocks flag-on until this merges, and that the existing text for an unreadable body names a wrong size and does not tell the user (C4, C6, L10).

## Files to Edit

Code, under `apps/web-platform/`:

- `server/approval/canonical.ts`: `body` field, one refinement, endpoint key from the matcher, `isStorable` import, header comment
- `server/approval/render.ts`: `VendView.body`, fingerprint helper key
- `server/approval/reattach.ts`: a per-row catch around the view (T28)
- `lib/approval-card-state.ts`: `INVISIBLE_RE` gains `\p{Default_Ignorable_Code_Point}` (T25)
- `server/credential-broker/classify.ts`: content type, cap, decode, parse, field, `Classification` subreasons
- `server/credential-broker/intercept.ts`: step 3 subreason for a REST write
- `server/credential-broker/vend-agent-text.ts`: two texts
- `server/credential-broker/vend-audit-keys.ts`: two subreasons
- `server/credential-broker/b1-notice-version.ts`: `b11-v2`
- `server/egress-chain/protocol.ts`: `CHANNEL_SUBREASONS`
- `lib/approval-copy.ts`: new keys only
- `lib/types.ts`, `lib/ws-zod-schemas.ts`: `vend.body`
- `components/chat/approval-request-card.tsx`: `VendBody`, the T12 guard

Tests, under `apps/web-platform/test/`:

- `approval/`: `canonical-vend.test.ts`, `vend-view-completeness.test.tsx`, `wire-parity.test.ts`, `vend-card-emit.test.ts`, `copy-deck.test.ts`, `render-sink-scan.test.ts`, `hash-key.test.ts`, `landing-page.test.tsx`, `approval-card-state.test.ts` (every default-ignorable code point is marked), `reattach-vend-row.test.ts`, `reattach-redaction.test.ts`, `inbox-surfaces.test.tsx` (cost)
- `ws-boundary.test.tsx` (a malformed frame with the marker)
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
- `apps/web-platform/test/helpers/vend-rest-fixture.ts`: `restVend({ endpoint, bodyText })` returns `{ bytes, fields, bodyBytes }`; hashes the literal bytes with `node:crypto`, never serializes an object, never imports the leaf. Thirteen test files build REST fields by hand today, most with invented hashes, and all of those break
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

- `vend-rest-body.test.ts` with literal byte fixtures: every row of the "What the Owner sees" and "Refusals" tables, the cap and cap plus one, multi-byte text at the cap, a description that itself quotes JSON (`\"title\": \"x\"`) and must be accepted, a template without a member table (null, no throw), and worst-case timing rows (64 KiB of `\"` and of `\":`; the minimum of 3 runs under 2,000 ms, which the quadratic form still fails).
- Named rule tests (T16), each fixture breaking exactly one rule at the entry point that isolates it, because the sha256 equality and the classifier hide the others:
  - through `canonicalizeVendAction` with a matching hash: sha256 equality (a valid body with another body's hash), closed member set, duplicate count, storable string (`\u0000` and `\ud800` escapes in a comment `body`), schema cap (multi-byte text whose `.length` is under the cap and whose bytes are over it), required `body` (absent, with a valid hash);
  - through `decodeVendRestBody` and `classifyRequest`, never the builder: fatal decoding (a bad byte inside a string) and the kept BOM.
  The storable-string test goes through `canonicalizeVendAction`, which has no storability check of its own. Each is driven red once by removing its rule; the result goes to `session-state.md`.
- `canonical-vend.test.ts`: "a body field throws in both kinds" becomes: required on `rest`, still refused on `git-push`; a one-character change with the old sha256 throws; an unparsable body with a correct sha256 throws; tool-call hash vectors unchanged. The must-refuse path, method, host and query tests keep their names, take a valid body for their endpoint, so the body rule cannot hide a battery mutant. Path and method rows also assert `isVendRestEndpoint(...) === false`; host, query and repository rows, for which it is true, are paired with a passing control. A tampered stored row is re-signed with `hmacActionTextWithKey`, so the schema and not the outer hash refuses it (cause `shape`).
- `vend-view-completeness.test.tsx`: for each member, its label and new value appear in the `VendBody` region, and that region's text differs from the base. The fingerprint row is outside the region, because it changes with any member and would hide a lost one. Members come from the parsed maximal body; their count is pinned. `body` joins the field-list pin.

### Phase 2: Binding (parser, schema, classifier)

- `vend-rest-body.ts`, `canonical.ts`, `classify.ts`, `intercept.ts` step 3, the two subreasons on both sides, the two agent texts.
- Update every REST fixture to a valid body. In `conformance/cases.ts` (L10): row 19 keeps its ID and `pending` verdict with a valid 64 KiB body and says which cap; new refused rows for the old 3 MiB body, 64 KiB + 1 and a not-showable body; row 7a gains the subreason through `SUBREASON_SPLITS` (type widened to `readonly [string | null, string]`); rows 7b, 19b and 20 keep null; row 46 gets a complete pull request body; rows 39a-39e keep `placeholder-position`, because step 3 runs first.
- Run `bash apps/web-platform/test/approval-guard1-mutation.test.sh --only '^G1-(CV|VC)[0-9]+-'` locally, and the rows anchored in `reattach.ts` (G1-F6, D4, KU2, WR20); every live row must still be killed.

### Phase 3: The card

- `render.ts`, `lib/types.ts`, `lib/ws-zod-schemas.ts`, `lib/approval-copy.ts`, `VendBody`, the T12 guard (only for `vend.kind === "rest"`; a tool-call card keeps its render and its Approve).
- Box: height at most `min(18rem, 50dvh)`, `overflow-y: auto`, no `overscroll-behavior: contain`, `tabIndex=0`, `role="region"`, an accessible label with the field name; the size line outside it; the block last in the bound area, outside any `aria-live` area. Tab order: box, Deny, Approve. The existing `broker_off` focus move stays.
- Every value uses `whitespace-pre-wrap [overflow-wrap:anywhere]`; `line` values also use `overflow-hidden` and `dir="auto"` in their own block, so stacked marks or right-to-left text cannot paint over another row.
- The missing-content state feeds the existing `approveHidden`, with the lines and order of P8.
- Browser check, because the component test DOM does no layout: at 390 px and at desktop width, chat and landing, with a long body, one unbroken token and a title of stacked marks, record `clientHeight`, `scrollHeight > clientHeight`, `scrollTop` moving on End, no sideways page overflow, and the size line and buttons in view. Compare the screenshots with the committed wireframe frames.

### Phase 4: No leak, retention, cost

- `vend-body-no-leak.test.ts`: a marker in every member at once, driven through one create, one RPC error whose message and details contain it, one render or send failure, a table of refusals (one malformed body that holds the marker, since V8 parse errors can quote it), one `listLive` over a row that holds it, and `reemitLiveApprovals` for another member. Absent from every pino line at every level, Sentry event, audit line, push, email, stored and enriched inbox title, `inbox_list` result, agent text and dispatcher-to-hook frame. In the browser: a malformed card frame that holds the marker is dropped, and the Sentry payload does not contain it. Positive control: the marker is in the card frame. Push, email, stored title and `inbox_list` never receive the action, so there the fake service client returns the marker row and the test asserts it is not read. Extends the harness of `channel-deps.test.ts` ("must-not-cross-wire") and the real logger and Sentry client of `vend-breadcrumb.test.ts`; the browser half lives in `ws-boundary.test.tsx`.
- Sweep and erasure on a row that holds a body.
- `reattach-vend-row.test.ts`: a vend row whose render throws, followed by an `email_send` row that is still sent; the report holds no marker.
- The same members with different white space give a different hash (pins T29).
- `enrichApprovalInboxRows` timed with 100 rows of 64 KiB, built before the clock starts, 30 s test timeout: record the figure, assert all 100 titles were enriched and only then 10 s. Over 250 ms adds an item to #13946 (T22).

### Phase 5: Records

- DPIA memo, notice v2 with the version constant, LIA note, register token, posture rows, ADR-309 and ADR-325 addenda, C4, copy deck, wireframe move. Every legal text is conditioned: "takes effect on the merge of PR #14747; describes production only from the first flag-on".
- The notice's old version is quoted in more places than change: run `git grep -n 'b11-v1' -- knowledge-base/legal docs/legal` and match each hit to L11 (changes, or stays as a historical or example mention).

### Phase 6: Gates

- Pre-ready checks, the ratchet lane and any workflow-consumer suites it selects. CI's required checks on the pushed head are the gate for the full battery.
- `egress-chain-measure.yml` green on the reviewed head.
- CLO attestation on the reviewed head.
- Flag check: `FLAG_CREDENTIAL_BROKER=0` in dev and prd, zero Flagsmith overrides (read-only).
- Write the red-drive results, the inbox figure, the flag check, the run URL and the attestation path to `session-state.md`, from which `ship` fills the PR body.
- Add the pre-flag-on items to #13946: battery rows for the body rules (T16), the version and rollback rule (T20), the notice count with v2 for anyone holding v1 (L12), the two published `b11-v1` pointers (L11), the agent prompt gap (T15), the promise after a Deny (T29, P11: a blocker), the unreadable-body text (L10), and the inbox cost if it applies.

## Production effects

- **Writes on or after merge: none other than the merge and its normal web deploy.** Two workflows match a planned file: `web-platform-release.yml` (the normal deploy; its migrate step has nothing new) and `infra-validation.yml` (tests only). No migration, flag, Doppler or Terraform change. `canonical_action` is checked only as a jsonb object (migration 198), and `b11-v2` satisfies the existing CHECK of migration 202. No planned file matches the path filters of the Sentry or infrastructure apply workflows, and none is under `plugins/soleur/`, so no plugin release starts (T16).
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

- **ADR-309, addendum (Ref #13872):** the vend's REST action carries the exact body text beside its sha256, equality is part of the schema, and a body the card cannot show whole is refused. Supersedes "`body_sha256` and no body" (2026-11-19 addendum). Records the version and rollback rule (T20) and the accepted residuals: T6, P6, P9, T29, the pre-deploy tab, and that the card omits JSON white space, escape spelling and member order.
- **ADR-325, amendment:** the `createVend` frame now carries REST body text from the hook to the dispatcher; nothing carries it back. The 2026-12-15 item that names the notice version gets a marker.

### C4 views

All three model files were read for the approval path. The Owner (`founder`), GitHub, the `approvalStore`, `egressHook` and `egressInjector` elements and their edges are modelled, and no actor, system, store or edge is added. Edits: the `egressHook` description (what `createVend` carries), the `approvalStore` description (it still says eight gated tools only; add that a vend REST row holds the write's text), and the `b11-v1` token in the `views.c4` dynamic step. Regenerate `model.likec4.json` and run `c4-code-syntax.test.ts` and `c4-render.test.ts`.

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
- refusal the Owner never hears about: the two new agent texts tell the user on the first refusal. The existing text for an unreadable small body does not, and names the wrong size; it is recorded, not changed here (L10, AC12)
- text in telemetry: `vend-body-no-leak.test.ts`, and `egress-chain.test.ts` for the dispatcher hop
- the text read from another workspace: Owner-only SELECT under RLS and `canSeeAction`; a second Owner of the same workspace may read it, as the legal record says
- what the posted text sets off on GitHub (`@mentions`, `Closes #N`, slash commands): out of scope here. The Owner sees that text whole before approving
- text in the inbox row or a notification: `vend-body-no-leak.test.ts`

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
    detection: "the approval-card-content-missing Sentry event from the browser (corrected in review, T32); the card itself draws no Approve and says so"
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

**Assembly.** The chokepoint is the `rest` arm of `VEND_SCHEMA`, reached by `canonicalizeVendAction` (hook and dispatcher) and by `isHashableAction` (every `computeActionHash` and `readStoredApproval` call). The second chokepoint is `renderVendView`, the only builder of `vend.body`, reading the same parser. Any third reader of `fields.body` is a defect; no source scan is built for it (cut in review, T35): a name scan misses destructuring, and the sinks are tested instead (`vend-body-no-leak.test.ts`, and `egress-chain.test.ts` for the dispatcher hop).

**Threat model.** Accidental drift by a later edit. Someone who edits the guard and its test together is out of scope.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | drop the sha256 equality refinement | RED |
| 2 | accept an unknown member (open the closed set) | RED |
| 3 | drop the duplicate-key count | RED |
| 4 | drop the storable check on decoded strings (comment body) | RED |
| 5 | drop the byte cap in the schema | RED |
| 6 | `fatal: true` or `ignoreBOM: true` becomes `false` in the decoder | RED |
| 7 | `renderVendView` skips the last entry after a compliant first (second member lost) | RED |
| 8 | the completeness test's member list is emptied (own dispatch: it must report a count of zero as a failure) | RED |
| 9 | make `body` optional in the schema and skip the refinement when it is absent | RED |
| 10 | drop `\p{Default_Ignorable_Code_Point}` from `INVISIBLE_RE` | RED |
| 11 | accept a `Content_Type` header for a REST write | RED |

All eleven are driven once by hand at work time and recorded in `session-state.md`. Rows 1-6 and 9 each have a named unit test at the entry point given in Phase 1 (T16); battery rows for them are a pre-flag-on item on #13946.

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
**Assessment:** see Rulings (T1-T30).

### Product/UX Gate

**Tier:** blocking
**Decision:** reviewed
**Agents invoked:** soleur:product:spec-flow-analyzer, soleur:product:cpo, soleur:product:design:ux-design-lead
**Skipped specialists:** soleur:marketing:copywriter (CPO ruling P5: #13618 owns the sign-off and blocks flag-on)
**Pencil available:** yes

#### Findings

- CPO: approved with conditions C1-C6; sign-off confirmed on the finished plan (P7).
- Spec-flow: 13 gaps. Closed here: content missing from the view (T12), control characters and length in titles (T15), the heading on settled cards, the over-3-MiB text (T14), copy details. Accepted: identical inbox rows (P6), the pre-deploy tab (ADR-309 (f)), another-person requester's card staying old after an HTTP decision (ADR-309 2026-12-24 (c), older than this change), the agent prompt (T15, recorded on #13946).
- Wireframes: seven frames in `knowledge-base/product/design/approvals/vend-card-write-body.pen` (A pull request in chat, B long comment on the landing page, C hidden characters, D absent, empty and "none" descriptions, E 390 px, F requester, G content missing). Ready for async review; the PNG exports beside it are untracked by `.gitignore` and are moved with the `.pen` in Phase 5. **Location:** the planning session could write only under `plans/` and `specs/`, so the new `.pen` is committed in the spec folder and not yet under `knowledge-base/product/design/`, where `deepen-plan` Phase 4.9 looks. That gate's path match is met only by the existing card file this design extends, `knowledge-base/product/design/approvals/credential-vend-approval.pen`; the move in Phase 5 closes the gap.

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
| Rule tests and the Guard 1 re-run | ask 5 | asked |
| `INVISIBLE_RE` fix, content-type tightening (T25, T27) | asks 3, 5 | asked |
| Per-row catch in `reattach.ts` (T28) | — | inferred — justification: this change adds a throw to a loop that also serves live tool-call cards |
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

- [x] AC1. A pull request card and a comment card show every member of the request body by name, on the chat card (`approval-vend-card.test.tsx`) and on the landing page (`approval-landing.test.tsx`).
- [x] AC2. `fields.body` is required on `rest`, refused on `git-push`, and refused unless its sha256 equals `body_sha256`; a stored row with a changed body reads `unverifiable`, also when its outer hash is recomputed (`canonical-vend.test.ts`, `reattach-vend-row.test.ts`).
- [x] AC3. Changing any one member of the body changes the rendered card inside the `VendBody` region (`vend-view-completeness.test.tsx`, with a pinned member count).
- [x] AC4. Every row of the Refusals table refuses with its reason and subreason, with zero approval reads, RPCs, rows and cards (`classify`, `intercept` and `channel-deps` tests).
- [x] AC5. The cap holds at 65,536 bytes and refuses 65,537 in the classifier and in the schema, without parsing the oversized text (a spy on `JSON.parse`); the worst-case body at the cap crosses the channel and the channel stays open.
- [x] AC6. Component test: the size line is always present, outside the box and correct (one long line, 500 blank lines then text, singular forms), the whole text is in the DOM, and the box has its role, label, tab stop and height classes. Browser check of Phase 3: the box is bounded, scrolls to its last line by keyboard at 390 px and desktop, and nothing overflows sideways.
- [x] AC7. HTML, markdown, link and image text creates no element and no request; bidi, zero-width, control and every other default-ignorable character shows as a code (all code points walked in `approval-card-state.test.ts`).
- [x] AC8. Description absent, empty and the word "none" render as three different structures; an unset Draft or Let maintainers edit says "Not set. GitHub decides."; an empty comment says so; text typed to equal a fixed sentence renders in the box. The account helper shows when `head` contains `:` and not otherwise; the pull-request sentence shows on pull requests only.
- [x] AC9. A pending `rest` view without `vend.body` draws no Approve on either layout, keeps Deny, and says why; a stored REST row without a body reads `unverifiable` with no Approve; a `git-push` view never carries `vend.body`; a tool-call card renders and approves as before; the missing-content card follows P8 in each combination with `broker_off`, approving unavailable and stale.
- [x] AC10. A viewer who is neither Owner nor requester receives no content (`reattach-redaction.test.ts`); one failing row does not stop the cards after it (`reattach-vend-row.test.ts`).

### Non-functional

- [ ] AC11. The no-leak test passes with its positive control; sweep and account erasure clear a row that holds a body. *(CI half: the run on the merged head is recorded in the PR body, because a push to tick this box would cancel it.)*
- [x] AC12. Every existing string is unchanged: `git diff -U0 origin/main...HEAD -- apps/web-platform/lib/approval-copy.ts | grep -E '^-' | grep -vE '^--- (a/|/dev/null)'` prints nothing, and the existing agent-text pins in `vend-agent-text.test.ts` pass unedited. Every new string equals its copy deck row (`copy-deck.test.ts`), and #13618 has a comment that lists them.
- [x] AC13. Each of the eleven Guard 1 and five Guard 2 mutations went red; every live battery row G1-CV, G1-VC and those anchored in `reattach.ts` is still killed; `verdicts-87db69acd1.ts` has no diff.
- [x] AC14. Notice `b11-v2`, `B11_NOTICE_VERSION` and the pin test agree; the DPIA memo has its new section and markers; ADR-309, ADR-325 and C4 are amended and `c4-code-syntax.test.ts` and `c4-render.test.ts` pass; `git diff --name-only origin/main...HEAD -- docs/legal plugins .github apps/web-platform/supabase/migrations` prints nothing.
- [ ] AC15. The PR body records: flag 0 in dev and prd with zero overrides, the inbox figure, the green `egress-chain-measure.yml` run on the reviewed head, the CLO attestation, the reload note for open tabs, that live tool-call cards now mark 3,741 more invisible characters, the items added to #13946 and #13618, and `Closes #13872`, `Ref #11637`, `Ref #13618`. *(CI half: the run on the merged head is recorded in the PR body, because a push to tick this box would cancel it.)*

## Test Scenarios

- (unit) Given `{"title":"t","head":"f","base":"main","body":"a","\u0062ody":"b"}`, when classified, then `invalid-action` / `body-not-showable` and no approval dep (list, consume, create) is called.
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
| A pull request from a branch with a non-ASCII name is refused | Accepted (T26): pushes already refuse such a ref; the agent is told not to retry |
| Marking more invisible characters touches live cards | It can only reveal more; none of the code points is ordinary text; existing "left untouched" tests stay green (T25) |
| Homoglyphs, wide spaces and right-to-left prose in a title or text | Accepted residuals, like T6 |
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

- Rulings: `knowledge-base/project/specs/archive/20261226-185219-feat-one-shot-13872-vend-card-write-body/decision-challenges.md`
- Card contract: `knowledge-base/product/design/approvals/credential-vend-copy-deck.md`, `credential-vend-approval.pen`
- ADR-309, ADR-311, ADR-325; DPIA memo sections 2, 6, 7, 12, 15, 16
- PR #13848 (PR-3b1), #13948 (PR-3c); drafts #14745 (PR-3e), #14747 (this)
