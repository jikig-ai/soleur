/**
 * The runner's durable state (ADR-352 D6, D7, D9, D11; plan "State (D7)"). One SQLite file on
 * the LUKS mount, one `node:sqlite` connection, three tables plus `meta`:
 *
 * - `ops`: one row per `(op_key, execution_epoch, stage_attempt)`. After the insert, `ops` is
 *   written with `UPDATE` only; there is no upsert against it anywhere (an upsert could
 *   resurrect a purged row), and a source-scan test pins that.
 * - `nonces`: every verified request's nonce, committed with the decision it caused.
 * - `erased_tenants`: tenant hashes erased by purge, kept 30 days.
 *
 * Only hashes are stored (`tenant_id_hash`, `project_id_hash`), never a raw tenant or project
 * id, never `repoId`, and never a callback body: callbacks are rebuilt from the columns at send
 * time. All terminal writes go through {@link RunnerStore.completeIfRunning}.
 */

import { DatabaseSync, type StatementSync } from "node:sqlite";

import { isRecord } from "../../factory-orchestrator/contract/bytes.ts";
import {
  CALLBACK_REASONS,
  HEAD_SHA_RE,
  NONCE_RETENTION_MS,
  SHA256_HEX_RE,
  STAGE_OUTCOMES,
  type CallbackReason,
  type StageOutcome,
} from "../../factory-orchestrator/contract/runner-wire.ts";

/** Schema version written by the bootstrap; any other non-zero value is refused. */
export const STORE_USER_VERSION = 1;

/** D10/F19: an `erased_tenants` row lives 30 days from the purge that created it. */
export const ERASED_TENANT_RETENTION_MS = 2_592_000_000;

/** The schema (plan "State (D7)"), applied once in the bootstrap transaction. */
export const SCHEMA_SQL = `
CREATE TABLE meta (k TEXT PRIMARY KEY, v TEXT NOT NULL) STRICT;
CREATE TABLE ops (
  op_key TEXT NOT NULL CHECK (length(op_key) BETWEEN 1 AND 256),
  execution_epoch INTEGER NOT NULL CHECK (execution_epoch >= 0),
  stage_attempt INTEGER NOT NULL CHECK (stage_attempt >= 1),
  run_id TEXT NOT NULL, stage TEXT NOT NULL,
  project_id_hash TEXT NOT NULL CHECK (length(project_id_hash) = 64 AND project_id_hash NOT GLOB '*[^0-9a-f]*'),
  tenant_id_hash TEXT NOT NULL CHECK (length(tenant_id_hash) = 64 AND tenant_id_hash NOT GLOB '*[^0-9a-f]*'),
  state TEXT NOT NULL CHECK (state IN ('running','completed')),
  outcome TEXT CHECK (outcome IN ('succeeded','failed')),
  reason TEXT CHECK (reason IN ('timeout','runner_restart_aborted','stage_error')),
  head_sha TEXT CHECK (head_sha IS NULL OR (length(head_sha) = 40 AND head_sha NOT GLOB '*[^0-9a-f]*')),
  callback_state TEXT NOT NULL DEFAULT 'none'
    CHECK (callback_state IN ('none','pending','delivered','abandoned')),
  deadline_ms INTEGER NOT NULL, created_ms INTEGER NOT NULL, completed_ms INTEGER,
  PRIMARY KEY (op_key, execution_epoch, stage_attempt),
  CHECK ((state = 'running' AND outcome IS NULL AND completed_ms IS NULL AND callback_state = 'none')
      OR (state = 'completed' AND outcome IS NOT NULL AND completed_ms IS NOT NULL AND callback_state <> 'none')),
  CHECK (outcome IS NOT 'succeeded' OR (reason IS NULL AND head_sha IS NOT NULL))
) STRICT;
CREATE TABLE nonces (nonce TEXT PRIMARY KEY CHECK (length(nonce) BETWEEN 16 AND 128),
  seen_ms INTEGER NOT NULL, ts_ms INTEGER NOT NULL) STRICT;
CREATE TABLE erased_tenants (
  tenant_id_hash TEXT PRIMARY KEY CHECK (length(tenant_id_hash) = 64 AND tenant_id_hash NOT GLOB '*[^0-9a-f]*'),
  expires_ms INTEGER NOT NULL) STRICT;
CREATE UNIQUE INDEX ops_one_running_per_op_key ON ops(op_key) WHERE state = 'running';
CREATE UNIQUE INDEX ops_one_running_per_run_stage ON ops(run_id, stage) WHERE state = 'running';
CREATE INDEX ops_run_stage ON ops(run_id, stage, op_key);
CREATE INDEX ops_tenant ON ops(tenant_id_hash, state);
CREATE INDEX ops_running_created ON ops(created_ms) WHERE state = 'running';
CREATE INDEX ops_completed_sweep ON ops(completed_ms) WHERE state = 'completed';
CREATE INDEX ops_callback_pending ON ops(deadline_ms) WHERE callback_state = 'pending';
CREATE INDEX nonces_seen ON nonces(seen_ms);
CREATE INDEX erased_expiry ON erased_tenants(expires_ms);
`;

