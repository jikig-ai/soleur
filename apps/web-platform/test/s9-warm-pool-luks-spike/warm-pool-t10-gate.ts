/**
 * Stage 0 Spike S9 (#9864, Epic #9842, ADR-355 Threat T10) — Cryptographic
 * Threat `T10` Attach Chokepoint, Irreversible Single-Use Slot State Machine
 * (`PARKED -> CLAIMING -> BOUND -> REAPED`), `#4767` ABA `snapshotEpoch` Guard,
 * `#9767` Bind-Source & Ancestor Confinement, & Host-Side `git-data` Authz / CAS Fence.
 *
 * Strictly quarantined under `apps/web-platform/test/s9-warm-pool-luks-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { z } from "zod/v4";
import {
  assertBlockBackedFilesystem,
  NonBlockBackedStorageError,
  type StatfsTypeReader,
} from "./runsc-pin";

export const ATTACH_CLAIM_DOMAIN_PREFIX = Buffer.from("soleur-s9-attach-claim-v1\0", "utf8");
export const MAX_ATTACH_CLAIM_BYTES = 65_536;
export const MAX_ATTACH_CLAIM_TTL_MS = 30_000;
export const MAX_ATTACH_CLAIM_CLOCK_SKEW_MS = 5_000;
export const DEFAULT_JTI_REPLAY_CACHE_CAP = 10_000;

/**
 * Strict tenant / workspace identifier: alphanumeric start, `[a-zA-Z0-9._-]`,
 * rejects `".."` anywhere and rejects trailing `"."`.
 */
export const STRICT_IDENTIFIER_RE = /^(?!.*\.\.)[a-zA-Z0-9](?:[a-zA-Z0-9._-]{0,62}[a-zA-Z0-9_-])?$/;
const STRICT_JTI_RE = /^[a-zA-Z0-9._-]{4,128}$/;
const STRICT_BASE64_RE = /^[A-Za-z0-9+/]+={0,2}$/;

export function isValidStrictIdentifier(value: string): boolean {
  return STRICT_IDENTIFIER_RE.test(value);
}

export const ATTACH_CLAIM_PAYLOAD_SCHEMA = z.strictObject({
  protocolVersion: z.literal(1),
  jti: z.string().regex(STRICT_JTI_RE),
  sessionId: z.string().regex(STRICT_JTI_RE),
  slotId: z.string().regex(STRICT_JTI_RE).optional(),
  supervisorBootId: z.string().regex(STRICT_JTI_RE),
  tenantId: z.string().regex(STRICT_IDENTIFIER_RE),
  workspaceId: z.string().regex(STRICT_IDENTIFIER_RE),
  canonicalWorkspacePath: z.string().min(2).max(4096),
  callerUid: z.number().int().nonnegative(),
  issuedAtMs: z.number().int().nonnegative(),
  expiresAtMs: z.number().int().nonnegative(),
});

export type AttachClaimPayload = z.infer<typeof ATTACH_CLAIM_PAYLOAD_SCHEMA>;

export const ATTACH_CLAIM_ENVELOPE_SCHEMA = z.strictObject({
  payloadJson: z.string().min(2).max(MAX_ATTACH_CLAIM_BYTES),
  signatureBase64: z.string().min(80).max(128),
});

export type AttachClaimEnvelope = z.infer<typeof ATTACH_CLAIM_ENVELOPE_SCHEMA>;

export type AttachRejectionCode =
  | "claim_oversized"
  | "claim_malformed_envelope"
  | "claim_invalid_key_type"
  | "claim_invalid_signature_encoding"
  | "claim_invalid_signature"
  | "claim_malformed_payload"
  | "claim_ttl_exceeded"
  | "claim_expired"
  | "claim_postdated"
  | "claim_pre_restart"
  | "claim_boot_id_mismatch"
  | "caller_uid_mismatch"
  | "claim_replayed"
  | "replay_cache_saturated"
  | "claim_secret_in_argv_or_env"
  | "workspace_snapshot_diverged"
  | "invalid_identifier"
  | "unsafe_ancestor_dir"
  | "mount_indirection_symlink"
  | "workspace_root_mismatch"
  | "non_block_backed_storage"
  | "slot_not_found"
  | "slot_id_mismatch"
  | "slot_already_claimed"
  | "slot_recycle_forbidden"
  | "git_data_non_member"
  | "git_data_membership_indeterminate"
  | "stale_lease_gen";

export function generateAttachClaimKeyPair(): {
  readonly privateKey: crypto.KeyObject;
  readonly publicKey: crypto.KeyObject;
} {
  return crypto.generateKeyPairSync("ed25519");
}

