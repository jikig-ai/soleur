import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";

const DIR = path.join(__dirname, "../../supabase/migrations");
const UP = path.join(DIR, "213_opencode_offboarding_legal_hold_hardening.sql");
const DOWN = path.join(DIR, "213_opencode_offboarding_legal_hold_hardening.down.sql");
const VERIFY = path.join(
  __dirname,
  "../../supabase/verify/213_opencode_offboarding_legal_hold_hardening.sql",
);

const read = (p: string): string =>
  existsSync(p) ? readFileSync(p, "utf8") : "";
const stripComments = (s: string): string =>
  s.replace(/\/\*[\s\S]*?\*\//g, "").replace(/--[^\n]*/g, "");

const up = stripComments(read(UP));
const down = stripComments(read(DOWN));
const verify = stripComments(read(VERIFY));

describe("migration 213_opencode_offboarding_legal_hold_hardening (W38)", () => {
  it("ships paired up, down, and quote-free verify SQL files", () => {
    expect(existsSync(UP)).toBe(true);
    expect(existsSync(DOWN)).toBe(true);
    expect(existsSync(VERIFY)).toBe(true);
    expect(verify).not.toContain('"');
    expect(verify).toMatch(/mig213_legal_hold_chk_forbids_layer4_confirmed/);
    expect(verify).toMatch(/mig213_upsert_rpc_hardened_and_service_role_only/);
  });

  it("checks migration 212 precondition and tightens opencode_offboarding_legal_hold_chk", () => {
    expect(up).toMatch(/to_regclass\(\s*'public\.opencode_offboarding_states'\s*\)/i);
    expect(up).toMatch(/DROP\s+CONSTRAINT\s+IF\s+EXISTS\s+opencode_offboarding_legal_hold_chk/i);
    expect(up).toMatch(/ADD\s+CONSTRAINT\s+opencode_offboarding_legal_hold_chk\s+CHECK/i);
    expect(up).toMatch(/layer4_retention_state\s*<>\s*'confirmed'/i);
  });

  it("clamps layer4/overall under advisory lock + FOR UPDATE and clears provider_revocation_confirmed_at unless layer2 is confirmed", () => {
    expect(up).toMatch(/SECURITY\s+DEFINER/i);
    expect(up).toMatch(/SET\s+search_path\s*=\s*public,\s*pg_temp/i);
    expect(up).toMatch(/IF\s+auth\.uid\(\)\s+IS\s+NOT\s+NULL\s+THEN/i);
    expect(up).toMatch(/pg_advisory_xact_lock\s*\(\s*hashtext\s*\(\s*'opencode_offboarding:'/i);
    expect(up).toMatch(/v_effective_layer4\s*:=\s*'pending'/i);
    expect(up).toMatch(/WHEN\s+p_layer2_provider_state\s*=\s*'confirmed'/i);
    expect(up).toMatch(/REVOKE\s+ALL\s+ON\s+FUNCTION\s+public\.upsert_opencode_offboarding_state\([^)]*\)\s*FROM\s+PUBLIC,\s*anon,\s*authenticated/i);
    expect(up).toMatch(/GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+public\.upsert_opencode_offboarding_state\([^)]*\)\s*TO\s+service_role/i);
    expect(down).toMatch(/DROP\s+CONSTRAINT\s+IF\s+EXISTS\s+opencode_offboarding_legal_hold_chk/i);
  });
});