/** Primary key of an `ops` row. */
export interface OpsKey {
  readonly opKey: string;
  readonly executionEpoch: number;
  readonly stageAttempt: number;
}

/** Row states. */
export type OpsState = "running" | "completed";

/** Callback delivery states. */
export type CallbackState = "none" | "pending" | "delivered" | "abandoned";

/** A decoded `ops` row. */
export interface OpsRow extends OpsKey {
  readonly runId: string;
  readonly stage: string;
  readonly projectIdHash: string;
  readonly tenantIdHash: string;
  readonly state: OpsState;
  readonly outcome: StageOutcome | null;
  readonly reason: CallbackReason | null;
  readonly headSha: string | null;
  readonly callbackState: CallbackState;
  readonly deadlineMs: number;
  readonly createdMs: number;
  readonly completedMs: number | null;
}

/** The columns written when a dispatch is accepted. */
export interface NewOpsRow extends OpsKey {
  readonly runId: string;
  readonly stage: string;
  readonly projectIdHash: string;
  readonly tenantIdHash: string;
  readonly deadlineMs: number;
  readonly createdMs: number;
}

/** A terminal outcome written by {@link RunnerStore.completeIfRunning}. */
export type TerminalWrite =
  | { readonly outcome: "succeeded"; readonly headSha: string; readonly reason?: undefined }
  | { readonly outcome: "failed"; readonly reason: CallbackReason; readonly headSha?: undefined };

/** Why the store cannot be used. */
export type StoreOpenFailure = "open_failed" | "pragma_mismatch" | "unknown_user_version" | "created_at_missing";

/** Thrown when a stored row fails {@link decodeOpsRow} (a schema or invariant breach). */
export class StoreInvariantError extends Error {
  override readonly name = "StoreInvariantError";
}

/** Thrown when a nonce insert conflicts with a recorded nonce (maps to `401 nonce_replay`). */
export class NonceReplayError extends Error {
  override readonly name = "NonceReplayError";
}

/** Thrown when a constraint (CHECK or unique index) refuses a write (maps to an unsigned 503). */
export class ConstraintViolationError extends Error {
  override readonly name = "ConstraintViolationError";
}

/** Thrown by {@link RunnerStore.transaction} on a nested call or an async callback. */
export class TransactionMisuseError extends Error {
  override readonly name = "TransactionMisuseError";
}

const OPS_STATES: ReadonlyArray<OpsState> = ["running", "completed"];
const CALLBACK_STATES: ReadonlyArray<CallbackState> = ["none", "pending", "delivered", "abandoned"];

function member<T extends string>(set: ReadonlyArray<T>, value: unknown): value is T {
  return typeof value === "string" && set.some((m) => m === value);
}

function safeInt(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value);
}

