/**
 * Read-only, zero-network Node-erasable discoverability probe (preflight Check 10).
 *
 * Runs under `/usr/bin/node apps/factory-orchestrator/worker/scripts/probe-health.ts`
 * inside the credential-free bubblewrap sandbox (`PATH=/usr/local/bin:/usr/bin:/bin`).
 * Installs the offline network guard, invokes the real Worker `fetch(/health)`,
 * asserts HTTP 200 and `status === "ok"`, prints JSON to stdout, and exits 0.
 */

import "../test/no-network.ts";
import { isRecord } from "../src/contracts.ts";
import worker from "../src/index.ts";

const PROBE_ORIGIN = "https://local.invalid";

async function main(): Promise<void> {
  const res = await worker.fetch(new Request(`${PROBE_ORIGIN}/health`, { method: "GET" }), {
    WORKER_ORIGIN: PROBE_ORIGIN,
    CALLBACK_HMAC_SECRET: "probe-unused",
    MAIN_GUARD_INTERNAL_SECRET: "probe-unused",
  });

  if (res.status !== 200) {
    process.stderr.write(`probe-health: expected HTTP 200, got ${res.status}\n`);
    process.exit(1);
  }

  const bodyText = await res.text();
  let parsed: unknown;
  try {
    parsed = JSON.parse(bodyText);
  } catch {
    process.stderr.write("probe-health: invalid JSON response\n");
    process.exit(1);
  }

  if (!isRecord(parsed) || parsed["status"] !== "ok") {
    process.stderr.write("probe-health: missing status=ok\n");
    process.exit(1);
  }

  process.stdout.write(`${bodyText}\n`);
}

await main();
