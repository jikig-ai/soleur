---
title: Cloudflare zone resources live on the Soleur account; R2 stays on the legacy account
status: accepted
date: 2026-11-19
issue: 12931
amends: [ADR-068, ADR-321]
supersedes: none
related_adrs: [ADR-006, ADR-114, ADR-143, ADR-194, ADR-304, ADR-341]
related_runbooks:
  - knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md
---

# ADR-329: Cloudflare zone resources live on the Soleur account; R2 stays on the legacy account

> **Amended 2026-12-01 (#13199):** moving R2 to the Soleur account is now the target; until each group's cutover is
> recorded, the legacy endpoint, bucket and pin remain in force. See the 2026-12-01 amendment below.

Plan: `knowledge-base/project/plans/archive/20261120-013510-2026-11-18-infra-cloudflare-migrate-terraform-to-soleur-account-plan.md`.
Rulings: `knowledge-base/project/specs/archive/20261120-013510-feat-one-shot-12931-cf-account-migration/decision-challenges.md`.
Incident: `knowledge-base/engineering/operations/post-mortems/soleur-ai-cloudflare-account-move-outage-2026-11-18-postmortem.md`.

## Context

On 2026-11-18 the `soleur.ai` zone moved from the legacy Cloudflare account (`4d5ba6f0…`, old zone `5af02a2f…`,
now `status=moved`) to a new Soleur account (`66d4f93f…`, zone `951ce525…`). Records, the site and sign-in were
restored by hand. Terraform still addressed the old ids, so the redirect and SEO rulesets, the noindex header, the
AI-crawler WAF allowlist, the Pages project and the deploy/ssh/registry tunnel hosts were all missing from the new
zone, and the routine apply could not repair them: it verifies through the dead tunnel and HALTs on the deploy-policy
create the new account needs.

Two facts shape the decision:

- **R2 did not move.** The Terraform state backends of every root (8 backend blocks), the LUKS header escrow buckets,
  the privileged state bucket and the CLA-evidence object-locked bucket all live on the legacy account, and
  `var.cf_account_id` homed three of them. A plain flip of that variable would have planned a destroy-and-recreate of
  sole-copy buckets in the new account.
- **`zone_id` and `account_id` are ForceNew, and an `import {}` block is ignored while its address is in state**
  (measured on Terraform 1.17.2; CI pins 1.10.5, same behaviour since 1.5). So the ids cannot be flipped under a
  normal apply (it would destroy in the moved zone, which must never be mutated), and imports alone cannot re-point
  the old entries.

## Considered Options

- **Option A: split the account variable; one Doppler flip guarded by state-forget-then-import (chosen).**
  Pros: one flip, fail-closed against the old ids, R2 untouched, every hand-restored object adopted without a
  rewrite. Cons: needs a dedicated, temporary dispatch job, gate and predicate that the cleanup PR deletes.
- **Option B: flip the ids and let a normal apply converge.** Rejected: ForceNew plans destroys in the moved zone and
  creates that collide with the hand-restored records.
- **Option C: move R2 to the Soleur account too.** Rejected: 8 backend endpoints, the LUKS header escrow (a mis-pointed
  endpoint strands a fresh host's header) and an object-locked legal-evidence bucket, for no user-visible benefit.
- **Option D: parallel `*_soleur` variables, migrated file by file.** Rejected: invites mixed-account plans and
  doubles the variable surface.
- **Option E: `removed {}` blocks plus renaming every resource.** Rejected: cannot tell old entries from new ones, and
  renames about 60 addresses and about 94 test references.
- **Option F: buy Pro and Load Balancing on the new account to keep parity.** Not a technical choice; the operator
  money rows default to staying on Free and deferring Load Balancing.

## Decision

1. **Account split.** Zone- and account-bound Cloudflare resources (DNS records, zone and account rulesets, lists,
   Pages, the tunnel, Access apps, policies and service tokens, notification policies, and the load balancer when
   enabled) follow `var.cf_account_id` and `var.cf_zone_id`, which must hold the Soleur account and zone (they do
   from the Phase 2 `flip-ids` stage; until then the validations below refuse every plan). Every
   variable-driven R2 surface (`cloudflare_r2_bucket.*`, `local.r2_s3_endpoint`, the CLA-evidence root's
   `TF_VAR_cf_account_id`) follows the new `var.cf_r2_account_id` (no default, pinned by validation to the legacy
   account). The backend endpoints are literals on the legacy account (a backend
   block cannot read a variable) and stay unchanged.
2. **Old-id validations.** `cf_zone_id` and `cf_account_id` reject the old ids (an exact-literal comparison; an
   upper-case spelling is refused by the lowercase-only 32-hex shape check, proven by tftest `expect_failures`), and
   all three ids must be 32-hex. Any plan carrying an old id fails before refresh.
   `cf_r2_account_id` is pinned to the legacy account `4d5ba6f096b2686fbdd404167dd4e125`.
3. **Migration mechanism: state-forget-then-import**, run only by the gated `cf-account-migrate` dispatch, phase by
   phase (`redirects-dns`, `zone-rest`, `tunnel`):
   - a pre-migration `terraform state pull` backup to `web-platform/backups/` in the state bucket;
   - one atomic `terraform state rm` of every non-R2 `cloudflare_*` entry whose own `zone_id`/`account_id` is an old
     id, derived from state rather than a manifest, aborting with nothing removed on any unclassifiable entry;
   - per-phase `import {}` blocks for the hand-restored objects, each required to plan as a `["no-op"]` import, plus
     creates for objects absent from the new zone. One exception (CTO ruling 2026-11-22, which supersedes for
     `cloudflare_record` only the 2026-11-19 ratification "Import + update passes the gate", under which Guard 1
     refused every import that was not a `["no-op"]`; every other resource type keeps that rule): the provider's Read
     fills `content` only when it is already set, so a `cloudflare_record` import plans an `["update"]` adding
     `allow_overwrite = false` and `content`. The gate admits exactly that shape, bound to the pinned record id and to
     a live read taken after the plan, and logs it as `import-normalize`. After an apply that carried an admitted
     record, the job re-reads every record and halts on any difference or unreadable record, which detects a bad write
     and does not undo it;
   - a phase gate on `tfplan.json` (no destroys, allow-set only, new ids only, `-replace` honoured). A create-class
     address may plan an in-place `["update"]` only when it is already in pre-plan state and, for a Cloudflare object,
     its `before` carries the NEW zone or account id; the one Doppler member must plan exactly the new zone id (CTO
     ruling 2026-11-20, review fork 1). It is the fix-forward path for a rule the `redirects-dns` apply left broken;
   - a migration-in-progress predicate, the last step of `.github/actions/infra-credentials`, that is deny by
     default: every workflow loading those credentials is refused unless the predicate names it exempt (the plan-only
     and migrator workflows, and callers of other roots). It refuses until every phase address is in state, no
     non-R2 entry carries an old id, no import-class `cloudflare_record` is `unnormalized` (in state without a non-empty
     string `content`, which is what a stopped apply leaves on the records it did not reach) and the tunnel is in state
     on the new account; `web-host-replace web-2` is the one exception once the tunnel is in state, and it checks the
     tunnel alone. A rehearsal (`rehearsal=true`) writes nothing to R2.

     > **Amended 2026-12-01 (#9294):** this extends the exemption rule from named workflows to one kind of load. A load
     > that ran only the `soleur-deploy-channel` arm, passed no broad token and has none of the predicate's seven named
     > credentials set is out of scope; check (12) of `tests/scripts/test-cf-account-migration-scope.sh` limits what
     > else such a job may hold. The migrate job's in-flight check still counts those workflows as gated, unless they are on the exempt list.

4. **Plan-tier gates.** `cf_zone_plan_pro` (default false) nulls the Super Bot Fight Mode fields;
   `cf_load_balancing_enabled` (default false) count-gates the load balancer, pool, monitor and health-alert policy,
   and `cf-lb-overlay.yml` refuses while it is false; `cf_zone_dnssec_enabled` (default false) count-gates DNSSEC,
   which is deferred rather than enabled mid-cutover (#12982). Load Balancing on the new account is the operator
   decision tracked by #12983. These three flags and `cf_migration_import_app` are locked to `false` by `variables.tf`
   validations (CTO ruling D9): turning one on is a reviewed PR that deletes its validation, never a tfvar override.
   > **Amended 2026-11-29 (#12983):** `cf_load_balancing_enabled` defaults to true and its validation is deleted, by that
   > procedure. `cf_zone_plan_pro` and `cf_zone_dnssec_enabled` stay locked. See the 2026-11-29 addendum.
   > **Amended 2026-11-23 (#12937, PR2):** PR2 deleted the `cf_migration_import_app` validation by that procedure. Its
   > default stays `false`, and only the tunnel phase's plan passes `-var=cf_migration_import_app=true`.
   > **Amended 2026-12-31 (#12982):** `cf_zone_dnssec_enabled` and its validation are deleted, and `cloudflare_zone_dnssec.soleur_ai`
   > is unconditional in `dns.tf`. `cf_zone_plan_pro` is the sole remaining locked-off flag. See the 2026-12-31 addendum.
5. **The tunnel is recreated, not moved.** A tunnel token reaches a host only through create-time user_data, so the
   new tunnel is created first and `web-host-replace web-2` delivers its token (ADR-304's mechanism). web-1 is not
   touched; `app.soleur.ai` serves from its plain proxied A record throughout.

Status flips to `accepted` when the routine `manual-rerun` apply is green after the tunnel phase; that flip lands in
the cleanup PR.

## Amendment 2026-12-01 (#13199): R2 moves to the Soleur account (target)

Ruled by CTO agent, 2026-11-30 (#13199 comment 7279117255, item 1). Epic: #13201.

R2 moves to the Soleur account (#13199). This replaces Decision 1's R2 clause, Decision 2's `cf_r2_account_id` pin and
Option C's rejection, as a target; until each group's cutover is recorded, the legacy endpoint, bucket and pin remain in
force. This amendment stays adopting until #13199 closes; ADR-329's `accepted` flip covers only the zone split.

## Consequences

- One Doppler flip moves the root, and the validations make a half-flip or a revert-by-flip fail loudly. There is no
  full revert (CTO ruling D4, 2026-11-19): on any failure the migration halts at the last verified phase and fixes
  forward. The `_PREV` id restore is allowed only until a `rehearsal=false` `redirects-dns` run prints
  `cf-state-migrate backup=uploaded` (the forget is then committed, even if the gate refuses; CTO ruling 2026-11-20,
  review fork 2), and it leaves the root closed; after that, restoring ids, reverting PR1 or pushing the backup over live state would aim Terraform at the moved zone.
  The runbook's `## Halt` section is the operator text.
- A ruleset create is a whole-list PUT of its phase entrypoint, so creating `seo_config_settings` (and every other
  entrypoint) in the new zone would overwrite any rules a hand-made entrypoint already holds. The migrate job guards
  that by running the ADR-136 pre-apply entrypoint gate on the new zone after the phase gate and before any apply, in
  the rehearsal too (CTO ruling D2); a populated entrypoint refuses `entrypoint-gate-refused` and prints the import
  block to commit instead.
- Between PR1's merge and the flip, and again until the tunnel phase completes, routine plans of this root fail by
  design; `scheduled-terraform-drift.yml` stays red. These are listed as expected reds.
- `cloudflare_zone_settings_override` has no importer: its create snapshots the new zone's hand-restored settings,
  and a future destroy reverts to that snapshot, not to the old Pro zone's.
- `app.soleur.ai` loses load-balancer steering while LB is gated off: every request and every Inngest step call lands
  on web-1 through the A record. ADR-068's web-2-at-weight-1 serving state does not hold until LB is re-enabled
  (#12983).
- The adopted config ruleset id ADR-321 cites is no longer imported; Terraform creates the config rules in the new
  zone, and the Origin CA certificate is re-minted from the new zone before the old one can be revoked at zone
  deletion.
- The single `cloudflare` node in the C4 model now spans two accounts; the boundary is stated in its description
  rather than drawn.
- Old-account objects the forget leaves behind (LB monitor and pool, service tokens, Access objects, lists, the
  account ruleset, the old tunnel) are deleted by name in the cleanup PR, one owner go each. Old-zone objects are never
  touched.

## Cost Impacts

Lower than what was billed, after the last Pro period (charged 2026-11-21, to 2026-12-20): ledger row `Cloudflare Pro
(legacy account)`, 25.00 a month, is `retired`, and the new zone is on Free at $0 (row `soleur.ai`). That row was never
in booked burn, so retiring it does not lower booked burn. No saving is counted for Load Balancing: ledger rows
`Cloudflare Load Balancing (legacy account)` and `Cloudflare Load Balancing` both read 5.00. (Lead restated
2026-12-01, #13199; it said neutral to slightly lower.)

The old zone's Pro plan was billed at $25.00/month from 2026-08-05, $112.90 in total per the
expense ledger (corrected 2026-11-30, #13198: this line said $0); the new zone stays on Free (all rule counts fit the Free
caps; only Super Bot Fight Mode, configured to `allow`, is lost). Load Balancing (about $5/mo base) is deferred.
R2 billing is unchanged because R2 did not move. The expense ledger is updated in the cleanup PR.

## NFR Impacts

NFR-014 (Externalized Environment Configuration): unchanged in tier; the ids stay in Doppler `prd_terraform`, and the
runtime `CF_ZONE_ID` becomes Terraform-managed in `prd` (branch configs are written explicitly, since they do not
inherit). NFR-031 (Periodic Backup & Recovery): the pre-migration state backup is disaster-recovery evidence for the
forget, never pushed back as state (D4); it holds the same secrets as live state, and every
`pre-cf-account-migration-*` object is deleted, every version, in the cleanup PR.

## Principle Alignment

- AP-001 (Terraform-only): Aligned, with five recorded exceptions. Every hand-restored object is adopted by import;
  the dashboard acts are token mints and revokes, which have no API path for a Soleur token (ADR-130). The live-zone
  edits of 2026-11-19 (six TXT records rewritten unquoted and the comments on three incident-time records cleared, so
  every record's live values match `dns.tf`) were hand edits to records Terraform then adopts unchanged. Phase 0c, a
  hand-made noindex entrypoint, is no longer recommended (D2) and would be adopted by an import block if run.
  The third exception (CTO ruling 2026-11-20) is a bounded break-glass: when the `redirects-dns` verify fails with
  the product down, the owner may make one dashboard edit of one Terraform-managed rule on the NEW zone only; the
  fix-forward PR carries that value and the next gated re-dispatch must plan that address as a no-op.
  The fourth (CTO rulings S4 and F7, 2026-11-23) is a bounded hand edit of a DNS record: when a re-read or a gate
  refusal names a live difference, the owner may authorize one edit of the named field on the NEW zone, to the value in
  the record's `dns.tf` block. For `pages_apex` and `www` that value is the `soleur-docs` Pages project's `subdomain`,
  read and checked per S4, and a failed read or a mismatch means no edit. A deleted record may be recreated the same
  way, and its path back into state needs a reviewed PR and a CTO ruling. A `settings` (other than `{"flatten_cname":false}` on a
  record that is a CNAME in both the live read and the plan, see the fifth below), `data`,
  `after`, `tags:absent` or `content:quoted-equal` difference gets no edit and stops for an owner decision.
  The fifth (CTO ruling 2026-11-25, #13056, superseding F3 of 2026-11-23 for one value) is the CNAME default: a live
  `settings` of exactly `{"flatten_cname":false}` compares equal when the record is a CNAME both live and in the plan
  and the plan holds no `settings`. The safety basis is inferred from provider 4.52.7 and cloudflare-go v0.116.0
  source (the PATCH sends `"settings":{}`, and the API default is `false`), not observed; the post-apply re-read is
  the detection. A re-read `settings:other` stays a stop token with no edit; on a DNS-only CNAME it is an urgent
  owner decision.
- AP-002 (No SSH state mutation): Aligned. The migration job uses only the Cloudflare API; the host change is an
  immutable replace.
- AP-003 (R2 remote backend): Aligned. The backend and its endpoint are unchanged; ADR-006 stands.
- AP-008 (Doppler for secrets): Aligned. Every new token goes stdin-only into Doppler and is never printed.

## Addendum — 2026-11-29 (#12983): Load Balancing is back in the configuration

The owner bought Basic Load Balancing on the Soleur account on 2026-11-29 (2 endpoints, 60-second checks, 1 region,
steering disabled; read back in the dashboard as active). The charged amount is unconfirmed until the invoice, and whether
any load-balancing object already exists on the new account is unverified until the pre-dispatch listing.

- **Flag.** Decision 4's `cf_load_balancing_enabled` defaults to true and its validation is gone. The other two flags stay
  locked. Nothing is created by the merge: the four addresses are outside every routine `-target` list, so the load balancer
  serves only once the owner's `ga-overlay` dispatch has run; the proxied A record serves before that.
- **Gate.** `lb_enabled_gate` now guards against a revert, and refuses the three staging arms: the purchase is 2 endpoints,
  the GA pool uses both, and the `lb-staging` state may hold entries of the old zone. Retiring that root is a follow-up.
- **P5-GH-SECRET.** The #12983 comment asked for the GitHub secret rotation before re-enable. It is satisfied by guard: the
  GA pool soak makes no call unless the account is the Soleur account. The rotation follows on its own go, before the soak
  can grade.
- **Token.** The load balancer applies through the default provider, so the default `CF_API_TOKEN` is widened rather than a
  new aliased token minted: an exception to ADR-130's narrow-token rule, taken because a new root variable without a default
  fails every apply of the root until it is provisioned. The escalation is at account level (`Load Balancing: Monitors and
  Pools: Edit`) as well as zone level (`Load Balancers: Edit`). The widen is a post-merge act on its own go.
- **Cost.** The Cost Impacts line "Load Balancing (about $5/mo base) is deferred" is superseded: it is bought, 5.00 a month in
  the ledger, plus $0.50 per 500k DNS queries over the included 500k.
- **Consequences line above ("loses load-balancer steering while LB is gated off").** It holds until `ga-overlay` runs, and
  after it too while web-2 is drained: weight 0 is documented as no pool traffic, with the undocumented paths named in the
  ADR-068 addendum of this date. Serving web-2 is #12986.

The sequence is in `cf-lb-a-record-gaplessness-verify.md`, "Fresh create on the Soleur account".

## Amendment — 2026-12-02 (#13300)

Ruled by CTO agent, 2026-12-02 (PR #13300 review, rulings R1 and R2). This section corrects the body above. The older
lines stay as the record of what was decided at the time; where they disagree with this section, this section governs.

**What the cleanup PR deletes, and what it does not.** The Consequences bullet on old-account objects says they "are
deleted by name in the cleanup PR, one owner go each", and NFR Impacts says every `pre-cf-account-migration-*` object
"is deleted, every version, in the cleanup PR". Neither deletion is in the cleanup PR (#13300). Both are post-merge
items in Phase 5 of `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md`, and each runs
only on its own typed owner go that names the exact command. The runbook holds the order, the safety rules and the
preconditions.

**The migration machinery is gone.** Decision 3 describes the migration-in-progress predicate (the last step of
`.github/actions/infra-credentials`), and its 2026-12-01 note says "the migrate job's in-flight check still counts those
workflows as gated". Decision 4's 2026-11-23 note says the tunnel phase's plan passes
`-var=cf_migration_import_app=true`. PR #13300 deleted the predicate and its call sites, the `cf-account-migrate`
dispatch job with its gate library, and every `cf_migration_*` variable. There is no in-flight check and no
`cf_migration_import_app` variable. Decision 3 and those two notes now describe history, not the running system. The
deploy-channel narrow-load check (12) of `tests/scripts/test-cf-account-migration-scope.sh` is not part of that
machinery, and it stays. The plan-time-code check that used to sit in the same suite (no `data "http"` or
`data "external"` block and no `.tf.json` file in the web-platform root or its `modules/`) moved to its own suite,
`tests/scripts/test-web-platform-plan-time-data.sh` (R1).

**What replaces the predicate: a tunnel-create HALT, not a state read (R2).** The per-merge apply in
`apply-web-platform-infra.yml` now refuses any plan that creates or replaces `cloudflare_zero_trust_tunnel_cloudflared`
or `cloudflare_zero_trust_tunnel_cloudflared_config` (the `tunnel_creates` counter in
`tests/scripts/lib/destroy-guard-filter-web-platform.jq`). The HALT sits above the `destroy_count` sum, so
`[ack-destroy]` cannot pass it. Only `[skip-web-platform-apply]` gets past, and it does so by skipping the apply. A new
tunnel would have no running connector, because a tunnel token reaches a host only through create-time user_data
(Decision 5). So a planned tunnel create means state lost the entry, and the apply must stop.

**Residual risk, accepted.** Two state-loss shapes are not covered by a dedicated counter:

- *State restored to the old zone ids* (for example, the pre-migration backup pushed over live state). The old-id
  validations (Decision 2) do not see it, because they check the variables, not state. The expected outcome is that
  the plan fails at refresh (the old zone is `moved`), or that each ForceNew `zone_id`/`account_id` difference plans a
  replace. The destroy gate then demands `[ack-destroy]` for each replace, and the tunnel HALT refuses the tunnel
  replace outright. Nobody has checked whether a `zone_id` change forces
  replacement on every resource type in the pinned provider (cloudflare 4.52.7). If one type plans an in-place update
  instead, that update would not be caught.
- *Record addresses missing from state* (a `state rm`). They plan as creates, and Cloudflare refuses each one with
  "already exists" because the live record is still there. The apply fails loudly and nothing is overwritten.

Reopen this when any state restore or `state rm` incident happens on this root, or when a fixture shows a `zone_id`
change planning an in-place update. Dissent recorded: a full old-id counter in the filter would need an R2 exclusion,
and that exclusion goes stale once R2 moves to the Soleur account (#13199).

## Scope note — 2026-12-09 (#13799)

keyward, the git-data LUKS key-release Worker, is outside this decision by design: it lives on its own dedicated Cloudflare account (`ef4cdddb9aae42cb52055c99a4e8b912`), at a workers.dev hostname with no zone, so that the Soleur account's members and tokens are not keyward custodians. See ADR-341's 2026-12-09 amendment. Its Terraform state stays in `soleur-terraform-state` on the legacy R2 endpoint and moves with #13199 P4, like the other roots here.

### 2026-12-13 (#13199 P3): the privileged state group is cut over

This takes effect at the merge of #14068. From then on, the git-data root-key state object
(`web-platform/git-data-root-key/terraform.tfstate`) is read and written on the Soleur account, in
`cloudflare_r2_bucket.terraform_state_privileged_soleur`. The root's backend endpoint names the Soleur
account. The bucket name is the same on both accounts, so the endpoint picks the account.

- The legacy copy stays in the legacy-account bucket, read-only (its read/write token is revoked
  during the cutover), until its dated deletion issue runs.
- This ADR's AP-003 alignment line ("The backend and its endpoint are unchanged") is no longer true for
  this root. Its
  backend is still R2, so ADR-006 stands; the endpoint changed.
- The other R2 buckets stay on the legacy account until their own #13199 phases.
- Procedure and rollback: `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`.

No status change.

### 2026-12-14 (#13199 P4): the shared state group is cut over

This takes effect at the merge of PR #14137, which follows the pre-merge per-object proof (fence steps 2
to 6). The move is complete only once the receipt on #13199 is posted, after the post-merge proofs. From the
merge on, the nine roots whose state is in `soleur-terraform-state` read and write
it on the Soleur account: web-platform, sentry, lb-staging, rung2-rehearsal, inngest-provision-rehearsal,
infra/github, rundevoo-run, cla-evidence and keyward (see the 2026-12-09 scope note). Their backend endpoints, the
sentry `terraform_remote_state` read, keyward-admin's `STATE_ENDPOINT` and the three provision generators
name the Soleur account (CTO P4-11, CLO L6a).

- Both state groups are then on the Soleur account. The AP-003 alignment line no longer holds for any
  state backend; ADR-006 stands (its 2026-12-14 amendment).
- P5 (the LUKS header escrow buckets), P6 (the `soleur-cla-evidence` bucket, its own legal review, CLO
  L6d) and P7 (cleanup, including the `cf_r2_account_id` pin) remain; until each is recorded, those
  surfaces stay on the legacy account.
- Procedure and rollback: `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`;
  plan: the file ending in `2026-12-14-infra-r2-p4-shared-state-move-plan.md` (archived in PR #14137 under `knowledge-base/project/plans/archive/`, timestamp-prefixed).

No status change.

### 2026-12-15 (#13199 P5): the LUKS header escrow buckets are cut over

This takes effect at the merge of PR #14210 (conditioned on that merge, the pre-cutover and post-cutover
per-object digest and `/dev/shm` `cryptsetup luksHeaderRestore` + `open --test-passphrase` proofs, and the
redacted receipt on #13199; void if unmerged). From the merge on, both LUKS2 header escrow buckets —
`soleur-workspaces-luks-header` (web-1, `cloudflare_r2_bucket.workspaces_luks_header_soleur` in
`apps/web-platform/infra/r2-soleur-account.tf`) and `soleur-workspaces-luks-header-web` (web-class,
`cloudflare_r2_bucket.workspaces_luks_header_web_soleur`) — are read and written on the Soleur Cloudflare
account (`66d4f93f7397f196544e9fe84c3557c2`). `local.r2_s3_endpoint` in
`apps/web-platform/infra/workspaces-luks-header.tf` derives from `var.cf_account_id`, and the Doppler
`WORKSPACES_HEADER_BUCKET` / `WORKSPACES_HEADER_R2_ENDPOINT` secrets in `soleur/prd_workspaces_luks` and
`soleur/prd_workspaces_luks_web` point to the Soleur buckets and host (CTO rulings `P5-1`..`P5-7`).

- The legacy-account buckets (`cloudflare_r2_bucket.workspaces_luks_header` and `workspaces_luks_header_web`)
  stay managed in Terraform with `prevent_destroy = true`, holding stale read-only copies (their legacy S3
  pairs revoked at T0) until their combined T+30 deletion issue runs and P7 retires them via `removed {}`.
- `var.cf_r2_account_id` and `provider "cloudflare" { alias = "r2" }` stay pinned to the legacy account
  until P6 (`soleur-cla-evidence`, separately gated on CLO Gate A clearance) and P7 (cleanup).
- Procedure and rollback: `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`
  (`## P5: the LUKS header-escrow buckets`); plan archived in PR #14210 under
  `knowledge-base/project/plans/archive/`.

No status change.

### 2026-12-17 (#13199 P6): the CLA evidence archive bucket is cut over

This takes effect at the merge of PR #14284 (conditioned on that merge, completion of the Strategy F1 live
cutover, the pre-cutover `L6-4c` signer stop-gate, the bucket-wide 10-year R2 Lock Rule apply + live
`probe-worm` verification, the 5-target negative `probe-scope`, the 4-step PII-minimized RFC 3161 provenance
bridge `timestamps/migration-13199-p6/provenance.{jsonl,tsr}`, and the redacted receipt on #13199; void if
unmerged). From the merge on, `soleur-cla-evidence` (`apps/cla-evidence/infra/`) is read and written on the
Soleur Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`), `apps/cla-evidence/infra/variables.tf`
validates against the legacy account ID, and `soleur/prd_cla` points at the Soleur R2 endpoint and
single-bucket S3 API token (CTO rulings `P6-1`..`P6-7`, CLO rulings `L6-1`..`L6-5b`).

- Both dead legacy `apps/cla-evidence/infra/iam.tf` tokens (`cla_evidence_object_write` and
  `cla_evidence_state_write`) are retired from Terraform state via `removed { lifecycle { destroy = false } }`
  (`Closes #14141`) and revoked on the legacy account during cutover.
- Under Model B (`L6-3`), the legacy `soleur-cla-evidence` bucket stays frozen and WORM-locked on the legacy
  account (legacy S3 pair revoked at T0) until a separate CLO-gated T+30 deletion issue runs.
- `var.cf_r2_account_id`, `provider "cloudflare" { alias = "r2" }`, `check-cloudflare-token-drift.sh`, and
  the `r2-legacy-endpoint-shrink.test.ts` shrink list stay pinned until P7 (cleanup).
- Procedure and rollback: `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`
  (`## P6: the CLA evidence archive bucket`); plan archived in PR #14284 under
  `knowledge-base/project/plans/archive/`.

No status change.

## Addendum — 2026-12-31 (#12982): DNSSEC re-enabled unconditionally on `soleur.ai`

Ruled by CTO agent (`T1`–`T5`), CLO agent (`L1`–`L3`), and CPO plan-time sign-off (`P1`, C1–C5), 2026-12-31.

- `variable "cf_zone_dnssec_enabled"` and its validation block are deleted from `apps/web-platform/infra/variables.tf`,
  and `count` is removed from `resource "cloudflare_zone_dnssec" "soleur_ai"` in `apps/web-platform/infra/dns.tf` so
  DNSSEC is declared unconditionally on the Soleur-account zone (`951ce525552201ec6c696b24251abed7`) with no Doppler
  `TF_VAR_*` disable latch (`cf_zone_plan_pro` is the sole remaining locked-off Decision 4 flag).
- Because `cloudflare_zone_dnssec.status` is computed-only in `cloudflare/cloudflare` v4.52.7, out-of-band disable or
  `pending-disabled` drift is detected continuously by `scripts/soleur-ai-dnssec-drift.sh` in
  `.github/workflows/scheduled-terraform-drift.yml` on the `apps/web-platform/infra` matrix leg.
- Live Cloudflare Registrar → `.ai` DS publication, RDAP `delegationSigned=true` DS agreement, and validating-resolver
  `AD=true` verification across all in-zone CPO C3 surfaces are tracked by `scripts/followthroughs/soleur-ai-dnssec-12982.sh`
  (enrolled on `#12982` with a 72h stall escalation). `scripts/encryption-posture-ledger.json` holds
  `pqc_status: "disabled"` and `disclosed_as: "not-publicly-claimed"` until live `AD=true` is verified in Phase 2.

No status change.
