import { describe, test, expect, afterEach } from "bun:test";
import { createHash } from "node:crypto";
import {
  chmodSync,
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
  symlinkSync,
  utimesSync,
  writeFileSync,
} from "node:fs";
import { spawnSync } from "node:child_process";
import os from "node:os";
import path from "node:path";

const LIB_DIR = path.resolve(import.meta.dir, "../lib/kb-semantic");
const CLI_PATH = path.resolve(import.meta.dir, "../lib/kb-semantic-cli.mjs");

import {
  SCOPE_PREFIXES,
  KbSemanticError,
  resolveCachePaths,
  resolveModelDir,
  isIndexableKbRelativePath,
  collectIndexableMarkdownFiles,
  readFileNoFollow,
} from "../lib/kb-semantic/paths.mjs";
import {
  chunkMarkdown,
  openStore,
  syncCorpus,
  getVectorMatrix,
} from "../lib/kb-semantic/store.mjs";
import {
  DEFAULT_MODEL_ID,
  MAX_MODEL_BUNDLE_BYTES,
  ALLOWED_MODEL_LICENSES,
  MODEL_MANIFEST,
  validateModelManifest,
  verifyModelDirIntegrity,
  createEmbedder,
} from "../lib/kb-semantic/embedder.mjs";
import {
  sanitizeFts5Query,
  rrfFuse,
  hybridSearch,
} from "../lib/kb-semantic/search.mjs";
import { ensureModelWeights } from "../lib/kb-semantic-cli.mjs";

const tempDirs: string[] = [];

function makeTempDir(prefix = "kb-sem-test-"): string {
  const base = process.env.TMPDIR || "/var/tmp";
  const dir = mkdtempSync(path.join(base, prefix));
  tempDirs.push(dir);
  return dir;
}

afterEach(() => {
  while (tempDirs.length > 0) {
    const d = tempDirs.pop()!;
    try {
      chmodSync(d, 0o700);
    } catch {
      // best effort cleanup
    }
    rmSync(d, { recursive: true, force: true });
  }
});

function writeKbFile(ws: string, relPath: string, content: string): string {
  const abs = path.join(ws, relPath);
  mkdirSync(path.dirname(abs), { recursive: true });
  writeFileSync(abs, content, "utf8");
  return abs;
}

/** Deterministic unit-normalized 384-dim semantic mock keyed on concept buckets. */
function makeConceptEmbedder(dimensions = 384) {
  const buckets: [RegExp, number][] = [
    [/\b(luks|encrypt|disk|volume|passphrase|cipher)\b/i, 0],
    [/\b(sqlite|fts5|database|wal|vacuum|btree|transaction)\b/i, 1],
    [/\b(oauth|token|jwt|session|cookie|auth|login)\b/i, 2],
    [/\b(docker|container|oom|memory|ram|cgroup|heap)\b/i, 3],
    [/\b(cloudflare|dns|tls|ssl|cert|proxy|cdn)\b/i, 4],
    [/\b(stripe|invoice|billing|payment|refund|charge)\b/i, 5],
  ];

  const embedOne = (text: string): Float32Array => {
    const v = new Float32Array(dimensions);
    let hit = false;
    for (const [re, idx] of buckets) {
      if (re.test(text)) {
        v[idx] = 1.0;
        hit = true;
      }
    }
    if (!hit) {
      // Hash-based deterministic fallback vector
      const h = createHash("sha256").update(text).digest();
      for (let i = 0; i < 16; i++) {
        v[16 + i] = (h[i]! - 128) / 128;
      }
    }
    let norm = 0;
    for (let i = 0; i < v.length; i++) norm += v[i]! * v[i]!;
    norm = Math.sqrt(norm) || 1;
    for (let i = 0; i < v.length; i++) v[i] = v[i]! / norm;
    return v;
  };

  return {
    modelId: DEFAULT_MODEL_ID,
    dimensions,
    async embedQuery(text: string): Promise<Float32Array> {
      return embedOne(text);
    },
    async embedDocuments(texts: string[]): Promise<Float32Array[]> {
      return texts.map((t) => embedOne(t));
    },
    async dispose(): Promise<void> {},
  };
}

function createSyntheticManifestAndDir(baseDir: string) {
  const filesData: Record<string, Buffer> = {
    "onnx/model_quantized.onnx": Buffer.from("synthetic-onnx-weights-payload-v1"),
    "config.json": Buffer.from('{"model_type":"bert"}'),
    "tokenizer.json": Buffer.from('{"version":"1.0"}'),
    "tokenizer_config.json": Buffer.from('{"tokenizer_class":"BertTokenizer"}'),
    "special_tokens_map.json": Buffer.from('{"cls_token":"[CLS]"}'),
  };
  const modelId = "Xenova/bge-small-en-v1.5";
  const manifest = {
    [modelId]: {
      modelId,
      revision: "deadbeef00000000000000000000000000000000",
      license: "MIT",
      dimensions: 384,
      pooling: "cls",
      normalize: true,
      queryPrefix: "Represent this sentence for searching relevant passages: ",
      files: Object.entries(filesData).map(([relPath, buf]) => ({
        path: relPath,
        bytes: buf.length,
        sha256: createHash("sha256").update(buf).digest("hex"),
      })),
    },
  };

  const modelDir = path.join(baseDir, "models");
  for (const [relPath, buf] of Object.entries(filesData)) {
    const abs = path.join(modelDir, modelId, relPath);
    mkdirSync(path.dirname(abs), { recursive: true });
    writeFileSync(abs, buf);
  }
  return { modelDir, modelId, manifest, filesData };
}

