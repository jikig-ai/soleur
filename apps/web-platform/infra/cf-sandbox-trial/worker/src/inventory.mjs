// Cloudflare Containers Inventory v2 orphan verifier for #9859 Arm D.
// Lifted and adapted from soleur-ai/cloudflare-soleur/src/preview-inventory.js:
// - Paginates /containers/applications and /instances-v2 with cycle detection and page cap.
// - Fail-closed: unknown/missing instance states count as active (never assume stopped).
// - Scoped strictly to the trial worker prefix (exact match or hyphen-delimited suffix).

import { realpathSync } from "node:fs";
import { pathToFileURL } from "node:url";

const ACCOUNT_RE = /^[a-f0-9]{32}$/;
const APP_ID_RE = /^(?:[a-f0-9]{32}|[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})$/;
const INSTANCE_ID_RE = /^[a-f0-9]{64}$/;
const PREFIX_RE = /^soleur-cf-sandbox-trial(?:-[a-z0-9]{1,12})?$/;
const INACTIVE_STATES = new Set(["stopped", "failed", "inactive"]);
const TRANSIENT_STOP_STATES = new Set(["stopping"]);
const MAX_PAGES = 100;
const MAX_DELETE_ATTEMPTS = 3;

async function listPaginated(accountId, token, path, fetchImpl = fetch) {
  if (!ACCOUNT_RE.test(accountId) || !token) {
    throw new Error("inventory_config");
  }
  const url = new URL(`https://api.cloudflare.com/client/v4/accounts/${accountId}/containers/applications${path}`);
  const rows = [];
  const seenPages = new Set();

  for (let page = 0; page < MAX_PAGES; page++) {
    const response = await fetchImpl(url.href, {
      headers: { Authorization: `Bearer ${token}` },
      redirect: "manual",
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) {
      await response.body?.cancel?.().catch(() => {});
      throw new Error("inventory_read");
    }
    const body = await response.json();
    if (
      body?.success !== true ||
      !Array.isArray(body.result) ||
      !body.result_info ||
      typeof body.result_info !== "object" ||
      Array.isArray(body.result_info)
    ) {
      throw new Error("inventory_read");
    }
    rows.push(...body.result);
    const next = body.result_info.next_page_token;
    if (next == null || next === "") return rows;
    if (typeof next !== "string" || seenPages.has(next)) {
      throw new Error("inventory_pagination");
    }
    seenPages.add(next);
    url.searchParams.set("page_token", next);
  }
  throw new Error("inventory_pagination");
}

function matchesPrefix(name, prefix) {
  return name === prefix || name.startsWith(`${prefix}-`);
}

export async function listTrialApplications({ accountId, token, prefix = "soleur-cf-sandbox-trial" }, fetchImpl = fetch) {
  if (!PREFIX_RE.test(prefix)) {
    throw new Error("inventory_prefix");
  }
  const apps = await listPaginated(accountId, token, "", fetchImpl);
  return apps
    .filter((app) => typeof app?.name === "string" && matchesPrefix(app.name, prefix))
    .map((app) => {
      if (!APP_ID_RE.test(app.id)) throw new Error("inventory_application");
      return { id: app.id, name: app.name };
    });
}

async function deleteCloudflareResource(url, token, errorCode, fetchImpl = fetch) {
  const response = await fetchImpl(url, {
    method: "DELETE",
    headers: { Authorization: `Bearer ${token}` },
    redirect: "manual",
    signal: AbortSignal.timeout(15_000),
  });
  if (response.status === 404) {
    await response.body?.cancel?.().catch(() => {});
    return { deleted: false, alreadyAbsent: true, status: 404 };
  }
  if (response.status === 204) {
    await response.body?.cancel?.().catch(() => {});
    return { deleted: true, alreadyAbsent: false, status: 204 };
  }
  if (!response.ok) {
    await response.body?.cancel?.().catch(() => {});
    const err = new Error(`${errorCode}: HTTP ${response.status}`);
    err.status = response.status;
    throw err;
  }
  const raw = await response.text();
  if (raw.trim().length > 0) {
    let parsed;
    try {
      parsed = JSON.parse(raw);
    } catch {
      throw new Error(errorCode);
    }
    if (parsed && typeof parsed === "object" && parsed.success === false) {
      throw new Error(errorCode);
    }
  }
  return { deleted: true, alreadyAbsent: false, status: response.status };
}

export async function teardownTrialResources(
  {
    accountId,
    token,
    prefix = "soleur-cf-sandbox-trial",
    waitSeconds = 60,
    pollIntervalMs = 5_000,
    retryDelayMs = 2_000,
  } = {},
  fetchImpl = fetch,
  sleepImpl = (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
) {
  if (!ACCOUNT_RE.test(accountId) || !token) {
    throw new Error("inventory_config");
  }
  if (!PREFIX_RE.test(prefix)) {
    throw new Error("inventory_prefix");
  }

  // Step 1: Delete the Worker script directly (?force=true) to detach DO bindings without
  // touching /storage/kv/namespaces (least-privilege no-KV trial token).
  const workerUrl = `https://api.cloudflare.com/client/v4/accounts/${accountId}/workers/scripts/${encodeURIComponent(prefix)}?force=true`;
  const workerRes = await deleteCloudflareResource(workerUrl, token, "teardown_worker_delete", fetchImpl);

  // Step 2: Delete any matching trial Container applications so orphaned DO-managed apps
  // cannot outlive the deleted Worker or collide with subsequent fresh deploys.
  const apps = await listTrialApplications({ accountId, token, prefix }, fetchImpl);
  let deletedApplications = 0;
  for (const app of apps) {
    const appUrl = `https://api.cloudflare.com/client/v4/accounts/${accountId}/containers/applications/${app.id}`;
    for (let attempt = 1; attempt <= MAX_DELETE_ATTEMPTS; attempt++) {
      try {
        const res = await deleteCloudflareResource(appUrl, token, "teardown_application_delete", fetchImpl);
        if (res.deleted) deletedApplications++;
        break;
      } catch (err) {
        const retryable = err?.status === 409 || err?.status === 429 || (err?.status >= 500 && err?.status < 600);
        if (!retryable || attempt === MAX_DELETE_ATTEMPTS) throw err;
        await sleepImpl(retryDelayMs * attempt);
      }
    }
  }

  // Step 3: Verify zero active container instances remain (fail-closed).
  const clean = await verifyTrialClean(
    { accountId, token, prefix, waitSeconds, pollIntervalMs },
    fetchImpl,
    sleepImpl,
  );
  return {
    clean: clean.clean,
    workerDeleted: workerRes.deleted,
    workerAlreadyAbsent: workerRes.alreadyAbsent,
    deletedApplications,
    applicationsChecked: clean.applicationsChecked,
    activeCount: clean.activeCount,
  };
}

export async function listActiveTrialInstances({ accountId, token, prefix = "soleur-cf-sandbox-trial" }, fetchImpl = fetch) {
  const apps = await listTrialApplications({ accountId, token, prefix }, fetchImpl);
  const active = [];
  for (const app of apps) {
    const rows = await listPaginated(accountId, token, `/${app.id}/instances-v2`, fetchImpl);
    for (const row of rows) {
      if (row?.application_id !== app.id || !INSTANCE_ID_RE.test(row?.id)) {
        throw new Error("inventory_instance");
      }
      if (!INACTIVE_STATES.has(row.status?.state)) {
        active.push({ applicationId: app.id, instanceId: row.id, state: row.status?.state ?? "unknown" });
      }
    }
  }
  return { applications: apps, active };
}

export async function verifyTrialClean(
  { accountId, token, prefix = "soleur-cf-sandbox-trial", waitSeconds = 0, pollIntervalMs = 5_000 } = {},
  fetchImpl = fetch,
  sleepImpl = (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
) {
  const deadline = Date.now() + Math.max(0, Number(waitSeconds) || 0) * 1000;
  for (;;) {
    const result = await listActiveTrialInstances({ accountId, token, prefix }, fetchImpl);
    if (result.active.length === 0) {
      return { clean: true, applicationsChecked: result.applications.length, activeCount: 0 };
    }
    const onlyStopping = result.active.every((inst) => TRANSIENT_STOP_STATES.has(inst.state));
    if (!onlyStopping || Date.now() >= deadline) {
      const err = new Error(`cleanup_incomplete: ${result.active.length} active trial instance(s) remaining`);
      err.active = result.active;
      throw err;
    }
    await sleepImpl(Math.min(pollIntervalMs, Math.max(1, deadline - Date.now())));
  }
}

function isDirectCliExecution() {
  if (!process.argv[1]) return false;
  try {
    return import.meta.url === pathToFileURL(realpathSync(process.argv[1])).href;
  } catch {
    return import.meta.url === pathToFileURL(process.argv[1]).href;
  }
}

if (isDirectCliExecution()) {
  const args = process.argv.slice(2);
  const flag = (name) => {
    const idx = args.indexOf(name);
    return idx >= 0 ? args[idx + 1] : undefined;
  };
  const doVerify = args.includes("--verify-clean");
  const doTeardown = args.includes("--teardown");
  if (doVerify === doTeardown) {
    console.error(
      "usage: node inventory.mjs (--verify-clean | --teardown) [--account <id>] [--prefix <name>] [--wait-seconds <n>]",
    );
    process.exit(2);
  }
  const accountId = flag("--account") ?? process.env.CLOUDFLARE_ACCOUNT_ID ?? "";
  const prefix = flag("--prefix") ?? "soleur-cf-sandbox-trial";
  const waitSeconds = Number(flag("--wait-seconds") ?? "0");
  const token = process.env.CLOUDFLARE_API_TOKEN ?? "";
  if (doTeardown) {
    const summary = await teardownTrialResources({ accountId, token, prefix, waitSeconds });
    console.log(JSON.stringify({ event: "cf_trial.teardown_complete", ...summary }));
  } else {
    const summary = await verifyTrialClean({ accountId, token, prefix, waitSeconds });
    console.log(JSON.stringify({ event: "cf_trial.inventory_clean", ...summary }));
  }
}
