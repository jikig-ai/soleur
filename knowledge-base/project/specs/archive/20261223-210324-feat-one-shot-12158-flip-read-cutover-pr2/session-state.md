# Session State

run_health_dir: .soleur/runs/feat-one-shot-12158-flip-read-cutover-pr2-20261222T211144Z

## Plan Phase

- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-12158-flip-read-cutover-pr2/knowledge-base/project/plans/archive/20261223-210324-2026-12-22-feat-flip-read-token-tier-b-cutover-pr2-plan.md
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

## Review of PR #14562 at `73c0c781be`, 2026-12-23

14 of 14 seats returned (class code, tier single-user incident, design-risk no). No defect in the shipped workflow, Terraform or relay code. Scan gate: `ok engine=mixed files=5 rules=220 findings=20 scanned=4 unscannable=0`; all rows shown are older lines. The coverage consult added two leads.

**Structural cause (one root for most findings):** the delivery of the token moved, but the texts and tests that describe a failure were still written for the old delivery. Repairs named one symptom per cause, warnings lived only in the plan, and the test pins matched spellings instead of the property. The fixes work at that level: one decision list for the repair, one runbook home for each rule, and derived sets in the test (every opener of `soleur-inngest/prd`, every Terraform file).

dedup: 60 raw → 30 unique. This table was written after the first fixes were made in the working tree, and before any fix was committed.

| Raw finding | Defect key | Seats | Disposition |
|---|---|---|---|
| AN-1, AN-4, AN-5, CQ-1, PAT-1 | repair-classification | agent-native, code-quality, pattern | fixed, `inngest-server.md` |
| AN-2, AS-5 | bare-replace-command | agent-native, architecture | fixed, two-loader form in repair 2 |
| AN-3, AN-6, U1, U2, U6 | outage-order | agent-native, user-impact | fixed, both orders and the plan |
| AS-1, AS-2, CQ-2, U5 | revert-and-rerun-rule | architecture, code-quality, user-impact | fixed, runbook, ADR-241, plan |
| AS-4, CQ-3, SEC-1 | remaining-routes | architecture, code-quality, security | fixed, both ADRs and the plan |
| CS-1, SEC-2, TDR-8 | comment-stripper | simplicity, security, test-design | fixed (C16) |
| PERF-1 | slow-yaml-loader | performance | fixed, about 260 s to 81 s wall on the loaded host |
| TDR-1 | repair-needles | test-design | fixed, plus mutant m2r |
| TDR-2, TDR-3, TDR-4 | relay-rows | test-design | fixed, v.2c, pf.14, v.9, v.12, v.15 |
| TDR-5 | rows-for-new-checks | test-design | fixed for H3, H7, H8a, H8b (C21) |
| TDR-6 | secret-put-back | test-design | fixed, `gh secret set` and every root |
| CS-6, TDR-7, TS-1 | duplicate-I1-block | simplicity, test-design, typescript | fixed, removed |
| PAT-2 | superseded-delete-command | pattern | fixed (C20) |
| AS-3, PAT-3, PAT-7 | stale-c4-edges | architecture, pattern | fixed (C23) |
| PAT-4 | census-row-comment | pattern | fixed |
| PAT-5 | d2-deviation | pattern | fixed, ADR-282 |
| CS-8, PAT-6 | two-dated-notes | simplicity, pattern | fixed |
| CQ-4 | destroy-not-yet-logged | code-quality | fixed, `.tf`, relay, census |
| CQ-5 to CQ-8 | header-and-A6-table | code-quality | fixed |
| U3, U4, U7 | impact-section | user-impact | fixed; the silent stale copy is accepted (C19) |
| CS-2 to CS-5, CS-7, CS-9 | cuts | simplicity | fixed (C21) |
| P1-1, P1-2, P1-4, P1-6 | structural-paths | structural | fixed (C15) |
| P1-3, P1-5 | structural-residuals | structural | upload ban fixed; the rest stated in the suite header (C15) |
| SEC-3, TDR-9 | sibling-openers (older) | security, test-design | fixed (C17) |
| DIG-1 | disk-key-name (older) | data-integrity | fixed (C18) |
| AN-7 | replace-command-without-pin (older) | agent-native | fixed, one flag |
| SEC-4, TS-2 | older nits | security, typescript | closed, not worth a change here |
| PERF-2, TDR-10 | suite-weight (older) | performance, test-design | left to the regeneration script (C22) |
| consult 1 | ack-clears-every-delete (older) | coverage consult | stated in the plan's impact section; G4 and G6 are the controls |
| consult 2 | lost-ack-recovery | coverage consult | fixed, runbook; ten displaced push runs exist, the last on 2026-12-07 |

