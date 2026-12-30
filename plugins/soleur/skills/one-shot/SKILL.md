---
name: one-shot
description: "This skill should be used when running the full autonomous engineering workflow from plan to merged PR."
---

<!-- soleur-cloud-mode:start -->
**Cloud Mode (Devin):** before pipeline work run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cloud-detect.sh"`. If `CLAUDE_PLUGIN_ROOT` is unset (cloud exec shells do not export it), resolve the root by IDENTITY, never by script basename: for `d` in `"$HOME/.local/share/devin/cli/plugins/cache"` and `/opt/.devin/plugins`, skip unless `[ -d "$d" ]`, then `MANIFEST="$(find "$d" -path '*/.claude-plugin/plugin.json' -exec grep -l '"name"[[:space:]]*:[[:space:]]*"soleur"' {} + 2>/dev/null | head -1)"`, `ROOT="${MANIFEST%/.claude-plugin/plugin.json}"` — one resolution, two consumers: `$ROOT/scripts/cloud-detect.sh` and `$ROOT/scripts/precommit-guard.sh`. (Shape check, not authentication: a planted `{"name":"soleur"}` dir passes — ADR-179 A11.) `local` or `not-local:no-devin-env` proceeds normally; any other `not-local:<reason>` applies `<plugin-root>/devin/INSTRUCTIONS.md` §Cloud Mode: emit the `--banner`, fan out sequentially with `Reviewed-Coverage: sequential-fallback` disclosure (never claim an independent review ran), `message_user` ack before any secrets read or production mutation, and run `precommit-guard.sh` before any `git commit` — hooks do not fire in cloud.
<!-- soleur-cloud-mode:end -->

<!-- grok-harness-invoke:start -->
**Grok Build (`plugins/soleur/lib/harness.ts` `invokeSkill()`):** Read this SKILL.md in this process and run it to completion. A one-segment `soleur:<name>` in this document names a SKILL — on Grok Build, Read `plugins/soleur/skills/<name>/SKILL.md` in this process; it is not a nested tool_use. A multi-segment id such as `soleur:<domain>:<name>` names an AGENT: spawn it, never Read it, and on Grok Build spawn_subagent takes the id with its colons replaced by hyphens (`agentIdToGrokSubagentType`). **Claude Code:** Skill tool for a skill (`soleur:<name>`), Task tool with `subagent_type` for an agent. Forbidden is executing a subset, not the Read.
<!-- grok-harness-invoke:end -->

Run these steps in order. Do not do anything else.

<!-- one-shot-anti-bypass-protocol:start -->
## Anti-bypass protocol (load-bearing — especially Grok Build)

You are the **pipeline runner** for this skill. Whether entered via `soleur:go` → `soleur:one-shot` or direct `soleur:one-shot`:

- **FORBIDDEN:** Cherry-picking steps (e.g. 0b worktree + inline implementation + push, then stopping).
- **FORBIDDEN:** Using Write/Edit/Shell on product code **before** Steps 1–2 (plan) complete — unless Step 1 recovered an on-disk plan and Step 3 (`soleur:work`) is next.
- **FORBIDDEN:** Treating a draft PR or pushed branch as done. Deliverable = **merged PR** + `<promise>DONE</promise>` (Step 8).
- **REQUIRED (Grok Build):** Invoke child skills via slash commands — `soleur:plan`, `soleur:deepen-plan`, `soleur:work`, `soleur:review`, `soleur:qa`, `soleur:compound`, `soleur:ship` (ship chains `soleur:postmerge`). Read each child's SKILL.md in this process and run it to completion — do not improvise a subset.
- **REQUIRED before `git push` (Grok Build):** Run `bash plugins/soleur/scripts/grok-pre-push-gate.sh` from repo root — local CI parity (the `affected-tests.sh` gate + fast required checks + `grok-fidelity`) — this includes `infra-validation`'s suites, because in this repo the gate delegates to `test-all.sh --affected` (#8322) and a declared affected edge runs `run-registered-suites.sh` as a nested suite when the diff touches `apps/web-platform/infra/`. Do NOT run that runner concurrently alongside the gate (shared `TMPDIR=/var/tmp` → false RED); read the epilogue and run it separately only if it reports `is NOT covered above`. Abort push on non-zero exit; inspect `EXIT=$rc` explicitly (no `| tail`).
- **Merge → deploy:** YOU poll merge/release/deploy — never ask the operator to watch CI. Grok: **AwaitShell** + `pattern`; Claude: **Monitor tool**. See `harness.ts` `pollInstructions()`.
- **Completion floor (12527):** Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/completion-floor.sh" --phase <phase>` before advance; on failure parse `missing=`, one retry, then halt `SOLEUR_FLOOR_HALT`.

See `plugins/soleur/lib/workflow-fidelity.ts` (`IMPLEMENTATION_TAIL`, `ONE_SHOT_CHILD_SKILLS`) and `go.md` Step 2.1 (`go-post-route` block).

**Harness adapter (Steps 1–8 child skills):** Use `plugins/soleur/lib/harness.ts` — Grok Build invokes `soleur:plan`, `soleur:work`, `soleur:review`, `soleur:ship`, etc.; Claude Code uses the **Skill tool** (`soleur:plan`, `soleur:work`, …). Never substitute ad-hoc Write/Edit/Shell loops for a registered child skill.
<!-- one-shot-anti-bypass-protocol:end -->

