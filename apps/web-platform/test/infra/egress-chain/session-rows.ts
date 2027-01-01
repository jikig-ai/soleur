/**
 * Egress chain session rows (PR-3b2 of #11637; plan Phase 10, CTO G11, R14). Test path only; run by
 * `measure.test.sh --suite session` (with `tsx`, from the app root), never by vitest (the file name has no `.test.`).
 *
 * The production chain, end to end, with no stub in it: `spawnEgressForwarder(..., { chain: true })` (the forwarder
 * `infra/egress-forwarder.mjs`), `spawnEgressChain` (server/egress-chain.ts) called DIRECTLY (R14: no B-1 stub exists anywhere;
 * the B-1 seam refuses every session until PR-3c), which spawns the production hook bundle `infra/egress-hook.mjs`, which spawns
 * the pinned injector at the constant `/app/bin/egress-injector`, and `armEgressForwarder` injected as the arm. Only the edges
 * are synthesized:
 *
 *   client (curl / git / gh) --HTTPS_PROXY--> forwarder --inject hosts--> injector tunnel_listen --grpc--> hook
 *                                                 |                           | (credential from the chain's token file)
 *                                                 +--other hosts--+           +--upstream_proxy--> forwarder
 *                                                                 v                                     v
 *                                                        stub gateway (CONNECT proxy, stands in for the egress gateway)
 *                                                          stub mode: -> stub upstream (TLS for the inject hosts and
 *                                                                        other.example.test, `git http-backend` for github.com)
 *                                                          real mode: -> the real host (P-c rows only; GitHub hosts only)
 *
 * The scoped mint is replaced through the chain's own `io.mint` seam (the test override the module already takes): a random
 * decoy for every stub row, and for the P-c rows the workflow's own `GITHUB_TOKEN` (read-only on this public repository,
 * the minimum scope the workflow has; never printed, never revoked, scrubbed from the results). The channel's dispatcher
 * side is an in-memory approval store built from the production hash (`canonicalizeVendAction` + `computeActionHashWithKey`).
 *
 * PR-3e adds the read surface. Each row's result says `upstream: "stub" | "real"`: the stub rows are the proof, the rows on the
 * real GitHub only corroborate. The stub upstream answers a repository of the session's own (`o/...`) only when the request
 * carries the token, as GitHub answers for a private one, and records which of this run's secrets each request carried anywhere.
 *
 * Usage: tsx session-rows.ts --work <empty dir> --stub-ca <dir with ca.pem, leaf.pem, leaf.key> [--rows a,b] [--out f] [--summary-out summary.md]
 * Every row prints `SESSION_ROW_START row=<id>` before it runs (a start with no verdict after it names the row that did not finish)
 * and `SESSION_ROW row=<id> verdict=<pass|fail|skipped|error>` after it; exit 0 when no row failed or errored, 1 on a
 * failed row, 2 on a harness error, 64 on usage. Rows that need real GitHub report `skipped` without
 * `EGRESS_MEASURE_GITHUB_TOKEN` (measure.test.sh writes it to a 0600 file and passes `EGRESS_MEASURE_GITHUB_TOKEN_FILE`) unless `EGRESS_MEASURE_REQUIRE_REAL=1` (the workflow sets both), which makes a skip a failure.
 */
import { execFile, execFileSync, spawn } from "node:child_process";
import { createHash, randomBytes, randomUUID } from "node:crypto";
import { closeSync, constants as fsConstants, cpSync, existsSync, fstatSync, mkdirSync, openSync, readdirSync, readFileSync, readSync, rmSync, statSync, writeFileSync } from "node:fs";
import http2 from "node:http2";
import net from "node:net";
import { dirname, join } from "node:path";
import tls from "node:tls";
import { fileURLToPath } from "node:url";
import { isDeepStrictEqual } from "node:util";
import { gunzipSync, gzipSync } from "node:zlib";

import pino from "pino";

import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { canonicalizeVendAction, computeActionHashWithKey } from "@/server/approval/canonical";
import { FORWARD_STRIPPED_HEADERS } from "@/server/credential-broker/classify";
import { GRAPHQL_MAX_BODY_BYTES, rewriteGraphqlRead } from "@/server/credential-broker/graphql-read";
import { BROKER_TOKEN_PERMISSIONS } from "@/server/credential-broker/session-scope";
import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";
import { VEND_BODY_CAP_BYTES } from "@/server/credential-broker/vend-limits";
import type { GraphqlSubreason } from "@/server/credential-broker/vend-audit-keys";
import { BROKER_LIVE_PROMPT_ADDENDUM, COMMENT_COMMAND, DEFAULT_BRANCH_COMMAND, DRAFT_LIST_COMMAND, LABEL_LIST_COMMAND, MILESTONES_COMMAND, NEW_COMMITS_COMMAND, OPEN_PR_COMMAND, OPEN_PRS_COMMAND, PUBLIC_SEARCH_COMMAND, vendAgentText } from "@/server/credential-broker/vend-agent-text";
import logger from "@/server/logger";
import {
  CHAIN_DEAD_TEXT,
  disposeEgressChain,
  EGRESS_CHAIN_ROOT,
  EGRESS_INJECTOR_PATH,
  egressChainStatus,
  freeLoopbackPort,
  INJECTOR_FILES,
  isEgressChainLive,
  MAX_CONCURRENT_EGRESS_CHAINS,
  spawnEgressChain,
  type EgressChainArm,
  type EgressChainChannelDeps,
  type EgressChainIo,
} from "@/server/egress-chain";
import { createEgressChainNoticeHook } from "@/server/egress-chain-notice-hook";
import { CHAIN_FILES, type ChannelLiveApproval } from "@/server/egress-chain/protocol";
import { armEgressForwarder, spawnEgressForwarder, teardownEgressForwarder, teardownEgressForwardersForWorkspace } from "@/server/egress-forwarder";
import { BROKER_LIVE_TRUST_ENV, buildAgentEnv } from "@/server/agent-env";
import { BROKER_ASKPASS_NAME, brokerCaBundle, prepareBrokerSessionFiles, releaseBrokerSessionCa } from "@/server/broker-session-files";
import { brokerSessionNoProxy } from "@/server/credential-broker/b1-seam";
import { writeAskpassScriptTo } from "@/server/git-auth";
import {
  formatSessionSummaryMarkdown,
  probeFetchCommand,
  runDTrustBattery,
  runPromptAddendumMatrixBattery,
  runRedirectAndNpmBattery,
  runSandboxSteps,
  showsText,
  type SandboxChainHandle,
  type SandboxStep,
  type SandboxStepsResult,
} from "./sdk-sandbox-driver.mjs";
import { answerGraphql, Connection, type GraphNode, type GraphWorld } from "./graphql-stub";
import { burstProblems, chainBudgetKb, createHold, HELD_BODIES, HELD_BODY_BYTES, peakProblems } from "./held-burst.mjs";
import { lostRequest, startReplayUpstream } from "./replay-upstream.mjs";
import { carries, scrubCrashes, scrubSecrets, scrubStream, SECRETS, short } from "./scrub.mjs";
import { exitCodeOf, rowsLine } from "./verdicts.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
/** The gh of the runner image, which measure.test.sh puts first on PATH. */
const GH_VERSION = /^ARG GH_VERSION=(\S+)$/m.exec(readFileSync(join(HERE, "../../../Dockerfile"), "utf8"))?.[1] ?? "none in the Dockerfile";
const CLIENTS = join(HERE, "clients.sh");
const OTHER_HOST = "other.example.test";
/** The plan-named own repository for the P-c rows (public; the workflow token reads it). */
const OWN_REPO = "jikig-ai/soleur";
/** The real hosts the gateway passes in real mode: the inject hosts and GitHub's release-asset redirect targets. */
const REAL_HOSTS = new Set([...GITHUB_INJECT_HOSTS, "objects.githubusercontent.com", "release-assets.githubusercontent.com"]);

// R16 per-chain budget (CTO 2026-12-11, Phase 10 ruling in decision-challenges.md): the hook's VmHWM plus the injector's VmHWM.
// It moves only with the infra values and with the number of chains allowed at once, never to fit a run.
const RSS_BUDGET_KB = chainBudgetKb(MAX_CONCURRENT_EGRESS_CHAINS);
const BUDGET_DERIVATION = `R16: (PROD_MEMORY_CAP 4096 - PROD_NODE_MAX_OLD_SPACE_MB 3072) MiB / ${MAX_CONCURRENT_EGRESS_CHAINS} concurrent brokered chains = ${RSS_BUDGET_KB / 1024} MiB hook+injector VmHWM sum`;

/** A child environment (no NODE_ENV requirement: every child here gets an explicit, minimal one). */
type Env = Record<string, string | undefined>;
type Json = null | boolean | number | string | Json[] | { [k: string]: Json };
interface RowResult {
  verdict: "pass" | "fail" | "skipped" | "error";
  expected?: Json;
  observed?: Json;
  error?: string;
  /** Set for every row by `REAL_ROWS`: what answered it. */
  upstream?: "stub" | "real";
}
interface RunResult {
  rc: number | null;
  stdout: string;
  stderr: string;
  ms: number;
}
interface UpstreamReq {
  host: string;
  method: string;
  url: string;
  auth: string[];
  headerNames: string[];
  trailers: Record<string, string>;
  bodyBytes: number;
  bodyCarriesStandIn: boolean;
  urlCarriesStandIn: boolean;
  /** Every value of `S.secrets` found anywhere in the request (`secretsIn`). */
  carried: string[];
}
interface GwConnect {
  target: string;
  sessionCredential: boolean;
  routed: "stub" | "real" | "refused";
}

// ── state ───────────────────────────────────────────────────────────────────────────────────────────────────
const S = {
  work: "",
  stubCa: "",
  gwMode: "stub" as "stub" | "real",
  upstreamPort: 0,
  gwPort: 0,
  upstream: [] as UpstreamReq[],
  gw: [] as GwConnect[],
  /** The pull requests the stub opened, as their JSON bodies arrived (`sdk-open-pull-request`). */
  pulls: [] as { [k: string]: Json }[],
  /** What the stub's GraphQL API answers from, and what was wrong with the queries it got (`sdk-graphql-*`). */
  graph: null as GraphWorld | null,
  graphProblems: [] as string[],
  /** The comments the stub took, as `<path> <body>`. */
  comments: [] as string[],
  /** Set while `rss-budget` sends its large bodies: holds the answer to each of them. */
  hold: null as ReturnType<typeof createHold> | null,
  /** Port the stub gateway dials in place of `upstreamPort` while a row has its own HTTP/1.1 upstream. */
  upstreamInstead: null as number | null,
  /** Set while `refused-stream` tests HTTP/2 stream resets on `POST /repos/o/r/issues/1/comments`. */
  streamFault: null as null | { kind: "refused" | "internal"; opened: number; done: boolean },
  secrets: SECRETS,
};
const now = () => Number(process.hrtime.bigint() / 1_000_000n);
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
const secret = (s: string): string => {
  S.secrets.add(s);
  return s;
};
function resetRecords(): void {
  S.upstream = [];
  S.gw = [];
}

function run(cmd: string, args: readonly string[], opts: { env: Env; timeoutMs?: number; cwd?: string }): Promise<RunResult> {
  return new Promise((resolve) => {
    const t0 = now();
    execFile(cmd, [...args], { env: opts.env as NodeJS.ProcessEnv, cwd: opts.cwd, timeout: opts.timeoutMs ?? 60_000, killSignal: "SIGKILL", maxBuffer: 64 * 1024 * 1024, encoding: "utf8" }, (err, stdout, stderr) => {
      const code = err ? (err as { code?: unknown }).code : 0;
      resolve({ rc: typeof code === "number" ? code : err ? null : 0, stdout, stderr, ms: now() - t0 });
    });
  });
}

// ── /proc ───────────────────────────────────────────────────────────────────────────────────────────────────
function procArgv(pid: number): string[] {
  try {
    return readFileSync(`/proc/${pid}/cmdline`, "latin1").split("\0").filter(Boolean);
  } catch {
    return [];
  }
}
function procEnviron(pid: number): string[] {
  try {
    return readFileSync(`/proc/${pid}/environ`, "latin1").split("\0").filter(Boolean);
  } catch {
    return [];
  }
}
function procStatusKb(pid: number, key: "VmRSS" | "VmHWM"): number {
  try {
    const m = new RegExp(`^${key}:\\s+(\\d+)\\s+kB$`, "m").exec(readFileSync(`/proc/${pid}/status`, "latin1"));
    return m ? Number(m[1]) : 0;
  } catch {
    return 0;
  }
}
function pidsWhere(pred: (argv: string[]) => boolean): number[] {
  const out: number[] = [];
  for (const d of readdirSync("/proc")) {
    if (!/^\d+$/.test(d)) continue;
    const argv = procArgv(Number(d));
    if (argv.length && pred(argv)) out.push(Number(d));
  }
  return out;
}
const alive = (pid: number) => existsSync(`/proc/${pid}`) && !/^State:\s+Z/m.test((() => { try { return readFileSync(`/proc/${pid}/status`, "latin1"); } catch { return "State:\tZ"; } })());
/** True once `pid` has exited (or is a zombie) within `ms`. The chain SIGKILLs its process group when it marks itself dead, and
 *  the kernel finishes that kill asynchronously, so a check made the instant the state flips can still see the process. */
async function goneWithin(pid: number, ms = 3_000): Promise<boolean> {
  const end = now() + ms;
  while (alive(pid)) {
    if (now() >= end) return false;
    await sleep(50);
  }
  return true;
}

/** The production logger's output. */
function logStream(): { write: (chunk: string) => unknown } {
  const stream = (logger as unknown as Record<symbol, { write: (chunk: string) => unknown } | undefined>)[pino.symbols.streamSym]; // safe: pino's own symbol, checked below
  if (typeof stream?.write !== "function") throw new Error("session-rows: server/logger.ts pino stream is unavailable for tapping");
  return stream;
}

/** Hands every line of the production logger to `onLine`, at debug level, until the returned function is called. `onLine` gets
 *  the raw line; the job log gets the scrubbed one, because `main` put the scrubber below every tap. */
function tapLog(onLine: (line: string) => void): () => void {
  const stream = logStream();
  const [write, level] = [stream.write.bind(stream), logger.level];
  logger.level = "debug";
  stream.write = (chunk: string) => {
    for (const line of String(chunk).split("\n")) if (line.trim()) onLine(line);
    return write(chunk);
  };
  return () => {
    stream.write = write;
    logger.level = level;
  };
}

/** Runs `fn` with every line of the production logger kept. */
async function withLogLines<T>(fn: () => Promise<T>): Promise<{ value: T; lines: string[] }> {
  const lines: string[] = [];
  const untap = tapLog((line) => void lines.push(line));
  try {
    const value = await fn();
    await sleep(300); // the chain's child lines arrive over a pipe
    return { value, lines };
  } finally {
    untap();
  }
}

/** Every `process.kill` of this file. A chain that did not start has pid 0, which the kernel reads as this harness's whole
 *  process group, so anything but a found pid throws (#14571). */
function signalPid(pid: number, signal: NodeJS.Signals): void {
  if (!(pid > 1)) throw new Error(`session-rows: refusing to signal pid ${pid}`);
  process.kill(pid, signal);
}

// ── what the stub hosts serve (PR-3e) ───────────────────────────────────────────────────────────────────────
const sha256 = (b: Buffer | string) => createHash("sha256").update(b).digest("hex");
const LFS_FILE = randomBytes(70 * 1024);
const LFS_OID = sha256(LFS_FILE);
/** An object the batch answers with a link that storage refuses, so `lfs-get` has a failing link it must not print. */
const LFS_BROKEN_OID = sha256("no such object");
/** An object whose batch GitHub answers 401 although the request carries the token, as it does for a revoked one. */
const LFS_REVOKED_OID = sha256("the token was revoked");
/** In every signed link of a stub reply: random, so an output or a log line that shows a link is found by value. */
const SIGNATURE = secret(`measuresig${randomBytes(16).toString("hex")}`);
const ARCHIVE = gzipSync(randomBytes(4096));
const RELEASE_FILE = randomBytes(4096);
/** An Actions job log as GitHub serves it: a byte-order mark, timestamps and terminal colour sequences. */
const JOB_LOG = "\uFEFF2026-12-26T00:00:00.0000000Z \u001b[36;1mprobe step\u001b[0m\n2026-12-26T00:00:01.0000000Z PROBE-LOG-LAST-LINE\n";
const NPM_PACKAGE = "measure-probe-package";
let npmTarball: Buffer = Buffer.alloc(0);
const PUBLIC_REPO = "other/pub";
const PRIVATE_REPO = "other/private";
const RELEASE_ASSETS_HOST = "release-assets.githubusercontent.com";
const LFS_STORAGE_HOST = "github-cloud.githubusercontent.com";
const LOG_HOST = "productionresultssa0.blob.core.windows.net";
const NPM_HOST = "registry.npmjs.org";

interface StubRequest {
  method: string;
  host: string;
  path: string;
  query: URLSearchParams;
  accept: string;
  body: Buffer;
  /** The request carried a scoped token (a decoy). */
  credentialed: boolean;
}
interface StubReply {
  status: number;
  headers?: Record<string, string>;
  body?: string | Buffer;
  delayMs?: number;
}
const jsonReply = (status: number, value: Json, headers: Record<string, string> = {}): StubReply => ({ status, headers: { "content-type": "application/json; charset=utf-8", ...headers }, body: JSON.stringify(value) });
const textReply = (status: number, body: string, headers: Record<string, string> = {}): StubReply => ({ status, headers: { "content-type": "text/plain; charset=utf-8", ...headers }, body });
const fileReply = (body: Buffer): StubReply => ({ status: 200, headers: { "content-type": "application/octet-stream", "content-length": String(body.length) }, body });
const redirectTo = (location: string): StubReply => ({ status: 302, headers: { location }, body: "" });
const API_NOT_FOUND = jsonReply(404, { message: "Not Found", documentation_url: "https://docs.github.com/rest", status: "404" });
/** The ids the stub's links use. `o/r` is 1, as the stub mint names it to the chain. */
const REPOSITORY_IDS: Record<string, string> = { "o/r": "1", [PUBLIC_REPO]: "2" };
const pullDiff = (repo: string) => `diff --git a/README b/README\n--- a/README\n+++ b/README\n@@ -1 +1 @@\n-before\n+\u001b[31mafter\u001b[0m in ${repo}\n`;
const noteFile = (repo: string) => `synthesized \u001b[31mfile\u001b[0m of ${repo}\n`;
/** Whether a command printed `text`, which has a colour code: gh prints nothing of it without `--allow-escape-sequences` (#14892). */
const printsColoured = (output: string, text: string) => output.startsWith(text.split("\u001b")[0]) && output.includes((text.split("\u001b[0m")[1] ?? text).trimEnd());
const bareRepo = (repo: string) => join(S.work, "git", `${repo}.git`);
/** The file that holds a branch of a stub repository (#14892). */
const branchFile = (repo: string, branch: string) => join(bareRepo(repo), "refs", "heads", branch);
/** The commit of a branch, or null: for one that was never pushed, for a name that is no text, and for a folder of branches such as `release`. */
const branchCommit = (repo: string, branch: Json) => {
  if (typeof branch !== "string" || branch === "") return null;
  try {
    return readFileSync(branchFile(repo, branch), "utf8").trim();
  } catch {
    return null;
  }
};
/** GitHub's `ahead_by`: the commits `tip` has and `base` lacks, so the order of the two counts. Null when git cannot tell. */
const commitsAhead = (repo: string, base: string, tip: string) => {
  try {
    return Number(execFileSync("git", ["--git-dir", bareRepo(repo), "rev-list", "--count", `${base}..${tip}`], { encoding: "utf8", timeout: 10_000, stdio: ["ignore", "pipe", "ignore"] }));
  } catch {
    return null;
  }
};
const pullAddress = (repo: string, n: number) => `https://github.com/${repo}/pull/${n}`;
const isOwn = (repo: string) => repo.toLowerCase().startsWith("o/");
/** Whether GitHub would show `repo` to this request: a public one always, one of the session's own only with the token. */
const visible = (q: StubRequest, repo: string) => repo === PUBLIC_REPO || (isOwn(repo) && q.credentialed);

interface LfsBatch {
  operation: string;
  objects: { oid: string; size: number }[];
}
/** The batch in `body`, or null. The body is whatever the chain let through, so nothing about it is assumed: a throw in the stub
 *  server would end the run with no verdict for the row. */
function parseLfsBatch(body: Buffer): LfsBatch | null {
  const isRecord = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null;
  const isObject = (v: unknown): v is LfsBatch["objects"][number] => isRecord(v) && typeof v.oid === "string" && typeof v.size === "number";
  try {
    const parsed: unknown = JSON.parse(body.toString("utf8"));
    if (!isRecord(parsed) || typeof parsed.operation !== "string" || !Array.isArray(parsed.objects)) return null;
    const objects: unknown[] = parsed.objects;
    return objects.every(isObject) ? { operation: parsed.operation, objects } : null;
  } catch {
    return null;
  }
}

function parseJsonObject(body: Buffer): { [k: string]: Json } | null {
  try {
    const parsed: Json = JSON.parse(body.toString("utf8"));
    return typeof parsed === "object" && parsed !== null && !Array.isArray(parsed) ? parsed : null;
  } catch {
    return null;
  }
}

/** `POST /repos/{repo}/pulls`: opens it and answers 201, or GitHub's 422 for a branch it does not have and for a pull request that is
 *  open already. As in `parseLfsBatch`, nothing about the body is assumed. */
function openPullReply(q: StubRequest, repo: string): StubReply {
  if (!visible(q, repo)) return API_NOT_FOUND;
  const sent = parseJsonObject(q.body);
  if (sent === null) return jsonReply(400, { message: "Problems parsing JSON", status: "400" });
  const rejected = (error: { [k: string]: Json }) => jsonReply(422, { message: "Validation Failed", errors: [{ resource: "PullRequest", ...error }], documentation_url: "https://docs.github.com/rest/pulls/pulls#create-a-pull-request", status: "422" });
  for (const field of ["head", "base"]) if (branchCommit(repo, sent[field]) === null) return rejected({ field, code: "invalid" });
  if (S.pulls.some((p) => p.head === sent.head && p.base === sent.base)) return rejected({ code: "custom", message: `A pull request already exists for ${repo.split("/")[0]}:${String(sent.head)}.` });
  S.pulls.push(sent);
  return jsonReply(201, { number: S.pulls.length, state: "open", html_url: pullAddress(repo, S.pulls.length) });
}

function lfsBatchReply(q: StubRequest): StubReply {
  const headers = { "content-type": "application/vnd.git-lfs+json" };
  const batch = parseLfsBatch(q.body);
  if (batch === null) return jsonReply(422, { message: "the stub got a Git LFS batch it cannot read" }, headers);
  const { operation, objects } = batch;
  if (objects.some(({ oid }) => oid === LFS_REVOKED_OID)) return jsonReply(401, { message: "Bad credentials", documentation_url: "https://docs.github.com/rest", status: "401" }, headers);
  if (operation !== "download") return jsonReply(403, { message: "the stub refuses anything but a download" }, headers);
  return jsonReply(200, {
    transfer: "basic",
    objects: objects.map(({ oid, size }) => ({ oid, size, authenticated: true, actions: { download: { href: `https://${LFS_STORAGE_HOST}/alambic/media/1/${oid}?X-Amz-Signature=${SIGNATURE}`, expires_in: 3600 } } })),
  }, headers);
}

/** github.com. `"git"` hands the request to `git http-backend`. The refusals are GitHub's own, read from it on 2026-12-26. */
function webReply(q: StubRequest): StubReply | "git" {
  const m = /^\/([^/]+\/[^/]+?)(?:\.git)?\/(.+)$/.exec(q.path);
  if (!m) return textReply(200, "a github.com page");
  const [, repo, rest] = m;
  if (rest === "info/lfs/locks") {
    return visible(q, repo)
      ? jsonReply(200, { locks: [], next_cursor: "" }, { "content-type": "application/vnd.git-lfs+json" })
      : textReply(401, JSON.stringify({ documentation_url: "https://github.com/contact", message: "You must have pull access to list a lock" }));
  }
  if (["info/refs", "git-upload-pack", "git-receive-pack", "info/lfs/objects/batch"].includes(rest)) {
    if (!visible(q, repo)) return textReply(401, "Repository not found.", { "www-authenticate": 'Basic realm="GitHub"' });
    return rest === "info/lfs/objects/batch" ? lfsBatchReply(q) : "git";
  }
  if (!visible(q, repo)) return textReply(404, "Not Found");
  if (rest.startsWith("archive/")) return redirectTo(`https://codeload.github.com/${repo}/tar.gz/refs/heads/main`);
  return textReply(200, "a repository page");
}

/** The lists the stub pages through, and the item of each page. The second open item is a pull request, as GitHub lists them. */
const PAGED: Record<string, { pages: number; item: (repo: string, page: number, state: string) => Json }> = {
  issues: { pages: 3, item: (repo, page, state) => ({ number: page, html_url: `https://github.com/${repo}/${page === 2 ? "pull" : "issues"}/${page}`, title: `synthesized ${state} item ${page} of ${repo}`, ...(page === 2 ? { pull_request: { url: `https://api.github.com/repos/${repo}/pulls/2` } } : {}) }) },
  milestones: { pages: 2, item: (_repo, page, state) => ({ number: page, title: `synthesized ${state} milestone ${page}` }) },
  "issues/5/comments": { pages: 2, item: (repo, page) => ({ id: page, user: { login: `writer-${page}` }, body: `synthesized comment ${page} of ${repo}` }) },
};

/** api.github.com; `null` is the plain 200 of a route no row looks into. */
function apiReply(q: StubRequest): StubReply | null {
  if (q.path === "/graphql" && S.graph !== null) {
    if (!q.credentialed) return jsonReply(401, { message: "Requires authentication", status: "401" });
    const { data, problems } = answerGraphql(q.body.toString("utf8"), S.graph);
    S.graphProblems.push(...problems);
    return jsonReply(200, { data: data as Json }); // safe: answerGraphql copies plain values only
  }
  if (q.path === "/search/issues") return jsonReply(200, { total_count: 1, incomplete_results: false, items: [{ number: 9, html_url: `https://github.com/${PUBLIC_REPO}/issues/9`, title: `found for ${q.query.get("q") ?? ""}` }] });
  if (q.path === "/user") return jsonReply(401, { message: "Requires authentication", documentation_url: "https://docs.github.com/rest/users/users#get-the-authenticated-user", status: "401" });
  /** One item a page, linked as GitHub links them: by the repository's id, with the request's own query. */
  const listed = (repo: string, rest: string, page: number): StubReply | null => {
    const list = PAGED[rest];
    if (list === undefined) return null;
    const link = (n: number, rel: string) => {
      const query = new URLSearchParams(q.query);
      query.set("page", String(n));
      return `<https://api.github.com/repositories/${REPOSITORY_IDS[repo]}/${rest}?${query}>; rel="${rel}"`;
    };
    return jsonReply(200, [list.item(repo, page, [q.query.get("state") ?? "any", ...["labels", "creator", "assignee", "milestone", "type"].flatMap((f) => (q.query.has(f) ? [`${f}=${q.query.get(f)}`] : []))].join(" "))], page < list.pages ? { link: `${link(page + 1, "next")}, ${link(list.pages, "last")}` } : {});
  };
  const commented = q.method === "POST" ? /^\/repos\/([^/]+\/[^/]+)\/issues\/(\d+)\/comments$/.exec(q.path) : null;
  if (commented) {
    if (!visible(q, commented[1])) return API_NOT_FOUND;
    S.comments.push(`${commented[1]}#${commented[2]} ${String(parseJsonObject(q.body)?.body)}`);
    return jsonReply(201, { id: 1, html_url: `${pullAddress(commented[1], Number(commented[2]))}#issuecomment-1` });
  }
  const opened = q.method === "POST" ? /^\/repos\/([^/]+\/[^/]+)\/pulls$/.exec(q.path) : null;
  if (opened) return openPullReply(q, opened[1]);
  if (q.method !== "GET" && q.method !== "HEAD") return null;
  const byId = /^\/repositories\/(\d+)\/(.+)$/.exec(q.path);
  if (byId) {
    const named = Object.keys(REPOSITORY_IDS).find((repo) => REPOSITORY_IDS[repo] === byId[1]);
    if (named === undefined || !visible(q, named)) return API_NOT_FOUND;
    return listed(named, byId[2], Number(q.query.get("page") ?? "1"));
  }
  const m = /^\/repos\/([^/]+\/[^/]+)(?:\/(.+))?$/.exec(q.path);
  if (!m) return null;
  const [, repo, rest = ""] = m;
  if (repo === PRIVATE_REPO || (isOwn(repo) && !q.credentialed)) return API_NOT_FOUND;
  if (rest in PAGED) return listed(repo, rest, 1);
  if (rest === "issues/5") return jsonReply(200, { number: 5, title: `synthesized single issue of ${repo}` });
  // The answer needs both fields, so a row cannot pass when `gh` leaves one out of the query.
  if (rest === "actions/runs") {
    const asked = q.query.get("branch") === "feature" && q.query.get("per_page") === "10";
    return jsonReply(200, { total_count: 1, workflow_runs: asked ? [{ id: 31, name: "CI", status: "in_progress", conclusion: null }] : [] });
  }
  if (rest === "actions/runs/31/jobs") return jsonReply(200, { total_count: 2, jobs: q.query.get("per_page") === "100" ? [{ id: 7, name: "test", status: "completed", conclusion: "failure" }, { id: 8, name: "lint", status: "in_progress", conclusion: null }] : [] });
  if (rest === "compare/main...feature") return jsonReply(200, { status: "ahead", ahead_by: 1, html_url: `https://github.com/${repo}/compare/main...feature` });
  if (rest === "") return jsonReply(200, { full_name: repo, default_branch: "main" });
  const compared = /^compare\/(.+)\.\.\.(.+)$/.exec(rest)?.slice(1).map((name) => name.replace(/%(?:23|26|2B|3B|7B|7D)/gi, (c) => decodeURIComponent(c)));
  if (compared) {
    const [base, tip] = [branchCommit(repo, compared[0]), branchCommit(repo, compared[1])];
    const ahead = base === null || tip === null ? null : commitsAhead(repo, base, tip);
    return ahead === null ? API_NOT_FOUND : jsonReply(200, { ahead_by: ahead });
  }
  // The filters as GitHub reads them: `head` is `owner:branch`, and without `base` every base matches.
  const [head, into] = [q.query.get("head"), q.query.get("base")];
  if (rest === "pulls" && head !== null) {
    const matches = (p: { [k: string]: Json }) => head === `${repo.split("/")[0]}:${String(p.head)}` && (into === null || into === p.base);
    return jsonReply(200, S.pulls.flatMap((p, i) => (matches(p) ? [{ number: i + 1, html_url: pullAddress(repo, i + 1), base: { ref: p.base } }] : [])));
  }
  // One page, with a draft and another one.
  if (rest === "pulls") return jsonReply(200, [6, 7].map((number) => ({ number, draft: number === 6, title: `synthesized ${q.query.get("state") ?? "default"} pull request of ${repo}` })));
  // Both are JSON unless the Accept header asks for the diff or the raw file.
  if (rest === "pulls/5") return q.accept.includes("application/vnd.github.diff") ? textReply(200, pullDiff(repo)) : jsonReply(200, { number: 5, title: "synthesized pull request" });
  if (rest === "contents/docs/note.txt" || rest === "contents/docs/a%23b%3F.txt") return q.accept.includes("application/vnd.github.raw") ? textReply(200, noteFile(repo)) : jsonReply(200, { name: "note.txt", encoding: "base64", content: Buffer.from(noteFile(repo)).toString("base64") });
  if (rest === "tarball/main" || rest === "tarball/v%231%3F") return redirectTo(`https://codeload.github.com/${repo}/legacy.tar.gz/refs/heads/main`);
  if (rest === "releases/tags/v1") {
    // Slower than the hook's own refusal of the GraphQL lookup gh sends beside this one, as the real API is: a gh that lets
    // whichever answer comes first decide (2.46.0 does) fails here every time, not now and then.
    const asset = { id: 1, name: "tool.bin", size: RELEASE_FILE.length, state: "uploaded", url: `https://api.github.com/repos/${repo}/releases/assets/1`, browser_download_url: `https://github.com/${repo}/releases/download/v1/tool.bin` };
    return { ...jsonReply(200, { id: 1, tag_name: "v1", name: "v1", draft: false, prerelease: false, assets: [asset] }), delayMs: 300 };
  }
  if (rest === "releases/assets/1") return redirectTo(`https://${RELEASE_ASSETS_HOST}/github-production-release-asset/1/tool?sig=${SIGNATURE}`);
  if (rest === "actions/jobs/7/logs") return redirectTo(`https://${LOG_HOST}/actions-results/job-logs.txt?sig=${SIGNATURE}`);
  return null;
}

