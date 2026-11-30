# Decision record: feat-one-shot-inngest-cli-pin-bump-v1-53-0

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Target version | technical | Ruled by CTO agent, 2026-11-29: v1.53.0; if any halt row is worse than v1.45.1, retarget to the newest stable tag that passes - it is `releases/latest`, and v1.54.0 has a tag but no release |
| Evidence location | technical | Ruled by CTO agent, 2026-11-29: `knowledge-base/engineering/operations/references/inngest-cli-respike.md` - archive-kb moves spec directories |
| Stale #9224 in rule-audit.yml | technical | Ruled by CTO agent, 2026-11-29: fix here, point at `## Bump procedure` step 7 - a section name does not go stale when an issue closes. Moved to PR 2 by the split ruling |
| Apply-window tracker and probe | technical | Ruled by CTO agent, 2026-11-29: new tracker; delete the 7463 probe; add a version probe. Version-agnostic design superseded by ruling A below |
| Claims outside check 7 | technical | Ruled by CTO agent, 2026-11-29: re-measure, re-stamp, register; no gate change - widening is separate work |
| sha/version skew window | technical | Ruled by CTO agent, 2026-11-29: state it in step 7 and Rollback, comment on #12742 before merge, file an interlock follow-up - mismatch fails closed and boots a dark host |
| Spike rows beyond the procedure | technical | Ruled by CTO agent, 2026-11-29: halt rows and record-only rows as listed in the plan Phase 2 - they cover the measured source changes; rollback duplicates are record-only unless a duplicate can repeat a user-visible write |
| Brand-survival threshold | technical | Ruled by CTO agent, 2026-11-29: `single-user incident`, `requires_cpo_signoff: true` kept - the merge commits the binary the next replace boots, so host-inertness delays the harm without lowering the tier; CPO sign-off is recorded in the plan, not here |
| Split recommendation (43 files, 4 roots) | technical | Ruled by CTO agent, 2026-11-29: split - PR 2 carries FR-8 and the probe swap and may merge first once the halt rows pass; the probe no longer closes the tracker |
| A: probe semantics | technical | Ruled by CTO agent, 2026-11-29: notify-only exit 5, literal target 1.53.0, NOT YET unless the committed pin equals it - exit 0 closes the tracker early and on a pre-flip revert |
| B: zot mirror as a merge condition | technical | Ruled by CTO agent, 2026-11-29: require a green `mirror_only` run for v1.1.74 - both v1.1.74 runs left zot unpopulated |
| C: emergency rollback arm | technical | Ruled by CTO agent, 2026-11-29: revert and repin cloud-init together to an image zot serves (v1.1.74 once proven, else v1.1.73) - version and sha must agree |
| D: failed rollback row | technical | Ruled by CTO agent, 2026-11-29: halt when the v1.45.1 restart control passes - the Postgres backup does not restore Redis |
| First-step retry takes a throttle slot on v1.53.0 | technical | Ruled by CTO agent, 2026-11-30: accepted, recorded behaviour change; no retarget, no code change - no halt row covers it, nothing is lost, and it tightens the #8611 bound |
| Zero-run traces and anchorless SQLite spans | technical | Ruled by CTO agent, 2026-11-30: one separate issue, not inline - the zero-id predicate could flip the `traces` plan to a sequential scan, which aborts the whole retention job. Second reviewer: #11856 already covers it, so recorded there instead of a new issue |
| Poll self-heal claims outside the diff | technical | Ruled by CTO agent, 2026-11-30: correct the rest here; file one issue for the coverage gap - H9 tells responders to wait for a poll that never comes. Second reviewer dissented on a new issue; recorded on #12859. Two comments in `ci-deploy.test.sh` (the #4650 AC9 and #5145 headers) keep the old wording: the file exceeds the review scan's ShellCheck time bound |
| SQLite spans retention fix inline | technical | pending - assumed: inline, per the fix-inline default (data-integrity seat advised a separate issue; 4 files, test-first, re-measured in run 46424321553). Both CTO spawns of this run were used; rule it at release with the `overlap vehicle` row |
| `mirror_only` dispatch for v1.1.74 | operator (production-mutating) | Not requested and not performed by this plan; ruling B does not authorize it |
| Dispatch of `inngest-host-replace` | operator (production-mutating) | Not requested by this PR; owner authorization belongs to the tracker |
| Merge timing of #13153 under the #12931 infra freeze | operator (schedule) | Settled by the runbook (CTO ruling D5): hold as draft until the Phase 3 step 6 reopen; an exception is the operator's priority call on #12931 and is not requested |
