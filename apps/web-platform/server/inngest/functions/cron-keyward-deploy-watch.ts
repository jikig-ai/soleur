/**
 * cron-keyward-deploy-watch — hourly drift watcher for the keyward Worker
 * (ADR-341, Guard 2).
 *
 * keyward holds the git-data LUKS KEKs, and whoever can deploy its code, or
 * bind its Durable Object, can read them. It is deployed only by the
 * operator, attended. This cron checks every hour that what Cloudflare runs
 * is what `main` and apps/keyward/infra/worker.tf say:
 *   - module hash: the deployed modules (content/v2) against
 *     apps/keyward/worker/src/*.js at main HEAD, both through
 *     keywardModuleHash();
 *   - the binding set is exactly one { name KEYWARD, type
 *     durable_object_namespace, class_name KeywardDO } with no script_name or
 *     other foreign reference, and the account's KeywardDO namespace is owned
 *     by script keyward;
 *   - no other Worker script and no Pages project binds KeywardDO, its
 *     namespace, or the keyward script;
 *   - the active deployment is one version at 100% (no gradual split), and
 *     every deployment created since 65 minutes before this run's scheduled
 *     tick raises deploy_seen (see deploySince: consecutive windows overlap
 *     however late a run starts);
 *   - the keyward script's workers.dev route is on and its preview URLs are
 *     off: ORIGIN (apps/keyward/worker/src/config.js) is the dedicated
 *     account's workers.dev hostname, and every signature binds it;
 *   - the script has no custom domain at all;
 *   - the account's workers.dev subdomain is still the committed one, so a
 *     re-registration elsewhere of the name ORIGIN uses, which Better Stack
 *     would see as a green /health, pages;
 *   - invocation logs are off (request bodies are never logged).
 * No zone is read: keyward is reached on workers.dev only, a zone route on
 * another host cannot pass the ORIGIN signatures bind, and adding a zone to
 * the dedicated account needs account write, which the custody audit lists.
 *
 * Every Cloudflare read is scoped to KEYWARD_EXPECTED.account, the committed
 * dedicated account id (#13799; Guard 1), never to an env value. A watch
 * token scoped to any other account gets 403 there and lands in watch_blind.
 *
 * Each finding raises one Sentry error tagged component=keyward,
 * event=deploy_mismatch|watch_blind|deploy_seen, cause=<check>, grouped per
 * cause by its message. sentry_alert.keyward_refusal_or_watch pages on them.
 * A read that fails, returns nothing, or returns an unknown shape is
 * watch_blind, never a match (each Cloudflare read gets one retry on 429,
 * 5xx or timeout first). Every run ends with a Sentry cron check-in
 * (sentry_cron_monitor.cron_keyward_deploy_watch), so a watcher that stops
 * running is visible too. There is no cross-run state.
 *
 * Every run also logs one `keyward_watch_verdict` line with verdict=green|drift|blind,
 * trigger=<event name>, main_sha, event_id and events=[event:cause, ...]. It is
 * the positive signal a manual trigger is verified by: green means no
 * deploy_mismatch and no watch_blind (deploy_seen alone is still green). It goes
 * through this module's own pino instance at WARN (verdictLog), not the Inngest
 * ctx logger, so the carrier test can pin one structured row at level 40.
 * Vector's `[transforms.app_container_warn_filter]` drops JSON pino lines below
 * level 40 and keeps non-JSON lines such as the ctx logger's console text (see
 * server/cert-reissue-marker.ts H-T1/H-T2, server/compound-promote-marker.ts).
 * Path: pino WARN -> container stdout -> journald (CONTAINER_NAME=soleur-web-platform)
 * -> Vector app_container_journald -> app_container_warn_filter -> pii_scrub_*
 * -> sinks.betterstack -> Better Stack source soleur-inngest-vector-prd. The same
 * fields are in the MESSAGE text (pino `msg`) as k=v pairs because Better Stack
 * rows are double-encoded JSON: a substring grep matches `verdict=green` in the
 * message but never the escaped structured field. Read:
 *   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 2h --grep keyward_watch_verdict
 *
 * Credentials: KEYWARD_WATCH_CF_TOKEN only (account Workers Scripts Read and
 * Pages Read on the dedicated keyward account, no zone grant; minted by
 * apps/keyward/infra/tokens.tf) and a contents:read GitHub App installation
 * token. Neither can change keyward. The account id is not configuration:
 * no account or zone id is read from the environment.
 */
