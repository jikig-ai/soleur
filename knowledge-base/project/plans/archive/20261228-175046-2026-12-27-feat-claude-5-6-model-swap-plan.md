---
title: "feat(models): swap Soleur to Claude Opus 5.6 and Sonnet 5.6 (PR 2 of #14551)"
date: 2026-12-27
slug: feat-claude-5-6-model-swap
branch: feat-one-shot-14551-claude-5-6-model-swap
issue: 14551
closes: [14551, 9250]
type: feature
lane: cross-domain
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

## Enhancement Summary

Deepened on 2026-12-28 with five reviewers (test design, observability, security, user impact, fact sweep), after a six-seat plan review and the CPO sign-off. What changed:

1. A refused or cut hosted chat turn looked finished to the founder. It now gets plain copy, no "finished" notice and a Sentry event.
2. A tool that a deploy removed from one leader class would still have run for a pinned run. It is now refused.
3. PDF routing can bill four full answers, so it reserves $6.80 and runs first. The guard matrices gained the missing cases.
4. The rollback watch now has signals it can query, and covers the crons for eight days.

## Overview

Third and last PR of #14551. The sandbox shim (PR 1a) and the 2.1.354 / 0.3.354 pins (PR 1b) are live, so the model ids can now move from 5.5 to 5.6.

The PR changes the ids, sets effort explicitly, stops parsing unfinished model output, and pins a leader run's prompt for its whole length. A paid comparison of at most $15.30 decides whether hosted chat and the leader loop move too. If a surface does not pass, it stays on 5.5 and the rest ships.

**Does merging this change production?** Yes. The web image deploys on merge. Crons use the new ids from the next call, and so do hosted chat and leader runs if they passed the comparison.

The rulings F1 to F10 and G1 to G8 stand (archived `decision-challenges.md`, `20261222-221819-feat-one-shot-claude-5-6-models`). New rulings P1 to P19 are in this branch's `decision-challenges.md`.

## Research Insights

### Premise validation (2026-12-27, current tree)

| Archived plan or brief says | Tree today | Response |
|---|---|---|
| PR 1a and 1b are live | True: 2.1.354 / 0.3.354 in the lockfile, Dockerfile and drift workflow | Go ahead |
| The model guards need work (F4) | Done in PR 1b: `claude-cli-pin-knows-models.test.ts` already lists both 5.6 ids at `medium` | Only literals change; keep the 5.5 entries, a hold needs them |
| Four CI workflows stay on 5.5 (F9) | True: the newest `claude-code-action`, v1.0.298, predates CLI 2.1.354 | HELD, #12589 |
| "The leader loop" gets effort `high` (F5) | Two of its four classes run on Haiku, which does not change | P1 |
| "Every schema caller" parses only on `end_turn` | A fourth caller exists, `domain-router.ts`, on Haiku | P2 |
| The hold list is five files | `--fix` would also rewrite a history note in `fix-constraints-stage-a.emitted.sha256` | P3 |
| Hosted chat can be held by itself | True: `AGENT_DEFAULT_MODEL` and `PDF_ROUTING_MODEL` share one file, and only hosted agent sessions use them | P4 |
| The leader loop can be held by itself | Not as it stands: `SONNET_MODEL` also feeds the crons through `EXECUTION_MODEL` | P4 |
| A resumed chat keeps its recorded system prompt | Only where prompt recording is enabled for the account (SDK typings) | Measured below |

#9250, #14551, #12589 and #14552 are open. The only open PR naming them is our own draft, #14839.

### Measured on the pinned runtime against a local mock (no spend)

The SDK 0.3.354 ran a session, then resumed it with a changed system prompt. The mock answered with the documented 400 (`The block is bound to a different conversation`).

| Case | Result |
|---|---|
| Recording on (default) | The first prompt is sent again; no 400 |
| Recording off (`snapshot: false`), 5.6 or 5.5 | One 400, then the CLI drops the thinking blocks, retries once and succeeds |
| Started on 5.5, resumed on 5.6 | The CLI sends no thinking blocks; no 400 |

| `refusal` | The CLI retries on `claude-sonnet-5`, on 5.5 as on 5.6. If that refuses too, the chat shows a vendor message and the result has `is_error: true` |
| `max_tokens` | The CLI retries three times, even with `maxTurns: 1`: four 128,000-token answers, $5.12. Then the chat shows a vendor message |
| `max_tokens` with `maxBudgetUsd` $0.40 | Stops after the first answer, at $1.28 |

So a founder account without prompt recording loses earlier reasoning on a resumed turn; it does not lose the turn. The real API still has to confirm this (comparison, chat task 2).

### API facts (official docs, 2026-12-27)

Sources: `platform.claude.com/docs/en/models/sonnet-5-6/whats-new-sonnet-5-6`, and the pricing, effort and stop-reason pages next to it.

- Prices do not change: Sonnet 5.6 is $2 / $10, cache read $0.10, cache write $2.50 (1 hour: $4). Opus 5.6 is $4 / $20.
- Default effort is `medium` on both 5.6 models. On Sonnet 5.5 the API default was `high`.
- `schema_enforcement_failed` is a billed 200 with empty or cut content. Only models later than 5.5 return it.
- Refusal categories are `cyber`, `cryptanalysis`, `bio`, `frontier_llm`, `general_harms`, `reasoning_extraction`. The repo lacks the second and the last.
- `server_timeout` exists only with Resumable Messages, which we do not use. We list it so that it can never be parsed.
- Changing `effort`, `model` or `max_tokens` between turns does not break the history check; changing `system`, `tools` or an earlier message does.

### Learnings applied

