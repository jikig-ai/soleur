import { describe, it, expect } from "vitest";
import { readFileSync } from "node:fs";
import path from "node:path";

const MIGRATION_PATH = path.join(
  __dirname,
  "../supabase/migrations/200_beta_applications.sql",
);
const DOWN_PATH = path.join(
  __dirname,
  "../supabase/migrations/200_beta_applications.down.sql",
);

const sql = readFileSync(MIGRATION_PATH, "utf-8");
const downSql = readFileSync(DOWN_PATH, "utf-8");

const code = sql
  .split("\n")
  .filter((l) => !l.trim().startsWith("--"))
  .join("\n");

const EXPECTED_COLUMNS = [
  "id",
  "product_name",
  "product_url",
  "stage",
  "mrr_band",
  "team_size_band",
  "has_developer",
  "github_ownership",
  "hosting",
  "trigger",
  "trigger_other",
  "launch_date",
  "email",
  "created_at",
] as const;

describe("migration 200: beta_applications intake table", () => {
  it("creates public.beta_applications with RLS enabled", () => {
    expect(sql).toContain("CREATE TABLE IF NOT EXISTS public.beta_applications");
    expect(sql).toContain(
      "ALTER TABLE public.beta_applications ENABLE ROW LEVEL SECURITY",
    );
  });

  it("defines zero CREATE POLICY statements (deny-all for anon and authenticated)", () => {
    expect(code).not.toMatch(/CREATE\s+POLICY/i);
  });

  it("revokes ALL privileges from PUBLIC, anon, and authenticated", () => {
    expect(code).toMatch(
      /REVOKE\s+ALL\s+(?:PRIVILEGES\s+)?ON\s+TABLE\s+public\.beta_applications\s+FROM\s+PUBLIC,\s*anon,\s*authenticated/i,
    );
  });

  it("annotates every column with a GDPR -- LAWFUL_BASIS: comment", () => {
    const createTableMatch = sql.match(
      /CREATE TABLE IF NOT EXISTS public\.beta_applications\s*\(([\s\S]*?)\);/,
    );
    expect(createTableMatch, "CREATE TABLE block not found").not.toBeNull();
    const tableBody = createTableMatch![1];

    for (const col of EXPECTED_COLUMNS) {
      const colLine = tableBody
        .split("\n")
        .find((l) => new RegExp(`^\\s*${col}\\b`).test(l));
      expect(colLine, `missing column ${col}`).toBeDefined();
      expect(colLine, `column ${col} missing -- LAWFUL_BASIS: annotation`).toMatch(
        /--\s*LAWFUL_BASIS:\s*Art\.\s*6\(1\)\(b\)/,
      );
    }
  });

  it("never stores regulated_data, IP address, user agent, or referrer", () => {
    for (const forbidden of [
      "regulated_data",
      "ip_address",
      "user_agent",
      "referrer",
      "referer",
    ]) {
      expect(code).not.toMatch(new RegExp(`\\b${forbidden}\\b`, "i"));
    }
  });

  it("records the CLO 12-month retention period in the migration header", () => {
    expect(sql).toMatch(/12 months/i);
    expect(sql).toContain("created_at");
  });

  it("has a clean down migration dropping public.beta_applications", () => {
    expect(downSql).toContain("DROP TABLE IF EXISTS public.beta_applications");
  });
});
