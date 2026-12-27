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

  it("creates default-zero budget policies, integer micro-USD cap reservations, WORM cap/usage tables, and performance/FK indexes", () => {
    expect(up).toMatch(/CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.opencode_budget_policies/i);
    expect(up).toMatch(/monthly_cap_micro_usd\s+bigint\s+NOT\s+NULL\s+DEFAULT\s+0/i);
    expect(up).toMatch(/CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.opencode_cap_reservations/i);
    expect(up).toMatch(/status\s+text\s+NOT\s+NULL\s+CHECK\s*\(\s*status\s+IN\s*\([\s\S]*?'UNKNOWN_EXPOSURE'/i);
    expect(up).toMatch(/CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.opencode_cap_events/i);
    expect(up).toMatch(/CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.opencode_usage_events/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+opencode_cap_reservations_period_idx\s+ON\s+public\.opencode_cap_reservations\s*\(\s*workspace_id\s*,\s*billing_period_yyyymm\s*,\s*status\s*\)\s+INCLUDE\s*\(\s*effective_exposure_micro_usd\s*\)\s+WHERE\s+status\s*<>\s*'RELEASED'/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+opencode_cap_reservations_unknown_exposure_idx\s+ON\s+public\.opencode_cap_reservations\s*\(\s*workspace_id\s*\)\s+WHERE\s+status\s*=\s*'UNKNOWN_EXPOSURE'/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+opencode_usage_events_reservation_idx\s+ON\s+public\.opencode_usage_events\s*\(\s*reservation_id\s*,\s*payload_sha256\s*\)/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+opencode_cap_reservations_run_id_idx\s+ON\s+public\.opencode_cap_reservations\s*\(\s*run_id\s*\)\s+WHERE\s+run_id\s+IS\s+NOT\s+NULL/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+opencode_usage_events_run_id_idx\s+ON\s+public\.opencode_usage_events\s*\(\s*run_id\s*\)\s+WHERE\s+run_id\s+IS\s+NOT\s+NULL/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+opencode_budget_policies_updated_by_idx\s+ON\s+public\.opencode_budget_policies\s*\(\s*updated_by\s*\)\s+WHERE\s+updated_by\s+IS\s+NOT\s+NULL/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+opencode_cap_reservations_actor_user_idx\s+ON\s+public\.opencode_cap_reservations\s*\(\s*actor_user_id\s*\)\s+WHERE\s+actor_user_id\s+IS\s+NOT\s+NULL/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+opencode_cap_events_actor_user_idx\s+ON\s+public\.opencode_cap_events\s*\(\s*actor_user_id\s*\)\s+WHERE\s+actor_user_id\s+IS\s+NOT\s+NULL/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+opencode_usage_events_actor_user_idx\s+ON\s+public\.opencode_usage_events\s*\(\s*actor_user_id\s*\)\s+WHERE\s+actor_user_id\s+IS\s+NOT\s+NULL/i);
    expect(up).toMatch(/CREATE\s+TRIGGER\s+opencode_cap_events_worm/i);
    expect(up).toMatch(/CREATE\s+TRIGGER\s+opencode_usage_events_worm/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.upsert_opencode_budget_policy\s*\(/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.reserve_opencode_cap\s*\(/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.settle_opencode_cap\s*\(/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.anonymise_opencode_cap_ledger\s*\(/i);
    expect(raw).toMatch(/--\s*LAWFUL_BASIS:/i);
  });

  it("enforces workspace owner on budget upsert and active credential, inference grant, membership, full idempotency tuple, and EXISTS unknown_exposure check on reserve", () => {
    const upsertBody =
      up.match(
        /CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.upsert_opencode_budget_policy\b[\s\S]*?\$\$;/i,
      )?.[0] ?? "";
    expect(upsertBody).toMatch(/public\.is_workspace_owner\s*\(\s*p_workspace_id\s*,\s*p_actor_user_id\s*\)/i);

    const reserveBody =
      up.match(
        /CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.reserve_opencode_cap\b[\s\S]*?\$\$;/i,
      )?.[0] ?? "";
    expect(reserveBody).toMatch(/public\.is_workspace_member\s*\(\s*p_workspace_id\s*,\s*p_actor_user_id\s*\)/i);
    expect(reserveBody).toMatch(/FROM\s+public\.api_key_versions[\s\S]*?AND\s+status\s*=\s*'ACTIVE'/i);
    expect(reserveBody).toMatch(/FROM\s+public\.customer_authorization_grants[\s\S]*?AND\s+status\s*=\s*'ACTIVE'[\s\S]*?AND\s+grant_scope\s*=\s*'inference'[\s\S]*?AND\s+expires_at\s*>\s*now\(\)[\s\S]*?AND\s+api_key_version_id\s*=\s*p_api_key_version_id/i);
    expect(reserveBody).toMatch(/v_existing\.api_key_version_id\s+IS\s+DISTINCT\s+FROM\s+p_api_key_version_id/i);
    expect(reserveBody).toMatch(/v_existing\.authorization_grant_id\s+IS\s+DISTINCT\s+FROM\s+p_authorization_grant_id/i);
    expect(reserveBody).toMatch(/v_existing\.run_id\s+IS\s+DISTINCT\s+FROM\s+p_run_id/i);
    expect(reserveBody).toMatch(/IF\s+EXISTS\s*\(\s*SELECT\s+1\s+FROM\s+public\.opencode_cap_reservations\s+WHERE\s+workspace_id\s*=\s*p_workspace_id\s+AND\s+status\s*=\s*'UNKNOWN_EXPOSURE'\s*\)/i);
    expect(reserveBody).not.toMatch(/SELECT\s+count\(\*\)/i);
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
    expect(verify).toMatch(/con\.confrelid\s*=\s*to_regclass\(\s*'public\.agent_engine_runs'\s*\)/i);
    expect(verify).toMatch(/t\.tgfoid\s*=\s*to_regprocedure\(\s*'public\.guard_opencode_usage_events_worm\(\)'\s*\)/i);
  });

  it("refuses down migration when any budget/reservation/usage/event exposure exists, guards DROP TRIGGER with to_regclass, and provides verify sentinel without double quotes", () => {
    expect(down).toMatch(/211 down refused/i);
    expect(down).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(down).toMatch(/IF\s+to_regclass\(\s*'public\.opencode_usage_events'\s*\)\s+IS\s+NOT\s+NULL\s+THEN[\s\S]*?DROP\s+TRIGGER\s+IF\s+EXISTS\s+opencode_usage_events_worm/i);
    expect(down).toMatch(/IF\s+to_regclass\(\s*'public\.opencode_cap_events'\s*\)\s+IS\s+NOT\s+NULL\s+THEN[\s\S]*?DROP\s+TRIGGER\s+IF\s+EXISTS\s+opencode_cap_events_worm/i);
    expect(verify).not.toContain('"');
    expect(verify).toMatch(/to_regclass\(\s*'public\.opencode_budget_policies'\s*\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/to_regclass\(\s*'public\.opencode_cap_reservations'\s*\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/to_regclass\(\s*'public\.opencode_usage_events'\s*\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/NOT\s+has_function_privilege\(\s*'authenticated'\s*,\s*p\.oid\s*,\s*'EXECUTE'\s*\)/i);
  });
});
