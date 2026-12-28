#!/usr/bin/env node
/**
 * Fail-closed upstream release gate for `@soleur/dsh` npm publication (Guard 1, ADR-357).
 *
 * Queries `https://registry.npmjs.org/@deepseek-ai%2fdsh` (`dist-tags.latest`) and unlocks
 * (`ready=true`) ONLY when upstream reaches a stable SemVer release `>= 1.0.0` (zero prerelease
 * or build-metadata suffix). Runs on pure Node 24/26 ESM with zero external dependencies.
 *
 * @module plugins/soleur/scripts/dsh-release-gate
 */

import { closeSync, constants as fsConstants, fstatSync, openSync, writeSync } from "node:fs";
import { resolve } from "node:path";

/** Hardcoded upstream packument URL (never env-overridable). */
export const UPSTREAM_DSH_PACKUMENT_URL = "https://registry.npmjs.org/@deepseek-ai%2fdsh";

/** Exact stable SemVer `major >= 1` pattern (rejects `0.x`, prereleases, and build metadata). */
export const STABLE_RELEASE_RE = /^([1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;

/** Strict SemVer 2.0.0 pattern used to distinguish valid `< 1.0.0` / prereleases from malformed strings. */
const SEMVER_2_0_0_RE =
  /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*)(?:\.(?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*))*))?(?:\+([0-9a-zA-Z-]+(?:\.[0-9a-zA-Z-]+)*))?$/;

/** Maximum npm packument response size accepted before failing closed (16 MiB). */
export const MAX_PACKUMENT_BYTES = 16 * 1024 * 1024;

const MAX_VERSION_LEN = 128;
const DEFAULT_TIMEOUT_MS = 15_000;
const DEFAULT_MAX_ATTEMPTS = 3;
const DEFAULT_RETRY_DELAY_MS = 1_000;

class NonRetryablePackumentError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "NonRetryablePackumentError";
  }
}

/** Minimal structural reader for streaming fetch bodies. */
export interface FetchBodyReaderLike {
  read(): Promise<{ readonly done: boolean; readonly value?: Uint8Array }>;
  cancel?(): Promise<unknown>;
}

/** Minimal structural response shape accepted by {@link fetchNpmPackument}. */
export interface FetchResponseLike {
  readonly status: number;
  readonly headers?: { get(name: string): string | null };
  text(): Promise<string>;
  readonly body?: {
    cancel(): Promise<unknown>;
    getReader?: () => FetchBodyReaderLike;
  } | null;
}

/** Minimal structural fetch function accepted by {@link fetchNpmPackument}. */
export type FetchLike = (
  url: string,
  init?: {
    readonly headers?: Readonly<Record<string, string>>;
    readonly signal?: AbortSignal;
    readonly redirect?: "error";
  },
) => Promise<FetchResponseLike>;

/** Options controlling bounded retries, timeouts, and size caps in {@link fetchNpmPackument}. */
export interface FetchPackumentOptions {
  readonly fetchImpl?: FetchLike;
  readonly timeoutMs?: number;
  readonly maxAttempts?: number;
  readonly retryDelayMs?: number;
  readonly maxBytes?: number;
}

/** Discriminated result returned by {@link fetchNpmPackument}. */
export type PackumentFetchResult =
  | { readonly kind: "ok"; readonly body: unknown }
  | { readonly kind: "not-found" }
  | { readonly kind: "error"; readonly reason: string };

/** Discriminated result returned by {@link evaluateUpstreamVersion}. */
export type UpstreamVersionResult =
  | { readonly kind: "ready"; readonly version: string }
  | { readonly kind: "hold-pre-1.0"; readonly version: string }
  | { readonly kind: "invalid"; readonly reason: string };

/** Discriminated result returned by {@link fetchUpstreamDshVersion}. */
export type UpstreamVersionFetchResult =
  | { readonly kind: "ok"; readonly version: string }
  | { readonly kind: "error"; readonly reason: string };

/** Options for {@link runLiveGate}. */
export interface LiveGateOptions extends FetchPackumentOptions {
  readonly githubOutputPath?: string;
  readonly githubActions?: boolean;
}

