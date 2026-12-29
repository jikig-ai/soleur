---
title: "Counsel review audit — #13634 (Doppler CLI fallback file on the git-data first boot): Article 30 register row (g) TOMs (Art. 32), 2026-12-18 Superseded marker"
type: counsel-review
date: 2026-12-18
issue: 13634
pr: 14358
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-18
signed_off_by: "CLO agent function run via subagent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto)"
disposition: "DISCHARGED for the merge of PR #14358, with one in-PR condition (C1). Not external counsel. No user-facing legal document changes (zero diff under docs/legal/, plugins/soleur/docs/pages/legal/ and apps/web-platform/lib/legal/), so no legal-doc-shas re-pin and no TC_VERSION bump."
in_pr_conditions:
  - "C1 — knowledge-base/legal/article-30-register.md, row (g) TOMs (Art. 32), the 2026-12-18 (#13634) Superseded marker: replace 'Operator act O5 on #14171, the replace from the new render, ends the live host's exposure; it does not reach a copy of the earlier system disk' with 'Operator act O5 on #14171, the replace from the new render, ends the fallback-file exposure on the live host; it does not end the baked-token exposure recorded above, and it does not reach a copy of the earlier system disk'. Reason: the marker's subject is the fallback file, but 'the live host's exposure' read alone claims the whole residual of the 2026-12-06 amendment ends at O5. The baked Doppler token still fetches GIT_DATA_LUKS_KEY at every boot of the replaced host (git-data-luks-reopen.service), so root on that host, or a copy of its system disk taken with the volume while the token is valid, still reaches the key. The summary sentence must not say more than the record's own table of exposures."
non_blocking:
  - "N1 — 'the owner's 2026-12-06 acceptance stands unchanged until then' reads as if the acceptance changes at O5. At O5 it is re-evaluated, not necessarily changed. Accurate enough as written; no edit required."
  - "N2 — The second first-boot call (the git-data-bootstrap.sh runcmd) is now also bounded to --only-secrets GIT_DATA_LUKS_KEY. The marker does not mention that bound and makes no claim about it, so it is not a register defect. Whether the bootstrap child needs any other Doppler name is an availability question for engineering (plan, CTO G1), not a legal one."
re_evaluation_triggers: "1. Operator act O5 on #14171 (git-data-host-replace from the new render): fires the register's 'if #13634 reaches a replaced host' trigger; the PR or issue carrying that apply updates the (g) row and the hcloud_volume.git_data_luks ledger row. 2. A result from the on-host fallback-file probe (#14371) for the running host. 3. Any git-data host doppler run or secrets download added without --no-fallback (doppler-no-fallback.test.sh reds on it unless acked with a tracking issue). 4. The standing triggers of the 2026-12-06 acceptance: #13620 lands, the token's scope changes (#6167), the first arms-length user (#13635), or any compromise of the host. External counsel re-review is reserved for the first arms-length user, EEA-out, or a regulated-industry customer."
---

# Counsel review audit — #13634 (Doppler CLI fallback file, git-data first boot)

v1 internal counsel-review attestation under the ship Phase 5.5 gate (`brand_survival_threshold: single-user incident`). Authority: CLO agent function (Soleur-as-tenant-zero v1); operator veto retained; external counsel reserved for the re-evaluation triggers in the frontmatter. Output is draft material, not legal advice.

**Method.** The single changed legal artifact (one appended Superseded marker in `knowledge-base/legal/article-30-register.md`, row "(g) TOMs (Art. 32)", read with `git diff origin/main...HEAD -- knowledge-base/legal/` at worktree `HEAD` `2c5f395fd4`) was checked claim by claim against the implementing files. Code is cited by file, unit and resource name, never by line number: `apps/web-platform/infra/cloud-init-git-data.yml` (the LUKS heredoc runcmd and the `git-data-bootstrap.sh` runcmd), the git-data systemd units (`git-data-luks-reopen.service`, `git-data-luks-reopen-failure.service`, `git-data-gc.service`, `git-data-gc-failure.service`), `apps/web-platform/infra/git-data-liveness.sh`, `apps/web-platform/infra/git-data.tf` (`hcloud_server.git_data` lifecycle block), the push-path `apply` job of `.github/workflows/apply-web-platform-infra.yml` and its `git_data_host_replace` job, `scripts/encryption-posture-ledger.json` (diff), ADR-198 (addendum 2026-12-18) and the plan `knowledge-base/project/plans/archive/20261218-111258-2026-12-17-fix-doppler-no-fallback-host-cloud-init-plan.md` (`## Legal text`, `## Downtime & Cutover`). No network command was run.

## Data-flow table (code-verified baseline)

