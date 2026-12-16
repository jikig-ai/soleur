/**
 * Contract & regression suite for Wave 2.4 (#13776 / Epic #13780 / ADR-343):
 * - soleur:gdpr-gate Soleur-authored PQC layer (`crypto-pqc.md`, `NOTICE`, `SKILL.md`)
 * - soleur:legal:legal-compliance-auditor (`[HIGH]` PQC Over-Claim Check)
 * - soleur:legal:legal-document-generator (blanket PQC claim prohibition + TOM default + disclaimer preservation)
 * - soleur:legal:clo (GDPR Art. 32 evolving "state of the art" / EU PQC Roadmap + zero premature public claims)
 *
 * Threat model: accidental regression (escalating PQC checks to Critical, silent deletion,
 * provenance falsification into lifted-files, polarity inversion, section drift, or HTML-commented
 * clause hiding during future prose edits).
 */
import { describe, expect, test } from "bun:test";
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { PLUGIN_ROOT, parseComponent } from "./helpers";

export interface LegalGuardrailFailure {
  artifact: string;
  rule: string;
  reason: string;
}

export interface LegalGuardrailEvaluation {
  failures: LegalGuardrailFailure[];
  rulesEvaluated: number;
}

export const PQC_LEGAL_TARGET_ARTIFACTS = [
  "skills/gdpr-gate/references/layers/crypto-pqc.md",
  "skills/gdpr-gate/NOTICE",
  "skills/gdpr-gate/SKILL.md",
  "agents/legal/legal-compliance-auditor.md",
  "agents/legal/legal-document-generator.md",
  "agents/legal/clo.md",
] as const;

export type PqcLegalArtifactPath = (typeof PQC_LEGAL_TARGET_ARTIFACTS)[number];

interface GuardrailRule {
  id: string;
  /** Target markdown heading prefix to scope the check (whole body when omitted). */
  section?: string;
  /** When true, evaluate against raw text (including YAML frontmatter and HTML comments). */
  raw?: boolean;
  pattern: RegExp;
  reason: string;
  mustNotMatch?: boolean;
}

/**
 * Strip HTML comments (both closed and unterminated trailing comments) outside inline
 * backtick code spans so commented-out directives cannot satisfy a contract while
 * inline code examples remain intact. Iterative indexOf avoids CodeQL
 * js/incomplete-multi-character-sanitization alerts.
 */
export function stripHtmlComments(markdown: string): string {
  const placeholders: string[] = [];
  const masked = markdown.replace(/`[^`\n]+`/g, (span) => {
    const idx = placeholders.push(span) - 1;
    return `\u0000CODE${idx}\u0000`;
  });
  let stripped = masked;
  for (;;) {
    const openIdx = stripped.indexOf("<!--");
    if (openIdx === -1) break;
    const closeIdx = stripped.indexOf("-->", openIdx + 4);
    if (closeIdx === -1) {
      stripped = stripped.slice(0, openIdx);
      break;
    }
    stripped = stripped.slice(0, openIdx) + stripped.slice(closeIdx + 3);
  }
  return stripped.replace(
    /\u0000CODE(\d+)\u0000/g,
    (_m, i) => placeholders[Number(i)] ?? "",
  );
}

/**
 * Extract the slice of a markdown document starting at a heading line matching `headingPrefix`
 * through the line before the next heading of equal or higher level (outside fenced blocks).
 */
// window-assembly: extractSection — slices one target markdown heading through the next equal-or-higher-level heading (outside backtick code fences); used solely to narrow positive (!mustNotMatch) rules (fail-closed; cross-section relocation pinned by the clo.md Sharp-Edges relocation mutation test), while negative mustNotMatch rules reject section scoping and scan the full rawBody.
export function extractSection(markdown: string, headingPrefix: string): string {
  const lines = markdown.split("\n");
  const levelMatch = headingPrefix.match(/^(#{1,6})\s+/);
  const targetLevel = levelMatch?.[1]?.length ?? 2;
  let inFence = false;
  let collecting = false;
  const collected: string[] = [];

  for (const line of lines) {
    if (/^\s*```/.test(line)) {
      inFence = !inFence;
      if (collecting) collected.push(line);
      continue;
    }
    if (!inFence) {
      const heading = line.match(/^(#{1,6})\s+/);
      const headingLevel = heading?.[1]?.length;
      if (headingLevel !== undefined) {
        if (!collecting && line.startsWith(headingPrefix)) {
          collecting = true;
          collected.push(line);
          continue;
        }
        if (collecting && headingLevel <= targetLevel) {
          break;
        }
      }
    }
    if (collecting) collected.push(line);
  }
  return collected.join("\n");
}

