import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";

const DIR = path.join(__dirname, "../../supabase/migrations");
const UP = path.join(DIR, "211_opencode_request_cap_ledger.sql");
const DOWN = path.join(DIR, "211_opencode_request_cap_ledger.down.sql");
const VERIFY = path.join(
  __dirname,
  "../../supabase/verify/211_opencode_request_cap_ledger.sql",
);

const read = (p: string): string =>
  existsSync(p) ? readFileSync(p, "utf8") : "";
const stripComments = (s: string): string =>
  s.replace(/\/\*[\s\S]*?\*\//g, "").replace(/--[^\n]*/g, "");

const raw = read(UP);
const up = stripComments(raw);
const down = stripComments(read(DOWN));
const verify = stripComments(read(VERIFY));

describe("migration 211_opencode_request_cap_ledger (W09/W44)", () => {
  it("ships paired up, down, and verify SQL files", () => {
    expect(existsSync(UP)).toBe(true);
    expect(existsSync(DOWN)).toBe(true);
    expect(existsSync(VERIFY)).toBe(true);
  });

  it("references topological predecessors 207, 209, and 210 with real FKs and preconditions", () => {
    expect(up).toMatch(/to_regclass\(\s*'public\.api_key_versions'\s*\)/i);
    expect(up).toMatch(/to_regclass\(\s*'public\.customer_authorization_grants'\s*\)/i);
    expect(up).toMatch(/to_regclass\(\s*'public\.agent_engine_runs'\s*\)/i);
    expect(up).toMatch(/REFERENCES\s+public\.api_key_versions\s*\(\s*id\s*\)/i);
    expect(up).toMatch(/REFERENCES\s+public\.customer_authorization_grants\s*\(\s*id\s*\)/i);
    expect(up).toMatch(/REFERENCES\s+public\.agent_engine_runs\s*\(\s*id\s*\)/i);
  });

  it("creates default-zero budget policies, integer micro-USD cap reservations, WORM cap events, and sole financial usage events", () => {
    expect(up).toMatch(/CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.opencode_budget_policies/i);
    expect(up).toMatch(/monthly_cap_micro_usd\s+bigint\s+NOT\s+NULL\s+DEFAULT\s+0/i);
    expect(up).toMatch(/CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.opencode_cap_reservations/i);
    expect(up).toMatch(/UNKNOWN_EXPOSURE/);
    expect(up).toMatch(/CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.opencode_cap_events/i);
    expect(up).toMatch(/CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.opencode_usage_events/i);
    expect(up).toMatch(/CREATE\s+TRIGGER\s+opencode_cap_events_worm/i);
    expect(up).toMatch(/CREATE\s+TRIGGER\s+opencode_usage_events_worm/i);
    expect(up).toMatch(/reserve_opencode_cap/i);
    expect(up).toMatch(/settle_opencode_cap/i);
    expect(up).toMatch(/anonymise_opencode_cap_ledger/i);
    expect(raw).toMatch(/--\s*LAWFUL_BASIS:/i);
  });

  it("uses ON DELETE SET NULL on agent_engine_runs FKs with row-level deleted-parent WORM carve-out (Art. 17 erasure safety)", () => {
    expect(up).not.toMatch(/REFERENCES\s+public\.agent_engine_runs\s*\(\s*id\s*\)\s+ON\s+DELETE\s+RESTRICT/i);
    const setNullFks = up.match(/run_id\s+uuid\s+NULL\s+REFERENCES\s+public\.agent_engine_runs\s*\(\s*id\s*\)\s+ON\s+DELETE\s+SET\s+NULL/gi) ?? [];
    expect(setNullFks).toHaveLength(2);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.guard_opencode_usage_events_worm\s*\(\s*\)/i);
    expect(up).toMatch(/NOT\s+EXISTS\s*\(\s*SELECT\s+1\s+FROM\s+public\.agent_engine_runs\s+WHERE\s+id\s*=\s*OLD\.run_id\s*\)/i);
    expect(up).toMatch(/REVOKE\s+ALL\s+ON\s+FUNCTION\s+public\.guard_opencode_usage_events_worm\s*\(\s*\)\s*FROM\s+PUBLIC,\s*anon,\s*authenticated,\s*service_role/i);
    expect(up).toMatch(/CREATE\s+TRIGGER\s+opencode_usage_events_worm[\s\S]*?EXECUTE\s+FUNCTION\s+public\.guard_opencode_usage_events_worm\s*\(\s*\)/i);
    expect(down).toMatch(/DROP\s+FUNCTION\s+IF\s+EXISTS\s+public\.guard_opencode_usage_events_worm\s*\(\s*\)/i);
    expect(verify).toMatch(/mig211_run_id_fks_set_null_and_usage_worm_guard/);
  });

  it("refuses down migration when any budget/reservation/usage/event exposure exists and provides verify sentinel", () => {
    expect(down).toMatch(/211 down refused/i);
    expect(down).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(verify).toMatch(/opencode_budget_policies/);
    expect(verify).toMatch(/opencode_cap_reservations/);
    expect(verify).toMatch(/opencode_usage_events/);
  });
});
