# Equivalence sweep record — #13917 (Half B), CTO ruling G7

Tool: [`equivalence-sweep.ts`](./equivalence-sweep.ts) (code, not frozen data). Per run it:

1. materialises the parity suite and `plugins/soleur/test/lib/` at `--base` and at the working tree under `.sweep-tmp/` (deleted after the run), with `REPO_ROOT` pinned to the real tree;
2. **call capture**: runs an instrumented copy of the BASE suite under `bun test` (all rows must pass) in which each named reader records every distinct argument tuple it receives (its declared parameters only);
3. **real inputs**: every `git ls-files apps/web-platform/infra/ | grep -E '\.tf$'` file and every `.github/workflows/*.yml`, in the shape each reader takes; it refuses to run below 91 / 114 files;
4. **replay**: each tuple goes to the old reader (base) and the new one (working tree); the return value, a thrown message and any in-place argument mutation are compared.

The capture and the replay run as two invocations (`--capture-only`, then `--use-captures`) so each stays inside one foreground command; the combined default does both.

Measured before slice 1 (HEAD `f536b7b904`): 91 `.tf` files, 114 workflow `.yml` files, 82 `stripComments` sites, 549 `test(` declarations (`TEST_FLOOR = 549`). All four match the plan.

## Slice 1 — pure move of the lexer core to `plugins/soleur/test/lib/hcl-text.ts`

Invocation (base = the commit before the slice):

```text
bun equivalence-sweep.ts --base f536b7b904 --capture-only --reader hclLexText --reader hclBlankText --reader hclExprText \
  --reader stripComments --reader stripCommentsKeepHeredoc --reader stripCommentsBlankHeredoc --reader stripLineComment \
  --reader heredocOpen --reader hclLine --reader heredocAware
bun equivalence-sweep.ts --base f536b7b904 --use-captures <same readers>
```

Capture: instrumented base suite, 595 pass / 0 fail.

| Reader | Captured tuples | Real-input tuples | Differing |
|---|---:|---:|---:|
| hclLexText | 372 | 205 | 0 |
| hclBlankText | 124 | 205 | 0 |
| hclExprText | 369 | 205 | 0 |
| stripComments | 1703 | 205 | 0 |
| stripCommentsKeepHeredoc | 120 | 205 | 0 |
| stripCommentsBlankHeredoc | 122 | 205 | 0 |
| stripLineComment | 349662 | 92525 (every line) | 0 |
| heredocOpen | 3255 | 92525 (every line) | 0 |
| hclLine | 362465 | 185050 (every line, per-line and text mode) | 0 |
| heredocAware | 242 | 410 (each text, both modes) | 0 |

Result: **0 differences** (inputs: tf=91, yml=114). `memoText` is exercised through every memoised reader above. Self-pins: the suite reads its own source only for the `test(` count, the skip/only scan and `stripDispatchJobs`'s body; none anchors on moved text, so no pin needed re-anchoring. Suite: 595 pass, 0 fail; `TEST_FLOOR` unchanged (549).

## Slice 2 — rename the 82 `stripComments` sites

Each site was classified by the text it reads. HCL callers call `stripHclComments`; YAML, shell and mixed callers call `stripYamlViaHclRules`, whose body and memo are the same as `stripHclComments` (ruling G3), so no verdict can move.

| Kind | Sites | New name | What they read |
|---|---:|---|---|
| HCL | 36 (35 calls + the bare `Object.values(tfLive).map(…)` reference in the bridge describe) | `stripHclComments` | `.tf` files (`listInfraTfFiles`, `INFRA_DIR`, the `walk` over infra/, `hcloudServerWebBody`, `luksAttachmentKey`, `orderingProblems`, `heartbeatWindows`), and synthetic HCL fixtures |
| YAML | 41 | `stripYamlViaHclRules` | workflow files, `extractJobBlock` / `extractStep` / `extractStepById` output, and the workflow-text extractors (`terraformDataTargets`, `countTargets`, `extractAllTargets`, `extractTargetsWithKeys`, `extractReplaceAddrs`, `extractEscapedQuotedTargets`, `extractEscapedQuotedReplaceAddrs`, `interlockStepProblems`) |
| shell | 4 | `stripYamlViaHclRules` | the repo script a workflow calls (`isScriptPlanner`'s `readScript`), the reach-scan instrument rows' `terraform apply \` command strings (2), the store step's `run:` text |
| mixed | 1 | `stripYamlViaHclRules` | `otherFlagWriters` (yml, sh, ts, mjs, py, tf, tmpl files) |
| **Total** | **82** | | |

After the rename: `stripHclComments(` 35 + `.map(stripHclComments)` 1 = 36; `stripYamlViaHclRules(` 46; `\bstripComments\b` in the suite: none (the three stale comment mentions are reworded). The lexer module's own doc comments name `stripHclComments`.

Invocation (base = slice 1, `6a18b5b24f`):

```text
bun equivalence-sweep.ts --base 6a18b5b24f --capture-only --reader stripComments
bun equivalence-sweep.ts --base 6a18b5b24f --use-captures --reader 'stripComments=stripHclComments|stripYamlViaHclRules'
```

| Old reader -> new reader | Captured | Real | Differing |
|---|---:|---:|---:|
| stripComments -> stripHclComments | 1704 | 205 | 0 |
| stripComments -> stripYamlViaHclRules | 1704 | 205 | 0 |

Result: **0 differences** (inputs: tf=91, yml=114). Capture run 595 pass / 0 fail. Suite 595 pass, 0 fail; `TEST_FLOOR` unchanged (549).
