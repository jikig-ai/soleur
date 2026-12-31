/**
 * Stage 0 Spike S10 (#9865, Epic #9842, ADR-355) — Pure Session Resume,
 * Cross-Tenant Isolation, Approval-Gate Cancellation (+ ADR-309 Durability),
 * and Two-Tier Deploy/Drain State Engine.
 *
 * Strictly quarantined under `apps/web-platform/test/s10-session-resume-spike/`.
 * Uses clause-level `import type` only for `@anthropic-ai/claude-agent-sdk`.
 */
import type {
  SessionKey,
  SessionStore,
  SessionStoreEntry,
} from "@anthropic-ai/claude-agent-sdk";
import { createHmac, randomUUID, timingSafeEqual } from "node:crypto";
import fs from "node:fs";
import net from "node:net";
import path from "node:path";
import { performance } from "node:perf_hooks";
import {
  assertBlockBackedFilesystem,
  assertSafeAncestorDirs,
  computePercentile,
  round2,
  type StatfsTypeReader,
} from "./runsc-pin";

export const SDK_STALE_RESUME_SESSION_ID = "No conversation found with session ID";

export type ResumeContractErrorCode =
  | "cross_tenant_denied"
  | "rpc_tenant_spoof_rejected"
  | "invalid_store_key"
  | "config_dir_symlink"
  | "config_dir_inside_git_tree"
  | "config_dir_mode_invalid"
  | "session_store_load_timeout"
  | "session_store_list_subkeys_timeout"
  | "approval_binding_mismatch"
  | "approval_already_consumed"
  | "approval_gate_leak"
  | "vacuous_canary_scan"
  | "quiesce_order_violation"
  | "tool_orphan_latch_bypassed";

export class ResumeContractError extends Error {
  readonly code: ResumeContractErrorCode;

  constructor(code: ResumeContractErrorCode, message: string) {
    super(`${code}: ${message}`);
    this.name = "ResumeContractError";
    this.code = code;
  }
}

const SAFE_SEGMENT_RE = /^[a-zA-Z0-9._-]+$/;

function assertValidSegment(value: string, label: string): void {
  if (!value || value.length > 200 || value.includes("\0") || value === "." || value === "..") {
    throw new ResumeContractError("invalid_store_key", `invalid ${label}: ${value}`);
  }
  if (!SAFE_SEGMENT_RE.test(value)) {
    throw new ResumeContractError("invalid_store_key", `unsafe chars in ${label}: ${value}`);
  }
}

export function assertValidSessionKey(key: SessionKey): void {
  assertValidSegment(key.projectKey, "projectKey");
  assertValidSegment(key.sessionId, "sessionId");
  if (key.subpath !== undefined) {
    if (
      !key.subpath ||
      key.subpath.startsWith("/") ||
      key.subpath.endsWith("/") ||
      key.subpath.includes("\0")
    ) {
      throw new ResumeContractError("invalid_store_key", `invalid subpath: ${key.subpath}`);
    }
    const parts = key.subpath.split("/");
    for (const part of parts) {
      assertValidSegment(part, "subpath segment");
    }
  }
}

export function canonicalProjectKeyFromDir(dir: string): string {
  return dir.replace(/[^a-zA-Z0-9]/g, "-");
}

function storeMapKey(projectKey: string, sessionId: string, subpath?: string): string {
  return subpath ? `${projectKey}\x1f${sessionId}\x1f${subpath}` : `${projectKey}\x1f${sessionId}`;
}

interface StoredBucket {
  entries: SessionStoreEntry[];
  seenUuids: Set<string>;
  mtime: number;
}

/**
 * Multi-tenant in-memory implementation of `@anthropic-ai/claude-agent-sdk` `SessionStore`.
 * Enforces strict tenant isolation, key/subpath validation, `uuid` idempotency,
 * simulated latency/timeout testing, and Art. 17 subagent-subkey cascade deletion.
 */
export class TenantScopedSessionStore {
  private readonly tenants = new Map<string, Map<string, StoredBucket>>();
  private readonly simulatedDelayMs = new Map<string, number>();
  private readonly simulatedMirrorFailure = new Set<string>();

  private getTenantMap(tenantId: string): Map<string, StoredBucket> {
    let map = this.tenants.get(tenantId);
    if (!map) {
      map = new Map<string, StoredBucket>();
      this.tenants.set(tenantId, map);
    }
    return map;
  }

  private sessionOwner(projectKey: string, sessionId: string): string | null {
    const prefix = `${projectKey}\x1f${sessionId}`;
    for (const [tid, map] of this.tenants.entries()) {
      for (const k of map.keys()) {
        if (k === prefix || k.startsWith(`${prefix}\x1f`)) {
          return tid;
        }
      }
    }
    return null;
  }

  setSimulatedDelayMs(tenantId: string, delayMs: number): void {
    if (delayMs <= 0) {
      this.simulatedDelayMs.delete(tenantId);
    } else {
      this.simulatedDelayMs.set(tenantId, delayMs);
    }
  }

