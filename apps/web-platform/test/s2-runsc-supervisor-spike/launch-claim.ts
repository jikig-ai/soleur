/**
 * Stage 0 Spike S2 (#9844, Epic #9842, ADR-355) — Domain-Separated Raw-Byte Ed25519
 * Single-Use Launch Claims, Capped Fail-Closed `JtiReplayCache`, & `#9767`
 * Workspace Bind-Source Indirection Guard.
 *
 * Strictly quarantined under `apps/web-platform/test/s2-runsc-supervisor-spike/`.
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

export const LAUNCH_CLAIM_DOMAIN_PREFIX = Buffer.from("soleur-s2-launch-claim-v1\0", "utf8");
export const MAX_LAUNCH_CLAIM_BYTES = 65_536;
export const MAX_LAUNCH_CLAIM_TTL_MS = 30_000;
export const MAX_LAUNCH_CLAIM_CLOCK_SKEW_MS = 5_000;
export const DEFAULT_JTI_REPLAY_CACHE_CAP = 10_000;

export const STRICT_IDENTIFIER_RE = /^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$/;
const STRICT_JTI_RE = /^[a-zA-Z0-9._-]{4,128}$/;
const STRICT_BASE64_RE = /^[A-Za-z0-9+/]+={0,2}$/;

export const LAUNCH_CLAIM_PAYLOAD_SCHEMA = z.strictObject({
  protocolVersion: z.literal(1),
  jti: z.string().regex(STRICT_JTI_RE),
  tenantId: z.string().regex(STRICT_IDENTIFIER_RE),
  workspaceId: z.string().regex(STRICT_IDENTIFIER_RE),
  canonicalWorkspacePath: z.string().min(2).max(4096),
  subrepoRelPath: z.string().min(1).max(512).optional(),
  command: z.array(z.string().min(1)).min(1).max(64).optional(),
  supervisorBootId: z.string().regex(STRICT_JTI_RE).optional(),
  callerUid: z.number().int().nonnegative(),
  callerPid: z.number().int().positive().optional(),
  issuedAtMs: z.number().int().nonnegative(),
  expiresAtMs: z.number().int().nonnegative(),
});

export type LaunchClaimPayload = z.infer<typeof LAUNCH_CLAIM_PAYLOAD_SCHEMA>;

export const LAUNCH_CLAIM_ENVELOPE_SCHEMA = z.strictObject({
  payloadJson: z.string().min(2).max(MAX_LAUNCH_CLAIM_BYTES),
  signatureBase64: z.string().min(80).max(128),
});

export type LaunchClaimEnvelope = z.infer<typeof LAUNCH_CLAIM_ENVELOPE_SCHEMA>;

export type LaunchClaimRejectionCode =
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
  | "peercred_uid_mismatch"
  | "peercred_pid_mismatch"
  | "claim_replayed"
  | "replay_cache_saturated";

export type LaunchClaimVerifyResult =
  | { readonly ok: true; readonly claim: LaunchClaimPayload }
  | { readonly ok: false; readonly code: LaunchClaimRejectionCode; readonly reason: string };

export function generateLaunchClaimKeyPair(): {
  readonly privateKey: crypto.KeyObject;
  readonly publicKey: crypto.KeyObject;
} {
  return crypto.generateKeyPairSync("ed25519");
}

function buildDomainSeparatedSigningInput(payloadJson: string): Buffer {
  return Buffer.concat([LAUNCH_CLAIM_DOMAIN_PREFIX, Buffer.from(payloadJson, "utf8")]);
}

export function signLaunchClaim(
  payload: LaunchClaimPayload,
  privateKey: crypto.KeyObject,
): LaunchClaimEnvelope {
  if (privateKey.asymmetricKeyType !== "ed25519") {
    throw new Error(`signLaunchClaim requires an ed25519 private key (got ${privateKey.asymmetricKeyType ?? "none"})`);
  }
  const payloadJson = JSON.stringify(payload);
  if (Buffer.byteLength(payloadJson, "utf8") > MAX_LAUNCH_CLAIM_BYTES) {
    throw new Error(`Launch claim payload exceeds ${MAX_LAUNCH_CLAIM_BYTES} bytes`);
  }
  const sig = crypto.sign(null, buildDomainSeparatedSigningInput(payloadJson), privateKey);
  return {
    payloadJson,
    signatureBase64: sig.toString("base64"),
  };
}

/**
 * Bounded, fail-closed single-use `jti` replay cache.
 * Never evicts unexpired `jti` entries; tracks a monotonic high-water `maxSeenNowMs`
 * so backward wall-clock steps cannot reopen pruned replay windows; once full of live
 * entries, returns `replay_cache_saturated`.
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
    | { readonly ok: false; readonly code: "claim_replayed" | "replay_cache_saturated" | "claim_expired" } {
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

export interface VerifyLaunchClaimOptions {
  readonly envelope: unknown;
  readonly publicKey: crypto.KeyObject;
  readonly peerUid: number;
  readonly peerPid?: number;
  readonly enforceCallerPid?: boolean;
  readonly expectedBootId?: string;
  readonly supervisorStartedAtMs: number;
  readonly replayCache: JtiReplayCache;
  readonly nowMs?: () => number;
}

/**
 * Verifies a domain-separated raw-byte Ed25519 launch claim BEFORE `JSON.parse`,
 * checks temporal bounds + strict restart floor (`issuedAtMs >= supervisorStartedAtMs`) +
 * `SO_PEERCRED` UID binding, and consumes `jti` synchronously before returning.
 */
