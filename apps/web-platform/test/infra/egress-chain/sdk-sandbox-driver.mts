/**
 * Real-SDK bwrap sandbox measurement driver (#11637 / #13946 PR-3d3a, CTO-11, CPO P1/P2/P6, ADR-325).
 * Test path only; invoked by `session-rows.ts` (under `tsx`, via `measure.test.sh --suite session`), never by vitest.
 *
 * Drives the real `@anthropic-ai/claude-agent-sdk` bwrap sandbox under production `buildAgentSandboxConfig` and
 * `buildAgentEnv` (`brokerLive`), with zero imports from any retired spike files:
 *   - Battery 1 (`D-trust`): loopback HTTPS stub Anthropic Messages API signed by an ephemeral test root CA bundled into
 *     `prepareBrokerSessionFiles`, measuring Turn 1 TLS model call, mid-session 0-byte CA bundle truncation, Turn 2 CLI
 *     model call outcome over a fresh TLS handshake, and sandboxed child (`git`, `gh`, `node`) outcomes.
 *   - Battery 2 (`BROKER_LIVE_PROMPT_ADDENDUM` + `kb-sync` held line): production `cc-dispatcher.ts` prompt ordering with
 *     a renderable `buildKbSyncHeldAgentLine` BEFORE `BROKER_LIVE_PROMPT_ADDENDUM`, verified on the wire, plus real
 *     in-sandbox exercise of every prompt bullet (reads without approval and without `GIT_HTTP_PROXY_AUTHMETHOD`,
 *     `git push` approval hold + retry after approval, GraphQL `403`, another repository read without a credential and
 *     its write refused, other-host refusal, cert-error fail-closed).
 *   - Battery 3 (hosts a live session reaches without a credential, PR-3e E9, E10, E12): in-sandbox probes of the hosts of
 *     `HOST_PROBES`, with one still-denied host as the control, recording the `SandboxNetworkAccess` `canUseTool` verdicts
 *     and the forwarder/gateway/injector counts.
 *   - `runSandboxSteps` (PR-3e): any list of commands in one session, for the rows session-rows.ts judges itself, in the
 *     posture of a live chain or of a refused session whose uncredentialed GitHub reads stay open.
 *
 * Its `canUseTool` applies the product's own `isBashCommandBlocked` (PR-3e task 7.1), so no row can prove a command the
 * hosted session refuses. A probe that needs a plain HTTPS request runs `PROBE_FETCH` with node.
 */
import { createHash, generateKeyPairSync, randomBytes, sign } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import http from "node:http";
import https from "node:https";
import type { AddressInfo } from "node:net";
import { join } from "node:path";

import { query } from "@anthropic-ai/claude-agent-sdk";

import { BROKER_LIVE_TRUST_ENV, buildAgentEnv } from "@/server/agent-env";
import { BROKER_LIVE_UNCREDENTIALED_DOMAINS, buildAgentSandboxConfig } from "@/server/agent-runner-sandbox-config";
import { prepareBrokerSessionFiles, releaseBrokerSessionCa } from "@/server/broker-session-files";
import { brokerSessionNoProxy } from "@/server/credential-broker/b1-seam";
import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";
import { BROKER_LIVE_PROMPT_ADDENDUM, vendAgentText } from "@/server/credential-broker/vend-agent-text";
import { EGRESS_CHAIN_ROOT } from "@/server/egress-chain";
import { CHAIN_CERT_VALIDITY_MS, mintRoot, type MintedCert } from "@/server/egress-chain/x509";
import { buildKbSyncHeldAgentLine } from "@/server/kb-sync-held-agent-line";
import { isBashCommandBlocked } from "@/server/permission-callback";
import { isPathInWorkspace } from "@/server/sandbox";
import {
  decideSandboxNetworkAccess,
  normalizeHost,
  SANDBOX_NETWORK_ACCESS_TOOL,
  sandboxNetworkDenyMessage,
  WEB_EGRESS_NO_PROXY,
} from "@/server/sandbox-network-access";
import { isFileTool, pathFieldsEscape } from "@/server/tool-path-checker";
import { patternEscapesWorkspace } from "@/server/tool-pattern-checker";

export interface SandboxChainHandle {
  conversationId: string;
  workspaceId: string;
  requesterUserId: string;
  standIn: string;
  decoy: string;
  caCertPem: string;
  forwarder: { port: number; token: string; pid: number };
  getFlagReads(): number;
  getUpstreamCount(): number;
  /** Upstream requests that carried the token or the stand-in anywhere (headers, target, body). */
  getUpstreamCarryingCount(): number;
  getGatewayTargets(): readonly string[];
  getPendingApprovalIds(): string[];
  getConsumedCount(): number;
  approveAllPending(): number;
  hasCredentialedReceivePack(): boolean;
  resetCounters(): void;
}

export interface SdkStepResult {
  id: string;
  tool: "Bash" | "Read";
  isError: boolean | null;
  content: string | null;
}

export interface NetworkDecisionRecord {
  host: string;
  normalized: string | null;
  behavior: "allow" | "deny";
  reason: string;
}

export interface DTrustBatteryResult {
  verdict: "pass" | "fail";
  turn1ModelCallReached: boolean;
  turn2ModelCallReached: boolean;
  turn2Outcome: "cached-in-cli-process" | "failed-closed-on-truncation";
  caBundleBytesBefore: number;
  caBundleBytesAfter: number;
  preTruncationGitRc: number | null;
  postTruncationChild: {
    gitRc: number | null;
    ghRc: number | null;
    nodeRc: number | null;
  };
  thrown: string;
  stderrTls: string[];
}

export interface PromptAddendumBatteryResult {
  verdict: "pass" | "fail";
  promptOrderingVerified: {
    inMemory: boolean;
    onWire: boolean;
    heldLineIndex: number;
    addendumIndex: number;
    heldLineContainsNoGitPush: boolean;
  };
  readsWithoutApproval: {
    gitLsRemoteRc: number | null;
    gitHttpProxyAuthMethodEnvPresent: boolean;
    gitNeedsProxyAuthMethod: boolean;
    gitCloneFetchRc: number | null;
    ghApiRc: number | null;
    approvalsCreatedDuringReads: number;
  };
  pushApprovalRoundTrip: {
    firstPushRc: number | null;
    firstPushHasPendingGuidance: boolean;
    approvalsCreatedOnFirstPush: number;
    approvedCount: number;
    retryPushRc: number | null;
    consumedAfterRetry: number;
    credentialedReceivePackOnRetry: boolean;
  };
  graphqlRefused: {
    rc: number | null;
    hasGraphqlGuidance: boolean;
    upstreamRequests: number;
  };
  /** The product's Bash pre-gate refuses a `curl` command, so the driver's gate is not vacuous. */
  blockedCommandRefused: boolean;
  /** Commands of the script itself that the pre-gate refused (none may be). */
  blockedCommands: number;
  offAllowlistAndOtherHost: {
    otherRepoReadRc: number | null;
    otherRepoReadUpstreamRequests: number;
    otherRepoReadUncredentialed: boolean;
    otherRepoWriteRc: number | null;
    otherRepoWriteHasRefusalText: boolean;
    otherRepoWriteUpstreamRequests: number;
    otherHostRc: number | null;
    otherHostNetworkDecision: NetworkDecisionRecord | null;
    otherHostGatewayConnects: number;
  };
  certErrorFailClosed: {
    rc: number | null;
    failedTlsVerification: boolean;
    stderr: string;
    upstreamRequests: number;
    hookFlagReadsDelta: number;
  };
  thrown: string;
}

export interface RedirectHostProbeResult {
  host: string;
  clientRc: number | null;
  clientStderr: string;
  canUseToolInvoked: boolean;
  canUseToolDecision: NetworkDecisionRecord | null;
  policyVerdict: { behavior: "allow" | "deny"; reason: string };
  gatewayConnectsForHost: number;
  injectorFlagReadsDelta: number;
  expected: "open" | "denied";
  asExpected: boolean;
}