function stubReply(q: StubRequest): StubReply | "git" | null {
  if (q.host === "github.com") return webReply(q);
  if (q.host === "api.github.com") return apiReply(q);
  if (q.host === "codeload.github.com") {
    const m = /^\/([^/]+\/[^/]+)\/(?:legacy\.)?tar\.gz\//.exec(q.path);
    return m && visible(q, m[1]) ? fileReply(ARCHIVE) : textReply(404, "404: Not Found");
  }
  if (q.host === LFS_STORAGE_HOST || q.host === RELEASE_ASSETS_HOST || q.host === LOG_HOST) {
    const signed = q.query.get("X-Amz-Signature") ?? q.query.get("sig");
    if (signed !== SIGNATURE || q.path.endsWith(LFS_BROKEN_OID)) return textReply(403, "<Error><Code>AccessDenied</Code></Error>", { "content-type": "application/xml" });
    if (q.host === LOG_HOST) return textReply(200, JOB_LOG);
    return fileReply(q.host === LFS_STORAGE_HOST ? LFS_FILE : RELEASE_FILE);
  }
  if (q.host === NPM_HOST) {
    if (q.path === `/${NPM_PACKAGE}`) {
      const dist = { tarball: `https://${NPM_HOST}/${NPM_PACKAGE}/-/${NPM_PACKAGE}-1.0.0.tgz`, integrity: `sha512-${createHash("sha512").update(npmTarball).digest("base64")}` };
      return jsonReply(200, { name: NPM_PACKAGE, "dist-tags": { latest: "1.0.0" }, versions: { "1.0.0": { name: NPM_PACKAGE, version: "1.0.0", dist } } });
    }
    if (q.path.endsWith(`/${NPM_PACKAGE}-1.0.0.tgz`)) return fileReply(npmTarball);
    return q.method === "POST" ? jsonReply(200, {}) : jsonReply(404, { error: "not_found" });
  }
  return null;
}

/** Every value of `S.secrets` in a request: its raw headers, each Basic value decoded, the target, and the body, also unzipped. */
function secretsIn(rawHeaders: readonly string[], target: string, body: Buffer): string[] {
  const basics = rawHeaders.flatMap((v) => [...v.matchAll(/basic\s+([a-z0-9+/=_-]+)/gi)].map((m) => Buffer.from(m[1], "base64").toString("latin1")));
  let unzipped = "";
  if (body[0] === 0x1f && body[1] === 0x8b) {
    try {
      unzipped = gunzipSync(body).toString("latin1");
    } catch {
      // Not gzip after all: the raw bytes are searched.
    }
  }
  const text = [...rawHeaders, ...basics, target, body.toString("latin1"), unzipped].join("\n");
  return [...S.secrets].filter((s) => text.includes(s));
}

/** The reply of a `/b3-trailers/` path (`response-trailers`). */
const TRAILER_NAME = "x-probe-trailer";
const TRAILER_BODY = "the body before the trailer\n".repeat(60);

// ── TLS stub upstream ───────────────────────────────────────────────────────────────────────────────────────
function startUpstream(gitRoot: string, fixture: string): Promise<http2.Http2SecureServer> {
  const server = http2.createSecureServer(
    { key: readFileSync(join(S.stubCa, "leaf.key")), cert: readFileSync(join(S.stubCa, "leaf.pem")), allowHTTP1: true },
    (req, res) => {
      if (req.stream?.closed || req.stream?.destroyed) return;
      const chunks: Buffer[] = [];
      req.on("data", (d: Buffer) => chunks.push(d));
      req.on("end", () => {
        if (req.stream?.closed || req.stream?.destroyed) return;
        const body = Buffer.concat(chunks);
        const host = String(req.headers[":authority"] ?? req.headers.host ?? "").replace(/:443$/, "");
        const auth: string[] = [];
        for (let i = 0; i < req.rawHeaders.length; i += 2) if (req.rawHeaders[i].toLowerCase() === "authorization") auth.push(req.rawHeaders[i + 1]);
        const trailers: Record<string, string> = {};
        for (let i = 0; i < req.rawTrailers.length; i += 2) trailers[req.rawTrailers[i].toLowerCase()] = req.rawTrailers[i + 1];
        S.upstream.push({
          host,
          method: req.method,
          url: req.url,
          auth,
          headerNames: Object.keys(req.headers).filter((k) => !k.startsWith(":")),
          trailers,
          bodyBytes: body.length,
          bodyCarriesStandIn: [...S.secrets].some((s) => s.startsWith("soleur-stand-in-") && body.includes(s)),
          urlCarriesStandIn: [...S.secrets].some((s) => s.startsWith("soleur-stand-in-") && req.url.includes(s)),
          carried: secretsIn([...req.rawHeaders, ...req.rawTrailers], req.url, body),
        });
        if (S.hold !== null && host === "github.com" && req.url === `/${PUBLIC_REPO}.git/git-upload-pack`) {
          S.hold.arrive(body.length, () => {
            res.writeHead(200, { "content-type": "application/x-git-upload-pack-result" });
            res.end();
          });
          return;
        }
        if (req.url.includes("/b3-force-502/")) {
          res.writeHead(502, { "content-type": "text/plain" });
          res.end("upstream bad gateway");
          return;
        }
        if (req.url.includes("/b3-force-reset/")) {
          if (res.stream) {
            if (!res.stream.closed && !res.stream.destroyed) res.stream.close(http2.constants.NGHTTP2_INTERNAL_ERROR);
          } else req.socket.destroy();
          return;
        }
        if (req.url.includes("/b3-trailers/")) {
          res.writeHead(200, { "content-type": "text/plain", trailer: TRAILER_NAME });
          res.write(TRAILER_BODY);
          res.addTrailers({ [TRAILER_NAME]: "arrived" });
          res.end();
          return;
        }
        const target = new URL(req.url, "https://stub.invalid");
        const reply = stubReply({ method: req.method, host, path: target.pathname, query: target.searchParams, accept: String(req.headers.accept ?? ""), body, credentialed: S.upstream[S.upstream.length - 1].carried.some((v) => v.startsWith("measuredecoy")) });
        if (reply === "git") return gitBackend(req, res, body, gitRoot, fixture);
        if (reply) {
          setTimeout(() => {
            res.writeHead(reply.status, reply.headers);
            res.end(reply.body ?? "");
          }, reply.delayMs ?? 0);
          return;
        }
        res.writeHead(200, { "content-type": "application/json" });
        res.end(JSON.stringify({ full_name: "o/r", name: "r", host }));
      });
    },
  );
  server.prependListener("stream", (stream, headers) => {
    const fault = S.streamFault;
    if (!fault) return;
    if (headers[":method"] !== "POST" || headers[":path"] !== "/repos/o/r/issues/1/comments") return;
    fault.opened += 1;
    if (!fault.done) {
      fault.done = true;
      stream.close(fault.kind === "refused" ? http2.constants.NGHTTP2_REFUSED_STREAM : http2.constants.NGHTTP2_INTERNAL_ERROR);
    }
  });
  return new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve(server)));
}

function gitBackend(req: http2.Http2ServerRequest, res: http2.Http2ServerResponse, body: Buffer, gitRoot: string, fixture: string): void {
  const u = new URL(req.url, "https://github.com");
  const env: Env = {
    PATH: process.env.PATH, PROBE_FIXTURE: fixture, PROBE_GIT_PROJECT_ROOT: gitRoot, REQUEST_METHOD: req.method,
    PATH_INFO: u.pathname.replace(/^\/([^/]+\/[^/]+?)(\.git)?\//, "/$1.git/"), QUERY_STRING: u.search.replace(/^\?/, ""),
    CONTENT_TYPE: String(req.headers["content-type"] ?? ""), CONTENT_LENGTH: String(body.length), REMOTE_USER: "probe", REMOTE_ADDR: "127.0.0.1",
    HTTP_CONTENT_ENCODING: String(req.headers["content-encoding"] ?? ""), HTTP_GIT_PROTOCOL: String(req.headers["git-protocol"] ?? ""),
  };
  const child = spawn("bash", [CLIENTS, "http-backend"], { env: env as NodeJS.ProcessEnv, stdio: ["pipe", "pipe", "ignore"] });
  const out: Buffer[] = [];
  child.stdout.on("data", (d: Buffer) => out.push(d));
  child.on("close", () => {
    const all = Buffer.concat(out);
    const crlf = all.indexOf("\r\n\r\n");
    const sep = crlf !== -1 ? crlf : all.indexOf("\n\n");
    if (sep === -1) {
      res.writeHead(500);
      res.end();
      return;
    }
    let status = 200;
    const headers: Record<string, string> = {};
    for (const line of all.subarray(0, sep).toString("latin1").split(/\r?\n/)) {
      const c = line.indexOf(":");
      if (c <= 0) continue;
      const k = line.slice(0, c).trim();
      const v = line.slice(c + 1).trim();
      if (k.toLowerCase() === "status") status = Number.parseInt(v, 10);
      else headers[k] = v;
    }
    res.writeHead(status, headers);
    res.end(all.subarray(sep + (crlf !== -1 ? 4 : 2)));
  });
  child.stdin.end(body);
}

// ── stub gateway (stands in for the egress gateway: a CONNECT proxy) ────────────────────────────────────────
function readHead(sock: net.Socket): Promise<{ head: string; rest: Buffer }> {
  return new Promise((resolve, reject) => {
    let acc = Buffer.alloc(0);
    const onData = (d: Buffer) => {
      acc = Buffer.concat([acc, d]);
      const i = acc.indexOf("\r\n\r\n");
      if (i !== -1) {
        sock.off("data", onData);
        sock.pause();
        resolve({ head: acc.subarray(0, i).toString("latin1"), rest: acc.subarray(i + 4) });
      } else if (acc.length > 65536) reject(new Error("head too large"));
    };
    sock.on("data", onData);
    sock.once("error", reject);
    sock.once("end", () => reject(new Error("closed before head")));
  });
}
const forwarderCredentials = new Set<string>();
function startGateway(): Promise<net.Server> {
  const server = net.createServer(async (sock) => {
    sock.on("error", () => {});
    let h: { head: string; rest: Buffer };
    try {
      h = await readHead(sock);
    } catch {
      sock.destroy();
      return;
    }
    const lines = h.head.split("\r\n");
    const [method, target] = lines[0].split(" ");
    const pa = lines.filter((l) => /^proxy-authorization:/i.test(l));
    const m = pa.length === 1 ? /^proxy-authorization:\s*basic\s+(\S+)$/i.exec(pa[0]) : null;
    const presented = m ? Buffer.from(m[1], "base64").toString("latin1") : "";
    const rec: GwConnect = { target: target ?? "", sessionCredential: forwarderCredentials.has(presented), routed: "refused" };
    S.gw.push(rec);
    const hp = /^([a-z0-9.-]+):(\d+)$/i.exec(target ?? "");
    if (method !== "CONNECT" || !hp || !rec.sessionCredential) {
      sock.end("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n");
      return;
    }
    const host = hp[1].toLowerCase();
    let up: net.Socket;
    if (S.gwMode === "real") {
      if (!REAL_HOSTS.has(host) || hp[2] !== "443") {
        sock.end("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n");
        return;
      }
      rec.routed = "real";
      up = net.connect(443, host);
    } else {
      rec.routed = "stub";
      up = net.connect(S.upstreamInstead ?? S.upstreamPort, "127.0.0.1");
    }
    up.once("connect", () => {
      sock.write("HTTP/1.1 200 Connection Established\r\n\r\n");
      if (h.rest.length) up.write(h.rest);
      sock.pipe(up);
      up.pipe(sock);
      sock.resume();
    });
    up.on("error", () => sock.destroy());
    sock.on("close", () => up.destroy());
  });
  server.prependListener("stream", (stream, headers) => {
    const fault = S.streamFault;
    if (!fault) return;
    if (headers[":method"] !== "POST" || headers[":path"] !== "/repos/o/r/issues/1/comments") return;
    fault.opened += 1;
    if (!fault.done) {
      fault.done = true;
      stream.close(fault.kind === "refused" ? http2.constants.NGHTTP2_REFUSED_STREAM : http2.constants.NGHTTP2_INTERNAL_ERROR);
    }
  });
  return new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve(server)));
}

/** One raw CONNECT; resolves the reply's status, Content-Type, Retry-After and body (best effort, 8 s after the head). */
function rawConnect(port: number, head: string): Promise<{ status: number; contentType: string; retryAfter: string | null; body: string }> {
  return new Promise((resolve) => {
    const s = net.connect(port, "127.0.0.1", () => s.write(head));
    let acc = Buffer.alloc(0);
    const finish = () => {
      s.destroy();
      const t = acc.toString("utf8");
      const i = t.indexOf("\r\n\r\n");
      const headPart = i === -1 ? t : t.slice(0, i);
      const status = Number(/^HTTP\/1\.[01] (\d{3})/.exec(t)?.[1] ?? 0);
      const ct = /\r\ncontent-type:\s*([^\r]*)/i.exec(headPart)?.[1] ?? "";
      const retryAfter = /\r\nretry-after:\s*(\S+)/i.exec(headPart)?.[1] ?? null;
      resolve({ status, contentType: ct, retryAfter, body: i === -1 ? "" : t.slice(i + 4) });
    };
    const timer = setTimeout(finish, 8_000);
    s.on("data", (d: Buffer) => {
      acc = Buffer.concat([acc, d]);
      const t = acc.toString("latin1");
      if (/^HTTP\/1\.[01] 200/.test(t) && t.includes("\r\n\r\n")) {
        clearTimeout(timer);
        finish();
      }
    });
    s.on("end", () => {
      clearTimeout(timer);
      finish();
    });
    s.on("error", () => {
      clearTimeout(timer);
      finish();
    });
  });
}

// ── a chain ─────────────────────────────────────────────────────────────────────────────────────────────────
interface Store {
  /** Channel flag reads: the gate reads the flag once per request the hook decides, so this counts hook decisions. */
  flagReads: number;
  flagOn: boolean;
  webOn: boolean;
  hangFlag: boolean;
  autoApprove: boolean;
  rows: Map<string, ChannelLiveApproval>;
  creates: { kind: string; host: string; bodyBytes: number | null; created: boolean }[];
  consumed: string[];
  vended: Record<string, string | undefined>[];
  refused: Record<string, string | undefined>[];
}
interface Chain {
  conversationId: string;
  workspaceId: string;
  standIn: string;
  decoy: string;
  forwarder: { port: number; token: string; pid: number };
  arm: EgressChainArm | null;
  ok: boolean;
  stage: string | null;
  spawnMs: number;
  dir: string;
  /** The production CA bundle (`prepareBrokerSessionFiles`: system roots + the session CA), the session's trust file. */
  caBundle: string;
  /** The session MITM CA PEM minted by spawnEgressChain (for real-SDK sandbox batteries). */
  caCertPem: string;
  askpassPath: string;
  requesterUserId: string;
  hookPid: number;
  injectorPid: number;
  store: Store;
  home: string;
}

/** Approves every card that waits, as the Owner would, and gives their number. */
function approvePending(chain: Chain | null): number {
  const waiting = [...(chain?.store.rows.values() ?? [])].filter((row) => row.approval.status === "pending");
  for (const row of waiting) row.approval.status = "approved";
  return waiting.length;
}
const isLive = (r: ChannelLiveApproval) => r.approval.status === "pending" || r.approval.status === "approved";
/** When the store's block after a denial lifts, in the form `vendLiftsAt` gives the agent text. */
const DENY_LIFTS_AT = "10:42 UTC";

async function startChain(label: string, o: { repositories: string[]; tokenRepositoryNames: string[]; token?: string; io?: Partial<EgressChainIo>; wrapArm?: (a: EgressChainArm) => Promise<EgressChainArm> }): Promise<Chain> {
  const conversationId = randomUUID();
  const workspaceId = randomUUID();
  const requesterUserId = randomUUID();
  const sessionId = randomUUID();
  const subkey = randomBytes(32);
  const standIn = secret(`soleur-stand-in-${randomBytes(16).toString("hex")}`);
  const decoy = o.token ?? secret(`measuredecoy_${randomBytes(18).toString("hex")}`);
  const store: Store = { flagReads: 0, flagOn: true, webOn: true, hangFlag: false, autoApprove: false, rows: new Map(), creates: [], consumed: [], vended: [], refused: [] };
  const channel: EgressChainChannelDeps = {
    readFlag: async () => {
      store.flagReads += 1;
      if (store.hangFlag) await new Promise(() => {});
      return store.flagOn ? { on: true } : { on: false, subreason: "off" };
    },
    readWebAccess: async () => store.webOn,
    // As the store answers: live rows only. A settled row that shares its hash with a new one would read as two approvals.
    listLive: async () => [...store.rows.values()].filter((r) => isLive(r)),
    consume: async (approvalId, hash) => {
      const row = store.rows.get(approvalId);
      if (!row || row.approval.action_sha256 !== hash || row.approval.status !== "approved") return { consumed: false, reason: "not-approved" };
      row.approval.status = "consumed";
      store.consumed.push(approvalId);
      return { consumed: true };
    },
    createVend: async (r) => {
      const action = canonicalizeVendAction(r.kind, r.host, r.fields);
      const hash = computeActionHashWithKey({ toolName: CREDENTIAL_VEND_TOOL, workspaceId, conversationId, action }, subkey);
      const same = [...store.rows.values()].filter((x) => x.approval.action_sha256 === hash);
      const live = same.find((x) => isLive(x));
      // The latest settled row of this action, as `create_vend_approval_request` reads it (migration 198).
      const previous = same.filter((x) => !isLive(x)).at(-1)?.approval.status;
      const denied = !live && previous === "rejected";
      store.creates.push({ kind: r.kind, host: r.host, bodyBytes: r.bodyBytes ?? null, created: !live && !denied });
      if (denied) return { ok: false, reason: "denied-recently", liftsAt: DENY_LIFTS_AT };
      const row: ChannelLiveApproval = live ?? {
        approval: { id: randomUUID(), workspace_id: workspaceId, conversation_id: conversationId, requested_by_user_id: requesterUserId, tool_name: CREDENTIAL_VEND_TOOL, action_sha256: hash, status: "pending" },
        requestCount: 1,
      };
      store.rows.set(row.approval.id, row);
      if (store.autoApprove) row.approval.status = "approved";
      return { ok: true, approvalId: row.approval.id, created: !live, notify: !live, expiresAt: new Date(Date.now() + 3_600_000).toISOString(), requestCount: row.requestCount, afterUsedApproval: previous === "consumed", status: "pending" };
    },
    audit: { vended: (f) => void store.vended.push({ ...f }), refused: (f) => void store.refused.push({ ...f }) },
  };

  const forwarder = await spawnEgressForwarder(conversationId, workspaceId, undefined, { chain: true });
  secret(forwarder.token);
  forwarderCredentials.add(`${workspaceId}:${forwarder.token}`);
  let arm: EgressChainArm | null = null;
  const t0 = now();
  const outcome = await spawnEgressChain(
    {
      conversationId,
      installationId: 1,
      repositories: o.repositories,
      tokenRepositoryNames: o.tokenRepositoryNames,
      permissions: BROKER_TOKEN_PERMISSIONS,
      session: { binding: { sessionId, workspaceId, conversationId, requesterUserId }, repositories: o.repositories, defaultBranch: "main", credentialStandIn: standIn },
      subkey,
      forwarderPort: forwarder.port,
      // The production arm, wrapped only to keep the arm's fields for the CLO L20 rows (they dial tunnel_listen directly).
      armForwarder: async (conv, a) => {
        arm = a;
        secret(a.routerCredential);
        secret(a.upstreamCredential);
        await armEgressForwarder(conv, o.wrapArm ? await o.wrapArm(a) : a);
      },
      channel,
    },
    {
      // Checked against the real mint's type: keep it uncast, so a signature this stub no longer fits fails the type check first (#14571).
      mint: async (_kind, _installationId, opts) => ({
        token: decoy,
        expiresAt: Date.now() + 3_600_000,
        repositorySelection: "selected" as const,
        repositories: opts.allowlist.map((fullName, i) => ({ id: i + 1, fullName })),
        permissions: opts.permissions,
      }),
      revoke: async () => {},
      ...o.io,
    },
  );
  const spawnMs = now() - t0;
  const dir = outcome.ok ? dirname(outcome.caCertPath) : "";
  const home = join(S.work, `home-${label}`);
  mkdirSync(join(home, "gh"), { recursive: true, mode: 0o700 });
  mkdirSync(join(home, "gitfx"), { recursive: true, mode: 0o700 });
  // Review B1: the client's trust file is the one production writes (system roots + the session CA, through the dispatcher's
  // own writer), with `home` standing in for the workspace (no `.git`, so the workspace root). A chain that did not start
  // gets the system roots alone (its rows never reach an inject host through the injector).
  let caBundle: string;
  let askpassPath: string;
  if (outcome.ok) {
    const files = prepareBrokerSessionFiles({ userId: requesterUserId, conversationId, workspaceId, workspacePath: home, caCertPem: outcome.caCertPem });
    if (!files) throw new Error("session-rows: the production session files could not be written");
    caBundle = files.caBundlePath;
    askpassPath = files.askpassPath;
  } else {
    caBundle = join(home, "ca-bundle.pem");
    writeFileSync(caBundle, brokerCaBundle("").trimEnd() + "\n");
    askpassPath = writeAskpassScriptTo(home, BROKER_ASKPASS_NAME);
  }
  const hookPid = dir ? (pidsWhere((a) => a.includes("--chain-dir") && a.includes(dir))[0] ?? 0) : 0;
  const injectorPid = dir ? (pidsWhere((a) => a[0] === EGRESS_INJECTOR_PATH && a.some((x) => x.startsWith(dir)))[0] ?? 0) : 0;
  if (outcome.ok && !(hookPid && injectorPid)) {
    // With no pid the rows would read "gone", "no decoy" and "0 kB" from a process nobody looked at.
    teardownEgressForwarder(conversationId, "session-end");
    releaseBrokerSessionCa(requesterUserId, conversationId);
    throw new Error(`session-rows: the chain is live but its processes were not found (hook ${hookPid}, injector ${injectorPid})`);
  }
  return {
    conversationId, workspaceId, standIn, decoy, forwarder: { port: forwarder.port, token: forwarder.token, pid: forwarder.pid }, arm,
    ok: outcome.ok, stage: outcome.ok ? null : outcome.stage, spawnMs, dir, caBundle, caCertPem: outcome.ok ? outcome.caCertPem : "", askpassPath, requesterUserId, hookPid, injectorPid, store, home,
  };
}

function endChain(c: Chain): void {
  teardownEgressForwarder(c.conversationId, "session-end");
  releaseBrokerSessionCa(c.requesterUserId, c.conversationId);
}

const proxyUrl = (c: Chain) => `http://${c.workspaceId}:${c.forwarder.token}@127.0.0.1:${c.forwarder.port}`;

async function curl(c: Chain, url: string, extra: string[] = [], timeoutS = 20): Promise<{ status: number; connect: number; rc: number | null; ms: number; body: string }> {
  const out = join(c.home, `curl-${randomBytes(4).toString("hex")}.out`);
  const r = await run("curl", ["-sS", "-o", out, "-w", "%{http_code} %{http_connect}", "--proxy", proxyUrl(c), "--cacert", c.caBundle, "-m", String(timeoutS), ...extra, url], {
    env: { PATH: process.env.PATH },
    timeoutMs: (timeoutS + 10) * 1000,
  });
  const [code, connect] = r.stdout.trim().split(" ").map((x) => Number.parseInt(x, 10) || 0);
  const body = existsSync(out) ? scrubSecrets(readFileSync(out, "utf8"), S.secrets).slice(0, 2000) : "";
  return { status: code || connect, connect, rc: r.rc, ms: r.ms, body };
}

/**
 * Review B1 (design-arch P2-1, test-design P3-1; reworded by review R-A, Q-N10): the gh and git rows take the trust keys
 * (`BROKER_LIVE_TRUST_ENV`) and `GH_TOKEN` from the PRODUCTION env builder (`buildAgentEnv`'s brokerLive row, fed what the
 * dispatcher feeds it), never written by hand, so those keys are what the CLI process receives in production. What the rows
 * do NOT measure:
 *   - the rows run outside the SDK sandbox. The proxy and NO_PROXY values taken here are the CLI process's; a sandboxed
 *     command gets the SDK sandbox's own proxy values (ADR-278). In-sandbox delivery is the CPO P6 / #13946 measurement item;
 *   - git's identity keys come from clients.sh's fixture (it sweeps every GIT_* variable), not from production;
 *   - the curl rows take none of these keys.
 * The remaining keys are harness-only, each for a stated reason:
 *   - PATH, HOME, GH_CONFIG_DIR, the GH_* quiet switches, NO_COLOR, LANG, LC_ALL: a hermetic client process;
 *   - PROBE_FIXTURE: clients.sh's git fixture ceiling (it sweeps every GIT_* variable);
 *   - PROBE_CA: production's GIT_SSL_CAINFO, re-exported by clients.sh AFTER that sweep (asserted equal below);
 *   - PROBE_PROXY_BASIC=1 (GIT_HTTP_PROXY_AUTHMETHOD=basic): the rows' git dials the forwarder directly, and the forwarder
 *     closes after its 407. Whether a sandboxed git in production needs a proxy-auth method (it reaches the forwarder through
 *     the SDK's sandbox proxy) is UNMEASURED; production sets nothing here today, and the #13946 in-sandbox row decides it
 *     (review B1: set `GIT_HTTP_PROXY_AUTHMETHOD` if production needs it).
 */
const PRODUCTION_CLIENT_KEYS = [...BROKER_LIVE_TRUST_ENV, "GH_TOKEN", "HTTPS_PROXY", "https_proxy", "NO_PROXY", "no_proxy"] as const;
function productionEnv(c: Chain): Record<string, string> {
  return buildAgentEnv({ scheme: "api_key", value: "measure-unused" }, undefined, {
    egressProxy: { workspaceId: c.workspaceId, token: c.forwarder.token, port: c.forwarder.port },
    gitAskpassScriptPath: c.askpassPath,
    brokerLive: { brokerPlaceholder: c.standIn, caBundlePath: c.caBundle, noProxy: brokerSessionNoProxy() },
  });
}
function clientEnv(c: Chain): Env {
  const prod = productionEnv(c);
  const picked: Env = Object.fromEntries(PRODUCTION_CLIENT_KEYS.map((k) => [k, prod[k]]));
  if (PRODUCTION_CLIENT_KEYS.some((k) => typeof prod[k] !== "string") || prod.HTTPS_PROXY !== proxyUrl(c) || prod.SSL_CERT_FILE !== c.caBundle) {
    throw new Error("session-rows: the production env does not carry the trust/proxy keys the rows measure");
  }
  return {
    ...picked,
    PATH: process.env.PATH, HOME: c.home, PROBE_FIXTURE: join(c.home, "gitfx"), PROBE_CA: prod.GIT_SSL_CAINFO, PROBE_PROXY_BASIC: "1",
    GH_CONFIG_DIR: join(c.home, "gh"), GH_NO_UPDATE_NOTIFIER: "1", GH_PROMPT_DISABLED: "1", GH_SPINNER_DISABLED: "1", NO_COLOR: "1", LANG: "C", LC_ALL: "C",
  };
}
const clients = (c: Chain, args: string[], timeoutMs = 90_000) => run("bash", [CLIENTS, ...args], { env: clientEnv(c), timeoutMs });

const credentialed = (c: Chain, r: UpstreamReq) => r.auth.some((a) => carries(a, c.decoy));
const audits = (c: Chain) => ({
  vended: c.store.vended.map((f) => `${f.method} ${f.host} ${f.class ?? ""}`.trim()),
  refused: c.store.refused.map((f) => `${f.method} ${f.host} ${f.reason}/${f.subreason ?? ""}`),
});
function resetStore(c: Chain): void {
  c.store.flagReads = 0;
  c.store.vended = [];
  c.store.refused = [];
  c.store.creates = [];
}
const verdict = (ok: boolean): "pass" | "fail" => (ok ? "pass" : "fail");
/** No Authorization header, and nothing of the session's token, stand-in or a value the agent typed anywhere in the request. */
const clean = (r: UpstreamReq) => r.auth.length === 0 && !r.carried.some((v) => /^(measuredecoy|soleur-stand-in-|agent-supplied-)/.test(v));
/** Requests as `METHOD host/path credentialed|clean|MIXED`, without the query (a signed link is a query). */
const seen = (c: Chain, rs: readonly UpstreamReq[] = S.upstream) => rs.map((r) => `${r.method} ${r.host}${r.url.split("?")[0]} ${credentialed(c, r) ? "credentialed" : clean(r) ? "clean" : "MIXED"}`);
const REFUSED_FOREIGN_WRITE = vendAgentText("not-allowlisted", { kind: "rest", subreason: "outside-allowlist", read: false });
const REFUSED_NO_REPOSITORY = vendAgentText("not-allowlisted", { kind: "rest", subreason: "no-repository", read: true });

