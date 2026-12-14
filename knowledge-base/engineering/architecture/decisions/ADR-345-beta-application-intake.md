---
title: Beta Tester application intake via cross-origin /api/apply and deny-all RLS Supabase table
status: accepted
date: 2026-12-12
issue: 13980
amends: none
supersedes: none
related_adrs: [ADR-102, ADR-287]
---

# ADR-345: Beta Tester application intake via cross-origin `/api/apply` and deny-all RLS Supabase table

Plan: `knowledge-base/project/plans/archive/20261213-123016-2026-12-11-feat-segment-b-wave-1-2-kb-and-site-realignment-plan.md` (Wave 2a).
Spec: `knowledge-base/project/specs/archive/20261213-123015-feat-segment-b-icp-mvp-realignment/spec.md`.

## Context

Under the Segment B ICP & MVP realignment (`#13980`), `soleur.ai/pricing/` replaces legacy BYOK tier cards with a Beta Tester application form (no public prices; commercial terms agreed per design partner). Because `soleur.ai` is a static Eleventy site deployed on Cloudflare Pages while the application backend lives on `app.soleur.ai` (Next.js Web Platform + Supabase `eu-west-1`), the form must submit across origins to an intake endpoint that:

1. Works reliably for plain HTML `<form method="POST">` submissions with JavaScript disabled (every outcome must be a `303 See Other` redirect — never JSON and never `403`, which strands a non-JS browser).
2. Enforces origin checking without widening `PRODUCTION_ORIGINS` for authenticated app routes.
3. Enforces strict data minimization and GDPR compliance: regulated-data `"yes"` answers must perform zero database insert and emit zero PII logs/Sentry events; optional beta-updates marketing consent must remain strictly decoupled from the application; and no unauthenticated or signed-in app user may read any applicant row.
4. Keeps the static form on `soleur.ai` and the server validation on `app.soleur.ai` in lockstep across two separate deployables.

## Decision

