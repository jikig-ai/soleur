---
date: 2026-12-06
topic: git-data off-provider key release (stronger than tang+clevis)
issue: 13620
branch: feat-git-data-nbde-unlock
pr: 13622
lane: cross-domain
brand_survival_threshold: single-user incident
---

# git-data: off-provider key release instead of tang+clevis

## What We're Building

#13620 proposed tang+clevis on the Hetzner private network so a seized git-data disk cannot be unlocked off-network. Research showed that this is weaker than the issue assumed, and that the threat is wider than the issue stated. We will replace the Doppler key path with **"keyward"**: a key-release service on Cloudflare (a Worker with a Durable Object). It releases the git-data volume key only to an authenticated host. It sends an alert on every release, rate-limits requests, has an operator kill switch, and rotates a one-time credential on every release. An offline recovery keyslot is the break-glass path.

## Why This Approach

### The issue's premises, corrected

I checked each one against `origin/main`.

1. **The Doppler token is in `user_data`, not only on the root disk.** It is written at `apps/web-platform/infra/cloud-init-git-data.yml:194-197`, rendered into `hcloud_server.git_data.user_data` at `git-data.tf:456`, and Hetzner's metadata endpoint serves it back. Hetzner, or an order served on Hetzner, therefore needs no disk image: `user_data` plus the volume is enough. Root-disk encryption (#8620) does not close this path.
2. **The passphrase sits in Terraform state on R2.** It is `random_password.git_data_luks` at `git-data-luks.tf:36`, and the backend is defined at `main.tf:2-6`. That is a third custody point, and tang does not touch it.
3. **The token never expires.** `doppler_service_token.git_data` at `git-data-luks.tf:164-169` has no expiry.
4. **The token reads all of `prd`, not only the key.** Branch configs inherit the root (`knowledge-base/project/learnings/security-issues/2026-07-07-doppler-branch-config-does-not-isolate-secrets.md`, ADR-119 (f); tracked in #6167). The comment saying it reads "ONE secret" is wrong.
5. **The key reaches the host every 15 minutes, not only at boot.** The cause is `git-data-luks-reopen.timer` with `OnUnitActiveSec=15min`.
6. **Every possible tang host is on the same Hetzner network.** The private network is defined at `network.tf:18-36`. The bastion at 10.0.1.70 has sshd masked.

### Why not tang (same network or threshold)

- Tang has no client authentication. Anyone who can reach it and holds the clevis metadata from the disk recovers the key.
- It provides no audit log, no alerting and no kill switch.
- On the Hetzner network, its only gain over today is "the attacker has the image but no network position", and deleting the Doppler path achieves that by itself.
- A 2-of-n threshold across providers does not fix this. An internet-facing tang is either open to everyone or allowlisted by source IP, and Hetzner controls the host's IP.
- External research confirms that Hetzner Cloud has **no vTPM, no Secure Boot, and no signed instance identity** (https://docs.hetzner.com/cloud/servers/faq/). No Hetzner-only design can authenticate the host.

### Adversary matrix

Ruled by the CTO agent on 2026-12-06. W = defeats it, D = detects it, L = loses.

| Design | Disk or snapshot thief | Hetzner insider or legal order | Doppler compromise | Reader of state on R2 | Root on the live host |
|---|---|---|---|---|---|
| Today | L | L (`user_data` alone is enough) | L | L | L |
| Tang, same network | W* | L | W* | L | L |
| Tang threshold across providers | W | L | W | L | L |
| **Keyward** | W | W offline; D plus a block for a live clone | W | W (phase 2) | L |
| Push key by hand after each boot | W | W | W | W | L |

\* only if the Doppler path is also removed.

No design protects a running host. The host must read the data to serve it, and the privacy policy already says so.

## Key Decisions

| # | Decision | Source |
|---|---|---|
| 1 | Use keyward (off-provider authenticated key release on a Cloudflare Worker with a Durable Object). Tang is rejected. | Ruled by CTO agent, 2026-12-06 |
| 2 | The KEK is generated inside the Durable Object and is never exported. It is never a Terraform input and never in state. | Ruled by CTO agent |
| 3 | Host authentication combines: an Ed25519 key generated on the host, the server ID, the source IP, and a one-time credential rotated at every release. The previous credential stays valid until the host confirms the new one. | Ruled by CTO agent |
| 4 | Every release alerts (Better Stack plus a Sentry page) and is rate-limited. The operator has a kill switch. | Ruled by CTO agent |
| 5 | Phase 1 is a dark launch. Add a keyward keyslot and an offline recovery keyslot. The reopen unit tries keyward first, falls back to Doppler, and logs `unlock_path=`. | Ruled by CTO agent |
| 6 | Phase 2 runs only after the recovery keyslot is proven to open the volume. It kills the Doppler keyslot, deletes `GIT_DATA_LUKS_KEY`, and runs `state rm random_password.git_data_luks`. Phase 2 is `Operator-authorizes:`. | Ruled by CTO agent |
| 7 | Phase 3 is an online LUKS2 re-encrypt after a verified backup, so old copies of the header, state or `user_data` stop opening the volume. | Ruled by CTO agent |
| 8 | Root-disk encryption (#8620) is not a prerequisite. Do keyward in the same git-data replacement window when possible: one ForceNew instead of two. | CTO plus CPO |
| 9 | Per-tenant app-layer encryption is rejected for now. It is a large rewrite, and the host still holds the keys while serving. | CTO plus CPO |
| 10 | Push-key is kept only as break-glass, through the offline recovery keyslot. It is not a boot path, because an outage would last until the founder acts (CPO). | CTO plus CPO |

## Open Questions

- Do Durable Objects need the Workers paid plan (about $5/month)? The account's current plan is unverified. This is the operator's money decision, to settle at plan time.
- Which Cloudflare account should host keyward, given the pending account move (#13199, #12931)?
- Should the Durable Object use the `jurisdiction: "eu"` placement? The CLO prefers an EU region for a key holder. The plan should verify it is available.
- Does the R2 state bucket keep object versions? #7992 says there is no versioning. If any copy of the old state persists, phase 3 becomes mandatory rather than optional.
- Does the `OnFailure` reporter unit also fetch the key? The repo research says it does. The plan should confirm this and drop the reporter's key read.
- Live-clone race: if Hetzner boots a clone while the real host is down, the first release may succeed. Only detection follows: an alert, then the real host's failed next boot. This is an accepted residual. Revisit if Hetzner ships an attestable vTPM.
- (out of scope) The web hosts' unencrypted working copies (#13365), and root disks in general (#8620).

## User-Brand Impact

- **Artifact:** the git-data host's volume-unlock path (`git-data-luks-reopen.service` and the key custody behind it).
- **Vector:** the key leaks through `user_data`, Terraform state, Doppler or a seized disk, exposing every customer repository. Or a failed unlock keeps the store offline, so every session fails closed.
- **Threshold:** single-user incident.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Engineering

**Summary:** Rejected tang. The topology puts every tang host on Hetzner, and tang has no client authentication. Ruled keyward, phased dark launch, then Doppler removal, then re-encrypt. Build of about 4-6 PRs, with two production acts plus phase 2 and 3 acts, each needing the operator's typed go.

### Product

**Summary:** About two alpha testers are exposed today, and no uptime SLA exists. A few hours of automatic outage is acceptable, but "offline until the founder wakes" is not. Keep p3, and plan it together with #8620's git_data rebuild window.

### Legal

**Summary:** The current residual is already disclosed, so there is no contradiction. A design counts under Art. 34(3)(a) only if the Doppler path is removed. A Hetzner-only order cannot unlock the data under a cross-provider design. The CLO favored a 2-of-2 tang split, but the CTO overrode that on authentication grounds; keyward meets the same "not Hetzner alone" bar. Gap: the Doppler row in `compliance-posture.md` does not list `GIT_DATA_LUKS_KEY`. Published claims must be split per volume and must not overclaim.

## Capability Gaps

- No Cloudflare Worker IaC exists. `git grep -l cloudflare_workers_script origin/main -- apps/` returns nothing. Cloudflare is used only for Tunnel and Access (`tunnel.tf`).
- There is no LUKS header escrow and no backup for git-data. `cloud-init-git-data.yml` says "there is no luksHeaderBackup here", and no `backups =` setting is present. The passphrase is the only decrypt path for repositories held since 2026-11-05, so the phase 1 recovery keyslot also closes a durability gap. Backup retention is tracked in #13350.
