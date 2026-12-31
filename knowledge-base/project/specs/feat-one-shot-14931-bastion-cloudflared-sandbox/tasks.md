# Tasks: Rehearse and harden `soleur-cloudflared.service` systemd sandboxing directives (`#14931`)

Plan: `knowledge-base/project/plans/2026-12-31-chore-bastion-cloudflared-systemd-sandbox-plan.md`

## Phase 1: Real-Binary Systemd Rehearsal Suite (TDD / Measure First)

- [ ] 1.1 Create `apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` with ADR-193/ADR-188 harness, `set -uo pipefail`, `assert_fixture_dir`, `pass()`/`fail()`/`chk()` self-test, `bcs_build_verdict` unit matrix, `TIERB_ROWS` whole-arm skip accounting (`git-data-ownership.test.sh:369-380`), single unconditional literal `MIN_CASES`, `BCS_TIERB=0` local-only opt-out (refused under `CI`), `BCS-TIERB` skip prefix, `APT_BUDGET_S=150`, and `curl -m 60`
  - [ ] 1.1.1 Implement Tier A (offline, always runs): extract `/etc/systemd/system/soleur-cloudflared.service` and `bastion-connector.sh install <ver> <deb_sha256>` directly from `apps/web-platform/infra/bastion-cloud-init.yml` (asserting both sit inside `%{ if bastion_tunnel_connector ~}` with zero `${` or `%{` tokens), read `apps/web-platform/infra/bastion-connector.sh`, cross-check `<ver>`/`<deb_sha256>` against `apps/web-platform/infra/cloudflared.provenance.md`, assert all 21 directives in `[Service]`, and run a SHA256-mismatch fail-closed unit self-test
  - [ ] 1.1.2 Implement Tier B image build & container setup: download pinned `cloudflared-linux-amd64.deb` with bounded `curl -m 60` into same-FS atomic cache under `$TMPDIR/bcs-deb-cache/`, verify exact SHA256, build/reuse `soleur-bcs-tierb:<hash>` strictly honoring `apt-bounded.test.sh` A10/A10b pins (`gd_apt_state_arm` immediately followed by mounted `docker run ... > "$WORK/tierb-apt.log" 2>&1`, `. /work/apt/apt-bounded.sh || exit 97`, `gd_apt_install_bounded ... || exit $?`, `gd_apt_out_tail`, pre-boot `getty@*` masking with `readlink == /dev/null` before `docker commit`), boot 1 privileged Ubuntu 26.04 `systemd` PID 1 container, extract `./usr/bin/cloudflared` inside the container via `dpkg-deb --fsys-tarfile | tar` (0 `dpkg -i`), add `ip addr add 169.254.169.254/32 dev lo`, stage fixture CA + SAN leaf certs + HTTPS stubs (`127.0.0.2:443` `api.cftunnel.com` returning `503` on `/v1/root-ca`; `127.0.0.3:443` `o1.ingest.de.sentry.io` returning `200` on `/api/222/store/`), and stage `0644` sentinel files before unit start
  - [ ] 1.1.3 Implement Tier B Live Proof 1 (unmodified `soleur-cloudflared.service` + real `cloudflared 2026.12.2`): `systemd-analyze --man=no verify`, `systemctl start --no-block`, poll `:20241/diag/tunnel` + `/metrics`, assert `MainPID` `/usr/bin/cloudflared`, `SubState=start`, `/proc/$MAINPID/status` (`NoNewPrivs: 1`, `CapBnd: 0`, `CapEff: 0`, `Seccomp: 2`, `Uid == cloudflared`), `GET /v1/root-ca` stub hit, `/proc/$MAINPID/mountinfo` (`/` `ro`, `/proc/sys` `ro`, `/etc/ssh` + `/var/lib/cloud` + `/run/cloud-init` on `/systemd/inaccessible/` `ro`), and `systemctl show` effective properties
  - [ ] 1.1.4 Implement Tier B Live Proof 2 (`Type=notify` `AF_UNIX` from `MainPID` + `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id`): stop cleanly, install drop-in `99-bcs-notify.conf` with empty `ExecStart=` reset + Python `MainPID` notify launcher preserving `NotifyAccess=main` and all 21 directives, blocking `systemctl start`, assert `active`, `ExecStartPost` contains `code=exited ; status=0`, Sentry stub received `stage=tunnel_connector`, `host_id=i-bcs-rehearsal`, `detail=connector_id=<UUID>`, and zero `TUNNEL_TOKEN` leaks in captures or journal
  - [ ] 1.1.5 Implement Tier B Live Proof 3 (un-sandboxed controls + negative enforcement): run <1 s un-sandboxed control as `User=cloudflared` confirming sentinel reads, `mmap(RWX)`, `AF_INET6`, and `169.254.169.254:80` `ECONNREFUSED`; synthesize `/run/systemd/system/bcs-neg-probe.service` from extracted `[Service]` with `Restart*`/`ExecStartPost`/`Timeout*`/`Environment*` stripped and `User=cloudflared` + all 21 directives verbatim; assert fail-closed errnos (`EACCES`/`ENOENT`, `EROFS`, `EAFNOSUPPORT`, exact `EPERM` on IMDS, `EPERM`/`EACCES` on `mmap(RWX)`)