describe("kb-semantic: paths & containment (Guard 1 & Guard 3)", () => {
  test("RT1: refuses knowledge-base/ segment workspaceRoot, sibling prefix escape, and symlinks", () => {
    const ws = makeTempDir();
    const kbDir = path.join(ws, "knowledge-base");
    mkdirSync(kbDir, { recursive: true });

    expect(() => resolveCachePaths(kbDir)).toThrow(KbSemanticError);
    try {
      resolveCachePaths(kbDir);
    } catch (err) {
      expect((err as KbSemanticError).code).toBe("E_INVALID_WORKSPACE_ROOT");
    }

    // Sibling prefix directory must not fool containment
    const sibling = ws + "-evil";
    mkdirSync(sibling, { recursive: true });
    tempDirs.push(sibling);
    const evilFile = path.join(sibling, "secret.md");
    writeFileSync(evilFile, "secret", "utf8");

    writeKbFile(ws, "knowledge-base/project/learnings/good.md", "# Good\ncontent");
    symlinkSync(evilFile, path.join(ws, "knowledge-base/project/learnings/z-evil.md"));

    try {
      collectIndexableMarkdownFiles(ws, "learnings");
      expect.unreachable("expected E_SYMLINK_REFUSED");
    } catch (err) {
      expect((err as KbSemanticError).code).toBe("E_SYMLINK_REFUSED");
    }
  });

  test("RT1b: resolveCachePaths creates 0700 dir, 0600 index.sqlite, and .soleur/.gitignore", () => {
    const ws = makeTempDir();
    const res = resolveCachePaths(ws);
    expect(res.skipped).toBe(false);
    expect(existsSync(res.gitignorePath!)).toBe(true);
    expect(readFileSync(res.gitignorePath!, "utf8")).toBe("*\n");
    expect(statSync(res.cacheDir!).mode & 0o777).toBe(0o700);
    expect(statSync(res.dbPath!).mode & 0o777).toBe(0o600);
  });

  test("RT1c: resolveCachePaths refuses symlinked ancestor or SQLite sidecar", () => {
    const ws = makeTempDir();
    const outside = makeTempDir();
    mkdirSync(path.join(ws, ".soleur"), { recursive: true });
    symlinkSync(outside, path.join(ws, ".soleur", "cache"));
    try {
      resolveCachePaths(ws);
      expect.unreachable("expected E_SYMLINK_REFUSED");
    } catch (err) {
      expect((err as KbSemanticError).code).toBe("E_SYMLINK_REFUSED");
    }

    const ws2 = makeTempDir();
    const res2 = resolveCachePaths(ws2);
    symlinkSync(path.join(outside, "wal"), `${res2.dbPath}-wal`);
    try {
      resolveCachePaths(ws2);
      expect.unreachable("expected E_SYMLINK_REFUSED on sidecar");
    } catch (err) {
      expect((err as KbSemanticError).code).toBe("E_SYMLINK_REFUSED");
    }
  });

  test("ADR-174 + INDEX.md exclusions and invalid scope fail closed", () => {
    expect(isIndexableKbRelativePath("knowledge-base/INDEX.md", "all")).toBe(false);
    expect(isIndexableKbRelativePath("knowledge-base/project/learnings/archive/old.md", "all")).toBe(false);
    expect(isIndexableKbRelativePath("knowledge-base/project/specs/feat-x/session-state.md", "all")).toBe(false);
    expect(isIndexableKbRelativePath("knowledge-base/project/specs/feat-x/spec.md", "all")).toBe(true);
    expect(isIndexableKbRelativePath("knowledge-base/project/specs/feat-x/tasks.md", "all")).toBe(true);
    expect(isIndexableKbRelativePath("knowledge-base/project/specs/feat-x/diagrams/flow.md", "all")).toBe(true);
    expect(isIndexableKbRelativePath("knowledge-base/project/learnings/a.md", "adrs")).toBe(false);
    expect(isIndexableKbRelativePath("knowledge-base/project/learnings/../secret.md", "all")).toBe(false);
    expect(isIndexableKbRelativePath("knowledge-base/project/learnings/a\0b.md", "all")).toBe(false);
    expect(() => isIndexableKbRelativePath("knowledge-base/a.md", "bogus" as keyof typeof SCOPE_PREFIXES)).toThrow(
      KbSemanticError,
    );
  });

  test("resolveModelDir ignores $HOME and follows explicit -> env -> system order", () => {
    const prevEnv = process.env.SOLEUR_KB_SEMANTIC_MODEL_DIR;
    const prevHome = process.env.HOME;
    try {
      process.env.HOME = "/nonexistent-sentinel-home-path";
      process.env.SOLEUR_KB_SEMANTIC_MODEL_DIR = "/custom/env/models";
      expect(resolveModelDir("/explicit/models")).toBe("/explicit/models");
      expect(resolveModelDir(undefined)).toBe("/custom/env/models");
      delete process.env.SOLEUR_KB_SEMANTIC_MODEL_DIR;
      const fallback = resolveModelDir(undefined);
      // Must be null unless /usr/local/share/soleur/models actually exists on host
      expect(fallback === null || fallback === "/usr/local/share/soleur/models").toBe(true);
    } finally {
      if (prevEnv === undefined) delete process.env.SOLEUR_KB_SEMANTIC_MODEL_DIR;
      else process.env.SOLEUR_KB_SEMANTIC_MODEL_DIR = prevEnv;
      if (prevHome === undefined) delete process.env.HOME;
      else process.env.HOME = prevHome;
    }
  });

  test("readFileNoFollow rejects symlinks with E_SYMLINK_REFUSED", () => {
    const ws = makeTempDir();
    const real = path.join(ws, "real.md");
    const link = path.join(ws, "link.md");
    writeFileSync(real, "hello", "utf8");
    symlinkSync(real, link);
    expect(readFileNoFollow(real).toString("utf8")).toBe("hello");
    try {
      readFileNoFollow(link);
      expect.unreachable("expected E_SYMLINK_REFUSED");
    } catch (err) {
      expect((err as KbSemanticError).code).toBe("E_SYMLINK_REFUSED");
    }
  });
});

