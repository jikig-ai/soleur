# Guard 1 mutation and harness proof (Wave 2b, Ref #13980)

Suite: `plugins/soleur/test/segment-b-positioning-guard.test.ts`.
Run on 2026-12-13 against the branch `feat-segment-b-wave-2b-site-rewrite` at `611cce59aa` + the KB commit after it.

Method: each row edits one source file in the worktree, rebuilds the site into a fresh directory
(`SOLEUR_DOCS_OFFLINE=1 npx @11ty/eleventy --output=<dir>`), runs the suite with
`SOLEUR_DOCS_SITE_DIR=<dir>`, records the exit code and the rule that fired, then restores the file
with `git restore --source=HEAD`. `git status --short` was empty after the last row. Row 3 scans an
empty directory; row 9 needs no build (the distribution arm reads the knowledge base).

Baseline before and after the matrix: whole suite green (rc 0). Across the guard and the form
contract suite: 40 pass, 0 fail.

## Mutation matrix

| # | Edit | Expected | rc | Rule that fired (first evidence line) |
|---|------|----------|----|---------------------------------------|
| 1 | `_includes/base.njk` JSON-LD Offer `"price": "0"` -> `"49"` | RED | 1 | `[jsonld-priced-offer] index.html: Offer.price=49` |
| 2 | Getting-started FAQ answer gains "The hosted plan is $49/month." | RED | 1 | `[retired-tier-price]` and `[soleur-recurring-price] getting-started/index.html` |
| 3 | Build-output directory pointed at an empty directory | RED | 1 | Required-page identity test failed; vision-marker test failed |
| 4 | `/` compliant; `/about/` gains "Soleur is a fully autonomous engineering team." | RED | 1 | `[fully-autonomous] about/index.html` |
| 5 | `data-phase2-vision` removed from `/company-as-a-service/` | RED | 1 | `[caas-as-current-offer] company-as-a-service/index.html` plus the vision-marker test |
| 6 | New post dated 2026-12-14: "Soleur is the Company-as-a-Service platform." | RED | 1 | `[caas-as-current-offer] blog/mutation-row-6/index.html` |
| 7 | `site.json` `description` prefixed with "Stop hiring." | RED | 1 | `[stop-hiring]` on every page's meta (glossary, goal-primitive, …) |
| 8 | `https://app.soleur.ai` removed from CSP `form-action` in `_includes/base.njk` | RED | 1 | `[csp-form-action-app]` on every page |
| 9 | Distribution file, `publish_date: 2026-12-14`, `status: draft`, "Stop hiring. Start delegating." | RED | 1 | `[stop-hiring] distribution-content/zz-mutation-row-9.md` |

## Harness rows

| # | Edit | Expected | Result |
|---|------|----------|--------|
| H1 | `jsonLdBlocks()` made to return no blocks, then the priced-Offer fixture run (`-t H1`) | fixture RED | rc 1: `Expected to contain: "jsonld-priced-offer"`, `Received: []`. A first attempt inserted the stub at the wrong brace and failed with a syntax error; it was not counted, and the row was re-driven. |
| H2 | "Escalation runs in business hours, not 24/7" | PASS | Green in the baseline run; the same test's positive arm ("on call 24/7") is red |
| H3 | Pre-cutoff comparison post quoting a competitor's $49 price | PASS | Green in the baseline run; the same HTML re-dated to the cutoff is no longer exempt |
| H4 | The suite exits non-zero when it scans 0 files | RED | Row 3: whole-suite rc 1 (the harness test proves the empty scan returns 0 files, the identity test turns it red) |

## Registration

The suite is a `*.test.ts` file under `plugins/soleur/test/`, so `scripts/test-all.sh` runs it via
`run_suite "plugins/soleur" bun test plugins/soleur/` in the bun shard. `scripts/lint-orphan-test-suites.sh`
tracks `*.test.sh` registrations only, so it needs no entry. Without `SOLEUR_DOCS_SITE_DIR` the suite
builds the site into a temporary directory itself.

## Known exemption to follow up

`legal/` pages are exempt from the claim and Company-as-a-Service rules only (the price, JSON-LD and
CSP rules still apply), because the legal documents describe the product as Company-as-a-Service and
changing them is a CLO-reviewed edit. Follow-up issue: see the PR body.
