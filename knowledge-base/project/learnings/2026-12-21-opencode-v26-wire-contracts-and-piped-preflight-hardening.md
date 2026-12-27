---
title: "OpenCode v2.6.6 wire contracts, piped preflight hardening, and cross-endpoint digest parity"
date: 2026-12-21
category: integration-issues
module: opencode-adapter
issue: 14415
pr: 14418
tags:
  - opencode
  - review-seat-guard
  - preflight
  - security
  - shell
  - typescript
---

# Learning: OpenCode v2.6.6 wire contracts, piped preflight hardening, and cross-endpoint digest parity

## Problem

Implementing `review-seat-guard` enforcement and truthful enhanced preflight on OpenCode (`#14415`) exposed a cluster of real wire-contract divergences between unit-test assumptions and live OpenCode v2.6.6 execution, plus cross-endpoint security and portability gaps surfaced during the 7-seat review panel:

1. **Live OpenCode v2.6.6 wire shape differed from synthesized fixtures on four axes:**
   - `opencode debug agents` took 3.4 s on the host (exceeding the 3 s `spawnSync` timeout and colliding on managed-service port 49374 without `--standalone`), whereas in-process `ctx.agent.list()` returned `{ data: Agent[] }` in <2 ms.
   - `opencode session export` emitted ONE JSON document (`{info, messages}`), not flat JSONL.
   - `new Tool.Error({ message: "RS-EXECUTE: ..." })` serialized on the wire as `error: { type: "tool.execution", message: ... }`, not `error.type = "Tool.Error"`.
   - OpenCode v2.6.6 stripped leading `unset ...; export ...;` statements from `permission.evaluate`'s `event.resources`, delivering only `["pwd"]`, while `tool.execute.before` received the full unmodified `event.input.command`.
2. **Cross-endpoint and piped-invocation failures surfaced by multi-agent review:**
   - `seat-guard-preflight.sh` evaluated top-level `${BASH_SOURCE[0]}` (crashing under `set -uo pipefail` when invoked via the mandated `git show origin/main:... | bash -s --` pipe) and dynamically `import()`ed `$LOADED_ROOT/scripts/sync-opencode-adapter.ts` under the lead's credentials.
   - `seat-guard-preflight.sh` passed up to 4 MiB JSON via `jq --argjson`, exceeding Linux's 128 KiB `MAX_ARG_STRLEN` (`E2BIG`) on large registries.
   - `install-opencode-adapter.ts` (`JSON.stringify` insertion order, no trailing newline) and `seat-guard-preflight.sh` (`jq -cS` sorted keys + trailing newline) computed incompatible `--expected-authority-digest` SHA-256 values on the exact same `opencode/opencode.json`.
   - `tool-surface.json` defaulted inside generator-owned `opencode/tool-surface.json`, conflicting with `sync-opencode-adapter.ts --check` and `install-opencode-adapter.ts --check` (`EXTRA:`), while `plugin.ts` only wrote it when an undocumented env var was set.
   - Correlating `input.command` without verifying `event.resources` allowed an empty `input.command` or post-capture hook mutation to mask `event.resources`.

## Solution

1. **Empirical isolated loopback E2E verification against real OpenCode v2.6.6:** built a credential-free (`env -i`), zero-egress `127.0.0.1` OpenAI-compatible mock server harness (`verify-opencode-live.sh`) to exercise all 12 must-PASS/denial rows, hidden internal IDs, direct export filtering, and the missing-config recovery drill against real `opencode` v2.6.6 binaries.
2. **In-process host API + command correlation with verification:** `createSetup()` reads `ctx.agent.list()` freshly per call (3 s wall-clock bound, <2 ms measured; 10 s CLI fallback), correlates non-empty `input.command` by write-once `(messageID, id)` while verifying every non-empty `event.resources` entry is contained in the captured command (failing closed on divergence or conflict), and writes `tool-surface.json` atomically (`O_EXCL | O_NOFOLLOW` + random temp suffix) outside `opencode/` under `${XDG_STATE_HOME:-$HOME/.local/state}/soleur/opencode-tool-surface-<sha256[:16]>.json`.
3. **Self-contained, read-only enhanced preflight + canonical digest parity:** replaced `seat-guard-preflight.sh`'s top-level `BASH_SOURCE[0]` + `bun` dynamic import + `jq --argjson` with a self-contained read-only Python validator using `O_NOFOLLOW | O_NONBLOCK`, standardized both TS and preflight on sorted-key compact JSON with no trailing newline (`jq -cjS`), and added cross-endpoint digest equality + piped `bash -s` + >150 KiB registry tests.
4. **Hardened evidence filter & strict run-health writer:** required `sessionID` unconditionally in JSONL mode, rejected mismatched `message.sessionID`, duplicate JSON keys, and arm-mismatched inputs in `seat-guard-live-evidence.sh`; normalized trailing-slash symlinks, added `STRICT_EVIDENCE_SET` exit-2 handling, `O_NOFOLLOW | O_NONBLOCK`, and `fcntl.flock` in `run-health-emit.sh`.

