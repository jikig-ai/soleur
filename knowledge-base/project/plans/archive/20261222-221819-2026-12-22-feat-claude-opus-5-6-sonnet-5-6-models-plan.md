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

## Enhancement Summary

**Deepened:** 2026-12-22. **Reviewers:** CTO, CPO, security, architecture, simplicity, observability, test design, learnings, an advisor consult and a fact check.

1. The work became three PRs, so sandbox enforcement ships on the old pin before the bump.
2. `shim_bypassed` is a reason under an existing verdict. As a new verdict it would have been recorded as an infra error and paged nobody.
3. The descriptor check cannot run through the SDK in the smoke, so it moved to the docker suite.
4. The smoke and the suite no longer give the SDK the shim on `PATH`. Otherwise PR 1a would stay green with the admin file deleted.

## Overview

Move Soleur from Opus 5.5 and Sonnet 5.5 to `claude-opus-5-6` and `claude-sonnet-5-6`. The first Claude Code release that knows both ids is 2.1.354 (Agent SDK 0.3.354), so the pins move first.

**That bump is the risky part.** From 2.1.346 the CLI starts the system `bwrap` and ignores `PATH`. Our sandbox hardening is a `bwrap` shim found through `PATH`, so the bump would switch it off while every current check stays green.

The work ships as three PRs:

| PR | Content | Can merge |
|---|---|---|
| **1a (this branch)** | Shim selected by an admin settings file, proof that it ran, refusal without it. Pins and ids unchanged. | When green |
| **1b** | CLI 2.1.354 and SDK 0.3.354, plus guards that can read them. Ids stay on 5.5, but the `opus` and `sonnet` aliases move to 5.6. | After 1a has passed one real deploy, and not before 2026-12-24 18:19 UTC |
| **2** | The id swap, explicit effort, the new stop reason, a pinned leader prompt. | After 1b is live |

Rulings F1 to F10 and G1 to G8 are in `knowledge-base/project/specs/feat-one-shot-claude-5-6-models/decision-challenges.md`. The branch has no spec, so `lane` defaults to cross-domain.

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
- 0.3.321 honours the admin file too, and the file beats `PATH`: pointing it at `/usr/bin/bwrap` bypasses a shim that is first on `PATH`. PR 1a can therefore be tested on the current pin.
- A descriptor opened above the CLI never reaches `bwrap`, with or without the shim.
- `SOLEUR_BWRAP_SECCOMP_BPF` reached the shim in 3 of its 4 invocations on 0.3.354 (2 of 2 on 0.3.321). The fourth is unidentified (task 1b.3).
- `measureShimAndFilter` in `infra/lib/sdk-bash-probe.mjs` and `probeAgentSandboxHardening` in `server/agent-runner-sandbox-config.ts` look for the shim on `PATH`, not at what started. The deploy smoke would report `pass`, and it never blocks a deploy anyway (`run_sdk_bash_smoke || true` in `infra/ci-deploy.sh`).
- Seven test harnesses and probes also put a shim first on `PATH` and would silently test the system `bwrap` (task 1b.6).
- Vendor docs: `sandbox.bwrapPath` is read from every admin source, and a higher-ranked source wins. Task 1b.1 measures whether any source other than our file can apply in our sessions.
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

Filtered by risk words, not read line by line; task 1b.2 finishes the read.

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
- A standalone model probe and a network namespace: the existing stub covers them (G4).
- A boot-time effect probe: the deploy gate tests the same image (G2).
- Replacing `/usr/bin/bwrap`: the C4 render and outer wrap use that path on purpose.

## Open Code-Review Overlap

None. 200 open code-review issues were searched for 15 of the planned files.

## User-Brand Impact

**If this lands broken, the user experiences:**

- PR 1a and 1b: a Command Center chat whose Bash calls all fail, or a session refused at start.
- PR 1b: more approval cards. An unanswered card times out after 5 minutes.
- PR 2: a leader run that dies partway after spending the founder's credits, through a changed prompt or a turn that hits its 4,096-token limit.

**If this leaks, the user's data is exposed via:** a sandboxed command in another tenant's session reading this user's `/proc/<pid>/environ`, including API keys, because the shim was skipped. The server's own process runs under the same uid, so its secrets are in scope of the same read, above all `SUPABASE_SERVICE_ROLE_KEY`, which reads every user's data. Whether that read works without the shim is not measured; the conservative reading is that it does.

