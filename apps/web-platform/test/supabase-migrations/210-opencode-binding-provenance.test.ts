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

  it("adds nullable binding columns and bind_agent_engine_run_v2 preserving mig 141 guard and old bind_agent_engine_run", () => {
    expect(up).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(up).toMatch(/ALTER\s+TABLE\s+public\.agent_engine_runs/i);
    expect(up).toMatch(/ADD\s+COLUMN\s+IF\s+NOT\s+EXISTS\s+binding\s+jsonb/i);
    expect(up).toMatch(/ADD\s+COLUMN\s+IF\s+NOT\s+EXISTS\s+binding_digest\s+text/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.bind_agent_engine_run_v2\b/i);
    expect(up).toMatch(/set_config\(\s*'soleur\.engine_binding_rpc'\s*,\s*'1'\s*,\s*true\s*\)/i);
    // Must NOT drop or replace legacy bind_agent_engine_run or append_agent_engine_event during expand phase
    expect(up).not.toMatch(/DROP\s+FUNCTION[^;]*\bbind_agent_engine_run\s*\(/i);
    expect(up).not.toMatch(/CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+public\.bind_agent_engine_run\s*\(/i);
    expect(up).not.toMatch(/CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+public\.append_agent_engine_event\s*\(/i);
  });

  it("adds projection columns, partial unique index, and coexisting append_agent_engine_event_v2", () => {
    expect(up).toMatch(/ALTER\s+TABLE\s+public\.agent_engine_events/i);
    expect(up).toMatch(/attempt_id/i);
    expect(up).toMatch(/reservation_id/i);
    expect(up).toMatch(/usage_event_id/i);
    expect(up).toMatch(/projection_schema_version/i);
    expect(up).toMatch(/payload_sha256/i);
    expect(up).toMatch(/agent_engine_events_projection_idempotency_uniq/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.append_agent_engine_event_v2\b/i);
    expect(raw).toMatch(/--\s*LAWFUL_BASIS:/i);
  });

  it("refuses down migration when v2 bindings or projection rows exist and provides verify sentinel", () => {
    expect(down).toMatch(/210 down refused/i);
    expect(down).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(verify).toMatch(/bind_agent_engine_run_v2/);
    expect(verify).toMatch(/append_agent_engine_event_v2/);
  });
});
