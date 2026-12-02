#!/usr/bin/env node
// Standalone CLI and explicit weight downloader for Stage 1 kb-semantic.
// Intentionally placed OUTSIDE plugins/soleur/lib/kb-semantic/ so Stage 3's
// hosted byte-identical mirror copies ONLY the 4 offline-core modules.

import { createHash, randomBytes } from "node:crypto";
import {
  closeSync,
  constants,
  fchmodSync,
  fdatasyncSync,
  lstatSync,
  mkdirSync,
  openSync,
  realpathSync,
  renameSync,
  unlinkSync,
  writeSync,
} from "node:fs";
import path from "node:path";
import readline from "node:readline";
import { pathToFileURL } from "node:url";

import {
  DEFAULT_MODEL_ID,
  MAX_MODEL_BUNDLE_BYTES,
  MODEL_MANIFEST,
  createEmbedder,
  validateModelManifest,
  verifyFileNoFollowSha256,
  verifyModelDirIntegrity,
} from "./kb-semantic/embedder.mjs";
import {
  KbSemanticError,
  assertContained,
  getScopeRange,
  resolveModelDir,
  stripTrailingSlashes,
} from "./kb-semantic/paths.mjs";
import { DEGRADABLE_CODES, formatDegradedWarning, hybridSearch } from "./kb-semantic/search.mjs";
import { openStore, syncCorpus } from "./kb-semantic/store.mjs";

const MAX_REDIRECTS = 5;

// Strip C0/DEL/Unicode line separators (escape-only per cq-regex-unicode-separators-escape-only).
// eslint-disable-next-line no-control-regex
const CONTROL_CHARS_RE = /[\x00-\x1f\x7f\u2028\u2029]+/g;

function sanitizeOutputText(value) {
  return String(value ?? "").replace(CONTROL_CHARS_RE, " ").trim();
}

function writeAllSync(fd, buf) {
  let offset = 0;
  while (offset < buf.byteLength) {
    const written = writeSync(fd, buf, offset, buf.byteLength - offset);
    if (written <= 0) {
      throw new KbSemanticError("E_SHORT_WRITE", "short write while persisting weight file");
    }
    offset += written;
  }
}

function validateDownloadUrl(rawUrl) {
  let u;
  try {
    u = new URL(rawUrl);
  } catch {
    throw new KbSemanticError("E_INVALID_URL", "invalid download URL");
  }
  if (u.protocol !== "https:") {
    throw new KbSemanticError("E_INSECURE_URL", "download URL must use https");
  }
  if (u.username !== "" || u.password !== "") {
    throw new KbSemanticError("E_URL_CREDENTIALS_REFUSED", "download URL must not embed credentials");
  }
  if (u.port !== "" && u.port !== "443") {
    throw new KbSemanticError("E_DISALLOWED_PORT", "download URL must use default HTTPS port 443");
  }
  const host = u.hostname.toLowerCase();
  const allowed =
    host === "huggingface.co" || host.endsWith(".huggingface.co") || host.endsWith(".hf.co");
  if (!allowed) {
    throw new KbSemanticError("E_DISALLOWED_HOST", "download URL host not in Hugging Face allowlist");
  }
  return u;
}

/**
 * Ensures `dirPath` exists as a non-symlink directory tree.
 * Resolves the nearest existing parent outside `dirPath` via realpathSync (so OS-level
 * parent symlinks like macOS /tmp -> /private/tmp work), while strictly refusing symlinks
 * at `dirPath` itself and every directory segment below `anchorRoot`.
 */
