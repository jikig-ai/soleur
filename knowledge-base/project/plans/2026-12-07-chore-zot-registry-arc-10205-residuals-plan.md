---
title: "chore: finish the zot registry arc residuals and reconcile epic #10205"
type: chore
date: 2026-12-07
slug: chore-zot-registry-arc-10205-residuals
branch: feat-one-shot-zot-arc-10205-residuals
issue: 10205
closes: [10464, 10463, 10462]
priority: p2
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
lane: cross-domain
---

# chore: finish the zot registry arc residuals and reconcile epic #10205

## Enhancement Summary

**Deepened on:** 2026-12-07 (after the DHH/Kieran/simplicity plan review)
**Sections enhanced:** Phase 1, Phase 2, Phase 6, Observability, Guard Contract (1-3), Acceptance Criteria, Test
Scenarios, Research Insights, What a merge does to production, Sharp Edges.
**Agents used:** general-purpose claim/citation verifier, terraform-architect (PR-B), test-design-reviewer
(sandbox run of the planned cases), observability-coverage-reviewer.

### Key Improvements

1. Phase 1 cases are exact SPECs measured in a sandbox; the reclaim case needs a one-sample `10` segment, the
   outlier case must be SPEC-built (the GLITCH row sorts second-newest), and a boundary case at exactly 85 kills a
   `>=` -> `>` mutation.
2. Guard 2 spoof fixtures now make the first match fail inside the trusted region; today's spoof case and the
   literal `unknown` check are both vacuous (mutations survived 35/35).
