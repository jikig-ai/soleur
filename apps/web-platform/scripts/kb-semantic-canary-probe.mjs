#!/usr/bin/env node
// Weight-free deploy-time canary probe for Stage 3 (#13311, ADR-337).
// Verifies baked SHA256 model integrity, @huggingface/transformers package
// resolution, and Node 22 built-in node:sqlite availability WITHOUT loading
// ONNX runtime weights (<15 MiB RSS inside the 1536m canary container).

import { DatabaseSync } from "node:sqlite";
import {
  DEFAULT_MODEL_ID,
  MODEL_MANIFEST,
  verifyModelDirIntegrity,
} from "../lib/kb-semantic/embedder.mjs";

const DEFAULT_SYSTEM_MODEL_DIR = "/usr/local/share/soleur/models";

function main() {
  const modelDir = process.argv[2] || process.env.SOLEUR_KB_SEMANTIC_MODEL_DIR || DEFAULT_SYSTEM_MODEL_DIR;
  const verified = verifyModelDirIntegrity(modelDir, DEFAULT_MODEL_ID, { manifest: MODEL_MANIFEST });
  const resolvedTransformers = import.meta.resolve("@huggingface/transformers");

  const db = new DatabaseSync(":memory:");
  try {
    db.exec("CREATE VIRTUAL TABLE _probe_fts USING fts5(body)");
    db.prepare("INSERT INTO _probe_fts(body) VALUES (?)").run("soleur semantic canary");
    const row = db
      .prepare("SELECT count(*) AS n FROM _probe_fts WHERE _probe_fts MATCH ?")
      .get("canary");
    if (!row || Number(row.n) !== 1) {
      throw new Error("fts5 in-memory smoke returned unexpected count");
    }
  } finally {
    db.close();
  }

  const rssMiB = Math.round((process.memoryUsage().rss / (1024 * 1024)) * 10) / 10;
  console.log(
    JSON.stringify({
      verdict: "ok",
      modelId: DEFAULT_MODEL_ID,
      files: verified.filesVerified,
      transformersResolved: Boolean(resolvedTransformers),
      sqliteFts5: true,
      rssMiB,
    }),
  );
}

try {
  main();
} catch (err) {
  console.error(
    JSON.stringify({
      verdict: "fail",
      code: err?.code || "E_PROBE_FAILED",
      message: String(err?.message || err).slice(0, 200),
    }),
  );
  process.exit(1);
}
