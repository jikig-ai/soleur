import { describe, expect, it } from "vitest";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import path from "node:path";
import ts from "typescript";
import { stripComments } from "./source-scan";

// Guard 1 (AC-A16 / AC7, #11534, task 8.1 of #11637): exactly one place narrows a Supabase client to the approval RPC
// client, and it does so without a cast. The chokepoint is the walk, not a list of today's call sites: every tracked
// non-test .ts/.tsx file under apps/web-platform/ is parsed, and any `as` cast whose target type is ApprovalRpcClient
// (`as ApprovalRpcClient`, `as unknown as ApprovalRpcClient`, `<ApprovalRpcClient>x`) fails, naming the file. A type
// annotation (`client: ApprovalRpcClient`) is not a narrowing. server/approval/rpc-client.ts itself holds no cast at all.

const APP = path.resolve(__dirname, "../..");
const ADAPTER = "server/approval/rpc-client.ts";
const FLOOR = 300;

function sourceFiles(): string[] {
  const out = execFileSync("git", ["ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", "*.ts", "*.tsx"], { cwd: APP, encoding: "utf8" });
  return out
    .split("\0")
    .filter((f) => f.length > 0)
    .filter((f) => !f.startsWith("test/") && !f.startsWith("e2e/") && !/\.test\.tsx?$/.test(f) && !f.endsWith(".d.ts"));
}

/** Every cast in `src`, as the text of its target type. */
function castTargets(src: string, file: string): string[] {
  const sf = ts.createSourceFile(file, stripComments(src, file), ts.ScriptTarget.Latest, true, file.endsWith(".tsx") ? ts.ScriptKind.TSX : ts.ScriptKind.TS);
  const out: string[] = [];
  const visit = (n: ts.Node): void => {
    if (ts.isAsExpression(n) || ts.isTypeAssertionExpression(n)) out.push(n.type.getText(sf));
    ts.forEachChild(n, visit);
  };
  visit(sf);
  return out;
}

/** Files that cast to ApprovalRpcClient, plus the adapter if it casts at all. */
function violations(files: ReadonlyArray<readonly [string, string]>): string[] {
  const bad: string[] = [];
  for (const [file, src] of files) {
    // A cast to the type names it, so a file without the name cannot violate the first form: skip the parse (speed only;
    // the adapter is always parsed, for the any-cast form).
    if (file !== ADAPTER && !src.includes("ApprovalRpcClient")) continue;
    const targets = castTargets(src, file);
    if (targets.some((t) => /\bApprovalRpcClient\b/.test(t))) bad.push(file);
    else if (file === ADAPTER && targets.length > 0) bad.push(file);
  }
  return bad;
}

describe("Guard 1: one approval-client narrowing, with no cast", () => {
  it("no tracked non-test source under apps/web-platform casts to ApprovalRpcClient, and the adapter casts nothing", () => {
    const files = sourceFiles();
    expect(files.length, "the walk found too few files: wrong root or a broken ls-files").toBeGreaterThanOrEqual(FLOOR);
    expect(files).toContain(ADAPTER);
    const loaded = files.map((f) => [f, readFileSync(path.join(APP, f), "utf8")] as const);
    expect(violations(loaded)).toEqual([]);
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
});
