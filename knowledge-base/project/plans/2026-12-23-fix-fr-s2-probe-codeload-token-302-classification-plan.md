---
title: "fix(fr-s2-probe): classify the codeload token leg on the followed response"
type: fix
date: 2026-12-23
slug: fix-fr-s2-probe-codeload-token-302-classification
branch: feat-one-shot-14599-fr-s2-codeload-classification
issue: 14599
closes: none
refs: ["#14599", "#13946", "#11637"]
draft_pr: 14600
priority: p2
domain: engineering
lane: cross-domain
brand_survival_threshold: none
---

# fix(fr-s2-probe): classify the codeload token leg on the followed response

## Enhancement Summary

**Deepened on:** 2026-12-23. **Seats:** security-sentinel, test-design-reviewer (ran the planned stub and script change as a scratch prototype), and a verify-the-negative and self-audit sweep. Seats were limited to this size on the brief's instruction.

1. The false-success tests now isolate one cause each. Before, a failed control hid whether the cut-off leg and the old 302 arm were really caught.
2. `red-run.md` holds labels only, because the suite's failure output includes the mask canary and the generated test key.
3. The validator's own copy of the Location follows the same `local +x loc` rule as the caller's.

## Overview

The FR-S2 public-pair probe reads every token `302` from the tarball endpoint as a successful read. GitHub sends that redirect without checking the object, so two deny controls fail and the run verdict is always `inconclusive` (measured in run 51358576317; output in the #13946 comment issuecomment-7997002703). This change follows the redirect once, without the credential, and classifies on the answer codeload gives. It then re-runs the probe and records the result on #13946.

Everything else about the probe (scope, environment, outcome vocabulary, legal constraints) is in the archived plan and is not restated: `knowledge-base/project/plans/archive/20261220-121045-2026-12-17-feat-credential-broker-pr3d-remainder-pr2-plan.md`.

Spec lacks valid `lane:`, so it defaulted to cross-domain (TR2 fail-closed).

## Research Insights

**Premise Validation.** #14599, #13946 and #11637 are open. The defect is live on `origin/main`: `scripts/fr-s2-probe.sh`, `http_attempt`, the arm `elif [[ "$auth" == token && "$code" == 302 ]]`. The only open PR naming #14599 is this branch's draft (#14600). The three `fr-s2-probe` environment secrets are present.

**Measured on 2026-12-23** (`jikig-ai/mu1-fixture`, credential sent to api.github.com only, user token and anonymous gave the same result):

| Target | API answer | Location | Followed answer |
|---|---|---|---|
| nonexistent | 302 | exactly one, `https://codeload.github.com/<repo>/legacy.tar.gz/<sha>`, no query | 404 |
| out_of_network | 302 | same | 404 |
| parent (the fork-only SHA) | 302 | same | 200, `1f8b` |
| parent_reachable | 302 | same | 200, `1f8b` |

No followed answer was itself a redirect. For a private repository the path is the same and the query is `token=<alphanumeric>`. **Not measured:** the Location an App installation token receives. The live run settles it (`grant=`, below).

**Property List**

- P1. A token codeload leg reads success only when codeload returned an archive for that object, and deny only on a 404.
- P2. The Authorization header never reaches codeload.
- P3. The Location, which can carry a grant, never reaches output, argv or a child's environment, and does not outlive the leg on disk.
- P4. A run that fails says why, because each run costs an operator approval.

**Cut List**

- `curl -L`: buys the follow, but the suite's static pin forbids it and it would accept any host.
- `bc_curl` for the second request: it refuses a call without a credential header.
- A re-check of the deadline between the two requests: the workflow bound already reserves one in-flight git attempt (3 x 120 s) after the deadline, and two 20 s requests fit inside it. `BOUNDS measure=1110 revoke=115` does not move.
- A new scratch file: the second request reuses `body` and `hdr`, which `cleanup_measure` and `revoke_wipe_all` already wipe.

**Repository facts**

- The 302 rule is stated only in the script, in one test label ("codeload token leg: 302 counts as reachable") and in archived plans. ADR-325, the workflow file and the runbooks do not state it. Nothing parses the `FR_S2 read=` line.
- The script header says "Redirects are never followed". That becomes false and must change.
- The suite missed the bug because its stub answers 404 at the API for an unknown SHA, where GitHub answers 302.
- Two rows expect exactly 8 anonymous calls and call them api.github.com calls. The 8 already includes 2 codeload calls. Four follows make it 12.
- `plugins/soleur/test/fixture-relative-assert.baseline.txt` holds a per-file count for `scripts/fr-s2-probe.sh` (`5`). New path operands may move it.
- Closest precedent for a bounded, credential-free follow: `plugins/soleur/scripts/sync-providers.mjs` (manual redirect plus allowlist). `scripts/lib/bearer-curl.sh` is the precedent for `--config -` fed by process substitution. `apps/web-platform/infra/bastion-heartbeat.sh` already puts a URL on that channel in the same one-line form.

**Learnings applied** (`knowledge-base/project/learnings/`)

- `bug-fixes/2026-06-08-fetch-redirect-follow-makes-3xx-auth-probe-branch-dead.md`: a mocked 302 proves nothing about the follow. The stub must return a real 302 with a Location and record what the second request carried.
- `2026-10-06-an-argv-bearer-sweep-needed-a-ratchet-a-token-shape-guard-and-a-process-substitution-not-a-pipe.md`: process substitution, not a pipe.

**Functional overlap:** none. **External research:** skipped, because the live measurement answers the only vendor question.

## Stack Skills

- soleur:typescript-node (matched by a `tsconfig.json` in the repository; this change touches no TypeScript)
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; no file there changes)

