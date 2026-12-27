# Webapp Core Web Vitals Observability

Trigger: the plan's Files-to-Edit touch a browser-rendered webapp
(`apps/*/app/`, `pages/`, a client `Sentry.init`, a `next.config.*`), or
the feature description mentions `FCP`, `LCP`, `CLS`, `INP`, `TTFB`,
`Core Web Vitals`, `web vitals`, `field RUM`, `real-user monitoring`,
`first paint`, `page speed` (case-insensitive).

When triggered, the plan's `## Observability` section MUST do one of two
things: wire **field** (real-user) Core Web Vitals under a recorded legal
ruling (next section but one), or say that they wait for that ruling and
wire the probe only. A synthetic lab probe is not a substitute for field
data: it measures one machine on one network. A plan that deviates from the
recipe below must say why in Alternatives.

## Why this exists

Synthetic probes cannot see the field distribution. #9178 / #8985: the
dashboard's only perf evidence was the lab `perf-probe` (one headless
shell, `x-perf-probe`-armed) while the client Sentry config set
`tracesSampleRate: 0` — every real session's LCP/INP/CLS/FCP/TTFB was
dark, so the warm-FCP regression was measured on a machine that is not
the user population. The mechanism details below are verified against
the installed SDK source (`@sentry/browser` 10.59.0,
`build/npm/esm/dev/integrations/webVitals.js` + `types/integrations/
webVitals.d.ts`), not docs — re-verify against the installed version
before reusing them.

## Before either recipe — may the app measure its visitors at all?

