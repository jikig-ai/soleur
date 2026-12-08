---
title: "web platform release blocked at the zot mirror (CF tunnel bad handshake) 2026-11-18"
date: 2026-12-08
incident_pr: 12958
incident_window: "2026-11-18T18:15:00Z → 2026-11-29T00:21:03Z"
recovery_at: "2026-11-29T00:21:03Z"
suspected_change: "Cloudflare account move of 2026-11-18 (#12931); the tunnel and Access gate stayed on the old account until PR #12958"
brand_survival_threshold: none
status: resolved
triggers:
  - zot-registry-revert
art_33_triggered: false
art_34_triggered: false
art_33_deadline: "n/a — no personal data involved"
---

## Actor key

- `agent` — Claude Code did this autonomously (no operator ack required).
- `agent-with-ack` — Claude Code did this AFTER operator confirmed via menu option per `hr-menu-option-ack-not-prod-write-auth`.
- `human` — Operator did this directly.

# Incident Overview

From 2026-11-18 the Web Platform Release workflow failed on every push to `main` until `7d736b7e59`: 38 push releases, 37 of them at the zot mirror step from 18:15Z (the 16:33Z push failed an earlier step), so no merge reached production for ten days. Production kept serving release `43234154a2` (v0.415.0) and stayed healthy; it was stale, not down. Tracked as #12937.

## Status

resolved — one of `resolved` / `unresolved but ended` / `ongoing`. Mirrors the `status:` frontmatter above; do not introduce a second source of truth.

## Symptom

The release job's step `Mirror image GHCR→zot (crane) + cosign-sign the zot digest` ended with `zot mirror FAILED at stage 'bridge'`. The cloudflared registry bridge logged `ERR failed to connect to origin error="websocket: bad handshake" originURL=https://registry.soleur.ai`. Every matching deploy arm then stopped in `resolve-target` with `deploy blocked [skip_reason=release_failed]`.

## Incident Timeline

- **Start time (detected):** 2026-11-18T18:15:00Z
- **End time (recovered):** 2026-11-29T00:21:03Z
- **Duration (MTTR):** 246h6m

Order of events (load-bearing: the redaction sentinel scans this table; the Actor key feeds the Actor column):

