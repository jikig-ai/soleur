import { decryptKey, decryptKeyLegacy, zeroize } from "./byok";
import { getFreshTenantClient } from "@/lib/supabase/tenant";
import type { OpencodeAuthProvider, OpencodeCredentialLease } from "./opencode-code-adapter";

const DEFAULT_LEASE_TTL_MS = 5 * 60 * 1_000;

interface EncryptedOpencodeCredentialRow {
  encrypted_key: string;
  iv: string;
  auth_tag: string;
  key_version: number;
}

function credentialError(message: string, code: string): Error {
  return Object.assign(new Error(message), { code });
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
  const now = options.now ?? Date.now;
  const leaseTtlMs = options.leaseTtlMs ?? DEFAULT_LEASE_TTL_MS;
  let loggedOut = false;

  const loadLease = async (): Promise<OpencodeCredentialLease> => {
    if (loggedOut) throw credentialError("OpenCode credentials have been logged out", "opencode_credentials_logged_out");
    const row = await options.load();
    if (!row) throw credentialError("OpenCode BYOK credential is not configured", "opencode_credentials_missing");
    try {
      const encrypted = Buffer.from(row.encrypted_key, "base64");
      const iv = Buffer.from(row.iv, "base64");
      const tag = Buffer.from(row.auth_tag, "base64");
      const plaintext = row.key_version === 1
        ? decryptKeyLegacy(encrypted, iv, tag)
        : decryptKey(encrypted, iv, tag, options.userId);
      try {
        const accessToken = plaintext.toString("utf8");
        if (!accessToken.trim()) throw credentialError("OpenCode BYOK credential is empty", "opencode_credentials_invalid");
        return {
          accessToken,
          expiresAt: now() + leaseTtlMs,
          credentialSource: "byok",
          providerId: options.providerId,
        };
      } finally {
        zeroize(plaintext);
      }
    } catch (error) {
      if (error instanceof Error && "code" in error) throw error;
      throw credentialError("OpenCode BYOK credential could not be decrypted", "opencode_credentials_invalid");
    }
  };

  return {
    mode: "byok",
    acquire: loadLease,
    refresh: loadLease,
    logout: async () => { loggedOut = true; },
  };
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
      if (error) throw credentialError("OpenCode credential lookup failed", "opencode_credentials_lookup_failed");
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
export function createOpencodeModel1Provider(options: {
  providerId: string;
  loadKey: () => Promise<string | null>;
  capWithinLimit: () => Promise<boolean>;
  now?: () => number;
  leaseTtlMs?: number;
}): OpencodeAuthProvider {
  const now = options.now ?? Date.now;
  const leaseTtlMs = options.leaseTtlMs ?? DEFAULT_LEASE_TTL_MS;
  let loggedOut = false;

  const loadLease = async (): Promise<OpencodeCredentialLease> => {
    if (loggedOut) throw credentialError("OpenCode credentials have been logged out", "opencode_credentials_logged_out");
    if (!(await options.capWithinLimit())) {
      throw credentialError("OpenCode Model-1 founder cap exceeded", "opencode_cap_exceeded");
    }
    const accessToken = await options.loadKey();
    if (!accessToken?.trim()) {
      throw credentialError("No per-tenant Model-1 key is minted for this tenant", "opencode_model1_key_missing");
    }
    return {
      accessToken,
      expiresAt: now() + leaseTtlMs,
      credentialSource: "model1",
      providerId: options.providerId,
    };
  };

  return {
    mode: "model1",
    acquire: loadLease,
    refresh: loadLease,
    logout: async () => { loggedOut = true; },
  };
}