**Founder's own key:** later auto-compact arrives with the pin (1b), and about 10% more cost per task with Sonnet 5.6 (2). Session caps stay at $2 and $5, so a session may reach its cap sooner. Task 1b.4 bounds this. In PR 1a a refused auto-routed message still costs one small Haiku routing call per try.

**Accepted window:** if the shim is bypassed in production while the file is still correct, the runtime synthetic pages by email within 15 minutes, but sessions continue until someone acts; nothing bounds that time. New sessions can be paused with the `new-sessions-paused` flag, and the fix is a deployed revert (runbook, "Rollback for a bypassed shim"). The trigger is the first `shim_bypassed` reason. PR 1b closes the same gap at deploy time.

**Brand-survival threshold:** single-user incident

**Not covered:** support chat shows its own generic fallback text during a pause, and is left as it is. A first analysis skipped during a pause does not run later by itself and the page does not say so; the `agent-sessions-paused-gate` rows with `feature=repo-setup` name the affected users of a shim refusal. A pause by flag logs its skips below the shipped level, so those users are not listed anywhere. A pause for a bypass shows the maintenance text, which promises "a few minutes".

CPO sign-off is recorded under Domain Review. `soleur:engineering:review:user-impact-reviewer` runs at review.

## Implementation Phases: PR 1a (this branch)

Containment rule for every probe in all three PRs: no external network, dummy key, `HOME` masked, root read-only, never a credentialed shell. Paths are under `apps/web-platform/` unless noted. Write the failing test before each change.

- **1a.1 Evidence.** In `infra/lib/sdk-bash-probe.mjs`, replace the `PATH` lookup with evidence from inside the call: nested `unshare` fails with EPERM, and `/proc` shows no pid directory. Export the commands from `scripts/sandbox-canary.mjs` and reuse its classifiers.
  - The SDK child gets a `PATH` without the shim, so only the admin file can select it.
  - The stub issues two Bash calls with separate nonces, and the verdict needs evidence from both.
  - If any field shows no hardening, emit `verdict=sdk_bash_smoke_failed` with `reason="shim_bypassed userns_denied=<0|1> proc_pid_count=<n>"`, decided before the `coverage_replay_only` hold. Missing or unreadable evidence, including a missing `unshare` binary, is `smoke_infra_error` with `shim_evidence_missing`.
  - Keep both coverage literals, which host scripts treat as closed enums. A pass reports `reason="ok evidence=in_sandbox"`.
  - Test the probe's real output through `sdk_bash_map_result`, `run_sdk_bash_smoke` and `web-bash-synthetic.sh`: one failure row, a soak reset, one `/fail` ping. It pages but does not block in this PR.
- **1a.2 Admin file.** Add `infra/claude-managed-settings.json` containing only `{"sandbox":{"bwrapPath":"/usr/local/bin/bwrap"}}`.
  - Re-include it by exact path in `.dockerignore`, which excludes `infra/`.
  - Copy it in the `Dockerfile` to `/etc/claude-code/managed-settings.json`, owner root, mode 0444.
  - After `USER soleur`, a `RUN` step asserts content, owner, mode, that uid 1001 cannot write it, and that `/usr/bin/socat` exists. A bad image then cannot be built.
- **1a.3 Refusal.** Add a pure check over injected path, stat and access results. It returns the failed field: `content`, `owner`, `mode`, `extra_dir` (`managed-settings.d` exists) or `unreadable`.
  - `probeAgentSandboxHardening` uses it instead of the `PATH` lookup and exposes `shimEnforced`. `buildAgentQueryOptions` refuses in production on that field, not on `ok`, which also covers unused filter variants.
  - Cache only a passing result. A failure is checked again at the next dispatch, so a transient read error cannot lock out the process.
  - Report with `reportSilentFallback(null, …)`, `feature=agent-sandbox`, `op=shim-not-enforced` and a `check` tag. The first argument must be the literal `null`: an `Error` is deduplicated behind the logger's own event and never matches the alert. Report once at boot, then on refusals at most once per 5 minutes.
  - `buildAgentSandboxConfig` stays unchanged, because OpenCode uses it too.
- **1a.4 Message.** Throw a typed error and handle it in both error ladders of `server/cc-dispatcher.ts` (Sentry mirror and client frame), in the `server/agent-runner.ts` catch, and in `server/error-sanitizer.ts`, with no second Sentry event.
  - The client frame sits above the generic `else`, which would clear the saved `session_id`.
  - The error text must not contain `bwrap`, `unshare` or `seccomp`, or the startup classifier tags it as another failure.
  - Copy: "Agent sessions are paused because of a problem on our side. No agent ran, and your work is safe. Please try again later."
