import { describe, expect, it } from "vitest";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import path from "node:path";
import ts from "typescript";

// Guard 1 (AC-A16 / AC7, #11534, task 8.1 of #11637): no non-test source casts a value to the approval RPC client. The
// chokepoint is the walk, not a list of today's call sites: every tracked or untracked-not-ignored (`git ls-files --cached
// --others --exclude-standard`; CI's clean checkout has only tracked files) non-test .ts/.tsx file under apps/web-platform/
// is a candidate. Every file that can violate is parsed (see `findings`: the pre-filter follows aliases, so a file that casts
// to an alias without ever naming the type is parsed too), and the walk fails, naming the file, on:
//   - a cast (`as T` or `<T>x`) whose target type names ApprovalRpcClient or an alias of it, anywhere in the type
//     (`as ApprovalRpcClient`, `as unknown as ApprovalRpcClient`, `as svc.ApprovalRpcClient`, `as import("…").ApprovalRpcClient`);
//   - an alias of it: an import or export rename (`import { ApprovalRpcClient as X }`, `export type { ApprovalRpcClient as X }`),
//     a type alias (`type X = ApprovalRpcClient`, also through parentheses, unions and intersections) or a heritage clause
//     (`interface X extends ApprovalRpcClient`, `class X implements ApprovalRpcClient`). Aliases are collected across the
//     whole walk and chain (an alias of an alias is one), so a cast to an alias imported from another file is caught too;
//   - any cast inside an argument of `toApprovalRpcClient(...)` (or of an alias of it: import or export rename, `const n =
//     toApprovalRpcClient`), e.g. `toApprovalRpcClient(x as any)`;
//   - any cast at all in server/approval/rpc-client.ts.
// A type annotation (`client: ApprovalRpcClient`) is not a narrowing. Comments are trivia to the parser, so a cast written in
// a comment is no cast. Known limits (syntax only, no type checker): a cast to a type that names it without being an alias
// of it (`as Deps` where `interface Deps { client: ApprovalRpcClient }`) or that computes it (`as Parameters<typeof f>[0]`)
// is not caught, and a bare Supabase client passed straight to a service function still type-checks because the type is
// structural (follow-up issue: see ADR-309 addendum 2026-12-09).

const APP = path.resolve(__dirname, "../..");
const NAME = "ApprovalRpcClient";
const ADAPTER = "server/approval/rpc-client.ts";
const ADAPTER_FN = "toApprovalRpcClient";
// Measured 1119 walked files on 2026-12-09; the floor leaves ~5% headroom for deletions.
const FLOOR = 1060;
const CALL_SITES = [
  "app/api/approvals/[id]/decide/route.ts",
  "server/approval/gate.ts",
  "server/inngest/functions/cron-approval-expiry.ts",
  "server/ws-handler.ts",
];

function sourceFiles(): string[] {
  const out = execFileSync("git", ["ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", "*.ts", "*.tsx"], { cwd: APP, encoding: "utf8" });
  return out
    .split("\0")
    .filter((f) => f.length > 0)
    .filter((f) => !f.startsWith("test/") && !f.startsWith("e2e/") && !/\.test\.tsx?$/.test(f) && !f.endsWith(".d.ts"));
}

const isCast = (n: ts.Node): n is ts.AsExpression | ts.TypeAssertion => ts.isAsExpression(n) || ts.isTypeAssertionExpression(n);

/** The rightmost name of `X`, `a.X`, `import("…").X` or an `extends`/`implements` expression. */
function rightName(n: ts.Node | undefined): string | undefined {
  if (n === undefined) return undefined;
  if (ts.isIdentifier(n)) return n.text;
  if (ts.isQualifiedName(n)) return n.right.text;
  if (ts.isPropertyAccessExpression(n)) return n.name.text;
  if (ts.isImportTypeNode(n)) return rightName(n.qualifier);
  return undefined;
}

/** The names a type alias is an alias OF: its top-level references, through parentheses, unions and intersections. */
function aliasRefs(t: ts.TypeNode): string[] {
  if (ts.isParenthesizedTypeNode(t)) return aliasRefs(t.type);
  if (ts.isUnionTypeNode(t) || ts.isIntersectionTypeNode(t)) return t.types.flatMap(aliasRefs);
  const name = ts.isTypeReferenceNode(t) ? rightName(t.typeName) : ts.isImportTypeNode(t) ? rightName(t) : undefined;
  return name === undefined ? [] : [name];
}

/** A declaration that may give an existing name a new one: `name` becomes an alias when one of `refs` already is. */
interface Decl {
  file: string;
  name: string;
  refs: string[];
  kind: "import rename" | "export rename" | "type alias" | "heritage" | "variable";
}

