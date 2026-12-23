import { z } from "zod/v4";

import { githubEgressUrl } from "../github-url";
import { reportSilentFallback } from "../observability";
import { createAppJwt } from "./app-private-key";
import rawGateABindingRecords from "./gate-a-binding-records.json";
import {
  InstallationNotBoundError,
  isInstallationNotBoundError,
} from "./installation-errors";

/** The immutable internal dogfood account set. Never widen for Design Partners. */
export const DOGFOOD_ACCOUNT_IDS = [145963795] as const;

const MAX_BINDINGS_ENV_CHARS = 65_536;
const FORBIDDEN_JSON_KEYS = new Set(["__proto__", "constructor", "prototype"]);
const RECORD_ID_RE = /^(?=.*[A-Za-z])[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/;

const safePositiveInt = z.int().positive();

const gateARecordIdsSchema = z
  .array(
    z
      .string()
      .refine(
        (value) => RECORD_ID_RE.test(value) && !FORBIDDEN_JSON_KEYS.has(value),
        "Invalid Gate-A binding record ID",
      ),
  )
  .superRefine((ids, ctx) => {
    const seen = new Set<string>();
    for (const id of ids) {
      const normalized = id.toLowerCase();
      if (seen.has(normalized)) {
        ctx.addIssue({
          code: "custom",
          message: "Duplicate Gate-A binding record ID",
        });
        return;
      }
      seen.add(normalized);
    }
  });

/**
 * The reviewed committed Gate-A DPA register record IDs.
 * Combined lazily at call time with runtime `CUSTOMER_GITHUB_APP_BINDINGS`.
 */
export const GATE_A_CUSTOMER_BINDING_RECORD_IDS: readonly string[] =
  Object.freeze(gateARecordIdsSchema.parse(rawGateABindingRecords));

const gateABindingEntrySchema = z.strictObject({
  account_id: safePositiveInt,
  installation_id: safePositiveInt.optional(),
});

export type GateABindingConfigReason =
  | "env_missing"
  | "env_too_large"
  | "invalid_json"
  | "invalid_root_type"
  | "forbidden_key"
  | "duplicate_json_key"
  | "uncommitted_doppler_keys"
  | "invalid_or_missing_entries"
  | "dogfood_account_collision"
  | "duplicate_account_id"
  | "duplicate_installation_id";

export interface GateABindingConfigWarning {
  reason: GateABindingConfigReason;
  extra: Record<string, number | string>;
  message: string;
}

export interface ParsedGateABindings {
  byAccountId: ReadonlyMap<number, { installationId?: number }>;
  warnings: readonly GateABindingConfigWarning[];
}

type JsonScanFrame =
  | { kind: "object"; expectKey: boolean; keys: Set<string> }
  | { kind: "array" };

/**
 * Inspect already-parsed RFC 8259 JSON text for duplicate object keys or
 * prototype-pollution keys at every nesting depth (decoding `\uXXXX` escapes).
 */
function inspectJsonObjectKeys(
  raw: string,
): "ok" | "forbidden_key" | "duplicate_json_key" {
  const stack: JsonScanFrame[] = [];
  for (let i = 0; i < raw.length; i += 1) {
    const ch = raw[i];
    if (ch === " " || ch === "\t" || ch === "\r" || ch === "\n") continue;

    if (ch === '"') {
      let j = i + 1;
      let hasEscape = false;
      while (j < raw.length) {
        if (raw[j] === "\\") {
          hasEscape = true;
          j += 2;
          continue;
        }
        if (raw[j] === '"') break;
        j += 1;
      }
      const start = i;
      i = j;
      const top = stack[stack.length - 1];
      if (top?.kind === "object" && top.expectKey) {
        let decodedKey: string;
        if (!hasEscape) {
          decodedKey = raw.slice(start + 1, j);
        } else {
          const parsedKey: unknown = JSON.parse(raw.slice(start, j + 1));
          if (typeof parsedKey !== "string") return "forbidden_key";
          decodedKey = parsedKey;
        }
        if (FORBIDDEN_JSON_KEYS.has(decodedKey)) return "forbidden_key";
        if (top.keys.has(decodedKey)) return "duplicate_json_key";
        top.keys.add(decodedKey);
        top.expectKey = false;
      }
      continue;
    }

    const top = stack[stack.length - 1];
    if (ch === "{") {
      if (top?.kind === "object") top.expectKey = false;
      stack.push({ kind: "object", expectKey: true, keys: new Set() });
    } else if (ch === "}") {
      stack.pop();
    } else if (ch === "[") {
      if (top?.kind === "object") top.expectKey = false;
      stack.push({ kind: "array" });
    } else if (ch === "]") {
      stack.pop();
    } else if (ch === ":") {
      if (top?.kind === "object") top.expectKey = false;
    } else if (ch === ",") {
      if (top?.kind === "object") top.expectKey = true;
    } else if (top?.kind === "object") {
      top.expectKey = false;
    }
  }
  return "ok";
}

function emptyBindingsWithWarning(
  reason: GateABindingConfigReason,
  message: string,
  extra: Record<string, number | string> = {},
): ParsedGateABindings {
  return {
    byAccountId: new Map(),
    warnings: [{ reason, message, extra: { reason, ...extra } }],
  };
}

/**
 * Pure parser for the Gate-A split-record binding intersection (`committed ∩ doppler`).
 * Never throws; emits neutral count-only warning metadata without raw keys or IDs.
 */
export function parseGateABindings(
  rawEnv: string | undefined,
  committedRecordIds: readonly string[],
): ParsedGateABindings {
  if (rawEnv !== undefined && rawEnv.length > MAX_BINDINGS_ENV_CHARS) {
    return emptyBindingsWithWarning(
      "env_too_large",
      "CUSTOMER_GITHUB_APP_BINDINGS exceeds maximum permitted length",
      { length: rawEnv.length, maxLength: MAX_BINDINGS_ENV_CHARS },
    );
  }

  if (rawEnv === undefined || rawEnv.trim() === "") {
    if (committedRecordIds.length === 0) {
      return { byAccountId: new Map(), warnings: [] };
    }
    return emptyBindingsWithWarning(
      "env_missing",
      "CUSTOMER_GITHUB_APP_BINDINGS is unset while Gate-A binding records are committed",
      { committedCount: committedRecordIds.length },
    );
  }

  let parsed: unknown;
  try {
    parsed = JSON.parse(rawEnv);
  } catch {
    return emptyBindingsWithWarning(
      "invalid_json",
      "CUSTOMER_GITHUB_APP_BINDINGS is not valid JSON",
    );
  }

  if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) {
    return emptyBindingsWithWarning(
      "invalid_root_type",
      "CUSTOMER_GITHUB_APP_BINDINGS must be a JSON object",
    );
  }

  const keyInspection = inspectJsonObjectKeys(rawEnv);
  switch (keyInspection) {
    case "ok":
      break;
    case "forbidden_key":
      return emptyBindingsWithWarning(
        "forbidden_key",
        "CUSTOMER_GITHUB_APP_BINDINGS contains a forbidden object key",
      );
    case "duplicate_json_key":
      return emptyBindingsWithWarning(
        "duplicate_json_key",
        "CUSTOMER_GITHUB_APP_BINDINGS contains duplicate JSON keys",
      );
    default: {
      const _exhaustive: never = keyInspection;
      return _exhaustive;
    }
  }

  const committedSet = new Set(committedRecordIds);
  // Safe: `parsed` was narrowed to a non-null, non-array object above; cast avoids
  // `Object.entries(object)` widening values to `any`.
  const topLevelEntries = new Map<string, unknown>(
    Object.entries(parsed as Record<string, unknown>),
  );

  let uncommittedCount = 0;
  for (const key of topLevelEntries.keys()) {
    if (!committedSet.has(key)) uncommittedCount += 1;
  }

  let missingCount = 0;
  let invalidCount = 0;
  const validEntries: Array<{ account_id: number; installation_id?: number }> =
    [];
  for (const recordId of committedRecordIds) {
    if (!topLevelEntries.has(recordId)) {
      missingCount += 1;
      continue;
    }
    const entry = gateABindingEntrySchema.safeParse(
      topLevelEntries.get(recordId),
    );
    if (!entry.success) {
      invalidCount += 1;
      continue;
    }
    validEntries.push(entry.data);
  }

  const warnings: GateABindingConfigWarning[] = [];
  if (uncommittedCount > 0) {
    warnings.push({
      reason: "uncommitted_doppler_keys",
      message:
        "CUSTOMER_GITHUB_APP_BINDINGS contains uncommitted keys that were ignored",
      extra: { reason: "uncommitted_doppler_keys", count: uncommittedCount },
    });
  }
  if (missingCount + invalidCount > 0) {
    warnings.push({
      reason: "invalid_or_missing_entries",
      message:
        "One or more committed Gate-A binding records are missing or invalid in CUSTOMER_GITHUB_APP_BINDINGS",
      extra: {
        reason: "invalid_or_missing_entries",
        missingCount,
        invalidCount,
      },
    });
  }

  const byAccountId = new Map<number, { installationId?: number }>();
  const seenInstallationIds = new Set<number>();
  for (const entry of validEntries) {
    if (DOGFOOD_ACCOUNT_IDS.some((id) => id === entry.account_id)) {
      warnings.push({
        reason: "dogfood_account_collision",
        message: "CUSTOMER_GITHUB_APP_BINDINGS collides with DOGFOOD_ACCOUNT_IDS",
        extra: { reason: "dogfood_account_collision" },
      });
      return { byAccountId: new Map(), warnings };
    }
    if (byAccountId.has(entry.account_id)) {
      warnings.push({
        reason: "duplicate_account_id",
        message:
          "CUSTOMER_GITHUB_APP_BINDINGS contains duplicate account_id across committed records",
        extra: { reason: "duplicate_account_id" },
      });
      return { byAccountId: new Map(), warnings };
    }
    if (entry.installation_id !== undefined) {
      if (seenInstallationIds.has(entry.installation_id)) {
        warnings.push({
          reason: "duplicate_installation_id",
          message:
            "CUSTOMER_GITHUB_APP_BINDINGS contains duplicate installation_id across committed records",
          extra: { reason: "duplicate_installation_id" },
        });
        return { byAccountId: new Map(), warnings };
      }
      seenInstallationIds.add(entry.installation_id);
    }
    byAccountId.set(
      entry.account_id,
      entry.installation_id !== undefined
        ? { installationId: entry.installation_id }
        : {},
    );
  }

  return { byAccountId, warnings };
}

