/**
 * cron-keyward-deploy-watch — hourly drift watcher for the keyward Worker
 * (ADR-341, Guard 2).
 *
 * keyward holds the git-data LUKS KEKs, and whoever can deploy its code can
 * read them. It is deployed only by the operator, attended. This cron checks
 * every hour that what Cloudflare runs is what `main` says:
 *   - module hash: the deployed modules (content/v2) against
 *     apps/keyward/worker/src/*.js at main HEAD, through one shared
 *     keywardModuleHash();
 *   - the binding set is exactly { KEYWARD: durable_object_namespace };
 *   - workers.dev and preview URLs are off;
 *   - the only custom domain is keyward.soleur.ai;
 *   - invocation logs are off (request bodies are never logged).
 *
 * Each failure raises one Sentry error tagged component=keyward,
 * event=deploy_mismatch|watch_blind, cause=<check>, grouped per cause by its
 * message. sentry_alert.keyward_refusal_or_watch pages on them. A read that
 * fails or returns nothing is watch_blind, never a match. There is no
 * cross-run state: between a merge that changes keyward and the attended
 * apply, the expected module_hash mismatch stays one open issue.
 *
 * Credentials: KEYWARD_WATCH_CF_TOKEN (Workers Scripts Read, minted by
 * apps/keyward/infra) and a contents:read GitHub App installation token.
 * Neither can change keyward. Zone-level Workers routes are not read: the
 * read token is account-scoped, and a route would run the same hashed code.
 */
import { inngest } from "@/server/inngest/client";
import { keywardModuleHash, type KeywardModule } from "@/server/inngest/_keyward-module-hash";
import { reportSilentFallback } from "@/server/observability";
import { type HandlerArgs, mintInstallationToken, REPO_NAME, REPO_OWNER } from "./_cron-shared";

const FUNCTION_NAME = "cron-keyward-deploy-watch";
const SCRIPT = "keyward";
const HOSTNAME = "keyward.soleur.ai";
const SRC_DIR = "apps/keyward/worker/src";
const CF_API = "https://api.cloudflare.com/client/v4";
const TOKEN_MIN_LIFETIME_MS = 5 * 60 * 1000;
const FETCH_TIMEOUT_MS = 20_000;

