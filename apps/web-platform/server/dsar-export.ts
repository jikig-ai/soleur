// DSAR Art. 15 + Art. 20 self-serve export worker — Phase 5
// (feat-dsar-art15-export-endpoint #3637, plan rev-2).
//
// Architecture (per plan rev-2 C1 + Q-credential):
//   - Worker is `service_role` (NOT per-user JWT-at-rest, NOT per-user
//     JWT-mint-at-runtime). Per-row `WHERE owner_id = $1` is the
//     planner-level isolation (file-parse lint enforces presence per
//     AC30). `assertReadScope(rows, expectedUserId, table)` is the
//     runtime invariant that fires `CrossTenantViolation` + P0 Sentry
//     mirror if any row's owner ≠ expected (AC12 + FR9).
//   - In-process `setInterval` poller mirroring agent-runner.ts:698.
//     Single-instance per rate-limiter.ts:255-262; all three migrate
//     together when infra scales.
//   - On-startup orphan reset per S3 (replaces TR12 pg_cron).
//   - Per-job hard timeout via `AbortController` + manual `setTimeout`
//     per `cq-abort-signal-timeout-vs-fake-timers`.
//   - Disk-then-upload archive per Phase 0 spike outcome + ADR-028 §D4:
//     archive built to local tmpfile, then streamed via raw `fetch`
//     with `duplex: 'half'` from `fs.createReadStream()`. supabase-js
//     `upload(WebReadableStream)` buffers the body (Δ RSS ≈ 1.09×).
//
// Data sources (all in v1):
//   - SQL tables in `DSAR_TABLE_ALLOWLIST` (incl. nested via `joinVia`).
//   - `chat-attachments/<userId>/...` binaries via Storage list +
//     path-prefix guard (fail-job-loud on path-traversal per AC26).
//   - `/workspaces/<userId>/*` files via `O_NOFOLLOW + fstat` ino
//     verify (skip-with-manifest on symlink/ino-mismatch per AC26).
//   - Manifest LAST with serialization conventions per AC23.

import {
  createReadStream,
  statSync,
  openSync,
  fstatSync,
  closeSync,
  constants as fsConstants,
} from "node:fs";
import { mkdir, open, rm, stat, readdir } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, posix as posixPath } from "node:path";
import { createHash, randomBytes, randomInt, randomUUID } from "node:crypto";
import { isIP } from "node:net";
import { Readable, PassThrough } from "node:stream";
import { pipeline } from "node:stream/promises";
// archiver@8 is ESM-only with NO default export (breaking change from v7);
// `import archiver from "archiver"` synthesizes an `undefined` default under
// Node's `require(esm)` interop, so `archiver("zip", ...)` throws
// `(0, default) is not a function` under vitest (and would throw in any
// caller path that actually reaches `buildArchiveToDisk`). @types/archiver
// is still pinned at v7 (factory `export =` shape), so we cast the v8
// runtime namespace to the v7-aware `Archiver` instance type. Pattern
// matches `scripts/spike/dsar-streaming-upload.ts:53-58`.
import type { Archiver } from "archiver";
import * as ArchiverRuntime from "archiver";
type ZipArchiveCtor = new (opts: { zlib?: { level?: number } }) => Archiver;
const ZipArchive = (
  ArchiverRuntime as unknown as { ZipArchive: ZipArchiveCtor }
).ZipArchive;
import { isUuid } from "@/lib/is-uuid";
import { createServiceClient, serverUrl } from "@/lib/supabase/service";
import { describeDbError } from "@/server/dsar-db-error";
import { DsarAdmissionRateLimited, ReauthEventInvalid } from "./dsar-reauth";
import { DSAR_ACCOUNT_DELETED_FAILURE_REASON, type DsarExportFailureReason } from "./dsar-failure-reason";
import { mirrorCrossTenantViolation, hashUserId, reportSilentFallback, warnSilentFallback } from "./observability";
import {
  sendDsarExportReadyEmail,
  sendDsarExportFailedEmail,
} from "./notifications";
import { createChildLogger } from "./logger";
import {
  CODEX_NOTICE_SNAPSHOT_TABLE,
  DSAR_JOB_SNAPSHOT_ALLOWLIST,
  DSAR_TABLE_ALLOWLIST,
  type DsarTableSpec,
} from "./dsar-export-allowlist";
import { API_KEY_VERSIONS_NON_CIPHERTEXT_COLUMNS } from "./opencode-credential-lifecycle";
import { enumerateCoUploaderAttachments } from "./dsar-export-co-uploader";
import { startDsarExportPoller } from "./dsar-export-poller";
import { workspacePathForWorkspaceId } from "./workspace-resolver";
import {
  WorkspaceSourceUnavailableError,
  withDsarWorkspaceSource,
  workspaceRootVanished,
  type DsarSourceDb,
  type DsarWorkspaceAlias,
  type DsarWorkspaceInput,
  type DsarWorkspaceRoot,
  type DsarWorkspaceSkipReason,
  type DsarWorkspaceSourceKind,
} from "./dsar-workspace-source";

const log = createChildLogger("dsar-export");

/**
 * Resolve the on-disk workspace root used by the DSAR workspace-files
 * enumerator for `subjectUserId`.
 *
 * #5005: this is id-keyed (`<WORKSPACES_ROOT>/<subjectUserId>`) via
 * `workspacePathForWorkspaceId`, NOT read from the subject's legacy
 * `users.workspace_path` column — that column is stale/empty for accounts
 * provisioned after the ADR-044 `users → workspaces` relocation, which silently
 * truncated the workspace files from the export (an incomplete Art. 15/20
 * response).
 *
 * Resolver-selection (load-bearing): a DSAR is per-subject, so the SOLO/N2 path
 * (`workspace_id == user_id`) is correct — NOT the active-workspace resolver. A
 * member's personal data lives in their solo workspace; resolving their *active*
 * (possibly shared) workspace would over-export the owner's files into the
 * member's DSAR — a cross-tenant leak. The single-arg signature (no supabase
 * client, no active claim) makes that over-export structurally impossible.
 *
 * #13366: this path is the LOCAL working copy only. Which copy the export reads (this one, the git-data store, or a
 * named skip) is decided by `withDsarWorkspaceSource` (server/dsar-workspace-source.ts), keyed on the same solo id.
 */
export function resolveDsarWorkspacePath(subjectUserId: string): string {
  return workspacePathForWorkspaceId(subjectUserId);
}

// ---------------------------------------------------------------------------
// Phase 2 primitives — re-exported as-is so Phase 2's tests + the
// per-row WHERE lint keep pointing at the same surface.
// ---------------------------------------------------------------------------

export class CrossTenantViolation extends Error {
  readonly name = "CrossTenantViolation";
  readonly tableName: string;
  readonly expectedUserId: string;
  readonly offendingUserId: string | null;

  constructor(
    tableName: string,
    expectedUserId: string,
    offendingUserId: string | null,
  ) {
    super(`Cross-tenant violation in table "${tableName}"`);
    this.tableName = tableName;
    this.expectedUserId = expectedUserId;
    this.offendingUserId = offendingUserId;
  }
}

export interface AssertReadScopeOptions {
  ownerField?: string;
}

/**
 * Raised when the bundle exceeds DSAR_EXPORT_SIZE_CAP_MB. Mapped by
 * runExport to failure_reason='bundle_too_large' so the user-facing
 * email points to the operator-fallback flow instead of telling them
 * to retry.
 */
export class BundleTooLargeError extends Error {
  readonly name = "BundleTooLargeError";
}

export function assertReadScope<T extends Record<string, unknown>>(
  rows: T[],
  expectedUserId: string,
  tableName: string,
  options: AssertReadScopeOptions = {},
): T[] {
  const ownerField = options.ownerField ?? "owner_id";
  for (const row of rows) {
    const owner = row[ownerField];
    if (typeof owner !== "string" || owner !== expectedUserId) {
      const offending = typeof owner === "string" ? owner : null;
      const err = new CrossTenantViolation(
        tableName,
        expectedUserId,
        offending,
      );
      mirrorCrossTenantViolation(offending, expectedUserId, tableName, err);
      throw err;
    }
  }
  return rows;
}

// ---------------------------------------------------------------------------
// Art. 15(4) author-only redaction primitives (#4319).
//
// Per the plan's TR1: helpers live inside dsar-export.ts (NOT a separate
// module). Pure, side-effect-free, in-place mutation; returns `true` if
// redaction was applied so the call site can count.
//
// Field list is closed (`content`, `tool_calls`, `usage`, `draft_preview`,
// `action_class`). Any future migration that adds a free-text personal-
// data column to `messages` MUST sweep this file per
// `hr-write-boundary-sentinel-sweep-all-write-sites`.
// ---------------------------------------------------------------------------

export function redactRow<T extends Record<string, unknown>>(
  row: T,
  shouldRedact: boolean,
  fieldsToNull: readonly (keyof T)[],
  pseudonymCol?: keyof T,
  pseudonym?: string,
): boolean {
  if (!shouldRedact) return false;
  for (const f of fieldsToNull) {
    (row as Record<string, unknown>)[f as string] = null;
  }
  if (pseudonymCol && pseudonym !== undefined) {
    (row as Record<string, unknown>)[pseudonymCol as string] = pseudonym;
  }
  return true;
}

/**
 * Per-bundle pseudonymous identifier for a non-subject author.
 * `salt` is minted via crypto.randomBytes(32) at exportSqlTable entry
 * and held in closure — NEVER persisted to manifest / audit / log.
 * Returns `member_<hex12>` (48-bit collision space; birthday-safe past
 * ~10^6 distinct authors per bundle).
 */
export function pseudonymiseUserId(rawUserId: string, salt: Buffer): string {
  const h = createHash("sha256");
  h.update(salt);
  h.update(rawUserId);
  return `member_${h.digest("hex").slice(0, 12)}`;
}

// ---------------------------------------------------------------------------
// Constants
// ---------------------------------------------------------------------------

export const JOB_HARD_TIMEOUT_MS = 30 * 60 * 1000; // 30 min (the stale temp reaper's max age must exceed it)
const POLLER_INTERVAL_MS = 5 * 1000;
const SIGNED_URL_TTL_MS = 7 * 24 * 60 * 60 * 1000; // 7 days
const STORAGE_BUCKET = "dsar-exports";
// Bumped to 1.1.0 by #4319 — adds top-level `redactions[]` field
// disclosing Art. 15(4) author-only redactions to the subject (EDPB
// Guidelines 01/2022 §176). Paired bump in dsar-export-oversize.sh:130.
const MANIFEST_SCHEMA_VERSION = "1.2.0";
const SIZE_CAP_BYTES =
  (Number(process.env.DSAR_EXPORT_SIZE_CAP_MB) || 1024) * 1024 * 1024;

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------

export interface EnqueueExportInput {
  userId: string;
  workspaceId: string;
  sessionId: string;
  reauthEventId: string;
  requesterIp: string;
  userAgent: string;
}

export interface EnqueueExportResult {
  jobId: string;
  acknowledgedAt: string;
}

interface ManifestFileEntry {
  path: string;
  included: boolean;
  article?: "15" | "15+20";
  source_table?: string;
  row_count?: number;
  sha256?: string;
  bytes?: number;
  reason?: string;
  redacted?: boolean;
  redaction_reason?: string;
  uploader_pseudonym?: string;
}

interface ManifestRoot {
  schema_version: string;
  generated_at: string; // ISO 8601 with UTC offset (Z)
  user_id: string;
  job_id: string;
  serialization: {
    timestamp_format: "ISO 8601 with UTC offset (Z)";
    bytea_encoding: "base64";
    null_encoding: "JSON null";
    object_keys: "sorted alphabetically";
  };
  files: ManifestFileEntry[];
  excluded_files: ManifestFileEntry[];
  /**
   * Art. 15(4) author-only redactions applied to this bundle.
   * Disclosed to the subject per EDPB Guidelines 01/2022 §176.
   * One entry per table that had at least one redacted row.
   */
  redactions: { path: string; reason: string; count: number }[];
  /**
   * #13366 (Guard 7): where the workspace files came from. Exactly one value on every completed export; a store that
   * could not be read never completes (the job fails with `workspace_source_unavailable`).
   */
  workspace_source: DsarWorkspaceSourceKind;
  /** True iff `workspace_source` is `git_data_store`: edits not yet saved on the working copy are not included. */
  uncommitted_changes_not_included: boolean;
  /** Store labels whose tree is identical to an included one (materialized once). Empty for every other source. */
  workspace_aliases: DsarWorkspaceAlias[];
  /**
   * The named skip of a `none` / `none_store_disabled` source (`no_saved_workspace`, `store_disabled`,
   * `shared_with_members`); null for a plain `none` and for a source with files.
   */
  workspace_source_reason: DsarWorkspaceSkipReason | null;
  /**
   * CLO ruling (2026-12-02): how many co-member worktrees were left out; the archive carries the subject's own files
   * only and never a co-member's id. null when it could not be counted.
   */
  co_member_worktrees_excluded: number | null;
}

// ---------------------------------------------------------------------------
// JSON serialization with AC23 conventions:
//   - ISO 8601 with UTC offset (Date.toISOString -> "Z")
//   - base64 for bytea (Buffer / Uint8Array)
//   - JSON null for SQL NULL (default JSON.stringify behavior)
//   - sorted object keys for deterministic SHA-256
// ---------------------------------------------------------------------------

function isPlainObject(v: unknown): v is Record<string, unknown> {
  return (
    typeof v === "object" &&
    v !== null &&
    !Array.isArray(v) &&
    !(v instanceof Date) &&
    !(v instanceof Uint8Array)
  );
}

function dsarNormalize(value: unknown): unknown {
  if (value === null || value === undefined) return null;
  if (value instanceof Date) return value.toISOString();
  if (value instanceof Uint8Array) {
    return Buffer.from(value).toString("base64");
  }
  if (Buffer.isBuffer(value)) {
    return value.toString("base64");
  }
  if (Array.isArray(value)) return value.map(dsarNormalize);
  if (isPlainObject(value)) {
    const out: Record<string, unknown> = {};
    for (const key of Object.keys(value).sort()) {
      out[key] = dsarNormalize(value[key]);
    }
    return out;
  }
  return value;
}

export function dsarStringify(value: unknown): string {
  return JSON.stringify(dsarNormalize(value), null, 2);
}

function sha256Hex(buf: Buffer | string): string {
  const h = createHash("sha256");
  h.update(buf);
  return h.digest("hex");
}

