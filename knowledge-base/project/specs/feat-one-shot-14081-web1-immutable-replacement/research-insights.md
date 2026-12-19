# Research Insights Scratch — Immutable web-1 Replacement

## Premise Validation (2026-12-19)

- Branch: `feat-one-shot-14081-web1-immutable-replacement`; base `74482ae721b54d04e3b4f629c430b0e5a0dfd7ae`. Rejected tooling head: `5dd8c2ca882b8ee7a7a0da6e4f59e7e23c3629dc`; its manager/test override is staged for revert. Worktree is leased at `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14081-web1-immutable-replacement`.
- Live issue reads: #14081 OPEN; #6964 OPEN; #14409 OPEN; #14367 OPEN; new scoped repair #14419 OPEN. PR 1 #14307 and PR 2a #14349 are MERGED. Drafts #14408 and #14414 are OPEN.
- Prior CTO re-scope requires immutable replacement with a separate web-1 design resolving #6964, scoped web-2/web-1 plans, fresh stock, connector safety, image coherence, trigger containment, tested rollback, and exact per-command authorization.
- Collision precheck returned exit 10 for #14081/#6964/#14409/#14367. Hits are existing draft #14408 and #14397. #14397 changes `tunnel.tf`, jump-holder tests/evidence, `web-hosts-generic.test.sh`, and ADR-327; it is a different jump-holder vehicle. Avoid those files unless required and re-read holder state before implementation.
- No brainstorm from the last 14 days is relevant. The sibling PR 2b plan and CTO decision register supply the approved direction and constraints.

## Rejected Tooling Override and Review Record

- The first manager invocation lacked `--yes` and exited at its prompt. The retry created a nested worktree because the manager used the linked worktree's local root when the common-dir bare probe was false. The worktree was moved with `git worktree move` to the shared root, registration and lease were verified, and the empty nested parent was removed. Dependency installation was skipped with `--no-install`; `markdownlint` is unavailable and no markdownlint pass is claimed.
- Case 23 was added test-first. Historical RED: 67 passed / 3 failed. Historical GREEN after the override: 70 passed / 0 failed, plus nine neighboring suites. These results apply only to the rejected override and are not evidence for the current reverted tree.
- Both deterministic scan gates returned `SOLEUR_REVIEW_SCAN_GATE ok engine=shellcheck files=2 rules=0 findings=19 scanned=2 unscannable=0`. Raw ShellCheck exits 1 on main and head with 19 existing rows each; severity-error checking passed. This is not a zero-finding claim.
- Review panel: git-history and code-quality found no issues; pattern, architecture, security, test-design, and agent-native found root ownership, separate-git-dir, degradation, symlink containment, and test-evidence gaps. Security rated SEC-01 P1; other findings were P2/P3.
- CTO ruling on 2026-12-19: reject head `5dd8c2c`; revert its override and inadequate Case 23 rather than hardening them inline. The complete resolver, pin validation, physical containment at every write/delete sink, degradation handling, ownership corrections, documentation alignment, and adversarial matrix exceed 100 lines and require separately scoped P1 issue/PR #14419. The original nested-create symptom remains until that repair lands.
- SEC-01 was confirmed by the CTO as pre-existing with new linked-worktree reachability from the override. Synthesized same-device sentinel results: parent-main `outside_sentinel=deleted`, head-main `outside_sentinel=deleted`, parent-linked `outside_sentinel=intact`, head-linked `outside_sentinel=deleted`.
- PR #14414 CI cancellation classification: the `semver:patch` label was applied at 19:49:11Z. `secret-scan.yml` triggers on `labeled` and uses cancel-in-progress concurrency. Run `50531958041` was cancelled and replacement run `50531965313` succeeded on the same head. Smoke rows have the same supersession shape. These are not failed scans; evaluate every same-name row and run history.
- Session-error addition: several commands used the misspelled workdir `jikag-ai` instead of `jikig-ai` and failed before execution. Prevention: copy the absolute worktree path from the environment block and verify `pwd` before Git/GH commands. A volumes query also failed because the API returns volume IDs, not volume objects; query `/volumes/<id>` separately instead of indexing IDs as objects.

## Fresh Live Evidence (read-only, 2026-12-19)

- Hetzner servers: web-1 `soleur-web-platform` id `123931471`, running, `cx33`, `hel1`; web-2 `soleur-web-2` id `181190882`, running, `cpx22`, `hel1`. Web-2 placement group `soleur-web-spread` id `1739811` contains only `181190882`; web-1 placement group is null.
- Fresh stock through `tests/scripts/lib/stock-preflight-gate.sh` and the read-only token stdin path: `cx33 hel1 available=false`; `cpx22 hel1 available=true`. Availability is a point-in-time indicator, not a reservation or rollback proof; re-read immediately before any destroy.
- Volumes: web-1 `106443278` (`soleur-web-platform-data-luks`) is `available`, 20 GiB, `hel1`, attached to server `123931471`, with `protection.delete=true`. Web-2 `107059048` (`soleur-web-platform-data-web-2`) is `available`, 20 GiB, `hel1`, attached to `181190882`, with `protection.delete=false`. Preserve web-1's existing volume and passphrase; do not format, recut, or recreate them.
- Recent runs: latest listed web-platform release `50468646850` succeeded at 2026-12-19T09:05:00Z on `74482ae721`; latest listed infra apply `50364488037` succeeded at 2026-12-18T18:48:39Z on `1921819ef8`; latest listed deploy-fix apply `50338978136` succeeded at 2026-12-18T16:31:46Z on `df242a4cd5`. Forward terminator evidence remains run `50116132731`; PR 2a authenticated application evidence remains run `50339713894`. These are historical evidence, not authorization for a new replace.
- Connector-holder census and fresh holder-specific Better Stack readback are still pending. Test fixtures are not live holder evidence. Do not claim the current holder set from the earlier `web-2`/`bastion` record without a fresh read.

