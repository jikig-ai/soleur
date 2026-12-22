/**
 * Non-secret constrained server-owned atomic versioned model-config writer
 * for Stage-1 PR B (CTO T2 / W04 / Guard 2 / #14404).
 *
 * Security & boundary invariants:
 * - Writes ONLY approved provider/model/baseUrl/routing/managedPluginPolicy shape.
 * - Rejects secrets, fixture models, cross-provider model prefixes, unapproved
 *   egress hosts, relative/traversing plugin paths, invalid SHA-256 digests,
 *   tenant-writable overrides, saved accounts, extra plugins, discovery
 *   substitution, and default-model fallback.
 * - Enforces realpath containment strictly inside `roots.tenantRoot` and refuses
 *   symlinks at `configDir` or target `opencode.json`.
 * - Performs atomic temp-file + fsync + mode 0600 + rename + parent-dir fsync;
 *   on rename failure cleans up the temp file and leaves any prior file intact.
 * - Records synthetic broker-plugin SHA-256 digest/integrity schema only in PR B
 *   (actual packed plugin digest integration belongs to PR C / W08).
 */

import { createHash, randomBytes } from "node:crypto";
import {
  closeSync,
  constants,
  fchmodSync,
  fsyncSync,
  lstatSync,
  openSync,
  readFileSync,
  realpathSync,
  renameSync,
  unlinkSync,
  writeSync,
} from "node:fs";
import { isAbsolute, join, normalize, resolve, sep } from "node:path";
import type { OpencodeTenantRoots } from "./opencode-launcher";
import {
  assertOpencodeEndpoint,
  isFixtureOpencodeModelId,
  normalizeOpencodeProviderId,
  opencodeError,
} from "./opencode-route-config";

export const OPENCODE_MODEL_CONFIG_FILENAME = "opencode.json" as const;
export const OPENCODE_MODEL_CONFIG_SCHEMA_VERSION = "opencode.model-config.v1" as const;

const SHA256_HEX_RE = /^[0-9a-f]{64}$/;
const ALLOWED_INPUT_KEYS = new Set([
  "routeId",
  "providerId",
  "modelId",
  "baseUrl",
  "allowedHosts",
  "managedPlugin",
]);
const ALLOWED_PLUGIN_INPUT_KEYS = new Set(["absolutePath", "sha256", "synthetic"]);
const ALLOWED_CONFIG_KEYS = new Set([
  "schemaVersion",
  "routeId",
  "providerId",
  "modelId",
  "baseUrl",
  "routing",
  "savedAccounts",
  "tenantWritable",
  "managedPluginPolicy",
]);
const ALLOWED_ROUTING_KEYS = new Set([
  "allowFallbacks",
  "autoRouter",
  "discoverySubstitution",
  "defaultModelFallback",
]);
const ALLOWED_POLICY_KEYS = new Set([
  "mode",
  "allowedPlugin",
  "allowOtherPlugins",
  "allowProjectPlugins",
  "allowNpmProviders",
]);

export interface OpencodeManagedPluginSpec {
  readonly absolutePath: string;
  readonly sha256: string;
  readonly synthetic: true;
}

export interface OpencodeModelConfigInput {
  readonly routeId: string;
  readonly providerId: string;
  readonly modelId: string;
  readonly baseUrl: string;
  readonly allowedHosts: readonly string[];
  readonly managedPlugin: OpencodeManagedPluginSpec;
}

export interface OpencodeModelConfigDocument {
  readonly schemaVersion: typeof OPENCODE_MODEL_CONFIG_SCHEMA_VERSION;
  readonly routeId: string;
  readonly providerId: string;
  readonly modelId: string;
  readonly baseUrl: string;
  readonly routing: {
    readonly allowFallbacks: false;
    readonly autoRouter: false;
    readonly discoverySubstitution: false;
    readonly defaultModelFallback: false;
  };
  readonly savedAccounts: false;
  readonly tenantWritable: false;
  readonly managedPluginPolicy: {
    readonly mode: "pinned-only";
    readonly allowedPlugin: {
      readonly absolutePath: string;
      readonly sha256: string;
      readonly synthetic: true;
    };
    readonly allowOtherPlugins: false;
    readonly allowProjectPlugins: false;
    readonly allowNpmProviders: false;
  };
}