// ---------------------------------------------------------------------------
// SQL table enumeration — per-row WHERE + assertReadScope on every read.
//
// The repeated `service.from(<table>).select("*").eq(<owner>, expectedUserId)`
// pattern is REQUIRED by the file-parse lint
// `dsar-worker-per-row-where.test.ts` (AC30 + C1). Refactoring this loop
// into a single `service.from(table)` helper that takes a column name
// would defeat the lint — the lint matches literal `.eq("<owner>", ...)`
// at every `service.from("<allowlisted-table>").select(...)` chain.
//
// For `joinVia` tables (messages, message_attachments), there is no
// direct owner column. The worker:
//   1. Fetches the parent ID set with the per-row WHERE on the parent.
//   2. Fetches the child rows scoped to those parent IDs via `.in(...)`.
//   3. Re-checks owner by service-role re-fetching the parent's owner
//      column for every returned child row and asserting equality. This
//      is `assertReadScope` adapted for joins.
// ---------------------------------------------------------------------------

interface TableExportResult {
  table: string;
  spec: DsarTableSpec;
  rows: Record<string, unknown>[];
  fieldContext?: Readonly<Record<string, string>>;
  // Error-mode: if the read failed for any reason, the worker fails
  // the entire job loud rather than silently skipping a table (Art. 15
  // completeness).
  error?: Error;
  // Art. 15(4) author-only redaction count for this table (#4319).
  // Surfaced into manifest.redactions[] by buildArchiveToDisk.
  redactionCount?: number;
}

interface DsarNoticeClaim {
  jobId: string;
  userId: string;
  workspaceId: string;
  claimId: string;
}

interface DsarNoticeWorkerClaim extends DsarNoticeClaim {
  ownerSessionId: string;
}

function isSnapshotTimestamp(value: unknown): value is string {
  return typeof value === "string" && Number.isFinite(Date.parse(value));
}

function isSnapshotGeneration(value: unknown): value is number | string {
  if (typeof value === "number") return Number.isSafeInteger(value) && value > 0;
  return typeof value === "string" && /^[1-9]\d{0,18}$/.test(value) &&
    BigInt(value) <= BigInt("9223372036854775807");
}

export async function readDsarNoticeSnapshot(
  { jobId, userId, workspaceId, claimId }: DsarNoticeClaim,
  signal: AbortSignal,
): Promise<TableExportResult> {
  const table = CODEX_NOTICE_SNAPSHOT_TABLE;
  const spec = DSAR_JOB_SNAPSHOT_ALLOWLIST[table];
  const { data, error, status, statusText } = await createServiceClient()
    .rpc("read_dsar_notice_snapshot", {
      p_job_id: jobId,
      p_user_id: userId,
      p_workspace_id: workspaceId,
      p_claim_id: claimId,
    })
    .abortSignal(signal);
  if (error) {
    throw new Error(`DSAR notice snapshot read failed: ${describeDbError(error, status, statusText)}`);
  }
  if (!Array.isArray(data)) throw new Error("DSAR notice snapshot unavailable");
  const rows = data.map((row: unknown) => {
    if (!isPlainObject(row)) throw new Error("DSAR invalid snapshot row");
    assertReadScope([row], userId, table, { ownerField: spec.ownerField });
    const {
      conversation_id, workspace_id, member_user_id, auth_mode_generation,
      workspace_member_created_at, issued_at, delivered_at, expires_at,
    } = row;
    if (
      !isUuid(conversation_id) || !isUuid(workspace_id) ||
      !isSnapshotGeneration(auth_mode_generation) ||
      !isSnapshotTimestamp(workspace_member_created_at) || !isSnapshotTimestamp(issued_at) ||
      (delivered_at !== null && !isSnapshotTimestamp(delivered_at)) || !isSnapshotTimestamp(expires_at)
    ) {
      throw new Error("DSAR invalid snapshot row");
    }
    return {
      conversation_id, workspace_id, member_user_id, auth_mode_generation,
      workspace_member_created_at, issued_at, delivered_at, expires_at,
    };
  });
  return {
    table,
    spec,
    rows,
    fieldContext: {
      auth_mode_generation: "Version of the conversation's authentication mode at issuance. Large versions are decimal strings to preserve precision.",
      workspace_member_created_at: "Start time of the workspace membership associated with the notice.",
    },
  };
}

// Post-mig 059 audit (#4319 Phase 0.3): the messages_workspace_member_insert
// RLS policy gates INSERT on is_workspace_member(workspace_id, auth.uid())
// — NOT on user_id matching conversation owner — and every server INSERT
// path (cc-dispatcher.ts, agent-runner.ts, kb-drift-ingest, cfo-on-payment-
// failed, github-on-event) omits `user_id` (defaults to NULL). A non-
// subject CAN write `user_id IS NULL` rows into a foreign-owned
// conversation. Fail-closed default: REDACT legacy NULL rows.
const LEGACY_NULL_IS_SUBJECT = false;

// Field list redacted on foreign-author messages. Closed set — any
// future migration adding a free-text or namespace-leaking column to
// `messages` MUST sweep this list per
// `hr-write-boundary-sentinel-sweep-all-write-sites`. The companion
// sentinel test at apps/web-platform/test/dsar-message-redact-fields-
// sweep.test.ts enforces this gate at CI time by parsing migration
// files for ALTER TABLE messages ADD COLUMN of text/jsonb shapes and
// asserting each new column appears here or in MESSAGE_NON_REDACT_
// ALLOWLIST below.
//
// Field rationale per column (Art. 15(4) review #4351 cross-reconcile):
//   content           — free-text body (M1 leak vector)
//   tool_calls        — jsonb — tool args + results (free-text PII)
//   usage             — jsonb (mig 040) — input_summary / result_summary
//                       embed conversation context
//   draft_preview     — text (mig 046) — pre-send free-text snippet
//   action_class      — text (mig 051) — open namespace, can encode
//                       Art. 9 special-category indicators
//   tier              — text (mig 046) — business tier signal about the
//                       third party (e.g., "external_brand_critical")
//   source            — text (mig 046) — pipeline source identifier
//   owning_domain     — text (mig 046) — third party's product surface
//                       (e.g., "cfo", "github", "legal")
//   urgency           — text (mig 046) — free-text urgency phrase
//                       ("client breach Tuesday")
//   trust_tier        — text (mig 046) — third party's trust band
//   source_ref        — text (mig 052) — namespace-id pattern such as
//                       `pr-<org>:<repo>:<number>` or `cve-<id>`; leaks
//                       third-party GitHub orgs / repos / CVE refs
//   leader_id         — text (mig 010) — domain leader identifier; may
//                       carry email-shaped or name-shaped values
//   template_id       — text (mig 053) — template identifier; usage
//                       pattern signal about the third party
const MESSAGE_REDACT_FIELDS = [
  "content",
  "tool_calls",
  "usage",
  "draft_preview",
  "action_class",
  "tier",
  "source",
  "owning_domain",
  "urgency",
  "trust_tier",
  "source_ref",
  "leader_id",
  "template_id",
] as const;

// Companion allowlist consumed by the migration-sweep sentinel test —
// every column on `public.messages` that is NEITHER in
// MESSAGE_REDACT_FIELDS NOR in this allowlist trips CI. Structural
// columns are safe to surface on a foreign-author row because they
// describe the bundle's own shape (thread position, the subject's
// workspace, timestamps, cache token counts) rather than the third
// party's content or namespace.
export const MESSAGE_NON_REDACT_ALLOWLIST = [
  "id",
  "conversation_id",
  "workspace_id",
  "user_id",
  "role",
  "status",
  "created_at",
  "cache_read_input_tokens",
  "cache_creation_input_tokens",
  // message_kind (mig 105) — structural discriminator ('turn_summary' vs
  // NULL='text'); describes the row's own shape, not third-party content,
  // so it is safe to surface on a foreign-author row. The summary BODY
  // lives in `content` (already redacted above), not here.
  "message_kind",
] as const;

export { MESSAGE_REDACT_FIELDS };

const ATTACHMENT_REDACT_FIELDS = ["storage_path", "filename"] as const;

export const REDACTION_REASON = "art-15-4-rights-of-others";

/**
 * Exported for the cross-tenant integration test (Phase 10).
 * Not part of the public worker API — callers should go through
 * `runExport` which orchestrates table reads + archive + upload.
 */