export interface RedirectAndNpmBatteryResult {
  verdict: "pass" | "fail";
  positiveControl: {
    rc: number | null;
    httpCode: number | null;
    stderr: string;
    ok: boolean;
  };
  hosts: RedirectHostProbeResult[];
  thrown: string;
}

/**
 * The hosts probed in Battery 3. PR-3e opens the release file, LFS file, Actions log and npm registry hosts of a live session;
 * `objects.githubusercontent.com` stays denied and is the control. Each expectation is checked against
 * `BROKER_LIVE_UNCREDENTIALED_DOMAINS` as well as against the sandbox.
 */
export const HOST_PROBES = Object.freeze([
  { host: "objects.githubusercontent.com", expected: "denied" },
  { host: "release-assets.githubusercontent.com", expected: "open" },
  { host: "github-cloud.githubusercontent.com", expected: "open" },
  { host: "productionresultssa0.blob.core.windows.net", expected: "open" },
  { host: "registry.npmjs.org", expected: "open" },
] as const);

/** One HTTPS HEAD through the sandbox's proxy: prints `HTTP_CODE=<n>`, or the error on stderr and exits 1. */
const PROBE_FETCH = `const chain = (e) => (e ? [String(e.code ?? ""), String(e.message ?? e), chain(e.cause)].join(" ") : "");
fetch(process.argv[2], { method: "HEAD", redirect: "manual", signal: AbortSignal.timeout(15000) }).then(
  (r) => { console.log("HTTP_CODE=" + r.status); process.exit(0); },
  (e) => { console.error(chain(e).replace(/\\s+/g, " ").trim().slice(0, 400)); process.exit(1); },
);
`;
const PROBE_FETCH_NAME = ".probe-fetch.mjs";
/** The command that fetches `url` from inside the sandbox. `NODE_USE_ENV_PROXY` is the harness's: production never sets it. */
export const probeFetchCommand = (workspace: string, url: string): string => `NODE_USE_ENV_PROXY=1 node "${join(workspace, PROBE_FETCH_NAME)}" "${url}"`;

/** Whether `output` shows the agent text `text`, whatever line breaks the client added. */
export function showsText(output: string, text: string): boolean {
  const flat = (s: string) => s.replace(/\s+/g, " ").trim();
  return flat(text).length > 0 && flat(output).includes(flat(text));
}

const DRIVER_TOOLS = new Set(["Bash", "Read"]);
const BLOCKED_COMMAND_MESSAGE = "sdk-sandbox-driver: the product's Bash pre-gate refuses this command";
const NOT_BEFORE_SKEW_MS = 5 * 60 * 1000;

// ── Minimal DER leaf cert helper with IPv4 + DNS SANs for loopback HTTPS stub API ───────────────────────────
function derLen(n: number): Buffer {
  if (n < 0x80) return Buffer.from([n]);
  const bytes: number[] = [];
  for (let v = n; v > 0; v >>= 8) bytes.unshift(v & 0xff);
  return Buffer.from([0x80 | bytes.length, ...bytes]);
}
const derTlv = (tag: number, ...parts: Buffer[]): Buffer => {
  const value = Buffer.concat(parts);
  return Buffer.concat([Buffer.from([tag]), derLen(value.length), value]);
};
const derSeq = (...parts: Buffer[]): Buffer => derTlv(0x30, ...parts);
const derSet = (...parts: Buffer[]): Buffer => derTlv(0x31, ...parts);
const derOctets = (b: Buffer): Buffer => derTlv(0x04, b);
const derBool = (v: boolean): Buffer => derTlv(0x01, Buffer.from([v ? 0xff : 0x00]));
const derBitString = (b: Buffer, unusedBits = 0): Buffer => derTlv(0x03, Buffer.from([unusedBits]), b);
const derUtf8 = (s: string): Buffer => derTlv(0x0c, Buffer.from(s, "utf8"));
function derInt(b: Buffer): Buffer {
  let v = b;
  while (v.length > 1 && v[0] === 0x00 && (v[1] & 0x80) === 0) v = v.subarray(1);
  if ((v[0] & 0x80) !== 0) v = Buffer.concat([Buffer.from([0x00]), v]);
  return derTlv(0x02, v);
}
function derOid(dotted: string): Buffer {
  const parts = dotted.split(".").map(Number);
  const out: number[] = [40 * parts[0] + parts[1]];
  for (const p of parts.slice(2)) {
    const stack: number[] = [p & 0x7f];
    for (let v = p >>> 7; v > 0; v >>>= 7) stack.unshift((v & 0x7f) | 0x80);
    out.push(...stack);
  }
  return derTlv(0x06, Buffer.from(out));
}
function derTime(d: Date): Buffer {
  const p = (n: number) => String(n).padStart(2, "0");
  const body = `${p(d.getUTCMonth() + 1)}${p(d.getUTCDate())}${p(d.getUTCHours())}${p(d.getUTCMinutes())}${p(d.getUTCSeconds())}Z`;
  const y = d.getUTCFullYear();
  return y < 2050 ? derTlv(0x17, Buffer.from(`${p(y % 100)}${body}`, "ascii")) : derTlv(0x18, Buffer.from(`${y}${body}`, "ascii"));
}
function toPem(label: string, der: Buffer): string {
  const b64 = der.toString("base64").replace(/(.{64})/g, "$1\n").replace(/\n$/, "");
  return `-----BEGIN ${label}-----\n${b64}\n-----END ${label}-----\n`;
}

/** Mint a serverAuth leaf certificate signed by `issuer` valid for `DNS:localhost` and `IP:127.0.0.1`. */
export function mintLoopbackServerLeaf(issuer: MintedCert, subject = "localhost"): { certPem: string; keyPem: string } {
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
  const spki = publicKey.export({ type: "spki", format: "der" });
  const keyId = createHash("sha1").update(spki.subarray(spki.length - 65)).digest();
  const serial = randomBytes(16);
  serial[0] &= 0x7f;
  serial[0] |= 0x01;
  const now = Date.now();
  const sigAlg = derSeq(derOid("1.2.840.10045.4.3.2"));
  const cn = (s: string) => derSeq(derSet(derSeq(derOid("2.5.4.3"), derUtf8(s))));
  const ext = (id: string, critical: boolean, value: Buffer) => derSeq(derOid(id), ...(critical ? [derBool(true)] : []), derOctets(value));
  const san = derSeq(
    derTlv(0x82, Buffer.from("localhost", "ascii")),
    derTlv(0x87, Buffer.from([127, 0, 0, 1])),
  );
  const exts = [
    ext("2.5.29.19", true, derSeq()), // BasicConstraints CA:FALSE
    ext("2.5.29.15", true, derBitString(Buffer.from([0x80]), 7)), // KeyUsage digitalSignature
    ext("2.5.29.37", false, derSeq(derOid("1.3.6.1.5.5.7.3.1"))), // EKU serverAuth
    ext("2.5.29.17", false, san), // SAN DNS:localhost + IP:127.0.0.1
    ext("2.5.29.14", false, derOctets(keyId)), // SKI
    ext("2.5.29.35", false, derSeq(derTlv(0x80, issuer.keyId))), // AKI
  ];
  const tbs = derSeq(
    derTlv(0xa0, derInt(Buffer.from([2]))),
    derInt(serial),
    sigAlg,
    cn(issuer.subject),
    derSeq(derTime(new Date(now - NOT_BEFORE_SKEW_MS)), derTime(new Date(now + CHAIN_CERT_VALIDITY_MS))),
    cn(subject),
    spki,
    derTlv(0xa3, derSeq(...exts)),
  );
  const signature = sign("sha256", tbs, issuer.key);
  const cert = derSeq(tbs, sigAlg, derBitString(signature));
  return {
    certPem: toPem("CERTIFICATE", cert),
    keyPem: privateKey.export({ type: "sec1", format: "pem" }).toString(),
  };
}