## Design

Technical rulings T1 to T5 are recorded in `knowledge-base/project/specs/feat-one-shot-14599-fr-s2-codeload-classification/decision-challenges.md`. In short:

**Which Location is accepted (T1).** Exactly one `Location` header. Strip its one trailing CR, then the whole value must equal `$CODELOAD/<repo>/legacy.tar.gz/<sha>`, built from the leg's own repo and SHA, optionally followed by `?` and a query matching `[A-Za-z0-9._~%=&+-]+` under `LC_ALL=C`. The literal comparison rules out other hosts, schemes, ports, userinfo, repos, SHAs and embedded CR/LF. The query charset rules out anything that could break the curl config line. This binds what was requested. It does not verify the returned object, so the header must not call it equal to the REST `.sha` check.

**How each answer reads (T2).** `grant=` is printed on every row where codeload was requested.

| Token leg | Class | Printed after `http=302` |
|---|---|---|
| codeload 200 with `1f8b` | success | `follow=200 grant=…` |
| codeload 404 | deny | `follow=404 grant=…` |
| codeload 200 without `1f8b` | inconclusive | `follow=200_not_gzip grant=…` |
| codeload any other code (3xx, 403, 429, 5xx) | inconclusive | `follow=<code> grant=…` |
| the codeload request fails, or its curl exits non-zero after a status line | inconclusive | `follow=000 grant=…` |
| no Location, more than one, or not the expected one | inconclusive, nothing fetched | `follow=location_missing`, `location_repeated` or `location_refused`, no `grant=` |

A token leg the API answers directly is unchanged: `http=<code>`, with 404 a deny. There is never a second hop and no new retry. The existing parent-path retry repeats the whole attempt, so each try gets a fresh Location.

**What is printed (T3).** `http=` keeps meaning the api.github.com answer, which is also the answer the wiring proof reads. `grant` is `none` or `present` and says only whether the accepted Location had a query.

**How the URL reaches curl (T4).** One helper, `anon_get`, replaces the inline anonymous call and serves both callers. The URL goes in as `url = "..."` through `--config -`.

