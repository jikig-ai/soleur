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
 */

import { GuardRefusalError } from "../src/contracts.ts";
import { dispatchStageOverTunnel } from "../src/workflow.ts";

export const ALLOWED_STAGING_ACCOUNT_ID = "66d4f93f7397f196544e9fe84c3557c2";
export const FORBIDDEN_KEYWARD_ACCOUNT_ID = "ef4cdddb9aae42cb52055c99a4e8b912";
export const FORBIDDEN_LEGACY_ACCOUNT_ID = "4d5ba6f096b2686fbdd404167dd4e125";
export const ALLOWED_STAGING_HOST = "dispatch-staging.soleur.ai";

const PRODUCTION_TUNNEL_HOSTS: ReadonlySet<string> = new Set([
  "deploy.soleur.ai",
  "ssh.soleur.ai",
  "registry.soleur.ai",
  "app.soleur.ai",
  "deploy-bridge.soleur.ai",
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
}): StagingSmokeSafetyResult {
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
  if (normalizedHost !== ALLOWED_STAGING_HOST) {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      403,
      "Dispatch hostname is not in the Gate 2 staging positive allowlist",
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

async function runCli(): Promise<void> {
  const args = process.argv.slice(2);
  const liveFlag = args.includes("--live");
  const accountId = process.env["CF_ACCOUNT_ID"] ?? "";
  const dispatchUrl = process.env["FACTORY_STAGING_DISPATCH_URL"] ?? "";
  const accessClientId = process.env["FACTORY_STAGING_ACCESS_CLIENT_ID"] ?? "";
  const accessClientSecret = process.env["FACTORY_STAGING_ACCESS_CLIENT_SECRET"] ?? "";
  const hmacSecret = process.env["FACTORY_DISPATCH_HMAC_SECRET"] ?? "";

  const verified = assertStagingSmokeSafe({ liveFlag, accountId, dispatchUrl });
  if (accessClientId.length === 0 || accessClientSecret.length === 0 || hmacSecret.length === 0) {
    process.stderr.write(
      "live-staging-smoke: FACTORY_STAGING_ACCESS_CLIENT_ID, FACTORY_STAGING_ACCESS_CLIENT_SECRET, and FACTORY_DISPATCH_HMAC_SECRET are required\n",
    );
    process.exit(1);
  }
  const outcome = await dispatchStageOverTunnel({
    fetcher: { fetch: (input, init) => fetch(input, { ...init, redirect: "error" }) },
    dispatchUrl: verified.url,
    accessClientId,
    accessClientSecret,
    hmacSecret,
    nonce: crypto.randomUUID(),
    nowMs: Date.now(),
    payload: {
      runId: "gate2-staging-smoke-run",
      tenantId: "tenant-staging-synthetic",
      projectId: "proj-staging-smoke",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: `smoke-${Date.now()}`,
    },
  });

  process.stdout.write(`${JSON.stringify({ verifiedAccount: verified.accountId, outcome })}\n`);
  if (outcome.kind !== "accepted") {
    process.exit(1);
  }
}

if (import.meta.main) {
  await runCli();
}
