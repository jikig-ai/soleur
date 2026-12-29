import { describe, expect, it } from "vitest";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { collapseSql, flat, topLevelTxControl } from "../helpers/sql-lex";
import { VEND_USED_BEFORE_EDITS } from "./214-body-edits";
import { applyEdits, seg } from "./body-edit-helpers";

// Shape test for 214_approval_request_vend_used_before.sql, its down and its verify sentinel (#13618, #11637; plan
// Guard 1). Offline: the behaviour is proven on a live database by
// test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts; this file pins the TEXT. 214 replaces
// create_vend_approval_request and nothing else: it must be 198's function plus exactly the reviewed edits in
// 214-body-edits.ts, and its down must restore 198's body.

const MIG = path.join(__dirname, "../../supabase/migrations");
const NAME = "214_approval_request_vend_used_before";
const readIf = (f: string): string => (existsSync(f) ? readFileSync(f, "utf8") : "");
const m198 = readFileSync(path.join(MIG, "198_approval_request_vend_surfaces.sql"), "utf8");
const up = readIf(path.join(MIG, `${NAME}.sql`));
const down = readIf(path.join(MIG, `${NAME}.down.sql`));
const verify = readIf(path.join(__dirname, `../../supabase/verify/${NAME}.sql`));

const SIG = "public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)";
const CREATE = "CREATE FUNCTION public.create_vend_approval_request(";
const REPLACE = "CREATE OR REPLACE FUNCTION public.create_vend_approval_request(";
const END = `GRANT EXECUTE ON FUNCTION ${SIG}\n  TO service_role;`;
const before = seg(m198, CREATE, END);
const after = seg(up, REPLACE, END);
const ROLLBACK_HEADING = "Approval-request migrations (180, 189, 198, 199)";
/** verify/214's one ordered LIKE: the four conditions of the EXISTS, its close, then at once the key in the answer (SQL source). */
const ORDERED_LIKE =
  "'%v_used := EXISTS (%conversation_id = p_conversation_id%action_sha256 = p_action_sha256%tool_name = ''mcp__soleur_platform__credential_vend''%status = ''consumed''_  );__  RETURN jsonb_build_object(%''used_before'', v_used);%'";
