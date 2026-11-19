import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import { lexSql, splitSqlStatements, stripSqlComments } from "../helpers/sql-lex";
import { APPROVAL_REQUIRED_TOOLS, APPROVAL_TOOL_CALL_TOOLS, CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";

// Migration-shape test for 189_approval_request_credential_vend.sql (#11637 PR-1, plan Phase 3 and Guard 4).
//
// Offline text lint: nothing here applies or reverts 189. The live catalog proof is
// supabase/verify/189_approval_request_credential_vend.sql (run by run-verify.sh).
//
// The SQL is lexed with comments removed and string literals kept intact (test/helpers/sql-lex.ts, the single-pass
// lexer that replaced the two-regex strip), so a commented-out name, GRANT or RAISE can neither satisfy nor break a
// check. Every check is a PURE function over the raw SQL text returning a list of issues, so the MUTATIONS block at
// the bottom runs the same checkers on mutated copies of the real files and asserts each mutant is RED (a checker
// that cannot go red is vacuous), plus one harness row that a commented-out tenth name stays GREEN (proving the
// comment stripping is what is tested).

const MIG = path.join(__dirname, "../../supabase/migrations");
const UP = path.join(MIG, "189_approval_request_credential_vend.sql");
const DOWN = path.join(MIG, "189_approval_request_credential_vend.down.sql");
const VERIFY = path.join(__dirname, "../../supabase/verify/189_approval_request_credential_vend.sql");

const read = (p: string): string => (existsSync(p) ? readFileSync(p, "utf8") : "");
const up = read(UP);
const down = read(DOWN);
const verify = read(VERIFY);

const CHECK_NAME = "approval_request_tool_name_check";

/** Comments removed; whitespace collapsed to one space OUTSIDE literals only (literals byte-for-byte). */
export const flat = (sql: string): string =>
  lexSql(sql)
    .map((t) => (t.kind === "lit" ? t.text : t.text.replace(/\s+/g, " ")))
    .join("")
    .trim();

/**
 * Every `tool_name IN ( ... )` list in the executable SQL, as arrays of literal values. A list member that is not a
 * single-quoted literal is returned as `<non-literal>` so it fails any set comparison. Literals are replaced by
 * markers before the regex runs, so a `tool_name IN (` inside a string literal is not counted.
 */
export function toolNameInLists(sql: string): string[][] {
  const toks = lexSql(sql);
  const marked = toks.map((t, i) => (t.kind === "lit" ? ` @L${i}@ ` : t.text)).join("");
  const lists: string[][] = [];
  for (const m of marked.matchAll(/\btool_name\s+IN\s*\(([^()]*)\)/gi)) {
    lists.push(
      m[1].split(",").map((part) => {
        const mm = /^@L(\d+)@$/.exec(part.trim());
        const tok = mm ? toks[Number(mm[1])] : undefined;
        if (!tok || !tok.text.startsWith("'")) return "<non-literal>";
        return tok.text.slice(1, -1).replace(/''/g, "'");
      }),
    );
  }
  return lists;
}

/** Issues when `list` is not exactly `expected` as a set (no duplicates, no extras, none missing). */
function setIssues(label: string, list: string[], expected: readonly string[]): string[] {
  const issues: string[] = [];
  if (list.length !== new Set(list).size) issues.push(`${label}: duplicate name in the CHECK list`);
  const want = new Set(expected);
  const got = new Set(list);
  for (const n of got) if (!want.has(n)) issues.push(`${label}: unexpected name ${n}`);
  for (const n of want) if (!got.has(n)) issues.push(`${label}: missing name ${n}`);
  return issues;
}

/** The `DO $$ ... $$;` bodies, and the statements outside them (each DO block reads as the statement `DO_BLOCK`). */
export function splitDo(sql: string): { bodies: string[]; outside: string[] } {
  const f = flat(sql);
  const bodies: string[] = [];
  const rest = f.replace(/\bDO \$\$([\s\S]*?)\$\$ ?;/g, (_all, body: string) => {
    bodies.push(body.trim());
    return " DO_BLOCK;";
  });
  return { bodies, outside: splitSqlStatements(rest) };
}

/** Tokens that mean "more than a CHECK change" (run over comment-stripped text, literals included, so EXECUTE is covered). */
const UP_BANNED: Array<[string, RegExp]> = [
  ["CREATE", /\bCREATE\b/i],
  ["DROP TABLE", /\bDROP\s+TABLE\b/i],
  ["GRANT", /\bGRANT\b/i],
  ["REVOKE", /\bREVOKE\b/i],
  ["FUNCTION", /\bFUNCTION\b/i],
  ["POLICY", /\bPOLICY\b/i],
  ["TRIGGER", /\bTRIGGER\b/i],
  ["INSERT", /\bINSERT\b/i],
  ["UPDATE", /\bUPDATE\b/i],
  ["DELETE", /\bDELETE\b/i],
  ["TRUNCATE", /\bTRUNCATE\b/i],
];
const DOWN_BANNED: Array<[string, RegExp]> = UP_BANNED;

const bannedIssues = (label: string, sql: string, banned: Array<[string, RegExp]>): string[] => {
  const code = stripSqlComments(sql);
  return banned.filter(([, re]) => re.test(code)).map(([tok]) => `${label}: banned token ${tok}`);
};

/** The catalog drop loop (contype = 'c', definition match on tool_name) and the exactly-one RAISE after it. */
function dropLoopIssues(label: string, body: string): { issues: string[]; at: number } {
  const issues: string[] = [];
  const sel =
    /FOR c IN SELECT conname FROM pg_constraint WHERE conrelid = 'public\.approval_request'::regclass AND contype = 'c' AND pg_get_constraintdef\(oid\) ~ '\\ytool_name\\y' LOOP/;
  const loop =
    /LOOP EXECUTE format\('ALTER TABLE public\.approval_request DROP CONSTRAINT %I', c\.conname\); (\w+) := \1 \+ 1; END LOOP;/;
  const s = sel.exec(body);
  if (!s) issues.push(`${label}: the pg_constraint lookup (contype = 'c', tool_name definition match) is missing`);
  const l = loop.exec(body);
  if (!l) {
    issues.push(`${label}: the drop loop with a counter is missing`);
    return { issues, at: -1 };
  }
  const v = l[1];
  const guard = new RegExp(`END LOOP; IF ${v} <> 1 THEN RAISE EXCEPTION '[^']*%[^']*', ${v}; END IF;`);
  const g = guard.exec(body);
  if (!g) issues.push(`${label}: the exactly-one guard (IF ${v} <> 1 THEN RAISE EXCEPTION ... END IF) is missing`);
  if (s && s.index > l.index) issues.push(`${label}: the lookup must precede the drop loop`);
  return { issues, at: g ? g.index : -1 };
}

const ADD_RE = new RegExp(
  `ALTER TABLE public\\.approval_request ADD CONSTRAINT ${CHECK_NAME} CHECK ?\\( ?tool_name IN ?\\( ?(?:'[^']*' ?, ?)*'[^']*' ?\\) ?\\) ?NOT VALID;`,
);
const VALIDATE_RE = new RegExp(`ALTER TABLE public\\.approval_request VALIDATE CONSTRAINT ${CHECK_NAME};`);

/** Guard 4, up file: lock timeout, one exactly-one drop block, the named nine-name CHECK NOT VALID + VALIDATE, nothing else. */
export function upIssues(sql: string): string[] {
  const issues: string[] = [];
  const lists = toolNameInLists(sql);
  if (lists.length !== 1) issues.push(`up: expected exactly one tool_name IN list, found ${lists.length}`);
  else issues.push(...setIssues("up", lists[0], APPROVAL_REQUIRED_TOOLS));

  issues.push(...bannedIssues("up", sql, UP_BANNED));

  const { bodies, outside } = splitDo(sql);
  if (bodies.length !== 1) issues.push(`up: expected exactly one DO block, found ${bodies.length}`);
  else issues.push(...dropLoopIssues("up", `${bodies[0]} `).issues);

  // Statement inventory outside the DO block: exactly these four, in this order.
  const kinds = outside.map((st) => {
    if (/^SET LOCAL lock_timeout = '5s'$/.test(st)) return "set";
    if (st === "DO_BLOCK") return "do";
    if (ADD_RE.test(`${st};`) && ADD_RE.exec(`${st};`)?.[0] === `${st};`) return "add";
    if (VALIDATE_RE.test(`${st};`) && VALIDATE_RE.exec(`${st};`)?.[0] === `${st};`) return "validate";
    return `other(${st.slice(0, 60)})`;
  });
  if (kinds.join(",") !== "set,do,add,validate") issues.push(`up: statement inventory is [${kinds.join(", ")}], expected [set, do, add, validate]`);
  return issues;
}

/** Guard 4, down file: one DO block holding lock < count < RAISE < drop (exactly one) < add eight < validate; no row deletion. */
export function downIssues(sql: string): string[] {
  const issues: string[] = [];
  const lists = toolNameInLists(sql);
  if (lists.length !== 1) issues.push(`down: expected exactly one tool_name IN list, found ${lists.length}`);
  else issues.push(...setIssues("down", lists[0], APPROVAL_TOOL_CALL_TOOLS));

  issues.push(...bannedIssues("down", sql, DOWN_BANNED));

  const { bodies, outside } = splitDo(sql);
  if (bodies.length !== 1) {
    issues.push(`down: expected exactly ONE DO block (lock, count, RAISE, drop, re-add together), found ${bodies.length}`);
    return issues;
  }
  const extra = outside.filter((st) => st !== "DO_BLOCK" && !/^SET LOCAL lock_timeout = '5s'$/.test(st));
  if (extra.length) issues.push(`down: statements outside the DO block: ${extra.join(" | ")}`);

  const body = `${bodies[0]} `;
  const lock = body.search(/\bLOCK TABLE public\.approval_request IN ACCESS EXCLUSIVE MODE;/);
  const cnt = new RegExp(
    `SELECT count\\(\\*\\) INTO (\\w+) FROM public\\.approval_request WHERE tool_name = '${CREDENTIAL_VEND_TOOL}';`,
  ).exec(body);
  if (lock < 0) issues.push("down: LOCK TABLE public.approval_request IN ACCESS EXCLUSIVE MODE missing from the DO block");
  if (!cnt) {
    issues.push("down: the vend-row count is missing");
    return issues;
  }
  if (lock >= 0 && lock > cnt.index) issues.push("down: the lock must be taken BEFORE the count");
  const v = cnt[1];
  const raise = new RegExp(`IF ${v} > 0 THEN RAISE EXCEPTION '([^']*)', ${v}; END IF;`).exec(body);
  if (!raise) issues.push(`down: the refusal (IF ${v} > 0 THEN RAISE EXCEPTION '...', ${v}) is missing`);
  else {
    if (raise.index < cnt.index) issues.push("down: the refusal must follow the count");
    if (!raise[1].includes("%")) issues.push("down: the refusal message must carry the count");
    if (!raise[1].includes("credential-broker flag off") || !raise[1].includes("not this down"))
      issues.push("down: the refusal message must say the rollback is the credential-broker flag off, not this down");
  }
  const loop = dropLoopIssues("down", body);
  issues.push(...loop.issues);
  const add = ADD_RE.exec(body);
  const val = VALIDATE_RE.exec(body);
  if (!add) issues.push("down: the eight-name ADD CONSTRAINT ... NOT VALID is missing from the DO block");
  if (!val) issues.push("down: VALIDATE CONSTRAINT is missing from the DO block");
  if (raise && loop.at >= 0 && add && val && !(raise.index < loop.at && loop.at < add.index && add.index < val.index))
    issues.push("down: order must be RAISE < drop < add < validate");
  return issues;
}

/** The verify sentinel: four (check_name, bad) rows covering count, name, convalidated and the vend name. */
export function verifyIssues(sql: string): string[] {
  const issues: string[] = [];
  const f = flat(sql);
  for (const name of [
    "approval_request_exactly_one_tool_name_check",
    "approval_request_tool_name_check_named",
    "approval_request_tool_name_check_validated",
    "approval_request_tool_name_check_admits_credential_vend",
  ])
    if (!f.includes(`'${name}'`)) issues.push(`verify: row ${name} missing`);
  if (!/AS check_name\b/.test(f) || !/AS bad\b/.test(f)) issues.push("verify: (check_name, bad) column contract missing");
  if (!/\bconvalidated\b/.test(f)) issues.push("verify: convalidated not asserted");
  if (!/contype = 'c'/.test(f)) issues.push("verify: contype = 'c' filter missing");
  if (!/\) = 1 THEN 0 ELSE 1 END::int AS bad/.test(f)) issues.push("verify: the exactly-one count row is missing");
  if (!f.includes(`'''${CREDENTIAL_VEND_TOOL}'''`)) issues.push("verify: the vend-name admission check is missing");
  return issues;
}