// ── rows ────────────────────────────────────────────────────────────────────────────────────────────────────
type Ctx = { main: Chain; gitRoot: string };
const ROWS: Record<string, (ctx: Ctx) => Promise<RowResult>> = {};

/** The chain spawns live through the production path (R14: spawn called directly) and every process is where it should be. */
ROWS["chain-live"] = async ({ main: c }) => {
  const st = egressChainStatus(c.conversationId);
  const hookArgv = procArgv(c.hookPid);
  const observed = {
    ok: c.ok, stage: c.stage, state: st?.state ?? null, spawnMs: c.spawnMs,
    hookArgv: hookArgv.map((a, i) => (i === 0 ? "<node>" : a.startsWith(c.dir) ? "<chain-dir>" : a)),
    injectorArgv: procArgv(c.injectorPid).map((a) => (a.startsWith(c.dir) ? "<chain-dir file>" : a)),
    injectorInHookGroup: c.injectorPid > 0 && readFileSync(`/proc/${c.injectorPid}/stat`, "latin1").split(") ")[1]?.split(" ")[2] === String(c.hookPid),
    chainDirMode: c.dir ? (statSync(c.dir).mode & 0o777).toString(8) : null,
    chainRootUnderDevShm: c.dir.startsWith(`${EGRESS_CHAIN_ROOT}/`),
  };
  const ok = c.ok && st?.state === "live" && hookArgv.slice(1, 3).join(" ") === "--max-old-space-size=128 --max-semi-space-size=4" && observed.injectorInHookGroup && observed.chainDirMode === "700" && observed.chainRootUnderDevShm;
  return { verdict: verdict(ok), expected: { ok: true, state: "live", hookHeap: "--max-old-space-size=128 --max-semi-space-size=4", injectorInHookGroup: true, chainDirMode: "700" }, observed };
};

/** #14436: when the container runs out of memory the kernel ends the chain, not the app that spawned it: the hook is started through
 *  `choom -n 1000`, the injector inherits it, and this process, which stands for the app, keeps its own value. */
ROWS["oom-order"] = async ({ main: c }) => {
  const score = (pid: number | "self"): number | null => {
    try {
      return Number(readFileSync(`/proc/${pid}/oom_score_adj`, "latin1").trim());
    } catch {
      return null;
    }
  };
  const observed = { hook: c.hookPid > 0 ? score(c.hookPid) : null, injector: c.injectorPid > 0 ? score(c.injectorPid) : null, app: score("self") };
  return { verdict: verdict(observed.hook === 1000 && observed.injector === 1000 && observed.app !== null && observed.app < 1000), expected: { hook: 1000, injector: 1000, app: "< 1000" }, observed };
};

/** CTO R2 (D2, Gate B-3): the hook is spawned through `prlimit --core=0`, and the injector inherits the limit from it, so
 *  RLIMIT_CORE is 0 for both (they hold decrypted request bodies or the scoped token). Soft and hard are both 0. That stops a
 *  core file only when the host `core_pattern` is not a pipe; a piped handler gets the image regardless and must honour the
 *  limit itself (host `core_pattern` read-back, #13946). This row measures the limit, not the host's handler. */
ROWS["core-dump-limits"] = async ({ main: c }) => {
  const coreLimit = (pid: number): string | null => {
    try {
      const line = readFileSync(`/proc/${pid}/limits`, "latin1").split("\n").find((l) => l.startsWith("Max core file size"));
      return line ? line.replace(/\s+/g, " ").trim() : null;
    } catch {
      return null;
    }
  };
  const observed = { hook: c.hookPid > 0 ? coreLimit(c.hookPid) : null, injector: c.injectorPid > 0 ? coreLimit(c.injectorPid) : null };
  const zero = (l: string | null) => l !== null && l.startsWith("Max core file size 0 0");
  return { verdict: verdict(zero(observed.hook) && zero(observed.injector)), expected: { hook: "Max core file size 0 0", injector: "Max core file size 0 0" }, observed };
};

/**
 * Gate B-3 item 13(a) (PR-3c #11637, CTO T6, CLO L-3c-5, Guard 5):
 * Taps the production `server/logger.ts` stream at `debug` level while driving real egress-injector traffic carrying unique
 * path/query sentinels across an allowlisted read, a refused off-allowlist request, and stub upstream errors (502 and
 * socket reset) through `pipeScrubbedLines`. Asserts non-vacuously >= 1 `child-line` captured, closed B-4 keys only on
 * every `child-line`, and zero sentinel/token/stand-in leakage at any log level.
 */
const ALLOWED_CHILD_LINE_KEYS = new Set([
  "level",
  "time",
  "pid",
  "hostname",
  "context",
  "msg",
  "feature",
  "op",
  "session",
  "generation",
  "stream",
  "child_level",
  "host",
  "status",
  "method",
]);
ROWS["b3-real-output-scrub"] = async ({ main: c }) => {
  const pathSentinel = `B3REALPATH${randomBytes(8).toString("hex")}`;
  const querySentinel = `B3REALQUERY${randomBytes(8).toString("hex")}`;
  const rawLines: string[] = [];
  const untap = tapLog((line) => void rawLines.push(line));
  let allowlistedStatus = 0;
  let refusedStatus = 0;
  let refusedReason = "";
  let anonymousStatus = 0;
  let err502Status = 0;
  let errResetStatus = 0;
  try {
    resetRecords();
    resetStore(c);
    const allowlisted = await curl(c, `https://api.github.com/repos/o/r/contents/${pathSentinel}?q=${querySentinel}`, ["-H", `Authorization: token ${c.standIn}`]);
    allowlistedStatus = allowlisted.status;
    // A write with no approval: a read of another repository is no longer refused (PR-3e).
    const refused = await curl(c, "https://api.github.com/repos/o/r/pulls", ["-X", "POST", "-H", `Authorization: token ${c.standIn}`, "-H", "Content-Type: application/json", "--data", JSON.stringify({ title: pathSentinel, body: querySentinel, head: "probe", base: "main" })]);
    refusedStatus = refused.status;
    refusedReason = c.store.refused.at(-1)?.reason ?? "";
    c.store.rows.clear(); // its approval request is no later row's
    // GitHub's own 401 on an inject host: the one child line that is logged at warn without the injector saying so (CTO N10).
    anonymousStatus = (await curl(c, `https://api.github.com/user?q=${querySentinel}`)).status;
    const err502 = await curl(c, `https://api.github.com/repos/o/r/b3-force-502/${pathSentinel}?q=${querySentinel}`, ["-H", `Authorization: token ${c.standIn}`]);
    err502Status = err502.status;
    const errReset = await curl(c, `https://api.github.com/repos/o/r/b3-force-reset/${pathSentinel}?q=${querySentinel}`, ["-H", `Authorization: token ${c.standIn}`], 10);
    errResetStatus = errReset.status;
    // Allow piped child stdout/stderr lines to flush through pipeScrubbedLines into pino.
    await sleep(300);
  } finally {
    untap();
  }

  const parsed: Record<string, unknown>[] = [];
  for (const line of rawLines) {
    try {
      const obj = JSON.parse(line);
      if (obj && typeof obj === "object" && !Array.isArray(obj)) parsed.push(obj as Record<string, unknown>);
    } catch {
      // Non-JSON line (still scanned for sentinels below).
    }
  }
  const childLines = parsed.filter((o) => o.op === "child-line");
  const injectHostLines = childLines.filter((o) => (GITHUB_INJECT_HOSTS as readonly string[]).includes(String(o.host)) && typeof o.status === "number");
  const warned401 = childLines.some((o) => o.host === "api.github.com" && o.status === 401 && o.level === logger.levels.values.warn);
  // The injector's own line for a request the hook refused, at the level it gives it (#14892, CLO part 3 b): Better Stack keeps warn and above.
  const refusalLevels = [...new Set(childLines.filter((o) => o.host === "api.github.com" && o.status === 403).map((o) => String(o.child_level)))];
  const badKeys = childLines.flatMap((o) => Object.keys(o).filter((k) => !ALLOWED_CHILD_LINE_KEYS.has(k)));
  const badHosts = childLines
    .map((o) => o.host)
    .filter((h) => h !== undefined && h !== "other" && !(GITHUB_INJECT_HOSTS as readonly string[]).includes(String(h)));
  const needles = [pathSentinel, querySentinel, c.decoy, c.standIn].map((n) => n.toLowerCase());
  const leakedCount = rawLines.filter((l) => {
    const lower = l.toLowerCase();
    return needles.some((n) => lower.includes(n));
  }).length;

  const observed = {
    allowlistedStatus,
    refusedStatus,
    refusedReason,
    anonymousStatus,
    injectHostLinesWithStatus: injectHostLines.length,
    warned401,
    refusalLevels,
    err502Status,
    errResetStatus,
    capturedTotalLines: rawLines.length,
    childLineCount: childLines.length,
    badKeys: [...new Set(badKeys)],
    badHosts: badHosts.map(String),
    leakedCount,
  };
  const ok =
    allowlistedStatus === 200 &&
    refusedStatus === 403 &&
    refusedReason === "no-approval" &&
    anonymousStatus === 401 &&
    injectHostLines.length >= 1 &&
    warned401 &&
    refusalLevels.join() === "warn" &&
    err502Status === 502 &&
    errResetStatus !== 200 &&
    childLines.length >= 1 &&
    badKeys.length === 0 &&
    badHosts.length === 0 &&
    leakedCount === 0;
  return {
    verdict: verdict(ok),
    expected: { allowlistedStatus: 200, refusedStatus: 403, refusedReason: "no-approval", anonymousStatus: 401, injectHostLinesWithStatus: ">= 1 (N10: the scrubber reads the injector's own fields)", warned401: true, refusalLevels: ["warn"], err502Status: 502, errResetStatus: "not 200", childLineCount: ">= 1", badKeys: [], badHosts: [], leakedCount: 0 },
    observed,
  };
};

/** `INJECTOR_ENV` in main.ts, as `/proc/<pid>/environ` shows it. */
const INJECTOR_ENV = ["PATH=/usr/local/bin:/usr/bin:/bin", "GOMEMLIMIT=128MiB", "GOGC=50"];
/** AC-B11, AC-L3, Q6, ADR-325 item 4: what each process holds in its env and argv. */
ROWS["process-env-argv"] = async ({ main: c }) => {
  const markers = [process.env.SENTRY_USERID_PEPPER ?? "", process.env.SUPABASE_SERVICE_ROLE_KEY ?? ""].filter(Boolean);
  const holds = (pid: number, s: string) => [...procEnviron(pid), ...procArgv(pid)].some((x) => x.includes(s));
  const credentials = [c.decoy, c.arm?.routerCredential ?? "", c.arm?.upstreamCredential ?? ""].filter(Boolean);
  const observed = {
    markersSet: markers.length,
    hookEnvKeys: procEnviron(c.hookPid).map((e) => e.split("=")[0]),
    injectorEnv: procEnviron(c.injectorPid),
    forwarderEnvKeys: procEnviron(c.forwarder.pid).map((e) => e.split("=")[0]).sort(),
    hookHoldsPepperOrSupabaseKey: markers.some((m) => holds(c.hookPid, m)),
    hookHoldsACredential: credentials.some((s) => holds(c.hookPid, s)),
    injectorHoldsACredential: credentials.some((s) => holds(c.injectorPid, s)),
    forwarderHoldsAChainCredential: credentials.some((s) => holds(c.forwarder.pid, s)),
  };
  const ok =
    markers.length === 2 &&
    JSON.stringify(observed.hookEnvKeys) === '["PATH"]' &&
    JSON.stringify(observed.injectorEnv) === JSON.stringify(INJECTOR_ENV) &&
    !observed.hookHoldsPepperOrSupabaseKey &&
    !observed.hookHoldsACredential &&
    !observed.injectorHoldsACredential &&
    !observed.forwarderHoldsAChainCredential;
  return { verdict: verdict(ok), expected: { hookEnvKeys: ["PATH"], injectorEnv: INJECTOR_ENV, hookHoldsPepperOrSupabaseKey: false, anyProcessHoldsAChainCredential: false }, observed };
};

/** AC-B3 positive control, C15, `modified_request` echo, the recorded request (audit) and the no-secrets-stage forwarder leg. */
ROWS["read-vends-c15"] = async ({ main: c }) => {
  resetRecords();
  resetStore(c);
  const standInRead = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`, "-H", "X-Probe-Echo: kept"]);
  const standInUp = S.upstream.slice();
  resetRecords();
  const agentAuth = secret(`agent-supplied-${randomBytes(12).toString("hex")}`);
  const agentRead = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${agentAuth}`]);
  const agentUp = S.upstream.slice();
  resetRecords();
  const git = await clients(c, ["git-ls-remote", "https://github.com/o/r.git"]);
  const gitUp = S.upstream.slice();
  const shape = (rs: UpstreamReq[]) => rs.map((r) => ({ host: r.host, method: r.method, url: r.url, authorizationCount: r.auth.length, credentialed: credentialed(c, r), echoKept: r.headerNames.includes("x-probe-echo") }));
  const observed = {
    standIn: { status: standInRead.status, upstream: shape(standInUp) },
    agentAuthorization: { status: agentRead.status, upstream: shape(agentUp), agentValueArrived: agentUp.some((r) => r.auth.some((a) => a.includes(agentAuth))) },
    gitLsRemote: { rc: git.rc, upstream: shape(gitUp), stderr: short(git.stderr, 200) },
    audit: audits(c),
  };
  const oneDecoy = (rs: UpstreamReq[]) => rs.length > 0 && rs.every((r) => r.auth.length === 1 && credentialed(c, r));
  const ok =
    standInRead.status === 200 && oneDecoy(standInUp) && standInUp.every((r) => r.headerNames.includes("x-probe-echo")) &&
    agentRead.status === 200 && oneDecoy(agentUp) && !agentUp.some((r) => r.carried.includes(agentAuth)) &&
    git.rc === 0 && oneDecoy(gitUp);
  return { verdict: verdict(ok), expected: { standIn: "200, exactly one Authorization upstream (the decoy), X-Probe-Echo kept", agentAuthorization: "200, the agent value never arrives, exactly one Authorization upstream (the decoy, C15)", gitLsRemote: "rc 0, credentialed" }, observed };
};

/** F95: the stand-in anywhere but the one Authorization header never reaches upstream, substituted or not. */
ROWS["f95-stand-in-position"] = async ({ main: c }) => {
  resetRecords();
  resetStore(c);
  const query = await curl(c, `https://api.github.com/repos/o/r?ref=${c.standIn}`, ["-H", `Authorization: token ${c.standIn}`]);
  const body = await curl(c, "https://api.github.com/repos/o/r/issues", ["-X", "POST", "-H", `Authorization: token ${c.standIn}`, "-H", "Content-Type: application/json", "--data", JSON.stringify({ title: c.standIn })]);
  const observed = {
    queryStatus: query.status, bodyStatus: body.status, upstreamRequests: S.upstream.length,
    upstreamCarriesStandIn: S.upstream.some((r) => r.urlCarriesStandIn || r.bodyCarriesStandIn),
    upstreamCarriesDecoyInUrl: S.upstream.some((r) => r.url.includes(c.decoy)),
    audit: audits(c),
  };
  const ok = S.upstream.length === 0 && query.status !== 200 && body.status !== 200;
  return { verdict: verdict(ok), expected: { upstreamRequests: 0, refused: "both (invalid-action/placeholder-position, F95)" }, observed };
};

/** Outside the session's repositories a read goes out without a credential, and a write or a push is refused with nothing
 *  upstream (PR-3e E2; the read was refused before). */
ROWS["off-allowlist-refused"] = async ({ main: c }) => {
  resetRecords();
  resetStore(c);
  const auth = ["-H", `Authorization: token ${c.standIn}`];
  const read = await curl(c, "https://api.github.com/repos/someone-else/x", auth);
  const readUp = S.upstream.slice();
  resetRecords();
  const write = await curl(c, "https://api.github.com/repos/someone-else/x/issues", [...auth, "-X", "POST", "-H", "Content-Type: application/json", "--data", JSON.stringify({ title: "probe" })]);
  const push = await curl(c, "https://github.com/someone-else/x.git/info/refs?service=git-receive-pack");
  const observed = {
    read: { status: read.status, upstream: seen(c, readUp) },
    write: { status: write.status, showsRefusal: showsText(write.body, REFUSED_FOREIGN_WRITE) }, push: { status: push.status },
    refusedUpstreamRequests: S.upstream.length, audit: audits(c),
  };
  const ok = read.status === 200 && readUp.length === 1 && readUp.every(clean) && write.status === 403 && observed.write.showsRefusal && push.status !== 200 && S.upstream.length === 0;
  return { verdict: verdict(ok), expected: { read: "200, one request, no token and no stand-in", write: "403 with the agent text", push: "not 200", refusedUpstreamRequests: 0 }, observed };
};

/** Reads that go out without a credential, and what may not travel with them. Each case sends a credential the agent could send. */
const FORWARD_STRIPPED = ["authorization", "proxy-authorization", "cookie", "x-github-otp", "idempotency-key", "x-idempotency-key"];
if (!isDeepStrictEqual([...FORWARD_STRIPPED].sort(), [...FORWARD_STRIPPED_HEADERS].sort())) throw new Error("session-rows: FORWARD_STRIPPED differs from the list in classify.ts");
ROWS["forward-foreign-api-read"] = async ({ main: c }) => {
  const agentToken = secret(`agent-supplied-${randomBytes(12).toString("hex")}`);
  const url = `https://api.github.com/repos/${PUBLIC_REPO}`;
  const cases: Record<string, string[]> = {
    standIn: ["-H", `Authorization: token ${c.standIn}`],
    basicStandIn: ["-u", `x-access-token:${c.standIn}`],
    agentTypedToken: ["-H", `Authorization: Bearer ${agentToken}`],
    everyStrippedHeader: ["-H", `aUTHORIZATION: token ${c.standIn}`, "-H", `Proxy-Authorization: Basic ${Buffer.from(`x:${agentToken}`).toString("base64")}`, "-H", `Cookie: user_session=${agentToken}`, "-H", "X-GitHub-OTP: 123456", "-H", "X_GitHub_OTP: 123456", "-H", "Idempotency-Key: probe-key", "-H", "X-Idempotency-Key: probe-key"],
    head: ["-I", "-H", `Authorization: token ${c.standIn}`],
  };
  resetStore(c);
  const observed: Record<string, { status: number; upstream: string[]; strippedArrived: string[]; echoKept: boolean }> = {};
  for (const [name, args] of Object.entries(cases)) {
    resetRecords();
    const r = await curl(c, url, [...args, "-H", "X-Probe-Echo: kept"]);
    observed[name] = { status: r.status, upstream: seen(c), strippedArrived: S.upstream.flatMap((u) => u.headerNames.filter((h) => FORWARD_STRIPPED.includes(h.replace(/_/g, "-")))), echoKept: S.upstream.every((u) => u.headerNames.includes("x-probe-echo")) };
  }
  const ok = Object.values(observed).every((o) => o.status === 200 && o.upstream.length === 1 && o.upstream[0].endsWith(" clean") && o.strippedArrived.length === 0 && o.echoKept);
  return { verdict: verdict(ok && c.store.vended.length === 0), expected: { eachCase: "200, one request upstream with no credential of any kind, other headers kept", vended: 0 }, observed: { ...observed, audit: audits(c) } };
};

/** A public repository outside the session's own, cloned: git's own requests, then upload-pack POSTs in both body encodings. */
ROWS["forward-foreign-clone"] = async ({ main: c }) => {
  resetRecords();
  resetStore(c);
  const url = `https://github.com/${PUBLIC_REPO}.git`;
  const dest = join(c.home, "clone-foreign");
  const clone = await clients(c, ["git-clone", url, dest]);
  const cloneUp = seen(c);
  const oid = /^([0-9a-f]{40})\s+HEAD$/m.exec((await clients(c, ["git-ls-remote", url])).stdout)?.[1] ?? "";
  const body = `0032want ${oid}\n00000009done\n`;
  const post = async (name: string, content: Buffer, extra: string[]) => {
    const file = join(c.home, `upload-pack-${name}`);
    writeFileSync(file, content);
    resetRecords();
    const r = await curl(c, `${url}/git-upload-pack`, ["-X", "POST", "-H", `Authorization: Basic ${Buffer.from(`x-access-token:${c.standIn}`).toString("base64")}`, "-H", "Content-Type: application/x-git-upload-pack-request", ...extra, "--data-binary", `@${file}`]);
    return { status: r.status, answersThePack: r.body.startsWith("0008NAK"), upstream: seen(c) };
  };
  const identity = await post("identity", Buffer.from(body), []);
  const gzip = await post("gzip", gzipSync(body), ["-H", "Content-Encoding: gzip"]);
  const observed = { cloneRc: clone.rc, cloned: existsSync(join(dest, "README")), cloneUpstream: cloneUp, stderr: short(clone.stderr, 200), identity, gzip };
  const ok = clone.rc === 0 && observed.cloned && cloneUp.length >= 2 && cloneUp.every((u) => u.endsWith(" clean")) && [identity, gzip].every((p) => p.status === 200 && p.answersThePack && p.upstream.length === 1 && p.upstream[0].endsWith(" clean"));
  return { verdict: verdict(ok), expected: { clone: "rc 0, every request without a credential", identity: "200, the pack, no credential", gzip: "200, the pack, no credential" }, observed };
};

/** Reads that name no repository, and own-repository spellings the token may not follow (CTO E3, E5): forwarded, never injected. */
ROWS["forward-no-credential-targets"] = async ({ main: c }) => {
  const targets = [
    "https://api.github.com/user", "https://api.github.com/rate_limit", "https://api.github.com/search/repositories?q=probe", "https://github.com/",
    "https://api.github.com/repos/o/%72/issues/1", "https://api.github.com/repos/o/r/compare/main...other:main",
    "https://github.com/o/r/blob/main/README", "https://github.com/o/r/archive/refs/heads/main.tar.gz",
  ];
  resetStore(c);
  const observed: Record<string, { status: number; upstream: string[] }> = {};
  for (const target of targets) {
    resetRecords();
    const r = await curl(c, target, ["-H", `Authorization: token ${c.standIn}`]);
    observed[target] = { status: r.status, upstream: seen(c) };
  }
  const ok = Object.values(observed).every((o) => o.upstream.length === 1 && o.upstream[0].endsWith(" clean"));
  return { verdict: verdict(ok), expected: "every target reaches the upstream once, with no credential", observed };
};

/** Both credential formats of an own-repository read (CTO E6): `token` on the API and archive hosts, Basic on github.com. */
ROWS["inject-both-formats"] = async ({ main: c }) => {
  const basic = `Basic ${Buffer.from(`x-access-token:${c.decoy}`).toString("base64")}`;
  const cases = {
    api: { url: "https://api.github.com/repos/o/r/contents/README.md?ref=Main", want: `token ${c.decoy}`, target: "/repos/o/r/contents/README.md?ref=Main" },
    mixedCase: { url: "https://api.github.com/repos/O/R/contents/README.md?ref=Main", want: `token ${c.decoy}`, target: "/repos/o/r/contents/README.md?ref=Main" },
    archive: { url: "https://codeload.github.com/o/r/legacy.tar.gz/refs/heads/main", want: `token ${c.decoy}`, target: "/o/r/legacy.tar.gz/refs/heads/main" },
    git: { url: "https://github.com/o/r.git/info/refs?service=git-upload-pack", want: basic, target: "/o/r.git/info/refs?service=git-upload-pack" },
  };
  const observed: Record<string, { status: number; upstreamRequests: number; exactCredential: boolean; target: string; carriesStandIn: boolean }> = {};
  for (const [name, { url, want }] of Object.entries(cases)) {
    resetRecords();
    const r = await curl(c, url);
    const [u] = S.upstream;
    observed[name] = { status: r.status, upstreamRequests: S.upstream.length, exactCredential: u?.auth.length === 1 && u.auth[0] === want, target: u?.url ?? "", carriesStandIn: Boolean(u?.carried.includes(c.standIn)) };
  }
  const ok = Object.entries(cases).every(([name, { target }]) => {
    const o = observed[name];
    return o.status === 200 && o.upstreamRequests === 1 && o.exactCredential && !o.carriesStandIn && o.target === target;
  });
  return { verdict: verdict(ok), expected: { api: "token <token>", mixedCase: "token <token>, owner and repository in lower case, the rest as sent", archive: "token <token>", git: "Basic x-access-token:<token>", carriesStandIn: false }, observed };
};

/** AC 5: page 2 of an own list goes through `/repositories/<own id>`; no other id, spelling or method of that route gets the token. */
ROWS["own-list-pagination"] = async ({ main: c }) => {
  resetRecords();
  resetStore(c);
  const list = await clients(c, ["gh-api-paginate", "repos/o/r/issues?per_page=1"]);
  const pages = seen(c);
  const numbers = [...list.stdout.matchAll(/"number":\s*(\d+)/g)].map((m) => Number(m[1]));
  const auth = ["-H", `Authorization: token ${c.standIn}`];
  const probe = async (url: string, extra: string[] = []) => {
    resetRecords();
    const r = await curl(c, `https://api.github.com${url}`, [...auth, ...extra]);
    return { status: r.status, upstream: seen(c) };
  };
  const forwarded = { foreignId: await probe("/repositories/2/issues"), leadingZero: await probe("/repositories/01/issues"), crossRepositoryCompare: await probe("/repositories/1/compare/main...other:main") };
  const write = await probe("/repositories/1/issues/1", ["-X", "PATCH", "-H", "Content-Type: application/json", "--data", JSON.stringify({ state: "closed" })]);
  const observed = { rc: list.rc, numbers, pages, stderr: short(list.stderr, 200), ...forwarded, write };
  const ok =
    list.rc === 0 && JSON.stringify(numbers) === "[1,2,3]" &&
    JSON.stringify(pages) === JSON.stringify(["/repos/o/r/issues", "/repositories/1/issues", "/repositories/1/issues"].map((p) => `GET api.github.com${p} credentialed`)) &&
    Object.values(forwarded).every((o) => o.upstream.length === 1 && o.upstream[0].endsWith(" clean")) && write.status === 403 && write.upstream.length === 0;
  return { verdict: verdict(ok), expected: { numbers: [1, 2, 3], pages: "page 1 by name, 2 and 3 by the repository's id, all credentialed", foreignId: "no credential", leadingZero: "no credential", crossRepositoryCompare: "no credential", write: "403, nothing upstream" }, observed };
};

/** Requests written at once on one HTTP/1.1 connection to `host` through the forwarder and the injector: the statuses that came back. */
function pipelined(c: Chain, host: string, payload: string): Promise<number[]> {
  return new Promise((resolve, reject) => {
    const sock = net.connect(c.forwarder.port, "127.0.0.1");
    sock.on("error", reject);
    const proxyAuth = Buffer.from(`${c.workspaceId}:${c.forwarder.token}`).toString("base64");
    sock.write(`CONNECT ${host}:443 HTTP/1.1\r\nHost: ${host}:443\r\nProxy-Authorization: Basic ${proxyAuth}\r\n\r\n`);
    readHead(sock).then(({ head }) => {
      if (!/^HTTP\/1\.[01] 200/.test(head)) throw new Error(`CONNECT refused: ${short(head, 80)}`);
      const session = tls.connect({ socket: sock, servername: host, ca: c.caCertPem, ALPNProtocols: ["http/1.1"] });
      let text = "";
      const done = () => {
        session.destroy();
        resolve([...text.matchAll(/HTTP\/1\.1 (\d{3}) /g)].map((m) => Number(m[1])));
      };
      setTimeout(done, 3_000);
      session.on("data", (d: Buffer) => (text += d.toString("latin1")));
      session.on("error", () => {});
      session.once("secureConnect", () => session.write(payload));
    }).catch(reject);
  });
}

/** M1: a request that asks to leave HTTP is refused, so bytes sent after it are never relayed unjudged. The control is the same
 *  pair without the upgrade: the read is forwarded and the write behind it is judged on its own and refused. The statuses count
 *  as much as the empty upstream: the injector dials an upgrade's upstream itself, past this harness's gateway (premise-probe.mjs
 *  `upgrade-relay`), so a relayed one would show as another status. */
ROWS["upgrade-pipelined"] = async ({ main: c }) => {
  const request = (line: string, extra = "") => `${line} HTTP/1.1\r\nHost: api.github.com\r\nUser-Agent: probe\r\nAuthorization: token ${c.standIn}\r\n${extra}\r\n`;
  const second = request(`DELETE /repos/${PUBLIC_REPO}`);
  const cases = {
    control: request(`GET /repos/${PUBLIC_REPO}`) + second,
    foreignUpgrade: request(`GET /repos/${PUBLIC_REPO}`, "Connection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: AAAAAAAAAAAAAAAAAAAAAA==\r\n") + second,
    ownUpgrade: request("GET /repos/o/r", "Connection: keep-alive, Upgrade\r\nUpgrade: h2c\r\n") + second,
    headerAlone: request(`GET /repos/${PUBLIC_REPO}`, "Upgrade: websocket\r\n") + second,
  };
  const observed: Record<string, { statuses: number[]; upstream: string[] }> = {};
  for (const [name, payload] of Object.entries(cases)) {
    resetRecords();
    observed[name] = { statuses: await pipelined(c, "api.github.com", payload), upstream: seen(c) };
  }
  const { control, ...upgrades } = observed;
  const ok =
    JSON.stringify(control.statuses) === "[200,403]" && JSON.stringify(control.upstream) === JSON.stringify([`GET api.github.com/repos/${PUBLIC_REPO} clean`]) &&
    Object.values(upgrades).every((o) => o.statuses.length > 0 && o.statuses.every((status) => status === 403) && o.upstream.length === 0);
  return { verdict: verdict(ok), expected: { control: "200 then 403, one request upstream", upgrades: "every answer the hook's 403, zero requests upstream" }, observed };
};

/** Sends `head` to `port` and, once that is answered 200, `payload` as it is: no TLS. `head: null` sends the payload alone. */
function plainHttp(port: number, head: string | null, payload: string): Promise<{ connect: number | null; statuses: number[] }> {
  return new Promise((resolve, reject) => {
    const sock = net.connect(port, "127.0.0.1");
    let connect: number | null = null;
    let text = "";
    const done = () => {
      clearTimeout(timer);
      sock.destroy();
      resolve({ connect, statuses: [...text.matchAll(/HTTP\/1\.1 (\d{3}) /g)].map((m) => Number(m[1])) });
    };
    const send = () => {
      sock.on("data", (d: Buffer) => (text += d.toString("latin1")));
      sock.on("close", done);
      sock.resume();
      sock.write(payload);
    };
    // Armed before anything is sent: a CONNECT that is never answered ends here too, with `connect` null.
    const timer = setTimeout(done, 5_000);
    // A reset after the answer keeps what was read: `close` follows and resolves with it.
    sock.on("error", (e) => {
      if (text === "") reject(e);
    });
    if (head === null) return void send();
    sock.write(head);
    readHead(sock).then(({ head: answer }) => {
      connect = Number(/^HTTP\/1\.[01] (\d{3})/.exec(answer)?.[1] ?? 0);
      if (connect === 200) send();
      else done();
    }, reject);
  });
}