Field vitals read the visitor's device to measure the product. That is not
needed to deliver the page, so in the EU it needs the visitor's consent or a
measurement design that the legal domain has cleared. A plan that turns on
tracing for visitors MUST carry the legal lead's ruling. Until then trace only
your own probe, and leave the tracing integration out for everybody else: a
rate of `0` still patches `fetch` and adds trace headers. Here (#14616)
visitors are not traced, and #9178 holds the question.

Also check that the SDK start is in the built app: look for your DSN in a
script that every page loads. A start file that the bundler does not read
fails without a warning. With Next, `instrumentation-client.ts` is loaded by
both bundlers, while `sentry.client.config.ts` is read only by Sentry's
webpack plugin, so Turbopack ignores it. With other frameworks the start
belongs in the client entry file. Example of such a check, from the Soleur
repository: `apps/web-platform/scripts/assert-browser-sentry-start.sh`.

## Recipe 1 — Sentry installed (`@sentry/nextjs` or `@sentry/browser`)

Prefer this when the repo already vendors Sentry (our edge: ADR-031,
org `jikigai-eu` on the DE ingest cluster).

1. **Let `Sentry.browserTracingIntegration()` run only where tracing is
   allowed**: for the probe, and for visitors only with the ruling above.
   `@sentry/nextjs` adds it by itself, so remove it for everybody else. It
   auto-registers `webVitalsIntegration`; vitals are
   attached to the **pageload/navigation transaction** as measurements
   (LCP, CLS, FCP, TTFB; INP goes as its own span) via the SDK's `afterStartPageLoadSpan` /
   `spanEnd` hooks — which only fire because tracing creates a pageload
   span.
2. **Use `tracesSampler`, not `tracesSampleRate`** — the SDK follows the
   server's "not sampled" mark before it reads a rate. The default form
   traces the probe and nobody else:

   ```ts
   // Read once, at load. Storage getters can throw where cookies are disabled.
   const probeArmed = (() => {
     try {
       return sessionStorage.getItem("soleur.perf-probe") === "1";
     } catch {
       return false;
     }
   })();

   Sentry.init({
     integrations: (defaults) =>
       defaults.filter(({ name }) => probeArmed || name !== "BrowserTracing"),
     // For visitors the option must be absent, not 0.
     ...(probeArmed ? { tracesSampler: () => 1 } : {}),
   });
   ```

   That form fits `@sentry/nextjs`. With `@sentry/browser` the integration is
   not a default, so add it for the probe instead:
   `integrations: probeArmed ? [Sentry.browserTracingIntegration()] : []`.

   Only with a recorded legal ruling for visitors: keep the integration for
   everybody and return `probeArmed ? 1 : 0.1`.

   The probe marker MUST be client-side state (`sessionStorage` —
   tab-scoped so it never outlives the probe session), armed via
   `page.addInitScript` **before** navigation. A header marker does
   not work: `tracesSampler` receives no request headers in the browser.
3. **Extend the scrub boundary to the new event classes.** Transaction
   and span payloads bypass `beforeSend`. Reuse the same scrub helpers
   (`scrubEvent` in `apps/web-platform/instrumentation-client.ts`, or your
   local equivalent) in `beforeSendTransaction` and
   `beforeSendSpan` — both hooks exist on the installed SDK
   (`options.d.ts`). `sendDefaultPii` stays unset. Add a test asserting a
   captured transaction/vital payload carries no `user` id, email, or IP
   after the scrub chain.
   Tracing also makes `request.url`/`request.query_string`/transaction
   names live — a substring scrub alone is insufficient: pageload URLs
   carry bearer-token tails (`/invite/<token>`, `/shared/<token>`) that
   are not JWT- or email-shaped. Port or share the server-side URL
   sanitizer (`lib/sentry-url-sanitize.ts` here: strip query/hash, reduce
   token-path prefixes, delete `query_string`, reduce transaction names)
   and wire `beforeBreadcrumb` — navigation `from`/`to` data attaches to
   every envelope. (This gap was the #9180 review P1.)

### The standalone-`webVitalsIntegration` caveat

`webVitalsIntegration()` on its own emits **standalone spans only for
CLS, LCP, INP** — the `WebVitalName` union is `'cls' | 'inp' | 'lcp'`,
and even those require `traceLifecycle: 'stream'` or the
`_experiments.enableStandaloneClsSpans` /
`enableStandaloneLcpSpans` flags. **FCP and TTFB have no standalone path
at all** — they exist only as measurements on a pageload transaction.
If the metric the plan exists to measure is FCP or TTFB, the pageload-
transaction arm (`browserTracingIntegration`) is not optional. Revisit
the streaming path only if sampled transactions prove quota-expensive —
it is an `_experiments` surface.

## Recipe 2 — non-Sentry stacks (beacon endpoint fallback)

When no Sentry SDK is installed, wire the `web-vitals` npm package to a
first-party beacon endpoint:

- **Client:** `onFCP/onLCP/onINP/onCLS/onTTFB` → `navigator.sendBeacon`
  to `/api/vitals` (beacon survives page unload; `fetch` does not).
- **Payload contract — PII fail-closed:** metric name, value, rating,
  navigation type, page path (template, not URL with params), device
  class, connection effectiveType. **Never** send user id, email, IP
  (the endpoint must not log client IPs), session id, or any free-text
  field. Honor `navigator.doNotTrack === "1"` and GPC by not sending.
- **Sampled:** client-side dice roll (e.g. 10%) before registering the
  observers; the probe arm overrides to 100% the same way as Recipe 1.
- **Storage:** the endpoint writes to the project's existing telemetry
  store; standing up a new persistent store for vitals is a GDPR/Art. 30
  surface and needs its own ADR — prefer emitting to the incumbent
  telemetry vendor over a new datastore.

## Sampling and quota

- Where a legal ruling allows visitor tracing, start real sessions at `0.1`
  (10%) — enough volume for
  p50/p75 vitals dashboards, bounded ingest spend. State the expected
  transaction volume against the project's Sentry quota in the plan's
  `## Observability` block; quota headroom is a plan-time check, not a
  post-deploy surprise.
- Probe-armed runs sample at `1.0` so the lab measurement is
  unconditionally captured — the marker costs nothing at probe volume.
- Lower the real-session rate before raising quota; the two levers are
  `tracesSampler`'s fallthrough rate and a per-route sampler (sample
  `/dashboard` pageloads at a higher rate than static pages if the plan
  is about one route).

## Verification

- **Plan-time:** a unit test asserting (a) `browserTracingIntegration`
  runs under the probe marker, (b) without the marker neither it nor a
  sampling option exists (or, with a ruling, the low rate applies), (c) a transaction payload survives
  the scrub chain with no PII keys.
- **Post-deploy, probe only (the default):** run the probe once and read that
  one transaction in Sentry. INP is not in it: the SDK sends it as its own
  span after an interaction. Enroll no follow-through: no visitor sends one.
- **Post-deploy, with a ruling for visitors:** the Sentry Web Vitals dashboard (Performance →
  Web Vitals) shows LCP/INP/CLS/FCP/TTFB for the route within 24 h; the
  plan enrolls a follow-through script that reads Sentry for
  vital-bearing pageload transactions rather than eyeballing the
  dashboard (`hr-no-dashboard-eyeball-pull-data-yourself`).
- **Alerting:** vitals regressions are dashboard-grade, not page-grade —
  do not wire a paging alert on a single session's LCP; an aggregate
  p75 regression alert belongs in the project's alert IaC if the plan
  adds one.

## References

- Decision record: `knowledge-base/engineering/architecture/decisions/ADR-259-field-rum-cwv-via-sentry-webvitals.md`
- Installed-SDK source of truth: `apps/web-platform/node_modules/@sentry/browser/build/npm/esm/dev/integrations/webVitals.js` (`setup()`)
- Client config this recipe was extracted from: `apps/web-platform/instrumentation-client.ts` (it traces the probe only)
- Mount-path defect class it pairs with: `apps/web-platform/test/dashboard-mount-fetch-dedup.test.tsx` (census guard; ADR-067 amendment 2026-09-28)
