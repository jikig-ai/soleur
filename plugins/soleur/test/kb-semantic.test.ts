import { describe, test, expect, afterEach } from "bun:test";
import { createHash } from "node:crypto";
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  realpathSync,
  rmSync,
  statSync,
  symlinkSync,
  utimesSync,
  writeFileSync,
} from "node:fs";
import { spawnSync } from "node:child_process";
import { createRequire } from "node:module";
import path from "node:path";
import { Readable } from "node:stream";

const LIB_DIR = path.resolve(import.meta.dir, "../lib/kb-semantic");
const CLI_PATH = path.resolve(import.meta.dir, "../lib/kb-semantic-cli.mjs");

import {
  SCOPE_PREFIXES,
  KbSemanticError,
  assertContained,
  resolveCachePaths,
  resolveModelDir,
  isIndexableKbRelativePath,
  collectIndexableMarkdownFiles,
  readFileNoFollow,
} from "../lib/kb-semantic/paths.mjs";
import {
  chunkMarkdown,
  clearVectorCache,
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
  DEGRADABLE_CODES,
  sanitizeFts5Query,
  rrfFuse,
  hybridSearch,
} from "../lib/kb-semantic/search.mjs";
import {
  classifyStoreError,
  createDepsDirImporter,
  ensureModelWeights,
  parseArgs,
  runCli,
} from "../lib/kb-semantic-cli.mjs";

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

const AT4_PROBE_EXIT_MEANINGS: Record<number, string> = {
  3: "EGRESS_VIOLATION",
  4: 'HF_HUB_DISABLE_TELEMETRY !== "1"',
  5: "ERR_MODULE_NOT_FOUND | E_OFFLINE_MODEL_MISSING",
};
const AT4_MAX_STREAM_CHARS = 2000;

function canResolveTransformers(
  libDir: string,
  deps?: {
    exists?: (p: string) => boolean;
    resolve?: (spec: string, opts: { paths: string[] }) => string;
  },
): boolean {
  const exists = deps?.exists ?? existsSync;
  if (exists(path.join(libDir, "node_modules", "@huggingface", "transformers", "package.json"))) {
    return true;
  }
  const resolve =
    deps?.resolve ??
    ((spec: string, opts: { paths: string[] }) => createRequire(import.meta.url).resolve(spec, opts));
  for (const spec of ["@huggingface/transformers/package.json", "@huggingface/transformers"]) {
    try {
      resolve(spec, { paths: [libDir] });
      return true;
    } catch {
      // Try next specifier (handles packages whose exports map blocks ./package.json)
    }
  }
  return false;
}

function assertAt4TransformersAvailable(hasResolvable: boolean, isCi: boolean): void {
  if (isCi && !hasResolvable) {
    throw new Error(
      "AT4 live @huggingface/transformers probe failed fast under CI: @huggingface/transformers is not resolvable from plugins/soleur/lib/kb-semantic. " +
        "Run `npm ci --ignore-scripts` in plugins/soleur/lib/kb-semantic before running AT4 in CI (see #13641 / PR #13619).",
    );
  }
}

function formatBoundedAt4Stream(raw: string | undefined): string {
  const trimmed = (raw ?? "").trim();
  if (trimmed.length === 0) return "<empty>";
  if (trimmed.length <= AT4_MAX_STREAM_CHARS) return trimmed;
  return `...(truncated)\n${trimmed.slice(-AT4_MAX_STREAM_CHARS)}`;
}

