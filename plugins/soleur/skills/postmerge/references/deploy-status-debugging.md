# Deploy Status Debugging

When the release workflow's deploy step fails or times out, query `/hooks/deploy-status` to get the structured exit reason from ci-deploy.sh.

## Call Pattern

Run this as ONE Bash call (variables do not persist between calls). Fetch the credentials from the `soleur-deploy-channel` Doppler project (`prd` config; run from the repo root so the `scripts/lib/doppler-read.sh` path resolves), sign, then GET (read-only endpoint; the HMAC is computed over the empty body). The signature and the Access service-token pair ride curl's stdin config, never its argument list (argv shows in `/proc/<pid>/cmdline`). Bash only; `bash -x` would print them.

```bash
WEBHOOK_SECRET=$(bash "$(git rev-parse --show-toplevel)/scripts/lib/doppler-read.sh" get soleur-deploy-channel prd WEBHOOK_DEPLOY_SECRET)
CF_ACCESS_CLIENT_ID=$(bash "$(git rev-parse --show-toplevel)/scripts/lib/doppler-read.sh" get soleur-deploy-channel prd CF_ACCESS_CLIENT_ID)
CF_ACCESS_CLIENT_SECRET=$(bash "$(git rev-parse --show-toplevel)/scripts/lib/doppler-read.sh" get soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET)
SIGNATURE=$(printf '' | HMAC_KEY="$WEBHOOK_SECRET" python3 -I -c 'import hashlib,hmac,os,sys;k=os.environb.get(b"HMAC_KEY");k or sys.exit(1);sys.stdout.write(hmac.new(k,sys.stdin.buffer.read(),hashlib.sha256).hexdigest())')
(LC_ALL=C; for pair in "SIGNATURE=$SIGNATURE" "CF_ACCESS_CLIENT_ID=$CF_ACCESS_CLIENT_ID" "CF_ACCESS_CLIENT_SECRET=$CF_ACCESS_CLIENT_SECRET"; do n=${pair%%=*}; v=${pair#*=}; case "$v" in ''|*[!A-Za-z0-9._~+/=-]*) echo "$n unset or not [A-Za-z0-9._~+/=-] (refused, not sent)" >&2; exit 1;; esac; done) || exit 1
curl --disable --proto '=https' -m 30 -fsS -X GET --config - https://deploy.soleur.ai/hooks/deploy-status \
  < <(printf 'header = "X-Signature-256: sha256=%s"\nheader = "CF-Access-Client-Id: %s"\nheader = "CF-Access-Client-Secret: %s"\n' "$SIGNATURE" "$CF_ACCESS_CLIENT_ID" "$CF_ACCESS_CLIENT_SECRET")
```

## When NOT to use this probe

This runbook covers debugging the deploy-status webhook code path itself. Do NOT use this probe for **post-apply verification** of `terraform apply -target=terraform_data.deploy_pipeline_fix`. The HTTP probe is a proxy-layer signal: it observes "webhook is up + HMAC validates" but the post-apply question is provisioner-layer: "did the file provisioners write to disk and did remote-exec restart the service?" When CF Access landed in front of `/hooks/*`, the proxy-layer signal degraded silently — anonymous probes return 403 from Access — while provisioner-layer reality was unaffected. Eight prior remediations succeeded with a green AC marker that was actually red.

For post-apply verification, use the file+systemd contract:

```bash
SERVER_IP=$(cd apps/web-platform/infra && terraform output -raw server_ip)
LOCAL_HASH=$(sha256sum apps/web-platform/infra/ci-deploy.sh | awk '{print $1}')
ssh -o ConnectTimeout=5 root@"$SERVER_IP" \
  "sha256sum /usr/local/bin/ci-deploy.sh && systemctl is-active webhook"
```

The remote hash must equal `$LOCAL_HASH` and `systemctl is-active webhook` must return `active`. Extend the same pattern to `webhook.service`, `cat-deploy-state.sh`, and `hooks.json` if you want to verify all four provisioners landed (the `ci-deploy.sh` hash typically suffices because the provisioners run in sequence and any earlier failure aborts the resource creation).

The `soleur:ship` Phase 5.5 "Deploy Pipeline Fix Drift Gate" surfaces this contract automatically when a PR edits any of the four trigger files. See [`2026-04-29-deploy-pipeline-fix-postapply-verification-cf-access.md`](../../../../../knowledge-base/project/learnings/bug-fixes/2026-04-29-deploy-pipeline-fix-postapply-verification-cf-access.md) for the root cause and contract design.

## Reason Taxonomy