function buildDomainSeparatedSigningInput(payloadJson: string): Buffer {
  return Buffer.concat([ATTACH_CLAIM_DOMAIN_PREFIX, Buffer.from(payloadJson, "utf8")]);
}

export function signAttachClaim(
  payload: AttachClaimPayload,
  privateKey: crypto.KeyObject,
): AttachClaimEnvelope {
  if (privateKey.asymmetricKeyType !== "ed25519") {
    throw new Error(
      `signAttachClaim requires an ed25519 private key (got ${privateKey.asymmetricKeyType ?? "none"})`,
    );
  }
  const parsed = ATTACH_CLAIM_PAYLOAD_SCHEMA.parse(payload);
  const payloadJson = JSON.stringify(parsed);
  if (Buffer.byteLength(payloadJson, "utf8") > MAX_ATTACH_CLAIM_BYTES) {
    throw new Error(`Attach claim payload exceeds ${MAX_ATTACH_CLAIM_BYTES} bytes`);
  }
  const sig = crypto.sign(null, buildDomainSeparatedSigningInput(payloadJson), privateKey);
  return {
    payloadJson,
    signatureBase64: sig.toString("base64"),
  };
}

/**
 * Bounded, fail-closed single-use `jti` replay cache with monotonic high-water
 * `maxSeenNowMs` so backward wall-clock/NTP steps can never reopen pruned `jti` windows.
 */
export class JtiReplayCache {
  private readonly entries = new Map<string, number>();
  private maxSeenNowMs = 0;
  readonly maxEntries: number;

  constructor(maxEntries: number = DEFAULT_JTI_REPLAY_CACHE_CAP) {
    if (!Number.isInteger(maxEntries) || maxEntries <= 0) {
      throw new Error(`JtiReplayCache maxEntries must be a positive integer (got ${maxEntries})`);
    }
    this.maxEntries = maxEntries;
  }

  get size(): number {
    return this.entries.size;
  }

  get highWaterNowMs(): number {
    return this.maxSeenNowMs;
  }

  pruneExpired(nowMs: number): void {
    if (!Number.isFinite(nowMs)) return;
    if (nowMs > this.maxSeenNowMs) {
      this.maxSeenNowMs = nowMs;
    }
    for (const [jti, exp] of this.entries) {
      if (exp < this.maxSeenNowMs) {
        this.entries.delete(jti);
      }
    }
  }

  tryConsume(
    jti: string,
    expiresAtMs: number,
    nowMs: number,
  ):
    | { readonly ok: true }
    | {
        readonly ok: false;
        readonly code: "claim_replayed" | "replay_cache_saturated" | "claim_expired";
      } {
    if (!Number.isFinite(expiresAtMs) || !Number.isFinite(nowMs)) {
      return { ok: false, code: "claim_expired" };
    }
    this.pruneExpired(nowMs);
    if (expiresAtMs < this.maxSeenNowMs) {
      return { ok: false, code: "claim_expired" };
    }
    if (this.entries.has(jti)) {
      return { ok: false, code: "claim_replayed" };
    }
    if (this.entries.size >= this.maxEntries) {
      return { ok: false, code: "replay_cache_saturated" };
    }
    this.entries.set(jti, expiresAtMs);
    return { ok: true };
  }
}

function decodeStrictEd25519Signature(signatureBase64: string): Buffer | null {
  if (!STRICT_BASE64_RE.test(signatureBase64) || signatureBase64.length % 4 !== 0) {
    return null;
  }
  const decoded = Buffer.from(signatureBase64, "base64");
  if (decoded.length !== 64) {
    return null;
  }
  if (decoded.toString("base64") !== signatureBase64) {
    return null;
  }
  return decoded;
}

export interface VerifyAttachClaimOptions {
  readonly envelope: unknown;
  readonly publicKey: crypto.KeyObject;
  readonly expectedCallerUid: number;
  readonly expectedBootId: string;
  readonly supervisorStartedAtMs: number;
  readonly replayCache: JtiReplayCache;
  readonly nowMs?: () => number;
}

export type VerifyAttachClaimResult =
  | { readonly ok: true; readonly claim: AttachClaimPayload; readonly rawEnvelope: AttachClaimEnvelope }
  | { readonly ok: false; readonly code: AttachRejectionCode; readonly reason: string };

/**
 * Verifies a domain-separated raw-byte Ed25519 attach claim BEFORE `JSON.parse`,
 * enforces temporal/boot/UID bounds, and consumes `jti` synchronously before returning.
 */
