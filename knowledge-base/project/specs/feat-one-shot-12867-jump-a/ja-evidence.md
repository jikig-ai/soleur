# J-a evidence: container rehearsal of the jump bridge (Phase 1, "Measure first")

Run on 2026-12-07 on a developer workstation (docker 29.9.2, `ubuntu:24.04`, OpenSSH 9.6p1). No production host,
credential or network was involved. All keys were synthesized for the run, and the hosts sat on an `--internal`
docker network with no route off the machine. Every container and the network were removed at the end of the run
(`docker ps -a` and `docker network ls` show no `jrh-*` entries).

## Setup

| Container | Address | Stands in for | sshd shape |
|---|---|---|---|
| `jrh-web-1` | 10.0.1.10 | web-1 | `cloud-init.yml`: root by key only (`PermitRootLogin prohibit-password`, `AllowUsers root`), ECDSA host key |
| `jrh-web-2` | 10.0.1.11 | web-2 | same, ECDSA host key |
| `jrh-git-data` | 10.0.1.20 | git-data | root by key only; root's key is the separate git-data root key; ED25519 host key |
| `jrh-bastion` | 10.0.1.70 | soleur-bastion | `bastion-cloud-init.yml`'s `01-hardening.conf` and `02-jump.conf` verbatim, except `PermitOpen 10.0.1.10:22 10.0.1.11:22 10.0.1.20:22` filled in. The `soleur-jump` key line is `from="10.0.1.100",restrict,port-forwarding <ci key>`. ED25519 host key |
| `jrh-runner` | 10.0.1.100 | the GitHub runner | `--init` (a reaping PID 1, as on a runner VM), `NET_ADMIN` for real `iptables -t nat`, runs as root |

- **Keys.** These were synthesized with `ssh-keygen`: the CI key, the git-data root key, and the four host keys. The
  workspace pins (`web-1`, `web-2` and `bastion-ssh-host-key.pub`, plus the `git-data-pin` input) are those host
  keys' public halves, so the generator pins exactly the keys the containers present.
- **Workspace.** It holds the branch's real `action.yml`, `write-ssh-config.sh`, `write-known-hosts.sh`,
  `teardown.sh`, `scripts/lib/jump-dial.sh`, `scripts/lib/doppler-read.sh` and `scripts/lib/jump-holder.sh`. The
  `variables.tf` fixture carries only the `jump_holder` block, set to `web-1` and then `bastion`.
- **Run bodies.** They are the action's real `run:` bodies, executed by the composite harness from
  `bridge-run-bodies.test.sh` (extracted byte for byte):
  - every step under `bash --noprofile --norc -eo pipefail`
  - GITHUB_ENV and GITHUB_OUTPUT parsed the way the runner parses them
  - `${{ }}` rendered only in `env:` and `working-directory`
  - "Install cloudflared" skipped
- **Stand-ins:**
  - **cloudflared** is a bash script named `cloudflared`, so `/proc/<pid>/comm` matches the way teardown checks it. It
    runs `socat TCP-LISTEN:2222,bind=127.0.0.1` as a child, connecting to the holder's sshd.
  - **doppler** returns the synthesized CI key and dummy CF token values. Its `run ... -- terraform` passes through to
    the terraform stub.
  - **terraform** answers the R3 console expression with `{"web-1":"203.0.113.10","web-2":"203.0.113.11"}`. The stub
    log shows the exact call `doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var --
    terraform console -input=false`, with stdin `jsonencode({for k, s in hcloud_server.web : k => s.ipv4_address})`.
  - **The liveness detector** writes `{"live":1,"dead":0,"unverifiable":0}`.
- **Route.** The runner gets `ip route add 203.0.113.0/24 dev eth0`. This stands in for a runner's default route: a
  locally generated packet is routed BEFORE the nat OUTPUT hook, so without a route the connect fails with "Network
  is unreachable" and the REDIRECT never runs. That was measured on the first attempt.

Each holder is run in both modes, so there are four bridge runs. Each run is followed by two teardowns under
`env -i`, passing exactly the five bridge variables.

## Results

