// feat-open-web-egress (#9534) — per-dispatch localhost forwarder lifecycle.
//
// The Squid CONNECT gateway lives on the soleur-egress0 bridge and requires
// a per-session token (`<token-file>` exists under the ro-mounted token dir).
// Sandbox Runtime only chains to a host-side loopback proxy — measured in
// the Phase-0 spike (spec TR7): the sandboxed child runs in its own netns
// and cannot dial the container loopback; its traffic reaches the forwarder
// only via SRT's in-netns proxy → upstream chain, which presents the
// spawned-CLI env's `HTTP_PROXY` URL credentials upstream verbatim. The
// forwarder therefore also authenticates inbound callers: the session token
// rides the proxy-URL password, so only the subprocess holding this
// session's env can use this port.
//
// Lifecycle: spawned per cold dispatch (`realSdkQueryFactory`), killed on
// every close path (`handleCcCloseQuery`), and force-killed on a warm-path
// entitlement re-resolve that flips false (toggle-off revokes live access —
// the toggle copy promises exactly that). The forwarder additionally carries
// a ppid watchdog so a dispatcher crash orphans nothing; the startup reaper
// below covers the ppid-reparent hole (a dead dispatcher's forwarder gets
// reparented to init, so the watchdog's ppid probe still resolves — reaping
// is the only teardown that survives a full process restart).

