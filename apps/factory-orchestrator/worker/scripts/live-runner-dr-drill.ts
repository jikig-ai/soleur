/**
 * Opt-in `--live` runner DR drill (ADR-352 runbook tooling (ii) and (iii)).
 *
 * Targets ONLY `factory-runner-staging.soleur.ai`:
 * - (ii) seeds a synthetic tombstone on the runner through the signed `/v1/purge` call
 *   (opKey `purge:<tenantIdHash>`, epoch `"0"`, body `{ tenantIdHash }`), counting only a
 *   verified signed 200 as acknowledged;
 * - (iii) reads the `workspace` state through a signed `/v1/reconcile` for a synthetic op,
 *   verifying the signed reply and its F2 binding.
 *
 * Safety invariants (checked before any network call):
 * - `--live` CLI flag explicitly required;
 * - Cloudflare account must be the main Soleur account (Keyward and the legacy account refused);
 * - runner URL must be `https://factory-runner-staging.soleur.ai/...` (the sink host, the
 *   production runner `factory-runner.soleur.ai` and every production Soleur host are refused);
 * - tenant must match `^tenant-staging-(synthetic|dr-[a-z0-9-]{1,32})$`; only its hash is sent;
 * - outbound requests pin `redirect: "error"`.
 */

import { GuardRefusalError, PRODUCTION_FORBIDDEN_HOSTS, UTF8_ENCODER } from "../src/contracts.ts";
import {
  RUNNER_PRODUCTION_HOSTS,
  createRunnerPurgeClient,
  readVerifiedRunnerResponse,
  signedRunnerHeaders,
  type RunnerCredentials,
  type RunnerPurgeCallResult,
} from "../src/runner-tunnel-bridge.ts";
import type { TunnelFetcher } from "../src/workflow.ts";
import { tenantIdHash } from "../../contract/canonical-hmac.ts";
import { RUNNER_PATHS, parseReconcileReply } from "../../contract/runner-wire.ts";
import {
  ALLOWED_STAGING_ACCOUNT_ID,
  FORBIDDEN_KEYWARD_ACCOUNT_ID,
  FORBIDDEN_LEGACY_ACCOUNT_ID,
  SMOKE_TARGET_HOSTS,
} from "./live-staging-smoke.ts";

/** The only host this drill may reach. */
export const RUNNER_DR_HOST = SMOKE_TARGET_HOSTS.runner;
const SYNTHETIC_DR_TENANT_RE = /^tenant-staging-(?:synthetic|dr-[a-z0-9-]{1,32})$/;
const DR_FETCH_TIMEOUT_MS = 15_000;

/** The verified drill target. */
export interface RunnerDrSafetyResult {
  readonly accountId: string;
  readonly origin: string;
  readonly tenantId: string;
}

/**
 * Positive-allowlist guard for the runner DR drill; throws `GuardRefusalError` before any
 * network call on any violation.
 */
export function assertRunnerDrSafe(input: {
  readonly liveFlag: boolean;
  readonly accountId: string;
  readonly runnerUrl: string;
  readonly tenantId: string;
}): RunnerDrSafetyResult {
  if (!input.liveFlag) {
    throw new GuardRefusalError("live_flag_required", 400, "Refusing the runner DR drill without --live");
  }
  const account = input.accountId.trim().toLowerCase();
  if (account === FORBIDDEN_KEYWARD_ACCOUNT_ID) {
    throw new GuardRefusalError("keyward_account_forbidden", 403, "Refusing the Soleur Keyward account");
  }
  if (account === FORBIDDEN_LEGACY_ACCOUNT_ID) {
    throw new GuardRefusalError("legacy_account_forbidden", 403, "Refusing the retiring legacy account");
  }
  if (account !== ALLOWED_STAGING_ACCOUNT_ID) {
    throw new GuardRefusalError("account_not_in_staging_allowlist", 403, "Account is not the staging account");
  }
  let parsed: URL;
  try {
    parsed = new URL(input.runnerUrl);
  } catch {
    throw new GuardRefusalError("host_not_in_staging_allowlist", 400, "Invalid runner URL");
  }
  if (parsed.protocol !== "https:") {
    throw new GuardRefusalError("https_required", 400, "Runner URL requires https://");
  }
  if (parsed.username !== "" || parsed.password !== "" || (parsed.port !== "" && parsed.port !== "443")) {
    throw new GuardRefusalError("host_not_in_staging_allowlist", 403, "Runner URL must not carry credentials or a port");
  }
  const host = parsed.hostname.toLowerCase().replace(/\.+$/, "");
  if (PRODUCTION_FORBIDDEN_HOSTS.has(host) || RUNNER_PRODUCTION_HOSTS.has(host)) {
    throw new GuardRefusalError("production_tunnel_forbidden", 403, "Refusing a production host");
  }
  if (host !== RUNNER_DR_HOST) {
    throw new GuardRefusalError("host_not_in_staging_allowlist", 403, "The runner DR drill targets factory-runner-staging.soleur.ai only");
  }
  if (!SYNTHETIC_DR_TENANT_RE.test(input.tenantId)) {
    throw new GuardRefusalError("synthetic_tenant_required", 403, "The runner DR drill accepts synthetic staging tenants only");
  }
  return { accountId: account, origin: `https://${host}`, tenantId: input.tenantId };
}

/** Result of the signed reconcile probe (tooling (iii)). */
export type RunnerWorkspaceProbe =
  | { readonly ok: true; readonly kind: string; readonly workspace: "present" | "absent" }
  | { readonly ok: false; readonly reason: string };

