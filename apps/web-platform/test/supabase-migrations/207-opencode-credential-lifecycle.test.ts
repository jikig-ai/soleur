import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";

const DIR = path.join(__dirname, "../../supabase/migrations");
const UP = path.join(DIR, "207_opencode_credential_lifecycle.sql");
const DOWN = path.join(DIR, "207_opencode_credential_lifecycle.down.sql");
const VERIFY = path.join(
  __dirname,
  "../../supabase/verify/207_opencode_credential_lifecycle.sql",
);

const read = (p: string): string =>
  existsSync(p) ? readFileSync(p, "utf8") : "";
const stripComments = (s: string): string =>
  s.replace(/\/\*[\s\S]*?\*\//g, "").replace(/--[^\n]*/g, "");

const raw = read(UP);
const up = stripComments(raw);
const down = stripComments(read(DOWN));
const verify = stripComments(read(VERIFY));

const TABLES = [
  "api_key_versions",
  "api_key_leases",
  "api_key_lifecycle_events",
] as const;

describe("migration 207_opencode_credential_lifecycle (T44/T45/W44)", () => {
  it("ships paired up, down, and verify SQL files", () => {
    expect(existsSync(UP)).toBe(true);
    expect(existsSync(DOWN)).toBe(true);
    expect(existsSync(VERIFY)).toBe(true);
  });

  it("has no top-level BEGIN/COMMIT, pins lock_timeout = '5s', checks FK preconditions, and inserts zero seed rows", () => {
    expect(up).not.toMatch(/^\s*BEGIN\s*;/im);
    expect(up).not.toMatch(/^\s*COMMIT\s*;/im);
    expect(up).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(up).toMatch(/to_regclass\(\s*'public\.workspaces'\s*\)/i);
    expect(up).toMatch(/to_regclass\(\s*'public\.organizations'\s*\)/i);
    expect(up).toMatch(/to_regclass\(\s*'public\.users'\s*\)/i);
    const outsideBodies = up.replace(
      /\$([A-Za-z_][A-Za-z0-9_]*)?\$[\s\S]*?\$\1\$/g,
      " ",
    );
    expect(outsideBodies).not.toMatch(/\bINSERT\s+INTO\b/i);
  });

  it("does NOT modify public.api_keys or api_keys_provider_check (CTO T44)", () => {
    expect(up).not.toMatch(/ALTER\s+TABLE\s+(?:public\.)?api_keys\b/i);
    expect(up).not.toMatch(/api_keys_provider_check/i);
  });

  it("enforces T45 candidate TTLs, single-live-candidate unique index, partial user-FK indexes, and ciphertext NULLing on promotion/expiry", () => {
    expect(up).toMatch(/status\s+text\s+NOT\s+NULL\s+CHECK\s*\(\s*status\s+IN\s*\([\s\S]*?'CANDIDATE_UNVALIDATED'[\s\S]*?'STORED_INACTIVE'[\s\S]*?'SUPERSEDED_UNPROMOTED'[\s\S]*?'EXPIRED_UNVALIDATED'[\s\S]*?'EXPIRED_INACTIVE'/i);
    expect(up).toMatch(/CREATE\s+UNIQUE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+api_key_versions_single_live_candidate_uniq\s+ON\s+public\.api_key_versions/i);
    expect(up).toMatch(/CREATE\s+UNIQUE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+api_key_versions_single_active_uniq\s+ON\s+public\.api_key_versions/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+api_key_versions_owner_user_idx\s+ON\s+public\.api_key_versions\s*\(\s*credential_owner_user_id\s*\)\s+WHERE\s+credential_owner_user_id\s+IS\s+NOT\s+NULL/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+api_key_leases_actor_user_idx\s+ON\s+public\.api_key_leases\s*\(\s*actor_user_id\s*\)\s+WHERE\s+actor_user_id\s+IS\s+NOT\s+NULL/i);
    expect(up).toMatch(/CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+api_key_lifecycle_events_actor_user_idx\s+ON\s+public\.api_key_lifecycle_events\s*\(\s*actor_user_id\s*\)\s+WHERE\s+actor_user_id\s+IS\s+NOT\s+NULL/i);
    expect(up).toMatch(/interval\s+'15 minutes'/i);
    expect(up).toMatch(/interval\s+'24 hours'/i);
    expect(up).toMatch(/encrypted_key\s*=\s*NULL/i);
  });

  it("enforces actor membership, T44 delete/revoke ownership, rotation content_scope lock, and safe Art-17 anonymization", () => {
    const memberRpcs = [
      "mint_opencode_credential_candidate",
      "store_opencode_credential_candidate",
      "promote_opencode_credential_version",
      "revoke_opencode_credential_version",
    ];
    for (const fn of memberRpcs) {
      const m = up.match(
        new RegExp(
          `CREATE\\s+OR\\s+REPLACE\\s+FUNCTION\\s+public\\.${fn}\\b[\\s\\S]*?\\$\\$;`,
          "i",
        ),
      );
      expect(m, `missing CREATE OR REPLACE FUNCTION public.${fn}`).not.toBeNull();
      const body = m?.[0] ?? "";
      expect(body).toMatch(/IF\s+p_actor_user_id\s+IS\s+NULL\s+THEN/i);
      expect(body).toMatch(/public\.is_workspace_member\s*\(/i);
    }
    expect(up).toMatch(/OR\s+content_scope_id\s+IS\s+DISTINCT\s+FROM\s+p_content_scope_id/i);
    expect(up).toMatch(/p_target_status\s*=\s*'DELETED'[\s\S]*?v_row\.credential_owner_user_id\s+IS\s+DISTINCT\s+FROM\s+p_actor_user_id/i);
    expect(up).toMatch(/p_target_status\s*=\s*'REVOKED_LOCAL'[\s\S]*?public\.is_workspace_owner\s*\(\s*v_row\.workspace_id\s*,\s*p_actor_user_id\s*\)/i);
    expect(up).toMatch(/IF\s+v_row\.status\s*=\s*'REVOKED_LOCAL'\s+AND\s+p_target_status\s*=\s*'REVOKED_LOCAL'\s+THEN\s+RETURN\s+v_row;/i);
    const anonBody =
      up.match(
        /CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.anonymise_opencode_credential_lifecycle\b[\s\S]*?\$\$;/i,
      )?.[0] ?? "";
    expect(anonBody).toMatch(/UPDATE\s+public\.api_key_leases\s+l[\s\S]*?FROM\s+public\.api_key_versions\s+v[\s\S]*?v\.credential_owner_user_id\s*=\s*p_user_id[\s\S]*?l\.status\s*=\s*'ISSUED'/i);
    expect(anonBody).toMatch(/local_state\s*=\s*CASE[\s\S]*?WHEN\s+status\s+IN\s*\(\s*'CANDIDATE_UNVALIDATED'\s*,\s*'STORED_INACTIVE'\s*,\s*'ACTIVE'\s*\)\s+THEN\s+'deleted'[\s\S]*?ELSE\s+local_state/i);
  });

  it("enables RLS (never FORCE), denies anon/authenticated table access, and grants non-ciphertext DSAR SELECT only", () => {
    for (const t of TABLES) {
      expect(up).toMatch(
        new RegExp(
          `ALTER\\s+TABLE\\s+public\\.${t}\\s+ENABLE\\s+ROW\\s+LEVEL\\s+SECURITY\\s*;`,
          "i",
        ),
      );
      expect(up).toMatch(
        new RegExp(
          `REVOKE\\s+ALL\\s+ON\\s+TABLE\\s+public\\.${t}\\s+FROM\\s+PUBLIC\\s*,\\s*anon\\s*,\\s*authenticated\\s*,\\s*service_role\\s*;`,
          "i",
        ),
      );
    }
    expect(up).not.toMatch(/\bFORCE\s+ROW\s+LEVEL\s+SECURITY\b/i);
    expect(up).toMatch(
      /GRANT\s+SELECT\s*\([^)]+\)\s*ON\s+TABLE\s+public\.api_key_versions\s+TO\s+service_role/i,
    );
    const grantLine =
      up.match(
        /GRANT\s+SELECT\s*\([^)]+\)\s*ON\s+TABLE\s+public\.api_key_versions\s+TO\s+service_role/i,
      )?.[0] ?? "";
    expect(grantLine).not.toMatch(/encrypted_key|auth_tag|\biv\b/i);
  });

  it("includes LAWFUL_BASIS annotations, WORM trigger with Art-17 carve-out, and anonymise RPC", () => {
    expect(raw).toMatch(/--\s*LAWFUL_BASIS:/i);
    expect(up).toMatch(/CREATE\s+TRIGGER\s+api_key_lifecycle_events_worm/i);
    expect(up).toMatch(/to_jsonb\(NEW\)/i);
    expect(up).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.anonymise_opencode_credential_lifecycle\s*\(/i);
  });

  it("down migration uses lock_timeout, refuses non-empty stores, guards DROP TRIGGER with to_regclass, and drops hottest tables last", () => {
    expect(down).toMatch(/BEGIN\s*;/i);
    expect(down).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(down).toMatch(/207 down refused/i);
    expect(down).toMatch(/LOCK\s+TABLE\s+public\.api_key_versions\s+IN\s+ACCESS\s+EXCLUSIVE\s+MODE/i);
    expect(down).toMatch(/IF\s+to_regclass\(\s*'public\.api_key_lifecycle_events'\s*\)\s+IS\s+NOT\s+NULL\s+THEN[\s\S]*?DROP\s+TRIGGER\s+IF\s+EXISTS\s+api_key_lifecycle_events_worm\s+ON\s+public\.api_key_lifecycle_events/i);
    expect(down).toMatch(/COMMIT\s*;/i);
  });

  it("verify sentinel checks tables, RLS, non-ciphertext grants, and service-role-only RPCs without double quotes", () => {
    expect(verify).not.toContain('"');
    expect(verify).toMatch(/to_regclass\(\s*'public\.api_key_versions'\s*\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/to_regclass\(\s*'public\.api_key_leases'\s*\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/to_regclass\(\s*'public\.api_key_lifecycle_events'\s*\)\s+IS\s+NOT\s+NULL/i);
    expect(verify).toMatch(/has_column_privilege\(\s*'service_role'\s*,\s*'public\.api_key_versions'\s*,\s*'encrypted_key'\s*,\s*'SELECT'\s*\)/i);
    expect(verify).toMatch(/NOT\s+has_function_privilege\(\s*'authenticated'\s*,\s*p\.oid\s*,\s*'EXECUTE'\s*\)/i);
    expect(verify).toMatch(/'anonymise_opencode_credential_lifecycle'/i);
  });
});
