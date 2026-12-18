---
title: A shared literal moved into a local, and four guards that read whole files saw it
date: 2026-12-18
category: test-failures
module: apps/web-platform/infra
tags: [ratchet, census, mutation-anchor, hcl-lexer, review-fix-round, ci-is-the-gate]
issues: ["#14081", "#14349", "#14375", "#14367"]
---

# Learning: a shared literal moved into a local, and four guards that read whole files saw it

## Problem

PR 2a of #14081 moved the peer fan-out to `https://<peer>:9443` and restricted `webhook_tls_probe_silent` to the roster host names. CTO ruling D5 did that by adding `local.web_host_name` to server.tf and building a `host_name IN (...)` list from it.

Every suite that selects on the changed files passed. CI then went red on four guards, each of which **reads a whole file** rather than the changed lines:

1. **web-hosts-generic C8** pins `hcloud_server.web`'s `name` to the inline ternary shape that `resolve_host_key` inverts. `name = local.web_host_name[each.key]` no longer matched that shape.
2. **The private-IP ratchet** counts `10.0.1.10` across the repo. Two new peer-gate fixture lines used it: 294 against a ceiling of 292.
3. **egress-gw-alert mutation anchors** do `assert s.count(old) == 1` over the WHOLE alerts.tf. The probe_silent SQL now shares the egress expression byte for byte, so the count became 2 and three mutations reported "anchor drifted".
4. **The alert drift guard's #12917 lexer subset (S2)** refuses a `${…}` whose body carries quotes, braces or `#`/`/`/`<`, because the lexer has no `${ }` depth tracking. `IN (${join(", ", [for n in … : "'${n}'"])})` inside a heredoc is exactly that shape.

My first C8 fix reverted `name` to the inline ternary. That broke two more file-wide guards: `webhook-tls.test.sh` pins `name = local.web_host_name[each.key]`, and the `"web-1"` ratchet went 437 to 438. I had changed the literal before reading who consumed it.

## Solution

- **C8** now follows the indirection. If the name reads `local.web_host_name[each.key]`, the test reads that local's single definition and rewrites its loop variable to `each.key`, so the original shape check and the `resolve_host_key` round-trip judge it unchanged.
  - Mutants: a changed name prefix carries through to the round-trip; a mismatched loop variable fails the shape check.
- **Ratchet:** the fixtures read the ingress IP from the step's own `grep -vxF '<ip>'` exclusion literal instead of restating it.
- **Mutation anchors:** each mutation is scoped to its own local with the existing `edit(s, SILLOC, old, new, SQLEND)` helper, which asserts uniqueness inside the region, not the file.
- **Lexer:** the quoted list is hoisted into its own local, `webhook_tls_roster_in = join(", ", [for n in values(local.web_host_name) : "'${n}'"])`, whose only interpolation is a bare `${n}`. The SQL reads `IN (${local.webhook_tls_roster_in})`. g2 recognizes the conjunct only when that local has exactly one definition in the join form.

## Key insight

When a fix moves a literal into a variable, or duplicates an expression into a second site, the guards that break are the ones that **count or match over a whole file**: ratchets, `count(old) == 1` mutation anchors, shape censuses and lexer subsets. A diff-selected local run cannot see them, because none of them references the changed lines.

Before moving a shared literal, find every guard that reads that file (`git grep -lF '<file basename>' -- '*.sh' '*.py' '*.ts'`; a `**/*.test.sh` glob needs globstar and misses `.claude/hooks`, `*.mutation.py` and `tests/scripts/test-*.sh`) and every guard that counts the literal repo-wide (`git grep -lF '<literal>'`, which finds ratchets such as `IP_CEIL` that never name the file). Ask of each one: does it count, anchor or shape-match this text?

The fix direction matters as well. Teach the guard to follow the new indirection, or scope its anchor to a region. Never revert the change the ruling asked for, because the reverted form is itself pinned by the guards that were written for it.

## Session Errors

