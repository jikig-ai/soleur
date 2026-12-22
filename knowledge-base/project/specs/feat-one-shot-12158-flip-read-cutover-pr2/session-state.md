# Session State

run_health_dir: .soleur/runs/feat-one-shot-12158-flip-read-cutover-pr2-20261222T211144Z

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-12158-flip-read-cutover-pr2/knowledge-base/project/plans/2026-12-22-feat-flip-read-token-tier-b-cutover-pr2-plan.md
- Status: complete
- Plan artifact: complete
- Scope check: only plans/ and specs/ paths changed (helper rc 0)
- cto_spawns=1 (C14, 2026-12-22)

### Errors
None blocking. No full suite was run. External research and registry discovery were skipped. Whether --match-head-commit holds inside the merge queue is unverified.

### Decisions
- The verify gate was met on 2026-12-22 and expires at 2026-12-23T21:24:45Z or on a voiding event; a re-run needs a new typed owner go.
- The secret's resource block goes and its -target line stays, so the merge apply plans the delete; the merge needs an ack-destroy line in a commit body.
- Of 30 P3 findings, 7 are fixed, 3 deferred to #14335 and #14331, 20 rejected with reasons.
- Rollback is a revert of this PR on its own owner go.

### Components Invoked
soleur:plan, soleur:deepen-plan, CTO (three rulings), CPO, terraform-architect, architecture-strategist, security-sentinel, test-design-reviewer, learnings-researcher

## Operator Constraints

- constraint: No relay stage (incl. Tier-B seed apply/verify) without the owner's explicit go quoting the exact command.
- constraint: V4 is OUT of scope: ruled by the CTO agent on 2026-12-20 and filed as 14448. Do not add the infra-credentials loader to any apply workflow on.push.paths.
- constraint: Any host replace, op=resume, op=rollback or arm-token revoke is production-mutating and needs a typed owner go naming the exact command. A menu pick is not authorization.

## Work Phase (Phases 0 to 4), 2026-12-22

### Phase 0
- `origin/main` merged (`6fc813642e`). Six open PRs touch a `.tf` file of the web-platform root (#14533, #14529, #14398, #14397, #13557, #11592); none adds or deletes a `resource`, `removed`, `moved` or `import` block there.
- The loader input `inngest-flip-read-token` exists on `main`.

### Red runs, before the cutover edits
| Suite | Exit | What was red, and why |
|---|---|---|
| `apps/web-platform/infra/inngest-host-replace-preflight.test.sh` | 1 | static: `step-keys`, `token-env-binding`, `token-overwrite`, `loader-optin`, `flip-read-secret-readers`; behaviour: the empty-token repair lacked the loader step, `relay-tierb-secret` and `verify`; Terraform: `secret-resource-count`, `token-ref-count`, `secret-name`. The mutants are skipped by design while the live tree is red |
| `plugins/soleur/test/terraform-target-parity.test.ts` (I1) | timeout | I1 failed on `toEqual`: `DOPPLER_TOKEN_INNGEST_FLIP_READ` was still in the step env. The run was cut at 165 s; four other tests hit their per-test timeouts under load, which is not a measurement, and all passed later |
| `tests/scripts/test-infra-privileged-tier-census.sh` | 1 | live G8k `missing=['workflows/apply-web-platform-infra.yml::inngest_host_replace'] extra=[]` (this is also Guard 2 row 7); G4c was green, as planned. The same run showed two faults of the edit itself, both fixed: a wrongly escaped needle in the U+212A mutant and the exact `MUTANT_FLOOR` still at 376 |
| `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh` | 1 | 106 passed, 6 failed: w.19, v.3, v.3b, v.4, v.9, v.15 (wording and rollback pins). The four pf.13 rows (TDR2-3) and v.2b (PERF-3) were green at once: they record behaviour that the script already had |

### Guard 2 rows 4 to 6, after the cutover edits
One line was reverted at a time in the live tree, then restored and compared byte for byte. Each run was cut after the live rows, so its exit code (124) is not a verdict; the FAIL line is the evidence.
- Row 4, opt-in kept and the `IFR_OPTIN_EXPECTED` entry reverted: G8k red, `missing=[] extra=['workflows/apply-web-platform-infra.yml::inngest_host_replace']`.
- Row 5, `INTENDED_DESTROYS` entry reverted: G4c red, `orphans=['apps/web-platform/infra github_actions_secret.doppler_token_inngest_flip_read']`.
- Row 6, `-target` line deleted: G4c red with the same orphan.

### A6 reader set, the part an agent can read (names only)
- Repo search: the readers in `.github` are the loader and its caller jobs; outside it they are operator tools under the owner's own Doppler login. The table is in `infra-credential-tiers-8209.md`, §Inngest flip-read token.
- GitHub names: `DOPPLER_TOKEN_INFRA_PRIVILEGED` exists on the environments `infra-privileged`, `web-platform-infra-apply`, `inngest-cutover` and `workspaces-luks-cutover`, each with the single branch policy `main`; no repo, organisation or Dependabot secret has that name.
- Not done: the Doppler listing (owner go) and the comment on #12158.

### Green runs, on the content of `498d178fdc`
| Suite | Exit | Count |
|---|---|---|
| `apps/web-platform/infra/inngest-host-replace-preflight.test.sh` | 0 | 99 passed, 89 mutants |
| `plugins/soleur/test/terraform-target-parity.test.ts` with `workflow-file-size` and `c4-canonical` | 0 | 665 passed |
| `tests/scripts/test-infra-privileged-tier-census.sh` | 0 | 965 passed |
| `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh` | 0 | 112 passed |
| `.github/actions/infra-credentials/infra-credentials.test.sh` | 0 | 610 passed |
| `apps/web-platform/infra/inngest-replace-preflight.test.sh` | 0 | 261 passed |

`actionlint` exits 1 on the workflow, on `main` too: the same 14 findings on both, none of them SC2215.

### Revert simulation
In a scratch worktree, since removed: `git revert --no-commit` of this branch's six non-merge commits exited 0, and the tree was identical to the merged `origin/main`. The four suites then passed: preflight 69, parity 627, census 956, relay 106, each exit 0. This proves the code half only. The apply that would recreate the secret was not run.
