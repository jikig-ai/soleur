---
title: Preserve Codex hook approval across Soleur skill updates
module: Soleur Codex Plugin Packaging
date: "2026-12-14"
problem_type: integration_issue
category: integration-issues
component: tooling
symptoms:
  - "Codex marked 14 approved hooks as modified after a README edit."
  - "Restoring the original file restored all 14 approvals."
root_cause: scope_issue
resolution_type: code_fix
severity: high
tags: [codex, hook-trust, plugin-packaging, marketplace-upgrades]
---

# Preserve Codex hook approval across Soleur skill updates

## Problem

Codex reported `plugin contents changed` after the user had approved all
14 hooks. In a disposable home, changing one README reproduced the failure.
The hook commands had the same hashes. The plugin content hash changed.
A commit pin kept that hash stable but stopped updates.

## Solution

Build both packages from one checkout. Keep commands, executable helpers
and injected instructions in `soleur-hooks`. Keep independently updated
skills in `soleur`. A new hook package identity requires its own review
in `/hooks`. Never transfer approval hashes across installations.

Run the following from the repository root.

```bash
bun test plugins/soleur/test/codex-*.test.ts
bun scripts/test-codex-marketplace.ts
```

In disposable homes, Codex 0.177.3 and 0.177.4 discovered 117 skill entries
and 14 hooks. A skill edit arrived with approvals intact. A helper edit
required review. This test uses a local Git remote and cannot confirm the
first public release.

## Session Errors

1. A documentation edit invalidated approvals on the original install.
   **Prevention:** Assert the full inventory of the approved package and test both update paths.
2. Matching dirty copies or a saved health command from a different Codex home could authorize removal. Rollback initially checked too late.
   **Prevention:** Check the active installation against the committed manifest and verify the replacement before either removal. Keep fixture writes inside the test home.
3. The workflow inventory missed a row, delayed runs could displace newer builds and draft skills affected local checks.
   **Prevention:** Register workflows and test dependencies, queue publications, check source ancestry and compare the build with tracked files.
4. A launcher could leave a child holding stdout past the discovery deadline.
   **Prevention:** Close the pending read before terminating the launcher.
5. A self-hosted billing qualifier disappeared and mobile readers had to scroll to see the branch name.
   **Prevention:** Run the hosted-claims suite and check rendered commands at mobile width.
6. Sandbox restrictions, lookup limits, command syntax errors, an inline scanner receipt and test contention interrupted checks.
   **Prevention:** Verify CLI usage and primary documentation, isolate test homes, accept the scanner's inline receipt and use the bounded capacity wait.
7. Installed fixture scripts resolved the repository inside the plugin cache.
   **Prevention:** Use `scripts/ready-repo-scanning-guards.sh` from the target checkout.
8. TypeScript exhausted the default 2 GB heap.
   **Prevention:** Use a process-scoped Node heap allowance for the full web-platform type check on a host with sufficient memory.

## Related documentation

- [Native discovery checks](../2026-09-11-codex-native-plugin-discovery.md)
- [Packaging decision](../../../engineering/architecture/decisions/ADR-215-codex-plugin-reuses-canonical-soleur-components.md)
- [Migration and rollback](../../../engineering/codex-onboarding.md)