export interface OpencodeModelConfigWriteResult {
  readonly path: string;
  readonly config: OpencodeModelConfigDocument;
  readonly configDigest: string;
}

export interface OpencodeModelConfigWriteOptions {
  /** Hook invoked after temp write+fsync and immediately before atomic rename (failure-injection testing). */
  readonly beforeRename?: (tmpPath: string, targetPath: string) => void;
}

function invalid(message: string): never {
  throw opencodeError(message, "opencode_model_config_invalid");
}

function assertExactKeys(obj: Record<string, unknown>, allowed: ReadonlySet<string>, label: string): void {
  for (const key of Object.keys(obj)) {
    if (!allowed.has(key)) {
      invalid(`unexpected field "${key}" in ${label}`);
    }
  }
}

function validateManagedPlugin(raw: unknown): OpencodeManagedPluginSpec {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    invalid("managedPlugin must be an object");
  }
  const obj = raw as Record<string, unknown>;
  assertExactKeys(obj, ALLOWED_PLUGIN_INPUT_KEYS, "managedPlugin");
  const { absolutePath, sha256, synthetic } = obj;
  if (typeof absolutePath !== "string" || !isAbsolute(absolutePath) || absolutePath.includes("\0")) {
    invalid("managedPlugin.absolutePath must be an absolute path");
  }
  const normalized = normalize(absolutePath);
  if (normalized !== absolutePath || absolutePath.split("/").includes("..")) {
    invalid("managedPlugin.absolutePath must be normalized without traversal");
  }
  if (typeof sha256 !== "string" || !SHA256_HEX_RE.test(sha256)) {
    invalid("managedPlugin.sha256 must be a 64-character lowercase hex SHA-256 digest");
  }
  if (synthetic !== true) {
    invalid("PR B managedPlugin schema permits synthetic=true only");
  }
  return Object.freeze({ absolutePath, sha256, synthetic: true as const });
}

/**
 * Builds and deeply freezes a validated non-secret OpenCode model config document.
 */
export function buildOpencodeModelConfig(input: OpencodeModelConfigInput): OpencodeModelConfigDocument {
  if (!input || typeof input !== "object" || Array.isArray(input)) {
    invalid("model config input must be an object");
  }
  assertExactKeys(input as unknown as Record<string, unknown>, ALLOWED_INPUT_KEYS, "OpencodeModelConfigInput");

  const routeId = typeof input.routeId === "string" ? input.routeId.trim() : "";
  if (!routeId) invalid("routeId must be a non-empty string");

  const providerId = typeof input.providerId === "string" ? normalizeOpencodeProviderId(input.providerId) : "";
  if (!providerId) invalid("providerId must be a non-empty string");

  const modelId = typeof input.modelId === "string" ? input.modelId.trim() : "";
  if (!modelId || isFixtureOpencodeModelId(modelId)) {
    invalid("modelId must be a non-empty non-fixture model identifier");
  }
  const slashIdx = modelId.indexOf("/");
  if (slashIdx <= 0) invalid("modelId must carry a provider/model prefix");
  const modelProviderPrefix = normalizeOpencodeProviderId(modelId.slice(0, slashIdx));
  if (modelProviderPrefix !== providerId) {
    invalid("modelId provider prefix must match providerId");
  }

  if (!Array.isArray(input.allowedHosts) || input.allowedHosts.length === 0) {
    invalid("allowedHosts must be a non-empty allowlist");
  }
  const validatedBaseUrl = assertOpencodeEndpoint(input.baseUrl, input.allowedHosts);
  const plugin = validateManagedPlugin(input.managedPlugin);

  return Object.freeze({
    schemaVersion: OPENCODE_MODEL_CONFIG_SCHEMA_VERSION,
    routeId,
    providerId,
    modelId,
    baseUrl: validatedBaseUrl,
    routing: Object.freeze({
      allowFallbacks: false as const,
      autoRouter: false as const,
      discoverySubstitution: false as const,
      defaultModelFallback: false as const,
    }),
    savedAccounts: false as const,
    tenantWritable: false as const,
    managedPluginPolicy: Object.freeze({
      mode: "pinned-only" as const,
      allowedPlugin: plugin,
      allowOtherPlugins: false as const,
      allowProjectPlugins: false as const,
      allowNpmProviders: false as const,
    }),
  });
}

