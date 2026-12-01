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
  Inngest reaches the web hosts through a private Hetzner load balancer (ADR-100 Decision 1's "private
  VIP when active-active-N").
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
- The bastion (about €4–5 per month) and the private load balancer (about €5–6 per month) are new
  recurring costs. The owner approved both on 2026-11-10. They are recorded in the ledger in the PRs
  that create them.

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
  with a bounded window.
- **Step 3 is gated on #13113 (the heartbeat).** Giving the bastion a consumer is blocked until #13113
  ships its heartbeat. A bastion that something dials but that nothing monitors would fail silently, so the
  heartbeat comes before the first consumer, not after.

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
  before its first dialer lands.
- **Cut.** A second firewall read on the birth (no server exists there), `umask` and plan-file masking on
  the birth (hosted ephemeral runner, no upload step, step list pinned), and a stock-preflight location
  guard (it feeds advisory text only). Moved: the birth gate's attachment `no-op` and the recovery texts to
  #13196 (after #12931 step 6), the AWS Doppler stderr to #13197.
