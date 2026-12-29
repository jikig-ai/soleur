import "./no-network.ts";

import { describe, expect, test } from "bun:test";
import { request as httpRequest } from "node:http";
import { request as httpsRequest } from "node:https";
import { connect } from "node:net";

import { NETWORK_REFUSED, installNetworkGuard, isLoopbackTarget, isNetworkGuardInstalled } from "./no-network.ts";

function outcome(start: (onError: (e: Error) => void) => void): Promise<string> {
  return new Promise((resolve) => {
    start((e) => resolve(e.message));
    setTimeout(() => resolve("no error within 2s"), 2_000);
  });
}

describe("offline guard", () => {
  test("is installed by the line-1 import and idempotent", () => {
    expect(isNetworkGuardInstalled()).toBe(true);
    installNetworkGuard();
    expect(isNetworkGuardInstalled()).toBe(true);
  });

  test("fetch is refused", async () => {
    await expect(fetch("https://example.invalid/")).rejects.toThrow(NETWORK_REFUSED);
  });

  test("node:https, node:http and raw net sockets to a non-loopback host are refused", async () => {
    const viaHttps = await outcome((onError) => httpsRequest("https://192.0.2.1/x").on("error", onError).end());
    const viaHttp = await outcome((onError) => httpRequest({ host: "192.0.2.1", port: 80, path: "/" }).on("error", onError).end());
    const viaNet = await outcome((onError) => connect({ host: "192.0.2.1", port: 443 }).on("error", onError));
    for (const m of [viaHttps, viaHttp, viaNet]) expect(m).toContain(NETWORK_REFUSED);
  });

  test("loopback and unix-socket targets pass", () => {
    expect(isLoopbackTarget("127.0.0.1", undefined)).toBe(true);
    expect(isLoopbackTarget("::1", undefined)).toBe(true);
    expect(isLoopbackTarget(undefined, "/run/x.sock")).toBe(true);
    expect(isLoopbackTarget("192.0.2.1", undefined)).toBe(false);
    expect(isLoopbackTarget("soleur-factory-orchestrator-staging.soleur.workers.dev", undefined)).toBe(false);
  });
});