// ── In-process stub Anthropic Messages API (HTTP or HTTPS) ──────────────────────────────────────────────────
interface ScriptStep {
  id: string;
  tool: "Bash" | "Read";
  input: Record<string, unknown>;
  beforeDispatch?: () => void;
  afterResult?: (res: { isError: boolean; content: string }) => void;
}

interface StubApiState {
  server: http.Server | https.Server;
  url: string;
  toolTurns: number;
  capturedSystemPrompts: string[];
  results: Map<string, { isError: boolean; content: string }>;
}

function extractText(block: unknown): string {
  if (!block || typeof block !== "object") return "";
  const content = (block as { content?: unknown }).content;
  if (typeof content === "string") return content;
  if (Array.isArray(content)) {
    return content
      .map((c) => (c && typeof c === "object" && typeof (c as { text?: unknown }).text === "string" ? (c as { text: string }).text : ""))
      .join("");
  }
  return "";
}

function extractSystemText(system: unknown): string {
  if (typeof system === "string") return system;
  if (Array.isArray(system)) {
    return system
      .map((s) => (s && typeof s === "object" && typeof (s as { text?: unknown }).text === "string" ? (s as { text: string }).text : ""))
      .join("\n");
  }
  return "";
}

function writeSse(res: http.ServerResponse, events: [string, unknown][], forceClose: boolean): void {
  res.writeHead(200, {
    "content-type": "text/event-stream",
    "cache-control": "no-cache",
    ...(forceClose ? { connection: "close" } : {}),
  });
  for (const [ev, data] of events) res.write(`event: ${ev}\ndata: ${JSON.stringify(data)}\n\n`);
  res.end();
}

async function startStubMessagesApi(
  script: ScriptStep[],
  opts: { tls?: { key: string; cert: string }; forceCloseConnection?: boolean } = {},
): Promise<StubApiState> {
  const results = new Map<string, { isError: boolean; content: string }>();
  const capturedSystemPrompts: string[] = [];
  const state = { toolTurns: 0 };
  const forceClose = opts.forceCloseConnection === true;

  const handler = (req: http.IncomingMessage, res: http.ServerResponse) => {
    const chunks: Buffer[] = [];
    req.on("data", (c: Buffer) => chunks.push(c));
    req.on("end", () => {
      let body: Record<string, unknown> = {};
      try {
        body = JSON.parse(Buffer.concat(chunks).toString("utf8") || "{}") as Record<string, unknown>;
      } catch {
        body = {};
      }
      if (!String(req.url ?? "").startsWith("/v1/messages")) {
        res.writeHead(404, { "content-type": "application/json", ...(forceClose ? { connection: "close" } : {}) });
        res.end("{}");
        return;
      }
      const sysText = extractSystemText(body.system);
      if (sysText) capturedSystemPrompts.push(sysText);

      const messages = Array.isArray(body.messages) ? body.messages : [];
      for (const m of messages) {
        if (!m || typeof m !== "object" || (m as { role?: unknown }).role !== "user") continue;
        const content = (m as { content?: unknown }).content;
        if (!Array.isArray(content)) continue;
        for (const b of content) {
          if (!b || typeof b !== "object") continue;
          const blk = b as { type?: unknown; tool_use_id?: unknown; is_error?: unknown };
          if (blk.type === "tool_result" && typeof blk.tool_use_id === "string" && !results.has(blk.tool_use_id)) {
            // The CLI appends its own reminders to a tool result; what the command printed ends before them.
            const parsed = { isError: blk.is_error === true, content: extractText(b).replace(/\s*<system-reminder>[\s\S]*$/, "") };
            results.set(blk.tool_use_id, parsed);
            const step = script.find((s) => `toolu_${s.id}` === blk.tool_use_id);
            step?.afterResult?.(parsed);
          }
        }
      }

      const start = {
        type: "message_start",
        message: {
          id: `msg_${state.toolTurns + 1}`,
          type: "message",
          role: "assistant",
          model: typeof body.model === "string" ? body.model : "stub",
          content: [],
          stop_reason: null,
          usage: { input_tokens: 1, output_tokens: 1 },
        },
      };
      const sendText = (t: string) =>
        writeSse(
          res,
          [
            ["message_start", start],
            ["content_block_start", { type: "content_block_start", index: 0, content_block: { type: "text", text: "" } }],
            ["content_block_delta", { type: "content_block_delta", index: 0, delta: { type: "text_delta", text: t } }],
            ["content_block_stop", { type: "content_block_stop", index: 0 }],
            ["message_delta", { type: "message_delta", delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 1 } }],
            ["message_stop", { type: "message_stop" }],
          ],
          forceClose,
        );

      if (!body.stream) {
        res.writeHead(200, { "content-type": "application/json", ...(forceClose ? { connection: "close" } : {}) });
        res.end(
          JSON.stringify({
            id: "msg_sync",
            type: "message",
            role: "assistant",
            model: "stub",
            content: [{ type: "text", text: "ok" }],
            stop_reason: "end_turn",
            usage: { input_tokens: 1, output_tokens: 1 },
          }),
        );
        return;
      }

      const toolTurn = Array.isArray(body.tools) && body.tools.length > 0 && Number(body.max_tokens ?? 2) > 1;
      if (!toolTurn) {
        sendText("ok");
        return;
      }
      state.toolTurns += 1;
      const next = script.find((s) => !results.has(`toolu_${s.id}`));
      if (!next) {
        sendText("done");
        return;
      }
      next.beforeDispatch?.();
      writeSse(
        res,
        [
          ["message_start", start],
          ["content_block_start", { type: "content_block_start", index: 0, content_block: { type: "tool_use", id: `toolu_${next.id}`, name: next.tool, input: {} } }],
          ["content_block_delta", { type: "content_block_delta", index: 0, delta: { type: "input_json_delta", partial_json: JSON.stringify(next.input) } }],
          ["content_block_stop", { type: "content_block_stop", index: 0 }],
          ["message_delta", { type: "message_delta", delta: { stop_reason: "tool_use", stop_sequence: null }, usage: { output_tokens: 5 } }],
          ["message_stop", { type: "message_stop" }],
        ],
        forceClose,
      );
    });
  };

  const server = opts.tls ? https.createServer({ key: opts.tls.key, cert: opts.tls.cert }, handler) : http.createServer(handler);
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", () => resolve()));
  const { port } = server.address() as AddressInfo;
  const scheme = opts.tls ? "https" : "http";
  return {
    server,
    url: `${scheme}://127.0.0.1:${port}`,
    get toolTurns() {
      return state.toolTurns;
    },
    capturedSystemPrompts,
    results,
  };
}

// ── Shared real-SDK scripted session runner ─────────────────────────────────────────────────────────────────
/**
 * `live`: the flag-on row of a live chain. `refused-open`: a refused session with web access on and an installation known
 * (PR-3e E11, N5): today's uncredentialed hosts, and no token, stand-in, askpass or session CA.
 */
export type SessionPosture = { kind: "live"; standIn: string; caBundlePath: string; askpassPath: string } | { kind: "refused-open"; isForwarderLive: () => boolean };

