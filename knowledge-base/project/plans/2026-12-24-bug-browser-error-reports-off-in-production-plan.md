---
title: "fix: start the browser Sentry SDK from instrumentation-client.ts, and fail the image build when it is missing"
type: fix
lane: cross-domain
date: 2026-12-24
slug: bug-browser-error-reports-off-in-production
branch: feat-one-shot-14616-browser-sentry-start
issue: 14616
pr: 14646
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# fix: start the browser Sentry SDK again, and keep it from going silent

## Overview

The web app starts its browser Sentry SDK in `apps/web-platform/sentry.client.config.ts`. Next 16 builds with Turbopack, and Turbopack does not load that file. No browser error has been reported from production since Next 16 landed on 2026-09-03.

This plan does five things in one PR:

1. It moves the start to `apps/web-platform/instrumentation-client.ts`, which Next loads on every page.
2. It fails the image build when the built bundle does not contain the start.
3. It widens the scrubbing, because the old scrub left identifiers, tokens and labels in the payload.
4. It turns browser performance tracing, session pings and locale data **off** for visitors. The CLO did not clear them.
5. It corrects the privacy texts and the Article 30 register in the same merge.

**Stop before merge: not needed.** The design adds no migration, no new secret, no change under `apps/web-platform/infra/`, and no change to live approval behaviour. Section "Stop before merge" lists what would change that answer.

This run has no `spec.md`, so `lane:` defaults to `cross-domain` (fail-closed).

## Research Insights

### Premise validation

