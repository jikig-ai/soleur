---
title: "feat: build iron-proxy ourselves and move the pin to it"
date: 2026-12-27
slug: feat-iron-proxy-self-build-and-repin
branch: feat-one-shot-14436-iron-proxy-self-build
issue: 14436
type: feature
priority: high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
related_issues: [11637, 13946, 13411, 13322]
---

# feat: build iron-proxy ourselves and move the pin to it

`Ref #14436`, `Ref #11637`, `Ref #13946`. Never `Closes`. The branch has no `spec.md`, so `lane` takes the
fail-closed value `cross-domain`. The brief is `knowledge-base/project/specs/archive/20261227-192300-feat-one-shot-14436-iron-proxy-self-build/brief.md`.

## Enhancement Summary

**Deepened on:** 2026-12-27, after plan review. Two more reads: a security review, and a check of every claim about today's code. The CTO ruled on six security points.

1. Publishing is bound to what the owner read: the run takes the reviewed digest as an input and refuses any other.
2. A re-run skips the owner's click, so the publish and sign jobs check again that the candidate is still the one on main.
3. No upstream code runs in the job that can write to the registry; the built binary is executed only in `rehearse`.
4. `rehearse` runs on pull requests from forks, so it no longer gets a token at all.
5. A new recipe must prove that its commit is on upstream's main branch. `aa1d2c01` is.
6. Corrections: two more tag checks accept `-soleur.N`, the binary's exact path is stated, four stale comments join the file lists, and the file counts are right.

The functional-overlap search and the separate advisor consult were not run.

## Overview

The egress credential injector (ADR-325) is the upstream image `ironsh/iron-proxy:0.56.0`, pinned by digest. It has
two open advisories and 58 fixable findings that gate, and no upstream release passes our scan. We build the image
ourselves from an unmodified upstream commit, publish it privately with our existing mirror workflow, and move the pin.

**The bar can be met.** A build of upstream commit `aa1d2c01` with Go 1.27.5 on a distroless base has 0 findings of any
severity. Three clean builds gave the same image digest, and the premise and session suites gave the same results as
the current pin. This was measured locally; CI has to repeat it.

The work is three pull requests, with one owner-approved run in the middle:

1. **PR 1** adds the recipe, the build and publish path, the owner's approval gate and the watcher changes. The pin does not move.
2. **PR 2** moves the pin. It is opened early as a draft, stacked on PR 1, so that every test runs on our bytes before the owner is asked.
3. **Owner go**, then the run that builds, publishes and signs our image, then a read-only check at least 3 hours later. Only then does PR 2 merge. It is never auto-merged.
4. **PR 3** connects the daily watcher to the alert email, after one scheduled check-in reads ok.

`FLAG_CREDENTIAL_BROKER` stays off in every environment throughout.

## Operator Holds

- `Operator-authorizes:` any run of `iron-proxy-image-mirror.yml` with `mode=mirror`, or any other run that publishes
  our image to GHCR or zot. It needs a typed go in the session **and** the owner's own click on the waiting `approve`
  job. The click is never delegated. PR 2 must not merge, and auto-merge must not be armed on it, before that run and
  the later `verify-candidate` run are green.
- `FLAG_CREDENTIAL_BROKER` stays off in every environment.
- Nothing is posted to the upstream repository until the owner has seen the exact text and the account.
- The v0.56.0 copies at GHCR and zot are not deleted without the owner's go (#13322).

## Answers to the five questions

### 1. Which recipe reaches zero

Grype 0.119.0, database built 2026-12-27T06:18:46Z, whole image, classified as the watcher does. "Gating" is fixable
critical, high or unknown.

| Image | Rows, all severities | Fixable critical | Fixable high | Fixable unknown | Gating rows |
|---|---|---|---|---|---|
| Upstream v0.56.0 (current pin) | 83 | 2 | 55 | 1 | 58: 15 in the binary, 43 in Alpine packages |
| Upstream v0.65.0 (newest release) | 31 | 1 | 21 | 1 | 23: 14 in the binary, 9 in Alpine packages |
| v0.65.0 source, Go 1.27.5, distroless | 12 | 1 | 8 | 1 | 10: all in Go modules (x/net, x/crypto, grpc, gobwas/ws) |
| `alpine:3.24` alone, as published | not recorded | 1 | 33 | 0 | 34 |
| `alpine:3.25` alone, as published | not recorded | 0 | 9 | 0 | 9 |
| **Chosen: `aa1d2c01`, Go 1.27.5, distroless** | **0** | **0** | **0** | **0** | **0** |

No row remains. The scanner did see the image: it named the system `debian 13.8` and listed 6 Debian packages, 89 Go
modules and the Go 1.27.5 standard library.

Why each part is needed:

- **Source.** The v0.65.0 tag itself cannot reach zero, because its Go module versions are the finding. Upstream fixed
  them after the release. `aa1d2c01e931209b533f764acf0dc306b1143f90` (2026-12-18) is three commits after v0.65.0; no
  non-test `.go` file differs from v0.65.0. Upstream main (`423f947`) also scans 0, but fails two of our rows (question 5).
- **Go 1.27.5.** `go.mod` asks for 1.27.3, which has 7 standard-library advisories. `GOTOOLCHAIN=local` with the 1.27.5 image fixes that without editing `go.mod`.
- **Distroless base** (`gcr.io/distroless/static-debian13:nonroot`, by digest). Alpine reaches zero only with
  `apk upgrade`, which is not reproducible. `scratch` names no system, and the watcher rightly fails that.

The build stage stages the binary and upstream's `LICENSE` under `/out`, fixes modes (0755 and 0644) and owner 0:0, and
sets one fixed time on every file and directory as its last step. Without that step two checkouts gave two digests:
BuildKit's `rewrite-timestamp` only lowers newer times.

| Expected value, to be confirmed by CI in PR 1 | |
|---|---|
| index digest | `sha256:cb10f1e952dfcf602a14f051fc3b49506d57eb05ba4395f5956e77851b099eec` |
| linux/amd64 child | `sha256:980ad0991b8204797385e7202e3e698b1155c88aa0056cdafaf0fb267f8639d2` |
| binary sha256 | `bbb2bf42d865da33247276affc28f525f15060d61a1d1f195aa4f27b07257dc1` (52,732,064 bytes) |
| `--version` | `0.65.0-soleur.1` |
| image tag | `v0.65.0-soleur.1` |

A late CVE can still appear before the publishing run. Then the run refuses, and we raise a new recipe. We never waive the gate.

### 2. Reproducible, tied to a commit, signed and verified

- **Tied to a commit.** The build fetches exactly the pinned commit and one recorded tag. The binary records
  `vcs.revision=aa1d2c01...` and `vcs.modified=false`. The tag is needed: without it Go stamps another module version
  and the bytes change. `go mod verify` and the Go checksum database check the modules.
- **Reproducible.** Images are pinned by digest, caches are off, the times are fixed, and provenance and SBOM
  attachments are off (they carry run data). Three clean builds from three checkouts, one of them with umask 077, gave
  one digest. As a control, the same recipe with upstream's Go 1.27.3 and paths reproduced upstream's own published
  v0.65.0 binary byte for byte.
- **Root of trust.** The expected digest and sha256 are committed in the recipe and reviewed in PR 1. Every later step
  compares against them, so a build machine cannot change the image without a failure.
- **Signed.** The existing keyless signature by `iron-proxy-image-mirror.yml` on main. The identity in
  `apps/web-platform/infra/iron-proxy-cosign.env` does not change.

