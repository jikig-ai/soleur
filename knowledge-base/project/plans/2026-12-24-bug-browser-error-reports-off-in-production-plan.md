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

## Enhancement Summary

**Deepened on:** 2026-12-24. Reviews used: a claim-by-claim check against the code and the installed SDK 10.77.1, and a leak review of the scrub design. They came after a five-agent plan review and three CTO and CLO rounds, so no wider panel was run.

Changes from this pass:

1. A document name with a space was only partly removed. A document path is now removed to the end of the string.
2. `extra.shape` could carry assistant text from a chat. It is now removed.
3. Two address families with a readable legal-text name are now reduced.
4. The internal-event strip kept the error text, and a throw in its handler could repeat without end. Both are fixed in step 3.8.
5. The email pattern missed non-ASCII and `%40` forms.
6. The SDK's dedupe does not work for repeated exceptions in this client. A loop sends 5 reports, not 1.
7. Seven call sites report without a plain failure. By CLO ruling one is removed, six stay, and the public wording is wider (step 3.11, condition C10).

## Overview

The web app starts its browser Sentry SDK in `apps/web-platform/sentry.client.config.ts`. Next 16 builds with Turbopack, and Turbopack does not load that file. No browser error has been reported from production since Next 16 landed on 2026-09-03.

This plan does six things in one PR:

1. It moves the start to `apps/web-platform/instrumentation-client.ts`, which Next loads on every page.
2. It fails the image build when the built bundle does not contain the start.
3. It widens the scrubbing, because the old scrub left identifiers, tokens and labels in the payload.
4. It turns browser performance tracing, session pings and locale data **off** for visitors. The CLO did not clear them.
5. It stops a second, unfiltered stream found during review: browser reports of content-policy violations, sent by the browser itself to an old Sentry organisation.
6. It corrects the privacy texts and the Article 30 register in the same merge.

**Stop before merge: not needed.** The design adds no migration, no new secret, no change under `apps/web-platform/infra/`, and no change to live approval behaviour. The section "Stop before merge" lists what would change that answer.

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
| The start is the only thing a browser sends to Sentry | Live response header of `/login`, 2026-12-24 | **False.** The content policy carries a `report-uri` to organisation 4511123328466944, which PA8 (d) records as cancelled on 2026-05-21 |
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
- **The SDK reports its own drops.** `sendClientReports` is on by default. Each dropped event causes a small request when the tab is hidden.
- **Labels also travel in `extra`.** When a wrapped listener throws, the SDK adds `extra.arguments`; for plain objects it adds `extra.__serialized__`. Both can hold the element's labels.
- **One breadcrumb of ours holds chat text.** `lib/ws-client.ts` stores `rawPrefix`, the first 64 characters of a raw frame.
- **A sampling rate does not arm the probe.** The server puts a `sentry-trace` tag ending in `-0` on about 98 percent of pages, and the SDK follows it before it reads `tracesSampleRate`. Only a sampler function overrides it.
- **`Dedupe` does not stop a repeated exception here.** It keeps a reference to the last event, and the Next frame normalizer then rewrites that event's file names in place, so the next identical error no longer matches. A small script with the real integrations sent 3 of 3 identical errors. Our own cap is therefore the only limit.
- `@sentry/nextjs` injects the list of all page routes into `instrumentation-client.*`. Nothing here needs it.
- Hook inputs are partly shared with app code: a breadcrumb's `data` is the caller's own object.
- `beforeSendEvent` runs for every event, after `beforeSend`, on the object that is then sent. Its return value is ignored, so it can edit an event and cannot drop one. An error thrown in it is captured as a new internal event, which calls it again.
- Our knowledge-base file calls use the raw path, and names may contain spaces. The SDK copies that string into the breadcrumb.
- Only the start file reads `NEXT_PUBLIC_SENTRY_DSN`, so the DSN value in a chunk marks the start module.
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
| P3 | No report carries a query string, token, UUID in an address, document name, click label, console text, chat text or account identifier |
| P4 | A visitor's browser sends Sentry nothing unless something failed, stalled or came out wrong |
| P5 | One broken page cannot flood the mailbox or the quota |
| P6 | The published privacy texts describe what runs |

### Cut List

- Edits to `infra/sentry/**` (stale comment, new filters): no property needs them, and any edit there triggers a merge apply.
- A separate helper module for the scrub functions: the tests already import them from the start module.
- `denyUrls`, `allowUrls` and a hand-written extension filter: no such noise was measured, the cap bounds volume, and `denyUrls` would drop our own handled reports. Revisit if extension errors cause mail.
- A follow-through that reads a stored transaction: about 300 lines, and it would not prove a stored error. The post-deploy check covers start, destination, release and acceptance.
- Marker tags on capped events and on probe traces: nothing reads them.
- Scrub literals and a same-chunk rule in the bundle check: the DSN value already marks the start, and Guard 2 owns scrubbing.
- A new release job for verification, and a new ADR: the postmerge agent and ADR-259 cover them.

## Research Reconciliation

| Brief says | Reality | Plan response |
|---|---|---|
| Keep the scrubbing | The scrub leaves UUIDs, share tokens, document names, labels, console text and chat text | Widen it (Phase 3) |
| Review the 10 percent tracing sample | Tracing at any rate is not cleared under ePrivacy Art. 5(3) without consent | Tracing off for visitors; on only for our own probe |
| Review three alert rules | A fourth, unmanaged vendor rule is the real mail source | Cap in the client; no Sentry change |
| `lib/csp.ts` only allows Sentry hosts | It also tells browsers to post unfiltered violation reports to an old organisation | Remove that directive; blocking is unchanged |
| About 60 lines, 4 files | Legal texts, a release tag fix and a reference sweep belong to the same merge | 57 files, most of them one-line or text changes |

## Rulings

| Question | Ruling |
|---|---|
| (a) CI bundle check | A script in the Dockerfile builder stage, after `npm run build`. The scripts that every page loads must together contain the whole DSN, the version and the commit SHA of the build. There is no skip switch: an empty or malformed DSN, or a version or SHA that is empty or `dev`, fails. CI passes placeholder values. Proof that it can fail: a fixture suite, and one real red CI run made by committing the check before the move |
| (b) Alerts, tracing, quota | `auth_per_user_loop` counts distinct users and browser events carry none. `auth_signout_burst` and `approval-decide-failed` start to work as designed. The vendor rule will mail on first-seen issues; per-page caps bound it. Tracing volume from visitors is zero. Errors fit in the plan |
| (c) CLO finding | **Proceed with conditions C1 to C10.** The published text is not true today and is corrected in this PR. Exact wording: `knowledge-base/project/specs/feat-one-shot-14616-browser-sentry-start/legal-texts.md` |
| (d) Production verification | No operator credential. The postmerge agent reads the live scripts, then loads the sign-in page twice: with the probe marker, and as a visitor. It checks the answer, the release, the organisation and the project. It does not prove that Sentry stored the event, and the issue says so |