export function verifyAndConsumeLaunchClaim(opts: VerifyLaunchClaimOptions): LaunchClaimVerifyResult {
  if (opts.publicKey.asymmetricKeyType !== "ed25519") {
    return {
      ok: false,
      code: "claim_invalid_key_type",
      reason: `Expected ed25519 verify key (got ${opts.publicKey.asymmetricKeyType ?? "none"})`,
    };
  }

  const envParsed = LAUNCH_CLAIM_ENVELOPE_SCHEMA.safeParse(opts.envelope);
  if (!envParsed.success) {
    return {
      ok: false,
      code: "claim_malformed_envelope",
      reason: "Launch claim envelope failed strict schema validation",
    };
  }
  const { payloadJson, signatureBase64 } = envParsed.data;
  if (Buffer.byteLength(payloadJson, "utf8") > MAX_LAUNCH_CLAIM_BYTES) {
    return {
      ok: false,
      code: "claim_oversized",
      reason: `payloadJson exceeds ${MAX_LAUNCH_CLAIM_BYTES} bytes`,
    };
  }

  const sigBytes = decodeStrictEd25519Signature(signatureBase64);
  if (!sigBytes) {
    return {
      ok: false,
      code: "claim_invalid_signature_encoding",
      reason: "Ed25519 signature must strictly base64-decode to exactly 64 bytes",
    };
  }

  // Verify raw UTF-8 payload bytes BEFORE JSON.parse (eliminates pre-auth parser surface).
  const sigValid = crypto.verify(
    null,
    buildDomainSeparatedSigningInput(payloadJson),
    opts.publicKey,
    sigBytes,
  );
  if (!sigValid) {
    return {
      ok: false,
      code: "claim_invalid_signature",
      reason: "Ed25519 domain-separated signature verification failed",
    };
  }

  let rawParsed: unknown;
  try {
    rawParsed = JSON.parse(payloadJson);
  } catch {
    return {
      ok: false,
      code: "claim_malformed_payload",
      reason: "Signed payloadJson is not valid JSON",
    };
  }

  const claimParsed = LAUNCH_CLAIM_PAYLOAD_SCHEMA.safeParse(rawParsed);
  if (!claimParsed.success) {
    return {
      ok: false,
      code: "claim_malformed_payload",
      reason: "Signed payload failed strict claim schema validation",
    };
  }
  const claim = claimParsed.data;
  const now = (opts.nowMs ?? Date.now)();

  if (claim.expiresAtMs <= claim.issuedAtMs || claim.expiresAtMs - claim.issuedAtMs > MAX_LAUNCH_CLAIM_TTL_MS) {
    return {
      ok: false,
      code: "claim_ttl_exceeded",
      reason: `Claim TTL must satisfy 0 < expiresAtMs - issuedAtMs <= ${MAX_LAUNCH_CLAIM_TTL_MS}`,
    };
  }
  if (claim.issuedAtMs < opts.supervisorStartedAtMs) {
    return {
      ok: false,
      code: "claim_pre_restart",
      reason: "Claim issuedAtMs predates supervisorStartedAtMs (crash-restart replay floor)",
    };
  }
  if (
    opts.expectedBootId !== undefined &&
    claim.supervisorBootId !== opts.expectedBootId
  ) {
    return {
      ok: false,
      code: "claim_boot_id_mismatch",
      reason: "Claim supervisorBootId does not match active supervisor boot epoch",
    };
  }
  if (claim.issuedAtMs > now + MAX_LAUNCH_CLAIM_CLOCK_SKEW_MS) {
    return {
      ok: false,
      code: "claim_postdated",
      reason: `Claim issuedAtMs exceeds clock skew tolerance (+${MAX_LAUNCH_CLAIM_CLOCK_SKEW_MS} ms)`,
    };
  }
  if (now > claim.expiresAtMs) {
    return {
      ok: false,
      code: "claim_expired",
      reason: "Launch claim has expired",
    };
  }
  if (claim.callerUid !== opts.peerUid) {
    return {
      ok: false,
      code: "peercred_uid_mismatch",
      reason: `SO_PEERCRED uid=${opts.peerUid} does not match signed callerUid=${claim.callerUid}`,
    };
  }
  if (claim.callerPid !== undefined) {
    if (opts.peerPid === undefined || claim.callerPid !== opts.peerPid) {
      return {
        ok: false,
        code: "peercred_pid_mismatch",
        reason: `SO_PEERCRED pid=${String(opts.peerPid)} does not match signed callerPid=${claim.callerPid}`,
      };
    }
  } else if (opts.enforceCallerPid) {
    return {
      ok: false,
      code: "peercred_pid_mismatch",
      reason: "Signed callerPid is required when enforceCallerPid is enabled",
    };
  }

  // Synchronous consume before any async launch step eliminates concurrent replay races.
  const consumeRes = opts.replayCache.tryConsume(claim.jti, claim.expiresAtMs, now);
  if (!consumeRes.ok) {
    return {
      ok: false,
      code: consumeRes.code,
      reason:
        consumeRes.code === "claim_replayed"
          ? `Launch claim jti=${claim.jti} has already been consumed`
          : consumeRes.code === "claim_expired"
            ? "Launch claim expiresAtMs predates monotonic replay watermark"
            : `Replay cache saturated at ${opts.replayCache.maxEntries} live entries`,
    };
  }

  return { ok: true, claim };
}