/** The drill verdict; `passed` needs an acknowledged purge and an absent workspace. */
export interface RunnerDrVerdict {
  readonly purge: RunnerPurgeCallResult;
  readonly reconcile: RunnerWorkspaceProbe;
  readonly passed: boolean;
}

/**
 * Reads `workspace` for one op through a signed `/v1/reconcile`, verifying the signed reply and
 * its F2 binding. Never throws for a runner answer.
 */
export async function probeRunnerWorkspace(input: {
  readonly fetcher: TunnelFetcher;
  readonly origin: string;
  readonly credentials: RunnerCredentials;
  readonly tenantId: string;
  readonly op: { readonly runId: string; readonly stage: string; readonly stageAttempt: number; readonly executionEpoch: number; readonly opKey: string };
  readonly nowMs: () => number;
}): Promise<RunnerWorkspaceProbe> {
  const path = RUNNER_PATHS.reconcile;
  const nonce = crypto.randomUUID();
  const executionEpoch = String(input.op.executionEpoch);
  const bodyText = JSON.stringify({ ...input.op, tenantIdHash: await tenantIdHash(input.tenantId) });
  const headers = await signedRunnerHeaders({
    credentials: input.credentials,
    path,
    nonce,
    timestampSec: String(Math.floor(input.nowMs() / 1000)),
    opKey: input.op.opKey,
    executionEpoch,
    bodyBytes: UTF8_ENCODER.encode(bodyText),
  });
  let res: Response;
  try {
    res = await input.fetcher.fetch(`${input.origin}${path}`, {
      method: "POST",
      redirect: "error",
      signal: AbortSignal.timeout(DR_FETCH_TIMEOUT_MS),
      headers,
      body: bodyText,
    });
  } catch (err) {
    return { ok: false, reason: err instanceof Error ? err.name : "reconcile_transport_error" };
  }
  if (res.status !== 200) {
    await res.body?.cancel().catch(() => undefined);
    return { ok: false, reason: `reconcile_http_${res.status}` };
  }
  const verified = await readVerifiedRunnerResponse({
    res,
    route: "reconcile",
    hmacSecret: input.credentials.hmacSecret,
    path,
    nonce,
    opKey: input.op.opKey,
    executionEpoch,
    nowMs: input.nowMs(),
  });
  if (!verified.ok) {
    return { ok: false, reason: verified.failure === "signature" ? "reconcile_response_signature_invalid" : `reconcile_${verified.reason}` };
  }
  const reply = parseReconcileReply(verified.response.body, input.op);
  if (!reply.ok) return { ok: false, reason: `reconcile_${reply.code}` };
  return { ok: true, kind: reply.value.kind, workspace: reply.value.workspace };
}

/** Runs tooling (ii) then (iii) against the verified target. */
export async function runRunnerDrDrill(input: {
  readonly fetcher: TunnelFetcher;
  readonly target: RunnerDrSafetyResult;
  readonly credentials: RunnerCredentials;
  readonly nowMs?: () => number;
}): Promise<RunnerDrVerdict> {
  const nowMs = input.nowMs ?? (() => Date.now());
  const hash = await tenantIdHash(input.target.tenantId);
  const purge = await createRunnerPurgeClient({
    config: { purgeUrl: `${input.target.origin}${RUNNER_PATHS.purge}`, credentials: input.credentials },
    fetcher: input.fetcher,
    nowMs,
    timeoutMs: DR_FETCH_TIMEOUT_MS,
  }).purge(hash);
  const drillId = nowMs();
  const reconcile = await probeRunnerWorkspace({
    fetcher: input.fetcher,
    origin: input.target.origin,
    credentials: input.credentials,
    tenantId: input.target.tenantId,
    op: {
      runId: `dr-runner-${drillId}`,
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: `dr-runner-${drillId}:implement:1:1`,
    },
    nowMs,
  });
  const passed = purge.kind === "acknowledged" && reconcile.ok && reconcile.workspace === "absent";
  return { purge, reconcile, passed };
}

async function runCli(): Promise<void> {
  const args = process.argv.slice(2);
  const target = assertRunnerDrSafe({
    liveFlag: args.includes("--live"),
    accountId: process.env["CF_ACCOUNT_ID"] ?? "",
    runnerUrl: process.env["FACTORY_RUNNER_TUNNEL_URL"] ?? "",
    tenantId: process.env["DR_TENANT_ID"] ?? "tenant-staging-dr-runner",
  });
  const credentials: RunnerCredentials = {
    accessClientId: process.env["FACTORY_RUNNER_ACCESS_CLIENT_ID"] ?? "",
    accessClientSecret: process.env["FACTORY_RUNNER_ACCESS_CLIENT_SECRET"] ?? "",
    hmacSecret: process.env["FACTORY_RUNNER_DISPATCH_HMAC_SECRET"] ?? "",
  };
  if (Object.values(credentials).some((v) => v.length === 0)) {
    process.stderr.write(
      "live-runner-dr-drill: FACTORY_RUNNER_ACCESS_CLIENT_ID, FACTORY_RUNNER_ACCESS_CLIENT_SECRET and FACTORY_RUNNER_DISPATCH_HMAC_SECRET are required\n",
    );
    process.exit(1);
  }
  const verdict = await runRunnerDrDrill({
    fetcher: { fetch: (input, init) => fetch(input, { ...init, redirect: "error" }) },
    target,
    credentials,
  });
  process.stdout.write(`${JSON.stringify({ verifiedAccount: target.accountId, ...verdict })}\n`);
  if (!verdict.passed) process.exit(1);
}

if (import.meta.main) {
  await runCli();
}