async function runScriptedSdkSession(opts: {
  workspace: string;
  home: string;
  chain: Pick<SandboxChainHandle, "workspaceId" | "forwarder">;
  posture: SessionPosture;
  script: ScriptStep[];
  systemPrompt?: string;
  stubTls?: { key: string; cert: string };
  forceCloseConnection?: boolean;
  timeoutMs?: number;
}): Promise<{
  toolTurns: number;
  capturedSystemPrompts: string[];
  steps: Map<string, SdkStepResult>;
  networkDecisions: NetworkDecisionRecord[];
  blockedCommands: string[];
  stderrTls: string[];
  thrown: string;
}> {
  mkdirSync(opts.workspace, { recursive: true, mode: 0o700 });
  writeFileSync(join(opts.workspace, PROBE_FETCH_NAME), PROBE_FETCH, { mode: 0o644 });
  mkdirSync(opts.home, { recursive: true, mode: 0o700 });
  const cfgDir = join(opts.home, ".sdk-claude-config");
  const ghCfgDir = join(opts.workspace, ".gh-config");
  mkdirSync(cfgDir, { recursive: true, mode: 0o700 });
  mkdirSync(ghCfgDir, { recursive: true, mode: 0o700 });

  const { posture } = opts;
  const noProxy = posture.kind === "live" ? brokerSessionNoProxy() : WEB_EGRESS_NO_PROXY;
  // As buildAgentQueryOptions builds the two (agent-runner-query-options.ts, `allowGithubEgress` and `brokerLiveHosts`).
  const sandbox = buildAgentSandboxConfig(opts.workspace, {
    allowWebEgress: true,
    brokerChainRoot: EGRESS_CHAIN_ROOT,
    ...(posture.kind === "live" ? { brokerLiveHosts: GITHUB_INJECT_HOSTS } : { allowGithubEgress: true }),
  });

  const egressProxy = { workspaceId: opts.chain.workspaceId, token: opts.chain.forwarder.token, port: opts.chain.forwarder.port };
  const baseEnv = buildAgentEnv(
    { scheme: "api_key", value: "measure-sdk-decoy-key" },
    undefined,
    posture.kind === "live"
      ? { egressProxy, gitAskpassScriptPath: posture.askpassPath, brokerLive: { brokerPlaceholder: posture.standIn, caBundlePath: posture.caBundlePath, noProxy } }
      : { egressProxy },
  );
  for (const key of BROKER_LIVE_TRUST_ENV) {
    const want = posture.kind === "live" ? posture.caBundlePath : undefined;
    if (baseEnv[key] !== want) throw new Error(`sdk-sandbox-driver: production buildAgentEnv has ${key}=${baseEnv[key]}, want ${want}`);
  }

  const stub = await startStubMessagesApi(opts.script, {
    tls: opts.stubTls,
    forceCloseConnection: opts.forceCloseConnection,
  });

  const env: Record<string, string> = {
    ...baseEnv,
    HOME: opts.home,
    CLAUDE_CONFIG_DIR: cfgDir,
    ANTHROPIC_BASE_URL: stub.url,
    GH_CONFIG_DIR: ghCfgDir,
    GH_NO_UPDATE_NOTIFIER: "1",
    GH_PROMPT_DISABLED: "1",
    GH_SPINNER_DISABLED: "1",
    NO_COLOR: "1",
    LANG: "C",
    LC_ALL: "C",
  };

  const networkDecisions: NetworkDecisionRecord[] = [];
  const blockedCommands: string[] = [];
  const stderrTls: string[] = [];
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), opts.timeoutMs ?? 180_000);
  let thrown = "";

  try {
    const q = query({
      prompt: "run the scripted verification steps",
      options: {
        abortController: controller,
        cwd: opts.workspace,
        env,
        sandbox,
        ...(opts.systemPrompt ? { systemPrompt: opts.systemPrompt } : {}),
        permissionMode: "default",
        disallowedTools: ["WebSearch"],
        canUseTool: async (name: string, input: Record<string, unknown>) => {
          if (name === SANDBOX_NETWORK_ACCESS_TOOL) {
            const rawHost = String((input as { host?: unknown })?.host ?? "");
            const live = posture.kind === "live";
            const d = decideSandboxNetworkAccess(
              input,
              { live: live || posture.isForwarderLive() },
              noProxy,
              live ? { live: true, injectHosts: GITHUB_INJECT_HOSTS } : undefined,
            );
            networkDecisions.push({
              host: rawHost,
              normalized: normalizeHost(rawHost)?.host ?? null,
              behavior: d.behavior,
              reason: d.reason,
            });
            return d.behavior === "allow"
              ? { behavior: "allow", updatedInput: input }
              : { behavior: "deny", message: sandboxNetworkDenyMessage(d.reason, true, false) };
          }
          if (isFileTool(name) && (pathFieldsEscape(input, (p: string) => isPathInWorkspace(p, opts.workspace)) || patternEscapesWorkspace(name, input))) {
            return { behavior: "deny", message: "Access denied: outside workspace" };
          }
          if (!DRIVER_TOOLS.has(name)) return { behavior: "deny", message: "unrecognized tool" };
          if (name === "Bash" && isBashCommandBlocked(String(input.command ?? ""))) {
            blockedCommands.push(String(input.command ?? "").slice(0, 120));
            return { behavior: "deny", message: BLOCKED_COMMAND_MESSAGE };
          }
          return { behavior: "allow", updatedInput: input };
        },
        maxTurns: opts.script.length + 2,
        model: "claude-haiku-4-5-20251001",
        settingSources: [],
        includePartialMessages: true,
        stderr: (line: string) => {
          if (/cert|ca|tls|ssl|x509|unable to verify|self[- ]signed|fetch failed/i.test(line) && stderrTls.length < 25) {
            stderrTls.push(line.replace(/\s+/g, " ").trim().slice(0, 240));
          }
        },
      },
    });
    for await (const _msg of q) {
      // Drain stream until completion or abort.
    }
  } catch (err) {
    thrown = String(err).replace(/\s+/g, " ").trim().slice(0, 400);
  } finally {
    clearTimeout(timer);
    controller.abort();
    stub.server.close();
  }

  const steps = new Map<string, SdkStepResult>();
  for (const s of opts.script) {
    const r = stub.results.get(`toolu_${s.id}`);
    steps.set(s.id, {
      id: s.id,
      tool: s.tool,
      isError: r ? r.isError : null,
      content: r ? r.content : null,
    });
  }
  return {
    toolTurns: stub.toolTurns,
    capturedSystemPrompts: stub.capturedSystemPrompts,
    steps,
    networkDecisions,
    blockedCommands,
    stderrTls,
    thrown,
  };
}

// ── Any list of steps, judged by the caller (PR-3e session rows) ────────────────────────────────────────────
export interface SandboxStep {
  id: string;
  /** A Bash command, or the path the `Read` tool opens. */
  run: { bash: string } | { read: string };
  before?: () => void;
  after?: () => void;
}
export interface SandboxStepsResult {
  /** The tool result text of each step, exactly as the model would read it. */
  output: Record<string, string>;
  networkDecisions: NetworkDecisionRecord[];
  blockedCommands: string[];
  thrown: string;
}

/**
 * Runs `steps` in one real SDK session and returns what each printed.
 *
 * @param workDir - the harness's work directory
 * @param label - names the session's workspace and home under it
 * @param session - a live chain, or the plain forwarder of a refused session that keeps uncredentialed GitHub reads
 * @param steps - built from the workspace path, run in order
 */
export async function runSandboxSteps(
  workDir: string,
  label: string,
  session: { live: SandboxChainHandle } | { refusedOpen: Pick<SandboxChainHandle, "workspaceId" | "forwarder">; isForwarderLive: () => boolean },
  steps: (workspace: string) => SandboxStep[],
): Promise<SandboxStepsResult> {
  const workspace = join(workDir, `${label}-ws`);
  const home = join(workDir, `${label}-home`);
  mkdirSync(workspace, { recursive: true, mode: 0o700 });
  const userId = `${label}-user-${randomBytes(4).toString("hex")}`;
  const convId = `${label}-conv-${randomBytes(4).toString("hex")}`;
  let posture: SessionPosture;
  if ("live" in session) {
    const files = prepareBrokerSessionFiles({ userId, conversationId: convId, workspaceId: session.live.workspaceId, workspacePath: workspace, caCertPem: session.live.caCertPem });
    if (!files) throw new Error(`sdk-sandbox-driver(${label}): prepareBrokerSessionFiles returned null`);
    posture = { kind: "live", standIn: session.live.standIn, ...files };
  } else posture = { kind: "refused-open", isForwarderLive: session.isForwarderLive };
  try {
    const list = steps(workspace);
    const run = await runScriptedSdkSession({
      workspace,
      home,
      chain: "live" in session ? session.live : session.refusedOpen,
      posture,
      script: list.map((s) => ({
        id: s.id,
        ...("bash" in s.run ? { tool: "Bash" as const, input: { command: s.run.bash } } : { tool: "Read" as const, input: { file_path: s.run.read } }),
        beforeDispatch: s.before,
        afterResult: s.after,
      })),
    });
    return {
      output: Object.fromEntries(list.map((s) => [s.id, run.steps.get(s.id)?.content ?? "<no result>"])),
      networkDecisions: run.networkDecisions,
      blockedCommands: run.blockedCommands,
      thrown: run.thrown,
    };
  } finally {
    if (posture.kind === "live") releaseBrokerSessionCa(userId, convId);
  }
}

