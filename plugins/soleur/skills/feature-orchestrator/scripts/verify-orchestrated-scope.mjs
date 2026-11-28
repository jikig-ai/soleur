#!/usr/bin/env node
import fs from "node:fs";
import { verifyScopeContainment } from "../lib/feature-graph.mjs";

function parseArgs(argv) {
  const args = { _: [] };
  for (let i = 0; i < argv.length; i += 1) {
    if (!argv[i].startsWith("--")) {
      args._.push(argv[i]);
      continue;
    }
    const key = argv[i].slice(2).replaceAll("-", "_");
    if (i + 1 < argv.length && !argv[i + 1].startsWith("--")) {
      args[key] = argv[i + 1];
      i += 1;
    } else {
      args[key] = true;
    }
  }
  return args;
}

function parseJsonArray(raw, flag) {
  try {
    const value = JSON.parse(raw);
    if (!Array.isArray(value) || value.some((item) => typeof item !== "string" || item.length === 0)) throw new Error("bad entries");
    return value;
  } catch {
    throw new Error(`${flag} must be a JSON array of non-empty strings`);
  }
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  if (!args.file_hints_json || !args.exclusions_json || !args.changed_paths_file) {
    throw new Error("requires --file-hints-json, --exclusions-json, and --changed-paths-file");
  }
  const node = {
    file_hints: parseJsonArray(args.file_hints_json, "--file-hints-json"),
    exclusions: parseJsonArray(args.exclusions_json, "--exclusions-json")
  };
  const changedPaths = fs.readFileSync(args.changed_paths_file, "utf8").split("\n").map((line) => line.trim()).filter(Boolean);
  const result = verifyScopeContainment(changedPaths, node);
  process.stdout.write(`${JSON.stringify({ ok: result.ok, schema_version: 1, kind: "orchestrated-scope-verification", violations: result.violations, changed_paths: changedPaths })}\n`);
  if (!result.ok) process.exit(1);
}

try {
  main();
} catch (error) {
  process.stderr.write(`${error.stack || error.message}\n`);
  process.exit(2);
}
