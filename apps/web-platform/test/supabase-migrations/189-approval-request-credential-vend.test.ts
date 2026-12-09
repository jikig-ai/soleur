import { describe, expect, it } from "vitest";
import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { lexSql } from "../helpers/sql-lex";
import { APPROVAL_REQUIRED_TOOLS } from "@/server/approval/tools";

// Shape test for 189_approval_request_credential_vend.sql, its down and its verify sentinel (#11637 PR-1, plan Guard 4, CTO
// F8). Offline: nothing here applies or reverts 189; the live catalog proof is the verify file itself.
//
// Each file, with its comments removed and its whitespace collapsed outside literals (test/helpers/sql-lex.ts), must EQUAL
// the frozen text below: a dropped RAISE, a moved lock, an added GRANT, an EXCEPTION handler, an inverted verify row and a
// tenth name are all the same failure. A merged migration is immutable, so the frozen names are never compared with the live
// set; the newest migration that declares the CHECK is (the parity test).

const MIG = path.join(__dirname, "../../supabase/migrations");
const read = (dir: string, f: string): string => readFileSync(path.join(dir, f), "utf8");
const up = read(MIG, "189_approval_request_credential_vend.sql");
const down = read(MIG, "189_approval_request_credential_vend.down.sql");
const verify = read(path.join(__dirname, "../../supabase/verify"), "189_approval_request_credential_vend.sql");

/**
 * Comments removed; whitespace collapsed to one space OUTSIDE literals only (literals byte-for-byte).
 * Trade-off: because comments are stripped before matching, a statement that survives only inside a comment cannot satisfy
 * the frozen text; the cost is that comment content itself is never checked (a stale or misleading comment passes).
 */
const flat = (sql: string): string =>
  lexSql(sql)
    .map((t) => (t.kind === "lit" ? t.text : t.text.replace(/\s+/g, " ")))
    .join("")
    .trim();

/** The string literals of every `tool_name IN (...)` list in the executable SQL; a member that is not one is `<non-literal>`. */
function toolNameInLists(sql: string): string[][] {
  const toks = lexSql(sql);
  const marked = toks.map((t, i) => (t.kind === "lit" ? ` @L${i}@ ` : t.text)).join("");
  return [...marked.matchAll(/\btool_name\s+IN\s*\(([^()]*)\)/gi)].map((m) =>
    m[1].split(",").map((part) => {
      const tok = toks[Number(/^@L(\d+)@$/.exec(part.trim())?.[1] ?? -1)];
      return tok?.text.startsWith("'") ? tok.text.slice(1, -1) : "<non-literal>";
    }),
  );
}

const EIGHT = [
  "mcp__soleur_platform__email_send",
  "mcp__soleur_platform__email_reply",
  "mcp__soleur_platform__email_suppress",
  "mcp__soleur_platform__github_push_branch",
  "mcp__soleur_platform__create_pull_request",
  "mcp__soleur_platform__github_trigger_workflow",
  "mcp__soleur_platform__kb_share_create",
  "mcp__soleur_platform__workspace_set_autonomous",
];
const NINE = [...EIGHT, "mcp__soleur_platform__credential_vend"];

const UP = [
  String.raw`SET LOCAL lock_timeout = '5s';`,
  String.raw`DO $$ DECLARE c record;`,
  String.raw`v_dropped integer := 0;`,
  String.raw`BEGIN`,
  String.raw`FOR c IN SELECT conname FROM pg_constraint`,
  String.raw`WHERE conrelid = 'public.approval_request'::regclass AND contype = 'c' AND pg_get_constraintdef(oid) ~ '\ytool_name\y' LOOP`,
  String.raw`EXECUTE format('ALTER TABLE public.approval_request DROP CONSTRAINT %I', c.conname);`,
  String.raw`v_dropped := v_dropped + 1;`,
  String.raw`END LOOP;`,
  String.raw`IF v_dropped <> 1 THEN`,
  String.raw`RAISE EXCEPTION '189: expected exactly one CHECK on public.approval_request referencing tool_name, found %', v_dropped;`,
  String.raw`END IF;`,
  String.raw`END $$;`,
  String.raw`ALTER TABLE public.approval_request`,
  String.raw`ADD CONSTRAINT approval_request_tool_name_check`,
  String.raw`CHECK (tool_name IN ( 'mcp__soleur_platform__email_send', 'mcp__soleur_platform__email_reply', 'mcp__soleur_platform__email_suppress', 'mcp__soleur_platform__github_push_branch', 'mcp__soleur_platform__create_pull_request', 'mcp__soleur_platform__github_trigger_workflow', 'mcp__soleur_platform__kb_share_create', 'mcp__soleur_platform__workspace_set_autonomous', 'mcp__soleur_platform__credential_vend' )) NOT VALID;`,
  String.raw`ALTER TABLE public.approval_request VALIDATE CONSTRAINT approval_request_tool_name_check;`,
].join(" ");

