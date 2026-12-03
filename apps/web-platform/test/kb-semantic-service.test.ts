import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import {
  existsSync,
  mkdtempSync,
  mkdirSync,
  rmSync,
  symlinkSync,
  unlinkSync,
  writeFileSync,
} from "node:fs";
import os from "node:os";
import path from "node:path";

const mockMirrorWarnWithDebounce = vi.fn();
const mockMirrorWithDebounce = vi.fn();

vi.mock("@/server/observability", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/observability")>();
  return {
    ...actual,
    mirrorWarnWithDebounce: (...args: unknown[]) => mockMirrorWarnWithDebounce(...args),
    mirrorWithDebounce: (...args: unknown[]) => mockMirrorWithDebounce(...args),
  };
});

import {
  searchKbHybrid,
  pruneDeletedKbSemanticDocs,
  abortAndEvictWorkspaceSemanticIndex,
  disposeHostedKbSemanticRuntime,
  loadKbSemanticModules,
  __resetHostedKbSemanticForTests,
  __getHostedKbSemanticRuntimeForTests,
} from "@/server/kb-semantic-service";
import {
  beginReapChild,
  runExclusiveReap,
  isWorkspaceBeingReaped,
  __resetReapGuardForTests,
} from "@/server/workspace-reap-guard";
import type { KbSemanticEmbedder } from "@/lib/kb-semantic/types";

/**
 * Deterministic semantic concept embedder for founder business KB tests:
 * maps business concepts (revenue/ARR/pricing, churn/retention, hiring/recruiting,
 * legal/contract) onto orthogonal unit vectors so paraphrase queries match
 * semantically even with zero overlapping lexical words.
 */
function createFounderMockEmbedder(): {
  embedder: KbSemanticEmbedder;
  docCalls: number;
  queryCalls: number;
  disposed: boolean;
} {
  const state = { docCalls: 0, queryCalls: 0, disposed: false };
  const encode = (text: string): Float32Array => {
    const v = new Float32Array(384);
    const lower = text.toLowerCase();
    // Concept 0: revenue / pricing / ARR / subscription / cashflow
    if (/revenue|pricing|arr|subscription|invoice|billing|cashflow|burn|runway|money/.test(lower)) v[0] = 1;
    // Concept 1: customer retention / churn / onboarding / cancellation
    if (/churn|retention|cancel|renewal|onboarding|attrition|leaving/.test(lower)) v[1] = 1;
    // Concept 2: hiring / recruiting / candidates / interviews / headcount
    if (/hiring|recruit|candidate|interview|headcount|talent|offer/.test(lower)) v[2] = 1;
    // Concept 3: board / investors / fundraising / seed / equity
    if (/board|investor|fundrais|seed|equity|cap table|deck/.test(lower)) v[3] = 1;
    // Default unit direction
    if (v[0] === 0 && v[1] === 0 && v[2] === 0 && v[3] === 0) v[4] = 1;
    let norm = 0;
    for (let i = 0; i < v.length; i++) norm += v[i] * v[i];
    norm = Math.sqrt(norm);
    for (let i = 0; i < v.length; i++) v[i] /= norm;
    return v;
  };
  const embedder: KbSemanticEmbedder = {
    modelId: "Xenova/all-MiniLM-L6-v2",
    dims: 384,
    async embedQuery(text: string) {
      state.queryCalls++;
      return encode(text);
    },
    async embedDocuments(texts: string[]) {
      state.docCalls++;
      return texts.map(encode);
    },
    async dispose() {
      state.disposed = true;
    },
  };
  return {
    embedder,
    get docCalls() {
      return state.docCalls;
    },
    get queryCalls() {
      return state.queryCalls;
    },
    get disposed() {
      return state.disposed;
    },
  };
}

