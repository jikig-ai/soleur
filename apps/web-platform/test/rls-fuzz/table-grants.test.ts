import { describe, expect, it } from "vitest";
import {
  exposed,
  hasRegisteredPrivileges,
  TABLE_GRANT_REGISTRY,
  type GrantSet,
} from "./table-grants";

function grants(entry: ReturnType<typeof exposed>): GrantSet {
  if (entry.kind !== "EXPOSED") throw new Error("expected exposed entry");
  return entry.grants;
}

describe("api-role grant registry", () => {
  it("accepts a column-only privilege as nonempty", () => {
    const entry = exposed({}, { columns: { service_role: { id: ["SELECT"] } } });
    expect(hasRegisteredPrivileges(grants(entry))).toBe(true);
  });

  it("accepts table and sequence privileges", () => {
    expect(hasRegisteredPrivileges(grants(exposed({ authenticated: ["SELECT"] })))).toBe(true);
    expect(hasRegisteredPrivileges(grants(exposed({ service_role: ["USAGE"] })))).toBe(true);
  });

  it("rejects empty maps and empty table or column sets", () => {
    for (const entry of [
      exposed({}),
      exposed({ service_role: [] }),
      exposed({}, { columns: { service_role: {} } }),
      exposed({}, { columns: { service_role: { id: [] } } }),
    ]) expect(hasRegisteredPrivileges(grants(entry))).toBe(false);
  });

  for (const [relation, columns] of [
    ["agent_engine_attempts", ["id", "run_id", "status", "created_at", "updated_at", "terminal_at", "accepted_at"]],
    ["agent_engine_recovery_checkpoints", ["run_id", "updated_at"]],
  ] as const) {
    it(`${relation} exposes only the DSAR service-role column projection`, () => {
      const entry = TABLE_GRANT_REGISTRY.get(relation);
      expect(entry?.kind).toBe("EXPOSED");
      if (entry?.kind !== "EXPOSED") throw new Error("missing grant classification");
      expect(entry.grants.privileges.size).toBe(0);
      expect([...entry.grants.columnPrivileges.keys()]).toEqual(["service_role"]);
      const actual = entry.grants.columnPrivileges.get("service_role")!;
      expect([...actual.keys()].sort()).toEqual([...columns].sort());
      for (const verbs of actual.values()) expect([...verbs]).toEqual(["SELECT"]);
      expect(actual.has("attempt_key")).toBe(false);
      expect(actual.has("checkpoint")).toBe(false);
      expect(hasRegisteredPrivileges(entry.grants)).toBe(true);
    });
  }

  it("classifies nonce issuances as INTERNAL with no direct data-api grants", () => {
    const entry = TABLE_GRANT_REGISTRY.get("codex_history_transfer_notice_issuances");
    expect(entry?.kind).toBe("INTERNAL");
    if (entry?.kind !== "INTERNAL") throw new Error("missing internal classification");
    expect(entry.reason.trim().length).toBeGreaterThan(0);
  });
});
