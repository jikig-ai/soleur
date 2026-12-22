import "./no-network.ts";

import { describe, expect, test } from "bun:test";

import { GuardRefusalError } from "../src/contracts.ts";
import { assertRunnerDrSafe, runRunnerDrDrill } from "../scripts/live-runner-dr-drill.ts";
import { assertStagingSmokeSafe, parseSmokeTarget } from "../scripts/live-staging-smoke.ts";
import { tenantIdHash } from "../../contract/canonical-hmac.ts";
import { requestHeaderMap, signedRunnerResponse, type SignableRequest } from "./helpers.ts";

const ACCOUNT = "66d4f93f7397f196544e9fe84c3557c2";
const RUNNER_URL = "https://factory-runner-staging.soleur.ai/v1/dispatch";
const SECRET = ["synthetic", "runner-dispatch-hmac", "1001", "c".repeat(12)].join("-");
const CREDENTIALS = { accessClientId: "id", accessClientSecret: "secret", hmacSecret: SECRET };
const TENANT = "tenant-staging-dr-runner";

function refusal(fn: () => unknown): string {
  try {
    fn();
  } catch (err) {
    expect(err).toBeInstanceOf(GuardRefusalError);
    return (err as GuardRefusalError).reason;
  }
  throw new Error("expected a refusal");
}

describe("live-staging-smoke --target runner: two-entry allowlist refusing cross-use", () => {
  test("each target accepts only its own host; the production runner is refused", () => {
    expect(parseSmokeTarget([])).toBe("sink");
    expect(parseSmokeTarget(["--target", "runner"])).toBe("runner");
    expect(refusal(() => parseSmokeTarget(["--target", "prod"]))).toBe("invalid_envelope_value");
    const base = { liveFlag: true, accountId: ACCOUNT };
    expect(assertStagingSmokeSafe({ ...base, dispatchUrl: RUNNER_URL, target: "runner" }).hostname).toBe("factory-runner-staging.soleur.ai");
    expect(refusal(() => assertStagingSmokeSafe({ ...base, dispatchUrl: RUNNER_URL }))).toBe("host_not_in_staging_allowlist");
    expect(
      refusal(() => assertStagingSmokeSafe({ ...base, dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch", target: "runner" })),
    ).toBe("host_not_in_staging_allowlist");
    expect(
      refusal(() => assertStagingSmokeSafe({ ...base, dispatchUrl: "https://factory-runner.soleur.ai/v1/dispatch", target: "runner" })),
    ).toBe("production_tunnel_forbidden");
  });
});

describe("live-runner-dr-drill safety", () => {
  test("refuses without --live, on a foreign account, the sink host, the production runner, or a real tenant", () => {
    const ok = { liveFlag: true, accountId: ACCOUNT, runnerUrl: RUNNER_URL, tenantId: TENANT };
    expect(assertRunnerDrSafe(ok)).toEqual({ accountId: ACCOUNT, origin: "https://factory-runner-staging.soleur.ai", tenantId: TENANT });
    expect(refusal(() => assertRunnerDrSafe({ ...ok, liveFlag: false }))).toBe("live_flag_required");
    expect(refusal(() => assertRunnerDrSafe({ ...ok, accountId: "ef4cdddb9aae42cb52055c99a4e8b912" }))).toBe("keyward_account_forbidden");
    expect(refusal(() => assertRunnerDrSafe({ ...ok, runnerUrl: "https://dispatch-staging.soleur.ai/v1/dispatch" }))).toBe(
      "host_not_in_staging_allowlist",
    );
    expect(refusal(() => assertRunnerDrSafe({ ...ok, runnerUrl: "https://factory-runner.soleur.ai/v1/dispatch" }))).toBe(
      "production_tunnel_forbidden",
    );
    expect(refusal(() => assertRunnerDrSafe({ ...ok, runnerUrl: "http://factory-runner-staging.soleur.ai/v1/dispatch" }))).toBe(
      "https_required",
    );
    expect(refusal(() => assertRunnerDrSafe({ ...ok, tenantId: "tenant-alpha" }))).toBe("synthetic_tenant_required");
  });
});

describe("live-runner-dr-drill run (offline fake runner)", () => {
  async function drill(answer: (req: SignableRequest, path: string) => Response | Promise<Response>) {
    const seen: SignableRequest[] = [];
    const verdict = await runRunnerDrDrill({
      fetcher: {
        async fetch(input, init) {
          const req = typeof input === "string" ? new Request(input, init) : input;
          const signable = { url: req.url, headers: requestHeaderMap(req) };
          seen.push(signable);
          return answer(signable, new URL(req.url).pathname);
        },
      },
      target: assertRunnerDrSafe({ liveFlag: true, accountId: ACCOUNT, runnerUrl: RUNNER_URL, tenantId: TENANT }),
      credentials: CREDENTIALS,
      nowMs: () => Date.parse("2026-12-20T12:00:00.000Z"),
    });
    return { verdict, seen };
  }

  test("signed purge 200 then signed reconcile not_found/absent -> passed; only the tenant hash leaves", async () => {
    const hash = await tenantIdHash(TENANT);
    const { verdict, seen } = await drill((req, path) => {
      if (path === "/v1/purge") {
        return signedRunnerResponse({ request: req, secret: SECRET, status: 200, fields: { tenantIdHash: hash, erasedOps: 0, workspacesDeleted: 0 } });
      }
      const opKey = req.headers["soleur-op-key"] ?? "";
      return signedRunnerResponse({
        request: req,
        secret: SECRET,
        status: 200,
        fields: { kind: "not_found", runId: opKey.split(":")[0], executionEpoch: 1, stageAttempt: 1, workspace: "absent" },
      });
    });
    expect(verdict.passed).toBe(true);
    expect(verdict.reconcile).toEqual({ ok: true, kind: "not_found", workspace: "absent" });
    expect(seen.map((s) => new URL(s.url).host)).toEqual(["factory-runner-staging.soleur.ai", "factory-runner-staging.soleur.ai"]);
  });

  test("unsigned answers never pass", async () => {
    const { verdict } = await drill(() => new Response(JSON.stringify({ status: 200 }), { status: 200 }));
    expect(verdict.passed).toBe(false);
    expect(verdict.purge).toEqual({ kind: "unacknowledged", reason: "purge_response_signature_invalid" });
    expect(verdict.reconcile).toEqual({ ok: false, reason: "reconcile_response_signature_invalid" });
  });
});
