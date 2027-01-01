---
title: Dedicated bastion; web hosts are identical cattle
status: active
date: 2026-11-10
---

# ADR-327: Dedicated bastion; web hosts are identical cattle

## Context

web-1 is a pet. It is the `ssh.` jump to git-data (ADR-220), the `deploy.` webhook target, the Inngest
SDK URL (ADR-100 Decision 1), the CI SSH key target and the luks-monitor primary. It carries 26
`terraform_data` provisioners, and `web-host-replace` refuses it. web-2 holds the tunnel connector
(ADR-114 I1) and is otherwise cattle. A role pinned to a host key cannot move when that host is
replaced. The owner asked for web-1 to be retired (#9421).

## Decision

Management-plane roles move to a dedicated bastion host, and web hosts become identical and
replaceable. The CTO ruled on this on 2026-11-10, and the ruling is binding:

- **Bastion.** `hcloud_server.bastion` in the web-platform root. It has no public inbound and an
  egress allowlist with a cited consumer per row. Its host key is generated in Terraform. It is born
  and replaced through gated routes, and it runs the same bounded apt and kernel-settle steps (ADR-326).
- **Roles are fields, not key literals.** Each role a web host holds is a field of `var.web_hosts`
  (`lb_weight`, `luks_monitor_profile`, `jump`, `tunnel_connector`), validated so that each
  single-holder role has exactly one host. Derived lists (the GA LB pool origins and the web private
  IP list) are computed from the map, and hand-kept copies are pinned to the derived value by test.
- **No SSH-delivered config to web hosts.** Config arrives only via the baked image and cloud-init.
- **Deploys and Inngest.** One `deploy-<key>.` hostname per web host through the bastion's connector.
  As decided on 2026-11-10, Inngest was to reach the web hosts through a private Hetzner load balancer
  (ADR-100 Decision 1's "private VIP when active-active-N").
  > **Amended 2026-12-27 (#12868):** the private load balancer is dropped, and Inngest reaches the web hosts through the public serve URL.
  > Either tunnel connector may serve a hostname, not only the bastion's. See the addendum of that date.
- **Retirement.** New hosts take new keys (`web-3`), never a reused `web-1`. Before web-1 is destroyed,
  every dirty worktree is flushed to git-data, and a read-only count of unflushed worktrees must read zero.

The work lands as a seven-PR sequence tracked on #9421. The first PR makes `var.web_hosts` keyed and
adds the kernel-settle birth step (ADR-326); it changes no running host. The host-bound-state census
(`knowledge-base/engineering/operations/web-host-bound-state-census.md`) records what a birth must
recreate.

## Consequences

- A new web host is one map entry plus the per-key items the census names (Doppler probe URLs and a
  kernel heartbeat), and it is born drained. Serving it is not yet one entry: the drain gate's input
  (`local.web_lb_gate`), the overlay's `SOLEUR_GATED_HOST` and the unkeyed workspaces LUKS marker each name
  web-2 alone. The plan refuses a second host serving outside the gate, and `lb-weight-gate.sh` refuses
  web-2's marker for any other key, so that wiring is a later PR's edit, not a silent gap.
- The bastion is a single point for the management plane (not for user traffic). Its own replace
  route bounds that risk.
- Until PR 7, web-1 literals remain. `web-hosts-generic.test.sh` ratchets their count down from the
  2026-11-10 measurement to zero.
- As decided on 2026-11-10, the bastion (about €4–5 per month) and the private load balancer (about €5–6
  per month) were to be new recurring costs. The owner approved both that day. Each is recorded in the
  ledger in the PR that creates it.
  > **Amended 2026-12-27 (#12868):** only the bastion is a recurring cost. The load balancer is not built, so it has no ledger row.

## Addendum — 2026-11-18 (#12866, step 2a)

Step 2 ships as two PRs. This one (2a) declares `soleur-bastion` and its gated birth route; the birth
itself is an owner-authorized dispatch after merge. #12879 (2b) adds the replace route and heartbeat,
and blocks step 3. The plan is
`knowledge-base/project/plans/archive/20261119-111207-2026-11-17-feat-dedicated-bastion-host-gated-routes-plan.md`; the operator
acts are in `knowledge-base/engineering/operations/runbooks/bastion-host.md`.

- **Routes are `apply_target` choices of `apply-web-platform-infra.yml`.** `bastion-host-create` is a
  thin job there that calls the reusable `bastion-host-create.yml` (`confirm=BIRTH-bastion`, environment
  `web-platform-infra-apply`), so it runs inside the caller's run and holds the workflow's concurrency
  group. The body lives in its own file because the caller sits at its byte gate
  (`workflow-file-size.test.ts`); 2b's replace job joins it there. Its gate admits only the addresses in
  `tests/scripts/lib/bastion-resources.txt`; `plan_only` runs first and prints the commit and the
  planned addresses for the owner's go.
- **Until 2b merges, the Consequences line "its own replace route bounds that risk" is not yet true.**
  A birth that does not report `fresh_boot_ready` is powered off (disk kept) and commented on #12879;
  there is no in-repo exit until 2b.
- **git-data admits by private-network membership plus forced commands.** Residual: any member of the
  private network reaches git-data:22. The nftables source allowlist is #12880.
- **Hetzner firewalls filter only the public interface.** The bastion's own nftables `input` chain
  drops private-network inbound; git-data does not yet (#12880). The host has no filter of its own
  until the post-settle pass enables `nftables.service` (on the kernel-update path: the first boot, the
  settle reboot and the second apt run); sshd is masked and the zero-rule Hetzner firewall cover that window.
- **Egress rows land with the consumer they serve.** 2a allows DNS to the Hetzner resolvers, NTP for
  `systemd-timesync`, the metadata endpoint for root, and tcp/443 to the apt mirrors and Sentry ingest for
  root and `_apt`, each row cited to its on-host consumer. The lint refuses an output accept row with no
  destination or owner qualifier and any private-range destination. Later steps add rows with their dialers.
- **The bastion host key does not rotate on replace.** Residual: a leaked copy (Terraform state, or
  `user_data` as the metadata endpoint serves it to root on the host) stays valid until a deliberate rotation, which the runbook defines.
- **Cost.** The bastion is EUR 5.99 per month (cx23 plus its primary IPv4), not the EUR 4–5 above.
  The owner's go on the real birth accepts it; the ledger rows land in this PR.
  Since 2026-12-02 it is EUR 9.99 (cpx12 plus its IPv4): cx23 sold out in every EU location, and the owner chose
  cpx12 over waiting, at the first replace (#13113).

## Addendum — 2026-11-20 (#12941, first-boot rehearsal)

The byte pins in `apps/web-platform/infra/bastion.test.sh` passed a template whose boot depends on the image
shipping `systemd-timesyncd`. The public noble cloud image ships it; Hetzner's image is unverified. Step 2a
therefore also needs a runtime rehearsal of the first boot. `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`
boots the rendered `bastion-cloud-init.yml` under real cloud-init, with systemd as PID 1, in privileged
containers on the pinned `ubuntu:24.04` image. It runs in the `bastion-boot-rehearsal` job of
`infra-validation.yml`. The plan is `knowledge-base/project/plans/archive/20261123-002149-2026-11-20-feat-bastion-runcmd-rehearsal-plan.md`.

- **The template installs every user its nftables rules name.** The `skuid` rows name `systemd-timesync`.
  The template did not install `systemd-timesyncd`, which owns that user, so its boot depended on the image
  shipping it. This is latent image-dependency hardening, not a live fault. The apt line now names it, and
  the suite checks every named user exists.
- **`IMAGE_ASSUMED` in the suite is the declared contract with the image.** A container is not Hetzner's
  image. The suite therefore boots a minimal baseline for every row and adds one boot on a package set
  copied from the noble cloud-image manifest. The minimal boot proves the template installs what it needs;
  the cloud-faithful boot proves the template survives the cloud image's copies of the 10 packages it
  touches (`CLOUD_IMAGE_PKGS`), not the rest of the manifest. The suite header lists where the
  container differs from the real host.
- **A failed egress load reports its real reason.** This was a reporting defect, not a boot failure. The
  fatal's `detail` tag now carries the failing lines from both units' journals, or
  `why=no_reason_line` with both units' `Result` values, and no longer systemd boilerplate.
- **The job is advisory on pull requests.** It is not a required check, so a red run can merge. #12942 will
  gate the birth by running the rehearsal inside the birth run and requiring success. Until it lands, the
  runbook's dispatched check is the only gate (`bastion-host.md`, "Pre-birth boot evidence"). Neither reads
  an existing check-run: push runs are paths-filtered and duplicate-skipped, so the birth SHA usually has none.
- **The local runner never executes the suite.** `run-registered-suites.sh` lists it in `DEDICATED_JOB_WHY`
  and treats it like a privileged suite: derived, never executed, sharded or unsharded. Locally, run it
  directly with `bash apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`.
- **Alternative rejected for now: boot the real Ubuntu cloud image under QEMU/KVM with a NoCloud seed.**
  It would still not be Hetzner's image, costs about 600 MB per run, and `/dev/kvm` is unverified on the
  runner class. It reopens on a fault the container provably cannot reproduce, or once `/dev/kvm` is
  confirmed on `ubuntu-24.04` runners with a cached image.
- **Review round, 2026-11-20 (CTO Q27-Q29).** Appended; the bullets above stand as written.
  - *Q27:* both fixture images mask `getty@.service`, `console-getty.service` and `getty.target`. Under
    `--privileged` an unmasked getty would own the developer host's tty1. The suite refuses an image
    without the masks (`BRH_GETTY_UNMASKED`) before any boot.
  - *Q28:* a SKIP verdict exits 0 only on `pull_request` and `push`. On any other event, or none under
    CI, it fails (`BRH_SKIP_ON_GATE_EVENT`), so a dispatched birth-gate run reds on a skipped row. The
    runbook's pre-birth check also requires exactly one `bastion-runcmd-rehearsal: PASS (` line.
  - *Q29:* with no reason line, the fatal's `detail` is `why=no_reason_line nft=<Result> egress=<Result>
    st=<ExecMainStatus> last=<the unit's last output line>`, at most 180 bytes. Every journal and
    systemctl read in `_egress_why` is bounded by `timeout 10`, so a stalled journald cannot stop the
    fatal. The bastion ships no journal, so this tag is the only remote signal.

## Addendum — 2026-11-28 (#12879, step 2b)

This PR adds the bastion replace route. Until a post-birth `plan_only` run of it passes against the
real bastion, the PR and its commits say `Ref #12879`, not a closing keyword. The plan is
`knowledge-base/project/plans/archive/20261129-003616-2026-11-28-feat-bastion-host-replace-route-plan.md`; the operator acts are in
`knowledge-base/engineering/operations/runbooks/bastion-host.md` ("Replacing the bastion").

- **The route.** `bastion-host-replace` is an `apply_target` choice. It takes `confirm=REPLACE-bastion` and
  `expected_bastion_server_id`, and it pins one server id three ways: the dispatch input, the Hetzner API
  read, and the plan's `before.id` for `hcloud_server.bastion`. All three must agree, compared as
  strings, before anything is applied. A TOCTOU step re-reads the API just before the apply and aborts if
  the server's id, name, role label, status or private network changed since the plan, or if the bastion
  firewall's live `applied_to` holds a label selector or any server other than the pin (review Q-R3).
- **The recovery arm (a named departure).** `expected_bastion_server_id=none` admits a bare create of the
  server, but only when the API lists zero `soleur-bastion` servers, the prior state does NOT hold
  `hcloud_server.bastion` (`prior_has == 0`), and the plan's server carries no `before` (`before.id` reads
  `none`). Lost state with a live server is the opposite case and is refused (#13117).
  `web-host-replace-gate.sh` refuses a bare create and sends it to the birth route. The bastion
  admits it because the issue requires an in-repo exit for a lost server, and because only this gate
  checks the API for zero servers first.
- **The firewall's live binding is graded on both arms (review Q-R1, Q-R2, amended on measurement).** An
  update of `hcloud_firewall_attachment.bastion` removes whatever the zero-rule firewall binds and the new
  set does not. On the locked provider (hcloud 1.63.0, measured with real plans against a fake API) that is
  the LIVE binding: the provider's Update diffs the desired set against the firewall it reads from the API.
  `before.server_ids` is state plus live and never shrinks on refresh, so it keeps dead ids and proves
  nothing; the first form of this rule, which pinned it, refused every recovery. The live binding is in the
  plan, as the no-op `hcloud_firewall.bastion`'s `after.apply_to`. The replace arm requires it to be `[]` or
  exactly one entry, the pinned server with no label selector. The recovery arm requires `[]`; the birth
  refuses a non-empty or unknown one (null or absent passes there, since no server exists to be bound).
  On the replace route a missing, unknown or malformed `apply_to`, or a firewall configuration that sets
  it literally (a `dynamic` block is not seen; the live value still grades it), refuses. A run cut off after the create and before the re-binding therefore passes as a normal
  replace pinning the new id.
- **The attachment's before must still be readable.** On both routes an update needs `before.server_ids`
  (null or an array of canonical integers, values not graded) and `before.label_selectors` (empty), and a
  `before.firewall_id` that is present must be `hcloud_firewall.bastion`'s id: an update of another
  firewall's attachment is refused, because the live binding this gate reads is not that firewall's. A
  create must carry no `before`.
- **A separate reusable callee.** This amends 2a's "2b's replace job joins it there". The body lives in
  `bastion-host-replace.yml`, not inside `bastion-host-create.yml`. The reason is that
  `calledApplyingSteps` in `stock-preflight-coverage.test.ts` reads exactly one applying job per called
  file, so a second applying job in the birth file would make both callers read as ungated.
- **The heartbeat moved to #13113.** This amends 2a's "#12879 (2b) adds the replace route and heartbeat".
  The bastion has no heartbeat until #13113. Not-ready runs are commented on #9421, not #12879.
  (2026-11-29, #13127: each not-ready run now files its own `action-required` issue, title
  `BASTION_ALERT_TITLE` in `scripts/lib/bastion-boot-verify.sh`.)
- **Two cases are refused, not handled.** Rotating the host key is refused by both routes (#13116). Lost
  Terraform state with a live server is refused (#13117), because a replace would destroy a server the
  state does not hold.
- **Shared libraries.** The birth-readiness interlock now lives in `scripts/lib/bastion-birth-readiness.sh`,
  which both routes call (F1). The birth gate's create-side checks live in
  `tests/scripts/lib/bastion-gate-common.sh`, which both gates source (R3).
- **The pre-apply id set.** Both routes read every `soleur-bastion` id before the apply and pass that set
  to boot-verify and to the cancel power-off. Neither powers off a server in that set; the summary names
  it as `old_untouched`. A missing or malformed set refuses the power-off (`refused_no_preids`). The set is
  required on every label and by `_bbv_poweroff` itself: there is no no-argument form (review Q-R8).
- **The reviewer gate is the owner's own approval.** `web-platform-infra-apply` requires one reviewer, user
  54279, which is the owner and not a second person. The same is true of the birth.
- **"Its own replace route bounds that risk" holds only once the route has run.** The bastion was born on
  2026-11-28 (run 46196464336), before this route merged and before #12942. The route is built and tested on
  synthesized plans; its first run against the live bastion is the `plan_only` rehearsal, which is an owner act.
- **Step 3 (#12867) must revisit replace downtime.** The replace destroys before it creates, so the
  bastion is gone for the length of the run. That is acceptable while nothing dials it. Once step 3 gives it
  consumers, step 3 must choose either a blue-green design (a second name and IP) or a drain-then-replace
  with a bounded window. (Discharged 2026-12-01: the #12867 addendum, "Recovery arm and replace downtime", chose
  drain-then-replace, 30 min bound, no second bastion.)
- **Step 3 is gated on #13113 (the heartbeat).** Giving the bastion a consumer is blocked until #13113
  ships its heartbeat. A bastion that something dials but that nothing monitors would fail silently, so the
  heartbeat comes before the first consumer, not after.

## Addendum — 2026-11-29 (#13113, the heartbeat)

The bastion gets a Better Stack heartbeat, `soleur-bastion-prd`. Status: accepted. The monitor was
armed on 2026-12-02 (runbook D4, after the D3 replace run 46976006201 put a cpx12 bastion, server 178730068, at READY). It is built in one PR and delivered in owner-gated steps after it merges. The plan is `knowledge-base/project/plans/archive/20261202-093516-2026-11-29-feat-bastion-better-stack-heartbeat-plan.md`.

- **The monitor is not a bastion resource.** `betteruptime_heartbeat.bastion` lives in `uptime-alerts.tf`. The per-merge
  apply creates it, paused. `bastion-resources.txt` is not widened: the monitor's URL is read by the bastion's user data,
  so it appears in a bastion plan only as an upstream address, and it must plan `no-op` there. Any other action on it is
  refused by both bastion gates. So the per-merge apply runs first, and the bastion plan second.
- **What a beat means.** A 60 s timer beats only while the egress allowlist was loaded within the last 2700 s of uptime.
  An older stamp sends `/fail` with `reason=egress_refresh_stale`. A missing stamp in the first 2700 s sends nothing.
  Silence for `period` 60 s plus `grace` 1200 s pages about 21 minutes after the last beat (480 s from #13540, about 9
  minutes; see the 2026-12-01 "Grace" bullet). The stamp is in `/proc/uptime` seconds, so a clock step cannot fake it.
- **What it cannot tell apart.** `/fail` uses the path it reports on. If DNS is gone, or the frozen address set no longer
  holds the vendor's address, the beat stops and the page reads the same as a dead host.
- **The vendor's name is a mandatory allowlist row.** A lookup that fails keeps the previous set, as for every other row.
  At first boot it stops the boot at `egress_load`, as losing Sentry's name already does. An HTTP outage of the vendor
  stops nothing: the first beat only warns (`heartbeat_first_beat`).
- **The egress sets are not an exfiltration boundary.** Better Stack's addresses are shared Cloudflare edges (AS13335) that
  answer for other sites by SNI; the archive's are Canonical's own (both measured 2026-11-29). This PR adds that
  exposure, so the vendor's addresses sit in a second set that only root can reach (`soleur_egress_beat`); `_apt` keeps the
  apt and Sentry set. An address both sets hold is reachable by both users. #12867 must treat root's egress as
  Cloudflare-wide.
- **A green monitor means refreshed, not enforced.** The stamp records that a load succeeded. The beat holds no
  capability and does not read nftables.
- **The URL is frozen into the host**, as on the registry host, and unlike the hosts that read theirs at run time.
  Recreating this monitor therefore needs a replace, and until it lands the new monitor, born paused, watches nothing (runbook
  "Recreating the monitor", #13116).
- **No log shipper and no kernel marker yet.** The shared ingest token fails ADR-198 leg 3. `logtail_source.token` is not
  marked sensitive by the provider, and this repository's plan output is public (ADR-218, #8124). The marker is #13157,
  which must land before step 3 (#12867) gives the bastion a consumer.
- **Step 3 starts from a live monitor, not from this merge.** #12867 must require the status read to say `paused=false
  status=up` (D4) and `arming_pending` gone from the manifest (D5).
- **Step 3 must revisit `grace`.** 21 minutes is acceptable only while nothing dials the bastion (480 s from
  #13540, about 9 minutes; see the 2026-12-01 "Grace" bullet). (Discharged 2026-12-05: #13540 moved grace to 480 s, live in
  uptime-alerts.tf.)

## Addendum — 2026-11-30 (#12942, the dispatch tie)

Technical forks ruled by soleur:engineering:cto on 2026-11-30. Three 2026-11-20 statements no longer hold:
"#12942 will gate the birth by running the rehearsal inside the birth run" is done, on both routes, and
"Until it lands, the runbook's dispatched check is the only gate" is retired with that check, and so is the
pre-birth check's `bastion-runcmd-rehearsal: PASS (` line (Q28), with the runbook heading that held it. The
bare `confirm` tokens of the 2026-11-18 and 2026-11-28 addenda are now the `plan_only` form.

- **Both apply jobs need the rehearsal.** `bastion-host-create.yml` and `bastion-host-replace.yml` each
  carry a `bastion-boot-rehearsal` job equal to the one in `infra-validation.yml` minus `needs:`/`if:`, and
  the apply job lists it in `needs:`. This amends Q26 item 2, which asked the apply job to test the result:
  a plain `needs:` with no `if:` already refuses anything but success, and a job-level `if:` would add a
  way to override it. It runs on `plan_only` and on a real run. There is no check-run lookup.
- **The SHA rides in `confirm`.** `plan_only=true` takes the bare token; a real run takes `<TOKEN>@<sha>`,
  equal to the run's own commit. A new dispatch input would spend the caller's last bytes (968 under its
  ceiling, #8385) on a frozen path; this needed no caller edit. A real run is refused on a re-run, because it
  keeps the first attempt's commit, and a re-run of failed jobs also keeps its rehearsal result.
- **What the tie does not prove.** It proves the value names this commit, not that a `plan_only` run
  happened, passed or was read. It does not bind the pin, and it is checked at the commit the run was dispatched
  at: a merge after the dispatch does not stop a run that waits for its approval. The value is public (it is a commit on `main`). The control against a
  wrong act stays the owner's approval, which is not two-party.
- **The `plan_only` summary is the disclosure.** It prints the value to copy and what the approval accepts.
  A job of its own before the approval was cut: it would show the same text on a run nobody has read yet.
- **Identity has two readers.** `test-infra-suite-registration.sh` compares the job's text to the canonical
  one; `test-bastion-host-replace-workflow.sh` compares the parsed jobs and closes the create callee's
  top level, jobs, step shape and plan line, as the
  replace callee's own rows do by name and by execution. It also closes both callees' `on:` and their one caller:
  a string `plan_only` could pass the confirm check as a rehearsal and not the steps' `if:`.
- **The recovery arm is gated too, with no bypass.** After a replace whose destroy landed and whose create
  failed, rebuilding needs two green rehearsals (`plan_only`, then real). The replacement boot shares the Ubuntu
  archive with the rehearsal but not Docker Hub, the harness or the fixture's tighter apt budget, so a rehearsal
  can be red while a boot would pass (3 red of 72 `infra-validation.yml` jobs that concluded green or red,
  2026-11-28 to 2026-11-30 15:37Z, all on one day: two archive timeouts, one boot cap at `apt_update`). Accepted
  while nothing dials the bastion; #12867 must measure that rate and revisit this together with replace downtime
  before its first dialer lands. (Discharged 2026-12-01: "The rate of record", 5 red of 174 (2.9%); each dialer plan,
  J-d included, reads the re-read.)
- **Cut.** A second firewall read on the birth (no server exists there), `umask` and plan-file masking on
  the birth (hosted ephemeral runner, no upload step, step list pinned), and a stock-preflight location
  guard (it feeds advisory text only). Moved: the birth gate's attachment `no-op` and the recovery texts to
  #13196 (after #12931 step 6), the AWS Doppler stderr to #13197.

## Addendum — 2026-12-01 (#12867, the recovery arm before the first dialer)

Technical forks ruled by soleur:engineering:cto on 2026-12-01, as the 2026-11-30 addendum asked. No dialer, role,
workflow or Terraform changes here. The query, the per-red table and the method are in the plan,
`knowledge-base/project/plans/2026-12-01-infra-web-1-retirement-step-3-bastion-roles-rearm-ruling-plan.md`
(archived with a timestamp prefix when this ships), section "Measurement".

### The rate of record

- **5 red of 174, 2.9%, 95% interval 1.0 to 8.3%** (Wilson at an effective n of about 100, for clustering), for
  `bastion-boot-rehearsal` as a dispatch grades it, over the job's whole history: 2026-11-20 to 2026-12-01T08:18:31Z.
- **Counting.** In jobs, not runs, deduplicated (a re-run copies an untouched job into the new attempt), on the suite's
  verdict line. A suite SKIP leaves a pull-request job green and fails a dispatch, so by job conclusion the same set reads
  4 of 174, and "3 red of 72" (2026-11-30) omits the 14:56Z SKIP of that day: the same window reads 4 of 72 as a dispatch grades it.
- **Classes.** 2 are measured false reds: only mutation row M2 (it removes `preserve_sources_list`) was red or skipped, and
  every row that boots the real template passed in the same job. 3 are indeterminate: the fixture image build's apt step
  timed out before any template boot (two with the archive unreachable, one with its probe at 200). 0 are true reds. So 2
  to 5 of 174 are false.
- **Shape.** One isolated red (2026-11-26) and one episode (2026-11-30: four consecutive executions, at most 3 h 47 min
  from the last green's end to the next green's start). An execution here is a concluded one; gate-red is FAIL or SKIP.
- **Not shown.** Sensitivity is unmeasured: no faulty template is known to be among the 174. No rehearsal has run in a
  real dispatch yet. 33 cancelled executions carry no verdict, so the true rate may be a little higher.

### Recovery arm and replace downtime

- **The recovery arm stays, with no bypass.** Nothing dials the bastion today; with the drain below, a blocked recovery
  leaves the callers on their fallback; and a plain `needs:` with no `if:` cannot be argued around. The accepted cost: a red
  may block a recovery that would have booted. A follow-up PR (its issue is filed and linked from #12867 after this merges) makes M2 die without the
  live archive and moves the fixture build to https with wider apt budgets. Every row keeps grading, because a green must mean the suite could go red.
- **It reopens on any of:**
  1. the rehearsal blocks a real recovery or replace for more than 4 h, from the first red's end to the first green's end.
     The session that dispatched it reads this and writes it on #12867 (on #9421 if #12867 is closed);
  2. the re-read below is 10% or more gate-red as a point estimate (5 of 50 at the minimum count; its interval is reported,
     not tested), or has an episode longer than 4 h. The author of each dialer PR's plan reads this;
  3. the jump PR (fallback: web-1 as `jump_holder`) or the connector and registry PR (fallback: the second live connector,
     which also carries `registry.`) is about to merge without its fallback; B has none. A criterion in each one's plan;
  4. step 7 is about to start and the jump fallback is still web-1. A comment on #12871.

  No automated observer exists for these or for the re-read. An *episode* is a maximal run of consecutive gate-red executions with two or more reds,
  measured from the last green's end before it to the first green's start after it.
- **A reopened exit** releases the recovery arm only: the replace arm and the birth keep their plain `needs:`, and every
  other control on the route, listed in an ADR or not, stays. It starts from a credentialed zero-server read inside the
  approved apply job and zero servers in state, is never bound to the typed input alone, and is its own PR.
- **Replace downtime is drain-then-replace, with no second bastion.** This ends the 2026-11-28 choice. The bound is
  30 min, from the start of the destroy to one replace's boot-verify verdict. Missing it, or a not-ready verdict, means
  only that the callers stay on their fallback. Recovery rehearsals, approvals and archive waits are outside the bound.
  Blue-green costs a second name, address, pin and tunnel binding, and every gate assumes one server.
- **A drain or a reversal** is a merge that moves `jump_holder` to its fallback, prepared by the agent and merged on the
  owner's typed go. It is done only when a read of the live tunnel config names the fallback (a queued apply can be superseded).
- **The push-apply SSH stage is graded by neither dispatch route's tie.** It stays as it is until the jump PR, whose plan rules on it.

### Role shape, heartbeat grace, and the re-read

- **Roles.** Amends the Decision's "Roles are fields, not key literals" for the two roles the bastion takes, because
  `hcloud_server.bastion` is not in `var.web_hosts`. `jump_holder` is one string; `tunnel_connector_holders` is a set of
  one or two. A value is a `var.web_hosts` key or the reserved `bastion`, resolved through one local map; an unknown name
  fails the plan, and no key may be `bastion`. The map resolves `bastion` to the literal `local.bastion_private_ip`, and
  nothing in the per-merge `-target` set references a bastion resource or its host key, because `-target` would pull that
  resource into every merge's apply. No code now: the one-holder validations on `jump` and `tunnel_connector` hold.
- **Grace.** After template PR A (refresh every 5 min, max age 900 s, with #13157), its replace ready and the monitor `up`, a PR moves
  grace from 1200 s (set by #13154, not yet on `main`) to 480 s by the per-merge apply, read back live: the reverse order
  would put 480 s against a live 900 s refresh. A rollback of the template puts grace back to 1200 s first. 480 s is a
  target, not a measurement. At 480 s a replace may page after about 9 minutes, inside the 30 min bound: that page is
  expected, the monitor is not paused for it, boot-verify stays the verdict, and the grace PR changes the runbook's
  21-minute lines. #13154 reached `main` on 2026-12-02. #13540 (2026-12-04) moves grace to 480 s, live once its
  per-merge apply reads back `grace=480`.
- **Re-read.** The rate is read again when PR B's plan is written, refreshed if more than 7 days old at B's merge, and
  again by the jump and the connector PR. The window is the shorter of 60 days (job logs last 90) and the time since
  the later of 2026-12-01T08:18:31Z and the M2 follow-up's merge, if merged. It covers `infra-validation.yml` and the
  dispatch runs of `apply-web-platform-infra.yml`. It needs 14 days and 50 executions; if unmet, the PR waits.
  (Its 14-day span is superseded 2026-12-07, below; the window, scope and method stand.)
  Amended 2026-12-06 (Ruled by CTO agent): for host-edit PR B only, which moves no caller and whose merge applies
  nothing to the bastion, the merge needs the verdict-line re-read at merge to show at least 50 executions, a point
  estimate under 10% gate-red, and no episode over 4 h. The 14-day span moves to B's first real `bastion-host-replace`
  dispatch (`plan_only=false`), which waits until the window holds 14 days and 50 executions. The jump and connector
  PRs keep this rule unchanged. (Superseded 2026-12-07, below.)
  Amended 2026-12-07 (#12867, ruled by CTO agent; measurement: #12867 issuecomment-7477175772): this replaces the
  re-read's 14-day span with the conditions below and adds the connector and CI-dial conditions; no other gate
  changes. Re-read at the ruling, method as above, from the M2 follow-up's merge (#13290, 2026-12-02T01:41:49Z), the
  start this rule sets, to the last concluded execution's end (2026-12-07T07:01:27Z): 387 executions, 8 gate-red,
  2.1% (0.6 to 7.1% at an effective n of about 100; plain Wilson 1.1 to 4.0%). The 387 include 7
  `bastion-host-replace` dispatch rehearsals, all from plan-only runs, all green. Longest episode: 7 reds on
  2026-12-06, an archive outage, 3 h 23 min from the last green's end (00:21:53Z) to the first green's start
  (03:44:34Z). Executions fall on 6 UTC days, Wednesday to Monday.
  - **Base check.** A re-read at the act shows at least 50 executions, a point estimate under 10% gate-red, no episode
    over 4 h, and no open episode (the latest execution is green). An archive-outage episode is one whose every red
    logs "with the archive probe failing".
  - **Replace.** The first real `bastion-host-replace` dispatch (`plan_only=false`) needs the base check and a live read
    just before it that shows no caller names the bastion: not `jump_holder`, not `tunnel_connector_holders`, and no
    workflow on `main` (nor a secret it reads) names the bastion as an SSH host or jump.
  - **Jump PR, and connector and registry PR.** Each merge needs the base check, executions on at least 7 distinct UTC
    days covering all seven weekdays, and one archive-outage episode in the window that ended within 4 h (2026-12-06
    qualifies while it is inside the window). Criterion 3 must not fire: the jump PR's fallback is its drain PR, the
    connector PR's is the non-bastion connector, both as below; if either is missing, the PR waits. Before the jump PR
    merges, its drain PR (`jump_holder` back to web-1) is open, stacked on the jump PR's head, with green checks, and
    the jump PR's plan shows that the drain's apply moves `ssh.` without dialing through `ssh.`. At every later merge
    or dispatch while `jump_holder` is the bastion, the drain PR is rebased on `main` with green checks.
  - **Connector PR.** At its merge, a Cloudflare API read of the tunnel's connections lists two connectors with active
    connections, each connection's `origin_ip` matched to one `tunnel_connector_holders` holder's public IPv4. The PR
    shows that `deploy.`, `ssh.` and `registry.` each answer through the bastion connector, that `registry.` also
    answers through the non-bastion connector, and that the bastion's egress admits exactly their origins; one tunnel
    balances across both connectors, so its plan names how it isolates each connector for the check. After it merges, a
    bastion replace and a replace of the other connector's holder start only when that read shows both connectors
    active. A bastion recovery is exempt.
  - **CI dial change.** A change to what CI dials takes the jump PR's conditions. In place of the jump drain, its own
    revert PR is open with green checks, and that revert's apply does not need the path it reverts. Amended 2026-12-10
    (#12867, ruled by CTO agent): CI's first SSH hop is `Host jump`, which follows `local.jump_holder`, so J-b's flip
    of the holder to the bastion (J-b2 in the J-b plan; see "The split") is itself a CI dial change, and no separate
    CI-key PR exists. J-b2 carries this condition in addition to the jump PR's own: its revert PR is its jump drain
    PR, which keeps every drain requirement in "Jump PR" above. web-1's remaining direct CI SSH destinations (listed
    on #12871) leave in step 7, beside the two moves the "Step 7" rule names, under "Sole path".
  - **Sole path.** 14 days and 50 executions stay for any merge or dispatch after which a caller has no path but the
    bastion and no one-merge fallback: `tunnel_connector_holders` is the bastion alone; the jump drain target is removed,
    retired or re-targeted (web-1, its jump config or its CI key removed; step 7, #12871, included, beside criterion 4);
    or CI or `registry.` is reachable only through the bastion.
  - **No re-read.** A #12867 PR needs none only when its plan leaves `jump_holder`, `tunnel_connector_holders` and every
    CI SSH destination unchanged and its diff changes no bastion user_data input (PermitOpen list, jump set, connector
    source address, key `from=`, `jump_authorized_key`).
  - **No date.** Outside "Sole path", these conditions bind at each act whenever it runs; no calendar date gates them.
  - **Why.** The span guards against reds that bunch in time and block a recovery while a caller depends on the
    bastion. Before the jump PR no caller does; after it, a one-merge fallback kept ready limits the harm to the owner's
    go and one apply. What the span bought was calendar coverage; the weekday and outage conditions test it directly.
  - **Dissent.** Six days cannot show a two-weekly or monthly cause. Saturday had 23 executions. The 2026-12-06 episode
    ended 37 min under the 4 h line.
  - **Owner-only stands unchanged.** Every act on the Owner-only list under "Constraints on the later PRs" still needs
    the owner's typed go naming the exact command.

### Constraints on the later PRs

- **Order.** Template PR A (#13157 and the refresh figures), then the grace PR. Those and #12867's preconditions, then
  host-edit PR B (the first dialer PR, though it moves no caller), then the jump PR, then the connector and registry PR.
  The last three are the dialer PRs.
- **#12880** is decided before B opens and confirmed at B's sign-off.
- **Host key.** B lands the on-host proof (#12880, comment 6991610861) before the jump PR pins the key.
- **Every move of `jump_holder` onto the bastion, first or later,** needs a ready boot-verify, `paused=false status=up`, and
  the user-facing check #12867 asks for, with at least one dial that crosses the jump and a stop and a reverse rule.
- **Input, not ruling.** The obligations drafted for each PR are review input (PR 13252, issuecomment-7309334018), copied to
  #12867 after this merges. Each dialer PR's plan takes or refuses every line by name, with a CTO ruling.
- **Owner-only.** This addendum authorizes no production act and narrows no existing gate (its own re-read span
  excepted, as amended 2026-12-06 and 2026-12-07). Each of these, among others, needs the owner's typed go naming the
  exact command:
  - every act that creates, replaces, recovers or rotates the bastion or git-data, by any route, `plan_only` included (AC13
    of #12879's plan is one);
  - each dispatch of the jump dial in a user-facing check;
  - each merge that changes `jump_holder` or `tunnel_connector_holders`, in either direction;
  - each merge of B, the jump PR and the connector PR;
  - #13154's D1a, D2, D3 and D4; #13116's rotation act; any monitor delete; any arming or re-arming of the heartbeat; the
    out-of-band Logs source.

## Addendum — 2026-12-02 (#13157, the kernel marker)

**Status: live (delivered 2026-12-04; see the Delivery update of 2026-12-16 below; was: adopting until the post-merge replace).** The repository carries the target state from template PR A's merge; the
marker is live only once the owner-approved bastion replace boots from this template and the source is minted and connected.

- **Its own emitter, held to the shared collector.** The bastion ships no Vector and no Docker, so it cannot run the shared
  collector through the journald path. `apps/web-platform/infra/bastion-kernel-marker.sh` reuses the collector's measurement
  logic with `role=bastion` and no `host=`, refuses any line outside one anchored grammar (exit 65) and POSTs the one-key
  body `{"message": <line>}`. `host-kernel-marker.test.sh` runs every `run_hkm --role web` case through both programs and requires the
  same line, so a drift in either reds there. The token reaches curl only on stdin (`-K -`); the unit loads no
  `EnvironmentFile=` (ruling W1). Timer: 2 minutes after boot, then every 6 hours.
- **A single-purpose Logs source, minted, with no Terraform resource.** `soleur-bastion-logs-prd` (team 520508,
  `eu-central-1a`, 90 days) has one writer, the emitter, so the source is the identity. It is minted by the staged
  `bootstrap.sh` in the #13157 spec directory after the owner's typed go, per ADR-198's 2026-12-02 addendum; the token
  is the sensitive variable `bastion_betterstack_logs_token`, baked into a 0600 root file.
- **The bootstrap probe row.** The source carries one historical extra row: the
  `SOLEUR_BOOTSTRAP_PROBE v=1 source=bastion nonce=<hex>` row a bootstrap connection stage posted on 2026-12-03 to prove a
  new SQL connection read the table (the run that left orphan 607388; no connection was rotated to, see the #13157 note in
  `betterstack-log-query.md`). That stage was removed (CTO ruling, review round 6, 2026-12-03; #13504), so no
  other probe row is written. The
  reader's prefix filter (`SOLEUR_HOST_KERNEL v=1 role=bastion` and a space) ignores it.
- **Egress: the AS10922 family and the single optional row.** "Egress rows land with the consumer they serve" (2026-11-18)
  gains one optional row: the Logs ingest host, cited to `bastion-kernel-marker.service`, resolved into a third root-only set
  `soleur_egress_logs` (tcp/443). The addresses are Better Stack's multi-tenant ingest (AS10922): root on the bastion can
  reach any tenant's source there, the same exfiltration class the Sentry row already accepts. The row is the only one
  allowed the `optional` field (`lib/bastion-lint.py` requires exactly one, citing that unit): a lookup that answers
  nothing, or anything other than public IPv4, logs `SKIP: <host>` and leaves its own set empty rather than failing the
  refresh, so a failed or non-public Logs lookup degrades the marker only, never the heartbeat or the host's other egress.
- **Refresh figures.** The egress refresh moves to every 5 minutes and the heartbeat's `MAX_AGE_S` to 900 s. The interval check
  models systemd's 60 s timer slack: `2 × (refresh + 60) <= max_age` and `refresh + 60 < grace`. Grace stays 1200 s here;
  the 2026-12-01 "Grace" bullet's later PR moves it.
- **The stored budget.** `user_data` is `base64gzip()` of the whole render (compression, not encryption), with a plan-time
  precondition on the stored size against Hetzner's 32 KiB cap. Measured: about 49.3 KB raw, 26.5 KB stored
  (after the #13376 review round; 45.9 KB / 24.9 KB before it).
  `bastion.test.sh` checks the stored size and that the stored bytes decode to the plaintext render.
  Since #13414 the three repo scripts (egress, heartbeat, kernel marker) are embedded as raw `content: |` text, not
  base64 (the credential env files, heartbeat and kernel-marker, stay base64; bastion-egress.env is raw by design), because base64 inside the gzip hid their repetition: measured 2026-12-04
  (terraform 1.10.5, fixture inputs) at 46.0 KB raw and 20.2 KB stored, from 49.3 KB and 26.5 KB, leaving
  12.6 KB under the cap.
- **Delivery update (2026-12-16, #13554, Ref #12867):** **Status: live (delivered 2026-12-04).** The post-merge replace
  that delivered the kernel marker ran on 2026-12-04 (`bastion-host-replace` run `47296484060` at `85af3093c6`, server
  `178955730`, READY `09:19:54 UTC`). The delivery read at `09:25 UTC` returned `fresh`, `kernel_state=observed`,
  `age_hours=0`, `uptime_s=76`.
- **Source (2026-12-18, #12867):** The source was minted by 2026-12-03 (its bootstrap probe row above) and is
  connected: the 2026-12-04 09:25 UTC fresh row is the emitter's own.

## Addendum — 2026-12-05 (#12867 PR B, sshd behind the closed ruleset and the host-key proof)

**Status: live (2026-12-07, #12867 comment 7486110320; see the Activation record below; was: adopting until the post-merge replace).** The repository carries the target state from B's merge; the bastion
listens only once the owner-approved replace boots from this template and boot-verify reads `fresh_boot_ready` with the
`ssh_hostkey` and `ssh_listen` breadcrumbs before it. Plan:
`knowledge-base/project/plans/archive/20261206-103103-2026-12-02-feat-bastion-host-edit-pr-b-hostkey-proof-plan.md` (rulings on #12880,
comments 7338248949, 7360545736 and 7360579857; F1-F4 in its decision-challenges file).

- **Invariants.** P1: sshd never accepts a connection while the closed input chain (policy drop) is not loaded. P2: sshd
  returns after a plain reboot without a replace. P3: sshd serves exactly the Terraform-minted host key, proved before it
  serves anything. P4: the only login (`soleur-jump`) reaches only tcp/22 on the web hosts and git-data. P5: inbound
  tcp/22 only from the connector holder's private address. P6: a bad first boot is a not-ready verdict the replace reads;
  a bad later boot pages.
- **How each is bought.** bootcmd unmasks, disables and masks `ssh.socket` on every boot (a mask alone leaves the
  `ssh.service.requires/ssh.socket` link its `RequiredBy=` installs, and every `ssh.service` start then fails; measured
  2026-12-05 on openssh-server 1:9.6p1-3ubuntu13.20), and masks `ssh.service` while the armed marker
  (`/var/lib/soleur/ssh-armed`, written at `ssh_listen` after the proof) is absent. The gate
  (`bastion-hostkey-proof.sh gate`, ssh.service's `ExecStartPre` and `ExecReload`) refuses unless the marker exists, the
  printed input chain equals the closed chain line for line (policy-drop header first, then the loopback, established,
  DHCP and connector rows, nothing else: an appended accept row or a header smuggled in a multi-line comment refuses as
  `chain_not_closed`), and the proof passes; a refusal writes a one-word verdict to `/run/soleur/ssh-gate.verdict`. The
  drop-in adds `Requires=`/`After=nftables.service` and `Wants=`/`After=bastion-egress.service`, resets `ExecStart` to
  `/usr/sbin/sshd -D` (no `$SSHD_OPTS` from `/etc/default/ssh`, so the daemon started is the daemon proved), and sets
  `StartLimitIntervalSec=0` with `RestartSec=10s` (a refusal that clears recovers by itself while the verdict pages;
  F4's principle). bootcmd records both units' active/enabled state once per disk. `on_err` disarms, masks and kills `soleur-jump` sessions before anything else.
  `02-jump.conf` allows only `soleur-jump`, by a root-owned key file holding the CI public key with
  `from="<source>",restrict,port-forwarding`, with `AllowTcpForwarding local`, `PermitOpen` to the rendered set, no tty and
  `ForceCommand /usr/sbin/nologin`; the nft output row for that set is bound to `meta skuid soleur-jump`.
- **Rulings F1-F4.** F1: a later boot's failure reaches Better Stack through the heartbeat (`/fail
  reason=ssh_gate_<verdict>` whether or not the marker exists, the verdict outranking the unit's state, or, once armed,
  `ssh_down_<Result>`, which includes `activating` in `auto-restart` (a non-gate start failure retried with no start
  limit); any other `activating`, `reloading` and `deactivating` send nothing);
  no second emitter. F2: no `ListenAddress` (it would break P2 when the private NIC attaches late); P5 is the exact input
  row. F3: the gate refuses without the armed marker, so P1 does not depend on unit ordering against bootcmd (the
  rehearsal prints that ordering as a fact, ORD). F4: `Requires=nftables.service` but only `Wants=bastion-egress.service`:
  a DNS blip that fails the egress refresh must not keep sshd down, because the gate reads the closed chain itself.
- **Amendment of "Egress rows land with the consumer they serve" (2026-11-18).** The jump output row lands with the
  account that will carry the jump PR's callers, before those callers: the replace that delivers it must be ready before
  the jump PR merges. The row is bound to the account's uid and to the derived set, so it carries nothing until then.
- **AB-1, the exfiltration assumption.** Root on the bastion can already send data anywhere behind Cloudflare and the
  other tcp/443 rows; B widens no row for root and gives `soleur-jump` only private tcp/22.
- **Derived inputs and their owner.** `bastion.tf` derives the jump set (every `var.web_hosts` private address plus
  git-data's) and the source (the one `tunnel_connector` holder). `bastion-jump-inputs.lock` records them and
  `bastion.test.sh` JUMP holds it equal to the derivation, so the PR that edits `var.web_hosts`, git-data's address or the
  connector flag also edits the lock and owns a "bastion replace follows" hold: the running bastion keeps the old
  `PermitOpen`, set and source until replaced. The connector PR that allows more than one connector turns the single
  source into a set (input row, gate env, key `from=`).
- **The CI key reaches the jump account.** `jump_authorized_key` is the public half of `tls_private_key.ci_ssh`, already
  root on the web hosts, so a separate jump key would separate no holder. A rotation of that key needs a bastion replace
  after it (`ci-ssh-key.tf`, `tests/scripts/lib/bastion-resources.txt`).
- **Parity coupling.** `bastion_hostkey_proof` is a byte copy of git-data's `git_data_hostkey_proof`, held equal by
  `bastion-hostkey-proof-parity.test.sh`; a git-data proof fix now edits the bastion copy too and is followed by a
  bastion replace.
- **Residuals.** Root on the bastion can delete the marker (the next boot masks ssh and the heartbeat then says nothing
  about ssh), rewrite the loaded input chain between egress refreshes (each refresh re-loads the whole baseline), or edit
  the gate; each already defeats every on-host check. Before `write_files` on the first boot only bootcmd's mask protects
  the host; if the image ever enabled `ssh.socket`, sshd could listen from `sockets.target` with the image's
  configuration. The ready event's detail records `ssh_at_first_bootcmd=socket=<a>/<e> service=<a>/<e>` (written once
  per disk, so the settle boot cannot overwrite it), read on the replace. If boot-verify powers a host off between the
  marker and `fresh_boot_ready`, a later manual power-on starts sshd through the same gate checks, with no off-host ready
  report. Until the jump PR, a `soleur-jump` login is not logged off the host; accepted because the connector holder
  already reaches git-data:22 and the web hosts over the private network with the same key, equally unlogged off-host
  (the jump PR ships the log, with its runbook trigger, #13598). `ExecStopPost`'s `pkill` runs on every restart
  (an openssh upgrade, an nftables restart), so the jump PR's callers must retry a dropped forward.
- **The stored budget.** Measured with B and its review round (terraform 1.17.2, fixture inputs, 2026-12-06):
  `bastion.test.sh` BUDGET printed raw 61,245 B, stored 26,132 B against the 32,768 B cap (the PR body's
  "user_data headroom" section); that row and the plan-time precondition hold the cap.
- **Activation record (2026-12-07, #12867 comment 7486110320):** replace run `47843776211` at `6998012311` replaced server `178955730` with `179411088` (private IP 10.0.1.70 and host key kept); runbook steps 4 (kernel marker) and 5 (sshd delivery trail and monitor) passed.

## Addendum — 2026-12-07 (#12867 J-log, the jump login log)

**Status: live (booted 2026-12-08, #12867 comment 7528591360; tail proven 2026-12-17 and re-read 2026-12-18, #12867 comment 7826482317; see the Activation record below; was: adopting until the replace that boots it).** Plan:
`knowledge-base/project/plans/archive/20261208-083217-2026-12-07-feat-bastion-jump-holder-dialer-pr-plan.md` (J-log); measured shapes in
`knowledge-base/project/specs/archive/20261208-083217-feat-feat-12867-jump-pr/jlog-evidence.md`.

- **Supersedes two statements, which stay as written above.** The 2026-12-02 addendum's "has one writer, the emitter,
  so the source is the identity": `soleur-bastion-logs-prd` now has two writers on the same host, the kernel marker and
  the jump login log. The source still identifies the bastion; each reader selects its writer by message prefix
  (`SOLEUR_HOST_KERNEL` for `host-state.sh`, `SOLEUR_BASTION_JUMP` for `scripts/bastion-jump-log-read.sh`). The
  2026-12-05 addendum's "Until the jump PR, a `soleur-jump` login is not logged off the host": the log now exists,
  from the boot that runs it.
- **What is logged.** `bastion-jump-log.sh`, run as root every minute by a timer, reads sshd and the kernel from the
  journal after a stored cursor and posts one `SOLEUR_BASTION_JUMP v=1 role=bastion` line per event: `accept`,
  `failed` (publickey, invalid_user, not_allowed, preauth), `open dst=<ip>:22` (a kernel log of a new soleur-jump
  connection, from a log-only nft row directly above the jump accept row, which matches jump-set members only),
  `denied src=` (a forward outside PermitOpen; no destination, which is client text), plus `start` per boot,
  `alive` after an idle hour (a pull-side coverage line, not a monitor: no heartbeat resource, no alert), `gap` when
  the cursor rotated away or journald suppressed sshd lines, and `refused` for a line no grammar admits. Client text
  (user names, forward host names) is never posted. The post, token handling and egress are the kernel marker's; no
  egress row is added.
- **The optional Logs row now carries the jump log too.** The 2026-12-02 reasoning that the `optional` Logs egress
  row "degrades the marker only" no longer holds: a skipped lookup also holds back the jump log. It delays without
  losing (the cursor is held and the run exits 75 to retry each minute; the backlog drains when the lookup returns),
  and `scripts/bastion-jump-log-read.sh` reads the delay as `not-flowing`, never as clean. The heartbeat stays
  independent of the lookup, as ruled. The jump log reads its token and URL from `/etc/soleur/bastion-kernel-marker.env`:
  renaming or removing the kernel marker's env file breaks it.
- **Residuals.** Root on the bastion can stop the emitter and post lines that pass the grammar (the breach runbook
  reads the log as INCONCLUSIVE after the earliest possible compromise time). journald's per-unit rate limit can drop
  sshd lines; its `Suppressed N messages` notice is posted as `gap since=unknown` (which transport journald stamps on
  it is measured on the J-log boot rehearsal). Above 30 new connections a minute the nft log row drops lines, but
  every session also writes an unthrottled `accept`. A 2xx from the ingest is taken as delivered (the kernel
  marker's rule), though a 2xx has been seen with nothing stored (#7811): lines lost that way inside a window under
  two hours long are not detected by the reader. An in-place reboot can lose journald's unsynced tail; the reader
  treats every `start` in the window as a break. A line's `boot_id` is the boot that posted it. A line can be posted
  twice after an interruption between its 2xx and the cursor write; the reader counts exact copies once. A session
  opened before `--since` shows only its later `open` lines. Clock steps move `ts`; the reader places lines by `ts`.
- **Breach trigger.** The breach access-log runbook gained the jump-path / CI-key trigger and its three-outcome read
  (#13598).
- **The stored budget.** `bastion.test.sh` BUDGET, fixture inputs, 2026-12-07: raw 78,471 B, stored 31,528 B against
  the 32,768 B cap, 1,240 B of headroom (26,132 B before J-log); after the review fixes of #13671, stored 31,268 B,
  1,500 B of headroom; after the second review round (sshd by `_EXE`, SIGPIPE restored, the kernel-missed notice),
  stored 31,412 B, 1,356 B of headroom. The emitter ships without comments to fit; its
  contract lives in `bastion-jump-log.test.sh`'s header. The next bastion script must find bytes first.
- **Activation record (2026-12-17, #12867):** first booted by replace run `48140425384` (server `179612616`); that read, minutes after boot, was `not-flowing reason=tail-unproven rows=1`, as expected (comment 7528591360). Tail proof on the current host `181384015`, read by the CTO agent at 2026-12-17T23:01Z (ruling D2, recorded with PR #14359): `scripts/bastion-jump-log-read.sh --since '2026-12-17 20:00:00'` printed `SOLEUR_JUMP_LOG_VERDICT outcome=no-jump-use reason=none events=0 holes=0 gaps=0 refused=0 rows=6` (`no-jump-use`: the jump holder is web-1). Re-read 2026-12-18T01:06Z, same verdict with `rows=8` (#12867 comment 7826482317).

## Addendum — 2026-12-07 (#12867 jump PR, J-a)

**Status: accepted (2026-12-12, #12867 J-b2).** At J-a's merge the holder stayed web-1 with every gate below armed; J-b2 flips `local.jump_holder` to `"bastion"` with stacked drain PR J-c returning it to `"web-1"`. Plan:
`knowledge-base/project/plans/archive/20261209-175649-2026-12-07-feat-jump-holder-role-map-and-generator-j-a-plan.md` (rulings T1-T9 and R1-R12,
Ruled by CTO agent, 2026-12-07, in its decision-challenges file). Acts are in `bastion-host.md`, "The jump holder".

- **The split.** The jump PR is four PRs: J-log (#13671), J-a, J-b (the flip, and the ADR-220 D1a/D4 and ADR-114 I2
  edits, T6), J-c. J-a amends only this ADR. It moves no caller onto the bastion and adds no CI SSH destination, so the
  2026-12-07 "No re-read" clause covers it: `jump_holder` stays web-1, `tunnel_connector_holders` does not exist yet, and
  no bastion user_data input changes.
- **Role map (F1, R12).** `var.jump_holder` (default `"web-1"`) replaces the `jump` field of `var.web_hosts`, as the
  2026-12-01 "Roles" bullet ruled. `local.jump_role_private_ips` in `tunnel.tf` maps every web host plus `bastion` to an
  address; `bastion` resolves to the literal `local.bastion_private_ip`, so the per-merge `-target` set gains no bastion
  resource. The `ssh.` ingress renders `ssh://10.0.1.10:22`, as before. A precondition on the tunnel config refuses any
  value other than the committed default, so the holder moves only by a merged edit, never by a `TF_VAR_` override.
  `scripts/lib/jump-holder.sh` reads the same default for every non-Terraform reader.
- **The generator (F3, F4, R1, R8).** `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh` is the bridge's only
  ssh_config writer. One holder table maps a holder to its jump login, alias, algorithm and pin. It emits `Host jump` and
  one `ProxyJump jump` block per other target, each with its own login and pin. The holder's own name and address are
  aliases of `Host jump`, so the holder is never a hop to itself. Bash callers get `ssh -F <config>`, with no NAT. In
  Terraform mode, when the holder is a web host, the bridge NATs that holder's public IP to the jump listener and each
  non-holder web host's public IP to a `-L` forward through `jump`; when the holder is `bastion`, Terraform dials no
  bastion public IP and every web host's public IP (both web-1 and web-2) is NATted to a `-L` forward through `jump`
  (corrected 2026-12-12, #12867 J-b2 / CTO triage on #13764). git-data's key and pin are bridge inputs, so one file serves `WEB_HOST_SSH` and
  `GIT_DATA_SSH`. A dropped forward fails loud and is not respawned (R5). `teardown.sh` undoes the bridge on every exit.
- **The pin (F5, T2, R10, R11).** `apps/web-platform/infra/bastion-ssh-host-key.pub` pins the Terraform host key, written
  by `scripts/capture-bastion-host-key.sh` after a three-way fingerprint match. A precondition on `hcloud_server.bastion`
  requires the pin to equal the key. Until the capture it is red on every plan that includes the bastion, which is the
  hold: J-a does not merge before the capture. The replace route refuses any plan that deletes or creates
  `tls_private_key.bastion_host_ssh`, at the gate and again at TOCTOU, recovery included.
- **DR-1 and C2 (T1, R4).** `tests/scripts/lib/jump-holder-gate.sh` gives one verdict from the committed holder and a live
  read of the `ssh.` ingress; a failed read is never `clear`. A bastion replace refuses unless it is `clear` (recovery
  exempt). `ci_key_rotation_gate` runs on the saved plan before every apply of this root and refuses a plan that deletes
  or creates `tls_private_key.ci_ssh` unless it is `clear`, because the bastion bakes the CI key as `soleur-jump`'s and
  is never re-rendered. A plan that does not touch the key passes with no live read. Rotation order: drain, rotate,
  replace, flip back.
- **The probe (F6, T7, R2).** `jump-dial-probe.yml` is dispatch-only, main-only and read-only. It checks the holder arm:
  `jump`, then each other target's banner and pinned host key, with no identity offered to a target. Each dispatch needs
  the owner's typed go. It does not call J-log's reader (T7). The bastion rehearsal arm, its generator hosts, a
  `github -> bastion` C4 edge and a new ledger row move to J-b (R2), because that arm adds a CI SSH destination.
- **Sequencing.** J-log and J-a both edit this ADR, `bastion.tf`, `model.c4`, the ledger and
  `terraform-target-parity.test.ts`. Whichever merges second rebases and re-runs those checks.

### Amendment — 2026-12-08 (#12867 J-a review)

The bullets above stand as ruled on 2026-12-07. The review's CTO rulings (2026-12-08, D1-D4, in the J-a spec's
`cto-review-rulings-2026-12-08.md`) change four of them:

- **Role map (D2, supersedes "Role map (F1, R12)").** The holder is `local.jump_holder = "web-1"` in `tunnel.tf`, not a
  variable, so there is no `TF_VAR_` channel to close: the R12 precondition, its locals and the override tftests are
  gone, and `required_version` stays `>= 1.7`. A value that is not a role-map key fails the plan at the map index.
  `scripts/lib/jump-holder.sh` lexes that one line.
- **The generator (D4, amends "The generator").** The holder set is every web row of the target table (a forward port)
  plus one `bastion` row, so a flip to web-2 needs no table edit; git-data and any unlisted name refuse as
  `holder_unknown`. In Terraform mode the bridge also logs in with the CI key to each forwarded web host before any NAT
  (restoring #9534's end-to-end probe), and every hop keeps alive 30 s x 6.
- **The pin (D1, amends "The pin").** The replace route admits `tls_private_key.bastion_host_ssh` only as exactly
  no-op, in the replace gate's per-address table. The separate host-key refusal and its TOCTOU re-call are gone; DR-1
  is still re-checked at TOCTOU.
- **DR-1 and C2 (amends "DR-1 and C2").** The verdict compares the live `ssh.` service with the committed holder's
  address: any other service is `live-unexpected`, never `clear`, and every verdict but `clear` names its cause on
  stderr. C2 is called at every apply site (D3, upheld), reads a zero-change plan (no `resource_changes`) as a pass, and
  its ABORT is a `::error::` line with the verdict's remedy. C2 also refuses a plan that deletes `hcloud_server.bastion`
  unless `clear`, since `user_data` is ForceNew and the DR-1 sweep sees only a literal `-replace`; a create alone passes.

### Addendum: 2026-12-09, J-a fix round 2 (#12867)

This amends the 2026-12-08 entries "The generator" and "DR-1 and C2" above. Those entries are left as written.

- **The login before NAT** also covers a web holder at `Host jump`. It runs whether or not there is a forwarded target.
  The bastion holder is never logged in to, because `soleur-jump` has no shell.
- **C2's scope.**
  - C2 refuses, unless `clear`, a plan that deletes or forgets any part of the bastion. That means any
    `hcloud_*.bastion` resource or any address in `tests/scripts/lib/bastion-resources.txt`, matched on `.address` or
    `.previous_address`. It also refuses a plan that deletes, creates or forgets the CI key.
  - Its input contract is `format_version` plus a list `resource_changes`, or no `resource_changes` together with
    `planned_values`. A `terraform show -json` of state is refused.
  - "C2 is called at every apply site" means every workflow apply that the sweep in
    `tests/scripts/test-jump-holder-gate.sh` reads. The applies in `scripts/inngest-key-rotate.sh` and
    `scripts/key-rotate.sh` are a second guard surface: their exact-table gates (`kr_gate`, `kk_gate`) admit no change
    to the key or the bastion.
- **The sweep's contract.** A gate call blocks only in one of three whole-line shapes: `<gate> <arg> || exit 1`, a
  multi-line `if ! <gate> <arg>; then` that has only `echo` lines before `exit 1` and `fi`, or the same `if !` form on
  one line. Every other spelling is read as not blocking.

### Addendum: 2026-12-09, J-a fix round 4 (#12867)

This amends the fix-round-2 entries "C2's scope" and "The sweep's contract" above. Those entries are left as written.

- **C2 grades the saved plan, and the apply is bound to it.** `ci_key_rotation_gate <saved-plan>` takes the saved plan
  (`tfplan`) and refuses its JSON as an argument. It runs `terraform show -json` on the plan itself and takes the plan's
  sha256 before and after the show; a difference is refused. On a pass it records that sha256 for the plan's path.
  `ci_key_rotation_bound <saved-plan>`, the code line immediately before each apply's logical line and in the same step,
  refuses unless that record exists and equals the file's current sha256. The call shapes, where the record lives, every
  ABORT word, and which applies are guarded by other gates instead, are stated once, in the header of
  `tests/scripts/lib/jump-holder-gate.sh`. Acts: `bastion-host.md`, "CI-key rotation (C2)".
- **The key set is wider.** A plan touches the key when it deletes, creates or forgets `tls_private_key.ci_ssh` (as
  before) or `terraform_data.root_authorized_keys` (replaced exactly when the key changes), or does anything but no-op or
  read to `doppler_secret.deploy_ssh_private_key` (an update means the stored key changed). Each is matched on `.address`
  or `.previous_address`, with any index, as before. The bastion family is unchanged.
- **Why run time.** The round-3 review seats found many ways to make the static sweep grade one plan JSON while another
  plan was applied: a second `show` onto the same JSON, `&>`, a write by `curl`, `tar` or `gh run download`, a write
  command behind a prefix. Binding the graded bytes to the applied file at run time closes that whole family. The sweep
  therefore no longer models JSON paths or file writes. It checks that every apply site has the gate and, on the line
  before the apply, the bound.
- **The sweep's class rulings.** (1) An apply step is exempt from a gate step that can be skipped only when its `if:`
  requires the gate step's success as an exact top-level `&&` term. (2) In an `if:`, any status function other than a
  leading `success() &&` lets the step run after a failure, so a failed gate does not stop it. (3) Quoted apply text is
  code, unless the line is a pure `echo`, `printf` or assignment message; a heredoc body likewise, unless the heredoc is
  opened by `cat`. (4) An apply whose working directory the sweep cannot settle is a site. (5) A step with a non-bash
  `shell:` that mentions terraform is a violation.
- **The sweep's class rulings (amended fix round 5).** The rulings above stand as written for round 4; round 5 changes
  three. (2) Status functions are matched case-insensitively, as the runner matches them (`Always()` is `always()`), in
  ruling 2 and DR-1 (ruling 1 matches no status function). (4) is reversed: every apply is a site unless its directory is a committed
  terraform root other than `apps/web-platform/infra`, named on an explicit list in the sweep (derived from the tree:
  every directory whose `*.tf` declares a backend; a test row recomputes it and fails on drift), and that directory is
  certain. A step that sets `CDPATH`, makes a symbolic link, or copies a directory (`cp -r`/`-a`, `rsync`) makes it
  uncertain, since each gives this root a second name. That check is per step and on literal spellings: a second name
  made in an earlier step, or spelled otherwise, is residual R3 in the sweep header (#13764). (6) is new: each command is read after shell quote removal
  (`terraform "apply"`, `ap""ply`, `\apply`, `"terraform" apply`); an apply seen only after quote removal is a
  violation, and a command naming terraform that cannot be split into words is an unreadable apply. The full text is
  in the sweep's header in `tests/scripts/test-jump-holder-gate.sh`.

## Addendum — 2026-12-07 (#12867 connector PR)

**Status: live (2026-12-17, #12867 comment 7821190344; see the Activation record below; was: adopting until C-b's activation replace passes its after-read).** The connector PR is two PRs. C-a adds
`var.tunnel_connector_holders` (default `["web-2"]`), the census model, the replace guard and the bastion's connector
code, rendered off: the bastion's off render is byte-identical, so C-a needs no replace and takes the "No re-read"
clause. C-b flips the holders to `["web-2", "bastion"]`; nothing changes live until the bastion replace that follows it.
Plan: `knowledge-base/project/plans/archive/20261210-221015-2026-12-07-feat-bastion-tunnel-connector-registry-dialer-pr-plan.md` (rulings F1-F17,
R1-R14, Ruled by CTO agent, 2026-12-07; F15 re-ruled 2026-12-09; the #13894 review's rulings A-H and R10, Ruled by CTO
agent, 2026-12-10). Acts are in `bastion-host.md`, "The tunnel connector".

**C-b flip note (2026-12-16, #12867):** C-b flips `var.tunnel_connector_holders` to `["web-2", "bastion"]`, updates
`tunnel-connector-holders.lock` to `2`, adds `shutdown_before_deletion = true` on `hcloud_server.bastion` (#13894 CTO
ruling G), and sets `Environment=TUNNEL_POST_QUANTUM=true` on `soleur-cloudflared.service` (binding CTO ruling
2026-12-16, matching `web-2` #13770 so `connector_census` keeps `pqc_verdict=pq_strict` with `pq_connectors=2`). Status
remains **adopting** until C-b's activation replace passes its after-read (census `ok 2` + `pq_strict`, `bastion-identity`
`connector_id`, heartbeat `up`, and 10x sequential dials each of `ssh.`, `registry.`, and `deploy.`), when a follow-up
docs PR flips this addendum to live/accepted.

**Activation record (2026-12-17, #12867 comment 7821190344):** the after-read passed. Replace run `50142777254` at `17e35e35a1` replaced server `181097155` with `181384015` (10.0.1.70, host key unchanged); the identity project holds `connector_id=a9366575-0891-4b21-9270-7b3601c914ac` for that server. Census run `50144948389`: `verdict=ok count=2 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_strict pq_connectors=2 non_pq_connectors=0 unreadable_pq_connectors=0`, live client ids `a9366575…` (the bastion's) and `d2f0c18b…` (web-2's). Heartbeat `soleur-bastion-prd` `paused=false status=up`. Dials on `main`, ten sequential runs each, all `success`: `ssh.` by `jump-dial-probe.yml` (`50146293811` to `50148104582`), `registry.` by `registry-zot-inventory.yml` (`50148272455` to `50156515877`), `deploy.` by `canary-status.yml` (`50157546363` to `50159161857`). The jump holder is `web-1` (`local.jump_holder` in `tunnel.tf`, returned by the J-c standby drain #14272 for this replace, DR-1) until J-d's R10 re-flip to `"bastion"`.

This addendum amends five things in the text above:

- **Identity, not origin address.** The 2026-12-07 amendment's "Connector PR" bullet (in the 2026-12-01 addendum)
  matched each connection's `origin_ip` to a holder's public IPv4. Cloudflare returns `origin_ip` null, so that check
  cannot be asserted. The bastion instead reads its connector id from cloudflared's `/diag/tunnel` and sends it as
  Sentry stage `tunnel_connector connector_id=<id>`, on every cloudflared start and once a day. It is matched against
  the connections API's `conns[].client_id`. The web host's connector is identified by elimination.
- **Where the two-connector read happens.** It moves from "at its merge" to the after-read that follows C-b's activation
  replace: census `ok 2` with the bastion's sent id among the live ids, `paused=false status=up`, and dials of
  `deploy.`, `ssh.` and `registry.`, 10 runs each.
- **The jump account's `from=`.** While the bastion is a holder, the key `from=` gains 10.0.1.70, because a dial through
  the bastion's own connector reaches sshd over loopback with that source. The nft input row is unchanged.
- **Decision wording.** "Through the bastion's connector" (Decision, deploys and Inngest) reads "through the tunnel's
  connectors": one tunnel has no traffic steering, so a request reaches whichever holder's connector Cloudflare picks.
- **Replace gating.** The last two sentences of the 2026-12-07 amendment's "Connector PR" bullet ("After it merges, a
  bastion replace and a replace of the other connector's holder start only when that read shows both connectors active.
  A bastion recovery is exempt.") are replaced by the rule "No replace takes the last connector" below. The old rule
  would forbid re-birthing a bastion whose connector is dead.

Field note: the `tunnel_connector` role field named in "Roles are fields" and in "Derived inputs and their owner" does
not exist. The holders are `var.tunnel_connector_holders`, a set, and the one-holder validation on it reads "exactly one
`var.web_hosts` key plus an optional `bastion`".

Rules that hold from C-a on:

- **Sole path.** Holders are exactly one `var.web_hosts` key plus an optional `bastion`; the bastion is never the only
  connector. The bastion is never the only committed holder; it can be the only live connector while the web host's is
  down. A variable validation checks the shape; preconditions on the tunnel config and the bastion check membership.
- **Holder-free origins.** The bastion connector's output rows come from `local.bastion_connector_origins`, which never
  reads the jump holder, so a jump move never changes the bastion's rows. While the bastion is a connector holder, the
  jump holder must be web-1 or the bastion (a precondition on both the tunnel config and the bastion, not a validation:
  Terraform 1.10.5 skips a validation under a `-target` that does not reach it). `bastion-origins-holder-swap.test.sh`
  proves it with the holder rewritten in a sandbox.
- **No replace takes the last connector.** A guard in `tests/scripts/lib/bastion-host-replace-gate.sh`, called by the
  bastion replace route and the web-host replace job, refuses a replace whose target holds the sole live connector.
  Zero live passes; an unreadable census or Sentry read refuses; recovery is exempt. The same library's plan guard runs
  on the saved plan before every CI apply in the web-platform root, and refuses a plan deleting two or more holder
  candidates while any connector is live. The bastion's id goes to an infra-only Sentry project, `bastion-identity`.
  Not covered: an operator-local apply (#13914). (The boot-verify and cancel poweroff path is covered by #13915.)
- **A new plan dependency.** `hcloud_server.bastion` references the tunnel's token, so a `-target` plan of the bastion
  now pulls in the Cloudflare tunnel even with the connector off. A Cloudflare API failure fails a bastion birth or
  replace plan; it fails safe.
- **Census against the holders.** The census verdict is `ok` only when the live count equals the committed holders count
  (`tunnel-connector-holders.lock`); `under_expected` pages.
- **The drain is a revert.** There is no watchdog. Reversal is a revert of C-b plus a bastion replace.
- **Step 7 (#12871).** Before web-1 is removed, both the `deploy.` origin and the jump drain target must move off it.

### Addendum: 2026-12-10, J-b1 (#12867)

J-b1 adds one owner-dispatched dial and changes no status above: `jump-dial-probe.yml` `arm=via-web-2` writes a second
config with `write-ssh-config.sh --rehearsal-via web-2` and logs in to the bastion as `soleur-jump` through web-1 and
web-2 (its one admitted source), refusing unless `local.jump_holder` is web-1, so the bastion hop is proven before J-b2
makes it CI's jump; the reasons it reports and their next acts are in `bastion-host.md`.

### Addendum: 2026-12-12, J-b2 (#12867)

J-b2 flips `local.jump_holder` in `apps/web-platform/infra/tunnel.tf` from `"web-1"` to `"bastion"` (repointing the
`ssh.` tunnel ingress to `ssh://10.0.1.70:22`), discharging both the "Jump PR" move and the "CI dial change" move
(#14009) and moving the J-a addendum above to `accepted`. All architecture records (ADR-220, ADR-114, C4, encryption
posture ledger, breach runbook) are worded against `local.jump_holder` (`web-1` or `bastion`) so the stacked drain PR
J-c stays minimal (R3).

- **Rehearsal evidence (R6).** `knowledge-base/engineering/operations/jump-flip-evidence.md` carries the verbatim
  `JB_ARM_RUN` record for `jump-dial-probe.yml` `arm=via-web-2` run `48910818094` (`verdict=PASS`, `hops=3 targets=3 ok=3`).
- **Drain-PR keeper (R13).** Under the 2026-12-07 amendment ("At every later merge or dispatch while `jump_holder` is the
  bastion, the drain PR is rebased on `main` with green checks"), `.github/workflows/jump-drain-keeper.yml` runs on
  every push to `main` (and `workflow_dispatch` on `main`): inert unless `local.jump_holder == "bastion"`, cleanly
  defers on the initial flip push (`HEAD~1 != bastion`, awaiting the R3 `rebase --onto` rebuild), and otherwise checks
  that the single same-repo J-c/J-e drain PR is open and non-draft on `main`, its diff sets `web-1`, and its checks
  have no failures, then runs `gh pr update-branch` with a scoped `soleur-infra` App token (`contents:write`,
  `pull_requests:write`, revoked on exit) so PR checks trigger, and opens or updates one deduplicated `action-required`
  issue on conflict, empty diff, or red checks. **Crons and dispatches do not move `main`, so the last keeper run covers
  them** (any post-update check regression surfaces on the next push to `main`, via manual `workflow_dispatch`, and
  before any `#12867` merge or F7 dispatch via `--act later-act` `it_jc_green`).
- **Guard 2, R11, R12.** `terraform-target-parity.test.ts` pins that `cloudflare_zero_trust_tunnel_cloudflared_config.web`'s
  dependency closure reaches no bastion resource and that the non-SSH plan/apply steps precede and are ungated by the
  SSH bridge (R5). `bastion.test.sh` enforces the R11/U7 birth-input freeze (`jump_holder_committed`) while
  `local.jump_holder == "bastion"`, pinning both `bastion-jump-inputs.lock`'s sha256 and `tls_private_key.ci_ssh`'s
  block sha256 in `ci-ssh-key.tf` (inert while web-1 holds the jump). The narrow J-c dispatch route (R12) is tracked
  in #14046.
- **Bastion `PerSourcePenalties` at OpenSSH ≥ 9.8 (exemption due, not set yet; updated 2026-12-30, #15037).** The
  bastion runs Ubuntu 26.04, whose OpenSSH is past 9.8, so penalties are on by default. Every CI SSH session reaches its
  `sshd` from a tunnel connector: `10.0.1.11` (web-2) or `10.0.1.70` (the bastion's own). By the upstream 10.2 defaults
  an unauthenticated dial costs 1 s and a failed login 5 s, and a source is refused only above 15 s accumulated: about
  four failed logins within a few seconds, for usually 16 to 20 s. A healthy bridge makes up to three unauthenticated
  dials (a probe one more), and its up-check (6 attempts, 10 s apart) outlasts a typical block, so J-g did not wait for the fix.
  `PerSourcePenaltyExemptList 10.0.1.11,10.0.1.70` is a `user_data` edit and ships with the next bastion replace (#13918).

J-c (#12867, #14049) returned the jump to web-1 for the G1b (#10582) CI SSH key rotation and bastion rebake (`179612616 -> 181097155`, run `49772673436`); after `jump-dial-probe` (`arm=via-web-2`, run `49775339362`) passed on the rebaked bastion with the rotated key, this flip returns `local.jump_holder` to `"bastion"`. (Superseded 2026-12-17: the J-c standby drain #14272 returned the holder to `web-1` for C-b's activation replace, DR-1; it stays `web-1` until J-d's R10 re-flip. See the connector addendum's Activation record.) J-d (#12867) is that re-flip: after `jump-dial-probe` (`arm=via-web-2`, run `50300875269`) passed `verdict=PASS hops=3 targets=3 ok=3` on bastion `181384015` (the C-b activation replace), and passed again (run `51304443196`, 2026-12-23) after the git-data host replace rotated git-data's SSH host key, it returns `local.jump_holder` to `"bastion"`. The standby drain J-e (#14398) returns it to `web-1` when the stop and reverse rule calls for it (`bastion-host.md`, "Returning the jump to web-1"); R13 only keeps that PR open, current and green. J-e is rebuilt onto `main` right after J-d's squash: before that, merging it changes nothing, because its merge base already names `web-1`. (Superseded 2026-12-26: #14398 merged and returned the holder to `web-1`.) J-g (#15037) flips it to `"bastion"` again after git-data was replaced on 2026-12-28 (server `183366490`, run `52291568960`) and the bastion and web-2 on 2026-12-30 (servers `183797635`, run `52758581395`, and `183816771`, run `52779657364`): `jump-dial-probe` (`arm=via-web-2`, run `52822221343`) passed `verdict=PASS hops=3 targets=3 ok=3` on 2026-12-30. Its standby drain is #15039, on the branch `feat-12867-jump-e-drain`.

### Addendum: 2026-12-13, CI key custody move (#12867 step 3, #13786)

The CI SSH key leaves the main root, whose state Tier A can read (ADR-320 decision 3). A new root,
`apps/web-platform/infra/ci-ssh-key-root/`, holds the key (`tls_private_key.ci_ssh`), a narrow Doppler project
(`soleur-ci-ssh`, config `prd`) that receives the private key and the Access token pair, and its own Access service
token. That token gets a zone-scoped, non-identity policy at precedence 2 on the existing `ssh.` application. State sits
in `soleur-terraform-state-privileged` and is read by the `GIT_DATA_ROOT_STATE_*` pair, which now guards two roots.
`apply-ci-ssh-key-root.yml` is dispatch-only behind `web-platform-infra-apply`. It refuses any plan except creates and
no-ops, and it runs the rotation gate (`ci_key_rotation_gate`) before the apply.

- **Order, inside the web-1 window.** The steps run after #14049 merges and before J-d, and each merge needs its own typed go:
  - M1 adds the root and its workflow (no caller changes).
  - M2 accepts the new public key on web-1 and web-2 and mints the narrow project's read token.
  - M3 cuts every caller over to the narrow project.
  - M4 rebuilds the bastion with only the new key, deletes the three old keys from `prd_terraform`, and destroys the old `ci_ssh` Access token and its precedence-1 policy. Until then the main root's ssh. application carries `prevent_destroy` (a replace would delete the new root's policy with it), and the new root's plan compares its committed application id with the live application (CTO V1, 2026-12-13); M4 moves the application into the new root or keeps that guard. (Superseded 2026-12-18: the 2026-12-15 addendum below retires M4 with Track B; Track A G1b (#14232, run 49772673436) rebuilt the bastion with only the new key, Track B teardown run 49782295370 read deleted=8 remaining=0, and prevent_destroy stays on the ssh. application in tunnel.tf.)
  - The J-d plan is gated on M4 (CTO E5). (Superseded 2026-12-18: M4 belonged to the Track B custody suite that the 2026-12-15 addendum below retires, and its job, rebuilding the bastion with only the new key, was discharged by Track A G1b (#14232, rebake run `49772673436`). J-d is the R10 re-flip of `local.jump_holder` to `"bastion"`; from J-d on, the R11 birth-input freeze in `bastion.test.sh` (active while `jump_holder == "bastion"`) guards the birth inputs. Ruled by CTO agent, 2026-12-17.)
- **Endpoint.** The root's backend names the Soleur account's R2 host: the same host, privileged bucket and
  `GIT_DATA_ROOT_STATE_AWS_*` pair as `git-data-root-key` after #13199 P3 (#14068, runbook step 11). CTO ruling
  2026-12-14, superseding the 2026-12-13 ruling that made the root a member of `r2-legacy-endpoint-shrink.test.ts`:
  the legacy pair was revoked at step 8, so a legacy host cannot be reached. The root is not in that test's lists and
  `CAPS.roots` stays 10. `ci-ssh-key-root.test.sh` pins the host equal to `git-data-root-key`'s.
- **F3 residual.** The Tier-A `cf_api_token` can still create Access service tokens until #9294 moves it, so the move
  narrows who can read the CI key, not who can mint an Access credential.

### Addendum: 2026-12-15, Track B decommission PR A (#12867 step 3, #13786, #10582)

Binding CTO consolidation onto Track A (G1b `#10582`, PRs `#14163` and `#14194`, moving the CI SSH key and Access
service token trio into `soleur-ssh-bridge/prd`) supersedes Track B (`apps/web-platform/infra/ci-ssh-key-root/` and
`soleur-ci-ssh/prd`) and the 2026-12-13 addendum's create/no-op-only rule and M2–M4 sequence. Because run `49519295434`
(2026-12-15T10:30:47Z) already provisioned all 8 resources live, Track B retires in two PRs inside the web-1 window:

- **PR A (teardown enablement, CTO rulings T1–T7):** Removes `lifecycle { prevent_destroy = true }` on the 7 guarded
  resources in `apps/web-platform/infra/ci-ssh-key-root/` while retaining `prevent_destroy = true` on
  `cloudflare_zero_trust_access_application.ssh` in `apps/web-platform/infra/tunnel.tf` (CTO V1). Mode-switches the
  existing `apply` job of `.github/workflows/apply-ci-ssh-key-root.yml` via the single `confirm` input
  (`APPLY-CI-SSH-KEY-ROOT` -> `mode=apply`, `TEARDOWN-CI-SSH-KEY-ROOT` -> `mode=teardown` on `$GITHUB_OUTPUT`), adds
  `teardown-preconditions` failing closed unless `soleur-ci-ssh/prd` has 0 Doppler service tokens (live `bc_curl`
  HTTPS GET with `DOPPLER_TOKEN_TF`, rejecting stand-in, non-200 including 404, pagination, and malformed JSON) and
  `HEAD` has 0 callers referencing `soleur-ci-ssh` outside the five allowed self/test/KB paths, gates `-destroy` on
  `teardown-preconditions` `ok=true`, keeps the mode-aware allowlist (`["delete"]`/`["no-op"]` with at least one delete
  across the exact 8 declared addresses), C2 gate (`ci_key_rotation_gate`), and `Terraform apply` strictly unconditional,
  and adds `verify-teardown` emitting `SOLEUR_CI_SSH_KEY_ROOT_TEARDOWN` only on a verified 0-resource state.
- **PR B (code & guard removal, completed 2026-12-16 after live teardown run `49782295370` verified `deleted=8 remaining=0`, `soleur-ci-ssh` absent, `ssh.soleur.ai` back to precedence 1 only, and Case C R2 state object `web-platform/ci-ssh-key-root/terraform.tfstate` deleted and verified `HTTP 404` while `git-data-root-key/terraform.tfstate` remained `HTTP 200`):** Deletes `apps/web-platform/infra/ci-ssh-key-root/`,
  `.github/workflows/apply-ci-ssh-key-root.yml`, `apps/web-platform/infra/ci-ssh-key-root.test.sh`, and remaining registry
  rows, and closes `#13786` and `#14105`. `prevent_destroy = true` on `cloudflare_zero_trust_access_application.ssh` in `tunnel.tf`
  stays.

## Addendum — 2026-12-27 (#12868, step 4) — the private load balancer is dropped; per-host hostnames stay

The CTO agent ruled on 2026-12-27 that the private Hetzner load balancer should not be built, and the owner
decided the same day to drop it. The rest of the "Deploys and Inngest" bullet stands: one `deploy-<key>.`
hostname per web host. The tunnel has two connectors, on web-2 and the bastion, and either may answer for any
hostname, so both must reach every web host.

- **Why.** ADR-100's amendment of 2026-11-13 (#10538) had already superseded the private VIP: `--sdk-url` is
  the public `https://app.soleur.ai/api/inngest`. That URL is the registration poll only. Step calls follow
  the serve origin (`serveOrigin`) through the Cloudflare load balancer, so a private one would carry almost no traffic.
- **Cost.** Hetzner listed its smallest load balancer (LB11) at EUR 7.49 per month excluding VAT on 2026-12-27,
  above the EUR 5-6 approved on 2026-11-10. Nothing was bought, so there is no expense row.
- **"No Inngest path names web-1" moves to step 7 (#12871).** The pinned step execution
  (`server/inngest/exec-placement.ts`) follows the ADR-119 workspaces volume, and the Inngest operations hooks
  behind `deploy.` act on web-1's own units. The census lists each path.
- **Order against step 3 (#12867).** The bastion must admit every web host's `:9443` before a per-host ingress
  rule may name it, and that list is baked into its `user_data`. That change and its replace go before the last
  move of `local.jump_holder` to `bastion`, while web-1 holds the jump, which saves one drain and re-flip.
- **`deploy.` stays on web-1 until step 7.** Config push and the Inngest operations hooks use it.
- **What would reopen the load balancer.** A measured Inngest step outage caused by the Cloudflare path.

The plan is `knowledge-base/project/plans/archive/20261227-125544-2026-12-27-infra-per-host-deploy-hostnames-plan.md`.

## Addendum — 2026-12-28 (#13918) — a bastion replace with no sent id needs proof

Ruled by CTO agent, 2026-12-28. This amends "No replace takes the last connector" in the 2026-12-07 connector addendum. It is
live at merge. The mechanics are in the F8 header of `tests/scripts/lib/bastion-host-replace-gate.sh`.

- **No id is no evidence.** Until now, with two committed holders, one live connector and no bastion id, a bastion replace
  passed: the bastion was taken to run no connector. Lost sends look the same. It now passes only when Hetzner reports the
  bastion server off, or when the live connector started before that server was created.
- **An off server runs no connector.** A bastion replace then passes even when a census entry has no `conns` array. A failed
  census read still refuses.
- **Connectors are counted by distinct id.** One connector listed twice is one. An entry without a `conns` array, or two live
  entries that do not show two readable ids, leave the census unreadable unless two other connectors are live.
- **A cut connector is not live.** Cloudflare lists it for several minutes with `is_pending_reconnect`. When every listed
  connector is marked so, the replace refuses: that is not zero connectors.
- **A known id needs a margin.** A live connector that is not the bastion's sent id passes only when it started more than
  120 s before that send. The sent time is Sentry's receipt time, so a send still in flight across a restart arrives late.
- **The window is 72 h**, was 48 h. The id is sent daily, up to an hour late, so one lost send leaves it at most 49 h old. Two
  in a row leave it up to 73 h old, so it can read as none for up to an hour before the next send; three in a row do not fit.
- **Rejected: a plain refusal whenever there is no id.** A bastion whose sends are broken could then never be replaced, and
  the replace is what repairs it. The two proofs leave a way out that a reader can check.
- **Accepted residuals.** A dead connector counts as live only while Cloudflare lists it without `is_pending_reconnect` (an
  earlier bastion's included), and then as another host's when its id is not the sent one. A connector that stops between the
  guard's reads and the apply is not seen.
  `run_at` and the server's creation time are compared without a margin, and a sender that waits above about 100 s outlasts
  the 120 s. The hand power-off runs outside the guard, on written proofs, the owner's go and a deploy dial. With one
  committed holder, a bastion replace with no id still passes unproven, so the drain has a precondition: just before that
  replace, the census lists two distinct live ids, one of them the bastion's latest sent id (`bastion-host.md`, "The drain").
- **Accepted false refusals.** web-2's connector restarted after the bastion was created, and the bastion has no id in 72 h.
  The runbook's power-off opens it when the live id was seen beside the bastion's 24 h apart; otherwise only by an
  owner-accepted trial, judged by a deploy dial with the power-on approved beforehand. Also: a web host replace refuses on
  an entry without conns even when the one readable live connector is the bastion's. And: a listed entry without one readable
  id (`?` in the guard's `run_at` line) may be the live connector listed again, so its start reads `unread` and a bastion
  replace refuses although the start it did read was early enough.

No C4 change: the guard already read Cloudflare, Hetzner and Sentry.

## Addendum — 2026-12-29 (#14823) — conditional `api.cftunnel.com:443` bootstrap egress for `skuid cloudflared` (`TUN-11732`)

Upstream `cloudflare/cloudflared >= 2026.12.2` (`4ca60cac`, `TUN-11732`) makes `TUNNEL_POST_QUANTUM=true` unconditionally dial `GET https://api.cftunnel.com/v1/root-ca` and `POST https://api.cftunnel.com/v1/bootstrap` on TCP/443 before opening port `7844`, with no opt-out flag. CTO agent rulings T1–T5 (2026-12-29) established the bastion egress design and `2026.12.2` rollout posture:

- **Option A-baseline-rule (T1):** When `bastion_tunnel_connector = true`, `/etc/soleur/bastion-nftables.conf` statically declares `add set inet soleur_bastion soleur_egress_cf_bootstrap { type ipv4_addr; }` and `add rule inet soleur_bastion output meta skuid cloudflared ip daddr @soleur_egress_cf_bootstrap tcp dport 443 accept comment "soleur-egress: soleur-cloudflared.service"` strictly after the `169.254.169.254 drop` row, and `/etc/soleur/bastion-egress.env` writes `CF_BOOTSTRAP_HOST=api.cftunnel.com`. When `bastion_tunnel_connector = false`, none of those lines are rendered (preserving Guard 1 `CONN_ART` and zero `bastion.tf` edits). `bastion-egress.sh` remains free of connector tokens and `add rule` emissions for bootstrap; it validates `CF_BOOTSTRAP_HOST=api.cftunnel.com` strictly whole-line (comment-stripped, rejecting duplicates/whitespace/quotes/`export`/other hostnames before `nft`), resolves public IPv4 via its shared `resolve_v4()` helper, and appends `add element inet soleur_bastion soleur_egress_cf_bootstrap { ${cf_ips} }` to the atomic `nft -f` batch. `bastion-lint.py` enforces statement-prefix whitelisting, bans static `add element` / inline `elements =`, bans comment-stripped `add|insert|replace|create|delete|flush` smuggling in `bastion-egress.sh`, pins exact `BATCH+=` forms, and validates `@soleur_egress_cf_bootstrap` / `CF_BOOTSTRAP_HOST` parity on both renders.
- **Optional all-or-nothing `SKIP-CF:` semantics outside `ALLOW='...'` (T2):** `CF_BOOTSTRAP_HOST` is intentionally evaluated outside `ALLOW='...'` so `ALLOW` keeps exactly one optional row (`bastion-kernel-marker.service`). On runtime DNS empty, timeout, or any `bad_answer` (non-IPv4, `>255`, leading zero, private/loopback/link-local, RFC 6598, multicast, or reserved), `bastion-egress.sh` admits zero elements, logs `[bastion-egress] SKIP-CF: api.cftunnel.com` (distinct prefix preventing crosstalk with `kernel_marker_first_post`'s `^\[bastion-egress\] SKIP:` grep), loads mandatory sets, writes `/run/bastion-egress.ok`, and exits `0`. At boot, a `tunnel_connector_start` failure surfaces the last `SKIP-CF:` line into Sentry `web-platform` detail. On a 5-minute refresh during a transient `api.cftunnel.com` DNS outage, `soleur_egress_cf_bootstrap` empties until the next clean refresh; established `7844` tunnel connections are unaffected (`ct state established,related` + `7844` rules remain intact) and `soleur-cloudflared.service` (`Restart=on-failure`, `StartLimitIntervalSec=0`) self-heals automatically.
- **Accepted shared-CDN SNI residual (T3):** `api.cftunnel.com` resolves to shared Cloudflare Anycast VIPs (`104.18.0.109` / `104.18.1.109`, AS13335, TTL 300 s) that serve other Cloudflare-proxied domains by SNI. This residual is scoped exclusively to `meta skuid cloudflared` (`User=cloudflared`, `NoNewPrivileges=yes`, `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes`), which already holds `TUNNEL_TOKEN` and port `7844` and cannot access SSH host keys, jump logs, or `169.254.169.254`. Additional unrehearsed systemd directives for `soleur-cloudflared.service` are tracked in `#14931` rather than bundled without real-binary C1 rehearsal. (Discharged 2026-12-31 by #14931 addendum below.)
- **Rejected alternatives:** Static pinned IPs (`104.18.0.109` / `104.18.1.109`) break on unannounced VIP rotation; static `/13` CIDR (`104.16.0.0/13`) opens 524,288 IPs and still breaks on range moves; generic env-driven dynamic `add rule` synthesis widens nft rule-injection surface; mandatory DNS lookup turns a Cloudflare DNS blip into a fatal `egress_load` brick.
- **Measured `user_data` byte budgets (post-edit `bastion.test.sh` `BUDGET`, 2026-12-29):** Connector-ON stored (`base64gzip`) `~29,952 B` (±8 B ephemeral fixture-key gzip variance) vs `32,768 B` Hetzner cap (`~2,816 B` headroom); Connector-OFF raw `79,431 B`, stored (`base64gzip`) `31,980 B` vs `32,768 B` cap (`788 B` headroom).
- **Ordered live rollout (T4):** Merging `#14823` executes zero VM/cloud-init mutations; live rollout follows the `2026-12-01` owner-only replace rules and the `2026-12-07` connector addendum ("No replace takes the last connector") in `#14932` (`bastion-host-replace` FIRST verified via `scripts/tunnel-connector-census.sh` `count=2`, `version_verdict=versions_ok`, `pqc_verdict=pq_strict`, `client_version=2026.12.2`, then `web-host-replace` on `web-2` + SSH host-key pin re-capture PR). **Completed 2026-12-30:** `bastion-host-replace` run `52758581395` (`183056769` → `183797635`, connector `d1bc7363` `proven` on `2026.12.2`), followed by `web-2` LB drain `52777567321` + `web-host-replace` run `52779657364` (`183010383` → `183816771`, connector `8c801447` on `2026.12.2`), live census `census_verdict=ok 2`, `version_verdict=versions_ok 0 0`, `pqc_verdict=pq_strict 2 0 0`, and `web-2-ssh-host-key.pub` re-captured (`SHA256:VoGLRVDOLAH+XitbxdxD5pNBBbnRdAH+H+FFjlIUfXE`).

## Addendum — 2026-12-29 (#12868 step 4, PR 1) — the bastion's connector starts on `deploy.`'s host alone

Ruled by CTO agent, 2026-12-29 (the plan's start rule, and the two forks in the PR's `decision-challenges.md`). This amends the
2026-12-07 connector addendum. The code is live at merge; the running bastion follows it from its next replace.

- **Origins for every web host.** The bastion's connector may reach the `:9443` of every key in `var.web_hosts`, not web-1's
  alone, so a per-host `deploy-<key>.` rule can name any of them. The list still never reads the jump holder.
- **The start rule.** Before, every origin had to answer or the connector stayed off, so a web host being replaced could keep the
  bastion's connector off. Now it starts when every origin on the address of `deploy.`'s host answers (`DEPLOY_ORIGIN` and the
  same host's `:22`) and `DEPLOY_ORIGIN` verifies; an origin on another address may be down. An origin that answers with a wrong
  certificate still keeps it off. Only the `:9443` origins are verified over TLS; `ssh.` and `registry.` are dialled over TCP.
- **The boot records it once.** `tunnel_origin_probe` (info) when every origin answered, `tunnel_connector_degraded` (warning)
  when one was missing.
- **A Sentry rule pages on the five warning stages.** "bastion tunnel connector: start warning" emails `issue_owners` with
  `ActiveMembers`: the host reads READY either way, and the census, which pages a missing connector, does not name the cause.
- **The replace route proves the connector after READY.** With two or more committed holders, a green run also needs the probe
  record with `missing=none` and a connector id sent by the new server. A connector that is not proven makes the run red. It
  never powers the host off and files no issue: a connector on fewer origins still serves `deploy.`. The birth route does not
  run this check.
- **A web host replace asks one more question** when the bastion has no id in 72 h: did the current bastion server send the live
  id within 90 days? If it did, the live connector is the bastion's and the replace may pass; if not, it still refuses (V-4).
- **Messages that ordered a power-off now ask for its checks first (V-1 to V-3).** The bastion routes said "Power it off in the
  Hetzner console now" after a failed power-off. They now point to the checks in the runbook. The guard offers the power-off only
  when the entries it counts as live show a full id, because the power-off's check needs those ids (V-5). `page_full` is the
  exception: it offers it on the count of sends alone, and its text sends the reader to the runbook's check first.
- **Accepted residuals.**
  - The bastion does not probe again until its next replace (the probe runs once per server, not at a reboot). An origin that
    breaks later shows as failed requests to that host, not as an event of the bastion.
  - If only the bastion cannot reach the registry, `registry.` requests that land on it fail and can block a release. The
    replace guard counts connectors, not origins, so it would still pass a web-2 replace.
  - The boot events are on the public web-platform DSN. A forged probe record can hide a lost `tunnel_connector_degraded` from
    the route's check or change the origins its summary names, and a forged warning can page or turn a run red. Neither can prove a connector that does not run: its
    id comes from the infra-only identity project.

C4: the connector edge in `model.c4` names the origins and the start rule. No element or relation is new.

## Addendum — 2026-12-31 (#14931) — rehearsed 21-directive systemd service sandboxing for `soleur-cloudflared.service`

**Status:** adopting (code live at merge; live `soleur-bastion` adopts on its next scheduled `bastion-host-replace`).

Ruled by CTO agent, 2026-12-31 (T1–T4). Discharges the `2026-12-29` T3 deferral of additional systemd service sandboxing directives on `soleur-cloudflared.service`:

- **21 empirically verified directives on `soleur-cloudflared.service` (T1):** Added 17 directives alongside the existing 4 (`NoNewPrivileges=yes`, `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes`): `PrivateDevices=yes`, `ProtectKernelTunables=yes`, `ProtectKernelModules=yes`, `ProtectKernelLogs=yes`, `ProtectControlGroups=yes`, `ProtectClock=yes`, `RestrictNamespaces=yes`, `RestrictSUIDSGID=yes`, `RestrictRealtime=yes`, `LockPersonality=yes`, `MemoryDenyWriteExecute=yes`, `CapabilityBoundingSet=`, `SystemCallFilter=@system-service`, `SystemCallArchitectures=native`, `RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK`, `IPAddressDeny=169.254.169.254/32`, and `InaccessiblePaths=-/etc/ssh -/var/lib/cloud -/run/cloud-init`. `SystemCallErrorNumber=` is intentionally omitted so any future seccomp violation fails loud with `SIGSYS` (`Result=signal`, `ExecMainStatus=31`). All 21 directives passed real-binary rehearsal against pinned `cloudflared 2026.12.2` (Go `1.27.5`) and `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id` under Ubuntu 26.04 `systemd` PID 1 (`NoNewPrivs=1`, `CapBnd=0`, `CapEff=0`, `Seccomp=2`, `Uid=cloudflared`, `:20241/diag/tunnel` + `/metrics` HTTP 200, `api.cftunnel.com:443 GET /v1/root-ca`, `Type=notify` `AF_UNIX` `READY=1`, `ExecStartPost` exit 0 delivering fresh `connector_id` to Sentry with zero `TUNNEL_TOKEN` leakage, and negative fail-closed probes confirming `EACCES`/`ENOENT`, `EROFS`, `EAFNOSUPPORT`, `EPERM`, and `EPERM`/`EACCES`).
- **Standalone matrix-leg real-binary rehearsal suite (T2):** Added `apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` (auto-registered in `deploy-script-tests`, tabled in `suite-shard-legs.tsv` + `suite-durations.tsv`, registered in `apt-bounded.test.sh` `SPECS`, and promoted in `scripts/guard-vacuity-floor.test.sh` `PROMOTED_FILES`), keeping the zero-bypass `bastion-boot-rehearsal` recovery arm (`bastion-runcmd-rehearsal.test.sh` and `bastion-host-{create,replace}.yml`) decoupled from GitHub Releases.
- **Guard 5 companion/alias bypass closure, closed section/key allowlist, and `H1` (T3):** Extended `apps/web-platform/infra/bastion.test.sh` `tok_ok` and `unit_row` to pin all 21 directives plus exact single `ExecStart`, `ExecStartPost`, `EnvironmentFile`, and `Environment`, ban companion/alias bypass keys across `[Service]` and `[Unit]` (`JoinsNamespaceOf`), enforce a closed allowlist over sections (`[Unit]`/`[Service]`/`[Install]`) and directives (blocking `OpenFile=`, `StandardInput/Output/Error=file:`, `SetCredentialEncrypted=`, `[Install] Alias=`, and unknown sections), block manager-wide/generator/tmpfiles/per-boot overrides in `write_files`, and verify all 110 Guard 5 RED mutants against a neutered `true` validator (`H1`). `bastion-connector-id.service` stays explicitly out of scope.
- **Opportunistic live rollout (T4):** Zero live VM mutation on merge (`soleur-bastion` is in `OPERATOR_APPLIED_EXCLUSIONS`, zero `.tf` edits); live `soleur-bastion` adopts on the next scheduled owner-authorized `bastion-host-replace` (revisit trigger: if >60 days elapse without a scheduled replace, or if a `cloudflared` CVE raises urgency).
- **Accepted residuals (`:7844` edge path and `.deb` extraction):** (1) The offline container rehearsal exercises `api.cftunnel.com:443` bootstrap, `:20241` metrics/diag, `AF_NETLINK`, `Type=notify` `AF_UNIX`, and `ExecStartPost=-+`, not live external `:7844` QUIC/HTTP2 edge registration. Hetzner public IPv6 is disabled (`ipv6_enabled = false`) and nftables drops IPv6 wire egress, while kernel `AF_INET6` is not sysctl-disabled, so `:7844` dual-stack socket probes depend on Go/`quic-go` tolerating `EAFNOSUPPORT` under `RestrictAddressFamilies=AF_INET AF_UNIX AF_NETLINK` and falling back to `AF_INET`. (2) `bastion-cloudflared-sandbox-rehearsal.test.sh` extracts `./usr/bin/cloudflared` via `dpkg-deb --fsys-tarfile | tar` rather than `dpkg -i` to satisfy `apt-bounded.test.sh` `RAW_RE` (`dpkg -i` remains exercised on live boot by `bastion-connector.sh install`).
- **Measured `user_data` byte budgets (post-edit `bastion.test.sh` `BUDGET`, 2026-12-31):** Connector-ON stored (`base64gzip`) `~30,488 B` (±8 B ephemeral fixture-key gzip variance) vs `32,768 B` Hetzner cap (`~2,280 B` headroom); Connector-OFF raw `79,437 B`, stored (`base64gzip`) `31,968 B` vs `32,768 B` cap (`800 B` headroom, `0 B` delta).

No C4 change: `platform.infra.bastion` and its `soleur-cloudflared.service` references in `model.c4` are unchanged and `c4-count-parity.test.sh` stays green.

## Addendum — 2027-01-01 (#14331, F12) — connector-id events that contradict each other refuse the replace

Ruled by CTO agent, 2026-12-31 (F12) and 2027-01-01. Live at merge. The mechanics are in the F8 header of
`tests/scripts/lib/bastion-host-replace-gate.sh`.

- **The identity project's DSN is not secret.** No client bundle carries it, but the Tier-A Sentry tokens can read it. Whoever
  holds one can add an event, not remove one. So no single event is proof, and the guard compares them.
- **Four rules, one refusal (`IDENTITY CONTRADICTED`), at exactly one live connector.**
  1. Bastion replace: the bastion's latest sent id is not the live one, but this server sent the live id within 90 days.
  2. Web host replace: the live id was sent as the bastion's, but the same server sent another id more than 120 s after the
     live connector started. A bastion's connector never goes back to an old id.
  3. Either: the live id was sent as the bastion's, but that connector started before the current bastion server was created.
  4. Web host replace: the live id was sent as the bastion's, but Hetzner reports `soleur-bastion` off. An off server runs no
     connector, and no event can forge that.
- **The refusal names no host to replace.** web-2's connector may be the live one, and a web-2 replace could then pass through
  the residual below. One way out that no event can affect is a second live connector; the runbook lists the others.
- **This supersedes two sentences of the addendum of 2026-12-29 (#12868 step 4, PR 1)** that trust one event: "its id comes
  from the infra-only identity project" as proof that a connector runs, and "If it did, the live connector is the bastion's".
- **Accepted false refusals, added to the list of 2026-12-28.** A web host replace refuses when a start of the live connector or
  the bastion server's status or creation does not read, when an entry without one readable id may list that connector again, or
  while Cloudflare still lists the connector of a bastion that just went off. A bastion replace after a genuine bastion
  restart whose old id's send arrives last is refused under the wrong name, until the next daily send (within 25 h); then as
  `SOLE LIVE CONNECTOR`. A forger can make the guard refuse for up to 90
  days after each forged event, on either route. A contradicting event alone only delays a replace. A flood may do more: it may
  use up the project's quota or rate limit, and Sentry would then drop genuine sends, which is the precondition of both
  residuals below, and, while the holders lock reads 1, of the pass without an id (the quota and the limits were not read).
- **Accepted residuals, until 2027-03-13, owner `deruelle`.** This extends the list in the ruling of 2026-12-31. At exactly one
  live connector, and the guard's PASS line says that it rests on sent ids:
  - **Web host replace:** web-2's connector started after the current bastion server was created, Hetzner does not report
    `soleur-bastion` off, and Sentry holds no genuine id
    from that server sent more than 120 s after that start and within 90 days (web-2's connector restarted after the last genuine
    send, the sends were lost, or the bastion's connector never ran). One forged event then passes the replace.
  - **Bastion replace:** the live connector is the bastion's, but none of its sends of that id arrived within the last 90
    days. One forged event with another id then passes the replace.
  - **Either:** someone holds a token that can delete Sentry events.

No C4 change: no element or relation is new.