import pino from "pino";
import { inngest } from "@/server/inngest/client";
import { keywardModuleHash, type KeywardModule } from "@/server/inngest/_keyward-module-hash";
import { reportSilentFallback } from "@/server/observability";
import { type HandlerArgs, mintInstallationToken, postSentryHeartbeat, REPO_NAME, REPO_OWNER } from "./_cron-shared";

const FUNCTION_NAME = "cron-keyward-deploy-watch";
const SENTRY_MONITOR_SLUG = "cron-keyward-deploy-watch";

// Dedicated module-scope pino for the verdict line, the cert-reissue-marker.ts form: WARN so
// Vector ships it, no hook/formatter/redact, so it carries infrastructure facts only (verdict,
// event name, a commit sha, ids, event:cause pairs), never a user id or secret.
const verdictLog = pino({ base: { component: "keyward" } });

/**
 * What apps/keyward/infra/worker.tf and apps/keyward/worker/src/config.js declare
 * (CF_ACCOUNT_ID, WORKERS_SUBDOMAIN, ORIGIN = https://<hostname>). Pinned to both
 * files by the watcher's parity tests.
 */
export const KEYWARD_EXPECTED = {
  account: "ef4cdddb9aae42cb52055c99a4e8b912",
  workersSubdomain: "soleur-keyward",
  script: "keyward",
  hostname: "keyward.soleur-keyward.workers.dev",
  binding: { name: "KEYWARD", type: "durable_object_namespace", class_name: "KeywardDO" },
} as const;
const ACCOUNT = KEYWARD_EXPECTED.account;
const SCRIPT = KEYWARD_EXPECTED.script;
const DO_CLASS = KEYWARD_EXPECTED.binding.class_name;

const SRC_DIR = "apps/keyward/worker/src";
const CF_API = "https://api.cloudflare.com/client/v4";
const TOKEN_MIN_LIFETIME_MS = 5 * 60 * 1000;
const FETCH_TIMEOUT_MS = 20_000;
const RECENT_DEPLOY_MS = 65 * 60 * 1000;
const CRON_MINUTE = 23;
const CRON_EVENT = "inngest/scheduled.timer";
const HOUR_MS = 3600_000;
const MAX_PAGES = 100;
const SETTINGS_CONCURRENCY = 5;
/** Backoff before the one retry of a Cloudflare read. Mutable only so tests need not wait. */
export const CF_RETRY = { delayMs: 2_000 };

type Event = "deploy_mismatch" | "watch_blind" | "deploy_seen";
export interface Failure {
  event: Event;
  cause: string;
  detail?: string;
}

type Side<T> = ({ ok: true } & T) | { ok: false; cause: string; detail: string };

interface Expected {
  hash: string;
  names: string[];
  sha: string;
}

type Binding = Record<string, unknown>;

interface Deployed {
  hash: string;
  names: string[];
  bindings: Binding[];
  subdomainEnabled: boolean;
  previewsEnabled: boolean;
  domains: string[];
  invocationLogs: unknown;
  activeVersions: Array<{ version_id: unknown; percentage: unknown }>;
  recentDeploys: string[];
}

class Blind extends Error {
  constructor(
    readonly cause: string,
    detail: string,
  ) {
    super(detail);
  }
}

const short = (e: unknown) => (e instanceof Error ? e.message : String(e)).slice(0, 200);
const isObj = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);
const absent = (v: unknown) => v === undefined || v === null || v === "";

