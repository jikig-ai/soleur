import "./no-network.ts";
import { describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { GuardRefusalError, UTF8_ENCODER } from "../src/contracts.ts";
import * as bridgeModule from "../src/runner-tunnel-bridge.ts";
import {
  createRunnerTunnelBridge,
  resolveRunnerBridgeConfig,
} from "../src/runner-tunnel-bridge.ts";
import { BoundedNonceStore, tenantIdHash, verifyCanonicalHmacHeader } from "../../contract/canonical-hmac.ts";
import { signedRunnerResponse } from "./helpers.ts";

/** Signs a reconcile reply against the bridge's own request headers (ADR-352 T5). */
async function signedReply(
  url: string,
  init: RequestInit | undefined,
  status: number,
  fields: Record<string, unknown>,
  secret: string,
): Promise<Response> {
  return signedRunnerResponse({
    request: { url, headers: (init?.headers ?? {}) as Record<string, string> },
    secret,
    status,
    fields,
  });
}

// ---------------------------------------------------------------------------
// Synthesized credential values (cq-test-fixtures-synthesized-only): assembled at
// runtime, each >= 32 UTF-8 bytes and >= 24 distinctive characters.
// ---------------------------------------------------------------------------
function synth(label: string, serial: string, fill: string): string {
  return ["synthetic", label, serial, fill.repeat(12)].join("-");
}

const RUNNER_ID = synth("runner-access-id", "0001", "a");
const RUNNER_ACCESS_SECRET = ["synthetic runner", "access value 0002", "b".repeat(12)].join(" ");
const RUNNER_HMAC = synth("runner-dispatch-hmac", "0003", "c");
const STAGING_ID = synth("staging-access-id", "0004", "d");
const STAGING_ACCESS_SECRET = synth("staging-access-value", "0005", "e");
const STAGING_HMAC = synth("staging-dispatch-hmac", "0006", "f");
const CALLBACK_HMAC = synth("callback-hmac", "0007", "g");
const MAIN_GUARD = synth("main-guard-internal", "0008", "h");
const REPAIR_ATTESTATION = synth("repair-attestation", "0009", "i");
const PRIVACY_HMAC = synth("privacy-hmac", "0010", "j");
const SUPABASE_ROLE = synth("supabase-service-role", "0011", "k");

const RUNNER_VARS = [
  "FACTORY_RUNNER_ACCESS_CLIENT_ID",
  "FACTORY_RUNNER_ACCESS_CLIENT_SECRET",
  "FACTORY_RUNNER_DISPATCH_HMAC_SECRET",
] as const;
type RunnerVar = (typeof RUNNER_VARS)[number];

/** Every non-runner entry of the reuse membership set (== every worker.tf secret_text binding). */
const NON_RUNNER_VARS = [
  "FACTORY_STAGING_ACCESS_CLIENT_ID",
  "FACTORY_STAGING_ACCESS_CLIENT_SECRET",
  "FACTORY_DISPATCH_HMAC_SECRET",
  "CALLBACK_HMAC_SECRET",
  "MAIN_GUARD_INTERNAL_SECRET",
  "REPAIR_ATTESTATION_SECRET",
  "PRIVACY_HMAC_SECRET",
  "FACTORY_SUPABASE_SERVICE_ROLE_KEY",
] as const;
type MemberVar = RunnerVar | (typeof NON_RUNNER_VARS)[number];

const BASE_VALUES: Readonly<Record<MemberVar, string>> = {
  FACTORY_RUNNER_ACCESS_CLIENT_ID: RUNNER_ID,
  FACTORY_RUNNER_ACCESS_CLIENT_SECRET: RUNNER_ACCESS_SECRET,
  FACTORY_RUNNER_DISPATCH_HMAC_SECRET: RUNNER_HMAC,
  FACTORY_STAGING_ACCESS_CLIENT_ID: STAGING_ID,
  FACTORY_STAGING_ACCESS_CLIENT_SECRET: STAGING_ACCESS_SECRET,
  FACTORY_DISPATCH_HMAC_SECRET: STAGING_HMAC,
  CALLBACK_HMAC_SECRET: CALLBACK_HMAC,
  MAIN_GUARD_INTERNAL_SECRET: MAIN_GUARD,
  REPAIR_ATTESTATION_SECRET: REPAIR_ATTESTATION,
  PRIVACY_HMAC_SECRET: PRIVACY_HMAC,
  FACTORY_SUPABASE_SERVICE_ROLE_KEY: SUPABASE_ROLE,
};
const ALL_VALUES = Object.values(BASE_VALUES);

const STAGING_RUNNER_DISPATCH = "https://factory-runner-staging.soleur.ai/v1/dispatch";
const STAGING_RUNNER_RECONCILE = "https://factory-runner-staging.soleur.ai/v1/reconcile";
const PROD_RUNNER_DISPATCH = "https://factory-runner.soleur.ai/v1/dispatch";
const PROD_RUNNER_RECONCILE = "https://factory-runner.soleur.ai/v1/reconcile";
const SINK_DISPATCH = "https://dispatch-staging.soleur.ai/v1/dispatch";

type EnvRecord = Record<string, string | undefined>;

/** hetzner_tunnel env with valid, distinct runner credentials and every non-runner binding set. */
function hetznerEnv(overrides: EnvRecord = {}): EnvRecord {
  return {
    FACTORY_DISPATCH_MODE: "hetzner_tunnel",
    FACTORY_RUNNER_TUNNEL_URL: STAGING_RUNNER_DISPATCH,
    FACTORY_STAGING_DISPATCH_URL: SINK_DISPATCH,
    ...BASE_VALUES,
    ...overrides,
  };
}

/** hetzner_tunnel env with every FACTORY_RUNNER_* credential unset (Guard 2 row 5). */
function hetznerEnvNoRunnerCreds(overrides: EnvRecord = {}): EnvRecord {
  return hetznerEnv({
    FACTORY_RUNNER_ACCESS_CLIENT_ID: undefined,
    FACTORY_RUNNER_ACCESS_CLIENT_SECRET: undefined,
    FACTORY_RUNNER_DISPATCH_HMAC_SECRET: undefined,
    ...overrides,
  });
}

function stagingEnv(overrides: EnvRecord = {}): EnvRecord {
  return {
    FACTORY_STAGING_DISPATCH_URL: SINK_DISPATCH,
    FACTORY_STAGING_ACCESS_CLIENT_ID: STAGING_ID,
    FACTORY_STAGING_ACCESS_CLIENT_SECRET: STAGING_ACCESS_SECRET,
    FACTORY_DISPATCH_HMAC_SECRET: STAGING_HMAC,
    CALLBACK_HMAC_SECRET: CALLBACK_HMAC,
    MAIN_GUARD_INTERNAL_SECRET: MAIN_GUARD,
    REPAIR_ATTESTATION_SECRET: REPAIR_ATTESTATION,
    PRIVACY_HMAC_SECRET: PRIVACY_HMAC,
    FACTORY_SUPABASE_SERVICE_ROLE_KEY: SUPABASE_ROLE,
    ...overrides,
  };
}

// Tests drive the resolver with partial env shapes on purpose (tests are not type-checked).
const resolve = (env: EnvRecord) =>
  resolveRunnerBridgeConfig(env as unknown as Parameters<typeof resolveRunnerBridgeConfig>[0]);

/** Asserts a GuardRefusalError with the exact reason (Guard 2 H2: never only "throws"). */
function expectRefusal(fn: () => unknown, reason: string): GuardRefusalError {
  let caught: unknown;
  try {
    fn();
  } catch (err) {
    caught = err;
  }
  expect(caught).toBeInstanceOf(GuardRefusalError);
  const err = caught as GuardRefusalError;
  expect(err.reason).toBe(reason as GuardRefusalError["reason"]);
  return err;
}

/** No credential value (or a 12-char prefix of one) leaks into a refusal's message or safeExtra. */
function expectNoValueLeak(err: GuardRefusalError): void {
  const surface = `${err.message}\n${JSON.stringify(err.safeExtra)}`;
  for (const v of ALL_VALUES) {
    expect(surface.includes(v)).toBe(false);
    expect(surface.includes(v.slice(0, 12))).toBe(false);
  }
}

const RUNNER_CREDENTIALS = {
  accessClientId: RUNNER_ID,
  accessClientSecret: RUNNER_ACCESS_SECRET,
  hmacSecret: RUNNER_HMAC,
};
const STAGING_CREDENTIALS = {
  accessClientId: STAGING_ID,
  accessClientSecret: STAGING_ACCESS_SECRET,
  hmacSecret: STAGING_HMAC,
};

describe("runner-tunnel-bridge positive hostname allowlist & ExternalReconcilePort", () => {
  test("defaults to staging_sink mode accepting dispatch-staging.soleur.ai with undefined reconciler", () => {
    const cfg = resolve(stagingEnv());
    expect(cfg).toEqual({
      mode: "staging_sink",
      dispatchUrl: SINK_DISPATCH,
      credentials: STAGING_CREDENTIALS,
    });

    const bridge = createRunnerTunnelBridge({
      config: cfg,
      fetcher: { fetch: async () => new Response(null, { status: 202 }) },
    });
    expect(bridge.reconciler).toBeUndefined();
    expect("credentials" in bridge).toBe(false);
  });

  test("hetzner_tunnel mode accepts only factory-runner-staging.soleur.ai, refuses factory-runner.soleur.ai, and signs /v1/reconcile with the runner credentials", async () => {
    expectRefusal(() => resolve(hetznerEnv({ FACTORY_RUNNER_TUNNEL_URL: PROD_RUNNER_DISPATCH })), "production_tunnel_forbidden");

    const cfg = resolve(hetznerEnv({ FACTORY_RUNNER_RECONCILE_URL: STAGING_RUNNER_RECONCILE }));
    expect(cfg).toEqual({
      mode: "hetzner_tunnel",
      dispatchUrl: STAGING_RUNNER_DISPATCH,
      reconcileUrl: STAGING_RUNNER_RECONCILE,
      credentials: RUNNER_CREDENTIALS,
    });

    let seenInit: RequestInit | undefined;
    let seenUrl = "";
    const bridge = createRunnerTunnelBridge({
      config: cfg,
      nowMs: () => Date.parse("2026-12-16T00:00:00.000Z"),
      fetcher: {
        fetch: async (input, init) => {
          seenUrl = String(input);
          seenInit = init;
          return signedReply(
            String(input),
            init,
            200,
            { kind: "found_running", runId: "run-1", executionEpoch: 1, stageAttempt: 1, workspace: "present" },
            RUNNER_HMAC,
          );
        },
      },
    });
    expect(bridge.reconciler).toBeDefined();
    expect("credentials" in bridge).toBe(false);
    const bridgeDump = JSON.stringify(bridge);
    for (const v of ALL_VALUES) expect(bridgeDump.includes(v)).toBe(false);

    const res = await bridge.reconciler!.reconcileByOpKey({
      runId: "run-1",
      tenantId: "tenant-staging-synthetic",
      projectId: "proj-1",
      repoId: "repo-1",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: "run-1:implement:1",
    });
    expect(res).toEqual({ kind: "found_running", opKey: "run-1:implement:1" });
    expect(seenUrl).toBe(STAGING_RUNNER_RECONCILE);
    expect(seenInit?.redirect).toBe("error");
    const rawHeaders = seenInit?.headers as Record<string, string>;
    expect(rawHeaders["cf-access-client-id"]).toBe(RUNNER_ID);
    expect(rawHeaders["cf-access-client-secret"]).toBe(RUNNER_ACCESS_SECRET);
    expect(rawHeaders["soleur-op-key"]).toBe("run-1:implement:1");
    const verifyWith = (secret: string) =>
      verifyCanonicalHmacHeader({
        secret,
        direction: "worker-to-runner",
        method: "POST",
        path: "/v1/reconcile",
        timestampSec: rawHeaders["x-soleur-timestamp"] ?? "",
        nonce: rawHeaders["x-soleur-nonce"] ?? "",
        opKey: rawHeaders["soleur-op-key"] ?? "",
        executionEpoch: rawHeaders["x-soleur-execution-epoch"] ?? "",
        bodyBytes: UTF8_ENCODER.encode(String(seenInit?.body ?? "")),
        signatureHex: rawHeaders["x-soleur-signature"] ?? "",
        nowMs: Number(rawHeaders["x-soleur-timestamp"]) * 1000,
        nonceStore: new BoundedNonceStore(),
      });
    expect(await verifyWith(RUNNER_HMAC)).toEqual({ ok: true });
    expect(await verifyWith(STAGING_HMAC)).toEqual({ ok: false, reason: "invalid_signature" });
    // T8 / F1: the reconcile body carries the tenant hash, never the raw tenant, project or repo id.
    const sentBody = JSON.parse(String(seenInit?.body ?? "{}")) as Record<string, unknown>;
    expect(Object.keys(sentBody).sort()).toEqual(["executionEpoch", "opKey", "runId", "stage", "stageAttempt", "tenantIdHash"]);
    expect(sentBody["tenantIdHash"]).toBe(await tenantIdHash("tenant-staging-synthetic"));
    expect(String(seenInit?.body ?? "")).not.toContain("tenant-staging-synthetic");
  });

  test("Guard 3 mutation matrix: refuses trailing-dot prod host, metadata IP, prod reconcileUrl, http://, RFC1918, loopback, and unknown mode (exact reasons)", () => {
    expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_TUNNEL_URL: "https://deploy.soleur.ai./v1/dispatch" })),
      "production_tunnel_forbidden",
    );

    expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_RECONCILE_URL: "https://169.254.169.254/v1/reconcile" })),
      "host_not_in_staging_allowlist",
    );

    // Reconcile on the production runner host is refused as production, not as an origin split.
    expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_RECONCILE_URL: PROD_RUNNER_RECONCILE })),
      "production_tunnel_forbidden",
    );

    const cases: ReadonlyArray<readonly [string, string]> = [
      ["http://factory-runner-staging.soleur.ai/v1/dispatch", "https_required"],
      ["https://127.0.0.1/v1/dispatch", "host_not_in_staging_allowlist"],
      ["https://10.0.0.5/v1/dispatch", "host_not_in_staging_allowlist"],
      ["https://user:pass@factory-runner-staging.soleur.ai/v1/dispatch", "host_not_in_staging_allowlist"],
      ["https://factory-runner-staging.soleur.ai:8443/v1/dispatch", "host_not_in_staging_allowlist"],
      ["https://factory-runner-staging.soleur.ai/v1/../dispatch", "host_not_in_staging_allowlist"],
      ["https://factory-runner-staging.soleur.ai/v1/other", "invalid_envelope_value"],
      ["https://app.soleur.ai/v1/dispatch", "production_tunnel_forbidden"],
      ["https://ssh.soleur.ai/v1/dispatch", "production_tunnel_forbidden"],
      ["https://registry.soleur.ai/v1/dispatch", "production_tunnel_forbidden"],
      ["https://deploy-bridge.soleur.ai/v1/dispatch", "production_tunnel_forbidden"],
      ["https://deploy-web-1.soleur.ai/v1/dispatch", "production_tunnel_forbidden"],
      ["https://deploy-web-2.soleur.ai/v1/dispatch", "production_tunnel_forbidden"],
    ];
    for (const [badUrl, reason] of cases) {
      expectRefusal(() => resolve(hetznerEnv({ FACTORY_RUNNER_TUNNEL_URL: badUrl })), reason);
    }

    expectRefusal(
      () => resolve(stagingEnv({ FACTORY_DISPATCH_MODE: "unknown_mode" })),
      "invalid_dispatch_mode",
    );

    expectRefusal(() => resolve({}), "host_not_in_staging_allowlist");
  });

  describe("reconcileByOpKey: one test per reconcile branch (signed reply, F2 binding, F3 503s)", () => {
    const probeInput = {
      runId: "run-1",
      tenantId: "tenant-staging-synthetic",
      projectId: "proj-1",
      repoId: "repo-1",
      stage: "implement" as const,
      stageAttempt: 2,
      executionEpoch: 3,
      opKey: "run-1:implement:2:3",
    };
    const echo = { runId: "run-1", executionEpoch: 3, stageAttempt: 2, workspace: "present" };
    const OP = probeInput.opKey;

    const probe = async (
      respond: (url: string, init: RequestInit | undefined) => Promise<Response>,
    ) =>
      createRunnerTunnelBridge({
        config: resolve(hetznerEnv()),
        fetcher: { fetch: async (input, init) => respond(String(input), init) },
      }).reconciler!.reconcileByOpKey(probeInput);
    const signed = (status: number, fields: Record<string, unknown>, secret = RUNNER_HMAC) =>
      (url: string, init: RequestInit | undefined) => signedReply(url, init, status, fields, secret);

    test("found_completed succeeded, same attempt -> found_completed with headSha", async () => {
      expect(await probe(signed(200, { kind: "found_completed", ...echo, outcome: "succeeded", headSha: "a".repeat(40) }))).toEqual({
        kind: "found_completed",
        opKey: OP,
        outcome: "succeeded",
        headSha: "a".repeat(40),
      });
    });

    test("found_completed failed with reason timeout, same attempt -> found_completed carrying the reason", async () => {
      expect(await probe(signed(200, { kind: "found_completed", ...echo, outcome: "failed", reason: "timeout" }))).toEqual({
        kind: "found_completed",
        opKey: OP,
        outcome: "failed",
        reason: "timeout",
      });
    });

    test("found_running, same attempt -> found_running", async () => {
      expect(await probe(signed(200, { kind: "found_running", ...echo }))).toEqual({ kind: "found_running", opKey: OP });
    });

    test("not_found echoing the request -> not_found; a non-echoing not_found -> probe_error", async () => {
      expect(await probe(signed(200, { kind: "not_found", ...echo }))).toEqual({ kind: "not_found", opKey: OP });
      expect(await probe(signed(200, { kind: "not_found", ...echo, stageAttempt: 1 }))).toEqual({
        kind: "probe_error",
        reason: "reconcile_echo_mismatch",
      });
    });

    test("F2: a lower (executionEpoch, stageAttempt), running or completed -> earlier_attempt_active, never its outcome", async () => {
      expect(await probe(signed(200, { kind: "found_running", ...echo, stageAttempt: 1 }))).toEqual({
        kind: "earlier_attempt_active",
        opKey: OP,
      });
      expect(await probe(signed(200, { kind: "found_completed", ...echo, executionEpoch: 2, outcome: "succeeded", headSha: "b".repeat(40) }))).toEqual({
        kind: "earlier_attempt_active",
        opKey: OP,
      });
    });

    test("F2: a higher (executionEpoch, stageAttempt) -> stale_epoch_rejected", async () => {
      expect(await probe(signed(200, { kind: "found_running", ...echo, executionEpoch: 4 }))).toEqual({
        kind: "stale_epoch_rejected",
        opKey: OP,
      });
      expect(await probe(signed(200, { kind: "found_completed", ...echo, stageAttempt: 3, outcome: "failed" }))).toEqual({
        kind: "stale_epoch_rejected",
        opKey: OP,
      });
    });

    test("opKey or runId mismatch in a signed body -> probe_error", async () => {
      expect(await probe(signed(200, { kind: "found_running", ...echo, opKey: "wrong-op" }))).toEqual({
        kind: "probe_error",
        reason: "reconcile_response_signature_invalid",
      });
      expect(await probe(signed(200, { kind: "found_running", ...echo, runId: "run-2" }))).toEqual({
        kind: "probe_error",
        reason: "reconcile_run_id_mismatch",
      });
    });

    test("T5: unsigned 200, a reply signed with another secret, or a body status not bound to the HTTP status -> reconcile_response_signature_invalid", async () => {
      const invalid = { kind: "probe_error", reason: "reconcile_response_signature_invalid" };
      expect(
        await probe(async () => new Response(JSON.stringify({ status: 200, opKey: OP, kind: "found_running", ...echo }), { status: 200 })),
      ).toEqual(invalid);
      expect(await probe(signed(200, { kind: "found_running", ...echo }, STAGING_HMAC))).toEqual(invalid);
      expect(await probe(signed(200, { kind: "found_running", ...echo, status: 202 }))).toEqual(invalid);
    });

    test("signed 410 tenant_erased -> runner_claimed_tenant_erased; unsigned 410 -> signature invalid", async () => {
      expect(await probe(signed(410, { code: "tenant_erased" }))).toEqual({ kind: "runner_claimed_tenant_erased", opKey: OP });
      expect(
        await probe(async () => new Response(JSON.stringify({ status: 410, opKey: OP, code: "tenant_erased" }), { status: 410 })),
      ).toEqual({ kind: "probe_error", reason: "reconcile_response_signature_invalid" });
    });

    test("F3: unsigned 503 nonce_store_fresh / state_store_unavailable -> store_unavailable; other 503 -> probe_error", async () => {
      for (const code of ["nonce_store_fresh", "state_store_unavailable"] as const) {
        expect(await probe(async () => new Response(JSON.stringify({ code }), { status: 503 }))).toEqual({ kind: "store_unavailable", code });
      }
      expect(await probe(async () => new Response("upstream", { status: 503 }))).toEqual({ kind: "probe_error", reason: "reconcile_http_503" });
    });

    test("HTTP 500 and transport throw -> probe_error", async () => {
      expect(await probe(async () => new Response("err", { status: 500 }))).toEqual({ kind: "probe_error", reason: "reconcile_http_500" });
      expect(
        await probe(async () => {
          throw new TypeError("network down");
        }),
      ).toEqual({ kind: "probe_error", reason: "TypeError" });
    });
  });
});

