---
title: "Symmetric-arm fail-open in multi-mode flag flippers and cleanup-masked reorder assertions"
date: 2026-12-16
category: security-issues
tags: [credential-broker, feature-flags, flip-sh, test-guards, mutation-testing, issue-11637, issue-13946]
symptoms:
  - "flip.sh credential-broker prd off cleared FLAG_CREDENTIAL_BROKER=0 while credential-broker-orgs still had active orgs"
  - "Guard 2 post-condition directory check stayed green when spawnEgressChain cleanup deleted a newly created chain dir"
  - "New function-extracted shell test flagged UNCLASSIFIED by lint-orphan-test-suites.sh"
module: plugins/soleur/skills/flag-set-role/scripts/flip.sh, apps/web-platform/server/egress-chain.ts
---

# Symmetric-arm fail-open in multi-mode flag flippers and cleanup-masked reorder assertions

## Context

While implementing Credential Broker PR-3d1 (`#11637`, `#13946`, PR `#14262`), an 8-seat multi-agent code review (`architecture-strategist`, `security-sentinel`, `user-impact-reviewer`, `typescript-reviewer`/`code-quality-analyst`, `test-design-reviewer`, `structural-enumeration`, `performance-oracle`/`data-integrity-guardian`, `code-simplicity-reviewer`) surfaced two subtle defect classes that passed initial unit and shell suites cleanly.

## Root Cause & Solution

### 1. Protecting only one arm of a multi-arm state mutator leaves the symmetric arm fail-open

`flip.sh` has two write arms that affect the same Doppler mirror (`FLAG_CREDENTIAL_BROKER`): `--org` (project-level `<flag>-orgs` segment) and `role=prd` (`role-prd` segment). Protecting `--org off` with `compute_org_mirror_value` (checking `role-prd` in both Flagsmith envs before clearing Doppler to `0`) and pre-PUT Doppler `1` on `--org on` still left the symmetric `role=prd` arm unconditionally clearing `FLAG_CREDENTIAL_BROKER=0` on `prd off` (even while active pilot orgs remained in `credential-broker-orgs`) and writing Flagsmith before Doppler on `prd on`. Additionally, running the read-only `verify_prd_flagsmith_key_present` check *after* `audit_append` would record an orphan WORM audit row on exit 4.

**Fix (`28df94e5bb`):**

- Added `compute_role_prd_off_mirror_value()` to inspect `<flag>-orgs` fail-closed (clearing to `0` only when the segment is authoritatively absent or has zero conditions; keeping `1` on remaining orgs or any Flagsmith API/JSON error).
- Moved `verify_prd_flagsmith_key_present` before `audit_append` and moved `apply_org_doppler_mirror "1"` before `flip_segment_in_env` on `role=prd on` (matching `--org on`).
- Checked environment default (`feature_segment === null && enabled === true`) in `read_segment_state_strict` so `--org off` cannot clear Doppler while an env default is enabled.
- Pinned both `--org` and `role=prd` guard enclosures and ordering in `plugins/soleur/test/flip-credential-broker-org-mirror.test.sh` (`org_branch_ok` and `role_branch_ok`).

### 2. Post-condition filesystem checks are vacuous when error cleanup deletes the created artifact

Guard 2 required moving the 4-chain active-count check after `makeChainDir` to turn `egress-chain.test.ts` RED. Checking only `expect(dirsUnder(world)).toEqual(dirsBefore)` after `spawnEgressChain` returned failed to catch that reorder: `spawnEgressChain`'s `catch` block runs `releaseRuntime`/`rmSync(rt.dir)`, erasing the directory before returning `{ ok: false, stage: "spawn-failed" }`.

**Fix (`28df94e5bb`):**

- Injected a spy `statfsType = vi.fn(() => world.statfsType)` (called exclusively inside `makeChainDir`) on the 5th-chain refusal test and asserted `expect(statfsType).not.toHaveBeenCalled()`.

## Session Errors

1. **`grep -rn` walked `apps/web-platform/node_modules` and hung until cancelled.**
   **Prevention:** Use `git grep` for all tracked-file searches in repositories with `node_modules`.
2. **Unscoped `edit_file` target in `apps/web-platform/infra/sentry/issue-alerts.tf` matched 66 identical `lifecycle` blocks.**
   **Prevention:** Always include the enclosing unique resource name (`egress_chain_refused`) in `edit_file` targets for repetitive Terraform files, and check replacement counts in tool output immediately.
3. **Initial authoring bugs in `flip-credential-broker-org-mirror.test.sh` (Python generator walrus syntax, matching the UUID-validation `if` instead of `SEG_NAME="${FLAG}-orgs"`, unescaped `$RESP` in double-quoted `assert`, and lagging `MIN_CHECKS`).**
   **Prevention:** Run `bash -n` and the test suite immediately after edits, anchor branch parsers on unique body tokens rather than generic `if` headers, and set `MIN_CHECKS` equal to the observed count with zero slack in the same edit.
4. **New function-extracting shell suite failed `scripts/lint-orphan-test-suites.sh` (`UNCLASSIFIED`).**
   **Prevention:** Whenever adding a new `plugins/soleur/test/*.test.sh` that extracts functions by content rather than sourcing a path, declare its `AFFECTED_*_PATHS` entry in `scripts/lib/test-affected-paths.sh` in the same commit and run `scripts/lint-orphan-test-suites.sh` before committing.
5. **Symmetric `role=prd` arm in `flip.sh` omitted the `<flag>-orgs` fail-closed check and pre-Flagsmith mirror ordering added to `--org`.**
   **Prevention:** When enforcing a shared-state invariant (like a Doppler fallback mirror) on one mode of a multi-mode CLI script, enumerate every write arm targeting that shared state and apply + test the invariant symmetrically across all arms.
6. **Guard 2 post-condition directory check (`dirsUnder(world)`) was masked by `spawnEgressChain`'s error-path `rmSync`.**
   **Prevention:** To assert that an early guard runs *before* a side-effecting step whose error handler cleans up after itself, spy on an operation inside that step (`statfsType`, `mint`) rather than asserting only on post-call filesystem state.
7. **`c4-render-boundary.test.ts` timed out at 16s on unrelated whole-tree walk tests under sibling worktree CPU load.**
   **Prevention:** Run slow repo-wide tree-walk Vitest files isolated from parallel heavy suites when concurrent worktree test batteries are active on the host.
