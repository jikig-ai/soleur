import { decryptKey, decryptKeyLegacy, zeroize } from "./byok";
import { getFreshTenantClient } from "@/lib/supabase/tenant";
import type { OpencodeAuthProvider, OpencodeCredentialLease } from "./opencode-code-adapter";
import { isOpencodeCodedError, opencodeError, type OpencodeAuthMode } from "./opencode-route-config";

const DEFAULT_LEASE_TTL_MS = 5 * 60 * 1_000;

interface EncryptedOpencodeCredentialRow {
  encrypted_key: string;
  iv: string;
  auth_tag: string;
  key_version: number;
}

/**
 * Shared lease-provider skeleton (#14181 dedupe): logout latch + expiry
 * stamping, with the token load injected per mode. Cross-file mirroring
 * of the Codex provider stays deliberate; the BYOK/Model-1 duplication
 * INSIDE this file does not.
 */
function createOpencodeLeaseProvider(options: {
  mode: OpencodeAuthMode;
  providerId: string;
  loadToken: () => Promise<string>;
  now?: () => number;
  leaseTtlMs?: number;
}): OpencodeAuthProvider {
  const now = options.now ?? Date.now;
  const leaseTtlMs = options.leaseTtlMs ?? DEFAULT_LEASE_TTL_MS;
  let loggedOut = false;
  const loadLease = async (): Promise<OpencodeCredentialLease> => {
    if (loggedOut) throw opencodeError("OpenCode credentials have been logged out", "opencode_credentials_logged_out");
    const accessToken = await options.loadToken();
    return {
      accessToken,
      expiresAt: now() + leaseTtlMs,
      credentialSource: options.mode,
      providerId: options.providerId,
    };
  };
  return {
    mode: options.mode,
    acquire: loadLease,
    refresh: loadLease,
    logout: async () => { loggedOut = true; },
  };
}

/**
 * Tenant BYOK lease (codex-credential-provider mirror): decrypts the
 * tenant's own settings credential for the route's provider into a
 * short-lived lease. Never falls back to a Soleur-owned key — wrong mode
 * fails closed at the web-runtime mode lock.
 */
export function createOpencodeByokProvider(options: {
  userId: string;
  providerId: string;
  load: () => Promise<EncryptedOpencodeCredentialRow | null>;
  now?: () => number;
  leaseTtlMs?: number;
}): OpencodeAuthProvider {
  return createOpencodeLeaseProvider({
    mode: "byok",
    providerId: options.providerId,
    now: options.now,
    leaseTtlMs: options.leaseTtlMs,
    loadToken: async () => {
      const row = await options.load();
      if (!row) throw opencodeError("OpenCode BYOK credential is not configured", "opencode_credentials_missing");
      try {
        const encrypted = Buffer.from(row.encrypted_key, "base64");
        const iv = Buffer.from(row.iv, "base64");
        const tag = Buffer.from(row.auth_tag, "base64");
        const plaintext = row.key_version === 1
          ? decryptKeyLegacy(encrypted, iv, tag)
          : decryptKey(encrypted, iv, tag, options.userId);
        try {
          const accessToken = plaintext.toString("utf8");
          if (!accessToken.trim()) throw opencodeError("OpenCode BYOK credential is empty", "opencode_credentials_invalid");
          return accessToken;
        } finally {
          zeroize(plaintext);
        }
      } catch (error) {
        // #14182: rethrow ONLY our own coded errors verbatim; foreign coded
        // errors (crypto/Node) are wrapped typed, never leaked as-is.
        if (isOpencodeCodedError(error)) throw error;
        throw opencodeError("OpenCode BYOK credential could not be decrypted", "opencode_credentials_invalid");
      }
    },
  });
}

/** Production BYOK loader: RLS-scoped to the authenticated settings credential. */
export function createOpencodeByokProviderForUser(userId: string, providerId: string): OpencodeAuthProvider {
  return createOpencodeByokProvider({
    userId,
    providerId,
    load: async () => {
      const tenant = await getFreshTenantClient(userId);
      const { data, error } = await tenant
        .from("api_keys")
        .select("encrypted_key, iv, auth_tag, key_version")
        .eq("user_id", userId)
        .eq("provider", providerId)
        .eq("is_valid", true)
        .limit(1)
        .maybeSingle();
      if (error) throw opencodeError("OpenCode credential lookup failed", "opencode_credentials_lookup_failed");
      return (data as EncryptedOpencodeCredentialRow | null) ?? null;
    },
  });
}

/**
 * Model-1 lease (ADR-030 addendum shape): a Soleur-owned key minted for
 * THIS tenant under Soleur's vendor org, leased per run, with the
 * founder-cap pre-check before every acquisition. No production key store
 * exists yet — the loader is injected by the broker/proxy path when the
 * first Model-1 route approaches enablement (Phase 5); until then this
 * provider cannot be constructed with a real loader and fails closed.
 * DC-2/DC-9: cap values are operator-set per tenant; this code wires the
 * check and invents no numbers.
 */
/** Branded Model-1 providers (#14219): only providers minted by
 *  `createOpencodeModel1Provider` (derived-cap lease) are members — a
 *  caller-supplied look-alike is rejected at prepared production
 *  construction. WeakSet brand mirrors the route-verdict brand. */
const brandedModel1Providers = new WeakSet<object>();
export function isBrandedOpencodeModel1Provider(value: unknown): boolean {
  return typeof value === "object" && value !== null && brandedModel1Providers.has(value);
}

/**
 * Module-private brand mint (#14228 F-02): NOT exported — no importer can
 * brand a provider around an arbitrary cap callback. The only branded
 * Model-1 providers are minted by `buildDispatchBrandedModel1Provider`
 * below, called solely from dispatch prepare with the derived memoized
 * cap callback (`facts.capCallback`).
 */
function createOpencodeModel1Provider(options: {
  providerId: string;
  loadKey: () => Promise<string | null>;
  capWithinLimit: () => Promise<boolean>;
  now?: () => number;
  leaseTtlMs?: number;
}): OpencodeAuthProvider {
  const provider = createOpencodeLeaseProvider({
    mode: "model1",
    providerId: options.providerId,
    now: options.now,
    leaseTtlMs: options.leaseTtlMs,
    loadToken: async () => {
      if (!(await options.capWithinLimit())) {
        throw opencodeError("OpenCode Model-1 founder cap exceeded", "opencode_cap_exceeded");
      }
      const accessToken = await options.loadKey();
      if (!accessToken?.trim()) {
        throw opencodeError("No per-tenant Model-1 key is minted for this tenant", "opencode_model1_key_missing");
      }
      return accessToken;
    },
  });
  brandedModel1Providers.add(provider);
  // Frozen at mint (#14228): branding must not survive post-brand mutation
  // of `acquire`/`mode` on the returned provider object.
  return Object.freeze(provider);
}

/**
 * Dispatch-seam Model-1 construction (#14228): the ONLY branded mint path,
 * called solely by `prepareOpencodeRuntimeForBinding` with the single
 * derived (memoized) cap callback. Census-pinned to that one importer in
 * opencode-production-seams.test.ts.
 */
export function buildDispatchBrandedModel1Provider(options: {
  providerId: string;
  loadKey: () => Promise<string | null>;
  derivedCapCallback: () => Promise<boolean>;
  now?: () => number;
  leaseTtlMs?: number;
}): OpencodeAuthProvider {
  return createOpencodeModel1Provider({
    providerId: options.providerId,
    loadKey: options.loadKey,
    capWithinLimit: options.derivedCapCallback,
    now: options.now,
    leaseTtlMs: options.leaseTtlMs,
  });
}
