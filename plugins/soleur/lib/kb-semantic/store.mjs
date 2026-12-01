import { createHash } from "node:crypto";
import { closeSync, constants, lstatSync, openSync, unlinkSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import {
  KbSemanticError,
  collectIndexableMarkdownFiles,
  getScopeRange,
  readFileNoFollow,
  resolveCachePaths,
} from "./paths.mjs";

export const SCHEMA_VERSION = 1;
export const DEFAULT_MAX_BYTES = 256 * 1024 * 1024;
const MAX_CACHED_WORKSPACES = 2;
const MAX_VECTOR_CACHE_BYTES = 64 * 1024 * 1024;

// Bounded-LRU cache of flat contiguous Float32Array vector matrices per (dbPath, scope, modelId).
const vectorMatrixLru = new Map();
let vectorCacheBytes = 0;

function evictVectorCacheIfNeeded() {
  while (vectorMatrixLru.size > MAX_CACHED_WORKSPACES || vectorCacheBytes > MAX_VECTOR_CACHE_BYTES) {
    const oldestKey = vectorMatrixLru.keys().next().value;
    if (oldestKey === undefined) break;
    const entry = vectorMatrixLru.get(oldestKey);
    vectorMatrixLru.delete(oldestKey);
    vectorCacheBytes = Math.max(0, vectorCacheBytes - (entry?.byteLength ?? 0));
  }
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
  const normalized = String(content ?? "").replace(/\r\n?/g, "\n");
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

  // Flatten segments into chunk windows of ~chunkSize with overlap.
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
          const end = Math.min(piece.length, pos + chunkSize);
          emitChunk(piece.slice(pos, end), seg.headings);
          if (end >= piece.length) break;
          pos += step;
        }
        buffer = "";
        bufferHeadings = "";
      } else {
        const tail = overlap > 0 && buffer.length > overlap ? buffer.slice(buffer.length - overlap) : "";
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

function initializeDatabase(dbPath, modelId, maxBytes) {
  const db = new DatabaseSync(dbPath);
  try {
    // PRAGMA busy_timeout MUST run first before any write-lock PRAGMA.
    db.exec("PRAGMA busy_timeout = 5000;");
    db.exec("PRAGMA auto_vacuum = INCREMENTAL;");
    db.exec("PRAGMA journal_mode = DELETE;");
    db.exec("PRAGMA secure_delete = ON;");

    const pageSizeRow = db.prepare("PRAGMA page_size").get();
    const pageSize = Number(pageSizeRow?.page_size || 4096);
    const maxPages = Math.max(16, Math.floor(maxBytes / pageSize));
    db.exec(`PRAGMA max_page_count = ${maxPages};`);

    const ic = db.prepare("PRAGMA integrity_check").get();
    const icVal = ic ? Object.values(ic)[0] : null;
    if (icVal !== "ok") {
      throw new Error("integrity_check_failed");
    }

    // Derived-only schema: zero query strings, user_id, or behavioral history.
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
        title TEXT NOT NULL,
        tags TEXT NOT NULL,
        headings TEXT NOT NULL,
        body TEXT NOT NULL,
        embedding BLOB
      );
      CREATE INDEX IF NOT EXISTS idx_chunks_path ON chunks(path);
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
    if (existingVer !== undefined && String(existingVer) !== String(SCHEMA_VERSION)) {
      throw new Error("schema_version_mismatch");
    }
    if (existingModel !== undefined && modelId && existingModel !== modelId) {
      throw new Error("model_id_mismatch");
    }

    const upsertMeta = db.prepare(
      "INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
    );
    upsertMeta.run("schema_version", String(SCHEMA_VERSION));
    if (modelId) {
      upsertMeta.run("model_id", String(modelId));
    }
    return { db, pageSize };
  } catch (err) {
    try {
      db.close();
    } catch {
      // ignore close failure on corrupt handle
    }
    throw err;
  }
}

