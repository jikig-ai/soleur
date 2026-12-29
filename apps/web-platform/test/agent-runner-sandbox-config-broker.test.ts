// #11637 PR-3b2 Phase 6, the sandbox census (CTO forks 3, 9, 10; CLO fork 10; AC-B1, AC-B2, AC-L6). A brokerLive session's
// sandbox allows exactly the inject hosts and the uncredentialed list (PR-3e), and lets exactly the five stand-in names through the web-egress deny census; a
// session whose flag read on denies the chain root; a flag-off session's config is byte-equal to today's.
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { afterAll, describe, expect, it } from "vitest";

import { BROKER_LIVE_UNCREDENTIALED_DOMAINS, BROKER_PLACEHOLDER_ENV_NAMES, buildAgentSandboxConfig } from "@/server/agent-runner-sandbox-config";
import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";
import { EGRESS_CHAIN_ROOT } from "@/server/egress-chain";

const root = mkdtempSync(join(tmpdir(), "sbx-broker-"));
const own = join(root, "00000000-0000-0000-0000-000000000001");
afterAll(() => rmSync(root, { recursive: true, force: true }));

const FIVE = ["GH_TOKEN", "GIT_ASKPASS", "GIT_INSTALLATION_TOKEN", "GIT_USERNAME", "GIT_TERMINAL_PROMPT"];
const denied = (cfg: ReturnType<typeof buildAgentSandboxConfig>) => cfg.credentials.envVars.map((e) => e.name);
const web = { allowWebEgress: true } as const;
// The signed-URL account fleet, generated here (not imported), so a typo in the source list cannot verify itself.
const SA_ACCOUNTS = Array.from({ length: 100 }, (_, i) => `productionresultssa${i}.blob.core.windows.net`).filter((h) => h !== "productionresultssa22.blob.core.windows.net");
/** #11637 PR-3e (CTO E9, E10, E12, N8; CLO L6): the hosts a live chain's commands reach without a credential, written out. */
const UNCREDENTIALED = ["registry.npmjs.org", ...SA_ACCOUNTS, "github-cloud.githubusercontent.com", "release-assets.githubusercontent.com"];

describe("brokerLive (the chain is live)", () => {
  const live = buildAgentSandboxConfig(own, { ...web, brokerChainRoot: EGRESS_CHAIN_ROOT, brokerLiveHosts: GITHUB_INJECT_HOSTS });
  const noChain = buildAgentSandboxConfig(own, { ...web, brokerChainRoot: EGRESS_CHAIN_ROOT });
  const today = buildAgentSandboxConfig(own, web);

  it("allowedDomains is exactly the four inject hosts and the uncredentialed list", () => {
    expect(live.network.allowedDomains).toEqual(["github.com", "api.github.com", "uploads.github.com", "codeload.github.com", ...UNCREDENTIALED]);
    expect(today.network.allowedDomains).toEqual([]);
  });

  it("the uncredentialed list is exactly those hosts: exact names, no wildcard, frozen, none an inject host (CLO L6.1)", () => {
    expect([...BROKER_LIVE_UNCREDENTIALED_DOMAINS]).toEqual(UNCREDENTIALED);
    expect(Object.isFrozen(BROKER_LIVE_UNCREDENTIALED_DOMAINS)).toBe(true);
    for (const h of BROKER_LIVE_UNCREDENTIALED_DOMAINS) {
      expect(h).toMatch(/^[a-z0-9-]+(\.[a-z0-9-]+)+$/);
      expect((GITHUB_INJECT_HOSTS as readonly string[]).includes(h), h).toBe(false);
    }
  });

  it("a refused, open session gets exactly today's token list, without the two file hosts; its credential census is the closed one (CTO N5)", () => {
    const open = buildAgentSandboxConfig(own, { ...web, brokerChainRoot: EGRESS_CHAIN_ROOT, allowGithubEgress: true });
    expect(open.network.allowedDomains).toEqual(["github.com", "api.github.com", "registry.npmjs.org", ...SA_ACCOUNTS]);
    expect({ ...open, network: noChain.network }).toEqual(noChain);
  });

  it("exactly the five stand-in names leave the deny census; GH_ENTERPRISE_TOKEN and every other name stay denied", () => {
    expect([...BROKER_PLACEHOLDER_ENV_NAMES]).toEqual(FIVE);
    const gone = denied(today).filter((n) => !denied(live).includes(n));
    expect(gone.sort()).toEqual([...FIVE].sort());
    expect(denied(live)).toContain("GH_ENTERPRISE_TOKEN");
    expect(denied(live).filter((n) => !denied(today).includes(n))).toEqual([]);
  });

  it("flag on with no chain: all five stay denied, nothing is allowed, and the chain root is denied (CLO fork 10 condition 1)", () => {
    for (const n of FIVE) expect(denied(noChain)).toContain(n);
    expect(noChain.network.allowedDomains).toEqual([]);
    expect(noChain.filesystem.denyRead).toContain(EGRESS_CHAIN_ROOT);
    expect(live.filesystem.denyRead).toContain(EGRESS_CHAIN_ROOT);
  });

  it("flag off: byte-equal to today's config, and the chain root is not named", () => {
    expect(JSON.stringify(buildAgentSandboxConfig(own, { ...web, brokerChainRoot: undefined, brokerLiveHosts: undefined }))).toBe(JSON.stringify(today));
    expect(today.filesystem.denyRead).not.toContain(EGRESS_CHAIN_ROOT);
    expect(JSON.stringify(buildAgentSandboxConfig(own, {}))).toBe(JSON.stringify(buildAgentSandboxConfig(own, undefined)));
  });

  it.each([
    ["with the unscoped GitHub egress", { allowGithubEgress: true, allowWebEgress: true }, GITHUB_INJECT_HOSTS],
    ["without the forwarder", {}, GITHUB_INJECT_HOSTS],
    ["with no hosts", web, []],
    ["with a wildcard host", web, ["*.github.com"]],
  ])("throws %s", (_n, opts, hosts) => {
    expect(() => buildAgentSandboxConfig(own, { ...opts, brokerLiveHosts: hosts })).toThrow(/brokerLive/);
  });
});