function parse(file: string, src: string, decls: Decl[]): ts.SourceFile {
  const sf = ts.createSourceFile(file, src, ts.ScriptTarget.Latest, true, file.endsWith(".tsx") ? ts.ScriptKind.TSX : ts.ScriptKind.TS);
  const visit = (n: ts.Node): void => {
    if ((ts.isImportSpecifier(n) || ts.isExportSpecifier(n)) && n.propertyName !== undefined && n.propertyName.text !== n.name.text) {
      decls.push({ file, name: n.name.text, refs: [n.propertyName.text], kind: ts.isImportSpecifier(n) ? "import rename" : "export rename" });
    } else if (ts.isTypeAliasDeclaration(n)) {
      decls.push({ file, name: n.name.text, refs: aliasRefs(n.type), kind: "type alias" });
    } else if ((ts.isInterfaceDeclaration(n) || ts.isClassDeclaration(n)) && n.name !== undefined && n.heritageClauses !== undefined) {
      const refs = n.heritageClauses.flatMap((h) => h.types.map((e) => rightName(e.expression))).filter((r): r is string => r !== undefined);
      decls.push({ file, name: n.name.text, refs, kind: "heritage" });
    } else if (ts.isVariableDeclaration(n) && ts.isIdentifier(n.name) && n.initializer !== undefined) {
      const ref = rightName(n.initializer);
      if (ref !== undefined) decls.push({ file, name: n.name.text, refs: [ref], kind: "variable" });
    }
    ts.forEachChild(n, visit);
  };
  visit(sf);
  return sf;
}

/** `seed` and every name that aliases it through `kinds`, to a fixpoint (an alias of an alias is one), with the aliasing decls. */
function closure(seed: string, decls: readonly Decl[], kinds: ReadonlyArray<Decl["kind"]>): { names: Set<string>; aliases: Set<Decl> } {
  const names = new Set([seed]);
  const aliases = new Set<Decl>();
  for (let grew = true; grew; ) {
    grew = false;
    for (const d of decls) {
      if (aliases.has(d) || !kinds.includes(d.kind) || !d.refs.some((r) => names.has(r))) continue;
      aliases.add(d);
      names.add(d.name);
      grew = true;
    }
  }
  return { names, aliases };
}

function namesAny(type: ts.Node, names: ReadonlySet<string>): boolean {
  let hit = false;
  const visit = (n: ts.Node): void => {
    if (hit) return;
    if (ts.isIdentifier(n) && names.has(n.text)) hit = true;
    else ts.forEachChild(n, visit);
  };
  visit(type);
  return hit;
}

/**
 * Every violation in `files`, as `file: reason`, in input order. Parsing all ~1100 files costs ~5-9 s, so only files that
 * can violate are parsed: every rule needs an identifier that is ApprovalRpcClient, toApprovalRpcClient (which contains it)
 * or an alias of either, and an identifier's text is a substring of its file. So a file is parsed when its text contains
 * ApprovalRpcClient or the name of an alias found so far, and the search repeats until no new alias appears (an alias
 * declared in a parsed file pulls in the files that use it). The adapter is always parsed, for the any-cast rule.
 */
function findings(files: ReadonlyArray<readonly [string, string]>): string[] {
  const decls: Decl[] = [];
  const parsed = new Map<number, ts.SourceFile>();
  let types = closure(NAME, decls, ["import rename", "export rename", "type alias", "heritage"]);
  let adapters = closure(ADAPTER_FN, decls, ["import rename", "export rename", "variable"]);
  for (let needles = [NAME]; needles.length > 0; ) {
    files.forEach(([file, src], i) => {
      if (!parsed.has(i) && (file === ADAPTER || needles.some((n) => src.includes(n)))) parsed.set(i, parse(file, src, decls));
    });
    const seen = new Set([...types.names, ...adapters.names]);
    types = closure(NAME, decls, ["import rename", "export rename", "type alias", "heritage"]);
    adapters = closure(ADAPTER_FN, decls, ["import rename", "export rename", "variable"]);
    needles = [...types.names, ...adapters.names].filter((n) => !seen.has(n));
  }
  const out: string[] = [];
  for (const [i, sf] of [...parsed].sort(([a], [b]) => a - b)) {
    const file = files[i][0];
    for (const d of types.aliases) if (d.file === file) out.push(`${file}: ${d.kind} ${d.name} aliases ${NAME}`);
    const visit = (n: ts.Node): void => {
      if (isCast(n) && namesAny(n.type, types.names)) out.push(`${file}: cast to ${n.type.getText(sf)}`);
      else if (isCast(n) && file === ADAPTER) out.push(`${file}: the adapter casts (${n.type.getText(sf)})`);
      if (ts.isCallExpression(n) && adapters.names.has(rightName(n.expression) ?? "")) {
        const inner = (m: ts.Node): void => {
          if (isCast(m)) out.push(`${file}: cast inside a ${ADAPTER_FN} argument (${m.type.getText(sf)})`);
          ts.forEachChild(m, inner);
        };
        n.arguments.forEach(inner);
      }
      ts.forEachChild(n, visit);
    };
    visit(sf);
  }
  return out;
}

/** The files that violate, once each, in input order. */
const violations = (files: ReadonlyArray<readonly [string, string]>): string[] => [...new Set(findings(files).map((f) => f.slice(0, f.indexOf(": "))))];