function formatAt4SubprocessFailure(
  label: string,
  res: {
    status: number | null;
    signal: NodeJS.Signals | null;
    error?: Error;
    stdout?: string;
    stderr?: string;
  },
  context?: {
    hasResolvableTransformers?: boolean;
    isCiEnv?: boolean;
    probeExitCodes?: boolean;
  },
): string {
  const meaning =
    context?.probeExitCodes && res.status !== null ? AT4_PROBE_EXIT_MEANINGS[res.status] : undefined;
  const headerParts = [
    `${label} failed:`,
    `status=${String(res.status)}`,
    `signal=${String(res.signal)}`,
  ];
  if (meaning) headerParts.push(`meaning=${meaning}`);
  if (res.error) headerParts.push(`error=${res.error.message}`);
  if (context?.hasResolvableTransformers !== undefined) {
    headerParts.push(`hasResolvableTransformers=${String(context.hasResolvableTransformers)}`);
  }
  if (context?.isCiEnv !== undefined) {
    headerParts.push(`isCiEnv=${String(context.isCiEnv)}`);
  }
  return [
    headerParts.join(" "),
    `stderr: ${formatBoundedAt4Stream(res.stderr)}`,
    `stdout: ${formatBoundedAt4Stream(res.stdout)}`,
  ].join("\n");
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

    // Sibling prefix directory must fail assertContained with E_OUTSIDE_WORKSPACE (Guard 1 M3)
    const sibling = ws + "-evil";
    mkdirSync(sibling, { recursive: true });
    tempDirs.push(sibling);
    const evilFile = path.join(sibling, "secret.md");
    writeFileSync(evilFile, "secret", "utf8");

    try {
      assertContained(realpathSync(ws), evilFile);
      expect.unreachable("expected E_OUTSIDE_WORKSPACE");
    } catch (err) {
      expect((err as KbSemanticError).code).toBe("E_OUTSIDE_WORKSPACE");
    }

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

    // Negation rule in .soleur/.gitignore must fail closed with E_GITIGNORE_UNCOVERED
    const wsNeg = makeTempDir();
    mkdirSync(path.join(wsNeg, ".soleur"), { recursive: true });
    writeFileSync(path.join(wsNeg, ".soleur", ".gitignore"), "*\n!cache/kb-semantic/\n", "utf8");
    try {
      resolveCachePaths(wsNeg);
      expect.unreachable("expected E_GITIGNORE_UNCOVERED");
    } catch (err) {
      expect((err as KbSemanticError).code).toBe("E_GITIGNORE_UNCOVERED");
    }
    // Re-ignoring after a negation restores coverage
    writeFileSync(
      path.join(wsNeg, ".soleur", ".gitignore"),
      "*\n!cache/kb-semantic/\ncache/kb-semantic/\n",
      "utf8",
    );
    const resReCovered = resolveCachePaths(wsNeg);
    expect(resReCovered.skipped).toBe(false);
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

  test("resolveModelDir ignores $HOME, strips trailing slashes, rejects symlinked systemDir, and follows explicit -> env -> system order", () => {
    const prevEnv = process.env.SOLEUR_KB_SEMANTIC_MODEL_DIR;
    const prevHome = process.env.HOME;
    const base = makeTempDir();
    const realSys = path.join(base, "sys-models");
    const symSys = path.join(base, "sym-models");
    mkdirSync(realSys, { recursive: true });
    symlinkSync(realSys, symSys);
    try {
      process.env.HOME = "/nonexistent-sentinel-home-path";
      process.env.SOLEUR_KB_SEMANTIC_MODEL_DIR = "/custom/env/models/";
      expect(resolveModelDir("/explicit/models/")).toBe("/explicit/models");
      expect(resolveModelDir(undefined)).toBe("/custom/env/models");
      delete process.env.SOLEUR_KB_SEMANTIC_MODEL_DIR;
      expect(resolveModelDir(undefined, { systemDir: realSys })).toBe(realSys);
      expect(resolveModelDir(undefined, { systemDir: path.join(base, "missing") })).toBeNull();
      expect(() => resolveModelDir(undefined, { systemDir: symSys })).toThrow(KbSemanticError);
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

describe("kb-semantic: the index covers files inside the workspace", () => {
  const learnings = "knowledge-base/project/learnings";
  /** A workspace with notes, and a directory next to it with files of the same names. */
  const fixture = () => {
    const base = realpathSync(makeTempDir());
    const ws = path.join(base, "ws");
    const outside = path.join(base, "outside");
    for (const [dir, text] of [[path.join(ws, learnings), "own note"], [outside, "foreign note"]]) {
      mkdirSync(path.join(dir, "sub"), { recursive: true });
      for (const name of ["a.md", "b.md", "sub/c.md"]) writeFileSync(path.join(dir, name), `# ${text}\n\n${text}\n`, "utf8");
    }
    const swap = () => {
      rmSync(path.join(ws, learnings), { recursive: true });
      symlinkSync(outside, path.join(ws, learnings));
    };
    return { ws, swap };
  };
  const codeOf = async (run: () => unknown) => {
    try {
      await run();
      return "none";
    } catch (err) {
      return (err as KbSemanticError).code;
    }
  };

  test("readFileNoFollow with a root refuses a file outside it", async () => {
    const { ws, swap } = fixture();
    const file = path.join(ws, learnings, "a.md");
    expect(readFileNoFollow(file, { realRoot: ws }).toString("utf8")).toContain("own note");
    swap();
    expect(await codeOf(() => readFileNoFollow(file, { realRoot: ws }))).toBe("E_OUTSIDE_WORKSPACE");
  });

  test("a knowledge base over the work limit is refused as too large", async () => {
    const { ws } = fixture();
    const parent = path.join(ws, learnings, ...Array(63).fill("d"));
    // Neither of the two directories is over the limit by itself.
    for (const [name, count] of [["a", 2_500], ["b", 600]] as const) {
      const dir = path.join(parent, name);
      mkdirSync(dir, { recursive: true });
      for (let i = 0; i < count; i++) writeFileSync(path.join(dir, `${i}.md`), "", "utf8");
      if (name === "a") expect(collectIndexableMarkdownFiles(ws, "learnings").length).toBeGreaterThanOrEqual(count);
    }
    expect(await codeOf(() => collectIndexableMarkdownFiles(ws, "learnings"))).toBe("E_INDEX_SIZE_CAP");
  });

  test("files deeper than the index covers are left out", () => {
    const { ws } = fixture();
    for (const depth of [64, 65]) {
      const dir = path.join(ws, learnings, ...Array(depth).fill("d"));
      mkdirSync(dir, { recursive: true });
      writeFileSync(path.join(dir, `at-${depth}.md`), "x", "utf8");
    }
    const names = collectIndexableMarkdownFiles(ws, "learnings").map((f: { relPath: string }) => path.basename(f.relPath));
    expect(names).toContain("at-64.md");
    expect(names).not.toContain("at-65.md");
  });

  test("the walk stops at a directory that is not inside the workspace", () => {
    const { ws } = fixture();
    // In Node, because this replaces `lstatSync` in a module that has imported it by name; Bun 1.4 does not update such an import.
    const src = `
      import fs from "node:fs";
      import { syncBuiltinESMExports } from "node:module";
      const [lib, ws, notes, outside] = process.argv.slice(1);
      const { collectIndexableMarkdownFiles } = await import(lib);
      const lstat = fs.lstatSync;
      let swaps = 0;
      fs.lstatSync = (p, ...rest) => {
        const st = lstat(p, ...rest);
        if (p.endsWith("/sub") && swaps++ === 0) {
          fs.rmSync(notes, { recursive: true });
          fs.symlinkSync(outside, notes);
        }
        return st;
      };
      syncBuiltinESMExports();
      let code = "none";
      try { collectIndexableMarkdownFiles(ws, "learnings"); } catch (err) { code = err.code; }
      console.log(swaps, code);`;
    const args = [path.join(LIB_DIR, "paths.mjs"), ws, path.join(ws, learnings), path.join(ws, "../outside")];
    const run = spawnSync("node", ["--input-type=module", "-e", src, ...args], { encoding: "utf8", timeout: 15_000 });
    expect(run.stdout.trim()).toBe("1 E_OUTSIDE_WORKSPACE");
  });

  test("a sync stops at a file that is not inside the workspace", async () => {
    const { ws, swap } = fixture();
    const store = openStore({ workspaceRoot: ws, modelId: DEFAULT_MODEL_ID });
    try {
      let batches = 0;
      const embedDocuments = async (texts: string[]) => {
        if (++batches === 1) swap();
        return texts.map(() => new Float32Array(384).fill(0.05));
      };
      expect(await codeOf(() => syncCorpus(store, { scope: "learnings", embedDocuments, batchSize: 1 }))).toBe("E_OUTSIDE_WORKSPACE");
      expect(batches).toBe(1);
    } finally {
      store.close();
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

    const f1 = path.join(ws, "knowledge-base/project/learnings/2026-01-01-luks-volume-recovery.md");
    const f2 = path.join(ws, "knowledge-base/project/learnings/2026-01-02-oauth-cookie-drop.md");
    const fixedTime = new Date("2026-01-01T00:00:00Z");
    writeKbFile(
      ws,
      "knowledge-base/project/learnings/2026-01-01-luks-volume-recovery.md",
      `---\ntitle: "LUKS Volume Passphrase Recovery"\ntags: [luks, encryption]\ndescription: Recovering encrypted disk volume after keyslot loss\n---\n\n# Problem\nEncrypted disk volume failed to unlock.\n`,
    );
    utimesSync(f1, fixedTime, fixedTime);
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
    writeFileSync(
      f1,
      `---\ntitle: "LUKS Volume Passphrase Recovery"\ntags: [luks, encryption]\ndescription: Updated unique-token-xyz987\n---\n\nUpdated body unique-token-xyz987.\n`,
      "utf8",
    );
    utimesSync(f1, fixedTime, fixedTime);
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

  test("FTS5 sanitizer strips operators + stopwords, caps to 16 informative tokens, and joins with OR", () => {
    expect(sanitizeFts5Query('node-sqlite ADR-174: "Postgres" (API_ERROR) NOT OR AND')).toContain(" OR ");
    expect(sanitizeFts5Query("the sqlite database in a container")).toBe('"sqlite" OR "database" OR "container"');
    expect(sanitizeFts5Query("to be or not to be")).toContain('"to"');
    expect(sanitizeFts5Query("!!! --- :::")).toBe("");
    const many = Array.from({ length: 60 }, (_, i) => `token_${i}`).join(" ");
    const out = sanitizeFts5Query(many);
    expect(out.split(" OR ").length).toBe(16);
  });

  test("vectorMatrixLru invalidates across openStore() reopens, Art. 17 deletions, and empty scope", async () => {
    const ws = makeTempDir();
    const embedder = makeConceptEmbedder();
    writeKbFile(ws, "knowledge-base/project/learnings/keep.md", "# Keep\nsqlite vacuum btree");
    const delPath = writeKbFile(ws, "knowledge-base/project/learnings/erase.md", "# Erase\nluks disk cipher");

    const s1 = openStore({ workspaceRoot: ws, modelId: DEFAULT_MODEL_ID });
    await syncCorpus(s1, { scope: "learnings", embedDocuments: (t: string[]) => embedder.embedDocuments(t) });
    const m1 = getVectorMatrix(s1, { scope: "learnings" });
    expect(m1.count).toBe(2);
    s1.close();

    // External handle deletes doc (Art. 17 erasure) and commits
    rmSync(delPath);
    const s2 = openStore({ workspaceRoot: ws, modelId: DEFAULT_MODEL_ID });
    await syncCorpus(s2, { scope: "learnings", embedDocuments: (t: string[]) => embedder.embedDocuments(t) });
    s2.close();

    // Fresh handle must NOT hit stale vectorMatrixLru from s1
    const s3 = openStore({ workspaceRoot: ws, modelId: DEFAULT_MODEL_ID });
    const m3 = getVectorMatrix(s3, { scope: "learnings" });
    expect(m3.count).toBe(1);
    expect(m3.paths).toEqual(["knowledge-base/project/learnings/keep.md"]);
    const res = await hybridSearch({ store: s3, query: "encrypted volume passphrase", scope: "learnings", embedder });
    expect(res.results.map((r: { path: string }) => r.path)).not.toContain(
      "knowledge-base/project/learnings/erase.md",
    );

    // Deleting last doc must evict cached matrix cleanly
    rmSync(path.join(ws, "knowledge-base/project/learnings/keep.md"));
    await syncCorpus(s3, { scope: "learnings", embedDocuments: (t: string[]) => embedder.embedDocuments(t) });
    expect(getVectorMatrix(s3, { scope: "learnings" }).count).toBe(0);
    clearVectorCache(s3.dbPath);
    s3.close();
  });

  test("BOM, UTF-16 surrogate pairs, oversized markdown files, and NaN/zero-norm vectors are handled safely", async () => {
    // BOM + surrogate pairs placed directly across BOTH slice boundaries (1699..1700 start & 1799..1800 end)
    // chunkMarkdown prepends "Heading\n" (8 UTF-16 code units) to piece, so 1691 + 8 = 1699 places 🚀 at 1699..1700 and 1799..1800.
    const longPara = `${"a".repeat(1691)}🚀${"a".repeat(98)}🚀${"b".repeat(400)}`;
    const bomDoc = `\uFEFF---\ntitle: Emoji Doc\n---\n\n# Heading\n${longPara}`;
    const parsed = chunkMarkdown(bomDoc, { chunkSize: 1800, overlap: 100 });
    expect(parsed.title).toBe("Emoji Doc");
    expect(parsed.chunks.length).toBeGreaterThanOrEqual(3);
    // chunks[0] is frontmatter summary; chunks[1] & chunks[2] prove safeSliceEnd (1800 -> 1799) and safeSliceStart (1700 -> 1701)
    expect(parsed.chunks[1]!.body.length).toBe(1799);
    expect(parsed.chunks[2]!.body.startsWith("a".repeat(98) + "🚀")).toBe(true);
    for (const ch of parsed.chunks) {
      // No lone surrogates
      expect(/[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/.test(ch.body)).toBe(false);
    }

    // Oversized markdown file skipped cleanly with warning; valid small file gets real dense vector
    const ws = makeTempDir();
    writeKbFile(ws, "knowledge-base/project/learnings/small.md", "# Small\nnormal content");
    writeKbFile(ws, "knowledge-base/project/learnings/huge.md", "# Huge\n" + "x".repeat(2048));
    const store = openStore({ workspaceRoot: ws, modelId: DEFAULT_MODEL_ID });
    const warnings: string[] = [];
    const unitVec = new Float32Array(384);
    unitVec[0] = 1;
    const syncRes = await syncCorpus(store, {
      scope: "learnings",
      maxFileBytes: 512,
      embedDocuments: async (texts: string[]) => texts.map(() => new Float32Array(unitVec)),
      onWarning: (w: string) => warnings.push(w),
    });
    expect(syncRes.indexed).toBe(1);
    expect(syncRes.skippedOversized).toBe(1);
    expect(warnings.length).toBe(1);

    // Zero-norm & NaN query vectors must hit topKCosineChunks (matrixEntry.count > 0) and return zero vector hits
    const nanEmbedder = {
      modelId: DEFAULT_MODEL_ID,
      dimensions: 384,
      async embedQuery() {
        const v = new Float32Array(384);
        v[0] = Number.NaN;
        return v;
      },
      async dispose() {},
    };
    const zeroEmbedder = {
      modelId: DEFAULT_MODEL_ID,
      dimensions: 384,
      async embedQuery() {
        return new Float32Array(384);
      },
      async dispose() {},
    };
    const rLex = await hybridSearch({ store, query: "normal content", scope: "learnings", embedder: nanEmbedder });
    expect(rLex.results.length).toBe(1);
    expect(Number.isFinite(rLex.results[0]!.score)).toBe(true);

    // With zero lexical overlap, NaN and zero-norm query vectors must produce 0 bogus vector hits
    const rNanOnly = await hybridSearch({ store, query: "zzzzunmatchedtoken", scope: "learnings", embedder: nanEmbedder });
    expect(rNanOnly.results).toEqual([]);
    const rZeroOnly = await hybridSearch({ store, query: "zzzzunmatchedtoken", scope: "learnings", embedder: zeroEmbedder });
    expect(rZeroOnly.results).toEqual([]);
    store.close();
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
    expect(warnings.length).toBeGreaterThan(0);
    expect(res.warnings.length).toBeGreaterThan(0);
    for (const w of [...warnings, ...res.warnings]) {
      expect(w).not.toContain("SECRET_TOKEN_");
      expect(w).not.toContain("alice@example.com");
    }

    // Default modelDir: null (unbootstrapped workstation) MUST degrade visibly, never silently!
    const nullWarnings: string[] = [];
    const nullRes = await hybridSearch({
      store,
      query: "Hello world",
      scope: "learnings",
      modelDir: null,
      onWarning: (w: string) => nullWarnings.push(w),
    });
    expect(nullRes.degraded).toBe(true);
    expect(nullRes.reason).toBe("E_OFFLINE_MODEL_MISSING");
    expect(nullRes.warnings.length).toBe(1);
    expect(nullWarnings.length).toBe(1);
    expect(DEGRADABLE_CODES.has(nullRes.reason!)).toBe(true);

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

    // Restore and test unexpected unmanifested sibling file -> E_UNEXPECTED_MODEL_FILE
    writeFileSync(tokPath, orig);
    const strayFile = path.join(modelDir, modelId, "onnx", "model_int8.onnx");
    writeFileSync(strayFile, "stray-unverified-model");
    try {
      verifyModelDirIntegrity(modelDir, modelId, { manifest });
      expect.unreachable("expected E_UNEXPECTED_MODEL_FILE");
    } catch (err) {
      expect((err as KbSemanticError).code).toBe("E_UNEXPECTED_MODEL_FILE");
    }
    rmSync(strayFile);

    // Trailing-slash symlink on modelDir must STILL refuse with E_SYMLINK_REFUSED (POSIX lstat trap)
    const symModelDir = path.join(base, "sym-models");
    symlinkSync(modelDir, symModelDir);
    try {
      verifyModelDirIntegrity(symModelDir + "/", modelId, { manifest });
      expect.unreachable("expected E_SYMLINK_REFUSED on trailing-slash symlink");
    } catch (err) {
      expect((err as KbSemanticError).code).toBe("E_SYMLINK_REFUSED");
    }

    // Replace manifest file with symlink to outside valid copy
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

    // modelId containing "." or ".." traversal segments must be refused by validateModelManifest / verifyModelDirIntegrity
    for (const badId of ["../victim", "foo/..", "./bar"]) {
      const badManifest = {
        [badId]: {
          ...manifest[modelId],
          modelId: badId,
        },
      };
      expect(() => validateModelManifest(badManifest)).toThrow(KbSemanticError);
      expect(() => verifyModelDirIntegrity(modelDir, badId, { manifest: badManifest })).toThrow(KbSemanticError);
    }
  });

  test("RT6: createEmbedder enforces offline env, options, maxConcurrent===1, threads<=2, queryPrefix, tensor/pipe dispose, and length-sorted batching", async () => {
    const prevTelemetry = process.env.HF_HUB_DISABLE_TELEMETRY;
    delete process.env.HF_HUB_DISABLE_TELEMETRY;
    try {
    const base = makeTempDir();
    const { modelDir, modelId, manifest } = createSyntheticManifestAndDir(base);

    let active = 0;
    let peak = 0;
    let capturedOpts: {
      dtype?: string;
      local_files_only?: boolean;
      session_options?: { intraOpNumThreads?: number; interOpNumThreads?: number };
    } = {};
    let capturedPipeOpts: { pooling?: string; normalize?: boolean } = {};
    let initAttempts = 0;
    let pipeDisposed = 0;
    let tensorDisposed = 0;
    const batchCalls: string[][] = [];
    const mockEnv = {
      allowRemoteModels: true,
      allowLocalModels: false,
      useFSCache: true,
      useBrowserCache: true,
      localModelPath: "",
      cacheDir: "",
    };

    const embedder = createEmbedder({
      modelDir,
      modelId,
      manifest,
      intraOpNumThreads: 16, // must clamp to <= 2
      importTransformers: async () => {
        // HF_HUB_DISABLE_TELEMETRY must already be set BEFORE importTransformers executes
        expect(process.env.HF_HUB_DISABLE_TELEMETRY).toBe("1");
        initAttempts++;
        if (initAttempts === 1) {
          throw new Error("transient init failure");
        }
        return {
          env: mockEnv,
          pipeline: async (
            _task: string,
            _id: string,
            opts: {
              dtype?: string;
              local_files_only?: boolean;
              session_options?: { intraOpNumThreads?: number; interOpNumThreads?: number };
            },
          ) => {
            capturedOpts = opts;
            const fn = async (input: string | string[], pipeOpts?: { pooling?: string; normalize?: boolean }) => {
              capturedPipeOpts = pipeOpts ?? {};
              active++;
              peak = Math.max(peak, active);
              await Promise.resolve();
              const arr = Array.isArray(input) ? input : [input];
              batchCalls.push(arr);
              active--;
              const data = new Float32Array(arr.length * 384);
              for (let i = 0; i < arr.length; i++) {
                data[i * 384 + (arr[i]!.length % 384)] = 1;
              }
              return {
                data,
                dims: [arr.length, 384],
                dispose: () => {
                  tensorDisposed++;
                },
              };
            };
            fn.dispose = async () => {
              pipeDisposed++;
            };
            return fn;
          },
        };
      },
    });

    // First attempt fails -> singleton must NOT stay poisoned
    await expect(embedder.embedQuery("first")).rejects.toThrow("transient init failure");

    // 3 concurrent calls must serialize to peak === 1 and prepend queryPrefix
    const results = await Promise.all([
      embedder.embedQuery("alpha"),
      embedder.embedQuery("beta"),
      embedder.embedQuery("gamma"),
    ]);
    expect(results.length).toBe(3);
    expect(peak).toBe(1);
    expect(mockEnv.allowRemoteModels).toBe(false);
    expect(mockEnv.allowLocalModels).toBe(true);
    expect(mockEnv.useFSCache).toBe(false);
    expect(mockEnv.useBrowserCache).toBe(false);
    expect(mockEnv.localModelPath).toBe(modelDir);
    expect(mockEnv.cacheDir).toBe(modelDir);
    expect(capturedOpts.dtype).toBe("q8");
    expect(capturedOpts.local_files_only).toBe(true);
    expect(capturedOpts.session_options?.intraOpNumThreads).toBe(2);
    expect(capturedOpts.session_options?.interOpNumThreads).toBe(1);
    expect(capturedPipeOpts).toEqual({ pooling: "cls", normalize: true });
    expect(batchCalls[0]![0]).toBe(manifest[modelId]!.queryPrefix + "alpha");
    expect(tensorDisposed).toBe(3);

    // embedDocuments sorts by length descending, batches, and restores input order
    batchCalls.length = 0;
    const docs = ["short", "medium text here", "a very very long document string indeed", "x"];
    const docVecs = await embedder.embedDocuments(docs, { batchSize: 2 });
    expect(docVecs.length).toBe(4);
    expect(batchCalls.length).toBe(2);
    expect(batchCalls[0]![0]).toBe("a very very long document string indeed");
    expect(docVecs[0]![docs[0]!.length]).toBe(1);
    expect(docVecs[2]![docs[2]!.length]).toBe(1);

    await embedder.dispose();
    expect(pipeDisposed).toBe(1);
    await expect(embedder.embedQuery("after-dispose")).rejects.toMatchObject({
      code: "E_EMBEDDER_DISPOSED",
    });
    } finally {
      if (prevTelemetry === undefined) {
        delete process.env.HF_HUB_DISABLE_TELEMETRY;
      } else {
        process.env.HF_HUB_DISABLE_TELEMETRY = prevTelemetry;
      }
    }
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

    const isCiEnv =
      process.env.CI === "true" ||
      process.env.CI === "1" ||
      process.env.GITHUB_ACTIONS === "true";

    // Non-writable sentinel $HOME (restored to 0700 in finally for clean afterEach teardown)
    const sentinelHome = path.join(tmp, "sentinel-home");
    mkdirSync(sentinelHome, { recursive: true });
    chmodSync(sentinelHome, 0o555);
    try {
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
          'net.Socket.prototype.connect = fail("Socket.connect");',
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
        timeout: 15_000,
      });

      if (run.status !== 0) {
        throw new Error(formatAt4SubprocessFailure("AT4 CLI query (non-strict)", run, { isCiEnv }));
      }
      expect(run.status).toBe(0);
      // Strict JSON on stdout even when bare node emits ExperimentalWarning on stderr
      let parsed: { degraded: boolean; reason: string };
      try {
        parsed = JSON.parse(run.stdout);
      } catch (err) {
        throw new Error(
          `${formatAt4SubprocessFailure("AT4 CLI query (non-strict, invalid JSON stdout)", run, { isCiEnv })}\nparseError=${err instanceof Error ? err.message : String(err)}`,
        );
      }
      expect(parsed.degraded).toBe(true);
      expect(parsed.reason).toBe("E_OFFLINE_MODEL_MISSING");
      expect(readdirSync(sentinelHome)).toEqual([]);

      // Strict mode exits non-zero (and not signal-killed / spawn-failed) with zero egress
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
          timeout: 15_000,
        },
      );
      if (strictRun.status === 0 || strictRun.status === null) {
        throw new Error(
          formatAt4SubprocessFailure("AT4 CLI query (--strict-semantic)", strictRun, { isCiEnv }),
        );
      }
      expect(strictRun.status).not.toBe(0);
      expect(strictRun.stderr).toContain("E_OFFLINE_MODEL_MISSING");

      // Drive REAL createEmbedder() (no importTransformers injection!) against real @huggingface/transformers
      // with a synthetic verified modelDir so embedder.mjs › createEmbedder() runs real dynamic import + env pinning under spy.
      // #13363: Local clean worktrees do not run `npm ci` inside plugins/soleur/lib/kb-semantic/,
      // whereas CI always installs it in test-bun. Fail fast unconditionally in CI (#13641),
      // and skip locally with an explicit warning when absent.
      const hasResolvableTransformers = canResolveTransformers(LIB_DIR);
      assertAt4TransformersAvailable(hasResolvableTransformers, isCiEnv);
      if (!hasResolvableTransformers) {
        console.warn(
          "[kb-semantic.test] Skipping AT4 live @huggingface/transformers probe locally (#13363): @huggingface/transformers is not installed (run npm ci in plugins/soleur/lib/kb-semantic or set CI=true to enforce)",
        );
      } else {
        const synth = createSyntheticManifestAndDir(tmp);
        const probeScript = path.join(tmp, "probe-transformers.mjs");
        writeFileSync(
          probeScript,
          [
            `import { createEmbedder } from ${JSON.stringify(path.join(LIB_DIR, "embedder.mjs"))};`,
            `const manifest = ${JSON.stringify(synth.manifest)};`,
            `const emb = createEmbedder({ modelDir: ${JSON.stringify(synth.modelDir)}, modelId: ${JSON.stringify(synth.modelId)}, manifest });`,
            'let errMsg = "";',
            'try {',
            '  await emb.embedQuery("probe");',
            '} catch (e) {',
            '  errMsg = String(e?.message || e);',
            '}',
            'if (errMsg.includes("EGRESS_VIOLATION")) { console.error(errMsg); process.exit(3); }',
            'if (errMsg.includes("ERR_MODULE_NOT_FOUND") || errMsg.includes("E_OFFLINE_MODEL_MISSING")) { console.error(errMsg); process.exit(5); }',
            'if (process.env.HF_HUB_DISABLE_TELEMETRY !== "1") { console.error("telemetry not disabled: " + errMsg); process.exit(4); }',
            'await emb.dispose();',
            'console.log(JSON.stringify({ ok: true, sawExpectedLocalParseFailure: errMsg.length > 0 }));',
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
          timeout: 30_000,
        });
        if (probeRun.status !== 0) {
          throw new Error(
            formatAt4SubprocessFailure("AT4 live @huggingface/transformers probe", probeRun, {
              hasResolvableTransformers,
              isCiEnv,
              probeExitCodes: true,
            }),
          );
        }
        expect(probeRun.status).toBe(0);
        let probeOut: { ok: boolean; sawExpectedLocalParseFailure: boolean };
        try {
          probeOut = JSON.parse(probeRun.stdout);
        } catch (err) {
          throw new Error(
            `${formatAt4SubprocessFailure("AT4 live @huggingface/transformers probe (invalid JSON stdout)", probeRun, {
              hasResolvableTransformers,
              isCiEnv,
              probeExitCodes: true,
            })}\nparseError=${err instanceof Error ? err.message : String(err)}`,
          );
        }
        expect(probeOut.ok).toBe(true);
        expect(probeOut.sawExpectedLocalParseFailure).toBe(true);
        expect(readdirSync(sentinelHome)).toEqual([]);
      }
    } finally {
      chmodSync(sentinelHome, 0o700);
    }
  });

  test("AT4 diagnostic helper: canResolveTransformers fast-path, exports fallback, and miss (#13641)", () => {
    // Fast-path: existsSync hit skips resolve() entirely
    let resolveCalled = false;
    const fastPath = canResolveTransformers("/fake/kb-semantic", {
      exists: () => true,
      resolve: () => {
        resolveCalled = true;
        return "/should-not-run";
      },
    });
    expect(fastPath).toBe(true);
    expect(resolveCalled).toBe(false);

    // Fallback: bare specifier succeeds when package.json export is blocked
    const calls: string[] = [];
    const fallbackResolved = canResolveTransformers("/fake/kb-semantic", {
      exists: () => false,
      resolve: (spec: string) => {
        calls.push(spec);
        if (spec === "@huggingface/transformers/package.json") {
          const err = new Error("Package subpath './package.json' is not defined by exports") as NodeJS.ErrnoException;
          err.code = "ERR_PACKAGE_PATH_NOT_EXPORTED";
          throw err;
        }
        return "/hoisted/node_modules/@huggingface/transformers/dist/index.js";
      },
    });
    expect(fallbackResolved).toBe(true);
    expect(calls).toEqual(["@huggingface/transformers/package.json", "@huggingface/transformers"]);

    // Miss: returns false when all 3 probes miss
    const allMiss = canResolveTransformers("/fake/kb-semantic", {
      exists: () => false,
      resolve: () => {
        throw new Error("Cannot find module");
      },
    });
    expect(allMiss).toBe(false);
  });

  test("AT4 diagnostic helper: assertAt4TransformersAvailable CI fail-fast vs local skip (#13641)", () => {
    expect(() => assertAt4TransformersAvailable(false, true)).toThrow(/plugins\/soleur\/lib\/kb-semantic/);
    expect(() => assertAt4TransformersAvailable(false, true)).toThrow(/npm ci --ignore-scripts/);
    expect(() => assertAt4TransformersAvailable(false, false)).not.toThrow();
    expect(() => assertAt4TransformersAvailable(true, true)).not.toThrow();
  });

  test("AT4 diagnostic helper: formatAt4SubprocessFailure exit codes, signals, errors, context, and truncation (#13641)", () => {
    const exit5 = formatAt4SubprocessFailure(
      "AT4 probe",
      { status: 5, signal: null, stderr: "ERR_MODULE_NOT_FOUND: @huggingface/transformers", stdout: "" },
      { hasResolvableTransformers: false, isCiEnv: true, probeExitCodes: true },
    );
    expect(exit5).toContain("status=5");
    expect(exit5).toContain("ERR_MODULE_NOT_FOUND | E_OFFLINE_MODEL_MISSING");
    expect(exit5).toContain("hasResolvableTransformers=false");
    expect(exit5).toContain("isCiEnv=true");
    expect(exit5).toContain("ERR_MODULE_NOT_FOUND: @huggingface/transformers");
    expect(exit5).toContain("stdout: <empty>");

    const exit3 = formatAt4SubprocessFailure(
      "AT4 probe",
      { status: 3, signal: null, stderr: "EGRESS_VIOLATION:fetch", stdout: "out" },
      { probeExitCodes: true },
    );
    expect(exit3).toContain("EGRESS_VIOLATION");
    expect(exit3).toContain("EGRESS_VIOLATION:fetch");

    const exit4 = formatAt4SubprocessFailure(
      "AT4 probe",
      { status: 4, signal: null, stderr: "telemetry not disabled", stdout: "" },
      { probeExitCodes: true },
    );
    expect(exit4).toContain('HF_HUB_DISABLE_TELEMETRY !== "1"');

    // probeExitCodes=false must NOT mislabel exit 5 as a probe-specific exit code
    const nonProbe5 = formatAt4SubprocessFailure(
      "AT4 CLI",
      { status: 5, signal: null, stderr: "generic cli failure", stdout: "" },
      { probeExitCodes: false },
    );
    expect(nonProbe5).toContain("status=5");
    expect(nonProbe5).not.toContain("E_OFFLINE_MODEL_MISSING");
    expect(nonProbe5).toContain("generic cli failure");

    // Signal kill and spawn error
    const sigkill = formatAt4SubprocessFailure("AT4 strict", {
      status: null,
      signal: "SIGKILL",
      stderr: "",
      stdout: "",
    });
    expect(sigkill).toContain("status=null");
    expect(sigkill).toContain("signal=SIGKILL");
    expect(sigkill).toContain("stderr: <empty>");

    const spawnErr = formatAt4SubprocessFailure("AT4 CLI", {
      status: null,
      signal: null,
      error: new Error("spawnSync node ENOENT"),
      stderr: "",
      stdout: "",
    });
    expect(spawnErr).toContain("spawnSync node ENOENT");

    // Tail-biased 2000-char truncation preserves tail and prefixes ...(truncated)
    const longStderr = `${"A".repeat(2500)}TAIL_MARKER_13641`;
    const truncated = formatAt4SubprocessFailure("AT4 probe", {
      status: 1,
      signal: null,
      stderr: longStderr,
      stdout: "",
    });
    expect(truncated).toContain("...(truncated)");
    expect(truncated).toContain("TAIL_MARKER_13641");
    expect(truncated.length).toBeLessThan(2400);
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
    // Downloaded public weights are 0o644 readable for Stage 3 non-root UIDs
    expect(statSync(path.join(dlDir, modelId, "config.json")).mode & 0o777).toBe(0o644);

    // Idempotent second call must skip all already-verified files with ZERO network fetches
    let secondFetchCalls = 0;
    await ensureModelWeights({
      modelDir: dlDir,
      modelId,
      allowDownload: true,
      manifest,
      fetchImpl: async () => {
        secondFetchCalls++;
        throw new Error("should not fetch already-verified weights");
      },
    });
    expect(secondFetchCalls).toBe(0);

    // Embedded credentials, non-443 port, and non-2xx HTTP status refused
    await expect(
      ensureModelWeights({
        modelDir: path.join(base, "dl-cred"),
        modelId,
        allowDownload: true,
        manifest,
        fetchImpl: async () =>
          new Response(null, { status: 302, headers: { location: "https://user:pass@huggingface.co/x" } }),
      }),
    ).rejects.toMatchObject({ code: "E_URL_CREDENTIALS_REFUSED" });

    await expect(
      ensureModelWeights({
        modelDir: path.join(base, "dl-port"),
        modelId,
        allowDownload: true,
        manifest,
        fetchImpl: async () =>
          new Response(null, { status: 302, headers: { location: "https://huggingface.co:8443/x" } }),
      }),
    ).rejects.toMatchObject({ code: "E_DISALLOWED_PORT" });

    await expect(
      ensureModelWeights({
        modelDir: path.join(base, "dl-500"),
        modelId,
        allowDownload: true,
        manifest,
        fetchImpl: async () => new Response("server error", { status: 503 }),
      }),
    ).rejects.toMatchObject({ code: "E_DOWNLOAD_HTTP_ERROR" });

    // Symlinked relative modelDir must refuse without polluting CWD
    const relTarget = path.join(base, "real-rel-target");
    mkdirSync(relTarget, { recursive: true });
    const relLink = path.join(base, "rel-link");
    symlinkSync(relTarget, relLink);
    const prevCwd = process.cwd();
    try {
      process.chdir(base);
      await expect(
        ensureModelWeights({
          modelDir: "./rel-link",
          modelId,
          allowDownload: true,
          manifest,
          fetchImpl: async () => new Response(new Uint8Array(1), { status: 200 }),
        }),
      ).rejects.toMatchObject({ code: "E_SYMLINK_REFUSED" });
    } finally {
      process.chdir(prevCwd);
    }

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
    expect(readdirSync(capDir).filter((n) => n.startsWith(".tmp-download-"))).toEqual([]);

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
    expect(readdirSync(badShaDir).filter((n) => n.startsWith(".tmp-download-"))).toEqual([]);
  });

  test("CLI parseArgs, --help, -- separator, invalid --scope no-side-effect, and batch-bench NDJSON safety", async () => {
    expect(parseArgs(["--help"]).help).toBe(true);
    const sep = parseArgs(["query", "--limit=5", "--", "--ignore-scripts", "query"]);
    expect(sep.limit).toBe(5);
    expect(sep.positional).toEqual(["--ignore-scripts", "query"]);
    expect(() => parseArgs(["query", "--limit", "abc"])).toThrow(KbSemanticError);
    expect(() => parseArgs(["query", "--rrf-k", "0"])).toThrow(KbSemanticError);
    expect(() => parseArgs(["query", "--secret-flag-token"])).toThrow(KbSemanticError);
    try {
      parseArgs(["query", "--secret-flag-token"]);
    } catch (err) {
      expect((err as KbSemanticError).code).toBe("E_UNKNOWN_FLAG");
      expect((err as KbSemanticError).message).not.toContain("secret-flag-token");
    }

    // --help exits 0 with documented flags
    const helpRun = spawnSync("node", [CLI_PATH, "--help"], { encoding: "utf8" });
    expect(helpRun.status).toBe(0);
    expect(helpRun.stdout).toContain("--strict-semantic");
    expect(helpRun.stdout).toContain("batch-bench");

    // Invalid --scope must fail BEFORE creating .soleur/cache/kb-semantic/index.sqlite
    const ws = makeTempDir();
    const badScope = spawnSync("node", [CLI_PATH, "index", "--workspace", ws, "--scope", "bogus"], {
      encoding: "utf8",
    });
    expect(badScope.status).not.toBe(0);
    expect(badScope.stderr).toContain("E_INVALID_SCOPE");
    expect(existsSync(path.join(ws, ".soleur"))).toBe(false);

    // batch-bench NDJSON safety: malformed JSON and non-object JSON must fail with static E_INVALID_NDJSON and never leak raw input
    const synthBase = makeTempDir();
    const synth = createSyntheticManifestAndDir(synthBase);
    const secretToken = "SECRET_NDJSON_SENTINEL_XYZ987";

    for (const badLine of [`{"id":"1","query":"${secretToken}"\n`, `"${secretToken}"\n`, `[1,2,"${secretToken}"]\n`]) {
      let caught: unknown = null;
      try {
        await runCli(
          [
            "batch-bench",
            "--workspace",
            ws,
            "--scope",
            "learnings",
            "--model-dir",
            synth.modelDir,
            "--model",
            synth.modelId,
          ],
          { manifest: synth.manifest, inputStream: Readable.from([badLine]) },
        );
      } catch (err) {
        caught = err;
      }
      expect(caught).toBeInstanceOf(KbSemanticError);
      expect((caught as KbSemanticError).code).toBe("E_INVALID_NDJSON");
      expect((caught as KbSemanticError).message).not.toContain(secretToken);
    }
  });

  test("Stage 2: --deps-dir two-phase resolution, v4 conditional exports, symlink/escape refusal, and lazy import", async () => {
    // 1. Missing depsDir -> ERR_MODULE_NOT_FOUND
    const base = makeTempDir();
    expect(() => createDepsDirImporter(path.join(base, "nonexistent"))).toThrow(
      expect.objectContaining({ code: "ERR_MODULE_NOT_FOUND" }),
    );
    expect(() => createDepsDirImporter("")).toThrow(expect.objectContaining({ code: "E_INVALID_DEPS_DIR" }));

    // 2. Symlinked depsDir -> E_SYMLINK_REFUSED
    const realTarget = path.join(base, "real-deps");
    mkdirSync(realTarget, { recursive: true });
    const linkDeps = path.join(base, "link-deps");
    symlinkSync(realTarget, linkDeps);
    expect(() => createDepsDirImporter(linkDeps)).toThrow(
      expect.objectContaining({ code: "E_SYMLINK_REFUSED" }),
    );

    // 3. v4 conditional exports["."] picks "node" over "default" and supports transitive ESM import
    const v4Dir = path.join(base, "deps-v4");
    const v4Pkg = path.join(v4Dir, "node_modules", "@huggingface", "transformers");
    mkdirSync(path.join(v4Pkg, "dist"), { recursive: true });
    writeFileSync(
      path.join(v4Pkg, "package.json"),
      JSON.stringify({
        name: "@huggingface/transformers",
        type: "module",
        exports: {
          ".": {
            node: "./dist/transformers.node.mjs",
            default: "./dist/transformers.web.js",
          },
        },
      }),
      "utf8",
    );
    writeFileSync(
      path.join(v4Pkg, "dist", "helper.mjs"),
      'export const RUNTIME_TAG = "node-conditional-ok";\n',
      "utf8",
    );
    writeFileSync(
      path.join(v4Pkg, "dist", "transformers.node.mjs"),
      'import { RUNTIME_TAG } from "./helper.mjs";\nexport const env = {};\nexport const tag = RUNTIME_TAG;\nexport async function pipeline() { return async () => ({ data: new Float32Array(384).fill(1) }); }\n',
      "utf8",
    );
    writeFileSync(
      path.join(v4Pkg, "dist", "transformers.web.js"),
      'export const tag = "WRONG-WEB-BUNDLE";\n',
      "utf8",
    );

    const importer = createDepsDirImporter(v4Dir);
    expect(typeof importer).toBe("function");
    const mod = await importer();
    expect(mod.tag).toBe("node-conditional-ok");

    // 4. Path escape, missing target referenced by existing package.json, and malformed JSON fail loud (E_INVALID_DEPS_MANIFEST)
    const escDir = path.join(base, "deps-escape");
    const escPkg = path.join(escDir, "node_modules", "@huggingface", "transformers");
    mkdirSync(escPkg, { recursive: true });
    writeFileSync(
      path.join(escPkg, "package.json"),
      JSON.stringify({ name: "@huggingface/transformers", exports: { ".": "../evil.mjs" } }),
      "utf8",
    );
    expect(() => createDepsDirImporter(escDir)).toThrow(
      expect.objectContaining({ code: "E_INVALID_DEPS_MANIFEST" }),
    );

    const missTargetDir = path.join(base, "deps-missing-entry");
    const missTargetPkg = path.join(missTargetDir, "node_modules", "@huggingface", "transformers");
    mkdirSync(missTargetPkg, { recursive: true });
    writeFileSync(
      path.join(missTargetPkg, "package.json"),
      JSON.stringify({ name: "@huggingface/transformers", exports: { ".": "./dist/absent.mjs" } }),
      "utf8",
    );
    expect(() => createDepsDirImporter(missTargetDir)).toThrow(
      expect.objectContaining({ code: "E_INVALID_DEPS_MANIFEST" }),
    );

    const badJsonDir = path.join(base, "deps-bad-json");
    const badJsonPkg = path.join(badJsonDir, "node_modules", "@huggingface", "transformers");
    mkdirSync(badJsonPkg, { recursive: true });
    writeFileSync(path.join(badJsonPkg, "package.json"), "{not-valid-json", "utf8");
    expect(() => createDepsDirImporter(badJsonDir)).toThrow(
      expect.objectContaining({ code: "E_INVALID_DEPS_MANIFEST" }),
    );
  });

  test("Stage 2: --no-embed-sync rejected on non-query, skips ONNX on 0-vector scope, uses hybrid RRF on embedded scope, fails loud on tamper", async () => {
    const base = makeTempDir();
    const fixtureWs = path.join(base, "ws");
    mkdirSync(fixtureWs, { recursive: true });
    const fixtureL1 = "knowledge-base/project/learnings/l1.md";
    writeKbFile(fixtureWs, fixtureL1, "# SQLite Cache Coherency\nWAL and FTS5 sync notes.\n");
    const synth = createSyntheticManifestAndDir(base);

    // 1. --no-embed-sync rejected on non-query commands with E_USAGE
    await expect(runCli(["index", "--no-embed-sync", "--workspace", fixtureWs])).rejects.toMatchObject({
      code: "E_USAGE",
    });

    // 2. Build a synthetic --deps-dir whose entry throws if eagerly imported on a 0-vector scope
    const canaryDeps = path.join(base, "canary-deps");
    const canaryPkg = path.join(canaryDeps, "node_modules", "@huggingface", "transformers");
    mkdirSync(path.join(canaryPkg, "dist"), { recursive: true });
    writeFileSync(
      path.join(canaryPkg, "package.json"),
      JSON.stringify({ name: "@huggingface/transformers", type: "module", exports: { ".": "./dist/index.mjs" } }),
      "utf8",
    );
    writeFileSync(
      path.join(canaryPkg, "dist", "index.mjs"),
      'throw new Error("LAZY_IMPORT_SHOULD_NOT_FIRE_ON_ZERO_VECTOR_SCOPE");\n',
      "utf8",
    );

    let outBuf = "";
    const rc0 = await runCli(
      [
        "query",
        "--workspace",
        fixtureWs,
        "--scope",
        "learnings",
        "--model-dir",
        synth.modelDir,
        "--model",
        synth.modelId,
        "--deps-dir",
        canaryDeps,
        "--no-embed-sync",
        "--json",
        "--",
        "SQLite Cache",
      ],
      {
        manifest: synth.manifest,
        stdout: { write: (s: string) => { outBuf += s; return true; } },
        stderr: { write: () => true },
      },
    );
    expect(rc0).toBe(0);
    const parsed0 = JSON.parse(outBuf);
    expect(parsed0.results.length).toBe(1);
    expect(parsed0.results[0].path).toBe(fixtureL1);

    // 3. With pre-indexed vectors in scope, --no-embed-sync runs hybrid RRF (embedding only the query)
    // and refreshes newly added files into FTS5 without batch-embedding new docs.
    const embedder = makeConceptEmbedder(384);
    const store = openStore({ workspaceRoot: fixtureWs, modelId: synth.modelId });
    await syncCorpus(store, {
      scope: "learnings",
      embedDocuments: (texts: string[]) => embedder.embedDocuments(texts),
    });
    const l1Row = store.db
      .prepare("SELECT embedding FROM chunks WHERE path = ? AND embedding IS NOT NULL LIMIT 1")
      .get(fixtureL1) as { embedding: Uint8Array };
    expect(l1Row?.embedding).toBeDefined();
    const l1Vec = Array.from(
      new Float32Array(l1Row.embedding.buffer, l1Row.embedding.byteOffset, l1Row.embedding.byteLength / 4),
    );
    store.close();

    const fixtureL2 = "knowledge-base/project/learnings/l2.md";
    writeKbFile(fixtureWs, fixtureL2, "# Disk Encryption Notes\nLUKS volume key management.\n");

    const mockDeps = path.join(base, "mock-deps");
    const mockPkg = path.join(mockDeps, "node_modules", "@huggingface", "transformers");
    const callLogPath = path.join(base, "mock-embed-calls.jsonl");
    mkdirSync(path.join(mockPkg, "dist"), { recursive: true });
    writeFileSync(
      path.join(mockPkg, "package.json"),
      JSON.stringify({ name: "@huggingface/transformers", type: "module", exports: { ".": "./dist/index.mjs" } }),
      "utf8",
    );
    writeFileSync(
      path.join(mockPkg, "dist", "index.mjs"),
      `import { appendFileSync } from "node:fs";
const TARGET_VEC = ${JSON.stringify(l1Vec)};
const LOG_PATH = ${JSON.stringify(callLogPath)};
export const env = {};
export async function pipeline() {
  return async (texts) => {
    appendFileSync(LOG_PATH, JSON.stringify({ count: texts.length }) + "\\n", "utf8");
    const arr = new Float32Array(texts.length * TARGET_VEC.length);
    for (let i = 0; i < texts.length; i++) arr.set(TARGET_VEC, i * TARGET_VEC.length);
    return { data: arr };
  };
}
`,
      "utf8",
    );

    let outBuf2 = "";
    const rc2 = await runCli(
      [
        "query",
        "--workspace",
        fixtureWs,
        "--scope",
        "learnings",
        "--model-dir",
        synth.modelDir,
        "--model",
        synth.modelId,
        "--deps-dir",
        mockDeps,
        "--no-embed-sync",
        "--json",
        "--",
        "Disk Encryption",
      ],
      {
        manifest: synth.manifest,
        stdout: { write: (s: string) => { outBuf2 += s; return true; } },
        stderr: { write: () => true },
      },
    );
    expect(rc2).toBe(0);
    const parsed2 = JSON.parse(outBuf2);
    expect(parsed2.degraded).toBe(false);
    // Dense arm MUST match fixtureL1 (vectorRank === 1, lexicalRank === null) while FTS5 matches fixtureL2.
    const l1Hit = parsed2.results.find((r: { path: string }) => r.path === fixtureL1);
    const l2Hit = parsed2.results.find((r: { path: string }) => r.path === fixtureL2);
    expect(l1Hit).toBeDefined();
    expect(l1Hit.vectorRank).toBe(1);
    expect(l1Hit.lexicalRank).toBeNull();
    expect(l2Hit).toBeDefined();
    expect(l2Hit.lexicalRank).toBe(1);
    expect(l2Hit.vectorRank).toBeNull();

    // Confirm --no-embed-sync invoked pipeline exactly ONCE (query only) and left fixtureL2 unembedded.
    const embedCalls = readFileSync(callLogPath, "utf8")
      .trim()
      .split("\n")
      .filter(Boolean)
      .map((l) => JSON.parse(l) as { count: number });
    expect(embedCalls).toEqual([{ count: 1 }]);
    const verifyStore = openStore({ workspaceRoot: fixtureWs, modelId: synth.modelId });
    const l2Embedded = verifyStore.db
      .prepare("SELECT COUNT(*) AS n FROM chunks WHERE path = ? AND embedding IS NOT NULL")
      .get(fixtureL2) as { n: number };
    verifyStore.close();
    expect(l2Embedded.n).toBe(0);

    // 3b. runCli() production-binding checks:
    // - Missing --deps-dir degrades cleanly in non-strict query and fails loud in --strict-semantic.
    const missingDepsPath = path.join(base, "absent-deps-dir");
    let degOut = "";
    const degRc = await runCli(
      [
        "query",
        "--workspace",
        fixtureWs,
        "--scope",
        "learnings",
        "--model-dir",
        synth.modelDir,
        "--model",
        synth.modelId,
        "--deps-dir",
        missingDepsPath,
        "--json",
        "--",
        "Disk Encryption",
      ],
      {
        manifest: synth.manifest,
        stdout: { write: (s: string) => { degOut += s; return true; } },
        stderr: { write: () => true },
      },
    );
    expect(degRc).toBe(0);
    const degParsed = JSON.parse(degOut);
    expect(degParsed.degraded).toBe(true);
    expect(degParsed.reason).toBe("ERR_MODULE_NOT_FOUND");
    await expect(
      runCli(
        [
          "query",
          "--workspace",
          fixtureWs,
          "--scope",
          "learnings",
          "--model-dir",
          synth.modelDir,
          "--model",
          synth.modelId,
          "--deps-dir",
          missingDepsPath,
          "--strict-semantic",
          "--",
          "Disk Encryption",
        ],
        { manifest: synth.manifest },
      ),
    ).rejects.toMatchObject({ code: "ERR_MODULE_NOT_FOUND" });

    // - Malformed --deps-dir fails loud in non-strict query BEFORE creating .soleur/.
    const badDepsWs = path.join(base, "bad-deps-ws");
    mkdirSync(badDepsWs, { recursive: true });
    writeKbFile(badDepsWs, fixtureL1, "# Fresh Note\nBody.\n");
    const badDepsDir = path.join(base, "bad-deps-manifest");
    mkdirSync(path.join(badDepsDir, "node_modules", "@huggingface", "transformers"), { recursive: true });
    writeFileSync(
      path.join(badDepsDir, "node_modules", "@huggingface", "transformers", "package.json"),
      "{malformed",
      "utf8",
    );
    await expect(
      runCli(
        [
          "query",
          "--workspace",
          badDepsWs,
          "--scope",
          "learnings",
          "--model-dir",
          synth.modelDir,
          "--model",
          synth.modelId,
          "--deps-dir",
          badDepsDir,
          "--",
          "Fresh",
        ],
        { manifest: synth.manifest },
      ),
    ).rejects.toMatchObject({ code: "E_INVALID_DEPS_MANIFEST" });
    expect(existsSync(path.join(badDepsWs, ".soleur"))).toBe(false);

    // - Cold-build stderr notice fires on pre-created 0-vector index.sqlite during `index` (!opts.json).
    const coldWs = path.join(base, "cold-notice-ws");
    mkdirSync(coldWs, { recursive: true });
    writeKbFile(coldWs, fixtureL1, "# Cold Workspace Note\nNeeds initial dense build.\n");
    const preStore = openStore({ workspaceRoot: coldWs, modelId: synth.modelId });
    await syncCorpus(preStore, { scope: "learnings", embedDocuments: null });
    preStore.close();
    let coldErr = "";
    const coldRc = await runCli(
      [
        "index",
        "--workspace",
        coldWs,
        "--scope",
        "learnings",
        "--model-dir",
        synth.modelDir,
        "--model",
        synth.modelId,
        "--deps-dir",
        mockDeps,
      ],
      {
        manifest: synth.manifest,
        stdout: { write: () => true },
        stderr: { write: (s: string) => { coldErr += s; return true; } },
      },
    );
    expect(coldRc).toBe(0);
    expect(coldErr).toContain("building semantic index");

    // - Real-SQLite runCli() against a read-only .soleur/cache parent triggers wrapStoreSync -> E_READONLY_WORKSPACE.
    const roWs = path.join(base, "ro-cache-ws");
    mkdirSync(path.join(roWs, ".soleur", "cache"), { recursive: true });
    writeFileSync(path.join(roWs, ".soleur", ".gitignore"), "*\n", "utf8");
    writeKbFile(roWs, fixtureL1, "# RO Note\nContent.\n");
    chmodSync(path.join(roWs, ".soleur", "cache"), 0o555);
    try {
      await expect(
        runCli(
          [
            "query",
            "--workspace",
            roWs,
            "--scope",
            "learnings",
            "--model-dir",
            synth.modelDir,
            "--model",
            synth.modelId,
            "--deps-dir",
            missingDepsPath,
            "--",
            "RO",
          ],
          { manifest: synth.manifest },
        ),
      ).rejects.toMatchObject({ code: "E_READONLY_WORKSPACE" });
    } finally {
      chmodSync(path.join(roWs, ".soleur", "cache"), 0o755);
    }

    // 4. Tampered weight file still fails loud even with --no-embed-sync
    writeFileSync(path.join(synth.modelDir, synth.modelId, "config.json"), '{"tampered":true}', "utf8");
    await expect(
      runCli(
        [
          "query",
          "--workspace",
          fixtureWs,
          "--scope",
          "learnings",
          "--model-dir",
          synth.modelDir,
          "--model",
          synth.modelId,
          "--deps-dir",
          mockDeps,
          "--no-embed-sync",
          "--",
          "SQLite",
        ],
        { manifest: synth.manifest },
      ),
    ).rejects.toMatchObject({ code: "E_WEIGHT_SHA256_MISMATCH" });
  });

  test("Stage 2: download-weights CLO L1 stderr notice, flat .tmp-download staging, dead-PID/mtime cleanup, and !isFile refusal", async () => {
    const base = makeTempDir();
    const synth = createSyntheticManifestAndDir(base);
    const dlDir = path.join(base, "dl-clo");
    mkdirSync(dlDir, { recursive: true });

    // Plant 3 sibling temp files in absModelDir: live PID (must keep), dead PID (must sweep), old mtime (must sweep)
    const liveTmp = path.join(dlDir, `.tmp-download-${process.pid}-abcdef0123456789`);
    writeFileSync(liveTmp, "live-sibling", "utf8");

    const deadProc = spawnSync(process.execPath, ["-e", ""], { encoding: "utf8" });
    const deadPid = deadProc.pid!;
    const deadTmp = path.join(dlDir, `.tmp-download-${deadPid}-0011223344556677`);
    writeFileSync(deadTmp, "dead-sibling", "utf8");

    const agedTmp = path.join(dlDir, `.tmp-download-${process.pid}-fedcba9876543210`);
    writeFileSync(agedTmp, "aged-sibling", "utf8");
    const oldTime = new Date(Date.now() - 600_000);
    utimesSync(agedTmp, oldTime, oldTime);

    let outStr = "";
    let errStr = "";
    const rc = await runCli(["download-weights", "--model-dir", dlDir, "--model", synth.modelId, "--json"], {
      manifest: synth.manifest,
      stdout: { write: (s: string) => { outStr += s; return true; } },
      stderr: { write: (s: string) => { errStr += s; return true; } },
      fetchImpl: async (url: string) => {
        const rel = Object.keys(synth.filesData).find((k) => url.endsWith("/" + k))!;
        return new Response(new Uint8Array(synth.filesData[rel]!), { status: 200 });
      },
    });
    expect(rc).toBe(0);
    // stdout is valid JSON, stderr carries CLO L1 Hugging Face notice exactly once
    expect(JSON.parse(outStr).ok).toBe(true);
    expect(errStr).toContain("huggingface.co");
    expect(errStr.split("\n").filter((l) => l.includes("huggingface.co")).length).toBe(1);
    // Live sibling preserved; dead-PID and aged siblings cleaned
    expect(existsSync(liveTmp)).toBe(true);
    expect(existsSync(deadTmp)).toBe(false);
    expect(existsSync(agedTmp)).toBe(false);

    // Second already-verified run emits ZERO fetches and ZERO stderr notice
    let errStr2 = "";
    const rc2 = await runCli(["download-weights", "--model-dir", dlDir, "--model", synth.modelId, "--json"], {
      manifest: synth.manifest,
      stdout: { write: () => true },
      stderr: { write: (s: string) => { errStr2 += s; return true; } },
      fetchImpl: async () => {
        throw new Error("should not fetch already-verified weights");
      },
    });
    expect(rc2).toBe(0);
    expect(errStr2).toBe("");

    // Mid-download abort leaves ZERO files inside <modelDir>/<modelId>/
    const abortDir = path.join(base, "dl-abort");
    await expect(
      ensureModelWeights({
        modelDir: abortDir,
        modelId: synth.modelId,
        allowDownload: true,
        manifest: synth.manifest,
        fetchImpl: async () => {
          const stream = new ReadableStream({
            start(controller) {
              controller.enqueue(new Uint8Array([1, 2, 3]));
              controller.error(new Error("simulated network drop"));
            },
          });
          return new Response(stream, { status: 200 });
        },
      }),
    ).rejects.toThrow();
    const modelSub = path.join(abortDir, synth.modelId);
    if (existsSync(path.join(modelSub, "onnx"))) {
      expect(readdirSync(path.join(modelSub, "onnx"))).toEqual([]);
    }
    expect(readdirSync(abortDir).filter((n) => n.startsWith(".tmp-download-"))).toEqual([]);

    // Directory at weight destination throws E_NOT_REGULAR_FILE before fetching
    const dirDestBase = path.join(base, "dl-dirdest");
    mkdirSync(path.join(dirDestBase, synth.modelId, "config.json"), { recursive: true });
    let fetchedDirDest = 0;
    await expect(
      ensureModelWeights({
        modelDir: dirDestBase,
        modelId: synth.modelId,
        allowDownload: true,
        manifest: synth.manifest,
        fetchImpl: async () => {
          fetchedDirDest++;
          return new Response(new Uint8Array(1), { status: 200 });
        },
      }),
    ).rejects.toMatchObject({ code: "E_NOT_REGULAR_FILE" });
    expect(fetchedDirDest).toBe(0);
  });

  test("Stage 2: classifyStoreError maps SQLITE_BUSY/READONLY and preserves SQLITE_CORRUPT fail-loud", () => {
    const busy = Object.assign(new Error("database is locked"), { code: "ERR_SQLITE_ERROR", errcode: 5 });
    const busyExt = Object.assign(new Error("busy recovery"), { code: "ERR_SQLITE_ERROR", errcode: 261 }); // 261 & 0xff === 5
    const locked = Object.assign(new Error("table locked"), { code: "ERR_SQLITE_ERROR", errcode: 6 });
    const ro = Object.assign(new Error("readonly"), { code: "ERR_SQLITE_ERROR", errcode: 8 });
    const erofs = Object.assign(new Error("EROFS"), { code: "EROFS" });
    const corrupt = Object.assign(new Error("database disk image is malformed"), {
      code: "ERR_SQLITE_ERROR",
      errcode: 11,
    });
    const notadb = Object.assign(new Error("file is not a database"), {
      code: "ERR_SQLITE_ERROR",
      errcode: 26,
    });
    const kbe = new KbSemanticError("E_WEIGHT_SHA256_MISMATCH", "tamper");

    expect((classifyStoreError(busy) as KbSemanticError).code).toBe("E_SQLITE_BUSY");
    expect((classifyStoreError(busyExt) as KbSemanticError).code).toBe("E_SQLITE_BUSY");
    expect((classifyStoreError(locked) as KbSemanticError).code).toBe("E_SQLITE_BUSY");
    expect((classifyStoreError(ro) as KbSemanticError).code).toBe("E_READONLY_WORKSPACE");
    expect((classifyStoreError(erofs) as KbSemanticError).code).toBe("E_READONLY_WORKSPACE");
    expect(classifyStoreError(corrupt)).toBe(corrupt);
    expect(classifyStoreError(notadb)).toBe(notadb);
    expect(classifyStoreError(kbe)).toBe(kbe);
  });
});