export function verifyAndConsumeAttachClaim(
  opts: VerifyAttachClaimOptions,
): VerifyAttachClaimResult {
  if (opts.publicKey.asymmetricKeyType !== "ed25519") {
    return {
      ok: false,
      code: "claim_invalid_key_type",
      reason: `Expected ed25519 verify key (got ${opts.publicKey.asymmetricKeyType ?? "none"})`,
    };
  }
  if (
    opts.envelope !== null &&
    typeof opts.envelope === "object" &&
    "payloadJson" in opts.envelope &&
    typeof (opts.envelope as { payloadJson: unknown }).payloadJson === "string" &&
    Buffer.byteLength((opts.envelope as { payloadJson: string }).payloadJson, "utf8") >
      MAX_ATTACH_CLAIM_BYTES
  ) {
    return {
      ok: false,
      code: "claim_oversized",
      reason: `Attach claim payload exceeds ${MAX_ATTACH_CLAIM_BYTES} bytes`,
    };
  }

  const envParsed = ATTACH_CLAIM_ENVELOPE_SCHEMA.safeParse(opts.envelope);
  if (!envParsed.success) {
    return {
      ok: false,
      code: "claim_malformed_envelope",
      reason: "Attach claim envelope failed strict schema validation",
    };
  }
  const { payloadJson, signatureBase64 } = envParsed.data;
  if (Buffer.byteLength(payloadJson, "utf8") > MAX_ATTACH_CLAIM_BYTES) {
    return {
      ok: false,
      code: "claim_oversized",
      reason: `Attach claim payload exceeds ${MAX_ATTACH_CLAIM_BYTES} bytes`,
    };
  }

  const sigBuf = decodeStrictEd25519Signature(signatureBase64);
  if (sigBuf === null) {
    return {
      ok: false,
      code: "claim_invalid_signature_encoding",
      reason: "Attach claim signature is not canonical 64-byte base64",
    };
  }

  const verified = crypto.verify(
    null,
    buildDomainSeparatedSigningInput(payloadJson),
    opts.publicKey,
    sigBuf,
  );
  if (!verified) {
    return {
      ok: false,
      code: "claim_invalid_signature",
      reason: "Ed25519 signature verification failed on raw domain-separated bytes",
    };
  }

  let parsedRaw: unknown;
  try {
    parsedRaw = JSON.parse(payloadJson);
  } catch {
    return {
      ok: false,
      code: "claim_malformed_payload",
      reason: "Signed attach claim payload is not valid JSON",
    };
  }

  const payloadParsed = ATTACH_CLAIM_PAYLOAD_SCHEMA.safeParse(parsedRaw);
  if (!payloadParsed.success) {
    return {
      ok: false,
      code: "claim_malformed_payload",
      reason: "Signed attach claim payload failed strict schema validation",
    };
  }
  const claim = payloadParsed.data;

  const now = (opts.nowMs ?? Date.now)();
  if (claim.issuedAtMs > now + MAX_ATTACH_CLAIM_CLOCK_SKEW_MS) {
    return {
      ok: false,
      code: "claim_postdated",
      reason: "Attach claim issuedAtMs exceeds allowed future clock skew",
    };
  }
  const ttlMs = claim.expiresAtMs - claim.issuedAtMs;
  if (ttlMs <= 0 || ttlMs > MAX_ATTACH_CLAIM_TTL_MS) {
    return {
      ok: false,
      code: "claim_ttl_exceeded",
      reason: `Attach claim TTL (${ttlMs} ms) out of (0, ${MAX_ATTACH_CLAIM_TTL_MS}] ms`,
    };
  }
  if (claim.expiresAtMs < now) {
    return {
      ok: false,
      code: "claim_expired",
      reason: "Attach claim has expired",
    };
  }
  if (claim.issuedAtMs < opts.supervisorStartedAtMs) {
    return {
      ok: false,
      code: "claim_pre_restart",
      reason: "Attach claim predates supervisor start timestamp",
    };
  }
  if (claim.supervisorBootId !== opts.expectedBootId) {
    return {
      ok: false,
      code: "claim_boot_id_mismatch",
      reason: "Attach claim supervisorBootId does not match live supervisor instance",
    };
  }
  if (claim.callerUid !== opts.expectedCallerUid) {
    return {
      ok: false,
      code: "caller_uid_mismatch",
      reason: "Attach claim callerUid does not match authenticated peer UID",
    };
  }

  const replayRes = opts.replayCache.tryConsume(claim.jti, claim.expiresAtMs, now);
  if (!replayRes.ok) {
    return {
      ok: false,
      code: replayRes.code,
      reason: `Replay cache rejected jti: ${replayRes.code}`,
    };
  }

  return { ok: true, claim, rawEnvelope: envParsed.data };
}