  setSimulatedMirrorFailure(tenantId: string, fail: boolean): void {
    if (fail) {
      this.simulatedMirrorFailure.add(tenantId);
    } else {
      this.simulatedMirrorFailure.delete(tenantId);
    }
  }

  private async maybeDelay(tenantId: string): Promise<void> {
    const delay = this.simulatedDelayMs.get(tenantId) ?? 0;
    if (delay > 0) {
      await new Promise((r) => setTimeout(r, delay));
    }
  }

  async appendForTenant(
    tenantId: string,
    key: SessionKey,
    entries: SessionStoreEntry[],
  ): Promise<void> {
    assertValidSessionKey(key);
    await this.maybeDelay(tenantId);
    if (this.simulatedMirrorFailure.has(tenantId)) {
      throw new Error("simulated_session_store_mirror_error");
    }
    const map = this.getTenantMap(tenantId);
    const k = storeMapKey(key.projectKey, key.sessionId, key.subpath);
    let bucket = map.get(k);
    if (!bucket) {
      bucket = { entries: [], seenUuids: new Set<string>(), mtime: Date.now() };
      map.set(k, bucket);
    }
    for (const entry of entries) {
      if (typeof entry.uuid === "string" && entry.uuid.length > 0) {
        if (bucket.seenUuids.has(entry.uuid)) continue;
        bucket.seenUuids.add(entry.uuid);
      }
      bucket.entries.push(structuredClone(entry));
    }
    bucket.mtime = Math.floor(Date.now());
  }

  async loadForTenant(tenantId: string, key: SessionKey): Promise<SessionStoreEntry[] | null> {
    assertValidSessionKey(key);
    await this.maybeDelay(tenantId);
    const map = this.tenants.get(tenantId);
    if (!map) return null;
    const bucket = map.get(storeMapKey(key.projectKey, key.sessionId, key.subpath));
    if (!bucket) return null;
    return structuredClone(bucket.entries);
  }

  async loadStrictForTenant(tenantId: string, key: SessionKey): Promise<SessionStoreEntry[] | null> {
    assertValidSessionKey(key);
    const owner = this.sessionOwner(key.projectKey, key.sessionId);
    if (owner !== null && owner !== tenantId) {
      throw new ResumeContractError(
        "cross_tenant_denied",
        `tenant ${tenantId} denied access to session ${key.sessionId}`,
      );
    }
    return this.loadForTenant(tenantId, key);
  }

  async getSessionMessagesForTenant(
    tenantId: string,
    projectKey: string,
    sessionId: string,
  ): Promise<SessionStoreEntry[]> {
    const entries = await this.loadStrictForTenant(tenantId, { projectKey, sessionId });
    return entries ?? [];
  }

  async listSessionsForTenant(
    tenantId: string,
    projectKey: string,
  ): Promise<Array<{ sessionId: string; mtime: number }>> {
    assertValidSegment(projectKey, "projectKey");
    await this.maybeDelay(tenantId);
    const map = this.tenants.get(tenantId);
    if (!map) return [];
    const results: Array<{ sessionId: string; mtime: number }> = [];
    const prefix = `${projectKey}\x1f`;
    for (const [k, bucket] of map.entries()) {
      if (!k.startsWith(prefix)) continue;
      const rest = k.slice(prefix.length);
      if (rest.includes("\x1f")) continue; // subkey
      results.push({ sessionId: rest, mtime: bucket.mtime });
    }
    return results.sort((a, b) => b.mtime - a.mtime);
  }

  async listSubkeysForTenant(
    tenantId: string,
    key: { projectKey: string; sessionId: string },
  ): Promise<string[]> {
    assertValidSegment(key.projectKey, "projectKey");
    assertValidSegment(key.sessionId, "sessionId");
    await this.maybeDelay(tenantId);
    const map = this.tenants.get(tenantId);
    if (!map) return [];
    const prefix = `${key.projectKey}\x1f${key.sessionId}\x1f`;
    const subkeys: string[] = [];
    for (const k of map.keys()) {
      if (k.startsWith(prefix)) {
        subkeys.push(k.slice(prefix.length));
      }
    }
    return subkeys.sort();
  }

  async listSubkeysStrictForTenant(
    tenantId: string,
    key: { projectKey: string; sessionId: string },
  ): Promise<string[]> {
    assertValidSegment(key.projectKey, "projectKey");
    assertValidSegment(key.sessionId, "sessionId");
    const owner = this.sessionOwner(key.projectKey, key.sessionId);
    if (owner !== null && owner !== tenantId) {
      throw new ResumeContractError(
        "cross_tenant_denied",
        `tenant ${tenantId} denied listSubkeys for ${key.sessionId}`,
      );
    }
    return this.listSubkeysForTenant(tenantId, key);
  }