| Surface | Before PR #14358 | After the merge of PR #14358 | Code anchor |
|---|---|---|---|
| Two first-boot runcmd `doppler run` calls, git-data render | No `--no-fallback`, since `be7b5a5ee2` (2026-07-30, #7066); may write the encrypted fallback file to the root disk beside the baked token | Both carry `--only-secrets GIT_DATA_LUKS_KEY --no-fallback` | `cloud-init-git-data.yml`, LUKS heredoc and bootstrap runcmd |
| Other git-data host Doppler calls (reopen pair, gc pair, liveness) | Already `--no-fallback` (ADR-198 addendum 2026-09-18) | Unchanged | unit `ExecStart` lines; `git-data-liveness.sh` |
| Running git-data host | Born from a render without the flag | Unchanged: no `ignore_changes = [user_data]` on `hcloud_server.git_data`, so the change is a replace, but the push-path `apply` job's target list does not name `hcloud_server.git_data`; only `git_data_host_replace` (`-replace='hcloud_server.git_data'`) delivers it, which is O5 on #14171 | `git-data.tf` lifecycle; `apply-web-platform-infra.yml` |
| Fallback file on the running host or any copy of its system disk | Presence not measured | Still not measured (#14371) | none (open probe) |
| Baked Doppler token on any git-data host | Fetches `GIT_DATA_LUKS_KEY` at every boot | Unchanged, also on a host born from the new render | `git-data-luks-reopen.service`; ADR-198 |

## Per-artifact verification

| Artifact | Claim in the marker | Checked against | Verdict |
|---|---|---|---|
| Register (g), 2026-12-18 marker | Supersedes exactly "the first-boot `doppler run` calls ... run without `--no-fallback`" and "(tracked #13634)"; both phrases are quoted verbatim from the 2026-12-06 amendment, and the marker sits after the sentence carrying them and before "Residual risk accepted ..." | Cell text; plan `## Legal text` placement | **TRUE** |
| same | Merge-conditioned ("fires on the merge of PR #14358: from that merge ..."), not past tense | Sharp edge on addenda inside the triggering PR | **TRUE** |
| same | "the two first-boot runcmd `doppler run` calls ... carry `--no-fallback`" | `cloud-init-git-data.yml`: both runcmd calls carry it; no other non-comment `doppler run` in the render | **TRUE** |
| same | "on a host born from that render those calls do not write the fallback file" | Scoped to "those calls"; every other git-data host call already carries `--no-fallback` | **TRUE** |
| same | "The git-data host running at that merge was born from the earlier render" | `user_data` ForceNew, no `ignore_changes`; push `apply` closure excludes `hcloud_server.git_data`; plan `## Downtime & Cutover` | **TRUE** |
| same | For that host and any copy of its system disk the 2026-12-06 amendment stands; presence not measured; probe #14371 | Data-flow table rows 3 and 4 | **TRUE** |
| same | "Operator act O5 on #14171 ... ends the live host's exposure" | Data-flow table row 5: the token exposure continues on the replaced host | **OVER-BROAD** — corrected by C1 |
| same | O5 "does not reach a copy of the earlier system disk, which stays under the rotation condition above" | The 2026-12-06 amendment's "revocation closes the case only if GIT_DATA_LUKS_KEY is also rotated on the volume" | **TRUE** |
| same | The merge does not fire the "#13634 reaches a replaced host" trigger; O5 does; the acceptance stands until then | Trigger text later in the same cell; merge replaces no host | **TRUE** (N1) |
| Sibling records (no superseded sentence left uncorrected) | Ledger rows `hcloud_volume.git_data_luks` (does_not_defend), `git_data.baked_credentials_on_host` (evidence, reevaluate_when) carry matching SUPERSEDED/RECORDED appendices; ADR-198 addendum dates the gap from `be7b5a5ee2` (verified 2026-07-30); no other file under `knowledge-base/legal/`, `docs/legal/` or `plugins/soleur/docs/pages/legal/` repeats the superseded claim | `git diff` of the ledger and ADR; grep | **TRUE** |
| Untouched user-facing legal instruments | Zero diff under `docs/legal/`, `plugins/soleur/docs/pages/legal/`, `apps/web-platform/lib/legal/` | `git diff --name-only origin/main...HEAD` | **TRUE** — no SHA re-pin, no `TC_VERSION` bump |

## Legal analysis

1. **Art. 32.** The change narrows one leg of a recorded and owner-accepted residual (the encrypted Doppler fallback file that could hold `GIT_DATA_LUKS_KEY` beside the token that decrypts it). It adds no processing activity and changes no Art. 30 purpose, category, recipient or retention, so only the (g) TOMs row moves. The baked-token leg is untouched and stays accepted (2026-12-06, #8620).
2. **No present-tense overclaim.** Until O5 the live host is in the same state as before the merge, and the marker says so. The only overreach is the one summary phrase corrected by C1.
3. **Art. 33/34.** Nothing here is a personal data breach under Art. 4(12): no access to the key or the volume is recorded. The unmeasured presence of the file is a TOM gap tracked by #14371, not an incident.

## Decision record

**Decision:** **DISCHARGED** for the merge of PR `#14358`, with one in-PR condition, C1 (frontmatter `in_pr_conditions`). Every factual claim in the marker is true against the implementing files except the phrase "ends the live host's exposure", which says more than the record's own exposures support and is narrowed by C1. N1 and N2 need no edit.