/**
 * Decodes one `ops` row (the only path from SQLite into an {@link OpsRow}; no `as` casts).
 *
 * @param row - A row object as returned by `node:sqlite`.
 * @returns The typed row.
 * @throws {StoreInvariantError} When any column is missing or out of its domain.
 */
export function decodeOpsRow(row: unknown): OpsRow {
  if (!isRecord(row)) throw new StoreInvariantError("ops row is not a record");
  const opKey = row["op_key"];
  const executionEpoch = row["execution_epoch"];
  const stageAttempt = row["stage_attempt"];
  const runId = row["run_id"];
  const stage = row["stage"];
  const projectIdHash = row["project_id_hash"];
  const tenantIdHash = row["tenant_id_hash"];
  const state = row["state"];
  const outcome = row["outcome"];
  const reason = row["reason"];
  const headSha = row["head_sha"];
  const callbackState = row["callback_state"];
  const deadlineMs = row["deadline_ms"];
  const createdMs = row["created_ms"];
  const completedMs = row["completed_ms"];
  if (
    typeof opKey !== "string" ||
    !safeInt(executionEpoch) ||
    !safeInt(stageAttempt) ||
    typeof runId !== "string" ||
    typeof stage !== "string" ||
    typeof projectIdHash !== "string" ||
    !SHA256_HEX_RE.test(projectIdHash) ||
    typeof tenantIdHash !== "string" ||
    !SHA256_HEX_RE.test(tenantIdHash) ||
    !member(OPS_STATES, state) ||
    !(outcome === null || member(STAGE_OUTCOMES, outcome)) ||
    !(reason === null || member(CALLBACK_REASONS, reason)) ||
    !(headSha === null || (typeof headSha === "string" && HEAD_SHA_RE.test(headSha))) ||
    !member(CALLBACK_STATES, callbackState) ||
    !safeInt(deadlineMs) ||
    !safeInt(createdMs) ||
    !(completedMs === null || safeInt(completedMs))
  ) {
    throw new StoreInvariantError("ops row failed decode");
  }
  return {
    opKey,
    executionEpoch,
    stageAttempt,
    runId,
    stage,
    projectIdHash,
    tenantIdHash,
    state,
    outcome,
    reason,
    headSha,
    callbackState,
    deadlineMs,
    createdMs,
    completedMs,
  };
}

function isMissing(row: unknown): boolean {
  return row === undefined || row === null;
}

function changesOf(result: { readonly changes: number | bigint }): number {
  return Number(result.changes);
}

/** Maps a `node:sqlite` error raised by a write into the runner's error classes. */
function classifyWriteError(err: unknown): unknown {
  if (err instanceof Error) {
    if (err.message.startsWith("UNIQUE constraint failed: nonces.nonce")) {
      return new NonceReplayError("nonce already recorded");
    }
    const errcode: unknown = Reflect.get(err, "errcode");
    if (typeof errcode === "number" && (errcode & 0xff) === 19) {
      return new ConstraintViolationError("constraint refused a write");
    }
  }
  return err;
}

/** The single SQLite connection with typed, literal-predicate queries. */
export class RunnerStore {
  readonly createdAtMs: number;
  /** Test seam: called with `commit` after every successful COMMIT (ordered event logs). */
  traceHook: ((event: "commit") => void) | null = null;
  private readonly db: DatabaseSync;
  private readonly stmts = new Map<string, StatementSync>();

  private constructor(db: DatabaseSync, createdAtMs: number) {
    this.db = db;
    this.createdAtMs = createdAtMs;
  }