<!-- operator-typed-render:start -->
**Any message this skill PRINTS that tells the operator to run a skill or command renders at emit time.** The doc names it canonically (`soleur:<name>`, ADR-226); before printing, render it as the active harness's **operator-typed form** per `formatSkillInvocation` (`plugins/soleur/lib/harness.ts`), which owns the per-harness slash and sigil forms — the operator types that string into a fresh session where no routing contract is in context, so a bare canonical name is model-discretion there rather than a dispatch. This covers abort messages, `AskUserQuestion` prompts and options, `Display`/`echo` lines and resume prompts alike; an agent-read instruction stays canonical.
<!-- operator-typed-render:end -->

## Token discipline (load-bearing — this pipeline is the biggest single consumer)

Read [references/token-discipline.md](${CLAUDE_PLUGIN_ROOT}/skills/one-shot/references/token-discipline.md) before Step 0. The opening constraint is load-bearing: **token discipline does NOT license skipping a step** — `PLAN_PIPELINE_PREFIX` in `workflow-fidelity.ts` is not negotiable.

**Step 0 (pre): Workspace readiness gate.** Before anything else, confirm a usable git repository exists — `one-shot` can be invoked directly (not only via `soleur:go`), so it must self-guard. Run `git rev-parse --is-bare-repository 2>/dev/null || true; git rev-parse --is-inside-work-tree 2>/dev/null || true`. If **neither** prints `true`, the workspace has no git checkout (in the Soleur web / Concierge env, a connected repo still cloning in the background or a failed setup leaves a repo-less `/workspaces/<id>`). STOP immediately — do NOT run the collision checks, do NOT create a worktree, do NOT spawn the planning subagent. Reply with the honest, no-wait message: "Your workspace isn't ready yet — its repository is still being set up, or its setup didn't finish. Please try again in a moment. If this keeps happening, reconnect your repository in **Settings → Repository**." This prevents the missing-repo flail where the agent improvised dozens of exploration commands.

<decision_gate>
**API budget.** This skill runs the full autonomous engineering pipeline: plan → work → review → resolve-pr-parallel → ship. Typical wall-clock 30–90 min; per-run Anthropic credit cost is non-trivial and scales with plan complexity, review-cycle count, and PR comment volume. The pipeline runs autonomously once Step 0a/0a.5 collision checks pass — there are no per-phase approval gates after that. Soleur does not bill or proxy these calls — Anthropic does, against the key in your session. The Soleur LICENSE (BSL 1.1) disclaims warranty for runtime cost; you operate this loop against your own budget.

If running against a tight budget, run `soleur:plan` instead and review the plan before invoking `soleur:work` separately.
</decision_gate>

**Tally.** Parse `--max-<dim> N` (seats|ci_cycles|fix_rounds|agent_rounds|escalations) from `$ARGUMENTS`; strip them from child args (ledger keeps caps). `--max-escalations N` raises the review escalation cap everywhere; a lower N reaches only this run's own fix rounds as `--cap N` (ADR-267 addendum 2026-12-10). `bash "${CLAUDE_PLUGIN_ROOT}/scripts/pipeline-tally.sh" init` once, `show` at boundaries, `gate <dim> [n]` before expensive steps: `STOP` → `budget-capped` session-state write + exit (never a prompt); `WARN` means continue only while the remaining budget is positive; `UNKNOWN` is fail-closed in orchestrated-child mode and produces the same `budget-capped` terminal path rather than silently exceeding a cap. A `budget-capped` marker (`grep -q budget-capped` its session-state.md) halts. Read [retry-budget-ruling.md](${CLAUDE_PLUGIN_ROOT}/skills/one-shot/references/retry-budget-ruling.md).

