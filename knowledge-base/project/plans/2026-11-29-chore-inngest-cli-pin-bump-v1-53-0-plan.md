---
title: "chore(infra): bump pinned inngest CLI v1.45.1 to v1.53.0 and refresh its provenance sidecar"
date: 2026-11-29
slug: chore-inngest-cli-pin-bump-v1-53-0
branch: feat-one-shot-inngest-cli-pin-bump-v1-53-0
issue: 12787
closes: 12787
type: chore
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# chore(infra): bump pinned inngest CLI v1.45.1 to v1.53.0

Spec lacks valid `lane:` (no `spec.md` on this branch), so it defaulted to `cross-domain` (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-11-29. Seats: CTO (two rounds), CPO, learnings researcher, architecture-strategist,
code-simplicity-reviewer, spec-flow-analyzer, observability-coverage-reviewer. The skill's "run every
skill and agent" fan-out and the DHH and Kieran Rails seats were not run: no Rails or UI surface.
`plan-sharp-edges.md` was grepped for relevant entries, not read in full.

**Gates:** 4.5 fires on its resource-shape arm (the merge runs `apply-deploy-pipeline-fix.yml`; see `## Hypotheses`); 4.55, 4.6, 4.7, 4.10, 4.11, 4.12 pass; 4.8 clean; 4.9 and 4.13 not triggered.

**Main corrections:** the merge freeze is binding; the probe is notify-only, because exit 0 would close the
tracker early and on a revert; check 8 does not detect an unrotated previous pin, so AC4 carries FR-1;
zot may not hold the image main pins; a failed rollback row halts the bump; the work splits into two PRs.

**Not independently run:** the 4.5 deep-dive used a single inline pass, not a dedicated agent; the CTO's later
rulings were not re-reviewed by the other seats.

## Overview

Move the committed inngest CLI pin from v1.45.1 to v1.53.0 by redoing the pin analysis in full
(`apps/web-platform/infra/inngest-cli.provenance.md`, `## Bump procedure`). The date-only refresh
recipe is not available: upstream has moved 8 stable releases. The 60-day staleness gate has been
red since 2026-11-29 00:00 UTC.

**This PR must not merge until the #12931 infra freeze lifts** (see `## Merge Precondition: #12931 freeze`).

The running binary does not change in this PR. The live flip is `inngest-host-replace`, a separate
production act that this plan never dispatches.

## Premise Validation

All measured 2026-11-29.

| Claim in the brief | Measured | Plan response |
|---|---|---|
| #12787 open, unlinked | Held. `collision-precheck.sh 12787` reports no PR and no foreign run | `Closes #12787` |
| Live apply window tracked in #9224 | **Stale.** #9224 is CLOSED (2026-10-08, executed as run 37831488134) | New tracker (FR-9); fix the same stale text in `rule-audit.yml` (FR-8) |
| Is v1.45.1 live? | **Yes.** Probe row `cli_version=1.45.1-9059f14a7`, `hetzner-175859399`, VERDICT SERVING (2026-11-29 09:10 UTC). Last `inngest_host_replace`: run 43265237672, 2026-11-12 | v1.45.1 is the true rollback target |
| Which migrations are unapplied | **None.** The directory `pkg/db/postgres/migrations` (000001 to 000010) and `schema.sql` are identical at both tags. v1.45.1 is live, so all ten are applied | Census row says "zero new"; rollback meets no schema change |
| #12985 bumps the pin to v1.1.74 | **Already on main** (#12958, commit 19bd251d05, same digest). `git merge-tree origin/main origin/soleur/inngest-pin-v1.1.74` equals main's own tree | See `## Interaction with #12985` |
| Is the web host on the same binary? | No. `soleur-web-platform` probe rows read `cli_version=1.19.4-2c8385ba8` (quiesced co-located copy) | The live read must filter `host=soleur-inngest` and `host_role=dedicated` |
| "Merge is host-inert" | **True only for the dedicated inngest host.** Check 7 forces comment edits in `ci-deploy.sh` and four probe scripts; those are in the push paths of `apply-deploy-pipeline-fix.yml`, which writes them to the web hosts | See `## What the merge triggers` |
| Sidecar cites `specs/feat-one-shot-7463-.../phase0-respike-evidence.md` | **Dangling.** `archive-kb.sh` moved it to `specs/archive/20261013-051752-feat-one-shot-7463-inngest-cli-pin-bump/` | FR-5 |

Target resolved: `releases/latest` is v1.53.0 (2026-11-12T23:02:00Z). A `v1.54.0` git tag exists
with no published release; it is not a candidate.

## Property List

- **P1** The pin names v1.53.0 and both arch checksums trace to that release's one `checksums.txt`.
- **P2** Every claim the repo makes about the pinned binary was re-measured on both binaries.
- **P3** v1.45.1 is recoverable from committed files alone, with a procedure that says what is and is not safe.
- **P4** The staleness gate and its mutation battery are green.
- **P5** The unflipped state after merge is visible and cannot be closed by memory.

## Cut List

| Mechanism | Property | Why cut |
|---|---|---|
| Widen gate check 7 to app code and bare `vX.Y.Z` | P2 | Separate gate work (CTO item 5); register the locations instead |
| Build a replace-job interlock for the sha/version skew | P3 | Follow-up issue (CTO item 6); state the hazard in the sidecar here |
| Retarget the 513-line `inngest-cli-apply-window-7463` probe | P5 | It proves a job succeeded, not which version runs (CTO item 4) |
| Commit the spike harness as a script | P2 | Reversed at review: the CI rows need the files, so they are in `references/inngest-cli-respike/` |

## Research Insights

**Measured upstream delta, v1.45.1 to v1.53.0** (tarballs re-hashed; source cloned at both tags):

- 8 stable releases: v1.46.0, v1.47.0, v1.48.0, v1.49.0, v1.50.0, v1.51.0, v1.52.0, v1.53.0.
- amd64 `9d65fd6968d077ac7350da6260bd7e866b01fe11a5b5493f86d0a28aa79ab0f8`; arm64
  `71107537849881dc460d526f0850c6fdc63505f4df71006e9c063cbccf97f4b6`. `sha256sum -c` OK for both.
  The implementer re-derives these; do not paste from here.
- Binary is statically linked at both tags; size 103.6 MB to 105.1 MB. Version string `1.53.0-d7720d230`.
- `start --help` diff: two additions, `--duckdb` and `--duckdb-reads` (default false). Nothing removed.
- Units hold: `PostgresConnMaxIdleTime` and `ConnMaxLifetime` are `* time.Minute`
  (`pkg/devserver/devserver.go`); `must be greater than 1` and idle <= open validations remain.
- `inngest pause` and `inngest resume` still have no help topic. `inngest api` gained
  `pause-function(s)`, `resume-function(s)` and `create-cancellation`.
- The four alert needle strings still occur in source. `FnCancelledName` unchanged.
- `InitializeCrons` runs at boot from the database at both tags.

**Behaviour changes the repo depends on:**

| Upstream change | Why it matters here |
|---|---|
| #5003: the `-u` startup upsert no longer clears a named app's checksum and error; `pollSDKs` pings each `-u` URL once, then only errored apps; register short-circuits on a retained checksum | The sidecar row "`--poll-interval` self-heal UNCHANGED" becomes false. It also changes the premise of #12742 item 4 and the runbook sentence "pings EVERY stored app.Url" |
| #5220: runs triggered by `function.cancelled` emit no lifecycle events | `agent-on-spawn-settle` is triggered by that event; ADR-251 requires re-measuring on a server upgrade |
| #5177: sleep IDs changed; upstream accepts duplicate wake-ups when the same sleep opcode is retried across versions | Three functions call `step.sleep`: settle grace, email ingress probe, gh-pages cert reissue (the last performs external writes) |
| Event ingest now processes every event in a batch and reports the first failure | `cron-weekly-analytics.ts` sends a 3-event batch; a retry after a partial failure can duplicate |
| Redis Lua queue scripts changed (`enqueue`, `dequeue`, `lease`, `partitionLease`, `partitionRequeue`) | Retained-Redis upgrade and rollback must be measured, not inferred |
| DuckDB dual-write (off by default) | Confirm no `EXPERIMENTAL_DUCKDB_*` or `INNGEST_DUCKDB*` variable reaches the unit |

Open upstream issues found against v1.53.0, regression status unknown: #5217 (cron catch-up runs
every missed tick after downtime), #5334 (early cancel dropped), #5335, #5336. A host replace is a
downtime, so #5217 is directly relevant to the window.

