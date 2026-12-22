---
title: "feat(models): move Soleur to Claude Opus 5.6 and Claude Sonnet 5.6"
date: 2026-12-22
slug: feat-claude-opus-5-6-sonnet-5-6-models
branch: feat-one-shot-claude-5-6-models
issue: 9250
type: feature
lane: cross-domain
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

## Overview

Move Soleur from Opus 5.5 and Sonnet 5.5 to `claude-opus-5-6` and `claude-sonnet-5-6`. The first Claude Code release that knows both ids is 2.1.354 (Agent SDK 0.3.354), so the pins move first.

**That bump is the risky half.** From 2.1.346 the CLI starts the system `bwrap` and ignores `PATH`. Our sandbox hardening is a `bwrap` shim found through `PATH`, so the bump would switch it off while every current check stays green.

The work is therefore two PRs:

- **PR 1 (this branch):** pins, shim enforcement, and guards that can read the new binaries. Model ids stay on 5.5.
- **PR 2 (new branch, after PR 1 is live):** the id swap, explicit effort, the new stop reason, and a pinned leader prompt.

Rulings F1 to F10 are in `knowledge-base/project/specs/feat-one-shot-claude-5-6-models/decision-challenges.md`. Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Research Insights

Measured offline on 2026-12-22 with the real binaries, a local stand-in for the Messages API, no network and a dummy key. The first model-id probes ran in a network namespace with a temporary `HOME`; the sandbox probes also had `/home` masked and the root mounted read-only.

### The bwrap shim is bypassed

`/usr/local/bin/bwrap` (`apps/web-platform/infra/bwrap-shim/bwrap`) adds the nested-userns seccomp filter, closes leaked file descriptors, and masks `/proc` so one tenant cannot read another's `/proc/<pid>/environ`.

| SDK | Shim location | Admin settings | Shim ran | Bash call |
|---|---|---|---|---|
| 0.3.321 | first on `PATH`, or `/usr/local/bin` | none | yes | succeeds |
| 0.3.354 | first on `PATH`, or `/usr/local/bin` | none | **no** | **succeeds** |
| 0.3.354 | `/usr/local/bin` | SDK option `managedSettings.sandbox.bwrapPath` | no | succeeds |
| 0.3.354 | `/usr/local/bin` | `/etc/claude-code/managed-settings.json` | yes | succeeds |

- The second and fourth rows were repeated with a matched 0.3.354 wrapper and binary; the others used the 0.3.321 wrapper.
- `SOLEUR_BWRAP_SECCOMP_BPF` reached the shim in 3 of its 4 invocations. The fourth is unidentified (task 1.3).
- `measureShimAndFilter` in `infra/lib/sdk-bash-probe.mjs` and `probeAgentSandboxHardening` in `server/agent-runner-sandbox-config.ts` look for the shim on `PATH`, not at what started. The deploy smoke would report `pass`.
- `server/agent-outer-wrap.ts` binds a fixed list of `/etc` files. With `AGENT_OUTER_WRAP=1` the admin file would be invisible.

### What each pin does with each model id

| Requested | 2.1.321 and 2.1.353 | 2.1.354 |
|---|---|---|
| `claude-opus-5-6`, `claude-sonnet-5-6` | 32000 tokens, effort high (unknown id) | 128000, medium |
| 5.5 ids, `claude-fable-5-2` | 128000, medium | 128000, medium |
| `claude-opus-9-9` (control) | 32000, high | 32000, high |
| aliases `opus` / `sonnet` | 5.5 | **5.6** |
| aliases `haiku` / `fable` | 5.5 / 5.2 | 5.5 / 5.2 |

The new binaries are bytecode: `{id:"…",family:`, `latest_per_family:{` and the sandbox builder anchor each occur 0 times. Guards 4 to 6 in `claude-cli-pin-knows-models.test.ts`, `[2b]` in `audit-models.sh`, and the pins in `test/helpers/vendored-bwrap-tail.ts` cannot read them.

