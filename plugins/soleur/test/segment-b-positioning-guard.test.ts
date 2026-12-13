// Guard 1 — Segment B positioning guard (Wave 2b, Ref #13980).
//
// PROPERTY. No page the soleur.ai build publishes after the Wave 2b merge states a
// Soleur price, carries a priced Offer in JSON-LD, presents Company-as-a-Service as
// Soleur's current offer outside the Phase 2+ vision pages, or makes a banned claim;
// and the built CSP `form-action` keeps https://app.soleur.ai (the Beta Tester form
// posts there and Chrome checks form-action across the 303 back to soleur.ai).
//
// ASSEMBLY. The chokepoint is the Eleventy OUTPUT, not the sources: every rendered
// .html file plus llms.txt, read as visible text + <meta> description/title
// attributes + every JSON-LD string value. Scanning output covers text injected by
// _data/*.js, site.json, _includes/*.njk and page frontmatter alike.
//   - Vision pages (/vision/, /company-as-a-service/, /agents/, /skills/) are exempt
//     from the Company-as-a-Service and banned-claim rules ONLY while they carry a live
//     `data-phase2-vision` banner (outside comments/templates, not hidden, saying
//     "Phase 2+ vision" and linking /ai-cto/). The price and JSON-LD rules apply everywhere.
//   - Blog posts are in scope when their BlogPosting `datePublished` is on or after
//     CUTOFF; older posts are dated records (they may quote competitor prices).
//   - Second input (not published by the build): knowledge-base/marketing/
//     distribution-content/*.md with publish_date >= CUTOFF and status != parked, and
//     the blockquoted template bodies of knowledge-base/sales/segment-b-outreach-templates.md.
//   - The required pages (/, /pricing/, /about/, /ai-cto/, /llms.txt) are asserted by
//     IDENTITY, so an empty or wrong build directory goes red rather than vacuously green.
//
// OWNERSHIP. Guard 1 owns the Soleur-price, priced-Offer and banned-claim rules; the
// takedown's duplicate price pins in seo-aeo-drift-guard.test.ts were removed in the same
// PR. seo-aeo keeps orderability (availability/BuyAction), the homepage's single free
// Offer, and the #9579 hosted-claims copy rules; apply-form-contract.test.ts owns the form. The banned list lives HERE;
// knowledge-base/marketing/brand-guide.md §Banned claims is its human-readable copy.
// No cross-check between the two: one diff could edit both, so it would prove nothing.
//
// Mutation matrix + harness rows driven during development are recorded in
// knowledge-base/project/specs/archive/20261213-123015-feat-segment-b-icp-mvp-realignment/guard-1-mutations.md.
//
// Build: lib/built-site.ts, one build per test process shared with seo-aeo and the form
// contract. SEO_AEO_SKIP_BUILD=1 reuses _site/ at the repo root; SOLEUR_DOCS_SITE_DIR points
// the scan at an arbitrary directory (mutation row 3 proves an empty build is red).
//
// Blind spot: the CSP check reads the built <meta> (base.njk is the only CSP source today).
// A CSP header added later at Cloudflare would also be enforced and this guard would not see it.

