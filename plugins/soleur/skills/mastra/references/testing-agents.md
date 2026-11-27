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
them to `.env.example` values. Those real-model runs send eval inputs to the model provider; say so
in the suite's description.

`@mastra/core` sends feature-usage telemetry from the process that imports it unless
`MASTRA_TELEMETRY_DISABLED` is `1`, `true` or `yes`, so set it for the test process (below).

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
    env: { MASTRA_TELEMETRY_DISABLED: '1' },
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


## Built-in scorers

Import the factories from `@mastra/evals/scorers/prebuilt`.

| Needs a judge `model` (and its key) | Computed in code (no model) |
| --- | --- |
| `createAnswerRelevancyScorer`, `createAnswerSimilarityScorer`, `createFaithfulnessScorer`, `createHallucinationScorer`, `createBiasScorer`, `createToxicityScorer`, `createPromptAlignmentScorerLLM`, `createSummarizationScorer`, `createRubricScorer` (`criteria`), `createContextRelevanceScorerLLM`, `createContextPrecisionScorer`, `createContextRecallScorer`, `createNoiseSensitivityScorerLLM`, `createToolCallAccuracyScorerLLM` (`availableTools`), `createTrajectoryAccuracyScorerLLM`, `createMultiTurnJudgeScorer` (`criterion`) | `createCompletenessScorer`, `createContentSimilarityScorer`, `createTextualDifferenceScorer`, `createKeywordCoverageScorer`, `createToneScorer`, `createToolCallAccuracyScorerCode` (`expectedTool`, `strictMode?`, `expectedToolOrder?`), `createTrajectoryAccuracyScorerCode`, `createTrajectoryScorerCode` |

Register scorers on the `Mastra` instance (`scorers: { ... }`) when their results should be stored
and when tests fetch them with `mastra.getScorer('<key>')`.

## Custom scorers

```typescript
import { createScorer, notScorable } from '@mastra/core/evals'
import { getAssistantMessageFromRunOutput } from '@mastra/evals/scorers/utils'

export const mentionsCityScorer = createScorer({
  id: 'mentions-city',
  description: 'Answer names the city the user asked about',
  type: 'agent',
})
  .preprocess(({ run }) => ({
    city: run.groundTruth?.city,
    text: getAssistantMessageFromRunOutput(run.output) ?? '',
  }))
  .generateScore(({ results }) => {
    const { city, text } = results.preprocessStepResult
    if (!city) return notScorable('no expected city')
    return text.includes(city) ? 1 : 0
  })
```

- Steps: `preprocess` and `analyze` (optional), `generateScore` (required), `generateReason`
  (optional). A step given as a function is deterministic; a step given as a prompt object
  (`{ description, createPrompt, outputSchema? }`) runs the scorer's `judge` (`{ model,
  instructions }`) and therefore needs a key. In `generateScore` the judge returns the score, so do
  not set `outputSchema` there.
- `type: 'agent'` types `run.input`/`run.output` as an agent run; `type: 'trajectory'` scores a
  trajectory.
- Return `notScorable(reason)` when an item has no evidence: it is left out of averages, gates and
  thresholds.
- `filterRun({ partTypes?, toolNames?, ... })` builds a `prepareRun` that trims what the scorer sees.
- `createClassifierScorer` turns a configured `Classifier` (`@mastra/core/classifier`) and a
  question into a scorer.
- Later steps read earlier ones through `results.preprocessStepResult` and
  `results.analyzeStepResult`. With `type: 'agent'`, `run.output` is a list of messages; read the
  answer text with `getAssistantMessageFromRunOutput(run.output)`.

**Unit-test a scorer without a model.** `@mastra/evals/scorers/utils` builds synthetic runs:

```typescript
import { createAgentTestRun, createTestMessage } from '@mastra/evals/scorers/utils'

const testRun = createAgentTestRun({
  inputMessages: [createTestMessage({ content: 'Weather in Paris?', role: 'user' })],
  output: [createTestMessage({ content: 'Paris: 18°C and sunny.', role: 'assistant' })],
})
const result = await mentionsCityScorer.run({ ...testRun, groundTruth: { city: 'Paris' } })
// result.score === 1 (or result.notScorable when the scorer opted out)
```

`createToolInvocation`, `createTrajectoryTestRun`, `extractToolCalls`, `extractToolResults` and
`compareTrajectories` from the same module cover tool calls and trajectories.

## Trajectory scorers: did the agent take the expected steps

Give a data item an `expectedTrajectory` and score it with a trajectory scorer. Agents and workflows
both take a categorized `scorers` object with a `trajectory` list.

```typescript
import { createTrajectoryScorerCode } from '@mastra/evals/scorers/prebuilt'