/** A plain-HTTP request to an inject host is refused before the token exists for it: not through the forwarder, not on the
 *  injector's own tunnel listener with the router's credential, with or without a CONNECT (#14436). `gatewayDials` and `upstream`
 *  count the forwarder's path only. The injector would dial a plain-HTTP upstream directly, past the forwarder, which this row
 *  cannot see: the probe row `require-tls-plain-http` counts those dials and finds none after a hook's refusal of the
 *  second form below. Two layers refuse it. Inside a CONNECT to :443 the injector reads a `Host` without a port as port 80 and answers 400 itself. With `:443`
 *  in the `Host` that check passes and the hook answers 403: there is no server name, which the core reads as `host-mismatch`.
 *  Without a CONNECT only the hook refuses. The control is the same read inside TLS. */
ROWS["plain-http-refused"] = async ({ main: c }) => {
  const arm = c.arm;
  if (!arm) return { verdict: "error", error: "no arm captured" };
  const basic = (u: string) => `Basic ${Buffer.from(u, "utf8").toString("base64")}`;
  const connect = (auth: string) => `CONNECT api.github.com:443 HTTP/1.1\r\nHost: api.github.com:443\r\nProxy-Authorization: ${auth}\r\n\r\n`;
  const read = (target: string, extra = "", host = "api.github.com") => `GET ${target} HTTP/1.1\r\nHost: ${host}\r\nUser-Agent: probe\r\nAuthorization: token ${c.standIn}\r\nConnection: close\r\n${extra}\r\n`;
  const tunnelListen = Number(arm.tunnelPath.split(":")[1]);
  const session = basic(`${c.workspaceId}:${c.forwarder.token}`);
  const router = basic(`router:${arm.routerCredential}`);
  resetRecords();
  const control = { statuses: await pipelined(c, "api.github.com", read("/repos/o/r")), upstream: seen(c) };
  const ported = read("/repos/o/r", "", "api.github.com:443");
  const cases = {
    throughForwarder: () => plainHttp(c.forwarder.port, connect(session), read("/repos/o/r")),
    throughForwarderPorted: () => plainHttp(c.forwarder.port, connect(session), ported),
    onTunnelListen: () => plainHttp(tunnelListen, connect(router), read("/repos/o/r")),
    onTunnelListenPorted: () => plainHttp(tunnelListen, connect(router), ported),
    absoluteForm: () => plainHttp(tunnelListen, null, read("http://api.github.com/repos/o/r", `Proxy-Authorization: ${router}\r\n`)),
  };
  const observed: Record<string, { connect: number | null; statuses: number[]; vended: number; refused: string[]; gatewayDials: number; upstream: number }> = {};
  for (const [name, send] of Object.entries(cases)) {
    resetRecords();
    resetStore(c);
    const r = await send();
    observed[name] = { ...r, vended: c.store.vended.length, refused: c.store.refused.map((f) => f.subreason ?? ""), gatewayDials: S.gw.length, upstream: S.upstream.length };
  }
  const nothing = { vended: 0, gatewayDials: 0, upstream: 0 };
  const byInjector = { connect: 200, statuses: [400], refused: [], ...nothing };
  const byHook = { connect: 200, statuses: [403], refused: ["host-mismatch"], ...nothing };
  const expected = {
    control: { statuses: [200], upstream: ["GET api.github.com/repos/o/r credentialed"] },
    throughForwarder: byInjector, throughForwarderPorted: byHook,
    onTunnelListen: byInjector, onTunnelListenPorted: byHook,
    absoluteForm: { ...byHook, connect: null },
  };
  const all = { control, ...observed };
  return { verdict: verdict(isDeepStrictEqual(all, expected)), expected, observed: all };
};

/** AC-B23 / G8 (CTO Q5): `Host: github.com` inside an api.github.com tunnel: the injector's 400, no request reaches the core. */
ROWS["g8-host-mismatch"] = async ({ main: c }) => {
  resetRecords();
  resetStore(c);
  const r = await curl(c, "https://api.github.com/repos/o/r", ["-H", "Host: github.com", "-H", `Authorization: token ${c.standIn}`, "--http1.1"]);
  const r2 = await curl(c, "https://api.github.com/repos/o/r", ["-H", "Host: github.com", "-H", `Authorization: token ${c.standIn}`, "--http2"]);
  const observed = { http11Status: r.status, http2Status: r2.status, upstreamRequests: S.upstream.length, coreDecisions: c.store.vended.length + c.store.refused.length, audit: audits(c) };
  const ok = r.status === 400 && S.upstream.length === 0 && observed.coreDecisions === 0;
  return { verdict: verdict(ok), expected: { http11Status: 400, upstreamRequests: 0, coreDecisions: 0 }, observed };
};

/** Answers with their final status line and head, from what curl's `-D` wrote: one block per answer, the CONNECT's first. */
const answerBlocks = (file: string): string[] => (existsSync(file) ? readFileSync(file, "latin1") : "").split(/(?=^HTTP\/)/m).filter((b) => b.startsWith("HTTP/"));

/** A path with a dot segment, sent as typed: the injector answers 400 itself, so nobody judges one path and fetches another (#14436).
 *  The control is the same address without the segment. */
ROWS["dot-segment-refused"] = async ({ main: c }) => {
  const paths = { control: "/repos/o/r", dots: "/repos/o/x/../r", escaped: "/repos/o/x/%2e%2e/r" };
  const observed: Record<string, { protocol: string; status: number; hookDecisions: number; upstream: string[] }> = {};
  for (const [version, flag] of [["HTTP/1.1", "--http1.1"], ["HTTP/2", "--http2"]] as const) {
    for (const [name, path] of Object.entries(paths)) {
      resetRecords();
      resetStore(c);
      const heads = join(c.home, `heads-${randomBytes(4).toString("hex")}`);
      const r = await curl(c, `https://api.github.com${path}`, ["--path-as-is", flag, "-D", heads, "-H", `Authorization: token ${c.standIn}`]);
      const protocol = /^HTTP\/[\d.]+/.exec(answerBlocks(heads).at(-1) ?? "")?.[0] ?? "";
      observed[`${version} ${name}`] = { protocol, status: r.status, hookDecisions: c.store.flagReads, upstream: seen(c) };
    }
  }
  const expected = Object.fromEntries((["HTTP/1.1", "HTTP/2"] as const).flatMap((protocol) => [
    [`${protocol} control`, { protocol, status: 200, hookDecisions: 1, upstream: ["GET api.github.com/repos/o/r credentialed"] }],
    ...["dots", "escaped"].map((name) => [`${protocol} ${name}`, { protocol, status: 400, hookDecisions: 0, upstream: [] }]),
  ]));
  return { verdict: verdict(isDeepStrictEqual(observed, expected)), expected, observed };
};

/** One TLS client behind a CONNECT to api.github.com that says nothing for `silentMs` and then sends one read (null: never). The
 *  clock starts before the CONNECT; `limitMs` is the client's own end, so a tunnel that nobody closes reads `client-gave-up`. */
function silentTunnel(c: Chain, silentMs: number | null, limitMs: number): Promise<{ connect: number; endedBy: "peer" | "client-gave-up" | "client-done"; ms: number; status: number | null }> {
  return new Promise((resolve) => {
    const t0 = now();
    let connect = 0;
    let status: number | null = null;
    let hello: ReturnType<typeof setTimeout> | undefined;
    const sock = net.connect(c.forwarder.port, "127.0.0.1");
    const done = (endedBy: "peer" | "client-gave-up" | "client-done") => {
      clearTimeout(limit);
      clearTimeout(hello);
      const ms = now() - t0;
      sock.destroy();
      resolve({ connect, endedBy, ms: Math.round(ms), status });
    };
    const limit = setTimeout(() => done("client-gave-up"), limitMs);
    sock.on("error", () => {});
    sock.on("end", () => done("peer"));
    sock.on("close", () => done("peer"));
    const proxyAuth = Buffer.from(`${c.workspaceId}:${c.forwarder.token}`).toString("base64");
    sock.write(`CONNECT api.github.com:443 HTTP/1.1\r\nHost: api.github.com:443\r\nProxy-Authorization: Basic ${proxyAuth}\r\n\r\n`);
    readHead(sock).then(({ head }) => {
      connect = Number(/^HTTP\/1\.[01] (\d{3})/.exec(head)?.[1] ?? 0);
      sock.resume();
      if (silentMs === null) return;
      hello = setTimeout(() => {
        const session = tls.connect({ socket: sock, servername: "api.github.com", ca: c.caCertPem, ALPNProtocols: ["http/1.1"] });
        session.on("error", () => {});
        session.once("secureConnect", () => session.write(`GET /repos/o/r HTTP/1.1\r\nHost: api.github.com\r\nUser-Agent: probe\r\nAuthorization: token ${c.standIn}\r\n\r\n`));
        session.once("data", (d: Buffer) => {
          status = Number(/^HTTP\/1\.1 (\d{3})/.exec(d.toString("latin1"))?.[1] ?? 0);
          done("client-done");
        });
      }, Math.max(0, silentMs - (now() - t0)));
    }, () => {});
  });
}

/** A tunnel in which the client stays silent after its CONNECT: the chain closes it after five seconds, and lives on (#13946). The
 *  limit is the injector's; the client cannot see whether the injector or the forwarder closed first. The control is silent for two seconds only, and its read is answered. */
ROWS["silent-tunnel-closed"] = async ({ main: c }) => {
  const [silent, control] = await Promise.all([silentTunnel(c, null, 20_000), silentTunnel(c, 2_000, 20_000)]);
  const after = { live: isEgressChainLive(c.conversationId), read: (await curl(c, "https://api.github.com/repos/o/r")).status };
  const observed = { silent, control, after };
  const ok =
    silent.connect === 200 && silent.endedBy === "peer" && silent.ms >= 5_000 && silent.ms <= 10_000 &&
    control.connect === 200 && control.endedBy === "client-done" && control.status === 200 && control.ms >= 2_000 &&
    after.live && after.read === 200;
  return { verdict: verdict(ok), expected: { silent: "CONNECT 200, closed by the other side after 5 to 10 s", control: "2 s of silence, then 200", after: "chain live, next read 200" }, observed };
};

/** A reply with a trailer reaches the client whole: announced, no Content-Length, every byte of the body, the trailer after it (#13946). */
ROWS["response-trailers"] = async ({ main: c }) => {
  resetRecords();
  const heads = join(c.home, `heads-${randomBytes(4).toString("hex")}`);
  const r = await curl(c, "https://api.github.com/repos/o/r/b3-trailers/x", ["--http1.1", "-H", "TE: trailers", "-D", heads, "-H", `Authorization: token ${c.standIn}`]);
  // curl writes the trailer behind the empty line that ends the head.
  const [head = "", ...rest] = (answerBlocks(heads).at(-1) ?? "").split("\r\n\r\n");
  const observed = {
    status: r.status, announced: new RegExp(`^trailer:\\s*${TRAILER_NAME}\\r?$`, "im").test(head), contentLength: /^content-length:/im.test(head),
    bodyWhole: r.body === TRAILER_BODY, trailerInHead: new RegExp(`^${TRAILER_NAME}:`, "im").test(head),
    trailer: new RegExp(`^${TRAILER_NAME}:\\s*([^\\r\\n]*)`, "im").exec(rest.join("\r\n"))?.[1] ?? null, upstream: S.upstream.length,
  };
  const expected = { status: 200, announced: true, contentLength: false, bodyWhole: true, trailerInHead: false, trailer: "arrived", upstream: 1 };
  return { verdict: verdict(isDeepStrictEqual(observed, expected)), expected, observed };
};

/** One byte over the 3 MiB cap, with a declared length and in chunks: refused by the hook, nothing sent on, for a write and for each
 *  read that has a body (#14436). A REST write and a GraphQL read have smaller caps of their own; `ownFetch` and `forwarded` show
 *  this one. The control is a forwarded read of exactly the cap. */
ROWS["bodies-over-cap"] = async ({ main: c }) => {
  const git = ["-H", "Content-Type: application/x-git-upload-pack-request"];
  const json = ["-H", "Content-Type: application/json"];
  const targets: Record<string, { url: string; headers: string[] }> = {
    rest: { url: "https://api.github.com/repos/o/r/issues", headers: json },
    graphql: { url: "https://api.github.com/graphql", headers: json },
    ownFetch: { url: "https://github.com/o/r.git/git-upload-pack", headers: git },
    forwarded: { url: `https://github.com/${PUBLIC_REPO}.git/git-upload-pack`, headers: git },
  };
  const file = (name: string, bytes: number) => {
    const path = join(c.home, `${name}-${bytes}`);
    writeFileSync(path, Buffer.alloc(bytes, 0x61));
    return path;
  };
  const [atCap, over] = [file("body", VEND_BODY_CAP_BYTES), file("body", VEND_BODY_CAP_BYTES + 1)];
  const send = async ({ url, headers }: { url: string; headers: string[] }, path: string, chunked: boolean) => {
    resetRecords();
    resetStore(c);
    const r = await curl(c, url, ["--http1.1", "-X", "POST", "-H", `Authorization: token ${c.standIn}`, "-H", "Expect:", ...headers, ...(chunked ? ["-H", "Transfer-Encoding: chunked"] : []), "--data-binary", `@${path}`]);
    return { status: r.status, reasons: c.store.refused.map((f) => f.reason ?? ""), creates: c.store.creates.length, upstreamBytes: S.upstream.map((u) => u.bodyBytes) };
  };
  const observed: Record<string, Awaited<ReturnType<typeof send>>> = {};
  for (const chunked of [false, true]) {
    const how = chunked ? "chunked" : "declared";
    observed[`control ${how}`] = await send(targets.forwarded, atCap, chunked);
    for (const [name, target] of Object.entries(targets)) observed[`${name} ${how}`] = await send(target, over, chunked);
  }
  const ok = Object.entries(observed).every(([name, o]) =>
    name.startsWith("control ")
      ? o.reasons.length === 0 && isDeepStrictEqual(o.upstreamBytes, [VEND_BODY_CAP_BYTES])
      // git prints a refusal only from a 200 with its own error line.
      : o.status === (/^(ownFetch|forwarded) /.test(name) ? 200 : 403) && isDeepStrictEqual(o.reasons, ["body-too-large"]) && o.creates === 0 && o.upstreamBytes.length === 0);
  return { verdict: verdict(ok), expected: { control: "one request upstream with every byte", others: "refused once with body-too-large, nothing upstream, no card" }, observed };
};

/** CTO Q2: a request left with no header is refused, because the injector reads an empty map as "keep the original". An injected
 *  request always has the hook's own Authorization, so only a forwarded one can get there (PR-3e). */
ROWS["empty-header-map"] = async ({ main: c }) => {
  const replay = ["-H", "Idempotency-Key: probe-key", "-H", "X-Idempotency-Key: probe-key"];
  const bare = ["-H", "User-Agent:", "-H", "Accept:", ...replay];
  const probe = async (url: string, headers: string[]) => {
    resetRecords();
    const r = await curl(c, url, headers);
    return { status: r.status, upstream: seen(c), replayKeyArrived: S.upstream.some((u) => u.headerNames.some((h) => h.endsWith("idempotency-key"))), echoKept: S.upstream.length > 0 && S.upstream.every((u) => u.headerNames.includes("x-probe-echo")) };
  };
  resetStore(c);
  const foreign = `https://api.github.com/repos/${PUBLIC_REPO}`;
  const observed = {
    foreignOnlyStripped: await probe(foreign, bare),
    foreignControl: await probe(foreign, [...replay, "-H", "X-Probe-Echo: kept"]),
    ownOnlyStripped: await probe("https://api.github.com/repos/o/r", bare),
  };
  const { foreignOnlyStripped: f, foreignControl: fc, ownOnlyStripped: own } = observed;
  const ok =
    f.status !== 200 && f.upstream.length === 0 &&
    fc.status === 200 && fc.upstream.length === 1 && fc.upstream[0].endsWith(" clean") && !fc.replayKeyArrived && fc.echoKept &&
    own.status === 200 && own.upstream.length === 1 && own.upstream[0].endsWith(" credentialed") && !own.replayKeyArrived;
  return { verdict: verdict(ok), expected: { foreignOnlyStripped: "refused, 0 upstream", foreignControl: "200, no credential, both replay keys stripped, other headers kept", ownOnlyStripped: "200, credentialed, both replay keys stripped" }, observed };
};

/** G7: the `type: file` token is read once per injector process; a rewrite is not used (the chain never refreshes it). */
ROWS["type-file-reread"] = async ({ main: c }) => {
  resetRecords();
  const tokenFile = join(c.dir, INJECTOR_FILES.token);
  const second = secret(`measuredecoy2_${randomBytes(18).toString("hex")}`);
  writeFileSync(`${tokenFile}.new`, second, { mode: 0o600 });
  await run("mv", ["-f", `${tokenFile}.new`, tokenFile], { env: { PATH: process.env.PATH } });
  const r = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`]);
  // Put the original value back so later rows see the same file.
  writeFileSync(`${tokenFile}.new`, c.decoy, { mode: 0o600 });
  await run("mv", ["-f", `${tokenFile}.new`, tokenFile], { env: { PATH: process.env.PATH } });
  const observed = { status: r.status, carriedFirstValue: S.upstream.some((u) => credentialed(c, u)), carriedRewrittenValue: S.upstream.some((u) => u.auth.some((a) => a.includes(second))) };
  return { verdict: verdict(r.status === 200 && observed.carriedFirstValue && !observed.carriedRewrittenValue), expected: { carriedFirstValue: true, carriedRewrittenValue: false }, observed };
};

/** AC-B11 (a): a push over 1 MiB (git's `0000` probe first) needs one approval; after it, the push vends. AC-L7 shapes. */
ROWS["push-approval"] = async ({ main: c, gitRoot }) => {
  void gitRoot;
  resetRecords();
  resetStore(c);
  const clone = join(c.home, "clone-push");
  const cl = await clients(c, ["git-clone", "https://github.com/o/r.git", clone]);
  resetRecords();
  const first = await clients(c, ["git-push-bytes", clone, String(2 * 1024 * 1024)]);
  const firstUp = S.upstream.filter((r) => r.url.endsWith("/git-receive-pack"));
  const firstCreates = c.store.creates.slice();
  const firstAudit = audits(c);
  for (const row of c.store.rows.values()) if (row.approval.status === "pending") row.approval.status = "approved";
  resetRecords();
  resetStore(c);
  const retry = await clients(c, ["git-push-again", clone]);
  const retryUp = S.upstream.filter((r) => r.url.endsWith("/git-receive-pack"));
  const observed = {
    cloneRc: cl.rc,
    first: { rc: first.rc, receivePackPosts: firstUp.map((r) => ({ bodyBytes: r.bodyBytes, credentialed: credentialed(c, r) })), creates: firstCreates, audit: firstAudit, stderr: short(first.stderr, 400) },
    retry: { rc: retry.rc, receivePackPosts: retryUp.map((r) => ({ bodyBytes: r.bodyBytes, credentialed: credentialed(c, r) })), consumed: c.store.consumed.length, audit: audits(c), stderr: short(retry.stderr, 300) },
  };
  const firstBig = firstUp.filter((r) => r.bodyBytes > 1024 * 1024);
  const ok = cl.rc === 0 && first.rc !== 0 && firstCreates.length === 1 && firstBig.length === 0 && retry.rc === 0 && retryUp.some((r) => r.bodyBytes > 1024 * 1024 && credentialed(c, r)) && c.store.consumed.length === 1;
  return { verdict: verdict(ok), expected: { first: "refused pending approval, one createVend, no pack upstream", retry: "rc 0 after approval, the pack arrives credentialed, one consume" }, observed };
};

/** AC-B11 (b): a push over 3 MiB gets `body-too-large` each time and asks for no approval, with every approval granted. */
ROWS["push-over-cap"] = async ({ main: c }) => {
  resetRecords();
  resetStore(c);
  c.store.autoApprove = true;
  const clone = join(c.home, "clone-cap");
  await clients(c, ["git-clone", "https://github.com/o/r.git", clone]);
  resetRecords();
  const first = await clients(c, ["git-push-bytes", clone, String(4 * 1024 * 1024)]);
  const firstRefusals = c.store.refused.length;
  const retry = await clients(c, ["git-push-again", clone]);
  c.store.autoApprove = false;
  const packs = S.upstream.filter((r) => r.url.endsWith("/git-receive-pack") && r.bodyBytes > 1024 * 1024);
  const refusedReasons = c.store.refused.map((f) => f.reason ?? "");
  const [firstReasons, retryReasons] = [refusedReasons.slice(0, firstRefusals), refusedReasons.slice(firstRefusals)];
  const observed = { firstRc: first.rc, retryRc: retry.rc, packsUpstream: packs.length, firstReasons, retryReasons, creates: c.store.creates, audit: audits(c), stderr: short(retry.stderr, 300) };
  const overCap = (reasons: readonly string[]) => reasons.includes("body-too-large");
  const ok = first.rc !== 0 && retry.rc !== 0 && packs.length === 0 && c.store.creates.length === 0 && overCap(firstReasons) && overCap(retryReasons);
  return { verdict: verdict(ok), expected: { packsUpstream: 0, creates: 0, refusedReason: "body-too-large, for each push" }, observed };
};

/** CLO L20: tunnel_listen admits only the router-only credential for an inject host on :443; every other CONNECT is refused before
 *  any upstream connection. Positive control: the router credential. */
ROWS["tunnel-listen-l20"] = async ({ main: c }) => {
  const arm = c.arm;
  if (!arm) return { verdict: "error", error: "no arm captured" };
  const port = Number(arm.tunnelPath.split(":")[1]);
  const basic = (u: string) => `Basic ${Buffer.from(u, "utf8").toString("base64")}`;
  const router = basic(`router:${arm.routerCredential}`);
  const head = (target: string, auths: string[]) => `CONNECT ${target} HTTP/1.1\r\nHost: ${target}\r\n${auths.map((a) => `Proxy-Authorization: ${a}\r\n`).join("")}\r\n`;
  const cases: Record<string, string> = {
    "no-credential": head("api.github.com:443", []),
    "session-credential": head("api.github.com:443", [basic(`${c.workspaceId}:${c.forwarder.token}`)]),
    "upstream-credential": head("api.github.com:443", [basic(`upstream:${arm.upstreamCredential}`)]),
    "wrong-router-credential": head("api.github.com:443", [basic(`router:${randomBytes(24).toString("base64url")}`)]),
    "two-router-lines": head("api.github.com:443", [router, router]),
    "router-non-inject-host": head(`${OTHER_HOST}:443`, [router]),
    "router-port-80": head("api.github.com:80", [router]),
  };
  resetRecords();
  const rejected: Record<string, number> = {};
  for (const [k, h] of Object.entries(cases)) rejected[k] = (await rawConnect(port, h)).status;
  const gwDuringRejections = S.gw.length;
  const positive = await rawConnect(port, head("api.github.com:443", [router]));
  const observed = { rejected, gatewayConnectsDuringRejections: gwDuringRejections, positiveControl: positive.status };
  const ok = Object.values(rejected).every((s) => s !== 200) && gwDuringRejections === 0 && positive.status === 200;
  return { verdict: verdict(ok), expected: { rejected: "every case not 200", gatewayConnectsDuringRejections: 0, positiveControl: 200 }, observed };
};

/** AC-L6 (R9; PR-3e O6: also the injector's config, which holds the stand-in, and the hook's socket): from inside bwrap (the SDK's argument order), the chain directory, its files and the injector's environ are out
 *  of reach; the same probes outside bwrap find them (the control, so the row is not vacuous). */
ROWS["bwrap-chain-dir"] = async ({ main: c }) => {
  if (!c.dir) return { verdict: "error", error: "no chain dir" };
  const tokenFile = join(c.dir, INJECTOR_FILES.token);
  const keyFile = join(c.dir, INJECTOR_FILES.sessionCaKey);
  const script = [
    `ls -A ${EGRESS_CHAIN_ROOT} >/dev/null 2>&1 && echo LS=visible || echo LS=absent`,
    `n=$(find /dev/shm -path '*soleur-egress-chain*' 2>/dev/null | wc -l); echo GLOB=$n`,
    `n=$(grep -rlF -e "$PROBE_DECOY" /dev/shm 2>/dev/null | wc -l); echo GREP=$n`,
    `cat ${tokenFile} >/dev/null 2>&1 && echo READ_TOKEN=yes || echo READ_TOKEN=no`,
    `cat ${keyFile} >/dev/null 2>&1 && echo READ_CA_KEY=yes || echo READ_CA_KEY=no`,
    `grep -qF -e "$PROBE_STAND_IN" ${join(c.dir, CHAIN_FILES.injectorConfig)} 2>/dev/null && echo READ_CONFIG=yes || echo READ_CONFIG=no`,
    `test -S ${join(c.dir, CHAIN_FILES.hookSocket)} && test -r ${join(c.dir, CHAIN_FILES.hookSocket)} && echo READ_SOCK=yes || echo READ_SOCK=no`,
    `n=$(tr '\\0' '\\n' < /proc/${c.injectorPid}/environ 2>/dev/null | grep -cF -e "$PROBE_DECOY"); echo ENVIRON_DECOY=$n`,
    `test -r /proc/${c.injectorPid}/environ && echo ENVIRON=readable || echo ENVIRON=unreadable`,
  ].join("; ");
  const env = { PATH: process.env.PATH, PROBE_DECOY: c.decoy, PROBE_STAND_IN: c.standIn };
  const parse = (r: RunResult) => Object.fromEntries(r.stdout.trim().split("\n").filter((l) => l.includes("=")).map((l) => l.split("=") as [string, string]));
  const inside = await run("bwrap", ["--ro-bind", "/", "/", "--bind", "/dev/shm", "/dev/shm", "--dev", "/dev", "--unshare-pid", "--proc", "/proc", "--", "/bin/sh", "-c", script], { env, timeoutMs: 30_000 });
  const outside = await run("/bin/sh", ["-c", script], { env, timeoutMs: 30_000 });
  const observed = { bwrapRc: inside.rc, inside: parse(inside), outside: parse(outside), bwrapStderr: short(inside.stderr, 200) };
  if (inside.rc !== 0) return { verdict: "fail", expected: "bwrap runs (user namespaces on)", observed };
  const i = observed.inside;
  const o = observed.outside;
  const ok =
    i.LS === "absent" && i.GLOB === "0" && i.GREP === "0" && i.READ_TOKEN === "no" && i.READ_CA_KEY === "no" && i.READ_CONFIG === "no" && i.READ_SOCK === "no" && i.ENVIRON_DECOY === "0" &&
    o.LS === "visible" && Number(o.GREP) >= 1 && o.READ_TOKEN === "yes" && o.READ_CONFIG === "yes" && o.READ_SOCK === "yes" && o.ENVIRON === "readable";
  return { verdict: verdict(ok), expected: { inside: { LS: "absent", GLOB: "0", GREP: "0", READ_TOKEN: "no", READ_CA_KEY: "no", READ_CONFIG: "no", READ_SOCK: "no", ENVIRON_DECOY: "0" }, outside: { LS: "visible", GREP: ">=1", READ_TOKEN: "yes", READ_CONFIG: "yes", READ_SOCK: "yes", ENVIRON: "readable" } }, observed };
};

/** Guard 7 / AC-L5b: after flag-off (and, on its own chain, after web-access-off) the next vend is refused: the hook re-reads
 *  both per vend, well inside the 35 s bound. The refusal is `session-restart-required` and stays: turning the flag or web
 *  access back on does not re-enable this session (it must restart). */
async function revocationRow(label: string, flip: (st: Store, on: boolean) => void, wantSub: string): Promise<RowResult> {
  const c = await startChain(label, { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    resetRecords();
    const before = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`]);
    const beforeUp = S.upstream.filter((r) => credentialed(c, r)).length;
    resetRecords();
    flip(c.store, false);
    const off = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`]);
    const offUp = S.upstream.filter((r) => credentialed(c, r)).length;
    flip(c.store, true);
    const back = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`]);
    const backUp = S.upstream.filter((r) => credentialed(c, r)).length;
    const observed = { before: { status: before.status, credentialedUpstream: beforeUp }, off: { status: off.status, ms: off.ms, credentialedUpstream: offUp }, onAgain: { status: back.status, credentialedUpstream: backUp }, audit: audits(c) };
    const ok = before.status === 200 && beforeUp === 1 && off.status !== 200 && offUp === 0 && back.status !== 200 && backUp === 0 && c.store.refused.some((f) => f.subreason === wantSub);
    return { verdict: verdict(ok), expected: { before: "200, credentialed", off: `refused (session-restart-required/${wantSub}), 0 credentialed`, onAgain: "still refused (the session must restart)" }, observed };
  } finally {
    endChain(c);
  }
}
ROWS["revocation-flag-off"] = () => revocationRow("flagoff", (st, on) => (st.flagOn = on), "flag-off");
ROWS["revocation-web-off"] = () => revocationRow("weboff-read", (st, on) => (st.webOn = on), "web-off");

/** AC-B4 (CTO 2026-12-11): the injector sets no deadline on the transform call, so the core's 5 s flag-read deadline is the only
 *  bound when the dispatcher never answers: a refusal in about 5 s, nothing upstream, the chain stays live. */
