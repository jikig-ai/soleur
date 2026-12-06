# AI Chat Screen Progress Check

If no changed file renders or feeds a streamed assistant reply, write `AI chat progress check: N/A` with a one-line reason and stop here; do not invent findings.

This check applies to any screen that shows a streamed AI reply: AI SDK `useChat`, AI Elements components, or a
hand-rolled stream (`EventSource`, a fetch body reader, a WebSocket). The defect it exists to
catch: once a reply starts streaming, the screen stops showing that the assistant is still
working, so a pause looks like a frozen reply. The full contract the screen must meet is the
`## Progress contract` section of the `soleur:ai-elements` skill.

## How to check

1. Find the status variable the screen renders from: `status` from `useChat` (`submitted`,
   `streaming`, `ready`, `error`), `isLoading` on older AI SDK majors, or the hand-rolled
   stream's own state.
2. Read the render condition of every progress indicator. It must be keyed on the status
   (`status === "submitted" || status === "streaming"`). An indicator keyed on "the last message
   has no text yet" vanishes at the first token: that is the defect, a P1.
3. Walk each state below against the code. Cite `file › component` for every finding.
4. For a hand-rolled stream the same states apply to its own status variable.

## States

### Submitted

Between sending and the first token a working indicator is visible and a Stop control is
offered. Missing indicator: P1. Input not locked against a double send: P2.

### Mid-reply (after the first token)

The working indicator stays visible below the partial reply until `status === "ready"`,
including while the stream pauses between tokens. An indicator that disappears when the first
words arrive, or that is hidden whenever the last message has text: P1.

### Stalled stream

When no new data arrives for a set time, the screen says "taking longer than usual"; after a
timeout it ends in the error state with Retry. A stalled stream that spins forever: P1. No
"taking longer" message: P2.

### Tool running

Each tool call renders its state (input streaming, running, completed). A tool call with no
visible running state, so the reply looks stuck while a tool works: P1.

### Tool waiting for approval

A tool that needs the user's approval shows a clear "waiting for you" state with approve and
deny actions. Approval shown only as a spinner: P1.

### Tool error

A failed tool shows its error in the tool header and its progress ends. A failed tool still
shown as running: P1.

### Stopped by the user

A Stop control is visible while submitted or streaming. After stopping, the indicator clears and
the partial reply is visibly marked as stopped. No Stop control, or an indicator that keeps
running after Stop: P1.

### Error and retry

`status === "error"` shows a plain-words message and a Retry action, and the indicator clears.
Indicator still running after an error, or no Retry: P1. A generic error with no reason (rate
limit, quota, network): P3.
A provider error message (`error.message` from the server) rendered as is: P2; map errors to a
category on the server.

### Dropped stream

A connection that drops mid-reply ends in the error state, never stuck in streaming. Stuck in
streaming: P1.

## Also check

- Scrolled away from the bottom: the view follows the newest text or offers jump-to-latest
  (P2).
- Accessibility: status changes are announced (`role="status"` / `aria-live="polite"`) and the
  animation respects `prefers-reduced-motion` (P2).
- Empty conversation shows an empty state or starter prompts, not a blank pane (P3).
- Reasoning panel collapses or marks itself done when its stream ends (P3).
