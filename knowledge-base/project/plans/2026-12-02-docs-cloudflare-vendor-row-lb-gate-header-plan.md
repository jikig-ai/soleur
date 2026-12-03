---
title: "docs(legal): record the Soleur-account move and Cloudflare Load Balancing on the Cloudflare vendor rows; correct the lb-weight-gate.sh header (Ref #12931)"
type: docs
date: 2026-12-02
slug: docs-cloudflare-vendor-row-lb-gate-header
branch: feat-one-shot-12931-cf-vendor-row-lb-gate-header
issue: 12931
closes: none
lane: procedural
---

# docs(legal): Cloudflare vendor rows record ADR-329 and Load Balancing; lb-weight-gate.sh header correction (Ref #12931)

## Enhancement Summary

**Deepened on:** 2026-12-02
**Sections enhanced:** Merge Effect, Scope Check, Phase 4, Phase 5, Acceptance Criteria
**Agents used:** soleur:legal:clo (marker wording), soleur:engineering:cto (gate comment scope),
soleur:engineering:review:code-simplicity-reviewer (independent accuracy pass). The full skill and agent
fan-out was scaled down for a 3-file text edit.

### Key Improvements
1. Both markers were corrected by the CLO. "Same DPA" became "same processor and standard Self-Serve terms",
   with an explicit note that the 2026-03-19 verification is of the legacy account. "Now in use" became
   "moved", because Load Balancing was billed on the legacy account from 2026-10-31.
2. The gate comment scope was widened to B+ (whole header plus body comment 170-171) by CTO ruling. Two
   overclaims in the draft were softened to match ADR-068's "weight 0 is not a wall".
3. The merge effect is now stated: merging fires `apply-web-platform-infra.yml`, which plans main
   unchanged, and `web-platform-release.yml`, a routine release of unchanged code.
4. The insertion-only check was replaced. The word-diff "nothing removed" check false-fails on `CDN;`, so the
   plan now uses a marker-strip `diff` against `HEAD`, dry-run on a scratch copy. The comment-only check is
   now a count rather than a negated grep.
5. Independent review applied:
   - The line-172 `Short-` orphan is fixed.
   - The "pooling" vocabulary is defined once in the header.
   - The SCOPE CAVEATS range is corrected to 37-42.
   - A byte-exact, once-only marker count (`1 1`) and a numstat check were added for compliance-posture.
   All legal checks were dry-run on scratch copies with the markers inserted.
   Two trims were declined because they would override the CLO and CTO rulings (`decision-challenges.md`).

### Gates (mechanical, 2026-12-02)
4.6 pass (threshold `none` with scope-out, because `apps/web-platform/infra/` is a sensitive path). 4.7 pass:
`probe-verb-gate.sh` rc 0, and the probe ran under `timeout 15s` with `PATH=/usr/local/bin:/usr/bin:/bin`
and printed `web2_standby=true`. 4.8 pass (0 PAT hits). 4.12 pass (1 unfenced Scope Check, no `unmapped`,
`Recommendation: single PR`). 4.9, 4.10, 4.11, 4.13 and 4.55 did not trigger: no UI, no store or connection,
no guard deliverable, no new task, no deploy-mechanism change. Cited #13396, #12983, #13199, #13387, #6480,
#13415, #13372 and #13173 were resolved live, a2a8949cd6 is an ancestor of `origin/main`, and the
`domain/legal` label exists.

## Overview