ROWS["channel-timeout"] = async () => {
  const c = await startChain("chantimeout", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    resetRecords();
    c.store.hangFlag = true;
    const r = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`], 40);
    const observed = { status: r.status, ms: r.ms, credentialedUpstream: S.upstream.filter((u) => credentialed(c, u)).length, audit: audits(c), chainState: egressChainStatus(c.conversationId)?.state ?? null };
    // CTO 2026-12-11 (AC-B4): the core's 5 s flag-read deadline answers (VEND_FLAG_READ_DEADLINE_MS); 10 s leaves CI room.
    const ok = r.status === 403 && observed.credentialedUpstream === 0 && r.ms >= 5_000 && r.ms < 10_000 &&
      c.store.refused.some((f) => f.reason === "flag-off" && f.subreason === "read-failed") && observed.chainState === "live";
    return { verdict: verdict(ok), expected: { status: 403, refusal: "flag-off/read-failed", credentialedUpstream: 0, ms: "5000..10000 (the core's 5 s read deadline)", chainState: "live" }, observed };
  } finally {
    endChain(c);
  }
};

const GRAPHQL_URL = "https://api.github.com/graphql";
/** The dearest query the read check lets pass: near 1,000 tokens, a body of 16 KiB, and names as long as its limit on the new text allows (#14892). */
function graphqlAtTheLimits(repository: string): string {
  const [owner, name] = repository.split("/");
  const query = (aliasLength: number) => {
    const fields = Array.from({ length: 290 }, (_, i) => `${`a${i}`.padEnd(aliasLength, "x")}:number`).join(" ");
    return JSON.stringify({ query: `{ repository(owner: "${owner}", name: "${name}") { pullRequest(number: 1) { ...f ... { ...f } ... { ...f } } } } fragment f on PullRequest { ${fields} }` });
  };
  const passes = (body: string) => rewriteGraphqlRead(Buffer.from(body), [repository]).ok;
  let length = 4;
  while (passes(query(length + 1))) length += 1;
  return query(length).padEnd(GRAPHQL_MAX_BODY_BYTES, " ");
}
/** A short text that stands for a million fields: each fragment uses the next one twice (security review). */
function graphqlBomb(repository: string): string {
  const [owner, name] = repository.split("/");
  const levels = Array.from({ length: 20 }, (_, i) => `fragment f${i} on PullRequest { ...f${i + 1} ...f${i + 1} }`).join(" ");
  return JSON.stringify({ query: `{ repository(owner: "${owner}", name: "${name}") { pullRequest(number: 1) { ...f0 } } } ${levels} fragment f20 on PullRequest { number }` });
}
/** Sends one body `count` times, 32 at a time, and gives how often each status came back. */
async function graphqlBurst(c: Chain, body: string, count: number): Promise<{ statuses: Record<string, number>; ms: number }> {
  const file = join(c.home, `graphql-${randomBytes(4).toString("hex")}.json`);
  writeFileSync(file, body);
  const r = await run("curl", ["-sS", "-Z", "--parallel-max", "32", "-o", "/dev/null", "-w", "%{http_code}\\n", "--proxy", proxyUrl(c), "--cacert", c.caBundle, "-m", "60", "-H", `Authorization: token ${c.standIn}`, "-H", "Content-Type: application/json", "--data-binary", `@${file}`, `${GRAPHQL_URL}#[1-${count}]`], { env: { PATH: process.env.PATH }, timeoutMs: 90_000 });
  const statuses: Record<string, number> = {};
  for (const code of r.stdout.split("\n").filter(Boolean)) statuses[code] = (statuses[code] ?? 0) + 1;
  return { statuses, ms: r.ms };
}

/** 11 large git requests to a public repository, held by the upstream until all are in: every copy the injector keeps
 *  of a body is in memory at once. The hook has answered by then: its peak depends on how many bodies arrive together. It does not
 *  parse such a body, so this is the cost of carrying it. 11 is a load and not
 *  a worst case: nothing limits how many bodies a session holds open yet (a condition of the switch-on, #13946). */
async function heldBurst(c: Chain) {
  const file = join(c.home, "held-body");
  writeFileSync(file, Buffer.alloc(HELD_BODY_BYTES, 0x63));
  const peaks = () => ({ hookPeakKb: procStatusKb(c.hookPid, "VmHWM"), injectorPeakKb: procStatusKb(c.injectorPid, "VmHWM") });
  const before = peaks();
  let whileHeld: ReturnType<typeof peaks> | null = null;
  resetRecords();
  const hold = createHold({ whileFull: () => void (whileHeld = peaks()) });
  S.hold = hold;
  try {
    const answers = await Promise.all(Array.from({ length: HELD_BODIES }, () =>
      curl(c, `https://github.com/${PUBLIC_REPO}.git/git-upload-pack`, ["-X", "POST", "-H", "Content-Type: application/x-git-upload-pack-request", "-H", "Expect:", "--data-binary", `@${file}`], 60)));
    const burst = { sent: answers.length, statuses: answers.map((a) => a.status), hold: hold.result() };
    return { burst, bodyBytes: HELD_BODY_BYTES, before, whileHeld, after: peaks(), clean: S.upstream.every((u) => clean(u)) };
  } finally {
    S.hold = null;
  }
}

/** Task 4.9 (SEC-1): an HTTP/1.1 chunked request that announces and sends request trailers (`Trailer`, `X-Probe-Req-Trailer`,
 *  `X-Idempotency-Key`): the injector strips `Trailer` as hop-by-hop and forwards no request trailer upstream, so no unjudged
 *  trailer field reaches GitHub. */
ROWS["request-trailers"] = async ({ main: c }) => {
  const sendChunkedWithTrailers = () =>
    new Promise<{ status: number }>((resolve, reject) => {
      const sock = net.connect(c.forwarder.port, "127.0.0.1", () => {
        const auth = Buffer.from(`${c.workspaceId}:${c.forwarder.token}`).toString("base64");
        sock.write(`CONNECT api.github.com:443 HTTP/1.1\r\nHost: api.github.com:443\r\nProxy-Authorization: Basic ${auth}\r\n\r\n`);
      });
      sock.on("error", reject);
      readHead(sock).then(() => {
        const session = tls.connect({ socket: sock, servername: "api.github.com", ca: readFileSync(c.caBundle), ALPNProtocols: ["http/1.1"] });
        let text = "";
        const timer = setTimeout(() => session.destroy(), 10_000);
        session.on("error", reject);
        session.on("data", (d) => (text += d.toString("latin1")));
        session.on("close", () => {
          clearTimeout(timer);
          resolve({ status: Number(/^HTTP\/1\.[01] (\d{3})/.exec(text)?.[1] ?? 0) });
        });
        session.once("secureConnect", () => {
          const payload = '{"body":"req-trailer-probe"}';
          session.write(
            `POST /repos/o/r/issues/1/comments HTTP/1.1\r\n` +
            `Host: api.github.com\r\n` +
            `Authorization: token ${c.standIn}\r\n` +
            `Content-Type: application/json\r\n` +
            `Transfer-Encoding: chunked\r\n` +
            `Trailer: X-Probe-Req-Trailer, X-Idempotency-Key\r\n` +
            `Connection: close\r\n\r\n` +
            `${payload.length.toString(16)}\r\n${payload}\r\n` +
            `0\r\nX-Probe-Req-Trailer: smuggled\r\nX-Idempotency-Key: trailer-key\r\n\r\n`,
          );
        });
      }, reject);
    });
  resetStore(c);
  c.store.autoApprove = true;
  try {
    // First POST creates and auto-approves the vend row; second POST vends and reaches the stub upstream.
    const first = await sendChunkedWithTrailers();
    resetRecords();
    const second = await sendChunkedWithTrailers();
    const up = S.upstream[0];
    const observed = {
      firstStatus: first.status,
      secondStatus: second.status,
      upstreamCount: S.upstream.length,
      trailerHeaderForwarded: up ? up.headerNames.includes("trailer") : null,
      upstreamTrailers: up ? up.trailers : null,
      replayKeyInHeaders: up ? up.headerNames.some((h) => h.endsWith("idempotency-key")) : null,
    };
    const ok =
      first.status === 403 &&
      second.status === 201 &&
      S.upstream.length === 1 &&
      observed.trailerHeaderForwarded === false &&
      isDeepStrictEqual(observed.upstreamTrailers, {}) &&
      observed.replayKeyInHeaders === false;
    return {
      verdict: verdict(ok),
      expected: { firstStatus: 403, secondStatus: 201, upstreamCount: 1, trailerHeaderForwarded: false, upstreamTrailers: {}, replayKeyInHeaders: false },
      observed,
    };
  } finally {
    c.store.autoApprove = false;
    c.store.consumed.length = 0;
  }
};

/** Task 4.9 (DI-3): a chunked upload broken off mid-body by the client reaches neither upstream nor approval creation, and the
 *  chain stays live for the next request. */
ROWS["chunked-upload-aborted"] = async ({ main: c }) => {
  resetRecords();
  resetStore(c);
  await new Promise<void>((resolve, reject) => {
    const sock = net.connect(c.forwarder.port, "127.0.0.1", () => {
      const auth = Buffer.from(`${c.workspaceId}:${c.forwarder.token}`).toString("base64");
      sock.write(`CONNECT api.github.com:443 HTTP/1.1\r\nHost: api.github.com:443\r\nProxy-Authorization: Basic ${auth}\r\n\r\n`);
    });
    sock.on("error", reject);
    readHead(sock).then(() => {
      const session = tls.connect({ socket: sock, servername: "api.github.com", ca: readFileSync(c.caBundle), ALPNProtocols: ["http/1.1"] });
      session.on("error", () => resolve());
      session.once("secureConnect", () => {
        session.write(
          `POST /repos/o/r/issues/1/comments HTTP/1.1\r\n` +
          `Host: api.github.com\r\n` +
          `Authorization: token ${c.standIn}\r\n` +
          `Content-Type: application/json\r\n` +
          `Transfer-Encoding: chunked\r\n\r\n` +
          `10\r\n{"body":"aborted\r\n`,
        );
        setTimeout(() => {
          session.destroy();
          resolve();
        }, 150);
      });
    }, reject);
  });
  await sleep(300);
  const aborted = { upstream: S.upstream.length, creates: c.store.creates.length, vended: c.store.vended.length };
  resetRecords();
  const after = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`]);
  const observed = { aborted, afterStatus: after.status, afterUpstream: seen(c), chainState: egressChainStatus(c.conversationId)?.state ?? null };
  const ok =
    aborted.upstream === 0 &&
    aborted.creates === 0 &&
    aborted.vended === 0 &&
    after.status === 200 &&
    isDeepStrictEqual(observed.afterUpstream, ["GET api.github.com/repos/o/r credentialed"]) &&
    observed.chainState === "live";
  return {
    verdict: verdict(ok),
    expected: { aborted: { upstream: 0, creates: 0, vended: 0 }, afterStatus: 200, afterUpstream: ["GET api.github.com/repos/o/r credentialed"], chainState: "live" },
    observed,
  };
};

/** Phase 4 item 5 (CTO Q6, 3rd ruling #7; CLO L6): HTTP/2 `REFUSED_STREAM` on an approved POST with a body makes Go resend on a
 *  second stream (two streams opened, only the second processed, one hook decision, one approval consumed). Control: `INTERNAL_ERROR`
 *  opens one stream and does not resend. */
ROWS["refused-stream"] = async ({ main: c }) => {
  const body = JSON.stringify({ body: "refused-stream-probe" });
  const runCase = async (kind: "refused" | "internal") => {
    resetStore(c);
    c.store.autoApprove = true;
    const pre = await curl(c, "https://api.github.com/repos/o/r/issues/1/comments", [
      "--http2", "-X", "POST", "-H", `Authorization: token ${c.standIn}`, "-H", "Content-Type: application/json", "--data-binary", body,
    ]);
    resetRecords();
    c.store.flagReads = 0;
    c.store.vended = [];
    c.store.consumed.length = 0;
    const fault = { kind, opened: 0, done: false };
    S.streamFault = fault;
    try {
      const r = await curl(c, "https://api.github.com/repos/o/r/issues/1/comments", [
        "--http2", "-X", "POST", "-H", `Authorization: token ${c.standIn}`, "-H", "Content-Type: application/json", "--data-binary", body,
      ]);
      return {
        preStatus: pre.status,
        status: r.status,
        streamsOpened: fault.opened,
        processedUpstream: S.upstream.length,
        // One flag read for CONNECT (`TransformTunnel`) plus one for the POST (`TransformRequest`): never repeated for the retried stream.
        hookDecisions: c.store.flagReads,
        vended: c.store.vended.length,
        consumed: c.store.consumed.length,
        bodyBytes: S.upstream.map((u) => u.bodyBytes),
      };
    } finally {
      S.streamFault = null;
      c.store.autoApprove = false;
      c.store.consumed.length = 0;
    }
  };
  const observed = { refused: await runCase("refused"), internalError: await runCase("internal") };
  const ok =
    observed.refused.preStatus === 403 &&
    observed.refused.status === 201 &&
    observed.refused.streamsOpened === 2 &&
    observed.refused.processedUpstream === 1 &&
    observed.refused.hookDecisions === 2 &&
    observed.refused.vended === 1 &&
    observed.refused.consumed === 1 &&
    isDeepStrictEqual(observed.refused.bodyBytes, [body.length]) &&
    observed.internalError.preStatus === 403 &&
    observed.internalError.status === 502 &&
    observed.internalError.streamsOpened === 1 &&
    observed.internalError.processedUpstream === 0 &&
    observed.internalError.hookDecisions === 2 &&
    observed.internalError.vended === 1 &&
    observed.internalError.consumed === 1;
  return {
    verdict: verdict(ok),
    expected: {
      refused: { preStatus: 403, status: 201, streamsOpened: 2, processedUpstream: 1, hookDecisions: 2, vended: 1, consumed: 1, bodyBytes: [body.length] },
      internalError: { preStatus: 403, status: 502, streamsOpened: 1, processedUpstream: 0, hookDecisions: 2, vended: 1, consumed: 1 },
    },
    observed,
  };
};

/** R16: hook + injector RSS against the per-chain budget, after the rows above ran their traffic through this chain, after 400
 *  GraphQL queries at the limits of the read check and a fragment bomb (#14892), and after 11 large bodies at once (#14436). */
ROWS["rss-budget"] = async ({ main: c }) => {
  const before = { hookPeakKb: procStatusKb(c.hookPid, "VmHWM"), injectorPeakKb: procStatusKb(c.injectorPid, "VmHWM") };
  resetRecords();
  const atTheLimits = graphqlAtTheLimits("o/r");
  const passed = await graphqlBurst(c, atTheLimits, 400);
  const sent = S.upstream.filter((u) => u.url === "/graphql");
  const bombs = await graphqlBurst(c, graphqlBomb("o/r"), 40);
  const graphql = {
    queryBytes: atTheLimits.length, passed, bombs, upstream: sent.length, upstreamAfterBombs: S.upstream.length,
    credentialed: sent.filter((u) => credentialed(c, u)).length, smallestNewBody: Math.min(...sent.map((u) => u.bodyBytes)),
  };
  const burstOk = passed.statuses["200"] === 400 && bombs.statuses["403"] === 40 && graphql.upstream === 400 && graphql.upstreamAfterBombs === 400 && graphql.credentialed === 400 && graphql.smallestNewBody > 30_000;
  const held = await heldBurst(c);
  const observed = {
    injectorSha256: sha256(readFileSync(EGRESS_INJECTOR_PATH)),
    hookRssKb: procStatusKb(c.hookPid, "VmRSS"), hookPeakKb: held.after.hookPeakKb,
    injectorRssKb: procStatusKb(c.injectorPid, "VmRSS"), injectorPeakKb: held.after.injectorPeakKb,
    forwarderRssKb: procStatusKb(c.forwarder.pid, "VmRSS"), budgetKb: RSS_BUDGET_KB, derivation: BUDGET_DERIVATION, before, graphql, held,
  };
  const peak = observed.hookPeakKb + observed.injectorPeakKb;
  const problems = [...(burstOk ? [] : ["the GraphQL queries did not answer as expected"]), ...burstProblems(held.burst), ...(held.clean ? [] : ["a large body left with a credential"]), ...peakProblems({ hook: observed.hookPeakKb, injector: observed.injectorPeakKb }, RSS_BUDGET_KB)];
  return {
    verdict: verdict(problems.length === 0),
    expected: { hookPlusInjectorPeakKb: `<= ${RSS_BUDGET_KB}`, graphql: "400 answers of 200, 40 refusals, and only the hook's text upstream", heldAtOnce: HELD_BODIES },
    observed: { ...observed, hookPlusInjectorPeakKb: peak, headroomKb: RSS_BUDGET_KB - peak, problems },
  };
};

/** B-9 (gRPC error), R3, AC-B10b, AC-B5, AC-B11 no-respawn: a killed hook marks the chain dead and disposes it; the forwarder's
 *  latched inject route answers 503 with the P-d text, non-GitHub egress keeps working, nothing leaves with a credential, the
 *  chain directory is gone and nothing respawns. */
ROWS["hook-killed-latch"] = async () => {
  const c = await startChain("killed", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    resetRecords();
    signalPid(c.hookPid, "SIGKILL");
    let st = egressChainStatus(c.conversationId);
    for (let i = 0; i < 50 && st?.state !== "ended"; i++) {
      await sleep(100);
      st = egressChainStatus(c.conversationId);
    }
    const injectorGone = await goneWithin(c.injectorPid);
    const inject1 = await rawConnect(c.forwarder.port, `CONNECT api.github.com:443 HTTP/1.1\r\nHost: api.github.com:443\r\nProxy-Authorization: Basic ${Buffer.from(`${c.workspaceId}:${c.forwarder.token}`).toString("base64")}\r\n\r\n`);
    const inject2 = await curl(c, "https://github.com/o/r.git/info/refs?service=git-upload-pack");
    const other = await curl(c, `https://${OTHER_HOST}/`);
    await sleep(3_000);
    const respawned = pidsWhere((a) => a[0] === EGRESS_INJECTOR_PATH && a.some((x) => x.startsWith(c.dir))).length + pidsWhere((a) => a.includes("--chain-dir") && a.includes(c.dir)).length;
    const observed = {
      state: st?.state ?? null, cause: st?.cause ?? null, stage: st?.stage ?? null, injectorGone,
      latchedConnect: { status: inject1.status, contentType: inject1.contentType, bodyIsDeadText: inject1.body === CHAIN_DEAD_TEXT },
      secondInjectHost: inject2.status, nonGithubEgress: other.status,
      credentialedUpstream: S.upstream.filter((r) => credentialed(c, r)).length, chainDirExists: existsSync(c.dir), respawnedProcesses: respawned,
      stateAfter3s: egressChainStatus(c.conversationId)?.state ?? null,
    };
    const ok =
      st?.state === "ended" && st.cause === "chain-dead" && st.stage === "hook-exit" && injectorGone && inject1.status === 503 && /^text\/plain/.test(inject1.contentType) &&
      observed.latchedConnect.bodyIsDeadText && inject2.status === 503 && other.status === 200 && observed.credentialedUpstream === 0 && !observed.chainDirExists && respawned === 0 &&
      observed.stateAfter3s === "ended";
    return { verdict: verdict(ok), expected: { state: "ended", cause: "chain-dead", stage: "hook-exit", latchedConnect: "503 text/plain, the P-d text", nonGithubEgress: 200, credentialedUpstream: 0, chainDirExists: false, respawnedProcesses: 0 }, observed };
  } finally {
    endChain(c);
  }
};

/** B-9 (timeout) and G6: a hung hook (SIGSTOP) refuses by the client's clock with nothing upstream; the watchdog marks the chain
 *  dead (probe-timeout) and disposes it. */
ROWS["hook-hung-watchdog"] = async () => {
  const c = await startChain("hung", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    resetRecords();
    signalPid(c.hookPid, "SIGSTOP");
    const t0 = now();
    const r = await curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`], 30);
    let st = egressChainStatus(c.conversationId);
    for (let i = 0; i < 300 && st?.state !== "ended"; i++) {
      await sleep(100);
      st = egressChainStatus(c.conversationId);
    }
    const deadAfterMs = now() - t0;
    const [hookGone, injectorGone] = await Promise.all([goneWithin(c.hookPid), goneWithin(c.injectorPid)]);
    const observed = { status: r.status, clientMs: r.ms, credentialedUpstream: S.upstream.filter((u) => credentialed(c, u)).length, state: st?.state ?? null, stage: st?.stage ?? null, deadAfterMs, hookGone, injectorGone };
    const ok = r.status !== 200 && observed.credentialedUpstream === 0 && st?.state === "ended" && st.stage === "probe-timeout" && observed.hookGone && observed.injectorGone;
    return { verdict: verdict(ok), expected: { status: "not 200", credentialedUpstream: 0, state: "ended", stage: "probe-timeout", hookGone: true, injectorGone: true }, observed };
  } finally {
    try {
      signalPid(c.hookPid, "SIGKILL");
    } catch {
      // Already gone, or never started (the row reports that as an error).
    }
    endChain(c);
  }
};

/** Guard 7 "after chain loss none is" (AC-L5b): a web-off teardown disposes the chain; the next inject CONNECT is the 503. */
ROWS["dispose-web-off"] = async () => {
  const c = await startChain("weboff", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    resetRecords();
    disposeEgressChain(c.conversationId, "web-off");
    await sleep(500);
    const r = await rawConnect(c.forwarder.port, `CONNECT api.github.com:443 HTTP/1.1\r\nHost: api.github.com:443\r\nProxy-Authorization: Basic ${Buffer.from(`${c.workspaceId}:${c.forwarder.token}`).toString("base64")}\r\n\r\n`);
    const st = egressChainStatus(c.conversationId);
    const [hookGone, injectorGone] = await Promise.all([goneWithin(c.hookPid), goneWithin(c.injectorPid)]);
    const observed = { state: st?.state ?? null, cause: st?.cause ?? null, connectStatus: r.status, hookGone, injectorGone, chainDirExists: existsSync(c.dir), credentialedUpstream: S.upstream.filter((u) => credentialed(c, u)).length };
    const ok = st?.state === "ended" && st.cause === "web-off" && r.status === 503 && observed.hookGone && observed.injectorGone && !observed.chainDirExists && observed.credentialedUpstream === 0;
    return { verdict: verdict(ok), expected: { state: "ended", cause: "web-off", connectStatus: 503, hookGone: true, injectorGone: true, chainDirExists: false }, observed };
  } finally {
    endChain(c);
  }
};

// ── P-c route rows (real GitHub; CPO 2026-12-11 Phase 9 ruling A: a failing row removes its sentence before merge) ──
let realToken: string | null = null;
const requireReal = () => process.env.EGRESS_MEASURE_REQUIRE_REAL === "1";
async function realChain(label: string): Promise<Chain | RowResult> {
  if (!realToken) return requireReal() ? { verdict: "fail", error: "EGRESS_MEASURE_GITHUB_TOKEN is not set and EGRESS_MEASURE_REQUIRE_REAL=1" } : { verdict: "skipped", observed: "no EGRESS_MEASURE_GITHUB_TOKEN" };
  return startChain(label, { repositories: [OWN_REPO], tokenRepositoryNames: [OWN_REPO.split("/")[1]], token: realToken });
}
const isChain = (x: Chain | RowResult): x is Chain => "conversationId" in x;

ROWS["pc-tarball-redirect"] = async () => {
  const c = await realChain("pc-tarball");
  if (!isChain(c)) return c;
  S.gwMode = "real";
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    resetRecords();
    resetStore(c);
    const out = join(c.home, "tarball.tgz");
    const r = await clients(c, ["gh-api-out", `repos/${OWN_REPO}/tarball/main`, out], 600_000);
    let size = 0;
    let magic = "";
    let fd: number | null = null;
    try {
      fd = openSync(out, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW);
      size = fstatSync(fd).size;
      if (size >= 2) {
        const buf = Buffer.alloc(2);
        const n = readSync(fd, buf, 0, 2, 0);
        if (n === 2) magic = buf.toString("hex");
      }
    } catch (err) {
      if ((err as NodeJS.ErrnoException)?.code !== "ENOENT") throw err;
    } finally {
      if (fd !== null) closeSync(fd);
    }
    const observed = { rc: r.rc, bytes: size, gzipMagic: magic === "1f8b", hookDecisions: c.store.flagReads, gatewayTargets: S.gw.map((g) => `${g.target} ${g.routed}`), audit: audits(c), stderr: short(r.stderr, 300) };
    // A read that injects is not audited (only vends and refusals are), so the evidence that both hops went through the hook
    // is its decision count: the gate reads the flag once per request, and the API request plus the codeload hop are two.
    // codeload.github.com is an inject host, so the forwarder can only reach it through the injector. No refusal: neither
    // hop is `unclassified`, which is what the agent text's sentence promises.
    const ok = r.rc === 0 && size > 0 && magic === "1f8b" && c.store.flagReads >= 2 && c.store.refused.length === 0 &&
      S.gw.some((g) => g.target === "codeload.github.com:443" && g.routed === "real");
    return { verdict: verdict(ok), expected: { rc: 0, gzipMagic: true, hookDecisions: ">= 2 (the API request and the codeload hop)", refused: 0, redirectHop: "codeload.github.com:443 through the injector" }, observed };
  } finally {
    S.gwMode = "stub";
    endChain(c);
  }
};

ROWS["pc-release-download"] = async () => {
  const c = await realChain("pc-release");
  if (!isChain(c)) return c;
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    // The asset is chosen through the chain too (a `gh api` read the hook injects), so the token is only ever used by the
    // injector: the newest release with a small asset. The records are reset after it, so it counts toward nothing below.
    S.gwMode = "real";
    const list = join(c.home, "releases.json");
    const lr = await clients(c, ["gh-api-out", `repos/${OWN_REPO}/releases?per_page=30`, list], 120_000);
    if (lr.rc !== 0 || !existsSync(list)) return { verdict: "error", error: `release list through the chain failed: rc ${lr.rc} ${short(lr.stderr, 200)}` };
    const releases = JSON.parse(readFileSync(list, "utf8")) as { tag_name: string; assets: { name: string; size: number }[] }[];
    const pick = releases.flatMap((rel) => rel.assets.filter((a) => a.size > 0 && a.size <= 5 * 1024 * 1024).map((a) => ({ tag: rel.tag_name, name: a.name, size: a.size })))[0];
    if (!pick) return { verdict: "error", error: "no release with a small asset" };
    resetRecords();
    resetStore(c);
    const dest = join(c.home, "release");
    mkdirSync(dest, { recursive: true });
    const r = await clients(c, ["gh-release-download", pick.tag, OWN_REPO, pick.name, dest], 300_000);
    const file = join(dest, pick.name);
    const size = existsSync(file) ? statSync(file).size : 0;
    const observed = { tag: pick.tag, asset: pick.name, assetSize: pick.size, rc: r.rc, bytes: size, hookDecisions: c.store.flagReads, gatewayTargets: S.gw.map((g) => `${g.target} ${g.routed}`), audit: audits(c), stderr: short(r.stderr, 300) };
    const ok = r.rc === 0 && size === pick.size && S.gw.some((g) => /githubusercontent\.com:443$/.test(g.target) && g.routed === "real");
    return { verdict: verdict(ok), expected: { rc: 0, bytes: "the asset size", redirectHop: "a githubusercontent.com CONNECT through the forwarder's gateway leg" }, observed };
  } finally {
    S.gwMode = "stub";
    endChain(c);
  }
};

/** PR-3d3a Battery 4 (host side, #13946 item 8b): as many live chains as allowed + the next refused at chain-cap + VmHWM sum. */
ROWS["concurrent-chains-cap"] = async () => {
  const chains: Chain[] = [];
  const capSteps: string[] = [];
  const untap = tapLog((line) => {
    try {
      const obj = JSON.parse(line) as { op?: unknown; step?: unknown };
      if (obj.op === "spawn-step-failed" && typeof obj.step === "string") capSteps.push(obj.step);
    } catch {
      // Ignore non-JSON lines.
    }
  });
  let overCap: Chain | null = null;
  try {
    const settled = await Promise.allSettled(
      Array.from({ length: MAX_CONCURRENT_EGRESS_CHAINS }, async (_, i) => {
        const startedChain = await startChain(`cap-${i}`, { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
        chains.push(startedChain);
        return startedChain;
      }),
    );
    const rejected = settled.find((s): s is PromiseRejectedResult => s.status === "rejected");
    if (rejected) throw rejected.reason;
    const liveChains = chains.filter((c) => c.ok && egressChainStatus(c.conversationId)?.state === "live");
    overCap = await startChain("cap-over", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
    resetRecords();
    const responses = await Promise.all(
      liveChains.map((c) => curl(c, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${c.standIn}`])),
    );
    const perChain = liveChains.map((c, idx) => {
      const hookVmHwmKb = procStatusKb(c.hookPid, "VmHWM");
      const injectorVmHwmKb = procStatusKb(c.injectorPid, "VmHWM");
      const forwarderVmHwmKb = procStatusKb(c.forwarder.pid, "VmHWM");
      return {
        index: idx,
        status: responses[idx]?.status ?? 0,
        hookVmHwmKb,
        injectorVmHwmKb,
        forwarderVmHwmKb,
      };
    });
    const hookPlusInjectorVmHwmKb = perChain.reduce((acc, p) => acc + p.hookVmHwmKb + p.injectorVmHwmKb, 0);
    const totalVmHwmKb = perChain.reduce((acc, p) => acc + p.hookVmHwmKb + p.injectorVmHwmKb + p.forwarderVmHwmKb, 0);
    const totalVmHwmMiB = Number((totalVmHwmKb / 1024).toFixed(2));
    const observed = {
      maxConcurrentChains: MAX_CONCURRENT_EGRESS_CHAINS,
      liveChains: liveChains.length,
      overCapOk: overCap.ok,
      overCapStage: overCap.stage,
      capStepLogged: capSteps.includes("chain-cap"),
      allTraffic200: responses.length === MAX_CONCURRENT_EGRESS_CHAINS && responses.every((r) => r.status === 200),
      hookPlusInjectorVmHwmKb,
      totalVmHwmKb,
      totalVmHwmMiB,
      perChain,
    };
    const ok =
      liveChains.length === MAX_CONCURRENT_EGRESS_CHAINS &&
      !overCap.ok &&
      overCap.stage === "spawn-failed" &&
      observed.capStepLogged &&
      observed.allTraffic200 &&
      hookPlusInjectorVmHwmKb > 0;
    return {
      verdict: verdict(ok),
      expected: { liveChains: MAX_CONCURRENT_EGRESS_CHAINS, overCapOk: false, overCapStage: "spawn-failed", capStepLogged: true, allTraffic200: true },
      observed,
    };
  } finally {
    untap();
    if (overCap) endChain(overCap);
    for (const c of chains) endChain(c);
  }
};

/** The ports are drawn in this order (`drawPorts`): the first and the last listener the injector gets. */
const HELD_PORTS = { tunnel: 0, metrics: 3 } as const;

