import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";

const DIR = path.join(__dirname, "../../supabase/migrations");
const UP = path.join(DIR, "209_opencode_customer_authorization.sql");
const DOWN = path.join(DIR, "209_opencode_customer_authorization.down.sql");
const VERIFY = path.join(
  __dirname,
  "../../supabase/verify/209_opencode_customer_authorization.sql",
);

const read = (p: string): string =>
  existsSync(p) ? readFileSync(p, "utf8") : "";
const stripComments = (s: string): string =>
  s.replace(/\/\*[\s\S]*?\*\//g, "").replace(/--[^\n]*/g, "");

const raw = read(UP);
const up = stripComments(raw);
const down = stripComments(read(DOWN));
const verify = stripComments(read(VERIFY));

describe("migration 209_opencode_customer_authorization (W42/W44)", () => {
  it("ships paired up, down, and verify SQL files", () => {
    expect(existsSync(UP)).toBe(true);
    expect(existsSync(DOWN)).toBe(true);
    expect(existsSync(VERIFY)).toBe(true);
  });

  it("references topological predecessors 207 and 208 with real FKs and preconditions", () => {
    expect(up).toMatch(/to_regclass\(\s*'public\.api_key_versions'\s*\)/i);
    expect(up).toMatch(/to_regclass\(\s*'public\.opencode_residency_policies'\s*\)/i);
    expect(up).toMatch(/REFERENCES\s+public\.api_key_versions\s*\(\s*id\s*\)/i);
    expect(up).toMatch(
      /REFERENCES\s+public\.opencode_residency_policies\s*\(\s*id\s*\)/i,
    );
  });

  it("creates grants, WORM events with monotonic sequence & unique previous_hash, WORM receipts, and partial actor_user_id indexes", () => {
    expect(up).toMatch(/CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.customer_authorization_grants/i);
    expect(up).toMatch(/CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.customer_authorization_events/i);
    expect(up).toMatch(/CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.customer_authorization_receipts/i);
    expect(up).toMatch(/UNIQUE\s*\(\s*grant_id\s*,\s*previous_event_sha256\s*\)/i);
    expect(up).toMatch(/actor_pseudonym_hmac\s+text\s+NOT\s+NULL/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+customer_authorization_grants_actor_user_idx\s+ON\s+public\.customer_authorization_grants\s*\(\s*actor_user_id\s*\)\s+WHERE\s+actor_user_id\s+IS\s+NOT\s+NULL/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+customer_authorization_events_actor_user_idx\s+ON\s+public\.customer_authorization_events\s*\(\s*actor_user_id\s*\)\s+WHERE\s+actor_user_id\s+IS\s+NOT\s+NULL/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+customer_authorization_receipts_actor_user_idx\s+ON\s+public\.customer_authorization_receipts\s*\(\s*actor_user_id\s*\)\s+WHERE\s+actor_user_id\s+IS\s+NOT\s+NULL/i);
    expect(up).toMatch(/CREATE\s+TRIGGER\s+customer_authorization_events_worm/i);
    expect(up).toMatch(/CREATE\s+TRIGGER\s+customer_authorization_receipts_worm/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.issue_customer_authorization_grant\s*\(/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.record_customer_inference_instruction\s*\(/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.withdraw_customer_authorization_grant\s*\(/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.anonymise_opencode_customer_authorization\s*\(/i);
    expect(raw).toMatch(/--\s*LAWFUL_BASIS:/i);
  });

  it("restricts all 4 RPCs to service_role only (zero authenticated EXECUTE) and revokes identity sequence grants", () => {
    expect(up).toMatch(/REVOKE\s+ALL\s+ON\s+SEQUENCE\s+public\.customer_authorization_events_id_seq/i);
    expect(up).not.toMatch(/GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+public\.(?:issue_customer_authorization_grant|record_customer_inference_instruction|withdraw_customer_authorization_grant|anonymise_opencode_customer_authorization)\b[^;]*\bauthenticated\b/i);
    expect(up).toMatch(/GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+public\.issue_customer_authorization_grant\b[^;]*\bservice_role\b/i);
    expect(up).toMatch(/GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+public\.record_customer_inference_instruction\b[^;]*\bservice_role\b/i);
    expect(up).toMatch(/GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+public\.withdraw_customer_authorization_grant\b[^;]*\bservice_role\b/i);
    expect(up).toMatch(/GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+public\.anonymise_opencode_customer_authorization\b[^;]*\bservice_role\b/i);
  });

  it("refuses non-empty down migration, guards DROP TRIGGER with to_regclass, and provides verify sentinel without double quotes", () => {
    expect(down).toMatch(/209 down refused/i);
    expect(down).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(down).toMatch(/IF\s+to_regclass\(\s*'public\.customer_authorization_receipts'\s*\)\s+IS\s+NOT\s+NULL\s+THEN[\s\S]*?DROP\s+TRIGGER\s+IF\s+EXISTS\s+customer_authorization_receipts_worm/i);
    expect(down).toMatch(/IF\s+to_regclass\(\s*'public\.customer_authorization_events'\s*\)\s+IS\s+NOT\s+NULL\s+THEN[\s\S]*?DROP\s+TRIGGER\s+IF\s+EXISTS\s+customer_authorization_events_worm/i);
    expect(down).toMatch(/IF\s+to_regclass\(\s*'public\.customer_authorization_grants'\s*\)\s+IS\s+NOT\s+NULL\s+THEN[\s\S]*?DROP\s+TRIGGER\s+IF\s+EXISTS\s+customer_authorization_grants_monotonic/i);
    expect(verify).not.toContain('"');
    expect(verify).toMatch(/to_regclass\(\s*'public\.customer_authorization_grants'\s*\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/to_regclass\(\s*'public\.customer_authorization_receipts'\s*\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/NOT\s+has_function_privilege\(\s*'authenticated'\s*,\s*p\.oid\s*,\s*'EXECUTE'\s*\)/i);
  });
});
