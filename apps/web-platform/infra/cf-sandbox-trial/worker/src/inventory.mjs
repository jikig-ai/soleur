// Cloudflare Containers Inventory v2 orphan verifier and direct REST teardown for #9859 Arm D.
// Lifted and adapted from soleur-ai/cloudflare-soleur/src/preview-inventory.js:
// - Paginates /containers/applications and /instances-v2 with cycle detection and page cap.
// - Fail-closed: unknown/missing instance states count as active (never assume stopped).
// - Direct REST teardown deletes Worker (?force=true) + trial Container applications without
//   touching /storage/kv/namespaces (least-privilege no-KV token), then verifies clean state.
// - Scoped strictly to the trial worker prefix (exact match or hyphen-delimited suffix).

import { realpathSync } from "node:fs";
import { pathToFileURL } from "node:url";
import { parseArgs } from "node:util";

const ACCOUNT_RE = /^[a-f0-9]{32}$/;
const APP_ID_RE = /^(?:[a-f0-9]{32}|[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})$/;
const INSTANCE_ID_RE = /^[a-f0-9]{64}$/;
const PREFIX_RE = /^soleur-cf-sandbox-trial(?:-[a-z0-9]{1,12})?$/;
const INACTIVE_STATES = new Set(["stopped", "failed", "inactive"]);
const TRANSIENT_STOP_STATES = new Set(["stopping"]);
const MAX_PAGES = 100;
const MAX_WORKER_DELETE_ATTEMPTS = 3;

function assertFiniteWaitSeconds(waitSeconds) {
  if (typeof waitSeconds !== "number" || !Number.isFinite(waitSeconds) || waitSeconds < 0) {
    throw new Error("inventory_wait_seconds");
  }
  return waitSeconds;
}

async function listPaginated(accountId, token, path, fetchImpl = fetch, { allowNotFound = false } = {}) {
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
    if (allowNotFound && response.status === 404) {
      await response.body?.cancel?.().catch(() => {});
      return null;
    }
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
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      throw new Error(errorCode);
    }
    if ("success" in parsed && parsed.success !== true) {
      throw new Error(errorCode);
    }
  }
  return { deleted: true, alreadyAbsent: false, status: response.status };
}

function isRetryableDeleteStatus(status, { includeConflict = false } = {}) {
  return (
    (includeConflict && status === 409) ||
    status === 429 ||
    (typeof status === "number" && status >= 500 && status < 600)
  );
}

export async function listActiveTrialInstances({ accountId, token, prefix = "soleur-cf-sandbox-trial" }, fetchImpl = fetch) {
  const apps = await listTrialApplications({ accountId, token, prefix }, fetchImpl);
  const active = [];
  const presentApps = [];
  for (const app of apps) {
    const rows = await listPaginated(accountId, token, `/${app.id}/instances-v2`, fetchImpl, { allowNotFound: true });
    // Application finished deleting asynchronously between listTrialApplications and instances-v2.
    if (rows === null) continue;
    presentApps.push(app);
    for (const row of rows) {
      if (row?.application_id !== app.id || !INSTANCE_ID_RE.test(row?.id)) {
        throw new Error("inventory_instance");
      }
      if (!INACTIVE_STATES.has(row.status?.state)) {
        active.push({ applicationId: app.id, instanceId: row.id, state: row.status?.state ?? "unknown" });
      }
    }
  }
  return { applications: presentApps, active };
}

