/**
 * Non-secret constrained server-owned atomic versioned model-config writer
 * for Stage-1 PR B (CTO T2 / W04 / Guard 2 / #14404).
 *
 * Security & boundary invariants:
 * - Writes ONLY approved provider/model/baseUrl/routing/managedPluginPolicy shape.
 * - Rejects secrets, fixture models, cross-provider model prefixes, empty model
 *   suffixes, URL query/fragment smuggling, unapproved egress hosts, relative or
 *   traversing plugin paths, invalid SHA-256 digests, tenant-writable overrides,
 *   saved accounts, extra plugins, discovery substitution, and default fallback.
 * - Enforces realpath & symlink-free containment from `tenantBase` through
 *   `tenantRoot` and every segment of `configDir` down to `opencode.json`.
 * - Performs atomic temp-file (`O_NOFOLLOW`) + `fchmod(0600)` + `fsync` + rename
 *   + parent-dir `fsync` (`O_DIRECTORY | O_NOFOLLOW`); cleans up temp on failure.
 * - Strictly parses persisted JSON with null-prototype objects (blocking
 *   `__proto__` smuggling), duplicate-key rejection at any depth, size/depth
 *   bounds, and strict canonical equality (no silent re-normalization before
 *   digest verification).
 * - Records synthetic broker-plugin SHA-256 digest/integrity schema only in PR B
 *   (actual packed plugin digest integration belongs to PR C / W08).
 */

import { createHash, randomBytes } from "node:crypto";
import {
  closeSync,
  constants,
  fchmodSync,
  fstatSync,
  fsyncSync,
  lstatSync,
  openSync,
  readFileSync,
  realpathSync,
  renameSync,
  unlinkSync,
  writeSync,
} from "node:fs";
import { isAbsolute, join, normalize, relative, resolve, sep } from "node:path";
import {
  assertOpencodeEndpoint,
  assertOpencodeTestEnvironment,
  isFixtureOpencodeModelId,
  normalizeOpencodeProviderId,
  opencodeError,
} from "./opencode-route-config";

export const OPENCODE_MODEL_CONFIG_FILENAME = "opencode.json" as const;
export const OPENCODE_MODEL_CONFIG_SCHEMA_VERSION = "opencode.model-config.v1" as const;

const SHA256_HEX_RE = /^[0-9a-f]{64}$/;
const MAX_CONFIG_FILE_BYTES = 64 * 1024;
const MAX_JSON_DEPTH = 16;

function hasAsciiControlOrWhitespace(value: string): boolean {
  for (let i = 0; i < value.length; i += 1) {
    const code = value.charCodeAt(i);
    if (code <= 0x20 || code === 0x7f) return true;
  }
  return false;
}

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

export interface OpencodeModelConfigRoots {
  readonly tenantBase: string;
  readonly tenantRoot: string;
  readonly configDir: string;
}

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
  /** Test-only hook invoked after temp write+fsync and before atomic rename (gated by assertOpencodeTestEnvironment). */
  readonly beforeRename?: (tmpPath: string, targetPath: string) => void;
}

function invalid(message: string): never {
  throw opencodeError(message, "opencode_model_config_invalid");
}