## Phase 2: Harden `soleur-cloudflared.service` & Run Empirical Rehearsal

- [ ] 2.1 Add the 17 newly verified systemd sandboxing directives (21 total, preserving consecutive `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes` and omitting `SystemCallErrorNumber=`) to `/etc/systemd/system/soleur-cloudflared.service` inside `%{ if bastion_tunnel_connector ~}` in `apps/web-platform/infra/bastion-cloud-init.yml`
- [ ] 2.2 Run `bash apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` end-to-end against real pinned `cloudflared 2026.12.2` under Ubuntu 26.04 `systemd` PID 1 and confirm `PASS` (per CTO T1 empirical fallback, if any single additive directive fails empirically, drop only that directive with captured journal/status evidence)
- [ ] 2.3 Run `shellcheck apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` and confirm 0 warnings/errors

## Phase 3: Extend Guard 5 in `apps/web-platform/infra/bastion.test.sh`

- [ ] 3.1 Extend `tok_ok` (`apps/web-platform/infra/bastion.test.sh`) to pin all 21 empirically verified directives in `[Service]` (`got == [v]`, formatting empty expected values as `v or "''"` to preserve existing `unit_row` `EXPECT=` anchors), pin exact single `ExecStartPost=-+/usr/local/sbin/bastion-connector.sh id`, and ban all 20 companion bypass keys (`ReadWritePaths`, `ReadWriteDirectories`, `BindPaths`, `ReadOnlyPaths`, `ReadOnlyDirectories`, `BindReadOnlyPaths`, `TemporaryFileSystem`, `IPAddressAllow`, `AmbientCapabilities`, `DeviceAllow`, `DevicePolicy`, `SupplementaryGroups`, `Group`, `DynamicUser`, `SystemCallErrorNumber`, `ExecStartPre`, `ExecCondition`, `ExecReload`, `ExecStop`, `ExecStopPost`)
- [ ] 3.2 Extend `unit_row` mutation battery with removal, weakening, duplicate-override, empty-reset, tilde-negation, `[Unit]`-move, and all companion-bypass RED mutants; write every Guard 5 RED mutant to a unique filename (`$WORK/un$((cases + 1)).raw`), include `on_fatal.raw` + all `unit_row` + `ENABLE_LINE` RED mutants in `G5_RED`, add the Guard 5 `H1` neutered-validator loop with pinned `${#G5_RED[@]}`, preserve `NFT_RAN` / `MIN_CASES=$((<new_base> + 6 * NFT_RAN))`, and confirm `bash apps/web-platform/infra/bastion.test.sh` exits `0`

## Phase 4: Census Registrations, `ADR-327` Addendum & Verification

- [ ] 4.1 Register `bastion-cloudflared-sandbox-rehearsal.test.sh` in `apps/web-platform/infra/apt-bounded.test.sh` `SPECS` (`BCS`, `1` unmounted + `1` mounted `docker run`, state var `WORK`)
- [ ] 4.2 Promote `apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` in `scripts/guard-vacuity-floor.test.sh` `PROMOTED_FILES`
- [ ] 4.3 Commit `apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` to `HEAD` and run `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` to update `apps/web-platform/infra/suite-shard-legs.tsv` and `apps/web-platform/infra/suite-durations.tsv` in lockstep (no manual `suite-durations.tsv` edit)
- [ ] 4.4 Append the `2026-12-31 (#14931)` addendum to `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md` recording the 21 empirically verified directives, CTO T1–T4, `:7844` edge-path residual, measured connector-ON and connector-OFF `base64gzip` byte sizes, and `Status: adopting`
- [ ] 4.5 Run all affected verification gates and confirm exit `0`:
  - `bash apps/web-platform/infra/bastion.test.sh`
  - `bash apps/web-platform/infra/bastion-cloudflared-sandbox-rehearsal.test.sh` (both default Tier A+B and local `BCS_TIERB=0` + `CI=1 BCS_TIERB=0` refusal)
  - `bash apps/web-platform/infra/apt-bounded.test.sh`
  - `bash apps/web-platform/infra/credential-persist-home-guard.test.sh`
  - `bash apps/web-platform/infra/bastion-connector.test.sh`
  - `bash apps/web-platform/infra/templatefile-bare-dollar-guard.test.sh`
  - `bash apps/web-platform/infra/web-hosts-generic.test.sh`
  - `bash apps/web-platform/infra/run-registered-suites.test.sh`
  - `bash apps/web-platform/infra/suite-bounds-ratchet.test.sh`
  - `bash .github/scripts/test/test-infra-suite-registration.sh`
  - `bash tests/scripts/test-bastion-host-replace-gate.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bun test plugins/soleur/test/cloud-init-user-data-size.test.ts`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `python3 scripts/lint-encryption-posture.py`
  - `discoverability_test.command` prints `HARDENED_OK` (exit `0`)
  - `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/bastion.tf apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh .github/workflows/bastion-host-create.yml .github/workflows/bastion-host-replace.yml`
  - CI's required `test` check and `infra-validation.yml` (`deploy-script-tests`) on the pushed head