const DOWN = [
  String.raw`DO $$ DECLARE c record;`,
  String.raw`v_vend integer;`,
  String.raw`v_dropped integer := 0;`,
  String.raw`BEGIN`,
  String.raw`PERFORM set_config('lock_timeout', '5s', true);`,
  String.raw`LOCK TABLE public.approval_request IN ACCESS EXCLUSIVE MODE;`,
  String.raw`SELECT count(*) INTO v_vend FROM public.approval_request`,
  String.raw`WHERE tool_name = 'mcp__soleur_platform__credential_vend';`,
  String.raw`IF v_vend > 0 THEN`,
  String.raw`RAISE EXCEPTION '189 down refused: % approval_request row(s) carry mcp__soleur_platform__credential_vend;`,
  String.raw`the credential broker rollback is the credential-broker flag off, not this down', v_vend;`,
  String.raw`END IF;`,
  String.raw`FOR c IN SELECT conname FROM pg_constraint`,
  String.raw`WHERE conrelid = 'public.approval_request'::regclass AND contype = 'c' AND pg_get_constraintdef(oid) ~ '[[:<:]]tool_name[[:>:]]' LOOP`,
  String.raw`EXECUTE format('ALTER TABLE public.approval_request DROP CONSTRAINT %I', c.conname);`,
  String.raw`v_dropped := v_dropped + 1;`,
  String.raw`END LOOP;`,
  String.raw`IF v_dropped <> 1 THEN`,
  String.raw`RAISE EXCEPTION '189 down: expected exactly one CHECK on public.approval_request referencing tool_name, found %', v_dropped;`,
  String.raw`END IF;`,
  String.raw`ALTER TABLE public.approval_request`,
  String.raw`ADD CONSTRAINT approval_request_tool_name_check`,
  String.raw`CHECK (tool_name IN ( 'mcp__soleur_platform__email_send', 'mcp__soleur_platform__email_reply', 'mcp__soleur_platform__email_suppress', 'mcp__soleur_platform__github_push_branch', 'mcp__soleur_platform__create_pull_request', 'mcp__soleur_platform__github_trigger_workflow', 'mcp__soleur_platform__kb_share_create', 'mcp__soleur_platform__workspace_set_autonomous' )) NOT VALID;`,
  String.raw`ALTER TABLE public.approval_request VALIDATE CONSTRAINT approval_request_tool_name_check;`,
  String.raw`END $$;`,
].join(" ");

