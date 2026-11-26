# Testing Mastra agents

Written for Soleur from the embedded docs and type definitions of `@mastra/core` 1.86.0,
`@mastra/evals` 1.10.12 and `ai` 7.0.183 (2026-11-26). Mastra's packages are Apache-2.0. Names
and options below were checked in those versions; re-check them in the installed docs
([docs-lookup.md](./docs-lookup.md)) when the project uses other versions.

## The shape of a good suite

| Layer | What it proves | Needs a model key? |
| --- | --- | --- |
| Unit tests of tools and workflow steps | Plain functions behave | No |
| Agent evals with a mock model, mocked tools and Quick Check gates | The agent wiring, tool choice, tool order and output handling | No |
| Agent evals with the real model and LLM-judged scorers | Answer quality, faithfulness, tone | Yes, opt-in suite |
| Datasets and experiments | Quality across many cases, compared between versions | Depends on the scorers |

Run the first two layers on every change and in CI. Keep the third in a separate Vitest project
or file pattern that runs only when its API key is present. Never commit API keys and never add
them to `.env.example` values.

## runEvals inside Vitest

`runEvals` (from `@mastra/core/evals`) runs each data item through a target agent or workflow and
scores it. `@mastra/evals/vitest` wraps it for Vitest (versions 3, 4 or 5).

```typescript
// vitest.config.ts
import { defineConfig } from 'vitest/config'
import { MastraEvalsReporter } from '@mastra/evals/vitest'

export default defineConfig({
  test: {
    reporters: ['default', new MastraEvalsReporter()],
    setupFiles: ['@mastra/evals/vitest/setup'],
  },
})
```

The setup file registers the matchers; `registerEvalMatchers()` from `@mastra/evals/vitest` does
the same inside your own setup file.

```typescript
import { test } from 'vitest'
import { expectEvals } from '@mastra/evals/vitest'
import { checks } from '@mastra/evals/checks'
import { mastra } from '../src/mastra'

test('weather agent calls its tool and names the city', { timeout: 60_000 }, async () => {
  await expectEvals({
    target: mastra.getAgent('weatherAgent'),
    data: [{ input: "What's the weather in London?" }],
    gates: [checks.calledTool('weatherTool'), checks.noToolErrors(), checks.includes('London')],
  }).toPass()
})
```

- `expectEvals({...}).toPass(rate?)` takes the same options as `runEvals`. With no argument every
  item must pass every gate; `toPass(0.8)` needs 80% of items. Always `await` it.
- `expectEval` is the one-item form; pair it with `test.for([...])` for one test per case.
- With `runEvals` directly, use the matchers `toHaveVerdict('passed' | 'scored' | 'failed')`,
  `toPassGates()`, `toPassThresholds()`, `toHaveScoreAbove(scorerId, min)` and
  `toHaveScoreBelow(scorerId, max)`.
- Resolve the target with `mastra.getAgent()` / `mastra.getWorkflow()`, not a direct import: a
  directly imported agent has no instance, so registry lookups, score storage and trace-based
  trajectory scoring fail.
- Give each eval test a `timeout` (or set `testTimeout`); real-model evals take seconds. Vitest
  file parallelism multiplies `runEvals`' own `concurrency`; lower one of them on rate limits.

## Keyless runs: mock the model and the tools

An agent's `model` accepts an AI SDK model instance as well as a `provider/model` string
(`MastraModelConfig` in `@mastra/core/dist/llm/model/shared.types.d.ts`). For CI without keys,
give the agent under test a mock from the `ai` package's test entry point:

```typescript
import { MockLanguageModelV3 } from 'ai/test'
```

`ai/test` exports `MockLanguageModelV3` and `MockLanguageModelV4`, whose constructor takes
`doGenerate` and `doStream` (a function, a single result, or an array of results returned in
turn) plus `simulateReadableStream` for streamed parts. The result shape follows the model
specification version, so copy it from `node_modules/ai/dist/test/index.d.ts` and the spec types
it imports rather than from memory. Inject the model through the agent's construction (for
example a factory that takes the model) so production code keeps its real model id.

For tools with side effects, stub the tool in the test, or use dataset items with `toolMocks`
(below) so the run never calls the real service.

## Quick Checks: deterministic checks on text and tool use

`checks` from `@mastra/evals/checks` are scorers that need no judge model and return 1 or 0
(`similarity` returns 0 to 1 unless given a `threshold`).

| Text | Tool use |
| --- | --- |
| `checks.includes(str, { ignoreCase? })` | `checks.calledTool(name, { times? })` |
| `checks.excludes(str, { ignoreCase? })` | `checks.didNotCall(name)` |
| `checks.equals(str, { ignoreCase? })` (case-insensitive by default) | `checks.toolOrder([...names])` |
| `checks.matches(regex, { exact? })` | `checks.maxToolCalls(n)` |
| `checks.similarity(str, { threshold? })` | `checks.usedNoTools()`, `checks.noToolErrors()` |