function canonicalizeValue(value: unknown): string {
  if (value === null || typeof value === "boolean") return JSON.stringify(value);
  if (typeof value === "number") {
    if (!Number.isFinite(value) || Object.is(value, -0)) {
      invalid("non-finite number or -0 forbidden in canonical model config");
    }
    return JSON.stringify(value);
  }
  if (typeof value === "string") {
    for (let i = 0; i < value.length; i++) {
      const code = value.charCodeAt(i);
      if (code >= 0xd800 && code <= 0xdbff) {
        const next = value.charCodeAt(i + 1);
        if (!(next >= 0xdc00 && next <= 0xdfff)) invalid("unpaired high surrogate forbidden");
        i += 1;
      } else if (code >= 0xdc00 && code <= 0xdfff) {
        invalid("unpaired low surrogate forbidden");
      }
    }
    return JSON.stringify(value);
  }
  if (Array.isArray(value)) {
    return `[${value.map((item) => canonicalizeValue(item)).join(",")}]`;
  }
  if (typeof value === "object") {
    const record = value as Record<string, unknown>;
    const keys = Object.keys(record).sort();
    const parts = keys.map((k) => `${canonicalizeValue(k)}:${canonicalizeValue(record[k])}`);
    return `{${parts.join(",")}}`;
  }
  invalid("unsupported value type in canonical model config");
}

/**
 * Computes a domain-separated canonical SHA-256 hex digest over a model-config document.
 */
export function computeOpencodeModelConfigDigest(doc: OpencodeModelConfigDocument): string {
  const canonical = canonicalizeValue(doc);
  return createHash("sha256")
    .update(`${OPENCODE_MODEL_CONFIG_SCHEMA_VERSION}\n${canonical}`, "utf8")
    .digest("hex");
}

/**
 * Strict JSON parser that rejects duplicate object keys at any nesting depth
 * before standard JSON.parse would silently drop earlier keys (Guard 2).
 */
function parseJsonRejectingDuplicateKeys(raw: string): unknown {
  let i = 0;
  const len = raw.length;

  const skipWs = () => {
    while (i < len && (raw[i] === " " || raw[i] === "\t" || raw[i] === "\n" || raw[i] === "\r")) {
      i += 1;
    }
  };

  const parseString = (): string => {
    if (raw[i] !== '"') invalid("expected JSON string");
    const start = i;
    i += 1;
    while (i < len) {
      const ch = raw[i];
      if (ch === "\\") {
        i += 2;
        continue;
      }
      if (ch === '"') {
        i += 1;
        return JSON.parse(raw.slice(start, i)) as string;
      }
      i += 1;
    }
    invalid("unterminated JSON string");
  };

  const parseValue = (): unknown => {
    skipWs();
    if (i >= len) invalid("unexpected end of JSON");
    const ch = raw[i];
    if (ch === "{") {
      i += 1;
      skipWs();
      const obj: Record<string, unknown> = {};
      const seen = new Set<string>();
      if (raw[i] === "}") {
        i += 1;
        return obj;
      }
      while (true) {
        skipWs();
        const key = parseString();
        if (seen.has(key)) invalid(`duplicate JSON key "${key}"`);
        seen.add(key);
        skipWs();
        if (raw[i] !== ":") invalid("expected ':' after object key");
        i += 1;
        obj[key] = parseValue();
        skipWs();
        if (raw[i] === ",") {
          i += 1;
          continue;
        }
        if (raw[i] === "}") {
          i += 1;
          return obj;
        }
        invalid("expected ',' or '}' in JSON object");
      }
    }
    if (ch === "[") {
      i += 1;
      skipWs();
      const arr: unknown[] = [];
      if (raw[i] === "]") {
        i += 1;
        return arr;
      }
      while (true) {
        arr.push(parseValue());
        skipWs();
        if (raw[i] === ",") {
          i += 1;
          continue;
        }
        if (raw[i] === "]") {
          i += 1;
          return arr;
        }
        invalid("expected ',' or ']' in JSON array");
      }
    }
    if (ch === '"') return parseString();
    const rest = raw.slice(i);
    if (rest.startsWith("true")) { i += 4; return true; }
    if (rest.startsWith("false")) { i += 5; return false; }
    if (rest.startsWith("null")) { i += 4; return null; }
    const numMatch = /^-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/.exec(rest);
    if (numMatch) {
      i += numMatch[0].length;
      const n = Number(numMatch[0]);
      if (!Number.isFinite(n) || Object.is(n, -0)) invalid("invalid numeric literal");
      return n;
    }
    invalid("unexpected token in JSON");
  };

  const result = parseValue();
  skipWs();
  if (i !== len) invalid("trailing tokens in JSON");
  return result;
}