function assertDirNotSymlinkOrCreate(dirPath, anchorRoot = null) {
  if (typeof dirPath !== "string" || dirPath.trim() === "" || dirPath.includes("\0")) {
    throw new KbSemanticError("E_INVALID_MODEL_DIR", "modelDir must be a non-empty path");
  }
  const absDir = stripTrailingSlashes(path.resolve(dirPath.trim()));

  if (anchorRoot !== null) {
    const absAnchor = stripTrailingSlashes(path.resolve(anchorRoot));
    const rel = path.relative(absAnchor, absDir);
    if (rel.startsWith("..") || path.isAbsolute(rel)) {
      throw new KbSemanticError("E_OUTSIDE_MODEL_DIR", "destination escapes modelDir");
    }
    let cur = absAnchor;
    if (rel) {
      for (const part of rel.split(path.sep)) {
        if (!part) continue;
        cur = path.join(cur, part);
        try {
          const st = lstatSync(cur);
          if (st.isSymbolicLink()) {
            throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused in modelDir");
          }
          if (!st.isDirectory()) {
            throw new KbSemanticError("E_INVALID_MODEL_DIR", "non-directory component in modelDir");
          }
        } catch (err) {
          if (err && err.code === "ENOENT") {
            mkdirSync(cur, { mode: 0o755 });
          } else {
            throw err;
          }
        }
      }
    }
    assertContained(realpathSync(absAnchor), absDir);
    return absDir;
  }

  // Top-level modelDir: check target itself if it already exists, else create missing tail
  // beneath nearest existing parent (verifying no created segment is a symlink).
  try {
    const st = lstatSync(absDir);
    if (st.isSymbolicLink()) {
      throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused at modelDir");
    }
    if (!st.isDirectory()) {
      throw new KbSemanticError("E_INVALID_MODEL_DIR", "modelDir path is not a directory");
    }
    return absDir;
  } catch (err) {
    if (!err || err.code !== "ENOENT") throw err;
  }

  const missingTail = [];
  let cursor = absDir;
  while (true) {
    const parent = path.dirname(cursor);
    missingTail.unshift(path.basename(cursor));
    if (parent === cursor) {
      throw new KbSemanticError("E_INVALID_MODEL_DIR", "cannot resolve modelDir parent");
    }
    try {
      const pst = lstatSync(parent);
      if (!pst.isDirectory() && !pst.isSymbolicLink()) {
        throw new KbSemanticError("E_INVALID_MODEL_DIR", "non-directory parent for modelDir");
      }
      cursor = realpathSync(parent);
      break;
    } catch (err) {
      if (err && err.code === "ENOENT") {
        cursor = parent;
        continue;
      }
      throw err;
    }
  }

  for (const part of missingTail) {
    cursor = path.join(cursor, part);
    try {
      const st = lstatSync(cursor);
      if (st.isSymbolicLink()) {
        throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused in modelDir");
      }
      if (!st.isDirectory()) {
        throw new KbSemanticError("E_INVALID_MODEL_DIR", "non-directory component in modelDir");
      }
    } catch (err) {
      if (err && err.code === "ENOENT") {
        mkdirSync(cursor, { mode: 0o755 });
      } else {
        throw err;
      }
    }
  }
  return absDir;
}

async function fetchWithValidatedRedirects(initialUrl, { fetchImpl, timeoutMs }) {
  let currentUrl = validateDownloadUrl(initialUrl).href;
  for (let hop = 0; hop <= MAX_REDIRECTS; hop++) {
    const res = await fetchImpl(currentUrl, {
      method: "GET",
      redirect: "manual",
      credentials: "omit",
      headers: {
        "User-Agent": "soleur-kb-semantic/1",
      },
      signal: AbortSignal.timeout(timeoutMs),
    });

    if (res.status >= 300 && res.status < 400) {
      const loc = res.headers.get("location");
      try {
        await res.body?.cancel?.();
      } catch {
        // best-effort cancel
      }
      if (!loc) {
        throw new KbSemanticError("E_REDIRECT_MISSING_LOCATION", "redirect missing Location header");
      }
      if (hop === MAX_REDIRECTS) {
        throw new KbSemanticError("E_TOO_MANY_REDIRECTS", "redirect limit exceeded");
      }
      const next = new URL(loc, currentUrl);
      currentUrl = validateDownloadUrl(next.href).href;
      continue;
    }

    if (!res.ok) {
      try {
        await res.body?.cancel?.();
      } catch {
        // best-effort cancel
      }
      throw new KbSemanticError("E_DOWNLOAD_HTTP_ERROR", `download failed with HTTP ${res.status}`);
    }
    return res;
  }
  throw new KbSemanticError("E_TOO_MANY_REDIRECTS", "redirect limit exceeded");
}

/**
 * Explicit HTTPS weight downloader. NEVER called implicitly by query/index paths.
 * Uses redirect: "manual", per-hop allowlist validation, zero HF_TOKEN/cookies,
 * hard streaming byte cap, SHA256 verification, fdatasyncSync, fchmodSync(0o644),
 * and atomic renameSync. Skips files already present and SHA256-verified.
 */
