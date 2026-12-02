# Runbook — the dedicated bastion (`soleur-bastion`)

ADR-327 steps 2a (#12866) and 2b (#12879). The design and its residuals are in the ADR-327 addenda of
2026-11-18, 2026-11-28 and 2026-11-30; this page holds only the acts.

- **Birth route:** `apply-web-platform-infra.yml`, `apply_target=bastion-host-create`, `confirm=BIRTH-bastion` for `plan_only=true`, `confirm=BIRTH-bastion@<sha>` for a real run.
- **Replace route:** `apply-web-platform-infra.yml`, `apply_target=bastion-host-replace`, `confirm=REPLACE-bastion` for `plan_only=true`, `confirm=REPLACE-bastion@<sha>` for a real run, `expected_bastion_server_id=<the live id>` (or `none` to recover a lost server). See "Replacing the bastion".
- **Approval:** the `web-platform-infra-apply` environment reviewer. The `confirm` value is a typo-guard and, on a real run, the tie to its rehearsal's commit (#12942): `<sha>` is the commit the `plan_only` run's summary prints, and the run refuses any other commit and any re-run. It is not the authorization, and the approver is the owner, so the approval is not two-party.
- **Resource list:** `tests/scripts/lib/bastion-resources.txt`. The job `-target`s exactly this list, and the birth gate admits nothing else.
- **Cost:** EUR 5.99 per month (cx23 plus its primary IPv4). The owner's go on the real birth accepts it.
- **State:** born 2026-11-28 (run 46196464336, verdict=ready). Never dispatch a second birth while it exists. If a plan wants to create it again, stop and take it to the owner ("Per-merge `host_creates` HALT" below). The one exception is the replace route's recovery arm, after a replace whose destroy landed ("Recovering a failed replace" below).
- **Once born:** no role. sshd is masked and nothing dials it. Egress is DNS to the Hetzner resolvers, DHCP requests for `systemd-network`, NTP for `systemd-timesync`, the metadata endpoint for root, and tcp/443 to the apt mirrors and Sentry ingest for root and `_apt`. Nothing else leaves the host, and no private address is reachable. The sshd drop-in (for step 3) refuses root login and every forwarding but TCP. It has no heartbeat until #13113.

## Birth

The birth is done (2026-11-28); this section is kept as the record. The agent runs both dispatches below. Each needs the owner's typed go naming the exact command.

**First-boot rehearsal, in every dispatch.** Both routes, `plan_only` and real, start with the `bastion-boot-rehearsal` job (#12942): it boots the rendered template under real cloud-init in the pinned `ubuntu:24.04` image (`apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`; locally it needs Docker with `--privileged`, and terraform). The job that plans and applies needs it, so a red, cancelled or skipped rehearsal means no approval is requested and nothing is planned. The suite exits 1 on a SKIP there (CTO Q28), so a green job is a run, not a skip. The same job in `infra-validation.yml` stays advisory on pull requests; it is not evidence for a dispatch.

- Diagnose a red rehearsal from the run's own evidence before dispatching again: `gh run view <id> --log-failed | grep -E 'FAIL: |SKIP \(loud\)|BRH_|bastion-runcmd-rehearsal: |HARNESS: |FATAL: |INSTRUMENT: |unbound variable'` names the failed rows, their stage and the token (or the harness fault); if it prints nothing, read the last 40 lines of `gh run view --job <job-id> --log`, where `<job-id>` is `gh run view <id> --json jobs --jq '.jobs[]|select(.name|endswith("bastion-boot-rehearsal"))|.databaseId'` (a called job's name carries the caller's as a prefix). `gh run download <id> -n bastion-boot-rehearsal-workdir` fetches the kept work dir (journals, cloud-init-output logs, stub captures).
- The suite installs from the live archive, so a red one can be an archive fault: read it, then dispatch the same command again (a new run, never a re-run of a real one).

**Dispatch only when the owner can approve at once.** The run holds the shared `terraform-apply-web-platform-host` group while it waits for the environment reviewer, and GitHub keeps one pending run per group: a later queued run (a merge's apply, an `cf-lb-overlay` drain, a key rotation) cancels the one waiting behind it. Approve it promptly or cancel it. The rehearsal adds 2 to 7 minutes (at most 18 once a runner picks it up) to the time the group is held, once per dispatch, and the approval is requested only after it.

1. **Rehearsal.**
   `gh workflow run apply-web-platform-infra.yml -f apply_target=bastion-host-create -f confirm=BIRTH-bastion -f plan_only=true -f reason="bastion birth rehearsal (#12866)"`.
   It runs the readiness interlock, the DSN assert, the plan, the birth gate and the stock gate, then stops.
   Its run summary lists the commit SHA and every planned address with its action. The agent posts the run ID, the SHA and the list on #12866.
2. **Real birth.**
   After the owner has read that list, run the same command with `-f plan_only=false` and the `confirm=BIRTH-bastion@<sha>` value copied from the rehearsal's summary, quoting the rehearsal run ID in `reason`. Check first that `main` is still at `<sha>` (the check and its limits are in "Replacing the bastion", step 3). Never use GitHub's re-run on a real run.
   - A green run means two things: the gated plan applied, and `soleur-bastion` reported `fresh_boot_ready` after the run's anchor.
   - The summary prints the host key fingerprint and the private IP (10.0.1.70, read from `hcloud_server_network.bastion`). #12880 pins them.

**Stock failure.** If the stock gate aborts with `class=stock`, nothing was created. Do not change the server type to get past it. Wait and re-dispatch, or take the type question to the owner (ADR-143 precedent). Any other class names its own cause in the `::error::` lines.

## Partial birth

Terraform creates the key and the firewall before the server. If the apply fails part-way, the retry is legal only in these shapes:

- **The key or the firewall landed, but the server did not.** Re-dispatch. The gate accepts `no-op` on any listed address, and an `update` on the firewall attachment. It still requires exactly one create, of `hcloud_server.bastion`.
- **The server landed.** A re-dispatch plans zero server creates, and the gate refuses it with a pointer to the replace route. Boot-verify has already powered the server off (next section). The only exit is `bastion-host-replace` with `-f expected_bastion_server_id=<that server's id>` (see "Replacing the bastion").
- **The plan changes the host key in any way** (update, delete, replace). The gate refuses. A key change is the deliberate rotation below, never a side effect of a retry.

## Not-ready birth

Boot-verify runs after a green or a failed apply. It is ready only on exactly one `verdict=ready` line with exit 0. In every other case it:

- powers the server off through the Hetzner API (the disk is kept for the post-mortem);
- prints the stage that died;
- files a new `action-required` issue with the run URL, titled by `BASTION_ALERT_TITLE` in `scripts/lib/bastion-boot-verify.sh` (the summary says whether it was filed).

It never powers off a server that existed before the apply (the pre-apply id set). If the only `soleur-bastion` is such a server, the summary says it was left untouched.

On a birth that created no server, boot-verify's recovery line re-dispatches the birth (see "Partial birth"). Where that line says to re-run without `plan_only`, the real run takes the `confirm=BIRTH-bastion@<sha>` form its rehearsal's summary prints (#12942; the line's text is #13196). On a birth that found only a server older than itself, it prints no command: that is lost state (see below).

The exit from a powered-off bastion is the replace route. Read the trail first. If the stage points at `bastion-cloud-init.yml`, the template fix ships in a PR before the replace. Boot-verify's own recovery line prints the exact `bastion-host-replace` dispatch with the server's id.

If boot-verify could not power the server off (its `::error::` line says so), the agent powers it off through the Hetzner API, using the same lookup by name and the same `poweroff` action as `scripts/lib/bastion-boot-verify.sh`. If no token is reachable, the owner uses the console. Either way, record it on the `action-required` issue this run filed (match the run URL: every such issue has the same title). If a search by the run URL finds none (a run cancelled before the filing files none), file one with the run URL and label `action-required`. Close it when handled.

**DNS.** The baseline output chain admits DNS only to the Hetzner resolvers (185.12.64.1 and 185.12.64.2). If the host is handed other resolvers, the egress script's lookups fail and the boot dies at stage `egress_load`. The error trap flushes the ruleset before it reports, so `fresh_boot_not_ready_egress_load` reaches Sentry carrying the failing reason line as its `detail` tag (the `[bastion-egress] FAIL:` line or a line containing nft's `: Error:`, or `why=no_reason_line nft=<Result> egress=<Result> st=<status> last=<line>` when there is none, with `unread` for a read that timed out), and boot-verify powers the host off. A lookup that answers with a private or link-local address fails the same way. The fix is a `bastion-cloud-init.yml` edit, then the replace.

## Late ready

A host can report `fresh_boot_ready` after boot-verify's window closed. That changes nothing: the power-off stands, the create gate refuses a second birth, and the host leaves through the replace route (`bastion-host-replace`). The run log's trail is the record. A fresh strict re-read needs `SENTRY_ACTIONS_RO_TOKEN`, which is a repository secret by design and is not mirrored to Doppler (ADR-031, #7946), so it runs only inside a workflow. The replace job does NOT re-read the powered-off host's trail: its verify step runs the same strict reader, but bound to the server that replace creates, after its own run anchor, so the trail it reads is the new host's. The powered-off host's late ready stays visible only in the original run's log and in Sentry. The reader queries `statsPeriod=1h`, so an hour after the boot even a workflow re-read finds nothing.

## Lost state while Hetzner shows `soleur-bastion`

Never re-birth. A create against an empty state with a live `soleur-bastion` would make a second host with the same name, and boot-verify refuses to guess between two.

The replace route **refuses** this case too. Its gate aborts with `LOST STATE: pin none but the Hetzner project still holds <n> soleur-bastion server(s) (ids <ids>). This route refuses lost state while a server is live: that is #13117, which depends on #13116 (losing state loses the host key). Do not use the birth route either.` Lost state loses the host key, so a recovery would also be a key rotation. Stop and take it to the owner; the in-repo route is #13117.

The recovery arm (`expected_bastion_server_id=none`) is for the opposite case: state and Hetzner both hold no bastion.

## Replacing the bastion

This section applies once the bastion has been born. By convention the first bastion comes from the birth route; this route does not enforce that. After a PARTIAL birth (the host key and the firewall landed, the server did not; the attachment references the server, so it cannot land first), the API shows zero `soleur-bastion` servers and state holds no `hcloud_server.bastion`. That is exactly the recovery arm's shape: a dispatch with `expected_bastion_server_id=none` plans the key and the firewall as no-ops, the server, the NIC and the attachment as creates, so its gate passes and it creates the server, which boot-verify then grades like any replacement. Recover a failed birth through the birth route; keep the recovery arm for a replace whose destroy landed.

The replace destroys `soleur-bastion` and creates it again from the same template. The host key and the private IP (10.0.1.70) are kept. The agent runs both dispatches. Each needs the owner's typed go naming the exact command. The same "dispatch only when the owner can approve at once" rule as the birth applies.

1. **Rehearsal.**
   `gh workflow run apply-web-platform-infra.yml -f apply_target=bastion-host-replace -f confirm=REPLACE-bastion -f expected_bastion_server_id=<id> -f plan_only=true -f reason="bastion replace rehearsal (#12879)"`.
   - It runs the first-boot rehearsal ("First-boot rehearsal, in every dispatch", above), the readiness interlock, the Hetzner read, the plan, the replace gate and the stock gate, then stops.
   - Its summary lists every `soleur-bastion` id the API reports, the commit SHA and every planned address with its action.
   - If the id is not known yet, dispatch the rehearsal with any well-formed id: the gate aborts with `IDENTITY MISMATCH: pin=... api_ids=<the live id> ...`, and the summary lists the live id. Nothing is destroyed.
   - Where reading `HCLOUD_TOKEN` is permitted, the read-only Hetzner `servers?name=` recipe in `git-data-luks-cutover-5274.md` (with `name=soleur-bastion`) gives the same id.
   - A born bastion's own birth summary also prints its server id.
2. **Find and watch the run.**
   `gh run list --workflow apply-web-platform-infra.yml --event workflow_dispatch -L1 --json databaseId,url`, then `gh run watch <id>`. Arm the watch (hr-dispatch-async-must-arm-watch). A status of "waiting" means the run is waiting for the `web-platform-infra-apply` environment reviewer, not that it is stuck.
3. **Real replace.**
   After the owner has read the rehearsal's list, run the same command with `-f plan_only=false` and the `confirm=REPLACE-bastion@<sha>` value copied from the rehearsal's summary, quoting the rehearsal run ID in `reason`. Never use GitHub's re-run on a real run.
   - Check first that `gh api repos/{owner}/{repo}/commits/main --jq .sha` still prints `<sha>`. If it does not, rehearse again: the run would be refused, but only after its own boot rehearsal, the owner's approval and the credential load.
   - The tie is checked against the commit the run was dispatched at. A merge to `main` AFTER the dispatch does not stop the run, however long it waits for its approval: approve promptly, or cancel and rehearse again.
   - The TOCTOU step re-reads the API and the bastion firewall just before the apply. If the server's id, name, role label, status or private network changed since the plan, or the firewall's live `applied_to` holds a label selector or a server other than the pin, it aborts and nothing is applied.
   - A green run means the gated plan applied and the new server reported `fresh_boot_ready` after the run's anchor. The summary prints the new server id, the host key fingerprint and the private IP.

Nothing is destroyed by any refusal before the apply, but the closing words differ by step. Read the `::error::` line, not a fixed phrase:

| Refusal | How the line ends |
| --- | --- |
| Not on `main` (the rehearsal job, which holds no credential, has already run by then), the Tier-B credential check, `confirm`, the pin's shape, an empty `SENTRY_DSN`, the plan-time Hetzner read | `Nothing was planned or destroyed.` |
| `confirm` on a real run: not the token at this run's commit (`a real run needs confirm=REPLACE-bastion@<sha> ...`) | `Nothing was planned or destroyed.` |
| A real run that is a re-run (`a real run is refused on a re-run ...`) | `Nothing was planned or destroyed.` |
| The rehearsal job is red, cancelled or skipped | No `::error::` line of the route's own: the apply job is skipped, no approval is requested and nothing was planned. Read the rehearsal job. |
| `SENTRY_DSN` could not be READ from Doppler (`could not READ SENTRY_DSN from Doppler prd_terraform (rc=<n>) — fail-closed.`) | `<DOPPLER_TOKEN was rejected, or the secret is absent or unreadable> (the CLI's stderr is withheld). Nothing was planned or destroyed.` |
| `terraform init` failed | No `::error::` line of the route's own: the step fails on terraform's `Error:` output. It stops before any read or plan. |
| The birth-readiness interlock (`bastion-host-replace is HELD: ...`) | `Nothing was planned or created.` |
| The plan itself failed, or its JSON could not be read for masking | `Nothing was destroyed.` / `Fail-closed: nothing was destroyed.` |
| The replace gate | The gate's ABORT line ends `NOTHING HAS BEEN DESTROYED — this gate runs before the apply. Next: dispatch with plan_only=true and read the summary's live-id and next-dispatch lines.`; the step's own line ends `NOTHING HAS BEEN DESTROYED.` |
| The stock preflight | `Nothing was destroyed. Read the ::error:: lines above before any re-dispatch.` |
| The stock preflight could not read `HCLOUD_TOKEN` (`stock-preflight ABORT: cannot read HCLOUD_TOKEN — cannot PROVE stock.`) | `Fail-closed: an unreadable token is not evidence of availability.` |
| The TOCTOU re-pin (the server or the firewall changed, or the re-read failed) | `Nothing applied.` |

A missing Doppler or R2 credential ends with no such clause; it also stops before any plan.

## Recovering a failed replace

After a failure, the run summary prints a `next dispatch` line. After a passed `plan_only` run it names the real run; when a plan ran and the run did not end ready, it is computed from a fresh API read and `terraform state list`, never guessed. Copy it when it carries a command; it is always a `plan_only=true` rehearsal first. Where this line, or boot-verify's `::error::Recovery:` line in the run log, says to re-run without `plan_only`, that means the `confirm=<TOKEN>@<sha>` form the rehearsal's summary prints (the text itself is #13196). A green run prints `next dispatch: none needed` with the ready server's id and no command (the next replace pins that id). A run that stopped before the plan (a `confirm` typo, for example) reads nothing and says so. A run whose rehearsal job was not green prints no such line: the job that writes the summary never started.

- **The apply failed before the destroy.** The pre-apply server is still the live one. The next dispatch is the same pin. Boot-verify leaves that server untouched (`old_untouched`).
- **The destroy landed, the create did not.** The API shows no `soleur-bastion`. The next dispatch is the recovery arm, `expected_bastion_server_id=none`. Its gate admits a bare create only when the API lists zero servers, the state no longer holds the server, and the plan's `hcloud_firewall.bastion` `apply_to` (the firewall's live binding) is empty. The attachment plans as an update whose `before.server_ids` still names the dead server: the provider never shrinks that list on refresh and never removes by it, so the gate does not read its values.
- **The new server landed, but the attachment was not re-bound.** The apply was cut off after the create and before the attachment update (a cancel, or an apply error). The API shows only the new server, and the plan shows `hcloud_firewall.bastion` with `apply_to` empty and the attachment as an update whose `before.server_ids` still names the old, dead server (or as a bare create). The replace gate admits both shapes on the replace arm: it grades the live binding, not those stale ids. The next dispatch is the normal replace, pinning the id the summary prints. If boot-verify powered the new server off, the same replace also destroys its kept disk.
- **The new server landed but was not ready.** Boot-verify powered it off (disk kept) and filed an `action-required` issue (the summary says whether). Read the trail. If the stage points at `bastion-cloud-init.yml`, ship the template fix in a PR first. Then the next dispatch pins the new server's id. That replace destroys the kept disk.
- **The gate aborts with `LIVE BINDING`.** The bastion firewall is bound to a server other than the pin, to a second server, or by a label selector (on the recovery arm, to anything at all). Applying would strip the deny-all firewall from whatever it binds. Nothing is applied. Stop and take it to the owner.
- **State holds the server but the API shows none.** The summary says `none applies` and prints no command. Stop and take it to the owner.
- **Two or more `soleur-bastion` servers exist.** Every route refuses to guess. Stop and inspect the Hetzner project with the owner.
- **Cancelled mid-run.** If the apply was reached and verify did not pass, the cancel step powers off the replacement, never a pre-apply server. Read the summary's power-off line before any re-dispatch.
- **The API shows a server but state holds none.** The summary prints no command, and every pin is refused. Stop and take it to the owner (#13117). If the host key and the firewall are still in state, the key is not lost: this is an apply cut off before its state write, not the "Lost state" section above. Boot-verify reads no state, so a replace command in the run log's recovery line does not apply here.
- **Lost state with a live server, or a key rotation.** Both are refused: #13117 and #13116 (see the sections above).
- **The rehearsal stays red and no server is live.** There is no bypass. Any fault that names an apt stage, a pull or a setup step (`FIXTURE_APT_CAUSE`, `BRH_SKIP_CEILING`, `BRH_SKIP_ON_GATE_EVENT`, `BRH_APT_MIRROR_INCONSISTENT`, `BRH_BOOT_CAP` with a `stage=apt_*`, `fixture image build`, checkout, setup-terraform) is most likely the archive, Docker Hub or the runner: wait, then dispatch a new `plan_only` run. Three exceptions the archive cannot cause, all harness or template faults: a red row `M2` (it dies with tcp/80 closed, without the archive); `fixture image build` with rc 94 (the https check refused the build's apt config); and `fixture image build` with rc 100 whose tail says `Certificate verification failed`. Open a PR for the harness or the template only if it repeats or names something else. A merge changes the commit, so rehearse again and copy the new `@<sha>`. Never dispatch the birth route.

## First-boot window

The host has no packet filter of its own until the post-settle pass enables `nftables.service`. On the kernel-update path that window covers the first boot, the settle reboot and the second boot's apt run. Two things cover it: sshd is masked from `bootcmd`, before `ssh.socket` can listen, and the zero-rule Hetzner firewall drops public inbound. From the boot after the post-settle pass, the ruleset loads before `network-pre.target`.

## Deliberate host-key rotation

The host key does not rotate on a replace (ADR-327 addendum). Rotate it only for one of these triggers:

- a suspected leak of Terraform state or of `user_data`;
- the offboarding of an operator who could read either.

Both routes refuse any change to the key: the birth gate, and the replace gate, which requires `tls_private_key.bastion_host_ssh` to be exactly `no-op`. Rotation cannot ride either route. It lives at #13116; until that lands, a rotation trigger is an owner escalation. From step 3 on, every dialer's pin moves in the same change as the key. Record the trigger on #13116.

## Per-merge `host_creates` HALT

**Since the birth (2026-11-28), a per-merge HALT on `hcloud_server.bastion` means Terraform lost its state, the server was removed, or an edit plans a replace (the HALT counts replaces too).** Stop and take it to the owner; after a replace whose destroy landed, the recovery is that route's recovery arm ("Recovering a failed replace"). Do not dispatch the birth route (the birth gate grades only the plan, so it would admit a create against empty state; see "Lost state" above). Never run a full apply. The paragraph below is the pre-birth record.

If the per-merge apply ever HALTs on `hcloud_server.bastion`, the remediation is this page's birth route (`apply_target=bastion-host-create`, `confirm=BIRTH-bastion`, `plan_only=true` first), never a full apply. Its gate admits only the `bastion-resources.txt` addresses. If the bastion already exists and is not ready, the recovery is `bastion-host-replace`, never a second create.

## Break-glass full apply

If the operator-local full apply is ever used, abort it if the plan creates, replaces or deletes any address in `bastion-resources.txt`, `tls_private_key.bastion_host_ssh` included. Read the plan first; abort it too if it creates, changes or deletes `cloudflare_load_balancer_monitor.web`, `cloudflare_load_balancer_pool.web_1`, `cloudflare_load_balancer.app` or `cloudflare_notification_policy.web_lb_health`, except a pool origin-address update after a web-2 replace. The per-merge `host_creates` HALT message carries both clauses and that exception.