/**
 * Threat T2 guard: confirms signed claim signatures, raw claim envelopes, or `jti`
 * secrets never leak into container `argv` or `env`.
 */
export function verifyNoClaimSecretInArgvOrEnv(
  envelope: AttachClaimEnvelope,
  jti: string,
  argv: readonly string[],
  env: readonly string[],
): { readonly ok: true } | { readonly ok: false; readonly code: "claim_secret_in_argv_or_env"; readonly reason: string } {
  const needles = [envelope.signatureBase64, envelope.payloadJson, jti].filter(
    (s) => s.length > 0,
  );
  for (const token of argv) {
    for (const needle of needles) {
      if (token.includes(needle)) {
        return {
          ok: false,
          code: "claim_secret_in_argv_or_env",
          reason: "Attach claim material leaked into container argv",
        };
      }
    }
  }
  for (const entry of env) {
    for (const needle of needles) {
      if (entry.includes(needle)) {
        return {
          ok: false,
          code: "claim_secret_in_argv_or_env",
          reason: "Attach claim material leaked into container env",
        };
      }
    }
  }
  return { ok: true };
}

/** Single pre-lease snapshot closing `#4767` concurrent switch and `ws-A -> ws-B -> ws-A` ABA races. */
export interface PreLeaseWorkspaceSnapshot {
  readonly mode: "command_center" | "support";
  readonly activeWorkspaceId: string;
  readonly snapshotEpoch: number;
  readonly workspaceOwnerId: string;
}

export function assertPreLeaseSnapshotMatches(
  captured: PreLeaseWorkspaceSnapshot,
  live: PreLeaseWorkspaceSnapshot,
  claim: Pick<AttachClaimPayload, "tenantId" | "workspaceId">,
):
  | { readonly ok: true }
  | { readonly ok: false; readonly code: "workspace_snapshot_diverged"; readonly reason: string } {
  if (
    !Number.isSafeInteger(captured.snapshotEpoch) ||
    !Number.isSafeInteger(live.snapshotEpoch) ||
    captured.snapshotEpoch < 0 ||
    live.snapshotEpoch < 0
  ) {
    return {
      ok: false,
      code: "workspace_snapshot_diverged",
      reason: "Invalid non-integer snapshotEpoch",
    };
  }
  if (
    captured.mode !== live.mode ||
    captured.activeWorkspaceId !== live.activeWorkspaceId ||
    captured.snapshotEpoch !== live.snapshotEpoch ||
    captured.workspaceOwnerId !== live.workspaceOwnerId
  ) {
    return {
      ok: false,
      code: "workspace_snapshot_diverged",
      reason: "Pre-lease workspace snapshot diverged before attach (#4767 / ABA guard)",
    };
  }
  if (
    captured.activeWorkspaceId !== claim.workspaceId ||
    captured.workspaceOwnerId !== claim.tenantId
  ) {
    return {
      ok: false,
      code: "workspace_snapshot_diverged",
      reason: "Pre-lease snapshot workspace/owner disagrees with signed attach claim",
    };
  }
  return { ok: true };
}

/**
 * Verifies every ancestor directory from `/` down to `targetDir` is non-group/world-writable
 * (except sticky `/tmp`-style `0o1000` dirs) and not owned by an unexpected UID.
 */
export function assertSafeAncestorDirs(targetDir: string, expectedOwnerUid?: number): void {
  const resolved = path.resolve(targetDir);
  const parts = resolved.split(path.sep).filter((p) => p.length > 0);
  let cursor: string = path.sep;
  for (const part of parts) {
    cursor = path.join(cursor, part);
    const st = fs.lstatSync(cursor);
    if (st.isSymbolicLink()) {
      throw new Error(`unsafe_ancestor_dir: symlink ancestor at ${cursor}`);
    }
    const isSticky = (st.mode & 0o1000) !== 0;
    const groupOrWorldWritable = (st.mode & 0o022) !== 0;
    if (groupOrWorldWritable && !isSticky) {
      throw new Error(
        `unsafe_ancestor_dir: group/world-writable ancestor (mode=0${(st.mode & 0o777).toString(8)}) at ${cursor}`,
      );
    }
  }
  if (expectedOwnerUid !== undefined) {
    const leaf = fs.lstatSync(resolved);
    if (leaf.uid !== expectedOwnerUid) {
      throw new Error(
        `unsafe_ancestor_dir: owner UID ${leaf.uid} does not match expected ${expectedOwnerUid} at ${resolved}`,
      );
    }
  }
}