const UNINITIALIZED = Symbol("uninitialized");
let memoizedRawEnv: string | undefined | typeof UNINITIALIZED = UNINITIALIZED;
let memoizedGateA: ParsedGateABindings | null = null;

function getActiveGateABindings(): ParsedGateABindings {
  const rawEnv = process.env.CUSTOMER_GITHUB_APP_BINDINGS;
  if (memoizedRawEnv === rawEnv && memoizedGateA !== null) {
    return memoizedGateA;
  }
  if (memoizedRawEnv !== UNINITIALIZED) {
    cache.clear();
  }
  const parsed = parseGateABindings(rawEnv, GATE_A_CUSTOMER_BINDING_RECORD_IDS);
  memoizedRawEnv = rawEnv;
  memoizedGateA = parsed;
  for (const warning of parsed.warnings) {
    reportSilentFallback(
      { name: "CustomerBindingsConfigError", message: warning.message },
      {
        feature: "github-app",
        op: "customer-bindings-config",
        tags: { reason: warning.reason },
        extra: warning.extra,
        fingerprint: ["github-app", "customer-bindings-config", warning.reason],
        message: warning.message,
      },
    );
  }
  return parsed;
}

/**
 * Read-only snapshot of GitHub account IDs admitted by DOGFOOD_ACCOUNT_IDS or
 * active reviewed Gate-A bindings, plus whether Gate-A config parsing reported
 * a degrading warning (`uncommitted_doppler_keys` is safely ignored).
 */
