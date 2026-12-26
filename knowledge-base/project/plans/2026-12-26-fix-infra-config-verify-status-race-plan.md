---
title: "fix: give every infra-config-verify test drive a private response path and record the finished bastion jump switch"
type: fix
date: 2026-12-26
slug: fix-infra-config-verify-status-race
branch: feat-one-shot-12867-infra-config-verify-race
issue: 12867
closes: []
refs: [12867, 14701, 9421]
pr: 14729
lane: cross-domain
---

# fix: infra-config-verify I3/I3b share a fixed /tmp file, plus the bastion switch records

## Enhancement Summary

**Deepened on:** 2026-12-26. **Agents:** CTO (three rulings), learnings search, code-simplicity review, architecture review. The halt gates of `deepen-plan` ran and pass.

- The race fix became one suite-wide default plus a run-time check, instead of two exports.
- The post-mortem closes as a whole, on the deploy and 24 h read, not on the preflight count.
- The keeper run on the merge commit grades the old branch head, so the closeout updates #14398 first and reads a later run.
- The merge also starts a production release; the typed go must cover it.
- New ledger text must avoid IP addresses, which another suite counts.

## Overview

Cases I3 and I3b of `apps/web-platform/infra/infra-config-verify.test.sh` let `infra-config-verify.sh` fall back to `/tmp/infra-config-status-response.txt`. The mutation battery re-runs that suite, so two copies on one runner overwrite each other's frame and go red at random. That keeps the standby drain PR #14398 and the keeper alert #14701 red.

This PR (A) gives every drive in the suite a private default path and adds one guard row, (B) records the measured key exchange of the bastion jump in the posture ledger, and (D) closes the post-mortem whose last check was tracked on #12867. (Letters follow the brief.) PR body: `Ref #12867`, `Ref #14701`, `Ref #9421`. Never `Closes`.

## Research Insights

