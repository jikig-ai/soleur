import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import path from "node:path";
import { lexSql } from "../helpers/sql-lex";
import { CREATE_EDITS, DECIDE_EDITS, GUARD_EDITS, VEND_EDITS, type BodyEdit } from "./198-body-edits";

// Shape test for 198_approval_request_vend_surfaces.sql, its down and its verify sentinel (#11637 PR-3a; plan Guards 1-2,
// AC-A1, AC-A4, AC-A17, AC-L2). Offline: the behaviour is proven on a live database by
// test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts; this file pins the TEXT, so a weakening is a diff
// review sees. The replaced function bodies must be 180's plus exactly the reviewed edits in 198-body-edits.ts.

const MIG = path.join(__dirname, "../../supabase/migrations");
const read = (f: string): string => readFileSync(path.join(MIG, f), "utf8");
const m180 = read("180_approval_request.sql");
const up = read("198_approval_request_vend_surfaces.sql");
const down = read("198_approval_request_vend_surfaces.down.sql");
const verify = readFileSync(path.join(__dirname, "../../supabase/verify/198_approval_request_vend_surfaces.sql"), "utf8");

const VEND = "'mcp__soleur_platform__credential_vend'";

/** Comments removed; whitespace collapsed to one space OUTSIDE literals only. */
const flat = (sql: string): string =>
  lexSql(sql)
    .map((t) => (t.kind === "lit" ? t.text : t.text.replace(/\s+/g, " ")))
    .join("")
    .trim();

/** Top-level transaction-control statements (BEGIN, START TRANSACTION, COMMIT, END, ROLLBACK, ABORT, PREPARE
 *  TRANSACTION), with any options (AND CHAIN, TO SAVEPOINT, ISOLATION LEVEL). Quoted literals and
 *  dollar-quoted bodies are blanked first: lexSql keeps `$$`/`$fn$` bodies as code, and their PL/pgSQL `END;` is a
 *  block keyword, not a COMMIT. */
const topLevelTxControl = (sql: string): string[] =>
  lexSql(sql)
    .map((t) => (t.kind === "lit" ? "''" : t.text.replace(/\s+/g, " ")))
    .join("")
    .replace(/\$([A-Za-z_]\w*)?\$[\s\S]*?\$\1\$/g, "''")
    .match(/(?<=^|;)\s*(?:BEGIN|START TRANSACTION|COMMIT|END|ROLLBACK|ABORT|PREPARE TRANSACTION)\b[^;]*;/gi)
    ?.map((s) => s.trim()) ?? [];

/** The raw text from `start` through the first `end` after it ("" when absent). */
function seg(src: string, start: string, end: string): string {
  const i = src.indexOf(start);
  if (i < 0) return "";
  const j = src.indexOf(end, i);
  return j < 0 ? "" : src.slice(i, j + end.length);
}

function applyEdits(body: string, edits: readonly BodyEdit[]): string {
  let s = body;
  for (const [from, to, n] of edits) {
    expect(s.split(from).length - 1, `edit anchor occurs ${n}x: ${from.slice(0, 60)}`).toBe(n);
    s = s.split(from).join(to);
  }
  return s;
}

const GUARD = ["CREATE OR REPLACE FUNCTION public.approval_request_guard()", "$fn$;"] as const;
const CREATE = [
  "CREATE OR REPLACE FUNCTION public.create_approval_request(",
  "GRANT EXECUTE ON FUNCTION public.create_approval_request(uuid, uuid, uuid, text, text, jsonb, integer)\n  TO service_role;",
] as const;
const VENDFN = [
  "CREATE FUNCTION public.create_vend_approval_request(",
  "GRANT EXECUTE ON FUNCTION public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)\n  TO service_role;",
] as const;
const DECIDE180 = ["CREATE OR REPLACE FUNCTION public.decide_approval(", "GRANT EXECUTE ON FUNCTION public.decide_approval(uuid, text)\n  TO authenticated;"] as const;
const DECIDE198 = ["CREATE FUNCTION public.decide_approval(", "GRANT EXECUTE ON FUNCTION public.decide_approval(uuid, text, text)\n  TO authenticated;"] as const;

