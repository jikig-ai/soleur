// #11637 / CTO-12: pins GITHUB_INJECT_HOSTS immutability, exact 4-host positional tuple order
// (load-bearing for destructuring in egress-policy.ts and vend-agent-text.ts), exact case-sensitive
// membership (`isGithubInjectHost`), `normalizeHost`, and production consumer agreement
// (`buildAgentSandboxConfig`, `vendAgentText`, `renderInjectorConfig`).
import { describe, expect, it } from "vitest";
import { parse as parseYaml } from "yaml";

import { BROKER_LIVE_UNCREDENTIALED_DOMAINS, buildAgentSandboxConfig } from "@/server/agent-runner-sandbox-config";
import { normalizeHost } from "@/server/credential-broker/egress-policy";
import { GITHUB_INJECT_HOSTS, isGithubInjectHost } from "@/server/credential-broker/inject-hosts";
import { vendAgentText } from "@/server/credential-broker/vend-agent-text";
import { renderInjectorConfig } from "@/server/egress-chain";

type RenderedTransform = {
  name: string;
  config: {
    domains?: string[];
    secrets?: { rules: { host: string }[] }[];
  };
};

/** Exact set equality with the source, four entries, no duplicate. */
function agrees(list: readonly string[], source: readonly string[] = GITHUB_INJECT_HOSTS): boolean {
  return list.length === 4 && new Set(list).size === 4 && source.length === 4 && list.every((h) => source.includes(h));
}

describe("GITHUB_INJECT_HOSTS", () => {
  it("is exactly the four hosts in positional tuple order, frozen", () => {
    expect([...GITHUB_INJECT_HOSTS]).toEqual(["github.com", "api.github.com", "uploads.github.com", "codeload.github.com"]);
    expect(Object.isFrozen(GITHUB_INJECT_HOSTS)).toBe(true);
  });

  it("membership is exact and case-sensitive", () => {
    for (const h of GITHUB_INJECT_HOSTS) expect(isGithubInjectHost(h)).toBe(true);
    for (const h of ["GitHub.com", "github.com.", "www.github.com", "gist.github.com", "", "github.com:443", "__proto__"]) {
      expect(isGithubInjectHost(h)).toBe(false);
    }
  });

  it("normalizeHost classifies canonical inject hosts, host-spelling variants, and other hosts", () => {
    for (const h of GITHUB_INJECT_HOSTS) {
      expect(normalizeHost(h)).toEqual({ kind: "inject", host: h });
    }
    expect(normalizeHost("GitHub.com")).toEqual({ kind: "inject", host: "github.com" });
    expect(normalizeHost("api.github.com.")).toEqual({ kind: "inject", host: "api.github.com" });
    expect(normalizeHost("github.com:443")).toEqual({ kind: "inject", host: "github.com" });
    expect(normalizeHost("github.com..")).toEqual({ kind: "host-spelling" });
    expect(normalizeHost("github.com:8443")).toEqual({ kind: "host-spelling" });
    expect(normalizeHost("user@github.com")).toEqual({ kind: "host-spelling" });
    expect(normalizeHost("gist.github.com")).toEqual({ kind: "other" });
  });

  it("agrees with production consumers (buildAgentSandboxConfig, vendAgentText, renderInjectorConfig)", () => {
    const sandbox = buildAgentSandboxConfig("/tmp/soleur-inject-hosts-test-ws", {
      allowWebEgress: true,
      brokerLiveHosts: GITHUB_INJECT_HOSTS,
    });
    // PR-3e: the sandbox reaches the four inject hosts plus the uncredentialed list, and only the four are inject hosts.
    expect(sandbox.network?.allowedDomains).toEqual([...GITHUB_INJECT_HOSTS, ...BROKER_LIVE_UNCREDENTIALED_DOMAINS]);
    expect(agrees((sandbox.network?.allowedDomains ?? []).filter((h) => normalizeHost(h).kind === "inject"))).toBe(true);

    const hostSpellingText = vendAgentText("not-allowlisted", { subreason: "host-spelling" });
    for (const h of GITHUB_INJECT_HOSTS) {
      expect(hostSpellingText).toContain(`\`${h}\``);
    }

    const rendered = parseYaml(
      renderInjectorConfig({
        dir: "/dev/shm/soleur-egress-chain/test",
        tunnelPort: 40001,
        httpPort: 40002,
        httpsPort: 40003,
        metricsPort: 40004,
        forwarderPort: 40005,
        upstreamCredential: "testupstreamcredential123456",
        repositories: ["acme/widgets"],
        repositoryIds: [4242],
        credentialStandIn: "soleur-stand-in-synthesized",
      }),
    ) as { transforms: RenderedTransform[] };
    const allowlistDomains = rendered.transforms.find((t) => t.name === "allowlist")?.config.domains ?? [];
    const secretHosts = (rendered.transforms.find((t) => t.name === "secrets")?.config.secrets ?? []).flatMap((s) =>
      s.rules.map((r) => r.host),
    );
    expect(agrees(allowlistDomains)).toBe(true);
    // PR-3e (CTO E5): the credential attaches only where the core has a route, and it has none on the uploads host.
    // One host can hold several path rules (the API host has one by name and one by id), so the set of hosts is compared.
    expect(secretHosts).not.toContain("uploads.github.com");
    expect(agrees([...new Set(secretHosts), "uploads.github.com"])).toBe(true);
  });

  it("no uncredentialed host is an inject host, in any spelling (the injector never decrypts them)", () => {
    expect(BROKER_LIVE_UNCREDENTIALED_DOMAINS.length).toBeGreaterThan(3);
    for (const h of BROKER_LIVE_UNCREDENTIALED_DOMAINS) expect(normalizeHost(h), h).toEqual({ kind: "other" });
  });

  it("order does not matter for set equality; a missing, extra, duplicate or differing host fails", () => {
    expect(agrees([...GITHUB_INJECT_HOSTS].reverse())).toBe(true);
    expect(agrees([])).toBe(false);
    expect(agrees(GITHUB_INJECT_HOSTS.slice(1))).toBe(false);
    expect(agrees([...GITHUB_INJECT_HOSTS, "gist.github.com"])).toBe(false);
    expect(agrees(["github.com", "github.com", "api.github.com", "uploads.github.com"])).toBe(false);
    expect(agrees([...GITHUB_INJECT_HOSTS], [...GITHUB_INJECT_HOSTS, "gist.github.com"])).toBe(false);
  });
});
