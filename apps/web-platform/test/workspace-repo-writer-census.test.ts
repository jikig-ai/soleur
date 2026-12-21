import { describe, expect, it } from "vitest";
import { readdirSync, readFileSync, statSync } from "node:fs";
import path from "node:path";
import ts from "typescript";
import {
  callSites,
  parseSource,
  stripComments,
} from "./approval/source-scan";

// Phase 4b item 10: every runtime writer of workspaces.github_installation_id
// must cross the canonical binding boundary. This is an AST call census, not a
// token grep: comments, type declarations, unrelated context objects and
// opts.match filters cannot become writers. Direct UPDATE patches that cannot
// be read statically fail closed for classification.

const APP = path.join(__dirname, "..");
const ROOTS = ["app", "server", "lib", "components", "hooks", "scripts", "infra"];
const ROOT_FILES = ["middleware.ts", "instrumentation.ts"];
const BOUNDARY = "server/workspace-repo-mirror.ts";
const CANONICAL_WRITERS = ["writeRepoColsToWorkspace"] as const;
const EXPECTED_WRITER_FILES = [
  "app/api/repo/detect-installation/route.ts",
  "app/api/repo/disconnect/route.ts",
  "app/api/repo/install/route.ts",
  "app/api/repo/setup/route.ts",
  "server/inngest/functions/cron-workspace-sync-health.ts",
].sort();

function walk(dir: string, out: string[]): void {
  let entries: string[];
  try {
    entries = readdirSync(dir);
  } catch {
    return;
  }
  for (const entry of entries) {
    if (entry === "node_modules" || entry.startsWith(".")) continue;
    const file = path.join(dir, entry);
    const stat = statSync(file);
    if (stat.isDirectory()) walk(file, out);
    else if (
      /\.(ts|tsx|js|jsx|mjs|cjs)$/.test(entry) &&
      !/\.(test|spec)\.(ts|tsx|js|jsx|mjs|cjs)$/.test(entry) &&
      !entry.endsWith(".d.ts")
    ) {
      out.push(file);
    }
  }
}