/** Every CHECK clause of the executable SQL that ties the vend name to the shown hash (Guard 1 dispatch). */
function vendShownChecks(sql: string): string[] {
  return [...flat(sql).matchAll(/ADD CONSTRAINT (\w+) CHECK \((tool_name <> 'mcp__soleur_platform__credential_vend'[^;]*)\) NOT VALID;/g)].map(
    (m) => `${m[1]}: ${m[2]}`,
  );
}

describe("198: the replaced bodies are 180's plus exactly the reviewed edits", () => {
  it.each([
    ["body: approval_request_guard", m180, GUARD, up, GUARD, GUARD_EDITS],
    ["body: create_approval_request", m180, CREATE, up, CREATE, CREATE_EDITS],
    ["body: decide_approval", m180, DECIDE180, up, DECIDE198, DECIDE_EDITS],
  ] as const)("%s", (_n, from, [s0, e0], to, [s1, e1], edits) => {
    const before = seg(from, s0, e0);
    const after = seg(to, s1, e1);
    expect(before).not.toBe("");
    expect(after).not.toBe("");
    expect(applyEdits(before, edits)).toBe(after);
  });

  it("body: create_vend_approval_request is 198's create_approval_request plus exactly the reviewed edits", () => {
    const base = applyEdits(seg(m180, CREATE[0], CREATE[1]), CREATE_EDITS);
    expect(applyEdits(base, VEND_EDITS)).toBe(seg(up, VENDFN[0], VENDFN[1]));
  });

  it("an unlisted change to a body is RED (the comparison is not vacuous)", () => {
    const mutant = up.replace("AND tool_name <> " + VEND + ") >= 5", "AND tool_name <> " + VEND + ") >= 6");
    expect(mutant).not.toBe(up);
    expect(applyEdits(seg(m180, CREATE[0], CREATE[1]), CREATE_EDITS)).not.toBe(seg(mutant, CREATE[0], CREATE[1]));
  });
});