export async function ensureModelWeights({
  modelDir,
  modelId = DEFAULT_MODEL_ID,
  allowDownload = false,
  fetchImpl = globalThis.fetch,
  manifest = MODEL_MANIFEST,
  timeoutMs = 60_000,
} = {}) {
  if (allowDownload !== true) {
    throw new KbSemanticError(
      "E_DOWNLOAD_DISABLED",
      "explicit allowDownload: true is required to download model weights",
    );
  }
  validateModelManifest(manifest);
  if (!Object.hasOwn(manifest, modelId)) {
    throw new KbSemanticError("E_UNKNOWN_MODEL", "unknown model id");
  }
  if (typeof modelDir !== "string" || modelDir.trim() === "" || modelDir.includes("\0")) {
    throw new KbSemanticError("E_INVALID_MODEL_DIR", "modelDir is required");
  }

  const entry = manifest[modelId];
  const absModelDir = assertDirNotSymlinkOrCreate(modelDir);

  for (const fileSpec of entry.files) {
    const destPath = path.join(absModelDir, ...modelId.split("/"), ...fileSpec.path.split("/"));
    assertDirNotSymlinkOrCreate(path.dirname(destPath), absModelDir);

    // Skip network fetch if destination already exists and matches pinned byte size + SHA256.
    try {
      const existing = lstatSync(destPath);
      if (existing.isSymbolicLink()) {
        throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused at weight destination");
      }
      if (existing.isFile() && existing.size === fileSpec.bytes) {
        try {
          verifyFileNoFollowSha256(destPath, fileSpec.bytes, fileSpec.sha256);
          continue;
        } catch {
          // Existing file corrupt or mismatched — proceed to atomic re-download.
        }
      }
    } catch (err) {
      if (err instanceof KbSemanticError) throw err;
    }

    const url = `https://huggingface.co/${modelId}/resolve/${entry.revision}/${fileSpec.path}`;
    const res = await fetchWithValidatedRedirects(url, { fetchImpl, timeoutMs });

    const maxAllowed = Math.min(fileSpec.bytes, MAX_MODEL_BUNDLE_BYTES);
    const tmpPath = path.join(
      path.dirname(destPath),
      `.tmp-${path.basename(destPath)}-${process.pid}-${randomBytes(6).toString("hex")}`,
    );

    let fd = null;
    let reader = null;
    try {
      fd = openSync(
        tmpPath,
        constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | constants.O_NOFOLLOW,
        0o644,
      );
      const hasher = createHash("sha256");
      let totalWritten = 0;

      if (res.body && typeof res.body.getReader === "function") {
        reader = res.body.getReader();
        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          const chunk = value instanceof Uint8Array ? value : new Uint8Array(value);
          totalWritten += chunk.byteLength;
          if (totalWritten > maxAllowed) {
            throw new KbSemanticError("E_DOWNLOAD_SIZE_EXCEEDED", "stream exceeded manifest byte cap");
          }
          hasher.update(chunk);
          writeAllSync(fd, chunk);
        }
        reader = null;
      } else {
        const clHeader = res.headers?.get?.("content-length");
        if (clHeader !== null && clHeader !== undefined) {
          const declared = Number(clHeader);
          if (Number.isFinite(declared) && declared > maxAllowed) {
            throw new KbSemanticError("E_DOWNLOAD_SIZE_EXCEEDED", "content-length exceeded manifest byte cap");
          }
        }
        const buf = new Uint8Array(await res.arrayBuffer());
        totalWritten = buf.byteLength;
        if (totalWritten > maxAllowed) {
          throw new KbSemanticError("E_DOWNLOAD_SIZE_EXCEEDED", "payload exceeded manifest byte cap");
        }
        hasher.update(buf);
        writeAllSync(fd, buf);
      }

      if (totalWritten !== fileSpec.bytes) {
        throw new KbSemanticError("E_WEIGHT_SHA256_MISMATCH", "downloaded byte length mismatch");
      }
      const digest = hasher.digest("hex");
      if (digest !== fileSpec.sha256) {
        throw new KbSemanticError("E_WEIGHT_SHA256_MISMATCH", "downloaded sha256 mismatch");
      }

      // Public Hugging Face weights are world-readable (0o644) via fd (no post-rename chmod TOCTOU).
      fchmodSync(fd, 0o644);
      fdatasyncSync(fd);
      closeSync(fd);
      fd = null;

      // Re-verify destination is not a symlink before atomic rename
      try {
        const st = lstatSync(destPath);
        if (st.isSymbolicLink()) {
          throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused at weight destination");
        }
      } catch (err) {
        if (err instanceof KbSemanticError) throw err;
      }

      renameSync(tmpPath, destPath);
    } catch (err) {
      if (reader !== null) {
        try {
          await reader.cancel();
        } catch {
          // best-effort cancel
        }
      }
      if (fd !== null) {
        try {
          closeSync(fd);
        } catch {
          // ignore
        }
      }
      try {
        unlinkSync(tmpPath);
      } catch {
        // ignore cleanup error
      }
      throw err;
    }
  }

  return verifyModelDirIntegrity(absModelDir, modelId, { manifest });
}

