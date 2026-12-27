import { createHash } from "node:crypto";
import { closeSync, constants, fstatSync, lstatSync, openSync, readdirSync, readSync, realpathSync } from "node:fs";
import os from "node:os";
import path from "node:path";
import { KbSemanticError, assertContained, stripTrailingSlashes } from "./paths.mjs";

export const MAX_MODEL_BUNDLE_BYTES = 47_185_920; // 45 MiB hard cap
export const ALLOWED_MODEL_LICENSES = Object.freeze(new Set(["MIT", "Apache-2.0"]));
export const DEFAULT_MODEL_ID = "Xenova/all-MiniLM-L6-v2";

// Pinned quantized INT8 ONNX models verified against Hugging Face revisions.
export const MODEL_MANIFEST = Object.freeze({
  "Xenova/bge-small-en-v1.5": Object.freeze({
    modelId: "Xenova/bge-small-en-v1.5",
    revision: "ea104dacec62c0de699686887e3f920caeb4f3e3",
    license: "MIT",
    dimensions: 384,
    pooling: "cls",
    normalize: true,
    queryPrefix: "Represent this sentence for searching relevant passages: ",
    files: Object.freeze([
      Object.freeze({
        path: "onnx/model_quantized.onnx",
        bytes: 34_014_426,
        sha256: "6c9c6101a956d62dfb5e7190c538226c0c5bb9cb27b651234b6df063ee7dbfe4",
      }),
      Object.freeze({
        path: "config.json",
        bytes: 683,
        sha256: "fa73f90bf92c8cace1fbcb709626306f2bdbc9ea3e5b5f94b440df9b6aa56350",
      }),
      Object.freeze({
        path: "tokenizer.json",
        bytes: 711_396,
        sha256: "d241a60d5e8f04cc1b2b3e9ef7a4921b27bf526d9f6050ab90f9267a1f9e5c66",
      }),
      Object.freeze({
        path: "tokenizer_config.json",
        bytes: 366,
        sha256: "9261e7d79b44c8195c1cada2b453e55b00aeb81e907a6664974b4d7776172ab3",
      }),
      Object.freeze({
        path: "special_tokens_map.json",
        bytes: 125,
        sha256: "b6d346be366a7d1d48332dbc9fdf3bf8960b5d879522b7799ddba59e76237ee3",
      }),
    ]),
  }),
  "Xenova/all-MiniLM-L6-v2": Object.freeze({
    modelId: "Xenova/all-MiniLM-L6-v2",
    revision: "751bff37182d3f1213fa05d7196b954e230abad9",
    license: "Apache-2.0",
    dimensions: 384,
    pooling: "mean",
    normalize: true,
    queryPrefix: "",
    files: Object.freeze([
      Object.freeze({
        path: "onnx/model_quantized.onnx",
        bytes: 22_972_370,
        sha256: "afdb6f1a0e45b715d0bb9b11772f032c399babd23bfc31fed1c170afc848bdb1",
      }),
      Object.freeze({
        path: "config.json",
        bytes: 650,
        sha256: "7135149f7cffa1a573466c6e4d8423ed73b62fd2332c575bf738a0d033f70df7",
      }),
      Object.freeze({
        path: "tokenizer.json",
        bytes: 711_661,
        sha256: "da0e79933b9ed51798a3ae27893d3c5fa4a201126cef75586296df9b4d2c62a0",
      }),
      Object.freeze({
        path: "tokenizer_config.json",
        bytes: 366,
        sha256: "9261e7d79b44c8195c1cada2b453e55b00aeb81e907a6664974b4d7776172ab3",
      }),
      Object.freeze({
        path: "special_tokens_map.json",
        bytes: 125,
        sha256: "b6d346be366a7d1d48332dbc9fdf3bf8960b5d879522b7799ddba59e76237ee3",
      }),
    ]),
  }),
});

