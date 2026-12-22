import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";

const DIR = path.join(__dirname, "../../supabase/migrations");
const UP = path.join(DIR, "208_opencode_residency_policy.sql");
const DOWN = path.join(DIR, "208_opencode_residency_policy.down.sql");
const VERIFY = path.join(
  __dirname,
  "../../supabase/verify/208_opencode_residency_policy.sql",
);

const read = (p: string): string =>
  existsSync(p) ? readFileSync(p, "utf8") : "";
const stripComments = (s: string): string =>
  s.replace(/\/\*[\s\S]*?\*\//g, "").replace(/--[^\n]*/g, "");

const raw = read(UP);
const up = stripComments(raw);
const down = stripComments(read(DOWN));
const verify = stripComments(read(VERIFY));

describe("migration 208_opencode_residency_policy (W11/W44)", () => {
  it("ships paired up, down, and verify SQL files", () => {
    expect(existsSync(UP)).toBe(true);
    expect(existsSync(DOWN)).toBe(true);
    expect(existsSync(VERIFY)).toBe(true);
  });

  it("enforces fail-closed default eu_eligible = false, expected-version locking, one active policy per workspace/type, and append-only events", () => {
    expect(up).not.toMatch(/^\s*BEGIN\s*;/im);
    expect(up).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(up).toMatch(/eu_eligible\s+boolean\s+NOT\s+NULL\s+DEFAULT\s+false/i);
    expect(up).toMatch(/opencode_residency_policies_one_active_uniq/i);
    expect(up).toMatch(/old_payload_sha256/i);
    expect(up).toMatch(/new_payload_sha256/i);
    expect(up).toMatch(/upsert_opencode_residency_policy/i);
    expect(up).toMatch(/anonymise_opencode_residency_policy/i);
    expect(up).toMatch(/CREATE\s+TRIGGER\s+opencode_residency_events_worm/i);
    expect(raw).toMatch(/--\s*LAWFUL_BASIS:/i);
  });

  it("enables RLS (never FORCE), denies direct client access, and refuses non-empty down migration", () => {
    expect(up).toMatch(
      /ALTER\s+TABLE\s+public\.opencode_residency_policies\s+ENABLE\s+ROW\s+LEVEL\s+SECURITY/i,
    );
    expect(up).toMatch(
      /ALTER\s+TABLE\s+public\.opencode_residency_events\s+ENABLE\s+ROW\s+LEVEL\s+SECURITY/i,
    );
    expect(up).not.toMatch(/\bFORCE\s+ROW\s+LEVEL\s+SECURITY\b/i);
    expect(down).toMatch(/208 down refused/i);
    expect(down).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
    expect(verify).toMatch(/opencode_residency_policies/);
    expect(verify).toMatch(/opencode_residency_events/);
  });
});