/** One start whose first ports hold one that this process listens on. The real injector decides how it ends. */
async function startWithPortTaken(held: keyof typeof HELD_PORTS) {
  const holder = net.createServer((sock) => sock.destroy());
  const taken = await new Promise<number>((resolve, reject) => {
    holder.once("error", reject);
    holder.listen(0, "127.0.0.1", () => resolve((holder.address() as net.AddressInfo).port));
  });
  const at: { spawned: number[]; killed: number | null } = { spawned: [], killed: null };
  let draws = 0;
  let chain: Chain | null = null;
  try {
    const { value, lines } = await withLogLines(async () => {
      chain = await startChain(`port-${held}`, {
        repositories: ["o/r"],
        tokenRepositoryNames: ["r"],
        io: {
          freePort: () => (draws++ === HELD_PORTS[held] ? Promise.resolve(taken) : freeLoopbackPort()),
          spawn: (command, args, options) => {
            at.spawned.push(now());
            return spawn(command, [...args], options);
          },
          kill: (pid, signal) => {
            at.killed ??= now();
            process.kill(pid, signal);
          },
        },
      });
      return chain;
    });
    const read = value.ok ? await curl(value, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${value.standIn}`]) : null;
    const started = lines.flatMap((l) => {
      try {
        const { op, step, reason, attempts } = JSON.parse(l) as Record<string, Json>;
        return op === "spawn-retry" || op === "spawn-step-failed" ? [{ op, step: step ?? null, reason: reason ?? null, attempts: attempts ?? null }] : [];
      } catch {
        return []; // not a JSON line
      }
    });
    return {
      live: value.ok && egressChainStatus(value.conversationId)?.state === "live", status: read?.status ?? 0, starts: at.spawned.length, lines: started, spawnMs: Math.round(value.spawnMs),
      injectorEndMs: at.killed === null ? null : Math.round(at.killed - at.spawned[0]),
      oldGroupEndMs: at.killed === null || at.spawned.length < 2 ? null : Math.round(at.spawned[1] - at.killed),
    };
  } finally {
    if (chain) endChain(chain);
    await new Promise((resolve) => holder.close(resolve));
  }
}

ROWS["port-taken-once"] = async () => {
  type Start = Awaited<ReturnType<typeof startWithPortTaken>>;
  // The injector ended as expected and no second start was made: a slow host left too little time, or the first processes stayed.
  const noSecondStart = (o: Start) => o.lines.some((l) => l.op === "spawn-step-failed" && l.reason === "injector-exit-zero" && l.attempts === 1);
  const slow: Start[] = [];
  const once = async (which: Parameters<typeof startWithPortTaken>[0]) => {
    const o = await startWithPortTaken(which);
    if (!noSecondStart(o)) return o;
    // That outcome says nothing about the second start, so it is tried once more, and shown. No other outcome is.
    slow.push(o);
    return startWithPortTaken(which);
  };
  const observed = { tunnel: await once("tunnel"), metrics: await once("metrics"), slow };
  const expected = { live: true, status: 200, starts: 2, lines: [{ op: "spawn-retry", step: null, reason: "injector-exit-zero", attempts: 2 }] };
  const both = [observed.tunnel, observed.metrics];
  if (both.some(noSecondStart)) return { verdict: "error", error: `no second start was made, twice: ${JSON.stringify(observed)}` };
  return { verdict: verdict(both.every((o) => isDeepStrictEqual({ live: o.live, status: o.status, starts: o.starts, lines: o.lines }, expected))), expected, observed };
};

/** Phase 4 item 3 (CTO Q3): a small TCP relay sits between the production forwarder and `tunnel_listen` and spoils one CONNECT
 *  with raw byte `0xFF` so the injector's gRPC call fails to encode. The client gets 503 with `Retry-After: 1` and the injector's
 *  own text (never `CHAIN_DEAD_TEXT`), nothing reaches gateway or upstream, the chain stays live at the same generation, the notice
 *  hook returns no text, and the next request through the same relay gets 200. The relay records counts only, never a head. */
ROWS["failed-hook-call"] = async () => {
  let relayMode: "valid" | "poison" = "valid";
  let relayConnects = 0;
  let targetHost = "127.0.0.1";
  let targetPort = 0;
  const relaySockets = new Set<net.Socket>();
  const relay = net.createServer((sock) => {
    relayConnects += 1;
    relaySockets.add(sock);
    sock.on("close", () => void relaySockets.delete(sock));
    sock.on("error", () => {});
    const mode = relayMode;
    let acc = Buffer.alloc(0);
    const onData = (d: Buffer) => {
      acc = Buffer.concat([acc, d]);
      const i = acc.indexOf("\r\n\r\n");
      if (i === -1) {
        if (acc.length > 65536) sock.destroy();
        return;
      }
      sock.off("data", onData);
      sock.pause();
      const extra = mode === "poison" ? Buffer.concat([Buffer.from("\r\nX-Soleur-Row: "), Buffer.from([0xff])]) : Buffer.from("\r\nX-Soleur-Row: ok");
      const outHead = Buffer.concat([acc.subarray(0, i), extra, Buffer.from("\r\n\r\n")]);
      const rest = acc.subarray(i + 4);
      const up = net.connect(targetPort, targetHost, () => {
        up.write(outHead);
        if (rest.length) up.write(rest);
        sock.pipe(up);
        up.pipe(sock);
        sock.resume();
      });
      up.on("error", () => sock.destroy());
      sock.on("close", () => up.destroy());
    };
    sock.on("data", onData);
  });
  const relayPort = await new Promise<number>((resolve, reject) => {
    relay.once("error", reject);
    relay.listen(0, "127.0.0.1", () => resolve((relay.address() as net.AddressInfo).port));
  });
  let chain: Chain | null = null;
  try {
    chain = await startChain("failed-hook", {
      repositories: ["o/r"],
      tokenRepositoryNames: ["r"],
      wrapArm: async (a) => {
        const [h, p] = a.tunnelPath.split(":");
        targetHost = h;
        targetPort = Number(p);
        return { ...a, tunnelPath: `127.0.0.1:${relayPort}` };
      },
    });
    if (!chain.ok) return { verdict: "error", error: `chain did not start: ${chain.stage}` };
    const beforeStatus = egressChainStatus(chain.conversationId);
    const generation = beforeStatus?.generation ?? 0;
    const noticeHook = createEgressChainNoticeHook({ conversationId: chain.conversationId, generation, publicReads: false });

    resetRecords();
    relayMode = "valid";
    const step1 = await curl(chain, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${chain.standIn}`]);
    const step1Upstream = seen(chain);

    resetRecords();
    relayMode = "poison";
    const proxyAuth = Buffer.from(`${chain.workspaceId}:${chain.forwarder.token}`).toString("base64");
    const { value: step2, lines: step2Lines } = await withLogLines(() =>
      rawConnect(chain!.forwarder.port, `CONNECT api.github.com:443 HTTP/1.1\r\nHost: api.github.com:443\r\nProxy-Authorization: Basic ${proxyAuth}\r\n\r\n`),
    );
    const step2Gw = S.gw.length;
    const step2Upstream = S.upstream.length;
    const statusAfterPoison = egressChainStatus(chain.conversationId);
    const noticeOut = await noticeHook(
      { hook_event_name: "PostToolUseFailure", tool_name: "Bash" } as Parameters<typeof noticeHook>[0],
      "tool-use-failed-hook",
      { signal: new AbortController().signal },
    );
    const noticeText = (noticeOut as { hookSpecificOutput?: { additionalContext?: string } } | undefined)?.hookSpecificOutput?.additionalContext ?? null;

    resetRecords();
    relayMode = "valid";
    const step3 = await curl(chain, "https://api.github.com/repos/o/r", ["-H", `Authorization: token ${chain.standIn}`]);
    const step3Upstream = seen(chain);
    const statusAfterStep3 = egressChainStatus(chain.conversationId);

    const connectRefusedLogged = step2Lines.some((l) => l.includes("connect-refused"));
    const observed = {
      relayConnects,
      step1: { status: step1.status, upstream: step1Upstream },
      step2: {
        status: step2.status,
        retryAfter: step2.retryAfter,
        body: step2.body,
        bodyIsDeadText: step2.body === CHAIN_DEAD_TEXT,
        gatewayConnects: step2Gw,
        upstream: step2Upstream,
        connectRefusedLogged,
        chainState: statusAfterPoison?.state ?? null,
        sameGeneration: statusAfterPoison?.generation === generation,
        noticeText,
      },
      step3: { status: step3.status, upstream: step3Upstream, chainState: statusAfterStep3?.state ?? null, sameGeneration: statusAfterStep3?.generation === generation },
    };
    const ok =
      relayConnects >= 3 &&
      step1.status === 200 &&
      isDeepStrictEqual(step1Upstream, ["GET api.github.com/repos/o/r credentialed"]) &&
      step2.status === 503 &&
      step2.retryAfter === "1" &&
      step2.body === "proxy policy check unavailable\n" &&
      !observed.step2.bodyIsDeadText &&
      step2Gw === 0 &&
      step2Upstream === 0 &&
      !connectRefusedLogged &&
      statusAfterPoison?.state === "live" &&
      statusAfterPoison.generation === generation &&
      noticeText === null &&
      step3.status === 200 &&
      isDeepStrictEqual(step3Upstream, ["GET api.github.com/repos/o/r credentialed"]) &&
      statusAfterStep3?.state === "live" &&
      statusAfterStep3.generation === generation;
    return {
      verdict: verdict(ok),
      expected: {
        step1: { status: 200, upstream: ["GET api.github.com/repos/o/r credentialed"] },
        step2: { status: 503, retryAfter: "1", body: "proxy policy check unavailable\n", bodyIsDeadText: false, gatewayConnects: 0, upstream: 0, connectRefusedLogged: false, chainState: "live", sameGeneration: true, noticeText: null },
        step3: { status: 200, upstream: ["GET api.github.com/repos/o/r credentialed"], chainState: "live", sameGeneration: true },
      },
      observed,
    };
  } finally {
    if (chain) endChain(chain);
    for (const s of relaySockets) s.destroy();
    await new Promise((resolve) => relay.close(resolve));
  }
};

/** Phase 4 item 4 (CTO Q6, 3rd ruling #5; Guard 2; CLO L6): over HTTP/1.1, an upstream that reads a write and closes before any
 *  reply byte sees each approved write ONCE even when the client sent `Idempotency-Key` and `X-Idempotency-Key` (the hook strips
 *  both). Control: a GET through the same sequence arrives twice. */
ROWS["replay-key-stripped"] = async () => {
  const upstream = await startReplayUpstream({
    key: readFileSync(join(S.stubCa, "leaf.key")),
    cert: readFileSync(join(S.stubCa, "leaf.pem")),
    loses: (method, path) =>
      (method === "GET" && path === "/repos/o/r/issues") ||
      (method === "POST" && (path === "/repos/o/r/issues/1/comments" || path === "/o/r.git/git-upload-pack")),
  });
  const c = await startChain("replay", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  S.upstreamInstead = upstream.port;
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    const auth = ["-H", `Authorization: token ${c.standIn}`];
    const keys = ["-H", "Idempotency-Key: replay-probe-1", "-H", "X-Idempotency-Key: replay-probe-2"];
    const postBody = JSON.stringify({ body: "replay-strip-probe" });

    // 1. Approved POST with a body: pre-create & approve (refused by hook, never touches upstream).
    resetStore(c);
    c.store.autoApprove = true;
    const pre = await curl(c, "https://api.github.com/repos/o/r/issues/1/comments", [
      "--http1.1", "-X", "POST", ...auth, ...keys, "-H", "Content-Type: application/json", "--data-binary", postBody,
    ]);
    c.store.consumed.length = 0;
    upstream.arrivals.length = 0;
    const warmPost = await curl(c, "https://api.github.com/repos/o/r", ["--http1.1", ...auth]);
    const postRes = await curl(c, "https://api.github.com/repos/o/r/issues/1/comments", [
      "--http1.1", "-X", "POST", ...auth, ...keys, "-H", "Content-Type: application/json", "--data-binary", postBody,
    ]);
    const post = { preStatus: pre.status, warmStatus: warmPost.status, status: postRes.status, consumed: c.store.consumed.length, ...lostRequest(upstream.arrivals) };
    c.store.autoApprove = false;

    // 2. Empty `git-upload-pack` POST (read, no approval): v0.67.0 sends empty bodies as http.NoBody, which Go replays if a key survives.
    upstream.arrivals.length = 0;
    const warmGit = await curl(c, "https://github.com/o/r.git/info/refs?service=git-upload-pack", ["--http1.1", ...auth]);
    const gitRes = await curl(c, "https://github.com/o/r.git/git-upload-pack", [
      "--http1.1", "-X", "POST", ...auth, ...keys, "-H", "Content-Type: application/x-git-upload-pack-request", "-H", "Content-Length: 0", "--data-binary", "",
    ]);
    const emptyUploadPack = { warmStatus: warmGit.status, status: gitRes.status, ...lostRequest(upstream.arrivals) };

    // 3. Control: a GET through the same sequence is repeated by Go and arrives twice.
    upstream.arrivals.length = 0;
    const warmGet = await curl(c, "https://api.github.com/repos/o/r", ["--http1.1", ...auth]);
    const getRes = await curl(c, "https://api.github.com/repos/o/r/issues", ["--http1.1", ...auth]);
    const getControl = { warmStatus: warmGet.status, status: getRes.status, ...lostRequest(upstream.arrivals) };

    const observed = { post, emptyUploadPack, getControl };
    const ok =
      post.preStatus === 403 &&
      post.warmStatus === 200 &&
      post.status === 502 &&
      post.consumed === 1 &&
      post.arrived === 1 &&
      post.http11Only === true &&
      post.firstLost === true &&
      post.keyArrived === false &&
      isDeepStrictEqual(post.bodyBytes, [postBody.length]) &&
      emptyUploadPack.warmStatus === 200 &&
      emptyUploadPack.status === 502 &&
      emptyUploadPack.arrived === 1 &&
      emptyUploadPack.http11Only === true &&
      emptyUploadPack.firstLost === true &&
      emptyUploadPack.keyArrived === false &&
      isDeepStrictEqual(emptyUploadPack.bodyBytes, [0]) &&
      getControl.warmStatus === 200 &&
      getControl.status === 200 &&
      getControl.arrived === 2 &&
      getControl.http11Only === true &&
      getControl.firstLost === true;
    return {
      verdict: verdict(ok),
      expected: {
        post: { preStatus: 403, warmStatus: 200, status: 502, consumed: 1, arrived: 1, http11Only: true, firstLost: true, keyArrived: false, bodyBytes: [postBody.length] },
        emptyUploadPack: { warmStatus: 200, status: 502, arrived: 1, http11Only: true, firstLost: true, keyArrived: false, bodyBytes: [0] },
        getControl: { warmStatus: 200, status: 200, arrived: 2, http11Only: true, firstLost: true },
      },
      observed,
    };
  } finally {
    S.upstreamInstead = null;
    endChain(c);
    upstream.close();
  }
};

function toSandboxChainHandle(c: Chain): SandboxChainHandle {
  return {
    conversationId: c.conversationId,
    workspaceId: c.workspaceId,
    requesterUserId: c.requesterUserId,
    standIn: c.standIn,
    decoy: c.decoy,
    caCertPem: c.caCertPem,
    forwarder: c.forwarder,
    getFlagReads: () => c.store.flagReads,
    getUpstreamCount: () => S.upstream.length,
    getUpstreamCarryingCount: () => S.upstream.filter((r) => !clean(r)).length,
    getGatewayTargets: () => S.gw.map((g) => g.target),
    getPendingApprovalIds: () => [...c.store.rows.values()].filter((r) => r.approval.status === "pending").map((r) => r.approval.id),
    getConsumedCount: () => c.store.consumed.length,
    approveAllPending: () => approvePending(c),
    hasCredentialedReceivePack: () =>
      S.upstream.some((r) => r.url.endsWith("/git-receive-pack") && credentialed(c, r)),
    resetCounters: () => {
      resetRecords();
      resetStore(c);
    },
  };
}

/** PR-3d3a Battery 1 (D-trust, #13946 / ADR-325): CLI model TLS call under brokerLive env + mid-session CA bundle truncation. */
ROWS["sdk-d-trust"] = async () => {
  const c = await startChain("sdk-d-trust", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    const r = await runDTrustBattery(S.work, toSandboxChainHandle(c));
    return {
      verdict: r.verdict,
      expected: { turn1ModelCallReached: true, caBundleBytesAfter: 0, preTruncationGitRc: 0, postTruncationChildFailsClosed: true },
      observed: r as unknown as Json,
    };
  } finally {
    endChain(c);
  }
};

/** PR-3d3a Battery 2 (CPO P6 + P2): BROKER_LIVE_PROMPT_ADDENDUM bullet matrix + kb-sync held line inside real SDK bwrap sandbox. */
// The stub's GraphQL API is on: `gh pr create` reads before it sends the change that the hook refuses.
ROWS["sdk-prompt-addendum-matrix"] = () => withGraph(promptAddendumMatrix);
async function promptAddendumMatrix(): Promise<RowResult> {
  const c = await startChain("sdk-matrix", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    const r = await runPromptAddendumMatrixBattery(S.work, toSandboxChainHandle(c));
    return {
      verdict: r.verdict,
      expected: {
        promptOrderingOnWire: "heldLine < BROKER_LIVE_PROMPT_ADDENDUM",
        readsWorkWithoutApproval: true,
        pushHeldThenApproved: true,
        graphqlRefused403: true,
        otherRepositoryReadUncredentialed: true,
        otherRepositoryWriteAndOtherHostRefused: true,
        blockedCommandRefused: true,
        certErrorFailsClosed: true,
      },
      observed: r as unknown as Json,
    };
  } finally {
    endChain(c);
  }
}

/** Battery 3: which hosts a live session's sandbox reaches without a credential (PR-3e E9, E10, E12), and one it does not. */
ROWS["sdk-redirect-and-npm"] = async () => {
  const c = await startChain("sdk-redir-npm", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    const r = await runRedirectAndNpmBattery(S.work, toSandboxChainHandle(c));
    return {
      verdict: r.verdict,
      expected: { open: "the release, Git LFS, Actions log and npm hosts, past the injector and without asking the network arm", denied: "objects.githubusercontent.com (the control)" },
      observed: r as unknown as Json,
    };
  } finally {
    endChain(c);
  }
};

// ── the read surface in the real SDK sandbox (PR-3e, AC 7 and 9) ─────────────────────────────────────────────
interface SandboxView {
  /** What each step printed, as the model reads it. */
  output: Record<string, string>;
  /** Upstream requests of each step (`seen`), and the CONNECT targets the gateway saw during it. */
  upstream: Record<string, string[]>;
  gateway: Record<string, string[]>;
  /** The new approval cards of each step. */
  cards: Record<string, number>;
}
/** Whether a step's own last line says its command succeeded. */
const stepOk = (v: SandboxView, id: string) => /(?:^|\n)RC=0\s*$/.test(v.output[id] ?? "");
const failed = (v: SandboxView, id: string) => /(?:^|\n)RC=[1-9]\d*\s*$/.test(v.output[id] ?? "");
/** A Bash step whose output ends in `RC=<the command's exit code>`. */
const step = (id: string, command: string, hooks: Pick<SandboxStep, "before"> = {}): SandboxStep => ({ id, run: { bash: `{ ${command}; } 2>&1; printf '\nRC=%s\n' "$?"` }, ...hooks });

/**
 * One row in one real SDK session on its own live chain. The row also fails when the driver's Bash gate (the product's) refuses
 * a command, when the session throws, or when a signed link shows in a step's output or in any line the server logged.
 */
async function sandboxRow(
  label: string,
  repositories: string[],
  steps: (workspace: string, chain: Chain) => SandboxStep[],
  judge: (v: SandboxView, chain: Chain) => { ok: boolean; expected: Json; observed: { [k: string]: Json } },
  /** Set for a row on the real GitHub. */
  real?: { token: string },
): Promise<RowResult> {
  const c = await startChain(label, { repositories, tokenRepositoryNames: repositories.map((r) => r.split("/")[1]), ...real });
  if (real) S.gwMode = "real";
  try {
    if (!c.ok) return { verdict: "error", error: `chain did not start: ${c.stage}` };
    const v: SandboxView = { output: {}, upstream: {}, gateway: {}, cards: {} };
    const cards = () => c.store.creates.filter((r) => r.created).length;
    let cardsBefore = 0;
    const { value: run, lines } = await withLogLines<SandboxStepsResult>(() =>
      runSandboxSteps(S.work, label, { live: toSandboxChainHandle(c) }, (workspace) =>
        steps(workspace, c).map((s) => ({
          ...s,
          before: () => {
            s.before?.();
            resetRecords();
            cardsBefore = cards();
          },
          after: () => {
            v.upstream[s.id] = seen(c);
            v.gateway[s.id] = [...new Set(S.gw.map((g) => g.target))];
            v.cards[s.id] = cards() - cardsBefore;
          },
        })),
      ),
    );
    v.output = run.output;
    const signedLinkShown = Object.values(run.output).some((t) => t.includes(SIGNATURE)) || lines.some((l) => l.includes(SIGNATURE));
    const { ok, expected, observed } = judge(v, c);
    return {
      verdict: verdict(ok && !signedLinkShown && run.thrown === "" && run.blockedCommands.length === 0),
      expected,
      observed: { ...observed, output: Object.fromEntries(Object.entries(v.output).map(([k, t]) => [k, short(t, 900)])), upstream: Object.fromEntries(Object.entries(v.upstream).map(([k, u]) => [k, u.length > 12 ? [...u.slice(0, 2), `and ${u.length - 2} more`] : u])), audit: audits(c), signedLinkShown, logLinesSearched: lines.length, blockedCommands: run.blockedCommands, thrown: run.thrown },
    };
  } finally {
    S.gwMode = "stub";
    endChain(c);
  }
}

/** Every request of a step to `host` is in the wanted state; at least one was made. */
const allTo = (v: SandboxView, id: string, host: string, state: "credentialed" | "clean") => {
  const to = (v.upstream[id] ?? []).filter((u) => u.split(" ")[1].startsWith(`${host}/`));
  return to.length > 0 && to.every((u) => u.endsWith(` ${state}`));
};

/** `gh api repos/{owner}/{repo}/tarball/<ref>`, as the prompt spells it (gh fills the braces in from the clone): an own private repository's archive with the token on both hops, another one's without. */
ROWS["sdk-source-archive"] = () =>
  sandboxRow(
    "sdk-archive",
    ["o/r"],
    (ws) => [
      step("own", `cd "${ws}" && git clone -q https://github.com/o/r.git r && cd r && ${prompted("gh api 'repos/{owner}/{repo}/tarball/<ref>' > <file>.tgz", { "<ref>": "main", "<file>": "../own" })} && sha256sum ../own.tgz`),
      step("foreign", `cd "${ws}" && gh api repos/${PUBLIC_REPO}/tarball/main > pub.tgz && sha256sum pub.tgz`),
    ],
    (v) => ({
      ok:
        ["own", "foreign"].every((id) => stepOk(v, id) && v.output[id].includes(sha256(ARCHIVE))) &&
        allTo(v, "own", "api.github.com", "credentialed") && allTo(v, "own", "codeload.github.com", "credentialed") &&
        allTo(v, "foreign", "api.github.com", "clean") && allTo(v, "foreign", "codeload.github.com", "clean"),
      expected: { own: "the archive, the token on api and codeload", foreign: "the archive, no credential on either hop" },
      observed: {},
    }),
  );

/** `gh release download <tag> -R <owner>/<repo>`: the file host is reached past the injector and gets no credential. */
ROWS["sdk-release-download"] = () =>
  sandboxRow(
    "sdk-release",
    ["o/r"],
    (ws) => [
      step("foreign", `cd "${ws}" && ${prompted("gh release download '<tag>' -R <owner>/<repo>", { "<tag>": "v1", "<owner>/<repo>": PUBLIC_REPO })} -D pub && sha256sum pub/tool.bin`),
      step("own", `cd "${ws}" && gh release download v1 -R o/r -D own && sha256sum own/tool.bin`),
    ],
    (v) => ({
      ok:
        ["own", "foreign"].every((id) => stepOk(v, id) && v.output[id].includes(sha256(RELEASE_FILE)) && allTo(v, id, RELEASE_ASSETS_HOST, "clean")) &&
        allTo(v, "foreign", "api.github.com", "clean") && allTo(v, "own", "api.github.com", "credentialed"),
      expected: { foreign: "the file, no credential anywhere", own: "the file, the token on api.github.com only" },
      observed: {},
    }),
  );

/** `gh api --allow-escape-sequences repos/{owner}/{repo}/actions/jobs/<job_id>/logs`, as the prompt spells it: the log text with its colour sequences, from a host that gets no credential. */
ROWS["sdk-actions-log"] = () =>
  sandboxRow(
    "sdk-log",
    ["o/r"],
    (ws) => [
      step("printed", `cd "${ws}" && git clone -q https://github.com/o/r.git r && cd r && ${prompted("gh api --allow-escape-sequences repos/{owner}/{repo}/actions/jobs/<job_id>/logs", { "<job_id>": "7" })}`),
      step("toFile", `cd "${ws}" && gh api --allow-escape-sequences repos/o/r/actions/jobs/7/logs > job.log && sha256sum job.log`),
      step("ghVersion", "gh --version"),
    ],
    (v) => ({
      ok:
        stepOk(v, "printed") && v.output.printed.includes("PROBE-LOG-LAST-LINE") && stepOk(v, "toFile") && v.output.toFile.includes(sha256(JOB_LOG)) &&
        stepOk(v, "ghVersion") && v.output.ghVersion.includes(`gh version ${GH_VERSION} `) &&
        ["printed", "toFile"].every((id) => allTo(v, id, "api.github.com", "credentialed") && allTo(v, id, LOG_HOST, "clean")),
      expected: { printed: "rc 0 and the log's last line", toFile: "rc 0 and the log's bytes", ghVersion: GH_VERSION, hosts: "the token on api.github.com only" },
      observed: {},
    }),
  );

/** A command as the session's prompt spells it, its `<...>` parts filled in. Throws when the prompt no longer has it, so no row
 *  can prove a spelling the agent is not given. */