### "Before you switch" checks

| Item | Direct SDK and `fetch` callers | Agent SDK sessions | CLI crons and workflows |
|---|---|---|---|
| Preserved thinking | **Fix (F8).** The leader loop is append-only, but a deploy that edits a leader prompt mid-run changes the prefix and fails the run. Single-turn callers replay nothing: not affected. | Not affected by a user-visible error. The SDK resends the original system prompt and tools; where that recording is off for an account, it takes the 400, retries once without thinking, and succeeds. Measured against a mock only. | Not affected: each run is one process. |
| Thinking always on | Not affected: no call sends `thinking`, `tool_choice` or sampling parameters. No Sonnet caller runs without thinking today. | Not affected: none set. | Not affected: none set. |
| Default effort | **Fix (F5).** Direct Sonnet callers would drop from high to medium. | Not affected: already medium through the CLI. | Execution crons stay medium; audit crons pin `high`. |
| Thinking summaries | Not affected: none read. | Not affected: `soleur-go-runner.ts` ignores raw stream events. | Not affected. |
| Structured outputs | **Fix (F6).** `schema_enforcement_failed` is unknown to `anthropic-stop-report.ts`; the digest, compound-promote and create arm check only `max_tokens`. | Not affected: no schema option. | `scripts/compound-promote.sh` checks only `max_tokens`: fix. |
| Safeguards and fallback | Recorded as not adopted (F7). New refusal categories join the allowlist. | Same. | Same. |

Not used anywhere: advisor tool, computer use, fast mode, batches, MCP connector.

### Prices, retention, checklist

- Sonnet 5.6 is $2 / $10 per million tokens and Opus 5.6 is $4 / $20, cache rates included identical to 5.5 (official pricing page). `MODEL_PRICING` keeps its values. The announcement says Sonnet 5.6 costs about 10% more per task at default settings in Claude Code.
- Opus 5.6 needs 30-day data retention. Our policies already state "Anthropic up to 30 days (default)" and claim no zero-retention arrangement, so no legal text changes.
- `claude-code-action` v1.0.298 (2026-12-12) is the newest release and predates CLI 2.1.354 (F9).
- Checklist items 6 (Grok) and 7 (Devin) are not triggered by an Anthropic launch.

### Changelog lines from 2.1.322 to 2.1.354 that touch us

Filtered by risk words, not read line by line; task 1.1 finishes the read.

- 2.1.347: read-only Bash with shell syntax now asks the host (`canUseTool`), so users may see more approval cards.
- 2.1.341: sandboxed commands lose saved credential reads by default. `claude -p` stops when a session continues under another API key (rolling out; a key change on resume still worked offline).
- 2.1.334: auto-compact moves to near 400K tokens in SDK runs, so long sessions can cost more.
- 2.1.333 and 2.1.337: `--allowedTools` list parsing. 2.1.349 and 2.1.352: `PostToolUse` sees no output for backgrounded commands.

### Premise validation

- #9250 is open, but the file it names already reads 5.5 and `audit-models.sh --detect` reports no drift. PR 2 moves that line to 5.6 and closes it.
- Precedents: #8601 and #9236 (swaps), #12553 (pin bump).
- Learning applied: `2026-11-10-the-bump-risk-was-in-the-changelog-not-the-argv-census.md`.

### Property List

1. No request carries a model id that its own runtime does not know.
2. Every sandboxed agent command goes through the hardened shim.
3. No call site fails or silently loses depth because of a 5.6 behaviour change.
4. A guard that cannot measure says so and fails.

### Cut List

- Server-side fallback: serves none of the four properties (F7).
- A retry on schema failure: existing fallbacks cover it (F6).
- Replacing `/usr/bin/bwrap`: the C4 render and outer wrap use that path on purpose.

## Open Code-Review Overlap

