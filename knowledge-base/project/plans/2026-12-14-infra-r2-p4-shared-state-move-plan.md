---
title: "infra(r2): #13199 P4, move the shared Terraform state bucket to the Soleur account"
date: 2026-12-14
slug: infra-r2-p4-shared-state-move
branch: feat-one-shot-13199-p4-shared-state
issue: 13199
type: chore
closes: none
priority: p2
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# infra(r2): #13199 P4, move the shared Terraform state bucket to the Soleur account

## Enhancement Summary

**Deepened on:** 2026-12-14
**Sections enhanced:** 12 (Proposed Solution, Cutover sequence, Implementation Phases, Files, Operator Holds,
Class R Checks, Rollback, ADR/C4, Guard Contract, User-Brand Impact, Acceptance Criteria, Test Scenarios)
**Agents used (plan review, then deepen):** spec-flow-analyzer re-check, soleur:engineering:cto (devex review
and rulings P4-18 to P4-26), typescript-reviewer, code-simplicity-reviewer, architecture-strategist, a
sharp-edges verification pass, a post-edit self-audit and verify-the-negative pass, and
user-impact-reviewer. The deepen step's "run every agent" fan-out was scoped to these: the plan had already
passed CTO, CLO, CPO, terraform-architect, two spec-flow passes and an advisor consult, and the remaining
reviewers (Rails, frontend, data-migration) have no surface here. Context7 was out of quota; nothing in the
plan relies on a library API it would have checked.

### Key Improvements
1. Each go is one line: the committed fence script `scripts/r2-p4-fence.sh` holds the only copy of every
   chained command, with `--print` for review (CTO P4-18); arming stays a soleur:ship act.
2. Two web-platform writers the YAML grep missed (`key-rotate.yml`, `inngest-key-rotate.yml`, which apply
   through `kr_tf`) join CENSUS, and the census now follows workflow-run scripts and lists the automated
   dispatchers whose red runs during the window are expected.
3. Tenant copying is cut: any `tenants/` key refuses the fence (CTO P4-20); the manifest stays.
4. The after-teardown rollback keeps `prd` on the Soleur pair until `delete-destination` proves the Soleur
   side empty, and its legacy read doubles as the boundary read (CTO P4-21); the dashboard-delete path is gone.
5. LUKS passphrase safety: a never-apply rule for any plan output that creates or replaces a LUKS password or
   its Doppler secret, plus Doppler version-history reads (CTO P4-22).

### New Considerations Discovered
- The merge fires the routine web-platform release and deploy (no Terraform); a Class R read must show a bad
  deploy rolls back without a disabled workflow (CTO P4-26).
- Between step 5 and MERGED no apply path exists in either direction; the direction is fixed by rule, and a
  pre-authorized break-glass go is persisted as an owner decision.
- Both new pairs must be refused the privileged bucket, and mint (c) must be quoted as Object Read only
  (CTO P4-23); the PII scan runs in process inside `inventory` (CTO P4-24); re-dispatch is per workflow at
  main HEAD, never per sha (CTO P4-25).
- The keyward account census accepts the Soleur endpoint by strip-then-scan, never an allowlist entry
  (CTO P4-19).

## Overview

Phase P4 of epic #13199 moves every object in the shared Terraform state bucket
`soleur-terraform-state` from the legacy Cloudflare account to a bucket of the same name on the
Soleur account, then points each root's backend at the Soleur endpoint. It reuses the model the P3
pilot proved on one object: fence by revoking the write credential, copy and prove each object by
digest, read the rollback boundary from the object itself, and never point a backend back.

The move covers nine roots, three tenant-state generators, keyward's second edit site and two credential
pairs. Planning ran read-only; every mint, copy, revoke, Doppler write, workflow disable or enable, bucket
bootstrap, merge and deletion is an owner hold under `## Operator Holds`. The design rulings are recorded in
`knowledge-base/project/specs/feat-one-shot-13199-p4-shared-state/decision-challenges.md` (CTO P4-1 to
P4-21, CLO L1 to L6d).

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Reconciliation — Spec vs. Codebase

| Brief claim | Reality (repo, 2026-12-14) | Plan response |
|---|---|---|
| "eight other roots" (epic comment 7279117255) and a nine-root list in the brief | Nine roots use `soleur-terraform-state` with the legacy host; keyward (ADR-341) is the ninth | Nine roots, all in one PR |
| Roots only | Three generators (`provision-{cloudflare,doppler,github}.sh`) template `tenants/<slug>/*.tfstate` with the legacy host; keyward-admin repeats the keyward backend in `STATE_ENDPOINT` | Flip all of them (CTO P4-11, CLO L6a) |
| One write pair to revoke (P3 shape) | Two pairs read the bucket: Tier-B `TF_STATE_AWS_*` (read/write) and Tier-A `soleur/prd_terraform` `AWS_*` (read-only since O5b), which the PR-time plans of `apply-sentry-infra.yml` and `apply-rundevoo-infra.yml` read. Both checks are required. | Three mints. Both legacy tokens are revoked at T0, and Tier-A is overwritten with a Soleur read pair (CTO P4-5) |
| The fence disables "the writer workflow" | Nine workflows write or read the shared roots outside PRs (two of them through scripts), and two required-check workflows cannot be disabled | Disable list by census predicate (CTO P4-6). The two required-check workflows are fenced by the revoke and their skip lines |
| `[skip-web-platform-apply]` suppresses the push apply | Each push apply has its own marker; this PR's paths also fire the sentry, github and rundevoo applies | Four markers on their own lines in a branch commit body and in the PR body (CTO P4-9) |
| Remove the telegram-bridge leftover | Unused 181-byte empty state; deleting it before the copy needs a legacy write | Excluded from the copy; deleted with the legacy copies at T+30 (CTO P4-3) |
| Remove the `pre-cf-account-migration-*` backup unless #12931 Phase 5 already did | Already deleted 2026-12-02 (#12931 comment 7357760505) | Nothing to delete; the inventory must show no such key (an `unknown` key stops the plan) |
| `cla_evidence_state_write` was not in the brief | A Terraform-managed legacy token with object write on the shared bucket (`prevent_destroy`) | Accepted as a window residual, caught by `listing unchanged`, with a P6 follow-up (CTO P4-6) |
| The P4 PR is green before the fence (P3 R9 shape) | The PR's sentry and rundevoo plans cannot read the Soleur bucket before mint (c) | Readiness accepts exactly those two red required checks, each failing with the init auth refusal on the Soleur host (CTO P4-9, P4-16e) |


## Research Insights

### Premise Validation

Checked 2026-12-14, read-only:

- #13199 (the R2 move) and #13201 (close the legacy account) are OPEN; draft PR #14137 is this branch's own
  PR (the collision pre-check's only PR hit; its foreign-process hit was another worktree's pre-push
  `test-all.sh` lane, unrelated).
- **#12931 Phase 5 precondition: holds.** PR #13300 ("Phase 5 cleanup of the Cloudflare account
  migration", Ref #12931) merged 2026-12-02 at `78c7e12c2d`. It deleted
  `apps/web-platform/infra/scripts/cf-account-migration-complete.sh` and its step at the end of
  `.github/actions/infra-credentials/action.yml`. On `origin/main` today,
  `git ls-tree -r origin/main --name-only | grep cf-account-migration-complete` exits 1 and
  `git grep -n cf-account-migration-complete origin/main -- .github apps scripts` prints nothing. #12931 is
  still OPEN, but only for lines unrelated to state (load balancer #13169, zone plan #12988, the
  `api.soleur.ai` certificate #13301; PR #13300 body). The work phase re-reads this before the first write
  (Class R row 1).
- **`pre-cf-account-migration-*` backup: already gone.** One object,
  `web-platform/backups/pre-cf-account-migration-20261126T132247Z.tfstate`, was deleted on the owner's typed
  go on 2026-12-02 ~20:26Z through the owner's dashboard session (#12931 comment 7357760505, after the
  `prd_terraform` pair got `AccessDenied` on DeleteObject, comment 7357474301). P4 deletes nothing under
  that prefix; the pre-flight listing must show none.
