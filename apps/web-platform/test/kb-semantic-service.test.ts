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
  searchKbSemanticForConcierge,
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
    if (/revenue|pricing|arr|subscription|invoice|billing|cashflow|burn|runway|money/.test(lower)) v[0] = 1;
    if (/churn|retention|cancel|renewal|onboarding|attrition|leaving/.test(lower)) v[1] = 1;
    if (/hiring|recruit|candidate|interview|headcount|talent|offer/.test(lower)) v[2] = 1;
    if (/board|investor|fundrais|seed|equity|cap table|deck/.test(lower)) v[3] = 1;
    if (v[0] === 0 && v[1] === 0 && v[2] === 0 && v[3] === 0) v[4] = 1;
    let norm = 0;
    for (let i = 0; i < v.length; i++) norm += v[i] * v[i];
    norm = Math.sqrt(norm);
    for (let i = 0; i < v.length; i++) v[i] /= norm;
    return v;
  };
  const embedder: KbSemanticEmbedder = {
    modelId: "Xenova/all-MiniLM-L6-v2",
    dimensions: 384,
    pooling: "mean",
    intraOpNumThreads: 2,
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

  it("cold workspace serves instant lexical results, runs single-flight backfill, and preserves non-.md/binary/archive/INDEX/punctuation parity", async () => {
    writeFileSync(
      path.join(kbRoot, "finance-notes.md"),
      "Quarterly burn rate and runway cashflow review for our subscription billing tiers --- key metric.\n",
    );
    writeFileSync(
      path.join(kbRoot, "people-plan.md"),
      "Recruiting pipeline for senior account executive candidates and interview loop.\n",
    );
    writeFileSync(path.join(kbRoot, "contacts.csv"), "name,plan\nAcme,enterprise\n");
    writeFileSync(path.join(kbRoot, "scratch.txt"), "Quarterly runway spreadsheet notes\n");
    writeFileSync(path.join(kbRoot, "runway-slides.pdf"), Buffer.from("%PDF-1.4\n"));
    mkdirSync(path.join(kbRoot, "archive"), { recursive: true });
    writeFileSync(path.join(kbRoot, "archive", "old-runway.md"), "Archived runway note.\n");
    writeFileSync(path.join(kbRoot, "INDEX.md"), "# Index\nrunway pointer\n");

    const mock = createFounderMockEmbedder();
    await __resetHostedKbSemanticForTests({
      modelDir: "/fake/models",
      embedderFactory: () => mock.embedder,
      warmSyncCooldownMs: 60_000,
    });

    const [cold1, cold2] = await Promise.all([
      searchKbHybrid(tmpDir, kbRoot, "runway", { workspaceId: "ws-cold-1", userId: "u-1" }),
      searchKbHybrid(tmpDir, kbRoot, "runway", { workspaceId: "ws-cold-1", userId: "u-1" }),
    ]);
    expect(cold1.results.length).toBeGreaterThan(0);
    expect(cold2.results.length).toBeGreaterThan(0);

    const rt = __getHostedKbSemanticRuntimeForTests();
    for (const job of rt.inFlightJobs.values()) {
      await job.promise;
    }
    await rt.bgQueueTail;
    expect(rt.inFlightJobs.size).toBe(0);
    expect(mock.docCalls).toBe(1);

    // Warm paraphrase query with ZERO verbatim lexical overlap ("money" -> matches finance-notes.md)
    const paraphrase = await searchKbHybrid(tmpDir, kbRoot, "money", {
      workspaceId: "ws-cold-1",
      userId: "u-1",
    });
    const financeHit = paraphrase.results.find((r) => r.path === "finance-notes.md");
    expect(financeHit).toBeDefined();
    expect(financeHit!.kind).toBe("content");
    expect(financeHit!.matches.length).toBeGreaterThan(0);
    for (const m of financeHit!.matches) {
      expect(m.line).toBeGreaterThanOrEqual(1);
      expect(m.highlight[0]).toBeGreaterThanOrEqual(0);
      expect(m.highlight[1]).toBeGreaterThan(m.highlight[0]);
      expect(m.highlight[1]).toBeLessThanOrEqual(m.text.length);
    }

    // Non-.md, binary, archive/, INDEX.md parity + unconditional content-before-filename ordering
    const csvRes = await searchKbHybrid(tmpDir, kbRoot, "Acme", { workspaceId: "ws-cold-1" });
    expect(csvRes.results.some((r) => r.path === "contacts.csv" && r.kind === "content")).toBe(true);

    const runwayRes = await searchKbHybrid(tmpDir, kbRoot, "runway", { workspaceId: "ws-cold-1" });
    expect(runwayRes.results.some((r) => r.path === "scratch.txt")).toBe(true);
    expect(runwayRes.results.some((r) => r.path === "archive/old-runway.md")).toBe(true);
    expect(runwayRes.results.some((r) => r.path === "INDEX.md")).toBe(true);
    expect(runwayRes.results.some((r) => r.path === "runway-slides.pdf" && r.kind === "filename")).toBe(true);
    const firstFilenameIdx = runwayRes.results.findIndex((r) => r.kind === "filename");
    const lastContentIdx = runwayRes.results.findLastIndex((r) => r.kind === "content");
    expect(firstFilenameIdx).toBeGreaterThan(-1);
    expect(lastContentIdx).toBeGreaterThan(-1);
    expect(lastContentIdx).toBeLessThan(firstFilenameIdx);

    // Punctuation-only query preserves verbatim .md match (does NOT drop indexed .md files)
    const punct = await searchKbHybrid(tmpDir, kbRoot, "---", { workspaceId: "ws-cold-1" });
    expect(punct.results.some((r) => r.path === "finance-notes.md")).toBe(true);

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

    writeFileSync(path.join(kbRoot, "big.md"), "x".repeat(1_200_000));
    const res = await searchKbHybrid(tmpDir, kbRoot, "keyword", { workspaceId: "ws-big-1" });
    expect(res.results.some((r) => r.path === "small.md")).toBe(true);
    expect(res.results.some((r) => r.path === "big.md")).toBe(false);
  });

  it("Guard 3 (Art. 17): strictly delete-only prune aborts mid-embed race without upserting new files while OFF", async () => {
    const unindexedDir = mkdtempSync(path.join(os.tmpdir(), "kb-sem-unindexed-"));
    try {
      mkdirSync(path.join(unindexedDir, "knowledge-base"), { recursive: true });
      const pruneAbsent = await pruneDeletedKbSemanticDocs(unindexedDir, "ws-unindexed");
      expect(pruneAbsent).toEqual({ pruned: false, skipped: "absent" });
      expect(existsSync(path.join(unindexedDir, ".soleur"))).toBe(false);
    } finally {
      rmSync(unindexedDir, { recursive: true, force: true });
    }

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
        dimensions: 384,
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

    const mods = await loadKbSemanticModules();
    const initialStore = mods.store.openStore({
      workspaceRoot: tmpDir,
      modelId: mods.embedder.DEFAULT_MODEL_ID,
    });
    await mods.store.syncCorpus(initialStore, { scope: "all", embedDocuments: null });
    initialStore.close();

    await searchKbHybrid(tmpDir, kbRoot, "Company", { workspaceId: "ws-art17" });
    await enteredPromise;

    // Capture job handle BEFORE unlink/prune/release so await is unconditional
    const rt = __getHostedKbSemanticRuntimeForTests();
    expect(rt.inFlightJobs.size).toBe(1);
    const job = [...rt.inFlightJobs.values()][0];
    expect(job).toBeDefined();

    // Delete secret.md AND add brand-new file while flag is conceptually OFF:
    // strictly delete-only prune must purge secret.md and MUST NOT upsert brand-new.md (CLO L7)
    unlinkSync(path.join(kbRoot, "secret.md"));
    writeFileSync(path.join(kbRoot, "brand-new.md"), "# Brand New\nNever upsert while OFF.\n");

    const prunePromise = pruneDeletedKbSemanticDocs(tmpDir, "ws-art17");
    releaseEmbed();
    const pruneRes = await prunePromise;
    await job!.promise;

    expect(pruneRes.pruned).toBe(true);
    expect(pruneRes.deleted).toBe(1);

    const verifyStore = mods.store.openStore({
      workspaceRoot: tmpDir,
      modelId: mods.embedder.DEFAULT_MODEL_ID,
    });
    try {
      const secretDoc = verifyStore.db!
        .prepare("SELECT path FROM documents WHERE path = ?")
        .get("knowledge-base/secret.md");
      const secretChunk = verifyStore.db!
        .prepare("SELECT path FROM chunks WHERE path = ?")
        .get("knowledge-base/secret.md");
      const secretFts = verifyStore.db!
        .prepare("SELECT count(*) AS n FROM chunks_fts WHERE chunks_fts MATCH ?")
        .get("salary");
      const brandNewDoc = verifyStore.db!
        .prepare("SELECT path FROM documents WHERE path = ?")
        .get("knowledge-base/brand-new.md");
      expect(secretDoc).toBeUndefined();
      expect(secretChunk).toBeUndefined();
      expect(Number(secretFts?.n ?? 0)).toBe(0);
      expect(brandNewDoc).toBeUndefined();
    } finally {
      verifyStore.close();
    }
  });

  it("Guard 3: symlink refusal, cross-bundle reap guard, real vectorCacheClearer eviction, and bounded SIGTERM dispose", async () => {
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

    const releaseHold = beginReapChild("ws-reap-1");
    expect(isWorkspaceBeingReaped("ws-reap-1")).toBe(true);
    expect(isWorkspaceBeingReaped("ws-other-2")).toBe(false);
    const pruneReaping = await pruneDeletedKbSemanticDocs(tmpDir, "ws-reap-1");
    expect(pruneReaping).toEqual({ pruned: false, skipped: "reaping" });
    releaseHold();
    expect(isWorkspaceBeingReaped("ws-reap-1")).toBe(false);

    // Real store.mjs vectorCacheClearer is registered upon module load + abortAndEvict closes open stores & clears vector cache
    const mods = await loadKbSemanticModules();
    const rt = __getHostedKbSemanticRuntimeForTests();
    expect(rt.vectorCacheClearers.has(mods.store.clearVectorCache)).toBe(true);
    const evictWsDir = path.join(tmpDir, "ws-evict-1");
    mkdirSync(path.join(evictWsDir, "knowledge-base"), { recursive: true });
    writeFileSync(path.join(evictWsDir, "knowledge-base", "ev.md"), "# Evict\nhello evict\n");
    const evStore = mods.store.openStore({ workspaceRoot: evictWsDir, modelId: mods.embedder.DEFAULT_MODEL_ID });
    await mods.store.syncCorpus(evStore, { scope: "all", embedDocuments: null });
    const evKey = path.resolve(evictWsDir);
    rt.openStores.set(evKey, new Set([evStore]));
    const clearerSpy = vi.fn();
    rt.vectorCacheClearers.add(clearerSpy);
    try {
      await runExclusiveReap("ws-evict-1", async () => {
        await abortAndEvictWorkspaceSemanticIndex("ws-evict-1", [tmpDir]);
      });
      expect(rt.openStores.has(evKey)).toBe(false);
      expect(clearerSpy).toHaveBeenCalled();
    } finally {
      rt.vectorCacheClearers.delete(clearerSpy);
      evStore.close();
    }

    // Intermediate directory symlink inside knowledge-base/ MUST be rejected & pruned (no lstat leaf bypass)
    const symSubOutside = mkdtempSync(path.join(os.tmpdir(), "kb-sym-sub-out-"));
    try {
      writeFileSync(path.join(symSubOutside, "secret.md"), "# Outside\nsecret outside\n");
      const symSubWs = mkdtempSync(path.join(os.tmpdir(), "kb-sym-sub-ws-"));
      try {
        mkdirSync(path.join(symSubWs, "knowledge-base", "project"), { recursive: true });
        writeFileSync(path.join(symSubWs, "knowledge-base", "project", "legit.md"), "# Legit\nlegit token\n");
        const st = mods.store.openStore({ workspaceRoot: symSubWs, modelId: mods.embedder.DEFAULT_MODEL_ID });
        await mods.store.syncCorpus(st, { scope: "all", embedDocuments: null });
        // Now introduce an intermediate directory symlink + tampered index row pointing through it
        symlinkSync(symSubOutside, path.join(symSubWs, "knowledge-base", "project", "linkdir"));
        st.db!.prepare(
          "INSERT INTO documents (path, content_sha256, title, tags, chunk_count, indexed_at) VALUES (?, 'h', 'Outside', '', 0, 1)",
        ).run("knowledge-base/project/linkdir/secret.md");
        // A link inside the workspace, a directory with a note's name, and a row deeper than any note.
        const project = path.join(symSubWs, "knowledge-base", "project");
        mkdirSync(path.join(project, "archive"));
        writeFileSync(path.join(project, "archive", "old.md"), "# Old\n");
        symlinkSync("archive", path.join(project, "alias"));
        mkdirSync(path.join(project, "dir.md"));
        const deep = [...Array<string>(70).fill("d"), "deep.md"];
        mkdirSync(path.join(project, ...deep.slice(0, -1)), { recursive: true });
        writeFileSync(path.join(project, ...deep), "# Deep\n");
        const deepest = ["learnings", ...Array<string>(64).fill("d"), "deepest.md"].join("/");
        mkdirSync(path.dirname(path.join(symSubWs, "knowledge-base", "project", deepest)), { recursive: true });
        writeFileSync(path.join(project, deepest), "# Deepest\n");
        for (const row of ["alias/old.md", "dir.md", deep.join("/"), deepest]) {
          st.db!.prepare(
            "INSERT INTO documents (path, content_sha256, title, tags, chunk_count, indexed_at) VALUES (?, 'h', 'Row', '', 0, 1)",
          ).run(`knowledge-base/project/${row}`);
        }
        const genBefore = String((st.db!.prepare("SELECT value FROM meta WHERE key = 'write_gen'").get() as { value?: string })?.value ?? "");
        st.close();

        const prunedSymSub = await pruneDeletedKbSemanticDocs(symSubWs, "ws-sym-sub");
        expect(prunedSymSub).toEqual({ pruned: true, deleted: 4 });
        const checkSt = mods.store.openStore({ workspaceRoot: symSubWs, modelId: mods.embedder.DEFAULT_MODEL_ID });
        const remaining = checkSt.db!.prepare("SELECT path FROM documents").all().map((r) => String(r.path));
        const genAfter = String((checkSt.db!.prepare("SELECT value FROM meta WHERE key = 'write_gen'").get() as { value?: string })?.value ?? "");
        checkSt.close();
        expect(remaining.sort()).toEqual([`knowledge-base/project/${deepest}`, "knowledge-base/project/legit.md"].sort());
        // write_gen MUST preserve `<instanceId>:<seq>` format and strictly advance
        expect(genAfter).toMatch(/^.+:\d+$/);
        expect(genAfter).not.toBe(genBefore);
      } finally {
        rmSync(symSubWs, { recursive: true, force: true });
      }
    } finally {
      rmSync(symSubOutside, { recursive: true, force: true });
    }

    // SIGTERM dispose calls embedder.dispose() and respects the configured short bound (fast deterministic test)
    let disposeCalled = false;
    await __resetHostedKbSemanticForTests({
      modelDir: "/fake/models",
      disposeTimeoutMs: 50,
      embedderFactory: () => ({
        modelId: "Xenova/all-MiniLM-L6-v2",
        dimensions: 384,
        async embedQuery() {
          return new Float32Array(384).fill(0.1);
        },
        async embedDocuments(texts) {
          return texts.map(() => new Float32Array(384).fill(0.1));
        },
        dispose() {
          disposeCalled = true;
          return new Promise<void>((r) => {
            const t = setTimeout(r, 10_000);
            t.unref?.();
          });
        },
      }),
    });
    writeFileSync(path.join(kbRoot, "a.md"), "# A\nhello world\n");
    const s = mods.store.openStore({ workspaceRoot: tmpDir, modelId: mods.embedder.DEFAULT_MODEL_ID });
    await mods.store.syncCorpus(s, {
      scope: "all",
      embedDocuments: async (texts) => texts.map(() => new Float32Array(384).fill(0.1)),
    });
    s.close();
    await searchKbHybrid(tmpDir, kbRoot, "hello", { workspaceId: "ws-term" });

    await disposeHostedKbSemanticRuntime();
    expect(disposeCalled).toBe(true);
    expect(__getHostedKbSemanticRuntimeForTests().shuttingDown).toBe(true);
  });

  it("keeps activeQueryCount elevated across timed-out embedQuery (backpressure) and absorbs late rejection", async () => {
    writeFileSync(path.join(kbRoot, "slow.md"), "# Slow\nbackpressure verification doc\n");
    const mods = await loadKbSemanticModules();
    const s = mods.store.openStore({ workspaceRoot: tmpDir, modelId: mods.embedder.DEFAULT_MODEL_ID });
    await mods.store.syncCorpus(s, {
      scope: "all",
      embedDocuments: async (texts) => texts.map(() => new Float32Array(384).fill(0.1)),
    });
    s.close();

    let rejectSlow!: (e: Error) => void;
    await __resetHostedKbSemanticForTests({
      modelDir: "/fake/models",
      queryTimeoutMs: 25,
      embedderFactory: () => ({
        modelId: "Xenova/all-MiniLM-L6-v2",
        dimensions: 384,
        embedQuery() {
          return new Promise<Float32Array>((_, reject) => {
            rejectSlow = reject;
          });
        },
        async embedDocuments(texts) {
          return texts.map(() => new Float32Array(384).fill(0.1));
        },
        async dispose() {},
      }),
    });

    const res = await searchKbHybrid(tmpDir, kbRoot, "backpressure", { workspaceId: "ws-bp" });
    expect(res.results.some((r) => r.path === "slow.md")).toBe(true);
    // Underlying ONNX promise is still pending -> activeQueryCount MUST remain 1 (never prematurely 0)
    expect(__getHostedKbSemanticRuntimeForTests().activeQueryCount).toBe(1);

    // Late rejection after timeout must be absorbed cleanly without unhandledRejection and drain counter to 0
    rejectSlow(new Error("late E_EMBEDDER_DISPOSED"));
    await new Promise((r) => setTimeout(r, 10));
    expect(__getHostedKbSemanticRuntimeForTests().activeQueryCount).toBe(0);
  });

  it("a knowledge base over the index limit is walked once, not on every search", async () => {
    const dir = path.join(kbRoot, ...Array<string>(64).fill("d"));
    mkdirSync(dir, { recursive: true });
    for (let i = 0; i < 3_200; i++) writeFileSync(path.join(dir, `${i}.md`), "");
    writeFileSync(path.join(kbRoot, "note.md"), "# Note\nrunway\n");
    const capWarnings = () => mockMirrorWarnWithDebounce.mock.calls.filter((c) => JSON.stringify(c).includes("E_INDEX_SIZE_CAP")).length;

    for (let i = 0; i < 2; i++) {
      const page = await searchKbHybrid(tmpDir, kbRoot, "runway", { workspaceId: "ws-cap" });
      expect(page.results.some((r) => r.path === "note.md")).toBe(true);
      expect(await searchKbSemanticForConcierge(tmpDir, "runway", { workspaceId: "ws-cap" })).toMatchObject({
        results: [],
        degraded: true,
        reason: "E_INDEX_SIZE_CAP",
      });
      expect(capWarnings()).toBe(1);
    }

    await __resetHostedKbSemanticForTests(null);
    await searchKbSemanticForConcierge(tmpDir, "runway", { workspaceId: "ws-cap" });
    await searchKbSemanticForConcierge(tmpDir, "runway", { workspaceId: "ws-cap" });
    expect(capWarnings()).toBe(2);
  }, 60_000);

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
      workspaceId: "ws-tamper",
      userId: "u-tamper",
    });
    expect(res.results.some((r) => r.path === "note.md")).toBe(true);
    expect(__getHostedKbSemanticRuntimeForTests().integrityTripped).toBe(true);
    expect(mockMirrorWithDebounce).toHaveBeenCalled();

    for (const call of [...mockMirrorWithDebounce.mock.calls, ...mockMirrorWarnWithDebounce.mock.calls]) {
      // Arg 0 MUST be null (never raw Error object/message), and Arg 1 payload must never carry raw query/path/workspaceId
      expect(call[0]).toBeNull();
      const payloadJson = JSON.stringify(call[1]);
      expect(payloadJson).not.toContain(secretQuery);
      expect(payloadJson).not.toContain(tmpDir);
      expect(payloadJson).not.toContain("ws-tamper");
    }
    const serializedCalls = JSON.stringify([
      ...mockMirrorWithDebounce.mock.calls,
      ...mockMirrorWarnWithDebounce.mock.calls,
    ]);
    expect(serializedCalls).toContain("E_WEIGHT_SHA256_MISMATCH");
  });
});
