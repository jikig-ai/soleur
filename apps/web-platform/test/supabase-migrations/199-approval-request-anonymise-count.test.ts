import { describe, expect, it } from "vitest";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { collapseSql, flat, topLevelTxControl } from "../helpers/sql-lex";
import { ANONYMISE_EDITS } from "./199-body-edits";
import { applyEdits, seg } from "./body-edit-helpers";

// Shape test for 199_approval_request_anonymise_count.sql, its down and its verify sentinel (#11534, task 8.1 of
// #11637; plan Guard 2, AC2, AC3, AC6). Offline: the behaviour is proven on a live database by
// test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts (F1-F4); this file pins the TEXT. 199 replaces
// anonymise_approval_request and nothing else: its body must be 180's plus exactly the reviewed edits in
// 199-body-edits.ts, and its down must restore 180's body byte-for-byte.

const MIG = path.join(__dirname, "../../supabase/migrations");
const UP_F = path.join(MIG, "199_approval_request_anonymise_count.sql");
const DOWN_F = path.join(MIG, "199_approval_request_anonymise_count.down.sql");
const VERIFY_F = path.join(__dirname, "../../supabase/verify/199_approval_request_anonymise_count.sql");
const readIf = (f: string): string => (existsSync(f) ? readFileSync(f, "utf8") : "");
const m180 = readFileSync(path.join(MIG, "180_approval_request.sql"), "utf8");
const up = readIf(UP_F);
const down = readIf(DOWN_F);
const verify = readIf(VERIFY_F);

const ANON = [
  "CREATE OR REPLACE FUNCTION public.anonymise_approval_request(p_user_id uuid)",
  "GRANT EXECUTE ON FUNCTION public.anonymise_approval_request(uuid)\n  TO service_role;",
] as const;
const ROLLBACK_HEADING = "Approval-request migrations (180, 189, 198, 199)";
/** verify/199's one ordered LIKE: the overlap from the scrub, subtracted only in the memberless branch, then the plain return. */
const ORDERED_LIKE =
  "'%count(*) FILTER (WHERE workspace_id = p_user_id)%INTO affected, v_overlap%IF NOT EXISTS%RETURN affected - v_overlap + deleted;%END IF;%RETURN affected;%'";
/** A definition of anonymise_approval_request in any spelling (OR REPLACE or not, schema-qualified, quoted or not). Run
 *  over collapsed, comment-stripped SQL, so a commented-out definition does not count and a reformat does not hide one. */