const VERIFY = [
  String.raw`SELECT 'approval_request_exactly_one_tool_name_check' AS check_name, CASE WHEN (SELECT count(*) FROM pg_constraint`,
  String.raw`WHERE conrelid = 'public.approval_request'::regclass AND contype = 'c' AND conname <> 'approval_request_vend_shown_hash_check' AND pg_get_constraintdef(oid) ~ '\ytool_name\y') = 1 THEN 0 ELSE 1 END::int AS bad`,
  String.raw`UNION ALL`,
  String.raw`SELECT 'approval_request_tool_name_check_named', CASE WHEN EXISTS (SELECT 1 FROM pg_constraint`,
  String.raw`WHERE conrelid = 'public.approval_request'::regclass AND contype = 'c' AND conname = 'approval_request_tool_name_check' AND pg_get_constraintdef(oid) ~ '\ytool_name\y') THEN 0 ELSE 1 END::int`,
  String.raw`UNION ALL`,
  String.raw`SELECT 'approval_request_tool_name_check_validated', CASE WHEN EXISTS (SELECT 1 FROM pg_constraint`,
  String.raw`WHERE conrelid = 'public.approval_request'::regclass AND contype = 'c' AND conname = 'approval_request_tool_name_check' AND convalidated) THEN 0 ELSE 1 END::int`,
  String.raw`UNION ALL`,
  String.raw`SELECT 'approval_request_tool_name_check_admits_all_nine', CASE WHEN (SELECT count(*) FROM pg_constraint p`,
  String.raw`CROSS JOIN unnest(ARRAY[ 'mcp__soleur_platform__email_send', 'mcp__soleur_platform__email_reply', 'mcp__soleur_platform__email_suppress', 'mcp__soleur_platform__github_push_branch', 'mcp__soleur_platform__create_pull_request', 'mcp__soleur_platform__github_trigger_workflow', 'mcp__soleur_platform__kb_share_create', 'mcp__soleur_platform__workspace_set_autonomous', 'mcp__soleur_platform__credential_vend' ]) AS n(tool)`,
  String.raw`WHERE p.conrelid = 'public.approval_request'::regclass AND p.contype = 'c' AND p.conname = 'approval_request_tool_name_check' AND strpos(pg_get_constraintdef(p.oid), quote_literal(n.tool)) > 0) = 9 THEN 0 ELSE 1 END::int;`,
].join(" ");

describe("189: the executable text is exactly the reviewed text", () => {
  it.each([
    ["up", up, UP],
    ["down", down, DOWN],
    ["verify", verify, VERIFY],
  ])("%s", (_n, sql, frozen) => {
    expect(flat(sql)).toBe(frozen);
  });

  it("no file carries a carriage return: Postgres ends a line comment at one, the lexer does not", () => {
    for (const sql of [up, down, verify]) expect(sql).not.toContain("\r");
  });

  it("the up admits exactly the nine names; the down restores exactly the eight", () => {
    expect(toolNameInLists(UP)).toEqual([NINE]);
    expect(toolNameInLists(DOWN)).toEqual([EIGHT]);
  });

  it("the verify sentinel names all nine, and every row reads 0 when it holds", () => {
    for (const n of NINE) expect(VERIFY).toContain(`'${n}'`);
    expect(VERIFY.split("THEN 0 ELSE 1 END::int")).toHaveLength(5);
  });

  it("a commented-out tenth name changes nothing; the same name uncommented is RED", () => {
    const at = "'mcp__soleur_platform__credential_vend'\n";
    const add = (line: string) => up.replace(at, `${at.trimEnd()}${line}\n`);
    expect(up.split(at)).toHaveLength(2);
    expect(flat(add(" -- , 'mcp__soleur_platform__tenth_tool'"))).toBe(UP);
    expect(flat(add(" /* , 'mcp__soleur_platform__tenth_tool' */"))).toBe(UP);
    expect(flat(add(", 'mcp__soleur_platform__tenth_tool'"))).not.toBe(UP);
  });
});

describe("parity: the newest migration that declares the tool_name CHECK admits the live approval set", () => {
  it("one IN list, equal as a set to APPROVAL_REQUIRED_TOOLS", () => {
    const declaring = readdirSync(MIG)
      .filter((f) => /^\d+_.*\.sql$/.test(f) && !f.endsWith(".down.sql"))
      .filter((f) => Number.parseInt(f, 10) >= 189)
      // Any case or constraint name, named or unnamed, of an unquoted `tool_name IN` list in a file that names the table.
      .filter((f) => /\bapproval_request\b/i.test(flat(read(MIG, f))) && toolNameInLists(read(MIG, f)).length > 0)
      .sort((a, b) => Number.parseInt(a, 10) - Number.parseInt(b, 10));
    const newest = declaring.at(-1) ?? "";
    expect(Number.parseInt(newest, 10)).toBeGreaterThanOrEqual(189);
    const lists = toolNameInLists(read(MIG, newest));
    expect(lists).toHaveLength(1);
    expect([...lists[0]].sort()).toEqual([...APPROVAL_REQUIRED_TOOLS].sort());
  });
});
