#!/usr/bin/env node
// Standalone CLI and explicit weight downloader for Stage 1 kb-semantic.
// Intentionally placed OUTSIDE plugins/soleur/lib/kb-semantic/ so Stage 3's
// hosted byte-identical mirror copies ONLY the 4 offline-core modules.

import { createHash, randomBytes } from "node:crypto";
import {
  chmodSync,
  closeSync,
  constants,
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
  verifyModelDirIntegrity,
} from "./kb-semantic/embedder.mjs";
import { KbSemanticError, resolveModelDir } from "./kb-semantic/paths.mjs";
import { hybridSearch } from "./kb-semantic/search.mjs";
import { openStore, syncCorpus } from "./kb-semantic/store.mjs";

const MAX_REDIRECTS = 5;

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

function assertDirNotSymlinkOrCreate(dirPath) {
  const parts = path.resolve(dirPath).split(path.sep);
  let cur = path.isAbsolute(dirPath) ? path.sep : "";
  for (const part of parts) {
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
        mkdirSync(cur, { mode: 0o700 });
      } else {
        throw err;
      }
    }
  }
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
      throw new KbSemanticError("E_DOWNLOAD_HTTP_ERROR", `download failed with HTTP ${res.status}`);
    }
    return res;
  }
  throw new KbSemanticError("E_TOO_MANY_REDIRECTS", "redirect limit exceeded");
}