export type WorkspacePathRejectionCode =
  | "invalid_identifier"
  | "invalid_workspace_path"
  | "invalid_subrepo_path"
  | "mount_indirection_symlink"
  | "workspace_not_directory"
  | "workspace_root_mismatch"
  | "non_block_backed_storage";

export type ValidateTenantWorkspaceResult =
  | {
      readonly ok: true;
      readonly workspaceHostRoot: string;
      readonly containerCwd: string;
      readonly fsName: string;
    }
  | {
      readonly ok: false;
      readonly code: WorkspacePathRejectionCode;
      readonly reason: string;
    };

function hasUnsafePathSegments(rawPath: string): boolean {
  if (!rawPath || rawPath.includes("\0")) return true;
  if (rawPath.includes("//")) return true;
  const parts = rawPath.split("/");
  return parts.some((seg) => seg === "." || seg === "..");
}

function walkDownwardNoSymlinks(
  baseDir: string,
  segments: readonly string[],
): { readonly ok: true; readonly leafPath: string } | { readonly ok: false; readonly code: "mount_indirection_symlink" | "workspace_not_directory"; readonly reason: string } {
  let cursor = baseDir;
  for (const seg of segments) {
    cursor = path.join(cursor, seg);
    let st: fs.Stats;
    try {
      st = fs.lstatSync(cursor);
    } catch {
      return {
        ok: false,
        code: "workspace_not_directory",
        reason: `Path component does not exist: ${seg}`,
      };
    }
    if (st.isSymbolicLink()) {
      return {
        ok: false,
        code: "mount_indirection_symlink",
        reason: `Symlink forbidden at path component: ${seg}`,
      };
    }
    if (!st.isDirectory()) {
      return {
        ok: false,
        code: "workspace_not_directory",
        reason: `Path component is not a directory: ${seg}`,
      };
    }
  }
  return { ok: true, leafPath: cursor };
}