const HELP_TEXT = `Usage: kb-semantic-cli.mjs <command> [options] [-- <query...>]

Commands:
  index              Sync and index knowledge-base markdown files
  query <text>       Run hybrid FTS5 + dense semantic retrieval
  batch-bench        Read NDJSON query rows from stdin and emit NDJSON rank rows
  verify-weights     Verify local pinned model weights (SHA256 + byte lengths)
  download-weights   Explicitly download pinned model weights from Hugging Face

Options:
  --workspace <dir>  Workspace root directory (default: cwd)
  --model-dir <dir>  Local model weights directory (or SOLEUR_KB_SEMANTIC_MODEL_DIR)
  --model <id>       Pinned model id (default: ${DEFAULT_MODEL_ID})
  --scope <name>     Scope: learnings | adrs | specs | all (default: all)
  --limit <int>      Result count limit (default: 10 for query, 20 for batch-bench)
  --rrf-k <num>      RRF k constant > 0 (default: 60)
  --w-lex <num>      Lexical RRF weight >= 0 (default: 1.0)
  --w-vec <num>      Vector RRF weight >= 0 (default: 1.0)
  --strict-semantic  Fail loud instead of degrading to lexical search
  --json             Emit deterministic JSON on stdout
  -h, --help         Show this help text
`;

function parseFiniteNumber(raw, flagName, { min = -Infinity, integer = false, exclusiveMin = false } = {}) {
  if (typeof raw !== "string" || raw.trim() === "") {
    throw new KbSemanticError("E_USAGE", `missing numeric value for ${flagName}`);
  }
  const n = Number(raw);
  if (!Number.isFinite(n)) {
    throw new KbSemanticError("E_USAGE", `invalid numeric value for ${flagName}`);
  }
  if (integer && !Number.isInteger(n)) {
    throw new KbSemanticError("E_USAGE", `${flagName} must be an integer`);
  }
  if (exclusiveMin ? n <= min : n < min) {
    throw new KbSemanticError("E_USAGE", `${flagName} out of valid range`);
  }
  return n;
}