import { spawn, type ChildProcess } from "node:child_process";
import { randomBytes } from "node:crypto";
import {
  chmodSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  rmSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { connect as netConnect } from "node:net";
import { join } from "node:path";
import { GITHUB_INJECT_HOSTS } from "./credential-broker/inject-hosts";
// #11637 PR-3b2 (R5, Guard 11): the import runs one way, forwarder -> chain. egress-chain.ts never imports this module; it
// gets armEgressForwarder injected by its caller.
import { disposeEgressChain, egressChainStatus, markChainDead, noteRouteLatched, reapOrphanEgressChains, type ChainEndCause } from "./egress-chain";
import { createChildLogger } from "./logger";
import { reportSilentFallback } from "./observability";

const log = createChildLogger("egress-forwarder");

/** Host-side dir shared with the gateway (ro-mounted there). Lazy-read so
 *  tests can point EGRESS_TOKEN_DIR at a tmpdir. */
function egressTokenDir(): string {
  return process.env.EGRESS_TOKEN_DIR ?? "/var/lib/soleur/egress-tokens";
}
/** Baked into the image by PR-A (Dockerfile COPY infra/egress-forwarder.mjs
 *  → /app/infra/egress-forwarder.mjs). The default is cwd-relative
 *  (process.cwd() = /app in the image, apps/web-platform in dev/test) — an
 *  absolute literal here gets statically traced by Turbopack as a module to
 *  bundle and fails the production build ("Can't resolve '/app/infra/…'").
 *  Lazy-read for the same test-override reason. */
function forwarderPath(): string {
  return (
    process.env.EGRESS_FORWARDER_PATH ??
    join(/* turbopackIgnore: true */ process.cwd(), "infra", "egress-forwarder.mjs")
  );
}
/** How long to wait for the forwarder's `egress-forwarder-listening <port>` line. */
const READY_TIMEOUT_MS = 5_000;

export interface EgressForwarderHandle {
  /** Kernel-assigned loopback port the CLI subprocess must proxy through. */
  port: number;
  /** The session token — inbound auth for the forwarder and the gateway. */
  token: string;
  /** Forwarder pid, for the per-dispatch entitlement log. */
  pid: number;
}

interface RegistryEntry extends EgressForwarderHandle {
  proc: ChildProcess;
  /** The workspace the entitlement (and token) was minted for — the warm-path
   *  re-resolve must key on THIS, not the user's current active workspace. */
  workspaceId: string;
  /** #11637 PR-3b2 (R19): spawned in chain mode (stdin `pipe`, the inject set in its env); only such a forwarder is armed. */
  chain: boolean;
  /** One arm line per forwarder, ever (CLO L19): set before the write, never cleared. */
  armAttempted: boolean;
  /** The chain generation that armed this forwarder (CTO R4): a latch event ends that chain only, never a successor. */
  chainGeneration: number | null;
  /**
   * Route events after the first of each op on this forwarder (CTO fix-round R4): `sni-*` fire per connection and the agent
   * can trigger them, so only the first is a warn line; the rest are counted onto one teardown line.
   */
  routeEventsSuppressed: Map<string, number>;
  /** The ops already logged at warn on this forwarder. */
  routeEventsLogged: Set<string>;
}

/** #11637 PR-3b2 (R19): `chain` spawns the forwarder in chain mode, for a session whose broker chain is attempted. */
export interface SpawnEgressForwarderOptions {
  chain?: boolean;
}

/** #11637 PR-3b2 (R18, R19, R21): the arm line's fields the chain supplies; `injectHosts` is added here from inject-hosts.ts. */
export interface EgressForwarderArm {
  /** Random, at least 128 bits, minted per chain; the forwarder sends it to `tunnel_listen` only (protocol.ts). */
  routerCredential: string;
  /** Random, at least 128 bits, minted per chain; the injector's `upstream_proxy` userinfo `upstream:<credential>`. */
  upstreamCredential: string;
  /** `127.0.0.1:<port>` of the injector's `tunnel_listen` (TCP loopback, Phase 1.5). */
  tunnelPath: string;
  /** The constant chain-dead text the latched route answers with (503, text/plain; at most 1 KiB, no CR). */
  deadText: string;
}

/** How long `armEgressForwarder` waits for `egress-forwarder-armed`. */
const ARM_TIMEOUT_MS = 5_000;

/** The forwarder's chain-mode stderr events (`egress-forwarder-event <op>`), a closed set; logged with the session only. */
const FORWARDER_EVENT_OPS: ReadonlySet<string> = new Set([
  "arm-refused",
  "inject-route-latched",
  "sni-inject-host",
  "sni-malformed",
  "sni-incomplete",
]);

/** The chain that armed a forwarder is still the registered one and is starting or live (CTO fix-round R4). */
function armingChainActive(conversationId: string, generation: number | null): boolean {
  if (generation === null) return false;
  const s = egressChainStatus(conversationId);
  return s !== undefined && s.generation === generation && (s.state === "starting" || s.state === "live");
}

/** conversationId → live forwarder. One forwarder per conversation (a Query
 *  spans many turns; the entitlement is per-session, not per-dispatch).
 *  #12585 — held on globalThis under a registered symbol: the custom server
 *  (esbuild bundle, where cc-dispatcher spawns) and the Next route bundle
 *  (where the web-access toggle tears down) each get their own copy of this
 *  module in one process, so a module-level Map would leave the toggle-off
 *  route looking at an always-empty registry. */
const REGISTRY_KEY = Symbol.for("soleur.egressForwarders");
const egressForwarders: Map<string, RegistryEntry> = ((
  globalThis as unknown as Record<symbol, Map<string, RegistryEntry> | undefined>
)[REGISTRY_KEY] ??= new Map<string, RegistryEntry>());

/** #12585 (CTO R1/R4) — revocation state, on globalThis for the same two-bundle reason as the registry. `revoked`: the
 *  conversations a toggle-off tore down (cleared by a later successful spawn for that conversation), read by the
 *  SandboxNetworkAccess arm for its copy and Sentry tag only. `epoch`: bumped per workspace on every toggle-off, so a
 *  spawn that was awaiting the gateway probe or the bind when the toggle-off ran cannot register a forwarder afterwards. */
type Revocation = { revoked: Set<string>; epoch: Map<string, number> };
const revocation: Revocation = ((globalThis as unknown as Record<symbol, Revocation | undefined>)[
  Symbol.for("soleur.egressRevocation")
] ??= { revoked: new Set<string>(), epoch: new Map<string, number>() });

/** #12585 — a spawn lost to a web-access toggle-off: the user's choice, not a failure (pino info, no Sentry). */
export class EgressRevokedError extends Error {
  constructor() {
    super("web access was turned off while the egress forwarder was starting");
    this.name = "EgressRevokedError";
  }
}

/** #12585 (CTO R4) — the workspace's toggle-off counter. cc-dispatcher reads it next to the grant read and passes it to
 *  spawnEgressForwarder, so a toggle-off anywhere between the grant read and the bind wins. */
export function egressRevocationEpoch(workspaceId: string): number {
  return revocation.epoch.get(workspaceId) ?? 0;
}

/** #12585 (CTO R1) — mark a conversation whose grant was withdrawn (toggle-off here, or the warm re-resolve seeing the
 *  other web host's toggle-off). Cleared by the next spawn attempt. */
export function markEgressRevoked(conversationId: string): void {
  // Bounded: a Set keeps insertion order, so the oldest marks go first (a long-gone conversation's mark is harmless).
  revocation.revoked.delete(conversationId);
  revocation.revoked.add(conversationId);
  while (revocation.revoked.size > MAX_REVOKED_MARKS) {
    revocation.revoked.delete(revocation.revoked.values().next().value as string);
  }
}
const MAX_REVOKED_MARKS = 10_000;

/** #12585 (CTO R1) — did a web-access toggle-off tear down this conversation's forwarder (and no spawn since)? */
export function isEgressRevoked(conversationId: string): boolean {
  return revocation.revoked.has(conversationId);
}

/** Test/QA hook: is a forwarder registered for this conversation? */
export function hasEgressForwarder(conversationId: string): boolean {
  return egressForwarders.has(conversationId);
}

/**
 * #12585 — is THIS session's forwarder still the registered one? Keyed on the token as handle identity (mirrors the exit
 * handler's `?.proc === proc` check): after a teardown, an exit, or a re-spawn under the same conversationId with a new
 * token, the old session's probe answers false for good. The SandboxNetworkAccess arm reads it per request.
 */
export function isEgressForwarderLive(conversationId: string, token: string): boolean {
  return egressForwarders.get(conversationId)?.token === token;
}

/**
 * #12585 (CTO D1) — tear down every forwarder THIS process holds for a workspace, right after its owner turns web access
 * off. Returns how many were torn down. The other web host's forwarders are revoked by the next-dispatch re-resolve.
 */
export function teardownEgressForwardersForWorkspace(workspaceId: string): number {
  revocation.epoch.set(workspaceId, (revocation.epoch.get(workspaceId) ?? 0) + 1);
  const conversations = [...egressForwarders.entries()]
    .filter(([, entry]) => entry.workspaceId === workspaceId)
    .map(([conversationId]) => conversationId);
  for (const conversationId of conversations) {
    markEgressRevoked(conversationId);
    teardownEgressForwarder(conversationId, "web-off");
  }
  log.info(
    { feature: "egress-forwarder", op: "teardown-revoked", workspaceId, count: conversations.length, cause: "web-egress-off" },
    "egress-forwarder: web access turned off, forwarders torn down",
  );
  return conversations.length;
}

/** The workspace a live forwarder was minted for (undefined when none). */
export function egressForwarderWorkspaceId(
  conversationId: string,
): string | undefined {
  return egressForwarders.get(conversationId)?.workspaceId;
}

/**
 * A token file's NAME is a live gateway credential, and a node fs error carries the full path
 * (`rm returned EISDIR ... /var/lib/soleur/egress-tokens/<token>`). Never hand such an error to
 * Sentry / logs raw: replace everything under the token dir with a placeholder and drop `path`.
 * When nothing under the token dir appears in the message, stack or `path`, the ORIGINAL error is
 * returned so its stack stays useful. @internal exported for tests.
 */
export function withoutTokenPath(err: unknown): unknown {
  if (!(err instanceof Error)) return err;
  // trailing slashes are normalised away: node prints the join()-normalised path (single slash)
  const dir = egressTokenDir().replace(/\/+$/, "");
  const re = new RegExp(`${dir.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}/[^\\s'"]*`, "g");
  const errPath = (err as NodeJS.ErrnoException).path;
  const dirty =
    new RegExp(re.source).test(err.message) ||
    new RegExp(re.source).test(err.stack ?? "") ||
    (typeof errPath === "string" && errPath.startsWith(`${dir}/`));
  if (!dirty) return err;
  const clean = new Error(err.message.replace(re, "<token-dir>/<redacted>"));
  clean.name = err.name;
  const code = (err as NodeJS.ErrnoException).code;
  if (code) (clean as NodeJS.ErrnoException).code = code;
  return clean; // a fresh Error: no stack frames or `path` carried over from the original
}

/**
 * Write the token file (its existence IS the gateway-side credential validity window) and leave no
 * file behind if any step fails: the name is a live credential, so a half-created file is an
 * orphaned credential until the next boot sweep. Mode 0644, NOT 0600: the gateway's auth helper
 * runs as the squid `proxy` uid (13) and READS the file (it checks that the content equals the
 * username); measured against the pinned ubuntu/squid image, a 0600 uid-1001 file is
 * `Permission denied` for it and every session token would be rejected. The content is only the
 * workspace id. Unlistability comes from the 0711 dir plus the 192-bit name, and tenant sessions
 * are kept out by denyRead (sandboxed Bash) and the sandbox hooks (in-process file tools) — NOT
 * by file mode, since every tenant process shares uid 1001. The explicit chmod makes the mode
 * independent of the umask and of a pre-existing file. @internal exported for tests.
 */
export function writeTokenFile(tokenPath: string, workspaceId: string): void {
  try {
    writeFileSync(tokenPath, `${workspaceId}\n`, { mode: 0o644 });
    chmodSync(tokenPath, 0o644);
  } catch (err) {
    try {
      rmSync(tokenPath, { force: true });
    } catch {
      /* best effort: the original error is the one to surface */
    }
    throw err;
  }
}

/** egress-gateway-bootstrap.sh collision-probes exactly these four /24s and always publishes
 *  `<subnet>.2` (the gateway; `.1` is the host side of the bridge) — nothing else is a gateway. */
const GW_SUBNET_RE = /^172\.31\.10[0-3]\.2$/;

/** Gateway dial target. The bootstrap collision-probes 172.31.100-103.0/24
 *  and publishes the winner to `<token dir>/.gw-target` ("host:port") — the
 *  shared dir is already the app's rw / gateway's ro channel, so no new mount
 *  is needed. Env vars override (tests); the file beats the hardcoded default
 *  so a fallback-subnet host never dials a phantom. */
export function egressGwTarget(): { host: string; port: number } {
  if (process.env.EGRESS_GW_HOST || process.env.EGRESS_GW_PORT) {
    return {
      host: process.env.EGRESS_GW_HOST ?? "172.31.100.2",
      port: Number(process.env.EGRESS_GW_PORT ?? 8443),
    };
  }
  try {
    const line = readFileSync(
      join(egressTokenDir(), ".gw-target"),
      "utf8",
    ).trim();
    const m = /^([0-9.]+):([0-9]+)$/.exec(line);
    // The bootstrap only ever publishes an address from its 172.31.100-103.0/24
    // candidates. The file sits in a dir every same-uid process in this container
    // can write, so anything else is ignored (pinned default) rather than dialled:
    // a forged target would receive every session's CONNECT head, token included.
    const port = m ? Number(m[2]) : 0;
    if (m && GW_SUBNET_RE.test(m[1]) && port >= 1 && port <= 65535) return { host: m[1], port };
  } catch {
    /* absent/unreadable → fall through to the pinned default */
  }
  return { host: "172.31.100.2", port: 8443 };
}

/** Fail-fast liveness probe: an entitled session on a host whose gateway is
 *  down or absent must degrade to zero-egress at spawn, not discover it on
 *  the first CONNECT (silent dead egress under a paid entitlement). A bare
 *  TCP connect is enough — the forwarder's own dial is the same transport. */
function assertGatewayReachable(host: string, port: number): Promise<void> {
  return new Promise((resolve, reject) => {
    const sock = netConnect({ host, port, timeout: 2_000 }, () => {
      sock.destroy();
      resolve();
    });
    const fail = () => {
      sock.destroy();
      reject(new Error(`egress gateway unreachable at ${host}:${port}`));
    };
    sock.once("error", fail);
    sock.once("timeout", fail);
  });
}

/**
 * Mint a session token, write its token file (that's what makes the gateway
 * accept it), spawn the forwarder bound to 127.0.0.1:0, and read the
 * kernel-assigned port back from stdout. Throws on ANY step failure — the
 * caller degrades `allowWebEgress` to false rather than emit a dead config.
 */
export async function spawnEgressForwarder(
  conversationId: string,
  workspaceId: string,
  epochAtGrant?: number,
  options: SpawnEgressForwarderOptions = {},
): Promise<EgressForwarderHandle> {
  try {
    return await spawnEgressForwarderUnscrubbed(conversationId, workspaceId, epochAtGrant, options.chain === true);
  } catch (err) {
    // Every throw out of here reaches cc-dispatcher's reportSilentFallback; an fs error from the
    // token-dir writes/cleanups below carries the token file NAME (a live credential).
    throw withoutTokenPath(err);
  }
}

async function spawnEgressForwarderUnscrubbed(
  conversationId: string,
  workspaceId: string,
  epochAtGrant: number | undefined,
  chain: boolean,
): Promise<EgressForwarderHandle> {
  // A second spawn for the same conversation (supersede / stale-resume edge)
  // must not orphan the first child and its still-valid token file. #11637 PR-3b2 (R22): the pre-clean is the one
  // `superseded` site (an earlier chain of this conversation ends with no notice).
  teardownEgressForwarder(conversationId, "superseded");
  // CTO R4 — a toggle-off since the caller read the grant (epochAtGrant), or while this spawn awaits the gateway probe
  // or the bind, must win. Every revoked throw also marks the conversation revoked, so its denies read granted=false
  // with the turned-off copy instead of paging as degraded. A spawn attempt means the caller re-resolved the grant as
  // true, so an older mark is cleared first: a failed re-granted spawn then pages as degraded (fix round).
  const epochAtStart = epochAtGrant ?? egressRevocationEpoch(workspaceId);
  const revokedSinceStart = () => egressRevocationEpoch(workspaceId) !== epochAtStart;
  // Callers clean up anything this spawn registered or minted first. A newer spawn that now owns the conversation's
  // registry entry was re-granted, so its session is not marked revoked (verification pass).
  const failRevoked = (): never => {
    if (!egressForwarders.has(conversationId)) markEgressRevoked(conversationId);
    throw new EgressRevokedError();
  };
  revocation.revoked.delete(conversationId);
  if (revokedSinceStart()) failRevoked();

  // Dead gateway = fail fast (the caller degrades to zero-egress) instead of
  // logging "forwarder bound" for a session whose every CONNECT dies at the
  // gw dial. This runs BEFORE the token file is minted — a probe throw must
  // not orphan a live gateway credential outside the registry (the teardown
  // path only reaches entries that were registered).
  const gw = egressGwTarget();
  await assertGatewayReachable(gw.host, gw.port);
  if (revokedSinceStart()) failRevoked(); // before a token is minted

  // base64url: filename-safe AND header-safe — the token is a token-dir
  // filename on one side and a proxy-URL password on the other.
  const token = randomBytes(24).toString("base64url");
  // 0711 to match the provisioned dir (server.tf / the gateway bootstrap): the gateway's auth helper
  // runs as another uid and needs TRAVERSE on it. Only created here where nothing provisioned it.
  mkdirSync(egressTokenDir(), { recursive: true, mode: 0o711 });
  const tokenPath = join(egressTokenDir(), token);
  writeTokenFile(tokenPath, workspaceId);

  const env: NodeJS.ProcessEnv = {
    PATH: process.env.PATH ?? "/usr/local/bin:/usr/bin:/bin",
    NODE_ENV: process.env.NODE_ENV,
    EGRESS_SESSION_TOKEN: token,
    EGRESS_WORKSPACE_ID: workspaceId,
    EGRESS_GW_HOST: gw.host,
    EGRESS_GW_PORT: String(gw.port),
  };
  // #11637 PR-3b2 (R19, CTO fork A): chain mode adds the inject set (not a secret) and a stdin pipe for the one arm line.
  // Without a chain the env and stdio are exactly as before.
  if (chain) env.EGRESS_INJECT_HOSTS = GITHUB_INJECT_HOSTS.join(",");
  let proc: ChildProcess;
  try {
    proc = spawn(process.execPath, [forwarderPath()], {
      env,
      stdio: [chain ? "pipe" : "ignore", "pipe", "pipe"],
    });
  } catch (err) {
    // A spawn throw leaves the minted token file un-registered — delete it;
    // existence IS the gateway credential.
    rmSync(join(egressTokenDir(), token), { force: true });
    throw err;
  }

  const entry: RegistryEntry = {
    proc,
    token,
    port: 0,
    pid: proc.pid ?? 0,
    workspaceId,
    chain,
    armAttempted: false,
    chainGeneration: null,
    routeEventsSuppressed: new Map(),
    routeEventsLogged: new Set(),
  };
  // An arm write to a forwarder that already exited fails in the write callback (armEgressForwarder rejects); the stream's
  // own error event carries nothing more and must not crash the dispatcher.
  proc.stdin?.on("error", () => {});
  egressForwarders.set(conversationId, entry);
  // No re-check here: nothing awaits between the post-probe check and this set, and a throw before the bind promise
  // below attaches the child's error listener would leave an async spawn error unhandled (fix round).

  // Mid-session forwarder death = live egress silently dead for the
  // entitled session. Mirror to Sentry (the session continues zero-egress —
  // same fail-closed shape as a spawn failure, just later).
  proc.on("exit", (code, signal) => {
    if (egressForwarders.get(conversationId)?.proc === proc) {
      egressForwarders.delete(conversationId);
      logRouteEventsSuppressed(conversationId, entry);
      // #11637 PR-3b2 (R5, R22, Guard 11): a forwarder that dies mid-session takes the chain's inject route with it, so the
      // chain is dead (stage forwarder-exit; markChainDead acts only on a live chain). Before its bind (port still 0) no
      // chain can exist yet: that exit is the spawn's failure (spawn-failed), never chain-dead.
      if (entry.port !== 0) markChainDead(conversationId, "forwarder-exit", { exit_code: code, signal });
      // Delete the orphaned token file too — existence IS the gateway
      // credential; don't leave it valid for a listener that no longer
      // exists.
      try {
        rmSync(join(egressTokenDir(), entry.token), { force: true });
      } catch (err) {
        reportSilentFallback(withoutTokenPath(err), {
          feature: "egress-forwarder",
          op: "exit-token-cleanup",
          extra: { conversationId },
        });
      }
      log.warn(
        {
          feature: "egress-forwarder",
          op: "forwarder-exit",
          conversationId,
          workspaceId,
          port: entry.port,
          code,
          signal,
        },
        "egress-forwarder exited mid-session",
      );
      // Expected teardown kills the proc AFTER deleting the registry entry,
      // so reaching this branch means an unexpected exit — mirror it.
      reportSilentFallback(new Error("egress forwarder exited mid-session"), {
        feature: "egress-forwarder",
        op: "forwarder-exit",
        extra: { conversationId, workspaceId, port: entry.port, code, signal },
      });
    }
  });

  try {
    entry.port = await new Promise<number>((resolve, reject) => {
      let settled = false;
      let buf = "";
      const onStdout = (d: Buffer) => {
        buf += d.toString("utf8");
        const m = /egress-forwarder-listening (\d+)/.exec(buf);
        if (m && !settled) {
          settled = true;
          clearTimeout(timer);
          // The child emits exactly one line — drop the handler so later
          // stdout noise doesn't accumulate `buf` for the child's life.
          proc.stdout!.off("data", onStdout);
          resolve(Number(m[1]));
        }
      };
      const fail = (err: unknown) => {
        if (!settled) {
          settled = true;
          clearTimeout(timer);
          proc.stdout!.off("data", onStdout);
          reject(err);
        }
      };
      const timer = setTimeout(
        () => fail(new Error("egress forwarder did not report a bound port")),
        READY_TIMEOUT_MS,
      );
      proc.stdout!.on("data", onStdout);
      proc.once("error", fail);
      proc.once("exit", (code) =>
        fail(new Error(`egress forwarder exited before bind (code ${code})`)),
      );
      proc.stderr!.on("data", (d: Buffer) => {
        // #11637 PR-3b2 (CTO Q4): a chain-mode route event is one constant line with a closed-set op, logged with the
        // session; never a host, an SNI or a credential (the forwarder writes none to stderr). Every one is an anomaly (a
        // refused arm line, a latched route, an SNI probe), so it is logged at warn and ships (CTO R4): the first of each op
        // per forwarder, the rest counted for the teardown line (CTO fix-round R4). A latched route ends the chain that
        // armed this forwarder (stage route-latched) while that chain is starting or live; after it ended, the 503 is the
        // correct fail-closed answer and the latch is an info line (`chain: "ended"`).
        for (const m of d.toString("utf8").matchAll(/^egress-forwarder-event ([a-z-]+)$/gm)) {
          const op = m[1];
          if (!FORWARDER_EVENT_OPS.has(op)) continue;
          if (op === "inject-route-latched" && !armingChainActive(conversationId, entry.chainGeneration)) {
            log.info({ feature: "egress-forwarder", op, session: conversationId, chain: "ended" }, "egress-forwarder: chain route event");
            continue;
          }
          if (entry.routeEventsLogged.has(op)) {
            entry.routeEventsSuppressed.set(op, (entry.routeEventsSuppressed.get(op) ?? 0) + 1);
          } else {
            entry.routeEventsLogged.add(op);
            log.warn({ feature: "egress-forwarder", op, session: conversationId }, "egress-forwarder: chain route event");
          }
          if (op === "inject-route-latched" && entry.chainGeneration !== null) noteRouteLatched(conversationId, entry.chainGeneration);
        }
        // Forwarder stderr is operational chatter (never the token) — log it
        // so a bind failure is diagnosable, at debug volume.
        log.debug(
          {
            feature: "egress-forwarder",
            op: "stderr",
            conversationId,
            line: d.toString("utf8").trim(),
          },
          "egress-forwarder stderr",
        );
      });
    });
  } catch (err) {
    // Identity-guard: a superseded spawn's reject must not delete the newer
    // registry entry (concurrent-spawn race — same conversationId).
    if (egressForwarders.get(conversationId)?.proc === proc) {
      egressForwarders.delete(conversationId);
      logRouteEventsSuppressed(conversationId, entry);
    }
    proc.kill();
    rmSync(join(egressTokenDir(), token), { force: true });
    // A toggle-off during the bind kills this registered child, so the bind fails: report it as the revocation it is.
    if (revokedSinceStart()) failRevoked();
    throw err;
  }
  // Defense in depth (not reachable by test: a toggle-off kills the registered child, failing the bind above).
  if (revokedSinceStart()) {
    // Identity-guarded: a newer spawn for the same conversation may own the registry entry now.
    if (egressForwarders.get(conversationId)?.proc === proc) teardownEgressForwarder(conversationId, "web-off");
    else {
      proc.kill();
      rmSync(join(egressTokenDir(), token), { force: true });
    }
    failRevoked();
  }
  // A superseded older spawn may have marked the conversation while this one was starting; this one is live.
  revocation.revoked.delete(conversationId);

  return { port: entry.port, token, pid: entry.pid };
}

/**
 * #11637 PR-3b2 (R19, CLO L19): write the one arm line to a chain-mode forwarder and wait for `egress-forwarder-armed`.
 * The chain is live only after this resolves. `injectHosts` comes from inject-hosts.ts here, so the line can carry no
 * other set (Guard 6; the forwarder also refuses a set unequal to the one in its env). One attempt per forwarder: a second
 * call rejects without writing. Rejects on a refusal, an exit, a write failure or no acknowledgement within 5 s; no
 * rejection message carries any part of the line. Reached only through a chain spawn: the chain's caller passes it to
 * `spawnEgressChain` as `armForwarder` (dependency injection; egress-chain.ts never imports this module, R5).
 */
export async function armEgressForwarder(conversationId: string, arm: EgressForwarderArm): Promise<void> {
  const entry = egressForwarders.get(conversationId);
  if (!entry || !entry.chain) throw new Error("egress forwarder: no chain-mode forwarder to arm");
  if (entry.armAttempted) throw new Error("egress forwarder: the arm line was already sent");
  entry.armAttempted = true;
  // The arming chain is the conversation's registered one, still starting (armForwarder is its last spawn step).
  entry.chainGeneration = egressChainStatus(conversationId)?.generation ?? null;
  const { proc } = entry;
  const { stdout, stdin } = proc;
  if (!stdout || !stdin || proc.exitCode !== null || proc.signalCode !== null) throw new Error("egress forwarder: exited before the arm line");
  const line = `${JSON.stringify({
    routerCredential: arm.routerCredential,
    upstreamCredential: arm.upstreamCredential,
    tunnelPath: arm.tunnelPath,
    injectHosts: [...GITHUB_INJECT_HOSTS],
    deadText: arm.deadText,
  })}\n`;
  await new Promise<void>((resolve, reject) => {
    let settled = false;
    let buf = "";
    const done = (err?: Error) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      stdout.off("data", onData);
      proc.off("exit", onExit);
      if (err) reject(err);
      else resolve();
    };
    const onData = (d: Buffer) => {
      buf += d.toString("utf8");
      if (/^egress-forwarder-armed$/m.test(buf)) done();
      else if (/^egress-forwarder-arm-refused$/m.test(buf)) done(new Error("egress forwarder refused the arm line"));
      else if (buf.length > 4096) buf = buf.slice(-64);
    };
    const onExit = () => done(new Error("egress forwarder exited before acknowledging the arm line"));
    const timer = setTimeout(() => done(new Error("egress forwarder did not acknowledge the arm line")), ARM_TIMEOUT_MS);
    stdout.on("data", onData);
    proc.once("exit", onExit);
    stdin.write(line, (err) => {
      if (err) done(new Error("egress forwarder: the arm line write failed"));
    });
  });
}