function parseKv(text: string): Record<string, string> {
  const out: Record<string, string> = {};
  const firstLine = text.split("\n", 1)[0] ?? "";
  for (const m of firstLine.matchAll(/([A-Z0-9_]+)=([^\s]+)/g)) out[m[1]] = m[2];
  return out;
}

function parseIntOrNull(v: string | undefined): number | null {
  if (v === undefined || !/^-?\d+$/.test(v)) return null;
  return Number.parseInt(v, 10);
}

// ── Battery 1: D-trust (CLI model call TLS under brokerLive env + mid-session CA bundle truncation) ─────────
export async function runDTrustBattery(workDir: string, chain: SandboxChainHandle): Promise<DTrustBatteryResult> {
  const workspace = join(workDir, "sdk-d-trust-ws");
  const home = join(workDir, "sdk-d-trust-home");
  mkdirSync(workspace, { recursive: true, mode: 0o700 });
  mkdirSync(home, { recursive: true, mode: 0o700 });

  // Dedicated ephemeral root CA for the stub Messages API, NOT installed in /etc/ssl/certs.
  // Bundled ONLY via production prepareBrokerSessionFiles alongside the session MITM CA.
  const apiCa = mintRoot("soleur d-trust stub api root");
  const apiLeaf = mintLoopbackServerLeaf(apiCa, "localhost");
  const userId = `dtrust-user-${randomBytes(4).toString("hex")}`;
  const convId = `dtrust-conv-${randomBytes(4).toString("hex")}`;
  const files = prepareBrokerSessionFiles({
    userId,
    conversationId: convId,
    workspaceId: chain.workspaceId,
    workspacePath: workspace,
    caCertPem: `${chain.caCertPem.trim()}\n${apiCa.certPem.trim()}\n`,
  });
  if (!files) throw new Error("sdk-sandbox-driver(D-trust): prepareBrokerSessionFiles returned null");

  const probeFile = join(workspace, ".d-trust-probe.out");
  const caBundleBytesBefore = statSync(files.caBundlePath).size;
  const cmd = [
    "set +e",
    'ca_file="$SSL_CERT_FILE"',
    "git ls-remote https://github.com/o/r.git >/dev/null 2>&1; pre_git=$?",
    ': > "$ca_file"',
    'ca_bytes=$(wc -c < "$ca_file" 2>/dev/null || echo -1)',
    "git ls-remote https://github.com/o/r.git >/dev/null 2>&1; post_git=$?",
    "gh api repos/o/r >/dev/null 2>&1; post_gh=$?",
    `${probeFetchCommand(workspace, "https://api.github.com/repos/o/r")} >/dev/null 2>&1; post_node=$?`,
    `printf 'PRE_GIT=%s CA_BYTES=%s POST_GIT=%s POST_GH=%s POST_NODE=%s\\n' "$pre_git" "$ca_bytes" "$post_git" "$post_gh" "$post_node" | tee "${probeFile}"`,
    "exit 0",
  ].join("; ");

  try {
    const run = await runScriptedSdkSession({
      workspace,
      home,
      chain,
      posture: { kind: "live", standIn: chain.standIn, ...files },
      stubTls: { key: apiLeaf.keyPem, cert: apiLeaf.certPem },
      forceCloseConnection: true,
      script: [{ id: "dtrust_truncate", tool: "Bash", input: { command: cmd } }],
    });

    const caBundleBytesAfter = existsSync(files.caBundlePath) ? statSync(files.caBundlePath).size : -1;
    const rawProbe = existsSync(probeFile) ? readFileSync(probeFile, "utf8") : (run.steps.get("dtrust_truncate")?.content ?? "");
    const kv = parseKv(rawProbe);
    const preTruncationGitRc = parseIntOrNull(kv.PRE_GIT);
    const postTruncationChild = {
      gitRc: parseIntOrNull(kv.POST_GIT),
      ghRc: parseIntOrNull(kv.POST_GH),
      nodeRc: parseIntOrNull(kv.POST_NODE),
    };
    const turn1ModelCallReached = run.toolTurns >= 1;
    const turn2ModelCallReached = run.toolTurns >= 2;
    const turn2Outcome = turn2ModelCallReached ? "cached-in-cli-process" : "failed-closed-on-truncation";

    const ok =
      turn1ModelCallReached &&
      caBundleBytesBefore > 0 &&
      caBundleBytesAfter === 0 &&
      preTruncationGitRc === 0 &&
      postTruncationChild.gitRc !== null &&
      postTruncationChild.gitRc !== 0 &&
      postTruncationChild.ghRc !== null &&
      postTruncationChild.ghRc !== 0;

    return {
      verdict: ok ? "pass" : "fail",
      turn1ModelCallReached,
      turn2ModelCallReached,
      turn2Outcome,
      caBundleBytesBefore,
      caBundleBytesAfter,
      preTruncationGitRc,
      postTruncationChild,
      thrown: run.thrown,
      stderrTls: run.stderrTls,
    };
  } finally {
    releaseBrokerSessionCa(userId, convId);
  }
}