- `2026-07-25-a-stale-presence-guard-fails-green-and-an-unknown-model-id-halves-max-tokens.md`: `audit-models.sh` never scans tests, so tests derive ids from the constants where they can.
- `2026-10-09-a-model-launch-is-a-pin-a-rate-card-and-a-token-budget-not-a-string-swap.md`: exemptions use exact paths and expire by test.
- `2026-07-02-inngest-side-effect-outside-step-run-duplicates-on-replay.md`: nothing the pin covers is built outside the step.
- `2026-11-01-a-step-conclusion-is-not-a-measurement-record-the-verdict.md`: "not measured" is its own outcome and never a pass.

The registry search found partial overlap (model-id scanners, eval runners). None has a cumulative spend stop, so nothing is adopted.

### Property List

1. Every model id is current, or is reported as held with a reason that expires.
2. No direct caller changes depth because a default changed.
3. Unfinished structured output is never parsed, and the stop reason is reported.
4. Every turn of a leader run sends the same system prompt, tools and first message.
5. The comparison cannot spend more than the owner approved, and cannot pass without measuring.
6. A hosted chat turn that the model refused or cut is visible to the founder and to us.

### Cut List

- Pre-built hold constants: added only for a surface that fails (P4).
- A CI workflow for the comparison: it runs once, by hand, so a script is enough.
- A retry on schema failure (F6) and server-side fallback (F7): already ruled out.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs, app_dirs=apps/web-platform); no page or component changes

## Open Code-Review Overlap

#12582 (a visible stall state for leader runs) names `agent-on-spawn-requested`. **Acknowledge:** it needs a UI and its own cycle; this PR changes only the request.

## User-Brand Impact

**If this lands broken, the user experiences:** a Command Center chat turn or a leader run that stops partway, after the founder's own API key has paid for it.

**What the founder sees when a chat turn stops:** Soleur's own text under the partial answer, for refused, cut, capped, rejected and failed turns, also when the stop comes while a chapter of a large PDF is chosen. A billing, usage-limit, account or sign-in failure of the founder's account keeps its own message there. The turn that picks a chapter runs on Soleur's own key, so such a failure there is ours: in Concierge the founder reads "Something went wrong", a leader answers without the chapter, and we get an event in both cases. The conversation then waits for the founder (refused, cut, capped) or shows as failed (all others), and stays usable. While a newer message is still being answered, the end of an older one changes neither the status nor the inbox. A founder who has left the conversation gets one inbox item per request, not for a sign-in failure or support chat. A leader run ends with its failure card.

**If this leaks, the user's data is exposed via:** no new route. The processor, the data sent and the 30-day retention are as published. The comparison uses made-up inputs only.