- **1a.5 Outer wrap.** Emit a literal `--ro-bind /etc/claude-code`, without the throwing `req()` helper, and let the existing spawn preflight refuse a missing source. Inject the source in tests, in the realized-isolation probe and in `runOuterSmoke`. Refresh `infra/agent-outer-wrap-argv.json`. The flag stays off.
- **1a.6 Docker suite.** In `infra/sandbox-masked-proc-docker.test.sh`, install the file as root in the existing image-build container, with source, destination and mode parsed from the Dockerfile's `COPY` line. A bind mount would keep the checkout's owner and mode.
  - Evidence arm: no shim on `PATH`, file present. Control arms: file removed, and file pointing at `/usr/bin/bwrap` with the shim first on `PATH`. Both must report the bypass.
  - Second-call arm: the target uses the shim for the first call and the system `bwrap` for the second.
  - Descriptor arm: `bwrapPath` names a planter that opens fd 7 and runs the shim (must read closed) or the system `bwrap` (must read open).
  - Extract the Dockerfile's assertion and run it once green, then red for wrong content, owner, mode, a writable directory and an extra directory.
  - Raise `MIN_ASSERTIONS`. (A check in `infra/sandbox-hardening-contract.sh` was removed in review, CS-2: the `Dockerfile` assertion covers it.)
- **1a.7 Alerts and records.** Add a Sentry alert for `op=shim-not-enforced` that fires on the first event, with a contract test that reads the emitted constant and a real-logger test. Extend `incident_cause` of the Better Stack alert `faithful_canary_sandbox_broken` and the runbook: `shim_bypassed` means at least one Bash call ran without isolation; the runbook's rollback section says what to do.
  - Amend ADR-075 and ADR-079. File the tracking issues for PR 1b, PR 2 and F10 (resumed sessions never see updated context; measured on a mock only).
- **1a.8 Image build.** Build the runner target from the `apps/web-platform` context once before merge, because CI never builds it.
## Implementation Phases: PR 1b

Develop against 0.3.354 and 2.1.354 unpacked outside the repo, with the current pins as control. New-pin assertions land in the same commit as the pins.

- **1b.1 Settings precedence (blocking).** On both pins, measure whether a settings source ranked above our file can apply in our sessions, using the production env.
  - A custom base URL skips the relevant fetch and gives a false "safe", so intercept the API host offline with a test certificate and include a positive control.
  - Strings in the new binary suggest that having an admin file may already block other sources. That is not a measurement, so add no sign-in keys to the file before this result.
  - PR 1b does not merge while the answer is yes. Confirmed detail goes to a private GitHub security advisory, never to this repository.
- **1b.2 Changelog.** Read 2.1.322 to 2.1.354 line by line for *prompt, permission, callback, trust, skip, allow, sandbox*. Measure each hit that reaches us, including 2.1.347 and 2.1.341.
- **1b.3 Selector.** Identify the shim invocation that ran without `SOLEUR_BWRAP_SECCOMP_BPF`. If it wraps a user command, fix that before merge.
- **1b.4 User-visible change.** Replay a fixed set of common read-only commands on both pins and count approval cards. A command that newly asks blocks the merge until it is safely allowlisted or the CPO accepts it. Bound the auto-compact cost and state whether the session caps stay.
- **1b.5 Model guards.** Expose request bodies from `test/helpers/anthropic-stub.ts` and rewrite Guards 4 to 6 on it for both platform binaries. Reviewed literals carry each alias target and its default effort. `[2b]` in `audit-models.sh` prints "not measured here" and names the test.
- **1b.6 Harnesses.** Extend `doCapture` and the docker suite's `rec-bwrap` arm to record the vendor argv, every `--args` payload and the shim's output, then delete the builder-text scanners.
  - Move the seven `PATH`-shim harnesses to a root-owned dispatcher that CI installs. It runs a per-test target, exits non-zero when none is set, and never ships in the image or on a developer machine.