/**
 * Binding keys whose value can name a Durable Object namespace, a DO class, or
 * a Worker script. A plain_text/json/secret value that happens to read
 * "keyward" names nothing, so values under any other key are never matched.
 */
const REF_KEYS: ReadonlySet<string> = new Set(["namespace_id", "class_name", "script_name", "service", "dispatch_namespace", "namespace"]);

/** True when a REF_KEYS value anywhere inside `v` (nested objects included, e.g. outbound.worker.service) equals one of `needles`. */
function references(v: unknown, needles: ReadonlySet<string>): boolean {
  if (Array.isArray(v)) return v.some((x) => references(x, needles));
  if (!isObj(v)) return false;
  return Object.entries(v).some(([k, x]) => (typeof x === "string" ? REF_KEYS.has(k) && needles.has(x) : references(x, needles)));
}

/** The latest :CRON_MINUTE tick (UTC) at or before `now`. */
function floorTick(now: number): number {
  const d = new Date(now);
  d.setUTCMinutes(CRON_MINUTE, 0, 0);
  const t = d.getTime();
  return t > now ? t - HOUR_MS : t;
}

/**
 * Lower bound of the deploy_seen window. A cron run reaches back 65 minutes
 * from its SCHEDULED tick, not from when it started, so the previous run
 * (which read no earlier than its own tick, one hour before) overlaps it by
 * at least five minutes however late either starts; there is no upper bound.
 * The tick is the earlier of the scheduler event's `ts` (when Inngest emitted
 * the cron event; the SDK documents it only as "when this event occurred", so
 * it is used only when it is within the last day and not in the future) and
 * the :23 tick at or before now. Without a usable `ts` the run cannot tell a
 * late start from an on-time one, so it reaches back one extra hour: a deploy
 * may then page twice, never zero times. A manual trigger: now - 65 min.
 */
export function deploySince(event: { name?: string; ts?: unknown } | undefined, now: number): number {
  if (event?.name !== CRON_EVENT) return now - RECENT_DEPLOY_MS;
  const tick = floorTick(now);
  const ts = event.ts;
  const sane = typeof ts === "number" && Number.isFinite(ts) && ts <= now && now - ts <= 24 * HOUR_MS;
  return (sane ? Math.min(ts, tick) : tick - HOUR_MS) - RECENT_DEPLOY_MS;
}

/** `fn` over `items`, at most `limit` at a time, results in input order. The first failure stops new work and rejects. */
async function mapLimit<T, R>(items: readonly T[], limit: number, fn: (item: T) => Promise<R>): Promise<R[]> {
  const out: R[] = new Array(items.length);
  let next = 0;
  let failed = false;
  const worker = async () => {
    while (!failed && next < items.length) {
      const i = next++;
      try {
        out[i] = await fn(items[i]);
      } catch (e) {
        failed = true;
        throw e;
      }
    }
  };
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, worker));
  return out;
}

async function readExpected(token: string): Promise<Side<Expected>> {
  try {
    const { Octokit } = await import("@octokit/core");
    const octokit = new Octokit({ auth: token });
    const head = await octokit.request("GET /repos/{owner}/{repo}/commits/{ref}", { owner: REPO_OWNER, repo: REPO_NAME, ref: "main" });
    const sha = (head.data as { sha: string }).sha;
    const dir = await octokit.request("GET /repos/{owner}/{repo}/contents/{path}", { owner: REPO_OWNER, repo: REPO_NAME, path: SRC_DIR, ref: sha });
    const entries = Array.isArray(dir.data) ? (dir.data as Array<{ type: string; name: string; path: string }>) : [];
    // Same selection as apps/keyward/infra/worker.tf: fileset(src, "*.js").
    const files = entries.filter((e) => e.type === "file" && e.name.endsWith(".js"));
    if (files.length === 0) return { ok: false, cause: "main_empty", detail: `${SRC_DIR} at ${sha.slice(0, 10)} has no .js files` };
    const modules: KeywardModule[] = [];
    for (const f of files) {
      const r = await octokit.request("GET /repos/{owner}/{repo}/contents/{path}", { owner: REPO_OWNER, repo: REPO_NAME, path: f.path, ref: sha });
      const d = r.data as { encoding?: string; content?: string };
      if (d.encoding !== "base64" || typeof d.content !== "string") throw new Error(`${f.name}: no base64 content`);
      modules.push({ name: f.name, bytes: new Uint8Array(Buffer.from(d.content, "base64")) });
    }
    return { ok: true, hash: keywardModuleHash(modules), names: modules.map((m) => m.name).sort(), sha };
  } catch (e) {
    return { ok: false, cause: "github", detail: short(e) };
  }
}