export function openStore({ workspaceRoot, modelId = "", maxBytes = DEFAULT_MAX_BYTES, onWarning } = {}) {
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
      handle = initializeDatabase(paths.dbPath, modelId, maxBytes);
      break;
    } catch (err) {
      if (err instanceof KbSemanticError || attempt === 1) {
        throw err;
      }
      const reason = err instanceof Error && err.message ? err.message : "corrupt_index";
      const warn = `kb-semantic: rebuilding semantic index (${reason})`;
      warnings.push(warn);
      onWarning?.(warn);

      // Remove corrupt index + any stale sidecars safely before recreating 0600 file.
      for (const candidate of [
        paths.dbPath,
        `${paths.dbPath}-wal`,
        `${paths.dbPath}-shm`,
        `${paths.dbPath}-journal`,
      ]) {
        unlinkNonSymlinkIfExists(candidate);
      }
      const fd = openSync(
        paths.dbPath,
        constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | constants.O_NOFOLLOW,
        0o600,
      );
      closeSync(fd);
    }
  }

  // Also clean up any leftover -wal/-shm sidecars when journal_mode=DELETE is active.
  unlinkNonSymlinkIfExists(`${paths.dbPath}-wal`);
  unlinkNonSymlinkIfExists(`${paths.dbPath}-shm`);

  return {
    skipped: false,
    workspaceRoot: paths.workspaceRoot,
    cacheDir: paths.cacheDir,
    dbPath: paths.dbPath,
    modelId,
    maxBytes,
    pageSize: handle.pageSize,
    db: handle.db,
    warnings,
    localWriteCounter: 0,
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
  { scope = "all", embedDocuments = null, batchSize = 64, maxEmbeddedChunksPerDoc = 2 } = {},
) {
  if (store.skipped) {
    return { skipped: true, reason: store.reason, indexed: 0, skippedUnchanged: 0, deleted: 0, totalFiles: 0 };
  }

  const { prefix, upperBound } = getScopeRange(scope);
  const diskFiles = collectIndexableMarkdownFiles(store.workspaceRoot, scope);
  const diskMap = new Map();

  for (const f of diskFiles) {
    const rawBytes = readFileNoFollow(f.absPath);
    const sha = createHash("sha256").update(rawBytes).digest("hex");
    diskMap.set(f.relPath, { relPath: f.relPath, absPath: f.absPath, sha, rawBytes });
  }

  const existingDocs = new Map();
  const docRows = store.db
    .prepare("SELECT path, content_sha256, chunk_count FROM documents WHERE path >= ? AND path < ?")
    .all(prefix, upperBound);
  for (const row of docRows) {
    existingDocs.set(row.path, { sha: row.content_sha256, chunkCount: Number(row.chunk_count) });
  }

  // Track which paths currently lack embeddings for their embedded leading chunks if an embedder is supplied.
  const missingEmbedPaths = new Set();
  if (embedDocuments) {
    const nullRows = store.db
      .prepare(
        "SELECT DISTINCT path FROM chunks WHERE path >= ? AND path < ? AND chunk_index < ? AND embedding IS NULL",
      )
      .all(prefix, upperBound, maxEmbeddedChunksPerDoc);
    for (const r of nullRows) missingEmbedPaths.add(r.path);
  }

  const toDelete = [];
  for (const existingPath of existingDocs.keys()) {
    if (!diskMap.has(existingPath)) {
      toDelete.push(existingPath);
    }
  }

  const toUpsert = [];
  let skippedUnchanged = 0;
  for (const [relPath, info] of diskMap.entries()) {
    const prev = existingDocs.get(relPath);
    if (prev && prev.sha === info.sha && !missingEmbedPaths.has(relPath)) {
      skippedUnchanged++;
    } else {
      toUpsert.push(info);
    }
  }

  const selectChunkIds = store.db.prepare("SELECT id FROM chunks WHERE path = ?");
  const deleteFtsRow = store.db.prepare("DELETE FROM chunks_fts WHERE rowid = ?");
  const deleteChunksByPath = store.db.prepare("DELETE FROM chunks WHERE path = ?");
  const deleteDocByPath = store.db.prepare("DELETE FROM documents WHERE path = ?");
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
    INSERT INTO chunks (path, chunk_index, title, tags, headings, body, embedding)
    VALUES (?, ?, ?, ?, ?, ?, ?)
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
  // - Peak JS/ONNX RSS stays bounded under ADR-062 container caps instead of buffering the whole corpus.
  // - Incremental progress checkpoints to disk every batch.
  const nowSec = Math.floor(Date.now() / 1000);
  for (let i = 0; i < toUpsert.length; i += batchSize) {
    const rawSlice = toUpsert.slice(i, i + batchSize);
    const preparedSlice = [];
    const batchEmbedTexts = [];

    for (const item of rawSlice) {
      const parsed = chunkMarkdown(item.rawBytes.toString("utf8"));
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
        sha: item.sha,
        title: parsed.title,
        tags: parsed.tags,
        chunks: parsed.chunks,
        embedSlots,
      });
    }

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
          const info = insertChunk.run(
            doc.relPath,
            ch.chunkIndex,
            doc.title,
            doc.tags,
            ch.headings,
            ch.body,
            blob,
          );
          insertFts.run(info.lastInsertRowid, doc.title, doc.tags, ch.headings, ch.body);
        }
      }
      if (getCurrentDbBytes(store.db) > store.maxBytes) {
        if (store.db.isTransaction) store.db.exec("ROLLBACK");
        throw new KbSemanticError("E_INDEX_SIZE_CAP", "semantic index size cap exceeded");
      }
      store.db.exec("COMMIT");
      mutated = true;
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
    store.localWriteCounter += 1;
  }

  return {
    skipped: false,
    indexed: toUpsert.length,
    skippedUnchanged,
    deleted: toDelete.length,
    totalFiles: diskFiles.length,
  };
}