```bash
# anon_get URL -> $STATE_DIR/{body,hdr}; REPLY = http code (000 when curl exits non-zero). No Authorization header.
anon_get() {
  local code
  code="$(env "${CURL_ENV_SCRUB[@]}" curl --disable --noproxy '*' "${CURL_API[@]}" -o "$STATE_DIR/body" -D "$STATE_DIR/hdr" -w '%{http_code}' --config - 2>/dev/null < <(printf 'url = "%s"\n' "$1"))" || code=000
  norm_code "$code"
}

# fr_s2_follow_url HDR_FILE REPO SHA -> rc 0, REPLY = the accepted Location;
#                                      rc 1, REPLY = location_missing | location_repeated | location_refused
```

The `code="$(env … curl …` start and the `printf` stay on one physical line: `scrub_sets` and `vocab_bad` both read it line by line. `CURL_API` stays on argv, because the stub and `bounds()` read `--noproxy`, `--proto` and `--max-time` there.

**Where the hop sits.** In `http_attempt`, after `LEG_RL` is read from the API headers and the API code is saved:

1. Reset the follow and grant fields at the start of every attempt, for both auth kinds.
2. When `shape=codeload`, `auth=token` and the code is 302, call `fr_s2_follow_url`.
3. On rc 0, move `REPLY` into `local +x loc` and clear `REPLY` before any other command: `wipe` starts a child, and `REPLY` can carry an inherited export attribute. Then set `grant`, wipe `body` and `hdr`, and call `anon_get "$loc"`. Inside `fr_s2_follow_url`, any variable that holds a Location is also named `loc` and declared `local +x`, so the name-based pins cover it, and no child starts after it is filled.
4. On rc 1, fetch nothing and classify inconclusive. Delete the `token && 302 -> success` arm and classify on the final code. Return the API code in `REPLY`, as today.

**Limit on the public pair (T5).** When a leg prints `grant=none`, its followed answer is the anonymous answer. codeload then cannot give evidence of a token delta, and two answers that disagree read `inconclusive` (T5 as amended in review). `no_token_delta` stays true (the token gained nothing over anonymous). State this in the script header after the sentence ending `(ADR-325 note).`, unnumbered, without repeating the phrase `Visibility-bound mechanisms (`, and in the #13946 comment.

## Files to Edit

- `scripts/fr-s2-probe.sh`: `anon_get`, `fr_s2_follow_url`, `http_attempt`, the `http_leg` print and call, and the header (redirect sentence, T5 note).
- `plugins/soleur/test/fr-s2-probe.test.sh`: stub, new rows, corrected counts and labels.
- `plugins/soleur/test/fixture-relative-assert.baseline.txt`: only if its own suite reports a changed count. Regenerate with `bash plugins/soleur/test/fixture-relative-assert.test.sh --write-baseline`.

No file is created outside `knowledge-base/`. No `.github/workflows` edit is needed: the workflow calls `measure` and `revoke`, and no input of its timeout bound changes.

## Open Code-Review Overlap

None. #14393 (review leftovers for the same script) is open but not a code-review scope-out. Acknowledged, not folded in: the CTO bound it to the private-pair PR (REVIEW-ESC-1).

## Implementation Phases

**Phase 1: tests first (RED).** In `plugins/soleur/test/fr-s2-probe.test.sh`:

