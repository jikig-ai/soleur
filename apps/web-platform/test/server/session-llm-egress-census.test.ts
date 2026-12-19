import { readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import ts from "typescript";
import { describe, expect, it } from "vitest";

import { stripComments } from "../helpers/strip-comments";

const APP = path.join(__dirname, "../..");
const SERVER = path.join(APP, "server");

const GATED_ANCHORS: Record<string, RegExp> = {
  "server/agent-runner.ts": /await assertActiveWorkspaceBound\(/,
  "server/cc-dispatcher.ts": /await assertActiveWorkspaceBound\(/,
  "server/inngest/functions/agent-on-spawn-requested.ts":
    /await assertWorkspaceBound\(/,
};

// Non-repo model calls are explicit exceptions, not silent omissions. Email
// triage summarizes operator mail, not a connected workspace. PDF routing is
// the plan-named no-cwd/no-tools turn reached after agent-runner's gate.
const NON_REPO_LLM_ANCHORS: Record<string, RegExp> = {
  "server/email-triage/summarize.ts": /export async function summarizeEmail\(/,
  "server/pdf-chapter-router.ts": /tools:\s*\[\]/,
};
const NON_REPO_LLM_ALLOWLIST = new Set(Object.keys(NON_REPO_LLM_ANCHORS));

// These launcher files are inside the currently unwired engine graph. The
// dependency census below fails before any new production importer can bypass
// the dispatch entry points and their future binding gate.
const ENGINE_CWD_ALLOWLIST = new Set([
  "server/codex-app-server-launcher.ts",
  "server/codex-app-server-lifecycle-source.ts",
  "server/codex-app-server-protocol.ts",
  "server/codex-app-server-session.ts",
  "server/codex-web-runtime.ts",
  "server/codex-web-transport.ts",
  "server/opencode-launcher.ts",
  "server/opencode-web-runtime.ts",
]);

const ENGINE_DEPENDENCY_IMPORTERS: Record<string, string[]> = {
  "codex-app-server-launcher": [],
  "codex-app-server-lifecycle-source": ["server/codex-web-transport.ts"],
  "codex-app-server-protocol": [
    "server/codex-app-server-handshake.ts",
    "server/codex-app-server-rpc-client.ts",
    "server/codex-app-server-session.ts",
  ],
  "codex-app-server-session": ["server/codex-app-server-lifecycle-source.ts"],
  "codex-conversation-dispatch": [],
  "codex-routine-dispatch": [],
  "codex-web-runtime": [
    "server/codex-conversation-dispatch.ts",
    "server/codex-routine-dispatch.ts",
  ],
  "codex-web-transport": ["server/codex-web-runtime.ts"],
  "opencode-conversation-dispatch": ["server/opencode-routine-dispatch.ts"],
  "opencode-launcher": [
    "server/opencode-code-adapter.ts",
    "server/opencode-conversation-dispatch.ts",
    "server/opencode-sandbox.ts",
    "server/opencode-web-runtime.ts",
  ],
  "opencode-routine-dispatch": [],
  "opencode-web-runtime": [
    "server/opencode-conversation-dispatch.ts",
    "server/opencode-routine-dispatch.ts",
  ],
};

type Hit = { file: string; kind: "llm" | "engine-cwd" };

function walk(dir: string): string[] {
  const out: string[] = [];
  let entries: import("node:fs").Dirent[];
  try {
    entries = readdirSync(dir, { withFileTypes: true });
  } catch {
    return out;
  }
  for (const entry of entries) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      if (entry.name !== "node_modules" && entry.name !== ".next") {
        out.push(...walk(full));
      }
    } else if (
      /\.(ts|tsx|mts|js|mjs|cjs)$/.test(entry.name) &&
      !/\.(test|spec)\.(ts|tsx|mts|js|mjs|cjs)$/.test(entry.name) &&
      !entry.name.endsWith(".d.ts")
    ) {
      out.push(full);
    }
  }
  return out;
}

function relative(file: string): string {
  return path.relative(APP, file).split(path.sep).join("/");
}

function readSources(): Map<string, string> {
  const sources = new Map<string, string>();
  for (const file of walk(SERVER)) {
    const rel = relative(file);
    sources.set(rel, stripComments(readFileSync(file, "utf8"), rel));
  }
  return sources;
}

function callName(expr: ts.Expression): string | null {
  if (ts.isIdentifier(expr)) return expr.text;
  if (ts.isPropertyAccessExpression(expr)) return expr.name.text;
  return null;
}

function propertyName(name: ts.PropertyName): string | null {
  return ts.isIdentifier(name) || ts.isStringLiteral(name) || ts.isNoSubstitutionTemplateLiteral(name)
    ? name.text
    : null;
}

function egressHits(sources: ReadonlyMap<string, string>): Hit[] {
  const hits: Hit[] = [];
  for (const [file, code] of sources) {
    const source = ts.createSourceFile(
      file,
      code,
      ts.ScriptTarget.Latest,
      true,
      file.endsWith("x") ? ts.ScriptKind.TSX : ts.ScriptKind.TS,
    );
    let llm = false;
    let engineCwd = false;
    const visit = (node: ts.Node): void => {
      if (ts.isCallExpression(node)) {
        const name = callName(node.expression);
        if (name === "query" || name === "sdkQuery") llm = true;
        if (
          ts.isPropertyAccessExpression(node.expression) &&
          (node.expression.name.text === "create" || node.expression.name.text === "stream") &&
          ts.isPropertyAccessExpression(node.expression.expression) &&
          node.expression.expression.name.text === "messages"
        ) {
          llm = true;
        }
      }
      if (
        ts.isPropertyAssignment(node) &&
        propertyName(node.name) === "cwd" &&
        /(?:codex|opencode)/i.test(file)
      ) {
        engineCwd = true;
      }
      ts.forEachChild(node, visit);
    };
    visit(source);
    if (llm) hits.push({ file, kind: "llm" });
    if (engineCwd) hits.push({ file, kind: "engine-cwd" });
  }
  return hits;
}

function unaccountedHits(hits: readonly Hit[]): Hit[] {
  return hits.filter((hit) => {
    if (hit.kind === "llm") {
      return !GATED_ANCHORS[hit.file] && !NON_REPO_LLM_ALLOWLIST.has(hit.file);
    }
    return !ENGINE_CWD_ALLOWLIST.has(hit.file);
  });
}

function engineImporters(
  sources: ReadonlyMap<string, string>,
  basename: string,
): string[] {
  const importers: string[] = [];
  for (const [file, code] of sources) {
    if (file.endsWith(`/${basename}.ts`)) continue;
    const source = ts.createSourceFile(file, code, ts.ScriptTarget.Latest, true);
    const matches = (specifier: string): boolean =>
      specifier === `./${basename}` || specifier === `@/server/${basename}`;
    const visit = (node: ts.Node): void => {
      if (
        ts.isImportDeclaration(node) &&
        ts.isStringLiteral(node.moduleSpecifier) &&
        matches(node.moduleSpecifier.text)
      ) {
        importers.push(file);
      }
      if (
        ts.isCallExpression(node) &&
        node.expression.kind === ts.SyntaxKind.ImportKeyword &&
        node.arguments.length > 0 &&
        ts.isStringLiteral(node.arguments[0]) &&
        matches(node.arguments[0].text)
      ) {
        importers.push(file);
      }
      ts.forEachChild(node, visit);
    };
    visit(source);
  }
  return [...new Set(importers)].sort();
}

const sources = readSources();
const hits = egressHits(sources);

describe("D2 LLM-egress census", () => {
  it("scans a non-vacuous population and all required call forms", () => {
    expect(sources.size).toBeGreaterThan(100);
    expect(hits).toContainEqual({ file: "server/agent-runner.ts", kind: "llm" });
    expect(hits).toContainEqual({
      file: "server/inngest/functions/agent-on-spawn-requested.ts",
      kind: "llm",
    });
    expect(hits.some((hit) => hit.kind === "engine-cwd")).toBe(true);
  });

  it("accounts for every LLM call and codex/opencode cwd site", () => {
    expect(unaccountedHits(hits)).toEqual([]);
  });

  it("keeps each gated file's async binding anchor in executable source", () => {
    for (const [file, anchor] of Object.entries(GATED_ANCHORS)) {
      expect(sources.get(file), file).toMatch(anchor);
    }
  });

  it("keeps the explicit non-repo exceptions within their proven boundaries", () => {
    for (const [file, anchor] of Object.entries(NON_REPO_LLM_ANCHORS)) {
      expect(sources.get(file), file).toMatch(anchor);
    }
    expect(sources.get("server/pdf-chapter-router.ts")).not.toMatch(/\bcwd\s*:/);
  });

  it("keeps currently unwired engine dispatch entry points from gaining a caller silently", () => {
    for (const [basename, expected] of Object.entries(ENGINE_DEPENDENCY_IMPORTERS)) {
      expect(engineImporters(sources, basename), basename).toEqual(expected);
    }
  });

  it("mutation controls: an ungated query and a new engine importer both fail classification", () => {
    const planted = new Map(sources);
    planted.set("server/zz-ungated.ts", "const q = query({});");
    expect(unaccountedHits(egressHits(planted))).toContainEqual({
      file: "server/zz-ungated.ts",
      kind: "llm",
    });

    planted.set(
      "server/zz-engine-caller.ts",
      'import { run } from "./codex-conversation-dispatch"; void run;',
    );
    expect(engineImporters(planted, "codex-conversation-dispatch")).toContain(
      "server/zz-engine-caller.ts",
    );
  });
});