/** Outcome returned by {@link runLiveGate}. */
export interface LiveGateReport {
  readonly exitCode: 0 | 1;
  readonly status: "ready" | "hold-pre-1.0" | "error";
  readonly stdoutLine: string;
  readonly annotation?: string;
  readonly version?: string;
  readonly reason?: string;
}

/**
 * Narrow an unknown JSON value to a plain non-array object.
 *
 * @param v - Arbitrary unknown value from a trust boundary.
 * @returns True when `v` is a non-null, non-array object.
 */
export function isPlainObject(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

/**
 * Sanitize an externally-derived value before printing to logs, annotations, or summaries.
 * Strips C0/C1 control characters, Unicode line/paragraph separators, and GitHub Actions `::` tokens.
 *
 * @param value - Untrusted text to sanitize.
 * @param maxLen - Maximum output length (default 200).
 * @returns Sanitized single-line string safe for stdout and workflow annotations.
 */
export function sanitizeLogValue(value: string, maxLen = 200): string {
  let out = "";
  for (let i = 0; i < value.length; i += 1) {
    const code = value.charCodeAt(i);
    if (
      code <= 0x1f ||
      code === 0x7f ||
      (code >= 0x80 && code <= 0x9f) ||
      code === 0x2028 ||
      code === 0x2029
    ) {
      out += " ";
    } else {
      out += value[i] ?? "";
    }
  }
  const stripped = out.replaceAll("::", " ").replace(/\s+/g, " ").trim();
  return stripped.length > maxLen ? stripped.slice(0, maxLen) : stripped;
}

function sleep(ms: number): Promise<void> {
  if (ms <= 0) return Promise.resolve();
  return new Promise((resolvePromise) => {
    setTimeout(resolvePromise, ms);
  });
}

async function cancelBodySafely(res: FetchResponseLike): Promise<void> {
  try {
    await res.body?.cancel();
  } catch {
    // Best-effort cleanup of unused HTTP body stream.
  }
}

async function readBoundedText(res: FetchResponseLike, maxBytes: number): Promise<string> {
  const clHeader = res.headers?.get("content-length");
  if (clHeader !== null && clHeader !== undefined && clHeader.trim().length > 0) {
    const parsed = Number(clHeader.trim());
    if (Number.isFinite(parsed) && parsed > maxBytes) {
      await cancelBodySafely(res);
      throw new NonRetryablePackumentError(
        `packument Content-Length ${parsed} exceeds ${maxBytes} byte limit`,
      );
    }
  }

  const getReader = res.body?.getReader;
  if (typeof getReader === "function") {
    const reader = getReader.call(res.body);
    const chunks: Uint8Array[] = [];
    let totalBytes = 0;
    try {
      while (true) {
        const next = await reader.read();
        if (next.done) break;
        const chunk = next.value;
        if (chunk !== undefined) {
          totalBytes += chunk.byteLength;
          if (totalBytes > maxBytes) {
            await reader.cancel?.().catch(() => undefined);
            throw new NonRetryablePackumentError(`packument stream exceeded ${maxBytes} byte limit`);
          }
          chunks.push(chunk);
        }
      }
    } catch (err) {
      await reader.cancel?.().catch(() => undefined);
      throw err;
    }
    const merged = new Uint8Array(totalBytes);
    let offset = 0;
    for (const chunk of chunks) {
      merged.set(chunk, offset);
      offset += chunk.byteLength;
    }
    return new TextDecoder("utf-8").decode(merged);
  }

  const text = await res.text();
  if (Buffer.byteLength(text, "utf8") > maxBytes) {
    throw new NonRetryablePackumentError(`packument body exceeded ${maxBytes} byte limit`);
  }
  return text;
}

/** Matches ASCII control characters and space (rejected before WHATWG `new URL` parsing). */
export const CONTROL_OR_WS_RE = /[\x00-\x20\x7f]/;

/** Canonical set of npm lifecycle script names forbidden in `@soleur/dsh` (`dsh-check.ts` and `sync-dsh-package.ts`). */
export const FORBIDDEN_LIFECYCLE_HOOKS: ReadonlySet<string> = new Set([
  "preinstall",
  "install",
  "postinstall",
  "prepare",
  "preprepare",
  "postprepare",
  "prepublish",
  "prepublishOnly",
  "publish",
  "postpublish",
  "prepack",
  "postpack",
  "preversion",
  "version",
  "postversion",
]);

/** Return true iff `target` is a `./`-prefixed POSIX-relative path with no `..`, `\\`, or NUL segments. */
export function isContainedPackageRelative(target: unknown): boolean {
  return (
    typeof target === "string" &&
    target.startsWith("./") &&
    !target.includes("\\") &&
    !target.includes("\0") &&
    !target.split("/").includes("..")
  );
}

function validateRegistryUrl(url: string): string | undefined {
  if (CONTROL_OR_WS_RE.test(url)) {
    return "packument URL must not contain whitespace or control characters";
  }
  try {
    const parsed = new URL(url);
    if (
      parsed.protocol !== "https:" ||
      parsed.hostname !== "registry.npmjs.org" ||
      parsed.port !== "" ||
      parsed.username !== "" ||
      parsed.password !== ""
    ) {
      return "packument URL must target https://registry.npmjs.org/";
    }
    return undefined;
  } catch {
    return "packument URL is malformed";
  }
}

/**
 * Fetch and parse a JSON packument from `registry.npmjs.org` with bounded retries,
 * strict `redirect: "error"`, timeout enforcement, and a 16 MiB response cap.
 *
 * @param url - Exact HTTPS npm packument URL on `registry.npmjs.org`.
 * @param options - Optional retry, timeout, size-cap, and fetch DI overrides.
 * @returns Discriminated `ok`, `not-found`, or `error` result.
 */
export async function fetchNpmPackument(
  url: string,
  options: FetchPackumentOptions = {},
): Promise<PackumentFetchResult> {
  const urlErr = validateRegistryUrl(url);
  if (urlErr !== undefined) {
    return { kind: "error", reason: urlErr };
  }

  const fetchFn: FetchLike = options.fetchImpl ?? ((u, init) => fetch(u, init));
  const timeoutMs = options.timeoutMs ?? DEFAULT_TIMEOUT_MS;
  const maxAttempts = Math.max(1, options.maxAttempts ?? DEFAULT_MAX_ATTEMPTS);
  const retryDelayMs = options.retryDelayMs ?? DEFAULT_RETRY_DELAY_MS;
  const maxBytes = options.maxBytes ?? MAX_PACKUMENT_BYTES;

  let lastReason = "unknown registry error";

  for (let attempt = 1; attempt <= maxAttempts; attempt += 1) {
    try {
      const res = await fetchFn(url, {
        headers: {
          Accept: "application/json",
          "Cache-Control": "no-cache",
        },
        signal: AbortSignal.timeout(timeoutMs),
        redirect: "error",
      });

      if (res.status === 404) {
        await cancelBodySafely(res);
        return { kind: "not-found" };
      }

      if (res.status === 429 || (res.status >= 500 && res.status <= 599)) {
        await cancelBodySafely(res);
        lastReason = `HTTP ${res.status} from npm registry`;
        if (attempt < maxAttempts) {
          await sleep(retryDelayMs * attempt);
          continue;
        }
        return { kind: "error", reason: sanitizeLogValue(lastReason) };
      }

      if (res.status !== 200) {
        await cancelBodySafely(res);
        return { kind: "error", reason: sanitizeLogValue(`unexpected HTTP ${res.status} from npm registry`) };
      }

      const rawText = await readBoundedText(res, maxBytes);
      let parsed: unknown;
      try {
        parsed = JSON.parse(rawText);
      } catch (err) {
        return {
          kind: "error",
          reason: sanitizeLogValue(`invalid JSON packument: ${err instanceof Error ? err.message : String(err)}`),
        };
      }
      return { kind: "ok", body: parsed };
    } catch (err) {
      if (err instanceof NonRetryablePackumentError) {
        return { kind: "error", reason: sanitizeLogValue(err.message) };
      }
      const message = err instanceof Error ? err.message : String(err);
      const cause = err instanceof Error ? err.cause : undefined;
      const causeMessage =
        cause instanceof Error ? cause.message : typeof cause === "string" ? cause : "";
      if (err instanceof TypeError && (/redirect/i.test(message) || /redirect/i.test(causeMessage))) {
        const detail = causeMessage.length > 0 ? `${message}: ${causeMessage}` : message;
        return { kind: "error", reason: sanitizeLogValue(`registry redirect rejected: ${detail}`) };
      }
      lastReason = `registry request failed: ${message}`;
      if (attempt < maxAttempts) {
        await sleep(retryDelayMs * attempt);
        continue;
      }
      return { kind: "error", reason: sanitizeLogValue(lastReason) };
    }
  }

  return { kind: "error", reason: sanitizeLogValue(lastReason) };
}

/**
 * Evaluate an upstream `@deepseek-ai/dsh` version string against the stable `>= 1.0.0` gate.
 *
 * @param rawVersion - Raw version value from `dist-tags.latest` or CLI input.
 * @returns `ready` for stable `>= 1.0.0`, `hold-pre-1.0` for valid `< 1.0.0` / prerelease / build metadata, or `invalid`.
 */
export function evaluateUpstreamVersion(rawVersion: unknown): UpstreamVersionResult {
  if (typeof rawVersion !== "string") {
    return { kind: "invalid", reason: "upstream version is not a string" };
  }
  if (rawVersion.length === 0 || rawVersion.length > MAX_VERSION_LEN) {
    return { kind: "invalid", reason: "upstream version length out of bounds (1..128)" };
  }
  if (!SEMVER_2_0_0_RE.test(rawVersion)) {
    return {
      kind: "invalid",
      reason: `upstream version is not valid SemVer 2.0.0: ${sanitizeLogValue(rawVersion, 64)}`,
    };
  }
  if (STABLE_RELEASE_RE.test(rawVersion)) {
    return { kind: "ready", version: rawVersion };
  }
  return { kind: "hold-pre-1.0", version: rawVersion };
}

/**
 * Fetch `dist-tags.latest` for `@deepseek-ai/dsh` from `registry.npmjs.org`.
 *
 * @param options - Optional fetch DI, retry, timeout, and size-cap settings.
 * @returns `ok` with the raw `dist-tags.latest` string, or `error`.
 */
export async function fetchUpstreamDshVersion(
  options: FetchPackumentOptions = {},
): Promise<UpstreamVersionFetchResult> {
  const res = await fetchNpmPackument(UPSTREAM_DSH_PACKUMENT_URL, options);
  switch (res.kind) {
    case "not-found":
      return { kind: "error", reason: "@deepseek-ai/dsh packument returned HTTP 404" };
    case "error":
      return { kind: "error", reason: res.reason };
    case "ok": {
      if (!isPlainObject(res.body)) {
        return { kind: "error", reason: "packument root is not a JSON object" };
      }
      const distTags = res.body["dist-tags"];
      if (!isPlainObject(distTags)) {
        return { kind: "error", reason: "packument missing dist-tags object" };
      }
      const latest = distTags["latest"];
      if (typeof latest !== "string") {
        return { kind: "error", reason: "packument missing string dist-tags.latest" };
      }
      return { kind: "ok", version: latest };
    }
    default: {
      const _exhaustive: never = res;
      return _exhaustive;
    }
  }
}

/**
 * Write an entire Buffer to an open file descriptor, looping on partial writes.
 *
 * @param fd - Open writable file descriptor.
 * @param buf - Bytes to write completely.
 */
export function writeBufferFull(fd: number, buf: Buffer): void {
  let written = 0;
  while (written < buf.length) {
    const n = writeSync(fd, buf, written, buf.length - written);
    if (n <= 0) {
      throw new Error(`short write returned ${n} bytes at offset ${written}/${buf.length}`);
    }
    written += n;
  }
}

/**
 * Append UTF-8 lines to a regular file opened with `O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK`.
 * Refuses symlinks and non-regular files (e.g., FIFOs/directories), and loops over short writes.
 *
 * @param targetPath - Destination path (must be non-empty and NUL-free).
 * @param content - UTF-8 text to append.
 * @throws Error when path is invalid, symlinked, non-regular, or unwritable.
 */
export function appendNoFollow(targetPath: string, content: string): void {
  if (targetPath.length === 0 || targetPath.includes("\0")) {
    throw new Error("output file path must be non-empty and NUL-free");
  }
  const flags =
    fsConstants.O_WRONLY |
    fsConstants.O_APPEND |
    fsConstants.O_CREAT |
    fsConstants.O_NOFOLLOW |
    (fsConstants.O_NONBLOCK ?? 0);
  const fd = openSync(targetPath, flags, 0o600);
  try {
    if (!fstatSync(fd).isFile()) {
      throw new Error(`refusing non-regular output file: ${targetPath}`);
    }
    writeBufferFull(fd, Buffer.from(content, "utf8"));
  } finally {
    closeSync(fd);
  }
}

/**
 * Run the live `@deepseek-ai/dsh >= 1.0.0` gate and optionally write `$GITHUB_OUTPUT`.
 *
 * @param options - Optional fetch DI, retry settings, `$GITHUB_OUTPUT` path, and Actions flag.
 * @returns Structured gate verdict with stdout line, optional annotation, and exit code.
 */
export async function runLiveGate(options: LiveGateOptions = {}): Promise<LiveGateReport> {
  const ghOut = options.githubOutputPath;
  const ghActions = options.githubActions ?? false;
  let wroteOutput = false;

  const writeOutputSafe = (lines: string): string | undefined => {
    if (ghOut === undefined) return undefined;
    try {
      appendNoFollow(ghOut, lines);
      wroteOutput = true;
      return undefined;
    } catch (err) {
      return sanitizeLogValue(
        `failed writing github-output: ${err instanceof Error ? err.message : String(err)}`,
      );
    }
  };

  const failReport = (reason: string): LiveGateReport => {
    const cleanReason = sanitizeLogValue(reason);
    if (!wroteOutput) {
      writeOutputSafe("ready=false\n");
    }
    const stdoutLine = `DSH_NPM_PUBLISH_GATE=error reason=${cleanReason}`;
    if (ghActions) {
      return {
        exitCode: 1,
        status: "error",
        stdoutLine,
        annotation: `::error title=DSH release gate::${stdoutLine}`,
        reason: cleanReason,
      };
    }
    return {
      exitCode: 1,
      status: "error",
      stdoutLine,
      reason: cleanReason,
    };
  };

  const fetched = await fetchUpstreamDshVersion(options);
  if (fetched.kind === "error") {
    return failReport(fetched.reason);
  }

  const verdict = evaluateUpstreamVersion(fetched.version);
  switch (verdict.kind) {
    case "ready": {
      if (!STABLE_RELEASE_RE.test(verdict.version)) {
        return failReport("internal invariant failed: non-stable version reached ready branch");
      }
      const writeErr = writeOutputSafe(`ready=true\nupstream_version=${verdict.version}\n`);
      if (writeErr !== undefined) {
        return failReport(writeErr);
      }
      return {
        exitCode: 0,
        status: "ready",
        stdoutLine: `DSH_NPM_PUBLISH_GATE=ready upstream=@deepseek-ai/dsh@${verdict.version} required=>=1.0.0-stable`,
        version: verdict.version,
      };
    }
    case "hold-pre-1.0": {
      const writeErr = writeOutputSafe("ready=false\n");
      if (writeErr !== undefined) {
        return failReport(writeErr);
      }
      const cleanVer = sanitizeLogValue(verdict.version, 64);
      return {
        exitCode: 0,
        status: "hold-pre-1.0",
        stdoutLine: `DSH_NPM_PUBLISH_GATE=hold-pre-1.0 upstream=@deepseek-ai/dsh@${cleanVer} required=>=1.0.0-stable`,
        version: verdict.version,
      };
    }
    case "invalid":
      return failReport(verdict.reason);
    default: {
      const _exhaustive: never = verdict;
      return _exhaustive;
    }
  }
}

const USAGE = [
  "Usage: node plugins/soleur/scripts/dsh-release-gate.ts [--check-version <ver> | --live [--github-output <path>]]",
  "",
  "  --check-version <ver>   offline evaluation of a version string against >=1.0.0 stable",
  "  --live                  query registry.npmjs.org/@deepseek-ai%2fdsh dist-tags.latest",
  "  --github-output <path>  append ready=true|false (and upstream_version on ready) via O_NOFOLLOW",
  "  --help, -h              print this help and exit 0",
].join("\n");

async function main(): Promise<void> {
  const argv = process.argv.slice(2);
  let checkVersion: string | undefined;
  let live = false;
  let githubOutputPath: string | undefined;

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--help" || arg === "-h") {
      process.stdout.write(`${USAGE}\n`);
      process.exit(0);
    } else if (arg === "--live") {
      live = true;
    } else if (arg === "--check-version") {
      const next = argv[i + 1];
      if (next === undefined || next.length === 0 || next.startsWith("-")) {
        process.stdout.write("DSH_NPM_PUBLISH_GATE=error reason=missing value for --check-version\n");
        process.exit(2);
      }
      checkVersion = next;
      i += 1;
    } else if (arg === "--github-output") {
      const next = argv[i + 1];
      if (next === undefined || next.length === 0 || next.startsWith("-")) {
        process.stdout.write("DSH_NPM_PUBLISH_GATE=error reason=missing value for --github-output\n");
        process.exit(2);
      }
      githubOutputPath = next;
      i += 1;
    } else {
      process.stdout.write(`DSH_NPM_PUBLISH_GATE=error reason=${sanitizeLogValue(`unknown argument: ${String(arg)}`)}\n`);
      process.exit(2);
    }
  }

  if ((checkVersion !== undefined && live) || (checkVersion === undefined && !live)) {
    process.stdout.write("DSH_NPM_PUBLISH_GATE=error reason=specify exactly one of --check-version or --live\n");
    process.exit(2);
  }

  if (checkVersion !== undefined && githubOutputPath !== undefined) {
    process.stdout.write("DSH_NPM_PUBLISH_GATE=error reason=--github-output is only valid with --live\n");
    process.exit(2);
  }

  if (checkVersion !== undefined) {
    const verdict = evaluateUpstreamVersion(checkVersion);
    switch (verdict.kind) {
      case "ready":
        process.stdout.write(
          `DSH_NPM_PUBLISH_GATE=ready upstream=@deepseek-ai/dsh@${verdict.version} required=>=1.0.0-stable\n`,
        );
        process.exit(0);
      case "hold-pre-1.0":
        process.stdout.write(
          `DSH_NPM_PUBLISH_GATE=hold-pre-1.0 upstream=@deepseek-ai/dsh@${sanitizeLogValue(verdict.version, 64)} required=>=1.0.0-stable\n`,
        );
        process.exit(0);
      case "invalid":
        process.stdout.write(`DSH_NPM_PUBLISH_GATE=error reason=${sanitizeLogValue(verdict.reason)}\n`);
        process.exit(1);
      default: {
        const _exhaustive: never = verdict;
        return _exhaustive;
      }
    }
  }

  const githubActions = process.env["GITHUB_ACTIONS"] === "true";
  const report = await runLiveGate(
    githubOutputPath !== undefined ? { githubOutputPath, githubActions } : { githubActions },
  );
  process.stdout.write(`${report.stdoutLine}\n`);
  if (report.annotation !== undefined) {
    process.stdout.write(`${report.annotation}\n`);
  }
  process.exit(report.exitCode);
}

const entry = process.argv[1];
const isMain = typeof entry === "string" && resolve(entry) === resolve(import.meta.filename);

if (isMain) {
  void main().catch((err: unknown) => {
    const reason = sanitizeLogValue(err instanceof Error ? err.message : String(err));
    const ghIdx = process.argv.indexOf("--github-output");
    if (ghIdx !== -1) {
      const ghPath = process.argv[ghIdx + 1];
      if (typeof ghPath === "string" && ghPath.length > 0 && !ghPath.startsWith("-")) {
        try {
          appendNoFollow(ghPath, "ready=false\n");
        } catch {
          // Best-effort fail-closed output write on unexpected exception.
        }
      }
    }
    const line = `DSH_NPM_PUBLISH_GATE=error reason=${reason}`;
    process.stdout.write(`${line}\n`);
    if (process.env["GITHUB_ACTIONS"] === "true") {
      process.stdout.write(`::error title=DSH release gate::${line}\n`);
    }
    process.exit(1);
  });
}