- **Premise validation.** #12867, #14701, #9421, #12871 and #14398 are open. The keeper's latest detail on #14701 (2026-12-26T08:49Z) is `red-deploy-script-tests _4/4_`, the shard that held the race. #14398's own checks read all green when checked at planning time, so the next keeper run may already pass; the race is still on `main`.
- **Baseline.** The suite passes 56/56 in about 36 s. Its floor is 55, so one row could vanish unseen today.
- **Prototype (scratch copies, with a concurrent writer truncating the fixed path).** 57/0 with the change; every row of the matrix in `## Guard Contract` was run.
- **Other consumer of the script:** `tests/scripts/argv-bearer-sweep/06-s4-guard2-rows13-24.sh` already passes a per-row path.
- **Ledger evidence re-read from both logs.** Runs 51797731211 and 51798996386 (`main`, success, 2026-12-25): `target=jump`, `web-1`, `web-2`, `git-data`, each `hostkey=ok kex=sntrup761x25519-sha512@openssh.com`, `verdict=PASS targets=4 ok=4`, `holder=bastion`.
- **Which flip.** J-b2 (#14048) flipped the jump on 2026-12-14 and was drained; the flip these runs measure is J-d (#14397, `c54d17168b`, 2026-12-25). The old ledger text names only J-b2, so the new text must name J-d.
- **Precedent wording:** the three rows promoted in #14583 (`Verified live ... jump-dial-probe.yml run <id> (<time>, holder=..., verdict=...) measured target=... kex=...`).
- **Ledger readers:** `scripts/lint-encryption-posture.py`, `scripts/probe-pqc-compliance.sh`, `apps/web-platform/test/seo-config-rules.test.ts`, `apps/web-platform/infra/inngest-replace-preflight.test.sh`, and line- or match-count pins in `tests/scripts/test-no-tofu-ssh.sh`, `tests/scripts/test-infra-privileged-tier-census.sh` and `web-hosts-generic.test.sh`. No generated document renders the ledger. A scratch copy with the three edits passes the linter (`30 stores, 37 connections, 0 failing checks`).
- **Learnings applied:** ledger text has tripped the IP ratchet in `web-hosts-generic.test.sh` before (`learnings/2026-12-04-a-precondition-that-lives-in-a-comment-does-not-gate-a-dispatch.md`), so the new text names hosts, not addresses. Judge mutations by exit code (`learnings/2026-08-09-my-tests-pinned-a-constant-by-indexing-it-and-my-mutants-read-as-survivors.md`).
- **Property List.** (1) No drive in the verify suite reads or writes a response file outside its own temp directory. (2) The ledger states what was measured, with no expiring exception for a closed gap. (3) No record points at #12867 as open work once it closes.
- **Cut List.** A new row in the mutation battery (a full extra suite run; the floor and the row already red on every tested mutation). A `mktemp` default in the script (the red-gate alert step reads the fixed path).
- **Skipped as disproportionate to this change:** external research and the community-registry search. No built-in stack skill applies to a bash suite, a JSON record and a post-mortem row.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly; the merge does redeploy the app image, with no app code change. A wrong edit reds a required CI check and holds back fixes, including the standby drain PR.
- **If this leaks, the user's data is exposed via:** no path. The suite uses stub credentials; the ledger and post-mortem carry only run ids and algorithm names.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** test, ledger text and post-mortem text only; no code that runs on a host changes.
- `threshold: none, reason: the touched infra path is a test file that no host or Terraform resource reads`

## Files to Edit

1. `apps/web-platform/infra/infra-config-verify.test.sh`
2. `scripts/encryption-posture-ledger.json`
3. `knowledge-base/engineering/operations/post-mortems/host-git-dir-shape-and-git-data-overlay-race-postmortem.md`

No files to create.

## Implementation Phases

### Phase 1: the race (item A)

Shape ruled by the CTO (decision D1): one suite-wide default plus a run-time check, in place of an export in each of the two cases. Write the check first and see it red, then add the default.

1. Beside the suite-wide exports just above `mkstubs`: `export STUB_PATH_LOG="$I_TMP/path.log"`.
2. In the curl stub, directly after its argument loop, before `cfg=""` (the loop's own `exit 64` runs earlier and writes no file):

   ```bash
   printf '%s\n' "$out" >> "${STUB_PATH_LOG:?}"
   ```

3. `I14`, the last row of the integration block (after I13): pass when `[[ -s "$STUB_PATH_LOG" ]] && ! grep -qvF "$I_TMP/" "$STUB_PATH_LOG"`; the failure message prints the lines outside `$I_TMP/`, or says the log is empty.
4. Run the suite: I14 must be red and name `/tmp/infra-config-status-response.txt`.
5. Beside the exports of step 1: `export INFRA_CONFIG_STATUS_RESPONSE="$I_TMP/status-default.json"`. I3 and I3b need no edit. Keep the per-drive paths that already exist.
6. `VERIFY_MIN_ASSERTIONS=55` becomes `57` (the real count), with one line in the floor history comment. Keep the assignment directly above its `if`.

Do not touch `infra-config-verify.sh`.

### Phase 2: the ledger (item B)

Edit the text in place; do not re-serialise the JSON.

1. `jump client -> bastion sshd (...)`: `pqc_kex` to `hybrid-sntrup`, drop `pqc_exception`, and set `pqc_evidence` to: verified live on 2026-12-25 after J-d (#14397) set `local.jump_holder` to bastion; both runs with times, `holder=bastion verdict=PASS targets=4 ok=4`; `target=jump hostkey=ok kex=sntrup761x25519-sha512@openssh.com`.
2. `bastion soleur-jump forward -> web hosts and git-data tcp/22 (...)`: same change, citing `web-1`, `web-2` and `git-data`, and saying that Terraform's Go SSH client over this forward is the separate `vendor-blocked` row.
3. `bastion.baked_credentials_on_host`: `exception.tracking_issue` from `#12867` to `#9421`. In its `live_verification`, the clause "no client exists until the jump PR" is no longer true; replace it with: since the jump moved to the bastion (#14397, 2026-12-25), its client is CI's SSH jump, arriving through the tunnel connectors on web-2 and the bastion. "The connector holder's private address" becomes "the connector holders' private addresses". Nothing else in the row changes (decision D3).
4. Leave the via-web-2 rehearsal row as it is (#12871 owns it). New text must not contain an IP address, a proxy directive or a `-W`/`-L` dial, which other suites count.

### Phase 3: the post-mortem (item D)

The file's own condition for `resolved` is met (decision D2), so close the whole file, not only the row. Confirmed at planning time: #14088 merged 2026-12-13T19:51:15Z; release run 49156098473 finished `deploy` at 20:06:36Z and `verify-peer-deploy` at 20:08:10Z. Read by the CTO agent on 2026-12-26 from Better Stack, 2026-12-13T19:51:15Z to 2026-12-15T23:00Z: no web row for any of the five `uf_c` phrases, and `git_data_replication_success=1` first on web-2 at 2026-12-13T23:55:57Z and on web-1 at 2026-12-14T00:07:28Z.

1. Repeat that read once before writing. If it does not show the same, leave `status: ongoing`, set only the row, and say why.
2. Frontmatter: `status: resolved`; `recovery_at: "2026-12-13T20:08:10Z (verified 2026-12-14T20:08:10Z)"`; `incident_window` ends at 2026-12-13T20:08:10Z.
3. In `## Versions of Components`, replace `(merge SHA recorded upon landing)` with `(merge commit bec67378e1)`. `## Status`, end time, duration (11 d 20 h 8 min from the recorded start) and `## Recovery verification`: state the facts above. Add one line: two session ends on 2026-12-25 failed to save on an expired sign-in token, a separate fault (#14696, closed).
4. The #12867 row: `done 2026-12-14 (git_data_replication_success=1 on web-1 and web-2 and a clean 24 h after the #14088 deploy; J-b2 merged as #14048 and verified; saved work read on both servers again 2026-12-25)`. Rows in this folder use `done <date> (<evidence>)`, and the action-items gate checks only the issue cell.
5. The #14110 row stays `open`; that issue is open.

Do not cite the preflight's `ok=20` as the 24 h proof: it ran under 17 h after the deploy.

## Guard Contract

### Guard 1 — I14, every drive polls into a private file

**Property.** Every request the suite makes writes its response to a file under this run's own temp directory.

**Assembly.** The chokepoint is the stubbed `curl`: the script has one request site, and that request writes the response file. Drive sites are `drive`, `drive_pass2`, I3, I3b, the argv case, I8, I8b and the I8c loop. One path is outside it: a refused credential (I12) truncates the file and exits before the request. The suite-wide default covers that path, since no drive starts without it.

**Mutation matrix** (all run in scratch copies)

| # | Edit | Result |
|---|---|---|
| 1 | Remove the suite-wide default | I14 red, names the `/tmp` path, with no concurrent writer needed (with one, I3 and I3b go red too) |
| 2 | Point I8 at a shared path (one member among compliant ones) | I14 red, though I8 itself passes |
| 3 | Point the I8c loop, whose cases expect failure, at a shared path | I14 red, though I8c itself passes |
| 4 | Remove the stub's log line (own dispatch) | I14 red, the log is empty |

**Harness rows.** Removing row I14 itself trips the floor (56 < 57). Must pass: a drive with no path of its own (the I8c export removed) inherits the private default and gives 57/0.

**Anchor.** The path is observed at run time and not stored, so no recorded value can be edited to match. The floor is a literal in the same file; review of the diff is its outside check.

## Observability

The change adds no production signal and no host code. The existing signal is the keeper on every push to `main`.

```yaml
liveness_signal:
  what: Jump Drain Keeper run conclusion on main
  cadence: every push to main
  alert_target: GitHub issue 14701 (action-required)
  configured_in: .github/workflows/jump-drain-keeper.yml
error_reporting:
  destination: GitHub Actions job log and the keeper issue
  fail_loud: I14 prints the shared path it saw; the suite exits 1
failure_modes:
  - mode: a new drive polls into a shared file
    detection: I14 in infra-config-verify.test.sh, in the Infra Validation workflow
    alert_route: red required check on the PR
logs:
  where: GitHub Actions run logs
  retention: 90 days
discoverability_test:
  command: grep -c "STUB_PATH_LOG:?" apps/web-platform/infra/infra-config-verify.test.sh
  expected_output: "1"
```

## Encryption Posture

No new store or connection. Two existing connection rows change class on measured evidence.

```yaml
in_transit:
  - connection: jump client -> bastion sshd
    enforced_at: apps/web-platform/infra/bastion-cloud-init.yml 01-hardening.conf
    tls: SSH-2 (OpenSSH, public key only)
    min_tls_version: ssh-2
    cert_verification: on
    pqc_kex: hybrid-sntrup
    pqc_evidence: jump-dial-probe.yml runs 51797731211 and 51798996386, 2026-12-25
    does_not_defend: a stolen CI private key used from the connector holder's address
    disclosed_as: not-publicly-claimed
  - connection: bastion soleur-jump forward -> web hosts and git-data tcp/22
    enforced_at: apps/web-platform/infra/bastion-cloud-init.yml 02-jump.conf
    tls: SSH-2 end to end; the bastion relays ciphertext
    min_tls_version: ssh-2
    cert_verification: on
    pqc_kex: hybrid-sntrup
    pqc_evidence: jump-dial-probe.yml runs 51797731211 and 51798996386, 2026-12-25
    does_not_defend: a compromised bastion root dropping or delaying the relay
    disclosed_as: not-publicly-claimed
```

## Open Code-Review Overlap

None. No open `code-review` issue names any of the three files.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "add per-case `export INFRA_CONFIG_STATUS_RESPONSE=...` in those two subshells" [brief] | Phase 1 step 5: one suite-wide default gives both cases a private path (form changed by CTO ruling D1) | mapped |
| 2 | "plus one cheap guard row so a future drive ... fails deterministically" [brief] | Phase 1 steps 1-3 | mapped |
| 3 | "Mind the suite's assertion-count floor and tally reconciliation, and the mutation suite's expectations" [brief] | Phase 1 step 6, AC2 | mapped |
| 4 | "set `pqc_kex` to `hybrid-sntrup`, drop `pqc_exception`, rewrite `pqc_evidence`" [addition B] | Phase 2 steps 1-2 | mapped |
| 5 | "exception `tracking_issue` #12867 -> #9421" [addition B] | Phase 2 step 3 | mapped |
| 6 | "plan the status wording that file and its linter allow" [addition D] | Phase 3 step 4 | mapped |
| 7 | "Post-merge closeout steps for the plan (parent runs them, not this PR)" [addition] | Post-merge | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `infra-config-verify.test.sh`, Phase 1 | asks 1-3 | asked |
| `encryption-posture-ledger.json`, Phase 2 | asks 4-5 | asked |
| post-mortem row, Phase 3 step 4 | ask 6 | asked |
| post-mortem status and recovery fields, Phase 3 steps 2-3 | — | inferred — justification: a done row beside `status: ongoing` contradicts itself; CTO ruling D2 |
| baked-credentials `live_verification` clause, Phase 2 step 3 | — | inferred — justification: false statement in the row being edited; CTO ruling D3 |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `scripts`, `knowledge-base`
- Planned files: 3 | Estimated changed lines: 60
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge (PR)

- [x] AC1. With a loop started by the check itself truncating `/tmp/infra-config-status-response.txt`, `bash apps/web-platform/infra/infra-config-verify.test.sh` prints `57 passed, 0 failed` and exits 0.
- [ ] AC2. `bash apps/web-platform/infra/infra-config-repush-mutation.test.sh` exits 0 with every row as expected (about 7 minutes in CI).
- [x] AC3. The four matrix rows and the two harness rows give the results listed, judged by exit code and named row, in scratch copies.
- [x] AC4. `infra-config-verify.sh` is unchanged against `origin/main`.
- [x] AC5. `python3 scripts/lint-encryption-posture.py` ends in `0 failing checks -> PASS`; the two rows read `hybrid-sntrup` without `pqc_exception`; the baked-credentials exception reads `#9421`; no `tracking_issue` in the ledger reads `#12867`; the rehearsal row is unchanged.
- [ ] AC6. Green: `scripts/lint-encryption-posture.test.sh`, `plugins/soleur/test/pqc-provider-probe.test.sh`, `tests/scripts/test-no-tofu-ssh.sh`, `tests/scripts/test-infra-privileged-tier-census.sh`, `apps/web-platform/infra/web-hosts-generic.test.sh`, `apps/web-platform/infra/inngest-replace-preflight.test.sh`, `apps/web-platform/test/seo-config-rules.test.ts` (vitest), `scripts/guard-vacuity-floor.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh`. Run these in parallel.
- [x] AC7. `bash plugins/soleur/skills/ship/scripts/ship-pir-action-items-gate.sh <the post-mortem>` exits 0; `grep -niE 'ongoing|pending|recorded upon landing' <the post-mortem>` prints nothing, and its #14110 row still reads `open`.
- [ ] AC8. The PR body has `Ref #12867`, `Ref #14701`, `Ref #9421` and no closing keyword for any of them.
- [ ] AC9. The affected gate and CI's required `test` check are green on the pushed head.

### Merge

Operator-authorizes: merging PR #14729. The merge starts two production workflows: the push-run of `apply-web-platform-infra.yml`, and `web-platform-release.yml`, which builds and then deploys to web-1 and web-2 because its path filter covers `apps/web-platform/infra/`. The typed go covers both. Stop at merge-ready and ask for the typed go naming the exact command.

### Post-merge (run by the parent session, not this PR)

1. Read both runs for the merge commit: `apply-web-platform-infra.yml` (expected: success, no resource change) and `web-platform-release.yml` (expected: success through `deploy` and `verify-peer-deploy`).
2. Get a keeper run that grades the fixed code. The keeper checks #14398's current head first and updates the branch only after a pass, so its run on the merge commit still grades a head without this fix, and a red result never updates it.
   - Read the keeper run for the merge commit. If it prints `action=updated`, go on. If it is red only on the old race, run `gh pr update-branch 14398` once. On any other red, stop and read the detail line.
   - Check that the branch holds the fix: `gh api repos/jikig-ai/soleur/compare/<merge-sha>...<head-sha> --jq .status` prints `ahead`.
   - Wait for that head's checks to go green, then take the next successful keeper run (the next push to `main`, or a dispatch of `jump-drain-keeper.yml` if none comes).
3. Close #14701 with the link to that last run.
4. Close #12867 by hand with the evidence: both Done-when lines met, the keeper run from step 2, the merged PR.
5. Tick step 3 on #9421.
6. #14398 stays open as the way back. Never merge it here.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings on the guard shape (D1), the post-mortem scope (D2) and the ledger clause (D3) are in `knowledge-base/project/specs/feat-one-shot-12867-infra-config-verify-race/decision-challenges.md`. No user interface, legal text, money or data processing is touched.

## Test Scenarios

- Given another process truncating the fixed path, when the verify suite runs, then all 57 rows pass.
- Given a drive that sets a shared path, when the suite runs alone, then I14 fails and names the path.
- Given a new drive that sets no path, when the suite runs, then it uses the private default.
- Given the edited ledger, when the posture linter runs, then it reports 0 failing checks.

## Risks

- If #14398 is ever merged, the jump goes back to web-1 and the two rows describe a dated measurement of a path no longer in use. The text gives the date and holder, so it stays true.
