// Ambient TypeScript types for the 4 byte-identical offline-core modules
// mirrored from plugins/soleur/lib/kb-semantic/{paths,store,embedder,search}.mjs.

export type KbSemanticScope = "learnings" | "adrs" | "specs" | "all";

export interface KbSemanticErrorLike extends Error {
  readonly code: string;
}

export interface KbSemanticPathsModule {
  readonly SCOPE_PREFIXES: Readonly<Record<KbSemanticScope, string>>;
  readonly DEFAULT_MAX_FILE_BYTES: number;
  readonly KbSemanticError: new (code: string, message: string, options?: ErrorOptions) => KbSemanticErrorLike;
  getScopeRange(scope?: KbSemanticScope): { prefix: string; upperBound: string };
  stripTrailingSlashes(p: string): string;
  assertContained(realRoot: string, targetPath: string): string;
  isBareGitRepo(workspaceRoot: string): boolean;
  resolveCachePaths(workspaceRoot: string):
    | { skipped: true; reason: string; workspaceRoot: string }
    | { skipped: false; workspaceRoot: string; soleurDir: string; gitignorePath: string; cacheDir: string; dbPath: string };
  resolveModelDir(explicitDir?: string | null, opts?: { systemDir?: string }): string | null;
  isIndexableKbRelativePath(relPath: string, scope?: KbSemanticScope): boolean;
  readFileNoFollow(absPath: string, opts?: { maxBytes?: number | null; realRoot?: string | null }): Buffer;
  collectIndexableMarkdownFiles(workspaceRoot: string, scope?: KbSemanticScope): Array<{ relPath: string; absPath: string }>;
}

export interface KbSemanticStoreHandle {
  readonly skipped: boolean;
  readonly reason?: string;
  readonly workspaceRoot: string;
  readonly cacheDir?: string;
  readonly dbPath?: string;
  readonly dbInode?: number | null;
  readonly modelId?: string;
  readonly maxBytes?: number;
  readonly pageSize?: number;
  readonly db?: {
    readonly isTransaction?: boolean;
    exec(sql: string): void;
    prepare(sql: string): {
      get(...params: unknown[]): Record<string, unknown> | undefined;
      all(...params: unknown[]): Array<Record<string, unknown>>;
      run(...params: unknown[]): { changes: number };
    };
    close(): void;
  };
  readonly warnings: string[];
  close(): void;
}

export interface KbSemanticSyncResult {
  skipped?: boolean;
  reason?: string;
  indexed: number;
  skippedUnchanged: number;
  skippedOversized: number;
  deleted: number;
  totalFiles: number;
}

export interface KbSemanticStoreModule {
  readonly SCHEMA_VERSION: number;
  readonly DEFAULT_MAX_BYTES: number;
  readonly DEFAULT_MAX_EMBEDDED_CHUNKS_PER_DOC: number;
  chunkMarkdown(
    rawText: string,
    opts?: { chunkSize?: number; overlap?: number },
  ): {
    title: string;
    tags: string;
    chunks: Array<{
      chunkIndex: number;
      headings: string;
      body: string;
      embedText: string;
    }>;
  };
  clearVectorCache(dbPath?: string | null): void;
  openStore(opts: {
    workspaceRoot: string;
    modelId?: string;
    maxBytes?: number;
    verifyIntegrity?: boolean;
    onWarning?: ((msg: string) => void) | null;
  }): KbSemanticStoreHandle;
  syncCorpus(
    store: KbSemanticStoreHandle,
    opts?: {
      scope?: KbSemanticScope;
      embedDocuments?: ((texts: string[]) => Promise<Float32Array[]>) | null;
      batchSize?: number;
      maxEmbeddedChunksPerDoc?: number;
      maxFileBytes?: number;
      onWarning?: ((msg: string) => void) | null;
    },
  ): Promise<KbSemanticSyncResult>;
  getVectorMatrix(
    store: KbSemanticStoreHandle,
    opts?: { scope?: KbSemanticScope; modelId?: string },
  ): {
    matrix: Float32Array;
    paths: string[];
    dims: number;
    count: number;
    dbInode: string;
    writeGen: string;
    dataVersion: number;
    byteLength: number;
  };
}

export interface KbSemanticEmbedder {
  readonly modelId: string;
  readonly dimensions: number;
  readonly pooling?: "mean" | "cls";
  readonly intraOpNumThreads?: number;
  embedQuery(text: string): Promise<Float32Array>;
  embedDocuments(texts: string[], opts?: { batchSize?: number }): Promise<Float32Array[]>;
  dispose(): Promise<void>;
}

export interface ModelManifestFileEntry {
  readonly path: string;
  readonly bytes: number;
  readonly sha256: string;
}

export interface ModelManifestEntry {
  readonly modelId: string;
  readonly license: string;
  readonly revision: string;
  readonly dimensions: number;
  readonly pooling: "mean" | "cls";
  readonly normalize: boolean;
  readonly queryPrefix: string;
  readonly files: readonly ModelManifestFileEntry[];
}

export interface KbSemanticEmbedderModule {
  readonly MAX_MODEL_BUNDLE_BYTES: number;
  readonly ALLOWED_MODEL_LICENSES: ReadonlySet<string>;
  readonly DEFAULT_MODEL_ID: string;
  readonly MODEL_MANIFEST: Readonly<Record<string, ModelManifestEntry>>;
  validateModelManifest(manifest?: Readonly<Record<string, ModelManifestEntry>>): void;
  verifyFileNoFollowSha256(absFile: string, expectedBytes: number, expectedSha256: string): void;
  verifyModelDirIntegrity(
    modelDir: string | null,
    modelId?: string,
    opts?: { manifest?: Readonly<Record<string, ModelManifestEntry>> },
  ): { ok: true; modelId: string; modelDir: string; totalBytes: number; filesVerified: number };
  createEmbedder(opts: {
    modelDir: string | null;
    modelId?: string;
    intraOpNumThreads?: number;
    preVerified?: boolean;
    manifest?: Readonly<Record<string, ModelManifestEntry>>;
    importTransformers?: (() => Promise<unknown>) | null;
  }): KbSemanticEmbedder;
}

export interface HybridSearchHit {
  path: string;
  title: string;
  tags: string;
  score: number;
  lexicalRank: number | null;
  vectorRank: number | null;
}

export interface HybridSearchResult {
  results: HybridSearchHit[];
  degraded: boolean;
  reason: string | null;
  warnings: string[];
}

export interface KbSemanticSearchModule {
  readonly DEGRADABLE_CODES: ReadonlySet<string>;
  readonly MAX_QUERY_CHARS: number;
  formatDegradedWarning(code: string): string;
  sanitizeFts5Query(query: string, opts?: { maxTokens?: number }): string;
  rrfFuse(opts: {
    lexicalRanks?: Map<string, number>;
    vectorRanks?: Map<string, number>;
    k?: number;
    wLex?: number;
    wVec?: number;
    limit?: number;
  }): Array<{
    path: string;
    score: number;
    lexicalRank: number | null;
    vectorRank: number | null;
    bestRank: number;
  }>;
  hybridSearch(opts: {
    store: KbSemanticStoreHandle;
    query: string;
    scope?: KbSemanticScope;
    limit?: number;
    embedder?: KbSemanticEmbedder | null;
    modelDir?: string | null;
    modelId?: string;
    strictSemantic?: boolean;
    lexicalOnly?: boolean;
    rrfK?: number;
    wLex?: number;
    wVec?: number;
    onWarning?: ((msg: string) => void) | null;
  }): Promise<HybridSearchResult>;
}