| Part | Today | After |
|---|---|---|
| Mirror workflow | copies Docker Hub to GHCR, signs, copies to zot | `approve`, then `publish-ghcr` (builds, checks, pushes), then `sign-ghcr`, then `mirror-zot`; `verify` still checks the pin, new `verify-candidate` checks the candidate |
| Provenance file | upstream image and `upstream_repo` | our build; `upstream_repo` goes; new rows `candidate` (a tag or `none`) and `upstream_reviewed`; the v0.56.0 record moves under "Previous pin" |
| Pin guard test | pin shape, workflow and engine statements | also recipe rules, the build job's order, no public copy, and pin equals recipe |
| Release-time binary fetch | GHCR by digest, signature, sha256 | the same path with new constants; only the test mode changes, from Docker Hub to a rebuild |
| Dockerfile sha256 check | v0.56.0 binary | new sha256; the check itself is unchanged |
| Daily watcher | compares `mirror_tag` with the newest release and advisories | compares the tag without `-soleur.N` (`v0.65.0`); knows Debian packages; proves daily that the scanner can find something; goes red when an upstream release waits too long for a review |
| Cosign identity | the mirror workflow on main | the same |

### 3. Order of pull requests and runs

See Implementation Phases. Two facts, read live on 2026-12-27:

- **`infra-privileged` still has no reviewers** (#13411 is open). Its only rule is main-only, so today a `mode=mirror`
  dispatch publishes at once. It must stay without reviewers, because unattended applies use it.
- So PR 1 adds a separate environment, `iron-proxy-publish-approval`, with the owner as reviewer.

Releases cannot break in between. PR 1 does not touch the pin, so releases keep fetching v0.56.0. PR 2 merges only after
the new digest is published, signed and verified, and `release-fetch-preflight` has fetched it on PR 2's own head. Until
then PR 2's draft state is the only thing that stops an early merge, so it stays a draft.

### 4. How a new release or a new CVE is noticed and rebuilt

- **A CVE or an upstream advisory:** the daily watcher scans the pinned image and reads upstream's advisories. The
  advisory read must stay, because the scanner's database does not contain upstream's two advisories.
- **A new upstream release:** today this never turns the watcher red; it only changes a word in the log. PR 1 adds a pin row
  `upstream_reviewed`. The check goes red when any stable release newer than both our base and that row is more than 21
  days old. It measures the oldest unreviewed release, because upstream publishes too often for the newest to reach 21 days.
- **A gap today: a red watcher emails nobody.** The monitor is in `local.cron_monitor_alert_unrouted`. PR 3 routes it.
- **Rebuilt** by a runbook, `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`, with no automatic rebuild now.
  It gives the exact commands in order: recipe pull request with `candidate` set, stacked re-pin draft, owner go, `mode=mirror`,
  3 hours, `mode=verify-candidate`, merge, release, watcher. It also covers a refused recipe, a build image that is gone from its
  registry (releases are unaffected; make the next `-soleur.N`), a lost GHCR copy, and who turns the broker flag off.
- **Response times:**

| Situation | Flag off | Flag on |
|---|---|---|
| Fixable critical, or an open upstream advisory | rebuild PR within 14 days | flag off within 24 clock hours of the first red watcher run that shows it, weekends included, unless the new pin is already live or a written CTO ruling inside those 24 hours says the path is unreachable (no ruling means off). The flag stays off until a clean pin is live. New pin: target 2 working days, a deadline if the path was ruled unreachable |
| Fixable high or unknown | rebuild PR within 14 days | new pin live in 7 days |
| New upstream release, no finding | reviewed within 30 days | reviewed within 30 days |

The CTO ruled on these, the CPO's tighter flag-on row included; the owner may change them as a priority.

The runbook also states, for the flag-on row (CTO ruling, 2026-12-27):

- 24 hours is reaction time, not total exposure. The scan is daily and starts hours late (12:09-15:23 UTC in the last nine
  runs), so allow about 2 days from disclosure. A missed check-in alerts only after 22 hours: start the watcher by hand that day.
- Before flag-on (a condition on #13946): critical findings and open advisories get their own routed monitor, because a monitor
  that stays red emails once. A person who can turn the flag off, the owner or a named backup, is reachable at weekends.
- The owner types `yes` in a terminal; the agent prepares the commands and checks the result with `soleur:flag-list`. The commands are
  `flip.sh credential-broker prd off`, plus `prd off --org <orgId>` for each enabled workspace. That the second is needed is
  inferred from the skill text: confirm it with `--dry-run` or by reading the script before the runbook merges.
- If the script exits 4, use the Flagsmith dashboard and record it in the issue. Flag off returns sessions to today's unscoped GitHub token.
 Automation is looked at
again at flag-on or after the third rebuild.

### 5. Behaviour differences from v0.56.0 to the chosen commit

Measured with the real binaries in a container:

| Suite | v0.56.0 | `aa1d2c01` | upstream main `423f947` |
|---|---|---|---|
| Premise probe (31 rows) | 31 pass | 31 pass | 29 pass, 2 fail |
| Session rows (43 rows) | 41 pass, 2 skipped | 41 pass, 2 skipped | not run |
| Session rows with `require_tls: true` rendered on every `secrets` rule (scratch copy) | refuses the key | 41 pass, 2 skipped | not run |

The two skipped rows (`pc-tarball-redirect`, `pc-release-download`) need a GitHub token and must pass in CI. The two
failures on main are `mtls-failure` and `transform-error-status`: a tunnel refused by our hook answers 503 there, not 403.

| Area | Difference | Effect on us |
|---|---|---|
| Hook contract (`transform.proto`) | byte-identical | none |
| Config template | still strict; none of our keys renamed; new optional keys `tenancy`, `ports` and, on each credential rule, `require_tls` | our unchanged template loads. PR 2 sets `require_tls: true` on every `secrets` rule: without it, a matching plain-HTTP request would carry the real token in clear text (upstream README). Our hook already refuses such a request first (`bindHost` in `classify.ts`: no SNI means mismatch), so this is a second layer. v0.56.0 refuses the key, so it can only move with the pin |
| Requests refused before our hook | Host name or port that differs from the tunnel target, bad targets, dot segments now answer 400 | safer; these requests leave no broker audit row, only a warning line from the injector. The full legal re-check before flag-on reads this |
| Tunnel setup | 5-second limit | none seen in the rows |
| Trailers and WebSocket | trailers are forwarded; WebSocket relays only after a real 101 | covered by the session rows |
| Dial address | an address it cannot parse is refused | none |
| `--version` | same format, no `v` | PR 2 compares it with the tag without its `v` |

Not in this commit: upstream #348 (tighter bounds and egress checks) and #333. The source is ruled again before flag-on.

## Research Reconciliation: Brief vs. Measured

| Brief says | Measured | Plan response |
|---|---|---|
| Upstream main has one later commit | 17 commits after v0.65.0 | build the third one, not main |
| Go modules "may also need bumps" | they do: v0.65.0's own modules leave 10 gating rows | use the upstream commit that already bumps them; edit nothing |
| "Mirror" run | we now build and publish | legal condition 4 (gate A-5) reads "build-and-publish run" |
| `infra-privileged` may have reviewers now | it has none | new approval environment in PR 1 |
| Every copy of the image is private (L3) | the measure workflow keeps the injector binary in the Actions cache of a public repository (8 entries) | PR 1 removes those steps; the entries are deleted. Today they hold upstream's own public binary |

## Research Insights

**Premise validation (2026-12-27).** #14436, #11637, #13946, #13411 and #13322 are open. The pin on `origin/main` is
v0.56.0. Upstream is not archived, is Apache-2.0 and has no NOTICE file. Newest Go is 1.27.5. The dependency review of 2026-12-01 names
fork-and-build as mitigation 4, ADR-325 points to that review, and no ADR rejects it. The only open pull request that names #14436 is this branch's own draft, #14790.

**Property list.** P1 the pinned image has no gating finding. P2 its bytes follow from a reviewed commit. P3 nobody
publishes without the owner. P4 releases accept only our signed bytes. P5 no copy is public. P6 releases never see a
missing image. P7 a new CVE or release is noticed and acted on.

**Cut list.** A `--candidate` flag and a candidate test job (the stacked draft of PR 2 tests the same bytes with the final
config). A second CI build in `rehearse` (the recipe value already comes from another machine). An `upstream_version` row (it is the
tag without `-soleur.N`). A mode that restores a lost pin (a runbook covers it). SLSA attestation (P2 is already bought by the reviewed digest, and it would add personal data). A second
workflow (P4 needs one signing identity). Automated rebuild pull requests (P7 is met by the watcher and a runbook). A
patch to upstream source (the chosen commit needs none). A separate ADR (an ADR-325 amendment covers it).

**Learnings applied.**

- `knowledge-base/project/learnings/2026-10-09-a-clean-scan-needs-proof-the-scanner-could-see-the-image.md`: the package listing and the daily known-bad input.
- `knowledge-base/project/learnings/2026-12-27-a-watcher-that-counts-must-show-what-it-read-and-that-it-could-read-it.md`: fail closed on an unknown system or row.
- `knowledge-base/project/learnings/2026-12-01-a-no-reference-guard-must-be-a-closed-allowlist-not-a-root-list.md`: every new file that names iron-proxy joins Guard 3's list.
- `knowledge-base/project/learnings/2026-09-28-a-stale-but-signed-image-is-caught-by-the-version-it-was-built-as.md`: compare `--version` with the recipe and tag.
- `knowledge-base/project/learnings/best-practices/2026-07-09-nonblocking-copy-then-sign-publish-sign-failure-is-not-a-clean-miss.md`: an unsigned index after a failed signing is refused by releases and finished by re-running the job.
- `knowledge-base/project/learnings/2026-06-29-c4-source-edit-requires-regenerate-model-json-orphan-suite.md`: regenerate `model.likec4.json` with the C4 edit.

**Checked in crane v0.20.2's source:** `crane push --index <layout dir>` pushes the layout's own index and prints its
digest. That the registry then answers the same bytes is not tested yet; `rehearse` proves it in PR 1.

## Stack Skills

- soleur:nextjs-react

## Implementation Phases

### Phase 1: PR 1, the build and publish path (the pin does not move)

Write each guard's failing rows first (`cq-write-failing-tests-before`). Stage new files before running the guard test: it uses `git grep`, which does not see untracked files.

1. **Recipe.** `apps/web-platform/infra/iron-proxy-build/v0.65.0-soleur.1.env`, strict `KEY=value`, parsed and never
   sourced: `SOURCE_REPO`, `SOURCE_COMMIT`, `SOURCE_EPOCH`, `BASE_TAG`, `BASE_TAG_COMMIT`, `GO_IMAGE`, `BASE_IMAGE`,
   `BUILDKIT_IMAGE`, `BINARY_SHA256`, `INDEX_DIGEST`. The version string is the file name without `v`. A published recipe is
   never edited; new bytes take the next `-soleur.N`. A candidate that was refused before publishing may be corrected in place.
2. **Pin table.** Two new rows in `iron-proxy-image.provenance.md`: `candidate` = `v0.65.0-soleur.1`, and `upstream_reviewed` = `v0.65.0`.
   Publishing follows the `candidate` row only. Recipes that are neither pin nor candidate stay as history.
3. **Build.** One shared `apps/web-platform/infra/iron-proxy-build/Dockerfile` (static build: `CGO_ENABLED=0`, `GOTOOLCHAIN=local`, `-mod=readonly`, `-trimpath`; the binary
   goes to `/usr/local/bin/iron-proxy`, the exact path the fetch script and the watcher read) and one script,
   `scripts/iron-proxy-build.sh --recipe <tag> --out <new dir>`. The script fetches the commit and the one tag, checks that the
   tag still names the recorded commit, and builds with `--no-cache`, provenance and SBOM off. It always checks the binary sha256.
   Only with a flag that `rehearse` and the test mode pass does it also run `--version`, in a container with no network, no mounts, no capabilities and a non-root user; in
   `publish-ghcr` the binary is never executed, because equal bytes were already run in `rehearse`. The Dockerfile has no `go generate`, `go run`, `go test`, `-toolexec`, secret mount or ssh mount. It checks the index digest when the running BuildKit equals the recipe's;
   otherwise it prints both values. It reads no credential and refuses to run if one is in its environment. The builder comes from
   the pinned `docker/setup-buildx-action` step; the script never creates one, because `ci-buildx-mirror-pin-live.test.sh` refuses that.
4. **Scan gate.** Move the watcher's jq classifier to `scripts/lib/injector-image-cve.jq`, used by the watcher and the
   build. Add `deb` as userland, keep `apk`. Both also require a package listing with the Go modules and at least one system package;
   the build also requires `stdlib` at the recipe's Go version. The Grype version and sha256 in the mirror workflow join the
   existing equality check in `scheduled-egress-injector-watch.test.sh`. This repository is public, so logs carry counts and fixed status words only, never advisory IDs,
   package names or raw reports; to find the cause of a refusal, scan the same recipe locally.
5. **Mirror workflow** (`.github/workflows/iron-proxy-image-mirror.yml`), `mode=mirror`:

   | Job | Permissions | Environment | Does |
   |---|---|---|---|
   | `approve` | `contents: read` | `iron-proxy-publish-approval` | after the owner's click, checks live that the environment has a reviewer and admits only main (copied from `inngest-key-rotate.yml`), that the input `index_digest` equals the recipe's, and the still-candidate check; fails closed. Refuses `candidate` = `none` |
   | `publish-ghcr` | `contents: read`, `packages: write` | none: it runs upstream build code, and `infra-privileged` holds secrets it does not need | still-candidate check, then builds and checks with no login and no token in any step; removes the builder; then, in the first step that gets the token: hashes the layout again, checks the package is absent or private, refuses a tag that already holds another digest, pushes, reads back digest, children and visibility |
   | `sign-ghcr` | `contents: read`, `packages: write`, `id-token: write` | `infra-privileged` | still-candidate check, then today's pinned step list, no build; signs only if GHCR's digest equals the recipe's and every child checks out |
   | `mirror-zot` | as today | `infra-privileged` | as today, for the candidate |

   **Still-candidate check.** One shared engine step reads main again (anonymous `git fetch --depth=1 origin main`) and refuses unless its `candidate` row names this tag and
   its recipe is byte-identical to this run's. "Re-run failed jobs" does not ask for the click again, so `publish-ghcr` and `sign-ghcr` need it too. `mirror-zot` does
   not: it only copies a digest that is already signed. To withdraw a candidate, set the row to `none` or to a newer tag.

   **Input.** `index_digest`, required for `mode=mirror` and passed through `env:`, never as an inline expression; other modes ignore it. It ties the owner's go to the digest the owner read.

   `verify` always checks the **pin**: the release failure message sends people to it after a possible tamper. A new read-only mode
   `verify-candidate` checks the candidate and fails when there is none. The concurrency group gains `inputs.mode`, so a run that waits for a click
   cannot hold up `verify`. `rehearse` (pull requests) takes the candidate, else the pin's recipe, and says so when there is neither (v0.56.0 after a rollback). It does one clean build from a checkout with umask 077 and old file times, runs the
   scan gate, pushes the layout to the throwaway zot, copies it once more, applies the release fetch's index checks to both, and requires cosign to refuse both unsigned copies.
   It keeps `contents: read` only and no step gets a token, because it also runs for pull requests from forks. The package-visibility self-test goes (`VISIBILITY_SELFTEST_PACKAGE`, its engine branch
   and its guard rows); `verify` and `publish-ghcr` still use that function. For a candidate, `rehearse` also checks in a separate bare clone of upstream's main that `SOURCE_COMMIT`
   is reachable and descends from `BASE_TAG_COMMIT`, and fails closed: GitHub can serve a commit that exists only in a fork through the parent's URL. The build's own clone must not get the extra refs, because they can change the version stamp.
6. **Paths.** Both workflows' `pull_request.paths` gain `apps/web-platform/infra/iron-proxy-build/**`,
   `scripts/iron-proxy-build.sh` and `scripts/lib/injector-image-cve.jq`. Without this, a later pull request that only adds a recipe would run no test.
7. **Engine** (`scripts/iron-proxy-image-mirror.sh`): replace `mirror-ghcr` with `publish-ghcr` and `sign-ghcr`, and add `verify-candidate`. One
   pinned block selects pin or candidate and is the only writer of digest, tag and source. Its tag check, and Guard 1's, accept `vX.Y.Z` and `vX.Y.Z-soleur.N`. Move every branch and message that names
   `mirror-ghcr`, the re-read of a late 404 included. The engine still runs no `docker`; build and builder removal live in the script and the workflow.
8. **Approval environment.** `apps/web-platform/infra/iron-proxy-publish-approval-environment.tf` (see Infrastructure).
9. **No public copy.** In `.github/workflows/egress-chain-measure.yml` remove the three `actions/cache` steps and the
   `injector-key` job; each job fetches the pin itself.
10. **Watcher** (`scripts/egress-injector-watch.sh`): accept a `-soleur.N` tag and compare its base with upstream; use the shared
    classifier; scan `scripts/image-cve-scan-fixtures/canary.purl` each day and fail if it finds nothing; add the review check of question 4, which reads
    the release list and fails closed on a full page. Compare its split for v0.56.0 with this plan's table (15 binary, 43 userland) and put the result in the PR body.
11. **Guards** in `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` (see Guard Contract). The existing Guards 2, 2b, 2c and 2d pin today's jobs and
    engine statements, so rewrite them for the new shape: `JOBS`, `JOB_KEYS`, `DONE_SPEC`, the step lists, `PIN_INPUT_LINES`, `TARGET_PIN_LINES`,
    `CRANE_READ_SUBCOMMANDS`, `COPY_CALLS`, and the `mirror-ghcr` rows. `approve` gets its own closed shape. No existing mutant is dropped without a replacement.
    Lists: `PRODUCTION_REFERENCES` gains the recipe, its Dockerfile, the approval `.tf` and `apply-web-platform-infra.yml`; `ALLOWED_FILES` gains the
    build script and `terraform-target-parity.test.ts` (the last two existing files start to match because of the environment's name).
12. **Records.** The ADR-325 amendment and C4 edge; the runbook; in `credential-broker-alerts.md` the `pull` row (v0.56.0 can no longer be
    mirrored again; use the restore steps); the CLO's addenda in the dependency review (AP-012 table, items 2 and 6, licence L3, obligation 7's recovery text,
    obligation 11); the licence line in the `transform.proto` header with `VENDORED_TRANSFORM_PROTO_SHA256` recomputed; a `later_review` pointer in the PR-3b2 attestation.

**What merging PR 1 does by itself:** it starts `apply-web-platform-infra.yml`, which creates the approval environment,
and a normal web-platform release with the unchanged v0.56.0 binary. It publishes no iron-proxy image.

### Phase 2: PR 2 as a stacked draft, then PR 1 merges

1. Before the owner is asked, open PR 2 (Phase 4) as a **draft** on top of PR 1's branch. Its `runner-build`, `premise-probe` and `session-rows` jobs
   must be green, the two real-GitHub rows included. `release-fetch-preflight` is expected to be red until the image is published; nothing else may be.
2. Merge PR 1. Watch the infra apply and the release to green. Read the environment live: one reviewer, main only.
3. Delete the `egress-injector-test-*` Actions cache entries and tell the owner (a report, not a question).

### Phase 3: owner gate and the publishing run

1. Ask the owner. Open with a plain summary: what gets published and where, what could go wrong, how to undo it. Then the recipe digest, links to
   the green `rehearse` and the three green draft jobs, and the exact command:
   `gh workflow run iron-proxy-image-mirror.yml --ref main -f mode=mirror -f index_digest=sha256:cb10f1e952dfcf602a14f051fc3b49506d57eb05ba4395f5956e77851b099eec`.
2. **Stop until the owner types a go.** Then dispatch. The run waits at `approve` until the owner clicks. Record the step, run id and next action on #14436 at each wait.
3. If something fails:

   | Event | Registries then | Next step |
   |---|---|---|
   | The owner rejects, or no click in 48 hours | unchanged | cancel the run; a new dispatch needs a new go |
   | The build differs from the recipe, or the scan refuses | unchanged | do not re-run. Find the cause. Correct the recipe, new go |
   | A network, registry or scanner-database error in `publish-ghcr` | unchanged, or an unsigned tag | re-run the failed job; same commit and recipe, so the same go covers it |
   | `sign-ghcr` fails | GHCR has an unsigned tag; releases refuse it | re-run the failed job |
   | `mirror-zot` fails | GHCR is complete; zot may hold a signature without an image | re-run the failed job |
   | The candidate was withdrawn or changed on main | unchanged, or an unsigned tag | a re-run refuses; a new dispatch needs a new go |
   | A re-run now refuses on a new CVE | an unsigned tag stays | leave it; next `-soleur.N`, new go |

4. At least 3 hours after the run ends, dispatch `mode=verify-candidate` (read-only, no go needed). If it is red: on `stage=bridge`,
   `reason=infra` or `reason=timeout`, dispatch it again; if zot lost the image or signature, re-run `mirror-zot` and wait 3 hours again; on a digest or identity
   mismatch, stop, keep PR 2 a draft and tell the owner.

### Phase 4: PR 2, move the pin

1. Move the digest, both sha256 copies, `mirror_tag` and `MEASURED` (with the run id) together: provenance file,
   `fetch-iron-proxy-binary.sh`, `apps/web-platform/Dockerfile`, guard test. Set `candidate` to `none`. The old rows go under "Previous pin" with other field names, because the parsers need exactly one row per field.
2. Remove `upstream_repo` and every Docker Hub read of iron-proxy. The fetch script's test mode calls `scripts/iron-proxy-build.sh` with the pin's
   recipe and checks the same sha256. `runner-build`, `premise-probe` and `session-rows` each need the pinned buildx step before the fetch, and longer time limits. Release mode does not change.
3. Tie `mirror_tag`, `digest` and `binary_sha256` to the recipe of the same name. Guard 5's two exact file lists gain the recipe; its test-mode rows use a stub build script.
4. Write `require_tls: true` as a literal line on each `secrets` rule in `renderInjectorConfig`, never on `allowlist` or `grpc`, where it is a
   config error, and not as a field of `SecretsPathRule` (`path-rules.json` must stay equal to it). Update the second renderer in `memory-peak-container.mjs`, the rule type in the conformance harness and the exact rules in `egress-chain.test.ts`.
5. Two new rows:
   - `session-rows.ts`: a plain-HTTP request to an inject host inside the tunnel is refused and nothing is dialled. This proves the first layer with the real binary. If it fails, it blocks flag-on.
   - `premise-probe.mjs`, `require-tls-plain-http`: against a local plain-HTTP listener that records headers, the stand-in arrives with the key; the decoy token arrives without it. It goes into `ROWS`, `ORDER` and `PINNED_ROWS`.
6. Records: provenance file; dependency re-review with the licences of the linked modules (upstream embeds a prebuilt `core.wasm`; say so); DPIA memo
   markers; dated addendum to the PR-3e attestation; C4 injector version and Docker Hub element; the comments that name v0.56.0 and Alpine. Note upstream's `http_proxy` key on #13946 as optional hardening.
7. After PR 1 merges, rebase onto main and run everything again.
8. **Merge day.** Run the watcher on PR 2's branch (`gh workflow run scheduled-egress-injector-watch.yml --ref <branch>`, read-only). Merge only at 0 fixable critical, 0 fixable high and 0
   fixable unknown. Otherwise hold and start the next recipe the same day; only the owner may accept less. Then mark PR 2 ready. **The agent merges it, without auto-merge**, when `verify-candidate`,
   `release-fetch-preflight` and every row are green on the final head. The owner's go covers publishing, not judging test results.
9. Watch the release and check the baked binary's sha256 line in its log.

**Rollback** is a pull request that reverts the code and pin files of PR 2 together (v0.56.0 refuses the `require_tls` key), sets `candidate` to `none`, and keeps the
dated legal records with a rollback note. `release-fetch-preflight` must be green on it. The watcher then reads red on v0.56.0, as it does now. It works only while v0.56.0 is still at GHCR. PR 1 is
reverted only after PR 2; that revert keeps the approval environment and the cache removal.

### Phase 5: after PR 2

1. Start the watcher by hand once; expect `status=ok`. Then wait for the first scheduled check-in to read ok.
2. **PR 3:** move `scheduled_egress_injector_watch` from `local.cron_monitor_alert_unrouted` to
   `sentry_alert.cron_monitor_failure.monitor_ids`, regenerate `alert-reference.json`, and replace the "unrouted until its first apply" test in
   `sentry-monitor-iac-parity.test.ts` with one that expects the route; then run `sentry-cron-monitor-routing-parity.test.ts`, which holds `checkRouting`. Merge it only while the newest scheduled
   check-in is ok, because the alert does not fire for a failure that was already open. A red check-in stays the one signal for "did not run", "found something" and "review due"; the runbook says to open the run log first.
3. Draft the upstream pull request (routine Go toolchain and dependency update, no exploit claims) and show the owner
   the exact text and account. Stop there until the owner answers. If a contributor agreement appears, stop too.

**Before any flag-on, tracked on #13946:** PR 3's route is live, the source is ruled again, the full legal re-check is done, B-2 ran on this digest, and the owner decided on deleting the v0.56.0 copies.

### Follow-Through Enrollment

PR 2 adds `scripts/followthroughs/injector-watch-routing-14436.sh` and its own small tracker issue with the `follow-through` label and directive (`secrets=GH_TOKEN`,
`earliest=` the day after PR 2 merges). Exit 0 when the monitor is routed on main; exit 1 when a scheduled check-in was ok but the route is still missing, so the sweeper comments daily that PR 3 is due; exit 2 otherwise. #14436 itself is not closed by it.

## Files to Create

PR 1:

- `apps/web-platform/infra/iron-proxy-build/v0.65.0-soleur.1.env`
- `apps/web-platform/infra/iron-proxy-build/Dockerfile`
- `apps/web-platform/infra/iron-proxy-publish-approval-environment.tf`
- `scripts/iron-proxy-build.sh`
- `scripts/lib/injector-image-cve.jq`
- `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`

PR 2:

- `scripts/followthroughs/injector-watch-routing-14436.sh`

PR 3: none.

## Files to Edit

PR 1:

- `.github/workflows/iron-proxy-image-mirror.yml`
- `.github/workflows/egress-chain-measure.yml`
- `.github/workflows/apply-web-platform-infra.yml` (two `-target=` lines)
- `scripts/iron-proxy-image-mirror.sh`
- `scripts/egress-injector-watch.sh`
- `scripts/pr-fanout-ledger.txt`
- `apps/web-platform/infra/iron-proxy-image.provenance.md` (`candidate` and `upstream_reviewed` rows; the Copies and Signature sections name the new jobs)
- `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts`
- `plugins/soleur/test/scheduled-egress-injector-watch.test.sh`
- `plugins/soleur/test/terraform-target-parity.test.ts` (`REVIEWERS_RATCHET`, both target rows, test-count floor)
- `apps/web-platform/server/egress-adapters/iron-proxy/transform.proto` (header comment)
- `apps/web-platform/test/egress-adapters/iron-proxy/types.test.ts`
- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`
- `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,model.likec4.json}`
- `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md`
- `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`
- `knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md` (the new BuildKit follower)
- `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b2.md` (frontmatter pointer)

PR 2:

- `apps/web-platform/infra/iron-proxy-image.provenance.md`
- `apps/web-platform/infra/fetch-iron-proxy-binary.sh`
- `apps/web-platform/Dockerfile`
- `.github/workflows/egress-chain-measure.yml`
- `.github/workflows/reusable-release.yml` (comment on test mode), `scripts/pr-fanout-ledger.txt` (test mode no longer reads Docker Hub)
- `scripts/iron-proxy-image-mirror.sh` (last `upstream_repo` read)
- `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts`
- `apps/web-platform/test/infra/egress-chain/session-rows.ts`, `apps/web-platform/test/infra/egress-chain/premise-probe.mjs`
- `apps/web-platform/server/egress-chain.ts` (`require_tls`), `apps/web-platform/test/egress-chain.test.ts`,
  `apps/web-platform/test/infra/egress-chain/memory-peak-container.mjs`, `apps/web-platform/test/credential-broker/conformance/harness-iron-proxy.ts`
- `apps/web-platform/infra/egress-forwarder.mjs` and `apps/web-platform/server/egress-adapters/iron-proxy/{connect,proto,types}.ts` plus `transform.proto` (version comments only)
- `apps/web-platform/test/egress-adapters/iron-proxy/types.test.ts`
- `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,model.likec4.json}`
- `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md`
- `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md` (restore path)
- `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`, `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3e.md`

PR 3:

- `apps/web-platform/infra/sentry/cron-monitor-alerts.tf`, `apps/web-platform/infra/sentry/alert-reference.json`,
  `apps/web-platform/infra/sentry/cron-monitors.tf` (comment that calls it unrouted), `apps/web-platform/test/server/inngest/sentry-monitor-iac-parity.test.ts`

## Open Code-Review Overlap

None. Checked 2026-12-27 against all open `code-review` issues for the files above.

## User-Brand Impact

- **If this lands broken, the user experiences:** a web-platform release that stops at "Fetch and verify the egress
  injector binary", so fixes stop reaching `app.soleur.ai`. With the flag on later, agent sessions that cannot reach GitHub.
- **If this leaks, the user's workflow is exposed via:** a tampered injector binary baked into the production image.
  Once the flag is on, that process adds the user's GitHub credential to outgoing requests, so it could steal it. A second
  path is a plain-HTTP request that carries the real token in clear text; our hook refuses it, and PR 2 adds `require_tls` behind it.
- **Brand-survival threshold:** single-user incident
- **Threshold decision (challengeable):** the flag is off, but the binary ships in the production image and is meant to
  handle one user's credential, so one bad build is enough to break trust.

`soleur:engineering:review:user-impact-reviewer` runs at review time on both PR 1 and PR 2.

## Infrastructure (IaC)

### Terraform changes

`apps/web-platform/infra/iron-proxy-publish-approval-environment.tf`, same shape as
`key-rotate-approval-environment.tf`: `github_repository_environment.iron_proxy_publish_approval` (owner as reviewer,
custom branch policy, and `can_admins_bypass = false`, which the six existing environments with reviewers do not set) and `github_repository_environment_deployment_policy.iron_proxy_publish_approval_main`
(`main`, `prevent_destroy`). No secret, no variable, existing GitHub App provider.

### Apply path

The merge of PR 1 applies it, unattended, through `apply-web-platform-infra.yml`; both addresses join its `-target=` list. No
downtime, no host touched.

### Distinctness / drift safeguards

GitHub creates a missing environment without protection when a job names it. Two things prevent a silent open gate: the
`approve` job reads the live rules and fails closed, and `REVIEWERS_RATCHET` fails a change that empties the reviewer list.

### Vendor-tier reality check

`key-rotate-approval` already uses required reviewers on this public repository, so the plan tier allows it.

## Observability

```yaml
liveness_signal:
  what: "Sentry cron monitor scheduled-egress-injector-watch (check-in ok only when scan, release poll, advisory poll, visibility and scanner canary all pass)"
  cadence: "daily, 06:17 UTC"
  alert_target: "Sentry cron_monitor_failure alert email once PR 3 routes it; until then only the red workflow run"
  configured_in: "apps/web-platform/infra/sentry/cron-monitors.tf, apps/web-platform/infra/sentry/cron-monitor-alerts.tf"
