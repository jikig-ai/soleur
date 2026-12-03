#!/usr/bin/env node
// Build-time SHA256-verified weight baker for Stage 3 (#13311, ADR-337).
// Executed ONLY inside Docker runner build above ARG BUILD_VERSION/BUILD_SHA,
// then deleted from /tmp/kb-bake (never shipped into /app/scripts/).
// Zero personal data, zero runtime egress, zero ONNX load during bake.

import { createHash, randomBytes } from "node:crypto";
import {
  chmodSync,
  closeSync,
  constants,
  fchmodSync,
  fdatasyncSync,
  fstatSync,
  lstatSync,
  mkdirSync,
  openSync,
  readFileSync,
  renameSync,
  unlinkSync,
  writeSync,
} from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  DEFAULT_MODEL_ID,
  MAX_MODEL_BUNDLE_BYTES,
  MODEL_MANIFEST,
  validateModelManifest,
  verifyModelDirIntegrity,
} from "../lib/kb-semantic/embedder.mjs";
import { KbSemanticError, stripTrailingSlashes } from "../lib/kb-semantic/paths.mjs";

const MAX_REDIRECTS = 5;
const TIMEOUT_MS = 120_000;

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
    throw new KbSemanticError("E_DISALLOWED_PORT", "download URL must use port 443");
  }
  const host = u.hostname.toLowerCase();
  const allowed =
    host === "huggingface.co" || host.endsWith(".huggingface.co") || host.endsWith(".hf.co");
  if (!allowed) {
    throw new KbSemanticError("E_DISALLOWED_HOST", "download URL host not in Hugging Face allowlist");
  }
  return u;
}