const files: string[] = [];
for (const root of ROOTS) walk(path.join(APP, root), files);
for (const file of ROOT_FILES) {
  try {
    if (statSync(path.join(APP, file)).isFile()) files.push(path.join(APP, file));
  } catch {
    // Absent root file: nothing to scan.
  }
}
const WRITER_CANDIDATE_RE = /\bwriteRepoColsToWorkspace\b|["'`]workspaces["'`]/;
const sources = new Map(
  files.map((file) => {
    const relative = path.relative(APP, file).split(path.sep).join("/");
    const raw = readFileSync(file, "utf8");
    return [
      relative,
      WRITER_CANDIDATE_RE.test(raw) ? stripComments(raw, relative) : "",
    ] as const;
  }),
);

function canonicalCredentialWrites(src: string, file: string): string[] {
  if (!src.includes("writeRepoColsToWorkspace")) return [];
  const writes: string[] = [];
  for (const writer of CANONICAL_WRITERS) {
    for (const call of callSites(src, file, writer)) {
      const patch = call.args[2];
      if (
        patch &&
        Object.prototype.hasOwnProperty.call(patch.props, "github_installation_id")
      ) {
        writes.push(`${file} ${writer}`);
      }
    }
  }
  return writes;
}

function unwrap(expr: ts.Expression): ts.Expression {
  let current = expr;
  while (
    ts.isParenthesizedExpression(current) ||
    ts.isAsExpression(current) ||
    ts.isNonNullExpression(current) ||
    ts.isTypeAssertionExpression(current) ||
    ts.isSatisfiesExpression(current)
  ) {
    current = current.expression;
  }
  return current;
}

const stringArg = (node: ts.Node | undefined): string | null =>
  node && (ts.isStringLiteral(node) || ts.isNoSubstitutionTemplateLiteral(node))
    ? node.text
    : null;

function fromWorkspaces(expr: ts.Expression): boolean {
  let current = unwrap(expr);
  for (;;) {
    if (ts.isCallExpression(current)) {
      const callee = current.expression;
      if (
        ts.isPropertyAccessExpression(callee) &&
        callee.name.text === "from" &&
        stringArg(current.arguments[0]) === "workspaces"
      ) {
        return true;
      }
      current = unwrap(callee);
    } else if (ts.isPropertyAccessExpression(current)) {
      current = unwrap(current.expression);
    } else if (ts.isElementAccessExpression(current)) {
      current = unwrap(current.expression);
    } else {
      return false;
    }
  }
}

const propertyName = (name: ts.PropertyName): string | null =>
  ts.isIdentifier(name) || ts.isStringLiteral(name) || ts.isNoSubstitutionTemplateLiteral(name)
    ? name.text
    : null;

type DirectUpdateHit = { file: string; kind: "credential" | "spread" | "computed" };

/** Every direct workspaces UPDATE/UPSERT/INSERT, classified by whether its patch can carry the credential. */
function directWorkspaceUpdates(src: string, file: string): DirectUpdateHit[] {
  if (!src || !src.includes("workspaces")) return [];
  const sf = parseSource(src, file);
  const hits: DirectUpdateHit[] = [];
  const visit = (node: ts.Node): void => {
    if (
      ts.isCallExpression(node) &&
      ts.isPropertyAccessExpression(node.expression) &&
      (node.expression.name.text === "update" ||
        node.expression.name.text === "upsert" ||
        node.expression.name.text === "insert") &&
      fromWorkspaces(node.expression.expression)
    ) {
      const patch = node.arguments[0];
      if (!patch) {
        hits.push({ file, kind: "computed" });
      } else {
        const unwrapped = unwrap(patch);
        if (!ts.isObjectLiteralExpression(unwrapped)) {
          hits.push({ file, kind: "computed" });
        } else {
          let credential = false;
          let spread = false;
          for (const property of unwrapped.properties) {
            if (ts.isSpreadAssignment(property)) spread = true;
            if (
              (ts.isPropertyAssignment(property) || ts.isShorthandPropertyAssignment(property)) &&
              propertyName(property.name) === "github_installation_id"
            ) {
              credential = true;
            }
          }
          if (credential) hits.push({ file, kind: "credential" });
          else if (spread) hits.push({ file, kind: "spread" });
        }
      }
    }
    ts.forEachChild(node, visit);
  };
  visit(sf);
  return hits;
}

describe("workspaces.github_installation_id writer census (Phase 4b item 10)", () => {
  it("scans the runtime source population (non-vacuity floor)", () => {
    expect(sources.size).toBeGreaterThan(200);
    for (const file of EXPECTED_WRITER_FILES) expect(sources.has(file), file).toBe(true);
  });

  it("the canonical credential-writer FILE set is exactly install, setup, disconnect, detect and cron health", () => {
    const writes = [...sources].flatMap(([file, src]) => canonicalCredentialWrites(src, file));
    expect([...new Set(writes.map((write) => write.split(" ")[0]))].sort()).toEqual(
      EXPECTED_WRITER_FILES,
    );
  });

  it("setup's combined repo_url + installation + cloning lock crosses writeRepoColsToWorkspace", () => {
    const file = "app/api/repo/setup/route.ts";
    const calls = callSites(sources.get(file) ?? "", file, "writeRepoColsToWorkspace").filter(
      (call) => call.args[3]?.props?.cloningFlip === "true",
    );
    expect(calls).toHaveLength(1);
    expect(calls[0].args[2]?.props).toMatchObject({
      repo_url: "repoUrl",
      github_installation_id: "installationId",
      repo_status: '"cloning"',
      repo_error: "null",
    });
    expect(calls[0].args[2]?.props.repo_last_synced_at).toBe("cloningAt");
  });

  it("no direct workspaces UPDATE carrying or potentially carrying github_installation_id bypasses the boundary", () => {
    const offenders = [...sources].flatMap(([file, src]) =>
      file === BOUNDARY
        ? []
        : directWorkspaceUpdates(src, file).map((hit) => `${hit.file} ${hit.kind}`),
    );
    expect(offenders).toEqual([]);
  });

  it("known-positive: call-form anchors reject comments, types, context objects and match-only ids", () => {
    const file = "server/planted.ts";
    const planted = stripComments(
      `
        // writeRepoColsToWorkspace(s, w, { github_installation_id: 999 });
        /* service.from("workspaces").update({ github_installation_id: 999 }); */
        type Row = { github_installation_id: number };
        const context = { github_installation_id: 888 };
        writeRepoColsToWorkspace(s, w, { repo_status: "ready" }, { match: { github_installation_id: 77 } });
        writeRepoColsToWorkspace(s, w, { github_installation_id: null });
      `,
      file,
    );
    expect(canonicalCredentialWrites(planted, file)).toEqual([
      `${file} writeRepoColsToWorkspace`,
    ]);
    expect(directWorkspaceUpdates(planted, file)).toEqual([]);

    const direct = stripComments(
      `service.from("workspaces").update({ repo_url: url, github_installation_id: id }).eq("id", w);`,
      file,
    );
    expect(directWorkspaceUpdates(direct, file)).toEqual([{ file, kind: "credential" }]);
    const computed = stripComments(
      `service.from("workspaces").update(patch).eq("id", w);`,
      file,
    );
    expect(directWorkspaceUpdates(computed, file)).toEqual([{ file, kind: "computed" }]);
  });
});