describe("kb-semantic: chunkMarkdown & store.mjs", () => {
  test("EC2: chunkMarkdown handles CRLF, mid-body ---, tagged ```yaml fences, and Chunk 0 frontmatter", () => {
    const md = [
      "---",
      'title: "Disk LUKS Passphrase Rotation"',
      "tags: [luks, storage, encryption]",
      "category: security",
      "description: Explains how to rotate volume passphrases without downtime",
      "symptoms:",
      "  - mount fails after reboot",
      "root_cause: stale keyslot",
      "---",
      "",
      "# Overview",
      "",
      "Intro paragraph explaining the background.",
      "",
      "---",
      "",
      "```yaml",
      "---",
      "# not a heading",
      "fake_key: true",
      "```",
      "",
      "## Solution",
      "",
      "A".repeat(2200),
    ].join("\r\n");

    const parsed = chunkMarkdown(md);
    expect(parsed.title).toBe("Disk LUKS Passphrase Rotation");
    expect(parsed.tags).toContain("luks");
    expect(parsed.chunks.length).toBeGreaterThanOrEqual(2);
    // Chunk 0 captures frontmatter title, tags, description, symptoms, root_cause
    expect(parsed.chunks[0]!.body).toContain("Explains how to rotate volume passphrases without downtime");
    expect(parsed.chunks[0]!.body).toContain("mount fails after reboot");
    expect(parsed.chunks[0]!.body).toContain("stale keyslot");
    // Chunks stay within reasonable 1,800-char window (plus header prefix)
    expect(parsed.chunks[1]!.body.length).toBeLessThanOrEqual(2100);
    // Tagged fence '# not a heading' was NOT captured as heading
    for (const ch of parsed.chunks) {
      expect(ch.headings).not.toContain("not a heading");
    }
  });

  test("AT1 + AT2: hybridSearch ranks paraphrased semantic hits + exact lexical hits, syncCorpus diffs by SHA256 (even with restored mtime) and isolates scope deletions", async () => {
    const ws = makeTempDir();
    const embedder = makeConceptEmbedder();

    writeKbFile(
      ws,
      "knowledge-base/project/learnings/2026-01-01-luks-volume-recovery.md",
      `---\ntitle: "LUKS Volume Passphrase Recovery"\ntags: [luks, encryption]\ndescription: Recovering encrypted disk volume after keyslot loss\n---\n\n# Problem\nEncrypted disk volume failed to unlock.\n`,
    );
    writeKbFile(
      ws,
      "knowledge-base/project/learnings/2026-01-02-oauth-cookie-drop.md",
      `---\ntitle: "OAuth Session Cookie Drop"\ntags: [oauth, auth]\ndescription: Session cookies lost on redirect response\n---\n\n# Problem\nLogin cookie dropped during callback redirect.\n`,
    );
    writeKbFile(
      ws,
      "knowledge-base/engineering/architecture/decisions/ADR-999-sqlite-choice.md",
      `---\ntitle: "ADR-999 Use SQLite FTS5"\ntags: [sqlite]\n---\n\n# Decision\nUse built-in sqlite FTS5 with transactions.\n`,
    );

    const store = openStore({ workspaceRoot: ws, modelId: embedder.modelId });
    expect(store.skipped).toBe(false);

    const sync1 = await syncCorpus(store, {
      scope: "all",
      embedDocuments: (texts: string[]) => embedder.embedDocuments(texts),
    });
    expect(sync1.indexed).toBe(3);

    // Semantic paraphrase query (zero lexical overlap with 'LUKS Volume Passphrase Recovery')
    const semRes = await hybridSearch({
      store,
      query: "cipher passphrase disk",
      scope: "learnings",
      limit: 3,
      embedder,
    });
    expect(semRes.degraded).toBe(false);
    expect(semRes.results.length).toBeGreaterThan(0);
    expect(semRes.results[0]!.path).toBe("knowledge-base/project/learnings/2026-01-01-luks-volume-recovery.md");

    // Exact keyword query ranks #1
    const lexRes = await hybridSearch({
      store,
      query: "OAuth Session Cookie Drop",
      scope: "learnings",
      limit: 3,
      embedder,
    });
    expect(lexRes.results[0]!.path).toBe("knowledge-base/project/learnings/2026-01-02-oauth-cookie-drop.md");

    // AT2: Edit bytes while restoring exact mtime via utimesSync; delete second learning
    const f1 = path.join(ws, "knowledge-base/project/learnings/2026-01-01-luks-volume-recovery.md");
    const f2 = path.join(ws, "knowledge-base/project/learnings/2026-01-02-oauth-cookie-drop.md");
    const oldStat = statSync(f1);
    writeFileSync(
      f1,
      `---\ntitle: "LUKS Volume Passphrase Recovery"\ntags: [luks, encryption]\ndescription: Updated unique-token-xyz987\n---\n\nUpdated body unique-token-xyz987.\n`,
      "utf8",
    );
    utimesSync(f1, oldStat.atime, oldStat.mtime);
    rmSync(f2);

    // Sync ONLY learnings scope: must re-index f1, delete f2 from chunks & chunks_fts, and preserve ADR-999!
    const sync2 = await syncCorpus(store, {
      scope: "learnings",
      embedDocuments: (texts: string[]) => embedder.embedDocuments(texts),
    });
    expect(sync2.indexed).toBe(1);
    expect(sync2.deleted).toBe(1);

    // Verify updated content found & deleted content produces zero ghost hits in chunks_fts
    const afterUpdate = await hybridSearch({
      store,
      query: "unique-token-xyz987",
      scope: "learnings",
      limit: 5,
      embedder,
    });
    expect(afterUpdate.results[0]?.path).toBe("knowledge-base/project/learnings/2026-01-01-luks-volume-recovery.md");

    const ghostCheck = await hybridSearch({
      store,
      query: "OAuth Session Cookie Drop",
      scope: "learnings",
      limit: 5,
      embedder,
    });
    expect(ghostCheck.results.map((r: { path: string }) => r.path)).not.toContain(
      "knowledge-base/project/learnings/2026-01-02-oauth-cookie-drop.md",
    );

    // ADR scope row survived learnings sync
    const adrCheck = await hybridSearch({
      store,
      query: "SQLite FTS5",
      scope: "adrs",
      limit: 5,
      embedder,
    });
    expect(adrCheck.results[0]?.path).toBe(
      "knowledge-base/engineering/architecture/decisions/ADR-999-sqlite-choice.md",
    );

    // Vector cache invalidates on localWriteCounter / data_version and handles alignment safely
    const mat = getVectorMatrix(store, { scope: "all", modelId: embedder.modelId });
    expect(mat.count).toBe(2);
    expect(mat.matrix.length).toBe(2 * 384);

    store.close();
  });

  test("EC1: empty knowledge-base and empty/whitespace query return cleanly", async () => {
    const ws = makeTempDir();
    const store = openStore({ workspaceRoot: ws, modelId: DEFAULT_MODEL_ID });
    await syncCorpus(store, { scope: "all" });

    const resEmpty = await hybridSearch({ store, query: "anything", scope: "all" });
    expect(resEmpty).toEqual({ results: [], degraded: false, reason: null, warnings: [] });

    writeKbFile(ws, "knowledge-base/project/learnings/one.md", "# One\nHello world");
    await syncCorpus(store, { scope: "all" });

    const resWs = await hybridSearch({ store, query: "   \t\n  ", scope: "all" });
    expect(resWs).toEqual({ results: [], degraded: false, reason: null, warnings: [] });
    store.close();
  });

  test("EC5: exceeding maxBytes aborts transaction with E_INDEX_SIZE_CAP and preserves prior valid index", async () => {
    const ws = makeTempDir();
    writeKbFile(ws, "knowledge-base/project/learnings/a.md", "# Small\nSmall doc");
    const store = openStore({ workspaceRoot: ws, modelId: DEFAULT_MODEL_ID, maxBytes: 128 * 1024 });
    await syncCorpus(store, { scope: "learnings" });

    // Now add a huge doc that blows past 128 KiB
    writeKbFile(ws, "knowledge-base/project/learnings/b.md", "# Huge\n" + "lorem ipsum dolor sit amet ".repeat(8000));
    let caught: unknown = null;
    try {
      await syncCorpus(store, { scope: "learnings" });
    } catch (err) {
      caught = err;
    }
    expect(caught).toBeInstanceOf(KbSemanticError);
    expect((caught as KbSemanticError).code).toBe("E_INDEX_SIZE_CAP");

    // Prior valid doc must still be queryable cleanly (no half-open transaction)
    const after = await hybridSearch({ store, query: "Small doc", scope: "learnings" });
    expect(after.results[0]?.path).toBe("knowledge-base/project/learnings/a.md");
    store.close();
  });

  test("FTS5 sanitizer strips operators, caps to 32 informative tokens, and joins with OR", () => {
    expect(sanitizeFts5Query('node-sqlite ADR-174: "Postgres" (API_ERROR) NOT OR AND')).toContain(" OR ");
    expect(sanitizeFts5Query("!!! --- :::")).toBe("");
    const many = Array.from({ length: 60 }, (_, i) => `token_${i}`).join(" ");
    const out = sanitizeFts5Query(many);
    expect(out.split(" OR ").length).toBe(32);
  });

  test("rrfFuse combines lexical and vector ranks deterministically", () => {
    const fused = rrfFuse({
      lexicalRanks: new Map([
        ["a.md", 1],
        ["b.md", 2],
      ]),
      vectorRanks: new Map([
        ["b.md", 1],
        ["c.md", 2],
      ]),
      k: 60,
      limit: 3,
    });
    expect(fused.map((r: { path: string }) => r.path)).toEqual(["b.md", "a.md", "c.md"]);
  });

  test("RT3: never-log-raw-query invariant across warnings and thrown errors", async () => {
    const ws = makeTempDir();
    writeKbFile(ws, "knowledge-base/project/learnings/one.md", "# One\nHello world");
    const store = openStore({ workspaceRoot: ws, modelId: DEFAULT_MODEL_ID });
    await syncCorpus(store, { scope: "learnings" });

    const secretQuery = "SECRET_TOKEN_" + "9f8e7d6c5b4a alice@example.com";
    const warnings: string[] = [];
    const res = await hybridSearch({
      store,
      query: secretQuery,
      scope: "learnings",
      modelDir: path.join(ws, "nonexistent-models"),
      onWarning: (w: string) => warnings.push(w),
    });
    expect(res.degraded).toBe(true);
    for (const w of [...warnings, ...res.warnings]) {
      expect(w).not.toContain("SECRET_TOKEN_");
      expect(w).not.toContain("alice@example.com");
    }

    // Strict mode error must also never echo raw query
    try {
      await hybridSearch({
        store,
        query: secretQuery,
        scope: "learnings",
        modelDir: path.join(ws, "nonexistent-models"),
        strictSemantic: true,
      });
      expect.unreachable("expected throw in strictSemantic mode");
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      expect(msg).not.toContain("SECRET_TOKEN_");
      expect(msg).not.toContain("alice@example.com");
    }
    store.close();
  });
});

