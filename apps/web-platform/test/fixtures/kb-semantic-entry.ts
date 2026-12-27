// Bundled-server entry for `kb-semantic-service.bundled-server.test.ts`.
// Proves dist/server/index.cjs (esbuild CJS bundle with production build:server flags)
// loads server/kb-semantic-service.ts and the 4 native ESM lib/kb-semantic/*.mjs files cleanly.

import { mkdtempSync, mkdirSync, rmSync, unlinkSync, writeFileSync } from "node:fs";
import os from "node:os";
import path from "node:path";
import {
  loadKbSemanticModules,
  pruneDeletedKbSemanticDocs,
} from "../../server/kb-semantic-service";

async function main(): Promise<void> {
  const tmp = mkdtempSync(path.join(os.tmpdir(), "kb-sem-bundled-"));
  try {
    mkdirSync(path.join(tmp, "knowledge-base"), { recursive: true });
    const alphaPath = path.join(tmp, "knowledge-base", "alpha.md");
    writeFileSync(alphaPath, "# Alpha\nBundled CJS ESM check.\n");
    const mods = await loadKbSemanticModules();
    const store = mods.store.openStore({
      workspaceRoot: tmp,
      modelId: mods.embedder.DEFAULT_MODEL_ID,
    });
    const sync = await mods.store.syncCorpus(store, {
      scope: "all",
      embedDocuments: null,
    });
    const res = await mods.search.hybridSearch({
      store,
      query: "Bundled CJS ESM",
      scope: "all",
      limit: 5,
      lexicalOnly: true,
    });
    store.close();
    // Delete alpha.md and verify delete-only prune removes exactly 1 indexed document
    unlinkSync(alphaPath);
    const pruneRes = await pruneDeletedKbSemanticDocs(tmp, "bundled-ws-1");
    process.stdout.write(
      `<<<RESULT_BEGIN>>>${JSON.stringify({
        ok: true,
        modelId: mods.embedder.DEFAULT_MODEL_ID,
        indexed: sync.indexed,
        hitCount: res.results.length,
        firstPath: res.results[0]?.path ?? null,
        pruned: pruneRes.pruned,
        deleted: pruneRes.deleted ?? 0,
      })}<<<RESULT_END>>>`,
    );
  } catch (err) {
    process.stdout.write(
      `<<<RESULT_BEGIN>>>${JSON.stringify({
        ok: false,
        error: (err as Error)?.message ?? String(err),
      })}<<<RESULT_END>>>`,
    );
    process.exit(2);
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }
}

void main();
