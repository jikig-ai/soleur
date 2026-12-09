// #11637 PR-3b1, AC-B12a: the inject-host census. Every string literal whose WHOLE value is one of the four inject hosts, in
// server/, lib/ and app/, sits in a file classified below; anything else lands in the red "unclassified" bucket. The broker core
// and the adapter ask `isGithubInjectHost` / `normalizeHost` instead of spelling a host, so a new spelling of an inject host is
// a second, unreviewed definition of where the credential goes.
//
// Whole-literal match (`stringLiteralSites`, TypeScript parser): a substring match would flag every `https://github.com/...`
// URL and list string (about 35 of them), and comments never match. A host built by concatenation, a template with a
// substitution or an escape is not seen (named residual, as in dark-boundary.test.ts).
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { describe, expect, it } from "vitest";

import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";

import { stringLiteralSites } from "../approval/source-scan";

const ROOT = join(__dirname, "..", "..");
const TREES = ["server", "lib", "app"];
const CODE = /\.(ts|tsx|mts|cts|js|jsx|mjs|cjs)$/;
const TEST_FILE = /(\.test\.|\.spec\.|__tests__|(^|\/)test\/)/;

/**
 * file -> the inject-host literals it holds today (sorted, one entry per literal), each with why it is not a broker decision.
 * Measured 2026-12-09. A new literal in a listed file reds too (its list grows); widening this map is a reviewed edit.
 */
const ALLOWLIST: Readonly<Record<string, { hosts: readonly string[]; why: string }>> = {
  "server/credential-broker/inject-hosts.ts": {
    hosts: ["api.github.com", "codeload.github.com", "github.com", "uploads.github.com"],
    why: "the definition: GITHUB_INJECT_HOSTS, the one list every broker and adapter module reads through isGithubInjectHost",
  },
  "server/approval/canonical.ts": {
    hosts: ["api.github.com", "github.com"],
    why: "VEND_SCHEMA's z.literal host per action kind (git-push on github.com, rest on api.github.com): the hashed canonical text pins the host, it does not route",
  },
  "server/agent-runner-sandbox-config.ts": {
    hosts: ["api.github.com", "github.com"],
    why: "ENTITLED_EGRESS_DOMAINS, the sandbox network allowlist for the agent's own egress (pre-broker); it grants reachability, never a credential",
  },
  "server/inngest/functions/_predicate-validator.ts": {
    hosts: ["api.github.com"],
    why: "ALLOWED_PREDICATE_HOSTS, the SSRF allowlist for scheduled predicate checks; unrelated to credential injection",
  },
  "server/inngest/functions/cron-oauth-probe.ts": {
    hosts: ["github.com"],
    why: "the OAuth-redirect probe's expected redirect host for the GitHub login flow; unrelated to credential injection",
  },
};

function walk(dir: string): string[] {
  if (!existsSync(dir)) return [];
  return readdirSync(dir).flatMap((n) => {
    const p = join(dir, n);
    if (n === "node_modules" || n.startsWith(".")) return [];
    return statSync(p).isDirectory() ? walk(p) : [p];
  });
}

const sources = new Map(
  TREES.flatMap((t) => walk(join(ROOT, t)))
    .filter((f) => CODE.test(f))
    .map((f) => relative(ROOT, f))
    .filter((f) => !TEST_FILE.test(f))
    .map((f) => [f, readFileSync(join(ROOT, f), "utf8")] as const),
);

/** file -> its inject-host literals (sorted), for every file that holds at least one. */
function census(files: Iterable<readonly [string, string]>): Record<string, string[]> {
  const out: Record<string, string[]> = {};
  for (const [file, src] of files) {
    // Cheap prefilter: a whole-literal host is also a substring.
    if (!GITHUB_INJECT_HOSTS.some((h) => src.includes(h))) continue;
    const hosts = GITHUB_INJECT_HOSTS.flatMap((h) => stringLiteralSites(src, file, h).map(() => h as string)).sort();
    if (hosts.length > 0) out[file] = hosts;
  }
  return out;
}

/** The red bucket: every file whose literals are not exactly what ALLOWLIST records for it. */
function unclassified(found: Record<string, string[]>): Record<string, string[]> {
  return Object.fromEntries(Object.entries(found).filter(([f, hosts]) => !Object.hasOwn(ALLOWLIST, f) || ALLOWLIST[f].hosts.join() !== hosts.join()));
}

describe("AC-B12a inject-host census", () => {
  it("the walk read server/, lib/ and app/", () => {
    expect(sources.size).toBeGreaterThan(400);
    for (const t of TREES) expect([...sources.keys()].some((f) => f.startsWith(`${t}/`)), t).toBe(true);
    expect([...GITHUB_INJECT_HOSTS].sort()).toEqual(ALLOWLIST["server/credential-broker/inject-hosts.ts"].hosts);
  });

  it("every whole-literal inject host sits in a classified file, with exactly the literals recorded for it", () => {
    const found = census(sources);
    expect(unclassified(found)).toEqual({});
    // No stale entry: every allowlisted file still holds its literals.
    expect(Object.keys(found).sort()).toEqual(Object.keys(ALLOWLIST).sort());
  });

  it("the broker core and the adapter hold no literal (they read isGithubInjectHost / normalizeHost)", () => {
    const found = census(sources);
    const core = Object.keys(found).filter((f) => f.startsWith("server/credential-broker/") || f.startsWith("server/egress-adapters/"));
    expect(core).toEqual(["server/credential-broker/inject-hosts.ts"]);
  });
});

describe("AC-B12a must-RED rows", () => {
  it.each([
    ["server/egress-adapters/iron-proxy/route.ts", 'const INJECT = new Set(["github.com"]);'],
    ["server/credential-broker/synthetic-unseen.ts", "export const HOST = `api.github.com`;"],
    ["lib/synthetic-unseen.ts", 'export const h = { host: "uploads.github.com" };'],
    ["app/synthetic/page.tsx", 'export default function P() { return <a data-host={"codeload.github.com"} />; }'],
  ])("a literal planted in %s lands in the unclassified bucket", (file, src) => {
    expect(Object.keys(unclassified(census([[file, src]])))).toEqual([file]);
  });

  it("a new literal in an allowlisted file reds (its recorded list grows)", () => {
    const file = "server/approval/canonical.ts";
    const src = `${sources.get(file)}\nexport const EXTRA = "uploads.github.com";\n`;
    expect(unclassified(census([[file, src]]))).toEqual({ [file]: ["api.github.com", "github.com", "uploads.github.com"] });
  });

  it("must-PASS: a URL, a comment and a near-miss are not inject-host literals", () => {
    const src = [
      'const u = "https://github.com/owner/repo";',
      "// the host is github.com",
      'const sub = "gist.github.com";',
      'const port = "github.com:443";',
      "const t = `${'x'}api.github.com`;",
    ].join("\n");
    expect(census([["server/synthetic.ts", src]])).toEqual({});
  });
});
