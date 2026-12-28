// Guard 1 — Segment B positioning guard (Wave 2b, Ref #13980).
//
// PROPERTY. No page the soleur.ai build publishes after the Wave 2b merge states a
// Soleur price, carries a priced Offer in JSON-LD or microdata, presents
// Company-as-a-Service as Soleur's current offer outside the Phase 2+ vision pages, or
// makes a banned claim; and every built CSP `form-action` keeps https://app.soleur.ai
// (the Beta Tester form posts there and Chrome checks form-action across the 303 back
// to soleur.ai).
//
// ASSEMBLY. The chokepoint is the Eleventy OUTPUT, not the sources. Scanning output
// covers text injected by _data/*.js, site.json, _includes/*.njk and page frontmatter alike.
//   - TOTALITY. Every file of the build is classified (lstat, symlinks never followed):
//     scanned (.html, llms.txt, blog/feed.xml), or on the binary/asset allowlist
//     (ASSET_EXT + ASSET_NAMES). Anything else is red, and so are `_headers` / `_redirects`
//     (Cloudflare would serve them, so they must be scanned before they may exist).
//   - Per page: visible text (including <noscript>), crawler-read attributes (meta
//     description/og/twitter/keywords/author/application-name content, alt, aria-label,
//     aria-description, title, placeholder, button/submit `value`), every JSON-LD string
//     value, JSON-LD and microdata prices, and every CSP <meta>.
//   - Price rule: a non-zero amount is a Soleur price when the sentence names an offer
//     noun and no excuse word (MRR, salary, fractional, ...) sits in that amount's own
//     clause. On OFFER_PAGES any non-zero amount is red; on /pricing/ only the
//     `mrr_band` fieldset (the applicant's revenue chips) may carry money.
//   - CaaS rule: on OFFER_PAGES, /pricing/, and /legal/* any mention of the term is red
//     except the footer's "Company-as-a-Service (vision)" link; elsewhere only the offer phrasings.
//   - Vision pages (/vision/, /company-as-a-service/, /agents/, /skills/) are exempt
//     from the CaaS and banned-claim rules ONLY while they carry a live
//     `data-phase2-vision` banner (outside comments/templates, closed, no hidden
//     ancestor, saying "Phase 2+ vision" and linking /ai-cto/); their <title> and meta
//     description must also say "vision". The price and JSON-LD rules apply everywhere.
//   - Blog posts dated (BlogPosting `datePublished`) before CUTOFF are dated records:
//     their article body, <title>, <meta>, <h1> and JSON-LD are skipped, but the layout
//     around them (header, footer, CTAs) is scanned like any page.
//   - blog/feed.xml: the feed-level <title> and <subtitle>.
//   - Second inputs (not published by the build): knowledge-base/marketing/
//     distribution-content/**.md (publish_date >= CUTOFF, status != parked; an unparked non-draft
//     file without publish_date is red), the template bodies and Subject lines of
//     knowledge-base/sales/segment-b-outreach-templates.md, and the open rows of
//     knowledge-base/marketing/seo-refresh-queue.md (Segment B + Auto-Discovered
//     sections), which the content generator publishes. The queue rows are also red on a
//     Tier 3 competitor, derived from the cron-competitive-analysis "Queue rows:"
//     guardrail and knowledge-base/product/competitive-intelligence.md.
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
// Blind spots: text inside raster images; the GitHub release bodies on /changelog/ (the
// build sets SOLEUR_DOCS_OFFLINE=1, so they are not in the scanned output); social posts
// not in distribution-content (canonical docs/legal/*.md parity with the scanned Eleventy
// mirrors is enforced separately by check-tc-document-sha.sh and
// lint-legal-mirror-drift-baseline.sh); and a CSP header added later at Cloudflare (this
// guard reads the built <meta> only). Off-site source surfaces (apps/web-platform/{app,components},
// supabase/templates, plugin/marketplace manifests, and READMEs) are scanned by scanOffSiteSources.

import { describe, test, expect, beforeAll } from "bun:test";
import { resolve, join, relative } from "path";
import {
  existsSync,
  lstatSync,
  fstatSync,
  openSync,
  closeSync,
  constants as fsConstants,
  readFileSync,
  readdirSync,
  mkdtempSync,
  rmSync,
  writeFileSync,
  mkdirSync,
  symlinkSync,
} from "fs";
import { tmpdir } from "os";
import { attributeTexts, builtSite, ldBodies, REPO_ROOT, tagAttrs } from "./lib/built-site";
import { DEFAULT_PACKAGE_META, buildMarketIndex } from "../scripts/dsh-market-index.ts";
import {
  decodeEntities,
  elementEnd,
  isVoidTag,
  openAncestors,
  sentencesOf,
  tagName,
  tagsOf,
  visibleText,
  withoutInert,
} from "./lib/visible-text";

/** Wave 2b merge date. Blog posts and distribution content dated on/after it are in scope. */
export const CUTOFF = "2026-12-13";
const DIST_DIR = resolve(REPO_ROOT, "knowledge-base/marketing/distribution-content");
const OUTREACH = resolve(REPO_ROOT, "knowledge-base/sales/segment-b-outreach-templates.md");
const QUEUE = resolve(REPO_ROOT, "knowledge-base/marketing/seo-refresh-queue.md");
const CI_REPORT = resolve(REPO_ROOT, "knowledge-base/product/competitive-intelligence.md");
const CI_CRON = resolve(REPO_ROOT, "apps/web-platform/server/inngest/functions/cron-competitive-analysis.ts");

const REQUIRED_PAGES = ["index.html", "pricing/index.html", "about/index.html", "ai-cto/index.html", "llms.txt"];
/** Pages that sell today's offer: any non-zero amount on them is red. */
const OFFER_PAGES = new Set(["index.html", "about/index.html", "ai-cto/index.html", "getting-started/index.html", "llms.txt"]);
const PRICING_PAGE = "pricing/index.html";
/** Pages where any mention of the CaaS term is red (footer vision link excepted). */
const CAAS_FREE_PAGES = new Set([...REQUIRED_PAGES, "getting-started/index.html"]);
/** The one CaaS mention allowed on CAAS_FREE_PAGES: the site-wide footer link to the vision. */
const CAAS_FOOTER_LINK = "Company-as-a-Service (vision)";
/**
 * llms.txt indexes every page, the vision page included; its one entry for it is a
 * pointer to a marked vision page, not the offer. Exactly this link, nothing looser.
 */
const LLMS_CAAS_VISION_ENTRY = "[Company-as-a-Service, the Phase 2+ vision](https://soleur.ai/company-as-a-service/):";
/**
 * An ICP qualifier ("pre-revenue to $10K MRR") names the APPLICANT's revenue, not a
 * Soleur price: an amount directly followed by MRR/ARR/"in revenue" is exempt from the
 * offer-page money rule (and only from that rule).
 */
const REVENUE_QUALIFIER = /^\s*(?:MRR|ARR|in\s+(?:monthly\s+|annual\s+)?revenue)\b/i;
const VISION_PAGES = new Set([
  "vision/index.html",
  "company-as-a-service/index.html",
  "agents/index.html",
  "skills/index.html",
]);
const VISION_MARKER = "data-phase2-vision";

/** Built files that carry no copy this guard can read (binary, styling, crawler plumbing). */
const ASSET_EXT = new Set(["png", "gif", "jpg", "svg", "woff2", "css", "js"]);
const ASSET_NAMES = new Set(["sitemap.xml", "robots.txt", "CNAME", ".nojekyll", "version.txt"]);
/** Cloudflare Pages config files: served behaviour, so they must be scanned before they may exist. */
const MUST_SCAN_NAMES = new Set(["_headers", "_redirects"]);

// -- the rules -------------------------------------------------------------

type Rule = { id: string; re: RegExp; negatable?: boolean };

/**
 * Always-banned claims (brand guide §Always-banned claims). Enforced unconditionally on
 * EVERY built page (including marked Phase 2+ vision pages), outreach templates, distribution
 * content, and open SEO queue rows.
 */
export const ALWAYS_BANNED: Rule[] = [
  { id: "fully-autonomous", re: /\bfully[\s-]+autonomous/i, negatable: true },
  { id: "24-7", re: /\b24\s*\/\s*7\b/i, negatable: true },
  { id: "replace-your-cto", re: /\breplaces?\s+(?:your|a|the)\s+(?:\w+\s+)?CTO\b/i },
  { id: "automatic-rollback", re: /\bautomatic(?:ally)?\s+roll[\s-]?backs?\b/i },
  {
    id: "compliance-claim",
    re: /\b(?:SOC\s?2|ISO\s?27001|HIPAA|PCI[\s-]?DSS|GDPR)[\s-]+(?:compliant|certified|certification|ready)\b|\bSOC\s?2\s+Type\s+(?:I|II|1|2)\b/i,
  },
  { id: "secures", re: /\bsecures\b/i },
  { id: "runs-your", re: /\bruns\s+your\s+(?:company|business|engineering|startup)\b/i },
];

/** Segment B positioning claims banned outside explicitly badged Phase 2+ vision pages. */
export const BANNED: Rule[] = [
  { id: "billion-dollar", re: /\bbillion[\s-]+dollar\b/i },
  { id: "stop-hiring", re: /\bstop\s+hiring\b/i },
  { id: "8-departments", re: /\b(?:8|eight)\s+(?:business\s+)?departments\b/i },
  { id: "60-agents", re: /\b60\+\s*(?:AI\s+)?(?:agents|specialists)\b/i },
];

/**
 * OD-08 (#14514) financial spending-limit / overage / mid-turn-halt / precision overclaims.
 * Enforced unconditionally on EVERY built page (including marked Phase 2+ vision pages),
 * outreach templates, distribution content, and open SEO queue rows.
 */
