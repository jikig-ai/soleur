import { describe, expect, it } from "vitest";
import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { collapseSql, flat, topLevelTxControl } from "../helpers/sql-lex";
import { MERGE_DECIDE_EDITS, MERGE_GUARD_EDITS } from "./217-body-edits";
import { applyEdits, seg } from "./body-edit-helpers";

// Shape test for 217_approval_request_merge.sql, its down and its verify sentinel (#14893 Phase 3). Offline: the behaviour is
// proven on a live database by test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts; this file pins the TEXT. That
// the admitted names equal the live approval set is the parity test of 189-approval-request-credential-vend.test.ts.

const MIG = path.join(__dirname, "../../supabase/migrations");
const NAME = "217_approval_request_merge";
const m198 = readFileSync(path.join(MIG, "198_approval_request_vend_surfaces.sql"), "utf8");
const up = readFileSync(path.join(MIG, `${NAME}.sql`), "utf8");
const down = readFileSync(path.join(MIG, `${NAME}.down.sql`), "utf8");
const verify = readFileSync(path.join(__dirname, `../../supabase/verify/${NAME}.sql`), "utf8");

const VEND = "'mcp__soleur_platform__credential_vend'";
const MERGE = "'mcp__soleur_platform__github_merge_pull_request'";
const GUARD = ["CREATE OR REPLACE FUNCTION public.approval_request_guard()", "$fn$;"] as const;
const DECIDE_END = "GRANT EXECUTE ON FUNCTION public.decide_approval(uuid, text, text)\n  TO authenticated;";
const CREATE = "CREATE FUNCTION public.decide_approval(";
const REPLACE = "CREATE OR REPLACE FUNCTION public.decide_approval(";
const guard198 = seg(m198, ...GUARD);
const decide198 = seg(m198, CREATE, DECIDE_END);
const SHOWN_HASH = "(shown_action_sha256 IS NOT NULL AND shown_action_sha256 = action_sha256)";
const functionsDefined = (sql: string): string[] => [...flat(sql).matchAll(/CREATE (?:OR REPLACE )?FUNCTION ([\w.]+)\s*\(/g)].map((m) => m[1]);
/** Every executable statement that changes a constraint, in order. */
const constraints = (sql: string): string[] => [...flat(sql).matchAll(/(DROP CONSTRAINT|ADD CONSTRAINT|VALIDATE CONSTRAINT) (\w+)/g)].map((m) => `${m[1]} ${m[2]}`);
const SWAP = ["approval_request_tool_name_check", "approval_request_vend_shown_hash_check"].flatMap((n) => [`DROP CONSTRAINT ${n}`, `ADD CONSTRAINT ${n}`, `VALIDATE CONSTRAINT ${n}`]);

describe("217: the replaced bodies are 198's plus exactly the reviewed edits", () => {
  it("approval_request_guard", () => {
    expect(guard198).not.toBe("");
    expect(applyEdits(guard198, MERGE_GUARD_EDITS)).toBe(seg(up, ...GUARD));
  });

  it("decide_approval, with its REVOKE and GRANT", () => {
    expect(decide198).not.toBe("");
    expect(applyEdits(decide198, MERGE_DECIDE_EDITS)).toBe(seg(up, REPLACE, DECIDE_END));
  });

  it("an unlisted change to a body is RED (the comparison is not vacuous)", () => {
    const drifted = up.replace("USING ERRCODE = 'AP409'", "USING ERRCODE = 'AP408'");
    expect(drifted).not.toBe(up);
    expect(applyEdits(decide198, MERGE_DECIDE_EDITS)).not.toBe(seg(drifted, REPLACE, DECIDE_END));
  });

  it("198 is the newest earlier migration that defines either function, so its bodies are the base 217 replaces", () => {
    for (const fn of ["approval_request_guard", "decide_approval"]) {
      const defines = new RegExp(`CREATE\\s+(?:OR\\s+REPLACE\\s+)?FUNCTION\\s+(?:"?public"?\\.)?"?${fn}"?\\s*\\(`, "i");
      const definers = readdirSync(MIG)
        .filter((f) => /^\d+_.*\.sql$/.test(f) && !f.endsWith(".down.sql") && Number.parseInt(f, 10) < 217)
        .filter((f) => defines.test(collapseSql(readFileSync(path.join(MIG, f), "utf8"))))
        .sort((a, b) => Number.parseInt(a, 10) - Number.parseInt(b, 10));
      expect(definers.at(-1), fn).toBe("198_approval_request_vend_surfaces.sql");
    }
  });
});

describe("217 up: shape", () => {
  const f = flat(up);

  it("the first statement sets the 5 s lock_timeout; no top-level BEGIN/COMMIT", () => {
    expect(f.startsWith("SET LOCAL lock_timeout = '5s';")).toBe(true);
    expect(topLevelTxControl(up)).toEqual([]);
  });

  it("checks that 189 and 198 are applied before it changes anything", () => {
    expect(f.indexOf("RAISE EXCEPTION 'Precondition failed: migrations 189 and 198")).toBeGreaterThan(0);
    expect(f.indexOf("Precondition failed")).toBeLessThan(f.indexOf("DROP CONSTRAINT"));
  });

  it("swaps the two CHECKs and replaces the two functions, and nothing else", () => {
    expect(constraints(up)).toEqual(SWAP);
    expect(functionsDefined(up)).toEqual(["public.approval_request_guard", "public.decide_approval"]);
    expect(f).not.toMatch(/\b(?:ADD|DROP) COLUMN\b|\bDROP FUNCTION\b|\bCREATE TABLE\b/);
  });

  it("an approved or consumed vend or merge row carries the shown hash, with the IS NOT NULL conjunct", () => {
    expect(f).toContain(
      `ADD CONSTRAINT approval_request_vend_shown_hash_check CHECK (tool_name NOT IN (${VEND}, ${MERGE}) OR status NOT IN ('approved', 'consumed') OR ${SHOWN_HASH}) NOT VALID;`,
    );
  });
});

describe("217 down: restores 189's and 198's text in one transaction", () => {
  const f = flat(down);

  it("carries 198's bodies, decide_approval with only its header changed", () => {
    expect(seg(down, ...GUARD)).toBe(guard198);
    expect(seg(down, REPLACE, DECIDE_END)).toBe(decide198.replace(CREATE, REPLACE));
    expect(functionsDefined(down)).toEqual(["public.approval_request_guard", "public.decide_approval"]);
  });

  it("restores 189's tool_name CHECK and 198's shown-hash CHECK word for word", () => {
    const m189 = flat(readFileSync(path.join(MIG, "189_approval_request_credential_vend.sql"), "utf8"));
    const names = seg(m189, "ADD CONSTRAINT approval_request_tool_name_check", "NOT VALID;");
    const shown = seg(flat(m198), "ADD CONSTRAINT approval_request_vend_shown_hash_check", "NOT VALID;");
    expect(names).not.toBe("");
    expect(shown).not.toBe("");
    expect(f).toContain(names);
    expect(f).toContain(shown);
    expect(constraints(down)).toEqual(SWAP);
  });

  it("refuses while a merge row exists, under the lock, before any change", () => {
    const lock = f.indexOf("LOCK TABLE public.approval_request IN ACCESS EXCLUSIVE MODE;");
    const refuse = f.indexOf("RAISE EXCEPTION '217 down refused: % approval_request row(s)");
    expect(lock).toBeGreaterThan(0);
    expect(f).toContain(`WHERE tool_name = ${MERGE}; IF v_merge > 0 THEN`);
    expect(refuse).toBeGreaterThan(lock);
    expect(f.indexOf("DROP CONSTRAINT")).toBeGreaterThan(refuse);
  });

  it("BEGIN first, lock_timeout next, COMMIT last, nothing else at top level; an APPLY WITH line; no carriage return", () => {
    expect(f.startsWith("BEGIN; SET LOCAL lock_timeout = '5s';")).toBe(true);
    expect(f.endsWith("COMMIT;")).toBe(true);
    expect(topLevelTxControl(down)).toEqual(["BEGIN;", "COMMIT;"]);
    expect(down).toContain(`-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f ${NAME}.down.sql`);
    for (const sql of [up, down, verify]) expect(sql).not.toContain("\r");
  });
});

describe("verify/217", () => {
  it("four rows, each 0 only when it holds", () => {
    const v = flat(verify);
    expect(v.split("THEN 0 ELSE 1 END::int").length - 1).toBe(4);
    expect(v).not.toContain("THEN 1 ELSE 0");
  });

  it("the texts it looks for in the live bodies are in 217's and not in 198's", () => {
    // `''` inside the LIKE literals is one quote; each `%…%` piece must stand in the body.
    const pieces = [...verify.matchAll(/prosrc LIKE '((?:[^']|'')*)'/g)].flatMap((m) => m[1].replaceAll("''", "'").split("%").filter(Boolean));
    expect(pieces).toHaveLength(3);
    const [guardText, decideText, code] = pieces;
    expect(seg(up, ...GUARD)).toContain(guardText);
    expect(seg(up, REPLACE, DECIDE_END)).toContain(decideText);
    expect(code).toBe("AP409");
    expect(m198).not.toContain(guardText);
    expect(m198).not.toContain(decideText);
  });
});