- **1b.7 Pins.** After 2026-12-24 18:19 UTC, bump both packages in `package.json`, the `Dockerfile`, `scheduled-marketplace-drift.yml` and the pen-cli manifest, and regenerate both lockfiles without an age override. Update or mark historical every hit of `git grep -E '2\.1\.321|0\.3\.321'` outside `knowledge-base`.
- **1b.8 Re-measure.** Sandbox suites, the cron hook denial probe with the admin file present, the cron-spawn-isolation Phase 0 probe, one sandboxed Bash turn followed by host git on that workspace (the vendor's mount anchor once broke host git, #13347), the pen-cli contract probe, and the `fable` alias probe. Record results in the `sdk-bump-verified:` trailer.
- **1b.9 Gate.** In `infra/ci-deploy.sh`, `shim_bypassed` alone sets `CANARY_HEALTHY=false`. The call site needs its own return path, because `|| true` swallows every verdict today. It matches `sdk_bash_smoke_failed` plus the reason prefix `shim_bypassed`. Enable it only after a deploy-status record shows `verdict=pass` with `evidence=in_sandbox`, and only from the #10548 soak that PR 1a restarted (new ledger stamp `sdk-bash-smoke-shim`). Other verdicts stay non-blocking.
- **1b.10 Send the pause code.** Add `errorCode: "agent_sessions_paused"` to the two refusal frames (`agent-runner.ts`, `cc-dispatcher.ts`). PR 1a only teaches the client the code, because a tab opened before that release drops a frame with an unknown code.

## Implementation Phases: PR 2

- **2.1** Add `claude-opus-5-5=claude-opus-5-6` and `claude-sonnet-5-5=claude-sonnet-5-6` to `AUTOFIX_PAIRS`, retarget every same-tier pair, and update the six places in `model-launch-review.test.ts`.
- **2.2** Add a `HELD` list of `path=id` entries to `audit-models.sh`, naming #12589, for the four workflows and the constraint-scaffold template. `--detect` and `--fix` skip them and print HELD. Note beside `KNOWN_ACTION_PINS` that a new pin lifts the hold.
- **2.3** Run `--fix`, then update the coupled tests and fixtures it does not touch.
- **2.4** Add `effort` to `postAnthropicMessage`'s `outputConfig`, merged with `format`, and set the F5 values: `high` for the leader loop, the compound-promote cluster call and `scripts/compound-promote.sh`; `medium` for the digest, the draft edit and the create arm. The eval harness keeps the model default, so its scores do not compare across the swap.
- **2.5** Add `schema_enforcement_failed` to the known and unusable stops, add the new refusal categories, and parse output only when `stop_reason` is `end_turn` in every schema caller and in `scripts/compound-promote.sh`.
- **2.6** Pin the leader run. After the kill-switch check, memoize `systemPrompt`, `tools`, `promptVersion` and the rendered first user message in one step, and build the request, `allowedTools` and `prompt_version` from it.
  - A run whose first turn was memoized before this step existed picks up the step on replay. Update the leader loop's step census in the same PR, and read no clock in the replayed body.
  - Do not pin the model. A pinned tool that the new code dropped returns an error result.
  - PR 2 changes no leader prompt or tool, because runs in flight at that deploy capture the new code's text.
- **2.7** Compare 5.5 and 5.6, once spending is authorized (at most about $15.30):
  - Leader loop at `high` and `medium`. If `high` hits `max_tokens` and `medium` does not, ship `medium`.
  - 12 Command Center tasks per model, each capped at $0.50, covering a Bash call, an approval, a resumed session and a PDF. No new failed run, refusal, `max_tokens` stop or missing approval. Rerun a regression twice; a repeat holds that surface on 5.5. This catches breakage and does not rank quality.
  - Without authorization, hosted chat and the leader loop stay on 5.5 and the rest ships. Holding the leader loop needs its own model constant, `MODEL_PRICING` row and `HELD` entry.
- **2.8** Amend ADR-053 and ADR-042, update `plugins/soleur/AGENTS.md`, the launch skill and the expense note, and close #9250.

## Files to Create

- PR 1a: `apps/web-platform/infra/claude-managed-settings.json`, `apps/web-platform/test/sentry-shim-not-enforced-alert-op-contract.test.ts`, `apps/web-platform/test/shim-not-enforced-sentry-path.test.ts`
- PR 1b: `apps/web-platform/test/helpers/bwrap-dispatcher.sh`

## Files to Edit

**PR 1a** (under `apps/web-platform/`)

- `Dockerfile`, `.dockerignore`
- `infra/lib/sdk-bash-probe.mjs`, `infra/sdk-bash-verdict.sh`, `infra/ci-deploy.sh`, `infra/web-bash-synthetic.sh`, `infra/sandbox-hardening-contract.sh`, `infra/agent-outer-wrap-argv.json`, `infra/sentry/issue-alerts.tf`, `infra/sentry/alert-reference.json`, `infra/betterstack-logs-alerts.tf`
- `scripts/sandbox-canary.mjs`
- `server/agent-runner-sandbox-config.ts`, `server/agent-runner-query-options.ts`, `server/agent-outer-wrap.ts`, `server/cc-dispatcher.ts`, `server/agent-runner.ts`, `server/error-sanitizer.ts`
- Suites: `infra/sandbox-masked-proc-docker.test.sh`, `infra/web-bash-synthetic.test.sh`, `infra/ci-deploy-test-03-sdk-bash-smoke-state.sh`
- Tests in `test/`: `sdk-bash-probe-parity`, `sdk-bash-probe-runtime`, `bwrap-shim`, `agent-sandbox-seccomp-selector`, `agent-outer-wrap`, `agent-runner-query-options` (all `.test.ts`)
- ADR-075 and ADR-079 under `knowledge-base/engineering/architecture/decisions/`, and the runbook `canary-probe-set.md`

**PR 1b** (under `apps/web-platform/` unless noted)

- `package.json`, `package-lock.json`, `Dockerfile`, `infra/ci-deploy.sh`, `infra/sandbox-canary-argv.json`, `infra/sandbox-masked-proc-docker.test.sh`, `scripts/lib/sandbox-network-cache-verdict.ts`
- Scripts that capture in the image: `scripts/sandbox-canary.mjs`, `scripts/sandbox-canary-verify-in-image.sh`, `scripts/plugin-root-propagation-verify-in-image.sh`, `scripts/plugin-root-sandbox-propagation-probe.mjs`
- Harnesses in `test/`: `sandbox-proc-mask-runtime`, `sandbox-credential-deny-runtime`, `sandbox-credential-deny-argv`, `sandbox-wrapped-command-runtime`, `agent-sandbox-credential-deny-behavioural` (all `.test.ts`), `helpers/netns-egress-harness.mts`
- Guards in `test/`: `helpers/anthropic-stub.ts`, `helpers/vendored-bwrap-tail.ts`, `sandbox-vendored-argv-tail.test.ts`, `server/inngest/claude-cli-pin-knows-models.test.ts`, `server/inngest/cron-spawn-isolation.test.ts`, `sandbox-startup-classifier.test.ts`, `claude-pin-lockstep.test.ts`, `adhoc-npm-install-pin-table.test.ts`, `broker-mechanism-spike.test.ts`, `sandbox-network-cache-verdict.test.ts`, `remeasure-sdk-sandbox-network-cache.test.sh`
- `.github/workflows/ci.yml`, `.github/workflows/scheduled-marketplace-drift.yml`
- `plugins/soleur/AGENTS.md`, `plugins/soleur/skills/model-launch-review/SKILL.md` and its `scripts/audit-models.sh`, `plugins/soleur/test/model-launch-review.test.ts`, `plugins/soleur/skills/pencil-setup/scripts/pen-cli/package.json` and `package-lock.json`

**PR 2:** every id site found by `git grep -lE 'claude-(opus|sonnet)-5-5'` at that time except the `HELD` files, plus `_cron-shared.ts`, `cron-weekly-release-digest.ts`, `cron-compound-promote.ts`, `agent-on-spawn-requested.ts` and its `agent-on-spawn-requested-leader-loop.test.ts`, `compound-promote-create-arm.ts`, `anthropic-stop-report.ts`, `scripts/compound-promote.sh`, `audit-models.sh`, ADR-042, ADR-053.

## Infrastructure (IaC)

### Terraform changes

One new `sentry_alert` in the existing root `apps/web-platform/infra/sentry/`, and new text in one existing Better Stack alert. No new provider, variable or secret. The admin settings file is part of the container image.

### Apply path

`apply-sentry-infra.yml` applies the Sentry alert on merge, and `apply-web-platform-infra.yml` applies the Better Stack text. The image ships through the normal canary deploy, with no extra downtime. `ci-deploy.sh`, `sdk-bash-verdict.sh` and `web-bash-synthetic.sh` live on the hosts, so two applies deliver them on merge: `apply-deploy-pipeline-fix.yml` for `ci-deploy.sh` and `cat-deploy-state.sh`, `apply-web-platform-infra.yml` for the other two.

### Distinctness / drift safeguards

The alert follows `masked_dir_precreate_failed`, including `ignore_changes = [environment]` with `frequency_minutes = 56`, which no other rule uses.

### Vendor-tier reality check

Same resource type and tier as the existing alerts.

## Encryption Posture

Detection fires on `issue-alerts.tf`. There is no new store and no new connection; this records the unchanged one.

```yaml
at_rest: []
in_transit:
  - connection: "web server -> Sentry ingest (existing)"
    enforced_at: "apps/web-platform/sentry.server.config.ts (existing Sentry SDK client)"
    tls: "HTTPS / TLS >= 1.2"
    cert_verification: on
    does_not_defend: "a leaked Sentry credential, which would expose event metadata"
    disclosed_as: "not-publicly-claimed"
```

## Observability

```yaml
liveness_signal:
  what: deploy smoke and runtime Bash synthetic, reporting shim evidence gathered inside the sandboxed call
  cadence: every deploy, plus the existing synthetic schedule
  alert_target: Better Stack email (log alert faithful_canary_sandbox_broken, heartbeat web_bash_synthetic)
  configured_in: apps/web-platform/infra/web-bash-synthetic.sh
error_reporting:
  destination: Sentry web-platform, feature=agent-sandbox op=shim-not-enforced
  fail_loud: the session is refused with a plain message, and a bypass seen by the smoke pages
failure_modes:
  - mode: the CLI starts a bwrap other than the shim
    detection: in-sandbox probe reports userns_denied and proc_pid_count under reason shim_bypassed
    alert_route: journald to Better Stack faithful_canary_sandbox_broken (deploy smoke), heartbeat /fail (runtime synthetic)
  - mode: admin settings file missing, writable or changed
    detection: the per-process check reports which of content, owner, mode, extra_dir or unreadable failed
    alert_route: Sentry rule on op=shim-not-enforced
  - mode: pinned CLI does not know a model id
    detection: claude-cli-pin-knows-models.test.ts sees 32000 tokens for a tier id
    alert_route: required CI check
logs:
  where: Sentry events, the deploy-status ledger and Better Stack logs
  retention: each vendor's project default
discoverability_test:
  command: bash apps/web-platform/infra/sandbox-hardening-contract.sh
  expected_output: "sandbox-hardening-contract:ok"
```

## Architecture Decision (ADR/C4)

### ADR

- Amend ADR-075: the shim is selected by the admin settings file, not by `PATH`, and a session without it is refused.
- Amend ADR-079: shim coverage is proved from inside the call (1a); `shim_bypassed` gates a deploy, and the argv fixture is captured, not read from the binary (1b).
- PR 2 amends ADR-053 with the 5.6 tiers, efforts and held workflows, and ADR-042 with the pinned leader prompt.

### C4 views

No C4 change. Checked against `model.c4`, `views.c4` and `spec.c4` by listing every actor, system, container and store:

- Human actors: none added. Founder, supporter and correspondent roles are unchanged.
- External systems: Anthropic API and npm registry are already modelled; no new vendor.
- Containers and stores: Agent Runtime and Compute are unchanged; the settings file is part of the image.
- Access relationships: unchanged. The bwrap boundary keeps its meaning.

## Guard Contract

### Guard 1 - shim enforcement

**Property.** Every sandboxed command in a production agent session runs beneath the hardened shim.

**Assembly.** The chokepoint is the `bwrap` binary the CLI starts. Every production user session with a sandbox is built by `buildAgentQueryOptions`, where the refusal sits. The smoke and synthetic probes call the SDK directly and measure the effect instead. Evidence comes from inside the sandbox, so it does not depend on how the binary was found. The PDF router calls the SDK with no tools and no sandbox, so it never starts `bwrap`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the admin settings file: the image build and the refusal check both fail | RED |
| 2 | Point `bwrapPath` at `/usr/bin/bwrap` | RED |
| 3 | Drop the outer-wrap bind: the file is not visible inside the wrap | RED |
| 4 | File intact, but the CLI ignores `bwrapPath` (1b, new pin) | RED |
| 5 | First Bash call goes through the shim, a second one does not | RED |
| 6 | Make the file or its directory writable by uid 1001, or add `managed-settings.d` | RED |
| 7 | The nonce comes back with one unhardened field: the verdict must be a failure, not an infra error | RED |
| 8 | Harness: the probe returns without running a Bash call | RED |
| 9 | Harness: replace the in-sandbox evidence with the old `PATH` check | RED |
| 10 | Harness, must pass: the same JSON with different whitespace | GREEN |

**Anchor.** A control arm with no shim must make each evidence field flip on its own (userns allowed, pid directories visible, and in the docker suite the planted descriptor open). A field that does not flip leaves the verdict. In 1b the control is the new pin without the file.

### Guard 2 - pinned runtimes know the model ids

**Property.** Both pinned binaries send every current model id with its full token budget and reviewed default effort.

**Assembly.** Ids come from the tier files, `agent-model-defaults.ts`, the right-hand side of `AUTOFIX_PAIRS` and every reviewed alias target. The chokepoint is the request body each binary sends.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add an id the binary does not know to a tier file | RED |
| 2 | Empty the id list so that nothing is probed | RED |
| 3 | First id known, second unknown | RED |
| 4 | Change a reviewed alias target | RED |
| 5 | Drop an alias target from the probed set | RED |
| 6 | Harness: the stub receives no request, or the binary is missing in CI | RED |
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
| 3 | Make the hold match every id in a held file | RED |
| 4 | Harness, must pass: held file with its line moved | GREEN |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Upgrade Soleur to the latest Anthropic 5.6 models: Claude Opus 5.6 (claude-opus-5-6) and Claude Sonnet 5.6 (claude-sonnet-5-6)." | 2.1 to 2.3 | mapped |
| 2 | "the pinned claude-code CLI and Agent SDK must know the new ids before the swap" | 1b.5, 1b.7 | mapped |
| 3 | "Use the soleur:model-launch-review skill as the per-release checklist (all items" | Research Insights, 1b.8, 2.1, 2.2, 2.8 | mapped |
| 4 | "Preserved thinking" | 1a.7 (F10 issue), 2.6 | mapped |
| 5 | "Thinking is always on" | Checks table: not affected | mapped |
| 6 | "Default effort" | 2.4, 2.7 | mapped |
| 7 | "Thinking summaries" | Checks table: not affected | mapped |
| 8 | "Structured outputs" | 2.5 | mapped |
| 9 | "Safeguards and fallbacks (beta)" | F7, 2.5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| 1a.1 to 1a.8 | — | inferred — justification: the required pin silently disables tenant sandbox hardening, so enforcement must ship before it |
| 1b.1, 1b.3, 1b.9 | — | inferred — justification: the bump must not weaken tenant isolation |
| 1b.2, 1b.4 to 1b.8 | "the pinned claude-code CLI and Agent SDK must know the new ids before the swap" | asked |
| 2.1 to 2.8 | asks 1 and 3 to 9 | asked |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `plugins/soleur`, `.github`, `scripts`, `knowledge-base`
- Planned files: about 36 in PR 1a, 40 in PR 1b, 70 in PR 2 | Estimated changed lines: about 900, 1,200 and 900
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR 1a enforcement, PR 1b pins and guards, PR 2 model swap (F1, G6)

## Acceptance Criteria

### PR 1a

- [x] In the docker suite, with no shim on `PATH`, two Bash calls through the real SDK show nested userns denied and no pid directories. Each control arm reports the bypass, and each field flips on its own.
- [x] The planted descriptor reads closed through the shim and open through the system `bwrap`.
- [x] A bypass yields `sdk_bash_smoke_failed` with reason `shim_bypassed` from the probe through to the alert query and the heartbeat, and does not block the deploy.
- [x] The Dockerfile assertion goes red for wrong content, owner, mode, a writable directory and an extra directory, and the full runner image builds from the branch.
- [x] A production dispatch is refused for each single fault, with the failed field in the report. A later good read lifts the refusal. OpenCode sessions are unaffected.
- [x] The refusal sends one tagged event that matches the alert, and no second event.
- [x] The refusal message appears on both the Command Center and `agent-runner` paths, and the Command Center path keeps `session_id`.
- [x] The outer-wrap argv contains the bind, the file is readable and identical inside the wrap, and a missing source is refused.
- [x] `bash apps/web-platform/infra/sandbox-hardening-contract.sh` prints `sandbox-hardening-contract:ok`.
- [x] Issues exist for PR 1b, PR 2 and F10. (#14551 tracks both PRs, #14552 is F10.)
- [ ] After deploy, the production smoke reports `pass` with `evidence=in_sandbox`.

### PR 1b

- [ ] No settings source other than our file can change the sandbox binary or add a hook in our sessions on 0.3.354, shown with a positive control.
- [ ] The new pin without the file is reported as `shim_bypassed` and blocks the canary; every other smoke verdict does not block.
- [ ] The unix-deny selector still makes `AF_UNIX` fail, and the invocation without the selector is identified and harmless.
- [ ] Both binaries send 128000 tokens and effort medium for every tier id and both 5.6 ids; `claude-opus-9-9` returns 32000 and high.
- [ ] Aliases resolve to opus 5.6, sonnet 5.6, haiku 5.5 and fable 5.2.
- [ ] No test reads model rows, alias tables or builder text from a binary, and every shim harness fails if its recorder saw no call.
- [ ] The cron hook denial probe refuses a non-allowlisted command on both pins with the admin file present.
- [ ] No common read-only command newly asks for approval, or the CPO accepted it. The auto-compact cost effect is stated.
- [ ] Every changelog hit has a measured result or a one-line reason in the PR body.
- [ ] Lockfiles resolve 2.1.354 and 0.3.354 with the 3-day floor in force.

### PR 2

- [ ] `audit-models.sh --detect` exits 0 and lists only the held files as HELD.
- [ ] Every direct Sonnet caller except the credit probe sends the F5 effort, and schema callers send `effort` and `format` together.
- [ ] A `schema_enforcement_failed` response is never parsed and is reported in each schema caller.
- [ ] A leader run that spans a prompt change sends the same `system`, `tools` and first message on every turn, including when turn 1 was memoized before the pin step existed.
- [ ] `MODEL_PRICING` resolves the Sonnet 5.6 row at 2 / 10 / 0.10 / 2.50.
- [ ] The comparison in 2.7 passed, or hosted chat and the leader loop are held on 5.5.
- [ ] The PR body says `Closes #9250` and names #12589 as related.

## Test Scenarios

- Given the real SDK, the admin file and no shim on `PATH`, when Bash runs twice, then the in-sandbox evidence shows the shim (integration).
- Given the file removed or pointing at `/usr/bin/bwrap`, when the same probe runs, then the reason is `shim_bypassed` (integration).
- Given a writable admin file, when a session is dispatched, then it is refused before the SDK starts and `session_id` is kept (unit).
- Given an unknown id, when the model guard runs, then it reports 32000 tokens and fails (integration, 1b).
- Given a run on turn 3 and a changed leader module, when turn 4 is sent, then `system`, `tools` and the first message equal turn 3's (unit, 2).
- Given a 200 response with `schema_enforcement_failed`, when the digest reads it, then it uses the deterministic fallback and reports the stop (unit, 2).

## Risks

- **The refusal could lock out every session if the image is wrong.** The build-time assertion blocks such an image. The deploy smoke only pages until 1b.9.
- **CI does not build the runner image.** A `COPY` that `.dockerignore` excludes would first fail at release, so task 1a.8 builds the runner target before merge.
- **Aliases move with the bump.** Plugin agents that say `opus` or `sonnet` reach 5.6 in PR 1b. Prices match and both ids are known.
- **2.1.354 is new.** The release-age floor holds; 2.1.355 would need the probes repeated.
- **`AGENT_OUTER_WRAP=1` must stay off** until the inner sandbox is shown to start under it.
- **Precedent:** the shim `COPY` and `.dockerignore` re-include follow `infra/bwrap-shim/bwrap`; the alert follows `masked_dir_precreate_failed`; the typed error follows `RepoNotReadyError`. Selecting a binary through admin settings has no precedent here.

## Domain Review

**Domains relevant:** Engineering, Product, Legal, Finance

### Engineering

**Status:** reviewed
**Assessment:** CTO ruled F1 to F10 and G1 to G8. The reviews led to the third PR, the build-time assertion, the private measurement in 1b.1 and the reuse of existing harnesses.

### Product

**Status:** reviewed
**Assessment:** CPO signed off PR 1a and 1b on condition that the refusal message, the approval-card bar and the founder-key cost are in the plan; they are (1a.4, 1b.4, User-Brand Impact). PR 2 needs a fresh sign-off once 2.7 has run or the surfaces are held. No UI file changes, so no wireframe is needed.

### Legal

**Status:** reviewed (by the planner, no CLO ruling needed)
**Assessment:** same processor and data categories. The 30-day retention that Opus 5.6 requires matches the published "up to 30 days".

### Finance

**Status:** reviewed (by the planner)
**Assessment:** prices are unchanged. Sonnet 5.6 may cost about 10% more per task; the cron fleet row in `expenses.md` is $516 a month across models, so PR 2 re-reads it after two weeks.

## Addendum: 2026-12-23 (#14551)

- **"Accepted window".** Reverting the change is not the only way out. The runbook (`canary-probe-set.md`, "Rollback for a bypassed shim") also has a case where the fix is to redeploy `main`.
- **Task 2.7.** The owner approved the comparison spend on 2026-12-22: at most about $15.30 (#14563).