error_reporting:
  destination: "GitHub Actions run annotations; the daily check-in goes to Sentry"
  fail_loud: "IRON_PROXY_BUILD_FAIL stage=<stage>, IRON_PROXY_MIRROR_FAIL stage=<stage>, EGRESS_INJECTOR_WATCH status=fail, SOLEUR_IRON_PROXY_FETCH_FAILED stage=<stage>"
failure_modes:
  - mode: "a new fixable CVE or upstream advisory on the pinned image"
    detection: "daily watcher check-in turns error"
    alert_route: "Sentry alert email (PR 3)"
  - mode: "the scanner runs but sees nothing"
    detection: "the canary input finds no match, the system name is unknown, or the package listing lacks Go modules or Debian packages"
    alert_route: "same check-in in the watcher; a refused publish run in the build"
  - mode: "our build no longer gives the reviewed bytes"
    detection: "scripts/iron-proxy-build.sh compares sha256 and index digest"
    alert_route: "red rehearse on the pull request, or a failed publish-ghcr job"
  - mode: "a release cannot fetch or verify the image"
    detection: "SOLEUR_IRON_PROXY_FETCH_FAILED in reusable-release.yml"
    alert_route: "release failure email and Slack message (existing)"
  - mode: "the package turns public"
    detection: "daily visibility check, and before and after each push"
    alert_route: "same check-in; a failed job"
