# Replying when the operator asks to rely on CI during the ready guards

Read this from [ready-run-wait.md](./ready-run-wait.md) when the operator asks whether to rely on CI (or to stop the local runs) while the pre-ready guards are still running.

1. **Answer first, visibly.** Reply in your next text block, before you stop, cancel or skip anything. Never agree in thinking only.
2. **Name what is left and what it costs.** List each guard that has not run yet on this head, with its measured local cost:
   - the anchoring pair (`repo-wide-containment` and `plugin-root-anchoring`): about 20 s;
   - each closed-set token sweep the preflight selected: its row in `scripts/suite-durations.tsv` (milliseconds) when that file exists, otherwise "not measured";
   - any other guard from ready-run-wait.md not yet run, with its cost there when the file gives one.
3. **Say why the cheap guards matter.** #13657: the plugin-root anchoring suite went red in CI after its local run was skipped, and that cost a CI cycle the 20 s local run would have saved.
4. **Offer exactly two options:**
   - **finish the cheap guards (recommended)**: run the guards named in step 2 now; the full local battery stays deferred to CI.
   - **stop all**: run none of them; CI is the gate.
5. **Record a "stop all" answer.** Write the operator's own words as the `- ci-is-the-gate:` bullet in the branch's `session-state.md` exactly as [operator-constraints.md](../../one-shot/references/operator-constraints.md) item 5 (the mid-session writer) says, and confirm it the way that item says. The token's meaning for the local gate is in [affected-gate-contract.md](./affected-gate-contract.md). A choice held only in thinking is not recorded. The token waives the local battery, not the ratchet lane: the lane's PASS is still taken before `gh pr ready`.

**Why:** #13391 and #13441 — a rely-on-CI request was agreed in thinking or applied to the cheap guards too, and CI then failed on a guard a short local run would have caught.