/** One GET, retried once after CF_RETRY.delayMs on 429, 5xx, or a network error/timeout. A second failure, or any other non-2xx, is blind. */
async function cf(path: string, token: string, cause: string): Promise<Response> {
  let last = "";
  for (let attempt = 1; attempt <= 2; attempt++) {
    if (attempt > 1) await new Promise((r) => setTimeout(r, CF_RETRY.delayMs));
    let res: Response;
    try {
      res = await fetch(`${CF_API}${path}`, { headers: { authorization: `Bearer ${token}` }, signal: AbortSignal.timeout(FETCH_TIMEOUT_MS) });
    } catch (e) {
      last = short(e);
      continue;
    }
    if (res.ok) return res;
    last = `HTTP ${res.status}`;
    await res.body?.cancel().catch(() => {});
    if (res.status !== 429 && res.status < 500) break;
  }
  throw new Blind(cause, last);
}

async function cfEnvelope(path: string, token: string, cause: string): Promise<{ result: unknown; result_info?: unknown }> {
  const j = (await (await cf(path, token, cause)).json().catch(() => null)) as { success?: boolean; result?: unknown; result_info?: unknown } | null;
  if (!j?.success || j.result === undefined || j.result === null) throw new Blind(cause, "unexpected response shape");
  return { result: j.result, result_info: j.result_info };
}

async function cfObject(path: string, token: string, cause: string): Promise<Record<string, unknown>> {
  const { result } = await cfEnvelope(path, token, cause);
  if (!isObj(result)) throw new Blind(cause, "result is not an object");
  return result;
}

async function cfList(path: string, token: string, cause: string): Promise<Record<string, unknown>[]> {
  const { result } = await cfEnvelope(path, token, cause);
  if (!Array.isArray(result) || !result.every(isObj)) throw new Blind(cause, "result is not a list of objects");
  return result;
}

/** Every page of a paginated list. A missing page or an endless list is blind. */
async function cfPaged(path: string, perPage: number, token: string, cause: string): Promise<Record<string, unknown>[]> {
  const out: Record<string, unknown>[] = [];
  for (let page = 1; page <= MAX_PAGES; page++) {
    const sep = path.includes("?") ? "&" : "?";
    const { result, result_info } = await cfEnvelope(`${path}${sep}page=${page}&per_page=${perPage}`, token, cause);
    if (!Array.isArray(result) || !result.every(isObj)) throw new Blind(cause, "result is not a list of objects");
    out.push(...result);
    const totalPages = isObj(result_info) && typeof result_info.total_pages === "number" ? result_info.total_pages : undefined;
    if (totalPages !== undefined ? page >= totalPages : result.length < perPage) return out;
  }
  throw new Blind(cause, `more than ${MAX_PAGES} pages`);
}