function mutate(raw: string, from: string, to: string): string {
  const idx = raw.indexOf(from);
  if (idx < 0) throw new Error(`mutation anchor not found: ${from}`);
  // A unique anchor, so a mutation cannot land in a header comment and go RED for the wrong reason.
  if (raw.indexOf(from, idx + 1) >= 0) throw new Error(`mutation anchor not unique: ${from}`);
  return raw.slice(0, idx) + to + raw.slice(idx + from.length);
}

describe("189 files exist", () => {
  it("up, down and verify are present", () => {
    expect(up, UP).not.toBe("");
    expect(down, DOWN).not.toBe("");
    expect(verify, VERIFY).not.toBe("");
  });
});

describe("189 up: widens ONLY the tool_name CHECK (Guard 4)", () => {
  it("the CHECK name set equals APPROVAL_REQUIRED_TOOLS exactly (nine, as a set)", () => {
    const lists = toolNameInLists(up);
    expect(lists).toHaveLength(1);
    expect(new Set(lists[0])).toEqual(new Set(APPROVAL_REQUIRED_TOOLS));
    expect(lists[0]).toHaveLength(9);
  });

  it("carries no CREATE, DROP TABLE, GRANT, REVOKE, FUNCTION, POLICY or TRIGGER token (nor a row write)", () => {
    expect(bannedIssues("up", up, UP_BANNED)).toEqual([]);
  });

  it("holds the exactly-one guard: contype = 'c' lookup, counted drop loop, RAISE unless one was dropped", () => {
    const { bodies } = splitDo(up);
    expect(bodies).toHaveLength(1);
    expect(dropLoopIssues("up", `${bodies[0]} `).issues).toEqual([]);
  });

  it("is exactly SET LOCAL lock_timeout, the DO block, ADD CONSTRAINT ... NOT VALID, VALIDATE, in that order", () => {
    expect(upIssues(up)).toEqual([]);
  });
});