export async function exportSqlTable(
  // Per AC30, the per-row-WHERE lint expects `service.from("<table>")
  // .select(...).eq(<owner>, expectedUserId)` at every literal call
  // site. The worker enumerates each allowlisted table EXPLICITLY
  // below so the lint can pattern-match.
  expectedUserId: string,
  pseudonymSalt: Buffer,
  signal: AbortSignal,
): Promise<TableExportResult[]> {
  const service = createServiceClient();
  const results: TableExportResult[] = [];

  // -- users -------------------------------------------------------------
  {
    const { data, error, status, statusText } = await service
      .from("users")
      .select("*")
      .eq("id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`users read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "users", { ownerField: "id" });
    results.push({ table: "users", spec: DSAR_TABLE_ALLOWLIST.users, rows });
  }

  // -- workspace_engine_settings (migration 138) -----------------------
  {
    const { data, error, status, statusText } = await service
      .from("workspace_engine_settings")
      .select("*")
      .eq("updated_by", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`workspace_engine_settings read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "workspace_engine_settings", { ownerField: "updated_by" });
    results.push({ table: "workspace_engine_settings", spec: DSAR_TABLE_ALLOWLIST.workspace_engine_settings, rows });
  }

  // -- agent_engine_runs (migration 138) --------------------------------
  let engineRunIds: string[] = [];
  {
    const { data, error, status, statusText } = await service
      .from("agent_engine_runs")
      .select("*")
      .eq("created_by", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`agent_engine_runs read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "agent_engine_runs", { ownerField: "created_by" });
    engineRunIds = rows.map((row) => row.id).filter((id): id is string => typeof id === "string");
    results.push({ table: "agent_engine_runs", spec: DSAR_TABLE_ALLOWLIST.agent_engine_runs, rows });
  }

  // -- agent_engine_events (migration 138, join via run) ----------------
  {
    const { data, error, status, statusText } = await service
      .from("agent_engine_events")
      .select("*")
      .in("run_id", engineRunIds);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`agent_engine_events read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    results.push({ table: "agent_engine_events", spec: DSAR_TABLE_ALLOWLIST.agent_engine_events, rows });
  }

  // -- agent_engine_attempts (migration 215, joined through owned run) --
  {
    const { data, error, status, statusText } = await service
      .from("agent_engine_attempts")
      .select("id,run_id,status,created_at,updated_at,terminal_at,accepted_at")
      .in("run_id", engineRunIds);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`agent_engine_attempts read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    results.push({ table: "agent_engine_attempts", spec: DSAR_TABLE_ALLOWLIST.agent_engine_attempts, rows });
  }

  // -- agent_engine_recovery_checkpoints (migration 215, joined via run) --
  {
    const { data, error, status, statusText } = await service
      .from("agent_engine_recovery_checkpoints")
      .select("run_id,updated_at")
      .in("run_id", engineRunIds);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`agent_engine_recovery_checkpoints read failed: ${describeDbError(error, status, statusText)}`);
    const rows = ((data ?? []) as Record<string, unknown>[]).map((row) => ({
      ...row,
      checkpoint_present: true,
    }));
    results.push({ table: "agent_engine_recovery_checkpoints", spec: DSAR_TABLE_ALLOWLIST.agent_engine_recovery_checkpoints, rows });
  }

  // -- Codex history-transfer acknowledgments (migration 221) ----------
  {
    const { data, error, status, statusText } = await service
      .from("codex_history_transfer_acknowledgments")
      .select("conversation_id,member_user_id,auth_mode_generation,workspace_member_created_at,acknowledged_at")
      .eq("member_user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`codex_history_transfer_acknowledgments read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "codex_history_transfer_acknowledgments", { ownerField: "member_user_id" });
    results.push({
      table: "codex_history_transfer_acknowledgments",
      spec: DSAR_TABLE_ALLOWLIST.codex_history_transfer_acknowledgments,
      rows,
    });
  }

  // -- api_keys ----------------------------------------------------------
  {
    const { data, error, status, statusText } = await service
      .from("api_keys")
      .select("*")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`api_keys read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "api_keys", {
      ownerField: "user_id",
    });
    results.push({
      table: "api_keys",
      spec: DSAR_TABLE_ALLOWLIST.api_keys,
      rows,
    });
  }

  // -- workspace ID prefetch (for conversations UNION, #4358) -----------
  // Lightweight prefetch of workspace_ids the subject is a member of,
  // used to widen the conversations query below. The full
  // workspace_members export (`select("*")`) still runs in its own
  // section later; this prefetch only pulls the FK column needed for
  // the PostgREST `.or()` predicate.
  let prefetchWorkspaceIds: string[] = [];
  {
    const { data, error, status, statusText } = await service
      .from("workspace_members")
      .select("workspace_id")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error)
      throw new Error(
        `workspace_members (conversations prefetch) read failed: ${describeDbError(error, status, statusText)}`,
      );
    prefetchWorkspaceIds = ((data ?? []) as { workspace_id?: unknown }[])
      .map((r) => r.workspace_id)
      .filter((v): v is string => typeof v === "string");
  }

  // -- conversations -----------------------------------------------------
  // Art. 15 completeness (#4358): UNION of subject-owned conversations
  // (user_id = expectedUserId) AND conversations the subject participates
  // in via workspace membership (workspace_id IN prefetchWorkspaceIds).
  // This captures messages the subject authored in co-member-owned
  // conversations within shared workspaces. When prefetchWorkspaceIds is
  // empty (no workspace memberships), falls back to the direct-owner
  // predicate only.
  let conversationIds: string[] = [];
  {
    // visibility-sweep-audit: owner-scoped — DSAR exports are per-user per Art. 15
    // Per-row WHERE lint (AC30) requires the predicate (`.or()` or
    // `.eq()`) to appear in the same chain as the `.from()` call. The
    // ternary below keeps both paths in the single statement the lint
    // parses.
    const { data, error, status, statusText } =
      prefetchWorkspaceIds.length > 0
        ? await service
            .from("conversations")
            .select("*")
            .or(
              `user_id.eq.${expectedUserId},workspace_id.in.(${prefetchWorkspaceIds.join(",")})`,
            )
        : await service
            .from("conversations")
            .select("*")
            .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`conversations read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    // Two-arm cross-tenant assertion (#4358): every returned row MUST
    // satisfy (user_id = expectedUserId) OR (workspace_id is in the
    // subject's prefetched workspace set). Fail-closed via
    // CrossTenantViolation if neither arm holds.
    const wsSet = new Set(prefetchWorkspaceIds);
    for (const row of rows) {
      const isOwned =
        typeof row.user_id === "string" && row.user_id === expectedUserId;
      const isParticipated =
        typeof row.workspace_id === "string" && wsSet.has(row.workspace_id);
      if (!isOwned && !isParticipated) {
        const err = new CrossTenantViolation(
          "conversations",
          expectedUserId,
          typeof row.user_id === "string" ? row.user_id : null,
        );
        mirrorCrossTenantViolation(
          typeof row.user_id === "string" ? row.user_id : null,
          expectedUserId,
          "conversations",
          err,
        );
        throw err;
      }
    }
    conversationIds = rows
      .map((r) => r.id)
      .filter((v): v is string => typeof v === "string");
    results.push({
      table: "conversations",
      spec: DSAR_TABLE_ALLOWLIST.conversations,
      rows,
    });
  }

  // -- messages (joinVia conversations) ----------------------------------
  // Per-row Art. 15(4) redaction predicate (#4319): messages authored
  // by a non-subject within a subject-accessible conversation are returned
  // as structural shells (content + namespace columns nulled, raw
  // user_id replaced with a per-bundle salt-scoped pseudonym).
  // CrossTenantViolation runs BEFORE the redaction predicate (TR3
  // invariant) so the violation surface is unchanged.
  // #4358: conversationIds now includes both subject-owned AND
  // workspace-participated conversations (via the UNION above).
  let messageIds: string[] = [];
  // Allowlist (#4319): IDs of messages authored by the subject. The
  // attachments block redacts any attachment whose message_id is NOT
  // in this set (orphan / foreign-author parents → fail-closed).
  const subjectAuthoredMessageIds = new Set<string>();
  if (conversationIds.length > 0) {
    const { data, error, status, statusText } = await service
      .from("messages")
      .select("*")
      .in("conversation_id", conversationIds);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`messages read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    // No direct owner_id; verify every message's conversation_id is in
    // the set we already proved is scope-verified (owned OR workspace-
    // participated, #4358). If a service-role glitch returned a row
    // whose conversation_id is NOT in our scope-verified set, raise
    // CrossTenantViolation.
    const scopedConvSet = new Set(conversationIds);
    for (const row of rows) {
      if (typeof row.conversation_id !== "string" || !scopedConvSet.has(row.conversation_id)) {
        const err = new CrossTenantViolation(
          "messages",
          expectedUserId,
          null,
        );
        mirrorCrossTenantViolation(null, expectedUserId, "messages", err);
        throw err;
      }
    }
    messageIds = rows
      .map((r) => r.id)
      .filter((v): v is string => typeof v === "string");

    // Art. 15(4) per-row predicate. Runs AFTER cross-tenant assertion.
    let messagesRedactionCount = 0;
    for (const row of rows) {
      const rawUserId = row.user_id;
      const isSubjectAuthored =
        rawUserId === expectedUserId ||
        (rawUserId === null && LEGACY_NULL_IS_SUBJECT);
      if (isSubjectAuthored && typeof row.id === "string") {
        subjectAuthoredMessageIds.add(row.id);
      }
      const pseudonym = isSubjectAuthored
        ? undefined
        : typeof rawUserId === "string"
          ? pseudonymiseUserId(rawUserId, pseudonymSalt)
          : // Legacy NULL under fail-closed: redact content, leave user_id
            // as the actual NULL (no pseudonym needed for a NULL source).
            undefined;
      const applied = redactRow(
        row,
        !isSubjectAuthored,
        MESSAGE_REDACT_FIELDS,
        pseudonym !== undefined ? "user_id" : undefined,
        pseudonym,
      );
      if (applied) messagesRedactionCount += 1;
    }

    results.push({
      table: "messages",
      spec: DSAR_TABLE_ALLOWLIST.messages,
      rows,
      redactionCount: messagesRedactionCount,
    });
  } else {
    results.push({
      table: "messages",
      spec: DSAR_TABLE_ALLOWLIST.messages,
      rows: [],
      redactionCount: 0,
    });
  }

  // -- message_attachments (joinVia messages) ----------------------------
  // Art. 15(4) allowlist semantic (#4319): an attachment is preserved
  // ONLY when its parent message_id is in `subjectAuthoredMessageIds`.
  // Foreign-author parents and any parent we couldn't classify (orphan
  // shape) → redact storage_path + filename. Fail-closed.
  if (messageIds.length > 0) {
    const { data, error, status, statusText } = await service
      .from("message_attachments")
      .select("*")
      .in("message_id", messageIds);
    if (signal.aborted) throw new Error("aborted");
    if (error)
      throw new Error(`message_attachments read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    const ownedMsgSet = new Set(messageIds);
    for (const row of rows) {
      if (typeof row.message_id !== "string" || !ownedMsgSet.has(row.message_id)) {
        const err = new CrossTenantViolation(
          "message_attachments",
          expectedUserId,
          null,
        );
        mirrorCrossTenantViolation(
          null,
          expectedUserId,
          "message_attachments",
          err,
        );
        throw err;
      }
    }

    // Allowlist predicate. Runs AFTER cross-tenant assertion.
    let attachmentRedactionCount = 0;
    for (const row of rows) {
      const parentId =
        typeof row.message_id === "string" ? row.message_id : "";
      const shouldRedact = !subjectAuthoredMessageIds.has(parentId);
      const applied = redactRow(
        row,
        shouldRedact,
        ATTACHMENT_REDACT_FIELDS,
      );
      if (applied) attachmentRedactionCount += 1;
    }

    results.push({
      table: "message_attachments",
      spec: DSAR_TABLE_ALLOWLIST.message_attachments,
      rows,
      redactionCount: attachmentRedactionCount,
    });
  } else {
    results.push({
      table: "message_attachments",
      spec: DSAR_TABLE_ALLOWLIST.message_attachments,
      rows: [],
      redactionCount: 0,
    });
  }

  // -- kb_share_links ----------------------------------------------------
  {
    const { data, error, status, statusText } = await service
      .from("kb_share_links")
      .select("*")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`kb_share_links read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "kb_share_links", {
      ownerField: "user_id",
    });
    results.push({
      table: "kb_share_links",
      spec: DSAR_TABLE_ALLOWLIST.kb_share_links,
      rows,
    });
  }

  // -- team_names --------------------------------------------------------
  {
    const { data, error, status, statusText } = await service
      .from("team_names")
      .select("*")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`team_names read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "team_names", {
      ownerField: "user_id",
    });
    results.push({
      table: "team_names",
      spec: DSAR_TABLE_ALLOWLIST.team_names,
      rows,
    });
  }

  // -- audit_byok_use (founder_id) ---------------------------------------
  {
    const { data, error, status, statusText } = await service
      .from("audit_byok_use")
      .select("*")
      .eq("founder_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`audit_byok_use read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "audit_byok_use", {
      ownerField: "founder_id",
    });
    results.push({
      table: "audit_byok_use",
      spec: DSAR_TABLE_ALLOWLIST.audit_byok_use,
      rows,
    });
  }

  // -- tc_acceptances (T&C consent ledger; migration 044, AC15) ----------
  {
    const { data, error, status, statusText } = await service
      .from("tc_acceptances")
      .select("*")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`tc_acceptances read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "tc_acceptances", {
      ownerField: "user_id",
    });
    results.push({
      table: "tc_acceptances",
      spec: DSAR_TABLE_ALLOWLIST.tc_acceptances,
      rows,
    });
  }

  // -- scope_grants (per-action-class consent ledger; migration 048, PR-G #3947) --
  {
    const { data, error, status, statusText } = await service
      .from("scope_grants")
      .select("*")
      .eq("founder_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`scope_grants read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "scope_grants", {
      ownerField: "founder_id",
    });
    results.push({
      table: "scope_grants",
      spec: DSAR_TABLE_ALLOWLIST.scope_grants,
      rows,
    });
  }

  // -- audit_github_token_use (GitHub App token use audit; migration 052, PR-H #3244) --
  {
    const { data, error, status, statusText } = await service
      .from("audit_github_token_use")
      .select("*")
      .eq("founder_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`audit_github_token_use read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "audit_github_token_use", {
      ownerField: "founder_id",
    });
    results.push({
      table: "audit_github_token_use",
      spec: DSAR_TABLE_ALLOWLIST.audit_github_token_use,
      rows,
    });
  }

  // -- action_sends (per-send WORM signature ledger; migration 051, PR-H #4077) --
  // Art. 15 right of access: the founder is entitled to a copy of every
  // signature row the platform recorded under their authorization. Body
  // and recipient are persisted as SHA-256 hashes only — the raw values
  // never enter the table — but the founder still has access to the
  // metadata (action_class, tier_at_send, clicked_at, confirmed_typed,
  // approval_signature_sha256, grant_id). Marked Art. 15-only because
  // the row is platform-generated evidence of the click, not founder-
  // provided content; portability (Art. 20) does not apply.
  {
    const { data, error, status, statusText } = await service
      .from("action_sends")
      .select("*")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`action_sends read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "action_sends", {
      ownerField: "user_id",
    });
    results.push({
      table: "action_sends",
      spec: DSAR_TABLE_ALLOWLIST.action_sends,
      rows,
    });
  }

  // -- email_triage_items (operator email-triage WORM ledger; migration 102) --
  // Art. 15+20: sender/subject/summary/message_id are the data-subject-
  // linkable metadata of emails received in the operator's delegated ops@
  // inbox (legitimate interest, Art. 6(1)(f)). The body is never persisted
  // (structural parse-and-discard), so this export covers ALL stored
  // personal data for the class. WORM trigger + anonymise_email_triage_items
  // RPC handle Art. 17 erasure separately (user_id FK ON DELETE RESTRICT).
  {
    const { data, error, status, statusText } = await service
      .from("email_triage_items")
      .select("*")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`email_triage_items read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "email_triage_items", {
      ownerField: "user_id",
    });
    results.push({
      table: "email_triage_items",
      spec: DSAR_TABLE_ALLOWLIST.email_triage_items,
      rows,
    });
  }

  // -- inbox_item (operational-inbox notifications; migration 122) --
  // Art. 15 ACCESS: `.eq("user_id", …)` returns the subject's TARGETED rows only
  // (broadcast rows carry user_id NULL and are workspace-level, not personal).
  // The row's created_at/read_at/acted_at/archived_at are the subject's
  // notification-interaction history, held in no other allowlisted table. Art. 17
  // erasure is via user_id ON DELETE CASCADE (no anonymise RPC).
  {
    const { data, error, status, statusText } = await service
      .from("inbox_item")
      .select("*")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`inbox_item read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "inbox_item", {
      ownerField: "user_id",
    });
    results.push({
      table: "inbox_item",
      spec: DSAR_TABLE_ALLOWLIST.inbox_item,
      rows,
    });
  }

  // -- beta_contacts (beta-CRM contact head; migration 126, #6165, ADR-102) --
  // Art. 15+20: the owner-curated contact record (name/company/role/source +
  // pipeline fields) is personal data the owner provided, held under Art. 6(1)(f)
  // legitimate interest (LIA; PA-30). Owner-scoped by user_id. Art. 17 via
  // user_id ON DELETE CASCADE (no anonymise RPC — ADR-102 §4).
  {
    const { data, error, status, statusText } = await service
      .from("beta_contacts")
      .select("*")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`beta_contacts read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "beta_contacts", {
      ownerField: "user_id",
    });
    results.push({
      table: "beta_contacts",
      spec: DSAR_TABLE_ALLOWLIST.beta_contacts,
      rows,
    });
  }

  // -- interview_notes (beta-CRM dual-lens conversation notes; migration 126) --
  // Art. 15+20: the owner-provided verbatim conversation `body` + `lens[]`, held
  // under legitimate interest. Denormalized user_id carries the owner directly
  // (composite FK guarantees it equals the parent's owner). Art. 17 via the
  // composite FK ON DELETE CASCADE from beta_contacts.
  {
    const { data, error, status, statusText } = await service
      .from("interview_notes")
      .select("*")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`interview_notes read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "interview_notes", {
      ownerField: "user_id",
    });
    results.push({
      table: "interview_notes",
      spec: DSAR_TABLE_ALLOWLIST.interview_notes,
      rows,
    });
  }

  // -- beta_contact_stage_transitions (beta-CRM velocity history; migration 126) --
  // Art. 15 ACCESS only: controller-generated stage-change audit (from_stage/
  // to_stage/entered_at), not user-provided content. Owner-scoped by the
  // denormalized user_id. Art. 17 via the composite FK ON DELETE CASCADE.
  {
    const { data, error, status, statusText } = await service
      .from("beta_contact_stage_transitions")
      .select("*")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`beta_contact_stage_transitions read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "beta_contact_stage_transitions", {
      ownerField: "user_id",
    });
    results.push({
      table: "beta_contact_stage_transitions",
      spec: DSAR_TABLE_ALLOWLIST.beta_contact_stage_transitions,
      rows,
    });
  }

  // -- beta_contact_access_log (beta-CRM owner-read audit; migration 127, #6172) --
  // Art. 15 ACCESS only: controller-generated Art. 5(2) accountability log of the
  // owner's own reads of contact PII (contact_id + accessed_at), not user-provided
  // content. Owner-scoped by the denormalized user_id. Art. 17 via the composite
  // FK (contact_id, user_id) ON DELETE CASCADE from beta_contacts.
  {
    const { data, error, status, statusText } = await service
      .from("beta_contact_access_log")
      .select("*")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`beta_contact_access_log read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "beta_contact_access_log", {
      ownerField: "user_id",
    });
    results.push({
      table: "beta_contact_access_log",
      spec: DSAR_TABLE_ALLOWLIST.beta_contact_access_log,
      rows,
    });
  }

  // -- outbound_sends (cold-outbound WORM audit; migration 104, #5325) --
  // Art. 15: the founder is entitled to a copy of every cold send the platform
  // recorded on their behalf. Recipient + body are persisted as a keyed HMAC /
  // SHA-256 hashes only (raw values never enter the table); the founder still
  // has access to the metadata (recipient_hash, approved/per_send body hashes,
  // resend_id, action_class, sent_at). Art. 15-only — platform-generated audit
  // evidence, not founder-provided content (portability does not apply).
  {
    const { data, error, status, statusText } = await service
      .from("outbound_sends")
      .select("*")
      .eq("owner_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`outbound_sends read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "outbound_sends", {
      ownerField: "owner_id",
    });
    results.push({
      table: "outbound_sends",
      spec: DSAR_TABLE_ALLOWLIST.outbound_sends,
      rows,
    });
  }

  // -- email_suppression (per-founder permanent suppression set; migration 104, #5325) --
  // Art. 15: the founder can obtain which recipients they have suppressed
  // (recipient_hash — keyed HMAC, never plaintext — reason, added_at). Art.
  // 15-only: a derived control list, not portable founder-provided content.
  {
    const { data, error, status, statusText } = await service
      .from("email_suppression")
      .select("*")
      .eq("owner_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`email_suppression read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "email_suppression", {
      ownerField: "owner_id",
    });
    results.push({
      table: "email_suppression",
      spec: DSAR_TABLE_ALLOWLIST.email_suppression,
      rows,
    });
  }

  // -- template_authorizations (per-template authorization ledger; migration 053, PR-I #4078) --
  // Art. 15+20: the founder explicitly authorised each template via the
  // first-send-IS-authorization pattern (the Send click on a labeled
  // draft_one_click button IS the Art. 7(3) "specific" + "informed"
  // consent act). The ledger captures (template_hash, action_class,
  // authorized_at, expires_at, soft_reconfirm_at, max_sends, revoked_at,
  // revocation_reason, grant_id). Pure-template-hash + bounds are
  // user-generated context — Art. 20 portability applies alongside
  // Art. 15 access. WORM trigger + anonymise_template_authorizations
  // RPC handle erasure separately.
  {
    const { data, error, status, statusText } = await service
      .from("template_authorizations")
      .select("*")
      .eq("founder_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) {
      throw new Error(`template_authorizations read failed: ${describeDbError(error, status, statusText)}`);
    }
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "template_authorizations", {
      ownerField: "founder_id",
    });
    results.push({
      table: "template_authorizations",
      spec: DSAR_TABLE_ALLOWLIST.template_authorizations,
      rows,
    });
  }

  // -- organizations (migration 053, feat-team-workspace-multi-user) ----
  // Art. 15: every organization the user owns (1:1 today, N:1 future
  // when an operator-managed org adopts existing user as owner). Direct
  // ownerField = owner_user_id; no JOIN required.
  {
    const { data, error, status, statusText } = await service
      .from("organizations")
      .select("*")
      .eq("owner_user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`organizations read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "organizations", {
      ownerField: "owner_user_id",
    });
    results.push({
      table: "organizations",
      spec: DSAR_TABLE_ALLOWLIST.organizations,
      rows,
    });
  }

  // -- workspace_members (migration 053) --------------------------------
  // Art. 15+20: every membership row the user holds. Direct
  // ownerField = user_id; the row is user-provided (they clicked accept
  // on the invite) so portability applies. After a member is removed
  // via remove_workspace_member (058+062), their workspace_members row
  // is gone — the historical-attestations UNION below recovers
  // workspaceIds so the workspaces export still includes the workspace
  // they left.
  let workspaceIds: string[] = [];
  {
    const { data, error, status, statusText } = await service
      .from("workspace_members")
      .select("*")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error)
      throw new Error(`workspace_members read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "workspace_members", {
      ownerField: "user_id",
    });
    workspaceIds = rows
      .map((r) => r.workspace_id)
      .filter((v): v is string => typeof v === "string");
    results.push({
      table: "workspace_members",
      spec: DSAR_TABLE_ALLOWLIST.workspace_members,
      rows,
    });
  }

  // -- workspaceIds historical UNION (Approach A — #4230) ---------------
  // Add workspace_id values from workspace_member_attestations rows
  // where the user is the invitee — recovers workspaces the user has
  // since left (their workspace_members row was DELETEd by
  // remove_workspace_member, but the attestation row is WORM and
  // survives). Without this UNION a departed member's DSAR bundle
  // silently omits any workspace they left, which fails Art. 15
  // completeness for the workspaces export block below.
  {
    const { data, error, status, statusText } = await service
      .from("workspace_member_attestations")
      .select("workspace_id")
      .eq("invitee_user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error)
      throw new Error(
        `workspace_member_attestations (workspaceIds UNION) read failed: ${describeDbError(error, status, statusText)}`,
      );
    const historicalIds = ((data ?? []) as { workspace_id?: unknown }[])
      .map((r) => r.workspace_id)
      .filter((v): v is string => typeof v === "string");
    workspaceIds = Array.from(new Set([...workspaceIds, ...historicalIds]));
  }

  // -- workspaces (joinVia workspace_members) ---------------------------
  // Art. 15: the workspace rows the user belongs to, reached through
  // the workspace_members JOIN above (no direct user_id column on
  // workspaces). Cross-tenant scope: every returned row's id MUST
  // appear in the owner-scoped workspaceIds set (otherwise raise
  // CrossTenantViolation, mirroring the messages-via-conversations
  // shape).
  if (workspaceIds.length > 0) {
    const { data, error, status, statusText } = await service
      .from("workspaces")
      .select("*")
      .in("id", workspaceIds);
    if (signal.aborted) throw new Error("aborted");
    if (error) throw new Error(`workspaces read failed: ${describeDbError(error, status, statusText)}`);
    const rows = (data ?? []) as Record<string, unknown>[];
    const ownedSet = new Set(workspaceIds);
    for (const row of rows) {
      if (typeof row.id !== "string" || !ownedSet.has(row.id)) {
        const err = new CrossTenantViolation(
          "workspaces",
          expectedUserId,
          null,
        );
        mirrorCrossTenantViolation(null, expectedUserId, "workspaces", err);
        throw err;
      }
    }
    results.push({
      table: "workspaces",
      spec: DSAR_TABLE_ALLOWLIST.workspaces,
      rows,
    });
  } else {
    results.push({
      table: "workspaces",
      spec: DSAR_TABLE_ALLOWLIST.workspaces,
      rows: [],
    });
  }

  // -- workspace_member_attestations (migration 058) --------------------
  // Art. 15: WORM consent records the user clicked-accept on. Both the
  // INVITEE side (rows where the user clicked accept) and the INVITER
  // side (rows where the user invited someone) are personal data the
  // user has the right to access — once removed from the workspace,
  // a one-sided `.eq("invitee_user_id", X)` would miss every inviter-
  // side row, especially for ex-members whose workspace_members linkage
  // is gone (#4230 Kieran P1-1).
  //
  // The `.or()` filter recovers BOTH sides under one query. The inlined
  // two-arm scope check below (NOT assertReadScope — which is single-
  // ownerField) asserts each returned row's owner column matches
  // expectedUserId on EITHER invitee_user_id OR inviter_user_id.
  {
    const { data, error, status, statusText } = await service
      .from("workspace_member_attestations")
      .select("*")
      .or(
        `invitee_user_id.eq.${expectedUserId},inviter_user_id.eq.${expectedUserId}`,
      );
    if (signal.aborted) throw new Error("aborted");
    if (error)
      throw new Error(
        `workspace_member_attestations read failed: ${describeDbError(error, status, statusText)}`,
      );
    const rows = (data ?? []) as Record<string, unknown>[];
    // Two-arm scope check: row belongs to expectedUserId iff EITHER
    // invitee_user_id OR inviter_user_id matches. Anonymised (post-
    // Art-17) rows where both columns are NULL are surfaced via the
    // .or() because the row's anonymise transition is the cascade
    // signal; but the response set must not contain rows where NEITHER
    // column matches the user (PostgREST .or() shape never returns
    // those, but we re-assert defensively).
    for (const row of rows) {
      const inv = (row as { invitee_user_id?: unknown }).invitee_user_id;
      const inr = (row as { inviter_user_id?: unknown }).inviter_user_id;
      const ok = inv === expectedUserId || inr === expectedUserId;
      if (!ok) {
        const offending =
          typeof inv === "string"
            ? inv
            : typeof inr === "string"
            ? inr
            : null;
        const err = new CrossTenantViolation(
          "workspace_member_attestations",
          expectedUserId,
          offending,
        );
        mirrorCrossTenantViolation(
          offending,
          expectedUserId,
          "workspace_member_attestations",
          err,
        );
        throw err;
      }
    }
    results.push({
      table: "workspace_member_attestations",
      spec: DSAR_TABLE_ALLOWLIST.workspace_member_attestations,
      rows,
    });
  }

  // -- workspace_invitations (migration 075, #4519) ----------------------
  // Art. 15+20: pending and resolved invitations where the user is
  // invitee or inviter. Two-arm scope check mirrors attestations.
  {
    const [byInvitee, byInviter] = await Promise.all([
      service
        .from("workspace_invitations")
        .select("*")
        .eq("invitee_user_id", expectedUserId),
      service
        .from("workspace_invitations")
        .select("*")
        .eq("inviter_user_id", expectedUserId),
    ]);
    if (signal.aborted) throw new Error("aborted");
    if (byInvitee.error)
      throw new Error(
        `workspace_invitations (invitee) read failed: ${describeDbError(byInvitee.error, byInvitee.status, byInvitee.statusText)}`,
      );
    if (byInviter.error)
      throw new Error(
        `workspace_invitations (inviter) read failed: ${describeDbError(byInviter.error, byInviter.status, byInviter.statusText)}`,
      );
    const allRows = [...(byInvitee.data ?? []), ...(byInviter.data ?? [])] as Record<string, unknown>[];
    const seen = new Set<string>();
    const rows = allRows.filter((r) => {
      const id = r.id as string;
      if (seen.has(id)) return false;
      seen.add(id);
      return true;
    });
    for (const row of rows) {
      const inv = (row as { invitee_user_id?: unknown }).invitee_user_id;
      const inr = (row as { inviter_user_id?: unknown }).inviter_user_id;
      const ok = inv === expectedUserId || inr === expectedUserId;
      if (!ok) {
        const offending =
          typeof inv === "string" ? inv : typeof inr === "string" ? inr : null;
        const err = new CrossTenantViolation(
          "workspace_invitations",
          expectedUserId,
          offending,
        );
        mirrorCrossTenantViolation(offending, expectedUserId, "workspace_invitations", err);
        throw err;
      }
    }
    results.push({
      table: "workspace_invitations",
      spec: DSAR_TABLE_ALLOWLIST.workspace_invitations,
      rows,
    });
  }

  // -- workspace_member_removals (migration 062, #4230) -----------------
  // Art. 15: WORM ledger of removal events. ownerField =
  // removed_user_id; assertReadScope single-arm because the row's
  // identity-of-record is the removed user. The actor (removed_by_user_id)
  // sees their own outgoing removals when they file their own DSAR via
  // a separate sibling query — but the Art. 15 owner here is the
  // removed party. After Art. 17 anonymise both PII columns are NULL;
  // the row stays for the 36-mo retention window and falls out of
  // every owner-scoped SELECT (NULL never matches `.eq(<owner>, X)`).
  {
    const { data, error, status, statusText } = await service
      .from("workspace_member_removals")
      .select("*")
      .eq("removed_user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error)
      throw new Error(
        `workspace_member_removals read failed: ${describeDbError(error, status, statusText)}`,
      );
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "workspace_member_removals", {
      ownerField: "removed_user_id",
    });
    results.push({
      table: "workspace_member_removals",
      spec: DSAR_TABLE_ALLOWLIST.workspace_member_removals,
      rows,
    });
  }

  // -- workspace_member_actions (migration 063, #4231) ------------------
  // Art. 15: append-only audit log of membership mutations. The user
  // can be either the actor (owner who added/removed/role-changed
  // someone) or the target (the affected member). OR-semantics requires
  // two separate per-row WHERE chains; each chain carries its own .eq()
  // for the per-row-where lint (AC30). Results merged + deduped by id
  // before push so a row where both actor and target are the same user
  // (structurally impossible for v1 RPCs but defensive) is not double-
  // counted.
  {
    const { data: actorRows, error: actorErr, status: actorErrStatus, statusText: actorErrStatusText } = await service
      .from("workspace_member_actions")
      .select("*")
      .eq("actor_user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (actorErr)
      throw new Error(
        `workspace_member_actions (actor) read failed: ${describeDbError(actorErr, actorErrStatus, actorErrStatusText)}`,
      );
    const actorTyped = (actorRows ?? []) as Record<string, unknown>[];
    assertReadScope(actorTyped, expectedUserId, "workspace_member_actions", {
      ownerField: "actor_user_id",
    });

    const { data: targetRows, error: targetErr, status: targetErrStatus, statusText: targetErrStatusText } = await service
      .from("workspace_member_actions")
      .select("*")
      .eq("target_user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (targetErr)
      throw new Error(
        `workspace_member_actions (target) read failed: ${describeDbError(targetErr, targetErrStatus, targetErrStatusText)}`,
      );
    const targetTyped = (targetRows ?? []) as Record<string, unknown>[];
    assertReadScope(targetTyped, expectedUserId, "workspace_member_actions", {
      ownerField: "target_user_id",
    });

    const seen = new Set<string>();
    const merged: Record<string, unknown>[] = [];
    for (const row of [...actorTyped, ...targetTyped]) {
      const id = row.id;
      if (typeof id !== "string" || seen.has(id)) continue;
      seen.add(id);
      merged.push(row);
    }
    results.push({
      table: "workspace_member_actions",
      spec: DSAR_TABLE_ALLOWLIST.workspace_member_actions,
      rows: merged,
    });
  }

  // -- byok_delegations (migration 064, #4232) --------------------------
  // Art. 15+20: WORM ledger of BYOK funding delegations. A given user
  // can appear in any of five actor columns — grantor (funder), grantee
  // (beneficiary), created_by/revoked_by/cap_updated_by (administrative
  // actors). OR-semantics requires one per-row WHERE chain per column
  // (per-row-where lint AC30 — the lint parses literal .eq() calls so
  // the five reads are spelled out explicitly rather than iterated).
  // Rows merged + deduped by id so a single row in which the user
  // appears in multiple positions (e.g. grantor == created_by) is not
  // double-counted.
  {
    const seen = new Set<string>();
    const merged: Record<string, unknown>[] = [];
    const accumulate = (
      rows: Record<string, unknown>[],
      ownerField: string,
    ) => {
      assertReadScope(rows, expectedUserId, "byok_delegations", {
        ownerField,
      });
      for (const row of rows) {
        const id = row.id;
        if (typeof id !== "string" || seen.has(id)) continue;
        seen.add(id);
        merged.push(row);
      }
    };

    const { data: grantorRows, error: grantorErr, status: grantorErrStatus, statusText: grantorErrStatusText } = await service
      .from("byok_delegations")
      .select("*")
      .eq("grantor_user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (grantorErr)
      throw new Error(
        `byok_delegations (grantor) read failed: ${describeDbError(grantorErr, grantorErrStatus, grantorErrStatusText)}`,
      );
    accumulate(
      (grantorRows ?? []) as Record<string, unknown>[],
      "grantor_user_id",
    );

    const { data: granteeRows, error: granteeErr, status: granteeErrStatus, statusText: granteeErrStatusText } = await service
      .from("byok_delegations")
      .select("*")
      .eq("grantee_user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (granteeErr)
      throw new Error(
        `byok_delegations (grantee) read failed: ${describeDbError(granteeErr, granteeErrStatus, granteeErrStatusText)}`,
      );
    accumulate(
      (granteeRows ?? []) as Record<string, unknown>[],
      "grantee_user_id",
    );

    const { data: createdByRows, error: createdByErr, status: createdByErrStatus, statusText: createdByErrStatusText } = await service
      .from("byok_delegations")
      .select("*")
      .eq("created_by_user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (createdByErr)
      throw new Error(
        `byok_delegations (created_by) read failed: ${describeDbError(createdByErr, createdByErrStatus, createdByErrStatusText)}`,
      );
    accumulate(
      (createdByRows ?? []) as Record<string, unknown>[],
      "created_by_user_id",
    );

    const { data: revokedByRows, error: revokedByErr, status: revokedByErrStatus, statusText: revokedByErrStatusText } = await service
      .from("byok_delegations")
      .select("*")
      .eq("revoked_by_user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (revokedByErr)
      throw new Error(
        `byok_delegations (revoked_by) read failed: ${describeDbError(revokedByErr, revokedByErrStatus, revokedByErrStatusText)}`,
      );
    accumulate(
      (revokedByRows ?? []) as Record<string, unknown>[],
      "revoked_by_user_id",
    );

    const { data: capUpdatedByRows, error: capUpdatedByErr, status: capUpdatedByErrStatus, statusText: capUpdatedByErrStatusText } = await service
      .from("byok_delegations")
      .select("*")
      .eq("cap_updated_by_user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (capUpdatedByErr)
      throw new Error(
        `byok_delegations (cap_updated_by) read failed: ${describeDbError(capUpdatedByErr, capUpdatedByErrStatus, capUpdatedByErrStatusText)}`,
      );
    accumulate(
      (capUpdatedByRows ?? []) as Record<string, unknown>[],
      "cap_updated_by_user_id",
    );

    results.push({
      table: "byok_delegations",
      spec: DSAR_TABLE_ALLOWLIST.byok_delegations,
      rows: merged,
    });
  }

  // -- byok_delegation_acceptances (migration 074, #4232 PR-B) ------------
  if (DSAR_TABLE_ALLOWLIST.byok_delegation_acceptances) {
    const { data: acceptRows, error: acceptErr, status: acceptErrStatus, statusText: acceptErrStatusText } = await service
      .from("byok_delegation_acceptances")
      .select("*")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (acceptErr)
      throw new Error(
        `byok_delegation_acceptances read failed: ${describeDbError(acceptErr, acceptErrStatus, acceptErrStatusText)}`,
      );
    assertReadScope(
      (acceptRows ?? []) as Record<string, unknown>[],
      expectedUserId,
      "byok_delegation_acceptances",
    );
    results.push({
      table: "byok_delegation_acceptances",
      spec: DSAR_TABLE_ALLOWLIST.byok_delegation_acceptances,
      rows: (acceptRows ?? []) as Record<string, unknown>[],
    });
  }

  // -- byok_delegation_withdrawals (migration 084, #4625) ----------------
  if (DSAR_TABLE_ALLOWLIST.byok_delegation_withdrawals) {
    const { data: withdrawRows, error: withdrawErr, status: withdrawErrStatus, statusText: withdrawErrStatusText } = await service
      .from("byok_delegation_withdrawals")
      .select("*")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (withdrawErr)
      throw new Error(
        `byok_delegation_withdrawals read failed: ${describeDbError(withdrawErr, withdrawErrStatus, withdrawErrStatusText)}`,
      );
    assertReadScope(
      (withdrawRows ?? []) as Record<string, unknown>[],
      expectedUserId,
      "byok_delegation_withdrawals",
    );
    results.push({
      table: "byok_delegation_withdrawals",
      spec: DSAR_TABLE_ALLOWLIST.byok_delegation_withdrawals,
      rows: (withdrawRows ?? []) as Record<string, unknown>[],
    });
  }

  // -- credential_broker_b1_personnel (migration 202, #11637 PR-3c, PA-43)
  {
    const { data, error, status, statusText } = await service
      .from("credential_broker_b1_personnel")
      .select("user_id, added_at")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error)
      throw new Error(
        `credential_broker_b1_personnel read failed: ${describeDbError(error, status, statusText)}`,
      );
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "credential_broker_b1_personnel", {
      ownerField: "user_id",
    });
    results.push({
      table: "credential_broker_b1_personnel",
      spec: DSAR_TABLE_ALLOWLIST.credential_broker_b1_personnel,
      rows,
    });
  }

  // -- credential_broker_b11_notices (migration 202, #11637 PR-3c, PA-43)
  {
    const { data, error, status, statusText } = await service
      .from("credential_broker_b11_notices")
      .select("user_id, workspace_id, notice_version, recorded_at, member_left_at")
      .eq("user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error)
      throw new Error(
        `credential_broker_b11_notices read failed: ${describeDbError(error, status, statusText)}`,
      );
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "credential_broker_b11_notices", {
      ownerField: "user_id",
    });
    results.push({
      table: "credential_broker_b11_notices",
      spec: DSAR_TABLE_ALLOWLIST.credential_broker_b11_notices,
      rows,
    });
  }

  // -- api_key_versions (migration 207, #14404, CTO T44 — non-ciphertext metadata only)
  {
    const { data, error, status, statusText } = await service
      .from("api_key_versions")
      .select(API_KEY_VERSIONS_NON_CIPHERTEXT_COLUMNS)
      .eq("credential_owner_user_id", expectedUserId);
    if (signal.aborted) throw new Error("aborted");
    if (error)
      throw new Error(
        `api_key_versions read failed: ${describeDbError(error, status, statusText)}`,
      );
    const rows = (data ?? []) as Record<string, unknown>[];
    assertReadScope(rows, expectedUserId, "api_key_versions", {
      ownerField: "credential_owner_user_id",
    });
    results.push({
      table: "api_key_versions",
      spec: DSAR_TABLE_ALLOWLIST.api_key_versions,
      rows,
    });
  }

  return results;
}

// ---------------------------------------------------------------------------
// Storage attachments — list `chat-attachments/<userId>/...` recursively,
// download each blob via service-role, archive under `attachments/<path>`.
//
// Path-prefix guard per AC26 + the 2026-04-11 IDOR learning: every
// resolved storage path MUST start with `<userId>/` AND MUST NOT
// contain `..`. Either violation is FAIL-JOB-LOUD — silently skipping
// a `..`-bearing path treats security-validation regressions as
// data-quality concerns. assertReadScope's twin for the Storage path.
// ---------------------------------------------------------------------------

const STORAGE_LIST_PAGE_SIZE = 1000;

interface AttachmentBinary {
  /** storage path relative to bucket root (e.g. "<userId>/conv-1/foo.png"). */
  storagePath: string;
  /** archive path inside the ZIP (e.g. "attachments/conv-1/foo.png"). */
  archivePath: string;
  buffer: Buffer;
}

async function enumerateChatAttachments(
  expectedUserId: string,
  signal: AbortSignal,
): Promise<AttachmentBinary[]> {
  const service = createServiceClient();
  const bucket = service.storage.from("chat-attachments");
  const results: AttachmentBinary[] = [];

  // Two-level listing: <userId>/<convId>/<file>. The convId folders
  // are discovered by listing under the user's prefix.
  const { data: folders, error: listErr } = await bucket.list(expectedUserId, {
    limit: STORAGE_LIST_PAGE_SIZE,
  });
  if (signal.aborted) throw new Error("aborted");
  if (listErr) {
    throw new Error(`chat-attachments list failed: ${listErr.message}`);
  }
  if (!folders) return results;

  for (const folder of folders) {
    if (signal.aborted) throw new Error("aborted");
    // Storage list returns both files and folders mixed; folders have
    // metadata=null. A bare file directly under <userId>/ would be
    // unusual (the schema places attachments at <userId>/<convId>/) but
    // we handle both for robustness.
    const subPrefix = `${expectedUserId}/${folder.name}`;
    let isFile = (folder as { metadata?: unknown }).metadata !== null;
    if (!isFile) {
      const { data: inner, error: innerErr } = await bucket.list(subPrefix, {
        limit: STORAGE_LIST_PAGE_SIZE,
      });
      if (signal.aborted) throw new Error("aborted");
      if (innerErr) {
        throw new Error(
          `chat-attachments list ${subPrefix} failed: ${innerErr.message}`,
        );
      }
      for (const file of inner ?? []) {
        const storagePath = `${subPrefix}/${file.name}`;
        assertSafeStoragePath(storagePath, expectedUserId);
        const buf = await downloadAttachment(bucket, storagePath, signal);
        results.push({
          storagePath,
          archivePath: `attachments/${folder.name}/${file.name}`,
          buffer: buf,
        });
      }
    } else {
      const storagePath = subPrefix;
      assertSafeStoragePath(storagePath, expectedUserId);
      const buf = await downloadAttachment(bucket, storagePath, signal);
      results.push({
        storagePath,
        archivePath: `attachments/${folder.name}`,
        buffer: buf,
      });
    }
  }

  return results;
}

function assertSafeStoragePath(
  storagePath: string,
  expectedUserId: string,
): void {
  // Reject any path segment of `..` AND any path not anchored at
  // `<userId>/`. Service-role bypasses RLS so a path-prefix bug here
  // could surface another user's blob in the bundle — fail-job-loud
  // per AC26.
  const norm = posixPath.normalize(storagePath);
  if (
    !norm.startsWith(`${expectedUserId}/`) ||
    norm.includes("/../") ||
    norm.endsWith("/..") ||
    norm.startsWith("../")
  ) {
    const err = new CrossTenantViolation(
      "chat-attachments",
      expectedUserId,
      null,
    );
    mirrorCrossTenantViolation(null, expectedUserId, "chat-attachments", err);
    throw err;
  }
}

async function downloadAttachment(
  bucket: ReturnType<ReturnType<typeof createServiceClient>["storage"]["from"]>,
  storagePath: string,
  signal: AbortSignal,
): Promise<Buffer> {
  const { data, error } = await bucket.download(storagePath);
  if (signal.aborted) throw new Error("aborted");
  if (error) throw new Error(`download ${storagePath}: ${error.message}`);
  if (!data) throw new Error(`download ${storagePath}: null body`);
  const arr = new Uint8Array(await data.arrayBuffer());
  return Buffer.from(arr);
}

// ---------------------------------------------------------------------------
// Workspace files — walk `<workspacePath>/` with `O_NOFOLLOW` opens +
// `fstat` ino verify per AC17 + AC18. Per-file SHA-256 computed in the
// same fd-pass that streams bytes to the archiver (no re-open).
//
// Per AC26 per-file error policy:
//   - Symlink (ELOOP) on workspace file: skip-with-manifest-entry.
//   - fstat ino-mismatch (TOCTOU evidence): skip-with-manifest-entry.
//   - All other errors: propagate (worker fails the job).
// ---------------------------------------------------------------------------

interface WorkspaceFileResult {
  /** absolute path on disk. */
  absPath: string;
  /** archive path inside the ZIP, prefixed with workspace/. */
  archivePath: string;
  /** sha256 hex + byte count, populated for included files only. */
  sha256: string;
  bytes: number;
}

interface WorkspaceSkip {
  archivePath: string;
  // A `DsarWorkspaceSkipReason` (#13366): a named skip of the whole `workspace/` tree (the store is disabled here, the
  // shared local copy cannot be scoped, or nothing was ever saved); one entry, recorded by buildArchiveToDisk (never by
  // the walk).
  reason: "symlink_rejected" | "inode_mismatch" | DsarWorkspaceSkipReason;
}

interface WorkspaceWalkResult {
  included: WorkspaceFileResult[];
  skipped: WorkspaceSkip[];
}

const MAX_WORKSPACE_DEPTH = 16;
const MAX_WORKSPACE_FILES = 100_000; // bounded sweep — defense in depth

// #13366 (Guard 7): the walk takes one root of a source VERDICT (server/dsar-workspace-source.ts). A root that is
// missing or not a directory is no longer an empty result: it throws WorkspaceSourceUnavailableError, so the job fails
// instead of completing with no workspace files and no skip (the pre-#13366 silent omission).
async function enumerateWorkspaceFiles(
  root: DsarWorkspaceRoot,
  signal: AbortSignal,
  appendToArchive: (
    archivePath: string,
    buf: Buffer,
  ) => void,
): Promise<WorkspaceWalkResult> {
  const included: WorkspaceFileResult[] = [];
  const skipped: WorkspaceSkip[] = [];
  const workspacePath = root.dir;

  let resolvedRoot: string;
  let isDir = false;
  try {
    isDir = (await stat(workspacePath)).isDirectory();
  } catch {
    isDir = false;
  }
  if (!isDir) throw workspaceRootVanished();
  resolvedRoot = workspacePath;

  let fileCount = 0;
  const queue: { abs: string; rel: string; depth: number }[] = [
    { abs: resolvedRoot, rel: "", depth: 0 },
  ];

  while (queue.length > 0) {
    if (signal.aborted) throw new Error("aborted");
    const dir = queue.shift()!;
    if (dir.depth > MAX_WORKSPACE_DEPTH) continue;

    let entries;
    try {
      entries = await readdir(dir.abs, { withFileTypes: true });
    } catch {
      continue;
    }

    for (const e of entries) {
      if (fileCount >= MAX_WORKSPACE_FILES) break;
      const abs = join(dir.abs, e.name);
      const rel = dir.rel ? `${dir.rel}/${e.name}` : e.name;
      const archivePath = `${root.archivePrefix}${rel}`;

      if (e.isSymbolicLink()) {
        skipped.push({ archivePath, reason: "symlink_rejected" });
        continue;
      }
      if (e.isDirectory()) {
        queue.push({ abs, rel, depth: dir.depth + 1 });
        continue;
      }
      if (!e.isFile()) continue;

      let fd: number | null = null;
      try {
        fd = openSync(abs, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW);
        const openStat = fstatSync(fd);
        if (!openStat.isFile()) {
          skipped.push({ archivePath, reason: "inode_mismatch" });
          continue;
        }
        // Single fd-pass: read into a buffer + hash in one go per AC18.
        // For workspaces that may have large files, the buffer is the
        // archive's input — there is no re-open seam to TOCTOU through.
        const stream = createReadStream("", { fd, autoClose: false });
        const chunks: Buffer[] = [];
        const hash = createHash("sha256");
        await new Promise<void>((resolve, reject) => {
          stream.on("data", (c) => {
            const buf = Buffer.isBuffer(c) ? c : Buffer.from(c);
            chunks.push(buf);
            hash.update(buf);
          });
          stream.on("end", resolve);
          stream.on("error", reject);
        });
        const buf = Buffer.concat(chunks);
        // Post-read fstat: ino + size must match pre-read fstat.
        const reStat = fstatSync(fd);
        if (
          reStat.ino !== openStat.ino ||
          reStat.size !== openStat.size
        ) {
          skipped.push({ archivePath, reason: "inode_mismatch" });
          continue;
        }
        const sha256 = hash.digest("hex");
        appendToArchive(archivePath, buf);
        included.push({
          absPath: abs,
          archivePath,
          sha256,
          bytes: buf.length,
        });
        fileCount++;
      } catch (err) {
        // ELOOP from O_NOFOLLOW races (symlink swapped in after readdir).
        if ((err as NodeJS.ErrnoException).code === "ELOOP") {
          skipped.push({ archivePath, reason: "symlink_rejected" });
          continue;
        }
        // Any other I/O error propagates so the worker fails the job
        // rather than silently dropping data.
        throw err;
      } finally {
        if (fd !== null) {
          try {
            closeSync(fd);
          } catch {
            // Closing already-closed fd is safe to swallow.
          }
        }
      }
    }
  }

  return { included, skipped };
}

// ---------------------------------------------------------------------------
// Archive construction — disk-then-upload (ADR-028 §D4).
// ---------------------------------------------------------------------------

interface BuildArchiveResult {
  localPath: string;
  sha256: string;
  bytes: number;
  manifest: ManifestRoot;
}

async function removeLocalArchive(localPath: string): Promise<void> {
  await rm(localPath, { force: true }).catch(() => {
    reportSilentFallback(null, {
      feature: "dsar-export",
      op: "local-archive-cleanup",
      message: "Could not remove local DSAR archive",
    });
  });
}

/**
 * Exported (#4319 Phase 7 integration test). Not part of the public
 * worker API — callers should go through `runExport`.
 */
export async function buildArchiveToDisk(
  jobId: string,
  userId: string,
  tables: TableExportResult[],
  workspace: DsarWorkspaceInput,
  pseudonymSalt: Buffer,
  signal: AbortSignal,
): Promise<BuildArchiveResult> {
  const tmpRoot = join(tmpdir(), "dsar-exports");
  signal.throwIfAborted();
  await mkdir(tmpRoot, { recursive: true, mode: 0o700 });
  const localPath = join(tmpRoot, `${randomUUID()}.zip`);
  const archive = new ZipArchive({ zlib: { level: 6 } });
  const file = await open(localPath, "wx", 0o600);
  const out = file.createWriteStream();
  const archiveDone = pipeline(archive, out);
  // The stream can fail while the builder is fetching its next input.
  void archiveDone.catch(() => {});
  try {
    return await writeArchiveToDisk(
      archive, archiveDone, localPath, jobId, userId, tables, workspace, pseudonymSalt, signal,
    );
  } catch (err) {
    archive.abort();
    out.destroy();
    await archiveDone.catch(() => {});
    await removeLocalArchive(localPath);
    throw err;
  }
}

async function writeArchiveToDisk(
  archive: Archiver,
  archiveDone: Promise<void>,
  localPath: string,
  jobId: string,
  userId: string,
  tables: TableExportResult[],
  workspace: DsarWorkspaceInput,
  pseudonymSalt: Buffer,
  signal: AbortSignal,
): Promise<BuildArchiveResult> {
  const files: ManifestFileEntry[] = [];
  const excluded: ManifestFileEntry[] = [];

  // Per AC18: per-file SHA-256 computed at the same point the bytes
  // are handed to the archiver. For in-memory JSON tables this is a
  // single buffer hash before append — no re-open, no fd-cross.
  for (const t of tables) {
    signal.throwIfAborted();
    const json = dsarStringify({
      table: t.table,
      article: t.spec.article,
      row_count: t.rows.length,
      ...(t.fieldContext && { field_context: t.fieldContext }),
      rows: t.rows,
    });
    const buf = Buffer.from(json, "utf-8");
    const hash = sha256Hex(buf);
    const path = `tables/${t.table}.json`;
    archive.append(buf, { name: path });
    files.push({
      path,
      included: true,
      article: t.spec.article,
      source_table: t.table,
      row_count: t.rows.length,
      sha256: hash,
      bytes: buf.length,
    });
  }

  // Storage attachments (chat-attachments bucket). Path-prefix guard
  // fail-job-loud per AC26 is inside `enumerateChatAttachments`.
  const attachments = await enumerateChatAttachments(userId, signal);
  for (const a of attachments) {
    signal.throwIfAborted();
    archive.append(a.buffer, { name: a.archivePath });
    files.push({
      path: a.archivePath,
      included: true,
      article: "15+20",
      sha256: sha256Hex(a.buffer),
      bytes: a.buffer.length,
    });
  }

  // Co-uploader attachments (#4445 Art. 15 completeness). Manifest-only
  // metadata entries (bytes NOT included in ZIP). Same pseudonymSalt as
  // exportSqlTable so cross-table pseudonym consistency is maintained.
  const coUploaderEntries = await enumerateCoUploaderAttachments(
    userId,
    pseudonymSalt,
    signal,
  );
  for (const entry of coUploaderEntries) {
    files.push(entry);
  }

  // Workspace files, from the source verdict (#13366): the local working copy (`workspace/…`) or the materialized
  // store tips (`workspace/<worktree>/<branch>/…`). O_NOFOLLOW + fstat ino verify per AC17 + AC18. Per-file errors
  // land in `excluded_files[]` per AC26.
  for (const root of workspace.roots) {
    if (signal.aborted) {
      archive.abort();
      throw new Error("aborted");
    }
    const workspaceWalk = await enumerateWorkspaceFiles(
      root,
      signal,
      (archivePath, buf) => {
        archive.append(buf, { name: archivePath });
      },
    );
    for (const w of workspaceWalk.included) {
      files.push({
        path: w.archivePath,
        included: true,
        article: "15+20",
        sha256: w.sha256,
        bytes: w.bytes,
      });
    }
    for (const s of workspaceWalk.skipped) {
      excluded.push({
        path: s.archivePath,
        included: false,
        reason: s.reason,
      });
    }
  }
  const skipReason = workspaceSkipReason(workspace);
  if (skipReason !== null) {
    const skip: WorkspaceSkip = { archivePath: "workspace/", reason: skipReason };
    excluded.push({ path: skip.archivePath, included: false, reason: skip.reason });
  }

  // README.txt (#13366, CPO C2): plain wording of the workspace source; the manifest keeps the machine values.
  const readmeBuf = Buffer.from(renderDsarExportReadme(workspace), "utf-8");
  archive.append(readmeBuf, { name: "README.txt" });
  files.push({
    path: "README.txt",
    included: true,
    sha256: sha256Hex(readmeBuf),
    bytes: readmeBuf.length,
  });

  // Art. 15(4) redaction disclosure (#4319). Builds one entry per
  // table that had at least one redacted row; tables with count=0 are
  // omitted so the manifest stays empty in single-user-workspace
  // exports. Counts flow from exportSqlTable via the per-table
  // `redactionCount` channel on TableExportResult.
  const redactions: ManifestRoot["redactions"] = [];
  const messagesTable = tables.find((t) => t.table === "messages");
  if (messagesTable && (messagesTable.redactionCount ?? 0) > 0) {
    redactions.push({
      path: "tables/messages.json",
      reason: REDACTION_REASON,
      count: messagesTable.redactionCount!,
    });
  }
  const attachmentsTable = tables.find(
    (t) => t.table === "message_attachments",
  );
  if (attachmentsTable && (attachmentsTable.redactionCount ?? 0) > 0) {
    redactions.push({
      path: "tables/message_attachments.json",
      reason: REDACTION_REASON,
      count: attachmentsTable.redactionCount!,
    });
  }

  if (coUploaderEntries.length > 0) {
    redactions.push({
      path: "attachments/co-uploader/",
      reason: "art-15-co-uploader",
      count: coUploaderEntries.length,
    });
  }

  // Manifest LAST per spec FR4 step 8.
  const manifest: ManifestRoot = {
    schema_version: MANIFEST_SCHEMA_VERSION,
    generated_at: new Date().toISOString(),
    user_id: userId,
    job_id: jobId,
    serialization: {
      timestamp_format: "ISO 8601 with UTC offset (Z)",
      bytea_encoding: "base64",
      null_encoding: "JSON null",
      object_keys: "sorted alphabetically",
    },
    files,
    excluded_files: excluded,
    redactions,
    workspace_source: workspace.source,
    uncommitted_changes_not_included: workspace.source === "git_data_store",
    workspace_aliases: workspace.source === "git_data_store" ? workspace.aliases : [],
    workspace_source_reason: skipReason,
    co_member_worktrees_excluded:
      workspace.coMemberWorktreesExcluded === undefined ? 0 : workspace.coMemberWorktreesExcluded,
  };
  const manifestJson = dsarStringify(manifest);
  archive.append(Buffer.from(manifestJson, "utf-8"), {
    name: "manifest.json",
  });

  signal.throwIfAborted();
  await Promise.all([archive.finalize(), archiveDone]);

  const fileStat = await stat(localPath);
  if (fileStat.size > SIZE_CAP_BYTES) {
    // Distinct error class so runExport can map to a
    // `bundle_too_large` failure_reason (vs the generic
    // `archive_error` which tells the user to retry — retry won't
    // help against the cap). The user-facing copy points to the
    // legal@jikigai.com operator-fallback. User-impact-reviewer P1
    // on PR #3634.
    throw new BundleTooLargeError(
      `Bundle size ${fileStat.size} exceeds DSAR_EXPORT_SIZE_CAP_MB cap of ${SIZE_CAP_BYTES} bytes`,
    );
  }

  // SHA-256 of the entire bundle for `bundle_sha256` audit column.
  const bundleHash = createHash("sha256");
  await pipeline(
    createReadStream(localPath),
    async function* (src: AsyncIterable<Buffer>) {
      for await (const chunk of src) {
        bundleHash.update(chunk);
        yield chunk;
      }
    },
    new PassThrough(),
  );
  const bundleSha256 = bundleHash.digest("hex");

  // Art. 15(4) observability emission (#4319 Phase 6). Info-level →
  // pino-only (no Sentry over-paging at SENTRY_BREADCRUMB_MIN_LEVEL=warn).
  // Counts only; no raw user_id, content, salt, or row IDs in the
  // payload. Long-horizon WORM trail tracked at #4359.
  const messagesRedactCount = messagesTable?.redactionCount ?? 0;
  const attachmentsRedactCount = attachmentsTable?.redactionCount ?? 0;
  if (messagesRedactCount > 0 || attachmentsRedactCount > 0) {
    log.info(
      {
        feature: "dsar-export",
        op: "redact-foreign-author",
        userIdHash: hashUserId(userId),
        redactions: {
          messages: messagesRedactCount,
          message_attachments: attachmentsRedactCount,
        },
      },
      "redacted foreign-author content",
    );
  }

  return { localPath, sha256: bundleSha256, bytes: fileStat.size, manifest };
}

// ---------------------------------------------------------------------------
// Export README (#13366, CPO condition C2). Never an internal term (store, lease, host, web-2, worktree id): the
// manifest carries the machine-stable values; this text is what a person reads. A test sweeps every source.
// ---------------------------------------------------------------------------

/** The named skip of a verdict with no files; `none_store_disabled` without a reason is `store_disabled`. */
function workspaceSkipReason(workspace: DsarWorkspaceInput): DsarWorkspaceSkipReason | null {
  if (workspace.source === "none_store_disabled") return workspace.reason ?? "store_disabled";
  if (workspace.source === "none") return workspace.reason ?? null;
  return null;
}

export function renderDsarExportReadme(workspace: DsarWorkspaceInput): string {
  const lines = [
    "Your Soleur data export",
    "",
    "This archive holds a copy of the personal data Soleur keeps about you. manifest.json lists every file in it,",
    "with a checksum, and every file that was left out together with the reason.",
    "",
  ];
  switch (workspace.source) {
    case "local_working_copy":
      lines.push(
        "Workspace files: the workspace folder holds your workspace files as they were when this export",
        "was prepared, including changes not yet saved.",
      );
      break;
    case "git_data_store":
      lines.push(
        "Workspace files: the workspace folder holds your latest saved state of your workspace files;",
        "edits not yet saved are not included.",
      );
      if (workspace.roots.length === 0) {
        lines.push("No saved workspace files were found for your account.");
      }
      lines.push(
        "",
        "Folder layout: each saved copy of your workspace has its own folder inside the workspace folder, named by",
        "an identifier and then by branch name (a / in a branch name is written as %2F). When two copies are",
        "identical, the files appear once, and manifest.json lists the other folder name under workspace_aliases.",
      );
      break;
    case "none":
      if (workspace.reason === "no_saved_workspace") {
        lines.push(
          "Workspace files: your account has a workspace, but no saved copy of your workspace files was found,",
          "so this export contains none.",
        );
      } else {
        lines.push("Workspace files: no workspace files exist for your account.");
      }
      break;
    case "none_store_disabled":
      if (workspace.reason === "shared_with_members") {
        lines.push(
          "Workspace files: your workspace folder is shared with other members, and their files could not be",
          "separated from yours, so this export contains none. To ask for your workspace files, write to the",
          "address below.",
        );
      } else {
        lines.push("Workspace files: workspace files are not stored for this account, so this export contains none.");
      }
      break;
  }
  // user-impact P3: printed whenever the count is not 0. `null` means it could not be counted (the lease read failed);
  // absent (`undefined`) reads as 0. Not printed when the shared local copy was skipped whole (`shared_with_members`):
  // that paragraph already says the export holds no workspace files, and a "may not be included" hedge after it would
  // read as if the subject's own files were there.
  const coMembers = workspace.coMemberWorktreesExcluded;
  const sharedFolderSkipped = workspace.reason === "shared_with_members";
  if (!sharedFolderSkipped && coMembers === null) {
    lines.push("", "Files saved by other members of your workspace may not be included.");
  } else if (!sharedFolderSkipped && (coMembers ?? 0) > 0) {
    lines.push("", "Files saved by other members of your workspace are not included.");
  }
  lines.push("", "Questions: legal@jikigai.com", "");
  return lines.join("\n");
}

/**
 * Distinct failure_reason values so the failure email picks the right user-facing copy (user-impact-reviewer P1 on
 * PR #3634):
 *   - job_timeout                  -> the 30-min worker timeout fired
 *   - bundle_too_large             -> exceeded DSAR_EXPORT_SIZE_CAP_MB; retry will fail identically, the user must
 *                                     email legal@jikigai.com for the operator fallback
 *   - workspace_source_unavailable -> (#13366) the workspace files could not be read; no archive was built, so an
 *                                     incomplete export never looks complete; retry later
 *   - archive_error                -> generic; retry is the right next step
 */
export function dsarFailureReasonFor(
  err: unknown,
  aborted: boolean,
): Exclude<DsarExportFailureReason, typeof DSAR_ACCOUNT_DELETED_FAILURE_REASON> {
  if (aborted) return "job_timeout";
  if (err instanceof BundleTooLargeError) return "bundle_too_large";
  if (err instanceof WorkspaceSourceUnavailableError) return "workspace_source_unavailable";
  return "archive_error";
}

// ---------------------------------------------------------------------------
// Storage upload — raw fetch with duplex: 'half'. The Storage REST
// shape: POST /storage/v1/object/<bucket>/<path> with the service-role
// key as Authorization Bearer.
// ---------------------------------------------------------------------------

async function uploadToStorage(
  userId: string,
  jobId: string,
  localPath: string,
  signal: AbortSignal,
): Promise<void> {
  const fileStat = statSync(localPath);
  const url = `${serverUrl()}/storage/v1/object/${STORAGE_BUCKET}/${userId}/${jobId}.zip`;
  const body = Readable.toWeb(createReadStream(localPath));
  const res = await fetch(url, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${process.env.SUPABASE_SERVICE_ROLE_KEY ?? ""}`,
      "Content-Type": "application/zip",
      "Content-Length": String(fileStat.size),
      "x-upsert": "true",
    },
    body: body as unknown as BodyInit,
    // Required by Node 18+ undici when sending a streaming body.
    // @ts-expect-error — `duplex` is a Node-specific RequestInit option.
    duplex: "half",
    signal,
  });
  if (!res.ok) {
    throw new Error(
      `Storage upload failed: HTTP ${res.status} ${await res.text()}`,
    );
  }
}