// ---------------------------------------------------------------------------
// Guard 1 — Runner credential isolation (resolver chokepoint)
// ---------------------------------------------------------------------------

/** Guard 1 H1: 3 members x {unset, ""}. */
const MISSING_MEMBER_CASES: ReadonlyArray<{ readonly variable: RunnerVar; readonly value: string | undefined; readonly label: string }> =
  RUNNER_VARS.flatMap((variable) => [
    { variable, value: undefined, label: "unset" },
    { variable, value: "", label: "empty string" },
  ]);

/** Guard 1 H1: every (runner member A, other member B) pair; A is set to B's value. */
const COLLISION_CASES: ReadonlyArray<{ readonly a: RunnerVar; readonly b: MemberVar }> = RUNNER_VARS.flatMap((a) =>
  [...RUNNER_VARS.filter((r) => r !== a), ...NON_RUNNER_VARS].map((b) => ({ a, b })),
);

describe("Guard 1: runner credential isolation in resolveRunnerBridgeConfig", () => {
  test("Test 1: hetzner_tunnel with three distinct runner values (one with interior spaces) and staging present resolves verbatim", () => {
    expect(RUNNER_ACCESS_SECRET).toContain(" ");
    const cfg = resolve(hetznerEnv());
    expect(cfg.mode).toBe("hetzner_tunnel");
    expect(cfg.credentials).toEqual(RUNNER_CREDENTIALS);
    expect(cfg.credentials.accessClientSecret).toBe(RUNNER_ACCESS_SECRET);
  });

  test("Guard 1 H2: distinct runner values with interior spaces and non-ASCII printable characters resolve verbatim", () => {
    const nonAscii = {
      FACTORY_RUNNER_ACCESS_CLIENT_ID: "synthetic runner id with spaces 0101 llllllllllll",
      FACTORY_RUNNER_ACCESS_CLIENT_SECRET: "synthetic-runner-zugang-ÄÖÜ-0102-mmmmmmmmmmmm",
      FACTORY_RUNNER_DISPATCH_HMAC_SECRET: "synthetic-runner-hmac-é→✓-0103-nnnnnnnnnnnn",
    };
    const cfg = resolve(hetznerEnv(nonAscii));
    expect(cfg.credentials).toEqual({
      accessClientId: nonAscii.FACTORY_RUNNER_ACCESS_CLIENT_ID,
      accessClientSecret: nonAscii.FACTORY_RUNNER_ACCESS_CLIENT_SECRET,
      hmacSecret: nonAscii.FACTORY_RUNNER_DISPATCH_HMAC_SECRET,
    });
  });

  test("Guard 1 H1: missing-member table has 6 cases over exactly the three runner bindings; collision table has 30 rows", () => {
    expect(MISSING_MEMBER_CASES.length).toBe(6);
    expect([...new Set(MISSING_MEMBER_CASES.map((c) => c.variable))].sort()).toEqual([...RUNNER_VARS].sort());
    expect(COLLISION_CASES.length).toBe(30);
    expect(new Set(COLLISION_CASES.map((c) => `${c.a}|${c.b}`)).size).toBe(30);
    expect(NON_RUNNER_VARS.length).toBe(8);
  });

  for (const c of MISSING_MEMBER_CASES) {
    test(`Tests 2-3: ${c.variable} ${c.label} (staging present) -> runner_credentials_not_configured`, () => {
      const err = expectRefusal(
        () => resolve(hetznerEnv({ [c.variable]: c.value })),
        "runner_credentials_not_configured",
      );
      expect(err.statusCode).toBe(503);
      expect(err.message).toContain(c.variable);
      // The cause is "not set" (not the 32-byte minimum): an empty string is absence.
      expect(err.message).toContain("is not set");
      expect(err.safeExtra).toEqual({ variable: c.variable });
      expectNoValueLeak(err);
    });
  }

  test("Guard 1 row 3: staging present, every runner value missing -> refused (no fallback to FACTORY_STAGING_*)", () => {
    expectRefusal(() => resolve(hetznerEnvNoRunnerCreds()), "runner_credentials_not_configured");
  });

  test("Test 4: runner HMAC equals FACTORY_DISPATCH_HMAC_SECRET -> runner_credentials_reused", () => {
    const err = expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_DISPATCH_HMAC_SECRET: STAGING_HMAC })),
      "runner_credentials_reused",
    );
    expect(err.statusCode).toBe(503);
    expect(err.safeExtra).toEqual({
      collidingVarA: "FACTORY_RUNNER_DISPATCH_HMAC_SECRET",
      collidingVarB: "FACTORY_DISPATCH_HMAC_SECRET",
    });
    expectNoValueLeak(err);
  });

  test("Test 5: staging_sink with runner values set uses the staging values", () => {
    const cfg = resolve(stagingEnv({
      FACTORY_RUNNER_ACCESS_CLIENT_ID: RUNNER_ID,
      FACTORY_RUNNER_ACCESS_CLIENT_SECRET: RUNNER_ACCESS_SECRET,
      FACTORY_RUNNER_DISPATCH_HMAC_SECRET: RUNNER_HMAC,
    }));
    expect(cfg).toEqual({ mode: "staging_sink", dispatchUrl: SINK_DISPATCH, credentials: STAGING_CREDENTIALS });
  });

  test("Guard 1 row 9: staging_sink credentials pass through byte-identical (no trim, no checks, FACTORY_RUNNER_* never read)", () => {
    const paddedHmac = `${STAGING_HMAC} `;
    const env = stagingEnv({ FACTORY_DISPATCH_HMAC_SECRET: paddedHmac, FACTORY_STAGING_ACCESS_CLIENT_ID: "short" });
    let runnerReads = 0;
    for (const name of RUNNER_VARS) {
      Object.defineProperty(env, name, {
        enumerable: true,
        get() {
          runnerReads += 1;
          return BASE_VALUES[name];
        },
      });
    }
    const cfg = resolve(env);
    expect(cfg.credentials.hmacSecret).toBe(paddedHmac);
    expect(cfg.credentials.accessClientId).toBe("short");
    expect(cfg.credentials.accessClientSecret).toBe(STAGING_ACCESS_SECRET);
    expect(runnerReads).toBe(0);
  });

  test("Test 16: runner HMAC = a distinct value + trailing newline (and leading space) -> runner_credentials_not_configured", () => {
    const err = expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_DISPATCH_HMAC_SECRET: `${RUNNER_HMAC}\n` })),
      "runner_credentials_not_configured",
    );
    expect(err.safeExtra).toEqual({ variable: "FACTORY_RUNNER_DISPATCH_HMAC_SECRET" });
    expect(err.message).toContain("whitespace");
    const leading = expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_ACCESS_CLIENT_ID: ` ${RUNNER_ID}` })),
      "runner_credentials_not_configured",
    );
    expect(leading.message).toContain("whitespace");
    expectNoValueLeak(leading);
  });

  test("Test 16b: runner HMAC = a distinct 31-byte value -> runner_credentials_not_configured; 32 bytes (incl. multi-byte) resolves", () => {
    const thirtyOne = "synthetic-31-byte-runner-hmac-x";
    expect(UTF8_ENCODER.encode(thirtyOne).byteLength).toBe(31);
    const err = expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_DISPATCH_HMAC_SECRET: thirtyOne })),
      "runner_credentials_not_configured",
    );
    expect(err.safeExtra).toEqual({ variable: "FACTORY_RUNNER_DISPATCH_HMAC_SECRET" });
    expect(err.message).toContain("shorter than 32 bytes");

    const thirtyTwo = `${thirtyOne}y`;
    expect(UTF8_ENCODER.encode(thirtyTwo).byteLength).toBe(32);
    expect(resolve(hetznerEnv({ FACTORY_RUNNER_DISPATCH_HMAC_SECRET: thirtyTwo })).credentials.hmacSecret).toBe(thirtyTwo);

    // 16 two-byte characters = 32 UTF-8 bytes (the minimum counts bytes, not characters).
    const multiByte = "é".repeat(16);
    expect(resolve(hetznerEnv({ FACTORY_RUNNER_DISPATCH_HMAC_SECRET: multiByte })).credentials.hmacSecret).toBe(multiByte);
  });

  test("Test 17: runner HMAC = CALLBACK_HMAC_SECRET -> runner_credentials_reused", () => {
    const err = expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_DISPATCH_HMAC_SECRET: CALLBACK_HMAC })),
      "runner_credentials_reused",
    );
    expect(err.safeExtra).toEqual({
      collidingVarA: "FACTORY_RUNNER_DISPATCH_HMAC_SECRET",
      collidingVarB: "CALLBACK_HMAC_SECRET",
    });
    expectNoValueLeak(err);
  });

  for (const [name, value] of [
    ["MAIN_GUARD_INTERNAL_SECRET", MAIN_GUARD],
    ["REPAIR_ATTESTATION_SECRET", REPAIR_ATTESTATION],
    ["PRIVACY_HMAC_SECRET", PRIVACY_HMAC],
  ] as const) {
    test(`Test 18: runner Access secret = ${name} -> runner_credentials_reused`, () => {
      const err = expectRefusal(
        () => resolve(hetznerEnv({ FACTORY_RUNNER_ACCESS_CLIENT_SECRET: value })),
        "runner_credentials_reused",
      );
      expect(err.safeExtra).toEqual({ collidingVarA: "FACTORY_RUNNER_ACCESS_CLIENT_SECRET", collidingVarB: name });
      expectNoValueLeak(err);
    });
  }

  test("Test 18b: runner Access secret = FACTORY_SUPABASE_SERVICE_ROLE_KEY -> runner_credentials_reused", () => {
    const err = expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_ACCESS_CLIENT_SECRET: SUPABASE_ROLE })),
      "runner_credentials_reused",
    );
    expect(err.safeExtra).toEqual({
      collidingVarA: "FACTORY_RUNNER_ACCESS_CLIENT_SECRET",
      collidingVarB: "FACTORY_SUPABASE_SERVICE_ROLE_KEY",
    });
  });

  test("Test 19: two runner members equal -> runner_credentials_reused", () => {
    const err = expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_DISPATCH_HMAC_SECRET: RUNNER_ACCESS_SECRET })),
      "runner_credentials_reused",
    );
    expect(err.safeExtra).toEqual({
      collidingVarA: "FACTORY_RUNNER_ACCESS_CLIENT_SECRET",
      collidingVarB: "FACTORY_RUNNER_DISPATCH_HMAC_SECRET",
    });
    expectNoValueLeak(err);
  });

  test("Test 20: runner Access id = FACTORY_STAGING_ACCESS_CLIENT_ID -> runner_credentials_reused (no Worker-internal collision)", () => {
    const err = expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_ACCESS_CLIENT_ID: STAGING_ID })),
      "runner_credentials_reused",
    );
    expect(err.safeExtra).toEqual({
      collidingVarA: "FACTORY_RUNNER_ACCESS_CLIENT_ID",
      collidingVarB: "FACTORY_STAGING_ACCESS_CLIENT_ID",
    });
  });

  test("Test 20: runner Access secret = FACTORY_STAGING_ACCESS_CLIENT_SECRET -> runner_credentials_reused (no Worker-internal collision)", () => {
    const err = expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_ACCESS_CLIENT_SECRET: STAGING_ACCESS_SECRET })),
      "runner_credentials_reused",
    );
    expect(err.safeExtra).toEqual({
      collidingVarA: "FACTORY_RUNNER_ACCESS_CLIENT_SECRET",
      collidingVarB: "FACTORY_STAGING_ACCESS_CLIENT_SECRET",
    });
  });

  for (const { a, b } of COLLISION_CASES) {
    test(`Guard 1 collision table: ${a} = ${b} -> runner_credentials_reused naming only the two variables`, () => {
      const err = expectRefusal(() => resolve(hetznerEnv({ [a]: BASE_VALUES[b] })), "runner_credentials_reused");
      expect(err.statusCode).toBe(503);
      expect(Object.keys(err.safeExtra).sort()).toEqual(["collidingVarA", "collidingVarB"]);
      expect([err.safeExtra["collidingVarA"], err.safeExtra["collidingVarB"]].sort()).toEqual([a, b].sort());
      expect(RUNNER_VARS as ReadonlyArray<unknown>).toContain(err.safeExtra["collidingVarA"]);
      expectNoValueLeak(err);
    });
  }

  test("Test 26: distinct runner values with PRIVACY_HMAC_SECRET and the staging credential bindings unset resolves (unbound entries skipped)", () => {
    const cfg = resolve(hetznerEnv({
      PRIVACY_HMAC_SECRET: undefined,
      FACTORY_STAGING_ACCESS_CLIENT_ID: undefined,
      FACTORY_STAGING_ACCESS_CLIENT_SECRET: undefined,
      FACTORY_DISPATCH_HMAC_SECRET: "",
    }));
    expect(cfg.credentials).toEqual(RUNNER_CREDENTIALS);
  });

  test("Test 26b: CALLBACK_HMAC_SECRET === FACTORY_DISPATCH_HMAC_SECRET with distinct runner values resolves (only runner values are checked)", () => {
    const cfg = resolve(hetznerEnv({ FACTORY_DISPATCH_HMAC_SECRET: CALLBACK_HMAC }));
    expect(cfg.credentials).toEqual(RUNNER_CREDENTIALS);
  });

  // SEC-1: a whitespace-padded copy of a runner value in another binding is still reuse.
  for (const [name, padded] of [
    ["CALLBACK_HMAC_SECRET", `${RUNNER_HMAC}\n`],
    ["FACTORY_DISPATCH_HMAC_SECRET", ` ${RUNNER_HMAC}`],
    ["FACTORY_STAGING_ACCESS_CLIENT_SECRET", `\t${RUNNER_ACCESS_SECRET} `],
  ] as const) {
    test(`SEC-1: ${name} = whitespace-padded runner value -> runner_credentials_reused`, () => {
      const err = expectRefusal(() => resolve(hetznerEnv({ [name]: padded })), "runner_credentials_reused");
      expect(err.safeExtra["collidingVarB"]).toBe(name);
      expect(RUNNER_VARS as ReadonlyArray<unknown>).toContain(err.safeExtra["collidingVarA"]);
      expectNoValueLeak(err);
    });
  }

  test("SEC-1: a padded non-colliding Worker secret is not reuse, and the runner credentials are returned verbatim", () => {
    const cfg = resolve(hetznerEnv({ CALLBACK_HMAC_SECRET: ` ${CALLBACK_HMAC} ` }));
    expect(cfg.credentials).toEqual(RUNNER_CREDENTIALS);
    expect(cfg.credentials.accessClientSecret).toBe(RUNNER_ACCESS_SECRET);
  });

  test("worker.tf secret_text drift: every secret_text binding is a reuse or runner binding, and every reuse binding is in worker.tf", () => {
    const tf = readFileSync(join(import.meta.dir, "..", "..", "infra", "worker.tf"), "utf8");
    const occurrences = (tf.match(/type\s*=\s*"secret_text"/g) ?? []).length;
    const names = [...tf.matchAll(/type\s*=\s*"secret_text"\s*\n\s*name\s*=\s*"([A-Za-z0-9_]+)"/g)].map((m) => m[1] ?? "");
    expect(occurrences).toBeGreaterThan(0);
    expect(names.length).toBe(occurrences);
    expect(new Set(names).size).toBe(names.length);
    const reuse: ReadonlyArray<string> = bridgeModule.RUNNER_CREDENTIAL_REUSE_BINDINGS ?? [];
    const runner: ReadonlyArray<string> = bridgeModule.RUNNER_CREDENTIAL_BINDINGS ?? [];
    expect(reuse.length).toBeGreaterThanOrEqual(NON_RUNNER_VARS.length);
    expect(runner.length).toBe(RUNNER_VARS.length);
    expect([...runner].sort()).toEqual([...RUNNER_VARS].sort());
    expect([...reuse].sort()).toEqual([...NON_RUNNER_VARS].sort());
    // The two source-of-truth lists are disjoint.
    expect(reuse.filter((n) => runner.includes(n))).toEqual([]);
    // tf -> source: every secret_text binding is classified by exactly one list.
    expect(names.filter((n) => !reuse.includes(n) && !runner.includes(n))).toEqual([]);
    // source -> tf: every reuse binding is provisioned as a secret_text binding.
    expect(reuse.filter((n) => !names.includes(n))).toEqual([]);
    // Runner bindings are not yet provisioned in worker.tf, so source -> tf is
    // asserted for the reuse list only; tf -> source above already covers runner names.
  });
});

