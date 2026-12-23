---
title: Plausible Goals Registry
category: analytics
tags: [plausible, goals, analytics-registry]
---

# Plausible Goals Registry

Canonical list of conversion goals provisioned in Plausible Analytics for
`soleur.ai`. Goals are provisioned monthly by
`apps/web-platform/server/inngest/functions/cron-plausible-goals.ts` and kept
in parity with `scripts/provision-plausible-goals.sh` (PUT `/api/v1/sites/goals`,
idempotent, verified by `cron-plausible-goals.test.ts`).

Manual dashboard edits will drift on the next scheduled sync, so add/remove
goals via `cron-plausible-goals.ts` + `scripts/provision-plausible-goals.sh`,
not the UI.

## Goals

| Goal                        | Type  | Emitted from                                                    | Purpose                                                                |
| :-------------------------- | :---- | :-------------------------------------------------------------- | :--------------------------------------------------------------------- |
| `Newsletter Signup`         | event | marketing site form                                             | Tracks newsletter conversions from eleventy pages.                     |
| `Waitlist Signup`           | event | marketing site form                                             | Tracks waitlist conversions pre-launch.                                |
| `Outbound Link: Click`      | event | marketing site (Plausible outbound-links plugin)                | Measures clicks to partner / external pages.                           |
| `/pages/getting-started.html` | page | marketing site route hit                                        | Funnel step: hit the getting-started page.                             |
| `/blog/*`                   | page  | marketing site route hit                                        | Funnel step: any blog article view.                                    |
| `kb.chat.opened`            | event | web-platform — `components/chat/kb-chat-sidebar.tsx` (on first mount w/ ready session) | Did the user open the KB chat sidebar at least once on a given doc?    |
| `kb.chat.selection_sent`    | event | web-platform — `components/chat/kb-chat-sidebar.tsx` (`onBeforeSend` when content begins with `>`) | Did the user send a quoted passage as the first block of a message?    |
| `kb.chat.thread_resumed`    | event | web-platform — `components/chat/kb-chat-sidebar.tsx` (on `resumedFrom` WS event) | Was an existing per-doc thread resumed when the sidebar opened?        |
| `Hero Apply Click`          | event | marketing site — `index.njk` hero CTA                           | Segment B Beta Tester application entry click.                         |
| `Apply Form Start`          | event | marketing site — `plugins/soleur/docs/js/apply-form.js`         | Segment B Beta Tester application form started.                        |
| `Apply Form Submit`         | event | marketing site — `plugins/soleur/docs/js/apply-form.js`         | Segment B Beta Tester application form submitted.                      |
| `/apply/received/`          | page  | marketing site — `POST /api/apply` 303 target                   | Beta Tester application accepted for review.                           |
| `/apply/not-a-fit/`         | page  | marketing site — `POST /api/apply` 303 target                   | Beta Tester application routed to not-a-fit page.                      |
| `/apply/error/`             | page  | marketing site — `POST /api/apply` 303 target                   | Beta Tester application error page.                                    |
| `connect.funnel.apply`      | event | web-platform — `app/(auth)/connect-repo/page.tsx` (via `POST /api/analytics/track`, prop-free) | Did an ineligible user click "Apply as a Beta Tester" on `/connect-repo`? |
| `connect.funnel.install`    | event | web-platform — `app/(auth)/connect-repo/page.tsx` (via `POST /api/analytics/track`, prop-free) | Did a user proceed to GitHub App installation from `/connect-repo`? |
| `connect.funnel.refusal`    | event | web-platform — `app/(auth)/connect-repo/page.tsx` (via `POST /api/analytics/track`, prop-free) | Did a user hit an account-level eligibility refusal on `/connect-repo`? |
| `connect.funnel.abandonment`| event | web-platform — `app/(auth)/connect-repo/page.tsx` (via `POST /api/analytics/track`, prop-free) | Did a user skip or leave `/connect-repo` without connecting, being refused, or applying? |

## Emit path (web-platform)

1. Client calls `track(goal, props?)` from `lib/analytics-client.ts` (`keepalive: true`).
2. Request hits `POST /api/analytics/track` (browser-only allowlisted `Origin`,
   per-IP rate limited at `ANALYTICS_TRACK_RATE_PER_MIN` req/min, defaulting to 120).
3. For allowlisted `connect.funnel.*` goals, the route emits a strictly PII-free
   pino `warn` (level 40) event `{ event: "connect_funnel", stage }` before checking
   `PLAUSIBLE_SITE_ID`, gated by a `15/min/IP` + `300/min` global warn-log throttle
   so Vector's `app_container_warn_filter` ships aggregate funnel transitions to
   Better Stack Logs without SSH.
4. Route filters `props` through `ALLOWED_PROP_KEYS` (`Set(["path"])` only — all
   other keys are dropped, and emails/UUIDs/numeric runs in `path` are scrubbed).
   When no allowlisted props remain, the `props` key is omitted from the Plausible
   JSON payload so prop-free goals never trigger Plausible Growth HTTP 402.
5. Route forwards to `PLAUSIBLE_EVENTS_URL` (defaulting to
   `https://plausible.io/api/event`) with `PLAUSIBLE_SITE_ID`. HTTP 402 from
   Plausible is a graceful 204 skip; non-JSON bodies are tolerated.

## Better Stack Queryability (Connect Funnel, No SSH)

- Browser connect-funnel stages (2-key JSON `{ event: "connect_funnel", stage }`):
  `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep connect_funnel`
- Server pre-redirect eligibility checks (3-key JSON `{ event: "connect_eligibility_check", outcome, reason }` from `POST /api/repo/eligibility`):
  `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep connect_eligibility_check`
- Reconciliation note: `connect_funnel` `stage: "refusal"` counts both pre-redirect
  (`connect_not_eligible`) and post-install (`installation_not_bound`) account-level
  refusals, whereas `connect_eligibility_check` `outcome: "not_eligible"` counts
  pre-redirect checks only.

## Invariants

- No PII. Props may contain only normalized `path` (never user IDs, emails,
  logins, installation IDs, or repo URLs); connect-funnel goals are prop-free and
  use strictly in-memory client state (zero cookies/`localStorage`/`sessionStorage`
  for analytics).
- Goal names are immutable once provisioned — renaming breaks historical
  funnels. Only append new goals, never rename.
- Provisioning is idempotent (PUT upsert). Running twice is safe.
