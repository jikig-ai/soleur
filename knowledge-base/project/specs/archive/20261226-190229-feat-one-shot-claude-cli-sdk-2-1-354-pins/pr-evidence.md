# Evidence for the PR body

`soleur:ship` folds these records into the PR body.

## 1b.3 Shim calls and the selector (2026-12-23)

Real production options builder and shim, unchanged admin file, offline stand-in for the API, throwaway container (uid 1000, no network). A recorder in front of the shim logged each call. One Bash turn per run.

| CLI | unix-deny selector | shim calls | calls without the selector | `AF_UNIX` in the user's command |
|---|---|---|---|---|
| 2.1.321 | on | `--version`, user command | none | `EPERM` |
| 2.1.354 | on | `--version`, self-test, environment snapshot, user command | self-test only | `EPERM` |
| 2.1.321 | off | `--version`, user command | all (as configured) | `ENOENT` (allowed) |
| 2.1.354 | off | `--version`, self-test, environment snapshot, user command | all (as configured) | `ENOENT` (allowed) |

- The call without the selector is `--unshare-user --unshare-net --dev-bind / / /bin/true`. The CLI starts it itself and it wraps no user command.
- No call on either version uses `--args`.
- `unshare -U` inside the user's command failed in all four runs, as it should under the shim's seccomp filter.

## 1b.6 Network-cache harness, rehearsal on 0.3.353 (2026-12-23)

`remeasure-sdk-sandbox-network-cache.sh 0.3.353`, unmodified, from a clean worktree at `05ab7bde57`: `verdict=CACHES exit=0`. On 0.3.321 and 0.3.353 every command in every arm carried shim evidence, and the `unshimmed` control carried none.

## Guard 3, deliberate breakages (2026-12-23)

Rows 1a, 1b, 2, 3a, 3b, 4, 5, 6, 7, 8, 9, 10, 10b and 10c each turned the intended test red. Row 11, which must stay green, did.

## 1b.4 Approval cards (2026-12-23)

495 commands (the read-only and must-ask sets of the two test files, the destroy cases and the shell-syntax shapes) on both pins, through the production options and the real permission callback, in review and in autonomous mode: the same callback calls, cards and denials for every command. With the sandbox and our hooks removed, 4 of 22 shapes newly ask on 2.1.354, so the probe can see a difference. Not measured: the support persona.

## 1b.4 Compaction (2026-12-23)

The stub reported 20K more tokens per turn. Prices per million tokens: Sonnet 5.5 cache read $0.10, 5-minute cache write $2.50; Opus 5.5 $0.20 and $5.00. Requests name no cache lifetime, so the 5-minute default applies.

| | 2.1.321 | 2.1.354 |
|---|---|---|
| Automatic threshold | 967K | 367K |
| Summary requested at | 980K | 380K |
| Warm turn at that size, Sonnet 5.5 / Opus 5.5 | $0.10 / $0.20 | $0.04 / $0.08 |
| Cold resume at that size, Sonnet 5.5 / Opus 5.5 | $2.45 / $4.90 | $0.95 / $1.90 |

A cold resume on the default model stays under half of the $2 session cap.

## 1b.2 Changelog (2026-12-23)

Four readers, 4,289 lines, 1,157 hits and 1,157 rows. Rows that asked for a measurement, both pins, offline:

| Subject | Result on 2.1.354 against 2.1.321 |
|---|---|
| Cron launch flags, 18 distinct sets | all exit 0; same turns, denials and tools; the allowlist hook still denies |
| Git worktrees | `git worktree add` and commits in worktrees not entered fail: task 1b.12 |
| Isolated subagents (`isolation: "worktree"`) | create, add and commit work on both; one also starts with a hard link in `.git` |
| A question and a Bash call in one reply | the Bash call is skipped after the answer instead of run |
| Concurrent subagents | default 32 in a 2 GB container instead of 20: task 1b.13 |
| `opus` / `sonnet` in a subagent call | 5.6 instead of 5.5 / unchanged on 5.5 |
| Start with an empty home folder | no added delay (1.4 s against 2.4 s, offline) |
| Slow hooks | new `tool_progress` heartbeat every 30 s |
| Resume with the same key, another key, key to subscription and back | works on both |
| Resume of an unknown id; cut stream; long `sleep`; `PATH`; `rm` in `/tmp` | same |
| 403 and credit texts | "Failed to authenticate." prefix gone, error code unchanged; the credit text gains a link, our match still holds |
| Sandbox helper missing | same "sandbox required but unavailable" text, which our classifier matches |
| Writable folders, symlinked write targets, writes to a workspace's own copy of the SDK | same |
| Saved logins readable by a sandboxed command | fewer: `~/.ssh` and `~/.aws` are now hidden |
| Transcript | new `api-request-route` entries; `getSessionMessages`, which the prefill guard uses, returns the same list |
| Sessions seeing each other (`ListPeers`, `SendMessage`) | same on both; every call reaches our callback, which denies unknown tools |
| Tools and skills in a session | same tools, same 128 skills, three more built-in mods |
| Blocked host in the sandbox, with and without web access | same refusal, no request to the callback |

