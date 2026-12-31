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
import { createHmac, randomBytes, randomUUID, timingSafeEqual } from "node:crypto";
import fs from "node:fs";
import net from "node:net";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { z } from "zod/v4";
import {
  computePercentile,
  hasErrnoCode,
  round2,
  validateClaudeConfigDirectory,
  type StatfsTypeReader,
} from "./runsc-pin";

export const SDK_STALE_RESUME_SESSION_ID = "No conversation found with session ID";

export type ResumeContractErrorCode =
  | "cross_tenant_denied"
  | "rpc_tenant_spoof_rejected"
  | "invalid_store_key"
  | "config_dir_unreadable"
  | "config_dir_symlink"
  | "config_dir_inside_git_tree"
  | "config_dir_mode_invalid"
  | "session_store_load_timeout"
  | "session_store_list_subkeys_timeout"
  | "approval_binding_mismatch"
  | "approval_not_approved"
  | "approval_expired"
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

function assertValidSegment(value: unknown, label: string): asserts value is string {
  if (
    typeof value !== "string" ||
    !value ||
    value.length > 200 ||
    value.includes("\0") ||
    value === "." ||
    value === ".."
  ) {
    throw new ResumeContractError("invalid_store_key", `invalid ${label}: ${String(value)}`);
  }
  if (!SAFE_SEGMENT_RE.test(value)) {
    throw new ResumeContractError("invalid_store_key", `unsafe chars in ${label}: ${value}`);
  }
}

