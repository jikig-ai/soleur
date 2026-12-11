#!/usr/bin/env node
// Build-time weight baker for Stage 3 KB semantic search (#13311, ADR-337, CTO T4/S1).
// Downloads SHA256-pinned Xenova/all-MiniLM-L6-v2 weights from Hugging Face Hub
// into /usr/local/share/soleur/models/ with full security parity against kb-semantic-cli.mjs:
// - HTTPS port-443 strict Hugging Face host allowlist + empty userinfo
// - redirect: "manual" (max 5 hops), credentials: "omit", AbortSignal.timeout
// - streaming byte cap + SHA-256 verification before atomic rename
// - O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o755 dirs / 0o644 files, zero ONNX load
// - parent NOTICE + final verifyModelDirIntegrity()

import { createHash, randomBytes } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  DEFAULT_MODEL_ID,
  MODEL_MANIFEST,
  verifyModelDirIntegrity,
} from "../lib/kb-semantic/embedder.mjs";
import { KbSemanticError } from "../lib/kb-semantic/paths.mjs";

const ALLOWED_HF_HOSTS = new Set(["huggingface.co", "hf.co"]);
const MAX_REDIRECTS = 5;
const FETCH_TIMEOUT_MS = 120_000;

export function isAllowedHfHost(hostname) {
  const h = String(hostname || "").toLowerCase();
  if (ALLOWED_HF_HOSTS.has(h)) return true;
  return h.endsWith(".hf.co") || h.endsWith(".huggingface.co");
}

export function validateDownloadUrl(rawUrl) {
  let u;
  try {
    u = new URL(rawUrl);
  } catch {
    throw new KbSemanticError("E_INVALID_DOWNLOAD_URL", `invalid URL: ${rawUrl}`);
  }
  if (u.protocol !== "https:") {
    throw new KbSemanticError("E_INVALID_DOWNLOAD_URL", `non-HTTPS URL refused: ${u.protocol}`);
  }
  if (u.port !== "" && u.port !== "443") {
    throw new KbSemanticError("E_INVALID_DOWNLOAD_URL", `non-443 port refused: ${u.port}`);
  }
  if (u.username !== "" || u.password !== "") {
    throw new KbSemanticError("E_INVALID_DOWNLOAD_URL", "URL userinfo refused");
  }
  if (!isAllowedHfHost(u.hostname)) {
    throw new KbSemanticError("E_HOST_NOT_ALLOWED", `host not in HF allowlist: ${u.hostname}`);
  }
  return u;
}

export async function fetchWithValidatedRedirects(initialUrl, fetchImpl = fetch) {
  let current = validateDownloadUrl(initialUrl);
  for (let hop = 0; hop <= MAX_REDIRECTS; hop++) {
    const res = await fetchImpl(current.href, {
      method: "GET",
      redirect: "manual",
      credentials: "omit",
      headers: { "user-agent": "soleur-kb-semantic-bake/1.0" },
      signal: AbortSignal.timeout(FETCH_TIMEOUT_MS),
    });
    if (res.status >= 300 && res.status < 400) {
      const loc = res.headers.get("location");
      await res.body?.cancel?.().catch(() => {});
      if (!loc) {
        throw new KbSemanticError("E_DOWNLOAD_FAILED", `redirect ${res.status} without Location`);
      }
      if (hop === MAX_REDIRECTS) {
        throw new KbSemanticError("E_TOO_MANY_REDIRECTS", `exceeded ${MAX_REDIRECTS} redirects`);
      }
      current = validateDownloadUrl(new URL(loc, current).href);
      continue;
    }
    if (!res.ok) {
      await res.body?.cancel?.().catch(() => {});
      throw new KbSemanticError("E_DOWNLOAD_FAILED", `HTTP ${res.status} fetching ${current.pathname}`);
    }
    return res;
  }
  throw new KbSemanticError("E_TOO_MANY_REDIRECTS", "redirect loop");
}

function ensureDir0755(dirPath) {
  fs.mkdirSync(dirPath, { recursive: true, mode: 0o755 });
  fs.chmodSync(dirPath, 0o755);
}

async function atomicWriteFile(destPath, writeStreamFn) {
  const dir = path.dirname(destPath);
  ensureDir0755(dir);
  const tmpPath = path.join(dir, `.tmp-${process.pid}-${randomBytes(8).toString("hex")}`);
  const flags =
    fs.constants.O_WRONLY | fs.constants.O_CREAT | fs.constants.O_EXCL | fs.constants.O_NOFOLLOW;
  let fd = null;
  try {
    fd = fs.openSync(tmpPath, flags, 0o644);
    await writeStreamFn(fd);
    fs.fchmodSync(fd, 0o644);
    fs.closeSync(fd);
    fd = null;
    fs.renameSync(tmpPath, destPath);
  } catch (err) {
    if (fd !== null) {
      try {
        fs.closeSync(fd);
      } catch {
        // ignore close error
      }
    }
    try {
      fs.unlinkSync(tmpPath);
    } catch {
      // ignore cleanup error
    }
    throw err;
  }
}