1. Stub `curl()`: read `url = "..."` from the stdin config as well as argv, and log it as `src=stdin` or `src=argv`, appended after the `proto=` field (existing rows match `kind`, `noproxy` and `proto` as adjacent fields). Also inspect `-H` values, so an Authorization header on argv is never logged as `anon`.
2. Stub `route()`: the API tarball endpoint answers 302 with a Location for every SHA, unless an override says otherwise (code, Location text, query). codeload gains a `legacy.tar.gz` route with its own override key (`follow:<target>:anon`), so it does not share a counter with the direct anonymous leg. An override can also make curl exit 18 after printing 200.
3. Scenario `clean` (existing), new assertions: controls iii and iv print `http=302 follow=404 grant=none`, the parent and parent_reachable legs print `http=302 follow=200 grant=none`, and no `auth=anon` line contains `follow=` or `grant=`. This replaces the stale "302 counts as reachable" row.
4. Scenario `follow-bad`: parent_reachable gets a codeload 302, other gets a codeload 503, parent gets a foreign Location. Expect `follow=302 grant=none` with exactly one call to `legacy.tar.gz/<parent head>`; `follow=503 grant=none` twice; `follow=location_refused` with no `grant=`, zero calls to the foreign host and exactly one `tarball/$FS` call (a refusal is not a deny, so it is not retried); and `control=ii`, `iii` and `iv` `shape=codeload failed`.
5. Scenario `follow-cut`: parent exits 18 after printing 200 with `1f8b` on disk, and nothing else is overridden. Expect `follow=000 grant=none`, no `control=` line, `FR_S2 shape=codeload verdict=inconclusive wiring=ok` and exit 1, so the cut-off leg is the only cause. In the existing `ctl-iii` scenario, add the override `follow:parent_reachable:anon` = 200 without gzip. Expect `follow=200_not_gzip grant=none`, `control=ii shape=codeload failed`, and the two direct legs printing `http=500` with no `follow=`.
6. Scenario `follow-grant`: every Location carries `?token=<canary>`, and the first follow for parent answers 404 (`fail_first: 1`). Expect `grant=present`, exit 0, the shape `no_token_delta`, one 10 s sleep and two `tarball/$FS` calls (each try gets a fresh Location). In the call log, exactly 5 curl lines carry the canary, all marked `src=stdin` and none `src=argv`. Add the canary to the final leak list.
7. Unit rows for `fr_s2_follow_url` over CRLF header files (script sourced, like the existing unit rows). Accept: the bare form, `Location:` capitalised, the grant form. Refuse, comparing the exact word: missing; the valid Location twice; a valid one then a foreign one; an empty value (`location_refused`, because the header is present); `http://`; other host; userinfo; other repo; other SHA; SHA plus one character; the exact URL followed by a space and text; an empty query; a query with a quote.
8. Pins: add `loc` to `SECRET_REF`, to the `local +x` pin and to the stub's credential-environment list, and pass `loc=inherited` in the `clean` call (without that the `+x` is never exercised). Add one mutation row that prints `$loc` in a vocabulary line. Assert that exactly one non-comment line, other than the `source` of `bearer-curl.sh`, matches `\bcurl\b` (`bc_curl` does not match), and that `clean` logs exactly 6 calls to codeload.github.com, all `anon`.
9. Correct the two counts from 8 to 12 and their labels. Set `SCEN_FLOOR` to 111 and `MIN_TESTS` to the new total.

Run the suite once and save only the `FAIL: <label>` lines and the final count to `red-run.md` in this branch's specs directory. Never save the `expected` or `actual` lines: they hold the whole output, including the mask canary and the generated test key. The rows must fail because the script has not changed, not because the stub is broken: every read and shape row for commit, compare, blob and upload_pack stays green. Run-level exit and verdict rows may fail, because codeload turns them inconclusive, and so may the two anonymous-count rows.

**Phase 2: the fix (GREEN).** Edit `scripts/fr-s2-probe.sh` as in Design. Run the suite again.

**Phase 3: checks.** The probe suite takes about 280 s and has no split option, so start it together with the independent checks in one tool call: `shellcheck` on both files, `fixture-relative-assert.test.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh`, and the affected gate. Check the machine load first, because other worktrees run `test-all.sh`. The argv-bearer sweep is blocked locally by a privacy hook, so CI's required `test` check on the pushed head runs it. Run the mutation matrix below once against scratch copies.

**Phase 4: ship.** `soleur:ship`. The PR body says `Ref #14599`, `Ref #13946`, `Ref #11637` and carries no closing keyword, because the issue closes on the live result.

**Phase 5: after merge and postmerge (agent).**