All rulings with their owners are in `decision-challenges.md` in the same spec folder.

## CLO conditions

| # | Condition | Where |
|---|---|---|
| C1 | No tracing and no trace headers for visitors | Filter `BrowserTracing` out of the defaults unless the probe marker is set |
| C2 | No session pings | Filter `BrowserSession` out |
| C3 | No locale or timezone | Filter `CultureContext` out |
| C4 | Clean every address, wherever it appears | Shared string scrub |
| C5 | No console breadcrumbs; clicks keep only the element type | `beforeBreadcrumb`, and two `extra` keys the SDK adds |
| C6 | `conversationId` may stay; other strings are scrubbed; file-name keys are removed at any depth | Final event scrub |
| C7 | A test on the final payload proves C1 to C6, and the texts ship in the same PR | Phases 2 and 5 |
| C8 | The raw chat-frame field never leaves | Final event scrub |
| C9 | The browser gets no `report-uri` for the content policy | `middleware.ts`, `lib/csp.ts`, a header test |
| C10 | No browser report for an expected outcome, and none whose purpose is counting | Step 3.11 |

One more limit: neither the probe value nor anything derived from it may be put on a visitor's event.

## Files to Create

- `apps/web-platform/instrumentation-client.ts` (by `git mv` from `sentry.client.config.ts`; no file stays at the old path)
- `apps/web-platform/scripts/assert-browser-sentry-start.sh`
- `apps/web-platform/scripts/assert-browser-sentry-start.test.sh`
- `apps/web-platform/test/helpers/sentry-envelope-harness.ts`
- `apps/web-platform/test/instrumentation-client-envelope.test.ts` (visitor)
- `apps/web-platform/test/instrumentation-client-envelope-armed.test.ts` (probe)
- `apps/web-platform/test/sentry-client-address-census.test.ts` (added at review: every address with a changing part goes through the clean-up)
- `apps/web-platform/test/signed-out-reports.test.tsx` (added at review: step 3.11b)
- `knowledge-base/legal/legitimate-interest-assessments/2026-12-24-browser-error-reporting-lia.md`
- `knowledge-base/legal/audits/2026-12-counsel-review-14616.md` (written by the CLO agent)
- `knowledge-base/legal/audits/2026-12-24-csp-report-destination-determination-14616.md` (written by the CLO agent)

## Files to Edit

**Build and CI**

- `apps/web-platform/Dockerfile`: builder-stage `ARG BUILD_VERSION=dev` and `ARG BUILD_SHA=dev` just above `RUN npm run build`; `RUN bash scripts/assert-browser-sentry-start.sh` after it
- `apps/web-platform/.dockerignore`: re-include the new script
- `.github/workflows/ci.yml` (`web-platform-build`) and `.github/workflows/egress-chain-measure.yml`: placeholder DSN, version and SHA build arguments
- `.github/workflows/sentry-audit-gate.yml`: add the new path to the filter, or the move drops it from that gate
- `apps/web-platform/test/provider-skills-sandbox.test.ts` and `scripts/probe-kb-semantic-stage3.sh`: both take the first `ARG BUILD_…` line in the Dockerfile and will break; scope them to the runner stage
- `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`: regenerate with `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write` (the new shell suite registers itself by glob, and CI fails without its two rows)

**Client and response header**

- `apps/web-platform/lib/sentry-url-sanitize.ts`: `/api/kb/share/` in the shared token prefixes. The document prefix list and the string scrub live in `instrumentation-client.ts`, their only user
- `apps/web-platform/middleware.ts`, `apps/web-platform/lib/csp.ts`, `apps/web-platform/.env.example`: remove the violation-report option. The stored setting itself is left alone
- `apps/web-platform/next.config.ts`: `routeManifestInjection: false`, and the comments that name webpack or the old file
- `apps/web-platform/components/repo/use-reconnect.ts`: remove one report (step 3.11)
- `apps/web-platform/public/sw.js`: `CACHE_NAME` to v11
- `apps/web-platform/lib/client-observability.ts`, `apps/web-platform/server/sentry-scrub.ts`: comments that name the old file; the C10 comment in the first one, and both helpers there drop a `SignedOutError`

**Expected answers are not reported (step 3.11b, added at review)**

These files lose a report call or gain a check for an ended session. No text, layout or control changes, so there is nothing to draw and no wireframe.

- `apps/web-platform/lib/auth/revocation-bounce.ts` (`SignedOutError`, `throwIfSignedOut`, `responseError`), `apps/web-platform/lib/auth/error-messages.ts` (`isExpectedAuthAnswer`), `apps/web-platform/lib/auth/useOtpFlow.ts`
- `apps/web-platform/lib/approval-decide-client.ts`, `apps/web-platform/lib/first-run-send.ts`, `apps/web-platform/lib/upload-attachments.ts`, `apps/web-platform/lib/swr-config.ts`, `apps/web-platform/lib/workstream-feed.ts`, `apps/web-platform/lib/ws-client.ts`
- `apps/web-platform/components/chat/attachment-display.tsx`, `apps/web-platform/components/chat/task-completed-card.tsx`, `apps/web-platform/components/command-palette/command-palette.tsx`, `apps/web-platform/components/concurrency/upgrade-at-capacity-modal.tsx`, `apps/web-platform/components/inbox/inbox-surface.tsx`, `apps/web-platform/components/releases/releases-surface.tsx`, `apps/web-platform/components/settings/delegation-acceptance-modal.tsx`
- `apps/web-platform/components/dashboard/`: `conversations-nav-badge.tsx`, `leader-loop-status.tsx`, `no-api-key-banner.tsx`, `pending-invite-banner.tsx`, `pending-invite-banner-recovery.tsx`

**Tests**

