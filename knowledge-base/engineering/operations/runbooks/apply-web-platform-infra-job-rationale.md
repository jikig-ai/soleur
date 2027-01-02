---
title: apply-web-platform-infra.yml job rationale (relocated workflow comments, #8361)
date: 2026-09-19
owners: engineering/ops
category: infrastructure
tags: [ci, github-actions, workflow, apply-web-platform-infra, rationale]
applies_to:
  - .github/workflows/apply-web-platform-infra.yml
related_issues: [8361]
---

# `apply-web-platform-infra.yml` job rationale

<!-- markdownlint-disable MD046 -->

This file exists because GitHub refuses to start any run of a workflow file larger than 512,000 bytes
(zero jobs — conclusion `startup_failure` on a `workflow_dispatch`, plain `failure` on a push — and
no message; #8361 measured it, and the bracket is recorded in the gate test's header).
`.github/workflows/apply-web-platform-infra.yml` crossed that limit on 2026-09-19, and roughly half
of its bytes were comments. Each section below is the design rationale that used to sit as a
comment block above the named job (or step) in that workflow, moved here with the `#` prefix
stripped and otherwise verbatim — with one exception: two sentences in `## ci_ssh_token_replace`
(the ones now reading "a laptop-local ... outside CI — i.e. exactly the out-of-band infra step")
had their human-actor wording replaced so the file passes `scripts/lint-infra-no-human-steps.py`,
which scans runbooks but not `.github/`; `git show f64b0ebc2:.github/workflows/apply-web-platform-infra.yml`
holds the original. The
workflow keeps the block's first line, any comment line a test suite anchors on (its pointer says
so when it does), and one pointer of the form
`# Rationale: knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md §<job_id>`.
Section headings are the job ids verbatim (a step-level block is `## <job_id>/<step name>`; a block
moved out of a step of a job that already has its pointer is a `###` subsection under that job's
heading, e.g. under `## registry_store_restore`, and its stub in the workflow quotes the subsection
title in plain words instead of adding a second pointer), so the pointer's `§<job_id>` is an exact
anchor. Line-number citations inside the prose are as of the
commit that wrote them and drift the way ADR-116 already accepts. The gate that keeps the workflow
under the limit is `plugins/soleur/test/workflow-file-size.test.ts`; the decision is ADR-231. If a
RED run of this workflow shows zero jobs, start at
`knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-red-run.md`.

**Per-merge `-target` note: `hcloud_firewall_attachment.inngest` (#8754).** The `apply` job's
`Terraform plan (allow-list, non-SSH resources only)` step targets this address, and the
`inngest_host` job does not. The address is a `removed { lifecycle { destroy = false } }` forget in
`inngest-host.tf`; the rationale is the ADR-100 2026-09-25 addendum. Under `-target`, a `removed`
block is planned only if its address is targeted, so:

- **The per-merge `apply` job targets it.** The first merge apply after #8754 plans a `forget`
  and drops the state entry. No `[ack-destroy]` is needed: `destroy-guard-filter-web-platform.jq`
  excludes a forget from `resource_deletes`, and its `nested_deletes` clauses are scoped to
  Cloudflare types, which an hcloud attachment is not. The live binding is applied to nothing, so
  forgetting it changes no host.
- **The `inngest_host` job does not target it.** A birth must never plan a forget, and its shape
  gate refuses one (`reason=forget_present`).

Keep the `removed` block and this `-target` permanently, as `doppler-write-token.tf` does. Once the
forget has applied, a `removed` block for an absent address is a no-op tombstone.

## notify-apply-failure

--- #7586: a non-green apply run reaches a channel ----------------------------------------
Before this job, the file had exactly ONE `notify-ops-email` call site — the `#7539` step
inside `apply`, gated on `ssh_apply_skip == 'true'`. That is a GREEN-SKIP predicate: it fires
when the run completed green having delivered nothing, and it cannot fire when the run goes
red. Nothing else covered the gap: no `workflow_run` watcher names this workflow, it has no
`sentry-heartbeat` call site, and GitHub's built-in failed-run email routes to the pushing
actor, which `reusable-release.yml` already documents in-repo as "frequently a GitHub App
identity, i.e. nobody". Measured on 2026-08-20: 23 `failure` + 1 `cancelled` of the last 60
`main` runs, none of which notified anyone, while the post-mortem for this same workflow
records detection as "by looking at the Actions tab" after three days of unapplied
production infrastructure.

A separate JOB, not the sibling `if: failure()` step the issue proposed (Cut List C1). A job
that exceeds `timeout-minutes` concludes `cancelled`, and `failure()`-gated steps are SKIPPED
on that path, so a step arm is structurally silent on exactly the #7587 path. A downstream job
reads `needs.apply.result` regardless.

CITATION, corrected (#7661 G5). Run 32168637847 is real and it measures the FIRST half: Main
Health Monitor ran 70m43s against `timeout-minutes: 70` and concluded `cancelled`, and its
`always()` siblings still ran, consuming 43 s past the timeout instant. It does NOT measure
the second half — the step it was cited for, `Create issue on failure`, is gated
`if: ${{ !cancelled() && … }}`, and that run contains no `failure()`-gated step at all.

THE TWO LOAD-BEARING PREMISES, MEASURED (#7661 G5). Both were asserted from documentation; both
were then checked against this repo's own run history, and each is recorded with exactly what
its evidence covers and what it does not.

  (a) A downstream `always()` JOB runs when an upstream job is CANCELLED.
      VERIFIED. `infra-validation.yml`, runs 32272435663 / 32294251707 / 32296436704: the job
      `validate (apps/web-platform/infra)` concluded `cancelled` after 6h, annotated "The job
      has exceeded the maximum execution time of 6h0m0s / The operation was canceled", and the
      downstream `infra-validate-required` (`needs: [detect-changes, validate]`, `if: always()`)
      concluded `failure`, NOT `skipped` — its own log printed `RESULT: cancelled`, so it both
      ran and read the cancelled result. NARROW SPOT: that job declares no `timeout-minutes`,
      so the ceiling that cancelled it was GitHub's 6h platform default. That the two ceilings
      are one code path is separately measured — `deploy-script-tests` (`timeout-minutes: 14`,
      runs 32299138340 / 32299155123 / 32300783446) emits the identical annotation with a
      different number, concludes `cancelled`, and every sibling job after it ran to `success`.
      NOT IN HISTORY: a job cancelled by its DECLARED `timeout-minutes` that is literally named
      in the `needs:` of the `always()` job that ran. The two halves are measured; the single
      run joining them is not.

  (b) A STEP exceeding its own `timeout-minutes` concludes `failure` (not `cancelled`) and the
      job carries on. VERIFIED, in two halves from two workflows.
      Half 1 — `web-platform-release.yml`, runs 32293304541 (job 96217488153) and 32283291347
      (job 96183288475): step "Install psql", `timeout-minutes: 5`, logged "The action 'Install
      psql' has timed out after 5 minutes", API step conclusion `failure`, and the JOB was not
      cancelled — it ran on through `Post Run actions/checkout` and `Complete job`, both
      `success`. Half 2 — `reusable-release.yml`'s `Tear down cloudflared registry bridge`
      (`if: always()`) concludes `success` after a failed sibling step, across ~30 runs
      (30913993850, 31379319736, 31751479655). NOT IN HISTORY: a step-level TIMEOUT with an
      `if: always()` sibling behind it in the same job. Half 1 gives the conclusion, half 2
      gives the continuation; no single run gives both.

  Measurement note that feeds the ladder: a timeout kill overshoots its declared ceiling by
  13–31 s of API wall clock (313 s against 300, 859–930 s against 840, 4243 s against 4200).
  The job ceiling's slack over the step ceiling absorbs that (69 s as of 2026-08-20; 39 s since the
  2026-10-22 addendum under `## apply`, still above the 13–31 s overshoot measured); do not shrink it below it.

This job's HEADER COMMENT is inside `extractJobBlock(wf, "apply")` — that helper resets only
on `/^ {2}[A-Za-z0-9_-]+:/` and `#` is not in that class, so 2-space-indented comment lines
never close a job block (#7661 G4; the first version of this sentence claimed the opposite).
The `#7539` guard survives anyway, for a different reason: its `extractStep` requires
`^ {6}- name:` and takes the FIRST `/Notify ops/` STEP, which is still the one in the apply
job. Guards that key on the apply block's TEXT must account for this header being in it.

RESIDUAL, RE-DERIVED AND LARGER THAN FIRST STATED (#7654 A3). The first version of this
paragraph read "~24/60 to ~1/60", which silently assumed all 23 failures were pushes. Counted
properly over the same window (`gh run list --workflow apply-web-platform-infra.yml --branch
main --limit 60`, 2026-08-20): 27 push/success, 18 push/failure, 9 dispatch/success,
5 dispatch/failure, 1 dispatch/cancelled — 24 non-green.

This job covers the 18 push failures. It does NOT cover:

- the 5 dispatch failures, because every one of them was a NON-`manual-rerun` target
    (registry_store_restore, registry_pull_path_gate x2, registry_luks_recut,
    registry_host_replace) and the trigger clause below admits only `push` or `manual-rerun`;
- the 1 dispatch cancellation (run 32293338273, a `vector-redeliver` dispatch), for the
    same reason AND because a RUN-level cancellation cancels queued jobs too, so an `always()`
    job never starts. (A concurrency supersede cannot happen here: the group declares
    `cancel-in-progress: false`.)
Post-PR residual is therefore 6/60, not ~1/60.

Note also that `preflight` carries no `if:` and no `needs:`, so it runs on EVERY dispatch
target while no dispatch job `needs:` it — a red `preflight` reds the run while the target job
goes green, and this job is silent on all 13 non-`manual-rerun` targets. Widening the trigger
clause to every dispatch target means widening `needs:` to jobs that do not run on a push,
which changes the predicate's shape; it is deliberately NOT done here, and the uncovered set
is named above rather than glossed. The covering mechanism for BOTH residuals -- the 5
non-`manual-rerun` dispatch failures and the 1 run-level cancellation -- is a `workflow_run`
watcher, which does not exist for this workflow. It is tracked by #7662 (a default
notification posture for production-affecting workflows), filed at ship time from the #7642
plan's `## Deferrals`. `workflow_run` fires on `completed` INCLUDING `cancelled`, which is why
it reaches the run-level cancellation that no in-run mechanism can: when a run is cancelled,
its queued jobs are cancelled with it, so an `if: always()` job never starts at all.

Asserted by `describe("apply-web-platform-infra has a failure channel")` in
`plugins/soleur/test/terraform-target-parity.test.ts`, which EVALUATES the predicate below
over {success,failure,cancelled,skipped}² × {push,manual-rerun,other} rather than
string-matching it, and pins `needs:` in the same test so shrinking the array cannot shrink
the obligation.

## vector_redeliver

See also: knowledge-base/engineering/operations/runbooks/vector-redeliver.md

#7542 — deliver a `vector.toml` change to web-1 WITHOUT riding unrelated pending drift.

WHY THIS ARM EXISTS. `vector.toml` is hashed into the `triggers_replace` of
terraform_data.journald_persistent (server.tf:987-990), so a Vector config change reaches
the running host ONLY by replacing that resource. Before this arm the sole route was the
merge-triggered push apply, which grades the WHOLE plan at once — so a delivery that is by
itself routine could not land while unrelated pending drift sat in the same plan. This arm
gives the delivery its own dispatch, scoped to that one address.

── THE REAL GATE CHAIN (read this before adding another guard) ────────────────────────────

  1. AUTHORIZATION is the menu-ack dispatch itself (`hr-menu-option-ack-not-prod-write-auth`).
     A non-technical operator selecting this target from the dropdown IS the human approval
     for the production write. There is no commit trailer on this path — `[ack-destroy]`
     is structurally unavailable, because the push guard reads
     github.event.head_commit.message, which is EMPTY on workflow_dispatch.
  2. `confirm=REDELIVER-VECTOR` is a TYPO-GUARD ONLY, not the authorization. It exists so a
     token typed for a host birth or a credential destroy cannot fire a delivery. The token
     is recorded HERE and in knowledge-base/engineering/operations/runbooks/vector-redeliver.md
     — deliberately NOT in the `confirm` input's description (:112 keeps that field a
     pointer, because the string accreted one clause per target and no operator reads it).
  3. The MECHANICAL protection is the sourced plan gate below
     (tests/scripts/lib/vector-redeliver-gate.sh) — the same bytes
     tests/scripts/test-vector-redeliver-gate.sh exercises. It reads the SAVED PLAN, not the
     `-target=` flags, because `-target` is transitive and is a request, not a bound: the
     real closure of this one target is ~9 addresses (both hcloud_server.web entries,
     hcloud_ssh_key.default, hcloud_placement_group.web_spread, the CF tunnel +
     random_id.tunnel_secret, doppler_service_token.web_probes, hcloud_volume.workspaces[*],
     tls_private_key.ci_ssh). Grading the plan is what makes that closure safe.
  4. `environment: web-platform-infra-apply` is a MAIN-BRANCH PIN, not merely a reviewer
     click — and for this job it is the load-bearing one. `workflow_dispatch` runs the
     SELECTED REF's workflow AND its scripts; this job sources its gate from
     ${GITHUB_WORKSPACE} and runs root `remote-exec` on web-1, so without the environment's
     `deployment_branch_policy` (web-host-birth-environment.tf, resource
     `github_repository_environment.web_platform_infra_apply`) anyone who can
     dispatch could point the run at a branch carrying a neutered gate — and the reviewer
     prompt shows a branch NAME, not a diff. A first-step `github.ref` guard was considered
     and rejected as strictly weaker: the guard would itself be supplied by the branch it is
     meant to police.
     THE PIN IS LIVE — measured 2026-08-16, not inherited. The environment carries
     protection_rules ["required_reviewers","branch_policy"] and exactly one deployment
     branch policy, "main". Until #8754 the policy showed as a pending CREATE in the push
     plan (Terraform had not adopted it; see the ADOPTED BY IMPORT note in
     web-host-birth-environment.tf), and that was a STATE fact, NOT a liveness one. An earlier revision of this
     comment inherited the plan's "the pin is among the changes the wedge is holding" and
     read it as "the pin may not be protecting you" — the opposite of the measurement, and
     understating a security control is the more dangerous direction of that error. When
     the question is whether the pin protects a dispatch RIGHT NOW, read the environments
     API, never the terraform plan.

── STEP ORDER IS LOAD-BEARING ─────────────────────────────────────────────────────────────
The CF Tunnel SSH bridge MUST precede the plan. It writes TF_VAR_ci_ssh_private_key into
$GITHUB_ENV (cf-tunnel-ssh-bridge/action.yml:199-203); variables.tf:468-472 defaults that to
null and server.tf:992-998 resolves `agent = var.ci_ssh_private_key == null`, so a plan
produced BEFORE the bridge bakes agent = true and looks for an ssh-agent on an agent-less
runner. `terraform apply <savedplan>` uses the values recorded in the plan file and accepts
no variable input, so a later export is inert. This is the only job in this file that
combines a saved plan with the bridge, and that is why.

── NO-OP IS A SUCCESS SHAPE, NOT A FAILURE ────────────────────────────────────────────────
Zero entries at the allowed address means the desired state is ALREADY REALISED — the arm's
own success condition, one dispatch later. Legitimate ways to land there: a re-dispatch to
re-verify, the push apply delivering first, a cancelled run after state was updated. The
gate returns 0 with outcome=noop, the apply is SKIPPED by a positive verdict rather than by
a failure, and "nothing to redeliver" is written to the step summary. (The plan's F12 said
the no-op should also skip the BRIDGE; F10 then moved the bridge ahead of the plan, so by
the time the verdict exists the bridge is already up. The `if: always()` teardown covers it.)

## git_data_host_create

See also: knowledge-base/engineering/operations/runbooks/git-data-birth.md

── #6977 — the git-data BIRTH path ───────────────────────────────────────────────

CONFIRM TOKEN: BIRTH-GIT-DATA. (The confirm input's own description deliberately does
not enumerate per-target tokens — it accreted one clause per target until no operator
read it. The token lives here and in the runbook.)

WHY THIS JOB EXISTS. Until 2026-09-14 `soleur-git-data` was declared in IaC and had
never existed: an authenticated `terraform state list` returned 201 addresses and ZERO
git-data members (it was born by this job on run 34836141887 / replaced by 34861860722).
No automated route could create it: git-data-host-replace requires
actions ⊇ {delete,create} so a first CREATE fails its server_replaced arm, its
luks_passphrase_touched arm fires on a create too, and its 5-member allow-set cannot
hold an 18-address birth fan-out. The only remaining route was an untargeted apply
from an operator laptop — no destroy-guard, no stock preflight, and a plan of that
shape taken 2026-07-27 carried NINE destroys. That was a standing violation of
hr-all-infrastructure-provisioning-servers.

A NEW DISPATCH JOB INHERITS NOTHING (ADR-145). The per-PR `host_creates > 0` HALT is
a separate inline copy in the `apply` job whose `if:` is mutually exclusive with this
one, so for this path the sourced birth gate is the ONLY check.

THIS JOB CARRIES THREE MECHANICAL INTERLOCKS PLUS THE PLAINTEXT-ID INTERLOCK (#11194). THE
RUNG-2 INTERLOCK HOLDS WHILE THE COMMITTED EVIDENCE HASH DIFFERS FROM THE TREE'S; THE
PLAINTEXT-ID INTERLOCK HOLDS WHILE `git_data_volume_id` IS NON-EMPTY.

(Dated 2026-10-28, a fact and not a live verdict: the evidence has been stale since #11342
changed a hash-bound payload, and the `git_data_volume_id = ""` change is #11449.)

An earlier version of this header read "STILL HELD, BY TWO GATES". That inverted the
moment the rung-2 boot evidence merged, which is exactly the drift a comment asserting
a live verdict invites -- so it now states what the gates ARE rather than what they
currently answer. What held the route before the birth was the runbook's
DO-NOT-DISPATCH banner (cleared by PR #8128, merged 2026-09-14) and the environment approval;
the approval was then the remaining hold (until 2026-10-27, when #11342 made the rung-2 evidence
stale, and 2026-10-28, when the plaintext-id interlock was added). The environment approval
reports prevent_self_review:false with a single reviewer (declared nowhere in this
repo's Terraform, so that is the provider default rather than a chosen setting).

(1) The birth-readiness (sentinel) interlock RELEASED as of #6982. It held because
cloud-init-git-data.yml emitted nothing off-host and nothing in its boot path failed
closed, so a green apply and a dark host were indistinguishable and ADR-145's readiness
gates had no analogue here (nothing to poll). #6982 shipped the emitter:

  grep -vE '^[[:space:]]*#' apps/web-platform/infra/cloud-init-git-data.yml \
    | grep -c 'sentry_dsn'          # => 2 (was 0; the gate's sentinel, non-comment)

(2) The RUNG-2 REHEARSAL interlock HELD until the evidence landed. Releasing (1)
retired the only mechanical hold on this route, which left the birth held by the
runbook's DO-NOT-DISPATCH banner alone — prose, in a different file from this button, and an earlier revision of THIS
COMMENT said "the interlock is released", inviting the dispatch the banner forbids.
ADR-149's own Alternatives table rejects a capability held only by prose. So the rung-2
precondition is now enforced here: git_data_rung2_rehearsal_gate requires committed boot
evidence hash-bound to the template being dispatched, and re-holds automatically on any
later edit to cloud-init-git-data.yml. (Dated 2026-10-28: the evidence is stale again since
#11342 changed a hash-bound payload, so this interlock holds the route today; a fresh rehearsal is
the owner's paid-host act, `plan_only` holding it is tracked in #11460. `plan_only` also holds here.)

Rung 2 — booting the rendered template once on a throwaway host outside the
hcloud_server.git_data address — is carried as #7025's own precondition and was
deliberately NOT inherited as a pass from #6982's rung-1 container rehearsal. See
ADR-149's release checklist and its #6982 disposition table for what each item
delivered. The evidence landed (PR #8126, run 34768256297) and the banner was
cleared (PR #8128).

DELTAS FROM web_host_create, each evidenced rather than inherited:
  • SINGLETON, not a for_each map — no host key input, and the gate's `def allow:`
    takes no key argument.
  • NO image digest pin. git-data has no image var and no host_scripts_content_hash,
    so the amd64 assert, the GHCR login, the digest freeze and the coherence preflight
    have no analogue. Omitted rather than faked.
  • A LUKS BOOT DEPENDENCY the web host lacks (P12/P13).
  • NO firewall-attachment fan-out risk: hcloud_firewall_attachment.git_data is
    `server_ids = [hcloud_server.git_data.id]`, a direct singleton, unlike the web
    fleet's for-loop. No other hcloud_server can enter this plan's closure, which is
    why the gate's reboot arm is a backstop here rather than live coverage.

### Birth fan-out target notes (relocated from the `git_data_host_create` plan step, #11194)

Moved verbatim from the workflow comment to keep `apply-web-platform-infra.yml` under its byte gate (#8361):

```
(#6982) 18 -> 20: doppler_secret.git_data_ssh_host (ADR-149 item 5 — without it
every account deletion files a FALSE Art. 17 erasure-failed event from the moment
the host exists) and doppler_secret.git_data_betterstack_logs_token (the ingest
token the post-Doppler emits read). BOTH join the gate's PRESENCE half, never its
entailed loop: entailed demands `creates == 1`, and on a resumed dispatch these
legitimately re-plan as no-ops, so requiring a create would be a permanent wedge.

Five more would not be pulled by the server's own graph. Note this PR's two
depends_on edits changed their DIRECTION even though it does not change the
conclusion: the three doppler_secret SSH halves are now DOWNSTREAM of the server
(issue AC4), and the LUKS passphrase pair is now UPSTREAM of it (P13). Neither is
reached by `-target`'s upstream closure from the server alone, so both stay
explicitly targeted.
```

### Plaintext-id interlock placement (#11194)

The interlock step is UNCONDITIONAL in both dispatch jobs: the census suite's G5c row (ADR-241 D-Guard-5) forbids any `if:` on a gate step, because a condition is a way to skip it. In `git_data_host_replace` a refusal is downgraded to a warning only when `PLAN_ONLY` is exactly the string `true` (unset, empty or any other value blocks), because a `plan_only` dispatch grades a real plan with the plaintext-free gate and stops before any apply, so there is no host to destroy; the verdict still prints (CTO ruling, `decision-challenges.md` row H). `git_data_host_create` ignores `plan_only` (it is a workflow-level input the create job does not read) and always blocks. Both steps capture the function's output (`if ! v="$(git_data_plaintext_id_interlock ...)"`), echo it to the step log, and put the CR/LF-stripped verdict inside the `::warning::` / `::error::` text, because an annotation has no "verdict above"; the remedy in the annotation is generic ("usually: set git_data_volume_id to \"\" via #11449") since the function aborts for several reasons. The verdict carries a line number, never the value.

### #6453 stock preflight rationale (relocated from the `git_data_host_create` plan step, #11194)

Moved verbatim from the workflow comment to keep the file under its byte gate (#8361):

```
#6453 STOCK preflight. GATED rather than excluded, unlike the sibling additive
path inngest-host, and the difference is the fan-out. The birth gate above proves
the plan is the exact scoped birth; it cannot prove the create is FEASIBLE.
terraform creates this host's dependencies FIRST — the workspaces volume and the
per-host Better Stack heartbeats — and only then the server. So a server_type with no
stock in the target DC does not fail cleanly here: it strands a 20 GB volume
attached to nothing, plus the heartbeat resources for a host that will never
exist. That is not "recoverable, not a strand" (the inngest-host reasoning, which
holds for a host with no such fan-out) — it is billed debris and a dirty state
slot, caught by a gate we already own and can run in 2 seconds.

CORRECTION, recorded because the earlier wording was load-bearing and false: this
comment used to say the stranded heartbeats "will therefore PAGE as down", and
that was the headline argument for gating rather than excluding. They do not page.
web-probe.tf declares both with `paused = true` + `ignore_changes = [paused]`, and
the ONLY unpause path is the `Arm web-host probe heartbeats` step in the `apply`
job, whose `if:` is mutually exclusive with this one. The gating decision survives
on the stranded-volume argument alone; the false-page claim does not, and a
decision defended by a false premise is one review away from being reverted for
the right reason.

KNOWN GAP (not fixed here): the same fact means a SUCCESSFUL birth also leaves the
new host's heartbeats paused, so it has no active heartbeat coverage until a
later merge-to-main apply arms them. The Dispatch summary says so explicitly.

```

### keyward B-2 steps (#13890)

Same preconditions step, readback step and `timeout-minutes` 50 -> 105 as `git_data_host_replace` (see its "keyward B-2 steps" subsection). A birth enrolls a label for the first time, so the window it waits for is the first `prd` window (no `--expect-kek`).

## web_host_create

See also: knowledge-base/engineering/operations/runbooks/web-host-birth.md

Selected by `-f apply_target=web-host-create -f web_host_key=<key>` (#6730, ADR-145).
THE web-host BIRTH path — the one automated route allowed to create an
hcloud_server.web, where every other route HALTs on host_creates > 0.

THE HALT IS INVERTED HERE, NOT REMOVED. "must never create a host" becomes "must
create exactly the one host that was authorized, and nothing else". That distinction
is the whole design: weakening the HALT globally would reintroduce #6416 (a host born
via the per-PR apply gets its server but not its hcloud_server_network attachment, so
it comes up with no private IP and, transiently, no firewall). A NEW DISPATCH JOB
INHERITS NOTHING — the per-PR HALT is a separate inline copy in the `apply` job whose
`if:` is mutually exclusive with this one — so the sourced web_host_birth_gate is not
defense-in-depth behind an existing check. For this path it is the ONLY check.

THE -target SET IS THE WHOLE PER-HOST FAN-OUT, and each member is there for a reason
that has already cost an incident or is one bad boot away from doing so:
  • hcloud_server.web / hcloud_server_network.web  — the server WITHOUT its private
    NIC is #6416 exactly.
  • hcloud_volume.workspaces + attachment          — /mnt/data; server.tf's user_data
    interpolates the volume id, so the host cannot even render without it.
  • cloudflare_record.app                          — `content =
    hcloud_server.web["web-1"].ipv4_address` (dns.tf). `-target` is transitive UPSTREAM
    only, so this DEPENDENT never enters the plan on its own: a web-1 birth would
    otherwise finish green with app.soleur.ai still resolving to the dead host's IP, and
    the runbook's own verification step would fail with nothing explaining why. On a
    web-2 birth it plans as a no-op (web-1's address is unchanged), so including it is
    free there and load-bearing for the case the path is documented to serve.
  • hcloud_firewall_attachment.web                 — a SINGLETON over
    `[for h in hcloud_server.web : h.id]`. hcloud provider 1.63.0 documents that this
    resource (unlike hcloud_server.firewall_ids) does NOT attach before first boot, so
    omitting it means the new host is briefly reachable with no firewall. Including it
    is what drags every OTHER web host into the plan — which is why the gate carries a
    reboot arm and an allow-set: web-1 must come along as a no-op or not at all.
  • the 4 web-probe resources                      — web-probe-envwrite.sh resolves
    WEB_NIC_GUARD_URL_<KEY> / WEB_ZOT_CONSUMER_URL_<KEY> from Doppler ON the fresh
    host, so omitting them births a host whose probes have no URL to beat to. Including
    them REGISTERS the heartbeats; it does NOT arm them — web-probe.tf ships both
    `paused = true` + `ignore_changes = [paused]`, and the only unpause path is the
    `Arm web-host probe heartbeats` step in the `apply` job (ADR-117: measure a real beat
    before arming). So this target set is necessary-but-not-sufficient for coverage, and
    the born host is unmonitored until a later merge-to-main apply arms it. That is a
    deliberate consequence of ADR-117's measure-then-arm ordering, not an oversight —
    but it is disclosed in the Dispatch summary rather than left for the operator to
    discover from a silent host.
proxy-TLS is DELIBERATELY ABSENT: those resources are singletons, not a
`for_each = var.web_hosts` fan-out (verified against proxy-tls.tf), so there is no
per-host member of them to birth.

ADR-128's five carried-forward MUSTs are implemented as named steps below: R1 (DSN
non-empty BEFORE any create), R2 (surface the fresh host's boot telemetry), R3 (EU
data plane), R4 (client-side filter — the events endpoint ignores `message:`), R5
(`if: always()`, so a green apply still proves the probe fired).

A GREEN APPLY IS NOT A GREEN BOOT. `runcmd` is once-per-instance: a host that aborts
at stage=verify is not repairable by a reboot, only by replacement. That asymmetry is
why the coherence preflight is mandatory and PRE-apply, and why R2 exists at all.

### Escrow readiness preflight (web_host_create, web_host_replace) and the workspaces passphrase HALT (apply), #9377

Relocated here from the workflow (ADR-231: the workflow file is near its byte gate, so rationale lives in this file and
the logic lives in committed scripts).
A third consumer runs the same script outside a birth: the dispatch-only, read-only diagnostic `web-host-escrow-diagnose.yml` (ADR-241 D2 note, 2026-10-04), so an agent can ask whether escrow is ready before it dispatches one. It is not a host-creating job, so the census below does not apply to it.

**The preflight step.** Both birth routes run one step, `bash scripts/web-host-escrow-preflight.sh`, after the ADR-128 R1
backend-credentials step and before `Terraform init` (the R1 step is deliberately the first reader of Doppler, so the
preflight follows it rather than preceding it). It runs `scripts/check-web-host-escrow-config.sh --live` and fails closed:
exit 1 (a required name is missing), 2 (usage or no credential) and 3 (Doppler unreadable) all fail the step, and none is
read as absence. It has no `if:`, no `continue-on-error` and no `|| true`, and `timeout-minutes: 2`. The checker reads
names only, so it proves the web-class config carries the key, bucket, endpoint and R2 pair names; it cannot prove the
values are right. A present but wrong R2 pair passes it and surfaces later as a paged `escrow=missing` from the
provisioner (its `reason=` is decoded in `web-host-replace.md`; that page shares the paging rule's 35-minute throttle, which is
fleet-wide and spans boots because all boot events share one Sentry issue group, so the stage is also read directly after a birth). The cause map (which missing name means the push-apply has not run, which means the live R2 mint is still
pending) lives in the checker's own output, not here.

**Why a wrapper.** `--live` needs a token that can list both configs: a workplace-scope token (`TF_VAR_doppler_token_tf`,
exported masked by the Tier-B loader, or the `prd_terraform` secret `DOPPLER_TOKEN_TF` in the legacy arm); the step's own
config-scoped token exits 3. The wrapper prefers the environment value, otherwise reads exactly one named secret (never
`doppler run`, which would hand the checker every `prd_terraform` secret), refuses xtrace first, shape-checks a fallback
value before masking it, and keeps the value out of argv, files, `GITHUB_ENV` and stdout. One reusable script keeps the
single-use web-2 rebirth workflow (#9372) to one added line, and `web-host-escrow-preflight-census.test.ts` makes any
job that runs `terraform apply` with a `-target` or `-replace` of `hcloud_server.web[` carry it. The step runs after the
reviewer approval of the dispatch environment, so a refused birth spends one approval; moving it to a preceding ungated
job is recorded as a taste call in the #9377 decision challenges. The provider token is write-capable; a read-only
preflight token is a tracked deferral (<https://github.com/jikig-ai/soleur/issues/9461>). *(2026-10-12 (#9372): the single-use rebirth workflow named above is deleted; the census still applies to every remaining job that runs `terraform apply` with a `-target` or `-replace` of `hcloud_server.web[`.)*

**The widened HALT in `apply`.** `luks_passphrase_rotations` (the jq counter in
`tests/scripts/lib/destroy-guard-filter-web-platform.jq`) now covers six addresses: the inngest pair and, for the
workspaces store, `random_password.workspaces_luks`, `doppler_secret.workspaces_luks_key`,
`random_password.workspaces_luks_web` and `doppler_secret.workspaces_luks_web_key`. The HALT sits before the
`destroy_count` sum and outside it, so `[ack-destroy]` cannot reach it: a replace of a password also trips
`resource_deletes`, and acking an unrelated delete in the same merge would otherwise ack the rotation with it. A first
`create` stays legal (the web-class pair had never been applied when this gate was written, so the swap to a distinct password was a first create; it was applied on 2026-10-04, so a later change is not);
`update`, `delete`, `forget` and an unreadable verb list stop the apply. The remediation text names the supported rotation
(a header re-key, then an intentional state change under review, never a replace) and the recovery from a tainted first
create. After the swap web-1's password leaves the push-apply graph; its addresses stay in the list as defense in depth.
`[skip-web-platform-apply]` is the only bypass and skips the apply entirely.

> **Superseded 2026-10-06 (#9372), in part, from the merge of the retirement change:** the sentence "A first `create` stays
> legal" is no longer true for the web-class passphrase (`random_password.workspaces_luks_web`). The HALT now counts a
> `create` of it and refuses it, with no acknowledgement path. A first `create` stays legal at the other five addresses,
> the web-class key copy (`doppler_secret.workspaces_luks_web_key`) included: a create of the copy alone restores the same
> state-held value, and a missing copy is itself an incident. The single-use escrow-create workflow is retired, and there
> is no documented or verified automated recovery for a lost passphrase entry: importing the existing value is not a
> supported route (measured in a sandbox with the lock-pinned random provider, the import plans `special = true -> false`,
> a forced replacement that `prevent_destroy` refuses and that, forced, would mint a new passphrase). The live value is
> unharmed while its Doppler copy exists; merge with the kill-switch line and escalate to the owner, who decides the repair
> (the state backend has no versioning, ADR-006). Whether an import plus a state-attribute fix yields a clean plan is
> unmeasured and tracked on #9572. The text above is kept as the dated record.
>
> **Superseded 2026-10-10 (#9879), in part:** "the other five addresses" above is now "the other four". The HALT also counts
> a `create` of `random_password.inngest_redis_luks` (the inngest recut route that made a first create legal is retired,
> #8285), alone or together with its Doppler copy, so a first `create` stays legal only at `doppler_secret.inngest_redis_luks_key`,
> `doppler_secret.workspaces_luks_web_key`, `random_password.workspaces_luks` and `doppler_secret.workspaces_luks_key`. A
> create of the inngest Doppler copy alone still restores the same state-held value. While state has lost the passphrase
> entry, every merge's per-merge apply halts until the owner repairs state (see ADR-282 and the runbook
> `inngest-luks-cutover-6894.md` section 5c). The text above is kept as the dated record.

**The relay hello-key HALT in `apply` (PR A of #8211 / #12167, CTO ruling F1).** A second, separate non-ackable counter,
`relay_hello_key_changes` (same jq file), covers `random_bytes.proxy_hello_hmac` and
`doppler_secret.proxy_hello_hmac_key`, the pair in `apps/web-platform/infra/proxy-hello-hmac.tf` that mints
`PROXY_HELLO_HMAC_KEY`.

- **What it stops.** A planned `update`, `delete`, `forget`, a state move off either address (`previous_address`, any verb) or an unreadable action list at either address, and a `create` of
  `random_bytes.proxy_hello_hmac`. A lone `create` of the Doppler copy reads 0 (it restores the state-held value and a
  missing copy must stay repairable), and the routine merge shape (both `no-op`) reads 0. Both addresses are
  `[0]`-indexed in a real plan, so the match goes through `luks_passphrase_base`, like the LUKS lists.
- **Why a dedicated counter and not two more LUKS rows.** The LUKS set protects data already encrypted under the old
  value, and its HALT wording, the parity test's six-address grep form and the destroy-guard suite's exact floor are all
  LUKS-worded. A change to this pair is a different failure: since the signed relay hello the key is read, and both web
  hosts take it from Doppler at container start, so a replaced or edited value leaves the hosts disagreeing on the key
  and every relayed session whose lease sits on the other host is refused. That is a **relay outage**, not data loss, and
  the HALT text says so (no LUKS wording).
- **Why non-ackable.** The counter is read before and outside the `destroy_count` sum, exactly like the LUKS HALT:
  a replace also trips `resource_deletes`, and `[ack-destroy]` cannot tell it from an unrelated delete in the same merge.
- **UNWEDGE.** `[skip-web-platform-apply]` on the merge commit is the only bypass. It skips the apply and performs
  nothing. The HALT's "Intended rotation" remediation says escalate, not here: an intended rotation has no per-merge
  route, so stop and escalate on #12538. The rotation route and its rationale are ADR-323 Decision 9 (as amended
  2026-11-10).
- **Retiring the relay.** Turning `host_proxy_tls_enabled` off plans a destroy of this pair, so that route is **closed on
  the per-merge path** by this HALT (ADR-118 states it). Retiring the relay needs a separately reviewed route, and
  `PROXY_HELLO_HMAC_KEY` must leave `apps/web-platform/scripts/verify-required-secrets.sh` (the release-time presence
  gate) in the same change, or every deploy is blocked on a key that no longer exists.
- **Reach.** The pair is `-target`ed by the `apply` job and by no other job or workflow file
  (`terraform-target-parity.test.ts`); only `apply` carries the HALT.

## MAIN plan step: the allow-list history (#7539)

Relocated from the comment above the MAIN plan step (`Terraform plan (allow-list, non-SSH resources only)`) on 2026-11-17
(#12726), to keep the workflow under the size gate (`workflow-file-size.test.ts`) when the flip-silence canary pair added
two `-target` lines. The step comment keeps the GROUP BY TRANSPORT rule and the enforcement pointer. Verbatim, as it stood
after that rule:

```text
This instruction already said so and did not hold: it landed 2026-05-20
and `terraform_data.inngest_consumer_probe_install` was appended six
lines beneath it on 2026-08-12, batched beside the other
inngest-consumer resources by feature (#7539). Prose is not the
enforcement -- Guard 1 in
plugins/soleur/test/terraform-target-parity.test.ts is, and it fails
the PR rather than the apply.

`scheduled-terraform-drift.yml` is a 12h backstop for a FORGOTTEN
resource; it did not surface #7539, because a MISPLACED resource is
declared and targeted -- just on the stage that cannot provision it.
```

**The two `inngest_cutover_flip_silent_canary` `-target` lines outlived their pair by one apply (#12726, tracker #12878).**
This note sits here because the MAIN plan command is one backslash-continued line, and a `#` among its `-target` lines
would break the command. PR 13218 deleted the canary blocks and kept these two bare lines, with both addresses in the
census `INTENDED_DESTROYS`, for its own destroying apply: a bare target on an address with no configuration is what plans
the delete. It merged on 2026-12-02 with its standalone `[ack-destroy]` line, after the owner's typed go; its push apply
(run 46827849223) destroyed exactly the two addresses, and the vendor reads on #12878 found them absent. The cleanup PR
then removed the lines and both `INTENDED_DESTROYS` entries, as the egress canary's retirement did (#12268 kept its lines
and added the entries, #12306 removed both). The pattern for the next retirement: never remove the lines or entries before
the destroy is proven.

## Comment prose relocated from the apply step

The workflow file is held under the size gate (`workflow-file-size.test.ts`); prose that used to sit in the apply step's
comments lives here. Verbatim, as it stood above the `host_creates` read (#6416):

```text
host_creates (#6416): a pure `+ create` of an hcloud_server
(hcloud_volume dropped #6919/T55 — a for_each volume fan-out for a
legitimate new web host is not a host birth). INVISIBLE to all three
counters above (no delete, no
nested-block shrinkage, not an ["update"]). This apply path must
NEVER birth a host: `-target` is transitive at the RESOURCE level, so
cloudflare_record.app (dns.tf) and hcloud_firewall_attachment.web
(firewall.tf) each pull the whole hcloud_server.web for_each map —
but the map's hcloud_server_network attachments are NOT
target-reachable. That asymmetry is exactly how soleur-web-2 came up
with no private-net IP, unable to reach zot at 10.0.1.30:5000, while
still serving as a CF tunnel connector replica (ADR-114 I1). Such a host
also boots with NO firewall (hcloud provider 1.63.0:
hcloud_firewall_attachment does not attach before first boot, unlike
hcloud_server.firewall_ids). Source of truth:
tests/scripts/lib/destroy-guard-filter-web-platform.jq.
```

Verbatim, the comment above the numeric validation line (counters must all be listed there):

```text
Validate counters parsed correctly — empty values from a jq
failure would silently evaluate false in the `-gt 0` test and
let destructive plans slip past the guard.

BOTH new counters are listed. This `if` is the one place two concurrent branches each
added a counter, and a merge that keeps only one side's list leaves the other counter
unvalidated — it would then read empty on a jq failure and evaluate false in its own
`-gt 0` HALT, which is precisely the fail-open this validation exists to prevent.
```

Verbatim, the comment above the `plan_ok` read:

```text
plan_ok: false means the plan JSON carried no resource_changes ARRAY,
so every counter above is 0 because nothing was read — not because
there is nothing to do. Without this, an empty or error plan document
passes every gate in this step.
```

Verbatim, the comment above the `undecidable_entries` read (#7695 review F1):

```text
undecidable_entries (#7695 review F1): any entry, at ANY address, whose actions array is
empty or not an array. `[] | any(...)` is false and `[] | index("delete")` is null, so
such an entry is invisible to every other counter in the filter — a destroy of the
inngest AOF volume or of hcloud_volume.workspaces (every user's repo tree) reads as a
clean plan with destroy_count 0, which never even demands [ack-destroy].
```

Verbatim, the comment above the `apex_move_orphans` read (#7640 PR4b, plan AC72):

```text
apex_move_orphans (#7640 PR4b, plan AC72): a `moved` block that no-opped
against absent state. The ONLY counter here that is about STATE rather
than about the text of dns.tf. Source of truth:
tests/scripts/lib/destroy-guard-filter-web-platform.jq.
```

Verbatim, the comment above the `reboot_updates` read (#5911):

```text
reboot_updates (#5911): reboot-forcing in-place update on
hcloud_server.* (placement_group_id / server_type change →
power-off reboot of the running host, 0 destroys — invisible to
the two counters above). Source of truth:
tests/scripts/lib/destroy-guard-filter-web-platform.jq.
```

Verbatim, the comment above `set -euo pipefail` in the plan step's `run:` (relocated 2026-11-17, #12844, to keep
the workflow under the size gate when `betteruptime_monitor.soleur_changelog_deep` joined the `-target` list):

```text
THIS COMMENT USED TO SAY "`-e` is intentionally omitted", AND THAT NEVER WORKED.
GitHub invokes a bare `run:` as `bash -e {0}`; omitting -e from the `set` line
cannot clear what the invocation already applied, so on a plan failure the step
died AT the doppler line and both the `rc=$?` capture and the `::error::` branch
below it were unreachable. The explicit `set +e` bracket is what delivers the
property the comment claimed. The two sibling copies of the old comment (in
apply-github-infra.yml and apply-sentry-infra.yml) were corrected under #7304,
which also shipped scripts/lint-workflow-errexit-capture.py so the class cannot
recur silently. The broader `set … pipefail`-without-`-e` audit remains #7098.
```

### Tunnel-create HALT text (relocated 2026-12-02, #13300, byte gate)

The HALT (CTO ruling R2 on #13300; ADR-329 2026-12-02 amendment) prints one line. Its fuller first text, verbatim:

```text
A tunnel token reaches a host only through create-time user_data, so a new tunnel has no running connector, and its
config moves deploy, ssh and registry onto it: the deploy webhook and CI SSH go dark.
A planned create means state lost the tunnel entry (a restore of an older state, or the entry removed from state) or
the account or zone ids moved. It is never a routine merge change.
[ack-destroy] does NOT reach this HALT (a replace also trips resource_deletes, so acking an unrelated delete would ack
the rebirth too).
Remediation: do not apply. Compare terraform state list against tunnel.tf and escalate; a tunnel rebirth is a reviewed
change that also delivers the new token to every host (ADR-329 Decision 5, ADR-304).
```

## registry_luks_recut

See also: knowledge-base/engineering/operations/runbooks/registry-luks-recut-6929.md

Selected by `-f apply_target=registry-luks-recut` (#6929, ADR-096 amendment 2026-07-24).

THE SANCTIONED VEHICLE FOR THE GUEST-SIDE-LUKS RECUT, and the removal of a live footgun.
The 2026-07-24 change made hcloud_volume.registry a RAW device: cloud-init discriminates on
`blkid TYPE` — "" (fresh) -> luksFormat; crypto_LUKS -> reuse; ANY OTHER TYPE -> FATAL.
`registry-host-replace` cannot perform a recut: it PRESERVES the volume. Forgetting the
`-replace` on the volume is likewise not a recut. (History, including the pre-2026-08-10 plaintext
FATAL: the header of `tests/scripts/lib/registry-luks-recut-gate.sh`.) This job performs the recut as ONE
ATOMIC APPLY, `-replace`ing the volume + its attachment + the server TOGETHER, so a fresh raw
volume meets the empty arm and gets luksFormatted; zot then re-fills from GHCR.

NO `environment:` — like all four host-replace/migrate jobs (only workspaces-luks-recut has
one, because it touches sole-copy /mnt/data). An `environment:` naming an UNPROVISIONED
GitHub environment silently AUTO-APPROVES (DP-11 F8), so declaring one here would add the
APPEARANCE of a reviewer gate without the gate. Authorization is the menu-ack dispatch plus
the typed confirm; CODEOWNERS gates this file.

NO job-level `concurrency:` — it inherits the workflow-level
`terraform-apply-web-platform-host` group, which is the verified-complete serializer for the
LOCK-LESS R2 backend (`cancel-in-progress: false` also prevents a cancel mid-destroy).

`timeout-minutes: 30` is load-bearing: this job holds that fleet-wide apply mutex, so
GitHub's 360-minute default would let a hung poll block EVERY merge-apply for six hours.
The D11 poller's own bound (150s + 480s) is strictly below it so its diagnostic wins over an
opaque cancellation.

THAT 30 IS ONLY A DERIVED NUMBER BECAUSE THE REHEARSAL IS NO LONGER INSIDE IT (#7277). The
multi-GB A2 rehearsal used to run here, ahead of the apply, with an UNMEASURED wall-clock —
so a rehearsal that succeeded slowly ate the post-destroy window and could push a timeout
into `terraform apply` or D11, where a timeout is a cancellation and therefore catastrophic.
It now lives in `registry_pull_path_gate`, which this job `needs:`. The clock below starts at
the apply again, which is what makes the D11 derivation valid.

Note honestly what did NOT change: the `concurrency` group is WORKFLOW-level, so the split
released no mutex. Worst-case fleet-wide apply block is now the SUM across the gate job, this
job, and `registry_store_restore`.

2026-08-20 (#7587, corrected #7657): that same workflow-level accounting moved on the OTHER
side of the file. The per-merge `apply` job went 15 → 41 and gained a `notify-apply-failure`
sibling at 5, so the routine-merge arm of this group now has a run-level worst case of
preflight 1 + apply 41 + notify 5 = 47 min rather than 15 (as of 2026-10-22 apply is 53 and the sum 59 min:
see the addendum under `## apply`) (superseded 2026-12-09: 59 and 65, see the 2026-12-09 addendum; superseded 2026-12-13, #13782 D13: 61 and 67; superseded 2026-12-30, #14987: 62 and 68). (`preflight` is chained by `needs:`
and was uncounted in the first version of this paragraph, which said 40 for what was then 41.)
This job is dispatch-only and runs by deliberate action — but "deliberate" governs when a
dispatch is ISSUED, not whether a merge apply is already in flight, and the measurement below
says it queues: over 80 completed runs of the shared group across 35 days the overlap histogram
was {0 concurrent: 69, 1 concurrent: 11}, i.e. 11 of 80 runs DID queue. Observed queue depth
never exceeded 1 and the longest run took 23.7 min. Priced consequence, because it lands on the
dispatches issued during an outage: worst-case wait for an emergency dispatch stuck behind a
routine merge apply moves from 16 min to 47 min (59 min since 2026-10-22) (superseded 2026-12-09: 59 and 65, see the 2026-12-09 addendum; superseded 2026-12-13, #13782 D13: 61 and 67; superseded 2026-12-30, #14987: 62 and 68), and this group covers `ci_ssh_token_replace`
— described in this same file as "the ONE arm that can run while the SSH bridge is dead".

### Retired job: `inngest_backstop_retire` (formerly `inngest_volume_recut`)

The dispatch-only job that retired the plaintext Inngest Redis AOF backstop volume (`apply_target=inngest-backstop-retire`,
four reviewer-approved phases: detach, wipe, teardown, destroy; dispatched three times) ran to completion on 2026-10-09 (detach run 37950928039,
wipe run 37955244979, destroy run 37958051426) and was deleted by #8285 PR B together with its gate library, its
throwaway wipe host and its five dispatch inputs. Hetzner answered `GET /v1/volumes/106261946 -> 404` at 2026-10-09T16:21:26Z.
Its predecessor `inngest_volume_recut` (#7695, `apply_target=inngest-volume-recut`) was replaced earlier by the 2026-09-20
additive LUKS cutover (ADR-142). What the job proved and in what order is recorded in
`knowledge-base/legal/audits/inngest-aof-backstop-destruction-record.md` and ADR-142's 2026-10-09 addendum; the code is in
git history at commit d7dee46bb0 (PR #9784). The LUKS volume is now the only copy of the Inngest queue and run state.

Heading level is deliberate: a `## <id>` heading here must be matched by a `# Rationale: ... §<id>` pointer in a workflow
(`workflow-file-size.test.ts` enforces both directions), and no workflow carries one for this job any more.

## apply/Measure the apex origin (ADR-194 Hypothesis Z)

Tunnel ingress origin verification (#6594 / ADR-114 I2).

WHY THIS EXISTS: `terraform apply` of a Cloudflare tunnel config ALWAYS
succeeds — CF accepts an ingress `service` without ever checking the origin is
reachable. So a wrong origin (bad IP, wrong port, an un-converged private NIC)
applied GREEN and took out the management plane silently. Nothing else caught
it: apply-deploy-pipeline-fix.yml does NOT fire on tunnel.tf (its `paths:`
lists explicit .sh files + server.tf), and the SSH bridge's readiness check is
`nc -z 127.0.0.1 2222`, which proves only that the LOCAL cloudflared listener
opened — true whether or not the origin answers. A tunnel.tf-only merge had
ZERO post-apply verification: the same "closed by construction, verified by
nothing" defect (#6425/#6594) this change exists to retire. Do not delete
without a replacement that reads the LIVE config plane.

Two instruments, because they prove different things:
  (a) CF API config read-back — authoritative, vantage-free. Proves the edge
      holds the config we intended.
  (b) HMAC probe of /hooks/deploy-status — proves the pinned origin is
      actually SERVING. (a) cannot: a perfect config pointing at a dead origin
      reads back clean.

Deliberately NOT a data-plane distribution check: connector selection is
colo-STICKY (scheduled-inngest-health.yml — on 2026-07-15, 10/10 identical EU
reads "proved" inngest was down while a US runner read it healthy). Polling N
times from one runner colo samples ONE sticky binding N times, not a
distribution. (b) asserts an INVARIANT (the route serves), which is
colo-independent and needs no control arm.
HYPOTHESIS Z, MEASURED RATHER THAN ASSERTED (ADR-194 PR3).

cf-pages.tf said the branch of Z "is measured AFTER this applies, by
apex-origin-probe.sh". Nothing invoked it: the probe was wired to no
workflow, and deploy-docs.yml's build-identity probes do not fire on an
infra-only merge (their paths do not match). So under Z-true with
content-identical origins, the apex origin could move and NOTHING would
observe it — the project's first datum on Z depended on a human
remembering to type a command. This step is that measurement.

REPORTING-ONLY, deliberately. Both verdicts are legitimate at this stage:
SERVING-FROM-GITHUB-PAGES means Z is false and the record swap (PR4) is
what moves the origin; SERVING-FROM-CLOUDFLARE-PAGES means Z holds and
attachment already moved it. Neither is a failure — the failure mode this
step exists to end is having no record at all. UNREACHABLE is the one
result worth alarming on, and it exits non-zero into the summary.

`if: always()` so a failed apply still records where the apex is pointing,
which is exactly when you most want to know.

## git_data_host_replace

> **Dispatch gating (#11194, ADR-239 Amendment 2026-10-28).** This job, `git_data_host_create` and the rotate selector no longer `-target` the retired plaintext volume and attachment, and their gates no longer demand them; a create, update, delete or forget on either address is refused as out-of-scope (a `no-op` or `read` is not a change). Each runs a plaintext-id interlock before it plans and refuses while `git-data.tf` passes a non-empty `git_data_volume_id` to `module "git_data_userdata"` (that literal names the plaintext device destroyed on 2026-10-27); under `plan_only` this job reports the verdict without blocking and stops before any apply, and `git_data_host_create` ignores `plan_only` and always blocks. The verdict is echoed to the step log and carried inside the `::warning::` / `::error::` annotation (an annotation has no "verdict above"); the remedy text there is generic because the function aborts for several reasons (usually: set `git_data_volume_id` to `""` via #11449). The rung-2 evidence gate holds this job too (stale since #11342, and `plan_only` also holds there), so the interlock reaching PASS releases nothing by itself. Release sequence, the drift issue and the unrehearsed empty-id boot (#10296): the banner of `git-data-birth.md`.

Selected by `-f apply_target=git-data-host-replace` (#6242, ADR-103). git-data.tf +
git-data-luks.tf + network.tf resources are OPERATOR_APPLIED_EXCLUSIONS (ADR-068; exceptions that ride the
per-merge apply: `hcloud_primary_ip.git_data_v4`, `hcloud_volume.git_data_luks` for updates only, and the two git-data
heartbeats with their URL secrets) —
deliberately NOT in the per-PR `-target=` allow-list, and the per-PR path bridges over SSH
to the EXISTING web host so it cannot reprovision the git-data host at all. Before this job
git-data had ZERO non-SSH reprovision path (a standing hr-prod-host-config-change-immutable-
redeploy gap on the fleet's most irreplaceable data store). This scoped -replace is the
sanctioned non-SSH reprovision path (mirrors registry_host_replace / inngest_host_replace):
it re-runs the git-data cloud-init WITHOUT SSH and WITHOUT touching the data volume.

Scope: the server + its 3 id-referencing dependents (plus the host-key pin pair, #7226); the
LUKS data volume + the LUKS passphrase are PRESERVED BY OMISSION — an untargeted resource
cannot be planned for destroy. (Until #11194 the scope also named the plaintext volume
attachment; that address was destroyed on 2026-10-27 and is retired.)
  hcloud_server.git_data                   (-replace: force a fresh cloud-init boot)
  hcloud_server_network.git_data           (network.tf — server_id ForceNew → replace;
                                             else the new host has no private NIC 10.0.1.20)
  hcloud_volume_attachment.git_data_luks   (git-data-luks.tf, `resource "hcloud_volume_attachment"
                                             "git_data_luks"` — server_id ForceNew → replace;
                                             else /mnt/git-data-luks — LUKS at-rest store —
                                             boots UNMOUNTED)
  hcloud_firewall_attachment.git_data      (git-data.tf — server_ids update-in-place;
                                             registry-style INCLUDE — else the fresh host boots
                                             NAKED on its public IPv4/IPv6)
LUKS re-open on fresh boot is SAFE because the passphrase is unchanged: the idempotent isLuks
skip (cloud-init-git-data.yml:152-173) re-opens the existing header with no luksFormat. This
holds ONLY while random_password.git_data_luks / doppler_secret.git_data_luks_key are OUT of
scope — the sourced git_data_host_replace_gate's luks_passphrase_touched backstop asserts it.

The sourced git_data_host_replace_gate (no [ack-destroy] bypass) reads the STRUCTURED plan
JSON and ABORTS unless the plan is EXACTLY this scoped recreate with the LUKS volume preserved.

### keyward B-2 steps (#13890, ADR-341 amendment 2026-12-14)

The same additions sit in `git_data_host_create`; read this subsection for both jobs.

- **`Keyward preconditions (assets, B-3, pin, window)` step (T4, T5, PR-C1, PR-C8).** Sources `scripts/lib/git-data-keyward-preconditions.sh` and calls `kw_preconditions "$APPLY_TARGET"` after the plan and destroy-guard and before the boot-trail anchor, so the anchor is never stale; `timeout-minutes: 30` covers the 20-minute window poll. It is unconditional (no `if:`): the G5c census forbids `if:` on gate steps, so `plan_only` runs it too, where it runs every static check, reads `window-open` once, prints what it would decide and exits 0. Order is cheapest first and the window poll last, so a refusal never spends a single-use window: the pinned release assets and their sha256, then the B-3 check (the running web build must contain `apps/web-platform/server/git-data-availability.ts` and the Sentry rule `git-data-unavailable` must be live and enabled; the build-file arm, the `/health` arms and a missing, disabled or duplicated rule have no bypass, but a failed Sentry rule read is `b3_rule_unreadable`, which the override below bypasses, D-2), then the primary-IPv4 printout (a read-only Hetzner read of `hcloud_primary_ip.git_data_v4`, printed with the exact `keyward-window-line.ts` command at the `polling window-open` line; `verdict=pin_unreadable` if it cannot be read), then the window poll (`/v1/window-open?label=prd` every 15 s for up to 20 minutes, `verdict=no_window` on timeout; an override run reads it once, D-7). The pinned-asset check refuses `verdict=asset_missing`. The only bypass is `unpaired_replace=true` with an `unpaired_reason` that starts with `UNPAIRED-REPLACE:`, and it bypasses `no_window` and `b3_rule_unreadable` (D-2): it first sends the `keyward_unpaired_replace` audit to Sentry (`git-data-keyward-unpaired`) and Better Stack (tagged `b3_rule=unreadable` for the second bypass), writes `::error UNAUDITED` and proceeds if one sink fails (D-4 upholds D3a), and refuses `verdict=audit_unsent` when neither took it (no GitHub-issue sink: the job token is `contents: read` + `actions: read` only, decision-challenges D3a). The decisions live in the lib, driven by `tests/scripts/test-git-data-keyward-preconditions.sh`; the workflow holds a thin call. Inputs reach it only through `env:`.
- **Keyward enroll readback step (T7, PR-D3).** `if: ${{ !cancelled() && steps.apply.outcome == 'success' }}`, after the boot poll. It sources `scripts/lib/keyward-enroll-readback.sh` and calls `keyward_enroll_readback_step prd "$SINCE"` with the boot anchor's epoch, reading the new host's `keyward_enroll_ok` row from Better Stack (field-scoped on stage, label and server id; anchored on the ingest clock) and printing the exact `ack-recovery` command. It returns 0 on every outcome: a missing or failed enroll leaves the host on the Doppler path, which still opens the volume, so it must not red a replace whose volume is mounted. `DOPPLER_TOKEN` is the same `prd_terraform` binding the boot poll uses.
- **`timeout-minutes` 50 -> 105 (S19; re-priced in review, K2.6 and fix round 1).** The preconditions step is priced at its own 30-minute step cap (asset GETs, B-3, the 20-minute window poll and the audit) and the readback at its 600 s wall-clock deadline plus one 50 s read (11 minutes). The floor also counts the `Load the rotated git-data pin` step (its `REDEPLOY_TIMEOUT_S` of 1,200 s) and its 20 s server-id lookup, which the first floor left out. With the 27-minute boot poll, 10 minutes for plan and apply and 5 for the steps before plan, the floor is about 104. The window poll runs before the delete and the readback after pin-load, so neither adds downtime.

## registry_store_restore

── the chained REAL restore (#7277) ────────────────────────────────────────────────────────

THIS IS THE LOAD-BEARING HALF OF THE DESIGN. The D10 rehearsal is its pre-destroy safety
net, not its equal: the rehearsal proves the restore SCRIPT is correct against a real
registry HTTP API, while THIS job exercises the actual path, with the actual credentials,
against the actual sink.

WHY A SEPARATE JOB AND NOT ANOTHER STEP IN registry_luks_recut. That job's
`timeout-minutes: 30` is explicitly load-bearing — it holds the fleet-wide apply mutex, and
its own comment records that D11's 150s + 480s bound sits strictly below the timeout "so its
diagnostic wins over an opaque cancellation". Adding a multi-GB restore inside that budget
breaks the invariant, and a timeout is a CANCELLATION: store destroyed, restore half
applied, no `::error::`, and the Dispatch summary — the only emitter of the NEW volume id,
without which the next recut is blocked — never runs. A partially populated registry is
worse than an empty one, because tag lookups then succeed for some refs and not others.

Splitting gives the restore its own budget and keeps the recut job's cancellation semantics
intact.

IT DOES NOT RELEASE THE MUTEX, and an earlier revision of this comment claimed it did. The
`concurrency:` group is declared at WORKFLOW level, so it is held for the whole RUN — this
job inherits it and cannot release what a sibling job holds. Worst-case fleet-wide apply
block therefore goes from 30 to **135 minutes: 45 (registry_pull_path_gate) + 30
(registry_luks_recut) + 60 (this job)**. An earlier revision of this line said "90 (30 + 60)",
which was correct until #7277 split the authorization gate into its own job and then silently
understated the block by the gate's 45. A comment that half-corrects a number is worse than
one that never claimed it, because it reads as already-audited — so when a job is added to
this chain, this arithmetic moves with it. That is still far better than the 360-minute
default the 30 was chosen against, but it is 4.5x the number that comment defends, and saying
otherwise would be naming a property the change does not have. Genuinely releasing it needs a
SEPARATE WORKFLOW (workflow_run), not a chained job — tracked, not done here.

### Why the exit-5 annotation must not say rotate

Moved from a comment in the restore step's `case "$rc"` block (ADR-231 section 2), verbatim; "here" below means that block's exit-5 arm in the workflow:

DO NOT reinstate "rotate ZOT_PUSH_*" here. This annotation is the first thing the
operator reads, and rotating is the one action that makes this PERMANENT:
/etc/zot/htpasswd is baked ONCE at boot from the ISOLATED soleur-registry/prd
config, so a hand-rotation of soleur/prd desyncs CI from a host that will not
re-read anything until it is replaced. The runbook was corrected first and this
string was left behind — which is worse than never fixing either, because the
runbook is the document the annotation is supposed to route people INTO.

### Why the restore step names DOPPLER_TOKEN and not DOPPLER_TOKEN_PRD

Moved from a comment in the restore step's `env:` block (ADR-231 section 2), verbatim:

DOPPLER_TOKEN, not DOPPLER_TOKEN_PRD. The Doppler CLI reads `DOPPLER_TOKEN` (or
`--token`); it does not know the `_PRD` suffix. This step declared the suffixed name,
referenced it NOWHERE in its body, and called `doppler secrets get` bare -- so the CLI
ran unauthenticated and returned "you must provide a token", the sink credentials came
back empty, and the engine aborted exit 3 (SINK unavailable).

It failed POST-DESTROY. The store was already wiped when this ran, so the one job whose
entire purpose is refilling it could not read the credential it needed. The bridge step
directly above sets `DOPPLER_TOKEN` correctly and succeeded, which is what made the
failure look like a bridge problem in the log.

This was LATENT behind the D10 gate: A2 had never once passed, so this leg had never
run. Fixing A2 did not create this bug, it exposed it -- a saga only ever surfaces its
FIRST broken step.

### Why the restore job's if: is explicit

Moved from the comment block above the job's `if:` (ADR-231 section 2), verbatim:

EXPLICIT, not inherited. A following job defaults to success()-of-needs, which would skip
the RESUME arm — and the resume arm IS the empty-store state this job exists to end. It
keys on the upstream FLAG rather than on `needs.<job>.result` so it does not fire on paths
where the store was never emptied (most visibly a legitimate D10 refusal, where the store
is intact).

`!cancelled()` rather than `always()`: on a genuine cancellation the store's state is
unknown, and starting a multi-GB write into it is not obviously safe.

The `== 'true'` comparison is safe against the Actions loose-equality trap: an UNSET
output is null, and `null == 'true'` casts to `0 == NaN`, which is false. The failure
direction is therefore "skip the restore", which is visible in the run's job list — not
"run it unexpectedly".

### Why exit 1 has its own restore-step arm (#10932)

Before this arm, an engine exit 1 reached the `*)` arm, whose text claims every engine code is
enumerated and carried an aside naming exit 1 as the known exception. Exit 1 is the engine's
input refusal: it exits 1 for an unknown argument, an option missing a value, the removed
`--rehearse`, a missing `--target` or `--tags-from`, an unreadable `--tags-from`, a bad
`--target`, a non-numeric `.floor`, an `.entries` that cannot be parsed or is not an array, zero
required entries, and duplicate repo:tag pairs. Every one of those checks runs before any network
call, so an exit 1 means THIS ATTEMPT wrote nothing. That is a statement about the attempt, not
about the store: the restore job can chain against a store that was not empty (the refill flag is
set before the apply, so an apply that fails before the destroy still chains it), which is why the
arm says the store is "unchanged by this step" and not "empty".

Which of those can fire here is narrower than the list. The step passes fixed arguments (the
local sink as `--target`, the downloaded pins file as `--tags-from`), so the argument checks cannot
fire, and an unreadable file is near-impossible because the artifact download and its
`if-no-files-found: error` fail earlier. What remains is a manifest-content fault (floor, entries,
zero or duplicated required pairs). In a normal dispatch the uploaded `registry-restore-pins` bytes
are the file the D10 verdict step wrote and the pull-path gate already ran the engine against, and
no step between that upload and this download rewrites the file. The traceable route to an exit 1
here is the resume arm: it skips the verdict step, so the engine never ran on this manifest in this
run, and the gate's own manifest check only asserts that `.entries` is an array carrying at least
the resolved entry count (it does not apply the engine's required-disposition, distinct repo:tag or
floor checks). The other possibility is the gate and the engine disagreeing about
a manifest shape, which is a defect.

That is why the arm does not say "re-run this job": a re-run re-downloads the same artifact
(seven-day retention) and fails identically. There is no restore-only dispatch input. A new
`registry-luks-recut` with the NEW volume id re-derives and re-rehearses the manifest before it
destroys anything, but that path is unmeasured for this failure, so the arm and the runbook row stay
conservative: read the engine's own `::error::` line and fix the cause it names. The arm says "a
correct refusal, not an engine defect", the same position as the rehearsal gate's own exit-1 arm,
and the runbook row adds the one case worth filing (the engine line names a check the rehearsal
gate accepted on the same manifest), so the two are close but not identical.

The step's own `exit 1` after a failed Doppler read happens before the retry loop and never reaches
the `case`; the arm text says "engine" so the two exit-1 origins are not conflated. Ruling:
`knowledge-base/project/specs/feat-one-shot-10932-restore-exit-1/decision-challenges.md`.

## confirm and the gate model

Relocated from `apply-web-platform-infra.yml`'s `confirm:` field label (ADR-231 byte
budget; the field's own comment already said no operator reads a label that long).

`confirm` is a TYPO-GUARD, never the authorization. Each job accepts only its own literal,
so a token typed for one target cannot authorize another, and birth and replace tokens are
always distinct -- a token typed for a birth cannot authorize a destroy.

**What actually gates each target.**

- `web-host-create`, `web-host-replace`, `git-data-host-create` and `workspaces-luks-recut`
  carry an `environment:` with a REVIEWER (`inngest-backstop-retire`, converted from `inngest-volume-recut` by #8285,
  did too until #8285 PR B deleted it). The reviewer click is the human authorization on those paths.
  *(Note, 2026-10-01, #6604 PR B #9348: on that PR's merge the `workspaces-luks-recut` job is
  hard-retired -- its first step exits 1 before any credential is loaded -- and Terraform
  declares `prevent_destroy = true` on `hcloud_volume.workspaces_luks` and on
  `hcloud_volume_attachment.workspaces_luks`. As a second barrier, the recut's
  `-replace='hcloud_volume.workspaces_luks'` would plan-fail with `Instance cannot be destroyed`
  for the live volume, which holds the only copy of every workspace once the wipe dispatch D has
  concluded with `delete_issued=true`. That failure is the guard, not a defect. A recut now
  requires a new reviewed PR; re-scoping the target is #6931's topology work.)*
- Since #8209 / ADR-241 D2 every OTHER target carries `environment: infra-privileged`.
  That environment has no reviewer -- it serves unattended jobs -- but its
  deployment-branch policy admits `main` only, so a dispatch from any other ref is refused
  before the job starts.
- For the reviewer-less targets the gate chain, the destroy-guard and the id-pin remain
  the rest of the protection. Those are `registry-luks-recut`, `registry-host-replace`,
  `registry-region-migrate`, `inngest-host-replace` and `git-data-host-replace`, all of
  which destroy or replace production hosts.

**What changed, and what did not.** Before #8209 those five ran the SELECTED REF, so each
gate was supplied by the branch it polices. They now run main's gate. The limitation is
narrowed, not removed: a deliberate actor who can land a commit on `main` still reaches
them. ADR-169 and ADR-220 carry superseding callouts to the same effect.

### Input cap and the dispatch-input note (relocated 2026-11-06, #8780 — byte gate)

NOTE: 25-input cap since 2025-12-04; 9 used (5 inngest-backstop-retire inputs retired).
Prefer a DEDICATED workflow for the next per-target group (precedent: workspaces-luks-cutover.yml;
the concurrency group is a shared literal and survives the split). Re-derive the count:
  awk '/^  workflow_dispatch:/,/^concurrency:/' .github/workflows/apply-web-platform-infra.yml \
    | grep -cE '^      [a-z_]+:$'
A literal copied from a sibling PR's base is stale the moment either lands.

Typo-guard for the two destructive recut paths (ignored by every other target). It is NOT
the authorization:

- workspaces-luks-recut — the `environment: workspaces-luks-cutover` reviewer gate on
  that job is the sole human authorization (DP-11 F8). HARD-RETIRED by #6604 step 7 (PR B):
  the job's first step exits 1 on every dispatch, before any credential or plan.
- registry-luks-recut (#6929) — still NOT reviewer-gated: its authorization is the
  menu-ack dispatch itself (hr-menu-option-ack-not-prod-write-auth) and this token
  only guards a mis-dispatch. Since #8209 it DOES carry `environment: infra-privileged`
  — no reviewer, but main-only, so a non-`main` dispatch is refused first.

Each job accepts only its OWN literal, so a token typed for one target cannot authorize
the other.

## plan_only

`plan_only` (boolean dispatch input, default false) is the incident-recovery REHEARSAL
arm, honoured by `web_host_replace`, `git_data_host_replace`, `bastion_host_replace` and
`inngest_host_replace` (#13360). It runs the credential load, `terraform init`, `terraform plan` and
the path's own gate, then stops. A rehearsal of `inngest-host-replace` still types
`confirm=REPLACE-INNGEST-HOST` (the confirm step is unconditional) and prints the live id and the
exact real-dispatch command; see `inngest-server.md`, "Pre-destroy interlocks and the rehearsal".

Three properties make it safe to add to a destructive job, and the census asserts all
three:

1. It only ever SKIPS steps. Every mutating step from the boot-trail anchor onward carries
   `inputs.plan_only != true`, so a true value can make the job do less and never more. On
   `inngest-host-replace` it also lets an interlock REFUSAL (never an instrument fault) reach the
   read-only report; no mutating step runs.
2. The set of guarded steps is DERIVED from the mutating set, not hand-kept -- a newly
   added apply step with no guard is red.
3. Input validation, the typo-guard and the environment gate are UNCONDITIONAL, so
   `plan_only` is not a way around any of them.

**A note for anyone adding a guard here.** A second `if:` on a step is a duplicate YAML
key. The parser accepts it and the LAST one wins, so an inserted guard reads as present
and is dead. Merge into the existing expression instead (`always() && inputs.plan_only !=
true`), and verify by PARSING the file rather than by reading the diff.

Operator step **O4b** dispatches both paths this way from `main` before the eviction (O10)
removes the legacy credential fallback. Without it, a recovery path that fails closed is
first discovered during the incident it exists to fix. See
`infra-credential-tiers-8209.md`.

## legacy-app-key-evicted

Why the App-token mint refuses `EVICTED_SEE_ADR_241` by name, rather than letting
`openssl rsa -check` reject it a few lines later.

After operator step O10 (#8209), Doppler `soleur/prd_terraform` holds the literal string
`EVICTED_SEE_ADR_241` under `GITHUB_APP_PRIVATE_KEY` instead of a key. The eviction has to be an
**override** rather than a delete, because the value is inherited from the `prd` config and a
branch config cannot delete an inherited name — so the `doppler secrets get` **succeeds** and
returns a non-empty string, which every check around it was written to treat as a key.

`openssl rsa -check` does reject it, so the name check is not the difference between working and
broken. It is the difference between an operator reading

    verdict=legacy_app_key_evicted … is the #8209 eviction sentinel, not a key. Do NOT re-set it there.

and reading `GITHUB_APP_PRIVATE_KEY in Doppler is not a valid RSA PEM`. The second one means "the
key is corrupted", and the remedy it suggests is to paste a fresh key into `prd_terraform` — which
**undoes the eviction**, on a config every branch of this public repository can read. A message
that invites the operator to reverse the fix is worse than no message.

Three consumers read this name and all three carry the refusal: `apply-github-infra.yml`,
`board-status-sync.yml`, and this workflow. ADR-241 D5, the plan and the #8209 runbook all promised
`verdict=legacy_app_key_evicted`; nothing implemented it until review round 3. Census row **G4e**
(floor 3) is what keeps a fourth consumer from being added without it.

*Updated 2026-09-30 (#9262):* this read "Four consumers" until #9262. The fourth was the pin-bump
and auto-mint composite, `.github/actions/mint-soleur-ai-app-token/action.yml`, renamed to
`.github/actions/mint-infra-app-token/action.yml` in #9262. It left the population: it no longer
reads `GITHUB_APP_PRIVATE_KEY` (or `prd_terraform` at all), and it mints the Tier-B `soleur-infra`
identity from the fixed Tier-B project `soleur-infra-privileged`. G4e's floor moved from 4 to 3. *(Dated
2026-10-03, #9321: its source is now the validated `doppler-project` input, default the narrow
`soleur-infra-app` project; `soleur-infra-privileged` is read only by a caller that names it, which is
`apply-github-infra.yml`. G4e is unaffected: the composite never read `GITHUB_APP_PRIVATE_KEY`.)*

*Updated 2026-10-01 (#9360):* one consumer remains, `board-status-sync.yml`'s legacy arm.
`apply-github-infra.yml` now mints its verify token from the Tier-B soleur-infra App through
`.github/actions/mint-infra-app-token`, and this workflow's `entrypoint_audit` job posts with its own
`github.token`. G4e moved from a floor of 3 to an exact 1, and no reader may sit in a Tier-B job.

### plan_only, belt-and-braces on the post-apply steps

Each `inputs.plan_only != true` guard is **merged into the step's existing `if:` expression**, never
added as a second `if:` key — YAML keeps only the last duplicate key and the parser says nothing, so
a second key silently discards whichever guard it shadows. That happened twice while writing this
change and both guards were dead until it was caught.

The guards on the post-apply steps (the failure notification, the drift probe) are belt-and-braces:
with the apply skipped, `steps.apply.outcome` is `'skipped'` and neither arm of those conditions
matches anyway. Relying on that would leave the guard implicit, and an edit to the apply step's own
condition would silently re-arm a step that must not run in a rehearsal.

### plan_only, and the one step that deliberately has no guard

`git_data_host_replace`'s boot-signal poll carries NO `inputs.plan_only != true` conjunct,
and that is deliberate rather than an omission.

It would be redundant. With the apply step skipped, `steps.apply.outcome` is `'skipped'`, so
neither arm of the poll's `(outcome == 'success' || outcome == 'failure')` matches and the step
already cannot run in a rehearsal. The step is also not MUTATING by Guard 5's definition — no
`terraform apply`, no `ssh`/`scp` — so census row G5a does not ask for one.

And it is not free. `tests/scripts/test-git-data-boot-signal-poll.sh` pins that `if:` line
verbatim as case **S19**, and that file belongs to the parallel #8211 session (PR #8564), which
has commits against it. Adding a redundant conjunct here bought belt-and-braces and broke a
contract another PR depends on — measured, in CI, as one red suite out of 163.

The sibling `web_host_replace` Sentry-surface step DOES carry the guard, because there the step
runs on `always()` and would otherwise query Sentry for a fresh host that was never created.
That asymmetry is the rule working, not drift: the guard goes where the step could actually run.

## file header

This workflow IS the canonical boundary for `hr-all-infrastructure-provisioning-servers`
for the `apps/web-platform/infra/` root (matches the precedent set by
`apply-sentry-infra.yml` for `apps/web-platform/infra/sentry/` and
`apply-github-infra.yml` for `infra/github/`).

Adapted from `apply-sentry-infra.yml` (ADR-031) with two adjustments:

  1. Doppler `--name-transformer tf-var` invocation wraps `terraform plan`/`apply`
     because the web-platform root reads ~12 `TF_VAR_*` inputs from Doppler.
  2. `-target=`-scoped apply, split into TWO applies (#4844):
     (a) the main saved-`tfplan` apply covers the non-SSH resources (a derived
         allow-list; the count is not restated here because it rots);
     (b) a SEPARATE token-gated SSH apply, run AFTER the post-apply token sync
         and behind the CF Tunnel SSH bridge (.github/actions/cf-tunnel-ssh-bridge),
         covers EVERY SSH-provisioned `terraform_data.*` resource in server.tf.
         The set is derived, never restated here: an enumeration in prose rots
         silently as the set grows (#7539 shipped four such stale counts).
         plugins/soleur/test/terraform-target-parity.test.ts is the authority --
         it derives the set from server.tf and fails when one is targeted
         before the bridge. The GitHub runner egress IP is not in
         `var.admin_ips`, so the bridge (not a direct :22 dial) is the access
         path. Before #4844 the SSH-provisioned set silently drifted: excluded here
         with no apply path, and apply-deploy-pipeline-fix.yml only `-target`s
         deploy_pipeline_fix + infra_config_handler_bootstrap (its header's old
         "those 7 land via apply-deploy-pipeline-fix.yml" claim was never true).
     `hcloud_server.web`, `hcloud_volume.workspaces`,
     `hcloud_volume_attachment.workspaces`, and `hcloud_ssh_key.default` remain
     excluded — managed by initial-apply + drift detector, not per-PR.
<!-- lint-infra-ignore start -->
     `terraform_data.root_authorized_keys` (ci-ssh-key.tf) is ALSO excluded:
     it stays operator-local (firewall chicken-and-egg — it is what authorizes
     the CI key the bridge itself uses), re-firing via `triggers_replace` from a
     future operator-local `terraform apply -replace=tls_private_key.ci_ssh`.
<!-- lint-infra-ignore end -->

Destroy-guard shape: copies `apply-github-infra.yml` (post-#3903) — numeric-regex
validation of `destroy_count` + `set -e` re-enable after `rc=$?` capture.
`apply-sentry-infra.yml` is the structural template but its destroy-guard pattern
is vulnerable to the empty-string bypass class flagged in
`2026-05-16-adr-amendment-required-when-reversing-and-destroy-guard-empty-string-bypass.md`.

Authorization model: the PR merge is the human authorization BY CONVENTION
(`hr-menu-option-ack-not-prod-write-auth`) — not by enforcement; see the
CORRECTED block below. PR #4220 dropped the `environment:` reviewer-click
gate after measuring its real-world cost (apply runs sitting in `waiting`
for up to 13h, blocking sibling applies via the concurrency group).

CORRECTED 2026-09-20 (#8296): this block used to name "the merge-time gate
(CODEOWNERS on `.github/workflows/` + branch protection on `main`)" as the
load-bearing control. That claim was false FROM ITS INTRODUCTION: PR #4220
wrote it on 2026-05-21, five days after the status-check rulesets were
terraform-adopted (2026-05-16) with no review rule. What actually gates
`main`, measured: no branch protection (the protection endpoint 404s), and
three active rulesets carrying NO `pull_request` rule — "CI Required" and
"CLA Required" are `required_status_checks` (both DECLARED in this repo at
`infra/github/ruleset-ci-required.tf` / `ruleset-cla-required.tf`, ADR-032;
a `pull_request` rule would be added THERE, not in the UI), and "Force Push
Prevention" is `deletion` + `non_fast_forward` (hand-managed, not in IaC).
`.github/CODEOWNERS` is present, but with no rule requiring code-owner
review it assigns reviewers and blocks nothing. So status checks gate this
workflow; a human review does not. The residual, stated precisely rather
than as "nothing forbids a direct push": a `required_status_checks` rule
DOES reject a direct push of a commit that has not passed the checks, so
what reaches `main` without a PR is (i) a fast-forward push of a commit
already green on a side branch, (ii) an OrganizationAdmin / RepositoryRole 5
bypass actor, (iii) the CLA bot's `always` bypass on the CLA ruleset. Note
also that `deploy-script-tests` — the infra-validation job that runs the
LUKS alert drift guard — is NOT a required context, so a PR that reverts
that guard's subject with the guard red is mergeable (#6480, open).

Kill switch: include `[skip-web-platform-apply]` on its own line in the merge
commit message to skip auto-apply for that merge. Any-commit reach (CTO-ruled
2026-11-09): the token counts on its own line in ANY of the push's commit
messages, not only the tip — a merge-queue coalesce cannot bury it. A
wrongly-suppressed apply is recoverable only through § Re-running in
`apply-web-platform-infra-red-run.md` (on dispatch `head_commit` is absent so the token cannot arm). Note the carrier is
the whole message: a bare token line inside a code fence DOES fire (only
`>`-quoted lines and mid-line text are protected by the own-line anchor).

Destroy acknowledgement: include `[ack-destroy]` on its own line in the merge
commit message to acknowledge planned destroys (otherwise apply halts). Same
any-commit reach — parity with `deploy_policy_gate` (#12404). Bounded residual:
an ack authored for one commit's destroys arms every destroy in the same
coalesced push — merge-queue reviewers are the control for that, and the ack's
own warning already scopes it to "the WHOLE intended change".

Enqueue read for an `[ack-destroy]` PR: list EVERY merge-queue entry, not only the head
(`gh api graphql` on `repository.mergeQueue(branch:"main").entries(first:100)` with `totalCount`
and `pageInfo{hasNextPage}`; the list is complete only when `hasNextPage` is false and the nodes
read equal `totalCount`), and for each one read its commit messages for either token on its own
line and its files for the push paths. A page cap can cut either list short: treat an entry whose
`files` or `commits` page reports `hasNextPage`, or whose nodes read fall short of `changedFiles`
or `commits.totalCount`, as qualifying. A sibling carrying `[skip-web-platform-apply]` in the
same group suppresses the whole apply, acked destroy included; one carrying its own deletes rides
the ack. If any entry AHEAD of yours qualifies, dequeue yours (`dequeuePullRequest`). Its landing is not enough to
re-arm: your apply plans the whole of `main`, so a delete that was refused, skipped or displaced is still pending, and
your ack would release it.

**Why:** #12878 — the read for #13218 checked one of three entries
and missed #13208, which carried push paths and the skip token; caught only by a later re-read.

Before you enqueue or re-arm any acked PR, read the newest push run on `main` of every ack-reading workflow whose push
paths your PR touches (the four are listed below). It must have finished with its `apply` job at `success`. Read the job,
not the run: a run suppressed by a skip token is green with `apply` skipped. If it is still running, wait and read again.
A later dispatch from `main` whose `apply` job succeeded also counts.

If it finished and the job is not at `success`, do not enqueue: a destroy may be pending.

- Web-platform: § Re-running in `apply-web-platform-infra-red-run.md` is the only way to a new apply. Treat a run that a
  skip token suppressed as evicted, but its cause is cleared only when the owner has decided on the change it held back:
  any new apply releases that change.
- Sentry, GitHub, rundevoo: follow the failure issue if the run filed one. Otherwise clear the cause, land a PR without an
  ack on a push path of that workflow, and read its run: it succeeds, or it stops at the destroy guard and shows what is
  pending (Sentry and rundevoo: already in the destroy check on the PR). If a skip token held a change back, the owner
  decides on that change first, because that apply releases it.
- Web-platform apply: never ack while a reboot-forcing update or a host retirement is on its drift list and not marked
  "will not run". The exception below does not cover it.

Only exception: the owner's go for your PR names every pending destroy, replacement and nested removal.

- Web-platform: your PR is the one fix PR of § Re-running, and the names are those on its drift list not marked "will not
  run".
- The other three: the names match the count in the error line of the newest push run, or of the destroy check on the PR
  without an ack. The list under that line can leave out replacements and nested removals. If you cannot name them all,
  stop.

An entry that joins BEHIND an acked PR: what decides is whether it can share your push. Keep your place, and
record the read, when all three hold on a live read:
(1) `mergeQueue.configuration` reads `maximumEntriesToBuild` 1 and `mergingStrategy` `ALLGREEN`;
(2) the entry's `position` is after yours and its `state` is `QUEUED`;
(3) no run is queued, pending, waiting or in progress in the concurrency group `terraform-apply-web-platform-host`:
`apply-web-platform-infra.yml`, `apply-deploy-pipeline-fix.yml`, `cf-lb-overlay.yml`, `inngest-provision-rehearsal.yml`,
`inngest-key-rotate.yml` and `key-rotate.yml` (current list:
`git grep -l 'group: terraform-apply-web-platform-host' .github/workflows`).

If (3) fails, dequeue yours and wait for the group to be idle, whatever the other two say. If (1) or (2) fails and the
entry qualifies, dequeue yours. Here "qualifies" covers the push paths of every workflow that reads the ack:
`apply-web-platform-infra.yml`, `apply-sentry-infra.yml`, `apply-github-infra.yml` and `apply-rundevoo-infra.yml`. Each
reads `[ack-destroy]` from every commit of the push, so a separate Terraform root and state is no protection.
`maximumEntriesToMerge` 3 does not change the rule: with one build at a time the later entry gets no checks until yours
has landed, so it cannot be in your group.

After the merge, check two things:

- The push carried one commit. If it carried more, do not cancel a running apply. Read the destroy list of every apply the
  push started, and report to the owner any destroy that the go did not name.
- Your apply is in progress, not pending. An idle group normally lets it start at once, but if your PR also touches a push
  path of `apply-deploy-pipeline-fix.yml` (for example `server.tf`), that run usually goes first and yours waits. While it
  is pending, a later push can displace it: merge and dispatch nothing into the group, and watch until it starts. Read it to
  the end. If it is displaced or fails, take the route for a run not at `success` above (web-platform: never the Re-run
  button). Check first whether the destroy happened: read the run's apply step, or read the resource itself. If it did, the
  next PR carries no ack. If it did not, the destroy is still pending and later applies stop at the destroy guard.
  Web-platform: the fix PR carries the ack again. GitHub and rundevoo: the PR without an ack goes first, and the count in
  its refusal is what the acked PR's go must match. Sentry: follow its failure issue; if the run filed none, do as for
  GitHub and rundevoo.

**Why:** #14562 — #14613 joined behind it twice. Measured 2026-12-24: all 606 pushes to `main` from 2026-11-10 to that
reading carried one commit (build limit 1 since 2026-11-09, `58b1bdb77a`); the nine two-commit pushes of that quarter
date from when the limit was 2.

Residual (both tokens): `event.commits` is capped at 20 entries, so a token
older than the window in a giant coalesced push still misses — fail-OPEN for
the skip (the apply runs), fail-CLOSED for the ack (the apply refuses; re-merge
carrying the token inside the window, or run the supervised apply).

Manual escape hatch: `workflow_dispatch` is kept for re-runs after a transient
failure or for ad-hoc applies (still target-scoped to the allow-list below),
only through § Re-running in `apply-web-platform-infra-red-run.md`.

Untrusted-input handling: HEAD_MSG and REASON are routed through env vars
(never interpolated directly into `run:` blocks) per the github.blog
workflow-injection guidance. All action references are SHA-pinned.

## apply

    "~0.6 min/resource × ~70 targets = ~42 min worst-case cold-cache". It was an estimate, never
    a measurement, and it contradicted the ladder below by 22x — one sentence said the pre-gate
    window could be 2520 s while the next sized the job on a 111 s pre-gate. Measured instead,
    over the 42 most recent merge (push) applies that reached the ARM step (2026-08-20, method
    and per-run table in measurements.md §0.3(b)): the whole `apply` JOB ran 11–350 s, max
    5.8 min. A genuinely cold-cache build of this root is a `web_host_create` / `*_host_replace`
    DISPATCH job, not this one — an attended rebuild with its own budget — so the merge-path
    population is steady-state by construction and the estimate has nothing left to describe.

    15 → 41 (#7587, #7657). The 15 was never a measured constraint: its stated justification was
    "the operator-tolerance ceiling that matches `apply-deploy-pipeline-fix.yml`", and that
    sibling's own apply job is `timeout-minutes: 90`. It was an unverified paraphrase, and the
    entire "the ARM gate's deadline sum must be truncated to fit" framing rested on treating
    900 s as fixed.

    HISTORICAL FIGURES BELOW (2026-08-20): the derivation that follows is kept as the record of how the terms were
    chosen. The numbers it ends on (six arms, 2020 < 2100 < 2460, a 47-minute mutex) are superseded by the
    `### Addendum — 2026-10-22 (#10455)` at the end of this section (eight arms, 2790 < 2820 < 3180, a 59-minute mutex)
    (superseded 2026-12-09: 59 and 65, see the 2026-12-09 addendum; superseded 2026-12-13, #13782 D13: 61 and 67; superseded 2026-12-30, #14987: 62 and 68).

    The replacement is a two-part inequality, every term measured or derived from the shipped
    script, and both asserted by the `the ARM gate's deadlines fit its job` describe in
    `plugins/soleur/test/terraform-target-parity.test.ts` — which parses the deadlines, the poll
    interval and the curl ceiling OUT of `apps/web-platform/infra/arm-heartbeats.sh` rather than
    restating them here:

      (1) arm_step_timeout ≥ Σ over call sites of
          (deadline_i + poll_interval + (3 + rollback_attempts) × curl_max_time)
          → 2100 ≥ (200+440+200+440+200+30) + 6 × 85 = 1510 + 510 = 2020      ✓ slack 80 s
      (2) job_timeout − arm_step_timeout ≥ max(pre-gate) + post-gate budget
          → 2460 − 2100 = 360 ≥ 111 + 180 = 291                               ✓ slack 69 s

    TERM (1) IS ADDITIVE, and that is the correction. `Σ × 1.1` applied a multiplier to overhead
    that is per CALL SITE: each `arm_one` spends four `curl --max-time 15` round-trips the
    `elapsed` accounting never sees (pre-loop GET, unpause PATCH, the final iteration's own GET)
    plus one poll interval of loop overshoot plus the rollback, which retries once (#7658 E8) —
    85 s, whatever the deadline.
    Under the old shape the step ceiling broke at ≥9 s of vendor round-trip; measured by running
    the shipped script under its own PATH stubs, six arms at 15 s/round-trip cost 2020 s against
    a 1860 s ceiling. The header of `arm-heartbeats.sh` derives the 70.
    Σ is over EVERY call site, not the five reachable on today's merge path — a call site that
    is absent from tfstate today is still a call site, and the ceiling has to hold when it is not.

    TERM (2) BUDGETS WHAT RUNS AFTER THE GATE, which the old form did not: it reserved only the
    pre-gate window, leaving 129 s for the re-pause sweep, the bridge teardown and the post-apply
    summary combined. The sweep is the LAST-CHANCE rollback and it runs precisely when the ARM
    step was cut — i.e. when the least budget remains — so a sweep cancelled with the job
    relocates #7587's shape one rung up the ladder. post-gate budget = sweep 6 × `--max-time 15`
    (90 s) + its `timeout 30` Doppler mint + 60 s for the two remaining `always()` steps, and the
    sweep now carries its own `timeout-minutes: 3`.
    111 s is the MAXIMUM pre-gate (job start → ARM step start) over those same 42 runs, not a
    p95 — the earlier "p95 = 111" was a max-of-6 mislabelled. Observed 8–111 s; nearest-rank p95
    at n = 42 is 81 s. The ladder uses the max deliberately.

    The ladder is 2020 (work) < 2100 (step ceiling) < 2460 (job ceiling) — a job ceiling above,
    an in-script bound strictly below, which is the shape this file's two mutex-holding dispatch
    jobs already document. The cost is the fleet-wide apply mutex: the `concurrency` group is
    WORKFLOW-level, so the run-level worst case is the SUM across every job that can execute on
    a push, chained by `needs:` — preflight 1 + apply 41 + notify-apply-failure 5 = 47 min.
    (`preflight` was uncounted in the earlier "40 min" claim, which was also 41.) Measured before
    relying on it (2026-08-20, 80 completed runs of the shared group over 35 days): observed
    queue depth never exceeded 1, the longest run took 23.7 min, and the sibling that shares this
    mutex already runs a 90-minute apply. Priced honestly: the worst case for an emergency
    dispatch issued while a merge apply is in flight is now a 47-minute wait.

### Addendum — 2026-10-22 (#10455)

Two `web-bash-synthetic` arms (one literal `arm_one` per `var.web_hosts` member, 300 s each) joined the ARM gate, so the ladder and
the fleet-wide mutex moved. Every figure below is re-derived from the shipped script and workflow, and the same inequality is asserted
live by the `the ARM gate's deadlines fit its job` describe in `plugins/soleur/test/terraform-target-parity.test.ts` (which parses the
deadlines, poll interval, curl ceiling and rollback attempts OUT of `arm-heartbeats.sh`, and the two timeouts out of the workflow).

      (1) arm_step_timeout ≥ Σ over call sites of
          (deadline_i + poll_interval + (3 + rollback_attempts) × curl_max_time)
          → 2820 ≥ (200+440+200+440+200+300+300+30) + 8 × 85 = 2110 + 680 = 2790     ✓ slack 30 s
      (2) job_timeout − arm_step_timeout ≥ max(pre-gate) + post-gate budget
          → 3180 − 2820 = 360 ≥ 111 + (8 × 15 + 30 + 60 = 210) = 321                 ✓ slack 39 s

The ladder is 2790 (work) < 2820 (47 min step ceiling) < 3180 (53 min job ceiling). The mutex sum is preflight 1 + apply 53 +
notify-apply-failure 5 = 59 min, so the worst-case wait for an emergency dispatch issued behind a merge apply is now 59 minutes
(it was 47 in the 2026-08-20 accounting above). The sweep step keeps its 3 min ceiling: it covers one re-PATCH per call site (8 × 15 s)
plus the 30 s mint = 150 s, with 30 s of slack inside the 210 s post-gate term.

> **Addendum 2026-12-09 (#12867 J-a).** The generated bridge (jump up-check with retries, forwards, logins before NAT)
> has a worst case of about 330 s (superseded 2026-12-09, fix round 4: about 343 s of bounded terms, derived in the
> paragraph below), against about 75 s before; the measured 111 s pre-gate maximum predates it. The bridge
> step now carries `timeout-minutes: 6`, and its full 360 s is a separate term of (2), on top of the measured maximum:
> 3540 − 2820 = 720 ≥ 111 + 360 + 210 = 681, slack 39 s. The job goes from 53 to 59 min and the mutex sum from 59 to
> 65 min, so an emergency dispatch behind a merge apply can now wait up to 65 minutes. The paragraphs above are left as
> written. `terraform-target-parity.test.ts` reads the bridge cap live (`bridgeStepCapS`). The `soleur:postmerge`
> watch bound below moves from about 65 to about 75 minutes, so it stays above both the 59-minute job and the 65-minute
> mutex (verification pass 2026-12-09). (Superseded 2026-12-09, fix round 4: the queue wait and the run add up, they
> are not two ceilings; the bound and its reasoning are stated once, in `soleur:postmerge` Phase 5.7 step 2.)
>
> **Fix round 4, 2026-12-09: the bridge's worst case, term by term.** Summed from the bounds in
> `.github/actions/cf-tunnel-ssh-bridge/action.yml` and `scripts/lib/jump-dial.sh`, for a healthy push apply (holder
> web-1, two web hosts, the jump up-check succeeding on its 6th attempt): 5 failed dials x 30 s + 5 sleeps x 10 s + the
> final dial (about 205 s), the listener wait 15 s, the forward pid wait 5 s, the web-2 banner read about 18 s, two
> logins x 30 s = 60 s, and the token-liveness check's 2 curls x 20 s = 40 s. That is about 343 s against the step's
> 360 s cap (17 s of slack). Three terms are outside that sum: the cloudflared download (bounded since fix round 4 by
> `curl --max-time 45`, one attempt, no retries), and the Doppler reads and the one `terraform console` read, which have
> no bound of their own. No ladder change (ruled in fix round
> 4): the consequence is stated instead. A bridge that hits every bounded worst case plus a slow download exceeds 360 s
> and is killed as a step timeout before the plan runs. Nothing is applied, and the red names the step, not a cause;
> re-run once, then read the `jump_up attempt=` lines for which term ran long.

WHY 300 s AND NOT `period + grace − 40` FOR THE NEW ARMS. The sibling formula would give 900 + 1800 − 40 = 2660 s per host, about 90
minutes of worst-case wall clock in every merge's ARM step whenever no beat can land. 300 s stays far inside the first absence alert
(2700 s). The cost is that arming is PROBABILISTIC: the synthetic's cadence is 900 s (start-based, plus `RandomizedDelaySec` jitter,
about 93 runs a day) against a 300 s window, so a healthy synthetic lands a beat inside one apply's window with p ≈ 1/3 per host, and
the first run after an install usually precedes the ARM step (the SSH stage runs many resources between the timer enable and ARM) while
a paused beat ignores pings. An unlanded beat is a soft landing (`::warning::`, exit 0), the same shape as `inngest-consumer`. A beat
that stays paused is NOT watched by a post-merge check (none exists). The nets are the twice-daily `heartbeat-live-reconcile` job in
`scheduled-terraform-drift.yml`, whose `fed-but-paused` class flags a paused beat whose manifest feeder is a working feeder, and
`arm-heartbeats.sh --status soleur-web-bash-synthetic-<host>`; the host journal separates the cases
(`reason=probe_absent` = the image carrying the probe's resolver is not running yet; `verdict=pass` = healthy, the window was missed).
Decision record: ADR-079 addendum 2026-10-22.

The `soleur:postmerge` bound for watching this workflow moved with it: it must stay above the 53-minute job ceiling (about 65 minutes
with queueing), because a bound below the ceiling reads a healthy slow run as "not delivered". (superseded 2026-12-09: 59 and 65, see the 2026-12-09 addendum; superseded 2026-12-13, #13782 D13: 61 and 67; superseded 2026-12-30, #14987: 62 and 68, watch bound about 73; the watch bound
and its reasoning now live only in `soleur:postmerge` Phase 5.7 step 2).

Bridge-apply refusals (#13737, ruling E1, 2026-12-09; reshaped by #12867 J-a): the `Terraform apply (SSH-provisioned resources,
over the bridge)` step runs outside the per-merge `tfplan` and its destroy guard; since J-a it plans its own targets into
`ssh-stage.tfplan`, grades that saved plan with the C2 gate (`ci_key_rotation_gate`, `ci_key_rotation_bound`) and applies exactly
that file. C2 grades only the CI-key rotation and bastion deletes; the web host stays bounded by the main plan running first. Its
refusals (exported `TF_*`/`TERRAFORM_CONFIG` names outside the allow-set, auto-loaded tfvars/override
files, a dirty infra dir, a `*.tf` not in the commit (untracked or git-ignored), assume-unchanged/skip-worktree flags, a non-default
workspace) live in `tests/scripts/lib/apply-refusals.sh` (extracted 2026-12-10 from two byte-identical inline copies, #13826
byte budget; CTO ruling A). Both steps `source` it as their first command after `set -euo pipefail`: sourced, not run with
`bash`, so its `exit 1` stops the step and the step gets the `tf_redact_random_ids` it sources last. If the step fails on
the `source` line itself (`No such file or directory`), nothing was written: follow `apply-web-platform-infra-red-run.md`
§ Re-running before merging anything. The restore PR is its one fix PR, and that PR's merge, under the owner's typed go,
is what starts the apply (the script is in the workflow's `on.push.paths`). Do not press Re-run, which replays the broken
commit. The same error printed from inside `apply-refusals.sh` names the file it sources last,
`tests/scripts/lib/tf-redact-random-ids.sh`, which is NOT in `on.push.paths`: its restore starts no apply, so § Re-running
is the only route. It runs no
Terraform except the read-only `terraform workspace show` and writes nothing. The first call, at the top of the main
`Terraform apply` step before its C2 bound and the graded apply, is the one that prevents a half-apply (nothing rotates when it
refuses; ruling E1: refuse before any apply writes); the bridge step's call is a recheck ahead of its plan. A C2 ABORT in the
bridge step comes after the main apply has written: a half-apply, recovered by its own `::error::` remedy
(`tests/scripts/lib/jump-holder-gate.sh`), not this paragraph's. A failed git or terraform READ in
the script refuses with its own message pointing to the Re-running section of `apply-web-platform-infra-red-run.md`: the
read failed, so the check it feeds did not run. Every other file-class refusal says the same
commit replays on a re-run, so the fix is a PR; until it merges, each PR merged before it carries `[skip-web-platform-apply]` as a
body line of one of its commits (the fix PR does not), which skips that merge's apply and does not perform it. Deliveries wait for
the fix PR's merge. `terraform-target-parity.test.ts` pins the script line for line (APPLY_PRELUDE) and the call line in both
steps (APPLY_CALL; the main step is APPLY_CALL then MAIN_GATE_TAIL then the apply, nothing after), runs the script through that
call, and also pins the bridge plan's flags and `terraform_data` targets, the bridge apply's exact
arguments (the saved plan, nothing else), the C2 gate lines between them (BRIDGE_GATE) and at the main step's tail, the words of the bridge plan,
bridge apply and every graded apply line (each right after `ci_key_rotation_bound tfplan || exit 1`, one per job), the apply job's
key set, env and runner, and the workflow's keys, env names and INFRA_DIR value. C2's placement and blocking grammar is owned by
`tests/scripts/test-jump-holder-gate.sh`; the parity test's BRIDGE_GATE and MAIN_GATE_TAIL deliberately freeze J-a's in-step
shape, so a change to a J-a call line edits both suites.

### Addendum — 2026-12-13 (#14073)

#13782 D13 (review round Q7) added a pre-ARM term. After its first deploy-status 200, the `Verify tunnel ingress origins`
step waits 60 s for the connector to pick up the config push, then makes 3 more deploy-status reads 10 s apart, each
bounded by the probe's `curl --max-time 15`: 60 + 2 × 10 + 3 × 15 = 125 s. The 111 s pre-gate maximum was measured before
D13 existed, so the 125 s is a separate term of (2), as the bridge cap is:

      (2) job_timeout − arm_step_timeout ≥ max(pre-gate) + D13 pickup wait + bridge step cap + post-gate budget
          → 3660 − 2820 = 840 ≥ 111 + 125 + 360 + 210 = 806                          ✓ slack 34 s

At the old 59 minutes, (2) read 720 < 806, so the job goes from 59 to 61 minutes. Term (1) and the ARM step's 47 minutes
do not change. The mutex sum is now preflight 1 + apply 61 + notify-apply-failure 5 = 67 min, so the worst-case apply-lock
hold, and the wait for an emergency dispatch issued behind a merge apply, goes from 65 to 67 minutes.
`terraform-target-parity.test.ts` parses the three numbers out of `verify-tunnel-ingress-origin.sh` (`d13PickupWaitS`:
the `sleep` before the post-pickup loop, the loop's interval and read count, and the one `--max-time` in
`deploy_status_probe`), so changing any of them moves the ladder. A conditional wait was rejected (it needs a new pre-apply
read that fails open exactly when it matters). The paragraphs above are left as written.

The `soleur:postmerge` watch bound for this workflow moves with the job: Phase 5.7 step 2, the one statement of that
bound, now reads "about 72 min from its start (job `timeout-minutes` 61 + notify 5 + margin)".

### Addendum — 2026-12-30 (PR #14987)

The pre-gate maximum was measured again: 158 s in run 52424095099, against the 111 s above. PR #14987 adds a web-2
provisioner before the ARM step, for which 22 s is allowed, so the term is now 180 s:

      (2) job_timeout − arm_step_timeout ≥ max(pre-gate) + D13 pickup wait + bridge step cap + post-gate budget
          → 3720 − 2820 = 900 ≥ 180 + 125 + 360 + 210 = 875                          ✓ slack 25 s

The job goes from 61 to 62 minutes. The mutex sum is now preflight 1 + apply 62 + notify-apply-failure 5 = 68 min, so the
worst-case apply-lock hold goes from 67 to 68 minutes, and the postmerge watch bound from about 72 to about 73. Term (1)
and the ARM step's 47 minutes do not change. The measurement is in the dated addendum of `measurements.md`, whose last
pin the guard reads. The paragraphs above are left as written.

### Addendum — 2026-12-30 (#12868 PR 2)

A new step, `Verify every tunnel hostname is gated and each per-host one is answered by its own host`, runs after the SSH stage and
before the ARM step: every tunnel hostname once without the service token, then seven signed reads per web host, with
retries. It is a separate step so that a fault on one host never skips the SSH stage, which delivers to web-1 and repairs web-2's
terminator (Ruled by CTO agent, 2026-12-30); a red still fails the job, and the ARM step still runs (its condition is `always()`). The step shares one wall-clock limit, `HOST_PROBE_BUDGET_S` = 120 s from its script's start, checked
before each read. A read (`--max-time 15`) and one 6 s retry wait can still finish after it: 120 + 15 + 6 = 141 s. The workflow runs
the script under `timeout -k 4 141`, so the term is 145 s and holds whatever the script does, a hung read included:

      (2) job_timeout − arm_step_timeout ≥ max(pre-gate) + D13 pickup wait + per-host reads + bridge step cap + post-gate budget
          → 3840 − 2820 = 1020 ≥ 180 + 125 + 145 + 360 + 210 = 1020                  ✓ slack 0 s

The job goes from 62 to 64 minutes (on top of PR #14987). The mutex sum is now preflight 1 + apply 64 + notify-apply-failure 5 = 70 min, and the
`soleur:postmerge` watch bound is about 75 min. A third web host shares the same 120 s, so adding one does not move the ladder.
The step's own `terraform console` and `terraform output` reads count against both limits. A kill leaves exit code 124 or 137 and no
marker line. Not priced: the domain derivation before the script, and the roster read that `Verify tunnel ingress origins` gained (a few
seconds each). If every other term were at its maximum, an overrun of up to about 60 s would cut the bridge teardown
and the summary; a longer one could cut into the re-pause sweep. Whole jobs measured 302 to 350 s before the D13 wait was added.

### keyward B-2: the git-data primary IPv4 (#13890, T4, PR-D2)

`-target=hcloud_primary_ip.git_data_v4` joins the per-merge allow-list. The resource has no `assignee_id`, so creating it cannot pull `hcloud_server.git_data` into a per-merge plan; the server takes it only in the next `git-data-host-replace` workflow run. The step summary prints `git_data_primary_ipv4` (or `unreadable`) so the address keyward's `prd` window pins is in the run record before the first replace. Cost: about EUR 0.50 a month from the merge apply (`knowledge-base/operations/expenses.md`).

## registry-host scoped -replace

  Selected by `-f apply_target=registry-host-replace`. zot-registry.tf resources are
  OPERATOR_APPLIED_EXCLUSIONS (CTO ruling 2026-07-06) — deliberately NOT in the per-PR
  `-target=` allow-list, and the per-PR path bridges over SSH to the EXISTING web host so
  it cannot reprovision the registry host at all. This scoped -replace is the sanctioned
  non-SSH reprovision path (mirrors inngest_host_replace / ADR-100): it re-runs the
  registry cloud-init (installs the zot-disk-heartbeat cron + storage.retention) and
  applies any pending storage-volume resize, WITHOUT destroying the zot OCI store.

  6-target scope (server + its 3 id-referencing dependents + the storage volume + the isolated
  Better Stack Logs token secret):
    hcloud_server.registry             (-replace: force a fresh cloud-init boot)
    hcloud_server_network.registry     (network.tf — server_id ForceNew → replace; else the
                                         new host has no private NIC 10.0.1.30 for web pulls)
    hcloud_volume_attachment.registry  (zot-registry.tf — server_id ForceNew → replace)
    hcloud_firewall_attachment.registry (server_ids update-in-place — else it keeps the old
                                         server id; it lands after first boot, ADR-145)
    hcloud_volume.registry             (in-scope so the storage volume's pending size update
                                         can ride in; the gate PRESERVES it — size-update-only,
                                         NEVER delete/forget/replace)
    doppler_secret.registry_betterstack_logs_token (#6244 — MUST ride the SAME dispatch: the
                                         amended boot guard now expects a 3rd admitted secret
                                         (BETTERSTACK_LOGS_TOKEN); without it the guard FATALs
                                         and zot never launches. A pure-create on first apply,
                                         no-op thereafter — the gate admits it in its allow-set.)
  The sourced registry_host_replace_gate (no [ack-destroy] bypass) reads the STRUCTURED plan
  JSON and ABORTS unless the plan is EXACTLY this scoped recreate with the store preserved.

## registry_pull_path_gate

        by executing it, that every image reference production depends on can be
        re-materialised into an EMPTY registry from GHCR — a source that survives the destroy.

        This REPLACES the 2026-07-30 premise rather than repairing it. That gate authorized a
        destroy on "GHCR covers the empty-store window", which #7071 retracted: the host->GHCR
        read PAT is revoked (401) and the minter is disabled (403 DENIED). The new criterion
        never claims the window is covered. It claims the window is ENDED, by a restore that
        has just succeeded in rehearsal and is then executed for real by the chained
        `registry_store_restore` job.

        THE INDEPENDENCE CRITERION: a gate on an irreversible destroy may not depend on the
        component whose failure motivates it. This gate depends on GHCR-read-from-CI, which is
        not that component — the release pipeline's failing half is the PUSH into prod zot,
        while its GHCR-read half demonstrably works.

        WHY IT STILL MUST NOT RUN WHEN THE STORE IS ALREADY GONE — and note the reason is NOT
        the old one. The previous justification was that the gate would abort on
        `ghcr-fallback` events the incomplete recut itself produced. That reason is now
        FALSIFIED BY THE GATE CHANGE (not by the emitter): this gate reads no Sentry signal, no
        zot health, and no fallback events at all. The skip remains correct for a different and
        simpler reason — once the volume is already destroyed there is nothing left to
        authorise. The verdict authorises a DESTROY; on the resume arm the destroy has already
        happened, and the only way out is forward.

        Note what does NOT skip: the PREPARE steps above are unconditional, so the resume arm
        still derives an inventory and still gets the chained restore. That is the arm that
        most needs one.

## web_host_create/web-host replace path

  The sibling web-host-birth-gate.sh named but nobody had built: a scoped -replace of
  an EXISTING hcloud_server.web, generic over var.web_hosts keys.

  WHY IT CANNOT BE web-host-create. That job is additive-only and its gate demands
  EXACTLY ONE create with ZERO destroys. A host already in state plans zero creates, so
  the birth gate correctly aborts ("the host already exists — a no-op the gate must not
  rubber-stamp"). Widening it would dissolve the birth/replace distinction that makes its
  destroy arm meaningful: a `["delete","create"]` reads as one create to a naive counter
  while destroying a live host. Hence a sibling job with an inverted gate of its own.

  WEB-1 IS REFUSED, by the sourced gate and again by the input validation below. It is not
  "web-2 with a bigger blast radius": hcloud_volume_attachment.workspaces_luks.server_id is
  hardcoded to it (ForceNew), cloudflare_record.app is pinned to its ipv4_address, and all
  15 web-1-pinned terraform_data SSH provisioners would be left un-run against a dead IP.
  DECISIVELY, and invisible to any plan-shaped gate: /mnt/data pins by-id to the PLAINTEXT
  hcloud_volume.workspaces[key], which the 2026-07-23 LUKS cutover superseded. The guest-side
  fresh-boot path (#6931, ADR-263) now refuses that ext4 volume (stage
  workspaces_luks_provision_discriminate, zero writes, host powers off), so a rebuilt web-1
  fails CLOSED instead of serving every worktree rolled back to 2026-07-23; the LUKS volume
  still sits attached and unopened, which is why the refusal stands. See
  tests/scripts/lib/web-host-replace-gate.sh's header and ADR-148 §Alternatives; #6964.

  Superseded 2026-10-08 (#6604 step 7), as to "DECISIVELY ... rolled back to
  2026-07-23": this note holds only after the wipe dispatch D concludes with
  delete_issued=true, which zeroes web-1's plaintext volume (105149570) with a read-back
  `readback=zero` over 21474836480 bytes and deletes it 2026-10-08T15:42:04Z (destruction record:
  knowledge-base/legal/audits/workspaces-plaintext-destruction-record.md). On the merge of
  PR #9348 hcloud_volume.workspaces ranges over every web host except web-1 and web-1's
  workspaces_volume_id is the literal "retired-6604", so a rebuilt web-1 would emit
  `workspaces_mount fatal` and keep booting on an empty, writable root-disk /mnt/data (fails
  loud, not closed) rather than serve a rolled-back copy. The refusal STANDS on the other
  grounds above, and hcloud_volume.workspaces_luks (106443278) is then the sole copy of every
  workspace.

  A REPLACE DESTROYS BEFORE IT CREATES, so the stock preflight is mandatory here rather
  than advisory: Hetzner's entire cx and cax lines were orderable in 0 of 3 EU DCs on
  2026-07-26 (#6966), and a stock miss after the destroy strands the fleet (#6393/#6400).

## web_host_replace

  The retrospective half of #6767 (the prospective half is the "Pre-apply
  entrypoint gate" STEP in the `apply` job above). This job enumerates every
  declared cloudflare_ruleset's LIVE phase entrypoint and reports rule counts,
  so a rule already lost (historical clobber) or drifted is surfaced ONCE to
  #6767 as the system-of-record (hr-no-dashboard-eyeball-pull-data-yourself).

<!-- lint-infra-ignore start -->
  STRICTLY READ-ONLY. There is NO `terraform apply` in this job (asserted by
  tests/scripts/test-preapply-entrypoint-gate.sh D2). It runs
  preapply-entrypoint-gate.sh --audit --live (GETs only) and posts a comment.
<!-- lint-infra-ignore end -->

  Its `if:` is mutually exclusive with the `apply` job's guard (the apply job
  runs only on push OR apply_target==manual-rerun), and it uses its OWN
  concurrency group — NOT `terraform-apply-web-platform-host` — so an audit
  never serializes behind / delays a real apply.

  issues:write via a GitHub App installation token (hr-github-app-auth-not-pat;
  the default job token is contents:read only, so `gh issue comment` would
  silently fail without the elevated permission + App auth).
  ── CPO condition C2 (#8009): what a green boot does NOT mean ────────────────────────

  THIS JOB HAS NO `environment:` AND THAT IS THE ENTIRE POINT (D6).

  The approver approves BLIND. `git_data_host_create` carries the environment gate, so it
  sits in `Waiting` and renders NOTHING until someone clicks Approve — which means every
  word of disclosure written inside that job arrives AFTER the decision it was supposed to
  inform. A PR body has a readership of one review; the runbook is read by whoever thinks
  to open it. At the moment of approval the operator sees a bare "Approve deployment"
  button and nothing else.

  So the disclosure runs in a PRECEDING, UN-GATED job. By the time the approval is pending,
  the run summary page already carries these three statements. Without it the approval is
  ceremonial and "one human clicking twice" is the real control.

## ack-destroy-steer

<!-- lint-infra-ignore start -->

The generic `[ack-destroy]` instruction is only surfaced when a delete/nested-removal component exists — ack is the correct resolution there. On a PURE reboot trip (`reboot_updates > 0` with zero deletes) the generic line contradicts the reboot-specific steer, so it is suppressed: ack-through would execute the transitively-included reboot on the unattended apply.

STEER (#6538 / AC-B5). The pre-#6538 text read: "Add a line containing exactly '[ack-destroy]' ... or revert the trigger commit." During a scoped host retirement BOTH of its options are wrong, and this is the only instruction the operator sees:

- `[ack-destroy]` authorizes a PARTIAL destroy. The per-PR apply's `-target` scope reaches `hcloud_server.web["web-2"]` but NOT `hcloud_volume.workspaces["web-2"]` (measured 2026-07-17: `0 to add, 1 to change, 1 to destroy`). Acking through kills the host and strands a 20 GB volume that bills forever with nothing attached to it.
- "revert the trigger commit" blames an INNOCENT merge. While config says N hosts and state still says N+1, EVERY merge trips this. The trigger is not the cause.

The safe resolution is to skip THAT merge's apply and let the supervised operator-local full-scope apply complete the retirement. `[ack-destroy]` is still offered (it remains correct for an ordinary intentional delete) but never bare — it carries the partial warning. (Relocated from the workflow file's inline comment, 2026-11-06, per the 490,000-byte workflow-size gate.)
<!-- lint-infra-ignore end -->

## inngest_host_replace

(Relocated from the workflow file's inline comments, 2026-11-13, per the 490,000-byte workflow-size gate.)

**Why this job exists.** A cloud-init/bootstrap change (e.g. the arm64 Vector wiring, #6197) that force-replaces `hcloud_server.inngest` needs THIS scoped -replace path — the same gated, scoped -replace shape the registry-host-replace and git-data-host-replace jobs use. The sourced `inngest_host_replace_gate` permits EXACTLY the server + its 2 id-referencing dependents and PRESERVES the durable Redis AOF volume (`hcloud_volume.inngest_redis_luks`). ADR-100: this host is the SOLE scheduler post-cutover — gate this to the maintenance window.

**`timeout-minutes: 40`, not 20.** The post-apply liveness gate polls up to 20min for the new host's first `SOLEUR_INNGEST_SERVER_PROBE` row (#12708) — the born-dark failure class (#12695) is exactly an apply that succeeded while the host never emitted, and the gate's window is what turns that class into a run failure instead of a silent dark host.

**The `deploy-inngest-restart` concurrency group is a SHARED inngest mutex (#7695):** the group `cutover-inngest.yml`, `deploy-inngest-image.yml` and `restart-inngest-server.yml` serialize on. Why: ADR-100 (one singleton control plane, one writer at a time); pinned by the B9 row of terraform-target-parity.test.ts.

**HCL evaluates `file()` at plan-time regardless of `-target=`** — the userdata render must parse even for scoped targets.

**INHERITED-`done` PREFLIGHT (#8252, 2026-09-17).** A replace of this host strands the scheduler when `INNGEST_CUTOVER_FLIP` is `done` (the root-disk marker is destroyed, the Doppler flag is not). This step does not block that; it makes the recovery known BEFORE the outage. It does FAIL CLOSED when it cannot measure (empty token, blind instrument, failed read of a present key): a skipped guard is not a cleared one (#9927). Rationale, the rc-capture reasoning and the non-`done` stranding values live in runbook inngest-server.md, inherited-done section. The token is declared in inngest-flip-read-token.tf and reaches this job from Tier B: the `Load infra credentials (tiered)` step delivers `DOPPLER_TOKEN_INNGEST_FLIP_READ` from `soleur-infra-privileged/prd` because the job sets `inngest-flip-read-token: true` (#12158 PR 2). No step may bind that name in `env:`, because a binding, even an empty one, would shadow the delivered value.

**Pre-destroy user_data size gate (CTO N9).** On the first replace after the flip-token split both token keys are unknown at plan time, so the user_data length precondition is deferred to APPLY (after the destroy). This offline step is the only pre-destroy size gate; see runbooks/inngest-server.md.

**Warn if SENTRY_DSN is absent (#6500).** Advisory, and it degrades open, like the #7228 strand warning above. This job is also a RECOVERY route for the sole scheduler, and the boot does not need the DSN (the precondition in inngest-host.tf admits `""`), so a hard fail here would block restoring the sole scheduler over a missing observability value, or over a transient Doppler read. Decision T2 in #6500's decision-challenges.md. This host bakes SENTRY_DSN and its Sentry event is what `zot-soak-6122.sh` counts; an empty or unreadable value means the replacement reports nothing to the soak — the step says so BEFORE the plan and proceeds (the shape is the precondition's job). The value is never printed.

**Scoped -replace of the inngest server + its 3 id-referencing dependents** (`hcloud_server_network.inngest` and `hcloud_volume_attachment.inngest_redis_luks`; both interpolate the NEW server id → ForceNew replace). `hcloud_volume.inngest_redis_luks` is NOT -targeted, so the durable volume is preserved by OMISSION (the retired plaintext pair is no longer declared or targeted here, #8285). The additive VOLUME joins `inngest-host` (it must be creatable) and never this one. Its ATTACHMENT must be here, though, because `inngest_host_replace_gate` interpolates the server id and a replace therefore forces the attachment into the plan; without admitting it the gate aborts `out_of_scope` and a routine dispatch becomes a dead end. The sourced `inngest_host_replace_gate` (no `[ack-destroy]` bypass) reads the STRUCTURED plan JSON and ABORTS unless the plan is EXACTLY the scoped recreate.

**#6453 STOCK preflight — TRIPWIRE, not a routine gate** (posture matches :447). The guard above proves the plan's SHAPE; it cannot prove the create is FEASIBLE. A -replace DESTROYS first, so with no DC stock the destroy succeeds, the create fails `resource_unavailable`, and the fleet strands with no rollback (#6393 -> ~10h prod deploy freeze, #6400). The account CAP never engages — a -replace frees its own slot. Full rationale + the available-vs-supported trap: the gate lib's header. HCLOUD_TOKEN: this step's `env:` is DOPPLER_TOKEN only and the sourced gate runs OUTSIDE the `doppler run` wrapper above — without this read it fail-closes on EVERY dispatch (an outage, not a tripwire). Read-only; never echoed. Precedent: cutover-inngest.yml:359.

**Doppler-fetched secrets are NOT auto-masked by Actions** (unlike `secrets.*`): the apply runs through `tf_redact_random_ids` so plan-time random ids cannot reach the log.

**Apply the saved, guarded plan.** Post-apply: prove from the SAVED plan (the exact plan we applied) that the Redis AOF volume carries no delete action (backstop to the guard). Mid-replace failure: the destroy ran first, so name the fresh stock class before the operator acts — stock-caused vs config/contract/apply failures take different arms. `stock_recovery_report` is a diagnostic annotation only; it always returns 0 (#9510).

**IID resolve arm.** The `::error::` echo sanitizes `IID` before it reaches the workflow-command parser: the non-digit arm fires precisely when IID is NOT digits, so raw bytes (a newline = a forged `::command::` line) must never reach it.

**POST-REPLACE LIVENESS GATE (#12708, #12695).** Apply success means Hetzner created the server and cloud-init returned — it says nothing about whether the provision unit reached bootstrap. The Nov-11 host FATAL'd the credential isolation check on every attempt for ~17h while run 43115757996 read as a success. The proof that the whole chain ran (provision -> zot pull -> bootstrap -> vector -> probe timer) is the first `SOLEUR_INNGEST_SERVER_PROBE` row carrying THIS host's `instance_id`; the `--instance-id` pin keeps the destroyed host's rows inside the window from masking the replacement's silence. Exit classes: 0 = a row for this iid landed; 4 = query healthy, window empty (the host is not shipping — the gate's failure signal); 6 = the READ failed (a Better Stack/Doppler fault — never a host verdict, so it retries within the window rather than failing on an instrument blip; a window that ends on rc=6 reports INSTRUMENT, not dark). 20min bounded poll: bootstrap on a healthy replace lands its first probe row inside ~5min. One strictness to know: a host whose IMDS read failed emits `instance_id=unknown`, which can never satisfy the pin — the gate fails there too, and that is deliberate (an unidentified row is not a per-host liveness claim).

**`set +e` in the gate step:** Actions runs a bare `run:` block as `bash -e {0}` (ADR-170), and errexit dies AT the doppler line on the first non-zero read — rc=4 is the EXPECTED state for the first minutes of every healthy replace, so the whole poll is unreachable without this. (Measured: lint-workflow-errexit-capture.py flags the bare form.)

**`timeout 90` per read** keeps one stalled Doppler API call from eating the whole window — a timeout surfaces as rc=124 via doppler, counted as a non-verdict read. **`env -u` strips the reader's override seams:** `doppler run` injects EVERY key of prd_terraform into the env, and `INNGEST_STATE_QUERY` / `INNGEST_PROBE_ROW_LIB` / `INNGEST_STATE_SINCE` can substitute a fabricated row source for the real query — a green without a row. The gate's green must be exactly as trustworthy as the config it reads, so the seams cannot arrive through it.

<!-- lint-infra-ignore start: describes the pre-existing OPERATOR_APPLIED_EXCLUSIONS break-glass (a local untargeted apply the HALT messages print); owner-reserved recovery, not a prescribed agent step -->
**Strict-SSL preflight (#12742 item 1; CTO rulings 4, 6 and 10, 2026-11-17; review rulings R1 to R6, 2026-11-18).** The step immediately after `Load infra credentials (tiered)` and before `Terraform init`, with no `if:`, runs `tests/scripts/lib/inngest-public-sdk-url-preflight.sh`; the `inngest_host` (birth) job runs the same step in the same slot. It execs `plugins/soleur/scripts/cloudflare-readonly.sh config-entrypoint` under `doppler run` and judges the wrapper's per-rule projection; the pass predicate, the exact `doppler run` line and the residuals are written once, in that script's header. Every refusal prints one `::error::[<tag>]` line naming #12742 and never a token, ref or body (the remedy per tag is the refusal-tag table in `inngest-server.md`). The protected property: no terraform step runs unless the live read passed, and the step sits before `Extract backend credentials` adds more secret material (ruling 6). The old #10538 step sat before any credential loaded; a live read needs the credential, so that property is gone by design. The replace job refuses unless `inputs.confirm == REPLACE-INNGEST-HOST` (R5), in its own `Validate typed confirm (inngest-host-replace)` step placed before `Load infra credentials (tiered)`, so a typo loads no Tier-B secret: a typo-guard on the destructive target, not authorization, matching the other destroying targets; the birth takes no token, and the `confirm` input stays for the other targets (ruling 10). The preflight is not the authorization either: `infra-privileged` has no reviewers (main-only), so the owner's go before the dispatch is. Since #12737 the host's `--sdk-url` is the public serve URL (`https://app.soleur.ai/api/inngest`), and that value reaches a host through this replace, a fresh birth (the disaster-recovery row "server absent" in `inngest-server.md`), or a local untargeted `terraform apply` (the OPERATOR_APPLIED_EXCLUSIONS break-glass that the HALT messages print, for example the pinned-image chain or `luks_key_touched=1`): `hcloud_server.inngest` has no `ignore_changes = [user_data]`, so a full apply plans its replace. That third path has no gate: run the "Read it yourself first" pair in `inngest-server.md` before it and abort on a refusal, or add `-target`s that exclude `hcloud_server.inngest`. A replace still carries all three known risks: (1) a stale non-zero `registry_fns` hiding a failing poll; (2) the first sync after boot can double-fire functions (#7228); (3) a stale private-URL app row can keep being polled over plaintext. Since probe_schema=10, (1) and (3) are readable in the probe row (`sdk_sync`, and `sdk_app_url`'s per-app entries) once a schema-10 host serves; neither pages (deferred, #12742 ruling 3). Pinned by B10 in `plugins/soleur/test/terraform-target-parity.test.ts`, which also requires every copy-paste replace recipe to carry `-f confirm=REPLACE-INNGEST-HOST` and every birth recipe to carry no `confirm=`.
<!-- lint-infra-ignore end -->

**Pre-destroy interlocks, id-pin and the shared liveness gate (#10544, #13204, #13360, #13535, #13663; ADR-100 addendum 2026-12-08).** `Pre-destroy interlocks (#10544, #13204, #13535, #13663)` runs after the inherited-`done` step and before `Terraform init`, with no `if:` (census G5c), and calls `tests/scripts/lib/inngest-replace-preflight.sh all`; under `plan_only` its refusals print as warnings only when `INNGEST_PREFLIGHT_REHEARSAL` is exactly `true` on a `workflow_dispatch`, the git-data precedent. The plan step re-runs `scope --plan` (under `plan_only` it carries only a recorded `scope=refused:` verdict on to the report) and calls `inngest_replace_identity` before the apply; the apply step re-reads the live server with `inngest_replace_recheck` first. The two inline steps that resolved the new iid and polled for the first probe row now live in `tests/scripts/lib/inngest-first-probe-gate.sh`; the replace step keeps its name, and the `inngest_host` birth job calls the same script after its apply (so its timeout is 40, like this job's) and runs `scope` after its strict-SSL preflight. Refusal tags and remedies: `inngest-server.md`.

## workspaces_luks_recut

*(Relocated 2026-11-19 from the job's header comment, #12866, byte gate. On 2026-12-12, #8385 slice 3 / #13782 extracted the retired job body to the reusable callee `.github/workflows/workspaces-luks-recut.yml` (`on: workflow_call` only), leaving a thin caller in `apply-web-platform-infra.yml` that retains `concurrency: web-1-swap` and explicit named secrets; Guard 3 in `tests/scripts/test-workspaces-luks-recut-gate.sh` pins the split wiring. The job remains HARD-RETIRED by #6604 step 7: its first step exits 1 on every dispatch. This is its design as it stood.)*

Selected by `-f apply_target=workspaces-luks-recut` (#6855, #6812). A scoped `terraform -replace=hcloud_volume.workspaces_luks` (+ its attachment) that DESTROYS the dead-man-orphaned LUKS volume (Hetzner id 106406962, already crypto_LUKS, holding the operator-ACCEPTED-discarded 2026-07-20 27-min window) and creates a genuinely RAW replacement with the SAME name — so the existing cutover resolves the new device by name (workspaces-luks-cutover.yml queries the Hetzner API `?name=soleur-web-platform-data-luks`), hits the raw→luksFormat arm, and copies from the then-serving plaintext /mnt/data. UNLIKE workspaces-luks-cutover (an ADDITIVE first provision, un-gated), THIS is DESTRUCTIVE on sole-copy data, so it carries an `environment:` reviewer gate — the sole human authorization (DP-11 F8) — plus a typed confirm token. The passphrase is REUSED (never re-minted); the sourced workspaces_luks_recut_gate ABORTS unless the plan is EXACTLY {volume REPLACE + attachment CREATE} with the then-serving plaintext volume/attachment + web-1 + passphrase all untouched. NO [ack-destroy] bypass. Zero downtime (then): /mnt/data served from the untouched /dev/sdb throughout; attach/detach is a hot Hetzner-API operation.

## web_host_key

*(Relocated 2026-11-28 from the `workflow_dispatch.inputs` comment block, #12879, byte gate; ADR-231 2026-11-28 addendum. The workflow keeps the first line and a pointer here.)*

For apply_target=web-host-create and web-host-replace (#6730, #6969). The var.web_hosts key
of the host to birth or replace (both jobs refuse web-1 by name). Ignored by every other
target.

UNTRUSTED BY POSTURE, not by threat model: only someone who can already dispatch this
workflow can set it, but it is interpolated into `-target=` arguments and a shell
environment, so it is validated against ^web-[0-9]{1,2}$ and routed exclusively through
env: (never `${{ }}` inside a run: body). The regex is the injection guard; the
var.web_hosts membership check downstream is the correctness guard; the sourced birth
gate comparing the PLANNED create address to this key is the guard that actually
protects production. Three layers because a typo here births the wrong host.

## image_tag

*(Relocated 2026-11-28 from the `workflow_dispatch.inputs` comment block, #12879, byte gate; ADR-231 2026-11-28 addendum. The workflow keeps the first line and a pointer here.)*

For apply_target=web-host-create and web-host-replace (#6730, #6969). Overrides the pin
source when web-1's /health cannot be read (the fleet is down; web-1 itself is refused by
both jobs, so it is never the host being born or replaced), or when the host must boot a
release other than the running one. Name a released version whose baked host-scripts match the commit you are
applying (the coherence preflight refuses one whose do not); during an outage prefer the last known-good release. The
preflight compares the baked host-scripts hash only, so it does not catch a bad app build. If a bad release also
changed host-scripts, the preflight refuses the last known-good release too (its baked host-scripts no longer match
main): revert the bad commit on main (or re-release from a fixed main), then dispatch. A web-1 birth would have to read
web-1's own /health to pick its tag, which is circular (#6964); the birth gate refuses web-1, so the /health read only
ever pins a host other than the one serving it. Not a safety weakening: the value still passes the
strict-semver guard, still resolves to an immutable digest, and still faces the coherence
preflight. What it removes is the requirement that a HEALTHY SIBLING exist, a precondition the safety argument never
needed. Same env:-routed, shape-validated handling as web_host_key.

*(Relocated 2026-12-10 from the web-host-create pin step's run comment, #13826 byte budget; the workflow keeps one line
pointing here.)* The /health read fails when the fleet is down (the birth gate refuses web-1 by name, so web-1 is never
the host being born; #6964); `image_tag` is the explicit override for that case.

The coherence preflight call in both jobs starts `env -u HOST_SCRIPTS_SEED_DIR` (#13737): the seed variable's name
cannot reach the preflight from step, job or `$GITHUB_ENV` env. A `$GITHUB_ENV` `BASH_ENV` or `DOCKER_*` still can:
the #13829 residual. *(Relocated 2026-12-10 from the two preflight steps' comments, #13826 byte budget.)*

## expected_luks_volume_id

*(Relocated 2026-11-28 from the `workflow_dispatch.inputs` comment block, #12879, byte gate; ADR-231 2026-11-28 addendum. The workflow keeps the first line and a pointer here.)*

For apply_target=workspaces-luks-recut ONLY. The Hetzner id of the ORPHANED LUKS volume the
operator intends to destroy (read it from the incident / the latest terraform-drift run's
`hcloud_volume.workspaces_luks: Refreshing state... [id=...]` line). The recut gate PINS the
replaced volume's before.id to this value, so a state-corruption that mapped the
workspaces_luks ADDRESS onto the LIVE volume's physical id cannot silently destroy live data
(user-impact-reviewer P2, #6855). Ignored by every other target.

## expected_registry_store_volume_id

*(Relocated 2026-11-28 from the `workflow_dispatch.inputs` comment block, #12879, byte gate; ADR-231 2026-11-28 addendum. The workflow keeps the first line and a pointer here.)*

For apply_target=registry-luks-recut ONLY (#6929). The Hetzner id of the CURRENT zot store
volume the operator intends to destroy. Distinctly named from expected_luks_volume_id
(which is the WORKSPACES volume) — sharing one id input across two targets would make the
wrong-volume mis-dispatch a typo rather than an impossibility.

PROVENANCE — read it from the Hetzner API, NOT from a drift run's log:

```text
  printf 'Authorization: Bearer %s' "$HCLOUD_TOKEN" | curl -s -H @- \
    'https://api.hetzner.cloud/v1/volumes?name=soleur-registry-store' | jq -r '.volumes[0].id'
```

scheduled-terraform-drift.yml captures its plan into a command substitution, so the
`Refreshing state... [id=...]` line NEVER reaches the step log; `gh run view` shows only
the drift verdict. The API read is one bounded command and is independent of the
terraform state the id-pin exists to guard.

## manual-rerun

*(Relocated 2026-11-28 from the `workflow_dispatch.inputs` comment block, #12879, byte gate; ADR-231 2026-11-28 addendum. The workflow keeps the first line and a pointer here.)*

`manual-rerun` (default) preserves the historical escape-hatch behavior EXACTLY
— the `apply` job's allow-list re-run. Every other value selects a dedicated,
MUTUALLY-EXCLUSIVE dispatch job (see each job's `if:`), so a dispatch runs
exactly one apply path. Post-merge trigger (menu ack, not a prod-write authored
by a non-technical user — `hr-menu-option-ack-not-prod-write-auth`):

```text
  gh workflow run apply-web-platform-infra.yml -f apply_target=<target> -f reason='...'
```

The `warm-standby` and `web-2-recreate` targets were REMOVED 2026-07-20 (#6575)
after web-2 was retired 2026-07-17 (#6538). Both hard-`-target`ed addresses that
no longer exist, so neither could run to completion; the runbook surfaces that told
operators to dispatch them were rewritten or superseded in the same change (the
host_creates HALT below, scheduled-inngest-health.yml, the stock-preflight tine, and
knowledge-base/engineering/operations/runbooks/ -- see web-host-birth.md). The web-host
birth path those targets did NOT provide is `web-host-create` below (#6730, ADR-145):
generic over var.web_hosts keys rather than hardcoded to web-2, and a purely additive
+create rather than a -replace of a host that must already exist.

## apply_target field label

*(Relocated 2026-11-28 from the `workflow_dispatch.inputs` comment block, #12879, byte gate; ADR-231 2026-11-28 addendum. The workflow keeps the first line and a pointer here.)*

Rendered as the FIELD LABEL above the dropdown — the last thing a non-technical operator
reads before firing a destructive apply. Kept as a short pointer at the runbooks: the
previous form was 1574 characters on ONE physical line, which no one reads and whose
every edit produced an unreviewable whole-line diff. (Evidence that it went unread: its
registry-region-migrate clause carried the "re-fills from GHCR" wording corrected
elsewhere in this very change.) Per-target detail now lives in each job's header
comment and in knowledge-base/engineering/operations/runbooks/.

## F8 connector guards

*(Written 2026-12-10 for #12867 C-a, #13894 review ruling E; byte gate, ADR-231 2026-11-28 addendum. The workflow carries one header pointer here instead of a comment on each guarded apply.)*

Every saved-plan apply step in this workflow runs
`bash tests/scripts/lib/bastion-host-replace-gate.sh connector-guard-plan <plan> || exit 1` before
`terraform apply`. The guard refuses a plan that deletes the host of the only live tunnel connector, and
reads nothing unless the plan deletes a bastion or web server. Its sent-id read (`conns[].client_id`
matched against the infra-only `bastion-identity` Sentry project) needs `SENTRY_ACTIONS_RO_TOKEN`, so
the steps that run it carry that secret; a step without it fails closed when a delete is planned while
exactly one connector is live. For a bastion delete it also reads that server's state from Hetzner
(`HCLOUD_TOKEN`; #13918): without that token the state is unread, which only ever refuses.

The web-host replace job also runs Guard 4 (`connector-guard "${WEB_HOST_KEY}" -`) as a command, not
sourced: see the library's `bastion_connector_guard_live` header (`HCLOUD_TOKEN` is exported in that
step).