const MODEL_ID_RE = /^[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+$/;
const REVISION_RE = /^[0-9a-f]{40}$/;

function isSafeRelativeManifestPath(p) {
  if (typeof p !== "string" || p.length === 0) return false;
  if (p.includes("\0") || p.includes("\\") || p.startsWith("/")) return false;
  const segs = p.split("/");
  return segs.every((s) => s.length > 0 && s !== "." && s !== "..");
}

export function validateModelManifest(manifest = MODEL_MANIFEST) {
  if (!manifest || typeof manifest !== "object") {
    throw new KbSemanticError("E_INVALID_MODEL_MANIFEST", "manifest must be an object");
  }
  const pairs = Object.entries(manifest);
  if (pairs.length === 0) {
    throw new KbSemanticError("E_INVALID_MODEL_MANIFEST", "manifest has no models");
  }
  for (const [key, entry] of pairs) {
    if (!entry || typeof entry !== "object") {
      throw new KbSemanticError("E_INVALID_MODEL_MANIFEST", "manifest entry must be an object");
    }
    if (
      typeof entry.modelId !== "string" ||
      !MODEL_ID_RE.test(entry.modelId) ||
      !isSafeRelativeManifestPath(entry.modelId) ||
      entry.modelId !== key
    ) {
      throw new KbSemanticError("E_INVALID_MODEL_MANIFEST", "invalid manifest modelId");
    }
    if (typeof entry.revision !== "string" || !REVISION_RE.test(entry.revision)) {
      throw new KbSemanticError("E_INVALID_MODEL_MANIFEST", "invalid manifest revision");
    }
    if (!Number.isSafeInteger(entry.dimensions) || entry.dimensions < 1 || entry.dimensions > 4096) {
      throw new KbSemanticError("E_INVALID_MODEL_MANIFEST", "invalid manifest dimensions");
    }
    if (!ALLOWED_MODEL_LICENSES.has(entry.license)) {
      throw new KbSemanticError("E_INVALID_MODEL_MANIFEST", "non-permissive model license");
    }
    if (entry.pooling !== "cls" && entry.pooling !== "mean") {
      throw new KbSemanticError("E_INVALID_MODEL_MANIFEST", "unsupported pooling mode");
    }
    if (!Array.isArray(entry.files) || entry.files.length === 0) {
      throw new KbSemanticError("E_INVALID_MODEL_MANIFEST", "model manifest has no files");
    }
    let totalBytes = 0;
    const seenPaths = new Set();
    for (const f of entry.files) {
      if (!isSafeRelativeManifestPath(f.path) || seenPaths.has(f.path)) {
        throw new KbSemanticError("E_INVALID_MODEL_MANIFEST", "invalid or duplicate manifest file path");
      }
      seenPaths.add(f.path);
      if (!Number.isInteger(f.bytes) || f.bytes <= 0) {
        throw new KbSemanticError("E_INVALID_MODEL_MANIFEST", "invalid manifest file byte size");
      }
      if (typeof f.sha256 !== "string" || !/^[0-9a-f]{64}$/.test(f.sha256)) {
        throw new KbSemanticError("E_INVALID_MODEL_MANIFEST", "invalid manifest file sha256");
      }
      totalBytes += f.bytes;
    }
    if (totalBytes > MAX_MODEL_BUNDLE_BYTES) {
      throw new KbSemanticError("E_INVALID_MODEL_MANIFEST", "model bundle exceeds 45 MiB cap");
    }
  }
  return true;
}

function assertDirNotSymlink(dirPath) {
  let st;
  try {
    st = lstatSync(stripTrailingSlashes(dirPath));
  } catch (err) {
    if (err && err.code === "ENOENT") {
      throw new KbSemanticError("E_OFFLINE_MODEL_MISSING", "local model weights not found");
    }
    throw err;
  }
  if (st.isSymbolicLink()) {
    throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused in model directory");
  }
  if (!st.isDirectory()) {
    throw new KbSemanticError("E_OFFLINE_MODEL_MISSING", "model path is not a directory");
  }
}

/**
 * Stream-hashes a regular file via O_NOFOLLOW in 64 KiB chunks after checking
 * fstatSync(fd).size === expectedBytes so oversized/tampered files fail without
 * buffering tens of MiB into JS heap.
 */
export function verifyFileNoFollowSha256(absFile, expectedBytes, expectedSha256) {
  let fd;
  try {
    fd = openSync(absFile, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  } catch (err) {
    if (err && (err.code === "ELOOP" || err.code === "EMLINK")) {
      throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused while reading model file");
    }
    if (err && err.code === "ENOENT") {
      throw new KbSemanticError("E_OFFLINE_MODEL_MISSING", "required model file missing");
    }
    throw err;
  }

  try {
    const st = fstatSync(fd);
    if (!st.isFile()) {
      throw new KbSemanticError("E_NOT_REGULAR_FILE", "non-regular model file refused");
    }
    if (st.size !== expectedBytes) {
      throw new KbSemanticError("E_WEIGHT_SHA256_MISMATCH", "model file byte length mismatch");
    }
    const hasher = createHash("sha256");
    const chunkBuf = Buffer.allocUnsafe(65_536);
    let totalRead = 0;
    while (true) {
      const n = readSync(fd, chunkBuf, 0, chunkBuf.length, null);
      if (n === 0) break;
      totalRead += n;
      if (totalRead > expectedBytes) {
        throw new KbSemanticError("E_WEIGHT_SHA256_MISMATCH", "model file byte length mismatch");
      }
      hasher.update(chunkBuf.subarray(0, n));
    }
    if (totalRead !== expectedBytes) {
      throw new KbSemanticError("E_WEIGHT_SHA256_MISMATCH", "model file byte length mismatch");
    }
    const digest = hasher.digest("hex");
    if (digest !== expectedSha256) {
      throw new KbSemanticError("E_WEIGHT_SHA256_MISMATCH", "model file sha256 mismatch");
    }
    return totalRead;
  } finally {
    closeSync(fd);
  }
}

function assertNoUnexpectedModelFiles(modelRootAbs, allowedFileSet) {
  const walk = (dirAbs, relPrefix) => {
    const entries = readdirSync(dirAbs, { withFileTypes: true });
    for (const entry of entries) {
      const childAbs = path.join(dirAbs, entry.name);
      const childRel = relPrefix ? `${relPrefix}/${entry.name}` : entry.name;
      const st = lstatSync(childAbs);
      if (st.isSymbolicLink()) {
        throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused in model directory");
      }
      if (st.isDirectory()) {
        walk(childAbs, childRel);
      } else if (!allowedFileSet.has(childRel)) {
        throw new KbSemanticError("E_UNEXPECTED_MODEL_FILE", "unmanifested file present in model directory");
      }
    }
  };
  walk(modelRootAbs, "");
}

export function verifyModelDirIntegrity(
  modelDir,
  modelId = DEFAULT_MODEL_ID,
  { manifest = MODEL_MANIFEST } = {},
) {
  validateModelManifest(manifest);
  if (!Object.hasOwn(manifest, modelId)) {
    throw new KbSemanticError("E_UNKNOWN_MODEL", "unknown model id");
  }
  if (typeof modelDir !== "string" || modelDir.trim() === "" || modelDir.includes("\0")) {
    throw new KbSemanticError("E_OFFLINE_MODEL_MISSING", "model directory is not configured");
  }

  const normalizedModelDir = stripTrailingSlashes(path.resolve(modelDir.trim()));
  const entry = manifest[modelId];
  assertDirNotSymlink(normalizedModelDir);

  // Verify intermediate model directory segments are not symlinks and remain contained under modelDir.
  const realModelDir = realpathSync(normalizedModelDir);
  const modelParts = modelId.split("/");
  let cur = normalizedModelDir;
  for (const part of modelParts) {
    cur = path.join(cur, part);
    assertDirNotSymlink(cur);
  }
  assertContained(realModelDir, cur);

  const allowedFileSet = new Set();
  let totalBytes = 0;
  for (const fileSpec of entry.files) {
    allowedFileSet.add(fileSpec.path);
    const relParts = fileSpec.path.split("/");
    let dirCheck = cur;
    for (let i = 0; i < relParts.length - 1; i++) {
      dirCheck = path.join(dirCheck, relParts[i]);
      assertDirNotSymlink(dirCheck);
    }

    const absFile = path.join(cur, ...relParts);
    totalBytes += verifyFileNoFollowSha256(absFile, fileSpec.bytes, fileSpec.sha256);
  }

  // Reject any unmanifested sibling file that transformers.js could implicitly load.
  assertNoUnexpectedModelFiles(cur, allowedFileSet);

  return {
    ok: true,
    modelId,
    modelDir: normalizedModelDir,
    totalBytes,
    filesVerified: entry.files.length,
  };
}

function l2Normalize(vec) {
  let sumSq = 0;
  for (let i = 0; i < vec.length; i++) {
    const v = vec[i];
    if (!Number.isFinite(v)) {
      vec.fill(0);
      return vec;
    }
    sumSq += v * v;
  }
  const norm = Math.sqrt(sumSq);
  if (!Number.isFinite(norm) || norm === 0) {
    vec.fill(0);
    return vec;
  }
  if (Math.abs(norm - 1.0) > 1e-4) {
    for (let i = 0; i < vec.length; i++) vec[i] /= norm;
  }
  return vec;
}

export function createEmbedder({
  modelDir,
  modelId = DEFAULT_MODEL_ID,
  manifest = MODEL_MANIFEST,
  importTransformers = null,
  intraOpNumThreads = undefined,
  preVerified = false,
} = {}) {
  validateModelManifest(manifest);
  if (!Object.hasOwn(manifest, modelId)) {
    throw new KbSemanticError("E_UNKNOWN_MODEL", "unknown model id");
  }
  const entry = manifest[modelId];
  const cpuCount = Math.max(1, os.cpus().length || 1);
  const rawThreads = intraOpNumThreads === undefined ? cpuCount : Number(intraOpNumThreads);
  const clampedThreads = Number.isFinite(rawThreads)
    ? Math.max(1, Math.min(2, Math.floor(rawThreads)))
    : Math.min(2, cpuCount);

  let initPromise = null;
  let pipeInstance = null;
  let queueTail = Promise.resolve();
  let disposed = false;

  const enqueue = (fn) => {
    const run = queueTail.then(fn);
    // Non-poisoning tail (workspace-permission-lock.ts precedent): one failure never breaks subsequent callers.
    queueTail = run.catch(() => {});
    return run;
  };

  const loadVerifiedPipeline = async () => {
    if (disposed) {
      throw new KbSemanticError("E_EMBEDDER_DISPOSED", "embedder has been disposed");
    }
    if (pipeInstance) return pipeInstance;
    if (initPromise) return initPromise;

    initPromise = (async () => {
      const normalizedModelDir = preVerified
        ? stripTrailingSlashes(path.resolve(String(modelDir ?? "").trim()))
        : verifyModelDirIntegrity(modelDir, modelId, { manifest }).modelDir;

      // Must be set BEFORE importing @huggingface/transformers so module-load telemetry checks see it.
      process.env.HF_HUB_DISABLE_TELEMETRY = "1";

      let tf;
      try {
        tf = importTransformers ? await importTransformers() : await import("@huggingface/transformers");
      } catch (err) {
        if (err && (err.code === "ERR_MODULE_NOT_FOUND" || err.code === "MODULE_NOT_FOUND")) {
          throw new KbSemanticError("ERR_MODULE_NOT_FOUND", "transformers runtime dependency not installed");
        }
        throw err;
      }

      const env = tf.env;
      env.allowRemoteModels = false;
      env.allowLocalModels = true;
      env.useFSCache = false;
      env.useBrowserCache = false;
      env.localModelPath = normalizedModelDir;
      env.cacheDir = normalizedModelDir;

      const pipe = await tf.pipeline("feature-extraction", modelId, {
        dtype: "q8",
        local_files_only: true,
        session_options: {
          intraOpNumThreads: clampedThreads,
          interOpNumThreads: 1,
          executionMode: "sequential",
        },
      });
      pipeInstance = pipe;
      return pipe;
    })();

    try {
      return await initPromise;
    } catch (err) {
      initPromise = null;
      throw err;
    }
  };

  const runBatch = async (texts) => {
    const pipe = await loadVerifiedPipeline();
    const out = await pipe(texts, { pooling: entry.pooling, normalize: entry.normalize });
    try {
      const data = out?.data;
      const dims = entry.dimensions;
      if (!data || typeof data.subarray !== "function" || data.length < texts.length * dims) {
        throw new KbSemanticError("E_EMBED_OUTPUT_INVALID", "embedder returned truncated tensor output");
      }
      const vectors = new Array(texts.length);
      for (let i = 0; i < texts.length; i++) {
        const slice = new Float32Array(dims);
        slice.set(data.subarray(i * dims, (i + 1) * dims));
        vectors[i] = l2Normalize(slice);
      }
      return vectors;
    } finally {
      if (out && typeof out.dispose === "function") {
        try {
          out.dispose();
        } catch {
          // ignore tensor dispose errors
        }
      }
    }
  };

  return {
    modelId,
    dimensions: entry.dimensions,
    pooling: entry.pooling,
    intraOpNumThreads: clampedThreads,

    async embedQuery(text) {
      const prefixed = entry.queryPrefix ? `${entry.queryPrefix}${text}` : String(text);
      const res = await enqueue(() => runBatch([prefixed]));
      return res[0];
    },

    async embedDocuments(texts, { batchSize = 16 } = {}) {
      if (!Array.isArray(texts) || texts.length === 0) return [];
      const bs = Math.max(1, Math.min(64, Number(batchSize) || 16));
      // Sort indices by text length descending so mini-batches minimize padding overhead.
      const order = texts.map((t, idx) => {
        const text = String(t);
        return { idx, text, len: text.length };
      });
      order.sort((a, b) => b.len - a.len);

      const results = new Array(texts.length);
      for (let i = 0; i < order.length; i += bs) {
        const batch = order.slice(i, i + bs);
        const batchTexts = batch.map((b) => b.text);
        const vecs = await enqueue(() => runBatch(batchTexts));
        for (let j = 0; j < batch.length; j++) {
          results[batch[j].idx] = vecs[j];
        }
      }
      return results;
    },

    async dispose() {
      disposed = true;
      await queueTail;
      try {
        if (pipeInstance && typeof pipeInstance.dispose === "function") {
          await pipeInstance.dispose();
        }
      } finally {
        pipeInstance = null;
        initPromise = null;
      }
    },
  };
}