## Key Insight

Unit-test fakes validate internal logic, never upstream wire contracts or cross-endpoint serialization parity. Whenever an adapter spans two independent endpoints (TS installer + shell preflight) or an external CLI host (OpenCode), pair unit tests with (1) a cross-endpoint equality test over real bytes and (2) an isolated loopback-mock E2E run against the actual installed host binary before review.

## Session Errors

### Forwarded from prior OpenCode session (`session-state.md`)

1. **Planning child transport timeout (`Timed out waiting for response headers`)** — Recovery: recovered on-disk plan containing `## Acceptance Criteria` under the one-shot fallback. — **Prevention:** keep planning subagent outputs persisted incrementally on disk so transport timeouts never lose work.
2. **Misspelled worktree path (`jikag-ai` vs `jikig-ai`) across three tool calls** — Recovery: re-ran commands against `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14415`. — **Prevention:** anchor worktree paths from `git rev-parse --show-toplevel` rather than re-typing organization names from memory.
3. **Generator/installer/adapter RED→GREEN fixture iteration errors** (description-only mutation not altering authority projection; npm fixture naming repo root instead of `plugins/soleur`; malformed USAGE string; static dynamic-specifier import; missing `jq -r`; reversed missing/extra subtraction; `/` vs `:` manifest IDs; symlink-alias acceptance before `pwd -P`; static host import before mock registration; Python heredoc consuming stdin before fd 3; `-eq` floor shape unrecognized by `guard-vacuity-floor.test.sh`; ADR test comparing against `HEAD` instead of parent commit; wrong `prepush-secret-scan.sh` path; `opencode` session exhausting OpenRouter/Mistral credits mid-pipeline) — Recovery: fixed each fixture/script directly and recorded every regression row in tests; resumed cleanly in Antigravity worktree. — **Prevention:** run `guard-vacuity-floor.test.sh` immediately when adding any new floor-bearing shell suite, test symlink aliases on every `--*-root` flag, and use fd 3 (`3<&0`) whenever a Python heredoc reads stdin.

### Encountered in resumed session

