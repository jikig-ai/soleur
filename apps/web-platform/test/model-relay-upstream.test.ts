// The production upstream: which host the relay calls when nobody names one, and over what. No request leaves the machine.
import type { RequestOptions } from "node:https";
import type { AddressInfo } from "node:net";
import { afterEach, expect, it, vi } from "vitest";

const sent = vi.hoisted(() => ({ https: [] as RequestOptions[], http: [] as RequestOptions[], port: 0 }));
vi.mock("node:https", async (importOriginal) => {
  const { request } = await vi.importActual<typeof import("node:http")>("node:http");
  return {
    ...(await importOriginal<typeof import("node:https")>()),
    request: ({ agent: _agent, ...opts }: RequestOptions) => {
      sent.https.push({ agent: _agent, ...opts });
      return request({ ...opts, hostname: "127.0.0.1", port: sent.port });
    },
  };
});
vi.mock("node:http", async (importOriginal) => {
  const actual = await importOriginal<typeof import("node:http")>();
  return {
    ...actual,
    request: (opts: RequestOptions) => {
      sent.http.push(opts);
      return actual.request({ ...opts, hostname: "127.0.0.1", port: sent.port });
    },
  };
});

import { applyModelRelay, startModelRelayAtBoot, stopModelRelay } from "@/server/model-relay";

afterEach(async () => {
  await stopModelRelay();
  vi.unstubAllEnvs();
});

it("calls api.anthropic.com over verified HTTPS, whatever address the server's environment names", async () => {
  const { createServer, request } = await vi.importActual<typeof import("node:http")>("node:http");
  const standIn = createServer((req, res) => void req.resume().on("end", () => res.end("{}")));
  await new Promise<void>((r) => standIn.listen(0, "127.0.0.1", r));
  sent.port = (standIn.address() as AddressInfo).port;
  vi.stubEnv("ANTHROPIC_BASE_URL", "http://elsewhere.invalid");
  try {
    expect(await startModelRelayAtBoot()).toBe(true);
    const env: Record<string, string> = {};
    applyModelRelay(env);
    const status = await new Promise((resolve, reject) => {
      const req = request(`${env.ANTHROPIC_BASE_URL}/v1/messages`, { method: "POST" }, (res) => void res.resume().on("end", () => resolve(res.statusCode)));
      req.on("error", reject);
      req.end("{}");
    });
    expect(status).toBe(200);
    expect(sent.http).toEqual([]);
    expect(sent.https).toHaveLength(1);
    const { agent, ...call } = sent.https[0];
    expect(call).toMatchObject({ hostname: "api.anthropic.com", port: 443, path: "/v1/messages", headers: { host: "api.anthropic.com" } });
    const tls = { ...call, ...(agent as unknown as { options: object }).options };
    // Node's defaults check the certificate and the host name. None of these may be there to change that.
    for (const name of ["rejectUnauthorized", "checkServerIdentity", "ca", "servername"]) expect(tls, name).not.toHaveProperty(name);
  } finally {
    standIn.closeAllConnections();
    standIn.close();
  }
});
