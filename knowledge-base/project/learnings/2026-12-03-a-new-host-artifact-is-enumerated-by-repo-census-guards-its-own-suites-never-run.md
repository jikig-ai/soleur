---
title: "A new host artifact is enumerated by repo-wide census guards its own suites never run"
date: 2026-12-03
category: test-failures
module: apps/web-platform/infra
tags: [census, ci, bastion, operator-script, set-e, review]
issues: [13157, 13376]
---

# Learning: a new host artifact is enumerated by repo-wide census guards its own suites never run

## Problem

PR #13376 (#13157) added a bastion kernel-marker emitter, its systemd unit and timer, a base64gzip'd user_data,
and an operator bootstrap script. The PR's own suites were thorough (bastion.test.sh, bastion-kernel-marker.test.sh,
the bootstrap suite). Four CI reds still came from suites the PR never touched. Each is a repo-wide **census**
that enumerates every artifact of a kind and fails closed on one it cannot classify:

| Guard | What it enumerates | Why it went red |
|---|---|---|
| `vector-pii-scrub.test.sh` AC3 | `SyslogIdentifier=` tags in `infra/*.sh` | a *fixture string* inside `bastion.test.sh` read as an emitter; the bastion runs no Vector |
| `cloud-init-user-data-size.test.ts` #7695 walker | every base64gzip'd host | the bastion became one, with no committed byte-budget arm |
| `credential-persist-home-guard.test.sh` | every sandboxed (`ProtectHome=`) unit | the marker unit was UNCLASSIFIED |
| `lint-shell-trace-credential-refusal.py` | every credentialed `curl` | a rollback command *printed* via `printf` contained `curl … -K -` with variable operands |

Four more went red after the fix round (e784a3eaef), from the same cause:

| Guard | What it enumerates | Why it went red |
|---|---|---|
| `.claude/hooks/grep-q-pipe-guard.test.sh` | every `grep -q` fed by a pipe | new `producer \| grep -q` triples in this PR's files |
| `plugins/soleur/test/fixture-env-adoption.test.sh` | every test that builds a git fixture | a new fixture repo without `git_fixture_env` |
| `plugins/soleur/test/fixture-relative-assert.test.sh` | fixture-relative asserts, against a baseline | seven new sites, all in this PR's files |
| `scripts/test-affected-kb-consumers.test.sh` | runbook reads from test files, against a baseline | one new one-hop false positive, three stale rows |

None of them is selected by the changed paths' own test list, so the local targeted runs were green and only the
full CI matrix found them. One of the four was introduced by the review fix round itself.

The review panel (12 seats) separately found that the bootstrap's EXIT trap,
`trap '…; on_exit_rc "$rc"' EXIT` with `on_exit_rc() { ( exit "$1" ); on_exit; }`, never ran `on_exit` under
`set -e`: the subshell's non-zero exit ends the shell inside the trap. Every failure therefore exited without
its `STAGE_FAILED` marker, its "may have changed production" warning or its ledger settle line, and no test row
drove a failing stage to assert those lines.

## Solution

- **Classify, don't exempt.** The new unit got its own class in the credential guard, mapped to its script like
  `bastion-heartbeat` (#13113), plus a mutation row proving the mapped script is scanned (M17b). The bastion got a
  modeled byte-budget arm. Test files were excluded from the emitter census as a class (`*.test.sh`), with a
  derivation check that nothing real was dropped (PASS with the skip, FAIL naming only the fixture tag without).
- **Printed commands use literals.** The rollback `curl` names the readonly constants inline, so the only operand
  left is the URL.
- **Trap:** `on_exit` takes the rc as an argument; the trap calls `on_exit "$rc"`. Rows now assert `STAGE_FAILED`,
  the settle line and the production warning on a failing verify, a charset refusal and a source-exists refusal.

## Key Insight

A PR that adds a new *kind member* (a host, a unit, a credentialed call, a syslog tag) is graded by every census of
that kind, and those censuses live in suites the PR's path-selected tests never run. Before the first push, list
the censuses that enumerate what you added and run each. A keyword grep is not that list: it matches hundreds of
files (875 for `UNCLASSIFIED|census|walker|enumerat` over `*test*`) and does not say which of them are censuses. Run the eight suites in the
two tables above (each is cheap), then push early and read the required `test` check, which runs every census. And an operator script's failure path is its most important output:
drive at least one failing stage per exit class and assert the failure marker, or the trap can be dead with every
row green.

## Session Errors

1. **The implementer was stopped by a session restart.** Recovery: resumed. **Prevention:** none needed (one-off).
2. **The PR was DIRTY twice** (shard TSVs, then #13385's cpx12 merge), so `pull_request` CI was suppressed.
   Recovery: merged main, kept both sides. **Prevention:** already in review/SKILL.md's mergeability bullet; run
   `git merge-tree --write-tree origin/main HEAD` before every push, not only before the panel.
3. **`gh api …/logs` refused to print** (terminal escape sequences). Recovery: `--allow-escape-sequences` plus an
   ANSI-strip `sed`. **Prevention:** use that form for job logs.
4. **The session's `grep` (a ugrep shell function) returned nothing on infra files.** Recovery: `/usr/bin/grep -a`.
   **Prevention:** use the absolute path in scripted reads.
5. **CI red, Vector AC3:** a fixture line read as an emitter. Recovery: exclude `*.test.sh` from the census.
   **Prevention:** the census sweep in Key Insight.
6. **CI red, #7695 walker:** a new base64gzip host had no budget arm. Recovery: modeled arm. **Prevention:** same.
7. **The local Vector suite needs a pepper and the vector binary.** Recovery: ran the AC3 block standalone.
   **Prevention:** none (CI is the gate).
8. **`gh run view --json path` is not a field.** Recovery: `workflowDatabaseId`. **Prevention:** one-off.
9. **A PreToolUse hook blocked a heredoc that only *quoted* `doppler secrets delete`.** Recovery: Write tool, and the
   quoted command gained `> /dev/null`. **Prevention:** write prose files with Write, not shell heredocs.
10. **`gh issue create` was refused three times** (stdin body; no consequence line; `$F` not expanded). Recovery:
    a literal absolute `--body-file` with a `Mandated-By:` line. **Prevention:** write the body file first and
    include the consequence/mandate line up front.
11. **The replace-workflow suite timed out at 300 s under load ~100.** Recovery: relied on CI (operator decision).
    **Prevention:** one-off.
12. **CI red, credential-trace lint, introduced by the fix round** (a printed `curl`). Recovery: literals.
    **Prevention:** run the repo lints over the fix range before pushing a fix round, not only the edited suites.
13. **CI red, credential-persist guard:** the new unit was UNCLASSIFIED. Recovery: class + M17b. **Prevention:**
    census sweep.
14. **An implementer's early red run reached the real `curl`** (a heartbeat test before its seam existed) and sent
    a fixture-URL request to the vendor. No credential was involved. Recovery: the seam; the stub now refuses
    unmodelled argv. **Prevention:** a new test seam lands before the row that exercises it.
15. **A status message miscounted the remaining seats.** Recovery: corrected next message. **Prevention:** one-off.
16. **The stop hook flagged a gerund announcement.** Recovery: did the step, or ended with a Paused line.
    **Prevention:** end turns with the action done or a `Paused:` sentence.
17. **CI flake: `luks-monitor-install` timed out (rc=124)** with every assertion it ran passing. Recovery: noted,
    untouched by this PR. **Prevention:** one-off.

## Tags

category: test-failures
module: apps/web-platform/infra