describe("kb-semantic-service (Stage 3 hosted runtime, founder KB & Guard 3)", () => {
  let tmpDir: string;
  let kbRoot: string;

  beforeEach(async () => {
    vi.clearAllMocks();
    __resetReapGuardForTests();
    await __resetHostedKbSemanticForTests(null);
    tmpDir = mkdtempSync(path.join(os.tmpdir(), "kb-sem-svc-"));
    kbRoot = path.join(tmpDir, "knowledge-base");
    mkdirSync(kbRoot, { recursive: true });
  });

  afterEach(async () => {
    await __resetHostedKbSemanticForTests(null);
    __resetReapGuardForTests();
    rmSync(tmpDir, { recursive: true, force: true });
  });

  it("cold workspace serves instant lexical results, runs single-flight backfill, and preserves non-.md/binary/archive/INDEX parity", async () => {
    // Plain-prose founder business KB (no YAML frontmatter, no H1 headings) + .txt/.csv/binary/archive/INDEX
    writeFileSync(
      path.join(kbRoot, "finance-notes.md"),
      "Quarterly burn rate and runway cashflow review for our subscription billing tiers.\n",
    );
    writeFileSync(
      path.join(kbRoot, "people-plan.md"),
      "Recruiting pipeline for senior account executive candidates and interview loop.\n",
    );
    writeFileSync(path.join(kbRoot, "contacts.csv"), "name,plan\nAcme,enterprise\n");
    writeFileSync(path.join(kbRoot, "scratch.txt"), "Quarterly runway spreadsheet notes\n");
    writeFileSync(path.join(kbRoot, "investor-deck.pdf"), Buffer.from("%PDF-1.4\n"));
    mkdirSync(path.join(kbRoot, "archive"), { recursive: true });
    writeFileSync(path.join(kbRoot, "archive", "old-runway.md"), "Archived runway note.\n");
    writeFileSync(path.join(kbRoot, "INDEX.md"), "# Index\nrunway pointer\n");

    const mock = createFounderMockEmbedder();
    await __resetHostedKbSemanticForTests({
      modelDir: "/fake/models",
      embedderFactory: () => mock.embedder,
      warmSyncCooldownMs: 60_000,
    });

    // Two simultaneous cold queries: both return immediately via lexical, spawning ONLY 1 background job.
    const [cold1, cold2] = await Promise.all([
      searchKbHybrid(tmpDir, kbRoot, "runway", { workspaceId: "ws-cold-1", userId: "u-1" }),
      searchKbHybrid(tmpDir, kbRoot, "runway", { workspaceId: "ws-cold-1", userId: "u-1" }),
    ]);
    expect(cold1.results.length).toBeGreaterThan(0);
    expect(cold2.results.length).toBeGreaterThan(0);

    // Wait for single-flight background backfill to complete
    const rt = __getHostedKbSemanticRuntimeForTests();
    const job = [...rt.inFlightJobs.values()][0];
    if (job) await job.promise;
    expect(mock.docCalls).toBe(1);

    // Warm paraphrase query with ZERO verbatim lexical overlap ("money" -> matches finance-notes.md via Concept 0!)
    const paraphrase = await searchKbHybrid(tmpDir, kbRoot, "money", {
      workspaceId: "ws-cold-1",
      userId: "u-1",
    });
    const financeHit = paraphrase.results.find((r) => r.path === "finance-notes.md");
    expect(financeHit).toBeDefined();
    expect(financeHit!.kind).toBe("content");
    expect(financeHit!.matches.length).toBeGreaterThan(0);
    // Guaranteed SearchOverlay contract: line >= 1, 0 <= start < end <= text.length
    for (const m of financeHit!.matches) {
      expect(m.line).toBeGreaterThanOrEqual(1);
      expect(m.highlight[0]).toBeGreaterThanOrEqual(0);
      expect(m.highlight[1]).toBeGreaterThan(m.highlight[0]);
      expect(m.highlight[1]).toBeLessThanOrEqual(m.text.length);
    }

    // Verify .csv, .txt, archive/, INDEX.md, and binary filename hits all survive warm merge with content before filename
    const csvRes = await searchKbHybrid(tmpDir, kbRoot, "Acme", { workspaceId: "ws-cold-1" });
    expect(csvRes.results.some((r) => r.path === "contacts.csv" && r.kind === "content")).toBe(true);

    const pdfRes = await searchKbHybrid(tmpDir, kbRoot, "investor-deck", { workspaceId: "ws-cold-1" });
    expect(pdfRes.results.some((r) => r.path === "investor-deck.pdf" && r.kind === "filename")).toBe(true);

    const runwayRes = await searchKbHybrid(tmpDir, kbRoot, "runway", { workspaceId: "ws-cold-1" });
    expect(runwayRes.results.some((r) => r.path === "scratch.txt")).toBe(true);
    expect(runwayRes.results.some((r) => r.path === "archive/old-runway.md")).toBe(true);
    expect(runwayRes.results.some((r) => r.path === "INDEX.md")).toBe(true);
    const firstFilenameIdx = runwayRes.results.findIndex((r) => r.kind === "filename");
    const lastContentIdx = runwayRes.results.findLastIndex((r) => r.kind === "content");
    if (firstFilenameIdx !== -1 && lastContentIdx !== -1) {
      expect(lastContentIdx).toBeLessThan(firstFilenameIdx);
    }

    // Punctuation-only and NUL-byte queries never throw 500
    const punct = await searchKbHybrid(tmpDir, kbRoot, "???", { workspaceId: "ws-cold-1" });
    expect(Array.isArray(punct.results)).toBe(true);
    const nul = await searchKbHybrid(tmpDir, kbRoot, "run\0way", { workspaceId: "ws-cold-1" });
    expect(Array.isArray(nul.results)).toBe(true);
  });

  it("skips >1 MiB or missing per-hit reads without throwing HTTP 400", async () => {
    writeFileSync(path.join(kbRoot, "big.md"), "# Big\n" + "keyword ".repeat(200));
    writeFileSync(path.join(kbRoot, "small.md"), "# Small\nkeyword entry\n");
    const mods = await loadKbSemanticModules();
    const store = mods.store.openStore({
      workspaceRoot: tmpDir,
      modelId: mods.embedder.DEFAULT_MODEL_ID,
    });
    await mods.store.syncCorpus(store, { scope: "all", embedDocuments: null });
    store.close();

    // Grow big.md past KB_MAX_FILE_SIZE (1 MiB) after indexing
    writeFileSync(path.join(kbRoot, "big.md"), "x".repeat(1_200_000));
    const res = await searchKbHybrid(tmpDir, kbRoot, "keyword", { workspaceId: "ws-big-1" });
    expect(res.results.some((r) => r.path === "small.md")).toBe(true);
    expect(res.results.some((r) => r.path === "big.md")).toBe(false);
  });

  it("Guard 3 (Art. 17): mid-embed delete + unconditional prune prevents resurrection and leaves unindexed workspaces 0-.soleur/", async () => {
    // Unindexed workspace: prune creates ZERO .soleur/
    const unindexedDir = mkdtempSync(path.join(os.tmpdir(), "kb-sem-unindexed-"));
    try {
      mkdirSync(path.join(unindexedDir, "knowledge-base"), { recursive: true });
      const pruneAbsent = await pruneDeletedKbSemanticDocs(unindexedDir, "ws-unindexed");
      expect(pruneAbsent).toEqual({ pruned: false, skipped: "absent" });
      expect(existsSync(path.join(unindexedDir, ".soleur"))).toBe(false);
    } finally {
      rmSync(unindexedDir, { recursive: true, force: true });
    }

    // Mid-embed race: pause embedDocuments while secret.md is deleted and pruned
    writeFileSync(path.join(kbRoot, "secret.md"), "# Secret\nConfidential salary data.\n");
    writeFileSync(path.join(kbRoot, "public.md"), "# Public\nCompany overview.\n");

    let releaseEmbed!: () => void;
    let embedEntered!: () => void;
    const enteredPromise = new Promise<void>((r) => {
      embedEntered = r;
    });
    const gatePromise = new Promise<void>((r) => {
      releaseEmbed = r;
    });

    await __resetHostedKbSemanticForTests({
      modelDir: "/fake/models",
      bgChunkBatchSize: 1,
      embedderFactory: () => ({
        modelId: "Xenova/all-MiniLM-L6-v2",
        dims: 384,
        async embedQuery() {
          return new Float32Array(384).fill(0.05);
        },
        async embedDocuments(texts: string[]) {
          embedEntered();
          await gatePromise;
          return texts.map(() => new Float32Array(384).fill(0.05));
        },
        async dispose() {},
      }),
    });

    // Seed initial index so secret.md exists on disk and in SQLite
    const mods = await loadKbSemanticModules();
    const initialStore = mods.store.openStore({
      workspaceRoot: tmpDir,
      modelId: mods.embedder.DEFAULT_MODEL_ID,
    });
    await mods.store.syncCorpus(initialStore, { scope: "all", embedDocuments: null });
    initialStore.close();

    // Trigger warm search that launches background embedding (unembedded chunks)
    await searchKbHybrid(tmpDir, kbRoot, "Company", { workspaceId: "ws-art17" });
    await enteredPromise;

    // Delete secret.md and run unconditional Art. 17 prune WHILE embedDocuments is paused
    unlinkSync(path.join(kbRoot, "secret.md"));
    const pruneRes = await pruneDeletedKbSemanticDocs(tmpDir, "ws-art17");
    expect(pruneRes.pruned).toBe(true);
    expect(pruneRes.deleted).toBe(1);

    // Release the paused embedDocuments — generation check must abort BEFORE BEGIN IMMEDIATE!
    releaseEmbed();
    const rt = __getHostedKbSemanticRuntimeForTests();
    const job = [...rt.inFlightJobs.values()][0];
    if (job) await job.promise;

    // Verify secret.md is completely absent from documents, chunks, and chunks_fts
    const verifyStore = mods.store.openStore({
      workspaceRoot: tmpDir,
      modelId: mods.embedder.DEFAULT_MODEL_ID,
    });
    try {
      const doc = verifyStore.db!
        .prepare("SELECT path FROM documents WHERE path = ?")
        .get("knowledge-base/secret.md");
      const chunk = verifyStore.db!
        .prepare("SELECT path FROM chunks WHERE path = ?")
        .get("knowledge-base/secret.md");
      const fts = verifyStore.db!
        .prepare("SELECT count(*) AS n FROM chunks_fts WHERE chunks_fts MATCH ?")
        .get("salary");
      expect(doc).toBeUndefined();
      expect(chunk).toBeUndefined();
      expect(Number(fts?.n ?? 0)).toBe(0);
    } finally {
      verifyStore.close();
    }
  });

  it("Guard 3: cross-bundle workspace-reap-guard, abortAndEvictWorkspaceSemanticIndex, symlink refusal, and 2s-bounded SIGTERM dispose", async () => {
    // 1. Symlink refusal on .soleur segment
    const symWs = mkdtempSync(path.join(os.tmpdir(), "kb-sem-sym-"));
    const symTarget = mkdtempSync(path.join(os.tmpdir(), "kb-sem-target-"));
    try {
      mkdirSync(path.join(symWs, "knowledge-base"), { recursive: true });
      writeFileSync(path.join(symWs, "knowledge-base", "doc.md"), "# Doc\nhello\n");
      symlinkSync(symTarget, path.join(symWs, ".soleur"));
      const pruneSym = await pruneDeletedKbSemanticDocs(symWs, "ws-sym");
      expect(pruneSym).toEqual({ pruned: false, skipped: "symlink" });
      expect(mockMirrorWithDebounce).toHaveBeenCalled();
    } finally {
      rmSync(symWs, { recursive: true, force: true });
      rmSync(symTarget, { recursive: true, force: true });
    }

    // 2. Cross-bundle reap guard via globalThis Symbol + beginReapChild hold
    const releaseHold = beginReapChild("ws-reap-1");
    expect(isWorkspaceBeingReaped("ws-reap-1")).toBe(true);
    expect(isWorkspaceBeingReaped("ws-other-2")).toBe(false);
    const pruneReaping = await pruneDeletedKbSemanticDocs(tmpDir, "ws-reap-1");
    expect(pruneReaping).toEqual({ pruned: false, skipped: "reaping" });
    releaseHold();
    expect(isWorkspaceBeingReaped("ws-reap-1")).toBe(false);

    // 3. abortAndEvictWorkspaceSemanticIndex inside runExclusiveReap clears vectorCacheClearers
    const evicted: Array<string | null> = [];
    __getHostedKbSemanticRuntimeForTests().vectorCacheClearers.add((dbPath) => evicted.push(dbPath));
    await runExclusiveReap("ws-evict-1", async () => {
      await abortAndEvictWorkspaceSemanticIndex("ws-evict-1", [tmpDir]);
    });
    expect(evicted.some((p) => p !== null && p.includes("ws-evict-1"))).toBe(true);

    // 4. SIGTERM dispose resolves within 2s bound even when ONNX dispose hangs 10s
    await __resetHostedKbSemanticForTests({
      modelDir: "/fake/models",
      embedderFactory: () => ({
        modelId: "Xenova/all-MiniLM-L6-v2",
        dims: 384,
        async embedQuery() {
          return new Float32Array(384).fill(0.1);
        },
        async embedDocuments(texts) {
          return texts.map(() => new Float32Array(384).fill(0.1));
        },
        dispose() {
          return new Promise<void>((r) => {
            const t = setTimeout(r, 10_000);
            t.unref?.();
          });
        },
      }),
    });
    // Force embedder init by creating index + running warm search
    writeFileSync(path.join(kbRoot, "a.md"), "# A\nhello world\n");
    const mods = await loadKbSemanticModules();
    const s = mods.store.openStore({ workspaceRoot: tmpDir, modelId: mods.embedder.DEFAULT_MODEL_ID });
    await mods.store.syncCorpus(s, {
      scope: "all",
      embedDocuments: async (texts) => texts.map(() => new Float32Array(384).fill(0.1)),
    });
    s.close();
    await searchKbHybrid(tmpDir, kbRoot, "hello", { workspaceId: "ws-term" });

    const t0 = Date.now();
    await disposeHostedKbSemanticRuntime();
    const elapsed = Date.now() - t0;
    expect(elapsed).toBeLessThan(3_000);
    expect(__getHostedKbSemanticRuntimeForTests().shuttingDown).toBe(true);
  });

  it("degrades to lexical search on integrity tamper and never leaks raw query or workspacePath to Sentry", async () => {
    writeFileSync(path.join(kbRoot, "note.md"), "# Note\nsensitive_query_token_xyz\n");
    const mods = await loadKbSemanticModules();
    const s = mods.store.openStore({ workspaceRoot: tmpDir, modelId: mods.embedder.DEFAULT_MODEL_ID });
    await mods.store.syncCorpus(s, {
      scope: "all",
      embedDocuments: async (texts) => texts.map(() => new Float32Array(384).fill(0.1)),
    });
    s.close();

    await __resetHostedKbSemanticForTests({
      modelDir: "/fake/models",
      embedderFactory: () => {
        throw new mods.paths.KbSemanticError("E_WEIGHT_SHA256_MISMATCH", `tampered in ${tmpDir}`);
      },
    });

    const secretQuery = "sensitive_query_token_xyz";
    const res = await searchKbHybrid(tmpDir, kbRoot, secretQuery, {
      workspaceId: "ws-tamper-1",
      userId: "user-tamper-1",
    });
    expect(res.results.some((r) => r.path === "note.md")).toBe(true);
    expect(__getHostedKbSemanticRuntimeForTests().integrityTripped).toBe(true);
    expect(mockMirrorWithDebounce).toHaveBeenCalled();

    // Zero-leak assertion across ALL Sentry mock calls: first arg is null, zero raw query, zero raw workspacePath
    for (const call of [...mockMirrorWithDebounce.mock.calls, ...mockMirrorWarnWithDebounce.mock.calls]) {
      expect(call[0]).toBeNull();
      const serialized = JSON.stringify(call);
      expect(serialized).not.toContain(secretQuery);
      expect(serialized).not.toContain(tmpDir);
      expect(serialized).not.toContain("ws-tamper-1");
    }
  });
});
