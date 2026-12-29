---
title: "docs: record the bastion connector activation, flip the step-3 addenda to live, and record the #10136 void (#12867 PR 1)"
type: docs
date: 2026-12-17
slug: docs-12867-bastion-connector-activation-status-flip
branch: feat-one-shot-12867-bastion-roles-closeout
issue: 12867
closes: none
priority: p2
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# docs: record the bastion connector activation and flip the step-3 addenda (#12867 PR 1)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). (No `spec.md` exists for this branch.)

## Enhancement Summary

**Deepened on:** 2026-12-18
**Sections enhanced:** Proposed Solution (F.3 added), Files to Edit, Observability, Acceptance Criteria (AC11b),
Test Scenarios, Sharp Edges, Domain Review (Legal), Scope Check
**Agents used:** soleur:legal:clo (ruling L4); halt gates 4.6-4.13 run inline; citation, anchor and baseline-gate
checks run inline (see Key Improvements)

### Key Improvements

1. **Legal sweep completed (CLO L4).** The 2026-12-04 counsel review (#12742) recorded "accepted to 2027-01-31" as
   `TRUE` six days after the void fired, and the Article 30 register carries two live copies of the same claim. Both
   files join PR 1 with append-only markers (F.3, AC11b); this supersedes CLO L2(c) as to the register.
2. **Observability gate satisfied.** `scripts/encryption-posture-ledger.json` is not a docs path, so deepen-plan
   Phase 4.7 applies. The section now names the CI lint as the signal and a `jq` probe on the bastion row
   (verb-gate checked: `probe-verb-gate.sh` exit 0).
3. **Every plan anchor verified unique** in its target file (29 anchors, `grep -cF` each = 1). The wrapped legal phrase
   is confirmed by `tr '\n' ' ' | grep -cF` = 1.
4. **Baselines measured** on `4a838ef49b`: c4-model-freshness 4/4 and c4-count-parity pass (~22 s); markdown-lint on
   the six original `.md` targets clean; no-human-steps lint OK; `lint-legal-registers.sh` and
   `lint-art30-reverification.sh` exit 0; ledger lint PASS (12.7 s).

### New Considerations Discovered

- Citations verified live: commits `17e35e35a1` (#14293), `79025e9511` (#14272), `3ebe707679` (#14290),
  `b5f61d53d6` (#14232) are on `origin/main` with matching subjects; #13479 merged 2026-12-04T05:51:57Z as the CLO
  text states; all 22 cited issue and PR numbers (including #12742 and #13531, added by F.3) resolve with the stated state. Labels `legal` and `domain/legal` exist
  for the Phase 1.1 issue.
- `guards_pqc.py` MB-9 calls an `expires_on` lapse "a repo-wide merge freeze on the day it lands"; that is now a
  named failure mode in `## Observability`, tied to the tracking issue.
- No code path reads `[prod-unmeasured]`; the lint only requires `pqc_evidence` of at least 8 characters when
  `pqc_kex` is `hybrid-mlkem` (`sweep.py`), which the new string satisfies.

## Overview

Epic #12867 (web-1 retirement step 3, ADR-327; parent epic #9421) moves the management-plane roles from web-1 to the
bastion. The connector move C-b (#14293, `tunnel_connector_holders = ["web-2", "bastion"]`) merged as `17e35e35a1`, and
its activation replace passed the after-read on 2026-12-17 (#12867 comment 7821190344).

This branch is **PR 1 only**: a docs-and-records PR. It records that activation where the records still say
"adopting", flips three older bastion addenda whose cited evidence shows their replace passed, marks the "J-d gated
on M4" line superseded, and, per the CLO ruling, records that the #10136 zot accepted-risk record has been void
since the bastion joined 10.0.1.0/24 on 2026-11-28. No `.tf`, no workflow, no script logic, and no production act.
PRs 2-4 and the close-out are later branches (see "Follow-on sequence").

PR body: `Ref #12867` (not `Closes`). The epic stays open until J-d and J-e land.

## Research Reconciliation — Brief vs. Codebase

| Brief claim | Reality (worktree at `4a838ef49b`, origin/main `66c76fa3f0`) | Plan response |
|---|---|---|
| ADR-327 connector addendum "approx L711/L723" | Header at L711; the "C-b flip note" paragraph at L719-725 | Edit both anchors by content, not line |
| ADR-114 "~L576" | Three sentences: L505 (historical note), L569, L576 | Mark all three |
| model.c4 "~L466/L521/L1242" | L466 (tunnel technology), L521 (bastion description), **L996** (`hetzner -> tunnel`), **L1251** (`bastion -> tunnel`; L1242 has moved) | Edit four anchors |
| Ledger "~L795 [prod-unmeasured]" | L795, the `pqc_evidence` of "bastion cloudflared connector -> Cloudflare edge"; no lint or test keys on the token | Replace the string (CTO D5) |
| Kernel marker L431 "may already be done" | #14290 (`3ebe707679`) appended a "Delivery update ... Status: live" bullet but left the L431 header reading "adopting" | Flip the header only (CTO D1) |
| L475 (PR B), L543 (J-log) flip only where the comment shows the replace passed | 7486110320: replace `47843776211` passed, runbook steps 4 and 5 pass. 7528591360: replace `48140425384` passed, J-log booted; reader `tail-unproven` minutes after boot | Flip both; J-log cites a fresh tail-proof read (CTO D2) |
| "Find any test/lint that pins these status strings" | None. `rg -F` over `scripts/`, `plugins/soleur/test/`, `apps/web-platform/test/`, `.github/`, `tests/` for `adopting until C-b`, `[prod-unmeasured]`, `after C-b's activation`, `web-2 live now`, and ADR `Status:` headers: no assertion | The gates that do read these files are listed in Test Scenarios |
| `local.jump_holder` is `"web-1"` | `apps/web-platform/infra/tunnel.tf:41` `jump_holder = "web-1"` (set by #14272, J-c standby drain); ADR-327 does not record #14272 | One sentence in the C-b activation record (CTO D4) |
| Regenerate `model.likec4.json` with the repo's generator | `bash scripts/regenerate-c4-model.sh` (wrapper over `plugins/soleur/scripts/render-c4-model.sh`); freshness gate `plugins/soleur/test/c4-model-freshness.test.sh` | Never hand-edit the JSON |
| (not in brief) | Sweep found the #10136 zot accepted-risk record's void trigger "a server beyond the five attached to 10.0.1.0/24" fired at the bastion's birth (2026-11-28); C-b made the bastion an origin connector on that record's link (2) | CLO ruling L1-L3: markers and an addendum in this PR, one tracking issue, one operator item outside this PR |

## Research Insights

### Premise Validation (Phase 0.6)

- #12867 OPEN, #9421 OPEN, #12871 OPEN, #14247 OPEN (fixed by the parallel draft PR #14248; not touched here).
- Collision pre-check (`collision-precheck.sh 12867`): the only open PR naming #12867 is this branch's #14359. The
  foreign `test-all.sh` processes belong to an unrelated worktree.
- Evidence re-read first-hand on 2026-12-17:
  - Replace run `50142777254`: Apply web-platform infra, `workflow_dispatch`, head `17e35e35a1`, `success`,
    created 19:50:06Z.
  - Census run `50144948389` (Scheduled: Inngest Health Watchdog, a `workflow_dispatch` run, head `83cf0aa0c8`),
    log line at 20:01:35Z, verbatim:
    `SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=2 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_strict pq_connectors=2 non_pq_connectors=0 unreadable_pq_connectors=0 tunnel=fb8aa7b5`.
    Connector lines: `id=a9366575 ... client_id=a9366575-0891-4b21-9270-7b3601c914ac` and
    `id=d2f0c18b ... client_id=d2f0c18b-c476-4d94-b26b-96d1a536001a`.
  - Dials, all `success`, `workflow_dispatch` on `main`, exactly 10 each:
    `jump-dial-probe.yml` `50146293811` (20:07:56Z) through `50148104582` (20:17:01Z);
    `registry-zot-inventory.yml` `50148272455` (20:17:52Z) through `50156515877` (21:00:37Z);
    `canary-status.yml` `50157546363` (21:05:51Z) through `50159161857` (21:14:08Z). Spot check: the first and last
    canary runs each carry one `sandbox_canary={` line; the first jump dial logs `SOLEUR_JUMP_DIAL v=1 holder=web-1`.
  - Comments 7416180704, 7486110320, 7528591360 and 7821190344 read with `gh api repos/jikig-ai/soleur/issues/comments/<id>`.
  - J-log tail proof (CTO agent, read-only, 2026-12-17T23:01Z):
    `doppler run -p soleur -c prd_terraform -- bash scripts/bastion-jump-log-read.sh --since '2026-12-17 20:00:00'`
    exited 0 with `SOLEUR_JUMP_LOG_VERDICT outcome=no-jump-use reason=none events=0 holes=0 gaps=0 refused=0 rows=6 since=1797537600 until=1797548486`.
    `until` decodes to 2026-12-17T23:01:26Z. `reason=none` is the reader's tail proof over the window (its header);
    `no-jump-use` is expected while the holder is web-1.

### Property List (Phase 0.6b)

1. A reader of ADR-327 sees, on the header line, that the C-b connector, PR B, J-log and kernel-marker addenda are
   live, with the evidence a click away.
2. A reader of ADR-327 learns the jump holder is web-1 until J-d, and that "J-d gated on M4" no longer applies.
3. ADR-114, the C4 model and the bastion runbook stop describing the bastion connector as future.
4. The ledger's bastion-connector PQC row cites a dated measurement instead of `[prod-unmeasured]`.
5. The legal records and ledger cells that rest on "five servers on 10.0.1.0/24" stop claiming an acceptance that has
   been void since 2026-11-28, and a tracked issue owns the cure.
6. An incident responder reading `zot-registry-revert.md` knows `connections=0` now means both connectors are down.

### Cut List (Phase 0.6b)

- Re-running the census or the dials → property 1 and 4 → already measured in the cited runs; the brief rules out a re-read.
- Editing the `tunnel_connector_holders` comment in `apps/web-platform/infra/variables.tf` ("active on the bastion after C-b's activation replace") → property 3 → no `.tf` in scope; the comment dates when the change takes effect and stays true (CTO D12).
- Editing `plugins/soleur/skills/registry-breakglass-mirror/SKILL.md` (D7), workflow guard strings (D10), `betterstack-log-query.md` "The post-cutover holder verdict" (D11), ADR-289's `it_connector_census()` bullet (D9) → still true; routed to named follow-ons.
- A new ADR → no new decision; this PR records state against existing ADR-327 and ADR-114 decisions.
- `breach-register.md`, the 2026-11-02 and 2026-11-13 A7 records → CLO L2(c): still true or windows ended before the bastion existed. (`article-30-register.md` was on this list until deepen-plan: CLO L4 moved it into scope, see F.3.)

### Relevant files

- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`
- `knowledge-base/engineering/architecture/decisions/ADR-114-one-tunnel-many-connectors-ingress-must-be-origin-relative.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4` (+ generated `model.likec4.json`; `views.c4` L85/L88 already include `platform.infra.tunnel` and `platform.infra.bastion`)
- `scripts/encryption-posture-ledger.json` (L652 and L697 zot rows; L791/L795 bastion connector row); schema `scripts/encryption-posture-ledger.schema.json`; lint `scripts/lint-encryption-posture.py`
- `knowledge-base/engineering/operations/runbooks/bastion-host.md` (L12 state line; "The tunnel connector" L670-735)
- `knowledge-base/engineering/operations/runbooks/zot-registry-revert.md` (L150-153)
- `knowledge-base/legal/audits/2026-11-05-zot-private-network-accepted-risk-10136.md`
- `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md`
- Precedent commits: `3ebe707679` (#14290, appended delivery record), `17e35e35a1` (#14293, C-b docs edits), `79025e9511` (#14272, J-c standby drain)

### Institutional learnings applied

- `2026-06-29-c4-source-edit-requires-regenerate-model-json-orphan-suite.md`: regenerate and commit the JSON in the same change; the freshness suite runs only under `test-all.sh`, so run it directly.
- `best-practices/2026-06-18-likec4-exits-0-on-syntax-error-gate-on-diagnostic-not-just-element-count.md`: read the renderer's diagnostics, not only its exit code.
- `2026-09-22-one-shared-json-leaf-made-every-pair-of-prs-conflict.md`: on a JSON conflict, regenerate from merged `.c4` sources; never hand-merge.
- `2026-11-18-a-supersession-note-on-top-does-not-reach-the-line-a-reader-acts-on.md`: mark each overridden line, not only a summary note.
- `2026-12-16-vendor-invoice-entity-check-and-append-only-dpa-status.md`: when flipping a status, keep the prior text verbatim (the `was:` clause).
- `2026-10-12-a-ledger-renewal-restated-the-plans-unmeasured-claims-as-facts.md`: replace `[prod-unmeasured]` only with a dated, sourced measurement.
- `2026-09-17-evidence-verdicts-need-verbatim-provenance-not-summarized-attribution.md`: quote the census line verbatim.
- `2026-09-27-a-status-flip-sweep-must-include-the-legal-registers-that-state-the-mechanism.md`: the sweep that found the #10136 void.
- `2026-12-11-a-docs-pr-asserted-what-a-suite-covers-without-reading-its-assertions.md` (same epic): do not claim what a gate covers without reading it.

### Conventions

- ADR text is append-only in spirit: the status header is rewritten with a `was:` clause; evidence goes in a dated
  appended bullet; superseded lines get an inline `(Superseded <date>: ...)` marker, as ADR-327 already does at L350/L355.
- Cite content anchors, not line numbers (`cq-cite-content-anchor-not-line-number`).
- Dates are UTC. Where the CLO's drafted wording says "2026-12-18", use `date -u +%F` at edit time.

### Stack Skills

- soleur:typescript-node (repo signature; this plan edits no TypeScript)
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform; this plan edits no app code)

### Functional overlap

`soleur:engineering:discovery:functional-discovery`: no community skill worth installing; `soleur:architecture` and
the repo's renderer already cover this.

## Proposed Solution

Every edit below is located by its quoted content (`cq-cite-content-anchor-not-line-number`); line numbers are hints
from `4a838ef49b`. Verbatim insert text is in fenced blocks: copy it exactly. Evidence goes once, in the ADR-327
activation records; ADR-114, C4 and the runbooks point there instead of repeating run IDs (plan review, simplicity).

### A. ADR-327 (status headers, activation records, two superseded markers)

1. **Kernel-marker header** (addendum "2026-12-02 (#13157, the kernel marker)"). Old (unique with its trailing clause):
   `**Status: adopting until the post-merge replace.** The repository carries the target state from template PR A's merge;`
   New:

   ```text
   **Status: live (delivered 2026-12-04; see the Delivery update of 2026-12-16 below; was: adopting until the post-merge replace).** The repository carries the target state from template PR A's merge;
   ```

   The existing "Delivery update (2026-12-16, #13554 ...)" bullet stays as is.
2. **PR B header** (addendum "2026-12-05 (#12867 PR B, sshd behind the closed ruleset ...)"). Old:
   `**Status: adopting until the post-merge replace.** The repository carries the target state from B's merge;`
   New:

   ```text
   **Status: live (2026-12-07, #12867 comment 7486110320; see the Activation record below; was: adopting until the post-merge replace).** The repository carries the target state from B's merge;
   ```

   Append after that addendum's last bullet (the one starting `- **The stored budget.** Measured with B and its review round`):

   ```text
   - **Activation record (2026-12-07, #12867 comment 7486110320):** replace run `47843776211` at `6998012311` replaced server `178955730` with `179411088` (private IP 10.0.1.70 and host key kept); runbook steps 4 (kernel marker) and 5 (sshd delivery trail and monitor) passed.
   ```

3. **J-log header** (addendum "2026-12-07 (#12867 J-log, the jump login log)"). Old:
   `**Status: adopting until the replace that boots it.**` New:

   ```text
   **Status: live (booted 2026-12-08, #12867 comment 7528591360; tail proven 2026-12-17; see the Activation record below; was: adopting until the replace that boots it).**
   ```

   Append after that addendum's last bullet (the one starting `- **The stored budget.** \`bastion.test.sh\` BUDGET, fixture inputs, 2026-12-07`):

   ```text
   - **Activation record (2026-12-17, #12867):** first booted by replace run `48140425384` (server `179612616`); that read, minutes after boot, was `not-flowing reason=tail-unproven rows=1`, as expected (comment 7528591360). Tail proof on the current host `181384015`, read by the CTO agent at 2026-12-17T23:01Z (ruling D2, recorded with PR #14359): `scripts/bastion-jump-log-read.sh --since '2026-12-17 20:00:00'` printed `SOLEUR_JUMP_LOG_VERDICT outcome=no-jump-use reason=none events=0 holes=0 gaps=0 refused=0 rows=6` (`no-jump-use`: the jump holder is web-1).
   ```

   (Cite the PR, not the spec path: spec files move to `specs/archive/` at ship.)
4. **C-b connector header** (addendum "2026-12-07 (#12867 connector PR)"). Old:
   `**Status: adopting until C-b's activation replace passes its after-read.**` New:

   ```text
   **Status: live (2026-12-17, #12867 comment 7821190344; see the Activation record below; was: adopting until C-b's activation replace passes its after-read).**
   ```

   Leave the dated "C-b flip note (2026-12-16, #12867)" paragraph unchanged. Insert, as a new paragraph directly after
   it (after the sentence ending `docs PR flips this addendum to live/accepted.`):

   ```text
   **Activation record (2026-12-17, #12867 comment 7821190344):** the after-read passed. Replace run `50142777254` at `17e35e35a1` replaced server `181097155` with `181384015` (10.0.1.70, host key unchanged); the identity project holds `connector_id=a9366575-0891-4b21-9270-7b3601c914ac` for that server. Census run `50144948389`: `verdict=ok count=2 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_strict pq_connectors=2 non_pq_connectors=0 unreadable_pq_connectors=0`, live client ids `a9366575…` (the bastion's) and `d2f0c18b…` (web-2's). Heartbeat `soleur-bastion-prd` `paused=false status=up`. Dials on `main`, ten sequential runs each, all `success`: `ssh.` by `jump-dial-probe.yml` (`50146293811` to `50148104582`), `registry.` by `registry-zot-inventory.yml` (`50148272455` to `50156515877`), `deploy.` by `canary-status.yml` (`50157546363` to `50159161857`). The jump holder is `web-1` (`local.jump_holder` in `tunnel.tf`, returned by the J-c standby drain #14272 for this replace, DR-1) until J-d's R10 re-flip to `"bastion"`.
   ```

5. **M4 line** (addendum "2026-12-13, CI key custody move"). Old: `  - The J-d plan is gated on M4 (CTO E5).` New
   (wording corrected at plan review: the R11 freeze is inert while web-1 holds the jump, and M4's job was done by
   Track A G1b; the CTO's decision, superseded, is unchanged):

   ```text
     - The J-d plan is gated on M4 (CTO E5). (Superseded 2026-12-17: M4 belonged to the Track B custody suite that the 2026-12-15 addendum below retires, and its job, rebuilding the bastion with only the new key, was discharged by Track A G1b (#14232, rebake run `49772673436`). J-d is the R10 re-flip of `local.jump_holder` to `"bastion"`; from J-d on, the R11 birth-input freeze in `bastion.test.sh` (active while `jump_holder == "bastion"`) guards the birth inputs. Ruled by CTO agent, 2026-12-17.)
   ```

6. **J-b2 paragraph marker** (CTO D4's own rationale; plan review P1). The paragraph in "Addendum: 2026-12-12, J-b2"
   that starts `J-c (#12867, #14049) returned the jump to web-1 for the G1b` ends with
   `this flip returns \`local.jump_holder\` to \`"bastion"\`.` Append to that same paragraph:

   ```text
    (Superseded 2026-12-17: the J-c standby drain #14272 returned the holder to `web-1` for C-b's activation replace, DR-1; it stays `web-1` until J-d's R10 re-flip. See the connector addendum's Activation record.)
   ```

7. Do not edit the J-a header ("accepted", CTO D3), the rest of the J-b2 addendum, or frontmatter `status: active`.

### B. ADR-114 (three inline markers, one form)

In the 2026-09-29 amendment's historical note and the "Amendment 2026-12-07 (#12867 connector PR)", append the same
marker `(joined 2026-12-17; ADR-327 connector addendum, Activation record)`:

- `and the bastion joins it after C-b's activation)*` → `and the bastion joins it after C-b's activation (joined 2026-12-17; ADR-327 connector addendum, Activation record))*`
- `one web host plus, after C-b, the bastion.` → `one web host plus, after C-b, the bastion (joined 2026-12-17; ADR-327 connector addendum, Activation record).`
- `and the bastion joins it after C-b's activation.` (the `+ **The 2026-09-29 line "web-2 still runs no connector"**` bullet) → `and the bastion joins it after C-b's activation (joined 2026-12-17; ADR-327 connector addendum, Activation record).`

Each old string occurs once today (the first ends `activation)*`, the third `activation.`).

### C. C4 model (four strings, no evidence tokens) and regeneration

- `tunnel` `technology`: `web-2 live now, bastion joins at C-b's activation replace;` → `both live since C-b's activation replace on 2026-12-17 (ADR-327 connector addendum, Activation record);`
- `bastion` `description`: `active after C-b's activation replace passes its after-read)` → `live since C-b's activation replace on 2026-12-17 (ADR-327 connector addendum, Activation record); the jump holder is web-1 until J-d)`
- `hetzner -> tunnel`: `soleur-bastion becomes the second connector (see bastion -> tunnel, active after C-b's activation replace)` → `soleur-bastion is the second connector (see bastion -> tunnel, live since C-b's activation replace on 2026-12-17)`
- `bastion -> tunnel`: `adopting until C-b's activation replace passes its after-read` → `live since C-b's activation replace on 2026-12-17 (ADR-327 connector addendum, Activation record)`
- Then `bash scripts/regenerate-c4-model.sh` (it exits non-zero on a renderer diagnostic) and commit `model.likec4.json`
  in the same commit. The `bastion` description's egress wording is left as is (minimal C4 churn; the same description
  already names the connector role).

### D. Encryption-posture ledger (CTO D5 + CLO L2 + plan review)

1. Bastion connector row (`"connection": "bastion cloudflared connector -> Cloudflare edge (soleur-web-platform tunnel)"`), `pqc_evidence`, whole string replaced by:

   ```text
   Verified live post-replace on 2026-12-17: apply-web-platform-infra.yml bastion-host-replace run 50142777254 at 17e35e35a1 (hcloud_server.bastion 181097155 -> 181384015); scheduled-inngest-health.yml run 50144948389 (2026-12-17T20:01:35Z) emitted SOLEUR_ORIGIN_HOST_CHURN verdict=ok count=2 version_verdict=versions_ok below_floor_conns=0 unreadable_conns=0 pqc_verdict=pq_strict pq_connectors=2 non_pq_connectors=0 unreadable_pq_connectors=0 (bastion connector a9366575 matched to its bastion-identity connector_id; web-2 connector d2f0c18b), recorded on #12867 comment 7821190344. Configured by construction in #12867 C-b (soleur-cloudflared.service Environment=TUNNEL_POST_QUANTUM=true, pinned in bastion.test.sh tok_ok).
   ```

2. Same row, `does_not_defend`: replace `while zot :5000 stays private-net cleartext under #10136` with
   `while zot :5000 stays private-net cleartext; the #10136 acceptance of that leg is void from 2026-11-28 (sixth server) and awaits a new acceptance or a TLS cure (#<ISSUE>)`.
3. Both zot rows (`"web hosts -> zot registry (10.0.1.30:5000)"` and `"GitHub Actions runner -> zot registry over the CF Tunnel ..."`):
   - `exception.justification`: append the CLO text from `clo-ruling.md` ("Ledger" item 1); the runner row also gets
     its extra sentence.
   - `exception.reevaluate_when`: append ` FIRED 2026-11-28 (soleur-bastion, sixth server); see justification.`
   - `in_transit.pqc_evidence` (both say "under closed accepted-risk record #10136 expiring 2027-01-31"): append
     ` (acceptance void from 2026-11-28; see exception.justification, #<ISSUE>)` so the row does not contradict itself
     (plan review P2; no lint pins this text, unlike `expires_on`).
   - Leave `expires_on` and `tracking_issue` unchanged (CLO; and the lint FAILs a past `expires_on`, see Sharp Edges).
4. Do not touch `bastion.baked_credentials_on_host` (CTO D5).

### E. Runbooks

1. `bastion-host.md`, the bullet starting `- **Once born:** no role; nothing dials it.` (CTO D6). Rewrite only the
   role clauses; keep the egress sentences as they are:
   - Replace the label and opening `**Once born:** no role; nothing dials it. On the template before #12867 PR B (the
     live host until that replace) sshd is masked.` with a `**Roles (live since 2026-12-17):**` opening naming: the
     second tunnel connector (server `181384015`, "The tunnel connector" below), the jump login log, the kernel marker
     and the heartbeat; not the jump holder (`local.jump_holder` in `tunnel.tf` is `web-1` after the J-c standby drain
     #14272, until J-d); sshd on tcp/22 for `soleur-jump` only ("sshd" below).
   - Replace `and, before the PR B template, no private address is reachable (PR B adds \`soleur-jump\`'s tcp/22 to the
     jump set)` with `plus \`soleur-jump\`'s tcp/22 to the jump set ("sshd" below) and the connector egress ("The tunnel connector" below)`.
   - Delete the closing `A host born from the #12867 PR B template listens on tcp/22 for the \`soleur-jump\` account
     only ("sshd" below); until that replace, sshd stays masked.` (its fact moves into the opening).
2. `bastion-host.md` "The tunnel connector": after `Design and rulings: the ADR-327 addendum "2026-12-07 (#12867 connector PR)".`
   add ` Live since 2026-12-17 (#12867 comment 7821190344).`; after the line `**Activation (after C-b merges; each step is the owner's typed go naming the exact command).**`
   add the sentence `Done 2026-12-17 (#12867 comment 7821190344); kept as the record.`
3. `zot-registry-revert.md` (CTO D8; plan review P3, rewrite in place rather than append). Old:
   `connector. That is expected between the ADR-329 \`tunnel\` apply and the web-2 replace; any later one means web-2's`
   + next line `connector is down: re-bake it with \`apply_target=web-host-replace web_host_key=web-2 confirm=REPLACE-web-2\` (ADR-304).`
   New (rewrap to the file's width):

   ```text
   connector. That is expected between the ADR-329 `tunnel` apply and the web-2 replace; any later one means no holder's
   connector is live (web-2's and, since #12867 C-b on 2026-12-17, the bastion's). Re-bake web-2 first, because that
   restores ingress: `apply_target=web-host-replace web_host_key=web-2 confirm=REPLACE-web-2` (ADR-304). Then recover
   the bastion's connector by a bastion replace ("Replacing the bastion" and "The tunnel connector" in
   `bastion-host.md`), not in parallel.
   ```

   `bastion-host.md`'s connector-probe bullets already prescribe "replace the bastion", which confirms the path.

### F. Legal records (CLO L2(a); `<D>` = UTC edit date, `<ISSUE>` = Phase 1.1 issue)

Copy every marker, frontmatter entry and the addendum **verbatim** from
`knowledge-base/project/specs/feat-one-shot-12867-bastion-roles-closeout/clo-ruling.md` ("Record 1", "Record 2").

1. `2026-11-05-zot-private-network-accepted-risk-10136.md`: frontmatter `related` and `addenda` (both one-line flow
   lists: append inside the brackets), the two `> **Superseded <D> ...` markers (under the bullet starting
   `- Accepted until 2027-01-31` and under the bullet starting `- **Effect.**`), and the
   `## Addendum — <D> (sixth server; bastion as link-2 connector, #12867)` section at end of file.
2. `2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md`: frontmatter `addenda` (one-line flow list), and the
   marker under paragraph `**(a) How the acceptance ends.**` of `## Addendum — 2026-12-03 (closure on conversion, PR #13479)`.
   The quoted phrase "Until that merge, the acceptance above stands on its own terms" is wrapped across two lines in
   the file; confirm with `tr '\n' ' ' < <file> | grep -cF 'Until that merge, the acceptance above stands on its own terms'`
   (expect 1). Do not alter the CLO's quotation.
3. **Added at deepen-plan (CLO L4).** Two more records state the acceptance as in force: premise 8 of the 2026-12-04
   counsel review (`TRUE` for "accepted to 2027-01-31", signed six days after the void) and both live copies of the
   PR #13531 marker text in the Article 30 register ("the plain-HTTP registry pulls (accepted to 2027-01-31, #10136)").
   Copy Markers 1-4 verbatim from `clo-ruling.md` §L4:
   - `2026-12-counsel-review-12742.md`: Marker 1 inside the Verdict cell of the row starting
     `| 8 | The registry link is plain HTTP, accepted to 2027-01-31 |`; Marker 2 inside the Verdict cell of the row
     starting `| "Other private-network links stay as recorded, including the plain-HTTP registry pulls`. Both after
     `TRUE`, before the closing ` |`. No frontmatter edit.
   - `article-30-register.md`: Marker 3 after the unique anchor
     `(accepted to 2027-01-31, #10136). See Privacy Policy Section 11. This marker fires on the merge of PR #13531.]**`
     (never the bare `This marker fires on the merge of PR #13531.]**`, which occurs 11 times), before the row's
     closing ` |`; Marker 4 as a new line directly after the line starting `  > **Superseded 2026-12-04 (#12742)**`.
   The review's DISCHARGED disposition and every public wording it approved stand; nothing in `docs/legal/` changes.

## Files to Edit

1. `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`
2. `knowledge-base/engineering/architecture/decisions/ADR-114-one-tunnel-many-connectors-ingress-must-be-origin-relative.md`
3. `knowledge-base/engineering/architecture/diagrams/model.c4`
4. `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (generated only)
5. `scripts/encryption-posture-ledger.json`
6. `knowledge-base/engineering/operations/runbooks/bastion-host.md`
7. `knowledge-base/engineering/operations/runbooks/zot-registry-revert.md`
8. `knowledge-base/legal/audits/2026-11-05-zot-private-network-accepted-risk-10136.md`
9. `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md`
10. `knowledge-base/legal/audits/2026-12-counsel-review-12742.md` (CLO L4)
11. `knowledge-base/legal/article-30-register.md` (CLO L4; shared with draft PR #8626)

## Files to Create

- `knowledge-base/project/specs/feat-one-shot-12867-bastion-roles-closeout/clo-ruling.md` (exists, written at plan time: the CLO's L1-L3 ruling and drafted text, the source for F and D.2-D.3)
- `knowledge-base/project/specs/feat-one-shot-12867-bastion-roles-closeout/decision-challenges.md` (exists; passes `technical-ruling-gate.sh --branch`, 19 rows)
- `knowledge-base/project/specs/feat-one-shot-12867-bastion-roles-closeout/tasks.md` (plan artifact)

## Implementation Phases

### Phase 1 — Tracking issue and anchor check

1.1 File the CLO tracking issue (a GitHub write, not a production act). Title and body from `clo-ruling.md` §"L2(b)"
    plus the L3 owner item and `Ref #12867 #10136`; label from `gh label list` (a legal/compliance label if one
    exists, `domain/legal` style otherwise); milestone from `knowledge-base/product/roadmap.md`. Record `<ISSUE>`.
1.2 Re-verify anchors against `origin/main`: `git fetch origin main && git diff HEAD origin/main --stat -- <the eleven Files to Edit>`;
    if any moved, rebase first.

### Phase 2 — ADR-327 and ADR-114 (A, B)

### Phase 3 — C4 (C), then `bash scripts/regenerate-c4-model.sh`

### Phase 4 — Ledger (D), then `jq empty scripts/encryption-posture-ledger.json && python3 scripts/lint-encryption-posture.py`

Baseline on `4a838ef49b`: `28 stores, 33 connections, 0 unledgered, 0 failing checks -> PASS` (~12 s).

### Phase 5 — Runbooks (E)

### Phase 6 — Legal records (F)

### Phase 7 — Gates, rebase, PR body, push

Run the Test Scenarios gates. Rebase onto `origin/main`, re-run `bash scripts/regenerate-c4-model.sh` and the ledger
lint after the rebase. PR body: `Ref #12867`, `Ref #10136`, `Ref #<ISSUE>`; an evidence table (runs and comments); a
link to `decision-challenges.md` (not a copy of its rows); the `expires_on` caveat from Sharp Edges; the
follow-on sequence; `## Changelog` (docs and records only).

## Follow-on sequence (record only; separate branches, not planned here)

- **PR 2, preflight fix:** `scripts/jump-flip-preflight.sh` `it_connector_census()` two-connector branch (today it
  returns `unverified` at n=2). Waits on #14247 (parallel PR #14248). ADR-289's "`it_connector_census()`" bullet gets an
  addendum only if behaviour changes (CTO D9).
- **PR 3, J-d:** re-flip `jump_holder = "web-1"` in `apps/web-platform/infra/tunnel.tf` to `"bastion"` (R10), with
  DR-2, R6 and the full re-read; stacked **PR 4, J-e** drain on branch `feat-12867-jump-e-drain`. J-d also revisits
  ADR-327 J-b2's "Bastion `PerSourcePenalties`" bullet ("every CI SSH session reaches the bastion's `sshd` from the
  connector holder (`10.0.1.11`, web-2)"): since C-b, a dial through the bastion's own connector arrives from 10.0.1.70
  over loopback (plan review).
- **Production holds, each Operator-authorizes with the owner's typed go (no delegable act):**
  `gh workflow run jump-dial-probe.yml --ref main -f arm=via-web-2`;
  `gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=manual-rerun -f reason=<text>`;
  `gh pr merge <J-d> --squash`; `gh workflow run jump-dial-probe.yml --ref main` x10;
  `gh pr merge <J-e> --squash` (stop trigger only).
- **Close-out:** evidence on #12867 and close it; update #9421; comment on #12871. Close-out sweep items:
  `plugins/soleur/skills/registry-breakglass-mirror/SKILL.md` "Since ADR-304, `web-2` is the tunnel-connector host"
  adds the bastion (D7, own `plugins/` semver label); optional wording polish on the "Do NOT power it off until web-2's
  connector is live" guard strings and `scheduled-inngest-health.yml`'s "#12867 C-b adds the bastion" example (D10);
  optional "historical, #13782 closed" note on `betterstack-log-query.md`'s "The post-cutover holder verdict"
  precondition (D11). `bastion-host.md` "Activation" step 3 names `sentry-issue.sh --host-events`; #14248 fixes the
  HTTP 410, so no note is added here.
- **Legal (outside #12867's PRs):** the `<ISSUE>` tracking issue and the owner's A7 confirmation (L3).

## Open Code-Review Overlap

None. (`gh issue list --label code-review --state open`, 107 issues, searched for every planned path: no match.)

## Architecture Decision (ADR/C4)

No new architectural decision: this PR records delivery state against ADR-327 and ADR-114 decisions already taken.

### ADR

Amend ADR-327 (status headers, activation records, the M4 superseded marker) and ADR-114 (three inline markers). No
new ADR ordinal.

### C4 views

Read `model.c4`, `views.c4` and `spec.c4`. The actors, systems and edges involved (`platform.infra.bastion`,
`platform.infra.tunnel`, `platform.infra.hetzner`, `hetzner -> tunnel`, `bastion -> tunnel`, `hetzner -> bastion`)
are already modelled, and `views.c4` L85/L88 include `tunnel`, `hetzner` and `bastion`. No element or relationship
is added; four descriptions change from future to live. No external actor or vendor changes (Cloudflare is already
the tunnel's edge). `plugins/soleur/test/c4-count-parity.test.sh` must stay green (the new prose carries `count=2`,
a census field, not a counted clause).

### Sequencing

Not soak-gated: the activation has happened; the records are written in their present state.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly; a wrong record misleads the next operator or
  agent about which host carries `deploy.`/`registry.`/`ssh.` traffic (for example, treating `connections=0` as one
  connector down), which can lengthen a deploy or registry outage that end users then see as a stalled release.
- **If this leaks, the user's data is exposed via:** no new exposure; the PR publishes run IDs, connector-id
  prefixes and private addresses already public in this repository and on #12867. No secret is read into the repo
  (the J-log read prints only a verdict line).
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** docs and records only, no runtime path changes; the one user-relevant
  correction (the #10136 void) reduces an overstatement of controls rather than adding risk.

## Observability

No runtime code or infrastructure changes. The one non-docs file is `scripts/encryption-posture-ledger.json`, a data
file read by the encryption-posture lint; its signal surface is that lint, so the fields below describe it
(deepen-plan Phase 4.7 applies because `scripts/` is not a docs path).

```yaml
liveness_signal:
  what: "CI job encryption-posture, step 'Encryption posture — Layer A repo-sweep (ADR-140)' (python3 scripts/lint-encryption-posture.py --repo-sweep)"
  cadence: "per push and per pull request"
  alert_target: "failing required check on the PR; on main, the CI failure notification"
  configured_in: ".github/workflows/ci.yml job encryption-posture"

error_reporting:
  destination: "GitHub Actions job log and check status (no Sentry surface: the ledger is repo data, not runtime code)"
  fail_loud: "a 'FAIL: <row label> ...' line and a non-zero exit from scripts/lint-encryption-posture.py"

failure_modes:
  - mode: "a ledger edit breaks JSON syntax or the schema (missing exception key, bad date)"
    detection: "the lint exits non-zero in CI and locally in Phase 4"
    alert_route: "PR required check fails; merge blocked"
  - mode: "the zot rows' exception.expires_on (2027-01-31) passes before the tracking issue renews or cures the acceptance"
    detection: "guards_pqc.py MB-9 emits '::warning::' inside the advance window, then FAILs the sweep on the expiry date (a repo-wide merge freeze, per the guard's own comment)"
    alert_route: "the ::warning:: annotation on every CI run in the window, then a failing required check; tracked by the <ISSUE> tracking issue"
  - mode: "the bastion connector row still reads [prod-unmeasured] after merge"
    detection: "the discoverability_test below prints the row's first characters"
    alert_route: "AC8 at work time; the probe at ship time (preflight Check 10)"

logs:
  where: "GitHub Actions logs for ci.yml job encryption-posture; the ledger history in git (git log -p scripts/encryption-posture-ledger.json)"
  retention: "Actions logs per the repository's log retention setting; git history permanently"

discoverability_test:
  command: "jq -r '.connections[] | select(.connection|startswith(\"bastion cloudflared connector\")) | .in_transit.pqc_evidence[0:42]' scripts/encryption-posture-ledger.json"
  expected_output: "Verified"
```

## Encryption Posture

Skipped as a new-posture section: no new store or connection, and no file matches the detection patterns (`.tf`,
migrations, cloud-init, docker-compose). The ledger edits are evidence and exception-status corrections to existing
rows, validated by `scripts/lint-encryption-posture.py`.

## Domain Review

**Domains relevant:** Engineering, Legal

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled D1-D11 (2026-12-17): flip four headers to "live" with `was:` clauses and appended
activation records; record #14272 and the M4 supersession; fold the runbook state line and the zot revert sentence
into PR 1; route D7/D9/D10/D11 to named follow-ons. Rows in `decision-challenges.md`.

### Legal

**Status:** reviewed
**Assessment:** CLO agent ruled L1-L3 (2026-12-17): the #10136 void fired on 2026-11-28; append-only markers and an
addendum in this PR; one non-blocking tracking issue; one owner item (new A7 acceptance) outside this PR. At
deepen-plan the CLO ruled L4 (2026-12-18): the 2026-12-04 counsel review's premise 8 and both Article 30 register
copies of "accepted to 2027-01-31, #10136" get append-only markers (F.3), superseding L2(c) as to the register. The
breach register is unaffected; no public legal document changes.

No Product/UX gate: no UI surface in the file lists.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "flip ADR-327's 2026-12-07 connector addendum (approx L711/L723) from "adopting" to accepted/live citing #12867 comment 7821190344 and runs 50142777254, 50144948389 and the 10/10 dial runs" [brief] | Proposed Solution A.4; Files 1 | mapped |
| 2 | "ADR-114 (~L576) record it names" [brief] | B; Files 2 | mapped |
| 3 | "knowledge-base/engineering/architecture/diagrams/model.c4 (~L466/L521/L1242) + regenerated model.likec4.json" [brief] | C; Files 3-4 | mapped |
| 4 | "scripts/encryption-posture-ledger.json (~L795: [prod-unmeasured] → measured from census run 50144948389; respect its schema and any ledger lint/test)" [brief] | D.1; Files 5; Phase 4 lint | mapped |
| 5 | "knowledge-base/engineering/operations/runbooks/bastion-host.md records the addendum names" [brief] | E.2 (and E.1, D6); Files 6 | mapped |
| 6 | "note at ADR-327 (~L830) that the "J-d gated on M4" line is superseded" [brief] | A.5 | mapped |
| 7 | "also flip ADR-327 L431 (kernel marker, ...; check), L475 (PR B template, ...), L543 (J-log, ...) ONLY where the cited comment ... shows the replace passed" [brief] | A.1-A.3; Research Reconciliation | mapped |
| 8 | "Find any test/lint that pins these status strings ... and include running it in the plan" [brief] | Research Reconciliation; Test Scenarios | mapped |
| 9 | "keep edits minimal to reduce merge conflicts" [brief] | Cut List; D5/D7 rulings | mapped |
| 10 | "Follow-on sequence (record only)" [brief] | Follow-on sequence section | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Files 1-6, A.1-A.3, A.5, B, C, D.1, E.2 | asks 1-8 | asked |
| D.2, D.3 (zot rows, bastion `does_not_defend`) | — | inferred — justification: CLO ruling L2(a); the status-flip sweep (learning 2026-09-27) found the ledger cells rest on the voided "five servers" acceptance, and this PR already edits the file |
| Files 8-11, F (legal markers and addendum) | — | inferred — justification: CLO rulings L2(a) and L4; the records state a void condition the bastion fired, and the connector this PR records live sits on record 1's link (2) |
| E.1 (bastion-host.md L12 state line) | — | inferred — justification: CTO ruling D6; the line says "no role; nothing dials it", which the activation this PR records makes false |
| E.3, File 7 (zot-registry-revert.md) | — | inferred — justification: CTO ruling D8; an incident step that becomes incomplete with two holders |
| A.4 jump-holder sentence (#14272), A.6 J-b2 marker | — | inferred — justification: CTO ruling D4; without them ADR-327 contradicts `jump_holder = "web-1"` in `tunnel.tf` |
| Phase 1.1 tracking issue; `clo-ruling.md` (spec artifact) | — | inferred — justification: CLO ruling L2(b); markers must cite a tracked cure, and the work phase needs the drafted legal text on disk |
| A.3 J-log tail-proof citation (ruling D2, PR #14359) | — | inferred — justification: CTO ruling D2; the J-log flip needs a cited read; a new #12867 comment was cut at plan review (simplicity) |
| D.3 zot `pqc_evidence` marker, E.3 in-place rewrite | — | inferred — justification: plan review (architecture-strategist P2/P3); without them the same row or paragraph contradicts itself |

### Split Assessment

- Subsystems touched: 2 — `knowledge-base`, `scripts`
- Planned files: 11 edited (+1 generated already counted) + 3 spec files | Estimated changed lines: ~120 hand-written plus the regenerated JSON (generator output, likely a few hundred lines of churn)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

Post-conditions are absolute (not deltas against a moving `origin/main`). Baselines on `4a838ef49b` are given for
context only.

- [ ] AC1: `grep -c '^\*\*Status: adopting' <ADR-327>` prints `0` (baseline 4), and `grep -cE '^\*\*Status: live \(.*; was: adopting until .*\)\.\*\*' <ADR-327>` prints `4`.
- [ ] AC2: `grep -cE '^(- )?\*\*Activation record \(' <ADR-327>` prints `3`; the C-b record line contains each of `50142777254`, `50144948389`, `pqc_verdict=pq_strict pq_connectors=2`, `50146293811`, `50148104582`, `50148272455`, `50156515877`, `50157546363`, `50159161857`, `#14272`.
- [ ] AC3: the ADR-327 line starting `  - The J-d plan is gated on M4 (CTO E5).` also contains `(Superseded 2026-12-17:`, `#14232`, `R10` and `R11`; the J-b2 paragraph containing `this flip returns` also contains `#14272`.
- [ ] AC4: in ADR-114, `grep -c 'joined 2026-12-17; ADR-327 connector addendum, Activation record' <ADR-114>` prints `3`, and `grep -nE "after C-b" <ADR-114> | grep -v '2026-12-17'` prints nothing (no unmarked bastion-joins sentence remains).
- [ ] AC5: `git grep -n -E "web-2 live now|active after C-b's activation|adopting until C-b's activation" -- knowledge-base/engineering/architecture/diagrams/` prints nothing; `grep -c 'live since C-b.s activation replace on 2026-12-17' knowledge-base/engineering/architecture/diagrams/model.c4` prints `4`.
- [ ] AC6: `bash scripts/regenerate-c4-model.sh` exits 0, then `bash plugins/soleur/test/c4-model-freshness.test.sh` passes and `git status --short knowledge-base/engineering/architecture/diagrams/model.likec4.json` is clean after commit.
- [ ] AC7: `bash plugins/soleur/test/c4-count-parity.test.sh` passes.
- [ ] AC8: `grep -c '\[prod-unmeasured\]' scripts/encryption-posture-ledger.json` prints `2` (baseline 3); the bastion connector row's `pqc_evidence` starts `Verified live post-replace on 2026-12-17:` (check with `jq -r '.. | objects | select((.connection? // "") | type=="string" and startswith("bastion cloudflared connector")) | .in_transit.pqc_evidence'`; corrected at work 2026-12-18: the original filter errored on objects without `.connection`).
- [ ] AC9: `jq empty scripts/encryption-posture-ledger.json` and `python3 scripts/lint-encryption-posture.py` both exit 0.
- [ ] AC10: both zot rows' `exception.justification` contain `SUPERSEDED` and `#<ISSUE>`, their `exception.reevaluate_when` contains `joins the network (FIRED 2026-11-28: soleur-bastion, sixth server)` (corrected at review 2026-12-18, GH-4: the marker sits on the server-count trigger that fired, not on the TLS trigger), their `pqc_evidence` contains `acceptance void from 2026-11-28`; and `git diff -U0 origin/main...HEAD -- scripts/encryption-posture-ledger.json | grep -c expires_on` prints `0` (corrected at work 2026-12-18: without `-U0` the unchanged context lines match).
- [ ] AC11: the #10136 record contains four lines matching `grep -cE '^ *> \*\*Superseded 2026-12-18 '` (corrected at review 2026-12-18: the markers are indented inside list items, review S-1 added a third, and the fix round added a pointer under "Ruling basis") and a last `## Addendum — ` section (heading verbatim from `clo-ruling.md`) whose body names `2026-11-28`, `soleur-bastion` and `#<ISSUE>` (corrected at work 2026-12-18: the CLO's verbatim heading names only the date and #12867); the 2026-11-17 renewal contains one line matching `grep -cE '^ *> \*\*Superseded 2026-12-18 '`. Append-only check, per file: `git diff -U0 origin/main...HEAD -- <file> | grep -E '^-' | grep -vE '^--- ' | grep -vE '^-(related|addenda): \['` prints nothing (only the one-line frontmatter lists are rewritten).
- [ ] AC11b (CLO L4): `grep -c 'Superseded <D> (#12867)' knowledge-base/legal/audits/2026-12-counsel-review-12742.md` prints `2` and the same count on `knowledge-base/legal/article-30-register.md` prints `2` (with `<D>` substituted); for both files `git diff --word-diff=porcelain origin/main...HEAD -- <file> | grep -c '^-[^-]'` prints `0` (pure word insertions, no removed words); `git diff --stat origin/main...HEAD -- docs/legal/` prints nothing.
- [ ] AC12: `grep -c 'no role; nothing dials it' knowledge-base/engineering/operations/runbooks/bastion-host.md` prints `0`, and the rewritten bullet contains `181384015` and `#14272`; `grep -cF "no holder's" knowledge-base/engineering/operations/runbooks/zot-registry-revert.md` prints `1`.
- [ ] AC13: `gh issue view <ISSUE> --json state,body --jq '.state'` prints `OPEN` and the body references `#10136` and `#12867`.
- [ ] AC14: `git diff --name-only origin/main...HEAD` lists only the eleven Files to Edit plus paths under `knowledge-base/project/plans/`, `knowledge-base/project/specs/` and `knowledge-base/project/learnings/`; no `.tf`, `.github/`, `apps/` or `plugins/` path.
- [ ] AC15: `bash scripts/markdown-lint.sh <ADR-327> <ADR-114> <bastion-host.md> <zot-registry-revert.md> <the four legal records> <article-30-register.md>` exits 0 (baseline on `4a838ef49b`: the first six are clean).
- [ ] AC16: `python3 scripts/lint-infra-no-human-steps.py <ADR-327> <ADR-114> <bastion-host.md> <zot-registry-revert.md>` exits 0.
- [ ] AC17: `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch feat-one-shot-12867-bastion-roles-closeout` prints `[PASS]`.
- [ ] AC18: CI's required checks on the pushed head are green.

## Test Scenarios

The gates that read the edited files. None pins the flipped strings (Research Reconciliation). The vitest
`c4-code-syntax` / `c4-render` suites and `adr-frontmatter-ordinal-guard.test.ts` are deliberately absent: the first
two stage a mocked model and never read `model.c4`, and the third checks synthesized frontmatter this PR does not touch
(plan review, simplicity).

| Gate | Command | Why |
|---|---|---|
| C4 render | `bash scripts/regenerate-c4-model.sh` | exits non-zero on a renderer diagnostic |
| C4 freshness | `bash plugins/soleur/test/c4-model-freshness.test.sh` | committed JSON equals the render of the edited `.c4` |
| C4 counts | `bash plugins/soleur/test/c4-count-parity.test.sh` | counts embedded in `model.c4` prose |
| JSON validity | `jq empty scripts/encryption-posture-ledger.json` | a ledger edit broke the JSON |
| Ledger lint | `python3 scripts/lint-encryption-posture.py` | schema, exception blocks, expiry clock, PQC guards |
| Ledger lint suite | `bash scripts/lint-encryption-posture.test.sh` | the lint's own suite; heavy, run once at the end |
| Markdown | `bash scripts/markdown-lint.sh <the eight changed .md files>` | the lefthook `markdown-lint` command; needs explicit paths |
| Legal registers | `bash scripts/lint-legal-registers.sh` | blocking integrity predicate over the legal registers (reads `article-30-register.md`); baseline exit 0, ~3 s |
| Art. 30 re-verification | `bash scripts/lint-art30-reverification.sh` | `pr-quality-guards.yml` step `enforce-art30`; baseline exit 0 |
| No-human-steps | `python3 scripts/lint-infra-no-human-steps.py <ADR and runbook files>` | lefthook scans `runbooks/` and `architecture/decisions/` |
| Ruling gate | `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch feat-one-shot-12867-bastion-roles-closeout` | `decision-challenges.md` shape |
| Residual sweep | `grep -n '^\*\*Status: adopting' <ADR-327>` | expect no output (the `was: adopting until` clauses and the dated "C-b flip note" do not match) |

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will
  fail `deepen-plan` Phase 4.6. It is filled here.
- `**Status: adopting until the post-merge replace.**` occurs twice in ADR-327 (kernel marker and PR B). Include the
  trailing clause in each `old_string`.
- Do not hand-edit `model.likec4.json`. If a sibling PR (#14284, #14328, #13557, #8626) merges first, rebase and
  regenerate; never resolve the JSON by hand.
- The ledger is one JSON array of long single-line strings. Edit with exact `old_string` matches on unique substrings,
  run `jq empty` before the lint, and review with `git diff --word-diff`. After a rebase, re-apply edits on top of
  main's version of a conflicting row rather than merging two versions of one string.
- The zot rows' `expires_on` (2027-01-31) stays a future date although the prose now says the acceptance is void.
  This is forced: the expiry block in `scripts/lib/encryption_posture/guards_pqc.py` (`MUTATION-TARGET: MB-9`) FAILs
  an `expires_on` in the past. The structured field therefore still reads "active" until the tracking issue renews the
  acceptance or cures by TLS; the lint's pre-expiry warning surfaces it before 2027-01-31. Say so in the PR body.
- Dates: "live", "joined" and "FIRED" dates come from the evidence (2026-12-17 activation, 2026-11-28 bastion birth,
  2026-12-07 and 2026-12-08 earlier replaces), never from the edit day. Only the legal markers' filing date `<D>` is the
  edit day (`date -u +%F`).
- `<ISSUE>` must be a real number before the D and F edits land; file the issue first (Phase 1.1).
- Copy the CLO's legal text verbatim from `clo-ruling.md`; substitute only `<D>` and `<ISSUE>`.
- The census run was a `workflow_dispatch` of `scheduled-inngest-health.yml`; its runbook says not to dispatch it for
  a read. Cite it as what it is; do not add a new dispatch.
- The `ssh.` dials ran with `holder=web-1`. They proved the `ssh.` route through either connector to web-1, not the
  bastion jump.
- No `.tf` edit: the `variables.tf` comment "(active on the bastion after C-b's activation replace)" stays (CTO D12).
- `article-30-register.md` is also edited by draft PR #8626, and its bare `This marker fires on the merge of PR #13531.]**`
  occurs 11 times. Anchor Marker 3 on the full `(accepted to 2027-01-31, #10136). See Privacy Policy Section 11. ...`
  string (unique), keep the insert inside that one line, and on a rebase conflict re-apply the insert on main's line
  rather than merging two versions of the row.
- Discoverability probe: the `## Observability` `discoverability_test` prints `[prod-unmeasured]...` until D.1 lands;
  that is the expected pre-edit state, not a failure of the plan.
