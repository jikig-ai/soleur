import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";

// Migration-shape test for 204_factory_orchestrator_state.sql (Ref #14038, Ref #14053, ADR-344 Gate 3 prep, PA-42).
// Offline text lint matching the mig-195/198/202 idiom: asserts lawful-basis annotations,
// RLS/grant posture, SECURITY DEFINER search_path + auth.uid() guards, live owner/member checks,
// zero seed rows, CHECK constraints, down refusal guard, and verify sentinel.

const DIR = path.join(__dirname, "../../supabase/migrations");
const UP = path.join(DIR, "204_factory_orchestrator_state.sql");
const DOWN = path.join(DIR, "204_factory_orchestrator_state.down.sql");
const VERIFY = path.join(__dirname, "../../supabase/verify/204_factory_orchestrator_state.sql");

const read = (p: string): string => (existsSync(p) ? readFileSync(p, "utf8") : "");
const stripComments = (s: string): string => s.replace(/\/\*[\s\S]*?\*\//g, "").replace(/--[^\n]*/g, "");
const squash = (s: string): string => s.replace(/\s+/g, " ").trim();

const TABLES = [
  "factory_runs",
  "factory_approvals",
  "factory_action_intents",
] as const;

const RPCS: ReadonlyArray<readonly [string, string]> = [
  ["factory_get_run", "text"],
  ["factory_create_run", "jsonb"],
  ["factory_transition_run", "text, integer, jsonb"],
  ["factory_list_active_runs_by_tenant", "text, integer"],
  ["factory_create_approval", "jsonb"],
  ["factory_decide_approval", "text, text, text, timestamptz"],
  ["factory_invalidate_approvals_on_head_sha_change", "text, text, timestamptz"],
  ["factory_consume_approval_and_create_intent", "jsonb"],
  ["factory_transition_action_intent", "text, text, bigint, bigint"],
  ["factory_erase_tenant_state", "text, text, boolean"],
  ["factory_export_user_state", "text"],
  ["purge_expired_factory_orchestrator_state", "integer"],
];

const READ_ONLY_RPCS = [
  "factory_get_run",
  "factory_list_active_runs_by_tenant",
  "factory_export_user_state",
] as const;

const load = () => {
  const raw = read(UP);
  const up = stripComments(raw);
  const down = stripComments(read(DOWN));
  const rawVerify = read(VERIFY);
  const verify = stripComments(rawVerify);
  const fnBlock = (name: string): string =>
    up.match(new RegExp(`CREATE\\s+(?:OR\\s+REPLACE\\s+)?FUNCTION\\s+public\\.${name}\\b[\\s\\S]*?\\$\\$;`, "i"))?.[0] ?? "";
  const rawTableBlock = (name: string): string =>
    raw.match(new RegExp(`CREATE\\s+TABLE\\s+(?:IF\\s+NOT\\s+EXISTS\\s+)?public\\.${name}\\s*\\([\\s\\S]*?\\n\\);`, "i"))?.[0] ?? "";
  const tableBlock = (name: string): string => stripComments(rawTableBlock(name));
  return { raw, up, down, rawVerify, verify, fnBlock, rawTableBlock, tableBlock };
};

describe("migration 204_factory_orchestrator_state", () => {
  it("ships with a paired down migration and a verify sentinel", () => {
    expect(existsSync(UP)).toBe(true);
    expect(existsSync(DOWN)).toBe(true);
    expect(existsSync(VERIFY)).toBe(true);
  });

  it("has no top-level BEGIN/COMMIT, no CONCURRENTLY, and sets lock_timeout = '5s'", () => {
    const { up } = load();
    expect(up).not.toMatch(/^\s*BEGIN\s*;/im);
    expect(up).not.toMatch(/^\s*COMMIT\s*;/im);
    expect(up).not.toMatch(/\bCONCURRENTLY\b/i);
    expect(up).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
  });

  it("checks table and helper function preconditions via to_regclass and to_regprocedure", () => {
    const { up } = load();
    expect(up).toMatch(/to_regclass\(\s*'public\.workspaces'\s*\)/i);
    expect(up).toMatch(/to_regclass\(\s*'public\.workspace_members'\s*\)/i);
    expect(up).toMatch(/to_regprocedure\(\s*'public\.is_workspace_owner\(uuid,\s*uuid\)'\s*\)/i);
    expect(up).toMatch(/to_regprocedure\(\s*'public\.is_workspace_member\(uuid,\s*uuid\)'\s*\)/i);
  });

  it("inserts zero seed rows outside function definitions", () => {
    const { up } = load();
    const outsideBodies = up.replace(/\$([A-Za-z_][A-Za-z0-9_]*)?\$[\s\S]*?\$\1\$/g, " ");
    expect(outsideBodies).not.toMatch(/\bINSERT\s+INTO\b/i);
  });

  describe("tables, columns, CHECK constraints & LAWFUL_BASIS annotations", () => {
    const EXPECTED_COLS: Record<(typeof TABLES)[number], readonly string[]> = {
      factory_runs: [
        "run_id",
        "tenant_id",
        "project_id",
        "repo_id",
        "status",
        "stage",
        "stage_attempt",
        "execution_epoch",
        "ship_substate",
        "retry_count",
        "version",
        "termination_reason",
        "created_at",
        "updated_at",
        "terminal_at",
      ],
      factory_approvals: [
        "approval_id",
        "tenant_id",
        "project_id",
        "run_id",
        "approval_type",
        "status",
        "artifact_digest",
        "head_sha",
        "policy_version",
        "requested_by",
        "approved_by",
        "approved_at",
        "consumed_at",
        "expires_at",
        "revoked_at",
        "created_at",
        "updated_at",
      ],
      factory_action_intents: [
        "operation_id",
        "approval_id",
        "tenant_id",
        "project_id",
        "run_id",
        "action_type",
        "artifact_digest",
        "head_sha",
        "policy_version",
        "status",
        "fencing_seq",
        "guard_epoch",
        "created_at",
        "updated_at",
        "terminal_at",
      ],
    };

    for (const t of TABLES) {
      it(`${t}: carries inline -- LAWFUL_BASIS: annotation on every column and zero Art. 9 columns`, () => {
        const { rawTableBlock } = load();
        const block = rawTableBlock(t);
        expect(block, `CREATE TABLE ${t}`).not.toBe("");
        expect(block).not.toMatch(/^\s*(condition|diagnosis|health|medical|biometric|religion|political)\b/im);
        for (const col of EXPECTED_COLS[t]) {
          const line = block.split("\n").find((l) => new RegExp(`^\\s*${col}\\b`).test(l));
          expect(line, `${t}.${col} line`).toBeDefined();
          expect(line, `${t}.${col} LAWFUL_BASIS`).toMatch(/--\s*LAWFUL_BASIS:\s*Art\. 6\(1\)\([bf]\)/i);
        }
      });
    }

    it("enforces pairing CHECK constraints on all three tables and avoids forbidden WORM trigger names", () => {
      const { tableBlock, up } = load();
      const runs = squash(tableBlock("factory_runs"));
      const approvals = squash(tableBlock("factory_approvals"));
      const intents = squash(tableBlock("factory_action_intents"));

      expect(runs).toMatch(/\(\s*status\s+IN\s*\(\s*'succeeded'\s*,\s*'failed'\s*,\s*'timed_out'\s*,\s*'cancelled'\s*\)\s*\)\s*=\s*\(\s*terminal_at\s+IS\s+NOT\s+NULL\s*\)/i);
      expect(approvals).toMatch(/expires_at\s*>\s*created_at/i);
      expect(approvals).toMatch(/\(\s*status\s*=\s*'consumed'\s*\)\s*=\s*\(\s*consumed_at\s+IS\s+NOT\s+NULL\s*\)/i);
      expect(approvals).toMatch(/revoked_at\s+IS\s+NULL\s+OR\s+status\s*=\s*'rejected'/i);
      expect(approvals).toMatch(/approval_type\s+NOT\s+IN\s*\(\s*'implementation'\s*,\s*'deployment'\s*\)\s+OR\s+head_sha\s+IS\s+NOT\s+NULL/i);
      expect(intents).toMatch(/\(\s*status\s+IN\s*\(\s*'reconciled'\s*,\s*'cancelled'\s*\)\s*\)\s*=\s*\(\s*terminal_at\s+IS\s+NOT\s+NULL\s*\)/i);
      expect(up).not.toMatch(/_(?:no_mutate|no_update|no_delete)\b/i);
    });
  });

  describe("RLS & zero-Data-API grant posture", () => {
    for (const t of TABLES) {
      it(`${t}: RLS enabled (never FORCE), zero policies, REVOKE ALL from all API roles, soleur:no-data-api sentinel`, () => {
        const { raw, up } = load();
        expect(up).toMatch(new RegExp(`ALTER\\s+TABLE\\s+public\\.${t}\\s+ENABLE\\s+ROW\\s+LEVEL\\s+SECURITY\\s*;`, "i"));
        expect(up).toMatch(
          new RegExp(`REVOKE\\s+ALL\\s+ON\\s+(?:TABLE\\s+)?public\\.${t}\\s+FROM\\s+PUBLIC\\s*,\\s*anon\\s*,\\s*authenticated\\s*,\\s*service_role\\s*;`, "i"),
        );
        expect(up).not.toMatch(new RegExp(`GRANT\\b[^;]*\\bON\\s+(?:TABLE\\s+)?public\\.${t}\\b`, "i"));
        expect(raw).toMatch(new RegExp(`^--\\s*soleur:no-data-api:\\s*public\\.${t}\\s+—\\s+\\S+`, "m"));
      });
    }

    it("never uses FORCE ROW LEVEL SECURITY or creates any RLS policy", () => {
      const { up } = load();
      expect(up).not.toMatch(/\bFORCE\s+ROW\s+LEVEL\s+SECURITY\b/i);
      expect(up).not.toMatch(/\bCREATE\s+POLICY\b/i);
    });
  });

  describe("SECURITY DEFINER RPCs", () => {
    for (const [name, args] of RPCS) {
      it(`${name}: SECURITY DEFINER, pins search_path = public, pg_temp, guards auth.uid() IS NOT NULL, service_role-only EXECUTE`, () => {
        const { up, fnBlock } = load();
        const block = fnBlock(name);
        expect(block, `${name} block`).not.toBe("");
        expect(block).toMatch(/SECURITY\s+DEFINER/i);
        expect(block).toMatch(/SET\s+search_path\s*=\s*public\s*,\s*pg_temp\b/i);
        expect(block).toMatch(/IF\s+auth\.uid\(\)\s+IS\s+NOT\s+NULL\s+THEN/i);
        expect(block).toMatch(/ERRCODE\s*=\s*'42501'/i);

        const sig = args.replace(/,\s*/g, "\\s*,\\s*");
        expect(up).toMatch(
          new RegExp(
            `REVOKE\\s+ALL\\s+ON\\s+FUNCTION\\s+public\\.${name}\\s*\\(\\s*${sig}\\s*\\)\\s+FROM\\s+PUBLIC\\s*,\\s*anon\\s*,\\s*authenticated\\s*,\\s*service_role\\s*;`,
            "i",
          ),
        );
        expect(up).toMatch(
          new RegExp(`GRANT\\s+EXECUTE\\s+ON\\s+FUNCTION\\s+public\\.${name}\\s*\\(\\s*${sig}\\s*\\)\\s+TO\\s+service_role\\s*;`, "i"),
        );
        expect(up).not.toMatch(
          new RegExp(`GRANT\\s+EXECUTE\\s+ON\\s+FUNCTION\\s+public\\.${name}[^;]*\\bTO\\s+[^;]*\\b(PUBLIC|anon|authenticated)\\b`, "i"),
        );
      });
    }

    for (const ro of READ_ONLY_RPCS) {
      it(`${ro}: marked STABLE`, () => {
        const { fnBlock } = load();
        expect(fnBlock(ro)).toMatch(/\bSTABLE\b/i);
      });
    }

    it("enforces live is_workspace_owner / is_workspace_member, FOR UPDATE locking, regex-guarded uuid casts, and synthetic staging allowlist", () => {
      const { fnBlock } = load();
      const decide = fnBlock("factory_decide_approval");
      const consume = fnBlock("factory_consume_approval_and_create_intent");
      const erase = fnBlock("factory_erase_tenant_state");

      expect(decide).toMatch(/FOR\s+UPDATE/i);
      expect(decide).toMatch(/IF\s+v_row\.tenant_id\s+~\*\s+v_uuid_re\s+THEN[\s\S]*?IF\s+NOT\s+public\.is_workspace_owner\(\s*v_row\.tenant_id::uuid\s*,\s*p_decided_by::uuid\s*\)/i);
      expect(decide).toMatch(/ELSIF\s+v_row\.tenant_id\s+~\s+v_staging_re\s+THEN[\s\S]*?ELSE\s+RETURN\s+jsonb_build_object\('ok',\s*false,\s*'reason',\s*'invalid_tenant_scope'\)/i);

      expect(consume).toMatch(/FOR\s+UPDATE/i);
      expect(consume).toMatch(/IF\s+v_row\.tenant_id\s+~\*\s+v_uuid_re\s+THEN[\s\S]*?public\.is_workspace_owner\(\s*v_row\.tenant_id::uuid\s*,\s*v_row\.approved_by::uuid\s*\)[\s\S]*?public\.is_workspace_member\(\s*v_row\.tenant_id::uuid\s*,\s*v_row\.requested_by::uuid\s*\)/i);
      expect(consume).toMatch(/ELSIF\s+v_row\.tenant_id\s+~\s+v_staging_re\s+THEN[\s\S]*?ELSE\s+RETURN\s+jsonb_build_object\('ok',\s*false,\s*'reason',\s*'invalid_tenant_scope'\)/i);

      expect(erase).toMatch(/UPDATE\s+public\.factory_approvals\s+a[\s\S]*?SET\s+status\s*=\s*'expired'[\s\S]*?WHERE\s+a\.requested_by\s*=\s*p_user_id\s+AND\s+a\.status\s+IN\s*\(\s*'pending'\s*,\s*'approved'\s*\)/i);
      expect(erase).toMatch(/ELSIF\s+p_tenant_id\s+~\*\s+v_uuid_re\s+THEN[\s\S]*?IF\s+NOT\s+EXISTS\s*\(\s*SELECT\s+1\s+FROM\s+public\.workspace_members\s+wm\s+WHERE\s+wm\.workspace_id\s*=\s*p_tenant_id::uuid\s*\)/i);
    });

    it("grants purge_expired_factory_orchestrator_state EXECUTE to postgres in addition to service_role", () => {
      const { up } = load();
      expect(up).toMatch(/GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+public\.purge_expired_factory_orchestrator_state\s*\(\s*integer\s*\)\s+TO\s+postgres\s*;/i);
    });
  });

  describe("down migration & verify sentinel", () => {
    it("down migration wraps BEGIN/COMMIT, locks all 3 tables, refuses non-empty tables, and drops functions and tables", () => {
      const { down } = load();
      expect(down).toMatch(/^\s*BEGIN\s*;/im);
      expect(down).toMatch(/^\s*COMMIT\s*;/im);
      expect(down).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
      for (const t of TABLES) {
        expect(down).toMatch(new RegExp(`LOCK\\s+TABLE\\s+public\\.${t}\\s+IN\\s+ACCESS\\s+EXCLUSIVE\\s+MODE`, "i"));
        expect(down).toMatch(new RegExp(`DROP\\s+TABLE\\s+IF\\s+EXISTS\\s+public\\.${t}\\s*;`, "i"));
      }
      expect(down).toMatch(/RAISE\s+EXCEPTION\s+'204 down refused:/i);
      for (const [name] of RPCS) {
        expect(down).toMatch(new RegExp(`DROP\\s+FUNCTION\\s+IF\\s+EXISTS\\s+public\\.${name}\\s*\\(`, "i"));
      }
    });

    it("verify sentinel is ASCII-only, free of double-quotes and E-strings, and checks all tables, RLS, grants, and 12 RPCs", () => {
      const { rawVerify, verify } = load();
      expect(rawVerify).not.toContain('"');
      expect(rawVerify).not.toMatch(/\bE'/);
      const hasNonAscii = Array.from(rawVerify).some((ch) => ch.charCodeAt(0) > 0x7f);
      expect(hasNonAscii).toBe(false);
      expect(verify).toMatch(/\bAS\s+bad\b/i);
      expect(verify).toMatch(/relrowsecurity\s*=\s*true[\s\S]*?relforcerowsecurity\s*=\s*false[\s\S]*?=\s*3/i);
      expect(verify).toMatch(/FROM\s+pg_policies[\s\S]*?=\s*0/i);
      expect(verify).toMatch(/has_table_privilege\(r\.role,\s*t\.rel,\s*p\.priv\)/i);
      expect(verify).toMatch(/prosecdef\s*=\s*true[\s\S]*?search_path=public, pg_temp[\s\S]*?aclexplode\(COALESCE\(p\.proacl,\s*acldefault\('f',\s*p\.proowner\)\)\)[\s\S]*?=\s*12/i);
      expect(verify).toMatch(/a\.grantee\s*=\s*'postgres'::regrole\s+AND\s+a\.privilege_type\s*=\s*'EXECUTE'/i);
      for (const t of TABLES) {
        expect(verify).toContain(`public.${t}`);
      }
      for (const [name] of RPCS) {
        expect(verify).toContain(`public.${name}(`);
      }
    });
  });
});