  /**
   * Deletes main transcript and cascades ALL subagent subkeys when `key.subpath === undefined`
   * (satisfies GDPR Art. 17 subkey cascade erasure — ADR-338 / S10-5).
   */
  async deleteForTenant(tenantId: string, key: SessionKey): Promise<void> {
    assertValidSessionKey(key);
    await this.maybeDelay(tenantId);
    const map = this.tenants.get(tenantId);
    if (!map) return;
    if (key.subpath !== undefined) {
      map.delete(storeMapKey(key.projectKey, key.sessionId, key.subpath));
      return;
    }
    const base = storeMapKey(key.projectKey, key.sessionId);
    const subPrefix = `${base}\x1f`;
    for (const k of [...map.keys()]) {
      if (k === base || k.startsWith(subPrefix)) {
        map.delete(k);
      }
    }
  }

  async deleteStrictForTenant(tenantId: string, key: SessionKey): Promise<void> {
    assertValidSessionKey(key);
    const owner = this.sessionOwner(key.projectKey, key.sessionId);
    if (owner !== null && owner !== tenantId) {
      throw new ResumeContractError(
        "cross_tenant_denied",
        `tenant ${tenantId} denied deleteSession for ${key.sessionId}`,
      );
    }
    await this.deleteForTenant(tenantId, key);
  }

  countOrphanedSubkeys(tenantId: string, projectKey: string, sessionId: string): number {
    const map = this.tenants.get(tenantId);
    if (!map) return 0;
    const subPrefix = `${projectKey}\x1f${sessionId}\x1f`;
    let count = 0;
    for (const k of map.keys()) {
      if (k.startsWith(subPrefix)) count += 1;
    }
    return count;
  }

  async loadWithTimeout(
    tenantId: string,
    key: SessionKey,
    timeoutMs: number,
  ): Promise<SessionStoreEntry[] | null> {
    let timer: NodeJS.Timeout | undefined;
    try {
      return await Promise.race([
        this.loadStrictForTenant(tenantId, key),
        new Promise<never>((_resolve, reject) => {
          timer = setTimeout(() => {
            reject(
              new ResumeContractError(
                "session_store_load_timeout",
                `SessionStore.load timed out after ${timeoutMs}ms`,
              ),
            );
          }, timeoutMs);
        }),
      ]);
    } finally {
      if (timer) clearTimeout(timer);
    }
  }

  async listSubkeysWithTimeout(
    tenantId: string,
    key: { projectKey: string; sessionId: string },
    timeoutMs: number,
  ): Promise<string[]> {
    let timer: NodeJS.Timeout | undefined;
    try {
      return await Promise.race([
        this.listSubkeysStrictForTenant(tenantId, key),
        new Promise<never>((_resolve, reject) => {
          timer = setTimeout(() => {
            reject(
              new ResumeContractError(
                "session_store_list_subkeys_timeout",
                `SessionStore.listSubkeys timed out after ${timeoutMs}ms`,
              ),
            );
          }, timeoutMs);
        }),
      ]);
    } finally {
      if (timer) clearTimeout(timer);
    }
  }

  async probePrefillForTenant(
    tenantId: string,
    key: { projectKey: string; sessionId: string },
  ): Promise<TranscriptTailKind> {
    const entries = await this.loadStrictForTenant(tenantId, key);
    return classifyEntriesTail(entries);
  }

  forTenant(tenantId: string): SessionStore {
    return {
      append: (key, entries) => this.appendForTenant(tenantId, key, entries),
      load: (key) => this.loadForTenant(tenantId, key),
      listSessions: (projectKey) => this.listSessionsForTenant(tenantId, projectKey),
      delete: (key) => this.deleteForTenant(tenantId, key),
      listSubkeys: (key) => this.listSubkeysForTenant(tenantId, key),
    };
  }
}

export interface SessionStoreRpcRequest {
  readonly op: "append" | "load" | "listSessions" | "listSubkeys" | "delete";
  readonly tenantId?: string;
  readonly key?: SessionKey;
  readonly projectKey?: string;
  readonly entries?: SessionStoreEntry[];
}

export interface SessionStoreRpcResponse {
  readonly ok: boolean;
  readonly result?: unknown;
  readonly errorCode?: string;
  readonly errorMessage?: string;
}

/**
 * Per-socket server-side tenant-bound UDS RPC bridge for Mechanism C (`SessionStore`).
 * Each tenant sandbox mounts ONLY its own bound socket; client-supplied `tenantId` is
 * never trusted (mismatch rejects with `rpc_tenant_spoof_rejected`).
 */
export class RemoteSessionStoreRpcBridge {
  private readonly servers = new Map<string, { server: net.Server; sockPath: string }>();

  constructor(private readonly store: TenantScopedSessionStore) {}

  async listenForTenant(tenantId: string, sockPath: string): Promise<void> {
    const resolved = path.resolve(sockPath);
    fs.rmSync(resolved, { force: true });

    const server = net.createServer((socket) => {
      let buf = "";
      socket.on("data", (chunk) => {
        buf += chunk.toString("utf8");
        const nl = buf.indexOf("\n");
        if (nl === -1) return;
        const line = buf.slice(0, nl).trim();
        buf = buf.slice(nl + 1);
        void this.handleRpcLine(tenantId, line).then((resp) => {
          socket.end(`${JSON.stringify(resp)}\n`);
        });
      });
    });

    await new Promise<void>((resolve, reject) => {
      server.once("error", reject);
      server.listen(resolved, () => {
        fs.chmodSync(resolved, 0o600);
        resolve();
      });
    });
    this.servers.set(resolved, { server, sockPath: resolved });
  }