  /**
   * Opens (and on first use bootstraps) the store. Callers check the mount sentinel first; this
   * function never decides where the file lives.
   *
   * Pragmas `journal_mode=WAL`, `synchronous=FULL`, `secure_delete=ON` and `temp_store=MEMORY`
   * are each read back. A fresh file (`user_version = 0`) gets the schema, `meta.created_at`
   * (inserted with `ON CONFLICT DO NOTHING`, never updated) and `user_version = 1` in one
   * transaction. Version 1 needs `created_at`; any other version is refused.
   *
   * @param path - The SQLite file path.
   * @param nowMs - Clock reading used as `created_at` for a fresh store.
   * @returns The store, or why it cannot be used.
   */
  static open(path: string, nowMs: number): { readonly ok: true; readonly store: RunnerStore } | { readonly ok: false; readonly reason: StoreOpenFailure } {
    let db: DatabaseSync;
    try {
      db = new DatabaseSync(path);
    } catch {
      return { ok: false, reason: "open_failed" };
    }
    const fail = (reason: StoreOpenFailure): { readonly ok: false; readonly reason: StoreOpenFailure } => {
      try {
        db.close();
      } catch {
        // closing a half-opened handle is best effort
      }
      return { ok: false, reason };
    };
    try {
      db.exec("PRAGMA journal_mode=WAL");
      db.exec("PRAGMA synchronous=FULL");
      db.exec("PRAGMA secure_delete=ON");
      db.exec("PRAGMA temp_store=MEMORY");
      const journal = db.prepare("PRAGMA journal_mode").get();
      const sync = db.prepare("PRAGMA synchronous").get();
      const secure = db.prepare("PRAGMA secure_delete").get();
      const temp = db.prepare("PRAGMA temp_store").get();
      if (
        !isRecord(journal) ||
        journal["journal_mode"] !== "wal" ||
        !isRecord(sync) ||
        sync["synchronous"] !== 2 ||
        !isRecord(secure) ||
        secure["secure_delete"] !== 1 ||
        !isRecord(temp) ||
        temp["temp_store"] !== 2
      ) {
        return fail("pragma_mismatch");
      }
      const versionRow = db.prepare("PRAGMA user_version").get();
      const version = isRecord(versionRow) ? versionRow["user_version"] : undefined;
      if (version === 0) {
        db.exec("BEGIN IMMEDIATE");
        try {
          db.exec(SCHEMA_SQL);
          db.prepare("INSERT INTO meta (k, v) VALUES ('created_at', ?) ON CONFLICT (k) DO NOTHING").run(String(nowMs));
          db.exec(`PRAGMA user_version = ${STORE_USER_VERSION}`);
          db.exec("COMMIT");
        } catch {
          if (db.isTransaction) db.exec("ROLLBACK");
          return fail("open_failed");
        }
      } else if (version !== STORE_USER_VERSION) {
        return fail("unknown_user_version");
      }
      const created = db.prepare("SELECT v FROM meta WHERE k = 'created_at'").get();
      if (isMissing(created) || !isRecord(created) || typeof created["v"] !== "string" || !/^\d{1,16}$/.test(created["v"])) {
        return fail("created_at_missing");
      }
      return { ok: true, store: new RunnerStore(db, Number(created["v"])) };
    } catch {
      return fail("open_failed");
    }
  }

  private stmt(sql: string): StatementSync {
    let s = this.stmts.get(sql);
    if (s === undefined) {
      s = this.db.prepare(sql);
      this.stmts.set(sql, s);
    }
    return s;
  }

  private write(sql: string, ...params: Array<string | number | null>): number {
    try {
      return changesOf(this.stmt(sql).run(...params));
    } catch (err) {
      throw classifyWriteError(err);
    }
  }

  /**
   * Runs `fn` inside `BEGIN IMMEDIATE` ... `COMMIT`, synchronously. Rolls back when `fn` throws
   * and rethrows. Refuses a nested call and a callback that returns a thenable (an `async`
   * function would commit before its awaited work ran), rolling back in both cases.
   *
   * @param fn - Synchronous work.
   * @returns What `fn` returned.
   * @throws {TransactionMisuseError} On nesting or a thenable result; otherwise whatever `fn` threw.
   */
  transaction<T>(fn: () => T): T {
    if (this.db.isTransaction) throw new TransactionMisuseError("nested transaction refused");
    this.db.exec("BEGIN IMMEDIATE");
    try {
      const result = fn();
      if (
        (typeof result === "object" || typeof result === "function") &&
        result !== null &&
        typeof Reflect.get(result, "then") === "function"
      ) {
        throw new TransactionMisuseError("transaction callback returned a thenable");
      }
      this.db.exec("COMMIT");
      this.traceHook?.("commit");
      return result;
    } catch (err) {
      if (this.db.isTransaction) this.db.exec("ROLLBACK");
      throw err;
    }
  }