- `apps/web-platform/test/sentry-client-webvitals.test.ts`, `apps/web-platform/test/sentry-client-jwt-scrub.test.ts`, `apps/web-platform/test/sentry-client-strip-user-context.test.ts`
- `apps/web-platform/test/components/repo/use-reconnect.test.tsx`
- For step 3.11b: `apps/web-platform/test/approval/decide-client.test.ts`, `apps/web-platform/test/command-palette.test.tsx`, `apps/web-platform/test/components/login-form-verify-error.test.tsx`, `apps/web-platform/test/first-run-send.test.ts`, `apps/web-platform/test/kb-chat-resume-hydration.test.tsx`, `apps/web-platform/test/lib/revocation-bounce.test.ts`, `apps/web-platform/test/pending-invite-banner.test.tsx`
- `apps/web-platform/test/csp.test.ts`, `apps/web-platform/test/middleware.csp.test.ts`
- `apps/web-platform/test/pwa/sw-source.test.ts`, `apps/web-platform/test/pwa/sw-reset.test.tsx`
- `apps/web-platform/test/approval/source-scan.ts` (`PRODUCTION_FILES`), `apps/web-platform/test/approval/render-sink-scan.test.ts` (comment)

**Reference sweep**

- `.github/scripts/check-client-pii-sentry.sh`, `.github/PULL_REQUEST_TEMPLATE.md`
- `plugins/soleur/skills/preflight/SKILL.md` (Check 8 text **and** its path regex; a missed regex silently disables that gate)
- `plugins/soleur/skills/plan/references/webapp-cwv-observability.md`, `plugins/soleur/skills/spec-templates/SKILL.md`: file name, the consent caveat, the Turbopack note
- `plugins/soleur/agents/engineering/review/observability-coverage-reviewer.md`

**Architecture and legal**

- `knowledge-base/engineering/architecture/decisions/ADR-259-field-rum-cwv-via-sentry-webvitals.md`; one sentence each in `ADR-031-sentry-as-iac.md` and `ADR-309-durable-action-bound-approval-requests.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4` and `knowledge-base/engineering/architecture/diagrams/model.likec4.json`
- `docs/legal/privacy-policy.md`, `docs/legal/gdpr-policy.md`, `docs/legal/data-protection-disclosure.md`, `docs/legal/cookie-policy.md`
- `plugins/soleur/docs/pages/legal/privacy-policy.md`, `plugins/soleur/docs/pages/legal/gdpr-policy.md`, `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`, `plugins/soleur/docs/pages/legal/cookie-policy.md`
- `docs/legal/sub-processors.md` and `plugins/soleur/docs/pages/legal/sub-processors.md` (added at review: request timing in the Sentry row)
- `apps/web-platform/lib/legal/legal-doc-shas.ts`
- `knowledge-base/legal/article-30-register.md` (PA8), `knowledge-base/legal/breach-register.md` (one row), `knowledge-base/legal/compliance-posture.md`

**Left alone on purpose:** two files name the old file in a comment and stay as they are. The OAuth button component is a sign-in file, and `scripts/live-verify/perf-probe.ts` would start the blocking live check for a comment. The next real change there fixes it. `message-bubble.tsx` also stays as it is: the CLO asked to reword one comment there ("success metric"), and the CLO accepted that it waits for the next real change of that file. The C10 comment beside the helper says the same; the CLO can object at attestation. Old plans, learnings and records keep the old name.

## Implementation Phases

### Phase 0: Preconditions

0.1 Re-read the live sign-in page as in "Premise validation". If the start is already there, stop and report.

0.2 Prove that the test harness works, with one throwaway test, before writing the real ones:

- The files carry `// @vitest-environment happy-dom` on line 1. Without it they run under Node.
- Load the real browser build from `build/cjs/index.client.js`. The ESM build resolves `next/router` through Node and fails.
- Mock `@sentry/nextjs` with that build, and give `init` a recording `transport`. Stubbing `fetch` does not work: the SDK takes a native one from an iframe.
- Stub `NODE_ENV` to `production` and set the placeholder DSN before the import.
- Visitor and probe runs live in two files. The SDK keeps its state on a global that `vi.resetModules()` does not clear.

If this cannot be made to work, stop and ask `soleur:engineering:cto`. Do not fall back to `@sentry/browser`: it has no tracing by default, so the C1 test would pass for the wrong reason.

0.3 Check that `tsc` accepts `Sentry.captureRouterTransitionStart` from the package's types.

### Phase 1: The bundle check, red first

1.1 Write `assert-browser-sentry-start.sh` and its fixture suite (Guard 1).

1.2 Wire it into the Dockerfile, `.dockerignore`, `ci.yml` and `egress-chain-measure.yml`. The placeholder DSN is an all-zero key at `o0.ingest.de.sentry.io`, project `0`. The placeholder version and SHA are not `dev`.

Precedent: `assert-dev-signin-eliminated.sh` runs the same way (one `RUN bash` line in the builder stage, one `!` line in `.dockerignore`), and `dockerfile-copy-dockerignore-parity.test.ts` checks that pair. The new script differs in three ways: it reads build arguments from the environment, it has a fixture suite, and it has a `--url` mode. The builder image has neither `jq` nor `curl`, so read the manifest with `node`; only `--url` may need `curl`.

1.3 Add the two build arguments to the builder stage, fix the two readers of the first `ARG BUILD_…` line, and regenerate the two suite tables.

1.4 Commit and push **this step alone**. `web-platform-build` must go red with "browser Sentry start missing". Wait until that run has finished; a second push cancels it. Put its link in the PR body. This is the proof that the check catches the real defect.

### Phase 2: Payload tests, red

Write the harness and the two envelope files (Guard 2), adjust the three existing client tests, and change the header tests to expect no `report-uri`. They fail until Phase 3.

### Phase 3: The start, the scrub and the header

3.1 `git mv` the file. Export `onRouterTransitionStart = Sentry.captureRouterTransitionStart`. Existing tests mock `@sentry/nextjs` with an explicit factory, so add that name to the factories.

3.2 Read the probe marker once at load, inside `try/catch`; any error means not armed.

3.3 Options for `Sentry.init`:

| Option | Value |
|---|---|
| `enabled` | only when `NODE_ENV` is `production` |
| `integrations` | function form: drop `BrowserSession` and `CultureContext` always, `BrowserTracing` unless armed. Delete our explicit tracing call |
| `tracesSampler` | `() => 1` when armed. Otherwise neither `tracesSampler` nor `tracesSampleRate` is present |
| `sendClientReports` | `false` |
| `dataCollection`, `sendDefaultPii` | stay unset |