// ---------------------------------------------------------------------------
// Guard 2 — Staging-only runner host
// ---------------------------------------------------------------------------

describe("Guard 2: staging-only runner host", () => {
  test("RUNNER_PRODUCTION_HOSTS is exported and names the production runner host", () => {
    const hosts = bridgeModule.RUNNER_PRODUCTION_HOSTS;
    expect(hosts instanceof Set).toBe(true);
    expect(hosts?.has("factory-runner.soleur.ai")).toBe(true);
  });

  test("Test 6: dispatch URL https://factory-runner.soleur.ai/v1/dispatch is refused in both modes", () => {
    expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_TUNNEL_URL: PROD_RUNNER_DISPATCH })),
      "production_tunnel_forbidden",
    );
    expectRefusal(
      () => resolve(stagingEnv({ FACTORY_STAGING_DISPATCH_URL: PROD_RUNNER_DISPATCH })),
      "production_tunnel_forbidden",
    );
  });

  test("Test 7 / Guard 2 row 3: staging dispatch URL + explicit reconcile URL on factory-runner.soleur.ai -> production_tunnel_forbidden", () => {
    expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_RECONCILE_URL: PROD_RUNNER_RECONCILE })),
      "production_tunnel_forbidden",
    );
  });

  test("Test 8 / Guard 2 row 4: FACTORY-RUNNER.SOLEUR.AI. variant -> production_tunnel_forbidden (dispatch, reconcile, staging_sink)", () => {
    expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_TUNNEL_URL: "https://FACTORY-RUNNER.SOLEUR.AI./v1/dispatch" })),
      "production_tunnel_forbidden",
    );
    expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_RECONCILE_URL: "https://FACTORY-RUNNER.SOLEUR.AI./v1/reconcile" })),
      "production_tunnel_forbidden",
    );
    expectRefusal(
      () => resolve(stagingEnv({ FACTORY_STAGING_DISPATCH_URL: "https://factory-runner.soleur.ai./v1/dispatch" })),
      "production_tunnel_forbidden",
    );
  });

  test("Guard 2 row 5: URL validation precedes credential resolution (all FACTORY_RUNNER_* unset)", () => {
    expectRefusal(
      () => resolve(hetznerEnvNoRunnerCreds({ FACTORY_RUNNER_TUNNEL_URL: PROD_RUNNER_DISPATCH })),
      "production_tunnel_forbidden",
    );
    expectRefusal(
      () => resolve(hetznerEnvNoRunnerCreds({ FACTORY_RUNNER_TUNNEL_URL: "http://factory-runner-staging.soleur.ai/v1/dispatch" })),
      "https_required",
    );
    expectRefusal(
      () => resolve(hetznerEnvNoRunnerCreds({ FACTORY_RUNNER_RECONCILE_URL: PROD_RUNNER_RECONCILE })),
      "production_tunnel_forbidden",
    );
  });

  test("Guard 2 row 6: ideographic full stop host resolves to the rebuilt canonical dispatchUrl", () => {
    const cfg = resolve(hetznerEnv({ FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-staging\u3002soleur.ai/v1/dispatch" }));
    expect(cfg.dispatchUrl).toBe(STAGING_RUNNER_DISPATCH);
    if (cfg.mode === "hetzner_tunnel") {
      expect(cfg.reconcileUrl).toBe(STAGING_RUNNER_RECONCILE);
    } else {
      throw new Error("expected hetzner_tunnel");
    }
  });

  test("Test 21: hetzner_tunnel + FACTORY_RUNNER_TUNNEL_URL on the sink host -> host_not_in_staging_allowlist", () => {
    expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_TUNNEL_URL: SINK_DISPATCH })),
      "host_not_in_staging_allowlist",
    );
  });

  test("Test 22: staging_sink + FACTORY_STAGING_DISPATCH_URL on the staging runner host -> host_not_in_staging_allowlist", () => {
    expectRefusal(
      () => resolve(stagingEnv({ FACTORY_STAGING_DISPATCH_URL: STAGING_RUNNER_DISPATCH })),
      "host_not_in_staging_allowlist",
    );
  });

  test("Test 23: FACTORY_DISPATCH_MODE=\"HETZNER_TUNNEL\" -> invalid_dispatch_mode", () => {
    expectRefusal(() => resolve(hetznerEnv({ FACTORY_DISPATCH_MODE: "HETZNER_TUNNEL" })), "invalid_dispatch_mode");
  });

  test("Test 24: FACTORY_DISPATCH_MODE=\"  \" resolves staging_sink", () => {
    const cfg = resolve(stagingEnv({ FACTORY_DISPATCH_MODE: "  " }));
    expect(cfg).toEqual({ mode: "staging_sink", dispatchUrl: SINK_DISPATCH, credentials: STAGING_CREDENTIALS });
  });

  test("Test 25: hetzner_tunnel with FACTORY_RUNNER_TUNNEL_URL unset and valid creds -> host_not_in_staging_allowlist", () => {
    expectRefusal(() => resolve(hetznerEnv({ FACTORY_RUNNER_TUNNEL_URL: undefined })), "host_not_in_staging_allowlist");
  });

  test("Test 29 / Guard 2 row 1: factory-runner-dev.soleur.ai -> host_not_in_staging_allowlist", () => {
    expectRefusal(
      () => resolve(hetznerEnv({ FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-dev.soleur.ai/v1/dispatch" })),
      "host_not_in_staging_allowlist",
    );
  });

  test("Test 29 / Guard 2 H1: factory-runner-staging.soleur.ai and its explicit :443 variant resolve", () => {
    expect(resolve(hetznerEnv()).dispatchUrl).toBe(STAGING_RUNNER_DISPATCH);
    const cfg = resolve(hetznerEnv({ FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-staging.soleur.ai:443/v1/dispatch" }));
    expect(cfg.dispatchUrl).toBe(STAGING_RUNNER_DISPATCH);
  });

  // Expected values checked against bun `new URL` (CTO S8; workerd parity unverified):
  //   factory%2Drunner.soleur.ai -> factory-runner.soleur.ai; embedded tab stripped;
  //   factory-runner.soleur\u3002ai. -> factory-runner.soleur.ai.; Cyrillic lookalike -> xn--...;
  //   [::1] stays [::1]; :8443 and u:p@ are preserved for the credentials-or-port refusal.
  const H3_ROWS: ReadonlyArray<readonly [string, string]> = [
    ["https://factory%2Drunner.soleur.ai/v1/dispatch", "production_tunnel_forbidden"],
    ["https://factory-run\tner.soleur.ai/v1/dispatch", "production_tunnel_forbidden"],
    ["https://factory-runner.soleur\u3002ai./v1/dispatch", "production_tunnel_forbidden"],
    ["https://factory-runner-st\u0430ging.soleur.ai/v1/dispatch", "host_not_in_staging_allowlist"],
    ["https://[::1]/v1/dispatch", "host_not_in_staging_allowlist"],
    ["https://factory-runner-staging.soleur.ai:8443/v1/dispatch", "host_not_in_staging_allowlist"],
    ["https://u:p@factory-runner-staging.soleur.ai/v1/dispatch", "host_not_in_staging_allowlist"],
  ];
  for (const [url, reason] of H3_ROWS) {
    test(`Guard 2 H3 host normalization: ${JSON.stringify(url)} -> ${reason}`, () => {
      expectRefusal(() => resolve(hetznerEnv({ FACTORY_RUNNER_TUNNEL_URL: url })), reason);
    });
  }
});

// ---------------------------------------------------------------------------
// S2 — Runner credential and URL chokepoint (comment-stripped source scan)
// ---------------------------------------------------------------------------

/** Strips `//` and block comments while keeping string and template literal text. */
function stripComments(src: string): string {
  let out = "";
  let quote: string | null = null;
  let i = 0;
  while (i < src.length) {
    const c = src[i] ?? "";
    const next = src[i + 1] ?? "";
    if (quote !== null) {
      out += c;
      if (c === "\\") {
        out += next;
        i += 2;
        continue;
      }
      if (c === quote) quote = null;
      i += 1;
      continue;
    }
    if (c === "/" && next === "/") {
      while (i < src.length && src[i] !== "\n") i += 1;
      continue;
    }
    if (c === "/" && next === "*") {
      const end = src.indexOf("*/", i + 2);
      i = end === -1 ? src.length : end + 2;
      out += " ";
      continue;
    }
    if (c === '"' || c === "'" || c === "`") quote = c;
    out += c;
    i += 1;
  }
  return out;
}

const SRC_DIR = join(import.meta.dir, "..", "src");
const CONTRACT_DIR = join(import.meta.dir, "..", "..", "contract");
const BRIDGE_FILE = "runner-tunnel-bridge.ts";

/** Worker sources plus the shared contract modules (ADR-352 D4), which the Worker bundles too. */
function srcFiles(): ReadonlyArray<{ readonly rel: string; readonly code: string }> {
  const worker = (readdirSync(SRC_DIR, { recursive: true }) as string[])
    .filter((rel) => rel.endsWith(".ts"))
    .sort()
    .map((rel) => ({ rel, code: stripComments(readFileSync(join(SRC_DIR, rel), "utf8")) }));
  const contract = readdirSync(CONTRACT_DIR)
    .filter((name) => name.endsWith(".ts"))
    .sort()
    .map((name) => ({ rel: `../contract/${name}`, code: stripComments(readFileSync(join(CONTRACT_DIR, name), "utf8")) }));
  return [...worker, ...contract];
}

function countMatches(code: string, re: RegExp): number {
  return [...code.matchAll(re)].length;
}

/** Property access (`.FACTORY_RUNNER_X` or `["FACTORY_RUNNER_X"]`) of a runner binding. */
const RUNNER_ENV_ACCESS_RE = /(?:\.\s*|\[\s*["'`])FACTORY_RUNNER_[A-Z0-9_]*/g;

describe("S2: runner credential and URL chokepoint source scan", () => {
  test("stripComments drops comments and keeps string text", () => {
    expect(stripComments('a // env.FACTORY_RUNNER_X\nb /* env.FACTORY_RUNNER_Y */ c "//kept" `/*kept*/`')).toBe(
      'a \nb   c "//kept" `/*kept*/`',
    );
  });

  test("FACTORY_RUNNER_* property access occurs only in runner-tunnel-bridge.ts", () => {
    const files = srcFiles();
    expect(files.length).toBeGreaterThanOrEqual(10);
    const bridge = files.filter((f) => f.rel === BRIDGE_FILE);
    expect(bridge.length).toBe(1);
    // Positive control: the chokepoint itself does read runner bindings.
    expect(countMatches(bridge[0]!.code, RUNNER_ENV_ACCESS_RE)).toBeGreaterThan(0);
    const offenders = files
      .filter((f) => f.rel !== BRIDGE_FILE)
      .flatMap((f) => [...f.code.matchAll(RUNNER_ENV_ACCESS_RE)].map((m) => `${f.rel}: ${m[0]}`));
    expect(offenders).toEqual([]);
  });

  test("no non-bridge module names a runner binding outside the CfRuntimeEnv field declarations", () => {
    // Catches the literal spellings the property-access scan above cannot: destructuring
    // (`const { FACTORY_RUNNER_X: v } = env`), `Reflect.get(env, "FACTORY_RUNNER_X")`, a const
    // key, or a `startsWith("FACTORY_RUNNER")` prefix scan. A name assembled at runtime from
    // fragments (`"FACTORY_" + "RUNNER_X"`) is out of reach of any source scan. The only
    // sanctioned occurrences are the optional field declarations on CfRuntimeEnv in cf-runtime.ts.
    const BARE_TOKEN_RE = /\bFACTORY_RUNNER/g;
    const DECLARATION_RE = /^\s*readonly (FACTORY_RUNNER_[A-Z0-9_]+)\?: string;$/;
    const files = srcFiles().filter((f) => f.rel !== BRIDGE_FILE);
    const tokens: string[] = [];
    const declarations: string[] = [];
    for (const f of files) {
      f.code.split("\n").forEach((line, idx) => {
        const declared = f.rel === "cf-runtime.ts" ? DECLARATION_RE.exec(line) : null;
        if (declared !== null) {
          declarations.push(declared[1]!);
          return;
        }
        for (const m of line.matchAll(BARE_TOKEN_RE)) tokens.push(`${f.rel}:${idx + 1}: ${m[0]}`);
      });
    }
    expect(tokens).toEqual([]);
    // Totality: the declarations are exactly the bridge's runner bindings (URLs + credentials).
    expect(declarations.sort()).toEqual(
      [
        "FACTORY_RUNNER_ACCESS_CLIENT_ID",
        "FACTORY_RUNNER_ACCESS_CLIENT_SECRET",
        "FACTORY_RUNNER_DISPATCH_HMAC_SECRET",
        "FACTORY_RUNNER_PURGE_URL",
        "FACTORY_RUNNER_RECONCILE_URL",
        "FACTORY_RUNNER_TUNNEL_URL",
      ].sort(),
    );
    // An exported binding list would let another module read `env[list[i]]` with no token at all.
    const listUsers = files.flatMap((f) =>
      countMatches(f.code, /\bRUNNER_CREDENTIAL_(?:REUSE_)?BINDINGS\b/g) > 0 ? [f.rel] : [],
    );
    expect(listUsers).toEqual([]);
  });

  test("runner dispatch/reconcile URLs and credentials reach FactoryRunWorkflow only via resolveRunnerBridgeConfig", () => {
    const files = srcFiles();
    const nonBridge = files.filter((f) => f.rel !== BRIDGE_FILE);
    const callSites = (re: RegExp) =>
      nonBridge.flatMap((f) => (countMatches(f.code, re) > 0 ? [`${f.rel}:${countMatches(f.code, re)}`] : []));
    expect(callSites(/\bresolveRunnerBridgeConfig\(/g)).toEqual(["cf-runtime.ts:1"]);
    expect(callSites(/\bcreateRunnerTunnelBridge\(/g)).toEqual(["cf-runtime.ts:1"]);
    expect(callSites(/\bnew FactoryRunWorkflow\(/g)).toEqual(["cf-runtime.ts:1"]);
    // The purge config (F6) has its own chokepoint: the erase wiring and the purge entrypoint.
    expect(callSites(/\bresolveRunnerPurgeConfig\(/g)).toEqual(["cf-runtime.ts:2"]);
    expect(callSites(/\bcreateRunnerPurgeClient\(/g)).toEqual(["cf-runtime.ts:1"]);
    // No non-bridge module reads a runner or sink URL binding.
    expect(
      callSites(/\.\s*(?:FACTORY_STAGING_DISPATCH_URL|FACTORY_RUNNER_TUNNEL_URL|FACTORY_RUNNER_RECONCILE_URL|FACTORY_RUNNER_PURGE_URL)\b/g),
    ).toEqual([]);

    const cfRuntime = files.find((f) => f.rel === "cf-runtime.ts")!.code;
    expect(countMatches(cfRuntime, /\bbridgeConfig = resolveRunnerBridgeConfig\(env\);/g)).toBe(1);
    expect(countMatches(cfRuntime, /\bconfig: bridgeConfig,/g)).toBe(1);
    expect(countMatches(cfRuntime, /\bdispatchUrl:/g)).toBe(1);
    expect(countMatches(cfRuntime, /\bdispatchUrl: bridge\.dispatchUrl,/g)).toBe(1);
    for (const field of ["accessClientId", "accessClientSecret", "hmacSecret"]) {
      expect(countMatches(cfRuntime, new RegExp(`\\b${field}:`, "g"))).toBe(1);
      expect(countMatches(cfRuntime, new RegExp(`\\b${field}: bridgeConfig\\.credentials\\.${field},`, "g"))).toBe(1);
    }

    const workflow = files.find((f) => f.rel === "workflow.ts")!.code;
    expect(countMatches(workflow, /\bthis\.dispatchUrl = deps\.dispatchUrl;/g)).toBe(1);
    // Both dispatch sites go through dispatchWithRetries -> dispatchAttempt, the one fetch site.
    expect(countMatches(workflow, /\bthis\.dispatchUrl\b/g)).toBe(2);
    expect(countMatches(workflow, /\bdispatchUrl: this\.dispatchUrl,/g)).toBe(1);
    expect(countMatches(workflow, /\breconcileUrl\b/g)).toBe(0);
  });
});