class=cq-assert-anchor-not-bare-token round=0 class-fix=landed run-time-binding=yes, the preflight body is executed and the Terraform reader runs on the real tree

### Fix round 1, on `73c0c781be..7faf4840b4`, 2026-12-23

13 of 13 seats returned: no P1. Scan gate: `ok engine=mixed files=7 rules=220 findings=20 scanned=6 unscannable=0`; `git blame` puts all 20 rows on lines older than the range. The first canary went to a general-purpose agent, which the guard does not cover, and printed; repeated with a review seat it was denied, and only then were the seats sent.

dedup: 39 finding headings in 12 seat files → 17 rows (corrected 2026-12-23; first written as 34 → 18). Written before the round's fixes were committed.

| Raw finding | Defect key | Seats | Disposition |
|---|---|---|---|
| UI-1, AN-8, CQ2-1, AS2-1 | lost-host-skips-resume | user-impact, agent-native, code-quality, architecture | fixed: steps 1 to 4 are skipped, step 5 is not |
| CS2-1, PERF-4, R2-TDR-1 | m35-in-a-subshell | simplicity, performance, test-design | fixed: fed by redirection, so it counts |
| DIG-2, SEC-R2, UI-4, AN-9, AS2-4 | disk-key-repair-text | data-integrity, security, user-impact, agent-native, architecture | fixed: points to the §5c procedure; the false "locks the volume" is gone |
| AS2-2 | re-run-of-a-displaced-apply | architecture | fixed |
| CS2-2 | delete-command-under-dispatch-advice | simplicity | fixed: paragraph moved |
| UI-2, UI-3 | lost-pushes-and-replayed-steps | user-impact | fixed, plan and outage step 5 |
| SEC-R1 | route-through-DOPPLER_TOKEN_PRD | security | fixed, ADR-241 and plan |
| SE2-1, SEC-R3, R2-TDR-3 | sibling-rule-claim | structural, security, test-design | claim narrowed, three reader gaps fixed (C25) |
| structural P3s | upload in a composite, plain file, nested folders | structural | nested folders fixed; the rest are residuals (C25) |
| PAT2-1, PAT2-2, PAT2-3 | c4-leftovers | pattern | fixed |
| CS2-3 | env-binding-claim | simplicity | fixed, ADR-241 |
| CS2-4 | CS-7 marked fixed | simplicity | correction: the `.tf` header was cut from 59 to 56 comment lines only, and the rehearsal command is still in two runbooks; both left as they are |
| CQ2-2 to CQ2-6 | leftover wording | code-quality | fixed |
| AN-10 | open ends of the case list | agent-native | fixed |
| AS2-3, AS2-5 | revert fallback | architecture | fixed |
| R2-TDR-2 | wrapped-secret-set | test-design | fixed: continuations joined, rows d7c and d7d |
| TS-4 | pins-that-do-not-block | typescript | fixed: back in I1 (C26) |

class=sibling shapes round=1 class-fix=landed run-time-binding=no, a token made in the same apply is unknown in the plan and another root's plan lacks these resources (C25, Terraform behaviour not tested)
class=cq-assert-anchor-not-bare-token round=1 class-fix=landed run-time-binding=n/a (m35 is a counting defect in the harness)

### Fix round 2 (the last targeted round), on `7faf4840b4..80d9dffb6f`, 2026-12-23

13 of 13 seats returned: no P1. The code-simplicity and pattern seats replied without a findings file. Scan gate: `ok engine=mixed files=4 rules=225 findings=2 scanned=3 unscannable=0`; both rows are on one older line. Every round-1 finding is closed, except the wording leftover CQ3-2 below. No seat contradicts a ruling. Written before the round's fixes were committed.