3.4 Wrap the `init` call in `try/catch` with one `console.error`. The module runs before every page hydrates, so a throw here could break the whole app.

3.5 The string scrub runs over every string in the final event, keys of `extra` included. It:

- redacts JWTs, as today
- redacts emails as any run of characters, other than spaces, quotes and brackets, around `@` or `%40`. Today's pattern misses `josé@example.com` and `a%40example.com`. It must leave package names in stack frames alone, such as `node_modules/@sentry/core`: ask for at least one character before the `@` that is not `/`
- cuts `?` or `#` and what follows, only inside a matched absolute or relative address, so "React error #418" survives
- reduces token paths, **every** match in a string. Today's `reduceTransactionName` stops after the first
- reduces a document path from its prefix to the end of the string or line, spaces, `?` and `#` included. Losing the rest of that line is accepted
- replaces the quoted part of a message that ends in "is not valid JSON", and any `[HTMLElement: …]` with `[HTMLElement]`. When a quote follows the start of an element, everything after that start goes, because a label can hold any bracket
- replaces dashed UUIDs with `<uuid>`

It leaves alone: `release`, `environment`, `event_id`, `sdk`, `debug_meta`, `sdkProcessingMetadata` (it links back to live SDK objects), and a `conversationId` in `extra` or breadcrumb data whose whole value is a UUID. Tags are scrubbed too. Do not parse with `new URL()`: the SDK rewrites frames to `app://`, whose origin is `"null"`.

The browser-only document prefixes are `/dashboard/kb/`, `/api/kb/content/`, `/api/kb/file/`, `/api/kb/c4/`, `/dashboard/approvals/legal/` and `/api/legal-acceptance/`. The last two carry the readable name of a legal text.

3.6 In the same walk, remove these keys at any depth from `extra`, `contexts` and breadcrumb data, in any letter case: `filename`, `file_name`, `rawPrefix`, `shape`, `newValue`. Cut `rawType` to 64 characters. Remove `arguments` and `__serialized__` from `extra`. Stack frames also have a `filename`; they are not in that scope and must keep it.

3.7 Breadcrumbs: drop `console` before anything else. For `ui.*`, set the message to the target's lower-case tag name when it is a string, otherwise `element`, and delete the component name. Work on a copy: `data` belongs to the caller.

3.8 One wrapper, `failClosed`, goes around every hook: on an error it logs once to the console and returns `null`. `beforeSendSpan` may not return `null`, so it returns the span with description and data emptied. In `beforeSend` a fixed notice goes out once per page load in place of the dropped report (review ruling R5, CLO ruling C): built new, nothing taken from the report.

As a second line, register a `beforeSendEvent` handler on the client that `init` returns. It acts only when `hint?.data?.__sentry__ === true`, which marks the SDK's own error events. It deletes `request`, `transaction`, `breadcrumbs`, `extra`, `contexts` and `tags`, and sets `message` and every exception `value` to a fixed text. It cannot drop the event, and it must never throw: wrap its body in `try/catch` without rethrowing.

3.9 In `beforeSend`: scrub, then apply the cap. The cap is 5 events per key and 50 per page load. Only events that are sent count toward either number. The key is feature, op, and message or exception value **after** scrubbing. Put the reason beside the two constants: a per-key cap keeps one noisy widget from using up another report's budget, and the total stops messages that carry a changing number.

3.10 Remove the violation-report option from `middleware.ts`, `lib/csp.ts` and `.env.example`. Nothing else in the policy changes.

3.11 Remove the report that `components/repo/use-reconnect.ts` sends when the server answers `installed: false`, with its comment, and update its test. That answer is expected, and the visitor is redirected as designed. Keep the HTTP-error and catch reports there. The CLO read six other sites that report without a plain failure and kept them: the chat path clean-up, the history 404, the unknown action label, the invalid theme value, and the two 30-second watchdogs. Beside the helper in `lib/client-observability.ts`, add a short comment with condition C10. If the diff or a search finds another report for an expected outcome, tell `soleur:legal:clo`.

3.11b Added at review (CLO rulings B1 to B3). No report for a wrong or expired sign-in code, a rate limit on signing in, an ended session, or an invitation that was answered, withdrawn or has expired. What the person sees does not change at any of these places. An ended session is one error type, `SignedOutError` in `lib/auth/revocation-bounce.ts`, which both report helpers and `beforeSend` drop. In the approval client only the report changes: the request, the result and the card stay the same.

Added in the fix round (CTO rulings R12 to R18, CLO rulings L15 to L18):

- A session that a fault kept from being renewed is reported again in the chat history, the conversation badge, the sign-out and the approval card (`isSessionFault`: a 429, a 5xx, no answer or an unreadable one). The approval client reports only a fault that ended the session, as `refresh_failed`; on no answer or a 502 to 504 it keeps the session and sends the decision.
- The middleware reports the same fault under `mw_auth.error`, at most once a minute per process and status; until now it redirected without a word. The report is a log line for certain. Whether Sentry receives reports from the middleware is not proven for any of its reports (step 6.4, F2).
- Not covered: the auth client also renews in the background and swallows the error, so later readers see no session and no error. Seven other places ask for the session and do not report the error they get. Both are older and in #14658.
- The mail limit of the whole project is reported, because it stops every sign-in by mail. One person's waiting time is not.
- The report about a workspace logo that does not load is gone. The logo route now reports a failed read instead.
- A thrown text is sent as its type only, and a plain object as short fields only.

3.12 Run the client, envelope and header tests and `tsc`. Push; `web-platform-build` goes green.

### Phase 4: Rename sweep and service worker

Bump `CACHE_NAME` to v11 with its two tests. Apply the reference sweep and check it with AC7. The `describe` titles in the client tests name the old file too. `spec-templates/SKILL.md` needs only the consent caveat.

### Phase 5: Legal texts, register, ADR, model

5.1 Copy the wording from `legal-texts.md`, word for word, into the five documents, the five mirrors (each keeps its own link form), PA8 and the breach register. Update every "Last Updated" line, the five pins, and the old file name in PA8. Run `scripts/lint-legal-registers.sh`.

5.2 Write the assessment (LIA), including who answers an objection and what can be done, and the compliance-posture entry.

5.3 Amend ADR-259 and the C4 edge (see below). Re-render the model with `plugins/soleur/scripts/render-c4-model.sh`.