| Claim | Check | Result |
|---|---|---|
| #14616 is open and unfixed | `gh issue view`, and a read of the live sign-in page on 2026-12-24 | Holds. 13 scripts, 849 kB; none contains `soleur.perf-probe`, `<jwt-redacted>` or `ingest` |
| Turbopack skips the file | `@sentry/nextjs` 10.77.1 `webpack.js` says so; `next/dist/client/app-next-turbopack.js` requires `instrumentation-client` synchronously | Holds |
| The DSN is already a release build argument | `reusable-release.yml` passes `NEXT_PUBLIC_SENTRY_DSN`; the repo secret exists (name only) | Holds. No new secret |
| The release tag reaches the browser | The Dockerfile declares `BUILD_VERSION` and `BUILD_SHA` only in the runner stage | **False.** The builder bakes `dev`, so browser events would carry no release |
| "Browser reports never ran in production" | `package.json` history: Next 15 (webpack) until `2d5d19088f`, 2026-09-03 | **Too broad.** Reports probably ran from about 2026-03-28 to 2026-09-03 |
| No rule mails on an untagged browser error | `infra/sentry/README.md`, `model.c4` edge `sentry -> founder` | **False.** The vendor default rule (workflow 566201, #7142) mails on each new high-priority issue |
| Other cited issues | #9601, #14596, #9178, #7142, #14417 are open | Holds. #14596 stays open |

### Findings that shape the design

- `rootMainFiles` in `.next/build-manifest.json` lists the scripts every App Router page loads. The start module lands there.
- `tracesSampleRate: 0` does not turn tracing off. The integration still patches `fetch` and adds trace headers, and `hasSpansEnabled()` treats `0` as enabled. Only leaving the integration out and the rate undefined turns it off.
- `@sentry/nextjs` adds the tracing integration by itself, so leaving ours out is not enough. It has to be filtered from the defaults.
- `captureRouterTransitionStart` does nothing when the tracing integration is absent, so the export is safe for visitors.
- **A scrub hook that throws leaks.** In `@sentry/core` `client.js` `_processEvent`, an error thrown by `beforeSend` is reported as an internal event, and internal events skip `beforeSend`. That event carries the raw page address and Referer. Every hook must therefore catch its own errors and drop the event.
- Click breadcrumbs copy `aria-label`, `title`, `name` and `alt`. Our labels hold file names, company names and member emails.
- In a solo workspace the workspace id is the owner's account id, so raw UUIDs in paths identify a person.
- `lib/upload-attachments.ts` and `lib/upload-with-progress.ts` put the user's file name in `extra`.
- Session envelopes and transactions do not pass through `beforeSend`.
- Sentry Team includes 50,000 errors and 5 million spans a month; overage draws on the shared pay-as-you-go cap, first come, first served (docs.sentry.io/pricing, read 2026-12-24). That cap also funds the cron monitors (`knowledge-base/operations/expenses.md`).

### Learnings applied

- `2026-05-07-post-build-token-gates-false-positive-on-worktree-paths.md`: do not assert on a token that can appear in a path.
- `2026-04-29-webpack-chunk-relocation-invalidates-bundle-content-canary.md`: find chunks from the manifest or the page, never by a fixed name.
- `2026-09-13-the-gate-built-to-catch-docker-only-failures-never-ran-in-docker.md`: the check runs inside the Docker build.
- `2026-08-10-a-guard-that-cannot-be-driven-red-is-vacuous-four-rounds-four-instances.md`: the check gets one real red CI run.
- `2026-05-05-weakset-shared-dag-over-skip-recursive-scrubber.md`: scrub copies; never return an unscrubbed shared object.
- `2026-03-20-eleventy-mirror-dual-date-locations.md`: a legal mirror carries its date twice.

Registry overlap check: nothing replaces a small in-repo check.

### Property List

| # | Property |
|---|---|
| P1 | A browser failure in production reaches Sentry, tagged with the deployed release |
| P2 | An image without a working start cannot be released |
| P3 | No report carries a query string, token, UUID in an address, document name, click label, console text or account identifier |
| P4 | A visitor's browser sends Sentry nothing unless something failed |
| P5 | One broken page cannot flood the mailbox or the quota |
| P6 | The published privacy texts describe what runs |

### Cut List

- Edits to `infra/sentry/**` (stale comment, new filters): no property needs them, and any edit there triggers a merge apply.
- A separate helper module for the scrub functions: the tests already import them from the start module.
- `denyUrls` and `allowUrls`: they would also drop our own handled reports, and the SDK rewrites our frames to `app://`.
- A new release job for verification: the postmerge agent and the existing sweeper cover it.
- A new ADR: ADR-259 owns this decision.

## Research Reconciliation

| Brief says | Reality | Plan response |
|---|---|---|
| Keep the scrubbing | The scrub leaves UUIDs, share tokens, document names, labels and console text | Widen it (Phase 3) |
| Review the 10 percent tracing sample | Tracing at any rate is not cleared under ePrivacy Art. 5(3) without consent | Tracing off for visitors; on only for our own probe |
| Review three alert rules | A fourth, unmanaged vendor rule is the real mail source | Cap and narrow filter in the client; no Sentry change |
| About 60 lines, 4 files | Legal texts, a release tag fix and a reference sweep belong to the same merge | About 50 files, most of them one-line or text changes |

## Rulings

| Question | Ruling |
|---|---|
| (a) CI bundle check | A script in the Dockerfile builder stage, after `npm run build`. It reads the root chunks, requires the start literals and the DSN host in one chunk, and has no skip switch. CI passes a synthetic DSN. Proof that it can fail: a fixture suite, and one real red CI run made by committing the check before the move |
| (b) Alerts, tracing, quota | `auth_per_user_loop` counts distinct users and browser events carry none. `auth_signout_burst` and `approval-decide-failed` start to work as designed. The vendor rule will mail on first-seen issues; per-page caps and one extension filter bound it. Tracing volume from visitors is zero. Errors fit in the plan |
| (c) CLO finding | **Proceed with conditions C1 to C7.** The published text is not true today and is corrected in this PR. Exact wording: `knowledge-base/project/specs/feat-one-shot-14616-browser-sentry-start/legal-texts.md` |
| (d) Production verification | No operator credential. The postmerge agent reads the live sign-in page's scripts, then loads the page once with the probe marker and checks that Sentry accepts the envelope. The scheduled sweeper reads the stored transaction with its own CI token |

All rulings with their owners are in `decision-challenges.md` in the same spec folder.

## CLO conditions

| # | Condition | Where |
|---|---|---|
| C1 | No tracing and no trace headers for visitors | Filter `BrowserTracing` out of the defaults unless the probe marker is set |
| C2 | No session pings | Filter `BrowserSession` out |
| C3 | No locale or timezone | Filter `CultureContext` out |
| C4 | Clean every address, wherever it appears | Shared string scrub |
| C5 | No console breadcrumbs; clicks keep only the element type | `beforeBreadcrumb` |
| C6 | `conversationId` and the `approval_id` tag may stay; other strings are scrubbed; file-name keys are removed at any depth | Final event scrub |
| C7 | A test on the final payload proves C1 to C6, and the texts ship in the same PR | Phases 2 and 6 |

One more condition: neither the probe value nor anything derived from it may be put on a visitor's event.

## Files to Create

- `apps/web-platform/instrumentation-client.ts` (by `git mv` from `sentry.client.config.ts`; no file stays at the old path)
- `apps/web-platform/scripts/assert-browser-sentry-start.sh`
- `apps/web-platform/scripts/assert-browser-sentry-start.test.sh`
- `apps/web-platform/test/instrumentation-client-envelope.test.ts`
- `scripts/followthroughs/browser-sentry-start-14616.sh`
- `scripts/followthroughs/browser-sentry-start-14616.test.sh`
- `knowledge-base/legal/legitimate-interest-assessments/2026-12-24-browser-error-reporting-lia.md`
- `knowledge-base/legal/audits/2026-12-counsel-review-14616.md`

## Files to Edit

**Build and CI**

- `apps/web-platform/Dockerfile`: builder-stage `ARG BUILD_VERSION=dev` and `ARG BUILD_SHA=dev` just above `RUN npm run build`; `RUN bash scripts/assert-browser-sentry-start.sh` after it
- `apps/web-platform/.dockerignore`: re-include the new script
- `.github/workflows/ci.yml` (`web-platform-build`) and `.github/workflows/egress-chain-measure.yml`: synthetic DSN, version and SHA build arguments
- `.github/workflows/sentry-audit-gate.yml`: add the new path to the filter, or the move drops it from that gate
- `apps/web-platform/test/provider-skills-sandbox.test.ts`: it takes the first `ARG BUILD_SHA` in the Dockerfile; scope it to the runner stage. Check the same assumption in `apps/web-platform/test/dockerfile-kb-semantic-weights.test.ts` and `scripts/probe-kb-semantic-stage3.sh`

**Client**

- `apps/web-platform/lib/sentry-url-sanitize.ts`: `/api/kb/share/` in the shared token prefixes; a browser-only document prefix list; the shared string scrub
- `apps/web-platform/public/sw.js`: `CACHE_NAME` to v11
- `apps/web-platform/next.config.ts`, `apps/web-platform/lib/client-observability.ts`, `apps/web-platform/server/sentry-scrub.ts`, `apps/web-platform/scripts/live-verify/perf-probe.ts`: comments that name the old file

**Tests**

- `apps/web-platform/test/sentry-client-webvitals.test.ts`, `apps/web-platform/test/sentry-client-jwt-scrub.test.ts`, `apps/web-platform/test/sentry-client-strip-user-context.test.ts`
- `apps/web-platform/test/pwa/sw-source.test.ts`, `apps/web-platform/test/pwa/sw-reset.test.tsx`
- `apps/web-platform/test/approval/source-scan.ts` (`PRODUCTION_FILES`), `apps/web-platform/test/approval/render-sink-scan.test.ts` (comment)

**Follow-through**

- `scripts/followthroughs/cwv-field-rum-9178.sh` and `scripts/followthroughs/cwv-field-rum-9178.test.sh`: a `browser-start-14616` profile; correct the "0.1 rate" text
- `scripts/test-all.sh`: register the new suite, as its two siblings are
- `scripts/sentry-events-dataset-pins.test.sh`: only if the profile changes a pinned line

**Reference sweep**

- `.github/scripts/check-client-pii-sentry.sh`, `.github/PULL_REQUEST_TEMPLATE.md`
- `plugins/soleur/skills/preflight/SKILL.md` (Check 8 text **and** its path regex; a missed regex silently disables that gate)
- `plugins/soleur/skills/plan/references/webapp-cwv-observability.md` (file name, the consent caveat, the Turbopack note)
- `plugins/soleur/agents/engineering/review/observability-coverage-reviewer.md`

**Architecture and legal**

- `knowledge-base/engineering/architecture/decisions/ADR-259-field-rum-cwv-via-sentry-webvitals.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4` and `knowledge-base/engineering/architecture/diagrams/model.likec4.json`
- `docs/legal/privacy-policy.md`, `docs/legal/gdpr-policy.md`, `docs/legal/data-protection-disclosure.md`, `docs/legal/cookie-policy.md`, and the four mirrors in `plugins/soleur/docs/pages/legal/`
- `apps/web-platform/lib/legal/legal-doc-shas.ts`
- `knowledge-base/legal/article-30-register.md` (PA8), `knowledge-base/legal/compliance-posture.md`

**Left alone on purpose:** `components/auth/oauth-buttons.tsx` and `lib/auth/useOtpFlow.ts` each name the old file in one comment. They are sign-in files, and a comment is not worth touching them; the next real change there fixes it. Old plans, learnings and records keep the old name.

## Implementation Phases

### Phase 0: Preconditions

0.1 Re-read the live sign-in page as in "Premise validation". If the start is already there, stop and report.

0.2 Confirm that a vitest file with the happy-dom environment can import the real browser build of `@sentry/nextjs`. The package's `exports` map hides it under Node, so use a vitest alias or a direct path to `build/esm/index.client.js`. If `next/router` imports block it, build the client from `@sentry/browser` with the options object the module passes to `init`, and say so in the test header.

0.3 Check that `tsc` accepts `Sentry.captureRouterTransitionStart` from the package's types.

### Phase 1: The bundle check, red first

1.1 Write `assert-browser-sentry-start.sh` and its fixture suite (Guard 1).

1.2 Wire it into the Dockerfile, `.dockerignore`, `ci.yml` and `egress-chain-measure.yml`. The synthetic DSN is an obvious placeholder: an all-zero key at `o0.ingest.de.sentry.io`, project `0`.

1.3 Add the two build arguments to the builder stage and fix the test that reads the first `ARG BUILD_SHA`.

1.4 Commit and push **this step alone**. `web-platform-build` must go red on the new check with its "start missing" message. Put that run's link in the PR body. This is the proof that the check catches the real defect.

### Phase 2: Payload tests, red

Write `instrumentation-client-envelope.test.ts` (Guard 2) and adjust the three existing client tests. They fail until Phase 3.

### Phase 3: The start

3.1 `git mv` the file. Export `onRouterTransitionStart = Sentry.captureRouterTransitionStart`. Existing tests mock `@sentry/nextjs` with an explicit factory, so add that name to the factories.

3.2 Read the probe marker once at load, inside `try/catch`; any error means not armed.

3.3 Options for `Sentry.init`:

| Option | Value |
|---|---|
| `enabled` | only when `NODE_ENV` is `production` |
| `integrations` | function form: drop `BrowserSession` and `CultureContext` always, `BrowserTracing` unless armed. Delete our explicit tracing call |
| `tracesSampleRate` | `1` when armed, otherwise `undefined`. Delete `tracesSampler` |
| `initialScope` | tag `perf_probe: "1"`, only when armed |
| `dataCollection`, `sendDefaultPii` | stay unset |

3.4 Wrap the `init` call in `try/catch` with one `console.error`. The module runs before every page hydrates, so a throw here could break the whole app.

3.5 The string scrub, applied to every string in the final event except `tags`, `debug_meta` and the `conversationId` key:

- redact JWTs and emails, as today
- cut `?` or `#` and what follows from any absolute or relative address
- reduce token paths and document paths
- replace dashed UUIDs with `<uuid>`

Do not parse with `new URL()`: the SDK rewrites frames to `app://`, whose origin is `"null"`.

3.6 Remove the keys `filename`, `fileName` and `file_name`, in any letter case and at any depth, from `extra`, `contexts` and breadcrumb data. Stack frames have a field with the same name; they are not in that scope and must keep it.

3.7 Breadcrumbs: drop `console`. For `ui.*`, set the message to the target's lower-case tag name, or `element`, and delete the component name. Scrub a copy, never the caller's object.

3.8 Every hook catches its own errors and returns `null`. For `beforeSendSpan`, which may not return `null`, return the span with its description and data emptied.

3.9 In `beforeSend`, in this order: drop an unhandled error whose first stack address uses a browser-extension scheme, read from the original error; scrub; apply the cap. The cap is 5 events per key and 50 per page load. The key is feature, op, and message or exception value **after** scrubbing. Tag the last allowed event `client_cap=reached`.

3.10 Run the three client suites, the envelope suite and `tsc`. Push; `web-platform-build` goes green.

### Phase 4: Rename sweep and service worker

4.1 Bump `CACHE_NAME` to v11 with its two tests.

4.2 Apply the reference sweep. Then `git grep -n 'sentry\.client\.config'` over tracked files outside `knowledge-base/` must return only the two sign-in comments.

### Phase 5: Stored-data proof

5.1 Add the `browser-start-14616` profile: `/login` pageloads, scrub proof on, pass on one or more rows, no vitals needed, its own messages.

5.2 Add the thin wrapper and its suite. The sweeper does not forward environment variables, so the wrapper sets the profile.

### Phase 6: Legal texts, register, ADR, model

6.1 Copy the wording from `legal-texts.md`, word for word, into the four documents, the four mirrors (with their own link form) and PA8. Update every "Last Updated" line, the four pins, and the old file name in PA8.

6.2 Write the assessment (LIA) and the compliance-posture entry.

6.3 Amend ADR-259 and the C4 edge (see below). Re-render the model with `plugins/soleur/scripts/render-c4-model.sh`.

6.4 Ask `soleur:legal:clo` to attest the final diff. The record goes to `2026-12-counsel-review-14616.md` and answers trigger 4 and note N2 of `2026-12-counsel-review-14596.md`. **The PR does not merge without this record.**

### Phase 7: PR

7.1 The PR body holds: the red and green run links; gzipped size of the root chunks before and after (report it before merge if the growth passes 100 kB; there is no size gate); the CLO's legal-tier line; a plain sentence that approval failures seen by the browser will now be mailed and that approving itself is unchanged; one release-note line for users.

7.2 Use `Ref #14616` and `Ref #9601`, not `Closes`. The sweeper closes #14616 when stored data is seen.

7.3 Before merge, take #9178 off the sweeper: remove its label and its directive, and comment why. Otherwise our own probe on `/dashboard` would make it report that field data from users is landing. Comment on #14417 that the same block applies.

### Phase 8: After the deploy (postmerge agent)

8.1 `bash apps/web-platform/scripts/assert-browser-sentry-start.sh --url https://app.soleur.ai` prints `started`.

8.2 Open `/login` once in a headless browser with the marker set before navigation. Check that one envelope goes to the ingest host and is answered with 200, that its `release` is the deployed one, and that it holds no raw address query. Do not print the DSN.

8.3 Open `/login` once without the marker. Check that no request goes to the ingest host.

8.4 Enrol #14616 on the sweeper: the label and a directive whose `earliest` is the deploy time. Record on the issue what this proves (start, DSN, transport, storage) and what it does not (a stored error event). Do not send a real test error: it would mail the team.

8.5 Comment on #14596 that browser reports are live. Change nothing else there.

**Rollback:** revert the PR. The texts revert with it.

## Guard Contract

Threat model for both guards: accidental drift, such as a framework upgrade, a rename or a lost build argument. Deliberate evasion by someone who can edit the guard is out of scope.

### Guard 1 — bundle start check

**Property.** No web-platform image can be built unless the scripts every page loads contain the browser SDK start, configured with the DSN and release of that build.

**Assembly.** Every image comes from the one Dockerfile builder stage, so the check sits there, directly after `npm run build`. It reads `rootMainFiles` from `.next/build-manifest.json`, the list Next itself uses for every App Router page, and opens each file named there. One and the same chunk must contain `soleur.perf-probe`, `<jwt-redacted>` and the ingest host taken from the DSN build argument. When `BUILD_SHA` is not `dev`, that chunk must contain it too. A missing manifest, an empty list, a missing chunk, or an empty or malformed DSN fails the build. The messages name the missing part and never print the DSN.

The `--url` mode finds the scripts from the page's own `<script src>` tags. It has no DSN, so it matches the shape of a Sentry ingest host. It reports a state: `started` or `not-started`, exit 0; exit 2 and no state when it cannot measure.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move the start back to `sentry.client.config.ts` (the real defect; also the red CI run) | RED |
| 2 | Build with an empty DSN argument | RED |
| 3 | Build with a malformed DSN | RED |
| 4 | `rootMainFiles` empty or absent, so zero chunks are checked | RED |
| 5 | A chunk named in the manifest is missing on disk | RED |
| 6 | The literals sit only in a chunk outside `rootMainFiles` | RED |
| 7 | The literals are spread over two root chunks | RED |
| 8 | First root chunk is complete but its DSN host is another host | RED |
| 9 | `BUILD_SHA` is set but absent from the chunk | RED |
| 10 | Delete the check's `RUN` line from the Dockerfile, or move it out of the builder stage | RED in the fixture suite |
| 11 | `--url` on a page with no script tags or a failed fetch | exit 2, no state printed |

### Guard 2 — payload contract

**Property.** Nothing that leaves a visitor's browser for Sentry carries the data C1 to C6 forbid, and nothing leaves unless something failed.

**Assembly.** Every envelope type goes through the SDK transport, so the test replaces the transport and inspects whole serialized envelopes. It does not test hooks one by one. It loads the module twice, unarmed and armed, with the real browser build of the SDK. It plants one distinct canary for each forbidden kind (JWT, email, query value, hash value, invite token, share token, UUID in a path, document name, click label, console text, file name in `extra`, account id) in every place an event can hold a string, then searches the serialized envelope. The only permitted places for a UUID are the `conversationId` key and the `approval_id` tag.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove any one of the three integration filters | RED |
| 2 | Replace the undefined trace rate with `0` and keep the tracing integration | RED: a same-origin `fetch` carries `sentry-trace` or `baggage` |
| 3 | Remove `beforeBreadcrumb` | RED |
| 4 | Skip one string location in the scrub (Referer, frame file name, `contexts`, nested `extra`) | RED |
| 5 | Make the scrub throw on an odd value | RED if any envelope leaves |
| 6 | Scrub only the first breadcrumb or the first exception value | RED |
| 7 | Put the probe tag on an unarmed event | RED |
| 8 | Make the fake transport record nothing | RED: the suite first asserts that the unarmed error envelope arrived with its message and frames intact |
| 9 | Drop the cap, or key it before scrubbing | RED: the 6th equal report leaves, or two that differ only by UUID count apart |

## User-Brand Impact

- **If this lands broken, the user experiences:** every page of app.soleur.ai failing to hydrate, because the start module runs before React on each page. The `try/catch`, the build and the post-deploy page load cover this. In the milder case nothing visible changes and browser failures stay unreported.
- **If this leaks, the user's data is exposed via:** a Sentry event that holds an invitation or share token, a document name, a member's email or the account id. Sentry staff access aside, our own team would see it in a shared project and it would stay for 90 days.
- **Brand-survival threshold:** single-user incident

`soleur:engineering:review:user-impact-reviewer` runs at review time.

## Observability

```yaml
liveness_signal:
  what: the start markers in the scripts of the live sign-in page, then one stored /login pageload read by the follow-through sweeper
  cadence: once per release build (build check), once after this deploy (page read), daily until the sweeper passes
  alert_target: a failed release run for the build check; a comment on the tracking issue for the sweeper
  configured_in: apps/web-platform/Dockerfile and scripts/followthroughs/browser-sentry-start-14616.sh
error_reporting:
  destination: the existing web-platform Sentry project, through NEXT_PUBLIC_SENTRY_DSN
  fail_loud: the image build stops with a "browser Sentry start missing" error and names the missing part
failure_modes:
  - mode: the start is missing from the bundle, for example after a framework upgrade
    detection: assert-browser-sentry-start.sh in the Docker builder stage
    alert_route: red web-platform-build check on the PR, or a failed release run
  - mode: the DSN build argument is lost
    detection: the same check, which refuses an empty DSN
    alert_route: failed release run; production keeps its current version
  - mode: init throws in some browser
    detection: console.error in that browser only; the page keeps working. Sentry stays dark there, and this is an accepted gap
    alert_route: none
  - mode: a page loops on one error
    detection: the last allowed event carries client_cap=reached
    alert_route: the vendor default rule, once per new issue
logs:
  where: Sentry project events; build logs in GitHub Actions
  retention: 90 days for both
discoverability_test:
  command: bash apps/web-platform/scripts/assert-browser-sentry-start.sh --url https://app.soleur.ai
  expected_output: "started or not-started"
```

Before the deploy the probe prints `not-started`, which is the truth. Phase 8.1 requires `started`. Measured by hand on 2026-12-24: 13 scripts, under two seconds.

Affected layers: browser to Sentry (this change), build log. No runbook step needs a host login.

## Architecture Decision (ADR/C4)

**Amend ADR-259**, no new ADR. The amendment says:

- The 10 percent visitor sample is withheld under ePrivacy Art. 5(3). Only our probe is traced. `accepted` needs consent or a CLO-cleared design. Status stays `adopting`.
- "Unchanged in kind" and "aggregate-grade telemetry" are wrong and are replaced: a trace is a record of one ordinary visit.
- The start lives in `instrumentation-client.ts`, and why.
- The build check, the release tag, no sessions, the wider scrub and the caps.

**C4.** `model.c4`, `views.c4` and `spec.c4` were checked. Actors for signed-in and anonymous visitors exist, `sentry` exists, and the edge `webapp -> sentry` exists. Its text changes: the new file name, ADR-259 instead of the wrong "ADR-260", tracing for the probe only. No new element or edge. Run `plugins/soleur/test/c4-count-parity.test.sh` after the edit.

No new data store and no new network edge: the browser-to-Sentry edge is already modelled, and `lib/csp.ts` already allows both ingest hosts over HTTPS.

## Stop before merge

**None applies.** Checked against the operator's list:

| Stop | Applies? |
|---|---|
| Migration | No |
| New secret or build secret | No. The DSN is already a release build argument; CI uses a placeholder |
| Merge-triggered Sentry or Terraform apply | No. No file under `apps/web-platform/infra/` changes |
| Change to live approval behaviour | No. Only failure reports start to arrive |
| Production apply, dispatch, flag flip | None is part of this plan |

**It becomes a stop if** the diff gains a file under `apps/web-platform/infra/`, a new secret name, or a `TC_VERSION` bump. A bump would send every user to the accept-terms page. Merging still needs the CLO record of step 6.4; that is an agent gate, not an operator stop.

## Open Code-Review Overlap

3 open scope-outs touch these files:

- #3829 (a new kind of Sentry monitor must come with a scrub change): **acknowledge.** This PR adds no monitor type; Guard 2 covers the browser half of the concern.
- #11825 (harden `extractTfMonitorNames`): **acknowledge.** It concerns `issue-alerts.tf`, which this PR does not touch.
- #13887 (merge the import-graph walkers in `source-scan.ts`): **acknowledge.** This PR changes one file name there.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Move the start of the SDK to `instrumentation-client.ts`, keep the scrubbing, export `onRouterTransitionStart`." | Phase 3 | mapped |
| 2 | "Add a CI check that the built bundle contains the start code, so this cannot go silent again." | Phase 1, Guard 1 | mapped |
| 3 | "Before it is switched on, review the rules that would begin to match browser events (`auth_per_user_loop`, `auth_signout_burst`, `approval-decide-failed`), the 10 percent tracing sample and the quota." | Rulings (b), steps 3.3 and 3.9 | mapped |
| 4 | "Have the CLO agent check the privacy texts, because telemetry starts for every user at once." | Rulings (c), Phase 6 | mapped |
| 5 | "what production verification after deploy looks like without operator credentials" [brief] | Phases 5 and 8 | mapped |
| 6 | "The plan must also say whether the chosen design needs a stop before merge" [brief] | Stop before merge | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| New start file, client tests | "Move the start of the SDK to `instrumentation-client.ts`" | asked |
| Check script, fixture suite, Dockerfile, `.dockerignore`, two workflows | "Add a CI check that the built bundle contains the start code" | asked |
| Legal texts, mirrors, pins, PA8, LIA, audit record, posture entry | "Have the CLO agent check the privacy texts" | asked |
| Tracing off for visitors, caps, extension filter | "the 10 percent tracing sample and the quota" | asked |
| Follow-through profile and wrapper | "what production verification after deploy looks like" | asked |
| Wider scrub, `lib/sentry-url-sanitize.ts` | — | inferred — justification: CLO conditions C4 to C6; without them the reports may not start |
| Release tag build arguments and the test that reads them | — | inferred — justification: without a release, no event can be tied to a deploy, and the post-deploy check has nothing to compare |
| Service worker cache bump | — | inferred — justification: preflight Check 8 fails a client-bundle fix without it, and old chunks would stay cached |
| Audit-gate path filter, preflight regex, other references | — | inferred — justification: the rename silently disables two gates that match the old name |
| ADR-259 and C4 edge | — | inferred — justification: both would state the opposite of what ships |
| Taking #9178 off the sweeper | — | inferred — justification: our probe would make it report success falsely |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `.github`, `scripts`, `plugins/soleur`, `knowledge-base` with `docs/legal`
- Planned files: 52 | Estimated changed lines: 1100
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — over all three thresholds, but the parts cannot be separated. The texts must not say "your browser may send a report" before it does, and reports must not start before the texts and the scrub are in place. About 30 of the files take a one-line, pin or copied-text change. The Phase 1 commit is separate inside the PR for its red run.

## Acceptance Criteria

### Pre-merge

- [ ] AC1. `apps/web-platform/instrumentation-client.ts` exists, exports `onRouterTransitionStart`, and `apps/web-platform/sentry.client.config.ts` does not exist.
- [ ] AC2. The PR body links a `web-platform-build` run that failed on the new check before the move, and a later one that passed.
- [ ] AC3. `bash apps/web-platform/scripts/assert-browser-sentry-start.test.sh` passes and has a case for Guard 1 rows 2 to 11.
- [ ] AC4. `instrumentation-client-envelope.test.ts` passes on the real browser build of the SDK and covers every row of Guard 2.
- [ ] AC5. Unarmed: one planted error gives exactly one event envelope, no transaction, no session, no culture context, and no trace header on a same-origin `fetch`. Armed: one transaction with the `perf_probe` tag.
- [ ] AC6. `git diff --name-only origin/main...HEAD -- apps/web-platform/infra apps/web-platform/supabase` prints nothing.
- [ ] AC7. `git grep -n 'sentry\.client\.config' -- ':!knowledge-base'` returns only the two sign-in comments.
- [ ] AC8. The four legal documents, their mirrors and PA8 hold the text of `legal-texts.md` word for word; `check-tc-document-sha.sh`, `legal-doc-shas-guard.test.ts` and `legal-doc-consistency.test.ts` pass; `TC_VERSION` is unchanged.
- [ ] AC9. `knowledge-base/legal/audits/2026-12-counsel-review-14616.md` holds the CLO's attestation of the final diff.
- [ ] AC10. ADR-259 and `model.c4` name the new file and say that visitors are not traced; the rendered model matches its source.
- [ ] AC11. No DSN or key value appears in the diff, the PR body or a log line of the check. The placeholder DSN is the only DSN-shaped string.
- [ ] AC12. #9178 has no `follow-through` label and no sweeper directive before the merge.
- [ ] AC13. The PR body uses `Ref #14616` and `Ref #9601` and has the gzipped size before and after.

### Post-merge (agent)

- [ ] AC14. The live check prints `started`.
- [ ] AC15. A marked `/login` load gets a 200 from the ingest host with the deployed release; an unmarked load sends nothing there.
- [ ] AC16. #14616 is enrolled on the sweeper with the deploy time.

## Test Scenarios

| Given | When | Then |
|---|---|---|
| A visitor on `/invite/<token>` | the page throws | the report has neither the token nor the query |
| A visitor clicks a button labelled with a member's email | a later call fails | the trail says `button` and nothing else |
| A failed upload | the client reports it | the report has status and op, and no file name |
| A badge that polls and fails every few seconds | the page stays open | 5 reports leave, the last tagged `client_cap=reached`; an approval failure on the same page still leaves |
| A browser extension throws on our page | the error is unhandled | nothing leaves |
| An extension has wrapped `fetch` and our own code reports a failure | the report is handled | it leaves |
| `sessionStorage` is blocked | any page loads | the page works and tracing is off |
| `next dev` with a DSN set | a page throws | nothing leaves |

Local runs stay small: the named files only. The full suites and the real build run in CI.

## Domain Review

**Domains relevant:** Engineering, Legal, Product, Operations

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Two rounds of rulings; the second replaced the sampling rulings after the CLO finding. Amend ADR-259, no engineering stop. The size growth on every page is unmeasured; report it above 100 kB gzipped.

### Legal (CLO)

**Status:** reviewed
**Assessment:** Proceed with conditions C1 to C7. Errors rely on the strictly-necessary exemption; that is an argued position, and the question goes into the next counsel brief. Traces need consent or a new finding. No breach entry, no DPIA, no new acceptance of the terms.

### Product (CPO)

**Status:** pending — see `decision-challenges.md`
**Assessment:** The threshold requires a sign-off before work starts. No page, component or flow changes, so there is no wireframe and no UX gate.

### Operations

**Status:** reviewed (from the expense ledger)
**Assessment:** No new cost. Errors fit in the 50,000 included. A flood would draw on the pay-as-you-go cap that also funds the cron monitors; the caps and Sentry's own spike protection bound it.

## Risks

| Risk | Response |
|---|---|
| A burst of first-seen mails in week one | Expected; it is the signal we lost. The caps bound one page, not many users |
| The lost DSN also blocks an urgent hotfix | Accepted. Production keeps running, and the repair is one existing secret |
| The build cache misses `npm run build` more often because the SHA is now an argument | Accepted. A release nearly always changes the app source |
| The sweeper cannot find the pageload because of query syntax | It reports "not yet" and never a false pass; AC15 already proves acceptance |
| A legal document or the C4 model changes on main meanwhile | Re-sync before merge, then re-pin and re-render |
| Stack traces are minified | Source-map upload is existing release configuration and is not changed here |

## Non-Goals

- The second change of #14596, #9543 and #10196.
- Browser performance data from visitors. #9178 holds it, blocked on consent or a cleared design.
- Any change to Sentry alert rules, including the vendor default (#7142).
- A consent banner.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## References

- Issue #14616, epic #9601, PR #14646
- `apps/web-platform/scripts/assert-dev-signin-eliminated.sh` (precedent for a check in the builder stage)
- `knowledge-base/legal/audits/2026-12-counsel-review-14596.md` (note N2, trigger 4)
- EDPB Guidelines 2/2023 v2.0; CNIL audience-measurement page (cited in the LIA)