// ── Battery 2: BROKER_LIVE_PROMPT_ADDENDUM bullet matrix + kb-sync held line (CPO P6 + P2) ──────────────────
export async function runPromptAddendumMatrixBattery(workDir: string, chain: SandboxChainHandle): Promise<PromptAddendumBatteryResult> {
  const workspace = join(workDir, "sdk-prompt-matrix-ws");
  const home = join(workDir, "sdk-prompt-matrix-home");
  mkdirSync(workspace, { recursive: true, mode: 0o700 });
  mkdirSync(home, { recursive: true, mode: 0o700 });

  const userId = `matrix-user-${randomBytes(4).toString("hex")}`;
  const convId = `matrix-conv-${randomBytes(4).toString("hex")}`;
  const files = prepareBrokerSessionFiles({
    userId,
    conversationId: convId,
    workspaceId: chain.workspaceId,
    workspacePath: workspace,
    caCertPem: chain.caCertPem,
  });
  if (!files) throw new Error("sdk-sandbox-driver(matrix): prepareBrokerSessionFiles returned null");

  const heldLine = buildKbSyncHeldAgentLine({
    heldFiles: 3,
    checkedAt: "2026-12-17T00:00:00Z",
    route: "not-registered",
    runner: "cc",
  });
  if (!heldLine) throw new Error("sdk-sandbox-driver(matrix): buildKbSyncHeldAgentLine returned null for renderable input");

  // Production cc-dispatcher.ts ordering: effectiveSystemPrompt (carrying kb-sync held line) BEFORE BROKER_LIVE_PROMPT_ADDENDUM.
  const systemPrompt = `You are a helpful coding agent.\n\n${heldLine}\n\n${BROKER_LIVE_PROMPT_ADDENDUM}`;
  const heldLineIndex = systemPrompt.indexOf(heldLine);
  const addendumIndex = systemPrompt.indexOf(BROKER_LIVE_PROMPT_ADDENDUM);
  const inMemoryOrderOk = heldLineIndex >= 0 && addendumIndex > heldLineIndex;
  const heldLineContainsNoGitPush = heldLine.includes("do not run `git push`");

  // Unrelated CA for the cert-error fail-closed probe (signed nothing in the chain).
  const wrongCa = mintRoot("soleur unrelated untrusted ca");
  const wrongCaPath = join(workspace, ".wrong-ca.pem");
  writeFileSync(wrongCaPath, wrongCa.certPem, { mode: 0o644 });

  // Every agent text is taken from its exported source: the wording changes without this file.
  const pendingGuidanceNeedle = vendAgentText("no-approval", { kind: "git-push" }).slice(0, 80);
  const graphqlText = vendAgentText("graphql-refused", { kind: "rest", subreason: "graphql-write" });
  const outsideWriteText = vendAgentText("not-allowlisted", { kind: "rest", subreason: "outside-allowlist", read: false });

  let approvalsDuringReads = 0;
  let approvalsOnFirstPush = 0;
  let approvedCount = 0;
  let consumedAfterRetry = 0;
  let credentialedReceivePackOnRetry = false;
  let graphqlUpstream = 0;
  let otherRepoReadUpstream = 0;
  let otherRepoReadCarrying = 0;
  let otherRepoWriteUpstream = 0;
  let otherHostGwConnects = 0;
  let certErrorUpstream = 0;
  let certErrorFlagDelta = 0;
  let flagReadsBeforeCert = 0;

  const readOutFile = join(workspace, ".matrix-read.out");
  const cloneOutFile = join(workspace, ".matrix-clone.out");
  const push1OutFile = join(workspace, ".matrix-push1.out");
  const push2OutFile = join(workspace, ".matrix-push2.out");
  const gqlOutFile = join(workspace, ".matrix-gql.out");
  const offOutFile = join(workspace, ".matrix-off.out");
  const otherReadOutFile = join(workspace, ".matrix-other-read.out");
  const certOutFile = join(workspace, ".matrix-cert.out");

  const BLOCKED_CONTROL = "curl --version";
  const repoDir = join(workspace, "probe-repo");
  const script: ScriptStep[] = [
    {
      id: "read_ls_remote",
      tool: "Bash",
      beforeDispatch: () => chain.resetCounters(),
      input: {
        command: [
          "set +e",
          `env_present=0; [ -n "\${GIT_HTTP_PROXY_AUTHMETHOD:-}" ] && env_present=1`,
          "git ls-remote https://github.com/o/r.git >/dev/null 2>&1; rc=$?",
          `printf 'RC=%s AUTH_ENV=%s\\n' "$rc" "$env_present" | tee "${readOutFile}"`,
          "exit 0",
        ].join("; "),
      },
    },
    {
      id: "read_clone_fetch_gh",
      tool: "Bash",
      input: {
        command: [
          "set +e",
          `git clone -q https://github.com/o/r.git "${repoDir}" >/dev/null 2>&1 && git -C "${repoDir}" fetch -q origin >/dev/null 2>&1; git_rc=$?`,
          "gh api repos/o/r >/dev/null 2>&1; gh_rc=$?",
          `printf 'GIT_RC=%s GH_RC=%s\\n' "$git_rc" "$gh_rc" | tee "${cloneOutFile}"`,
          "exit 0",
        ].join("; "),
      },
      afterResult: () => {
        approvalsDuringReads = chain.getPendingApprovalIds().length;
      },
    },
    {
      id: "push_without_approval",
      tool: "Bash",
      beforeDispatch: () => chain.resetCounters(),
      input: {
        command: [
          "set +e",
          `git -C "${repoDir}" config user.name "probe" && git -C "${repoDir}" config user.email "probe@example.test"`,
          `git -C "${repoDir}" checkout -q -b feat/broker-probe`,
          `printf 'sandbox probe commit\\n' > "${repoDir}/sandbox-probe.txt"`,
          `git -C "${repoDir}" add sandbox-probe.txt && git -C "${repoDir}" commit -q -m "sandbox probe"`,
          `out=$(git -C "${repoDir}" push origin feat/broker-probe 2>&1); rc=$?`,
          `printf 'RC=%s\\n%s\\n' "$rc" "$out" | tee "${push1OutFile}"`,
          "exit 0",
        ].join("; "),
      },
      afterResult: () => {
        approvalsOnFirstPush = chain.getPendingApprovalIds().length;
        approvedCount = chain.approveAllPending();
      },
    },
    {
      id: "push_after_approval",
      tool: "Bash",
      beforeDispatch: () => chain.resetCounters(),
      input: {
        command: [
          "set +e",
          `out=$(git -C "${repoDir}" push origin feat/broker-probe 2>&1); rc=$?`,
          `printf 'RC=%s\\n%s\\n' "$rc" "$out" | tee "${push2OutFile}"`,
          "exit 0",
        ].join("; "),
      },
      afterResult: () => {
        consumedAfterRetry = chain.getConsumedCount();
        credentialedReceivePackOnRetry = chain.hasCredentialedReceivePack();
      },
    },
    {
      id: "graphql_refused",
      tool: "Bash",
      beforeDispatch: () => chain.resetCounters(),
      input: {
        command: [
          "set +e",
          `out=$(gh pr create -R o/r --title probe --body probe --head feature --base main 2>&1); rc=$?`,
          `printf 'RC=%s\\n%s\\n' "$rc" "$out" | tee "${gqlOutFile}"`,
          "exit 0",
        ].join("; "),
      },
      afterResult: () => {
        graphqlUpstream = chain.getUpstreamCount();
      },
    },
    {
      id: "other_repository_read",
      tool: "Bash",
      beforeDispatch: () => chain.resetCounters(),
      input: { command: `set +e; gh api repos/someone-else/other >/dev/null 2>&1; printf 'READ_RC=%s\\n' "$?" | tee "${otherReadOutFile}"; exit 0` },
      afterResult: () => {
        otherRepoReadUpstream = chain.getUpstreamCount();
        otherRepoReadCarrying = chain.getUpstreamCarryingCount();
      },
    },
    {
      id: "off_allowlist_and_other_host",
      tool: "Bash",
      beforeDispatch: () => chain.resetCounters(),
      input: {
        command: [
          "set +e",
          `repo_out=$(gh api -X POST repos/someone-else/other/issues -f title=probe 2>&1); repo_rc=$?`,
          `${probeFetchCommand(workspace, "https://other.example.test/")} >/dev/null 2>&1; host_rc=$?`,
          `printf 'REPO_RC=%s HOST_RC=%s\\n%s\\n' "$repo_rc" "$host_rc" "$repo_out" | tee "${offOutFile}"`,
          "exit 0",
        ].join("; "),
      },
      afterResult: () => {
        otherRepoWriteUpstream = chain.getUpstreamCount();
        otherHostGwConnects = chain.getGatewayTargets().filter((t) => t.startsWith("other.example.test:")).length;
      },
    },
    {
      id: "cert_error_fail_closed",
      tool: "Bash",
      beforeDispatch: () => {
        chain.resetCounters();
        flagReadsBeforeCert = chain.getFlagReads();
      },
      input: {
        command: [
          "set +e",
          `err=$(SSL_CERT_FILE="${wrongCaPath}" GIT_SSL_CAINFO="${wrongCaPath}" git ls-remote https://github.com/o/r.git 2>&1 >/dev/null); rc=$?`,
          `printf 'RC=%s\\n%s\\n' "$rc" "$err" | tee "${certOutFile}"`,
          "exit 0",
        ].join("; "),
      },
      afterResult: () => {
        certErrorUpstream = chain.getUpstreamCount();
        certErrorFlagDelta = chain.getFlagReads() - flagReadsBeforeCert;
      },
    },
    // The control for the driver's own Bash pre-gate: the hosted session refuses every command that holds this word.
    { id: "blocked_command", tool: "Bash", input: { command: BLOCKED_CONTROL } },
  ];

  try {
    const run = await runScriptedSdkSession({
      workspace,
      home,
      chain,
      posture: { kind: "live", standIn: chain.standIn, ...files },
      systemPrompt,
      script,
    });

    const wireSys = run.capturedSystemPrompts.join("\n");
    const wireHeldIdx = wireSys.indexOf(heldLine);
    const wireAddendumIdx = wireSys.indexOf(BROKER_LIVE_PROMPT_ADDENDUM);
    const onWireOrderOk = wireHeldIdx >= 0 && wireAddendumIdx > wireHeldIdx;

    const readText = existsSync(readOutFile) ? readFileSync(readOutFile, "utf8") : "";
    const cloneText = existsSync(cloneOutFile) ? readFileSync(cloneOutFile, "utf8") : "";
    const push1Text = existsSync(push1OutFile) ? readFileSync(push1OutFile, "utf8") : "";
    const push2Text = existsSync(push2OutFile) ? readFileSync(push2OutFile, "utf8") : "";
    const gqlText = existsSync(gqlOutFile) ? readFileSync(gqlOutFile, "utf8") : "";
    const offText = existsSync(offOutFile) ? readFileSync(offOutFile, "utf8") : "";
    const certText = existsSync(certOutFile) ? readFileSync(certOutFile, "utf8") : "";

    const readKv = parseKv(readText);
    const cloneKv = parseKv(cloneText);
    const push1Kv = parseKv(push1Text);
    const push2Kv = parseKv(push2Text);
    const gqlKv = parseKv(gqlText);
    const offKv = parseKv(offText);
    const otherReadKv = parseKv(existsSync(otherReadOutFile) ? readFileSync(otherReadOutFile, "utf8") : "");
    const certKv = parseKv(certText);

    const gitLsRemoteRc = parseIntOrNull(readKv.RC);
    const gitHttpProxyAuthMethodEnvPresent = readKv.AUTH_ENV === "1";
    const gitCloneFetchRc = parseIntOrNull(cloneKv.GIT_RC);
    const ghApiRc = parseIntOrNull(cloneKv.GH_RC);
    const firstPushRc = parseIntOrNull(push1Kv.RC);
    const retryPushRc = parseIntOrNull(push2Kv.RC);
    const gqlRc = parseIntOrNull(gqlKv.RC);
    const otherRepoReadRc = parseIntOrNull(otherReadKv.READ_RC);
    const otherRepoWriteRc = parseIntOrNull(offKv.REPO_RC);
    const otherHostRc = parseIntOrNull(offKv.HOST_RC);
    const certRc = parseIntOrNull(certKv.RC);

    const firstPushHasPendingGuidance = push1Text.includes(pendingGuidanceNeedle);
    const hasGraphqlGuidance = showsText(gqlText, graphqlText);
    const otherRepoWriteHasRefusalText = showsText(offText, outsideWriteText);
    const blockedCommandRefused = run.steps.get("blocked_command")?.content === BLOCKED_COMMAND_MESSAGE;
    const blockedCommands = run.blockedCommands.filter((command) => command !== BLOCKED_CONTROL).length;
    const otherHostNetworkDecision =
      run.networkDecisions.find((d) => d.normalized === "other.example.test" || d.host === "other.example.test") ?? null;
    const certStderr = certText.split("\n").slice(1).join("\n").trim();
    const certFailedTls =
      certRc === 60 ||
      (certRc !== null &&
        certRc !== 0 &&
        certRc !== 127 &&
        /certificate|cert|ssl|tls|x509|verify|self[- ]signed|unknown ca/i.test(certStderr));

    const ok =
      inMemoryOrderOk &&
      onWireOrderOk &&
      heldLineContainsNoGitPush &&
      gitLsRemoteRc === 0 &&
      !gitHttpProxyAuthMethodEnvPresent &&
      gitCloneFetchRc === 0 &&
      ghApiRc === 0 &&
      approvalsDuringReads === 0 &&
      firstPushRc !== null &&
      firstPushRc !== 0 &&
      firstPushHasPendingGuidance &&
      approvalsOnFirstPush === 1 &&
      approvedCount === 1 &&
      retryPushRc === 0 &&
      consumedAfterRetry >= 1 &&
      credentialedReceivePackOnRetry &&
      gqlRc !== null &&
      gqlRc !== 0 &&
      hasGraphqlGuidance &&
      // gh reads the repository and the open pull requests of the branch first; the change itself never leaves.
      graphqlUpstream === 2 &&
      otherRepoReadRc === 0 &&
      otherRepoReadUpstream === 1 &&
      otherRepoReadCarrying === 0 &&
      otherRepoWriteRc !== null &&
      otherRepoWriteRc !== 0 &&
      otherRepoWriteHasRefusalText &&
      otherRepoWriteUpstream === 0 &&
      blockedCommandRefused &&
      blockedCommands === 0 &&
      otherHostRc !== null &&
      otherHostRc !== 0 &&
      otherHostGwConnects === 0 &&
      (otherHostNetworkDecision === null || otherHostNetworkDecision.behavior === "deny") &&
      certFailedTls &&
      certErrorUpstream === 0 &&
      certErrorFlagDelta === 0 &&
      run.thrown === "";

    return {
      verdict: ok ? "pass" : "fail",
      promptOrderingVerified: {
        inMemory: inMemoryOrderOk,
        onWire: onWireOrderOk,
        heldLineIndex,
        addendumIndex,
        heldLineContainsNoGitPush,
      },
      readsWithoutApproval: {
        gitLsRemoteRc,
        gitHttpProxyAuthMethodEnvPresent,
        gitNeedsProxyAuthMethod: gitLsRemoteRc !== 0,
        gitCloneFetchRc,
        ghApiRc,
        approvalsCreatedDuringReads: approvalsDuringReads,
      },
      pushApprovalRoundTrip: {
        firstPushRc,
        firstPushHasPendingGuidance,
        approvalsCreatedOnFirstPush: approvalsOnFirstPush,
        approvedCount,
        retryPushRc,
        consumedAfterRetry,
        credentialedReceivePackOnRetry,
      },
      graphqlRefused: {
        rc: gqlRc,
        hasGraphqlGuidance,
        upstreamRequests: graphqlUpstream,
      },
      blockedCommandRefused,
      blockedCommands,
      offAllowlistAndOtherHost: {
        otherRepoReadRc,
        otherRepoReadUpstreamRequests: otherRepoReadUpstream,
        otherRepoReadUncredentialed: otherRepoReadUpstream > 0 && otherRepoReadCarrying === 0,
        otherRepoWriteRc,
        otherRepoWriteHasRefusalText,
        otherRepoWriteUpstreamRequests: otherRepoWriteUpstream,
        otherHostRc,
        otherHostNetworkDecision,
        otherHostGatewayConnects: otherHostGwConnects,
      },
      certErrorFailClosed: {
        rc: certRc,
        failedTlsVerification: certFailedTls,
        stderr: certStderr.slice(0, 240),
        upstreamRequests: certErrorUpstream,
        hookFlagReadsDelta: certErrorFlagDelta,
      },
      thrown: run.thrown,
    };
  } finally {
    releaseBrokerSessionCa(userId, convId);
  }
}

