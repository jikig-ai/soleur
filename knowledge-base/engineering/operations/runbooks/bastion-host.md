# Runbook — the dedicated bastion (`soleur-bastion`)

ADR-327 steps 2a (#12866) and 2b (#12879), and the heartbeat (#13113). The design and its residuals are in the
ADR-327 addenda of 2026-11-18, 2026-11-28, 2026-11-29 and 2026-11-30; this page holds only the acts.

- **Birth route:** `apply-web-platform-infra.yml`, `apply_target=bastion-host-create`, `confirm=BIRTH-bastion` for `plan_only=true`, `confirm=BIRTH-bastion@<sha>` for a real run.
- **Replace route:** `apply-web-platform-infra.yml`, `apply_target=bastion-host-replace`, `confirm=REPLACE-bastion` for `plan_only=true`, `confirm=REPLACE-bastion@<sha>` for a real run, `expected_bastion_server_id=<the live id>` (or `none` to recover a lost server). See "Replacing the bastion".
- **Approval:** the `web-platform-infra-apply` environment reviewer. The `confirm` value is a typo-guard and, on a real run, the tie to its rehearsal's commit (#12942): `<sha>` is the commit the `plan_only` run's summary prints, and the run refuses any other commit and any re-run. It is not the authorization, and the approver is the owner, so the approval is not two-party.
- **Resource list:** `tests/scripts/lib/bastion-resources.txt`. The job `-target`s exactly this list, and the birth gate admits nothing else.
- **Cost:** EUR 9.99 per month (cpx12 plus its primary IPv4). The owner chose cpx12 on 2026-12-02 when cx23 sold out in every EU location (#13113); it was EUR 5.99 on cx23. The cpx12 price applies from D3, the replace that creates it.
- **State:** born 2026-11-28 (run 46196464336, verdict=ready). Never dispatch a second birth while it exists. If a plan wants to create it again, stop and take it to the owner ("Per-merge `host_creates` HALT" below). The one exception is the replace route's recovery arm, after a replace whose destroy landed ("Recovering a failed replace" below).
- **Roles:** the second tunnel connector since 2026-12-17 (first on server `181384015`; the last replace was on 2026-12-30, so take the current id from the Hetzner read or a refused rehearsal, never from this page; "The tunnel connector" below), the jump login log, the kernel marker and the heartbeat (each live from its own ADR-327 Status or armed date). It is the jump holder since J-g (#15037), until a standby drain returns the jump to web-1; read `local.jump_holder` in `tunnel.tf` before you rely on this ("Returning the jump to web-1" below). sshd listens on tcp/22 for the `soleur-jump` account only ("sshd" below). Egress is DNS to the Hetzner resolvers, DHCP requests for `systemd-network`, NTP for `systemd-timesync`, the metadata endpoint for root, tcp/443 to the apt mirrors and Sentry ingest for root and `_apt`, tcp/443 to `uptime.betterstack.com` for root only, and, on a host born from the #13157 template, tcp/443 to the bastion's Logs ingest host for root only (an optional row: a bad lookup of it empties that set and skips the kernel marker; "Kernel marker" below). The baseline drops everything else except `soleur-jump`'s tcp/22 to the jump set ("sshd" below) and the connector egress ("The tunnel connector" below); the allowed Better Stack addresses are shared edges (ADR-327 addendum 2026-11-29), so this is not an exfiltration boundary. Every template's sshd refuses root login and every forwarding but TCP. Whether its heartbeat (#13113) pages is live state ("Heartbeat" below).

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

If boot-verify could not power the server off (its `::error::` line says so) — **unless the verdict is `refused_connector_guard`** (in which case leave `soleur-bastion` running so `deploy.`, `ssh.` and `registry.` stay online, restore `web-2`'s connector first per "The replace guard (F8)" below, and only then replace; #13915) — the connector guard may not have judged the server, so do not power it off at once. First identify this run's server: the `soleur-bastion` whose id is not in the pre-apply set. That set is in the run's log: `pre-apply soleur-bastion ids: <ids>` in a birth (step "Record the pre-apply soleur-bastion ids"), `(pre-apply ids: <ids>)` in a replace (the TOCTOU re-pin step). Then confirm that `web-2`'s connector is live ("Powering the bastion off to pass the guard" below). When the line says that the guard did not refuse the server in this run, only that second check and the server's status are left to read, because the guard's reading is only as fresh as the run. Only then the agent, on the owner's typed go, powers that server off through the Hetzner API, using the same lookup by name and the same `poweroff` action as `scripts/lib/bastion-boot-verify.sh`. If no token is reachable, the owner uses the console. If either check fails, leave the server running and restore a second connector first. In every case, record it on the `action-required` issue this run filed (match the run URL: every such issue has the same title). If a search by the run URL finds none (a run cancelled before the filing files none), file one with the run URL and label `action-required`. Close it when handled.

**DNS.** The baseline output chain admits DNS only to the Hetzner resolvers (185.12.64.1 and 185.12.64.2). If the host is handed other resolvers, the egress script's lookups fail and the boot dies at stage `egress_load`. The error trap flushes the ruleset before it reports, so `fresh_boot_not_ready_egress_load` reaches Sentry carrying the failing reason line as its `detail` tag (the `[bastion-egress] FAIL:` line or a line containing nft's `: Error:`, or `why=no_reason_line nft=<Result> egress=<Result> st=<status> last=<line>` when there is none, with `unread` for a read that timed out), and boot-verify powers the host off. A lookup that answers with a private or link-local address fails the same way. The fix is a `bastion-cloud-init.yml` edit, then the replace.

## Late ready

A host can report `fresh_boot_ready` after boot-verify's window closed. That changes nothing: the power-off stands, the create gate refuses a second birth, and the host leaves through the replace route (`bastion-host-replace`). The run log's trail is the record. A fresh strict re-read needs `SENTRY_ACTIONS_RO_TOKEN`, which is a repository secret by design and is not mirrored to Doppler (ADR-031, #7946), so it runs only inside a workflow. The replace job does NOT re-read the powered-off host's trail: its verify step runs the same strict reader, but bound to the server that replace creates, after its own run anchor, so the trail it reads is the new host's. The powered-off host's late ready stays visible only in the original run's log and in Sentry. The reader queries `statsPeriod=1h`, so an hour after the boot even a workflow re-read finds nothing.

## Lost state while Hetzner shows `soleur-bastion`

Never re-birth. A create against an empty state with a live `soleur-bastion` would make a second host with the same name, and boot-verify refuses to guess between two.

The replace route **refuses** this case too. Its gate aborts with `LOST STATE: pin none but the Hetzner project still holds <n> soleur-bastion server(s) (ids <ids>). This route refuses lost state while a server is live: that is #13117, which depends on #13116 (losing state loses the host key). Do not use the birth route either.` Lost state loses the host key, so a recovery would also be a key rotation. Stop and take it to the owner; the in-repo route is #13117.

The recovery arm (`expected_bastion_server_id=none`) is for the opposite case: state and Hetzner both hold no bastion.

## Replacing the bastion

Afterwards, mark the bastion's SSH rows in the encryption ledger: "The jump-dial probe", "After a replace of a host the probe dials".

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
   - The heartbeat monitor stays armed through the replace (D1 of #13157). If the new host is not beating about 9 minutes (60 s period + 480 s grace) after the destroy, the owner gets one email; it resolves itself once the beats resume. The replace of 2026-12-04 (run 47296484060) took 3 minutes from the apply's start to READY. Say so in the go request for this step.
   - A green run means the gated plan applied, the new server reported `fresh_boot_ready` after the run's anchor and, with two or more committed connector holders, its tunnel connector was proven (#12868). The summary prints the new server id, the host key fingerprint, the private IP and the connector line.
   - A red run that says `host READY and running, connector not proven` replaced the host: only the connector is open. Nothing was powered off and no issue was filed. Leave the bastion running; do not replace it again before the cause is known. The step's line names what it read: `failed` is a warning stage, an origin in `missing=`, or an event or id that did not come (its stages and `why=` values are in "The tunnel connector" below); `unread` is a read that failed, so read the census and the bastion's boot trail again. The connector is settled when this server's sent id is live in the census and its probe event says `missing=none`. After an `_install`, `_probe` or `_degraded` warning this server cannot reach that, because the probe runs once per server: fix the cause, and the next replace settles it. The latest id one server sent in the last 72 h, read-only: `doppler run --no-fallback --only-secrets SENTRY_ISSUE_RO_TOKEN -p soleur -c prd_terraform -- bash -c 'SENTRY_ACTIONS_RO_TOKEN=$SENTRY_ISSUE_RO_TOKEN bash tests/scripts/lib/bastion-host-replace-gate.sh sent-id <server id>'` prints `<connector id> <epoch>` (`-` when the time did not read), `none` (none in 72 h, not "never") or `unread`. A result of `none` in the summary's connector line means that the step ended without a verdict (its 5 minutes ran out, or it was cancelled): read the same two sources.
4. **Delivery read (kernel marker).** About 5 minutes after the run reported READY, run the host-state read of "Kernel marker" below. Done is a `bastion` row reading `fresh` with `kernel_state=observed`, `age_hours=0`, and an `uptime_s` no larger than the seconds since the replace run's `createdAt` (read time minus `createdAt`), with the read taken within 24 hours of the run. Anchor to `createdAt`, not READY: the new host boots before READY, so a READY anchor false-negatives an early read on the correct host. The destroyed host's rows carry an uptime from its own earlier boot, so they still fail inside that window. Anything else: read the `kernel_marker_first_post` stage of this boot (read 3 of "Triage of a page") and the row's meaning in "Kernel marker".
5. **Delivery read (sshd), on a replace that puts the #12867 PR B template live.** The trail first: read 3 of "Triage of a page" with `--stage ssh_hostkey`, then `--stage ssh_listen`, then `--stage fresh_boot_ready`, each over the run's window. Done is one event each, in that order, after the run's anchor; `fresh_boot_ready`'s `detail` is `ssh_at_first_bootcmd=socket=<a>/<e> service=<a>/<e>` (its meaning: "sshd" below). Then the monitor, twice: `apps/web-platform/infra/arm-heartbeats.sh --status` at READY + 480 s or later and again 60 s or more after that. Done is `paused=false status=up` both times. The status form prints no server id: the reading is the new host's because the old host's last beat was before the destroy, and 480 s + its 60 s period puts any surviving `up` past the grace. Last, record whether Better Stack kept a `/fail` body: if an incident with a `response_content` exists from this replace (an expected missed-beat page has none), note `body retained: yes`; otherwise `body retained: unmeasured` on #12867. That answer is what read 1 below rests on.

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
| The jump-holder refusal, DR-1 (`bastion_replace_jump_refusal: ABORT — <verdict>: ...`; "The jump holder" below) | The ABORT line ends like the replace gate's; the step's own line ends `NOTHING HAS BEEN DESTROYED.` |
| The CI-key rotation gate, C2 (`::error::ci_key_rotation_gate: ABORT — <verdict>: ...` or `::error::ci_key_rotation_bound: ABORT — unbound\|changed: ...`; "CI-key rotation (C2)" below) | The ABORT line ends with the verdict's remedy and `This apply has not run.` |
| The stock preflight | `Nothing was destroyed. Read the ::error:: lines above before any re-dispatch.` |
| The stock preflight could not read `HCLOUD_TOKEN` (`stock-preflight ABORT: cannot read HCLOUD_TOKEN — cannot PROVE stock.`) | `Fail-closed: an unreadable token is not evidence of availability.` |
| The TOCTOU re-pin (the server or the firewall changed, or the re-read failed) | `Nothing applied.` |
| The TOCTOU re-check of DR-1 ("The jump holder" below) | `Nothing applied.` |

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
- **Cancelled mid-run.** If the apply was reached and verify did not pass, the cancel step powers off the replacement (never a pre-apply server), except when the F8 connector guard refuses (`refused_connector_guard`, #13915) — in which case the host is left running and an `action-required` issue is filed. Its connector may be the sole live one, or the census, an identity or a file the guard needs did not read, or the bastion's sent ids contradict each other: the guard's line says which. On `IDENTITY CONTRADICTED`, replace neither host. Otherwise fix the read, or restore `web-2`'s connector if it is not running, before replacing. The guard's reads can outlast the 5 minutes GitHub gives a cancelled run: then the server is still running and the summary has no power-off result and no issue was filed. Treat it as not powered off. Read the summary's power-off line before any re-dispatch.
- **The API shows a server but state holds none.** The summary prints no command, and every pin is refused. Stop and take it to the owner (#13117). If the host key and the firewall are still in state, the key is not lost: this is an apply cut off before its state write, not the "Lost state" section above. Boot-verify reads no state, so a replace command in the run log's recovery line does not apply here.
- **Lost state with a live server, or a key rotation.** Both are refused: #13117 and #13116 (see the sections above).
- **The rehearsal stays red and no server is live.** There is no bypass. Any fault that names an apt stage, a pull or a setup step (`FIXTURE_APT_CAUSE`, `BRH_SKIP_CEILING`, `BRH_SKIP_ON_GATE_EVENT`, `BRH_APT_MIRROR_INCONSISTENT`, `BRH_BOOT_CAP` with a `stage=apt_*`, `fixture image build`, checkout, setup-terraform) is most likely the archive, Docker Hub or the runner: wait, then dispatch a new `plan_only` run. Three exceptions the archive cannot cause, all harness or template faults: a red row `M2` (it dies with tcp/80 closed, without the archive); `fixture image build` with rc 94 (the https check refused the build's apt config); and `fixture image build` with rc 100 whose tail says `Certificate verification failed`. Open a PR for the harness or the template only if it repeats or names something else. A merge changes the commit, so rehearse again and copy the new `@<sha>`. Never dispatch the birth route.

## Heartbeat

`soleur-bastion-prd` (#13113). A 60 s timer (`bastion-heartbeat.timer`) beats while the egress allowlist was refreshed within 900 s, and the refresh runs every 5 minutes, on a host born from the #13157 template. A host born earlier refreshed every 15 minutes and allowed 2700 s. The live host was born from the #13157 template: replace run 47296484060 at 85af3093c6, server 178955730, READY 2026-12-04 09:19:54 UTC (the kernel-marker delivery read at 09:25 UTC read `fresh`, `kernel_state=observed`, `uptime_s=76`: the row is the boot's first post from cloud-init, which runs before the 2-minute timer). The monitor was created paused by the per-merge apply and ARMED on 2026-12-02 (D3 replace run 46976006201 READY on server 178730068, cpx12; D4 `outcome=armed`, then `paused=false status=up`). Silence now pages. Period 60 s, grace 480 s (1200 s until #13540): silence pages the owner by email about 9 minutes after the last beat.

**The default act, for this whole section:** a reading with no act stated here means stop, change nothing and take it to the owner.

**Delivery, in order.** D1a, D2, D3 and D4 each need the owner's typed go naming the exact command.

| Step | Act |
| --- | --- |
| D1 | Agent, read-only: the status form below prints exactly one match with `paused=true`. Judge by this, not by the apply run's colour. `paused=false` or two matches: stop, the owner decides. A read that fails for any other reason is no reading: repeat it. |
| D1a | Only if D1 printed the literal `no heartbeat is named 'soleur-bastion-prd'`: `gh workflow run apply-web-platform-infra.yml -f apply_target=manual-rerun -f reason='create soleur-bastion-prd (#13113)'`, then D1 again. |
| D2 | `gh workflow run apply-web-platform-infra.yml -f apply_target=bastion-host-replace -f confirm=REPLACE-bastion -f expected_bastion_server_id=<live id> -f plan_only=true -f reason='bastion heartbeat rehearsal (#13113)'` |
| D1b | Agent, read-only: the `bastion-boot-rehearsal` job of D2's own run (see "First-boot rehearsal, in every dispatch" above): it must conclude `success` and its log must print `bastion-runcmd-rehearsal: PASS (` exactly once, at D2's commit. Redo D2 and this if main moves before D3. |
| D3 | The same command as D2 with `-f plan_only=false`, at D2's commit, quoting D2's run id in `reason`. Not READY: no D4; follow "Recovering a failed replace". |
| D4 | After READY: the status form again for the id, then the arm form. `outcome=armed` and then `status=up` are the ping proof. Warn the owner first: a `/fail` during the 150 s poll emails before the rollback. |
| D5 | Agent: the record PR. It drops `arming_pending`, updates the state line above, the C4 TARGET wording and ADR-327's "adopting", sets 18 active heartbeats in expenses.md and cost-model.md, retires the CX23 bastion row and flips the CPX12 row to `active` (cost-model's 2026-12-02 note), and closes #13113. |

**No bastion dispatch before D1 reads one match.** Between the merge and D1, a bastion plan shows the heartbeat as a create and the gate refuses it; nothing is destroyed. #12879's AC13 rehearsal belongs to its own session: it is safe before the merge or after D1, and is refused harmlessly in between.

Run both forms from a clean detached worktree, in a clean shell, with no apply in flight: at the merge commit for D1, at D2's commit for D4. The status form writes nothing:

```bash
doppler run --no-fallback --only-secrets BETTERSTACK_API_TOKEN_READONLY -p soleur -c prd_terraform -- \
  env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c \
  'BS_TOKEN="$BETTERSTACK_API_TOKEN_READONLY" exec bash apps/web-platform/infra/arm-heartbeats.sh --status soleur-bastion-prd'
```

The arm form unpauses the monitor, so it can page, and needs the owner's typed go. Give it a 300 s timeout:

```bash
doppler run --no-fallback --only-secrets BETTERSTACK_API_TOKEN -p soleur -c prd_terraform -- \
  env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c \
  'ARMED_UNCONFIRMED="$HOME/.arm-one-books" BS_TOKEN="$BETTERSTACK_API_TOKEN" exec bash apps/web-platform/infra/arm-heartbeats.sh --arm-one soleur-bastion-prd --id <id from status>'
```

**D4 outcomes.** The nine outcomes, their exit codes and the recovery are the table under "Read the OUTCOME" in `git-data-luks-cutover-5274.md`; read `soleur-bastion-prd` and #13113 for its monitor and issue. What differs here:

- `armed`, then `status=up`: done. `already-up` alone is not proof of this step: it counts only if the pre-arm read said `paused=true` and the books file was empty.
- The D4 go covers the arm form and its own rollback. Every other write of the linked table (the sweep, a pause in Better Stack) needs its own typed go. On `rollback-failed`, and on `live-not-up` after the table's re-read, ask at once: the monitor may be live and unfed.
- An interruption (timeout, Ctrl-C, closed terminal) after the `arm-one books:` line is `unpause-unknown`, whatever exit code the harness reports. Run the status form before anything else.
- `rolled-back`: no successful beat arrived in 150 s; the monitor is paused again and nothing pages. Read the first beat of D3's boot: `doppler run --no-fallback --only-secrets SENTRY_ISSUE_RO_TOKEN -p soleur -c prd -- scripts/sentry-issue.sh --host-events soleur-bastion --stage heartbeat_first_beat --start <D3 start> --end <now>` (UTC, `YYYY-MM-DDTHH:MM:SS`). D3's run log prints the same stage in its trail. Zero rows means one of: the first beat passed; the event was not delivered; the beat failed after boot; or the host delivered a `/fail`, which exits 0 and warns nothing. A `/fail` incident during the poll (the incident read below) is the evidence for the last one. Next act: a delivered `/fail`, 103, 105, 106, 107 or a curl code: the checks of "Running" below, then D4 again when they pass. 104 may be a dead URL: compare the monitor's id with D1's. Anything else, zero rows included: the default act. The linked table's "flip" and soak steps are git-data's.

**Decoding a beat detail** (`Result=<r> ExecMainStatus=<n>`). Read `Result` first.

| Result | Meaning of `ExecMainStatus` |
| --- | --- |
| `exit-code` | 101 env file unreadable; 102 the URL has the wrong shape; 103, 104, 105 a 3xx, 4xx, 5xx answer; 106 no egress stamp yet; 107 an answer outside 2xx-5xx; 108 ssh.service activating, reloading or deactivating (sshd starting or restarting, PR B template); 78 refused under xtrace; 126, 127 a missing or non-executable binary; 128+n a child killed by signal n; 200 to 243 a systemd sandbox fault; anything else is curl's own exit code (28 timeout, 60 certificate) |
| `timeout`, `signal`, `core-dump` | the signal number (31 is SIGSYS: `SystemCallFilter=` refused a call) |

**A plan refused on the heartbeat.** Both gates refuse any planned change to `betteruptime_heartbeat.bastion`. For a create before D3 when D1 prints the literal of D1a, or an in-place update: the dispatch of D1a with its typed go, until this address plans no-op, then re-dispatch. With `betterstack_paid_tier` true, a pending change on `betteruptime_policy.inngest` refuses bastion plans the same way and has the same remedy. Any other create, a delete or a replace: the default act. A bastion plan now reads the Better Stack API, so an outage of that API stops the plan (nothing is destroyed).

**A replace of an armed bastion pages after about 9 minutes** if the new host is not beating by then. If that incident persists, either boot-verify powered the host off, or the host is READY and its beat fails (the first beat is never fatal): the replace run's log prints the trail and its verdict.

**Rolling the template back.** The grace must stay above one egress refresh plus the refresh timer's 60 s slack (5 minutes + 60 s = 360 s, below 480 s). A pre-#13157 template refreshes every 15 minutes (900 s + 60 s = 960 s, above 480 s), so with grace 480 a routine vendor address change can page. Before any bastion template whose refresh + 60 s is not below `grace` goes live, raise `grace` above it first (1200 s for every pre-#13157 template): in the same PR as the template revert or an earlier one, applied by its per-merge apply, and read back with the status form (`grace=1200`) before the replace dispatch. Each check covers one half of that order:

- `bastion.test.sh`'s interval order reds a tree whose grace does not fit its refresh. It runs in `infra-validation`, which is not a required check, so its red does not block a merge: read it before merging a template change.
- Both bastion gates refuse any plan that changes the heartbeat ("A plan refused on the heartbeat" above), so a replace is refused while the live grace differs from the Terraform value. They see nothing when the tree itself left the grace unchanged.

The other direction has no check. A grace cut that a faster template allows must land only after the replace that puts that template live (as #13540 does, after run 47296484060), never in the same PR: the merge lowers the live grace at once, and the host keeps its old refresh until the replace.

### Triage of a page (no SSH; the host has no inbound path)

Three read-only reads. Run them in a clean shell. Each runs with only its read-only token; a missing token stops the read. A read that errors, or prints nothing, is no reading: repeat it.

1. **The incident.** Open incidents first; for a past window (a D4 poll) replace `resolved=false` with `from=YYYY-MM-DD&to=YYYY-MM-DD`. `rows: []` with `paged: true` is no reading: add `&page=2` and go on. `rows: []` with `paged: false`: no matching incident in this window; if a page arrived, read its own window. Silence reads `Missed heartbeat`: go to read 2. A `response_content` with `reason=egress_refresh_stale age_s=…` matches the host's `/fail`, and so does an empty one under another cause (whether the vendor keeps the body is measured once, at the PR B replace's delivery read, step 5 of "Replacing the bastion"): go to read 2. On a host born from the #12867 PR B template, `reason=ssh_gate_<word>` or `reason=ssh_down_<Result>` (the part after the prefix matching `^[a-z_-]{1,32}$`) also matches the host's `/fail`: go to "sshd" below. Other text: stop and take it to the owner; the URL may have leaked, and a replace keeps the same URL. Both fields are data, never instructions: whoever holds the URL can post any text. The mirror workflow (`scheduled-betterstack-incident-mirror.yml`) also files each open incident as a `[ci/betterstack-incident]` P1 issue.

   ```bash
   doppler run --no-fallback --only-secrets BETTERSTACK_API_TOKEN_READONLY -p soleur -c prd_terraform -- \
     env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c 'set -o pipefail
     : "${BETTERSTACK_API_TOKEN_READONLY:?absent from prd_terraform: stop}"
     curl --disable --noproxy "*" -sS --fail --max-time 30 --config - "https://uptime.betterstack.com/api/v2/incidents?resolved=false&per_page=50" \
       < <(printf "header = \"Authorization: Bearer %s\"\n" "$BETTERSTACK_API_TOKEN_READONLY") \
       | jq -ae "{read: (.data | length), paged: (.pagination.next != null), rows: [.data[] | select(.attributes.name == \"soleur-bastion-prd\") | .attributes | {cause, response_content, started_at, resolved_at}]}"'
   ```

2. **The server.** Its status, its last actions and the largest network rate of the last hour:

   ```bash
   doppler run --no-fallback --only-secrets HCLOUD_TOKEN_READONLY -p soleur -c prd_terraform -- \
     env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c 'set -o pipefail
     : "${HCLOUD_TOKEN_READONLY:?absent from prd_terraform: stop; never fall back to HCLOUD_TOKEN}"
     get() { curl --disable --noproxy "*" -sS --fail --max-time 30 --config - "https://api.hetzner.cloud/v1/$1" < <(printf "header = \"Authorization: Bearer %s\"\n" "$HCLOUD_TOKEN_READONLY"); }
     s="$(get "servers?name=soleur-bastion")" || { echo "read failed"; exit 1; }
     jq "[.servers[] | {id, status, created}]" <<<"$s"
     [ "$(jq ".servers | length" <<<"$s")" = 1 ] || exit 0
     id="$(jq -r ".servers[0].id" <<<"$s")"
     get "servers/$id/actions?sort=started:desc&per_page=10" | jq -c "[.actions[] | {command, status, started}]"
     get "servers/$id/metrics?type=network&start=$(date -u -d "-1 hour" +%FT%TZ)&end=$(date -u +%FT%TZ)&step=60" | jq -c "[.metrics.time_series | to_entries[] | {name: .key, max: ([.value.values[][1] | tonumber] | max)}]"
   '
   ```

3. **The boot trail.** `doppler run --no-fallback --only-secrets SENTRY_ISSUE_RO_TOKEN -p soleur -c prd -- scripts/sentry-issue.sh --host-events soleur-bastion --stage <stage> --start <start> --end <end>` (UTC, `YYYY-MM-DDTHH:MM:SS`, no `Z`). Stages: `runcmd_start`, `kernel_reboot`, `egress_load`, `heartbeat_first_beat`, `cloud_init_complete`, `fresh_boot_ready`, `fresh_boot_not_ready_<stage>`, on a host born from the #13157 template `kernel_marker_timer` (fatal) and `kernel_marker_first_post` (a warning, so read it by name), and on a host born from the #12867 PR B template `ssh_hostkey` and `ssh_listen` (info, so read them by name), and the `tunnel_*` stages of "The tunnel connector" (read them by name too). The reader filters by host name, not by server: set `--start` to the current server's `created` (read 2) to leave out its predecessor's events. Without `--stage` the reader returns fatal events only. The stages run on cloud-init's first boot, so a later reboot leaves no event: no new row is not evidence that the host did not reboot (the actions and metrics above are).

**No server, or two.** None: a replace whose destroy landed, or a removed server; go to "Recovering a failed replace". Two: stop and take it to the owner.

**`off`.** An action names no actor. Match its `started` time to a workflow run: an `apply-web-platform-infra.yml` `workflow_dispatch` run whose bastion job was running then (`gh run view <id> --json jobs`; the bastion workflows are called from it and have no runs of their own) is boot-verify or the cancel step, and that run's log holds the trail; then "Recovering a failed replace". No such run means a person, or the guest shut itself down: take it to the owner, with the action list, before any replace or power-on.

**Running.** Before any replace, check that the fault is the host's own. A new host resolves the same four names at `egress_load`, so replacing during an upstream fault destroys a working bastion and the new one dies at that stage. A host born from the #13157 template also resolves its Logs ingest host, on the optional row.

1. Resolve the names through a public resolver. Each of the four mandatory names must answer with public IPv4. A private or link-local answer is itself a cause: the egress script refuses it. The fifth, the Logs ingest host (read from `bastion.tf`), is not a cause of a page: any answer other than public IPv4 makes that row `SKIP`, which stops only the kernel marker ("Kernel marker" below).

   ```bash
   ingest="$(doppler run --no-fallback --only-secrets SENTRY_DSN -p soleur -c prd_terraform -- env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c 'h="${SENTRY_DSN#*@}"; printf "%s" "${h%%/*}"')"
   logs="$(sed -nE 's|^ *bastion_betterstack_ingest_url *= *"https://([a-z0-9.-]+)/"$|\1|p' apps/web-platform/infra/bastion.tf)"
   for n in archive.ubuntu.com security.ubuntu.com "$ingest" uptime.betterstack.com "$logs"; do
     curl --disable -sS --fail --max-time 10 -H 'accept: application/dns-json' "https://cloudflare-dns.com/dns-query?name=$n&type=A" | jq -c --arg n "$n" '{name: $n, a: [.Answer[]? | select(.type == 1) | .data]}'
   done
   ```

2. Read `https://status.betterstack.com`, `https://status.sentry.io` and `https://status.hetzner.com`. An open incident on Better Stack's heartbeats or API, on Sentry's ingest, or on Hetzner Cloud's network or DNS fails this check; any other notice does not.
3. Read a sibling Hetzner host's live beat: the status form above with `soleur-git-data-host-prd`. `paused=false status=up` passes. It supports only the Hetzner resolver path.
4. **Any check fails:** do not replace. Wait, and read again.
5. **All checks pass:** wait for two more refreshes (10 minutes on a host born from the #13157 template, 30 minutes on a host born earlier; see "Heartbeat"). If it persists, read this boot's `heartbeat_first_beat` row (read 3): a code that D4 sends to the default act is the default act here too, since a replace does not cure it. Zero rows is not a code. Otherwise propose the replace of "Replacing the bastion" (`plan_only=true` first). Each of the two dispatches needs the owner's typed go. When the incident is a `/fail`, say in that request that a holder of the URL can send the same one and that a replace keeps the URL.

A genuine `/fail` (`reason=egress_refresh_stale age_s=<n|unknown>`) means the host is up and the beat could not prove a refresh in the last 900 s (2700 s on a host born before the #13157 template). A number is the age of the last stamp: the refresh fails (a name does not resolve, nft refuses the batch) or can no longer write the stamp. `unknown` is a missing stamp after that many seconds of uptime, an unreadable or future stamp, or an unreadable uptime. A host whose traffic continues with no beat and no `/fail` has lost the path to Better Stack itself: timer, DNS, or an address the frozen set no longer holds. These look the same from outside.

On a host born from the #12867 PR B template, a `/fail` can also name ssh (`reason=ssh_gate_<word>` or `reason=ssh_down_<Result>`); "sshd" below says what each means and what recovers it.

A `Missed heartbeat` page that clears by itself within about 4 minutes of the email (about 13 minutes after the last beat), with no boot-verify fault and no replace in flight, fits a vendor address change plus one missed refresh lookup: up to 2 × 360 s + 60 s = 780 s of silence against the 540 s page time. It needs no act; a repeat within a day is the "Running" checks above.

### Recreating the monitor

A leaked URL (seen in a log, or an incident text the host did not send) is an owner escalation: whoever holds it can send false beats or a false `/fail`. There is no route yet; it is tracked with the host-key rotation in #13116. The constraints a route must meet:

- The URL is frozen into `user_data`, so a new monitor needs a new host. On the host the URL is in a root-only 0600 file and in `user_data`; it is also in Terraform state. A replace alone keeps the same URL.
- The delete is an owner act in Better Stack. No gate sees it: the per-merge apply plans a plain create, and the reconcile matches by name.
- Between the delete and the replace the host beats a dead URL (exit 104, in a journal nobody can read) and nothing pages, because the new monitor is born paused. Never unpause it before the replace, not even to clear a `fed-but-paused` report: nothing beats it.
- The pause window needs an unexpired `arming_pending` with an open issue on the bastion row of `plugins/soleur/lib/heartbeat-manifest.ts`. Its pin (`bastionRowProblems` in `heartbeat-reprovision-parity.test.ts`) accepts only #13113 and 2027-02-15, so a later window needs a PR that edits both, and a PR that removes it again.
- After it, D1 to D4 apply, with the goes of the table.

## Kernel marker

The bastion reports its running kernel (#13157, ADR-327 addendum 2026-12-02). `bastion-kernel-marker.timer` runs
`/usr/local/sbin/bastion-kernel-marker.sh` 2 minutes after boot and every 6 hours; it posts one
`SOLEUR_HOST_KERNEL v=1 role=bastion ...` row (no `host=`) to the bastion's own Logs source `soleur-bastion-logs-prd`, with
the token read from `/etc/soleur/bastion-kernel-marker.env` (0600 root) and handed to curl on stdin. Its egress is the
optional Logs row of `bastion-egress.sh` (set `soleur_egress_logs`, root only, tcp/443): a lookup of that one host that
answers nothing, or anything other than public IPv4, empties that set and logs `SKIP:` to the host's journal (nothing ships
it); it degrades only the marker, never the heartbeat.

Read it with the cve-exposure host-state helper (no SSH):

```bash
doppler run -p soleur -c prd_terraform -- bash plugins/soleur/skills/cve-exposure/scripts/host-state.sh
```

The `bastion` row reads, in the order a rollout passes through them:

- `unknown source_marker=source-unreadable read_class=source-not-in-connection`: the source exists but the query connection
  cannot read it yet. Within minutes of the mint this is the vendor's read delay (measured 2026-12-03): read again later.
  If it persists, run `--stage verify` of the #13157 `bootstrap.sh` and follow the `next=` token it prints (the script's
  header lists every token): `verify-again-after-<N>s` is still the delay; `verify-later` is a transient read fault; `owner`
  means the owner decides whether to re-mint the query connection (betterstack-log-query runbook, §"Re-minting the query
  connection"). Other `read_class` tokens:
  `transport` (retry later), `credentials-rejected` (the query credentials; see the `betterstack-log-query` runbook),
  `reader-refusal` or `unparseable` (the reader; nothing on the bastion), `table-not-isolated` (the helper's bastion table
  pin equals the shared or the git-data table; a repository fault in the pins, fixed by a PR, nothing on the bastion),
  `error-row` (the read returned error objects instead of rows; a vendor or reader fault, retry, then treat as
  `unparseable`), `credentials-absent` (the three `BETTERSTACK_QUERY_*` values did not reach the reader: check they
  exist in Doppler `prd_terraform`), `reader-exit-1` (the Doppler token or `doppler run` itself; see the
  `betterstack-log-query` runbook). Any other token (`other`, `source-under-maintenance`, `unclassified`): read again once,
  then take it to the owner. None of them changes another host's row.
- `source_marker=kern,invalid-marker` (on a `stale` row): the NEWEST bastion row fails the grammar while an older one
  passes, so the reading is capped at `stale` and never reads `fresh` from the older row. Treat it like `invalid-marker`
  below: an emitter/reader grammar drift, fixed by a PR.
- `unknown source_marker=decode-failed`: the helper's own decode of the bastion rows failed. A reader fault, nothing on the
  host; run the read again, and if it repeats, open an issue against `host-state.sh`.
- `silent` before delivery: the source is readable and has no report yet. Expected until the owner-gated replace boots a
  host from the template that carries the emitter, and for up to 2 minutes after that boot.
- `unknown source_marker=invalid-marker`: rows with the bastion prefix exist and none passes the grammar. Treat as a fault in
  the emitter or a forged row.
- `fresh` with `kernel_state=observed`: a valid report at most 48 hours old.
- `stale` (the newest valid report is older than 48 hours), or `silent` again after a delivered replace (nothing in the last
  7 days): the emitter stopped delivering. Its cause (exit 75, 78 or 65, or the egress `SKIP:`) sits in the bastion's journal,
  which nothing ships; that is an accepted residual and the page for it is tracked in #13401. The liveness heartbeat stays
  `up` through all of this, so it is no evidence about the marker. The checks, none of them on the host:
  1. Resolve the Logs ingest host through a public resolver (the `logs=` line and loop of "Running" step 1 above). An empty,
     private or non-IPv4 answer is the `SKIP:` cause.
  2. `bash "$(git ls-files '*feat-one-shot-13157-bastion-kernel-marker/bootstrap.sh')" --stage verify` (a read stage; the
     glob also finds it once the spec is archived): the Doppler key `BASTION_BETTERSTACK_LOGS_TOKEN` is present, its length,
     and that the connection still reads the bastion table.
  3. The ingest side, with the bastion's own token (a non-writing request; `INGEST_REFUSED_QUOTA` is the account quota, a
     401 the token):

     ```bash
     url="$(sed -nE 's|^ *bastion_betterstack_ingest_url *= *"(https://[a-z0-9.-]+/)"$|\1|p' apps/web-platform/infra/bastion.tf)"
     doppler run --no-fallback --only-secrets BASTION_BETTERSTACK_LOGS_TOKEN -p soleur -c prd_terraform -- \
       env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c \
       'BETTERSTACK_LOGS_TOKEN="$BASTION_BETTERSTACK_LOGS_TOKEN" BETTERSTACK_INGEST_URL="$1" exec bash scripts/betterstack-ingest-probe.sh' _ "$url"
     ```

  A quota or DNS cause clears without a replace. Otherwise the remedy is the owner-gated replace of "Replacing the bastion"
  (`plan_only=true` first), whose first post reports its cause as `kernel_marker_first_post`.

The first post is attempted once during cloud-init. A failure is the Sentry warning stage `kernel_marker_first_post`; read
it with `scripts/sentry-issue.sh --host-events soleur-bastion --stage kernel_marker_first_post` (read 3 of "Triage of a
page"). Its detail is the unit's `Result` and `ExecMainStatus` (75: the post did not land, from a transport or DNS failure,
an empty egress set or a non-2xx answer; 78: a bad env file; 65: a refused line), the emitter's last journal line, and the
egress `SKIP:` line when there is one; it never fails the boot. A failure to enable the timer is the fatal stage
`kernel_marker_timer`.

## sshd (#12867 PR B)

Design and residuals: the ADR-327 addendum of 2026-12-05. This section holds only the states and the acts. No SSH: every
signal below is read from Sentry, the replace run's summary or the heartbeat monitor.

**States.** bootcmd disables and masks `ssh.socket` on every boot, and masks `ssh.service` while the armed marker
(`/var/lib/soleur/ssh-armed`) is absent. The first boot writes the marker at stage `ssh_listen`, after the host-key proof
passed at `ssh_hostkey`, then unmasks and starts sshd. Every start and reload of `ssh.service` runs the gate
(`bastion-hostkey-proof.sh gate`): marker present, the printed input chain exactly the closed chain (policy drop, then
the loopback, established, DHCP and connector rows, nothing else), and the proof. The drop-in pins the started daemon to
`/usr/sbin/sshd -D` (no `SSHD_OPTS`), so the daemon proved is the daemon served. A refusal writes one word to
`/run/soleur/ssh-gate.verdict`: `not_armed`, `chain_absent`, `gate_env_invalid`, `chain_not_closed`, or a proof word
(`hostkey_count`, `hostkey_mismatch`, `kex_not_pq`, `sshd_t_failed`, `ssh_keygen_absent`). A refused start retries every 10 s with no
start limit, so a refusal that clears (an nftables restart in progress) recovers by itself. `ssh.service`
`Requires=nftables.service`, so it stops when the ruleset cannot load. The only login is `soleur-jump`
(key-only, from the connector holder's private address, port forwarding to tcp/22 on the web hosts and git-data, no shell).

**Not-ready first boot.** Two stages are new; both end in the "Not-ready birth" handling above (power-off, issue,
recovery line):

- `fresh_boot_not_ready_ssh_hostkey`: the host does not serve exactly the Terraform-minted key or lacks hybrid-PQ-first `KexAlgorithms`. `detail` is the proof's
  word (`hostkey_mismatch`, `hostkey_count`, `kex_not_pq`, `sshd_t_failed`, `ssh_keygen_absent`). The template or the key input is wrong; fix it in a PR, then the replace.
- `fresh_boot_not_ready_ssh_listen`: sshd did not come up listening behind the gate. `detail` is
  `result=<unit Result> verdict=<gate word, invalid, or empty>`. A verdict names the gate's refusal (for example
  `chain_not_closed`: the loaded input chain is not the rendered closed chain); an empty verdict means sshd itself,
  or its unmask or enable, failed. Fix in a PR, then the replace.

On either, `on_err` removes the marker, masks `ssh.service` and kills any `soleur-jump` process before it reports, so the
powered-off disk never boots into a listening sshd. The ready event's detail records
`ssh_at_first_bootcmd=socket=<active>/<enabled> service=<active>/<enabled>`: both units as the first boot's bootcmd saw
them, written once per disk. `active` for either unit means sshd could have answered before the ruleset existed (the
first-boot window residual, ADR-327 addendum 2026-12-05). That is a finding for the template, not a page: file an issue
(labels `action-required`, `domain/engineering`) with the replace run's URL, and do not replace for it.

**Heartbeat ssh reasons (later boots).** A beat with a fresh egress stamp becomes a `/fail` when ssh is wrong. The
reason carries its variable part in the token itself (`ssh_gate_<word>`, `ssh_down_<Result>`), unlike
`egress_refresh_stale age_s=<n>`: match on the prefix.

- `reason=ssh_gate_<word>`: the gate refused a start or a reload (the word as above; `ssh_gate_invalid` is an unreadable
  verdict file). It pages whether or not the armed marker exists, so `ssh_gate_not_armed` means something started sshd
  on a host that never armed it. The verdict outranks the unit's state. A refused reload leaves the old sshd serving; a
  refused start retries every 10 s, and the page clears by itself if a retry passes.
- `reason=ssh_down_<Result>`: the marker exists, sshd is not running and no verdict was written (crash, stop, a failed
  dependency), or it is retrying a start that failed outside the gate (`activating` in `auto-restart` with no
  verdict, for example `sshd -t` refusing the config after an upgrade: it retries every 10 s with no start limit).
  `activating` (any other sub-state), `reloading` and `deactivating` send nothing (exit 108).
- An empty `response_content` (if step 5 of "Replacing the bastion" found the body is not kept): the cause is not
  readable from the page. Read 3 cannot help on a later boot (no event), so the only reading is the monitor's state;
  treat it as `ssh_down_unknown` below.

Before a replace for `ssh_gate_sshd_t_failed`, `ssh_gate_hostkey_count`, `ssh_gate_hostkey_mismatch` or `ssh_gate_kex_not_pq` on a later boot,
read the rehearsal's RB and HK rows on `main` (`bastion-runcmd-rehearsal.test.sh` in the latest `infra-validation` run):
these words can follow an openssh upgrade, and a red row there means the new host would fail the same way at
`ssh_hostkey`; land a template PR first. `ssh_gate_chain_not_closed` after an unattended apt run can be an nftables
print-format change rather than tampering: compare the rehearsal's captured chain with the fixture
(`apps/web-platform/infra/fixtures/bastion-hostkey-proof/nft-input-chain.txt`) before the replace.

Otherwise both are recovered by the replace of "Replacing the bastion" on the owner's typed go (`plan_only=true` first);
there is no on-host repair. If `nftables.service` fails at a reboot, sshd stays down by `Requires=` and egress cannot refresh, so the
page is missed beats and then `reason=egress_refresh_stale` ("Heartbeat" above), not an ssh reason.

**Pages expected during a replace.** While a not-ready replace and its revert are in progress, the monitor sees missed
beats until the next ready boot. Those pages are expected: record them on the `action-required` issue boot-verify filed
for the not-ready boot (or on #12867 for a ready PR B replace), and close the mirror's `[ci/betterstack-incident]` P1
issue for each with a link to that issue. Do not act on them separately.

## The jump holder (#12867 J-a)

Design and rulings: the ADR-327 addendum of 2026-12-07 (J-a). This section holds only the acts. No SSH: every reading
below comes from a run's log or summary, a gate run from a session that can read `prd_terraform`, or the Cloudflare API.

**What it is.** `local.jump_holder` in `apps/web-platform/infra/tunnel.tf` names the host that CI's `ssh.` ingress
lands on: a `var.web_hosts` key or `bastion`. It is `bastion` since J-g (#15037); read the line in `tunnel.tf` before you
rely on this. It is a local, not a variable, so only a merged
edit of that line moves it; there is no `TF_VAR_` override (CTO ruling 2026-12-08, D2). A value that is not a role-map
key fails every plan at `local.jump_role_private_ips[local.jump_holder]`. Each merge that changes it needs the owner's
typed go.

**Reading it.**

- Committed: `bash -c 'source scripts/lib/jump-holder.sh && jump_holder_committed .'` prints the holder.
- Committed and live, as DR-1 and C2 read them: `bash -c 'source tests/scripts/lib/jump-holder-gate.sh && jump_holder_verdict .'`
  prints one word on stdout: `clear`, `bastion-committed`, `committed-unreadable`, `bastion-live`, `live-unexpected`
  or `live-unreadable`. Every word but `clear` also prints `jump_holder_verdict: <verdict> cause=<word>` on stderr,
  which names the failing read (`doppler_cf_api_token_rc`, `terraform_output_*_rc`, `tunnel_config_read_rc=<n>`,
  `no_ssh_route`), the committed reader's own reason (`holder_line_refused(<reason>)`), or the live services against
  the holder's address. `tunnel_config_read_rc`: 121 means the read refused before any request (a token or id has the
  wrong shape: fix the input), 120 means Cloudflare answered without success (an expired or under-scoped
  `CF_API_TOKEN`, or a wrong tunnel or account id), 78 means xtrace was on, and any other value is curl's exit code (a
  network fault: re-run). `clear` means the committed holder is a web host
  and every live `ssh.` rule is exactly that host's `ssh://<ip>:22`. It reads `CF_API_TOKEN` from Doppler
  `prd_terraform` and the tunnel ids from `terraform output` of an initialised `apps/web-platform/infra`. A failed read
  is `live-unreadable`, never `clear`.
- In a run: every bridge caller logs `jump_up attempt=<n> reason=<ok|hostkey_mismatch|kex_closed|unreachable> holder=<h> kex=<alg|unknown>`.
  Done is `reason=ok` with `holder=` the committed holder (the `jump_holder` line in `tunnel.tf`). `jump_hostkey_mismatch` means `ssh.`
  lands on a host other than the holder: stop, do not re-dispatch, and treat it as a possible breach (ADR-237,
  [breach-access-log-investigation.md](breach-access-log-investigation.md)) until a cause below is confirmed.
  - The bridge reads the holder from its own checkout, so a run (or a re-run) of a commit from before the last holder
    change is a likely cause, not a proven one: the log does not show the key that was offered. It is confirmed only
    when the failed run's commit is from before that change and a bridge run of `main`'s tip that started after the
    failed run logs `jump_up ... reason=ok`: read the newest such run, or ask the owner for one probe ("Timing" below
    limits probes in the first hours after a flip).
  - While the holder is a web host, read `jump_holder_verdict`. While it is the bastion, that reader prints
    `bastion-committed` before any live read, so read the "Terraform apply" step of the push-apply that carried the flip:
    if the tunnel write did not land, one `manual-rerun` apply; if it did, and the failed run's commit
    contains the flip, merge the standby and keep the triage open.
    Each is the owner's typed go.

### Capturing the bastion pin, and a birth

`apps/web-platform/infra/bastion-ssh-host-key.pub` pins the bastion's Terraform-minted ED25519 host key
(`tls_private_key.bastion_host_ssh`). A precondition on `hcloud_server.bastion` fails every plan that includes the
bastion until the pin equals that key; its message names the capture script. A replace never changes the key (R10,
below), so the pin is captured once per key. Before the first capture the pin holds only its header, and
`bastion-ssh-host-key.test.sh` and any plan that includes the bastion are red by design (the T2 hold). Never fill the
pin with any other key line.

1. **Capture.** From a session that can read `prd_terraform`, after `terraform init` of `apps/web-platform/infra`, the
   agent runs `bash scripts/capture-bastion-host-key.sh --expect-fingerprint <published fingerprint>`. For the key in
   state today the published value is `SHA256:13Vgres8zzS7Zo0Kcz+m+ZUUlFBjFKAZWYDsGrpbwhU` (#12867 comment 7485856633).
   On a live or replaced bastion, the published fingerprint is written by the `Record the bastion pin (server id, host
   key fingerprint, private IP)` step of `bastion-host-create.yml` / `bastion-host-replace.yml` (both in the run summary
   and as `::notice title=bastion-pin::server <id>, fingerprint <fp>, private IP <ip>`) and recorded on the tracking
   issue.
   The script refuses under CI. It prints three fingerprints (`ssh-keygen -lf` of the key it read, `terraform output
   bastion_ssh_host_key_fingerprint`, and the expected value) and writes the pin only when all three are equal.
   Both the init and the script need the state backend's AWS pair in the environment: the script's `doppler-read.sh tf`
   wrapper renames every `prd_terraform` secret to `TF_VAR_*`, so without the pair the console read fails with only
   `console read failed (rc 1, from doppler or terraform)` (2026-12-09, first capture). Wrap both in
   `doppler run -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY -- …`; the init is
   `terraform -chdir=apps/web-platform/infra init -input=false -lockfile=readonly`.
2. **Pin PR.** `bash apps/web-platform/infra/bastion-ssh-host-key.test.sh` must pass. Commit the pin in a PR and merge it.
3. **Re-dispatch the birth (a fresh birth only).** A birth mints a new key, unknown at plan time, so the precondition
   defers to the apply. It fails there, after the key is created and before the server is: the run is red and no
   server exists. Because the precondition stops before `Record the bastion pin` runs, CI has not published the new
   fingerprint yet. After `terraform -chdir=apps/web-platform/infra init -input=false -lockfile=readonly` under the
   `AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY` Doppler wrapper above, read the minted key's fingerprint from Terraform
   state (never `terraform state pull` or `terraform state show`, which dump cleartext state JSON including private
   keys — R3) and post it on the birth tracking issue:

   ```bash
   # Primary: read the root output (required by step 1's three-way check).
   doppler run -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY -- \
     bash scripts/lib/doppler-read.sh tf output -raw bastion_ssh_host_key_fingerprint
   # R3 read-only fallback if the failed apply stopped before writing root outputs
   # (reads only the public key half via terraform console and prints bare SHA256:<43-chars>):
   doppler run -p soleur -c prd_terraform --only-secrets AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY -- \
     bash scripts/lib/doppler-read.sh tf console \
     <<<'trimspace(tls_private_key.bastion_host_ssh.public_key_openssh)' \
     | tr -d '"' | ssh-keygen -lf - | awk '{ print $2 }'
   ```

   `scripts/capture-bastion-host-key.sh` (step 1) unconditionally requires `terraform output -raw bastion_ssh_host_key_fingerprint`
   to be non-empty and equal to both `ssh-keygen -lf` and `--expect-fingerprint`. When the root output is already in
   state, run step 1 with that fingerprint (note plainly on the issue that on a fresh birth this checks state
   self-consistency rather than an independent CI-published value). If the failed apply stopped before writing root
   outputs, step 1 refuses (`the fingerprints differ; nothing written`) until root outputs are populated in state
   (for example via a `-refresh-only` state refresh on the owner's typed go); once populated, run step 1, merge the
   pin (step 2), rehearse the birth again (`plan_only=true`; the commit moved, so copy the new `@<sha>`) and run the
   real birth ("Birth" above). On the re-run the key plans as a no-op, which the birth gate admits (`key_touched`
   counts only update, delete and forget).

### Replacing the bastion: R10 and DR-1

Neither refusal has a bypass.

- **R10, the host key.** `bastion_host_replace_gate` refuses any plan whose action on `tls_private_key.bastion_host_ssh`
  is not exactly no-op, on both arms, recovery included: its per-address table admits the key only as no-op (CTO
  ruling 2026-12-08, D1). The ABORT says `The host key is exactly no-op on this route`. A replace never mints a host
  key. Rotation is #13116's pin-first sequence ("Deliberate host-key rotation" below).
- **DR-1, the jump holder.** `bastion_replace_jump_refusal <pin>`, in the plan step and again at TOCTOU, refuses unless
  `jump_holder_verdict` is `clear`. Pin `none` (recovery) passes without a read. The verdict's cause line comes first;
  the ABORT line names the verdict and its remedy:
  - `bastion-committed`: the committed holder is the bastion. Merge the drain PR (`local.jump_holder` back to a web host) on
    the owner's typed go, wait until that return's holds have ended ("Returning the jump to web-1" below: a green push-apply,
    a probe that prints `holder=web-1 verdict=PASS`, no host-key triage open), check that `jump_holder_verdict` prints `clear`, then rehearse the
    replace again.
  - `bastion-live`: the committed holder is a web host, but the live `ssh.` ingress is still `ssh://10.0.1.70:22`. The
    drain's push-apply has not landed or failed. Read that run; once it is green, read the verdict again.
  - `live-unexpected`: the committed holder is a web host, but a live `ssh.` rule names some other service (the cause
    line prints both). An apply of the tunnel config re-renders the ingress from `tunnel.tf`; once it is green, read
    the verdict again.
  - `live-unreadable`: a read failed; the cause line names which. Fix that credential or read, then rehearse again. Do
    not drain on this verdict alone.
  - `committed-unreadable`: `tunnel.tf` does not hold exactly one `jump_holder = "<web-N|bastion>"` line, indented two spaces
    at the top level of a `locals` block, or the holder names no bridge web target (git-data, a retired host). Fix it in a PR.

### CI-key rotation (C2)

The bastion bakes the CI public key as `soleur-jump`'s authorized key and never re-renders it (ADR-327 addendum
2026-12-05). Rotating `tls_private_key.ci_ssh` while the bastion holds the jump cuts every CI dial through it. C2 is two
calls on the SAVED plan (`tfplan`), never on its JSON. `ci_key_rotation_gate <plan>` runs `terraform show -json` on the
plan itself, grades that JSON and, on a pass, records the plan's sha256. `ci_key_rotation_bound <plan>`, the code line
just before each apply, refuses unless the file still has that sha256. So the plan that is graded is the plan that is
applied. Which applies carry the two calls (and which are guarded by other gates instead), what the gate grades and
every ABORT word are stated once, in the header of `tests/scripts/lib/jump-holder-gate.sh`; the design record is the
ADR-327 addendum of 2026-12-09, "J-a fix round 4". What matters for a rotation: a plan that touches the CI key
(`tls_private_key.ci_ssh`, `terraform_data.root_authorized_keys`, or `terraform_data.root_authorized_keys_web2` deleted,
created or forgotten, or `doppler_secret.deploy_ssh_private_key` changed in any way) or deletes or forgets any part of the bastion passes only on
`clear`. A plan that does neither passes with no live read.

The rotation recipe lives in one place: [ci-ssh-key-rotation.md](ci-ssh-key-rotation.md) (#10582 G1b PR-C retired the
legacy Terraform-minted `tls_private_key.ci_ssh` key; the CI SSH keypair is now minted out-of-band into Tier-B
`soleur-ssh-bridge/prd:DEPLOY_SSH_PRIVATE_KEY` and rolled via 3-stage dual-key overlap across `root_authorized_keys`
and `root_authorized_keys_web2`). The bastion is not in Stage 2: it rolls in step 3 below, through
`bastion-host-replace.yml`.

The input contract, for the JSON the gate's own `show` writes: a plan document has `format_version`. Its
`resource_changes`, when present, is a list. A real zero-change plan has no `resource_changes` key but does have
`planned_values`. A failed `show`, a `terraform show -json` of state (`format_version` only) and any other document are
`unreadable-plan`. A JSON file passed as the argument is refused as `json-argument` before anything runs.

The order is drain, rotate, replace, flip back:

1. **Drain.** Move the holder off the bastion: merge the drain PR on the owner's typed go. Done when
   `jump_holder_verdict` prints `clear` and the holds of that return have ended ("Returning the jump to web-1" below). If the
   holder is already web-1 and no return is in progress, only the `clear` read is needed.
2. **Rotate.** Follow [ci-ssh-key-rotation.md](ci-ssh-key-rotation.md) (Stage A dual-key overlap -> Stage B promote &
   verify -> Stage C shrink). C2 (`ci_key_rotation_gate` + `ci_key_rotation_bound`) passes while drained.
3. **Replace.** "Replacing the bastion" above, so the bastion bakes the new key.
4. **Flip back.** The merge that sets the holder to `bastion` again, on the owner's typed go.

An ABORT reads `::error::ci_key_rotation_gate: ABORT — <verdict>: ...`, then the verdict's remedy, and ends `This apply
has not run.` The verdict words mean what they mean for DR-1 above. The binding's own words (`json-argument`,
`changed-during-show`, `unrecorded`, and `ci_key_rotation_bound`'s `unbound` and `changed`) mean the call site or the
plan file is wrong, not the holder: re-plan, then gate, bind and apply that same file in one run (one job in CI), and never write the record by hand.

### The jump-dial probe

`jump-dial-probe.yml` checks the holder's path end to end. It runs only on dispatch, only from `main`, and is
read-only: `Host jump` first, then each target that is not the holder (with holder web-1: web-2 and git-data). In its
default `arm=holder` it logs in to no target: it reads each target's banner through the jump and checks that the target answers with its pinned
host key, offering no identity. Each dispatch needs the owner's typed go naming the command. No bash-mode bridge caller
(`git-data-cutover.yml`, `workspaces-luks-cutover.yml`, `workspaces-luks-verify.yml`) is dispatched after a change to
the bridge or the holder until the probe prints `verdict=PASS`. After a holder change a `PASS` alone does not release the two
cutovers, and `mode=unfreeze` does not wait for one: "Holds" in "Returning the jump to web-1" below decides.

```bash
SINCE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
HEAD_SHA="$(gh api repos/{owner}/{repo}/commits/main --jq .sha)"
gh workflow run jump-dial-probe.yml --ref main
gh run list --workflow jump-dial-probe.yml --event workflow_dispatch --created ">=${SINCE}" --commit "$HEAD_SHA" -L1 --json databaseId,url
gh run watch <id> --exit-status
gh run view <id> --log | grep 'SOLEUR_JUMP_DIAL v=1 '
```

Done is `SOLEUR_JUMP_DIAL v=1 holder=bastion verdict=PASS targets=4 ok=4` (`targets` counts `jump` too; while the
holder is web-1 it is `holder=web-1 ... targets=3 ok=3`). One line per
host comes before it: `target=jump banner=n/a hostkey=ok kex=<alg|unknown|skipped>`, then `target=<t> banner=ok hostkey=ok kex=<alg|unknown|skipped>`.

- **No `SOLEUR_JUMP_DIAL` line at all.** The probe runs behind the bridge, and the bridge's own setup or jump up-check failed
  first. Read the bridge step's `::error::` line: `verdict=ssh_config_refused reason=kex_pq_unavailable` (the runner's
  local `ssh -Q kex` offered no hybrid-PQ KEX algorithm; `write-ssh-config.sh` refused before writing a config — fix the
  runner image or OpenSSH package, do not dispatch again until fixed), `jump_hostkey_mismatch` (`ssh.` lands on a host other than the
  holder: stop, breach triage per ADR-237), `jump_unreachable` or `jump_kex_closed` with `cause=cf_access_token_<v>`,
  and, for a dead token, `ci_ssh_access_denied` with its remedy (`cf-access-deploy-token-mint.sh --target ci-ssh --rotate-secret`, see [cloudflare-service-token-rotation.md](cloudflare-service-token-rotation.md#ci_ssh-service-token---target-ci-ssh-10582)). With
  `cause=cf_access_token_live` (or `unverifiable`, `unavailable`) the token is not the fault: the jump itself did not
  answer. Dispatch the probe once more after 10 minutes (one typed go; after a flip, "Timing" below limits repeats); a second run with no `SOLEUR_JUMP_DIAL` line
  counts as a `FAIL`.
- **A short login block on the bastion (until #13918 sets the exemption).** `jump_kex_closed cause=cf_access_token_live`
  with `holder=bastion` can be `sshd` refusing `10.0.1.11` or `10.0.1.70` after several failed logins, usually for 16
  to 20 s, at most 10 minutes (upstream OpenSSH defaults, not read on the host). In a
  probe it can also show as `target=jump` with `hostkey=kex_closed`, or a target with `hostkey=jump_refused`; in an apply
  as `forward_down` with a numeric `forward_exit` and a `forward_log:` line containing `kex_exchange_identification`
  (`forward_exit=running` means the login worked: a fault of that target or its path), or as `target_login_failed` with a
  `target_login_log:` line reading `Connection closed by 127.0.0.1 port` or `Connection reset by 127.0.0.1 port`. The jump
  log does not name a block; look there for a burst: four or more `event=failed` from one source within about 5 seconds (the
  `bastion-jump-log-read.sh --since` command under "Proof of both connectors" below). A few spread over a run are normal.
  Six `kex_closed` attempts in a row outlast a usual block, so suspect another fault, but the one repeat is still right. Do not rotate the token, replace the bastion or merge the standby for this alone. Start no other
  bridge job for 10 minutes, then repeat a probe once (typed go). A failed push-apply is repeated by "Not triggers by
  themselves" below, not by a probe. If the repeat fails too, it is not only this block: "Returning the jump to web-1" below
  decides. Waiting clears a block; repeated bad logins start a new one.
- **`verdict=FAIL`.** Read the per-host lines. `hostkey=mismatch` on a target: stop, breach triage. `hostkey=jump_refused`
  on a target is a failure of the jump hop, not of the target. `skipped` means the jump did not pass, so the targets
  were not tried. `unreachable` on a target: dispatch the probe once more after 10 minutes (one typed go). While
  the holder is the bastion, "Returning the jump to web-1" below says when a `FAIL` leads to a return and when a probe
  may be repeated.

`workspaces-luks-verify.yml` also runs on a daily cron (04:41 UTC), which no hold can stop. Dispatch the probe (typed go) as
soon as the SSH stage of a holder change's push-apply is green ("Timing" below), before the next 04:41 UTC cron run (a merge between 00:00 and 04:41
UTC meets the same day's run). A red cron run before the probe has passed is read as a bridge fault first, unless it names a host-key mismatch (breach triage): run the
probe, and judge a `FAIL` by "Returning the jump to web-1" below.

**After a replace of a host the probe dials** (bastion, web-2 or git-data; CTO ruling, 2027-01-01), its SSH rows in
`scripts/encryption-posture-ledger.json` keep their grade, and `pqc_evidence` starts with `[prod-unmeasured]` until a new probe
(owner's typed go) has dialed the new host. Then update the evidence, and the grade if a `kex=` value changed. For web-2 or
git-data that is any later probe; for the bastion it is the probe of the next flip, because a bastion that holds the jump is not
replaced. No extra probe is needed just for this. If the replace changed the KEX settings, the row goes to `classical-exception`
until measured.

### The via-web-2 rehearsal (#12867 J-b1)

`jump-dial-probe.yml` with `-f arm=via-web-2` proves the hop J-b2 will make CI's jump while the committed holder is
still web-1. It writes a second config (`write-ssh-config.sh` in its rehearsal mode) in which `jump` is the bastion,
reached through web-1 (the tunnel landing) and then web-2 (the bastion's one admitted source), and logs in to the
bastion as `soleur-jump`, so it is a real jump use that J-log records. It refuses, dialling nothing, unless
`local.jump_holder` is web-1. J-b1's merge and the first dispatch are one owner typed go naming both commands.

```bash
SINCE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
HEAD_SHA="$(gh api repos/{owner}/{repo}/commits/main --jq .sha)"
gh workflow run jump-dial-probe.yml --ref main -f arm=via-web-2
gh run list --workflow jump-dial-probe.yml --event workflow_dispatch --created ">=${SINCE}" --commit "$HEAD_SHA" -L1 --json databaseId,url
gh run watch <id> --exit-status
gh run view <id> --log | grep -m1 'SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict='
bash scripts/jump-flip-preflight.sh --record-arm <id>   # read-only: the JB_ARM_RUN line J-b2 appends to jump-flip-evidence.md
```

A `--act jb2-merge` run's `connector_census` line reads against the two-holder table in "The tunnel connector" below.

Done is `SOLEUR_JUMP_REHEARSAL v=1 via=web-2 verdict=PASS reason=ok hops=3 targets=3 ok=3`; `ok` counts the targets.
One line per stage comes before it, in order: `stage=via-entry`, `stage=via-web-2`, `stage=jump`, then
`stage=<target> banner=<b> hostkey=<h>` for web-1, web-2 and git-data. The run prints no `SOLEUR_JUMP_DIAL` line, so a
rehearsal PASS is never UF-d's post-flip PASS. Then, at least one J-log `alive` interval after the run, read J-log
(`scripts/bastion-jump-log-read.sh --since <started_at>`): expect `outcome=jump-use reason=none` with every event
inside the run window. A J-log event outside every recorded window goes to `breach-access-log-investigation.md`.

| `reason=` | Meaning | Next act |
| --- | --- | --- |
| `bastion_hostkey_mismatch` | the bastion's served key differs from the pin | stop; breach triage (`breach-access-log-investigation.md`); no retry |
| `hop_hostkey_mismatch` | web-1 or web-2 served a key that is not its pin | stop; breach triage; no retry |
| `bastion_refused` | the bastion refused the login or a forward (nft source, the key's `from=`, PermitOpen, the key) | owner diagnosis from J-log and the monitor; a fix is a replace, then a new dispatch |
| `hop_failed` | the web-1 entry or the web-2 hop failed: not a bastion fault | fix the hop, dispatch again |
| `target_hostkey_mismatch` | a target's key, read from the bastion, differs from its pin | per-target triage; breach triage if the pin did not change |
| `target_unreachable` | the bastion could not reach a target, or it gave no banner | per-target triage, dispatch again |
| `config_refused` | the rehearsal config is not the expected shape | fix the generator |
| `holder_not_web_1` | the committed holder is not web-1 (J-b2 is live) or unreadable | none: the arm is inert by design |

J-b1 stays merged on a `FAIL`: the arm is dispatch-only and nothing else emits its config. At most three dispatches
after a FAIL, each its own typed go. Once J-b2 has merged and the holder is the bastion, a CI SSH failure is recovered
by "Returning the jump to web-1" below.

### Returning the jump to web-1 (the standby drain)

**State since J-g (#15037): the holder is the bastion and #15039 is the way back.** The earlier flip (J-d, #14397) was returned by
#14398 on 2026-12-26. Once #15039 has merged, the next flip needs a new standby PR first; its number then replaces #15039 in the
text and commands below. Keep a branch name that
`DRAIN_BRANCH_RE` in `scripts/jump-drain-keeper.sh` matches, or change that line on `main` first, in its own PR. The keeper runs
from `main`, so a change made in the standby PR itself has no effect: the keeper reports any other name as a missing standby and
does not update its branch.

While the holder is the bastion, one open, non-draft PR stands ready to set `local.jump_holder` back to `web-1`:
#15039, branch `feat-12867-jump-e-drain`. `jump-drain-keeper.yml` finds it by that branch name. A red keeper means the
standby needs repair; it is not a reason to merge it.

**Two rules come before everything below.**

1. **Anything this section does not name: stop, keep the holds, take it to the CTO.** Do not merge, dispatch or cancel on
   a guess. Where the preflight prints "merge the revert" or "stop trigger 4" and this section says otherwise, this section wins.
2. **Never return the jump because of a target's host key.** `target_hostkey_mismatch`, or a probe line with
   `hostkey=mismatch` on any host other than `jump`, is breach triage: the standby would dial the same target again.

**Rebuild the standby at the flip's squash,** while the push-apply is still running. Until then its merge base already
names `web-1`, so merging it leaves the holder on the bastion or conflicts. In the standby's own worktree:

```bash
gh pr edit 15039 --base main
git fetch origin main
git rebase --onto origin/main <final flip head> feat-12867-jump-e-drain
git push --force-with-lease origin feat-12867-jump-e-drain
gh pr diff 15039 | grep -E '^\+  jump_holder +='
```

It is ready when that last line sets web-1 and `jc_green` reads ok in
`doppler run -p soleur -c prd_terraform -- bash scripts/jump-flip-preflight.sh --act post-flip --jb2-pr <flip PR> --jc-pr 15039`,
which needs green checks and a branch level with `main`: any other merge to `main` restarts the checks (recent full CI runs took 33 to 48 minutes). Never
merge it before that. If the rebase conflicts, rebuild the branch from `main` with the four code files as they were before
the flip's squash commit on `main`:

```bash
git checkout <squash>^ -- apps/web-platform/infra/tunnel.tf apps/web-platform/infra/tests/jump-holder-role.tftest.hcl \
  apps/web-platform/infra/web-hosts-generic.test.sh scripts/lib/jump-holder.test.sh
```

**Merging it** is the owner's typed go, `gh pr merge 15039 --squash`. That only puts it in the merge queue: it lands after
one more CI build (usually 35 to 58 minutes, and one more per PR already ahead; do not push to the branch meanwhile), and the jump
moves when the push-apply that follows logs `jump_up ... reason=ok holder=web-1`. Count on about an hour. First check that
no `git-data-cutover` or `workspaces-luks-cutover` run is queued, waiting or in progress; if one is, take it to the owner.
The tunnel write comes before the SSH stage, so the return lands even when every SSH dial fails.

**When to ask for that go:**

1. In the first push-apply carrying the flip, the step "Terraform apply (SSH-provisioned resources, over the bridge)"
   did not conclude `success`, or the log has no `jump_up ... reason=ok holder=bastion`, except the cases below.
2. "Verify tunnel ingress origins are live and origin-relative" is red: that config also carries `deploy.` and `registry.`.
   Except when "Terraform apply" failed and that step's only `::error::` line says the live `ssh.` service is still web-1's.
3. `jump_hostkey_mismatch`, or a probe line `target=jump` with `hostkey=mismatch`, after the tunnel write landed, on a run
   whose commit contains the flip. Open a breach triage as well, with a jump-log read.
4. No probe logged `holder=bastion verdict=PASS` within 1 h of T0; or, after a PASS, a probe fails and its one repeat
   (10 minutes later, typed go) fails too. If the repeat passes, stop probing,
   keep the cutover hold and take it to the CTO: one connector may be broken.
5. A `uf_a_*` or `uf_c_*` item reads `result=bad` after the flip, having read ok in the `jb2-merge` read, and the CTO
   rules that the flip caused it. `unverified` is not bad.
6. In steady state: the `soleur-bastion-prd` heartbeat is down, the jump log stops, the bastion is lost, or a bastion
   replace is about to start.

**Not triggers by themselves:**

- **Evicted by a later push:** read the run on the `main` commit that applied the flip instead.
- **The tunnel still names web-1** (the run failed before "Terraform apply", or a guard inside that step refused, or
  another workflow took its place in the queue): one `manual-rerun` apply (typed go). If that fails too, ask for the standby.
- **The token gate skipped the SSH stage** (`ssh_apply_skip=true`; the bridge never ran): repair the token (typed go; the
  remedy is in "Reverting J-a" below), then one `manual-rerun` (typed go). If it skips again, CTO. A red bridge or
  tunnel-verify step also shows the SSH stage as `skipped`: that is trigger 1, 2 or 3, not this case, except for the login
  block below.
- **A login block in the flip's push-apply** (CTO ruling, 2026-12-31): the tunnel write landed, and the bridge's only error is
  `jump_kex_closed cause=cf_access_token_live`, or `forward_down` with a numeric `forward_exit` and a `forward_log:` line
  containing `kex_exchange_identification`, or `target_login_failed` with a `target_login_log:` line reading `Connection
  closed by 127.0.0.1 port` or `Connection reset by 127.0.0.1 port` (the jump hop itself was refused). Trigger 1 applies to
  `forward_exit=running` and to any other `target_login_failed`, such as `Permission denied` or a close naming only
  `UNKNOWN port`. Wait 10 minutes, then one `manual-rerun`
  (typed go); meanwhile get the standby green. T0 is the rerun's `jump_up` line, and trigger 4 does not count from the red
  run. If the rerun's SSH stage is not green, that is trigger 1. If a host needs an SSH repair now, do not wait: trigger 1.
- **Red only after a green SSH stage** with `jump_up ... reason=ok`: not a flip fault. Fix that step, then one
  `manual-rerun` (typed go). T0 is then the rerun's `jump_up` line, and trigger 4 does not count from the red run.
- **Hung in the SSH stage:** a second `terraform apply` on state that has no lock, so a cancel can leave it half applied.
  CTO first; cancelling is the owner's act.

**Timing.** T0 is the time of the flip's `jump_up ... reason=ok holder=bastion` line, not the time the run went green. The
preflight judges the newest probe, and one that passes later than T0 + 1 h is bad for good. So take one probe (owner's
typed go; the repeat needs its own) inside the hour, as soon as the SSH stage is green. It does not wait for the standby's
checks or for `post-flip` (CTO ruling 2027-01-01). A later red step does not void its PASS: see "Reads after a
`manual-rerun`" below. It may be repeated once, at least 10 minutes later, only if it failed `unreachable` or as a login block shows (`jump_kex_closed
cause=cf_access_token_live` with no `SOLEUR_JUMP_DIAL` line, `target=jump` with `hostkey=kex_closed`, or a target with
`hostkey=jump_refused`) and the repeat can still pass inside the hour. Take no other until `post-flip-after` reads GO, except as "Reads after a `manual-rerun`" allows. That read can be GO only from T0 + 1 h to T0 + 4 h, and needs a session that saved work on each web host since
the merge. Arrange the one on web-1. While web-2 is drained (load-balancer weight 0) and no session was sampled there, the
preflight prints `web-2=N/A weight=0 run=<id> web2_minutes=<n>/<minutes>` in place of its save (CTO ruling 2026-12-31, on #12867),
before the flip and after it. It does so only when web-2 reported in nearly every minute since the time read (`--since` before the
flip, the merge time after it): 30 minutes or more, with at most 10 and 5 percent missing. It also needs that the newest
`cf-lb-overlay` run on production is a drain that ended before that time. Until `post-flip-after` reads GO, dispatch no `cf-lb-overlay` run except a recovery drain.

- **Weight 0 is not a wall** (ADR-068, ruling D1, 2026-11-29): a failover retry, web-1 down, an all-unhealthy pool, a
  relay to a live web-2 lease, or `web1-mgmt-failover.yml` pointing app.soleur.ai at web-2 by DNS (which the drain read
  does not see) can still put a session on web-2. N/A therefore rests on the replication signal showing none.
- **Not seen:** a session shorter than 60 s between two rows; one of up to about 10 minutes inside the missing minutes; a
  weight changed in the Cloudflare dashboard or by a local apply; a deleted workflow run. Also not seen: a weight written by a
  branch copy of `cf-lb-overlay.yml` on another trigger, by another branch workflow, or by a branch dispatch inside a job named
  like a staging arm (each needs repository write access); up to one extra minute from clock skew; and web-2 minutes covered
  only by a canary container during a deploy, or by a log row quoting the reporter line.
- **Your own check, which overrides a printed GO.** The preflight does not look for a run from another branch or event. List
  the runs since the drain that N/A rests on (the `run=<id>` it prints):
  `gh run list --workflow cf-lb-overlay.yml --created ">=<drain run's createdAt>" -L 200 --json databaseId,event,headBranch,createdAt`.
  If one is not a `workflow_dispatch` run on `main`, or there is any other sign of a web-2 weight change, treat N/A as
  unverified, even if the preflight prints `ok`, until the CTO rules again.
- **N/A lapses** 31 days after the drain run was created, or after any later production `cf-lb-overlay` run, cancelled
  and refused ones included; a repeat drain is refused as an empty change set. A recovery drain stays allowed. Until a
  later drain succeeds and the time read is after its end, `uf_b_*` stays `unverified`, the holds stay, and the CTO rules
  what replaces the read.
- **N/A does not show that web-2 can save.** Never use `mode=serve` to get a save: it sends real users there. Serve itself
  is held until web-2's save path is proven (#15072): "Before dispatching `mode=serve`: web-2's save path" in
  [cf-lb-a-record-gaplessness-verify.md](cf-lb-a-record-gaplessness-verify.md).

Missing the window is not a trigger: the CTO rules what replaces the read.

**Reads after a `manual-rerun`** (CTO ruling, 2026-12-23). The preflight reads push runs only, so both acts print STOP; read
the item lines. The rerun must be on a `main` commit containing the flip with its SSH stage a success, and T0 is its
`jump_up` line.

- **An earlier PASS still counts** (CTO ruling, 2027-01-01). A PASS logged after the flip's `jump_up ... holder=bastion` line counts
  for trigger 4 when a later step fails and a `manual-rerun` moves T0. This needs the rerun's own
  `jump_up ... reason=ok holder=bastion` and a green SSH stage. Take no second probe, unless the rerun changed something the dial
  uses: the tunnel config, the Access policy or token, the CI key, a host key, a firewall, or a host the probe dials. Then take one
  new probe (owner's typed go) before the new T0 + 1 h.

- In place of `post-flip` GO: `jc_green`, `uf_a_during` and `uf_c_during` read ok.
- In place of `post-flip-after` GO: one probe logs `holder=bastion verdict=PASS targets=4 ok=4` before T0 + 1 h; then,
  between T0 + 1 h and T0 + 4 h, those three items and `uf_b_during` read ok.
- Any other item that is not ok, except `during_read`, `uf_d` and the `*_after` items, keeps the holds.

**Proof of both connectors.** A dial reaches the bastion through its own connector (`src=10.0.1.70`) or web-2's
(`src=10.0.1.11`), and a green probe does not say which.
`doppler run -p soleur -c prd_terraform -- bash scripts/bastion-jump-log-read.sh --since <merge>` must show an
`event=accept` from each (exit 4 means jump use was found, which is the wanted result); any CI jump counts. With every probe green, a missing source is an unproven path, not a trigger:
keep the flip and the cutover hold, and take it to the CTO after 7 days.

**Holds.** They start at the `jb2-merge` read, or at the owner's go for a return.

- **No `git-data-cutover` or `workspaces-luks-cutover`:** they share no lock with the push-apply, and one that loses SSH
  midway can leave git-data or web-1's `/workspaces` frozen. Ends when `post-flip-after` reads GO and both connectors are proven.
- **No `apply-web-platform-infra` dispatch,** except a `manual-rerun` on the owner's typed go, and no dispatch of another
  workflow in its `terraform-apply-web-platform-host` group. Ends when `post-flip-after` reads GO.
- **After a return** both end when its push-apply is green and a probe (typed go) prints `holder=web-1 verdict=PASS`. If the
  flip's merge is called off before it lands, both end then. Neither ends while a host-key breach triage is open.
- **Recovery is not held,** on the owner's typed go, once no push-apply is running: `git-data-cutover` `mode=unfreeze`
  (its inputs: [git-data-luks-cutover-5274.md](git-data-luks-cutover-5274.md)), if the newest bridge run on a commit with the current holder logs `jump_up ... reason=ok`; the `apply-web-platform-infra`
  target of a lost production host; and `cf-lb-overlay` `arm=ga-pool-update mode=drain`. The last two need no bridge read.
  A lost bastion is trigger 6, not this. With a host-key triage open, take it to the owner and the CTO at once; do not
  wait for it to close.

### Reverting J-a

Use this when, after J-a merges, the first push-apply is red on its SSH stage, or its log lacks `jump_up attempt=` with
`reason=ok holder=web-1`, or lacks `forward_up target=web-2 port=2232` and `target_login_ok target=jump` then
`target_login_ok target=web-2`; or when the probe reads `FAIL` twice (a run with no `SOLEUR_JUMP_DIAL` line counts as
one), or once after a red `workspaces-luks-verify.yml` cron run ("The jump-dial probe" above). The positive lines are
the check: the step's script is echoed into the log, so the absence of `forward_down` proves nothing.

First read the run's `ssh_token_gate` step. With `ssh_apply_skip=true` (the CI-SSH token is absent from `soleur-ssh-bridge/prd`, #7539 / #10582) the bridge
never ran, so a missing `jump_up` line is not a J-a signal: that condition has its own remedy
(`g1b-ssh-trio-bootstrap.sh --stage seed` or `cf-access-deploy-token-mint.sh --target ci-ssh --rotate-secret`, see [cloudflare-service-token-rotation.md](cloudflare-service-token-rotation.md#ci_ssh-service-token---target-ci-ssh-10582)).

Never revert J-a on a host-key mismatch: `target_hostkey_mismatch`, `jump_hostkey_mismatch` or a probe line with
`hostkey=mismatch` means a host answered with a key that is not its committed pin. Stop, freeze merges and run breach
triage (ADR-237). A revert would dial the same host again.

1. Freeze merges to `main`. Nothing else lands until the revert's push-apply is green. Disarm auto-merge on every open
   PR that touches either apply workflow's `paths`: list every open PR with auto-merge armed (`gh pr list --state open
   -L 500 --json number,autoMergeRequest --jq '.[] | select(.autoMergeRequest != null) | .number'`), and for each,
   `gh pr view <n> --json files --jq '.files[].path'` against the `paths` lists in `apply-web-platform-infra.yml` and
   `apply-deploy-pipeline-fix.yml`; then `gh pr merge <n> --disable-auto` each match. Re-arm them after the green watch.
2. Open the revert PR from the merged J-a squash commit (`#13684`, `5071817a3464a23c320ff9c2fb589772dba082e4`):

   ```bash
   git checkout -b revert-ja-13684 origin/main
   git revert --no-edit 5071817a3464a23c320ff9c2fb589772dba082e4
   git push -u origin revert-ja-13684
   gh pr create --title "revert(infra): revert J-a jump-holder (#13684)" --body "Ref #12867"
   ```

3. The revert PR's own push-apply runs the old bridge. Watch it: `gh run watch <id> --exit-status`. Its SSH stage must be green.
4. The pin file `bastion-ssh-host-key.pub` goes with the revert. Re-land it with J-a's re-try, not on its own.

The rehearsal (2026-12-08, branch `feat-one-shot-12867-jump-a`, 15 commits): `git revert --no-commit <merge-base>..HEAD` in a scratch worktree applied with no conflict, and the result was byte-identical to the merge base (`git diff --name-only <merge-base>` empty). The reverted tree is therefore main's own tree, which main's CI already covers. A revert after other PRs have touched the same files — J-log `#13671` (on `bastion.tf`, `model.c4`, the ledger, ADR-327 and `terraform-target-parity.test.ts`), plus dependent post-`#13684` merges (`#13894` C-a, `#13965` PQ KEX, `#13763` J-b1, and `#13764`, which share `write-ssh-config.sh`, `teardown.sh`, `jump-dial-probe.sh`, and their workflows/tests) — will conflict across those shared files; once those PRs have landed on `main`, executing a revert requires reconciling or reverting those dependent changes rather than a mechanical single-commit revert.

## The tunnel connector (#12867 connector PR)

Design and rulings: the ADR-327 addendum "2026-12-07 (#12867 connector PR)". Live since 2026-12-17 (#12867 comment 7821190344). This section holds only the acts. No SSH.

**What it is.** `var.tunnel_connector_holders` (in `apps/web-platform/infra/variables.tf`) names the hosts that run a
cloudflared connector for the one tunnel serving `deploy.`, `ssh.` and `registry.`: exactly one web host, plus
optionally `bastion`. C-a (default `["web-2"]`) ships the bastion's connector code rendered off, so nothing runs on the
bastion. C-b sets `["web-2", "bastion"]`; the bastion starts its connector only at the bastion replace that follows.

**Boot stages when the bastion is a holder.** `cloudflared_install` (before the egress filter loads: pinned `.deb`,
sha256 check), `tunnel_origin_probe` (each origin dialled as the `cloudflared` user) and `tunnel_connector` (the unit
`soleur-cloudflared.service` started, reaching `api.cftunnel.com:443` via the conditional `@soleur_egress_cf_bootstrap`
set refreshed by `bastion-egress.sh` before opening port `7844`, #14823). These are shell stage names: only the probe's pass sends an event (the start rule below). A failure sends one warning,
`tunnel_connector_install`, `tunnel_connector_probe` or `tunnel_connector_start` (whose detail carries `soleur-cloudflared.service` status plus `skip_cf=` from `bastion-egress.service`/`bastion-egress-refresh.service` if `api.cftunnel.com` resolution was skipped), and does not make the boot not-ready. After
an install or a probe warning the unit is stopped and disabled. After a start warning it is enabled and may still come up:
systemd retries it. While it is down the census reads `under_expected`.

**The start rule (#12868).** The connector starts only when the origin behind `deploy.` (`DEPLOY_ORIGIN` in
`/etc/soleur/bastion-connector.env`, web-1's `:9443` today) answers and its TLS handshake verifies. Every other origin on that
host's address (web-1's `:22`, for `ssh.`) must answer too. An origin on another address may be down: a web host that is being
replaced, or the registry, must not keep the bastion's connector off. Every reachable `:9443` must verify; a `:22` or `:5000`
origin is only dialled over TCP. A passing probe sends one event before the unit starts, with the detail `verified=<a,b> reachable=<a,b> missing=<a,b|none>`:

- info, stage `tunnel_origin_probe`: every origin answered (`missing=none`).
- warning, stage `tunnel_connector_degraded`: the connector starts, but the origins after `missing=` were down.
  - First read whether the origin itself is up, from its own signal: for `10.0.1.30:5000` the heartbeats
    `soleur-registry-prd` (the registry reading itself) and `soleur-web-zot-consumer-web-2` (web-2 reading it over the private
    network), each read with the `--status` command under "Heartbeat" and its name. Both up: the registry is up. One up and one down:
    "A zot heartbeat paged" in `betterstack-log-query.md`.
    For a web host's `:9443`: that host's `SOLEUR_WEBHOOK_TLS_HEALTH` rows. A green `registry-zot-inventory.yml`
    run also proves the registry is up. A red one proves nothing: it dials through the same tunnel and can land on the bastion.
  - The origin itself was down: bring that host back. No bastion replace is needed for traffic, because cloudflared dials an
    origin at each request.
  - The origin is healthy and only the bastion cannot reach it: do not replace web-2, because that leaves only the connector
    that cannot reach it. Merge nothing but the fix, and know that a fix under `apps/web-platform/` starts a release itself.
    Then replace the bastion if its rendered config was the cause, and re-run a blocked release with `gh run rerun <run id> --failed`.
  - The bastion does not probe again until its next replace: the probe runs once per server, and a reboot starts the unit
    without it. #12868 PR 2 needs a boot whose record says `missing=none`, so a degraded replace has to be repeated before it.

The Sentry rule "bastion tunnel connector: start warning" emails on the five warning stages (`tunnel_connector_install`,
`_probe`, `_start`, `_id` and `_degraded`). Its mail opens the one issue that all boot stages share: resolve that issue, never
archive it, because an archived issue mails nobody. Read the event itself with read 3 of "Triage of a page" and
`--stage <stage>`. A boot sends its event once and it can be lost (`_id` repeats at every start and daily): with no event for
a boot, the replace run's connector line and the census decide.

- `tunnel_connector_install`: `why=fetch` (the GitHub release did not download), `why=sha256` (the file is not the pinned one:
  compare the version and hash with the release) or `why=dpkg`. After `fetch` or `dpkg` a new replace tries again.
- `tunnel_connector_start`: the unit did not start at the first try. Read the census: a connector that came up later is there.
  If the census does not list it after 10 minutes, take the event's detail to the owner; the web host's connector serves alone.
- `tunnel_connector_id`: the id did not reach us; the connector may well be live, and the census decides that. `why=no_id`: the
  local port gave no readable id. `why=id_send_failed`: the id was read and its send was not confirmed. The next start or daily
  send tries again. A replace run that saw this warning after the id ends not proven. If it repeats daily, act by its cause:
  - `why=no_id`: the identity DSN is not involved. Read the census, then take the event to the owner.
  - `why=id_send_failed`: no HTTP 200 came back, so the id may or may not be stored (the `sent-id` command under "Replacing the
    bastion" reads it). The likely causes of a daily repeat are a revoked key or a rate limit of the `bastion-identity` project;
    no reader in this repository shows either, so take it to the owner. Replace the bastion only if the DSN baked into it
    (`bastion_identity_dsn` in `bastion.tf`) must change.

The `tunnel_connector_probe` warning's `detail` tag carries the probe's `why=` (`bastion-connector.sh probe`, #13782 D4):

- `why=not_installed`: no `cloudflared` binary; the `tunnel_connector_install` event of the same boot says why.
- `why=no_origins`: the nft file has no connector origin row. Check `bastion_connector_origins` in `bastion.tf`, then replace
  the bastion.
- `why=no_ca`: `/etc/soleur/webhook-tls-ca.pem` is missing or unreadable, so the render did not write the `deploy.`
  trust anchor (`bastion_webhook_tls_ca_b64` in `bastion.tf`). Check that `bastion` is in `var.tunnel_connector_holders`,
  then replace the bastion. The file is written only at boot.
- `why=bad_ca`: the anchor is not exactly one certificate, does not parse, is a CA certificate, or expires within a
  day. It comes from `tls_self_signed_cert.webhook_tls` (`webhook-tls.tf`). Fix that certificate, then replace the bastion.
- `why=tls_unverified <ip>:9443`: a TLS 1.3 handshake to that origin, run as the `cloudflared` user and verified against
  the anchor, failed after TCP connected. That web host's `:9443` terminator refuses TLS 1.3 or serves another certificate. Read that host's health rows
  first (`betterstack-log-query.md`, "Querying `SOLEUR_WEBHOOK_TLS_HEALTH`", with that host's `host_name`). If it is not healthy, repair
  it first by that runbook, which decides by `fetch_rc` ("When `fetch_rc` is 93 or 94", else "No-SSH reinstall") and forbids a
  reinstall in some cases. A bastion replace before that fails on the same origin. If it is healthy, the bastion's anchor is stale: replace the bastion to render the current one.
- `why=no_deploy_origin`: `DEPLOY_ORIGIN` is empty, is not a `:9443` address, or is not in the nft origin set. Nothing was
  dialled. Check that `bastion_deploy_origin` and `bastion_connector_origins` in `bastion.tf` and
  `bastion-connector-origins.lock` match the deploy origin in `tunnel.tf` (`web-1:9443`), then replace the bastion.
- `why=unreachable <origins>`: an origin on the address of `deploy.`'s host (web-1's `:9443` or `:22`) did not accept TCP. The list names every origin that was down, so
  the others in it did not stop the connector on their own. Bring web-1 back, then replace the bastion.

**Which connector is the bastion's.** The bastion sends its connector id (event stage `tunnel_connector`, detail
`connector_id=<id>`) on every cloudflared start and once a day, to the infra-only Sentry identity project whose DSN no
client bundle carries (anyone holding the public web-platform DSN could forge an event there). That DSN is not secret either:
the Tier-A Sentry tokens can read it, so an event here can be forged too, and the replace guard below compares the events
with each other instead of trusting one. A failed id read or
send sends the warning `tunnel_connector_id`. The id changes on every start, so always read the latest one. A live connector whose
`conns[].client_id` equals it is taken for the bastion's, and the other live one for the web host's.

**Reading the census.** The `connector_census` job of `scheduled-inngest-health.yml` (every 15 minutes) logs
`SOLEUR_ORIGIN_HOST_CHURN verdict=<v> count=<n> version_verdict=<vv> below_floor_conns=<b_n> unreadable_conns=<u_n> pqc_verdict=<pv> pq_connectors=<pq_ok> non_pq_connectors=<pq_miss> unreadable_pq_connectors=<pq_un> tunnel=<id>`
(against the expected count in `tunnel-connector-holders.lock`) and one `... connector ... client_id=<uuid>` line
per live connector. Read the next scheduled run's log (`gh run list -w scheduled-inngest-health.yml`, then
`gh run view <id> --log`); do not dispatch it for a read, because that workflow also restarts Inngest when it is
unhealthy.

**Activation (after C-b merges; each step is the owner's typed go naming the exact command).**
Done 2026-12-17 (#12867 comment 7821190344); kept as the record.

0. J-b2 is on `main` (CTO ruling R10: C-b's activation does not run before J-b2).
1. If the bastion holds the jump, merge J-c first and confirm the live `ssh.` rule names web-1 (DR-1 refuses the replace
   otherwise).
2. Run a `plan_only` bastion replace from `main`, then the real one ("Replacing the bastion" above).
3. Boot-verify reads READY. Then, over the run's window, `scripts/sentry-issue.sh --host-events soleur-bastion` with
   `--stage tunnel_connector_install`, `--stage tunnel_connector_probe`, `--stage tunnel_connector_start` and
   `--stage tunnel_connector_id` returns no row, and the identity project holds a `tunnel_connector` event whose detail
   is `connector_id=<uuid>` for the new server's id. A warning row means: revert C-b, then replace.
4. The after-read: census `verdict=ok count=2 version_verdict=versions_ok pqc_verdict=pq_strict pq_connectors=2 non_pq_connectors=0`
   with the bastion's latest sent id among the live ids, `paused=false status=up`, and the
   dials, 10 runs each, dispatched one at a time on main: `ssh.` by `jump-dial-probe.yml`, `registry.` by
   `registry-zot-inventory.yml`, `deploy.` by `canary-status.yml`. A `canary-status.yml` run counts only if it concludes
   `success` and its log has a line beginning `sandbox_canary={`. Record the result on #12867. A failure means: revert
   C-b, then replace.

**Census pages.** `under_expected` (fewer live connectors than holders) is expected between C-b's merge and the
activation replace, and the census keeps one issue open until then. At any other time compare the live ids against the
bastion's latest sent id to see which holder's connector is missing. Do not rotate the tunnel token as a first step.

**The drain.** There is no watchdog. To take the bastion out of the connector set, revert C-b and run a bastion replace.
Just before that replace the census must list two distinct live ids, one of them the bastion's latest sent id. Otherwise stop
and replace neither host; only if web-2's connector is not running, restore it ("Restoring web-2's connector" below). With the
lock at 1 a lone bastion connector reads as `ok`, so nothing pages, and when the bastion has no sent id in 72 h the guard passes
a replace of either host, also of the one that holds the only live connector.
Before that replace, wait for in-flight deploy dispatches and `cf-tunnel-registry-bridge` callers to end
(`gh run list --status in_progress` for `iron-proxy-image-mirror.yml`, `infra-validation.yml`, `reusable-release.yml`,
`registry-zot-inventory.yml`, `build-inngest-config-bundle.yml`, `build-inngest-bootstrap-image.yml` and
`apply-web-platform-infra.yml`): the replace stops the bastion's connector with a 30 s grace, and new requests go to the
web host's connector.

**The replace guard (F8).** No replace may take down the sole live connector. Both replace routes, and every apply of a
saved plan in this root that deletes the bastion or a web host, run it before the apply; it prints one `ABORT —` line
naming the verdict. Rehearse with `plan_only=true` (the guard runs in the plan step; the apply is skipped). In this table
"re-dispatch" means a rehearsal first: a real web host replace that passes the guard goes straight on to the apply. Verdicts:

| Verdict | Meaning | Remedy |
|---|---|---|
| `CENSUS UNREADABLE` | The tunnel's connections did not read (the cause line names CF token, tunnel ids or HTTP) | A cause that the line says curl retries: wait, re-dispatch. HTTP 401 or 403: the Cloudflare token is wrong or lacks scope, fix it. Otherwise fix that read, re-dispatch |
| `CENSUS UNREADABLE: a listed entry has no conns array` | Fewer than two other connectors are live, and whether that entry is live is unknown | Re-dispatch. If it repeats, bring a second connector live, or, for a bastion replace only and only when every live entry shows a full `client_id`, "Powering the bastion off to pass the guard" below, with its check run for each of those ids. Otherwise take it to the owner |
| `CENSUS UNREADABLE: two or more live entries but fewer than two readable client_ids` | They may be one connector listed twice | Re-dispatch. If it repeats, take it to the owner: the power-off's check needs the full id of every live entry |
| `CENSUS UNREADABLE: every listed connector is disconnected` | Cloudflare still lists connectors that were cut (`is_pending_reconnect`). That is not zero connectors | Wait 10 minutes, re-dispatch. If it repeats, take it to the owner |
| `HOLDERS LOCK UNREADABLE` | `tunnel-connector-holders.lock` has no single count line | Fix the lock on `main` |
| `BASTION ID UNREAD` | One live connector, and the bastion's id, or what it is compared with, did not read or cannot be ordered against the census (the cause line names which; `servers_2` means two `soleur-bastion` servers: "Lost state" above, take it to the owner) | `sent_after_census`, `start_after_census` (the live connector started after the census began), `columns_missing`, `event_projection_failed`, `clock_unread` or `start_or_created_unread` (a start of the live connector, or the bastion server's status or creation did not read): re-dispatch, and if it repeats take it to the owner. `page_full`: 100 or more ids in 72 h, so the bastion's connector is most likely restarting in a loop, or someone forges events; "Powering the bastion off to pass the guard" below. `page_full` on a line that says "90-day": take it to the owner. Any other cause: fix that read, re-dispatch |
| `IDENTITY UNREADABLE` | One live connector without one readable `client_id` | Re-dispatch once the census lists it |
| `IDENTITY UNKNOWN`, bastion replace | Two or more committed holders, one live connector, no bastion id in 72 h, and the connector did not provably start before this server was created (the line prints `created` and `run_at`): it may be the bastion's own, with its sends lost | With `created unread`, first re-dispatch: `cause=hetzner_read` is a failed Hetzner read, fix it; `cause=server_unreadable` is an answer without that server, its status or its creation time, and if it repeats take it to the owner. Then bring a second connector live, or wait for the bastion's daily send; else "Powering the bastion off to pass the guard" below |
| `IDENTITY UNKNOWN`, web host replace | Two or more committed holders, one live connector, no bastion id in 72 h, and the current bastion server did not send the live id in 90 days: the live one is the web host's by elimination | First read why no id came: the current bastion server's `tunnel_connector_install`, `_probe`, `_start` and `_id` warnings, and fix the cause they name ("The tunnel connector" above has the remedy for each; no warning proves nothing). Otherwise wait for the bastion's next daily send, then re-dispatch. If none comes, rehearse a bastion replace (`plan_only=true`): the guard passes it when the bastion is off or was created after the live connector started. Then the real replace, only if the rehearsal's PASS line says "is off" or "started before this server was created"; each dispatch needs the owner's typed go. Re-dispatch the web host once the census shows two connectors. If it refuses too, "When every route refuses" below |
| `IDENTITY UNKNOWN ... no soleur-bastion server exists` | A web host replace with two or more committed holders and one live connector, which is taken to be the web host's | Rehearse a bastion replace with `expected_bastion_server_id=none` and `plan_only=true` ("Replacing the bastion" above), then the real replace; each dispatch needs the owner's typed go. Re-dispatch the web host once the census shows two connectors |
| `IDENTITY STALE` | The bastion's last sent id is not live, and the live connector did not start more than 120 s before that send (or a start time did not read) | Wait for the bastion's daily send, or for the census to show a second connector. No send within 25 h: the bastion or its sends are down, and waiting longer does not help: "Powering the bastion off to pass the guard" below, with its proofs. Once its last id is 72 h old the verdict becomes `IDENTITY UNKNOWN`; follow that row |
| `IDENTITY CONTRADICTED` | The sent ids contradict each other, or what Hetzner and Cloudflare report. Bastion replace: this bastion server sent the live id, but its latest sent id is another one. Web host replace: this server sent another id after the live connector started, or Hetzner reports that server off. Either: the live connector is older than the bastion server. One of these events may be forged, so nobody knows whose connector is live | Replace neither host (the exceptions are in the paragraph named below), and do not restart the live connector to clear this. Rehearse again (`plan_only=true`) after 10 minutes. On a bastion replace, the bastion's own restart can cause this, when its old id's send arrives last: its next daily send (within 25 h) then ends it, and the next dispatch says `SOLE LIVE CONNECTOR`; follow that row. If it repeats, re-dispatch once the census shows two live connectors: the guard then needs no event. Otherwise "When IDENTITY CONTRADICTED repeats" below, then the owner |
| `SOLE LIVE CONNECTOR` | The target's connector is the only live one | If the other holder's connector may be running, replace neither host and take it to the owner: a send can be lost and an event can be forged. Otherwise bring the other holder's connector up first (the refusal names the dispatch). On a web host replace, two facts that no event can forge show that the bastion serves nothing through the live connector: Hetzner reports `soleur-bastion` `off` (Cloudflare may list its old connector for several minutes), or the live connector's `run_at` is earlier than that server's `created`. On a bastion replace the guard reads no such fact about `web-2`: if in doubt, take it to the owner. With `cause=start_or_created_unread` above the refusal the connector's age was not judged: re-dispatch first |

The guard's `target=... live=...` line: `live` counts distinct connectors (`unknown`: the ABORT line says why). `serving` and
`pending` count listed entries, live and cut; an entry without conns is in neither. `unmarked` counts the conns that carry no
`is_pending_reconnect` mark: above 0, Cloudflare may no longer send the mark, and a cut connector would then read as live.

The guard's `run_at` line gives each listed entry as `<first 8 characters of the id>=<start>`. A `?` in the place of the id is
an entry without one readable `client_id`. It may be the live connector listed a second time, with a later start, so the guard
does not trust the start it did read: a bastion replace then prints `run_at unread`, and a web host replace refuses with
`BASTION ID UNREAD` (`cause=start_or_created_unread`). Re-dispatch once the census shows an id for it.

After any of these refusals the run summary's "next dispatch" line repeats the refused replace: do not copy it until
the remedy holds.

**A pass that rests on sent ids.** Rehearse every bastion or web host replace first (`plan_only=true`), also when nothing
refused before, and read the guard's line before you ask for the real one. A PASS line that says "This rests on sent ids" can come from
one forged event. The go request for the real replace then says: "The guard passed on sent ids. If one is forged, this takes
`deploy.`, `ssh.` and `registry.` down."

**Restoring web-2's connector.** Only if it is not running: if it may be, replace neither host and take it to the owner. There is no route that restarts it: a new web-2 brings a new connector. This destroys an app
host, so follow `web-host-replace.md`, not this paragraph alone. If web-2 serves, drain it first: otherwise every live agent
session on it stops and uncommitted work on it is lost. The drain (`cf-lb-a-record-gaplessness-verify.md` has its details):

```bash
gh workflow run cf-lb-overlay.yml --ref main -f arm=ga-pool-update -f mode=drain -f confirm=UPDATE-GA-LB-POOL -f reason='<why>'
```

After the replace, do its "After replacing web-2" section in the same session, also at weight 0: the old address can go to
another Hetzner customer. Each dispatch needs the owner's typed go. The rehearsal:

```bash
gh workflow run apply-web-platform-infra.yml -f apply_target=web-host-replace -f web_host_key=web-2 \
  -f confirm=REPLACE-web-2 -f image_tag=<vX.Y.Z> -f reason='<why>' -f plan_only=true
```

The real run is the same command with `-f plan_only=false`; with `true` it changes nothing. The same guard judges it: it passes
when no connector is live, or when the sent ids name the bastion's as the one that is: the bastion's latest sent id is the live
one, or, with no id in 72 h, that the current bastion server sent exactly the live id within 90 days. In both cases three more
things must hold: that server sent no other id after the connector started, the connector started after the server was created,
and Hetzner does not report the server `off`. The web-2 replace is itself refused at
`IDENTITY UNKNOWN`, `IDENTITY CONTRADICTED`, `IDENTITY UNREADABLE`, `BASTION ID UNREAD`, `HOLDERS LOCK UNREADABLE`, `SOLE LIVE CONNECTOR` for web-2 and
every `CENSUS UNREADABLE`; there, clear that verdict's cause first.

**When every route refuses.** The bastion is on, its id sends fail, the live id was never sent or was last sent more than 90
days ago, the bastion replace rehearsal refused too, and neither proof of the power-off below holds. The same goes for a web
host replace whose `BASTION ID UNREAD` (`page_full`) or `IDENTITY UNREADABLE` does not clear while neither proof holds. An
`IDENTITY CONTRADICTED` that repeats has its own paragraph, next. The connector keeps serving: replace nothing, and power nothing
off without the owner's go. The owner may accept the trial under "When neither proof can hold" below, but not on `IDENTITY CONTRADICTED` (the check prints `NOT SHOWN`) or
`IDENTITY UNREADABLE` (the check needs the live connector's full `client_id`, so power nothing off until the census lists it).
Take it to the owner, with the reason the id sends fail (the `bastion_no_identity_72h` row below).

**When IDENTITY CONTRADICTED repeats.** Leave the live connector running, and replace nothing unless one of these states holds.
In each, a replace passes on facts that no event can forge:

- Two live connectors, or none: either replace.
- Hetzner reports the bastion `off`: a bastion replace only. If the refusal itself says so, this is the way out, and "replace
  neither host" gives way to the rehearsal below.
- The live connector started before the bastion server was created, and that server sent no id in 72 h: a bastion replace only.

To test the last two, rehearse the bastion replace (`plan_only=true`, "Replacing the bastion" above). Run the real one only if the line on which the rehearsal
passes says "is off" or "started before this server was created"; each dispatch needs the owner's typed go. Re-dispatch a web
host replace once the census shows two connectors.

Outside these states no act in this runbook clears the refusal. The power-off and its trial are closed, because their
check prints `NOT SHOWN`, and the guard has no override. Do not cause one of these states to get past the guard, do not restart
the live connector, and do not delete events in Sentry.

The verdict can also end by itself, for example when the contradicting event is 90 days old. That is no proof: a genuine event
ages out as well as a forged one, and an event that names a restarted connector can be forged too. Rehearse again. If it
refuses under another name, follow that row; if it passes, "A pass that rests on sent ids" above applies.

Take these read-only facts to the owner:

1. The whole refusal line: it names the ids (first 8 characters) and the times it has.
2. The sent ids with their times and server ids: the list that the check under "Powering the bastion off to pass the guard"
   prints first. Run it with the live connector's full `client_id` and its start (fact 3); `NOT SHOWN` is expected here, only
   the list counts. The bastion sends an id at each connector start and once a day; a forged id often has single rows, but a
   forger can copy the pattern.
3. The live connector's `opened_at` (`cloudflare-readonly.sh tunnel-connections`) and the bastion server's `created` (read 2
   of "Triage of a page"). A connector older than the server is not that server's.
4. The `connector_census` logs around each sent time ("Reading the census"). They come from Cloudflare, not from events. An id
   that no run lists around its own sends was probably never a live connector, unless it lived for less than 15 minutes. That
   does not make its event the forged one: a bastion connector that never reached Cloudflare is not listed either, and an event
   that names web-2's connector carries an id that is listed.

These facts help the owner to judge which event is forged; they do not make the guard pass. The owner may decide to treat a
forged event as a leaked Sentry token or DSN, or to ask for a reviewed change to the guard on `main`. Record the case on #14331.

Design: the ADR-327 addendum and `tests/scripts/lib/bastion-host-replace-gate.sh`'s F8 header.

**Powering the bastion off to pass the guard.** A bastion replace passes when Hetzner reports the pinned server `off`,
whatever the ids say, because an off server runs no connector. The power-off is a production act: it needs the owner's typed
go on the exact command. If the bastion's connector is the only live one, it takes `deploy.`, `ssh.` and `registry.` down.
So the live connector must be shown to be web-2's first. One of these two proofs must hold:

1. It started before the bastion server existed: its `run_at` or `opened_at` is earlier than the server's Hetzner `created`.
   The refused run's log prints `run_at` and `created` as epoch seconds (`date -ud @<n>` converts them). `opened_at` is
   RFC 3339, from `doppler run -p soleur -c prd_terraform -- plugins/soleur/scripts/cloudflare-readonly.sh tunnel-connections`.
   If the log says `created unread`, read 2 of "Triage of a page" prints it.
2. Its full `client_id` is in the logs of two `connector_census` runs at least 24 h apart ("Reading the census" above), and
   in both the bastion's latest sent id (the check below lists them with their times) was a different id that was also live. The runs are 15 minutes apart, so list enough
   of them: `gh run list -w scheduled-inngest-health.yml --limit 150 --json databaseId,createdAt`.

And all of these must hold:

- No `soleur-bastion` sent the live id in 90 days. This read-only check must print `SHOWN`; any other output is not an answer. It
  first lists the newest 100 sent ids (time, server id, connector id) for proof 2. Its second argument is the live connector's
  start in epoch seconds (the refused run's `run_at`, or `date -ud <opened_at> +%s`), or the word `proof1` when proof 1 above
  holds. The control is the OLDEST sent id the 90 days still hold: with no send from before the live connector started, "never
  sent" would only mean that the record begins too late. `scripts/sentry-issue.sh` cannot read these events: it is pinned to
  the web-platform project.

  ```bash
  doppler run --no-fallback --only-secrets SENTRY_ISSUE_RO_TOKEN -p soleur -c prd_terraform -- bash -c '
    set -o pipefail
    source scripts/lib/bearer-curl.sh
    ev() { bc_curl bastion-sent-ids "Authorization:Bearer :SENTRY_ISSUE_RO_TOKEN" -- -sS --fail-with-body --max-time 20 \
      "https://de.sentry.io/api/0/organizations/jikigai-eu/events/?query=project%3Abastion-identity%20stage%3Atunnel_connector%20host_name%3Asoleur-bastion$1&statsPeriod=90d&dataset=errors&per_page=$2&sort=$3&field=timestamp&field=stage&field=host_name&field=host_id&field=detail"; }
    live=$1; [[ "$live" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || { echo "not a full id"; exit 1; }
    start=$2; [[ "$start" =~ ^([1-9][0-9]{9}|proof1)$ ]] || { echo "the second argument is the start in epoch seconds, or proof1"; exit 1; }
    ev "" 100 -timestamp | jq -er ".data | arrays | .[] | [.timestamp, .host_id, .detail] | @tsv" || { echo "no sent id read: NOT SHOWN"; exit 1; }
    old=$(ev "" 1 timestamp | jq -er ".data[0] | [.timestamp, (.detail | capture(\"connector_id=(?<i>[0-9a-f-]{36})\").i)] | @tsv") && t=$(date -ud "${old%%$(printf "\t")*}" +%s) || { echo "no oldest sent id: NOT SHOWN"; exit 1; }
    known=${old##*$(printf "\t")}
    c=$(ev "%20detail%3A%22*$known*%22" 100 -timestamp | jq -er ".data | arrays | length") && n=$(ev "%20detail%3A%22*$live*%22" 100 -timestamp | jq -er ".data | arrays | length") || { echo "a read failed: NOT SHOWN"; exit 1; }
    echo "control rows=$c live rows=$n oldest send=$t live start=$start"
    [[ "$start" == proof1 ]] || ((t < start)) || { echo "the record begins after the live connector started: NOT SHOWN"; exit 1; }
    if ((c > 0 && n == 0)); then echo SHOWN; else echo "NOT SHOWN"; exit 1; fi' _ <live client_id> <its start in epoch seconds | proof1>
  ```

  `SHOWN` and proof 2 rest on sent ids, and those events can be forged; proof 1 rests only on Cloudflare's and Hetzner's
  times. Prefer proof 1, and tell the owner in the go request when only proof 2 holds.

- Just before the power-off, `doppler run -p soleur -c prd_terraform -- plugins/soleur/scripts/cloudflare-readonly.sh tunnel-connections` still lists that id, and a `canary-status.yml` run on `main` concludes `success` with a line beginning `sandbox_canary={`.
- The jump is on web-1 ("The jump holder" above), and no deploy or registry run is in flight ("The drain" above).

**One go, before anything is sent.** The owner's typed go names the power-off, the power-on (repeated until it prints `success`) and the `canary-status.yml` dispatches before the power-off, after it and after a power-on. The power-on then waits for nobody. The command, with `poweroff` or `poweron` and the server id:

```bash
doppler run --no-fallback --only-secrets HCLOUD_TOKEN -p soleur -c prd_terraform -- bash -c '
  source scripts/lib/bastion-boot-verify.sh || exit 1
  api() { _bbv_call "$1" "https://api.hetzner.cloud/v1/$2" | head -n -1; }
  [[ "$(api GET "servers/$2" | jq -r .server.name)" == soleur-bastion ]] || { echo "not soleur-bastion, or unread: nothing sent"; exit 1; }
  a=$(api POST "servers/$2/actions/$1" | jq -er .action.id) || { echo "$1: no action id, state unknown"; exit 1; }
  for _ in {1..20}; do s=$(api GET "actions/$a" | jq -r .action.status); [[ "$s" == success || "$s" == error ]] && break; sleep 3; done
  echo "$1 $2: $s"; [[ "$s" == success ]]' _ poweroff <server id>
```

**After it.** When it prints `success`, dispatch `canary-status.yml` at once. A `success` run with the `sandbox_canary={` line proves that another connector serves: go on to the replace. A listed id proves nothing, because Cloudflare lists a cut connector for several minutes. Power on at once if the power-off was sent but did not print `success`, if the id is gone from `tunnel-connections`, if that run ends any other way, or if there is no success 5 minutes after the power-off was sent.

**After a power-on.** Its `success` means that Hetzner started the server, not that the tunnel is back. If it prints anything else, send it again; after three tries the owner powers the server on in the Hetzner console. Then dispatch `canary-status.yml` until one run is a `success` with the `sandbox_canary={` line: until then `deploy.`, `ssh.` and `registry.` may be dark. How long the boot takes is not measured. No such run 10 minutes after the power-on: take it to the owner at once.

**When neither proof can hold** (web-2's connector restarted after the bastion died): the owner may accept a trial. Every condition in the list above still holds, and the live id is not the bastion's latest sent id. The go request says: "If this connector is the bastion's, `deploy.`, `ssh.` and `registry.` stop for about 5 minutes plus the bastion's boot. The sent ids that speak against it can be forged." The steps are the same. If the trial ends in a power-on, do not repeat it: take it to the owner.

If any condition is missing, do not power the bastion off. Never restart it to get the evidence. Take the check's output to the owner, with the reason its id sends fail (the `bastion_no_identity_72h` row below). `live rows` above 0 proves nothing by itself, since an event can be forged: replace neither host, see "When IDENTITY CONTRADICTED repeats". `no sent id read`, `no oldest sent id`, `the record begins after` or `control rows=0` proves nothing either way.

**The preflight census (`jump-flip-preflight.sh`, two holders).** With committed holders {bastion, web-2}, the
`connector_census` item of `--act jb2-merge` attributes both live connectors: the bastion's by its latest identity event
for the current READY bastion server, web-2's by elimination (ADR-289 Addendum 2026-12-21). It is read-only, and every
line below makes the verdict `STOP`. Run the preflight again after the remedy; never override a line.

| Evidence | Result | Meaning | Remedy |
|---|---|---|---|
| `live=<n> expected=2 holders=bastion,web-2` | bad | A connector is missing or extra; the line does not say which holder's | Hold for the owner (no agent remedy): attach the line's `client_ids` and `opened_at` to the hold |
| `name more than one web host` / `want bastion,web-2` | bad | The committed holders on `main` are not {bastion, web-2} | Hold for the owner: the committed set changes only through a reviewed PR to `tunnel_connector_holders` and the lock |
| `connector rows unreadable` | unverified | The tunnel-connections answer did not parse into connector rows | Run the preflight again; if it repeats, read the census ("Reading the census" above) |
| `client_ids not distinct` | unverified | Two live entries share one id (Cloudflare API anomaly) | Run the preflight again |
| `bastion_replace_not_ready run=<id>` | bad | The latest bastion replace or birth did not report READY, or may have applied and gave no usable verdict (cancelled, timed out); only a newer READY replace or birth clears it | "Recovering a failed replace" above; for a birth "Partial birth" or "Not-ready birth" |
| `bastion server id unread: <reason>` | unverified | The READY run or its server line did not read; `Better Stack query credentials not in the environment` means the run had no Better Stack query credentials | Run under the header's `doppler run` line; any other reason: run again, and if it repeats, hold for the owner |
| `SENTRY_ISSUE_RO_TOKEN not in the environment` | unverified | The identity read has no credential | Run under the header's `doppler run --only-secrets` line, which names it; if it is set there, Doppler `prd_terraform` lacks it: hold for the owner |
| `identity reader refused` | unverified | xtrace or allexport was on after the guard lib loaded | Run without `-x`; if it repeats, the guard lib turned on allexport: take it to the owner |
| `identity reader unavailable` | unverified | `tests/scripts/lib/bastion-host-replace-gate.sh` or its `_bhrg_cg_sent_id` is missing in the checkout | Update the checkout to `main` |
| `bastion identity read failed cause=<word>` | unverified | The Sentry read failed | `http_000`: no egress to Sentry; on a host that needs a proxy, run from a host with direct egress (the reader strips proxy settings). `http_401` / `http_403`: the token is invalid or lacks scope: hold for the owner. `page_full`: 100 or more identity events in 72 h, so the bastion's connector is restarting repeatedly, or someone forges events: read the four stages of the `bastion_no_identity_72h` row, then take it to the owner. `columns_missing`: a returned event lacks a column: run again; if it repeats, hold for the owner. `SENTRY_ACTIONS_RO_TOKEN_unbound`, `bearer_curl_unloaded`, `mktemp_failed`, `server_id_malformed`, `event_projection_failed`, another `http_<code>` or `unknown`: run again; if it repeats, hold for the owner |
| `identity reader output malformed` / `bastion identity event time unreadable` | unverified | The reader's answer did not parse | Run again; if it repeats, the guard lib changed: take it to the owner |
| `bastion_no_identity_72h` | bad | The bastion sent no connector id in 72 h | `scripts/sentry-issue.sh --host-events soleur-bastion --stage <stage>` for `tunnel_connector_install`, `_probe`, `_start` and `_id`; a warning row names the failure; no row: take it to the owner |
| `bastion_identity_stale` | bad | A live connector started after the bastion's last send | The later connector may be the web host's after a restart, with the bastion's connector down: first read the four stages of the `bastion_no_identity_72h` row (a warning row: take it to the owner). No warning row: wait for the bastion's daily send (up to 25 h), then run again |
| `bastion_sent_id_not_live` | bad | The bastion's latest id is not live, and no live connector started after it | The bastion's connector is down: read the same four stages, then take it to the owner |

An `ok` line prints `bastion=<id8>` and `web2_by_elimination=<id8>` with both `opened_at` times. The second id is
assumed, not proven: a foreign connector holding the tunnel token, or a second bastion connector, would read the same
(the accepted residuals). Before asking for the go: if `web2_opened_at` is less than 24 hours before the run, hold
for the owner and name both times, because a connector that opened recently is the case the residual cannot rule out.
Otherwise ask for the go.

## First-boot window

The host has no packet filter of its own until the post-settle pass enables `nftables.service`. On the kernel-update path that window covers the first boot, the settle reboot and the second boot's apt run. Two things cover it: sshd is masked from `bootcmd`, before `ssh.socket` can listen, and the zero-rule Hetzner firewall drops public inbound. On the #12867 PR B template the settle boot ends before `ssh_listen`, so it never writes the armed marker, and later boots' gate refuses without the closed chain ("sshd" above). From the boot after the post-settle pass, the ruleset loads before `network-pre.target`.

## Deliberate host-key rotation

The host key does not rotate on a replace (ADR-327 addendum). Rotate it only for one of these triggers:

- a suspected leak of Terraform state or of `user_data`;
- the offboarding of an operator who could read either.

Both routes refuse any change to the key: the birth gate, and the replace gate, which requires `tls_private_key.bastion_host_ssh` to be exactly `no-op`. Rotation cannot ride either route. It lives at #13116; until that lands, a rotation trigger is an owner escalation. From step 3 on, every dialer's pin moves in the same change as the key. Record the trigger on #13116.

## Per-merge `host_creates` HALT

**Since the birth (2026-11-28), a per-merge HALT on `hcloud_server.bastion` means Terraform lost its state, the server was removed, or an edit plans a replace (the HALT counts replaces too).** Stop and take it to the owner; after a replace whose destroy landed, the recovery is that route's recovery arm ("Recovering a failed replace"). Do not dispatch the birth route (the birth gate grades only the plan, so it would admit a create against empty state; see "Lost state" above). Never run a full apply. The paragraph below is the pre-birth record.

If the per-merge apply ever HALTs on `hcloud_server.bastion`, the remediation is this page's birth route (`apply_target=bastion-host-create`, `confirm=BIRTH-bastion`, `plan_only=true` first), never a full apply. Its gate admits only the `bastion-resources.txt` addresses. If the bastion already exists and is not ready, the recovery is `bastion-host-replace`, never a second create.

## Break-glass full apply

If the operator-local full apply is ever used, abort it if the plan creates, replaces, updates in place or deletes any address in `bastion-resources.txt` (a `server_type` change plans as an in-place resize), `tls_private_key.bastion_host_ssh` included. Read the plan first; abort it too if it creates, changes or deletes `cloudflare_load_balancer_monitor.web`, `cloudflare_load_balancer_pool.web_1`, `cloudflare_load_balancer.app` or `cloudflare_notification_policy.web_lb_health`, except a pool origin-address update after a web-2 replace. The per-merge `host_creates` HALT message carries both clauses and that exception.

From the merge of #13154 until D3, every untargeted plan replaces the bastion (the heartbeat changed its `user_data`), so the break-glass full apply always meets that abort. Run D3 first, or use the `-target` form for what must change.
