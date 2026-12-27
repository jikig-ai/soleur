# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-fix-13347-14085-git-dir-shape-overlay/knowledge-base/project/plans/2026-12-13-fix-13347-14085-git-dir-shape-overlay-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-fix-13347-14085-git-dir-shape-overlay-20261213T122908Z

### Errors
None

### Decisions
- **0-byte `alternates` anchor scope (Ruled by CTO agent, 2026-12-13):** Allow ONLY `objects/info/alternates` when `!st.isSymbolicLink() && st.isFile() && st.size === 0 && st.nlink === 1` (`isInertSandboxAlternatesAnchor` exported from leaf `host-git.ts`); keep `commondir`, `objects/info/http-alternates`, and `info/grafts` unconditionally refused even at 0 bytes.
- **Sibling `git-isolated-push-dir.ts` + Guard 1 `G1-HD8` (Ruled by CTO agent, 2026-12-13):** Fix `apps/web-platform/server/git-isolated-push-dir.ts` in this PR with the same `lstatSync` + `isInertSandboxAlternatesAnchor` predicate for `objects/info/alternates` (keeping `http-alternates` unconditionally refused) and re-anchor `G1-HD8` in `apps/web-platform/test/approval-guard1-mutation.test.sh` so all five isolated-push callers recover post-sandbox.
- **`HostGitRefusedError` sub-reason shape (Ruled by CTO agent, 2026-12-13):** Keep `readonly reason` unchanged, add optional closed path-free `readonly detail?: HostGitDirShapeDetail`, embed `(${detail})` in `HostGitRefusedError.message`, propagate `detail` in structured log/Sentry `extra` across all 6 consumers (`connected-repo-git`, `worktree-config-seed`, `git-data-replication`, `context-queries-hook`, `workspace`, `session-sync`), and preserve `{ cause }` in `ensureGitDataRemote` so `replicateToGitData` unwraps/re-throws under `op: "git_data_replication_refused"`.
- **`ensureWorkspaceRepoCloned` lock serialization (Ruled by CTO agent, 2026-12-13):** Wrap the entire `ensureWorkspaceRepoCloned` flow (including `isValidGitWorkTree` fast path, pointer/corrupt heal, `graftFn`, `seedWorktreeConfig`, and `fetchFromGitData` + overlay) inside one outer `withWorkspacePermissionLock(workspacePath, ...)` after stateless/reap pre-checks, removing all 3 inner lock calls (zero re-entrancy deadlock) and testing with async `execFile` + real `withWorkspacePermissionLock`.
- **ADR addenda & CPO sign-off (Ruled by CTO agent & CPO agent, 2026-12-13):** Append dated 2026-12-13 addenda to `ADR-050` and `ADR-309` in this PR (no C4 changes; `c4-count-parity.test.sh` 13/13 PASS); CPO sign-off recorded as `approved` for `brand_survival_threshold: single-user incident`.

### Components Invoked
- `soleur:plan`
- `soleur:deepen-plan`
- `soleur:engineering:cto`
- `soleur:product:cpo`
- Deepen Security & Edge-Case Reviewer

## Operator Constraints
- Hard prerequisite before J-b2 merge (CTO T6): fix and deploy #13347 and #14085.
- Do NOT dispatch `bastion-host-replace` before J-b2 (CTO T1-amended).
- Do NOT ship T4's `web-2=NO_SESSIONS` shortcut; both web-1 and web-2 actively serve at LB weight 1.
- Do NOT execute J-b2 merge (`gh pr merge 14048 --squash`) or `gh workflow run jump-dial-probe.yml --ref main -f arm=holder` without a single operator typed `go` naming BOTH exact commands AND 24h clean `uf_c_before` window + `verdict=GO ok=20 bad=0 unverified=0`.