  /** Whether `nonce` is already recorded (pipeline step 5). */
  hasNonce(nonce: string): boolean {
    return !isMissing(this.stmt("SELECT 1 AS x FROM nonces WHERE nonce = ?").get(nonce));
  }

  /**
   * Records a verified request's nonce.
   *
   * @throws {NonceReplayError} When the nonce is already recorded.
   */
  insertNonce(nonce: string, seenMs: number, tsMs: number): void {
    this.write("INSERT INTO nonces (nonce, seen_ms, ts_ms) VALUES (?, ?, ?)", nonce, seenMs, tsMs);
  }

  /** Inserts a new `running` row (the only INSERT into `ops`). */
  insertRunning(row: NewOpsRow): void {
    this.write(
      "INSERT INTO ops (op_key, execution_epoch, stage_attempt, run_id, stage, project_id_hash, tenant_id_hash, state, callback_state, deadline_ms, created_ms) VALUES (?, ?, ?, ?, ?, ?, ?, 'running', 'none', ?, ?)",
      row.opKey,
      row.executionEpoch,
      row.stageAttempt,
      row.runId,
      row.stage,
      row.projectIdHash,
      row.tenantIdHash,
      row.deadlineMs,
      row.createdMs,
    );
  }

  /** Reads one row by primary key, synchronously. */
  getOps(key: OpsKey): OpsRow | undefined {
    const row = this.stmt("SELECT * FROM ops WHERE op_key = ? AND execution_epoch = ? AND stage_attempt = ?").get(
      key.opKey,
      key.executionEpoch,
      key.stageAttempt,
    );
    return isMissing(row) ? undefined : decodeOpsRow(row);
  }

  /** Every row of one `opKey`, highest `(executionEpoch, stageAttempt)` first. */
  rowsForOpKey(opKey: string): OpsRow[] {
    return this.stmt("SELECT * FROM ops WHERE op_key = ? ORDER BY execution_epoch DESC, stage_attempt DESC")
      .all(opKey)
      .map(decodeOpsRow);
  }

  /** The highest-attempt row of `opKey` under `tenantIdHash` (reconcile; another tenant's row is invisible). */
  highestForOpKeyAndTenant(opKey: string, tenantIdHash: string): OpsRow | undefined {
    const row = this.stmt(
      "SELECT * FROM ops WHERE op_key = ? AND tenant_id_hash = ? ORDER BY execution_epoch DESC, stage_attempt DESC LIMIT 1",
    ).get(opKey, tenantIdHash);
    return isMissing(row) ? undefined : decodeOpsRow(row);
  }

  /** Whether a row in any state holds `(runId, stage)` under a different `opKey`. */
  hasOtherOpKeyForRunStage(runId: string, stage: string, opKey: string): boolean {
    return !isMissing(this.stmt("SELECT 1 AS x FROM ops WHERE run_id = ? AND stage = ? AND op_key <> ? LIMIT 1").get(runId, stage, opKey));
  }

  /** Whether an unexpired `erased_tenants` row exists for the hash. */
  isTenantErased(tenantIdHash: string, nowMs: number): boolean {
    return !isMissing(
      this.stmt("SELECT 1 AS x FROM erased_tenants WHERE tenant_id_hash = ? AND expires_ms > ?").get(tenantIdHash, nowMs),
    );
  }

