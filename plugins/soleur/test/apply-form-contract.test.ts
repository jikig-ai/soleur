// Apply-form contract test (Wave 2b, Ref #13980).
//
// The Beta Tester application form on /pricing/ is a plain HTML POST to
// https://app.soleur.ai/api/apply. The server's field contract lives in
// apps/web-platform/app/api/apply/apply-form-contract.json and is the ORACLE
// here: the built form's names, allowed values, `required` flags and
// `maxlength` must equal it, and every redirect target in it must be a built
// page. A drift on either side (server adds a field, page renames a radio
// value) turns this red before a founder's application can bounce to /apply/error/.
//
// Build: lib/built-site.ts (one build per test process, shared with Guard 1 and
// seo-aeo). Set SEO_AEO_SKIP_BUILD=1 to reuse an existing _site/ at repo root, or
// SOLEUR_DOCS_SITE_DIR=<dir> to read an already-built output directory.

import { describe, test, expect, beforeAll } from "bun:test";
import { resolve, join } from "path";
import { existsSync, readdirSync, readFileSync } from "fs";
import { builtSite, REPO_ROOT, tagAttrs as attrs } from "./lib/built-site";
import { tagsOf, visibleText } from "./lib/visible-text";

const CONTRACT_PATH = resolve(
  REPO_ROOT,
  "apps/web-platform/app/api/apply/apply-form-contract.json",
);
const FORM_ACTION = "https://app.soleur.ai/api/apply";

type Field = {
  type: "string" | "enum" | "email" | "checkbox";
  required: boolean;
  maxLength?: number;
  allowedValues?: string[];
  requiredWhen?: { field: string; equals: string };
};
type Contract = {
  honeypotField: string;
  redirects: Record<string, string>;
  fields: Record<string, Field>;
};

const contract: Contract = JSON.parse(readFileSync(CONTRACT_PATH, "utf8"));

let SITE: string;

beforeAll(() => {
  SITE = builtSite();
}, 60_000);

// -- helpers ---------------------------------------------------------------

function tagName(raw: string): string {
  return (raw.match(/^<\/?\s*([a-zA-Z][a-zA-Z0-9]*)/)?.[1] ?? "").toLowerCase();
}

type Control = { tag: string; a: Map<string, string>; options?: string[] };

/** Every form control inside the apply form, in document order. */
function applyFormControls(html: string): { form: Map<string, string>; controls: Control[] } {
  const tags = tagsOf(html);
  const startIdx = tags.findIndex(
    (t) => tagName(t.raw) === "form" && attrs(t.raw).get("action") === FORM_ACTION,
  );
  if (startIdx === -1) throw new Error(`no <form action="${FORM_ACTION}"> in /pricing/`);
  const form = attrs(tags[startIdx].raw);
  const controls: Control[] = [];
  let currentSelect: Control | null = null;
  for (let i = startIdx + 1; i < tags.length; i++) {
    const raw = tags[i].raw;
    const name = tagName(raw);
    if (raw.startsWith("</") && name === "form") break;
    if (raw.startsWith("</") && name === "select") {
      currentSelect = null;
      continue;
    }
    if (raw.startsWith("</")) continue;
    if (name === "input" || name === "textarea" || name === "button") {
      controls.push({ tag: name, a: attrs(raw) });
    } else if (name === "select") {
      currentSelect = { tag: name, a: attrs(raw), options: [] };
      controls.push(currentSelect);
    } else if (name === "option" && currentSelect) {
      currentSelect.options!.push(attrs(raw).get("value") ?? "");
    }
  }
  return { form, controls };
}

function readBuilt(rel: string): string {
  const abs = resolve(SITE, rel);
  if (!existsSync(abs)) throw new Error(`built page missing: ${rel}`);
  return readFileSync(abs, "utf8");
}

