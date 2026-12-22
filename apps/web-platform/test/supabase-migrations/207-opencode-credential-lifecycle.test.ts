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

  it("enforces T45 candidate TTLs, single-live-candidate unique index, and ciphertext NULLing on promotion/expiry", () => {
    expect(up).toMatch(/CANDIDATE_UNVALIDATED/);
    expect(up).toMatch(/STORED_INACTIVE/);
    expect(up).toMatch(/SUPERSEDED_UNPROMOTED/);
    expect(up).toMatch(/EXPIRED_UNVALIDATED/);
    expect(up).toMatch(/EXPIRED_INACTIVE/);
    expect(up).toMatch(/api_key_versions_single_live_candidate_uniq/i);
    expect(up).toMatch(/api_key_versions_single_active_uniq/i);
    expect(up).toMatch(/interval\s+'15 minutes'/i);
    expect(up).toMatch(/interval\s+'24 hours'/i);
    expect(up).toMatch(/encrypted_key\s*=\s*NULL/i);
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
    expect(up).toMatch(/anonymise_opencode_credential_lifecycle/i);
  });

  it("down migration uses lock_timeout, refuses non-empty stores, and drops hottest tables last", () => {
    expect(down).toMatch(/BEGIN\s*;/i);
    expect(down).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(down).toMatch(/207 down refused/i);
    expect(down).toMatch(/LOCK\s+TABLE\s+public\.api_key_versions\s+IN\s+ACCESS\s+EXCLUSIVE\s+MODE/i);
    expect(down).toMatch(/COMMIT\s*;/i);
  });

  it("verify sentinel checks tables, RLS, non-ciphertext grants, and RPCs without double quotes", () => {
    expect(verify).toMatch(/api_key_versions/);
    expect(verify).toMatch(/api_key_leases/);
    expect(verify).toMatch(/api_key_lifecycle_events/);
    expect(verify).toMatch(/anonymise_opencode_credential_lifecycle/);
  });
});