logs:
  where: "GitHub Actions run logs and step summaries; Sentry check-in history"
  retention: "GitHub's log retention for the repository (90 days by default)"
discoverability_test:
  command: curl -fsS -m 10 https://api.github.com/repos/jikig-ai/soleur/actions/workflows/scheduled-egress-injector-watch.yml/runs?per_page=1
  expected_output: "scheduled-egress-injector-watch.yml"
```

## Encryption Posture

No new data store. The image is stored where the current one is (the private GHCR package and zot). New connections are outbound downloads by CI runners.

```yaml
at_rest: []
in_transit:
  - connection: "GitHub-hosted runner -> github.com (source), proxy.golang.org and sum.golang.org (Go modules), mirror.gcr.io and gcr.io (base images)"
    enforced_at: "scripts/iron-proxy-build.sh (https source URL) and apps/web-platform/infra/iron-proxy-build/Dockerfile (GOPROXY, GOSUMDB, FROM lines)"
    tls: "HTTPS with certificate checks; TLS 1.3 where the server offers it, classical 1.2 fallback kept"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: "vendor-blocked"
    pqc_evidence: "the key exchange is chosen by git, Go and BuildKit with third-party servers; the content is public source, so recorded traffic holds no secret"
    does_not_defend: "a compromised upstream commit or module; the pinned commit, go.sum, image digests and the reviewed output digest cover integrity"
    disclosed_as: "not-publicly-claimed"