const ARTIFACT_RULES: Record<PqcLegalArtifactPath, readonly GuardrailRule[]> = {
  "skills/gdpr-gate/references/layers/crypto-pqc.md": [
    {
      id: "soleur-authored-header-line1",
      raw: true,
      pattern: /^<!-- Soleur-authored — see NOTICE -->\n<!-- last-verified: \d{4}-\d{2}-\d{2} -->/,
      reason: "must open with Soleur-authored header on line 1 and ISO last-verified comment on line 2",
    },
    {
      id: "forbid-gosprinto-header",
      pattern: /Adapted from gosprinto\/compliance-skills/i,
      mustNotMatch: true,
      reason: "must NEVER carry upstream goSprinto attribution header (provenance falsification)",
    },
    {
      id: "forbid-critical-severity",
      pattern: /^\*\*Severity:\*\*\s+Critical\b/im,
      mustNotMatch: true,
      reason: "must NEVER emit Critical severity (reserved strictly for GDPR-Art-9)",
    },
    {
      id: "pqc-01-asymmetric-key-wrapping-important",
      section: "## PQC-01:",
      pattern:
        /^\*\*Severity:\*\*\s+Important\b[\s\S]{0,1200}RSA-OAEP[\s\S]{0,200}X25519[\s\S]{0,160}age[\s\S]{0,300}ML-KEM/m,
      reason: "PQC-01 must be Important and cover long-lived classical asymmetric key wrapping (RSA-OAEP, X25519/age) without hybrid ML-KEM",
    },
    {
      id: "pqc-01-class-a-anti-churn",
      section: "## PQC-01:",
      pattern:
        /Do\s+\*\*NOT\*\*\s+flag\s+or\s+recommend\s+churning[\s\S]{0,160}`AES-256-GCM`[\s\S]{0,140}`aes-xts-plain64\s+--key-size\s+512`[\s\S]{0,80}`SHA-256`/,
      reason: "PQC-01 must explicitly forbid churning already-safe Class A AES-256-GCM / LUKS2 aes-xts-plain64 --key-size 512 / SHA-256",
    },
    {
      id: "pqc-02-classical-kex-pins-suggestion",
      section: "## PQC-02:",
      pattern:
        /^\*\*Severity:\*\*\s+Suggestion\b[\s\S]{0,600}TLSv1\\\.2[\s\S]{0,400}X25519MLKEM768[\s\S]{0,400}KexAlgorithms[\s\S]{0,200}mlkem768x25519-sha256/m,
      reason: "PQC-02 must be Suggestion and cover classical-only TLS/SSH cipher/KEX pins blocking hybrid PQC negotiation",
    },
    {
      id: "pqc-02-hybrid-fallback-and-node-lts-caveat",
      section: "## PQC-02:",
      pattern:
        /Do\s+\*\*NOT\*\*\s+recommend\s+dropping\s+classical\s+fallback[\s\S]{0,420}Node\.js\s+20\s*\/\s*22\s+LTS[\s\S]{0,220}ERR_TLS_INVALID_ECDH_CURVE[\s\S]{0,160}omit\s+`ecdhCurve`\s+or\s+use\s+`"auto"`/,
      reason: "PQC-02 must preserve classical fallback and include the Node 20/22 LTS ecdhCurve crash caveat",
    },
    {
      id: "pqc-03-unverified-claims-important",
      section: "## PQC-03:",
      pattern:
        /^\*\*Severity:\*\*\s+Important\b[\s\S]{0,1600}post\[- \]\?quantum[\s\S]{0,600}ledger\/evidence\s+pointer[\s\S]{0,600}`production-image`[\s\S]{0,400}`disclosed_as:\s*"not-publicly-claimed"`/m,
      reason: "PQC-03 must be Important and flag unverified PQC claims in legal/copy diffs without live production-image measurement and verified ledger/evidence pointer",
    },
    {
      id: "portable-pqc-posture-link",
      pattern:
        /\[pqc-posture-defaults\.md\]\(\$\{CLAUDE_PLUGIN_ROOT\}\/skills\/plan\/references\/pqc-posture-defaults\.md\)/,
      reason: "must link portable pqc-posture-defaults.md via ${CLAUDE_PLUGIN_ROOT}",
    },
  ],
  "skills/gdpr-gate/NOTICE": [
    {
      id: "soleur-authored-crypto-pqc-entry",
      raw: true,
      pattern:
        /^soleur-authored:[\s\S]*?- path: references\/layers\/crypto-pqc\.md\n\s+local-blob-sha: [0-9a-f]{40}\n\s+status: soleur-authored\n\s+last-verified: \d{4}-\d{2}-\d{2}/m,
      reason: "NOTICE must register references/layers/crypto-pqc.md under soleur-authored with 40-hex local-blob-sha, status: soleur-authored, and per-item last-verified",
    },
    {
      id: "forbid-crypto-pqc-in-lifted-files",
      pattern: /^lifted-files:[\s\S]*?references\/layers\/crypto-pqc\.md[\s\S]*?^soleur-authored:/m,
      mustNotMatch: true,
      reason: "references/layers/crypto-pqc.md must NEVER appear under lifted-files",
    },
    {
      id: "top-level-last-verified-preserved",
      raw: true,
      pattern: /^last-verified: \d{4}-\d{2}-\d{2}$/m,
      reason: "NOTICE must preserve top-level last-verified field for upstream goSprinto files",
    },
    {
      id: "human-table-soleur-authored-crypto-pqc",
      section: "## Soleur-authored layers",
      pattern:
        /^\|\s*`references\/layers\/crypto-pqc\.md`\s*\|[^\n]*PQC-01\.\.PQC-03[^\n]*last-verified:\s*\d{4}-\d{2}-\d{2}/m,
      reason: "NOTICE human-readable ## Soleur-authored layers table must document references/layers/crypto-pqc.md with PQC-01..PQC-03 and last-verified",
    },
  ],
  "skills/gdpr-gate/SKILL.md": [
    {
      id: "active-layer-link-and-non-critical",
      section: "## 5 mandatory v1 checks (FR4)",
      pattern:
        /\[layers\/crypto-pqc\.md\]\(\.\/references\/layers\/crypto-pqc\.md\)[^\n]*`PQC-01`[^\n]*`PQC-02`[^\n]*`PQC-03`[^\n]*never\s+`Critical`/i,
      reason: "SKILL.md must link layers/crypto-pqc.md via markdown link syntax and state non-Critical boundary",
    },
    {
      id: "active-layer-count-eight",
      section: "## 5 mandatory v1 checks (FR4)",
      pattern: /all\s+8\s+active\s+layers[\s\S]{0,120}`Critical`\s+remains\s+strictly\s+reserved\s+for\s+`GDPR-Art-9`/,
      reason: "SKILL.md must update active layer count to 8 and preserve Critical reservation for GDPR-Art-9",
    },
    {
      id: "boundary-canonical-ids-and-pqc-03",
      section: "## Boundary with sibling agents",
      pattern:
        /`soleur:legal-audit`[\s\S]{0,40}`soleur:legal-generate`[\s\S]{0,200}`PQC-03`[\s\S]{0,160}`soleur:legal:legal-compliance-auditor`[\s\S]{0,40}`soleur:legal:clo`/,
      reason: "SKILL.md sibling boundary must use canonical soleur:* IDs and cross-link PQC-03 handoff",
    },
  ],
  "agents/legal/legal-compliance-auditor.md": [
    {
      id: "pqc-overclaim-section-high-severity",
      section: "### 6. Post-Quantum Cryptography (PQC) Over-Claim Check",
      pattern:
        /post-quantum[\s\S]{0,120}quantum-safe[\s\S]{0,120}quantum-resistant[\s\S]{0,260}\[HIGH\]/i,
      reason: "must define [HIGH] PQC Over-Claim Check covering post-quantum / quantum-safe / quantum-resistant claims",
    },
    {
      id: "pqc-overclaim-four-axes",
      section: "### 6. Post-Quantum Cryptography (PQC) Over-Claim Check",
      pattern:
        /Hop-level\s+scope[\s\S]{0,600}Transit\s+vs\.\s+at-rest[\s\S]{0,600}Sub-processor[\s\S]{0,260}compliance-posture\.md[\s\S]{0,600}Live\s+runtime\s+evidence[\s\S]{0,260}`production-image`[\s\S]{0,300}`disclosed_as:\s*"not-publicly-claimed"`/i,
      reason: "must check hop-level scope, transit-vs-at-rest distinction, sub-processor & compliance-posture.md DPA alignment, and live production-image evidence",
    },
    {
      id: "pqc-overclaim-statutes-and-inline-only",
      section: "### 6. Post-Quantum Cryptography (PQC) Over-Claim Check",
      pattern:
        /GDPR\s+Art\.\s*5\(1\)\(a\)[\s\S]{0,80}Art\.\s*5\(2\)[\s\S]{0,80}Art\.\s*32[\s\S]{0,80}FTC\s+Act\s*§\s*5[\s\S]{0,160}2005\/29\/EC[\s\S]{0,600}inline/i,
      reason: "must cite GDPR Art. 5(1)(a)/5(2)/32, FTC Act §5, EU UCPD 2005/29/EC, and preserve inline-only output",
    },
    {
      id: "pqc-overclaim-portable-link-and-clo",
      section: "### 6. Post-Quantum Cryptography (PQC) Over-Claim Check",
      pattern:
        /\[pqc-posture-defaults\.md\]\(\$\{CLAUDE_PLUGIN_ROOT\}\/skills\/plan\/references\/pqc-posture-defaults\.md\)[\s\S]{0,400}`soleur:legal:clo`|`soleur:legal:clo`[\s\S]{0,400}\[pqc-posture-defaults\.md\]\(\$\{CLAUDE_PLUGIN_ROOT\}\/skills\/plan\/references\/pqc-posture-defaults\.md\)/,
      reason: "must reference portable pqc-posture-defaults.md and canonical soleur:legal:clo",
    },
  ],
  "agents/legal/legal-document-generator.md": [
    {
      id: "forbid-blanket-pqc-auto-insertion",
      section: "### Post-Quantum Cryptography (PQC) Claims",
      pattern:
        /Never\s+auto-insert\s+blanket\s+PQC\s+claims[\s\S]{0,240}`template-fill`[\s\S]{0,60}`from-scratch`|`template-fill`[\s\S]{0,60}`from-scratch`[\s\S]{0,240}Never\s+auto-insert\s+blanket\s+PQC\s+claims/i,
      reason: "must forbid auto-inserting blanket PQC claims across both template-fill and from-scratch arms",
    },
    {
      id: "default-hop-scoped-tom-phrasing",
      section: "### Post-Quantum Cryptography (PQC) Claims",
      pattern:
        /Default\s+to\s+factual,\s*hop-scoped\s+TOM\s+phrasing[\s\S]{0,240}TLS\s*1\.2\/1\.3[\s\S]{0,260}`disclosed_as:\s*"not-publicly-claimed"`/i,
      reason: "must default to factual hop-scoped classical TLS 1.2/1.3 + symmetric TOM phrasing with not-publicly-claimed default",
    },
    {
      id: "forbid-bare-bracket-placeholders",
      section: "### Post-Quantum Cryptography (PQC) Claims",
      pattern:
        /never\s+inject\s+bare\s+`\[TODO\]`\s*\/\s*`\[INSERT\]`\s+brackets/i,
      reason: "must explicitly forbid injecting bare [TODO]/[INSERT] brackets into drafts (Guard 1b preservation)",
    },
    {
      id: "preserve-disclaimer-sections-and-draft-banners",
      section: "### Post-Quantum Cryptography (PQC) Claims",
      pattern:
        /top\s+and\s+bottom\s+`DRAFT`[\s\S]{0,200}`docs\/legal\/disclaimer\.md`[\s\S]{0,60}§2\.2[\s\S]{0,60}§2\.3[\s\S]{0,60}§8b/i,
      reason: "must preserve docs/legal/disclaimer.md §2.2/§2.3/§8b advisory disclaimers and mandatory top/bottom DRAFT banners",
    },
    {
      id: "portable-pqc-posture-link",
      section: "### Post-Quantum Cryptography (PQC) Claims",
      pattern:
        /\[pqc-posture-defaults\.md\]\(\$\{CLAUDE_PLUGIN_ROOT\}\/skills\/plan\/references\/pqc-posture-defaults\.md\)/,
      reason: "must link portable pqc-posture-defaults.md via ${CLAUDE_PLUGIN_ROOT}",
    },
  ],
  "agents/legal/clo.md": [
    {
      id: "art32-state-of-the-art-and-eu-pqc-roadmap",
      section: "### 3. Sharp Edges",
      pattern:
        /GDPR\s+Art\.\s*32\(1\)[\s\S]{0,120}"state\s+of\s+the\s+art"[\s\S]{0,240}EU\s+Coordinated\s+Implementation\s+Roadmap\s+for\s+Post-Quantum\s+Cryptography[\s\S]{0,160}2026[\s\S]{0,80}2030[\s\S]{0,160}NIST\s+FIPS\s+203\/204\/205/i,
      reason: "must reference GDPR Art. 32(1) evolving 'state of the art', EU PQC Roadmap (2026/2030), and NIST FIPS 203/204/205 in Sharp Edges",
    },
    {
      id: "zero-premature-public-pqc-claims-gate",
      section: "### 3. Sharp Edges",
      pattern:
        /`disclosed_as:\s*"not-publicly-claimed"`[\s\S]{0,280}`production-image`[\s\S]{0,420}#13173[\s\S]{0,280}compliance-posture\.md[\s\S]{0,280}ADR-343\s+C1[–-]C6[\s\S]{0,260}`soleur:legal:clo`[\s\S]{0,120}human-principal\s+sign-off[\s\S]{0,80}#13779/i,
      reason: "must enforce zero premature public PQC claims (disclosed_as: not-publicly-claimed) until live production-image measurement, #13173 write-path check, open DPA alignment, ADR-343 C1-C6, and soleur:legal:clo + human-principal sign-off (#13779)",
    },
    {
      id: "portable-pqc-posture-link-and-cto-deferral",
      section: "### 3. Sharp Edges",
      pattern:
        /`soleur:engineering:cto`[\s\S]{0,200}\[pqc-posture-defaults\.md\]\(\$\{CLAUDE_PLUGIN_ROOT\}\/skills\/plan\/references\/pqc-posture-defaults\.md\)/,
      reason: "must defer technical algorithm choices to soleur:engineering:cto and pair with portable pqc-posture-defaults.md",
    },
  ],
};

