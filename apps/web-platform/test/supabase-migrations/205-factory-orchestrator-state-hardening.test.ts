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
    expect(consume).toMatch(/approval_action_type_mismatch/i);
    expect(consume).toMatch(/GREATEST\(now\(\),\s*coalesce\(\(p_input->>'nowIso'\)::timestamptz,\s*now\(\)\)\)/i);
    expect(consume).not.toMatch(/IF\s+v_row\.approval_type\s*<>\s*'spec'/i);

    const transitionIntent = fnBlock("factory_transition_action_intent");
    expect(transitionIntent).toMatch(/invalid_status_transition/i);
    expect(transitionIntent).toMatch(/stale_fencing_token/i);

    const erase = fnBlock("factory_erase_tenant_state");
    expect(erase).toMatch(/lower\(coalesce\(a\.approved_by,\s*''\)\)\s*=\s*v_user_id\s+AND\s+a\.status\s*=\s*'approved'/i);

    const exp = fnBlock("factory_export_user_state");
    expect(exp).toMatch(/v_is_solo_workspace/i);
    expect(exp).toMatch(/gen_random_uuid\(\)::text/i);
    expect(exp).toMatch(/sha256\(convert_to\(v_salt\s*\|\|\s*':'\s*\|\|\s*a\.tenant_id/i);
    expect(exp).not.toMatch(/\bmd5\(/i);

    const purge = fnBlock("purge_expired_factory_orchestrator_state");
    expect(purge).toMatch(/a2\.status\s+IN\s*\('pending',\s*'approved'\)\s+AND\s+a2\.expires_at\s*<\s*v_cutoff/i);
    expect(purge).toMatch(/v_batch_limit/i);
  });

  it("down migration and ASCII-only verify sentinel cover the new RPC and indexes", () => {
    const { rawVerify, down, verify } = load();
    expect(down).toMatch(/DROP\s+FUNCTION\s+IF\s+EXISTS\s+public\.factory_can_erase_tenant\s*\(\s*text\s*\)\s*;/i);
    expect(down).toMatch(/DROP\s+INDEX\s+IF\s+EXISTS\s+public\.factory_action_intents_approval_id_idx\s*;/i);
    expect(down).toMatch(/DROP\s+INDEX\s+IF\s+EXISTS\s+public\.factory_runs_tenant_active_created_idx\s*;/i);
    expect(down).toMatch(/DROP\s+INDEX\s+IF\s+EXISTS\s+public\.factory_approvals_terminal_updated_at_idx\s*;/i);

    expect(rawVerify).not.toContain('"');
    expect(rawVerify).not.toMatch(/\bE'/);
    expect(Array.from(rawVerify).some((ch) => ch.charCodeAt(0) > 0x7f)).toBe(false);
    expect(verify).toMatch(/public\.factory_can_erase_tenant\(text\)/i);
    expect(verify).toMatch(/public\.factory_action_intents_approval_id_idx/i);
  });
});