/**
 * Validates a host UDS broker directory is a non-symlink directory with mode `0700`
 * (no group/world bits) and safe ancestor directories.
 */
export function validateBrokerSocketDir(socketDir: string, expectedOwnerUid?: number): string {
  const resolved = path.resolve(socketDir);
  const st = fs.lstatSync(resolved);
  if (st.isSymbolicLink() || !st.isDirectory()) {
    throw new Error(`unsafe_ancestor_dir: broker socket dir must be a non-symlink directory`);
  }
  if ((st.mode & 0o077) !== 0) {
    throw new Error(
      `unsafe_ancestor_dir: broker socket dir must be mode 0700 (got 0${(st.mode & 0o777).toString(8)})`,
    );
  }
  assertSafeAncestorDirs(resolved, expectedOwnerUid);
  return fs.realpathSync(resolved);
}

export interface ValidateTenantWorkspacePathOptions {
  readonly tenantRoot: string;
  readonly tenantId: string;
  readonly workspaceId: string;
  readonly claimedCanonicalPath: string;
  readonly statfsTypeReader?: StatfsTypeReader;
  readonly expectedOwnerUid?: number;
}

export type ValidateTenantWorkspacePathResult =
  | {
      readonly ok: true;
      readonly canonicalWorkspacePath: string;
      readonly fsMagicHex: string;
      readonly fsName: string;
    }
  | { readonly ok: false; readonly code: AttachRejectionCode; readonly reason: string };

/**
 * `#9767` workspace bind-source confinement:
 * 1. Validates `tenantId`/`workspaceId` against `STRICT_IDENTIFIER_RE` before path construction.
 * 2. Resolves `realTenantRoot = realpathSync(tenantRoot)` and runs `assertSafeAncestorDirs`.
 * 3. Walks `<realTenantRoot>/<tenantId>/<workspaceId>` downward with `lstatSync` rejecting symlinks.
 * 4. Confirms trailing-separator prefix containment and exact match with `claimedCanonicalPath`.
 * 5. Enforces fail-closed `bigint` `statfs` block-backed storage (`0xef53n` vs rejected tmpfs/ramfs).
 */
export function validateTenantWorkspacePath(
  opts: ValidateTenantWorkspacePathOptions,
): ValidateTenantWorkspacePathResult {
  if (!isValidStrictIdentifier(opts.tenantId) || !isValidStrictIdentifier(opts.workspaceId)) {
    return {
      ok: false,
      code: "invalid_identifier",
      reason: "tenantId or workspaceId failed strict identifier regex",
    };
  }

  let realTenantRoot: string;
  try {
    assertSafeAncestorDirs(opts.tenantRoot, opts.expectedOwnerUid);
    realTenantRoot = fs.realpathSync(opts.tenantRoot);
  } catch (err) {
    return {
      ok: false,
      code: "unsafe_ancestor_dir",
      reason: err instanceof Error ? err.message : "tenantRoot failed ancestor safety check",
    };
  }

  const tenantDir = path.join(realTenantRoot, opts.tenantId);
  const workspaceDir = path.join(tenantDir, opts.workspaceId);

  for (const segmentPath of [tenantDir, workspaceDir]) {
    let st: fs.Stats;
    try {
      st = fs.lstatSync(segmentPath);
    } catch {
      return {
        ok: false,
        code: "workspace_root_mismatch",
        reason: "Tenant or workspace directory does not exist under tenantRoot",
      };
    }
    if (st.isSymbolicLink()) {
      return {
        ok: false,
        code: "mount_indirection_symlink",
        reason: "Symlink detected in tenant workspace path (#9767 indirection blocked)",
      };
    }
    if (!st.isDirectory()) {
      return {
        ok: false,
        code: "workspace_root_mismatch",
        reason: "Tenant workspace path component is not a directory",
      };
    }
  }

  let canonicalWorkspacePath: string;
  try {
    canonicalWorkspacePath = fs.realpathSync(workspaceDir);
  } catch {
    return {
      ok: false,
      code: "workspace_root_mismatch",
      reason: "Failed resolving canonical workspace path",
    };
  }

  const requiredTenantPrefix = `${realTenantRoot}${path.sep}${opts.tenantId}${path.sep}`;
  if (
    !canonicalWorkspacePath.startsWith(requiredTenantPrefix) ||
    canonicalWorkspacePath !== workspaceDir
  ) {
    return {
      ok: false,
      code: "workspace_root_mismatch",
      reason: "Resolved workspace path escaped tenant root prefix",
    };
  }

  if (canonicalWorkspacePath !== opts.claimedCanonicalPath) {
    return {
      ok: false,
      code: "workspace_root_mismatch",
      reason: "Signed canonicalWorkspacePath does not match resolved tenant workspace path",
    };
  }

  try {
    const fsInfo = assertBlockBackedFilesystem(canonicalWorkspacePath, opts.statfsTypeReader);
    return {
      ok: true,
      canonicalWorkspacePath,
      fsMagicHex: fsInfo.fsMagicHex,
      fsName: fsInfo.fsName,
    };
  } catch (err) {
    if (err instanceof NonBlockBackedStorageError) {
      return {
        ok: false,
        code: "non_block_backed_storage",
        reason: err.message,
      };
    }
    return {
      ok: false,
      code: "non_block_backed_storage",
      reason: "Unable to verify block-backed filesystem on workspace directory",
    };
  }
}