  /**
   * F19: records an erasure. The first expiry stands; only an expired, unswept row is renewed.
   */
  recordErasedTenant(tenantIdHash: string, nowMs: number): void {
    this.write(
      "INSERT INTO erased_tenants (tenant_id_hash, expires_ms) VALUES (?, ?) ON CONFLICT (tenant_id_hash) DO UPDATE SET expires_ms = excluded.expires_ms WHERE erased_tenants.expires_ms <= ?",
      tenantIdHash,
      nowMs + ERASED_TENANT_RETENTION_MS,
      nowMs,
    );
  }

  /** The stored expiry of an erased tenant (tests and diagnostics). */
  erasedTenantExpiry(tenantIdHash: string): number | undefined {
    const row = this.stmt("SELECT expires_ms FROM erased_tenants WHERE tenant_id_hash = ?").get(tenantIdHash);
    if (isMissing(row) || !isRecord(row) || !safeInt(row["expires_ms"])) return undefined;
    return row["expires_ms"];
  }

  /** Running rows of one tenant. */
  runningForTenant(tenantIdHash: string): OpsRow[] {
    return this.stmt("SELECT * FROM ops WHERE tenant_id_hash = ? AND state = 'running'").all(tenantIdHash).map(decodeOpsRow);
  }

  /** Deletes every row of one tenant; returns the count. */
  deleteOpsForTenant(tenantIdHash: string): number {
    return this.write("DELETE FROM ops WHERE tenant_id_hash = ?", tenantIdHash);
  }

  /** Number of running rows (admission). */
  countRunning(): number {
    const row = this.stmt("SELECT count(*) AS n FROM ops WHERE state = 'running'").get();
    return isRecord(row) && safeInt(row["n"]) ? row["n"] : 0;
  }

  /** Every running row. */
  runningRows(): OpsRow[] {
    return this.stmt("SELECT * FROM ops WHERE state = 'running'").all().map(decodeOpsRow);
  }

  /** The primary key of every running row (sweeper running set). */
  runningKeys(): OpsKey[] {
    const out: OpsKey[] = [];
    for (const row of this.stmt("SELECT op_key, execution_epoch, stage_attempt FROM ops WHERE state = 'running'").all()) {
      if (!isRecord(row)) continue;
      const opKey = row["op_key"];
      const executionEpoch = row["execution_epoch"];
      const stageAttempt = row["stage_attempt"];
      if (typeof opKey === "string" && safeInt(executionEpoch) && safeInt(stageAttempt)) out.push({ opKey, executionEpoch, stageAttempt });
    }
    return out;
  }

  /** Running rows created before `beforeMs` (the sweeper's stuck-row rule). */
  runningCreatedBefore(beforeMs: number): OpsRow[] {
    return this.stmt("SELECT * FROM ops WHERE state = 'running' AND created_ms < ?").all(beforeMs).map(decodeOpsRow);
  }

  /** Every row whose callback is `pending`, earliest deadline first (recovery sends in this order). */
  pendingCallbackRows(): OpsRow[] {
    return this.stmt("SELECT * FROM ops WHERE callback_state = 'pending' ORDER BY deadline_ms").all().map(decodeOpsRow);
  }

  /**
   * The one terminal-write helper: `UPDATE ... WHERE state = 'running'`. Writes nothing when the
   * row is gone (purged) or already completed. A callback may be queued only when this returns
   * `true` (exactly one row changed).
   *
   * @returns `true` when exactly one row moved to `completed` with `callback_state = pending`.
   */
  completeIfRunning(key: OpsKey, terminal: TerminalWrite, completedMs: number): boolean {
    const changed = this.write(
      "UPDATE ops SET state = 'completed', outcome = ?, reason = ?, head_sha = ?, completed_ms = ?, callback_state = 'pending' WHERE op_key = ? AND execution_epoch = ? AND stage_attempt = ? AND state = 'running'",
      terminal.outcome,
      terminal.outcome === "failed" ? terminal.reason : null,
      terminal.outcome === "succeeded" ? terminal.headSha : null,
      completedMs,
      key.opKey,
      key.executionEpoch,
      key.stageAttempt,
    );
    return changed === 1;
  }