export function parseArgs(argv) {
  const opts = {
    cmd: argv[0] || "",
    help: false,
    positional: [],
    workspace: process.cwd(),
    modelDir: undefined,
    model: DEFAULT_MODEL_ID,
    scope: "all",
    limit: undefined,
    json: false,
    strictSemantic: false,
    rrfK: 60,
    wLex: 1.0,
    wVec: 1.0,
  };

  if (opts.cmd === "--help" || opts.cmd === "-h") {
    opts.help = true;
    return opts;
  }

  let endOfFlags = false;
  const takeValue = (i, flag, inlineVal) => {
    if (inlineVal !== undefined) return { val: inlineVal, nextIdx: i };
    if (i + 1 >= argv.length) {
      throw new KbSemanticError("E_USAGE", `missing value for ${flag}`);
    }
    return { val: argv[i + 1], nextIdx: i + 1 };
  };

  for (let i = 1; i < argv.length; i++) {
    const raw = argv[i];
    if (endOfFlags) {
      opts.positional.push(raw);
      continue;
    }
    if (raw === "--") {
      endOfFlags = true;
      continue;
    }
    if (raw === "--help" || raw === "-h") {
      opts.help = true;
      return opts;
    }
    if (raw === "--json") {
      opts.json = true;
      continue;
    }
    if (raw === "--strict-semantic") {
      opts.strictSemantic = true;
      continue;
    }

    let flag = raw;
    let inlineVal;
    if (raw.startsWith("--") && raw.includes("=")) {
      const eqIdx = raw.indexOf("=");
      flag = raw.slice(0, eqIdx);
      inlineVal = raw.slice(eqIdx + 1);
    }

    if (flag === "--workspace") {
      const r = takeValue(i, flag, inlineVal);
      opts.workspace = r.val;
      i = r.nextIdx;
    } else if (flag === "--model-dir") {
      const r = takeValue(i, flag, inlineVal);
      opts.modelDir = r.val;
      i = r.nextIdx;
    } else if (flag === "--model") {
      const r = takeValue(i, flag, inlineVal);
      opts.model = r.val;
      i = r.nextIdx;
    } else if (flag === "--scope") {
      const r = takeValue(i, flag, inlineVal);
      opts.scope = r.val;
      i = r.nextIdx;
    } else if (flag === "--limit") {
      const r = takeValue(i, flag, inlineVal);
      opts.limit = parseFiniteNumber(r.val, "--limit", { min: 1, integer: true });
      i = r.nextIdx;
    } else if (flag === "--rrf-k") {
      const r = takeValue(i, flag, inlineVal);
      opts.rrfK = parseFiniteNumber(r.val, "--rrf-k", { min: 0, exclusiveMin: true });
      i = r.nextIdx;
    } else if (flag === "--w-lex") {
      const r = takeValue(i, flag, inlineVal);
      opts.wLex = parseFiniteNumber(r.val, "--w-lex", { min: 0 });
      i = r.nextIdx;
    } else if (flag === "--w-vec") {
      const r = takeValue(i, flag, inlineVal);
      opts.wVec = parseFiniteNumber(r.val, "--w-vec", { min: 0 });
      i = r.nextIdx;
    } else if (raw.startsWith("--")) {
      // Static error message — never echo raw argv token (prevents leaking query-like flags).
      throw new KbSemanticError("E_UNKNOWN_FLAG", "unknown command-line flag");
    } else {
      opts.positional.push(raw);
    }
  }
  return opts;
}

/**
 * Shared single-pass embedder initializer for `index` and `query`.
 * Runs verifyModelDirIntegrity() once (passing preVerified: true to createEmbedder)
 * and enforces identical visible degradation semantics when weights are missing.
 */
function initOptionalEmbedder({ resolvedDir, modelId, strictSemantic }) {
  try {
    const verified = verifyModelDirIntegrity(resolvedDir, modelId);
    const embedder = createEmbedder({
      modelDir: verified.modelDir,
      modelId,
      preVerified: true,
    });
    return { embedder, degraded: false, reason: null, warnings: [] };
  } catch (err) {
    const code = err instanceof KbSemanticError ? err.code : null;
    if (!strictSemantic && code && DEGRADABLE_CODES.has(code)) {
      return {
        embedder: null,
        degraded: true,
        reason: code,
        warnings: [formatDegradedWarning(code)],
      };
    }
    throw err;
  }
}