async function readDeployed(token: string, since: number): Promise<Side<Deployed>> {
  const base = `/accounts/${ACCOUNT}/workers`;
  try {
    const content = await cf(`${base}/scripts/${SCRIPT}/content/v2`, token, "cf_content");
    let form: FormData;
    try {
      form = await content.formData();
    } catch {
      throw new Blind("cf_content", `not multipart (${content.headers.get("content-type") ?? "no content-type"})`);
    }
    const modules: KeywardModule[] = [];
    for (const [field, value] of form.entries()) {
      if (typeof value === "string") {
        modules.push({ name: field, bytes: new TextEncoder().encode(value) });
      } else {
        modules.push({ name: value.name || field, bytes: new Uint8Array(await value.arrayBuffer()) });
      }
    }
    if (modules.length === 0) throw new Blind("deployed_empty", "content/v2 returned zero modules");
    const settings = await cfObject(`${base}/scripts/${SCRIPT}/settings`, token, "cf_settings");
    if (!Array.isArray(settings.bindings) || !settings.bindings.every(isObj)) throw new Blind("cf_settings", "bindings is not a list");
    const obs = isObj(settings.observability) ? settings.observability : undefined;
    const sub = await cfObject(`${base}/scripts/${SCRIPT}/subdomain`, token, "cf_subdomain");
    const domains = await cfList(`${base}/domains?service=${SCRIPT}`, token, "cf_domains");
    const dep = await cfObject(`${base}/scripts/${SCRIPT}/deployments`, token, "cf_deployments");
    const deployments = dep.deployments;
    if (!Array.isArray(deployments) || deployments.length === 0 || !deployments.every(isObj)) {
      throw new Blind("cf_deployments", "no deployments list");
    }
    // Cloudflare: "The first deployment in the list is the latest deployment actively serving traffic."
    const active = deployments[0].versions;
    if (!Array.isArray(active) || !active.every(isObj)) throw new Blind("cf_deployments", "active deployment has no versions list");
    const recentDeploys: string[] = [];
    for (const d of deployments) {
      const t = typeof d.created_on === "string" ? Date.parse(d.created_on) : NaN;
      if (Number.isNaN(t)) throw new Blind("cf_deployments", "deployment without created_on");
      if (t >= since) {
        const by = typeof d.author_email === "string" ? d.author_email : "?";
        recentDeploys.push(`${String(d.id)} at ${d.created_on} by ${by} via ${String(d.source)}`);
      }
    }
    return {
      ok: true,
      hash: keywardModuleHash(modules),
      names: modules.map((m) => m.name).sort(),
      bindings: settings.bindings,
      // ORIGIN needs the route on: only an explicit true counts as on, so a missing or
      // non-boolean field is a mismatch. Previews: anything but an explicit false is exposed.
      subdomainEnabled: sub.enabled === true,
      previewsEnabled: sub.previews_enabled !== false,
      domains: domains.map((d) => String(d.hostname)).sort(),
      invocationLogs: isObj(obs?.logs) ? obs.logs.invocation_logs : undefined,
      activeVersions: active.map((v) => ({ version_id: v.version_id, percentage: v.percentage })),
      recentDeploys,
    };
  } catch (e) {
    if (e instanceof Blind) return { ok: false, cause: e.cause, detail: e.message };
    return { ok: false, cause: "cf", detail: short(e) };
  }
}

/**
 * Account-wide reads: who owns the KeywardDO namespace, and whether any other
 * Worker script or Pages project binds it, its namespace, or keyward itself.
 */