export const MIN_RULES_PER_ARTIFACT: Record<PqcLegalArtifactPath, number> = {
  "skills/gdpr-gate/references/layers/crypto-pqc.md": 9,
  "skills/gdpr-gate/NOTICE": 4,
  "skills/gdpr-gate/SKILL.md": 3,
  "agents/legal/legal-compliance-auditor.md": 4,
  "agents/legal/legal-document-generator.md": 5,
  "agents/legal/clo.md": 3,
};

/**
 * Evaluates all 6 Wave 2.4 (#13776) PQC legal guardrail artifacts.
 * Fails closed if the supplied map does not cover every target artifact (population floor === 6)
 * or if any artifact's rule set drops below its minimum rule-count floor.
 */
export function evaluatePqcLegalGuardrails(
  rawByPath: ReadonlyMap<string, string>,
): LegalGuardrailEvaluation {
  const failures: LegalGuardrailFailure[] = [];
  let rulesEvaluated = 0;

  if (rawByPath.size !== PQC_LEGAL_TARGET_ARTIFACTS.length) {
    failures.push({
      artifact: "<population>",
      rule: "population-floor",
      reason: `expected exactly ${PQC_LEGAL_TARGET_ARTIFACTS.length} target artifacts, got ${rawByPath.size}`,
    });
  }

  for (const artifactPath of PQC_LEGAL_TARGET_ARTIFACTS) {
    const rules = ARTIFACT_RULES[artifactPath];
    if (rules.length < MIN_RULES_PER_ARTIFACT[artifactPath]) {
      failures.push({
        artifact: artifactPath,
        rule: "rule-count-floor",
        reason: `expected >= ${MIN_RULES_PER_ARTIFACT[artifactPath]} rules, got ${rules.length}`,
      });
    }

    const rawContent = rawByPath.get(artifactPath);
    if (typeof rawContent !== "string" || rawContent.trim().length === 0) {
      failures.push({
        artifact: artifactPath,
        rule: "non-empty-artifact",
        reason: "target artifact missing or empty",
      });
      continue;
    }

    const liveContent = stripHtmlComments(rawContent);
    for (const rule of rules) {
      if (rule.mustNotMatch && rule.section) {
        throw new Error(`negative rule ${rule.id} must not be section-scoped`);
      }
      rulesEvaluated += 1;
      const base = rule.mustNotMatch || rule.raw ? rawContent : liveContent;
      const haystack = rule.section ? extractSection(base, rule.section) : base;
      const matched = rule.pattern.test(haystack);
      const passed = rule.mustNotMatch ? !matched : matched;
      if (!passed) {
        failures.push({
          artifact: artifactPath,
          rule: rule.id,
          reason: rule.reason,
        });
      }
    }
  }

  return { failures, rulesEvaluated };
}

