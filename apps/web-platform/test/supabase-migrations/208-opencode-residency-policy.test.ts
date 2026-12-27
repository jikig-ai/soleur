import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";

const DIR = path.join(__dirname, "../../supabase/migrations");
const UP = path.join(DIR, "208_opencode_residency_policy.sql");
const DOWN = path.join(DIR, "208_opencode_residency_policy.down.sql");
const VERIFY = path.join(
  __dirname,
  "../../supabase/verify/208_opencode_residency_policy.sql",
);

const read = (p: string): string =>
  existsSync(p) ? readFileSync(p, "utf8") : "";
const stripComments = (s: string): string =>
  s.replace(/\/\*[\s\S]*?\*\//g, "").replace(/--[^\n]*/g, "");

const raw = read(UP);
const up = stripComments(raw);
const down = stripComments(read(DOWN));
const verify = stripComments(read(VERIFY));

describe("migration 208_opencode_residency_policy (W11/W44)", () => {
  it("ships paired up, down, and verify SQL files", () => {
    expect(existsSync(UP)).toBe(true);
    expect(existsSync(DOWN)).toBe(true);
    expect(existsSync(VERIFY)).toBe(true);
  });

  it("enforces fail-closed default eu_eligible = false, NON_EU check, owner guard, partial user-FK indexes, and append-only events", () => {
    expect(up).not.toMatch(/^\s*BEGIN\s*;/im);
    expect(up).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(up).toMatch(/CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.opencode_residency_policies\b/i);
    expect(up).toMatch(/CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.opencode_residency_events\b/i);
    expect(up).toMatch(/eu_eligible\s+boolean\s+NOT\s+NULL\s+DEFAULT\s+false/i);
    expect(up).toMatch(/CONSTRAINT\s+opencode_residency_policies_unknown_not_eu_chk\s+CHECK\s*\([\s\S]*?allowed_region\s*<>\s*'NON_EU'\s+OR\s+eu_eligible\s*=\s*false/i);
    expect(up).toMatch(/CREATE\s+UNIQUE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+opencode_residency_policies_one_active_uniq\s+ON\s+public\.opencode_residency_policies/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+opencode_residency_policies_updated_by_idx\s+ON\s+public\.opencode_residency_policies\s*\(\s*updated_by\s*\)\s+WHERE\s+updated_by\s+IS\s+NOT\s+NULL/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+opencode_residency_events_actor_user_idx\s+ON\s+public\.opencode_residency_events\s*\(\s*actor_user_id\s*\)\s+WHERE\s+actor_user_id\s+IS\s+NOT\s+NULL/i);
    expect(up).toMatch(/old_payload_sha256\s+text\s+NULL/i);
    expect(up).toMatch(/new_payload_sha256\s+text\s+NOT\s+NULL/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.upsert_opencode_residency_policy\s*\(/i);
    expect(up).toMatch(/public\.is_workspace_owner\s*\(\s*p_workspace_id\s*,\s*p_actor_user_id\s*\)/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.anonymise_opencode_residency_policy\s*\(/i);
    expect(up).toMatch(/CREATE\s+TRIGGER\s+opencode_residency_events_worm/i);
    expect(raw).toMatch(/--\s*LAWFUL_BASIS:/i);
  });

  it("enables RLS (never FORCE), denies direct client access, guards down DROP TRIGGER, and verifies service-role-only RPCs", () => {
    expect(up).toMatch(
      /ALTER\s+TABLE\s+public\.opencode_residency_policies\s+ENABLE\s+ROW\s+LEVEL\s+SECURITY/i,
    );
    expect(up).toMatch(
      /ALTER\s+TABLE\s+public\.opencode_residency_events\s+ENABLE\s+ROW\s+LEVEL\s+SECURITY/i,
    );
    expect(up).not.toMatch(/\bFORCE\s+ROW\s+LEVEL\s+SECURITY\b/i);
    expect(down).toMatch(/208 down refused/i);
    expect(down).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(down).toMatch(/IF\s+to_regclass\(\s*'public\.opencode_residency_events'\s*\)\s+IS\s+NOT\s+NULL\s+THEN[\s\S]*?DROP\s+TRIGGER\s+IF\s+EXISTS\s+opencode_residency_events_worm\s+ON\s+public\.opencode_residency_events/i);
    expect(verify).not.toContain('"');
    expect(verify).toMatch(/to_regclass\(\s*'public\.opencode_residency_policies'\s*\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/to_regclass\(\s*'public\.opencode_residency_events'\s*\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/NOT\s+has_function_privilege\(\s*'authenticated'\s*,\s*p\.oid\s*,\s*'EXECUTE'\s*\)/i);
  });
});
