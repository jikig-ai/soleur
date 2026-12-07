---
title: "renice buys nothing across agent cgroup scopes; only doing less CPU work reduces contention"
date: 2026-12-07
category: performance-issues
module: scripts/lint-encryption-posture.test.sh
tags: [performance, test-suite, cgroups, nice, ionice, bytecode, mutation-testing]
pr: 13659
issue: 13637
---

# Learning: renice buys nothing across agent cgroup scopes; only less CPU work does

## Problem

The encryption-posture ledger lint suite spawns ~280 short Python processes and was slowing other
sessions on the shared dev box (load 40-60 on 16 cores). The first fix did two things:
precompiled the lint once per run, and reniced the suite to `nice 19` + `ionice -c3` off CI,
copying `plugins/soleur/lib/shellcheck-polite.sh`. Its comment claimed the suite now "yields to
other sessions". Nobody had measured that.

## Investigation

- `cat /proc/self/cgroup` → each agent session runs in its own `soleur-agent-<pid>.scope`, each
  with `cpu.weight` 100, and `sched_autogroup_enabled=1`. CPU is divided between scopes FIRST;
  `nice` only ranks processes inside one scope. Lowering the suite's nice value gives other
  sessions nothing.
- `cat /sys/block/*/queue/scheduler` → `[kyber]`, which ignores ionice classes; `/tmp` is tmpfs.
- So the block only cost the suite itself wall time (101s vs 47s at similar load), held the
  test-all lock longer, and skewed local suite-duration samples.

## Solution

1. Removed the renice/ionice block.
2. Kept the real lever: `py_compile.compile(src, cfile=<run tmpdir>/x.pyc)` once per run and run
   the `.pyc` (Python never caches bytecode for a script run as `__main__`). ~18-25% less CPU per
   call, measured with interleaved `getrusage` timing.
3. Made it fail loud: a non-compiling SUT stops the suite with its own SyntaxError, and a
   `python3 "$SUT_EXEC" --help >/dev/null` load probe stops it if the interpreter cannot load the
   bytecode. A silent fall-back to source would hide the loss of the speed-up; a bad-magic `.pyc`
   exits 1, which is the lint's own FAIL code.
4. Mutants run the `.pyc` their compile check already produced instead of compiling twice.
5. Inverse mutation rows now require the lint's own `failing checks -> FAIL` summary, not just
   exit 1 with no `Traceback` — "Bad magic number" exits 1 with no Traceback.

Both failure paths and the inverse-row tightening were driven: non-compiling SUT → `FATAL` rc 1;
a `python3` shim rejecting `.pyc` → `FATAL` rc 1; a shim rejecting only `mutated_inv_*.pyc` →
exactly MB-L2 and MB-L6 red; real suite 196/196.

## Key Insight

On a host that puts each agent in its own CPU cgroup, process priority is not a contention
control between sessions — only less work is. Before writing "yields to X", read
`/proc/self/cgroup`, `cpu.weight` and the block scheduler. And a verdict keyed on an exit code
alone cannot tell the program's FAIL from the interpreter's failure to load it; require the
program's own output.

## Session Errors

1. **Review script path guessed** (`plugins/soleur/scripts/fix-round-seats.sh`) — Recovery: found
   under `skills/review/scripts/`. **Prevention:** `git ls-files '*<name>*'` before invoking a
   script from memory.
2. **Scan gate fed on stdin reported `files=0`** — Recovery: passed paths as arguments.
   **Prevention:** a `files=0` receipt on a non-empty range is a calling error, never a clean scan.
3. **Background wrapper exit 1 from `grep -c` matching zero** — Recovery: read the suite's own rc.
   **Prevention:** append `|| true` to count greps inside status wrappers.
4. **Inherited, unmeasured causal claim ("yields to other sessions")** copied from the
   shellcheck-polite precedent — Recovery: measured cgroup layout and scheduler, removed the block.
   **Prevention:** for each causal claim a diff adds, run the falsifying command first (here
   `cat /proc/self/cgroup` and the queue scheduler).
5. **Silent compile fallback and an exit-code-only inverse verdict** — Recovery: loud compile +
   load probe; verdict requires the lint's FAIL summary. **Prevention:** a fallback that preserves
   correctness but hides a lost property needs a signal; a verdict must key on the program's own
   output, not only its exit code.
6. **Negative drive in a copied directory died on a missing repo fixture and measured nothing** —
   Recovery: re-drove with a `PATH` shim against the in-tree suite. **Prevention:** inject faults
   via a PATH shim or env against the real tree; check the negative fails on the intended rows.
7. **`gh pr comment` guard refused right after push** (PR head not yet updated) — Recovery:
   re-read heads and retried. **Prevention:** none needed; the head-equality guard is correct.
8. **Shellcheck exceeded the 120s tool timeout at load ~50** — Recovery: waited for the
   background completion. **Prevention:** set an explicit Bash timeout for lint calls under load.

## Tags

category: performance-issues
module: scripts/lint-encryption-posture.test.sh
