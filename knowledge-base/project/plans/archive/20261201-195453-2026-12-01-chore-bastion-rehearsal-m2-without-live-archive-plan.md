---
title: "test(infra): make the bastion rehearsal's M2 row die without the live archive, and build its fixtures over https"
type: chore
date: 2026-12-01
slug: chore-bastion-rehearsal-m2-without-live-archive
branch: feat-one-shot-13286-bastion-m2-hermetic
issue: 13286
closes: 13286
lane: single-domain
priority: p2-medium
domain: engineering
brand_survival_threshold: none
---

# test(infra): bastion rehearsal, M2 without the live archive and an https fixture build

## Enhancement Summary

**Deepened on:** 2026-12-01. **Agents:** CTO (seven rulings, one narrowed), test-design, code-simplicity. The full fan-out was not run: one test file, proportional by the brief.

1. The M2 mechanism was measured four ways; the netns rule is the only one whose control (the unmutated template) boots ready.
2. Review cut the image check and the `sed` recipe, and added a build check that apt really reads the https config.
3. Review added an offline row for the EACCES predicate, and corrected why M2 is red today (slow or hanging, not dead).

## Overview

`apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh` boots the bastion's user-data under real cloud-init. Row M2
removes `preserve_sources_list` and requires the boot to die at apt. Today that death waits on the
archive's tcp/80. When the archive is slow or hangs after connect, M2 is declined or hits `BRH_BOOT_CAP`, though the template is fine. The other
measured reds were the fixture image build's apt step.

This PR does three things, all in the test file plus one stale comment:

1. Closes tcp/80 inside M2's own network namespace, so apt fails at `connect()` and no packet reaches the archive. B2,
   which boots the real template, gets the same rule and must still end ready.
2. Builds the fixture images over https, with a wider apt budget and a smaller index.
3. Stops M2 from being declined: it no longer depends on the archive's answer, so a red M2 that booted is a FAIL.

No template, Terraform, role or dispatch-workflow change. Spec absent: `lane: single-domain` is set from the brief (one
test file, engineering only).

## Research Insights

**Premise validation.** #13286 open, no closing PR; #12867, #9421, #12008 open; PRs 13154 (draft), 13208 and 13169 open.
The only open PR naming #13286 is 13290, this branch's own. The file is on `origin/main`. ADR-327's 2026-12-01 addendum
asks for exactly this follow-up and rejects nothing proposed here.

**What M2 does today (measured locally, 2026-12-01).** `cc_apt_configure` writes `URIs: http://archive.ubuntu.com/ubuntu`
and `Suites: UNAVAILABLE ...`, because the fixture has no `lsb_release`. apt then gets a 404 for a suite that does not
exist, at `apt_update`. So the current death is a fixture artifact that waits on port 80. (With the archive pinned unreachable the unmodified M2
also ends green, in 135 s wall: a dead archive is not the fault, a slow or hanging one is.) The real host would
die later, at `apt_path`, because the allowlist carries tcp/443 only.

**Options measured** (scratch copy, real boots, no repo file changed):

| Run | Result |
| --- | --- |
| M2 with `ip rule add pref 1 ipproto tcp dport 80 prohibit` in its netns | Fatal `apt_update` in 34 s; every fetch fails with `Cannot initiate the connection to archive.ubuntu.com:80 (...). - connect (13: Permission denied)` |
| The **unmutated** render in M2's slot, same rule | `fresh_boot_ready` in 44 s; M2 red on all three legs (sources, fatal, no-ready) |
| B2 (real template, two boots), same rule | All six assertions pass |
| M2 with the rule and `BRH_ARCHIVE_PIN=192.0.2.1` (archive unreachable), images cached | M2 green, 99 s wall. Only its EACCES assertion discriminates (see the unmodified run above) |
| M2 with the archive names pointed at a stub answering 405 on :80 | Also dies at `apt_update` in 32 s, but the unmutated render would die there too (TLS), so its fatal leg does not discriminate. Rejected |
| Full prototype of changes 1 to 3 (a `sed`-derived sources file, before the two checks below) | PASS, 138 assertions, 342 s wall |
| Static `https.sources`, cold build, `BRH_STATIC_ONLY=1` | Both images built over https, 45 s of apt; `apt-bounded.test.sh` 37 of 37 |
| Build assertion below, in the base image | rc 0 as planned; 94 with the export dropped; 94 with the mount dropped |