Closed by reading, not by a run: Code Mode hooks (our sessions do not have that tool); tools whose schema starts with `anyOf` (the change only adds missing tools); messages sent during a turn now count as the user's (our callback does not use that distinction); files not attached again after compaction (Claude can read them again). The last row closed together with task 1.1. One more row, needless Bash prompts, is measured with the check table.

Not measured, with the reason: sign-in of the four plugin MCP servers (offline they only fail; their tools pass our callback as before); web fetch through the live egress chain and TLS with the broker's own certificate (both need the chain running).

## 1b.12 Worktrees in the hosted sandbox (2026-12-23)

Real CLI on both pins, production options, real sandbox and shim, stub API, no network. `test/worktree-enter-sandbox.test.ts` keeps the first two rows and the outside path in CI. It passes on both SDKs and fails with the script from `main`.

| Scenario | 2.1.354 | 2.1.321 |
|---|---|---|
| Create, commit, push | create, enter, adopt, commit, push land on `feat-x`; `main` untouched | as before, no extra steps |
| A new session continues an older worktree with unsaved work | the hint leads to it, commit works, nothing lost | works without entering |
| A subagent commits after the session entered | works | works |
| `isolation: "worktree"` subagent | creates and commits | creates and commits; the CLI refuses long command lines with git in them |
| Two sessions, two worktrees | no crossing | no crossing when no command failed, see below |
| `cleanup-merged` | every worktree's files stay | holds the unsaved one |
| Path outside the workspace, symlink escape, `ExitWorktree remove`, support session | denied | denied |
| A worktree made on 2.1.354, used after a rollback | commit and push work on 2.1.321 | - |
| CLI without our hosted options, sandbox on | create, enter, adopt and commit work | not run |

- `git add -A` stops at the sandbox's stand-in files (`.bash_profile`, `.mcp.json` and others) in an entered worktree. A hint now says to stage by name.
- Two sessions that start a command in the same workspace at the same moment can fail one of them with a `bwrap: Can't ...` error on both pins (1 of 3 runs on 2.1.354, 2 of 3 on 2.1.321). Not caused by the new pin.

## 1b.13 Defaults that move with the pin (2026-12-23)

- 40 subagents requested in one reply, real CLI, 2 GB container: 20 start and 20 are refused on both pins. Without the setting 2.1.354 started 32.
- `oneshot-f2-defer-gate-review` and `oneshot-recheck-4217-calibration` now name the audit model and effort `high`.
- A second question in one reply: the skipped Bash call gets a tool result and can be issued again. No code change.
- `opus` in a subagent call resolves to Opus 5.6 on 2.1.354. Recorded, not pinned back.

## 1b.7 Supply-chain floor override (2026-12-25)

No override was used. The three-day floor had lapsed (0.3.354 published 2026-12-21T18:19:03Z, the last CLI platform package 18:30:01Z) when the lockfiles were regenerated on 2026-12-24 with every `.npmrc` untouched.

- Changed packages: 18 in `apps/web-platform`, 9 in `pen-cli`, all `@anthropic-ai/claude-code*` and `@anthropic-ai/claude-agent-sdk*`. No other package moved.
- Every integrity value equals `npm view <package>@<version> dist.integrity`; every URL is on `registry.npmjs.org`.
- `npm audit signatures`: 1301 verified signatures and 380 attestations in `apps/web-platform`, 273 and 81 in `pen-cli`, none invalid. The Claude packages carry registry signatures and no attestation. Only the installed platform packages (linux-x64) are covered by that command.
- The CLI and the SDK ship one binary, sha256 `90de4f327e39b750d9592f5c5254b398f43b5dbc6faa91dc688b7006966ed7e5`. The image build now stops when the global CLI is not that binary.

## 1b.8a Checks on the installed packages (2026-12-24 and 2026-12-25)