async function readAccount(token: string): Promise<Failure[]> {
  const out: Failure[] = [];
  try {
    const namespaces = await cfPaged(`/accounts/${ACCOUNT}/workers/durable_objects/namespaces`, 1000, token, "cf_namespaces");
    const ours = namespaces.filter((n) => n.class === DO_CLASS || n.script === SCRIPT);
    const owned = ours.length === 1 && ours[0].class === DO_CLASS && ours[0].script === SCRIPT && typeof ours[0].id === "string";
    if (!owned) {
      out.push({
        event: "deploy_mismatch",
        cause: "namespace_owner",
        detail: ours.map((n) => `${String(n.class)}@${String(n.script)}`).join(",") || "no KeywardDO namespace",
      });
    }
    const needles = new Set<string>([SCRIPT, DO_CLASS, ...ours.map((n) => n.id).filter((id): id is string => typeof id === "string")]);

    const scripts = await cfList(`/accounts/${ACCOUNT}/workers/scripts`, token, "cf_scripts");
    const names = scripts.map((s) => s.id);
    if (!names.every((n) => typeof n === "string" && n !== "")) throw new Blind("cf_scripts", "script without id");
    // Anti-vacuity: a script list without keyward is not keyward's account (or not all of it).
    if (!names.includes(SCRIPT)) throw new Blind("cf_scripts", "keyward is not in the script list");
    const others = (names as string[]).filter((n) => n !== SCRIPT);
    const settings = await mapLimit(others, SETTINGS_CONCURRENCY, async (name) => {
      const s = await cfObject(`/accounts/${ACCOUNT}/workers/scripts/${encodeURIComponent(name)}/settings`, token, "cf_script_settings");
      if (!Array.isArray(s.bindings)) throw new Blind("cf_script_settings", `${name}: bindings is not a list`);
      return { name, bindings: s.bindings as unknown[] };
    });
    for (const { name, bindings } of settings) {
      for (const b of bindings) {
        if (references(b, needles)) {
          out.push({ event: "deploy_mismatch", cause: "foreign_binding", detail: `worker ${name}: ${String(isObj(b) ? b.name : b)}` });
        }
      }
    }

    const projects = await cfPaged(`/accounts/${ACCOUNT}/pages/projects`, 10, token, "cf_pages");
    for (const p of projects) {
      const configs = p.deployment_configs;
      if (!isObj(configs)) throw new Blind("cf_pages", `${String(p.name)}: no deployment_configs`);
      for (const env of ["production", "preview"] as const) {
        const c = configs[env];
        if (c === undefined || c === null) continue;
        if (!isObj(c)) throw new Blind("cf_pages", `${String(p.name)}: ${env} config is not an object`);
        for (const kind of ["durable_object_namespaces", "services"] as const) {
          const m = c[kind];
          if (m === undefined || m === null) continue;
          if (!isObj(m)) throw new Blind("cf_pages", `${String(p.name)}: ${env}.${kind} is not a map`);
          for (const [binding, v] of Object.entries(m)) {
            if (references(v, needles)) {
              out.push({ event: "deploy_mismatch", cause: "foreign_binding", detail: `pages ${String(p.name)} ${env}: ${binding}` });
            }
          }
        }
      }
    }
  } catch (e) {
    out.push(e instanceof Blind ? { event: "watch_blind", cause: e.cause, detail: e.message } : { event: "watch_blind", cause: "cf", detail: short(e) });
  }
  return out;
}

/**
 * The account's workers.dev subdomain must still be the one ORIGIN names
 * (GET /accounts/{id}/workers/subdomain; cause=account_subdomain, an unreadable
 * answer is watch_blind cause=cf_account_subdomain). Plan F3: the Phase 0
 * rehearsal measured 200 on this read with the Workers-Scripts-Read-only token,
 * so the check is unconditional.
 */
async function readAccountSubdomain(token: string): Promise<Failure[]> {
  try {
    const r = await cfObject(`/accounts/${ACCOUNT}/workers/subdomain`, token, "cf_account_subdomain");
    if (typeof r.subdomain !== "string") throw new Blind("cf_account_subdomain", "result.subdomain is not a string");
    if (r.subdomain !== KEYWARD_EXPECTED.workersSubdomain) {
      return [{ event: "deploy_mismatch", cause: "account_subdomain", detail: `${r.subdomain} != ${KEYWARD_EXPECTED.workersSubdomain}` }];
    }
    return [];
  } catch (e) {
    return [e instanceof Blind ? { event: "watch_blind", cause: e.cause, detail: e.message } : { event: "watch_blind", cause: "cf", detail: short(e) }];
  }
}