// ---------------------------------------------------------------------------
// Request proof and admission. Postgres owns the receipt, rate limit and
// atomic snapshot. The caller supplies the authenticated web session.
// ---------------------------------------------------------------------------

export async function issueDsarExportProof(
  userId: string,
  sessionId: string,
  oauthAuthTime?: number,
): Promise<string | null> {
  if (!isUuid(userId) || !isUuid(sessionId)) return null;
  const oauthTime = oauthAuthTime === undefined ? null : new Date(oauthAuthTime * 1000);
  if (oauthTime && !Number.isFinite(oauthTime.getTime())) return null;
  const { data, error, status, statusText } = await createServiceClient().rpc("issue_dsar_export_proof", {
    p_user_id: userId,
    p_workspace_id: userId,
    p_session_id: sessionId,
    p_oauth_auth_time: oauthTime?.toISOString() ?? null,
  });
  if (error) throw new Error(`DSAR proof issuance failed: ${describeDbError(error, status, statusText)}`);
  if (data !== null && !isUuid(data)) throw new Error("DSAR proof response invalid");
  return data as string | null;
}

export async function enqueueExport(input: EnqueueExportInput): Promise<EnqueueExportResult> {
  const { userId, workspaceId, sessionId, reauthEventId, requesterIp, userAgent } = input;
  if (!isUuid(userId) || !isUuid(workspaceId) || !isUuid(sessionId) || !isUuid(reauthEventId)) {
    throw new ReauthEventInvalid("not_found");
  }
  const { data, error, status, statusText } = await createServiceClient().rpc("admit_dsar_export_request", {
    p_request_id: reauthEventId,
    p_user_id: userId,
    p_workspace_id: workspaceId,
    p_session_id: sessionId,
    p_requester_ip: isIP(requesterIp) ? requesterIp : null,
    p_user_agent: userAgent || null,
  });
  if (error) throw new Error(`DSAR admission failed: ${describeDbError(error, status, statusText)}`);
  if (!Array.isArray(data) || data.length !== 1) throw new Error("DSAR admission response invalid");
  const result = data[0];
  switch (result?.outcome) {
    case "admitted":
    case "replayed":
      if (isUuid(result.job_id) && typeof result.acknowledged_at === "string") {
        return { jobId: result.job_id, acknowledgedAt: result.acknowledged_at };
      }
      break;
    case "rate_limited":
      throw new DsarAdmissionRateLimited();
    case "not_found":
    case "expired":
    case "session_mismatch":
      throw new ReauthEventInvalid(result.outcome);
  }
  throw new Error("DSAR admission response invalid");
}