```

## Architecture Decision (ADR/C4)

### ADR

A dated amendment to ADR-325 in PR 1 (no new ADR): we are the publisher of the injector image; the reviewed recipe
digest is the root of trust; the publishing job is split from the signing job; alternatives rejected: upstream's image,
Alpine with `apk upgrade`, scratch, a second signing workflow, handing the image over as an Actions artifact.

### C4 views

All three model files were read. Checked: the owner as approver (`founder` exists), GitHub, GHCR, zot, Docker Hub, `mirror.gcr.io`, the
injector component, and the upstream source on github.com. Missing: Google's Go module proxy and `gcr.io` as sources of a build input.

- PR 1, `model.c4`: `github -> dockerHub` edge says the copy covers v0.56.0 only; `github -> gcrMirror` adds the Go image; add one
  external system for the Go module proxy and the distroless registry with an edge from `github`; include it in the matching view in `views.c4`.
- PR 2: in `model.c4` the injector component's technology becomes `0.65.0-soleur.1`, and the `dockerHub` element and its edge go; in `views.c4` both `dockerHub` includes go.
- Each time: regenerate `model.likec4.json` and run the C4 count and render suites.

### Sequencing

The amendment is true from the publishing run on; it says "adopting" until PR 2 merges, and PR 2 changes that word.

## Guard Contract

The new guards are named B1 to B5, because `iron-proxy-image-pin.test.ts` already has Guards 1 to 5. They live there unless stated, as pure functions
fed with mutants: `recipeProblems(entries, pinTable, workflowBuildkit)`, `mirrorWorkflowProblems(text)` and `publicCopyProblems(files)`. Each reports a problem on empty input.

### Guard B1 — a recipe is complete and names what it builds

**Property.** The candidate (when not `none`) and, from PR 2 on, the pin each have exactly one well-formed recipe that agrees with the pin table. The one pin allowed without a recipe is v0.56.0, by its literal digest (PR 1, and after a rollback).

**Assembly.** The directory `apps/web-platform/infra/iron-proxy-build/`, read by listing `*.env`; the one parser in `scripts/iron-proxy-build.sh`; the pin
table's `candidate`, `mirror_tag`, `digest` and `binary_sha256`; the BuildKit pin in the mirror workflow.

**Threat model.** Accidental drift. A hostile editor with merge rights could change recipe and guard together; review and the owner's click cover that. Accepted: a wrong but well-formed digest passes here; `rehearse` and `publish-ghcr` refuse it.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | drop a key, add an unknown key, or name an image without a digest | RED |
| 2 | `BASE_TAG` differs from the file name without `-soleur.N` | RED |
| 3 | `candidate` names a missing recipe, is absent, or holds two tags | RED |
| 4 | the candidate is not newer than `mirror_tag`, or names a BuildKit image other than the workflow's | RED |
| 5 | a second history recipe with a broken shape next to a valid one | RED |
| 6 | the directory listing returns nothing (the guard's own dispatch) | RED |
| 7 | the Dockerfile loses `CGO_ENABLED=0`, or gains `go generate`, `go run`, `go test`, `-toolexec`, a secret or ssh mount, or an unpinned `# syntax=` line | RED |
| 8 | (PR 2) pin digest, sha256 or tag differs from its recipe, or its recipe is missing | RED |