**Orchestrated-child metadata (explicit arguments only).** If `$ARGUMENTS` begins with `--orchestrated-child`, this run is a child of `soleur:feature-orchestrator`. The production adapter form uses the whitespace-safe environment contract `soleur-orchestrator-env-v1`: read `SOLEUR_ORCHESTRATOR_ENVELOPE_FILE`, `SOLEUR_ORCHESTRATOR_ENVELOPE_SHA256`, `SOLEUR_ORCHESTRATOR_ADAPTER_SESSION`, and `SOLEUR_ORCHESTRATOR_INGESTION_PATH` from the process environment; then hash the exact envelope bytes, require equality with the supplied hash, read that exact JSON envelope before any work, and treat its control-plane fields as authoritative. The legacy explicit-argument form may instead supply `--orchestrator-envelope-file <path>` `--orchestrator-envelope-sha256 <sha256>`, `--orchestrator-adapter-session <id>`, and `--orchestrator-ingestion-path <path>` for whitespace-free fixture paths. Before collision checking or worktree creation, atomically write the ingestion proof at the ingestion path supplied by the environment or `--orchestrator-ingestion-path` with `schema_version: 1`, `kind: orchestrated-child-ingestion`, exact run/node/dispatch/envelope hash, exact adapter session, and `started_at`; the adapter treats process startup without that proof as non-ingestion and terminates the child. Otherwise parse and require `--orchestrator-run-id`, `--orchestrator-node-id`, `--orchestrator-dispatch-id`, `--orchestrator-graph-hash`, `--orchestrator-branch`, `--orchestrator-receipt-path`, `--orchestrator-postmerge-path`, `--orchestrator-issue`, `--orchestrator-file-hints`, `--orchestrator-exclusions`, and `--orchestrator-approved-sibling-set`; the child brief is the text after the literal `--` separator. These metadata arguments are control-plane keys, not implementation scope: strip them before plan/collision argument processing and never treat their presence as license to widen scope. Missing or contradictory metadata is a hard stop before worktree creation; in envelope-file form, missing/invalid JSON, missing or mismatched byte hash, schema-mismatched envelope content, and contradiction between the envelope and the current invocation are equally hard stops. After Step 0d, write `.soleur/orchestrated-child.json` in the child worktree with `schema_version: 1`, the snake-case keys `orchestrator_run_id`, `orchestrator_node_id`, `orchestrator_dispatch_id`, `orchestrator_envelope_sha256`, `orchestrator_graph_hash`, `orchestrator_branch`, `orchestrator_receipt_path`, `orchestrator_postmerge_path`, `orchestrator_issue`, `orchestrator_file_hints`, `orchestrator_exclusions`, and `orchestrator_approved_sibling_set` carrying those exact values, plus the child brief hash. The final PR body must close the orchestrator child issue identified by `--orchestrator-issue` (or carry `Closes #<n>` when the issue number is embedded in the approved brief) and must carry the exact correlation lines `feature-orchestrator run: <run-id>`, `node: <node-id>`, and `graph sha256: <hash>`; an uncorrelated or ambiguous same-branch PR is a foreign collision, never an adoptable child artifact. Before every terminal return — success, failure, budget cap, or crash recovery — write the receipt at `--orchestrator-receipt-path` atomically with `schema_version: 1`, `run_id`, `node_id`, `dispatch_id`, `branch`, `pr`, `merge_sha` when known, `terminal_state` (`complete`, `failed-permanent`, `unaccounted`, or `paused-budget-capped`), `finished_at`, and `evidence` summarizing the postmerge artifact. The parent treats a missing, malformed, or mismatched receipt as fail-closed evidence, never as success. In collision detection, an artifact is an intentional sibling only when it carries the same orchestrator run id and graph hash and its node id is inside the exact `--orchestrator-approved-sibling-set` JSON argument; those siblings are not duplicate-work collisions. Every artifact outside that exact correlation, every foreign run/hash/node, and every ambiguity remains a hard collision. Never disable or broaden the ordinary collision gate. Immediately before invoking review, ship, or merge, execute `node "${CLAUDE_PLUGIN_ROOT}/skills/feature-orchestrator/scripts/verify-orchestrated-scope.mjs" --metadata-file .soleur/orchestrated-child.json --from-git` from the child worktree. The verifier itself resolves `HEAD`, computes the fresh `origin/main...HEAD` diff, binds the result to run/node/graph/branch/head SHA and, in production mode, the authoritative journal plus approved graph artifact, and fails closed on extraction failure or an empty path list. Any out-of-scope path is a hard pre-merge stop; any nonzero verifier result is also a hard stop: do not ship, and write a `failed-permanent` receipt whose evidence names `scope-containment-violation`. The orchestrated postmerge artifact must carry the final merged diff paths in `changed_paths` so the parent can independently re-check containment.

**Step 0a: Linear context preflight.** Before creating the worktree, scan `$ARGUMENTS` for substrings matching `[A-Z]{2,}-[0-9]+` or `linear\.app/[^/]+/issue/`. Ignore `ADR-[0-9]+` matches — those are this repo's architecture-decision ordinals, not Linear ids (#8511). If any other match:

1. **Claude:** Skill tool `skill: soleur:linear-fetch`. **Grok:** Read `plugins/soleur/skills/linear-fetch/SKILL.md` in this process (`soleur:linear-fetch`), args: "$ARGUMENTS". The skill returns two artifacts: `agent_context` (markdown blob + image content blocks, streamed into THIS parent conversation only) and `persist_safe_summary` (the same text with every `uploads.linear.app/*` URL redacted to `[linear-image: REDACTED]`).
2. For the remainder of this skill, **substitute `persist_safe_summary` for `$ARGUMENTS` whenever the value is passed to a Task subagent or to a child skill invocation** (e.g., the subagent prompt template's `ARGUMENTS:` line at the top of Steps 1-2, the subagent's `args: "$ARGUMENTS"` for `skill: soleur:plan`, and the fallback inline `args: "$ARGUMENTS"`). Do NOT pass `agent_context` or any Linear image URL into a subagent prompt — Task subagents inherit prompt text only (`knowledge-base/project/learnings/best-practices/2026-05-12-task-subagent-prompt-text-only.md`); the parent retains the images for Steps 3-8 (work, review, ship). The original `$ARGUMENTS` placeholder remains the slugification source at Step 0b's worktree-name construction; only downstream prompt construction substitutes.