describe("198: Guard 1 CHECK, columns, grants (AC-A1, AC-A4, AC-A17, AC-L2)", () => {
  const f = flat(up);

  it("exactly one vend shown-hash CHECK, with the IS NOT NULL conjunct, added NOT VALID then validated", () => {
    expect(vendShownChecks(up)).toEqual([
      "approval_request_vend_shown_hash_check: tool_name <> 'mcp__soleur_platform__credential_vend' OR status NOT IN ('approved', 'consumed') OR (shown_action_sha256 IS NOT NULL AND shown_action_sha256 = action_sha256)",
    ]);
    expect(f).toContain("ALTER TABLE public.approval_request VALIDATE CONSTRAINT approval_request_vend_shown_hash_check;");
    expect(f).toContain(
      "ADD CONSTRAINT approval_request_shown_action_sha256_format CHECK (shown_action_sha256 IS NULL OR shown_action_sha256 ~ '^[0-9a-f]{64}$') NOT VALID;",
    );
    expect(f).toContain("ALTER TABLE public.approval_request VALIDATE CONSTRAINT approval_request_shown_action_sha256_format;");
  });

  it("Guard 1 row 5: the CHECK dispatch reports zero clauses for a migration with no CHECK, and for one without the conjunct", () => {
    expect(vendShownChecks(m180)).toEqual([]);
    const noConjunct = up.replace("(shown_action_sha256 IS NOT NULL AND shown_action_sha256 = action_sha256)", "shown_action_sha256 = action_sha256");
    expect(noConjunct).not.toBe(up);
    expect(vendShownChecks(noConjunct)).not.toEqual(vendShownChecks(up));
  });

  it("no `tool_name IN (...)` list: the 189 parity test keeps reading 189 as the newest declaring migration", () => {
    expect(f).not.toMatch(/\btool_name\s+IN\s*\(/i);
  });

  it("the first statement sets the 5 s lock_timeout; no top-level BEGIN/COMMIT", () => {
    expect(f.startsWith("SET LOCAL lock_timeout = '5s';")).toBe(true);
    // A transaction-control statement anywhere at top level, not only at either end: a mid-file COMMIT ends the
    // runner's transaction, so what follows runs without the lock_timeout and a later failure half-applies 198.
    // Literals (dollar-quoted PL/pgSQL bodies included, whose BEGIN/END are block keywords) are blanked first.
    expect(topLevelTxControl(up)).toEqual([]);
    const midCommit = up.replace("SET LOCAL lock_timeout = '5s';", "SET LOCAL lock_timeout = '5s';\nCOMMIT;");
    expect(midCommit).not.toBe(up);
    expect(topLevelTxControl(midCommit)).toEqual(["COMMIT;"]);
    expect(topLevelTxControl(`${up}\nbegin transaction;`)).toEqual(["begin transaction;"]);
    expect(topLevelTxControl(`ROLLBACK;\n${up}`)).toEqual(["ROLLBACK;"]);
    expect(topLevelTxControl(midCommit.replace("COMMIT;", "COMMIT AND CHAIN;"))).toEqual(["COMMIT AND CHAIN;"]);
    expect(topLevelTxControl(midCommit.replace("COMMIT;", "abort;"))).toEqual(["abort;"]);
    // The down file is applied by hand and wraps itself (as 195-197 do): exactly its own BEGIN; and COMMIT;, nothing between.
    expect(topLevelTxControl(down)).toEqual(["BEGIN;", "COMMIT;"]);
  });

  it("each new column carries a LAWFUL_BASIS annotation directly above it (AC-A17, AC-L2)", () => {
    for (const col of ["shown_action_sha256 text NULL", "notify_sent_at timestamptz NULL"]) {
      const at = up.indexOf(`ADD COLUMN ${col}`);
      expect(at).toBeGreaterThan(0);
      const above = up.slice(0, at).split("\n").slice(-4, -1).join("\n");
      expect(above).toMatch(/-- LAWFUL_BASIS: legitimate interest \(Art\. 6\(1\)\(f\)\)/);
    }
  });

  it("decide_approval: the two-argument function is dropped before the three-argument one is created, and granted to authenticated only", () => {
    const drop = f.indexOf("DROP FUNCTION public.decide_approval(uuid, text);");
    const create = f.indexOf("CREATE FUNCTION public.decide_approval(");
    expect(drop).toBeGreaterThan(0);
    expect(create).toBeGreaterThan(drop);
    expect(f).toContain("REVOKE ALL ON FUNCTION public.decide_approval(uuid, text, text) FROM PUBLIC, anon, authenticated, service_role;");
    expect(f).toContain("GRANT EXECUTE ON FUNCTION public.decide_approval(uuid, text, text) TO authenticated;");
    expect(f.split("GRANT EXECUTE ON FUNCTION public.decide_approval").length - 1).toBe(1);
  });

  it("create_vend_approval_request: definer, search_path pinned to public, pg_temp, service_role only, no tool-name argument (CTO F56)", () => {
    const body = flat(seg(up, VENDFN[0], VENDFN[1]));
    expect(body).toContain("SECURITY DEFINER SET search_path = public, pg_temp AS $$");
    expect(body).toContain("REVOKE ALL ON FUNCTION public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb) FROM PUBLIC, anon, authenticated, service_role;");
    expect(body).toContain("GRANT EXECUTE ON FUNCTION public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb) TO service_role;");
    expect(f.split("GRANT EXECUTE ON FUNCTION public.create_vend_approval_request").length - 1).toBe(1);
    expect(body).not.toContain("p_tool_name");
    expect(body).toContain(`(p_workspace_id, p_requested_by, p_conversation_id, ${VEND}, p_action_sha256, p_canonical_action,`);
  });

  it("create_vend_approval_request re-checks the deny block AFTER its INSERT, and returns previous_status (CTO F55, F57)", () => {
    const body = flat(seg(up, VENDFN[0], VENDFN[1]));
    const insert = body.indexOf("INSERT INTO public.approval_request");
    // Anchored on the guarding IF, so a check that can no longer fire (`IF false THEN`) reds here, not only the raise.
    const raises = [...body.matchAll(/IF v_denied_at IS NOT NULL THEN RAISE EXCEPTION 'approval: this action was denied recently' USING ERRCODE = 'AP431', HINT = to_char\(\(v_denied_at \+ interval '3600 seconds'\) AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'\);/g)].map((m) => m.index ?? -1);
    expect(insert).toBeGreaterThan(0);
    expect(raises).toHaveLength(2);
    expect(raises[0]).toBeLessThan(insert);
    expect(raises[1]).toBeGreaterThan(insert);
    expect(body.indexOf("IF FOUND THEN v_created := true;")).toBeLessThan(raises[1]);
    expect(body).toContain("'notify', v_notify, 'expires_at', v_row.expires_at, 'previous_status', v_prev);");
  });

  it("no file carries a carriage return", () => {
    for (const sql of [up, down, verify]) expect(sql).not.toContain("\r");
  });
});

describe("198 down: restores 180 verbatim, refuses while a vend row exists, one transaction", () => {
  const f = flat(down);

  it("carries 180's guard, create_approval_request and two-argument decide_approval byte-for-byte", () => {
    for (const [s, e] of [GUARD, CREATE, DECIDE180]) {
      const body = seg(m180, s, e);
      expect(body).not.toBe("");
      expect(down).toContain(body);
    }
  });

  it("BEGIN first, COMMIT last; the vend-row refusal (under the ACCESS EXCLUSIVE lock) precedes every drop", () => {
    expect(f.startsWith("BEGIN; SET LOCAL lock_timeout = '5s';")).toBe(true);
    expect(f.endsWith("COMMIT;")).toBe(true);
    const lock = f.indexOf("LOCK TABLE public.approval_request IN ACCESS EXCLUSIVE MODE;");
    const refuse = f.indexOf("RAISE EXCEPTION '198 down refused:");
    const firstDrop = f.indexOf("DROP ");
    expect(lock).toBeGreaterThan(0);
    expect(refuse).toBeGreaterThan(lock);
    expect(firstDrop).toBeGreaterThan(refuse);
    expect(f).toContain(`WHERE tool_name = ${VEND}; IF v_vend > 0 THEN`);
  });

  it("drops what 198 added and nothing else", () => {
    const drops = [...f.matchAll(/DROP (FUNCTION|CONSTRAINT|COLUMN) ([\w.]+(?:\([^)]*\))?)/g)].map((m) => `${m[1]} ${m[2]}`);
    expect(drops).toEqual([
      "FUNCTION public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)",
      "FUNCTION public.decide_approval(uuid, text, text)",
      "CONSTRAINT approval_request_vend_shown_hash_check",
      "CONSTRAINT approval_request_shown_action_sha256_format",
      "COLUMN shown_action_sha256",
      "COLUMN notify_sent_at",
    ]);
  });
});

describe("verify/198", () => {
  it("every row reads 0 when it holds, and the rows cover the grants, the CHECKs and the refusals", () => {
    const v = flat(verify);
    expect(v.split("THEN 0 ELSE 1 END::int").length - 1 + (v.split("THEN 1 ELSE 0 END::int").length - 1)).toBe(14);
    for (const name of [
      "decide_approval_exactly_one",
      "create_vend_approval_request_service_role_granted",
      "create_vend_approval_request_authenticated_revoked",
      "create_vend_approval_request_anon_revoked",
      "approval_request_198_checks_validated",
      "approval_request_vend_shown_hash_check_keeps_not_null_conjunct",
      "create_approval_request_refuses_vend",
    ]) {
      expect(v).toContain(`'${name}'`);
    }
  });
});
