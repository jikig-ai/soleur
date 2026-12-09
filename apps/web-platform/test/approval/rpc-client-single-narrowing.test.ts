import { describe, expect, it } from "vitest";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import path from "node:path";
import ts from "typescript";

// Guard 1 (AC-A16 / AC7, #11534, task 8.1 of #11637): no non-test source casts a value to the approval RPC client in any of
// the enumerated syntactic forms below. It is a syntax check (no type checker), so it enforces those forms and nothing
// more. The chokepoint is the walk, not a list of today's call sites: every tracked or untracked-not-ignored (`git ls-files
// --cached --others --exclude-standard`; CI's clean checkout has only tracked files) non-test .ts/.tsx file under
// apps/web-platform/ is a candidate. Every file that can violate is parsed (see `findings`: the pre-filter follows aliases
// and searches the text with unicode escapes decoded), and the walk fails, naming the file, on:
//   - a cast (`as T` or `<T>x`) whose target type names ApprovalRpcClient or an alias of it, anywhere in the type
//     (`as ApprovalRpcClient`, `as unknown as ApprovalRpcClient`, `as svc.ApprovalRpcClient`, `as import("…").ApprovalRpcClient`),
//     also when a name is written with unicode escapes;
//   - an alias of it: an import or export rename (`import { ApprovalRpcClient as X }`, `export type { ApprovalRpcClient as X }`),
//     an import-equals (`import X = svc.ApprovalRpcClient`), a type alias (`type X = ApprovalRpcClient`, also through
//     parentheses, unions and intersections) or a heritage clause (`interface X extends ApprovalRpcClient`, `class X implements
//     ApprovalRpcClient`). Aliases are collected across the whole walk and chain (an alias of an alias is one), so a cast to an
//     alias imported from another file is caught too;
//   - any cast in a call of `toApprovalRpcClient` (its arguments or its callee), where the callee is the adapter or an alias of
//     it reached through: parentheses, casts, `!`, the right side of a comma (`(0, toApprovalRpcClient)(…)`), both sides of
//     `?:`/`||`/`??`/`&&`, `.call(…)`/`.apply(…)`/`.bind(…)`, member or string-literal element access
//     (`m.toApprovalRpcClient(…)`, `m["toApprovalRpcClient"](…)`). An alias of the adapter is an import or export rename, an
//     import-equals, a variable, parameter-default or class-field initializer (`const n = toApprovalRpcClient.bind(null)`), an
//     assignment (`n = toApprovalRpcClient`, `o.n = …`), a renamed destructuring (`const { toApprovalRpcClient: n } = m`) or an
//     object-literal key (`{ n: toApprovalRpcClient }`);
//   - a cast of the adapter itself or an alias of it (`const n = toApprovalRpcClient as any`), which widens its parameter;
//   - any cast at all in server/approval/rpc-client.ts.
// A type annotation (`client: ApprovalRpcClient`) is not a narrowing. Comments are trivia to the parser, so a cast written in
// a comment is no cast. Known limits (each is a form this syntax check does not see):
//   - a cast moved out before the call: `const y = x as any; toApprovalRpcClient(y)` (the cast names neither the type nor
//     sits in an adapter call);
//   - the adapter passed as a value to another function (`Reflect.apply(toApprovalRpcClient, …)`, `[x as any].map(toApprovalRpcClient)`);
//   - a generic wrapper of the type (`as Readonly<ApprovalRpcClient>` is caught, but `type X = Readonly<ApprovalRpcClient>` is
//     not an alias, so `as X` is not), and a type that names it without being an alias of it (`as Deps` where
//     `interface Deps { client: ApprovalRpcClient }`);
//   - a computed type: `as Parameters<typeof toApprovalRpcClient>[0]` (the name in a `typeof` query is not an alias of the type);
//   - the structural limit: a bare Supabase client passed straight to a service function type-checks without any cast,
//     because ApprovalRpcClient is structural (tracked in #13817; ADR-309 addendum 2026-12-09).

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
  kind: "import rename" | "import equals" | "export rename" | "type alias" | "heritage" | "variable";
}
const TYPE_KINDS: ReadonlyArray<Decl["kind"]> = ["import rename", "import equals", "export rename", "type alias", "heritage"];
const VALUE_KINDS: ReadonlyArray<Decl["kind"]> = ["import rename", "import equals", "export rename", "variable"];