describe("189 down: lock-then-refuse in one DO block, restores the eight, never deletes", () => {
  it("the restored CHECK name set equals APPROVAL_TOOL_CALL_TOOLS (eight) and excludes the vend name", () => {
    const lists = toolNameInLists(down);
    expect(lists).toHaveLength(1);
    expect(new Set(lists[0])).toEqual(new Set(APPROVAL_TOOL_CALL_TOOLS));
    expect(lists[0]).not.toContain(CREDENTIAL_VEND_TOOL);
  });

  it("lock < count < RAISE < drop < add < validate, all inside ONE DO block, no DELETE", () => {
    expect(downIssues(down)).toEqual([]);
  });
});

describe("189 verify sentinel", () => {
  it("emits the four (check_name, bad) rows", () => {
    expect(verifyIssues(verify)).toEqual([]);
  });
});

describe("helpers", () => {
  it("toolNameInLists ignores comments and a `tool_name IN (` inside a literal", () => {
    expect(toolNameInLists("CHECK (tool_name IN ('a', -- 'x',\n /* 'y', */ 'b'))")).toEqual([["a", "b"]]);
    expect(toolNameInLists("RAISE EXCEPTION 'tool_name IN (bad)';")).toEqual([]);
    expect(toolNameInLists("CHECK (tool_name IN ('a', b))")).toEqual([["a", "<non-literal>"]]);
  });
});