Harness: must pass with other valid values, with `candidate` = `none`, and with a history recipe on an older BuildKit. Removing the mutation helper's write turns the suite red.

**Anchor.** The digest is compared outside the commit: by the rebuild in `rehearse` and by the registry read in `sign-ghcr`.

### Guard B2 — no credential near a foreign build, no build near the signing token

**Property.** No job that can mint the signing token runs a build, no step receives a token before the build and checks end, and nothing publishes without `approve`.

**Assembly.** Every job of the mirror workflow, read from parsed YAML: `if`, `permissions`, `needs`, `environment`, and the ordered step list with `env`. This extends the existing Guard 2 tables.

**Threat model.** Accidental drift. Accepted by the CTO (2026-12-27): the job token exists on the runner during the build in `publish-ghcr`, although no build step exposes it. An escape from the build container could use it to write this repository's other GHCR packages, the app image included, whose `:latest` tag feeds the release cache in `reusable-release.yml`. Accepted because the job only compiles a reviewed, pinned commit and never runs it.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | give `publish-ghcr`, or any second job, `id-token: write` | RED |
| 2 | move the login or a token `env` above the build step (reorder), or give `rehearse` any token or `packages` scope | RED |
| 3 | add a build step to `sign-ghcr` | RED |
| 4 | drop `needs` from `publish-ghcr`, `sign-ghcr` or `mirror-zot`, or add `always()`, `!cancelled()` or `failure()` to one's `if` | RED |
| 5 | remove the reviewer, branch or `index_digest` check from `approve`, soften one (`continue-on-error`, a step `if:`, `\|\| true`), or change its environment | RED |
| 6 | remove the scan or the sha256 check, or put either after the push (reorder) | RED |
| 7 | give `publish-ghcr` an environment that holds secrets | RED |
| 8 | drop one new path from either workflow's `pull_request.paths` | RED |
| 9 | remove the still-candidate check from `approve`, `publish-ghcr` or `sign-ghcr`, move it after the build or the signature, or let it ignore the `candidate` row | RED |
| 10 | `publish-ghcr` executes the built binary | RED |
| 11 | remove the upstream-ancestry check from `rehearse`, or run it in the build's own clone | RED |
| 12 | an input with no jobs | RED |

Harness: a longer job time limit and an extra comment must pass.

### Guard B3 — no public copy

**Property.** Neither workflow that builds or fetches the injector for tests stores it where the public can read it.

**Assembly.** The parsed steps, not the text, of every workflow that calls the build script, or the fetch script in test mode, found by search. The existing closed list of files that name the image forces a review of any new one.