5.4 Ask `soleur:legal:clo` to attest the final diff and to write the two audit files. This answers trigger 4 and note N2 of `2026-12-counsel-review-14596.md`. **The PR does not merge without them.**

### Phase 6: PR

6.1 The PR body holds:

- the red and green run links
- the gzipped size of the root chunks before and after. If the growth passes 100 kB, report it before merge; there is no size gate
- the CLO's legal-tier line
- a plain sentence that approval failures seen by the browser will now be mailed and that approving itself is unchanged
- under `## Changelog`, for users: "When something fails in your browser, the app can now send us an error report so we can fix it. We remove tokens, document names and account identifiers from page addresses first. Details: Privacy Policy, section 5.10."

6.2 Use `Ref #14616` and `Ref #9601`, not `Closes`.

6.3 Before merge, take #9178 off the sweeper: remove its label and its directive, and comment why. Otherwise our own probe on `/dashboard` would make it report that field data from users is landing. The comment also says that visitor tracing needs consent or a cleared design, and a tag that tells probes from visitors. Comment on #14417 that the same block applies.

6.4 File the follow-up issues before the merge:

- #14659, from the CLO: ask Sentry support whether the old organisation kept any violation report after 2026-05-21, with a deletion request.
- #14660, from the CLO: set a retention period for alert emails in team mailboxes.
- #14661, from the CLO (P2, due 2027-01-15): the delegation window, the invitation banner, the read mark of a finished task, the message actions and the repository reconnect take a followed redirect to the sign-in page for a success, so a withdrawal can look recorded, or a message sent, when it is not.
- #14657, from the CTO (F1): a recurring live check that Sentry accepts a request, and a narrower ingest host in the content policy.
- #14658, from the review (F2): server events keep document names in `request.url`. Also a fault in the background renewal of the browser's auth client, and whether reports from the middleware reach Sentry. Carries the two operator texts under `infra/sentry` that still imply a mail for every sign-out, and an alert for the mail limit of the whole project.
- #14662, from the CLO (P1, due 2027-01-08): server reports send the workspace id unhashed.

6.5 If the merge is not on the date in the texts, follow "Dates" in `legal-texts.md`.

### Phase 7: After the deploy (postmerge agent)

7.1 `bash apps/web-platform/scripts/assert-browser-sentry-start.sh --url https://app.soleur.ai` prints exactly `present`. The response header has no `report-uri`.

7.2 **As the probe.** Open `/login` once in a headless browser with the marker (`sessionStorage["soleur.perf-probe"] = "1"`) set before navigation. Read the requests in a script that prints only the host, the project number, the status, the rate-limit header and the `release`: a plain list of requests prints the key too. One request to the `/envelope/` path is answered with 200 and has no `X-Sentry-Rate-Limits` header. Wait up to 35 seconds for it: the SDK sends the load only when the page has been idle for a second, at the latest after 30. Its `release` is the deployed one. The organisation in the host equals `sentry-org_id` in the page's own `baggage` tag. The project in the path is `4511404943671376` under organisation `4511404939345920` (recorded in the post-mortem `2026-07-26-web-2-dark-boot-doppler-download-postmortem.md`). `4511123344654416` belongs to the older organisation and would be wrong. Do not print the DSN.

7.3 **As a visitor.** Open `/login` once without the marker, use the page, then go to `about:blank` in the same tab and listen for a few more seconds: a second tab may not hide a headless page. No request goes to an `/envelope/` path. The page has no uncaught error and no content-policy message in the console, and it hydrated: after typing into the email field, `getAttribute("value")` of the input equals the typed text. Only React writes that attribute; the typed text itself also appears on a dead page. Do not press the send button: it would ask for a real mail.

7.4 The live Privacy Policy contains `ref #14616`. If it does not, the docs deploy failed; tell the operator, because starting that workflow by hand needs a go.

7.5 When 7.1 to 7.4 hold, close #14616 with the measured values and this sentence: "Accepted by Sentry; storage was not read back." Do not send a test error: it would mail the team. Comment on #14596 that browser reports are live, and change nothing else there. Post a short dated comment on #9601: what landed and what moved, with no security claim.

### If it goes wrong

| Failure | Action |
|---|---|
| 7.3 shows a page that does not hydrate, or 7.2 shows the wrong organisation or project | Open a PR at once that sets `enabled: false` in `instrumentation-client.ts` and keeps the file. The image check stays green and `--url` still prints `present` while reporting is off. The envelope tests expect events, so the same PR skips them by name, with the issue number |
| 7.3 shows a request to an `/envelope/` path without an error on the page | A visitor then sends more than the texts say: same PR at once, `enabled: false` |
| 7.3 shows an uncaught error or a content-policy message, and the page hydrated | Compare with the page before the release. New and from the start module: same PR. Otherwise file an issue; #14616 stays open until it is explained |
| 7.2 shows no request after 35 seconds, a status other than 200, or a rate limit | Load once more after five minutes. If it stays, nothing harms a visitor: fix forward, and #14616 stays open |
| Pages still fail with `enabled: false` | Remove the `Sentry.init` call and the `RUN` line of the check in the `Dockerfile` together, with the wiring rows of its suite. Without the second part no image can be built |
| The docs deploy fails and the app release succeeds | Browser reports then run without the text that describes them. Fix the docs deploy the same day; if it is not live within a day, set `enabled: false` |
| The app release fails after the texts are published | Fix forward. If that takes more than a day, use the "never reached production" text |
| Any rollback | Never revert the whole PR: that would republish false text and restart the violation reports. Follow "Rollback" in `legal-texts.md` |

## Guard Contract

Threat model for both guards: accidental drift, such as a framework upgrade, a rename or a lost build argument. Deliberate evasion by someone who can edit the guard is out of scope.

### Guard 1 — bundle start check

**Property.** No web-platform image can be built unless the scripts every page loads hold this build's DSN, version and SHA, which only the start module reads. The check does not show that the SDK is enabled or that a report arrives; steps 7.2 and 7.3 do.

**Assembly.** Every image comes from the one Dockerfile builder stage, so the check sits there, directly after `npm run build`. It reads `rootMainFiles` from `.next/build-manifest.json`, the list Next itself uses at run time for every App Router page, and opens each file named there. The whole DSN value, the version and the SHA must each be in at least one of them. Only the start module reads the DSN, so its value marks that module; the fixture suite asserts that no other client file reads it. The check fails on a missing manifest, an empty list, a missing chunk, a non-empty `rootMainFilesTree` (another list this check does not know), a DSN that is empty or not DSN-shaped, and a version or SHA that is empty or `dev`. Messages name the missing part and never print the DSN.