/** A definition of the function in any spelling, over collapsed, comment-stripped SQL. */
const DEFINES_VEND = /CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+(?:"?public"?\.)?"?create_vend_approval_request"?\s*\(/i;
/** A LIKE pattern (no escapes) as an anchored regex over the whole text: `%` any run, `_` any one character. */
function likeRe(pat: string): RegExp {
  const esc = (c: string): string => c.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  return new RegExp(`^${[...pat].map((c) => (c === "%" ? "[\\s\\S]*" : c === "_" ? "[\\s\\S]" : esc(c))).join("")}$`);
}
const functionsDefined = (sql: string): string[] => [...flat(sql).matchAll(/CREATE (?:OR REPLACE )?FUNCTION ([\w.]+)\s*\(/g)].map((m) => m[1]);

describe("214: files exist", () => {
  it("ships the up, the down and the verify sentinel of 214", () => {
    expect(up).not.toBe("");
    expect(down).not.toBe("");
    expect(verify).not.toBe("");
  });
});

describe("214: create_vend_approval_request is 198's plus exactly the reviewed edits", () => {
  it("applying the edit list to 198's function gives 214's byte-for-byte", () => {
    expect(before).not.toBe("");
    expect(after).not.toBe("");
    expect(applyEdits(before, VEND_USED_BEFORE_EDITS)).toBe(after);
  });

  it("an unlisted change to 214's body is RED (the comparison is not vacuous)", () => {
    const drifted = after.replace("AND status = 'consumed'", "AND status = 'approved'");
    expect(drifted).not.toBe(after);
    expect(applyEdits(before, VEND_USED_BEFORE_EDITS)).not.toBe(drifted);
  });

  it("198 is the only earlier migration that defines create_vend_approval_request, so its body is the base 214 replaces", () => {
    const definers = readdirSync(MIG)
      .filter((f) => /^\d+_.*\.sql$/.test(f) && !f.endsWith(".down.sql") && Number.parseInt(f, 10) < 214)
      .filter((f) => DEFINES_VEND.test(collapseSql(readFileSync(path.join(MIG, f), "utf8"))))
      .sort();
    expect(definers).toEqual(["198_approval_request_vend_surfaces.sql"]);
  });
});

describe("214 up: shape", () => {
  const f = flat(up);

  it("the first statement of 214 sets the 5 s lock_timeout; no top-level BEGIN/COMMIT", () => {
    expect(f.startsWith("SET LOCAL lock_timeout = '5s';")).toBe(true);
    expect(topLevelTxControl(up)).toEqual([]);
  });

  it("checks 198 is applied before replacing the function", () => {
    expect(f).toContain(`to_regprocedure('${SIG}') IS NULL`);
    expect(f).toContain("RAISE EXCEPTION 'Precondition failed: migration 198");
    expect(f.indexOf("Precondition failed")).toBeGreaterThan(0);
    expect(f.indexOf("Precondition failed")).toBeLessThan(f.indexOf("CREATE OR REPLACE FUNCTION"));
  });

  it("replaces create_vend_approval_request only, and restates 198's REVOKE and GRANT", () => {
    expect(functionsDefined(up)).toEqual(["public.create_vend_approval_request"]);
    expect(f).toContain(`REVOKE ALL ON FUNCTION ${SIG} FROM PUBLIC, anon, authenticated, service_role;`);
    expect(f).toContain(`GRANT EXECUTE ON FUNCTION ${SIG} TO service_role;`);
    expect(f.split("GRANT EXECUTE ON FUNCTION").length - 1).toBe(1);
  });

  it("214's up and down name the rollback section, and no file carries a carriage return", () => {
    for (const sql of [up, down]) expect(sql).toContain(`"${ROLLBACK_HEADING}"`);
    for (const sql of [up, down, verify]) expect(sql).not.toContain("\r");
  });
});

describe("214 down: restores 198's body in one transaction", () => {
  const f = flat(down);

  it("carries 198's function with only the header changed to CREATE OR REPLACE", () => {
    expect(before).not.toBe("");
    expect(seg(down, REPLACE, END)).toBe(before.replace(CREATE, REPLACE));
    expect(functionsDefined(down)).toEqual(["public.create_vend_approval_request"]);
  });

  it("refuses first when the function does not exist: it must not bring back what 198's down dropped", () => {
    const refusal = f.indexOf(`IF to_regprocedure('${SIG}') IS NULL THEN RAISE EXCEPTION '214 down refused:`);
    expect(refusal).toBeGreaterThan(0);
    expect(refusal).toBeLessThan(f.indexOf("CREATE OR REPLACE FUNCTION"));
  });

  it("BEGIN first, lock_timeout next, COMMIT last, nothing else at top level; an APPLY WITH line", () => {
    expect(f.startsWith("BEGIN; SET LOCAL lock_timeout = '5s';")).toBe(true);
    expect(f.endsWith("COMMIT;")).toBe(true);
    expect(topLevelTxControl(down)).toEqual(["BEGIN;", "COMMIT;"]);
    expect(down).toContain(`-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f ${NAME}.down.sql`);
  });
});

describe("verify/214", () => {
  const v = flat(verify);

  it("two rows: the function exists, and one ordered LIKE over the live prosrc reads 0 only when it matches", () => {
    expect(v.split("THEN 0 ELSE 1 END::int").length - 1).toBe(2);
    expect(v).toContain(`CASE WHEN to_regprocedure('${SIG}') IS NOT NULL THEN 0 ELSE 1 END::int AS bad`);
    // Through the closing THEN 0 ELSE 1: an `OR true` or another function's prosrc cannot satisfy the row.
    expect(v).toContain(`CASE WHEN (SELECT prosrc LIKE ${ORDERED_LIKE} FROM pg_proc WHERE oid = to_regprocedure('${SIG}')) THEN 0 ELSE 1 END::int`);
    expect(v.split("prosrc LIKE").length - 1).toBe(1);
    expect(v).not.toContain("::regprocedure");
  });

  it("the ordered LIKE matches 214's body and not 198's", () => {
    const body = (fn: string): string => fn.split("AS $$")[1]?.split("$$;")[0] ?? "";
    const pattern = likeRe(ORDERED_LIKE.slice(1, -1).replaceAll("''", "'"));
    expect(body(after)).not.toBe("");
    expect(body(before)).not.toBe("");
    expect(body(after)).toMatch(pattern);
    expect(body(before)).not.toMatch(pattern);
    // A widened condition or a later assignment keeps every fragment, so the pattern must also pin what stands between them.
    const never = body(after).replace("AND status = 'consumed'", "AND status = 'consumed' AND false");
    const reset = body(after).replace("  RETURN jsonb_build_object(", "  v_used := false;\n  RETURN jsonb_build_object(");
    for (const wrong of [never, reset]) {
      expect(wrong).not.toBe(body(after));
      expect(wrong).not.toMatch(pattern);
    }
  });
});