**Threat model.** Accidental drift. Accepted: an upload by an unknown tool in a `run:` step is left to review.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | add `actions/cache` or `actions/cache/save` | RED |
| 2 | add `actions/upload-artifact` with the binary's directory | RED |
| 3 | add `actions/setup-go`, or a `type=gha` cache option | RED |
| 4 | a second workflow that calls the build script and caches | RED |
| 5 | a search that matches no file | RED |

Harness: `setup-node`'s npm cache, an upload limited to the results JSON, and today's `reusable-release.yml` must pass.

### Guard B4 — a tag never changes its bytes, and `verify` means the pin

**Property.** Publishing never replaces the digest behind an existing tag, and each mode acts on the image its name says.

**Assembly.** The engine's registry writers: one new push function, `copy()` and `sign()` (existing Guard 2b closes that list), and its one selection block for pin or candidate.

**Threat model.** Accidental drift, for example a corrected recipe under a published tag. Accepted: a hand push with other credentials; releases use digest and signature and refuse it.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | remove the read of the existing tag | RED |
| 2 | treat an unreadable answer as "absent" | RED |
| 3 | move the read after the push (reorder) | RED |
| 4 | add a second push call after the guarded one | RED |
| 5 | `verify` resolves the candidate, or `verify-candidate` the pin | RED |
| 6 | `mirror` or `verify-candidate` with `candidate` = `none` falls back to the pin | RED |

Harness: tag absent and tag with the same digest must both pass.

### Guard B5 — the watcher and the build can see

**Property.** A scan result of zero is accepted only from a scanner proven to find things, on an image it could read.

**Assembly.** The shared classifier `scripts/lib/injector-image-cve.jq` and its two callers; tests in `plugins/soleur/test/scheduled-egress-injector-watch.test.sh`.

**Threat model.** Accidental drift: a new package type, an empty database, an unreadable layer. Accepted: an advisory no database has yet.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | the canary scan returns no match, or is skipped | RED |
| 2 | a finding of an unknown package type | RED |
| 3 | no system name in the report | RED |
| 4 | a listing without Go modules, without system packages, or (build) with another Go version | RED |
| 5 | a caller keeps its own copy of the classifier, or another Grype version | RED |
| 6 | `-soleur.1` compared as part of the version (our build then reads as older than v0.65.0) | RED |
| 7 | two unreviewed releases, the older one 22 days old and the newest 1 day old, reads as fine | RED |
| 8 | a full page of releases is accepted | RED |
| 9 | either caller prints an advisory ID, a package name or a raw report | RED |

