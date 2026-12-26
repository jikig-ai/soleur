import { createHash, randomUUID } from "node:crypto";
import { closeSync, constants, fchmodSync, fstatSync, lstatSync, openSync, statSync, unlinkSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import {
  DEFAULT_MAX_FILE_BYTES,
  KbSemanticError,
  assertContained,
  collectIndexableMarkdownFiles,
  getScopeRange,
  readFileNoFollow,
  resolveCachePaths,
} from "./paths.mjs";

export const SCHEMA_VERSION = 2;
export const DEFAULT_MAX_BYTES = 256 * 1024 * 1024;
export const DEFAULT_MAX_EMBEDDED_CHUNKS_PER_DOC = 6;
const MAX_CACHED_MATRICES = 8;
const MAX_VECTOR_CACHE_BYTES = 64 * 1024 * 1024;

// Bounded-LRU cache of flat contiguous Float32Array vector matrices per (dbPath, scope, modelId).
// Validated against (dbInode, persisted meta.write_gen, PRAGMA data_version) so reopens,
// external writes, Art. 17 deletions, and partial-batch throws never serve stale vectors.
const vectorMatrixLru = new Map();
let vectorCacheBytes = 0;

export function clearVectorCache(dbPath = null) {
  if (dbPath === null) {
    vectorMatrixLru.clear();
    vectorCacheBytes = 0;
    return;
  }
  const prefix = `${dbPath}::`;
  for (const [key, entry] of vectorMatrixLru.entries()) {
    if (key.startsWith(prefix)) {
      vectorMatrixLru.delete(key);
      vectorCacheBytes = Math.max(0, vectorCacheBytes - (entry?.byteLength ?? 0));
    }
  }
}

function evictVectorCacheIfNeeded(keepKey = null) {
  while (vectorMatrixLru.size > MAX_CACHED_MATRICES || vectorCacheBytes > MAX_VECTOR_CACHE_BYTES) {
    let victimKey = undefined;
    for (const k of vectorMatrixLru.keys()) {
      if (k !== keepKey || vectorMatrixLru.size === 1) {
        victimKey = k;
        break;
      }
    }
    if (victimKey === undefined) break;
    // If the single newest entry itself exceeds MAX_VECTOR_CACHE_BYTES, drop it so we don't exceed cap.
    const entry = vectorMatrixLru.get(victimKey);
    vectorMatrixLru.delete(victimKey);
    vectorCacheBytes = Math.max(0, vectorCacheBytes - (entry?.byteLength ?? 0));
  }
}

function isHighSurrogate(code) {
  return code >= 0xd800 && code <= 0xdbff;
}

function isLowSurrogate(code) {
  return code >= 0xdc00 && code <= 0xdfff;
}

function safeSliceEnd(str, start, end) {
  if (end <= start || end >= str.length) return end;
  if (isHighSurrogate(str.charCodeAt(end - 1)) && isLowSurrogate(str.charCodeAt(end))) {
    return end - 1 > start ? end - 1 : end + 1;
  }
  return end;
}

function safeSliceStart(str, start) {
  if (start <= 0 || start >= str.length) return start;
  if (isLowSurrogate(str.charCodeAt(start)) && isHighSurrogate(str.charCodeAt(start - 1))) {
    return start + 1;
  }
  return start;
}

function unquoteScalar(raw) {
  const s = raw.trim();
  if ((s.startsWith('"') && s.endsWith('"')) || (s.startsWith("'") && s.endsWith("'"))) {
    return s.slice(1, -1);
  }
  return s;
}

function parseFrontmatter(normalized) {
  const lines = normalized.split("\n");
  if (lines.length < 3 || lines[0].trim() !== "---") {
    return { meta: {}, body: normalized };
  }
  let closeIdx = -1;
  for (let i = 1; i < lines.length; i++) {
    if (lines[i].trim() === "---") {
      closeIdx = i;
      break;
    }
  }
  if (closeIdx === -1) {
    return { meta: {}, body: normalized };
  }

  const meta = {};
  let activeKey = null;
  let activeMode = null; // "list" | "block"
  for (let i = 1; i < closeIdx; i++) {
    const line = lines[i];
    if (/^\s*#/.test(line) || line.trim() === "") continue;

    if (activeKey && activeMode === "list" && /^\s*-\s+/.test(line)) {
      const item = unquoteScalar(line.replace(/^\s*-\s+/, ""));
      if (!Array.isArray(meta[activeKey])) meta[activeKey] = [];
      meta[activeKey].push(item);
      continue;
    }
    if (activeKey && activeMode === "block" && /^\s+/.test(line)) {
      meta[activeKey] = meta[activeKey] ? `${meta[activeKey]} ${line.trim()}` : line.trim();
      continue;
    }

    const match = /^([A-Za-z0-9_-]+)\s*:\s*(.*)$/.exec(line);
    if (!match) {
      activeKey = null;
      activeMode = null;
      continue;
    }
    const key = match[1].toLowerCase();
    const rest = match[2].trim();
    if (rest === "" || rest === "|" || rest === ">" || rest === "|-" || rest === ">-") {
      activeKey = key;
      activeMode = rest === "" ? "list" : "block";
      meta[key] = rest === "" ? [] : "";
    } else if (rest.startsWith("[") && rest.endsWith("]")) {
      activeKey = null;
      activeMode = null;
      const inner = rest.slice(1, -1).trim();
      meta[key] = inner
        ? inner
            .split(",")
            .map((v) => unquoteScalar(v))
            .filter(Boolean)
        : [];
    } else {
      activeKey = null;
      activeMode = null;
      meta[key] = unquoteScalar(rest);
    }
  }

  const body = lines.slice(closeIdx + 1).join("\n").replace(/^\n+/, "");
  return { meta, body };
}

function stringifyMetaField(val) {
  if (Array.isArray(val)) return val.join(", ");
  if (typeof val === "string") return val;
  return "";
}

/**
 * Splits a Markdown document into deterministic ~1,800-char overlapping chunks
 * (200-char overlap), capturing YAML frontmatter fields into Chunk 0 and
 * preserving active heading breadcrumbs outside fenced code blocks.
 */
export function chunkMarkdown(content, { chunkSize = 1800, overlap = 200 } = {}) {
  const normalized = String(content ?? "")
    .replace(/^\uFEFF/, "")
    .replace(/\r\n?/g, "\n");
  if (normalized.trim() === "") {
    return { title: "", tags: "", chunks: [] };
  }

  const { meta, body } = parseFrontmatter(normalized);

  // Extract fallback title from first ATX H1 outside code fences if frontmatter lacks title.
  let title = stringifyMetaField(meta.title);
  const tags = stringifyMetaField(meta.tags);
  const metaParts = [];
  if (title) metaParts.push(`Title: ${title}`);
  if (tags) metaParts.push(`Tags: ${tags}`);
  if (meta.category) metaParts.push(`Category: ${stringifyMetaField(meta.category)}`);
  if (meta.module) metaParts.push(`Module: ${stringifyMetaField(meta.module)}`);
  if (meta.description) metaParts.push(`Description: ${stringifyMetaField(meta.description)}`);
  if (meta.symptoms) metaParts.push(`Symptoms: ${stringifyMetaField(meta.symptoms)}`);
  if (meta.root_cause) metaParts.push(`Root cause: ${stringifyMetaField(meta.root_cause)}`);
  const frontmatterSummary = metaParts.join("\n");

  // Parse body into heading-annotated segments while respecting fenced code blocks.
  const bodyLines = body.split("\n");
  const segments = [];
  const headingStack = [];
  let inFence = false;
  let fenceChar = "";
  let currentLines = [];
  let currentBreadcrumb = "";

  const flushSegment = () => {
    const text = currentLines.join("\n").trim();
    if (text.length > 0) {
      segments.push({ headings: currentBreadcrumb, text });
    }
    currentLines = [];
  };

  for (const line of bodyLines) {
    const fenceMatch = /^(\s*)(`{3,}|~{3,})/.exec(line);
    if (fenceMatch) {
      const ch = fenceMatch[2][0];
      if (!inFence) {
        inFence = true;
        fenceChar = ch;
      } else if (ch === fenceChar) {
        inFence = false;
        fenceChar = "";
      }
      currentLines.push(line);
      continue;
    }

    if (!inFence) {
      const hMatch = /^(#{1,6})\s+(.+?)\s*#*$/.exec(line);
      if (hMatch) {
        flushSegment();
        const level = hMatch[1].length;
        const text = hMatch[2].trim();
        if (level === 1 && !title) title = text;
        while (headingStack.length > 0 && headingStack[headingStack.length - 1].level >= level) {
          headingStack.pop();
        }
        headingStack.push({ level, text });
        currentBreadcrumb = headingStack.map((h) => h.text).join(" > ");
        continue;
      }
    }
    currentLines.push(line);
  }
  flushSegment();

  // Flatten segments into chunk windows of ~chunkSize with overlap (surrogate-safe).
  const rawChunks = [];
  let buffer = frontmatterSummary;
  let bufferHeadings = "";

  const emitChunk = (text, headings) => {
    const cleaned = text.trim();
    if (!cleaned) return;
    rawChunks.push({ headings, body: cleaned });
  };

  for (const seg of segments) {
    const piece = seg.headings ? `${seg.headings}\n${seg.text}` : seg.text;
    if (buffer.length === 0) {
      buffer = piece;
      bufferHeadings = seg.headings;
    } else if (buffer.length + 2 + piece.length <= chunkSize) {
      buffer = `${buffer}\n\n${piece}`;
      if (!bufferHeadings && seg.headings) bufferHeadings = seg.headings;
    } else {
      if (buffer.length > 0) {
        emitChunk(buffer, bufferHeadings);
      }
      // If a single piece exceeds chunkSize, slice with overlap.
      if (piece.length > chunkSize) {
        const step = Math.max(1, chunkSize - overlap);
        let pos = 0;
        while (pos < piece.length) {
          const safePos = safeSliceStart(piece, pos);
          const rawEnd = Math.min(piece.length, safePos + chunkSize);
          const end = safeSliceEnd(piece, safePos, rawEnd);
          emitChunk(piece.slice(safePos, end), seg.headings);
          if (end >= piece.length) break;
          pos = safePos + step;
        }
        buffer = "";
        bufferHeadings = "";
      } else {
        const tailStart =
          overlap > 0 && buffer.length > overlap ? safeSliceStart(buffer, buffer.length - overlap) : -1;
        const tail = tailStart >= 0 ? buffer.slice(tailStart) : "";
        buffer = tail ? `${tail}\n${piece}` : piece;
        bufferHeadings = seg.headings;
      }
    }
  }
  if (buffer.length > 0) {
    emitChunk(buffer, bufferHeadings);
  }

  const chunks = rawChunks.map((ch, idx) => {
    const prefix = [title, ch.headings].filter(Boolean).join(" — ");
    const embedText = prefix ? `${prefix}\n${ch.body}` : ch.body;
    return {
      chunkIndex: idx,
      headings: ch.headings,
      body: ch.body,
      embedText,
    };
  });

  return { title, tags, chunks };
}

function unlinkNonSymlinkIfExists(targetPath) {
  try {
    const st = lstatSync(targetPath);
    if (st.isSymbolicLink()) {
      throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused during rebuild cleanup");
    }
    unlinkSync(targetPath);
  } catch (err) {
    if (err && err.code === "ENOENT") return;
    throw err;
  }
}

function isSqliteFullError(err) {
  if (!err) return false;
  if (err.errcode === 13) return true;
  const msg = String(err.message || err);
  return /database or disk is full|SQLITE_FULL/i.test(msg);
}

/**
 * Classifies errors into a closed allowlist of rebuildable corruption/mismatch
 * tokens. Transient operational errors (SQLITE_BUSY, SQLITE_LOCKED, SQLITE_FULL,
 * ENOSPC, EACCES, EROFS) return null so openStore() NEVER unlinks a live DB.
 */
function classifyRebuildReason(err) {
  if (!err) return null;
  const msg = String(err.message || "");
  if (msg === "schema_version_mismatch") return "schema_version_mismatch";
  if (msg === "model_id_mismatch") return "model_id_mismatch";
  if (msg === "integrity_check_failed") return "integrity_check_failed";
  // SQLITE_CORRUPT (11) or SQLITE_NOTADB (26), including extended codes like SQLITE_CORRUPT_VTAB (267).
  if (typeof err.errcode === "number" && ((err.errcode & 0xff) === 11 || (err.errcode & 0xff) === 26)) {
    return "corrupt_index";
  }
  if (/file is not a database|database disk image is malformed|SQLITE_CORRUPT|SQLITE_NOTADB/i.test(msg)) {
    return "corrupt_index";
  }
  return null;
}

function getFileInode(filePath) {
  try {
    return Number(statSync(filePath).ino || 0);
  } catch {
    return 0;
  }
}

function bumpWriteGen(db, upsertMetaStmt) {
  const cur = db.prepare("SELECT value FROM meta WHERE key = 'write_gen'").get()?.value;
  let instanceId;
  let seq = 0;
  if (typeof cur === "string" && cur.includes(":")) {
    const idx = cur.lastIndexOf(":");
    instanceId = cur.slice(0, idx);
    const parsed = Number.parseInt(cur.slice(idx + 1), 10);
    seq = Number.isFinite(parsed) ? parsed : 0;
  } else {
    instanceId = randomUUID();
  }
  const next = `${instanceId}:${seq + 1}`;
  upsertMetaStmt.run("write_gen", next);
  return next;
}

function initializeDatabase(dbPath, modelId, maxBytes, { verifyIntegrity = false } = {}) {
  const db = new DatabaseSync(dbPath);
  try {
    // PRAGMA busy_timeout MUST run first before any write-lock PRAGMA.
    db.exec("PRAGMA busy_timeout = 5000;");
    db.exec("PRAGMA auto_vacuum = INCREMENTAL;");
    db.exec("PRAGMA journal_mode = DELETE;");
    db.exec("PRAGMA synchronous = NORMAL;");
    db.exec("PRAGMA secure_delete = ON;");

    const pageSizeRow = db.prepare("PRAGMA page_size").get();
    const pageSize = Number(pageSizeRow?.page_size || 4096);
    const maxPages = Math.max(16, Math.floor(maxBytes / pageSize));
    db.exec(`PRAGMA max_page_count = ${maxPages};`);

    if (verifyIntegrity) {
      const qc = db.prepare("PRAGMA quick_check(1)").get();
      const qcVal = qc ? Object.values(qc)[0] : null;
      if (qcVal !== "ok") {
        throw new Error("integrity_check_failed");
      }
    }

    // Derived-only schema: zero query strings, user_id, or behavioral history.
    // Text lives once in chunks_fts (rowid == chunks.id); chunks holds only metadata + embedding.
    db.exec(`
      CREATE TABLE IF NOT EXISTS meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS documents (
        path TEXT PRIMARY KEY,
        content_sha256 TEXT NOT NULL,
        title TEXT NOT NULL,
        tags TEXT NOT NULL,
        chunk_count INTEGER NOT NULL,
        indexed_at INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS chunks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        path TEXT NOT NULL,
        chunk_index INTEGER NOT NULL,
        embedding BLOB
      );
      CREATE INDEX IF NOT EXISTS idx_chunks_path ON chunks(path);
      CREATE INDEX IF NOT EXISTS idx_chunks_embedded ON chunks(path) WHERE embedding IS NOT NULL;
      CREATE VIRTUAL TABLE IF NOT EXISTS chunks_fts USING fts5(
        title,
        tags,
        headings,
        body,
        tokenize='porter unicode61 remove_diacritics 2'
      );
    `);

    const getMeta = db.prepare("SELECT value FROM meta WHERE key = ?");
    const existingVer = getMeta.get("schema_version")?.value;
    const existingModel = getMeta.get("model_id")?.value;
    const existingGen = getMeta.get("write_gen")?.value;
    if (existingVer !== undefined && String(existingVer) !== String(SCHEMA_VERSION)) {
      throw new Error("schema_version_mismatch");
    }
    if (existingModel !== undefined && existingModel !== "" && modelId && existingModel !== modelId) {
      throw new Error("model_id_mismatch");
    }

    const upsertMeta = db.prepare(
      "INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
    );
    if (existingVer === undefined) {
      upsertMeta.run("schema_version", String(SCHEMA_VERSION));
    }
    if (modelId && existingModel !== modelId) {
      upsertMeta.run("model_id", String(modelId));
    }
    if (existingGen === undefined) {
      upsertMeta.run("write_gen", `${randomUUID()}:0`);
    }
    const resolvedModelId = modelId || existingModel || "";
    return { db, pageSize, resolvedModelId };
  } catch (err) {
    try {
      db.close();
    } catch {
      // ignore close failure on corrupt handle
    }
    throw err;
  }
}

export function openStore({
  workspaceRoot,
  modelId = "",
  maxBytes = DEFAULT_MAX_BYTES,
  verifyIntegrity = false,
  onWarning,
} = {}) {
  if (!Number.isSafeInteger(maxBytes) || maxBytes < 65_536) {
    throw new KbSemanticError("E_INVALID_MAX_BYTES", "maxBytes must be an integer >= 65536");
  }
  const paths = resolveCachePaths(workspaceRoot);
  if (paths.skipped) {
    return {
      skipped: true,
      reason: paths.reason,
      workspaceRoot: paths.workspaceRoot,
      warnings: [],
      close() {},
    };
  }

  const warnings = [];
  let handle = null;
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      handle = initializeDatabase(paths.dbPath, modelId, maxBytes, { verifyIntegrity });
      break;
    } catch (err) {
      if (err instanceof KbSemanticError || attempt === 1) {
        throw err;
      }
      const rebuildReason = classifyRebuildReason(err);
      if (!rebuildReason) {
        // Never unlink a live DB on transient SQLITE_BUSY / ENOSPC / EACCES errors.
        throw err;
      }
      const warn = `kb-semantic: rebuilding semantic index (${rebuildReason})`;
      warnings.push(warn);
      onWarning?.(warn);

      clearVectorCache(paths.dbPath);

      // Remove corrupt index + any stale sidecars safely before recreating 0600 file.
      for (const candidate of [
        paths.dbPath,
        `${paths.dbPath}-wal`,
        `${paths.dbPath}-shm`,
        `${paths.dbPath}-journal`,
      ]) {
        unlinkNonSymlinkIfExists(candidate);
      }
      try {
        const fd = openSync(
          paths.dbPath,
          constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | constants.O_NOFOLLOW,
          0o600,
        );
        try {
          fchmodSync(fd, 0o600);
        } finally {
          closeSync(fd);
        }
      } catch (createErr) {
        if (!createErr || createErr.code !== "EEXIST") throw createErr;
        // Another concurrent process recreated the file; verify non-symlink regular file + 0600 + containment.
        let verifyFd;
        try {
          verifyFd = openSync(paths.dbPath, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
          if (!fstatSync(verifyFd).isFile()) {
            throw new KbSemanticError("E_SYMLINK_REFUSED", "index file is not a regular file");
          }
          fchmodSync(verifyFd, 0o600);
        } catch (verifyErr) {
          if (verifyErr instanceof KbSemanticError) throw verifyErr;
          if (verifyErr && (verifyErr.code === "ELOOP" || verifyErr.code === "EMLINK")) {
            throw new KbSemanticError("E_SYMLINK_REFUSED", "symbolic link refused for index file");
          }
          throw verifyErr;
        } finally {
          if (verifyFd !== undefined) closeSync(verifyFd);
        }
        assertContained(paths.workspaceRoot, paths.dbPath);
      }
    }
  }

  const dbInode = getFileInode(paths.dbPath);

  return {
    skipped: false,
    workspaceRoot: paths.workspaceRoot,
    cacheDir: paths.cacheDir,
    dbPath: paths.dbPath,
    dbInode,
    modelId: handle.resolvedModelId,
    maxBytes,
    pageSize: handle.pageSize,
    db: handle.db,
    warnings,
    close() {
      try {
        handle.db.close();
      } catch {
        // already closed
      }
    },
  };
}

function getCurrentDbBytes(db) {
  const pc = Number(db.prepare("PRAGMA page_count").get()?.page_count || 0);
  const ps = Number(db.prepare("PRAGMA page_size").get()?.page_size || 4096);
  return pc * ps;
}

export async function syncCorpus(
  store,
  {
    scope = "all",
    embedDocuments = null,
    batchSize = 64,
    maxEmbeddedChunksPerDoc = DEFAULT_MAX_EMBEDDED_CHUNKS_PER_DOC,
    maxFileBytes = DEFAULT_MAX_FILE_BYTES,
    onWarning = null,
  } = {},
) {
  if (store.skipped) {
    return {
      skipped: true,
      reason: store.reason,
      indexed: 0,
      skippedUnchanged: 0,
      skippedOversized: 0,
      deleted: 0,
      totalFiles: 0,
    };
  }

  const { prefix, upperBound } = getScopeRange(scope);
  const diskFiles = collectIndexableMarkdownFiles(store.workspaceRoot, scope);

  // Load DB state first so unchanged files never keep rawBytes in heap.
  const existingDocs = new Map();
  const docRows = store.db
    .prepare("SELECT path, content_sha256 FROM documents WHERE path >= ? AND path < ?")
    .all(prefix, upperBound);
  for (const row of docRows) {
    existingDocs.set(row.path, row.content_sha256);
  }

  // Track which paths currently lack embeddings for their leading chunks if an embedder is supplied.
  const missingEmbedPaths = new Set();
  if (embedDocuments) {
    const nullRows = store.db
      .prepare(
        "SELECT DISTINCT path FROM chunks WHERE path >= ? AND path < ? AND chunk_index < ? AND embedding IS NULL",
      )
      .all(prefix, upperBound, maxEmbeddedChunksPerDoc);
    for (const r of nullRows) missingEmbedPaths.add(r.path);
  }

  const diskRelPaths = new Set();
  const toUpsert = [];
  let skippedUnchanged = 0;
  let skippedOversized = 0;

  for (const f of diskFiles) {
    let rawBytes;
    try {
      rawBytes = readFileNoFollow(f.absPath, { maxBytes: maxFileBytes, realRoot: store.workspaceRoot });
    } catch (err) {
      if (err instanceof KbSemanticError && err.code === "E_FILE_TOO_LARGE") {
        skippedOversized++;
        onWarning?.("kb-semantic: WARN — skipped oversized markdown file exceeding per-file cap");
        continue;
      }
      if (err && err.code === "ENOENT") continue;
      throw err;
    }
    const sha = createHash("sha256").update(rawBytes).digest("hex");
    diskRelPaths.add(f.relPath);
    const prevSha = existingDocs.get(f.relPath);
    if (prevSha === sha && !missingEmbedPaths.has(f.relPath)) {
      skippedUnchanged++;
    } else {
      // Do NOT retain rawBytes here — re-read strictly per batchSize slice to bound RSS.
      toUpsert.push({ relPath: f.relPath, absPath: f.absPath, sha });
    }
  }

  const toDelete = [];
  for (const existingPath of existingDocs.keys()) {
    if (!diskRelPaths.has(existingPath)) {
      toDelete.push(existingPath);
    }
  }

  const selectChunkIds = store.db.prepare("SELECT id FROM chunks WHERE path = ?");
  const deleteFtsRow = store.db.prepare("DELETE FROM chunks_fts WHERE rowid = ?");
  const deleteChunksByPath = store.db.prepare("DELETE FROM chunks WHERE path = ?");
  const deleteDocByPath = store.db.prepare("DELETE FROM documents WHERE path = ?");
  const upsertMeta = store.db.prepare(
    "INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
  );
  const upsertDoc = store.db.prepare(`
    INSERT INTO documents (path, content_sha256, title, tags, chunk_count, indexed_at)
    VALUES (?, ?, ?, ?, ?, ?)
    ON CONFLICT(path) DO UPDATE SET
      content_sha256 = excluded.content_sha256,
      title = excluded.title,
      tags = excluded.tags,
      chunk_count = excluded.chunk_count,
      indexed_at = excluded.indexed_at
  `);
  const insertChunk = store.db.prepare(`
    INSERT INTO chunks (path, chunk_index, embedding)
    VALUES (?, ?, ?)
  `);
  const insertFts = store.db.prepare(`
    INSERT INTO chunks_fts (rowid, title, tags, headings, body)
    VALUES (?, ?, ?, ?, ?)
  `);

  const deletePathRows = (relPath) => {
    const ids = selectChunkIds.all(relPath);
    for (const r of ids) {
      deleteFtsRow.run(r.id);
    }
    deleteChunksByPath.run(relPath);
    deleteDocByPath.run(relPath);
  };

  let mutated = false;

  // Commit deletions strictly inside scope first.
  if (toDelete.length > 0) {
    store.db.exec("BEGIN IMMEDIATE");
    try {
      for (const relPath of toDelete) {
        deletePathRows(relPath);
      }
      bumpWriteGen(store.db, upsertMeta);
      store.db.exec("COMMIT");
      mutated = true;
    } catch (err) {
      if (store.db.isTransaction) store.db.exec("ROLLBACK");
      throw err;
    }
    store.db.exec("PRAGMA incremental_vacuum;");
  }

  // Embed and commit in bounded batches of `batchSize` files:
  // - Embeddings are computed OUTSIDE SQLite transactions (no writer lock held during ONNX).
  // - Peak JS/ONNX RSS stays strictly O(batchSize) instead of buffering the whole corpus.
  // - Incremental progress checkpoints to disk every batch with monotonic meta.write_gen.
  const nowSec = Math.floor(Date.now() / 1000);
  let indexedCount = 0;

  for (let i = 0; i < toUpsert.length; i += batchSize) {
    const rawSlice = toUpsert.slice(i, i + batchSize);
    const preparedSlice = [];
    const batchEmbedTexts = [];

    for (const item of rawSlice) {
      let rawBytes;
      try {
        rawBytes = readFileNoFollow(item.absPath, { maxBytes: maxFileBytes, realRoot: store.workspaceRoot });
      } catch (err) {
        if (err && err.code === "ENOENT") continue;
        if (err instanceof KbSemanticError && err.code === "E_FILE_TOO_LARGE") {
          skippedOversized++;
          continue;
        }
        throw err;
      }
      const sha = createHash("sha256").update(rawBytes).digest("hex");
      const parsed = chunkMarkdown(rawBytes.toString("utf8"));
      const embedSlots = [];
      for (let c = 0; c < parsed.chunks.length; c++) {
        if (embedDocuments && c < maxEmbeddedChunksPerDoc) {
          embedSlots.push(batchEmbedTexts.length);
          batchEmbedTexts.push(parsed.chunks[c].embedText);
        } else {
          embedSlots.push(-1);
        }
      }
      preparedSlice.push({
        relPath: item.relPath,
        sha,
        title: parsed.title,
        tags: parsed.tags,
        chunks: parsed.chunks,
        embedSlots,
      });
    }

    if (preparedSlice.length === 0) continue;

    let vectors = null;
    if (embedDocuments && batchEmbedTexts.length > 0) {
      vectors = await embedDocuments(batchEmbedTexts);
      if (!Array.isArray(vectors) || vectors.length !== batchEmbedTexts.length) {
        throw new KbSemanticError("E_EMBED_COUNT_MISMATCH", "embedder returned unexpected vector count");
      }
    }

    store.db.exec("BEGIN IMMEDIATE");
    try {
      for (const doc of preparedSlice) {
        deletePathRows(doc.relPath);
        upsertDoc.run(doc.relPath, doc.sha, doc.title, doc.tags, doc.chunks.length, nowSec);
        for (let c = 0; c < doc.chunks.length; c++) {
          const ch = doc.chunks[c];
          let blob = null;
          const slot = doc.embedSlots[c];
          if (vectors && slot >= 0) {
            const vec = vectors[slot];
            const f32 = vec instanceof Float32Array ? vec : Float32Array.from(vec);
            blob = new Uint8Array(f32.buffer, f32.byteOffset, f32.byteLength);
          }
          const info = insertChunk.run(doc.relPath, ch.chunkIndex, blob);
          insertFts.run(info.lastInsertRowid, doc.title, doc.tags, ch.headings, ch.body);
        }
      }
      if (getCurrentDbBytes(store.db) > store.maxBytes) {
        if (store.db.isTransaction) store.db.exec("ROLLBACK");
        throw new KbSemanticError("E_INDEX_SIZE_CAP", "semantic index size cap exceeded");
      }
      bumpWriteGen(store.db, upsertMeta);
      store.db.exec("COMMIT");
      mutated = true;
      indexedCount += preparedSlice.length;
    } catch (err) {
      if (store.db.isTransaction) store.db.exec("ROLLBACK");
      if (err instanceof KbSemanticError) throw err;
      if (isSqliteFullError(err)) {
        throw new KbSemanticError("E_INDEX_SIZE_CAP", "semantic index size cap exceeded");
      }
      throw err;
    }
  }

  if (mutated) {
    const freelist = Number(store.db.prepare("PRAGMA freelist_count").get()?.freelist_count || 0);
    if (freelist > 0) {
      store.db.exec("PRAGMA incremental_vacuum;");
    }
  }

  return {
    skipped: false,
    indexed: indexedCount,
    skippedUnchanged,
    skippedOversized,
    deleted: toDelete.length,
    totalFiles: diskFiles.length,
  };
}

export function getVectorMatrix(store, { scope = "all", modelId = store.modelId } = {}) {
  const { prefix, upperBound } = getScopeRange(scope);
  const dbInode = store.dbInode || getFileInode(store.dbPath);
  const cacheKey = `${store.dbPath}::${scope}::${modelId}`;

  // Wrap snapshot metadata + COUNT(*) + stmt.iterate() in a single read transaction
  // so concurrent syncCorpus() commits cannot cause COUNT(*) < iterate rows (RangeError)
  // or cache rows under a mismatched (dataVersion, writeGen) tag.
  const didBegin = !store.db.isTransaction;
  if (didBegin) {
    store.db.exec("BEGIN");
  }
  try {
    const dataVersion = Number(store.db.prepare("PRAGMA data_version").get()?.data_version || 0);
    const writeGen = String(
      store.db.prepare("SELECT value FROM meta WHERE key = 'write_gen'").get()?.value || "",
    );
    const cached = vectorMatrixLru.get(cacheKey);
    if (
      cached &&
      cached.dbInode === dbInode &&
      cached.writeGen === writeGen &&
      cached.dataVersion === dataVersion
    ) {
      // Refresh LRU recency
      vectorMatrixLru.delete(cacheKey);
      vectorMatrixLru.set(cacheKey, cached);
      return cached;
    }

    const countRow = store.db
      .prepare(
        "SELECT COUNT(*) AS cnt FROM chunks WHERE path >= ? AND path < ? AND embedding IS NOT NULL",
      )
      .get(prefix, upperBound);
    const rawCount = Number(countRow?.cnt || 0);

    if (rawCount === 0) {
      if (cached) {
        vectorCacheBytes = Math.max(0, vectorCacheBytes - cached.byteLength);
        vectorMatrixLru.delete(cacheKey);
      }
      return {
        dbInode,
        writeGen,
        dataVersion,
        paths: [],
        dims: 0,
        count: 0,
        matrix: new Float32Array(0),
        byteLength: 0,
      };
    }

    // Stream rows via .iterate() with no ORDER BY temp-sort to halve transient heap allocation.
    const stmt = store.db.prepare(
      "SELECT path, embedding FROM chunks WHERE path >= ? AND path < ? AND embedding IS NOT NULL",
    );
    let dims = 0;
    let matrix = null;
    const paths = [];
    let validCount = 0;

    for (const r of stmt.iterate(prefix, upperBound)) {
      if (validCount >= rawCount) break;
      const u8 = r.embedding;
      if (!u8 || u8.byteLength === 0 || u8.byteLength % 4 !== 0) continue;
      if (dims === 0) {
        dims = u8.byteLength / 4;
        matrix = new Float32Array(rawCount * dims);
      }
      if (u8.byteLength !== dims * 4) continue;
      // Safe 4-byte alignment check before creating a Float32Array view.
      const view =
        u8.byteOffset % 4 === 0
          ? new Float32Array(u8.buffer, u8.byteOffset, dims)
          : new Float32Array(u8.slice().buffer);
      matrix.set(view, validCount * dims);
      paths.push(r.path);
      validCount++;
    }

    if (validCount === 0 || !matrix) {
      if (cached) {
        vectorCacheBytes = Math.max(0, vectorCacheBytes - cached.byteLength);
        vectorMatrixLru.delete(cacheKey);
      }
      return {
        dbInode,
        writeGen,
        dataVersion,
        paths: [],
        dims: 0,
        count: 0,
        matrix: new Float32Array(0),
        byteLength: 0,
      };
    }

    const finalMatrix = validCount === rawCount ? matrix : matrix.slice(0, validCount * dims);
    const estPathsBytes = paths.length * 80;
    const entry = {
      dbInode,
      writeGen,
      dataVersion,
      paths,
      dims,
      count: validCount,
      matrix: finalMatrix,
      byteLength: finalMatrix.byteLength + estPathsBytes,
    };

    if (cached) {
      vectorCacheBytes = Math.max(0, vectorCacheBytes - cached.byteLength);
      vectorMatrixLru.delete(cacheKey);
    }
    vectorMatrixLru.set(cacheKey, entry);
    vectorCacheBytes += entry.byteLength;
    evictVectorCacheIfNeeded(cacheKey);
    return entry;
  } finally {
    if (didBegin && store.db.isTransaction) {
      store.db.exec("COMMIT");
    }
  }
}