3. Observability: the Sentry cron monitor does not cover the fill-rate leg (dropped from the leg's claims); a
   call-time lib failure gets a headerless rc check so `ALARM_EXIT` cannot suppress it; job timeout recorded as an
   accepted gap.
4. PR-B: the console value check now has a runnable, credential-free command shape (scratch copy, local backend)
   and two direct checks; the plan's 0-change result is relabelled a drift guard; the break-glass hint at :793 joins
   the rewrite list; runbook tokens are removed so AC11 holds.

### New Considerations Discovered

- Only the alarm and plateau-6288 scripts source the parse lib; the other three only reference it.
- `iron-proxy-image-mirror.yml` lists `zot-image.provenance.md` but has no push trigger (PR-only rehearse).
- Push-apply ran 40 times 2026-12-02..07 (38 success, 2 cancelled); every cited issue, PR and run id was verified
  live.

## Overview

Epic #10205 tracks the remaining zot registry work. This plan reconciles the epic body against the live
state of every issue it names, finishes the open residuals, reports the signature status of the zot
private-network accepted-risk record, and ends with an exact statement of what keeps the epic open.

Two pull requests carry the code (CTO ruling R6-F2, `decision-challenges.md`):

- **PR-A, this branch (`feat-one-shot-zot-arc-10205-residuals`, draft PR #13658):** the fill-rate probe batch
  (#10464 gate order, #10463 shared parse, #10462 standing name) in ordered commits (1, 2, 3a move, 3b header
  token; the advisor consult split the CTO's third commit so the move stays a pure rename), the ADR-096 in-place
  amendment, and the decision records for #7079, the Inngest TLS line and the epic closure set.
- **PR-B, its own branch (`feat-one-shot-13134-remove-v0415-shim`):** #13134, removal of the temporary v0.415.0
  zot recovery shim. Its merge gate (Terraform plan shows 0 changes for `hcloud_server.web`) needs a small
  single-purpose diff.

No issue body is edited and no comment is posted during planning. The issue writes listed in Phase 5 run after
the PRs merge; the epic body edit is the parent pipeline's.

## Research Reconciliation — Brief vs. Codebase

| Brief claim | Reality (measured 2026-12-07, HEAD = origin/main `daa0f47305`) | Plan response |
|---|---|---|
| The epic calls the Inngest TLS work "not started" | Both legs ship TLS with verification. Leg 1 (web -> inngest 10.0.1.40:8443): stunnel4 terminator, ADR-294, `apps/web-platform/infra/inngest-tls.tf`, ledger `connections[5]` `cert_verification: on`, flip run 40333905086 (2026-10-26). Leg 2 (sdk_url poll): `https://app.soleur.ai/api/inngest` under Cloudflare strict, ledger `connections[6]`, #12742 closed 2026-12-04 with legal wording PR #13531. Handshake: #10479 closed 2026-12-02 (`origin-tls-probe.sh --require-tls` -> `TLSv1.3 ... TLS-ON-ORIGIN-HOP`). | Tick the epic line with this evidence (R7). |
| #7079 item 1: two false `/v2/` gates in `cloud-init.yml` | `grep -n '/v2/' apps/web-platform/infra/cloud-init.yml` returns nothing; both are gone. The only survivor is the readiness loop in `cloud-init-registry.yml` (the `for i in $(seq 1 30); do curl -s -o /dev/null "http://localhost:5000/v2/"` block at the end of the ZOTEOF launch). Registry user_data: stored 21,552 B vs `REGISTRY_GZIP_BUDGET` 21,600 B (`registry-userdata-budget.test.sh`, 30/30). | Item 1 met for `cloud-init.yml`; survivor re-homed to a new narrow issue (R1). No registry template edit. |
| #7079 item 2: CTO rules wire-or-delete on `zot-entry-gate.sh` | Deleted by PR #10016 (2026-10-11). `git grep zot-entry-gate origin/main` hits only historical docs (ADR-096 note, a postmortem table, two learnings). | Settled by deletion (R2). |
| #7079 item 3 proven live by runs 46202756114 and 46289708912 | Verified in the run logs: `2026-11-28T23:47:07Z Published release web-v0.415.1 (notes_regenerated=true, from this run's PR #13136)` and `2026-11-29T17:34:17Z Published release web-v0.416.0 (notes_regenerated=true, from this run's PR #12967)`, each after `exists as an ORPHANED DRAFT -- will re-publish (self-heal)`. One draft remains: `v3.338.8` (2026-10-14), behind published `v3.421.x`. | Tick; record the orphan-draft decision (R3). |
| #10462/#10463/#10464 may touch the same files | All three edit `scripts/followthroughs/zot-fill-rate-7341.sh` and its test. | One PR, three ordered commits (R5). |
| #13134: remove the shim only after web-2 converges | All four #13134 preconditions measured without SSH (see Research Insights). | Ship as PR-B (R6). |
| Find whether the owner signed the zot accepted-risk record | Unsigned under the A7 bar (CLO ruling). | One owner ask, recorded as Operator-reserved. |

## Research Insights

### Premise Validation (Phase 0.6)

Checked every cited reference with `gh issue view` / `gh pr view` / `git grep` / run logs:

- #10205 OPEN; body identical to the saved copy `/tmp/claude-1000/s/045835313797/scratchpad/epic-10205.md` (diff clean).
- #10136 CLOSED 2026-11-06T07:58Z (private-network in-transit exceptions); #10479 CLOSED 2026-12-02T10:46Z
  (Cloudflare flexible SSL, now strict); #12742 CLOSED 2026-12-04; PR #13531 MERGED 2026-12-04T20:31Z.
  #10538 OPEN, held only for "Q-3 of the 10479 counsel review" (owner's words for the 2026-11-13 acceptance).
- #7079 OPEN; its 2026-10-13 comment already records item 1 (cloud-init.yml) fixed, item 2 deleted by #10016,
  item 3 delivered by #10157; its 2026-11-29 comment records both live publishes.
- #10464, #10462, #10463 OPEN; #13134 OPEN; PR #13132 MERGED 2026-11-28T22:05Z; #12937 CLOSED 2026-11-28T22:05Z.
- #7521 OPEN (parts a/b/c all settled). #11488, #11857 OPEN. #11294, #11923, #11920, #11752, #11218 CLOSED.
- Collision pre-check (`collision-precheck.sh`): no open PR names #7079/#10464/#10462/#10463/#13134 other than this
  branch's own draft PR #13658; the one foreign gate process seen was transient (gone on re-read).

### Property List (Phase 0.6b)

1. P1 - The epic body states the true state of every item it names, each with cited evidence.
2. P2 - A registry store that is already at or over 85% full is reported FAIL within about an hour of a new boot
   or reclaim, not after 25 hours.
3. P3 - There is one implementation of the spoof-resistant trusted-region parse of the `SOLEUR_ZOT_DISK` stream.
4. P4 - The standing fill-rate probe's name and header carry no follow-through tracker number.
5. P5 - Host births and replaces evaluate the normal tree-to-image host-scripts coherence with no image-specific
   exception.
6. P6 - Each #7079 residual has a recorded disposition.
7. P7 - The zot accepted-risk record's signature status is known, and the owner is asked for nothing but the
   signature if it is missing.

### Cut List (Phase 0.6b)

- A reaper step in `reusable-release.yml` for orphaned drafts -> P6 -> the decision record already satisfies
  #7079's acceptance ("A decision recorded"); the R3 ruling rejects new release-deleting machinery.
- One-time deletion of draft `v3.338.8` -> P6 -> covered by the recorded decision; the deletion would add an owner
  authorization for no property.
- A separate level-only fill leg (#10464 option 2) -> P2 -> the hoist inside the existing verdict stage covers it.
- A renewal tracker for the 2027-01-31 zot exception -> P7 -> `scripts/lint-encryption-posture.py` already warns
  at `EXPIRY_WARN_DAYS = 14` and FAILs an expired exception in `ci.yml` (`--repo-sweep`).
- Fixing the registry readiness loop now -> P6 -> a re-homed issue with an event trigger covers the disposition
  without a registry host rebuild (R1).

### Value-proposition measurement (Phase 0.6c)

Not triggered: no item is justified by a cost or performance saving.

### Fill-rate probe (PR-A) - code facts

- Verdict stage order today (`scripts/followthroughs/zot-fill-rate-7341.sh`, the `read -r verdict detail <<<`
  python block): staleness (`age < -300` future-dated, `age > max_age` stale) -> segment on last wipe (`cut`, needs
  `len(seg) >= 12`) -> span gate (`span < min_span` -> `TRANSIENT span=..._under_24h`) -> `cur` = median of the
  trailing 12 -> FAIL `cur >= pmax` -> FAIL slope projection -> PASS. `MIN_SPAN_HOURS=24` is exported near the top.
- R4: move the `cur` median computation and the `cur >= pmax` FAIL branch to between the `len(seg) < 12` gate and
  the span gate; the slope FAIL and PASS stay after the span gate.
- Private parse (`samples="$(... python3 -c ...)"`): JSON-decodes `raw`, cuts `" zot_last_err="`, requires a
  non-`unknown` `boot_id`, bounded `pcent=([0-9]{1,3})(?![0-9])`, UTC-pinned `dt`, newest-boot scoping. Comments
  say "MIRRORS zot_trusted_region / zot_newest_boot / zot_scope_to_boot". The lib's `zot_trusted_region` is
  `sort | sed 's/ zot_last_err=.*//'` on the raw JSONEachRow line, which strips the closing `"}` (measured n=0 from
  144 rows, per #10463).
- `scripts/lib/zot-telemetry-parse.sh` (71 lines) is sourced by `scripts/zot-restart-loop-alarm.sh` (:80) and
  `scripts/followthroughs/zot-restart-plateau-6288.sh` (:48); `registry-htpasswd-stdin-10119.sh`,
  `registry-luks-live-8386.sh` and `zot-last-err-redact-7500.sh` reference it without sourcing it.
  Stale line citations into it (`cloud-init-registry.yml:2335` and ADR-115 cite `:27`; `registry-boot-guard.test.sh`
  cites `:48`) - the new function is APPENDED so no existing line moves; the stale citations are not touched (the
  cloud-init one is a registry user_data byte change, re-homed with R1).
- Harness: `zot-fill-rate-7341.test.sh` stubs `betterstack-query.sh`, synthesizes rows from
  `SPEC="boot,h_ago_start,h_ago_end,pcent_start,pcent_end,count;..."`; post-reclaim cases exist at pcent 5-16 only,
  so the hoist changes no pinned verdict. Floors: `MIN_CHECKS=35` (zero slack) plus a conservation check;
  `scripts/zot-fill-rate-standing-wiring.test.sh` `MIN_CASES=252`.
- Name/header pins (16 non-KB files besides the probe and its test; re-derive with AC4's grep at work time): `.github/workflows/scheduled-zot-restart-loop.yml` (invocation in the
  "Run standing fill-rate probe" step; header regex `zot-fill-rate\[#7341\]` in three `sed -n` header reads and one `sed` prefix strip (:713, :717, :736, :770);
  two reproduce commands; two comments), `scripts/zot-fill-rate-standing-wiring.test.sh` (invocation regex, fake
  probe file, `H_*` header fixtures, reproduce commands), `scripts/lint-betterstack-emitter-read.sh` (table key,
  `MUST_FIND` list, the disposition text's `(:130)` line citation into the probe) and its test,
  `plugins/soleur/test/preflight-discoverability-test.test.ts` (comment), `scripts/lib/test-affected-paths.sh`,
  `scripts/test-all.sh` (`run_suite "scripts/zot-fill-rate-7341"`), `scripts/suite-durations.tsv`,
  `scripts/suite-shard-legs.tsv` (rows keyed by that label), `apps/web-platform/infra/zot-log-shipper.test.sh`,
  `apps/web-platform/infra/zot-image.provenance.md`, `scripts/followthroughs/{inngest-zot-boot-7462.test.sh,
  registry-luks-live-8386.sh, zot-last-err-redact-7500.sh, zot-last-err-redact-7500.test.sh,
  zot-log-channel-7440.sh}`.
- The probe stays under `scripts/followthroughs/` (R5-F1): `scripts/followthrough-exec-bit.test.sh` and
  `scripts/sweep-followthroughs.test.sh` glob `scripts/followthroughs/*.sh`. No open issue carries a
  `soleur:followthrough` directive for it.
- `scripts/test-all.sh` discovers `scripts/lib/*.test.sh` by glob (the list near the top), so the new lib suite
  `scripts/lib/zot-telemetry-parse.test.sh` follows the existing sibling convention (`bearer-curl.test.sh`,
  `doppler-read.test.sh`, ...).
- Infra push-apply: `.github/workflows/apply-web-platform-infra.yml` fires on `apps/web-platform/infra/**`; it ran
  on push 40 times 2026-12-02..07 (38 success, 2 cancelled). PR-A's two infra-path edits are an `.md` and a
  `.test.sh`; neither is rendered into any user_data.
- ADR-096 amendment (fill-rate leg, 2026-10-16) states "Alternatives rejected ... moving the script" and "Known
  seam ... Tracked in #10464, not hoisted here"; both are amended in place.

### Recovery shim (PR-B) - code facts and convergence read

- Shim (PR #13132): `apps/web-platform/infra/server.tf` locals `zot_bridge_recovery_v0415_image`,
  `zot_bridge_recovery_v0415_hostscripts_hash`, `host_scripts_boot_hash` (ternary on `var.image_name`), consumed by
  `hcloud_server.web`'s templatefile as `host_scripts_content_hash = local.host_scripts_boot_hash`;
  `apps/web-platform/infra/scripts/host-image-coherence-preflight.sh` (`terraform console -input=false -var
  "image_name=${PINNED}" <<<'local.host_scripts_boot_hash'`); `.github/workflows/apply-web-platform-infra.yml`
  (two console calls with `-var image_name`, the `image_tag` input description, the crane hint, two `::error::`
  hints naming v0.415.0); `tests/scripts/test-host-image-coherence-preflight.sh` (T7);
  `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md` (`v0.415.0` at :817, :820, :856;
  the digest `bc3e411c3c3a` at :821, :826);
  `scripts/lib/test-affected-paths.sh` (entries added by #13132).
- `hcloud_server.web` has `ignore_changes = [user_data]`; for every image other than the v0415 digest the ternary
  already resolves to `local.host_scripts_content_hash`, so the revert changes no resolved value.
- Convergence read (no SSH), all four #13134 preconditions:
  1. Tunnel restored, mirroring green: #12937 closed 2026-11-28T22:05Z; release runs pass the `zot_bridge` stage.
  2. Current image mirrored into zot: Web Platform Release run 46202756114 passed `zot_bridge` and published
     `web-v0.415.1` at 2026-11-28T23:47Z.
  3. web-2 replaced a second time onto a current image: apply run 46203954064 (`web_host_replace`,
     `WEB_HOST_KEY: web-2`, `image_tag=v0.415.1`, `Apply complete! Resources: 3 added, 1 changed, 3 destroyed.`,
     2026-11-28T23:56Z); the first replace was run 46198436203 on v0.415.0.
  4. Normal fan-out resumed after convergence: Web Platform Release run 47773526949 (2026-12-07, v0.423.2), job
     `verify-peer-deploy`: `Expecting peer deploy verdicts for v0.423.2 from: 10.0.1.11` ...
     `Attempt 10/960: peer 10.0.1.11 reported v0.423.2 complete` / `All expected peers reported v0.423.2 deploy
     completion`. `variables.tf`: `"web-2" = { ... private_ip = "10.0.1.11" ... }`.
  Result: converged. Ruled by CTO agent (R6).

### Zot accepted-risk record - signature read

- Record: #10136 comment 6645392554 (2026-11-04T23:46Z, agent-posted for the owner's in-session confirmation,
  accepted until 2027-01-31). Record file `knowledge-base/legal/audits/2026-11-05-zot-private-network-accepted-risk-10136.md`:
  `## Owner confirmation` reads "Pending". Ledger `scripts/encryption-posture-ledger.json` zot rows
  (`connections[1]`, `connections[4]`): `expires_on` 2027-01-31, `tracking_issue` #10136, justification "...for
  owner confirmation (the A7 mechanism)".
- Comment 6680118696 (2026-11-06T07:58:05Z), full text: "Owner confirmation received (2026-11-06, in-session): the
  zot x2 accepted-risk record in comment 6645392554 is CONFIRMED. Closing per the record's terms." No owner words,
  no provenance line.
- Bar: A7 (CLO 2026-11-02, `2026-11-02-a7-leg2-accepted-risk-ledger-inngest-sdk-url-poll.md`) - precedent comment
  6582099901 carries «I confirm A7 as read», a provenance line and an "Agent-drafted text" disclosure.
- Ruled by CLO agent, 2026-12-07: UNSIGNED (see `decision-challenges.md`).

### Institutional learnings applied

- `knowledge-base/project/learnings/workflow-patterns/2026-11-05-deleting-a-literal-referenced-file-reds-followthrough-varq-ban.md` -
  run `lint-followthrough-varq-ban` after the rename.
- `knowledge-base/project/learnings/best-practices/2026-06-03-path-rename-sweep-exclude-own-migration-artifacts.md` -
  the residual-zero grep excludes this plan, `tasks.md`, `decision-challenges.md` and `session-state.md`.
- `knowledge-base/project/learnings/2026-12-06-shell-wrapper-fd-redirects-and-cross-subtree-affected-edges.md` -
  check `scripts/test-all.sh --affected` output after the rename; sourced libraries need an env-proof guard.
- `knowledge-base/project/learnings/2026-10-23-a-converted-jobs-guard-pinned-its-spelling-and-its-shim-could-not-fail.md` -
  harness cases must be behavioural, not text pins.
- `knowledge-base/project/learnings/2026-12-01-i-pinned-the-template-source-and-each-round-found-a-new-escape-until-i-pinned-the-parsed-render.md` -
  the PR-B replacement for T7 pins the evaluated local, not source spelling.
- `knowledge-base/project/learnings/2026-11-26-i-excused-a-live-value-because-the-plan-could-not-carry-it-and-never-checked-that-it-did-not.md` -
  before dropping the exception, assert no live input carries the excused digest.
- `knowledge-base/project/learnings/2026-12-07-syncing-main-by-merge-reddened-the-rename-guard-and-my-ticked-acs-went-stale.md` -
  re-run each AC after any merge from main before leaving it ticked.
- `knowledge-base/project/learnings/bug-fixes/2026-06-03-draft-release-creates-no-tag-idempotency-must-be-draft-aware.md` -
  context for R3 (drafts carry no tag).
- `knowledge-base/project/learnings/2026-10-11-deleting-a-never-wired-gate-the-comments-i-rewrote-were-the-defects.md` -
  context for R2.

### Other research

- Functional-overlap check: no community skill or agent overlaps (3/3 registries reachable).
- External research: skipped - strong local context, no new library or vendor API.
- CLAUDE.md conventions: worktree-only work, no `git stash`, content anchors over line numbers in citations
  (`cq-cite-content-anchor-not-line-number`), failing test first (`cq-write-failing-tests-before`).

## Implementation Phases

### Phase 0 - Rulings and records (done in planning)

All forks were ruled by the CTO and CLO agents; rows live in
`knowledge-base/project/specs/feat-one-shot-zot-arc-10205-residuals/decision-challenges.md`.

### Phase 1 - PR-A commit 1: #10464, level FAIL before the span gate

1. RED first: add cases to `scripts/followthroughs/zot-fill-rate-7341.test.sh`, written as exact SPECs
   (`boot,from_h,to_h,pcent_from,pcent_to,count`; deepen-plan ran each against a sandbox copy with the hoist):
   - A (boundary): `"$GOOD,2,0,85,85,24"` -> rc 1 `FAIL pcent=85_at_or_over_85` (old order: rc 2 `TRANSIENT span=`);
     at exactly 85 so a `>=` -> `>` change reds;
   - B (post-reclaim): `"$GOOD,30,2.2,100,100,60;$GOOD,2.1,2.1,10,10,1;$GOOD,2,0,90,90,24"` -> rc 1 FAIL carrying
     `_fit_from_reclaim`. The one-sample `10` segment is load-bearing: a single `10,90,24` ramp gives a trailing-12
     median of 73 and rc 2 `TRANSIENT since_reclaim`;
   - C (control, just under): 2 h at 84% (`"$GOOD,2,0,84,84,24"`) -> rc 2 `TRANSIENT span=` (unchanged);
   - D (control, 2 post-drop beats): `"$GOOD,2,0.2,95,95,12;$GOOD,0.1,0,10,10,2"` -> rc 2
     `TRANSIENT span=2.0h_of_history` (the cut does not register below 12 following samples so the trailing-12
     median is still 95, but the median of the last 3 is 10; R4 refinement, `decision-challenges.md`);
   - E (full store, one low newest outlier; this is also the "1 post-drop sample" shape, accepted as a single
     FAIL that self-corrects): `"$GOOD,2,0.1,95,95,12;$GOOD,0,0,10,10,1"` -> rc 1 FAIL, output carries `last=10`.
     Build it from SPEC, not `GLITCH`: the stub stamps the GLITCH row at `now`, the same second as a 0-hours-ago
     SPEC row, so `sorted()` puts the outlier second-newest and a newest-only mutation survives (existing case 11
     has the same flaw);
   - F (control, stale): `"$GOOD,3,1,95,95,24"` -> rc 2 `TRANSIENT newest_sample_60min_old` (staleness still
     precedes the hoisted check);
   - G (control, median not met): ten 40s then the newest two at 99 over 2 h -> rc 2 `TRANSIENT span=` (trailing-12
     median 40);
   - H (parse spoof through the probe): a stub row whose trusted part carries `pcent=-1` and whose
     `zot_last_err=` tail carries `pcent=99` -> the sample is dropped (pairs with the lib fixture, Guard 2 row 1);
   - I (structural): AC3's grep as a counted case (the probe holds no private parse).
   The `TRANSIENT reclaim_at_sample_` arm is unreachable today (the shell requires n >= 12 and a cut needs >= 12
   following samples), so no case targets it. Run the suite against the unmodified probe and record that A, B and
   E fail (H and I land with commit 2).
2. GREEN: in the verdict python block, move the WHOLE block from `tail=` through `ends` (`cur`, `mx_tail`, `mx`,
   `my`, `den`, `slope`, `proj`, `ends` and its `fit_from_reclaim` suffix) above the `span < min_span` check - the
   FAIL line prints `slope` and `ends`, so moving only `cur` would crash python and turn the first early FAIL into
   an UNEVALUATED probe-defect. Then: early level FAIL when `cur >= pmax` AND the median of `ys[-3:]` `>= pmax`; then the span gate;
   then the existing median-only level FAIL, slope FAIL and PASS. `ends` keeps its existing span format. The
   FAIL detail keeps its token shape (`FAIL pcent=<cur>_at_or_over_<pmax>_...`).
3. Update the breach issue text in `scheduled-zot-restart-loop.yml` that states the close rule ("returns TRANSIENT
   while it rebuilds a 24 hour baseline") and the FAIL-arm "refilling toward the threshold" wording so they stay
   true when a FAIL arrives on a young boot.
4. Ratchet `MIN_CHECKS` from 35 by the final number of added rows (A-G in commit 1, H and I in commit 2); keep
   the conservation check exact.
5. Update the probe's header comment and the ADR-096 amendment's "Known seam" bullet (Phase 4).

### Phase 2 - PR-A commit 2: #10463, one shared trusted-region parse

1. RED first: create `scripts/lib/zot-telemetry-parse.test.sh` (sibling convention) with fixtures for a new
   function `zot_samples_json` (name final at work time; append-only): JSONEachRow in, `"<epoch> <pcent>"` lines for
   the newest real boot out, newest boot id written to a caller-supplied path. Cases: a well-formed row; a row whose
   `zot_last_err=` tail carries `boot_id=`/`pcent=99` (must not spoof); `boot_id=unknown` rows dropped; a 4+ digit
   and a 5,000-digit `pcent=` dropped (no crash); `pcent=-1` sentinel dropped; naive UTC `dt` handled with `TZ` set
   to a non-UTC zone; two boots -> only the newest emitted; spoof fixtures that make the FIRST match fail inside the
   trusted region (`pcent=-1` with a tail carrying `pcent=99`; `boot_id=unknown` with a tail carrying
   `boot_id=deadbeef`) - a tail spoof after a valid trusted value proves nothing, because `re.search` stops at the
   trusted match (today's case 7 survives deleting the cut); an empty input -> no output, rc 0. Also cover the
   existing functions minimally (`zot_trusted_region` keeps its exact semantics - one pin that it still strips at
   `zot_last_err=` (with its leading space)).
2. GREEN: APPEND the function at the end of `scripts/lib/zot-telemetry-parse.sh` (no existing line moves), moving
   the probe's python decode verbatim into it; the probe `source`s the lib through its existing `PARSE_LIB`
   variable, which must resolve from the repo root or `BASH_SOURCE[0]`, never from the probe's own directory, so
   commit 3's move cannot break it (it already fails closed with TRANSIENT when the lib is unreadable) and calls it;
   delete the probe's private copy and its "MIRRORS ..." comments, and rewrite the "NOT sourced, and the reason
   is mechanical" comment under the `PARSE_LIB` readability check, which becomes false. The lib stays side-effect-free at load (no `set`
   changes) and the function returns 0 explicitly on the no-data path (an empty `grep` is rc 1 under `set -e`).
   Load contract (a broken lib must never read as an ordinary TRANSIENT, which `ALARM_EXIT` 2/3/4 can suppress):
   `source "$PARSE_LIB" && declare -F <fn> >/dev/null || { echo "TRANSIENT: ..."; exit 2; }` with NO
   `zot-fill-rate:` header line before it, so the workflow classifies it UNEVALUATED and always files the
   probe-defect issue. The probe has no `set -e` and today ignores the parse's exit code, so a lib that loads but
   crashes at call time would surface as `TRANSIENT no_real_boot_id`, which `ALARM_EXIT` 2/3/4 suppresses; check the
   call's rc with the same headerless exit: `samples="$(<fn> "$WORK_BOOT" <<<"$envelope")" || { echo "TRANSIENT:
   <fn> rc=$?"; exit 2; }`, with a RED case where a stub function exits 1. The boot-id output path is the
   function's first argument (`${1:?}`), not an env var. The
   appended block holds only the function definition (no top-level statements or variables). Before naming the
   function, `git grep -n '<fn>'` returns 0.
3. Behaviour preservation: the existing probe harness must stay green with no case edited (only counts).
4. Confirm the existing consumers' suites stay green (`scripts/zot-restart-loop-alarm.test.sh`,
   `scripts/zot-restart-loop-alarm-scrub.test.sh`, `registry-htpasswd-stdin-10119.test.sh`, `zot-last-err-redact-7500.test.sh`,
   `registry-luks-live-8386.test.sh`, `apps/web-platform/infra/registry-boot-guard.test.sh`).

### Phase 3 - PR-A commits 3a and 3b: #10462, standing name

Commit 3a is the pure move plus the path sweep (no content change to the probe, so `git log --follow` and blame
survive); commit 3b is the header token change. The workflow runs the probe from the same checked-out SHA
(`bash scripts/followthroughs/...` in the step), so no producer/consumer skew window exists and the regexes take the
new token only - no dual-token tolerance.

1. (3a) `git mv scripts/followthroughs/zot-fill-rate-7341.sh scripts/followthroughs/zot-fill-rate-probe.sh` and
   `git mv scripts/followthroughs/zot-fill-rate-7341.test.sh scripts/followthroughs/zot-fill-rate-probe.test.sh`.
2. (3b) Header token: `zot-fill-rate[#7341]:` -> `zot-fill-rate:` in the probe and, in the same commit, in the four
   header-handling sites of `scheduled-zot-restart-loop.yml` (three header reads and one prefix strip) and all 17
   occurrences in `scripts/zot-fill-rate-standing-wiring.test.sh` (the `H_*` fixtures, the T3 inline strings and
   the double-escaped mutation text). Issue lookups match on title and label, not the header (no open
   `ci/zot-fill-rate` issue exists today). The wiring test must run the real probe against a stub fixture
   and pipe its stdout through the regex extracted from the workflow YAML (it already executes the step body; add
   a case if the real-probe-through-real-regex path is not covered), not only grep for the token.
3. (3a) Sweep every citation in the 16 non-KB files listed in Research Insights (plus any AC4's grep finds); replace the `(:130)` line citation in
   `scripts/lint-betterstack-emitter-read.sh` with a content anchor (the envelope grep's text).
4. Rename the suite id `scripts/zot-fill-rate-7341` -> `scripts/zot-fill-rate-probe` (the `scripts/<stem>`
   convention, as `scripts/arm-token-revisit-12229` for a file under `followthroughs/`) in `scripts/test-all.sh`, `scripts/suite-durations.tsv` and
   `scripts/suite-shard-legs.tsv` together.
5. Knowledge-base archives keep historical names; live KB docs that describe the CURRENT probe path are updated:
   the ADR-096 amendment and `ADR-184-registry-host-container-log-shipper.md` (the attribution-lead citation).
6. Run `lint-followthrough-varq-ban`, `scripts/followthrough-exec-bit.test.sh`, `scripts/sweep-followthroughs.test.sh`,
   the renamed suite, the standing-wiring suite, `scripts/lint-betterstack-emitter-read.test.sh`,
   `apps/web-platform/infra/zot-log-shipper.test.sh`, the preflight-discoverability test, and
   `bash scripts/test-all.sh --affected`.

### Phase 4 - PR-A docs: ADR-096 amendment and #7079 decision text

1. Amend ADR-096's 2026-10-16 fill-rate amendment in place (no new ordinal; status unchanged):
   - "Known seam" -> resolved: the level FAIL now precedes the span gate (#10464); only the slope verdict still
     needs 24 h; the post-reclaim cover is now this leg after 12 samples (about 1 h), not only the 85% heartbeat.
   - "Alternatives rejected ... moving the script" -> superseded 2026-12-07 (#10462): renamed in place under
     `scripts/followthroughs/`; the infra push-apply it fires is routine and plans no diff.
   - "What pins it" -> new paths, plus `scripts/lib/zot-telemetry-parse.test.sh` (#10463).

### Phase 5 - After PR-A merges (agent-run issue writes; epic edit by the parent)

1. Verify the merge-commit `apply-web-platform-infra.yml` push run planned no changes, and the next hourly
   `scheduled-zot-restart-loop.yml` run's "Run standing fill-rate probe" step printed a `zot-fill-rate: PASS` header.
2. File the R1 re-home issue (registry template free-rider: the readiness loop's 200/401 test and the stale
   `zot-telemetry-parse.sh:27` citation at the `cloud-init-registry.yml` comment; acceptance "fixed on the next
   registry user_data change"; labels `type/chore`, `domain/engineering`, `priority/p3-low`, `deferred-scope-out`).
3. Close #7079 with the summary (item 1 met for `cloud-init.yml` + re-home link; item 2 settled by #10016; item 3
   proven by the two runs, orphan-draft decision R3). Close #7521 with its evidence summary (R8).
4. #10462/#10463/#10464 close via `Closes #N` lines in the PR-A body.
5. Hand the parent the epic target state below.

### Phase 6 - PR-B (own branch): #13134 shim removal

1. Create the branch/worktree `feat-one-shot-13134-remove-v0415-shim` from origin/main (git-worktree skill).
2. RED first: replace T7 in `tests/scripts/test-host-image-coherence-preflight.sh` with a positive pin that
   `hcloud_server.web`'s templatefile argument and both preflight sites (the script and the two workflow console
   calls) evaluate the same local, `local.host_scripts_content_hash`, with no `-var image_name` argument on the console calls (the plan/apply calls keep it) and no
   image-conditional; run it against main and record the failure.
3. GREEN (by hand, not `git revert`: 15 later commits touched these files since `852b086502`): revert server.tf (delete the two recovery locals and `host_scripts_boot_hash`; templatefile uses
   `local.host_scripts_content_hash`), the preflight script, the two workflow `terraform console` calls (only
   those: the plan/apply calls keep `-var="image_name=${PINNED}"`, whose default `:latest` is the ADR-080
   stale-image trap) and their comments/
   `::error::` texts, the break-glass `terraform console ... local.host_scripts_boot_hash` hint (:793), the
   `image_tag` input description, the crane hint and the two "v0.415.0" hints, the runbook's v0.415.0 recovery
   paragraphs (summarize them as historical, cite #13134, and drop the `v0.415.0` and digest tokens so AC11 holds), and in `test-affected-paths.sh`
   (`AFFECTED_TESTS_SCRIPTS_HOST_IMAGE_COHERENCE_PREFLIGHT_PATHS`) keep `server.tf` and the workflow (the T7
   replacement reads them); drop `cloud-init.yml` only if the replacement stops reading it; then run
   `scripts/lint-orphan-test-suites.sh`.
4. Before removal, assert no live input carries the excused digest: `git grep -n 'bc3e411c3c3a'` returns only the
   lines being deleted, and no tfvars/workflow default sets `image_name` to it.
5. Merge gate (primary) - value check (the plan alone cannot catch a changed hash: `user_data` is
   ignore_changes). The real directory needs R2 backend credentials, so evaluate a scratch copy per ref with a
   local-backend override (measured on Terraform 1.17.2 with no credentials):
   `S=$(mktemp -d -t soleur-run.$$.XXXXXXXX); git archive <ref> apps/web-platform/infra | tar -x -C "$S"; cd "$S/apps/web-platform/infra"; printf 'terraform {\n  backend "local" {}\n}\n' > zz_backend_override.tf; terraform init -input=false -lockfile=readonly`,
   then on main `terraform console -input=false -var "image_name=<web-1 live image@digest>" <<<'local.host_scripts_boot_hash'`
   and on the branch `terraform console -input=false <<<'local.host_scripts_content_hash'`. Also run main once with
   the v0.415.0 digest and expect the `8b7b79ba...` hash (the shim was live before removal). Equality reduces to two
   direct checks, recorded too: `git diff --name-only origin/main...HEAD` shares no file with
   `local.host_script_files`, and the live web-1 digest is not `bc3e411c...`. Unequal values block the merge.
6. Drift guard (secondary; not evidence about the hash, which `ignore_changes` hides): the PR's terraform plan (CI plan job or `apply-web-platform-infra.yml` plan output) shows 0 changes
   for `hcloud_server.web["web-1"]` and `["web-2"]`; any diff blocks the merge. After merge, read the push-apply run
   for "No changes" on the web hosts. `Closes #13134` in the PR body.

## What a merge does to production

Derived from every workflow whose `on.push.paths` matches a changed file (`grep -l` of each changed infra basename
across `.github/workflows/*.yml`, then each match's `on:` block), 2026-12-07:

- **PR-A** (first line of its PR body): "Merging this fires `apply-web-platform-infra.yml` on push (path
  `apps/web-platform/infra/**`, via `zot-log-shipper.test.sh` and `zot-image.provenance.md`); no `.tf` or rendered
  template changes, so its plan has no resource change. No registry replace: `registry-host-replace-dispatch.yml`
  and `zot-image-mirror.yml` key on `cloud-init-registry.yml` / `zot-registry.tf` / `variables.tf` /
  `zot-image-oci-archive.sh`, none edited. `infra-validation.yml` runs checks only; `iron-proxy-image-mirror.yml` lists `zot-image.provenance.md` but has
  no push trigger (its advisory `rehearse` job runs on the PR only). The workflow change to
  `scheduled-zot-restart-loop.yml` takes effect on its next hourly run."
- **PR-B** (first line of its PR body): "Merging this fires `apply-web-platform-infra.yml` (path `server.tf`,
  workflow self-path) and `apply-deploy-pipeline-fix.yml` (lists `apps/web-platform/infra/server.tf`). The first
  plans 0 changes for `hcloud_server.web` (the resolved host-scripts hash is unchanged for every non-v0415 image and
  `user_data` is ignore_changes). The second targets `terraform_data.deploy_pipeline_fix` and siblings, whose
  `triggers_replace` hashes the handler files and hooks locals - neither server.tf's text nor the host-scripts hash -
  so it replaces nothing." The merge is the per-command authorization for these routine applies; both runs are read
  after merge (AC13).

## Epic #10205 target state (for the parent's body edit)

| Epic line | Target | Evidence |
|---|---|---|
| Already done: #7079 | `[x]` once Phase 5.3 closes it | runs 46202756114 / 46289708912 (notes_regenerated=true); R1/R2/R3 rulings |
| Phase 1: #7521 (b) | `[x]` (unchanged); add "#7521 closed (R8)"; follow-ups #10462/#10463/#10464 closed by PR-A | PR-A merge sha, first PASS run |
| Phase 3: #10136 | `[x]` | closed 2026-11-06 |
| Phase 3 sub: Owner-only acts | `[x]` for the key-rotation acts (#11294 closed 2026-11-09; #11923, #11920, #11752, #11218 closed); the zot signature moves to its own line below; #11857 and #11488 "parked, standalone" (R8) | issue states |
| Phase 3 sub: "Inngest TLS implementation PR (not started)..." | `[x]` reworded: "Inngest TLS shipped: leg 1 stunnel terminator (ADR-294, flip run 40333905086), leg 2 public sdk_url under Cloudflare strict (#12742, PR #13531); ledger rows connections[5]/[6] cert_verification on" | ledger, R7 |
| Phase 3 sub: #10479 | `[x]` | closed 2026-12-02, origin probe TLSv1.3 |
| New line: zot accepted-risk signature (to 2027-01-31) | `[ ]` Operator-reserved - the CLO's sentence below | CLO ruling UNSIGNED |
| New line (informational): #13134 | `[x]` once PR-B merges | Phase 6 |
| Not in the arc | unchanged: #6897, #9920, #7456 (a), #6126; add #10538 (Q-3, CLO-owned) | R7 |

**What keeps the epic open after PR-A and PR-B merge:** exactly one item - the owner's signature of the zot
accepted-risk record. When it lands: relay it on #10136 in the A7 format, update the record file's
`## Owner confirmation` and the two ledger justifications in one docs PR, tick the line, close the epic.

**Operator-reserved:** the owner gives, in session (or types on #10136), the sentence the CLO drafted:
"On 2026-11-06 I confirmed the zot accepted-risk record in #10136 comment 6645392554 (two zot links, plain HTTP on
the private network, accepted until 2027-01-31). Comment 6680118696 records that confirmation. I read the record
text before confirming."

## Files to Edit

PR-A (this branch):

- `scripts/followthroughs/zot-fill-rate-7341.sh` -> renamed `scripts/followthroughs/zot-fill-rate-probe.sh` (gate order, lib call, header token)
- `scripts/followthroughs/zot-fill-rate-7341.test.sh` -> renamed `scripts/followthroughs/zot-fill-rate-probe.test.sh` (new cases, floor)
- `scripts/lib/zot-telemetry-parse.sh` (append one function)
- `.github/workflows/scheduled-zot-restart-loop.yml`
- `scripts/zot-fill-rate-standing-wiring.test.sh`
- `scripts/lint-betterstack-emitter-read.sh`
- `scripts/lint-betterstack-emitter-read.test.sh`
- `plugins/soleur/test/preflight-discoverability-test.test.ts`
- `scripts/lib/test-affected-paths.sh`
- `scripts/test-all.sh`
- `scripts/suite-durations.tsv`
- `scripts/suite-shard-legs.tsv`
- `apps/web-platform/infra/zot-log-shipper.test.sh`
- `apps/web-platform/infra/zot-image.provenance.md`
- `scripts/followthroughs/inngest-zot-boot-7462.test.sh`
- `scripts/followthroughs/registry-luks-live-8386.sh`
- `scripts/followthroughs/zot-last-err-redact-7500.sh`
- `scripts/followthroughs/zot-last-err-redact-7500.test.sh`
- `scripts/followthroughs/zot-log-channel-7440.sh`
- `knowledge-base/engineering/architecture/decisions/ADR-096-migrate-container-registry-ghcr-to-self-hosted-zot.md`
- `knowledge-base/engineering/architecture/decisions/ADR-184-registry-host-container-log-shipper.md` (probe path citation)

PR-B (branch `feat-one-shot-13134-remove-v0415-shim`):

- `apps/web-platform/infra/server.tf`
- `apps/web-platform/infra/scripts/host-image-coherence-preflight.sh`
- `.github/workflows/apply-web-platform-infra.yml`
- `tests/scripts/test-host-image-coherence-preflight.sh`
- `knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md`
- `scripts/lib/test-affected-paths.sh`

Explicitly NOT edited: `apps/web-platform/infra/cloud-init-registry.yml`, `apps/web-platform/infra/zot-registry.tf`,
`.github/workflows/reusable-release.yml`, `knowledge-base/legal/audits/2026-11-05-zot-private-network-accepted-risk-10136.md`,
`scripts/encryption-posture-ledger.json` (held until the owner's sentence lands), and anything under #6126/#6897.

## Files to Create

- `scripts/lib/zot-telemetry-parse.test.sh` (PR-A)
- `knowledge-base/project/specs/feat-one-shot-zot-arc-10205-residuals/decision-challenges.md` (written in planning)
- `knowledge-base/project/specs/feat-one-shot-zot-arc-10205-residuals/tasks.md` (planning)

## Open Code-Review Overlap

Queried `gh issue list --label code-review --state open --limit 200` (102 open) against every planned path
(2026-12-07):

- #10462, #10463, #10464 (name the probe, the lib, the wiring test, the emitter lint, ADR-096) - **Fold in**:
  `Closes #10462`, `Closes #10463`, `Closes #10464` in the PR-A body.
- #7942 (two `*.mutation.sh` batteries in `plugins/soleur/test/` run in no gate; names `scripts/test-all.sh`) -
  **Acknowledge**: a different concern; PR-A only renames one `run_suite` id in that file.
- #2197 (billing `SubscriptionStatus` refactor; names `apps/web-platform/infra/server.tf`) - **Acknowledge**:
  unrelated to the host-scripts hash locals PR-B reverts.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. A broken PR-A probe either files a false
  `[ci/zot-fill-rate]` issue or misses a filling registry store, in which case the 85% disk heartbeat
  (`soleur-registry-disk-prd`) still pages before image pulls fail; a broken PR-B could make a web host birth abort
  at the coherence preflight; the `terraform console` value check (PR-B merge gate) catches a moved hash before
  merge, since `user_data` is ignore_changes and a plan cannot show it.
- **If this leaks, the user's data is exposed via:** no new vector. No credential, store or connection is added;
  the zot pull credential's existing exposure is the accepted-risk record's subject and is unchanged.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** internal monitoring and a no-op Terraform revert; the worst case is a
  delayed registry alert with an independent heartbeat still in place.
- `threshold: none, reason: the apps/web-platform/infra edits are a test file, a provenance note and a Terraform revert whose plan must show 0 changes for the web hosts; no user-data path is touched.`

## Observability

```yaml
liveness_signal:
  what: the hourly "Run standing fill-rate probe" step of scheduled-zot-restart-loop.yml, printing one `zot-fill-rate: PASS|FAIL|TRANSIENT` header per run (layer 6, workflow run log)
  cadence: hourly
  alert_target: GitHub issue `[ci/zot-fill-rate]` (breach) or the probe-defect issue. The Sentry cron monitor `scheduled-zot-restart-loop` (apps/web-platform/infra/sentry/cron-monitors.tf) reads only `steps.alarm.*` (workflow :631, :661), so it covers a stopped schedule for the whole workflow, not this leg's verdicts
  configured_in: .github/workflows/scheduled-zot-restart-loop.yml
error_reporting:
  destination: GitHub issues filed by the workflow (layer 6 run log `::error::` lines at :781 FAIL and :783 UNEVALUATED underneath)
  fail_loud: probe exit 1 with header `zot-fill-rate: FAIL pcent=<n>_at_or_over_85...` files the breach issue; a run with no header (hdr_count 0) or two headers is UNEVALUATED and sets defect=true unconditionally (:727-731, :747), filing the probe-defect issue regardless of ALARM_EXIT
failure_modes:
  - mode: registry store at or over 85% within 24 h of a new boot or reclaim
    detection: the hoisted level check returns FAIL after 12 samples (about 1 h); layer 6 run log `::error::` (:781)
    alert_route: breach issue `[ci/zot-fill-rate]`
  - mode: probe cannot read the shared parse library, or `declare -F <fn>` fails after `source`
    detection: the probe exits 2 with NO `zot-fill-rate:` header, so hdr_count is 0, the verdict is UNEVALUATED and defect=true regardless of ALARM_EXIT (:727-731, :747); layer 6 run log `::error::` (:783)
    alert_route: probe-defect issue
  - mode: the shared parse function loads but fails at call time
    detection: the call-site rc check exits 2 headerless (Phase 2.2), same UNEVALUATED path; layer 6 run log `::error::` (:783)
    alert_route: probe-defect issue
  - mode: header token drift between probe and workflow after the rename
    detection: hdr_count != 1 -> UNEVALUATED (:729) and scripts/zot-fill-rate-standing-wiring.test.sh in CI; layer 6 run log
    alert_route: CI failure on the PR; probe-defect issue at runtime
  - mode: job timeout (8 min) or cancellation during the fill leg
    detection: a red or cancelled run in the layer 6 run log only; every filing step is gated on `!cancelled()` (:658-659) and the leg is outside Sentry
    alert_route: none (accepted gap; the 85% registry disk heartbeat `soleur-registry-disk-prd` still pages independently)
  - mode: PR-B revert changes a web host's resolved boot hash
    detection: the terraform console value check (PR-B merge gate, Phase 6.5) and the host-image coherence preflight on the next birth/replace (layer 6 run log `::error:: COHERENCE MISMATCH`)
    alert_route: PR merge blocked; apply job fails
logs:
  where: GitHub Actions run logs for scheduled-zot-restart-loop.yml and apply-web-platform-infra.yml; Better Stack SOLEUR_ZOT_DISK source for the raw samples
  retention: GitHub Actions 90 days; Better Stack per the source's retention
discoverability_test:
  command: bash scripts/followthroughs/zot-fill-rate-probe.sh
  expected_output: "PASS"
  credentials_required: "Better Stack Logs read credentials (Doppler, read-only) - the store fill level exists only in the SOLEUR_ZOT_DISK telemetry, which has no unauthenticated read path"
```

## Encryption Posture

No store or connection is introduced or changed. PR-B's `.tf` edit is a revert of a host-scripts hash expression.
The only connection this plan touches is the zot link whose accepted-risk record's signature is reported (rows
unchanged until the owner's sentence lands):

```yaml
at_rest:
  - store: zot registry store (hcloud volume on the registry host, /var/lib/zot)
    mechanism: luks
    evidence: registry_store_not_luks alert soleur-registry-store-not-luks-prd (#8408, verified 2026-10-16, 13/13 rows LUKS)
    defends_against: a seized or RMA'd disk, a raw volume snapshot
    does_not_defend: a running unlocked host, the zot pull or push credential, a compromised registry host
    disclosed_as: not-publicly-claimed
    live_verification: available
in_transit:
  - connection: web hosts -> zot registry (10.0.1.30:5000)
    enforced_at: apps/web-platform/infra/cloud-init.yml (pull by @sha256 from the private address)
    tls: none (plain HTTP on the private network by design)
    cert_verification: off
    does_not_defend: a passive on-net reader of image bytes and the read-only pull credential on 10.0.1.0/24
    disclosed_as: not-publicly-claimed
exception:
  justification: CTO ruling 2026-11-05 (ruled acceptance over a zot TLS build), record #10136 comment 6645392554; owner signature outstanding per the CLO ruling 2026-12-07
  tracking_issue: "#10136"
  reevaluate_when: a sixth host or new tenant on 10.0.1.0/24, any public or cross-network exposure of the registry, or the 2027-01-31 expiry
  expires_on: 2027-01-31
```

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-096 in place (no new ordinal, status unchanged): the 2026-10-16 fill-rate amendment's "Known seam",
"Alternatives rejected ... moving the script" and "What pins it" bullets (Phase 4.1). This reverses a recorded
rejected alternative, so the amendment ships in PR-A, not as a follow-up.

### C4 views

No C4 impact. Read all three files (`model.c4` 1,241 lines, `views.c4`, `spec.c4`) for the actors and edges this
plan touches: external systems `zotRegistry`, `betterstack`, `github`, `publicReader`; the edges `github ->
betterstack` ("Polls the SOLEUR_ZOT_DISK + SOLEUR_PRIVATE_NIC Logs sources ... for the zot restart-loop recurrence
alarm"), `github -> publicReader` (publishes the restart-loop alarm verdict), `hetzner -> zotRegistry`, `github ->
zotRegistry`. None names the probe path, the `#7341` token, the fill-rate leg's gate order or the v0.415.0 shim
(`grep -n -i '7341\|fill-rate\|zot-fill\|0.415' knowledge-base/engineering/architecture/diagrams/*.c4` returns
nothing). No actor, system, container or access relationship changes. `bash plugins/soleur/test/c4-count-parity.test.sh`:
`Failed: 0 / ALL TESTS PASSED` (2026-12-07).

### Sequencing

Both changes are true at merge; no soak-gated status.

## Guard Contract

### Guard 1 — fill-rate level FAIL independent of history span

**Property.** Whenever the newest boot's post-reclaim segment holds at least 12 fresh samples whose trailing-12
median AND trailing-3 median are at or over `PCENT_MAX`, the probe exits 1 with a `FAIL pcent=` header, whatever the segment's span.

**Assembly.** The single verdict python block in `scripts/followthroughs/zot-fill-rate-probe.sh` (chokepoint: the
`print(...)`/`raise SystemExit(0)` arms between the `len(seg) < 12` gate and the span gate) and the shell `case` that
maps the verdict word to the exit code; the workflow consumes only the header and exit code.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move the `cur >= pmax` branch back below the span gate (the old order) | RED (cases A, B, E return TRANSIENT) |
| 2 | Make the verdict stage print nothing / the case arm map FAIL to exit 2 (own dispatch) | RED (FAIL cases see rc 2 "could not classify") |
| 3 | Compute `cur` from `ys[-1]` only instead of the trailing-12 median | RED (case G returns FAIL) |
| 4 | Hoist the level check above the staleness gate | RED (case F returns FAIL instead of TRANSIENT `newest_sample_`) |
| 5 | Drop the trailing-12 median conjunct from the early check (median-of-3 only) | RED (case G returns FAIL) |
| 6 | Drop the median-of-last-3 conjunct from the early check | RED (case D returns FAIL) |
| 7 | Replace the median-of-last-3 conjunct with newest-only `ys[-1]` | RED (case E returns TRANSIENT) |
| 8 | Change `>=` to `>` in the early or the later level check | RED (case A returns TRANSIENT) |

**Harness rows.** (a) Delete case A's expectation line -> `MIN_CHECKS` floor reds. (b) Make the
stubbed `betterstack-query.sh` return zero rows for every case -> every FAIL case reds (rc 2 `no_emission_rows`).
Must-PASS: case C (2 h at 84%) returns TRANSIENT `span=`, not FAIL (existing cases 2/17 already pin a flat PASS).

**Anchor.** `MIN_CHECKS` is a count floor in the same file as the cases; paired with the conservation check
(`passes + fails == cases`) and named case ids, so a substitution that keeps the count still has to keep each named
case's expected verdict.

### Guard 2 — one spoof-resistant trusted-region parse

**Property.** No text after `zot_last_err=` (with its leading space) in a `SOLEUR_ZOT_DISK` message can change any `boot_id`, `pcent` or
sample the fill-rate probe consumes, and the probe holds no private copy of that parse.

**Assembly.** The appended JSON-aware function in `scripts/lib/zot-telemetry-parse.sh` (chokepoint for the JSON
consumer) and the existing `zot_trusted_region` (chokepoint for the line consumers); the probe's single call site.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the `zot_last_err=` (with its leading space) cut from the new function | RED (the `pcent=-1` + tail `pcent=99` fixture and probe case H emit a sample) |
| 2 | Make the new function emit nothing for every input (own dispatch) | RED (well-formed fixture expects one sample line) |
| 3 | Widen the `boot_id` regex to `\S+` | RED (the `boot_id=unknown` + tail `boot_id=deadbeef` fixture; removing the literal `unknown` check alone changes nothing - it is dead code, since `[0-9a-fA-F-]+` cannot match `unknown`) |
| 4 | Add a second, private parse back into the probe after the lib call | RED (probe case I, AC3's grep as a counted case) |
| 5 | Unbound the `pcent` digit count | RED (5,000-digit fixture must be dropped without a crash) |

**Harness rows.** (a) Remove the `source` of the lib in the test file's setup -> every case reds (function
undefined). Must-PASS: a row with extra unknown keys and a trailing `zot_last_err=` (with its leading space) with no spoof text yields the
same sample as the plain row.

**Anchor.** Not a stored-value comparison; not applicable.

### Guard 3 — single host-scripts coherence local (PR-B)

**Property.** `hcloud_server.web`'s templatefile argument and both coherence preflights (the script and the two
workflow console calls) evaluate the same image-independent local, `local.host_scripts_content_hash`.

**Assembly.** `apps/web-platform/infra/server.tf` (`hcloud_server.web` templatefile), `apps/web-platform/infra/scripts/host-image-coherence-preflight.sh`
(WANT computation), `.github/workflows/apply-web-platform-infra.yml` (web-host-create and web-host-replace console
calls) - four executable evaluations (templatefile `server.tf` map entry, preflight script console call, two
workflow console calls), one local. The test anchors on executable lines the way T7 does (comments stripped, the
map entry, per-job blocks), compares each one's local name, keeps `-input=false`, and adds one sweep over `.github`,
`apps` and `scripts` for any `terraform console` line naming `host_scripts`, so a fifth call site (the break-glass
hint at `apply-web-platform-infra.yml` :793 is one today and is rewritten in Phase 6.3) cannot slip past.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Re-add an image-conditional ternary on `var.image_name` in server.tf | RED |
| 2 | Point the test at a nonexistent server.tf path (own dispatch: zero sites checked) | RED (the test requires exactly 4 occurrences found) |
| 3 | Change only the second workflow console call to another local after a compliant first | RED |
| 4 | Re-add `-var "image_name=..."` to the preflight script's console call | RED |
| 5 | Remove `-var="image_name=${PINNED}"` from a workflow plan/apply call (over-broad revert) | RED (the pin asserts those calls keep it) |

**Harness rows.** (a) Make the site counter always return 4 -> mutation 3 must still red because each site's local
name is compared. Must-PASS: whitespace or comment changes around the console call stay green.

**Anchor.** The property is about one name used at four occurrences; the test reads the files at test time, so the code
and the pin cannot drift in one diff without the test reading the changed file.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "the epic body still calls the Inngest TLS work \"not started\". Correct that first." [brief] | Epic target state, Inngest TLS row; R7 | mapped |
| 2 | "#7079: item 3 (release self-heal) is proven live by runs 46202756114 and 46289708912. Tick it in the epic." [brief] | Epic target state, #7079 row; Research Reconciliation | mapped |
| 3 | "the false /v2/ gates in cloud-init" [brief] | R1; Phase 5.2-5.3 | mapped |
| 4 | "a wire-or-delete ruling on zot-entry-gate.sh (CTO rules on it, not the owner)" [brief] | R2 | mapped |
| 5 | "the orphan-draft leak" [brief] | R3; Phase 5.3 | mapped |
| 6 | "#10464 (P2, the 25-hour blind window of the fill-rate leg after a reclaim)" [brief] | Phase 1 | mapped |
| 7 | "then #10462 and #10463 (probe rename and shared-parse reconcile). Batch them if they touch the same files." [brief] | Phases 2-3; R5 | mapped |
| 8 | "#13134: remove the v0.415.0 zot recovery shim, but only after reading that web-2 has converged." [brief] | Research Insights convergence read; Phase 6 | mapped |
| 9 | "find out whether the owner has signed it. If not, the only thing to ask the owner is that signature." [brief] | CLO ruling; Operator-reserved line | mapped |
| 10 | "Out of the arc, do not touch: #6126, #6897." [brief] | Files explicitly NOT edited | mapped |
| 11 | "Finish by updating the #10205 body so every box matches the live issue state, then close the epic or say exactly what keeps it open." [brief] | Epic target state table + "What keeps the epic open" | mapped |
| 12 | "A decision recorded on the orphan-draft leak." [issue #7079] | R3 | mapped |
| 13 | "A decision between the three approaches is recorded and implemented" / "The post-reclaim window is covered by a harness case that fails on the old order" [issue #10464] | R4; Phase 1 | mapped |
| 14 | "One shared parse implementation; the probe carries no private copy of the invariants" [issue #10463] | Phase 2; Guard 2 | mapped |
| 15 | "The script has a standing name and every citation is updated in one change" [issue #10462] | Phase 3 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Probe + test edits/rename, standing-wiring, workflow, lint, tsv/test-all, citation sweep files | asks 6, 7, 13-15 | asked |
| `scripts/lib/zot-telemetry-parse.sh` + new `zot-telemetry-parse.test.sh` | ask 14 ("One shared parse implementation") | asked |
| ADR-096 in-place amendment | — | inferred — justification: the ADR records the rename as a rejected alternative and the seam as open; leaving it unamended leaves ADR-096 recording the rename as rejected and #10464 as an open seam after both ship |
| PR-B files (server.tf, preflight, workflow, test, runbook, test-affected-paths) | ask 8 | asked |
| `decision-challenges.md` | ask 4 ("CTO rules on it, not the owner") | asked |
| R1 re-home issue (drafted inline at filing time) | ask 3 | asked |
| `declare -F` load check in the probe | — | inferred — justification: without it a broken shared lib reads as an ordinary TRANSIENT that `ALARM_EXIT` 2/3/4 suppresses (SpecFlow finding 6) |
| Commit split 3a/3b | — | inferred — justification: keeps the move a pure rename for `git log --follow` and blame (advisor consult) |
| Closing #7521 (Phase 5.3) | ask 11 ("every box matches the live issue state") | asked |
| PR split (A/B) | — | inferred — justification: CTO ruling R6-F2; PR-B's 0-change merge gate needs a single-purpose diff |

### Split Assessment

- Subsystems touched: PR-A 5 (`.github`, `scripts`, `apps/web-platform`, `plugins/soleur`, `knowledge-base`);
  PR-B 5 (`apps/web-platform`, `.github`, `tests`, `knowledge-base`, `scripts`).
- Planned files: PR-A 21 edits + 3 creates; PR-B 6. Estimated changed lines: PR-A ~450, PR-B ~120.
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines.
- Recommendation: split - PR-A (fill-rate batch + ADR + records) and PR-B (#13134), per CTO R6-F2. PR-A stays one
  PR despite 5 roots: the roots come from the rename's citation sweep, which `#10462` requires "in one change".

## Acceptance Criteria

PR-A:

- [ ] AC1: cases A, B and E fail against the pre-change probe (recorded in the PR body) and pass after commit 1;
  controls C, D, F and G return their pinned TRANSIENT tokens before and after.
- [ ] AC2: `scripts/lib/zot-telemetry-parse.test.sh` exists, is discovered by `scripts/test-all.sh`, and is green;
  `git diff --numstat origin/main...HEAD -- scripts/lib/zot-telemetry-parse.sh` shows 0 deletions and the hunk
  starts after the last pre-existing line.
- [ ] AC3: the probe contains no private `zot_last_err=` (with its leading space) split and no `boot_id=` regex
  (`grep -c -e 'zot_last_err="' -e 'boot_id=(' scripts/followthroughs/zot-fill-rate-probe.sh` = 0; the two
  `json.loads(` in `attribution_lead` stay); it sources the lib with the `declare -F` load check.
- [ ] AC4: `git grep -n 'zot-fill-rate-7341' -- . ':!knowledge-base/**/archive/**' ':!knowledge-base/project/plans/2026-12-07-chore-zot-registry-arc-10205-residuals-plan.md' ':!knowledge-base/project/specs/feat-one-shot-zot-arc-10205-residuals/**'`
  returns only historical KB records (learnings, post-mortems, past plans outside archive) and no file under
  `.github/`, `scripts/`, `apps/`, `plugins/`, `tests/`; `git grep -nE '#7341\\*\]' -- .github scripts apps plugins tests`
  returns 0 lines (27 hits on main today, the four escaped workflow regex sites included; a fixed-string
  `'#7341]'` misses the `\]`-escaped forms).
- [ ] AC5: green: renamed probe suite, `scripts/zot-fill-rate-standing-wiring.test.sh`,
  `scripts/lint-betterstack-emitter-read.test.sh`, `scripts/followthrough-exec-bit.test.sh`,
  `scripts/sweep-followthroughs.test.sh`, `lint-followthrough-varq-ban`, `apps/web-platform/infra/zot-log-shipper.test.sh`,
  `apps/web-platform/infra/registry-boot-guard.test.sh`, the lib consumers' suites (Phase 2.4), the preflight-discoverability
  test, `bash scripts/test-all.sh --affected`, and `bash plugins/soleur/test/c4-count-parity.test.sh`.
- [ ] AC6: `git diff --stat origin/main...HEAD -- apps/web-platform/infra/` lists only `zot-log-shipper.test.sh`
  and `zot-image.provenance.md`; `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/cloud-init-registry.yml apps/web-platform/infra/zot-registry.tf apps/web-platform/infra/variables.tf`
  exits 0.
- [ ] AC6b: `BASELINE_DECLARED_PROBES` in `plugins/soleur/test/preflight-discoverability-test.test.ts` is bumped
  by one with its PLACEMENT/TRUTH/NO-SUBSTITUTE comment (this plan declares `credentials_required`), and that test
  is green in the full `bun` battery.
- [ ] AC7: ADR-096's fill-rate amendment no longer says "not hoisted here" or lists moving the script as rejected
  without a superseded note; it names the new probe path and the lib suite.
- [ ] AC8: PR-A body carries `Closes #10462`, `Closes #10463`, `Closes #10464` and `Ref #10205`, `Ref #7079`.

After PR-A merges:

- [ ] AC9: the merge-commit push run of `apply-web-platform-infra.yml` shows no resource changes; the next
  `scheduled-zot-restart-loop.yml` run's probe step logs a `zot-fill-rate: PASS` (or a reasoned FAIL) header with
  `hdr_count` 1.
- [ ] AC10: the R1 re-home issue exists; #7079 and #7521 are closed with summaries citing the evidence in this plan.

PR-B:

- [ ] AC11: `git grep -n -e zot_bridge_recovery -e host_scripts_boot_hash -e bc3e411c3c3a -e 8b7b79ba5513 -- . ':!knowledge-base/**/archive/**' ':!knowledge-base/project/plans/2026-12-07-chore-zot-registry-arc-10205-residuals-plan.md' ':!knowledge-base/project/specs/feat-one-shot-zot-arc-10205-residuals/**'`
  on the PR-B branch returns nothing outside historical KB records (learnings, post-mortems, past plans); the
  runbook carries none of the tokens; `git grep -n 'v0.415.0'
  -- .github apps tests scripts` returns nothing.
- [ ] AC12: the T7 replacement fails on main and passes on the branch; the full
  `tests/scripts/test-host-image-coherence-preflight.sh` suite is green.
- [ ] AC13: the PR body records the `terraform console` value check (main `local.host_scripts_boot_hash` with the live
  web-1 digest equals branch `local.host_scripts_content_hash`); the PR's terraform plan shows no change for
  `hcloud_server.web` (both keys);
  the post-merge `apply-web-platform-infra.yml` and `apply-deploy-pipeline-fix.yml` push runs show no web-host
  change and no `deploy_pipeline_fix` replace; any infra-config re-push the deploy-pipeline-fix verifier starts is
  traceable to pre-existing drift, not this diff. PR body carries `Closes #13134`.

Epic:

- [ ] AC14: the parent's #10205 body matches the target-state table, and the only unticked line is the zot
  accepted-risk signature (Operator-reserved).

## Domain Review

**Domains relevant:** Engineering, Legal

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled R1-R8 plus F1/F2 (rows in `decision-challenges.md`): re-home the registry readiness
loop, settle zot-entry-gate by deletion, record the orphan-draft limit, hoist the level FAIL, one PR in three
commits under `scripts/followthroughs/zot-fill-rate-probe.sh`, full shim revert on its own PR with a 0-change plan
gate, tick the Inngest TLS line, close #7079/#7521 and park #11857/#11488.

### Legal

**Status:** reviewed
**Assessment:** CLO agent ruled the zot accepted-risk record UNSIGNED under the A7 bar and drafted the single owner
sentence; the record file and ledger reword wait for it (CTO: no conditional wording). #10538 Q-3 is separate and
does not block #10205; flagged to the CLO for its 2026-12-10 row lapse.

No Product/UX surface: no UI file is created or edited.

## Test Scenarios

- unit (A): 24 samples over 2 h at exactly 85% on a new boot -> exit 1 `zot-fill-rate: FAIL pcent=85_at_or_over_85`
  (old order: exit 2 TRANSIENT span).
- unit (B): the three-segment reclaim SPEC -> exit 1 FAIL carrying `_fit_from_reclaim`.
- unit (C): 2 h at 84% -> exit 2 `TRANSIENT span=`.
- unit (D): twelve 95s then two 10s on a young boot -> exit 2 `TRANSIENT span=2.0h_of_history`.
- unit (E): twelve 95s then one newest 10 (SPEC-built) -> exit 1 FAIL with `last=10`.
- unit (F): a stale 95% history -> exit 2 `TRANSIENT newest_sample_60min_old`.
- unit (G): ten 40s then two 99s over 2 h -> exit 2 `TRANSIENT span=`.
- unit (H, I): sentinel-plus-tail spoof row dropped; no private parse in the probe.
- unit: a stub parse function that exits 1 -> headerless `TRANSIENT: <fn> rc=1`, exit 2.
- unit (lib): well-formed row, sentinel-plus-tail spoofs (`pcent=-1`/tail `pcent=99`; `boot_id=unknown`/tail
  `boot_id=deadbeef`), oversize pcent, two boots, empty input.
- integration: `scripts/zot-fill-rate-standing-wiring.test.sh` executes the workflow's probe step body with the
  renamed path and the new header token, and the filing steps' conditions (`MIN_CASES` ratcheted if cases added).
- unit (PR-B): the T7 replacement reds on main (ternary present) and greens on the branch.
- Regression: the existing 26 `expect` rows of the probe suite keep their verdicts.

## Dependencies & Risks

- The header token change must land in the probe, the workflow and the wiring test in one commit; a split would
  file a probe-defect issue on the next hourly run.
- PR-A and PR-B both edit `scripts/lib/test-affected-paths.sh` (different entries); whichever merges second
  rebases.
- The zot exception expires 2027-01-31; `lint-encryption-posture.py` warns from 2027-01-17 and FAILs on expiry in
  CI. Renewal (a new acceptance) or a TLS build is a future owner/CTO decision, not asked now.

## Sharp Edges

- `rows_scoped="$n"` in the probe makes `too_few_samples` always benign (workflow :752-753), so the probe's
  "PARSE problem" branch is dead code. Pre-existing; Phase 2 moves this parse, so either compute `rows_scoped`
  from the boot's rows before parsing or leave it and note it in the PR body - do not widen the gap.

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will
  fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Do not "fix" the stale `zot-telemetry-parse.sh:27` citation in `cloud-init-registry.yml`: that is a registry
  user_data byte change and rebuilds the sole image-pull host (re-homed with R1).
- Append, never insert, into `scripts/lib/zot-telemetry-parse.sh`; other files cite its line numbers.
- Do not write the zot record file or ledger justification as "confirmed" in any PR before the owner's verbatim
  sentence is relayed on #10136.
- AC4's residual grep must exclude this plan, `tasks.md`, `decision-challenges.md` and
  `session-state.md`, which cite the old name by design.