## Institutional Learnings Applied

Required-reading candidates from the internal research (repository pattern pages themselves are all `required_reading: false`):

1. `knowledge-base/project/learnings/2026-07-23-terraform-destroy-guard-address-vs-physical-id-and-replace-recovery-arm.md` — pin expected old server and physical volume IDs; allow bare create only for an absent host address, never the sole-copy volume.
2. `knowledge-base/engineering/architecture/decisions/ADR-148-web-host-replacement-is-a-dist-gated-dispatch.md` — web-1 needs a reviewed name-specific gate/target set; preserve stores by omission and re-fire web-1-only provisioners.
3. `knowledge-base/engineering/architecture/decisions/ADR-119-luks-at-rest-for-the-live-workspaces-volume.md` — the volume is the only workspace copy; header/passphrase escrow does not prevent data loss. Preserve volume/mapper and require mounted readback.
4. `knowledge-base/project/learnings/2026-10-06-terraform-show-json-configuration-is-declaration-not-state.md` — use `.values` plus logs and fresh existence reads to classify partial recovery; declaration is not applied state.
5. `knowledge-base/engineering/operations/runbooks/web-host-replace.md` — exact parent SHA and coherent released digest are mandatory; absent and tainted recovery differ; never use `latest`.
6. `knowledge-base/engineering/architecture/decisions/ADR-346-private-network-tls-termination-for-deploy-webhook.md` — rollback is compatibility-preserving and partial; restore wildcard listener before PR 2a/older revert and retain alert/state resources.
7. `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` — committed holders and live connectors differ; unreadable census/identity refuses, and jump-holder safety needs authenticated rehearsal.
8. `knowledge-base/project/learnings/2026-09-20-the-deploy-arm-that-said-success-had-deployed-someone-elses-commit.md` — identify the release arm by resolved checkout and served SHA, not `workflow_run.head_sha` or green labels alone.
9. `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md` — health uses a trailing 16-minute window; take per-holder unions, never sums. Its exactly-one-non-web-1/no-bastion verdict does not fit the current two-holder topology and needs a fresh ruling.
10. `knowledge-base/project/learnings/2026-11-05-an-allow-skipped-needs-allowance-leaked-an-approval-failure-into-three-downstream-write-jobs.md` — a skip does not identify its reason; downstream writes require the intended apply's success, not merely “not failed.”
11. `knowledge-base/project/learnings/2026-11-08-a-merge-that-edits-registry-cloud-init-auto-replaces-the-registry-host-and-the-plan-checked-only-the-apply-workflow.md` — enumerate every trigger path and live workflow before claiming containment.

Also applied: `2026-07-07-immutable-redeploy.md` (target dependent NIC/volume/firewall attachments and prove guest NIC), `2026-07-15-replace-shaped-ops-are-net-zero-on-the-resource-they-exhaust.md` (stock, not free account slots), `2026-07-26-a-green-test-run-is-only-evidence-for-what-it-actually-ran.md` (positive requirement arms and emitter-budget deadlines), `ADR-263-guest-side-fresh-boot-luks-for-web-hosts.md` (generation/server-ID anchor and no format arm), `ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md` (keep existing mutex, explicit run sequencing), `2026-10-01-i-joined-two-evidence-rows-without-asking-how-often-each-is-emitted.md` (declare cadence/reset semantics), `2026-11-16-web2-kernel-currency-replace-five-operational-traps.md` (confirm old runs completed and start soak after a fresh probe), and `2026-06-04-cron-silence-was-bwrap-userns-drift-not-turn-budget.md` (new gates dark-launch first).

## Property List

- **P1 — compliant web-1 replacement:** replace web-1 immutably while preserving the existing LUKS volume/data, apex DNS, tunnel ingress, placement/attachment dependencies, and web-1-only provisioners.
- **P2 — pre-destroy evidence:** no destroy until fresh exact-type/location stock, exact-SHA released-image coherence, scoped-plan grading, live connector identity/safety, and named rollback evidence are green.
- **P3 — ordered availability:** one host at a time, web-2 before web-1 only while another live connector holder is proven; never concurrent replacement.
- **P4 — fresh-boot proof:** exact merge/apply/release run IDs plus generation/server-ID-anchored boot, mapper, webhook, TLS, peer, and holder-specific evidence prove the new instance.
- **P5 — host-scoped recovery:** distinguish absent versus tainted state and destroy-landed/create-failed from create-succeeded/verification-failed; recover with last-known-good coherent image and parent configuration, never the sole-copy volume or whole-PR revert.
- **P6 — trigger and authorization containment:** enumerate every trigger, suppress in-place applies, explicitly sequence the independent release, and require separate exact-command approval for every production command.
- **P7 — no-SSH observability:** workflow logs, boot trails, Vector/Better Stack rows, and per-holder readbacks expose every failure mode without interactive host steps.

## Cut List

- **In-place delivery deviation → P1/P6:** cut; `hr-prod-host-config-change-immutable-redeploy` requires immutable replacement.
- **New manifest collector or same-apply canary → P2/P4/P7:** cut; existing scoped-plan, image-coherence, boot-trail, release, and Better Stack evidence covers the required properties, and new deploy gates require separate dark-launch validation.
- **Whole-PR git revert → P5:** cut; recovery must be host-scoped and compatibility-preserving with exact server/volume identity.
- **New mutex or release framework → P6:** cut; existing skip markers and `web-1-swap` remain, with explicit run sequencing rather than another locking subsystem.
- **Worktree-manager rewrite → none of P1–P7:** cut from the replacement design; the complete root-containment repair is tracked separately in #14419 and is not expanded into this plan.
