# Implementation brief: workspace storage notice card (B-3, #13891)

Source design: `knowledge-base/product/design/chat/git-data-unavailable-notice.pen` (committed in `9120ae245a`), with
the screenshots `knowledge-base/product/design/chat/screenshots/git-data-unavailable-notice-{1..5}-*.png`.

Inputs that rank above the frames, highest first:

1. `knowledge-base/project/specs/archive/20261213-154454-feat-one-shot-keyward-b3-git-data-unavailable-13891/decision-challenges.md`: V7, V8,
   CPO C9 and X1-X3 status.
2. `knowledge-base/project/specs/archive/20261213-154454-feat-one-shot-keyward-b3-git-data-unavailable-13891/approved-copy.md`. The copy is
   verbatim, and the `store_unavailable` row is cut.
3. `knowledge-base/project/plans/archive/20261213-154454-2026-12-11-feat-git-data-unavailable-state-and-tester-template-plan.md`: § Proposed
   Solution step 5 and § Domain Review.

Precedence: the wireframe wins on visual structure, the spec wins on copy, and a ruling wins over any frame.

How the design was read: the `.pen` was parsed as JSON, read-only. It was not opened through the Pencil adapter, so
there was no risk of an open-time wipe (#3274). No design file was changed.

---

## 1. Page structure

The `.pen` has five top-level frames. Each one is a mock of the chat message column with an annotation header.

| # | Frame name (`.pen`) | Node id | Status |
|---|---|---|---|
| 1 | `1 - Desktop - stale_workspace at session start` | `RXXoE` | **Stands.** The annotation text is partly superseded (see § 4). |
| 2 | `2 - Desktop - backup_failed mid-stream` | `I84ay` | **Stands.** |
| 3 | `3 - Desktop - store_unavailable resumed conversation` | `eGEFJ` | **Superseded.** The variant is cut (V8). Only the placement idea survives. |
| 4 | `4 - Desktop - coexistence with workspace restored` | `BIDRE` | **Superseded.** The strip wording changes (CPO C9 / V7). |
| 5 | `5 - Mobile 375 - stale_workspace` | `AwGyI` | **Stands.** |

Implementation surface:

- The card renders inside the message list `div` (`min-w-0 space-y-4 ${widthWrapper}`) in
  `apps/web-platform/components/chat/chat-surface.tsx`. It sits as a sibling of the per-message
  `<div key={msg.id} className="min-w-0">` wrappers.
- The reconnect strip change is in the State-4 `connection-resumed` block of the same file.
- The card is **not** a `ChatMessage` variant. V7 rules one card slot per `conversationId`: a new frame replaces the
  slot and `null` removes it. It is not appended to `messages` and not stored in history.

---

## 2. The card component (shared by every frame)

The `.pen` node is named `storage-notice <variant> (role=status)`. It holds two text children, `notice-title` and
`notice-body`.

| `.pen` property | Value | Tailwind / token in code | Source of the class |
|---|---|---|---|
| width | `fill_container` (full message column) | block element inside the `min-w-0` wrapper, no fixed width | same as `context_reset` |
| layout / gap | vertical, gap 4 | `flex flex-col gap-1` (or `space-y-1`) | new, smallest step |
| padding | `[12,16]` | `px-4 py-3` | `context_reset` / `workflow_ended` card |
| cornerRadius | 12 | `rounded-xl` | `context_reset` card |
| stroke | `$border-default` `#2A2A2A` | `border border-soleur-border-default` | `context_reset` card |
| fill | `$surface-1-40` `#14141466` (surface-1 at 40%) | `bg-soleur-bg-surface-1/40` | `context_reset` card |
| title text | Inter 14 / weight 500 / `$text-primary` `#FFFFFF` / lh 1.5 | `<p className="text-sm font-medium text-soleur-text-primary">` | `context_reset` text colour, plus `font-medium` |
| body text | Inter 14 / 400 / `$text-secondary` `#848484` / lh 1.5 | `<p className="text-sm text-soleur-text-secondary">` | the `--soleur-text-secondary` token in `app/globals.css` |
| icon | none | none | ruling |
| controls | none | none | ruling |

Container markup. The class string is exactly the `context_reset` card's, with `flex flex-col gap-1` added:

```tsx
<div
  role="status"
  aria-live="polite"
  data-message-type="workspace_storage_notice"
  className="flex flex-col gap-1 rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1/40 px-4 py-3"
>
  <p className="text-sm font-medium text-soleur-text-primary">{WORKSPACE_STORAGE_NOTICE_COPY[variant].title}</p>
  <p className="text-sm text-soleur-text-secondary">{WORKSPACE_STORAGE_NOTICE_COPY[variant].body}</p>
</div>
```

Token notes:

- Use only the `soleur-*` semantic tokens. They flip for the light theme in `app/globals.css` (`--soleur-text-secondary`
  is `#848484` dark and `#5c5043` light). Do not write the hex values from the `.pen` into the code.
- Do not add a `leading-*` override. The `.pen` line height of 1.5 is close to the `text-sm` default, and the
  `context_reset` card uses no override either.
- Wrapping: no `truncate`, no `whitespace-nowrap`, no `line-clamp`. The default `overflow-wrap` is enough for this copy.
  Add `break-words` only if the 375px test shows overflow.
- Banned for this card: the `yellow-*`, `amber-*`, `red-*` and `emerald-*` families, any `role="alert"`, any `<h*>`
  element, and any `<button>` or `Button`.

### Copy (verbatim, ASCII apostrophes; from `approved-copy.md`)

The `stale_workspace` body was replaced on 2026-12-31 (#15006, CPO ruling): the card now also shows when an unsaved
change in the copy is in the way, and only the user can decide about that.

`components/chat/chat-copy.ts`:

```ts
export const WORKSPACE_STORAGE_NOTICE_COPY: Record<
  WorkspaceStorageNoticeVariant, // "stale_workspace" | "backup_failed"
  { title: string; body: string }
> = {
  stale_workspace: {
    title: "Latest version not loaded",
    body: "We couldn't load the latest saved version of this project, so recent changes may be missing here. Before redoing them, ask in this chat if an unsaved change here is in the way. If not, wait for us; we won't overwrite newer saved work. We've been alerted.",
  },
  backup_failed: {
    title: "Not backed up yet",
    body: "Recent changes in this project aren't backed up on our side yet. You can keep working. We've been alerted.",
  },
};
```

The `.pen` text nodes match these strings byte for byte for both surviving variants. There is no copy drift between
the wireframe and the spec.

---

## 3. Per frame

### Frame 1: `stale_workspace` at session start (desktop, 800 wide; message column padding 20, gap 16)

- **Order in the list:** the user bubble ("Let's pick up the pricing page copy from yesterday."), then the
  **card**, then the CPO reply bubble.
- **Card:** title `Latest version not loaded`, body is the `stale_workspace` string. It is full width of the column,
  and the leader bubbles are 480 wide by contrast.
- **Emphasis:** none. The card is quieter than the leader bubbles: a 40% surface, and grey body text.
- **Behaviour shown:** it arrives after `session_started`, before the reply begins.

### Frame 2: `backup_failed` arriving while a reply streams (desktop)

- **Order:** the user bubble ("Tighten the hero headline and update the CTA labels."), then the **card**, then the
  streaming CPO bubble.
- The streaming bubble keeps its existing in-flight treatment. In the `.pen` that is an amber-600 stroke, a "Working"
  pill and a "Still working..." dots row. Those are the existing `MessageBubble` states, so do not restyle them.
- **Binding behaviour:** the card landing mid-stream changes nothing about the reply. It does not dispatch
  `clear_streams`, does not change `streamState`, does not move focus, and leaves the working indicator visible.
- **Placement:** the card sits **above** the in-flight reply, not below it.

### Frame 3: `store_unavailable` in a resumed conversation (SUPERSEDED)

- The variant, its title ("Backups unavailable") and its body are **cut** (V8). Do not implement them, and do not add
  them to the copy `Record` or the `variant` union.
- The placement idea survives and applies to `stale_workspace` and `backup_failed`: after a history reload, the card
  sits after the last history message and before new activity. It is not stored in history, so a reload with no
  marker shows no card.

### Frame 4: coexistence with the reconnect strip (SUPERSEDED in part)

- **Left column (shipped behaviour, unchanged):** the emerald strip reads
  `— Continuing from <date> · workspace restored —` when no `stale_workspace` card shows.
- **Right column (superseded):** the `.pen` shows "workspace restored" above the `Latest version not loaded` card.
  CPO C9 / V7 forbid that pairing. See § 4 for the ruled replacement.
- The card's own styling in this frame matches § 2. The card sits at the top of the message list, below the strip,
  which is pinned above the scroll region.

### Frame 5: mobile 375, `stale_workspace` (longest copy)

- **Layout:** a 375 frame with message padding 16, so the card is 343 wide and its text box is about 311 wide. The
  avatar is 28 and the gap is 10 here, but those are existing bubble responsive styles; do not change them in this
  PR.
- **Card:** the same tokens as desktop, with no mobile-specific classes. The body wraps to about 5-6 lines, with no
  truncation and no "read more".
- **Binding behaviour:** no horizontal overflow at 375px. The RTL test asserts this.

---

## 4. Conflicts with spec / superseded frames

| # | Wireframe says | Ruling | Resolution for the implementer |
|---|---|---|---|
| C1 | Frame 3: a `store_unavailable` variant titled "Backups unavailable". | **V8**: the process record and the `store_unavailable` variant are cut. `approved-copy.md` row cut (X1-X3 status). | Exactly two variants: `"stale_workspace" \| "backup_failed"`, plus `null` on the wire. `WORKSPACE_STORAGE_NOTICE_COPY` has two keys. Ignore the third row and the third column of `approved-copy.md` (lines 24, 41-44 and the rules table). |
| C2 | Frame 4 right: the strip reads "Continuing from 12/11/26, 9:14 AM · workspace restored" above the `stale_workspace` card. | **CPO C9 / V7** (supersedes X3): while `stale_workspace` shows, the reconnect strip says only "Continuing…". | In the State-4 `connection-resumed` block, when the current conversation's slot is `stale_workspace`, render the text `Continuing…` only. Drop the timestamp, "workspace restored" and the dash decoration, so the test can match the whole text content. The strip styling is unchanged (emerald, transient, 4s auto-dismiss). When the slot is `backup_failed` or empty, keep today's wording. One test pins this. |
| C3 | Frame 1 annotation: "Sent once when the session's workspace is ready". | **V7**: a state snapshot is re-sent on **every** `session_started` / `session_resumed` (reattach), `null` included. At session end the server sends `backup_failed` on failure and `null` when a marker clears. | The client treats each frame as the current state. A repeated identical frame is a no-op (idempotent), a different variant replaces the slot, and `null` removes the card. |
| C4 | Frame 1 annotation: "Only the strongest variant shows: stale_workspace > backup_failed > store_unavailable". | **V7/V8**: the server sends the strongest marker, `stale_workspace` over `backup_failed`. | The client renders exactly what the frame says, in one slot. It never holds two cards, and it does not re-rank variants on the client. |
| C5 | Frame 3 annotation: "one per socket session, conversation and variant" (a server dedupe key). | **V7**: no `spellId` and no server dedupe map. The reducer is keyed by `conversationId` only. | No dedupe state on the server or the client beyond the single slot per `conversationId`. |
| C6 | (Implicit in frames 1-5) The card is a message-list item. | **V7**: one slot per conversation, replaced and not appended. A frame whose `conversationId` differs from `realConversationIdRef.current` is dropped in the `ws-client.ts` arm. | Keep the slot outside `messages`, in its own reducer field or `ChatAction`. Do not add a `ChatMessage` variant, do not persist it, and do not put it in `BUFFERED_FRAME_TYPE_MAP` or the `stream_event` fall-through. |
| C7 | Frame 4 strip text uses ASCII `--`. | Shipped code uses `—` (U+2014) and `…` (U+2026). | The code wins. This only matters for the unchanged non-stale wording. The card copy itself is ASCII-only (the copy test). |
| C8 | Frames 1, 2 and 3 place the card at its arrival point in the timeline. | Not ruled. Precedence: the wireframe wins on structure. | See § 5 placement rule. |

There is no conflict on copy: the `.pen` text equals `approved-copy.md` for both surviving variants. X2 is closed with
no "Platform notice:" prefix, and the `.pen` has none.

---

## 5. Placement rule (derived from frames 1-3; not separately ruled)

The slot is not a list item, so the card needs an anchor. Recommended, as the smallest thing that satisfies all three
frames:

- When a non-null variant first fills an empty slot, or replaces a different variant, record the anchor. The anchor is
  the id of the last message that is **not** a trailing leader `text` message still in flight (`state` of `thinking`,
  `tool_use` or `streaming`). Render the card immediately after that message's wrapper.
  - If no such message exists, render the card first in the list.
- A re-sent identical variant keeps its anchor, so the card does not jump on reattach.
- `null` clears both the slot and the anchor.
- If the anchor message is gone (history reload replaced `messages`), re-anchor using the same rule at that moment.
  This gives the frame 3 behaviour: after the last history message, before new activity.

Results: frame 1 (after the user turn, before the reply), frame 2 (above the in-flight reply) and the resumed case all
hold.

If the implementer finds a simpler rule that keeps those three outcomes, it is acceptable. Rendering the card as the
last list item is **not** acceptable: it would sit below a streaming reply, which contradicts frame 2.

---

## 6. Binding implementation checklist

- [ ] Exactly two variants, `stale_workspace | backup_failed`. The wire allows `null`. There is no `store_unavailable`
      anywhere (type, zod, copy, directive, tests).
- [ ] `WORKSPACE_STORAGE_NOTICE_COPY` in `components/chat/chat-copy.ts` holds the strings byte for byte (§ 2), ASCII
      only, with no prefix.
- [ ] The container is a `div` with `role="status"`, `aria-live="polite"` and
      `data-message-type="workspace_storage_notice"`. Never `role="alert"`.
- [ ] The classes are the `context_reset` card's plus `flex flex-col gap-1`:
      `rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1/40 px-4 py-3`.
- [ ] Title: `<p className="text-sm font-medium text-soleur-text-primary">`. It is not a heading element.
- [ ] Body: `<p className="text-sm text-soleur-text-secondary">`.
- [ ] No icon, no button, no close control. No yellow, amber, red or emerald classes on the card.
- [ ] One slot per `conversationId`: replaced, not appended; `null` removes it. Not a `ChatMessage` and not persisted.
      A mismatched `conversationId` is dropped in the `ws-client.ts` arm.
- [ ] A mid-stream frame never dispatches `clear_streams` and never changes `streamState`. The working indicator
      stays, and focus does not move.
- [ ] Placement: the card sits after the last settled message and above any in-flight reply. It stays stable across
      identical re-sends (§ 5).
- [ ] While the slot is `stale_workspace`, the reconnect strip text is exactly `Continuing…`, with no date and no
      "workspace restored". Otherwise the existing wording is unchanged.
- [ ] At 375px the card wraps with no horizontal overflow, no truncation and no "read more". The RTL width assertion
      checks this.
- [ ] Tests in `test/chat-surface-workspace-storage-notice.test.tsx`: exact strings, the banned-word list,
      `role="status"` and no `role="alert"`, unchanged `streamState`, mismatched id renders nothing, one slot, `null`
      removes, the 375px check, and the "Continuing…" strip check.
