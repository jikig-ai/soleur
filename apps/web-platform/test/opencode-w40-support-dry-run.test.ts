import { describe, expect, it } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";

const REPO_ROOT = resolve(__dirname, "../../..");

const RUNBOOK_PATH = resolve(
  REPO_ROOT,
  "knowledge-base/engineering/operations/runbooks/opencode-byok-support.md",
);
const EVIDENCE_PATH = resolve(
  REPO_ROOT,
  "knowledge-base/engineering/operations/references/opencode-w40-dark-dry-run-evidence.md",
);
const UNIT_ECON_PATH = resolve(
  REPO_ROOT,
  "knowledge-base/finance/opencode-byok-exception-unit-economics.md",
);

const TEMPLATE_PATHS = [
  resolve(
    REPO_ROOT,
    "knowledge-base/support/templates/opencode-byok-cohort-activation-and-day14-30.md",
  ),
  resolve(
    REPO_ROOT,
    "knowledge-base/support/templates/opencode-byok-cap-block-and-unknown-exposure.md",
  ),
  resolve(
    REPO_ROOT,
    "knowledge-base/support/templates/opencode-byok-incident-and-4h-update.md",
  ),
  resolve(
    REPO_ROOT,
    "knowledge-base/support/templates/opencode-byok-offboarding-multistate-readback.md",
  ),
] as const;

function extractFencedCustomerBlocks(md: string): string[] {
  const blocks: string[] = [];
  const re = /```(?:text|markdown)\n([\s\S]*?)```/g;
  let match: RegExpExecArray | null;
  while ((match = re.exec(md)) !== null) {
    blocks.push(match[1]);
  }
  return blocks;
}

const CUSTOMER_BANNED_PATTERNS: readonly RegExp[] = [
  /\bPR\s+[BCD]\b/,
  /\bOD-\d+\b/,
  /\bR[1-6]\b/,
  /\bT4[4-8]\b/,
  /\bW3[189]\b/,
  /\bW40\b/,
  /\bADR-\d+\b/,
  /\bCLO\s+L\d+\b/,
  /mistral-5-flash/i,
  /\b64\s*MiB\b/i,
  /\bhard\s+cap\b/i,
  /SOC\s*2\s+certified/i,
  /ISO\s*27001/i,
  /HIPAA\s+compliant/i,
  /GDPR\s+certified/i,
  /OPERATOR-ONLY/i,
  /\bSTOP:/,
];