export type PoolSlotState = "PARKED" | "CLAIMING" | "BOUND" | "REAPED";

export interface PoolSlotRecord {
  readonly slotId: string;
  state: PoolSlotState;
  boundTenantId: string | null;
  boundWorkspaceId: string | null;
  boundSessionId: string | null;
  boundCanonicalPath: string | null;
}

export type AttachStepEvent =
  | "verify_claim"
  | "verify_no_secret_in_argv_env"
  | "verify_snapshot"
  | "validate_workspace_path"
  | "transition_claiming"
  | "execute_attach"
  | "transition_bound"
  | "transition_reaped";

export interface AttachWorkspaceRequest {
  readonly slotId: string;
  readonly envelope: unknown;
  readonly expectedCallerUid: number;
  readonly capturedSnapshot: PreLeaseWorkspaceSnapshot;
  readonly liveSnapshot: PreLeaseWorkspaceSnapshot;
  readonly containerArgv: readonly string[];
  readonly containerEnv: readonly string[];
  readonly executeAttach: (ctx: {
    readonly slotId: string;
    readonly claim: AttachClaimPayload;
    readonly canonicalWorkspacePath: string;
  }) => void;
}

export type AttachWorkspaceResult =
  | {
      readonly ok: true;
      readonly slotId: string;
      readonly claim: AttachClaimPayload;
      readonly canonicalWorkspacePath: string;
      readonly events: readonly AttachStepEvent[];
    }
  | {
      readonly ok: false;
      readonly code: AttachRejectionCode;
      readonly reason: string;
      readonly events: readonly AttachStepEvent[];
    };

/**
 * Single-use Threat `T10` warm-pool attach coordinator.
 * Enforces irreversible `PARKED -> CLAIMING -> BOUND -> REAPED` transitions:
 * - Zero alternate attach paths; zero reset/recycle transitions from `REAPED`.
 * - Any verification or attach failure transitions a `CLAIMING` slot atomically to `REAPED`.
 * - Multi-slot isolation: a failed claim against Slot 2 never mutates Slot 1.
 */
export class AttachCoordinator {
  private readonly slots = new Map<string, PoolSlotRecord>();
  readonly publicKey: crypto.KeyObject;
  readonly tenantRoot: string;
  readonly supervisorBootId: string;
  readonly supervisorStartedAtMs: number;
  readonly replayCache: JtiReplayCache;
  private readonly statfsTypeReader: StatfsTypeReader | undefined;
  private readonly expectedOwnerUid: number | undefined;
  private readonly nowMs: () => number;

  constructor(opts: {
    readonly publicKey: crypto.KeyObject;
    readonly tenantRoot: string;
    readonly supervisorBootId: string;
    readonly supervisorStartedAtMs: number;
    readonly replayCache?: JtiReplayCache;
    readonly statfsTypeReader?: StatfsTypeReader;
    readonly expectedOwnerUid?: number;
    readonly nowMs?: () => number;
  }) {
    this.publicKey = opts.publicKey;
    this.tenantRoot = opts.tenantRoot;
    this.supervisorBootId = opts.supervisorBootId;
    this.supervisorStartedAtMs = opts.supervisorStartedAtMs;
    this.replayCache = opts.replayCache ?? new JtiReplayCache();
    this.statfsTypeReader = opts.statfsTypeReader;
    this.expectedOwnerUid = opts.expectedOwnerUid;
    this.nowMs = opts.nowMs ?? Date.now;
  }