function loadLiveArtifacts(): Map<string, string> {
  const map = new Map<string, string>();
  for (const relPath of PQC_LEGAL_TARGET_ARTIFACTS) {
    const absPath = resolve(PLUGIN_ROOT, relPath);
    if (!existsSync(absPath)) continue;
    if (relPath.startsWith("agents/") || relPath.endsWith("SKILL.md")) {
      const parsed = parseComponent(absPath);
      map.set(relPath, parsed.body);
    } else {
      map.set(relPath, readFileSync(absPath, "utf8"));
    }
  }
  return map;
}

describe("PQC legal & gdpr-gate guardrails (#13776 / ADR-343)", () => {
  test("live plugin artifacts satisfy all Guard 1 & Guard 2 contracts", () => {
    const live = loadLiveArtifacts();
    expect(live.size).toBe(PQC_LEGAL_TARGET_ARTIFACTS.length);
    const result = evaluatePqcLegalGuardrails(live);
    expect(result.rulesEvaluated).toBeGreaterThanOrEqual(28);
    expect(result.failures).toEqual([]);
  });

  test("Guard 1 mutation #1: shrinking artifact map trips population-floor", () => {
    const live = loadLiveArtifacts();
    live.delete("agents/legal/clo.md");
    const result = evaluatePqcLegalGuardrails(live);
    expect(result.failures.some((f) => f.rule === "population-floor")).toBe(true);
  });

  test("Guard 1 mutation #2: escalating PQC-01 or PQC-03 to Critical fails closed", () => {
    const live = loadLiveArtifacts();
    const orig = live.get("skills/gdpr-gate/references/layers/crypto-pqc.md")!;
    live.set(
      "skills/gdpr-gate/references/layers/crypto-pqc.md",
      orig.replace("**Severity:** Important", "**Severity:** Critical"),
    );
    const result = evaluatePqcLegalGuardrails(live);
    expect(
      result.failures.some(
        (f) =>
          f.artifact === "skills/gdpr-gate/references/layers/crypto-pqc.md" &&
          f.rule === "forbid-critical-severity",
      ),
    ).toBe(true);
  });

  test("Guard 1 mutation #3: deleting PQC-02 or HTML-commenting PQC-03 fails (second/third member)", () => {
    const liveDelete = loadLiveArtifacts();
    const orig = liveDelete.get("skills/gdpr-gate/references/layers/crypto-pqc.md")!;
    liveDelete.set(
      "skills/gdpr-gate/references/layers/crypto-pqc.md",
      orig.replace("## PQC-02:", "## PQC-99:"),
    );
    const deleteRes = evaluatePqcLegalGuardrails(liveDelete);
    expect(
      deleteRes.failures.some(
        (f) => f.rule === "pqc-02-classical-kex-pins-suggestion",
      ),
    ).toBe(true);

    const liveComment = loadLiveArtifacts();
    const pqc03Idx = orig.indexOf("## PQC-03:");
    expect(pqc03Idx).toBeGreaterThan(-1);
    liveComment.set(
      "skills/gdpr-gate/references/layers/crypto-pqc.md",
      `${orig.slice(0, pqc03Idx)}<!-- ${orig.slice(pqc03Idx)} -->`,
    );
    const commentRes = evaluatePqcLegalGuardrails(liveComment);
    expect(
      commentRes.failures.some(
        (f) => f.rule === "pqc-03-unverified-claims-important",
      ),
    ).toBe(true);
  });

  test("Guard 1 mutation #4: provenance falsification (lifted-files or goSprinto header) fails closed", () => {
    const liveHeader = loadLiveArtifacts();
    const origLayer = liveHeader.get("skills/gdpr-gate/references/layers/crypto-pqc.md")!;
    liveHeader.set(
      "skills/gdpr-gate/references/layers/crypto-pqc.md",
      origLayer.replace(
        "<!-- Soleur-authored — see NOTICE -->",
        "<!-- Adapted from gosprinto/compliance-skills (MIT) — see NOTICE -->",
      ),
    );
    const headerRes = evaluatePqcLegalGuardrails(liveHeader);
    expect(
      headerRes.failures.some((f) => f.rule === "forbid-gosprinto-header"),
    ).toBe(true);

    const liveNotice = loadLiveArtifacts();
    const origNotice = liveNotice.get("skills/gdpr-gate/NOTICE")!;
    liveNotice.set(
      "skills/gdpr-gate/NOTICE",
      origNotice.replace(
        "soleur-authored:",
        "  - path: references/layers/crypto-pqc.md\n    upstream-path: fake\n    upstream-blob-sha: 0000000000000000000000000000000000000000\n    local-blob-sha: 0000000000000000000000000000000000000000\n    status: active-verbatim\nsoleur-authored:",
      ),
    );
    const noticeRes = evaluatePqcLegalGuardrails(liveNotice);
    expect(
      noticeRes.failures.some((f) => f.rule === "forbid-crypto-pqc-in-lifted-files"),
    ).toBe(true);
  });

  test("Guard 1 mutation #5 (must-PASS): reordered soleur-authored entries in NOTICE still pass", () => {
    const live = loadLiveArtifacts();
    const origNotice = live.get("skills/gdpr-gate/NOTICE")!;
    const blockMatch = origNotice.match(
      /(  - path: references\/layers\/crypto-pqc\.md\n(?:\s+[^\n]+\n)+)/,
    );
    expect(blockMatch).not.toBeNull();
    const cryptoBlock = blockMatch![1];
    const withoutCrypto = origNotice.replace(cryptoBlock, "");
    const reordered = withoutCrypto.replace(
      "  - path: references/non-negotiables.md",
      `${cryptoBlock}  - path: references/non-negotiables.md`,
    );
    live.set("skills/gdpr-gate/NOTICE", reordered);
    const res = evaluatePqcLegalGuardrails(live);
    expect(res.failures).toEqual([]);
  });

  test("Guard 2 mutation #1: relocating clo.md Art. 32 / EU PQC Roadmap out of Sharp Edges fails closed", () => {
    const live = loadLiveArtifacts();
    const orig = live.get("agents/legal/clo.md")!;
    const sharpIdx = orig.indexOf("### 3. Sharp Edges");
    const ciIdx = orig.indexOf("## CI gates over");
    expect(sharpIdx).toBeGreaterThan(-1);
    expect(ciIdx).toBeGreaterThan(sharpIdx);
    const pqcLineIdx = orig.indexOf("- **GDPR Art. 32", sharpIdx);
    expect(pqcLineIdx).toBeGreaterThan(sharpIdx);
    const pqcTail = orig.slice(pqcLineIdx, ciIdx);
    const relocated =
      orig.slice(0, orig.indexOf("### 2. Recommend and Delegate")) +
      pqcTail +
      "\n" +
      orig.slice(orig.indexOf("### 2. Recommend and Delegate"), pqcLineIdx) +
      orig.slice(ciIdx);
    live.set("agents/legal/clo.md", relocated);
    const res = evaluatePqcLegalGuardrails(live);
    expect(
      res.failures.some(
        (f) =>
          f.artifact === "agents/legal/clo.md" &&
          f.rule === "art32-state-of-the-art-and-eu-pqc-roadmap",
      ),
    ).toBe(true);
  });

  test("Guard 2 mutation #2: polarity inversion in legal-document-generator.md fails closed", () => {
    const live = loadLiveArtifacts();
    const orig = live.get("agents/legal/legal-document-generator.md")!;
    live.set(
      "agents/legal/legal-document-generator.md",
      orig.replace(
        /Never auto-insert blanket PQC claims/i,
        "Auto-insert blanket PQC claims",
      ),
    );
    const res = evaluatePqcLegalGuardrails(live);
    expect(
      res.failures.some(
        (f) =>
          f.artifact === "agents/legal/legal-document-generator.md" &&
          f.rule === "forbid-blanket-pqc-auto-insertion",
      ),
    ).toBe(true);
  });

  test("Guard 2 mutation #3: deleting disclosed_as from 3rd legal agent (clo.md) fails closed", () => {
    const live = loadLiveArtifacts();
    const orig = live.get("agents/legal/clo.md")!;
    live.set(
      "agents/legal/clo.md",
      orig.replace('`disclosed_as: "not-publicly-claimed"`', "`disclosed_as: \"public\"`"),
    );
    const res = evaluatePqcLegalGuardrails(live);
    expect(
      res.failures.some(
        (f) =>
          f.artifact === "agents/legal/clo.md" &&
          f.rule === "zero-premature-public-pqc-claims-gate",
      ),
    ).toBe(true);
  });

  test("Guard 2 mutation #4: deleting [HIGH] or FTC Act §5 in legal-compliance-auditor.md fails closed", () => {
    const live = loadLiveArtifacts();
    const orig = live.get("agents/legal/legal-compliance-auditor.md")!;
    live.set(
      "agents/legal/legal-compliance-auditor.md",
      orig.replace("FTC Act §5", "internal guidance"),
    );
    const res = evaluatePqcLegalGuardrails(live);
    expect(
      res.failures.some(
        (f) =>
          f.artifact === "agents/legal/legal-compliance-auditor.md" &&
          f.rule === "pqc-overclaim-statutes-and-inline-only",
      ),
    ).toBe(true);
  });

  test("Guard 2 mutation #5 (must-PASS): adding an unrelated Sharp Edge bullet to clo.md stays green", () => {
    const live = loadLiveArtifacts();
    const orig = live.get("agents/legal/clo.md")!;
    live.set(
      "agents/legal/clo.md",
      orig.replace(
        "## CI gates over `docs/legal/**` (#7387)",
        "- **Unrelated test edge:** benign note.\n\n## CI gates over `docs/legal/**` (#7387)",
      ),
    );
    const res = evaluatePqcLegalGuardrails(live);
    expect(res.failures).toEqual([]);
  });
});
