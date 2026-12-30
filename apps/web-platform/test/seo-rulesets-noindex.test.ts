import { describe, test, expect } from "vitest";
import { readFileSync, existsSync } from "node:fs";
import path from "node:path";
import {
  extractResourceBody,
  extractRuleBlocks,
  stripHclComments,
} from "./lib/terraform-hcl-blocks";

// Source-text regression guard for the X-Robots-Tag noindex Transform Rules.
//
// Context (#4575): the `api.soleur.ai` and `deploy.soleur.ai` subdomains were
// reported leaking into the `sc-domain:soleur.ai` Search Console coverage
// report. The fix the issue asks for — an `X-Robots-Tag: noindex` Transform
// Rule at those edges — already shipped via PR #3296 (closed #3297) and lives
// in `apps/web-platform/infra/seo-rulesets.tf` under
// `cloudflare_ruleset.seo_response_headers`. Live `curl -sI` confirms
// `deploy.soleur.ai` returns `x-robots-tag: noindex, nofollow`; the
// `api.soleur.ai` rule is intentionally dormant (DNS-only CNAME bypasses the
// soleur.ai edge — owned by OPEN tracker #3379), but retained so a future
// proxy flip activates it without a code change.
//
// The live `deploy.` noindex was protected by NOTHING in CI before this guard.
// A future refactor of seo-rulesets.tf (e.g., a Bulk-Redirects consolidation,
// already foreshadowed in the file's comments) could silently drop the rewrite
// rule and re-expose `deploy.` to indexing. This test locks both rules in at
// the source level so that regression fails CI instead of shipping silently.
//
// Mirrors the canonical source-text-assertion precedent
// `apps/web-platform/test/github-app-manifest-parity.test.ts` (vitest +
// readFileSync of a committed infra/*.tf, asserts load-bearing literals rather
// than parsing the format — there is no HCL parser in the toolchain).
//
// Ref #4575. Tracker for the api. no-op: #3379.

const REPO_ROOT = path.resolve(__dirname, "../../..");
const TF_PATH = path.join(
  REPO_ROOT,
  "apps/web-platform/infra/seo-rulesets.tf",
);

const RESOURCE_NAME = "seo_response_headers";

/**
 * The resource body extracted from COMMENT-STRIPPED source — a `rules {}`
 * block (or whole resource) wrapped in `/* * /` or `#` comments must not
 * satisfy these pins (#8364 review: raw extraction let a commented-out
 * declaration stay green).
 */
function strippedBody(): string {
  return extractResourceBody(
    stripHclComments(readFileSync(TF_PATH, "utf-8")),
    RESOURCE_NAME,
  );
}

/**
 * Within a resource body, return the `rules { ... }` block whose body carries
 * the given `http.host eq "<host>"` literal. Throws if no matching rule is
 * found so a deleted-rule regression fails loudly rather than passing on an
 * empty string.
 */
function extractRuleBlockForHost(resourceBody: string, host: string): string {
  const match = extractRuleBlocks(resourceBody).find((block) =>
    block.includes(`http.host eq \\"${host}\\"`),
  );
  if (!match) {
    throw new Error(
      `no rules block matching host "${host}" found in ${RESOURCE_NAME}`,
    );
  }
  return match;
}