| Raw finding | Defect key | Seats | Disposition |
|---|---|---|---|
| DIG-3, DIG-4, SEC-S1, SEC-S3, AS3-1, AN-14, UI2-4, CS3-4, CS3-5, CQ3-4, PAT3-1, PAT3-2 | restore-from-state-then-replace | data-integrity, security, architecture, agent-native, user-impact, simplicity, code-quality, pattern | fixed: one stop, "Before any host replace after a restore from state", used by Route B, the "Doppler secret deleted" row and `names-luks-key`; it says no comparison is built and names the two false proofs. The false "drift plan covers that" is corrected in the runbook and ADR-282 |
| CS3-1, AN-11, CQ3-3 | dead-token-matches-wait-for-Doppler | simplicity, agent-native, code-quality | fixed: the list is keyed on the text in the brackets |
| AN-12, CQ3-1, UI2-1 | redelivery-recipe-wrong-App-and-no-deadline | agent-native, code-quality, user-impact | fixed: customer App, 3 days (GitHub docs), stop before the PATCH; recipe, outage step 5 and plan |
| UI2-2, SEC-S2 | who-reads-soleur-prd | user-impact, security | fixed, ADR-241 and plan |
| CS3-2, CS3-3, AN-13, AN-15 | revert-rule-order | simplicity, agent-native | fixed: code-only revert first, name check second with the full command and its own go, dead token after the revert |
| SE3-1, R3-TDR-1 | brace-in-a-comment-read-as-a-block | structural, test-design | fixed: regression from a93dee2a69; rows m39 and m40; the same 632 blocks on 137 files |
| R3-TDR-2 | put-back-check-silent-on-a-read-error | test-design | fixed: decided on the output |
| SE3-2, SE3-3 | residual list incomplete | structural | listed in the suite header, no new shapes (C25) |
| SE3-4 | state and direct Doppler reads | structural | recorded already (#14331, #13790) |
| DIG-5, UI2-3 | header-damage and notice conditions | data-integrity, user-impact | fixed |
| UI2-5 | approvals after an outage | user-impact | fixed: outage step 5 names the replay check |
| AS3-2, CQ3-6, PAT3-3 | ADR-282 markers | architecture, code-quality, pattern | fixed; the addendum lists every edit |
| CQ3-2, CQ3-5, CQ3-7, CS3-6 | wording and counts | code-quality, simplicity | fixed |
| CQ3-8 | task 4.6 ticked without a record | code-quality | the comments exist: #14335 (issuecomment-7990128205), #14331 (issuecomment-7990128887) |
| CQ3-9 | "only opener" in two `.tf` comments | code-quality | assigned to the arm-token PR (CTO ruling on #12158) |
| PAT3-4 | rollback and resume "consume" the arm token | pattern | fixed |
| PAT3-5 | three replace commands without the server id | pattern | fixed |

class=restore-from-state-then-replace round=2 class-fix=landed run-time-binding=no, the text is a stop for a person; nothing reads the value
class=cq-assert-anchor-not-bare-token round=2 class-fix=landed run-time-binding=n/a (the block reader is a source scan)

### Verification pass on `27e1fb4b6c`, and the fixes after it, 2026-12-23

One seat, no P1, 2 P2, 3 P3. Fixing them after the verification pass makes this a third round, so it goes to the full class panel.

| Finding | Defect | Disposition |
|---|---|---|
| V-1 (P2) | the redelivery recipe cannot read the customer App's key, and leaves it in `/tmp` | fixed: the recipe is cut; the text sends the reader to the customer App's Advanced settings, as `key-rotation.md` does, and says why Option B must not be reused |
| V-2 (P2) | the outage order called every `names list exit <N>` a dead token | fixed: it defers to the case list in `inngest-server.md`; a timeout or a Doppler incident means do not rotate |
| V-3 (P3) | two more sentences said rollback and resume consume the arm token | fixed at both, checked against `scripts/cutover-inngest.sh` |
| V-4 (P3) | replace instructions without the server id | fixed at the four places named, and at two siblings in `zot-registry-revert.md` and `vector-redeliver.md` |
| V-5 (P3) | a one-line resource with a quoted `#` or `//` inside `${...}` | listed as a residual in the suite header, no new shape (C25) |

class=recovery-step-makes-it-worse round=3 class-fix=landed (V-1 cut to facts, V-2 points to the one case list) run-time-binding=no, the text is for a person
class=cq-assert-anchor-not-bare-token round=3 class-fix=not (covered by the stated residual) run-time-binding=no (C25)

### Escalated round 1 on `73c0c781be..fd62ded534`, 2026-12-23

13 of 13 seats, no P1. The P2 findings come down to four defects; the rest is P3 wording. All fixes are text.

| Finding | Seats | Disposition |
|---|---|---|
| CS3-1, CQ5-1, AN-16 (P2); SEC4-1, SEC4-2, AN-17, AN-18, CQ5-4, CQ5-5, PAT4-5, AS4-2, UI3-2, DIG-6, PERF-5, PAT4-6 | the redelivery text was corrected below the old recipe, not replaced; two callers still named the recipe; "shows no failure" and "no JWT recipe" were false | fixed: one text with where, who, how long, and why not the ops App or the API; both callers point to it |
| OBS-1 (P2) | the log command for the token verdict printed the loader's script text and hid the bracket text | fixed, and measured on run 51172828583: the old command prints 45 lines with 25 `refused`, the new one the 5 rendered lines |
| UI3-1 (P2) | the replay check for approvals (23 hours) stood after the redelivery (3 days) | fixed: the replay check is first, and the text says that only the user can send an approval again |
| PAT4-1 (P2, older) | `write_token_stale` also covers a Doppler fault, and its recovery order starts with a replace | fixed in the dated note and in outage step 5; separate exit codes in `cutover-inngest.yml` go to the arm-token PR |
| CS3-2, OBS-3 | the outage order pointed to a case list that does not fit the reverted state | fixed: the rule stands alone |
| CS3-3, AN-19 | "the rehearsal" was not explained at three places, `reason` missing | fixed: each place says that the `plan_only=true` dispatch prints the full command |
| SEC4-3, CQ5-2, AS4-1, PAT4-4 | a third arm-token sentence in `inngest-luks-cutover-6894.md`; the header of `inngest-arm-write-token.tf` | runbook fixed; the `.tf` header is assigned to the arm-token PR |
| AS4-3, CQ5-3, PAT4-2, PAT4-3 | replace instructions without the server id, and a row that denies the id-pin | runbook rows fixed; the messages of `scripts/cutover-inngest.sh` (3) and three follow-through scripts are assigned to the arm-token PR (each is refused before any destroy) |
| SEC4-4 | no text for a leaked token | fixed: the exception stands in repair 2 |
| OBS-2, OBS-4 | the second reader of the token and the quick-reference row | fixed |
| DIG-7, DIG-8 | `fail_key_absent` did not forbid a reboot; the hold after a restore was recorded nowhere | fixed |
| PERF-6, CQ5-6, PAT4-7 | `key-rotation.md` called the redelivery limit unverified | fixed |
| UI3-3 | only pushes were named as lost | fixed; the four event types are in `CUSTOMER_GITHUB_EVENT_TABLE` |
| UI3-4 | no way back for a push older than 3 days | not added: unconfirmed, and the text errs on the safe side |
| SE4-1, R5-TDR-1 | the residual list of the sibling rule is incomplete | fixed: the header and ADR-241 say that the list is not complete (C25: no new shapes) |
| R5-TDR-2 | no row covers the put-back check's decision on the output | accepted, not fixed: the check is a control of the suite itself |

class=recovery-step-makes-it-worse round=4 class-fix=landed (one text per procedure, callers only point) run-time-binding=no, the text is for a person
class=cq-assert-anchor-not-bare-token round=4 class-fix=landed (the claim is narrowed, not the list extended) run-time-binding=no (C25)

### Escalated round 2 on `fd62ded534..1e58d794fa`, 2026-12-23

13 of 13 seats, no P1, three distinct P2, the rest P3. All fixes are text. This was the last full panel (`fix-round-cap: capped escalations=2 cap=2 source=tally shas=eaabafbe0f,3ed9c57e5e post_cap=0`); the fix gets one verification seat.

| Finding | Defect | Disposition |
|---|---|---|
| OBS5-1 (P2); AS5-3, CQ6-2 | the `instrument-fault` row led a `names-read` failure to a rotation of a live token | fixed: do not rotate; the fault is in the check's environment; `names-token` points to the "is empty" case |
| UI4-1 (P2); DIG-9, CS4-3, AN-21, PAT5-3, AS5-1 | the "on hold" issue was looked for on one replace route only | fixed in the outage order, the state to dispatch matrix, and the two smaller runbooks |
| PERF-7 (P2); CS4-1, PERF-9 | the `write_token_stale` order depends on a relay script that cannot find the repository from its archived folder, and then allowed a replace | fixed: one order, how to run the script, and no replace while the relay itself fails |
| SEC5-1, SEC5-2, SEC5-3, CS4-2 | leaked key: "revoke the old slug" could hit the new token; the readable keys were not named | fixed in repair 2, ADR-241 N5 and the `.tf` header |
| TS6-1, CQ6-1 | the rehearsal was named without `confirm` and `reason` | fixed at the three places |
| AN-22, UI4-2, PERF-8, SEC5-4, PAT5-1, AS5-4, SE5-1, CQ6-3 | `key-rotation.md` still ordered a redelivery for the ops App | fixed; the issue text in `scripts/key-rotate.sh` goes to the arm-token PR, and the runbook says to skip it |
| PAT5-2, AS5-2, SE5-2 | ADR-241 "Carrier" cites the old order | dated marker; the same sentence in `inngest-arm-write-token.tf` goes to the arm-token PR |
| OBS5-2, AN-20, UI4-3 | no text for an unrun step, no query for the replay check, an expired approval | fixed |

class=recovery-step-makes-it-worse round=5 class-fix=landed (the replace is gated on proof that the token is dead, at each route) run-time-binding=no, the text is for a person