// ---------------------------------------------------------------------------
// runExport — orchestrate one job from claim to completed.
// ---------------------------------------------------------------------------

/**
 * Bound of the job-row reads/UPDATEs inside `runExport`, of its Storage removal and of its ready/failed emails
 * (performance P3). X5 runs one export per process, so a stalled PostgREST, Storage, GoTrue or Resend call would
 * otherwise hold the host's only export slot for undici's 300 s header timeout. Deliberately NOT the job's AbortSignal:
 * after the hard timeout that signal is already aborted, and the catch-path `failed` UPDATE would cancel itself and
 * leave the row `running`. The poller's claim RPC and the startup orphan reset carry no bound (see the poller).
 */
const JOB_ROW_CALL_TIMEOUT_MS = 15_000;
const rowCallSignal = (): AbortSignal => AbortSignal.timeout(JOB_ROW_CALL_TIMEOUT_MS);

/**
 * X6 claim token (code-quality P2). `claim_next_dsar_export_job` (mig 041) returns no `started_at`, and changing its
 * RETURNS TABLE needs a migration, so right after the claim the worker stamps `started_at` with a value only it holds
 * (the current millisecond plus 3 random microsecond digits, which timestamptz keeps exactly) and binds every later
 * re-check and conditional UPDATE to it. Another process's startup orphan reset nulls `started_at` and the next claim
 * sets a new one, so a re-claimed row never matches this worker's token: two workers can no longer both complete it.
 */