/**
 * #11637 PR-3b2 (review fr2 OB2-2): the suppressed route-event counts, written once when the registry entry is removed: by
 * teardown, by the forwarder's own exit, or by a failed bind. Each site calls it only after its identity-guarded delete, so one
 * entry is reported at most once; the map is cleared as well, so a later call for the same entry writes nothing.
 */
function logRouteEventsSuppressed(conversationId: string, entry: RegistryEntry): void {
  if (entry.routeEventsSuppressed.size === 0) return;
  log.warn(
    { feature: "egress-forwarder", op: "route-events-suppressed", session: conversationId, route_events_suppressed: Object.fromEntries(entry.routeEventsSuppressed) },
    "egress-forwarder: chain route events suppressed",
  );
  entry.routeEventsSuppressed.clear();
}

/** #11637 PR-3b2 (R5, F3, R22): the literal cause each teardown site passes; the chain's own ends (chain-dead, token-expiry) are not teardowns. */
export type EgressTeardownCause = Exclude<ChainEndCause, "chain-dead" | "token-expiry">;

/**
 * Kill a conversation's forwarder and delete its token file (the file is the
 * gateway-side validity window — deleting it revokes even a late replay).
 * Idempotent + fail-open: teardown must never throw into a close path.
 *
 * #11637 PR-3b2 (R5, Guard 11): the one chokepoint that ends a forwarder also ends the session's egress chain, FIRST and
 * before the no-forwarder early return, so a chain whose forwarder already died is still disposed. `cause` is a literal at
 * every call site (egress-chain-teardown-sites.test.ts).
 */