The `--url` mode finds the scripts from the page's own `<script src>` tags. It has no DSN, so it matches the shape of one. It reports a state, `present` or `missing`, with exit 0; it exits 2 and prints no state when it cannot measure. It is a reader, not a gate.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move the start back to `sentry.client.config.ts` (the real defect; also the red CI run) | RED |
| 2 | Build with an empty or malformed DSN | RED |
| 3 | `rootMainFiles` empty or absent, so zero chunks are checked | RED |
| 4 | A chunk named in the manifest is missing on disk | RED |
| 5 | The DSN sits only in a chunk outside `rootMainFiles` | RED |
| 6 | The first root chunk holds a DSN with another host and no chunk holds the right one | RED |
| 7 | Delete the builder-stage `ARG BUILD_SHA` line | RED |
| 8 | Delete the builder-stage `ARG BUILD_VERSION` line | RED |
| 9 | Delete the check's `RUN` line from the Dockerfile, or move it out of the builder stage | RED in the fixture suite |
| 10 | Another client file starts to read `NEXT_PUBLIC_SENTRY_DSN` | RED in the fixture suite |
| 11 | `--url` on a page with no script tags or a failed fetch | exit 2, no state printed |

### Guard 2 — payload contract

**Property.** Nothing the browser SDK sends from a visitor's browser carries the data C1 to C8 forbid, and it sends nothing on an ordinary visit.

**Assembly.** Every envelope type goes through the SDK transport, so the test replaces the transport and searches whole serialized envelopes. It does not test hooks one by one. It uses the real browser build of the SDK. It plants one distinct canary for each forbidden kind (JWT, email, query value, hash value, invite token, share token, UUID in a path, document name, click label, console text, chat text in a breadcrumb our code adds, assistant text in `extra.shape`, file name in `extra`, legal-text name in a path, account id) in every place an event can hold a string, no deeper than three levels, because the SDK flattens deeper values and would hide a miss. The document-name canary holds a space and a `?`, and one email canary is not ASCII. The only permitted UUID is a whole `conversationId` value. The violation-report header is outside the SDK; the header test covers it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove any one of the three integration filters | RED |
| 2 | Set `tracesSampleRate: 0` for visitors | RED: the option must be absent |
| 3 | Remove `beforeBreadcrumb` | RED |
| 4 | Skip one string location in the scrub (Referer, frame file name, `contexts`, nested `extra`, a tag) | RED |
| 5 | Reduce only the first address in a string that holds two | RED |
| 6 | Scrub only the first breadcrumb or the first exception value | RED |
| 7 | Keep `extra.arguments` when a native listener on a labelled button throws | RED |
| 8 | Make the scrub throw on an odd value | RED if a raw address or the thrown text leaves |
| 9 | Set `sendClientReports` back to its default, drop one event, hide the page | RED: an envelope leaves |
| 10 | Remove the cap, with two different errors alternating | RED: a 6th of one key leaves |
| 11 | Key the cap before scrubbing | RED: messages that differ only by UUID count apart |
| 12 | Probe run with rate 1 instead of a sampler, on a page with a `sentry-trace` tag ending in `-0` | RED: no transaction leaves |
| 13 | Make the recording transport record nothing | RED: each file first asserts that a normal event arrived with its message, frames, release and `infer_ip: "never"` |
| 14 | Set `enabled` to false in production | RED through the same first assertion |
| 15 | Remove the page total, with 60 different messages | RED: a 51st leaves |
| 16 | Count dropped events toward the page total | RED: a new error after 100 repeats of another no longer leaves |
| 17 | End a document path at the first space | RED: the rest of the name leaves |
| 18 | Make the internal-event handler throw | RED: more than one internal event leaves, or the call does not end |

The probe file also asserts that a same-origin `fetch` **does** carry a trace header. Without that, the visitor assertion proves nothing. Two more assertions: "React error #418" and a frame under `node_modules/@sentry/core` stay readable, and a frame's file name and its `debug_meta` entry still match after the scrub.

## User-Brand Impact

- **If this lands broken, the user experiences:** every page of app.soleur.ai failing to hydrate, because the start module runs before React on each page. The `try/catch` lowers the chance, and step 7.3 checks the live page. In the milder case nothing visible changes and browser failures stay unreported.
- **If this leaks, the user's data is exposed via:** a Sentry event that holds an invitation or share token, a line of a conversation, a document name, a member's email or the account id. Our team would see it in a shared project and in alert mails.
- **If the text is wrong, the user is misled:** for a privacy policy, one false sentence is itself the incident. The CLO therefore attests the final diff, and a rollback keeps the corrections.
- **What this does not fix for the user:** an approval that was not confirmed still looks the same on their screen. The team now gets a mail, at most about one per failure reason per 57 minutes, and the mail names no request.
- **Shared allowance:** browser and server events use one Sentry allowance. The browser caps restart on each page load, so a broken release seen by many visitors could use it up and delay the mails about server faults. Accepted: the allowance and any limit on the key were not measured.
- **Brand-survival threshold:** single-user incident

`soleur:engineering:review:user-impact-reviewer` runs at review time.

## Observability

```yaml
liveness_signal:
  what: the browser start in the scripts of the live sign-in page
  cadence: once per image build (build check) and once after this deploy (page read)
  alert_target: a red web-platform-build check, or a failed release run
  configured_in: apps/web-platform/Dockerfile
error_reporting:
  destination: the existing web-platform Sentry project, through NEXT_PUBLIC_SENTRY_DSN
  fail_loud: the image build stops with "browser Sentry start missing" and names the missing part
failure_modes:
  - mode: the start is missing from the bundle, for example after a framework upgrade
    detection: assert-browser-sentry-start.sh in the Docker builder stage
    alert_route: red web-platform-build check on the PR, or a failed release run
  - mode: the DSN, version or SHA build argument is lost
    detection: the same check, which refuses empty and dev values
    alert_route: failed release run; production keeps its current version
  - mode: the DSN points at the wrong organisation or project
    detection: step 7.2 after this deploy; later only the advisory Sentry audit gate, which compares the organisation and runs only on a PR that touches these files
    alert_route: the postmerge agent, which turns the start off
  - mode: init or a hook throws in some browser
    detection: console.error in that browser only; the page keeps working. Sentry may stay dark there, and this is an accepted gap
    alert_route: none
  - mode: a page loops on errors
    detection: 5 reports per key and 50 per page load; the 50th carries the tag `cap=page-load`, and after it new errors in that tab are not reported
    alert_route: the vendor default rule, once per new issue
  - mode: an ad blocker or a company proxy blocks the Sentry host
    detection: none; the events of that visitor are lost, and this is an accepted gap
    alert_route: none
  - mode: the key is disabled, the quota is used up, or reports stop arriving for another reason
    detection: none after step 7.2; #14657 asks for a recurring check
    alert_route: none
logs:
  where: Sentry project events; build logs in GitHub Actions
  retention: 90 days for both
discoverability_test:
  command: bash apps/web-platform/scripts/assert-browser-sentry-start.sh --url https://app.soleur.ai
  expected_output: "present or missing"  # after the deploy of #14616 only `present` is right
```