/**
 * `#9767` workspace bind-source indirection guard:
 * - Validates `tenantId` & `workspaceId` via strict regex BEFORE any path join.
 * - Binds strictly the supervisor-parented workspace root `<realTenantRoot>/<tenantId>/<workspaceId>`.
 * - Walks every path component downward from `realTenantRoot` with `lstatSync` rejecting symlinks.
 * - Verifies trailing-separator prefix confinement and exact match with `claimedCanonicalWorkspacePath`.
 * - Validates any nested `subrepoRelPath` downward (zero symlinks) and returns it solely as container `process.cwd`.
 * - Rejects RAM-backed filesystems via fail-closed `bigint` `statfs`.
 */
export function validateTenantWorkspacePath(opts: {
  readonly tenantRoot: string;
  readonly tenantId: string;
  readonly workspaceId: string;
  readonly claimedCanonicalWorkspacePath: string;
  readonly subrepoRelPath?: string;
  readonly statfsTypeReader?: StatfsTypeReader;
}): ValidateTenantWorkspaceResult {
  if (!STRICT_IDENTIFIER_RE.test(opts.tenantId) || !STRICT_IDENTIFIER_RE.test(opts.workspaceId)) {
    return {
      ok: false,
      code: "invalid_identifier",
      reason: "tenantId and workspaceId must match strict identifier regex",
    };
  }
  if (
    !path.isAbsolute(opts.claimedCanonicalWorkspacePath) ||
    hasUnsafePathSegments(opts.claimedCanonicalWorkspacePath) ||
    opts.claimedCanonicalWorkspacePath.endsWith("/")
  ) {
    return {
      ok: false,
      code: "invalid_workspace_path",
      reason: "claimedCanonicalWorkspacePath must be a clean canonical absolute path without trailing slash",
    };
  }

  let realTenantRoot: string;
  try {
    const rootStat = fs.statSync(opts.tenantRoot);
    if (!rootStat.isDirectory()) {
      return {
        ok: false,
        code: "workspace_not_directory",
        reason: "tenantRoot is not a directory",
      };
    }
    realTenantRoot = fs.realpathSync(opts.tenantRoot);
  } catch {
    return {
      ok: false,
      code: "workspace_not_directory",
      reason: "tenantRoot does not exist or cannot be resolved",
    };
  }

  const expectedNominal = path.join(path.resolve(opts.tenantRoot), opts.tenantId, opts.workspaceId);
  const expectedReal = path.join(realTenantRoot, opts.tenantId, opts.workspaceId);

  if (
    opts.claimedCanonicalWorkspacePath !== expectedNominal &&
    opts.claimedCanonicalWorkspacePath !== expectedReal
  ) {
    return {
      ok: false,
      code: "workspace_root_mismatch",
      reason: "claimedCanonicalWorkspacePath does not match supervisor-parented tenant workspace root",
    };
  }

  const walkRes = walkDownwardNoSymlinks(realTenantRoot, [opts.tenantId, opts.workspaceId]);
  if (!walkRes.ok) {
    return walkRes;
  }

  let realWorkspace: string;
  try {
    realWorkspace = fs.realpathSync(walkRes.leafPath);
  } catch {
    return {
      ok: false,
      code: "workspace_not_directory",
      reason: "Unable to resolve canonical workspace path",
    };
  }

  const tenantPrefix = `${realTenantRoot}${path.sep}`;
  if (realWorkspace !== expectedReal || !realWorkspace.startsWith(tenantPrefix)) {
    return {
      ok: false,
      code: "workspace_root_mismatch",
      reason: "Resolved workspace escaped tenantRoot confinement boundary",
    };
  }

  let containerCwd = "/workspace";
  if (opts.subrepoRelPath !== undefined) {
    if (
      opts.subrepoRelPath.startsWith("/") ||
      opts.subrepoRelPath.endsWith("/") ||
      hasUnsafePathSegments(opts.subrepoRelPath)
    ) {
      return {
        ok: false,
        code: "invalid_subrepo_path",
        reason: "subrepoRelPath must be a clean relative path without . or .. segments",
      };
    }
    const subSegments = opts.subrepoRelPath.split("/");
    if (subSegments.some((s) => s.length === 0)) {
      return {
        ok: false,
        code: "invalid_subrepo_path",
        reason: "subrepoRelPath contains empty segment",
      };
    }
    const subWalk = walkDownwardNoSymlinks(realWorkspace, subSegments);
    if (!subWalk.ok) {
      return subWalk;
    }
    let realSub: string;
    try {
      realSub = fs.realpathSync(subWalk.leafPath);
    } catch {
      return {
        ok: false,
        code: "workspace_not_directory",
        reason: "Unable to resolve canonical subrepoRelPath",
      };
    }
    if (realSub !== realWorkspace && !realSub.startsWith(`${realWorkspace}${path.sep}`)) {
      return {
        ok: false,
        code: "mount_indirection_symlink",
        reason: "subrepoRelPath escaped workspace root",
      };
    }
    containerCwd = path.posix.join("/workspace", ...subSegments);
  }

  try {
    const fsInfo = assertBlockBackedFilesystem(realWorkspace, opts.statfsTypeReader);
    return {
      ok: true,
      workspaceHostRoot: realWorkspace,
      containerCwd,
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
    throw err;
  }
}

export function assertSafeAncestorDirs(
  leafDir: string,
  expectedUid?: number,
): { readonly ok: true } | { readonly ok: false; readonly reason: string } {
  const callerUid = process.getuid?.() ?? 0;
  const uid = expectedUid ?? callerUid;
  const gid = process.getgid?.() ?? 0;
  let cursor = path.dirname(path.resolve(leafDir));
  for (;;) {
    let st: fs.Stats;
    try {
      st = fs.lstatSync(cursor);
    } catch {
      return { ok: false, reason: `Ancestor directory cannot be inspected: ${cursor}` };
    }
    if (st.isSymbolicLink() || !st.isDirectory()) {
      return {
        ok: false,
        reason: `Ancestor path must be a non-symlink directory: ${cursor}`,
      };
    }
    if (st.uid !== 0 && st.uid !== uid) {
      return {
        ok: false,
        reason: `Ancestor directory owner uid=${st.uid} is neither root nor expected uid=${uid}: ${cursor}`,
      };
    }
    const perms = st.mode & 0o777;
    const sticky = (st.mode & 0o1000) !== 0;
    if ((perms & 0o002) !== 0 && !sticky) {
      return {
        ok: false,
        reason: `Ancestor directory is world-writable without sticky bit (mode=0${perms.toString(8)}): ${cursor}`,
      };
    }
    const ownedPrivateGroup = uid === callerUid && st.uid === uid && st.gid === gid;
    if ((perms & 0o020) !== 0 && !sticky && !ownedPrivateGroup) {
      return {
        ok: false,
        reason: `Ancestor directory is group-writable without sticky bit (mode=0${perms.toString(8)}): ${cursor}`,
      };
    }
    const parent = path.dirname(cursor);
    if (parent === cursor) break;
    cursor = parent;
  }
  return { ok: true };
}

export function validateBrokerSocketDir(
  brokerDir: string,
  expectedUid: number,
): { readonly ok: true; readonly canonicalPath: string } | { readonly ok: false; readonly reason: string } {
  if (!brokerDir || !path.isAbsolute(brokerDir) || hasUnsafePathSegments(brokerDir)) {
    return { ok: false, reason: "brokerSocketHostDir must be a canonical absolute path" };
  }
  let st: fs.Stats;
  try {
    st = fs.lstatSync(brokerDir);
  } catch {
    return { ok: false, reason: "brokerSocketHostDir does not exist" };
  }
  if (st.isSymbolicLink() || !st.isDirectory()) {
    return { ok: false, reason: "brokerSocketHostDir must be a non-symlink directory" };
  }
  if (st.uid !== expectedUid) {
    return { ok: false, reason: `brokerSocketHostDir owner uid=${st.uid} != expected ${expectedUid}` };
  }
  const perms = st.mode & 0o777;
  if ((perms & 0o027) !== 0) {
    return {
      ok: false,
      reason: `brokerSocketHostDir permissions 0${perms.toString(8)} must forbid group-write and all world bits`,
    };
  }
  const ancestorCheck = assertSafeAncestorDirs(brokerDir, expectedUid);
  if (!ancestorCheck.ok) {
    return ancestorCheck;
  }
  let canonicalPath: string;
  try {
    canonicalPath = fs.realpathSync(brokerDir);
  } catch {
    return { ok: false, reason: "brokerSocketHostDir cannot be resolved canonically" };
  }
  return { ok: true, canonicalPath };
}
