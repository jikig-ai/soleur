/**
 * #11637 PR-3c (AC-L10, CTO T2, CLO L-3c-3, Guard 5):
 * Pins `B11_NOTICE_VERSION` in `server/credential-broker/b1-notice-version.ts` to:
 *   1. the YAML frontmatter `notice_version` of `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`;
 *   2. migration 202's SQL `CHECK` regex (`^b11-v[0-9]+(\.[0-9]+)?$`).
 * Also proves `b1-notice-version.ts` is an import-free leaf and tests the Guard 5 mutation row (frontmatter drift reds).
 */
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import { B11_NOTICE_VERSION } from "@/server/credential-broker/b1-notice-version";

const APP_ROOT = join(__dirname, "..", "..");
const REPO_ROOT = join(APP_ROOT, "..", "..");
const NOTICE_PATH = join(REPO_ROOT, "knowledge-base/legal/notices/credential-broker-b11-internal-notice.md");
const MIGRATION_PATH = join(APP_ROOT, "supabase/migrations/202_credential_broker_b1_b11_stores.sql");
const LEAF_PATH = join(APP_ROOT, "server/credential-broker/b1-notice-version.ts");

const SQL_VERSION_RE = /^b11-v[0-9]+(\.[0-9]+)?$/;

export function extractFrontmatterNoticeVersion(markdown: string): string | null {
  const fm = /^---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)/.exec(markdown);
  if (!fm) return null;
  const line = /^notice_version:\s*["']?([^"'\r\n#]+?)["']?\s*(?:#.*)?$/m.exec(fm[1]);
  return line ? line[1].trim() : null;
}

describe("B-11 notice version pin (AC-L10, Guard 5)", () => {
  it("B11_NOTICE_VERSION matches the SQL CHECK regex", () => {
    expect(B11_NOTICE_VERSION).toMatch(SQL_VERSION_RE);
  });

  it("b1-notice-version.ts is an import-free leaf", () => {
    const src = readFileSync(LEAF_PATH, "utf8");
    expect(src).not.toMatch(/\b(?:import|require)\b/);
  });

  it("B11_NOTICE_VERSION equals the YAML frontmatter notice_version in the committed B-11 internal notice", () => {
    expect(existsSync(NOTICE_PATH), `missing B-11 notice document at ${NOTICE_PATH}`).toBe(true);
    const md = readFileSync(NOTICE_PATH, "utf8");
    const docVersion = extractFrontmatterNoticeVersion(md);
    expect(docVersion).not.toBeNull();
    expect(docVersion).toBe(B11_NOTICE_VERSION);
  });

  it("migration 202 declares the matching notice_version CHECK regex", () => {
    expect(existsSync(MIGRATION_PATH), `missing migration 202 at ${MIGRATION_PATH}`).toBe(true);
    const sql = readFileSync(MIGRATION_PATH, "utf8");
    expect(sql).toContain("^b11-v[0-9]+(\\.[0-9]+)?$");
  });

  it("Guard 5 mutation row 1: bumping notice_version in frontmatter without updating B11_NOTICE_VERSION fails parity", () => {
    const drifted = `---\ntitle: "B-11 notice"\nnotice_version: "b11-v99"\n---\nBody\n`;
    expect(extractFrontmatterNoticeVersion(drifted)).not.toBe(B11_NOTICE_VERSION);
    expect(extractFrontmatterNoticeVersion("no frontmatter")).toBeNull();
  });
});