function validateParsedConfigDocument(raw: unknown): OpencodeModelConfigDocument {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    invalid("parsed model config must be a JSON object");
  }
  const doc = raw as Record<string, unknown>;
  assertExactKeys(doc, ALLOWED_CONFIG_KEYS, "OpencodeModelConfigDocument");
  if (doc.schemaVersion !== OPENCODE_MODEL_CONFIG_SCHEMA_VERSION) {
    invalid("unsupported model config schemaVersion");
  }
  if (doc.savedAccounts !== false) invalid("savedAccounts must be false");
  if (doc.tenantWritable !== false) invalid("tenantWritable must be false");

  if (!doc.routing || typeof doc.routing !== "object" || Array.isArray(doc.routing)) {
    invalid("routing block missing or invalid");
  }
  const routing = doc.routing as Record<string, unknown>;
  assertExactKeys(routing, ALLOWED_ROUTING_KEYS, "routing");
  if (
    routing.allowFallbacks !== false ||
    routing.autoRouter !== false ||
    routing.discoverySubstitution !== false ||
    routing.defaultModelFallback !== false
  ) {
    invalid("routing fallbacks/autoRouter/discovery/defaultFallback must all be false");
  }

  if (!doc.managedPluginPolicy || typeof doc.managedPluginPolicy !== "object" || Array.isArray(doc.managedPluginPolicy)) {
    invalid("managedPluginPolicy missing or invalid");
  }
  const policy = doc.managedPluginPolicy as Record<string, unknown>;
  assertExactKeys(policy, ALLOWED_POLICY_KEYS, "managedPluginPolicy");
  if (
    policy.mode !== "pinned-only" ||
    policy.allowOtherPlugins !== false ||
    policy.allowProjectPlugins !== false ||
    policy.allowNpmProviders !== false
  ) {
    invalid("managedPluginPolicy must remain pinned-only with all alternate plugins/providers disabled");
  }

  const plugin = validateManagedPlugin(policy.allowedPlugin);
  const baseUrl = typeof doc.baseUrl === "string" ? doc.baseUrl : "";
  let host: string;
  try {
    host = new URL(baseUrl).hostname.toLowerCase();
  } catch {
    invalid("invalid baseUrl in persisted model config");
  }
  return buildOpencodeModelConfig({
    routeId: doc.routeId as string,
    providerId: doc.providerId as string,
    modelId: doc.modelId as string,
    baseUrl,
    allowedHosts: [host],
    managedPlugin: plugin,
  });
}

function assertConfigDirContained(roots: OpencodeTenantRoots): { configDirReal: string; targetPath: string } {
  const lexicalRoot = resolve(roots.tenantRoot);
  const lexicalDir = resolve(roots.configDir);
  if (lexicalDir === lexicalRoot || !lexicalDir.startsWith(lexicalRoot + sep)) {
    throw opencodeError(
      "opencode model-config directory escapes tenantRoot",
      "opencode_model_config_containment_failed",
    );
  }
  let rootReal: string;
  let dirReal: string;
  try {
    rootReal = realpathSync(lexicalRoot);
    dirReal = realpathSync(lexicalDir);
  } catch {
    throw opencodeError(
      "opencode model-config directory is missing or unresolvable",
      "opencode_model_config_containment_failed",
    );
  }
  if (dirReal === rootReal || !dirReal.startsWith(rootReal + sep)) {
    throw opencodeError(
      "opencode model-config directory realpath escapes tenantRoot",
      "opencode_model_config_containment_failed",
    );
  }
  const targetPath = join(dirReal, OPENCODE_MODEL_CONFIG_FILENAME);
  try {
    const st = lstatSync(targetPath);
    if (st.isSymbolicLink() || !st.isFile()) {
      throw opencodeError(
        "opencode model-config target must not be a symlink or non-regular file",
        "opencode_model_config_containment_failed",
      );
    }
  } catch (err) {
    if ((err as NodeJS.ErrnoException)?.code !== "ENOENT") {
      throw err;
    }
  }
  return { configDirReal: dirReal, targetPath };
}

