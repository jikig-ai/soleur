import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import path from "node:path";
import { collapseSql, stripSqlComments } from "../helpers/sql-lex";

// Migration-shape test for 215_workspace_repo_disconnected_at.sql (#14806). Offline text lint of what the live cases cannot
// see: the lock timeout, the frozen 081 body and the absence of a grant. Behaviour is proven on real Postgres by
// test/rls-fuzz/workspace-repo-disconnected-at.integration.test.ts.
const MIG = path.join(__dirname, "../../supabase/migrations");
const raw = (f: string): string => readFileSync(path.join(MIG, f), "utf8");
const exec = (s: string): string => collapseSql(stripSqlComments(s));
const up = exec(raw("215_workspace_repo_disconnected_at.sql"));
const down = exec(raw("215_workspace_repo_disconnected_at.down.sql"));

/** The anonymise function's CREATE statement, comments and layout removed. */
const anonymise = (sql: string): string =>
  sql.match(/CREATE OR REPLACE FUNCTION public\.anonymise_organization_membership\([\s\S]*?\$\$[\s\S]*?\$\$;/i)?.[0] ?? "";
const original = anonymise(exec(raw("081_anonymise_null_workspace_installation.sql")));

describe("migration 215_workspace_repo_disconnected_at", () => {
  it.each([["up", up], ["down", down]])("%s: a 5 s lock_timeout comes before the first ALTER TABLE", (_n, sql) => {
    const lock = sql.search(/SET LOCAL lock_timeout\s*=\s*'5s'\s*;/i);
    expect(lock).toBeGreaterThanOrEqual(0);
    expect(sql.search(/\bALTER TABLE\b/i)).toBeGreaterThan(lock);
  });

  it("adds one nullable column without a default, and grants nothing", () => {
    expect(up.match(/\bADD COLUMN\b/gi)).toHaveLength(1);
    expect(up).toMatch(/ADD COLUMN IF NOT EXISTS repo_disconnected_at timestamptz\s*;/i);
    expect(up).not.toMatch(/\bGRANT\b[^;]*\bON (?:TABLE )?(?:public\.)?workspaces\b/i);
  });

  it("the trigger function runs as the caller, with a pinned search_path, and nobody can call it", () => {
    const fn = up.match(/CREATE OR REPLACE FUNCTION public\.stamp_workspace_repo_disconnected\([\s\S]*?\$\$[\s\S]*?\$\$;/i)?.[0] ?? "";
    expect(fn).toMatch(/SET search_path\s*=\s*public\s*,\s*pg_temp/i);
    expect(fn).not.toMatch(/SECURITY DEFINER/i);
    expect(up).toMatch(
      /REVOKE ALL ON FUNCTION public\.stamp_workspace_repo_disconnected\(\)\s*FROM PUBLIC\s*,\s*anon\s*,\s*authenticated\s*,\s*service_role\s*;/i,
    );
  });

  it("account deletion keeps the 081 body, plus the one UPDATE that clears the time", () => {
    expect(original).toMatch(/SECURITY DEFINER/i);
    const added = anonymise(up).match(/UPDATE public\.workspaces w SET repo_disconnected_at\s*=\s*NULL[^;]*;/i)?.[0] ?? "";
    expect(added).toMatch(/NOT EXISTS/i);
    const squash = (s: string): string => s.replace(/\s+/g, "");
    expect(squash(anonymise(up).replace(added, ""))).toBe(squash(original));
  });

  it("the down file restores 081 before it drops the column", () => {
    expect(anonymise(down)).toBe(original);
    expect(down.search(/DROP COLUMN IF EXISTS repo_disconnected_at/i)).toBeGreaterThan(down.indexOf(original));
  });
});