type Event = "deploy_mismatch" | "watch_blind";
interface Failure {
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

interface Deployed {
  hash: string;
  names: string[];
  bindings: string[];
  subdomainEnabled: boolean;
  previewsEnabled: boolean;
  domains: string[];
  invocationLogs: unknown;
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

async function cf(path: string, token: string, cause: string): Promise<Response> {
  let res: Response;
  try {
    res = await fetch(`${CF_API}${path}`, { headers: { authorization: `Bearer ${token}` }, signal: AbortSignal.timeout(FETCH_TIMEOUT_MS) });
  } catch (e) {
    throw new Blind(cause, short(e));
  }
  if (!res.ok) throw new Blind(cause, `HTTP ${res.status}`);
  return res;
}

async function cfResult<T>(path: string, token: string, cause: string): Promise<T> {
  const j = (await (await cf(path, token, cause)).json().catch(() => null)) as { success?: boolean; result?: T } | null;
  if (!j?.success || j.result === undefined || j.result === null) throw new Blind(cause, "unexpected response shape");
  return j.result;
}

async function readDeployed(token: string, account: string): Promise<Side<Deployed>> {
  const base = `/accounts/${account}/workers`;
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
    const settings = await cfResult<{ bindings?: Array<{ type?: string; name?: string }>; observability?: { logs?: { invocation_logs?: unknown } } }>(
      `${base}/scripts/${SCRIPT}/settings`,
      token,
      "cf_settings",
    );
    const sub = await cfResult<{ enabled?: unknown; previews_enabled?: unknown }>(`${base}/scripts/${SCRIPT}/subdomain`, token, "cf_subdomain");
    const domains = await cfResult<Array<{ hostname?: string }>>(`${base}/domains?service=${SCRIPT}`, token, "cf_domains");
    return {
      ok: true,
      hash: keywardModuleHash(modules),
      names: modules.map((m) => m.name).sort(),
      bindings: (settings.bindings ?? []).map((b) => `${b.name}:${b.type}`).sort(),
      // Anything other than an explicit false counts as exposed.
      subdomainEnabled: sub.enabled !== false,
      previewsEnabled: sub.previews_enabled !== false,
      domains: (Array.isArray(domains) ? domains : []).map((d) => String(d.hostname)).sort(),
      invocationLogs: settings.observability?.logs?.invocation_logs,
    };
  } catch (e) {
    if (e instanceof Blind) return { ok: false, cause: e.cause, detail: e.message };
    return { ok: false, cause: "cf", detail: short(e) };
  }
}

export function compare(expected: Side<Expected>, deployed: Side<Deployed>): Failure[] {
  const out: Failure[] = [];
  if (!expected.ok) out.push({ event: "watch_blind", cause: expected.cause, detail: expected.detail });
  if (!deployed.ok) out.push({ event: "watch_blind", cause: deployed.cause, detail: deployed.detail });
  if (deployed.ok) {
    if (deployed.bindings.join(",") !== "KEYWARD:durable_object_namespace") {
      out.push({ event: "deploy_mismatch", cause: "bindings", detail: deployed.bindings.join(",") });
    }
    if (deployed.subdomainEnabled || deployed.previewsEnabled) {
      out.push({ event: "deploy_mismatch", cause: "workers_dev", detail: `enabled=${deployed.subdomainEnabled} previews=${deployed.previewsEnabled}` });
    }
    if (deployed.domains.join(",") !== HOSTNAME) out.push({ event: "deploy_mismatch", cause: "domains", detail: deployed.domains.join(",") });
    if (deployed.invocationLogs !== false) out.push({ event: "deploy_mismatch", cause: "invocation_logs", detail: String(deployed.invocationLogs) });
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

export async function cronKeywardDeployWatchHandler({ step, logger }: HandlerArgs): Promise<{ ok: boolean; failures: Failure[] }> {
  const cfToken = process.env.KEYWARD_WATCH_CF_TOKEN ?? "";
  const account = process.env.KEYWARD_WATCH_CF_ACCOUNT_ID ?? "";
  let failures: Failure[];

  if (!cfToken || !/^[0-9a-f]{32}$/.test(account)) {
    failures = [{ event: "watch_blind", cause: "config", detail: "KEYWARD_WATCH_CF_TOKEN or KEYWARD_WATCH_CF_ACCOUNT_ID missing" }];
  } else {
    const ghToken = await step.run("mint-installation-token", async () =>
      mintInstallationToken({ tokenMinLifetimeMs: TOKEN_MIN_LIFETIME_MS, permissions: { contents: "read" }, repositories: [REPO_NAME] }),
    );
    const expected = await step.run("read-main", async () => readExpected(ghToken));
    const deployed = await step.run("read-deployed", async () => readDeployed(cfToken, account));
    failures = compare(expected, deployed);
  }

  for (const f of failures) {
    reportSilentFallback(null, {
      feature: FUNCTION_NAME,
      op: f.event,
      message: `keyward ${f.event}: ${f.cause}`,
      tags: { component: "keyward", event: f.event, cause: f.cause },
      extra: { detail: f.detail ?? "" },
    });
  }
  if (failures.length === 0) logger.info({ fn: FUNCTION_NAME }, "keyward deploy matches main");
  return { ok: failures.length === 0, failures };
}

export const cronKeywardDeployWatch = inngest.createFunction(
  {
    id: FUNCTION_NAME,
    concurrency: [
      { scope: "fn", limit: 1 },
      { scope: "account", key: '"cron-platform"', limit: 1 },
    ],
    retries: 1,
    triggers: [{ cron: "23 * * * *" }, { event: "cron/keyward-deploy-watch.manual-trigger" }],
  },
  cronKeywardDeployWatchHandler as unknown as Parameters<typeof inngest.createFunction>[1],
);