function containmentFailed(message: string): never {
  throw opencodeError(message, "opencode_model_config_containment_failed");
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
  if (normalize(absolutePath) !== absolutePath) {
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
  if (!routeId || hasAsciiControlOrWhitespace(routeId)) {
    invalid("routeId must be a non-empty identifier without whitespace or control characters");
  }

  const providerId = typeof input.providerId === "string" ? normalizeOpencodeProviderId(input.providerId) : "";
  if (!providerId || hasAsciiControlOrWhitespace(providerId)) {
    invalid("providerId must be a non-empty identifier without whitespace or control characters");
  }

  const modelId = typeof input.modelId === "string" ? input.modelId.trim() : "";
  if (!modelId || hasAsciiControlOrWhitespace(modelId) || isFixtureOpencodeModelId(modelId)) {
    invalid("modelId must be a non-empty non-fixture model identifier");
  }
  const slashIdx = modelId.indexOf("/");
  if (slashIdx <= 0 || modelId.slice(slashIdx + 1).trim().length === 0) {
    invalid("modelId must carry a non-empty provider/model identifier");
  }
  const modelProviderPrefix = normalizeOpencodeProviderId(modelId.slice(0, slashIdx));
  if (modelProviderPrefix !== providerId) {
    invalid("modelId provider prefix must match providerId");
  }

  if (!Array.isArray(input.allowedHosts) || input.allowedHosts.length === 0) {
    invalid("allowedHosts must be a non-empty allowlist");
  }
  const validatedBaseUrl = assertOpencodeEndpoint(input.baseUrl, input.allowedHosts);
  const parsedUrl = new URL(validatedBaseUrl);
  if (parsedUrl.search || parsedUrl.hash) {
    invalid("baseUrl must not include query parameters or fragments");
  }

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

function assertNoUnpairedSurrogates(value: string): void {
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
}

function canonicalizeValue(value: unknown): string {
  if (typeof value === "boolean") return JSON.stringify(value);
  if (typeof value === "string") {
    assertNoUnpairedSurrogates(value);
    return JSON.stringify(value);
  }
  if (value !== null && typeof value === "object" && !Array.isArray(value)) {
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
 * Strict JSON parser with null-prototype objects (blocks `__proto__` smuggling),
 * duplicate-key rejection at any nesting depth, depth cap, and typed error
 * wrapping (never leaks raw `SyntaxError` or `RangeError`).
 */
function parseJsonRejectingDuplicateKeys(raw: string): unknown {
  let i = 0;
  const len = raw.length;
  const numberRe = /-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/y;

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
        try {
          return JSON.parse(raw.slice(start, i)) as string;
        } catch {
          invalid("invalid JSON string literal");
        }
      }
      i += 1;
    }
    invalid("unterminated JSON string");
  };

  const parseValue = (depth: number): unknown => {
    if (depth > MAX_JSON_DEPTH) invalid("JSON nesting depth exceeded");
    skipWs();
    if (i >= len) invalid("unexpected end of JSON");
    const ch = raw[i];
    if (ch === "{") {
      i += 1;
      skipWs();
      // Null-prototype object + defineProperty so "__proto__" is a normal own key rejected by assertExactKeys.
      const obj = Object.create(null) as Record<string, unknown>;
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
        const val = parseValue(depth + 1);
        Object.defineProperty(obj, key, {
          value: val,
          enumerable: true,
          writable: true,
          configurable: true,
        });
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
        arr.push(parseValue(depth + 1));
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
    if (raw.startsWith("true", i)) { i += 4; return true; }
    if (raw.startsWith("false", i)) { i += 5; return false; }
    if (raw.startsWith("null", i)) { i += 4; return null; }
    numberRe.lastIndex = i;
    const numMatch = numberRe.exec(raw);
    if (numMatch) {
      i = numberRe.lastIndex;
      const n = Number(numMatch[0]);
      if (!Number.isFinite(n) || Object.is(n, -0)) invalid("invalid numeric literal");
      return n;
    }
    invalid("unexpected token in JSON");
  };

  const result = parseValue(0);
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
  const built = buildOpencodeModelConfig({
    routeId: doc.routeId as string,
    providerId: doc.providerId as string,
    modelId: doc.modelId as string,
    baseUrl,
    allowedHosts: [host],
    managedPlugin: plugin,
  });

  // Strict canonical equality: persisted on-disk strings must never be silently
  // trimmed, lowercased, or URL-rewritten before digest verification.
  if (
    doc.routeId !== built.routeId ||
    doc.providerId !== built.providerId ||
    doc.modelId !== built.modelId ||
    doc.baseUrl !== built.baseUrl
  ) {
    invalid("persisted model config fields are non-canonical");
  }

  return built;
}

function assertConfigDirContained(roots: OpencodeModelConfigRoots): { configDirReal: string; targetPath: string } {
  const lexicalBase = resolve(roots.tenantBase);
  const lexicalRoot = resolve(roots.tenantRoot);
  const lexicalDir = resolve(roots.configDir);

  if (lexicalRoot === lexicalBase || !lexicalRoot.startsWith(lexicalBase + sep)) {
    containmentFailed("opencode tenantRoot escapes tenantBase");
  }
  if (lexicalDir === lexicalRoot || !lexicalDir.startsWith(lexicalRoot + sep)) {
    containmentFailed("opencode model-config directory escapes tenantRoot");
  }

  let baseReal: string;
  let rootReal: string;
  let dirReal: string;
  try {
    baseReal = realpathSync(lexicalBase);
    const rootLstat = lstatSync(lexicalRoot);
    if (rootLstat.isSymbolicLink() || !rootLstat.isDirectory()) {
      containmentFailed("opencode tenantRoot must be a real directory, not a symlink");
    }
    rootReal = realpathSync(lexicalRoot);
  } catch (err) {
    if ((err as { code?: string })?.code === "opencode_model_config_containment_failed") throw err;
    containmentFailed("opencode tenantRoot is missing or unresolvable");
  }
  if (rootReal === baseReal || !rootReal.startsWith(baseReal + sep)) {
    containmentFailed("opencode tenantRoot realpath escapes tenantBase");
  }

  // Walk every path segment from tenantRoot down to configDir rejecting any symlink (even intra-tenantRoot).
  const relSegments = relative(lexicalRoot, lexicalDir).split(sep).filter(Boolean);
  let cur = lexicalRoot;
  for (const seg of relSegments) {
    cur = join(cur, seg);
    let segStat;
    try {
      segStat = lstatSync(cur);
    } catch {
      containmentFailed("opencode model-config directory is missing or unresolvable");
    }
    if (segStat.isSymbolicLink() || !segStat.isDirectory()) {
      containmentFailed("opencode model-config directory path must not traverse symlinks");
    }
  }

  try {
    dirReal = realpathSync(lexicalDir);
  } catch {
    containmentFailed("opencode model-config directory is missing or unresolvable");
  }
  if (dirReal === rootReal || !dirReal.startsWith(rootReal + sep)) {
    containmentFailed("opencode model-config directory realpath escapes tenantRoot");
  }

  const targetPath = join(dirReal, OPENCODE_MODEL_CONFIG_FILENAME);
  try {
    const st = lstatSync(targetPath);
    if (st.isSymbolicLink() || !st.isFile()) {
      containmentFailed("opencode model-config target must not be a symlink or non-regular file");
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
    const flags = constants.O_RDONLY | (constants.O_DIRECTORY ?? 0) | (constants.O_NOFOLLOW ?? 0);
    fd = openSync(dirPath, flags);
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
  roots: OpencodeModelConfigRoots,
  input: OpencodeModelConfigInput,
  options: OpencodeModelConfigWriteOptions = {},
): OpencodeModelConfigWriteResult {
  if (options.beforeRename !== undefined) {
    assertOpencodeTestEnvironment();
  }
  const config = buildOpencodeModelConfig(input);
  const configDigest = computeOpencodeModelConfigDigest(config);
  const { configDirReal, targetPath } = assertConfigDirContained(roots);
  const payload = `${canonicalizeValue(config)}\n`;
  const tmpPath = join(configDirReal, `.${OPENCODE_MODEL_CONFIG_FILENAME}.tmp.${randomBytes(8).toString("hex")}`);

  let fd: number | undefined;
  let tmpCreated = false;
  try {
    const openFlags =
      constants.O_CREAT | constants.O_EXCL | constants.O_WRONLY | (constants.O_NOFOLLOW ?? 0);
    fd = openSync(tmpPath, openFlags, 0o600);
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
 * Reads via O_NOFOLLOW fd, strictly parses (rejecting duplicate keys, `__proto__`
 * smuggling, non-canonical fields, and schema drift), and verifies the on-disk
 * model config against `expectedDigest`.
 */
export function verifyOpencodeModelConfigFile(
  roots: OpencodeModelConfigRoots,
  expectedDigest: string,
): { readonly ok: true; readonly config: OpencodeModelConfigDocument; readonly configDigest: string } {
  if (!SHA256_HEX_RE.test(expectedDigest)) {
    invalid("expectedDigest must be a 64-character lowercase hex SHA-256 digest");
  }
  const { targetPath } = assertConfigDirContained(roots);
  let fd: number | undefined;
  let raw: string;
  try {
    fd = openSync(targetPath, constants.O_RDONLY | (constants.O_NOFOLLOW ?? 0));
    const st = fstatSync(fd);
    if (!st.isFile()) {
      containmentFailed("opencode model-config target is not a regular file");
    }
    if (st.size > MAX_CONFIG_FILE_BYTES) {
      invalid("opencode model-config file exceeds maximum size");
    }
    raw = readFileSync(fd, "utf8");
  } catch (err) {
    const code = (err as { code?: string })?.code;
    if (code === "opencode_model_config_containment_failed" || code === "opencode_model_config_invalid") {
      throw err;
    }
    if (code === "ELOOP") {
      containmentFailed("opencode model-config target must not be a symlink");
    }
    invalid(`opencode model-config file unreadable: ${err instanceof Error ? err.message : String(err)}`);
  } finally {
    if (fd !== undefined) {
      try { closeSync(fd); } catch { /* ignore */ }
    }
  }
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