export function assertValidSessionKey(key: SessionKey): void {
  if (key === null || typeof key !== "object") {
    throw new ResumeContractError("invalid_store_key", "session key must be an object");
  }
  assertValidSegment(key.projectKey, "projectKey");
  assertValidSegment(key.sessionId, "sessionId");
  if (key.subpath !== undefined) {
    if (
      typeof key.subpath !== "string" ||
      !key.subpath ||
      key.subpath.startsWith("/") ||
      key.subpath.endsWith("/") ||
      key.subpath.includes("\0")
    ) {
      throw new ResumeContractError("invalid_store_key", `invalid subpath: ${String(key.subpath)}`);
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
  private readonly summaries = new Map<string, Map<string, string>>();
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

  private getTenantSummaryMap(tenantId: string): Map<string, string> {
    let map = this.summaries.get(tenantId);
    if (!map) {
      map = new Map<string, string>();
      this.summaries.set(tenantId, map);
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

  private async maybeDelay(tenantId: string, signal?: AbortSignal): Promise<void> {
    const delay = this.simulatedDelayMs.get(tenantId) ?? 0;
    if (delay <= 0) return;
    if (signal?.aborted) return;
    await new Promise<void>((resolve) => {
      const timer = setTimeout(() => {
        signal?.removeEventListener("abort", onAbort);
        resolve();
      }, delay);
      timer.unref?.();
      const onAbort = (): void => {
        clearTimeout(timer);
        resolve();
      };
      signal?.addEventListener("abort", onAbort, { once: true });
    });
  }

  setSummaryForTenant(
    tenantId: string,
    key: { projectKey: string; sessionId: string },
    summary: string,
  ): void {
    assertValidSegment(key.projectKey, "projectKey");
    assertValidSegment(key.sessionId, "sessionId");
    this.getTenantSummaryMap(tenantId).set(storeMapKey(key.projectKey, key.sessionId), summary);
  }

  getSummaryForTenant(
    tenantId: string,
    key: { projectKey: string; sessionId: string },
  ): string | null {
    assertValidSegment(key.projectKey, "projectKey");
    assertValidSegment(key.sessionId, "sessionId");
    return this.summaries.get(tenantId)?.get(storeMapKey(key.projectKey, key.sessionId)) ?? null;
  }

  async appendForTenant(
    tenantId: string,
    key: SessionKey,
    entries: SessionStoreEntry[],
  ): Promise<void> {
    assertValidSessionKey(key);
    if (!Array.isArray(entries)) {
      throw new ResumeContractError("invalid_store_key", "entries must be an array");
    }
    for (const entry of entries) {
      if (entry === null || typeof entry !== "object" || Array.isArray(entry)) {
        throw new ResumeContractError("invalid_store_key", "each entry must be a plain object");
      }
    }
    await this.maybeDelay(tenantId);
    if (this.simulatedMirrorFailure.has(tenantId)) {
      throw new Error("simulated_session_store_mirror_error");
    }
    if (entries.length === 0) return;

    const map = this.getTenantMap(tenantId);
    const k = storeMapKey(key.projectKey, key.sessionId, key.subpath);
    let bucket = map.get(k);
    if (!bucket) {
      bucket = { entries: [], seenUuids: new Set<string>(), mtime: Math.floor(Date.now()) };
      map.set(k, bucket);
    }
    let appendedCount = 0;
    for (const entry of entries) {
      if (typeof entry.uuid === "string" && entry.uuid.length > 0) {
        if (bucket.seenUuids.has(entry.uuid)) continue;
        bucket.seenUuids.add(entry.uuid);
      }
      bucket.entries.push(structuredClone(entry));
      appendedCount += 1;
    }
    if (appendedCount > 0) {
      bucket.mtime = Math.floor(Date.now());
    }
  }

  async loadForTenant(
    tenantId: string,
    key: SessionKey,
    signal?: AbortSignal,
  ): Promise<SessionStoreEntry[] | null> {
    assertValidSessionKey(key);
    await this.maybeDelay(tenantId, signal);
    const map = this.tenants.get(tenantId);
    if (!map) return null;
    const bucket = map.get(storeMapKey(key.projectKey, key.sessionId, key.subpath));
    if (!bucket) return null;
    return structuredClone(bucket.entries);
  }

  async loadStrictForTenant(
    tenantId: string,
    key: SessionKey,
    signal?: AbortSignal,
  ): Promise<SessionStoreEntry[] | null> {
    assertValidSessionKey(key);
    const owner = this.sessionOwner(key.projectKey, key.sessionId);
    if (owner !== null && owner !== tenantId) {
      throw new ResumeContractError(
        "cross_tenant_denied",
        `tenant ${tenantId} denied access to session ${key.sessionId}`,
      );
    }
    return this.loadForTenant(tenantId, key, signal);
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
    signal?: AbortSignal,
  ): Promise<string[]> {
    assertValidSegment(key.projectKey, "projectKey");
    assertValidSegment(key.sessionId, "sessionId");
    await this.maybeDelay(tenantId, signal);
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
    signal?: AbortSignal,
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
    return this.listSubkeysForTenant(tenantId, key, signal);
  }

  /**
   * Deletes main transcript and cascades ALL subagent subkeys and summaries
   * when `key.subpath === undefined` (satisfies GDPR Art. 17 cascade erasure — ADR-338 / S10-5).
   */
  async deleteForTenant(tenantId: string, key: SessionKey): Promise<void> {
    assertValidSessionKey(key);
    await this.maybeDelay(tenantId);
    const map = this.tenants.get(tenantId);
    if (key.subpath !== undefined) {
      map?.delete(storeMapKey(key.projectKey, key.sessionId, key.subpath));
      return;
    }
    const base = storeMapKey(key.projectKey, key.sessionId);
    const subPrefix = `${base}\x1f`;
    if (map) {
      for (const k of [...map.keys()]) {
        if (k === base || k.startsWith(subPrefix)) {
          map.delete(k);
        }
      }
    }
    this.summaries.get(tenantId)?.delete(base);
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

  private async withTimeout<T>(
    run: (signal: AbortSignal) => Promise<T>,
    timeoutMs: number,
    code: ResumeContractErrorCode,
    message: string,
  ): Promise<T> {
    const ac = new AbortController();
    let timer: NodeJS.Timeout | undefined;
    try {
      return await Promise.race([
        run(ac.signal),
        new Promise<never>((_resolve, reject) => {
          timer = setTimeout(() => {
            ac.abort();
            reject(new ResumeContractError(code, message));
          }, timeoutMs);
        }),
      ]);
    } finally {
      if (timer) clearTimeout(timer);
      ac.abort();
    }
  }

  async loadWithTimeout(
    tenantId: string,
    key: SessionKey,
    timeoutMs: number,
  ): Promise<SessionStoreEntry[] | null> {
    return this.withTimeout(
      (signal) => this.loadStrictForTenant(tenantId, key, signal),
      timeoutMs,
      "session_store_load_timeout",
      `SessionStore.load timed out after ${timeoutMs}ms`,
    );
  }

  async listSubkeysWithTimeout(
    tenantId: string,
    key: { projectKey: string; sessionId: string },
    timeoutMs: number,
  ): Promise<string[]> {
    return this.withTimeout(
      (signal) => this.listSubkeysStrictForTenant(tenantId, key, signal),
      timeoutMs,
      "session_store_list_subkeys_timeout",
      `SessionStore.listSubkeys timed out after ${timeoutMs}ms`,
    );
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

const MAX_RPC_FRAME_BYTES = 1024 * 1024;

const SESSION_KEY_RPC_SCHEMA = z.strictObject({
  projectKey: z.string(),
  sessionId: z.string(),
  subpath: z.string().optional(),
});

const SESSION_STORE_RPC_REQUEST_SCHEMA = z.strictObject({
  op: z.enum(["append", "load", "listSessions", "listSubkeys", "delete"]),
  tenantId: z.string().optional(),
  key: SESSION_KEY_RPC_SCHEMA.optional(),
  projectKey: z.string().optional(),
  entries: z.array(z.record(z.string(), z.unknown())).optional(),
});

/**
 * Per-socket server-side tenant-bound UDS RPC bridge for Mechanism C (`SessionStore`).
 * Each tenant sandbox mounts ONLY its own bound socket; client-supplied `tenantId` is
 * never trusted (mismatch rejects with `rpc_tenant_spoof_rejected`).
 */
export class RemoteSessionStoreRpcBridge {
  private readonly servers = new Map<string, { server: net.Server; sockPath: string }>();
  private readonly activeSockets = new Set<net.Socket>();

  constructor(private readonly store: TenantScopedSessionStore) {}

  async listenForTenant(tenantId: string, sockPath: string): Promise<void> {
    const resolved = path.resolve(sockPath);
    fs.rmSync(resolved, { force: true });

    const server = net.createServer((socket) => {
      this.activeSockets.add(socket);
      socket.once("close", () => {
        this.activeSockets.delete(socket);
      });
      socket.on("error", () => {
        socket.destroy();
      });

      const chunks: Buffer[] = [];
      let totalBytes = 0;
      let handled = false;

      socket.on("data", (chunk: Buffer) => {
        if (handled) return;
        totalBytes += chunk.length;
        if (totalBytes > MAX_RPC_FRAME_BYTES) {
          handled = true;
          socket.destroy();
          return;
        }
        chunks.push(chunk);
        const nlIdx = chunk.indexOf(0x0a);
        if (nlIdx === -1) return;
        handled = true;
        const rawBuf = Buffer.concat(chunks);
        const firstNl = rawBuf.indexOf(0x0a);
        const line = rawBuf.subarray(0, firstNl === -1 ? rawBuf.length : firstNl).toString("utf8").trim();
        void this.handleRpcLine(tenantId, line)
          .then((resp) => {
            if (!socket.destroyed) {
              socket.end(`${JSON.stringify(resp)}\n`);
            }
          })
          .catch(() => {
            socket.destroy();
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
      const rawJson: unknown = JSON.parse(line);
      const parsedResult = SESSION_STORE_RPC_REQUEST_SCHEMA.safeParse(rawJson);
      if (!parsedResult.success) {
        return {
          ok: false,
          errorCode: "invalid_store_key",
          errorMessage: `invalid rpc payload: ${parsedResult.error.issues[0]?.message ?? "schema error"}`,
        };
      }
      const req = parsedResult.data;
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
          await this.store.appendForTenant(
            boundTenantId,
            req.key,
            req.entries as SessionStoreEntry[],
          );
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
    req: SessionStoreRpcRequest | Record<string, unknown>,
  ): Promise<SessionStoreRpcResponse> {
    return new Promise((resolve, reject) => {
      const client = net.createConnection({ path: sockPath });
      const chunks: Buffer[] = [];
      client.on("connect", () => {
        client.write(`${JSON.stringify(req)}\n`);
      });
      client.on("data", (chunk: Buffer) => {
        chunks.push(chunk);
      });
      client.on("end", () => {
        try {
          const parsed: unknown = JSON.parse(Buffer.concat(chunks).toString("utf8").trim());
          if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) {
            reject(new Error("RPC response must be a JSON object"));
            return;
          }
          resolve(parsed as SessionStoreRpcResponse);
        } catch (err) {
          reject(err);
        }
      });
      client.on("error", reject);
    });
  }

  async closeAll(): Promise<void> {
    for (const sock of [...this.activeSockets]) {
      sock.destroy();
    }
    this.activeSockets.clear();
    const entries = [...this.servers.values()];
    this.servers.clear();
    for (const entry of entries) {
      try {
        await new Promise<void>((resolve) => {
          entry.server.close(() => resolve());
        });
      } catch {
        // isolate close errors across servers
      }
      try {
        fs.rmSync(entry.sockPath, { force: true });
      } catch {
        // isolate unlink errors across servers
      }
    }
  }
}

export function validateTenantClaudeConfigDir(opts: {
  readonly claudeConfigDir: string;
  readonly workspaceHostDir: string;
  readonly statfsTypeReader?: StatfsTypeReader;
}): string {
  return validateClaudeConfigDirectory({
    claudeConfigHostDir: opts.claudeConfigDir,
    workspaceHostDir: opts.workspaceHostDir,
    label: "CLAUDE_CONFIG_DIR",
    statfsTypeReader: opts.statfsTypeReader,
    onError: (kind, message) => {
      if (kind === "unreadable") {
        throw new ResumeContractError("config_dir_unreadable", message);
      }
      if (kind === "symlink_or_not_dir") {
        throw new ResumeContractError("config_dir_symlink", message);
      }
      if (kind === "mode_invalid") {
        throw new ResumeContractError("config_dir_mode_invalid", message);
      }
      if (kind === "overlaps_workspace") {
        throw new ResumeContractError("config_dir_inside_git_tree", message);
      }
      throw new ResumeContractError("config_dir_mode_invalid", message);
    },
  });
}

export type TranscriptTailKind = "clean" | "empty" | "assistant" | "tool_use_orphan" | "corrupt_jsonl";

function isToolUseAssistantEntry(entry: Record<string, unknown>): boolean {
  const msg = entry.message;
  if (msg === null || typeof msg !== "object" || Array.isArray(msg)) return false;
  const content = (msg as Record<string, unknown>).content;
  if (!Array.isArray(content)) return false;
  return content.some(
    (block) =>
      block !== null &&
      typeof block === "object" &&
      !Array.isArray(block) &&
      (block as Record<string, unknown>).type === "tool_use",
  );
}

function classifyEntriesTail(entries: readonly SessionStoreEntry[] | null): TranscriptTailKind {
  if (!entries || entries.length === 0) return "empty";
  let sawTrailingAssistant = false;
  for (let i = entries.length - 1; i >= 0; i -= 1) {
    const entry = entries[i] as Record<string, unknown>;
    const type = entry.type;
    if (type === "assistant") {
      if (isToolUseAssistantEntry(entry)) return "tool_use_orphan";
      sawTrailingAssistant = true;
      continue;
    }
    if (type === "result") {
      return sawTrailingAssistant ? "assistant" : "clean";
    }
    if (type === "user") {
      return sawTrailingAssistant ? "assistant" : "clean";
    }
  }
  return sawTrailingAssistant ? "assistant" : "empty";
}

function readJsonlNoFollow(baseDir: string, projectKey: string, sessionId: string): string | null {
  assertValidSegment(projectKey, "projectKey");
  assertValidSegment(sessionId, "sessionId");

  const resolvedBase = path.resolve(baseDir);
  const dirs = [
    resolvedBase,
    path.join(resolvedBase, "projects"),
    path.join(resolvedBase, "projects", projectKey),
  ];
  for (const dir of dirs) {
    let st: fs.Stats;
    try {
      st = fs.lstatSync(dir);
    } catch (err) {
      if (hasErrnoCode(err, "ENOENT")) return null;
      throw err;
    }
    if (st.isSymbolicLink() || !st.isDirectory()) {
      throw new ResumeContractError(
        "config_dir_symlink",
        `transcript parent must be a non-symlink directory: ${dir}`,
      );
    }
  }

  const filePath = path.join(resolvedBase, "projects", projectKey, `${sessionId}.jsonl`);
  let fd: number;
  try {
    fd = fs.openSync(filePath, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
  } catch (err) {
    if (hasErrnoCode(err, "ENOENT")) return null;
    if (hasErrnoCode(err, "ELOOP")) {
      throw new ResumeContractError(
        "config_dir_symlink",
        `transcript file symlink rejected: ${filePath}`,
      );
    }
    throw err;
  }
  try {
    const st = fs.fstatSync(fd);
    if (!st.isFile()) {
      throw new ResumeContractError(
        "config_dir_symlink",
        `transcript path must be a regular file: ${filePath}`,
      );
    }
    return fs.readFileSync(fd, "utf8");
  } finally {
    fs.closeSync(fd);
  }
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
  assertValidSegment(projectKey, "projectKey");
  assertValidSegment(opts.sessionId, "sessionId");
  if (opts.sessionStore) {
    const entries = await opts.sessionStore.load({ projectKey, sessionId: opts.sessionId });
    return classifyEntriesTail(entries);
  }
  if (!opts.claudeConfigDir) return "empty";
  const raw = readJsonlNoFollow(opts.claudeConfigDir, projectKey, opts.sessionId);
  if (raw === null) return "empty";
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
  readonly action: "native_resume" | "drop_resume_db_replay" | "drop_resume_clean_reset";
  readonly reason: string;
  readonly wastedSpawns: number;
  readonly toolOrphanResetPending: boolean;
  readonly emitContextReset: boolean;
  readonly contextResetNotice: "CONTEXT_RESET_NOTICE_TOOL_USE_ORPHAN" | null;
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

  // Retain the MOST RECENT turns when total characters exceed DB_REPLAY_MAX_TOTAL_CHARS
  const keptReversed: string[] = [];
  let totalChars = 0;
  for (let i = filtered.length - 1; i >= 0; i -= 1) {
    const msg = filtered[i];
    const truncated = msg.content.slice(0, DB_REPLAY_MAX_PER_MSG_CHARS);
    if (totalChars + truncated.length > DB_REPLAY_MAX_TOTAL_CHARS) break;
    totalChars += truncated.length;
    keptReversed.push(`[${msg.role}]: ${truncated}`);
  }
  keptReversed.reverse();
  return ["<prior-conversation>", ...keptReversed, "</prior-conversation>"].join("\n");
}

export class ControlPlaneResumeCoordinator {
  private readonly durableToolOrphanStore: Map<string, boolean>;
  private readonly mirrorErrorDegraded: Set<string>;

  constructor(
    opts: {
      readonly durableToolOrphanStore?: Map<string, boolean>;
      readonly durableMirrorErrorStore?: Set<string>;
    } = {},
  ) {
    this.durableToolOrphanStore = opts.durableToolOrphanStore ?? new Map<string, boolean>();
    this.mirrorErrorDegraded = opts.durableMirrorErrorStore ?? new Set<string>();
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

    // Security P0-1 (`cc-dispatcher.ts` `_toolOrphanResetPending`):
    // Check the orphan latch FIRST (even when sessionId is null or mirrorErrorDegraded is set)
    // and skip ALL DB history replay so an unconfirmed tool proposal cannot be reconstructed.
    if (this.isToolOrphanResetPending(opts.conversationId)) {
      return {
        action: "drop_resume_clean_reset",
        reason: "tool_orphan_latch_active",
        wastedSpawns: 0,
        toolOrphanResetPending: true,
        emitContextReset: emitReset(true),
        contextResetNotice: "CONTEXT_RESET_NOTICE_TOOL_USE_ORPHAN",
        replayedPrompt: null,
      };
    }

    if (this.mirrorErrorDegraded.has(opts.conversationId)) {
      return {
        action: "drop_resume_db_replay",
        reason: "mirror_error_degraded",
        wastedSpawns: 0,
        toolOrphanResetPending: false,
        emitContextReset: emitReset(true),
        contextResetNotice: null,
        replayedPrompt: buildBoundedDbReplayPrompt(opts.dbHistory, opts.currentMessageId),
      };
    }

    if (!opts.sessionId) {
      const hasPriorHistory = opts.dbHistory.some((m) =>
        opts.currentMessageId ? m.id !== opts.currentMessageId : true,
      );
      return {
        action: "drop_resume_db_replay",
        reason: "no_session_id",
        wastedSpawns: 0,
        toolOrphanResetPending: false,
        emitContextReset: emitReset(hasPriorHistory),
        contextResetNotice: null,
        replayedPrompt: hasPriorHistory
          ? buildBoundedDbReplayPrompt(opts.dbHistory, opts.currentMessageId)
          : null,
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
        contextResetNotice: null,
        replayedPrompt: null,
      };
    }

    if (tail === "tool_use_orphan") {
      this.armToolOrphanReset(opts.conversationId);
      return {
        action: "drop_resume_clean_reset",
        reason: "tool_use_orphan",
        wastedSpawns: 0,
        toolOrphanResetPending: true,
        emitContextReset: emitReset(true),
        contextResetNotice: "CONTEXT_RESET_NOTICE_TOOL_USE_ORPHAN",
        replayedPrompt: null,
      };
    }

    return {
      action: "drop_resume_db_replay",
      reason: tail,
      wastedSpawns: 0,
      toolOrphanResetPending: false,
      emitContextReset: emitReset(true),
      contextResetNotice: null,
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

export type DurableApprovalStatus = "pending" | "approved" | "rejected" | "expired" | "consumed";

export interface DurableApprovalRequest {
  readonly requestId: string;
  readonly tenantId: string;
  readonly conversationId: string;
  readonly toolName: string;
  readonly argsCanonical: string;
  readonly hmacSignature: string;
  readonly expiresAtMs: number;
  status: DurableApprovalStatus;
}

export class ApprovalGateLifecycleManager {
  private readonly ephemeralGates = new Map<string, EphemeralGateRecord>();
  private readonly executionGrants = new Set<string>();
  private readonly durableApprovals = new Map<string, DurableApprovalRequest>();
  private readonly hmacSecret = randomBytes(32);

  registerEphemeralGate(
    gateId: string,
    kind: "canUseTool" | "review" | "autonomous_disclosure",
    timeoutMs: number,
  ): AbortSignal {
    const existing = this.ephemeralGates.get(gateId);
    if (existing) {
      clearTimeout(existing.timer);
      this.ephemeralGates.delete(gateId);
    }
    const controller = new AbortController();
    const timer = setTimeout(() => {
      this.ephemeralGates.delete(gateId);
      controller.abort("gate_timeout");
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

    try {
      for (const [id, gate] of [...this.ephemeralGates.entries()]) {
        const start = performance.now();
        clearTimeout(gate.timer);
        this.ephemeralGates.delete(id);
        gate.cancelled = true;
        try {
          gate.controller.abort(reason);
        } catch {
          // isolate throwing abort listeners so remaining gates/timers still cancel
        }
        cancelledCount += 1;
        perGateMs.push(performance.now() - start);
      }
    } finally {
      this.executionGrants.clear();
    }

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
      .update(
        JSON.stringify(["adr309.v1", requestId, tenantId, conversationId, toolName, argsCanonical]),
        "utf8",
      )
      .digest("hex");
  }

  createDurableApprovalRequest(opts: {
    readonly tenantId: string;
    readonly conversationId: string;
    readonly toolName: string;
    readonly argsCanonical: string;
    readonly ttlMs?: number;
    readonly nowMs?: number;
  }): DurableApprovalRequest {
    const requestId = `adr309-${randomUUID()}`;
    const hmacSignature = this.signDurableApproval(
      requestId,
      opts.tenantId,
      opts.conversationId,
      opts.toolName,
      opts.argsCanonical,
    );
    const now = opts.nowMs ?? Date.now();
    const rec: DurableApprovalRequest = {
      requestId,
      tenantId: opts.tenantId,
      conversationId: opts.conversationId,
      toolName: opts.toolName,
      argsCanonical: opts.argsCanonical,
      hmacSignature,
      expiresAtMs: now + (opts.ttlMs ?? 300_000),
      status: "pending",
    };
    this.durableApprovals.set(requestId, rec);
    return rec;
  }

  /**
   * Owner-only decision transition per ADR-309 Invariants 2 & 3:
   * `pending -> approved | rejected` and `approved -> rejected` (revoke).
   */
  decideDurableApproval(
    requestId: string,
    decision: "approved" | "rejected",
    nowMs: number = Date.now(),
  ): DurableApprovalStatus {
    const rec = this.durableApprovals.get(requestId);
    if (!rec) {
      throw new ResumeContractError("approval_binding_mismatch", "unknown durable approval");
    }
    if (rec.status === "consumed") {
      throw new ResumeContractError("approval_already_consumed", "cannot decide consumed approval");
    }
    if (rec.status === "expired") {
      throw new ResumeContractError("approval_expired", "cannot decide expired durable approval");
    }
    if (rec.status === "rejected") {
      throw new ResumeContractError("approval_not_approved", "cannot decide already-rejected durable approval");
    }
    if (nowMs >= rec.expiresAtMs) {
      rec.status = "expired";
      throw new ResumeContractError("approval_expired", "durable approval expired");
    }
    if (decision === "approved" && rec.status !== "pending") {
      throw new ResumeContractError(
        "approval_not_approved",
        `cannot approve durable approval in status '${rec.status}'`,
      );
    }
    rec.status = decision;
    return rec.status;
  }

  getDurableApprovalStatus(requestId: string): DurableApprovalStatus | "missing" {
    return this.durableApprovals.get(requestId)?.status ?? "missing";
  }

  consumeDurableApproval(opts: {
    readonly requestId: string;
    readonly tenantId: string;
    readonly conversationId: string;
    readonly toolName: string;
    readonly argsCanonical: string;
    readonly hmacSignature: string;
    readonly nowMs?: number;
  }): "consumed" {
    const rec = this.durableApprovals.get(opts.requestId);
    if (!rec) {
      throw new ResumeContractError("approval_binding_mismatch", "unknown durable approval");
    }
    if (rec.status === "consumed") {
      throw new ResumeContractError("approval_already_consumed", "durable approval replay rejected");
    }
    if (rec.status === "rejected") {
      throw new ResumeContractError(
        "approval_not_approved",
        "durable approval status 'rejected' cannot be consumed",
      );
    }
    if (rec.status === "expired") {
      throw new ResumeContractError("approval_expired", "durable approval already expired");
    }
    const now = opts.nowMs ?? Date.now();
    if (now >= rec.expiresAtMs) {
      rec.status = "expired";
      throw new ResumeContractError("approval_expired", "durable approval expired before consumption");
    }
    if (rec.status !== "approved") {
      throw new ResumeContractError(
        "approval_not_approved",
        `durable approval status '${rec.status}' cannot be consumed without explicit approval`,
      );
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

class DrainGraceExceededError extends Error {
  constructor() {
    super("drain_grace_exceeded");
    this.name = "DrainGraceExceededError";
  }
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
    readonly onForceKill?: () => Promise<void>;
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
            timer = setTimeout(() => reject(new DrainGraceExceededError()), opts.graceMs);
          }),
        ]);
        this.quiesceComplete = true;
      } catch (err) {
        if (!(err instanceof DrainGraceExceededError)) {
          throw err;
        }
        // Grace period expired (stuck active turn or awaitingUser): escalate SIGTERM -> SIGKILL
        // and await forced-exit barrier strictly BEFORE starting git-data replication.
        outcome = "escalated_sigkill";
        if (opts.approvalGateManager) {
          const cancelReport = opts.approvalGateManager.cancelAllEphemeralOnCrash(
            "drain_escalated_sigkill",
          );
          opts.approvalGateManager.assertNoLeakedEphemeralGates(cancelReport);
          ephemeralGatesCancelled = cancelReport.cancelledCount;
        }
        if (opts.onForceKill) {
          await opts.onForceKill();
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
  const urlEncoded = encodeURIComponent(canary);
  if (urlEncoded !== canary) variants.add(urlEncoded);
  const lower = canary.toLowerCase();
  if (lower !== canary) variants.add(lower);
  const unicodeEscaped = [...canary]
    .map((ch) => `\\u${ch.charCodeAt(0).toString(16).padStart(4, "0")}`)
    .join("");
  variants.add(unicodeEscaped);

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