/**
 * Explicit HTTPS weight downloader. NEVER called implicitly by query/index paths.
 * Uses redirect: "manual", per-hop allowlist validation, zero HF_TOKEN/cookies,
 * hard streaming byte cap, SHA256 verification, fdatasyncSync, and atomic renameSync.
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
  if (typeof modelDir !== "string" || modelDir.trim() === "") {
    throw new KbSemanticError("E_INVALID_MODEL_DIR", "modelDir is required");
  }

  const entry = manifest[modelId];
  assertDirNotSymlinkOrCreate(modelDir);

  for (const fileSpec of entry.files) {
    const destPath = path.join(modelDir, modelId, ...fileSpec.path.split("/"));
    assertDirNotSymlinkOrCreate(path.dirname(destPath));

    // Skip if already present and verified
    try {
      const existing = lstatSync(destPath);
      if (existing.isSymbolicLink()) {
        throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused at weight destination");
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
    try {
      fd = openSync(
        tmpPath,
        constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | constants.O_NOFOLLOW,
        0o600,
      );
      const hasher = createHash("sha256");
      let totalWritten = 0;

      if (res.body && typeof res.body.getReader === "function") {
        const reader = res.body.getReader();
        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          const chunk = value instanceof Uint8Array ? value : new Uint8Array(value);
          totalWritten += chunk.byteLength;
          if (totalWritten > maxAllowed) {
            try {
              await reader.cancel();
            } catch {
              // best effort cancel
            }
            throw new KbSemanticError("E_DOWNLOAD_SIZE_EXCEEDED", "stream exceeded manifest byte cap");
          }
          hasher.update(chunk);
          writeSync(fd, chunk, 0, chunk.byteLength);
        }
      } else {
        const buf = new Uint8Array(await res.arrayBuffer());
        totalWritten = buf.byteLength;
        if (totalWritten > maxAllowed) {
          throw new KbSemanticError("E_DOWNLOAD_SIZE_EXCEEDED", "payload exceeded manifest byte cap");
        }
        hasher.update(buf);
        writeSync(fd, buf, 0, buf.byteLength);
      }

      if (totalWritten !== fileSpec.bytes) {
        throw new KbSemanticError("E_WEIGHT_SHA256_MISMATCH", "downloaded byte length mismatch");
      }
      const digest = hasher.digest("hex");
      if (digest !== fileSpec.sha256) {
        throw new KbSemanticError("E_WEIGHT_SHA256_MISMATCH", "downloaded sha256 mismatch");
      }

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
      chmodSync(destPath, 0o600);
    } catch (err) {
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

  return verifyModelDirIntegrity(modelDir, modelId, { manifest });
}

function parseArgs(argv) {
  const opts = {
    cmd: argv[0] || "",
    positional: [],
    workspace: process.cwd(),
    modelDir: undefined,
    model: DEFAULT_MODEL_ID,
    scope: "all",
    limit: 10,
    json: false,
    strictSemantic: false,
    rrfK: 60,
    wLex: 1.0,
    wVec: 1.0,
  };

  for (let i = 1; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--workspace") opts.workspace = argv[++i];
    else if (a === "--model-dir") opts.modelDir = argv[++i];
    else if (a === "--model") opts.model = argv[++i];
    else if (a === "--scope") opts.scope = argv[++i];
    else if (a === "--limit") opts.limit = Number(argv[++i]);
    else if (a === "--rrf-k") opts.rrfK = Number(argv[++i]);
    else if (a === "--w-lex") opts.wLex = Number(argv[++i]);
    else if (a === "--w-vec") opts.wVec = Number(argv[++i]);
    else if (a === "--json") opts.json = true;
    else if (a === "--strict-semantic") opts.strictSemantic = true;
    else if (a.startsWith("--")) {
      throw new KbSemanticError("E_UNKNOWN_FLAG", `unknown flag ${a}`);
    } else {
      opts.positional.push(a);
    }
  }
  return opts;
}

async function runCli(argv) {
  const opts = parseArgs(argv);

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
    const store = openStore({ workspaceRoot: opts.workspace, modelId: opts.model });
    if (store.skipped) {
      const out = { skipped: true, reason: store.reason };
      process.stdout.write(opts.json ? `${JSON.stringify(out)}\n` : `skipped (${store.reason})\n`);
      return 0;
    }

    const warnings = [...store.warnings];
    let embedder = null;
    let degraded = false;
    let reason = null;
    const resolvedDir = resolveModelDir(opts.modelDir);

    try {
      verifyModelDirIntegrity(resolvedDir, opts.model);
      embedder = createEmbedder({ modelDir: resolvedDir, modelId: opts.model });
    } catch (err) {
      const code = err instanceof KbSemanticError ? err.code : null;
      if (!opts.strictSemantic && (code === "E_OFFLINE_MODEL_MISSING" || code === "ERR_MODULE_NOT_FOUND")) {
        degraded = true;
        reason = code;
        warnings.push(
          `kb-semantic: WARN — semantic index unavailable (${code}) — falling back to lexical search`,
        );
      } else {
        store.close();
        throw err;
      }
    }

    try {
      let syncRes;
      try {
        syncRes = await syncCorpus(store, {
          scope: opts.scope,
          embedDocuments: embedder ? (texts) => embedder.embedDocuments(texts) : null,
        });
      } catch (err) {
        const code = err instanceof KbSemanticError ? err.code : null;
        if (!opts.strictSemantic && (code === "E_OFFLINE_MODEL_MISSING" || code === "ERR_MODULE_NOT_FOUND")) {
          degraded = true;
          reason = code;
          warnings.push(
            `kb-semantic: WARN — semantic index unavailable (${code}) — falling back to lexical search`,
          );
          syncRes = await syncCorpus(store, { scope: opts.scope, embedDocuments: null });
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
    const queryText = opts.positional.join(" ");
    const store = openStore({ workspaceRoot: opts.workspace, modelId: opts.model });
    if (store.skipped) {
      const out = { results: [], degraded: false, reason: store.reason, warnings: [] };
      process.stdout.write(opts.json ? `${JSON.stringify(out)}\n` : `skipped (${store.reason})\n`);
      return 0;
    }

    const resolvedDir = resolveModelDir(opts.modelDir);
    let embedder = null;
    try {
      // Check weights before creating embedder; tamper/symlink ALWAYS fail loud.
      if (resolvedDir) {
        try {
          verifyModelDirIntegrity(resolvedDir, opts.model);
          embedder = createEmbedder({ modelDir: resolvedDir, modelId: opts.model });
        } catch (err) {
          if (err instanceof KbSemanticError && err.code === "E_OFFLINE_MODEL_MISSING" && !opts.strictSemantic) {
            embedder = null;
          } else {
            throw err;
          }
        }
      }

      if (embedder) {
        try {
          await syncCorpus(store, {
            scope: opts.scope,
            embedDocuments: (texts) => embedder.embedDocuments(texts),
          });
        } catch (err) {
          if (err instanceof KbSemanticError && err.code === "ERR_MODULE_NOT_FOUND" && !opts.strictSemantic) {
            await syncCorpus(store, { scope: opts.scope, embedDocuments: null });
          } else {
            throw err;
          }
        }
      } else {
        await syncCorpus(store, { scope: opts.scope, embedDocuments: null });
      }

      const res = await hybridSearch({
        store,
        query: queryText,
        scope: opts.scope,
        limit: opts.limit,
        embedder,
        modelDir: resolvedDir,
        modelId: opts.model,
        strictSemantic: opts.strictSemantic,
        rrfK: opts.rrfK,
        wLex: opts.wLex,
        wVec: opts.wVec,
      });

      const allWarnings = [...store.warnings, ...res.warnings];
      const payload = { ...res, warnings: allWarnings };
      if (opts.json) {
        process.stdout.write(`${JSON.stringify(payload)}\n`);
      } else {
        for (const w of allWarnings) process.stdout.write(`${w}\n`);
        for (const item of payload.results) {
          process.stdout.write(`${item.path}\t${item.score.toFixed(6)}\t${item.title}\n`);
        }
      }
      return 0;
    } finally {
      if (embedder) await embedder.dispose();
      store.close();
    }
  }

  if (opts.cmd === "batch-bench") {
    // batch-bench always enforces strict semantic unless explicitly disabled (Stage 1 bench gate).
    const strict = true;
    const resolvedDir = resolveModelDir(opts.modelDir);
    verifyModelDirIntegrity(resolvedDir, opts.model);

    const store = openStore({ workspaceRoot: opts.workspace, modelId: opts.model });
    if (store.skipped) {
      throw new KbSemanticError("E_BARE_REPO_UNSUPPORTED", "batch-bench requires a non-bare workspace");
    }

    const embedder = createEmbedder({ modelDir: resolvedDir, modelId: opts.model });
    try {
      await syncCorpus(store, {
        scope: opts.scope,
        embedDocuments: (texts) => embedder.embedDocuments(texts),
      });

      const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
      for await (const line of rl) {
        const trimmed = line.trim();
        if (!trimmed) continue;
        const req = JSON.parse(trimmed);
        const res = await hybridSearch({
          store,
          query: req.query ?? "",
          scope: opts.scope,
          limit: opts.limit || 20,
          embedder,
          modelDir: resolvedDir,
          modelId: opts.model,
          strictSemantic: strict,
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
      const msg = err instanceof KbSemanticError ? err.message : `${code}: ${err instanceof Error ? err.message : String(err)}`;
      process.stderr.write(`kb-semantic-cli: ${msg}\n`);
      process.exitCode = 1;
    });
}