function newClaimToken(): string {
  return `${new Date().toISOString().slice(0, 23)}${String(randomInt(0, 1000)).padStart(3, "0")}Z`;
}

/** Only stamp a running legacy job. Snapshot claims are owned by the claim-ID RPC. */
async function stampClaim(service: ReturnType<typeof createServiceClient>, jobId: string): Promise<string | null> {
  const token = newClaimToken();
  const { data, error, status, statusText } = await service
    .from("dsar_export_jobs")
    .update({ started_at: token })
    .eq("id", jobId)
    .eq("notice_snapshot_required", false)
    .eq("status", "running")
    .select("id")
    .abortSignal(rowCallSignal());
  if (error) throw new Error(`job claim stamp failed: ${describeDbError(error, status, statusText)}`);
  return (data ?? []).length > 0 ? token : null;
}

/**
 * The job row under `claimToken` (null = no row, or the row is not under that claim). A read error throws. `columns`
 * adds `failure_reason` for the catch path's re-read (R5-5); every other re-read selects `status` alone.
 */
async function readClaimedJobRow(
  service: ReturnType<typeof createServiceClient>,
  jobId: string,
  claimToken: string,
  columns: "status" | "status, failure_reason",
): Promise<{ status: string; failureReason: string | null } | null> {
  const { data, error, status, statusText } = await service
    .from("dsar_export_jobs")
    .select(columns)
    .eq("id", jobId)
    .eq("started_at", claimToken)
    .abortSignal(rowCallSignal());
  if (error) throw new Error(`job status re-read failed: ${describeDbError(error, status, statusText)}`);
  const row = ((data ?? []) as { status?: unknown; failure_reason?: unknown }[])[0];
  if (typeof row?.status !== "string") return null;
  return { status: row.status, failureReason: typeof row.failure_reason === "string" ? row.failure_reason : null };
}

