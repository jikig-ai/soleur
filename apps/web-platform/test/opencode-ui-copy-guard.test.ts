import { describe, expect, it } from "vitest";
import { readdirSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { buildOpencodeUiCopyProjection } from "../server/opencode-ui-copy-projection";

const ROOT = resolve(__dirname, "..");

function stripJsComments(source: string): string {
  // Remove block comments and single-line comments (preserving URLs like https://)
  return source
    .replace(/\/\*[\s\S]*?\*\//g, "")
    .replace(/(^|[^:\\])\/\/[^\n]*/g, "$1");
}

const INTERNAL_ID_PATTERNS: readonly RegExp[] = [
  /\bPR\s+[BCD]\b/,
  /\bOD-\d+\b/,
  /\bR[1-6]\b/,
  /\bT4[4-8]\b/,
  /\bW3[189]\b/,
  /\bW40\b/,
  /\bADR-\d+\b/,
  /\bCLO\s+L\d+\b/,
];

const STALE_AND_BANNED_PATTERNS: readonly RegExp[] = [
  /mistral-5-flash/i,
  /\b64\s*MiB\b/i,
  /\bhard\s+cap\b/i,
  /SOC\s*2\s+certified/i,
  /ISO\s*27001/i,
  /HIPAA\s+compliant/i,
  /GDPR\s+certified/i,
];

const HARDCODED_JSX_LITERALS: readonly RegExp[] = [
  /deepseek-v4\.1-flash/i,
  /\b512\s*MiB\b/i,
  /google-vertex\/global/i,
];

const UNPREFIXED_LOW_CONTRAST_CLASSES: readonly RegExp[] = [
  /(?<!dark:)text-(?:red|amber|emerald|green|yellow)-400\b/,
  /(?<!dark:)text-amber-700\b/,
];

export function scanCopyViolations(
  content: string,
  options: { checkJsxLiterals?: boolean; checkClasses?: boolean } = {},
): string[] {
  const hits: string[] = [];
  for (const re of INTERNAL_ID_PATTERNS) {
    if (re.test(content)) hits.push(`internal-id:${re.source}`);
  }
  for (const re of STALE_AND_BANNED_PATTERNS) {
    if (re.test(content)) hits.push(`stale-or-banned:${re.source}`);
  }
  if (options.checkJsxLiterals) {
    for (const re of HARDCODED_JSX_LITERALS) {
      if (re.test(content)) hits.push(`hardcoded-jsx-literal:${re.source}`);
    }
  }
  if (options.checkClasses) {
    for (const re of UNPREFIXED_LOW_CONTRAST_CLASSES) {
      if (re.test(content)) hits.push(`low-contrast-class:${re.source}`);
    }
  }
  return hits;
}

describe("Guard 2 — W31 UI copy projection, internal-ID scrub, OD-02 isolation, and AA contrast classes", () => {
  it("positive self-test: catches dirty strings with internal IDs, stale literals, banned compliance claims, and unprefixed -400 classes", () => {
    expect(scanCopyViolations("Requires PR D before enabling")).toContain(
      "internal-id:\\bPR\\s+[BCD]\\b",
    );
    expect(scanCopyViolations("Uses mistral-5-flash with 64 MiB hard cap")).toEqual(
      expect.arrayContaining([
        "stale-or-banned:mistral-5-flash",
        "stale-or-banned:\\b64\\s*MiB\\b",
        "stale-or-banned:\\bhard\\s+cap\\b",
      ]),
    );
    expect(scanCopyViolations("We are SOC 2 certified and ISO 27001 ready")).toEqual(
      expect.arrayContaining([
        "stale-or-banned:SOC\\s*2\\s+certified",
        "stale-or-banned:ISO\\s*27001",
      ]),
    );
    expect(
      scanCopyViolations('<span className="text-red-400">deepseek-v4.1-flash</span>', {
        checkJsxLiterals: true,
        checkClasses: true,
      }),
    ).toEqual(
      expect.arrayContaining([
        "hardcoded-jsx-literal:deepseek-v4\\.1-flash",
        "low-contrast-class:(?<!dark:)text-(?:red|amber|emerald|green|yellow)-400\\b",
      ]),
    );
  });

  it("scans >= 7 settings components and >= 13 total W31/W38 files with zero violations", () => {
    const settingsDir = resolve(ROOT, "components/settings/opencode");
    const settingsFiles = readdirSync(settingsDir)
      .filter((f) => f.endsWith(".tsx") || f.endsWith(".ts"))
      .map((f) => resolve(settingsDir, f));
    expect(settingsFiles.length).toBeGreaterThanOrEqual(7);

    const jsxFiles = [
      ...settingsFiles,
      resolve(ROOT, "components/chat/opencode-refusal-banner.tsx"),
    ];

    const serverAndApiFiles = [
      resolve(ROOT, "server/opencode-ui-copy-projection.ts"),
      resolve(ROOT, "app/api/services/candidates/[credentialId]/route.ts"),
      resolve(ROOT, "app/api/services/opencode/status/route.ts"),
      resolve(ROOT, "app/api/services/credentials/[apiKeyVersionId]/revoke/route.ts"),
      resolve(ROOT, "app/api/services/opencode/offboard/route.ts"),
    ];

    const allFiles = [...jsxFiles, ...serverAndApiFiles];
    expect(allFiles.length).toBeGreaterThanOrEqual(13);

    for (const file of jsxFiles) {
      const stripped = stripJsComments(readFileSync(file, "utf8"));
      const violations = scanCopyViolations(stripped, {
        checkJsxLiterals: true,
        checkClasses: true,
      });
      expect(violations, `Copy/contrast violation in ${file}`).toEqual([]);
      expect(stripped, `Raw <button> prohibited in ${file}`).not.toMatch(/<button\b/);
    }

    for (const file of serverAndApiFiles) {
      const stripped = stripJsComments(readFileSync(file, "utf8"));
      const violations = scanCopyViolations(stripped, {
        checkJsxLiterals: false,
        checkClasses: false,
      });
      expect(violations, `Internal ID or banned claim in ${file}`).toEqual([]);
    }
  });

  it("live buildOpencodeUiCopyProjection() output has zero internal IDs, banned claims, or public pricing and preserves OD-02 isolation", () => {
    const projection = buildOpencodeUiCopyProjection();
    const raw = JSON.stringify(projection);
    expect(scanCopyViolations(raw)).toEqual([]);
    expect(projection.offeringNames.byok).toBe("Soleur BYOK Execution (OpenRouter)");
    expect(projection.offeringNames.managed).toBe("Soleur-Managed Execution");
    expect(projection.managedComingLaterNotice).not.toMatch(/\$\d+|EUR\s*\d+|€\d+/i);
    expect(projection.managedComingLaterNotice).toContain("10-year");
    expect(projection.managedComingLaterNotice).toContain("7-year");
  });
});