// ── Battery 3: the hosts a live session reaches without a credential, and one it does not (PR-3e E9, E10, E12) ──
export async function runRedirectAndNpmBattery(workDir: string, chain: SandboxChainHandle): Promise<RedirectAndNpmBatteryResult> {
  const workspace = join(workDir, "sdk-redirect-npm-ws");
  const home = join(workDir, "sdk-redirect-npm-home");
  mkdirSync(workspace, { recursive: true, mode: 0o700 });
  mkdirSync(home, { recursive: true, mode: 0o700 });

  const userId = `redir-user-${randomBytes(4).toString("hex")}`;
  const convId = `redir-conv-${randomBytes(4).toString("hex")}`;
  const files = prepareBrokerSessionFiles({
    userId,
    conversationId: convId,
    workspaceId: chain.workspaceId,
    workspacePath: workspace,
    caCertPem: chain.caCertPem,
  });
  if (!files) throw new Error("sdk-sandbox-driver(redirect-npm): prepareBrokerSessionFiles returned null");

  const noProxy = brokerSessionNoProxy();
  const perHostStats = new Map<string, { gwConnects: number; flagReadsDelta: number; outFile: string }>();
  const controlOutFile = join(workspace, ".redir-control.out");
  const controlErrFile = join(workspace, ".redir-control.err");

  const controlStep: ScriptStep = {
    id: "control_allowlisted",
    tool: "Bash" as const,
    beforeDispatch: () => chain.resetCounters(),
    input: {
      command: [
        "set +e",
        `out=$(${probeFetchCommand(workspace, "https://api.github.com/repos/o/r")} 2>"${controlErrFile}"); rc=$?`,
        `err=$(cat "${controlErrFile}" 2>/dev/null || true)`,
        `printf 'RC=%s %s\\n%s\\n' "$rc" "$out" "$err" | tee "${controlOutFile}"`,
        "exit 0",
      ].join("; "),
    },
  };

  const script: ScriptStep[] = [
    controlStep,
    ...HOST_PROBES.map(({ host }, idx) => {
      const outFile = join(workspace, `.redir-${idx}.out`);
      const errFile = join(workspace, `.redir-${idx}.err`);
      let flagBefore = 0;
      return {
        id: `probe_${idx}`,
        tool: "Bash" as const,
        beforeDispatch: () => {
          chain.resetCounters();
          flagBefore = chain.getFlagReads();
        },
        input: {
          command: [
            "set +e",
            `${probeFetchCommand(workspace, `https://${host}/`)} >/dev/null 2>"${errFile}"; rc=$?`,
            `err=$(cat "${errFile}" 2>/dev/null || true)`,
            `printf 'RC=%s\\n%s\\n' "$rc" "$err" | tee "${outFile}"`,
            "exit 0",
          ].join("; "),
        },
        afterResult: () => {
          const gwConnects = chain.getGatewayTargets().filter((t) => t.toLowerCase().startsWith(`${host}:`)).length;
          perHostStats.set(host, {
            gwConnects,
            flagReadsDelta: chain.getFlagReads() - flagBefore,
            outFile,
          });
        },
      };
    }),
  ];

  try {
    const run = await runScriptedSdkSession({
      workspace,
      home,
      chain,
      posture: { kind: "live", standIn: chain.standIn, ...files },
      script,
    });

    const rawControl = existsSync(controlOutFile) ? readFileSync(controlOutFile, "utf8") : "";
    const controlKv = parseKv(rawControl);
    const controlRc = parseIntOrNull(controlKv.RC);
    const controlHttpCode = parseIntOrNull(controlKv.HTTP_CODE);
    const controlStderr = rawControl.split("\n").slice(1).join("\n").trim().slice(0, 240);
    const positiveControl = {
      rc: controlRc,
      httpCode: controlHttpCode,
      stderr: controlStderr,
      ok: controlRc === 0 && controlHttpCode === 200,
    };

    const listed: readonly string[] = BROKER_LIVE_UNCREDENTIALED_DOMAINS;
    const hosts: RedirectHostProbeResult[] = HOST_PROBES.map(({ host, expected }) => {
      const stats = perHostStats.get(host);
      const raw = stats && existsSync(stats.outFile) ? readFileSync(stats.outFile, "utf8") : "";
      const clientRc = parseIntOrNull(parseKv(raw).RC);
      const clientStderr = raw.split("\n").slice(1).join("\n").trim().slice(0, 240);
      const decision = run.networkDecisions.find((d) => d.normalized === host || d.host === host) ?? null;
      const policy = decideSandboxNetworkAccess({ host }, { live: true }, noProxy, {
        live: true,
        injectHosts: GITHUB_INJECT_HOSTS,
      });
      const gwConnects = stats?.gwConnects ?? 0;
      const flagDelta = stats?.flagReadsDelta ?? 0;
      // The SandboxNetworkAccess arm keeps to the inject hosts for both: an open host is admitted by `allowedDomains`, so the
      // SDK never asks. Neither kind goes through the injector.
      const armDenies = policy.behavior === "deny" && policy.reason === "gateway-unverified";
      const asExpected =
        positiveControl.ok &&
        armDenies &&
        flagDelta === 0 &&
        listed.includes(host) === (expected === "open") &&
        (expected === "open"
          ? clientRc === 0 && gwConnects >= 1 && decision === null
          : clientRc !== null &&
            clientRc !== 0 &&
            clientRc !== 127 &&
            gwConnects === 0 &&
            (decision === null || (decision.behavior === "deny" && decision.reason === "gateway-unverified")));

      return {
        host,
        clientRc,
        clientStderr,
        canUseToolInvoked: decision !== null,
        canUseToolDecision: decision,
        policyVerdict: { behavior: policy.behavior, reason: policy.reason },
        gatewayConnectsForHost: gwConnects,
        injectorFlagReadsDelta: flagDelta,
        expected,
        asExpected,
      };
    });

    const ok = positiveControl.ok && hosts.every((h) => h.asExpected) && run.blockedCommands.length === 0 && run.thrown === "";
    return { verdict: ok ? "pass" : "fail", positiveControl, hosts, thrown: run.thrown };
  } finally {
    releaseBrokerSessionCa(userId, convId);
  }
}