/** The job row's status under `claimToken` (null = no row, or the row is not under that claim). A read error throws. */
async function readJobStatus(
  service: ReturnType<typeof createServiceClient>,
  jobId: string,
  claimToken: string,
): Promise<string | null> {
  return (await readClaimedJobRow(service, jobId, claimToken, "status"))?.status ?? null;
}

/**
 * X6: whether the job row is still `running` under THIS worker's claim. Something else may have moved it while the
 * archive was built or uploaded: the Art. 17 cascade flips it to `failed` (account-delete.ts), and another process's
 * startup orphan reset puts it back to `pending`, after which another worker may claim it again (a new `started_at`).
 * A read error throws (the job then fails through the conditional `failed` UPDATE).
 */
async function jobStillRunning(
  service: ReturnType<typeof createServiceClient>,
  jobId: string,
  claimToken: string,
): Promise<boolean> {
  return (await readJobStatus(service, jobId, claimToken)) === "running";
}

/**
 * A timestamptz as a comparable key at microsecond precision: PostgREST answers `+00:00` and trims trailing fraction
 * zeros, while the claim token is written with `Z` and 6 digits, so the strings differ for the same instant. Null when
 * the value is not an ISO timestamp.
 */
function timestamptzKey(ts: unknown): string | null {
  if (typeof ts !== "string") return null;
  const m = /^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.(\d{1,6}))?(Z|[+-]\d\d(?::?\d\d)?)$/.exec(ts);
  if (!m) return null;
  const offset = /^[+-]\d\d$/.test(m[3]) ? `${m[3]}:00` : m[3];
  const epochMs = Date.parse(`${m[1]}${offset}`);
  return Number.isNaN(epochMs) ? null : `${epochMs}.${(m[2] ?? "").padEnd(6, "0")}`;
}

/**
 * Whether the bundle path `<user>/<job>.zip` may belong to another claim (code-quality P3): the row is `completed` (its
 * object is the one the user downloads), or `running` under ANOTHER worker's claim. Then this worker must not remove
 * the object (it is the same path). A `delivered` row's object was hard-deleted on download, and an `expired`, `failed`
 * or `pending` row (or no row) has none to deliver, so an object there is a stale upload no TTL sweep covers: removed.
 * A row `running` under this worker's own claim (its `failed` UPDATE errored) is this worker's path: removed. One read
 * of `status, started_at` (R4-9; the claim token lives in `started_at`), decided here. A read error, or a `started_at`
 * that does not parse, answers true (keep the object: removing another worker's completed bundle is worse than an
 * orphan).
 */
async function bundlePathHeldElsewhere(
  service: ReturnType<typeof createServiceClient>,
  jobId: string,
  claimToken: string,
): Promise<boolean> {
  try {
    const { data, error, status, statusText } = await service
      .from("dsar_export_jobs")
      .select("status, started_at")
      .eq("id", jobId)
      .abortSignal(rowCallSignal());
    if (error) throw new Error(`job status re-read failed: ${describeDbError(error, status, statusText)}`);
    const row = ((data ?? []) as { status?: unknown; started_at?: unknown }[])[0];
    if (row?.status === "completed") return true;
    if (row?.status !== "running") return false;
    const held = timestamptzKey(row.started_at);
    return held === null || held !== timestamptzKey(claimToken);
  } catch (err) {
    log.error({ jobId, err }, "DSAR abandoned bundle kept: the job row could not be read");
    return true;
  }
}

/**
 * Race a ready/failed email against JOB_ROW_CALL_TIMEOUT_MS (performance P3): each send does a GoTrue lookup and a
 * Resend call with no timeout of their own, inside the host's only export slot. The send is not cancelled; a late
 * result is dropped. A send failure never fails the job (the row already says what happened; /settings/privacy shows it).
 */
async function sendJobEmailBounded(jobId: string, kind: "ready" | "failed", send: () => Promise<boolean>): Promise<void> {
  let timer: NodeJS.Timeout | undefined;
  let didTimeout = false;
  try {
    const timedOut = new Promise<"timeout">((resolve) => {
      timer = setTimeout(() => {
        didTimeout = true;
        resolve("timeout");
      }, JOB_ROW_CALL_TIMEOUT_MS);
      timer.unref?.();
    });
    const sent = Promise.resolve()
      .then(send)
      .catch((err: unknown) => {
        // #8629: reportSilentFallback calls logger.error({ err }) before Sentry.captureException.
        // Passing an Error instance lets pino-mirror mark it captured first so @sentry/core drops
        // `op: "dsar-export-email-throw"`. Convert Error instances to a plain { name, message }
        // object so reportSilentFallback takes the captureMessage path while redactErrorForEmit
        // still scrubs any email substrings in message.
        const plainErr = err instanceof Error ? { name: err.name, message: err.message } : err;
        reportSilentFallback(plainErr, {
          feature: "dsar-export",
          op: "dsar-export-email-throw",
          message: `DSAR ${kind} email threw`,
          extra: { jobId, kind, afterTimeout: didTimeout },
        });
        return false;
      });
    if ((await Promise.race([sent, timedOut])) === "timeout") {
      warnSilentFallback(new Error(`DSAR ${kind} email timed out`), {
        feature: "dsar-export",
        op: "dsar-export-email-timeout",
        extra: { jobId, kind, timeoutMs: JOB_ROW_CALL_TIMEOUT_MS },
      });
    }
  } finally {
    clearTimeout(timer);
  }
}

/**
 * X6: remove an uploaded bundle whose job is no longer this worker's to complete (best effort, mirrored to the log).
 * `released` = this worker itself just moved the row out of `running` under its claim; otherwise the row is read first
 * and the object is kept when another claim may own the path. Storage `remove` takes no AbortSignal, so it races a
 * timer.
 */
async function removeUploadedBundle(
  service: ReturnType<typeof createServiceClient>,
  userId: string,
  jobId: string,
  claimToken: string,
  opts: { released?: boolean } = {},
): Promise<void> {
  if (!opts.released && (await bundlePathHeldElsewhere(service, jobId, claimToken))) {
    log.info({ jobId }, "DSAR uploaded bundle kept: the job row is held or completed by another claim");
    return;
  }
  let timer: NodeJS.Timeout | undefined;
  try {
    const timedOut = new Promise<{ error: Error }>((resolve) => {
      timer = setTimeout(() => resolve({ error: new Error("storage remove timed out") }), JOB_ROW_CALL_TIMEOUT_MS);
      timer.unref?.();
    });
    const { error } = await Promise.race([service.storage.from(STORAGE_BUCKET).remove([`${userId}/${jobId}.zip`]), timedOut]);
    if (error) log.error({ jobId, err: error }, "DSAR abandoned bundle removal failed");
  } catch (err) {
    log.error({ jobId, err }, "DSAR abandoned bundle removal threw");
  } finally {
    clearTimeout(timer);
  }
}

