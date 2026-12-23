import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";

const DIR = path.join(__dirname, "../../supabase/migrations");
const UP = path.join(DIR, "210_opencode_binding_provenance.sql");
const DOWN = path.join(DIR, "210_opencode_binding_provenance.down.sql");
const VERIFY = path.join(
  __dirname,
  "../../supabase/verify/210_opencode_binding_provenance.sql",
);

const read = (p: string): string =>
  existsSync(p) ? readFileSync(p, "utf8") : "";
const stripComments = (s: string): string =>
  s.replace(/\/\*[\s\S]*?\*\//g, "").replace(/--[^\n]*/g, "");

const raw = read(UP);
const up = stripComments(raw);
const down = stripComments(read(DOWN));
const verify = stripComments(read(VERIFY));

describe("migration 210_opencode_binding_provenance (W07/W19/W44)", () => {
  it("ships paired up, down, and verify SQL files", () => {
    expect(existsSync(UP)).toBe(true);
    expect(existsSync(DOWN)).toBe(true);
    expect(existsSync(VERIFY)).toBe(true);
  });

  it("adds nullable binding columns and service-role-only bind_agent_engine_run_v2 preserving mig 141 guard and legacy RPCs", () => {
    expect(up).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(up).toMatch(/ALTER\s+TABLE\s+public\.agent_engine_runs/i);
    expect(up).toMatch(/ADD\s+COLUMN\s+IF\s+NOT\s+EXISTS\s+binding\s+jsonb/i);
    expect(up).toMatch(/ADD\s+COLUMN\s+IF\s+NOT\s+EXISTS\s+binding_schema_version\s+text/i);
    expect(up).toMatch(/ADD\s+COLUMN\s+IF\s+NOT\s+EXISTS\s+binding_digest\s+text/i);
    expect(up).toMatch(/ADD\s+COLUMN\s+IF\s+NOT\s+EXISTS\s+residency_policy_id\s+uuid/i);
    expect(up).toMatch(/ADD\s+COLUMN\s+IF\s+NOT\s+EXISTS\s+authorization_grant_id\s+uuid/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.bind_agent_engine_run_v2\s*\(/i);
    expect(up).toMatch(/set_config\(\s*'soleur\.engine_binding_rpc'\s*,\s*'1'\s*,\s*true\s*\)/i);
    expect(up).toMatch(/set_config\(\s*'soleur\.engine_binding_rpc'\s*,\s*''\s*,\s*true\s*\)/i);
    expect(up).toMatch(/FROM\s+public\.opencode_residency_policies[\s\S]*?AND\s+is_active\s*=\s*true/i);
    expect(up).toMatch(/FROM\s+public\.customer_authorization_grants[\s\S]*?AND\s+status\s*=\s*'ACTIVE'[\s\S]*?AND\s+grant_scope\s*=\s*'inference'[\s\S]*?AND\s+expires_at\s*>\s*now\(\)[\s\S]*?AND\s+actor_user_id\s*=\s*p_created_by/i);
    // Must NOT drop or replace legacy bind_agent_engine_run or append_agent_engine_event during expand phase
    expect(up).not.toMatch(/DROP\s+FUNCTION[^;]*\bbind_agent_engine_run\s*\(/i);
    expect(up).not.toMatch(/CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+public\.bind_agent_engine_run\s*\(/i);
    expect(up).not.toMatch(/CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+public\.append_agent_engine_event\s*\(/i);
  });

  it("adds projection columns, partial unique index, and service-role-only append_agent_engine_event_v2 with unique_violation replay handling", () => {
    expect(up).toMatch(/ALTER\s+TABLE\s+public\.agent_engine_events/i);
    expect(up).toMatch(/ADD\s+COLUMN\s+IF\s+NOT\s+EXISTS\s+attempt_id\s+text/i);
    expect(up).toMatch(/ADD\s+COLUMN\s+IF\s+NOT\s+EXISTS\s+reservation_id\s+uuid/i);
    expect(up).toMatch(/ADD\s+COLUMN\s+IF\s+NOT\s+EXISTS\s+usage_event_id\s+uuid/i);
    expect(up).toMatch(/ADD\s+COLUMN\s+IF\s+NOT\s+EXISTS\s+projection_schema_version\s+text/i);
    expect(up).toMatch(/ADD\s+COLUMN\s+IF\s+NOT\s+EXISTS\s+payload_sha256\s+text/i);
    expect(up).toMatch(/CREATE\s+UNIQUE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+agent_engine_events_projection_idempotency_uniq\s+ON\s+public\.agent_engine_events/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.append_agent_engine_event_v2\s*\(/i);
    expect(up).toMatch(/EXCEPTION\s+WHEN\s+unique_violation\s+THEN/i);
    expect(up).not.toMatch(/GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+public\.(?:bind_agent_engine_run_v2|append_agent_engine_event_v2)\b[^;]*\bauthenticated\b/i);
    expect(up).toMatch(/GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+public\.bind_agent_engine_run_v2\b[^;]*\bservice_role\b/i);
    expect(up).toMatch(/GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+public\.append_agent_engine_event_v2\b[^;]*\bservice_role\b/i);
    expect(up).toMatch(/IF\s+auth\.uid\(\)\s+IS\s+NOT\s+NULL\s+THEN/i);
    expect(raw).toMatch(/--\s*LAWFUL_BASIS:/i);
  });

  it("uses idempotent down migration (information_schema pre-check + child-before-parent lock) and verify sentinel checking service-role-only v2 RPCs", () => {
    expect(down).toMatch(/210 down refused/i);
    expect(down).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(down).toMatch(/FROM\s+information_schema\.columns/i);
    expect(down).toMatch(/EXECUTE\s+'SELECT\s+count\(\*\)\s+FROM\s+public\.agent_engine_events/i);
    const eventsLockIdx = down.search(/LOCK\s+TABLE\s+public\.agent_engine_events\s+IN\s+ACCESS\s+EXCLUSIVE\s+MODE/i);
    const runsLockIdx = down.search(/LOCK\s+TABLE\s+public\.agent_engine_runs\s+IN\s+ACCESS\s+EXCLUSIVE\s+MODE/i);
    expect(eventsLockIdx).toBeGreaterThan(-1);
    expect(runsLockIdx).toBeGreaterThan(eventsLockIdx);
    expect(verify).not.toContain('"');
    expect(verify).toMatch(/'bind_agent_engine_run_v2'/i);
    expect(verify).toMatch(/'append_agent_engine_event_v2'/i);
    expect(verify).toMatch(/NOT\s+has_function_privilege\(\s*'authenticated'\s*,\s*p\.oid\s*,\s*'EXECUTE'\s*\)/i);
    expect(verify).toMatch(/has_function_privilege\(\s*'service_role'\s*,\s*p\.oid\s*,\s*'EXECUTE'\s*\)/i);
  });
});
