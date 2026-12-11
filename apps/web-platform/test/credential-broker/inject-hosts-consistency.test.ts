// #11637 (B-10 precursor): every list that names the GitHub inject hosts equals GITHUB_INJECT_HOSTS, exactly. The spike
// files are read, never edited, and production code never imports them.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { parse as parseYaml } from "yaml";

import { GITHUB_INJECT_HOSTS, isGithubInjectHost } from "@/server/credential-broker/inject-hosts";
import { INJECT_HOSTS } from "../infra/egress-injector-spike/connect-router.mjs";

const SPIKE = join(__dirname, "..", "infra", "egress-injector-spike");
const read = (f: string) => readFileSync(join(SPIKE, f), "utf8");

type Transform = { name: string; config: { domains?: string[]; secrets?: { rules: { host: string }[] }[] } };

/** The template has `@@NAME@@` placeholders (an unquoted one is not YAML), replaced before the parse. */
const transforms = (text: string): Transform[] =>
  (parseYaml(text.replace(/@@[A-Z_]+@@/g, "x")) as { transforms: Transform[] }).transforms;

const extract = {
  router: () => [...(INJECT_HOSTS as readonly string[])],
  policy: (t = read("policy.yaml")) => (parseYaml(t) as { inject_hosts: string[] }).inject_hosts ?? [],
  allowlist: (t = read("iron-proxy.config.tmpl.yaml")) => transforms(t).find((x) => x.name === "allowlist")?.config.domains ?? [],
  secrets: (t = read("iron-proxy.config.tmpl.yaml")) =>
    (transforms(t).find((x) => x.name === "secrets")?.config.secrets ?? []).flatMap((s) => s.rules.map((r) => r.host)),
  sessionCa: (t = read("lib/harness.sh")) =>
    // Code only: a commented-out constraint is not one.
    // Every `permitted;` constraint, whatever its form: a wildcard, a variable or another name type is an entry too.
    [...t.replace(/^\s*#.*$/gm, "").matchAll(/permitted;([^,"'\s]*)/g)].map((m) => m[1].replace(/^DNS:/, "")),
};

/** Exact set equality with the source, four entries, no duplicate. */
function agrees(list: readonly string[], source: readonly string[] = GITHUB_INJECT_HOSTS): boolean {
  return list.length === 4 && new Set(list).size === 4 && source.length === 4 && list.every((h) => source.includes(h));
}

describe("GITHUB_INJECT_HOSTS", () => {
  it("is exactly the four hosts, frozen", () => {
    expect([...GITHUB_INJECT_HOSTS]).toEqual(["github.com", "api.github.com", "uploads.github.com", "codeload.github.com"]);
    expect(Object.isFrozen(GITHUB_INJECT_HOSTS)).toBe(true);
  });

  it.each(Object.entries(extract))("%s names exactly the same hosts", (_n, fn) => {
    const list = fn();
    expect(list).toHaveLength(4);
    expect(agrees(list)).toBe(true);
  });

  it("order does not matter; a missing, extra, duplicate or differing host does", () => {
    expect(agrees([...GITHUB_INJECT_HOSTS].reverse())).toBe(true);
    expect(agrees([])).toBe(false);
    expect(agrees(GITHUB_INJECT_HOSTS.slice(1))).toBe(false);
    expect(agrees([...GITHUB_INJECT_HOSTS, "gist.github.com"])).toBe(false);
    expect(agrees(["github.com", "github.com", "api.github.com", "uploads.github.com"])).toBe(false);
    expect(agrees([...GITHUB_INJECT_HOSTS], [...GITHUB_INJECT_HOSTS, "gist.github.com"])).toBe(false);
  });

  it("each extractor sees a host the real file does not have", () => {
    expect(agrees(extract.policy(read("policy.yaml").replace("  - codeload.github.com\n", "  - gist.github.com\n")))).toBe(false);
    const tmpl = read("iron-proxy.config.tmpl.yaml");
    expect(agrees(extract.secrets(tmpl.replace('- host: "codeload.github.com"', '- host: "gist.github.com"')))).toBe(false);
    expect(agrees(extract.allowlist(tmpl.replace('- "codeload.github.com"', '- "gist.github.com"')))).toBe(false);
    const ca = read("lib/harness.sh");
    for (const other of ["DNS:gist.github.com", "DNS:*.githubusercontent.com", "DNS:${EXTRA_HOST}", "IP:10.0.0.0/255.0.0.0"]) {
      expect(agrees(extract.sessionCa(ca.replace("permitted;DNS:codeload.github.com", `permitted;${other}`)))).toBe(false);
      expect(agrees(extract.sessionCa(ca.replace("permitted;DNS:codeload.github.com", `permitted;DNS:codeload.github.com,permitted;${other}`)))).toBe(false);
    }
  });

  it("membership is exact and case-sensitive", () => {
    for (const h of GITHUB_INJECT_HOSTS) expect(isGithubInjectHost(h)).toBe(true);
    for (const h of ["GitHub.com", "github.com.", "www.github.com", "gist.github.com", "", "github.com:443", "__proto__"]) {
      expect(isGithubInjectHost(h)).toBe(false);
    }
  });
});