function fsyncDirectoryBestEffort(dirPath: string): void {
  let fd: number | undefined;
  try {
    fd = openSync(dirPath, constants.O_RDONLY);
    fsyncSync(fd);
  } catch {
    // Some filesystems disallow directory fsync on O_RDONLY; file fsync already succeeded.
  } finally {
    if (fd !== undefined) {
      try { closeSync(fd); } catch { /* ignore */ }
    }
  }
}

/**
 * Atomically writes the constrained non-secret `opencode.json` model config
 * inside `roots.configDir` with mode `0600` and returns its canonical digest.
 */
export function writeOpencodeModelConfig(
  roots: OpencodeTenantRoots,
  input: OpencodeModelConfigInput,
  options: OpencodeModelConfigWriteOptions = {},
): OpencodeModelConfigWriteResult {
  const config = buildOpencodeModelConfig(input);
  const configDigest = computeOpencodeModelConfigDigest(config);
  const { configDirReal, targetPath } = assertConfigDirContained(roots);
  const payload = `${canonicalizeValue(config)}\n`;
  const tmpPath = join(configDirReal, `.${OPENCODE_MODEL_CONFIG_FILENAME}.tmp.${randomBytes(8).toString("hex")}`);

  let fd: number | undefined;
  let tmpCreated = false;
  try {
    fd = openSync(tmpPath, constants.O_CREAT | constants.O_EXCL | constants.O_WRONLY, 0o600);
    tmpCreated = true;
    const buf = Buffer.from(payload, "utf8");
    let offset = 0;
    while (offset < buf.length) {
      offset += writeSync(fd, buf, offset, buf.length - offset);
    }
    fchmodSync(fd, 0o600);
    fsyncSync(fd);
    closeSync(fd);
    fd = undefined;

    options.beforeRename?.(tmpPath, targetPath);
    renameSync(tmpPath, targetPath);
    tmpCreated = false;
    fsyncDirectoryBestEffort(configDirReal);
  } catch (err) {
    if (fd !== undefined) {
      try { closeSync(fd); } catch { /* ignore */ }
    }
    if (tmpCreated) {
      try { unlinkSync(tmpPath); } catch { /* ignore */ }
    }
    throw opencodeError(
      `failed to atomically write opencode model config: ${err instanceof Error ? err.message : String(err)}`,
      "opencode_model_config_write_failed",
    );
  }

  return { path: targetPath, config, configDigest };
}

/**
 * Reads, strictly parses (rejecting duplicate keys and schema drift), and verifies
 * the on-disk model config against `expectedDigest`.
 */
export function verifyOpencodeModelConfigFile(
  roots: OpencodeTenantRoots,
  expectedDigest: string,
): { readonly ok: true; readonly config: OpencodeModelConfigDocument; readonly configDigest: string } {
  if (!SHA256_HEX_RE.test(expectedDigest)) {
    invalid("expectedDigest must be a 64-character lowercase hex SHA-256 digest");
  }
  const { targetPath } = assertConfigDirContained(roots);
  const raw = readFileSync(targetPath, "utf8");
  const parsed = parseJsonRejectingDuplicateKeys(raw);
  const config = validateParsedConfigDocument(parsed);
  const actualDigest = computeOpencodeModelConfigDigest(config);
  if (actualDigest !== expectedDigest) {
    throw opencodeError(
      "opencode model config digest does not match expected approval bundle",
      "opencode_model_config_digest_mismatch",
    );
  }
  return { ok: true, config, configDigest: actualDigest };
}
