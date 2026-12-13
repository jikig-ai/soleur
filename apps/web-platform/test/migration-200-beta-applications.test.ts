import { describe, it, expect } from "vitest";
import { readFileSync } from "node:fs";
import path from "node:path";
import contract from "../app/api/apply/apply-form-contract.json";

const MIGRATION_PATH = path.join(
  __dirname,
  "../supabase/migrations/200_beta_applications.sql",
);
const DOWN_PATH = path.join(
  __dirname,
  "../supabase/migrations/200_beta_applications.down.sql",
);
const MIGRATION_201_PATH = path.join(
  __dirname,
  "../supabase/migrations/201_beta_applications_constraints.sql",
);
const DOWN_201_PATH = path.join(
  __dirname,
  "../supabase/migrations/201_beta_applications_constraints.down.sql",
);

const sql = readFileSync(MIGRATION_PATH, "utf-8");
const downSql = readFileSync(DOWN_PATH, "utf-8");
const sql201 = readFileSync(MIGRATION_201_PATH, "utf-8");
const downSql201 = readFileSync(DOWN_201_PATH, "utf-8");

function stripComments(raw: string): string {
  return raw
    .split("\n")
    .map((l) => l.replace(/--.*$/, ""))
    .filter((l) => l.trim().length > 0)
    .join("\n");
}

const code = stripComments(sql);
const downCode = stripComments(downSql);
const code201 = stripComments(sql201);
const downCode201 = stripComments(downSql201);
const combinedCode = `${code}\n${code201}`;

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
  it("creates public.beta_applications with RLS enabled (comment-stripped)", () => {
    expect(code).toContain("CREATE TABLE IF NOT EXISTS public.beta_applications");
    expect(code).toContain(
      "ALTER TABLE public.beta_applications ENABLE ROW LEVEL SECURITY",
    );
  });

  it("defines zero CREATE POLICY statements (deny-all for anon and authenticated)", () => {
    expect(code).not.toMatch(/CREATE\s+POLICY/i);
  });

  it("revokes ALL privileges from PUBLIC, anon, and authenticated and grants to service_role", () => {
    expect(code).toMatch(
      /REVOKE\s+ALL\s+(?:PRIVILEGES\s+)?ON\s+TABLE\s+public\.beta_applications\s+FROM\s+PUBLIC,\s*anon,\s*authenticated/i,
    );
    expect(code).toMatch(
      /GRANT\s+ALL\s+(?:PRIVILEGES\s+)?ON\s+TABLE\s+public\.beta_applications\s+TO\s+service_role/i,
    );
  });

  it("creates indexes on email (Art. 17 erasure) and created_at (12-month purge)", () => {
    expect(code).toMatch(
      /CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+beta_applications_email_idx\s+ON\s+public\.beta_applications\s*\(\s*email\s*\)/i,
    );
    expect(code).toMatch(
      /CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+beta_applications_created_at_idx\s+ON\s+public\.beta_applications\s*\(\s*created_at\s*\)/i,
    );
  });

  it("annotates the closed set of table columns with a GDPR -- LAWFUL_BASIS: comment", () => {
    const createTableMatch = sql.match(
      /CREATE TABLE IF NOT EXISTS public\.beta_applications\s*\(([\s\S]*?)\n\);/,
    );
    expect(createTableMatch, "CREATE TABLE block not found").not.toBeNull();
    const tableBody = createTableMatch![1];

    // Identify every column definition line (excluding table-level CONSTRAINT lines and continuation lines).
    const colLines = tableBody
      .split("\n")
      .filter((l) => /^\s+[a-z_]+\s+(?:uuid|text|timestamptz)\b/.test(l));

    const discoveredCols = colLines.map((l) => l.trim().split(/\s+/)[0]);
    expect(discoveredCols).toEqual([...EXPECTED_COLUMNS]);

    for (const line of colLines) {
      expect(line, `column line missing -- LAWFUL_BASIS: annotation: ${line}`).toMatch(
        /--\s*LAWFUL_BASIS:\s*Art\.\s*6\(1\)\(b\)/,
      );
    }
  });

  it("matches apply-form-contract.json enum allow-lists, length caps, and trigger_other cross-column CHECK", () => {
    const fields = contract.fields as Record<
      string,
      { type: string; required: boolean; maxLength?: number; allowedValues?: string[] }
    >;

    // Enum columns stored in DB (excluding regulated_data and beta_updates_opt_in, which are never stored).
    for (const col of [
      "stage",
      "mrr_band",
      "team_size_band",
      "has_developer",
      "github_ownership",
      "hosting",
      "trigger",
    ]) {
      const allowed = fields[col]?.allowedValues;
      expect(allowed, `contract missing allowedValues for ${col}`).toBeDefined();
      const expectedIn = allowed!.map((v) => `'${v}'`).join(", ");
      expect(code, `SQL CHECK for ${col} drifted from apply-form-contract.json`).toContain(
        `${col} IN (${expectedIn})`,
      );
    }

    // Length caps match contract maxLength 1:1 (across migrations 200 + 201).
    for (const col of ["product_name", "product_url", "trigger_other", "launch_date", "email"]) {
      const maxLen = fields[col]?.maxLength;
      expect(maxLen, `contract missing maxLength for ${col}`).toBeDefined();
      expect(combinedCode, `SQL maxLength for ${col} drifted from apply-form-contract.json`).toMatch(
        new RegExp(`char_length\\(${col}\\)\\s+BETWEEN\\s+\\d+\\s+AND\\s+${maxLen}\\b`),
      );
    }

    expect(combinedCode).toContain("email = lower(email)");
    expect(code201).toContain("ADD CONSTRAINT beta_applications_trigger_other_match");
  });

  it("never stores regulated_data, IP address, user agent, or referrer", () => {
    for (const forbidden of [
      "regulated_data",
      "ip_address",
      "user_agent",
      "referrer",
      "referer",
    ]) {
      expect(combinedCode).not.toMatch(new RegExp(`\\b${forbidden}\\b`, "i"));
    }
  });

  it("records the CLO 12-month retention period in the migration header", () => {
    expect(sql).toMatch(/12 months/i);
    expect(sql).toContain("created_at");
  });

  it("has clean down migrations dropping public.beta_applications and 201 constraints (comment-stripped)", () => {
    expect(downCode).toContain("DROP TABLE IF EXISTS public.beta_applications");
    expect(downCode201).toContain("DROP CONSTRAINT IF EXISTS beta_applications_trigger_other_match");
  });
});