The probe reads a state, so before the deploy it truthfully prints `missing`. Step 7.1 requires exactly `present`. Measured by hand on 2026-12-24: 13 scripts, under two seconds.

Affected layers: browser to Sentry (this change), build log. No runbook step needs a host login. One loss: content-policy violations are no longer reported. They went to a cancelled organisation, so nobody read them.

## Architecture Decision (ADR/C4)

**Amend ADR-259**, no new ADR. The amendment says:

- The 10 percent visitor sample is withheld under ePrivacy Art. 5(3). Only our probe is traced. `accepted` needs consent or a CLO-cleared design. Status stays `adopting`.
- "Unchanged in kind" and "aggregate-grade telemetry" are wrong and are replaced: a trace is a record of one ordinary visit.
- The start lives in `instrumentation-client.ts`, and why.
- No sessions and no drop-count reports.

**C4.** `model.c4`, `views.c4` and `spec.c4` were checked. Actors for signed-in and anonymous visitors exist, `sentry` exists, and the edge `webapp -> sentry` exists. Its text changes: the new file name, ADR-259 instead of the wrong "ADR-260", tracing for the probe only. No new element or edge. Run `plugins/soleur/test/c4-count-parity.test.sh` after the edit.

No new data store and no new network edge: the browser-to-Sentry edge is already modelled, and `lib/csp.ts` already allows both ingest hosts over HTTPS. One stream is removed.

## Stop before merge

**None applies.** Checked against the operator's list:

| Stop | Applies? |
|---|---|
| Migration | No |
| New secret or build secret | No. The DSN is already a release build argument; CI uses a placeholder |
| Merge-triggered Sentry or Terraform apply | No. No file under `apps/web-platform/infra/` changes |
| Change to live approval behaviour | No. Only failure reports start to arrive |
| Production apply, dispatch, flag flip | None is part of this plan |

What the merge does start, all of it normal: the app release and deploy, the docs deploy with the new legal pages, and a plugin release (skill and agent files change). The Sentry audit gate runs on the PR and is advisory.

**It becomes a stop if** the diff gains a file under `apps/web-platform/infra/`, a new secret name, or a `TC_VERSION` bump. A bump would send every user to the accept-terms page. Merging still needs the CLO records of step 5.4; that is an agent gate, not an operator stop.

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
| 4 | "Have the CLO agent check the privacy texts, because telemetry starts for every user at once." | Rulings (c), Phase 5 | mapped |
| 5 | "what production verification after deploy looks like without operator credentials" [brief] | Phase 7 | mapped |
| 6 | "The plan must also say whether the chosen design needs a stop before merge" [brief] | Stop before merge | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| New start file, client tests | "Move the start of the SDK to `instrumentation-client.ts`" | asked |
| Check script, fixture suite, suite tables, Dockerfile, `.dockerignore`, two workflows | "Add a CI check that the built bundle contains the start code" | asked |
| Legal texts, mirrors, pins, registers, LIA, audit records, posture entry | "Have the CLO agent check the privacy texts" | asked |
| Tracing off for visitors, caps | "the 10 percent tracing sample and the quota" | asked |
| Post-deploy checks and the `--url` mode | "what production verification after deploy looks like" | asked |
| Wider scrub, `lib/sentry-url-sanitize.ts` | — | inferred — justification: CLO conditions C4 to C6 and C8; without them the reports may not start |
| Removal of the violation-report option | — | inferred — justification: CLO condition C9; with it running, the new privacy text would be false |
| One report removed in `use-reconnect.ts` | — | inferred — justification: CLO condition C10; the new text says no report is sent for an expected outcome |
| `routeManifestInjection: false` | — | inferred — justification: the move would otherwise ship the list of internal pages to every visitor |
| Release tag build arguments and the test that reads them | — | inferred — justification: without a release, no event can be tied to a deploy, and the post-deploy check has nothing to compare |
| Service worker cache bump | — | inferred — justification: preflight Check 8 fails a client-bundle fix without it, and old chunks would stay cached |
| Audit-gate path filter, preflight regex, other references | — | inferred — justification: the rename silently disables two gates that match the old name |
| ADR-259 and C4 edge | — | inferred — justification: both would state the opposite of what ships |
| Taking #9178 off the sweeper | — | inferred — justification: our probe would make it report success falsely |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `.github`, `scripts`, `plugins/soleur`, `knowledge-base` with `docs/legal`
- Planned files: 57 | Estimated changed lines: 1000
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — over all three thresholds, but the parts cannot be separated. The texts must not say "your browser may send a report" before it does, and reports must not start before the texts, the scrub and the header change are in place. About 30 of the files take a one-line, pin or copied-text change. The Phase 1 commit is separate inside the PR for its red run.

## Acceptance Criteria

### Pre-merge

