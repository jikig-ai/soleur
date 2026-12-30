import { describe, expect, it } from "vitest";
import { readdirSync, readFileSync } from "node:fs";
import { createHash } from "node:crypto";
import path from "node:path";
import { collapseSql, flat, topLevelTxControl } from "../helpers/sql-lex";
import { LIST_FIRST_EDITS } from "./216-body-edits";
import { applyEdits, seg } from "./body-edit-helpers";

// Shape test for 216_credential_broker_b1_admission_list_first.sql, its down and its verify sentinel (#13946, #11637; plan
// Guard 1). Offline: that an unlisted workspace's members are not read is proven on a live database by
// test/rls-fuzz/credential-broker-b1-b11.integration.test.ts; this file pins the TEXT. 216 replaces
// check_credential_broker_b1_admission and nothing else: it must be 203's function plus exactly the reviewed edit in
// 216-body-edits.ts, and its down must restore 203's body (not 202's).

const MIG = path.join(__dirname, "../../supabase/migrations");
const NAME = "216_credential_broker_b1_admission_list_first";
const m203 = readFileSync(path.join(MIG, "203_credential_broker_b1_admission_stable_cte.sql"), "utf8");
const up = readFileSync(path.join(MIG, `${NAME}.sql`), "utf8");
const down = readFileSync(path.join(MIG, `${NAME}.down.sql`), "utf8");
const verify = readFileSync(path.join(__dirname, `../../supabase/verify/${NAME}.sql`), "utf8");