/** The name of `a.n` or `a["n"]` (a string-literal key), else undefined. */
function accessName(n: ts.Node): string | undefined {
  if (ts.isPropertyAccessExpression(n)) return n.name.text;
  if (ts.isElementAccessExpression(n) && ts.isStringLiteralLike(n.argumentExpression)) return n.argumentExpression.text;
  return undefined;
}

/** A property or binding name written as an identifier or a string literal, else undefined. */
const keyName = (n: ts.Node | undefined): string | undefined =>
  n !== undefined && (ts.isIdentifier(n) || ts.isStringLiteralLike(n)) ? n.text : undefined;

/**
 * The names a value expression may evaluate to, for the adapter rule: through parentheses, casts, `!`, `satisfies`, the
 * right side of a comma, both branches of `?:`, `||`, `??` and `&&`; `X.call`, `X.apply`, `X.bind` and `X.bind(…)` are X;
 * any other `a.n` or `a["n"]` is n.
 */
function valueRefs(n: ts.Expression): string[] {
  if (ts.isParenthesizedExpression(n) || isCast(n) || ts.isNonNullExpression(n) || ts.isSatisfiesExpression(n)) return valueRefs(n.expression);
  if (ts.isConditionalExpression(n)) return [...valueRefs(n.whenTrue), ...valueRefs(n.whenFalse)];
  if (ts.isBinaryExpression(n)) {
    const op = n.operatorToken.kind;
    if (op === ts.SyntaxKind.CommaToken) return valueRefs(n.right);
    if (op === ts.SyntaxKind.BarBarToken || op === ts.SyntaxKind.QuestionQuestionToken || op === ts.SyntaxKind.AmpersandAmpersandToken) {
      return [...valueRefs(n.left), ...valueRefs(n.right)];
    }
    return [];
  }
  if (ts.isIdentifier(n)) return [n.text];
  if (ts.isCallExpression(n)) return accessName(n.expression) === "bind" ? valueRefs(n.expression) : [];
  const name = accessName(n);
  if (name === undefined) return [];
  return name === "call" || name === "apply" || name === "bind" ? valueRefs((n as ts.PropertyAccessExpression | ts.ElementAccessExpression).expression) : [name];
}

