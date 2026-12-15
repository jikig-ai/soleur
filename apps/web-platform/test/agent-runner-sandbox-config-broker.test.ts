// #11637 PR-3b2 Phase 6, the sandbox census (CTO forks 3, 9, 10; CLO fork 10; AC-B1, AC-B2, AC-L6). A brokerLive session's
// sandbox allows exactly the inject hosts and lets exactly the five stand-in names through the web-egress deny census; a
// session whose flag read on denies the chain root; a flag-off session's config is byte-equal to today's.
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { afterAll, describe, expect, it } from "vitest";

import { BROKER_PLACEHOLDER_ENV_NAMES, buildAgentSandboxConfig } from "@/server/agent-runner-sandbox-config";
import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";
import { EGRESS_CHAIN_ROOT } from "@/server/egress-chain";

const root = mkdtempSync(join(tmpdir(), "sbx-broker-"));
const own = join(root, "00000000-0000-0000-0000-000000000001");
afterAll(() => rmSync(root, { recursive: true, force: true }));

const FIVE = ["GH_TOKEN", "GIT_ASKPASS", "GIT_INSTALLATION_TOKEN", "GIT_USERNAME", "GIT_TERMINAL_PROMPT"];
const denied = (cfg: ReturnType<typeof buildAgentSandboxConfig>) => cfg.credentials.envVars.map((e) => e.name);
const web = { allowWebEgress: true } as const;

describe("brokerLive (the chain is live)", () => {
  const live = buildAgentSandboxConfig(own, { ...web, brokerChainRoot: EGRESS_CHAIN_ROOT, brokerLiveHosts: GITHUB_INJECT_HOSTS });
  const noChain = buildAgentSandboxConfig(own, { ...web, brokerChainRoot: EGRESS_CHAIN_ROOT });
  const today = buildAgentSandboxConfig(own, web);

  it("allowedDomains is exactly the inject hosts (not the entitled set)", () => {
    expect(live.network.allowedDomains).toEqual([...GITHUB_INJECT_HOSTS]);
    expect(today.network.allowedDomains).toEqual([]);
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
