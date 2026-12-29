import { readFileSync } from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";

const ROOT = path.resolve(__dirname, "../..");
const MIG_206 = path.join(ROOT, "supabase/migrations/206_factory_orchestrator_state_index_hardening.sql");
const DOWN_206 = path.join(ROOT, "supabase/migrations/206_factory_orchestrator_state_index_hardening.down.sql");
const VERIFY_206 = path.join(ROOT, "supabase/verify/206_factory_orchestrator_state_index_hardening.sql");

function stripComments(sql: string): string {
  return sql.replace(/--[^\n]*/g, "").replace(/\/\*[\s\S]*?\*\//g, "");
}

function load() {
  const raw = readFileSync(MIG_206, "utf8");
  const rawDown = readFileSync(DOWN_206, "utf8");
  const rawVerify = readFileSync(VERIFY_206, "utf8");
  return {
    raw,
    rawVerify,
    sql: stripComments(raw),
    down: stripComments(rawDown),
    verify: stripComments(rawVerify),
  };
}

function fnBlock(sql: string, name: string): string {
  const re = new RegExp(`CREATE\\s+OR\\s+REPLACE\\s+FUNCTION\\s+public\\.${name}\\b[\\s\\S]*?\\$\\$;`, "i");
  const m = sql.match(re);
  expect(m, `missing function ${name}`).not.toBeNull();
  return m![0];
}

describe("Migration 206: Factory Orchestrator index & query-plan hardening", () => {
  it("keeps transaction hygiene and creates factory_approvals_active_expires_at_idx", () => {
    const { sql } = load();
    expect(sql).not.toMatch(/^\s*BEGIN\s*;/im);
    expect(sql).not.toMatch(/^\s*COMMIT\s*;/im);
    expect(sql).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'/i);
    expect(sql).toMatch(
      /CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+factory_approvals_active_expires_at_idx\s+ON\s+public\.factory_approvals\s*\(\s*expires_at\s*\)\s+WHERE\s+status\s+IN\s*\('pending',\s*'approved'\)/i,
    );
  });

  it("enforces SECURITY DEFINER, search_path, auth.uid() guard, sargable predicates, and UNION/JOIN purge", () => {
    const { sql } = load();

    for (const fn of [
      "factory_erase_tenant_state",
      "factory_export_user_state",
      "purge_expired_factory_orchestrator_state",
    ]) {
      const block = fnBlock(sql, fn);
      expect(block).toMatch(/SECURITY\s+DEFINER/i);
      expect(block).toMatch(/SET\s+search_path\s*=\s*public,\s*pg_temp/i);
      expect(block).toMatch(/IF\s+auth\.uid\(\)\s+IS\s+NOT\s+NULL\s+THEN\s+RAISE\s+EXCEPTION/i);
    }

    const erase = fnBlock(sql, "factory_erase_tenant_state");
    expect(erase).toMatch(/a\.approved_by\s*=\s*v_user_id\s+AND\s+a\.status\s*=\s*'approved'/i);
    expect(erase).toMatch(/WHERE\s+a\.requested_by\s*=\s*v_user_id\s+OR\s+a\.approved_by\s*=\s*v_user_id/i);
    expect(erase).not.toMatch(/WHERE\s+lower\(coalesce\(a\.requested_by/i);

    const exp = fnBlock(sql, "factory_export_user_state");
    expect(exp).toMatch(/v_salt\s*:=\s*gen_random_uuid\(\)::text\s*\|\|\s*gen_random_uuid\(\)::text;/i);
    expect(exp).toMatch(/v_is_solo_workspace\s*:=\s*EXISTS\s*\(/is);
    expect(exp).toMatch(/WHERE\s+v_is_solo_workspace\s+AND\s+r\.tenant_id\s*=\s*v_user_id/i);
    expect(exp).toMatch(/OR\s+a\.requested_by\s*=\s*v_user_id\s+OR\s+a\.approved_by\s*=\s*v_user_id/i);
    expect(exp).not.toMatch(/OR\s+lower\(coalesce\(a\.requested_by/i);

    const purge = fnBlock(sql, "purge_expired_factory_orchestrator_state");
    expect(purge).toMatch(/a2\.status\s+IN\s*\('pending',\s*'approved'\)\s+AND\s+a2\.expires_at\s*<\s*v_cutoff/i);
    expect(purge).toMatch(/JOIN\s+public\.factory_approvals\s+a2\s+ON\s+a2\.run_id\s*=\s*r\.run_id/i);
    expect(purge).toMatch(/LIMIT\s+v_batch_limit/i);
    expect(purge).not.toMatch(/OR\s+EXISTS\s*\(/i);
  });

  it("down migration and ASCII-only verify sentinel cover migration 206", () => {
    const { rawVerify, down, verify } = load();
    expect(down).toMatch(/DROP\s+INDEX\s+IF\s+EXISTS\s+public\.factory_approvals_active_expires_at_idx\s*;/i);

    expect(rawVerify).not.toContain('"');
    expect(rawVerify).not.toMatch(/\bE'/);
    expect(Array.from(rawVerify).some((ch) => ch.charCodeAt(0) > 0x7f)).toBe(false);
    expect(verify).toMatch(/AS\s+bad\b/i);
    expect(verify).toMatch(/to_regclass\('public\.factory_approvals_active_expires_at_idx'\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/aclexplode\(COALESCE\(p\.proacl,\s*acldefault\('f',\s*p\.proowner\)\)\)/i);
  });
});
