---
title: A sweep that grows one pattern per finding never closes; rule its contract instead
date: 2026-12-08
category: logic-errors
module: tests/scripts/test-jump-holder-gate.sh (C2/DR-1 workflow sweep), tests/scripts/lib/jump-holder-gate.sh
tags: [review, fix-round, static-sweep, terraform, github-actions, jq, ci-ssh, bastion, J-a, "#12867"]
issue: "#12867"
pr: "#13684"
---

# Learning: a sweep that grows one pattern per finding never closes

## Problem

J-a (#12867, draft PR #13684) adds C2: no workflow may `terraform apply` the infra root unless a blocking
`ci_key_rotation_gate` graded the saved plan it applies. The gate is reached by a static Python sweep over
`.github/workflows/*.yml` (`tests/scripts/test-jump-holder-gate.sh`).

The 14-seat panel found that the sweep missed apply forms: rows 16 (`VAR=x terraform`, `timeout`, `tofu`),
17 (`cd` inside `( )`, `pushd`) and 19 (a gate under `continue-on-error`, an apply under `if: always()`). Each
form was fixed by adding its pattern. The fix-round verifier then found SIBLING shapes of the same rows within
minutes: `"$TF" apply`, `$TERRAFORM apply`, `bash -c '...'`, `/usr/local/bin/terraform`, `eval "..."`,
`gate || true`, a gate step with its own `if:`, and a `cp` onto the plan after the gate. Ledger row 16 had
claimed "any other apply form reds"; that sentence was false when written.

## Solution

Rule the sweep's CONTRACT in its header, then make the code enforce the contract instead of a list of shapes
(`risk-tier-and-fix-rounds.md`, the "SIBLING shapes ... the defect is the test's claim" bullet):

- **Every apply the shell runs from a `run:` block is a site or a violation.** An apply is terraform's grammar:
  a command word (terraform/tofu at any path, or ANY shell variable), then only `-options`, then `apply`. An
  unreadable apply is a violation, never a skip.
- **Quoted text is a message unless it is handed to an evaluator** (eval, a shell's `-c`, ssh, sudo, env, xargs,
  timeout, doppler run), and the same holds for a heredoc fed to one. A quote that opens the command
  (`"$TF" apply`) quotes the command word and is code.
- **A gate blocks only through `if !` or `|| exit|return` non-zero.** A gate step's `if:` must equal the apply's,
  unless the apply's `if:` reads the gate step's own outputs (the real re-push shape). Any write to the plan file
  after the gate (cp, mv, ln, tee, a redirect) restarts it.
- **Out of contract, and named as owned by review:** an apply composed at runtime (`CMD="terraform apply"; $CMD`)
  or run from a script file the workflow writes.

Measure the contract on the REAL tree before trusting it. The first broadening (any `$VAR ... apply`, any quoted
text) produced 12 false positives on the 113 real workflows, all prose such as alert arguments and `LEVER="..."`
assignments, which drove the "only -options between" and "evaluator only" rules. The final reading was
`FILES=113 SITES=24 VIOLATIONS=0` in both modes. Every exemption has a must-PASS control row (C2-msg,
C2-orblock, C2-gatedep).

Two gate-library findings from the same round generalise:

- **jq `//` is not an absence test.** `(.resource_changes // [])` turns a present `null` or `false` into `[]`, so
  `{"resource_changes":null}` graded as a zero-change plan. Use `if has("k") then .k else [] end`.
- **"Replacing the bastion" is a set of resources, not the server.** Deleting `hcloud_server_network.bastion`
  (an IP change is ForceNew) or `hcloud_firewall_attachment.bastion` cuts the jump just as a server replace does.
  Match by type prefix and name (`^hcloud_[a-z0-9_]+[.]bastion([[]|$)`). A move into a module stays a residual
  (#13764).

## Key Insight

When a fix round's findings are new spellings of the rows the last round closed, adding the spellings is the
treadmill. Write down what the instrument guarantees and what it leaves to review, make the unreadable case a
violation, and test the exemptions as must-PASS rows against the real tree.

## Session Errors

1. **collision-precheck exited 10** (forwarded): overlap with J-log PR #13671. Recovery: noted; the second PR to merge rebases. **Prevention:** none needed; informational.
2. **Subagent CWD switched twice** (forwarded). Recovery: absolute worktree paths. **Prevention:** keep giving subagents absolute paths (hr-mcp-tools-playwright-etc-resolve-paths covers the shape).
3. **Network-outage subagent stalled at 600 s** (forwarded). Recovery: checks run inline. **Prevention:** give research subagents a narrow scope and a stated time budget.
4. **Plan defects** (forwarded): the holder regex never matched, a bad pin path default, and an unregistered suite. Recovery: fixed before commit. **Prevention:** run each plan-prescribed regex against a fixture before writing it into the plan.
5. **A nested heredoc broke a python rewrite of `jump-holder.test.sh`.** Recovery: wrote the head and body with Write and concatenated them. **Prevention:** never nest a heredoc inside a heredoc-fed python edit; write the payload with Write.
6. **The m_comment mutant did not go red** on the commented_only fixture. Recovery: a commented_one fixture. **Prevention:** build each mutant's fixture so that it alone differs on the mutated arm.
7. **A suite died before compaction with no verdict** (bhrw.log). Recovery: rerun. **Prevention:** a log without its RC line is UNRESOLVED, never a pass (already in work's wrapper rule).
8. **no-tofu-ssh-mutation hit rc=124 at a 600 s bound.** It was slow, not hung (687 s, then 959 s). Recovery: a 1800 s bound. **Prevention:** bound long suites from their last measured duration x2.
9. **A bash suite was edited while it ran and reported a syntax error.** Recovery: rerun. **Prevention:** never edit a test file while a detached run of it is live; rerun any suite edited mid-run.
10. **Sweep-row escaping:** `\\n` came out wrong, and `$TFBIN` in a label was an unbound variable. Recovery: sed fix and escaping. **Prevention:** build rows from a python generator file, not inline shell quoting.
11. **C2-subshell/-pushd failed** because the apply's directory was resolved before same-line `cd` events. Recovery: resolve in event order. **Prevention:** a fix to a resolver needs a same-line row and a cross-line row.
12. **LM2/LM3 mutation anchors "did not land"** after editing the code they anchor. Recovery: re-anchored. **Prevention:** after editing a mutation-anchored library, run the suite once before moving on.
13. **`pgrep -f` was blocked by a hook.** Recovery: `list_runs` / `ps -eo`. **Prevention:** use `source plugins/soleur/scripts/lib/proc.sh; list_runs` first.
14. **Guard 2's allow-list count was off by one:** a comment I had added to action.yml was itself a hit. Recovery: count measured per pattern. **Prevention:** measure per-pattern hits before writing an allow-list count.
15. **`gh issue create` was refused three times:** no milestone; then a body file the gate could not read, because the earlier blocked command never wrote it; then the wrong filing exit for a guard finding. Recovery: Write the body to /var/tmp, `meta/machinery`. **Prevention:** write the body with Write first, and choose `meta/machinery` for any gate, guard or probe finding.
16. **lint-orphan-test-suites hit rc=124 at a 300 s bound** after printing "0 orphaned". **Prevention:** bound it at 900 s, and read its verdict line, not the rc of the timeout.
17. **guard-vacuity-floor went red:** three new floor-bearing suites under `.github/actions/` were in neither scope, and the deferral ledger grew to 49. Recovery: promoted the five J-a suites (all FIRE). **Prevention:** any new floor-bearing suite outside COVERED_DIRS needs a PROMOTED_FILES row in the same commit (work's repo-global-ratchet rule).
18. **lint-shell-capture-exit found 3 new findings in my test code.** Recovery: `|| x=""` and an explicit `return`. **Prevention:** run it with `--baseline` (the runner's form) before each commit that adds shell.
19. **The PR was CONFLICTING,** so every pull_request workflow was suppressed. "2 pass, 3 pending" looked normal. Recovery: merged origin/main (ADR-327 append-only union; PROMOTED_FILES union). **Prevention:** read `mergeable` after every push and before reading checks (review's checklist already says so).
20. **The verifier's first completion notice carried no report.** Recovery: SendMessage asked it to resend. **Prevention:** none; a harness quirk.
21. **The first fix round's sweep fixes did not close their class** (rows 16, 19). Recovery: the contract ruling above. **Prevention:** when a finding says "a lint misses spelling X", rule the contract in the first fix.
22. **The first contract draft had 12 false positives on the real tree.** Recovery: grammar-shaped command words, and evaluator-only quoted text. **Prevention:** run a broadened sweep on the real tree before writing its rows.
23. **A YAML fixture `run: "$TF" ...` parsed as a quoted scalar.** Recovery: a block scalar. **Prevention:** a fixture line that starts with a quote goes in `run: |`.
24. **T10a/T10b broke when the holder login was added,** because the stub's login mode was global. Recovery: per-alias `<alias> <mode>` lines and a new T10c. **Prevention:** a stub's failure mode should be keyed by target from the start.
25. **Only 1 of 10 fix-round seats could run** (subagent budget). Recovery: attested `coverage=degraded` for both the panel and the fix round. **Prevention:** never attest full coverage; the full fix round is owed before ready.
26. **A grep over action.yml printed 42 KB** (hr-never-run-commands-with-unbounded-output). Recovery: the output was persisted to a file. **Prevention:** cap every grep over a large file with `| head` or `-c`.

27. **A gate tightening broke a suite in another subsystem, and CI could not show it for two commits.** `has("format_version")` refused the repo's synthesized plan fixtures (`{"resource_changes":[...]}`), which turned `inngest-link-flip-workflow.test.sh` red. The PR was CONFLICTING when the change landed, so no pull_request check ran. Recovery (V10): loosened the gate so the fixtures passed, which also let a `{"resource_changes":[]}` with no `format_version` and a `terraform show -json` of state through. That was wrong: fix round 2 restored the `format_version` requirement, made the absent-`resource_changes` arm require `planned_values`, and fixed the fixtures instead (see #31). **Prevention:** before tightening a shared gate's input contract, grep every suite that feeds it a stub (`git grep -l '"resource_changes"'`) and run the ones that reach it.

28. **I ran `git checkout -q --detach origin/main` inside the worktree by mistake.** Recovery: `git switch -q feat-one-shot-12867-jump-a` at once; the tree was clean at 6756f2c199, so nothing was lost. **Prevention:** inspect another ref with `git show <ref>:<path>` or `git diff <ref>`, never by moving HEAD in a working worktree.
29. **The scan gate refused: semgrep 1.188.0 segfaulted (rc -11) under the default 16 MB stack.** Recovery: ran the gate under `(ulimit -s 65536; ...)`; tracked on #10082. **Prevention:** that issue's fix; until then, raise the stack limit before the scan gate.
30. **Fix round 2's sweep findings were sibling shapes of round 1's** (`!` prefix, `|| { echo; exit; }`, a quoted command word mid-line, a loose dependency exemption, writes to the graded JSON). Recovery: re-ruled the contract to three whole-line blocking shapes and read every other spelling as not blocking. **Prevention:** the sibling-shapes bullet in the fix-round reference; a sweep should whitelist the blocking forms, never blacklist the non-blocking ones.
31. **V10 loosened a production gate to make test fixtures pass.** The fixtures were wrong (Terraform always emits `format_version`); the gate was right. A second suite, `test-git-data-wipe-wedge.sh`, had the same fixture shape and went red when the gate was tightened again: its analyzer feeds every gate a synthetic plan, and a refusal reads as "gated", so three mutation rows lost their RED. Recovery: `"format_version":"1.2"` in both suites' fixtures. **Prevention:** when a gate change reddens a fixture, ask which one matches the real producer before changing either; fix the fixture when the gate matches the producer.
32. **The ci-ssh-key.tf rotation recipe was ruled with an RB1 negative check `apply[^"]*-replace` that matched `tfapply plan -replace`.** Recovery: `[[:space:]]apply`. **Prevention:** anchor a negative regex on the token boundary of the word it names.
33. **One parity test (B10, inngest) failed on a bun per-test timeout at load 20** (11.4 s against the 5 s default). It passed on rerun with `--timeout 60000`. **Prevention:** none beyond reading a no-message `(fail)` with a duration over 5 s as a timeout, not a defect.

## Triage

| Item | Recurring? | Disposition |
|------|-----------|-------------|
| 21, 22 (sweep treadmill) | recurring | routed: one example sentence on review's sibling-shapes bullet |
| 17, 18 (repo-global ratchets) | recurring | covered by work's rule; ran them this round |
| 19 (conflict suppresses CI) | recurring | covered by review's mergeable check |
| 15 (filing gate) | recurring | covered by the hook's own message |
| 25 (seat budget) | recurring | disclosed in the Review-Evidence comment |
| 29 (semgrep stack segfault) | recurring | file-tracked: #10082 |
| 30 (sibling shapes in round 2) | recurring | covered by the fix-round reference's sibling-shapes bullet; applied this round |
| 31 (gate loosened for fixtures) | recurring | prevention line above; both fixture sets fixed this round |
| the rest | one-off | noted |

## Related

- `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` (sibling-shapes bullet)
- `knowledge-base/project/learnings/2026-09-04-every-fix-reintroduced-the-class-it-was-fixing.md`
- `knowledge-base/project/specs/archive/20261209-175649-feat-one-shot-12867-jump-a/review-ledger.md` ("Fix round 2026-12-08")
- #13764 (deferred P3s, including the module-move residual)

## Amendment — 2026-12-10 (run-time binding, J-a rounds 1-5)

**Problem.** The ruled contract above did not end the treadmill. The sweep drew sibling shapes in fix rounds 1
and 2, the verification pass, and rounds 3 and 4, each on an axis the round-1 contract had left fail-open
(directory resolution, command-word quoting, condition parsing). The structural fix arrived in round 4, at the
owner's choice and against the lead's recommendation to defer it: the gate runs `terraform show -json` on the
saved plan itself, records a sha256, and a bound checks it right before each apply. Round 4's seats found that it
held under every test.

**Solution.** The binding was feasible at the first sibling round: every one of the 24 sites already ran
`terraform show -json` on the plan in the same step and directory, which one read confirms. At the first round of
sibling findings, ask whether the real tool can enforce the property at run time on the real artifact; if yes,
that binding is the class fix, and the static sweep stays only as a site-discovery pre-filter with every axis
fail-closed.

**Key Insight.** A contract for a stand-in limits the treadmill; it does not end it. Replacing the stand-in with
the real tool at run time ended it. The owner also had to invent the structural option at the escalation
decision: the lead had offered only panel sizes and a deferral. Item 4 of
`plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` now carries both: the class ledger's
`run-time-binding=` field answered at the first sibling round (the SIBLING bullet), every axis of a ruled sweep
contract defaulting to a violation, and the escalation options with the structural fix in this PR as option (a).
See also `run-time plan binding` in `knowledge-base/project/glossary.md`.