import { describe, test, expect, beforeAll } from "bun:test";
import { resolve, join, relative } from "path";
import { existsSync, readFileSync, readdirSync, statSync, mkdtempSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { attributeTexts, builtSite, ldBodies, REPO_ROOT, tagAttrs } from "./lib/built-site";
import { decodeEntities, sentencesOf, tagsOf, visibleText, withoutInert } from "./lib/visible-text";

/** Wave 2b merge date. Blog posts and distribution content dated on/after it are in scope. */
export const CUTOFF = "2026-12-13";
const DIST_DIR = resolve(REPO_ROOT, "knowledge-base/marketing/distribution-content");
const OUTREACH = resolve(REPO_ROOT, "knowledge-base/sales/segment-b-outreach-templates.md");

const REQUIRED_PAGES = ["index.html", "pricing/index.html", "about/index.html", "ai-cto/index.html", "llms.txt"];
const VISION_PAGES = new Set([
  "vision/index.html",
  "company-as-a-service/index.html",
  "agents/index.html",
  "skills/index.html",
]);
const VISION_MARKER = "data-phase2-vision";
/**
 * Legal documents are contractual records: their product description changes only through
 * the CLO-gated legal-doc process (docs/legal/** cross-document gate), not a marketing
 * rewrite. They stay in scope for the price, JSON-LD and CSP rules; only the CaaS and
 * banned-claim rules skip them. Follow-up to realign their product description: see
 * knowledge-base/project/specs/archive/20261213-123015-feat-segment-b-icp-mvp-realignment/guard-1-mutations.md.
 */
const LEGAL_PREFIX = "legal/";

// -- the rules -------------------------------------------------------------

type Rule = { id: string; re: RegExp; negatable?: boolean };

/** Banned claims (brand guide §Banned claims). Case-insensitive, matched per sentence. */
export const BANNED: Rule[] = [
  { id: "fully-autonomous", re: /\bfully[\s-]+autonomous/i },
  { id: "24-7", re: /\b24\s*\/\s*7\b/i, negatable: true },
  { id: "replace-your-cto", re: /\breplaces?\s+(?:your|a|the)\s+(?:\w+\s+)?CTO\b/i },
  { id: "automatic-rollback", re: /\bautomatic(?:ally)?\s+roll[\s-]?backs?\b/i },
  {
    id: "compliance-claim",
    re: /\b(?:SOC\s?2|ISO\s?27001|HIPAA|PCI[\s-]?DSS|GDPR)[\s-]+(?:compliant|certified|certification|ready)\b|\bSOC\s?2\s+Type\s+(?:I|II|1|2)\b/i,
  },
  { id: "secures", re: /\bsecures\b/i },
  { id: "runs-your", re: /\bruns\s+your\b/i },
  { id: "billion-dollar", re: /\bbillion[\s-]+dollar\b/i },
  { id: "stop-hiring", re: /\bstop\s+hiring\b/i },
  { id: "8-departments", re: /\b(?:8|eight)\s+(?:business\s+)?departments\b/i },
  { id: "60-agents", re: /\b60\+\s*(?:AI\s+)?(?:agents|specialists)\b/i },
];

/** Company-as-a-Service presented as Soleur's CURRENT offer (outside marked vision pages). */
const CAAS_TERM = String.raw`company[\s-]+as[\s-]+a[\s-]+service`;
export const CAAS_OFFER: RegExp[] = [
  new RegExp(String.raw`\bSoleur\b[^.!?]{0,60}\b${CAAS_TERM}\b`, "i"),
  new RegExp(String.raw`\bthe\s+${CAAS_TERM}\s+platform\b`, "i"),
  new RegExp(String.raw`\b${CAAS_TERM}\s+for\s+solo\s+founders\b`, "i"),
];
const CAAS_ANY = new RegExp(String.raw`\b${CAAS_TERM}\b`, "i");

/** Soleur price statements. */
const MONEY = String.raw`(?:[$€£]\s?\d[\d,.]*\s*[kKmM]?|\b(?:USD|EUR|GBP)\s?\d[\d,.]*|\d[\d,.]*\s*(?:USD|EUR|dollars|euros))`;
const RECURRING = String.raw`(?:\s*\/\s*(?:mo|month|yr|year|seat|user)\b|\s+(?:per|a|each)\s+(?:month|year|seat|user)\b|\s+monthly\b)`;
export const PRICE_RULES: Rule[] = [
  // The retired public tiers, anywhere in scope.
  { id: "retired-tier-price", re: /[$€]\s?(?:49|149|499)(?![\d,.]*\d)/ },
  { id: "founder-pricing", re: /\bfounder[\s-]+pric(?:e|es|ing)\b/i },
];
const RECURRING_PRICE = new RegExp(MONEY + RECURRING, "i");
const ANY_MONEY = new RegExp(MONEY, "gi");
const SOLEUR_OFFER_NOUN = /\b(?:Soleur|hosted|plans?|tiers?|subscription|Beta Tester|our price|we charge)\b/i;
const NOT_OUR_PRICE = /\b(?:MRR|revenue|salary|total comp|hire|hiring cost|agency|agencies|freelancer|contractor|fractional|full-time)\b/i;

const NEGATION = /\b(?:not|no|never|isn't|aren't|without|nor)\b[^.!?]{0,12}$/i;
const BANNED_G = BANNED.map((r) => ({ ...r, g: new RegExp(r.re.source, r.re.flags.includes("g") ? r.re.flags : r.re.flags + "g") }));

/** A money amount other than zero ("$0", "€0.00" are the free offer). */
function nonZeroMoney(s: string): boolean {
  return [...s.matchAll(ANY_MONEY)].some((m) => /[1-9]/.test(m[0]));
}

export type Violation = { where: string; rule: string; text: string };


/** Every `<script type="application/ld+json">` block, parsed. Unparseable blocks are a violation. */
export function jsonLdBlocks(html: string): { parsed: unknown[]; errors: string[] } {
  const parsed: unknown[] = [];
  const errors: string[] = [];
  for (const body of ldBodies(html)) {
    try {
      parsed.push(JSON.parse(body));
    } catch (e) {
      errors.push(String(e).slice(0, 120));
    }
  }
  return { parsed, errors };
}

function walkJson(node: unknown, visit: (o: Record<string, unknown>) => void, strings: string[]): void {
  if (typeof node === "string") {
    strings.push(node);
  } else if (Array.isArray(node)) {
    for (const n of node) walkJson(n, visit, strings);
  } else if (node && typeof node === "object") {
    visit(node as Record<string, unknown>);
    for (const v of Object.values(node)) walkJson(v, visit, strings);
  }
}

function isZero(v: unknown): boolean {
  return v === 0 || v === "0" || v === "0.00" || v === "0.0";
}

/** Price + claim rules over one text unit (already split into sentences). */
export function scanSentences(
  sentences: string[],
  where: string,
  opts: { claims: boolean; caasAny: boolean },
): Violation[] {
  const out: Violation[] = [];
  for (const s of sentences) {
    for (const r of PRICE_RULES) if (r.re.test(s)) out.push({ where, rule: r.id, text: s });
    // Any non-zero amount next to a Soleur offer noun is a Soleur price, recurring or not
    // ("Beta Tester seats are $500", "EUR 2,000 hosted onboarding"). MRR bands, hire costs and
    // agency fees are the founder's numbers, not ours.
    if (nonZeroMoney(s) && SOLEUR_OFFER_NOUN.test(s) && !NOT_OUR_PRICE.test(s)) {
      out.push({ where, rule: RECURRING_PRICE.test(s) ? "soleur-recurring-price" : "soleur-price", text: s });
    }
    if (!opts.claims) continue;
    for (const { g, negatable, id } of BANNED_G) {
      g.lastIndex = 0;
      let m: RegExpExecArray | null;
      while ((m = g.exec(s))) {
        if (negatable && NEGATION.test(s.slice(0, m.index))) continue;
        out.push({ where, rule: id, text: s });
        break;
      }
    }
    if (opts.caasAny ? CAAS_ANY.test(s) : CAAS_OFFER.some((re) => re.test(s))) {
      out.push({ where, rule: "caas-as-current-offer", text: s });
    }
  }
  return out;
}

/**
 * Why a page's Phase 2+ banner does not count, or null when it does: the marker must sit on a
 * live element (not inside a comment/template/script, no `hidden`, no inline display:none or
 * visibility:hidden) whose own text says "Phase 2+ vision" and whose markup links /ai-cto/.
 * The site-wide footer also links /ai-cto/, so the link is checked inside the banner only.
 */
export function visionBannerIssue(html: string): string | null {
  const live = withoutInert(html);
  const tags = tagsOf(live);
  const at = tags.findIndex((t) => !t.raw.startsWith("</") && tagAttrs(t.raw).has(VISION_MARKER));
  if (at === -1) return `no live ${VISION_MARKER} element`;
  const open = tags[at];
  const a = tagAttrs(open.raw);
  if (a.has("hidden") || /display\s*:\s*none|visibility\s*:\s*hidden/i.test(a.get("style") ?? "")) {
    return `${VISION_MARKER} element is hidden`;
  }
  const name = (open.raw.match(/^<\s*([a-zA-Z][a-zA-Z0-9]*)/)?.[1] ?? "").toLowerCase();
  const end = live.indexOf(`</${name}>`, open.index);
  const inner = live.slice(open.index + open.raw.length, end === -1 ? live.length : end);
  if (!/Phase 2\+ vision/i.test(visibleText(inner))) return `${VISION_MARKER} element does not say "Phase 2+ vision"`;
  if (!/href=["']\/ai-cto\/["']/.test(inner)) return `${VISION_MARKER} element does not link /ai-cto/`;
  return null;
}

/** Every text surface of one built HTML page: visible text, crawler-read attributes, JSON-LD strings. */
export function scanHtmlPage(html: string, rel: string, datedRecord: Set<string> = new Set()): Violation[] {
  const out: Violation[] = [];
  const isVision = VISION_PAGES.has(rel);
  const marked = isVision && visionBannerIssue(html) === null;
  const claims = !marked && !rel.startsWith(LEGAL_PREFIX);
  // A vision page that lost its marker may not mention CaaS at all (mutation row 5).
  const caasAny = isVision && !marked;

  const units: string[] = [];
  units.push(...sentencesOf(visibleText(withoutInert(html))));
  // og:image / twitter:image values are URLs, not copy (an image slug is not a claim).
  for (const t of attributeTexts(withoutInert(html))) if (!/^(?:https?:)?\/\S*$/.test(t.trim())) units.push(...sentencesOf(t));
  const { parsed, errors } = jsonLdBlocks(html);
  for (const e of errors) out.push({ where: rel, rule: "jsonld-unparseable", text: e });
  for (const block of parsed) {
    const strings: string[] = [];
    walkJson(
      block,
      (o) => {
        const type = ([] as unknown[]).concat(o["@type"] ?? []).map(String);
        if (type.some((t) => /Offer|PriceSpecification/.test(t))) {
          for (const k of ["price", "lowPrice", "highPrice", "minPrice", "maxPrice"]) {
            if (k in o && !isZero(o[k])) {
              out.push({ where: rel, rule: "jsonld-priced-offer", text: `${type.join(",")}.${k}=${String(o[k])}` });
            }
          }
          if ("priceSpecification" in o) {
            out.push({ where: rel, rule: "jsonld-priced-offer", text: `${type.join(",")}.priceSpecification` });
          }
        }
      },
      strings,
    );
    for (const s of strings) units.push(...sentencesOf(s));
  }
  // A pre-cutoff post's own title/description quoted verbatim (blog index cards,
  // related-post rails) is the dated record, not new copy.
  const fresh = units.filter((u) => !datedRecord.has(normalize(u)));
  out.push(...scanSentences(fresh, rel, { claims, caasAny }));
  return out;
}

function normalize(s: string): string {
  return s.replace(/\s+/g, " ").trim().toLowerCase();
}

/** Title, H1 and meta description sentences of a built pre-cutoff post. */
export function datedRecordSentences(html: string): string[] {
  const out: string[] = [];
  const h = html.match(/<h1[^>]*>([\s\S]*?)<\/h1>/i);
  if (h) out.push(...sentencesOf(visibleText(h[1])));
  const t = html.match(/<title>([\s\S]*?)<\/title>/i);
  if (t) out.push(...sentencesOf(decodeEntities(t[1])));
  for (const tag of tagsOf(html)) {
    if (!/^<meta\b/i.test(tag.raw)) continue;
    const a = tagAttrs(tag.raw);
    const key = (a.get("name") ?? a.get("property") ?? "").toLowerCase();
    if (/(?:description|title)$/.test(key)) out.push(...sentencesOf(decodeEntities(a.get("content") ?? "")));
  }
  return out.map(normalize);
}

/** The CSP meta's form-action must keep 'self' and https://app.soleur.ai. */
export function cspViolations(html: string, rel: string): Violation[] {
  const m = html.match(/<meta http-equiv="Content-Security-Policy" content="([^"]*)"/);
  if (!m) return [{ where: rel, rule: "csp-missing", text: "no CSP meta" }];
  const fa = m[1].split(";").map((d) => d.trim()).find((d) => d.startsWith("form-action"));
  const tokens = (fa ?? "").split(/\s+/);
  const out: Violation[] = [];
  if (!tokens.includes("https://app.soleur.ai")) out.push({ where: rel, rule: "csp-form-action-app", text: fa ?? "(none)" });
  if (!tokens.includes("'self'")) out.push({ where: rel, rule: "csp-form-action-self", text: fa ?? "(none)" });
  return out;
}

function frontmatter(md: string): Record<string, string> {
  const m = md.match(/^---\n([\s\S]*?)\n---/);
  const out: Record<string, string> = {};
  if (!m) return out;
  for (const line of m[1].split("\n")) {
    const kv = line.match(/^([A-Za-z_]+):\s*(.*)$/);
    if (kv) out[kv[1]] = kv[2].replace(/^["']|["']$/g, "").trim();
  }
  return out;
}

/** Markdown → sentences, with fenced code dropped (kept simple: these files are prose). */
function mdSentences(md: string): string[] {
  const body = md.replace(/^---\n[\s\S]*?\n---/, "").replace(/```[\s\S]*?```/g, "");
  return sentencesOf(body.replace(/\n{2,}/g, "\u0001").replace(/^#+\s.*$/gm, (h) => h + "\u0001"));
}

export function scanDistribution(dir: string, cutoff: string): { scanned: string[]; violations: Violation[] } {
  const scanned: string[] = [];
  const violations: Violation[] = [];
  if (!existsSync(dir)) return { scanned, violations };
  for (const f of readdirSync(dir).filter((x) => x.endsWith(".md")).sort()) {
    const md = readFileSync(join(dir, f), "utf8");
    const fm = frontmatter(md);
    const date = (fm.publish_date ?? "").slice(0, 10);
    const status = (fm.status ?? "").split(/\s/)[0];
    if (!date || date < cutoff || status === "parked") continue;
    scanned.push(f);
    violations.push(...scanSentences(mdSentences(md), `distribution-content/${f}`, { claims: true, caasAny: false }));
  }
  return { scanned, violations };
}

export function scanOutreach(path: string): { blocks: number; violations: Violation[] } {
  const md = readFileSync(path, "utf8");
  // Only the template bodies (blockquotes) are sendable copy; the guardrails section
  // below them quotes the banned list on purpose.
  const quoted = md
    .split("\n")
    .map((l) => (/^>\s?/.test(l) ? l.replace(/^>\s?/, "") : "\u0001"))
    .join("\n");
  const sentences = sentencesOf(quoted.replace(/`/g, ""));
  return {
    blocks: sentences.length,
    violations: scanSentences(sentences, "sales/segment-b-outreach-templates.md", { claims: true, caasAny: false }),
  };
}

function walkFiles(dir: string, out: string[] = []): string[] {
  for (const name of readdirSync(dir)) {
    const abs = join(dir, name);
    if (statSync(abs).isDirectory()) walkFiles(abs, out);
    else out.push(abs);
  }
  return out;
}

/** Built blog post dated before the cutoff → a dated record, out of scope. */
function isPreCutoffPost(rel: string, html: string): boolean {
  if (!rel.startsWith("blog/")) return false;
  const m = html.match(/"datePublished":\s*"(\d{4}-\d{2}-\d{2})/);
  return !!m && m[1] < CUTOFF;
}

export function scanSite(site: string): { scanned: string[]; violations: Violation[] } {
  const scanned: string[] = [];
  const violations: Violation[] = [];
  if (!existsSync(site)) return { scanned, violations };
  const files = walkFiles(site);
  const datedRecord = new Set<string>();
  for (const abs of files) {
    const rel = relative(site, abs).split("\\").join("/");
    if (!rel.endsWith(".html")) continue;
    const html = readFileSync(abs, "utf8");
    if (isPreCutoffPost(rel, html)) for (const s of datedRecordSentences(html)) datedRecord.add(s);
  }
  for (const abs of files) {
    const rel = relative(site, abs).split("\\").join("/");
    if (rel === "llms.txt") {
      scanned.push(rel);
      const txt = readFileSync(abs, "utf8");
      violations.push(
        ...scanSentences(sentencesOf(txt.replace(/\n/g, "\u0001")), rel, { claims: true, caasAny: false }),
      );
      continue;
    }
    if (!rel.endsWith(".html")) continue;
    const html = readFileSync(abs, "utf8");
    if (isPreCutoffPost(rel, html)) continue;
    scanned.push(rel);
    violations.push(...scanHtmlPage(html, rel, datedRecord), ...cspViolations(html, rel));
  }
  return { scanned, violations };
}

function report(v: Violation[]): string {
  return v
    .slice(0, 40)
    .map((x) => `  [${x.rule}] ${x.where}: ${x.text.slice(0, 160)}`)
    .join("\n");
}

// -- build -----------------------------------------------------------------

let SITE: string;

beforeAll(() => {
  SITE = builtSite();
}, 60_000);

// -- the guard -------------------------------------------------------------

describe("Guard 1: Segment B positioning over the built site", () => {
  test("required pages exist by identity (an empty build is red, never vacuously green)", () => {
    const { scanned } = scanSite(SITE);
    expect(scanned.length, "the guard scanned 0 files").toBeGreaterThan(0);
    for (const p of REQUIRED_PAGES) expect(scanned, `required page ${p} not scanned`).toContain(p);
  });

  test("no published page states a Soleur price, carries a priced Offer, presents CaaS as the offer, or makes a banned claim; CSP form-action keeps app.soleur.ai", () => {
    const { violations } = scanSite(SITE);
    expect(violations, `\n${report(violations)}\n`).toEqual([]);
  });

  test("vision pages carry a live Phase 2+ banner that links to /ai-cto/", () => {
    for (const p of VISION_PAGES) {
      const html = readFileSync(join(SITE, p), "utf8");
      expect(visionBannerIssue(html), `${p}: banner does not count`).toBeNull();
    }
  });

  test("distribution content dated on/after the cutoff (not parked) is clean", () => {
    const { violations } = scanDistribution(DIST_DIR, CUTOFF);
    expect(violations, `\n${report(violations)}\n`).toEqual([]);
  });

  test("Segment B outreach template bodies are clean", () => {
    const { blocks, violations } = scanOutreach(OUTREACH);
    expect(blocks, "no blockquoted template bodies found").toBeGreaterThan(0);
    expect(violations, `\n${report(violations)}\n`).toEqual([]);
  });
});

// -- harness rows: the scanner itself ---------------------------------------

const page = (body: string, head = "") =>
  `<!DOCTYPE html><html><head>${head}<meta http-equiv="Content-Security-Policy" content="default-src 'self'; form-action 'self' https://app.soleur.ai https://buttondown.com;"></head><body><main>${body}</main></body></html>`;

describe("Guard 1 harness", () => {
  test("H1: a priced Offer reached ONLY through JSON-LD extraction is red", () => {
    const html = page(
      "<p>Nothing priced in the visible text.</p>",
      `<script type="application/ld+json">{"@context":"https://schema.org","@type":"SoftwareApplication","name":"X","offers":[{"@type":"Offer","price":"49","priceCurrency":"USD"}]}</script>`,
    );
    const rules = scanHtmlPage(html, "index.html").map((v) => v.rule);
    expect(rules).toContain("jsonld-priced-offer");
    // and the free self-hosted offer stays allowed
    const free = page("", `<script type="application/ld+json">{"@type":"Offer","price":"0"}</script>`);
    expect(scanHtmlPage(free, "index.html")).toEqual([]);
  });

  test("H2 must-PASS: a negated 24/7 mention", () => {
    expect(scanHtmlPage(page("<p>Escalation runs in business hours, not 24/7.</p>"), "ai-cto/index.html")).toEqual([]);
    expect(scanHtmlPage(page("<p>Our team is on call 24/7.</p>"), "ai-cto/index.html").map((v) => v.rule)).toContain("24-7");
  });

  test("H3 must-PASS: a pre-cutoff comparison post quoting a competitor's $49 price", () => {
    const html = `${page("<p>Polsia costs $49/month.</p>")}<script type="application/ld+json">{"@type":"BlogPosting","datePublished":"2026-03-26"}</script>`;
    expect(isPreCutoffPost("blog/soleur-vs-polsia/index.html", html)).toBe(true);
    const after = html.replace("2026-03-26", CUTOFF);
    expect(isPreCutoffPost("blog/soleur-vs-polsia/index.html", after)).toBe(false);
  });

  test("distribution scanner: a post-cutoff unparked file is scanned and red; parked and pre-cutoff files are skipped", () => {
    const dir = mkdtempSync(join(tmpdir(), "segment-b-dist-"));
    try {
      const md = (date: string, status: string, body: string) =>
        `---\npublish_date: "${date}"\nstatus: ${status}\n---\n\n${body}\n`;
      writeFileSync(join(dir, "a-new.md"), md(CUTOFF, "scheduled", "Stop hiring. Start delegating."));
      writeFileSync(join(dir, "b-parked.md"), md(CUTOFF, "parked", "Stop hiring."));
      writeFileSync(join(dir, "c-old.md"), md("2026-11-01", "published", "Stop hiring."));
      const { scanned, violations } = scanDistribution(dir, CUTOFF);
      expect(scanned).toEqual(["a-new.md"]);
      expect(violations.map((v) => v.rule)).toEqual(["stop-hiring"]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("H4: scanning an empty directory scans 0 files (the identity test above turns that red)", () => {
    const empty = mkdtempSync(join(tmpdir(), "segment-b-empty-"));
    try {
      expect(scanSite(empty).scanned).toEqual([]);
    } finally {
      rmSync(empty, { recursive: true, force: true });
    }
  });

  test("rule fixtures: each banned claim, CaaS-as-offer and price shape is red; MRR bands and hire costs are not prices", () => {
    const red = (s: string) => scanSentences([s], "x", { claims: true, caasAny: false }).map((v) => v.rule);
    expect(red("Soleur is fully autonomous.")).toContain("fully-autonomous");
    expect(red("Soleur will replace your CTO.")).toContain("replace-your-cto");
    expect(red("Bad deploys get automatic rollback.")).toContain("automatic-rollback");
    expect(red("We are SOC 2 compliant.")).toContain("compliance-claim");
    expect(red("An AI CTO that secures your SaaS.")).toContain("secures");
    expect(red("Soleur runs your company.")).toContain("runs-your");
    expect(red("Build a billion-dollar company alone.")).toContain("billion-dollar");
    expect(red("Stop hiring. Start delegating.")).toContain("stop-hiring");
    expect(red("AI agents across 8 departments.")).toContain("8-departments");
    expect(red("60+ agents at your command.")).toContain("60-agents");
    expect(red("Soleur is the Company-as-a-Service platform.")).toContain("caas-as-current-offer");
    expect(red("Hosted plans start at $99/month.")).toContain("soleur-recurring-price");
    expect(red("Beta Tester seats are $500.")).toContain("soleur-price");
    expect(red("Hosted onboarding is a one-time EUR 2,000.")).toContain("soleur-price");
    expect(red("Hosted onboarding is a one-time €2,000.")).toContain("soleur-price");
    expect(red("The self-hosted plugin is $0.")).toEqual([]);
    expect(red("Get $49/month founder pricing.")).toEqual(expect.arrayContaining(["retired-tier-price", "founder-pricing"]));
    expect(red("Beta: SaaS, pre-revenue to $10K MRR, EU or US.")).toEqual([]);
    expect(red("A fractional CTO costs $18,000/mo.")).toEqual([]);
    expect(red("Company-as-a-Service is the Phase 2+ vision.")).toEqual([]);
  });

  test("CSP rule: removing app.soleur.ai from form-action is red", () => {
    const html = page("").replace(" https://app.soleur.ai", "");
    expect(cspViolations(html, "index.html").map((v) => v.rule)).toContain("csp-form-action-app");
  });

  test("legal pages skip the claim rules but keep the price and JSON-LD rules", () => {
    const body = "<p>Soleur -- Company-as-a-Service Platform. The cookie secures this exchange.</p>";
    expect(scanHtmlPage(page(body), "legal/cookie-policy/index.html")).toEqual([]);
    expect(scanHtmlPage(page(body), "about/index.html").length).toBeGreaterThan(0);
    const priced = page("<p>Plans are $49/month.</p>");
    expect(scanHtmlPage(priced, "legal/terms-and-conditions/index.html").map((v) => v.rule)).toContain("retired-tier-price");
  });

  test("a pre-cutoff post's own title quoted on the blog index is the dated record; new copy is not", () => {
    const post = page("<h1>The One-Person Billion-Dollar Company</h1>");
    const dated = new Set(datedRecordSentences(post));
    const index = page("<h2>The One-Person Billion-Dollar Company</h2><p>Build a billion-dollar company alone.</p>");
    const rules = scanHtmlPage(index, "blog/index.html", dated);
    expect(rules.length).toBe(1);
    expect(rules[0].text).toBe("Build a billion-dollar company alone.");
  });

  test("vision page without the marker may not mention CaaS at all", () => {
    const body = "<h1>Company-as-a-Service</h1><p>A company run by AI departments.</p>";
    expect(scanHtmlPage(page(body), "company-as-a-service/index.html").map((v) => v.rule)).toContain("caas-as-current-offer");
    const banner = (attrs: string, inner = '<p>Phase 2+ vision. <a href="/ai-cto/">Today</a></p>') =>
      `<aside class="vision-banner" data-phase2-vision role="note"${attrs}>${inner}</aside>`;
    expect(scanHtmlPage(page(banner("") + body), "company-as-a-service/index.html")).toEqual([]);
    // The banner only counts while a visitor can see it.
    const rel = "company-as-a-service/index.html";
    const caas = (html: string) => scanHtmlPage(page(html + body), rel).map((v) => v.rule);
    expect(caas(`<!-- ${banner("")} -->`), "commented out").toContain("caas-as-current-offer");
    expect(caas(`<template>${banner("")}</template>`), "inside a template").toContain("caas-as-current-offer");
    expect(caas(banner(" hidden")), "hidden attribute").toContain("caas-as-current-offer");
    expect(caas(banner(' style="display:none"')), "display:none").toContain("caas-as-current-offer");
    expect(caas(`<p>data-phase2-vision</p>`), "marker as text").toContain("caas-as-current-offer");
    expect(caas(banner("", "<p>Phase 2+ vision.</p>")), "no /ai-cto/ link in the banner").toContain("caas-as-current-offer");
    expect(caas(banner("", '<p><a href="/ai-cto/">Today</a></p>')), "no Phase 2+ wording").toContain("caas-as-current-offer");
  });

  test("JSON-LD written with extra attributes or single quotes is still scanned", () => {
    const priced = `{"@type":"Offer","price":"49"}`;
    for (const tag of [`<script type='application/ld+json'>`, `<script id="x" type="application/ld+json" nonce="n">`]) {
      const rules = scanHtmlPage(page("", `${tag}${priced}</script>`), "index.html").map((v) => v.rule);
      expect(rules, tag).toContain("jsonld-priced-offer");
    }
  });

  test("crawler-read attributes are scanned: og/twitter content, alt, aria-label, title", () => {
    const rules = (html: string) => scanHtmlPage(html, "about/index.html").map((v) => v.rule);
    expect(rules(page("", `<meta property="og:description" content="Soleur runs your company.">`))).toContain("runs-your");
    expect(rules(page(`<img src="x.png" alt="An AI CTO that secures your SaaS.">`))).toContain("secures");
    expect(rules(page(`<a href="/" aria-label="Stop hiring.">Home</a>`))).toContain("stop-hiring");
    expect(rules(page("", `<meta name="viewport" content="Soleur runs your company.">`)), "non-text meta is not copy").toEqual([]);
  });
});
