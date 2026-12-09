// Infra parity (#13799, Guards 1 and 2): the Terraform that deploys, watches and
// health-checks keyward names the same account and origin as config.js.
// Extractors anchor on HCL syntax (`^\s*name\s*=`) inside the named block, so a
// comment carrying the token can neither satisfy nor trip an assertion.
import { describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { CF_ACCOUNT_ID, ORIGIN } from "../src/config.js";

const REPO = join(import.meta.dir, "..", "..", "..", "..");
const KEYWARD_INFRA = join(REPO, "apps", "keyward", "infra");
const WP_INFRA = join(REPO, "apps", "web-platform", "infra");

const stripBlockComments = (s) => s.replace(/\/\*[\s\S]*?\*\//g, "");
const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

// Body of a `KIND "label"...` block, braces matched outside strings and `#` / `//` comments.
function hclBlocks(text, kind, ...labels) {
  const src = stripBlockComments(text);
  const head = new RegExp(`^[ \\t]*${kind}${labels.map((l) => `[ \\t]+"${esc(l)}"`).join("")}[ \\t]*\\{`, "gm");
  const out = [];
  for (const m of src.matchAll(head)) {
    let i = m.index + m[0].length, depth = 1, inStr = false;
    for (; i < src.length && depth > 0; i++) {
      const c = src[i];
      if (inStr) {
        if (c === "\\") i++;
        else if (c === '"') inStr = false;
      } else if (c === '"') inStr = true;
      else if (c === "#" || (c === "/" && src[i + 1] === "/")) i = src.indexOf("\n", i) < 0 ? src.length : src.indexOf("\n", i) - 1;
      else if (c === "{") depth++;
      else if (c === "}") depth--;
    }
    out.push(src.slice(m.index + m[0].length, i - 1));
  }
  return out;
}

// Every value of `name = <string | bool>` in a block body, line-anchored.
function hclAttr(body, name) {
  const re = new RegExp(`^[ \\t]*${esc(name)}[ \\t]*=[ \\t]*("([^"\\\\\\n]*)"|true|false)`, "gm");
  return [...body.matchAll(re)].map((m) => (m[2] !== undefined ? m[2] : m[1] === "true"));
}

// local.cf_account_id across the given HCL texts; must be defined exactly once.
function localAccountId(texts) {
  const vals = texts.flatMap((t) => hclBlocks(t, "locals").flatMap((b) => hclAttr(b, "cf_account_id")));
  return vals.length === 1 ? vals[0] : undefined;
}

const tfTexts = (dir) => readdirSync(dir).filter((f) => f.endsWith(".tf")).map((f) => readFileSync(join(dir, f), "utf8"));

describe("extractors (harness rows)", () => {
  const OTHER = "0123456789abcdef0123456789abcdef";
  test("H1: a re-indented local with a trailing comment still extracts", () => {
    expect(localAccountId([`locals {\n\t    cf_account_id   =   "${CF_ACCOUNT_ID}"   # dedicated\n}\n`])).toBe(CF_ACCOUNT_ID);
  });
  test("H2: the extractor returns what the file says, not the expected constant", () => {
    expect(localAccountId([`locals {\n  cf_account_id = "${OTHER}"\n}\n`])).toBe(OTHER);
  });
  test("a commented-out definition is neither a value nor a duplicate", () => {
    expect(localAccountId([`locals {\n  # cf_account_id = "${OTHER}"\n  cf_account_id = "${CF_ACCOUNT_ID}"\n}\n`])).toBe(CF_ACCOUNT_ID);
    expect(localAccountId([`# locals {\n#   cf_account_id = "${OTHER}"\n# }\n`])).toBeUndefined();
  });
  test("a second definition is refused (undefined), not first-wins", () => {
    expect(localAccountId([`locals {\n  cf_account_id = "${CF_ACCOUNT_ID}"\n}\n`, `locals {\n  cf_account_id = "${OTHER}"\n}\n`])).toBeUndefined();
  });
  test("attributes in another block are not read", () => {
    const t = `resource "x" "a" {\n  url = "https://a"\n}\nresource "x" "b" {\n  url = "https://b"\n}\n`;
    expect(hclBlocks(t, "resource", "x", "b").flatMap((b) => hclAttr(b, "url"))).toEqual(["https://b"]);
  });
});

describe("Guard 1: one dedicated account id", () => {
  test("apps/keyward/infra local.cf_account_id equals config.js CF_ACCOUNT_ID", () => {
    const id = localAccountId(tfTexts(KEYWARD_INFRA));
    expect(id).toBeDefined();
    expect(id).toBe(CF_ACCOUNT_ID);
  });

  test("web-platform doppler_secret.keyward_cf_account_id writes CF_ACCOUNT_ID to prd_terraform", () => {
    const blocks = hclBlocks(readFileSync(join(WP_INFRA, "keyward-account.tf"), "utf8"), "resource", "doppler_secret", "keyward_cf_account_id");
    expect(blocks.length).toBe(1);
    expect(hclAttr(blocks[0], "value")).toEqual([CF_ACCOUNT_ID]);
    expect(hclAttr(blocks[0], "name")).toEqual(["KEYWARD_CF_ACCOUNT_ID"]);
    expect(hclAttr(blocks[0], "project")).toEqual(["soleur"]);
    expect(hclAttr(blocks[0], "config")).toEqual(["prd_terraform"]);
  });
});

describe("Guard 2: ORIGIN reaches keyward", () => {
  test("uptime-alerts.tf keyward_health url is ORIGIN + /health", () => {
    const blocks = hclBlocks(readFileSync(join(WP_INFRA, "uptime-alerts.tf"), "utf8"), "resource", "betteruptime_monitor", "keyward_health");
    expect(blocks.length).toBe(1);
    expect(hclAttr(blocks[0], "url")).toEqual([`${ORIGIN}/health`]);
  });

  test("worker.tf turns workers.dev on and previews off", () => {
    const blocks = hclBlocks(readFileSync(join(KEYWARD_INFRA, "worker.tf"), "utf8"), "resource", "cloudflare_workers_script_subdomain", "keyward");
    expect(blocks.length).toBe(1);
    expect(hclAttr(blocks[0], "enabled")).toEqual([true]);
    expect(hclAttr(blocks[0], "previews_enabled")).toEqual([false]);
  });

  test("no cloudflare_workers_custom_domain in the keyward root", () => {
    const texts = tfTexts(KEYWARD_INFRA);
    expect(texts.length).toBeGreaterThan(0);
    for (const t of texts) expect(stripBlockComments(t)).not.toMatch(/^[ \t]*resource[ \t]+"cloudflare_workers_custom_domain"/m);
  });
});