export function teardownEgressForwarder(conversationId: string, cause: EgressTeardownCause): void {
  disposeEgressChain(conversationId, cause);
  const entry = egressForwarders.get(conversationId);
  if (!entry) return;
  egressForwarders.delete(conversationId);
  logRouteEventsSuppressed(conversationId, entry);
  try {
    entry.proc.kill("SIGTERM");
  } catch (err) {
    reportSilentFallback(err, {
      feature: "egress-forwarder",
      op: "teardown-kill",
      extra: { conversationId, pid: entry.pid },
    });
  }
  try {
    rmSync(join(egressTokenDir(), entry.token), { force: true });
  } catch (err) {
    reportSilentFallback(withoutTokenPath(err), {
      feature: "egress-forwarder",
      op: "teardown-token",
      extra: { conversationId },
    });
  }
}

/** A host-probe token younger than this is left alone by the boot sweep. */
const PROBE_TOKEN_GRACE_MS = 10 * 60 * 1_000;
/** Tolerated clock skew: a file dated further in the future than this is not "fresh", it is forged or the clock jumped. */
const PROBE_TOKEN_SKEW_MS = 60 * 1_000;

function isFreshProbeToken(path: string): boolean {
  try {
    const age = Date.now() - statSync(path).mtimeMs;
    return age > -PROBE_TOKEN_SKEW_MS && age < PROBE_TOKEN_GRACE_MS;
  } catch {
    return false; // vanished or unreadable: treat as not fresh, the rmSync below is force
  }
}

