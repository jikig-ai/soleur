import { readFileSync } from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";

const ROOT = path.resolve(__dirname, "../..");
const UP_PATH = path.join(ROOT, "supabase/migrations/205_factory_orchestrator_state_hardening.sql");
const DOWN_PATH = path.join(ROOT, "supabase/migrations/205_factory_orchestrator_state_hardening.down.sql");
const VERIFY_PATH = path.join(ROOT, "supabase/verify/205_factory_orchestrator_state_hardening.sql");

function stripSqlComments(sql: string): string {
  return sql
    .replace(/\/\*[\s\S]*?\*\//g, "")
    .replace(/--[^\n]*/g, "");
}

function load() {
  const rawUp = readFileSync(UP_PATH, "utf8");
  const rawDown = readFileSync(DOWN_PATH, "utf8");
  const rawVerify = readFileSync(VERIFY_PATH, "utf8");
  const up = stripSqlComments(rawUp);
  const down = stripSqlComments(rawDown);
  const verify = stripSqlComments(rawVerify);

  function fnBlock(name: string): string {
    const startIdx = up.search(new RegExp(`CREATE\\s+OR\\s+REPLACE\\s+FUNCTION\\s+public\\.${name}\\s*\\(`, "i"));
    expect(startIdx, `Missing function public.${name}`).toBeGreaterThanOrEqual(0);
    const tail = up.slice(startIdx);
    const endMatch = tail.match(/\n\$\$;\s*/);
    expect(endMatch, `Missing closing $$; for public.${name}`).not.toBeNull();
    return tail.slice(0, (endMatch?.index ?? 0) + (endMatch?.[0].length ?? 0));
  }

  return { rawUp, rawDown, rawVerify, up, down, verify, fnBlock };
}

const HARDENED_RPCS = [
  "factory_can_erase_tenant",
  "factory_transition_run",
  "factory_create_approval",
  "factory_decide_approval",
  "factory_consume_approval_and_create_intent",
  "factory_transition_action_intent",
  "factory_erase_tenant_state",
  "factory_export_user_state",
  "purge_expired_factory_orchestrator_state",
] as const;

describe("Migration 205: Factory Orchestrator state hardening", () => {
  it("keeps transaction hygiene and creates the 3 performance indexes", () => {
    const { up } = load();
    expect(up).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(up).not.toMatch(/^\s*BEGIN\s*;/im);
    expect(up).not.toMatch(/^\s*COMMIT\s*;/im);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+factory_action_intents_approval_id_idx\s+ON\s+public\.factory_action_intents\s*\(\s*approval_id\s*\)/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+factory_runs_tenant_active_created_idx\s+ON\s+public\.factory_runs\s*\(\s*tenant_id,\s*created_at\s+ASC,\s*run_id\s+ASC\s*\)\s+WHERE\s+status\s+NOT\s+IN/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+factory_approvals_terminal_updated_at_idx\s+ON\s+public\.factory_approvals\s*\(\s*updated_at\s*\)\s+WHERE\s+status\s+IN/i);
  });

  it("pins SECURITY DEFINER, search_path = public, pg_temp, auth.uid() guard, and service_role-only EXECUTE on all 9 RPCs", () => {
    const { up, fnBlock } = load();
    for (const name of HARDENED_RPCS) {
      const block = fnBlock(name);
      expect(block).toMatch(/SECURITY\s+DEFINER/i);
      expect(block).toMatch(/SET\s+search_path\s*=\s*public,\s*pg_temp/i);
      expect(block).toMatch(/IF\s+auth\.uid\(\)\s+IS\s+NOT\s+NULL\s+THEN[\s\S]*?ERRCODE\s*=\s*'42501'/i);
      expect(up).toMatch(new RegExp(`REVOKE\\s+ALL\\s+ON\\s+FUNCTION\\s+public\\.${name}\\s*\\([^)]*\\)\\s+FROM\\s+PUBLIC,\\s*anon,\\s*authenticated(?:,\\s*service_role)?\\s*;`, "i"));
      expect(up).toMatch(new RegExp(`GRANT\\s+EXECUTE\\s+ON\\s+FUNCTION\\s+public\\.${name}\\s*\\([^)]*\\)\\s+TO\\s+service_role\\s*;`, "i"));
    }
  });

  it("enforces review P1/P2 invariants in RPC bodies", () => {
    const { fnBlock } = load();

    const canErase = fnBlock("factory_can_erase_tenant");
    expect(canErase).toMatch(/\bSTABLE\b/i);
    expect(canErase).toMatch(/NOT\s+EXISTS\s*\(\s*SELECT\s+1\s+FROM\s+public\.workspace_members\s+wm\s+WHERE\s+wm\.workspace_id\s*=\s*v_tenant::uuid\s*\)/i);

    const transitionRun = fnBlock("factory_transition_run");
    expect(transitionRun).toMatch(/IF\s+v_cur\.status\s+IN\s*\('succeeded',\s*'failed',\s*'timed_out',\s*'cancelled'\)\s+THEN\s+RETURN\s+jsonb_build_object\('ok',\s*false,\s*'reason',\s*'run_already_terminal'\)/i);

    const createApproval = fnBlock("factory_create_approval");
    expect(createApproval).toMatch(/IF\s+v_run_project\s+IS\s+DISTINCT\s+FROM\s+v_project_id\s+THEN\s+RETURN\s+jsonb_build_object\('ok',\s*false,\s*'reason',\s*'project_mismatch'\)/i);
    expect(createApproval).toMatch(/public\.is_workspace_member\(v_tenant_id::uuid,\s*v_requested_by::uuid\)/i);

    const decideApproval = fnBlock("factory_decide_approval");
    expect(decideApproval).toMatch(/GREATEST\(now\(\),\s*coalesce\(p_now,\s*now\(\)\)\)/i);

    const consume = fnBlock("factory_consume_approval_and_create_intent");
    expect(consume).toMatch(/v_row\.approval_type\s+IS\s+DISTINCT\s+FROM\s+v_approval_type/i);
    expect(consume).toMatch(
      /\(\s*v_row\.approval_type\s*=\s*'implementation'\s+AND\s+v_action_type\s*=\s*'merge_pr'\s*\)\s+OR\s+\(\s*v_row\.approval_type\s*=\s*'deployment'\s+AND\s+v_action_type\s*=\s*'deploy_release'\s*\)\s+OR\s+\(\s*v_row\.approval_type\s*=\s*'spend_cap'\s+AND\s+v_action_type\s*=\s*'raise_spend_cap'\s*\)\s*\)\s+THEN\s+RETURN\s+jsonb_build_object\('ok',\s*false,\s*'reason',\s*'approval_action_type_mismatch'\)/is,
    );
    expect(consume).toMatch(/GREATEST\(now\(\),\s*coalesce\(\(p_input->>'nowIso'\)::timestamptz,\s*now\(\)\)\)/i);
    expect(consume).not.toMatch(/IF\s+v_row\.approval_type\s*<>\s*'spec'/i);

    const transitionIntent = fnBlock("factory_transition_action_intent");
    expect(transitionIntent).toMatch(
      /IF\s+p_next_status\s*=\s*'pending'\s+THEN\s+RETURN\s+jsonb_build_object\('ok',\s*false,\s*'reason',\s*'invalid_status_transition'\)/is,
    );
    expect(transitionIntent).toMatch(
      /IF\s+\(p_fencing_seq\s+IS\s+NOT\s+NULL\s+AND\s+v_cur\.fencing_seq\s+IS\s+NOT\s+NULL\s+AND\s+p_fencing_seq\s*<\s*v_cur\.fencing_seq\)\s+OR\s+\(p_guard_epoch\s+IS\s+NOT\s+NULL\s+AND\s+v_cur\.guard_epoch\s+IS\s+NOT\s+NULL\s+AND\s+p_guard_epoch\s*<\s*v_cur\.guard_epoch\)\s+THEN\s+RETURN\s+jsonb_build_object\('ok',\s*false,\s*'reason',\s*'stale_fencing_token'\)/is,
    );

    const erase = fnBlock("factory_erase_tenant_state");
    expect(erase).toMatch(/a\.approved_by\s*=\s*v_user_id\s+AND\s+a\.status\s*=\s*'approved'/i);
    expect(erase).toMatch(/WHERE\s+a\.requested_by\s*=\s*v_user_id\s+OR\s+a\.approved_by\s*=\s*v_user_id/i);
    expect(erase).not.toMatch(/WHERE\s+lower\(coalesce\(a\.requested_by/i);

    const exp = fnBlock("factory_export_user_state");
    expect(exp).toMatch(/v_salt\s*:=\s*gen_random_uuid\(\)::text\s*\|\|\s*gen_random_uuid\(\)::text;/i);
    expect(exp).toMatch(/v_is_solo_workspace\s*:=\s*EXISTS\s*\(/is);
    expect(exp).toMatch(/WHERE\s+v_is_solo_workspace\s+AND\s+r\.tenant_id\s*=\s*v_user_id/i);
    expect(exp).toMatch(/OR\s+a\.requested_by\s*=\s*v_user_id\s+OR\s+a\.approved_by\s*=\s*v_user_id/i);
    expect(exp).toMatch(/sha256\(convert_to\(v_salt\s*\|\|\s*':'\s*\|\|\s*a\.tenant_id/i);
    expect(exp).not.toMatch(/\bmd5\(/i);

    const purge = fnBlock("purge_expired_factory_orchestrator_state");
    expect(purge).toMatch(/a2\.status\s+IN\s*\('pending',\s*'approved'\)\s+AND\s+a2\.expires_at\s*<\s*v_cutoff/i);
    expect(purge).toMatch(/JOIN\s+public\.factory_approvals\s+a2\s+ON\s+a2\.run_id\s*=\s*r\.run_id/i);
    expect(purge).toMatch(/LIMIT\s+v_batch_limit/i);
    expect(purge).not.toMatch(/OR\s+EXISTS\s*\(/i);
  });

  it("down migration and ASCII-only verify sentinel cover the new RPC and indexes", () => {
    const { rawVerify, down, verify } = load();
    expect(down).toMatch(/DROP\s+FUNCTION\s+IF\s+EXISTS\s+public\.factory_can_erase_tenant\s*\(\s*text\s*\)\s*;/i);
    expect(down).toMatch(/DROP\s+INDEX\s+IF\s+EXISTS\s+public\.factory_action_intents_approval_id_idx\s*;/i);
    expect(down).toMatch(/DROP\s+INDEX\s+IF\s+EXISTS\s+public\.factory_runs_tenant_active_created_idx\s*;/i);
    expect(down).toMatch(/DROP\s+INDEX\s+IF\s+EXISTS\s+public\.factory_approvals_terminal_updated_at_idx\s*;/i);
    expect(down).toMatch(/DROP\s+INDEX\s+IF\s+EXISTS\s+public\.factory_approvals_active_expires_at_idx\s*;/i);

    expect(rawVerify).not.toContain('"');
    expect(rawVerify).not.toMatch(/\bE'/);
    expect(Array.from(rawVerify).some((ch) => ch.charCodeAt(0) > 0x7f)).toBe(false);
    expect(verify).toMatch(/AS\s+bad\b/i);
    expect(verify).toMatch(/to_regclass\('public\.factory_action_intents_approval_id_idx'\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/to_regclass\('public\.factory_runs_tenant_active_created_idx'\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/to_regclass\('public\.factory_approvals_terminal_updated_at_idx'\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/to_regclass\('public\.factory_approvals_active_expires_at_idx'\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/to_regprocedure\('public\.factory_can_erase_tenant\(text\)'\)/i);
    expect(verify).toMatch(/p\.prosecdef\s*=\s*true[\s\S]*p\.provolatile\s*=\s*'s'[\s\S]*aclexplode\(COALESCE\(p\.proacl,\s*acldefault\('f',\s*p\.proowner\)\)\)/i);
  });
});