| reason | exit_code | Meaning | Remediation |
|---|---|---|---|
| `ok` | 0 | Deploy succeeded | None |
| `running` | -1 | ci-deploy.sh is in progress | Poll again |
| `no_prior_deploy` | -2 | State file missing (fresh server) | Trigger deploy |
| `insufficient_disk_space` | 1 | Less than 5GB free on server | Run disk-monitor, consider pruning docker images earlier |
| `flush_count_running` | 1 | A read-only count of unsaved work holds the lock (about 40 min, 80 at the hard limit) | Nothing was deployed or restarted; dispatch again when the count on the host has ended: `bash scripts/worktree-flush-status.sh` shows its result, or the time by which the host will have stopped it |
| `lock_contention` | 1 | Another ci-deploy.sh holds flock | Wait for prior run to finish; if stuck >10min, SSH to kill |
| `doppler_unavailable` | 1 | doppler binary missing on server | Re-run terraform apply to reprovision |
| `doppler_token_missing` | 1 | DOPPLER_TOKEN env var not set | Check `/etc/default/webhook-deploy` on server |
| `host_key_change` | 1 | #12910 T3/T3a: the running prod container had VERIFIED a `var.web_hosts` key and this deploy resolved a different one; aborted before prune/pull/canary, the old container keeps serving | Read the deploy line: `scripts/betterstack-query.sh --grep 'host_key abort'` (`running=<old> new=<new>`). The cause is a changed metadata hostname. No workflow updates `hcloud_server.web` in place: the per-PR and manual-rerun `-target` sets exclude it, and only `web-host-create` / `web-host-replace` touch it. If a PR changed the name (`server.tf`) or the name-to-key map (`resolve_host_key`), revert that change in a PR. If the server was renamed outside Terraform, renaming it back (Hetzner console or API) is the owner's action. If the host really must take the new key, that is a host replace (`apply-web-platform-infra.yml -f apply_target=web-host-replace`, refuses web-1), which needs the operator's go. If `running=` came from a Doppler prd `SOLEUR_HOST_KEY` (only a cloud-init first-boot container from before #12910 round 2 lacks the empty `-e` override; per the CTO agent's read in decision-challenges R2-Q3, Doppler prd held no such secret on 2026-11-19), no roster fix clears it, because the check reads the running container's frozen env: remove the key from Doppler prd, then replace the host, both operator-gated. Do NOT re-run blind |
| `host_key_lost` | 1 | #12910 T3a: the running container had verified a key and this deploy resolved none | The abort line names why: `scripts/betterstack-query.sh --grep 'host_key abort'` (`cause=<token>`). `cause=metadata_unreachable` is transient: re-run the deploy after a few minutes with `gh run rerun "$(gh run list --workflow=web-platform-release.yml --event workflow_run -L1 --json databaseId -q '.[0].databaseId')"`. Any other cause (`name_unmapped`, `name_reserved`, `key_malformed`) is a naming defect: fix it in a PR. An old image under the new script can also abort this way once; a re-run recovers it. Do NOT SSH |
| `host_key_inspect_failed` | 1 | #12910 T3a: `docker inspect` of the running prod container failed for a reason other than "no such container"; the sticky check refuses to read that as "no container" | Transient daemon error: re-run with `gh run rerun "$(gh run list --workflow=web-platform-release.yml --event workflow_run -L1 --json databaseId -q '.[0].databaseId')"`. Persisting: the host's docker daemon is unhealthy, see the host's Sentry/Better Stack rows. Do NOT SSH |
| `host_key_unverifiable` | 1 | #12910 round 2 (CTO Q1): the running container verified a key, but the NEXT prod container could not verify it: either this host's private IP was not up at deploy (`PROXY_BIND` empty), or the Doppler prd `SOLEUR_HOST_ROSTER` no longer maps the key to this host's IP. Aborted before the canary, the old container keeps serving | `scripts/betterstack-query.sh --grep 'host_key abort reason=key_unverifiable'`. A late NIC is transient: re-run with `gh run rerun "$(gh run list --workflow=web-platform-release.yml --event workflow_run -L1 --json databaseId -q '.[0].databaseId')"`. If it repeats, compare the Doppler prd `SOLEUR_HOST_ROSTER` with `var.web_hosts` (`variables.tf`) and fix the roster in Doppler (an operator-gated prd write), then redeploy. Do NOT SSH |
| `doppler_fetch_failed` | 1 | Transient Doppler API failure | Retry deploy |
| `command_missing` | 1 | Empty SSH_ORIGINAL_COMMAND | Check webhook -> ssh trigger wiring |
| `command_malformed` | 1 | Wrong arg count | Check CI payload shape |
| `action_unknown` | 1 | Unknown action verb in command | Fix CI workflow |
| `component_unknown` | 1 | Unknown component name | Check ALLOWED_COMPONENTS allowlist |
| `image_mismatch` | 1 | Image doesn't match component | Check ALLOWED_IMAGES mapping |
| `tag_malformed` | 1 | Tag doesn't match semver | Check CI tag format |
| `canary_sandbox_failed` | 1 | bwrap verification failed on canary | Read the `DEPLOY_ROLLBACK: bwrap sandbox non-functional` row without SSH: `knowledge-base/engineering/operations/runbooks/canary-probe-set.md#blocking-bwrap-sandbox-probe--reading-its-self-report-8016-pr-8026` |
| `canary_sandbox_failed` | 1 | stderr `bwrap: Unexpected capabilities but not setuid, old file caps config?` (read `bwrap_err=` on the `DEPLOY_ROLLBACK: bwrap sandbox non-functional` journald row, Better Stack tag `ci-deploy` — the deploy-status JSON carries only `reason`) — a file-cap'd `/usr/bin/bwrap` OR ambient/bounding capabilities reaching a non-root exec (e.g. a stale installed `ci-deploy.sh` still passing `--cap-add SYS_ADMIN`); released bwrap 0.8–0.12 aborts on `real_uid != 0 && has_caps()` (upstream has no file-cap support) | Merged is not delivered: the host runs the INSTALLED `ci-deploy.sh` until `apply-deploy-pipeline-fix.yml` (push-triggered on `apps/web-platform/infra/ci-deploy.sh`; `workflow_dispatch` when the push arm is cancelled) delivers it — verify by comparing `.ci_deploy_sha256` in the deploy-status hook's JSON body against `git show origin/main:apps/web-platform/infra/ci-deploy.sh \| sha256sum` (or run `scripts/check-deploy-script-parity.sh`). If drifted, dispatch the apply; if the host script is current, the image itself still carries the `setcap` — confirm the deployed tag postdates the #9874 revert build. Resolution trail: incident #9871, apply run 37976212395, green deploy run 37980286319 |
| `canary_sandbox_failed` | 1 | stderr `/usr/local/bin/bwrap: line 424: /usr/bin/bwrap: Operation not permitted` (the shim's final `exec`; inner rc 126; read `bwrap_err=` on the `DEPLOY_ROLLBACK: bwrap sandbox non-functional` journald row, Better Stack tag `ci-deploy`) — execve EPERM: file caps on the real binary not covered by the container bounding set (capped image + clean container, no `--cap-add`) | Deploy the cap-free image tag (post-#9874 build — in #9871 the fix landed as `v0.334.1` after a rerun of the upstream flaked `test-scripts` job re-armed the `ci_not_green`-skipped deploy). If the image is clean but `--cap-add` symptoms persist, the host script is stale: merged is not delivered — the installed `ci-deploy.sh` runs until `apply-deploy-pipeline-fix.yml` delivers it; verify `.ci_deploy_sha256` in the deploy-status hook's JSON body vs `git show origin/main:apps/web-platform/infra/ci-deploy.sh \| sha256sum` (or `scripts/check-deploy-script-parity.sh`) and re-dispatch the apply on drift |
| `canary_shim_bypassed` | 1 | Only when the gate is armed (`SDK_BASH_GATE_ARMED=1` in `ci-deploy.sh`; it ships as 0, see #10548). The SDK Bash smoke saw a Bash call run without its isolation in the new image. The previous container keeps serving, and the email alert fires | Read the `SDK_BASH_SMOKE: verdict=... gate_armed=1 would_block=1` row (Better Stack, tag `ci-deploy`), then find the change with step 2 of "Rollback for a bypassed shim" in `canary-probe-set.md` and fix the image. Do not disarm the gate to get a deploy through. No SSH |
| `canary_inngest_link_inspect_failed` | 1 | The Inngest link canary's `docker inspect` check failed: the canary's env was not exactly one https `INNGEST_BASE_URL` plus one pinned `NODE_EXTRA_CA_CERTS` (or the inspect call itself failed). The previous container keeps serving | Read the host's Better Stack `INNGEST_LINK: class=canary_failed level=error check=inspect cause=<token> url_lines= ...` row; decode per cause in `canary-probe-set.md` (Failure reads). No SSH |
| `canary_inngest_link_failed` | 1 | An in-container Inngest link canary check failed (health, events, send, registry or the negative control). The previous container keeps serving | Same row, `check=<name> cause=<token>`; see `canary-probe-set.md`. No SSH |
| `canary_kb_semantic_probe_failed` | 1 | Layer 6 weight-free KB semantic canary probe (`kb-semantic-canary-probe.mjs`) failed with a non-infrastructure exit code (baked ONNX model SHA256 mismatch, `@huggingface/transformers` resolve failure, or `node:sqlite` FTS5 failure). Canary torn down, `run_sdk_bash_smoke` skipped, previous container keeps serving (`probe_absent` and `#4941` exit codes `124/125/126/127/137/143` stay non-blocking) | Inspect `KB_SEMANTIC_CANARY_PROBE verdict=fail` via `scripts/betterstack-query.sh --since 2h --grep KB_SEMANTIC_CANARY_PROBE` filtered to `SYSLOG_IDENTIFIER == "ci-deploy"`; see `canary-probe-set.md` Layer 6. No SSH |
| `inngest_env_scrub_failed` | 1 | A flag-on deploy could not scrub `INNGEST_BASE_URL` / `NODE_EXTRA_CA_CERTS` from its env-file; aborted before any container started, the previous container keeps serving | Read `INNGEST_LINK: class=env_scrub_failed level=error stage=<read\|write\|recount>` and the per-stage action in `inngest-server.md` (Resolver events). `action=off` is always available |
| `inngest_link_selfgate_failed` | 1 | The host-side Inngest link self-gate failed (three `curl --cacert <candidate>` attempts, no 200 with a verified TLS handshake): the CA was not installed and the previous container keeps serving. The `reason` is this constant (`INNGEST_LINK_REASON` is assigned only from fixed literals; `write_state` splices it as-is, no runtime enum check). The stage is carried as the closed-enum key `inngest_link_selfgate_phase` (same token as `phase=`; checked against its seven-token enum, `invalid` otherwise; absent when the gate did not fail) in two places only: the release run log's `jq .` dump of the state body on a non-zero terminal exit, and the deploy-status hook (the Call Pattern above) while no other deploy has run on that host. web-2's whole status, key included, is under `.peers["<web-2 ip>"]` in web-1's body when the last deploy fanned out (see "Response fields: `.peers`" below), and only once web-2 runs the new `ci-deploy.sh`. The flip run log prints only the reason, and a failed flip's automatic revert redeploy normally rewrites the state on both hosts about two minutes later (it is best-effort, so the key may survive), so for a flip failure the Better Stack event (`rc`, `http`, `attempts`, `tcp`, `tls`, `verify`) is the only record | First, the pre-existing-incident check: if the Phase 3.5 Inngest read (`inngest-open-incidents.sh`) lists an open `ci/inngest-*` incident created before the merge whose label or title names the Inngest link or its host (e.g. `ci/inngest-dedicated-host`, `ci/inngest-gate-witness`), AND `gh pr diff <N> --name-only` touches nothing under `apps/web-platform/infra/` and no path containing `inngest`, classify the failure as pre-existing and comment the run URL on that incident once (skip if a comment already names that run URL; in Cloud Mode only after the session acknowledgement), then stop; otherwise investigate the PR as below. Before any re-flip read `INNGEST_LINK: class=selfgate_failed level=error rc= http= attempts= phase= tcp= tls= verify=` with `--grep 'class=selfgate_failed'` (widen `--since` to cover the run: the default `1h` can miss it; read the failing row's own `dt` and host) and decode `phase` per `inngest-server.md` ("Reading `selfgate_failed`"). No row for the window is not a pass: widen the window once; for a failed flip an empty read means STOP and ask the owner for the shipper check (the state key is normally erased by the revert, so do not read it instead); a state-key read is for a failed release run only. Do not re-flip on the run-log reason alone, and every flip needs the owner's per-command go. `phase=request` means only TLS verified and no HTTP response: check the terminator and its upstream, not the certificate. No SSH |
| `canary_failed` | 1 | Canary health-check failed 10x | Roll back; inspect canary container logs |
| `production_start_failed` | 1 | Production container didn't start post-swap | Check docker state; consider manual rollback |
| `plugin_seed_mount_unsafe` | 1 | The plugin-mount seed REFUSED to run: `PLUGIN_MOUNT_DIR` was not non-empty/absolute/under `/mnt/data/` ending `/plugins/soleur`. The seed's container-side `find -delete` runs as root on the bind source, so a wrong-path env value would be a recursive delete on an arbitrary host path — this reason means the guard caught that, not that the copy failed. Emits the stderr/journald marker `PLUGIN_SEED_MOUNT_UNSAFE` | Check what set `PLUGIN_MOUNT_DIR` (webhook.service env, `/etc/default/webhook-deploy`, an infra-config delivery) — the deploy never attempted the seed, so nothing was deleted. The correct value is `/mnt/data/plugins/soleur` |
| `plugin_seed_copy_failed` | 1 | The plugin-mount seed failed. Post-#8743 the seed is container-side (`docker run --rm -u 0 --entrypoint /bin/sh -v $PLUGIN_MOUNT_DIR:/plugin-mount`: clear → `cp -a` → `.seed-complete`, all inside the image), so a foreign-uid or root-seeded tree CANNOT wedge it the way the pre-#8743 deploy-uid `docker cp` did (the `fchmodat2 .claude-plugin: operation not permitted` EPERM that killed every web-2 deploy for 25 days — cloud-init's root-run seed produces a uid-1001 tree that uid-1000's client-side untar cannot chmod/delete) | Read the `PLUGIN_SEED_PROBE dst_owner=<u>:<g> marker=<u>:<g>\|absent findmnt=<src>` journald row emitted immediately before the mutation (Better Stack — ships only when the probe line reaches stderr/PRIORITY 3, the arm that admitted the fchmodat2 rows; discriminating uid/gid/mount-source probe — the facts the fchmodat2 root cause needed and could not get off-box). A post-#8743 `plugin_seed_copy_failed` with a seed that is ownership-agnostic means the mount itself is broken (read-only remount, missing dir, image missing `/opt/soleur/plugin`), not ownership — grep Better Stack for the container's stderr around the timestamp. Do NOT SSH the host. |
| `ok_peer_fanout_degraded` | 0 | Deploy SUCCEEDED locally, but a PEER web host did not ACCEPT the fan-out (missing 202: unreachable / TLS or CA failure / HMAC-rejected / secret unreadable / signature uncomputable). Non-ACCEPTANCE, NOT peer-failed — the peer's own async verdict is the `.peers["<ip>"]` slot (see below) | Deploy is live on this host; the fan-out did not land on a peer (the cause sits on the peer, or, for a missing CA, on web-1, the dialing host). The release's `Verify peer deploy completion` step fails this release: on a terminal slot error, within about 30–90 s once no accepted peer is still deploying (the early stop, see the `.peers` section below), or at its deadline. Grep Better Stack (tag `ci-deploy`) for `FANOUT: peer <ip> NOT accepted`, `FANOUT: webhook secret unavailable`, `FANOUT: could not compute the request signature`, `FANOUT: webhook TLS CA unavailable` (the dialing host's CA file `/etc/soleur/webhook-tls-ca.pem` is missing or unreadable, so no peer was dialed), and the `class=` field of `FANOUT: peer <ip> NOT accepted` (`http` = the peer answered with a non-202 status, `tls_error` = handshake or certificate failure, `unreachable` = connect, timeout or reset; `curl_rc=` carries curl's exit code). Peers are dialed at `https://<ip>:9443/hooks/deploy-peer` (TLS 1.3, pinned CA) once the merge's post-merge applies (`apply-deploy-pipeline-fix.yml`, `terraform_data.deploy_pipeline_fix_web2`) are green with script parity; until then the installed pre-merge `ci-deploy.sh` still dials `http://<ip>:9000`, and an accepted `FANOUT:` line ending `via=https:9443` proves the switch. The peer's `:9443` terminator must be up, and its health signal is that host's `SOLEUR_WEBHOOK_TLS_HEALTH` row in Better Stack (`betterstack-log-query.md` §"Querying `SOLEUR_WEBHOOK_TLS_HEALTH`"). A missing CA (`FANOUT: webhook TLS CA unavailable`) is the dialing host's file, and the dialer is always web-1 (the `deploy.` ingress host; a `deploy-peer`-received run never re-fans), so the fix is bumping `reinstall_generation` on `terraform_data.webhook_tls_install` (web-1) in a PR, never SSH. `terraform_data.webhook_tls_install_web2` is never the lever for a missing CA: it is the lever only for a peer-side `tls_error` whose `SOLEUR_WEBHOOK_TLS_HEALTH` row is unhealthy (see the `.peers` section below). Do NOT SSH the host. |
| `inngest_restart_failed` | 1 | `systemctl restart inngest-server.service` itself exited non-zero (restart path, before any health probe) | Check Sentry + Better Stack for OOM/unit errors around the timestamp; re-dispatch `restart-inngest-server.yml` once — repeated failures mean a unit/host problem, not a transient |
| `inngest_health_failed` | 1 | `/health` unreachable after the verify budget (`verify_inngest_health`) | **Post-#5159 the verify gates on `/health` (process liveness) only; a missing cron-plan is ADVISORY** (the cron-plan loop polls `/v1/functions` best-effort and returns success even with no cron re-armed) — so this reason now means the `inngest-server` process itself never came back healthy, NOT a de-planned registry. A standalone restart de-plans crons and CANNOT re-arm them (a loopback `PUT /api/inngest` returns `modified:false`, proven #5159), so do NOT re-dispatch `restart-inngest-server.yml` to fix missing crons. For a genuinely dead process: check Sentry + Better Stack for OOM/unit errors around the timestamp, then recover by **redeploying / restarting web-platform** (restarting the app container makes it reconnect; the inngest-server re-discovers it and re-arms crons — reconnection-driven, the SDK sets no `appVersion`. Re-run the latest **deploy-arm** `web-platform-release` run — `gh run rerun "$(gh run list --workflow=web-platform-release.yml --event workflow_run -L1 --json databaseId -q '.[0].databaseId')"`; `--event workflow_run` is required because since #5806/ADR-217 every merge also produces a push-arm run that only builds and publishes and restarts NOTHING — or `docker restart soleur-web-platform`). If the Sentry cron monitors (monitors API curl in postmerge SKILL.md) show persistent missed check-ins, that is real H9b — recover the same way (redeploy web-platform). Confirm host delivery the no-SSH way before re-dispatch (`apply-deploy-pipeline-fix.yml` run green for the merge SHA + infra-config-status per-file sha256 match, per the soleur:ship Deploy Pipeline Fix Drift Gate — NOT the SSH post-apply contract above) |
| `quiesced` | 0 | `quiesce inngest _ _` (op=quiesce-web, #6178) succeeded — inngest is not-serving AND unit-inactive AND not-enabled on this host, and (where the unit exists) the quiesce marker `/var/lib/inngest/quiesced-by-op` attributes it, so the tri-state reads `quiesced` (#6921) | None (the no-SSH web-host scheduler quiesce for the dedicated-host cutover 2.2 gap). Re-run `op=execute`. |
| `quiesce_capture_failed` | 1 | `quiesce inngest _ _` found the unit `active` and ran the bounded (120 s) capture of still-armed reminders BEFORE writing the marker or disabling/stopping; the capture failed or timed out, so the handler stopped NOTHING (#6921) | The scheduler is still running — no reminder is at risk. Read the cause from Better Stack (tag `ci-deploy`): `INNGEST_QUIESCE_CAPTURE_FAILED rc=… stderr_tail=…` — the tail is passed through `_cred_err_tail` and then a URI/DSN scrub before it is logged. If the unit is active but its loopback GQL is dead (the capture can never succeed), the unit is still `enabled`, so it is not quiesced and a restart is allowed: dispatch `restart-inngest-server.yml`, then re-dispatch `op=quiesce-web`. There is no override flag. Do NOT SSH the host. |
| `quiesce_capture_unavailable` | 1 | `quiesce inngest _ _` found the unit neither `active`, nor already quiesced, nor absent (`failed`, `activating`, `deactivating`, inactive-but-enabled, or `disabled_unattributed`), so there was no trustworthy capture to take; nothing was disabled or stopped (#6921). Journald (tag `ci-deploy`) `INNGEST_QUIESCE_CAPTURE_UNAVAILABLE unit= enabled= state=` | `state=disabled_unattributed` → dispatch `op=rollback`, then `op=quiesce-web`. `enabled=enabled` (unit failed/activating/inactive) → not quiesced, so dispatch `restart-inngest-server.yml` and re-dispatch `op=quiesce-web` once it serves. `unit=deactivating` → a stop is in flight; re-dispatch after 180 s. Do NOT SSH the host. |
| `quiesce_marker_write_failed` | 1 | the capture succeeded but the atomic write of the quiesce marker `/var/lib/inngest/quiesced-by-op` failed; nothing was disabled or stopped (#6921) | Re-dispatch `op=quiesce-web` (it captures again). If it repeats, the `/var/lib/inngest` write path on the host is broken: read the `ci-deploy` rows around the failure in Better Stack and file an issue with the run URL. Do NOT SSH the host. |
| `quiesced_shape_unrecognized` | 1 | `quiesce inngest _ _` verified not-serving + not-enabled, but on a host that has the unit the tri-state did not read `quiesced` (marker missing, unparseable, or voided) (#6921) | The unit is stopped and disabled, so no scheduler runs, but 2.2 will not certify it and 2.1 cannot resume. Dispatch `op=rollback` (retires the capture, removes any marker, re-enables), then a fresh `op=quiesce-web`. Do NOT SSH the host. |
| `inngest_still_serving` | 1 | quiesce ran but inngest is STILL serving `/health` OR the unit is still active (a scheduler executing queued jobs can outlive `/health`) | Persistent still-serving = the unit is being RESURRECTED. Pull `reason=` from `/hooks/deploy-status` + Better Stack (`logger -t ci-deploy`) and investigate what restarts it (e.g. a stray deploy). Do NOT SSH the host. |
| `inngest_still_enabled` | 1 | quiesce stopped inngest but the unit is STILL `enabled` (the `disable` failed on a unit WITH an `[Install]` section) — a reboot would re-arm the old scheduler | The enabled-state assertion caught what a serving-only verify would miss. Check Better Stack for the disable failure; a persistent case means the unit is being re-enabled (stray deploy). Do NOT SSH the host. |
| `quiesced_peer_fanout_unaccepted` | 1 | quiesce succeeded locally but a PEER web host did not ACCEPT the fan-out (missing 202: unreachable / TLS or CA failure / HMAC-rejected). **NOTE: non-ACCEPTANCE, NOT peer-not-quiesced** — the peer's own quiesce verdict lands on the PEER's deploy-status slot (DI-C3, unreadable from here) | Check the peer host's reachability + its `:9443` terminator + the run log, then re-dispatch `op=quiesce-web`. Not always transient: the same reason is written when the originating host cannot read the `deploy-peer` secret from its own `hooks.json`, where a re-dispatch does not converge, and when the originating host cannot compute the request signature (python3 missing or the signer failing) — grep Better Stack for `FANOUT: webhook secret unavailable`, `FANOUT: could not compute the request signature`, `FANOUT: webhook TLS CA unavailable` (the dialing host's CA file `/etc/soleur/webhook-tls-ca.pem` is missing or unreadable, so no peer was dialed), and the `class=` field of `FANOUT: peer <ip> NOT accepted` (`http` = the peer answered with a non-202 status, `tls_error` = handshake or certificate failure, `unreachable` = connect, timeout or reset; `curl_rc=` carries curl's exit code) before re-dispatching. Peers are dialed at `https://<ip>:9443/hooks/deploy-peer` (TLS 1.3, pinned CA) once the merge's post-merge applies (`apply-deploy-pipeline-fix.yml`, `terraform_data.deploy_pipeline_fix_web2`) are green with script parity; until then the installed pre-merge `ci-deploy.sh` still dials `http://<ip>:9000`, and an accepted `FANOUT:` line ending `via=https:9443` proves the switch. The peer's `:9443` terminator must be up, and its health signal is that host's `SOLEUR_WEBHOOK_TLS_HEALTH` row in Better Stack (`betterstack-log-query.md` §"Querying `SOLEUR_WEBHOOK_TLS_HEALTH`"). A missing CA (`FANOUT: webhook TLS CA unavailable`) is the dialing host's file, and the dialer is always web-1 (the `deploy.` ingress host; a `deploy-peer`-received run never re-fans), so the fix is bumping `reinstall_generation` on `terraform_data.webhook_tls_install` (web-1) in a PR, never SSH. `terraform_data.webhook_tls_install_web2` is never the lever for a missing CA: it is the lever only for a peer-side `tls_error` whose `SOLEUR_WEBHOOK_TLS_HEALTH` row is unhealthy (see the `.peers` section below). Do NOT SSH the host. |
| `inngest_quiesced_restart_refused` | 1 | `restart inngest` found the unit in the quiesced shape (`is-active` ∈ {`inactive`, `failed`} AND `is-enabled` = `disabled`) WITH a valid quiesce marker, and refused — a restart STARTS a disabled unit (#8077). Journald (tag `ci-deploy`) `INNGEST_RESTART_REFUSED` | Deliberate, not a fault: the web scheduler was quiesced by `op=quiesce-web` for the dedicated-host cutover. Only `op=rollback` (the `enable` verb) re-arms it; a restart never does. If the quiesce was not intended, dispatch `op=rollback`. Do NOT SSH the host. |
| `inngest_disabled_unattributed_restart_refused` | 1 | `restart inngest` found the stopped+disabled shape with NO valid quiesce marker (absent, unparseable, or voided because the unit started after it) and refused. The refusal is on the shape alone, so a lost marker never turns into a restart (#6921/#8077) | Not a deliberate quiesce: something else disabled the unit (typically a failed `systemctl enable` in `inngest-bootstrap.sh`, or a manual disable). The watchdog also reports it as `DISABLED_UNATTRIBUTED`. Dispatch `op=rollback` to re-enable and start it. Do NOT SSH the host. |
| `inngest_quiesced_deploy_refused` | 1 | `deploy inngest <tag>` found the quiesced shape with a valid quiesce marker and refused at the top of the arm, before the image pull and the bootstrap (which would `enable` and restart the unit) | Same as `inngest_quiesced_restart_refused`: only `op=rollback` re-arms a quiesced web scheduler. Re-run the image deploy after `op=rollback` if the scheduler is meant to serve again. Do NOT SSH the host. |
| `inngest_disabled_unattributed_deploy_refused` | 1 | `deploy inngest <tag>` found the stopped+disabled shape with NO valid quiesce marker and refused before the image pull | Same as `inngest_disabled_unattributed_restart_refused`: dispatch `op=rollback`, then re-run the image deploy. Do NOT SSH the host. |
| `enabled` | 0 | `enable inngest _ _` (op=rollback reverse, #6178) succeeded — the cutover capture was retired to `cutover-capture.json.retired-<epoch>` and the quiesce marker removed BEFORE enable, then inngest re-enabled + started + serving on this host (journald `INNGEST_ENABLE: retired capture=… marker_removed=…`) | None (the no-SSH reverse of quiesce; restores the `[Install]` symlink a quiesce-disable removed). |
| `inngest_enable_failed` | 1 | `systemctl enable inngest-server.service` itself exited non-zero (enable path) | On **web-2** this is expected: web-2 has no `inngest-server.service`, and the `op=rollback` fan-out writes this reason to web-2's own slot — tolerated, nothing to do. On web-1: check Better Stack for the unit error around the timestamp; re-dispatch `op=rollback`. Do NOT SSH the host. |
| `inngest_start_failed` | 1 | enable succeeded but `systemctl start inngest-server.service` exited non-zero | Check Better Stack + Sentry for OOM/unit errors; re-dispatch `op=rollback`. Do NOT SSH the host. |
| `inngest_reenable_unverified` | 1 | enable+start ran but the unit is not serving `/health` OR is not `enabled` afterward | Pull `reason=` from `/hooks/deploy-status` + Better Stack and investigate; re-dispatch `op=rollback`. Do NOT SSH the host. |
| `enabled_peer_fanout_unaccepted` | 1 | enable succeeded locally but a PEER did not ACCEPT the fan-out (missing 202: unreachable / TLS or CA failure / HMAC-rejected; non-ACCEPTANCE, NOT peer-not-enabled; DI-C3) | Check the peer host + its `:9443` terminator + run log; grep Better Stack (tag `ci-deploy`) for `FANOUT: peer <ip> NOT accepted`, `FANOUT: webhook secret unavailable`, `FANOUT: could not compute the request signature`, `FANOUT: webhook TLS CA unavailable` (the dialing host's CA file `/etc/soleur/webhook-tls-ca.pem` is missing or unreadable, so no peer was dialed), and the `class=` field of `FANOUT: peer <ip> NOT accepted` (`http` = the peer answered with a non-202 status, `tls_error` = handshake or certificate failure, `unreachable` = connect, timeout or reset; `curl_rc=` carries curl's exit code). Peers are dialed at `https://<ip>:9443/hooks/deploy-peer` (TLS 1.3, pinned CA) once the merge's post-merge applies (`apply-deploy-pipeline-fix.yml`, `terraform_data.deploy_pipeline_fix_web2`) are green with script parity; until then the installed pre-merge `ci-deploy.sh` still dials `http://<ip>:9000`, and an accepted `FANOUT:` line ending `via=https:9443` proves the switch. The peer's `:9443` terminator must be up, and its health signal is that host's `SOLEUR_WEBHOOK_TLS_HEALTH` row in Better Stack (`betterstack-log-query.md` §"Querying `SOLEUR_WEBHOOK_TLS_HEALTH`"). A missing CA (`FANOUT: webhook TLS CA unavailable`) is the dialing host's file, and the dialer is always web-1 (the `deploy.` ingress host; a `deploy-peer`-received run never re-fans), so the fix is bumping `reinstall_generation` on `terraform_data.webhook_tls_install` (web-1) in a PR, never SSH. `terraform_data.webhook_tls_install_web2` is never the lever for a missing CA: it is the lever only for a peer-side `tls_error` whose `SOLEUR_WEBHOOK_TLS_HEALTH` row is unhealthy (see the `.peers` section below). Then re-dispatch `op=rollback`. Do NOT SSH the host. |
| `vector_peer_fanout_unaccepted` | 1 | `restart vector _ _` restarted vector locally (verified) but a PEER did not ACCEPT the fan-out (missing 202: unreachable / TLS or CA failure / HMAC-rejected; non-ACCEPTANCE, NOT peer-not-restarted; DI-C3). Dispatched by `scripts/key-rotate.sh`'s vector leg | Grep Better Stack (tag `ci-deploy`) for `FANOUT: peer <ip> NOT accepted`, `FANOUT: webhook secret unavailable`, `FANOUT: could not compute the request signature`, `FANOUT: webhook TLS CA unavailable` (the dialing host's CA file `/etc/soleur/webhook-tls-ca.pem` is missing or unreadable, so no peer was dialed), and the `class=` field of `FANOUT: peer <ip> NOT accepted` (`http` = the peer answered with a non-202 status, `tls_error` = handshake or certificate failure, `unreachable` = connect, timeout or reset; `curl_rc=` carries curl's exit code). Peers are dialed at `https://<ip>:9443/hooks/deploy-peer` (TLS 1.3, pinned CA) once the merge's post-merge applies (`apply-deploy-pipeline-fix.yml`, `terraform_data.deploy_pipeline_fix_web2`) are green with script parity; until then the installed pre-merge `ci-deploy.sh` still dials `http://<ip>:9000`, and an accepted `FANOUT:` line ending `via=https:9443` proves the switch. The peer's `:9443` terminator must be up, and its health signal is that host's `SOLEUR_WEBHOOK_TLS_HEALTH` row in Better Stack (`betterstack-log-query.md` §"Querying `SOLEUR_WEBHOOK_TLS_HEALTH`"). A missing CA (`FANOUT: webhook TLS CA unavailable`) is the dialing host's file, and the dialer is always web-1 (the `deploy.` ingress host; a `deploy-peer`-received run never re-fans), so the fix is bumping `reinstall_generation` on `terraform_data.webhook_tls_install` (web-1) in a PR, never SSH. `terraform_data.webhook_tls_install_web2` is never the lever for a missing CA: it is the lever only for a peer-side `tls_error` whose `SOLEUR_WEBHOOK_TLS_HEALTH` row is unhealthy (see the `.peers` section below). Then re-run the vector leg (its `try-restart` is idempotent). Do NOT SSH the host. |
| `component_not_quiescible` | 1 | `quiesce` targeted a non-inngest component | Only `quiesce inngest _ _` is valid (web-platform quiesce is docker-level). Fix the CI payload. |
| `component_not_enableable` | 1 | `enable` targeted a non-inngest component | Only `enable inngest _ _` is valid. Fix the CI payload. |
| `no_handler` | 1 | Component has no case handler in ci-deploy.sh | Add handler (code change) |
| `unhandled` | 1 | EXIT trap fired; specific reason not instrumented | Check journalctl; consider adding explicit final_write_state call |
| `timeout` | 124 | Wall-clock cap (`ci-deploy-wrapper.sh` 1800s, raised from 900s in #5061) sent SIGTERM and `ci-deploy.sh`'s TERM trap fired before bash exited (#3704) | SSH and run `journalctl -u webhook -t ci-deploy --since '-15m'` for the last successful step before silence; likely culprit is hung `docker pull`, `docker exec bwrap`, or canary probe. |
| `corrupt_state` | -3 | State file is unparseable JSON | Server-side disk issue; SSH to investigate |

### Host identity signals (#12910): not deploy-status reasons, read them beside one

These come from the app, not from `ci-deploy.sh`, so the deploy-status hook never returns them.

| Signal | Where | Meaning | Action |
|---|---|---|---|
| `host_identity source=<web-host-key\|key-absent\|key-malformed\|key-unverified\|dev-sentinel\|unresolved>` | Better Stack, one pino line per container boot | Which id this container places leases under. `web-host-key` is the healthy state. | `scripts/betterstack-query.sh --grep 'host_identity source='`. The prod container should read `web-host-key` after its first ci-deploy. A first-boot container reads `unresolved`, which is expected until that deploy. |
| `resolveHostId.key-fallback` (`tags.source`) | Sentry, prod container only | The prod container did not verify its key and fell back to `hetzner-<id>` (including a late private NIC). | Compare the deploy's `host_key` line with the Doppler prd `SOLEUR_HOST_ROSTER`. A late NIC clears on the next deploy; a roster mismatch needs a roster fix, which is an operator-gated prd write. Do NOT SSH. |
| `resolveSessionRoute.owner-is-self` | Sentry, at most one per workspace per 5 min | The router refused to proxy a session to this host's own address. That means a lease under an id this host no longer uses (a fallback, or the transition deploy). | It clears when the lease expires (up to 240 s). If it repeats, look for `resolveHostId.key-fallback` on the same host. |
| `resolveSessionRoute.owner-unresolved` | Sentry | The lease holder is not in this host's roster (for example a `hetzner-<id>` holder seen from a key-shaped roster). | It is transient during the first rollout (up to 240 s per lease). If it persists, check that both hosts log `host_key resolved=web-<n>`. |

## Response fields: `.peers` (per-fan-out-peer verdict merge)

`cat-deploy-state.sh` merges a top-level `peers` object when the state file
carries `fanout_peers` — written by the deploy arm when it fanned out. A
`deploy-peer`-received run writes no `fanout_peers` (no re-fan), so the merge is
inert on a peer and cannot recurse.

Each key is a peer private IP (`10.0.1.x`); each value is that peer's **whole**
deploy-status JSON, fetched `GET https://<ip>:9443/hooks/deploy-status` over the
private net (TLS 1.3, `--tlsv1.3 --cacert /etc/soleur/webhook-tls-ca.pem`, the
pinned webhook CA) with the shared `webhook_deploy_secret` HMAC (`curl --max-time 3`,
stdin `--config` — the `fan_out_to_peers` pattern). That is true on a host once the
merge's post-merge applies (`apply-deploy-pipeline-fix.yml`,
`terraform_data.deploy_pipeline_fix_web2`) are green with script parity; until then
the installed pre-merge `cat-deploy-state.sh` reads `http://<ip>:9000`, and the
slot vocabulary below has no `tls_error` or `ca_missing`. An unreadable peer fills its
slot with `{"error":"unreachable"|"tls_error"|"ca_missing"|"http_<code>"|"not_json"|"unsigned"|"bad_peer"}`
— the merge never fails the hook; the release workflow owns the verdict. A slot
that a failed curl produced also carries an additive `curl_rc` member (curl's
exit code), for example `{"error":"tls_error","curl_rc":60}`.

Error-slot vocabulary: `unreachable` (connect/timeout/reset; since the `:9443`
cutover, curl rc 7 most often means the peer's stunnel terminator is not
listening: read that peer's `SOLEUR_WEBHOOK_TLS_HEALTH` row, where `listener=0`
confirms it), `tls_error`
(transport-class: the TLS handshake or certificate verification failed, for
example curl rc 35 or 60), `ca_missing` (web-1's own CA file
`/etc/soleur/webhook-tls-ca.pem` is missing, unreadable or a symlink, so no peer
was dialed and no curl ran), `http_<code>` (non-200; `http_403` means the peer's
`hooks.json` refused the HMAC signature, because adnanh webhook answers a
trigger-rule mismatch with 403: the shared `webhook_deploy_secret` has drifted
between web-1 and the peer, so redeliver the secret and the peer's `hooks.json`), `not_json` (200 but
unparseable, or a 200 whose transfer then failed), `bad_peer` (the fanout_peers
entry was not `^[0-9.]+$` — it never reached curl), `unsigned` (web-1 could not
sign the read — its hooks.json deploy-status secret unreadable/uncomputable).
`curl_rc` is a diagnostic member only; the workflow never reads it. The workflow
treats **`unsigned` and `ca_missing` as TERMINAL** (exit 1 on first sight — a
credential or trust-anchor defect cannot heal inside the poll budget); every
other class, `tls_error` included, a missing slot, and a non-object `.peers` are
polled until the budget exhausts, the early stop below fires, or `DEADLINE_S` (4800 s)
passes. The `ca_missing` fix is redelivering the CA
through `terraform_data.webhook_tls_install`'s `reinstall_generation` (bump it in
a PR; the merge's Leg 2 apply reinstalls the CA), never SSH. The release
annotation for a terminal `ca_missing` reads `web-1 cannot verify peer <ip>
(reason=ca_missing) — web-1's CA file /etc/soleur/webhook-tls-ca.pem is absent or
unreadable; the peer is not at fault. Lever: bump reinstall_generation on
terraform_data.webhook_tls_install (web-1) in a PR` (before 2026-12-18 it read
`peer <ip> deploy failed (reason=ca_missing)`). The peer's deploy may well have
succeeded: the defect is the CA file on web-1, the dialing host, so the lever is
web-1's `webhook_tls_install`, never `webhook_tls_install_web2`. A persistent
`tls_error` means the peer's `:9443` terminator or its certificate is wrong, or
web-1's CA file is present but stale (for example after a trust-anchor rotation
whose web-1 apply lagged or failed, the peer's certificate no longer chains to
it, also curl rc 60). Read that peer's `SOLEUR_WEBHOOK_TLS_HEALTH` rows in Better
Stack (drop any `host_name` pin and match `bind=<peer ip>:9443`): an unhealthy
peer row (`listener=0`, `tls13_ok=0`, or `served_sha256` != `cert_sha256`)
points at the peer, so bump `webhook_tls_install_web2`'s `reinstall_generation`;
a healthy peer row (`tls13_ok=1`, `served_sha256 == cert_sha256`) with a
persistent `tls_error` points at web-1's stale CA, so bump
`webhook_tls_install`'s. If the budget
exhausts while every body still lacks a `.peers` key entirely, web-1's
`cat-deploy-state.sh` predates the peers merge — its delivery rides
`apply-deploy-pipeline-fix.yml` / `terraform_data.deploy_pipeline_fix_web2`,
and that red is a delivery gap, not a peer failure.

The release workflow's `Verify peer deploy completion` step grades each expected
peer (every `WEB_HOST_PRIVATE_IPS` member except the `deploy.` ingress host):
`exit_code==0 && tag=="v$VERSION"` passes; `exit_code` in `-1/-2/-3` or a missing
slot keeps polling (the peer's deploy starts when web-1's ends — async by
design); any other `exit_code` fails the run **fail-closed**. An `error` slot
follows the vocabulary above: `unsigned` and `ca_missing` fail on first sight,
and every other class is polled until the budget exhausts (or the early stop or
`DEADLINE_S` ends the poll) and then fails the run **fail-closed**. Either way a peer deploy failure now reaches the run result
instead of hiding behind web-1's `/health` (the gap that let #8743 burn 25 days).

**Early stop (CTO D3).** When web-1's own `reason` is `ok_peer_fanout_degraded`
and, for 6 consecutive parseable polls (`DEGRADED_STREAK_MAX=6`), no unresolved peer
reports `exit_code=-1` (accepted and still deploying), the step stops polling and
prints `::error::peer fan-out was not accepted (web-1 reason=ok_peer_fanout_degraded)
and no accepted peer was still deploying for 6 consecutive polls — the peers cannot
converge this run; stopped polling at <N>s`, then the budget lines below. Each poll
is a `curl --max-time 10` read plus a 5 s sleep, so this fails the release in about
30–90 s, not at the 80-minute `DEADLINE_S`. A `tls_error` from a wrong SAN or
certificate usually degrades the fan-out too, so it ends here, not at the budget. In
this case a peer's `(last: exit_code=0 tag=<earlier>)` means the fan-out never
reached it: read the `FANOUT:` lines' `class=`, not the peer's own `reason`.

The early stop can be a false red (PERF-6). A fan-out whose curl timed out after the
POST was sent logs `class=unreachable`, yet the peer may have received it and be
deploying. If web-1's reads of that peer's status fail in the same network episode
(slot `error=unreachable`), no `exit_code=-1` is ever seen and the stop fires. It
fails closed (a red release, never a bad deploy), and a re-run clears it once the
peer's status is readable.

When the budget exhausts, each unresolved peer gets one line:
`::error::peer <ip> did not report completion for v<VERSION> within <N>s (last: <state>)`.
`<state>` is that peer's last parsed slot:

- `error=<class> curl_rc=<n>`: the last read was an error slot. `<class>` is the
  vocabulary above and `<n>` is curl's exit code (`none` when the slot carried
  no `curl_rc`: an `http_<code>` or `not_json` from a transfer that completed,
  or `bad_peer`). A peer stuck on
  `error=tls_error curl_rc=60` is a trust problem (see the `tls_error` remedy
  above), not a slow deploy; `error=unreachable curl_rc=7` is a terminator that
  is not listening.
- `exit_code=<n> tag=<tag>`: the peer's slot was an object without an `error`,
  and its `exit_code` was not yet a pass. `0` with an earlier tag means this
  deploy has not reached the peer yet (after the early stop: the fan-out never
  reached it). `-1` is the peer's `ci-deploy.sh` still running (`EXIT_RUNNING`); a
  peer stuck here is a slow or stuck deploy, so read the peer's own `reason`. `-2`
  is the peer's `cat-deploy-state.sh` sentinel `no_prior_deploy` (no state file on
  the peer). `-3` is its `corrupt_state` sentinel (the peer's state file did not
  parse, typically a read during `ci-deploy.sh`'s state write; retryable). `-99` is
  not written by any host: the workflow substitutes it (`jq '.exit_code // -99'`)
  when the slot is an object with no `exit_code`. All four keep polling.
- `never_read`: no parseable slot for that peer was ever seen in the window.

`FANOUT:` lines (named by the release annotations) are journald lines on the
dialing host (tag `ci-deploy`), shipped to Better Stack. They are not in the
GitHub run log, so `grep FANOUT` over the run log finds nothing. Query them in
Better Stack (see `betterstack-log-query.md`, the `FANOUT: peer` grammar). The
early-return arms (`FANOUT: webhook TLS CA unavailable`, `FANOUT: webhook secret
unavailable`, `FANOUT: could not compute the request signature`) write no
`FANOUT: peer` line and no `class=`.

Other `.peers` consumers: `scripts/key-rotate.sh` reads `.peers[<ip>]` for its
vector leg (`kk_vector_green`, `kk_vector_settled`). It fails closed on every
error slot, but it does NOT treat `ca_missing` (or `unsigned`) as terminal: it
waits out the whole vector settle budget (`KK_VECTOR_S`, 600 s) before failing,
and its `kk_vector_slot_rows` diagnostic prints the `ca_missing` word. The lever
is the same as above (web-1's `webhook_tls_install`).

Because the slot embeds the peer's own JSON, `.peers["10.0.1.11"].ci_deploy_sha256`
also answers "is web-2's installed script current" — the parity read
`scripts/check-deploy-script-parity.sh` formalizes.

## When NOT to SSH

Per AGENTS.md: SSH is for infrastructure provisioning (Terraform) only, never for logs. Use `/hooks/deploy-status` + Sentry API + Better Stack as the three observability layers. SSH is read-only last-resort diagnosis for `canary_sandbox_failed` only (bwrap capability errors live in journalctl).

## Rerun Safety

**Do not `gh run rerun --failed` while ci-deploy.sh may still be running on prod.** A new `/hooks/deploy` POST will hit `flock -n` failure and write `reason=lock_contention` -- masking the original deploy's actual fate. The advisory flock in ci-deploy.sh is held by FD 200 for the full lifetime of the script (release is implicit on FD close at process exit; there is no manual `flock -u` path that could leak). A `lock_contention` reason on rerun therefore means the prior invocation is **still in its critical section**, not a release-path leak.

**In-workflow self-gating (PR #3408).** `web-platform-release.yml`'s `deploy` job now begins with a `Pre-rerun lock probe` step that GETs `/hooks/deploy-status` before the deploy POST and short-circuits with an `::error::` annotation when the prior run is still in its critical section (`.exit_code == -1` and `(now - start_ts) <= 1800s` since #5061). The probe is degraded-permissive: any non-JSON / empty / HTTP-error response falls through to the deploy step. flock remains the load-bearing safety net; the probe is a fast-path UX improvement that surfaces "still running" up front instead of after an 1800s downstream-step timeout. `gh run rerun --failed` therefore self-gates against in-flight POSTs in the common case.

The operator-side advice below still applies for **out-of-workflow** scenarios (manual triggers, cross-component deploys, ad-hoc curl reruns) where the in-workflow probe doesn't run.

If the workflow's verify-completion step times out, **first poll `/hooks/deploy-status` directly** (per the call pattern at the top of this file) and confirm `exit_code` is no longer `-1` before retrying. The verify-completion ceiling is **1800s** as of #5061 (`STATUS_POLL_MAX_ATTEMPTS=360 × INTERVAL_S=5` in `.github/workflows/web-platform-release.yml`); the matching `Verify deploy health and version` ceiling is also 1800s (`HEALTH_POLL_MAX_ATTEMPTS=180 × INTERVAL_S=10`); the `Pre-rerun lock probe` `IN_FLIGHT_CEILING_S` is also 1800s and must be kept in sync with the verify-completion ceiling if either is changed. Wait at least that long before considering the workflow truly stuck. See [`2026-05-07-deploy-poll-ceiling-must-track-realistic-deploy-window.md`](../../../../../knowledge-base/project/learnings/best-practices/2026-05-07-deploy-poll-ceiling-must-track-realistic-deploy-window.md) for the recurrence pattern and prevention checklist, and issue [#3408](https://github.com/jikig-ai/soleur/issues/3408) for the workflow-level pre-rerun probe.