describe("Guard 1: no cast to the approval RPC client in non-test source", () => {
  it("no non-test source under apps/web-platform casts to ApprovalRpcClient or aliases it, and the adapter casts nothing", () => {
    const files = sourceFiles();
    expect(files.length, "the walk found too few files: wrong root or a broken ls-files").toBeGreaterThanOrEqual(FLOOR);
    expect(files).toContain(ADAPTER);
    for (const f of CALL_SITES) expect(files, `call site ${f} is outside the walk`).toContain(f);
    const loaded = files.map((f) => [f, readFileSync(path.join(APP, f), "utf8")] as const);
    expect(findings(loaded)).toEqual([]);
  });

  it("the matcher reports every violating file (two forms, a second member after a compliant one) and passes other casts", () => {
    expect(
      violations([
        ["server/ok.ts", "const c = supabase as unknown as RequesterQueryClient; const d: ApprovalRpcClient = toApprovalRpcClient(c);"],
        ["app/x/route.ts", "// as ApprovalRpcClient in a comment is fine\nconst c = x as ApprovalRpcClient;"],
        ["server/y.ts", "const c = createServiceClient() as unknown as ApprovalRpcClient;"],
        [ADAPTER, "export const f = (c: unknown) => c as never;"],
      ]),
    ).toEqual(["app/x/route.ts", "server/y.ts", ADAPTER]);
  });

  it("reds on the <ApprovalRpcClient>x assertion form and on qualified or import() targets", () => {
    expect(
      violations([
        ["server/ta.ts", "const c = <ApprovalRpcClient>createServiceClient();"],
        ["server/ns.ts", 'import * as svc from "./service";\nconst c = x as unknown as svc.ApprovalRpcClient;'],
        ["server/it.ts", 'const c = x as unknown as import("./service").ApprovalRpcClient;'],
        ["server/fine.ts", "const c = <Other>createServiceClient(); function f(c: ApprovalRpcClient) { return c; }"],
      ]),
    ).toEqual(["server/ta.ts", "server/ns.ts", "server/it.ts"]);
  });

  it("reds on an import or export rename of ApprovalRpcClient, and on a cast to the renamed name in a file that never names the type", () => {
    const f = findings([
      ["server/ia.ts", 'import type { ApprovalRpcClient as Rpc } from "./service";\nconst c = x as unknown as Rpc;'],
      ["server/iv.ts", 'import { ApprovalRpcClient as Plain } from "./service";'],
      ["server/re.ts", 'export type { ApprovalRpcClient as Narrow } from "./service";'],
      ["server/consumer.ts", 'import type { Narrow } from "./re";\nconst c = x as unknown as Narrow;'],
      ["server/fine.ts", 'import type { ApprovalRpcClient } from "./service";\nimport { Other as O } from "./o";\nconst c = x as O;'],
    ]);
    expect(f).toEqual([
      "server/ia.ts: import rename Rpc aliases ApprovalRpcClient",
      "server/ia.ts: cast to Rpc",
      "server/iv.ts: import rename Plain aliases ApprovalRpcClient",
      "server/re.ts: export rename Narrow aliases ApprovalRpcClient",
      "server/consumer.ts: cast to Narrow",
    ]);
  });

  it("reds on a type alias or heritage clause of ApprovalRpcClient (chained, across files) and on casts to it", () => {
    expect(
      violations([
        ["server/t1.ts", "export type R = ApprovalRpcClient;"],
        ["server/t2.ts", 'import type { R } from "./t1";\ntype R2 = (R) | null;\nconst c = x as R2;'],
        ["server/t3.ts", "interface I extends ApprovalRpcClient {}\nconst c = x as unknown as I;"],
        ["server/t4.ts", "class K implements ApprovalRpcClient { rpc() { return p; } }"],
        ["server/fine.ts", "interface Deps { client: () => ApprovalRpcClient }\ntype Alias = Other;\nconst c = x as Alias;"],
      ]),
    ).toEqual(["server/t1.ts", "server/t2.ts", "server/t3.ts", "server/t4.ts"]);
  });

  it("reds on any cast inside a toApprovalRpcClient argument, also through a renamed import, and passes a cast outside it", () => {
    expect(
      violations([
        ["server/d1.ts", "const c = toApprovalRpcClient(x as any);"],
        ["server/d2.ts", "const c = toApprovalRpcClient({ rpc: (f: string) => (<any>y).rpc(f) });"],
        ["server/d3.ts", 'import { toApprovalRpcClient as narrow } from "./approval/rpc-client";\nconst c = narrow(x as never);'],
        ["server/d4.ts", "const n = toApprovalRpcClient;\nconst c = n(<never>x);"],
        ["server/d5.ts", 'export { toApprovalRpcClient as narrowIt } from "./approval/rpc-client";'],
        ["server/d6.ts", 'import { narrowIt } from "./d5";\nconst c = narrowIt({ rpc: x.rpc as never });'],
        ["server/fine.ts", "const s = x as unknown as SupabaseClient;\nconst c = toApprovalRpcClient(s);"],
      ]),
    ).toEqual(["server/d1.ts", "server/d2.ts", "server/d3.ts", "server/d4.ts", "server/d6.ts"]);
  });
});
