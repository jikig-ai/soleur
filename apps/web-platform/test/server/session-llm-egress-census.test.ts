import { readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import ts from "typescript";
import { describe, expect, it } from "vitest";

import { stripComments } from "../helpers/strip-comments";

const APP = path.join(__dirname, "../..");
const SCAN_ROOTS = ["server", "app", "lib"].map((d) => path.join(APP, d));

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

// Pin each importer, including type-only dependencies. The WebSocket
// production-boundary suite exercises the Codex qualification gate.
const ENGINE_CWD_ALLOWLIST = new Set([
  "server/codex-app-server-launcher.ts",
  "server/codex-app-server-lifecycle-source.ts",
  "server/codex-app-server-protocol.ts",
  "server/codex-app-server-session.ts",
  "server/codex-web-runtime.ts",
  "server/codex-web-transport.ts",
  "server/opencode-code-adapter.ts",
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
  "codex-conversation-dispatch": [
    "server/codex-conversation-runtime.ts", // type-only options
    "server/ws-handler.ts",
  ],
  "codex-conversation-runtime": ["server/ws-handler.ts"],
  "codex-routine-dispatch": [],
  "codex-web-runtime": [
    "server/codex-conversation-dispatch.ts",
    "server/codex-routine-dispatch.ts",
  ],
  "codex-web-transport": ["server/codex-web-runtime.ts"],
  "opencode-conversation-dispatch": [
    "app/api/dashboard/settings/agent-engine/route.ts",
    "server/opencode-routine-dispatch.ts",
  ],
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
  const anchorFiles = new Set([
    ...Object.keys(GATED_ANCHORS),
    ...Object.keys(NON_REPO_LLM_ANCHORS),
  ]);
  for (const root of SCAN_ROOTS) {
    for (const file of walk(root)) {
      const rel = relative(file);
      const raw = readFileSync(file, "utf8");
      // AST passes ignore comments natively; only anchor-regex files need comment stripping.
      sources.set(rel, anchorFiles.has(rel) ? stripComments(raw, rel) : raw);
    }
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

const parsedByFileAndCode = new Map<string, { code: string; sf: ts.SourceFile }>();

function parseOne(file: string, code: string): ts.SourceFile {
  const prev = parsedByFileAndCode.get(file);
  if (prev && prev.code === code) return prev.sf;
  const sf = ts.createSourceFile(
    file,
    code,
    ts.ScriptTarget.Latest,
    true,
    file.endsWith("x") ? ts.ScriptKind.TSX : ts.ScriptKind.TS,
  );
  parsedByFileAndCode.set(file, { code, sf });
  return sf;
}

const EGRESS_CANDIDATE_RE = /\b(?:query|sdkQuery|messages|cwd)\b|codex|opencode/;

function sourceFiles(
  sources: ReadonlyMap<string, string>,
): ReadonlyMap<string, ts.SourceFile> {
  const parsed = new Map<string, ts.SourceFile>();
  for (const [file, code] of sources) {
    if (!EGRESS_CANDIDATE_RE.test(code)) continue;
    parsed.set(file, parseOne(file, code));
  }
  return parsed;
}

function egressHits(sources: ReadonlyMap<string, string>): Hit[] {
  const hits: Hit[] = [];
  for (const [file, source] of sourceFiles(sources)) {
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
        (ts.isPropertyAssignment(node) || ts.isShorthandPropertyAssignment(node)) &&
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

const engineImporterCache = new WeakMap<
  ReadonlyMap<string, string>,
  ReadonlyMap<string, string[]>
>();

function allEngineImporters(
  sources: ReadonlyMap<string, string>,
): ReadonlyMap<string, string[]> {
  const cached = engineImporterCache.get(sources);
  if (cached) return cached;
  const importers = new Map<string, string[]>(
    Object.keys(ENGINE_DEPENDENCY_IMPORTERS).map((basename) => [basename, []]),
  );
  for (const [file, source] of sourceFiles(sources)) {
    const fileDir = path.posix.dirname(file);
    const record = (specifier: string): void => {
      const normalized = specifier.startsWith(".")
        ? path.posix.normalize(path.posix.join(fileDir, specifier)).replace(/\.(?:ts|tsx|js|mjs)$/, "")
        : specifier.replace(/^@\//, "").replace(/\.(?:ts|tsx|js|mjs)$/, "");
      for (const basename of importers.keys()) {
        if (file === `server/${basename}.ts`) continue;
        if (normalized === `server/${basename}`) {
          importers.get(basename)!.push(file);
        }
      }
    };
    const visit = (node: ts.Node): void => {
      if (
        ts.isImportDeclaration(node) &&
        ts.isStringLiteral(node.moduleSpecifier)
      ) {
        record(node.moduleSpecifier.text);
      }
      if (
        ts.isCallExpression(node) &&
        node.expression.kind === ts.SyntaxKind.ImportKeyword &&
        node.arguments.length > 0 &&
        ts.isStringLiteral(node.arguments[0])
      ) {
        record(node.arguments[0].text);
      }
      ts.forEachChild(node, visit);
    };
    visit(source);
  }
  const sorted = new Map<string, string[]>(
    [...importers].map(([basename, files]) => [
      basename,
      [...new Set(files)].sort(),
    ]),
  );
  engineImporterCache.set(sources, sorted);
  return sorted;
}

function engineImporters(
  sources: ReadonlyMap<string, string>,
  basename: string,
): string[] {
  return allEngineImporters(sources).get(basename) ?? [];
}

const sources = readSources();
const hits = egressHits(sources);
const engineImportCensus = allEngineImporters(sources);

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

  it("keeps engine dispatch entry points from gaining a caller silently", () => {
    for (const [basename, expected] of Object.entries(ENGINE_DEPENDENCY_IMPORTERS)) {
      expect(engineImportCensus.get(basename), basename).toEqual(expected);
    }
  });

  it("mutation controls: an ungated query and a new engine importer both fail classification", () => {
    const planted = new Map(sources);
    planted.set("server/zz-ungated.ts", "const q = query({});");
    planted.set(
      "server/zz-engine-caller.ts",
      'import { run } from "./codex-conversation-dispatch"; void run;',
    );
    expect(unaccountedHits(egressHits(planted))).toContainEqual({
      file: "server/zz-ungated.ts",
      kind: "llm",
    });
    expect(engineImporters(planted, "codex-conversation-dispatch")).toContain(
      "server/zz-engine-caller.ts",
    );
  });
});