export async function runCli(
  argv = process.argv.slice(2),
  { manifest = MODEL_MANIFEST, inputStream = process.stdin } = {},
) {
  const opts = parseArgs(argv);

  if (opts.help) {
    process.stdout.write(HELP_TEXT);
    return 0;
  }

  if (opts.cmd === "verify-weights") {
    const resolvedDir = resolveModelDir(opts.modelDir);
    const res = verifyModelDirIntegrity(resolvedDir, opts.model);
    if (opts.json) {
      process.stdout.write(`${JSON.stringify(res)}\n`);
    } else {
      process.stdout.write(`ok ${res.modelId} (${res.filesVerified} files, ${res.totalBytes} bytes)\n`);
    }
    return 0;
  }

  if (opts.cmd === "download-weights") {
    const targetDir = opts.modelDir || process.env.SOLEUR_KB_SEMANTIC_MODEL_DIR;
    if (!targetDir) {
      throw new KbSemanticError(
        "E_INVALID_MODEL_DIR",
        "pass --model-dir <dir> or set SOLEUR_KB_SEMANTIC_MODEL_DIR",
      );
    }
    const res = await ensureModelWeights({
      modelDir: targetDir,
      modelId: opts.model,
      allowDownload: true,
    });
    if (opts.json) {
      process.stdout.write(`${JSON.stringify(res)}\n`);
    } else {
      process.stdout.write(`downloaded ${res.modelId} (${res.filesVerified} files, ${res.totalBytes} bytes)\n`);
    }
    return 0;
  }

  if (opts.cmd === "index") {
    getScopeRange(opts.scope);
    const store = openStore({ workspaceRoot: opts.workspace, modelId: opts.model });
    if (store.skipped) {
      const out = {
        skipped: true,
        reason: store.reason,
        indexed: 0,
        skippedUnchanged: 0,
        skippedOversized: 0,
        deleted: 0,
        totalFiles: 0,
        degraded: false,
        warnings: [],
      };
      process.stdout.write(opts.json ? `${JSON.stringify(out)}\n` : `skipped (${store.reason})\n`);
      return 0;
    }

    let resolvedDir;
    let init;
    try {
      resolvedDir = resolveModelDir(opts.modelDir);
      init = initOptionalEmbedder({
        resolvedDir,
        modelId: opts.model,
        strictSemantic: opts.strictSemantic,
      });
    } catch (err) {
      store.close();
      throw err;
    }

    const warnings = [...store.warnings, ...init.warnings];
    let embedder = init.embedder;
    let degraded = init.degraded;
    let reason = init.reason;

    try {
      let syncRes;
      try {
        syncRes = await syncCorpus(store, {
          scope: opts.scope,
          embedDocuments: embedder ? (texts) => embedder.embedDocuments(texts) : null,
          onWarning: (w) => warnings.push(w),
        });
      } catch (err) {
        const code = err instanceof KbSemanticError ? err.code : null;
        if (!opts.strictSemantic && code && DEGRADABLE_CODES.has(code)) {
          degraded = true;
          reason = code;
          warnings.push(formatDegradedWarning(code));
          syncRes = await syncCorpus(store, {
            scope: opts.scope,
            embedDocuments: null,
            onWarning: (w) => warnings.push(w),
          });
        } else {
          throw err;
        }
      }

      const payload = { ...syncRes, degraded, reason, warnings };
      if (opts.json) {
        process.stdout.write(`${JSON.stringify(payload)}\n`);
      } else {
        for (const w of warnings) process.stdout.write(`${w}\n`);
        process.stdout.write(
          `indexed=${payload.indexed} unchanged=${payload.skippedUnchanged} deleted=${payload.deleted} total=${payload.totalFiles}\n`,
        );
      }
      return 0;
    } finally {
      if (embedder) await embedder.dispose();
      store.close();
    }
  }

  if (opts.cmd === "query") {
    getScopeRange(opts.scope);
    const queryText = opts.positional.join(" ");
    const limit = opts.limit ?? 10;
    const store = openStore({ workspaceRoot: opts.workspace, modelId: opts.model });
    if (store.skipped) {
      const out = { results: [], degraded: false, reason: store.reason, warnings: [] };
      process.stdout.write(opts.json ? `${JSON.stringify(out)}\n` : `skipped (${store.reason})\n`);
      return 0;
    }

    let resolvedDir;
    let init;
    try {
      resolvedDir = resolveModelDir(opts.modelDir);
      init = initOptionalEmbedder({
        resolvedDir,
        modelId: opts.model,
        strictSemantic: opts.strictSemantic,
      });
    } catch (err) {
      store.close();
      throw err;
    }

    const warnings = [...store.warnings, ...init.warnings];
    let embedder = init.embedder;
    let degraded = init.degraded;
    let reason = init.reason;

    try {
      if (embedder) {
        try {
          await syncCorpus(store, {
            scope: opts.scope,
            embedDocuments: (texts) => embedder.embedDocuments(texts),
            onWarning: (w) => warnings.push(w),
          });
        } catch (err) {
          const code = err instanceof KbSemanticError ? err.code : null;
          if (!opts.strictSemantic && code && DEGRADABLE_CODES.has(code)) {
            degraded = true;
            reason = code;
            warnings.push(formatDegradedWarning(code));
            await embedder.dispose();
            embedder = null;
            await syncCorpus(store, {
              scope: opts.scope,
              embedDocuments: null,
              onWarning: (w) => warnings.push(w),
            });
          } else {
            throw err;
          }
        }
      } else {
        await syncCorpus(store, {
          scope: opts.scope,
          embedDocuments: null,
          onWarning: (w) => warnings.push(w),
        });
      }

      const res = await hybridSearch({
        store,
        query: queryText,
        scope: opts.scope,
        limit,
        embedder,
        modelDir: resolvedDir,
        modelId: opts.model,
        strictSemantic: opts.strictSemantic,
        lexicalOnly: degraded,
        rrfK: opts.rrfK,
        wLex: opts.wLex,
        wVec: opts.wVec,
      });

      const finalDegraded = degraded || res.degraded;
      const finalReason = reason || res.reason;
      const allWarnings = [...warnings, ...res.warnings];
      const payload = {
        results: res.results,
        degraded: finalDegraded,
        reason: finalReason,
        warnings: allWarnings,
      };
      if (opts.json) {
        process.stdout.write(`${JSON.stringify(payload)}\n`);
      } else {
        for (const w of allWarnings) process.stdout.write(`${w}\n`);
        for (const item of payload.results) {
          process.stdout.write(
            `${sanitizeOutputText(item.path)}\t${item.score.toFixed(6)}\t${sanitizeOutputText(item.title)}\n`,
          );
        }
      }
      return 0;
    } finally {
      if (embedder) await embedder.dispose();
      store.close();
    }
  }

  if (opts.cmd === "batch-bench") {
    getScopeRange(opts.scope);
    const limit = opts.limit ?? 20;
    const resolvedDir = resolveModelDir(opts.modelDir);
    const verified = verifyModelDirIntegrity(resolvedDir, opts.model, { manifest });

    const store = openStore({ workspaceRoot: opts.workspace, modelId: opts.model });
    if (store.skipped) {
      throw new KbSemanticError("E_BARE_REPO_UNSUPPORTED", "batch-bench requires a non-bare workspace");
    }

    const embedder = createEmbedder({
      modelDir: verified.modelDir,
      modelId: opts.model,
      manifest,
      preVerified: true,
    });
    let rl = null;
    try {
      await syncCorpus(store, {
        scope: opts.scope,
        embedDocuments: (texts) => embedder.embedDocuments(texts),
      });

      // Create readline AFTER syncCorpus so buffered stdin lines are never dropped before iteration begins.
      rl = readline.createInterface({ input: inputStream, crlfDelay: Infinity });
      for await (const line of rl) {
        const trimmed = line.trim();
        if (!trimmed) continue;
        let req;
        try {
          req = JSON.parse(trimmed);
        } catch {
          // Static error — never echo raw NDJSON line or query text.
          throw new KbSemanticError("E_INVALID_NDJSON", "invalid NDJSON request line");
        }
        if (!req || typeof req !== "object" || Array.isArray(req)) {
          throw new KbSemanticError("E_INVALID_NDJSON", "NDJSON request must be a JSON object");
        }
        const res = await hybridSearch({
          store,
          query: req.query ?? "",
          scope: opts.scope,
          limit,
          embedder,
          modelDir: verified.modelDir,
          modelId: opts.model,
          strictSemantic: true,
          rrfK: opts.rrfK,
          wLex: opts.wLex,
          wVec: opts.wVec,
        });
        const outLine = {
          id: req.id,
          variant: req.variant,
          paths: res.results.map((r) => r.path),
          degraded: Boolean(res.degraded),
        };
        process.stdout.write(`${JSON.stringify(outLine)}\n`);
      }
      return 0;
    } finally {
      rl?.close();
      await embedder.dispose();
      store.close();
    }
  }

  throw new KbSemanticError(
    "E_USAGE",
    "usage: kb-semantic-cli.mjs <index|query|batch-bench|verify-weights|download-weights> [options]",
  );
}

const isEntrypoint = (() => {
  if (!process.argv[1]) return false;
  try {
    return import.meta.url === pathToFileURL(realpathSync(process.argv[1])).href;
  } catch {
    return import.meta.url === pathToFileURL(process.argv[1]).href;
  }
})();

if (isEntrypoint) {
  runCli(process.argv.slice(2))
    .then((code) => {
      process.exitCode = code;
    })
    .catch((err) => {
      const code = err instanceof KbSemanticError ? err.code : "E_INTERNAL";
      const rawMsg =
        err instanceof KbSemanticError
          ? err.message
          : `${code}: ${err instanceof Error ? err.message : String(err)}`;
      process.stderr.write(`kb-semantic-cli: ${sanitizeOutputText(rawMsg)}\n`);
      process.exitCode = 1;
    });
}