  /** Moves a `pending` callback to `delivered` or `abandoned`; `true` when a row changed. */
  settleCallback(key: OpsKey, to: "delivered" | "abandoned"): boolean {
    return (
      this.write(
        "UPDATE ops SET callback_state = ? WHERE op_key = ? AND execution_epoch = ? AND stage_attempt = ? AND callback_state = 'pending'",
        to,
        key.opKey,
        key.executionEpoch,
        key.stageAttempt,
      ) === 1
    );
  }

  /** D7 `duplicate_in_flight` re-send: a completed row's callback goes back to `pending`. */
  requeueCallback(key: OpsKey): boolean {
    return (
      this.write(
        "UPDATE ops SET callback_state = 'pending' WHERE op_key = ? AND execution_epoch = ? AND stage_attempt = ? AND state = 'completed'",
        key.opKey,
        key.executionEpoch,
        key.stageAttempt,
      ) === 1
    );
  }

  /** D11: deletes completed rows whose completion is older than `beforeMs`. */
  deleteCompletedBefore(beforeMs: number): number {
    return this.write("DELETE FROM ops WHERE state = 'completed' AND completed_ms < ?", beforeMs);
  }

  /** D6/D11: deletes nonces once `max(seen_ms, ts_ms) + 600 s` is strictly before `nowMs`. */
  pruneNonces(nowMs: number): number {
    // `seen_ms < now - retention` is implied by the predicate; it lets the scan use nonces_seen.
    return this.write(
      "DELETE FROM nonces WHERE seen_ms < ? AND max(seen_ms, ts_ms) + ? < ?",
      nowMs - NONCE_RETENTION_MS,
      NONCE_RETENTION_MS,
      nowMs,
    );
  }

  /** D11: deletes expired `erased_tenants` rows. */
  deleteExpiredErased(nowMs: number): number {
    return this.write("DELETE FROM erased_tenants WHERE expires_ms <= ?", nowMs);
  }

  /** P7: moves deleted pages out of the WAL after a purge commit or a sweep. */
  checkpoint(): void {
    this.db.exec("PRAGMA wal_checkpoint(TRUNCATE)");
  }

  /** The four pragmas as read back from this connection (tests and the Node 24 leg). */
  readPragmas(): { readonly journalMode: unknown; readonly synchronous: unknown; readonly secureDelete: unknown; readonly tempStore: unknown } {
    const read = (name: string): unknown => {
      const row = this.db.prepare(`PRAGMA ${name}`).get();
      return isRecord(row) ? row[name] : undefined;
    };
    return {
      journalMode: read("journal_mode"),
      synchronous: read("synchronous"),
      secureDelete: read("secure_delete"),
      tempStore: read("temp_store"),
    };
  }

  /** Row counts per table (tests and `/health`-free diagnostics). */
  counts(): { readonly ops: number; readonly nonces: number; readonly erased: number } {
    const n = (sql: string): number => {
      const row = this.stmt(sql).get();
      return isRecord(row) && safeInt(row["n"]) ? row["n"] : 0;
    };
    return {
      ops: n("SELECT count(*) AS n FROM ops"),
      nonces: n("SELECT count(*) AS n FROM nonces"),
      erased: n("SELECT count(*) AS n FROM erased_tenants"),
    };
  }

  /** Raw read for tests that scan every stored value (FR-25). */
  dumpAllTextValues(): string[] {
    const out: string[] = [];
    for (const table of ["meta", "ops", "nonces", "erased_tenants"]) {
      for (const row of this.db.prepare(`SELECT * FROM ${table}`).all()) {
        if (!isRecord(row)) continue;
        for (const value of Object.values(row)) {
          if (value !== null && value !== undefined) out.push(String(value));
        }
      }
    }
    return out;
  }

  /** Closes the connection. */
  close(): void {
    this.stmts.clear();
    this.db.close();
  }
}