1. `gh secret list --env fr-s2-probe` shows the three names. No new bootstrap go is needed.
2. Note the newest existing run's `createdAt`, then `gh workflow run fr-s2-probe.yml --ref main`. Find the later run with `gh run list --workflow fr-s2-probe.yml --event workflow_dispatch --json databaseId,createdAt,headSha,status`. If none appears in 3 minutes, stop and report rather than dispatch twice. Confirm `headSha` contains the merge.
3. Arm a Monitor watch on that run id in the same turn. The operator approves the environment (OP-APPROVE-RUN). With no approval after 24 h, cancel the run, leave #14599 open and ask again.
4. Read the log, not only the conclusion: exit 1 and exit 2 are also results. A run is complete only if it printed a final `FR_S2 verdict=` line. Apply the table.
5. After the last run, post ONE new comment on #13946: the `FR_S2 shape=` lines, the codeload `read=` lines, any `control=` lines, the final verdict line, the `excluded=` line if printed, the run id, its `headSha`, the date, the T5 sentence if any leg printed `grant=none`, and verbatim "public pair: harness validation; FR-S2 not discharged; private pair outstanding". If no run completed, say so on #14599 and post nothing on #13946.
6. Close #14599 with a link to that comment only if a run printed `FR_S2 shape=codeload verdict=` and no `control=… shape=codeload failed` line. An inconclusive parent leg or another inconclusive shape does not keep it open. A run that stopped at setup, fixture or mint measured nothing: leave it open and quote the line.

| Outcome | Action |
|---|---|
| `token_delta` | Mark the #13946 flag-on item blocked and route to OP-SCOPE-PRIVATE. codeload prints it only with `grant=present` (T5 as amended). |
| `setup=fixture_drift` | With a `fix=` hint, run it (`fork` is covered by the original go) and dispatch again. Without one, stop and report the reason. |
| `mint=unauthorized` | Stop. A fresh relay needs a fresh typed go. |
| any other `setup=` or `mint=` | Stop and report the line on #14599. |
| `revoke=failed` | Post anyway with `expires_at`, and file an issue. |
| `inconclusive`, and every cause is 000, 403, 429, 5xx or `skipped=deadline`, in any shape | Load, not a defect. Dispatch again at least 1 h later with a new approval, at most twice. Count the runs since the merge with `gh run list`. |
| `inconclusive` for any other reason (`location_*`, `200_not_gzip`, a control that read the wrong class, `wiring=unproven`) | Do not dispatch again. Post, and take it to the CTO with the printed words only. |

## Guard Contract

### Guard 1 — the followed Location

**Property.** The probe fetches a redirect target only when it is the codeload archive of the repo and SHA that leg asked for, and never with the credential or in a place another process or the log can read it.

**Threat model.** Accidental drift in a later edit, and an unexpected answer from GitHub. Not an author evading the suite.