const result = await runEvals({
  target: mastra.getAgent('weatherAgent'),
  data: [{
    input: 'Weather in Oslo, then a packing list',
    expectedTrajectory: {
      steps: [
        { stepType: 'tool_call', name: 'get_weather' },
        { stepType: 'tool_call', name: 'packing_list' },
      ],
      ordering: 'strict',
      blacklistedTools: ['delete_user'],
      maxRetriesPerTool: 1,
    },
  }],
  scorers: { trajectory: [createTrajectoryScorerCode()] },
})
```

- `expectedTrajectory` fields: `steps` (each `{ stepType?, name }`; step types include `tool_call`,
  `mcp_tool_call`, `model_generation`, `agent_run`, `workflow_step` and other workflow kinds),
  `ordering` (`strict`, `relaxed` (default) or `unordered`), `allowRepeatedSteps`, `maxSteps`,
  `maxTotalTokens`, `maxTotalDurationMs`, `noRedundantCalls`, `blacklistedTools`,
  `blacklistedSequences`, `maxRetriesPerTool`.
- `createTrajectoryAccuracyScorerCode({ expectedTrajectory?, comparisonOptions? })` scores step
  match only; `createTrajectoryScorerCode({ defaults?, weights? })` combines accuracy, efficiency,
  blacklist and tool-failure checks (a blacklist hit forces 0). Both are code, no model.
  `createTrajectoryAccuracyScorerLLM` is the judge-model variant.
- For workflows use step names with `stepType: 'workflow_step'`; nested scores are addressed with
  dot paths in matchers, for example `trajectory.<scorer id>` or `steps.<step id>.<scorer id>`.
- Trace-based trajectories need the target resolved from the `Mastra` instance.
- For a quick order check `checks.toolOrder([...])` is often enough.

## Multi-turn conversations

An agent data item may carry `inputs: [...]` (each sent in turn on one thread) or
`turns: [{ input, gates?, scorers? }]` (per-turn checks) instead of `input`. Quick Checks see the
whole conversation; the prebuilt LLM scorers see only the last assistant message.
`createMultiTurnJudgeScorer({ model, criterion })` judges the whole conversation (needs a key).
Cross-turn recall needs memory storage on the agent; see the memory section.

## Datasets and experiments

Datasets need storage on the `Mastra` instance (the docs use `LibSQLStore` from `@mastra/libsql`
with a local `file:` URL). Datasets, items and experiment results are versioned there.

```typescript
const dataset = await mastra.datasets.create({ name: 'weather-cases', description: 'Core questions' })
await dataset.addItems({
  items: [
    {
      input: 'What is the weather in Seattle?',
      groundTruth: { city: 'Seattle' },
      toolMocks: [{ toolName: 'getWeather', args: { city: 'Seattle' }, output: { temperature: 60 } }],
    },
  ],
})
const summary = await dataset.startExperiment({
  targetType: 'agent',
  targetId: 'weather-agent',
  scorers: [mentionsCityScorer],
  unmockedToolPolicy: 'deny',
})
```

- Items: `input` (required), `groundTruth`, `expectedTrajectory`, `toolMocks`,
  `unmockedToolPolicy`, `scorerIds`, `requestContext`, `metadata`, `externalId`.
- `startExperiment` options include `targetType` (`agent`, `workflow`, `scorer`) with `targetId`, or
  an inline `task`; `scorers`; `maxConcurrency` (default 5); `itemTimeout`; `maxRetries`;
  `persistence`; lifecycle hooks `beforeAll`/`beforeEach`/`afterEach`/`afterAll`; `onEvent`.
  `startExperimentAsync` returns before the run finishes.
- `summary` has `experimentId`, `status`, `totalItems`, `succeededCount`, `failedCount`,
  `skippedCount` and per-item `results` with `scores`.
- Compare runs with `mastra.datasets.compareExperiments({ experimentIds, baselineId? })` (2 to 10
  ids) and page results with `dataset.listExperimentResults({ experimentId })`.
- Tool mocks work for agent targets only. With `unmockedToolPolicy: 'deny'` a tool call without a
  mock fails with `TOOL_MOCK_NOT_DECLARED` before the tool runs.
- An experiment runs the target's real model unless the agent was given a mock model; budget for it.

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

Agents accept `scorers: { <name>: { scorer, sampling?, filter? } }`, where `sampling` is
`{ type: 'none' }` or `{ type: 'ratio', rate }` (deterministic per trace). Scores are written to the
`Mastra` instance's storage. Sending them, or traces, to Mastra Platform needs the Platform
exporter, which the skill's privacy rules leave off unless the user asks for it.