/** The one binding keyward may have: exactly KEYWARD -> KeywardDO in its own script, nothing foreign. */
function bindingIsExpected(b: Binding): boolean {
  const { name, type, class_name } = KEYWARD_EXPECTED.binding;
  if (b.name !== name || b.type !== type || b.class_name !== class_name) return false;
  // namespace_id is Cloudflare's own echo of the bound namespace; every other key (script_name,
  // environment, dispatch_namespace, ...) would point the binding somewhere else.
  return Object.entries(b).every(([k, v]) => ["name", "type", "class_name", "namespace_id"].includes(k) || absent(v));
}

export function compare(expected: Side<Expected>, deployed: Side<Deployed>): Failure[] {
  const out: Failure[] = [];
  if (!expected.ok) out.push({ event: "watch_blind", cause: expected.cause, detail: expected.detail });
  if (!deployed.ok) out.push({ event: "watch_blind", cause: deployed.cause, detail: deployed.detail });
  if (deployed.ok) {
    if (deployed.bindings.length !== 1 || !bindingIsExpected(deployed.bindings[0])) {
      out.push({ event: "deploy_mismatch", cause: "bindings", detail: JSON.stringify(deployed.bindings).slice(0, 500) });
    }
    if (!deployed.subdomainEnabled || deployed.previewsEnabled) {
      out.push({ event: "deploy_mismatch", cause: "workers_dev", detail: `enabled=${deployed.subdomainEnabled} previews=${deployed.previewsEnabled}` });
    }
    // ORIGIN is the workers.dev hostname: keyward has no custom domain, so any entry is drift.
    if (deployed.domains.length !== 0) out.push({ event: "deploy_mismatch", cause: "domains", detail: deployed.domains.join(",") });
    if (deployed.invocationLogs !== false) out.push({ event: "deploy_mismatch", cause: "invocation_logs", detail: String(deployed.invocationLogs) });
    if (deployed.activeVersions.length !== 1 || deployed.activeVersions[0].percentage !== 100) {
      out.push({ event: "deploy_mismatch", cause: "version_split", detail: JSON.stringify(deployed.activeVersions).slice(0, 500) });
    }
    // Every deploy pages, attended or not: a deploy that reads a KEK and is redeployed back to main within the
    // hour would otherwise leave no mismatch for the next run to see.
    if (deployed.recentDeploys.length > 0) out.push({ event: "deploy_seen", cause: "recent_deploy", detail: deployed.recentDeploys.join("; ") });
  }
  if (expected.ok && deployed.ok && expected.hash !== deployed.hash) {
    out.push({
      event: "deploy_mismatch",
      cause: "module_hash",
      detail: `main ${expected.sha.slice(0, 10)} [${expected.names.join(",")}] != deployed [${deployed.names.join(",")}]`,
    });
  }
  return out;
}

async function watch({ event, step }: Pick<HandlerArgs, "event" | "step">): Promise<{ failures: Failure[]; mainSha?: string }> {
  const cfToken = process.env.KEYWARD_WATCH_CF_TOKEN ?? "";
  if (!cfToken) return { failures: [{ event: "watch_blind", cause: "config", detail: "KEYWARD_WATCH_CF_TOKEN missing" }] };
  // A mint that throws is a blind read like any other, tagged component=keyward so it pages.
  const gh = await step.run("mint-installation-token", async (): Promise<Side<{ token: string }>> => {
    try {
      return { ok: true, token: await mintInstallationToken({ tokenMinLifetimeMs: TOKEN_MIN_LIFETIME_MS, permissions: { contents: "read" }, repositories: [REPO_NAME] }) };
    } catch (e) {
      return { ok: false, cause: "github_mint", detail: short(e) };
    }
  });
  const expected: Side<Expected> = gh.ok ? await step.run("read-main", async () => readExpected(gh.token)) : gh;
  const deployed = await step.run("read-deployed", async () => readDeployed(cfToken, deploySince(event, Date.now())));
  const accountFindings = await step.run("read-account", async () => readAccount(cfToken));
  const subdomainFindings = await step.run("read-account-subdomain", async () => readAccountSubdomain(cfToken));
  return {
    failures: [...compare(expected, deployed), ...accountFindings, ...subdomainFindings],
    mainSha: expected.ok ? expected.sha.slice(0, 10) : undefined,
  };
}

