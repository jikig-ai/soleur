/**
 * Opt-in `--live` Cloudflare staging smoke harness (Gate 2 entry precondition).
 *
 * Enforces a strict POSITIVE ALLOWLIST before any network call:
 * - `--live` CLI flag explicitly required
 * - Account ID MUST equal the main `Soleur` account (`66d4f93f7397f196544e9fe84c3557c2`)
 *   (specifically refuses isolated `Soleur Keyward` `ef4cdddb9aae42cb52055c99a4e8b912`
 *    and retiring legacy `4d5ba6f096b2686fbdd404167dd4e125`)
 * - Dispatch URL MUST use `https://` and hostname `dispatch-staging.soleur.ai`
 *   (specifically refuses production tunnel hosts `deploy/ssh/registry/app/deploy-bridge.soleur.ai`)
 * - Outbound requests pin `redirect: "error"`
 * - `--target runner` (ADR-352) dispatches to the Hetzner runner instead, through a two-entry
 *   allowlist `{ sink: dispatch-staging.soleur.ai, runner: factory-runner-staging.soleur.ai }`
 *   that refuses cross-use, with the runner credentials and `hetzner_tunnel` ingress rules; the
 *   production runner `factory-runner.soleur.ai` is refused like every production host
 */

import { GuardRefusalError } from "../src/contracts.ts";
import { dispatchStageOverTunnel } from "../src/workflow.ts";

export const ALLOWED_STAGING_ACCOUNT_ID = "66d4f93f7397f196544e9fe84c3557c2";
export const FORBIDDEN_KEYWARD_ACCOUNT_ID = "ef4cdddb9aae42cb52055c99a4e8b912";
export const FORBIDDEN_LEGACY_ACCOUNT_ID = "4d5ba6f096b2686fbdd404167dd4e125";
export const ALLOWED_STAGING_HOST = "dispatch-staging.soleur.ai";

/** The smoke targets: each target accepts only its own host, never the other's (ADR-352). */
export type SmokeTarget = "sink" | "runner";

/** The two-entry target allowlist. */
export const SMOKE_TARGET_HOSTS: Readonly<Record<SmokeTarget, string>> = {
  sink: ALLOWED_STAGING_HOST,
  runner: "factory-runner-staging.soleur.ai",
};

const PRODUCTION_TUNNEL_HOSTS: ReadonlySet<string> = new Set([
  "deploy.soleur.ai",
  "ssh.soleur.ai",
  "registry.soleur.ai",
  "app.soleur.ai",
  "deploy-web-1.soleur.ai",
  "deploy-web-2.soleur.ai",
  "deploy-bridge.soleur.ai",
  "factory-runner.soleur.ai",
]);

export interface StagingSmokeSafetyResult {
  readonly accountId: string;
  readonly hostname: string;
  readonly url: string;
}

/**
 * Positive-allowlist guard verified by Guard G4 mutation tests (`G4-M2..G4-M5`).
 */
export function assertStagingSmokeSafe(input: {
  readonly liveFlag: boolean;
  readonly accountId: string;
  readonly dispatchUrl: string;
  /** Defaults to `sink` (the Gate 2 smoke). */
  readonly target?: SmokeTarget;
}): StagingSmokeSafetyResult {
  const target: SmokeTarget = input.target ?? "sink";
  if (!input.liveFlag) {
    throw new GuardRefusalError(
      "live_flag_required",
      400,
      "Refusing live staging smoke without explicit --live flag",
    );
  }

  const normalizedAccount = input.accountId.trim().toLowerCase();
  if (normalizedAccount === FORBIDDEN_KEYWARD_ACCOUNT_ID) {
    throw new GuardRefusalError(
      "keyward_account_forbidden",
      403,
      "Refusing Soleur Keyward account (ADR-341 Guard 3 strict isolation)",
    );
  }
  if (normalizedAccount === FORBIDDEN_LEGACY_ACCOUNT_ID) {
    throw new GuardRefusalError(
      "legacy_account_forbidden",
      403,
      "Refusing retiring legacy Cloudflare account",
    );
  }
  if (normalizedAccount !== ALLOWED_STAGING_ACCOUNT_ID) {
    throw new GuardRefusalError(
      "account_not_in_staging_allowlist",
      403,
      "Cloudflare account ID is not in the Gate 2 staging positive allowlist",
    );
  }

  let parsedUrl: URL;
  try {
    parsedUrl = new URL(input.dispatchUrl);
  } catch {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      400,
      "Invalid dispatch URL",
    );
  }

  if (parsedUrl.protocol !== "https:") {
    throw new GuardRefusalError(
      "https_required",
      400,
      "Live staging smoke requires https:// scheme",
    );
  }

  if (
    parsedUrl.username !== "" ||
    parsedUrl.password !== "" ||
    (parsedUrl.port !== "" && parsedUrl.port !== "443")
  ) {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      403,
      "Refusing embedded URL credentials or non-default port in staging smoke",
    );
  }

  const normalizedHost = parsedUrl.hostname.toLowerCase().replace(/\.+$/, "");
  if (PRODUCTION_TUNNEL_HOSTS.has(normalizedHost)) {
    throw new GuardRefusalError(
      "production_tunnel_forbidden",
      403,
      "Refusing production tunnel hostname in staging smoke",
    );
  }
  if (normalizedHost !== SMOKE_TARGET_HOSTS[target]) {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      403,
      `Dispatch hostname is not the allowlisted host for --target ${target}`,
    );
  }

  const normalizedUrl = new URL(parsedUrl.toString());
  normalizedUrl.hostname = normalizedHost;
  return {
    accountId: normalizedAccount,
    hostname: normalizedHost,
    url: normalizedUrl.toString(),
  };
}