export function getVectorMatrix(store, { scope = "all", modelId = store.modelId } = {}) {
  const { prefix, upperBound } = getScopeRange(scope);
  const dataVersion = Number(store.db.prepare("PRAGMA data_version").get()?.data_version || 0);
  const cacheKey = `${store.dbPath}::${scope}::${modelId}`;
  const cached = vectorMatrixLru.get(cacheKey);
  if (
    cached &&
    cached.dataVersion === dataVersion &&
    cached.localWriteCounter === store.localWriteCounter
  ) {
    // Refresh LRU recency
    vectorMatrixLru.delete(cacheKey);
    vectorMatrixLru.set(cacheKey, cached);
    return cached;
  }

  const rows = store.db
    .prepare(
      "SELECT id, path, embedding FROM chunks WHERE path >= ? AND path < ? AND embedding IS NOT NULL ORDER BY id ASC",
    )
    .all(prefix, upperBound);

  if (rows.length === 0) {
    const empty = {
      dataVersion,
      localWriteCounter: store.localWriteCounter,
      ids: new Int32Array(0),
      paths: [],
      dims: 0,
      count: 0,
      matrix: new Float32Array(0),
      byteLength: 0,
    };
    return empty;
  }

  const firstBlob = rows[0].embedding;
  const dims = Math.floor(firstBlob.byteLength / 4);
  const count = rows.length;
  const ids = new Int32Array(count);
  const paths = new Array(count);
  const matrix = new Float32Array(count * dims);

  for (let i = 0; i < count; i++) {
    const r = rows[i];
    ids[i] = Number(r.id);
    paths[i] = r.path;
    const u8 = r.embedding;
    if (!u8 || u8.byteLength !== dims * 4) continue;
    // Safe 4-byte alignment check before creating a Float32Array view.
    const view =
      u8.byteOffset % 4 === 0
        ? new Float32Array(u8.buffer, u8.byteOffset, dims)
        : new Float32Array(u8.slice().buffer);
    matrix.set(view, i * dims);
  }

  const entry = {
    dataVersion,
    localWriteCounter: store.localWriteCounter,
    ids,
    paths,
    dims,
    count,
    matrix,
    byteLength: matrix.byteLength + ids.byteLength,
  };

  if (cached) {
    vectorCacheBytes = Math.max(0, vectorCacheBytes - cached.byteLength);
    vectorMatrixLru.delete(cacheKey);
  }
  vectorMatrixLru.set(cacheKey, entry);
  vectorCacheBytes += entry.byteLength;
  evictVectorCacheIfNeeded();
  return entry;
}