  registerParkedSlot(slotId: string): PoolSlotRecord {
    if (!STRICT_JTI_RE.test(slotId)) {
      throw new Error(`Invalid slotId: ${slotId}`);
    }
    const existing = this.slots.get(slotId);
    if (existing !== undefined) {
      throw new Error(
        `slot_recycle_forbidden: slot ${slotId} already exists in state ${existing.state}`,
      );
    }
    const rec: PoolSlotRecord = {
      slotId,
      state: "PARKED",
      boundTenantId: null,
      boundWorkspaceId: null,
      boundSessionId: null,
      boundCanonicalPath: null,
    };
    this.slots.set(slotId, rec);
    return { ...rec };
  }

  getSlot(slotId: string): PoolSlotRecord | undefined {
    const rec = this.slots.get(slotId);
    return rec ? { ...rec } : undefined;
  }

  reapSlot(slotId: string): PoolSlotRecord {
    const rec = this.slots.get(slotId);
    if (!rec) {
      throw new Error(`slot_not_found: ${slotId}`);
    }
    rec.state = "REAPED";
    return { ...rec };
  }

  /** Explicitly forbidden operation (negative-control invariant for Guard 2 / S9-5). */
  attemptRecycleSlot(slotId: string): {
    readonly ok: false;
    readonly code: "slot_recycle_forbidden" | "slot_not_found";
    readonly reason: string;
  } {
    const rec = this.slots.get(slotId);
    if (!rec) {
      return { ok: false, code: "slot_not_found", reason: `Slot ${slotId} does not exist` };
    }
    return {
      ok: false,
      code: "slot_recycle_forbidden",
      reason: `Single-use slot ${slotId} in state ${rec.state} can never return to PARKED`,
    };
  }

  attachWorkspace(req: AttachWorkspaceRequest): AttachWorkspaceResult {
    const events: AttachStepEvent[] = [];
    const slot = this.slots.get(req.slotId);
    if (!slot) {
      return {
        ok: false,
        code: "slot_not_found",
        reason: `Unknown pool slot: ${req.slotId}`,
        events,
      };
    }
    if (slot.state === "REAPED") {
      return {
        ok: false,
        code: "slot_recycle_forbidden",
        reason: `Slot ${req.slotId} is REAPED and cannot be re-attached`,
        events,
      };
    }
    if (slot.state !== "PARKED") {
      return {
        ok: false,
        code: "slot_already_claimed",
        reason: `Slot ${req.slotId} is already in state ${slot.state}`,
        events,
      };
    }

    events.push("verify_claim");
    const claimRes = verifyAndConsumeAttachClaim({
      envelope: req.envelope,
      publicKey: this.publicKey,
      expectedCallerUid: req.expectedCallerUid,
      expectedBootId: this.supervisorBootId,
      supervisorStartedAtMs: this.supervisorStartedAtMs,
      replayCache: this.replayCache,
      nowMs: this.nowMs,
    });
    if (!claimRes.ok) {
      return { ok: false, code: claimRes.code, reason: claimRes.reason, events };
    }
    const { claim, rawEnvelope } = claimRes;

    if (claim.slotId !== undefined && claim.slotId !== req.slotId) {
      return {
        ok: false,
        code: "slot_id_mismatch",
        reason: `Claim bound to slot ${claim.slotId} cannot attach slot ${req.slotId}`,
        events,
      };
    }

    events.push("verify_no_secret_in_argv_env");
    const t2Res = verifyNoClaimSecretInArgvOrEnv(
      rawEnvelope,
      claim.jti,
      req.containerArgv,
      req.containerEnv,
    );
    if (!t2Res.ok) {
      return { ok: false, code: t2Res.code, reason: t2Res.reason, events };
    }

    events.push("verify_snapshot");
    const snapRes = assertPreLeaseSnapshotMatches(req.capturedSnapshot, req.liveSnapshot, claim);
    if (!snapRes.ok) {
      return { ok: false, code: snapRes.code, reason: snapRes.reason, events };
    }

    events.push("validate_workspace_path");
    const pathRes = validateTenantWorkspacePath({
      tenantRoot: this.tenantRoot,
      tenantId: claim.tenantId,
      workspaceId: claim.workspaceId,
      claimedCanonicalPath: claim.canonicalWorkspacePath,
      statfsTypeReader: this.statfsTypeReader,
      expectedOwnerUid: this.expectedOwnerUid,
    });
    if (!pathRes.ok) {
      return { ok: false, code: pathRes.code, reason: pathRes.reason, events };
    }

    // Irreversible transition PARKED -> CLAIMING -> BOUND (or -> REAPED on failure).
    events.push("transition_claiming");
    slot.state = "CLAIMING";
    try {
      events.push("execute_attach");
      req.executeAttach({
        slotId: req.slotId,
        claim,
        canonicalWorkspacePath: pathRes.canonicalWorkspacePath,
      });
      slot.state = "BOUND";
      slot.boundTenantId = claim.tenantId;
      slot.boundWorkspaceId = claim.workspaceId;
      slot.boundSessionId = claim.sessionId;
      slot.boundCanonicalPath = pathRes.canonicalWorkspacePath;
      events.push("transition_bound");
      return {
        ok: true,
        slotId: req.slotId,
        claim,
        canonicalWorkspacePath: pathRes.canonicalWorkspacePath,
        events,
      };
    } catch (err) {
      slot.state = "REAPED";
      events.push("transition_reaped");
      throw err;
    }
  }
}