describe("W40 support readiness & W39 unit economics dark dry run", () => {
  it("W40 support runbook defines zero-SSH primary probes, CET/CEST non-SLA subordinate to GDPR statutory clocks, CTO escalation, and 30-day cohort clock", () => {
    expect(existsSync(RUNBOOK_PATH)).toBe(true);
    const md = readFileSync(RUNBOOK_PATH, "utf8");
    expect(md).toMatch(/09:00[–-]18:00\s+CET\/CEST/);
    expect(md).toMatch(/Art\.\s*33.*72/i);
    expect(md).toMatch(/Art\.\s*12\(3\)/i);
    expect(md).toMatch(/judicial remedy/i);
    expect(md).toMatch(/30-day/i);
    expect(md).toMatch(/CTO/i);
    expect(md).toMatch(/zero-SSH|without SSH|no SSH/i);
  });

  it("all 4 W40 customer templates keep operator preambles outside fenced blocks, include Say/Never say tables, use team voice & UTC+CET/CEST, and pass copy hygiene", () => {
    for (const file of TEMPLATE_PATHS) {
      expect(existsSync(file), `Missing template ${file}`).toBe(true);
      const md = readFileSync(file, "utf8");
      expect(md, `Missing Say / Never say table in ${file}`).toMatch(
        /\|\s*Say\s*\|\s*Never say\s*\|/i,
      );
      expect(md, `Missing Art. 33 72h operator preamble in ${file}`).toMatch(
        /Art\.\s*33.*72/i,
      );

      const blocks = extractFencedCustomerBlocks(md);
      expect(blocks.length, `Expected fenced customer blocks in ${file}`).toBeGreaterThanOrEqual(1);

      for (const block of blocks) {
        for (const pattern of CUSTOMER_BANNED_PATTERNS) {
          expect(block, `Banned token ${pattern} leaked into customer block of ${file}`).not.toMatch(
            pattern,
          );
        }
        expect(block, `Missing UTC timezone in ${file}`).toMatch(/\bUTC\b/);
        expect(block, `Missing CET/CEST timezone in ${file}`).toMatch(/CET\/CEST/);
        expect(block, `Missing team voice in ${file}`).toMatch(/\b(?:we|the Soleur team)\b/i);
      }
    }

    const offboardingMd = readFileSync(TEMPLATE_PATHS[3], "utf8");
    expect(offboardingMd).toContain("legal@jikigai.com");
    expect(offboardingMd).toContain("Jikigai operates Soleur");
    expect(offboardingMd).toMatch(/judicial remedy/i);
    expect(offboardingMd).toMatch(/Layer 1/i);
    expect(offboardingMd).toMatch(/Layer 2/i);
    expect(offboardingMd).toMatch(/Layer 3/i);
    expect(offboardingMd).toMatch(/Layer 4/i);
  });

  it("synthetic multi-state dry run populates placeholders cleanly with zero unresolved tokens or banned leaks", () => {
    const syntheticValues: Record<string, string> = {
      "[PARTNER_CONTACT]": "Alex Rivera (Synthetic Test)",
      "[WORKSPACE_NAME]": "Acme Synthetic Workspace",
      "[COHORT_START_UTC]": "2026-12-24 09:00 UTC (10:00 CET/CEST)",
      "[DAY14_UTC]": "2027-01-07 09:00 UTC (10:00 CET/CEST)",
      "[DAY30_UTC]": "2027-01-23 09:00 UTC (10:00 CET/CEST)",
      "[MONTHLY_CAP_USD]": "$100.00",
      "[BILLING_PERIOD_UTC]": "2026-12",
      "[CURRENT_SPEND_OR_UNAVAILABLE]": "Spend unavailable",
      "[BLOCK_REASON]": "an open spend-reconciliation hold",
      "[INCIDENT_SUMMARY]": "OpenRouter upstream timeout prevented spend settlement",
      "[NEXT_UPDATE_UTC]": "2026-12-24 16:00 UTC (17:00 CET/CEST)",
      "[LAYER1_STATE]": "confirmed",
      "[LAYER2_STATE]": "pending customer revocation at OpenRouter",
      "[LAYER3_STATE]": "confirmed",
      "[LAYER4_STATE]": "pending (legal preservation hold active)",
      "[TIMESTAMP_UTC]": "2026-12-24 12:00 UTC (13:00 CET/CEST)",
    };

    for (const file of TEMPLATE_PATHS) {
      const blocks = extractFencedCustomerBlocks(readFileSync(file, "utf8"));
      for (const block of blocks) {
        let rendered = block;
        for (const [token, val] of Object.entries(syntheticValues)) {
          rendered = rendered.split(token).join(val);
        }
        expect(rendered, `Unresolved placeholder in ${file}`).not.toMatch(/\[[A-Z0-9_]+\]/);
        for (const pattern of CUSTOMER_BANNED_PATTERNS) {
          expect(rendered).not.toMatch(pattern);
        }
      }
    }

    expect(existsSync(EVIDENCE_PATH)).toBe(true);
    const evidenceMd = readFileSync(EVIDENCE_PATH, "utf8");
    expect(evidenceMd).toMatch(/\$0\.00/);
    expect(evidenceMd).toMatch(/synthetic/i);
  });

  it("W39 unit economics document records parameterized labor/fee sensitivity, $0.00 spend, <40% cost-to-serve check, Segment B warning, and unpromoted W10 WARN", () => {
    expect(existsSync(UNIT_ECON_PATH)).toBe(true);
    const md = readFileSync(UNIT_ECON_PATH, "utf8");
    expect(md).toContain("$50/h");
    expect(md).toContain("$100/h");
    expect(md).toContain("$150/h");
    expect(md).toContain("$100/mo");
    expect(md).toContain("$250/mo");
    expect(md).toContain("$500/mo");
    expect(md).toContain("$0.00");
    expect(md).toContain("<40%");
    expect(md).toMatch(/Segment B/i);
    expect(md).toMatch(/WARN/);
  });
});
