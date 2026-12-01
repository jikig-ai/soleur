import { DEFAULT_MODEL_ID, createEmbedder } from "./embedder.mjs";
import { KbSemanticError, getScopeRange } from "./paths.mjs";
import { getVectorMatrix } from "./store.mjs";

const DEGRADABLE_CODES = new Set(["E_OFFLINE_MODEL_MISSING", "ERR_MODULE_NOT_FOUND"]);

function tokenInformativeness(tok) {
  let score = tok.length;
  if (/[0-9]/.test(tok)) score += 6;
  if (tok.includes("_")) score += 5;
  if (tok.length >= 5) score += 3;
  return score;
}

/**
 * Deterministic FTS5 query sanitizer:
 * strips NUL bytes, extracts Unicode word tokens, deduplicates case-insensitively,
 * caps to top `maxTokens` most informative tokens, double-quotes each, and joins with OR.
 */
export function sanitizeFts5Query(query, { maxTokens = 32 } = {}) {
  const cleaned = String(query ?? "").replaceAll("\0", " ");
  const matches = cleaned.match(/[\p{L}\p{N}_]+/gu);
  if (!matches || matches.length === 0) return "";

  const seen = new Set();
  const unique = [];
  for (const tok of matches) {
    const low = tok.toLowerCase();
    if (seen.has(low)) continue;
    seen.add(low);
    unique.push(tok);
  }

  let selected = unique;
  if (unique.length > maxTokens) {
    selected = unique
      .map((tok, idx) => ({ tok, idx, score: tokenInformativeness(tok) }))
      .sort((a, b) => b.score - a.score || a.idx - b.idx)
      .slice(0, maxTokens)
      .sort((a, b) => a.idx - b.idx)
      .map((x) => x.tok);
  }

  return selected.map((tok) => `"${tok}"`).join(" OR ");
}

export function rrfFuse({
  lexicalRanks = new Map(),
  vectorRanks = new Map(),
  k = 60,
  wLex = 1.0,
  wVec = 1.0,
  limit = 20,
} = {}) {
  const allPaths = new Set([...lexicalRanks.keys(), ...vectorRanks.keys()]);
  const scored = [];
  for (const p of allPaths) {
    const lr = lexicalRanks.get(p) ?? null;
    const vr = vectorRanks.get(p) ?? null;
    const score = (lr !== null ? wLex / (k + lr) : 0) + (vr !== null ? wVec / (k + vr) : 0);
    const bestRank = Math.min(lr ?? Infinity, vr ?? Infinity);
    scored.push({ path: p, score, lexicalRank: lr, vectorRank: vr, bestRank });
  }
  scored.sort(
    (a, b) =>
      b.score - a.score ||
      a.bestRank - b.bestRank ||
      (a.path < b.path ? -1 : a.path > b.path ? 1 : 0),
  );
  return scored.slice(0, limit);
}

