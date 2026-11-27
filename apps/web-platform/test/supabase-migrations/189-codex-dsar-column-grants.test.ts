import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { API_ROLES, TABLE_VERBS, parseSnapshotGrants, TABLE_GRANT_REGISTRY } from "../rls-fuzz/table-grants";

const root = path.resolve(__dirname, "../..");
const migration = path.join(root, "supabase/migrations/189_codex_dsar_column_grants.sql");
const verification = path.join(root, "supabase/verify/189_codex_dsar_column_grants.sql");
const executable = (text: string) => text.replace(/\/\*[\s\S]*?\*\//g, "").replace(/--[^\n]*/g, "");

describe("Codex DSAR column-grant correction", () => {
  it("grants exactly the registered service-role projection, with no table-level grants", () => {
    expect(existsSync(migration)).toBe(true);
    if (!existsSync(migration)) return;
    const sql = executable(readFileSync(migration, "utf8"));
    const parsed = parseSnapshotGrants(sql);
    expect([...parsed.keys()].sort()).toEqual(["agent_engine_attempts", "agent_engine_recovery_checkpoints"]);
    for (const [relation, actual] of parsed) {
      const expected = TABLE_GRANT_REGISTRY.get(relation);
      if (expected?.kind !== "EXPOSED") throw new Error("missing registry projection");
      expect(actual).toEqual(expected.grants);
      expect(actual.privileges.size).toBe(0);
    }
    expect(sql).not.toMatch(/^\s*(?:BEGIN|COMMIT)\s*;/im);
  });

  it("keeps the verifier's role and table-verb universes paired with the RLS gate", () => {
    expect(existsSync(verification)).toBe(true);
    if (!existsSync(verification)) return;
    const sql = executable(readFileSync(verification, "utf8"));
    // Each CTE is terminated by its next identifier; individual VALUES tuples
    // contain their own ')' and cannot bound the entire role/verb universe.
    const roleCte = sql.match(/roles\(role_name\)\s+AS\s*\(\s*VALUES([\s\S]*?)\)\s*,\s*table_verbs/i)?.[1] ?? "";
    const verbCte = sql.match(/table_verbs\(verb\)\s+AS\s*\(\s*VALUES([\s\S]*?)\)\s*,\s*column_verbs/i)?.[1] ?? "";
    const values = (body: string) => [...body.matchAll(/\('([A-Za-z_]+)'\)/g)].map((match) => match[1]);
    expect(values(roleCte)).toEqual([...API_ROLES]);
    expect(values(verbCte)).toEqual([...TABLE_VERBS]);
  });
});
