# Wave 2b local verification record (Ref #13980)

Run on 2026-12-13 on branch `feat-segment-b-wave-2b-site-rewrite`.

| Check | Command | Result |
|-------|---------|--------|
| Docs build | `SOLEUR_DOCS_OFFLINE=1 npx @11ty/eleventy` (`npm run docs:build`) | rc 0 |
| Critical CSS coverage | `node plugins/soleur/docs/scripts/check-critical-css-coverage.mjs` | PASS: 38 above-fold classes, inline CSS 3182 B gzipped |
| Screenshot gate | `screenshot-gate.mjs` against `_site/` on 127.0.0.1:8888 | PASS (23 routes, incl. `/apply/received/`, `/apply/not-a-fit/`, `/apply/error/`) |
| Guard 1 + form contract | `SOLEUR_DOCS_SITE_DIR=_site bun test segment-b-positioning-guard apply-form-contract` | 40 pass, 0 fail |
| Guard 1 mutation and harness rows | see `guard-1-mutations.md` | all rows as expected |
| Docs drift suites | `SEO_AEO_SKIP_BUILD=1 bun test` seo-aeo-drift-guard, marketing-content-drift, jsonld-escaping, harness-claim-parity, redirect-tombstones, docs-agents-data, components | 1820 pass, 0 fail |
| Orphan test lint | `bash scripts/lint-orphan-test-suites.sh` | 950 covered, 0 orphaned |
| Web-platform suites | `npx vitest run` api-apply-route, cron-content-generator, cron-competitive-analysis | 3 files, 121 tests pass |

## Apply form end to end (JS on and off)

Script: [`wave-2b-e2e/apply-e2e.mjs`](./wave-2b-e2e/apply-e2e.mjs). The docs build is served on
127.0.0.1:8080 (a dev-allowed Origin) and the real web-platform app runs locally on port 3000 with
the Doppler `dev` config (dev Supabase project; Resend is unconfigured there, so the ops notice logs a
`resend_unconfigured` warning without blocking the redirect). The page is served with its form action
and CSP `form-action` re-pointed to the local app, plus `https://soleur.ai` (in production `'self'`
is that origin, and `form-action` also governs the post-submit redirect). Playwright does not
intercept a navigation that follows a server 303, so the browser lands on production
`https://soleur.ai/apply/*`; the landed URL proves the app's redirect, and the landing page is then
read from the local build (H1 and `noindex`).

| Flow | JS | Result |
|------|----|--------|
| Valid application -> received | off | PASS (first run of the full script timed out on this first flow before any POST, a cold start; two isolated re-runs passed) |
| Regulated data = yes -> not-a-fit | off | PASS |
| "Something else" with no text -> error (server-side `requiredWhen`) | off | PASS |
| Valid application -> received | on | PASS |
| Regulated data = yes -> not-a-fit | on | PASS |
| Client: `trigger_other` becomes required, inline not-a-fit notice shows on "yes", the empty "Something else" submit never posts | on | PASS |

Every redirect was `303` with no query string. Applications were written to the dev Supabase project
only, with the synthetic address `e2e-wave2b@example.com` and the Buttondown opt-in left unchecked.
