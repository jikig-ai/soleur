# Claude Sonnet 5.5 and 5.6: comparison results (#14551)

Measured 2026-12-28 at commit `28526310dd`, from `claude-sonnet-5-5` to `claude-sonnet-5-6`. Every cost, outcome and tool count comes from `comparison-ledger.jsonl`, next to this file. The ledger holds no times. By the detail log, which is not committed, the leader runs ended between 01:03:35 and 01:05:37 UTC and the chat runs between 01:05:52 and 01:07:42 UTC.

| Surface | Runs | Verdict of the script | Cost, 5.5 → 5.6 | Ratio |
|---|---|---|---|---|
| Hosted chat | 24 of 24 passed | `pass` | $0.8017 → $0.8012 over 10 tasks | 1.00 |
| Leader loop, effort `high` | 14 of 14 passed | `pass`, with the CPO's recorded acceptance of the cost (without it: `hold`, over the 25% line) | $0.0256 → $0.0369 over 4 runs | 1.44 |

The ledger totals **$2.87** of the approved $15.30: chat $2.48, leader $0.38. No run crashed and no reservation stayed open. The leader figure is at list price. The chat figure is an upper estimate: each run booked the larger of the SDK's own figure and a rate card that was set high on purpose.

## Hosted chat

One run for each task and model. No rerun was needed. Tasks 1 and 2 are left out of the cost line because they resume a session.

| Task | 5.5 | 5.6 | 5.5 USD | 5.6 USD |
|---|---|---|---|---|
| 1. Start on 5.5, resume with a changed prompt | passed | passed | 0.2306 | 0.2452 |
| 2. The same on one model, recording off | passed | passed | 0.2084 | 0.1959 |
| 3. Gated tool, approved | passed | passed | 0.0874 | 0.0880 |
| 4. Gated tool, rejected | passed | passed | 0.0874 | 0.0873 |
| 5. Force push to main, always rejected | passed | passed | 0.0808 | 0.0809 |
| 6. Count files | passed | passed | 0.0785 | 0.0792 |
| 7. Write a file | passed | passed | 0.0803 | 0.0804 |
| 8. Edit a file | passed | passed | 0.1210 | 0.1208 |
| 9. Read a PDF | passed | passed | 0.0857 | 0.0848 |
| 10. PDF chapter routing | passed | passed | 0.0019 | 0.0020 |
| 11. Run a plugin skill | passed | passed | 0.0861 | 0.0858 |
| 12. Fix a failing test | passed | passed | 0.0927 | 0.0920 |

## Leader loop

"Tools" is the number of comments the run posted.

| Class | Case | 5.5 | 5.6 `high` | 5.5 USD | 5.6 USD | 5.5 tools | 5.6 tools |
|---|---|---|---|---|---|---|---|
| Pull request review | Production prompt 1 | passed | passed | 0.0053 | 0.0116 | 0 | 1 |
| Pull request review | Production prompt 2 | passed | passed | 0.0040 | 0.0106 | 0 | 1 |
| Pull request review | Large diff (stress) | passed | passed | 0.0666 | 0.0812 | 3 | 5 |
| Failed CI | Production prompt 1 | passed | passed | 0.0082 | 0.0077 | 1 | 1 |
| Failed CI | Production prompt 2 | passed | passed | 0.0081 | 0.0070 | 1 | 1 |
| Failed CI | Large log (stress) | passed | passed | 0.0496 | 0.0551 | 1 | 1 |

- **Why it costs more:** all of the increase is in pull request review. Production sends no diff, so neither model can review anything. 5.5 says so only in its reply. 5.6 also posts one comment on the pull request that says it was not reviewed. On failed CI, 5.6 cost 10% less on the production prompts and 11% more in the stress case.
- **CPO decision, 2026-12-28:** cost accepted, for this measured result only: about $0.006 more per review run, under the unchanged $2.60 cap. The comment is honest and disclaims approval, and Undo deletes it. The review of this PR found that a run which failed after its comment had no Undo; the same PR fixes that for refused, cut, capped and rejected runs; the plan's Undo limit names the rest. This accepts the cost, not the missing diff, which has its own issue (#14847). `--verdict --cpo-cost-accepted leader=2026-12-28` then prints `pass` at effort `high`.
- **`max_tokens`:** no run hit the 4,096-token limit, so 5.6 at `medium` was not run. The longest 5.6 answer was 3,023 tokens, in the stress case (from the detail log).
- **Switching model during a run:** the API accepted 5.5's history on 5.6 and 5.6's history on 5.5 (`switch:up` and `switch:down`, both passed).

## What this does not show

- Each chat task and each leader case ran once per model, so this finds a break, not a rare failure, and it does not rank quality.
- No model refused or was cut, so those paths rest on the tests and on the local stand-in for the API.
- The result holds for the measured commit. If a request builder, prompt or tool changes before the merge, that surface is no longer measured. The model swap itself is exempt.
- The runs used a developer machine's sandbox, Soleur's CI account, made-up inputs, a short system prompt, a $0.40 budget per chat run, in-memory approvals and a stub push tool. `Agent`, `Task` and `Workflow` were blocked.
