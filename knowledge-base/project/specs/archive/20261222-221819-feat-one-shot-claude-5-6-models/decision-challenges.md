# Decision challenges: Claude Opus 5.6 and Sonnet 5.6

Evidence for every row is in the plan's `## Research Insights`.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| F1 delivery shape | technical | Ruled by CTO agent, 2026-12-22: enforcement and pins separate from the id swap, which carries F5, F6 and F8 - a sandbox change and a model change must be revertable separately. Amended by G6 to three PRs. |
| F2 pin version | technical | Ruled by CTO agent, 2026-12-22: claude-code 2.1.354 / agent-sdk 0.3.354 - every measurement was taken on it; moving to .355 means repeating the probes. |
| F3 bwrap shim | technical | Ruled by CTO agent, 2026-12-22: bake a root-owned `/etc/claude-code/managed-settings.json` with only `sandbox.bwrapPath`, refuse production agent sessions when it is missing or wrong, and prove the shim ran with evidence from inside the call - the only route measured to work. |
| F4 binary guards | technical | Ruled by CTO agent, 2026-12-22: a mock-API probe replaces Guards 4, 5, 6 and `[2b]`; a behavioural argv capture replaces the static argv pins - the new bundle is bytecode, so text matching is blind. Amended by G4. |
| F5 effort | technical | Ruled by CTO agent, 2026-12-22: `high` for the leader loop, the compound-promote cluster call and `scripts/compound-promote.sh`; `medium` for the digest, the draft edit and the create arm; credit probe unset; no `max_tokens` change; `AUDIT_EFFORT` stays `high`. |
| F6 schema failure | technical | Ruled by CTO agent, 2026-12-22: fail visibly, no retry - each caller already has a fallback or a next run; a recurring observed rate flips this to one bounded retry. |
| F7 server-side fallback | technical | Ruled by CTO agent, 2026-12-22: not adopted - a beta that could bill a founder's key for a model our ledger does not record. |
| F8 leader prompt drift | technical | Ruled by CTO agent, 2026-12-22: pin `systemPrompt`, `tools` and `promptVersion` in one memoized step at run start - the 400 is terminal for the run. |
| F9 CI workflows | technical | Ruled by CTO agent, 2026-12-22: the four workflows stay on Sonnet 5.5, tracked in #12589, until an action release bundles CLI 2.1.354 or later. |
| F10 resumed sessions ignore updated context | technical | Ruled by CTO agent, 2026-12-22: separate issue; the fix is to move per-turn lines into the newest user turn, never `snapshot: false`. |
| G1 deploy gate | technical | Ruled by CTO agent, 2026-12-22: a build-time Dockerfile assertion, and the smoke blocks only on `shim_bypassed`, non-blocking in PR 1a and gating in PR 1b - the assertion proves the file, the smoke proves the effect, and a gate needs one observed real pass first. |
| G2 what the refusal depends on | technical | Ruled by CTO agent, 2026-12-22: the file check, once per process (only a pass is cached, so a transient read error cannot lock out the process), refused in `buildAgentQueryOptions`; the deploy gate and synthetic prove the effect - one flaky boot probe would refuse every tenant. |
| G3 settings precedence | technical | Ruled by CTO agent, 2026-12-22: a blocking measurement on both pins with a stop rule on PR 1b; confirmed detail stays in a private advisory - plausible from vendor docs, cross-tenant impact. |
| G4 model probe | technical | Ruled by CTO agent, 2026-12-22: extend the existing stub and rewrite Guards 4 to 6 in place, no standalone script or namespace; `[2b]` says it does not measure - amends F4. |
| G5 argv and harnesses | technical | Ruled by CTO agent, 2026-12-22: extend `doCapture` and `rec-bwrap`; a root-owned dispatcher serves the `PATH`-shim harnesses - they would otherwise test the system `bwrap`. |
| G6 order | technical | Ruled by CTO agent, 2026-12-22: PR 1a enforcement on the old pin (this branch), PR 1b the bump and guards, PR 2 the swap - the old pin still protects users if the new file is wrong. |
| G7 outer wrap | technical | Ruled by CTO agent, 2026-12-22: mandatory bind with an injectable source, assert visibility only, flag stays off - an untestable claim must not be a passing guard. |
| G8 comparison size | technical | Ruled by CTO agent, 2026-12-22: 12 Command Center tasks, one run per model, as a regression check; without authorization hosted chat and the leader loop stay on 5.5 - twelve pairs catch breakage but cannot rank quality. |
| The model swap ships in PR 2, not in this branch's PR | operator (scope) | Default taken: all three PRs are planned here and nothing is dropped. This branch alone does not put Soleur on 5.6. |
| npm 3-day release-age floor | operator (schedule) | Default taken: no waiver. PR 1b cannot merge before 2026-12-24 18:19 UTC. PR 1a does not wait for it. |
| PR 2 comparisons (leader loop and Command Center) | operator (money) | Approved by the owner on 2026-12-22 (#14563): at most about $15.30 ($3.30 plus 24 runs capped at $0.50). Hosted chat and the leader loop move only if the comparison passes. |