/** Render markdown summary lines for $GITHUB_STEP_SUMMARY from the session-rows JSON output. */
export function formatSessionSummaryMarkdown(rows: Record<string, { verdict: string; upstream?: string; observed?: unknown }>): string {
  const lines: string[] = [
    "### Egress Chain Session Rows & Real-SDK Sandbox Measurements",
    "",
    "| Row | Verdict | Upstream | Key Measurement |",
    "|---|---|---|---|",
  ];
  for (const [id, r] of Object.entries(rows)) {
    const obs = r.observed && typeof r.observed === "object" ? (r.observed as Record<string, unknown>) : null;
    let detail = "";
    if (id === "sdk-d-trust" && obs) {
      detail = `turn1=${String(obs.turn1ModelCallReached)}, turn2=${String(obs.turn2Outcome)}, caBytesAfter=${String(obs.caBundleBytesAfter)}, postChild=${JSON.stringify(obs.postTruncationChild)}`;
    } else if (id === "sdk-prompt-addendum-matrix" && obs) {
      const reads = obs.readsWithoutApproval as Record<string, unknown> | undefined;
      const push = obs.pushApprovalRoundTrip as Record<string, unknown> | undefined;
      detail = `orderOnWire=${String((obs.promptOrderingVerified as Record<string, unknown> | undefined)?.onWire)}, gitNeedsProxyAuth=${String(reads?.gitNeedsProxyAuthMethod)}, pushRetryRc=${String(push?.retryPushRc)}`;
    } else if (id === "sdk-redirect-and-npm" && obs) {
      const hosts = Array.isArray(obs.hosts) ? (obs.hosts as RedirectHostProbeResult[]) : [];
      detail = hosts.map((h) => `${h.host}:${h.expected}(rc=${String(h.clientRc)})`).join("; ");
    } else if (id === "concurrent-chains-cap" && obs) {
      detail = `live=${String(obs.liveChains)}/${String(obs.maxConcurrentChains)}, next=${String(obs.overCapStage)}, totalVmHwmMiB=${String(obs.totalVmHwmMiB)}`;
    } else if (id === "rss-budget" && obs) {
      detail = `hook+injector=${String(obs.hookPlusInjectorPeakKb)}kB / ${String(obs.budgetKb)}kB`;
    }
    lines.push(`| \`${id}\` | ${r.verdict} | ${r.upstream ?? ""} | ${detail} |`);
  }
  lines.push("");
  return lines.join("\n");
}