/**
 * Dispatcher-startup orphan reaper. A dispatcher restart reparents a live
 * forwarder to init, so the forwarder's own ppid watchdog keeps passing —
 * the reaper is the only teardown that survives a full process restart.
 * Kill every egress-forwarder.mjs process not in the live registry and
 * remove every token file not in the registry. Called once at dispatcher
 * startup, when the registry is definitionally empty. Best-effort + never
 * throws.
 */
export function reapOrphanEgressForwarders(): void {
  // #11637 PR-3b2: the chain processes and directories too (their tokens revoked first). Never throws.
  reapOrphanEgressChains();
  const liveTokens = new Set(
    Array.from(egressForwarders.values(), (e) => e.token),
  );
  const livePids = new Set(
    Array.from(egressForwarders.values(), (e) => e.pid),
  );

  // Kill stray forwarder processes (cmdline match — the platform's own proc
  // tree, not an in-sandbox /proc read). /proc is Linux-only — macOS dev
  // boots have no reaper to run (the ppid watchdog still covers the local
  // kill path there). Topology note: this scan assumes ONE dispatcher per
  // pid namespace — under an in-container rolling restart it would reap a
  // draining dispatcher's live forwarders (deployment is one app container
  // per host, and a PID-1 dispatcher death takes the namespace with it).
  try {
    for (const pidEntry of existsSync("/proc") ? readdirSync("/proc") : []) {
      if (!/^\d+$/.test(pidEntry)) continue;
      const pid = Number(pidEntry);
      if (livePids.has(pid) || pid === process.pid) continue;
      let cmdline = "";
      try {
        cmdline = readFileSync(`/proc/${pid}/cmdline`, "latin1");
      } catch {
        continue;
      }
      if (!cmdline.includes("egress-forwarder.mjs")) continue;
      try {
        process.kill(pid, "SIGTERM");
        log.info(
          { feature: "egress-forwarder", op: "reap", pid },
          "egress-forwarder: reaped orphan process",
        );
      } catch (err) {
        reportSilentFallback(err, {
          feature: "egress-forwarder",
          op: "reap-kill",
          extra: { pid },
        });
      }
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "egress-forwarder",
      op: "reap-scan",
    });
  }

  // Remove stale token files. The file's existence is the gateway-side
  // validity window — a stale file would keep a dead session's credential
  // valid until the next cleanup. No dir = nothing to reap (dev/test hosts
  // never create it — skip without emitting a Sentry mirror).
  if (!existsSync(egressTokenDir())) return;
  try {
    for (const f of readdirSync(egressTokenDir())) {
      // Dotfiles are not tokens — `.gw-target` is the bootstrap's published
      // gateway address and must survive the sweep.
      if (f.startsWith(".") || liveTokens.has(f)) continue;
      // The host cron probes (cron-egress-resolve.sh / cron-egress-enforce-probe.sh)
      // mint `probe-*` tokens in this same dir every ~5 min. A deploy-boot sweep that
      // lands between a probe writing its file and its curl authenticating would 407
      // a healthy gateway and page a false gw_allow_fail. Keep FRESH ones; a leaked
      // (old) probe file is still swept.
      if (f.startsWith("probe-") && isFreshProbeToken(join(egressTokenDir(), f))) continue;
      rmSync(join(egressTokenDir(), f), { force: true });
      log.info(
        { feature: "egress-forwarder", op: "reap-token", tokenFile: f.length },
        "egress-forwarder: removed stale token file",
      );
    }
  } catch (err) {
    reportSilentFallback(withoutTokenPath(err), {
      feature: "egress-forwarder",
      op: "reap-tokens",
    });
  }
}