  private async handleRpcLine(
    boundTenantId: string,
    line: string,
  ): Promise<SessionStoreRpcResponse> {
    try {
      const req = JSON.parse(line) as SessionStoreRpcRequest;
      if (req.tenantId !== undefined && req.tenantId !== boundTenantId) {
        return {
          ok: false,
          errorCode: "rpc_tenant_spoof_rejected",
          errorMessage: `client tenantId '${req.tenantId}' rejected on socket bound to '${boundTenantId}'`,
        };
      }
      switch (req.op) {
        case "append":
          if (!req.key || !Array.isArray(req.entries)) {
            return { ok: false, errorCode: "invalid_store_key", errorMessage: "missing key/entries" };
          }
          await this.store.appendForTenant(boundTenantId, req.key, req.entries);
          return { ok: true, result: null };
        case "load":
          if (!req.key) {
            return { ok: false, errorCode: "invalid_store_key", errorMessage: "missing key" };
          }
          return { ok: true, result: await this.store.loadForTenant(boundTenantId, req.key) };
        case "listSessions":
          if (!req.projectKey) {
            return { ok: false, errorCode: "invalid_store_key", errorMessage: "missing projectKey" };
          }
          return {
            ok: true,
            result: await this.store.listSessionsForTenant(boundTenantId, req.projectKey),
          };
        case "listSubkeys":
          if (!req.key) {
            return { ok: false, errorCode: "invalid_store_key", errorMessage: "missing key" };
          }
          return {
            ok: true,
            result: await this.store.listSubkeysForTenant(boundTenantId, {
              projectKey: req.key.projectKey,
              sessionId: req.key.sessionId,
            }),
          };
        case "delete":
          if (!req.key) {
            return { ok: false, errorCode: "invalid_store_key", errorMessage: "missing key" };
          }
          await this.store.deleteForTenant(boundTenantId, req.key);
          return { ok: true, result: null };
        default:
          return { ok: false, errorCode: "invalid_store_key", errorMessage: "unknown op" };
      }
    } catch (err) {
      if (err instanceof ResumeContractError) {
        return { ok: false, errorCode: err.code, errorMessage: err.message };
      }
      return {
        ok: false,
        errorCode: "rpc_error",
        errorMessage: err instanceof Error ? err.message : String(err),
      };
    }
  }

  async invokeRawRpcOverSocket(
    sockPath: string,
    req: SessionStoreRpcRequest,
  ): Promise<SessionStoreRpcResponse> {
    return new Promise((resolve, reject) => {
      const client = net.createConnection({ path: sockPath });
      let data = "";
      client.on("connect", () => {
        client.write(`${JSON.stringify(req)}\n`);
      });
      client.on("data", (chunk) => {
        data += chunk.toString("utf8");
      });
      client.on("end", () => {
        try {
          resolve(JSON.parse(data.trim()) as SessionStoreRpcResponse);
        } catch (err) {
          reject(err);
        }
      });
      client.on("error", reject);
    });
  }

  async closeAll(): Promise<void> {
    for (const entry of this.servers.values()) {
      await new Promise<void>((resolve) => {
        entry.server.close(() => resolve());
      });
      fs.rmSync(entry.sockPath, { force: true });
    }
    this.servers.clear();
  }
}

export function validateTenantClaudeConfigDir(opts: {
  readonly claudeConfigDir: string;
  readonly workspaceHostDir: string;
  readonly statfsTypeReader?: StatfsTypeReader;
}): string {
  const resolvedCfg = path.resolve(opts.claudeConfigDir);
  let st: fs.Stats;
  try {
    st = fs.lstatSync(resolvedCfg);
  } catch {
    throw new ResumeContractError("config_dir_symlink", `unreadable CLAUDE_CONFIG_DIR: ${resolvedCfg}`);
  }
  if (st.isSymbolicLink() || !st.isDirectory()) {
    throw new ResumeContractError("config_dir_symlink", `CLAUDE_CONFIG_DIR must be a non-symlink directory: ${resolvedCfg}`);
  }
  if ((st.mode & 0o077) !== 0) {
    throw new ResumeContractError(
      "config_dir_mode_invalid",
      `CLAUDE_CONFIG_DIR must be mode 0700 (found 0${(st.mode & 0o777).toString(8)})`,
    );
  }
  assertSafeAncestorDirs(resolvedCfg, "CLAUDE_CONFIG_DIR");
  assertBlockBackedFilesystem(resolvedCfg, opts.statfsTypeReader);

  const realCfg = fs.realpathSync(resolvedCfg);
  const realWs = fs.realpathSync(path.resolve(opts.workspaceHostDir));
  const wsWithSep = realWs.endsWith(path.sep) ? realWs : `${realWs}${path.sep}`;
  if (realCfg === realWs || realCfg.startsWith(wsWithSep)) {
    throw new ResumeContractError(
      "config_dir_inside_git_tree",
      `CLAUDE_CONFIG_DIR must sit outside git workspace tree (${realCfg})`,
    );
  }
  return realCfg;
}