**Assembly.** Every redirect reaches the network through one path: `http_attempt` -> `fr_s2_follow_url` (the only reader of the Location) -> `anon_get` (the only curl call that is not `bc_curl`). The suite pins that there is exactly one such call, so a second path is itself a failure.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Accept any `https://codeload.github.com/` URL instead of the exact string | RED (other repo, other SHA unit rows) |
| 2 | Take the last Location when there are several | RED (the valid Location twice) |
| 3 | Never call the follow, old 302 arm in place (today's script) | RED (`clean`: controls iii and iv) |
| 4 | Keep the old `token && 302 -> success` arm alongside the follow | RED (`follow-bad`: codeload's own 302 on parent_reachable reads success, so the control ii line disappears) |
| 5 | Send the followed request through `bc_curl` with the token | RED (codeload call not anonymous) |
| 6 | Put the URL back on argv | RED (`follow-grant`: canary lines marked `src=argv`) |
| 7 | Read `LEG_RL` after the follow instead of before it (reorder) | RED (`clean`: wiring unproven) |
| 8 | Suite: the stub answers 404 at the API for unknown SHAs again | RED (`clean` expects `http=302 follow=404`) |
| 9 | Validator refuses everything | RED (three accept rows, `clean`) |

Rows 1, 2 and 9 need only the unit table, and row 3 is the Phase 1 run. Rows 4 to 8 need the suite: run copies side by side, at most three at a time.

**Anchor.** The expected Location shape comes from the live measurement above, not from the script. The post-merge run checks it again against GitHub.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The credential broker's flag-on decision for customer sessions would rest on a wrong or missing FR-S2 harness reading.
- **If this leaks, the user's data is exposed via:** a signed codeload link in a public Actions log. No grant was seen for this public pair with a user token or anonymously, and the App-token link is unmeasured. The Location is therefore kept off output, argv and the environment.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** the parent plan carried `single-user incident` because it introduced a credential. This change adds none, runs only by operator-approved dispatch on a public test repository, and cannot discharge FR-S2 (`discharged=false` is a literal).

## Observability

```yaml
liveness_signal:
  what: "fr-s2-probe.yml run conclusion and its FR_S2 verdict= line (layer: GitHub Actions)"
  cadence: "per dispatch"
  alert_target: "the dispatching agent's Monitor watch, and GitHub's failed-run email"
  configured_in: ".github/workflows/fr-s2-probe.yml"
error_reporting:
  destination: "GitHub Actions run log and exit code"
  fail_loud: "FR_S2 control=... failed and verdict=inconclusive with exit 1; token_delta with exit 2"
failure_modes:
  - mode: "GitHub changes the Location shape, or an App token gets a different one"
    detection: "follow=location_refused, location_missing or location_repeated on the read line, exit 1 (layer: GitHub Actions)"
    alert_route: "agent run watch"
  - mode: "codeload is throttled or down"
    detection: "follow=<code> or follow=000, verdict inconclusive, never deny (layer: GitHub Actions)"
    alert_route: "agent run watch"
logs:
  where: "gh run view <id> --log"
  retention: "GitHub Actions default, 90 days"
discoverability_test:
  command: curl -s "https://api.github.com/repos/jikig-ai/soleur/actions/workflows/fr-s2-probe.yml/runs?per_page=1"
  expected_output: "conclusion"
```

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** the CTO ruled T1 to T5 (see Design) and re-measured the endpoints. It added the exit-code rule, the `grant` field, the separate stub key, and the warning that the suite's vocabulary scan does not flag a printed Location variable today.

No other domain is affected. No user interface, regulated data, new infrastructure, new service connection (the anonymous leg already talks to codeload) or architecture decision is involved. ADR-325 lists codeload only as a read shape and stays correct.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "On a token 302, follow Location once WITHOUT the Authorization header and classify on the final response (200 with gzip magic 1f8b = success, 404 = deny)." | Phase 2; Design T1, T2 | mapped |
| 2 | "Never log the Location; keep the leg-scratch wipe." | Design T4; Phase 1 items 6 and 8 | mapped |
| 3 | "token 302 whose Location returns 404 reads deny for controls iii/iv; 302 whose Location returns 200 with 1f8b reads success. Failing tests first." | Phase 1 items 3 to 7 | mapped |
| 4 | "A PR touching only scripts/ and plugins/soleur/test/ needs no .github/workflows edit; confirm." | Files to Edit (confirmed); AC7 | mapped |
| 5 | "Dispatch `gh workflow run fr-s2-probe.yml --ref main`, find the run by createdAt, arm a Monitor watch." | Phase 5 items 1 to 3 | mapped |
| 6 | "Post ONE new #13946 comment" | Phase 5 item 5 | mapped |
| 7 | "Then close #14599 if the codeload controls pass (so the PR body uses Ref, not Closes)." | Phase 4; Phase 5 item 6 | mapped |
| 8 | "split slow suites into independent parts run at the same time in one tool call, without overloading the machine" | Phase 3 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/fr-s2-probe.sh` edit | asks 1, 2 | asked |
| `plugins/soleur/test/fr-s2-probe.test.sh` edit | ask 3 | asked |
| Location validation (`fr_s2_follow_url`) | "the Location must be validated (single value, https, host exactly codeload.github.com, no userinfo or CR/LF) before it is fetched" | asked |
| `follow=` field | "decide what the printed http= value is for a followed leg" | asked |
| `grant=` field | — | inferred — justification: the App-token Location shape is unmeasured, and without the field the next run could not settle it and would cost another approval (CTO T3) |
| Non-zero curl exit reads `000` | — | inferred — justification: a cut-off transfer that printed 200 with `1f8b` on disk would otherwise read as success, which breaks P1 (CTO T2) |
| `fixture-relative-assert.baseline.txt` edit | — | inferred — justification: that suite compares the count row by row and would fail CI |
| Script header text | "Check whether any documentation (ADR-325, the workflow file, runbooks) states the old 302 rule." | asked |

### Split Assessment

- Subsystems touched: 2 — `scripts`, `plugins/soleur`
- Planned files: 3 | Estimated changed lines: 230
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

Before merge:

- [x] **AC1.** `clean` prints `FR_S2 read=codeload target=nonexistent auth=token http=302 follow=404 grant=none` and the same for `out_of_network`, `follow=200` for `parent_reachable` and `parent`, no `control=` line, and `FR_S2 shape=codeload verdict=no_token_delta wiring=ok`.
- [x] **AC2.** `follow-bad`, `follow-cut` and `ctl-iii` print the exact `follow=` words in the Design table. The 302 and the non-gzip 200 fail control ii, the 503 fails controls iii and iv, and the cut-off alone makes the codeload shape inconclusive.
- [x] **AC3.** Every `fr_s2_follow_url` row passes on the exact word, and a refused Location causes no request.
- [x] **AC4.** The grant canary is in no scenario's output and on no curl argv, no curl call to codeload carries Authorization, and the script has exactly one curl call that is not `bc_curl`.
- [x] **AC5.** The Phase 1 failing rows are in `red-run.md`, and every mutation row was seen RED.
- [ ] **AC6.** `bash plugins/soleur/test/fr-s2-probe.test.sh` exits 0 with `BOUNDS measure=1110 revoke=115` unchanged, and CI's required `test` check is green on the pushed head.
- [ ] **AC7.** `git diff --name-only origin/main...HEAD` lists only the files above and `knowledge-base/`, nothing under `.github/`. The PR body has `Ref #14599` and no closing keyword for it.

After merge:

- [ ] **AC8.** A run dispatched on `main` after the merge printed a final `FR_S2 verdict=` line. Every `read=codeload … auth=token http=302` line in it carries `follow=`, and `grant=` unless `follow=` is a `location_*` word.
- [ ] **AC9.** If any run completed, exactly one new #13946 comment holds the Phase 5 item 5 content, however many runs were dispatched. If none completed, none is posted there and #14599 says so.
- [ ] **AC10.** #14599 is closed if and only if a run printed `FR_S2 shape=codeload verdict=` and no `control=… shape=codeload failed` line.

## Test Scenarios

All rows are `integration` (the script run against PATH stubs), except the `fr_s2_follow_url` table and the static pins, which are `unit`.

- Given a token 302 whose Location answers 404, when controls iii and iv run, then both read deny.
- Given a token 302 whose Location answers 200 with `1f8b`, when the parent leg runs, then it reads success.
- Given a Location for another host, when the leg runs, then nothing is fetched and the line says `location_refused`.
- Given a Location with a grant, when the run ends, then the grant is in no output and on no argv.

## Risks

| Risk | Mitigation |
|---|---|
| The App-token Location differs and is refused | It fails closed as `location_refused`. The path was exact in every measurement, public and private, and any conservative query is accepted. |
| `anon_get` also serves the REST anonymous legs | Same flags and environment, covered by the existing rows. A cut-off transfer now reads 000 instead of the printed code, which is the safer reading. |
| A signed grant may outlive the run | Unmeasured. Input for the private-pair PR on #13946. |

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- `static_pins` rejects, on any non-comment line, a short option cluster containing `L` or `v` (any command, for example `awk -v`), `--location` and `--verbose`, even when the line only mentions them.
- `SCEN_FLOOR` is an exact match, not a floor. Every new `run_probe` call moves it.