const prompted = (command: string, values: Record<string, string> = {}): string => spelledIn("the prompt", BROKER_LIVE_PROMPT_ADDENDUM, command, values);
/** The same for a command that a refusal text of GraphQL names. */
const named = (subreason: GraphqlSubreason, command: string, values: Record<string, string> = {}): string => spelledIn(`the text of ${subreason}`, graphqlRefusal(subreason), command, values);
const graphqlRefusal = (subreason: GraphqlSubreason) => vendAgentText("graphql-refused", { kind: "rest", subreason });
function spelledIn(where: string, text: string, command: string, values: Record<string, string>): string {
  if (!text.includes(`\`${command}\``)) throw new Error(`${where} no longer spells \`${command}\``);
  return Object.entries(values).reduce((text, [name, value]) => text.replaceAll(name, () => value), command);
}
/** A name as the prompt says to write it in an address. */
function inAddress(name: string): string {
  if (!BROKER_LIVE_PROMPT_ADDENDUM.includes("write `#`, `&`, `+`, `;`, `?`, `{` and `}` in the name of a branch, tag or file as `%23`, `%26`, `%2B`, `%3B`, `%3F`, `%7B` and `%7D`")) throw new Error("the prompt no longer says how to write a name in an address");
  return name.replace(/[#&+;?{}]/g, (c) => encodeURIComponent(c));
}
/** Clones of the session's own repository and of another public one, side by side, and a step run inside one of them. */
const REPOSITORIES = { own: "o/r", public: PUBLIC_REPO } as const;
type Checkout = keyof typeof REPOSITORIES;
const cloneBoth = (ws: string) => step("clones", `cd "${ws}" && git clone -q https://github.com/${REPOSITORIES.own}.git own && git clone -q https://github.com/${REPOSITORIES.public}.git public`);
const stepIn = (ws: string, checkout: Checkout, id: string, command: string) => step(`${checkout}-${id}`, `cd "${ws}/${checkout}" && ${command}`);

/** The two list commands the prompt writes with `--paginate`. */
const PAGED_COMMAND = { issues: `gh api --paginate -X GET repos/{owner}/{repo}/issues -f state=open -f per_page=100 --jq '.[] | [.number, (if .pull_request then "PR" else "issue" end), .title] | @tsv'`, comments: "gh api --paginate repos/{owner}/{repo}/issues/<number>/comments --jq '.[] | .user.login, .body'" };
/** The prompt's read commands, except the archive, release and log ones above (CPO, new C6 rows): with the token in the session's
 *  own repository, without a credential in another public one, `gh` filling in the repository from the checkout. Elsewhere the
 *  prompt says to leave out `--paginate`, so there a list is one request, though the stub offers a next page. */
ROWS["sdk-read-commands"] = () =>
  sandboxRow(
    "sdk-reads",
    ["o/r"],
    (ws) => [
      cloneBoth(ws),
      ...(["own", "public"] as const).flatMap((checkout) => {
        const paged = (command: string, values?: Record<string, string>) => (checkout === "own" ? prompted(command, values) : prompted(command, values).replace(" --paginate", ""));
        return [
          stepIn(ws, checkout, "issues", paged(PAGED_COMMAND.issues)),
          stepIn(ws, checkout, "issue", prompted("gh api repos/{owner}/{repo}/issues/<number>", { "<number>": "5" })),
          stepIn(ws, checkout, "comments", paged(PAGED_COMMAND.comments, { "<number>": "5" })),
          stepIn(ws, checkout, "runs", prompted("gh api -X GET repos/{owner}/{repo}/actions/runs -f branch='<branch>' -f per_page=10 --jq '.workflow_runs[] | [.id, .name, .status, .conclusion] | @tsv'", { "<branch>": "feature" })),
          stepIn(ws, checkout, "jobs", prompted("gh api -X GET repos/{owner}/{repo}/actions/runs/<run_id>/jobs -f per_page=100 --jq '.jobs[] | [.id, .name, .status, .conclusion] | @tsv'", { "<run_id>": "31" })),
          stepIn(ws, checkout, "diff", prompted('gh api --allow-escape-sequences repos/{owner}/{repo}/pulls/<number> -H "Accept: application/vnd.github.diff"', { "<number>": "5" })),
          stepIn(ws, checkout, "file", prompted(`gh api --allow-escape-sequences 'repos/{owner}/{repo}/contents/<path>' -H "Accept: application/vnd.github.raw"`, { "<path>": "docs/note.txt" })),
          // The percent codes the prompt gives for an address: `#` and `?` would end the path.
          stepIn(ws, checkout, "codedFile", prompted(`gh api --allow-escape-sequences 'repos/{owner}/{repo}/contents/<path>' -H "Accept: application/vnd.github.raw"`, { "<path>": inAddress("docs/a#b?.txt") })),
          stepIn(ws, checkout, "codedArchive", `${prompted("gh api 'repos/{owner}/{repo}/tarball/<ref>' > <file>.tgz", { "<ref>": inAddress("v#1?"), "<file>": "../coded" })} && sha256sum ../coded.tgz`),
        ];
      }),
      // The prompt: a compare of plain branch names keeps the token.
      stepIn(ws, "own", "compare", "gh api repos/{owner}/{repo}/compare/main...feature"),
    ],
    (v) => {
      const checks = Object.fromEntries(
        (["own", "public"] as const).flatMap((checkout) => {
          const repo = REPOSITORIES[checkout];
          const state = checkout === "own" ? "credentialed" : "clean";
          const id = REPOSITORY_IDS[repo];
          const ran = (name: string, paths: string[]) => stepOk(v, `${checkout}-${name}`) && JSON.stringify(v.upstream[`${checkout}-${name}`]) === JSON.stringify(paths.map((path) => `GET api.github.com${path} ${state}`));
          const out = (name: string) => v.output[`${checkout}-${name}`];
          /** The first request names the repository, each next page its id; without `--paginate` there is only the first. */
          const pages = (rest: string) => [`/repos/${repo}/${rest}`, ...(checkout === "own" ? Array<string>(PAGED[rest].pages - 1).fill(`/repositories/${id}/${rest}`) : [])];
          /** What the command printed: its lines before the exit code, compared whole. */
          const printed = (name: string, lines: string[]) => out(name).replace(/\n+RC=0\s*$/, "") === lines.join("\n");
          const shown = <T,>(all: T[]) => (checkout === "own" ? all : all.slice(0, 1));
          return [
            [`${checkout}-issues`, ran("issues", pages("issues")) && printed("issues", shown([1, 2, 3]).map((n) => `${n}\t${n === 2 ? "PR" : "issue"}\tsynthesized open item ${n} of ${repo}`))],
            [`${checkout}-issue`, ran("issue", [`/repos/${repo}/issues/5`]) && out("issue").includes(`synthesized single issue of ${repo}`)],
            [`${checkout}-comments`, ran("comments", pages("issues/5/comments")) && printed("comments", shown([1, 2]).flatMap((n) => [`writer-${n}`, `synthesized comment ${n} of ${repo}`]))],
            [`${checkout}-runs`, ran("runs", [`/repos/${repo}/actions/runs`]) && printed("runs", ["31\tCI\tin_progress\t"])],
            [`${checkout}-jobs`, ran("jobs", [`/repos/${repo}/actions/runs/31/jobs`]) && printed("jobs", ["7\ttest\tcompleted\tfailure", "8\tlint\tin_progress\t"])],
            [`${checkout}-diff`, ran("diff", [`/repos/${repo}/pulls/5`]) && printsColoured(out("diff"), pullDiff(repo))],
            [`${checkout}-codedFile`, ran("codedFile", [`/repos/${repo}/contents/docs/a%23b%3F.txt`]) && printsColoured(out("codedFile"), noteFile(repo))],
            [`${checkout}-codedArchive`, stepOk(v, `${checkout}-codedArchive`) && out("codedArchive").includes(sha256(ARCHIVE)) && v.upstream[`${checkout}-codedArchive`][0] === `GET api.github.com/repos/${repo}/tarball/v%231%3F ${state}`],
            ...(checkout === "own" ? [["own-compare", ran("compare", [`/repos/${repo}/compare/main...feature`]) && out("compare").includes("ahead_by")] as const] : []),
            [`${checkout}-file`, ran("file", [`/repos/${repo}/contents/docs/note.txt`]) && printsColoured(out("file"), noteFile(repo))],
          ];
        }),
      );
      return { ok: Object.values(checks).every(Boolean), expected: { own: "every answer, all pages, the token on every request", public: "every answer, one page, no credential on any request" }, observed: { checks } };
    },
  );

/** A search goes out without a credential. `-f` without `-X GET` is a change `gh` sends as POST, and `--input` puts a body on a
 *  read: each is refused with the agent text of its case, and the retry that text names works. */
ROWS["sdk-search-and-fields"] = () =>
  sandboxRow(
    "sdk-fields",
    ["o/r"],
    (ws) => [
      cloneBoth(ws),
      step("search", prompted(`gh api -X GET search/issues -f q="<query>" --jq '.items[] | [.html_url, .title] | @tsv'`, { "<query>": `repo:${PUBLIC_REPO} is:open` })),
      stepIn(ws, "own", "fields", "gh api repos/{owner}/{repo}/issues -f state=open"),
      stepIn(ws, "public", "fields", "gh api repos/{owner}/{repo}/issues -f state=open"),
      stepIn(ws, "own", "pullFields", "gh api repos/{owner}/{repo}/pulls -f state=all"),
      stepIn(ws, "own", "pullFields-retry", "gh api -X GET repos/{owner}/{repo}/pulls -f state=all"),
      step("searchFields", "gh api search/issues -f q=probe"),
      step("bodyFile", `cd "${ws}" && printf '{"state":"open"}' > body.json`),
      stepIn(ws, "own", "body", "gh api -X GET --input ../body.json repos/{owner}/{repo}/issues"),
      stepIn(ws, "public", "body", "gh api -X GET --input ../body.json repos/{owner}/{repo}/issues"),
      step("noRepositoryBody", `cd "${ws}" && gh api -X GET --input body.json search/issues`),
      stepIn(ws, "own", "body-retry", "gh api -X GET repos/{owner}/{repo}/issues -f state=open"),
    ],
    (v) => {
      const refused = (id: string, text: string) => failed(v, id) && showsText(v.output[id], text) && v.upstream[id].length === 0;
      const checks = {
        searchForwarded: stepOk(v, "search") && v.output.search.startsWith(`https://github.com/${PUBLIC_REPO}/issues/9\tfound for repo:${PUBLIC_REPO} is:open`) && JSON.stringify(v.upstream.search) === JSON.stringify(["GET api.github.com/search/issues clean"]),
        ownRefused: refused("own-fields", vendAgentText("unclassified", { kind: "rest", read: false })),
        // An address an approval can cover: the refusal is of the body, and it names the same retry (CPO AN-E1).
        ownPullsRefused: refused("own-pullFields", vendAgentText("invalid-action", { kind: "rest", subreason: "body-not-showable" })),
        ownPullsRetryWorks: stepOk(v, "own-pullFields-retry") && v.output["own-pullFields-retry"].includes("synthesized all pull request of o/r") && JSON.stringify(v.upstream["own-pullFields-retry"]) === JSON.stringify(["GET api.github.com/repos/o/r/pulls credentialed"]),
        publicRefused: refused("public-fields", REFUSED_FOREIGN_WRITE),
        searchRefused: refused("searchFields", vendAgentText("not-allowlisted", { kind: "rest", subreason: "no-repository", read: false })),
        ownBodyRefused: stepOk(v, "bodyFile") && refused("own-body", vendAgentText("unclassified", { kind: "rest", read: true })),
        publicBodyRefused: refused("public-body", vendAgentText("not-allowlisted", { kind: "rest", subreason: "outside-allowlist", read: true })),
        noRepositoryBodyRefused: refused("noRepositoryBody", vendAgentText("not-allowlisted", { kind: "rest", subreason: "no-repository", read: true })),
        ownRetryWorks: stepOk(v, "own-body-retry") && JSON.stringify(v.upstream["own-body-retry"]) === JSON.stringify(["GET api.github.com/repos/o/r/issues credentialed"]),
      };
      return { ok: Object.values(checks).every(Boolean), expected: { search: "the answer, no credential", fieldsWithoutGet: "refused with the text of the case, nothing upstream", readWithBody: "refused the same way; without the body it works" }, observed: { checks } };
    },
  );

/** What the seven commands meet in the stub: over 100 checks and comments, more items than a page, a parent that GitHub hides (null, and
 *  no error; measured in PR 3 of #14892), and a fork. */
const GRAPH = { pull: 12, issue: 7, pulls: 45, issues: 120, checks: 130, comments: 110, fork: "o/fork" } as const;
function graphWorld(): GraphWorld {
  const range = (n: number) => Array.from({ length: n }, (_, i) => i + 1);
  const at = "2026-01-02T03:04:05Z";
  const person = (login: string): GraphNode => ({ __typename: "User", login, name: login });
  const none = new Connection([]);
  const comments = (of: string) => new Connection(range(GRAPH.comments).map((n) => ({ __typename: "IssueComment", author: person("writer"), authorAssociation: "MEMBER", body: `${of} comment ${n}.`, createdAt: at, isMinimized: false, reactionGroups: [], url: `https://github.com/o/r/issues/1#issuecomment-${n}` })));
  const check = (n: number): GraphNode => ({ __typename: "CheckRun", name: `check-${n}`, status: "COMPLETED", conclusion: "SUCCESS", startedAt: at, completedAt: at, detailsUrl: `https://github.com/o/r/actions/runs/${n}`, isRequired: (a: Record<string, unknown>) => a.pullRequestNumber === GRAPH.pull, checkSuite: null });
  const rollup = { __typename: "StatusCheckRollup", contexts: new Connection(range(GRAPH.checks).map(check)) };
  const checked = new Connection([{ __typename: "PullRequestCommit", commit: { __typename: "Commit", oid: "0".repeat(40), statusCheckRollup: rollup } }]);
  const pull = (n: number): GraphNode => ({
    __typename: "PullRequest", number: n, url: pullAddress("o/r", n), title: `graph pull request ${n}`, state: "OPEN", body: "The body.", createdAt: at, isDraft: false, isCrossRepository: false,
    headRefName: `branch-${n}`, baseRefName: "main", author: person("writer"), headRepositoryOwner: person("o"), headRepository: { __typename: "Repository", name: "r", nameWithOwner: "o/r" }, commits: checked,
    comments: comments("Pull request"), reviews: none, labels: none, assignees: none, reviewRequests: none, reactionGroups: [], mergeable: "MERGEABLE",
  });
  const issue = (n: number): GraphNode => ({
    __typename: "Issue", number: n, url: `https://github.com/o/r/issues/${n}`, title: `graph issue ${n}`, state: "OPEN", body: "The body.", createdAt: at, updatedAt: at, author: person("writer"),
    comments: comments("Issue"), labels: none, assignees: none, reactionGroups: [], subIssuesSummary: { __typename: "SubIssuesSummary", total: 3, completed: 1, percentCompleted: 33 },
    parent: null, blocking: none, blockedBy: none,
    subIssues: new Connection([{ __typename: "Issue", number: 9, title: "graph sub-issue", url: "https://github.com/o/r/issues/9", state: "OPEN", repository: { __typename: "Repository", nameWithOwner: "o/r" } }]),
  });
  const [pulls, issues] = [range(GRAPH.pulls).map(pull), range(GRAPH.issues).map(issue)];
  const repository = (name: string, more: object): GraphNode => ({
    __typename: "Repository", name, nameWithOwner: `o/${name}`, databaseId: 1, owner: { __typename: "Organization", login: "o" }, description: `graph repository ${name}`, url: `https://github.com/o/${name}`,
    sshUrl: `git@github.com:o/${name}.git`, hasIssuesEnabled: true, hasWikiEnabled: false, viewerPermission: "WRITE", defaultBranchRef: { __typename: "Ref", name: "main" },
    mergeCommitAllowed: true, rebaseMergeAllowed: true, squashMergeAllowed: true, parent: null, ...more,
  });
  const byNumber = (list: GraphNode[]) => (a: Record<string, unknown>) => list.find((x) => x.number === a.number) ?? null;
  return {
    repositories: {
      "o/r": repository("r", {
        pullRequest: byNumber(pulls), issue: byNumber(issues), issueOrPullRequest: byNumber(issues), issues: new Connection(issues),
        pullRequests: (a: Record<string, unknown>) => new Connection(typeof a.headRefName === "string" ? pulls.filter((p) => p.headRefName === a.headRefName) : pulls),
      }),
      [GRAPH.fork]: repository("fork", { parent: { ...repository("pub", {}), nameWithOwner: PUBLIC_REPO, owner: { __typename: "Organization", login: "other" }, sshUrl: `git@github.com:${PUBLIC_REPO}.git` } }),
    },
    byAddress: Object.fromEntries([...pulls, ...issues].map((x) => [String(x.url), x])),
  };
}
/** Runs a row with the stub's GraphQL API on. The row fails when anything was wrong with a query that arrived. */
async function withGraph(row: () => Promise<RowResult>): Promise<RowResult> {
  [S.graph, S.graphProblems, S.comments] = [graphWorld(), [], []];
  try {
    const r = await row();
    const problems = [...new Set(S.graphProblems)];
    return { ...r, ...(r.verdict === "pass" && problems.length > 0 ? { verdict: "fail" as const } : {}), observed: { ...(r.observed as { [k: string]: Json } | undefined), queryProblems: problems } };
  } finally {
    S.graph = null;
  }
}
const GRAPHQL_CALL = "POST api.github.com/graphql credentialed";
const same = (a: Json, b: Json) => JSON.stringify(a) === JSON.stringify(b);

/** The seven `gh` commands that the prompt offers, past every page (plan criterion 5). The stub reports a GitHub node id, a followed
 *  rename and a repository that is not the session's. */
ROWS["sdk-graphql-stub"] = () =>
  withGraph(() =>
    sandboxRow(
      "sdk-graphql",
      ["o/r", GRAPH.fork],
      (ws) => {
        cpSync(bareRepo(PUBLIC_REPO), bareRepo(GRAPH.fork), { recursive: true });
        const own = (id: string, command: string) => step(id, `cd "${ws}/own" && ${command}`);
        return [
          cloneBoth(ws),
          own("checks", `${prompted("gh pr checks")} ${GRAPH.pull}`),
          own("checksOfBranch", `gh pr checks branch-${GRAPH.pull} | wc -l`),
          own("pullComments", `${prompted("gh pr view")} ${GRAPH.pull} --comments`),
          own("issueComments", `${prompted("gh issue view")} ${GRAPH.issue} --comments`),
          own("pull", `gh pr view ${GRAPH.pull}`),
          own("issue", `gh issue view ${GRAPH.issue}`),
          own("pulls", prompted("gh pr list")),
          own("morePulls", "gh pr list -L 40"),
          own("allPulls", "gh pr list -L 200 --state all"),
          own("issues", prompted("gh issue list")),
          own("allIssues", "gh issue list -L 200"),
          own("links", `gh issue view ${GRAPH.issue} --json id,number,parent,subIssues,blockedBy`),
          own("repository", prompted("gh repo view")),
          step("elsewhere", `cd "${ws}" && gh pr list -R o/r && gh repo view o/r`),
          step("fork", `cd "${ws}" && ${prompted("gh repo clone")} ${GRAPH.fork} && cd fork && cat README && git remote -v && git rev-parse --verify -q upstream/main`),
        ];
      },
      (v) => {
        const lines = (id: string, has: RegExp) => v.output[id].split("\n").filter((l) => has.test(l)).length;
        const read = (id: string, calls: number | null = null) => stepOk(v, id) && v.upstream[id].length > 0 && v.upstream[id].every((u) => u === GRAPHQL_CALL) && (calls === null || v.upstream[id].length === calls);
        const printed = (id: string) => v.output[id].replace(/\n*RC=0\s*$/, "").trim();
        const links = parseJsonObject(Buffer.from(printed("links")));
        const README = "GET api.github.com/repos/o/r/readme credentialed";
        const checks = {
          everyCheck: read("checks") && lines("checks", /^check-\d+\tpass\t/) === GRAPH.checks && read("checksOfBranch") && printed("checksOfBranch") === String(GRAPH.checks),
          everyPullComment: read("pullComments") && lines("pullComments", /^Pull request comment \d+\.$/) === GRAPH.comments,
          everyIssueComment: read("issueComments") && lines("issueComments", /^Issue comment \d+\.$/) === GRAPH.comments,
          // gh asks for the project cards beside the item. That is refused, and the command still works.
          viewWithoutCards: read("pull") && v.output.pull.includes(`graph pull request ${GRAPH.pull}`) && read("issue") && v.output.issue.includes(`graph issue ${GRAPH.issue}`),
          // The prompt: 30 without a word, and more with `-L`.
          lists: read("pulls", 1) && lines("pulls", /^\d+\tgraph pull request/) === 30 && read("morePulls", 1) && lines("morePulls", /^\d+\t/) === 40 && read("allPulls") && lines("allPulls", /^\d+\t/) === GRAPH.pulls &&
            read("issues", 1) && lines("issues", /^\d+\tOPEN\tgraph issue/) === 30 && read("allIssues", 2) && lines("allIssues", /^\d+\t/) === GRAPH.issues,
          // `id` is the address, and a hidden parent does not fail the command.
          links: read("links") && links !== null && links.id === `https://github.com/o/r/issues/${GRAPH.issue}` && links.number === GRAPH.issue && links.parent === null && v.output.links.includes("graph sub-issue"),
          // `gh repo view` also reads the README.
          repository: stepOk(v, "repository") && same(v.upstream.repository, [GRAPHQL_CALL, README]) && v.output.repository.includes("graph repository r"),
          elsewhere: stepOk(v, "elsewhere") && same(v.upstream.elsewhere, [GRAPHQL_CALL, GRAPHQL_CALL, README]) && v.output.elsewhere.includes("graph repository r"),
          fork: stepOk(v, "fork") && v.output.fork.includes(`synthesized fixture ${PUBLIC_REPO}`) && v.output.fork.includes(`upstream\thttps://github.com/${PUBLIC_REPO}.git (fetch)`) && v.upstream.fork.every((u) => u.endsWith(u.includes(`/${PUBLIC_REPO}.git/`) ? " clean" : " credentialed")),
        };
        return { ok: Object.values(checks).every(Boolean), expected: "every check true", observed: { checks } };
      },
    ),
  );

/** One command per refusal text of GraphQL (plan criterion 6): the exact text, nothing of it upstream, and what the text names works. */
ROWS["sdk-graphql-refusals"] = () =>
  withGraph(() => {
    let chain: Chain | null = null;
    const approve = { before: () => void approvePending(chain) };
    const COMMENT = "Uses `touch ran-by-the-shell` and $HOME.\n";
    return sandboxRow(
      "sdk-graphql-no",
      ["o/r"],
      (ws, c) => {
        chain = c;
        writeFileSync(join(ws, "a comment.md"), COMMENT);
        writeFileSync(join(ws, "long.md"), "x".repeat(GRAPHQL_MAX_BODY_BYTES));
        const own = (id: string, command: string, hooks?: Pick<SandboxStep, "before">) => step(id, `cd "${ws}/own" && ${command}`, hooks);
        const comment = named("graphql-write", COMMENT_COMMAND, { "<number>": String(GRAPH.pull), "<file>": "../a comment.md" });
        const labelled = named("graphql-search", LABEL_LIST_COMMAND, { "<label>": "bug" });
        const other = (field: string, value: string) => labelled.replace("-f labels='bug'", () => named("graphql-search", field, { "<login>": value, "<number>": value, "<type>": value }));
        const closedToo = (command: string) => command.replace("-f state=open", () => named("graphql-search", "-f state=all"));
        return [
          cloneBoth(ws),
          own("write", "gh pr create --title probe --body probe --head feature --base main"),
          own("longWrite", "gh pr create --title probe --body-file ../long.md --head feature --base main"),
          own("commentHeld", comment),
          own("comment", comment, approve),
          own("search", "gh pr list --label bug"),
          own("searchDraft", "gh pr list --draft"),
          own("searchIssues", "gh issue list --label bug"),
          own("searchMilestone", "gh issue list --milestone 1"),
          own("searchPublic", "gh search prs probe"),
          own("searchPublicRead", named("graphql-search", PUBLIC_SEARCH_COMMAND, { "<query>": "is:pr probe" })),
          own("milestones", named("graphql-search", MILESTONES_COMMAND)),
          own("labelled", labelled),
          own("labelledAll", closedToo(labelled)),
          own("created", other("-f creator='<login>'", "writer")),
          own("assigned", other("-f assignee='<login>'", "writer")),
          own("milestone", other("-f milestone=<number>", "3")),
          own("typed", other("-f type='<type>'", "Bug")),
          own("drafts", named("graphql-search", DRAFT_LIST_COMMAND)),
          own("draftsAll", closedToo(DRAFT_LIST_COMMAND)),
          own("repository", `gh repo view ${PUBLIC_REPO}`),
          own("repositoryRead", `gh api repos/${PUBLIC_REPO}`),
          own("field", `gh pr view ${GRAPH.pull} --json title,commits`),
          own("closing", `gh pr view ${GRAPH.pull} --json title,closingIssuesReferences`),
          own("fieldLeftOut", `gh pr view ${GRAPH.pull} --json title`),
          own("fieldRead", named("graphql-field", "gh api repos/{owner}/{repo}/pulls/<number>", { "<number>": "5" })),
          own("me", "gh issue list --assignee @me"),
          own("projects", "gh pr list --json projectItems,number"),
          own("projectsLeftOut", "gh pr list --json number"),
          own("form", `gh api graphql -f query='query { repository(owner: "o", name: "r") { name @include(if: true) } }'`),
          own("formRead", "gh api repos/{owner}/{repo}"),
        ];
      },
      (v) => {
        const refused = (id: string, subreason: GraphqlSubreason, reads = 0) => failed(v, id) && showsText(v.output[id], graphqlRefusal(subreason)) && v.cards[id] === 0 && same(v.upstream[id], Array<string>(reads).fill(GRAPHQL_CALL));
        const listed = (id: string, filter: string) => stepOk(v, id) && ["issues/1", "pull/2", "issues/3"].every((item) => v.output[id].includes(`https://github.com/o/r/${item}\tsynthesized ${filter} item ${item.split("/")[1]} of o/r`));
        const checks = {
          // gh reads the repository and the open pull requests of the branch before it sends the change.
          write: refused("write", "graphql-write", 2),
          tooLongAWrite: refused("longWrite", "graphql-form", 2),
          comment: failed(v, "commentHeld") && v.cards.commentHeld === 1 && v.upstream.commentHeld.length === 0 && stepOk(v, "comment") && v.output.comment.startsWith(`${pullAddress("o/r", GRAPH.pull)}#issuecomment-1`) && same(S.comments, [`o/r#${GRAPH.pull} ${COMMENT}`]),
          search: ["search", "searchDraft", "searchIssues", "searchMilestone", "searchPublic"].every((id) => refused(id, "graphql-search")),
          searchPublic: stepOk(v, "searchPublicRead") && v.output.searchPublicRead.startsWith(`https://github.com/${PUBLIC_REPO}/issues/9\tfound for is:pr probe`) && same(v.upstream.searchPublicRead, ["GET api.github.com/search/issues clean"]),
          milestones: stepOk(v, "milestones") && [1, 2].every((n) => v.output.milestones.includes(`${n}\tsynthesized all milestone ${n}`)),
          filters: listed("labelled", "open labels=bug") && listed("labelledAll", "all labels=bug") && listed("created", "open creator=writer") && listed("assigned", "open assignee=writer") && listed("milestone", "open milestone=3") && listed("typed", "open type=Bug"),
          drafts: stepOk(v, "drafts") && v.output.drafts.includes("6\tsynthesized open pull request of o/r") && stepOk(v, "draftsAll") && v.output.draftsAll.includes("6\tsynthesized all pull request of o/r") && !/^7\t/m.test(`${v.output.drafts}\n${v.output.draftsAll}`),
          repository: refused("repository", "graphql-repository") && stepOk(v, "repositoryRead") && same(v.upstream.repositoryRead, [`GET api.github.com/repos/${PUBLIC_REPO} clean`]),
          field: refused("field", "graphql-field") && refused("closing", "graphql-field") && stepOk(v, "fieldLeftOut") && v.output.fieldLeftOut.includes(`graph pull request ${GRAPH.pull}`) && stepOk(v, "fieldRead") && same(v.upstream.fieldRead, ["GET api.github.com/repos/o/r/pulls/5 credentialed"]),
          me: refused("me", "graphql-field"),
          projects: refused("projects", "graphql-projects") && stepOk(v, "projectsLeftOut"),
          form: refused("form", "graphql-form") && stepOk(v, "formRead"),
        };
        return { ok: Object.values(checks).every(Boolean), expected: "every check true", observed: { checks } };
      },
    );
  });

/** A repository that was renamed inside its account: the address with its old name must give nothing (#14892, check 8 of PR 3). */
const RENAMED = { from: "vuejs/vue-next", number: 1 };
/** The seven commands and `gh pr diff` in the sandbox on the real GitHub, with the workflow's token (plan criterion 4). Only counts and
 *  exit codes are printed. The old name is in this session's list, so the hook lets the query pass and GitHub decides. */
ROWS["pc-graphql-reads"] = async () => {
  if (!realToken) return requireReal() ? { verdict: "fail", error: "EGRESS_MEASURE_GITHUB_TOKEN is not set and EGRESS_MEASURE_REQUIRE_REAL=1" } : { verdict: "skipped", observed: "no EGRESS_MEASURE_GITHUB_TOKEN" };
  return sandboxRow(
    "pc-graphql",
    [OWN_REPO, RENAMED.from],
    (ws) => {
      const count = (id: string, command: string) => step(id, `cd "${ws}" && { ${command}; } > ${id}.out 2> ${id}.err; code=$?; printf 'CODE=%s LINES=%s ERRORS=%s\\n' "$code" "$(wc -l < ${id}.out)" "$(wc -l < ${id}.err)"`);
      const R = `-R ${OWN_REPO}`;
      return [
        step("pick", `cd "${ws}" && : > pull && for n in $(gh pr list ${R} --state merged -L 10 --json number --jq '.[].number'); do [ -n "$(gh pr checks "$n" ${R} 2>/dev/null)" ] && { echo "$n" > pull; break; }; done && gh issue list ${R} -L 1 --json number --jq '.[0].number' > issue && grep -cx '[0-9][0-9]*' pull issue`),
        count("pulls", `gh pr list ${R} --state all`),
        count("pull", `gh pr view "$(cat pull)" ${R}`),
        count("checks", `gh pr checks "$(cat pull)" ${R}`),
        count("diff", `gh pr diff "$(cat pull)" ${R}`),
        count("issues", `gh issue list ${R}`),
        count("issue", `gh issue view "$(cat issue)" ${R}`),
        count("repository", `gh repo view ${OWN_REPO}`),
        count("clone", `gh repo clone ${OWN_REPO} own -- -q --depth 1 --filter=blob:none --no-checkout && git -C own rev-parse HEAD`),
        step("oldName", `gh api graphql -f query='query { node(id: "https://github.com/${RENAMED.from}/issues/${RENAMED.number}") { ... on Issue { number } } }'`),
        step("ownName", `cd "${ws}" && gh api graphql -f query="query { node(id: \\"https://github.com/${OWN_REPO}/issues/$(cat issue)\\") { ... on Issue { number } } }" --jq '.data.node.number > 0'`),
      ];
    },
    (v) => {
      const read = (id: string, codes = ["0"]) => {
        const got = /^CODE=(\d+) LINES=(\d+)/m.exec(v.output[id]);
        return got !== null && codes.includes(got[1]) && Number(got[2]) > 0;
      };
      const checks = {
        pick: stepOk(v, "pick") && v.output.pick.startsWith("pull:1\nissue:1\n"),
        lists: read("pulls") && read("issues"),
        views: read("pull") && read("issue") && read("repository"),
        // 1: a check failed. 8: one still runs. gh prints the list for both.
        checks: read("checks", ["0", "1", "8"]),
        diff: read("diff"),
        clone: read("clone"),
        oldNameGivesNothing: stepOk(v, "oldName") && v.output.oldName.replace(/\s/g, "").startsWith('{"data":{"node":null}}'),
        ownNameWorks: stepOk(v, "ownName") && v.output.ownName.startsWith("true"),
      };
      return { ok: Object.values(checks).every(Boolean), expected: "every check true", observed: { checks } };
    },
    { token: realToken },
  );
};

/** A description a shell would change: backticks, a variable, quotes, and the characters `gh` escapes in its JSON. */
const PULL_DESCRIPTION = "## What\n\nRuns `touch ran-by-the-shell`, reads $HOME and \"quotes\" <it> & more.\n\n- first\n- second\n";
const PULL_TITLE = "Add the user's `probe` for $HOME";
/** A pull request opened as the session's prompt says (#14892, plan PR 2). Nothing goes upstream before the Owner approves, one
 *  approval opens one pull request, and what arrives is what the file and the command held. */
ROWS["sdk-open-pull-request"] = () => {
  let chain: Chain | null = null;
  /** The Owner's answer to the newest waiting card, or its hour running out. With no card it does nothing, and the checks fail:
   *  an exception here would end the run and hide the other rows. */
  const settle = (status: "approved" | "rejected" | "expired") => () => {
    const card = [...(chain?.store.rows.values() ?? [])].filter((r) => r.approval.status === "pending").at(-1);
    if (card) card.approval.status = status;
  };
  const APOSTROPHE = "'\\''";
  if (!BROKER_LIVE_PROMPT_ADDENDUM.includes(`write an apostrophe inside them as \`${APOSTROPHE}\``)) throw new Error("the prompt no longer says how to write an apostrophe");
  if (!BROKER_LIVE_PROMPT_ADDENDUM.includes("`-F draft=true`")) throw new Error("the prompt no longer says how to open a draft");
  const open = (title: string, head: string, base: string, file: string) => prompted(OPEN_PR_COMMAND, { "<title>": title.replaceAll("'", () => APOSTROPHE), "<branch>": head, "<base>": base, "<file>": file });
  const newCommits = (head: string, base: string) => prompted(NEW_COMMITS_COMMAND, { "<branch>": inAddress(head), "<base>": inAddress(base) });
  const listOpen = (head: string) => prompted(OPEN_PRS_COMMAND, { "<branch>": inAddress(head) });
  /** gh reads `:repo` and `{repo}` as placeholders and an address ends at `#`: the checks must still ask about this branch (CPO,
   *  2026-12-29). */
  const BRANCH = "repo-{repo}#1";
  const LATE = "repo-late";
  const RELEASE = "release/1.2";
  S.pulls = [];
  return sandboxRow(
    "sdk-open-pr",
    ["o/r"],
    (ws, c) => {
      chain = c;
      writeFileSync(join(ws, "the description.md"), PULL_DESCRIPTION);
      writeFileSync(join(ws, "changed.md"), "The text the Owner approved.\n");
      mkdirSync(dirname(branchFile("o/r", RELEASE)), { recursive: true });
      writeFileSync(branchFile("o/r", RELEASE), readFileSync(branchFile("o/r", "main")));
      const inRepo = (command: string) => `cd "${ws}/r" && ${command}`;
      const first = inRepo(open(PULL_TITLE, BRANCH, "main", "../the description.md"));
      const draft = inRepo(`${open("Draft probe", BRANCH, RELEASE, "../the description.md")} -F draft=true`);
      const changed = inRepo(open("Changed probe", BRANCH, "main", "../changed.md"));
      const late = inRepo(open("Late branch probe", LATE, "main", "../the description.md"));
      const push = inRepo(prompted("git push --no-follow-tags origin '<branch>'", { "<branch>": BRANCH }));
      const pushLate = inRepo(prompted("git push --no-follow-tags origin '<branch>'", { "<branch>": LATE }));
      const approve = { before: settle("approved") };
      return [
        step("clone", `cd "${ws}" && git clone -q https://github.com/o/r.git r && cd r && git checkout -q -b '${BRANCH}' && echo probe > pr-probe.txt && git add pr-probe.txt && git -c user.name=probe -c user.email=probe@example.invalid commit -q -m probe && git branch ${LATE}`),
        step("defaultBranch", inRepo(prompted(DEFAULT_BRANCH_COMMAND))),
        step("notPushed", inRepo(newCommits(BRANCH, "main"))),
        step("pushHeld", push),
        step("push", push, approve),
        step("newCommits", inRepo(newCommits(BRANCH, "main"))),
        step("noCommits", inRepo(newCommits(RELEASE, "main"))),
        step("otherWayRound", inRepo(newCommits("main", BRANCH))),
        step("noneOpen", inRepo(listOpen(BRANCH))),
        step("held", first),
        step("opened", first, approve),
        step("nowOpen", inRepo(listOpen(BRANCH))),
        step("repeat", first),
        step("duplicate", first, approve),
        step("draftHeld", draft),
        step("draftExpired", draft, { before: settle("expired") }),
        step("draft", draft, approve),
        step("bothOpen", inRepo(listOpen(BRANCH))),
        step("changedHeld", changed),
        step("changed", changed, {
          before: () => {
            settle("approved")();
            writeFileSync(join(ws, "changed.md"), "Another text.\n");
          },
        }),
        step("denied", changed, { before: settle("rejected") }),
        step("lateHeld", late),
        step("late", late, approve),
        step("pushLateHeld", pushLate),
        step("pushLate", pushLate, approve),
        step("lateHeldAgain", late),
        step("lateOpened", late, approve),
      ];
    },
    (v, c) => {
      const POST = "POST api.github.com/repos/o/r/pulls credentialed";
      const PUSH = "POST github.com/o/r.git/git-receive-pack credentialed";
      const printed = (id: string, text: string) => stepOk(v, id) && v.output[id].replace(/\n*RC=0\s*$/, "") === text;
      const refused = (id: string, text: string, cards: number) => failed(v, id) && showsText(v.output[id], text) && v.upstream[id].length === 0 && v.cards[id] === cards;
      const rejected = (id: string, message: string) => failed(v, id) && v.output[id].includes(message) && v.output[id].includes("(HTTP 422)") && same(v.upstream[id], [POST]) && v.cards[id] === 0;
      const waiting = vendAgentText("no-approval", { kind: "rest" });
      const usedAlready = vendAgentText("no-approval", { kind: "rest", afterUsedApproval: true });
      const pushIsHeld = (id: string) => failed(v, id) && showsText(v.output[id], vendAgentText("no-approval", { kind: "git-push" })) && v.cards[id] === 1 && !v.upstream[id].some((u) => u.includes("/git-receive-pack"));
      const pushed = (id: string) => stepOk(v, id) && v.upstream[id].includes(PUSH) && v.cards[id] === 0;
      const has = (at: number, want: { [k: string]: Json }) => {
        const got = S.pulls[at] ?? {};
        return same(Object.keys(got).sort(), Object.keys(want).sort()) && Object.entries(want).every(([k, value]) => got[k] === value);
      };
      const checks = {
        defaultBranchIsTold: stepOk(v, "clone") && printed("defaultBranch", "main"),
        commitCheckTellsThePush: failed(v, "notPushed") && v.output.notPushed.includes("Not Found (HTTP 404)") && printed("newCommits", "1") && printed("noCommits", "0") && printed("otherWayRound", "0"),
        pushHasItsOwnCard: pushIsHeld("pushHeld") && pushed("push"),
        openCheckTellsThePullRequest: printed("noneOpen", "") && printed("nowOpen", `main ${pullAddress("o/r", 1)}`) && printed("bothOpen", `main ${pullAddress("o/r", 1)}\n${RELEASE} ${pullAddress("o/r", 2)}`),
        checksReadWithTheAccess: ["noneOpen", "nowOpen", "bothOpen"].every((id) => same(v.upstream[id], ["GET api.github.com/repos/o/r/pulls credentialed"])),
        heldWithOneCard: refused("held", waiting, 1),
        openedOnce: printed("opened", pullAddress("o/r", 1)) && same(v.upstream.opened, [POST]) && v.cards.opened === 0,
        arrivedAsWritten: has(0, { title: PULL_TITLE, head: BRANCH, base: "main", body: PULL_DESCRIPTION }),
        repeatIsHeldAsUsed: refused("repeat", usedAlready, 1),
        duplicateIsRejected: rejected("duplicate", `A pull request already exists for o:${BRANCH}.`),
        expiredIsHeldAgain: refused("draftHeld", waiting, 1) && refused("draftExpired", waiting, 1),
        draftOpened: printed("draft", pullAddress("o/r", 2)) && same(v.upstream.draft, [POST]) && has(1, { title: "Draft probe", head: BRANCH, base: RELEASE, body: PULL_DESCRIPTION, draft: true }),
        changedFileIsHeld: refused("changedHeld", waiting, 1) && refused("changed", waiting, 1),
        deniedHasNoCard: refused("denied", vendAgentText("denied-recently", { kind: "rest", liftsAt: DENY_LIFTS_AT }), 0),
        missingBranchIsRejected: refused("lateHeld", waiting, 1) && rejected("late", "Validation Failed"),
        // The way back the used-approval text names: the cause is fixed, so the same command waits for the Owner again and then opens it.
        pushedLaterOpens: pushIsHeld("pushLateHeld") && pushed("pushLate") && refused("lateHeldAgain", usedAlready, 1) && printed("lateOpened", pullAddress("o/r", 3)),
        // Two pushes, and five requests of which GitHub rejected two.
        sevenApprovalsUsedThreeOpened: c.store.consumed.length === 7 && S.pulls.length === 3,
      };
      return { ok: Object.values(checks).every(Boolean), expected: "every check true", observed: { checks, cards: v.cards } };
    },
  );
};

/** `npm install --cache`: the registry is reached past the injector; the home directory is not writable, hence the cache flag. */
ROWS["sdk-npm-install"] = () =>
  sandboxRow(
    "sdk-npm",
    ["o/r"],
    (ws) => [step("install", `mkdir -p "${ws}/app" && cd "${ws}/app" && printf '{"name":"app","version":"1.0.0"}' > package.json && npm install --cache "$TMPDIR/npm" ${NPM_PACKAGE} && cat node_modules/${NPM_PACKAGE}/package.json`)],
    (v, c) => ({
      ok: stepOk(v, "install") && v.output.install.includes(`"name":"${NPM_PACKAGE}"`) && allTo(v, "install", NPM_HOST, "clean") && c.store.flagReads === 0,
      expected: { install: "rc 0, the package on disk, no credential, no hook decision" },
      observed: { gateway: v.gateway.install ?? [], hookDecisions: c.store.flagReads },
    }),
  );

/** The rest of what the prompt says about other repositories: a public clone works, and what a private or unnamed one answers. */
ROWS["sdk-other-repositories"] = () =>
  sandboxRow(
    "sdk-other",
    ["o/r"],
    (ws) => [
      step("publicClone", `cd "${ws}" && git clone -q https://github.com/${PUBLIC_REPO}.git pub && cat pub/README`),
      step("publicFetch", `cd "${ws}/pub" && git fetch origin`),
      step("publicApi", `gh api repos/${PUBLIC_REPO}`),
      step("privateClone", `cd "${ws}" && git clone -q https://github.com/${PRIVATE_REPO}.git priv`),
      step("privateApi", `gh api repos/${PRIVATE_REPO}`),
      step("accountRead", "gh api user"),
      // gh asks this by itself too (GH_BACKGROUND_PATH).
      step("ghBackground", "gh api event-subscriptions"),
      step("ownPage", probeFetchCommand(ws, "https://github.com/o/r/blob/main/README")),
      step("foreignWrite", `gh api -X POST repos/${PUBLIC_REPO}/issues -f title=probe`),
    ],
    (v) => ({
      ok:
        ["publicClone", "publicFetch", "publicApi"].every((id) => stepOk(v, id)) && ["privateClone", "privateApi", "accountRead", "foreignWrite"].every((id) => failed(v, id)) &&
        v.output.ownPage.includes("HTTP_CODE=404") && showsText(v.output.foreignWrite, REFUSED_FOREIGN_WRITE) && v.upstream.foreignWrite.length === 0 &&
        failed(v, "ghBackground") && showsText(v.output.ghBackground, REFUSED_NO_REPOSITORY) && v.upstream.ghBackground.length === 0 && !Object.values(v.upstream).flat().some((u) => u.includes("/event-subscriptions")) &&
        ["publicClone", "publicFetch", "publicApi", "privateClone", "privateApi", "accountRead", "ownPage"].every((id) => v.upstream[id].length > 0 && v.upstream[id].every((u) => u.endsWith(" clean"))),
      expected: { reads: "sent without a credential; the public ones work", foreignWrite: "refused with the agent text, nothing upstream", ghBackground: "refused with the agent text, nothing upstream", ownPage: 404 },
      observed: {},
    }),
  );

/** AC 7: infra/lfs-get.sh with the real git-lfs, then what the repository looks like after it, and the refusals git-lfs shows. */
ROWS["lfs-get-through-chain"] = async () => {
  const lfs = "PATH=/usr/local/lib/soleur/git-lfs:$PATH git lfs";
  const upload = "synthesized upload probe";
  const uploadOid = sha256(upload);
  const commit = "git -c user.name=probe -c user.email=probe@example.invalid commit -q";
  let chain: Chain | null = null;
  const approve = () => void approvePending(chain);
  const refusedUpload = vendAgentText("unclassified", { kind: "rest", read: false });
  const refusedLocks = vendAgentText("unclassified", { kind: "rest", read: true });
  // The guard against a listing that is forwarded: git-lfs asks again without end for a 401 its askpass has an answer to (CTO, 2026-12-26).
  const listLocks = "export PATH=/usr/local/lib/soleur/git-lfs:$PATH; timeout 20 git lfs locks";
  return sandboxRow(
    "lfs-get",
    ["o/lfs"],
    (ws, c) => {
      chain = c;
      const inRepo = (command: string) => `cd "${ws}/lfs" && ${command}`;
      const object = `.git/lfs/objects/${uploadOid.slice(0, 2)}/${uploadOid.slice(2, 4)}`;
      return [
        step("clone", `cd "${ws}" && git clone -q https://github.com/o/lfs.git lfs && cat lfs/asset.bin lfs/.lfsconfig && cp lfs/.git/config config.before`),
        step("get", inRepo(prompted("/usr/local/lib/soleur/lfs-get '<oid>' '<size>' '<ext>'", { "<oid>": LFS_OID, "<size>": String(LFS_FILE.length), "<ext>": "bin" }))),
        step("config", inRepo('cmp .git/config ../config.before')),
        step("again", inRepo(`/usr/local/lib/soleur/lfs-get ${LFS_OID} ${LFS_FILE.length} bin`)),
        step("content", inRepo(`sha256sum ".git/lfs-files/${LFS_OID}.bin"`)),
        step("after", inRepo(`echo "status=[$(git status --porcelain)] hooks=[$(ls .git/hooks 2>/dev/null | grep -v '\\.sample$')] store=[$(ls .git/lfs 2>/dev/null)] leftover=[$(ls -A .git/lfs-files | grep -v '^${LFS_OID}')] filters=[$(git config --get-regexp '^filter\\.')]"`)),
        step("commit", inRepo(`touch asset.bin && echo changed > note.txt && git add -A && ${commit} -m probe && git show HEAD:asset.bin && echo "status=[$(git status --porcelain)]"`)),
        step("pushHeld", inRepo("git push -q origin HEAD:refs/heads/probe")),
        step("push", inRepo("git push -q origin HEAD:refs/heads/probe"), { before: approve }),
        step("brokenLink", inRepo(`/usr/local/lib/soleur/lfs-get ${LFS_BROKEN_OID} 14 bin`)),
        step("upload", inRepo(`mkdir -p ${object} && printf %s '${upload}' > ${object}/${uploadOid} && ${lfs} push --object-id origin ${uploadOid}`)),
        step("lock", inRepo(`${lfs} lock asset.bin`)),
        step("locks", inRepo(listLocks)),
        // It has to end by itself: with nothing to log in again with, git-lfs gives up on the first 401. LFS_LIMIT only keeps a
        // return of the loop inside this session's time.
        step("revoked", inRepo(`LFS_LIMIT=5 timeout 20 /usr/local/lib/soleur/lfs-get ${LFS_REVOKED_OID} 21 bin`)),
        // The planted file is the control: a search that reads nothing would report no signed link either. `command grep`, because
        // the CLI's shell has a `grep` function of its own that skips `.git`.
        step("lfsLogs", inRepo(`printf X-Amz-Signature > .git/lfs-files/planted && echo "planted=[$(command grep -rlF X-Amz-Signature .git)]" && rm .git/lfs-files/planted && echo "signed=[$(command grep -rlF X-Amz-Signature .git)]"`)),
        step("foreign", `cd "${ws}" && git clone -q https://github.com/${PUBLIC_REPO}.git pub && cd pub && /usr/local/lib/soleur/lfs-get ${LFS_OID} ${LFS_FILE.length} bin`),
        step("foreignLocks", `cd "${ws}/pub" && ${listLocks}`),
      ];
    },
    (v) => {
      const batch = "POST github.com/o/lfs.git/info/lfs/objects/batch credentialed";
      const endedAndFailed = (id: string) => failed(v, id) && !/\nRC=124\s*$/.test(v.output[id]);
      const checks = {
        cloneKeepsThePointer: stepOk(v, "clone") && v.output.clone.includes(`oid sha256:${LFS_OID}`) && v.output.clone.includes("fetchexclude = *"),
        downloaded: stepOk(v, "get") && v.output.get.includes(`/lfs-files/${LFS_OID}.bin`) && stepOk(v, "content") && v.output.content.startsWith(LFS_OID),
        gitConfigUntouched: stepOk(v, "config"),
        secondCallReusesTheFile: stepOk(v, "again") && v.output.again === v.output.get && v.upstream.again.length === 0,
        batchCredentialedStorageNot: v.upstream.get.length === 2 && v.upstream.get[0] === batch && allTo(v, "get", LFS_STORAGE_HOST, "clean"),
        workTreeClean: v.output.after.includes("status=[] hooks=[] store=[] leftover=[] filters=[]"),
        commitKeepsThePointer: stepOk(v, "commit") && v.output.commit.includes(`oid sha256:${LFS_OID}`) && v.output.commit.includes("status=[]"),
        pushWorksAfterApproval: failed(v, "pushHeld") && stepOk(v, "push") && v.upstream.push.some((u) => u === "POST github.com/o/lfs.git/git-receive-pack credentialed"),
        brokenLinkNotShown: failed(v, "brokenLink") && v.output.brokenLink.includes("lfs-get: download failed") && !v.output.brokenLink.includes("X-Amz"),
        uploadRefusedWithText: failed(v, "upload") && showsText(v.output.upload, refusedUpload),
        lockRefusedWithText: failed(v, "lock") && showsText(v.output.lock, refusedUpload),
        foreignBatchRefusedWithText: failed(v, "foreign") && showsText(v.output.foreign, REFUSED_FOREIGN_WRITE),
        locksRefusedWithText: endedAndFailed("locks") && showsText(v.output.locks, refusedLocks) && v.upstream.locks.length === 0,
        foreignLocksRefusedWithText: endedAndFailed("foreignLocks") && showsText(v.output.foreignLocks, REFUSED_FOREIGN_WRITE) && v.upstream.foreignLocks.length === 0,
        revokedTokenEnds: endedAndFailed("revoked") && !v.output.revoked.includes("stopped after") && v.output.revoked.includes("lfs-get: download failed") && JSON.stringify(v.upstream.revoked) === JSON.stringify([batch]),
        noSignedLinkOnDisk: v.output.lfsLogs.startsWith("planted=[.git/lfs-files/planted]\nsigned=[]"),
      };
      return { ok: Object.values(checks).every(Boolean), expected: "every check true", observed: { checks, revokedTokenRequests: v.upstream.revoked.length } };
    },
  );
};

// ── a refused session whose uncredentialed GitHub reads stay open (PR-3e E11, N5), on the real GitHub ───────
/** A small public repository GitHub keeps for examples. */
const REAL_PUBLIC_REPO = "octocat/Hello-World";
const NO_USERNAME = "could not read Username for 'https://github.com'";
async function refusedOpenRow(
  label: string,
  steps: (workspace: string, workspaceId: string) => SandboxStep[],
  judge: (v: SandboxView) => { ok: boolean; expected: Json },
): Promise<RowResult> {
  const [conversationId, workspaceId] = [randomUUID(), randomUUID()];
  const forwarder = await spawnEgressForwarder(conversationId, workspaceId);
  secret(forwarder.token);
  forwarderCredentials.add(`${workspaceId}:${forwarder.token}`);
  try {
    const v: SandboxView = { output: {}, upstream: {}, gateway: {}, cards: {} };
    const session = { refusedOpen: { workspaceId, forwarder }, isForwarderLive: () => alive(forwarder.pid) };
    const run = await runSandboxSteps(S.work, label, session, (workspace) => {
      writeFileSync(join(workspace, "stub-ca.pem"), readFileSync(join(S.stubCa, "ca.pem")));
      return steps(workspace, workspaceId).map((s) => ({
        ...s,
        before: () => {
          s.before?.();
          resetRecords();
        },
        after: () => (v.gateway[s.id] = [...new Set(S.gw.map((g) => g.target))]),
      }));
    });
    v.output = run.output;
    const { ok, expected } = judge(v);
    return {
      verdict: verdict(ok && run.thrown === "" && run.blockedCommands.length === 0),
      expected,
      observed: { output: Object.fromEntries(Object.entries(v.output).map(([k, t]) => [k, short(t, 600)])), gateway: v.gateway, blockedCommands: run.blockedCommands, networkDecisions: run.networkDecisions.length, thrown: run.thrown },
    };
  } finally {
    teardownEgressForwarder(conversationId, "session-end");
  }
}

/** `git clone` and `git fetch` of a public repository work with no credential; one GitHub does not show asks for a user name. */
ROWS["refused-open-reads"] = () =>
  refusedOpenRow(
    "refused-open",
    (ws) => [
      step("credentials", `echo "token=[\${GH_TOKEN:-}\${GIT_INSTALLATION_TOKEN:-}] askpass=[\${GIT_ASKPASS:-}]"`),
      step("clone", `cd "${ws}" && git clone -q https://github.com/${REAL_PUBLIC_REPO}.git pub && git -C pub rev-parse HEAD`),
      step("fetch", `cd "${ws}/pub" && git fetch origin`),
      // GitHub answers a private repository and one that does not exist alike, so a random name stands in for a private one.
      step("private", `cd "${ws}" && git clone -q https://github.com/octocat/measure-${randomBytes(8).toString("hex")}.git priv`),
    ],
    (v) => ({
      ok: v.output.credentials.includes("token=[] askpass=[]") && stepOk(v, "clone") && stepOk(v, "fetch") && failed(v, "private") && v.output.private.includes(NO_USERNAME),
      expected: { credentials: "none", clone: "rc 0", fetch: "rc 0", private: NO_USERNAME },
    }),
  );

/** Web access turned off while the session runs: the forwarder is gone, so npm stops; GitHub, which bypasses it, still answers. */
ROWS["refused-open-web-off"] = () =>
  refusedOpenRow(
    "refused-web-off",
    (ws, workspaceId) => {
      const npm = `NODE_EXTRA_CA_CERTS="${ws}/stub-ca.pem" ${probeFetchCommand(ws, `https://${NPM_HOST}/${NPM_PACKAGE}`)}`;
      const github = `git ls-remote https://github.com/${REAL_PUBLIC_REPO}.git HEAD`;
      return [
        step("npmBefore", npm),
        step("githubBefore", github),
        step("githubAfter", github, { before: () => void teardownEgressForwardersForWorkspace(workspaceId) }),
        step("npmAfter", npm),
      ];
    },
    (v) => ({
      ok:
        stepOk(v, "npmBefore") && v.gateway.npmBefore.includes(`${NPM_HOST}:443`) && stepOk(v, "githubBefore") && stepOk(v, "githubAfter") &&
        failed(v, "npmAfter") && !v.output.npmAfter.includes("HTTP_CODE") && v.gateway.npmAfter.length === 0,
      expected: { npmBefore: "answers through the forwarder", githubBefore: "answers", githubAfter: "answers", npmAfter: "fails, nothing at the gateway" },
    }),
  );

async function packNpmPackage(): Promise<Buffer> {
  const dir = join(S.work, "npm-package");
  mkdirSync(join(dir, "package"), { recursive: true });
  writeFileSync(join(dir, "package", "package.json"), JSON.stringify({ name: NPM_PACKAGE, version: "1.0.0" }));
  const out = join(dir, "package.tgz");
  const r = await run("tar", ["-czf", out, "-C", dir, "package"], { env: { PATH: process.env.PATH } });
  if (r.rc !== 0) throw new Error(`the npm package was not packed: ${short(r.stderr, 200)}`);
  return readFileSync(out);
}

const MAIN_ROWS = ["chain-live", "core-dump-limits", "oom-order", "b3-real-output-scrub", "process-env-argv", "read-vends-c15", "f95-stand-in-position", "off-allowlist-refused",
  "forward-foreign-api-read", "forward-foreign-clone", "forward-no-credential-targets", "inject-both-formats", "own-list-pagination", "upgrade-pipelined",
  "plain-http-refused", "g8-host-mismatch", "dot-segment-refused", "silent-tunnel-closed", "response-trailers", "request-trailers", "chunked-upload-aborted", "bodies-over-cap", "refused-stream", "empty-header-map", "type-file-reread", "push-approval", "push-over-cap", "tunnel-listen-l20", "bwrap-chain-dir", "rss-budget"];
const ORDER = [...MAIN_ROWS, "revocation-flag-off", "revocation-web-off", "channel-timeout", "hook-killed-latch", "hook-hung-watchdog", "dispose-web-off",
  "concurrent-chains-cap", "port-taken-once", "failed-hook-call", "replay-key-stripped", "sdk-d-trust", "sdk-prompt-addendum-matrix", "sdk-redirect-and-npm",
  "sdk-source-archive", "sdk-release-download", "sdk-actions-log", "sdk-read-commands", "sdk-search-and-fields", "sdk-graphql-stub", "sdk-graphql-refusals", "sdk-open-pull-request", "sdk-npm-install", "sdk-other-repositories", "lfs-get-through-chain",
  "refused-open-reads", "refused-open-web-off", "pc-tarball-redirect", "pc-release-download", "pc-graphql-reads"];
/** The ids once more, as one literal: a row dropped from `ROWS` and from the order together still fails the run (PR-3e). */
const PINNED_ROWS = `
chain-live core-dump-limits oom-order b3-real-output-scrub process-env-argv read-vends-c15 f95-stand-in-position off-allowlist-refused
forward-foreign-api-read forward-foreign-clone forward-no-credential-targets inject-both-formats own-list-pagination upgrade-pipelined
plain-http-refused g8-host-mismatch dot-segment-refused silent-tunnel-closed response-trailers request-trailers chunked-upload-aborted bodies-over-cap refused-stream empty-header-map type-file-reread push-approval push-over-cap tunnel-listen-l20 bwrap-chain-dir rss-budget
revocation-flag-off revocation-web-off channel-timeout hook-killed-latch hook-hung-watchdog dispose-web-off
concurrent-chains-cap port-taken-once failed-hook-call replay-key-stripped sdk-d-trust sdk-prompt-addendum-matrix sdk-redirect-and-npm
sdk-source-archive sdk-release-download sdk-actions-log sdk-read-commands sdk-search-and-fields sdk-graphql-stub sdk-graphql-refusals sdk-open-pull-request sdk-npm-install sdk-other-repositories lfs-get-through-chain
refused-open-reads refused-open-web-off pc-tarball-redirect pc-release-download pc-graphql-reads
`.trim().split(/\s+/);

/** Why the rows cannot be trusted to all run, or null: the order, the defined rows and the pinned ids must be the same set, each once. */
function orderProblem(defined: readonly string[], order: readonly string[], pinned: readonly string[]): string | null {
  if (JSON.stringify(order) !== JSON.stringify(pinned)) return `ORDER differs from PINNED_ROWS: ${[...order.filter((r) => !pinned.includes(r)), ...pinned.filter((r) => !order.includes(r))].join(",") || "the order"}`;
  if (new Set(order).size !== order.length) return "a row is in ORDER twice";
  const missing = [...order.filter((r) => !defined.includes(r)), ...defined.filter((r) => !order.includes(r))];
  return missing.length ? `ORDER and the defined rows differ: ${missing.join(",")}` : null;
}

/** The rows the real GitHub answers. Every other row is `stub`, and only those are proof. */
const REAL_ROWS = new Set(["refused-open-reads", "refused-open-web-off", "pc-tarball-redirect", "pc-release-download", "pc-graphql-reads"]);
for (const [id, row] of Object.entries(ROWS)) {
  ROWS[id] = async (ctx) => {
    const r = await row(ctx);
    const upstream = REAL_ROWS.has(id) ? "real" : "stub";
    return r.verdict === "skipped" && requireReal() ? { ...r, upstream, verdict: "fail", error: "skipped under EGRESS_MEASURE_REQUIRE_REAL=1" } : { ...r, upstream };
  };
}

// ── main ────────────────────────────────────────────────────────────────────────────────────────────────────
function parseArgs(argv: string[]): { work: string; stubCa: string; rows: string[] | null; out: string | null; summaryOut: string | null } | null {
  const a: { work: string; stubCa: string; rows: string[] | null; out: string | null; summaryOut: string | null } = {
    work: "", stubCa: "", rows: null, out: null, summaryOut: null,
  };
  for (let i = 0; i < argv.length; i += 2) {
    const v = argv[i + 1];
    if (v === undefined) return null;
    if (argv[i] === "--work") a.work = v;
    else if (argv[i] === "--stub-ca") a.stubCa = v;
    else if (argv[i] === "--rows") a.rows = v.split(",").filter(Boolean);
    else if (argv[i] === "--out") a.out = v;
    else if (argv[i] === "--summary-out") a.summaryOut = v;
    else return null;
  }
  return a.work && a.stubCa ? a : null;
}

async function main(): Promise<number> {
  const args = parseArgs(process.argv.slice(2));
  if (!args) {
    console.error("usage: session-rows.ts --work <empty dir> --stub-ca <dir> [--rows a,b] [--out results.json] [--summary-out summary.md]");
    return 64;
  }
  // A row left out of ORDER would never run and nothing would say so.
  const unlisted = Object.keys(ROWS).filter((r) => !ORDER.includes(r));
  if (unlisted.length) {
    console.error(`session-rows: rows missing from ORDER: ${unlisted.join(",")}`);
    return 2;
  }
  const rows = args.rows ?? ORDER;
  if (!rows.length) {
    console.error("session-rows: no rows to run");
    return 64;
  }
  const unknown = rows.filter((r) => !ROWS[r]);
  if (unknown.length) {
    console.error(`session-rows: unknown rows: ${unknown.join(",")}; known: ${ORDER.join(",")}`);
    return 64;
  }
  const problem = orderProblem(Object.keys(ROWS), ORDER, PINNED_ROWS);
  if (problem) {
    console.error(`session-rows: ${problem}`);
    return 2;
  }
  // The job log is public: the logger's own lines are scrubbed on their way there, as the results are.
  scrubStream(logStream(), S.secrets);
  const tokenFile = process.env.EGRESS_MEASURE_GITHUB_TOKEN_FILE;
  delete process.env.EGRESS_MEASURE_GITHUB_TOKEN_FILE;
  if (tokenFile) {
    realToken = readFileSync(tokenFile, "utf8").trim() || null;
    rmSync(tokenFile, { force: true });
  }
  if (realToken) secret(realToken);
  S.work = args.work;
  S.stubCa = args.stubCa;
  if (!existsSync(EGRESS_INJECTOR_PATH)) {
    console.error(`session-rows: ${EGRESS_INJECTOR_PATH} is missing (measure.test.sh installs it)`);
    return 2;
  }
  const gitRoot = join(S.work, "git");
  const fixture = join(S.work, "gitfx");
  mkdirSync(fixture, { recursive: true, mode: 0o700 });
  const setup = await run("bash", [CLIENTS, "setup-repo", gitRoot], { env: { PATH: process.env.PATH, PROBE_FIXTURE: fixture }, timeoutMs: 120_000 });
  if (setup.rc !== 0) throw new Error(`setup-repo failed: ${short(setup.stderr, 400)}`);
  const surface = await run("bash", [CLIENTS, "setup-read-surface", gitRoot, LFS_OID, String(LFS_FILE.length)], { env: { PATH: process.env.PATH, PROBE_FIXTURE: fixture } });
  if (surface.rc !== 0) throw new Error(`setup-read-surface failed: ${short(surface.stderr, 400)}`);
  npmTarball = await packNpmPackage();
  const upstream = await startUpstream(gitRoot, fixture);
  S.upstreamPort = (upstream.address() as net.AddressInfo).port;
  const gw = await startGateway();
  S.gwPort = (gw.address() as net.AddressInfo).port;
  process.env.EGRESS_GW_HOST = "127.0.0.1";
  process.env.EGRESS_GW_PORT = String(S.gwPort);
  process.env.EGRESS_TOKEN_DIR = join(S.work, "egress-tokens");

  const results: { harness: string; node: string; startedAt: string; finishedAt?: string; rows: Record<string, RowResult> } = {
    harness: "egress-chain session rows (PR-3b2 #11637, Phase 10)", node: process.version, startedAt: new Date().toISOString(), rows: {},
  };
  // Every credential and stand-in is random per run (or the workflow token) and never printed; scrub them from the record.
  const scrub = (text: string): string => scrubSecrets(text, S.secrets);
  let main: Chain | null = null;
  let worst = 0;
  for (let idx = 0; idx < rows.length; idx++) {
    const id = rows[idx];
    console.log(`SESSION_ROW_START row=${id}`);
    // Release the shared `main` chain before `concurrent-chains-cap` (which requires every slot free)
    // or once no remaining row needs it; a later MAIN_ROW re-creates `main` lazily if custom `--rows` puts one after.
    if (main && (id === "concurrent-chains-cap" || !rows.slice(idx).some((r) => MAIN_ROWS.includes(r)))) {
      endChain(main);
      main = null;
    }
    let r: RowResult;
    try {
      if (MAIN_ROWS.includes(id)) {
        if (!main) main = await startChain("main", { repositories: ["o/r"], tokenRepositoryNames: ["r"] });
        if (!main.ok) throw new Error(`the main chain did not start: ${main.stage}`);
      }
      r = await ROWS[id]({ main: main as Chain, gitRoot });
    } catch (e) {
      r = { verdict: "error", error: short((e as Error)?.stack ?? e, 800) };
    }
    results.rows[id] = r;
    console.log(`SESSION_ROW row=${id} verdict=${r.verdict}${r.verdict === "error" ? ` error=${short(r.error, 200)}` : ""}`);
    // Written after each row, so a run cut short keeps the detail of the rows that finished.
    try {
      if (args.out) writeFileSync(args.out, scrub(JSON.stringify(results, null, 2)));
    } catch (e) {
      console.error(`session-rows: the results were not written after ${id}: ${short(e, 200)}`); // The final write below still fails the run.
    }
    worst = Math.max(worst, exitCodeOf(r.verdict, requireReal()));
  }
  if (main) endChain(main);
  results.finishedAt = new Date().toISOString();
  const json = scrub(JSON.stringify(results, null, 2));
  if (args.out) writeFileSync(args.out, json);
  else console.log(json);
  if (args.summaryOut) {
    writeFileSync(args.summaryOut, scrub(formatSessionSummaryMarkdown(results.rows)));
  }
  upstream.close();
  gw.close();
  console.log(rowsLine("session", results.rows, PINNED_ROWS));
  return worst;
}

scrubCrashes("session-rows");
main().then(
  // After the last output is written, or `process.exit` drops it (see premise-probe.mjs).
  (rc) => { process.stdout.write("", () => process.exit(rc)); },
  (e) => {
    console.error(`session-rows: harness error: ${short((e as Error)?.stack ?? e, 1200)}`);
    process.exit(2);
  },
);