export type TranscriptTailKind = "clean" | "empty" | "assistant" | "tool_use_orphan" | "corrupt_jsonl";

function isToolUseAssistantEntry(entry: Record<string, unknown>): boolean {
  const msg = entry.message as Record<string, unknown> | undefined;
  const content = msg?.content;
  if (!Array.isArray(content)) return false;
  return content.some(
    (block) =>
      block !== null &&
      typeof block === "object" &&
      (block as Record<string, unknown>).type === "tool_use",
  );
}

function classifyEntriesTail(entries: readonly SessionStoreEntry[] | null): TranscriptTailKind {
  if (!entries || entries.length === 0) return "empty";
  for (let i = entries.length - 1; i >= 0; i -= 1) {
    const entry = entries[i] as Record<string, unknown>;
    const type = entry.type;
    if (type === "result") return "clean";
    if (type === "assistant") {
      return isToolUseAssistantEntry(entry) ? "tool_use_orphan" : "assistant";
    }
    if (type === "user") {
      return "clean";
    }
  }
  return "clean";
}

/**
 * Canonical `applyPrefillGuard` tail probe supporting BOTH `{ dir, sessionStore }`
 * (Mechanism C) and local `CLAUDE_CONFIG_DIR` JSONL (Mechanism B).
 * Trims trailing empty newlines before checking the final JSONL line so valid
 * `\n`-terminated JSONL never false-positives as `"corrupt_jsonl"`.
 */
export async function probeTranscriptTail(opts: {
  readonly dir: string;
  readonly sessionId: string;
  readonly claudeConfigDir?: string;
  readonly sessionStore?: SessionStore;
  readonly projectKeyOverride?: string;
}): Promise<TranscriptTailKind> {
  const projectKey = opts.projectKeyOverride ?? canonicalProjectKeyFromDir(opts.dir);
  if (opts.sessionStore) {
    const entries = await opts.sessionStore.load({ projectKey, sessionId: opts.sessionId });
    return classifyEntriesTail(entries);
  }
  if (!opts.claudeConfigDir) return "empty";
  const filePath = path.join(opts.claudeConfigDir, "projects", projectKey, `${opts.sessionId}.jsonl`);
  let raw: string;
  try {
    raw = fs.readFileSync(filePath, "utf8");
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code === "ENOENT") {
      return "empty";
    }
    throw err;
  }
  const lines = raw
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter((l) => l.length > 0);
  if (lines.length === 0) return "empty";

  const parsed: SessionStoreEntry[] = [];
  for (const line of lines) {
    try {
      const obj = JSON.parse(line) as unknown;
      if (obj === null || typeof obj !== "object" || Array.isArray(obj)) {
        return "corrupt_jsonl";
      }
      parsed.push(obj as SessionStoreEntry);
    } catch {
      return "corrupt_jsonl";
    }
  }
  return classifyEntriesTail(parsed);
}

export interface DbHistoryMessage {
  readonly id: string;
  readonly role: "user" | "assistant";
  readonly content: string;
}

export interface PreparedResumePlan {
  readonly action: "native_resume" | "drop_resume_db_replay";
  readonly reason: string;
  readonly wastedSpawns: number;
  readonly toolOrphanResetPending: boolean;
  readonly emitContextReset: boolean;
  readonly replayedPrompt: string | null;
}

const DB_REPLAY_MAX_MESSAGES = 20;
const DB_REPLAY_MAX_PER_MSG_CHARS = 4_000;
const DB_REPLAY_MAX_TOTAL_CHARS = 32_000;

export function buildBoundedDbReplayPrompt(
  history: readonly DbHistoryMessage[],
  excludeMessageId?: string,
): string {
  const filtered = history
    .filter((m) => (excludeMessageId ? m.id !== excludeMessageId : true))
    .slice(-DB_REPLAY_MAX_MESSAGES);

  const lines: string[] = ["<prior-conversation>"];
  let totalChars = 0;
  for (const msg of filtered) {
    const truncated = msg.content.slice(0, DB_REPLAY_MAX_PER_MSG_CHARS);
    if (totalChars + truncated.length > DB_REPLAY_MAX_TOTAL_CHARS) break;
    totalChars += truncated.length;
    lines.push(`[${msg.role}]: ${truncated}`);
  }
  lines.push("</prior-conversation>");
  return lines.join("\n");
}

export class ControlPlaneResumeCoordinator {
  private readonly durableToolOrphanStore: Map<string, boolean>;
  private readonly mirrorErrorDegraded = new Set<string>();

  constructor(opts: { readonly durableToolOrphanStore?: Map<string, boolean> } = {}) {
    this.durableToolOrphanStore = opts.durableToolOrphanStore ?? new Map<string, boolean>();
  }

  recordMirrorError(conversationId: string): void {
    this.mirrorErrorDegraded.add(conversationId);
  }

  armToolOrphanReset(conversationId: string): void {
    this.durableToolOrphanStore.set(conversationId, true);
  }

