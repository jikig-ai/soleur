---
date: 2026-12-06
category: security-issues
module: apps/web-platform/infra (git-data LUKS)
tags: [luks, key-custody, hetzner, user_data, terraform-state, nbde, tang, threat-model]
issue: 13620
---

# Learning: key custody means every copy of the credential, not only the disk

## Problem

#13620 framed the git-data LUKS residual as "a seized root disk plus the volume, while the Doppler token is still valid". It proposed tang+clevis so that a stolen disk could not be opened off-network. The framing listed one copy of the unlock credential. The infrastructure code holds four:

- `/etc/default/git-data-doppler` on the root disk;
- `hcloud_server.git_data.user_data` (`cloud-init-git-data.yml:194-197`, `git-data.tf:456`). Hetzner stores this, and its metadata endpoint serves it back, so the provider needs no disk image;
- `random_password.git_data_luks` in Terraform state on R2 (`git-data-luks.tf:36`, `main.tf:2-6`);
- Doppler. The token has no expiry and inherits all of `prd` (`git-data-luks.tf:164-169`; see learning `2026-07-07-doppler-branch-config-does-not-isolate-secrets.md`).

A design that closes only the disk path, whether root-disk encryption or tang, leaves the other three open.

## Solution

Enumerate custody before choosing a mechanism. Then test each candidate against an adversary matrix: disk thief, provider insider or legal order, secret-store compromise, state reader, and root on the live host. Tang failed that test here for two reasons:

- Tang has no client authentication.
- Every host it could run on is on the same Hetzner network. Hetzner Cloud has no vTPM and no signed instance identity, so nothing on Hetzner can authenticate the host.

The CTO ruled for off-provider authenticated key release on a Cloudflare Worker with a Durable Object. It alerts on every release, has a kill switch and a rotating credential, and keeps an offline recovery keyslot. The rollout is phased: a dark launch, then removal of the Doppler path, state and secret, then a re-encrypt.

## Key Insight

For any secret on a cloud host, list every place it is materialised before designing protection:

- the root disk;
- `user_data` / instance metadata;
- IaC state (`random_*`, `*_token` resources);
- the secret store and its inheritance;
- timers and units that refetch it.

"Network-bound" only helps against an adversary who lacks network position. When the protecting service runs at the same provider as the thing it protects, and that provider has no attestation, the provider is never defeated.

## Session Errors

1. **The chained worktree create, draft PR and greps exceeded the 120 s Bash timeout and were moved to the background.** Recovery: waited for the completion notification, then confirmed the branch and PR #13622. **Prevention:** run `worktree-manager.sh feature` alone with `timeout: 300000`, then `draft-pr` as its own call. Do not chain unrelated reads onto a slow mutating command.
2. **The issue-filing hook blocked `gh issue create` because `--milestone` was missing.** Recovery: re-ran it with `--milestone "Post-MVP / Later"`. **Prevention:** already hook-enforced, and brainstorm Phase 3.6 step 7's example includes the flag. Copy the example's flags verbatim.
3. **The CLO and CTO initially disagreed: 2-of-2 tang across providers versus keyward.** Recovery: the CTO ruling stands on authentication grounds, recorded in the brainstorm. **Prevention:** none needed. A disagreement between leaders that goes to the CTO is the designed path, not an error.
4. **The repo-research agent wrote a throwaway file at `/tmp/x` outside the scratchpad.** It is empty. **Prevention:** one-off; there is no recurrence vector worth a rule.

5. **(plan) `mktemp -d -p <scratchpad>` failed because the scratchpad directory did not exist yet.** Recovery: `mkdir -p` first. **Prevention:** one-off; the scratchpad is created lazily, so prefix the first use with `mkdir -p`.
6. **(plan) The issue-filing hook refused `gh issue create` twice: once because the body file had been written in the same command, and once because the body named no user-visible consequence.** Recovery: wrote the body with the Write tool, then added a whole-line `Mandated-By: wg-when-deferring-a-capability-create-a`, and #13633 was filed. **Prevention:** hook-enforced. For deferral issues, write the body file first and put the `Mandated-By:` line on its own line.
7. **(plan) The plan Write was blocked by the IaC-routing hook because a Task Design field said "systemctl stop".** Recovery: reworded the field to name the lock command and the replace route. **Prevention:** hook-enforced; keep host state-change verbs out of plan prose.
8. **(plan) A grep for rule bodies over the 39 KB session-context file timed out at 120 s.** The `.{0,900}` regex backtracked. **Prevention:** grep for the `[id: …]` anchor with `grep -F`, then cut the line, instead of using wide `.{0,N}` windows.
9. **(plan) The v1 protocol carried four clone-prevention mechanisms that both review panels flagged.** The passphrase is static per KEK version, so a self-lock only blocks a second release that is worth nothing, while every self-lock path also locked out the real host after harmless events. The CTO re-ruled (C1–C8). **Prevention:** when a released secret is static, ask what a lock protects after the first release before designing lock machinery.

## Tags

category: security-issues
module: apps/web-platform/infra