4. **CodeQL HIGH TOCTOU alert (`plugins/soleur/opencode/plugin.ts`)** — `lstatSync` followed by `readFileSync` flagged as filesystem race. Recovery: replaced with `openSync(..., O_RDONLY | O_NOFOLLOW | O_NONBLOCK)` + `fstatSync` + `readSync` + `closeSync`. — **Prevention:** always open-then-`fstatSync` on one file descriptor with `O_NOFOLLOW | O_NONBLOCK` in security-sensitive readers; never `lstatSync` then `readFileSync`.
5. **CI `test-bun` failure on ambient `opencode` binary** — `"the default live reader detects a stale ambient registry"` invoked real `opencode` from `$PATH`, failing in CI (`Executable not found in $PATH`). Recovery: replaced with a hermetic fake `opencode` binary in a temp dir on `PATH`. — **Prevention:** unit tests must never depend on ambient host CLI binaries; use hermetic temp-`PATH` shims.
6. **Orphan test suite & shard-table ratchet failures (`lint-orphan-test-suites`, `test-all-corpus-weight-budget`)** — new `seat-guard-live-evidence.test.sh` lacked a declared `AFFECTED_*_PATHS` entry and shard manifest row. Recovery: declared edge in `scripts/lib/test-affected-paths.sh` and ran `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write`. — **Prevention:** when adding any new `*.test.sh` suite, immediately declare its `test-affected-paths.sh` edge and regenerate `suite-shard-legs.tsv` / `suite-durations.tsv`.
7. **`fixture-relative-assert.test.sh` regression (61/63)** — `oc_add_stale_agent` used positional `local root="$1"` instead of `$T/$1`. Recovery: rooted under `local root="$T/$1"`, restoring 63/63 PASS without editing baseline. — **Prevention:** root every temp-fixture helper parameter explicitly under `$T/...` and run `plugins/soleur/test/fixture-relative-assert.test.sh` before pushing shell test edits.
8. **Multi-line `node:fs` import tripped single-line import regex test (`opencode-plugin.test.ts`)** — Recovery: kept `node:` imports single-line. — **Prevention:** preserve single-line `import ... from "node:..."` in `plugin.ts`.
9. **Live OpenCode v2.6.6 `readLiveRegistry()` `ETIMEDOUT` & managed-port collision** — `opencode debug agents` took 3.4 s (>3 s timeout) and collided on port 49374 without `--standalone`. Recovery: added in-process `ctx.agent.list()` (<2 ms) with 3 s bound + 10 s CLI fallback. — **Prevention:** prefer host in-process APIs (`ctx.agent.list()`) over spawning CLI subprocesses on hot tool-call paths.
10. **Real OpenCode v2.6.6 export format (`{info, messages}` JSON) and `Tool.Error` wire type (`tool.execution`) differed from flat JSONL / `"Tool.Error"` assumptions** — Recovery: extended `seat-guard-live-evidence.sh`, `run-health-emit.sh`, and `run-health-schema.md` with strict allowlists for both shapes. — **Prevention:** verify wire formats against the actual host binary in an isolated loopback session before declaring adapter completion.
11. **Prefixed review reads failed `RS-PREFIX` on live OpenCode v2.6.6** — OpenCode stripped `unset ...; export ...;` from `permission.evaluate`'s `event.resources`. Recovery: correlated non-empty `input.command` from `tool.execute.before` and verified every non-empty `event.resources` entry against it. — **Prevention:** test positive (prefixed-read PASS) as well as negative (canary DENY) review paths against the live host binary.
12. **CI `guards-ruleset` failure (`lint-skill-body-budget`)** — `plugins/soleur/skills/review/SKILL.md` exceeded its byte ceiling by 162 bytes. Recovery: trimmed redundant prose while preserving the whole-line pinned sentence. — **Prevention:** always run `python3 scripts/lint-skill-body-budget.py --base origin/main` before pushing any edit to a lifecycle `SKILL.md`.
13. **Piped `bash -s` crash (`BASH_SOURCE[0]` unbound), untrusted `$LOADED_ROOT` `bun` import, Linux 128 KiB `MAX_ARG_STRLEN` on `jq --argjson`, cross-endpoint digest mismatch, and `opencode/tool-surface.json` `EXTRA:` drift** — caught by the 7-seat review panel and fixed in `08a6047e87`. Recovery: replaced `enhanced_preflight()` with self-contained read-only Python, unified canonical sorted-key compact JSON SHA-256 across TS/Python/`jq -cjS`, and moved default `tool-surface.json` to XDG state outside `opencode/`. — **Prevention:** test every trusted preflight script through `bash -s < script` (piped stdin) with empty-stderr assertion, test >150 KiB JSON inputs, and write a cross-endpoint equality test whenever two tools hash the same projection.
14. **Pre-existing host contention & CLI typos** — sibling worktree `test-all.sh` caused local M40 `nest-xargs` 6 s timeout on untouched `review-seat-guard-hook.test.sh` and contention delay on `test-affected-kb-consumers.test.sh`; minor one-off typos (`scripts/fixture-relative-assert.test.sh` path, `markdownlint-cli2 --config .markdownlint-cli2.jsonc`, stray 0-byte file `24`). Recovery: verified via exact paths and CI, removed stray `24`. — **Prevention:** verify script paths with `git ls-files` before executing and check `git status --short` before committing.

## Recurring-vs-One-Off Triage

| Item | Recurring? | Disposition |
|---|---|---|
| CodeQL TOCTOU (`lstatSync` + `readFileSync`), missing `O_NONBLOCK` | Recurring | Fixed inline (`08a6047e87`); covered by CodeQL + `opencode-plugin.test.ts` |
| Ambient host CLI in unit tests | Recurring | Fixed inline (`8e492db0fa`); covered by CI `test-bun` (no `opencode` in CI) |
| New `.test.sh` missing `test-affected-paths.sh` / shard manifest | Recurring | Fixed inline (`8e492db0fa`); covered by CI `lint-bot-statuses` & `test-all-corpus-weight-budget` |
| Positional fixture root in shell test helper | Recurring | Fixed inline (`8e492db0fa`); covered by `fixture-relative-assert.test.sh` |
| `SKILL.md` byte ceiling exceeded | Recurring | Fixed inline (`558adad39a`); covered by CI `guards-ruleset` (`lint-skill-body-budget.py`) |
| Piped `bash -s` `BASH_SOURCE[0]` + cross-endpoint digest + `MAX_ARG_STRLEN` + `tool-surface.json` default conflict | Recurring | Fixed inline (`08a6047e87`); covered by `OC31`/`OC32`/`D2` + cross-endpoint Bun test |
| Prior parallel session OpenRouter/Mistral account classification (CLO L2) | Recurring (governance) | File-tracked in `#14491` (`domain/legal`, D10 upheld) |
| Pre-existing M40 load-sensitive timeout & sibling worktree contention | One-off (host load) | Untouched canonical files; verified via CI |
| Path typos (`jikag-ai`, `scripts/fixture-relative-assert`, `.markdownlint-cli2.jsonc`, stray `24`) | One-off | Noted in Session Errors; no rule needed |

## Tags

category: integration-issues
module: opencode-adapter