**Image build.** Of 30 executions sampled on 2026-12-01 (after the ADR's cutoff), 6 were image-build reds: two 12:5xZ and one 12:49Z with
the archive probe failing, one 13:49Z probe failing only at classification, and 13:06Z and 13:31Z with the probe at 200 (jobs 142643260923, 142645811355, 142648983763,
142655887812, 142676796589, 142687821365). Greens lie between them. All six spent 150 s of 150 s in two attempts (90 + 60).
Green ones spent up to 140 s. The ADR-recorded logs are jobs 139848520337, 141861473795, 141867079170 (build),
141929937516 (M2 at `BRH_BOOT_CAP`, 152 s) and 141937973390 (M2 skipped).

- `lib/apt-bounded.sh`: 90 s per attempt, at most 3 attempts, one shared budget; lists and archives stay in the state dir
  between attempts, so progress accumulates. It sets no `Acquire` timeout, and it is not edited here.
- The base image has no CA bundle and no `/etc/ssl/certs`. `APT_CONFIG` pointing at a file with `Dir::Etc::sourcelist`,
  `Dir::Etc::sourceparts "-"` and `Acquire::https::CaInfo` builds over https; `install --print-uris` shows https URLs; nothing stays in the image.
- `Components: main` takes the index from 34.3 MB to 5.9 MB. Every fixture package resolves in main (`apt-get install -s`).
- `docker commit` keeps container env, so `-e APT_CONFIG` would be baked into the image.

**Deadline.** `DEADLINE_S` = build cap + 600 s of boot waves, counted from the build's start. Job `timeout-minutes` is 18 (1080 s).
Measured over 30 jobs: 25 to 67 s from the job's start to the build's start (66.6 s in job 141861473795, with both archive probes timing out), so
under 70 s; then up to 45 s for a last re-probe, the verdict and the failure upload. 70 + 900 + 45 = 1015 s of 1080 s. Review amendment (CTO,
2026-12-01): one static assertion pins the job's `timeout-minutes` x 60 >= `PRE_BUILD_S` (70) + `DEADLINE_S` + `POST_DEADLINE_S` (45).

**Guards that read this file.** `apt-bounded.test.sh` row A10 (arm line, mount token, `|| exit $?`, no raw apt verb in a
`.test.sh`), `guard-vacuity-floor.test.sh` (the `MIN_CASES` literal next to its check), `fixture-relative-assert`,
`test-infra-suite-registration.sh` (job copies compared with comments stripped), `bastion-lint.py` (reads `IMAGE_ASSUMED_USERS`).

**Overlap with PR 13154.** It edits `ROW_CASES`, `STATIC_CASES`, `MIN_CASES`, the `local -a ah=` line, the wave list and `start_stub`.
This plan leaves `ah=`, the waves and `start_stub` alone; whichever PR merges second re-adds the three counts.

**Learnings applied.** `2026-10-02-a-shared-apt-budget-must-be-charged-in-apt-seconds...`;
`2026-10-09-a-text-regex-guard-loses-to-spellings...`.

**Skipped by proportion:** community and functional discovery, external research (the facts above are measured).

### Property List

1. M2 grades without any answer from the archive.
2. M2 goes red if the mutation is not what kills the boot.
3. The fixture build uses https and survives a slow archive better than today.
4. No row grades less than before; no retry hides a red.

### Cut List

- Stub archive for M2 → property 1: its death is not caused by the mutation (measured above).
- New control boot → property 2: B2 under the same rule gives it at zero boot cost. It is no control in a run where B2 itself is declined, and such a run is a SKIP, never a PASS.
- An image check "sources stay http" → no property: B1's exact URI compare already reds it (CTO, narrowed 2026-12-01). It says nothing about a baked `APT_CONFIG` either.
- A `sed`-derived sources file → property 3: a static file needs no refusal code and leaves nothing in the image.
- Editing `lib/apt-bounded.sh` → property 3: seven suites share it; a constant in this file is enough.

## Hypotheses

Keyword-triggered (`timeout`). No sshd, firewall or host fix is proposed; the timeouts are outbound fetches from GitHub runners.

- L3 firewall allow-list: not verified, not relevant (no inbound path, no Hetzner host).
- L3 DNS and routing: verified from the logs; names resolve (185.125.190.81 or 104.20.28.246) and connects or reads time out.
- L7 TLS: at 12:49Z, 12:53Z and 13:49Z https probes timed out with 0 bytes received (at 12:57Z the archive probe timed out before connecting). https does not remove the archive being unavailable.
- L7 application: none claimed.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing at once. A false red can block a bastion recovery; a vacuous green
  could let a broken bastion template be born. Nothing dials the bastion today.
- **If this leaks, the user's data is exposed via:** no path; the job binds no credential and every fixture is synthesized. The CA file copied into the build is public.
- **Brand-survival threshold:** none
- threshold: none, reason: a CI test file with no credential and no production effect; no consumer dials the bastion yet.
- **Threshold decision (challengeable):** `none`, because the gate this suite feeds protects a host with no user traffic; the first dialer PR declares its own.

## What a merge does

- **`apply-web-platform-infra.yml`** fires: `apps/web-platform/infra/**` is in its push paths and no negated path covers this
  file. It reads the whole Terraform root, and no `.tf` file reads a `*.test.sh`, so the plan has no input from this diff.
  The last test-only merge (13224, run 46621186373, 2026-12-01) planned "No changes" and applied 0/0/0, and it still opened the tunnel
  SSH bridge and ran the heartbeat arm step.
- **Ruling:** the branch carries `[skip-web-platform-apply]` alone on its own line in one commit's message body (precedent 13239,
  same day; 13224 went without). `preflight` then sets `skip=true` and `apply` is skipped. A PR-body line has no effect. A commit subject
  becomes a `* ...` line in the squash and is ignored.