export async function downloadAndStageFile(modelId, revision, fileEntry, modelSubdir, fetchImpl = fetch) {
  const url = `https://huggingface.co/${modelId}/resolve/${revision}/${fileEntry.path}`;
  const destPath = path.join(modelSubdir, ...fileEntry.path.split("/"));
  const res = await fetchWithValidatedRedirects(url, fetchImpl);
  const cl = res.headers.get("content-length");
  if (cl !== null) {
    const parsed = Number(cl);
    if (Number.isFinite(parsed) && parsed > fileEntry.bytes) {
      await res.body?.cancel?.().catch(() => {});
      throw new KbSemanticError(
        "E_WEIGHT_SIZE_MISMATCH",
        `${fileEntry.path}: Content-Length ${parsed} exceeds pinned ${fileEntry.bytes}`,
      );
    }
  }
  if (!res.body) {
    throw new KbSemanticError("E_DOWNLOAD_FAILED", `${fileEntry.path}: response body missing`);
  }

  await atomicWriteFile(destPath, async (fd) => {
    const hash = createHash("sha256");
    let totalBytes = 0;
    for await (const chunk of res.body) {
      const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
      totalBytes += buf.length;
      if (totalBytes > fileEntry.bytes) {
        await res.body?.cancel?.().catch(() => {});
        throw new KbSemanticError(
          "E_WEIGHT_SIZE_MISMATCH",
          `${fileEntry.path}: streamed bytes ${totalBytes} exceeded pinned ${fileEntry.bytes}`,
        );
      }
      hash.update(buf);
      fs.writeSync(fd, buf, 0, buf.length);
    }
    if (totalBytes !== fileEntry.bytes) {
      throw new KbSemanticError(
        "E_WEIGHT_SIZE_MISMATCH",
        `${fileEntry.path}: expected ${fileEntry.bytes} bytes, got ${totalBytes}`,
      );
    }
    const actualSha = hash.digest("hex");
    if (actualSha !== fileEntry.sha256) {
      throw new KbSemanticError(
        "E_WEIGHT_SHA256_MISMATCH",
        `${fileEntry.path}: sha256 mismatch (expected ${fileEntry.sha256}, got ${actualSha})`,
      );
    }
  });
}

export async function bakeModelWeights(targetDir, opts = {}) {
  const modelId = opts.modelId ?? DEFAULT_MODEL_ID;
  const manifest = opts.manifest ?? MODEL_MANIFEST;
  const fetchImpl = opts.fetchImpl ?? fetch;
  const noticeSourcePath =
    opts.noticeSourcePath ?? fileURLToPath(new URL("../lib/kb-semantic/NOTICE", import.meta.url));

  const entry = manifest[modelId];
  if (!entry) {
    throw new KbSemanticError("E_UNKNOWN_MODEL", `model ${modelId} not in MODEL_MANIFEST`);
  }

  process.umask(0o022);
  ensureDir0755(targetDir);
  const parts = modelId.split("/");
  let cur = targetDir;
  for (const seg of parts) {
    cur = path.join(cur, seg);
    ensureDir0755(cur);
  }
  const modelSubdir = cur;

  for (const fileEntry of entry.files) {
    await downloadAndStageFile(modelId, entry.revision, fileEntry, modelSubdir, fetchImpl);
  }

  const noticeBytes = fs.readFileSync(noticeSourcePath);
  await atomicWriteFile(path.join(targetDir, "NOTICE"), async (fd) => {
    fs.writeSync(fd, noticeBytes, 0, noticeBytes.length);
  });

  return verifyModelDirIntegrity(targetDir, modelId, { manifest });
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const targetDir = process.argv[2] || "/usr/local/share/soleur/models";
  bakeModelWeights(targetDir)
    .then((verified) => {
      console.log(
        JSON.stringify({
          status: "baked",
          modelId: verified.modelId,
          targetDir,
          files: verified.filesVerified,
          totalBytes: verified.totalBytes,
        }),
      );
    })
    .catch((err) => {
      console.error(
        JSON.stringify({
          status: "error",
          code: err?.code || "E_BAKE_FAILED",
          message: String(err?.message || err),
        }),
      );
      process.exit(1);
    });
}