export interface AllowedCustomerAccountSnapshot {
  readonly accountIds: ReadonlySet<number>;
  readonly configDegraded: boolean;
}

/**
 * Return the current allowed customer GitHub account IDs and whether Gate-A
 * binding configuration parsing reported a degrading warning.
 */
export function getAllowedCustomerAccountSnapshot(): AllowedCustomerAccountSnapshot {
  const activeGateA = getActiveGateABindings();
  const accountIds = new Set<number>(DOGFOOD_ACCOUNT_IDS);
  for (const accountId of activeGateA.byAccountId.keys()) {
    accountIds.add(accountId);
  }
  const configDegraded = activeGateA.warnings.some(
    (w) => w.reason !== "uncommitted_doppler_keys",
  );
  return { accountIds, configDegraded };
}

/**
 * Single encapsulated predicate for whether a (GitHub account ID, installation ID)
 * pair is admitted by either the immutable dogfood set or an active reviewed Gate-A binding.
 */
export function isAllowedCustomerInstallationAccount(
  accountId: number,
  installationId: number,
): boolean {
  if (
    !Number.isSafeInteger(accountId) ||
    accountId <= 0 ||
    !Number.isSafeInteger(installationId) ||
    installationId <= 0
  ) {
    return false;
  }
  // Always evaluate lazily-memoized Gate-A config BEFORE the dogfood return
  // (skips re-parsing when the raw env string is unchanged; 0 Sentry events on
  // clean baseline) so corrupted Doppler JSON surfaces immediately even on
  // dogfood-only traffic.
  const activeGateA = getActiveGateABindings();
  if (DOGFOOD_ACCOUNT_IDS.some((id) => id === accountId)) {
    return true;
  }
  const entry = activeGateA.byAccountId.get(accountId);
  if (!entry) return false;
  if (entry.installationId !== undefined) {
    return entry.installationId === installationId;
  }
  return true;
}