- The concurrency group is shared (`apply-deploy-pipeline-fix`, `cf-lb-overlay`, `cf-account-migrate`, `inngest-provision-rehearsal`, the key-rotate workflows), so a skip run can displace a
  pending real apply: merge only when none of them is queued or in progress (read the group name in the workflow and list its users at merge time).
- **`apply-deploy-pipeline-fix.yml`** does not fire (named files only, none here). **`web-platform-release.yml`** fires, because its paths include
  `apps/web-platform/**`: a release and the normal web deploy follow, with no app change. No dispatch is issued by this PR.
- The #12931 merge freeze ended 2026-11-30T19:37Z. Before the merge, main's latest infra apply and web deploy must be green.
- Also on this push: `validate-vector-config.yml` (its `apps/web-platform/infra/*.sh` path matches), and the unfiltered workflows (`ci`, `secret-scan`, `tenant-integration`, `vendor-pin-verify`,
  `merge-bypass-audit`, `codeql-main-alert-gate`, the two `skill-security-scan` ones). None applies infrastructure.
- **`infra-validation.yml`** runs `bastion-boot-rehearsal` on the PR and on `main`.

## Files to Edit

- `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`
- `.github/workflows/infra-validation.yml` — comment only, the derivation above `timeout-minutes: 18` in `bastion-boot-rehearsal`

## Files to Create

- None outside `knowledge-base/`.

## Open Code-Review Overlap

#8735 names `infra-validation.yml` (notify-main-failure on cancelled jobs). Acknowledge: different job, this PR edits one comment.

## Implementation Phases

Content anchors, not line numbers. Assertions first (red), then the mechanism (green).

### Phase 1 — M2 (red first)

1. A helper `eacces80 <log>` greps `archive\.ubuntu\.com:80 .*connect \(13: Permission denied\)`. `assert_M2` calls it before the fatal check: *(Superseded in review: see Review amendments.)*
   `rk "apt's own error names the closed plain-http port (archive.ubuntu.com:80, EACCES)"`. One offline `chk` drives it: rc 0 on the measured line; rc 1 on the 404 line, on a
   `Could not connect ... connection timed out` line and on a `security.ubuntu.com`-only EACCES line. Narrow the fatal to `apt_update` and its label to match: `apt_path` is
   reachable only after tcp/80 answered. Review amendment (CTO, 2026-12-01): `apt_install` dropped, since under EACCES with the image's lists empty `apt-get update` exits 100
   (measured), so the template's update loop dies at `apt_update`; the dead-mirror exit 0 holds only when a :80 server answers.
2. Run `BRH_ROWS=M2`: the new assertion must be red against today's `gather`. Record it in the PR body.
3. `boot_once`, directly after `X ip addr add 10.0.1.70/32 dev lo`: for `M2|B2` only, `X ip rule add pref 1 ipproto tcp dport 80 prohibit`,
   stderr to `$RD/f/$tag.rule.err`. A non-zero rc writes `tcp/80 not closed: ...` to `$RD/f/harness` and returns 1. It runs on every boot of the row (B2 starts twice).
   Comment: B2 boots the real template under the same rule and must end ready, so the mutation is what kills M2.