function builtPathFor(url: string): string {
  const u = new URL(url);
  expect(u.origin, `${url} must be on soleur.ai`).toBe("https://soleur.ai");
  expect(u.search, `${url} must carry no query string`).toBe("");
  return join(u.pathname.replace(/^\//, ""), "index.html");
}

// -- tests -----------------------------------------------------------------

describe("apply form on /pricing/ equals the server contract", () => {
  test("form posts to app.soleur.ai/api/apply with a plain method=post", () => {
    const { form } = applyFormControls(readBuilt("pricing/index.html"));
    expect(form.get("method")?.toLowerCase()).toBe("post");
    expect(form.get("id")).toBe("apply-form");
    // No enctype override: the route parses application/x-www-form-urlencoded.
    expect(form.has("enctype")).toBe(false);
  });

  test("the set of submitted field names is exactly the contract plus the honeypot", () => {
    const { controls } = applyFormControls(readBuilt("pricing/index.html"));
    const names = new Set(
      controls.filter((c) => c.tag !== "button" && c.a.get("name")).map((c) => c.a.get("name")!),
    );
    const expected = new Set([...Object.keys(contract.fields), contract.honeypotField]);
    expect([...names].sort()).toEqual([...expected].sort());
  });

  for (const [name, field] of Object.entries(contract.fields)) {
    test(`field ${name} (${field.type}) matches the contract`, () => {
      const { controls } = applyFormControls(readBuilt("pricing/index.html"));
      const mine = controls.filter((c) => c.a.get("name") === name);
      expect(mine.length, `${name}: no control in the form`).toBeGreaterThan(0);

      if (field.type === "string" || field.type === "email") {
        expect(mine.length, `${name}: exactly one control`).toBe(1);
        const c = mine[0];
        expect(["input", "textarea"]).toContain(c.tag);
        if (field.type === "email") expect(c.a.get("type")).toBe("email");
        expect(Number(c.a.get("maxlength")), `${name}: maxlength`).toBe(field.maxLength!);
        // requiredWhen fields are NOT HTML-required (only conditionally required).
        expect(c.a.has("required"), `${name}: required flag`).toBe(field.required);
      } else if (field.type === "enum") {
        if (mine[0].tag === "select") {
          expect(mine.length).toBe(1);
          const values = mine[0].options!.filter((v) => v !== "");
          // Display order is a design choice; the SET of submittable values is the contract.
          expect([...values].sort(), `${name}: select options`).toEqual([...field.allowedValues!].sort());
          expect(mine[0].a.has("required"), `${name}: required flag`).toBe(field.required);
        } else {
          for (const c of mine) {
            expect(c.tag).toBe("input");
            expect(c.a.get("type"), `${name}: real radio inputs`).toBe("radio");
          }
          expect(mine.map((c) => c.a.get("value")).sort(), `${name}: radio values`).toEqual(
            [...field.allowedValues!].sort(),
          );
          expect(
            mine.some((c) => c.a.has("required")),
            `${name}: required flag`,
          ).toBe(field.required);
          // Never pre-select an answer for the founder.
          expect(mine.some((c) => c.a.has("checked")), `${name}: no pre-checked radio`).toBe(false);
        }
      } else if (field.type === "checkbox") {
        expect(mine.length).toBe(1);
        const c = mine[0];
        expect(c.a.get("type")).toBe("checkbox");
        expect(field.allowedValues).toContain(c.a.get("value") ?? "on");
        expect(c.a.has("checked"), `${name}: opt-in is never pre-ticked`).toBe(false);
        expect(c.a.has("required"), `${name}: opt-in is never required`).toBe(false);
      }
    });
  }

  test("product_url accepts a scheme-less address like the server does", () => {
    // The route keeps product_url as a plain string and only rejects dangerous schemes
    // (javascript:/data:/vbscript:), so "myapp.com" is valid server-side. type="url"
    // would make the browser block that answer before it is ever sent.
    const { controls } = applyFormControls(readBuilt("pricing/index.html"));
    const c = controls.find((x) => x.a.get("name") === "product_url");
    expect(c, "product_url control").toBeDefined();
    expect(c!.a.get("type")).toBe("text");
    expect(c!.a.get("inputmode")).toBe("url");
    expect(c!.a.get("autocomplete")).toBe("url");
  });

  test("honeypot field is sol_b7k2 (never url), hidden from people and skipped by keyboard", () => {
    expect(contract.honeypotField).toBe("sol_b7k2");
    expect(contract.honeypotField).not.toBe("url");
    const html = readBuilt("pricing/index.html");
    const { controls } = applyFormControls(html);
    const hp = controls.filter((c) => c.a.get("name") === contract.honeypotField);
    expect(hp.length).toBe(1);
    expect(hp[0].a.get("tabindex")).toBe("-1");
    expect(hp[0].a.get("autocomplete")).toBe("off");
    expect(hp[0].a.has("required")).toBe(false);
    // The honeypot sits inside the .honeypot-trap wrapper (aria-hidden).
    const formStart = html.indexOf(`action="${FORM_ACTION}"`);
    const trap = html.indexOf('class="honeypot-trap" aria-hidden="true"', formStart);
    expect(trap, "honeypot-trap wrapper inside the apply form").toBeGreaterThan(formStart);
  });

  test("no built HTML form control anywhere on soleur.ai carries name=\"url\" (#14090)", () => {
    const offenders: string[] = [];
    let scanned = 0;
    const walk = (dir: string, prefix = ""): void => {
      for (const ent of readdirSync(dir, { withFileTypes: true })) {
        const rel = prefix ? `${prefix}/${ent.name}` : ent.name;
        const full = join(dir, ent.name);
        if (ent.isDirectory()) walk(full, rel);
        else if (ent.isFile() && ent.name.endsWith(".html")) {
          scanned++;
          const html = readFileSync(full, "utf8");
          for (const t of tagsOf(html)) {
            if (t.raw.startsWith("</")) continue;
            const tn = tagName(t.raw);
            if (tn !== "input" && tn !== "select" && tn !== "textarea") continue;
            if (attrs(t.raw).get("name") === "url") offenders.push(`${rel}: ${t.raw}`);
          }
        }
      }
    };
    walk(SITE);
    expect(scanned, "built HTML pages scanned").toBeGreaterThan(20);
    expect(offenders, offenders.join("\n")).toEqual([]);
  });

  test("regulated-data question appears before product_name and #beta-updates exists on homepage (#14090)", () => {
    const pricing = readBuilt("pricing/index.html");
    const regPos = pricing.indexOf('id="apply-regulated"');
    const prodPos = pricing.indexOf('id="apply-product-name"');
    expect(regPos, "#apply-regulated exists").toBeGreaterThan(0);
    expect(prodPos, "#apply-product-name exists").toBeGreaterThan(0);
    expect(regPos, "#apply-regulated precedes #apply-product-name").toBeLessThan(prodPos);
    const home = readBuilt("index.html");
    expect(home, "homepage exposes #beta-updates anchor").toMatch(/id="beta-updates"/);
  });

  test("a single submit button labelled Send application", () => {
    const { controls } = applyFormControls(readBuilt("pricing/index.html"));
    const submits = controls.filter((c) => c.tag === "button" && c.a.get("type") === "submit");
    expect(submits.length).toBe(1);
    const html = readBuilt("pricing/index.html");
    const form = html.slice(html.indexOf(`action="${FORM_ACTION}"`));
    const button = form.match(/<button\b[^>]*\btype=["']submit["'][^>]*>([\s\S]*?)<\/button>/i);
    expect(button, "submit button markup").not.toBeNull();
    expect(visibleText(button![1]).replace(/\u0001/g, " ").trim()).toBe("Send application");
  });
});

describe("every redirect target in the contract is a built page", () => {
  for (const [key, url] of Object.entries(contract.redirects)) {
    test(`${key} → ${url}`, () => {
      const rel = builtPathFor(url);
      expect(existsSync(resolve(SITE, rel)), `${rel} is not built`).toBe(true);
    });
  }

  for (const key of ["received", "notAFit", "error"]) {
    test(`/apply/ result page ${key} is noindex and absent from the sitemap`, () => {
      const url = contract.redirects[key];
      const html = readBuilt(builtPathFor(url));
      expect(html).toContain('<meta name="robots" content="noindex, follow">');
      expect(html).not.toContain('<link rel="canonical"');
      const sitemap = readBuilt("sitemap.xml");
      expect(sitemap).not.toContain(new URL(url).pathname);
    });
  }

  test("the error page links back to the application anchor", () => {
    const html = readBuilt(builtPathFor(contract.redirects.error));
    expect(html).toContain('href="/pricing/#apply"');
    const pricing = readBuilt("pricing/index.html");
    expect(pricing).toMatch(/id="apply"/);
    // Old links to the retired waitlist anchor still land on the form section.
    expect(pricing).toMatch(/id="waitlist"/);
  });
});