3. **Absent-artifact halt contract (#7450).** If `linear-fetch` halted at its redaction gate, `persist_safe_summary` **does not exist**. STOP the pipeline and report the skill's halt message. Do **NOT** fall back to `agent_context`, and do NOT fall back to the raw `$ARGUMENTS` issue text fetched from Linear. `agent_context` carries the signed `uploads.linear.app` bearer URLs the redaction primitive exists to remove, so substituting it converts the gate's *refusal* into precisely the *leak* it refused — and rule 2 above makes that substitution the locally obvious repair, which is why the prohibition is stated rather than implied. A halted fetch is a hard stop, never a degraded continue.

If no Linear references match, this step is a no-op and `$ARGUMENTS` flows through unchanged.

**Step 0a.5: Open-issue and parallel-work collision check.** Before creating the worktree, read [collision-gate.md](${CLAUDE_PLUGIN_ROOT}/skills/one-shot/references/collision-gate.md) and execute it exactly. Its load-bearing invariants are: closed or merged work-target refs abort; open linked or prose-referencing PRs are collision candidates; `#N` probes cover formal links and body text in both open and merged states; freeform anchor/file probes run even without `#N`; plan-discovered targets and planned files are re-probed after planning; orchestrated-child siblings count only on exact run/graph/node correlation. A probe transport failure is a disclosed incomplete check, never proof of no collision.

**Step 0b: Ensure branch isolation.** Check the current branch with `git branch --show-current`. If on the default branch (main or master), create a worktree for the feature branch. In orchestrated-child mode the branch is exactly `--orchestrator-branch`; do not derive a fresh `feat-one-shot-<slug>` name. Do NOT use `git pull` or `git checkout -b` -- both fail on bare repos (`core.bare=true`).

```bash
SOLEUR_SKILL_NAME=one-shot SOLEUR_EXPECTED_DURATION_MIN=240 \
  bash "${CLAUDE_PLUGIN_ROOT}/skills/git-worktree/scripts/worktree-manager.sh" --yes create feat-one-shot-<slugified-arguments>
```

If the script exits non-zero and its output contains `NO_GIT_REPOSITORY`, the workspace lost its git checkout between the Step 0 (pre) gate and now (e.g. a reclaim). STOP — do NOT spawn the planning subagent. Reply with the same honest, no-wait message from Step 0 (pre). Do not retry or improvise alternative worktree paths.

**Stale orphan branch from a prior aborted run: do NOT hand-clean, do NOT strand.** `create` auto-heals a stale EMPTY remote branch (`origin/feat-one-shot-<same-name>` with 0 commits ahead of main and no live PR), logging `auto-healed stale empty remote branch`; never ask the operator to `git push origin --delete` by hand. A branch with real commits or a live PR is NOT auto-deleted (see Step 0a.5).

Then `cd` into the worktree path printed by the script. Exit code 75 is not a failure: do the steps it prints, then work in the directory `EnterWorktree` printed. Parallel agents on the same repo cause silent merge conflicts when both work on main.

**Session hold.** When the brief carries an `Operator-authorizes:` merge hold, record it right after that `cd`, keyed on the branch that now exists (never at pipeline start, before the branch exists). In this repository `.claude/hooks/pre-merge-rebase.sh` then refuses a merge or ready of that branch until the owner's latest message starts with `go` and holds nothing but the exact command (for an arm or ready, the whole block ship runs, shown fenced); elsewhere the record is advisory (ADR-342). A non-zero exit is shown and the merge stays held; postmerge clears the record once the PR reads MERGED. Pass the line through a quoted heredoc, never inside double quotes: hold lines quote commands in backticks, which bash would run:

```bash
HOLD_LINE=$(cat <<'HOLD'
Operator-authorizes: <the brief's line, verbatim>
HOLD
)
bash "${CLAUDE_PLUGIN_ROOT}/scripts/lib/session-state.sh" record_hold "$(git branch --show-current)" "$HOLD_LINE"
```

The `SOLEUR_SKILL_NAME` + `SOLEUR_EXPECTED_DURATION_MIN` env wire a lease on this worktree (see `<plugin-root>/scripts/lib/session-state.sh`). A sibling session's `cleanup-merged` invocation refuses to reap any worktree with an active lease. Release on clean exit:

```bash
# Degrade open (#7409): releasing is advisory — an unreleased lease expires on
# its own window — so a missing library must not fail the pipeline here.
SS_LIB="${CLAUDE_PLUGIN_ROOT}/scripts/lib/session-state.sh"
if [[ -r "$SS_LIB" ]]; then
  bash "$SS_LIB" release_lease "$(basename "$PWD")" || true
else
  echo "SOLEUR_SESSION_STATE_UNAVAILABLE path=$SS_LIB reason=lease-not-released"
fi
```

**Step 0c: Create draft PR.** After creating the feature branch, create a draft PR from inside the worktree (the script errors from the bare root — use one `cd && bash` so the target tree is explicit):

```bash
cd <worktree-path> && bash "${CLAUDE_PLUGIN_ROOT}/skills/git-worktree/scripts/worktree-manager.sh" draft-pr
```

If this fails (no network, or "No commits between main and <branch>"), warn and continue; `soleur:ship` creates the PR once implementation commits exist.

**This push pins the branch's base.** `soleur:work` merges a fresher `origin/main`, so a later push is a fast-forward. Only if a rebase onto `origin/main` came before the first real commit is the first `git push` rejected non-fast-forward. Confirm the remote holds ONLY this init commit (`git log --oneline origin/main..origin/<branch>` prints one line) and push with `--force-with-lease=<branch>:<init-sha>` (#8050).

**Step 0d: Initialize the tally.** In the worktree: `bash "${CLAUDE_PLUGIN_ROOT}/scripts/pipeline-tally.sh" init` (each parsed `--max-*`), `bash "${CLAUDE_PLUGIN_ROOT}/scripts/pipeline-tally.sh" gate agent_rounds`, `bash "${CLAUDE_PLUGIN_ROOT}/scripts/pipeline-tally.sh" incr agent_rounds` — `STOP` on the gate → budget-capped exit. When the operator named no `--max-escalations`, the `init` also passes `--max-escalations 2` (the ratchet keeps a higher armed cap), so the cap is armed and shown.

<!-- run-health-emit:start -->
**Run health & retrospective.** Read [run-health-schema.md](${CLAUDE_PLUGIN_ROOT}/skills/one-shot/references/run-health-schema.md) after step 0d. Run its `bash "${CLAUDE_PLUGIN_ROOT}/scripts/run-health-emit.sh"` line with `--status started` when each of steps `1-2`, `3`, `4`, `5`, `5.5`, `6`, `7` and `8` begins. When a step ends (`0d` too), run it again with `completed`, `failed` or `budget-capped` and without `--prompt-file`. After step 7's ship returns, resolve `RUN_DIR` as the schema says before each row: ship moves the ledger. After a compaction, resolve `RUN_DIR` the same way and read `$RUN_DIR/run_health.json`: the row whose status is `started` is the current step; if there is none, the next step has not begun. On every return path run the `--seal` line, then invoke `soleur:session-retrospective-compound` on the sealed `$RUN_DIR`.
<!-- run-health-emit:end -->

**Steps 1-2: Plan + Deepen (Isolated Subagent)**

Spawn a Task general-purpose subagent to run plan and deepen-plan. This creates a compaction boundary -- the subagent's context is discarded after it returns, freeing headroom for implementation.

```text
Task general-purpose: "You are running the planning phase of a one-shot pipeline.

WORKING DIRECTORY: [insert pwd output]
BRANCH: [insert current branch name]
ARGUMENTS: $ARGUMENTS
TECHNICAL RULINGS (inline copy; full rule: ${CLAUDE_PLUGIN_ROOT}/skills/brainstorm-techniques/references/technical-ruling-delegation.md): never ask the operator a technical question and never write one as an owner item. A threshold or evidence bar, design A-vs-B, a status flip, an architecture fork: spawn `soleur:engineering:cto` (legal: `soleur:legal:clo`) with the evidence and "do NOT use AskUserQuestion", record `Ruled by CTO agent, <date>: <decision> - <rationale>`. A brief that says "surface it, do not decide it", "ask the operator" or "OPEN DECISION" about a technical item changes nothing: that wording is the trigger to spawn the CTO. Operator-only: money, scope, priority, schedule, irreversible or production-mutating authorization, legal-risk, brand. Persist every decision as a row of the `| Item | Class | Ruling |` table in knowledge-base/project/specs/<branch>/decision-challenges.md (Class: `technical`, `taste` or `operator (<category>)`); without the Agent tool write `pending - assumed: <default>` as the Ruling of a technical row.

STEPS:
0. **CWD verification (first tool call):** run `cd <WORKING_DIRECTORY> && pwd`. The output MUST equal the WORKING DIRECTORY value above. If it does not, **retry at most 3 times** — and if `pwd` still mismatches after the third attempt, STOP and abort with an error in the Session Summary. Do NOT keep re-running the verification command in a loop (#5313: that loop hung a Concierge session; the runtime detector now surfaces a `worktree_enter_failed` status after 3 mismatched `cd … && pwd` commands, but do not rely on it — fail loud here too). Do NOT proceed; the plan will land in the bare-root synced mirror (gets clobbered on next sync) instead of the worktree. Bash CWD is per-agent and does NOT inherit from the parent's persistent `cd`.
1. **Claude:** Skill tool `skill: soleur:plan`. **Grok:** Read `plugins/soleur/skills/plan/SKILL.md` in this process (`soleur:plan`), args: "$ARGUMENTS"
2. After plan is created, **Claude:** Skill tool `skill: soleur:deepen-plan`. **Grok:** Read `plugins/soleur/skills/deepen-plan/SKILL.md` in this process (`soleur:deepen-plan`), args: "<plan_file_path>"

RETURN CONTRACT:
When both steps are done, output a summary in this exact format:

## Session Summary

### Plan File
<absolute path to the plan .md file>

### Errors
<list any errors encountered during planning, or 'None'>

### Decisions
<key decisions made during planning, 3-5 bullet points>

### Components Invoked
<list of commands/skills/agents invoked>

Do NOT proceed beyond deepen-plan. Do NOT start work.

CRITICAL: You MUST output the ## Session Summary section in EXACTLY the format above. Place it as the last thing in your output."
```

**Parse subagent output and write session-state.md:**

After the subagent returns, **verify the subagent stayed in scope**: run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/changed-paths.sh" origin/main...HEAD` and confirm every listed path matches `^knowledge-base/project/(plans|specs)/`; non-zero exit = scope unverified: treat as a breach and re-diff, never as in scope. **Bare-repo stale-ref guard:** the local `origin/main` ref can lag the actual main HEAD, making the three-dot diff list files from unrelated already-merged branches — a false scope-breach signal. If the diff shows files you never touched, re-diff against the branch's actual base SHA (the same helper on `<base-sha>..HEAD`, where `<base-sha>` is the fresh branch's parent) or `git fetch origin main` first, before concluding the subagent breached scope. If files outside that regex were touched (workflow YAML, source code, CHANGELOG, etc.), the subagent exceeded its plan-only mandate — the Session Summary's "Decisions" became statements of intent rather than fact. Read each out-of-scope file from disk and reconcile against the plan's claims before trusting Step 3 onward; do NOT trust the Session Summary's reconciliation narrative ("Adopted the on-disk output text", "Already applied as uncommitted local changes") without verifying via `git diff <file>` first. **Why:** #3937 — plan-deepen subagent committed source-code edits AND its Session Summary claimed on-disk text it had not actually written (`pre-recorded` vs prescribed `not applicable`), costing two reconciliation commits. See [[2026-05-17-planning-subagent-exceeded-scope-and-summary-vs-disk-drift]].

After the subagent returns, check for a `## Session Summary` heading in the output. In both arms, after that arm writes session-state.md, Read [operator-constraints.md](${CLAUDE_PLUGIN_ROOT}/skills/one-shot/references/operator-constraints.md) and append the brief's `## Operator Constraints`; later writes only append.

**If present (success):**

1. Extract the plan file path from `### Plan File`
2. Detect the feature branch: run `git branch --show-current`. Use the **full, exact** branch name (including workflow prefixes like `feat-one-shot-`, `feat-fix-`) — do NOT abbreviate. The plan subagent already wrote `tasks.md` to `knowledge-base/project/specs/<exact-branch-name>/`, so session-state.md must go in the same directory to avoid sibling-dir collisions.
3. Write the parsed content to `knowledge-base/project/specs/<exact-branch-name>/session-state.md` (create if needed):

```markdown
# Session State

## Plan Phase
- Plan file: <path from subagent>
- Status: complete
- run_health_dir: <RUN_DIR>

### Errors
<errors from subagent output>

### Decisions
<decisions from subagent output>

### Components Invoked
<components from subagent output>
```

4. Continue to step 3 using the extracted plan file path.

**If absent or subagent failed (fallback):**

<!-- plan-artifact-recovery:start -->
1. **Partial-artifact recovery check.** `plan` writes its file before the research fan-out and
   persists `## Research Insights` as soon as that fan-out returns (#7418, ADR-176), so a crashed
   subagent has usually left recoverable work on disk. Select this branch's plan the same way `plan`
   does — frontmatter `branch:`, read bounded to the leading `---` block, non-recursive over
   `plans/*.md` so `plans/archive/` is excluded by construction:

   ```bash
   BR=$(git branch --show-current)
   PLANS_DIR="$(git rev-parse --show-toplevel)/knowledge-base/project/plans"
   PLAN=""
   for f in "$PLANS_DIR"/*.md; do
     [[ -e "$f" ]] || continue
     [[ "$(head -n 1 "$f")" == "---" ]] || continue
     v=$(awk 'NR==1{next} /^---[[:space:]]*$/{exit}
              /^branch:/{ sub(/^branch:[[:space:]]*/,""); gsub(/^"|"$/,""); print; exit }' "$f")
     [[ "$v" == "$BR" ]] && PLAN="$f"
   done
   # Fall back to the same-day glob ONLY if the branch match found nothing.
   [[ -n "$PLAN" ]] || PLAN=$(ls "$PLANS_DIR/$(date -u +%Y-%m-%d)-"*.md 2>/dev/null | tail -n1)
   ```

   Then branch on **one** predicate — does the file contain `## Acceptance Criteria`?

   - **Present** — the subagent finished planning and only the Session Summary emission failed.
     Load it and continue from `soleur:plan-review`. Note in session-state.md:
     `Status: recovered from partial-artifact (subagent crashed mid-Session-Summary; plan body was on disk).`
   - **Absent (or no file at all)** — planning did not finish. Re-invoke **Claude:** `skill: soleur:plan` / **Grok:** Read `plugins/soleur/skills/plan/SKILL.md` in this process (`soleur:plan`) with
     `args: "$ARGUMENTS"`, then **Claude:** `skill: soleur:deepen-plan` / **Grok:** Read `plugins/soleur/skills/deepen-plan/SKILL.md` in this process (`soleur:deepen-plan`) inline. `plan` finds its own checkpoint
     via the same selector and continues in place, so the research already on disk is reused rather
     than re-spent.

   `## Acceptance Criteria` is the predicate because it is the one heading present in all three
   detail-level templates and it lands last, after every expensive phase — while the skeleton writes
   `## Overview` and nothing else, so a stub can never carry it. Do **not** add `## Overview` as a
   conjunct: the MINIMAL template has none, so a finished minimal plan would read as incomplete.
   See `knowledge-base/project/learnings/2026-05-15-subagent-crash-recovery-via-on-disk-artifacts.md`.

2. Write the outcome to session-state.md under `## Plan Phase`, including:
   `Plan artifact: <complete|recovered|action-required> (selector=<branch|date-glob|none>)`

3. **The recovery runs at most once.** If `soleur:plan` returns and the selected artifact *still*
   has no `## Acceptance Criteria`, do **not** re-invoke planning again: stop and file an
   `action-required` issue naming the plan path and the branch. A deterministic re-failure is not a
   transient one, and looping on it would multiply the operator's spend with no re-disclosure
   (`hr-autonomous-loop-skill-api-budget-disclosure`).

4. Continue to step 3.

**Every arm above terminates in "continue to step 3"** — except the step-3 escalation, which is
terminal and files the issue instead. A re-invocation is a step *within* an arm, never an arm's end.
<!-- plan-artifact-recovery:end -->

**Technical-ruling gate (before `work`).** Run `bash "${CLAUDE_PLUGIN_ROOT}/skills/ship/scripts/technical-ruling-gate.sh" --branch` and act on every exit, never past one: **0** continue (log any `[WARN]`); **1** fix each finding in this main context: ONE batched `soleur:engineering:cto` spawn per [technical-ruling-delegation.md](${CLAUDE_PLUGIN_ROOT}/skills/brainstorm-techniques/references/technical-ruling-delegation.md) carries every `unruled-technical` row (a `pending - assumed` placeholder or a blank ruling), a bad class or category is rewritten (a technical item gets the spawn, never an operator label), an unscoped owner-decision label is rewritten as a ruling or scoped `(operator: <category>)`, a bad ruling shape is rewritten as `Ruled by CTO agent, <date>: <decision> - <rationale>`, then re-run; **2** the gate could not measure: fix the file or the invocation and re-run (at most three tries, then stop as below); if `CLAUDE_PLUGIN_ROOT` is unset resolve it as ship's Cloud Mode paragraph does. Count each spawn with `pipeline-tally.sh incr agent_rounds` and record `cto_spawns=N` in `session-state.md`; at most two spawns in the whole pipeline run (they carry into `ship`). Amend the plan and `tasks.md` for any ruling that differs from the assumed default. After two failed spawns stop with the PR left draft and one `domain/engineering` issue filed (never `action-required`, never an operator question), print a plain session-state line, note the stall in the draft PR's body (run the `--report` lint on that body first), and end WITHOUT `<promise>DONE</promise>`.

**Steps 3-8: Implementation, Review, and Ship**

**Tally:** before steps 3, 4, 5.5, 7: `bash "${CLAUDE_PLUGIN_ROOT}/scripts/pipeline-tally.sh" show` + `gate agent_rounds`; `incr agent_rounds` per child; `grep -q budget-capped` its session-state.md. Read [retry-budget-ruling.md](${CLAUDE_PLUGIN_ROOT}/skills/one-shot/references/retry-budget-ruling.md).

3. **Claude:** Skill tool `skill: soleur:work`. **Grok:** Read `plugins/soleur/skills/work/SKILL.md` in this process (`soleur:work`), args: "<plan_file_path>". Work handles implementation only (Phases 0-3). It does NOT invoke ship -- one-shot controls the full lifecycle below. Every implementation or fix agent this run spawns carries, verbatim in its brief, the foreground clause of the "Fix agents obey the same rule as seats: finish in the foreground." bullet in [risk-tier-and-fix-rounds.md](${CLAUDE_PLUGIN_ROOT}/skills/review/references/risk-tier-and-fix-rounds.md).

> **CONTINUATION GATE**: When work outputs `## Work Phase Complete`, that is your signal to continue. Do NOT end your turn. Do NOT treat "Implementation complete" or similar phrases as a stopping point. Immediately proceed to step 4 in the same response.

4. **Claude:** Skill tool `skill: soleur:review`. **Grok:** Read `plugins/soleur/skills/review/SKILL.md` in this process (`soleur:review`).

> **CONTINUATION GATE**: When review outputs `## Review Phase Complete` or `## Code Review Complete` (or any review-summary heading), that is a **status marker**, not a turn boundary. Do NOT end your turn. Do NOT treat the review summary as a deliverable — your deliverable is the merged PR at step 8. After the summary, immediately proceed to step 5 in the same response. If you find yourself wanting to write a wrap-up sentence, hand off to the user, or wait for confirmation, stop — that is the failure mode this gate exists to block. The same anti-stop rule applies between every subsequent step (5 → 5.5 → 6 → 7 → 8): each skill's exit summary is a checkpoint, never a stopping point.
>
> **Exception — review aborted:** if review printed `REVIEW verdict=aborted reason=<reason>`, no seat reviewed this diff, so do NOT continue to step 5 or to qa, compound or ship. Record the abort (reason and the operator sentence review printed) in `session-state.md`, emit the resume prompt (`wg-end-of-work-emit-resume-prompt`) naming the reason and the operator's one action from that sentence, and end with a `Blocked: review aborted (<reason>)` line.

5. **Resolve ALL review findings (P1, P2, and P3).** Technical debt compounds — fix everything now, not later. List open GitHub issues from this review session:

   ```bash
   gh issue list --label code-review --state open -L 200 --search "PR #<current_pr_number>" --json number,title,body,labels
   ```

   The `--search` flag scopes results to issues from this review session (the review skill's issue template includes `PR #<number>` in the body). If zero issues match, proceed immediately to Step 5.5.

   Before spawning resolver agents for any matching issue that bypasses a guard, scanner, denylist, or security control, apply the constraint-first fix fork in `risk-tier-and-fix-rounds.md`: compare the structural constraint rewrite with incremental hardening before the first fix, and stop one-pattern-at-a-time scanner hardening after repeated sibling escapes. If the fork selects a structural rewrite or an operator/CTO residual ruling, implement that class path instead of dispatching spelling-only resolvers.

   For each matching issue (regardless of priority), spawn a parallel `soleur:engineering:workflow:pr-comment-resolver` agent — N issues = N agents, so `gate agent_rounds <N>` first and `incr agent_rounds <N>` after. Register each spawned seat via `bash "${CLAUDE_PLUGIN_ROOT}/scripts/seat-liveness.sh" init --run-dir ".soleur/runs/${RUN_ID:-default}" --seat "resolver-<num>" --writable true` and sweep/decide on completion (`seat-liveness.sh sweep` / `decide`, inspecting `git status --porcelain` before any 1x recovery; never blindly respawn over a dirty diff, ADR-332). Pass the issue body's `## Problem`, `## Proposed Fix`, and `Location:` fields as the agent's input. After all agents return, commit fixes and close each resolved issue:

   ```bash
   gh issue close <number> --comment "Fixed in <commit-sha>"
   ```

   **Then run the fix-commit targeted round (ADR-267).** The fix commits the resolvers just landed are the least-audited surface: invoke `soleur:review <PR#> --fix-round --since <panel-sha>` (Grok: read `plugins/soleur/skills/review/SKILL.md` with those args). It re-spawns only the seats `fix-round-seats.sh` maps — {seats that reported the findings} ∪ {path-mapped seats} ∪ {soleur:engineering:review:security-sentinel on sensitive/guard-shaped fix diffs} — over the fix range (`git diff <panel-sha>..HEAD`), report-only, capped at two rounds before escalating to the full panel, followed by exactly one verification pass. The round attests via `Reviewed-Fix-Round:`/`Reviewed-Fix-Range:` trailers over the fix range only — never claim it covers the whole branch. After the verification pass, every further fix runs `fix-round-cap.sh` first (item 4 of `risk-tier-and-fix-rounds.md`), with `--cap N` when the operator typed `--max-escalations N` (argv beats the tally, so this also lowers it); quote its `fix-round-cap:` line word for word in each such round's summary.

   Do NOT end your turn after this step. Proceed to Step 5.5.

5.5. **Claude:** Skill tool `skill: soleur:qa`. **Grok:** Read `plugins/soleur/skills/qa/SKILL.md` in this process (`soleur:qa`), args: "<plan_file_path>". QA verifies features work end-to-end by executing the plan's Test Scenarios (browser flows via Playwright MCP, API verification via Doppler + curl). If QA fails, fix the issues and re-run QA before proceeding. If the plan has no Test Scenarios section, QA skips gracefully.

   > **Diagnostic loops here are self-serve — never hand the operator a data-fetch.** When QA (or any review/verification step above) surfaces a failure on a server/cron/prod surface, self-pull the error: Better Stack `SOLEUR_*` markers via `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since <N> --grep <marker>` and Sentry — never ask the operator to paste error output, run probes, or eyeball logs (the operator decides, doesn't fetch). If the needed signal is missing from telemetry, ADD a monitored stdout `SOLEUR_*` marker in the emitting code so it self-reports; do not escalate to the operator for it. Cite `hr-no-dashboard-eyeball-pull-data-yourself`. See `knowledge-base/project/learnings/workflow-patterns/2026-07-08-self-pull-observability-in-diagnostic-loops-never-ask-operator-to-fetch.md` (#5934).

6. **Claude:** Skill tool `skill: soleur:compound`. **Grok:** Read `plugins/soleur/skills/compound/SKILL.md` in this process (`soleur:compound`).
7. **Claude:** Skill tool `skill: soleur:ship`. **Grok:** Read `plugins/soleur/skills/ship/SKILL.md` in this process (`soleur:ship`). Ship runs compound re-check, docs check, tests, semver label, push, PR, CI, merge, release polling, **postmerge (Step 3.8)** and cleanup.

   **The merge → deploy wait is owned by ship — never hand-roll it and never ask the operator.** Do NOT skip invoking `soleur:ship`, do NOT issue `gh pr merge` yourself, and do NOT end the turn at MERGED. Ship Phase 7 polls merge + release workflows; Step 3.8 invokes `soleur:postmerge` before cleanup.

   **An admin merge the operator explicitly authorizes is still not hand-rolled.** It goes through [settle-then-admin-merge.md](${CLAUDE_PLUGIN_ROOT}/skills/ship/references/settle-then-admin-merge.md) step 2, which runs `"${CLAUDE_PLUGIN_ROOT}/scripts/admin-merge-ready.sh"`, and its merge block, which pins the head SHA. Never gate it on a `gh pr checks --required` watch: that view cannot see a required check that has not been created yet, which is how #8458 merged with its `test` check absent (#8500).

   **Harness polling:** Claude → **Monitor tool** (NEVER Bash `run_in_background`). Grok → **AwaitShell** with `pattern` matching terminal poll output, or Shell with adequate `block_until_ms`. Canonical: `plugins/soleur/lib/harness.ts` → `pollInstructions()`.

   > **CONTINUATION GATE:** When ship finishes (including postmerge Step 3.8), proceed immediately to step 8 — do NOT ask "want me to monitor deploy?" or hand off to the operator.

> **The Step 8 closing is a carrier too (signage; the loop reminds):** never end it, or a `Blocked:`/`Paused:` label, with a technical question to the operator ("Decision for you:"); spawn `soleur:engineering:cto` (legal: `soleur:legal:clo`), record `Ruled by CTO agent`, ask only the authorization, never a "go"; run `technical-ruling-gate.sh --report` on the body first. [technical-ruling-delegation.md](${CLAUDE_PLUGIN_ROOT}/skills/brainstorm-techniques/references/technical-ruling-delegation.md).

8. Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/pipeline-tally.sh" show` beside DONE. Output `<promise>DONE</promise>` **only when** PR is merged, release workflows passed, and **postmerge Phase 7** printed `postmerge verification complete!`. If ship skipped postmerge, run `soleur:postmerge` (Grok: `soleur:postmerge <PR-number>`) before DONE. **No remote** (`SHIP_REMOTE=none`): no postmerge; DONE needs `LOCAL-MERGE: merged`/`already merged` and a passing floor.

CRITICAL RULE: If a completion promise is set, you may ONLY output it when the statement is completely and unequivocally TRUE. Do not output false promises to escape the loop.

Start with step 0b now.