4. `gather`'s fact list gains `fact rules 'ip rule show'`. B2's "status done" assertion also requires `dport 80 prohibit` in `f/rules.out` and its label names the closed port, with `$(rf rules.out)` in its detail, so a control whose rule was lost (never added, or flushed by networkd) is red. Measured: the rule is present at the end of both rows. It samples boot two; a failed add on either boot is HARNESS. No count changes. *(Superseded in review: see Review amendments.)*
5. `flush_row`: `[ "$ROW" = M2 ] && stg=designed` after the M1 line, with one comment line.
6. After `reprobe()`: one offline `chk`. In a subshell, with both probes failing and a synthesized `apt_update` fatal, `flush_row` declines F1 (`1/0` skipped/failed) and fails M2 (`0/1`). *(Superseded in review: see Review amendments.)*
   `ev` writes the capture (`ev fresh_boot_not_ready_apt_update fatal`).

### Phase 2 — the fixture build

1. `write_helpers` gains two static recipe files, heredocs like `debs.sh`:
   - `recipe/https.sources`: deb822, one stanza `https://archive.ubuntu.com/ubuntu/` (`noble noble-updates noble-security`; review amendment, CTO 2026-12-01:
     one host, the archive also serves noble-security), `Components: main`, the Ubuntu archive keyring. The URI **keeps the trailing slash**: B1's `sources_https` compares the slashless form exactly, so even a
     verbatim copy into the image reds B1 if the template stops writing its own. One comment says so.
   - `recipe/apt-https.conf`: `Dir::Etc::sourcelist "/recipe/https.sources";`, `Dir::Etc::sourceparts "-";`, `Acquire::https::CaInfo "/recipe/ca.crt";`
2. The host CA bundle: `cp -L /etc/ssl/certs/ca-certificates.crt "$WORK/recipe/ca.crt"` at the top of `build_images`, before any arm line; a failure sets `BUILD_FAIL` and returns 1.
   Modes for the `_apt` user: `0755` on `recipe/`, `0644` on its files. The bundle stays out of the tag hash (it varies by host).
3. Both builds: `export DEBIAN_FRONTEND=noninteractive APT_CONFIG=/recipe/apt-https.conf` inside the `bash -c` (never `docker run -e`: `docker commit` keeps env, and apt only
   warns about a missing config file, so step 4 is the check). The cloud build gains `-v "$WORK/recipe:/recipe:ro"` after the state mount. The arm and lib-sourcing lines do not move.
4. After the lib is sourced, both builds prove the config is in force, since apt only warns when it is missing:
   a shared `recipe/https-check.sh` (CTO, 2026-12-01, amended): `apt-config shell S Dir::Etc::sourcelist P Dir::Etc::sourceparts` must match `*recipe/https.sources*P=?-?`, `ca.crt` must be non-empty and no `http:` may be in the recipe; otherwise `exit 94`. 94 is unused elsewhere and is a FAIL, never the rc 100 decline. *(Superseded in review: see Review amendments.)*
5. The `IMG_MIN` hash `cat`s both new files too (`IMG_CLOUD` hashes `IMG_MIN`, so it follows). *(Superseded in review: see Review amendments.)*
6. `APT_BUDGET_S=270` (three 90 s attempts), `BUILD_CAP_S=300`. The attempt cap and `timeout-minutes: 18` do not change. The deadline line reads 900 s.

### Phase 3 — counts and text

