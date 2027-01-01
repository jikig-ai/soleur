import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { expect, test } from "vitest";

// Guard (#14956, #14845): approval-request.tenant-isolation.test.ts takes no table lock. Its scenarios already hold a row
// lock when they backdate a row; switching a trigger off on the table then needs a stronger table lock, and two runs on
// the shared dev database that upgrade at the same time deadlock (40P01). The pattern was copied once already (#13831).
//
// A separate file on purpose: it needs no database, so it always runs, and it does not match its own patterns.

const SUITE = fileURLToPath(new URL("./approval-request.tenant-isolation.test.ts", import.meta.url));

const withoutComments = (src: string): string => src.replace(/\/\*[\s\S]*?\*\//g, " ").replace(/(^|\s)\/\/.*$/gm, "$1");

const PATTERNS: ReadonlyArray<readonly [what: string, re: RegExp]> = [
  ["alter table", /\balter\s+table\b/i],
  ["disable trigger", /\bdisable\s+trigger\b/i],
  ["lock", /\block\s+(?:table\s+)?(?:only\s+)?public\./i],
];

function tableLocks(src: string): string[] {
  const code = withoutComments(src);
  const forgeUses = code.split("forge(").length - 1;
  if (forgeUses < 10) throw new Error(`expected the approval suite (forge( at least 10 times), found ${forgeUses}`);
  return PATTERNS.filter(([, re]) => re.test(code)).map(([what]) => what);
}

const suite = readFileSync(SUITE, "utf8");
/** Edit the suite's text; a mutation that changes nothing is an error, not a pass. */
function mutate(from: string, to: string): string {
  expect(suite).toContain(from);
  return suite.replace(from, to);
}
const FORGE_ON = 'await t.unsafe("set local session_replication_role = replica");\n  await t.unsafe(`update';
const CASE = "await directWriter(t);";

test("the approval suite alters and locks no table", () => {
  expect(tableLocks(suite)).toEqual([]);
});

test("mutation 1: the old forge() body is found", () => {
  const old = mutate(FORGE_ON, 'await t.unsafe("alter table public.approval_request disable trigger approval_request_guard");\n  await t.unsafe(`update');
  expect(tableLocks(old)).toEqual(["alter table", "disable trigger"]);
});

test("mutation 2: a second case with ALTER TABLE in capitals is found", () => {
  expect(tableLocks(mutate(CASE, `await t\`ALTER TABLE public.approval_request DISABLE TRIGGER ALL\`; ${CASE}`))).toEqual([
    "alter table",
    "disable trigger",
  ]);
});

test.each(["lock table public.approval_request in share row exclusive mode", "LOCK public.approval_request", "lock only public.approval_request"])(
  "mutation 3: %s is found",
  (stmt) => {
    expect(tableLocks(mutate(CASE, `await t\`${stmt}\`; ${CASE}`))).toEqual(["lock"]);
  },
);

test("mutation 4: an empty or wrong file is an error, not a pass", () => {
  expect(() => tableLocks("")).toThrow("found 0");
});

test("the words inside a comment are allowed", () => {
  expect(tableLocks(mutate(CASE, `/* alter table x disable trigger y */ ${CASE} // lock table public.x`))).toEqual([]);
});