type Mutant = { id: string; why: string; checker: (raw: string) => string[]; base: string; apply: (raw: string) => string };

const TENTH = "'mcp__soleur_platform__tenth_tool',";
const VEND_IN_LIST = "    'mcp__soleur_platform__credential_vend'\n  ))";
const MUTANTS: Mutant[] = [
  {
    id: "U1",
    why: "up: the exactly-one RAISE dropped",
    checker: upIssues,
    base: up,
    apply: (r) => mutate(r, "IF v_dropped <> 1 THEN\n    RAISE EXCEPTION '189: expected exactly one CHECK on public.approval_request referencing tool_name, found %', v_dropped;\n  END IF;\n", ""),
  },
  { id: "U2", why: "up: a tenth name added to the CHECK", checker: upIssues, base: up, apply: (r) => mutate(r, VEND_IN_LIST, `    ${TENTH}\n${VEND_IN_LIST}`) },
  { id: "U3", why: "up: a GRANT added", checker: upIssues, base: up, apply: (r) => `${r}\nGRANT SELECT ON public.approval_request TO anon;\n` },
  { id: "U4", why: "up: a function added", checker: upIssues, base: up, apply: (r) => `${r}\nCREATE OR REPLACE FUNCTION public.x() RETURNS void LANGUAGE sql AS $f$ SELECT 1 $f$;\n` },
  { id: "U5", why: "up: the contype = 'c' filter dropped", checker: upIssues, base: up, apply: (r) => mutate(r, "       AND contype = 'c'\n       AND pg_get_constraintdef(oid) ~ '\\ytool_name\\y'", "       AND pg_get_constraintdef(oid) ~ '\\ytool_name\\y'") },
  { id: "U6", why: "up: the guard weakened to admit zero drops (<> 1 -> > 1)", checker: upIssues, base: up, apply: (r) => mutate(r, "IF v_dropped <> 1 THEN", "IF v_dropped > 1 THEN") },
  { id: "U7", why: "up: VALIDATE removed (CHECK left NOT VALID)", checker: upIssues, base: up, apply: (r) => mutate(r, "ALTER TABLE public.approval_request VALIDATE CONSTRAINT approval_request_tool_name_check;", "") },
  { id: "U8", why: "up: the vend name dropped (eight, not nine)", checker: upIssues, base: up, apply: (r) => mutate(r, ",\n    'mcp__soleur_platform__credential_vend'", "") },
  { id: "U9", why: "up: lock_timeout removed", checker: upIssues, base: up, apply: (r) => mutate(r, "SET LOCAL lock_timeout = '5s';", "") },
  { id: "D1", why: "down: the lock removed", checker: downIssues, base: down, apply: (r) => mutate(r, "  LOCK TABLE public.approval_request IN ACCESS EXCLUSIVE MODE;\n", "") },
  {
    id: "D2",
    why: "down: a DELETE of the vend rows added",
    checker: downIssues,
    base: down,
    apply: (r) => mutate(r, "  LOCK TABLE public.approval_request IN ACCESS EXCLUSIVE MODE;\n", "  LOCK TABLE public.approval_request IN ACCESS EXCLUSIVE MODE;\n  DELETE FROM public.approval_request WHERE tool_name = 'mcp__soleur_platform__credential_vend';\n"),
  },
  { id: "D3", why: "down: the refusal RAISE dropped", checker: downIssues, base: down, apply: (r) => r.replace(/  IF v_vend > 0 THEN\n    RAISE EXCEPTION [^\n]*\n  END IF;\n/, "") },
  {
    id: "D4",
    why: "down: the lock moved after the count",
    checker: downIssues,
    base: down,
    apply: (r) =>
      mutate(
        mutate(r, "  LOCK TABLE public.approval_request IN ACCESS EXCLUSIVE MODE;\n", ""),
        "   WHERE tool_name = 'mcp__soleur_platform__credential_vend';\n",
        "   WHERE tool_name = 'mcp__soleur_platform__credential_vend';\n  LOCK TABLE public.approval_request IN ACCESS EXCLUSIVE MODE;\n",
      ),
  },
  { id: "D5", why: "down: split into two DO blocks (lock released between count and re-add when hand-run)", checker: downIssues, base: down, apply: (r) => mutate(r, "\n  FOR c IN", "\nEND $$;\n\nDO $$\nDECLARE\n  c record;\n  v_dropped integer := 0;\nBEGIN\n  FOR c IN") },
  { id: "D6", why: "down: the vend name kept in the restored CHECK", checker: downIssues, base: down, apply: (r) => mutate(r, "'mcp__soleur_platform__workspace_set_autonomous'\n", "'mcp__soleur_platform__workspace_set_autonomous',\n      'mcp__soleur_platform__credential_vend'\n") },
  { id: "D7", why: "down: the lock moved outside the DO block", checker: downIssues, base: down, apply: (r) => mutate(mutate(r, "  LOCK TABLE public.approval_request IN ACCESS EXCLUSIVE MODE;\n", ""), "DO $$", "LOCK TABLE public.approval_request IN ACCESS EXCLUSIVE MODE;\nDO $$") },
  { id: "V1", why: "verify: convalidated row dropped", checker: verifyIssues, base: verify, apply: (r) => mutate(r, "AND convalidated", "") },
];