export type CustomerBindingState = "bound" | "unbound" | "unknown";

type CacheableBindingState = Exclude<CustomerBindingState, "unknown">;

const BOUND_TTL_MS = 10 * 60 * 1000;
const UNBOUND_TTL_MS = 60 * 1000;
const LOOKUP_TIMEOUT_MS = 5_000;
// S14: authorization expiry is enforced at read time. Expired numeric-ID entries
// may remain physically until the same-key read or process restart; no size bound.
const cache = new Map<
  number,
  { state: CacheableBindingState; expiresAt: number }
>();
// S14: process-lifetime telemetry dedup only, with no size bound; never an
// authorization cache and never a substitute for the independent lookup above.
const refusedInstallations = new Set<number>();
// Coalesces concurrent lookups for the same installationId without caching
// post-settlement `unknown` states (cleared in `finally`).
const inFlight = new Map<number, Promise<CustomerBindingState>>();

/** @internal Test-only: reset module-level binding cache, in-flight map, refusal dedup, and memoized env state. */
export function _resetCustomerBindingStateForTesting(): void {
  cache.clear();
  refusedInstallations.clear();
  inFlight.clear();
  memoizedRawEnv = UNINITIALIZED;
  memoizedGateA = null;
}

const installationSchema = z.object({
  id: safePositiveInt,
  account: z
    .object({
      id: safePositiveInt,
      login: z.string(),
      type: z.string(),
    })
    .nullable(),
  suspended_at: z.string().nullable().optional(),
});