| Actor | Time (UTC) | Action |
|---|---|---|
| agent | 2026-11-18T16:33Z | Release run 44348563238 fails in a different step (`supabase-ref-resolver: cannot parse project ref`); whether it shares this cause was not measured. |
| agent | 2026-11-18T18:15Z | Release run 44367779280 (`9577d98f5e`) fails at the zot mirror over the CF-tunnel bridge. Incident start. |
| agent | 2026-11-18T20:40:14Z | #12937 opened from post-merge verification (no alert fired). |
| agent | 2026-11-26 to 2026-11-28 | Further merges (for example #13076, #13096, #13110) blocked by the same `bad handshake` signature; one `--failed` re-run of 46149805885 fails the same way. |
| agent | 2026-11-28T16:34:50Z | PR #12958 merges: the tunnel and Access gate are re-homed to the zone-owning account (ADR-331). The releases for 19bd251d05, 92f06248b8 and 71cbf50efa still fail at the mirror. |
| agent | 2026-11-28T22:05:26Z | PR #13132 merges (admits the v0.415.0 image for the web-2 replace). Its body's "Do not close #12937 until" sentence closes #12937 by keyword at 22:05:28Z; release 46194870075 for 852b086502 still fails. |
| agent | 2026-11-28T23:47:45Z | Release run 46202756114 (`7d736b7e59`) succeeds: first green release since the start. |
| agent | 2026-11-29T00:21:03Z | Deploy arm 46202944974 attempt 2: its deploy job completes, deploying `7d736b7e59` (v0.415.1); production is current again. Incident end. |
| agent | 2026-11-29T19:07Z | Read-only re-check on #12937: tunnel connector census ok, mirror and bridge steps green in release 46289708912, web-2 replaced (run 46203954064). |
| agent | 2026-12-08 | PR #13708 removes the temporary v0.415.0 shim from #13132 (#13134). |

## Participants and Systems Involved

Operator (single founder) and Claude Code sessions. Systems: GitHub Actions Web Platform Release and its deploy arm, the Cloudflare tunnel and Access gate in front of `registry.soleur.ai`, the zot registry host, web-1 and web-2.

## Detection (+ MTTD)

- **How detected:** manual — an agent's post-merge verification read the failed release; no monitor or alert fired.
- **MTTD (mean time to detect):** Unknown (external/manual report). The issue was opened 2h25m after the first mirror failure.

## Triggered by

provider — one of user / system / market movement / provider. The Cloudflare account and zone move left the tunnel and Access gate on the old account.

## Root-cause hypothesis (triage)

Triage-time competing hypotheses; the post-resolution final root cause lives in the 5-Whys section below.

| Hypothesis | Supporting evidence | Disconfirming evidence | Status |
|---|---|---|---|
| The tunnel's origin side failed after the account move | cloudflared `websocket: bad handshake` against `https://registry.soleur.ai`; the bridge diagnosis said `gate-indeterminate`, the shape of a tunnel outage | Releases kept failing for four pushes from #12958's own merge commit onward (19bd251d05, 92f06248b8, 71cbf50efa, 852b086502) | Accepted as the trigger; the exact moment the bridge recovered was not measured |
| A rotated or wrong registry credential | none | The bridge diagnosis graded no credential and said not to rotate | Rejected |
| A merged diff broke the release | none | #12935 and later merges touched docs and scripts only | Rejected |

## Resolution

PR #12958 moved the tunnel and Access gate into the zone-owning account. The mirror kept failing for about seven hours after that merge, then the next push release succeeded and the deploy arm shipped `7d736b7e59`. web-2, which had to be replaced on an image already in zot, was recovered through PR #13132's temporary v0.415.0 exception and run 46203954064; PR #13708 removes that exception.

## Recovery verification

Release run 46202756114 succeeded at 2026-11-28T23:47:45Z; deploy arm 46202944974 succeeded at 2026-11-29T00:22:27Z; `/health` then reported `7d736b7e59`, v0.415.1. On 2026-11-29 release 46289708912 passed `Bridge to zot registry (CF Tunnel)` and the mirror step, and deploy arm 46289929457 concluded success.

---

# Incident Post-Mortem Analysis

## Root Cause(s) — 5-Whys

1. Why did no merge reach production? Every deploy arm stopped at `resolve-target` because its release run failed.
2. Why did the release fail? The zot mirror step could not reach the registry through the CF-tunnel bridge (`bad handshake`).
3. Why could the bridge not reach the registry? The tunnel and Access gate still lived in the old Cloudflare account after the zone moved to the new one.
4. Why was that not caught at the move? The move restored DNS and user-facing records first; the tunnel and Access resources were migrated later under #12931.
5. Why did it last ten days? Nothing escalated a run of failed releases into an alert (#7788), and the fix needed authority over the tunnel, which the sessions that first saw it lacked.

## Versions of Components

- **Version(s) that triggered the outage:** no repository change; the Cloudflare account move of 2026-11-18.
- **Version(s) that restored the service:** PR #12958 (`19bd251d05`); first green release `7d736b7e59` (v0.415.1).

## Impact details

### Services Impacted

The web platform release and deploy path. app.soleur.ai itself kept serving `43234154a2` without errors.

### Customer Impact (by role)

Per learning `2026-05-06-user-impact-section-by-role-not-surface.md` — enumerate by USER ROLE, not by surface. This is the canonical "Customer Impact"; do NOT add a second free-text Customer Impact block.

- Prospect: none measured; the marketing site and app stayed up.
- Authenticated app user: no errors; fixes merged during the window reached them up to ten days late.
- Legal-document signer: none.
- Admin via Access: none measured.
- Billing customer: none.
- OAuth installation owner: none.

### Revenue Impact

Unknown / N/A

### Team Impact

Merged work could not ship for ten days, and several sessions spent time re-diagnosing the same release failure.

## Lessons Learned

### Where we got lucky

The failure blocked the release before any deploy, so production stayed on a healthy build rather than a half-deployed one.

### What went well

The bridge diagnosis named the tunnel and refused to grade a credential, so no secret was rotated on a wrong hypothesis.

### What went wrong

No alert fired on repeated release failures. The fix PR did not restore releases straight away, and a negated closing keyword closed #12937 before recovery.

## Action Items & Follow-ups

Every action item and follow-up so this incident cannot recur (save logs, add tests, set up alerts, automation, documentation, code sweeps, PRs).

| Issue | Action | Status |
|---|---|---|
| #7788 | Escalate consecutive release failures into a stale-production alert | open |
| #12931 | Finish migrating the Cloudflare tunnel, Access and zone resources to the new account | open |