/** Exported for the #13366 failure-path test; production calls it from the poller below. */
export async function runExport(job: {
  id: string;
  user_id: string;
  owner_session_id: string;
}): Promise<void> {
  const service = createServiceClient();
  const expectedUserId = job.user_id;

  // This worker's claim on the row, stamped before anything else (simplicity P3: its own `try`, so `claimToken` is
  // non-null below). R3-4 (code-quality P2): a stamp that throws leaves this worker with no token, and a `failed`
  // UPDATE on `running` alone would be unfenced: a stamp that aborted on the client may have committed after another
  // process's orphan reset and another worker's claim, and that live export would be failed and its owner emailed.
  // Nothing is written and no email goes out; the row stays `running` until the next process start's orphan reset
  // re-queues it.
  let claimToken: string;
  try {
    const stamped = await stampClaim(service, job.id);
    if (stamped === null) {
      log.info({ jobId: job.id }, "DSAR job left running before its claim was stamped; nothing built");
      return;
    }
    claimToken = stamped;
  } catch (err) {
    log.error({ jobId: job.id, err }, "DSAR job claim stamp failed");
    reportSilentFallback(err, {
      feature: "dsar-export",
      op: "dsar-export-claim-stamp",
      message: "DSAR job claim stamp failed; row left to the startup orphan reset",
      extra: { jobId: job.id },
    });
    return;
  }

  const controller = new AbortController();
  const timeoutHandle = setTimeout(
    () => controller.abort(new Error("job_timeout")),
    JOB_HARD_TIMEOUT_MS,
  );
  let localPath: string | null = null;
  /** Set before the upload starts: an aborted upload may still have landed the object. */
  let uploadStarted = false;
  /** The signed-URL expiry the complete UPDATE wrote; set just before it is sent (R4-9: a late commit's ready email). */
  let completedExpiresAt: Date | null = null;

  try {
    const pseudonymSalt = randomBytes(32);
    const tables = await exportSqlTable(expectedUserId, pseudonymSalt, controller.signal);
    // #5005 — workspace-files enumeration root, resolved id-keyed from the
    // subject's workspace id (`<WORKSPACES_ROOT>/<expectedUserId>`), NOT from
    // the subject's legacy `users.workspace_path` column (stale/empty after the
    // ADR-044 relocation → silently truncated workspace files from the export).
    // DSAR is per-subject, so this is the SOLO/N2 path — see
    // `resolveDsarWorkspacePath` for the no-over-export rationale. The `users`
    // table is still emitted by `exportSqlTable` above; only the path *source*
    // moved.
    //
    // #13366: that local path is read only when this host holds every live lease of the workspace (or the store is
    // disabled here); otherwise the store tips are materialized into a 0700 temp dir that is removed as soon as the
    // archive is built (before the upload). A store that cannot be read throws WorkspaceSourceUnavailableError and no
    // archive is built.
    const archive = await withDsarWorkspaceSource(
      expectedUserId,
      controller.signal,
      { db: service as unknown as DsarSourceDb },
      (workspace) =>
        buildArchiveToDisk(
          job.id,
          expectedUserId,
          tables,
          workspace,
          pseudonymSalt,
          controller.signal,
        ),
    );
    localPath = archive.localPath;

    // X6: the job may have stopped being this worker's while the archive was built (account deletion, or another
    // process's orphan reset and a new claim). Then nothing is uploaded and nothing is written over the row.
    if (!(await jobStillRunning(service, job.id, claimToken))) {
      log.info({ jobId: job.id }, "DSAR job no longer running under this claim before upload; abandoned without upload");
      return;
    }

    uploadStarted = true;
    await uploadToStorage(expectedUserId, job.id, archive.localPath, controller.signal);

    if (!(await jobStillRunning(service, job.id, claimToken))) {
      // Removed only when no other claim holds the row: the object path is the same for every claim of this job.
      await removeUploadedBundle(service, expectedUserId, job.id, claimToken);
      log.info({ jobId: job.id }, "DSAR job no longer running under this claim after upload; not completed");
      return;
    }

    // AC19 — signed-URL TTL relaxation (1h -> 7d) standing reminder:
    // the compensating defences are
    //   (1) session_id binding — owner_session_id checked at download
    //   (2) IP bind — /24 (IPv4) or /48 (IPv6) checked at download
    //   (3) single-use — atomic UPDATE status='delivered' on download
    //   (4) hard-delete on download OR TTL — Storage object deleted
    //       on first successful download AND by TR14 sweep at 7d
    // The new ceiling is 7d hard expiry plus Storage object lifetime
    // bounded by whichever of (4) fires first. Do NOT drop any one
    // defence without explicitly naming the new ceiling that
    // replaces it.
    const expiresAt = new Date(Date.now() + SIGNED_URL_TTL_MS);
    completedExpiresAt = expiresAt;

    const {
      data: completedRows,
      error: updateErr,
      status: updateErrStatus,
      statusText: updateErrStatusText,
    } = await service
      .from("dsar_export_jobs")
      .update({
        status: "completed",
        completed_at: new Date().toISOString(),
        signed_url_expires_at: expiresAt.toISOString(),
        bundle_sha256: archive.sha256,
        bundle_size_bytes: archive.bytes,
      })
      .eq("id", job.id)
      .eq("status", "running")
      .eq("started_at", claimToken)
      .select("id")
      .abortSignal(rowCallSignal());
    if (updateErr) {
      const completeFailure = new Error(
        `job complete update failed: ${describeDbError(updateErr, updateErrStatus, updateErrStatusText)}`,
      );
      // performance P3: the 15 s client abort can fire after PostgREST committed the UPDATE. Re-read under this claim:
      // a row this worker completed gets its ready email; anything else (or a re-read error) fails through the catch.
      const after = await readJobStatus(service, job.id, claimToken).catch((err: unknown) => {
        log.error({ jobId: job.id, err }, "DSAR job status re-read after a failed complete update failed");
        return null;
      });
      if (after !== "completed") throw completeFailure;
      log.warn({ jobId: job.id, err: completeFailure.message }, "DSAR complete update errored after it committed; row is completed");
    } else if ((completedRows ?? []).length === 0) {
      // The row left `running` under this claim between the re-read and this UPDATE: the bundle is not ours to deliver.
      await removeUploadedBundle(service, expectedUserId, job.id, claimToken);
      log.info({ jobId: job.id }, "DSAR job left running before complete; uploaded bundle removed");
      return;
    }

    // A send failure does not roll back the completed job. The user sees the new job in /settings/privacy even if the
    // email never arrives. Bounded so a stalled send cannot hold the export slot.
    await sendJobEmailBounded(job.id, "ready", () => sendDsarExportReadyEmail(expectedUserId, job.id, expiresAt));

    log.info({ jobId: job.id, bytes: archive.bytes }, "DSAR job completed");
  } catch (err) {
    // See dsarFailureReasonFor for the reason taxonomy and the email each one selects.
    const reason = dsarFailureReasonFor(err, controller.signal.aborted);
    log.error({ jobId: job.id, err, reason }, "DSAR job failed");
    // X6: conditional on `running` under this worker's claim, so a row the Art. 17 cascade already failed (or another
    // process re-queued, or another worker re-claimed) is not overwritten, and its owner gets no failure email for a job
    // that is no longer this worker's. Bounded by its own timeout, never by `controller.signal` (already aborted after
    // the hard timeout).
    const {
      data: failedRows,
      error: failErr,
      status: failErrStatus,
      statusText: failErrStatusText,
    } = await service
      .from("dsar_export_jobs")
      .update({
        status: "failed",
        failure_reason: reason,
        completed_at: new Date().toISOString(),
      })
      .eq("id", job.id)
      .eq("status", "running")
      .eq("started_at", claimToken)
      .select("id")
      .abortSignal(rowCallSignal());
    const failedOwnRow = !failErr && (failedRows ?? []).length > 0;
    // R4-9 (performance P3): when this UPDATE errored or matched no row, the complete UPDATE may still have committed
    // (PostgREST does not cancel a statement when the client's 15 s abort fires, so it can land after the re-read that
    // sent this worker here). Re-read under this claim (bounded) and act on what the row says.
    /** The row's status under this claim; null = not under this claim (or gone); "unknown" = the re-read errored. */
    let after: string | null = failedOwnRow ? "failed" : null;
    /** The re-read row's `failure_reason` (R5-5): who wrote `failed` when this worker's UPDATE errored. */
    let afterReason: string | null = null;
    if (!failedOwnRow) {
      const row = await readClaimedJobRow(service, job.id, claimToken, "status, failure_reason").catch(
        (readErr: unknown) => {
          log.error({ jobId: job.id, err: readErr }, "DSAR job status re-read after the failed update failed");
          return "unknown" as const;
        },
      );
      after = row === "unknown" ? row : (row?.status ?? null);
      afterReason = row === "unknown" ? null : (row?.failureReason ?? null);
    }
    if (after === "completed" && completedExpiresAt !== null) {
      // Only this worker writes `completed` under its claim: the export is done and its bundle is the one delivered.
      const expiresAt = completedExpiresAt;
      log.warn({ jobId: job.id, reason }, "DSAR complete update committed late; row is completed, ready email sent");
      // R5-13: nothing after the ready email can throw (sendJobEmailBounded catches and bounds the send).
      await sendJobEmailBounded(job.id, "ready", () => sendDsarExportReadyEmail(expectedUserId, job.id, expiresAt));
      return;
    }
    if (failErr && after === "failed" && afterReason === DSAR_ACCOUNT_DELETED_FAILURE_REASON) {
      // R5-5: the Art. 17 cascade (account-delete.ts step 1.5) failed the row, not this worker: the account is being
      // deleted, so no failure email goes to a mailbox that is about to be tombstoned.
      log.info({ jobId: job.id, reason }, "DSAR job failed by account deletion during export; no failure email");
    } else if (failedOwnRow || (failErr && after === "failed")) {
      await sendJobEmailBounded(job.id, "failed", () => sendDsarExportFailedEmail(expectedUserId, job.id, reason));
    } else if (failErr) {
      // Still `running` under this claim (the failed UPDATE did not land) or unreadable: what the user should be told
      // is unknown, so neither email goes out. The row is left to the startup orphan reset; Sentry carries the job.
      const failDetail = describeDbError(failErr, failErrStatus, failErrStatusText);
      reportSilentFallback(new Error(`DSAR failed update errored: ${failDetail}`), {
        feature: "dsar-export",
        op: "dsar-export-failed-update-unknown",
        message: "DSAR failed update errored and the row state is unknown; no email sent",
        extra: { jobId: job.id, reason, rowStatus: after },
      });
    } else {
      log.info({ jobId: job.id, reason }, "DSAR job failed after it left running; no row written, no email");
    }
    // code-quality P3: an upload that started is removed when the job did not complete (e.g. the post-upload re-check
    // threw). When the row is `failed` or `running` under this claim the path is ours; otherwise the row is read first.
    if (uploadStarted) {
      const released = after === "failed" || after === "running";
      await removeUploadedBundle(service, expectedUserId, job.id, claimToken, { released });
    }
  } finally {
    clearTimeout(timeoutHandle);
    if (localPath) {
      await removeLocalArchive(localPath);
    }
  }
}

// ---------------------------------------------------------------------------
// Poller — mirrors agent-runner.ts:698-714 pattern.
//
// On-startup orphan reset per S3: a legacy job in `running` status from a
// previous Node lifetime is reset to `pending` so the next tick claims
// it. Replaces TR12's pg_cron stuck-job sweep.
// ---------------------------------------------------------------------------

/** Takes a claim to the archive authority only after its scoped snapshot is available. */
export function startDsarNoticeExportWorker(
  processClaim: (
    scope: Readonly<DsarNoticeWorkerClaim>,
    projection: TableExportResult,
    signal: AbortSignal,
  ) => Promise<void>,
): { stop: () => Promise<void> } {
  return startDsarExportPoller(
    POLLER_INTERVAL_MS,
    async () => {
      const claimId = randomUUID();
      const signal = AbortSignal.timeout(JOB_HARD_TIMEOUT_MS);
      const { data, error } = await createServiceClient()
        .rpc("claim_next_dsar_export_job", { p_claim_id: claimId })
        .abortSignal(signal);
      if (error) throw new Error("DSAR snapshot claim failed");
      if (!Array.isArray(data) || data.length > 1) {
        throw new Error("DSAR snapshot claim response invalid");
      }
      if (data.length === 0) return;
      const row: unknown = data[0];
      if (!isPlainObject(row) || !isUuid(row.id) || !isUuid(row.user_id) || !isUuid(row.owner_session_id)) {
        throw new Error("DSAR snapshot claim row invalid");
      }
      const scope = {
        jobId: row.id,
        userId: row.user_id,
        // Account export proof and admission use the subject's personal workspace.
        workspaceId: row.user_id,
        claimId,
        ownerSessionId: row.owner_session_id,
      };
      const projection = await readDsarNoticeSnapshot(scope, signal);
      signal.throwIfAborted();
      await processClaim(scope, projection, signal);
    },
    () => reportSilentFallback(null, {
      feature: "dsar-export",
      op: "notice-worker-tick",
      message: "DSAR notice export worker tick failed",
    }),
  );
}

let activeReaper: symbol | undefined;

export async function startDsarExportReaper(): Promise<{ stop: () => Promise<void> }> {
  if (activeReaper) {
    throw new Error("dsar reaper already started");
  }
  const reaper = Symbol();
  activeReaper = reaper;

  // On-startup orphan reset per S3.
  try {
    const service = createServiceClient();
    const {
      error: resetErr,
      status: resetErrStatus,
      statusText: resetErrStatusText,
    } = await service
      .from("dsar_export_jobs")
      .update({ status: "pending", started_at: null })
      .eq("status", "running")
      .eq("notice_snapshot_required", false);
    if (resetErr) {
      log.error(
        { err: describeDbError(resetErr, resetErrStatus, resetErrStatusText) },
        "DSAR orphan reset failed at startup",
      );
    }
  } catch (err) {
    log.error({ err }, "DSAR orphan reset threw at startup");
  }

  // The shared poller skips ticks while a claim is in flight and drains it on stop.
  const poller = startDsarExportPoller(
    POLLER_INTERVAL_MS,
    async () => {
      const service = createServiceClient();
      // Unbounded on purpose (performance seat): a client abort cannot undo a claim that committed, and that row would
      // stay `running` with no worker until the next process start's orphan reset.
      const { data, error, status, statusText } = await service.rpc(
        "claim_next_dsar_export_job",
      );
      if (error) {
        log.error(
          { err: describeDbError(error, status, statusText) },
          "claim_next_dsar_export_job error",
        );
        throw new Error("DSAR legacy claim failed");
      }
      const rows = (data ?? []) as Array<{
        id: string;
        user_id: string;
        owner_session_id: string;
      }>;
      if (rows.length === 0) return;
      await runExport(rows[0]);
    },
    () => reportSilentFallback(null, {
      feature: "dsar-export",
      op: "legacy-worker-tick",
      message: "DSAR legacy worker tick failed",
    }),
  );
  return {
    async stop() {
      await poller.stop();
      if (activeReaper === reaper) activeReaper = undefined;
    },
  };
}

// ---------------------------------------------------------------------------
// Test-only escape hatch — reset the poller-started latch.
// ---------------------------------------------------------------------------

export function __resetDsarReaperForTests(): void {
  activeReaper = undefined;
}