None. 200 open code-review issues were searched for 15 of the planned files.

## User-Brand Impact

**If this lands broken, the user experiences:** a Command Center chat whose Bash calls all fail, or an agent session that is refused at start.

**If this leaks, the user's data is exposed via:** a sandboxed command in another tenant's session reading this user's `/proc/<pid>/environ`, including API keys, because the shim was skipped.

**Brand-survival threshold:** single-user incident

CPO sign-off is recorded under Domain Review. `soleur:engineering:review:user-impact-reviewer` runs at review.

## Implementation Phases: PR 1 (this branch)

Containment rule for every probe: no network, dummy key, `HOME` masked, root read-only, never a credentialed shell.

### Phase 1: finish measuring

- 1.1 Read the 2.1.322 to 2.1.354 changelog line by line for *prompt, permission, callback, trust, skip, allow, sandbox*. Measure each hit that reaches us with the production option shape, old pin as control. Cover at least 2.1.347 and 2.1.341.
- 1.2 Record which of our runs now ask the user more often, and list every `opus`/`sonnet` alias user that the bump alone moves to 5.6.
- 1.3 Identify the shim invocation that ran without `SOLEUR_BWRAP_SECCOMP_BPF`. If it wraps a user command, stop and fix that first.

### Phase 2: enforce the shim (tests first)

- 2.1 In `infra/lib/sdk-bash-probe.mjs`, replace the `PATH` inference with evidence gathered inside the sandboxed call: nested `unshare -U` gets EPERM, `/proc` lists no pid directory, and no unexpected file descriptor is open. A bypassed shim is `sdk_bash_smoke_failed`, never `smoke_infra_error`.
- 2.2 Add `infra/claude-managed-settings.json` containing only `{"sandbox":{"bwrapPath":"/usr/local/bin/bwrap"}}`. Copy it in the `Dockerfile` to `/etc/claude-code/managed-settings.json`, owner root, mode 0444. Leave `socatPath` unset and assert `/usr/bin/socat` exists.
- 2.3 In `server/agent-runner-sandbox-config.ts`, check exact content, root ownership and non-writability before a production dispatch. On mismatch refuse the session and report `feature=agent-sandbox`, `op=shim-not-enforced`.
- 2.4 Bind `/etc/claude-code` read-only (mandatory, not `-try`) in `server/agent-outer-wrap.ts` and refresh `infra/agent-outer-wrap-argv.json`.
- 2.5 Extend `infra/sandbox-masked-proc-docker.test.sh`: the real SDK in the built image as uid 1001, with a control arm that removes the admin file and must go red, and an arm proving the unix-deny selector still makes `AF_UNIX` fail.
- 2.6 Extend `infra/sandbox-hardening-contract.sh` to check that the file, the `COPY` line and the outer-wrap bind exist.

### Phase 3: replace the binary-reading guards

- 3.1 Add `apps/web-platform/scripts/cli-model-probe.mjs`: runs a given binary against a loopback mock and prints model, `max_tokens`, effort and alias target per id.
- 3.2 Rewrite Guards 4 to 6 on top of it for both platform binaries, with reviewed alias targets as literals. Point `[2b]` at the same script; without a namespace it prints UNKNOWN.
- 3.3 Replace the static argv pins with a recorded argv: what the vendor builder emits (including `--args` payloads) and what the shim passes on, each pinned to the SDK version.
- 3.4 Move `sandbox-canary.mjs --capture` off its `PATH` shim.

### Phase 4: move the pins

- 4.1 Bump `@anthropic-ai/claude-code` to 2.1.354 and `@anthropic-ai/claude-agent-sdk` to 0.3.354 in `apps/web-platform/package.json`, the `Dockerfile`, `scheduled-marketplace-drift.yml` and the pen-cli manifest. Regenerate both lockfiles after 2026-12-24 18:19 UTC, without an age override.
- 4.2 Update the version literals in the tests listed below. Re-measure before changing a comment that says "measured".
- 4.3 Re-run the sandbox suites, the cron hook denial probe (admin file present, old pin as control), the pen-cli contract probe, and the `fable` alias probe from the launch checklist.
- 4.4 Record results in the `sdk-bump-verified:` trailer.

