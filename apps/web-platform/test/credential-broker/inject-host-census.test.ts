// #11637 PR-3b1, AC-B12a: the inject-host census. Every string literal that the system's own host matcher reads as an inject
// host (`normalizeHost(literal).kind !== "other"`: the canonical spelling, and any case, trailing-dot or port spelling of it),
// in source-scan.ts's one production population (`PRODUCTION_TREES` / `PRODUCTION_FILES`, the same one dark-boundary.test.ts
// and Guard 8 scan 3 walk: server/, lib/, app/, components/, hooks/, scripts/, infra/ and the root files Next loads), sits in a
// file classified below; anything else lands in the red
// "unclassified" bucket. The broker core and the adapter ask `isGithubInjectHost` / `normalizeHost` instead of spelling a
// host, so a new spelling of an inject host is a second, unreviewed definition of where the credential goes.
//
// Whole-literal match on the TypeScript parser's COOKED value (`"api\x2egithub\x2ecom"` is seen): a substring match would
// flag every `https://github.com/...` URL and list string (about 35 of them), and comments never match. A host built by
// concatenation or a template with a substitution is not seen, and the cheap prefilter skips a file whose raw text never
// spells `github` in any case (so a literal that escapes a letter of "github" itself is the named residual, as in
// dark-boundary.test.ts).
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import { MAX_HOST_CHARS, normalizeHost } from "@/server/credential-broker/egress-policy";
import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";

import { codeTree, PRODUCTION_FILES, PRODUCTION_TREES, stringLiterals } from "../approval/source-scan";

const ROOT = join(__dirname, "..", "..");
/** The production population dark-boundary.test.ts walks, by the same constant (infra/ ships into the image; PR-3b2's hook and router land there). */
const TREES = PRODUCTION_TREES;
const FILES = PRODUCTION_FILES.filter((f) => existsSync(join(ROOT, f)));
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
  "infra/cf-sandbox-trial/worker/src/egress-adapter.mjs": {
    hosts: ["api.github.com"],
    why: "the trial's refusal of GraphQL's address (#14892): it takes a request away from the credential and gives it to none",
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

const sources = new Map(
  [...TREES.flatMap((t) => codeTree(ROOT, t)), ...FILES]
    .filter((f) => !TEST_FILE.test(f))
    .map((f) => [f, readFileSync(join(ROOT, f), "utf8")] as const),
);

/** file -> its inject-host literals as written (sorted), for every file that holds at least one. */
function census(files: Iterable<readonly [string, string]>): Record<string, string[]> {
  const out: Record<string, string[]> = {};
  for (const [file, src] of files) {
    // Cheap prefilter on the raw text: every inject host contains "github", in some case, unless a letter of it is escaped.
    if (!/github/i.test(src)) continue;
    const hosts = stringLiterals(src, file)
      .map((l) => l.text)
      .filter((t) => t.length <= MAX_HOST_CHARS && normalizeHost(t).kind !== "other")
      .sort();
    if (hosts.length > 0) out[file] = hosts;
  }
  return out;
}

/** The red bucket: every file whose literals are not exactly what ALLOWLIST records for it. */
function unclassified(found: Record<string, string[]>): Record<string, string[]> {
  return Object.fromEntries(Object.entries(found).filter(([f, hosts]) => !Object.hasOwn(ALLOWLIST, f) || ALLOWLIST[f].hosts.join() !== hosts.join()));
}

describe("AC-B12a inject-host census", () => {
  it("the walk read source-scan.ts's production population, the one dark-boundary.test.ts walks", () => {
    expect(sources.size).toBeGreaterThan(400);
    // The population is the shared constant itself, not a copy of it (a copy is what drifted: pattern P3-3).
    expect(TREES).toBe(PRODUCTION_TREES);
    expect([...PRODUCTION_TREES]).toEqual(expect.arrayContaining(["server", "lib", "app", "components", "hooks", "scripts", "infra"]));
    for (const t of PRODUCTION_TREES) expect([...sources.keys()].some((f) => f.startsWith(`${t}/`)), t).toBe(true);
    for (const f of ["middleware.ts", "next.config.ts", "instrumentation.ts"]) expect(sources.has(f), f).toBe(true);
    expect(PRODUCTION_FILES.filter((f) => existsSync(join(ROOT, f)) && !sources.has(f))).toEqual([]);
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

  it("a non-canonical spelling of an inject host reds (classified by normalizeHost, not by byte equality)", () => {
    const file = "server/egress-adapters/iron-proxy/route.ts";
    const src = 'const INJECT = new Set(["GitHub.com", "api.github.com.", "github.com:443"]);';
    expect(unclassified(census([[file, src]]))).toEqual({ [file]: ["GitHub.com", "api.github.com.", "github.com:443"] });
  });

  it.each([
    ["server/credential-broker/zz-escaped.ts", 'export const H = "api\\x2egithub\\x2ecom";'],
    ["infra/egress-hook-probe.mjs", 'export const INJECT = new Set(["github.com", "api.github.com"]);'],
    ["scripts/zz-probe.ts", 'export const H = "API.GITHUB.COM";'],
    ["middleware.ts", 'const INJECT = new Set(["github.com", "api.github.com"]);'],
    ["components/zz-census-probe.ts", 'export const H = "api.github.com";'],
  ])("a literal planted in %s lands in the unclassified bucket (escape, infra/, scripts/, the root files, components/)", (file, src) => {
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
      "const t = `${'x'}api.github.com`;",
    ].join("\n");
    expect(census([["server/synthetic.ts", src]])).toEqual({});
  });

  it("must-FAIL: a host with a port is the inject host (normalizeHost reads github.com:443 as github.com)", () => {
    expect(census([["server/synthetic.ts", 'const port = "github.com:443";']])).toEqual({ "server/synthetic.ts": ["github.com:443"] });
  });
});
