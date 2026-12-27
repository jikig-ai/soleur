# Codex marketplace updates and hook trust

PR #14164 preserves approval for unchanged hooks when users upgrade skills.
The original installation remains available until the replacement passes
its own discovery, approval and freshness checks. Codex remains the only
authority for hook trust. The [onboarding guide](../../../../engineering/codex-onboarding.md)
describes the user-facing checks in both directions.

## Test Scenarios

- Install the generated channel into an empty Codex home. Expect discovery of both skill roots and every approved command, with the hooks initially untrusted.
- Exercise the installed hooks against synthetic events and verify the browser credential guard denies the unsafe fixture.
- Stage both packages alongside the original plugin. Reject missing approvals, stale files, identical edits in both local copies and mismatched releases.
- Verify that rollback refuses a modified original plugin. Restore the original content, verify its independent approval and then remove the pair.
- Upgrade a skill and expect the new content with unchanged hook approvals. Upgrade a hook dependency and require a new review.
- Publish to a disposable Git remote. Reject a different tree, a non-main source and unrelated history. Verify idempotent reruns and delayed older releases.
- Browser: Open the generated getting-started page at desktop and mobile widths. Verify the migration link, command order, shell operators and readable instructions in the Codex section.

## Review

The panel reviewed `0d5be0a772` in waves. The risk threshold was aggregate
pattern. The table groups duplicate findings by their cause. The proposed
fixes are in the review commit for PR #14164.

| Raw finding | Canonical defect | Reporting seats | Planned fix |
|---|---|---|---|
| UI-01, PAT-01, GHIST-1 | Missing PR workflow registration | user-impact-reviewer, pattern-recognition-specialist, git-history-analyzer | Register the workflow and cancel superseded PR runs |
| AS-03, CQ-02, DIG-3, PAT-03, DV-01 | Verification order can displace a newer release | architecture-strategist, code-quality-analyst, data-integrity-guardian, pattern-recognition-specialist, deployment-verification-agent | Queue writers and enforce source ancestry |
| AS-01, CS-02, PAT-02, SEC-02, GHIST-2 | A Git rewrite can select the freshness authority | architecture-strategist, code-simplicity-reviewer, pattern-recognition-specialist, security-sentinel, git-history-analyzer | Isolate the HTTPS lookup from project and user configuration |
| AS-02, CQ-01, DIG-1, DM-01, DV-02, GHIST-3, SEC-01, TS1, TD1 | Two mutable copies can agree on stale content | architecture-strategist, code-quality-analyst, data-integrity-guardian, data-migration-expert, deployment-verification-agent, git-history-analyzer, security-sentinel, typescript-reviewer, test-design-reviewer | Verify installed content against the published commit |
| AS-04, CS-01, TD2 | Non-runtime files can invalidate approvals | architecture-strategist, code-simplicity-reviewer, test-design-reviewer | Minimize and assert the entire hook package inventory |
| AS-05, CS-03, CQ-03, AN-1, PAT-04, UI-03 | Developer smoke check omits the companion checksum | architecture-strategist, code-simplicity-reviewer, code-quality-analyst, agent-native-reviewer, pattern-recognition-specialist, user-impact-reviewer | Use the installed pair's digest as well as checkout expectations |
| DIG-2, DM-02, SEC-03, UI-02 | Restored hooks can be untrusted | data-integrity-guardian, data-migration-expert, security-sentinel, user-impact-reviewer | Verify the original installation before removal |
| UI-04 | Installation continues when hooks fail | user-impact-reviewer | Chain all install steps |
| PERF-01 | A wrapper's child can hold discovery open | performance-oracle | Close the read stream at the deadline and signal the launcher |
| TS2, TD3 | Generated files can supply their own expectations | typescript-reviewer, test-design-reviewer | Assert the catalog, declarations and complete skill inventory against source |
| PAT-05 | Changes to the builder or publisher can skip their tests | pattern-recognition-specialist | Register both script dependencies |
| DIG-1 follow-up | A saved command can verify the wrong Codex home | data-integrity-guardian | Match the loaded skill paths with the active installation |
| TS3 | An unchecked fixture write can leave the test home | typescript-reviewer | Use the known real checkout path within the disposable home |
| TD4 | Local draft skills can invalidate a published release check | test-design-reviewer | Compare tracked skills and check the installed digest |

The publication workflow passes a Git tree ID between jobs. The publisher
compares it with a fresh build. The helper treats that argument as supplied
by its caller. The release environment and main-only job hold write authority.
The test fixtures have only a local Git remote and disposable Codex homes.
