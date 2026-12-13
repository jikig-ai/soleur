// The built soleur.ai site, shared by the docs suites that read Eleventy output
// (seo-aeo-drift-guard, segment-b-positioning-guard, apply-form-contract).
//
// builtSite() builds ONCE per test process: bun runs every file of a
// `bun test plugins/soleur/` invocation in one process, so the three suites
// share one build instead of paying for three. The output goes to a temp dir
// removed at process exit.
//
//   SOLEUR_DOCS_SITE_DIR=<dir>  scan an existing directory (mutation rows point
//                               it at an empty dir to prove an empty build is red)
//   SEO_AEO_SKIP_BUILD=1        reuse _site/ at the repo root
//
// SOLEUR_DOCS_OFFLINE=1 makes the build hermetic: the _data/github.js,
// githubStats.js and communityStats.js loaders skip their live fetches and
// return deterministic fallbacks, so a transient GitHub/Discord failure in CI
// cannot fail the build. The suites assert on local markup, not live data.

import { resolve, join } from "path";
import { existsSync, mkdtempSync, rmSync } from "fs";
import { tmpdir } from "os";
import { decodeEntities, tagsOf } from "./visible-text";

export const REPO_ROOT = resolve(import.meta.dir, "../../../..");

let memo: string | null = null;

export function builtSite(): string {
  if (memo) return memo;
  if (process.env.SOLEUR_DOCS_SITE_DIR) return (memo = resolve(process.env.SOLEUR_DOCS_SITE_DIR));
  if (process.env.SEO_AEO_SKIP_BUILD === "1") {
    const site = resolve(REPO_ROOT, "_site");
    if (!existsSync(site)) throw new Error("SEO_AEO_SKIP_BUILD=1 set but _site/ not found. Run `npx @11ty/eleventy` first.");
    return (memo = site);
  }
  const out = mkdtempSync(join(tmpdir(), "soleur-docs-site-"));
  process.on("exit", () => rmSync(out, { recursive: true, force: true }));
  const proc = Bun.spawnSync(["npx", "@11ty/eleventy", `--output=${out}`], {
    cwd: REPO_ROOT,
    stdout: "inherit",
    stderr: "inherit",
    env: { ...process.env, SOLEUR_DOCS_OFFLINE: "1" },
  });
  if (proc.exitCode !== 0) {
    throw new Error(
      `Eleventy build failed in test setup (exit ${proc.exitCode}). Run 'npx @11ty/eleventy' from repo root to reproduce.`,
    );
  }
  return (memo = out);
}

/** Attributes of one start tag (from tagsOf), names lowercased; a bare attribute maps to "". */
export function tagAttrs(raw: string): Map<string, string> {
  const out = new Map<string, string>();
  const body = raw.replace(/^<\s*[a-zA-Z][a-zA-Z0-9]*/, "").replace(/\/?>$/, "");
  const re = /([a-zA-Z_:][-a-zA-Z0-9_:.]*)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(body))) out.set(m[1].toLowerCase(), m[2] ?? m[3] ?? m[4] ?? "");
  return out;
}

/** Every JSON-LD block body, whatever the script tag's other attributes or quoting. */
export const LD_BLOCK_RE = /<script\b[^>]*\btype\s*=\s*["']?application\/ld\+json["']?[^>]*>([\s\S]*?)<\/script>/gi;

export function ldBodies(html: string): string[] {
  return [...html.matchAll(LD_BLOCK_RE)].map((m) => m[1]);
}

// Text a crawler or share card reads that no visible-text scan sees: meta
// description / og / twitter content and alt, aria-label, title, placeholder.
// Tags come from the quote-aware scanner (a `>` inside a quoted value does not
// end the tag); values may be double-quoted, single-quoted or unquoted.
export function attributeTexts(html: string): string[] {
  const out: string[] = [];
  for (const { raw } of tagsOf(html)) {
    if (raw.startsWith("</")) continue;
    const isMeta = /^<meta\b/i.test(raw);
    const metaOk = /\b(?:name|property)\s*=\s*["']?(?:description|og:[^"'\s>]*|twitter:[^"'\s>]*)(?=["'\s>])/i.test(raw);
    for (const a of raw.matchAll(
      /\b(alt|aria-label|title|content|placeholder)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))/gi,
    )) {
      if (a[1].toLowerCase() === "content" && !(isMeta && metaOk)) continue;
      out.push(decodeEntities(a[2] ?? a[3] ?? a[4] ?? ""));
    }
  }
  return out;
}
