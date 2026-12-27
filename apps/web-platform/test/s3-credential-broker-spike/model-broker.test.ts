/**
 * Stage 0 Spike S3 (#9845, Epic #9842, ADR-355) — Offline Unit & Integration Tests
 * for Anthropic Model Broker (`S3-1`–`S3-3`), `cost-writer` Parity, & Secret Scanner (`S3-6`).
 */
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import {
  buildS3SandboxModelEnv,
  evaluateCostWriterDecision,
  S3_DEFAULT_MODEL,
  S3_EXPECTED_USAGE,
  startAnthropicModelBroker,
  startUpstreamAnthropicStub,
  type ModelBrokerHandle,
  type UpstreamAnthropicStubHandle,
} from "./model-broker";
import { scanSurfacesForSecrets } from "./secret-scanner";

const DECOY_API_KEY = ["s3", "decoy", "anthropic", "key", "unit", "000001"].join("-");
const DECOY_OAUTH = ["s3", "decoy", "anthropic", "oauth", "unit", "000002"].join("-");
const PLACEHOLDER_API = "soleur-placeholder-api-handle-aaaa";
const PLACEHOLDER_OAUTH = "soleur-placeholder-oauth-handle-bbbb";

function postLocal(opts: {
  readonly port: number;
  readonly path: string;
  readonly method?: string;
  readonly headers?: Record<string, string>;
  readonly body?: string;
}): Promise<{ status: number; headers: http.IncomingHttpHeaders; body: string }> {
  return new Promise((resolve, reject) => {
    const req = http.request(
      {
        host: "127.0.0.1",
        port: opts.port,
        method: opts.method ?? "POST",
        path: opts.path,
        headers: {
          "content-type": "application/json",
          ...(opts.headers ?? {}),
        },
      },
      (res) => {
        const chunks: Buffer[] = [];
        res.on("data", (c: Buffer) => chunks.push(c));
        res.on("end", () => {
          resolve({
            status: res.statusCode ?? 0,
            headers: res.headers,
            body: Buffer.concat(chunks).toString("utf8"),
          });
        });
        res.on("error", reject);
      },
    );
    req.on("error", reject);
    req.end(opts.body ?? JSON.stringify({ model: S3_DEFAULT_MODEL, stream: true, messages: [] }));
  });
}

