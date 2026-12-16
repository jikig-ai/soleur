import { DEFAULT_MODEL_ID, createEmbedder } from "./embedder.mjs";
import { KbSemanticError, getScopeRange } from "./paths.mjs";
import { getVectorMatrix } from "./store.mjs";

export const DEGRADABLE_CODES = Object.freeze(
  new Set(["E_OFFLINE_MODEL_MISSING", "ERR_MODULE_NOT_FOUND"]),
);

export const MAX_QUERY_CHARS = 8_192;

export function formatDegradedWarning(code) {
  return `kb-semantic: WARN — semantic index unavailable (${code}) — falling back to lexical search`;
}

// Compact English stopword set excluded from FTS5 OR-queries unless all tokens are stopwords.
const FTS_STOPWORDS = new Set([
  "a", "an", "and", "are", "as", "at", "be", "been", "being", "but", "by",
  "can", "could", "did", "do", "does", "for", "from", "had", "has", "have",
  "how", "i", "if", "in", "into", "is", "it", "its", "may", "me", "my",
  "no", "not", "of", "on", "or", "our", "out", "should", "so", "some",
  "such", "than", "that", "the", "their", "them", "then", "there", "these",
  "they", "this", "those", "to", "too", "up", "us", "was", "we", "were",
  "what", "when", "where", "which", "who", "why", "will", "with", "would",
  "you", "your",
]);

function tokenInformativeness(tok) {
  let score = tok.length;
  if (/[0-9]/.test(tok)) score += 6;
  if (tok.includes("_")) score += 5;
  if (tok.length >= 5) score += 3;
  return score;
}

/**
 * Deterministic FTS5 query sanitizer:
 * caps length, strips NUL bytes, extracts Unicode word tokens, deduplicates
 * case-insensitively, removes English stopwords (when informative tokens exist),
 * caps to top `maxTokens` most informative tokens, double-quotes each, and joins with OR.
 */
export function sanitizeFts5Query(query, { maxTokens = 16 } = {}) {
  const cleaned = String(query ?? "").slice(0, MAX_QUERY_CHARS).replaceAll("\0", " ");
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

  const informative = unique.filter((tok) => {
    const low = tok.toLowerCase();
    if (FTS_STOPWORDS.has(low)) return false;
    if (tok.length === 1 && !/[0-9]/.test(tok)) return false;
    return true;
  });
  let selected = informative.length > 0 ? informative : unique;

  if (selected.length > maxTokens) {
    selected = selected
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
  if (!Number.isFinite(k) || k <= 0) {
    throw new KbSemanticError("E_INVALID_PARAM", "rrfK must be a finite positive number");
  }
  if (!Number.isFinite(wLex) || wLex < 0 || !Number.isFinite(wVec) || wVec < 0) {
    throw new KbSemanticError("E_INVALID_PARAM", "RRF weights must be finite non-negative numbers");
  }
  if (!Number.isInteger(limit) || limit < 1) {
    throw new KbSemanticError("E_INVALID_PARAM", "limit must be a positive integer");
  }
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

function isValidQueryVector(vec, dims) {
  if (!vec || vec.length !== dims) return false;
  let sumSq = 0;
  for (let d = 0; d < dims; d++) {
    const v = vec[d];
    if (!Number.isFinite(v)) return false;
    sumSq += v * v;
  }
  return Number.isFinite(sumSq) && sumSq > 0;
}

function topKCosineChunks(matrixEntry, queryVec, topK = 200) {
  const { count, dims, matrix, paths } = matrixEntry;
  if (count === 0 || dims === 0 || !isValidQueryVector(queryVec, dims)) return [];

  const k = Math.min(topK, count);
  const topScores = new Float64Array(k);
  const topIndices = new Int32Array(k);
  let filled = 0;
  let minIdx = 0;
  let minScore = -Infinity;
  let minPath = "";

  const recomputeMin = () => {
    minScore = topScores[0];
    minPath = paths[topIndices[0]];
    minIdx = 0;
    for (let j = 1; j < k; j++) {
      const s = topScores[j];
      const p = paths[topIndices[j]];
      // Evict the lowest score; break exact ties by lexicographically LARGEST path so smaller paths win deterministically.
      if (s < minScore || (s === minScore && p > minPath)) {
        minScore = s;
        minPath = p;
        minIdx = j;
      }
    }
  };

  for (let i = 0; i < count; i++) {
    const base = i * dims;
    let dot = 0;
    let chunkNormSq = 0;
    for (let d = 0; d < dims; d++) {
      const mv = matrix[base + d];
      dot += mv * queryVec[d];
      chunkNormSq += mv * mv;
    }
    if (!Number.isFinite(dot) || chunkNormSq === 0) continue;

    if (filled < k) {
      topScores[filled] = dot;
      topIndices[filled] = i;
      filled++;
      if (filled === k) recomputeMin();
    } else if (dot > minScore || (dot === minScore && paths[i] < minPath)) {
      topScores[minIdx] = dot;
      topIndices[minIdx] = i;
      recomputeMin();
    }
  }

  const out = new Array(filled);
  for (let j = 0; j < filled; j++) {
    const idx = topIndices[j];
    out[j] = { path: paths[idx], score: topScores[j] };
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
  lexicalOnly = false,
  rrfK = 60,
  wLex = 1.0,
  wVec = 1.0,
  onWarning = null,
} = {}) {
  // Never-log-raw-query invariant: never interpolate `query` into warnings or thrown errors.
  if (store.skipped) {
    return { results: [], degraded: false, reason: store.reason, warnings: [] };
  }

  const trimmed = String(query ?? "").trim().slice(0, MAX_QUERY_CHARS);
  if (trimmed.length === 0) {
    return { results: [], degraded: false, reason: null, warnings: [] };
  }

  const { prefix, upperBound } = getScopeRange(scope);
  const hasDoc = store.db
    .prepare("SELECT 1 AS ok FROM documents WHERE path >= ? AND path < ? LIMIT 1")
    .get(prefix, upperBound);
  if (!hasDoc) {
    // Under strictSemantic, still validate weights/embedder even when scope has 0 docs.
    if (strictSemantic && !embedder) {
      const checkEmbedder = createEmbedder({ modelDir, modelId });
      try {
        await checkEmbedder.embedQuery(trimmed);
      } finally {
        await checkEmbedder.dispose();
      }
    }
    return { results: [], degraded: false, reason: null, warnings: [] };
  }

  // 1. Lexical FTS5 arm (unaliased chunks_fts for bm25(), deterministic tie-breaker).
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
        ORDER BY bm25(chunks_fts, 4.0, 2.5, 2.0, 1.0) ASC, c.path ASC, c.chunk_index ASC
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
  if (!lexicalOnly && !activeEmbedder) {
    if (modelDir === null && !strictSemantic) {
      degraded = true;
      reason = "E_OFFLINE_MODEL_MISSING";
      const msg = formatDegradedWarning(reason);
      warnings.push(msg);
      onWarning?.(msg);
    } else {
      activeEmbedder = createEmbedder({ modelDir, modelId });
      ownsEmbedder = true;
    }
  }

  if (!lexicalOnly && activeEmbedder) {
    try {
      const qVec = await activeEmbedder.embedQuery(trimmed);
      const matrixEntry = getVectorMatrix(store, { scope, modelId });
      if (matrixEntry.count > 0) {
        const topChunks = topKCosineChunks(matrixEntry, qVec, 200);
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
        const msg = formatDegradedWarning(code);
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