const ALLOWLISTED_REASON_RE = /^[a-z0-9_]{1,64}$/;

async function extractAllowlistedSinkReason(res: Response): Promise<string | undefined> {
  const ct = res.headers.get("content-type") ?? "";
  if (!ct.toLowerCase().includes("application/json")) {
    return undefined;
  }
  try {
    const text = (await res.clone().text()).slice(0, 1024);
    const parsed: unknown = JSON.parse(text);
    if (
      typeof parsed === "object" &&
      parsed !== null &&
      !Array.isArray(parsed) &&
      Object.hasOwn(parsed, "reason")
    ) {
      const reason = (parsed as Record<string, unknown>)["reason"];
      if (typeof reason === "string" && ALLOWLISTED_REASON_RE.test(reason)) {
        return reason;
      }
    }
  } catch {
    return undefined;
  }
  return undefined;
}

/**
 * Parses `--target sink|runner` (default `sink`). Any other value is refused before any
 * network call.
 */
export function parseSmokeTarget(args: ReadonlyArray<string>): SmokeTarget {
  const idx = args.indexOf("--target");
  if (idx === -1) return "sink";
  const value = args[idx + 1];
  if (value === "sink" || value === "runner") return value;
  throw new GuardRefusalError("invalid_envelope_value", 400, "--target must be sink or runner");
}

/** The env variable names each target reads (runner values never fall back to the sink's). */
export const SMOKE_TARGET_ENV: Readonly<
  Record<SmokeTarget, { readonly url: string; readonly accessId: string; readonly accessSecret: string; readonly hmac: string }>
> = {
  sink: {
    url: "FACTORY_STAGING_DISPATCH_URL",
    accessId: "FACTORY_STAGING_ACCESS_CLIENT_ID",
    accessSecret: "FACTORY_STAGING_ACCESS_CLIENT_SECRET",
    hmac: "FACTORY_DISPATCH_HMAC_SECRET",
  },
  runner: {
    url: "FACTORY_RUNNER_TUNNEL_URL",
    accessId: "FACTORY_RUNNER_ACCESS_CLIENT_ID",
    accessSecret: "FACTORY_RUNNER_ACCESS_CLIENT_SECRET",
    hmac: "FACTORY_RUNNER_DISPATCH_HMAC_SECRET",
  },
};

async function runCli(): Promise<void> {
  const args = process.argv.slice(2);
  const liveFlag = args.includes("--live");
  const target = parseSmokeTarget(args);
  const names = SMOKE_TARGET_ENV[target];
  const accountId = process.env["CF_ACCOUNT_ID"] ?? "";
  const dispatchUrl = process.env[names.url] ?? "";
  const accessClientId = process.env[names.accessId] ?? "";
  const accessClientSecret = process.env[names.accessSecret] ?? "";
  const hmacSecret = process.env[names.hmac] ?? "";

  const verified = assertStagingSmokeSafe({ liveFlag, accountId, dispatchUrl, target });
  if (accessClientId.length === 0 || accessClientSecret.length === 0 || hmacSecret.length === 0) {
    process.stderr.write(`live-staging-smoke: ${names.accessId}, ${names.accessSecret}, and ${names.hmac} are required\n`);
    process.exit(1);
  }
  const smokeId = Date.now();
  let sinkReason: string | undefined;
  const outcome = await dispatchStageOverTunnel({
    fetcher: {
      fetch: async (input, init) => {
        const res = await fetch(input, { ...init, redirect: "error" });
        if (res.status !== 202) {
          sinkReason = await extractAllowlistedSinkReason(res);
        }
        return res;
      },
    },
    dispatchUrl: verified.url,
    accessClientId,
    accessClientSecret,
    hmacSecret,
    nonce: crypto.randomUUID(),
    nowMs: Date.now(),
    ...(target === "runner" ? { mode: "hetzner_tunnel" as const } : {}),
    payload:
      target === "runner"
        ? {
            runId: `gate3-runner-smoke-${smokeId}`,
            tenantId: "tenant-staging-synthetic",
            projectId: "proj-staging-smoke",
            stage: "implement",
            stageAttempt: 1,
            executionEpoch: 1,
            opKey: `runner-smoke-${smokeId}`,
            timeoutMs: 600_000,
          }
        : {
            runId: "gate2-staging-smoke-run",
            tenantId: "tenant-staging-synthetic",
            projectId: "proj-staging-smoke",
            stage: "implement",
            stageAttempt: 1,
            executionEpoch: 1,
            opKey: `smoke-${smokeId}`,
          },
  });

  process.stdout.write(
    `${JSON.stringify({
      verifiedAccount: verified.accountId,
      target,
      outcome,
      ...(sinkReason !== undefined ? { sinkReason } : {}),
    })}\n`,
  );
  if (outcome.kind !== "accepted") {
    process.exit(1);
  }
}

if (import.meta.main) {
  await runCli();
}