Harness: an `apk` image and a `deb` image, both without findings, must pass.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Build it ourselves now." [brief] | Phase 1 items 1 to 7 | mapped |
| 2 | "the whole-image scan reads 0 fixable critical and 0 fixable high; fixable unknown gates too, as the watcher does today" [brief] | question 1; Phase 1 item 4; Phase 4 item 8 | mapped |
| 3 | "Nothing is posted upstream now. Build and prove our own version first, then propose the proven change to the upstream project as a pull request. Show the owner the exact text and the account before opening it." [brief] | Phase 5 item 3; Operator Holds | mapped |
| 4 | "Ask the owner before dispatching. It must finish before the re-pin PR merges" [brief] | Phase 3; Phase 4 item 8 | mapped |
| 5 | "`FLAG_CREDENTIAL_BROKER` stays off in every environment." [brief] | Operator Holds | mapped |
| 6 | "tie `mirror_tag` to `digest`" [brief] | Phase 4 item 3; Guard B1 | mapped |
| 7 | "check that the binary's `--version` equals `mirror_tag`" [brief] | Phase 1 item 3 (version string is the tag without `v`) | mapped |
| 8 | "compare `cve_gating_binary` with a scan of the old pin" [brief] | Phase 1 item 10 | mapped |
| 9 | "extend the watcher's row classifier if the base is not Alpine" [brief] | Phase 1 item 4 | mapped |
| 10 | "run the session rows on the new version, including the path rules from the credential broker reads PR" [brief] | Phase 2 item 1; Phase 4 items 5 and 7 | mapped |
| 11 | "`infra-privileged` had no required reviewers when #13411 was filed: re-check whether a dispatch writes at once." [brief] | question 3; Phase 1 item 8 | mapped |
| 12 | "Re-pin iron-proxy to a release that clears both open GHSAs and every fixable critical and high CVE. Update the provenance file (digest, binary sha256, mirror tag), the Dockerfile sha256 check, and the zot/GHCR mirror." [issue #14436] | Phases 3 and 4 | mapped |
| 13 | "Once one scheduled check-in reads `ok`, move `scheduled_egress_injector_watch` from `local.cron_monitor_alert_unrouted` into `sentry_alert.cron_monitor_failure.monitor_ids`, regenerate `alert-reference.json`, and flip `sentry-monitor-iac-parity.test.ts` to assert routed." [issue #14436] | Phase 5 item 2 | mapped |
| 14 | "Consider posting `ok` whenever the watch job completes, and reporting findings through the watcher's own issue path." [issue #14436] | none | descoped — justification: one red signal already covers "did not run" and "found something", and a second issue path adds a permission the watcher does not have |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Recipe, Dockerfile, build script, mirror workflow and engine changes | asks 1 and 2 | asked |
| Approval environment, its `-target=` lines and ratchet row, `index_digest` input and still-candidate check | asks 4 and 11 | asked |
| Shared classifier, canary and package listing | ask 9 | asked |
| Stacked draft of PR 2 with every row | ask 10 | asked |
| Pin move and its records | ask 12 | asked |
| Removing the Actions cache steps | — | inferred — justification: CLO ruling of 2026-12-27; with our own build the cache would be a public copy, which breaks licence condition L3 |
| `transform.proto` header line and dependency-review addenda | — | inferred — justification: CLO ruling of 2026-12-27; the file is distributed in this public repository without naming its licence text |
| ADR-325 amendment and C4 edits | — | inferred — justification: the repository requires the decision record in the pull request that makes the decision |
| Rebuild runbook and the `upstream_reviewed` check | — | inferred — justification: the planning task asks how a new release or CVE is "noticed and rebuilt from now on"; today a new release never turns the watcher red |
| Follow-through script and tracker | — | inferred — justification: PR 3 waits on a scheduled check-in, and the repository requires such waits to be enrolled in the sweeper |
| `require_tls` on every `secrets` rule, with its row | — | inferred — justification: `cto-pin-hold-ruling.md` section 2 and `clo-pin-hold-ruling.md` section 2 assign the field to this re-pin; without it a plain-HTTP request can carry the token in clear text |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `plugins/soleur`, `.github`, `scripts`, `knowledge-base`
- Planned files: 58 across the three pull requests (PR 1: 26, PR 2: 28, PR 3: 4) | Estimated changed lines: about 2,300
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR 1 (build and publish path, no pin change), PR 2 (pin), PR 3 (alert routing), in that order

## Domain Review

**Domains relevant:** engineering, legal, product

### Engineering

**Status:** reviewed (CTO agent, five ruling rounds, 2026-12-27)
**Assessment:** go. The rulings on source, base, recipe, publish path, order, response times and tests are in `decision-challenges.md`. The largest risk named is a blind scan that reads as clean.

### Legal

**Status:** reviewed (CLO agent, 2026-12-27)
**Assessment:** go with the flag off while every copy stays private. An Actions artifact, cache entry or release asset of the image is a public copy and is forbidden. The attestation re-opens when PR 2 merges; the full re-check comes before flag-on.

### Product

**Status:** reviewed (CPO agent, 2026-12-27). No user interface is touched, so there is no Product/UX gate.
**Assessment:** CPO sign-off: approved with conditions. All seven are in this plan: the clear-text path under User-Brand Impact, the 24-hour flag-off rule, PR 3 before flag-on, the Flagsmith check in AC19, who merges PR 2, the plain summary for the owner, and this section.

**Plan review:** architecture, simplicity, flow and TypeScript reviewers read the first draft. Their findings changed the test order (stacked draft), the meaning of `verify`, the explicit `candidate` row, the rollback, the trigger paths and the list of existing tests that must be rewritten.

## GDPR / Compliance

No schema, auth flow, API route or user data changes, and the flag is off, so nothing new is processed. The CLO agent
ruled on 2026-12-27 on licence, public copies, records and the open conditions; the rulings are in `decision-challenges.md`.
The new image carries no upstream names or email addresses, which the v0.56.0 copies do (#13322). `docs/legal/**` and the notice do not change.

## Acceptance Criteria

### PR 1

- [ ] AC1. `rehearse` on the final head builds with umask 077 and old file times and gives the recipe's index digest and binary sha256; the throwaway zot answers the same digest; the upstream-ancestry check passes. The run link is in the PR body. `egress-chain-measure.yml` is green on the same head.
- [ ] AC2. The scan in `rehearse` reads 0 fixable critical, 0 fixable high and 0 fixable unknown, names the system, and lists Go modules, `stdlib` at Go 1.27.5 and at least one Debian package.
- [ ] AC3. `git grep -nE 'actions/(cache|upload-artifact|setup-go)|type=gha' -- .github/workflows/iron-proxy-image-mirror.yml .github/workflows/egress-chain-measure.yml` finds no step that can hold the image or the binary.
- [ ] AC4. The pin table's `digest`, `mirror_tag` and both binary sha256 copies are unchanged against main.
- [ ] AC5. Every PR 1 mutation row of Guards B1 to B5 was seen RED, then these pass: `iron-proxy-image-pin.test.ts`, `scheduled-egress-injector-watch.test.sh`, `terraform-target-parity.test.ts`, `types.test.ts`, both `ci-buildx-mirror-pin` suites and the C4 suites.
- [ ] AC6. The watcher's `cve_gating_binary` and `cve_gating_userland` for v0.56.0 are compared with 15 and 43 in the PR body, and any difference is explained.
- [ ] AC7. The ADR-325 amendment, C4 edits, rebuild runbook, alert runbook row and dependency-review addenda are in this pull request.

### Before the owner is asked

- [ ] AC8. On PR 2's draft, `runner-build`, `premise-probe` and `session-rows` are green with no skipped row, `pc-tarball-redirect` and `pc-release-download` included; each job is linked.
- [ ] AC9. `gh api repos/jikig-ai/soleur/environments/iron-proxy-publish-approval` shows one reviewer, `can_admins_bypass` false and a main-only policy; PR 1's release and infra apply are green.
- [ ] AC10. No `egress-injector-test-*` cache entry is left, and the owner was told.

### Publishing

- [ ] AC11. The owner typed a go that names the digest, and only then was `mode=mirror` dispatched with that `index_digest`. `publish-ghcr`, `sign-ghcr` and `mirror-zot` are green.
- [ ] AC12. A `mode=verify-candidate` run started at least 3 hours later is green with `targets=2 signed=2`, and both targets show the recipe's index digest.

### PR 2

- [ ] AC13. AC11 and AC12 are true before merge; it was a draft until then, and auto-merge was never armed.
- [ ] AC14. `release-fetch-preflight` and every premise and session row, the two new ones included, are green on the final head after the rebase.
- [ ] AC15. Pin, recipe, fetch script, Dockerfile and `MEASURED` agree, and no tracked production file reads iron-proxy from Docker Hub.
- [ ] AC16. On merge day the watcher on PR 2's branch reads 0 fixable critical, 0 fixable high and 0 fixable unknown.
- [ ] AC17. The CLO's records for the re-pin are in, with the licences of the modules actually linked.

### After PR 2 merges

- [ ] AC18. The web-platform release is green and its log shows the new sha256. A hand-started watcher run reads `status=ok`; the first scheduled check-in reads ok; then PR 3 routes the alert.
- [ ] AC19. `FLAG_CREDENTIAL_BROKER` reads off in dev and prd, and the `credential-broker` flag reads off in Flagsmith, which is the one that decides.

## Test Scenarios

- Given a recipe whose sha256 is wrong by one character, when `scripts/iron-proxy-build.sh` runs, then it exits non-zero with `stage=sha256` and leaves nothing to publish.
- Given a checkout without the base tag, when the script runs, then it stops before the build, because the version stamp would differ.
- Given a token in the environment, when the build script starts, then it refuses.
- Given BuildKit was rotated, when the pin is rebuilt in test mode, then the sha256 check passes and the log prints that the index digest was not compared.
- Given the tag exists at GHCR with another digest, when `publish-ghcr` runs, then it stops before any write.
- Given the publish succeeded and signing failed, when a release-mode fetch reads that digest, then it refuses the unsigned index; when the failed job is re-run, then the signature lands without a second build.
- Given the approval environment has no reviewer, when `approve` runs, then it fails and nothing is published.
- Given an approved run whose `publish-ghcr` failed, when `candidate` is set to `none` on main and the job is re-run, then it refuses before the build.
- Given `index_digest` is empty or differs from the recipe, when `mode=mirror` is dispatched, then `approve` refuses.
- Given a run waits for approval, when `verify` is dispatched, then it runs at once and checks the pin.
- Given `candidate` is `none`, when `mode=mirror` is dispatched, then it fails in `approve`.
- Given the watcher runs on the new pin, when upstream's newest release is v0.65.0, then `upstream_release_status` reads `current` and `ghsa_open_count` reads 0.
- Given PR 2 is reverted after a BuildKit rotation, when the guard test runs, then it passes with `candidate` = `none`.

## Risks and Sharp Edges

- **A blind scan looks like a clean one.** Zero rows is only believed with the listing, the system name and the canary.
- **A wrong expected value is a finding, not a typo.** If CI disagrees with the recipe, find the cause; never paste CI's value over it.
- **PR 2's draft state is the only stop against an early merge.** A merge before the image is published breaks every web-platform release.
- **BuildKit rotation.** The repository rotates one BuildKit pin everywhere, which can change an index digest but not the binary. `publish-ghcr` needs the recipe's
  BuildKit. No rotation merges between the publishing run and PR 2; if one must, the image becomes the next `-soleur.N`.
- **A lost GHCR copy of the pin.** From PR 1 on, no run restores it. The runbook order: GitHub's package restore; `crane copy` of signature and image back from zot, on an owner go; the next `-soleur.N`.
  The first two have not been tried on this package. The engine's advice to delete a public package would delete the v0.56.0 copy too.
- **The base tag could be moved upstream.** The script compares it with the recorded commit and stops.
- **The first-layer refusal of plain HTTP** is tested today only with a constructed message. The new session row tests it with the real binary.
- **The click is a rule, not a wall.** The session works with the owner's own GitHub login and could approve through the API. "Never delegated" is a procedure we follow; no setting enforces it.
- **Can a fork's token read our private packages?** Not checked. GitHub caps fork tokens to read, and the repository asks for approval only from first-time contributors. This predates the plan and covers the whole repository; it needs its own issue.
- **Our base is not a release.** Always write "commit `aa1d2c01`, three commits after v0.65.0".
- **Nothing mechanical blocks a merge with a red advisory suite.** The PR body cites each job (AC1, AC8, AC14).
- **A merge to `apps/web-platform/**` always starts a release.** All three PRs do; watch each one.
- **Do not set `org.opencontainers.image.source` to this repository.** It would link the package to a public repository's page.
- **B-2 must measure the new digest** before flag-on; a version change re-arms it.
- A plan whose `## User-Brand Impact` section is empty or has no threshold fails `deepen-plan` Phase 4.6.

## References

- Rulings: `knowledge-base/project/specs/archive/20261227-192300-feat-one-shot-14436-iron-proxy-self-build/decision-challenges.md`
- `apps/web-platform/infra/iron-proxy-image.provenance.md`, `scripts/iron-proxy-image-mirror.sh`, `.github/workflows/inngest-key-rotate.yml` (approval precedent)
- `knowledge-base/project/specs/archive/20261227-030333-feat-one-shot-11637-pr3e-broker-read-surface/rulings/clo-pin-hold-ruling.md`, section 3
- Upstream: `github.com/paradigmxyz/iron-proxy`, commit `aa1d2c01`; crane v0.20.2 `cmd/crane/cmd/push.go`