1. `ROW_CASES[M2]` 4 → 5; `STATIC_CASES` 81 → 84; `MIN_CASES` 136 → 140 (84 static + 56 row) and its comment (the third static row is the review's job-timeout assertion).
2. Header: the M2 entry under ROWS; one divergence-table row: "tcp/80 closed in the netns of M2 and B2" leaves untested "the real host, where :80 answers until
   egress_load, so the same mutation would die at `apt_path`". Word it as independent of the archive's answer, not as hermetic:
   host DNS at script start and the image build still need the network.
3. `infra-validation.yml` comment: build cap 300 s, sum 900 s = 15 min, and the closing arithmetic, which the new sum falsifies (13 + 3 + 2 becomes 900 + 64 + 45 = 1009 s of 1080 s). *(Superseded in review: see Review amendments.)*

### Phase 4 — verification

1. `bash -n`; `shellcheck -x` adds no code beyond today's SC2030/SC2031 info lines; `apt-bounded.test.sh`, `guard-vacuity-floor.test.sh`, `test-infra-suite-registration.sh`,
   `tests/scripts/test-bastion-host-replace-workflow.sh`, `apps/web-platform/infra/bastion.test.sh`.
2. Full local run: PASS. `BRH_ARCHIVE_PIN=192.0.2.1 BRH_ROWS=M2` with images cached: M2 green.
3. Every row of the Guard Contract matrix, on a scratch copy, red for the stated reason.

## Guard Contract

### Guard 1 — M2, the preserve_sources_list row

**Property.** M2 is green only if the boot died because the removed line made apt use plain http.

**Assembly.** `gather` → `boot_once` is the one chokepoint for every boot of every row; `assert_M2` is the one place M2 is graded; a row can be declined in two places: `flush_row` (a booted row) and the `SKIP_ALL` branch of the row loop (no image, so no boot; unchanged).

**Mutation matrix.**

| # | Mutation | Must go red |
| --- | --- | --- |
| 1 | `ROW_RENDER[M2]` set to the real render (mutation not applied; the rule's precondition holds, the property does not) | M2 sources, EACCES, fatal and no-ready all FAIL |
| 2 | `ip rule` removed for M2 (apt gets the live 404 again) | M2 EACCES FAIL |
| 3 | `ip rule` moved to after the wait loop (reorder) | M2 EACCES FAIL; B2 HARNESS (boot one's container has exited) |
| 4 | `ip rule` command made to fail (`dport 80 bogus`) | M2 and B2 HARNESS; the run ends `rows booted N + skipped unbooted 0 != rows selected M` |
| 5 | Rule written as `dport 443` | B2 FAIL (the real template cannot reach apt) and M2 EACCES FAIL |
| 6 | Rule removed from B2 (case arm `M2)` only) | B2's status assertion FAIL: its `ip rule show` evidence lacks the rule (review: now `ip route get` for the archive's port 80 must be refused) |
| 7 | `stg=designed` for M2 removed | Decline self-test FAIL |
| 8 | Dispatch: `assert_M2` replaced by `:` | `ROW_CASES` mismatch FAIL |
| 9 | `eacces80` weakened to match anything | Its offline row FAIL |
| 10 | Second member: `F1` also set to `designed` | Decline self-test FAIL (its F1 half) |

**Harness rows.** `_dec` returning a constant is red (its two halves want different values). Must-PASS inputs that are not the canonical: M2 with `BRH_ARCHIVE_PIN=192.0.2.1`; B2 under the rule. *(Superseded in review: see Review amendments.)*

**Anchor.** The template line itself: `mutate` requires exactly one occurrence of `A_M2_FROM`, else `BRH_ANCHOR_MISS`. The counts (`ROW_CASES`, `MIN_CASES`) are consistency checks only.

### Guard 2 — the fixture build uses https

**Property.** An image is committed only if apt read the https sources and the mounted CA bundle.

**Assembly.** The two `docker run` builds in `build_images`; both must source the lib and then pass the same line before `gd_apt_install_bounded`.

**Mutation matrix.** The tag hashes `build_images` (both inline scripts), the recipe and the check, so editing any of them rebuilds. Bust the tag (`WEEK` or `docker image rm`) only to re-run a mutation of a file outside the hash, such as `lib/apt-bounded.sh` before review added it.

| # | Mutation | Must go red |
| --- | --- | --- |
| 1 | The `export APT_CONFIG` dropped from the minimal build | Build FAIL, rc 94 |
| 2 | The `/recipe` mount dropped from the cloud build (second member) | Build FAIL, rc 94 |
| 3 | `sourcelist` pointed at the image's own file in `apt-https.conf` | Build FAIL, rc 94 |
| 4 | `ca.crt` empty | Build FAIL, rc 94 |
| 5 | `sourceparts "-"` line dropped | Build FAIL, rc 94 |
| 6 | One URI in `https.sources` set to `http://` | Build FAIL, rc 94 |
| 7 | The `export APT_CONFIG` dropped from the cloud build | Build FAIL, rc 94 |
| 8-21 | Review: `APT_CONFIG` unset, sources missing, sources empty, CA empty, CaInfo dropped, sourceparts dropped, Verify-Peer false, AllowInsecureRepositories true, `Trusted: yes`, an `http://`, `mirror://` or `ftp://` URI, sourcelist elsewhere, `/etc/apt/-` present (14) | The check refuses each with a named reason, measured in the fixture image |

## Observability

```yaml
liveness_signal:
  what: "bastion-boot-rehearsal job verdict line and its ::error annotations"
  cadence: "per pull request and push that touches the infra paths, and per bastion dispatch"
  alert_target: "ops email from notify-main-failure in infra-validation.yml on a red push to main"
  configured_in: ".github/workflows/infra-validation.yml"
error_reporting:
  destination: "GitHub Actions annotations titled bastion-boot-rehearsal; failure artifact bastion-boot-rehearsal-workdir"
  fail_loud: "FAIL: M2: <assertion> with the last stage; HARNESS: tcp/80 not closed; fixture image build rc=94 or rc=100"
failure_modes:
  - mode: "the tcp/80 rule is flushed or not added"
    detection: "M2's EACCES assertion reds from the container's own cloud-init-output.log; a failed add is HARNESS"
    alert_route: "job log and annotation; notify-main-failure on main"
  - mode: "the fixture build times out on a slow archive"
    detection: "FIXTURE_APT_CAUSE line with stage, attempt, spent and budget"
    alert_route: "job log and annotation; notify-main-failure on main"
logs:
  where: "GitHub Actions job log and the uploaded work dir"
  retention: "90 days for logs, 14 days for the work dir"
discoverability_test:
  command: grep -c "ipproto tcp dport 80 prohibit" apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh
  expected_output: "1"
```

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO, 2026-12-01: rule over stub, B2 as a standing control, attribution assertion, decline removed, budgets 270/300, `Components: main`, kill switch used. The rulings are in `decision-challenges.md`. Product: no UI file; none.

## Residual

The archive being unavailable still reds the image build and the https rows (B1, B2, B1-C and the rest). This PR removes M2's dependence and lowers the build's exposure; it does not
claim a rate. The rate is read later from this merge, per ADR-327's re-read, as job executions, with the query split so each slice stays under 1000 runs, and with build reds counted apart from M2 reds.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Make M2 die without the live archive" [issue #13286] | Phase 1 | mapped |
| 2 | "move the fixture image build to https with wider apt budgets" [issue #13286] | Phase 2 | mapped |
| 3 | "Every row keeps grading: a green must still mean the suite could go red." [issue #13286] | Phase 1 steps 1, 4, 5, 6; Guard 1 | mapped |
| 4 | "no retry that hides a red, no row demoted to SKIP, and M2 must still prove the mutation is caught, not die for an unrelated reason" [brief] | Phase 1 steps 1 and 3; matrix rows 1, 2 and 7 | mapped |
| 5 | "the plan must state what a merge does there and whether the repo's `[skip-web-platform-apply]` convention applies to a test-only diff" [brief] | What a merge does | mapped |
| 6 | "PR body: Closes #13286, and \"Ref\" (never Closes) for issues 12867, 9421, 12008" [brief] | AC9 | mapped |
| 7 | "After merge the re-read window of the rate starts at this merge; note that on issue 12867 at close-out" [brief] | Post-merge | mapped |
| 8 | "keep the diff small to keep its rebase cheap" [brief] | Overlap with PR 13154; AC8 | mapped |
| 9 | "main's latest infra apply and web deploy must be green when merging" [brief] | AC10 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `bastion-runcmd-rehearsal.test.sh` edits | asks 1–4 | asked |
| `infra-validation.yml` comment | — | inferred — justification: the comment derives 780 s from the cap this PR changes; CTO ruled to update it |
| B2 under the rule | ask 4 | asked |
| `Components: main` | — | inferred — justification: the build reds are download stalls and it removes most of the index bytes; CTO ruled to include it |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform/infra`, `.github/workflows` (comment)
- Planned files: 2 | Estimated changed lines: 100
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

Pre-merge:

- [x] AC1 Full local run ends `PASS (143 assertions, 0 failed)` from a cold build, with the deadline line at 900 s.
- [x] AC2 `BRH_ARCHIVE_PIN=192.0.2.1 BRH_ROWS=M2` with images cached: M2's five assertions pass.
- [ ] AC3 The PR's `bastion-boot-rehearsal` job is PASS in CI (not SKIP), with no skipped row.
- [x] AC4 Every boot-free and boot matrix row of the Guard Contract is run on a scratch copy and is red for its stated reason.
- [ ] AC5 The Phase 1 step 2 red run is in the PR body.
- [x] AC6 `apt-bounded.test.sh`, `guard-vacuity-floor.test.sh`, the `fixture-relative-assert` suite, `test-infra-suite-registration.sh`, `test-bastion-host-replace-workflow.sh` and `bastion.test.sh` are green (the second and third were not run at plan time).
- [x] AC7 `git diff origin/main --name-only` lists only the two planned files and `knowledge-base/` paths; the diff in `infra-validation.yml` has only `#` lines.
- [x] AC8 The diff has no hunk on the `local -a ah=` line, the `WAVES=` line or `start_stub`.
- [ ] AC9 The PR body says `Closes #13286`, `Ref #12867`, `Ref #9421`, `Ref #12008`, and carries no closing keyword for the last three.
- [ ] AC10 One branch commit body line is exactly `[skip-web-platform-apply]`
  (`gh pr view 13290 --json commits --jq '[.commits[].messageBody | split("\n")[] | select(. == "[skip-web-platform-apply]")] | length'` prints 1 or more). Before queueing: main's latest infra apply whose `apply` job ran, and
  the latest web deploy, are green; no run in the shared Terraform concurrency group is queued or in progress; no other PR is in the merge queue (the token reaches every commit of the push).

Post-merge (agent, with `gh`):

- [ ] AC11 On the merge commit: `apply-web-platform-infra.yml` shows `preflight` success and `apply` skipped; the web release and deploy are green; `bastion-boot-rehearsal` on main is PASS, or skipped as the proven duplicate of the PR's green run (`pr_duplicate`).
- [ ] AC12 One comment on #12867: the merge commit and time, that the re-read window starts there, the counting notes (job executions, slices under 1000 runs, build reds apart from M2), and the six image-build reds of
  2026-12-01 listed above, which fall after the ADR's cutoff and before this merge, so in no window. #12867 stays open.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or a placeholder fails deepen-plan Phase 4.6. This one is filled.
- `docker commit` keeps env: never pass `APT_CONFIG` with `-e`.
- `_apt` must read `/recipe/ca.crt`: `umask 077` is in force when the files are written.
- Rows other than M2 and B2 must not get the rule. B1's `root80` probe expects curl rc 28, which the rule would turn into rc 7.
- A merge of 13154 first changes `ROW_CASES`, `STATIC_CASES`, `MIN_CASES` and adds waits to B2. Re-add the counts; do not copy either side's number.

## Review amendments (2026-12-01)

The review panel found no P1. Applied inline: B2 and M2 grade the rule's effect, not its text (`ip route get <archive> ipproto tcp dport 80`
must be refused right after the add on every boot, a HARNESS fault otherwise, and again as a row fact at the end); M2 also requires that no
`[IP: ... 80]` answer appears in its log; `eacces80` anchors host, port and errno with near-miss rows; the decline self-test covers B2, one
probe failing and a capped row; `https-check.sh` checks exact values and names each reason; the image tag covers the check and the build
function; a certificate failure is never an archive decline; M2's render is pinned to the two deleted lines; a failed rule add removes its
container. CTO rulings (decision-challenges row 9): fatal `apt_update` only, a declined B2 stays accepted, the job-timeout assertion, one
sources stanza. The recovery runbook names M2 and build rc 94 as faults the archive cannot cause.

Fix round (security, pattern, test design): `https-check.sh` reads sourcelist, sourceparts and the Allow keys through apt's own
parsers and refuses any Verify or per-host https key, and an offline image row drives it over 22 broken recipes; the build decline
is gated on the archive half of the probe only (the build reads no other host) and never on a TLS fault of the harness
(`build_tls_fault`, with its own offline row); the decline self-test gains a both-probes-healthy case; `eacces80` gains a
multi-segment near miss; the `deleted` predicate gains its own failing inputs; M2 also refuses a `Get:`/`Hit:` http line; the job
budget reads every `timeout-minutes` in the job's block; the tag hashes `lib/apt-bounded.sh`; `BRH_ARCHIVE_PIN` must be IPv4.
Counts: `STATIC_CASES` 87, `MIN_CASES` 143. AC1 re-measured: `PASS (143 assertions, 0 failed)`.

