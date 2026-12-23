// Cloudflare Containers Inventory v2 orphan verifier for #9859 Arm D.
// Lifted and adapted from soleur-ai/cloudflare-soleur/src/preview-inventory.js:
// - Paginates /containers/applications and /instances-v2 with cycle detection.
// - Fail-closed: unknown/missing instance states count as active (never assume stopped).
// - Scoped strictly to the trial worker prefix (never deletes or touches other apps).

import { pathToFileURL } from "node:url";

const ACCOUNT_RE = /^[a-f0-9]{32}$/;
const APP_ID_RE = /^(?:[a-f0-9]{32}|[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})$/;
const INSTANCE_ID_RE = /^[a-f0-9]{64}$/;
const INACTIVE_STATES = new Set(["stopped", "failed", "inactive"]);

async function listPaginated(accountId, token, path, fetchImpl = fetch) {
  if (!ACCOUNT_RE.test(accountId) || !token) {
    throw new Error("inventory_config");
  }
  const url = new URL(`https://api.cloudflare.com/client/v4/accounts/${accountId}/containers/applications${path}`);
  const rows = [];
  const seenPages = new Set();

  for (;;) {
    const response = await fetchImpl(url.href, {
      headers: { Authorization: `Bearer ${token}` },
      redirect: "manual",
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) throw new Error("inventory_read");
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
}

export async function listTrialApplications({ accountId, token, prefix = "soleur-cf-sandbox-trial" }, fetchImpl = fetch) {
  if (!/^soleur-cf-sandbox-trial(?:-[a-z0-9]{1,12})?$/.test(prefix)) {
    throw new Error("inventory_prefix");
  }
  const apps = await listPaginated(accountId, token, "", fetchImpl);
  return apps
    .filter((app) => typeof app?.name === "string" && app.name.startsWith(prefix))
    .map((app) => {
      if (!APP_ID_RE.test(app.id)) throw new Error("inventory_application");
      return { id: app.id, name: app.name };
    });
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

export async function verifyTrialClean(opts, fetchImpl = fetch) {
  const result = await listActiveTrialInstances(opts, fetchImpl);
  if (result.active.length > 0) {
    const err = new Error(`cleanup_incomplete: ${result.active.length} active trial instance(s) remaining`);
    err.active = result.active;
    throw err;
  }
  return { clean: true, applicationsChecked: result.applications.length, activeCount: 0 };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const args = process.argv.slice(2);
  const flag = (name) => {
    const idx = args.indexOf(name);
    return idx >= 0 ? args[idx + 1] : undefined;
  };
  if (args.includes("--verify-clean")) {
    const accountId = flag("--account") ?? process.env.CLOUDFLARE_ACCOUNT_ID ?? "";
    const prefix = flag("--prefix") ?? "soleur-cf-sandbox-trial";
    const token = process.env.CLOUDFLARE_API_TOKEN ?? "";
    const summary = await verifyTrialClean({ accountId, token, prefix });
    console.log(JSON.stringify({ event: "cf_trial.inventory_clean", ...summary }));
  }
}