**Pipeline facts:**

- Consumers of the pin: image env carries the version (`cloud-init-inngest.yml`,
  `INNGEST_CLI_VERSION=$(printf ... "$image_env"`); the template carries the sha
  (`inngest_cli_sha256` from `inngest.tf`); mismatch exits in `inngest-bootstrap.sh`
  (`SHA256 mismatch`). **A replace between this merge and the bot pin PR's merge boots a dark host.**
  The same holds for a rollback revert.
- The app SDK is `inngest` 4.26.0 (`package-lock.json`); the previous spike used 3.54.2.
- `inngest-trace-retention.sh` `check_file` fails unless each SQL file contains the literal `v1.45.1`;
  all three files are image carriers.
- `inngest-provision-rehearsal/rehearsal.tf` and its test carry both shas and assert equality with `inngest.tf`.
- `cloud-init-inngest-bootstrap.test.sh` GuardA and GuardA2 red on this PR by design (pin and carriers
  differ from the pinned tag; exemption open as #9081). They are non-required and clear when the pin PR merges.

**Learnings applied:** `respike-measured-new-binary-never-old-20260930` (every CHANGED row names a
command run on each binary); `2026-07-20-i-swept-by-file-when-the-unit-of-truth-was-the-claim`
(sweep `v1.45.1`, `1.45.1` and the shas; classify each survivor);
`2026-07-16-...-a-forced-replace-from-a-stale-pin-ships-nothing`;
`2026-05-31-inngest-v1-loopback-gated` (query from 127.0.0.1, not from a container);
`2026-11-18-a-supersession-note-on-top-does-not-reach-the-line-a-reader-acts-on`.

**Research not run:** functional-discovery and community search (a pin bump has no registry
equivalent); external best-practice research (the procedure and source are the authority).

## Research Reconciliation

| Sidecar or runbook claim | Reality | Plan response |
|---|---|---|
| Step 5 points at the dangling spike path | Archived | FR-5 repoints to the durable reference |
| Rollback section warns of `000007` dropped column | Not applicable to v1.53.0 to v1.45.1 | Rewrite inline; do not cite the 2026-09-29 plan, which can be archived too |
| Known coupling lists one sha fixture | There are three more (rehearsal root, rehearsal test, retention literal) | FR-6 |
| "Poll self-heal unchanged" | Changed by #5003 | Re-measured row with both binaries |

## Hypotheses

### Network-Outage Deep-Dive

The merge triggers an apply on SSH-provisioned `terraform_data` (`apply-deploy-pipeline-fix.yml`). The plan does not fix
that path; it records what is known, in layer order.

1. **L3 firewall allow-list:** not verified. CI reaches hosts through the Cloudflare tunnel, not the admin-IP rule; check at merge time.
2. **L3 DNS and routing:** not verified; #12931 owns the tunnel move.
3. **L7 TLS and proxy:** runs 46194870122 (2026-11-28) and 44698355254 (2026-11-20) failed at step `CF Tunnel SSH bridge`; the last green push run is 43904676883 (2026-11-16). The cause inside that step was not read.
4. **L7 application:** not reached while the bridge fails.

AC18 re-reads this after the freeze lifts. No service-layer hypothesis is drafted before layers 1 to 3 are verified.

## Functional Requirements

FR-8 and the probe half of FR-9 ship in **PR 2**; everything else is **PR 1** (#13153). See `### Split Assessment`.

- **FR-1** Rotate `## Previous known-good pin` to v1.45.1 (both arches, dated the day of the bump). First edit.
- **FR-2** Update `## Current pin`, the header table, the three `inngest.tf` locals plus their comment block, `inngest-userdata-budget.sh`, `rehearsal.tf` and `inngest-provision-rehearsal.test.sh`.
- **FR-3** Run the re-spike (Phase 2) on both binaries and rewrite the re-verification table to v1.45.1 to v1.53.0.
- **FR-4** Re-stamp each version claim only after its row is measured. Present-tense claims move; dated history does not.
- **FR-5** Evidence lives at `knowledge-base/engineering/operations/references/inngest-cli-respike.md` (harness plus one section per bump). Repoint the sidecar's three cites and `inngest.test.sh` to the archived path or the new document. ADR-100's cite already uses the archive path and resolves; leave it.
- **FR-6** Extend the sidecar's claim register and `## Known coupling` with the locations in Files to Edit.
- **FR-7** Sidecar step 7 and rollback text state the sha/version skew window, and that the merge writes comment-only script changes to the web hosts.
- **FR-8** (PR 2) `rule-audit.yml`: replace "tracked in #9224" with "described in `## Bump procedure` step 7".
- **FR-9** (PR 1) File a live-flip tracker carrying the CPO conditions. (PR 2) Add the version probe; delete the retired 7463 probe, its test and its manifest rows. Enroll the tracker after both merge.
- **FR-10** Amend ADR-100 (pin facts and findings) and ADR-251 (re-measured lifecycle signals).

## Interaction with #12985

1. #12985 changes nothing: main already carries the same v1.1.74 ref and digest. Do not merge or close it by hand as part of this PR.
2. Merging this PR fires `mint-inngest-bootstrap-tag.yml`. It allocates one patch above every remote `vinngest-v*` tag (expected v1.1.75) and dispatches the image build.
3. The publish job opens a v1.1.75 pin PR and its supersede sweep closes the stale #12985.
4. **If the zot mirror is degraded**, the v1.1.75 PR opens with auto-merge withheld, exactly as #12985 did. The last mirror attempt (run 44832946506, 2026-11-20) failed, and the tunnel migration #12931 is still open, so plan for this arm. Recovery: once the mirror path works, `gh workflow run build-inngest-bootstrap-image.yml --ref main -f ref=vinngest-v<new> -f mirror_only=true`, confirm zot serves the digest, then merge the held PR.
5. v1.1.74 may also be absent from zot, which is the pin main boots today. That predates this PR; record it on the tracker as a window precondition.
6. If the build itself fails, no pin PR opens. Use the post-POST row of the runbook recovery table; do not cut a second tag.

## Merge Precondition: #12931 freeze

Source: `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md`, "Merge freeze"
(CTO ruling D5), read from origin/main 2026-11-29. Settled; not re-litigated here.

- **The rule.** No change under `apps/web-platform/infra/**` merges outside #12931 until the Phase 3 step 6
  reopen. From the tunnel apply until the step 5 release redeploy, nothing that triggers an apply of
  that root merges without the owner's written acceptance on #12931. The sidecar lives in that
  directory, so a date-only refresh is frozen too, and this PR triggers two applies.
- **Now.** #12931 is open and no comment on it records a reopen. Anything else is unverified until re-read.
- **Allowed.** Implement, test, push and review freely.
- **Not allowed.** #13153 stays a draft with auto-merge unarmed. The pipeline stops after review: no
  `gh pr ready`, no `gh pr merge`. This overrides the default ship step for this PR.
- **Exception.** Only the operator's priority call recorded on #12931. This plan does not request one.

**Release condition.** Merge only when all of these hold, read in this order just before merging:

1. `gh issue view 12931 --comments` shows the owner's review comment for step 6.
2. The `apply-web-platform-infra.yml` `manual-rerun` dispatch with reason `#12931 reopen` finished green after that comment.
3. A green `mirror_only` run proves zot serves v1.1.74 (CTO ruling B). Both v1.1.74 runs left zot unpopulated. The dispatch is a registry write that this plan does not authorize or perform; the order of steps is recorded on #12985.

**If instead the operator records an exception on #12931**, it replaces items 1 and 2 only. Between the
tunnel apply and the step 5 release redeploy no exception applies; there only the owner's written
acceptance on #12931 does. If the reopen run is red, stay held.

**Who watches.** The hold ends in a resume prompt in the PR body. Post one comment on #12931 naming
#13153 as queued for after the reopen, so whoever performs step 6 sees it. No dispatch.

**What a hold does, and the re-checks just before merge.** Run them on a branch freshly merged with main.

| Drift while held | Re-check | Action |
|---|---|---|
| Upstream moves | `gh api repos/inngest/inngest/releases/latest` | Still v1.53.0: continue. Newer: spawn the CTO to rule keep or retarget; a retarget redoes Phases 1 to 3, because measurements do not transfer between tags. A second move makes the CTO fix a final tag |
| Pinned release ages | v1.53.0 published 2026-11-12; the poll's 45-day trip is 2026-12-27 | Merging on or after that date files a new drift issue at the next poll; include it in the CTO re-rule |
| Capture date ages | Gate reddens on the 61st day after the stamp: 2027-01-29 for a 2026-11-29 stamp | Stamp the day the analysis was actually done. Re-stamp at merge only by the Refresh recipe (both tarballs resolve **and** upstream unmoved) or after a redone analysis |
| Live host is replaced | Re-read `cli_version` and `instance_id` | If not 1.45.1, stop: rework FR-1 and rerun the H and R rows with the live version as the baseline |
| #12742 replace happens first | Read #12742 | No skew before this merge, but main pins v1.1.74, which zot may not serve: a replace could boot dark regardless of this PR. Post that warning on #12742 at once, not at merge time |
| Main moves under the diff | Re-run the AC4, AC5 and AC12 sweeps and AC1, AC2, AC8 to AC10 | A new `v1.45.1` claim or sha copy on main is a defect to fix here |
| Pipeline state changes | Re-read #12985, the newest `vinngest-v*` tag, the zot mirror, and the last push run of both apply workflows | The 2026-11-29 failures at the tunnel bridge are not a baseline after the reopen |
| Evidence goes stale | Compare each H row's inputs (SDK lock version, unit flags, retention SQL) with main | Re-run any row whose input changed |

While held, `inngest-cli-staleness` stays red on main and on PRs that run it, its mutation suite exits 2
(baseline red), and the 2026-12-01 and 2026-12-15 polls update #12787. All expected; the job is advisory.

## What the merge triggers

| Workflow | Effect | Expected state |
|---|---|---|
| `mint-inngest-bootstrap-tag.yml` | New tag, image build, pin PR | Must succeed |
| `apply-deploy-pipeline-fix.yml` | Pushes comment-only edits of `ci-deploy.sh` and four probe scripts to web hosts | Its last three push runs failed at `CF Tunnel SSH bridge` (pre-existing, #12931). Re-read the baseline at merge time; do not use `[skip-deploy-fix-apply]`, which would add drift |
| `apply-web-platform-infra.yml` | Per-merge targeted apply; `hcloud_server.inngest` is in `OPERATOR_APPLIED_EXCLUSIONS` | Newest push run failed at `Verify tunnel ingress origins are live and origin-relative` (pre-existing) |
| `web-platform-release.yml` | Normal app release for comment-only TypeScript edits | Must succeed |

## Files to Edit

Pin and sha copies: `apps/web-platform/infra/inngest-cli.provenance.md`, `inngest.tf`,
`inngest-userdata-budget.sh`, `inngest-provision-rehearsal/rehearsal.tf`, `inngest-provision-rehearsal.test.sh`.

Check-7 followers (same directory): `inngest-bootstrap.sh`, `inngest-inventory.sh`,
`inngest-enumerate-reminders.sh`, `inngest-doublefire-probe.sh`, `inngest-wiped-volume-verify.sh`,
`ci-deploy.sh`, `betterstack-logs-alerts.tf`, `inngest-host.tf`, `inngest.test.sh`,
`inngest-inventory.test.sh`, `inngest-enumerate-reminders.test.sh`, `inngest-doublefire-probe.test.sh`,
`inngest-wiped-volume-verify.test.sh`.

Outside check 7's regex: `inngest-trace-retention.sh`, `inngest-trace-retention.sql`,
`inngest-trace-retention.sqlite.sql`, `inngest-tls.tf`; `apps/web-platform/lib/inngest/list-runs.ts`,
`server/inngest/functions/agent-on-spawn-requested.ts`,
`test/server/inngest/agent-on-spawn-lifecycle.test.ts`, `server/inngest/client.ts` (only if the
checkpointing arm is measured); `scripts/cutover-inngest.sh`.

PR 2 only: `.github/workflows/rule-audit.yml`, `scripts/test-all.sh`, `scripts/suite-durations.tsv`,
`scripts/suite-shard-legs.tsv`.

Other (PR 1): `knowledge-base/engineering/architecture/decisions/ADR-100-*.md`,
`ADR-251-*.md`, `knowledge-base/engineering/operations/runbooks/inngest-server.md` (poll sentence).

Deleted (PR 2): `scripts/followthroughs/inngest-cli-apply-window-7463.sh` and `.test.sh`.

Deliberately unchanged: `cat-deploy-state.{sh,test.sh}` and `test-inngest-host-dark-gate.sh`
(format fixtures), `encryption-posture-ledger.json` and ADR-294 (dated measurements),
`inngest-cli-staleness.test.sh` header comments (history), archives.

## Files to Create

- `knowledge-base/engineering/operations/references/inngest-cli-respike.md`
- (PR 2) `scripts/followthroughs/inngest-cli-live-version-12787.sh` and `inngest-cli-live-version-12787.test.sh`

## Open Code-Review Overlap

`#12784` (anchor `inngest_luks_wrong_volume` needles in `betterstack-logs-alerts.tf`).
**Acknowledge:** different rule in the same file; this PR changes one version comment there.

## Implementation Phases

### Phase 0: Preconditions

- Run the staleness gate; record rc=10 with exactly one FAIL (age).
- Re-read `releases/latest`. If it is no longer v1.53.0, stop and have the CTO re-rule the target.
- Re-read the live `cli_version` with `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 3h --grep SOLEUR_INNGEST_SERVER_PROBE --limit 6`, decoding `.raw | fromjson | .message` and filtering `host_role=dedicated`. If it is not 1.45.1, stop: rework FR-1 and use the live version as the spike baseline.
- Post on #12742 and the PR now: v1.1.74 is unproven in zot (runs 44624040266 degraded, 44832946506 failed).
- The skew notice is posted on #12742 at merge time (Phase 6): no replace until the bot pin PR merges; any later replace carries v1.53.0.

### Phase 1: Rotate and re-pin (FR-1, FR-2)

Rotation first. Work on the branch only; push the pin commit after the halt rows pass. `v1.53.0` in this plan means the ruled target. Then derive both shas from a fresh `checksums.txt`, `sha256sum -c` both tarballs, edit all copies, run `terraform fmt`.

### Phase 2: Re-spike (FR-3), the risk phase

Harness: native binaries under `env -i` on 127.0.0.1 high ports; containers `postgres:16-alpine` ×2 and
`redis:7-alpine` with a per-run name suffix and `trap` cleanup; SDK app at the locked 4.26.0; GQL and
`/v1` queried from 127.0.0.1. No Doppler, no production endpoint. Run every row on **both** binaries and record both commands.

**Halt rows.** Any result worse on v1.53.0 than v1.45.1 stops the bump; retarget to the newest stable tag that passes (CTO item 1, standing). An inconclusive row counts as failed. If no tag above v1.45.1 passes, keep the pin, push no bump, record the result on #12787 and end with the PR as a draft.

| # | Row |
|---|---|
| H1 | Procedure rows: flag surface, units at source, `signkey-prod-` strip, route-once, `RunsFilterV2`, `/v1/functions` 404, epoch `Time!` bound, `eventsV2` envelope, Postgres-swap/FLUSHALL, alert needles, listeners |
| H2 | ADR-251 I-1: cancel, finish-timeout and failure each settle exactly once (#5220) |
| H3 | State written by v1.45.1 (sleeping run, cron, pending scheduled event) boots on v1.53.0 with the same Postgres and Redis; each completes exactly once |
| H4 | `--sdk-url` changed from http private to https on retained rows: stored URL row, registration, errored-app recovery, no double fire (#5003) |
| H5 | Wiped Redis with retained Postgres and an unchanged app: crons re-arm without a checksum change |
| H6 | App down at the first ping, then up: registration recovers within the poll interval |
| H7 | SDK 4.26.0 signed streaming with checkpointing off |
| H9 | Rollback: v1.45.1 boots on v1.53.0-written Postgres and Redis and loses no in-flight work. Halt if it fails while a v1.45.1 to v1.45.1 restart control passes (CTO ruling D: the Postgres backup does not restore Redis) |
| H8 | `inngest-trace-retention` SQL and status codes against a v1.53.0-written schema, both dialects |

**Record-only rows:** R1 duplicate sleep wake-ups counted during H9; R2 cron catch-up after a simulated downtime (#5217); R3 partial batch failure; R4 #5334
differential; R5 hashed-key auth for `list-runs`; R6 no native TLS flag; R7 `inngest api
pause-function` as a possible drain (input to #9219); R8 checkpointing arm (optional, gates the `client.ts` comment).

If R1 or R3 shows a duplicate that repeats an external or user-visible write, spawn the CTO with the result; do not decide inline.

### Phase 3: Re-stamp and document (FR-4 to FR-8, FR-10)

Re-stamp by claim, row by row. The three retention files move together. Rewrite the sidecar
rollback text inline: revert the locals, rotate the previous-pin section, merge, **wait for the pin PR**, then replace; zero schema delta; Redis and sleep caveats from H9 and R1.
Emergency arm when the pin PR is held (CTO ruling C): in the same revert, repin all four refs in both
cloud-init files to an image that already bakes v1.45.1, after confirming zot serves its digest
(v1.1.74 once proven, otherwise v1.1.73, which loses the schema-10 emitter). AC6 reds (advisory); Vector pins must agree; the
revert also mints a new tag and bot PR.

### Phase 4: Tracker (PR 1) and probe (PR 2) (FR-8, FR-9)

PR 2 is its own branch off main, `Ref #12787`, and touches nothing under `apps/web-platform/infra/`. It may merge first, once the halt rows pass. Its probe reads NOT YET until the pin lands.

Write `inngest-cli-live-version-12787.sh` from `inngest-luks-field-8525.sh` (shared `inngest-probe-row.sh`
selector). It is notify-only (CTO ruling A). Literal target `1.53.0`; newest dedicated row by `dt`, at most
3 h old, `server_active=active`. Exit 5 (ACTION REQUIRED, never closes) when the row and the committed
pin both equal the target; 2 when the row or the pin differs or the server is not active; 3 for query, credential, selector,
zero-row, stale-row, pin-parse or `unknown` faults. Never 0 or 1. Replace the old suite's registration in `test-all.sh`; regenerate the
manifest with `regenerate-shard-manifest.py --incremental --write`. File the tracker and the interlock follow-up now, without the directive; add the `follow-through` label and the column-0 `<!-- soleur:followthrough ... -->` block with a full ISO `earliest=` only after both PRs merge, because a non-date parses as epoch 0 and the script is not on main before then. The tracker closes by its checklist, never by the probe.

Tracker content (the live list is #13203, which supersedes the rollback trigger and duplicate check below after review): full `user_data` delta sign-off; pre-flip Postgres backup; single-scheduler check;
zot serves the pinned digest; pin PR merged; quiet window; list sleeping and running runs (settle,
ingress probe, cert reissue must be idle); enumerate pending reminders before and after, each arrives
exactly once; duplicate-step-effect check in sleeping runs (the double-fire probe buckets cron runs and
cannot see it); H2/H3 production analogues; any lost reminder or duplicate action triggers rollback;
decide beforehand who tells an affected user; rollback binary proven on the resulting state (H9); v1.53.0 image and the emergency image both present in zot; whether the cut falls before or after #12742's 2026-12-10 date is the operator's schedule call.

### Phase 5: Verify

Run the gate, the mutation battery and the affected suites, then the sweeps in the acceptance criteria.

### Phase 6: Hold, then merge

Stop at a reviewed draft. Resume only on the release condition; run the re-check table; then make the PR ready and merge.

## User-Brand Impact

- **If this lands broken, the user experiences:** scheduled agents and reminders that silently do not run, or a sleeping run that wakes twice and acts twice, once a later replace boots the new pin. A merge alone changes nothing a user sees. Vectors found at review, carried by #13203: a step executing at a hard kill runs again (a GitHub write by `turn-N-tool-I`, a billed call by `turn-N-claude`), and the first attempt has no undo handle; a run more than 10 minutes past its start when the scheduler resumes is cancelled instead, which is the expected outcome for a run in progress: the write stays on GitHub while the card reads Failed, with no Undo or Retry; the scheduler stays dark until `op=resume` is approved; GitHub deliveries that failed while dark are not retried.
- **If this leaks, the user's data is exposed via:** a substituted scheduler binary, which holds event payloads, the signing key and the database URI. The control is the committed per-arch sha256 the host verifies before install.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one lost reminder or duplicated agent action harms a real user; same tier as the previous bump.

CPO sign-off: granted 2026-11-29 for the host-inert merge, conditional on the tracker conditions in Phase 4. It does not authorize the replace. `soleur:engineering:review:user-impact-reviewer` runs at review.

## Infrastructure (IaC)

### Terraform changes

Three literals and comments in `inngest.tf`; comment edits in `inngest-host.tf`, `inngest-tls.tf`, `betterstack-logs-alerts.tf`; two literals in the rehearsal root. No new resource, provider or variable.

### Apply path

(b) `apply_target=inngest-host-replace`, outside this PR. `hcloud_server.inngest` is excluded from every per-merge apply.

### Distinctness / drift safeguards

The pending `user_data` diff on `hcloud_server.inngest` grows by the sha. Other diffs (including the public `sdk_url`, #12742) are already pending and apply together.

### Vendor-tier reality check

None: no vendor resource is created.

## Downtime & Cutover

No serving surface goes offline at merge. The later replace is destroy and recreate (minutes of
scheduler downtime, in-flight runs killed). A zero-downtime path was considered: two schedulers on one
Postgres and Redis would double-fire, which ADR-100's single-scheduler rule forbids, so the residual
downtime stays and is bounded by the tracker's window and its own owner authorization.

## Observability

```yaml
liveness_signal:
  what: inngest-cli-pin-probe.sh verdict (committed pin) and cli_version on the dedicated host's SOLEUR_INNGEST_SERVER_PROBE row (running binary)
  cadence: per PR for the pin; hourly for the probe row
  alert_target: inngest-pin-drift issue filed by rule-audit.yml on the 1st and 15th
  configured_in: .github/workflows/rule-audit.yml and apps/web-platform/infra/inngest-bootstrap.sh
error_reporting:
  destination: existing inngest boot emitter to Sentry and Better Stack; no new path
  fail_loud: bootstrap logs "SHA256 mismatch" and exits 1; the provision unit reports provision-attempt-exit
failure_modes:
  - mode: replace dispatched inside the sha/version skew window
    detection: in-surface boot-stage phone-home (layer Better Stack direct ingest, no Vector) plus missing SOLEUR_INNGEST_SERVER_PROBE rows
    alert_route: Better Stack missed-heartbeat incident for soleur-inngest-server-prd (declared paused in source, armed live by the ADR-117 gate; confirm armed before any window)
  - mode: mint or image build fails after merge
    detection: workflow run log and the workflow's own Slack failure step; GuardA2 stays red on main
    alert_route: releases Slack channel and the main-health monitor issue
  - mode: pin merged but never flipped
    detection: inngest-cli-live-version-12787.sh reads cli_version through the vector layer (journald to Better Stack)
    alert_route: follow-through sweeper comment on the open tracker
  - mode: pin analysis ages out again
    detection: workflow run log, inngest-cli-staleness.test.sh rc 10, and the poll
    alert_route: inngest-pin-drift issue
logs:
  where: Better Stack Logs source 2457081 (journald via Vector); GitHub Actions run logs
  retention: Better Stack archive; Actions default
discoverability_test:
  command: bash apps/web-platform/infra/inngest-cli-pin-probe.sh
  expected_output: "VERDICT=fresh"
```

Follow-through enrollment (added after both PRs merge): `script=scripts/followthroughs/inngest-cli-live-version-12787.sh`,
a full ISO `earliest=` one day after the later merge, `secrets=BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD`
(all three already wired in `scheduled-followthrough-sweeper.yml`).

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-100 (only findings that changed, above all poll semantics; link the reference document, do not restate the skew window) and ADR-251 (re-measured on v1.53.0 and SDK 4.26.0). No new ADR.

### C4 views

No change. Checked in `model.c4`, `views.c4` and `spec.c4`: the actor set (founder only), the external system `inngestReleases` with both edges (`inngest -> inngestReleases`, `github -> inngestReleases`), containers `inngest`, `inngestPostgres`, `inngestRedis`, and `inngest -> api`. None names a version and no access relationship changes. `plugins/soleur/test/c4-count-parity.test.sh` is green today and must stay green.

## Encryption Posture

No new store or connection. The `.tf` edit touches one existing connection:

```yaml
in_transit:
  - connection: dedicated inngest host and CI to github.com release assets
    enforced_at: apps/web-platform/infra/inngest-bootstrap.sh (curl -fsSL of DOWNLOAD_URL)
    tls: https, TLS 1.2 or later
    cert_verification: on
    does_not_defend: a compromised upstream release published before we embed its sha; checksums.txt is not signed and ships from the same host as the tarball
    disclosed_as: not-publicly-claimed
```

## GDPR / Compliance

No schema, auth, route or processing activity changes. The retained-history job keeps its 7-day window; H8 proves its status codes still select only finished runs.

## Guard Contract

### Guard 1 — inngest-cli-live-version probe

**Property.** The probe reports the flip landed only when the fresh, serving dedicated host runs the literal target version and the committed pin agrees, and it never closes the tracker.

**Assembly.** One chokepoint: decoded `SOLEUR_INNGEST_SERVER_PROBE` rows through `inngest_probe_row` with `host`, `host_name` and `host_role` pinned, reduced to the newest row by `dt`, then tested for freshness and `server_active`, compared with the literal target and the single active `inngest_cli_version` assignment.

**Mutation matrix.**

| # | Edit | Expected |
|---|---|---|
| 1 | Newest row 1.45.1, an older row 1.53.0 | rc 2; an any-row match reddens the suite |
| 2 | Two rows delivered in reversed order | Verdict follows `dt`, not position |
| 3 | Web-host row 1.53.0, dedicated row 1.45.1 | rc 2 |
| 4 | `cli_version=unknown` | rc 3 |
| 5 | `cli_version=1.53.01-x` | rc 2; prefix match rejected |
| 6 | Query fails, zero rows, missing credential | rc 3 |
| 7 | Newest row older than 3 h, or `server_active=failed` at the target | rc 3 for stale, rc 2 for not active |
| 8 | Pin reverted to v1.45.1 while the host reports 1.45.1 | rc 2; a pin-equals-live rule reddens |
| 9 | Pin commented out, or two active assignments | rc 3 |
| 10 | Dispatch neutered to `exit 0`, or any exit 0 or 1 | Suite reds |

**Harness rows.** Stubbed query replaced by an empty file: the suite must red (floor on case count). Must-PASS non-canonical input: `cli_version=1.53.0-anyhash`, extra trailing fields, schema 10, yields rc 5.

**Anchor.** The running version comes from the host, and the target literal is fixed in the script; editing `inngest.tf` alone cannot produce rc 5.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "refresh the inngest CLI pin provenance sidecar per apps/web-platform/infra/inngest-cli.provenance.md section 'Bump procedure'" | FR-1 to FR-7, Phases 1 to 3, 5 | mapped |
| 2 | "the plan must not dispatch it" [brief] | Overview; Phase 4 (tracker only) | mapped |
| 3 | "the plan should say how the two interact" [brief] | Interaction with #12985 | mapped |
| 4 | "establish it read-only, since it determines the true rollback target and which migrations are still unapplied" [brief] | Premise Validation; Phase 0 | mapped |
| 5 | "Please put this in the plan as a merge precondition" [coordinator] | Merge Precondition; Phase 6; AC20, AC21 | mapped |
| 6 | "state what to re-check just before merge" [coordinator] | Re-check table | mapped |
| 7 | "Do all of it, in order" [doc Bump procedure] | Phase order 0 to 5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| FR-1, FR-2, FR-3 | asks 1 and 7 | asked |
| FR-4, FR-5, FR-6, FR-7 | asks 1 and 7 | asked |
| Phase 0 and Premise Validation | ask 4 | asked |
| Interaction with #12985 | ask 3 | asked |
| Merge Precondition, Phase 6, AC20, AC21 | asks 5 and 6 | asked |
| FR-8 rule-audit text | — | inferred — justification: the poll files the next drift issue with a closed tracker number, which is how this brief's #9224 premise went stale |
| FR-9 tracker and probe | — | inferred — justification: `wg-block-pr-ready-on-undeferred-operator-steps` blocks PR-ready without a tracker, and #9224 is closed and anchored to PR #9201 |
| FR-10 ADR amendments | — | inferred — justification: ADR-251 itself requires re-measuring on a server upgrade; ADR-100 carries the pin findings |
| Rehearsal, retention, tls and app comment edits | — | inferred — justification: rehearsal and retention files fail their suites if left; the rest state claims about the pinned version |

### Split Assessment

- Subsystems touched: 4 (`apps/web-platform`, `.github`, `scripts`, `knowledge-base`)
- Planned files: about 43 | Estimated changed lines: 800 to 1000, over half of it deletions of the retired probe and the evidence document
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated changed lines
- Recommendation: split — **taken** (CTO ruling, 2026-11-29). PR 2 carries FR-8 and the probe swap. The earlier reason for one PR is void: the probe is notify-only, so it is not the tracker's closing condition. The tracker issue is still filed before PR 1 is ready.

## Domain Review

**Domains relevant:** Engineering, Product (advisory sign-off only)

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled seven items on 2026-11-29; see `decision-challenges.md`. Target v1.53.0, conditional on the halt rows.

### Product

**Status:** reviewed
**Assessment:** No UI surface (no file matches the UI-surface list; the app edits are comments), so no wireframe gate. CPO granted sign-off with six tracker conditions.

Marketing, sales, finance, legal, support, operations: no implication (no spend, vendor or disclosure change).

## Acceptance Criteria

### Pre-merge

- [x] AC1 `bash apps/web-platform/infra/inngest-cli-staleness.test.sh` exits 0 with at least 19 passed and 0 failed.
- [x] AC2 `bash apps/web-platform/infra/inngest-cli-staleness-mutation.test.sh` exits 0.
- [x] AC3 `sha256sum -c` output for both v1.53.0 tarballs is pasted in the reference document, and the embedded values match it at full 64-hex length.
- [x] AC4 `git grep -nF 52c07d837088a6712acd15b8edd4191f961b69884541f468a3c1b9bb4348a4e5 -- apps scripts .github tests` returns one line, in the sidecar's previous-pin section; same for the arm64 sha `58db59dbe39afd7472c7c59bd7cc9f82f5da5810dabdac40b2bde3a8338aa7b5`. This is the only check of FR-1: gate check 8 fails only when previous equals current, so an unrotated v1.19.4 section stays green.
- [x] AC5 Every line of `git grep -nE '(^|[^0-9.])v?1\.45\.1([^0-9]|$)' -- apps/web-platform/infra apps/web-platform/lib apps/web-platform/server apps/web-platform/test scripts .github knowledge-base/engineering` is listed in the reference document as `history`, `fixture` or `rollback`; no unclassified survivor. Pre-listed `history`: the gate header and `rule-audit.yml` release-span comments.
- [x] AC6 Every H and R row in the reference document has a verdict and a command for **each** binary (R1 is cross-version by nature; R8 may read `not run`); all H rows are "not worse".
- [x] AC7 `git diff origin/main --stat -- apps/web-platform/infra/inngest-cli-staleness.test.sh apps/web-platform/infra/inngest-cli-staleness-mutation.test.sh` is empty (the gate is not edited to pass).
- [x] AC8 `bash apps/web-platform/infra/inngest-trace-retention.test.sh`, `inngest-provision-rehearsal.test.sh`, `inngest.test.sh`, `inngest-host.test.sh` and the five follower suites exit 0; `terraform fmt -check` clean; `rule-audit-inngest-pin-workflow-guard.test.sh` green.
- [x] AC9 `bash .github/scripts/mint-inngest-bootstrap-tag.sh --dry-run` prints `result=would-mint` and names `inngest_cli_version` in `changed=`.
- [ ] AC10 (PR 2) `scripts/followthroughs/inngest-cli-live-version-12787.test.sh` exits 0; `git ls-files '*inngest-cli-apply-window-7463*'` is empty, `git grep -n inngest-cli-apply-window-7463 -- scripts .github` is empty, and `lint-orphan-test-suites.sh` is green with the new suite registered.
- [ ] AC11 (PR 2) `grep -c 'tracked in #9224' .github/workflows/rule-audit.yml` prints 0.
- [x] AC12 Every repo-rooted path the sidecar cites (starting `apps/`, `knowledge-base/`, `scripts/`, `tests/` or `.github/`) resolves with `test -e`; none points at an unarchived `specs/feat-` directory.
- [ ] AC13 The tracker and interlock issues exist, the tracker carries the checklist, and the zot warning is on #12742; the skew notice, directive and label follow at and after merge; the PR body links all of them and says `Closes #12787`.
- [ ] AC14 Reds in `deploy-script-tests` are limited to GuardA and GuardA2 in `cloud-init-inngest-bootstrap.test.sh`; any other red is a defect.
- [ ] AC15 `gh run list --workflow apply-web-platform-infra.yml --event workflow_dispatch` and `--workflow cutover-inngest.yml` show no run started by this work. No step of this PR dispatched `apply-web-platform-infra.yml`, `cutover-inngest.yml` or any replace.

- [ ] AC20 #13153 is a draft with `autoMergeRequest` null from now until the release condition holds: `gh pr view 13153 --json isDraft,autoMergeRequest`.
- [ ] AC21 Just before merge, the PR body carries the release-condition readings with links, and one line per row of the re-check table.

### Post-merge (automated; the pipeline watches each run)

- [ ] AC16 The mint run and image build succeed; `git tag --merged origin/main --list 'vinngest-v*' | sort -V | tail -1` is newer than v1.1.74, and `git show <tag>:apps/web-platform/infra/inngest.tf` names v1.53.0.
- [ ] AC17 A pin PR for that tag is open or merged, and #12985 is closed by the supersede sweep. If the mirror is degraded, the PR is held and the tracker says so.
- [ ] AC18 `apply-deploy-pipeline-fix.yml` and `apply-web-platform-infra.yml` are green, or fail only at a step that also failed on the last push run re-read just before merge.
- [ ] AC19 The live probe still reads `cli_version=1.45.1-9059f14a7`, proving the merge did not change the running binary.

## Risks

| Risk | Mitigation |
|---|---|
| A replace lands in the skew window (days long if the mirror stays degraded); #12742 has a 2026-12-10 deadline | FR-7, comment on #12742, interlock follow-up |
| #5003 changes registration after a wiped Redis or a changed URL | H4, H5, H6 |
| v1.53.0 is the newest release, 17 days old, with open upstream issues | R2 and R4; halt rule falls back to an older stable tag |
| The live flip rides someone else's window unnoticed | Version probe measures the binary, not a job |
| Main pins an image zot may not serve (predates this PR) | Merge condition 3; warning on #12742; tracker precondition |

## Alternative Approaches Considered

| Option | Why not |
|---|---|
| Re-stamp the capture date only | Forbidden by the sidecar: upstream has moved |
| An older soaked tag now | Re-files the drift issue sooner; kept as the halt-row fallback |
| Split off the non-infra files and merge them early | They describe a pin main would not have yet |
| Wait for #12985 to merge first | It is a no-op and will be superseded |

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or lacks the threshold fails `deepen-plan` Phase 4.6.
- `apps/web-platform/infra/inngest*` edits include carriers: finish all of them in this PR, or a second mint fires.
- The rehearsal root is outside `apply-web-platform-infra.yml`'s paths, but its test compares against `inngest.tf`.
- Keep the `client.ts` "unverified" wording unless R8 ran.
- Do not use a blind `sed s/1.45.1/1.53.0/`: the rollback rows and dual-version records must keep the old number.