| Check | Result on 2.1.354 / 0.3.354 |
|---|---|
| Real-SDK sandbox suites, `C4_BWRAP_REQUIRED=1`, own shim | on the installed packages: 22 files, 937 tests pass, 3 skipped. The 3 are the full `query()` cases in `sandbox-isolation.test.ts`, which skip without `ANTHROPIC_API_KEY` |
| Captured sandbox calls | re-recorded; every changed row read, see below |
| Sandboxes per session, deploy smoke with two Bash calls, uid 1001 | 2 on 2.1.321, 3 on 2.1.354. The extra one comes first, takes about 0.2 s and is the CLI's own: it prints the names (not the values) of the exported variables. It has the same sandbox options and goes through the shim, so the captured-calls fixture, which merges equal calls, does not show it. Infra Validation 51786637665 went red on it: the docker suite's second-call arm counted every sandbox. The arm now counts only the probe's own commands; checked on both versions |
| Cron denial probe, 8 arms, offline | same result on both pins, denials included |
| `broker-mechanism-spike.test.ts`, `agent-auth-cli-contract.test.ts` | pass |
| Host git after a sandboxed Bash turn (#13347) | accepted: `alternates` absent or an empty single-link file |
| Session written by 0.3.354, resumed on 0.3.321, then on 0.3.354 again | both resume with the whole history |
| Chat that entered a worktree on 0.3.354, resumed on 0.3.354 and on 0.3.321 | both keep the history, stand in the worktree on the feature branch, commit and push. The transcript moves to the worktree's own folder under `projects/`; account erasure covers that folder too |
| Bash input field `allowed_domains`, new in this SDK | ignored in our permission mode: the same refusal with and without it, and nothing reaches the host |
| Needless Bash prompts (changelog 2.1.354) | a fix that removes prompts. It does apply to us now, because our API address is the loopback relay; the 495 approval commands of 1b.4 ran against a loopback address too |
| `engine-contract-probe.sh` (pen-cli) | second run green, 145 checks. The first stopped after 127 passes on a missing file, cause not established |
| Network cache | `CACHES`, record in ADR-278 |

Changes in the captured calls:

- New empty mounts over `/tmp/cc-daemon-0` and over `daemon` and `file-history` in the CLI's config directory; `debug` there is read-only.
- With web access: four subdirectories of `~/.ssh` and `~/.aws` get their own empty mount, and both parents are remounted read-only.
- `--sync-fd` and `--info-fd` are new. The replay fixture leaves them out: `bwrap` fails when nobody opened the `--info-fd` descriptor. Replayed in the production image under the production seccomp profile: the new fixture passes, and with the two options put back the replay hangs.
- A second form of the CLI's own namespace check, which runs `/bin/true` as root.

Left on 2.1.321 on purpose: `infra/cf-sandbox-trial/worker/Dockerfile`. It is a synthetic trial that is not paired with production.

## 1b.8d Rollback rehearsal (2026-12-25)

In a scratch clone: the branch as one squash commit on the merge base `a80a0d4aba`, then its revert.

- The revert applies without conflicts and its tree is identical to the merge base.
- `sdk-bump-sandbox-gate.sh` passes on the revert with its own `sdk-bump-verified:` line, and fails without it.
- A session written by 0.3.354 resumes on 0.3.321 (check table above).
- After a merge of PR 2, revert PR 2 first: 2.1.321 does not know the 5.6 model ids.

## 1b.6 Full CI on the last commit before the pins (2026-12-25)

Both on `3c0d892ada`, versions still 2.1.321 / 0.3.321:

- `ci.yml`: https://github.com/jikig-ai/soleur/actions/runs/51780156271, success, 40 jobs.
- `main-health-monitor.yml` with `dry_run=true`: https://github.com/jikig-ai/soleur/actions/runs/51780160121, success, 24 jobs.

Earlier rounds on `9d461623bc` and `ae9bd4f712` were red; what they found is fixed before this commit. One of the findings also kept the monitor red on `main`: its infra leg ran on Node 22, which cannot name the key exchange group.

## Aliases on 2.1.354

`claude-cli-pin-knows-models.test.ts` asks the installed binary in every full CI run: opus is `claude-opus-5-6`, sonnet `claude-sonnet-5-6`, haiku `claude-haiku-5-5`, fable `claude-fable-5-2`. The row in 1b.2 is about something else: a subagent started with `sonnet` in a Sonnet 5.5 session keeps the model of the session.

## The `fable` alias, one authenticated turn

2026-12-26, CLI 2.1.354, API key, no tools: success, one turn, answered by `claude-fable-5-2`. The offline result was the same.