### Phase 5: record and ship

- 5.1 Addenda to ADR-075 and ADR-079; update the launch skill's `grep` recipes and its "in ONE PR" line.
- 5.2 File the F10 issue: resumed sessions never see updated connected-services, storage or held-file lines. Include the retry cost, that it was measured on a mock, and that third-party text must be fenced as untrusted.
- 5.3 File the PR 2 tracking issue with the phases below.

## Implementation Phases: PR 2 (new branch)

Starts when PR 1 is deployed and the new smoke has passed in production.

- 6.1 Add `claude-opus-5-5=claude-opus-5-6` and `claude-sonnet-5-5=claude-sonnet-5-6` to `AUTOFIX_PAIRS`, retarget every same-tier pair, and update the six places in `model-launch-review.test.ts`.
- 6.2 Add a hold list to `audit-models.sh`, keyed by file and id and naming #12589, for the four workflows and the constraint-scaffold template. `--detect` and `--fix` honour it, print HELD, and fail once the action pin changes.
- 6.3 Run `--fix`, then update the coupled tests and fixtures it does not touch.
- 6.4 Add `effort` to `postAnthropicMessage`'s `outputConfig`, merged with `format`, and set the F5 values.
- 6.5 Add `schema_enforcement_failed` to the known and unusable stops, add the new refusal categories, and parse output only when `stop_reason` is `end_turn` in all four schema callers and `compound-promote.sh`.
- 6.6 Pin the leader's `systemPrompt`, `tools` and `promptVersion` in one memoized step. Do not pin the model. A tool the new code no longer has returns an error result.
- 6.7 Compare the leader loop at `high` and `medium` (operator authorization needed). If `high` hits `max_tokens` and `medium` does not, ship `medium`.
- 6.8 Amend ADR-053, update `plugins/soleur/AGENTS.md` and the expense note, and close #9250.

## Files to Create

- `apps/web-platform/infra/claude-managed-settings.json`
- `apps/web-platform/scripts/cli-model-probe.mjs`
- `apps/web-platform/test/cli-model-probe.test.ts`

## Files to Edit

**PR 1, code and infra**

- `apps/web-platform/Dockerfile`, `apps/web-platform/package.json`, `apps/web-platform/package-lock.json`
- `apps/web-platform/infra/lib/sdk-bash-probe.mjs`, `apps/web-platform/infra/sandbox-hardening-contract.sh`, `apps/web-platform/infra/sandbox-canary-argv.json`, `apps/web-platform/infra/agent-outer-wrap-argv.json`, `apps/web-platform/infra/sentry/issue-alerts.tf`
- `apps/web-platform/server/agent-runner-sandbox-config.ts`, `apps/web-platform/server/agent-outer-wrap.ts`
- `apps/web-platform/scripts/sandbox-canary.mjs`, `apps/web-platform/scripts/lib/sandbox-network-cache-verdict.ts`
- `.github/workflows/scheduled-marketplace-drift.yml`
- `plugins/soleur/skills/pencil-setup/scripts/pen-cli/package.json` and its `package-lock.json`
- `plugins/soleur/skills/model-launch-review/SKILL.md`, `plugins/soleur/skills/model-launch-review/scripts/audit-models.sh`

**PR 1, tests** (under `apps/web-platform/` unless noted)