1. **Context7 quota error on the Terraform postcondition query** (plan phase). Recovery: carried into a work-phase reproduction. **Prevention:** none; this is a vendor quota, a one-off.
2. **A hook blocked a scratch `terraform apply` reproduction** (plan phase). Recovery: did the reproduction in the work phase. **Prevention:** plan-phase reproductions stay read-only, as the hook already enforces.
3. **The issue-filing hook rejected #14352 three times** until the User-Impact and Fix-Size lines were present. Recovery: added the lines. **Prevention:** start every issue body from the filing template; the hook already enforces it.
4. **`gh issue create` was refused without `--milestone` and a worktree-absolute `--body-file`.** Recovery: added both. **Prevention:** always pass `--milestone` and an absolute body-file path inside the worktree.
5. **The scan gate refused twice at load ~138** (an `unscannable` shell file). Recovery: re-ran it at load 14 and got `ok` on both copies. **Prevention:** check `/proc/loadavg` before the gate, and re-run when load is low instead of reading a refusal as a finding.
6. **The registered infra suites gave an invalid run under load** (28 REDs, mostly timeouts). Recovery: re-measured the real failures one at a time; the operator ruled that CI is the gate. **Prevention:** never run the full infra runner on a loaded host; use CI.
7. **A root run skipped the mode-000 row and fell below the assertion floor.** Recovery: `ROOT_SKIPS` floor arithmetic, the counter initialised to 0 in the suite, and an upper bound of 1. **Prevention:** a row that skips when run as root must carry a counted skip in the same edit that adds it.
8. **The structural fix-round seat aborted on the seat-guard canary.** It is a general-purpose seat with guard-scope: no, so the canary does not apply to it. Recovery: respawned it without the canary. **Prevention:** a shared fix-round brief must branch on guard-scope and never give the canary to general-purpose seats.
9. **CI went red on file-wide guards that the diff-selected suites never run** (C8, the private-IP ratchet and the egress anchors; the S2 lexer subset is error 10 and the luks bound is error 18). Recovery: the fixes above. **Prevention:** before moving or duplicating a literal, list every test that reads the changed file and classify each as count, anchor or shape (this learning's key insight).
10. **CI went red on the S2 lexer subset** because a quoted `${…}` sat inside a heredoc. Recovery: hoisted the list into a local. **Prevention:** inside a `<<-SQL` heredoc, interpolate only a bare reference; build any quoted list in its own local.
11. **My first C8 fix reverted the D5 `name` line,** which broke a webhook-tls pin and pushed the `"web-1"` ratchet from 437 to 438. Recovery: restored D5 and made C8 follow the local. **Prevention:** before reverting a ruled change to satisfy one guard, grep for every pin of both forms.
12. **The census flagged operator prose as dials:** a `<web-1>` placeholder, then an `echo` message, then the body of a `cat >&2 <<EOF` heredoc. Recovery: excluded `<>` from host characters, made message lines skip the dial check, and added control rows for each exemption. **Prevention:** run a census over the real tree before writing its contract, and fixture every message form it must ignore.
13. **Sandbox mutants of web-hosts-generic were unrunnable three times.** The sandbox has no `.git`, `.github` or `knowledge-base/`, so `git ls-files` censuses report 0. Recovery: extracted the C8 block into a scratch harness and mutated copies of server.tf. **Prevention:** for a suite that reads `git ls-files` or the workflows, mutation-test an extracted block on copied inputs rather than the whole suite in a sandbox.
14. **The extracted harness died on `ok: command not found`.** Recovery: stubbed `ok(){ :; }`. **Prevention:** when extracting a suite block, stub its pass/fail helpers first.
15. **`gh run view --log-failed` printed nothing while the run was in progress.** Recovery: `gh api repos/<o>/<r>/actions/jobs/<id>/logs --allow-escape-sequences` with the escape codes stripped. **Prevention:** read the logs of a failed job in a live run through the jobs API.
16. **A local `ci-deploy.test.sh` run hit `timeout 1500` under load with no verdict.** Recovery: took the CI shard PASS at the 870 floor as the measurement. **Prevention:** follow the ci-is-the-gate constraint; do not start a long local suite on a contended host.
17. **A fix agent changed the D4-ruled warning text without recording an amendment** (verifier V-4). Recovery: a CTO amendment, D4-A. **Prevention:** a fix brief must say that changing ruled text requires an amendment row before commit.
18. **luks-monitor-install hit its 360 s CI bound on two of three heads.** Recovery: re-ran it; it took 274 s locally. **Prevention:** tracked by #14375 (the suite-split soak), with this data point added there.
