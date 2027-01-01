import { mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { flat, lexSql, topLevelTxControl } from "../helpers/sql-lex";
import { ANONYMISE_SEQUENCE } from "../helpers/tenant-isolation-teardown";
import { seg } from "./body-edit-helpers";

// Guard (#14845, #15031): no live definition of an account-erasure function finds its rows with OR-ed EXISTS tests. That
// shape makes Postgres visit every row of the outer table. On the shared dev project it cost 0.6 s warm and up to the 8 s
// API limit per call, and turned the required tenant-integration check red at random. Write the lookup as
// `id IN (SELECT ... UNION SELECT ...)` instead.
//
// Offline: reads the migrations folder. "Live" means the definition in the highest-numbered file. Accepted gaps: another
// slow shape (a function call per row, a LEFT JOIN, an EXISTS deeper inside an OR-ed group), a query built as a string,
// and a helper function these call. Those show in the timing line of tearDownTenantUser.

const MIG = path.join(__dirname, "../../supabase/migrations");
const NAME = "217_erasure_calls_index_support";

/** Called by server/account-delete.ts too, under another prefix. */
const OTHER_ERASURE = [
  "erase_egress_audit_rollup",
  "erase_credential_broker_b1_b11_user",
  "factory_erase_tenant_state",
] as const;

type SqlFile = { file: string; sql: string };
type Def = { file: string; body: string };

const readMigrations = (dir: string): SqlFile[] =>
  readdirSync(dir)
    .filter((f) => /^\d+_.*\.sql$/.test(f) && !f.endsWith(".down.sql"))
    .map((file) => ({ file, sql: readFileSync(path.join(dir, file), "utf8") }));

/** Comments dropped, string literals emptied, quoted identifiers unquoted. `$$` bodies stay: they are what is read. */
const codeOf = (sql: string): string =>
  lexSql(sql)
    .map((t) => (t.kind === "code" ? t.text : t.text.startsWith('"') ? t.text.slice(1, -1) : "''"))
    .join("");

/** function name -> its live definition. The one place that decides which body counts. */
function liveErasureFunctions(files: readonly SqlFile[]): Map<string, Def> {
  const live = new Map<string, Def>();
  const ordered = [...files].sort(
    (a, b) => Number.parseInt(a.file, 10) - Number.parseInt(b.file, 10) || a.file.localeCompare(b.file),
  );
  for (const { file, sql } of ordered) {
    const code = codeOf(sql);
    const statements = [
      ...code.matchAll(
        /\b(?:create\s+(?:or\s+replace\s+)?|(drop)\s+)function\s+(?:if\s+exists\s+)?(?:public\s*\.\s*)?(\w+)\s*\(/gi,
      ),
    ];
    for (const [i, m] of statements.entries()) {
      const name = m[2].toLowerCase();
      if (!name.startsWith("anonymise_") && !(OTHER_ERASURE as readonly string[]).includes(name)) continue;
      if (m[1]) {
        live.delete(name);
        continue;
      }
      // Bounded by the next function, so a body this cannot read never borrows a neighbour's.
      const rest = code.slice(m.index, statements[i + 1]?.index);
      const open = /\bas\s+(\$\w*\$)/i.exec(rest);
      const from = open ? open.index + open[0].length : -1;
      const to = open ? rest.indexOf(open[1], from) : -1;
      // An unreadable body must not pass as a clean one.
      if (to < 0) throw new Error(`${file}: no dollar-quoted body found for ${name}`);
      live.set(name, { file, body: rest.slice(from, to) });
    }
  }
  return live;
}

const OR_THEN_EXISTS = /\bor\b[\s(]*(?:not\b[\s(]*)?exists\b/i;
/** `EXISTS (...) OR ...`: skip the balanced group, then look for OR. */
function existsThenOr(body: string): boolean {
  for (const m of body.matchAll(/\bexists\s*\(/gi)) {
    let i = m.index + m[0].length;
    for (let depth = 1; i < body.length && depth > 0; i++) depth += body[i] === "(" ? 1 : body[i] === ")" ? -1 : 0;
    if (/^[\s)]*or\b/i.test(body.slice(i))) return true;
  }
  return false;
}
const findings = (live: Map<string, Def>): string[] =>
  [...live].filter(([, d]) => OR_THEN_EXISTS.test(d.body) || existsThenOr(d.body)).map(([name, d]) => `${d.file}: ${name}`);

const required = [...ANONYMISE_SEQUENCE.map(([rpc]) => rpc), ...OTHER_ERASURE];
const missing = (live: Map<string, Def>): string[] => required.filter((n) => !live.has(n));

const tree = readMigrations(MIG);
const scan = (...extra: SqlFile[]): string[] => findings(liveErasureFunctions([...tree, ...extra]));

// The lookup an unmerged branch carried (its 228_agent_engine_erasure_lock_order.sql).
const SLOW_LOOKUP = `PERFORM w.id FROM public.workspaces AS w
   WHERE EXISTS (SELECT 1 FROM public.agent_engine_runs AS r
                  WHERE r.workspace_id = w.id AND r.created_by = p_user_id)
      OR EXISTS (SELECT 1 FROM public.workspace_engine_settings AS s
                  WHERE s.workspace_id = w.id AND s.updated_by = p_user_id)
   ORDER BY w.id FOR UPDATE OF w;`;
const UNION_LOOKUP = `PERFORM w.id FROM public.workspaces AS w
   WHERE w.id IN (SELECT r.workspace_id FROM public.agent_engine_runs r WHERE r.created_by = p_user_id
                  UNION
                  SELECT s.workspace_id FROM public.workspace_engine_settings s WHERE s.updated_by = p_user_id)
   ORDER BY w.id FOR UPDATE OF w;`;
const fn = (name: string, lookup: string, create = "CREATE OR REPLACE FUNCTION"): string =>
  `${create} public.${name}(p_user_id uuid) RETURNS integer LANGUAGE plpgsql AS $$\nBEGIN\n  ${lookup}\n  RETURN 0;\nEND;\n$$;\n`;

describe("erasure functions do not scan whole tables", () => {
  it("every function the teardown and the account deletion call is found in the migrations", () => {
    expect(missing(liveErasureFunctions(tree))).toEqual([]);
  });

  it("no live definition uses OR-ed EXISTS", () => {
    expect(scan()).toEqual([]);
  });

  describe("mutations", () => {
    it("1: a later file brings the slow body back", () => {
      expect(scan({ file: "999_slow.sql", sql: fn("anonymise_agent_engine_data", SLOW_LOOKUP) })).toEqual([
        "999_slow.sql: anonymise_agent_engine_data",
      ]);
    });

    it("2: the same with DROP and a plain CREATE FUNCTION", () => {
      const sql = `DROP FUNCTION public.anonymise_agent_engine_data(uuid);\n${fn("anonymise_agent_engine_data", SLOW_LOOKUP, "CREATE FUNCTION")}`;
      expect(scan({ file: "999_slow.sql", sql })).toEqual(["999_slow.sql: anonymise_agent_engine_data"]);
    });

    it("3: a compliant function first, a slow one second in the same file", () => {
      const sql = fn("anonymise_agent_engine_data", UNION_LOOKUP) + fn("anonymise_organization_membership", SLOW_LOOKUP);
      expect(scan({ file: "999_slow.sql", sql })).toEqual(["999_slow.sql: anonymise_organization_membership"]);
    });

    it("4: lower case, line breaks, a parenthesis and quoted names", () => {
      const lower = SLOW_LOOKUP.toLowerCase().replace("or exists", "or\n\n   exists");
      expect(lower).toContain("or\n\n   exists");
      expect(scan({ file: "999_slow.sql", sql: fn("anonymise_agent_engine_data", lower).toLowerCase() })).toEqual([
        "999_slow.sql: anonymise_agent_engine_data",
      ]);
      const quoted = fn("anonymise_agent_engine_data", SLOW_LOOKUP.replace("OR EXISTS", "OR (EXISTS"))
        .replace("public.anonymise_agent_engine_data", '"public"."anonymise_agent_engine_data"');
      expect(quoted).toContain("OR (EXISTS");
      expect(scan({ file: "999_slow.sql", sql: quoted })).toEqual(["999_slow.sql: anonymise_agent_engine_data"]);
    });

    it("5: an empty folder, and a parser that loses one function, are both reported by name", () => {
      const empty = mkdtempSync(path.join(tmpdir(), "anonymise-scan-"));
      try {
        expect(missing(liveErasureFunctions(readMigrations(empty)))).toEqual(required);
      } finally {
        rmSync(empty, { recursive: true, force: true });
      }
      const without = tree.map((f) => ({ ...f, sql: f.sql.replaceAll("FUNCTION public.anonymise_agent_engine_data(", "FUNCTION public.other(") }));
      expect(missing(liveErasureFunctions(without))).toEqual(["anonymise_agent_engine_data"]);
    });

    it("6: a slow body in an earlier file is superseded by 217", () => {
      expect(scan({ file: "100_slow.sql", sql: fn("anonymise_agent_engine_data", SLOW_LOOKUP) })).toEqual([]);
    });

    it.each([
      ["EXISTS first, then OR", "PERFORM 1 FROM public.workspaces w WHERE EXISTS (SELECT (1)) OR w.id IN (SELECT 1);"],
      ["OR NOT (EXISTS", "PERFORM 1 FROM public.workspaces w WHERE w.a OR NOT (EXISTS (SELECT 1));"],
    ])("another spelling: %s", (_name, lookup) => {
      expect(scan({ file: "999_slow.sql", sql: fn("anonymise_agent_engine_data", lookup) })).toEqual([
        "999_slow.sql: anonymise_agent_engine_data",
      ]);
    });

    it("a function dropped and not created again is missing", () => {
      const sql = "DROP FUNCTION IF EXISTS public.anonymise_agent_engine_data(uuid);";
      expect(missing(liveErasureFunctions([...tree, { file: "999_drop.sql", sql }]))).toEqual(["anonymise_agent_engine_data"]);
    });

    it("a definition whose body cannot be read is an error, not a pass, also in front of a readable one", () => {
      const sql = `CREATE FUNCTION public.anonymise_x(p uuid) RETURNS int LANGUAGE sql AS 'SELECT 1';\n${fn("anonymise_y", UNION_LOOKUP)}`;
      expect(() => scan({ file: "999_odd.sql", sql })).toThrow("999_odd.sql: no dollar-quoted body found for anonymise_x");
    });
  });

  it.each([
    ["the UNION form of the same lookup", UNION_LOOKUP],
    ["OR EXISTS only inside comments", `-- WHERE a OR EXISTS (x)\n /* OR EXISTS */ ${UNION_LOOKUP}`],
    ["AND NOT EXISTS", "UPDATE public.workspaces w SET x = NULL WHERE w.id = p_user_id AND NOT EXISTS (SELECT 1);"],
  ])("passes: %s", (_name, lookup) => {
    expect(scan({ file: "999_ok.sql", sql: fn("anonymise_agent_engine_data", lookup) })).toEqual([]);
  });
});

describe(NAME, () => {
  const up = readFileSync(path.join(MIG, `${NAME}.sql`), "utf8");
  const down = readFileSync(path.join(MIG, `${NAME}.down.sql`), "utf8");
  const m138 = readFileSync(path.join(MIG, "138_agent_engine_runs.sql"), "utf8");
  const START = "CREATE OR REPLACE FUNCTION public.anonymise_agent_engine_data(";
  const END = "GRANT EXECUTE ON FUNCTION public.anonymise_agent_engine_data(uuid) TO service_role;";

  it("carries 138's function and grants byte for byte", () => {
    expect(seg(m138, START, END)).not.toBe("");
    expect(seg(up, START, END)).toBe(seg(m138, START, END));
  });

  it("bounds its lock wait and its build time before anything else", () => {
    expect(flat(up).startsWith("SET LOCAL lock_timeout = '5s'; SET LOCAL statement_timeout = '15s';")).toBe(true);
  });

  it("has no transaction lines and no CONCURRENTLY: the runner wraps the file in one transaction", () => {
    expect(topLevelTxControl(up)).toEqual([]);
    expect(codeOf(up)).not.toMatch(/\bconcurrently\b/i);
  });

  it("its down file drops exactly the two indexes it creates", () => {
    const created = [...codeOf(up).matchAll(/CREATE INDEX IF NOT EXISTS (\w+)/g)].map((m) => m[1]).sort();
    expect(created).toEqual(["organizations_owner_user_id_idx", "workspaces_organization_id_idx"]);
    expect([...codeOf(down).matchAll(/\bDROP\s+\w+ IF EXISTS public\.(\w+)/g)].map((m) => m[1]).sort()).toEqual(created);
  });
});