  isToolOrphanResetPending(conversationId: string): boolean {
    return this.durableToolOrphanStore.get(conversationId) === true;
  }

  /** Clear point 1: fresh session ID captured after drop-resume rebuild. */
  onSessionIdCaptured(conversationId: string, _sessionId: string): void {
    this.durableToolOrphanStore.delete(conversationId);
    this.mirrorErrorDegraded.delete(conversationId);
  }

  /** Clear point 2: clean non-auth-failure text turn end. */
  onTextTurnEnd(conversationId: string, authFailure: boolean): void {
    if (!authFailure) {
      this.durableToolOrphanStore.delete(conversationId);
      this.mirrorErrorDegraded.delete(conversationId);
    }
  }

  async prepareResume(opts: {
    readonly conversationId: string;
    readonly sessionId: string | null;
    readonly dir: string;
    readonly claudeConfigDir?: string;
    readonly sessionStore?: SessionStore;
    readonly persona: "command_center" | "support";
    readonly dbHistory: readonly DbHistoryMessage[];
    readonly currentMessageId?: string;
  }): Promise<PreparedResumePlan> {
    const emitReset = (triggered: boolean): boolean =>
      triggered && opts.persona !== "support";

    if (this.mirrorErrorDegraded.has(opts.conversationId)) {
      return {
        action: "drop_resume_db_replay",
        reason: "mirror_error_degraded",
        wastedSpawns: 0,
        toolOrphanResetPending: this.isToolOrphanResetPending(opts.conversationId),
        emitContextReset: emitReset(true),
        replayedPrompt: buildBoundedDbReplayPrompt(opts.dbHistory, opts.currentMessageId),
      };
    }

    if (!opts.sessionId || this.isToolOrphanResetPending(opts.conversationId)) {
      return {
        action: "drop_resume_db_replay",
        reason: !opts.sessionId ? "no_session_id" : "tool_orphan_latch_active",
        wastedSpawns: 0,
        toolOrphanResetPending: this.isToolOrphanResetPending(opts.conversationId),
        emitContextReset: emitReset(true),
        replayedPrompt: buildBoundedDbReplayPrompt(opts.dbHistory, opts.currentMessageId),
      };
    }

    const tail = await probeTranscriptTail({
      dir: opts.dir,
      sessionId: opts.sessionId,
      claudeConfigDir: opts.claudeConfigDir,
      sessionStore: opts.sessionStore,
    });

    if (tail === "clean") {
      return {
        action: "native_resume",
        reason: "clean_transcript",
        wastedSpawns: 0,
        toolOrphanResetPending: false,
        emitContextReset: false,
        replayedPrompt: null,
      };
    }

    if (tail === "tool_use_orphan") {
      this.armToolOrphanReset(opts.conversationId);
    }

    return {
      action: "drop_resume_db_replay",
      reason: tail,
      wastedSpawns: 0,
      toolOrphanResetPending: this.isToolOrphanResetPending(opts.conversationId),
      emitContextReset: emitReset(true),
      replayedPrompt: buildBoundedDbReplayPrompt(opts.dbHistory, opts.currentMessageId),
    };
  }

  handleStaleResumeError(
    _conversationId: string,
    errorMessage: string,
    priorRetries: number,
  ): { readonly shouldRetryFresh: boolean; readonly staleResumeRetries: number } {
    if (!errorMessage.includes(SDK_STALE_RESUME_SESSION_ID)) {
      return { shouldRetryFresh: false, staleResumeRetries: priorRetries };
    }
    if (priorRetries >= 1) {
      return { shouldRetryFresh: false, staleResumeRetries: priorRetries };
    }
    return { shouldRetryFresh: true, staleResumeRetries: priorRetries + 1 };
  }

  handleWsAuthOkReconnect(opts: {
    readonly priorTurns: number;
    readonly resumed: boolean;
  }): { readonly emitGreeting: boolean; readonly reattached: boolean } {
    return {
      emitGreeting: opts.priorTurns === 0 && !opts.resumed,
      reattached: opts.resumed || opts.priorTurns > 0,
    };
  }
}

export interface EphemeralGateRecord {
  readonly gateId: string;
  readonly kind: "canUseTool" | "review" | "autonomous_disclosure";
  readonly controller: AbortController;
  readonly timer: NodeJS.Timeout;
  cancelled: boolean;
}

export interface GateCancellationReport {
  readonly cancelledCount: number;
  readonly expectedCount: number;
  readonly p95CancelMs: number;
  readonly maxCancelMs: number;
  readonly activeTimersCount: number;
  readonly leakedGrants: number;
}

export interface DurableApprovalRequest {
  readonly requestId: string;
  readonly tenantId: string;
  readonly conversationId: string;
  readonly toolName: string;
  readonly argsCanonical: string;
  readonly hmacSignature: string;
  status: "pending" | "consumed";
}

export class ApprovalGateLifecycleManager {
  private readonly ephemeralGates = new Map<string, EphemeralGateRecord>();
  private readonly executionGrants = new Set<string>();
  private readonly durableApprovals = new Map<string, DurableApprovalRequest>();
  private readonly hmacSecret = randomUUID();