A records-only fix for CLO residual P3-3 on #12931 (comment 7353640230), left over from the #12983
register-supersede review that merged as a2a8949cd6 (PR #13396). Three files change, and behaviour does not:

1. `knowledge-base/legal/compliance-posture.md`: one dated in-place marker on the Cloudflare vendor row
   (line 144). It records that the `soleur.ai` zone and its Terraform moved to the Soleur Cloudflare account
   (ADR-329). It also records that Cloudflare Load Balancing now runs on that account: pool `web-1` was
   created 2026-12-02T15:42:35Z and load balancer `app.soleur.ai` 2026-12-02T15:42:36Z.
2. `knowledge-base/legal/article-30-register.md`: one dated in-place marker on the Cloudflare row of the
   Vendor / Sub-Processor Mapping (line 462). It cross-references ADR-329 and #12931 in a one-line diff.
3. `apps/web-platform/infra/lb-weight-gate.sh`: a comment-only correction. The header still calls web-2 an
   "OUT.OF.BAND standby" and the gate "anti-pooling". (The plan writes the first phrase with `.` instead of
   the hyphen because the plan write guard bans the literal.) In fact the gate does not refuse pool
   membership. It refuses a serving weight above 0, or serving-rotation membership, unless Conditions A and
   B hold. web-2 has been a weight-0 member of pool `web-1` since 2026-12-02T15:42:35Z.

The PR body says `Ref #12931`, never `Closes`. #12931 is the Cloudflare-account migration epic, and it stays open.

**No new disclosure.** The CLO ruled that there is no new recipient, sub-processor, location or transfer.
Cloudflare, Inc. is already recorded as edge proxy and TLS termination, and health checks carry no personal
data. Both legal markers are description updates.

**Boundary (hard).** Neither legal marker may add, edit or mention R2 custody. The R2 notes on these rows
belong to #13199 P6, which another session owns (CLO ruling on #13199 comment 7279103731 item 4). ADR-329's
title mentions R2, so the markers cite the ADR by number only and describe only the zone side.

## Research Insights

**Premise Validation (Phase 0.6).**
- #12931 is OPEN (`infra(cloudflare): migrate Terraform to the new Soleur account and zone after the
  2026-11-18 registration move`). Its comment 7353640230 is the source, and its text matches the brief.
- ADR-329 exists at
  `knowledge-base/engineering/architecture/decisions/ADR-329-cloudflare-zone-resources-live-on-the-soleur-account-r2-stays.md`
  (status `accepted`, `issue: 12931`). Neither legal file mentions `ADR-329` or `12931` today (`grep -c` = 0 on both).
- The Cloudflare vendor row is at **line 144** of compliance-posture.md, not ~142 (line 141 is Hetzner).
  The register's Cloudflare mapping row is at **line 462**.
- Run 46917580092 (`CF LB overlay (staging convert + GA)`, success, started 2026-12-02T15:41:03Z) created the
  resources. Its `ga_overlay` log prints `Creation complete` for `cloudflare_load_balancer_monitor.web[0]`,
  `cloudflare_load_balancer_pool.web_1[0]` and `cloudflare_load_balancer.app[0]`. The runner flushes its log
  in batches, so every one of those lines carries 15:42:37Z. The times 15:42:35Z and 15:42:36Z, accurate to the
  second, come from the CLO's P3-3 finding (Cloudflare `created_on`). Evidence class per claim: the creation is
  printed in the run log, and the seconds are recorded in the #12931 P3-3 finding.
- `apps/web-platform/infra/cloudflare-lb.tf`: pool `web-1` and LB `app.soleur.ai` use `var.cf_account_id`,
  which ADR-329 pins to the Soleur account. The add-on was "bought 2026-11-29 on the Soleur account".
  `knowledge-base/operations/expenses.md` shows a **legacy-account** Load Balancing line (billed from
  2026-10-31, cancelled at period end 2026-12-21). Load Balancing is therefore not new to Soleur: it moved
  accounts. The CLO corrected the markers to say this.
- Collision pre-check (`collision-precheck.sh 12931`): PR #13415 is this branch's own draft. PR #13372 is a
  runbook change and touches none of the three files. The `test-all.sh` processes belong to another worktree
  (#13315) and are unrelated. Open draft PR #13387 edits article-30-register.md only in the PA-39 hunk
  (`@@ -857,14 +857,14 @@`), far from line 462.
- Gate behaviour, checked locally. With weight `0`, host `web-2` and an empty rotation, the gate prints
  `web2_standby=true serving_weight=0 not_in_rotation` and exits 0. With weight `1` it prints
  `gate_fail sub_condition=A_peer_allowlist_empty` and exits 1. This confirms the corrected framing: weight 0
  passes, and weight above 0 has to pass Conditions A and B.

**Property List (Phase 0.6b).**
- P1. A reader of the compliance-posture Cloudflare row learns that the zone and its Terraform are on the
  Soleur account (ADR-329) and that Load Balancing (pool `web-1`, LB `app.soleur.ai`, with creation times)
  runs there. The marker also says that no recipient, sub-processor, location or transfer changed.
- P2. A reader of the Art. 30 register's Cloudflare mapping row can find ADR-329 and #12931 from it.
- P3. A reader of the lb-weight-gate.sh header sees the gate's real contract and web-2's real state. A host at
  weight 0 passes, whether or not it is in the pool. A weight above 0, or rotation membership, needs
  Conditions A and B. web-2 has been a weight-0 pool member since 2026-12-02T15:42:35Z.
- P4. Nothing about R2 custody changes on either legal row.
- P5. The gate's behaviour and its test-derived input census are unchanged.

**Cut List (Phase 0.6b).** The ask proposes no mechanism, only three text edits, so nothing is cut. The
register's `last_reviewed:` frontmatter bump is deliberately left out to keep the register diff to one line (P2).

**Relevant learnings.**
- `2026-10-04-a-supersede-note-must-enumerate-what-it-supersedes-and-what-stays-live.md`: each marker
  names what it updates ("as to the CDN and edge-proxy role") and leaves every other cell live.
- `2026-10-18-a-record-pr-said-measured-where-the-evidence-was-printed.md`: use the strongest word the
  evidence supports and no stronger. "Created" is printed. "Weight 0 routes no traffic" is not shown.
- `2026-10-11-a-marker-copied-into-seven-cells-copied-its-over-claim-seven-times.md`: one marker per row,
  and no copied over-claim.
- ADR-068 addendum 2026-11-29 ("Weight 0 is not a wall", CTO ruling D1): Cloudflare documents weight 0
  as no pool traffic, but nothing shows that every path avoids web-2. The gate header must not say web-2 is
  "routed no traffic". It defers to the addendum instead.

**Census guard on the gate file.** `lb-weight-gate-with-marker.test.sh` (`gate_read_vars`) derives the
gate's input variables from **non-comment** lines only (`sed -E '/^[[:space:]]*#/d'`). Every edited line
must stay a full-line `#` comment. No test pins the strings `anti-pooling` or the standby phrase (CTO check).

## Files to Edit

- `knowledge-base/legal/compliance-posture.md`: line 144 (Cloudflare Inc row). Marker A goes in right after
  the words `Global CDN` in the scope cell, before `; **R2 object custody`. No other text on the row changes.
- `knowledge-base/legal/article-30-register.md`: line 462 (Cloudflare Inc mapping row). Marker B goes in right
  after `TLS termination + DDoS protection.` in the Notes cell. One-line diff; the frontmatter is not touched.
- `apps/web-platform/infra/lb-weight-gate.sh`: comment lines only. These are header lines 2, 11-14, 23-25,
  32 and 37-42, plus body comment lines 170-171. The exact text is in Phase 3.

## Files to Create

None. The only new files are planning artifacts: this plan,
`specs/feat-one-shot-12931-cf-vendor-row-lb-gate-header/tasks.md` and `decision-challenges.md`.

## Implementation Phases

### Phase 1: compliance-posture.md Cloudflare row (line 144)

Insert **marker A** from `## Approved Marker Text`, copied exactly, right after `Global CDN` and before
`; **R2 object custody for the CLA evidence archive**`. Use a single leading space. Leave the `AUTO`,
`2026-03-19`, `DPF + SCCs + CBPR` and Notes cells alone, and every R2 sentence with them. Anchor the
`Edit` on the content `| Cloudflare Inc | AUTO | 2026-03-19 | DPF + SCCs + CBPR | Global CDN;`, never on
the line number.

### Phase 2: article-30-register.md Cloudflare mapping row (line 462)

Insert **marker B** right after `TLS termination + DDoS protection.` in the row that starts
`| **Cloudflare Inc** (processor)`. Anchor on `TLS termination + DDoS protection. **For activity 12`.
The diff must be a single line (`git diff --numstat` on the file = `1 1`).

### Phase 3: lb-weight-gate.sh comment correction (CTO ruling B+)

Replace the comment lines below. Every replacement line starts with `#`. Leave the `web2_standby=true`
echo (output contract) untouched. Re-read the current lines before editing: the numbers were read on
`8139305f6e`. Anchor each edit on the old text, not the number.

Line 2 becomes:
```
# lb-weight-gate.sh — the rebuilt ADR-068 §(c) / ADR-143 D3 serving-weight gate (named the anti-pooling gate before 2026-12-02; #6575 rebuild, #6459).
```

Lines 11-14 (the `# WHY THIS EXISTS.` paragraph, up to `pool web-2 into serving before the flip preconditions hold.`) become:
```
# WHY THIS EXISTS. web-2 has been a weight-0 member of Cloudflare pool `web-1` since 2026-12-02T15:42:35Z
# (run 46917580092, #12983): health-checked, and at weight 0, which Cloudflare documents as no pool traffic
# (what weight 0 does not promise: ADR-068 addendum 2026-11-29). A request routed to web-2 before the
# ADR-068 Phase-3 flip hits the empty /workspaces (the sole copy is web-1's volume) = the "workspace-gone"
# single-user incident. The gate refuses a serving weight above 0, or serving-rotation membership, unless
# Conditions A and B hold; it does not refuse pool membership at weight 0. In this file "pooling" and
# "being pooled" mean putting web-2 into serving (weight above 0 or in rotation), never weight-0 membership.
```

Lines 23-25 (from `# verbatim but run ONLY when web-2 is actually being pooled` to `pre-flip pooling FAILS: the definition of a real guard.`) become:
```
# verbatim but run ONLY when web-2 is put into serving (weight>0 OR in rotation) — exactly when
# the flip-authorization shape must hold. So a correct weight-0 config PASSES, and an illegal
# pre-flip serving weight FAILS: the definition of a real guard.
```

Line 32 becomes:
```
# The COMMITTED-CONFIG serving-weight assertion (dns.tf resolves to exactly one web-1 app record, the
```

Lines 37-42 (from `# change or DNS repoint (runtime state);` to `# advisory window carries bounded risk today.`) become:
```
# change or DNS repoint (runtime state); the LB exists since 2026-12-02 (#12983), so "web-2 serving
# weight/DNS managed only via Terraform, drift-detected" is owed now. (2) it runs in the
# `deploy-script-tests` CI job, which is currently ADVISORY (not in ruleset-ci-required.tf — a commit
# that raises web-2's weight reddens CI but does not BLOCK merge); promote it to required (#6480).
# Since web-2 joined the pool at weight 0, its weight is one variable away from serving, so this
# advisory window is no longer bounded by Phase 6.
```

Lines 170-171 (the `# The PASS branch that fixes the #6575 flaw:` comment, two lines) become:
```
# The PASS branch that fixes the #6575 flaw: web-2 weight==0 AND not in the serving rotation is the
# correct NON-SERVING state (a weight-0 pool member, or absent) — the state a correct pre-flip config is in. Short-
```

The line keeps its trailing `Short-` because line 172 (`# circuit FIRST, before ANY Condition A/B evaluation, ...`)
continues it, and line 172 stays as it is.

**Amended after planning (Ruled by CTO agent, 2026-12-02, decision-challenges row "Reviewer P2"):** the
body comments that use "pooling" to mean serving are ALSO reworded to "serving" / "put into serving" wording
matching lines 23-25: line 173 (`A+B run only when pooling`), lines 183-184 (`web-2 IS being pooled ...
illegal pre-flip pooling`) and line 371 (`pooling requested`). Comment lines only; anchor on the old text.
The WHY-block definition sentence stays. `lb-weight-gate.test.sh:39` is not edited.

### Phase 4: Follow-up for the CLO's non-blocking item

The CLO flagged a non-blocking follow-up. The record should confirm that the Soleur Cloudflare account is held
by the same controller entity (Jikigai) and that the Self-Serve terms and DPA were accepted on that account,
because the 2026-03-19 verification covered only the legacy account. Try a read-only check first, for example
a Cloudflare API `GET /accounts/<soleur-account-id>` with a token already in Doppler. If that check does not
settle the question, file a GitHub issue that is milestoned per `knowledge-base/product/roadmap.md`, labelled
`domain/legal` (the label was verified to exist on 2026-12-02), and references #12931 and this PR. Record the issue number in the PR body. Do not edit the marker
text to resolve it in this PR.

### Phase 5: Verify

- `bash apps/web-platform/infra/lb-weight-gate.test.sh` exits 0 (about 30 s locally).
- `bash apps/web-platform/infra/lb-weight-gate-with-marker.test.sh` exits 0, so census parity is unchanged.
  The baseline on `8139305f6e` before any edit was rc 0 with `138 passed, 0 failed, 2 skipped` (about 24 s),
  and `lb-weight-gate.test.sh` was rc 0 (about 30 s). The pass count after the edit must still be 138.
- Comment-only check: `git diff -U0 apps/web-platform/infra/lb-weight-gate.sh | grep -cE '^[+-][^-+#]'` prints `0`.
  This is a count, not a negated grep, so a pattern that fails to compile (rc 2) prints no `0` and the check fails.
- `git diff --numstat knowledge-base/legal/article-30-register.md` prints `1	1	...`.
- Insertion-only check on each legal file. Removing the one inserted marker must restore `HEAD` byte for byte.
  The checks below were dry-run on a scratch copy during planning and printed nothing. A word-diff
  "nothing removed" check does NOT work here: marker A sits between `CDN` and `;`, so the word `CDN;` shows
  up as changed even though no character was removed.
  `diff <(git show HEAD:knowledge-base/legal/compliance-posture.md) <(sed 's/ \[\*\*Updated 2026-12-02 (#12931, ADR-329)[^]]*\]//' knowledge-base/legal/compliance-posture.md)`
  and the same command for `knowledge-base/legal/article-30-register.md`. Both must print nothing. The
  `[^]]*` stop works because neither marker contains an inner `]`.
- Byte-exact and once-only: this prints `1 1`. It counts each approved marker, taken verbatim from this plan's
  fenced blocks, in its target file. A paraphrased, duplicated or missing marker gives something other than `1 1`:
  `python3 -I -c 'import re,sys; p=open(sys.argv[1]).read(); s=p[p.index("\n## Approved Marker Text\n"):]; m=re.findall(r"```\n(.*?)\n```", s, re.S)[:2]; print(open(sys.argv[2]).read().count(m[0]), open(sys.argv[3]).read().count(m[1]))' knowledge-base/project/plans/2026-12-02-docs-cloudflare-vendor-row-lb-gate-header-plan.md knowledge-base/legal/compliance-posture.md knowledge-base/legal/article-30-register.md`
- `git diff --numstat knowledge-base/legal/compliance-posture.md` prints `1	1	...`. The numstat lines for both
  files also show that the diff is not empty, which the R2 check below cannot show by itself.
- R2 boundary: `git diff --word-diff=porcelain knowledge-base/legal/ | grep '^+[^+]' | grep -c 'R2'` prints 0.

## Merge Effect (does merging this alone mutate production?)

No new configuration or code reaches production. The merge does fire two routine push workflows, because
`lb-weight-gate.sh` sits under `apps/web-platform/`. Both workflow triggers were read on `8139305f6e`:

- **`apply-web-platform-infra.yml`** (`paths: apps/web-platform/infra/**`). The diff touches no `.tf`,
  cloud-init or host-rendered file. A non-comment grep of `apps/web-platform/infra/*.tf` finds no reference
  to the gate. So this run plans main's existing configuration and adds nothing of this PR's.
- **`web-platform-release.yml`** (`paths: apps/web-platform/**`; `reusable-release.yml` `check_changed` uses
  `path_filter: "apps/web-platform/ ..."`). This cuts a version and runs the normal release and deploy of
  unchanged application code, as any merge under `apps/web-platform/` does. It is not a deploy-mechanism
  change, so the Phase 4.55 downtime gate does not apply. The gate itself is not baked into the image: it runs
  from the repo in `cf-lb-overlay.yml`, `web-platform-release.yml` and `workspaces-luks-verify.yml`.

The PR body's first line states both effects. Do **not** add `[skip-web-platform-apply]`. A skip-token line in
any commit of a coalesced push suppresses the apply for every PR in that push, which could include a sibling's
(learning `2026-12-02-my-queue-read-checked-one-entry-and-called-it-the-queue.md`).

## Approved Marker Text

Ruled by CLO agent, 2026-12-02 (see `decision-challenges.md`). Copy each marker exactly as written.

**Marker A** (compliance-posture.md, after `Global CDN`):

```
[**Updated 2026-12-02 (#12931, ADR-329), as to the CDN and edge-proxy role:** the `soleur.ai` zone moved to the Soleur Cloudflare account on 2026-11-18, and Terraform manages its zone- and account-bound resources there (ADR-329). Cloudflare Load Balancing, used before the move on the legacy account, now runs on the Soleur account: pool `web-1` was created 2026-12-02T15:42:35Z and load balancer `app.soleur.ai` 2026-12-02T15:42:36Z (run 46917580092), with a health monitor that probes each origin. Same processor (Cloudflare, Inc.) and the same standard Self-Serve terms, DPA and transfer mechanism: no new recipient, sub-processor, location or transfer, and the health checks carry no personal data. The 2026-03-19 verification was made on the legacy account and has not been repeated for the Soleur account. Description update only; the date and status cells are unchanged.]
```

**Marker B** (article-30-register.md, after `TLS termination + DDoS protection.`):

```
[**Updated 2026-12-02 (#12931, ADR-329), as to the edge-proxy role (activities 1, 2, 4, 5):** the zone and its Terraform moved to the Soleur Cloudflare account; Cloudflare Load Balancing for `app.soleur.ai` has run on that account since 2026-12-02 (Cloudflare row of `compliance-posture.md`). Same processor and standard Self-Serve terms; the 2026-03-19 verification is of the legacy account. No new recipient, sub-processor, location or transfer.]
```

## Open Code-Review Overlap

None. No open `code-review` issue names any of the three files (checked 2026-12-02 across 200 open issues).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "amend the Cloudflare vendor row (~line 142) to record (a) the move of the zone and Terraform to the Soleur Cloudflare account (ADR-329) and (b) the Load Balancing service now in use" | Phase 1, marker A (the row is at line 144) | mapped |
| 2 | "do NOT add or edit any R2 custody note on that row" | Phase 1 anchor + AC4 R2 check | mapped |
| 3 | "add a one-line ADR-329 / #12931 cross-reference with a dated in-place marker" | Phase 2, marker B; AC3 numstat `1 1` | mapped |
| 4 | "header comment only: it still calls web-2 \"an OUT.OF.BAND standby\" and the gate \"anti-pooling\". Correct it" (hyphen shown as `.`, see Overview) | Phase 3 | mapped |
| 5 | "No behaviour change." | Phase 5 comment-only count check; AC5, AC6 | mapped |
| 6 | "PR body must say \"Ref #12931\", NOT Closes" | Frontmatter `closes: none`; AC7 | mapped |
| 7 | "keep the register edit to a single line to minimise conflict" | Phase 2; AC3 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Markers A and B | "dated in-place marker", "one-line ADR-329 / #12931 cross-reference" | asked |
| Gate header lines 2 and 11-14 | "it still calls web-2 ... and the gate \"anti-pooling\". Correct it" | asked |
| Gate header lines 23-25, 32, 37-42 and body comment 170-171 | — | inferred — justification: the same event made them stale in the same file. The CTO agent ruled them in scope (B+) so the file does not contradict itself. Comment-only. |
| "at weight 0, which Cloudflare documents as no pool traffic" instead of the CTO draft's "routed no traffic" | — | inferred — justification: an accuracy fix that matches ADR-068 addendum 2026-11-29 ("Weight 0 is not a wall") and the #12983 legal markers |
| "its weight is one variable away from serving" instead of the CTO draft's "one var.web2_lb_weight change makes it serve" | — | inferred — justification: the push apply excludes the LB trio (cloudflare-lb.tf header), so a merged variable alone does not serve. This keeps the CTO's risk point without overclaiming the mechanism |
| "used before the move on the legacy account" in both markers | — | inferred — justification: CLO ruling Q2. expenses.md shows a legacy-account Load Balancing line billed from 2026-10-31, so "new" would be false |
| Unrepeated-verification sentence in both markers | — | inferred — justification: CLO ruling Q1. The Self-Serve DPA is accepted per account, and the 2026-03-19 check covered only the legacy account |
| Phase 4 follow-up (Soleur-account holder and DPA acceptance) | — | inferred — justification: CLO ruling Q1 non-blocking item. A deferral without a tracking issue is invisible (`wg-when-deferring-a-capability-create-a`) |
| `## Merge Effect` and the no-skip-token rule | — | inferred — justification: the gate path is under `apps/web-platform/infra/**`, so merging fires `apply-web-platform-infra.yml`. The PR must state that, and must not suppress sibling applies |

### Split Assessment

- Subsystems touched: 2 (`knowledge-base/legal/`, `apps/web-platform/infra/`)
- Planned files: 3 | Estimated changed lines: about 20 (2 legal lines, about 18 comment lines)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing at runtime. The gate's code and outputs are
  unchanged; only comments and legal-record prose move. The failure that matters is a wrong record: a CNIL
  reviewer or counsel reading the Cloudflare row would see either no Load Balancing, or a marker that wrongly
  touches R2 custody or claims an unrepeated DPA verification.
- **If this leaks, the user's data is exposed via:** no exposure vector. No data path, credential or disclosure
  changes, and the markers record that health checks carry no personal data.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the change is records-only and comment-only, with no runtime path
  changed and no new recipient. `aggregate pattern` would need a repeated user-facing effect, and there is none.
- `threshold: none, reason: the only code-path file touched (lb-weight-gate.sh) changes comment lines only, proven by the Phase 5 comment-only diff check, so no user-impacting behaviour can change.`

## Observability

The gate's existing signal is unchanged. This block points to it so preflight Check 10 can run it.

```yaml
liveness_signal:
  what: lb-weight-gate.sh stdout line web2_standby=true on the weight-0 branch, and the stderr gate_fail sub_condition line on refusal
  cadence: per cf-lb-overlay.yml gated dispatch (serve and drain arms)
  alert_target: the cf-lb-overlay.yml run conclusion (a red run on gate_fail)
  configured_in: apps/web-platform/infra/lb-weight-gate.sh
error_reporting:
  destination: GitHub Actions run log of cf-lb-overlay.yml
  fail_loud: "gate_fail sub_condition=<id> on stderr, exit 1"
failure_modes:
  - mode: a comment edit accidentally becomes a code line and changes the gate's input census
    detection: lb-weight-gate-with-marker.test.sh scn_allow_parity in the deploy-script-tests CI job
    alert_route: red CI on the PR
logs:
  where: GitHub Actions run logs
  retention: 90 days (GitHub default)
discoverability_test:
  command: bash -c 'env -i PATH=/usr/bin:/bin SOLEUR_WEB2_SERVING_WEIGHT=0 SOLEUR_GATED_HOST=web-2 SOLEUR_SERVING_ROTATION= bash apps/web-platform/infra/lb-weight-gate.sh'
  expected_output: web2_standby=true
```

## Domain Review

**Domains relevant:** Legal, Engineering

### Legal

**Status:** reviewed
**Assessment:** The CLO agent ruled on 2026-12-02. (Q1) "Same DPA" was not approved: the Self-Serve agreement
and its DPA are accepted per account, and the 2026-03-19 check covered only the legacy account. The marker now
says "same processor and the same standard Self-Serve terms, DPA and transfer mechanism" and states that the
verification has not been repeated for the Soleur account. This creates no new disclosure obligation. (Q2)
Load Balancing is not new, since the legacy account was billed for it from 2026-10-31, so both markers say it
moved. (Q3) The R2 boundary is respected.

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled B+. The whole header block and the line 170-171 body comment are
corrected. "Anti-pooling" is kept as a former name so greps from ADR-143, ADR-263, the 9372 runbook and
`web-platform-release.yml` still land here. The comment states the open advisory-window risk (#6480). The
change is comment-only, so behaviour does not change.

No Product/UX surface. No new infrastructure (Phase 2.8 reviewed, nothing to route), no data store or
connection (Phase 2.11 skip), no guard deliverable (Phase 2.12 skip), no architectural decision (Phase 2.10
skip: the plan records ADR-329 and does not change it).

## Acceptance Criteria

- [x] AC1. The compliance-posture.md Cloudflare row carries exactly one new marker, beginning
      `[**Updated 2026-12-02 (#12931, ADR-329)`, right after `Global CDN` with one leading space. The Phase 5
      marker-strip `diff` against `HEAD` prints nothing.
- [x] AC2. That marker matches marker A byte for byte (the Phase 5 marker-count command prints `1 1`). It names pool `web-1` at `2026-12-02T15:42:35Z`,
      load balancer `app.soleur.ai` at `2026-12-02T15:42:36Z` and run `46917580092`.
- [x] AC3. article-30-register.md: `git diff --numstat` = `1 1`. Marker B matches byte for byte, and
      `grep -c 'ADR-329' knowledge-base/legal/article-30-register.md` = 1.
- [x] AC4. R2 boundary: the inserted text in both legal files contains no `R2` (Phase 5 porcelain check = 0).
- [x] AC5. lb-weight-gate.sh: every changed line is a `#` comment (the Phase 5 count check prints `0`).
      `grep -ciE 'out.of.band' apps/web-platform/infra/lb-weight-gate.sh` = 0. `grep -c 'anti-pooling'` = 1,
      and that one hit is the line-2 alias.
- [x] AC6. `bash apps/web-platform/infra/lb-weight-gate.test.sh` and
      `bash apps/web-platform/infra/lb-weight-gate-with-marker.test.sh` both exit 0.
- [x] AC7. The PR body contains `Ref #12931` and none of `Closes #12931`, `Fixes #12931` or `Resolves #12931`.
      Its first line is the `## Merge Effect` answer. No commit on the branch has a `[skip-web-platform-apply]` line.
- [x] AC8. Phase 4 outcome is in the PR body: either the read-only evidence, or the filed follow-up issue number.

## Test Scenarios

- Both gate suites pass unchanged (behaviour is unchanged).
- The discoverability probe prints `web2_standby=true`.
- For each legal file, stripping the marker restores `HEAD` byte for byte (Phase 5).

## References

- #12931 comment 7353640230 (CLO residual P3-3); PR #13396 / a2a8949cd6 (#12983 supersede markers)
- ADR-329; ADR-068 addendum 2026-11-29; ADR-143 D2/D3
- `apps/web-platform/infra/cloudflare-lb.tf`; run 46917580092; `knowledge-base/operations/expenses.md` (legacy LB line)
- #13199 P6 (owner of the R2 boundary); #13387 (concurrent register edit, PA-39 hunk); #6480 (deploy-script-tests required check)

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6.
- The two legal files have very long lines: each table row is several KB. Use `Edit` with the short unique
  anchors from Phases 1 and 2. Never use a line-number `sed`.
- Do not "fix" the register's stale `last_reviewed:` frontmatter. That would add a second diff line and widen
  the conflict surface with #13387.
- Markers A and B contain backticks and `**`. Paste them exactly. Do not let an editor turn the ASCII hyphens
  in `zone- and account-bound` into other dash characters.
