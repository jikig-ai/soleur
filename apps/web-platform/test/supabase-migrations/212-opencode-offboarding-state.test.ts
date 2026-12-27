import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";

const DIR = path.join(__dirname, "../../supabase/migrations");
const UP = path.join(DIR, "212_opencode_offboarding_state.sql");
const DOWN = path.join(DIR, "212_opencode_offboarding_state.down.sql");
const VERIFY = path.join(
  __dirname,
  "../../supabase/verify/212_opencode_offboarding_state.sql",
);

const read = (p: string): string =>
  existsSync(p) ? readFileSync(p, "utf8") : "";
const stripComments = (s: string): string =>
  s.replace(/\/\*[\s\S]*?\*\//g, "").replace(/--[^\n]*/g, "");

const raw = read(UP);
const up = stripComments(raw);
const down = stripComments(read(DOWN));
const verify = stripComments(read(VERIFY));

describe("migration 212_opencode_offboarding_state (W38)", () => {
  it("ships paired up, down, and verify SQL files", () => {
    expect(existsSync(UP)).toBe(true);
    expect(existsSync(DOWN)).toBe(true);
    expect(existsSync(VERIFY)).toBe(true);
  });

  it("checks preconditions across 207-211 and enforces RLS, zero policies, table/sequence revokes, LAWFUL_BASIS, and RETENTION headers", () => {
    for (const rel of [
      "public.organizations",
      "public.workspaces",
      "public.users",
      "public.api_key_versions",
      "public.opencode_residency_policies",
      "public.customer_authorization_grants",
      "public.opencode_budget_policies",
      "public.opencode_cap_reservations",
      "public.opencode_usage_events",
    ]) {
      expect(up).toMatch(
        new RegExp(`to_regclass\\(\\s*'${rel.replace(".", "\\.")}'\\s*\\)`, "i"),
      );
    }

    expect(raw).toMatch(/--\s*LAWFUL_BASIS:/i);
    expect(raw).toMatch(/--\s*RETENTION:/i);
    expect(raw).toMatch(/--\s*soleur:no-data-api:\s*public\.opencode_offboarding_states\b/);
    expect(raw).toMatch(/--\s*soleur:no-data-api:\s*public\.opencode_offboarding_events\b/);
    expect(raw).toMatch(/--\s*soleur:no-data-api:\s*public\.opencode_offboarding_events_id_seq\b/);

    expect(up).toMatch(/ALTER\s+TABLE\s+public\.opencode_offboarding_states\s+ENABLE\s+ROW\s+LEVEL\s+SECURITY/i);
    expect(up).toMatch(/ALTER\s+TABLE\s+public\.opencode_offboarding_events\s+ENABLE\s+ROW\s+LEVEL\s+SECURITY/i);
    expect(up).not.toMatch(/FORCE\s+ROW\s+LEVEL\s+SECURITY/i);
    expect(up).not.toMatch(/CREATE\s+POLICY\b/i);

    expect(up).toMatch(/REVOKE\s+ALL\s+ON\s+TABLE\s+public\.opencode_offboarding_states\s+FROM\s+PUBLIC,\s*anon,\s*authenticated,\s*service_role/i);
    expect(up).toMatch(/REVOKE\s+ALL\s+ON\s+TABLE\s+public\.opencode_offboarding_events\s+FROM\s+PUBLIC,\s*anon,\s*authenticated,\s*service_role/i);
    expect(up).toMatch(/REVOKE\s+ALL\s+ON\s+SEQUENCE\s+public\.opencode_offboarding_events_id_seq\s+FROM\s+PUBLIC,\s*anon,\s*authenticated,\s*service_role/i);
  });

  it("defines fail-closed confirmed and legal-hold CHECK constraints, opaque legal_hold_reference_id regex, and WORM trigger", () => {
    expect(up).toMatch(/CONSTRAINT\s+opencode_offboarding_confirmed_guard_chk\s+CHECK/i);
    expect(up).toMatch(/CONSTRAINT\s+opencode_offboarding_legal_hold_chk\s+CHECK/i);
    expect(up).toMatch(/legal_hold_reference_id\s+~\s+'\^\[A-Za-z0-9\]\[A-Za-z0-9\._:-\]\{0,127\}\$'/);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.guard_opencode_offboarding_events_worm\s*\(\s*\)/i);
    expect(up).toMatch(/CREATE\s+TRIGGER\s+opencode_offboarding_events_worm\s+BEFORE\s+UPDATE\s+OR\s+DELETE\s+ON\s+public\.opencode_offboarding_events/i);
    expect(up).toMatch(/REVOKE\s+ALL\s+ON\s+FUNCTION\s+public\.guard_opencode_offboarding_events_worm\s*\(\s*\)\s*FROM\s+PUBLIC,\s*anon,\s*authenticated,\s*service_role/i);
  });

  it("declares all 6 STABLE read-back RPCs (SETOF for nullable rows, 14 users-FK tables in legal-hold check) and 3 mutating/atomic RPCs with sorted advisory locks and worm_bypass reset", () => {
    const stableRpcs = [
      "read_opencode_workspace_presence",
      "read_opencode_active_residency_policy",
      "read_opencode_authorization_grants",
      "read_opencode_cap_status",
      "read_opencode_offboarding_state",
      "has_active_opencode_legal_hold_for_user",
    ];
    for (const fn of stableRpcs) {
      const m = up.match(
        new RegExp(`CREATE\\s+OR\\s+REPLACE\\s+FUNCTION\\s+public\\.${fn}\\b[\\s\\S]*?\\$\\$;`, "i"),
      );
      expect(m, `${fn} missing`).not.toBeNull();
      expect(m![0]).toMatch(/\bSTABLE\b/i);
      expect(m![0]).toMatch(/SECURITY\s+DEFINER/i);
      expect(m![0]).toMatch(/SET\s+search_path\s*=\s*public,\s*pg_temp/i);
      expect(m![0]).toMatch(/IF\s+auth\.uid\(\)\s+IS\s+NOT\s+NULL\s+THEN/i);
      expect(up).toMatch(
        new RegExp(`REVOKE\\s+ALL\\s+ON\\s+FUNCTION\\s+public\\.${fn}\\([^)]*\\)\\s*FROM\\s+PUBLIC,\\s*anon,\\s*authenticated`, "i"),
      );
      expect(up).toMatch(
        new RegExp(`GRANT\\s+EXECUTE\\s+ON\\s+FUNCTION\\s+public\\.${fn}\\([^)]*\\)\\s*TO\\s+service_role`, "i"),
      );
    }

    // Nullable single-row read RPCs must use RETURNS SETOF (PostgREST composite NULL trap)
    for (const fn of [
      "read_opencode_active_residency_policy",
      "read_opencode_authorization_grants",
      "read_opencode_offboarding_state",
    ]) {
      const m = up.match(
        new RegExp(`CREATE\\s+OR\\s+REPLACE\\s+FUNCTION\\s+public\\.${fn}\\b[\\s\\S]*?AS\\s+\\$\\$`, "i"),
      );
      expect(m?.[0] ?? "", `${fn} must return SETOF`).toMatch(/RETURNS\s+SETOF\b/i);
    }

    // Legal-hold check covers all 14 users-FK tables across 207-212
    const holdBody =
      up.match(
        /CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.has_active_opencode_legal_hold_for_user\b[\s\S]*?\$\$;/i,
      )?.[0] ?? "";
    for (const tbl of [
      "opencode_offboarding_states",
      "opencode_offboarding_events",
      "api_key_versions",
      "api_key_leases",
      "api_key_lifecycle_events",
      "opencode_residency_policies",
      "opencode_residency_events",
      "customer_authorization_grants",
      "customer_authorization_events",
      "customer_authorization_receipts",
      "opencode_budget_policies",
      "opencode_cap_reservations",
      "opencode_cap_events",
      "opencode_usage_events",
      "workspace_members",
    ]) {
      expect(holdBody, `has_active_opencode_legal_hold_for_user missing ${tbl}`).toMatch(
        new RegExp(`public\\.${tbl}\\b`, "i"),
      );
    }

    // 3 mutating/atomic RPCs use advisory locks; atomic anonymise resets app.worm_bypass
    for (const fn of [
      "upsert_opencode_offboarding_state",
      "set_opencode_legal_hold",
      "anonymise_opencode_all_with_legal_hold_guard",
    ]) {
      const m = up.match(
        new RegExp(`CREATE\\s+OR\\s+REPLACE\\s+FUNCTION\\s+public\\.${fn}\\b[\\s\\S]*?\\$\\$;`, "i"),
      );
      expect(m, `${fn} missing`).not.toBeNull();
      expect(m![0]).toMatch(/pg_advisory_xact_lock\s*\(\s*hashtext\s*\(\s*'opencode_offboarding:'/i);
      expect(m![0]).toMatch(/SECURITY\s+DEFINER/i);
      expect(m![0]).toMatch(/SET\s+search_path\s*=\s*public,\s*pg_temp/i);
      expect(m![0]).toMatch(/IF\s+auth\.uid\(\)\s+IS\s+NOT\s+NULL\s+THEN/i);
      expect(up).toMatch(
        new RegExp(`REVOKE\\s+ALL\\s+ON\\s+FUNCTION\\s+public\\.${fn}\\([^)]*\\)\\s*FROM\\s+PUBLIC,\\s*anon,\\s*authenticated`, "i"),
      );
      expect(up).toMatch(
        new RegExp(`GRANT\\s+EXECUTE\\s+ON\\s+FUNCTION\\s+public\\.${fn}\\([^)]*\\)\\s*TO\\s+service_role`, "i"),
      );
    }

    const anonBody =
      up.match(
        /CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.anonymise_opencode_all_with_legal_hold_guard\b[\s\S]*?\$\$;/i,
      )?.[0] ?? "";
    expect(anonBody).toMatch(/ORDER\s+BY\s+workspace_id\s+ASC/i);
    expect(anonBody).toMatch(/has_active_opencode_legal_hold_for_user\s*\(\s*p_user_id\s*\)/i);
    expect(anonBody).toMatch(/set_config\s*\(\s*'app\.worm_bypass'\s*,\s*'1'\s*,\s*true\s*\)/i);
    expect(anonBody).toMatch(/set_config\s*\(\s*'app\.worm_bypass'\s*,\s*''\s*,\s*true\s*\)/i);
    expect(anonBody).toMatch(/anonymise_opencode_cap_ledger\s*\(\s*p_user_id\s*\)/i);
    expect(anonBody).toMatch(/anonymise_opencode_customer_authorization\s*\(\s*p_user_id\s*\)/i);
    expect(anonBody).toMatch(/anonymise_opencode_residency_policy\s*\(\s*p_user_id\s*\)/i);
    expect(anonBody).toMatch(/anonymise_opencode_credential_lifecycle\s*\(\s*p_user_id\s*\)/i);
  });

  it("refuses down migration on non-empty tables under ACCESS EXCLUSIVE lock and provides quote-free verify sentinel", () => {
    expect(down).toMatch(/212 down refused/i);
    expect(down).toMatch(/LOCK\s+TABLE\s+public\.opencode_offboarding_events\s+IN\s+ACCESS\s+EXCLUSIVE\s+MODE/i);
    expect(down).toMatch(/LOCK\s+TABLE\s+public\.opencode_offboarding_states\s+IN\s+ACCESS\s+EXCLUSIVE\s+MODE/i);
    expect(down).toMatch(/IF\s+to_regclass\(\s*'public\.opencode_offboarding_events'\s*\)\s+IS\s+NOT\s+NULL\s+THEN[\s\S]*?DROP\s+TRIGGER\s+IF\s+EXISTS\s+opencode_offboarding_events_worm/i);
    expect(verify).not.toContain('"');
    expect(verify).toMatch(/mig212_tables_exist/);
    expect(verify).toMatch(/mig212_rls_enabled_never_forced/);
    expect(verify).toMatch(/mig212_rpcs_present_and_service_role_only/);
    expect(verify).toMatch(/mig212_worm_guard_present/);
  });
});