1. **Cross-origin intake route (`apps/web-platform/app/api/apply/{route.ts,apply.ts}`):**
   - Exposed on `PUBLIC_PATHS` in `apps/web-platform/lib/routes.ts` as the narrow exact path `"/api/apply"` (beside `"/api/waitlist"`).
   - Exports only `POST` (`GET /api/apply` returns `405 Method Not Allowed`, serving as the post-merge discoverability probe).
   - Every outcome answers `303 See Other` with an empty body (`https://soleur.ai/apply/received/`, `/apply/not-a-fit/`, or `/apply/error/`). Never returns JSON and never calls `rejectCsrf` (which returns `403` JSON).
   - Checks `content-length` against `maxBodyBytes` (8 KiB) before touching the request body stream and aborts chunked streams that exceed the cap. Rejects non-string fields, repeated keys, unknown fields, invalid allow-list values, and over-length strings with `303 /apply/error/`.
   - Checks the honeypot field (`url`; product URL is named `product_url`) first after bounded parsing, before field validation, returning a silent `303 /apply/received/` with zero side effects.
   - Throttles strictly on Cloudflare's `cf-connecting-ip` header (never `x-forwarded-for`), in-memory sliding window (5 requests / 60 s).
   - For `regulated_data === "yes"`, performs zero database insert, emits zero PII logs/Sentry events, calls Buttondown with tag `"regulated-waitlist"` (and no `ip_address`) only if the unchecked opt-in box was ticked, and redirects `303 /apply/not-a-fit/`.
   - For eligible non-regulated submissions, inserts one row into `public.beta_applications` with lower-cased `email` via memoized `getServiceClient()` (bounded with `.abortSignal(AbortSignal.timeout(10_000))`), concurrently awaits optional Buttondown opt-in (`"beta-applicant"`, `omitIp: true`) and fixed-text zero-PII ops alert (bounded to 5 s), and redirects `303 /apply/received/`.
   - On Supabase insert error, calls `reportSilentFallback(null, { feature: "beta-apply", op: "insert", ... })` (`null` first arg per `#8629` so pino's `mirrorToSentry` does not pre-capture an `Error` instance and drop our tags) with error code only — never the raw error object or email. `sanitizeRequestForSentry` (`server/sentry-scrub.ts`) deletes `event.request.data` and `server/sensitive-keys.ts` includes `"trigger_other"` and `"triggerOther"` so neither applicant email nor untrusted free text can reach Sentry or pino logs.

2. **Scoped cross-origin allow-list (`validateOrigin` `extraOrigins` parameter):**
   - `validateOrigin(request, extraOrigins?: ReadonlySet<string>)` in `apps/web-platform/lib/auth/validate-origin.ts` merges `extraOrigins` with `getAllowedOrigins()`.
   - `PRODUCTION_ORIGINS` remains strictly `Set(["https://app.soleur.ai"])` so no authenticated app route gains `https://soleur.ai` as a trusted origin.
   - `/api/apply` passes `new Set(["https://soleur.ai"])` (plus local docs origins in development) and rejects requests with no `Origin`/`Referer`, `"null"` `Origin`, or foreign `Origin`/`Referer` with per-IP throttled `warnSilentFallback({ reason: "origin" })` and `303 /apply/error/` (note `validateOrigin` falls back to `Referer` when `Origin` is absent, matching `/api/waitlist`).
   - `lib/auth/csrf-coverage.test.ts` stays green without an `EXEMPT_ROUTES` entry.

3. **Shared contract oracle and additive-first evolution (`apps/web-platform/app/api/apply/apply-form-contract.json`):**
   - Single JSON file parsed once at module load by `apply.ts`, pinned against `200_beta_applications.sql` by `migration-200-beta-applications.test.ts`, and asserted against the built `soleur.ai` HTML/pages by Wave 2b's `plugins/soleur/test/apply-form-contract.test.ts`.
   - Added to `.github/workflows/ci.yml`'s `detect-changes` docs path filter (which triggers `critical-css-gate`); Wave 2b also registers `apps/web-platform/app/api/apply/apply-form-contract.json` in `AFFECTED_PLUGINS_SOLEUR_PATHS` (`scripts/lib/test-affected-paths.sh`) so contract-only diffs select `plugins/soleur` Bun tests (`apply-form-contract.test.ts`).
   - **Additive-first change rule:** whenever fields, enum values, or length caps change across deployables, (a) ship the server contract change together with a paired Postgres `CHECK` constraint migration on `public.beta_applications` and deploy `app.soleur.ai` first before updating `soleur.ai`, (b) enforce directional compatibility (`form options ⊆ contract.allowedValues` during additive/deprecation windows) in Wave 2b's `apply-form-contract.test.ts`, and (c) remove retired values only after `soleur.ai` stops sending them.

4. **Deny-all RLS storage (`apps/web-platform/supabase/migrations/200_beta_applications.sql`):**
   - Stores only structured qualification bands, optional `product_url`, optional `launch_date`, optional capped `trigger_other` (500 chars, untrusted free text never rendered as HTML), lower-cased `email`, and `created_at`. Never stores `regulated_data`, IP address, user agent, or referrer.
   - Every column carries `-- LAWFUL_BASIS: Art. 6(1)(b) steps taken at the data subject's request before entering a contract`.
   - `ENABLE ROW LEVEL SECURITY` with **zero** `CREATE POLICY` statements and `REVOKE ALL ON TABLE public.beta_applications FROM PUBLIC, anon, authenticated`. Only `service_role` inserts and authorized Jikigai operators review rows in Supabase Studio.
   - **No admin screen and no automatic CRM import:** applications are intentionally NOT auto-imported into the owner-private beta CRM (`ADR-102` `beta_contacts`). Supabase Studio is currently the widest path to applicant data; **revisit trigger:** build a dedicated authenticated admin triage screen when volume reaches ~20 applications/week or a second non-operator reviewer joins.
   - **Encryption at rest evidence (re-verified 2026-12-12):** Supabase encrypts PostgreSQL database storage volumes and backups at rest using provider-managed AES-256 (`https://supabase.com/docs/guides/security`, retrieved `2026-12-12`).
   - **Retention and purge (CLO ruling 2026-12-12, Art. 30 PA-41):** 12 months from `created_at` (or earlier upon partner onboarding completion or Art. 17 erasure request to `<legal@jikigai.com>`). Purged via periodic manual operator service-role SQL purge (at least quarterly) during low-volume beta; **mandatory automation trigger:** implement an automated purge (`pg_cron` or scheduled Inngest cron) before the earliest row reaches 12 months of age OR volume exceeds 50 applications/month, whichever comes first.

5. **Fixed-text zero-PII ops notice (`apps/web-platform/server/ops-notice.ts`):**
   - Sends `"1 new Beta Tester application"` via the existing `getResend()` client (`server/notifications.ts`) to `OPS_EMAIL_TO` (default `ops@jikigai.com`), following AP-005 (email for ops, never Discord).
   - Isolated from cron modules so importing it pulls in neither Inngest nor Octokit.
   - Awaited inside `try/catch`; failures report the Resend error code via `warnSilentFallback` and never alter the applicant's `303 /apply/received/` redirect.

## Alternatives Considered

- **Buttondown-only storage:** Rejected. Application answers (company stage, MRR band, hosting, free-text trigger) are pre-contractual screening data under Art. 6(1)(b), not newsletter consent data, and would sit inside a US marketing vendor without EU residency or structured querying.
- **Hosted form vendor (Tally, Typeform):** Rejected. Introduces a new third-party sub-processor, new Art. 28 DPA + Chapter V transfer obligations, and external embed/CSP surface for a single form.
- **`mailto:` link:** Rejected. Provides no structured qualification bands, no regulated-data early screening, and poor mobile conversion.
- **Adding `/api/apply` to `EXEMPT_ROUTES` in `csrf-coverage.test.ts`:** Rejected. Would strip origin validation from the route altogether instead of enforcing an explicit `https://soleur.ai` origin allow-list.

## Consequences

- **Positive:** Zero new sub-processors; zero PII in redirects, logs, Sentry, or ops emails; non-JS form compatibility guaranteed; strict separation between `PRODUCTION_ORIGINS` and cross-origin form intake; contract drift caught in CI.
- **Residual risks / trade-offs:** Supabase Studio remains the triage UI until volume or team size hits the revisit trigger (~20 apps/week or a second reviewer); periodic manual quarterly purge is acceptable during low-volume beta until the 12-month / 50-apps-per-month automation trigger fires; in-memory per-instance `SlidingWindowCounter` resets on container restart (same trade-off as `/api/waitlist`); omitting `ip_address` on `/api/apply` Buttondown calls (intentional data minimization per CTO Ruling 1 / PA-6) means Buttondown scores the Hetzner server IP (~0.6), so if Buttondown re-escalates `auditing_mode` to aggressive (`WEB-PLATFORM-2F` class), optional opt-ins degrade silently to Sentry `op=buttondown` warnings (`code: buttondown_400`) without affecting application storage or the applicant's `303 /apply/received/` redirect.

## Amendment (2026-12-14, #14090)

1. **Early `regulated_data === "yes"` short-circuit:** `handleApplyPost()` in `apps/web-platform/app/api/apply/apply.ts` executes in strict order: rate limit → bounded body parse → active honeypot check → structural pre-checks (`KNOWN_FIELD_NAMES` unknown-key check and `\u0000` NUL-byte check) → early `regulated_data === "yes"` short-circuit → full `validateFields()`. On `regulated_data === "yes"`, the other 11 application fields are ignored (supporting regulated-first UI where Steps 1–3 are hidden and disabled); `beta_updates_opt_in` is allow-list validated, `email` is validated ONLY when `beta_updates_opt_in` is checked (forwarding to Buttondown `"regulated-waitlist"` with `omitIp: true`, or returning `303 /apply/error/` with a PII-free `op="validate"` warning), zero DB insert and zero ops notice occur, and the handler redirects `303 /apply/not-a-fit/`.
2. **Two-PR additive-first honeypot rename (`url` → `sol_b7k2`):** Because `name="url"` sat adjacent to `product_url` (`autocomplete="url"`) and risked browser autofill false positives, the honeypot migrates to opaque `sol_b7k2` across two PRs per Decision §3 above:
   - **PR 1 (`app.soleur.ai` deployed first):** keeps `"honeypotField": "url"` and adds `"acceptedHoneypotFields": ["url", "sol_b7k2"]` so both live `soleur.ai` (`url`) and the upcoming `soleur.ai` cutover (`sol_b7k2`) are accepted and checked during the deploy window.
   - **PR 2 (`soleur.ai` cutover after PR 1 is live):** switches `soleur.ai` forms to `sol_b7k2`, updates `"honeypotField": "sol_b7k2"`, removes `acceptedHoneypotFields`, and sets `"retiredHoneypotFields": ["url"]` (retained in `KNOWN_FIELD_NAMES` and silently ignored so stale pre-cutover tabs neither hit `unknown_field` nor suffer autofill honeypot drops).