const FN = "public.check_credential_broker_b1_admission";
const SIG = `${FN}(uuid, uuid, text[], text)`;
const REPLACE = `CREATE OR REPLACE FUNCTION ${FN}(`;
const END = `GRANT EXECUTE ON FUNCTION ${FN}(uuid, uuid, text[], text)\n  TO service_role;`;
const before = seg(m203, REPLACE, END);
const after = seg(up, REPLACE, END);
const ROLLBACK_HEADING = "Credential-broker list check (216)";
/** A definition of the function in any spelling, over collapsed, comment-stripped SQL. */
const DEFINES_CHECK = /CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+(?:"?public"?\.)?"?check_credential_broker_b1_admission"?\s*\(/i;
const functionsDefined = (sql: string): string[] => [...flat(sql).matchAll(/CREATE (?:OR REPLACE )?FUNCTION ([\w.]+)\s*\(/g)].map((m) => m[1]);
/** What Postgres stores as prosrc: everything between the two `$$` of the function. */
const bodyOf = (fn: string): string => fn.split("$$")[1] ?? "";
const md5 = (s: string): string => createHash("md5").update(s, "utf8").digest("hex");

describe("216: check_credential_broker_b1_admission is 203's plus exactly the reviewed edit", () => {
  it("applying the edit list to 203's function gives 216's byte-for-byte", () => {
    expect(before).not.toBe("");
    expect(after).not.toBe("");
    expect(applyEdits(before, LIST_FIRST_EDITS)).toBe(after);
  });

  it("an unlisted change to 216's function is RED (the comparison is not vacuous)", () => {
    const drifted = after.replace("  STABLE\n", "");
    expect(drifted).not.toBe(after);
    expect(applyEdits(before, LIST_FIRST_EDITS)).not.toBe(drifted);
  });

  it("202 and 203 are the only earlier migrations that define it, so 203's body is the base 216 replaces", () => {
    const definers = readdirSync(MIG)
      .filter((f) => /^\d+_.*\.sql$/.test(f) && !f.endsWith(".down.sql") && Number.parseInt(f, 10) < 216)
      .filter((f) => DEFINES_CHECK.test(collapseSql(readFileSync(path.join(MIG, f), "utf8"))))
      .sort();
    expect(definers).toEqual([
      "202_credential_broker_b1_b11_stores.sql",
      "203_credential_broker_b1_admission_stable_cte.sql",
    ]);
  });
});

describe("216 up: shape", () => {
  const f = flat(up);

  it("the first statement sets the 5 s lock_timeout; no top-level BEGIN/COMMIT", () => {
    expect(f.startsWith("SET LOCAL lock_timeout = '5s';")).toBe(true);
    expect(topLevelTxControl(up)).toEqual([]);
  });

  it("checks the function and its four tables are there before replacing the function", () => {
    const guard = f.slice(0, f.indexOf("CREATE OR REPLACE FUNCTION"));
    expect(guard).toContain("RAISE EXCEPTION 'Precondition failed: migration 202 (");
    expect(guard).toContain(`to_regprocedure('${SIG}') IS NULL THEN`);
    for (const table of ["credential_broker_b1_workspaces", "credential_broker_b1_personnel", "credential_broker_b11_notices", "workspace_members"]) {
      expect(guard).toContain(`to_regclass('public.${table}') IS NULL`);
    }
  });

  it("replaces this function only: STABLE, definer rights, pinned search_path, and 203's REVOKE and GRANT", () => {
    expect(functionsDefined(up)).toEqual([FN]);
    const header = flat(after).slice(0, flat(after).indexOf("AS $$"));
    expect(header).toContain("LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp");
    expect(f).toContain(`REVOKE ALL ON FUNCTION ${SIG} FROM PUBLIC, anon, authenticated, service_role;`);
    expect(f.endsWith(`GRANT EXECUTE ON FUNCTION ${SIG} TO service_role;`)).toBe(true);
    expect(f.split("GRANT ").length - 1).toBe(1);
  });

  it("up, down and verify name the rollback section, and no file carries a carriage return", () => {
    for (const sql of [up, down, verify]) {
      expect(sql).toContain(`"${ROLLBACK_HEADING}"`);
      expect(sql).not.toContain("\r");
    }
  });
});

describe("216 down: restores 203's body in one transaction", () => {
  const f = flat(down);

  it("carries 203's function byte-for-byte and defines nothing else", () => {
    expect(before).not.toBe("");
    expect(seg(down, REPLACE, END)).toBe(before);
    expect(functionsDefined(down)).toEqual([FN]);
  });

  it("refuses first unless the whole live body is 216's, or already 203's", () => {
    const refusal = f.indexOf(
      `IF NOT EXISTS ( SELECT 1 FROM pg_proc WHERE oid = to_regprocedure('${SIG}') AND md5(prosrc) IN ('${md5(bodyOf(after))}', '${md5(bodyOf(before))}') ) THEN RAISE EXCEPTION '216 down refused:`,
    );
    expect(refusal).toBeGreaterThan(0);
    expect(refusal).toBeLessThan(f.indexOf("CREATE OR REPLACE FUNCTION"));
    expect(md5(bodyOf(after))).not.toBe(md5(bodyOf(before)));
  });

  it("BEGIN first, lock_timeout next, COMMIT last, nothing else at top level; an APPLY WITH line", () => {
    expect(f.startsWith("BEGIN; SET LOCAL lock_timeout = '5s';")).toBe(true);
    expect(f.endsWith("COMMIT;")).toBe(true);
    expect(topLevelTxControl(down)).toEqual(["BEGIN;", "COMMIT;"]);
    expect(down).toContain(`-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f ${NAME}.down.sql`);
  });
});

describe("verify/216", () => {
  /** The start of the live body that the second row looks for. */
  const fragment = verify.split("$frag$")[1] ?? "";
  const LIST_CHECK = fragment.slice(fragment.indexOf("  IF NOT EXISTS ("), fragment.indexOf("  -- Steps 1-4"));

  it("four rows: STABLE, the start of the live body, the whole live body, and owner and grants", () => {
    // Through each closing THEN 0 ELSE 1: an `OR true` or another function's prosrc cannot satisfy a row.
    expect(flat(verify.replace(fragment, () => ""))).toBe(
      `SELECT 'b1_admission_is_stable' AS check_name, CASE WHEN (SELECT provolatile = 's' FROM pg_proc WHERE oid = to_regprocedure('${SIG}')) THEN 0 ELSE 1 END::int AS bad ` +
        `UNION ALL SELECT 'b1_admission_checks_the_list_before_any_member_read', CASE WHEN (SELECT starts_with(prosrc, $frag$$frag$) FROM pg_proc WHERE oid = to_regprocedure('${SIG}')) THEN 0 ELSE 1 END::int ` +
        `UNION ALL SELECT 'b1_admission_body_is_216', CASE WHEN (SELECT md5(prosrc) = '${md5(bodyOf(after))}' FROM pg_proc WHERE oid = to_regprocedure('${SIG}')) THEN 0 ELSE 1 END::int ` +
        `UNION ALL SELECT 'b1_admission_owner_bypasses_rls_and_only_service_role_may_execute', CASE WHEN EXISTS (SELECT 1 FROM pg_proc p JOIN pg_roles r ON r.oid = p.proowner WHERE p.oid = to_regprocedure('${SIG}') AND (r.rolbypassrls OR r.rolsuper) AND p.proacl IS NOT NULL AND NOT EXISTS (SELECT 1 FROM aclexplode(p.proacl) a WHERE a.grantee NOT IN (p.proowner, 'service_role'::regrole))) THEN 0 ELSE 1 END::int;`,
    );
  });

  it("216's body starts with the fragment, 203's does not, and the fragment ends where 203's statement begins", () => {
    expect(bodyOf(after).startsWith(fragment)).toBe(true);
    expect(bodyOf(before).startsWith(fragment)).toBe(false);
    expect(fragment.startsWith("\nDECLARE\n")).toBe(true);
    expect(fragment.endsWith("  WITH ws AS (")).toBe(true);
    expect(LIST_CHECK).toMatch(/^ {2}IF NOT EXISTS \([\s\S]*END IF;\n\n$/);
    // Before the fragment ends, only the list is read.
    expect([...fragment.matchAll(/\bFROM\s+([\w.]+)/g)].map((m) => m[1])).toEqual(["public.credential_broker_b1_workspaces"]);
  });

  const body = bodyOf(after);
  const READ_MEMBERS = "  PERFORM 1 FROM public.workspace_members m WHERE m.workspace_id = p_workspace_id;\n";
  it.each([
    ["the check behind the statement that reads the members", body.replace(LIST_CHECK, () => "").replace("  IF NOT v_ws_listed", () => `${LIST_CHECK}  IF NOT v_ws_listed`)],
    ["the check commented out", body.replace(LIST_CHECK, () => LIST_CHECK.replace(/^(?=.)/gm, "-- "))],
    ["EXISTS for NOT EXISTS", body.replace("IF NOT EXISTS (", "IF EXISTS (")],
    ["a member read in front of the check", body.replace("  IF NOT EXISTS (", () => `${READ_MEMBERS}  IF NOT EXISTS (`)],
    ["a member read in a DECLARE initialiser", body.replace("v_member_count bigint := 0;", "v_member_count bigint := (SELECT count(*) FROM public.workspace_members);")],
  ])("a live body with %s is bad", (_n, wrong) => {
    expect(wrong).not.toBe(body);
    expect(wrong.startsWith(fragment)).toBe(false);
  });
});