- [ ] AC1. `apps/web-platform/instrumentation-client.ts` exists, exports `onRouterTransitionStart`, and `apps/web-platform/sentry.client.config.ts` does not exist.
- [ ] AC2. The PR body links a `web-platform-build` run that failed on the new check before the move, and a later one that passed.
- [ ] AC3. `bash apps/web-platform/scripts/assert-browser-sentry-start.test.sh` passes and has a case for Guard 1 rows 2 to 11.
- [ ] AC4. Both envelope files pass on the real browser build of the SDK and cover every row of Guard 2.
- [ ] AC5. Visitor: one planted error gives exactly one event envelope, and no transaction, session, client report, culture context or trace header. Probe: one transaction leaves although the page says "not sampled".
- [ ] AC6. `git diff --name-only origin/main...HEAD -- apps/web-platform/infra apps/web-platform/supabase` prints nothing.
- [ ] AC7. `git grep -nE 'sentry[.\\]+client|\{server,client\}' -- ':!knowledge-base'` returns only the two comments left alone and the two notes that name it for webpack on purpose (`webapp-cwv-observability.md`, `observability-coverage-reviewer.md`); and `instrumentation-client` appears in the audit-gate path filter, the preflight Check 8 regex and the PR template.
- [ ] AC8. The four legal documents, their mirrors, PA8 and the breach register hold the text of `legal-texts.md` word for word. The rulings of the second review (section 12 of the counsel record) are applied too, including the sub-processors page. `apps/web-platform/scripts/check-tc-document-sha.sh`, `legal-doc-shas-guard.test.ts`, `legal-doc-consistency.test.ts` and `scripts/lint-legal-registers.sh` pass. `TC_VERSION` is unchanged.
- [ ] AC9. The two audit files hold the CLO's attestation of the final diff and the determination on the violation reports.
- [ ] AC10. ADR-259 and `model.c4` name the new file and say that visitors are not traced; the rendered model matches its source.
- [ ] AC11. No DSN or key value appears in the diff, the PR body or a log line of the check. Placeholder and test DSNs are the only DSN-shaped strings.
- [ ] AC12. #9178 has no `follow-through` label and no sweeper directive before the merge.
- [ ] AC13. The PR body uses `Ref #14616` and `Ref #9601`, has the `## Changelog` line, and has the gzipped size before and after.
- [ ] AC14. The header tests assert that the content policy has no `report-uri`, and that its other directives are unchanged.
- [ ] AC15. The reconnect test shows the redirect and no report for `installed: false`. `signed-out-reports.test.tsx` shows no report for an ended session and one for a 500 at the places it lists; the command palette, the chat history, the sign-in forms and the sign-out have their own tests. The upgrade checkout has none, because no plan offers that button today.

### Post-merge (agent-run, prose steps)

The agent that runs the pipeline does steps 7.1 to 7.5 by hand. The postmerge skill only lists them.

- [ ] AC16. The live check prints exactly `present`, and the live header has no `report-uri`.
- [ ] AC17. The probe load gets a 200 with the deployed release, the right organisation and the right project.
- [ ] AC18. The visitor load sends nothing to an `/envelope/` path, has no uncaught error and no content-policy message about our own scripts or Sentry, and the page hydrated (step 7.3).
- [ ] AC19. The live Privacy Policy contains `ref #14616`.
- [ ] AC20. #14616 is closed with the measured values and the limit of the proof.

## Test Scenarios

| Given | When | Then |
|---|---|---|
| A visitor on `/invite/<token>` | the page throws | the report has neither the token nor the query |
| A visitor clicks a button labelled with a member's email | a later call fails | the trail says `button` and nothing else |
| A chat frame arrives after the page was left | a later call fails | the trail has the note, without the frame's text |
| A failed upload | the client reports it | the report has status and op, and no file name |
| The GitHub app is not installed | the visitor reconnects a repository | the redirect works and no report leaves |
| A visitor opens `/api/kb/file/legal/Jane Doe letter.md` | a later call fails | no part of the name is in the trail |
| One badge fails the same way every few seconds | the page stays open | at most 5 reports leave |
| Two errors alternate on one page | the page stays open | 5 reports of each leave; an approval failure on the same page still leaves |
| A report is dropped by the cap | the tab is hidden | nothing leaves |
| `sessionStorage` is blocked | any page loads | the page works and tracing is off |
| `next dev` with a DSN set | a page throws | nothing leaves |

Local runs stay small: the named files only. The full suites and the real build run in CI.

## Domain Review

**Domains relevant:** Engineering, Legal, Product, Operations

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Three rounds of rulings. The second replaced the sampling rulings after the CLO finding; the third accepted the review findings and four cuts. Amend ADR-259, no engineering stop. The size growth on every page is unmeasured; report it above 100 kB gzipped.

### Legal (CLO)

**Status:** reviewed
**Assessment:** Proceed with conditions C1 to C10. Errors rely on the strictly-necessary exemption; that is an argued position, and the question goes into the next counsel brief. Traces need consent or a new finding. The past violation reports get a breach-register row and a determination ("not a breach on the facts known"). No DPIA, no new acceptance of the terms.

### Product (CPO)

**Status:** reviewed — approved with conditions, all nine taken into this plan
**Assessment:** Approved because the repair, the scrub and the texts ship together with tracing off. The conditions cover chat text in a breadcrumb, drop-count reports, the IP setting, five wording points, objections, the rollback, a hydration check, the impact section and the changelog line. No second review is needed unless one is dropped. No page, component or flow changes, so there is no wireframe and no UX gate.

### Operations

**Status:** reviewed (from the expense ledger)
**Assessment:** No new cost. Errors fit in the 50,000 included. A flood would draw on the pay-as-you-go cap that also funds the cron monitors; the caps and Sentry's own spike protection bound it.

## Risks

| Risk | Response |
|---|---|
| A burst of first-seen mails in week one | Expected; it is the signal we lost. The caps bound one page, not many users |
| A lost DSN also blocks an urgent hotfix | Accepted. Production keeps running, and the repair is one existing secret |
| Sentry accepts an event and then discards it | Not detected by step 7.2. The first real browser error, which should mail the team, is the first proof of storage |
| The browser build cannot be loaded in vitest | Phase 0.2 finds out first; the fallback goes to the CTO |
| Legal texts are published minutes before the app deploys | Accepted. A failed app release has its own row under "If it goes wrong" |
| A legal document or the C4 model changes on main meanwhile | Re-sync before merge, then re-pin and re-render |

## Non-Goals

- The second change of #14596, #9543 and #10196.
- Browser performance data from visitors. #9178 holds it, blocked on consent or a cleared design.
- Any change to Sentry alert rules, including the vendor default (#7142).
- A filtered endpoint of our own for content-policy violations. It would need its own scrub and legal review.
- Reading stored events back from Sentry.
- A consent banner.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## References

- Issue #14616, epic #9601, PR #14646
- `apps/web-platform/scripts/assert-dev-signin-eliminated.sh` (precedent for a check in the builder stage; see 1.2)
- `knowledge-base/legal/audits/2026-12-counsel-review-14596.md` (note N2, trigger 4)
- EDPB Guidelines 2/2023 v2.0; CNIL audience-measurement page (cited in the LIA)
