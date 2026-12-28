---
title: Web host-bound state census
date: 2026-11-10
category: operations
tags: [web-hosts, cattle, census, bastion]
issues: ["#9421", "#12008"]
---

# Web host-bound state census

What a web host holds that is tied to its key or to its own disk, and whether a fresh birth
delivers it without SSH. ADR-327 decides that web hosts are identical cattle; this census is the
evidence it rests on for the three items its dissent left unverified. Each row is pinned by
`apps/web-platform/infra/web-hosts-generic.test.sh` (section CENSUS), so a change that breaks a
row reds CI instead of leaving this page stale.

| # | State | Delivered at birth? | Evidence | Owed before a new key (web-3) |
|---|---|---|---|---|
| C1 | Egress-gateway token directory `/var/lib/soleur/egress-tokens` (owner 1001, mode 0711) | **Yes.** The baked `egress-gateway-bootstrap.sh` creates it, and runcmd runs that script before the app container mounts the directory. The two `server.tf` SSH provisioners that also create it are redundant for a birth. | `egress-gateway-bootstrap.sh` (`mkdir -p "$TOKEN_DIR"`); `cloud-init.yml` (the bootstrap runcmd item precedes the app `docker run`) | Nothing |
| C2 | Scheduled host work (systemd timers, one weekly cron script, no crontab) | **Yes.** Every timer is enabled from user_data runcmd, and the only cron entry, `/etc/cron.weekly/docker-cleanup`, is written by user_data too. No birth path runs `crontab` or writes `/etc/cron.d`. None of this keeps state that a replacement would lose: each run reads its inputs fresh. | `cloud-init.yml` `systemctl enable --now` items and the `docker-cleanup` heredoc | Nothing |
| C3 | Per-host Better Stack heartbeat URLs for the host probes (nic-guard, bash-synthetic, zot-consumer) | **Keyed and minted per key.** `web-probe.tf` creates each heartbeat and its `WEB_*_URL_<KEY>` Doppler secret `for_each = var.web_hosts`; `web-probe-envwrite.sh` derives the same name from the host key at birth. | `web-probe.tf` (`doppler_secret.web_*_url`); `web-probe-envwrite.sh` (`HOST_UPPER` derivation) | Apply order only: the key's `web-probe.tf` resources must apply before its birth reads the secrets |
| C4 | Per-host kernel-marker dead-man heartbeat | **Keyed by hand.** One `betteruptime_heartbeat` resource per web key (`host_kernel_web_1`, `host_kernel_web_2`). A new key has no heartbeat until one is added. | `uptime-alerts.tf` | A `host_kernel_web_<n>` resource (or a `for_each` over `var.web_hosts`) in the same PR as the key |
| C5 | Session-proxy TLS certificate SANs (every web private IP and key) | **Derived, but fleet-wide.** `proxy-tls.tf` takes the SANs from `var.web_hosts`, so a new key re-mints the certificate. The old hosts keep the old one until they redeploy. | `proxy-tls.tf` (`ip_addresses`, `dns_names`) | A fleet redeploy after the key's apply, so every host serves and trusts the new SANs |
| C6 | Cross-host relay config (`SOLEUR_HOST_ROSTER`, `SOLEUR_PROXY_PEER_ALLOWLIST`) | **No: hand-kept Doppler values.** The session router and the LB gate read them; nothing in Terraform derives them from `var.web_hosts`. | `server/session-router.ts`; `lb-weight-gate.sh` Condition A | The new key and address in both values before it is pooled (the gate refuses otherwise) |
| C7 | SSH host-key pin per host (`web-<n>-ssh-host-key.pub`) | **No: committed per host.** Each birth makes a new host key, and the CI connection that dials that host pins the committed file. | `server.tf` (`web_*_ssh_host_key` locals) | A capture-and-commit after the key's birth, until the bastion (PR 2–3) removes per-host dialing |
| C8 | Lease placement id (`SOLEUR_HOST_KEY`, the `var.web_hosts` key the worktree write-lease records as `host_id`, #12910) | **Yes: derived at deploy.** `ci-deploy.sh` `resolve_host_key` inverts `server.tf`'s server-name expression over the Hetzner metadata hostname; the app accepts the key only where `SOLEUR_HOST_ROSTER` maps it to the host's own private IP. In effect from the first deploy that runs this `ci-deploy.sh` (the `host_key resolved=web-<n>` line); the cloud-init first-boot container carries no key until then. | `ci-deploy.sh` `resolve_host_key`; `server/host-identity.ts` `describeHostIdentity`; `server.tf` `hcloud_server.web` `name` | Nothing, as long as the new key's server name round-trips (the suite feeds every key's name through `resolve_host_key`) and its roster entry lands with the C6 values |

A roster change has one more coupling outside this table: `hcloud_server.inngest` renders the derived web IP list into its
`user_data`, which it does not ignore, so adding or removing a key also plans a replace of the scheduler host. Sequence that
replace on purpose in the roster PR.

## Inngest paths that still name web-1

Recorded 2026-12-27 (#12868). Step 4 of #9421 cannot remove these, so step 7 (#12871) owns the criterion
"no Inngest path names web-1". The registration poll and the step calls already use `https://app.soleur.ai`.

| Path | Where | Moves when |
|---|---|---|
| Pinned step execution (`EXEC_HOST_PRIVATE_IP`, `EXEC_FORWARD_URL`), and the `:8445` egress rule that admits it | `apps/web-platform/server/inngest/exec-placement.ts`, `apps/web-platform/infra/cron-egress-nftables.sh` | With the ADR-119 workspaces volume, between steps 6 and 7 |
| Fallback `app` A record, used when the Cloudflare load balancer is off | `apps/web-platform/infra/dns.tf` (`cloudflare_record.app`) | Step 7, once another host serves |
| The `/hooks/inngest-*` hooks, and the Inngest `restart` and `deploy` commands, sent to `deploy.` | Hooks: `apps/web-platform/infra/hooks.json.tmpl`. Callers include `restart-inngest-server.yml`, `deploy-inngest-image.yml`, `scheduled-inngest-health.yml`, `scripts/cutover-inngest.sh` and `scripts/inngest-link-flip.sh` | Step 7: retired or re-homed. They run on web-1, and web-2 runs no scheduler |
| Cutover host list `CUTOVER_HOSTS`, which holds web-1 (10.0.1.10) and web-2 (10.0.1.11) | `.github/workflows/cutover-inngest.yml` | Step 7: drop web-1 from the list. web-2 is a separate decision |
| Consumer probe that feeds the Inngest consumer heartbeat | `apps/web-platform/infra/server.tf` (`terraform_data.inngest_consumer_probe_install`) | Step 7: moved to a host that stays |

## Before the `web-3` PR

Rows C3 and C4 are the forcing function for the `web-3` PR (#9421 sequence, PR 5). The suite
counts the `host_kernel_web_*` heartbeats against the `var.web_hosts` keys, so adding a key without
its heartbeat reds CI.

The users' worktrees are host-bound data, not configuration. Since #13365 they sit on the encrypted `/mnt/data` volume, one
directory per deploy generation under `/mnt/data/worktrees/<generation>`; the running generation is mounted at
`/var/lib/soleur/worktrees`. Trees from before the git-data flip are under `/mnt/data/workspaces`. A deploy starts an empty generation
and deletes the older ones. It keeps the workspaces that hold a `backup-pending` marker, and a whole generation that it could not read or
delete. So unsaved work can still be lost at a redeploy (#14806).
`/mnt/data/worktree-flush` is scratch space of the unflushed count (#12870): it is emptied before and after each root, except when a run
is killed, and holds nothing a replacement would lose.

How much unsaved work a host holds: `bash scripts/worktree-flush-status.sh` reads the last count (ADR-357). web-1's `/mnt/data` volume
is attached to web-1 only, so its retirement must account for that volume too. Both are outside this census, which covers only what a
birth must recreate.
