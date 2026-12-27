---
title: "feat(infra): SOLEUR_HOST_KERNEL marker for the bastion (its own Logs source)"
date: 2026-12-02
slug: feat-bastion-host-kernel-marker-own-logs-source
branch: feat-one-shot-13157-bastion-kernel-marker
issue: 13157
lane: cross-domain
---

# feat(infra): SOLEUR_HOST_KERNEL marker for the bastion, through its own Logs source

## Enhancement Summary

**Deepened on:** 2026-12-02
**Sections enhanced:** 9 (Proposed Solution, Phase 1 bootstrap, Phase 2 bastion.tf, Infrastructure
(IaC), new Downtime & Cutover, Encryption Posture, Observability failure modes, Acceptance Criteria,
post-merge steps)
**Agents used:** soleur:engineering:cto (rulings D1, D2, S1-S8, N1-N4), soleur:engineering:infra:terraform-architect
(fixture on Terraform 1.10.5 and 1.17.2), soleur:engineering:review:security-sentinel,
soleur:engineering:research:learnings-researcher, a verify-the-negative and post-edit self-audit
sweep, and a network-outage deep-dive.

### Key Improvements

1. The size precondition is now exact HCL proven by a fixture, with `nonsensitive()` in the
   `error_message` too; without it a failing check hides its byte count (the inngest precedent's
   defect, filed as #13383). The plan-time refusal holds only while the heartbeat and host-key
   resources are already in state.
2. The connection stage writes the three query credentials in one Doppler call, resumes a half-done
   repo-secret sync, matches its probe row by nonce, and carries an argv-recording test. Old
   connections get a soak-gated deletion follow-up. (The connection stage was removed in review round 6: K1
   second amendment in `decision-challenges.md`.)
3. A `## Downtime & Cutover` section: blue-green stays rejected for A, and the monitor stays armed
   through the replace (one possible self-resolving email).
4. Every dispatch first checks that no `apply-web-platform-infra.yml` run is queued or in progress.

### New Considerations Discovered

- The PAT halt's `var.*_token` branch matches the Better Stack token: a recorded false positive
  (#8127), with the #4144 failure mode closed by the names-only Doppler gate.
- 12 workflow files (not "at least 10") read the repository secrets `secrets.BETTERSTACK_QUERY_*`
  (`git grep -lE 'secrets\.BETTERSTACK_QUERY_(HOST|USERNAME|PASSWORD)' -- .github`); none uses another Doppler
  config, and none pairs them with an `environment:`. (Corrected in review round 7: this line said 16, from
  `grep -rln secrets.BETTERSTACK_QUERY_ .github/workflows`, whose unescaped `.` also matched
  `--only-secrets BETTERSTACK_QUERY_*` in 4 more files that read the same values from Doppler through `doppler run`.)
- The verify-the-negative sweep found no contradiction between the plan and the code it cites; all
  18 cited issue and PR numbers resolve.

## Overview

Template PR A of the web-1 retirement step 3 epic. The bastion gains its own periodic kernel
marker, shipped to a Logs source that only the bastion writes to, and the readers that today
print the bastion as unknown learn to read that second source. The same template edit carries the
egress refresh figures the ADR-327 addendum of 2026-12-01 assigns to this PR, so one replace
delivers both.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Insights

### Premise Validation (Phase 0.6, 2026-12-02)

- #13157: OPEN. Its "Why not in #13113" reasons are now settled: #8124 is CLOSED, decided by the
  ADR-198 addendum of 2026-12-02 (PR #13338): `logtail_source` is declined for ingest tokens, and
  the bastion's source follows git-data's mint-and-copy pattern as a staged
  `soleur:operator-bootstrap` script run only after the owner's typed go. #13341 tracks re-adoption
  once the provider marks `token` Sensitive.
- #13154 (bastion heartbeat): MERGED at `a33a2654f9`. #13113 is still OPEN: D5 (the record PR that
  drops `arming_pending` and closes #13113) has not happened. The owner is running D1-D4 in another
  session; this plan touches no run.
- #12867 (epic step 3): OPEN. Its review-input comment (issuecomment-7314752658, 2026-12-01) is the
  input this plan rules on line by line. #12385 (git-data's marker, the other second-source reader):
  OPEN, not built, so the bastion is the FIRST second-source read in `host-state.sh`.
- #12008 (cadence tracker): OPEN, notify-only probe. PR #13169: merged, untouched.
- Collision pre-check: the only open PR naming #13157 is this branch's own draft, #13376. Two
  `test-all.sh` processes in another worktree are unrelated.
- Every cited path exists on `origin/main` (`a33a2654f9`). One brief premise was corrected by
  research: the registry does NOT ship the marker yet (#12386), so the reader's "direct-post" decode
  arm exists but has no live producer.
- The "refresh figures" are named in ADR-327's 2026-12-01 addendum, "Grace" bullet: "refresh every
  5 min, max age 900 s, with #13157". Today: `bastion-egress.timer` `OnUnitActiveSec=15min`
  (bastion-cloud-init.yml) and `MAX_AGE_S=2700` (bastion-heartbeat.sh).

### Property List (Phase 0.6b)

- P1. The bastion's running kernel, uptime, reboot-required flag and pending security-update count
  can be read off-host, with no SSH, as the bastion's own value in `host-state.sh` (not `unknown`).
- P2. A row the reader attributes to the bastion can only have been written by a holder of a
  credential that is single-purpose to the bastion (ADR-198 leg 3).
- P3. The ingest token never appears in public plan text, argv, or a world-readable file
  (ADR-218, ADR-198).
- P4. A web-host template edit never plans a bastion replace (CTO Q7, #13113).
- P5. The cadence probe grades the bastion against a stated cadence instead of skipping it.
- P6. The bastion's census exemption ends in the same change that delivers the emitter (the tie case).
- P7. The egress allowlist is refreshed every 5 minutes, and a stamp older than 900 s fails the beat,
  so the later grace PR (1200 s to 480 s) sits on a coherent refresh.
- P8. The rendered user_data stays under the 32,768-byte cap, and the PR body states what is left.
- P9. The marker and the refresh figures reach the host in ONE template change and ONE replace.
- P10. The mint runs only after the owner's typed go; the merge waits on #13154's D5 and a live
  `paused=false status=up` read.

### Cut List (Phase 0.6b)

- Rendering the shared web collector into the bastion template, buying P1, is cut: it breaks P4.
  The bastion gets its own emitter, and a parity test keeps the grammar shared (Q7).
- A `logtail_source` resource, buying the mint, is cut: it breaks P3 (ADR-198 addendum 2026-12-02).
- A second no-default variable for the ingest host is cut. The host is a public endpoint, so a
  literal local covers it, as git-data's D5 did (`git-data.tf`). An unset second variable would
  fail every apply in the root. The literal is copied from the create response, never derived from
  the source id: control is `eu-fsn-3`, git-data is `eu-central-1a` (T4).
- A log shipper (Vector) on the bastion is cut. P1 needs one line every 6 hours, and one `curl`
  POST covers it. Nothing asks for journald shipping.
- An edit to `scripts/betterstack-query.sh` is cut. It already takes `--table` / `--table-s3`.
  `host-state.sh` runs only an upstream-verified copy, so a reader edit would also refuse to run
  until merged.

### Value-Proposition Measurement (Phase 0.6c)

No cost or performance saving is claimed. The one measured figure is the budget: `bash
apps/web-platform/infra/bastion.test.sh` (terraform 1.17.2, fixture values) reports `budget: the
real render fits the cap (30841 bytes)`, so 1,927 B are left. The production DSN and heartbeat URL
move this by tens of bytes.

### Relevant files (origin/main a33a2654f9)

- `apps/web-platform/infra/bastion.tf`: `templatefile()` with nine inputs, raw (no
  `base64gzip`). `hcloud_server.bastion` ignores only `ssh_keys`, so any template byte means a replace.
  `tests/scripts/lib/bastion-resources.txt` lists five addresses, and the replace gate refuses any
  other address that plans something other than no-op.
- `apps/web-platform/infra/bastion-cloud-init.yml`: write_files (heartbeat env at 0600 b64; egress
  and heartbeat scripts as b64), units, and runcmd stages `egress_load` … `heartbeat_timer` …
  `fresh_boot_ready`.
- `apps/web-platform/infra/bastion-egress.sh`: the `ALLOW=` rows `<host>  soleur-egress: <consumer>`.
  A row whose consumer is `bastion-heartbeat.service` goes to the root-only set
  `soleur_egress_beat`. Every other row goes to `soleur_egress_allow` (root and `_apt`), tcp/443.
  Each address must be IPv4 and public. The script writes the uptime stamp the beat reads.
- `apps/web-platform/infra/bastion-heartbeat.sh`: `MAX_AGE_S=2700`. The same constant bounds the
  "no stamp yet" boot window.
- `apps/web-platform/infra/bastion.test.sh`, which pins:
  - the exact write_files path list (:701-714) and the exact unit bodies (`UNITS`);
  - the interval order `2*refresh <= max_age` and `refresh < grace` (:837-843);
  - the BUDGET row (Guard 5);
  - the 2700 and 15min figures at :589-591, :650-651, :784, :838 and :929.
- `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`: the `ANCHORS` block (:157-171). The
  unit count of 4 is pinned at :1730 and :1856.
- `apps/web-platform/infra/lib/bastion-lint.py`: each egress row must cite a consumer, and every
  write_files path and unit basename counts as one. Literal private destinations are refused.
- `apps/web-platform/infra/host-kernel-marker.sh` (the shared collector) holds the grammar promises.
  `host-kernel-marker.test.sh` pins the web and registry line regexes.
- `apps/web-platform/infra/git-data.tf` and `cloud-init-git-data.yml` are the precedent for the
  per-source token and for the "a local, not a second no-default variable" ingest URL:
  - `var.git_data_betterstack_logs_token` is sensitive with no default. Doppler copies it as
    `GIT_DATA_BETTERSTACK_LOGS_TOKEN` through `--name-transformer tf-var`.
  - The env file is 0600.
  - The POST is `curl … -K -` with auth on stdin.
- `scripts/lib/betterstack-sources.sh` is the data module of per-source identity constants
  (control 2457081, git-data 2734275).
- `scripts/betterstack-query.sh`: `--table/--table-s3` and `BS_TABLE` env. A table is created
  through the SQL API connection, and a connection does not cover sources created after it: HTTP 500
  `CLUSTER_DOESNT_EXIST` means the connection does not cover the source, classified
  `source-not-in-connection` (`scripts/lib/betterstack-read-classify.sh`, #7867; ADR-192's
  2026-09-18 addendum retires the "no row yet" reading). Adding a source is not complete until the
  connection is re-provisioned (`betterstack-log-query.md` §"Connection details"; K1). **Amended 2026-12-03 (K1
  amendment):** measured on the real mint, the existing connection answered `CLUSTER_DOESNT_EXIST` seconds after the
  mint and read the bastion table minutes later, so that read was a delay, not a scope gap. No connection was rotated.
- `plugins/soleur/skills/cve-exposure/scripts/host-state.sh`:
  - `ROLE_TABLE` has `bastion|-`.
  - `run_query` turns any non-zero rc into `degraded`, which makes every host unknown.
  - Its control covers one table.
  - It does not clear an inherited `BS_TABLE`.
- `plugins/soleur/skills/cve-exposure/test/host-state.test.sh`:
  - `km_census` has a bastion arm and the `STALE-BASTION-EXEMPTION` ratchet (:1054-1061, mutation
    rows :1128-1131).
  - Its stub reader dispatches on SQL text and exits 64 on unexpected SQL.
  - The bastion forge rows are at :633-654.
- `scripts/followthroughs/host-kernel-cadence-12008.sh`:
  - `REQUIRED_ROLES` and `IGNORED_ROLES` are at :73-74.
  - It has four `CADENCE_DAYS_*` constants. Its test pins `-eq 4` at :350.
  - The tie case at :256-312 reads the census arm.
- Docs that say "the bastion is always unknown (#13157)": cve-exposure `SKILL.md` :58 and :70,
  `references/component-map.md` :40, runbooks `host-kernel-patch-cadence.md` :133 and
  `workspaces-luks-cutover-6604.md` :1202, and `betterstack-log-query.md` §"Querying
  `SOLEUR_HOST_KERNEL`" (:1842, no bastion).
- Figures elsewhere:
  - `bastion-host.md` :133 (2700), :236 ("two more refreshes (30 minutes)") and :238;
  - `uptime-alerts.tf` :873 comment (15-minute refresh);
  - ADR-327 :211-212 (2026-11-29 addendum, historical text);
  - `model.c4` :433 and :1078.
- `scripts/encryption-posture-ledger.json`:
  - The `bastion.baked_credentials_on_host` row's `reevaluate_when` lists only the host key, DSN
    and heartbeat URL, so a Logs token trips it.
  - There is no bastion to Better Stack Logs connection row.

### Measured on 2026-12-02 (public reads only)

- `s2734275.eu-central-1a.betterstackdata.com` (git-data's ingest host) resolves to 195.63.225.81,
  AS10922 "Better Stack, Inc.", Prague (whois and ipinfo). `uptime.betterstack.com` resolves to
  172.66.x, which is Cloudflare. A Logs ingest row is therefore a new address family for root:
  Better Stack's own multi-tenant ingest network, not the Cloudflare edge the heartbeat row opened.

### Institutional learnings applied

- `2026-07-06-cloud-init-user-data-cap-bake-bodies-and-set-e-scope-fix-ungates-security-checks.md`:
  measure the cap. A `set -e` scope change can disarm a fail-closed check, so make checks explicit.
- `workflow-patterns/2026-10-08-stub-fidelity-masked-format-jsoneachrow.md`: the second-table query
  carries `FORMAT JSONEachRow`, and its stub honours the transport.
- `logic-errors/coverage-card-named-a-table-the-query-did-not-read-incident-skill-20261105.md`: bind
  the second table explicitly and test that the name printed is the name queried.
- `security-issues/2026-10-29-derive-the-needle-and-verify-the-fallbacks-actual-args.md` and
  `2026-06-07-self-discovering-parity-guard-for-cross-producer-drift.md`: derive pinned literals from
  one constant, and keep the parity guard self-discovering.
- `test-failures/2026-09-19-every-guard-i-shipped-pinned-spelling-not-the-executed-program.md`:
  mutate the executed program, not spellings.
- `2026-06-18-inngest-secrets-env-not-argv-and-detection-sentinel-swap.md`: keep the token off argv
  (`curl -K -`).
- `2026-10-01-a-bootstrap-stage-trusted-its-own-marker-…md`: the mint's verify stage re-lists the
  vendor; a local marker is no proof.
- `2026-04-19-menu-option-ack-not-authorization-for-prod-writes.md`: only a typed go naming the exact
  command authorizes the mint.
- `2026-03-20-terraform-base64encode-cloud-init-deduplication.md`: inject scripts with
  `base64encode(file())` and test byte identity.

### Related issues and PRs

#12867 (epic step 3), #9421 (web-1 retirement), #12008 (cadence), #12385 (git-data marker), #12386
(registry marker), #13113/#13154 (heartbeat), #8124/#13338 (logtail decision), #13341 (logtail
re-adoption), #13116/#13117 (bastion rotation/recovery), #13376 (this draft).

### Conventions (CLAUDE.md / AGENTS.md)

The applicable rules:

- `hr-prod-host-config-change-immutable-redeploy`: a replace, never an in-place edit.
- `hr-menu-option-ack-not-prod-write-auth`: a typed go per production command.
- `hr-multi-step-post-merge-bootstrap-script`: the mint is a staged script.
- `hr-tf-variable-no-operator-mint-default`: the token variable has no default (T4).
- ADR-065: mint before the variable merges.
- `hr-no-ssh-fallback-in-runbooks`.
- `hr-observability-layer-citation`.
- `cq-test-fixtures-synthesized-only`: fixture ids and tokens only.
- `hr-never-git-stash-in-worktrees`.

### Functional overlap (Phase 1.5b)

The functional-discovery agent searched three registries. Nothing builds a kernel-version emitter
for a systemd timer, a cloud-init emitter, or a second-table reader for a bash ClickHouse helper.
The hits it found (Better Stack monitor and log readers, ClickHouse Cloud connectors) only read
data. No change to the plan.

## Open Code-Review Overlap

None. Checked against 98 open `code-review` issues on 2026-12-02. None names a file in
`## Files to Edit` or `## Files to Create`.

## Operator Holds

- Hold: Operator-authorizes: running the mint script's write stage (the Better Stack Logs source create plus the Doppler `prd_terraform` write), `bash knowledge-base/project/specs/feat-one-shot-13157-bastion-kernel-marker/bootstrap.sh --stage mint --apply --plan-digest <D>` (or its archived path, re-resolved at ask time), only after the owner's typed go naming the exact command.
- Hold: Operator-authorizes: running the connection stage, `bash knowledge-base/project/specs/feat-one-shot-13157-bastion-kernel-marker/bootstrap.sh --stage connection --apply --plan-digest <D>` (a new SQL API connection, then rotation of `BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}` in Doppler `prd_terraform` and in the repo secrets), only after the owner's typed go naming that exact command. It is separate from the mint go (K1-b). Not needed (2026-12-03): `--stage verify` reports the existing connection reads every table, so the stage would refuse `already-reads-both`; its one run, before the settle wait existed, left orphan 607388 and rotated nothing. **Withdrawn (K1 second amendment, removed in round 6): the stage was removed (CTO ruling, 2026-12-03); #13504 tracks a standalone rotation tool.**
- Hold: Operator-authorizes: running `bash knowledge-base/project/specs/feat-one-shot-13157-bastion-kernel-marker/bootstrap.sh --stage connection-orphan-delete --apply --plan-digest <D>` (deletes the unused orphan SQL connection 607388, which can read every team table; the Doppler-held connection is untouched), only after the owner's typed go naming that exact command.  Done 2026-12-03 on the owner's typed go: 607388 deleted, verify `connection ok` (connection_ids=424104,260227). **Withdrawn (K1 amendment ruling, removed in round 3): the stage was removed after its one run (decision-challenges.md, "K1 amendment ruling").**
- Hold: Operator-authorizes: any workflow dispatch or bastion replace for A, `plan_only` included, in the `confirm=REPLACE-bastion@<sha>` form for the bastion, one typed go per exact command.
- Hold: The merge of A waits on D5 (`arming_pending` gone, #13113 closed) and on the heartbeat monitor `soleur-bastion-prd` reading `paused=false status=up`. The PR stays a draft until then. [Gate to add (added by the plan's author): `pr-merged <D5 PR>` once that PR number exists.]

## Research Reconciliation — Spec vs. Codebase

| Claim (source) | Reality (origin/main `a33a2654f9`) | Plan response |
| --- | --- | --- |
| "#8124 resolved, or an owner-authorized bastion-only Logs source" (#12867 input, #13157) | #8124 is CLOSED as COMPLETED by #13338, which declines `logtail_source` (ADR-198 addendum 2026-12-02). There is no Terraform route for the source. | The source is minted by `bootstrap.sh` after the owner's typed go (O1). No `logtail_source` resource is added. |
| "about 1.9 KB left under the 32,768-byte cap" (#12867) | Measured 30,841 B raw render, so 1,927 B are left. The new bytes are about 2.3 KB before b64. | T1: `base64gzip()` the whole render. The BUDGET row measures the stored string. |
| "a cadence the owner sets" (#13157) | The probe holds four `CADENCE_DAYS_*` constants with the note "The owner edits these four lines". Web, inngest and registry are 30, git-data is 45. | T8: ship `CADENCE_DAYS_BASTION=30` as the class default. The PR body names the line for the owner to change. It is not a hold (C2). |
| "assume root can send data anywhere behind Cloudflare … permits no wider row" (#12867 input) | Logs ingest is AS10922 (Better Stack's own network), not Cloudflare. | T5: admissible as a row bound to its own host's addresses. Recorded as a new exfiltration family in the ADR-327 addendum and the ledger. |
| The bastion's census exemption "goes red as soon as the template emits the marker" (#13157) | True. The `STALE-BASTION-EXEMPTION` grep covers `bastion-cloud-init.yml`, `bastion.tf` and `bastion-*.sh`. | The arm flips to `emits` with bake, enable and egress checks in the same diff (Guard 2). |
| `host-state.sh` reads one table (implicit in #12385) | `run_query` degrades every host on any non-zero rc. An inherited `BS_TABLE` silently redirects the primary read. | T6: the bastion read is failure-isolated. Both reads pass explicit tables. |
| The rehearsal pins "exactly 4 units" | `fact units` lists four units, all `active enabled`. | Five: `bastion-kernel-marker.timer` is added. Its oneshot service is never `active` between runs, so it is not counted. |

## Problem Statement

`host-state.sh` prints the bastion as `unknown` by design, and the cadence probe skips it. The
bastion is the host that will hold the jump to git-data (#12867), so the one host with no kernel
evidence would become the most exposed one. #13157 was split off #13113 because no transport could
be adopted there. That blocker is gone: ADR-198's 2026-12-02 addendum names the transport (a minted,
single-purpose Logs source).

## Proposed Solution

1. A bastion-own emitter, `bastion-kernel-marker.sh`. It builds the shared grammar line with
   `role=bastion` and no `host=`, then POSTs `{"message":"<line>"}` to the bastion's own Logs source
   with `curl -K -`, so the token stays off argv. It refuses a `LOGS_TOKEN` that fails
   `^[A-Za-z0-9]+$` with exit 78 and never prints it, since a quote would break the config line (S6). The form copies `bastion-heartbeat.sh:69-70`:
   `--config - < <(printf 'header = "Authorization: Bearer %s"\n' "$LOGS_TOKEN")`, process
   substitution, never `printf | curl` (a pipe can SIGPIPE the writer under pipefail; learning
   2026-10-06 argv-bearer sweep). A systemd timer runs it on the shared collector's
   schedule.
2. A parity test that runs the shared collector and the bastion emitter under the same stubs. Their
   lines must match after the role is substituted. The test also checks the posted body (T3).
3. One template change. It adds the emitter, its 0600 env file, its unit and timer, and an optional
   egress row in a third root-only set. It also sets the refresh figures (5 min, 900 s) and wraps
   user_data in `base64gzip()`.
4. A second-source read in `host-state.sh`, isolated so its failure makes only the bastion row
   unknown. Both reads pass explicit tables.
5. The census arm flips to `emits`. Bastion moves to `REQUIRED_ROLES` with a 30-day cadence.
6. Docs, ADR addenda, C4, the ledger and the expense note, in the same diff.
7. A staged mint script. Its write stage runs only after the owner's typed go.

## Technical Approach

### Architecture

```text
soleur-bastion (cx23, 10.0.1.70)
  bastion-kernel-marker.timer (OnBootSec=2min, 00/6:00, RandomizedDelaySec=15min, Persistent)
    -> bastion-kernel-marker.service (oneshot, root; env file 0600 read by the emitter, no EnvironmentFile=)
       -> /usr/local/sbin/bastion-kernel-marker.sh
          builds:  SOLEUR_HOST_KERNEL v=1 role=bastion kernel=... uptime_s=... reboot_required=... sec_updates=...
          POST https://<BS_BASTION ingest host>/  body {"message":"<line>"}  (Bearer via curl -K -)
          over nft set soleur_egress_logs (root only, tcp/443, optional row)
Better Stack Logs source soleur-bastion-logs-prd (team 520508, minted by bootstrap.sh)
  table t520508_<table_name>_logs / _s3
host-state.sh (founder laptop, doppler run -c prd_terraform)
  read 1: primary table (explicit --table/--table-s3)    -> every other host
  read 2: bastion table (explicit --table/--table-s3)    -> the bastion row only; failure isolated
  -> classify_host bastion -> observed / stale / unknown (source_marker=source-unreadable on a failed read)
host-kernel-cadence-12008.sh -> REQUIRED_ROLES includes bastion, CADENCE_DAYS_BASTION=30
```

### Implementation Phases

Write each guard's mutation matrix before the guard (Guard Contract below). Then write each failing
test before its code (`cq-write-failing-tests-before`).

#### Phase 1 — the mint script (staged; no write runs)

- Create `knowledge-base/project/specs/feat-one-shot-13157-bastion-kernel-marker/bootstrap.sh`
  from `plugins/soleur/skills/operator-bootstrap/template.sh` (v2 header, sources
  `plugins/soleur/scripts/lib/operator-script.sh`). It has five stages (`connection-resync`, ruling W2, is the fifth; three since review round 6, see the amendment below):
  - `preflight` (read). It lists Better Stack sources with `BETTERSTACK_API_TOKEN` (Doppler
    `prd_terraform`, read inside the script and never printed). A jq filter keeps only `id`,
    `name`, `table_name`, `data_region`, `ingesting_host` and `logs_retention`, never `token`, for any
    source named `soleur-bastion-logs-prd`. It also checks, by name only, whether
    `BASTION_BETTERSTACK_LOGS_TOKEN` exists in `prd_terraform`. It reports `absent`, `present` or
    `partial` (a source exists but the key does not).
  - `mint` (write). Its plan prints `SOLEUR_BOOTSTRAP_PLAN`: one `POST
    https://telemetry.betterstack.com/api/v2/sources` with `name=soleur-bastion-logs-prd`,
    `platform=http`, `data_region=eu-central-1a` (git-data's region) and `logs_retention=90`, then one
    Doppler write of `BASTION_BETTERSTACK_LOGS_TOKEN` to `prd_terraform`, with the value on stdin.
    On `--apply` it refuses if a source of that name already exists, and so never mints twice.
    It treats any 4xx or 5xx as a stop: it prints the status and the body with `token` deleted, and
    skips the Doppler write. It writes the token to Doppler through stdin, never argv. It prints only
    `id`, `table_name`, `ingesting_host`, `data_region` and `logs_retention`, from which
    Phase 6 fills the four pins (source id, two tables, the `bastion.tf` URL).
  - `verify` (read). It lists the vendor again (a local marker is no proof) and checks that exactly
    one `soleur-bastion-logs-prd` exists with `logs_retention=90`. It reads the Doppler key name, and the
    key's length only, without printing the value. It prints the pins again, and reports
    `connection ok` once the connection Doppler holds reads both tables (a merge gate, re-run immediately
    before un-drafting; K1).
  - `connection` (write, its own typed go; K1). It runs after `mint` and `verify`, before the PR
    leaves draft:
    1. `POST /api/v1/connections` (additive; the old connection is left in place, and its id is
       recorded in `betterstack-log-query.md` beside 424104; no deletion in A, K1-c). A crash after
       this step and before step 3 leaves only an extra, unused connection; the old credentials
       still work (S1);
    2. with the NEW credentials, held in memory and never printed, post one probe row with the
       bastion source token, message `SOLEUR_BOOTSTRAP_PROBE v=1 source=bastion nonce=<hex>` (it can
       never match the reader's `SOLEUR_HOST_KERNEL v=1 role=bastion` prefix), then read back the
       bastion table (up to about 120 s) AND the control table. Both must answer and the row with
       this run's exact nonce must be seen, so an older probe row cannot pass (S5). Any
       `source-not-in-connection` or other class stops with no rotation;
    3. write all three `BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}` to Doppler `prd_terraform` in ONE
       Doppler secrets-upload call fed JSON on stdin, with its stdout sent to `/dev/null` (the CLI
       otherwise prints every remaining secret), then confirm with a names-only listing. Doppler
       never holds a mixed set (S1);
    4. rotate the same three repo secrets with `gh secret set`, values on stdin (12 workflow files read
       them: `git grep -lE 'secrets\.BETTERSTACK_QUERY_(HOST|USERNAME|PASSWORD)' -- .github`; corrected from 16 in review round 7). The separate write stage
       `connection-resync` (ruling W2) re-syncs the repo secrets from Doppler without a new POST, so a half-done `gh secret set` can
       always be finished (S1);
    5. re-read both tables with the credentials read back from Doppler.
  - **Amendment (2026-12-03, review round 6): the `connection` and `connection-resync` stages were removed** (CTO
    ruling, K1 second amendment in `decision-challenges.md`; #13504 rebuilds the rotation as its own reviewed
    tool). The `connection` text above, and verify's `gh secret list` check (S4) below, are history: the bootstrap
    keeps `preflight`, `mint` and `verify`, and writes no `BETTERSTACK_QUERY_*` value.
  - Credential hygiene for every stage (S2): tokens and passwords reach curl only on stdin, as built a
    pipe (`bearer_cfg ... | curl -K -`) rather than process substitution, both for the Telemetry API token and
    for the probe's ingest token; no secret reaches jq through `--arg`; the script refuses to
    run under xtrace or a set `BASH_XTRACEFD` (it has no separate `curl -v` refusal). A `bootstrap.sh` test row runs each stage
    against stubbed `curl`/`jq`/`doppler`/`gh` that record their argv, and asserts none of the
    token, username or password appears. The mint refuses a token that fails `^[A-Za-z0-9]+$`
    (exit 78, never printing it) before its Doppler write (S6).
  - `verify` also prints the live connection count (S3) and checks that `gh secret list` shows the
    three names updated at or after the rotation time (S4).
- `bash -n`, `shellcheck`, and `bash bootstrap.sh --list` with no credentials. The
  `operator-stage-approval` hook reads the stage lines statically.
- The `preflight` stage may run during work, because it only reads (T13-i). Neither `mint --apply`
  nor `connection --apply` runs in this pipeline (O1, O4).

#### Phase 2 — the emitter and its parity test

- Create `apps/web-platform/infra/bastion-kernel-marker.sh`:
  - It refuses xtrace (exit 78) and takes no arguments.
  - It builds the line with the collector's measurement logic: `uname -r`, `/proc/uptime`, the
    reboot-required file, and `apt-get -s -o Debug::NoLocking=1 upgrade` under the fixed PATH and
    timeout. Every measurement failure becomes a token value. The role is fixed to `bastion`, with no
    `host=`.
  - It refuses to post a line that fails one anchored grammar regex, whose token classes admit only
    `[A-Za-z0-9._=+~:-]` and single spaces (so `"`, `\` and control characters can never reach the
    hand-built JSON). The refusal exits 65 and prints `bastion-kernel-marker: refused line` (risk 1:
    no jq on the host). One regex, not a charset check plus a grammar check (plan review).
  - It prints the line to stdout, which reaches the journal.
  - It reads `LOGS_TOKEN` and `LOGS_INGEST_URL` from `/etc/soleur/bastion-kernel-marker.env` (0600
    root). The URL must match `^https://[a-z0-9.-]+/$`.
  - It POSTs with `curl --proto =https --tlsv1.2 -sS --max-time 20 -o /dev/null -w '%{http_code}' -K -`
    and sends the `header = "Authorization: Bearer …"` line on stdin, as git-data does.
  - Only `202` (or another `2xx`) counts as delivered. `402` and every other code exit 75 with
    `bastion-kernel-marker: ingest http=<code>`. The token is never printed.
  - Test seam: honoured only when `BKM_TEST=1`. It takes the collector's seam variables plus
    `BKM_STUB_BIN_DIR`, `BKM_ENV_FILE` and `BKM_LINE` (injects a built line straight into the refusal
    check, because the collector's own kernel regex already turns `6.8.0-1"x` into `unreadable`, so a
    forged line can only reach the refusal through this seam). The test proves the seam does nothing
    without `BKM_TEST=1`.
- Create `apps/web-platform/infra/bastion-kernel-marker.test.sh`, the grammar parity test (Guard 1).
  - For every measurement case in `host-kernel-marker.test.sh` (all good; uname failing; odd kernel
    strings; uptime missing, garbage or unreadable; apt failing, timing out or ignoring TERM; all four
    failing), it runs both programs under the same stubs. `host-kernel-marker.sh --role web` with
    `role=web` replaced by `role=bastion` must equal the bastion line.
  - The parity rows live in `host-kernel-marker.test.sh` itself, where every case is already built
    around `reset_fx` and `run_hkm`: each case also runs the bastion emitter under the same fixture
    and compares the lines. No case list is copied, and no shared fixture file is invented (the
    collector suite keeps its cases inline today; plan review). `bastion-kernel-marker.test.sh`
    keeps the transport, refusal and seam rows.
  - Transport. A curl stub records argv and stdin. The checks:
    - the body is a one-key JSON object, and `jq -r .message` equals the built line;
    - the token appears only on stdin, never in argv or the environment curl sees;
    - the success line matches `host-state.sh`'s `KERNEL_RE` on the kernel token;
    - a `402` stub exits 75, and a `202` stub exits 0;
    - a forged kernel string carrying `"` or `\` is refused with 65 and never posted.
- Add rows to `apps/web-platform/infra/suite-durations.tsv` and `suite-shard-legs.tsv`. Map the suite
  in `scripts/lib/test-affected-paths.sh` so an edit to either emitter runs it.

#### Phase 3 — the template, Terraform and egress, the refresh figures and the budget

- `apps/web-platform/infra/variables.tf`: add `variable "bastion_betterstack_logs_token"`, `type =
  string`, `sensitive = true`, with no default. Its description follows git-data's (source name,
  `platform http`, region and retention, "NOT the shared 2457081 credential", minted by
  `bootstrap.sh`).
- `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl`: add the stub
  `bastion_betterstack_logs_token = "stub-NOT-A-REAL-BASTION-TOKEN-000"` beside git-data's (:113). The
  file's own comment records that a new no-default variable fails every run block while
  `terraform validate` stays green (advisor consult). Also run
  `plugins/soleur/test/terraform-target-parity.test.ts`, which reads the root's variables.
- `apps/web-platform/infra/bastion.tf`:
  - `local.bastion_user_data_plain = templatefile(...)`,
    `local.bastion_user_data = base64gzip(local.bastion_user_data_plain)` and
    `user_data = local.bastion_user_data`, with a comment citing git-data.tf, ADR-080 and the decode
    chain (T1, K3).
  - A `lifecycle.precondition` on `hcloud_server.bastion`:
    the exact HCL proven by a deepen-pass fixture on Terraform 1.10.5 (CI's pin) and 1.17.2:

    ```hcl
    lifecycle {
      precondition {
        condition     = nonsensitive(length(local.bastion_user_data) <= 32768 && startswith(local.bastion_user_data_plain, "#cloud-config\n"))
        error_message = "bastion user_data is ${nonsensitive(length(local.bastion_user_data))} B base64gzip'd against Hetzner's 32,768 B cap, or has lost its #cloud-config header. Refusing to plan: a -replace would destroy the host and then fail the create."
      }
    }
    ```

    Both `nonsensitive()` calls unmark only a boolean and a byte count, never the token. Without
    the one in `error_message`, a failing check prints only "This check failed, but has an invalid
    error message" (the fixture showed it; `inngest-host.tf:590` carries that defect today, tracked
    on #13383). It mirrors `inngest-host.tf:504` and `:589`. It fails the plan before any destroy
    (the 2026-09-08 failure mode, K3) only when every input is known at plan time: neither
    `betteruptime_heartbeat.bastion` nor `tls_private_key.bastion_host_ssh` may be created or replaced
    in the same plan (`inngest-host.tf:567-575` records the deferred-to-apply case). The plan_only
    rehearsal shows only `hcloud_server.bastion` replaced, which keeps both known.
  - New local `bastion_betterstack_ingest_url`, a literal copied from the create response. Derive
    `bastion_betterstack_ingest_host` from it with `regex()` (T4).
  - New template inputs:
    - `bastion_kernel_marker_b64 = base64encode(file(".../bastion-kernel-marker.sh"))`;
    - `bastion_kernel_marker_env_b64 = base64encode("LOGS_TOKEN=${var.bastion_betterstack_logs_token}\nLOGS_INGEST_URL=${local.bastion_betterstack_ingest_url}\n")`,
      in base64 so a newline in a value can never become cloud-config;
    - `bastion_betterstack_ingest_host`, for the egress env.
  - Add no resource. `tests/scripts/lib/bastion-resources.txt` keeps its five addresses.
- `apps/web-platform/infra/bastion-cloud-init.yml`:
  - write_files:
    - `/usr/local/sbin/bastion-kernel-marker.sh` (0755, b64);
    - `/etc/soleur/bastion-kernel-marker.env` (0600, b64);
    - `/etc/systemd/system/bastion-kernel-marker.service`: `Type=oneshot`, `User=root`,
      no `EnvironmentFile=` (the emitter reads its 0600 env file itself; ruling W1), the collector's `Nice`, IO and CPU idle, `MemoryMax=256M`,
      `OOMPolicy=continue` and `TimeoutStartSec=60`;
    - `/etc/systemd/system/bastion-kernel-marker.timer`: the collector's period, `OnBootSec=2min`,
      `OnCalendar=*-*-* 00/6:00:00`, `RandomizedDelaySec=15min`, `Persistent=true`.
  - The egress env gains `BASTION_LOGS_INGEST_HOST=${bastion_betterstack_ingest_host}`.
  - `bastion-egress.timer`: `OnUnitActiveSec=5min`. No `AccuracySec` pin: the interval test models
    systemd's default 60 s slack instead (T9, R3).
  - runcmd: after `heartbeat_timer`, set `STAGE=kernel_marker_timer` and run `systemctl enable --now
    bastion-kernel-marker.timer`, so a failure reports `fresh_boot_not_ready_kernel_marker_timer`
    and not the heartbeat stage (`ANCHORS` pins it). Failure here is fatal, the same class as the
    heartbeat timer. After `heartbeat_first_beat`, run
    `timeout 90 systemctl start bastion-kernel-marker.service`. On failure, capture `Result`,
    `ExecMainStatus`, the emitter's last journal line and the egress `SKIP:` line when there is one
    into the stage detail and emit `kernel_marker_first_post` as a warning, never fatal (T10; the
    journal lines added when review round 1 reversed T10's detail scope, R7).
- `apps/web-platform/infra/bastion-egress.sh`:
  - Amend header rule 2: the two mandatory sets keep the rule (any lookup failure exits before
    `nft`); the one optional row may empty its own set, `soleur_egress_logs`, on a failed lookup.
    Emptying narrows root's egress; the cost is one failed 6-hourly post inside a 48 h freshness
    window of eight slots (K7, option ii).
  - Read `BASTION_LOGS_INGEST_HOST` from the env file with the hostname shape check.
  - New ALLOW row `@BASTION_LOGS_INGEST_HOST@  soleur-egress: bastion-kernel-marker.service`, the only
    optional row. A failed or empty lookup logs `[bastion-egress] SKIP: <host> (<consumer>)` and
    leaves `soleur_egress_logs` declared but empty. An empty `add element … { }` is an nft syntax
    error, so that line is left out, not emitted empty. The other two sets must still resolve
    (`die` as today), and the stamp is still written (T5b).
  - New set `soleur_egress_logs` and the rule `ip daddr @soleur_egress_logs tcp dport 443 meta
    skuid root accept comment "soleur-egress: bastion-kernel-marker.service"`. The beat set keeps
    only the heartbeat (T5).
  - Extend the OK line with the logs addresses or `logs skipped`.
- `apps/web-platform/infra/bastion-heartbeat.sh`: `MAX_AGE_S=900`.
- `apps/web-platform/infra/lib/bastion-lint.py`:
  - The consumer set already includes unit basenames and write_files paths. Edit it only if the
    rule-row checks name the two existing sets.
  - Add a check that exactly one ALLOW row is optional and that it cites
    `bastion-kernel-marker.service`.
- `apps/web-platform/infra/bastion.test.sh`:
  - the exact write_files list gains the four paths, and `UNITS` gains both units' exact bodies;
  - the interval assertion models systemd's default timer slack: `2*(refresh+60) <= max_age` and
    `refresh+60 < grace` (720 <= 900, 360 < 1200, and still 360 < 480 for the grace PR) (R3);
  - the pins at :589-591, :650-651, :784, :838 and :929 move from 2700/15min to 900/5min, and the
    grace row stays pinned at 1200 (L5);
  - pins of both uncommented lines in `bastion.tf`: the `base64gzip(` local and
    `user_data = local.bastion_user_data` (K3: the test renders its own string, so without the pin
    nothing ties the tested bytes to the shipped expression);
  - BUDGET (Guard 5) measures `length(base64gzip(render))` against 32,768 and prints the raw and
    stored sizes;
  - a round-trip row checks that `gunzip(base64decode(stored)) == render`;
  - the emitter env file is pinned at 0600 and the egress env carries the host;
  - one mutation row that adds a second optional ALLOW row and drives `bastion-lint.py` red (the rule
    itself lives only in the lint, R5a);
  - the egress rows with a `getent` stub: an unresolvable Logs host logs `SKIP`, loads the other
    sets, writes the stamp and exits 0; an unresolvable Sentry host still dies (T5b, R5b).
- `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`:
  - `render()` stays plaintext, because `ROW_RENDER[...]` is read as YAML by `$PRED extract`, by
    the S0 `cloud-init schema` check and by the env-line mutation rows. The transform happens only
    at the seed copy (`cp "${ROW_RENDER[$row]}" "$RD/seed/user-data"`): Terraform's own
    `base64gzip()` through `terraform console`, then `base64 -d`, so NoCloud boots the bytes Hetzner
    holds (T1, advisor consult). Local `gzip` output is not those bytes;
  - `ANCHORS` gains the enable line and the `kernel_marker_first_post` stage;
  - `fact units` gains `bastion-kernel-marker.timer` (4 to 5, at :1730 and :1856);
  - a stub Logs ingest host is added through `--add-host` and the PKI `nameConstraints` line, as the
    heartbeat stub is (:390, :1660), and answers `202`;
  - one new assertion on the single boot: the first-boot POST reached the stub with a valid grammar
    line. The unresolvable-Logs-host proof lives in `bastion.test.sh`'s egress rows, not in a second
    boot (R5b). `ANCHORS` pins the `kernel_marker_first_post` stage's non-fatal shape (warning, no
    `exit`) statically, since no boot exercises it (R5 dissent).
- `apps/web-platform/infra/uptime-alerts.tf` :873: the comment's "15-minute refresh" becomes
  5-minute. Comment only, so the per-merge plan does not change.
- `scripts/betterstack-ingest-parity.test.sh`: derive `KNOWN_SIDS` and the lib-binding loop from the
  `BS_*_SOURCE_ID` names in `scripts/lib/betterstack-sources.sh`, so a new source is found without a
  hand edit, with a floor of at least three sources (CTO devex review). Set the bastion's
  `SID_FLOOR` to the measured count, and change "TWO SOURCES" to a derived statement. Add the one
  permanent sentinel row that fails while any pin equals a placeholder (R6).
- `scripts/lib/betterstack-sources.sh`: a `BS_BASTION_*` block of three constants (`SOURCE_ID`,
  `TABLE`, `TABLE_S3`) with the same provenance comments as git-data's. The ingest URL lives only as
  the `bastion.tf` local: no script reads it, and the ingest-parity host scan ties that literal to a
  known source id (R4). A wrong region is caught by the verify stage's printed `ingesting_host` and
  the first-boot warning, not by a static test (R4 dissent).

#### Phase 4 — the readers

- `plugins/soleur/skills/cve-exposure/scripts/host-state.sh`:
  - Literal pins `PRIMARY_TABLE`, `PRIMARY_TABLE_S3`, `BASTION_TABLE`, `BASTION_TABLE_S3`. It never
    sources the checkout (T6-d).
  - The control and marker reads pass `--table "$PRIMARY_TABLE" --table-s3 "$PRIMARY_TABLE_S3"`
    explicitly (T6-e).
  - A small `SECOND_SOURCES` list (`role|table|table_s3`, one row today: the bastion) drives the
    second-source reads, with per-role read state, so #12385 (git-data) and the T7 feeder each add
    one row; the test stub dispatches from the same map (CTO devex review).
  - New `run_query_isolated <name> <sql> <table> <table_s3>`. On a non-zero rc it records the
    classifier's class on stderr (the line `run_query` prints today), writes an empty rows file, and
    sets that role's read state to `unreadable`. It never calls `degraded`. Rows that do not parse as JSON objects
    are treated the same way.
  - `BASTION_SQL` reads the marker window from the bastion table: `startsWith(message,
    'SOLEUR_HOST_KERNEL v=1 role=bastion ')` with `FORMAT JSONEachRow`. There is no second control
    query: the source has one writer, and the verdict comes from this one read (R1).
  - Decode arm for `role=bastion`. A row is admitted only from the bastion read's own rows file: the
    message has the exact grammar, `role=bastion`, and no `host=`. A `role=bastion` row in the
    primary table stays unmapped, as today (T2).
  - The bastion row:
    - `observed` from a valid row at most 48 h old;
    - `stale` from an older one;
    - `silent` when the read succeeded with zero prefix rows (the table is readable but holds no
      marker row; the `ROLE_TABLE` comment says so, R1);
    - `unknown source_marker=invalid-marker` when prefix rows came back but none passes the full
      grammar (never silent, never observed: a forged or broken emitter, R1);
    - `unknown source_marker=source-unreadable read_class=<token>` when the read failed, where
      `<token>` comes from `scripts/lib/betterstack-read-classify.sh` (`source-not-in-connection`,
      `auth`, `transport`, …). The state token stays `source-unreadable`, so no parser keyed on it
      breaks (K1-d);
    - `unknown` otherwise.
  - The exit code contract does not change.
  - Update the `ROLE_TABLE` comment and the "bastion ships no log source" note.
- `plugins/soleur/skills/cve-exposure/test/host-state.test.sh`:
  - The stub reader dispatches the bastion read on its `--table` argument as well as the SQL text. A
    query that lands on the wrong table exits 64, as unexpected SQL does today.
  - New rows: bastion observed, stale, silent, invalid-marker, and source-unreadable with one row
    per surfaced `read_class` (the `CLUSTER_DOESNT_EXIST` body gives `source-not-in-connection`;
    K1-d);
    primary-read failure (every host unknown, as today); bastion-read failure leaving web-1
    `observed`; a decoy `BS_TABLE` exported in the environment; a `role=bastion` row in the primary
    table (unmapped); a bastion-table row with `host=` (refused); a bastion-table row with
    `role=web` (refused).
  - A parity row: `BASTION_TABLE` and `BASTION_TABLE_S3` equal `BS_BASTION_TABLE` and
    `BS_BASTION_TABLE_S3` in `scripts/lib/betterstack-sources.sh`, and `PRIMARY_TABLE` equals
    `BS_CONTROL_TABLE`. The test reads both files and sources neither under credentials.
  - The `km_census` bastion arm flips to `emits`, with these checks:
    - `NO-BASTION-BAKE`: `bastion.tf` bakes `bastion-kernel-marker.sh` through `base64encode(file(`,
      with comments stripped;
    - `NO-BASTION-ENABLE`: runcmd has `enable --now bastion-kernel-marker.timer`, uncommented;
    - `NO-BASTION-PARITY`: `host-kernel-marker.test.sh` runs `bastion-kernel-marker.sh` beside the
      collector (kept by R5c: a deleted parity row reds nothing else). No egress-row check: a missing
      row already reds the rehearsal's first-POST assertion (R5c).

    The `STALE-BASTION-EXEMPTION` rows (:1128-1131) are replaced by mutation rows that drive each new
    finding.
- `scripts/followthroughs/host-kernel-cadence-12008.sh`:
  - `readonly CADENCE_DAYS_BASTION=30`;
  - `REQUIRED_ROLES='web-1 web-2 inngest registry git-data bastion'`;
  - `IGNORED_ROLES='grok-dogfood'`;
  - a `bastion)` arm in `cadence_days`;
  - the header comment's "four lines" becomes "five".
  - The window: from merge until the connection stage and the replace's first ingest, the bastion
    row is `unknown` (`silent` once the connection covers the still-empty table). The probe
    therefore prints `cannot-establish` (exit 3) where it printed `nothing-to-report` (exit 2). An
    overdue host still wins with exit 5. The runbook paragraph for this tracker
    (`host-kernel-patch-cadence.md`) states that window, so it is not read as a regression.
- `scripts/followthroughs/host-kernel-cadence-12008.test.sh`:
  - `-eq 4` becomes `-eq 5`;
  - M20 and M21 are rewritten for the new role sets: M20 removes `bastion` from `REQUIRED_ROLES`,
    and M21 moves it back to `IGNORED_ROLES`;
  - the tie case (:256-312) asserts that the census arm says `emits` and the role is required. A
    stub host-state run with the bastion `observed`, 31 days old, gives `review-needed`.

#### Phase 5 — docs, records, ledger

- `knowledge-base/engineering/architecture/decisions/ADR-327-…md`: add `## Addendum — 2026-12-02
  (#13157, the kernel marker)`. It covers:
  - the bastion-own emitter and the parity test;
  - the single-purpose Logs source, minted, with no Terraform resource;
  - the AS10922 egress family and its exfiltration statement (T5);
  - the one-optional-row rule, which may empty its own set on a failed lookup (T5b, K7);
  - the bootstrap probe row: the source is one writer plus the bootstrap's single
    `SOLEUR_BOOTSTRAP_PROBE` row, which the reader's prefix filter ignores (K1 dissent);
  - the refresh figures 5 min and 900 s, with systemd's 60 s timer slack modelled and grace still
    1200 (L5, L11, R3);
  - the stored-size budget under `base64gzip()` (T1, L7, L12).
- `ADR-322-…md`: an addendum that adds the bastion to the marker host list. The bastion is now
  observed through its own source, and the unknown-by-design list (item 5) drops it.
- `ADR-198-…md`, 2026-12-02 addendum: one line naming `soleur-bastion-logs-prd` as the second
  mint-and-copy source (T11).
- `knowledge-base/engineering/architecture/diagrams/model.c4`:
  - the bastion container description (:431-433): its kernel marker and its own Logs source;
  - :1078 `bastion -> betterstack`: the edge stays the heartbeat, refreshed within 900 s. Drop "No
    log shipper: the kernel marker is #13157";
  - a new edge `bastion -> betterstack "kernel marker: SOLEUR_HOST_KERNEL every 6 h to the bastion-only
    Logs source soleur-bastion-logs-prd (HTTPS POST, token baked 0600)"`;
  - :643 `founder -> betterstack`: the host-state read now also reads the bastion's own source.

  `views.c4` already includes `platform.infra.bastion` and `betterstack` in both views (:41, :78),
  so no view line changes. `spec.c4` has no bastion-specific kind.
- `scripts/encryption-posture-ledger.json` (L8). The store row `bastion.baked_credentials_on_host`:
  - its evidence gains the Logs token in `/etc/soleur/bastion-kernel-marker.env` (0600 root) and its
    copies in the user-data files;
  - `reevaluate_when` gains the token;
  - it notes that user_data is now gzipped, which is not encryption.

  A new `in_transit` row, "bastion -> Better Stack Logs ingest (kernel marker)", enforced at
  `bastion-kernel-marker.sh` (`curl --proto =https --tlsv1.2`, token on stdin) over
  `soleur_egress_logs`.
- Docs that say the bastion is unknown, rewritten:
  - cve-exposure `SKILL.md` :58 and :70;
  - `references/component-map.md` :40;
  - `host-kernel-patch-cadence.md` :133 (the bastion is graded at 30 days);
  - `workspaces-luks-cutover-6604.md` :1202;
  - `betterstack-log-query.md`: a `soleur-bastion-logs-prd` source line beside :745-747, a bastion
    query in §"Querying `SOLEUR_HOST_KERNEL`", and in §"Connection details" the new connection's id
    beside 424104, with the old one recorded as left in place (K1-c).
- `knowledge-base/engineering/operations/runbooks/bastion-host.md`:
  - :133 2700 becomes 900;
  - :236 "two more refreshes (30 minutes)" becomes 10 minutes;
  - :238;
  - a new "Kernel marker" section: where the row lands, the host-state read, `source-unreadable`
    (`read_class=source-not-in-connection`) for the few minutes after the mint the vendor needs before a new source reads, then `silent` until
    the replace's first ingest, and the Sentry stage `kernel_marker_first_post`.
- `knowledge-base/operations/expenses.md` :54: a dated note in the #7772 style. The third Logs
  source is `soleur-bastion-logs-prd`, region `eu-central-1a`, team 520508, about 4 rows a day, and the
  amount stays 20.60 (C1).

#### Phase 6 — the mint hold, the fill, the merge gates, the owner-gated replace

- **Stop at the mint hold.** Every file is built. `bastion.tf`, `betterstack-sources.sh` and the
  `host-state.sh` pins hold SHAPE-VALID placeholders: URL `https://s0000000.pending-mint.invalid/`,
  source id `0000000`, tables `t520508_pending_mint_logs` and `t520508_pending_mint_s3`. A bare word
  would fail the `regex()` host derivation, and with it `terraform validate` and `terraform test` in
  `infra-validation.yml`, hiding real Phase 3 failures (advisor consult, reproduced). One permanent
  sentinel row in `betterstack-ingest-parity.test.sh`, outside the parity checks, refuses
  `pending-mint` and `0000000` (R6). Work ends green except that one named row, which is the
  expected red tied to the mint hold in `## Operator Holds`. It is the only red check until the fill, and the PR stays a draft (T13-ii). The script's path is resolved at ask
  time: if compound or ship has archived the spec directory, the sentence and the resume prompt name
  the archived path, and the agent checks the file exists before printing. One plain sentence goes
  to the owner:
  "The mint is ready: run `bash knowledge-base/project/specs/feat-one-shot-13157-bastion-kernel-marker/bootstrap.sh --stage mint --apply --plan-digest <D>`?" The agent prints the digest from the plan run.
- After the owner's typed go naming that exact command:
  - run the write stage, then `--stage verify`;
  - fill every pin from the printed response: the source id, the two tables and the `bastion.tf`
    ingest URL (T4, R4), and refill every copy;
  - run the full infra and reader suites; `bastion.test.sh` prints the stored and raw sizes, which go
    in the PR body (L7).
- Merge gates (O3, T13-iii, L4):
  - a names-only Doppler read shows `BASTION_BETTERSTACK_LOGS_TOKEN` present;
  - `--stage verify` reports `connection ok` (K1), re-run immediately before un-drafting;
  - #13113 is closed, and the heartbeat manifest no longer carries `arming_pending`;
  - a fresh status read of the heartbeat monitor `betteruptime_heartbeat.bastion` (`soleur-bastion-prd`) returns `paused=false status=up`;
  - CI is green.

  The PR leaves draft only when all four hold.
- After merge: the per-merge apply does not touch the bastion (T13-iii). Before any dispatch, re-check
  D5, the monitor, the Doppler key and the four pins against the API (L10), and list queued and
  in-progress runs of `apply-web-platform-infra.yml` (`gh run list --workflow
  apply-web-platform-infra.yml --status queued` and `--status in_progress`): none may be pending, and a
  run believed cancelled must read `completed` (learning 2026-11-16 web2 replace traps: a "cancelled"
  run executed 28 minutes later). Then come two separate
  typed goes (L9, O2):
  - copied from the header of `.github/workflows/bastion-host-replace.yml` (:5-7):
    `gh workflow run apply-web-platform-infra.yml -f apply_target=bastion-host-replace -f confirm=REPLACE-bastion -f expected_bastion_server_id=<id> -f plan_only=true -f reason='...'`;
  - then, at the commit the `plan_only` run printed (which must be that run's own commit):
    `-f confirm=REPLACE-bastion@<sha> -f expected_bastion_server_id=<id> -f plan_only=false -f reason='...'`.

  Each dispatch arms a watch (`hr-dispatch-async-must-arm-watch`). The last birth took 2 min 46 s
  from apply to ready (run 46196464336), far under grace 1200 s, so no pause and re-arm is added
  (T13b).
- Done (T13-v): `doppler run -c prd_terraform -- bash plugins/soleur/skills/cve-exposure/scripts/host-state.sh`
  prints the bastion `fresh observed`, and the status read returns `paused=false status=up`. Record
  the stored-size headroom on #12867 (L12).

## Files to Create

- `apps/web-platform/infra/bastion-kernel-marker.sh`
- `apps/web-platform/infra/bastion-kernel-marker.test.sh` (transport, refusal and seam rows)
- `knowledge-base/project/specs/feat-one-shot-13157-bastion-kernel-marker/bootstrap.sh`

## Files to Edit

- `apps/web-platform/infra/bastion.tf`
- `apps/web-platform/infra/host-kernel-marker.test.sh` (the parity rows, run on both programs per case)
- `apps/web-platform/infra/variables.tf`
- `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl`
- `apps/web-platform/infra/bastion-cloud-init.yml`
- `apps/web-platform/infra/bastion-egress.sh`
- `apps/web-platform/infra/bastion-heartbeat.sh`
- `apps/web-platform/infra/lib/bastion-lint.py`
- `apps/web-platform/infra/bastion.test.sh`
- `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`
- `apps/web-platform/infra/uptime-alerts.tf` (comment only)
- `apps/web-platform/infra/suite-durations.tsv`, `apps/web-platform/infra/suite-shard-legs.tsv`
- `scripts/lib/betterstack-sources.sh`
- `scripts/betterstack-ingest-parity.test.sh`
- `scripts/lib/test-affected-paths.sh`
- `plugins/soleur/skills/cve-exposure/scripts/host-state.sh`
- `plugins/soleur/skills/cve-exposure/test/host-state.test.sh`
- `plugins/soleur/skills/cve-exposure/SKILL.md`, `plugins/soleur/skills/cve-exposure/references/component-map.md`
- `scripts/followthroughs/host-kernel-cadence-12008.sh`
- `scripts/followthroughs/host-kernel-cadence-12008.test.sh`
- `scripts/encryption-posture-ledger.json`
- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`
- `knowledge-base/engineering/architecture/decisions/ADR-322-exposure-answers-are-unknown-by-default-and-session-only-in-a-public-repo.md`
- `knowledge-base/engineering/architecture/decisions/ADR-198-baking-the-better-stack-ingest-token-into-git-data-user-data.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/operations/runbooks/bastion-host.md`
- `knowledge-base/engineering/operations/runbooks/host-kernel-patch-cadence.md`
- `knowledge-base/engineering/operations/runbooks/workspaces-luks-cutover-6604.md`
- `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`
- `knowledge-base/operations/expenses.md`
- `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` 104 to 105, committed with this plan: its `credentials_required` declaration moves the corpus count)

`plugins/soleur/agents/engineering/review/test-design-reviewer.md` is not touched, so its carry-over
fix does not apply. If work ever edits it, fix its :152 pointer so it names the heading "Defect
Classes This Review Reliably Catches" with the full path `plugins/soleur/skills/review/SKILL.md`.

## Rulings on the #12867 review-input lines that bear on A

The input is issuecomment-7314752658. Each row is ruled by the CTO agent, 2026-12-02 (T12).

| # | Line | Ruling | Lands in |
| --- | --- | --- | --- |
| L1 | "Template PR A (opens no inbound and no private-network path)" | Take. A adds one egress row, and only for root. sshd stays masked. The lint's refusal of private destinations is not touched. | Phase 3, Guard 4 |
| L2 | "#13157 and the refresh figures in one template and one replace" | Take. | Phase 3 (one template diff), Phase 6 (one replace) |
| L3 | "#8124 resolved, or an owner-authorized bastion-only Logs source → A" | Take, restated. #8124 is closed as COMPLETED by #13338, which declines `logtail_source`, so the owner-authorized mint is the only route. | Phase 1, O1 |
| L4 | "#13154's D5 → A" | Take. #13113 is OPEN today, so A's merge is blocked. | O3, Phase 6 merge gates |
| L5 | "A's replace ready and the monitor `up` → the grace PR" | Take. A leaves grace at 1200, and a test pins it. | Phase 3 |
| L6 | "assume root can send data anywhere behind Cloudflare … permits no wider row" | Take. The Logs row is no wider than its own host. The new AS10922 family is recorded as an exfiltration statement. | ADR-327 addendum, ledger |
| L7 | "Measure the rendered user_data against the 32,768-byte cap and state in the PR body what is left" | Take. The PR body states both the stored (`base64gzip`) and the raw render sizes. | Guard 5, Phase 6 |
| L8 | "Every PR updates … the `encryption-posture-ledger.json` rows and C4 text it makes false: A the `bastion.baked_credentials_on_host` store row (the Logs token)" | Take. Four ledger changes plus the C4 edges. | Phase 5 |
| L9 | "Owner-only, each a typed go naming the exact command: … `plan_only` included; … any arming or re-arming of the heartbeat; the out-of-band Logs source" | Take. Three separate goes: the mint write, `plan_only`, the replace. A does no arming. | O1, O2 |
| L10 | "a run can start between a planned move's merge and its apply, so a check made at merge time does not cover the apply" | Take, and it binds A. D5, the monitor, the Doppler key and the pins are re-checked right before the dispatch, not at merge. | Phase 6 |
| L11 | ADR-327 2026-12-01 "Grace": "After template PR A (refresh every 5 min, max age 900 s, with #13157), its replace ready and the monitor `up`" | Take. | Phase 3 |
| L12 | "`bastion-cloud-init.yml` has about 1.9 KB left under the 32,768-byte user_data cap" | Take, superseded. Under T1 the figure becomes the measured stored size, and the new headroom is recorded on #12867. | Guard 5, Phase 6 |
| — | Lines on B, the jump PR, the connector and registry PR, the user-facing check, #12880, #13116/#13117, AC13 | Refuse. None binds A. | — |

## Alternative Approaches Considered

| Alternative | Why not |
| --- | --- |
| Render the shared `host-kernel-marker.sh` into the bastion template | A web collector edit would plan a bastion replace (P4, CTO Q7 of #13113). |
| Ship through the shared source 2457081 | The token would not be single-purpose to the host (ADR-198 leg 3), and anyone holding it could forge bastion rows. |
| `logtail_source` managed in Terraform | Declined by ADR-198's 2026-12-02 addendum: the token is non-Sensitive in plan text. |
| Vector on the bastion | Adds a package, a config and egress bytes to ship one line every 6 h. |
| A tight raw fit, or gzip per file | Over budget, or a third decode form (T1). |
| Logs row mandatory | A Logs DNS fault would power off a birth and page a false liveness alarm (T5b). |
| Reuse the beat set for the Logs row | The beat set's citation would stop being true (T5). |
| A dead-man heartbeat for the marker in A | It rides the per-merge apply and the web feeder, which must never ride a bastion replace. It is a follow-up issue (T7). |
| A non-root sender user | L6 already assumes root can exfiltrate, so it costs bytes and buys nothing (T5). |

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The bastion carries no user
  traffic yet. A broken reader could print a web host `unknown` during a CVE triage, which would
  delay the founder's answer to "are we exposed?". Failure isolation (Guard 3) is built so that a
  bastion-source fault can never do that.
- **If the mint stops half-way, every Terraform job on `apps/web-platform/infra` fails:** the
  artifact is every plan of that root (the per-merge apply, the web, inngest, registry and git-data
  replace dispatches, the drift workflow), all of which resolve the no-default
  `bastion_betterstack_logs_token` from Doppler `prd_terraform`. The vector is a merge while the
  mint is `partial` (the source exists, the Doppler key does not): "No value for required variable"
  then blocks the infra-side remedy for a user-facing outage. The PR `plan` job cannot show it (it
  is already red on other unset variables). Mitigation: the O3 merge gate (a names-only Doppler
  read shows the key, and `--stage verify` passes) and, in the script, the `partial` recovery: a
  `mint` re-run in that state re-reads the existing source's token and writes Doppler behind the
  same gated write, instead of refusing `source-exists`.
- **The connection fallback (removed):** the `connection` and `connection-resync` stages, and with them every
  `BETTERSTACK_QUERY_*` write in Doppler and the repository secrets, were removed from the bootstrap (CTO ruling,
  review round 6, 2026-12-03), and #13504 carries them to a standalone reviewed tool. The risks did not leave with
  them. Until #13504 ships, a rotation is done by hand under betterstack-log-query.md §"Re-minting the query
  connection": a list of owner-gated constraints (CTO ruling, review round 7b, 2026-12-04), not a tested procedure. It
  holds no write command, and no hand rotation has been run. verify's `next=owner` lines route there, and only
  `read_class=credentials-rejected` (or a repeated `not-covering-persistent`) qualifies. Its named risks are three
  half-done states: Doppler rotated and the repository secrets not; an EMPTY repository secret (a failing producer
  piped into `gh secret set` stores an empty value, so every reader of it exits 3 `credentials-absent` and its alert
  reads stop), which the round 7b user-impact review found uncovered; and a new connection that nothing uses. The
  plan accepts these three risks until #13504 ships the tool that does the rotation as one tested act.
- **If this leaks, the user's workflow is exposed via:** a leaked bastion Logs token lets its holder
  write false bastion kernel rows, but only into the bastion's own source. That could make an
  unpatched bastion read `observed`, and the bastion will be the jump to git-data, where users'
  repositories live. The token is in Doppler `prd_terraform`, in Hetzner's user_data, and at 0600 on
  the host. It never appears in a plan, argv or a log.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** the change carries no user data and opens no inbound or
  private path. A forged row hides staleness on one host only until the cadence probe or the next
  replace, so it is not a single-user incident. It is a fleet-wide visibility property, hence
  aggregate.

## Observability

```yaml
liveness_signal:
  what: SOLEUR_HOST_KERNEL v=1 role=bastion row in the soleur-bastion-logs-prd Logs source, read by host-state.sh as the bastion's marker_state
  cadence: every 6 h (00/06/12/18 UTC plus up to 15 min) and 2 min after every boot
  alert_target: "first boot: the Sentry boot-stage event kernel_marker_first_post, read by bastion-boot-verify into the workflow run log (the bastion-host-replace step summary). After boot: no page in A (accepted residual, CTO T7; the dead-man is #13401), so until #13401 the only route is a manual host-state read. The cadence probe is not a route: it already prints cannot-establish while git-data is unknown, so it cannot tell a dead bastion marker apart"
  configured_in: apps/web-platform/infra/bastion-cloud-init.yml (bastion-kernel-marker.timer), plugins/soleur/skills/cve-exposure/scripts/host-state.sh
error_reporting:
  destination: "first-boot post: Sentry (the bastion's runcmd _emit, DSN from var.sentry_dsn), surfaced in the workflow run log by bastion-boot-verify. Later posts: no layer (accepted residual T7; dead-man #13401); the cause stays in the host's unshipped journal"
  fail_loud: Sentry event "soleur-cloud-init boot stage" kernel_marker_first_post warning whose detail carries Result, ExecMainStatus, the emitter's last journal line and the egress SKIP line when there is one (T10 reversed); host-state prints "bastion unknown ... source_marker=source-unreadable read_class=<token>" on a failed read, "silent" on a quiet source and "stale" once the newest valid row is past 48 h
failure_modes:
  - mode: Logs ingest host does not resolve at an egress refresh
    detection: bastion-egress logs SKIP to the unshipped journal; the bastion row goes stale after 48 h in host-state
    alert_route: "first boot: the Sentry boot-stage event kernel_marker_first_post (its detail carries the SKIP line), in the workflow run log. After boot: no layer, accepted residual T7, dead-man #13401; a manual host-state read shows stale. The T5b rule keeps the liveness heartbeat green"
  - mode: ingest rejects the POST (402 quota, 401 token, 413 payload; the line is about 150 B, so 413 is not expected)
    detection: the unit exits 75; no new row, so host-state ages the row to stale
    alert_route: "first boot: the Sentry boot-stage event kernel_marker_first_post, in the workflow run log. After boot: no layer, accepted residual T7, dead-man #13401; a manual host-state read shows stale"
  - mode: the SQL API connection cannot read the bastion source (minutes after the mint: the vendor's read delay, measured 2026-12-03; persisting: a connection that does not cover it, or a stale credential holder)
    detection: the bastion read returns HTTP 500 CLUSTER_DOESNT_EXIST, classified source-not-in-connection
    alert_route: "no push layer: read on demand, where host-state prints the bastion unknown with source_marker=source-unreadable read_class=source-not-in-connection, and the bootstrap's --stage verify prints SOLEUR_BKM_CONNECTION not-ok with the same read_class (the merge gate runs it); every other host is unaffected"
  - mode: emitter builds a line outside the grammar
    detection: the emitter refuses with exit 65 and posts nothing
    alert_route: "first boot: the Sentry boot-stage event kernel_marker_first_post (ExecMainStatus=65), in the workflow run log. After boot: no layer, accepted residual T7, dead-man #13401"
logs:
  where: Better Stack Logs source soleur-bastion-logs-prd (table t520508_<table_name>_logs and _s3), plus the bastion's journal for the unit
  retention: 90 days (logs_retention=90 set at the mint, read back by the verify stage)
discoverability_test:
  command: bash plugins/soleur/skills/cve-exposure/scripts/host-state.sh
  expected_output: "bastion\tfresh\tobserved"
  credentials_required: "Doppler prd_terraform Better Stack read credentials (BETTERSTACK_QUERY_*): the marker rows sit in an authenticated Logs table and no unauthenticated endpoint exposes them"
```

## Infrastructure (IaC)

### Terraform changes

- `apps/web-platform/infra/bastion.tf`: `local.bastion_user_data_plain = templatefile(...)`,
  `local.bastion_user_data = base64gzip(...)`, `user_data = local.bastion_user_data`, a size and header
  precondition, and three new template inputs. There is no new resource and no new provider: hcloud and betteruptime are already
  pinned in the root's lock file.
- `apps/web-platform/infra/variables.tf`: `bastion_betterstack_logs_token`, sensitive, no default.
  `TF_VAR_bastion_betterstack_logs_token` comes from Doppler `prd_terraform`
  `BASTION_BETTERSTACK_LOGS_TOKEN` via `--name-transformer tf-var`, minted by `bootstrap.sh` before
  merge (ADR-065).
- The Better Stack source itself is not in Terraform (ADR-198 addendum 2026-12-02, #13341).

### What merging this alone does to production

`apply-web-platform-infra.yml` fires on push for `apps/web-platform/infra/**`. Its per-merge apply
does not target `hcloud_server.bastion`: the bastion appears only as the dispatch targets
`bastion-host-create` and `bastion-host-replace`. It resolves the new no-default variable from
Doppler, which is why the mint must come before the merge. `infra-validation.yml` only validates.
Merging changes no running host. The bastion changes only at the owner-gated replace. The PR body's
first line says so. Between the merge and the replace, a full-root plan (the scheduled drift
workflow) shows `hcloud_server.bastion` as must-be-replaced. #13154 already opened that window
(its replace run 46894373066 concluded `failure` at the step "Terraform plan (scoped bastion replace) + replace gate +
stock preflight", because cx23 was unavailable; the apply never ran and nothing was destroyed; #13385 moves the server
type), and A only changes the template it would render.

### Apply path

(b) `terraform apply -replace` of `hcloud_server.bastion`, through `apply-web-platform-infra.yml`
`apply_target=bastion-host-replace`. The bastion holds no persistent state: no volume, and its host
key lives in Terraform state (`tls_private_key.bastion_host_ssh`, listed in `bastion-resources.txt` and pinned
no-op by the replace gate), so it survives the replace. Expected downtime is about 3 minutes from apply start to
`fresh_boot_ready` (measured on run 46196464336). The blast radius is the bastion alone. It carries
no caller until the jump PR, and the replace gate refuses any non-no-op on the other addresses in
`bastion-resources.txt`. The per-merge apply does not target the bastion.

### Host fan-out

None. The bastion is one `hcloud_server`, not a `for_each`. No `terraform_data` SSH provisioner is
involved (`hr-no-ssh-fallback-in-runbooks`).

### Distinctness / drift safeguards

- `lifecycle.ignore_changes` stays `[ssh_keys]`, so any template byte plans a replace, and that is
  intended.
- The token sits in Hetzner's user_data. In Terraform state the user_data is hashed. Plan text shows
  user_data as `(sensitive value)`, because a sensitive input taints the render.
- The encrypted R2 backend is unchanged.
- There is no dev bastion, so `dev != prd` does not apply. The source name ends in `-prd`.

### Vendor-tier reality check

- Logs is billed pay-as-you-go within the existing Better Stack row: 3 GB a month included, about
  $0.60 per GB beyond. Four short rows a day is negligible.
- The source-count limit on the current tier is unknown. The mint treats any 4xx as a stop with no
  Doppler write, and prints the body with `token` removed.

### Network-Outage Deep-Dive

deepen-plan Phase 4.5 fired on the Overview's "no SSH" wording; the plan is not an outage fix, but it
adds one outbound path (bastion -> Better Stack Logs ingest, tcp/443). Ruled by CTO agent, 2026-12-02
(N4): record the layers, and limit live checks to the operator machine and the connection stage's own
probe POST - never SSH.

| Layer | Status | Artifact or gap |
| --- | --- | --- |
| L3 cloud firewall | verified from code | `hcloud_firewall.bastion` in `bastion.tf` has zero rule blocks, so Hetzner applies no outbound filter; the real gate is the host nft. |
| L3 host nft | designed, rehearsal-tested | output policy drop plus the root-only `soleur_egress_logs` set (tcp/443); the egress rows run under a `getent` stub in `bastion.test.sh` and the rehearsal. |
| L3 DNS and IP churn | not verified live | the ingest host is a `.invalid` placeholder until the mint. Work phase, after the mint: `dig +short <ingest host>` a few times with its TTL, and `getent ahostsv4 <host>` from the operator machine; every address must be public. **Measured 2026-12-03** (`getent ahostsv4`, three reads; `dig` is not installed on the operator machine): `s2868384.eu-central-1a.betterstackdata.com` resolves to `195.63.225.120` each time, a public address in the same /24 as git-data's ingest host (`195.63.225.81`). The 5-minute egress refresh and the 6-hour post bound a churn miss to one slot inside a 48 h freshness window. |
| L3 IPv6 | not applicable | `bastion.tf` sets `ipv6_enabled = false`, so an AAAA attempt fails at once. |
| L7 TLS | verified by precedent | `--proto =https --tlsv1.2` with cert verification on; `bastion-heartbeat.sh`'s HTTPS curl already works on the same image, so the CA bundle is present (N3). The connection stage's probe POST to the minted host is the live check. |
| L7 application | covered | 2xx delivered; 401, 402, 413 and others exit 75 (failure modes above). The connection stage's probe POST, read back by nonce, proves the real token, source and region end to end. |

Rejected (CTO, 2026-12-02): `curl -4` (N1: no IPv6 route; the heartbeat precedent does not use it)
and an in-run retry (N2: the heartbeat precedent does not retry; the next 6-hour run recovers, and a
missed run shows as stale, never silent). Dissent recorded: revisit N2 if the T7 dead-man check alerts
on a single missed slot.

### PAT halt disposition

deepen-plan Phase 4.8's `var.*_(pat|token)` branch matches `var.bastion_betterstack_logs_token` (and
the precedent `var.git_data_betterstack_logs_token`, `git-data-luks.tf:143`). Ruled by CTO agent,
2026-12-02 (deepen D2): a false positive, and the variable keeps its name - it is a Better Stack Logs
ingest token whose only consumer is `bastion.tf`'s user_data template, with no GitHub write path
(`hr-github-app-auth-not-pat` does not apply), and renaming it to dodge the regex would break the
merged naming pattern. The part of #4144 that does apply (a required, no-default variable never put
into Doppler) is closed by the merge gate's names-only Doppler check and the mint-before-merge order
(ADR-065). The regex is tracked on #8127 (this occurrence recorded there).

## Downtime & Cutover

Ruled by CTO agent, 2026-12-02 (deepen D1): keep blue-green rejected for A and keep the heartbeat
monitor armed through the replace - the precedent's "expires after #12867" condition has not fired
(A opens no inbound and no private-network path; B is the first dialer), and pausing would be its own
production write that hides the one signal a replace failed.

- **Offline-inducing operation:** the real-replace dispatch, `-replace` of `hcloud_server.bastion`
  (destroy, then create). The merge itself replaces nothing (T13-iii).
- **Surface affected:** the bastion only. It has no consumer until B: no user, deploy or web-host path
  dials it.
- **Zero-downtime path evaluated:** blue-green (a second bastion, cut over, retire the first) is
  rejected: the private IP 10.0.1.70, the host key and the firewall attachment are singletons pinned by
  both gates (`bastion-host.md` "Replacing the bastion"), and there is no traffic to drain. Changing
  the running host in place is refused (`hr-prod-host-config-change-immutable-redeploy`; sshd is
  masked). The first bastion replace after B merges must evaluate blue-green again.
- **Residual downtime:** about 10-20 minutes with no bastion. It is accepted because nothing depends
  on the host, and it needs the owner's typed go (O2). The approval wait happens before the destroy,
  so it does not count toward the window.
- **Monitor:** stays armed (`paused=false`, grace 1200, `uptime-alerts.tf:866-880`). If the new host
  has not beaten about 21 minutes after the destroy, the owner gets one email
  (`bastion-host.md` already accepts "a replace of an armed bastion pages after 21 minutes"). On a
  green run that page resolves itself once beats resume; otherwise it is a real failure, handled by
  the runbook's "Triage of a page". Rejected: pausing (its own typed-go write, a re-arm that can be
  missed, and it hides a failed replace); raising grace (that is the grace PR's job).
- **Verification and rollback, per stage:**
  - Rehearsal: `plan_only=true` lists the ids and shows only `hcloud_server.bastion` replaced.
  - Real run: green means `fresh_boot_ready`; then the status read must print `paused=false
    status=up`, the same reading that gates the grace PR.
  - Failure: the runbook's "Recovering a failed replace"; boot-verify powers off a host that is not
    ready.
  - Rollback: revert the template, then a second replace.

## Encryption Posture

```yaml
at_rest:
  - store: bastion.baked_credentials_on_host (amended)
    mechanism: plaintext-exception
    evidence: apps/web-platform/infra/bastion-cloud-init.yml write_files /etc/soleur/bastion-kernel-marker.env (0600 root, LOGS_TOKEN) beside the existing host key, DSN and heartbeat URL; cloud-init's user-data copies under /var/lib/cloud/instance hold it too; hcloud_server.bastion.user_data at Hetzner holds it inside base64gzip (compression, not encryption)
    defends_against: a non-root process on the bastion reading the token (0600 root, and the metadata endpoint 169.254.169.254 dropped for non-root users in bastion-cloud-init.yml, pinned by bastion.test.sh row 17); plan-text exposure in printed plan output (sensitive variable; no logtail_source resource). The plan JSON written by the replace workflow holds the token in clear (as it already holds git-data's); bastion-host-replace.yml:24-27 keeps it umask 077, never printed or uploaded, deleted on always()
    does_not_defend: root on the bastion; a Hetzner-side read of user_data or of a disk snapshot; a holder of the token forging bastion kernel rows in the bastion source
    disclosed_as: not-publicly-claimed
    live_verification: unavailable:no inbound path to the bastion by design (no SSH); the host-state read proves the token works, not its file mode, which the rehearsal asserts at boot
in_transit:
  - connection: bastion -> Better Stack Logs ingest (kernel marker)
    enforced_at: apps/web-platform/infra/bastion-kernel-marker.sh (curl --proto =https --tlsv1.2, Authorization on stdin config) over the soleur_egress_logs set in bastion-egress.sh (root only, tcp/443)
    tls: https / TLS 1.2+
    cert_verification: on
    does_not_defend: a leaked token (its holder can write bastion rows); a CA in the system bundle impersonating the vendor (no pin); root exfiltrating to any tenant's source on Better Stack's multi-tenant AS10922 ingest addresses
    disclosed_as: not-publicly-claimed
```

The existing exception for `bastion.baked_credentials_on_host` (tracking #12867, expires
2027-02-15) carries over. Its `reevaluate_when` gains the Logs token. No new exception block is
needed: `cert_verification` is on, and the store row was already a plaintext exception.

## Task Design

```yaml
tasks:
  - task: bastion-kernel-marker.timer (soleur-bastion host timer)
    trigger: systemd timer, OnBootSec=2min plus OnCalendar=*-*-* 00/6:00:00 with RandomizedDelaySec=15min, Persistent=true; once from runcmd at first boot
    services: reads uname, /proc/uptime, /var/run/reboot-required, the local apt lists (apt-get -s); writes one HTTPS POST to the soleur-bastion-logs-prd Logs source
    next: nothing; host-state.sh and host-kernel-cadence-12008.sh read the rows on demand
    human_reentry: a bastion replace (owner typed go) changes or removes it; the owner can stop ingest without host access by pausing or rotating the source's token at Better Stack, which makes the POST fail and the row age to stale
    dedupe: Type=oneshot cannot overlap itself; Persistent=true replays at most one missed slot; the reader keeps only the newest row per host (LIMIT BY), so a duplicate row changes no verdict
    source_dedupe: not a ticket source
```

## Guard Contract

### Guard 1 — grammar parity between the shared collector and the bastion emitter

**Property.** For every measurement outcome the shared collector models, the bastion emitter builds
the same line with `role=bastion` in place of `role=web`. It posts exactly that line as the only key
of the body, and posts nothing that fails the grammar.

**Assembly.** There are two producers: `apps/web-platform/infra/host-kernel-marker.sh` (run as
`--role web`) and `apps/web-platform/infra/bastion-kernel-marker.sh`. The case set is the collector
suite's own inline cases in `host-kernel-marker.test.sh`, each of which runs both programs. The transport chokepoint is the
one `curl` invocation in the emitter, observed through the stub's recorded argv and stdin. The
refusal chokepoint is the emitter's charset and grammar check before that call.

**Mutation matrix.**

| # | Mutation (to the emitter unless noted) | Must go RED because |
| --- | --- | --- |
| 1 | `sec_updates=` computed with `apt-get upgrade` minus `-s` (or a different timeout) | the apt-failure cases diverge from the collector |
| 2 | `uptime_s` printed with its fraction (`%%.*` dropped) | the line differs from the collector's |
| 3 | The collector gains a token (`foo=1`) and the emitter does not | parity must red on the COLLECTOR side too (dispatch over both programs) |
| 4 | Body built as `{"message":"…","dt":"…"}` | the body must be a one-key object |
| 5 | Token passed as `-H "Authorization: Bearer $LOGS_TOKEN"` on argv | the stub sees the token in argv |
| 6 | The anchored regex loses its `$` anchor, and `BKM_LINE` injects a valid line with `"x` appended | a forged line is posted |
| 7 | `402` treated as delivered (the `%{http_code}` check widened to accept `4xx`) | the 402 case exits 0 |
| 8 | Harness: a case runs only the collector, not the bastion emitter (the second member) | the per-case parity count must equal the case count |
| 9 | Harness (must-PASS): a kernel `6.8.0-1015-generic` with uptime 0 | both produce the same valid line; a guard that rejects everything fails here |

### Guard 2 — the bastion census arm and the cadence tie

**Property.** The bastion's census arm reads `emits` only while the bastion bakes and enables its
own emitter and the parity rows run, and only while the cadence probe requires the
bastion with a cadence.

**Assembly.** `km_census` in `host-state.test.sh`, walked over every `hcloud_server` block in
`apps/web-platform/infra/*.tf`, so a bastion renamed or duplicated reaches `UNCLASSIFIED`. Its
inputs are `bastion.tf` (bake), `bastion-cloud-init.yml` (enable) and `host-kernel-marker.test.sh`
(parity). The tie is the cadence suite's case that reads the arm,
`REQUIRED_ROLES`, `IGNORED_ROLES` and the `CADENCE_DAYS_*` count.

**Mutation matrix.**

| # | Mutation | Must go RED because |
| --- | --- | --- |
| 1 | `base64encode(file(".../bastion-kernel-marker.sh"))` commented out with `#` in `bastion.tf` | `NO-BASTION-BAKE` |
| 2 | The runcmd `enable --now bastion-kernel-marker.timer` line commented out | `NO-BASTION-ENABLE` |
| 3 | The parity rows removed from `host-kernel-marker.test.sh` | `NO-BASTION-PARITY` |
| 4 | `bastion` moved back to `IGNORED_ROLES` (M21) | the tie case and the role-set rows |
| 5 | `CADENCE_DAYS_BASTION` deleted | the count pin (5), and `cadence_days bastion` printing empty |
| 6 | A second `hcloud_server "bastion_b"` added after the compliant one | `UNCLASSIFIED bastion_b` |
| 7 | Dispatch: `km_census` run over an empty directory | `EMPTY-POPULATION` |

### Guard 3 — second-source isolation and table binding in host-state.sh

**Property.** A failed bastion read changes only the bastion row (`unknown
source_marker=source-unreadable`). Every query reads the table it names, whatever `BS_TABLE` the
environment holds. A row is attributed to the bastion only when it comes from the bastion table and
carries `role=bastion` with no `host=`.

**Assembly.** Every `bash "$QUERY"` call in `host-state.sh`: `run_query` (control, marker, image)
and `run_query_isolated` (the bastion read; R1 removed its control query). The stub reader in `host-state.test.sh`
dispatches on both the SQL and the `--table` arguments. The table pins are parity-checked against
`scripts/lib/betterstack-sources.sh`.

**Mutation matrix.**

| # | Mutation | Must go RED because |
| --- | --- | --- |
| 1 | The bastion read calls `run_query` (degrading) | the web-1-stays-observed row |
| 2 | `--table` dropped from the primary read | the decoy-`BS_TABLE` row: the stub exits 64 on the decoy table |
| 3 | `--table` dropped from the bastion read only (the second member) | the bastion stub exits 64; the bastion row is not observed |
| 4 | The decode arm admits a `role=bastion` row from the primary table | the forge row expects unmapped |
| 5 | The decode arm accepts a `host=` token | the `host=` forge row |
| 6 | `BASTION_TABLE` pin edited to `t520508_other_logs` | the parity row |
| 7 | Harness: the stub ignores `--table` | row 2 goes green; the stub's own self-check reds |
| 8 | Dispatch: the bastion read never runs (call deleted) | the bastion-observed row |

### Guard 4 — egress routing and the single optional row

**Property.** The Logs ingest host's addresses are admitted only for root, only on tcp/443, and
only in `soleur_egress_logs`. Exactly one ALLOW row, the one citing
`bastion-kernel-marker.service`, may fail its lookup without failing the load or the stamp.

**Assembly.** The `ALLOW=` block and the routing branch in `bastion-egress.sh`, the BATCH rows,
`bastion-lint.py` `egress()` (the only home of the one-optional-row rule, R5a), and `bastion.test.sh`'s
egress rows under a `getent` stub (R5b).

**Mutation matrix.**

| # | Mutation | Must go RED because |
| --- | --- | --- |
| 1 | The Logs row routed to `soleur_egress_allow` (so `_apt` gains it) | the skuid-per-set assertion |
| 2 | The Logs row routed to `soleur_egress_beat` | the beat set's citation check |
| 3 | The optional branch keyed on any row (all rows optional) | the lint's one-optional-row count, and the "Sentry lookup failure is still fatal" egress row |
| 4 | A second optional row added after the compliant one | `bastion-lint.py` counts two optional rows (driven by `bastion.test.sh`'s mutation row) |
| 5 | `write_stamp` skipped when the logs row was skipped | the egress row with an unresolvable Logs host finds no stamp |
| 6 | `add element … soleur_egress_logs { }` emitted empty | `nft -c` fails in the egress unit test |
| 7 | Harness (must-PASS): the Logs host resolves to two public addresses | both land in the logs set only |

### Guard 5 — the stored user_data budget

**Property.** The value Hetzner stores, `base64gzip(render)`, is at most 32,768 bytes with the
production-shaped inputs, and it decodes back to exactly the render that the lint and the rehearsal
check.

**Assembly.** `bastion.tf`'s `bastion_user_data` local and its `lifecycle.precondition` (the
plan-time refusal before any destroy), the pins on the two uncommented lines, and `bastion.test.sh`'s
BUDGET row and round-trip row. The render goes through
Terraform's own `templatefile`, `base64gzip` and `base64decode`, with every template input including
the token. The rehearsal boots the decoded stored bytes.

**Mutation matrix.**

| # | Mutation | Must go RED because |
| --- | --- | --- |
| 1 | `base64gzip(` removed from `bastion.tf` | the pin on the uncommented `base64gzip(` local (K3), and the plan-time precondition if over the cap |
| 2 | A 40 KB incompressible blob added to the template | BUDGET |
| 3 | BUDGET measures the raw render instead of the stored string | a pinned stored-size probe disagrees |
| 4 | The rehearsal boots the raw render instead of the stored bytes | the rehearsal's user-data file-type check (`gzip`) |
| 5 | Dispatch: the BUDGET row runs zero renders | the render-count floor (1) |

## Architecture Decision (ADR/C4)

### ADR

- Amend ADR-327 with `## Addendum — 2026-12-02 (#13157, the kernel marker)`. It extends the
  2026-11-18 rule "Egress rows land with the consumer they serve" with the single optional row and
  the AS10922 family. It sets the refresh figures that the 2026-12-01 "Grace" bullet assigns to A.
- Amend ADR-322 with an addendum. The bastion leaves the unknown-by-design host list (item 5). It
  is observed through its own source, and the identity rule is the single-purpose source plus
  `role=bastion` with no `host=`.
- Amend ADR-198's 2026-12-02 addendum with one line: `soleur-bastion-logs-prd` is the second
  mint-and-copy source.
- No new ADR (T11). Phase 5 holds the tasks, done through `soleur:architecture` conventions.

### C4 views

All three files were read. `views.c4` already includes `platform.infra.bastion` and `betterstack`
in both container views (:41, :78), and `spec.c4` defines no bastion-specific kind. Enumeration:

- (a) External human actor: `founder` runs host-state. Already modeled. The :643 edge text gains
  the second source.
- (b) External system: `betterstack` (system :574). Already modeled. The new edge `bastion ->
  betterstack` is for the kernel marker, beside the heartbeat edge at :1078.
- (c) Container: `platform.infra.bastion` (:431-433). Its description gains the marker and its own
  Logs source. No new data store is modeled: a vendor source is part of the external system.
- (d) Access relationships: none changes. There is no inbound path and no private-network path.

`model.c4` changes at :431-433, :643 and :1078, plus the one new edge. After the edit, run
`apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts` and the c4-count-parity check.

### Sequencing

The ADR text describes the target state. A "status: adopting until the post-merge replace" note
names the replace as the moment the marker is live.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
| --- | --- | --- | --- |
| 1 | "a bastion-own emitter in `apps/web-platform/infra/bastion-cloud-init.yml`, with the shared grammar pinned by a parity test" [issue #13157] | Phase 2, Phase 3; `bastion-kernel-marker.sh`, `bastion-kernel-marker.test.sh`, `bastion-cloud-init.yml` | mapped |
| 2 | "the second-source reader in `plugins/soleur/skills/cve-exposure/scripts/host-state.sh`" [issue #13157] | Phase 4; `host-state.sh` | mapped |
| 3 | "remove the `km_census` bastion exemption in `plugins/soleur/skills/cve-exposure/test/host-state.test.sh`" [issue #13157] | Phase 4; `host-state.test.sh`, Guard 2 | mapped |
| 4 | "move `bastion` from `IGNORED_ROLES` to `REQUIRED_ROLES` in `scripts/followthroughs/host-kernel-cadence-12008.sh`, with a cadence the owner sets" [issue #13157] | Phase 4; `CADENCE_DAYS_BASTION=30`, an owner-editable line (C2) | mapped |
| 5 | "plus the refreshed figures, in one template and one replace" [brief] | Phase 3 (5 min, 900 s), Phase 6 | mapped |
| 6 | "The plan takes or refuses every input-comment line that bears on A by name, with a CTO ruling." [brief] | the L1-L12 table, `decision-challenges.md` T12 | mapped |
| 7 | "Measure the rendered user_data against the 32,768-byte cap and state in the PR body what is left" [doc #12867 input] | Guard 5, Phase 6 | mapped |
| 8 | "A the `bastion.baked_credentials_on_host` store row (the Logs token)" [doc #12867 input] | Phase 5 ledger | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
| --- | --- | --- |
| `bastion-kernel-marker.sh` | "a bastion-own emitter" | asked |
| `bastion-kernel-marker.test.sh`, `host-kernel-marker.test.sh` parity rows | "pinned by a parity test" | asked |
| `bootstrap.sh` | "an owner-authorized bastion-only Logs source" | asked |
| `bastion.tf`, `variables.tf` | "through a bastion-only Better Stack Logs source" | asked |
| `bastion-egress.sh`, `bastion-heartbeat.sh`, the egress timer | "plus the refreshed figures" | asked |
| `base64gzip()` in `bastion.tf` | "Measure the rendered user_data against the 32,768-byte cap" | inferred — justification: the new bytes exceed the 1,927 B left (T1) |
| `host-state.sh`, `host-state.test.sh` | "second-source reader", "drop the km_census bastion exemption" | asked |
| `host-kernel-cadence-12008.sh` and its test | "move bastion to REQUIRED_ROLES" | asked |
| `betterstack-sources.sh`, `betterstack-ingest-parity.test.sh` | — | inferred — justification: a third source id must join the derived parity set, or that suite reds on an unknown source |
| `bastion-lint.py`, `bastion.test.sh`, rehearsal, tsv rows, `test-affected-paths.sh`, `web-hosts-eu-pin.tftest.hcl`, `preflight-discoverability-test.test.ts` | — | inferred — justification: the existing gates pin the write_files list, unit set, intervals and budget that this change moves |
| ledger, ADR-327, ADR-322, ADR-198, `model.c4` | "updates in its own diff the `encryption-posture-ledger.json` rows and C4 text it makes false" | asked |
| runbooks, cve-exposure SKILL.md and component map, `uptime-alerts.tf` comment | — | inferred — justification: each states that the bastion is unknown, or states the 15 min and 2700 s figures that this change makes false |
| `expenses.md` note | — | inferred — justification: a new vendor source is a ledger fact (COO) |

### Split Assessment

- Subsystems touched: 4. They are `apps/web-platform/infra`, `plugins/soleur/skills/cve-exposure`,
  `scripts/`, and `knowledge-base/`.
- Planned files: 36 (3 to create, 33 to edit; counted from the two file lists). Estimated changed lines: about 1,400.
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines.
- Recommendation: single PR. The thresholds trip, but the ask is "in one template and one replace".
  The tie case binds the emitter, the census flip and the role move to one diff (P6). The doc
  edits are those the input requires "in its own diff". A split would either ship a template with
  no reader, or flip the census before the emitter exists.

## Domain Review

**Domains relevant:** Engineering, Operations.

### Engineering (CTO)

**Status:** reviewed
**Assessment:** The CTO ruled 15 items (T1-T13, T5b, T13b) in `decision-challenges.md`. The main
calls:

- `base64gzip` for the budget;
- a third root-only egress set and an optional row;
- a failure-isolated second read with explicit tables;
- the cadence set to 30 in the same diff as the tie;
- the marker heartbeat deferred to a follow-up.

Risks it flagged: the hand-built JSON, the marker period, the moving pins, and the armed monitor
during the replace (measured at 2 min 46 s against 1200 s).

### Operations (COO)

**Status:** reviewed
**Assessment:**

- There is no cost change: Logs is pay-as-you-go inside the Better Stack row. `expenses.md` gets a
  dated note.
- Risks: an unknown source-count limit (any 4xx on create stops with no Doppler write), retention
  read back rather than assumed, and a 402 must never count as delivered.
- There is no usage API. The invoice renews 2026-12-14.

### Product/UX Gate

Not relevant. The change has no user-facing surface.

## Acceptance Criteria

### Functional Requirements (pre-merge, in this PR)

- [ ] `bash apps/web-platform/infra/bastion-kernel-marker.test.sh` passes, with every Guard 1 row
  driving it red when applied.
- [ ] `bash apps/web-platform/infra/bastion.test.sh` passes. It prints the stored and raw sizes,
  and the stored size is <= 32,768.
- [ ] `bash apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` passes, including the
  first-boot POST to the stub.
- [ ] `bash plugins/soleur/skills/cve-exposure/test/host-state.test.sh` passes. The census reads
  the bastion as `emits`, and Guards 2 and 3 mutation rows go red.
- [ ] `bash scripts/followthroughs/host-kernel-cadence-12008.test.sh` passes, with `REQUIRED_ROLES`
  including `bastion` and five cadence constants.
- [ ] `bash scripts/betterstack-ingest-parity.test.sh` passes with three known sources.
- [ ] `bash knowledge-base/project/specs/feat-one-shot-13157-bastion-kernel-marker/bootstrap.sh --list`
  prints `preflight`, `mint` and `verify`. `--stage mint` without `--apply` prints a
  `SOLEUR_BOOTSTRAP_PLAN` that contains no token.
- [x] No `pending-mint` or `0000000` placeholder remains in the tree, and every pin (source id, two
  tables, the `bastion.tf` URL) equals the create response. (2026-12-03: source 2868384, from the
  `--stage preflight` `SOLEUR_BKM_PINS` line; ingest-parity, host-state and bastion suites green.)
- [ ] `grep -rnE 'OnUnitActiveSec=15min|MAX_AGE_S=2700' apps/web-platform/infra/bastion*` finds
  nothing (a bare `15min` would match the marker timer's `RandomizedDelaySec=15min`).
  `grep -n 'grace *= *1200' apps/web-platform/infra/uptime-alerts.tf` still matches.
- [ ] The ADR-327 and ADR-322 addenda and the ADR-198 line are written. `model.c4` is edited, and
  the C4 tests (`apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts`) pass.
- [ ] `scripts/encryption-posture-ledger.json` has the amended store row and the new in_transit row,
  and `python3 scripts/lint-encryption-posture.py` passes.
- [ ] `python3 scripts/lint-guard-contract.py` and `python3 scripts/lint-infra-no-human-steps.py`
  pass on this plan.
- [ ] The PR body states the stored and raw user_data sizes and the headroom. It says Ref #12867,
  Ref #9421, Ref #12008 (never Closes), and Closes #13157.
- [ ] `bash scripts/lint-orphan-test-suites.sh` passes once `bastion-kernel-marker.test.sh` is
  tracked, and `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` passes with the
  baseline at 105.
- [ ] A follow-up issue for the bastion marker's dead-man heartbeat is filed and milestoned with
  #12867 (T7). It filters on the `SOLEUR_HOST_KERNEL` prefix and never counts a
  `SOLEUR_BOOTSTRAP_PROBE` row as liveness (S5).
- [x] ~~After the connection stage, a follow-up issue to delete the superseded SQL API connections
  (424104 and its pre-#7867 predecessor) is filed and milestoned with #12867.~~ Not needed (2026-12-03): no
  rotation happened, so nothing was superseded (S3). The only connection to delete is orphan 607388, by the
  `connection-orphan-delete` stage on its own owner go (done 2026-12-03). The stage was removed afterwards (CTO ruling on the K1 amendment, review round 3, 2026-12-03): a connection run that stops before the rotation now prints the exact owner-gated DELETE for the connection it created, and nothing records it.
- [ ] The re-mint snippet in `betterstack-log-query.md` (~:760-763) no longer puts the token on argv;
  it uses the `-K -` process-substitution form (S2).

### Merge gates (owner holds; the PR stays a draft until all hold)

- [ ] `--stage verify` reports `connection ok`, re-run immediately before un-drafting (K1). The connection
  stage itself is not needed (K1 amendment, 2026-12-03); orphan 607388 is deleted by
  `--stage connection-orphan-delete` on the owner's typed go naming that exact command (done 2026-12-03; the
  stage was then removed by the CTO ruling on the K1 amendment).
- [ ] The mint has run after the owner's typed go naming the exact `--stage mint --apply` command.
  `--stage verify` then shows one `soleur-bastion-logs-prd` with `logs_retention=90` and the Doppler key
  present.
- [ ] #13113 is CLOSED and `arming_pending` is gone (D5).
- [ ] A fresh status read of the heartbeat monitor `betteruptime_heartbeat.bastion` (`soleur-bastion-prd`)
  returns `paused=false status=up`.
- [ ] CI is green.

### Post-merge (owner-gated; each is a separate typed go)

- [ ] D5, the monitor, the Doppler key and the pins are re-checked immediately before the dispatch
  (L10), and no run of `apply-web-platform-infra.yml` is queued or in progress.
- [ ] The `plan_only` rehearsal shows only `hcloud_server.bastion` replaced and every other address
  no-op.
- [ ] The real replace runs with `confirm=REPLACE-bastion@<sha printed by the plan_only run>` and
  `expected_bastion_server_id`, and the boot-verify reaches
  `fresh_boot_ready`.
- [ ] host-state prints the bastion `fresh observed`, and the monitor reads `paused=false
  status=up`.
- [ ] The headroom is recorded on #12867.

### Non-Functional Requirements

- [ ] The token never appears in argv, a plan, a log, a commit or the PR. A grep of the CI logs for
  the token prefix finds nothing.
- [ ] A bastion-source outage changes no other host's verdict.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- Parity across every collector case, run on both programs.
- The posted body is `{"message":<line>}`, and the token is only on stdin.
- 402 → exit 75. 202 → exit 0. A forged quote → exit 65, with no POST.
- host-state:
  - the bastion row observed, stale, silent, invalid-marker and source-unreadable;
  - web-1 stays observed when the bastion read fails;
  - with a decoy `BS_TABLE`, every query still reads its own table;
  - forge rows are unmapped or refused.
- The census flip, with the bake, enable, egress-row and parity findings.
- The cadence probe grades the bastion 31 days old as `review-needed`.
- Egress:
  - the logs set is root only;
  - exactly one optional row;
  - a Logs-host lookup failure still writes the stamp;
  - a Sentry-host lookup failure still dies.
- Budget: the stored size fits the cap, and the round trip returns the render.
- Rehearsal: the first-boot POST lands. Egress rows: an unresolvable Logs host still writes the
  stamp and exits 0.

### Regression Tests

- The existing `bastion.test.sh`, rehearsal, `host-kernel-marker.test.sh`, `host-state.test.sh` and
  cadence suites pass with only the pinned figures moved.
- The heartbeat beat logic is unchanged apart from `MAX_AGE_S`. The /fail arm fires when there is no
  stamp and uptime exceeds 900.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text,
  or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or
  `soleur:work`.
- `host-state.sh` runs only the upstream-verified copies of `betterstack-query.sh` and the classify
  library. Do not edit either. A branch that does is refused until merged, and every host prints
  unknown.
- `CLUSTER_DOESNT_EXIST` does not mean "no row yet". It means the SQL API connection does not cover
  the source (`source-not-in-connection`). The mint alone leaves the bastion unreadable forever, and
  the now-required cadence role at `cannot-establish`. The `connection` stage, with its own typed go,
  closes it (K1). (Superseded: the existing connection read the bastion table after a short delay, and the stage was
  removed; K1 second amendment.) After it, an empty bastion table before the replace reads `silent`.
- Plan text shows `user_data` as `(sensitive value)` once the token feeds the template. Review the
  template diff through `bastion.test.sh`'s render, not through the plan.
- With an empty list, `add element … { }` is an nft syntax error. Leave out the element line when the
  optional row is skipped.
- systemd's default `AccuracySec=1min` can push a 5 min refresh to about 6 min. The interval test
  models that slack (R3); do not add an `AccuracySec` pin to satisfy it.
- The rehearsal unit count moves from 4 to 5, not 6. The marker's oneshot service is `inactive`
  between runs and is not in `fact units`.
- After merge, every per-merge apply resolves `var.bastion_betterstack_logs_token`. A merge before
  the mint would fail every apply in the root (ADR-065). That is why the merge gate reads the Doppler
  key by name first.
- `CADENCE_DAYS_BASTION` is the owner's line. 30 is the class default (C2). The PR body names the
  line.
- A row POSTed to an HTTP Logs source is stored with the posted JSON in `raw`, so the message is
  `JSONExtractString(raw,'message')` with no `host_name` and no journald fields. Model the bastion
  decode and its stub rows on git-data's direct-post rows (`scripts/followthroughs/git-data-replication-signal.sh`),
  not on the Vector journald shape the web rows have. The registry's direct-post arm has no live
  producer, so it is not evidence.
- `bastion-kernel-marker.service` is a new unit and has never run. Give it
  `After=network-online.target bastion-egress.service` and `Wants=network-online.target`. Pin both
  directives in `UNITS`, so the first timer run after a later reboot never races the egress load.
- Do not stash, do not SSH, do not read a live secret value. Do not touch PRs 13154 or 13169, or run
  46894373066.