function topKCosineChunks(matrixEntry, queryVec, topK = 100) {
  const { count, dims, matrix, paths, ids } = matrixEntry;
  if (count === 0 || dims === 0 || queryVec.length !== dims) return [];

  // Maintain small sorted top-K array (K <= 100) with zero per-chunk object allocations until insert.
  const topScores = new Float32Array(topK);
  const topIndices = new Int32Array(topK);
  let filled = 0;
  let minIdx = 0;
  let minScore = -Infinity;

  for (let i = 0; i < count; i++) {
    const base = i * dims;
    let dot = 0;
    for (let d = 0; d < dims; d++) {
      dot += matrix[base + d] * queryVec[d];
    }
    if (filled < topK) {
      topScores[filled] = dot;
      topIndices[filled] = i;
      filled++;
      if (filled === topK) {
        minScore = topScores[0];
        minIdx = 0;
        for (let j = 1; j < topK; j++) {
          if (topScores[j] < minScore) {
            minScore = topScores[j];
            minIdx = j;
          }
        }
      }
    } else if (dot > minScore) {
      topScores[minIdx] = dot;
      topIndices[minIdx] = i;
      minScore = topScores[0];
      minIdx = 0;
      for (let j = 1; j < topK; j++) {
        if (topScores[j] < minScore) {
          minScore = topScores[j];
          minIdx = j;
        }
      }
    }
  }

  const out = new Array(filled);
  for (let j = 0; j < filled; j++) {
    const idx = topIndices[j];
    out[j] = { id: ids[idx], path: paths[idx], score: topScores[j] };
  }
  out.sort((a, b) => b.score - a.score || (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
  return out;
}

export async function hybridSearch({
  store,
  query,
  scope = "all",
  limit = 10,
  embedder = null,
  modelDir = null,
  modelId = DEFAULT_MODEL_ID,
  strictSemantic = false,
  rrfK = 60,
  wLex = 1.0,
  wVec = 1.0,
  onWarning = null,
} = {}) {
  // Never-log-raw-query invariant: never interpolate `query` into warnings or thrown errors.
  if (store.skipped) {
    return { results: [], degraded: false, reason: store.reason, warnings: [] };
  }

  const trimmed = String(query ?? "").trim();
  if (trimmed.length === 0) {
    return { results: [], degraded: false, reason: null, warnings: [] };
  }

  const { prefix, upperBound } = getScopeRange(scope);
  const countRow = store.db
    .prepare("SELECT COUNT(*) AS cnt FROM chunks WHERE path >= ? AND path < ?")
    .get(prefix, upperBound);
  if (Number(countRow?.cnt || 0) === 0) {
    return { results: [], degraded: false, reason: null, warnings: [] };
  }

  // 1. Lexical FTS5 arm (unaliased chunks_fts for bm25()).
  const lexicalRanks = new Map();
  const ftsQuery = sanitizeFts5Query(trimmed);
  if (ftsQuery.length > 0) {
    const lexRows = store.db
      .prepare(`
        SELECT c.path
        FROM chunks_fts
        JOIN chunks c ON chunks_fts.rowid = c.id
        WHERE chunks_fts MATCH ?
          AND c.path >= ?
          AND c.path < ?
        ORDER BY bm25(chunks_fts, 4.0, 2.5, 2.0, 1.0) ASC
        LIMIT 100
      `)
      .all(ftsQuery, prefix, upperBound);
    let rank = 1;
    for (const r of lexRows) {
      if (!lexicalRanks.has(r.path)) {
        lexicalRanks.set(r.path, rank++);
      }
    }
  }

  // 2. Semantic vector arm.
  const vectorRanks = new Map();
  const warnings = [];
  let degraded = false;
  let reason = null;

  let activeEmbedder = embedder;
  let ownsEmbedder = false;
  if (!activeEmbedder && (modelDir !== null || strictSemantic)) {
    activeEmbedder = createEmbedder({ modelDir, modelId });
    ownsEmbedder = true;
  }

  if (activeEmbedder) {
    try {
      const qVec = await activeEmbedder.embedQuery(trimmed);
      const matrixEntry = getVectorMatrix(store, { scope, modelId });
      if (matrixEntry.count > 0) {
        const topChunks = topKCosineChunks(matrixEntry, qVec, 100);
        let rank = 1;
        for (const ch of topChunks) {
          if (!vectorRanks.has(ch.path)) {
            vectorRanks.set(ch.path, rank++);
          }
        }
      }
    } catch (err) {
      const code = err instanceof KbSemanticError || (err && typeof err.code === "string") ? err.code : null;
      if (!strictSemantic && code && DEGRADABLE_CODES.has(code)) {
        degraded = true;
        reason = code;
        const msg = `kb-semantic: WARN — semantic index unavailable (${code}) — falling back to lexical search`;
        warnings.push(msg);
        onWarning?.(msg);
      } else {
        throw err;
      }
    } finally {
      if (ownsEmbedder && activeEmbedder) {
        await activeEmbedder.dispose();
      }
    }
  }

  // 3. Fuse lexical + vector document ranks via RRF.
  const fused = rrfFuse({
    lexicalRanks,
    vectorRanks,
    k: rrfK,
    wLex,
    wVec,
    limit,
  });

  // 4. Fetch document metadata for winning paths only.
  const docStmt = store.db.prepare("SELECT title, tags FROM documents WHERE path = ?");
  const results = fused.map((item) => {
    const meta = docStmt.get(item.path);
    return {
      path: item.path,
      title: meta?.title ?? "",
      tags: meta?.tags ?? "",
      score: item.score,
      lexicalRank: item.lexicalRank,
      vectorRank: item.vectorRank,
    };
  });

  return { results, degraded, reason, warnings };
}