export type Verdict = "green" | "drift" | "blind";

/** drift when anything mismatched (a seen mismatch outranks a blind read), else blind, else green; deploy_seen alone is green. */
export function verdictOf(failures: readonly Failure[]): Verdict {
  if (failures.some((f) => f.event === "deploy_mismatch")) return "drift";
  if (failures.some((f) => f.event === "watch_blind")) return "blind";
  return "green";
}

/** The Inngest event id (set on every sent and scheduled event), else the run id, else "unknown": what ties a manual trigger to its verdict line. */
export function eventIdOf(event: HandlerArgs["event"], runId: string | undefined): string {
  const id = (event as { id?: unknown } | undefined)?.id;
  if (typeof id === "string" && id) return id;
  return runId || "unknown";
}

export async function cronKeywardDeployWatchHandler({ event, step, logger, runId }: HandlerArgs): Promise<{ ok: boolean; failures: Failure[] }> {
  const { failures, mainSha } = await watch({ event, step });

  // Inside a step so a replay does not raise twice.
  await step.run("report", async () => {
    for (const f of failures) {
      reportSilentFallback(null, {
        feature: FUNCTION_NAME,
        op: f.event,
        message: `keyward ${f.event}: ${f.cause}`,
        tags: { component: "keyward", event: f.event, cause: f.cause },
        extra: { detail: f.detail ?? "" },
      });
    }
    // Always one line, green included: the agent-readable verdict for a manual trigger (no SSH, no Inngest UI).
    // The message repeats the fields as k=v text: Better Stack rows are double-encoded, so only plain
    // message text survives a substring grep (`--grep 'verdict=green'`).
    const line = {
      fn: FUNCTION_NAME,
      verdict: verdictOf(failures),
      trigger: event?.name ?? "unknown",
      main_sha: mainSha ?? null,
      event_id: eventIdOf(event, runId),
      events: failures.map((f) => `${f.event}:${f.cause}`),
    };
    // Module pino at WARN, never the ctx logger (see the header): fail-open, a log failure must not red the cron.
    try {
      verdictLog.warn(
        line,
        `keyward_watch_verdict verdict=${line.verdict} trigger=${line.trigger} main_sha=${line.main_sha ?? "none"} event_id=${line.event_id} events=${line.events.join(",") || "none"}`,
      );
    } catch {
      // fail-open, as emitCertReissueMarker.
    }
  });

  // Liveness: the check-in is ok when the watcher could see everything. A blind read
  // checks in as error; drift and deploys page through keyward_refusal_or_watch.
  const sighted = !failures.some((f) => f.event === "watch_blind");
  await step.run("sentry-heartbeat", async () => {
    await postSentryHeartbeat({ ok: sighted, sentryMonitorSlug: SENTRY_MONITOR_SLUG, cronName: FUNCTION_NAME, logger });
  });

  return { ok: failures.every((f) => f.event === "deploy_seen"), failures };
}

export const cronKeywardDeployWatch = inngest.createFunction(
  {
    id: FUNCTION_NAME,
    concurrency: [
      { scope: "fn", limit: 1 },
      { scope: "account", key: '"cron-platform"', limit: 1 },
    ],
    retries: 1,
    triggers: [{ cron: `${CRON_MINUTE} * * * *` }, { event: "cron/keyward-deploy-watch.manual-trigger" }],
  },
  cronKeywardDeployWatchHandler as unknown as Parameters<typeof inngest.createFunction>[1],
);