export async function verifyTrialClean(
  {
    accountId,
    token,
    prefix = "soleur-cf-sandbox-trial",
    waitSeconds = 0,
    pollIntervalMs = 5_000,
    requireZeroApplications = false,
  } = {},
  fetchImpl = fetch,
  sleepImpl = (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
) {
  const boundedWait = assertFiniteWaitSeconds(waitSeconds);
  const deadline = Date.now() + boundedWait * 1000;
  for (;;) {
    const result = await listActiveTrialInstances({ accountId, token, prefix }, fetchImpl);
    const appsDone = !requireZeroApplications || result.applications.length === 0;
    if (result.active.length === 0 && appsDone) {
      return { clean: true, applicationsChecked: result.applications.length, activeCount: 0 };
    }
    const canRetry =
      result.active.length === 0
        ? requireZeroApplications
        : result.active.every((inst) => TRANSIENT_STOP_STATES.has(inst.state));
    if (!canRetry || Date.now() >= deadline) {
      const reason =
        result.active.length > 0
          ? `${result.active.length} active trial instance(s) remaining`
          : `${result.applications.length} trial container application(s) still present`;
      const err = new Error(`cleanup_incomplete: ${reason}`);
      err.active = result.active;
      err.applications = result.applications;
      throw err;
    }
    await sleepImpl(Math.min(pollIntervalMs, Math.max(1, deadline - Date.now())));
  }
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
  const boundedWait = assertFiniteWaitSeconds(waitSeconds);
  const deadline = Date.now() + boundedWait * 1000;

  // Step 1: Delete the Worker script directly (?force=true) to detach DO bindings without
  // probing /storage/kv/namespaces (least-privilege no-KV trial token).
  const workerUrl = `https://api.cloudflare.com/client/v4/accounts/${accountId}/workers/scripts/${encodeURIComponent(prefix)}?force=true`;
  let workerRes;
  for (let attempt = 1; attempt <= MAX_WORKER_DELETE_ATTEMPTS; attempt++) {
    try {
      workerRes = await deleteCloudflareResource(workerUrl, token, "teardown_worker_delete", fetchImpl);
      break;
    } catch (err) {
      if (!isRetryableDeleteStatus(err?.status) || attempt === MAX_WORKER_DELETE_ATTEMPTS) throw err;
      await sleepImpl(Math.min(retryDelayMs * attempt, Math.max(1, deadline - Date.now())));
    }
  }

  // Step 2: Delete matching trial Container applications so orphaned DO-managed apps cannot
  // outlive the deleted Worker or collide with subsequent fresh deploys. Bound 409/429/5xx
  // retries by the shared waitSeconds deadline so DO detach / instance drain completes cleanly.
  const apps = await listTrialApplications({ accountId, token, prefix }, fetchImpl);
  let deletedApplications = 0;
  for (const app of apps) {
    const appUrl = `https://api.cloudflare.com/client/v4/accounts/${accountId}/containers/applications/${app.id}`;
    for (let attempt = 1; ; attempt++) {
      try {
        const res = await deleteCloudflareResource(appUrl, token, "teardown_application_delete", fetchImpl);
        if (res.deleted) deletedApplications++;
        break;
      } catch (err) {
        const retryable = isRetryableDeleteStatus(err?.status, { includeConflict: true });
        const remainingMs = deadline - Date.now();
        if (!retryable || remainingMs <= 0) throw err;
        await sleepImpl(Math.min(retryDelayMs * Math.min(attempt, 5), Math.max(1, remainingMs)));
      }
    }
  }

  // Step 3: Verify zero active container instances AND zero trial Container applications remain
  // within the remaining waitSeconds budget (fail-closed).
  const remainingWaitSeconds = Math.max(0, (deadline - Date.now()) / 1000);
  const clean = await verifyTrialClean(
    {
      accountId,
      token,
      prefix,
      waitSeconds: remainingWaitSeconds,
      pollIntervalMs,
      requireZeroApplications: true,
    },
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

export function parseCliArgs(argv, env = process.env) {
  let values;
  let positionals;
  try {
    ({ values, positionals } = parseArgs({
      args: argv,
      strict: true,
      allowPositionals: false,
      options: {
        "verify-clean": { type: "boolean", default: false },
        teardown: { type: "boolean", default: false },
        account: { type: "string" },
        prefix: { type: "string" },
        "wait-seconds": { type: "string" },
      },
    }));
  } catch (err) {
    throw new Error(`cli_args: ${err.message}`);
  }
  if (positionals.length > 0) {
    throw new Error("cli_args: unexpected positional arguments");
  }
  if (values["verify-clean"] === values.teardown) {
    throw new Error("cli_args: specify exactly one of --verify-clean or --teardown");
  }
  const mode = values.teardown ? "teardown" : "verify-clean";
  const accountId = values.account ?? env.CLOUDFLARE_ACCOUNT_ID ?? "";
  const prefix = values.prefix ?? "soleur-cf-sandbox-trial";
  const rawWait = values["wait-seconds"];
  const waitSeconds = rawWait === undefined ? (mode === "teardown" ? 60 : 0) : Number(rawWait);
  if (rawWait !== undefined && (rawWait.trim() === "" || !Number.isFinite(waitSeconds) || waitSeconds < 0)) {
    throw new Error("cli_args: --wait-seconds must be a finite non-negative number");
  }
  return {
    mode,
    accountId,
    prefix,
    waitSeconds,
    token: env.CLOUDFLARE_API_TOKEN ?? "",
  };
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
  let opts;
  try {
    opts = parseCliArgs(process.argv.slice(2), process.env);
  } catch (err) {
    console.error(err.message);
    console.error(
      "usage: node inventory.mjs (--verify-clean | --teardown) [--account <id>] [--prefix <name>] [--wait-seconds <n>]",
    );
    process.exit(2);
  }
  if (opts.mode === "teardown") {
    const summary = await teardownTrialResources(opts);
    console.log(JSON.stringify({ event: "cf_trial.teardown_complete", ...summary }));
  } else {
    const summary = await verifyTrialClean(opts);
    console.log(JSON.stringify({ event: "cf_trial.inventory_clean", ...summary }));
  }
}