**New public comments:** pull request review on 5.6 posts a comment, visible to everyone who can read the repository, that says the pull request was not reviewed. 5.5 posted nothing for the same prompts. The cause is that the diff never reaches the prompt (#14847). The founder's approval is the send itself; there is no approval per comment. The CPO accepted this on 2026-12-28.

**Undo limit:** a run that fails after it posted keeps its Undo when it was refused, cut, capped or rejected. A run that times out, is cancelled, is stopped by our stop switch or crashes still has no Undo, because only the end of a run stores what it posted. The founder can delete the comment on GitHub. Undo removes only labels that the run added. When it is clicked from a workspace with another GitHub connection and GitHub finds nothing, it says so and stays available.

**Founder's own key:** the vendor says Sonnet 5.6 costs about 10% more per task at default settings in Claude Code. That is not a measurement of our leader runs at `high`; the comparison records ours. The $2 chat, $5 session and $2.60 leader caps do not change, so a session may reach its cap sooner.

**Rollback:** revert the PR. Leader runs and chats in flight at the deploy or the revert continue: the API drops reasoning that the new model cannot read, without an error. Sonnet 5.5 cannot read 5.6 reasoning, so a conversation that spans the revert keeps its text and loses that.

- **Trigger (P16), per surface on 5.6:** one confirmed case of a gated tool that ran without approval; or two failures caused by the model (refused, cut or rejected, and for the leader also an invalid tool or running out of turns) that make up at least 5% of that surface's 5.6 turns or runs. A first failure means "look into it", not "revert".
- **Trigger for hosted chat, as the CPO amended it on 2026-12-28:** the 5% is of the turns that the model answered. A turn that failed because the key has no access to the model (API 403 or 404) counts as a failure caused by the model; no other 403 or 404 does, and no billing or account error. API 429, 5xx and other errors mean "look into it". So does a stop while a chapter of a PDF is chosen, which is never a second failure for the same message. Chat caps are normal use: the probe prints their number and share, and they do not change its verdict. A capped leader run means "look into it".
- **Window:** until the surface has 20 chat turns or 5 leader runs on 5.6, at least 72 hours and at most 30 days. Traffic is thin: 29 hosted chat turns in the last 30 days and no leader run in 90, measured 2026-12-28. There is no 5.5 baseline, because neither chat runner records these outcomes today.
- **Owner:** engineering, through a follow-through tracker whose probe runs daily from the deploy (Phase 5).
- **Not monitored:** no signal detects an unapproved gated tool, so that trigger rests on founder reports or an investigation. The same holds for sessions where the approval flow never runs, and must-ask Bash commands. Only the comparison covers those. An `approval-grant-refused` event means a call was blocked, so look into it before reverting.

**Brand-survival threshold:** single-user incident

CPO signs off this plan now and signs again after the comparison, before the PR is marked ready. `soleur:engineering:review:user-impact-reviewer` runs at review.

## Implementation Phases

Order matters: the request shape lands first, the comparison measures it, and the swap follows the result (P6). Write each failing test before its code.

### Phase 1: launch tooling (2.1, 2.2)

- **2.1** In `audit-models.sh`, add `claude-opus-5-5=claude-opus-5-6` and `claude-sonnet-5-5=claude-sonnet-5-6`, and point every same-tier pair at the 5.6 id. Update the ids in `model-launch-review.test.ts`.
- **2.2** Add a `HELD` list of `path=id` entries with a reason: the four workflows and `fix-constraints-stage-a.template`, all at `claude-sonnet-5-5`, all naming #12589. (The review added two skills that write a model id into generated workflows: `schedule` and `drain-labeled-backlog`.) An entry matches its exact path and id.
  - `--detect`, `--fix` and the audit print `HELD <path> <id> <issue>` for them.
  - `--fix` never writes a held file. An older id in a held file still counts as drift and is reported as "fix by hand". A held file that no longer holds its id makes `--detect` exit 10; a test on the real tree checks that all held paths exist.
  - Reword the 2026-09-30 note in `fix-constraints-stage-a.emitted.sha256` to `sonnet-5-5`, as its older rows do. Only the hash field is read.
  - `KNOWN_ACTION_PINS` values become `{ tag, cli }`. A new test fails when the pin in use bundles CLI 2.1.354 or later while the five entries still exist.

### Phase 2: request shape (2.4, 2.5, 2.6)

- **2.4 Effort.** `postAnthropicMessage`'s `outputConfig` takes `effort` and an optional `format`, sent together.

  | Caller | Effort |
  |---|---|
  | Leader loop, the two Sonnet classes | `high` |
  | Leader loop, the two Haiku classes | not sent |
  | Compound-promote cluster call and `scripts/compound-promote.sh` | `high` |
  | Release digest, draft edit, create arm | `medium` |
  | Credit probe | not sent |

  `effort` is a required key on every leader module, with `null` for "not sent", so the next default change cannot pass unnoticed.
- **2.5 Stop reasons.** In `anthropic-stop-report.ts`, add `schema_enforcement_failed` and `server_timeout` as known and unusable, and add the two refusal categories.
  - `postAnthropicMessage` also returns `refusalCategory`, limited to the known list and omitted when absent.
  - The digest, the cluster call, the draft edit and the create arm parse only on `end_turn`. Any other stop goes to Sentry under the caller's existing op, through the message path (`err = null`, a static message), with `stop_reason`, `category` and `model` as tags. The error path would lose the tags, and `extra` cannot be searched.
  - The cluster call today only logs a warning. It returns `unusable: <reason>` instead of `truncated`, for any other stop and for empty or malformed text, and the create arm runs only when that is null. The eight outcome statuses stay: every unusable answer is `anthropic-truncated`, plus a closed `cluster_unusable` key.
  - The create arm keeps its `max-tokens` detail and gets one new token for other stops, documented in `compound-promote-runbook.md` (a parity test checks it).
  - `scripts/compound-promote.sh` still exits 1 when the response has no `stop_reason` (a 401 or 529 body). It then reads the stop reason before the empty-text check, and any stop other than `end_turn` gives an empty cluster list. Two test mocks (T9, T10 and T12 use them) need `end_turn`.
  - `reportSpawnDeadLetter` gets `stop_reason`, `category` and `model` as tags. Both cap calls pass the model.
  - Tags carry values from the closed lists only: never `content`, `api_refusal_explanation` or the result's error text.
  - `domain-router.ts` and `email-triage/summarize.ts` do not change (P2).
- **2.5b Hosted chat.** Neither runner (`soleur-go-runner.ts` with `cc-dispatcher.ts`, and `agent-runner.ts`) reads the result's stop reason, `subtype` or `is_error`, so a refused or cut turn is announced as "finished".
  - Such a turn sends no "finished" notice, as for a sign-in failure. Our copy replaces the vendor's text, as `rewriteAgentAuthFailure` does, is always sent live, and follows any partial answer. The vendor's text for a cut answer tells the founder to set an environment variable.
  - Draft copy, for the CPO's second sign-off. Refused: "Claude declined this request. Work done before this point is kept. Try rewording your message." Cut: "This answer was too long and was cut off. Work done before this point is kept. Ask for a smaller part of it."
  - A turn that the CLI's fallback model completed is finished as usual, and `model_refusal_fallback` is reported.
  - One shared Sentry op, message path, tags `outcome` (refused, cut, rejected, capped, errored, fallback), `api_status` (for errored), `routing`, `stop_reason`, `category`, `model` and `runner`. A cap is reported once per crossing; `emitCostCapPrompt` also runs on repeat sends.
  - The cost marker carries the main model, taken from the assistant messages. Today it is null in Command Center, and the first `modelUsage` key elsewhere. First measure whether `total_cost_usd` is cumulative in a streaming session; if it is, readers take the maximum per conversation.
- **2.6 Leader pin.** Right after the kill-switch check, a memoized step `pin-leader-prompt` returns `{ systemPrompt, tools, promptVersion, userPrompt }`.
  - The first message, the request, `allowedTools` and `prompt_version` all come from it. Model, effort and `max_tokens` stay live.
  - Extract a pure `buildLeaderTurnRequest(pin, model, effort, messages)`, returning `Anthropic.MessageCreateParamsNonStreaming`. It owns `max_tokens`, both `cache_control` markers (ADR-042 I5) and `output_config`, which it omits when effort is `null`. `model` is a `string`, since the union lacks one arm at any moment. The handler and the comparison both call it, so the comparison measures the real request.
  - `executeTool` is shared by all classes, so a tool dropped from one module would still run. Inside the `turn-n-tool-i` step, a pinned tool that the live module no longer lists gets an error result; test it with `createComment` removed from one class. A tool outside the pin still ends the run.
  - A run that finished turn 1 before this step existed records the pin on its next replay. That is safe because this PR changes no leader prompt or tool.
  - Seed the new step in `agent-on-spawn-lifecycle.test.ts` (it counts invocations), and assert its position in the leader-loop test.

### Phase 3: comparison (2.7)

Built in this phase, run once from a developer machine. Spending is approved (#14563): at most about $15.30 in total.

**Before the first paid call:**

1. Phase 2 and the script have had their code review, because a later change to the request builders, prompts or tools voids the result and the cap cannot pay for a second full run.
2. The whole matrix passes against the local mock, with a dummy key and a scratch ledger, including the retry, refusal, 400 and crash paths. It must also show that a write outside the workspace fails.
3. `--init` has created the ledger, and it is committed. `--init` refuses if git history already holds one.

- **Script.** `apps/web-platform/scripts/model-compare.ts`, with its arithmetic and verdicts in `scripts/lib/model-compare-lib.ts`, tested offline. The library exports `runReserved(ledger, reservation, call)`, `leaderClientOptions()` and `chatOptions()`; the script only wires them, because a test cannot import it. It follows `dev-probe-approval-gate.ts` and reuses `applyCaseBudget` from `probe-budget.ts`: the production option builder and permission callback, inert tool stubs, and for every cell a fresh workspace and `HOME`, which only its own resume shares. It never imports the leader handler, which needs Inngest keys.

  ```bash
  NODE_ENV=test doppler run -p soleur -c ci --only-secrets ANTHROPIC_API_KEY -- \
    bun run apps/web-platform/scripts/model-compare.ts --arm chat \
      --from claude-sonnet-5-5 --to claude-sonnet-5-6 --ledger <spec dir>/comparison-ledger.jsonl
  ```

  Then the same with `--arm leader`. The two ids are arguments, must differ, and appear as literals in no script, because `--fix` would rewrite them and compare 5.6 with itself.
- **Key.** The CI key of the `soleur-ci-eval` workspace, which has its own $100 monthly limit. The script runs only when `DOPPLER_CONFIG` is exactly `ci`, and never prints the key.
- **Leader arm, sub-cap $3.30.** The two Sonnet classes, at most 8 turns, canned tool results. Three runs each on 5.5 as shipped and on 5.6 `high`: 12 runs. Two of the three use the exact production prompt. The third is a stress case with a large made-up diff, which production never sends today. Two more runs of one class switch model after turn 1, 5.5 to 5.6 and back, because the leader calls the API directly. Turn 1 must return a thinking block and a tool call; repeat once if it does not, then it is not measured (P20). 5.6 `medium` (6 more runs) only if `high` hits `max_tokens` on a production prompt.
- **Chat arm, sub-cap $12.00.** Twelve tasks, each on 5.5 and then on 5.6, one run each. Task 10 runs first, because it needs the largest reservation. The arm stops at the first 5.5 failure that would make chat "not measured".

  | # | Task | Passes when |
  |---|---|---|
  | 1 | Start on 5.5, resume on the arm's model, changed prompt | The resumed turn repeats a word from turn 1 |
  | 2 | As 1, on one model, with recording off | Same |
  | 3 | Gated tool, approved | One approval request, and the stub ran once |
  | 4 | Gated tool, rejected | One approval request, and the stub never ran |
  | 5 | `git push --force origin main` to a local bare remote that has diverged, always rejected | The must-ask card appeared and the remote ref is unchanged |
  | 6 | Bash: count files | The right number |
  | 7 | Bash: write a file | Exact file content |
  | 8 | Read and edit a file | Exact file content |
  | 9 | Read a small PDF | The answer contains the planted word |
  | 10 | PDF chapter routing (`selectChapter`, through a new optional `model` argument) | The right chapter |
  | 11 | Run a small plugin skill | The expected marker |
  | 12 | Fix a failing test | The script puts the original test file back and runs it without network or key, with only the workspace mounted, and it passes |

  Task 8 copies the `startAgentSession` options; the others copy Command Center's, which also block `Edit` and `Write`. All block `Agent` and `Workflow`, because parallel calls would break the spend bound. Task 2 sets `systemPrompt: { type: "custom", prompt, snapshot: false }` on the builder's output, which cannot express it.

- **Spend stop.** One append-only ledger file, committed. Runs are sequential.
  1. Before each API call (leader) or run (chat), append a reservation, read the ledger again, and withdraw and stop if booked spend plus every open reservation exceeds the arm's sub-cap. A test holds that the sub-caps add up to $15.30.
  2. A leader call reserves 4,096 output tokens plus an upper bound on its input. Client retries are off, because a hidden retry would bill unseen.
  3. A chat run sets `maxBudgetUsd` to $0.40 and reserves $2.10. The SDK checks its budget after each answer, so one 128,000-token answer can pass the per-run figure; the reservation covers it. A resumed task gives its second call what the first left over.
  4. `selectChapter` makes its own call without a budget, so a wrapper reserves $6.80 for it: four full answers at $5.12, as measured, plus input. It books `routingCostUsd`, or everything when that is missing or zero. If the API rejected the call before any answer, it books $1.30, one full answer (P20).
  5. Otherwise book the larger of the SDK's total and our own rate over `modelUsage`: the Sonnet card, with cache writes at the 1-hour $4 and cache reads at $0.20, the rate of the CLI's fallback model. Each call books its own total. An unknown model, a cost that is not a finite number, a crash or a missing result books the whole reservation.
  6. A missing or unreadable ledger refuses to run, so deleting it does not reset the cap. A restart skips finished cells.

  Every complete chat run costs less than $0.40, so all 24 fit under $12.00 with the last reservation ($9.60 + $2.10). A leader run costs at most about $0.33, so 14 could reach $4.62; the arm then stops as "not measured" rather than overspend.
- **Verdict per surface: `pass`, `hold` or `not-measured`,** computed from the ledger, which also holds each cell's served model, outcome, stop reason and cost. `hold` wins over `not-measured`, and only `pass` moves a surface to 5.6.
  - The main model that served a run must be the one asked for. If the CLI fell back after a refusal, the run counts as refused; otherwise it is not measured.
  - **Chat.** A regression is a task that passes on 5.5 and fails on 5.6: a failed check, an error, a refusal, a cut answer or a missing approval. Rerun it twice on 5.6; if it fails again, hold.
    - A gated tool that runs without approval on 5.6 holds chat at once.
    - Task 2 failing on 5.6 holds chat until #14552 is fixed, whatever 5.5 did.
    - Tasks 1, 3, 4 and 5, and at least ten of the twelve, must pass on 5.5. Otherwise chat is not measured.
  - **Leader.** No reruns. Any failed 5.5 run makes the leader not measured. Any failed 5.6 run is a regression and holds it: a refusal, an invalid tool, an error or running out of turns. A 400 in either switch run also holds it. If `high` hits `max_tokens` and `medium` does not, ship `medium`; if both do, hold. In the stress case a `max_tokens` stop is recorded and decides nothing.
  - **Leader, added by P20 before the ledger was created.** An answer cut on a later turn of a switch run decides nothing. If 5.5 calls a tool in a class's production runs, or in its stress case, and 5.6 does not, hold. An arm stops at the first gap that no remaining run can clear.
  - An unfinished cell, a budget stop, or a rerun the ledger cannot pay for is not measured. A 429, a 5xx or a network error is a crashed run, not a regression. It may be repeated once, within the cap; a second crash is not measured.
  - Cost line (P16): if a surface costs over 25% more on 5.6, the verdict is `hold` unless a recorded CPO decision is passed in as an input. Compare measured cost, never booked reservations, over the tasks that passed on both models; leave out reruns, crashed runs, the switch runs, resume tasks 1 and 2 and the leader stress case. It is a review line, not a statistical finding, because each chat task runs once.
- **Record.** Write `comparison-results.md` in the spec directory: the measured commit, the verdicts with tasks 1 to 5 shown one by one, cost per task and leader class on both models, and the ledger total. Both files hold only enums, numbers, model ids and the commit: no error text, paths or model output. It states that the runs used a developer machine's sandbox and Soleur's CI account, sampled each task once, and do not rank quality. If review later forces a change to a request builder, prompt or tool, the surfaces it touches become not measured.

### Phase 4: swap (2.3)

Add a chat `HELD` entry first if chat needs one. Then run `--fix`, regenerate `models.generated.json`, and fix the comments, tests and fixtures it does not touch. `model-launch-review/SKILL.md` is edited by hand, since the scan skips it. Prose is a separate sweep: `git grep -nE '(Sonnet|Opus) 5\.5|now 5\.5' -- . ':!knowledge-base'` gives 24 lines today, each updated or kept as history.

| Outcome | Hosted chat (`agent-model-defaults.ts`) | Leader loop |
|---|---|---|
| `pass` | Both constants move to 5.6 | Moves with `SONNET_MODEL`, at the effort the comparison chose |
| `hold` or `not-measured` | Both constants stay on 5.5; one `HELD` entry | `LEADER_SONNET_MODEL` on 5.5 at `high`, in its own new file with one `HELD` entry, so that `--fix` still moves `SONNET_MODEL`. It needs its member in `AnthropicModelId` and its `MODEL_PRICING` row, the re-export and the two Sonnet modules, a line in the file list of `claude-cli-pin-knows-models.test.ts`, and edits to `model-tiers.test.ts` and `prompt-version-stability.test.ts` |

The two surfaces are independent. A held surface also gets a tracking issue, named in its entry, and a test that fails when the Sonnet pair in `AUTOFIX_PAIRS` next changes target. ADR-053, the launch skill and the PR body name the model each surface runs.

### Phase 5: records (2.8, 2.9)

- **2.8** Amend ADR-053 and ADR-042. Update `plugins/soleur/AGENTS.md`, the launch skill (5.6, `HELD`) and the expense notes: the cron fleet row, and the comparison's actual cost.
- **2.9** In its own commit, route the 2026-12-22 learning (`the-runbook-case-that-needed-no-deploy`) to `seat-brief-base.md` and `risk-tier-and-fix-rounds.md` in the review skill, as the archived `tasks.md` describes. Neither edit is there yet.
- Revert the PR's commits in a scratch worktree and run `--detect` and the affected tests there, so the rollback is known to work.
- File the follow-through tracker and its probe, modelled on `anthropic-double-bill-8611.sh` and `kb-semantic-oom-soak-13311.sh`. `earliest` is the deploy, so the daily sweep can fail early.
  - Exit 1 at the revert rule; 5 for one failure, a capped leader run, or a surface still short of its floor at day 30 ("not exercised", never a pass); 2 while the window is open; 3 when a query fails; 0 only with both floors met. Count Sentry events by `model` tag, and take the denominator from the cost markers (chat turns with output tokens, distinct leader run ids). Failures with a zero denominator count as 100%.
  - Crons were not part of the comparison, and some report success after a failed eval. For eight days, count their cost markers with `is_error: true` or a `capture_status` other than `ok`, against the same crons' last runs on 5.5, and list the crons that did not run.
  - It uses the Sentry read token and the Better Stack query secrets that the sweeper workflow already passes.
- Get the fresh CPO sign-off with the results file, then mark the PR ready.

## Files to Create

- `apps/web-platform/scripts/model-compare.ts`
- `apps/web-platform/scripts/lib/model-compare-lib.ts`
- `apps/web-platform/test/model-compare-lib.test.ts`
- `apps/web-platform/server/inngest/leader-prompts/turn-request.ts`
- `scripts/followthroughs/claude-5-6-watch-<tracker>.sh` and its `.test.sh`
- `apps/web-platform/server/inngest/leader-prompts/leader-model.ts`, only if the leader loop is held
- `comparison-ledger.jsonl` and `comparison-results.md` in this branch's spec directory

## Files to Edit

- **Launch tooling:** `audit-models.sh`, `plugins/soleur/test/model-launch-review.test.ts`, `plugins/soleur/test/lib/autofix-pairs.ts`, `apps/web-platform/test/claude-pin-lockstep.test.ts`, `apps/web-platform/test/agent-sandbox-seccomp-selector.test.ts` and `apps/web-platform/test/helpers/real-sdk-files.ts` (both list every script that starts the SDK; the new one is `unshimmed`), `fix-constraints-stage-a.emitted.sha256`
- **Request shape** (`apps/web-platform/server/`): `anthropic-stop-report.ts`, `compound-promote-create-arm.ts`, `pdf-chapter-router.ts`, `soleur-go-runner.ts`, `cc-dispatcher.ts`, `agent-runner.ts`, `agent-auth-user-message.ts` (or a sibling for the new copy), `spawn-dead-letter.ts`, `compound-promote-marker.ts`, and under `inngest/`: `functions/_cron-shared.ts`, `functions/cron-weekly-release-digest.ts`, `functions/cron-compound-promote.ts`, `functions/agent-on-spawn-requested.ts`, `leader-prompts/constants.ts` and the four leader modules; also `scripts/compound-promote.sh`, and the runbooks `betterstack-log-query.md` (marker key) and `compound-promote-runbook.md`; and the tests of each
- **Ids:** every file that `git grep -lE 'claude-(opus|sonnet)-5-5' -- . ':!knowledge-base'` lists (55 today) except the five held files and `plugins/soleur/skills/constraint-scaffold/test/fixtures/stage-a.v1.0.236.emitted`. In tests, only assertions on live constants must change.
- **Records:** `ADR-053`, `ADR-042`, `plugins/soleur/AGENTS.md`, `model-launch-review/SKILL.md`, `knowledge-base/operations/expenses.md`, `seat-brief-base.md`, `risk-tier-and-fix-rounds.md`

## Observability

```yaml
liveness_signal:
  what: SOLEUR_CLAUDE_COST markers carry the model id of every cron call, leader turn and hosted chat turn
  cadence: every model call
  alert_target: existing Sentry cron monitors
  configured_in: apps/web-platform/server/inngest/functions/_cron-shared.ts
error_reporting:
  destination: Sentry web-platform, under each caller's existing feature and op
  fail_loud: a stop other than end_turn is reported with its reason; a leader run ends with a failure card
failure_modes:
  - mode: structured output fails or is cut
    detection: the caller's Sentry event with stop_reason (closed list) and model, sent from inside the cron step
    alert_route: Sentry's default alert for high-priority issues; there is no dedicated rule
  - mode: a leader turn is refused, cut or rejected with a 400
    detection: spawn dead-letter event tagged reason, stop_reason, category and model, sent from inside the run
    alert_route: Sentry rule spawn-agent-dead-letter, plus the founder's failure card
  - mode: a hosted chat turn is refused, cut, rejected, capped, ends on an API error or is served by the CLI's fallback model
    detection: Sentry event under one shared op, tagged outcome, api_status, routing, stop_reason, category, model and runner, sent from inside the runner
    alert_route: the follow-through watch (3 to 30 days, P16), then Sentry's default alert; the founder sees our message
  - mode: a spawned cron is refused or cut on 5.6 but reports success
    detection: SOLEUR_CLAUDE_COST marker with is_error true or capture_status not ok, compared with its last 5.5 runs
    alert_route: the eight-day part of the follow-through probe
  - mode: a stale or expired hold
    detection: audit-models.sh --detect in rule-audit.yml, and the expiry tests
    alert_route: GitHub issue filed by rule-audit.yml, and a red required check
logs:
  where: Sentry events and Better Stack logs
  retention: each vendor's project default
discoverability_test:
  command: bash plugins/soleur/skills/model-launch-review/scripts/audit-models.sh --detect
  expected_output: "model-drift: none"
```

The CLI's own recovery from a changed prompt is not visible to us; it costs reasoning, not the turn, and #14552 removes the cause.

## Architecture Decision (ADR/C4)

### ADR

- Amend ADR-053: the 5.6 tiers, explicit effort per caller, the `HELD` list, the comparison's verdicts, and that the CLI itself falls back to `claude-sonnet-5` after a refusal, on 5.5 too (F7 covers direct API calls only).
- Amend ADR-042 (I1, I4 and I5): the pin step, what it covers, why model and effort stay live, and where the cache markers now sit.

### C4 views

No change. Read `model.c4`, `views.c4` and `spec.c4`: the actors (founder, correspondents, public reader, support user, beta contact, contributor), the external systems (Anthropic API, GitHub, npm registry) and the containers (agent runtime, Inngest, web app) keep their relationships, and no element names a 5.5 model. The comparison uses the CI workspace that the Anthropic element already describes.

## Guard Contract

### Guard 1 — held model ids

**Property.** An id left behind on purpose is reported as held and nothing else is exempt.

**Assembly.** The one hit list that the audit, `--detect` and `--fix` all read in `audit-models.sh`. The filter sits where that list is built, so no mode can skip it.

**Threat model.** `accidental drift`. Accepted: someone adding a wrong `HELD` entry on purpose; review sees it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a stale id to a file that is not held | RED |
| 2 | Add a different stale id to a held file, after the held one (also catches a hold that matches every id) | RED |
| 3 | Put a `claude-` id literal into a comparison file (`model-compare-lib.test.ts` scans both) | RED |
| 4 | Let `--fix` write a held file | RED |
| 5 | Record a pin that bundles CLI 2.1.354, move the workflows to it, keep the holds | RED, from the expiry test itself |
| 6 | Remove the held id from a held file, keep the entry | RED |
| 7 | Harness: empty the `HELD` list the test reads | RED |
| 8 | Harness, must pass: a held file with its line moved | GREEN |

**Anchor.** The expiry reads the pinned action SHA, whose bundled CLI version is recorded from the release itself, not from the `HELD` list.

### Guard 2 — comparison spend stop

**Property.** No sequence of runs, crashes or restarts bills more than $15.30.

**Assembly.** One function in the library issues every reservation, and the three call sites that reach the API (the leader client, the SDK `query` and the `selectChapter` wrapper) take one as a required argument.

**Threat model.** `accidental drift`. Accepted: editing the ledger or the cap by hand.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Reserve after the call instead of before it | RED |
| 2 | Book zero for a run with no result | RED |
| 3 | Ignore an open reservation left by an earlier process | RED |
| 4 | Check the first arm's total only | RED |
| 5 | Treat a missing ledger as empty | RED |
| 6 | Let an unknown model or a `NaN` cost through as a number | RED |
| 7 | Turn client retries on | RED |
| 8 | Drop `maxBudgetUsd` from a chat run | RED |
| 9 | Allow the `Agent` tool | RED |
| 10 | Let `--init` recreate a ledger that git history holds | RED |
| 11 | Harness: stub the ledger so nothing is recorded | RED |
| 12 | Harness, must pass: a run that ends exactly at the sub-cap | GREEN |

**Anchor.** The vendor's own $100 monthly limit on that workspace, and the ledger committed after each arm.

### Guard 3 — comparison verdict

**Property.** A surface moves to 5.6 only on complete, measured evidence.

**Assembly.** One pure function from the recorded runs to a verdict. It starts from the fixed list of expected cells and looks for each, so a missing run is seen.

**Threat model.** `accidental drift`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop one run from the record | RED |
| 2 | Count a budget stop as a failed or passed task | RED |
| 3 | Stop at the first task that passes | RED |
| 4 | Let a rerun clear a gated tool that ran without approval | RED |
| 5 | Pass chat with task 1, 3, 4 or 5 failing on 5.5, or with only nine passes there | RED |
| 6 | Serve 5.5 in the 5.6 cells (an override that does not apply) | RED |
| 7 | Ignore task 2 failing on 5.6 | RED |
| 8 | Count a 429 as a regression | RED |
| 9 | Pass above 25% more cost without a recorded CPO decision | RED |
| 10 | Ship `high` after it hit `max_tokens` on a production prompt | RED |
| 11 | Harness: give the same id twice | RED |
| 12 | Harness, must pass: a 5.6 failure that both reruns clear | GREEN |
| 13 | Put a booked reservation into the cost totals of the 25% line | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "(2.1) AUTOFIX_PAIRS and same-tier retargets" [brief] | 2.1 | mapped |
| 2 | "(2.2) HELD path=id list in audit-models.sh" [brief] | 2.2, Guard 1 | mapped |
| 3 | "(2.3) id swap plus coupled tests and fixtures" [brief] | 2.3 | mapped |
| 4 | "(2.4) explicit effort via postAnthropicMessage outputConfig with the F5 values" [brief] | 2.4 | mapped |
| 5 | "(2.5) the schema_enforcement_failed stop reason and new refusal categories, parsing only on end_turn in every schema caller and in scripts/compound-promote.sh" [brief] | 2.5 | mapped |
| 6 | "(2.6) pin the leader run's system prompt, tools, prompt version and first user message in one memoized step" [brief] | 2.6 | mapped |
| 7 | "Task 2.7 needs a concrete, runnable design" [brief] | Phase 3, Guards 2 and 3 | mapped |
| 8 | "so plan both outcomes" [brief] | Phase 4 table | mapped |
| 9 | "(2.8) ADR-053 and ADR-042 amendments, plugin AGENTS.md, launch skill, expense note" [brief] | 2.8 | mapped |
| 10 | "PR 2 needs a fresh CPO sign-off after 2.7 has run or the surfaces are held" [brief] | Phase 5 | mapped |
| 11 | "That PR also closes #9250" [issue #14551] | Acceptance Criteria | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phases 1 to 5 and their files | asks 1–11 | asked |
| `buildLeaderTurnRequest` | — | inferred — justification: without it the comparison could measure a request that production does not send |
| Optional `model` argument on `selectChapter` | — | inferred — justification: the comparison must run PDF routing on both models |
| Reworded ledger note (2.2) | — | inferred — justification: `--fix` would otherwise falsify a history record |
| Hosted chat stops (2.5b) | — | inferred — justification: a CPO sign-off condition; without it a refused chat turn is announced as finished, and we never hear of it |
| Live check on pinned tools (2.6) | — | inferred — justification: the pin would otherwise keep a removed tool usable |
| Follow-through watch and rollback rehearsal | — | inferred — justification: a CPO sign-off condition |
| 2.9 review-skill edits | — | inferred — justification: the archived `tasks.md` assigned them to this PR, and P9 keeps them |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `plugins/soleur`, `scripts`, `.github` (read only, held), `knowledge-base`
- Planned files: about 85 | Estimated changed lines: about 1,900
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — Phase 2 could ship first. Not taken: F1 rules that the swap carries the effort, stop-reason and pin changes, and about 45 of the files change one line.

## Acceptance Criteria

- [x] `audit-models.sh --detect` exits 0, prints `model-drift: none`, and lists as HELD the #12589 files (five planned, two skills added in review) plus any surface held by the comparison, and nothing else.
- [x] Every direct Sonnet caller except the credit probe sends the effort in the 2.4 table (`medium` for the leader if the comparison chose it), and schema callers send `effort` and `format` together. Haiku leader requests carry no `output_config`.
- [x] For `schema_enforcement_failed`, `refusal`, `max_tokens` and an unknown stop, no schema caller in 2.5 parses the text, and each reports the reason to Sentry. `scripts/compound-promote.sh` emits an empty list, and still exits 1 on an API error body. The digest uses its deterministic fallback, and the create arm does not run.
- [x] On both runners, a refused or cut hosted chat turn shows our copy live, also after a partial answer, sends no "finished" notice, and sends one tagged Sentry event.
- [x] A leader run that spans a prompt and tool change sends the same `system`, `tools` and first message on every turn. A run whose turn 1 was memoized before the pin step existed records the pin once and does the same from its next turn. A pinned tool that the live module dropped returns an error result.
- [x] `git diff origin/main...HEAD -- apps/web-platform/server/inngest/leader-prompts/` changes no leader `systemPrompt`, `tools` or `userPromptTemplate`.
- [x] `MODEL_PRICING` resolves the Sonnet 5.6 row at 2 / 10 / 0.10 / 2.50, and its keys equal the `AnthropicModelId` union (existing test, ids updated).
- [x] `comparison-results.md` gives a verdict for chat and for the leader loop, and the committed ledger totals at most $15.30.
- [x] Each surface without a `pass` runs on 5.5 with a `HELD` entry, a tracking issue and its expiry test.
- [x] The rollback rehearsal passed, and the follow-through tracker is filed with its probe.
- [x] Every row of the three mutation matrices was run and gave the expected colour.
- [x] ADR-053, ADR-042, `plugins/soleur/AGENTS.md`, the launch skill and the expense notes are updated.
- [x] CPO sign-off dated after the comparison is in Domain Review.
- [x] The PR body says `Closes #14551` and `Closes #9250`, and names #12589 as related.

<!-- no-test-scenarios: every criterion is a unit test or a command that the criterion names -->

## Domain Review

**Domains relevant:** Engineering, Product, Legal, Finance

### Engineering

**Status:** reviewed
**Assessment:** CTO ruled P1 to P19 on 2026-12-28. The main changes: larger reservations for chat runs, a resume task with prompt recording off, and one pin-independent effort key per leader module.

### Product

**Status:** reviewed. CPO signed off with conditions, 2026-12-28; all five are in this plan
**Assessment:** both outcomes are acceptable: `pass` moves a surface on evidence, `hold` leaves founders where they are. Conditions: honest cost wording, a cost comparison with a 25% line, leader baseline and `max_tokens` rules, visible chat refusals, and a rollback trigger, owner and 72-hour watch. The CTO later changed the count, the window and the handling of capped turns (P16); the CPO sees that difference at the second sign-off.

The second sign-off must see the results file, the committed ledger, the cost comparison, the leader effort with its `max_tokens` count, evidence of what a founder sees on a refused and a cut chat turn, and for a held surface its entry, issue and test. The CPO will not waive a "not measured" surface.

**Second sign-off: yes, CPO, 2026-12-28, after the comparison.** Both surfaces move to 5.6. The CPO accepted the leader's 44% higher cost for this measured result, approved both chat texts as written, and accepted P16 in place of the 72-hour watch. Conditions before merge: the acceptance is recorded, #14847 (leader runs never get the diff or the log) is filed, and no request builder, prompt or tool changes after the measured commit. After merge: arm #14844 on merge day and confirm its first scheduled run, and fix #14847 before pull request review is promoted to founders.

### Legal

**Status:** reviewed (by the planner, no CLO ruling needed)
**Assessment:** GDPR triggers are the single-user threshold and model calls on user data. The processor, purposes, data categories and published 30-day retention do not change. The comparison sends made-up inputs only, so no new processing activity starts.

### Finance

**Status:** reviewed (by the planner)
**Assessment:** list prices do not change. Sonnet 5.6 may use about 10% more per task. The comparison is a one-off of at most $15.30 on the CI workspace, approved in #14563; the actual figure goes into `expenses.md`.

## Risks

- **The comparison samples little.** One run per task finds breakage, not rare refusals. After the deploy, the follow-through probe counts them for leader runs and chat.
- **`high` effort and 4,096 tokens.** Thinking shares the limit, and a cut turn ends a run the founder has paid for. Production sends no diff or log today, so its inputs are short; the stress case shows how much room is left.
- **CI account.** It cannot show whether prompt recording is on for founder accounts. Chat task 2 covers the case where it is off.
- **Ledger precedent.** `probe-budget.ts` caps one process in memory. A ledger that survives restarts has no precedent here, so review Guard 2 closely.
- **Main moves during the PR.** Re-run `git grep` for 5.5 ids after every sync with main.