- **telegram-bridge orphan: unused** (excluded from the copy, deleted with the legacy copies at T+30, CTO P4-3). `telegram-bridge/terraform.tfstate` (181 bytes, a post-destroy empty
  state) is the orphan of a root deleted in `dccc56dee` (#1586), recorded by ADR-006's 2026-09-09
  amendment. No `.tf`, workflow or script names the key (`git grep -n telegram-bridge` hits only
  knowledge-base prose).
- **Roots: the brief's list is right, verified per backend block.** Nine roots open
  `backend "s3"` with `bucket = "soleur-terraform-state"`, a literal legacy endpoint and
  `use_lockfile = false` (table in `### Relevant files`). `git-data-root-key` is already on the Soleur host
  (P3). The P1 shrink census (`plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`) lists exactly these
  nine in `LIVE.roots`, plus three generators in `LIVE.generators`.
- **P3 receipt and T+30 issue:** receipt #13199 comment 7683540848; T+30 issue #14104 OPEN with its date
  filled (2027-01-13).
- **Latch:** repo variable `GIT_DATA_ROOT_STATE_MIGRATED` = `1` (updated 2026-09-29), read with
  `gh api repos/jikig-ai/soleur/actions/variables/GIT_DATA_ROOT_STATE_MIGRATED`.
- **Squash setting:** `squash_merge_commit_message` = `COMMIT_MESSAGES` (gh api), so a branch commit body
  reaches the squash body; the PR body carries the marker too.

### Property List (Phase 0.6b)

1. Every object the nine shared-bucket roots read lives on the Soleur account, byte-identical to the
   legacy object at the fence, proven per object by SHA-256 against a validated first read and a legacy
   re-download, with lineage and serial equal.
2. After the backend switch, each root's plan is the same plan it made before the switch at the same
   configuration (address/verb set equal to the baseline).
3. During the move no automated writer can change either copy of any object: both legacy pairs that read
   the bucket (Tier-B `TF_STATE_AWS_*` read/write, Tier-A `prd_terraform` `AWS_*` read) are revoked, the
   writer workflows are disabled, and the residual write paths (`CF_API_TOKEN_R2`,
   `cla_evidence_state_write`, account-admin tokens) are named, quoted from the owner's token list and
   caught by `listing unchanged`.
4. The rollback decision is read from each object (SHA-256 vs receipt, lineage, serial), never from "a run
   happened".
5. No credential value, object byte or tenant identifier reaches argv, disk, stdout, the transcript or a
   public comment.
6. The Soleur bucket `soleur-terraform-state` exists before the copy, created outside Terraform, private
   (no r2.dev, no custom domain), with no lifecycle or lock rule that deletes, transitions or freezes
   objects.
7. The legacy copies are no longer written by any backend or by either state pair (the residual write
   paths of property 3 survive and are caught by `listing unchanged`) for 30 days, and are then deleted by a dated issue whose date is filled
   from the receipt and read back.
8. The comments the P3 checklist named stop lying about where state lives.
9. Nothing in the merge fires an apply against a half-moved state.

### Cut List

- A per-workflow endpoint notice (P3 Guard 1 copied to every init step) -> property 1/3 -> already covered:
  the legacy pair is revoked and the new pair is proven unable to reach the legacy host
  (`probe-legacy --expect refused --positive-control soleur`), so a successful init proves the Soleur host.
  Not size-bound (`apply-web-platform-infra.yml` is 474,352 bytes of a 488,000-byte ceiling, measured `wc -c` 2026-12-14), but redundant. Ruling P4-13.
- An AGENTS.rules.md edit to the new-root rule -> property 1 -> already covered: the rule says "Copy from
  `apps/web-platform/infra/main.tf`", which this PR flips to the Soleur host.
- A Terraform resource for the shared bucket -> property 6 -> rejected by ruling 7279117255 item 3
  ("bootstrapped, never Terraform-managed"); the bucket would otherwise be managed by a root whose own
  state lives in it.
- A `_PREV` staging of the old pair -> property 3 -> P3 F3 (iii): no `_PREV`; record only the old key id
  prefix.
- A second copy of the pre-cf-account-migration backup delete -> property 7 -> already done under #12931.
- A new reverse-copy wrapper mode -> property 4 -> P3 shared-model item 4: never repoint after the
  boundary; a reverse copy needs its own ruling.

### Relevant files (verified 2026-12-14)

Backends (all `bucket = "soleur-terraform-state"`, literal legacy endpoint `https://4d5ba6f0…r2.cloudflarestorage.com`, `use_lockfile = false`):

| Root | Backend key | Who initializes it |
|---|---|---|
| `apps/web-platform/infra/main.tf` | `web-platform/terraform.tfstate` (also the `terraform_remote_state` read of the sentry key) | `apply-web-platform-infra.yml` (push + dispatch), `apply-deploy-pipeline-fix.yml` (push on `server.tf` etc.), `bastion-host-create.yml`/`bastion-host-replace.yml` (called), `cf-lb-overlay.yml` ga jobs, `scheduled-terraform-drift.yml`, `infra-validation.yml` plan (PR) |
| `apps/web-platform/infra/sentry/main.tf` | `web-platform/sentry/terraform.tfstate` | `apply-sentry-infra.yml` (push `sentry/**` + PR plan + dispatch); also fires `apply-web-platform-infra.yml` on push (no negation); drift |
| `apps/web-platform/infra/lb-staging/main.tf` | `web-platform/lb-staging/terraform.tfstate` | `cf-lb-overlay.yml` staging jobs (dispatch) |
| `apps/web-platform/infra/rung2-rehearsal/main.tf` | `web-platform/rung2-rehearsal/terraform.tfstate` | `git-data-rung2-rehearsal.yml` (dispatch; Tier-A pair) |
| `apps/web-platform/infra/inngest-provision-rehearsal/main.tf` | `web-platform/inngest-provision-rehearsal/terraform.tfstate` | `inngest-provision-rehearsal.yml` (dispatch) |
| `infra/github/main.tf` | `github/terraform.tfstate` | `apply-github-infra.yml` (push + dispatch), drift |
| `infra/rundevoo-run/main.tf` | `rundevoo-run/terraform.tfstate` | `apply-rundevoo-infra.yml` (push, PR plan, merge_group, dispatch), drift |
| `apps/cla-evidence/infra/main.tf` | `cla-evidence/terraform.tfstate` | operator `apps/cla-evidence/infra/bootstrap.sh` only (`.pr-plan-skip`) |
| `apps/keyward/infra/main.tf` | `keyward/terraform.tfstate` | operator `apps/keyward/bin/keyward-admin.ts` deploy only (`.pr-plan-skip`) |

Already moved: `apps/web-platform/infra/git-data-root-key/main.tf` (P3, privileged bucket, Soleur host).

Other consumers of the shared bucket or its endpoint:
- `apps/keyward/bin/keyward-admin.ts` `STATE_BUCKET`/`STATE_ENDPOINT` constants (legacy literal) and the Guard 6 ETag pin (`~/.keyward/state.etag`, compares the ETag string only; a pin with the object absent refuses "someone removed the state"). Pinned together with `apps/keyward/infra/main.tf` by `apps/keyward/worker/test/infra-parity.test.js` ("main.tf backend \"s3\" bucket, key and endpoints.s3 equal keyward-admin …"), by `apps/keyward/infra/main.test.sh` (token-for-token endpoint, mutation row 80) and by `apps/keyward/worker/test/account-census.test.js` (`ALLOWED_HEX` for both files is `[LEGACY_R2_ACCOUNT]`).
- Generators `plugins/soleur/skills/provision-{cloudflare,doppler,github}/scripts/provision-*.sh` template `tenants/${SLUG}/*.tfstate` with the legacy host; `knowledge-base/legal/tenant-dpa-register.md` is empty (`_(none yet)_`).
- `apps/cla-evidence/infra/iam.tf` `cloudflare_api_token.cla_evidence_state_write`: a Terraform-managed legacy-account token with R2 object read/write on `${var.cf_account_id}_default_soleur-terraform-state` (synced to Doppler per `outputs.tf`; `bootstrap.sh` checks only that the output exists) — a second legacy write path besides `TF_STATE_AWS_*`.
- `apps/web-platform/infra/workspaces-cutover.sh` expects the header pair to be DENIED on `head-bucket soleur-terraform-state` (endpoint from Doppler `WORKSPACES_HEADER_R2_ENDPOINT`, legacy account; P5 scope).
- Credential loader `.github/actions/infra-credentials/action.yml`: `TF_STATE_AWS_*` all-or-none alias to `AWS_*`; the `GIT_DATA_ROOT_STATE_MIGRATED` latch. Every `Extract backend credentials` step reads Tier-A `prd_terraform` `AWS_*` only when the loader exported nothing (`${AWS_ACCESS_KEY_ID:-$(doppler …)}`); 14 files carry that fallback, and the PR-time plans (`infra-validation.yml` plan, `apply-sentry-infra.yml` plan_pr, `apply-rundevoo-infra.yml` plan_pr) and `git-data-rung2-rehearsal.yml` always read Tier-A.
- Skip markers are per workflow: `[skip-web-platform-apply]` (`apply-web-platform-infra.yml` kill_switch, own line), `[skip-sentry-apply]`, `[skip-github-apply]`, `[skip-rundevoo-apply]`, `[skip-deploy-fix-apply]`. Push-path matches for the files this PR edits: web-platform main.tf → web-platform apply; sentry/main.tf → web-platform apply and sentry apply; infra/github/main.tf → github apply; infra/rundevoo-run/main.tf → rundevoo apply; lb-staging, rung2, inngest-rehearsal and git-data-root-key are negated; keyward and cla-evidence have no push apply.
- `scheduled-terraform-drift.yml` matrix: four roots (web-platform, infra/github, sentry, rundevoo-run); Inngest dispatches it twice daily (06:00Z, 18:00Z); last run 2026-12-13T18:00:34Z `success` (public API read). Its comment at the matrix says "three directories" (stale; not P4 scope).
- Guards: `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` (LIVE 9 roots + 3 generators; a flipped file fails as `stale:` until its LIVE line is deleted), `plugins/soleur/test/git-data-root-key-state-account.test.sh` (endpoint-agnostic), `plugins/soleur/test/r2-state-move.test.sh` (1457 lines, floor `print_results 1343`, the `wire:` rows pin `git-data-root-key/main.tf` endpoints.s3 to `SOLEUR_HOST`).
- `apps/web-platform/infra/r2-soleur-account.tf` and its guard `r2-soleur-account.test.sh` (G2: exactly three `cloudflare_r2_bucket` resources): the shared bucket is NOT added there (bootstrapped outside Terraform), so the guard does not change.
- `scripts/encryption-posture-ledger.json` row `r2.terraform_state_backend` (non-IaC store; evidence text names no account) and the three `_soleur` rows.
- Documentation of bucket contents: ADR-006 2026-09-09 (six objects incl. telegram orphan); M7 2026-09-22 (seven incl. git-data-root-key). Nine declared root keys today; no listing since September is in the repo, so the live set is measured at pre-flight, never assumed.
- Original bootstrap: `wrangler r2 bucket create soleur-terraform-state` by hand (archived 2026-03-21 plan step 1.2); the 2026-03-21 learning records the Terraform exception for a state bucket.

### Institutional learnings applied

- `2026-12-14-r2-p3-pilot-leak-free-mint-and-unmeasured-runbook-claims.md`: Playwright → 127.0.0.1 receiver → stdin mint; `grep -vF '36;1m'` on every `gh run view --log`; every `Expected:` line measured; grep every consumer before a revoke (`CF_API_TOKEN_R2_SOLEUR` is never revoked); the merge queue runs the full battery (ADR-276); the receipt step fills the T+30 issue date and reads it back.
- `2026-03-21-terraform-state-r2-migration.md`: bucket bootstrap is a legitimate Terraform exception; R2 must be enabled on the account first (error 10042); `rm -rf .terraform` before re-init after a backend change.
- `2026-05-09` (prd_terraform pair read-only after O5b): state writes need `TF_STATE_AWS_*`.
- Doppler branch configs do not inherit keys created after the branch; measure with `--only-names`; `doppler configs tokens --json` returns values, never print it whole; downloads use `--no-fallback`.
- Squash marker placement: the skip token on its own body line of a branch commit (squash body = `COMMIT_MESSAGES`) and in the PR body; post-merge verification of queue merges keys on `merge_group`, not `push`; never push into a queued PR.

### External references

- Cloudflare R2 create bucket: `POST /client/v4/accounts/{account_id}/r2/buckets`, body `{"name","locationHint","storageClass"}`, optional header `cf-r2-jurisdiction`, permission "Workers R2 Storage Write"; response `result` has `creation_date`, `jurisdiction`, `location`, `name`, `storage_class` (developers.cloudflare.com/api/resources/r2/subresources/buckets/methods/create/, fetched 2026-12-14). Context7 returned "Monthly quota exceeded" and was not retried; the API was verified from the vendor page instead.
- R2 data security (AES-256-GCM at rest): developers.cloudflare.com/r2/reference/data-security/ (ledger citation, not re-fetched).
- R2 keeps no object versions (#7992, ADR-006): one bad overwrite has no vendor undo.

### Related issues and PRs

#13199 (OPEN), #13201 (OPEN), #12931 (OPEN; Phase 5 merged in #13300), PR #14068 (P3, merged `0c08818`), #14104 (P3 T+30, OPEN, dated 2027-01-13), PR #14137 (this branch, draft), #10835 (web-platform drift non-zero), #7992 (no versioning), #14066/#14067 (open code-review, compliance-posture.md, unrelated).

### Collision pre-check

`bash plugins/soleur/scripts/collision-precheck.sh 13199` → `SOLEUR_COLLISION exit=10 prs=14137 foreign=1550889`: PR #14137 is this branch's own draft; pid 1550889 was another worktree's pre-push `test-all.sh` lane, unrelated.

### Phases not run

Phase 1.5/1.5b (stack-skill and community/functional discovery) found no registry analogue for an internal state-bucket account move; Phase 1.6b external research was limited to the R2 bucket API above.

## Proposed Solution

### One PR, one fence

The tooling, the nine backend flips, keyward's second edit site, the generators, the comments and the records
ship in PR #14137. The PR merges inside the fence after the copy and the revoke (P3 R2 carried forward). The
squash body carries four per-workflow skip markers, each on its own line, because this PR's paths fire four
push applies:

```text
[skip-web-platform-apply]
[skip-sentry-apply]
[skip-github-apply]
[skip-rundevoo-apply]
```

The markers go in a branch commit's body; the squash setting `COMMIT_MESSAGES` carries them into the squash
commit. They also go in the PR body. The writers are also disabled through the merge (CTO P4-9), so either
mechanism alone holds the "no apply against a half-moved state" property.

### The wrapper: `--group` (CTO P4-1, P4-2, P4-4)

`scripts/r2-state-move.sh` gains a required `--group privileged|shared` on every mode, with no default. The
privileged group is the P3 constants block, unchanged in meaning. Its suite rows re-run with
`--group privileged` and keep every verdict.

The shared group:

- bucket `soleur-terraform-state` on both hosts;
- a **copy set**: the nine root keys as literals in a fixed order (index 1-9: `web-platform/terraform.tfstate`,
  `web-platform/sentry/terraform.tfstate`, `web-platform/lb-staging/terraform.tfstate`,
  `web-platform/rung2-rehearsal/terraform.tfstate`, `web-platform/inngest-provision-rehearsal/terraform.tfstate`,
  `github/terraform.tfstate`, `rundevoo-run/terraform.tfstate`, `cla-evidence/terraform.tfstate`,
  `keyward/terraform.tfstate`). No tenant key is copied (CTO P4-20, amending P4-1, P4-2 and P4-4): any listed
  key starting with `tenants/` makes `inventory` and `copy-and-prove` stop with
  `refused reason=tenant-present count=<n>` before any tenant body is read. The broad prefix is matched, not
  the generators' slug shape, so a malformed tenant key cannot fall into `unknown`. With a count of 0 nothing
  is left behind; a count above 0 stops the fence before any mint (CLO L4);
- an **excluded set**: `{telegram-bridge/terraform.tfstate}`;
- a **native set** on the Soleur side: `{factory-orchestrator/terraform.tfstate}` (CTO P4-27, added 2026-12-14 after PR #14119 put that root's backend on the Soleur host). It is never copied, verified or deleted; the Soleur-side precondition is "untruncated and native-only" in place of `KeyCount=0`, and Guard 3 compares backend keys with the copy set plus this set;
- a per-index validator class pinned from the inventory: `populated` with one pinned address (a resource
  with no `count`/`for_each`, chosen from the root's `.tf`), or `empty` (`resources == []`);
- main pair `TF_STATE_AWS_ACCESS_KEY_ID`/`TF_STATE_AWS_SECRET_ACCESS_KEY`; legacy-read pair
  `R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID`/`_SECRET_ACCESS_KEY`;
- `--pair tier-a` (`AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`) is accepted only by `probe-legacy`,
  `inventory` and `key-prefixes` (no step runs `state-meta` under Tier-A; `key-prefixes` then prints the one Tier-A prefix; the step 5
  read of `<new_tia_prefix>` needs it).

New read-only mode `inventory --group shared --side legacy|soleur [--pair tier-a]`: one `list-type=2`
listing (refuses `IsTruncated=true`); each object body streams through the generic validator in process;
it prints, per object, `pii index=<n> count=<c>` (CTO P4-24) and `inventory index=<n> key_class=root|excluded bytes=<b> etag=<e> serial=<s>
lineage=<l> instances=<i> outputs=<o>` (`outputs` is printed, never validated: CTO DIG-1). On the Soleur side the native key prints as `inventory index=11 key_class=native`, index only, never read. Root and excluded keys are printed by index only (their names are in the repo).
A `tenants/` key is never printed, as a name or a hash; it ends the run with
`refused reason=tenant-present count=<n>` and exit 1. Any `unknown` key ends with exit 1 and
`refused reason=unknown-key`.

`copy-and-prove --group shared` checks the group preconditions first: the legacy listing equals copy set
plus excluded set exactly and is not truncated, and the Soleur listing is untruncated and native-only (CTO P4-27). Then, per index
in order, it runs P3's GET #1, validate, GET #2 piped into a PUT with `If-None-Match: *` and Content-MD5,
then a re-read. It stops at the first failure and sends no further PUT. A partial copy is never resumed: `delete-destination --group shared` applies
the P3 R4/D1/Q-D/Q-E rules per index down to a native-only listing, then a full fresh copy runs. Output: one
`copied index=<n> sha256=<64> serial=<n> lineage=<uuid> etag=<etag> instances=<n>` per object, then
`copied count=<N> manifest=<64>`. The manifest is the SHA-256 over the `LC_ALL=C`-sorted lines
`<key> <sha256> <serial> <lineage>`; it binds the key names and the exact set. CTO P4-20 keeps it: the
receipt reaches `verify` as one argument (nothing verdict-shaping is read from the environment or a file),
where per-index receipts would take 27 values. `verify --receipt-manifest <hex>` recomputes each index on
both sides, then compares the manifest. After a recopy, the newest copy's receipt (manifest and per-index
lines) replaces the earlier one everywhere: `verify`, `state-meta` and the receipt comment. `state-meta --object <n>` takes that
index's `--receipt-sha256`, `--receipt-serial` and `--receipt-lineage`.

`say` gains only the word `pii`, the fields `index` (`^[0-9]{1,3}$`), `count`, `manifest` (64 hex), `instances`, `group`, and
the reasons `unknown-key` and `tenant-present`. The runbook's progress-comment regex list grows by the same words; the suite's vocab
rows keep the runbook and `SAY_REASONS` equal.

### The bucket (CTO P4-8, CLO L1, L3, L6b, L6c)

`soleur-terraform-state` is created on the Soleur account outside Terraform: a backend bucket cannot live in
the state it holds (ruling 7279117255 item 3; the 2026-03-21 learning). It is created with
`CF_API_TOKEN_R2_SOLEUR` through `bc_curl` in `scripts/lib/bearer-curl.sh`, under `doppler run --no-fallback`.
The body is `{"name":"soleur-terraform-state","locationHint":"weur"}`, with no `cf-r2-jurisdiction` header.
The default jurisdiction is load-bearing: an `eu` bucket is served on a different S3 host. It gets its own owner go, days ahead if
wanted. GET-only posture reads follow with the same token: the bucket (location, jurisdiction, account), managed
domain disabled, zero custom domains, lifecycle rules passing the P3 D9-amended predicate, zero lock rules,
no CORS. The account is proven by the readback GET's path plus a token-verify read with the same token; anything but `66d4f93f…` stops every R2 write (CLO L1).

### Credentials (CTO P4-5)

Three mints, each on its own go, through the P3 leak-free path (Playwright in the owner's signed-in session
mints the token, then a one-shot `127.0.0.1` receiver sends the values to Doppler on stdin; no value reaches the transcript).
The receiver is the committed `scripts/r2-mint-receive.py` (CTO P4-17), so each mint go names reviewed code.

| Mint | Account, permission, scope | Lands in |
|---|---|---|
| (a) | Soleur `66d4f93f…`: Object Read & Write on `soleur-terraform-state` only | `soleur-infra-privileged/prd_r2_move_13199` `TF_STATE_AWS_*`; then `prd` by a `get \| set` pipe after T0 |
| (b) | legacy `4d5ba6f0…`: Object Read on `soleur-terraform-state` only, TTL 1 day | `prd_r2_move_13199` `R2_MOVE_13199_LEGACY_READ_*` |
| (c) | Soleur: Object Read on `soleur-terraform-state` only | `soleur/prd_terraform` `AWS_*` (overwrite, after T0) |

At T0 the owner revokes, together, the legacy token behind `prd` `TF_STATE_AWS_*` and the legacy token
behind `prd_terraform` `AWS_*`. Each is identified by matching its Doppler pair's 8-character key id
prefix to the owner's quote of the legacy token list. `CF_API_TOKEN_R2_SOLEUR` is never revoked: it is the
web-platform root's `cloudflare.r2_soleur` provider token (P3 learning item 4).

### Cutover sequence (CTO P4-9; P3 steps cited where identical)

After each step the agent posts a progress comment on #13199 built only from regex-matched fields (P3
runbook `### Progress comments`, extended with `index`, `count`, `manifest`, `instances`, `group`). It never
includes tenant key names, token ids or raw wrapper output.

**Before the fence day:**

- **P0.** Re-read the #12931 Phase 5 precondition and the latch `GIT_DATA_ROOT_STATE_MIGRATED=1` (Class R).
- **P1.** A pre-create GET of the Soleur bucket list (stop if `soleur-terraform-state` exists), then the
  bootstrap (hold), then a GET readback of the bucket and a token-verify read. Together they are the receipt
  for account, jurisdiction and location, whichever path created the bucket (the create response carries no
  account id). Then the posture reads (Class R).
- **P2.** Reads (Class R):
  - the workflow census, which confirms CENSUS;
  - the legacy lifecycle read;
  - the inventory under Tier-A;
  - the rehearsal-root class read;
  - the unpublished personal-data scan.

  Then pin into the wrapper and the suite only the stable values: each index's validator class and its
  address. Nothing tenant-related is pinned; the inventory must print no `tenant-present` refusal (CTO P4-20). A class change between P2 and the
  fence day (a rehearsal teardown, say) stops the fence; the re-pin is a reviewed branch commit and the PR's
  checks re-run. Serial, ETag, SHA-256 and `instances` are never pinned. They come from the step-0
  inventory and the copy receipt, so a legitimate apply between P2 and the fence day does not force a re-pin.
- **P3.** File the T+30 deletion issue (no go needed).
- **P5.** Mark the PR ready. Every required check is green except `sentry-destroy-required` and
  `rundevoo-destroy-required`, and each of those fails only with the init auth refusal against the Soleur
  host. Readying does not arm auto-merge. This is the documented exception to
  `wg-after-marking-a-pr-ready-run-gh-pr-merge` (P3 Q-I precedent): arming is the step 9.1 hold.

**Fence day.**

**Baseline.** The baseline is the fence day's 06:00Z drift run, whose `headSha` is recorded as the
fence-start SHA. Its four (address, action) sets come from `gh run view <id> --log | grep -vF '36;1m'`. No
separate baseline dispatch is needed, and the disable waits for that run to conclude anyway. If the run
failed or is missing, the fence does not start that day.

- **0.** Step-0 reads (Class R):
  - the precondition and the latch;
  - the P2 census grep (`## Class R Checks`) re-run on main at the fence-start SHA:
    `git grep -n -E 'terraform(\s+-chdir=\S+)?\s+init' <fence-start-sha> -- .github scripts apps plugins/soleur/skills`,
    `-backend=false` and comment lines dropped. A file outside the census classes stops the fence before
    any go: CENSUS and `scripts/r2-p4-fence.sh` change first (suite rows `CZ.*`);
  - the heartbeats `soleur-git-data-prd` plus the web-platform and inngest monitors (names read here), and
    no open web-platform or git-data Sentry alert;
  - the inventory re-run, which must print the same key set, no `refused reason=tenant-present` line and the same per-index class as P2 (its
    `instances` values feed the step 9 init proofs), and `outputs=0` on indices 3, 4 and 5: a non-zero count
    stops the fence before step 1 for a CTO ruling on that index's mapping, and the fence does not start that
    day (CTO DIG-1);
  - the owner's typed quote of the legacy R2 token list;
  - the control probes `PRD_RUN WRAP probe-legacy --group shared --expect open --reject-key-prefix <new_tfs_prefix>`
    and `TIA_RUN WRAP probe-legacy --group shared --pair tier-a --expect open --reject-key-prefix <new_tfs_prefix>`
    (a probe takes exactly one prefix flag; before mint (a) no `<new_tfs_prefix>` exists, so pass any 8
    characters that are not the loaded prefix, as the wrapper's HELP says). They print `open`, `<old_tfs_prefix>`
    and `<old_tia_prefix>`, which are then mapped to two rows of the token quote.
- **1.** Create the branch config (hold). Run the D4 token-list read (0 tokens; `prd` slugs unchanged). Then
  mints (a) and (b) (holds), each ending `ok`, mint (a) followed by its token-row quote (CTO P4-23). Then the names-only read, the D4 read again, and
  `BRANCH_RUN WRAP key-prefixes --group shared --reject-key-prefix <old_tfs_prefix>`. It prints `<new_tfs_prefix>` and `<legacy_read_prefix>`;
  the first must differ from `<old_tfs_prefix>` (D5). A mint that does not end `ok` gets one retry, the same
  act on its own go; a second failure takes the before-T0 Rollback.
- **2.** One go, `bash scripts/r2-p4-fence.sh copy <old_tfs_prefix> <new_tfs_prefix>` (CTO P4-18), which runs:
  - the no-in-flight read for CENSUS, `apply-sentry-infra.yml` and `apply-rundevoo-infra.yml`;
  - `date -u` (disable_utc);
  - disable CENSUS;
  - the no-in-flight read again (a run dispatched between the first read and the disable shows here);
  - `date -u` (copy_started);
  - `key-prefixes --reject-key-prefix <old_tfs_prefix>` and the control probe again
    (`--reject-key-prefix <new_tfs_prefix>`);
  - `copy-and-prove --group shared`.

  The `--print` listing is authoritative for the exact lines.

  **An in-flight run:** stop the chain, `gh run watch` it to conclusion, re-run the inventory (it must still
  match P2's key set and classes), and ask for a fresh go. **A copy refusal after any PUT** (`differ`, `error`, a refused reason):
  the `delete-destination` hold, then one fresh copy. A second failure takes the before-T0 Rollback or a
  CTO ruling.
- **3. T0.** The owner revokes both legacy tokens (one hold). Then the agent runs
  `bash scripts/r2-p4-fence.sh probe-revoked <old_tfs_prefix> <old_tia_prefix>`: `probe-legacy --expect
  refused --poll 300` under `prd` (`<old_tfs_prefix>`) and under Tier-A (`<old_tia_prefix>`).
  - **`STILL-OPEN` on either:** run it once more. If it is still open, the owner confirms in the dashboard
    that the named token is gone, and the agent polls once more. Still `STILL-OPEN` after that: stop for a
    CTO ruling. Do not go on until both print `refused`.
  - **One token confirmed revoked and the other still live:** stop and get a CTO ruling. Any later
    Rollback re-mints only the revoked one.
- **4.** `bash scripts/r2-p4-fence.sh verify <old_tfs_prefix> <new_tfs_prefix> <hex>` (`verify --group shared --reject-key-prefix <old_tfs_prefix> --expect-key-prefix <new_tfs_prefix> --receipt-manifest <hex>`, with the newest copy's manifest) prints `equal` on every limb and
  `listing unchanged`. On `differ`: `delete-destination`, then one fresh copy (the legacy objects are
  frozen now; P3 step 10). A second `differ` stops for a CTO ruling.
- **5.** `bash scripts/r2-p4-fence.sh overwrite-prd <old_tfs_prefix> <new_tfs_prefix> <hex>` (hold) re-runs `verify` against the step-4 manifest `<hex>`, stops on anything but `verified count=9`, then overwrites `prd` `TF_STATE_AWS_*` from the branch
  config (`get | set`) and reads the write times from `doppler activity --json`. Then mint (c) into
  `prd_terraform` `AWS_*` (hold; one retry on its own go, then the after-T0 Rollback). Then
  `TIA_RUN WRAP key-prefixes --group shared --pair tier-a` prints `<new_tia_prefix>`.
- **6.** Cross-probes, `bash scripts/r2-p4-fence.sh probe-cross <new_tfs_prefix> <new_tia_prefix> <receipt-1> ... <receipt-9>`
  (eleven arguments; each receipt is `<index>:<sha256>:<serial>:<lineage>` from the newest copy's
  `copied index=<n>` line):
  - `probe-legacy --expect refused --positive-control soleur` under `prd` and under Tier-A;
  - `state-meta --object <n>` for every index under `prd`, each printing `before-boundary`;
  - the scope probe (CTO P4-23): under `prd` (mint (a)) and under Tier-A (mint (c)), a signed `list-type=2` of
    `soleur-terraform-state-privileged` on the Soleur host is refused (401/403, with D3's `Date` check), with a
    positive control on `soleur-terraform-state`. No write probe is used.
- **7.** Teardown:
  - the owner deletes the temporary legacy token (`<legacy_read_prefix>`);
  - `bash scripts/r2-p4-fence.sh teardown-config` (hold): the D4 reads, the branch-config delete and
    `doppler run clean` (P3 runbook step 14 as corrected by this branch's P3 learning commit; the SHA is not cited because the squash replaces it);
  - a names-only listing prints only `prd`.
- **8.** Re-run the PR's two required plan checks and the `infra-validation.yml` `plan` jobs, which read
  Tier-A at init and stay red until mint (c). All pass; each one's (address, action) set equals the baseline
  for its root, which also gives a pre-merge proof for the web-platform and github roots. The PR reads CLEAN with `autoMergeRequest` null and `state` OPEN, and the GraphQL queue read
  shows no other entry that touches a census path. Every CENSUS workflow reads `disabled_manually`
  (`gh api repos/jikig-ai/soleur/actions/workflows/<file> --jq .state`). `apply-sentry-infra.yml` and
  `apply-rundevoo-infra.yml` stay enabled because their checks are required (CTO P4-6), so their skip markers
  are their only push-time defense. Before arming, the agent runs each of their kill-switch parsers (the
  `[skip-sentry-apply]` and `[skip-rundevoo-apply]` steps, extracted from the workflow files) against the
  exact squash message `gh pr view 14137 --json commits` yields, and both must print skip. The same check
  runs before a revert is merged.
- **9.** Merge and proofs. Holds: 9.1, 9.4 and 9.7, each on its own go (CTO P4-18 keeps the arm with soleur:ship); the rest are reads:
  1. arm `gh pr merge 14137 --squash --auto --match-head-commit <head_sha>` through soleur:ship (hold);
  2. the agent polls `gh pr view 14137 --json state,mergeCommit` with Monitor until MERGED, bounded by
     T0+4h30; at the bound, R-10 disarm and Rollback;
  3. reads: the squash body carries the four markers; `gh run list --commit <merge_sha> --event push` and
     `--event merge_group` show no apply run; the other push workflows' conclusions are recorded;
  4. `gh workflow enable scheduled-terraform-drift.yml` (hold; a reader);
  5. the agent dispatches the drift proof (`gh workflow run scheduled-terraform-drift.yml --ref main`, a
     plan-only reader, no go), resolves its run id as the newest `workflow_dispatch` run created after the
     dispatch time, and watches it with Monitor. It counts only if its `headSha` descends from the merge and
     `git diff --name-only <merge_sha> <headSha>` lists no path under the nine roots, `.github/actions/` or
     the drift workflow;
  6. the five local init proofs (CTO P4-7) and keyward-admin `preflight`, which must show `state.pinned true`;
  7. only when every proof passes: `bash scripts/r2-p4-fence.sh enable-staged <hex>` (hold; `<hex>` is the step-4 manifest), which enables the
     other eight CENSUS workflows, re-reads each as `active` and records enable_utc. The open PRs listed at
     step 0 get their rebase note.

  **A failed release or deploy before the enable** (CTO P4-26 (c)): as soon as the drift and init proofs pass,
  the staged enable runs at once, `apply-web-platform-infra.yml` first.

  **A proof fails** (a set differs, an init fails, `state.pinned` is false, an apply ran for the merge SHA, or
  the drift run's `headSha` check fails): leave the writers disabled, disable drift again (hold), run
  `state-meta --object <n>` for every index, and take `## Rollback` by its boundary rule.
- **10.** Post-window re-dispatch census, its re-dispatch holds and a re-run of each listed dispatcher that ran in the window. Then the receipt on #13199. Then fill the T+30 issue date and read it back.

**Bounds:**
- the latest T0 is 11:00Z;
- on the forward path, disable to last enable runs between the conclusion of the 06:00Z drift run and
  17:45Z, and the 17:45Z bound wins over the later steps;
- T0 to the last proof is at most 6 h;
- the PR is armed by T0+3h and MERGED by T0+4h30; otherwise R-10 disarm and Rollback;
- on an after-T0 Rollback, writers stay disabled past 17:45Z (Inngest's 18:00Z drift start then meets a
  disabled workflow, which is accepted) and are restored by 23:59Z;
- the 1-day TTL of the temporary token is the outer cap;
- credential rotation through `key-rotate.yml` and `inngest-key-rotate.yml` is unavailable for the whole
  window, from the disable to the staged enable (both are CENSUS writers on the web-platform root), and on
  a rollback or with the owner unreachable until the writers are restored. A rotation needed under an
  incident inside the window is an abort trigger and an owner decision, like any apply to the nine roots.

**Owner unreachable after T0** (no reply within 15 minutes of a hold's request): the agent does only what
needs no go. That is the R-10 disarm (`gh pr merge 14137 --disable-auto` plus the GraphQL read), keeping
every CENSUS writer disabled, the heartbeat reads, and a status progress comment every 30 minutes. It
mints, revokes, writes and enables nothing. The 1-day TTL does not bound that state: its expiry only kills the temporary token (b) and restores nothing, so writers stay disabled until the owner returns. This rule wins over the 23:59Z
writer-restore bound: with the owner unreachable, every CENSUS workflow, drift included, stays disabled past
23:59Z (the 18:00Z Inngest drift dispatch meets a disabled workflow), and the first reachable go restores
them through the staged enable.

**Abort triggers:**
- any incident needing an apply to one of the nine roots, or a keyward deploy (a red run of a listed dispatcher is expected, not a trigger);
- a watched heartbeat not `up`;
- an open Sentry alert on web-platform or git-data;
- any `unknown`, `differ`, `STILL-OPEN`, `UNEXPECTED-REFUSED` or unexpected wrapper line;
- a legacy listing change during the window, or an inventory key-set or class change against P2;
- a required check that is green but whose (address, action) set differs from the baseline;
- the owner unreachable;
- an unexplained red required check;
- any drift output, PR-time plan or init/plan proof that shows a create or replace of `random_password.*luks*`, or a create, update or replace of `doppler_secret.*luks*` (git_data, workspaces, workspaces_web, inngest_redis, registry); it is never applied, takes the failed-proof branch, and the rule holds after the enable until the first post-merge drift run reads clean (CTO P4-22);
- a non-zero `pii` count (CTO P4-24), which stops the fence for `soleur:legal:clo`.

**Day:** the owner's schedule call (operator class). The technical preference is the lowest-traffic UTC day
on which the owner is reachable for the whole window.

**Direction:** forward first from T0 when the last reads were `equal`/`before-boundary` and the PR is CLEAN
(P3 D7).

## Implementation Phases

### Phase A — tooling, tests first (no production meaning until the cutover)

- **A1.** Write the failing tests first in `plugins/soleur/test/r2-state-move.test.sh`: the `### Guard 2`
  mutation rows G1-G26 below, plus the P3 rows re-run with `--group privileged`. Run the suite and confirm
  each new row is RED against the unchanged wrapper (cq-write-failing-tests-before).
- **A2.** Implement `--group`, the shared constants, `inventory`, `--pair tier-a`, the copy loop, the
  manifest, `verify --receipt-manifest`, `state-meta --object`, the group `delete-destination` and the `say`
  additions in `scripts/r2-state-move.sh`. The shared validator classes are pinned to
  concrete initial values, all roots `populated` until P2 measures them; there is no tenant pin. The P2 re-pin is a
  reviewed commit on the branch.
- **A3.** Add Guard 3 (the wire) rows to the same suite. Each of the nine backends' `endpoints.s3` equals the
  wrapper's `SOLEUR_HOST`. The set of backend `key`s whose bucket is `soleur-terraform-state` equals the
  wrapper's root-key literals, in both directions. The generators' legacy host is caught by Guard 5 S3 (W4 dropped), and their Soleur host by a positive assertion that each generator heredoc's endpoint equals `SOLEUR_HOST` (a check, not a mutation row).
- **A4.** Write the mint receiver `scripts/r2-mint-receive.py` and its suite `plugins/soleur/test/r2-mint-receive.test.sh`, tests first (Guard 4; CTO P4-17).
- **A5.** Raise the suite floor `print_results <N>` and `R2SM_FLOOR_MIN` to the new assertion count.
- **A7.** Write the fence script `scripts/r2-p4-fence.sh` and its suite `plugins/soleur/test/r2-p4-fence.test.sh`,
  tests first (Guard 6; CTO P4-18). One subcommand per hold or chained read: `copy`, `probe-revoked`, `verify`, `overwrite-prd`,
  `probe-cross`, `teardown-config`, `enable-staged`, `redispatch`, each with `--print`. No merge subcommand.
- **A6.** Write the runbook section `## P4: the shared state group` in
  `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md`. It cites the shared
  model and P3 steps where identical. For each hold it shows the one-line command (a fence subcommand, a
  dashboard act, a receiver line, or one of the single-command holds the plan names verbatim: the bootstrap,
  `delete-destination`, the one recopy, and the rollback `get | set` pipes), its `Expected:` lines and its failure branches, and points at `--print`
  for the expanded commands; it never re-expands them (the script is the single copy, CTO P4-18). It extends the progress-comment regex list, adds the P4 receipt template
  with a T+30 date-fill and read-back step, and adds the group rollback. Every `Expected:` line is marked
  `Measured: <date>` or `Unmeasured until step <n>` (P3 learning).

### Phase B — flips and records (same PR)

- **B1.** Flip `endpoints = { s3 = ... }` to `https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com`
  in the nine backends, each with a one-line dated comment `# #13199 P4: Soleur account (ADR-329 amendment)`.
  Bucket, key and `use_lockfile = false` stay unchanged (CTO P4-16g). The same flip applies to the
  `data "terraform_remote_state" "sentry"` config in `apps/web-platform/infra/main.tf` (its own
  `endpoints = { s3 = ... }`, reading `web-platform/sentry/terraform.tfstate`), and its comment ("names the
  same legacy R2 endpoint (#13199 shrink list)") is reworded. Without it, a `bastion` holder plan would read
  the stale legacy sentry state through a revoked pair and fail.
- **B2.** Keyward:
  - `apps/keyward/bin/keyward-admin.ts` `STATE_ENDPOINT` gets the Soleur host;
  - `apps/keyward/infra/main.test.sh`: the `BACKEND_PINNED` `"endpoints"` entry and the mutation row 80 that
    rewrites it both get the Soleur host, keeping their built-from-adjacent-literals form (a test fixture, not
    the live-code evasion R1 rejected; CTO P4-19);
  - `apps/keyward/worker/test/account-census.test.js`, strip-then-scan (CTO P4-19, which ties to D3 and #13799
    Guard 1): for exactly `keyward-admin.ts` and `apps/keyward/infra/main.tf`, assert the literal
    `https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com` occurs exactly once, exact case, then
    remove that one occurrence before the four existing checks run unchanged (the "main Soleur account id
    appears in no surface ... except keyward-revoke.js" check included). `MAIN_ACCOUNT` is NOT added to any
    `ALLOWED_HEX`; `LEGACY_R2_ACCOUNT` leaves both files' `ALLOWED_HEX` and its `const` is deleted. New rows,
    each RED: a second URL copy, the id outside the URL, an uppercased URL, the URL in a third surface, the URL
    missing from either file. The header bullet ("the main Soleur account id appears in no surface ...") gains
    a dated P4 note citing P4-19 and D3: the state backend host is a storage location, not a deploy target;
  - `infra-parity.test.js` needs no edit, because it compares the two sites.
- **B3.** The three generators' heredoc endpoints get the Soleur host (CTO P4-11, CLO L6a).
- **B4.** `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`: `LIVE.roots` and `LIVE.generators`
  become empty arrays. `CAPS` and `P1_BASELINE` are unchanged (P7 deletes the census). The header comment
  ("A new member waits for P4 or needs a CTO ruling") and the comment above `const LIVE` ("Phases P3 and later
  delete lines from it") are reworded for an empty list, and the scan-coverage assertion
  `LIVE.roots.filter((p) => !c.scanned.includes(p))`, which an empty `LIVE` makes vacuous, reads
  `P1_BASELINE.roots` instead.
- **B5.** The six comments from #13199 comment 7674724407, worded per CTO P4-12:
  - the `apps/web-platform/infra/r2-soleur-account.tf` header;
  - `apps/web-platform/infra/infra-privileged-environment.tf` (the comment above `cloudflare_r2_bucket.terraform_state_privileged`, including "Today it sits in `soleur-terraform-state`" and "the only copy of the git-data root-key state");
  - the `cf_account_id` description in `apps/web-platform/infra/variables.tf`;
  - the comment above `variable "cf_r2_account_id"`;
  - the `r2_soleur` alias comment in `apps/web-platform/infra/main.tf`;
  - the backend comment in `apps/web-platform/infra/git-data-root-key/main.tf` ("(in IaC, until P4 moves that bucket)").

  No validation, `count`, provider or resource changes.
- **B6.** Records:
  - ADR-006 dated amendment (the shared bucket is on the Soleur account, bootstrapped outside Terraform, telegram orphan deleted at T+30);
  - ADR-329 dated note under the #13199 amendment (P4 done; P5-P7 remain);
  - ADR-341 dated note on its "State (T3, S6)" paragraph (moved without an apply, ETag pin outcome);
  - ADR-241 dated note (the Tier-A `AWS_*` and Tier-B `TF_STATE_AWS_*` pairs are Soleur-account tokens);
  - C4 `model.c4` lines for the `cloudflare` system description, the `github -> cloudflare` edge part (a)/(b) and the workspaces header edge's "Both R2 buckets ... stay on the LEGACY Cloudflare account", then regenerate `model.likec4.json` through the architecture skill's generator.
- **B7.** `scripts/encryption-posture-ledger.json` row `r2.terraform_state_backend`: the evidence names the
  Soleur account from the P4 merge, and `does_not_defend` names the new pairs (`## Encryption Posture`).
- **B8.** Legal registers per CLO L2: `knowledge-base/legal/compliance-posture.md` and
  `knowledge-base/legal/article-30-register.md`, with conditional wording and contents by class from the
  P2 inventory.
- **B9.** `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`: a dated pointer
  that `TF_STATE_AWS_*` and Tier-A `AWS_*` are Soleur-account tokens on `soleur-terraform-state` from P4.
- **B10.** GitHub records, written by the agent, with no go needed:
  - the T+30 deletion issue (gate per CTO P4-14, register step per CLO L5);
  - the register step added to #14104 (CLO L5);
  - a P6 follow-up to destroy or rescope `cla_evidence_state_write` (CTO P4-6);
  - a follow-up for a durable LUKS guard (`ignore_changes` on each LUKS `doppler_secret` value, or `prevent_destroy` on every LUKS `random_password`), outside P4's comments-only Terraform scope (CTO P4-22);
  - an Art. 30(1)(c) follow-up for the roots not recorded as activities (CLO L2).

  Each issue gets a milestone.
- **B11.** The PR body:
  - the four markers on their own lines;
  - `Ref #13199`, `Ref #12931`;
  - the Class R list;
  - the receipt link once it exists.

### Phase C — cutover (the work and ship phases, holds only)

The steps in `### Cutover sequence`, each with its hold or Class R read. Phase C starts only after Phase A and
B are pushed, reviewed and green except the two expected checks. P0-P3 record their `Checked:` lines in this
plan; before P5 the plan and the spec dir `feat-one-shot-13199-p4-shared-state/` are archived in the PR (wg-kb-artifacts-archived-in-pr) and the branch is frozen: from P5 on, `Checked:` results go only to #13199
progress comments and the PR body, never into a commit, because a push resets the queue entry and the cut. The archive is one pure-move commit pushed before P5; at the step 9.1 arm soleur:ship reads the archived plan and rulings file, its Phase 6.45 adds no commit, and `<head_sha>` is the P5 head that every step 8 check ran against (CTO ruling 2026-12-14).


## Files to Edit

- `scripts/r2-state-move.sh` — `--group`, shared constants, `inventory`, `--pair tier-a`, the copy loop, the manifest, `--object`, the group `delete-destination`, `say` additions (A2).
- `plugins/soleur/test/r2-state-move.test.sh` — Guard 2 rows G1-G26, the P3 rows under `--group privileged`, Guard 3 wire rows, the floor (A1, A3, A5).
- `knowledge-base/engineering/operations/runbooks/r2-soleur-account-move-13199.md` — `## P4: the shared state group`, the regex list, the receipt template, the group rollback (A6).
- `apps/web-platform/infra/main.tf` — backend endpoint and the `terraform_remote_state.sentry` endpoint and comment (B1); `r2_soleur` alias comment (B5).
- `apps/web-platform/infra/sentry/main.tf`, `apps/web-platform/infra/lb-staging/main.tf`, `apps/web-platform/infra/rung2-rehearsal/main.tf`, `apps/web-platform/infra/inngest-provision-rehearsal/main.tf` — backend endpoint (B1).
- `infra/github/main.tf`, `infra/rundevoo-run/main.tf`, `apps/cla-evidence/infra/main.tf`, `apps/keyward/infra/main.tf` — backend endpoint (B1).
- `apps/keyward/bin/keyward-admin.ts` — `STATE_ENDPOINT` (B2).
- `apps/keyward/infra/main.test.sh` — the pinned backend endpoint in `BACKEND_PINNED` and the split-literal mutation row 80 (B2).
- `apps/keyward/worker/test/account-census.test.js` — the strip-then-scan exemption, `ALLOWED_HEX`, the `LEGACY_R2_ACCOUNT` constant, the header (B2, CTO P4-19).
- `plugins/soleur/skills/provision-cloudflare/scripts/provision-cloudflare.sh`, `plugins/soleur/skills/provision-doppler/scripts/provision-doppler.sh`, `plugins/soleur/skills/provision-github/scripts/provision-github.sh` — heredoc endpoint (B3).
- `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` — `LIVE` emptied, its stale comments, the scan-coverage check (B4).
- `apps/web-platform/infra/r2-soleur-account.tf`, `apps/web-platform/infra/infra-privileged-environment.tf`, `apps/web-platform/infra/variables.tf`, `apps/web-platform/infra/git-data-root-key/main.tf` — comments only (B5).
- `knowledge-base/engineering/architecture/decisions/ADR-006-terraform-remote-backend-r2.md`, `ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md`, `ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`, `ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md` — dated notes (B6).
- `knowledge-base/engineering/architecture/diagrams/model.c4`, `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — C4 (B6).
- `scripts/encryption-posture-ledger.json` — `r2.terraform_state_backend` (B7).
- `knowledge-base/legal/compliance-posture.md`, `knowledge-base/legal/article-30-register.md` — CLO L2 (B8).
- `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md` — pointer (B9).

Not edited, with the reason: `apps/web-platform/infra/r2-soleur-account.test.sh` (still exactly three
buckets), `apps/keyward/worker/test/infra-parity.test.js` (compares the two edited sites),
`plugins/soleur/test/git-data-root-key-state-account.test.sh` (endpoint-agnostic), `AGENTS.rules.md` (CTO
P4-11), `apps/cla-evidence/infra/iam.tf` and `variables.tf` (P6), every workflow (no new notice, CTO P4-13).

## Files to Create

- `scripts/r2-mint-receive.py` — the one-shot mint receiver (A4, CTO P4-17).
- `plugins/soleur/test/r2-mint-receive.test.sh` — its suite (A4).
- `scripts/r2-p4-fence.sh` — the fence script, one subcommand per hold (A7, CTO P4-18).
- `plugins/soleur/test/r2-p4-fence.test.sh` — its suite (A7).

## Open Code-Review Overlap

2 open scope-outs touch these files: #14066 and #14067 (both about provider-skills documentation, matched on
`knowledge-base/legal/compliance-posture.md`). **Acknowledge:** they concern provider-skill read-only
docs, a different concern from the R2 custody bracket this plan adds. Both stay open.

## Operator Holds

<!-- lint-infra-ignore start: authorization holds required by #13199 ruling 7279117255 item 5 and hr-menu-option-ack-not-prod-write-auth; each act runs only after the owner's typed go whose message is only the exact command named here -->

A hold STANDS until the owner's typed go, whose message is only the exact command (or, for a dashboard
act, the exact act string) named below. A menu click or a bare "go" is not a go. Order follows
`### Cutover sequence`. Read-only probes are in `## Class R Checks`. Placeholders such as `<old_tfs_prefix>`,
`<old_tia_prefix>`, `<new_tfs_prefix>`, `<new_tia_prefix>`, `<legacy_read_prefix>`, `<hex>`, `<head_sha>`,
`<merge_sha>`, `<disable_utc>` and `<enable_utc>` are values printed or recorded by earlier steps (see
`### Cutover sequence`), never credentials.

A hold that chains commands is one subcommand of the committed `scripts/r2-p4-fence.sh` (CTO P4-18), so its go
is one line. The script is the only copy of the expanded commands. `bash scripts/r2-p4-fence.sh <sub> <args> --print`
prints them without running anything; the agent posts that listing (it holds no secret) with the hold request,
so the owner sees what the go authorises. The script stops at the first line outside the step's expected set,
exits non-zero and prints the step index reached; recovery goes command by command from the listing. Arming
the merge is never scripted: it stays a soleur:ship act. Dashboard acts stay dashboard acts plus the P4-17
receiver line.

Command shorthands used by the Class R reads (the script expands the same strings):

- `BRANCH_RUN` = `doppler run --no-fallback -p soleur-infra-privileged -c prd_r2_move_13199 --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY,R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID,R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY --`
- `PRD_RUN` = `doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY --`
- `TIA_RUN` = `doppler run --no-fallback -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY --`
- `WRAP` = `/usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p scripts/r2-state-move.sh`
- `CENSUS` = `apply-web-platform-infra.yml apply-deploy-pipeline-fix.yml apply-github-infra.yml inngest-provision-rehearsal.yml git-data-rung2-rehearsal.yml cf-lb-overlay.yml key-rotate.yml inngest-key-rotate.yml scheduled-terraform-drift.yml` (confirmed by the census read in `## Class R Checks`; a changed list changes this string and the script before any go)

Forward path:

- Hold: Operator-authorizes: the bucket bootstrap, after the latch read prints 1 and the pre-create GET (Class R) shows no bucket named soleur-terraform-state: doppler run --no-fallback -p soleur-r2-account-tokens -c prd --only-secrets CF_API_TOKEN_R2_SOLEUR -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 /usr/bin/bash --noprofile --norc -p -c 'source scripts/lib/bearer-curl.sh && bc_curl r2-bootstrap "Authorization:Bearer :CF_API_TOKEN_R2_SOLEUR" -- -sS --max-time 30 -X POST -H "Content-Type: application/json" --data-raw "{\"name\":\"soleur-terraform-state\",\"locationHint\":\"weur\"}" https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/r2/buckets | jq -c "{success, errors: [.errors[]?.code], name: .result.name, location: .result.location, jurisdiction: .result.jurisdiction}"'. Expected: success true, name soleur-terraform-state, jurisdiction default, location WEUR (or the API's casing of it). On a 409 (already exists): stop for a CTO ruling. On a 403-class error: stop; the fallback is the owner's dashboard create with the same name and hint, on its own go naming it. Either path is followed by the GET readback and the token-verify read (Class R), which are the receipt.
- Hold: Operator-authorizes: doppler configs create --environment prd --name prd_r2_move_13199 -p soleur-infra-privileged (step 1, before mints a and b; the D4 token-list read follows at once and again after the mints).
- Hold: Operator-authorizes: mint (a): in the owner's signed-in dashboard on account 66d4f93f7397f196544e9fe84c3557c2, R2 > Manage API tokens > Create Account API token, Object Read & Write, bucket soleur-terraform-state only, no TTL; values delivered by python3 -I scripts/r2-mint-receive.py TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY soleur-infra-privileged prd_r2_move_13199. Runs after the branch-config create. Expected: ok. Not ok: the same act once more on its own go; a second failure takes the before-T0 Rollback.
- Hold: Operator-authorizes: mint (b): in the owner's signed-in dashboard on account 4d5ba6f096b2686fbdd404167dd4e125, Object Read, bucket soleur-terraform-state only, TTL 1 day; values delivered by python3 -I scripts/r2-mint-receive.py R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY soleur-infra-privileged prd_r2_move_13199. Expected: ok. Not ok: once more on its own go, then the before-T0 Rollback.
- Hold: Operator-authorizes: bash scripts/r2-p4-fence.sh copy <old_tfs_prefix> <new_tfs_prefix> . It runs, in order: the no-in-flight read for CENSUS, apply-sentry-infra.yml and apply-rundevoo-infra.yml; date -u (disable_utc); disable each CENSUS workflow; the no-in-flight read again; date -u (copy_started); BRANCH_RUN WRAP key-prefixes --group shared --reject-key-prefix <old_tfs_prefix>; the step-0 control probe (PRD_RUN WRAP probe-legacy --group shared --expect open --reject-key-prefix <new_tfs_prefix>); BRANCH_RUN WRAP copy-and-prove --group shared --reject-key-prefix <old_tfs_prefix> --expect-key-prefix <new_tfs_prefix>. Runs only after the posture reads, the inventory re-run, the control probes and the PR conditions are Checked, and only after the 06:00Z drift run has concluded. Expected: one copied index=<n> line per pinned index, copied count=<N> manifest=<hex>, every limb equal, the Soleur listing equal to the copy set, the legacy listing unchanged.
  Gate: no-inflight-run CENSUS apply-sentry-infra.yml apply-rundevoo-infra.yml
- Hold: Operator-authorizes: T0, in the owner's signed-in dashboard on account 4d5ba6f096b2686fbdd404167dd4e125, delete the token whose access key id starts <old_tfs_prefix> and the token whose access key id starts <old_tia_prefix>. Runs after verify-ready reads (PR conditions, heartbeats). This starts the window.
- Hold: Operator-authorizes: only if copy-and-prove refuses after any PUT, or verify prints differ, or on a rollback branch while the branch config exists: BRANCH_RUN WRAP delete-destination --group shared --reject-key-prefix <old_tfs_prefix> --expect-key-prefix <new_tfs_prefix> , then (on a copy refusal or differ only) BRANCH_RUN WRAP copy-and-prove --group shared --reject-key-prefix <old_tfs_prefix> --expect-key-prefix <new_tfs_prefix> once, on its own go; its receipt replaces the earlier one; a second failure stops for Rollback or a CTO ruling.
- Hold: Operator-authorizes: after verify prints equal: bash scripts/r2-p4-fence.sh overwrite-prd <old_tfs_prefix> <new_tfs_prefix> <hex> . It re-runs verify against the step-4 manifest and stops on anything but verified count=9, then pipes TF_STATE_AWS_ACCESS_KEY_ID and TF_STATE_AWS_SECRET_ACCESS_KEY from prd_r2_move_13199 into prd (get --plain | set --silent, output discarded), then reads the two write times from doppler activity --json.
- Hold: Operator-authorizes: mint (c): in the owner's signed-in dashboard on account 66d4f93f7397f196544e9fe84c3557c2, Object Read, bucket soleur-terraform-state only, no TTL; values delivered by python3 -I scripts/r2-mint-receive.py AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY soleur prd_terraform. Expected: ok. Not ok: once more on its own go, then the after-T0 Rollback.
- Hold: Operator-authorizes: in the owner's signed-in dashboard on account 4d5ba6f096b2686fbdd404167dd4e125, delete the temporary Object Read token whose access key id starts <legacy_read_prefix>.
- Hold: Operator-authorizes: bash scripts/r2-p4-fence.sh teardown-config . It runs the D4 reads, doppler configs delete prd_r2_move_13199 -p soleur-infra-privileged --yes , then doppler run clean.
- Hold: Operator-authorizes: after every hold above has its done-evidence in a progress comment, after the step 8 reads, and after soleur:ship's review-evidence arm check and the GraphQL queue read, through soleur:ship: gh pr merge 14137 --squash --auto --match-head-commit <head_sha> . The go cites the T+30 deletion issue number. The MERGED poll, the marker read and the no-apply read that follow are reads, not holds.
- Hold: Operator-authorizes: after MERGED, the four markers and no apply for the merge SHA: gh workflow enable scheduled-terraform-drift.yml (a reader; the post-merge drift proof needs it enabled).
- Hold: Operator-authorizes: only when the drift proof, the five init proofs and keyward-admin preflight all passed: bash scripts/r2-p4-fence.sh enable-staged <hex> . It enables the eight other CENSUS workflows, re-reads each as active, then records date -u (enable_utc).
- Hold: Operator-authorizes: on a failed proof, an apply run for the merge SHA, or a drift run whose headSha check fails: gh workflow disable scheduled-terraform-drift.yml , then stop for the Rollback boundary read.
- Hold: Operator-authorizes: once the post-window re-dispatch census lists the push-triggered workflows whose push runs were lost: bash scripts/r2-p4-fence.sh redispatch <workflow-file>... (CTO P4-25). Workflow names, de-duplicated, never a sha; each is dispatched once with --ref main after `git ls-remote origin refs/heads/main` captures main HEAD, and the run's headSha must equal it. Dispatch-only workflows (rehearsals, cf-lb-overlay) are never re-dispatched.

Rollback path (`## Rollback` names which branch uses which):

- Hold: Operator-authorizes: on an after-T0 rollback before the teardown, each re-mint on its own go and only for a token that was revoked: (i) if the legacy token behind prd TF_STATE_AWS_* was revoked: on account 4d5ba6f096b2686fbdd404167dd4e125, Object Read & Write, bucket soleur-terraform-state only, no TTL, delivered by python3 -I scripts/r2-mint-receive.py TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY soleur-infra-privileged prd ; (ii) if the legacy token behind prd_terraform AWS_* was revoked: on account 4d5ba6f096b2686fbdd404167dd4e125, Object Read, bucket soleur-terraform-state only, no TTL, delivered by python3 -I scripts/r2-mint-receive.py AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY soleur prd_terraform .
- Hold: Operator-authorizes: on an after-T0 rollback after the teardown (CTO P4-21): doppler configs create --environment prd --name prd_r2_move_13199 -p soleur-infra-privileged (skipped if it still exists), then, on its own go, the legacy re-mint into it: on account 4d5ba6f096b2686fbdd404167dd4e125, Object Read & Write, bucket soleur-terraform-state only, no TTL, delivered by python3 -I scripts/r2-mint-receive.py R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY soleur-infra-privileged prd_r2_move_13199 .
- Hold: Operator-authorizes: on an after-T0 rollback after the teardown, after delete-destination printed listing empty side=soleur: doppler secrets get R2_MOVE_13199_LEGACY_READ_ACCESS_KEY_ID --plain -p soleur-infra-privileged -c prd_r2_move_13199 | doppler secrets set TF_STATE_AWS_ACCESS_KEY_ID -p soleur-infra-privileged -c prd --silent >/dev/null && doppler secrets get R2_MOVE_13199_LEGACY_READ_SECRET_ACCESS_KEY --plain -p soleur-infra-privileged -c prd_r2_move_13199 | doppler secrets set TF_STATE_AWS_SECRET_ACCESS_KEY -p soleur-infra-privileged -c prd --silent >/dev/null . Re-mint (ii) above, if the Tier-A token was revoked, comes earlier on this branch: on its own go, before the revert and before delete-destination (CTO P4-28).
- Hold: Operator-authorizes: on a rollback branch, after the Soleur side reads listing empty side=soleur and the legacy tokens are restored: in the owner's signed-in dashboard on account 66d4f93f7397f196544e9fe84c3557c2, delete the token whose access key id starts <new_tfs_prefix> (mint a) and, if minted, the token whose access key id starts <new_tia_prefix> (mint c); then doppler configs delete prd_r2_move_13199 -p soleur-infra-privileged --yes if it exists, and the temporary legacy token (<legacy_read_prefix>) if it is still alive, each on its own go.
- Hold: Operator-authorizes: on a rollback branch after MERGED only: gh pr create --base main --head revert-14137 --title "Revert #13199 P4 backend flip" --body-file <body> (a git revert of the merge commit whose commit body carries the four markers, each on its own line), then, after the kill-switch parser check, gh pr merge <revert_pr> --squash --auto --match-head-commit <revert_head_sha>, waiting for MERGED.

Standing and later:

- Hold: Operator-reserved: stay reachable from the first mint until the last proof of step 9 or a completed Rollback, and run no local terraform against any of the nine roots from the disable until the enable: no keyward-admin deploy, apps/cla-evidence/infra/bootstrap.sh, apps/web-platform/scripts/bootstrap-live-verify.sh, scripts/capture-bastion-host-key.sh, scripts/lib/doppler-read.sh tfapply, nor the provision skills. After the enable, each of them runs `rm -rf <root>/.terraform` before its first init (the runbook note names them all).
- Hold: Operator-authorizes (T+30 issue, not this PR): the deletion issue's own temporary legacy mint and delete of the copy set plus telegram-bridge/terraform.tfstate, after its gate passes (CTO P4-14).

<!-- lint-infra-ignore end -->

## Class R Checks

The agent runs each read and rewrites the line as `Checked: <UTC date> <output>`; the PR body carries this
list. An `Unverified:` line blocks the act after it. Once the branch is frozen (Phase C), the rewrite goes to
the PR body and a progress comment only, never to a commit.

- Checked: 2026-12-14 #12931 Phase 5 merged (PR #13300, `78c7e12c2d`); `cf-account-migration-complete.sh` absent on origin/main. Re-read at P0 and step 0: `git ls-tree -r origin/main --name-only | grep -c cf-account-migration-complete` prints 0. P0 re-read 2026-12-14T09:36:49Z at origin/main `1544eb3e92`: prints 0.
- Checked: 2026-12-14 `gh api repos/jikig-ai/soleur/actions/variables/GIT_DATA_ROOT_STATE_MIGRATED --jq .value` prints 1. Re-read before the bootstrap and at step 0 (CTO P4-16a). P0/pre-bootstrap re-read 2026-12-14T09:36:49Z: prints 1.
- Checked 2026-12-14 at origin/main `1544eb3e92` (P2): every hit matches the classes below; `tf-init-retry.sh` is called only by `apply-web-platform-infra.yml`; `kr_tf` only by `key-rotate.yml`, `inngest-key-rotate.yml`, `scripts/key-rotate.sh` and `scripts/inngest-key-rotate.sh`; 28 infra-credentials loaders. P2 census: `git grep -n -E 'terraform(\s+-chdir=\S+)?\s+init' -- .github scripts apps plugins/soleur/skills`, lines with `-backend=false` and comment lines dropped, gives these files (measured 2026-12-14), each classed:
  - CENSUS (disabled): `apply-web-platform-infra.yml` (also the only caller of `.github/scripts/tf-init-retry.sh`), `apply-deploy-pipeline-fix.yml`, `apply-github-infra.yml`, `inngest-provision-rehearsal.yml`, `git-data-rung2-rehearsal.yml`, `cf-lb-overlay.yml`, `scheduled-terraform-drift.yml`, plus two writers the YAML grep cannot see because their init and apply run inside a script through `kr_tf`: `key-rotate.yml` (`scripts/key-rotate.sh`) and `inngest-key-rotate.yml` (`scripts/inngest-key-rotate.sh`), both on the web-platform root (P4-6 rule; architecture review). The census therefore also follows every `scripts/*.sh` a workflow runs: the scripts that run `terraform init` or `apply` and are called from a workflow are measured as `key-rotate.sh` and `inngest-key-rotate.sh` (`scripts/followthroughs/moved-block-wedge-5887.sh` is only named in an `apply-deploy-pipeline-fix.yml` comment and calls `gh run list`); the rest named by the sweep run no backend init (`check-cloudflare-token-drift.sh` checks bearer tokens; the sentry scripts print `terraform state list` advice only);
  - enabled with skip markers: `apply-sentry-infra.yml`, `apply-rundevoo-infra.yml` (required checks, CTO P4-6);
  - excluded: `apply-git-data-root-key.yml` (privileged bucket, not this group); `bastion-host-create.yml` and `bastion-host-replace.yml` (`workflow_call`-only from `apply-web-platform-infra.yml`); `workspaces-luks-recut.yml` (exits before its init; re-read at P2); `infra-validation.yml` (`plan` is pull_request-only and Tier-A read; re-run at step 8); `scheduled-zot-restart-loop.yml` (read 2026-12-14: no `terraform` command, no `init`, no `TF_STATE_AWS_*` and no `infra-credentials` load; its only `terraform` tokens are a comment naming `scheduled-terraform-drift.yml` and issue-body text, and its `gh workflow run apply-web-platform-infra.yml` lines are printed remediation text for a human, not executed dispatches); `.github/actions/infra-credentials/action.yml` (its match is an output's description text; it runs no `terraform`);
  - attended, under the Operator-reserved hold: `apps/keyward/bin/keyward-admin.ts`, `apps/cla-evidence/infra/bootstrap.sh`, `apps/web-platform/scripts/bootstrap-live-verify.sh`, `scripts/capture-bastion-host-key.sh`, the three provision scripts;
  - non-production (tests, fixtures, docs): every `*.test.sh`, `*.test.js`, `.github/scripts/test/*`, `apps/web-platform/test/fixtures/destroy-ask-corpus.json`, `apps/web-platform/infra/sentry/README.md`, `plugins/soleur/skills/{deploy/references/hetzner-setup.md,review/SKILL.md,work/SKILL.md}`.
  The 14 other workflows that load `.github/actions/infra-credentials` run no `terraform` command in YAML (`grep -cE` per file prints 0); the two of them that run a backend through a script are the two added above. A file outside these classes, or a class change, changes CENSUS and the fence script before any go.
- Checked 2026-12-14 at origin/main `6cf89f6342` (the P2 census re-run after merging main): one new hit, `plugins/soleur/skills/provider-skills/SKILL.md` (#14117), agent guidance that names `terraform init` for a user's own Azure or Terraform project and runs nothing against this group; classed non-production (doc), suite row `CZ.classified`. The `jump-drain-keeper` workflow and script (#14048) print no hit.
- Checked 2026-12-14 at origin/main `1544eb3e92` (P2): the only executed dispatches are `apply-delivery-gap-follower.yml`, `registry-host-replace-dispatch.yml` and `scheduled-marketplace-drift.yml`; every other hit is an echo, printf, comment or string. P2 dispatcher list: automated jobs that dispatch a CENSUS workflow, from `git grep -n -E 'gh workflow run (<CENSUS alternation>)' -- .github scripts`, measured 2026-12-14 as `scheduled-marketplace-drift.yml` (schedule, dispatches `apply-github-infra.yml`), `apply-delivery-gap-follower.yml` (`workflow_run`, dispatches `apply-deploy-pipeline-fix.yml`) and `registry-host-replace-dispatch.yml` (push, dispatches `apply-web-platform-infra.yml` only on `deliver=true`). During the window their dispatch meets a disabled workflow and goes red: that red is expected, not an abort trigger. Each one that ran in the window is re-run after the enable (listed in the re-dispatch census comment).
- Unverified: step 0: `gh pr list --state open --json number,files` lists the open PRs touching `apps/web-platform/infra/sentry/` or `infra/rundevoo-run/`. Their required plan check goes red from T0 (the legacy Tier-A token is revoked) and stays red after step 5 (Tier-A is the Soleur pair, their branch still names the legacy host) until they rebase onto the merge; after the merge the agent comments a rebase note on each.
- Checked: 2026-12-14T09:36:58Z P1 pre-create read: the GET of `/accounts/66d4f93f7397f196544e9fe84c3557c2/r2/buckets` through `bc_curl` lists no bucket named `soleur-terraform-state` (success true; three buckets: `soleur-terraform-state-privileged`, `soleur-workspaces-luks-header`, `soleur-workspaces-luks-header-web`).
- Checked 2026-12-14T09:45:25Z: success true, name `soleur-terraform-state`, location WEUR, jurisdiction `default`, storage_class Standard (bootstrap create at 09:45:11Z on the owner's typed go, after a latch re-read at 09:45:09Z printing 1). P1 readback: a GET of `/accounts/66d4f93f7397f196544e9fe84c3557c2/r2/buckets/soleur-terraform-state` returns the bucket, and the readback is the receipt.
- Checked 2026-12-14T09:46:28Z (CLO L1, CTO P4-8): the bootstrap receipt's account is `66d4f93f7397f196544e9fe84c3557c2` and jurisdiction `default`. The create response carries no account id, so the account is proven by three reads through `bc_curl` with the same token: (a) the readback GET on `/accounts/66d4f93f7397f196544e9fe84c3557c2/r2/buckets/soleur-terraform-state` returned success true, name `soleur-terraform-state`, location WEUR, jurisdiction `default`; (b) `GET /user/tokens/verify` (the token is user-owned; `/accounts/66d4f93f7397f196544e9fe84c3557c2/tokens/verify` returns error 1000 for a user-owned token by design) returned `.result.status` `active`, expires_on 2027-03-02T00:00:00Z; (c) `GET /accounts/66d4f93f7397f196544e9fe84c3557c2` returned `.result.name` `Soleur`. ok.
- Checked 2026-12-14, after the 09:45:25Z readback: location WEUR; managed domain `enabled: false`; zero custom domains; lifecycle exactly the default multipart-abort rule (maxAge 604800, no delete or storage-class transition); zero lock rules; CORS none (error 10059 "The CORS configuration does not exist."). Posture, GET-only with `CF_API_TOKEN_R2_SOLEUR` through `bc_curl`, on `/accounts/66d4f93f7397f196544e9fe84c3557c2/r2/buckets/soleur-terraform-state`: the bucket (location recorded for the registers), `/domains/managed` `enabled: false`, `/domains/custom` zero domains, `/lifecycle` empty or exactly the default multipart-abort rule, `/lock` zero rules, `/cors` none. Paths are confirmed against developers.cloudflare.com at work time. Precedes the copy go and is repeated in the T+30 issue (lifecycle).
- Checked 2026-12-14T09:46:51Z (`CF_API_TOKEN_R2`): location WEUR, jurisdiction `default`, lifecycle exactly the default multipart-abort rule, zero lock rules. P2 legacy lifecycle on `soleur-terraform-state` (account `4d5ba6f096b2686fbdd404167dd4e125`) passes the same predicate, so the rollback copy survives to T+30.
- Unverified: after each Soleur mint and before its value is used, the owner's typed quote (or an agent read of the token row in the owner's signed-in session, navigation only) of the token row: mint (a) Object Read & Write, mint (c) Object Read only, bucket `soleur-terraform-state` only, no TTL. Any other permission or scope stops the fence and the owner re-mints (CTO P4-23, mirroring P3 Q-B).
- Unverified: step 6 scope probe: the mint (a) and mint (c) pairs are each refused a listing of `soleur-terraform-state-privileged` and answer on `soleur-terraform-state` (CTO P4-23).
- Unverified: the owner's typed quote of the legacy R2 token list (name, permission, bucket, TTL only), showing the Tier-A token as Object Read, `cla_evidence_state_write` as a known residual, and no other token with write on the bucket beyond `CF_API_TOKEN_R2` and account-admin tokens. Each Doppler pair's 8-character prefix is mapped to a row.
- Checked 2026-12-14T10:17:20Z (P2, after the P2 re-pin commit): `loaded key_prefix=0d9d3106`, rc 0; indices 1-9 `key_class=root`, index 10 `key_class=excluded`, no unknown-key, tenant-present, absent or validator refusal; serials 2973, 188, 4, 151, 28, 43, 1, 3, 1, 2, equal to the 09:47:15Z read. Step 0 re-runs it; "the same" there means the same key set, index-to-`key_class` map and pin result with no refusal, while serials may move (a legitimate apply between P2 and step 0 is not a mismatch). TIA_RUN WRAP inventory --group shared --side legacy --pair tier-a prints the nine root indices, 1 excluded, zero unknown, and no `refused reason=tenant-present` line. Run at P2 and at step 0 with an equal result. A `tenant-present` refusal stops the fence for the CLO (CLO L4, CTO P4-20).
- Checked 2026-12-14 (code history, the pre-P5 evidence for CTO DIG-1): `git log origin/main --oneline -G '^output "'` over `apps/web-platform/infra/{lb-staging,rung2-rehearsal,inngest-provision-rehearsal}` prints no commit, so no output block has ever existed in roots 3-5; step 0 expects `outputs=0` there.
- Checked 2026-12-14T10:17:20Z (P2): `pii index=<n> count=0` for all ten indices. The 09:47:15Z read printed `pii index=1 count=1`; the CLO-authorised session-only diagnostic classified it as a vendor system address (a DMARC report mailbox), disposition (a): exactly `dmarc.postmarkapp.com` was added to `PII_ALLOW_DOMAINS`; suite rows G25-dmarc (count 0) and G25-dmarc-lookalike, -parent and -nodot (`…com.example`, the parent domain and a no-dot suffix, each count 1) pin the boundary. The same inventory prints `pii index=<n> count=0` for every index (CTO P4-24: email-shaped strings whose domain is not on the wrapper-pinned allowlist (operator domains plus the CLO-allowed vendor mailbox domain), counted in process; no match, offset or context byte is printed and no body touches disk). A non-zero count stops the fence for `soleur:legal:clo` (CLO L2). Residual: names, IPs and other non-email personal data are not detected, nor an address hidden in an allowlisted address's local part (`a=b.example@dmarc.postmarkapp.com`); the real Postmark local part is an opaque token.
- Checked (Class R, 2026-12-14T10:18Z, metadata only, CTO P4-22): latest config-log entry per LUKS secret: soleur/prd_git_data S5gKwQsThn2CdcRMAtJ3bdj8 2026-12-12T23:15:32.897Z; prd_workspaces_luks XAWZ3DlClOAmJgG4wp1z1fS1 2026-12-12T23:15:32.915Z; prd_workspaces_luks_web jFabsX6C28zKAM6NaZEAUUwL 2026-12-12T23:15:32.919Z; soleur-inngest/prd Y7FfpMSzyrnqhIVXE6n0WxfF 2026-12-08T17:56:48.567Z (log holds >=88 days); soleur-registry/prd REGISTRY_LUKS_KEY: no log entries visible, latest entry id = none (config created 2026-07-07T13:39:08Z, before the ~88-day window; the window is unverified, inferred), so Doppler keeps no earlier version of it, and its fallback is random_password.registry_luks in state index 1 (the Soleur copy, plus the legacy copy kept to T+30, CTO P4-14); the guard that matters is still the never-apply rule on random_password.*luks* / doppler_secret.*luks*, checked on every plan output. Step 0 repeats the read. P2 and step 0: for each LUKS-backed Doppler secret (`GIT_DATA_LUKS_KEY` in `soleur/prd_git_data`, `WORKSPACES_LUKS_KEY` in `prd_workspaces_luks`, and the workspaces_web, inngest_redis and registry analogues; names confirmed against the `doppler_secret` resources at P2), the config log's latest entry id and time are recorded (metadata only, never a value), and Doppler's retention of prior versions is confirmed (CTO P4-22).
- Checked 2026-12-14 (P2): indices 3, 4 and 5 read `resources == []` (serials 4, 151, 28) and are re-pinned `empty` in `SHARED_VALIDATORS`; index 8 holds `cloudflare_api_token.cla_evidence_object_write`, `cloudflare_api_token.cla_evidence_state_write` and a data source but no `cloudflare_r2_bucket.cla_evidence` (the bucket resource in `bucket.tf` is not in state), so it is re-pinned `populated cloudflare_api_token.cla_evidence_object_write`. P2: each rehearsal or staging root (indices 3, 4, 5) inventories as `empty`, or a ruling pins it `populated` (CTO P4-4).
- Unverified: the baseline: the fence day's `scheduled-terraform-drift.yml` run created at or after 06:00Z has `conclusion` success before the disable go. Its `headSha` is recorded as the fence-start SHA, and its four (address, action) sets are recorded.
- Unverified: step 0 heartbeats: Better Stack `GET https://uptime.betterstack.com/api/v2/heartbeats` and `/monitors` through `scripts/lib/bearer-curl.sh` with `BETTERSTACK_API_TOKEN_READONLY` from `soleur/prd_terraform`, projected to name, status and paused. `soleur-git-data-prd` and the web-platform and inngest monitors read `up`. No open Sentry issue alert on web-platform or git-data (Sentry API read). Repeated before every step from T0 to the last proof.
- Unverified: step 5: TIA_RUN WRAP key-prefixes --group shared --pair tier-a prints <new_tia_prefix>, and it differs from <old_tia_prefix>.
- Unverified: after the branch config is created, `doppler configs tokens -p soleur-infra-privileged -c prd_r2_move_13199 --json | jq 'length'` prints 0 and the `prd` token slugs are unchanged (P3 D4).
- Unverified: `doppler secrets -p soleur-infra-privileged -c prd_r2_move_13199 --only-names` lists the four names, and the receiver's readback printed ok for each (32/64).
- Unverified: BRANCH_RUN WRAP key-prefixes --group shared --reject-key-prefix <old_tfs_prefix> prints two different prefixes, <new_tfs_prefix> then <legacy_read_prefix>; the first differs from <old_tfs_prefix> (D5).
- Unverified: step 0 controls: PRD_RUN WRAP probe-legacy --group shared --expect open --reject-key-prefix <new_tfs_prefix> prints open and <old_tfs_prefix>; TIA_RUN WRAP probe-legacy --group shared --pair tier-a --expect open --reject-key-prefix <new_tfs_prefix> prints open and <old_tia_prefix>. A probe takes exactly one prefix flag; before mint (a) pass any 8 characters that are not the loaded prefix.
- Unverified: `gh pr view 14137 --json isDraft,mergeStateStatus,headRefOid,autoMergeRequest,state` reads isDraft false, autoMergeRequest null, state OPEN; required checks are green except `sentry-destroy-required` and `rundevoo-destroy-required`, each failing at init with the auth refusal (P5, and again before T0).
- Unverified: after T0, run as `bash scripts/r2-p4-fence.sh probe-revoked <old_tfs_prefix> <old_tia_prefix>`: PRD_RUN WRAP probe-legacy --group shared --expect refused --expect-key-prefix <old_tfs_prefix> --poll 300 and TIA_RUN WRAP probe-legacy --group shared --pair tier-a --expect refused --expect-key-prefix <old_tia_prefix> --poll 300 both print refused.
- Unverified: `bash scripts/r2-p4-fence.sh verify <old_tfs_prefix> <new_tfs_prefix> <hex>`, which runs BRANCH_RUN WRAP verify --group shared --reject-key-prefix <old_tfs_prefix> --expect-key-prefix <new_tfs_prefix> --receipt-manifest <hex> prints equal on every limb and listing unchanged.
- Unverified: after the overwrite and mint (c), run as `bash scripts/r2-p4-fence.sh probe-cross <new_tfs_prefix> <new_tia_prefix> <receipt-1> ... <receipt-9>` (eleven arguments; each receipt is `<index>:<sha256>:<serial>:<lineage>` from the newest copy's `copied index=<n>` line): PRD_RUN WRAP probe-legacy --group shared --expect refused --expect-key-prefix <new_tfs_prefix> --positive-control soleur and TIA_RUN WRAP probe-legacy --group shared --pair tier-a --expect refused --expect-key-prefix <new_tia_prefix> --positive-control soleur print refused.
- Unverified: for each index n: PRD_RUN WRAP state-meta --group shared --side soleur --object <n> --expect-key-prefix <new_tfs_prefix> --receipt-sha256 <hex> --receipt-serial <s> --receipt-lineage <l> prints before-boundary.
- Unverified: the write times of the two overwrites come from `doppler activity --json` (P3 learning item 6).
- Unverified: `doppler configs -p soleur-infra-privileged --json | jq -r '.[].name'` prints only prd after the teardown.
- Unverified: the PR's re-run sentry and rundevoo plan checks and the `infra-validation.yml` `plan` job pass, the two required ones with (address, action) sets equal to the baseline, so `mergeStateStatus` reads CLEAN; the GraphQL `mergeQueue` read shows no other entry touching a census path.
- Unverified: post-merge, for each of cla-evidence, keyward, inngest-provision-rehearsal, lb-staging, rung2-rehearsal from the merge commit with TIA_RUN: `terraform -chdir=<root> init -input=false -lockfile=readonly` exits 0 after `rm -rf <root>/.terraform`; `terraform -chdir=<root> state list` contains the index's pinned validator address (for a `populated` root) and its line count equals the inventory `instances`.
- Unverified: step 8: `gh api repos/jikig-ai/soleur/actions/workflows/<file> --jq .state` prints `disabled_manually` for every CENSUS file; each kill-switch parser (the `[skip-sentry-apply]` and `[skip-rundevoo-apply]` steps extracted from the workflow files) prints skip on the squash message `gh pr view 14137 --json commits` yields.
- Unverified: step 9.3: the squash body of `<merge_sha>` carries the four markers, each on its own line; `gh run list --commit <merge_sha> --event push` and `--event merge_group` list no apply workflow run.
- Unverified: step 9.5: the drift proof run (id resolved as the newest `workflow_dispatch` run after the dispatch time) has `conclusion` success, `git merge-base --is-ancestor <merge_sha> <headSha>` exits 0, and `git diff --name-only <merge_sha> <headSha>` lists no path under the nine roots, `.github/actions/` or the drift workflow.
- Unverified: step 9.7: after `enable-staged`, every CENSUS file reads `active`.
- Unverified: before the arm hold (CTO P4-26 (a)): a read of `web-platform-release.yml`, `reusable-release.yml`, the ci-deploy webhook path and every script they call records that rolling back a bad deploy needs no CENSUS workflow (no `gh workflow run` of, or dependency on, an apply workflow). If it does not, the arm waits for a ruling.
- Unverified: keyward-admin `preflight` shows `state.pinned true`; if the keyward ETags differed in the receipt, the recovery is recorded (CTO P4-10).
- Unverified: the post-window re-dispatch census: `gh api --paginate 'repos/jikig-ai/soleur/commits?sha=main&since=<disable_utc>&until=<enable_utc>' --jq '.[].sha'`, then `gh api repos/jikig-ai/soleur/commits/<sha> --jq '.files[].filename'` for each, matched against each CENSUS and skip-marked workflow's push `paths:`. P4's own merge SHA is excluded (its markers skip it on purpose).
- Unverified: the T+30 issue body after the date fill: `gh issue view <n> --json body --jq .body` contains the filled date literal from the receipt exactly once (`grep -cF '<date>'` prints 1) and `grep -c '<receipt'` prints 0.

## Rollback

Ruled by CTO agent, 2026-12-14 (P4-10), carrying P3 F9/Q1/Q4/R4/D1/D6/D7/R-10 forward (P3 R-9's dashboard-delete identity check has no use: CTO P4-21 removed the dashboard deletes).

Every branch starts with the R-10 disarm: `gh pr merge 14137 --disable-auto`, then a GraphQL read of `state`,
`autoMergeRequest` and `mergeQueueEntry`, then `dequeuePullRequest` if queued. `MERGED` takes the revert
path. An unreadable answer never counts as `OPEN`.

Every branch ends, in order:
1. The Soleur side emptied of the copy set by `delete-destination --group shared` under the branch config
   (hold). It ends with `listing empty side=soleur`, meaning an untruncated listing whose only keys are native
   (`factory-orchestrator/terraform.tfstate`, CTO P4-27). Never delete a native key, by hand or in the
   dashboard. If a native key that step 0 listed is missing, stop for a ruling. (CTO P4-28; no dashboard
   object delete is used, CTO P4-21.)
2. The deletion of the Soleur tokens from mints (a) and (c), after the legacy tokens are restored (hold).
3. The deletion of the branch config and of the temporary legacy token from mint (b), if still alive (holds).
   A legacy token re-minted on a rollback branch is never deleted: it is the restored production pair.
4. The staged enable: the drift enable (hold), a drift run whose four sets equal the baseline, then
   `bash scripts/r2-p4-fence.sh enable-staged rollback` (hold), which records enable_utc.
5. The post-window re-dispatch census, its re-dispatch holds, and a re-run of each listed dispatcher that ran
   in the window.

- **Before T0:** nothing production-affecting has happened (arming is the step 9.1 hold, so nothing has merged).
  The branch config and the temporary legacy token still exist. Run the common ending.
- **After T0 and before the teardown (step 7), every index `before-boundary`:** writers stay disabled
  throughout. In this order:
  1. Re-mint each legacy token that was revoked (hold), under its Doppler name (`prd` `TF_STATE_AWS_*`,
     `prd_terraform` `AWS_*`). The branch config still holds mint (a)'s pair and the temporary read pair.
  2. `PRD_RUN WRAP probe-legacy --group shared --expect open --reject-key-prefix <old_tfs_prefix>` prints
     `loaded key_prefix=<remint_tfs_prefix>` and `open` (`key-prefixes` without `--pair` misfits under `prd`,
     which holds no `R2_MOVE_13199_LEGACY_READ_*` pair; the Soleur pair would read `UNEXPECTED-REFUSED`),
     and, if the Tier-A token was re-minted,
     `TIA_RUN WRAP probe-legacy --group shared --pair tier-a --expect open --reject-key-prefix <old_tia_prefix>`
     prints `open` and `<remint_tia_prefix>`.
  3. `PRD_RUN WRAP state-meta --group shared --side legacy --object <n> --expect-key-prefix <remint_tfs_prefix>
     --receipt-sha256 <hex> --receipt-serial <s> --receipt-lineage <l>` with the newest receipt's values prints
     `before-boundary` for every index, else stop for a CTO ruling.
  4. The common ending. (P4 cannot have merged here: arming is step 9, after the teardown.)
- **After the teardown, every index `before-boundary`** (CTO P4-21, P4-28). Writers stay disabled throughout:
  every CENSUS workflow reads `disabled_manually` until step 8. In this order:
  1. Recreate `prd_r2_move_13199` (hold) and deliver the legacy Object Read & Write re-mint into it under
     `R2_MOVE_13199_LEGACY_READ_*` only (hold). The branch config inherits `prd`'s mint (a) pair as its main
     pair, on purpose: `BRANCH_RUN WRAP key-prefixes --group shared --reject-key-prefix <old_tfs_prefix>` must
     print `<new_tfs_prefix>` first, which turns D5's silent inheritance into a check.
  2. `PRD_RUN WRAP state-meta --group shared --side soleur --object <n> --expect-key-prefix <new_tfs_prefix>
     --receipt-sha256 <hex> --receipt-serial <s> --receipt-lineage <l>` prints `before-boundary` for every
     index.
  3. Re-mint the legacy Tier-A read token into `soleur/prd_terraform` `AWS_*` (hold). The Tier-A open probe
     then prints `<remint_tia_prefix>`.
  4. If P4 merged: the revert PR (hold), with the kill-switch parser check and a GraphQL queue read showing no
     other census-path entry. Wait for MERGED.
  5. `delete-destination --group shared` under the branch config (hold). Only `delete-allowed
     reason=equal-sha256` is accepted for every index; any other reason or a refusal stops for a ruling. Its
     fresh legacy read per index is the legacy boundary read, so with step 2 it proves legacy equal to the
     receipt before any delete. It ends with `listing empty side=soleur`.
  6. Pipe the legacy pair from the branch config into `prd` `TF_STATE_AWS_*` (hold), write times from
     `doppler activity --json`. Then `PRD_RUN WRAP probe-legacy --group shared --expect open
     --reject-key-prefix <new_tfs_prefix>` prints the re-minted prefix (`key-prefixes` without `--pair`
     misfits under `prd`), and `state-meta --side legacy --object <n>` under `prd` prints `before-boundary`
     for every index (D6).
  7. Delete the branch config and the Soleur tokens from mints (a) and (c) (holds).
  8. Steps 4 and 5 of the common ending.

  Why this order (CTO P4-28): main's backends never point at an emptied bucket while a working key exists.
  Before step 4 the copies are still in the Soleur bucket; after it, main points at legacy while `prd` still
  holds the Soleur pair, a combination that fails closed (no apply path works in either direction; not
  verified live). Tier-A moves first because both required `plan_pr` jobs (`apply-sentry-infra.yml`,
  `apply-rundevoo-infra.yml`) read `prd_terraform`, so the revert's checks go green while other sentry or
  rundevoo PRs go red (fail closed); the push applies use only the Tier-B loader. Rejected: UI-1's swap of the
  delete and the pipe (old steps 3 and 4, now 5 and 6), which removes the key `delete-destination` inherits
  (P4-21 option A), disabling the two required
  workflows (blocks the revert), and a merge freeze as the control (the owner's scheduling call; still
  recommended, P4-6).
- **Any index `after-boundary` or `unknown`:** writers stay disabled, drift included, and the agent stops for
  a CTO ruling, posting the per-index boundary lines in a progress comment. Never repoint: one revert
  repoints all nine roots, so a mixed group would split the state. A forward fix needs a ruling that names
  the root and the act. While that ruling is pending the 23:59Z restore bound does not apply; the outer cap
  is the 1-day TTL of the temporary token.
- **Keyward ETag mismatch:** this is not a rollback trigger. Record it; the next deploy uses `--accept-state-etag <Soleur ETag from the receipt>`.
- **Host incident inside the window:** go forward first when the last reads were `equal`/`before-boundary` and the PR is CLEAN.
  Between step 5 and MERGED no apply path works in either direction (`main` names the legacy host, `prd`
  holds the Soleur pair, and `apply-web-platform-infra.yml` refuses a non-main dispatch). The direction is
  fixed by rule, not chosen in the moment (CTO, 2026-12-14): if the PR is CLEAN and armed, finish the merge,
  the proofs, the staged enable and the dispatch; otherwise the P4-21 rollback, which restores the legacy
  apply path. The bound is the P4-9 cut (MERGED by T0+4h30). A pre-authorized break-glass go for that
  interval is an owner decision, recorded in `decision-challenges.md`.
- **Outer limit and break-glass:** the after-T0 rollback restores writers by 23:59Z of the fence day (inside the 1-day TTL), unless the owner is unreachable or an after-boundary ruling is pending (both above). An emergency apply during the window or the rollback runs only after the per-object boundary read decides the direction. Forward: on the Soleur pair once step 6 passed. Back: on the restored legacy pair once every index read `before-boundary`. Until then, recovery waits, and that wait is the accepted cost.
- **Losing a Soleur object after T+30:** R2 keeps no versions (#7992). The web-platform root is rebuilt by imports: `random_password` imports by value, and each passphrase has a Doppler copy, provided no apply has regenerated it (the CTO P4-22 never-apply rule; Doppler's version history, recorded at P2 and step 0, is the fallback). P4 adds no rehearsal (CTO P4-14), so this rebuild is unrehearsed. The T+30 issue's gate (b) records it, and the owner's decision weighs it against the leak exposure.

## Infrastructure (IaC)

<!-- iac-routing-ack: plan-phase-2-8-reviewed -->

### Terraform changes

- The nine roots' `backend "s3"` `endpoints.s3` literal changes from the legacy host to
  `https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com`. Bucket, key, region,
  `use_lockfile = false` and the `skip_*` flags are unchanged. Backends take no variables, so the host stays a literal.
- `data "terraform_remote_state" "sentry"` in `apps/web-platform/infra/main.tf` carries its own literal
  endpoint and flips with the backends (a data source; no resource diff).
- No resource, provider, version pin or variable changes. `apps/web-platform/infra/` edits are comments only, apart from
  the backend and `terraform_remote_state` endpoint literals.
- Legacy-host literals that must NOT flip (P5/P6 scope; a blanket replace must skip them, and Guard 3 ignores
  them): `apps/cla-evidence/infra/variables.tf` `r2_s3_endpoint` default (the cla-evidence bucket, not a
  backend), `scripts/check-cloudflare-token-drift.sh` `CF_VERIFY_R2_ACCOUNT`, and `scripts/r2-state-move.sh`
  `LEGACY_HOST`.
- Sensitive values: none new in Terraform. The backend pairs are environment credentials (`AWS_*` from the
  loader alias), not `TF_VAR_*`.

### Apply path

No apply. A backend switch is `terraform init` against a copied object. Every root's next plan must equal its
baseline (CTO P4-7). The push applies are suppressed by the four markers and by the disabled workflows, and
`rm -rf .terraform` precedes the local init proofs (the 2026-03-21 learning). CI runners are fresh and
run plain `terraform init -input=false -lockfile=readonly` with no `-backend-config`, so no workflow edit is
needed. Operator checkouts are different: after the merge, a local `.terraform/` of any of the nine roots
holds the legacy backend, and `init` fails with "Backend configuration changed" (`apps/cla-evidence/infra/bootstrap.sh`
does not clear it). Run `rm -rf .terraform` (or `-reconfigure`), never `-migrate-state`: that would read
the old object through a revoked pair and could push an operator toward `-force-copy`. The runbook's P4
section says the same.

### Host fan-out

None. No `terraform_data` provisioner, cloud-init or host is touched. `bastion-host-create.yml` and
`bastion-host-replace.yml` init the web-platform root, but only through `workflow_call` from
`apply-web-platform-infra.yml`, which is disabled.

### Distinctness / drift safeguards

- State storage: the state holds secret values (LUKS passphrases, SSH keys, provider tokens). The bucket is
  private (posture reads), provider-encrypted at rest (`## Encryption Posture`), and has no versioning (#7992).
- `dev != prd`: the shared bucket holds only prd roots and rehearsal roots; no dev state lives here.
- The bucket is bootstrapped outside Terraform. This is the documented exception for a backend bucket
  (ruling 7279117255 item 3; ADR-006 amendment). `r2-soleur-account.test.sh` keeps refusing a fourth declared bucket.
- `use_lockfile = false` stays: R2 does not support the S3 conditional lockfile (ADR-006), and concurrency
  groups serialize the writers.

### Vendor-tier reality check

R2 is enabled on the Soleur account (the P2/P3 buckets exist there). Bucket creation needs "Workers R2
Storage Write". Whether `CF_API_TOKEN_R2_SOLEUR` carries it is unverified, so a 403 falls back to the owner's
dashboard create on its own go.

## Architecture Decision (ADR/C4)

### ADR

- **ADR-006** (amend, dated `## Amendment — <date> (#13199 P4)`): the shared state bucket is on the Soleur
  account, bootstrapped outside Terraform with `locationHint=weur` and default jurisdiction. Its object set is
  nine roots and no tenant object (the fence refuses on any). The telegram orphan is deleted at T+30. Legacy copies are no longer written by any backend until the
  dated deletion (the residual write paths of property 3 remain).
- **ADR-329** (dated note under `### 2026-12-13 (#13199 P3)`): P4 moves the shared group; P5 (LUKS headers),
  P6 (cla-evidence bucket) and P7 (cleanup) remain.
- **ADR-341** (dated note on "State (T3, S6)"): keyward's state moved without an apply. Both edit sites are
  flipped together; the ETag outcome goes in the receipt.
- **ADR-241** (dated note): Tier-A `AWS_*` and Tier-B `TF_STATE_AWS_*` are Soleur-account bucket-scoped
  tokens from P4. Tier-A stays read-only.

No new ADR: P4 executes ADR-329's 2026-12-01 target decision. Where it differs from the P3 model (two
pairs, a required-check exception, a group boundary), the runbook records it and the amendments cite it.

### C4 views

All three model files were read for the actors and edges this plan touches: Cloudflare (system), GitHub
Actions to Cloudflare (R2 state), the operator workstation (keyward-admin, bootstrap.sh, provision skills), and
Doppler. Results:

- `model.c4`, `cloudflare` system description ("THREE ACCOUNTS, ONE VENDOR, ONE DPA…"): it says R2 state is on
  legacy except the P3 object. It changes to: both state buckets are on the Soleur account from P4, and the
  LUKS escrow and cla-evidence buckets stay legacy until P5/P6.
- `model.c4`, `github -> cloudflare` edge, parts (a)/(b): the state backend host is the Soleur account for
  every root.
- `model.c4`, the workspaces header edge's "Both R2 buckets (tfstate + header) also stay on the LEGACY Cloudflare account": reworded to say the state bucket is on the Soleur account from P4 and the header bucket stays legacy until P5.
- `model.c4` line comment at the rundevoo root (R2 state key): no change. The key is unchanged and the host is implied by the system description.
- `views.c4`, `spec.c4`: no R2 or state element (grep `r2|tfstate` returns nothing); no change.
- Regenerate `model.likec4.json` with the architecture skill's generator in the same commit.

### Sequencing

The ADR text describes the moved state "from the merge of PR #14137". Conditioned wording, as in P3, holds
until the receipt is posted.


## Encryption Posture

```yaml
at_rest:
  - store: r2.terraform_state_backend (Soleur account, bucket soleur-terraform-state, bootstrapped outside Terraform)
    mechanism: provider-managed:Cloudflare-R2-SOC2-Type-II
    evidence: "Cloudflare R2 encrypts objects at rest with AES-256-GCM (developers.cloudflare.com/r2/reference/data-security/); SOC 2 Type II with R2 in scope, https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/ (ledger row r2.terraform_state_backend, retrieved_on kept unless the page is re-read). From the merge of this PR it holds the state of the nine shared roots."
    defends_against: "physical-media compromise of the stored state objects in Cloudflare's infrastructure"
    does_not_defend: "a leaked TF_STATE_AWS_* pair (bucket-scoped Object Read & Write, exported by the loader to every Tier-B job) or a leaked CF_API_TOKEN_R2_SOLEUR (account-wide; S3 pairs derivable): either reads every shared state, which holds the LUKS passphrases (random_password), SSH keys and provider tokens of the web-platform root; a provider-managed key is not customer-held; R2 keeps no versions (#7992), so an overwrite or delete has no vendor undo; WEUR (if ruled) is a placement hint, not a jurisdiction: custody by Cloudflare, Inc. (US) is a Chapter V transfer wherever the bytes rest"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:provider-managed at-rest; SOC 2 report NDA-gated, public attestation cited"
  - store: r2.terraform_state_backend (legacy account, bucket soleur-terraform-state, stale copies until the T+30 deletion issue)
    mechanism: provider-managed:Cloudflare-R2-SOC2-Type-II
    evidence: "same attestation; after the merge it holds stale copies that no backend writes (residual write paths in does_not_defend)"
    defends_against: "physical-media compromise of the stale copies"
    does_not_defend: "the legacy-account CF_API_TOKEN_R2 (an S3 pair is derivable), the Terraform-managed cla_evidence_state_write token (resource \"cloudflare_api_token\" \"cla_evidence_state_write\" in apps/cla-evidence/infra/iam.tf) unless revoked, and the Tier-A prd_terraform AWS_* read pair until it is revoked: each reads the stale secrets until the deletion"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:provider-managed at-rest; SOC 2 report NDA-gated, public attestation cited"
in_transit:
  - connection: "operator workstation curl -> R2 S3 API, legacy and Soleur hosts (scripts/r2-state-move.sh --group shared)"
    enforced_at: "scripts/r2-state-move.sh (https literals, --proto =https, --aws-sigv4, default certificate verification, no -k)"
    tls: "https, TLS 1.2+"
    cert_verification: on
    does_not_defend: "a compromised workstation: the streams pass through its memory"
    disclosed_as: not-publicly-claimed
  - connection: "GitHub Actions runners and the attended operator (keyward-admin, cla-evidence bootstrap.sh) -> R2 S3 API, Soleur host (Terraform s3 backend of the nine roots)"
    enforced_at: "the nine backend blocks' endpoints.s3 literal (https) and apps/keyward/bin/keyward-admin.ts STATE_ENDPOINT"
    tls: "https, TLS 1.2+"
    cert_verification: on
    does_not_defend: "a leaked backend pair; TLS protects the channel, not the credential"
    disclosed_as: not-publicly-claimed
  - connection: "operator workstation -> Cloudflare API v4 (bucket bootstrap and posture reads)"
    enforced_at: "scripts/lib/bearer-curl.sh (token on curl's config channel, https)"
    tls: "https, TLS 1.2+"
    cert_verification: on
    does_not_defend: "a leaked CF_API_TOKEN_R2_SOLEUR"
    disclosed_as: not-publicly-claimed
```

## Observability

```yaml
liveness_signal:
  what: "the post-merge plan-only proof runs: each root's plan address/verb set compared with its baseline (scheduled-terraform-drift.yml legs for the four drift roots; the per-root proofs ruled in P4-7 for the other five), plus the wrapper's per-object state-meta before-boundary/after-boundary lines"
  cadence: "once at the cutover (baseline before the fence, proof after the merge), then every scheduled drift run (06:00Z and 18:00Z) on the four drift roots"
  alert_target: "scheduled-terraform-drift.yml's existing failure path (issue comment on the standing drift issue and the job's red status); the apply workflows' existing notify jobs on any non-success"
  configured_in: ".github/workflows/scheduled-terraform-drift.yml (unchanged); scripts/r2-state-move.sh (state-meta)"
error_reporting:
  destination: "GitHub Actions run logs and the workflows' existing ops notifications; the wrapper's stdout in the agent session, summarized into the #13199 progress and receipt comments; no Sentry surface (CI and workstation only)"
  fail_loud: "the s3 backend's auth error fails terraform init for a run that loads a revoked or wrong-account pair; the wrapper's differ, refused, STILL-OPEN, UNEXPECTED-REFUSED, unknown, error code=<n> and SOLEUR_CREDENTIAL_REFUSED lines with exit 1, 2 or 78"
failure_modes:
  - mode: "a run initializes against the legacy account after the move (stale SHA, old pair)"
    detection: "terraform init fails with an auth error: the legacy pair is revoked (probe-legacy --expect refused) and the new pair cannot reach the legacy host (probe-legacy --expect refused --positive-control soleur)"
    alert_route: "the workflow's red status and existing ops notification"
  - mode: "a Soleur object is missing, empty or stale after the move"
    detection: "the post-merge plan for that root differs from its baseline (creates of resources the baseline already had); the wrapper's state-meta prints unknown"
    alert_route: "the agent stops before enabling any writer and reports on #13199; the drift workflow's failure path"
  - mode: "a copy is not exact or was truncated"
    detection: "copy-and-prove and verify re-download each Soleur object and compare SHA-256 with the validated first read and the legacy re-download; differ, exit 1, before any revoke"
    alert_route: "the agent stops the sequence and reports on #13199"
  - mode: "the legacy pair is not actually revoked"
    detection: "probe-legacy --expect refused prints STILL-OPEN after 300 s, exit 1"
    alert_route: "the agent stops the sequence and reports on #13199"
  - mode: "a half-done prd overwrite (id and secret from two pairs)"
    detection: "state-meta under prd returns error code=403, exit 2"
    alert_route: "the agent stops the sequence and reports on #13199"
  - mode: "the merge fires a push apply against the moved state"
    detection: "gh run list for the push-triggered apply workflows shows no run whose headSha is the merge commit while they were disabled; the [skip-web-platform-apply] marker in the squash body"
    alert_route: "the agent reads it in the step 9.3 reads, before the enable-staged hold"
logs:
  where: "GitHub Actions logs; the wrapper's stdout in the agent session, condensed into #13199 progress and receipt comments"
  retention: "90 days (GitHub Actions default); the #13199 comments are permanent"
discoverability_test:
  command: 'grep -c -F 66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com apps/web-platform/infra/main.tf'
  expected_output: '2'
```

## Guard Contract

### Guard 2 — the copy-and-proof wrapper, shared group

**Property.** For every object in the shared copy set, and for no object outside it,
`scripts/r2-state-move.sh --group shared` prints `equal` only when the re-downloaded Soleur object matches
both the validated first read and the legacy re-download. It writes a destination object only when the
whole group precondition held and no destination object exists. It sends no write to the legacy host. It
binds the exact key set in a manifest. It refuses before any tenant body is read. It never puts a credential, an object byte or a tenant key name in
argv, on disk, in stdout or in stderr. The privileged group keeps every P3 verdict.

**Assembly.** Every HTTP request the wrapper sends in every mode and group, as recorded by the suite's fake
R2. That is the closed-set chokepoint of P3 H4: the fake accepts only modelled (mode, group, host, method,
key, header set, credential) tuples, and anything else exits 64 into a refusal log asserted empty. Every
stdout line passes through `say`, the single output function, restricted to `SAY_WORDS` and `SAY_REASONS`.
The group constants are reached only through the one `--group` dispatch (`case`), so there is one place a
group's bucket, key set and pair names come from.

**Mutation matrix** (rows written before the code, A1):

| # | Mutation | Expected |
|---|---|---|
| G1 | `--group` omitted on any mode | RED unless `error reason=usage`, exit 1, zero requests |
| G2 | Dispatch: `--group shared` silently falls back to the privileged constants (the `case` default arm) | RED (fake sees the privileged bucket; refusal log non-empty) |
| G3 | Legacy listing holds the copy set plus one extra root-shaped key | RED unless `refused reason=unknown-key` (inventory) / `legacy-listing` (copy), no PUT |
| G4 | Legacy listing missing index 7 | RED unless `refused reason=legacy-listing`, no PUT |
| G5 | Legacy listing `IsTruncated=true` | RED unless refused, no PUT |
| G6 | Soleur listing non-empty before the copy | RED unless `refused reason=destination-not-empty`, no PUT |
| G7 | Second member: object 1 compliant, object 2's re-download differs by one byte | RED unless `differ` at index 2, exit 1, no PUT for index 3+ |
| G8 | Last member (index 9) fails validation after 1-8 copied | RED unless `refused reason=validator` and exactly 8 PUTs recorded |
| G9 | The loop resumes after a failure, skipping copied indices | RED (resume is forbidden: no PUT unless the Soleur listing is native-only) |
| G10 | Manifest computed over unsorted lines, or omitting one key | RED (verify against the receipt manifest prints `differ`) |
| G11 | Telegram key copied | RED (fake refuses the PUT; refusal log) |
| G12 | A `tenants/` key (including a malformed one) in the legacy listing is classed `unknown`, copied, or read | RED unless `refused reason=tenant-present count=1` in `inventory` and `copy-and-prove`, zero GETs of that key, and its canary name in no captured stream |
| G13 | `index` printed outside `^[0-9]{1,3}$`, or a key name in place of the index | RED (`say` refusal, exit 2) |
| G14 | `--pair tier-a` accepted by `copy-and-prove`, `delete-destination`, `verify` or `state-meta`, or refused by `probe-legacy`, `inventory` or `key-prefixes` | RED unless `refused reason=misfit` for the first four and a normal run for the last three |
| G15 | Per-index validator class ignored (an `empty` object accepted where `populated` is pinned) | RED unless `refused reason=validator` |
| G16 | `state-meta --object <n>` reads index n+1 | RED (receipt sha256 mismatch prints `unknown`) |
| G17 | `delete-destination --group shared` deletes index k while the legacy re-read of k is older | RED unless `refused reason=destination-newer` for k and no DELETE |
| G18 | `delete-destination` stops after the first member | RED unless the final listing is native-only (`listing empty side=soleur`) |
| G19 | Any request to the legacy host with a method other than GET/HEAD | RED (fake refusal) |
| G20 | Content-MD5 or `If-None-Match: *` dropped from a PUT after index 1 | RED (fake refuses the second PUT) |
| G21 | A body byte written to a file under `$TMPDIR` | RED (the suite's write-watch row over the sandbox) |
| G22 | `inventory` sends a PUT or DELETE | RED (fake refusal) |
| G23 | Equal-prefix refusal compares the override with itself instead of `prd` | RED unless `refused reason=key-prefix` on a fixture where both prefixes are equal |
| G24 | `verify --receipt-manifest` checks the Soleur side only | RED (a legacy-side fixture difference must print `differ`) |
| G25 | `inventory` prints the matched email, an offset or a context byte, or misses a synthesized canary address in a fixture body | RED unless exactly `pii index=<n> count=1` for the canary fixture and the canary string in no stream or file |
| G26 | The privileged-bucket refusal probe accepts a 200 listing of `soleur-terraform-state-privileged`, or skips the positive control | RED unless `UNEXPECTED-OPEN` (or the probe's refusal word), exit 1 |

**Harness rows:**
- (H0) A shared happy path with three fixture roots must PASS, with exact output lines and the exact recorded request sequence.
- (H1) A must-PASS run where the fake lists keys in a different order and sends headers in a different order (permitted by the contract) gives the same manifest.
- (H2) A fake that records nothing must RED.
- (H3) The floor `print_results <N>`, with `R2SM_FLOOR_MIN` raised.
- (H4) The refusal log is empty after every run.
- (H5) Mutations run in sandbox copies, and only rc=1 counts as caught.
- (H6) With the fake removed and the network blocked, the suite fails.
- (H7) Every P3 row re-runs with `--group privileged` and must PASS unchanged.

**Anchor.** The copy is checked against live re-reads of both sides, not a stored value. `verify` and
`state-meta` compare to the receipt values posted on #13199 at copy time (an off-commit record). The pinned
validator classes are re-measured by the step-0 inventory, so a commit that edits a pin
without the live set moving fails the fence. The tenant count is not pinned: it must be 0 live.

### Guard 3 — the wire: backends, generators and the copy set agree

**Property.** Every `backend "s3"` block and every `terraform_remote_state` `config` whose bucket is
`soleur-terraform-state`, and every generator heredoc, names the wrapper's `SOLEUR_HOST`. The set of those backends' keys equals the wrapper's root-key
literals exactly, so no root is left pointing at a key the copy did not move.

**Assembly.** The chokepoint is the repo-wide set of `.tf` and `.tf.json` files under `apps/` and `infra/`
(`git ls-files '*.tf' '*.tf.json'`, every file Terraform would load) holding a `backend "s3"` block or a `terraform_remote_state` data source with an
`s3` backend, plus the three generator scripts. It is enumerated
at test time, not listed, together with the wrapper's shared constants block.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| W2 | A new root added with `bucket = "soleur-terraform-state"` and a key not in the wrapper's set (second member after compliant first) | RED |
| W3 | A wrapper root key removed while its backend remains | RED |
| W5 | Dispatch: the `.tf` enumeration returns zero files (glob broken) | RED (floor: at least nine backends found) |
| W6 | The Soleur host misspelled in one backend (shape-valid, wrong account) | RED |
| W7 | The `terraform_remote_state.sentry` endpoint keeps the legacy host while every backend is flipped | RED |
| W8 | A backend host gains an `.eu.` jurisdiction label | RED (default jurisdiction is load-bearing, CTO P4-8) |
| W9 | A `backend.tf.json` with an `s3` backend on `soleur-terraform-state` and a key outside the wrapper's set | RED (the enumeration includes `*.tf.json`) |

W1 (a backend keeps the legacy host) and W4 (a generator keeps it) are not rows here: Guard 5 S1 and S3
already fail them through the emptied `LIVE` census, and the pre-merge legacy-host grep repeats it
(plan-review trim, recorded in `decision-challenges.md`). The legacy-host check for new roots is the
inventory's `unknown-key` refusal at fence time.

**Harness rows.** (WH1) A must-PASS fixture backend with different whitespace and attribute order. (WH2) The
suite's own enumeration mutated to skip `infra/` must RED via the floor.

**Anchor.** The account id literal is cross-checked against `apps/keyward/worker/test/account-census.test.js`
`MAIN_ACCOUNT` and `apps/web-platform/infra/variables.tf`'s `cf_account_id` legacy-rejection, which are
separately reviewed files. A one-diff change of both the wrapper host and every backend to a third account
also has to change those.

**Residuals (declared, not guarded; structural review S2, S4, S5).**

- An endpoint injected without a literal host (`TF_CLI_ARGS_init` from `${{ vars.* }}`, or
  `-backend-config="endpoints={s3=\"$X\"}"` from a job-level env) is invisible to Guards 3 and 5 and to the
  wrapper; only the fence-time inventory (`unknown-key`) and `listing unchanged` would show its effect.
- An `empty` pin checks resources only, so two empty roots whose states differ only in outputs are
  interchangeable to the validator (CTO DIG-1, option B1); the step-0 `outputs=0` read on indices 3-5 is the
  check, not the validator.
- The expected sets are restated literals (copy set in the wrapper and the suite's `S_COPY`, the validator
  pins and the suite's `S_VALID`, the excluded key, the native key); only the observed backends are derived. The exact legacy listing makes the excluded
  `telegram-bridge` orphan a required presence, so deleting it before T+30 blocks the copy (fails closed, a
  fence-day stall).
- The partial-backend fallback arm of `apps/web-platform/infra/git-data-root-key/` writes a key into
  `soleur-terraform-state` that Guard 3 cannot see; the wrapper fails closed on it (`unknown` or
  `destination-not-empty`), and the only preventive guard is the latch in that root's `main.tf`.
- The operator's own shell and home stay trusted (fix-round security F1, F3). The receiver refuses
  Doppler redirect variables, but a Doppler CLI config file (under `~/.doppler/`) scoped `api-host`/`verify-tls` still
  applies. The fence's `doppler run` launches and its overwrite pipe inherit the caller's environment,
  including exported bash functions, because the shebang has no `-p`. Anyone who can write those files or
  that environment already holds the operator's Doppler token. So this crosses no trust boundary, and it
  is accepted rather than guarded.

### Guard 4 — the mint receiver

**Property.** `scripts/r2-mint-receive.py` writes exactly two Doppler values, each on stdin under its own
`doppler secrets set` call, only from one well-formed POST to its nonce path on 127.0.0.1. It never writes
a value anywhere else (argv, stdout, stderr, files, tracebacks). It prints only `ok`, `shape-fail`,
`doppler-fail`, `readback-fail` or `error`.

**Assembly.** The single request handler, the single Doppler invocation helper, and the process's stdout
and stderr. The suite drives it through the fake-doppler tooldir seam, which is honoured only for
synthesized fixture values.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| M1 | A second POST accepted after the first | RED |
| M2 | Wrong nonce path accepted | RED |
| M3 | A secret of 63 hex accepted | RED unless `shape-fail` with zero doppler calls |
| M4 | Both names passed in one `doppler secrets set` call | RED (fake doppler records argv) |
| M5 | The value passed in argv instead of stdin | RED (fake doppler argv canary) |
| M6 | An exception message echoes the body | RED (canary grep over stdout and stderr) |
| M7 | Bind `0.0.0.0` | RED |
| M8 | Run without `-I` | RED unless exit 78 |
| M9 | Dispatch: the handler returns `ok` without calling doppler | RED (fake doppler call count 2) |
| M10 | Second member: the id write succeeds, the secret write fails, and `ok` is printed | RED unless `doppler-fail` |

**Harness rows.** (MH1) A must-PASS POST with keys in a different JSON order and extra whitespace. (MH2) A
fake doppler that records nothing must RED. (MH3) A `print_results <N>` floor.

**Anchor.** Not applicable: no stored value is compared.

### Guard 6 — the fence script

**Property.** `scripts/r2-p4-fence.sh <sub>` runs exactly the commands of one Operator hold, in order, in the
wrapper's exact launch shape, and nothing else. It stops at the first line outside that step's expected set,
exits non-zero and prints the step index reached. `--print` prints the same commands and runs none. It holds
no credential, refuses xtrace, and passes the wrapper's own lines through unchanged.

**Assembly.** The one `case` dispatch over the subcommands `copy`, `probe-revoked`, `verify`, `overwrite-prd`,
`probe-cross`, `teardown-config`, `enable-staged` and `redispatch`, and the one runner function every command
goes through (it prints under `--print`, executes otherwise). The suite records every invocation through fake
`gh`, `doppler` and wrapper binaries behind a tooldir seam honoured only under a fixture marker.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| F1 | `--print` executes one command | RED (fake records a call) |
| F2 | A step's unexpected line is ignored and the next step runs | RED unless exit non-zero with `step=<k>` and no later call |
| F3 | Second member: step 1 passes, step 2's command differs by one argument from the `--print` listing | RED (recorded argv != listing) |
| F4 | A subcommand spans two holds (e.g. `overwrite-prd` also enables a workflow) | RED (fake `gh` refuses any call outside that subcommand's modelled set) |
| F5 | Runs with `set -x` or `BASH_XTRACEFD` set | RED unless refused before any call |
| F6 | Dispatch: an unknown subcommand falls through to a default that runs `copy` | RED unless `usage`, exit 64, zero calls |
| F7 | A merge-arming command (`gh pr merge`) appears in any subcommand | RED (merge stays with soleur:ship, CTO P4-18) |
| F8 | The wrapper launched without the `/usr/bin/env -u ...` prefix | RED (recorded argv prefix) |
| F9 | `redispatch` dispatches at a sha older than main HEAD captured before the dispatch, accepts a sha argument, or dispatches a workflow twice | RED (CTO P4-25) |

**Harness rows.** (FH1) The happy path per subcommand must PASS with the exact recorded call sequence. (FH2)
A fake that records nothing must RED. (FH3) Parity: the set of subcommands named in the runbook's P4 section
equals the script's dispatch set, and no line of any subcommand's `--print` listing appears in the runbook
outside a `--print` excerpt (the single-command holds the plan names verbatim are not subcommand lines). (FH4) A `print_results <N>` floor.

**Anchor.** Not applicable: the script compares no stored value; verdicts come from the wrapper.

### Guard 5 — the legacy-endpoint shrink census (existing, emptied)

**Property.** No file outside the P1 baseline names the legacy R2 host in a backend or generator, and every
`LIVE` entry still names it. With `LIVE` empty, no backend or generator names it.

**Assembly.** Unchanged from P1: the `problems()` scan over every tracked file.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| S1 | A backend keeps the legacy host while `LIVE` is empty | RED (`new:`) |
| S2 | A `LIVE` line re-added for a flipped file | RED (`stale:`) |
| S3 | A new generator with the legacy host | RED (`new:`) |

**Harness rows.** Unchanged from P1; the census's own fixtures run.

**Anchor.** `P1_BASELINE` and `CAPS` are unchanged in this PR. A diff that also edits them is visible in review.


## User-Brand Impact

- **If this lands broken, the user experiences:** nothing at once; running hosts keep serving, and no
  apply runs during the fence. The worst delayed outcome: a lost or split web-platform state makes the next
  apply regenerate `random_password`. A new passphrase cannot open the existing LUKS volumes, so every
  connected user would lose access to their workspaces and repositories. Worse, the same apply overwrites
  the Doppler copy: `doppler_secret "git_data_luks_key"` and `"workspaces_luks_key"` take
  `value = random_password.<x>.result`, and a lost or split state plans the passwords as creates, which
  `prevent_destroy` would not stop. Recovery then depends on Doppler's version history, which P2 and step 0
  confirm and record (CTO P4-22). The hard rule: any plan or drift output that creates or replaces a
  `random_password.*luks*` or creates, updates or replaces a `doppler_secret.*luks*` is never applied. The harm is delayed and lands on recovery: if a root's state is lost,
  truncated or split between accounts, the next apply of that root plans to re-create resources that
  already exist (the web-platform root holds the app hosts, the git-data store's LUKS volumes and their
  passphrases, the firewall and the DNS), and an apply needed to recover from an incident (a host replace,
  a firewall refresh after `cron-github-cidr-refresh`, a Sentry alert fix) is blocked until the state is
  repaired. The guards: copy-and-prove per object, the per-root plan-unchanged proof before any writer is
  re-enabled, and the rule that any create of an existing address stops the sequence.
- **If this leaks, the user's data is exposed via:** the web-platform state holds the LUKS passphrases of
  the volumes storing every connected user's repositories and workspaces (`random_password`), SSH keys and
  provider tokens. A leaked state body, a leaked new `TF_STATE_AWS_*` pair or an object byte in a public
  #13199 comment exposes them. A leak is a personal-data breach that may require Art. 33/34 notification;
  whether and how is the CLO's decision (`docs/legal/gdpr-policy.md` breach section,
  `knowledge-base/engineering/operations/runbooks/breach-access-log-investigation.md`). R2 keeps no per-read
  audit log, so access cannot be ruled out afterwards. The wrapper keeps bytes and credentials out of argv,
  disk and output (P3 Guard 2 rows 31, 43 carried forward); `tenants/` key names never reach a public surface
  (CLO L4); the new bucket's r2.dev and custom domains are read off before the copy (CLO L6b). From T0 to
  the T+30 deletion, the passphrases sit in two buckets on two accounts. The legacy copy is a leak exposure
  as well as a fallback: `CF_API_TOKEN_R2`, account-admin tokens and `cla_evidence_state_write` can still
  read it. The T+30 issue records the owner's decision weighing that exposure against durability while
  #7992 is open.
- **During the cutover window, the user experiences:** nothing, unless an incident needs an apply while
  the writers are disabled (at most ~11 h on the forward path, from the 06:00Z drift conclusion to 17:45Z;
  on an after-T0 rollback, until 23:59Z of the fence day; unbounded while the owner is unreachable or an
  after-boundary ruling is pending, see `## Rollback`; between step 5 and MERGED no apply path exists in
  either direction) (a web host or the git-data host fails, a firewall CIDR refresh, a Sentry
  alert fix). Then the recovery apply waits for the window to close or for the forward path to finish.
  The window's forward-path bounds are in `### Cutover sequence`, the agent reads the Better Stack heartbeats before
  every step, and a host incident takes the forward path when the last reads were `equal` or
  `before-boundary` (P3 D7 carried forward). Every rollback branch ends with the Soleur copies deleted, the
  new tokens deleted and the branch config deleted.
- **After T+30, the user experiences:** nothing, but the Soleur objects are the only copies of nine roots'
  state and R2 keeps no versions; a bad overwrite or delete has no copy to restore from. So the legacy
  copies are deleted only through the dated issue, after the lifecycle re-read on the Soleur bucket, and
  the deletion is recorded in both registers (CLO L5).
- **If the merge lands early or fires an apply:** an apply against a half-moved state is the worst case
  (it writes a new serial into whichever bucket its SHA points at). The writers are disabled before the
  copy and re-enabled only after the merge and the per-root plan-only proofs; the commit body carries
  every per-workflow skip marker the edited paths trigger; the step 9.3 reads confirm that no push-triggered apply
  ran for the merge commit.
- **When the PR merges, the user sees:** what any `apps/web-platform/**` merge shows. Besides the four
  skip-marked applies, the merge fires, measured from each workflow's push `paths:` on 2026-12-14:
  `web-platform-release.yml` (path filter `apps/web-platform/ plugins/soleur/`: a routine image release and
  deploy, which runs no Terraform command); `registry-host-replace-dispatch.yml` (woken by the
  `variables.tf` comment edit; its render-diff gate decides, and a comment-only edit is a `deliver=false`
  run); `deploy-docs.yml` (the generator edits under `plugins/soleur/skills/**`); and
  `version-bump-and-release.yml` (`plugins/soleur/**`). `infra-validation.yml` also fires on push for the infra and keyward paths, running static gates only. None reads Terraform state. The step 9 reads
  record each one's conclusion; a failed release takes its own existing path and is not a P4 rollback
  trigger. No `docs/legal/*` page changes (CLO L2).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one leak of the web-platform state exposes every user's volume
  passphrases at once, which is above the single-user bar; `single-user incident` is the strictest tier
  the schema has.

CPO sign-off required at plan time before `soleur:work` (recorded under `## Domain Review`).
`soleur:engineering:review:user-impact-reviewer` runs at review time.

## Domain Review

**Domains relevant:** Engineering, Legal, Operations, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings P4-1 to P4-21 (decision-challenges.md). There are three findings that change the
brief: the Tier-A pair is read by two required PR checks, so a third mint is needed and the PR is not fully
green before T0; four push applies need their own skip markers; and `cla_evidence_state_write` is a
`prevent_destroy` residual. The wrapper gains a required `--group`; recovery is delete-and-recopy only; the
rollback boundary is per object but decided for the group.

### Legal

**Status:** reviewed
**Assessment:** CLO rulings L1 to L6d. No new entity read (the 2026-12-13 read stands, conditioned on the
create receipt's account id). Only the two internal registers change, with conditional wording and contents
described by class from the inventory. `tenants/` keys are never named publicly; a non-zero count stops the
fence for a custody ruling. No legal sign-off is needed for the 30-day window, but the deletion leaves a
dated register entry (and #14104 gains the same step). The generators are repointed. Public access and
deleting lifecycle rules are read before the copy.

`soleur:gdpr-gate` ran at plan time (Phase 2.7, triggered by the `single-user incident` threshold). Path
scan: 0 regulated paths matched. No Art. 6, 5(1)(e), 17 or 9 finding. One Chapter V suggestion: no new
vendor or transfer, so the registers quote the read-back location (CLO L3).

### Operations

**Status:** reviewed
**Assessment:** No new vendor, no new cost line (R2 storage of a few MB on an account already billed). The
fence runs inside one UTC day, between the 06:00Z drift conclusion and 17:45Z. An infra-path merge freeze for
that window is the owner's schedule call (recommended by CTO P4-6).

### Product/UX Gate

**Tier:** none (no UI surface in either file list)
**Decision:** CPO sign-off required by `requires_cpo_signoff: true`; recorded below.
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** not applicable (no UI surface)

#### Findings

**soleur:product:cpo, 2026-12-14: signed off with conditions.** Threshold `single-user incident` confirmed.
The conditions, each folded into this plan:

1. Name the passphrase-regeneration outcome (a lost or split web-platform state regenerates
   `random_password`, and a new passphrase cannot open the existing LUKS volumes). Verify or correct
   "rebuilt by imports". Folded into `## User-Brand Impact` and `## Rollback` (the rebuild imports each
   passphrase by value from its Doppler copy; unrehearsed, and checked by the T+30 gate).
2. List the legacy copy as a leak exposure from T0 to T+30. The T+30 issue records the owner's decision
   weighing that exposure against durability while #7992 is open. Folded into `## User-Brand Impact` and
   the B10 T+30 issue.
3. Set an outer limit on the rollback writer outage, a break-glass rule for emergency applies, an open
   Sentry alert as an abort trigger, a response time for "owner unreachable", and a low-traffic day. Folded
   into `### Cutover sequence` (bounds and abort triggers) and `## Rollback`.

Also recorded: one missed `cron-github-cidr-refresh` cycle in the window is accepted. Its merge to main
would fire a disabled apply, which the post-window re-dispatch census re-runs.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "roots: apps/cla-evidence/infra, apps/web-platform/infra, inngest-provision-rehearsal, lb-staging, rung2-rehearsal, sentry, infra/github, infra/rundevoo-run, plus apps/keyward (ADR-341, keyward/terraform.tfstate). Verify each root's backend key and current endpoint from the repo" [brief] | Research Insights backend table; B1; Guard 3 | mapped |
| 2 | "each root's state copied and proven by digest" [brief] | Proposed Solution wrapper; Cutover steps 2-4; Guard 2 | mapped |
| 3 | "each plan must be unchanged after the backend switch" [brief] | fence-day baseline (06:00Z drift run); step 8; step 9.5 drift proof and 9.6 init proofs; Class R (CTO P4-7) | mapped |
| 4 | "bootstrap the soleur-terraform-state bucket on the Soleur account outside Terraform (its own owner go)" [brief] | Proposed Solution bucket; bootstrap hold; posture reads | mapped |
| 5 | "add the --group selector and multi-object loop to scripts/r2-state-move.sh (CTO R10), with tests in plugins/soleur/test/r2-state-move.test.sh (write failing tests first)" [brief] | A1, A2, A5; Guard 2 | mapped |
| 6 | "fix the P4 checklist comments from #13199 issuecomment-7674724407" [brief] | B5 | mapped |
| 7 | "remove the telegram-bridge leftover state if unused" [brief] | Excluded from the copy, deleted by the T+30 issue (CTO P4-3) | mapped |
| 8 | "and the pre-cf-account-migration-* backup unless #12931 Phase 5 already did" [brief] | Premise Validation: already deleted 2026-12-02; the inventory refuses an `unknown` key | mapped |
| 9 | "PRECONDITION: #12931 Phase 5 merged ... the plan must gate every write on it" [brief] | Class R row 1 (P0 and step 0) | mapped |
| 10 | "Reuse the P3 model ... fence by revocation, copy-and-prove, rollback boundary by state-meta, never repoint" [brief] | Cutover sequence; Rollback | mapped |
| 11 | "Guards: plugins/soleur/test/git-data-root-key-state-account.test.sh, plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts" [brief] | Guard 5 (census emptied); git-data-root-key guard unchanged and green (Acceptance Criteria) | mapped |
| 12 | "any edit under apps/web-platform/infra fires a push apply on merge unless the commit carries [skip-web-platform-apply]; the plan must account for this" [brief] | Proposed Solution one PR: four markers plus disabled writers | mapped |
| 13 | "The plan must name the exact command at each such point and list these as Operator-authorizes holds under `## Operator Holds`" [brief] | Operator Holds | mapped |
| 14 | "progress comments use only the regex fields with the <!-- r2-move-13199-progress --> marker; never post a token id or value" [brief] | Cutover sequence preamble; A6 regex list | mapped |
| 15 | "P4's receipt step must fill the T+30 deletion issue's date and read it back" [brief] | Step 10; Class R last row; A6 | mapped |
| 16 | "leak-free mint path" [brief] | Credentials; A4; Guard 4 | mapped |
| 17 | "grep every consumer of a credential before proposing a revoke — CF_API_TOKEN_R2_SOLEUR ... is never revoked" [brief] | Credentials; Research Insights consumer census | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/r2-state-move.sh`, its suite | asks 2, 5 | asked |
| Nine backend files | ask 1 | asked |
| keyward-admin.ts, keyward main.test.sh, account-census.test.js | ask 1 ("plus apps/keyward (ADR-341 ...)") | asked |
| The three generators | — | inferred — justification: the revoked pair leaves them writing tenant state into a fenced bucket due for deletion (CTO P4-11, CLO L6a) |
| Shrink census emptied | ask 11 | asked |
| Six comments | ask 6 | asked |
| Runbook P4 section | ask 10 ("Reuse the P3 model from ...runbook") | asked |
| `scripts/r2-mint-receive.py`, its suite | ask 16 | asked |
| `scripts/r2-p4-fence.sh`, its suite | ask 13 ("name the exact command at each such point") | asked: one-line commands per hold (CTO P4-18) |
| ADR-006/329/341/241 notes, C4 | — | inferred — justification: wg-architecture-decision-is-a-plan-deliverable; the recorded architecture would lie about where state lives |
| Encryption ledger row | — | inferred — justification: Encryption Posture gate; `lint-encryption-posture.py` resolves the ledger against the plan |
| Legal registers | — | inferred — justification: CLO L2 (Art. 30 accuracy) |
| infra-credential-tiers-8209.md pointer | — | inferred — justification: the tier runbook is the credential authority and would name the wrong account |
| T+30 issue, #14104 register step, P6 and Art. 30(1)(c) follow-ups | ask 15 | asked (T+30); the others inferred — justification: CLO L5 and L2, CTO P4-6 (wg-when-deferring-a-capability-create-a) |
| Third mint (Tier-A) | — | inferred — justification: two required PR checks read Tier-A (CTO P4-5) |

### Split Assessment

- Subsystems touched: 5 — `scripts/`, `plugins/soleur/`, `apps/web-platform/infra/` (+ `infra/`), `apps/keyward/`, `knowledge-base/`
- Planned files: 38 | Estimated changed lines: ~1,500 (wrapper ~220, suite ~550, receiver and suite ~350, fence script and suite ~250, runbook ~120, the rest small)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The thresholds are exceeded, but a split is ruled out. P3 R2 and CTO P4-9 rule the tooling, the flips and the records into one PR merged inside the fence. A flip landing without its copy breaks every root, and tooling landing alone has no production meaning. The size is mostly test code.

## Acceptance Criteria

### Pre-merge (in repo)

- [ ] `bash plugins/soleur/test/r2-state-move.test.sh` passes, with every G1-G26 and W2, W3, W5-W9 mutation proven RED in sandbox copies, harness rows H0-H7 and WH1-WH2 holding, and the P3 rows passing under `--group privileged`.
- [ ] `bash plugins/soleur/test/r2-mint-receive.test.sh` passes, with M1-M10 RED.
- [ ] `bash plugins/soleur/test/r2-p4-fence.test.sh` passes, with F1-F9 RED and FH1-FH4 holding (the runbook parity row included).
- [ ] `bun test plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` passes with `LIVE` empty.
- [ ] `bash plugins/soleur/test/git-data-root-key-state-account.test.sh` and `bash apps/web-platform/infra/r2-soleur-account.test.sh` pass unchanged.
- [ ] `bash apps/keyward/infra/main.test.sh`, `bun test apps/keyward/worker/test/infra-parity.test.js` and `bun test apps/keyward/worker/test/account-census.test.js` pass.
- [ ] `git grep -c '4d5ba6f096b2686fbdd404167dd4e125.r2.cloudflarestorage' -- '*.tf' plugins/soleur/skills apps/keyward/bin ':!apps/cla-evidence/infra/variables.tf'` returns nothing (that file is P6's); `scripts/r2-state-move.sh` keeps `LEGACY_HOST`.
- [ ] `terraform fmt -check` and `terraform init -backend=false -input=false && terraform validate` pass for every edited root.
- [ ] The runbook's progress-comment regex list equals the wrapper's `say` vocabulary (suite vocab rows).
- [ ] `python3 scripts/lint-encryption-posture.py` passes; `model.likec4.json` is regenerated.
- [ ] A branch commit body carries the four markers, each on its own line, and so does the PR body.
- [ ] The T+30 issue, the #14104 register step and the P6 and Art. 30(1)(c) follow-ups exist with milestones.

### Cutover (before the arm hold)

- [ ] Every Class R line above the arm hold reads `Checked:`.
- [ ] Step 8 read: the PR is CLEAN with `autoMergeRequest` null and `state` OPEN; the queue read shows no census-path entry; every CENSUS workflow reads `disabled_manually`; both kill-switch parsers print skip on the exact squash message.
- [ ] The bootstrap receipt shows account `66d4f93f…`, jurisdiction `default` and location as read back. The posture reads pass.
- [ ] `copy-and-prove` printed one `copied index=` line per pinned index and `copied count=<N> manifest=<hex>`. `verify` printed `equal` on every limb and `listing unchanged`.
- [ ] Both legacy pairs probe `refused`; both new pairs probe `refused` on legacy with a positive control on Soleur.
- [ ] `state-meta --object <n>` prints `before-boundary` for every index.
- [ ] Only `prd` remains in `soleur-infra-privileged`; the temporary token is deleted.

### Post-merge

- [ ] The squash body carries the four markers, and no apply ran for the merge SHA under the `push` or `merge_group` event; the other push workflows' conclusions are recorded.
- [ ] The post-merge drift run's four (address, action) sets equal the baseline. The five local init proofs pass, each `state list` holding its pinned address with a count equal to the inventory.
- [ ] keyward-admin `preflight` shows `state.pinned true`.
- [ ] The drift proof run descends from the merge with no intervening root change; drift was enabled alone first, and after `enable-staged` every CENSUS workflow reads `active`, with enable_utc recorded.
- [ ] The receipt is posted on #13199. The T+30 issue date is filled: the date literal appears exactly once and `grep -c '<receipt'` prints 0.
- [ ] The post-window re-dispatch census is posted, with each match re-dispatched on its own go.

## Test Scenarios

- Shared happy path (three fixture roots): exact lines, request sequence and manifest (H0).
- Group precondition failures: extra key, missing key, truncated listing, non-empty destination; no PUT (G3-G6).
- Mid-loop failure at index 2 and at the last index; no resume; `delete-destination` to a native-only listing then recopy (G7-G9, G17-G18).
- Tenant refusal: a `tenants/` key (well-formed or not) stops `inventory` and `copy-and-prove` with `tenant-present`, no GET of it, and its canary name in no stream (G12).
- Privileged regression: every P3 row under `--group privileged` (H7).
- Wire: a new shared-bucket root not in the wrapper fails, a `.tf.json` backend included; a wrapper key without its backend fails (W2, W3, W9).
- Fence script: `--print` runs nothing; a stop at each step; one subcommand per hold; no merge arming; runbook parity (F1-F9, FH3).
- Receiver: one POST, a nonce, shape checks, stdin-only writes, no echo on exception (M1-M10).
- Dry measurement before the first real mint: the receiver against a fixture config through the dashboard-origin `fetch` (CTO P4-17 item 3).

## Dependencies & Risks

- **Dependencies:** #12931 Phase 5 (merged, re-read); P3 merged (`0c08818`); the latch at 1; the owner reachable for the fence day; `CF_API_TOKEN_R2_SOLEUR` valid to 2027-03-02.
- **Risk: an unexpected key in the legacy bucket** (a backup, an `env:/` workspace, a tenant object). Mitigation: the inventory stops on `unknown` and on any tenant count above zero.
- **Risk: a rehearsal root holds live state.** Mitigation: the validator class pin; the fence waits for a teardown or a ruling.
- **Risk: a multipart ETag on the keyward object.** Mitigation: both ETags are recorded, and keyward-admin's documented `--accept-state-etag` recovery is used.
- **Risk: other PRs merge during the window.** Mitigation: the re-dispatch census; an infra-path freeze at the owner's call.
- **Risk: `CF_API_TOKEN_R2_SOLEUR` lacks bucket-create permission.** Mitigation: the dashboard create on its own go.
- **Risk: the R2 key shapes differ from the receiver's regex.** Mitigation: stop; never widen inside the window.
- **Risk: the receipt-date step skipped again** (P3 session error 3). Mitigation: a Class R row with a read-back.
- **Risk: a required check stays red for another reason.** Mitigation: an abort trigger; readiness accepts only the two named checks, each failing only at init with the auth refusal.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only filler text, or
  omits the threshold will fail `deepen-plan` Phase 4.6. This plan fills it with a `single-user incident` threshold.
- `[skip-web-platform-apply]` does not suppress the sentry, github or rundevoo applies. All four markers are
  needed, and the skip parser reads `event.commits`, so P4's markers also suppress a merge-queue batch-mate's
  apply. The re-dispatch census covers that case.
- Branch configs inherit every `prd` key, including the privileged Soleur pair. `--only-secrets` must name
  exactly the group's four names, and D5's equal-prefix refusal must compare against `prd`.
- `gh run view --log` echoes the step source in `36;1m` lines. Grep verdicts only after `grep -vF '36;1m'`.
- An `Expected:` line in the runbook is a claim. Mark each one measured or unmeasured, and correct it after
  the first run (P3 learning).
- `doppler configs tokens --json` returns token values. Project only `length` or slugs, never the whole document.
- Do not push into PR #14137 once it is queued: a push resets the queue entry and the P4-9 cut.
- Read `model.likec4.json` regeneration output; never hand-edit it.