- `infra/sandbox-masked-proc-docker.test.sh`
- `test/`: `server/inngest/claude-cli-pin-knows-models.test.ts`, `helpers/vendored-bwrap-tail.ts`, `sandbox-vendored-argv-tail.test.ts`, `sdk-bash-probe-parity.test.ts`, `agent-outer-wrap.test.ts`, `sandbox-canary.test.ts`, `claude-pin-lockstep.test.ts`, `adhoc-npm-install-pin-table.test.ts`, `broker-mechanism-spike.test.ts`, `sandbox-network-cache-verdict.test.ts`, `remeasure-sdk-sandbox-network-cache.test.sh`
- `plugins/soleur/test/model-launch-review.test.ts`

**PR 1, records:** ADR-075 and ADR-079 under `knowledge-base/engineering/architecture/decisions/`

**PR 2:** the id sites found by `git grep -lE 'claude-(opus|sonnet)-5-5'` at that time, plus `_cron-shared.ts`, `cron-weekly-release-digest.ts`, `cron-compound-promote.ts`, `agent-on-spawn-requested.ts`, `leader-prompts/constants.ts`, `model-tiers.ts`, `compound-promote-create-arm.ts`, `anthropic-stop-report.ts`, `agent-model-defaults.ts`, `scripts/compound-promote.sh`, ADR-053.

## Observability

```yaml
liveness_signal:
  what: deploy smoke and runtime Bash synthetic, reporting shim evidence gathered inside the sandboxed call
  cadence: every deploy, plus the existing synthetic schedule
  alert_target: Sentry issue to operator email
  configured_in: apps/web-platform/infra/web-bash-synthetic.sh
error_reporting:
  destination: Sentry web-platform, feature=agent-sandbox op=shim-not-enforced
  fail_loud: the session is refused and the smoke verdict is sdk_bash_smoke_failed
failure_modes:
  - mode: the CLI starts a bwrap other than the shim
    detection: in-sandbox probe reports userns_denied, proc_pid_count and extra_fd_count as separate fields
    alert_route: Sentry rule on op=shim-not-enforced
  - mode: admin settings file missing, writable or changed
    detection: pre-dispatch check reports which of content, owner or mode failed
    alert_route: Sentry rule on op=shim-not-enforced
  - mode: pinned CLI does not know a model id
    detection: cli-model-probe in CI returns 32000 tokens for a tier id
    alert_route: required CI check
logs:
  where: Sentry events and the deploy job log
  retention: Sentry project default
discoverability_test:
  command: bash apps/web-platform/infra/sandbox-hardening-contract.sh
  expected_output: "sandbox-hardening-contract:ok"
```

## Architecture Decision (ADR/C4)

### ADR

- Amend ADR-075: the shim is selected by the admin settings file, not by `PATH`, and a session without it is refused.
- Amend ADR-079: shim coverage is proved from inside the call; the argv fixture is captured, not read from the binary.
- PR 2 amends ADR-053 with the 5.6 tiers, efforts and held workflows.

### C4 views

No C4 change. Checked against `model.c4`, `views.c4` and `spec.c4` by listing every actor, system, container and store:

- Human actors: none added. Founder, supporter and correspondent roles are unchanged.
- External systems: Anthropic API and npm registry are already modelled; no new vendor.
- Containers and stores: Agent Runtime and Compute are unchanged; the settings file is part of the image.
- Access relationships: unchanged. The bwrap boundary keeps its meaning.

## Guard Contract

### Guard 1 - shim enforcement

**Property.** Every sandboxed command in a production agent session runs beneath the hardened shim.

**Assembly.** The chokepoint is the `bwrap` binary the CLI starts. It is reached by hosted chat sessions, leader sessions, support sessions and the PDF router, with the outer wrap on or off. Evidence comes from inside the sandbox, so it does not depend on how the binary was found.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the admin settings file from the image | RED |
| 2 | Point `bwrapPath` at `/usr/bin/bwrap` | RED |
| 3 | Keep the file but drop the outer-wrap bind, then run with `AGENT_OUTER_WRAP=1` | RED |
| 4 | Make the probe return without running a Bash call | RED |
| 5 | First Bash call goes through the shim, a second one does not | RED |
| 6 | Make the file writable by uid 1001 | RED |
| 7 | Harness: replace the in-sandbox evidence with the old `PATH` check | RED |
| 8 | Harness, must pass: same JSON with different whitespace in the test's own fixture for the parsed-content check | GREEN |