function parse(file: string, src: string, decls: Decl[]): ts.SourceFile {
  const sf = ts.createSourceFile(file, src, ts.ScriptTarget.Latest, true, file.endsWith(".tsx") ? ts.ScriptKind.TSX : ts.ScriptKind.TS);
  const value = (name: string | undefined, refs: string[]): void => {
    if (name !== undefined && refs.length > 0) decls.push({ file, name, refs, kind: "variable" });
  };
  const visit = (n: ts.Node): void => {
    if ((ts.isImportSpecifier(n) || ts.isExportSpecifier(n)) && n.propertyName !== undefined && n.propertyName.text !== n.name.text) {
      decls.push({ file, name: n.name.text, refs: [n.propertyName.text], kind: ts.isImportSpecifier(n) ? "import rename" : "export rename" });
    } else if (ts.isImportEqualsDeclaration(n)) {
      // `import Rpc = svc.ApprovalRpcClient;` (a `= require(…)` reference names no member, so it records nothing)
      const ref = rightName(n.moduleReference);
      if (ref !== undefined) decls.push({ file, name: n.name.text, refs: [ref], kind: "import equals" });
    } else if (ts.isTypeAliasDeclaration(n)) {
      decls.push({ file, name: n.name.text, refs: aliasRefs(n.type), kind: "type alias" });
    } else if ((ts.isInterfaceDeclaration(n) || ts.isClassDeclaration(n)) && n.name !== undefined && n.heritageClauses !== undefined) {
      const refs = n.heritageClauses.flatMap((h) => h.types.map((e) => rightName(e.expression))).filter((r): r is string => r !== undefined);
      decls.push({ file, name: n.name.text, refs, kind: "heritage" });
    } else if ((ts.isVariableDeclaration(n) || ts.isParameter(n) || ts.isPropertyDeclaration(n)) && n.initializer !== undefined) {
      // `const n = toApprovalRpcClient`, `= toApprovalRpcClient.bind(null)`, `(n = toApprovalRpcClient) =>`, `class { n = … }`
      value(keyName(n.name), valueRefs(n.initializer));
    } else if (ts.isBindingElement(n) && n.propertyName !== undefined && ts.isIdentifier(n.name)) {
      // `const { toApprovalRpcClient: n } = m`
      value(n.name.text, [keyName(n.propertyName)].filter((r): r is string => r !== undefined));
    } else if (ts.isBinaryExpression(n) && n.operatorToken.kind >= ts.SyntaxKind.FirstAssignment && n.operatorToken.kind <= ts.SyntaxKind.LastAssignment) {
      // `n = toApprovalRpcClient`, `o.n = toApprovalRpcClient`
      value(ts.isIdentifier(n.left) ? n.left.text : accessName(n.left), valueRefs(n.right));
    } else if (ts.isPropertyAssignment(n)) {
      // `{ n: toApprovalRpcClient }` makes n an alias; in a destructuring assignment `({ toApprovalRpcClient: n } = m)` the
      // key is the source, so the initializer name is recorded as an alias of the key too.
      value(keyName(n.name), valueRefs(n.initializer));
      if (ts.isIdentifier(n.initializer)) value(n.initializer.text, [keyName(n.name)].filter((r): r is string => r !== undefined));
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
 * declared in a parsed file pulls in the files that use it). A unicode escape (`toApprovalRpcClient`) is the same
 * identifier to the parser but not the same substring, so the search runs on the text with every `\uXXXX` and `\u{X}` decoded
 * (decoding escapes outside identifiers too only parses more). The adapter is always parsed, for the any-cast rule.
 */
const decodeEscapes = (src: string): string =>
  src.includes("\\u")
    ? src.replace(/\\u\{([0-9a-fA-F]{1,6})\}|\\u([0-9a-fA-F]{4})/g, (all, a?: string, b?: string) => {
        const cp = parseInt(a ?? b ?? "", 16);
        return cp <= 0x10ffff ? String.fromCodePoint(cp) : all;
      })
    : src;

function findings(files: ReadonlyArray<readonly [string, string]>): string[] {
  const decls: Decl[] = [];
  const parsed = new Map<number, ts.SourceFile>();
  const texts = files.map(([, src]) => decodeEscapes(src));
  let types = closure(NAME, decls, TYPE_KINDS);
  let adapters = closure(ADAPTER_FN, decls, VALUE_KINDS);
  for (let needles = [NAME]; needles.length > 0; ) {
    files.forEach(([file, src], i) => {
      if (!parsed.has(i) && (file === ADAPTER || needles.some((n) => texts[i].includes(n)))) parsed.set(i, parse(file, src, decls));
    });
    const seen = new Set([...types.names, ...adapters.names]);
    types = closure(NAME, decls, TYPE_KINDS);
    adapters = closure(ADAPTER_FN, decls, VALUE_KINDS);
    needles = [...types.names, ...adapters.names].filter((n) => !seen.has(n));
  }
  const out: string[] = [];
  for (const [i, sf] of [...parsed].sort(([a], [b]) => a - b)) {
    const file = files[i][0];
    for (const d of types.aliases) if (d.file === file) out.push(`${file}: ${d.kind} ${d.name} aliases ${NAME}`);
    const visit = (n: ts.Node): void => {
      if (isCast(n) && namesAny(n.type, types.names)) out.push(`${file}: cast to ${n.type.getText(sf)}`);
      else if (isCast(n) && file === ADAPTER) out.push(`${file}: the adapter casts (${n.type.getText(sf)})`);
      // a cast of the adapter itself widens its parameter wherever the result is called: `const n = toApprovalRpcClient as any`
      if (isCast(n) && valueRefs(n.expression).some((r) => adapters.names.has(r))) out.push(`${file}: casts ${ADAPTER_FN} (${n.type.getText(sf)})`);
      if (ts.isCallExpression(n) && valueRefs(n.expression).some((r) => adapters.names.has(r))) {
        // the callee is searched too: `(toApprovalRpcClient as any)(x)` widens the parameter, and `.bind(null, x as any)` holds an argument
        const inner = (m: ts.Node): void => {
          if (isCast(m)) out.push(`${file}: cast inside a ${ADAPTER_FN} call (${m.type.getText(sf)})`);
          ts.forEachChild(m, inner);
        };
        [n.expression, ...n.arguments].forEach(inner);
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

  it("reds on a cast in an adapter call reached indirectly (parentheses, comma, call/apply/bind, assignment, element access, destructuring)", () => {
    // Alias names are global to the walk, so every fixture uses its own name: one fixture's alias cannot mask another's miss.
    const m = 'import * as m from "./approval/rpc-client";\n';
    const forms: [string, string][] = [
      ["server/e1.ts", "const c = (toApprovalRpcClient)(x as any);"],
      ["server/e2.ts", "const c = (0, toApprovalRpcClient)(x as never);"],
      ["server/e3.ts", "const c = toApprovalRpcClient.call(undefined, x as never);"],
      ["server/e4.ts", "const c = toApprovalRpcClient.apply(undefined, [x as never]);"],
      ["server/e5.ts", "const n5 = toApprovalRpcClient.bind(null);\nconst c = n5(x as any);"],
      ["server/e6.ts", "const c = toApprovalRpcClient.bind(null, x as any)();"],
      ["server/e7.ts", "let n7;\nn7 = toApprovalRpcClient;\nconst c = n7(x as any);"],
      ["server/e8.ts", `${m}const c = m["toApprovalRpcClient"](x as any);`],
      ["server/e9.ts", `${m}const { toApprovalRpcClient: n9 } = m;\nconst c = n9(x as any);`],
      ["server/e10.ts", "const o = { n10: toApprovalRpcClient };\nconst c = o.n10(x as any);"],
      ["server/e11.ts", "const c = (toApprovalRpcClient as (v: unknown) => unknown)(x);"],
      ["server/e12.ts", "const o = {};\no.n12 = toApprovalRpcClient;\nconst c = o.n12(x as any);"],
      ["server/e13.ts", "const c = (flag ? toApprovalRpcClient : other)(x as any);"],
      ["server/e14.ts", "const f = (n14 = toApprovalRpcClient) => n14(x as any);"],
      ["server/e15.ts", "class C { n15 = toApprovalRpcClient; f() { return this.n15(x as any); } }"],
      ["server/e16.ts", `${m}let n16;\n({ toApprovalRpcClient: n16 } = m);\nconst c = n16(x as any);`],
      ["server/e17.ts", 'import * as m from "./approval/rpc-client";\nimport n17 = m.toApprovalRpcClient;\nconst c = n17(x as any);'],
      ["server/e18.ts", "const n18 = toApprovalRpcClient as any;\nconst c = n18(x);"],
      ["server/e19.ts", "const n19 = toApprovalRpcClient as (v: unknown) => unknown;\nconst c = n19(x);"],
    ];
    for (const f of forms) expect(violations([f]), `${f[0]} alone`).toEqual([f[0]]);
    expect(
      violations([
        ...forms,
        ["server/fine.ts", `${m}const y = other.call(undefined, x as never);\nconst z = (0, other)(x as any);\nconst w = m["other"](x as any);\nconst c = toApprovalRpcClient(s);`],
      ]),
    ).toEqual(forms.map(([f]) => f));
  });

  it("reds on an import-equals alias and on unicode-escaped names in files that never contain the plain substring", () => {
    const forms: [string, string][] = [
      ["server/u1.ts", 'import * as svc from "./service";\nimport Rpc = svc.ApprovalRpcClient;\nconst c = x as Rpc;'],
      ["server/u2.ts", "const c = to\\u0041pprovalRpcClient(x as any);"],
      ["server/u3.ts", "const c = x as unknown as \\u{41}pprovalRpcClient;"],
    ];
    for (const f of forms) expect(violations([f]), `${f[0]} alone`).toEqual([f[0]]);
    expect(
      violations([...forms, ["server/fine.ts", 'import * as svc from "./service";\nimport O = svc.Other;\nconst s = "\\u0041";\nconst c = x as O;']]),
    ).toEqual(forms.map(([f]) => f));
  });

  it("passes the forms the header lists as known limits (documented, not enforced)", () => {
    expect(
      violations([
        ["server/l1.ts", "const y = x as any;\nconst c = toApprovalRpcClient(y);"],
        ["server/l2.ts", "type X = Readonly<ApprovalRpcClient>;\nconst c = x as X;"],
        ["server/l3.ts", "const c = x as Parameters<typeof toApprovalRpcClient>[0];"],
        ["server/l4.ts", "const c = Reflect.apply(toApprovalRpcClient, undefined, [x as any]);"],
      ]),
    ).toEqual([]);
  });
});