const DEFINES_ANONYMISE = /CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+(?:"?public"?\.)?"?anonymise_approval_request"?\s*\(/i;
/** A LIKE pattern (no escapes) as an anchored regex over the whole text: `%` any run, `_` any one character. */
function likeRe(pat: string): RegExp {
  const esc = (c: string): string => c.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  return new RegExp(`^${[...pat].map((c) => (c === "%" ? "[\\s\\S]*" : c === "_" ? "[\\s\\S]" : esc(c))).join("")}$`);
}

describe("199: files exist", () => {
  it("ships the up, the down and the verify sentinel", () => {
    expect(up).not.toBe("");
    expect(down).not.toBe("");
    expect(verify).not.toBe("");
  });
});

describe("199: anonymise_approval_request is 180's body plus exactly the reviewed edits (AC3)", () => {
  const before = seg(m180, ANON[0], ANON[1]);
  const after = seg(up, ANON[0], ANON[1]);

  it("applying the edit list to 180's body gives 199's body byte-for-byte", () => {
    expect(before).not.toBe("");
    expect(after).not.toBe("");
    expect(before).not.toBe(after);
    expect(applyEdits(before, ANONYMISE_EDITS)).toBe(after);
  });

  it("180 is the only earlier migration that defines anonymise_approval_request, so its body is the base 199 replaces", () => {
    const definers = readdirSync(MIG)
      .filter((f) => /^\d+_.*\.sql$/.test(f) && !f.endsWith(".down.sql") && Number.parseInt(f, 10) < 199)
      .filter((f) => DEFINES_ANONYMISE.test(collapseSql(readFileSync(path.join(MIG, f), "utf8"))))
      .sort();
    expect(definers).toEqual(["180_approval_request.sql"]);
  });

  it("180's GET DIAGNOSTICS affected is gone (a leftover one would count the SELECT's single row)", () => {
    expect(after).not.toContain("GET DIAGNOSTICS affected");
    expect(after).toContain("GET DIAGNOSTICS deleted = ROW_COUNT;");
  });

  it("keeps the substrings verify/180 checks on every release, and never names legal_acceptance (verify/184)", () => {
    const body = flat(after);
    expect(body).toContain("DELETE FROM public.approval_request WHERE workspace_id = p_user_id");
    expect(body).toContain("NOT EXISTS (SELECT 1 FROM public.workspace_members WHERE workspace_id = p_user_id)");
    expect(body).toContain("app.approval_erase");
    expect(body).not.toContain("legal_acceptance");
  });

  it("the overlap comes from the scrub's RETURNING and is subtracted only inside the memberless branch", () => {
    const body = flat(after);
    expect(body).toContain("RETURNING workspace_id ) SELECT count(*), count(*) FILTER (WHERE workspace_id = p_user_id) INTO affected, v_overlap FROM scrubbed;");
    const memberless = body.indexOf("IF NOT EXISTS (SELECT 1 FROM public.workspace_members WHERE workspace_id = p_user_id) THEN");
    const subtract = body.indexOf("RETURN affected - v_overlap + deleted;");
    const endIf = body.indexOf("END IF; RETURN affected; END;");
    expect(memberless).toBeGreaterThan(0);
    expect(subtract).toBeGreaterThan(memberless);
    expect(endIf).toBeGreaterThan(subtract);
    expect(body).not.toContain("affected + deleted");
  });
});

describe("199 up: shape (AC2)", () => {
  const f = flat(up);

  it("the first statement sets the 5 s lock_timeout, before the first CREATE; no top-level BEGIN/COMMIT", () => {
    expect(f.startsWith("SET LOCAL lock_timeout = '5s';")).toBe(true);
    expect(f.indexOf("SET LOCAL lock_timeout = '5s';")).toBeLessThan(f.indexOf("CREATE "));
    expect(topLevelTxControl(up)).toEqual([]);
    expect(topLevelTxControl(up.replace("SET LOCAL lock_timeout = '5s';", "SET LOCAL lock_timeout = '5s';\nCOMMIT;"))).toEqual(["COMMIT;"]);
  });

  it("checks 180 is applied before replacing the function", () => {
    expect(f).toContain("to_regprocedure('public.anonymise_approval_request(uuid)') IS NULL");
    expect(f).toContain("RAISE EXCEPTION 'Precondition failed: migration 180");
    expect(f.indexOf("Precondition failed")).toBeLessThan(f.indexOf("CREATE OR REPLACE FUNCTION"));
  });

  it("replaces anonymise_approval_request only, with its signature, return type, definer and search_path", () => {
    const creates = [...f.matchAll(/CREATE (?:OR REPLACE )?FUNCTION ([\w.]+\([^)]*\))/g)].map((m) => m[1]);
    expect(creates).toEqual(["public.anonymise_approval_request(p_user_id uuid)"]);
    expect(f).toContain("CREATE OR REPLACE FUNCTION public.anonymise_approval_request(p_user_id uuid) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$");
  });

  it("restates 180's REVOKE and GRANT", () => {
    expect(f).toContain("REVOKE ALL ON FUNCTION public.anonymise_approval_request(uuid) FROM PUBLIC, anon, authenticated, service_role;");
    expect(f).toContain("GRANT EXECUTE ON FUNCTION public.anonymise_approval_request(uuid) TO service_role;");
    expect(f.split("GRANT EXECUTE ON FUNCTION").length - 1).toBe(1);
  });

  it("leaves the inbox settle helper alone (CLO H9, CTO H10), points to the rollback section, and has no carriage return", () => {
    // The anonymise body CALLS the helper (180 does); neither file may define, alter or grant it.
    for (const sql of [up, down]) expect(flat(sql)).not.toMatch(/FUNCTION public\.approval_request_inbox_settle/);
    for (const sql of [up, down, verify]) expect(sql).not.toContain("\r");
    for (const sql of [up, down]) expect(sql).toContain(ROLLBACK_HEADING);
  });

  it("the rollback doc carries the section every approval down points to, and the 189 and 198 downs point to it", () => {
    const doc = readIf(path.join(__dirname, "../../docs/migration-rollback.md"));
    expect(doc).toMatch(/^## Approval-request migrations \(180, 189, 198, 199\)$/m);
    for (const f of ["189_approval_request_credential_vend.down.sql", "198_approval_request_vend_surfaces.down.sql"]) {
      expect(readIf(path.join(MIG, f))).toContain(`section "${ROLLBACK_HEADING}"`);
    }
  });
});

describe("199 down: restores 180's body verbatim in one transaction (AC3)", () => {
  const f = flat(down);

  it("carries 180's anonymise_approval_request byte-for-byte", () => {
    const body = seg(m180, ANON[0], ANON[1]);
    expect(body).not.toBe("");
    expect(down).toContain(body);
  });

  it("BEGIN first, lock_timeout next, COMMIT last, nothing else at top level; an APPLY WITH line", () => {
    expect(f.startsWith("BEGIN; SET LOCAL lock_timeout = '5s';")).toBe(true);
    expect(f.endsWith("COMMIT;")).toBe(true);
    expect(topLevelTxControl(down)).toEqual(["BEGIN;", "COMMIT;"]);
    expect(down).toContain("-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f 199_approval_request_anonymise_count.down.sql");
  });

  it("defines no other function and restates the REVOKE/GRANT", () => {
    const creates = [...f.matchAll(/CREATE (?:OR REPLACE )?FUNCTION ([\w.]+)\(/g)].map((m) => m[1]);
    expect(creates).toEqual(["public.anonymise_approval_request"]);
    expect(f).toContain("REVOKE ALL ON FUNCTION public.anonymise_approval_request(uuid) FROM PUBLIC, anon, authenticated, service_role;");
    expect(f).toContain("GRANT EXECUTE ON FUNCTION public.anonymise_approval_request(uuid) TO service_role;");
  });
});

describe("verify/199", () => {
  const v = flat(verify);

  it("two rows: presence through to_regprocedure, and the fix in the live prosrc", () => {
    expect(v.split("THEN 0 ELSE 1 END::int").length - 1).toBe(2);
    expect(v).toContain("'anonymise_approval_request_exists'");
    expect(v).toContain("to_regprocedure('public.anonymise_approval_request(uuid)') IS NOT NULL");
    expect(v).toContain("'anonymise_approval_request_counts_distinct_rows'");
    // Through the closing THEN 0 ELSE 1: an `OR true` or another function's prosrc cannot satisfy the row.
    expect(v).toContain(
      `CASE WHEN (SELECT prosrc LIKE ${ORDERED_LIKE} AND prosrc NOT LIKE '%affected + deleted%' FROM pg_proc ` +
        "WHERE oid = to_regprocedure('public.anonymise_approval_request(uuid)')) THEN 0 ELSE 1 END::int",
    );
    expect(v.split("prosrc LIKE").length - 1).toBe(1);
    // The pattern matches 199's body as written (prosrc is the text between the dollar quotes) and not 180's.
    const body = (sql: string): string => seg(sql, ANON[0], "$$;").split("AS $$")[1] ?? "";
    expect(body(up)).not.toBe("");
    expect(body(m180)).not.toBe("");
    expect(body(up)).toMatch(likeRe(ORDERED_LIKE.slice(1, -1)));
    expect(body(m180)).not.toMatch(likeRe(ORDERED_LIKE.slice(1, -1)));
    expect(v).not.toMatch(/'public\.anonymise_approval_request\(uuid\)'::regprocedure/);
  });
});