export const OD08_BANNED: Rule[] = [
  {
    id: "od08-hard-cap",
    re: /\bhard\s+(?:(?:monthly|daily|hourly|spend(?:ing)?|billing|cost|budget)\s+){0,2}caps?\b|\bhard\s+(?:monthly\s+)?spend(?:ing)?\s+limits?\b|\b(?:monthly|spend(?:ing)?|billing)\s+hard-caps?\b/i,
    negatable: true,
  },
  {
    id: "od08-never-above-monthly-limit",
    re: /\bnever\s+above\s+the\s+monthly\s+limit\b|\b(?:we\s+never(?:\s*:\s*|\s+))?spend\s+over\s+the\s+(?:monthly\s+)?limit\s+you\s+set\b/i,
  },
  { id: "od08-no-automatic-overage", re: /\b(?:no|zero)\s+automatic\s+overages?\b/i },
  { id: "od08-no-surprise-overage", re: /\b(?:no|zero)\s+surprise\s+overages?\b/i },
  {
    id: "od08-stops-in-flight-billing",
    re: /\bstops?\s+(?:any\s+)?in-flight\s+(?:run['’]s\s+)?billing\s+within\s+one\s+turn\b|\bbilled\s+back\s+to\s+you\s+within\s+one\s+turn\b/i,
  },
  { id: "od08-no-middle-layer", re: /\bno\s+middle\s+layer\b/i },
  { id: "od08-match-to-the-cent", re: /\bmatch\s+to\s+the\s+cent\b/i },
];

/** Company-as-a-Service, with any hyphen-class separator (U+2010 hyphen, U+2011 non-breaking hyphen, U+2013 en dash). */
const CAAS_TERM = String.raw`company[\s\u2010\u2011\u2013-]+as[\s\u2010\u2011\u2013-]+a[\s\u2010\u2011\u2013-]+service`;
/** The full term or its abbreviation. */
const CAAS_X = String.raw`(?:${CAAS_TERM}|CaaS)`;
/** Company-as-a-Service presented as Soleur's CURRENT offer (outside marked vision pages). */
export const CAAS_OFFER: RegExp[] = [
  new RegExp(String.raw`\bSoleur\b[^.!?]{0,60}\b${CAAS_X}\b`, "i"),
  new RegExp(String.raw`\bthe\s+${CAAS_X}\s+platform\b`, "i"),
  new RegExp(String.raw`\b${CAAS_X}\s+for\s+solo\s+founders\b`, "i"),
  // reversed orders: the term first, Soleur or "we/our" around it
  new RegExp(String.raw`\bour\s+${CAAS_X}\s+(?:platform|product|offer|service|solution)\b`, "i"),
  new RegExp(String.raw`\bwe(?:\s+are|'re|\u2019re)\s+(?:a|an|the)\s+${CAAS_X}`, "i"),
  new RegExp(String.raw`\b${CAAS_X}\s*[,\u2014\u2013-]?\s*(?:built|made|brought|delivered)\s+by\s+Soleur\b`, "i"),
];
const CAAS_ANY = new RegExp(String.raw`\b${CAAS_X}\b`, "i");

/**
 * A money amount. The `(?<![\d,.])` lookbehind pins every number to the START of a digit
 * run, so a long digit run without a currency cannot be retried from each position.
 * Currency before (`$`, `€`, `£`, fullwidth `＄`, `USD`, `EUR`, `GBP`, `CHF`) or after
 * (`299€`, `299 £`, `299 GBP`, `dollars`, `euros`, `pounds`). Entities are decoded first.
 */
const NUM = String.raw`(?<![\d,.])\d[\d,.]*`;
const MONEY = String.raw`(?:[$€£\uFF04]\s?${NUM}\s*[kKmM]?|\b(?:USD|EUR|GBP|CHF)\s?${NUM}|${NUM}\s*(?:USD|EUR|GBP|CHF|dollars|euros|pounds|[€£])(?![A-Za-z]))`;
const RECURRING = String.raw`(?:\s*\/\s*(?:mo|month|yr|year|seat|user)\b|\s+(?:per|a|each)\s+(?:month|year|seat|user)\b|\s+monthly\b)`;
export const PRICE_RULES: Rule[] = [
  // The retired public tiers, anywhere in scope, with the currency before or after.
  {
    id: "retired-tier-price",
    re: /(?:[$€£\uFF04]\s?|\b(?:USD|EUR|GBP|CHF)\s?)(?:49|149|499)(?:\.00)?(?![\d,.]*\d)|(?<![\d,.])(?:49|149|499)(?:\.00)?\s*(?:€|£|USD|EUR|GBP|CHF|dollars|euros|pounds)(?![A-Za-z])/i,
  },
  { id: "founder-pricing", re: /\bfounder[\s-]+pric(?:e|es|ing)\b/i },
];
const RECURRING_PRICE = new RegExp(MONEY + RECURRING, "i");
const ANY_MONEY = new RegExp(MONEY, "gi");
/** Nouns that make a nearby amount Soleur's own price. Bare "SaaS" is deliberately absent (the reader's product). */
const SOLEUR_OFFER_NOUN =
  /\b(?:Soleur|Jikigai|hosted|plans?|tiers?|subscriptions?|Beta Testers?|our price|we charge|AI CTO|(?:AI\s+)?Engineering Department|design partners?|prices?|pricing|fees?|seats?|retainers?|onboarding|costs?|(?:Solo|Startup|Scale)\s+(?:tier|plan)s?)\b/i;
/**
 * Excuse words: an amount in the same clause as one is the founder's number (MRR, salary),
 * a human alternative's cost (agency, fractional CTO), a spending cap, or a named vendor's
 * price, not ours.
 */
const NOT_OUR_PRICE =
  /\b(?:MRR|revenue|salary|total comp|hire|hiring cost|agency|agencies|freelancers?|contractors?|fractional|full-time|caps?|limits?|budgets?|Devin|Cognition|Cursor|Copilot|GitHub|Claude|Anthropic|OpenAI|Codex|ChatGPT|Gemini|Polsia|Lovable|Bolt|Replit|Windsurf|Notion|Upwork|Toptal)\b/i;
/** Third-party plan names (Soleur's own tiers are Solo/Startup/Scale). Case-sensitive: "Pro", not "pro". */
const THIRD_PARTY_TIER = /\b(?:Pro|Max|Plus|Ultra|Teams?|Enterprise|Business)\b/;
/** A clause that names Soleur, Jikigai, or "we/our/us" is about our price: no excuse word can excuse it. */
const SELF_REFERENCE = /\b(?:Soleur|Jikigai)\b|\b(?:[Oo]ur|[Ww]e|us)\b/;
/**
 * Where an amount's own clause ends: punctuation (not inside 18,000), a dash, a title
 * separator (`|`, `·`, `•`), or a comparison word. An opening paren ends the clause only to the RIGHT of an amount: a
 * parenthetical belongs to the noun before it ("cost cap (default $20/hr)").
 */
const BREAK_WORDS = String.raw`|\s[\u2014\u2013-]\s|[\u2014|\u00b7\u2022]|\b(?:than|versus|vs\.?|compared|unlike|instead|whereas|while|but)\b`;
const LEFT_BREAK = new RegExp(String.raw`(?<!\d)[,;:)](?!\d)` + BREAK_WORDS, "gi");
const RIGHT_BREAK = new RegExp(String.raw`(?<!\d)[,;:()](?!\d)` + BREAK_WORDS, "i");
/** How far (chars) an excuse word may sit from the amount it excuses. */
const EXCUSE_REACH = 40;
/** Two amounts form one range ("from $500 to $20 per month"): they share an excuse. */
const RANGE_GAP = new RegExp(String.raw`^(?:${RECURRING})?\s*(?:to|-|\u2013|\u2014|or|and)\s*$`, "i");

// Clause-bounded local negation: never crosses commas, colons, semicolons, dashes, or tags.
const NEGATION = /\b(?:not|no|never|isn't|aren't|without|nor|rather\s+than)\b[^.!?,:;\u2014\u2013<>]{0,28}$/i;
// Strict immediate noun-phrase descriptive negation for `od08-hard-cap` only
// (matches "not a hard billing cap" / "rather than a preventative hard spending cap",
// rejects "Never overpay with a hard monthly cap" or "No hidden fees and a hard cap").
const OD08_DESCRIPTIVE_NEGATION =
  /\b(?:not|no|never|rather\s+than)\s+(?:a\s+|an\s+|any\s+)?(?:(?:preventative|unqualified|provider-side|provider)\s+){0,2}$/i;
const ALWAYS_BANNED_G = ALWAYS_BANNED.map((r) => ({ ...r, g: new RegExp(r.re.source, r.re.flags.includes("g") ? r.re.flags : r.re.flags + "g") }));
const BANNED_G = BANNED.map((r) => ({ ...r, g: new RegExp(r.re.source, r.re.flags.includes("g") ? r.re.flags : r.re.flags + "g") }));
const OD08_BANNED_G = OD08_BANNED.map((r) => ({ ...r, g: new RegExp(r.re.source, r.re.flags.includes("g") ? r.re.flags : r.re.flags + "g") }));

function hasDigit1to9(v: unknown): boolean {
  return /[1-9]/.test(String(v ?? ""));
}

type Amount = { index: number; text: string };

/** Every non-zero money amount of `s` with its position ("$0", "€0.00" are the free offer). */
function nonZeroAmounts(s: string): Amount[] {
  return [...s.matchAll(ANY_MONEY)].filter((m) => hasDigit1to9(m[0])).map((m) => ({ index: m.index ?? 0, text: m[0] }));
}

/** The amount's own clause, at most EXCUSE_REACH chars either side of it. */
function amountClause(s: string, a: Amount): string {
  let left = s.slice(Math.max(0, a.index - EXCUSE_REACH), a.index);
  let right = s.slice(a.index + a.text.length, a.index + a.text.length + EXCUSE_REACH);
  let last = -1;
  for (const m of left.matchAll(LEFT_BREAK)) last = (m.index ?? 0) + m[0].length;
  if (last !== -1) left = left.slice(last);
  const first = right.search(RIGHT_BREAK);
  if (first !== -1) right = right.slice(0, first);
  return left + a.text + right;
}

function excuses(clause: string): boolean {
  return !SELF_REFERENCE.test(clause) && (NOT_OUR_PRICE.test(clause) || THIRD_PARTY_TIER.test(clause));
}

/** True when some non-zero amount of `s` has no excuse word in its own clause (or in its range partner's). */
export function hasUnexcusedAmount(s: string): boolean {
  const groups: Amount[][] = [];
  for (const m of s.matchAll(ANY_MONEY)) {
    const a = { index: m.index ?? 0, text: m[0] };
    const g = groups[groups.length - 1];
    const prev = g?.[g.length - 1];
    if (prev && RANGE_GAP.test(s.slice(prev.index + prev.text.length, a.index))) g.push(a);
    else groups.push([a]);
  }
  return groups.some((g) => g.some((a) => hasDigit1to9(a.text)) && !g.some((a) => excuses(amountClause(s, a))));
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

const PRICE_KEYS = ["price", "lowPrice", "highPrice", "minPrice", "maxPrice"];

/**
 * Priced-offer findings for one JSON-LD object, whatever its `@type`: a non-zero price
 * key on any object, an `offers` value that is a bare priced string/number, a
 * non-object priceSpecification, or a MonetaryAmount with a non-zero value.
 */
function jsonLdPriceIssues(o: Record<string, unknown>): string[] {
  const out: string[] = [];
  const type = ([] as unknown[]).concat(o["@type"] ?? []).map(String);
  const label = type.join(",") || "(untyped)";
  for (const k of PRICE_KEYS) if (k in o && hasDigit1to9(o[k])) out.push(`${label}.${k}=${String(o[k])}`);
  if ("offers" in o) {
    for (const off of ([] as unknown[]).concat(o.offers)) {
      if ((typeof off === "string" || typeof off === "number") && hasDigit1to9(off)) out.push(`${label}.offers=${String(off)}`);
    }
  }
  if ("priceSpecification" in o) {
    const ps = o.priceSpecification;
    if (!(ps && typeof ps === "object")) out.push(`${label}.priceSpecification=${String(ps)}`);
  }
  if (type.includes("MonetaryAmount")) {
    for (const k of ["value", "minValue", "maxValue"]) if (k in o && hasDigit1to9(o[k])) out.push(`MonetaryAmount.${k}=${String(o[k])}`);
  }
  return out;
}

type ScanOpts = {
  /** Run the banned-claim and CaaS rules. */
  claims: boolean;
  /** Any CaaS mention is red (not only the offer phrasings). */
  caasAny: boolean;
  /** Any non-zero amount is red (offer pages). */
  strictMoney?: boolean;
};

/** Price + claim rules over one text unit (already split into sentences). */
export function scanSentences(sentences: string[], where: string, opts: ScanOpts): Violation[] {
  const out: Violation[] = [];
  for (const s of sentences) {
    for (const r of PRICE_RULES) if (r.re.test(s)) out.push({ where, rule: r.id, text: s });
    if (opts.strictMoney && nonZeroAmounts(s).some((a) => !REVENUE_QUALIFIER.test(s.slice(a.index + a.text.length)))) out.push({ where, rule: "price-on-offer-page", text: s });
    // Any non-zero amount next to a Soleur offer noun is a Soleur price, recurring or not
    // ("Beta Tester seats are $500", "EUR 2,000 hosted onboarding"), unless an excuse word
    // (MRR band, hire cost, agency fee) sits in THAT amount's own clause.
    else if (SOLEUR_OFFER_NOUN.test(s) && hasUnexcusedAmount(s)) {
      out.push({ where, rule: RECURRING_PRICE.test(s) ? "soleur-recurring-price" : "soleur-price", text: s });
    }
    // Always-banned & OD-08 financial-claim rules apply unconditionally (including on marked Phase 2+ vision pages).
    for (const { g, negatable, id } of ALWAYS_BANNED_G) {
      g.lastIndex = 0;
      let m: RegExpExecArray | null;
      while ((m = g.exec(s))) {
        if (negatable && NEGATION.test(s.slice(0, m.index))) continue;
        out.push({ where, rule: id, text: s });
        break;
      }
    }
    for (const { g, negatable, id } of OD08_BANNED_G) {
      g.lastIndex = 0;
      let m: RegExpExecArray | null;
      while ((m = g.exec(s))) {
        if (negatable && OD08_DESCRIPTIVE_NEGATION.test(s.slice(0, m.index))) continue;
        out.push({ where, rule: id, text: s });
        break;
      }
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

/** Why a tag (or an ancestor) hides its content from a visitor, or null. */
function hiddenBy(raw: string): string | null {
  const a = tagAttrs(raw);
  if (a.has("hidden")) return "hidden attribute";
  if ((a.get("aria-hidden") ?? "").toLowerCase() === "true") return 'aria-hidden="true"';
  if (/display\s*:\s*none|visibility\s*:\s*hidden/i.test(a.get("style") ?? "")) return "inline display:none/visibility:hidden";
  if ((a.get("class") ?? "").split(/\s+/).some((c) => c === "sr-only" || c === "visually-hidden")) return "sr-only/visually-hidden class";
  return null;
}

/**
 * Why a page's Phase 2+ banner does not count, or null when it does: the marker must sit on a
 * live, closed, non-void element (not inside a comment/template/script) that neither it nor
 * any open ancestor hides, whose own text says "Phase 2+ vision" and which contains an
 * `<a href="/ai-cto/">`. The site-wide footer also links /ai-cto/, so the link is checked
 * inside the banner only.
 */
export function visionBannerIssue(html: string): string | null {
  const live = withoutInert(html);
  const tags = tagsOf(live);
  const at = tags.findIndex((t) => !t.raw.startsWith("</") && tagAttrs(t.raw).has(VISION_MARKER));
  if (at === -1) return `no live ${VISION_MARKER} element`;
  const open = tags[at];
  if (isVoidTag(tagName(open.raw))) return `${VISION_MARKER} element is a void element`;
  for (const raw of [...openAncestors(live, open.index), open.raw]) {
    const why = hiddenBy(raw);
    if (why) return `${VISION_MARKER} element is hidden (${why})`;
  }
  const end = elementEnd(live, tags, at);
  if (end === null) return `${VISION_MARKER} element is never closed`;
  const inner = live.slice(open.index + open.raw.length, end);
  if (!/Phase 2\+ vision/i.test(visibleText(inner))) return `${VISION_MARKER} element does not say "Phase 2+ vision"`;
  const links = tagsOf(inner).filter((t) => tagName(t.raw) === "a" && !t.raw.startsWith("</"));
  if (!links.some((t) => /^(?:https:\/\/soleur\.ai)?\/ai-cto\/$/.test(tagAttrs(t.raw).get("href") ?? ""))) {
    return `${VISION_MARKER} element does not link /ai-cto/`;
  }
  return null;
}

/** A vision page's <title> and meta description must both say "vision", or the reason they do not. */
export function visionMetaIssue(html: string): string | null {
  const tags = tagsOf(html);
  const ti = tags.findIndex((t) => tagName(t.raw) === "title" && !t.raw.startsWith("</"));
  const tEnd = ti === -1 ? null : elementEnd(html, tags, ti);
  const title = ti === -1 || tEnd === null ? "" : sentencesOf(visibleText(html.slice(tags[ti].index + tags[ti].raw.length, tEnd))).join(" ");
  const desc = tags
    .filter((t) => tagName(t.raw) === "meta" && (tagAttrs(t.raw).get("name") ?? "").toLowerCase() === "description")
    .map((t) => decodeEntities(tagAttrs(t.raw).get("content") ?? ""));
  const missing: string[] = [];
  if (!/vision/i.test(title)) missing.push(`<title> "${title.trim()}"`);
  if (desc.length === 0 || !desc.every((d) => /vision/i.test(d))) missing.push(`meta description "${desc.join(" | ")}"`);
  return missing.length ? `does not say "vision": ${missing.join("; ")}` : null;
}

/** `html` with the given [start, end) ranges cut out (ranges may overlap). */
function cutRanges(html: string, ranges: [number, number][]): string {
  let out = "";
  let i = 0;
  for (const [s, e] of [...ranges].sort((a, b) => a[0] - b[0])) {
    if (e <= i) continue;
    out += html.slice(i, Math.max(i, s));
    i = Math.max(i, e);
  }
  return out + html.slice(i);
}

/** The applicant's MRR band chips on /pricing/: the one place the pricing page may show money. */
export function withoutMrrBand(html: string): string {
  const tags = tagsOf(html);
  for (let i = 0; i < tags.length; i++) {
    if (tagName(tags[i].raw) !== "fieldset" || tags[i].raw.startsWith("</")) continue;
    const end = elementEnd(html, tags, i);
    if (end === null) continue;
    const inner = html.slice(tags[i].index, end);
    if (tagsOf(inner).some((t) => tagName(t.raw) === "input" && tagAttrs(t.raw).get("name") === "mrr_band")) {
      return cutRanges(html, [[tags[i].index, end]]);
    }
  }
  return html;
}

// window-assembly: layoutRegion — complete against the post page blog-post.njk renders inside base.njk: the window is
// the page MINUS the dated record (every <meta>, the <title> and <h1> elements, each JSON-LD script, and the FIRST
// div.prose with its depth-tracked end), so everything else a visitor reads is kept and scanned. It is a cut list, not an
// extract, so a new chrome element (a second div.prose included) joins the scanned window by existing. The post subtitle
// stays in the window here; scanHtmlPage's own dated-record filter excuses it, not this helper. The test "pre-cutoff
// posts: the article body is a dated record" drives each cut red-or-green, including the title and a second prose block.
/**
 * A pre-cutoff post's layout: the page with the dated record removed, i.e. the article
 * body (`<div class="prose">`, depth-tracked), `<title>`, every `<meta>`, `<h1>` and the
 * JSON-LD blocks. What is left is the site chrome a visitor reads today.
 */
export function layoutRegion(html: string): string {
  const tags = tagsOf(html);
  const ranges: [number, number][] = [];
  let prose = false;
  for (let i = 0; i < tags.length; i++) {
    const { raw, index } = tags[i];
    if (raw.startsWith("</")) continue;
    const name = tagName(raw);
    const whole = (): void => {
      const end = elementEnd(html, tags, i);
      ranges.push([index, end ?? index + raw.length]);
    };
    if (name === "meta") ranges.push([index, index + raw.length]);
    else if (name === "title" || name === "h1") whole();
    else if (name === "script" && /application\/ld\+json/i.test(tagAttrs(raw).get("type") ?? "")) {
      const close = tags[i + 1];
      ranges.push([index, close && tagName(close.raw) === "script" ? close.index + close.raw.length : index + raw.length]);
    } else if (!prose && name === "div" && (tagAttrs(raw).get("class") ?? "").split(/\s+/).includes("prose")) {
      prose = true;
      whole();
    }
  }
  return cutRanges(html, ranges);
}

/**
 * A pre-cutoff post's title quoted as a link or span (related-post rails, series lists):
 * the element whose whole visible text is a dated-record sentence is cut, while any label
 * around it ("— pillar") is still scanned.
 */
function withoutDatedQuotes(html: string, datedRecord: Set<string>): string {
  const tags = tagsOf(html);
  const ranges: [number, number][] = [];
  for (let i = 0; i < tags.length; i++) {
    const name = tagName(tags[i].raw);
    if ((name !== "a" && name !== "span") || tags[i].raw.startsWith("</")) continue;
    const end = elementEnd(html, tags, i);
    if (end === null) continue;
    const text = sentencesOf(visibleText(html.slice(tags[i].index + tags[i].raw.length, end))).join(" ");
    if (text && datedRecord.has(normalize(text))) ranges.push([tags[i].index, end]);
  }
  return cutRanges(html, ranges);
}

const MICRODATA_PRICE_PROPS = new Set(["price", "lowprice", "highprice", "minprice", "maxprice"]);

/** Microdata price itemprop (`price`, `lowPrice`, `highPrice`, `minPrice`, `maxPrice`) with a non-zero `content` or `value` is a priced offer. */
function microdataPrices(html: string): string[] {
  const out: string[] = [];
  for (const { raw } of tagsOf(html)) {
    if (raw.startsWith("</")) continue;
    const a = tagAttrs(raw);
    const props = (a.get("itemprop") ?? "")
      .split(/\s+/)
      .map((p) => p.toLowerCase())
      .filter((p) => MICRODATA_PRICE_PROPS.has(p));
    if (props.length === 0) continue;
    for (const attrName of ["content", "value"] as const) {
      const rawVal = a.get(attrName);
      if (hasDigit1to9(rawVal)) {
        out.push(`itemprop=${props[0]} ${attrName}=${rawVal}`);
      }
    }
  }
  return out;
}

/** Every text surface of one built HTML page: visible text, crawler-read attributes, JSON-LD strings and prices. */
export function scanHtmlPage(html: string, rel: string, datedRecord: Set<string> = new Set()): Violation[] {
  const out: Violation[] = [];
  const isVision = VISION_PAGES.has(rel);
  const marked = isVision && visionBannerIssue(html) === null;
  const claims = !marked;
  // A vision page that lost its marker may not mention CaaS at all (mutation row 5), and
  // neither may the pages that sell today's offer or published legal pages.
  const caasFree = CAAS_FREE_PAGES.has(rel) || rel.startsWith("legal/");
  const caasAny = (isVision && !marked) || caasFree;
  const strictMoney = OFFER_PAGES.has(rel) || rel === PRICING_PAGE;
  let src = rel === PRICING_PAGE ? withoutMrrBand(html) : html;
  if (rel.startsWith("legal/")) {
    // Strip append-only `Previous: ...` changelog history strictly inside the single leading
    // `<p><strong>Last Updated:</strong>...</p>` paragraph (O(N), cannot cross `</p>` into body).
    const openMatch = /<p>\s*<strong>Last Updated:<\/strong>/i.exec(src);
    if (openMatch) {
      const pStart = openMatch.index;
      const tail = src.slice(pStart + openMatch[0].length);
      const closeRel = tail.search(/<\/p>/i);
      if (closeRel !== -1) {
        const pEnd = pStart + openMatch[0].length + closeRel;
        const para = src.slice(pStart, pEnd);
        const prevIdx = para.search(/\bPrevious:\s/);
        if (prevIdx !== -1) {
          src = src.slice(0, pStart) + para.slice(0, prevIdx) + src.slice(pEnd);
        }
      }
    }
  }
  if (rel.startsWith("blog/") && datedRecord.size > 0) src = withoutDatedQuotes(src, datedRecord);
  const copy = withoutInert(src, { keepNoscript: true });

  const units: string[] = [];
  units.push(...sentencesOf(visibleText(copy)));
  // og:image / twitter:image values are URLs, not copy (an image slug is not a claim).
  for (const t of attributeTexts(copy, { extended: true })) if (!/^(?:https?:)?\/\S*$/.test(t.trim())) units.push(...sentencesOf(t));
  for (const p of microdataPrices(withoutInert(html))) out.push({ where: rel, rule: "microdata-priced-offer", text: p });
  const { parsed, errors } = jsonLdBlocks(html);
  for (const e of errors) out.push({ where: rel, rule: "jsonld-unparseable", text: e });
  for (const block of parsed) {
    const strings: string[] = [];
    walkJson(
      block,
      (o) => {
        for (const text of jsonLdPriceIssues(o)) out.push({ where: rel, rule: "jsonld-priced-offer", text });
      },
      strings,
    );
    for (const s of strings) units.push(...sentencesOf(s));
  }
  // A pre-cutoff post's own title/description quoted verbatim (blog index cards,
  // related-post rails) is the dated record, not new copy: on blog/ pages only.
  let fresh = rel.startsWith("blog/") ? units.filter((u) => !datedRecord.has(normalize(u))) : units;
  if (caasFree) fresh = fresh.filter((u) => u !== CAAS_FOOTER_LINK);
  out.push(...scanSentences(fresh, rel, { claims, caasAny, strictMoney }));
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

/** Every CSP meta must exist somewhere, and each one with a form-action must keep 'self' and https://app.soleur.ai. */
export function cspViolations(html: string, rel: string): Violation[] {
  const policies = tagsOf(html)
    .filter((t) => tagName(t.raw) === "meta" && !t.raw.startsWith("</"))
    .map((t) => tagAttrs(t.raw))
    .filter((a) => (a.get("http-equiv") ?? "").toLowerCase() === "content-security-policy")
    .map((a) => decodeEntities(a.get("content") ?? ""));
  if (policies.length === 0) return [{ where: rel, rule: "csp-missing", text: "no CSP meta" }];
  const out: Violation[] = [];
  const formActions = policies
    .map((p) => p.split(";").map((d) => d.trim()).find((d) => /^form-action\b/i.test(d)))
    .filter((d): d is string => d !== undefined);
  if (formActions.length === 0) out.push({ where: rel, rule: "csp-form-action-app", text: "(no form-action in any CSP meta)" });
  for (const fa of formActions) {
    const tokens = fa.split(/\s+/);
    if (!tokens.includes("https://app.soleur.ai")) out.push({ where: rel, rule: "csp-form-action-app", text: fa });
    if (!tokens.includes("'self'")) out.push({ where: rel, rule: "csp-form-action-self", text: fa });
  }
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

/** Each markdown list item (`- `, `* `, `1. ` at a line start) becomes its own sentence. */
function splitListItems(text: string): string {
  return text.replace(/\n[ \t]*(?:[-*+]|\d+[.)])[ \t]+/g, "\u0001");
}

/** Markdown → sentences, with fenced code dropped (kept simple: these files are prose). */
function mdSentences(md: string): string[] {
  const body = md.replace(/^---\n[\s\S]*?\n---/, "").replace(/```[\s\S]*?```/g, "");
  return sentencesOf(splitListItems("\n" + body).replace(/\n{2,}/g, "\u0001").replace(/^#+\s.*$/gm, (h) => h + "\u0001"));
}

function walkMarkdown(dir: string, base: string = dir, out: string[] = []): string[] {
  for (const name of readdirSync(dir).sort()) {
    const abs = join(dir, name);
    const st = lstatSync(abs);
    if (st.isDirectory()) walkMarkdown(abs, base, out);
    else if (st.isFile() && name.endsWith(".md")) out.push(relative(base, abs).split("\\").join("/"));
  }
  return out;
}

export function scanDistribution(dir: string, cutoff: string): { scanned: string[]; violations: Violation[] } {
  const scanned: string[] = [];
  const violations: Violation[] = [];
  if (!existsSync(dir)) return { scanned, violations };
  for (const f of walkMarkdown(dir)) {
    const md = readFileSync(join(dir, f), "utf8").replace(/\r\n?/g, "\n");
    const fm = frontmatter(md);
    const date = (fm.publish_date ?? "").slice(0, 10);
    const status = (fm.status ?? "").split(/\s/)[0];
    const where = `distribution-content/${f}`;
    if (status === "parked") continue;
    if (!date && status === "draft") continue; // the publisher needs status=scheduled AND publish_date=today, so an undated draft cannot ship
    if (!date) {
      violations.push({ where, rule: "distribution-no-publish-date", text: "unparked file without publish_date (its scope cannot be decided)" });
      continue;
    }
    if (date < cutoff) continue;
    scanned.push(f);
    const units = [...(fm.title ? sentencesOf(fm.title) : []), ...mdSentences(md)];
    violations.push(...scanSentences(units, where, { claims: true, caasAny: false }));
  }
  return { scanned, violations };
}

export function scanOutreach(path: string): { blocks: number; violations: Violation[] } {
  const md = readFileSync(path, "utf8").replace(/\r\n?/g, "\n");
  // Only the template bodies (blockquotes) and their Subject lines are sendable copy; the
  // guardrails section below them quotes the banned list on purpose. A bare `>` line is a
  // paragraph break inside a quote.
  const quoted = md
    .split("\n")
    .map((l) => (/^>\s*$/.test(l) ? "\u0001" : /^>\s?/.test(l) ? l.replace(/^>\s?/, "") : "\u0001"))
    .join("\n");
  const subjects = [...md.matchAll(/^\*\*Subject:\*\*\s*(.+)$/gm)].map((m) => m[1]);
  const sentences = [...subjects.flatMap((s) => sentencesOf(s.replace(/`/g, ""))), ...sentencesOf(splitListItems(quoted.replace(/`/g, "")))];
  return {
    blocks: sentences.length,
    violations: scanSentences(sentences, "sales/segment-b-outreach-templates.md", { claims: true, caasAny: false }),
  };
}

/**
 * Tier 3 (Phase 2+ CaaS) competitor names a queue row may not target: the first word of
 * each Tier 3 row of the competitive-intelligence report, minus every name the Segment B
 * side allows (the Tier 0 table rows and the "Tier 0 alternatives (...)" list of the
 * cron's `- Queue rows:` guardrail). Case-sensitive proper names.
 */
export function tier3Competitors(report: string, cron: string): string[] {
  const section = (title: RegExp): string => {
    const start = report.search(title);
    if (start === -1) return "";
    const rest = report.slice(start + 1);
    const next = rest.search(/\n## /);
    return next === -1 ? rest : rest.slice(0, next);
  };
  const firstCells = (s: string): string[] =>
    s
      .split("\n")
      .filter((l) => /^\|\s*\*\*/.test(l))
      .map((l) => l.split("|")[1].match(/\*\*([^*]+)\*\*/)?.[1] ?? "");
  const STOP = new Set(["Open", "AI", "The", "Claude"]);
  const names = new Set<string>();
  for (const cell of firstCells(section(/^## Tier 3\b/m))) {
    for (const seg of cell.replace(/\([^)]*\)|\[[^\]]*\]/g, "").split("/")) {
      const w = seg.trim().split(/\s+/)[0]?.replace(/\.[a-z]+$/, "");
      if (w && !STOP.has(w)) names.add(w);
    }
  }
  const allowedText = [
    ...firstCells(section(/^## Tier 0\b/m)),
    cron.match(/^- Queue rows:.*Tier 0 alternatives \(([^)]*)\)/m)?.[1] ?? "",
  ].join(" ");
  return [...names].filter((n) => !new RegExp(String.raw`\b${n}\b`, "i").test(allowedText)).sort();
}

/**
 * Open rows of the SEO refresh queue (the `## Segment B Topics` and `## Auto-Discovered
 * Topics` tables, without a generated date and not PUBLISHED/Done): the content generator
 * turns these into published posts, so a CaaS, priced or Tier 3 row is red before it ships.
 */
export function scanQueue(md: string, tier3: string[]): { rows: number; violations: Violation[] } {
  const violations: Violation[] = [];
  let rows = 0;
  let section = "";
  let header: string[] | null = null;
  const tier3Re = tier3.length ? new RegExp(String.raw`\b(?:${tier3.join("|")})\b`) : null;
  for (const line of md.replace(/\r\n?/g, "\n").split("\n")) {
    const h = line.match(/^## (.*)$/);
    if (h) {
      section = h[1];
      header = null;
      continue;
    }
    if (!/^(?:Segment B Topics|Auto-Discovered Topics)\b/.test(section)) continue;
    if (!line.startsWith("|")) {
      header = null;
      continue;
    }
    const cells = line.split("|").slice(1, -1).map((c) => c.trim());
    if (!header) {
      header = cells;
      continue;
    }
    if (cells.every((c) => /^:?-+:?$/.test(c))) continue;
    const gd = header.findIndex((c) => /generated[_ ]?date/i.test(c));
    if ((gd !== -1 && (cells[gd] ?? "") !== "") || /generated_date/i.test(line)) continue;
    if (/\b(?:PUBLISHED|Done|DONE)\b/.test(line)) continue;
    rows++;
    const where = `seo-refresh-queue.md: ${cells[0].replace(/\*/g, "").slice(0, 60)}`;
    const seen = new Set<string>();
    for (const v of scanSentences(cells.flatMap((c) => sentencesOf(c.replace(/\*\*/g, ""))), where, { claims: true, caasAny: true })) {
      if (!seen.has(v.rule)) violations.push(v);
      seen.add(v.rule);
    }
    const t3 = tier3Re ? line.match(tier3Re) : null;
    if (t3) violations.push({ where, rule: "queue-tier3-competitor", text: `${t3[0]}: ${cells[0]}` });
  }
  return { rows, violations };
}

type Classified = { rel: string; kind: "scanned" | "asset" | "red"; reason: string };

/** Every entry of the build, lstat'd (a symlink is reported, never followed). */
function walkSite(dir: string, base: string, out: { rel: string; abs: string; symlink: boolean }[] = []) {
  for (const name of readdirSync(dir).sort()) {
    const abs = join(dir, name);
    const st = lstatSync(abs);
    const rel = relative(base, abs).split("\\").join("/");
    if (st.isSymbolicLink()) out.push({ rel, abs, symlink: true });
    else if (st.isDirectory()) walkSite(abs, base, out);
    else out.push({ rel, abs, symlink: false });
  }
  return out;
}

/** TOTALITY: what the guard does with one built file. */
export function classify(rel: string, symlink = false): Classified {
  const name = rel.split("/").pop() ?? rel;
  if (symlink) return { rel, kind: "red", reason: "symlink in the build (not followed; its target is unscanned)" };
  if (MUST_SCAN_NAMES.has(name)) return { rel, kind: "red", reason: `${name} configures what Cloudflare serves; it must be scanned by Guard 1 before it may ship` };
  if (rel.endsWith(".html")) return { rel, kind: "scanned", reason: "html" };
  if (rel === "llms.txt" || rel === "blog/feed.xml" || rel === "dsh/index.json") return { rel, kind: "scanned", reason: rel };
  const ext = name.includes(".") ? name.slice(name.lastIndexOf(".") + 1).toLowerCase() : "";
  if (ASSET_NAMES.has(rel) || ASSET_EXT.has(ext)) return { rel, kind: "asset", reason: `asset allowlist (${ASSET_NAMES.has(rel) ? rel : "." + ext})` };
  return { rel, kind: "red", reason: "unclassified file: add a scan for it or put it on the asset allowlist with a reason" };
}

/** BlogPosting `datePublished` from the parsed JSON-LD, before CUTOFF → a dated record. */
export function isPreCutoffPost(rel: string, html: string): boolean {
  if (!rel.startsWith("blog/")) return false;
  const dates: string[] = [];
  for (const block of jsonLdBlocks(html).parsed) {
    walkJson(
      block,
      (o) => {
        const type = ([] as unknown[]).concat(o["@type"] ?? []).map(String);
        if (type.includes("BlogPosting") && typeof o.datePublished === "string") dates.push(o.datePublished.slice(0, 10));
      },
      [],
    );
  }
  return dates.length > 0 && dates.every((d) => /^\d{4}-\d{2}-\d{2}$/.test(d) && d < CUTOFF);
}

/** The feed-level <title> and <subtitle> of an Atom feed (before the first <entry>). */
export function feedHeadTexts(xml: string): string[] {
  const head = xml.split(/<entry\b/)[0];
  return [...head.matchAll(/<(title|subtitle)\b[^>]*>([\s\S]*?)<\/\1>/g)].map((m) => decodeEntities(m[2].replace(/<!\[CDATA\[|\]\]>/g, "")));
}

export type SiteScan = { scanned: string[]; violations: Violation[]; classified: Classified[] };

export function scanSite(site: string): SiteScan {
  const scanned: string[] = [];
  const violations: Violation[] = [];
  const classified: Classified[] = [];
  if (!existsSync(site)) return { scanned, violations, classified };
  const files = walkSite(site, site);
  const datedRecord = new Set<string>();
  const html = new Map<string, string>();
  for (const f of files) {
    if (f.symlink || !f.rel.endsWith(".html")) continue;
    const text = readFileSync(f.abs, "utf8");
    html.set(f.rel, text);
    if (isPreCutoffPost(f.rel, text)) for (const s of datedRecordSentences(text)) datedRecord.add(s);
  }
  for (const f of files) {
    const c = classify(f.rel, f.symlink);
    classified.push(c);
    if (c.kind === "red") {
      violations.push({ where: f.rel, rule: "unclassified-build-file", text: c.reason });
      continue;
    }
    if (c.kind === "asset") continue;
    scanned.push(f.rel);
    if (f.rel === "llms.txt") {
      const txt = readFileSync(f.abs, "utf8");
      const units = sentencesOf(splitListItems("\n" + txt).replace(/\n/g, "\u0001"))
        .filter((u) => u !== CAAS_FOOTER_LINK)
        .map((u) => (u.startsWith(LLMS_CAAS_VISION_ENTRY) ? u.slice(LLMS_CAAS_VISION_ENTRY.length).trim() : u))
        .filter(Boolean);
      violations.push(...scanSentences(units, f.rel, { claims: true, caasAny: true, strictMoney: true }));
      continue;
    }
    if (f.rel === "blog/feed.xml") {
      const units = feedHeadTexts(readFileSync(f.abs, "utf8")).flatMap((t) => sentencesOf(t));
      violations.push(...scanSentences(units, f.rel, { claims: true, caasAny: true }));
      continue;
    }
    if (f.rel === "dsh/index.json") {
      let parsed: unknown;
      try {
        parsed = JSON.parse(readFileSync(f.abs, "utf8"));
      } catch (err) {
        violations.push({
          where: f.rel,
          rule: "invalid-json",
          text: err instanceof Error ? err.message : String(err),
        });
        continue;
      }
      const strings: string[] = [];
      walkJson(parsed, () => {}, strings);
      const units = strings.flatMap((s) => sentencesOf(s));
      violations.push(...scanSentences(units, f.rel, { claims: true, caasAny: true }));
      for (const s of strings) {
        if (OFFSITE_AI_ORG.test(s)) {
          violations.push({ where: f.rel, rule: "offsite-ai-organization", text: s });
        }
      }
      continue;
    }
    const page = html.get(f.rel) as string;
    if (isPreCutoffPost(f.rel, page)) {
      c.reason = "html (pre-cutoff post: article body is a dated record; layout scanned)";
      violations.push(...scanHtmlPage(layoutRegion(page), f.rel, datedRecord), ...cspViolations(page, f.rel));
      continue;
    }
    violations.push(...scanHtmlPage(page, f.rel, datedRecord), ...cspViolations(page, f.rel));
    if (VISION_PAGES.has(f.rel)) {
      const why = visionMetaIssue(page);
      if (why) violations.push({ where: f.rel, rule: "vision-meta", text: why });
    }
  }
  return { scanned, violations, classified };
}

function report(v: Violation[]): string {
  const lines = v.slice(0, 60).map((x) => `  [${x.rule}] ${x.where}: ${x.text.slice(0, 160)}`);
  if (v.some((x) => x.where.startsWith("legal/"))) {
    lines.push(
      "  [legal-hint] Legal pages scan built Eleventy mirrors (plugins/soleur/docs/pages/legal/<slug>.md). Edit both canonical docs/legal/<slug>.md and its mirror in lockstep, paraphrase **Last Updated:** without quoting retired CaaS/banned terms, repin LEGAL_DOC_SHAS/TC_DOCUMENT_SHA, and run bash apps/web-platform/scripts/check-tc-document-sha.sh.",
    );
  }
  return lines.join("\n");
}

// -- off-site source scanner (#14089, #14002, CLO Ruling R1) ----------------
// Intentionally scans full source bytes (including comments) so retired prices,
// tags, or CaaS copy cannot survive in comments or string literals alike.

const OFFSITE_AI_ORG = /\bAI\s+organization\b/i;
const OFFSITE_PRICING_WAITLIST = /\bpricing-waitlist\b/i;
const OFFSITE_BROKEN_PRICING_LINK = /href\s*[:=]\s*\{?\s*["'`]\/pricing(?:[/?#][^"'`]*)?["'`]\s*\}?/i;
const OFFSITE_RETIRED_README_LEAD = /\b\d+\s+agents\s+across\s+engineering,\s+finance\b/i;

const OFFSITE_STATIC_FILES = [
  ".claude-plugin/marketplace.json",
  ".agents/plugins/marketplace.json",
  ".cursor-plugin/marketplace.json",
  "infra/github/soleur-marketplace-manifest.json",
  "packages/dsh-plugin/package.json",
  "packages/dsh-plugin/README.md",
  "packages/opencode-plugin/package.json",
  "packages/opencode-plugin/README.md",
  "plugins/soleur/commands/help.md",
  "README.md",
  "plugins/soleur/README.md",
] as const;

const OFFSITE_IDENTITY_FILES = [
  "apps/web-platform/components/settings/billing-section.tsx",
  "apps/web-platform/components/concurrency/upgrade-copy.ts",
  "apps/web-platform/components/shared/cta-banner.tsx",
  "apps/web-platform/app/api/waitlist/waitlist.ts",
  "apps/web-platform/app/layout.tsx",
  "apps/web-platform/app/manifest.ts",
  "apps/web-platform/supabase/templates/confirmation.html",
  "apps/web-platform/supabase/templates/magic-link.html",
  "plugins/soleur/.claude-plugin/plugin.json",
  "plugins/soleur/.antigravity-plugin/plugin.json",
  "plugins/soleur/.codex-plugin/plugin.json",
  "plugins/soleur/.devin-plugin/plugin.json",
  ...OFFSITE_STATIC_FILES,
];

function readRegularFileNoFollow(abs: string): { kind: "ok"; text: string } | { kind: "symlink" } | { kind: "missing" } {
  let fd: number;
  try {
    fd = openSync(abs, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW);
  } catch (err) {
    const code = (err as NodeJS.ErrnoException | null)?.code;
    if (code === "ELOOP") return { kind: "symlink" };
    return { kind: "missing" };
  }
  try {
    if (!fstatSync(fd).isFile()) return { kind: "missing" };
    return { kind: "ok", text: readFileSync(fd, "utf8") };
  } finally {
    closeSync(fd);
  }
}

function walkFilesByExt(
  dir: string,
  exts: Set<string>,
  root: string,
  out: string[],
  violations: Violation[],
): void {
  for (const name of readdirSync(dir).sort()) {
    const abs = join(dir, name);
    const st = lstatSync(abs);
    const rel = relative(root, abs).split("\\").join("/");
    if (st.isSymbolicLink()) {
      violations.push({ where: rel, rule: "offsite-symlink", text: `symlink in off-site scan scope: ${rel}` });
      continue;
    }
    if (st.isDirectory()) walkFilesByExt(abs, exts, root, out, violations);
    else if (st.isFile()) {
      const dot = name.lastIndexOf(".");
      const ext = dot === -1 ? "" : name.slice(dot).toLowerCase();
      if (exts.has(ext)) out.push(rel);
    }
  }
}

function scanOffSiteFile(content: string, rel: string, kind: "web" | "template" | "manifest"): Violation[] {
  const normalized = (kind === "template" ? decodeEntities(content) : content).replace(/\r\n?/g, "\n");
  const out: Violation[] = [];
  const seenRules = new Set<string>();
  const record = (where: string, rule: string, text: string) => {
    seenRules.add(rule);
    out.push({ where, rule, text });
  };

  const lines = normalized.split("\n");
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const trimmed = line.trim();
    if (!trimmed) continue;
    const where = `${rel}:${i + 1}`;
    for (const r of PRICE_RULES) {
      if (r.re.test(line)) record(where, r.id, trimmed);
    }
    if (CAAS_ANY.test(line)) record(where, "offsite-caas", trimmed);
    if (OFFSITE_AI_ORG.test(line)) record(where, "offsite-ai-organization", trimmed);
    if (kind === "web" || kind === "template") {
      if (OFFSITE_PRICING_WAITLIST.test(line)) record(where, "offsite-pricing-waitlist", trimmed);
    }
    if (kind === "web") {
      if (OFFSITE_BROKEN_PRICING_LINK.test(line)) record(where, "offsite-broken-pricing-link", trimmed);
    }
    if (kind === "manifest") {
      if (OFFSITE_RETIRED_README_LEAD.test(line)) record(where, "offsite-retired-readme-lead", trimmed);
    }
  }

  // Multi-line wrap pass (catches Prettier-wrapped JSX/HTML/Markdown like `href={\n"/pricing"\n}`
  // or `AI\norganization` that never appear on a single line).
  const flat = normalized.replace(/\n\s*/g, " ");
  const checkFlat = (rule: string, re: RegExp) => {
    if (seenRules.has(rule)) return;
    const m = flat.match(re);
    if (m) record(rel, rule, m[0]);
  };
  for (const r of PRICE_RULES) checkFlat(r.id, r.re);
  checkFlat("offsite-caas", CAAS_ANY);
  checkFlat("offsite-ai-organization", OFFSITE_AI_ORG);
  if (kind === "web" || kind === "template") checkFlat("offsite-pricing-waitlist", OFFSITE_PRICING_WAITLIST);
  if (kind === "web") checkFlat("offsite-broken-pricing-link", OFFSITE_BROKEN_PRICING_LINK);
  if (kind === "manifest") checkFlat("offsite-retired-readme-lead", OFFSITE_RETIRED_README_LEAD);

  return out;
}

/**
 * Scan off-site positioning surfaces outside the Eleventy docs build (#14089, #14002):
 *   1. Recursive lstat/O_NOFOLLOW walk of apps/web-platform/{app,components} (*.ts, *.tsx)
 *   2. Recursive lstat/O_NOFOLLOW walk of apps/web-platform/supabase/templates (*.html, entity-decoded)
 *   3. Dynamic plugin manifest discovery (plugins/soleur/.*-plugin/plugin.json) +
 *      marketplace manifests + OpenCode package/README + help command + READMEs
 */
export function scanOffSiteSources(root: string = REPO_ROOT): { scanned: string[]; violations: Violation[] } {
  const scanned: string[] = [];
  const violations: Violation[] = [];

  const scanDirTree = (relDir: string, exts: Set<string>, kind: "web" | "template") => {
    const absDir = join(root, relDir);
    let isDir = false;
    try {
      const st = lstatSync(absDir);
      if (st.isSymbolicLink()) {
        violations.push({ where: relDir, rule: "offsite-symlink", text: `required directory is a symlink: ${relDir}` });
        return;
      }
      isDir = st.isDirectory();
    } catch {
      isDir = false;
    }
    if (!isDir) {
      violations.push({ where: relDir, rule: "offsite-missing-root", text: `required off-site directory missing: ${relDir}` });
      return;
    }
    const files: string[] = [];
    walkFilesByExt(absDir, exts, root, files, violations);
    for (const rel of files.sort()) {
      const res = readRegularFileNoFollow(join(root, rel));
      if (res.kind === "symlink") {
        violations.push({ where: rel, rule: "offsite-symlink", text: `symlink in off-site scan scope: ${rel}` });
        continue;
      }
      if (res.kind !== "ok") continue;
      scanned.push(rel);
      violations.push(...scanOffSiteFile(res.text, rel, kind));
    }
  };

  scanDirTree("apps/web-platform/app", new Set([".ts", ".tsx"]), "web");
  scanDirTree("apps/web-platform/components", new Set([".ts", ".tsx"]), "web");
  scanDirTree("apps/web-platform/supabase/templates", new Set([".html"]), "template");

  const pluginRootRel = "plugins/soleur";
  const pluginRootAbs = join(root, pluginRootRel);
  const discoveredManifests: string[] = [];
  let pluginRootOk = false;
  try {
    const st = lstatSync(pluginRootAbs);
    if (st.isSymbolicLink()) {
      violations.push({ where: pluginRootRel, rule: "offsite-symlink", text: `required plugin root is a symlink: ${pluginRootRel}` });
    } else {
      pluginRootOk = st.isDirectory();
    }
  } catch {
    pluginRootOk = false;
  }
  if (!pluginRootOk) {
    violations.push({ where: pluginRootRel, rule: "offsite-missing-root", text: `required plugin root missing: ${pluginRootRel}` });
  } else {
    for (const entry of readdirSync(pluginRootAbs).sort()) {
      if (!/^\..+-plugin$/.test(entry)) continue;
      const entryAbs = join(pluginRootAbs, entry);
      const entrySt = lstatSync(entryAbs);
      if (entrySt.isSymbolicLink()) {
        violations.push({
          where: `${pluginRootRel}/${entry}`,
          rule: "offsite-symlink",
          text: `plugin manifest directory is a symlink: ${pluginRootRel}/${entry}`,
        });
        continue;
      }
      if (!entrySt.isDirectory()) continue;
      const rel = `${pluginRootRel}/${entry}/plugin.json`;
      const res = readRegularFileNoFollow(join(entryAbs, "plugin.json"));
      if (res.kind === "symlink") {
        violations.push({ where: rel, rule: "offsite-symlink", text: `plugin manifest is a symlink: ${rel}` });
      } else if (res.kind === "ok") {
        discoveredManifests.push(rel);
        scanned.push(rel);
        violations.push(...scanOffSiteFile(res.text, rel, "manifest"));
      }
    }
  }
  if (discoveredManifests.length === 0) {
    violations.push({ where: "plugins/soleur/.*-plugin/plugin.json", rule: "offsite-missing-file", text: "no plugin.json manifests discovered" });
  }

  for (const rel of OFFSITE_STATIC_FILES) {
    const res = readRegularFileNoFollow(join(root, rel));
    if (res.kind === "symlink") {
      violations.push({ where: rel, rule: "offsite-symlink", text: `required off-site file is a symlink: ${rel}` });
      continue;
    }
    if (res.kind !== "ok") {
      violations.push({ where: rel, rule: "offsite-missing-file", text: `required off-site file missing: ${rel}` });
      continue;
    }
    scanned.push(rel);
    violations.push(...scanOffSiteFile(res.text, rel, "manifest"));
  }

  return { scanned, violations };
}

// -- build -----------------------------------------------------------------

let SITE: string;
let SCAN: SiteScan;

beforeAll(() => {
  SITE = builtSite();
  SCAN = scanSite(SITE);
}, 60_000);

// -- the guard -------------------------------------------------------------

describe("Guard 1: Segment B positioning over the built site", () => {
  test("required pages exist by identity (an empty build is red, never vacuously green)", () => {
    const { scanned } = SCAN;
    expect(scanned.length, "the guard scanned 0 files").toBeGreaterThan(0);
    for (const p of REQUIRED_PAGES) expect(scanned, `required page ${p} not scanned`).toContain(p);
    expect(scanned, "the Atom feed is not scanned").toContain("blog/feed.xml");
    const derivedLegalPages = [
      "legal/index.html",
      ...readdirSync(resolve(REPO_ROOT, "docs/legal"))
        .filter((f) => f.endsWith(".md"))
        .sort()
        .map((f) => `legal/${f.slice(0, -3)}/index.html`),
    ];
    expect(derivedLegalPages.length, "expected legal/index.html + at least 10 docs/legal/*.md pages").toBeGreaterThanOrEqual(11);
    for (const legalPage of derivedLegalPages) {
      expect(scanned, `legal page ${legalPage} not scanned`).toContain(legalPage);
    }
  });

  test("no published page states a Soleur price, carries a priced Offer, presents CaaS as the offer, or makes a banned claim; every build file is classified; CSP form-action keeps app.soleur.ai", () => {
    const { violations } = SCAN;
    expect(violations, `\n${report(violations)}\n`).toEqual([]);
  });

  test("vision pages carry a live Phase 2+ banner that links to /ai-cto/, and say 'vision' in <title> and meta description", () => {
    for (const p of VISION_PAGES) {
      const html = readFileSync(join(SITE, p), "utf8");
      expect(visionBannerIssue(html), `${p}: banner does not count`).toBeNull();
      expect(visionMetaIssue(html), `${p}: metadata`).toBeNull();
    }
  });

  test("distribution content dated on/after the cutoff (not parked) is clean", () => {
    const { violations } = scanDistribution(DIST_DIR, CUTOFF);
    expect(violations, `\n${report(violations)}\n`).toEqual([]);
  });

  test("Segment B outreach template bodies and Subject lines are clean", () => {
    const { blocks, violations } = scanOutreach(OUTREACH);
    expect(blocks, "no blockquoted template bodies found").toBeGreaterThan(0);
    expect(violations, `\n${report(violations)}\n`).toEqual([]);
  });

  test("open SEO refresh queue rows carry no CaaS topic, Soleur price or Tier 3 competitor", () => {
    const tier3 = tier3Competitors(readFileSync(CI_REPORT, "utf8"), readFileSync(CI_CRON, "utf8"));
    expect(tier3.length, "no Tier 3 competitor derived from competitive-intelligence.md").toBeGreaterThan(0);
    const { rows, violations } = scanQueue(readFileSync(QUEUE, "utf8"), tier3);
    expect(rows, "no open Segment B / Auto-Discovered queue rows found (the parser lost the tables)").toBeGreaterThan(0);
    expect(violations, `\n${report(violations)}\n`).toEqual([]);
  });

  test("off-site source surfaces exist by identity and carry no retired tier prices, CaaS copy, pricing-waitlist tag, broken /pricing links, or AI organization copy (#14089, #14002)", () => {
    const { scanned, violations } = scanOffSiteSources(REPO_ROOT);
    expect(scanned.length, "off-site scanner floor").toBeGreaterThanOrEqual(60);
    for (const id of OFFSITE_IDENTITY_FILES) {
      expect(scanned, `required off-site file ${id} not scanned`).toContain(id);
    }
    expect(violations, `\n${report(violations)}\n`).toEqual([]);
  });
});

// -- harness rows: the scanner itself ---------------------------------------

const page = (body: string, head = "") =>
  `<!DOCTYPE html><html><head>${head}<meta http-equiv="Content-Security-Policy" content="default-src 'self'; form-action 'self' https://app.soleur.ai https://buttondown.com;"></head><body><main>${body}</main></body></html>`;

const red = (s: string, opts: Partial<ScanOpts> = {}) =>
  scanSentences([s], "x", { claims: true, caasAny: false, ...opts }).map((v) => v.rule);
const rulesOf = (html: string, rel: string) => scanHtmlPage(html, rel).map((v) => v.rule);

function withTempDir<T>(prefix: string, fn: (dir: string) => T): T {
  const dir = mkdtempSync(join(tmpdir(), prefix));
  try {
    return fn(dir);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

describe("Guard 1 harness", () => {
  test("H1: a priced Offer reached ONLY through JSON-LD extraction is red", () => {
    const html = page(
      "<p>Nothing priced in the visible text.</p>",
      `<script type="application/ld+json">{"@context":"https://schema.org","@type":"SoftwareApplication","name":"X","offers":[{"@type":"Offer","price":"49","priceCurrency":"USD"}]}</script>`,
    );
    expect(rulesOf(html, "index.html")).toContain("jsonld-priced-offer");
    // and the free self-hosted offer stays allowed
    const free = page("", `<script type="application/ld+json">{"@type":"Offer","price":"0"}</script>`);
    expect(scanHtmlPage(free, "index.html")).toEqual([]);
  });

  test("JSON-LD prices are red whatever the @type: untyped offers, bare price keys, MonetaryAmount, string offers", () => {
    const ld = (j: string) => rulesOf(page("", `<script type="application/ld+json">${j}</script>`), "blog/x/index.html");
    expect(ld(`{"@type":"Product","offers":{"price":"99"}}`), "untyped offer").toContain("jsonld-priced-offer");
    expect(ld(`{"@type":"Service","price":"299","priceCurrency":"EUR"}`), "price on a Service").toContain("jsonld-priced-offer");
    expect(ld(`{"@type":"Thing","priceSpecification":{"price":12}}`), "priceSpecification").toContain("jsonld-priced-offer");
    expect(ld(`{"@type":"MonetaryAmount","value":500,"currency":"USD"}`), "MonetaryAmount").toContain("jsonld-priced-offer");
    expect(ld(`{"@type":"Product","offers":"299"}`), "bare string offer").toContain("jsonld-priced-offer");
    expect(ld(`{"@type":"Product","offers":{"price":"0","priceCurrency":"USD"}}`), "free offer").toEqual([]);
    expect(ld(`{"@type":"MonetaryAmount","value":0}`), "zero MonetaryAmount").toEqual([]);
  });

  test("microdata itemprop=price with a non-zero content is a priced offer", () => {
    expect(rulesOf(page(`<div itemscope><meta itemprop="price" content="99"></div>`), "blog/x/index.html")).toContain("microdata-priced-offer");
    expect(rulesOf(page(`<div itemscope><meta itemprop="price" content="0"></div>`), "blog/x/index.html")).toEqual([]);
  });

  test("H2 must-PASS: a negated 24/7 mention", () => {
    expect(scanHtmlPage(page("<p>Escalation runs in business hours, not 24/7.</p>"), "ai-cto/index.html")).toEqual([]);
    expect(rulesOf(page("<p>Our team is on call 24/7.</p>"), "ai-cto/index.html")).toContain("24-7");
  });

  test("H3: pre-cutoff is read from the parsed BlogPosting datePublished, not the first regex hit", () => {
    const post = (ld: string) => `${page("<p>Polsia costs $49/month.</p>")}<script type="application/ld+json">${ld}</script>`;
    expect(isPreCutoffPost("blog/soleur-vs-polsia/index.html", post(`{"@type":"BlogPosting","datePublished":"2026-03-26"}`))).toBe(true);
    expect(isPreCutoffPost("blog/soleur-vs-polsia/index.html", post(`{"@type":"BlogPosting","datePublished":"${CUTOFF}"}`))).toBe(false);
    // An older date on some OTHER object (a quoted review, a WebPage) must not make a new post a dated record.
    const decoy = post(`[{"@type":"Review","datePublished":"2026-01-01"},{"@type":"BlogPosting","datePublished":"${CUTOFF}"}]`);
    expect(isPreCutoffPost("blog/x/index.html", decoy)).toBe(false);
    expect(isPreCutoffPost("blog/x/index.html", post(`{"@type":"WebPage","datePublished":"2026-01-01"}`)), "no BlogPosting").toBe(false);
    expect(isPreCutoffPost("about/index.html", post(`{"@type":"BlogPosting","datePublished":"2026-03-26"}`)), "not under blog/").toBe(false);
  });

  test("pre-cutoff posts: the article body is a dated record, the layout around it is still scanned", () => {
    const post = (chrome: string) =>
      `<!DOCTYPE html><html><head><title>Stop hiring: a Polsia review</title><meta name="description" content="Polsia costs $49/month."><script type="application/ld+json">{"@type":"BlogPosting","datePublished":"2026-03-26","headline":"Soleur is the Company-as-a-Service platform"}</script></head><body><header><nav><a href="/">Soleur</a></nav></header><section class="hero"><h1>Soleur hosted is $299/month</h1></section><div class="prose"><div><p>Polsia costs $49/month.</p></div><p>Stop hiring.</p></div>${chrome}</body></html>`;
    const layout = (chrome: string) => scanHtmlPage(layoutRegion(post(chrome)), "blog/old/index.html").map((v) => v.rule);
    expect(layout("<footer><p>Free and open source.</p></footer>"), "body, h1, title, meta, JSON-LD dropped").toEqual([]);
    expect(layout("<footer><p>Stop hiring. Hosted plans are $99/month.</p></footer>"), "chrome still red").toEqual(
      expect.arrayContaining(["stop-hiring", "soleur-recurring-price"]),
    );
    expect(layout('<aside><div class="prose"><p>Hosted plans are $99/month.</p></div></aside>'), "only the FIRST prose is the record").toContain(
      "soleur-recurring-price",
    );
  });

  test("a dated title quoted as a link in a series rail is the record; the label around it is still scanned", () => {
    const dated = new Set(datedRecordSentences(page("<h1>The Billion-Dollar Solo Founder Stack (2026)</h1>")));
    const rail = (label: string) =>
      page(`<ul><li><a href="/blog/stack/">The Billion-Dollar Solo Founder Stack (2026)</a> ${label}</li></ul>`);
    expect(scanHtmlPage(rail("— pillar"), "blog/new/index.html", dated)).toEqual([]);
    expect(scanHtmlPage(rail("— build a billion-dollar company"), "blog/new/index.html", dated).map((v) => v.rule)).toContain("billion-dollar");
    expect(scanHtmlPage(rail("— pillar"), "vision/index.html", dated).map((v) => v.rule), "outside blog/").toContain("billion-dollar");
  });

  test("dated-record excuses apply on blog/ pages only", () => {
    const post = page("<h1>The One-Person Billion-Dollar Company</h1>");
    const dated = new Set(datedRecordSentences(post));
    const card = page("<h2>The One-Person Billion-Dollar Company</h2>");
    expect(scanHtmlPage(card, "blog/index.html", dated)).toEqual([]);
    expect(scanHtmlPage(card, "vision/index.html", dated).map((v) => v.rule), "outside blog/").toContain("billion-dollar");
  });

  test("distribution scanner: post-cutoff unparked files (recursive, CRLF) are scanned and red; parked and pre-cutoff skipped; undated is red", () => {
    withTempDir("segment-b-dist-", (dir) => {
      const md = (date: string, status: string, body: string, title = "") =>
        `---\n${date ? `publish_date: "${date}"\n` : ""}status: ${status}\n${title ? `title: "${title}"\n` : ""}---\n\n${body}\n`;
      writeFileSync(join(dir, "a-new.md"), md(CUTOFF, "scheduled", "Stop hiring. Start delegating."));
      writeFileSync(join(dir, "b-parked.md"), md(CUTOFF, "parked", "Stop hiring."));
      writeFileSync(join(dir, "c-old.md"), md("2026-11-01", "published", "Stop hiring."));
      mkdirSync(join(dir, "x"));
      writeFileSync(join(dir, "x", "d-nested.md"), md(CUTOFF, "draft", "Fine copy.", "Soleur runs your company").replace(/\n/g, "\r\n"));
      writeFileSync(join(dir, "e-undated.md"), md("", "draft", "Fine copy."));
      writeFileSync(join(dir, "f-list.md"), md(CUTOFF, "draft", "Why founders apply:\n- Hosted plans cost money\n- We charge nothing until $500 of work"));
      const { scanned, violations } = scanDistribution(dir, CUTOFF);
      expect(scanned).toEqual(["a-new.md", "f-list.md", "x/d-nested.md"]);
      const by = (f: string) => violations.filter((v) => v.where.endsWith(f)).map((v) => v.rule);
      expect(by("a-new.md")).toEqual(["stop-hiring"]);
      expect(by("x/d-nested.md"), "frontmatter title, nested dir, CRLF").toEqual(["runs-your"]);
      expect(by("e-undated.md")).toEqual([]);
      writeFileSync(join(dir, "f-undated-scheduled.md"), md("", "scheduled", "Fine copy."));
      expect(scanDistribution(dir, CUTOFF).violations.filter((v) => v.where.endsWith("f-undated-scheduled.md")).map((v) => v.rule)).toEqual(["distribution-no-publish-date"]);
      // list items are separate sentences: the $500 attaches to "We charge" only
      expect(violations.filter((v) => v.where.endsWith("f-list.md")).map((v) => v.text)).toEqual(["We charge nothing until $500 of work"]);
    });
  });

  test("outreach scanner: Subject lines are scanned; a bare > line is a paragraph boundary", () => {
    withTempDir("segment-b-outreach-", (dir) => {
      const f = join(dir, "t.md");
      writeFileSync(f, "# T\n\n**Subject:** Stop hiring engineers\n\n> Hi,\n>\n> Hosted is private\n>\n> Pricing: ask us about $0 to start\n");
      const v = scanOutreach(f).violations;
      expect(v.map((x) => x.rule)).toEqual(["stop-hiring"]);
      writeFileSync(f, "> Our plans\n>\n> start at $99.\n");
      expect(scanOutreach(f).violations, "the bare > separates the noun from the amount").toEqual([]);
      writeFileSync(f, "> Our plans\n> start at $99.\n");
      expect(scanOutreach(f).violations.map((x) => x.rule)).toEqual(["soleur-price"]);
    });
  });

  test("queue scanner: open Segment B / Auto-Discovered rows with CaaS, a Soleur price or a Tier 3 name are red", () => {
    const md = [
      "## Segment B Topics",
      "",
      "| Page | Keywords | Status |",
      "|---|---|---|",
      "| **How to keep a SaaS running** | saas maintenance | Queued |",
      "| **Company-as-a-Service explained** | caas | Queued |",
      "| **Soleur vs Polsia** | polsia alternative | Queued |",
      "| **Our hosted plan is $299/month** | pricing | Queued |",
      "| **Soleur vs Polsia (old)** | x | **PUBLISHED** |",
      "",
      "## Priority 2",
      "| Page | Status |",
      "|---|---|",
      "| **Company-as-a-Service guide** | Queued |",
      "",
      "## Auto-Discovered Topics",
      "| Topic | Keywords | Source | Generated Date |",
      "|---|---|---|---|",
      "| Company-as-a-Service playbook | caas | growth plan | 2026-05-14 |",
      "| Notion AI vs an AI CTO | notion | growth plan | |",
    ].join("\n");
    const { rows, violations } = scanQueue(md, ["Notion", "Polsia"]);
    expect(rows).toBe(5);
    expect(violations.map((v) => `${v.rule}@${v.where.replace("seo-refresh-queue.md: ", "")}`).sort()).toEqual(
      [
        "caas-as-current-offer@Company-as-a-Service explained",
        "queue-tier3-competitor@Notion AI vs an AI CTO",
        "queue-tier3-competitor@Soleur vs Polsia",
        "soleur-recurring-price@Our hosted plan is $299/month",
      ].sort(),
    );
  });

  test("Tier 3 names come from the report's Tier 3 table minus the Segment B-allowed Tier 0 names", () => {
    const report = [
      "## Tier 0: Primary",
      "| Competitor | x |",
      "| **DIY AI Builders (Lovable / Bolt)** | x |",
      "## Tier 3: CaaS",
      "| Competitor | x |",
      "| **Polsia** | x |",
      "| **Cofounder (cofounder.co)** [Added] | x |",
      "| **Lovable.dev** | x |",
      "| **Warp Factories / Open Factory Spec (OFS)** | x |",
      "## Tier 4",
      "| **CrewAI** | x |",
    ].join("\n");
    const cron = "- Queue rows: may only be Segment B topics or Tier 0 alternatives (agencies, Devin/Cofounder, Cursor). NEVER add a Tier 3 row.";
    expect(tier3Competitors(report, cron)).toEqual(["Polsia", "Warp"]);
  });

  test("H4: scanning an empty directory scans 0 files (the identity test above turns that red)", () => {
    withTempDir("segment-b-empty-", (empty) => expect(scanSite(empty).scanned).toEqual([]));
  });

  test("totality: every build file is scanned or allowlisted; unknown files, _headers/_redirects and symlinks are red", () => {
    withTempDir("segment-b-total-", (dir) => {
      writeFileSync(join(dir, "index.html"), page("<p>Free.</p>"));
      writeFileSync(join(dir, "logo.png"), "");
      writeFileSync(join(dir, "CNAME"), "soleur.ai");
      writeFileSync(join(dir, "foo.json"), "{}");
      writeFileSync(join(dir, "_headers"), "/*\n  X-Frame-Options: DENY\n");
      symlinkSync(join(dir, "index.html"), join(dir, "alias.html"));
      const { violations, classified } = scanSite(dir);
      const redFiles = violations.filter((v) => v.rule === "unclassified-build-file").map((v) => v.where).sort();
      expect(redFiles).toEqual(["_headers", "alias.html", "foo.json"]);
      expect(violations.find((v) => v.where === "_headers")?.text).toContain("must be scanned");
      expect(classified.find((c) => c.rel === "logo.png")?.kind).toBe("asset");
      expect(classified.find((c) => c.rel === "index.html")?.kind).toBe("scanned");
      expect(classify("legal/terms/index.html")).toEqual({ rel: "legal/terms/index.html", kind: "scanned", reason: "html" });
      expect(classify("robots.txt").kind).toBe("asset");
      expect(classify("blog/feed.xml").kind).toBe("scanned");
      expect(classify("_redirects").kind).toBe("red");
      expect(classify("img/photo.webp").kind, "an unlisted image type").toBe("red");
    });
  });

  test("blog/feed.xml: the feed-level title and subtitle are scanned, entries are not", () => {
    const feed = (sub: string) =>
      `<?xml version="1.0"?><feed><title>Soleur Blog</title><subtitle>${sub}</subtitle><entry><title>Company-as-a-Service history</title></entry></feed>`;
    expect(feedHeadTexts(feed("x"))).toEqual(["Soleur Blog", "x"]);
    withTempDir("segment-b-feed-", (dir) => {
      mkdirSync(join(dir, "blog"));
      writeFileSync(join(dir, "blog", "feed.xml"), feed("Insights on agentic engineering and company-as-a-service"));
      expect(scanSite(dir).violations.map((v) => v.rule)).toContain("caas-as-current-offer");
      writeFileSync(join(dir, "blog", "feed.xml"), feed("Insights on AI engineering for non-technical SaaS founders"));
      expect(scanSite(dir).violations).toEqual([]);
    });
  });

  test("rule fixtures: each banned claim, CaaS-as-offer and price shape is red; MRR bands and hire costs are not prices", () => {
    expect(red("Soleur is fully autonomous.")).toContain("fully-autonomous");
    expect(red("Soleur is not fully autonomous: you approve every change.")).toEqual([]);
    expect(red("Soleur will replace your CTO.")).toContain("replace-your-cto");
    expect(red("Bad deploys get automatic rollback.")).toContain("automatic-rollback");
    expect(red("We are SOC 2 compliant.")).toContain("compliance-claim");
    expect(red("An AI CTO that secures your SaaS.")).toContain("secures");
    expect(red("Soleur runs your company.")).toContain("runs-your");
    expect(red("Soleur runs your engineering.")).toContain("runs-your");
    expect(red("The AI CTO runs your test suite before every change.")).toEqual([]);
    expect(red("Build a billion-dollar company alone.")).toContain("billion-dollar");
    expect(red("Stop hiring. Start delegating.")).toContain("stop-hiring");
    expect(red("AI agents across 8 departments.")).toContain("8-departments");
    expect(red("60+ agents at your command.")).toContain("60-agents");
    expect(red("Soleur is the Company-as-a-Service platform.")).toContain("caas-as-current-offer");
    expect(red("Company-as-a-Service is the Phase 2+ vision.")).toEqual([]);
  });

  test("CaaS offer phrasings: reversed orders, the abbreviation, and U+2010/U+2011/U+2013 separators", () => {
    const sep = (c: string) => `Soleur is the Company${c}as${c}a${c}Service platform.`;
    for (const c of ["\u2010", "\u2011", "\u2013"]) expect(red(sep(c)), `U+${c.charCodeAt(0).toString(16)}`).toContain("caas-as-current-offer");
    for (const s of [
      "Try our CaaS platform today.",
      "Try our Company-as-a-Service platform today.",
      "We are a CaaS for builders.",
      "We're a Company-as-a-Service for builders.",
      "CaaS, built by Soleur.",
      "Company-as-a-Service, built by Soleur.",
    ]) {
      expect(red(s), s).toContain("caas-as-current-offer");
    }
    expect(red("CaaS once meant Container-as-a-Service.")).toEqual([]);
  });

  test("CaaS on offer pages: any mention is red except the footer's vision link", () => {
    expect(rulesOf(page("<p>Company-as-a-Service is our long-term vision.</p>"), "index.html")).toContain("caas-as-current-offer");
    expect(rulesOf(page("<p>We think about CaaS a lot.</p>"), "getting-started/index.html")).toContain("caas-as-current-offer");
    expect(scanHtmlPage(page(`<footer><ul><li><a href="/company-as-a-service/">Company-as-a-Service (vision)</a></li></ul></footer>`), "index.html")).toEqual([]);
    expect(scanHtmlPage(page("<p>Company-as-a-Service is our long-term vision.</p>"), "blog/index.html")).toEqual([]);
  });

  test("price rule: widened offer nouns and Stripe tier forms; bare SaaS is not an offer noun", () => {
    expect(red("Hosted plans start at $99/month.")).toContain("soleur-recurring-price");
    expect(red("Beta Tester seats are $500.")).toContain("soleur-price");
    expect(red("Hosted onboarding is a one-time EUR 2,000.")).toContain("soleur-price");
    expect(red("Hosted onboarding is a one-time €2,000.")).toContain("soleur-price");
    for (const s of [
      "The AI CTO is $1,000.",
      "Your AI Engineering Department for $2,500.",
      "The Engineering Department is EUR 900.",
      "Design partners pay $300.",
      "Beta Testers pay $300.",
      "The price is $300.",
      "Pricing: $300.",
      "A setup fee of $300.",
      "Each seat is $30.",
      "A retainer of $3,000.",
      "Onboarding is $300.",
      "It costs $300.",
      "The Startup tier is $300.",
      "The Scale plan is $300.",
      "The Solo tier: $30.",
    ]) {
      expect(red(s), s).toEqual(expect.arrayContaining([expect.stringMatching(/^soleur-(?:recurring-)?price$/)]));
    }
    expect(red("Your SaaS earns $300 a day.")).toEqual([]);
    expect(red("Scale your SaaS past $300.")).toEqual([]);
    expect(red("The self-hosted plugin is $0.")).toEqual([]);
    expect(red("Get $49/month founder pricing.")).toEqual(expect.arrayContaining(["retired-tier-price", "founder-pricing"]));
    expect(red("Beta: SaaS, pre-revenue to $10K MRR, EU or US.")).toEqual([]);
    expect(red("A fractional CTO costs $18,000/mo.")).toEqual([]);
  });

  test("price rule: vendor names, third-party plan names, spending caps and ranges excuse; a self-reference never does", () => {
    expect(red("Devin dropped its price from $500 to $20 per month.")).toEqual([]);
    expect(red("Cognition cut the entry price from 500 dollars per month to 20 dollars per month.")).toEqual([]);
    expect(red("Free version; Pro 20 dollars per month; team and enterprise pricing above that")).toEqual([]);
    expect(red("Per-tenant hourly API cost cap (default $20/hr, configurable per founder).")).toEqual([]);
    expect(red("Our Pro plan is $99/month.")).toContain("soleur-recurring-price");
    expect(red("Soleur Enterprise costs $5,000.")).toContain("soleur-price");
    expect(red("Hosted is $299/month (less than Devin).")).toContain("soleur-recurring-price");
    expect(red("Plans run from $99 to $299 per month.")).toContain("soleur-recurring-price");
    expect(red("AI CMO: Marketing Leadership Without the $240K Salary (2026) | Soleur"), "a title suffix is its own clause").toEqual([]);
  });

  test("price rule: an excuse word excuses only the amount in its own clause", () => {
    expect(red("Soleur hosted is $299/month, less than a fractional CTO.")).toContain("soleur-recurring-price");
    expect(red("Soleur hosted is $299/month versus a fractional CTO.")).toContain("soleur-recurring-price");
    expect(red("Plans cost $299; a fractional CTO costs $18,000/mo.")).toContain("soleur-recurring-price");
    expect(red("A fractional CTO costs $18,000/mo, an agency retainer $9,000.")).toEqual([]);
    expect(red("Most founders at $10K MRR pay a freelancer $4,000 a month.")).toEqual([]);
  });

  test("money shapes: trailing currency, fullwidth dollar, decoded entities; retired tiers in every currency", () => {
    for (const s of ["Plans are 299€.", "Plans are 299 £.", "Plans are 299 GBP.", "Plans are CHF 299.", "Plans are 299 pounds.", "Plans are \uFF04299."]) {
      expect(red(s), s).toContain("soleur-price");
    }
    expect(red(decodeEntities("Plans are &euro;299."))).toContain("soleur-price");
    expect(red(decodeEntities("Plans are &pound;299."))).toContain("soleur-price");
    expect(red(decodeEntities("Plans are &dollar;299."))).toContain("soleur-price");
    expect(rulesOf(page("<p>Hosted is &dollar;299 per month.</p>"), "blog/x/index.html")).toContain("soleur-recurring-price");
    for (const s of ["It was £49.", "It was 149€.", "It was 499 GBP.", "It was 49 dollars.", "It was USD 149."]) {
      expect(red(s, { claims: false }), s).toContain("retired-tier-price");
    }
    expect(red("Version 1.49 shipped in 2026.")).toEqual([]);
    // the lookbehind keeps a long digit run linear (no retry from every position)
    const t0 = performance.now();
    red("Hosted " + "1".repeat(20000) + "x");
    expect(performance.now() - t0).toBeLessThan(500);
  });

  test("price-on-offer-page: any non-zero amount on the offer pages; /pricing/ allows money only in the mrr_band fieldset", () => {
    for (const rel of ["index.html", "about/index.html", "ai-cto/index.html", "getting-started/index.html"]) {
      expect(rulesOf(page("<p>Fractional CTOs often bill $15,000 a month.</p>"), rel), rel).toContain("price-on-offer-page");
      expect(scanHtmlPage(page("<p>The self-hosted plugin is $0.</p>"), rel), rel).toEqual([]);
    }
    expect(rulesOf(page("<p>Fractional CTOs often bill $15,000 a month.</p>"), "blog/x/index.html")).toEqual([]);
    const chips = `<fieldset class="apply-choice"><legend>Monthly recurring revenue</legend><div class="apply-chips"><label><input type="radio" name="mrr_band" value="0"><span>$0</span></label><label><input type="radio" name="mrr_band" value="up_to_10k"><span>Up to $10K</span></label><label><input type="radio" name="mrr_band" value="over_10k"><span>Over $10K</span></label></div></fieldset>`;
    expect(scanHtmlPage(page(`<form>${chips}</form>`), "pricing/index.html")).toEqual([]);
    expect(rulesOf(page(`<form>${chips}</form><p>Agencies charge $9,000.</p>`), "pricing/index.html")).toContain("price-on-offer-page");
    expect(rulesOf(page(`<form>${chips.replace(/mrr_band/g, "team_size")}</form>`), "pricing/index.html")).toContain("price-on-offer-page");
    expect(red("Agencies charge $9,000.", { strictMoney: true })).toEqual(["price-on-offer-page"]);
    expect(red("Pre-revenue to $10K MRR.", { strictMoney: true })).toEqual([]);
    expect(red("SaaS, pre-revenue to $10K in monthly revenue.", { strictMoney: true })).toEqual([]);
    expect(red("Pre-revenue to $10K MRR, and the AI CTO is $299.", { strictMoney: true })).toContain("price-on-offer-page");
  });

  test("CSP rule: every CSP meta with a form-action keeps app.soleur.ai", () => {
    const html = page("").replace(" https://app.soleur.ai", "");
    expect(cspViolations(html, "index.html").map((v) => v.rule)).toContain("csp-form-action-app");
    expect(cspViolations(page(""), "index.html")).toEqual([]);
    const second = page("", `<META HTTP-EQUIV='content-security-policy' CONTENT="form-action 'self'">`);
    expect(cspViolations(second, "index.html").map((v) => v.rule), "a second, stricter CSP meta").toContain("csp-form-action-app");
    expect(cspViolations("<html><head></head></html>", "x.html").map((v) => v.rule)).toEqual(["csp-missing"]);
  });

  test("legal pages enforce the CaaS, banned-claim, price, and JSON-LD rules like every other non-vision page", () => {
    expect(
      rulesOf(page("<p>Soleur -- Company-as-a-Service Platform.</p>"), "legal/terms-and-conditions/index.html"),
      "body CaaS offer",
    ).toContain("caas-as-current-offer");
    expect(
      rulesOf(page("<p>The Service is a Company-as-a-Service platform operated by Jikigai.</p>"), "legal/terms-and-conditions/index.html"),
      "legal-entity defined-term CaaS mention",
    ).toContain("caas-as-current-offer");
    expect(
      rulesOf(
        page("<p><strong>Last Updated:</strong> December 13, 2026 (replaced 'Soleur -- Company-as-a-Service Platform' wording).</p>"),
        "legal/terms-and-conditions/index.html",
      ),
      "Last Updated CaaS self-match",
    ).toContain("caas-as-current-offer");
    expect(
      rulesOf(page("<p>The cookie secures this exchange.</p>"), "legal/cookie-policy/index.html"),
      "banned secures claim",
    ).toContain("secures");
    expect(
      rulesOf(page("<p>Article 28 GDPR-compliant data processing terms.</p>"), "legal/data-protection-disclosure/index.html"),
      "banned compliance claim",
    ).toContain("compliance-claim");
    expect(
      rulesOf(page("<p>Plans are $49/month.</p>"), "legal/terms-and-conditions/index.html"),
      "retired tier price",
    ).toContain("retired-tier-price");
    expect(
      rulesOf(page("<p>Jikigai bills $299/month for the Service.</p>"), "legal/terms-and-conditions/index.html"),
      "Jikigai recurring price",
    ).toContain("soleur-recurring-price");
    expect(
      rulesOf(page("<p>Jikigai charges a $299/month Pro subscription.</p>"), "legal/terms-and-conditions/index.html"),
      "Jikigai self-reference beats third-party tier excuse",
    ).toContain("soleur-recurring-price");
    expect(
      rulesOf(page("<p>Jikigai charges a $299 onboarding fee.</p>"), "legal/terms-and-conditions/index.html"),
      "Jikigai non-recurring price",
    ).toContain("soleur-price");
    expect(
      rulesOf(
        page("", `<script type="application/ld+json">{"@type":"Offer","price":"49","priceCurrency":"USD"}</script>`),
        "legal/terms-and-conditions/index.html",
      ),
      "JSON-LD priced Offer",
    ).toContain("jsonld-priced-offer");
    expect(
      rulesOf(page(`<data itemprop="price" content="0" value="49">$49</data>`), "legal/terms-and-conditions/index.html"),
      "microdata data[value] price not shadowed by content=0",
    ).toContain("microdata-priced-offer");
    expect(
      rulesOf(page(`<meta itemprop="lowPrice" content="49">`), "legal/terms-and-conditions/index.html"),
      "microdata lowPrice content",
    ).toContain("microdata-priced-offer");
    const cleanLegal = page(
      `<p>Soleur -- AI Engineering Department.</p><footer><a href="/company-as-a-service/">Company-as-a-Service (vision)</a></footer>`,
    );
    expect(scanHtmlPage(cleanLegal, "legal/terms-and-conditions/index.html"), "clean Segment B legal page with footer vision link").toEqual([]);
  });

  test("legal pages: scanSite enforces claim rules on the second legal page in lexicographical order and llms.txt scans vision-entry tails", () => {
    const cleanLegal = page(
      `<p>Soleur -- AI Engineering Department.</p><footer><a href="/company-as-a-service/">Company-as-a-Service (vision)</a></footer>`,
    );
    withTempDir("segment-b-legal-second-", (dir) => {
      mkdirSync(join(dir, "legal", "acceptable-use-policy"), { recursive: true });
      mkdirSync(join(dir, "legal", "privacy-policy"), { recursive: true });
      writeFileSync(join(dir, "legal", "acceptable-use-policy", "index.html"), cleanLegal);
      writeFileSync(
        join(dir, "legal", "privacy-policy", "index.html"),
        page("<p>The Service is a Company-as-a-Service platform operated by Jikigai.</p>"),
      );
      writeFileSync(
        join(dir, "llms.txt"),
        `- ${LLMS_CAAS_VISION_ENTRY} The long-term vision, starting at $49/month.\n`,
      );
      const { scanned, violations } = scanSite(dir);
      expect(scanned).toEqual([
        "legal/acceptable-use-policy/index.html",
        "legal/privacy-policy/index.html",
        "llms.txt",
      ]);
      expect(violations.map((v) => `${v.where}:${v.rule}`)).toEqual([
        "legal/privacy-policy/index.html:caas-as-current-offer",
        "llms.txt:retired-tier-price",
        "llms.txt:price-on-offer-page",
      ]);
    });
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
    expect(rulesOf(page(body), "company-as-a-service/index.html")).toContain("caas-as-current-offer");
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

  test("vision banner: hidden ancestors, unclosed or void elements, case-insensitive close tags, href read from <a>", () => {
    const ok = '<p>Phase 2+ vision. <a href="/ai-cto/">Today</a></p>';
    expect(visionBannerIssue(page(`<ASIDE data-phase2-vision>${ok}</aside>`)), "upper-case open tag").toBeNull();
    expect(visionBannerIssue(page(`<aside data-phase2-vision><aside>x</aside>${ok}</ASIDE>`)), "nested same-name element").toBeNull();
    for (const [label, wrap] of [
      ["hidden ancestor", (b: string) => `<div hidden>${b}</div>`],
      ["aria-hidden ancestor", (b: string) => `<section aria-hidden="true">${b}</section>`],
      ["display:none ancestor", (b: string) => `<div style="display: none">${b}</div>`],
      ["sr-only ancestor", (b: string) => `<div class="x sr-only">${b}</div>`],
      ["visually-hidden ancestor", (b: string) => `<div class="visually-hidden">${b}</div>`],
    ] as const) {
      expect(visionBannerIssue(page(wrap(`<aside data-phase2-vision>${ok}</aside>`))), label).toContain("hidden");
    }
    expect(visionBannerIssue(page(`<aside data-phase2-vision>${ok}`)), "unclosed").toContain("never closed");
    expect(visionBannerIssue(page(`<img data-phase2-vision alt="Phase 2+ vision">${ok}`)), "void").toContain("void");
    expect(visionBannerIssue(page(`<aside data-phase2-vision><p>Phase 2+ vision.</p><div data-href="/ai-cto/">x</div></aside>`)), "href on a non-<a>").toContain("link /ai-cto/");
    expect(visionBannerIssue(page(`<aside data-phase2-vision><p>Phase 2+ vision. <a class="x" href='/ai-cto/'>Today</a></p></aside>`)), "single-quoted href").toBeNull();
  });

  test("vision metadata: <title> and meta description must both say vision", () => {
    const head = (t: string, d: string) => page("", `<title>${t}</title><meta name="description" content="${d}">`);
    expect(visionMetaIssue(head("Soleur Vision: Company-as-a-Service", "The Phase 2+ vision."))).toBeNull();
    expect(visionMetaIssue(head("Company-as-a-Service | Soleur", "The Phase 2+ vision."))).toContain("<title>");
    expect(visionMetaIssue(head("Soleur vision", "AI agents for every department."))).toContain("meta description");
    expect(visionMetaIssue(page("", "<title>Vision</title>"))).toContain("meta description");
  });

  test("JSON-LD written with extra attributes or single quotes is still scanned", () => {
    const priced = `{"@type":"Offer","price":"49"}`;
    for (const tag of [`<script type='application/ld+json'>`, `<script id="x" type="application/ld+json" nonce="n">`]) {
      expect(rulesOf(page("", `${tag}${priced}</script>`), "index.html"), tag).toContain("jsonld-priced-offer");
    }
  });

  test("crawler-read attributes are scanned: og/twitter content, alt, aria-label, title", () => {
    const rules = (html: string) => rulesOf(html, "about/index.html");
    expect(rules(page("", `<meta property="og:description" content="Soleur runs your company.">`))).toContain("runs-your");
    expect(rules(page(`<img src="x.png" alt="An AI CTO that secures your SaaS.">`))).toContain("secures");
    expect(rules(page(`<a href="/" aria-label="Stop hiring.">Home</a>`))).toContain("stop-hiring");
    expect(rules(page("", `<meta name="viewport" content="Soleur runs your company.">`)), "non-text meta is not copy").toEqual([]);
  });

  test("more channels: <noscript>, control values, aria-description, meta keywords/author/application-name", () => {
    const rules = (html: string) => rulesOf(html, "blog/x/index.html");
    expect(rules(page("<noscript><p>Stop hiring.</p></noscript>"))).toContain("stop-hiring");
    expect(rules(page(`<input type="submit" value="Stop hiring">`))).toContain("stop-hiring");
    expect(rules(page(`<input type="button" value="Stop hiring">`))).toContain("stop-hiring");
    expect(rules(page(`<button value="Stop hiring">Go</button>`))).toContain("stop-hiring");
    expect(rules(page(`<input type="email" value="Stop hiring">`)), "a text field's value is not a label").toEqual([]);
    expect(rules(page(`<a href="/" aria-description="Stop hiring.">Home</a>`))).toContain("stop-hiring");
    for (const name of ["keywords", "author", "application-name"]) {
      expect(rules(page("", `<meta name="${name}" content="Stop hiring">`)), name).toContain("stop-hiring");
    }
  });

  test("segmenter: a terminator before a closing quote or paren, and an ellipsis, end a sentence; new block tags are boundaries", () => {
    expect(sentencesOf('He said "Plans are open." Hosted costs nothing.')).toEqual(['He said "Plans are open."', "Hosted costs nothing."]);
    expect(sentencesOf("(Plans are open.) Hosted costs nothing.")).toEqual(["(Plans are open.)", "Hosted costs nothing."]);
    expect(sentencesOf("\u201cStop!\u201d Hosted costs nothing.")).toEqual(["\u201cStop!\u201d", "Hosted costs nothing."]);
    expect(sentencesOf("Wait\u2026 Hosted costs nothing.")).toEqual(["Wait\u2026", "Hosted costs nothing."]);
    // the split keeps the next sentence's excuse word away from a Soleur amount
    expect(red('Plans are $299/month." A fractional CTO costs more.'), "unsplit, the excuse reaches").toEqual([]);
    expect(scanSentences(sentencesOf('Plans are $299/month." A fractional CTO costs more.'), "x", { claims: false, caasAny: false }).map((v) => v.rule)).toContain(
      "soleur-recurring-price",
    );
    for (const tag of ["option", "dialog", "menu", "hgroup", "search", "thead", "title"]) {
      expect(sentencesOf(visibleText(`Pay with your Claude Pro plan<${tag}>Self-hosted is free</${tag}>Next thing`)), tag).toEqual([
        "Pay with your Claude Pro plan",
        "Self-hosted is free",
        "Next thing",
      ]);
    }
  });

  test("off-site scanner mutation harness: rows 1-5 (retired prices incl .00, JSX/query/multi-line /pricing & AI org, exact missing roots/files, second-member component/manifest, entity-decoded template, symlinks, README, DSH package & market index)", () => {
    const seedCleanRoot = (dir: string) => {
      mkdirSync(join(dir, "apps/web-platform/app"), { recursive: true });
      mkdirSync(join(dir, "apps/web-platform/components"), { recursive: true });
      mkdirSync(join(dir, "apps/web-platform/supabase/templates"), { recursive: true });
      mkdirSync(join(dir, "plugins/soleur/.a-plugin"), { recursive: true });
      mkdirSync(join(dir, "plugins/soleur/commands"), { recursive: true });
      mkdirSync(join(dir, ".claude-plugin"), { recursive: true });
      mkdirSync(join(dir, ".agents/plugins"), { recursive: true });
      mkdirSync(join(dir, ".cursor-plugin"), { recursive: true });
      mkdirSync(join(dir, "infra/github"), { recursive: true });
      mkdirSync(join(dir, "packages/dsh-plugin"), { recursive: true });
      mkdirSync(join(dir, "packages/opencode-plugin"), { recursive: true });
      writeFileSync(join(dir, "apps/web-platform/app/layout.tsx"), 'export const desc = "AI Engineering Department";\n');
      writeFileSync(join(dir, "apps/web-platform/components/a-clean.tsx"), 'export const ok = "Beta Program";\n');
      writeFileSync(join(dir, "apps/web-platform/supabase/templates/confirmation.html"), "<p>Soleur — your AI Engineering Department</p>\n");
      writeFileSync(join(dir, "plugins/soleur/.a-plugin/plugin.json"), '{"name":"soleur","description":"AI Engineering Department"}\n');
      writeFileSync(join(dir, ".claude-plugin/marketplace.json"), '{"name":"soleur","description":"AI Engineering Department"}\n');
      writeFileSync(join(dir, ".agents/plugins/marketplace.json"), '{"name":"soleur"}\n');
      writeFileSync(join(dir, ".cursor-plugin/marketplace.json"), '{"name":"soleur"}\n');
      writeFileSync(join(dir, "infra/github/soleur-marketplace-manifest.json"), '{"name":"soleur-marketplace","description":"AI Engineering Department"}\n');
      writeFileSync(join(dir, "packages/dsh-plugin/package.json"), '{"name":"@soleur/dsh","description":"Soleur plugin bundle for DSH"}\n');
      writeFileSync(join(dir, "packages/dsh-plugin/README.md"), "# @soleur/dsh\n\nYour AI Engineering Department.\n");
      writeFileSync(join(dir, "packages/opencode-plugin/package.json"), '{"name":"@soleur/opencode","description":"AI Engineering Department"}\n');
      writeFileSync(join(dir, "packages/opencode-plugin/README.md"), "# @soleur/opencode\n\nYour AI Engineering Department.\n");
      writeFileSync(join(dir, "plugins/soleur/commands/help.md"), "Soleur - Your AI Engineering Department\n");
      writeFileSync(join(dir, "README.md"), "# soleur\n\nYour AI Engineering Department.\n");
      writeFileSync(join(dir, "plugins/soleur/README.md"), "# Soleur\n\nYour AI Engineering Department.\n");
    };

    // Row 2: empty root is RED on EVERY required root and file (exact set — zero partial vacuity)
    withTempDir("segment-b-offsite-empty-", (dir) => {
      const { scanned, violations } = scanOffSiteSources(dir);
      expect(scanned).toEqual([]);
      expect(violations.map((v) => `${v.rule}:${v.where}`).sort()).toEqual(
        [
          "offsite-missing-root:apps/web-platform/app",
          "offsite-missing-root:apps/web-platform/components",
          "offsite-missing-root:apps/web-platform/supabase/templates",
          "offsite-missing-root:plugins/soleur",
          "offsite-missing-file:plugins/soleur/.*-plugin/plugin.json",
          ...OFFSITE_STATIC_FILES.map((f) => `offsite-missing-file:${f}`),
        ].sort(),
      );
    });

    // Clean synthetic root is GREEN
    withTempDir("segment-b-offsite-clean-", (dir) => {
      seedCleanRoot(dir);
      const { scanned, violations } = scanOffSiteSources(dir);
      expect(scanned.length).toBe(4 + OFFSITE_STATIC_FILES.length);
      expect(violations).toEqual([]);
    });

    // Row 1: reintroduced $49.00, founder pricing, JSX href={'/pricing'}, query /pricing?x=1, and app/ mutation -> RED
    withTempDir("segment-b-offsite-row1-", (dir) => {
      seedCleanRoot(dir);
      writeFileSync(
        join(dir, "apps/web-platform/components/billing.tsx"),
        'export const x = "Solo — $49.00";\nexport const a = <a href={\n  "/pricing?ref=banner"\n}>Pricing</a>;\n',
      );
      writeFileSync(
        join(dir, "apps/web-platform/app/page.tsx"),
        'export const p = "Lock in founder pricing";\nexport const h = <a href={"/pricing"}>Plans</a>;\n',
      );
      const byWhere = scanOffSiteSources(dir).violations.map((v) => `${v.where.split(":")[0]}:${v.rule}`);
      expect(byWhere).toEqual(
        expect.arrayContaining([
          "apps/web-platform/components/billing.tsx:retired-tier-price",
          "apps/web-platform/components/billing.tsx:offsite-broken-pricing-link",
          "apps/web-platform/app/page.tsx:founder-pricing",
          "apps/web-platform/app/page.tsx:offsite-broken-pricing-link",
        ]),
      );
    });

    // Row 3: compliant first member + offending second component (incl multi-line AI\norganization & CaaS abbrev) and second dot-plugin manifest + symlink -> RED
    withTempDir("segment-b-offsite-row3-", (dir) => {
      seedCleanRoot(dir);
      writeFileSync(
        join(dir, "apps/web-platform/components/z-bad.tsx"),
        'export const tag = "pricing-waitlist";\nexport const desc = "CaaS for your AI\n  organization";\n',
      );
      mkdirSync(join(dir, "plugins/soleur/.z-plugin"), { recursive: true });
      writeFileSync(
        join(dir, "plugins/soleur/.z-plugin/plugin.json"),
        '{"name":"soleur","keywords":["company-as-a-service"]}\n',
      );
      symlinkSync(join(dir, "apps/web-platform/components/a-clean.tsx"), join(dir, "apps/web-platform/components/link.tsx"));
      const byWhere = scanOffSiteSources(dir).violations.map((v) => `${v.where.split(":")[0]}:${v.rule}`);
      expect(byWhere).toEqual(
        expect.arrayContaining([
          "apps/web-platform/components/z-bad.tsx:offsite-pricing-waitlist",
          "apps/web-platform/components/z-bad.tsx:offsite-caas",
          "apps/web-platform/components/z-bad.tsx:offsite-ai-organization",
          "apps/web-platform/components/link.tsx:offsite-symlink",
          "plugins/soleur/.z-plugin/plugin.json:offsite-caas",
        ]),
      );
    });

    // Row 4: manifest CaaS, entity-encoded template price & AI organization, help.md CaaS, OpenCode & README retired intro -> RED
    withTempDir("segment-b-offsite-row4-", (dir) => {
      seedCleanRoot(dir);
      writeFileSync(
        join(dir, "infra/github/soleur-marketplace-manifest.json"),
        '{"name":"soleur-marketplace","description":"Company-as-a-Service platform"}\n',
      );
      writeFileSync(
        join(dir, "apps/web-platform/supabase/templates/magic-link.html"),
        "<p>Soleur — your AI organization (&dollar;49/mo)</p>\n",
      );
      writeFileSync(join(dir, "plugins/soleur/commands/help.md"), "Soleur - The Company-as-a-Service Platform\n");
      writeFileSync(join(dir, "packages/opencode-plugin/package.json"), '{"description":"Soleur AI organization plugin"}\n');
      writeFileSync(
        join(dir, "README.md"),
        "70 agents across engineering, finance, legal, marketing -- compounding.\n",
      );
      const byWhere = scanOffSiteSources(dir).violations.map((v) => `${v.where.split(":")[0]}:${v.rule}`);
      expect(byWhere).toEqual(
        expect.arrayContaining([
          "infra/github/soleur-marketplace-manifest.json:offsite-caas",
          "apps/web-platform/supabase/templates/magic-link.html:offsite-ai-organization",
          "apps/web-platform/supabase/templates/magic-link.html:retired-tier-price",
          "plugins/soleur/commands/help.md:offsite-caas",
          "packages/opencode-plugin/package.json:offsite-ai-organization",
          "README.md:offsite-retired-readme-lead",
        ]),
      );
    });

    // Row 5 (#14822): packages/dsh-plugin/{package.json,README.md} and built _site/dsh/index.json are scanned (clean passes, retired CaaS / AI org / invalid JSON fail RED)
    withTempDir("segment-b-dsh-offsite-", (dir) => {
      seedCleanRoot(dir);
      writeFileSync(
        join(dir, "packages/dsh-plugin/package.json"),
        '{"name":"@soleur/dsh","description":"Soleur AI organization bundle"}\n',
      );
      writeFileSync(
        join(dir, "packages/dsh-plugin/README.md"),
        "# @soleur/dsh\n\nCompany-as-a-Service for solo founders.\n",
      );
      const byWhere = scanOffSiteSources(dir).violations.map((v) => `${v.where.split(":")[0]}:${v.rule}`);
      expect(byWhere).toEqual(
        expect.arrayContaining([
          "packages/dsh-plugin/package.json:offsite-ai-organization",
          "packages/dsh-plugin/README.md:offsite-caas",
        ]),
      );
    });

    withTempDir("segment-b-dsh-market-index-", (siteDir) => {
      mkdirSync(join(siteDir, "dsh"), { recursive: true });
      expect(classify("dsh/index.json")).toEqual({ rel: "dsh/index.json", kind: "scanned", reason: "dsh/index.json" });
      expect(classify("dsh/other.json").kind).toBe("red");

      writeFileSync(
        join(siteDir, "dsh/index.json"),
        JSON.stringify(
          buildMarketIndex(DEFAULT_PACKAGE_META, [
            {
              version: "3.480.0",
              publishTimestamp: 1798416000,
              source: { type: "npm" },
              engines: { dsh: ">=1.0.0" },
            },
          ]),
        ),
      );
      const cleanScan = scanSite(siteDir);
      expect(cleanScan.scanned).toContain("dsh/index.json");
      expect(cleanScan.violations).toEqual([]);

      writeFileSync(
        join(siteDir, "dsh/index.json"),
        JSON.stringify({
          format: 1,
          title: "Soleur AI organization",
          plugins: [{ name: "@soleur/dsh", description: "Company-as-a-Service for solo founders." }],
        }),
      );
      const dirtyRules = scanSite(siteDir).violations.map((v) => `${v.where}:${v.rule}`);
      expect(dirtyRules).toEqual(
        expect.arrayContaining([
          "dsh/index.json:offsite-ai-organization",
          "dsh/index.json:caas-as-current-offer",
        ]),
      );

      writeFileSync(join(siteDir, "dsh/index.json"), "{not-valid-json");
      expect(scanSite(siteDir).violations.map((v) => `${v.where}:${v.rule}`)).toContain(
        "dsh/index.json:invalid-json",
      );
    });
  });

  describe("OD-08 financial-claim guard extension (#14514)", () => {
    test("Mutation Row 1: rendered HTML, JSON-LD, vision pages, and all 7 OD-08 rules go RED independently (including 'We never: Spend over...' and comma-preceded 'No markup, no middle layer')", () => {
      // HTML-only test (no JSON-LD) proving "We never: Spend over..." is caught directly.
      const htmlOnly =
        "<html><head><title>Pricing</title></head><body><main>" +
        "<p>We never: Spend over the monthly limit you set.</p>" +
        "<p>No markup, no middle layer — totals match to the cent.</p>" +
        "<p>You get a hard monthly spend cap with zero automatic overages and zero surprise overages.</p>" +
        "<p>Withdrawal stops in-flight billing within one turn.</p>" +
        "</main></body></html>";
      const htmlRules = scanHtmlPage(htmlOnly, "pricing/index.html").map((v) => v.rule);
      expect(htmlRules).toEqual(
        expect.arrayContaining([
          "od08-never-above-monthly-limit",
          "od08-no-middle-layer",
          "od08-match-to-the-cent",
          "od08-hard-cap",
          "od08-no-automatic-overage",
          "od08-no-surprise-overage",
          "od08-stops-in-flight-billing",
        ]),
      );

      // JSON-LD-only test.
      const jsonLdOnly =
        '<html><head><title>Pricing</title><script type="application/ld+json">' +
        JSON.stringify({
          "@context": "https://schema.org",
          "@type": "FAQPage",
          mainEntity: [
            {
              "@type": "Question",
              name: "Can spend exceed my limit?",
              acceptedAnswer: { "@type": "Answer", text: "We are never above the monthly limit you set." },
            },
          ],
        }) +
        "</script></head><body><main><p>Clean body.</p></main></body></html>";
      expect(scanHtmlPage(jsonLdOnly, "pricing/index.html").map((v) => v.rule)).toContain(
        "od08-never-above-monthly-limit",
      );

      // Marked Phase 2+ vision page must STILL fail RED on OD-08 financial overclaims.
      const visionHtml =
        '<html><head><title>Vision</title><meta name="description" content="Phase 2+ vision"></head><body>' +
        '<div data-phase2-vision>Phase 2+ vision — see <a href="/ai-cto/">AI CTO</a></div>' +
        "<main><p>Monthly hard cap with no automatic overage.</p></main></body></html>";
      expect(scanHtmlPage(visionHtml, "company-as-a-service/index.html").map((v) => v.rule)).toEqual(
        expect.arrayContaining(["od08-hard-cap", "od08-no-automatic-overage"]),
      );

      // Legal body paragraph carrying `Previous:` after a `Last Updated` without `Previous:` must NOT be stripped.
      const legalBodyTrick =
        "<html><head><title>Privacy</title></head><body><main>" +
        "<p><strong>Last Updated:</strong> December 25, 2026</p>" +
        "<p>Section 2. Previous: Spend is never above the monthly limit with a monthly hard cap.</p>" +
        "</main></body></html>";
      expect(scanHtmlPage(legalBodyTrick, "legal/privacy-policy/index.html").map((v) => v.rule)).toEqual(
        expect.arrayContaining(["od08-never-above-monthly-limit", "od08-hard-cap"]),
      );

      // Existing 24-7 rule must NOT be bypassed across a comma.
      expect(
        scanSentences(["We are not an agency, we are 24/7."], "index.html", { claims: true, caasAny: false }).map(
          (v) => v.rule,
        ),
      ).toContain("24-7");
    });

    test("Mutation Row 2: empty built site directory fails scanSite dispatch and REQUIRED_PAGES check", () => {
      withTempDir("od08-guard2-empty-", (dir) => {
        const res = scanSite(dir);
        expect(res.scanned).toEqual([]);
        const missing = REQUIRED_PAGES.filter((p) => !existsSync(join(dir, p)));
        expect(missing).toEqual(REQUIRED_PAGES);
      });
    });

    test("Mutation Row 3: offending second sentence in outreach and second open row in SEO queue go RED", () => {
      withTempDir("od08-guard2-outreach-", (dir) => {
        const p = join(dir, "outreach.md");
        writeFileSync(
          p,
          "**Subject:** Clean subject\n\n> We pause new work at your monthly limit.\n>\n> No automatic overage on any plan.\n",
        );
        const { violations } = scanOutreach(p);
        expect(violations.map((v) => v.rule)).toContain("od08-no-automatic-overage");
      });

      const queueMd = [
        "## Segment B Topics",
        "",
        "| Topic | Angle | generated_date |",
        "|---|---|---|",
        "| Clean topic | Pause new work at your monthly limit | |",
        "| Second row | Monthly hard cap with no surprise overages | |",
      ].join("\n");
      const { rows, violations } = scanQueue(queueMd, []);
      expect(rows).toBe(2);
      expect(violations.map((v) => v.rule)).toEqual(
        expect.arrayContaining(["od08-hard-cap", "od08-no-surprise-overage"]),
      );
    });

    test("Mutation Row 4: CMO-approved OD-08 replacement copy passes GREEN across HTML, JSON-LD, outreach, and queue", () => {
      const html =
        '<html><head><title>Soleur</title><script type="application/ld+json">' +
        JSON.stringify({
          "@context": "https://schema.org",
          "@type": "FAQPage",
          mainEntity: [
            {
              "@type": "Question",
              name: "How do spending limits work?",
              acceptedAnswer: {
                "@type": "Answer",
                text: "We pause new work at your monthly limit until you approve more. Running work finishes; your own providers bill directly.",
              },
            },
          ],
        }) +
        "</script></head><body><main>" +
        "<p>We pause new work at your monthly limit until you approve more. Running work finishes; your own providers bill directly.</p>" +
        "<p>Start new paid work past the monthly spending limit you set without your approval.</p>" +
        "</main></body></html>";
      expect(scanHtmlPage(html, "ai-cto/index.html")).toEqual([]);

      withTempDir("od08-guard2-clean-outreach-", (dir) => {
        const p = join(dir, "outreach.md");
        writeFileSync(
          p,
          "**Subject:** Keeping engineering spend predictable\n\n> We pause new work at your monthly limit until you approve more. Running work finishes; your own providers bill directly.\n",
        );
        expect(scanOutreach(p).violations).toEqual([]);
      });

      const cleanQueue = [
        "## Segment B Topics",
        "",
        "| Topic | Angle | generated_date |",
        "|---|---|---|",
        "| Upfront estimates and spending limits | Pause new work at your monthly limit until you approve more | |",
      ].join("\n");
      expect(scanQueue(cleanQueue, []).violations).toEqual([]);
    });
  });
});