**Anchor.** The control arm runs the real vendor binary without the file and must observe the bypass, so an edit to our own files cannot make both arms agree.

### Guard 2 - pinned runtimes know the model ids

**Property.** Both pinned binaries send every current model id with its full token budget and reviewed default effort.

**Assembly.** Ids come from the tier files, `agent-model-defaults.ts` and the right-hand side of `AUTOFIX_PAIRS`. The chokepoint is the request body each binary sends.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add an id the binary does not know to a tier file | RED |
| 2 | Empty the id list so that nothing is probed | RED |
| 3 | First id known, second unknown | RED |
| 4 | Change a reviewed alias target | RED |
| 5 | Remove the network namespace | RED |
| 6 | Harness: mock records nothing | RED |
| 7 | Harness: control id `claude-opus-9-9` reports 128000 | RED |
| 8 | Harness, must pass: ids supplied in another order | GREEN |

### Guard 3 - captured sandbox argv

**Property.** The mounts and namespaces the pinned SDK requests, and those the shim passes on, equal the reviewed list for that SDK version.

**Assembly.** The chokepoint is the argv received by the shim and the argv received by the real `bwrap`, including every `--args` payload.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a writable bind to the vendor argv | RED |
| 2 | Capture file is empty | RED |
| 3 | Second `--args` payload carries an extra mount after a clean first | RED |
| 4 | Move the `/proc` mask before the vendor bind | RED |
| 5 | Fixture version differs from the installed SDK | RED |
| 6 | Harness, must pass: different temporary paths and fd numbers | GREEN |

### Guard 4 - held model ids (PR 2)

**Property.** An id left behind on purpose is reported as HELD and nothing else is exempt.