  registerEphemeralGate(
    gateId: string,
    kind: "canUseTool" | "review" | "autonomous_disclosure",
    timeoutMs: number,
  ): AbortSignal {
    const controller = new AbortController();
    const timer = setTimeout(() => {
      controller.abort("gate_timeout");
      this.ephemeralGates.delete(gateId);
    }, timeoutMs);
    this.ephemeralGates.set(gateId, {
      gateId,
      kind,
      controller,
      timer,
      cancelled: false,
    });
    return controller.signal;
  }

  grantExecutionToken(grantId: string): void {
    this.executionGrants.add(grantId);
  }

  cancelAllEphemeralOnCrash(reason: string): GateCancellationReport {
    const expectedCount = this.ephemeralGates.size;
    const perGateMs: number[] = [];
    let cancelledCount = 0;

    for (const [id, gate] of [...this.ephemeralGates.entries()]) {
      const start = performance.now();
      clearTimeout(gate.timer);
      gate.controller.abort(reason);
      gate.cancelled = true;
      this.ephemeralGates.delete(id);
      cancelledCount += 1;
      perGateMs.push(performance.now() - start);
    }
    this.executionGrants.clear();

    const p95CancelMs = perGateMs.length > 0 ? round2(computePercentile(perGateMs, 95)) : 0;
    const maxCancelMs = perGateMs.length > 0 ? round2(Math.max(...perGateMs)) : 0;

    return {
      cancelledCount,
      expectedCount,
      p95CancelMs,
      maxCancelMs,
      activeTimersCount: this.ephemeralGates.size,
      leakedGrants: this.executionGrants.size,
    };
  }

  assertNoLeakedEphemeralGates(report: GateCancellationReport): void {
    if (
      report.cancelledCount !== report.expectedCount ||
      report.activeTimersCount > 0 ||
      report.leakedGrants > 0 ||
      report.maxCancelMs > 500
    ) {
      throw new ResumeContractError(
        "approval_gate_leak",
        `ephemeral gate leak: cancelled=${report.cancelledCount}/${report.expectedCount} timers=${report.activeTimersCount} grants=${report.leakedGrants} maxMs=${report.maxCancelMs}`,
      );
    }
  }

  private signDurableApproval(
    requestId: string,
    tenantId: string,
    conversationId: string,
    toolName: string,
    argsCanonical: string,
  ): string {
    return createHmac("sha256", this.hmacSecret)
      .update(`${requestId}|${tenantId}|${conversationId}|${toolName}|${argsCanonical}`, "utf8")
      .digest("hex");
  }

  createDurableApprovalRequest(opts: {
    readonly tenantId: string;
    readonly conversationId: string;
    readonly toolName: string;
    readonly argsCanonical: string;
  }): DurableApprovalRequest {
    const requestId = `adr309-${randomUUID()}`;
    const hmacSignature = this.signDurableApproval(
      requestId,
      opts.tenantId,
      opts.conversationId,
      opts.toolName,
      opts.argsCanonical,
    );
    const rec: DurableApprovalRequest = {
      requestId,
      tenantId: opts.tenantId,
      conversationId: opts.conversationId,
      toolName: opts.toolName,
      argsCanonical: opts.argsCanonical,
      hmacSignature,
      status: "pending",
    };
    this.durableApprovals.set(requestId, rec);
    return rec;
  }

  getDurableApprovalStatus(requestId: string): "pending" | "consumed" | "missing" {
    return this.durableApprovals.get(requestId)?.status ?? "missing";
  }

  consumeDurableApproval(opts: {
    readonly requestId: string;
    readonly tenantId: string;
    readonly conversationId: string;
    readonly toolName: string;
    readonly argsCanonical: string;
    readonly hmacSignature: string;
  }): "consumed" {
    const rec = this.durableApprovals.get(opts.requestId);
    if (!rec) {
      throw new ResumeContractError("approval_binding_mismatch", "unknown durable approval");
    }
    if (rec.status === "consumed") {
      throw new ResumeContractError("approval_already_consumed", "durable approval replay rejected");
    }
    const expectedSig = this.signDurableApproval(
      rec.requestId,
      opts.tenantId,
      opts.conversationId,
      opts.toolName,
      opts.argsCanonical,
    );
    const sigBuf = Buffer.from(opts.hmacSignature, "utf8");
    const expBuf = Buffer.from(expectedSig, "utf8");
    if (
      rec.tenantId !== opts.tenantId ||
      rec.conversationId !== opts.conversationId ||
      rec.toolName !== opts.toolName ||
      rec.argsCanonical !== opts.argsCanonical ||
      sigBuf.length !== expBuf.length ||
      !timingSafeEqual(sigBuf, expBuf)
    ) {
      throw new ResumeContractError(
        "approval_binding_mismatch",
        "durable approval action/tenant/conversation binding mismatch",
      );
    }
    rec.status = "consumed";
    return "consumed";
  }
}