export type WorkspaceMembershipVerdict = "member" | "non-member" | "indeterminate";

export interface AuthorizeGitDataFetchOptions {
  readonly userId: string | null | undefined;
  readonly claim: Pick<AttachClaimPayload, "tenantId" | "workspaceId">;
  readonly requestedTenantId: string;
  readonly requestedWorkspaceId: string;
  readonly checkWorkspaceMember: (
    userId: string,
    workspaceId: string,
  ) => WorkspaceMembershipVerdict;
}

/**
 * Host-side `git-data` membership authorization for Candidate 4:
 * fails closed on missing/empty `userId`, cross-tenant/workspace mismatch,
 * `"non-member"`, or `"indeterminate"` membership checks.
 */
export function authorizeGitDataFetch(
  opts: AuthorizeGitDataFetchOptions,
):
  | { readonly ok: true }
  | {
      readonly ok: false;
      readonly code:
        | "git_data_non_member"
        | "git_data_membership_indeterminate"
        | "workspace_root_mismatch"
        | "invalid_identifier";
      readonly reason: string;
    } {
  if (
    !isValidStrictIdentifier(opts.requestedTenantId) ||
    !isValidStrictIdentifier(opts.requestedWorkspaceId)
  ) {
    return {
      ok: false,
      code: "invalid_identifier",
      reason: "Requested tenantId or workspaceId failed strict identifier regex",
    };
  }
  if (
    opts.requestedTenantId !== opts.claim.tenantId ||
    opts.requestedWorkspaceId !== opts.claim.workspaceId
  ) {
    return {
      ok: false,
      code: "workspace_root_mismatch",
      reason: "Requested git-data repo does not match signed claim (tenantId, workspaceId)",
    };
  }
  if (typeof opts.userId !== "string" || opts.userId.trim().length === 0) {
    return {
      ok: false,
      code: "git_data_membership_indeterminate",
      reason: "Missing or empty userId fails closed as indeterminate",
    };
  }
  let verdict: WorkspaceMembershipVerdict;
  try {
    verdict = opts.checkWorkspaceMember(opts.userId, opts.requestedWorkspaceId);
  } catch {
    return {
      ok: false,
      code: "git_data_membership_indeterminate",
      reason: "Membership probe threw; failing closed as indeterminate",
    };
  }
  if (verdict === "member") {
    return { ok: true };
  }
  if (verdict === "non-member") {
    return {
      ok: false,
      code: "git_data_non_member",
      reason: "User is not a member of the requested workspace",
    };
  }
  return {
    ok: false,
    code: "git_data_membership_indeterminate",
    reason: "Workspace membership could not be determined; failing closed",
  };
}

/**
 * Strict monotonic CAS lease-generation fence for Candidate 4 `git-data` sync-back
 * (mirrors `apps/web-platform/infra/git-data-pre-receive.sh`): rejects non-safe-integers,
 * `< storedMax`, AND duplicate `=== storedMax` generations as `stale_lease_gen`.
 */
export function verifyGitDataPushFence(
  leaseGen: number,
  storedMax: number,
):
  | { readonly ok: true; readonly nextStoredMax: number }
  | { readonly ok: false; readonly code: "stale_lease_gen"; readonly reason: string } {
  if (
    !Number.isSafeInteger(leaseGen) ||
    !Number.isSafeInteger(storedMax) ||
    leaseGen <= 0 ||
    storedMax < 0 ||
    leaseGen <= storedMax
  ) {
    return {
      ok: false,
      code: "stale_lease_gen",
      reason: `Rejected non-monotonic lease-gen (${String(leaseGen)} <= storedMax ${String(storedMax)})`,
    };
  }
  return { ok: true, nextStoredMax: leaseGen };
}