async function fetchWithValidatedRedirects(initialUrl) {
  let currentUrl = validateDownloadUrl(initialUrl).href;
  for (let hop = 0; hop <= MAX_REDIRECTS; hop++) {
    const res = await fetch(currentUrl, {
      method: "GET",
      redirect: "manual",
      credentials: "omit",
      headers: { "User-Agent": "soleur-kb-semantic-bake/1" },
      signal: AbortSignal.timeout(TIMEOUT_MS),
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
      currentUrl = validateDownloadUrl(new URL(loc, currentUrl).href).href;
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

function ensureDir(dirPath) {
  mkdirSync(dirPath, { recursive: true, mode: 0o755 });
  const st = lstatSync(dirPath);
  if (st.isSymbolicLink() || !st.isDirectory()) {
    throw new KbSemanticError("E_SYMLINK_REFUSED", "target model directory is invalid or symlink");
  }
  chmodSync(dirPath, 0o755);
}

async function downloadAndStageFile({ targetDir, modelId, revision, fileSpec, destPath }) {
  const url = `https://huggingface.co/${modelId}/resolve/${revision}/${fileSpec.path}`;
  const res = await fetchWithValidatedRedirects(url);
  const maxAllowed = Math.min(fileSpec.bytes, MAX_MODEL_BUNDLE_BYTES);
  const tmpPath = path.join(
    targetDir,
    `.tmp-bake-${process.pid}-${randomBytes(8).toString("hex")}`,
  );

  let fd = null;
  let reader = null;
  let createdTmp = false;
  try {
    fd = openSync(
      tmpPath,
      constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | constants.O_NOFOLLOW,
      0o644,
    );
    createdTmp = true;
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
      const buf = new Uint8Array(await res.arrayBuffer());
      totalWritten = buf.byteLength;
      if (totalWritten > maxAllowed) {
        throw new KbSemanticError("E_DOWNLOAD_SIZE_EXCEEDED", "payload exceeded manifest byte cap");
      }
      hasher.update(buf);
      writeAllSync(fd, buf);
    }

    if (totalWritten !== fileSpec.bytes) {
      throw new KbSemanticError("E_WEIGHT_SHA256_MISMATCH", `byte length mismatch for ${fileSpec.path}`);
    }
    const digest = hasher.digest("hex");
    if (digest !== fileSpec.sha256) {
      throw new KbSemanticError("E_WEIGHT_SHA256_MISMATCH", `sha256 mismatch for ${fileSpec.path}`);
    }

    fchmodSync(fd, 0o644);
    fdatasyncSync(fd);
    const fdStat = fstatSync(fd);

    ensureDir(path.dirname(destPath));
    const tmpStat = lstatSync(tmpPath);
    if (
      tmpStat.isSymbolicLink() ||
      !tmpStat.isFile() ||
      tmpStat.dev !== fdStat.dev ||
      tmpStat.ino !== fdStat.ino
    ) {
      createdTmp = false;
      throw new KbSemanticError("E_STAGING_TAMPER", "staging file identity changed before rename");
    }

    renameSync(tmpPath, destPath);
    createdTmp = false;
  } finally {
    if (reader) {
      try {
        await reader.cancel();
      } catch {
        // ignore cancel error
      }
    }
    if (fd !== null) {
      try {
        closeSync(fd);
      } catch {
        // ignore close error
      }
    }
    if (createdTmp) {
      try {
        unlinkSync(tmpPath);
      } catch {
        // ignore cleanup error
      }
    }
  }
}

function writeNoticeFile(targetDir) {
  const noticeSrc = fileURLToPath(new URL("../lib/kb-semantic/NOTICE", import.meta.url));
  const noticeBytes = readFileSync(noticeSrc);
  const destPath = path.join(targetDir, "NOTICE");
  const tmpPath = path.join(
    targetDir,
    `.tmp-notice-${process.pid}-${randomBytes(8).toString("hex")}`,
  );
  let fd = null;
  let createdTmp = false;
  try {
    fd = openSync(
      tmpPath,
      constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | constants.O_NOFOLLOW,
      0o644,
    );
    createdTmp = true;
    writeAllSync(fd, noticeBytes);
    fchmodSync(fd, 0o644);
    fdatasyncSync(fd);
    renameSync(tmpPath, destPath);
    createdTmp = false;
  } finally {
    if (fd !== null) {
      try {
        closeSync(fd);
      } catch {
        // ignore
      }
    }
    if (createdTmp) {
      try {
        unlinkSync(tmpPath);
      } catch {
        // ignore
      }
    }
  }
}

async function main() {
  const rawTarget = process.argv[2];
  if (!rawTarget || rawTarget.trim() === "") {
    console.error("Usage: node bake-kb-semantic-weights.mjs <target-models-dir>");
    process.exit(2);
  }
  const targetDir = stripTrailingSlashes(path.resolve(rawTarget.trim()));
  validateModelManifest(MODEL_MANIFEST);
  const entry = MODEL_MANIFEST[DEFAULT_MODEL_ID];
  if (!entry) {
    throw new KbSemanticError("E_UNKNOWN_MODEL", `missing manifest entry for ${DEFAULT_MODEL_ID}`);
  }

  ensureDir(targetDir);
  const modelSubdir = path.join(targetDir, ...DEFAULT_MODEL_ID.split("/"));
  ensureDir(modelSubdir);

  for (const fileSpec of entry.files) {
    const destPath = path.join(modelSubdir, ...fileSpec.path.split("/"));
    await downloadAndStageFile({
      targetDir,
      modelId: DEFAULT_MODEL_ID,
      revision: entry.revision,
      fileSpec,
      destPath,
    });
  }

  // Place NOTICE in <targetDir>/NOTICE (outside Xenova/all-MiniLM-L6-v2/) so
  // verifyModelDirIntegrity() sees only the 5 manifest files inside the model subdir.
  writeNoticeFile(targetDir);

  verifyModelDirIntegrity(targetDir, DEFAULT_MODEL_ID, { manifest: MODEL_MANIFEST });
  const totalBytes = entry.files.reduce((sum, f) => sum + f.bytes, 0);
  console.log(
    JSON.stringify({
      ok: true,
      modelId: DEFAULT_MODEL_ID,
      revision: entry.revision,
      files: entry.files.length,
      totalBytes,
      targetDir,
    }),
  );
}

main().catch((err) => {
  console.error(`bake-kb-semantic-weights FAILED: ${err?.code || "ERR"} ${err?.message || err}`);
  process.exit(1);
});