function remember(
  installationId: number,
  state: CacheableBindingState,
): CustomerBindingState {
  cache.set(installationId, {
    state,
    expiresAt:
      Date.now() + (state === "bound" ? BOUND_TTL_MS : UNBOUND_TTL_MS),
  });
  return state;
}

/**
 * Classify an installation through its own customer-JWT lookup.
 * Unknown transport and upstream states are returned but never cached.
 */
export async function isCustomerInstallationBound(
  installationId: number,
): Promise<CustomerBindingState> {
  if (!Number.isSafeInteger(installationId) || installationId <= 0) {
    return "unknown";
  }
  // Refresh lazily-memoized Gate-A config before reading the binding cache so
  // an env change invalidates stale cached entries before they can be served.
  getActiveGateABindings();
  const cached = cache.get(installationId);
  if (cached && cached.expiresAt > Date.now()) return cached.state;
  if (cached) cache.delete(installationId);

  const pending = inFlight.get(installationId);
  if (pending) return pending;

  const lookupPromise = (async (): Promise<CustomerBindingState> => {
    const jwt = createAppJwt("customer");
    let response: Response;
    try {
      response = await fetch(
        githubEgressUrl(
          `https://api.github.com/app/installations/${installationId}`,
          "github-app",
        ),
        {
          headers: {
            Authorization: `Bearer ${jwt}`,
            Accept: "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
          },
          redirect: "manual",
          signal: AbortSignal.timeout(LOOKUP_TIMEOUT_MS),
        },
      );
    } catch {
      return "unknown";
    }

    if (response.status === 404) {
      await response.body?.cancel().catch(() => {});
      return remember(installationId, "unbound");
    }
    if (response.status !== 200) {
      await response.body?.cancel().catch(() => {});
      return "unknown";
    }

    const parsed = installationSchema.safeParse(
      await response.json().catch(() => null),
    );
    if (
      !parsed.success ||
      parsed.data.id !== installationId ||
      parsed.data.account === null
    ) {
      const reason: "schema_invalid" | "id_mismatch" | "account_null" =
        !parsed.success
          ? "schema_invalid"
          : parsed.data.id !== installationId
            ? "id_mismatch"
            : "account_null";
      reportSilentFallback(null, {
        feature: "github-app",
        op: "installation-parse",
        tags: { reason },
        extra: { installationId, reason },
        message: "Customer installation lookup returned an invalid shape",
      });
      return remember(installationId, "unbound");
    }

    const { account, suspended_at: suspendedAt } = parsed.data;
    if (
      suspendedAt != null ||
      !isAllowedCustomerInstallationAccount(account.id, installationId)
    ) {
      return remember(installationId, "unbound");
    }
    return remember(installationId, "bound");
  })();

  inFlight.set(installationId, lookupPromise);
  try {
    return await lookupPromise;
  } finally {
    if (inFlight.get(installationId) === lookupPromise) {
      inFlight.delete(installationId);
    }
  }
}

/** Keep only bound installations; unknown is refused, reported, and never cached. */
export async function filterBoundInstallationIds(
  installationIds: readonly number[],
): Promise<number[]> {
  const bound = await Promise.all(
    installationIds.map(async (id) => {
      try {
        await assertCustomerInstallationBound(id);
        return true;
      } catch (err) {
        if (isInstallationNotBoundError(err)) return false;
        throw err;
      }
    }),
  );
  return installationIds.filter((_, index) => bound[index]);
}

/** Refuse every state other than bound, mirroring the refusal once per process. */
export async function assertCustomerInstallationBound(
  installationId: number,
): Promise<void> {
  const state = await isCustomerInstallationBound(installationId);
  if (state === "bound") return;

  const error = new InstallationNotBoundError(installationId);
  if (!refusedInstallations.has(installationId)) {
    refusedInstallations.add(installationId);
    reportSilentFallback(
      { name: error.name, message: error.message },
      {
        feature: "github-app",
        op: "customer-installation-not-bound",
        extra: { installationId, state },
        message: "Customer installation binding refused",
      },
    );
  }
  throw error;
}