describe("MUTATIONS: the real files are clean, every mutant is RED", () => {
  it("control: the real files pass every checker", () => {
    expect(upIssues(up)).toEqual([]);
    expect(downIssues(down)).toEqual([]);
    expect(verifyIssues(verify)).toEqual([]);
  });

  it("covers the Guard 4 matrix rows (tenth name, RAISE, lock, DELETE, GRANT, function)", () => {
    for (const id of ["U1", "U2", "U3", "U4", "D1", "D2"]) expect(MUTANTS.map((m) => m.id)).toContain(id);
  });

  for (const m of MUTANTS) {
    it(`${m.id}: ${m.why} is detected (RED)`, () => {
      const mutated = m.apply(m.base);
      expect(mutated).not.toBe(m.base);
      expect(m.checker(mutated).length, `${m.id} survived`).toBeGreaterThan(0);
    });
  }

  it("harness: a commented-out tenth name stays GREEN (comments are stripped before the set comparison)", () => {
    const lineComment = mutate(up, VEND_IN_LIST, `    -- ${TENTH}\n${VEND_IN_LIST}`);
    const blockComment = mutate(up, VEND_IN_LIST, `    /* ${TENTH} */\n${VEND_IN_LIST}`);
    const downComment = mutate(down, "'mcp__soleur_platform__workspace_set_autonomous'\n", `'mcp__soleur_platform__workspace_set_autonomous'\n      -- , 'mcp__soleur_platform__credential_vend'\n`);
    expect(lineComment).not.toBe(up);
    expect(upIssues(lineComment)).toEqual([]);
    expect(upIssues(blockComment)).toEqual([]);
    expect(downIssues(downComment)).toEqual([]);
  });
});