**Assembly.** The chokepoint is the hit list shared by `--detect` and `--fix` in `audit-models.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a stale id to a file that is not held | RED |
| 2 | Add a second stale id to a held file | RED |
| 3 | Change the action pin while the hold remains | RED |
| 4 | Scan returns no files | RED |
| 5 | Harness, must pass: held file with its line moved | GREEN |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Upgrade Soleur to the latest Anthropic 5.6 models: Claude Opus 5.6 (claude-opus-5-6) and Claude Sonnet 5.6 (claude-sonnet-5-6)." | 6.1 to 6.3 | mapped |
| 2 | "the pinned claude-code CLI and Agent SDK must know the new ids before the swap" | Phases 3 and 4 | mapped |
| 3 | "Use the soleur:model-launch-review skill as the per-release checklist (all items" | Research Insights, 4.3, 6.1, 6.2, 6.8 | mapped |
| 4 | "Preserved thinking" | 5.2, 6.6 | mapped |
| 5 | "Thinking is always on" | Checks table: not affected | mapped |
| 6 | "Default effort" | 6.4, 6.7 | mapped |
| 7 | "Thinking summaries" | Checks table: not affected | mapped |
| 8 | "Structured outputs" | 6.5 | mapped |
| 9 | "Safeguards and fallbacks (beta)" | F7, 6.5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phases 1, 3, 4 | "the pinned claude-code CLI and Agent SDK must know the new ids before the swap" | asked |
| Phase 2 | — | inferred — justification: the required pin silently disables tenant sandbox hardening |
| Phase 5 | — | inferred — justification: ADR updates are a plan deliverable, and found problems need a tracking issue |
| 6.1 to 6.8 | asks 1, 3 to 9 | asked |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `plugins/soleur`, `.github`, `scripts`, `knowledge-base`
- Planned files: about 35 in PR 1, about 70 in PR 2 | Estimated changed lines: about 1,500 and 900
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR 1 toolchain and sandbox, PR 2 model swap (F1)

## Acceptance Criteria

### PR 1

- [ ] In the built image, one Bash call through SDK 0.3.354 shows nested userns denied, no pid directories in `/proc` and no unexpected descriptors; the arm without the admin file goes red.
- [ ] The unix-deny selector still makes `AF_UNIX` fail on the new pin, and the invocation without the selector is identified and harmless.
- [ ] A production dispatch with a missing, changed or writable admin file is refused and reported with `op=shim-not-enforced`.
- [ ] The shim still runs with `AGENT_OUTER_WRAP=1`.
- [ ] Both binaries send 128000 tokens and effort medium for every tier id and for both 5.6 ids; `claude-opus-9-9` returns 32000 and high.
- [ ] Aliases resolve to opus 5.6, sonnet 5.6, haiku 5.5 and fable 5.2.
- [ ] No test reads model rows, alias tables or builder source text from a binary.
- [ ] The cron hook denial probe refuses a non-allowlisted command on old and new pins with the admin file present.
- [ ] Every changelog hit from 1.1 has a measured result or a one-line reason in the PR body.
- [ ] `bash apps/web-platform/infra/sandbox-hardening-contract.sh` prints `sandbox-hardening-contract:ok`.
- [ ] Lockfiles resolve 2.1.354 and 0.3.354 with the 3-day floor in force.
- [ ] The F10 issue and the PR 2 tracking issue exist.

### PR 2

- [ ] `audit-models.sh --detect` exits 0 and lists only the held workflow files as HELD.
- [ ] Every direct Sonnet caller sends the F5 effort, and schema callers send `effort` and `format` together.
- [ ] A `schema_enforcement_failed` response is never parsed and is reported in each schema caller.
- [ ] A leader run that spans a prompt change sends the same `system` and `tools` on every turn.
- [ ] `MODEL_PRICING` resolves the Sonnet 5.6 row at 2 / 10 / 0.10 / 2.50.
- [ ] The PR body says `Closes #9250` and `Ref #12589`.

## Test Scenarios

- Given the built image, when the SDK runs Bash, then the in-sandbox evidence shows the shim (integration).
- Given the image without the admin file, when the same probe runs, then the verdict is `sdk_bash_smoke_failed` (integration).
- Given a writable admin file, when a session is dispatched, then it is refused before the SDK starts (unit).
- Given an unknown id, when the model probe runs, then it reports 32000 tokens and the guard fails (integration).
- Given a run on turn 3 and a changed leader module, when turn 4 is sent, then `system` and `tools` equal turn 3's (unit).
- Given a 200 response with `schema_enforcement_failed`, when the digest reads it, then it uses the deterministic fallback and reports the stop (unit).

## Risks

- **The refusal check locks out every session if the image is wrong.** The deploy smoke runs in the canary container first, and rollback is the previous image.
- **More approval prompts after the bump.** Task 1.2 measures this. A visible increase goes to the CPO before merge.
- **Aliases move with the bump.** Plugin agents that say `opus` or `sonnet` reach 5.6 in PR 1. Prices match and both ids are known.
- **2.1.354 is new.** The release-age floor holds; 2.1.355 would need the probes repeated.

## Domain Review

**Domains relevant:** Engineering, Product, Legal, Finance

### Engineering

**Status:** reviewed
**Assessment:** CTO ruled F1 to F10 and corrected three facts: the shim detectors, the outer wrap, and two missed Sonnet callers.

### Legal

**Status:** reviewed (by the planner, no CLO ruling needed)
**Assessment:** same processor and data categories. The 30-day retention that Opus 5.6 requires matches the published "up to 30 days".

### Finance

**Status:** reviewed (by the planner)
**Assessment:** prices are unchanged. Sonnet 5.6 may cost about 10% more per task; the cron fleet row in `expenses.md` is $516 a month across models, so PR 2 re-reads it after two weeks.