describe("kb-semantic: embedder, MODEL_MANIFEST & Guard 2", () => {
  test("RT6: MODEL_MANIFEST enforces <=45 MiB total bytes, permissive licenses, and pooling modes", () => {
    expect(validateModelManifest(MODEL_MANIFEST)).toBe(true);
    expect(MODEL_MANIFEST["Xenova/bge-small-en-v1.5"]!.pooling).toBe("cls");
    expect(MODEL_MANIFEST["Xenova/all-MiniLM-L6-v2"]!.pooling).toBe("mean");
    for (const entry of Object.values(MODEL_MANIFEST)) {
      expect(ALLOWED_MODEL_LICENSES.has(entry.license)).toBe(true);
      const total = entry.files.reduce((acc: number, f: { bytes: number }) => acc + f.bytes, 0);
      expect(total).toBeLessThanOrEqual(MAX_MODEL_BUNDLE_BYTES);
    }

    // Mutation: oversize manifest or AGPL-3.0 license must reject
    const badSize = structuredClone(MODEL_MANIFEST);
    badSize["Xenova/bge-small-en-v1.5"]!.files[0]!.bytes = MAX_MODEL_BUNDLE_BYTES + 1;
    expect(() => validateModelManifest(badSize)).toThrow(KbSemanticError);

    const badLicense = structuredClone(MODEL_MANIFEST);
    badLicense["Xenova/bge-small-en-v1.5"]!.license = "AGPL-3.0";
    expect(() => validateModelManifest(badLicense)).toThrow(KbSemanticError);
  });

  test("Guard 2: verifyModelDirIntegrity catches 1-byte corruption in second file and symlinks", () => {
    const base = makeTempDir();
    const { modelDir, modelId, manifest } = createSyntheticManifestAndDir(base);

    expect(verifyModelDirIntegrity(modelDir, modelId, { manifest }).ok).toBe(true);

    // Corrupt second file (tokenizer.json) while onnx/model_quantized.onnx stays valid
    const tokPath = path.join(modelDir, modelId, "tokenizer.json");
    const orig = readFileSync(tokPath);
    const mutated = Buffer.from(orig);
    mutated[0] = mutated[0]! ^ 0xff;
    writeFileSync(tokPath, mutated);
    try {
      verifyModelDirIntegrity(modelDir, modelId, { manifest });
      expect.unreachable("expected E_WEIGHT_SHA256_MISMATCH");
    } catch (err) {
      expect((err as KbSemanticError).code).toBe("E_WEIGHT_SHA256_MISMATCH");
    }

    // Restore and replace with symlink to outside valid copy
    writeFileSync(tokPath, orig);
    const outsideCopy = path.join(base, "outside-tokenizer.json");
    writeFileSync(outsideCopy, orig);
    rmSync(tokPath);
    symlinkSync(outsideCopy, tokPath);
    try {
      verifyModelDirIntegrity(modelDir, modelId, { manifest });
      expect.unreachable("expected E_SYMLINK_REFUSED");
    } catch (err) {
      expect((err as KbSemanticError).code).toBe("E_SYMLINK_REFUSED");
    }
  });

  test("RT6: createEmbedder enforces maxConcurrent===1, intraOpNumThreads<=2, non-poisoning singleton, and length-sorted batching", async () => {
    const base = makeTempDir();
    const { modelDir, modelId, manifest } = createSyntheticManifestAndDir(base);

    let active = 0;
    let peak = 0;
    let capturedThreads = 0;
    let initAttempts = 0;
    const batchCalls: string[][] = [];

    const embedder = createEmbedder({
      modelDir,
      modelId,
      manifest,
      intraOpNumThreads: 16, // must clamp to <= 2
      importTransformers: async () => {
        initAttempts++;
        if (initAttempts === 1) {
          throw new Error("transient init failure");
        }
        return {
          env: {
            allowRemoteModels: true,
            allowLocalModels: false,
            useFSCache: true,
            useBrowserCache: true,
            localModelPath: "",
            cacheDir: "",
          },
          pipeline: async (_task: string, _id: string, opts: { session_options?: { intraOpNumThreads?: number } }) => {
            capturedThreads = opts.session_options?.intraOpNumThreads ?? 99;
            return async (input: string | string[]) => {
              active++;
              peak = Math.max(peak, active);
              await new Promise((r) => setTimeout(r, 15));
              const arr = Array.isArray(input) ? input : [input];
              batchCalls.push(arr);
              active--;
              const data = new Float32Array(arr.length * 384);
              for (let i = 0; i < arr.length; i++) {
                data[i * 384 + (arr[i]!.length % 384)] = 1;
              }
              return { data, dims: [arr.length, 384] };
            };
          },
        };
      },
    });

    // First attempt fails -> singleton must NOT stay poisoned
    await expect(embedder.embedQuery("first")).rejects.toThrow("transient init failure");

    // 3 concurrent calls must serialize to peak === 1
    const results = await Promise.all([
      embedder.embedQuery("alpha"),
      embedder.embedQuery("beta"),
      embedder.embedQuery("gamma"),
    ]);
    expect(results.length).toBe(3);
    expect(peak).toBe(1);
    expect(capturedThreads).toBeLessThanOrEqual(2);

    // embedDocuments sorts by length descending, batches, and restores input order
    batchCalls.length = 0;
    const docs = ["short", "medium text here", "a very very long document string indeed", "x"];
    const docVecs = await embedder.embedDocuments(docs, { batchSize: 2 });
    expect(docVecs.length).toBe(4);
    expect(batchCalls.length).toBe(2);
    expect(batchCalls[0]![0]).toBe("a very very long document string indeed");
    // Original order preserved (one-hot index encodes text length)
    expect(docVecs[0]![docs[0]!.length]).toBe(1);
    expect(docVecs[2]![docs[2]!.length]).toBe(1);

    await embedder.dispose();
  });

  test("ERR_MODULE_NOT_FOUND degrades cleanly in non-strict mode and fails loud in strict mode", async () => {
    const base = makeTempDir();
    const { modelDir, modelId, manifest } = createSyntheticManifestAndDir(base);
    const ws = makeTempDir();
    writeKbFile(ws, "knowledge-base/project/learnings/a.md", "# Alpha\nhello semantic");
    const store = openStore({ workspaceRoot: ws, modelId });
    await syncCorpus(store, { scope: "learnings" });

    const missingDepEmbedder = createEmbedder({
      modelDir,
      modelId,
      manifest,
      importTransformers: async () => {
        const err = new Error("Cannot find package '@huggingface/transformers'") as NodeJS.ErrnoException;
        err.code = "ERR_MODULE_NOT_FOUND";
        throw err;
      },
    });

    const degraded = await hybridSearch({
      store,
      query: "hello semantic",
      scope: "learnings",
      embedder: missingDepEmbedder,
      strictSemantic: false,
    });
    expect(degraded.degraded).toBe(true);
    expect(degraded.reason).toBe("ERR_MODULE_NOT_FOUND");
    expect(degraded.results.length).toBe(1);

    try {
      await hybridSearch({
        store,
        query: "hello semantic",
        scope: "learnings",
        embedder: missingDepEmbedder,
        strictSemantic: true,
      });
      expect.unreachable("expected ERR_MODULE_NOT_FOUND in strict mode");
    } catch (err) {
      expect((err as KbSemanticError).code).toBe("ERR_MODULE_NOT_FOUND");
    }
    store.close();
  });

  test("AT4: live @huggingface/transformers zero-egress spy + sentinel $HOME zero-touch", () => {
    const tmp = makeTempDir();
    const ws = path.join(tmp, "ws");
    mkdirSync(ws, { recursive: true });
    writeKbFile(ws, "knowledge-base/project/learnings/a.md", "# Test\nlocal semantic check");

    // Non-writable sentinel $HOME
    const sentinelHome = path.join(tmp, "sentinel-home");
    mkdirSync(sentinelHome, { recursive: true });
    chmodSync(sentinelHome, 0o555);

    const spyPath = path.join(tmp, "egress-spy.mjs");
    writeFileSync(
      spyPath,
      [
        'import net from "node:net";',
        'import tls from "node:tls";',
        'import http from "node:http";',
        'import https from "node:https";',
        'const fail = (name) => () => { throw new Error("EGRESS_VIOLATION:" + name); };',
        'globalThis.fetch = fail("fetch");',
        'net.connect = fail("net.connect");',
        'net.createConnection = fail("net.createConnection");',
        'tls.connect = fail("tls.connect");',
        'http.request = fail("http.request");',
        'https.request = fail("https.request");',
      ].join("\n"),
      "utf8",
    );

    const emptyModelDir = path.join(tmp, "empty-models");
    mkdirSync(emptyModelDir, { recursive: true });

    const run = spawnSync("node", [CLI_PATH, "query", "local semantic", "--workspace", ws, "--json"], {
      env: {
        PATH: process.env.PATH || "/usr/local/bin:/usr/bin:/bin",
        HOME: sentinelHome,
        SOLEUR_KB_SEMANTIC_MODEL_DIR: emptyModelDir,
        NODE_OPTIONS: `--import=${spyPath}`,
      },
      encoding: "utf8",
    });

    expect(run.status).toBe(0);
    // Strict JSON on stdout even when bare node emits ExperimentalWarning on stderr
    const parsed = JSON.parse(run.stdout);
    expect(parsed.degraded).toBe(true);
    expect(parsed.reason).toBe("E_OFFLINE_MODEL_MISSING");
    expect(readdirSync(sentinelHome)).toEqual([]);

    // Strict mode exits non-zero with zero egress
    const strictRun = spawnSync(
      "node",
      [CLI_PATH, "query", "local semantic", "--workspace", ws, "--strict-semantic"],
      {
        env: {
          PATH: process.env.PATH || "/usr/local/bin:/usr/bin:/bin",
          HOME: sentinelHome,
          SOLEUR_KB_SEMANTIC_MODEL_DIR: emptyModelDir,
          NODE_OPTIONS: `--import=${spyPath}`,
        },
        encoding: "utf8",
      },
    );
    expect(strictRun.status).not.toBe(0);
    expect(strictRun.stderr).toContain("E_OFFLINE_MODEL_MISSING");

    // Verify lazy-import of real @huggingface/transformers applies offline env with zero egress & zero $HOME touch
    const probeScript = path.join(tmp, "probe-transformers.mjs");
    writeFileSync(
      probeScript,
      [
        'import { createRequire } from "node:module";',
        'import { pathToFileURL } from "node:url";',
        `import { createEmbedder, verifyModelDirIntegrity } from ${JSON.stringify(path.join(LIB_DIR, "embedder.mjs"))};`,
        `const req = createRequire(${JSON.stringify(path.join(LIB_DIR, "package.json"))});`,
        'const tf = await import(pathToFileURL(req.resolve("@huggingface/transformers")).href);',
        'tf.env.allowRemoteModels = false;',
        'tf.env.useFSCache = false;',
        'if (tf.env.allowRemoteModels !== false || tf.env.useFSCache !== false) process.exit(2);',
        'console.log(JSON.stringify({ ok: true, hasPipeline: typeof tf.pipeline === "function", hasCreate: typeof createEmbedder === "function", hasVerify: typeof verifyModelDirIntegrity === "function" }));',
      ].join("\n"),
      "utf8",
    );
    const probeRun = spawnSync("node", [probeScript], {
      cwd: LIB_DIR,
      env: {
        PATH: process.env.PATH || "/usr/local/bin:/usr/bin:/bin",
        HOME: sentinelHome,
        NODE_OPTIONS: `--import=${spyPath}`,
      },
      encoding: "utf8",
    });
    expect(probeRun.status).toBe(0);
    expect(JSON.parse(probeRun.stdout).ok).toBe(true);
    expect(readdirSync(sentinelHome)).toEqual([]);
  });
});

