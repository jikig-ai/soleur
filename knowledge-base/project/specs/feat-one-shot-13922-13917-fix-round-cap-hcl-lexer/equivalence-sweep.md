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

## Slice 3 — `hclBlockEnd`, routed through `extractTerraformDataResources` and `tfResourceBody`

RED first: the six Guard 4 rows with a throwing `hclBlockEnd` stub: G4-3 (both callers call `hclBlockEnd(`, no inline loop) and G4-5 (the reader's own contract) failed; G4-1, G4-2, G4-4 and G4-H1 passed, as the plan expects (both loops already counted on blank text). GREEN after the reader and the routing.

Invocation (base = slice 2, `185210fb97`):

```text
bun equivalence-sweep.ts --base 185210fb97 --capture-only --reader extractTerraformDataResources --reader tfResourceBody
bun equivalence-sweep.ts --base 185210fb97 --use-captures --reader extractTerraformDataResources --reader tfResourceBody
```

| Reader | Captured | Real | Differing |
|---|---:|---:|---:|
| extractTerraformDataResources | 123 | 182 (each `.tf`, through both strippers) | 0 |
| tfResourceBody | 6208 | 1980 (every declared address per file, with and without `raw`, plus the 68 top-level files together) | 0 |

Result: **0 differences** (inputs: tf=91, yml=114). Capture run 595 pass / 0 fail. Suite 601 pass, 0 fail; `TEST_FLOOR` 549 -> 555 (+6 declarations).

Sweep tool change in this slice: replay reads captures lazily and does not clone or re-serialise an argument tuple over 256K characters (the 6208 `tfResourceBody` tuples are 2.9 GB of JSON; the first replay hit the 600 s timeout). None of the readers mutates a text or a text array; small tuples (such as `hclLine`'s `st`) are still compared after the call.

### Revert checks (slice 3)

Each on a pristine copy of the suite and `lib/` under `.revert-tmp/` (deleted after), running the Guard 4 describe:

| Change applied to the copy | Rows that went RED |
|---|---|
| `tfResourceBody` keeps its own inline brace loop (the revert of its routing; Guard 4 row 3) | G4-3 |
| Mutation 1: both callers pass the raw text to `hclBlockEnd` (braces counted on raw text) | G4-1, G4-H1 |
| Mutation 2: `hclBlockEnd` returns the last index scanned instead of -1 | G4-2, G4-5 |
| Mutation 4: `hclBlockEnd` stops at the first `}` at any depth | G4-2, G4-4, G4-5 |
| Mutation 5: `hclBlockEnd` counts when `blank[open]` is not `{` | G4-5 |

Every mutation turned at least one row RED; the working tree was never edited for these checks.

## Slice 4 — `shellLogicalLines`, routed through `g2Code`

RED first: row SL-1 (`g2Code` of `terraform plan \` + `# note` + `-target=hcloud_volume.x` must not read the target as part of the plan line; plus `shellLogicalLines` itself) failed on the old `g2Code`, which drops comment lines before joining. GREEN after `function shellLogicalLines` (hoisted, next to `logicalRunLines`) and the routing.

Invocation (base = slice 3, `0dc2361023`; `--ws` also counts what differs after blank runs are collapsed and the old-only / new-only lines of each such text):

```text
bun equivalence-sweep.ts --base 0dc2361023 --capture-only --reader g2Code --reader g2Census --reader g2Verdict --reader g2MissingJobs --reader g2ScriptHits
bun equivalence-sweep.ts --base 0dc2361023 --use-captures --ws <same readers>
```

| Reader | Captured | Real | Differing | After blank normalisation |
|---|---:|---:|---:|---:|
| g2Code (the reader itself) | 1254 | 205 | 708 | 3 |
| g2Census (verdict) | 110 | 1 (all 114 workflows) | 0 | 0 |
| g2Verdict (verdict) | 34 | 1 (all 114 workflows) | 0 | 0 |
| g2MissingJobs (verdict) | 34 | 0 | 0 | 0 |
| g2ScriptHits (verdict) | 766 | 730 (the tracked script population) | 0 | 0 |

Explanation of the `g2Code` differences:

- **705 of 708 are spacing only.** `logicalRunLines` joins a continuation as `<line minus \> ` + the next line with its indentation kept; `joinContinuations` collapsed the backslash, newline and indentation to one space. No line's words change.
- **3 change line structure**, all captured inputs that are suite-built mutants, not live text (the same per-job comparison over the live `apply-web-platform-infra.yml` jobs, and all 205 real files, shows no structural difference). Each is a job block (`apply`, `inngest_host`, `inngest_host_replace`) in which a G2 row put a `#` comment line inside the `terraform plan` continuation. In bash order the plan ends at the comment, so the `-target` lines after it become their own logical lines (`-target random_password.inngest_redis_luks`, `-target "hcloud_volume.inngest_redis_luks"`, `-target hcloud_volume_attachment.inngest_redis_luks …`). That is the intended change (the plan's own RED row). The G2 census grades a verb and an address appearing together in a job, not a position on the plan line, so the job still reads the same `-target` addresses.
- **Verdicts: 0 differences** in every G2 verdict reader over every captured call and all real inputs, as ruling G4 expected.

Capture run 601 pass / 0 fail. Suite 602 pass, 0 fail; `TEST_FLOOR` 555 -> 556 (+1).

### Revert check (slice 4)

On a pristine copy: `g2Code` restored to `joinContinuations(stripShellLineComments(…))` -> SL-1 RED (0 pass, 1 fail).

## Slice 6 — whole `connection` and `lifecycle` blocks on blank text (`isSshProvisioned`, the bridge `prevent_destroy` check)

RED first: G5-1 (a `"${x["}"]}"` host ahead of `type = "ssh"`), G5-2 (a `labels["}"]` string ahead of `prevent_destroy` in the live `hcloud_volume.workspaces_luks` lifecycle, through `bridgeApplyViolations`), G5-H1 (a nested `precondition {}` ahead of it) and G5-H2 (a commented-out `# type = "ssh"` passed as raw text) failed on the `[^}]*` regexes; G5-4 and G5-5 passed on the old code (they pin mutations 4 and 5 of the new reader). GREEN after `someHclBlock` (every `<keyword> {` match on `hclBlankText(body)`, each ended by `hclBlockEnd`) and the two readers built on it; `type = "ssh"` is matched on the blank text and its value read as `body.slice(q, q + 5) === '"ssh"'` at the offset of its `"`. PARSER ASSUMPTIONS (3) reworded. Guard 5 row 3 (value read from the blank text) is the existing live row `at least 27 SSH-provisioned terraform_data resources are discovered`.

Invocation (base = slice 4, `66a4e21da1`):

```text
bun equivalence-sweep.ts --base 66a4e21da1 --capture-only --reader isSshProvisioned --reader bridgeApplyViolations
bun equivalence-sweep.ts --base 66a4e21da1 --use-captures --reader isSshProvisioned --reader bridgeApplyViolations
```

| Reader | Captured | Real | Differing |
|---|---:|---:|---:|
| isSshProvisioned | 72 | 36 (every terraform_data body in the 91 files) | 0 |
| bridgeApplyViolations | 179 | 1 (the live workflow, top-level `.tf` texts and refusal script) | 0 |

Result: **0 differences** (inputs: tf=91, yml=114): no live or captured input had a brace in a string inside a `connection` or `lifecycle` block, so the only verdict change is on the new synthetic rows. Capture run 602 pass / 0 fail. Suite 608 pass, 0 fail; `TEST_FLOOR` 556 -> 562 (+6).

### Revert checks (slice 6)

On a pristine copy, running the Guard 5 rows and the live SSH-set row:

| Change applied to the copy | Rows that went RED |
|---|---|
| Mutation 1 (revert): `isSshProvisioned` back to `connection\s*\{[^}]*type\s*=\s*"ssh"` on the raw body | G5-1, G5-H2 |
| Mutation 2 (revert): the bridge check back to `lifecycle\s*\{[^}]*\bprevent_destroy` | G5-2, G5-H1 |
| Mutation 3: the `"ssh"` value read from the blank text | live row (at least 27 SSH-provisioned), G5-1, G5-2, G5-5 |
| Mutation 4: `type =` accepted after the connection block ends | G5-4 |
| Mutation 5: only the first matching block read | G5-5 |

## Slice 7 — a row for the walk's null-body arm

No reader changes, so no sweep (ruling G7 names slices 1-6 and 8). Row NB-1 in the bridge describe: a live bridge target whose header is moved after other text on its line (`locals {} resource "terraform_data" "<name>" {`). The SSH extractor's unanchored header match still reads the resource, so the bridge still targets it, while the walk's line-anchored `tfResourceBody` finds no block: `reach(d): terraform_data.<name> is walked but no resource block for it was found`.

Deviation from the plan's fixture wording ("a `-target` whose resource block is deleted"): deleting the block cannot reach this arm. The target leaves the derived SSH set first and the bridge reports `target not an SSH-provisioned terraform_data` (row M4) without walking it, so the row keeps the block and makes only the walk lose it.

Vacuity check (pristine copy): the arm changed to `if (found === null) { continue; }` -> NB-1 RED (0 pass, 1 fail). Suite 609 pass, 0 fail; `TEST_FLOOR` 562 -> 563 (+1).

## Slice 8 — memo caches bounded by key characters held

RED first: Guard 6 rows M6-1..M6-4 (fresh Map, budget 10, counting `f`) all failed on the 400-entry cap. GREEN after `memoText(cache, text, f, budget = MEMO_BUDGET_CHARS)` with `const MEMO_HELD = new WeakMap<Map<string, unknown>, number>()`: clear-all and reset before an over-budget insert, a single text over the budget computed and returned uncached.

### Cache peaks (instrumented full suite run, pristine copy)

`Map.set` / `Map.clear` of each named cache wrapped on a copy; held = key characters currently in the Map.

| Cache | Old memo (400 entries): peak held | clears | inserts | New memo (15,000,000): peak held | clears | inserts | Distinct key characters in the run |
|---|---:|---:|---:|---:|---:|---:|---:|
| HCL_LEX | 2,948,933 | 2 | 960 | 4,873,636 | 0 | 472 | 4,873,636 |
| STRIP_COMMENTS | **11,795,040** | 6 | 2,582 | 14,995,853 | 3 | 2,178 | 34,252,413 |
| HD_KEEP | 11,485,956 | 0 | 124 | 11,485,956 | 0 | 124 | 11,485,956 |
| HD_BLANK | 11,487,987 | 0 | 135 | 11,487,987 | 0 | 135 | 11,487,987 |
| HCL_UNREADABLE | 4,563,545 | 0 | 125 | 4,563,545 | 0 | 125 | 4,563,545 |

**Deviation from ruling G5's 8,000,000.** The plan sets the budget at 8,000,000 on an estimated working set of about 5.9M characters, and requires the budget to be at least 1.25x the measured peak. The measured peak is 11,795,040 (STRIP_COMMENTS under the old cap; HD_KEEP and HD_BLANK hold about 11.49M with no clear at all), so 8,000,000 fails the plan's own rule (1.25x = 14,743,800). The budget is **15,000,000**, the nearest round value that meets it. Under it, four caches never clear. STRIP_COMMENTS clears 3 times, against 6 under the old cap: it sees 34.25M distinct key characters in a run (every mutant text), more than any budget the rule allows. A memo never changes a result, only whether `f` runs again.

### Sweep

Invocation (base = slice 7, `2c465a702b`):

```text
bun equivalence-sweep.ts --base 2c465a702b --capture-only --reader hclLexText --reader hclBlankText --reader hclExprText --reader stripHclComments \
  --reader stripYamlViaHclRules --reader stripCommentsKeepHeredoc --reader stripCommentsBlankHeredoc --reader hclUnreadable
bun equivalence-sweep.ts --base 2c465a702b --use-captures <same readers>
```

| Reader | Captured | Real | Differing |
|---|---:|---:|---:|
| hclLexText | 125 | 205 | 0 |
| hclBlankText | 224 | 205 | 0 |
| hclExprText | 373 | 205 | 0 |
| stripHclComments | 122 | 205 | 0 |
| stripYamlViaHclRules | 1674 | 205 | 0 |
| stripCommentsKeepHeredoc | 124 | 205 | 0 |
| stripCommentsBlankHeredoc | 135 | 205 | 0 |
| hclUnreadable | 125 | 205 | 0 |

Result: **0 differences** (inputs: tf=91, yml=114). Capture run 609 pass / 0 fail. Suite 613 pass, 0 fail (Guard 6 H1: every verdict unchanged under the budget); `TEST_FLOOR` 563 -> 567 (+4).

### Revert checks (slice 8)

On a pristine copy, running the Guard 6 rows:

| Change applied to the copy | Rows that went RED |
|---|---|
| Mutation 1 (revert): the 400-entry cap restored | M6-1, M6-2, M6-3, M6-4 |
| Mutation 2: a text over the budget is cached | M6-2 |
| Mutation 3: the held count is not reset on clear | M6-3 |
| Mutation 4: value length counted instead of key length | M6-4 |

## Half C (a) — the `word.` heredoc probe, and the `hclText = true` row (Phase 9 item 2)

### Probe: bare heredoc text after a `word.`

On a pristine copy, a probe row in the bridge describe added each heredoc below to `terraform_data.fail2ban_tuning` (`withFail2ban`), declared the mentioned volume, and printed `added(...)`. Over-approximation means the mention counts as a reach (the reached list grows, RED):

| Case | Reached? |
|---|---|
| A: line ends `see web_probes.`, next line `hcloud_volume.pw_a` | yes (RED) |
| B: line ends `see the docs.`, next line `hcloud_volume.pw_b` | yes (RED) |
| C: line ends `rotate web_probes.`, next line `then hcloud_volume.pw_c is rebuilt` | yes (RED) |
| D: same line `see web_probes. hcloud_volume.pw_d` | **no** (GREEN: `[]`) |
| E: control, `hcloud_volume.pw_e` alone | yes (RED) |

The P3 as worded (after a line *ending* in `word.`) does not reproduce: P5r's same-line text read beside the cross-line join already covers it. The same-line variant D does reproduce. Both joins close the blank after the dot, fusing `web_probes. hcloud_volume.pw_d` into `web_probes.hcloud_volume.pw_d`, and the reference regex takes `web_probes.hcloud_volume` (undeclared) and loses the mention. Per the plan, that gets a RED row and then the minimal fix in the walk's join. The walk now also reads the unjoined text beside the two joins. That only adds matches, so it stays fail-closed.

- Row P5s (bridge describe): both the next-line and the same-line shape must grow the reached list. RED first (the same-line half failed with `[]`), GREEN after the fix.
- Sweep (base = slice 8, `ccc745b2cc`): `bridgeApplyViolations`, 183 captured calls + the live input, **0 differences**. No suite fixture or live text had this shape.

### Row HT-1: `hclLexText` passes `hclText = true`

HT-1 lexes `x = "${merge(` / `  a, # see the } note` / `  b)}"` / `y = "z"` with `hclLexText`: the comment is spaced out of the expression text, `b)` after it is still read as expression, and nothing is left open. Vacuity check (pristine copy): `hclLexText`'s call changed to `hclLine(l, st)` -> HT-1 RED, while P5q (the stripper's half, through `heredocAware`) stays green. That confirms HT-1 is the only row on `hclLexText`'s half of the flag.

Suite 615 pass, 0 fail; `TEST_FLOOR` 567 -> 569 (+2).

## Review fix round (2026-12-11)

`stripYamlViaHclRules` now delegates to `stripHclComments` (same lambda, same `STRIP_COMMENTS` memo key), and
`g2Code` is now an alias of `shellLogicalLines` instead of an arrow wrapper. Both are identity rewrites: the reader each
caller receives computes the same function as before, so no input can change a result. The full parity suite re-ran
green (615 pass, 0 fail) on the fix tree.