Each check has a fixed id (`check-includes`, `check-called-tool`, ...); register a check on the
`Mastra` instance with storage if its scores should be persisted. In multi-turn evals checks see
the whole conversation; use per-turn scorers when one turn must satisfy a check.

## Gates, thresholds and verdicts: hard pass or fail

```typescript
const result = await runEvals({
  target: mastra.getAgent('weatherAgent'),
  data: [{ input: 'What is the weather in Brooklyn?' }],
  gates: [checks.calledTool('get_weather'), checks.noToolErrors()],
  scorers: [
    { scorer: faithfulnessScorer, threshold: 0.7 },        // minimum
    { scorer: hallucinationScorer, threshold: { max: 0.3 } }, // maximum
    checks.includes('Brooklyn'),                            // tracked only
  ],
})
```

- A gate must average 1.0 across the items it could score; a gate that throws counts as 0.
- A threshold is a number (minimum) or `{ min?, max? }`, compared with the scorer's average.
- `result.verdict` is `failed` (a gate missed), `scored` (gates passed, a threshold missed) or
  `passed`. It is absent when no gates or thresholds were given. Details are in
  `result.gateResults` and `result.thresholdResults`; averages in `result.scores`.
- `scorers` may be omitted when there is at least one gate (a gate-only CI run). A run with neither
  throws.
- Outside Vitest matchers, fail the process yourself on `verdict === 'failed'`.

## Built-in and custom scorers

Built-in scorers come from `@mastra/evals/scorers/prebuilt` as `create...Scorer` factories (for
example `createFaithfulnessScorer({ model })`). Most take a judge `model` and therefore a key; a few
are computed in code. List them from the installed `docs-evals-built-in-scorers.md`.

Custom scorers are built with `createScorer` (from `@mastra/core/evals`): a pipeline of
`preprocess`, `analyze`, `generateScore` and `generateReason` steps, where each step is either a
function (deterministic) or a prompt object run by a `judge` model. Quick Checks are themselves
`createScorer` instances that use only `preprocess` and `generateScore`. Return `notScorable()`
from a scorer when an item has no evidence, so it is left out of averages and verdicts.

## Trajectory scorers: did the agent take the expected steps

Give data items an `expectedTrajectory` and score it with a trajectory scorer. For workflows, pass
`scorers` as an object so step trajectories are scored separately:

```typescript
const result = await runEvals({
  target: mastra.getWorkflow('weatherWorkflow'),
  data: [{
    input: { city: 'London' },
    expectedTrajectory: {
      steps: [
        { stepType: 'workflow_step', name: 'fetch-weather' },
        { stepType: 'workflow_step', name: 'plan-activities' },
      ],
    },
  }],
  scorers: { trajectory: [mastra.getScorer('trajectoryAccuracyScorer')] },
})
expect(result).toHaveScoreAbove('trajectory.code-trajectory-accuracy-scorer', 0.9)
```

Nested scores use dot paths (`trajectory.<scorer id>`, `steps.<step id>.<scorer id>`). For a
cheap order check on agent tool calls, `checks.toolOrder([...])` is often enough.

## Datasets and experiments

`mastra.datasets.create({ name, description })` returns a stored dataset; add cases with
`dataset.addItem({...})` / `dataset.addItems({ items })` and run them with
`dataset.startExperiment({...})`, either against a registered target (`targetType`, `targetId`) or
an inline `task` function, with `scorers`. Datasets and results are versioned in the `Mastra`
instance's storage, so use a local store (for example LibSQL with a file URL) for local runs.

Items can carry `toolMocks` (`{ toolName, args, output }`) so side-effecting tools return the
declared output instead of running (agent targets only). Set `unmockedToolPolicy: 'deny'` on the
experiment to fail any tool call without a mock (`TOOL_MOCK_NOT_DECLARED`).

## Evals for agents with memory

A thread-scoped memory agent (including observational memory) needs a thread at run time, or the
eval fails with `ObservationalMemory (scope: 'thread') requires a threadId`.

- **One shared conversation:** create the thread first
  (`(await agent.getMemory())!.createThread({ threadId, resourceId })`), then pass
  `targetOptions: { memory: { thread, resource } }` to `runEvals`. `targetOptions` applies to every
  item in the call.
- **One thread per item:** call `runEvals` once per item, each with its own new thread, and average
  the scores yourself.
- **Stored datasets:** `dataset.startExperiment` with a registered memory agent creates a fresh
  thread per item; to choose threads explicitly, use an inline `task` that reads `threadId` and
  `resourceId` from each item's `metadata` and calls `agent.generate(input, { memory: { thread,
  resource } })`.

Pre-seeding `RequestContext` with memory is not a supported way to drive memory into an agent.

## Live scoring

Agents accept `scorers: { <name>: { scorer, sampling: { type: 'ratio', rate } } }` to score a
sample of production runs. Scores go to the `Mastra` instance's storage; sending them to Mastra
Platform needs the Platform exporter, which the privacy rules in the skill leave off unless the
user asks.