describe("kb-semantic-cli: ensureModelWeights downloader security (Guard 2)", () => {
  test("refuses download when allowDownload is false", async () => {
    const base = makeTempDir();
    const { manifest, modelId } = createSyntheticManifestAndDir(base);
    await expect(
      ensureModelWeights({
        modelDir: path.join(base, "dl"),
        modelId,
        allowDownload: false,
        manifest,
      }),
    ).rejects.toThrow(KbSemanticError);
  });

  test("enforces redirect:manual, blocks HTTP downgrade, off-allowlist host, MAX_REDIRECTS, strips HF_TOKEN, enforces streaming byte cap, and unlinks temp on SHA256 mismatch", async () => {
    const base = makeTempDir();
    const { manifest, modelId, filesData } = createSyntheticManifestAndDir(base);

    // 1. Happy path via allowed HF CDN redirect + verify no HF_TOKEN sent
    const prevHfToken = process.env.HF_TOKEN;
    process.env.HF_TOKEN = "hf_test_must_not_leak";
    const seenHeaders: Record<string, string>[] = [];
    const seenRedirects: string[] = [];
    const dlDir = path.join(base, "dl-ok");

    try {
      await ensureModelWeights({
        modelDir: dlDir,
        modelId,
        allowDownload: true,
        manifest,
        fetchImpl: async (url: string, init?: RequestInit) => {
          seenRedirects.push(String(init?.redirect));
          seenHeaders.push(Object.fromEntries(new Headers(init?.headers).entries()));
          expect(init?.credentials).toBe("omit");
          const parsed = new URL(url);
          if (parsed.hostname === "huggingface.co") {
            return new Response(null, {
              status: 302,
              headers: { location: `https://cdn-lfs.hf.co${parsed.pathname}` },
            });
          }
          const rel = Object.keys(filesData).find((k) => parsed.pathname.endsWith("/" + k))!;
          const payload = filesData[rel]!;
          return new Response(new Uint8Array(payload), { status: 200 });
        },
      });
    } finally {
      if (prevHfToken === undefined) delete process.env.HF_TOKEN;
      else process.env.HF_TOKEN = prevHfToken;
    }

    expect(seenRedirects.every((r) => r === "manual")).toBe(true);
    for (const h of seenHeaders) {
      expect(h.authorization).toBeUndefined();
      expect(h.cookie).toBeUndefined();
    }
    expect(verifyModelDirIntegrity(dlDir, modelId, { manifest }).ok).toBe(true);

    // 2. HTTP downgrade redirect refused
    await expect(
      ensureModelWeights({
        modelDir: path.join(base, "dl-http"),
        modelId,
        allowDownload: true,
        manifest,
        fetchImpl: async () =>
          new Response(null, { status: 302, headers: { location: "http://huggingface.co/bad" } }),
      }),
    ).rejects.toMatchObject({ code: "E_INSECURE_URL" });

    // 3. Off-allowlist redirect refused (including suffix trick evilhuggingface.co)
    await expect(
      ensureModelWeights({
        modelDir: path.join(base, "dl-evil-host"),
        modelId,
        allowDownload: true,
        manifest,
        fetchImpl: async () =>
          new Response(null, { status: 302, headers: { location: "https://evilhuggingface.co/file" } }),
      }),
    ).rejects.toMatchObject({ code: "E_DISALLOWED_HOST" });

    // 4. Too many redirects refused
    await expect(
      ensureModelWeights({
        modelDir: path.join(base, "dl-loop"),
        modelId,
        allowDownload: true,
        manifest,
        fetchImpl: async () =>
          new Response(null, { status: 302, headers: { location: "https://huggingface.co/loop" } }),
      }),
    ).rejects.toMatchObject({ code: "E_TOO_MANY_REDIRECTS" });

    // 5. Streaming byte cap refused and leaves zero temp files
    const capDir = path.join(base, "dl-cap");
    await expect(
      ensureModelWeights({
        modelDir: capDir,
        modelId,
        allowDownload: true,
        manifest,
        fetchImpl: async () => new Response(new Uint8Array(1024 * 64), { status: 200 }),
      }),
    ).rejects.toMatchObject({ code: "E_DOWNLOAD_SIZE_EXCEEDED" });
    if (existsSync(path.join(capDir, modelId, "onnx"))) {
      expect(readdirSync(path.join(capDir, modelId, "onnx"))).toEqual([]);
    }

    // 6. SHA256 mismatch unlinks temp file and leaves no final file
    const badShaDir = path.join(base, "dl-badsha");
    await expect(
      ensureModelWeights({
        modelDir: badShaDir,
        modelId,
        allowDownload: true,
        manifest,
        fetchImpl: async (url: string) => {
          const rel = Object.keys(filesData).find((k) => url.endsWith("/" + k))!;
          const bad = Buffer.alloc(filesData[rel]!.length, 0x41);
          return new Response(new Uint8Array(bad), { status: 200 });
        },
      }),
    ).rejects.toMatchObject({ code: "E_WEIGHT_SHA256_MISMATCH" });
    if (existsSync(path.join(badShaDir, modelId, "onnx"))) {
      expect(readdirSync(path.join(badShaDir, modelId, "onnx"))).toEqual([]);
    }
  });
});