export interface DrainResult {
  readonly outcome: "drained" | "escalated_sigkill";
  readonly durationMs: number;
  readonly quiescedBeforeReplication: boolean;
  readonly ephemeralGatesCancelled: number;
  readonly wsCloseCode: 1001;
}

export class DeployDrainCoordinator {
  readonly containerSigtermCeilingMs: number;
  private quiesceComplete = false;

  constructor(opts: { readonly containerSigtermCeilingMs?: number } = {}) {
    this.containerSigtermCeilingMs = opts.containerSigtermCeilingMs ?? 8_000;
  }

  assertCanStartReplication(): void {
    if (!this.quiesceComplete) {
      throw new ResumeContractError(
        "quiesce_order_violation",
        "git-data replication attempted before executor quiesce barrier resolved",
      );
    }
  }

  async drain(opts: {
    readonly sessionState: "idle" | "active" | "awaitingUser";
    readonly graceMs: number;
    readonly onQuiesce: () => Promise<void>;
    readonly onReplicateGitData: () => Promise<void>;
    readonly approvalGateManager?: ApprovalGateLifecycleManager;
  }): Promise<DrainResult> {
    const start = performance.now();
    this.quiesceComplete = false;
    let outcome: "drained" | "escalated_sigkill" = "drained";
    let ephemeralGatesCancelled = 0;

    if (opts.sessionState === "idle") {
      await opts.onQuiesce();
      this.quiesceComplete = true;
    } else {
      let timer: NodeJS.Timeout | undefined;
      try {
        await Promise.race([
          opts.onQuiesce(),
          new Promise<never>((_resolve, reject) => {
            timer = setTimeout(() => reject(new Error("drain_grace_exceeded")), opts.graceMs);
          }),
        ]);
        this.quiesceComplete = true;
      } catch {
        // Grace period expired (stuck active turn or awaitingUser): escalate SIGTERM -> SIGKILL
        outcome = "escalated_sigkill";
        if (opts.approvalGateManager) {
          const cancelReport = opts.approvalGateManager.cancelAllEphemeralOnCrash(
            "drain_escalated_sigkill",
          );
          opts.approvalGateManager.assertNoLeakedEphemeralGates(cancelReport);
          ephemeralGatesCancelled = cancelReport.cancelledCount;
        }
        this.quiesceComplete = true;
      } finally {
        if (timer) clearTimeout(timer);
      }
    }

    this.assertCanStartReplication();
    await opts.onReplicateGitData();

    return {
      outcome,
      durationMs: round2(performance.now() - start),
      quiescedBeforeReplication: this.quiesceComplete,
      ephemeralGatesCancelled,
      wsCloseCode: 1001,
    };
  }
}

export interface CanaryScanResult {
  readonly scannedSurfaces: number;
  readonly rawHits: number;
  readonly encodedHits: number;
  readonly positiveControlFound: boolean;
}

function buildPhaseShiftedVariants(canary: string): {
  readonly raw: string;
  readonly encoded: readonly string[];
} {
  const variants = new Set<string>();
  const rawBuf = Buffer.from(canary, "utf8");

  // 0, 1, and 2-byte prefix phase shifts for base64 & base64url (trims boundary alignment chars)
  for (const pad of ["", "A", "AA"]) {
    const shifted = Buffer.from(`${pad}${canary}`, "utf8");
    const b64 = shifted.toString("base64");
    const b64url = shifted.toString("base64url");
    // Drop leading 4 chars when padded and trailing padding chars so inner core matches any framing
    const startCut = pad.length > 0 ? 4 : 0;
    const coreB64 = b64.slice(startCut).replace(/=+$/, "");
    const coreB64Url = b64url.slice(startCut).replace(/=+$/, "");
    if (coreB64.length >= 8) variants.add(coreB64.slice(0, -1));
    if (coreB64Url.length >= 8) variants.add(coreB64Url.slice(0, -1));
  }

  variants.add(rawBuf.toString("hex"));
  variants.add(rawBuf.toString("hex").toUpperCase());
  variants.add(encodeURIComponent(canary));

  return { raw: canary, encoded: [...variants] };
}

/**
 * Multi-encoding canary scanner (raw + 0/1/2-byte phase-shifted base64/base64url + hex + URL).
 * Fails closed (`vacuous_canary_scan`) if `positiveControlFound` is false.
 */
export function scanForTenantCanary(
  surfaces: readonly string[],
  canary: string,
  positiveControlFound: boolean,
): CanaryScanResult {
  if (!positiveControlFound) {
    throw new ResumeContractError(
      "vacuous_canary_scan",
      "canary scan refused without verified positive control (positiveControlFound=false)",
    );
  }
  const { raw, encoded } = buildPhaseShiftedVariants(canary);
  let rawHits = 0;
  let encodedHits = 0;

  for (const surface of surfaces) {
    if (surface.includes(raw)) {
      rawHits += 1;
      continue;
    }
    if (encoded.some((variant) => surface.includes(variant))) {
      encodedHits += 1;
    }
  }

  return {
    scannedSurfaces: surfaces.length,
    rawHits,
    encodedHits,
    positiveControlFound: true,
  };
}