describe("S3 Anthropic Model Broker (S3-1, S3-2, S3-3)", () => {
  const handles: Array<{ close: () => Promise<void> }> = [];

  afterEach(async () => {
    const toClose = handles.splice(0).reverse();
    await Promise.allSettled(toClose.map((h) => h.close()));
  });

  it("buildS3SandboxModelEnv enforces api_key XOR oauth_token and ADR-354 invariants", () => {
    const apiEnv = buildS3SandboxModelEnv({
      baseEnv: {
        PATH: "/usr/bin",
        ANTHROPIC_API_KEY: DECOY_API_KEY,
        CLAUDE_CODE_OAUTH_TOKEN: DECOY_OAUTH,
        ANTHROPIC_AUTH_TOKEN: "stale-auth-token",
        CLAUDE_CODE_USE_BEDROCK: "1",
        ANTHROPIC_UNIX_SOCKET: "/evil.sock",
        _CLAUDE_CODE_ASSUME_FIRST_PARTY_BASE_URL: "1",
      },
      localBridgeBaseUrl: "http://127.0.0.1:41001",
      authScheme: "api_key",
      placeholderToken: PLACEHOLDER_API,
    });
    expect(apiEnv.ANTHROPIC_API_KEY).toBe(PLACEHOLDER_API);
    expect(apiEnv.CLAUDE_CODE_OAUTH_TOKEN).toBeUndefined();
    expect(apiEnv.ANTHROPIC_AUTH_TOKEN).toBeUndefined();
    expect(apiEnv.CLAUDE_CODE_USE_BEDROCK).toBeUndefined();
    expect(apiEnv.ANTHROPIC_UNIX_SOCKET).toBeUndefined();
    expect(apiEnv._CLAUDE_CODE_ASSUME_FIRST_PARTY_BASE_URL).toBeUndefined();
    expect(apiEnv.ANTHROPIC_BASE_URL).toBe("http://127.0.0.1:41001");
    expect(apiEnv.CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING).toBe("1");
    expect(apiEnv.CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS).toBe("180000");

    const oauthEnv = buildS3SandboxModelEnv({
      baseEnv: { ANTHROPIC_API_KEY: DECOY_API_KEY },
      localBridgeBaseUrl: "http://127.0.0.1:41002",
      authScheme: "oauth_token",
      placeholderToken: PLACEHOLDER_OAUTH,
    });
    expect(oauthEnv.CLAUDE_CODE_OAUTH_TOKEN).toBe(PLACEHOLDER_OAUTH);
    expect(oauthEnv.ANTHROPIC_API_KEY).toBeUndefined();
  });

  it("swaps api_key placeholder -> real x-api-key, rejects wrong/cross-scheme auth, 404 paths, and 101 upgrades", async () => {
    const upstream: UpstreamAnthropicStubHandle = await startUpstreamAnthropicStub({
      expectedScheme: "api_key",
      expectedRealDecoy: DECOY_API_KEY,
      deltaCount: 5,
      deltaIntervalMs: 0,
    });
    handles.push(upstream);

    const broker: ModelBrokerHandle = await startAnthropicModelBroker({
      sessionId: "sess-api-1",
      authScheme: "api_key",
      placeholderToken: PLACEHOLDER_API,
      realDecoyCredential: DECOY_API_KEY,
      upstreamBaseUrl: upstream.baseUrl,
    });
    handles.push(broker);
    const port = broker.port as number;

    // Valid api_key placeholder succeeds and upstream receives ONLY real x-api-key.
    const okRes = await postLocal({
      port,
      path: "/v1/messages",
      headers: { "x-api-key": PLACEHOLDER_API },
    });
    expect(okRes.status).toBe(200);
    expect(okRes.body).toContain("event: message_stop");
    expect(upstream.getObservedRequests()[0]?.authValid).toBe(true);
    expect(upstream.getObservedRequests()[0]?.receivedApiKey).toBe(DECOY_API_KEY);
    expect(upstream.getObservedRequests()[0]?.receivedAuthorization).toBeNull();

    // /v1/messages/count_tokens allowlisted too.
    const countRes = await postLocal({
      port,
      path: "/v1/messages/count_tokens",
      headers: { "x-api-key": PLACEHOLDER_API },
    });
    expect(countRes.status).toBe(200);
    expect(JSON.parse(countRes.body)).toEqual({ input_tokens: S3_EXPECTED_USAGE.input_tokens });

    // Wrong placeholder refused 401.
    const badRes = await postLocal({
      port,
      path: "/v1/messages",
      headers: { "x-api-key": "wrong-placeholder" },
    });
    expect(badRes.status).toBe(401);

    // Cross-scheme Bearer or non-Bearer Authorization header alongside x-api-key refused 401.
    const crossScheme = await postLocal({
      port,
      path: "/v1/messages",
      headers: { "x-api-key": PLACEHOLDER_API, authorization: `Bearer ${PLACEHOLDER_OAUTH}` },
    });
    expect(crossScheme.status).toBe(401);
    const nonBearerAuth = await postLocal({
      port,
      path: "/v1/messages",
      headers: { "x-api-key": PLACEHOLDER_API, authorization: "Basic dGVzdDp0ZXN0" },
    });
    expect(nonBearerAuth.status).toBe(401);

    // Non-allowlisted path & GET refused 404 (matching model-relay.ts).
    const badPath = await postLocal({
      port,
      path: "/v1/models",
      headers: { "x-api-key": PLACEHOLDER_API },
    });
    expect(badPath.status).toBe(404);
    const encodedPath = await postLocal({
      port,
      path: "/v1/%6dessages",
      headers: { "x-api-key": PLACEHOLDER_API },
    });
    expect(encodedPath.status).toBe(404);
    const badMethod = await postLocal({
      port,
      method: "GET",
      path: "/v1/messages",
      headers: { "x-api-key": PLACEHOLDER_API },
    });
    expect(badMethod.status).toBe(404);

    // Upstream 101 upgrade refused 502.
    upstream.setScenario("upgrade_101");
    const upgRes = await postLocal({
      port,
      path: "/v1/messages",
      headers: { "x-api-key": PLACEHOLDER_API },
    });
    expect(upgRes.status).toBe(502);

    // Structured logs contain ZERO decoy secrets and ZERO bodies (with positive control).
    const logBlob = JSON.stringify(broker.getLogs());
    const scan = scanSurfacesForSecrets({
      surfaces: [
        { name: "broker_logs", content: logBlob },
        { name: "planted_ctrl", content: "S3_LOG_CONTROL_TOKEN_9999" },
      ],
      secrets: [{ label: "anthropic_api_key", raw: DECOY_API_KEY }],
      plantedControlToken: "S3_LOG_CONTROL_TOKEN_9999",
    });
    expect(scan.passed).toBe(true);
    expect(scan.secretHits).toEqual([]);
  });

  it("swaps oauth_token Bearer placeholder -> real Bearer decoy, passes 429/529, and destroys socket on CUT_SHORT", async () => {
    const upstream = await startUpstreamAnthropicStub({
      expectedScheme: "oauth_token",
      expectedRealDecoy: DECOY_OAUTH,
      deltaCount: 5,
      deltaIntervalMs: 0,
    });
    handles.push(upstream);

    const broker = await startAnthropicModelBroker({
      sessionId: "sess-oauth-1",
      authScheme: "oauth_token",
      placeholderToken: PLACEHOLDER_OAUTH,
      realDecoyCredential: DECOY_OAUTH,
      upstreamBaseUrl: upstream.baseUrl,
    });
    handles.push(broker);
    const port = broker.port as number;

    const okRes = await postLocal({
      port,
      path: "/v1/messages",
      headers: { authorization: `Bearer ${PLACEHOLDER_OAUTH}` },
    });
    expect(okRes.status).toBe(200);
    expect(upstream.getObservedRequests()[0]?.receivedAuthorization).toBe(`Bearer ${DECOY_OAUTH}`);
    expect(upstream.getObservedRequests()[0]?.receivedApiKey).toBeNull();

    // Negative oauth_token auth checks: wrong Bearer, non-Bearer, and cross-scheme x-api-key all 401.
    expect(
      (
        await postLocal({
          port,
          path: "/v1/messages",
          headers: { authorization: "Bearer wrong-oauth-placeholder" },
        })
      ).status,
    ).toBe(401);
    expect(
      (
        await postLocal({
          port,
          path: "/v1/messages",
          headers: { authorization: "Basic dGVzdDp0ZXN0" },
        })
      ).status,
    ).toBe(401);
    expect(
      (
        await postLocal({
          port,
          path: "/v1/messages",
          headers: { authorization: `Bearer ${PLACEHOLDER_OAUTH}`, "x-api-key": PLACEHOLDER_API },
        })
      ).status,
    ).toBe(401);

    // 429 Retry-After then 200 retry semantics.
    upstream.setScenario("retry_429_then_ok");
    const r429 = await postLocal({
      port,
      path: "/v1/messages",
      headers: { authorization: `Bearer ${PLACEHOLDER_OAUTH}` },
    });
    expect(r429.status).toBe(429);
    expect(r429.headers["retry-after"]).toBe("1");
    const r429Retry = await postLocal({
      port,
      path: "/v1/messages",
      headers: { authorization: `Bearer ${PLACEHOLDER_OAUTH}` },
    });
    expect(r429Retry.status).toBe(200);

    // 529 overloaded then 200 retry semantics.
    upstream.setScenario("retry_529_then_ok");
    const r529 = await postLocal({
      port,
      path: "/v1/messages",
      headers: { authorization: `Bearer ${PLACEHOLDER_OAUTH}` },
    });
    expect(r529.status).toBe(529);
    const r529Retry = await postLocal({
      port,
      path: "/v1/messages",
      headers: { authorization: `Bearer ${PLACEHOLDER_OAUTH}` },
    });
    expect(r529Retry.status).toBe(200);

    // CUT_SHORT mid-stream truncation destroys client socket (never clean EOF).
    upstream.setScenario("cut_short");
    await expect(
      postLocal({
        port,
        path: "/v1/messages",
        headers: { authorization: `Bearer ${PLACEHOLDER_OAUTH}` },
      }),
    ).rejects.toThrow();
    expect(broker.getStats().cutShortEvents).toBeGreaterThanOrEqual(1);
  });

  it("evaluateCostWriterDecision preserves exact token deltas and fails closed on NaN unpriced sentinel (S3-3)", () => {
    const priced = evaluateCostWriterDecision({
      type: "result",
      total_cost_usd: 0.0425,
      usage: S3_EXPECTED_USAGE,
    });
    expect(priced.priced).toBe(true);
    expect(priced.captureStatus).toBe("ok");
    expect(priced.writeWormLedgerRow).toBe(true);
    expect(priced.costUsdForMarker).toBeCloseTo(0.0425, 6);
    expect(priced.unitCostCents).toBe(4);
    expect(priced.usage).toEqual(S3_EXPECTED_USAGE);
    expect(priced.totalTokens).toBe(1_234 + 321 + 4_567 + 890);

    // Unpriced (missing total_cost_usd -> NaN): refuses $0 WORM ledger row while keeping tokens.
    const unpriced = evaluateCostWriterDecision({
      type: "result",
      usage: { input_tokens: 100, output_tokens: 50 },
    });
    expect(unpriced.priced).toBe(false);
    expect(unpriced.captureStatus).toBe("unpriced");
    expect(unpriced.costUsdForMarker).toBeNull();
    expect(unpriced.writeWormLedgerRow).toBe(false);
    expect(unpriced.unitCostCents).toBeNull();
    expect(unpriced.usage).toEqual({
      input_tokens: 100,
      output_tokens: 50,
      cache_read_input_tokens: 0,
      cache_creation_input_tokens: 0,
    });
  });

  it("listens on a 0600 Unix domain socket (model.sock) and cleans up on close", async () => {
    const upstream = await startUpstreamAnthropicStub({
      expectedScheme: "api_key",
      expectedRealDecoy: DECOY_API_KEY,
      deltaCount: 2,
      deltaIntervalMs: 0,
    });
    handles.push(upstream);

    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "s3-model-uds-"));
    const sockPath = path.join(tmpDir, "model.sock");
    try {
      const broker = await startAnthropicModelBroker({
        sessionId: "sess-uds-1",
        authScheme: "api_key",
        placeholderToken: PLACEHOLDER_API,
        realDecoyCredential: DECOY_API_KEY,
        upstreamBaseUrl: upstream.baseUrl,
        unixSocketPath: sockPath,
      });
      expect(fs.statSync(sockPath).mode & 0o777).toBe(0o600);
      const status = await new Promise<number>((resolve, reject) => {
        const req = http.request(
          {
            socketPath: sockPath,
            method: "POST",
            path: "/v1/messages/count_tokens",
            headers: { "content-type": "application/json", "x-api-key": PLACEHOLDER_API },
          },
          (res) => {
            res.resume();
            res.on("end", () => resolve(res.statusCode ?? 0));
          },
        );
        req.on("error", reject);
        req.end("{}");
      });
      expect(status).toBe(200);
      await broker.close();
      expect(fs.existsSync(sockPath)).toBe(false);
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it("secret-scanner detects raw, base64, offset-1/2 Basic-Auth base64, hex, URL-encoded, and JSON-escaped PEM leaks and fails closed without positive control", () => {
    const urlSecret = "s3/decoy+key:001=";
    const rawLeak = scanSurfacesForSecrets({
      surfaces: [{ name: "raw", content: `CTRL_OK_TOKEN ${DECOY_API_KEY}` }],
      secrets: [{ label: "api_key", raw: DECOY_API_KEY }],
      plantedControlToken: "CTRL_OK_TOKEN",
    });
    expect(rawLeak.positiveControlFound).toBe(true);
    expect(rawLeak.passed).toBe(false);
    expect(rawLeak.secretHits.some((h) => h.encoding === "raw")).toBe(true);

    // Offset-1 base64 leak (e.g. Basic Auth "s3tenantA:<secret>" where prefix is 10 bytes == 1 mod 3).
    const basicOffsetLeak = Buffer.from(`s3tenantA:${DECOY_API_KEY}`, "utf8").toString("base64");
    const foundB64 = scanSurfacesForSecrets({
      surfaces: [{ name: "basic_b64", content: `CTRL_OK_TOKEN Basic ${basicOffsetLeak}` }],
      secrets: [{ label: "api_key", raw: DECOY_API_KEY }],
      plantedControlToken: "CTRL_OK_TOKEN",
    });
    expect(foundB64.positiveControlFound).toBe(true);
    expect(foundB64.passed).toBe(false);
    expect(foundB64.secretHits.some((h) => h.encoding === "base64")).toBe(true);

    // Offset-2 base64 leak (e.g. "Bearer " is 7 bytes; "xx" + "Bearer " -> 2 mod 3).
    const offset2Leak = Buffer.from(`ab${DECOY_API_KEY}`, "utf8").toString("base64");
    const foundB64Offset2 = scanSurfacesForSecrets({
      surfaces: [{ name: "offset2_b64", content: `CTRL_OK_TOKEN ${offset2Leak}` }],
      secrets: [{ label: "api_key", raw: DECOY_API_KEY }],
      plantedControlToken: "CTRL_OK_TOKEN",
    });
    expect(foundB64Offset2.positiveControlFound).toBe(true);
    expect(foundB64Offset2.passed).toBe(false);
    expect(foundB64Offset2.secretHits.some((h) => h.encoding === "base64")).toBe(true);

    // Hex-encoded leak & JSON-serialized PEM body leak.
    const hexLeak = Buffer.from(DECOY_API_KEY, "utf8").toString("hex");
    const foundHex = scanSurfacesForSecrets({
      surfaces: [{ name: "hex", content: `CTRL_OK_TOKEN ${hexLeak}` }],
      secrets: [{ label: "api_key", raw: DECOY_API_KEY }],
      plantedControlToken: "CTRL_OK_TOKEN",
    });
    expect(foundHex.positiveControlFound).toBe(true);
    expect(foundHex.passed).toBe(false);
    expect(foundHex.secretHits.some((h) => h.encoding === "hex")).toBe(true);

    const syntheticPemBody = "MHcCAQEEIP0123456789abcdef0123456789abcdef0123456789abcdef";
    const jsonEscapedPem = JSON.stringify({
      leaked: `-----BEGIN EC PRIVATE KEY-----\n${syntheticPemBody}\n-----END EC PRIVATE KEY-----\n`,
    });
    const foundPem = scanSurfacesForSecrets({
      surfaces: [{ name: "json_pem", content: `CTRL_OK_TOKEN ${jsonEscapedPem}` }],
      secrets: [{ label: "ca_key", raw: syntheticPemBody.slice(0, 48) }],
      plantedControlToken: "CTRL_OK_TOKEN",
    });
    expect(foundPem.positiveControlFound).toBe(true);
    expect(foundPem.passed).toBe(false);
    expect(foundPem.secretHits.some((h) => h.encoding === "raw")).toBe(true);

    // URL-encoded leak.
    const foundUrl = scanSurfacesForSecrets({
      surfaces: [{ name: "url", content: `CTRL_OK_TOKEN ${encodeURIComponent(urlSecret)}` }],
      secrets: [{ label: "url_secret", raw: urlSecret }],
      plantedControlToken: "CTRL_OK_TOKEN",
    });
    expect(foundUrl.positiveControlFound).toBe(true);
    expect(foundUrl.passed).toBe(false);
    expect(foundUrl.secretHits.some((h) => h.encoding === "url")).toBe(true);

    // Missing planted positive control fails closed even with 0 secret hits (anti-vacuity).
    const vacuous = scanSurfacesForSecrets({
      surfaces: [{ name: "clean", content: "nothing here" }],
      secrets: [{ label: "api_key", raw: DECOY_API_KEY }],
      plantedControlToken: "CTRL_MISSING_TOKEN",
    });
    expect(vacuous.secretHits).toEqual([]);
    expect(vacuous.positiveControlFound).toBe(false);
    expect(vacuous.passed).toBe(false);

    // Input validation fails closed.
    expect(() =>
      scanSurfacesForSecrets({
        surfaces: [{ name: "x", content: "short" }],
        secrets: [{ label: "a", raw: DECOY_API_KEY }],
        plantedControlToken: "short",
      }),
    ).toThrow(/plantedControlToken/);
    expect(() =>
      scanSurfacesForSecrets({
        surfaces: [{ name: "x", content: "CTRL_OK_TOKEN" }],
        secrets: [],
        plantedControlToken: "CTRL_OK_TOKEN",
      }),
    ).toThrow(/non-empty/);
  });
});