describe("seo-rulesets.tf X-Robots-Tag noindex guard (#4575)", () => {
  test("seo-rulesets.tf exists and declares the seo_response_headers ruleset", () => {
    expect(existsSync(TF_PATH), `missing ${TF_PATH}`).toBe(true);
    const tf = readFileSync(TF_PATH, "utf-8");
    expect(tf).toContain(`resource "cloudflare_ruleset" "${RESOURCE_NAME}"`);
  });

  // AC1 — both subdomain rules present in source.
  test("deploy.soleur.ai rewrite rule is present in seo_response_headers", () => {
    const body = strippedBody();
    const rule = extractRuleBlockForHost(body, "deploy.soleur.ai");
    expect(rule).toContain(`action`);
    expect(rule).toContain(`"rewrite"`);
    expect(rule).toContain(`X-Robots-Tag`);
  });

  test("api.soleur.ai rewrite rule is present in seo_response_headers (dormant, retained — #3379)", () => {
    const body = strippedBody();
    const rule = extractRuleBlockForHost(body, "api.soleur.ai");
    expect(rule).toContain(`"rewrite"`);
    expect(rule).toContain(`X-Robots-Tag`);
  });

  // GSC "Indexed, though blocked by robots.txt" on https://app.soleur.ai/:
  // app.soleur.ai is the login-gated product host. Its bare URL was indexed
  // despite a robots.txt Disallow (which blocks crawling, not indexing, and
  // prevented Google from seeing any noindex). The fix is a host-wide
  // X-Robots-Tag: noindex, nofollow edge rule (this resource) + allow-crawl in
  // app/robots.ts. app.soleur.ai is proxied (dns.tf cloudflare_record.app
  // proxied = true), so unlike api.soleur.ai this rule fires live.
  test("app.soleur.ai rewrite rule is present in seo_response_headers", () => {
    const body = strippedBody();
    const rule = extractRuleBlockForHost(body, "app.soleur.ai");
    expect(rule).toContain(`action`);
    expect(rule).toContain(`"rewrite"`);
    expect(rule).toContain(`X-Robots-Tag`);
  });

  // AC2 — deploy. rule pins the EXACT live header value `noindex, nofollow`,
  // not just substring `noindex`, so dropping `nofollow` is caught.
  test("deploy.soleur.ai rule sets X-Robots-Tag to exactly 'noindex, nofollow'", () => {
    const body = strippedBody();
    const rule = extractRuleBlockForHost(body, "deploy.soleur.ai");
    // The header value line inside this rule's action_parameters.headers block.
    expect(rule).toMatch(/name\s*=\s*"X-Robots-Tag"/);
    expect(rule).toMatch(/value\s*=\s*"noindex, nofollow"/);
  });

  // #12868 — each per-host deploy hostname gets the same header. Compared with
  // the hostnames dns.tf declares, so a host added there without the header reds.
  test("every per-host deploy hostname carries deploy.'s exact noindex rule", () => {
    const dns = readFileSync(path.join(path.dirname(TF_PATH), "dns.tf"), "utf-8");
    const hosts = [...dns.matchAll(/^\s*name\s*=\s*"(deploy-web-\d+)"/gm)].map(
      (m) => `${m[1]}.soleur.ai`,
    );
    expect(hosts.length).toBeGreaterThanOrEqual(2);
    const body = strippedBody();
    // The exact expression: an `and`, a `ne` or a stray clause matches no host.
    const want = ["deploy.soleur.ai", ...hosts].map((h) => `http.host eq \\"${h}\\"`).join(" or ");
    expect(extractRuleBlockForHost(body, "deploy.soleur.ai")).toContain(`expression  = "(${want})"`);
    for (const host of hosts) {
      const rule = extractRuleBlockForHost(body, host);
      expect(rule).toBe(extractRuleBlockForHost(body, "deploy.soleur.ai"));
    }
  });

  // app.soleur.ai must pin the EXACT value — a future weakening that drops
  // `nofollow` (or otherwise mutates the value) must fail CI, same parity as
  // the deploy/api rules above.
  test("app.soleur.ai rule sets X-Robots-Tag to exactly 'noindex, nofollow'", () => {
    const body = strippedBody();
    const rule = extractRuleBlockForHost(body, "app.soleur.ai");
    expect(rule).toMatch(/name\s*=\s*"X-Robots-Tag"/);
    expect(rule).toMatch(/value\s*=\s*"noindex, nofollow"/);
  });

  test("api.soleur.ai rule sets X-Robots-Tag to exactly 'noindex, nofollow'", () => {
    // Pin the EXACT value, not just substring `noindex`. The api. rule is
    // dormant today (DNS-only CNAME — #3379), but it is retained so a future
    // proxy flip activates it without a code change; if it ever fires it must
    // carry the same `noindex, nofollow` as deploy. A loose `noindex*` match
    // would let the retained rule be silently weakened to a no-snippet-only
    // `noindex` ahead of that flip.
    const body = strippedBody();
    const rule = extractRuleBlockForHost(body, "api.soleur.ai");
    expect(rule).toMatch(/name\s*=\s*"X-Robots-Tag"/);
    expect(rule).toMatch(/value\s*=\s*"noindex, nofollow"/);
  });

  // Every host rewrite rule must stay enabled — a silent `enabled = false` is
  // as bad as a deletion (the header stops firing live).
  test("all subdomain rewrite rules are enabled", () => {
    const body = strippedBody();
    for (const host of ["deploy.soleur.ai", "api.soleur.ai", "app.soleur.ai"]) {
      const rule = extractRuleBlockForHost(body, host);
      expect(rule, `${host} rule must be enabled`).toMatch(/enabled\s*=\s*true/);
    }
  });

  // AC3 — cross-link comments name both the existing tracker (#3379) and this
  // issue (#4575) so the api. no-op rationale stays discoverable. Scope the
  // match to the seo_response_headers resource body (not the whole file) and
  // forbid a trailing digit so `#33790` / `#45751` can't satisfy it — the
  // cross-link must live with the rule rationale, not anywhere in the file.
  test("seo_response_headers comment references both #3379 and #4575 trackers", () => {
    const tf = readFileSync(TF_PATH, "utf-8");
    const body = extractResourceBody(tf, RESOURCE_NAME);
    expect(body).toMatch(/#3379(?!\d)/);
    expect(body).toMatch(/#4575(?!\d)/);
  });
});