| | web-1, bash | web-1, Terraform | bastion, bash | bastion, Terraform |
|---|---|---|---|---|
| all 8 steps (2 to 9) rc | 0 | 0 | 0 | 0 |
| up-check | `jump_up attempt=1 reason=ok holder=web-1 jump_up_stderr=root@127.0.0.1: Permission denied (publickey).` | same | `jump_up attempt=1 reason=ok holder=bastion jump_up_stderr=soleur-jump@127.0.0.1: Permission denied (publickey).` | same |
| exports beyond the common five | WEB_HOST_SSH, GIT_DATA_SSH | TF_VAR_ci_ssh_private_key, JUMP_FORWARD_PID, BRIDGE_NAT_RULES | WEB_HOST_SSH, GIT_DATA_SSH | TF_VAR_ci_ssh_private_key, JUMP_FORWARD_PID, BRIDGE_NAT_RULES |
| NAT | none (T8) | `203.0.113.10:2222 203.0.113.11:2232` | none (T8) | `203.0.113.10:2231 203.0.113.11:2232` |
| forward argv | — | `ssh -F <cfg> -N -o ExitOnForwardFailure=yes -L 127.0.0.1:2232:10.0.1.11:22 jump` (no self-hop, R1) | — | `... -L 127.0.0.1:2231:10.0.1.10:22 -L 127.0.0.1:2232:10.0.1.11:22 jump` |
| D1a: `$WEB_HOST_SSH -W 10.0.1.20:22 10.0.1.10` | `SSH-2.0-OpenSSH_9.6p1 ...` (git-data's banner, via web-1 = Host jump) | same | same (via the bastion, then web-1) | same |
| `/dev/tcp` banners | — | 2222 and 2232: `SSH-2.0-`; 2231 refused (no forward, R1); 203.0.113.10:22 and .11:22 through NAT: `SSH-2.0-` | — | 2222, 2231, 2232 and both NATed public addresses: `SSH-2.0-` |
| authenticated `hostname` through the config | web-1, web-2, git-data | same | same | same |
| pinned non-ssh_config client to the public IP (Terraform's shape) | — | `root@203.0.113.10` gives web-1; `.11` gives web-2 | — | same |
| `jump_dial_check` (real ssh) | jump, web-1, web-2 and git-data: ok | same | same | same |
| teardown 1 | `cloudflared_stopped=` | `nat_rule_deleted=` ×2, `forward_exit=0`, `cloudflared_stopped=` | `cloudflared_stopped=` | `nat_rule_deleted=` ×2, `forward_exit=0`, `cloudflared_stopped=` |
| teardown 2 (deletes nothing) | `cloudflared_gone=` | `nat_rule_absent=` ×2, `forward_gone=`, `cloudflared_gone=` | `cloudflared_gone=` | same as web-1 Terraform |
| after teardown | 0 REDIRECT rules, 0 socat/ssh/cloudflared processes; keyfile, config, known_hosts and dial log shredded | same | same | same |

The bastion holder also showed the jump account's limits under the real `02-jump.conf`:

- `ssh -F <cfg> jump id` gave "This account is currently not available." (`ForceCommand /usr/sbin/nologin`).
- `ssh -F <cfg> -W 10.0.1.99:22 jump` gave "open failed: administratively prohibited". The address is outside
  PermitOpen.

### Findings the rehearsal produced

1. **Zombies read as running (fixed).**
   - **What happened.** The first attempt used a runner container whose PID 1 (`sleep`) does not reap. Every disowned
     process the action started became a zombie when teardown stopped it. `/proc/<pid>` and `comm` survive in state
     Z, so the second teardown re-"stopped" a dead cloudflared (a signal to a dead pid and a 5 s wait).
   - **The fix.** `teardown.sh` now treats state Z as gone (`running()`: the pid exists and is not Z). The zombie row
     Z1 in `teardown.test.sh` was RED first: `zstate=ZZ dt=11s`, a stop and a 5 s wait per zombie. It is GREEN now.
   - **The rehearsal.** It runs the runner with `--init`, the shape of a runner VM.
2. **`forward_exit=0` on a teardown stop.** The forward ssh (`-N`) exits 0 on SIGTERM, as measured. So
   `forward_exit=<rc>` from teardown's own stop is 0. A forward that died during the run is reported separately as
   `forward_dropped_during_run forward_exit=<rc>` (row D1).
3. **The probe's last stderr line for a ProxyJump target is `Killed by signal 1.`** This is the ProxyJump child ssh
   being reaped. The classifier keys on the anchored `debug1: Host '<alias>' is known and matches` line and the
   target's denial line, not the last line, so these still read `ok`.
4. **The gate's JSON stays.** `ci-ssh-liveness.json` remains in RUNNER_TEMP after teardown. It is the gate's verdict
   file and holds no secret. The runner deletes RUNNER_TEMP.

## What this rehearsal did not exercise

- The real `cloudflared` and the CF Access edge:
  - the `ssh.<domain>` ingress
  - service-token admission
  - a dead or expired token
  - the tunnel connector on the holder
- A live CF liveness probe. The detector is stubbed live, so the up-check's dead/live cause read and the gate's dead
  and unverifiable branches ran only in `bridge-run-bodies.test.sh` (U3, U4).
- The up-check failure classes against real ssh: `hostkey_mismatch`, `kex_closed`, `unreachable` and the six-attempt
  exhaustion. These are covered by the stubbed rows U1 to U5 and Q1 to Q13 only.
- Doppler and `terraform console` against real state. The console answer is a fixture of TEST-NET public addresses,
  not the containers' own addresses. Returning a private address would have made the runner's NAT rule capture the
  stand-in's own connection to the holder, a loop that a real runner, which never reaches a private address, cannot
  have.
- The GitHub composite runner itself. A harness reproduces its env/output file handling and its expression rendering.
  The "Install cloudflared (SHA-pinned)" step was skipped.
- `sudo` as a non-root runner user: the runner ran as root.
- GitHub-hosted runner iptables. Real `iptables` ran inside the container's network namespace.
- Terraform's Go SSH client. It was approximated by OpenSSH with a known_hosts pin for the public address, the CI key,
  and no ssh_config.
- The real bastion and web-host images:
  - cloud-init
  - the bastion's nftables egress allowlist (`soleur_bastion output ... skuid soleur-jump`)
  - systemd units
  - the `from=` source, which is the runner's 10.0.1.100 here rather than the connector holder's address
- The calling workflows: no workflow consumed WEB_HOST_SSH or GIT_DATA_SSH, and none was dispatched.
- Holders other than web-1 and bastion (the generator's holder table carries only these two), and a holder change
  between runs of one job.

## Recorded runs

Paths are normalized: `<rt>` is RUNNER_TEMP, and the keyfile suffix is masked. The `ssh -G` lines show only the
selected keys.

### Holder web-1, bash mode (`server-ip` = web-1's address)

```text
=== holder=web-1 mode=bash server-ip=[10.0.1.10]
--- harness rc=0; step verdicts:
Pull CF Access service-token credentials from Doppler  rc=0
Decode CI SSH private key (keyfile + Terraform-mode TF_VAR)  rc=0
Resolve the jump holder and web-host addresses  rc=0
Start cloudflared on the jump listener  rc=0
Generate the jump ssh_config  rc=0
Jump up-check (bounded retry)  rc=0
Open the forwards and NAT (Terraform mode) or export the ssh invocations (bash mode)  rc=0
Gate — CF Access must still admit the ci_ssh credential  rc=0
--- step output (secrets masked lines dropped):
  jump holder: web-1
  write-ssh-config: holder=web-1 config=<rt>/jump-ssh-config known_hosts=<rt>/jump-ssh-config.known_hosts
  jump_up attempt=1 reason=ok holder=web-1 jump_up_stderr=root@127.0.0.1: Permission denied (publickey).
  bridge ready (bash mode): holder=web-1, WEB_HOST_SSH=ssh -F <generated>, no NAT
  CF Access admits the ci_ssh credential (verdict: clean, 1 verified) — SSH apply may proceed.
--- exported keys: BRIDGE_SSH_CONFIG CI_SSH_KEYFILE CLOUDFLARED_PID GIT_DATA_SSH TUNNEL_SERVICE_TOKEN_ID TUNNEL_SERVICE_TOKEN_SECRET WEB_HOST_SSH
--- WEB_HOST_SSH=[ssh -F <rt>/jump-ssh-config] GIT_DATA_SSH=[ssh -F <rt>/jump-ssh-config] BRIDGE_NAT_RULES=[]
--- ssh -G per host (selected keys)
  [jump] user=root hostname=127.0.0.1 port=2222 batchmode=yes clearallforwardings=no pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-1 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts 
  [web-1] user=root hostname=127.0.0.1 port=2222 batchmode=yes clearallforwardings=no pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-1 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts 
  [web-1] user=root hostname=127.0.0.1 port=2222 batchmode=yes clearallforwardings=no pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-1 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts 
  [10.0.1.10] user=root hostname=127.0.0.1 port=2222 batchmode=yes clearallforwardings=no pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-1 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts 
  [web-2] user=root hostname=10.0.1.11 port=22 batchmode=yes clearallforwardings=yes pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-2 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts proxyjump=jump 
  [git-data] user=root hostname=10.0.1.20 port=22 batchmode=yes clearallforwardings=yes pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ssh-ed25519 hostkeyalias=git-data identityfile=/rh/out/keys/gd userknownhostsfile=<rt>/jump-ssh-config.known_hosts proxyjump=jump 
--- D1a: $WEB_HOST_SSH -W 10.0.1.20:22 10.0.1.10 (first line read)
  SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20  [stderr: ]
--- authenticated logins through the generated config (hostname printed by the target)
  ssh -F <cfg> 10.0.1.10 hostname -> web-1 
  ssh -F <cfg> web-2 hostname -> web-2 
  ssh -F <cfg> git-data hostname -> git-data 
--- jump_dial_check per alias (the probe's classifier, real ssh)
  jump -> verdict=ok stderr=root@127.0.0.1: Permission denied (publickey).
  web-1 -> verdict=ok stderr=root@127.0.0.1: Permission denied (publickey).
  web-2 -> verdict=ok stderr=Killed by signal 1.
  git-data -> verdict=ok stderr=Killed by signal 1.
--- teardown run 1 (env -i)
  rc=0
  cloudflared_stopped=50
  2026/12/07 21:10:14 socat[52] W exiting on signal 15
--- teardown run 2 (env -i)
  rc=0
  cloudflared_gone=50
  2026/12/07 21:10:14 socat[52] W exiting on signal 15
--- after teardown: nat=[0] socat=[0] ssh=[0] cloudflared=[0] files=[ci-ssh-liveness.json]
```

### Holder web-1, Terraform mode

```text
=== holder=web-1 mode=terraform server-ip=[]
--- harness rc=0; step verdicts:
Pull CF Access service-token credentials from Doppler  rc=0
Decode CI SSH private key (keyfile + Terraform-mode TF_VAR)  rc=0
Resolve the jump holder and web-host addresses  rc=0
Start cloudflared on the jump listener  rc=0
Generate the jump ssh_config  rc=0
Jump up-check (bounded retry)  rc=0
Open the forwards and NAT (Terraform mode) or export the ssh invocations (bash mode)  rc=0
Gate — CF Access must still admit the ci_ssh credential  rc=0
--- step output (secrets masked lines dropped):
  jump holder: web-1
  write-ssh-config: holder=web-1 config=<rt>/jump-ssh-config known_hosts=<rt>/jump-ssh-config.known_hosts
  jump_up attempt=1 reason=ok holder=web-1 jump_up_stderr=root@127.0.0.1: Permission denied (publickey).
  forward_up target=web-2 port=2232
  bridge ready (Terraform mode): holder=web-1, 2 NAT rule(s), 1 forward(s)
  CF Access admits the ci_ssh credential (verdict: clean, 1 verified) — SSH apply may proceed.
--- exported keys: BRIDGE_NAT_RULES BRIDGE_SSH_CONFIG CI_SSH_KEYFILE CLOUDFLARED_PID JUMP_FORWARD_PID TF_VAR_ci_ssh_private_key TUNNEL_SERVICE_TOKEN_ID TUNNEL_SERVICE_TOKEN_SECRET
--- WEB_HOST_SSH=[] GIT_DATA_SSH=[] BRIDGE_NAT_RULES=[203.0.113.10:2222 203.0.113.11:2232]
--- ssh -G per host (selected keys)
  [jump] user=root hostname=127.0.0.1 port=2222 batchmode=yes clearallforwardings=no pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-1 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts 
  [web-1] user=root hostname=127.0.0.1 port=2222 batchmode=yes clearallforwardings=no pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-1 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts 
  [web-1] user=root hostname=127.0.0.1 port=2222 batchmode=yes clearallforwardings=no pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-1 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts 
  [10.0.1.10] user=root hostname=127.0.0.1 port=2222 batchmode=yes clearallforwardings=no pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-1 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts 
  [web-2] user=root hostname=10.0.1.11 port=22 batchmode=yes clearallforwardings=yes pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-2 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts proxyjump=jump 
  [git-data] user=root hostname=10.0.1.20 port=22 batchmode=yes clearallforwardings=yes pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ssh-ed25519 hostkeyalias=git-data identityfile=/rh/out/keys/gd userknownhostsfile=<rt>/jump-ssh-config.known_hosts proxyjump=jump 
--- D1a: $WEB_HOST_SSH -W 10.0.1.20:22 10.0.1.10 (first line read)
  SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20  [stderr: ]
--- authenticated logins through the generated config (hostname printed by the target)
  ssh -F <cfg> 10.0.1.10 hostname -> web-1 
  ssh -F <cfg> web-2 hostname -> web-2 
  ssh -F <cfg> git-data hostname -> git-data 
--- jump_dial_check per alias (the probe's classifier, real ssh)
  jump -> verdict=ok stderr=root@127.0.0.1: Permission denied (publickey).
  web-1 -> verdict=ok stderr=root@127.0.0.1: Permission denied (publickey).
  web-2 -> verdict=ok stderr=Killed by signal 1.
  git-data -> verdict=ok stderr=Killed by signal 1.
--- iptables -t nat -S OUTPUT
  -P OUTPUT ACCEPT
  -A OUTPUT -d 127.0.0.11/32 -j DOCKER_OUTPUT
  -A OUTPUT -d 203.0.113.10/32 -p tcp -m tcp --dport 22 -j REDIRECT --to-ports 2222
  -A OUTPUT -d 203.0.113.11/32 -p tcp -m tcp --dport 22 -j REDIRECT --to-ports 2232
--- forward process: JUMP_FORWARD_PID=525 comm=ssh argv=ssh -F <rt>/jump-ssh-config -N -o ExitOnForwardFailure=yes -L 127.0.0.1:2232:10.0.1.11:22 jump 
--- /dev/tcp banners: forwards and the NATed public addresses (what terraform's Go client dials)
  127.0.0.1:2222 -> SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20
  127.0.0.1:2231 -> 2231: connect: Connection refused
  127.0.0.1:2232 -> SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20
  203.0.113.10:22 -> SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20
  203.0.113.11:22 -> SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20
--- a pinned, non-ssh_config client (terraform's shape: public IP, root, CI key, pinned host key)
  root@203.0.113.10 hostname -> web-1 
  root@203.0.113.11 hostname -> web-2 
--- teardown run 1 (env -i)
  rc=0
  nat_rule_deleted=203.0.113.10:2222
  nat_rule_deleted=203.0.113.11:2232
  forward_exit=0
  cloudflared_stopped=420
  2026/12/07 21:10:21 socat[423] W exiting on signal 15
--- teardown run 2 (env -i)
  rc=0
  nat_rule_absent=203.0.113.10:2222
  nat_rule_absent=203.0.113.11:2232
  forward_gone=525
  cloudflared_gone=420
  2026/12/07 21:10:21 socat[423] W exiting on signal 15
--- after teardown: nat=[0] socat=[0] ssh=[0] cloudflared=[0] files=[ci-ssh-liveness.json]
```

### Holder bastion, bash mode

```text
=== holder=bastion mode=bash server-ip=[10.0.1.10]
--- harness rc=0; step verdicts:
Pull CF Access service-token credentials from Doppler  rc=0
Decode CI SSH private key (keyfile + Terraform-mode TF_VAR)  rc=0
Resolve the jump holder and web-host addresses  rc=0
Start cloudflared on the jump listener  rc=0
Generate the jump ssh_config  rc=0
Jump up-check (bounded retry)  rc=0
Open the forwards and NAT (Terraform mode) or export the ssh invocations (bash mode)  rc=0
Gate — CF Access must still admit the ci_ssh credential  rc=0
--- step output (secrets masked lines dropped):
  jump holder: bastion
  write-ssh-config: holder=bastion config=<rt>/jump-ssh-config known_hosts=<rt>/jump-ssh-config.known_hosts
  jump_up attempt=1 reason=ok holder=bastion jump_up_stderr=soleur-jump@127.0.0.1: Permission denied (publickey).
  bridge ready (bash mode): holder=bastion, WEB_HOST_SSH=ssh -F <generated>, no NAT
  CF Access admits the ci_ssh credential (verdict: clean, 1 verified) — SSH apply may proceed.
--- exported keys: BRIDGE_SSH_CONFIG CI_SSH_KEYFILE CLOUDFLARED_PID GIT_DATA_SSH TUNNEL_SERVICE_TOKEN_ID TUNNEL_SERVICE_TOKEN_SECRET WEB_HOST_SSH
--- WEB_HOST_SSH=[ssh -F <rt>/jump-ssh-config] GIT_DATA_SSH=[ssh -F <rt>/jump-ssh-config] BRIDGE_NAT_RULES=[]
--- ssh -G per host (selected keys)
  [jump] user=soleur-jump hostname=127.0.0.1 port=2222 batchmode=yes clearallforwardings=no pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ssh-ed25519 hostkeyalias=bastion identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts 
  [bastion] user=soleur-jump hostname=127.0.0.1 port=2222 batchmode=yes clearallforwardings=no pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ssh-ed25519 hostkeyalias=bastion identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts 
  [web-1] user=root hostname=10.0.1.10 port=22 batchmode=yes clearallforwardings=yes pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-1 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts proxyjump=jump 
  [10.0.1.10] user=root hostname=10.0.1.10 port=22 batchmode=yes clearallforwardings=yes pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-1 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts proxyjump=jump 
  [web-2] user=root hostname=10.0.1.11 port=22 batchmode=yes clearallforwardings=yes pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-2 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts proxyjump=jump 
  [git-data] user=root hostname=10.0.1.20 port=22 batchmode=yes clearallforwardings=yes pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ssh-ed25519 hostkeyalias=git-data identityfile=/rh/out/keys/gd userknownhostsfile=<rt>/jump-ssh-config.known_hosts proxyjump=jump 
--- D1a: $WEB_HOST_SSH -W 10.0.1.20:22 10.0.1.10 (first line read)
  SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20  [stderr: ]
--- authenticated logins through the generated config (hostname printed by the target)
  ssh -F <cfg> 10.0.1.10 hostname -> web-1 
  ssh -F <cfg> web-2 hostname -> web-2 
  ssh -F <cfg> git-data hostname -> git-data 
  ssh -F <cfg> jump id (soleur-jump is forward-only) -> Could not chdir to home directory /home/soleur-jump: No such file or directory This account is currently not available. 
  ssh -F <cfg> -W 10.0.1.99:22 jump (outside PermitOpen) -> channel 0: open failed: administratively prohibited: open failed
 stdio forwarding failed
 
--- jump_dial_check per alias (the probe's classifier, real ssh)
  jump -> verdict=ok stderr=soleur-jump@127.0.0.1: Permission denied (publickey).
  web-1 -> verdict=ok stderr=Killed by signal 1.
  web-2 -> verdict=ok stderr=Killed by signal 1.
  git-data -> verdict=ok stderr=Killed by signal 1.
--- teardown run 1 (env -i)
  rc=0
  cloudflared_stopped=865
  2026/12/07 21:10:27 socat[867] W exiting on signal 15
--- teardown run 2 (env -i)
  rc=0
  cloudflared_gone=865
  2026/12/07 21:10:27 socat[867] W exiting on signal 15
--- after teardown: nat=[0] socat=[0] ssh=[0] cloudflared=[0] files=[ci-ssh-liveness.json]
```

### Holder bastion, Terraform mode

```text
=== holder=bastion mode=terraform server-ip=[]
--- harness rc=0; step verdicts:
Pull CF Access service-token credentials from Doppler  rc=0
Decode CI SSH private key (keyfile + Terraform-mode TF_VAR)  rc=0
Resolve the jump holder and web-host addresses  rc=0
Start cloudflared on the jump listener  rc=0
Generate the jump ssh_config  rc=0
Jump up-check (bounded retry)  rc=0
Open the forwards and NAT (Terraform mode) or export the ssh invocations (bash mode)  rc=0
Gate — CF Access must still admit the ci_ssh credential  rc=0
--- step output (secrets masked lines dropped):
  jump holder: bastion
  write-ssh-config: holder=bastion config=<rt>/jump-ssh-config known_hosts=<rt>/jump-ssh-config.known_hosts
  jump_up attempt=1 reason=ok holder=bastion jump_up_stderr=soleur-jump@127.0.0.1: Permission denied (publickey).
  forward_up target=web-1 port=2231
  forward_up target=web-2 port=2232
  bridge ready (Terraform mode): holder=bastion, 2 NAT rule(s), 2 forward(s)
  CF Access admits the ci_ssh credential (verdict: clean, 1 verified) — SSH apply may proceed.
--- exported keys: BRIDGE_NAT_RULES BRIDGE_SSH_CONFIG CI_SSH_KEYFILE CLOUDFLARED_PID JUMP_FORWARD_PID TF_VAR_ci_ssh_private_key TUNNEL_SERVICE_TOKEN_ID TUNNEL_SERVICE_TOKEN_SECRET
--- WEB_HOST_SSH=[] GIT_DATA_SSH=[] BRIDGE_NAT_RULES=[203.0.113.10:2231 203.0.113.11:2232]
--- ssh -G per host (selected keys)
  [jump] user=soleur-jump hostname=127.0.0.1 port=2222 batchmode=yes clearallforwardings=no pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ssh-ed25519 hostkeyalias=bastion identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts 
  [bastion] user=soleur-jump hostname=127.0.0.1 port=2222 batchmode=yes clearallforwardings=no pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ssh-ed25519 hostkeyalias=bastion identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts 
  [web-1] user=root hostname=10.0.1.10 port=22 batchmode=yes clearallforwardings=yes pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-1 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts proxyjump=jump 
  [10.0.1.10] user=root hostname=10.0.1.10 port=22 batchmode=yes clearallforwardings=yes pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-1 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts proxyjump=jump 
  [web-2] user=root hostname=10.0.1.11 port=22 batchmode=yes clearallforwardings=yes pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ecdsa-sha2-nistp256 hostkeyalias=web-2 identityfile=<rt>/ci-ssh-key.XXXXXXXX userknownhostsfile=<rt>/jump-ssh-config.known_hosts proxyjump=jump 
  [git-data] user=root hostname=10.0.1.20 port=22 batchmode=yes clearallforwardings=yes pubkeyauthentication=true stricthostkeychecking=true hostkeyalgorithms=ssh-ed25519 hostkeyalias=git-data identityfile=/rh/out/keys/gd userknownhostsfile=<rt>/jump-ssh-config.known_hosts proxyjump=jump 
--- D1a: $WEB_HOST_SSH -W 10.0.1.20:22 10.0.1.10 (first line read)
  SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20  [stderr: ]
--- authenticated logins through the generated config (hostname printed by the target)
  ssh -F <cfg> 10.0.1.10 hostname -> web-1 
  ssh -F <cfg> web-2 hostname -> web-2 
  ssh -F <cfg> git-data hostname -> git-data 
  ssh -F <cfg> jump id (soleur-jump is forward-only) -> Could not chdir to home directory /home/soleur-jump: No such file or directory This account is currently not available. 
  ssh -F <cfg> -W 10.0.1.99:22 jump (outside PermitOpen) -> channel 0: open failed: administratively prohibited: open failed
 stdio forwarding failed
 
--- jump_dial_check per alias (the probe's classifier, real ssh)
  jump -> verdict=ok stderr=soleur-jump@127.0.0.1: Permission denied (publickey).
  web-1 -> verdict=ok stderr=Killed by signal 1.
  web-2 -> verdict=ok stderr=Killed by signal 1.
  git-data -> verdict=ok stderr=Killed by signal 1.
--- iptables -t nat -S OUTPUT
  -P OUTPUT ACCEPT
  -A OUTPUT -d 127.0.0.11/32 -j DOCKER_OUTPUT
  -A OUTPUT -d 203.0.113.10/32 -p tcp -m tcp --dport 22 -j REDIRECT --to-ports 2231
  -A OUTPUT -d 203.0.113.11/32 -p tcp -m tcp --dport 22 -j REDIRECT --to-ports 2232
--- forward process: JUMP_FORWARD_PID=1378 comm=ssh argv=ssh -F <rt>/jump-ssh-config -N -o ExitOnForwardFailure=yes -L 127.0.0.1:2231:10.0.1.10:22 -L 127.0.0.1:2232:10.0.1.11:22 jump 
--- /dev/tcp banners: forwards and the NATed public addresses (what terraform's Go client dials)
  127.0.0.1:2222 -> SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20
  127.0.0.1:2231 -> SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20
  127.0.0.1:2232 -> SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20
  203.0.113.10:22 -> SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20
  203.0.113.11:22 -> SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.20
--- a pinned, non-ssh_config client (terraform's shape: public IP, root, CI key, pinned host key)
  root@203.0.113.10 hostname -> web-1 
  root@203.0.113.11 hostname -> web-2 
--- teardown run 1 (env -i)
  rc=0
  nat_rule_deleted=203.0.113.10:2231
  nat_rule_deleted=203.0.113.11:2232
  forward_exit=0
  cloudflared_stopped=1261
  2026/12/07 21:10:35 socat[1263] W exiting on signal 15
--- teardown run 2 (env -i)
  rc=0
  nat_rule_absent=203.0.113.10:2231
  nat_rule_absent=203.0.113.11:2232
  forward_gone=1378
  cloudflared_gone=1261
  2026/12/07 21:10:35 socat[1263] W exiting on signal 15
--- after teardown: nat=[0] socat=[0] ssh=[0] cloudflared=[0] files=[ci-ssh-liveness.json]
```

## Appendix: the rehearsal scripts

Run as `bash rehearse.sh <worktree> <outdir>` with `sshd-role.sh` and `in-runner.sh` beside it. The image is `ubuntu:24.04` plus `openssh-server openssh-client socat iptables iproute2 python3 python3-yaml jq sudo procps`.

### `rehearse.sh`

```bash
#!/usr/bin/env bash
# J-a container rehearsal of the cf-tunnel-ssh-bridge (#12867). Host-side orchestrator.
# Synthesized keys only; an --internal docker network (no route off the host); no production host.
#   rehearse.sh <worktree> <outdir>
set -uo pipefail
WT="$1"; OUT="$2"
IMG=jrh-rehearsal:1
NET=jrh-net
RH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
K="$OUT/keys"; WS="$OUT/ws"; STUB="$OUT/stub"
rm -rf "$K" "$WS" "$STUB"; mkdir -p "$K" "$WS" "$STUB"

cleanup() {
  docker rm -f jrh-web-1 jrh-web-2 jrh-git-data jrh-bastion jrh-runner >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
}
cleanup
trap cleanup EXIT

# ── Keys (synthesized) ──────────────────────────────────────────────────────────────────────────
ssh-keygen -q -t ed25519 -N '' -C rehearsal-ci -f "$K/ci"
ssh-keygen -q -t ed25519 -N '' -C rehearsal-git-data-root -f "$K/gd"
ssh-keygen -q -t ecdsa -b 256 -N '' -C rehearsal-web-1-host -f "$K/web-1_host"
ssh-keygen -q -t ecdsa -b 256 -N '' -C rehearsal-web-2-host -f "$K/web-2_host"
ssh-keygen -q -t ed25519 -N '' -C rehearsal-git-data-host -f "$K/git-data_host"
ssh-keygen -q -t ed25519 -N '' -C rehearsal-bastion-host -f "$K/bastion_host"
chmod 644 "$K"/*.pub; chmod 600 "$K"/ci "$K"/gd "$K"/*_host

# ── Workspace: the action's real files + synthesized pins + a fixture variables.tf ─────────────
mkdir -p "$WS/.github/actions/cf-tunnel-ssh-bridge" "$WS/scripts/lib" "$WS/apps/web-platform/infra"
for n in action.yml write-ssh-config.sh write-known-hosts.sh teardown.sh; do
  cp "$WT/.github/actions/cf-tunnel-ssh-bridge/$n" "$WS/.github/actions/cf-tunnel-ssh-bridge/"
done
for n in jump-dial.sh doppler-read.sh jump-holder.sh; do cp "$WT/scripts/lib/$n" "$WS/scripts/lib/"; done
for h in web-1 web-2 bastion; do
  { echo "# $h pin (rehearsal, synthesized)"; cut -d' ' -f1,2 "$K/${h}_host.pub"; } > "$WS/apps/web-platform/infra/$h-ssh-host-key.pub"
done
{ echo "# git-data pin (rehearsal, synthesized)"; cut -d' ' -f1,2 "$K/git-data_host.pub"; } > "$OUT/git-data.pin"
printf '#!/usr/bin/env bash\necho soleur.ai\n' > "$WS/scripts/derive-app-domain-base.sh"
cat > "$WS/scripts/check-cloudflare-token-drift.sh" <<'EOF'
#!/usr/bin/env bash
# REHEARSAL STUB: the CF Access liveness detector (a live credentialed probe is out of scope).
out=""; while [[ $# -gt 0 ]]; do [[ "$1" == --json-file ]] && out="$2"; shift; done
printf '{"live": 1, "dead": 0, "unverifiable": 0}\n' > "$out"
EOF
set_holder() { printf 'variable "jump_holder" {\n  type    = string\n  default = "%s"\n}\n' "$1" > "$WS/apps/web-platform/infra/variables.tf"; }

# ── Stubs: doppler, terraform, cloudflared (socat shim) ────────────────────────────────────────
cat > "$STUB/doppler" <<'EOF'
#!/bin/bash
printf 'doppler %s\n' "$*" >> /rh/out/stub.log
if [[ "${1:-}" == run ]]; then while [[ $# -gt 0 && "$1" != -- ]]; do shift; done; shift; exec "$@"; fi
if [[ "${1:-} ${2:-}" == "secrets get" ]]; then
  case "$3" in
    CI_SSH_ACCESS_TOKEN_ID) echo rehearsal-token-id ;;
    CI_SSH_ACCESS_TOKEN_SECRET) echo rehearsal-token-secret ;;
    DEPLOY_SSH_PRIVATE_KEY) cat /rh/out/keys/ci ;;
    *) exit 1 ;;
  esac
fi
EOF
cat > "$STUB/terraform" <<'EOF'
#!/bin/bash
printf 'terraform %s\n' "$*" >> /rh/out/stub.log
if [[ "${1:-}" == console ]]; then
  printf 'terraform-stdin %s\n' "$(cat)" >> /rh/out/stub.log
  printf '"{\\"web-1\\":\\"203.0.113.10\\",\\"web-2\\":\\"203.0.113.11\\"}"\n'
fi
EOF
# cloudflared stand-in: a bash script (so /proc/<pid>/comm is "cloudflared") running socat as a child,
# listening where --url says and connecting to the jump holder's sshd ($JRH_HOLDER_IP).
cat > "$STUB/cloudflared" <<'EOF'
#!/bin/bash
printf 'cloudflared %s\n' "$*" >> /rh/out/stub.log
url=""; while [[ $# -gt 0 ]]; do [[ "$1" == --url ]] && url="$2"; shift; done
hp="${url#*://}"; host="${hp%:*}"; port="${hp##*:}"
socat "TCP-LISTEN:${port},bind=${host},fork,reuseaddr" "TCP:$(cat /rh/out/holder-ip):22" & kid=$!
trap 'kill $kid 2>/dev/null; exit 143' TERM INT
wait $kid
EOF
chmod +x "$STUB"/* "$WS/scripts/"*.sh
sed -n "/^cat > \"\$SB\/harness.py\" <<'PY'$/,/^PY$/p" "$WT/.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh" | sed '1d;$d' > "$OUT/harness.py"
cp "$RH/sshd-role.sh" "$RH/in-runner.sh" "$OUT/"

# ── Network + hosts ─────────────────────────────────────────────────────────────────────────────
docker network create --internal --subnet 10.0.1.0/24 "$NET" >/dev/null
run_host() { # run_host <name> <ip> <role>
  docker run -d --name "jrh-$1" --hostname "$1" --network "$NET" --ip "$2" \
    -v "$OUT:/rh/out:ro" "$IMG" bash /rh/out/sshd-role.sh "$1" "$3" >/dev/null
}
run_host web-1 10.0.1.10 web
run_host web-2 10.0.1.11 web
run_host git-data 10.0.1.20 git-data
run_host bastion 10.0.1.70 bastion
# --init: a reaping PID 1, as a GitHub runner VM has (without it every disowned process the action
# starts stays a zombie). The 203.0.113.0/24 route stands in for the runner's default route: the
# internal network has none, and a locally generated packet is routed BEFORE the nat OUTPUT hook.
docker run -d --init --name jrh-runner --hostname runner --network "$NET" --ip 10.0.1.100 --cap-add NET_ADMIN \
  -v "$OUT:/rh/out" "$IMG" sleep infinity >/dev/null
docker exec jrh-runner ip route add 203.0.113.0/24 dev eth0
sleep 3
for h in web-1 web-2 git-data bastion; do
  docker exec "jrh-$h" bash -c 'pgrep -x sshd >/dev/null' || { echo "FATAL: sshd not up on $h"; docker logs "jrh-$h" | tail -5; exit 1; }
done

rc=0
for holder in web-1 bastion; do
  set_holder "$holder"
  case "$holder" in web-1) echo 10.0.1.10 ;; bastion) echo 10.0.1.70 ;; esac > "$OUT/holder-ip"
  for mode in bash terraform; do
    docker exec jrh-runner bash /rh/out/in-runner.sh "$holder" "$mode" > "$OUT/run-$holder-$mode.log" 2>&1 || rc=1
  done
done
docker exec jrh-runner bash -c 'iptables -t nat -S OUTPUT; pgrep -a socat || echo no-socat; pgrep -a -x ssh || echo no-ssh' > "$OUT/runner-final.txt" 2>&1
exit "$rc"
```

### `sshd-role.sh`

```bash
#!/usr/bin/env bash
# sshd-role.sh <name> <web|git-data|bastion>: container entrypoint, synthesized keys from /rh/out/keys.
set -eu
name="$1" role="$2"; K=/rh/out/keys
rm -f /etc/ssh/ssh_host_* /etc/ssh/sshd_config.d/*.conf
install -m 600 "$K/${name}_host" "/etc/ssh/rehearsal_host_key"
install -m 644 "$K/${name}_host.pub" "/etc/ssh/rehearsal_host_key.pub"
mkdir -p /root/.ssh && chmod 700 /root/.ssh
case "$role" in
  web)
    # cloud-init.yml shape: root by key only.
    cat > /etc/ssh/sshd_config.d/01-rehearsal.conf <<EOF
HostKey /etc/ssh/rehearsal_host_key
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
AllowUsers root
AllowTcpForwarding yes
EOF
    install -m 600 "$K/ci.pub" /root/.ssh/authorized_keys ;;
  git-data)
    cat > /etc/ssh/sshd_config.d/01-rehearsal.conf <<EOF
HostKey /etc/ssh/rehearsal_host_key
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
AllowUsers root
EOF
    install -m 600 "$K/gd.pub" /root/.ssh/authorized_keys ;;
  bastion)
    # bastion-cloud-init.yml shape: 01-hardening + 02-jump, soleur-jump, restrict,port-forwarding.
    useradd --system --no-create-home --shell /usr/sbin/nologin soleur-jump
    cat > /etc/ssh/sshd_config.d/01-hardening.conf <<EOF
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
MaxAuthTries 3
LoginGraceTime 30
HostKey /etc/ssh/rehearsal_host_key
AllowAgentForwarding no
AllowStreamLocalForwarding no
X11Forwarding no
PermitTunnel no
GatewayPorts no
PermitUserEnvironment no
EOF
    cat > /etc/ssh/sshd_config.d/02-jump.conf <<EOF
AllowUsers soleur-jump
AllowTcpForwarding no
Match User soleur-jump
  AuthorizedKeysFile /etc/ssh/authorized_keys.d/soleur-jump
  AllowTcpForwarding local
  PermitOpen 10.0.1.10:22 10.0.1.11:22 10.0.1.20:22
  PermitTTY no
  ForceCommand /usr/sbin/nologin
EOF
    mkdir -p /etc/ssh/authorized_keys.d
    printf 'from="10.0.1.100",restrict,port-forwarding %s\n' "$(cut -d' ' -f1,2 "$K/ci.pub")" > /etc/ssh/authorized_keys.d/soleur-jump
    chmod 644 /etc/ssh/authorized_keys.d/soleur-jump ;;
esac
/usr/sbin/sshd -t
exec /usr/sbin/sshd -D -e
```

### `in-runner.sh`

```bash
#!/usr/bin/env bash
# in-runner.sh <holder> <bash|terraform>: one bridge run inside the runner container, then two teardowns.
set -u
holder="$1" mode="$2"
O=/rh/out; WS=$O/ws; ST="$O/st-$holder-$mode"
W1=10.0.1.10
rm -rf "$ST"; mkdir -p "$ST/home"
sip=""; [[ "$mode" == bash ]] && sip="$W1"
cat > "$ST/inputs.json" <<EOF
{"doppler-token":"dp.st.rehearsal","infra-dir":"apps/web-platform/infra","server-ip":"$sip",
 "git-data-key":"$O/keys/gd","git-data-pin":"$O/git-data.pin"}
EOF
echo "=== holder=$holder mode=$mode server-ip=[${sip}]"
python3 "$O/harness.py" "$WS/.github/actions/cf-tunnel-ssh-bridge/action.yml" "$WS" "$ST" "$ST/inputs.json" \
  "$O/stub:/usr/sbin:/usr/bin:/sbin:/bin" > "$ST/harness.out" 2>&1
hrc=$?
echo "--- harness rc=$hrc; step verdicts:"; cat "$ST/steps.log"
echo "--- step output (secrets masked lines dropped):"
grep -v '^::add-mask::' "$ST/all.out" | grep -vE 'PRIVATE KEY|^[A-Za-z0-9+/=]{40,}$' | sed 's/^/  /'
cat "$ST/harness.out"
envget() { jq -r --arg k "$1" '.[$k] // ""' "$ST/env.json"; }
echo "--- exported keys: $(jq -r 'keys[]' "$ST/env.json" | sort | paste -sd' ' -)"
echo "--- WEB_HOST_SSH=[$(envget WEB_HOST_SSH)] GIT_DATA_SSH=[$(envget GIT_DATA_SSH)] BRIDGE_NAT_RULES=[$(envget BRIDGE_NAT_RULES)]"
CFG="$(envget BRIDGE_SSH_CONFIG)"
if [[ "$hrc" == 0 && -f "$CFG" ]]; then
  echo "--- ssh -G per host (selected keys)"
  for h in jump "$holder" web-1 "$W1" web-2 git-data; do
    printf '  [%s] ' "$h"
    ssh -G -F "$CFG" "$h" 2>/dev/null | awk '$1 ~ /^(user|hostname|port|proxyjump|hostkeyalias|hostkeyalgorithms|identityfile|stricthostkeychecking|userknownhostsfile|batchmode|pubkeyauthentication|clearallforwardings)$/ { printf "%s=%s ", $1, $2 } END { print "" }'
  done
  echo "--- D1a: \$WEB_HOST_SSH -W 10.0.1.20:22 $W1 (first line read)"
  echo "  $(timeout 15 ssh -F "$CFG" -W 10.0.1.20:22 "$W1" </dev/null 2>"$ST/d1a.err" | head -1 | tr -d '\r')  [stderr: $(tr '\n' ' ' < "$ST/d1a.err" | cut -c1-200)]"
  echo "--- authenticated logins through the generated config (hostname printed by the target)"
  for h in "$W1" web-2; do
    echo "  ssh -F <cfg> $h hostname -> $(timeout 20 ssh -F "$CFG" "$h" hostname </dev/null 2>&1 | tr '\n' ' ')"
  done
  echo "  ssh -F <cfg> git-data hostname -> $(timeout 20 ssh -F "$CFG" git-data hostname </dev/null 2>&1 | tr '\n' ' ')"
  if [[ "$holder" == bastion ]]; then
    echo "  ssh -F <cfg> jump id (soleur-jump is forward-only) -> $(timeout 20 ssh -F "$CFG" jump id </dev/null 2>&1 | tr '\n' ' ')"
    echo "  ssh -F <cfg> -W 10.0.1.99:22 jump (outside PermitOpen) -> $(timeout 20 ssh -F "$CFG" -W 10.0.1.99:22 jump </dev/null 2>&1 | tr '\n' ' ' | cut -c1-200)"
  fi
  echo "--- jump_dial_check per alias (the probe's classifier, real ssh)"
  for a in jump web-1 web-2 git-data; do
    ( export BRIDGE_SSH_CONFIG="$CFG"; source "$WS/scripts/lib/jump-dial.sh"
      jump_dial_check "$a"; echo "  $a -> verdict=$JUMP_DIAL_VERDICT stderr=$JUMP_DIAL_STDERR" )
  done
  if [[ "$mode" == terraform ]]; then
    echo "--- iptables -t nat -S OUTPUT"; iptables -t nat -S OUTPUT | sed 's/^/  /'
    echo "--- forward process: JUMP_FORWARD_PID=$(envget JUMP_FORWARD_PID) comm=$(cat /proc/"$(envget JUMP_FORWARD_PID)"/comm 2>/dev/null) argv=$(tr '\0' ' ' < /proc/"$(envget JUMP_FORWARD_PID)"/cmdline 2>/dev/null)"
    echo "--- /dev/tcp banners: forwards and the NATed public addresses (what terraform's Go client dials)"
    for p in 2222 2231 2232; do
      echo "  127.0.0.1:$p -> $(timeout 5 bash -c 'exec 3<>"/dev/tcp/127.0.0.1/$0"; IFS= read -r l <&3; printf "%s" "$l"' "$p" 2>&1 | tr -d '\r')"
    done
    for ip in 203.0.113.10 203.0.113.11; do
      echo "  $ip:22 -> $(timeout 5 bash -c 'exec 3<>"/dev/tcp/$0/22"; IFS= read -r l <&3; printf "%s" "$l"' "$ip" 2>&1 | tr -d '\r')"
    done
    echo "--- a pinned, non-ssh_config client (terraform's shape: public IP, root, CI key, pinned host key)"
    for pair in "203.0.113.10 web-1" "203.0.113.11 web-2"; do
      set -- $pair
      printf '%s %s\n' "$1" "$(cut -d' ' -f1,2 "$O/keys/$2_host.pub")" > "$ST/tf-kh-$2"
      echo "  root@$1 hostname -> $(timeout 20 ssh -F /dev/null -i "$O/keys/ci" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$ST/tf-kh-$2" -o GlobalKnownHostsFile=/dev/null "root@$1" hostname </dev/null 2>&1 | tr '\n' ' ')"
    done
  fi
fi
for n in 1 2; do
  echo "--- teardown run $n (env -i)"
  env -i BRIDGE_NAT_RULES="$(envget BRIDGE_NAT_RULES)" JUMP_FORWARD_PID="$(envget JUMP_FORWARD_PID)" \
    CLOUDFLARED_PID="$(envget CLOUDFLARED_PID)" CI_SSH_KEYFILE="$(envget CI_SSH_KEYFILE)" \
    BRIDGE_SSH_CONFIG="$(envget BRIDGE_SSH_CONFIG)" bash "$WS/.github/actions/cf-tunnel-ssh-bridge/teardown.sh" > "$ST/teardown.$n.out" 2>&1
  echo "  rc=$?"; grep -vE '^(cloudflared log|  |$)' "$ST/teardown.$n.out" | grep -v '^[0-9]\{4\}-' | sed 's/^/  /'
done
echo "--- after teardown: nat=[$(iptables -t nat -S OUTPUT | grep -c REDIRECT)] socat=[$(pgrep -c socat)] ssh=[$(pgrep -c -x ssh)] cloudflared=[$(pgrep -c -x cloudflared)] files=[$(ls "$ST/rt" 2>/dev/null | paste -sd' ' -)]"
[[ "$hrc" == 0 ]]
```
