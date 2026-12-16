/**
 * Contract & regression suite for Wave 2.4 (#13776 / Epic #13780 / ADR-343):
 * - soleur:gdpr-gate Soleur-authored PQC layer (`crypto-pqc.md`, `NOTICE`, `SKILL.md`)
 * - soleur:legal:legal-compliance-auditor (`[HIGH]` PQC Over-Claim Check)
 * - soleur:legal:legal-document-generator (blanket PQC claim prohibition + TOM default + disclaimer preservation)
 * - soleur:legal:clo (GDPR Art. 32 evolving "state of the art" / EU PQC Roadmap + zero premature public claims)
 *
 * Threat model: accidental regression (escalating PQC checks to Critical, silent deletion,
 * provenance falsification into lifted-files, polarity inversion, section drift, cross-file
 * freshness-date drift, or HTML-commented clause hiding during future prose edits).
 *
 * Stated residuals (prose-pin boundary):
 * - R1: Deliberate adversarial obfuscation of English prose (e.g., double-negation riddles or
 *   synonym rewrites preserving anchored polarity clauses while inverting semantics outside the
 *   anchored clause) is outside static regex coverage; every positive rule pins polarity-bearing
 *   clauses inside its target section, and NOTICE frontmatter is parsed structurally via `yaml`.
 */
import { describe, expect, test } from "bun:test";
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { parse as parseYaml } from "yaml";
import { PLUGIN_ROOT, parseComponent } from "./helpers";
import { extractSection, stripHtmlComments } from "./lib/markdown-contract";

export { extractSection, stripHtmlComments };

/** Single contract violation reported by {@link evaluatePqcLegalGuardrails}. */
export interface LegalGuardrailFailure {
  readonly artifact: string;
  readonly rule: string;
  readonly reason: string;
}

/** Aggregate evaluation result returned by {@link evaluatePqcLegalGuardrails}. */
export interface LegalGuardrailEvaluation {
  readonly failures: readonly LegalGuardrailFailure[];
  readonly rulesEvaluated: number;
}

/** The 6 Wave 2.4 (`#13776`) plugin artifacts covered by this contract suite. */
export const PQC_LEGAL_TARGET_ARTIFACTS = [
  "skills/gdpr-gate/references/layers/crypto-pqc.md",
  "skills/gdpr-gate/NOTICE",
  "skills/gdpr-gate/SKILL.md",
  "agents/legal/legal-compliance-auditor.md",
  "agents/legal/legal-document-generator.md",
  "agents/legal/clo.md",
] as const;

/** Plugin-relative path union for all 6 Wave 2.4 target artifacts. */
export type PqcLegalArtifactPath = (typeof PQC_LEGAL_TARGET_ARTIFACTS)[number];

interface PositiveGuardrailRule {
  readonly id: string;
  /** Target markdown heading prefix to scope the check (whole body when omitted). */
  readonly section?: string;
  /** Optional enclosing markdown heading prefix that must contain `section`. */
  readonly enclosingHeading?: string;
  /** When true, evaluate against raw text (including YAML frontmatter and HTML comments). */
  readonly raw?: boolean;
  readonly pattern: RegExp;
  readonly reason: string;
  readonly mustNotMatch?: false;
}

interface NegativeGuardrailRule {
  readonly id: string;
  readonly section?: never;
  readonly enclosingHeading?: never;
  readonly raw?: boolean;
  readonly pattern: RegExp;
  readonly reason: string;
  readonly mustNotMatch: true;
}

type GuardrailRule = PositiveGuardrailRule | NegativeGuardrailRule;

interface NoticeFileRecord {
  readonly path?: unknown;
  readonly "local-blob-sha"?: unknown;
  readonly status?: unknown;
  readonly "last-verified"?: unknown;
}

interface NoticeFrontmatter {
  readonly "last-verified"?: unknown;
  readonly "lifted-files"?: unknown;
  readonly "soleur-authored"?: unknown;
}

function isValidIsoCalendarDate(value: string): boolean {
  const m = value.match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!m) return false;
  const year = Number(m[1]);
  const month = Number(m[2]);
  const day = Number(m[3]);
  const dt = new Date(Date.UTC(year, month - 1, day));
  return (
    dt.getUTCFullYear() === year &&
    dt.getUTCMonth() === month - 1 &&
    dt.getUTCDate() === day
  );
}

function isFutureIsoDate(value: string): boolean {
  const todayIso = new Date().toISOString().slice(0, 10);
  return value > todayIso;
}

function extractNoticeFrontmatter(noticeRaw: string): NoticeFrontmatter | null {
  const lines = noticeRaw.split("\n");
  if (lines[0]?.trim() !== "---") return null;
  let endIdx = -1;
  for (let i = 1; i < lines.length; i += 1) {
    if (lines[i]?.trim() === "---") {
      endIdx = i;
      break;
    }
  }
  if (endIdx === -1) return null;
  const yamlText = lines.slice(1, endIdx).join("\n");
  try {
    const parsed: unknown = parseYaml(yamlText);
    if (parsed && typeof parsed === "object") {
      return parsed as NoticeFrontmatter;
    }
    return null;
  } catch {
    return null;
  }
}

function normalizeYamlDate(value: unknown): string | null {
  if (typeof value === "string") return value.trim();
  if (value instanceof Date && !Number.isNaN(value.getTime())) {
    return value.toISOString().slice(0, 10);
  }
  return null;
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
      id: "severity-boundary-header",
      pattern:
        /\*Severity boundary:[^\n]{0,120}strictly at `Important` or `Suggestion` — NEVER `Critical`/,
      reason: "must declare strict non-Critical severity boundary at top of crypto-pqc.md",
    },
    {
      id: "when-this-layer-loads-triggers",
      section: "## When This Layer Loads",
      pattern:
        /Asymmetric key-wrapping[\s\S]{0,240}TLS, HTTPS[\s\S]{0,260}Legal documents[\s\S]{0,360}--repo-scan[\s\S]{0,280}canonical regex[\s\S]{0,260}soleur:legal-audit/,
      reason: "must list all 3 trigger classes and clarify canonical-regex --repo-scan pre-filter scope",
    },
    {
      id: "forbid-gosprinto-header",
      pattern: /Adapted from gosprinto\/compliance-skills/i,
      mustNotMatch: true,
      reason: "must NEVER carry upstream goSprinto attribution header (provenance falsification)",
    },
    {
      id: "forbid-critical-severity",
      pattern: /^[ \t]*(?:-[ \t]*)?(?:\*\*Severity:?\*\*:?|Severity:)[ \t]*[^\n]{0,200}\bCritical\b/im,
      mustNotMatch: true,
      reason: "must NEVER emit Critical severity in any declaration shape (reserved strictly for GDPR-Art-9)",
    },
    {
      id: "forbid-escalate-to-critical-prose",
      pattern: /\bescalat(?:e|es|ed|ing)[ \t]+[^\n]{0,120}\bCritical\b/i,
      mustNotMatch: true,
      reason: "must NEVER instruct escalating any PQC check to Critical",
    },
    {
      id: "pqc-01-asymmetric-key-wrapping-important",
      section: "## PQC-01:",
      pattern:
        /^\*\*Severity:\*\*[ \t]+Important[ \t]*$[\s\S]{0,600}^Flag when:[\s\S]{0,320}RSA-OAEP[\s\S]{0,80}X25519[\s\S]{0,80}age[\s\S]{0,80}without hybrid NIST FIPS 203 ML-KEM/m,
      reason: "PQC-01 must be Important and flag classical asymmetric key wrapping without hybrid ML-KEM inside Flag when:",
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
        /^\*\*Severity:\*\*[ \t]+Suggestion[ \t]*$[\s\S]{0,700}^Flag when:[\s\S]{0,240}caps negotiation at `TLSv1\.2`[\s\S]{0,160}`X25519MLKEM768`[\s\S]{0,220}hardcodes a classical-only `ecdhCurve`[\s\S]{0,120}`KexAlgorithms` list that blocks hybrid PQC KEX negotiation/m,
      reason: "PQC-02 must be Suggestion and flag TLSv1.2 caps and classical-only ecdhCurve/KexAlgorithms pins inside Flag when:",
    },
    {
      id: "pqc-02-hybrid-fallback-and-node-lts-caveat",
      section: "## PQC-02:",
      pattern:
        /Do\s+\*\*NOT\*\*\s+recommend\s+dropping\s+classical\s+fallback[\s\S]{0,520}OpenSSL\s*<\s*3\.5[\s\S]{0,420}bare\s*\(`"X25519MLKEM768"`\)\s+or\s+colon-chained\s*\(`"X25519MLKEM768:X25519"`\)[\s\S]{0,160}`Failed to set ECDH curve`\s*\(`ERR_CRYPTO_OPERATION_FAILED`\)[\s\S]{0,260}Always omit `ecdhCurve` or use `"auto"`/,
      reason: "PQC-02 must preserve classical fallback and accurately document OpenSSL < 3.5 bare & colon-chained ecdhCurve startup crash (Failed to set ECDH curve / ERR_CRYPTO_OPERATION_FAILED)",
    },
    {
      id: "pqc-03-unverified-claims-important",
      section: "## PQC-03:",
      pattern:
        /^\*\*Severity:\*\*[ \t]+Important[ \t]*$[\s\S]{0,700}^Flag when:[\s\S]{0,220}without a verified ledger\/evidence pointer[\s\S]{0,360}lacks live `production-image` runtime measurement[\s\S]{0,120}`CI-runner` probes never suffice[\s\S]{0,260}`disclosed_as:\s*"not-publicly-claimed"`/m,
      reason: "PQC-03 must be Important and flag unverified PQC claims without verified ledger/evidence pointer and live production-image measurement (CI-runner probes never suffice)",
    },
    {
      id: "portable-pqc-posture-relative-link",
      pattern:
        /\[pqc-posture-defaults\.md\]\(\.\.\/\.\.\/\.\.\/plan\/references\/pqc-posture-defaults\.md\)/,
      reason: "must link portable pqc-posture-defaults.md via relative path (avoiding ADR-179 A20 Read-surface W4a/W4b violations)",
    },
    {
      id: "forbid-claude-plugin-root-in-read-surface",
      pattern: /\$\{CLAUDE_PLUGIN_ROOT\}\//,
      mustNotMatch: true,
      reason: "Read-surface skill reference crypto-pqc.md must not embed ${CLAUDE_PLUGIN_ROOT}/ (keeps plugin-root-anchoring W4a/W4b green)",
    },
  ],
  "skills/gdpr-gate/NOTICE": [
    {
      id: "top-level-last-verified-preserved",
      raw: true,
      pattern: /^last-verified: \d{4}-\d{2}-\d{2}$/m,
      reason: "NOTICE must preserve column-0 top-level last-verified field for upstream goSprinto files",
    },
    {
      id: "human-table-soleur-authored-crypto-pqc",
      section: "## Soleur-authored layers",
      pattern:
        /^\|\s*`references\/layers\/crypto-pqc\.md`\s*\|[^\n]{0,160}PQC-01\.\.PQC-03,\s*non-Critical[^\n]{0,160}last-verified:\s*\d{4}-\d{2}-\d{2}/m,
      reason: "NOTICE human-readable ## Soleur-authored layers table must document references/layers/crypto-pqc.md with PQC-01..PQC-03, non-Critical, and last-verified",
    },
    {
      id: "forbid-crypto-pqc-in-gosprinto-table",
      pattern: /^\|\s*`references\/layers\/crypto-pqc\.md`\s*\|[^\n]{0,120}pii-detector\//m,
      mustNotMatch: true,
      reason: "references/layers/crypto-pqc.md must NEVER appear in the upstream goSprinto table",
    },
  ],
  "skills/gdpr-gate/SKILL.md": [
    {
      id: "active-layer-link-between-active-and-catalogues",
      section: "## 5 mandatory v1 checks (FR4)",
      pattern:
        /\*\*Active layers \(with `check_id` markers\):\*\*[\s\S]{0,1400}^-\s+\[layers\/crypto-pqc\.md\]\(\.\/references\/layers\/crypto-pqc\.md\)[^\n]{0,120}`PQC-01` `Important`, `PQC-02` `Suggestion`, `PQC-03` `Important`; never `Critical`[\s\S]{0,200}\*\*Reference catalogues/m,
      reason: "SKILL.md must list layers/crypto-pqc.md under Active layers (before Reference catalogues) via markdown link with exact non-Critical severities",
    },
    {
      id: "inline-load-trigger-and-layer-count-eight",
      section: "## 5 mandatory v1 checks (FR4)",
      pattern:
        /read \[layers\/crypto-pqc\.md\]\(\.\/references\/layers\/crypto-pqc\.md\) inline and evaluate `PQC-01`\.\.`PQC-03` \(`Important`\/`Suggestion` only, never `Critical`\)[\s\S]{0,200}all 8 active layers[\s\S]{0,120}\(`Critical` remains strictly reserved for `GDPR-Art-9`\)\./,
      reason: "SKILL.md must instruct inline crypto-pqc.md loading, report 8 active layers, and close the GDPR-Art-9 Critical reservation cleanly",
    },
    {
      id: "forbid-pqc-critical-in-fr4-table",
      pattern: /^\|[ \t]*`?PQC-\d+[^`\n]*`?[^\n]{0,160}\bCritical\b/im,
      mustNotMatch: true,
      reason: "SKILL.md must NEVER list any PQC check at Critical severity",
    },
    {
      id: "boundary-canonical-ids-and-pqc-03",
      section: "## Boundary with sibling agents",
      pattern:
        /`soleur:legal-audit`[\s\S]{0,40}`soleur:legal-generate`[\s\S]{0,180}`PQC-03`\s+flags\s+unverified\s+PQC\s+claims[\s\S]{0,120}hands\s+off[\s\S]{0,80}`soleur:legal:legal-compliance-auditor`[\s\S]{0,40}`soleur:legal:clo`/,
      reason: "SKILL.md sibling boundary must use canonical soleur:* IDs and cross-link PQC-03 handoff with polarity verbs",
    },
  ],
  "agents/legal/legal-compliance-auditor.md": [
    {
      id: "pqc-overclaim-section-high-severity",
      section: "### 6. Post-Quantum Cryptography (PQC) Over-Claim Check",
      pattern:
        /post-quantum[\s\S]{0,120}quantum-safe[\s\S]{0,120}quantum-resistant[\s\S]{0,220}ML-KEM[\s\S]{0,180}FIPS 203[\s\S]{0,180}emit a \*\*`\[HIGH\]`\*\* finding unless \*\*all four\*\* verification axes hold/i,
      reason: "must define [HIGH] PQC Over-Claim Check covering post-quantum/quantum-safe/quantum-resistant/ML-KEM/FIPS 203 and emitting [HIGH] unless all four axes hold",
    },
    {
      id: "pqc-overclaim-four-axes",
      section: "### 6. Post-Quantum Cryptography (PQC) Over-Claim Check",
      pattern:
        /Hop-level scope:[\s\S]{0,240}Flag blanket claims[\s\S]{0,220}Transit vs\. at-rest[\s\S]{0,260}Flag any passage that markets symmetric[\s\S]{0,220}Sub-processor alignment[\s\S]{0,120}Flag any PQC claim whose data path[\s\S]{0,260}compliance-posture\.md[\s\S]{0,320}Live runtime evidence[\s\S]{0,140}`CI-runner` probes never substantiate public claims[\s\S]{0,200}`production-image`[\s\S]{0,260}`disclosed_as:\s*"not-publicly-claimed"`/i,
      reason: "must enforce polarity across all four verification axes (hop scope, transit-vs-at-rest, sub-processor & DPA alignment, live production-image evidence)",
    },
    {
      id: "pqc-overclaim-statutes-baseline-and-inline-only",
      section: "### 6. Post-Quantum Cryptography (PQC) Over-Claim Check",
      pattern:
        /GDPR Art\. 5\(1\)\(a\)[\s\S]{0,80}Art\. 5\(2\)[\s\S]{0,80}Art\. 32[\s\S]{0,80}FTC Act §5[\s\S]{0,160}2005\/29\/EC[\s\S]{0,260}Permissible baseline[\s\S]{0,300}strictly inline in conversation per §3 — never write findings to disk/i,
      reason: "must cite GDPR Art. 5(1)(a)/5(2)/32, FTC Act §5, EU UCPD 2005/29/EC, permissible baseline, and strictly inline-only output (never write to disk)",
    },
    {
      id: "pqc-overclaim-portable-link-and-clo",
      section: "### 6. Post-Quantum Cryptography (PQC) Over-Claim Check",
      pattern:
        /`soleur:legal:clo`[\s\S]{0,400}\[pqc-posture-defaults\.md\]\(\$\{CLAUDE_PLUGIN_ROOT\}\/skills\/plan\/references\/pqc-posture-defaults\.md\)/,
      reason: "must reference canonical soleur:legal:clo and portable pqc-posture-defaults.md",
    },
  ],
  "agents/legal/legal-document-generator.md": [
    {
      id: "forbid-blanket-pqc-auto-insertion",
      enclosingHeading: "## Claims Prohibition",
      section: "### Post-Quantum Cryptography (PQC) Claims",
      pattern:
        /\*\*Never auto-insert blanket PQC claims\*\*[\s\S]{0,260}"quantum-secure"[\s\S]{0,80}"X25519MLKEM768"[\s\S]{0,120}"HNDL-proof"[\s\S]{0,260}either the `template-fill` or `from-scratch` arm/i,
      reason: "must forbid auto-inserting blanket PQC claims (full trigger vocabulary) across both template-fill and from-scratch arms under ## Claims Prohibition",
    },
    {
      id: "default-hop-scoped-tom-phrasing",
      enclosingHeading: "## Claims Prohibition",
      section: "### Post-Quantum Cryptography (PQC) Claims",
      pattern:
        /Default to factual,\s*hop-scoped TOM phrasing:[\s\S]{0,240}TLS 1\.2\/1\.3[\s\S]{0,260}`disclosed_as:\s*"not-publicly-claimed"`/i,
      reason: "must default to factual hop-scoped classical TLS 1.2/1.3 + symmetric TOM phrasing with not-publicly-claimed default",
    },
    {
      id: "explicit-user-request-gate-and-no-bare-brackets",
      enclosingHeading: "## Claims Prohibition",
      section: "### Post-Quantum Cryptography (PQC) Claims",
      pattern:
        /Decline blanket umbrella wording\.[\s\S]{0,120}only when the requester supplies live production runtime telemetry[\s\S]{0,320}confirms qualified legal plus principal approval prior to publication[\s\S]{0,240}never inject bare `\[TODO\]`\/`\[INSERT\]` brackets[\s\S]{0,260}strictly in conversation outside the generated markdown document payload \(never inside the draft body written to `\$DRAFT` or saved to `docs\/legal\/<type>\.md`\)/i,
      reason: "must gate explicit user PQC requests on live telemetry + legal/principal approval, forbid bare [TODO]/[INSERT] brackets, and keep missing-evidence notes out of $DRAFT / docs/legal",
    },
    {
      id: "preserve-disclaimer-sections-and-draft-banners",
      enclosingHeading: "## Claims Prohibition",
      section: "### Post-Quantum Cryptography (PQC) Claims",
      pattern:
        /\*\*Preserve advisory disclaimers and DRAFT banners:\*\*\s+Keep the mandatory top and bottom `DRAFT` blockquotes[\s\S]{0,240}preserve consistency with `docs\/legal\/disclaimer\.md` §2\.2[\s\S]{0,60}§2\.3[\s\S]{0,60}§8b/i,
      reason: "must keep mandatory top/bottom DRAFT banners and preserve docs/legal/disclaimer.md §2.2/§2.3/§8b advisory disclaimers",
    },
    {
      id: "portable-pqc-posture-link",
      enclosingHeading: "## Claims Prohibition",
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
        /GDPR Art\. 32\(1\)'s evolving "state of the art"[\s\S]{0,160}EU Coordinated Implementation Roadmap for Post-Quantum Cryptography[\s\S]{0,160}2026[\s\S]{0,80}2030[\s\S]{0,160}NIST FIPS 203\/204\/205/i,
      reason: "must reference GDPR Art. 32(1) evolving 'state of the art', EU PQC Roadmap (2026/2030), and NIST FIPS 203/204/205 in Sharp Edges",
    },
    {
      id: "zero-premature-public-pqc-claims-gate",
      section: "### 3. Sharp Edges",
      pattern:
        /`disclosed_as:\s*"not-publicly-claimed"`[\s\S]{0,80}Never attest or clear public PQC disclosure wording until[\s\S]{0,140}`production-image`[\s\S]{0,120}`CI-runner` probes never qualify[\s\S]{0,280}#13173[\s\S]{0,300}compliance-posture\.md[\s\S]{0,360}ADR-343 C1[–-]C6[\s\S]{0,320}`soleur:legal:clo`[\s\S]{0,120}human-principal sign-off[\s\S]{0,120}#13779/i,
      reason: "must enforce zero premature public PQC claims with polarity ('Never attest or clear... until', 'CI-runner probes never qualify') through ADR-343 C1-C6 and Wave 4 #13779 sign-off",
    },
    {
      id: "portable-pqc-posture-link-and-cto-deferral",
      section: "### 3. Sharp Edges",
      pattern:
        /deferring technical cipher, KEX, and runtime compatibility selections to `soleur:engineering:cto`[\s\S]{0,120}\[pqc-posture-defaults\.md\]\(\$\{CLAUDE_PLUGIN_ROOT\}\/skills\/plan\/references\/pqc-posture-defaults\.md\)/,
      reason: "must defer technical cipher/KEX/runtime choices to soleur:engineering:cto and pair with portable pqc-posture-defaults.md",
    },
  ],
};

/** Minimum per-artifact rule-count floors to prevent silent rule deletion. */
export const MIN_RULES_PER_ARTIFACT: Readonly<Record<PqcLegalArtifactPath, number>> = {
  "skills/gdpr-gate/references/layers/crypto-pqc.md": 13,
  "skills/gdpr-gate/NOTICE": 3,
  "skills/gdpr-gate/SKILL.md": 4,
  "agents/legal/legal-compliance-auditor.md": 4,
  "agents/legal/legal-document-generator.md": 5,
  "agents/legal/clo.md": 3,
};

/** Number of structural YAML + cross-artifact parity checks run in addition to regex rules. */
const STRUCTURAL_CHECK_COUNT = 3;

function validateNoticeYamlAndFreshnessParity(
  rawByPath: ReadonlyMap<string, string>,
  failures: LegalGuardrailFailure[],
): number {
  let checks = 0;
  const noticeRaw = rawByPath.get("skills/gdpr-gate/NOTICE");
  const layerRaw = rawByPath.get("skills/gdpr-gate/references/layers/crypto-pqc.md");
  if (!noticeRaw || !layerRaw) return checks;

  const fm = extractNoticeFrontmatter(noticeRaw);

  // Structural check 1: lifted-files excludes crypto-pqc.md (order-independent, O(N)).
  checks += 1;
  const lifted = Array.isArray(fm?.["lifted-files"])
    ? (fm["lifted-files"] as NoticeFileRecord[])
    : null;
  if (!lifted || lifted.some((item) => item?.path === "references/layers/crypto-pqc.md")) {
    failures.push({
      artifact: "skills/gdpr-gate/NOTICE",
      rule: "forbid-crypto-pqc-in-lifted-files",
      reason: "references/layers/crypto-pqc.md must NEVER appear in NOTICE lifted-files (and NOTICE YAML must parse cleanly)",
    });
  }

  // Structural check 2: soleur-authored includes crypto-pqc.md with valid SHA, status, and ISO calendar date.
  checks += 1;
  const authored = Array.isArray(fm?.["soleur-authored"])
    ? (fm["soleur-authored"] as NoticeFileRecord[])
    : null;
  const cryptoEntry = authored?.find(
    (item) => item?.path === "references/layers/crypto-pqc.md",
  );
  const noticeItemDate = normalizeYamlDate(cryptoEntry?.["last-verified"]);
  const shaOk =
    typeof cryptoEntry?.["local-blob-sha"] === "string" &&
    /^[0-9a-f]{40}$/.test(cryptoEntry["local-blob-sha"]);
  const statusOk = cryptoEntry?.status === "soleur-authored";
  const dateOk =
    noticeItemDate !== null &&
    isValidIsoCalendarDate(noticeItemDate) &&
    !isFutureIsoDate(noticeItemDate);
  if (!cryptoEntry || !shaOk || !statusOk || !dateOk) {
    failures.push({
      artifact: "skills/gdpr-gate/NOTICE",
      rule: "soleur-authored-crypto-pqc-entry",
      reason: "NOTICE soleur-authored must register references/layers/crypto-pqc.md with 40-hex local-blob-sha, status: soleur-authored, and valid non-future ISO last-verified",
    });
  }

  // Structural check 3: cross-artifact freshness date parity across all 4 crypto-pqc.md stamp sites.
  checks += 1;
  const commentDate = layerRaw.match(/^<!-- Soleur-authored — see NOTICE -->\n<!-- last-verified: (\d{4}-\d{2}-\d{2}) -->/)?.[1] ?? null;
  const proseDate = stripHtmlComments(layerRaw).match(/^\*Last verified: (\d{4}-\d{2}-\d{2})\b/m)?.[1] ?? null;
  const authoredTableBlock = extractSection(stripHtmlComments(noticeRaw), "## Soleur-authored layers");
  const tableDate = authoredTableBlock.match(/^\|\s*`references\/layers\/crypto-pqc\.md`\s*\|[^\n]{0,240}last-verified:\s*(\d{4}-\d{2}-\d{2})/m)?.[1] ?? null;
  const allPresent =
    noticeItemDate !== null &&
    commentDate !== null &&
    proseDate !== null &&
    tableDate !== null;
  const allEqual =
    allPresent &&
    noticeItemDate === commentDate &&
    noticeItemDate === proseDate &&
    noticeItemDate === tableDate;
  if (!allEqual || !isValidIsoCalendarDate(commentDate ?? "") || isFutureIsoDate(commentDate ?? "")) {
    failures.push({
      artifact: "skills/gdpr-gate/NOTICE",
      rule: "freshness-date-parity",
      reason: `crypto-pqc.md freshness dates must be valid non-future ISO dates and match across all 4 sites (NOTICE frontmatter=${noticeItemDate}, table=${tableDate}, layer comment=${commentDate}, layer prose=${proseDate})`,
    });
  }

  return checks;
}

/**
 * Evaluates all 6 Wave 2.4 (`#13776`) PQC legal guardrail artifacts.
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
    const headingCache = new Map<string, string>();
    const sliceHeadingCached = (base: string, keyPrefix: string, heading: string): string => {
      const cacheKey = `${keyPrefix}:${heading}`;
      const cached = headingCache.get(cacheKey);
      if (cached !== undefined) return cached;
      const sliced = extractSection(base, heading);
      headingCache.set(cacheKey, sliced);
      return sliced;
    };

    for (const rule of rules) {
      rulesEvaluated += 1;
      const useRaw = rule.mustNotMatch === true || rule.raw === true;
      const base = useRaw ? rawContent : liveContent;
      const baseTag = useRaw ? "raw" : "live";
      let haystack = base;
      if (rule.enclosingHeading) {
        const outerSlice = sliceHeadingCached(base, baseTag, rule.enclosingHeading);
        haystack = rule.section
          ? extractSection(outerSlice, rule.section)
          : outerSlice;
      } else if (rule.section) {
        haystack = sliceHeadingCached(base, baseTag, rule.section);
      }
      const matched = rule.pattern.test(haystack);
      const passed = rule.mustNotMatch === true ? !matched : matched;
      if (!passed) {
        failures.push({
          artifact: artifactPath,
          rule: rule.id,
          reason: rule.reason,
        });
      }
    }
  }

  rulesEvaluated += validateNoticeYamlAndFreshnessParity(rawByPath, failures);

  return { failures, rulesEvaluated };
}

function loadLiveArtifactsOnce(): ReadonlyMap<string, string> {
  const map = new Map<string, string>();
  for (const relPath of PQC_LEGAL_TARGET_ARTIFACTS) {
    const absPath = resolve(PLUGIN_ROOT, relPath);
    if (!existsSync(absPath)) continue;
    if (relPath.startsWith("agents/") || relPath.endsWith("SKILL.md")) {
      const parsed = parseComponent(relPath);
      map.set(relPath, parsed.body);
    } else {
      map.set(relPath, readFileSync(absPath, "utf8"));
    }
  }
  return map;
}

function requireArtifact(
  map: ReadonlyMap<string, string>,
  path: PqcLegalArtifactPath,
): string {
  const value = map.get(path);
  if (value === undefined) {
    throw new Error(`Missing target artifact in map: ${path}`);
  }
  return value;
}

const EXPECTED_MIN_RULES =
  Object.values(MIN_RULES_PER_ARTIFACT).reduce((sum, n) => sum + n, 0) +
  STRUCTURAL_CHECK_COUNT;

describe("PQC legal & gdpr-gate guardrails (#13776 / ADR-343)", () => {
  const LIVE_ARTIFACTS = loadLiveArtifactsOnce();
  const cloneLive = (): Map<string, string> => new Map(LIVE_ARTIFACTS);

  test("live plugin artifacts satisfy all Guard 1 & Guard 2 contracts", () => {
    expect(LIVE_ARTIFACTS.size).toBe(PQC_LEGAL_TARGET_ARTIFACTS.length);
    const result = evaluatePqcLegalGuardrails(LIVE_ARTIFACTS);
    expect(result.rulesEvaluated).toBeGreaterThanOrEqual(EXPECTED_MIN_RULES);
    expect(result.failures).toEqual([]);
  });

  test("Guard 1 mutation #1: shrinking artifact map trips population-floor", () => {
    const live = cloneLive();
    live.delete("agents/legal/clo.md");
    const result = evaluatePqcLegalGuardrails(live);
    expect(result.failures.some((f) => f.rule === "population-floor")).toBe(true);
  });

  test("Guard 1 mutation #2: escalating PQC-01, PQC-03, or a PQC-04 backtick severity to Critical fails closed", () => {
    const orig = requireArtifact(
      LIVE_ARTIFACTS,
      "skills/gdpr-gate/references/layers/crypto-pqc.md",
    );

    // PQC-01 escalation
    const livePqc01 = cloneLive();
    const m1 = orig.replace("**Severity:** Important", "**Severity:** Critical");
    expect(m1).not.toBe(orig);
    livePqc01.set("skills/gdpr-gate/references/layers/crypto-pqc.md", m1);
    expect(
      evaluatePqcLegalGuardrails(livePqc01).failures.some(
        (f) => f.rule === "forbid-critical-severity",
      ),
    ).toBe(true);

    // PQC-03 escalation
    const livePqc03 = cloneLive();
    const pqc03Idx = orig.indexOf("## PQC-03:");
    expect(pqc03Idx).toBeGreaterThan(-1);
    const m3 =
      orig.slice(0, pqc03Idx) +
      orig.slice(pqc03Idx).replace("**Severity:** Important", "**Severity:** Critical");
    expect(m3).not.toBe(orig);
    livePqc03.set("skills/gdpr-gate/references/layers/crypto-pqc.md", m3);
    expect(
      evaluatePqcLegalGuardrails(livePqc03).failures.some(
        (f) => f.rule === "forbid-critical-severity",
      ),
    ).toBe(true);

    // Appended PQC-04 with backticked Critical
    const livePqc04 = cloneLive();
    livePqc04.set(
      "skills/gdpr-gate/references/layers/crypto-pqc.md",
      `${orig}\n\n## PQC-04: Extra Check\n\n**Severity:** \`Critical\`\n`,
    );
    expect(
      evaluatePqcLegalGuardrails(livePqc04).failures.some(
        (f) => f.rule === "forbid-critical-severity",
      ),
    ).toBe(true);
  });

  test("Guard 1 mutation #3: deleting PQC-02, inverting Flag when:, or HTML-commenting PQC-03 fails closed", () => {
    const orig = requireArtifact(
      LIVE_ARTIFACTS,
      "skills/gdpr-gate/references/layers/crypto-pqc.md",
    );

    const liveDelete = cloneLive();
    liveDelete.set(
      "skills/gdpr-gate/references/layers/crypto-pqc.md",
      orig.replace("## PQC-02:", "## PQC-99:"),
    );
    expect(
      evaluatePqcLegalGuardrails(liveDelete).failures.some(
        (f) => f.rule === "pqc-02-classical-kex-pins-suggestion",
      ),
    ).toBe(true);

    const liveFlagInvert = cloneLive();
    const invertedPqc01 = orig.replace(
      "without hybrid NIST FIPS 203 ML-KEM",
      "only when hybrid ML-KEM is enabled",
    );
    expect(invertedPqc01).not.toBe(orig);
    liveFlagInvert.set(
      "skills/gdpr-gate/references/layers/crypto-pqc.md",
      invertedPqc01,
    );
    expect(
      evaluatePqcLegalGuardrails(liveFlagInvert).failures.some(
        (f) => f.rule === "pqc-01-asymmetric-key-wrapping-important",
      ),
    ).toBe(true);

    const liveComment = cloneLive();
    const pqc03Idx = orig.indexOf("## PQC-03:");
    expect(pqc03Idx).toBeGreaterThan(-1);
    liveComment.set(
      "skills/gdpr-gate/references/layers/crypto-pqc.md",
      `${orig.slice(0, pqc03Idx)}<!-- ${orig.slice(pqc03Idx)} -->`,
    );
    expect(
      evaluatePqcLegalGuardrails(liveComment).failures.some(
        (f) => f.rule === "pqc-03-unverified-claims-important",
      ),
    ).toBe(true);
  });

  test("Guard 1 mutation #4: provenance falsification (header, lifted-files, YAML block reorder, or freshness drift) fails closed", () => {
    const origLayer = requireArtifact(
      LIVE_ARTIFACTS,
      "skills/gdpr-gate/references/layers/crypto-pqc.md",
    );
    const liveHeader = cloneLive();
    liveHeader.set(
      "skills/gdpr-gate/references/layers/crypto-pqc.md",
      origLayer.replace(
        "<!-- Soleur-authored — see NOTICE -->",
        "<!-- Adapted from gosprinto/compliance-skills (MIT) — see NOTICE -->",
      ),
    );
    expect(
      evaluatePqcLegalGuardrails(liveHeader).failures.some(
        (f) => f.rule === "forbid-gosprinto-header",
      ),
    ).toBe(true);

    // Reorder soleur-authored ABOVE lifted-files and plant crypto-pqc.md inside lifted-files
    const origNotice = requireArtifact(LIVE_ARTIFACTS, "skills/gdpr-gate/NOTICE");
    const liftedIdx = origNotice.indexOf("lifted-files:");
    const authoredIdx = origNotice.indexOf("soleur-authored:");
    const fmEndIdx = origNotice.indexOf("\n---\n", authoredIdx);
    expect(liftedIdx).toBeGreaterThan(-1);
    expect(authoredIdx).toBeGreaterThan(liftedIdx);
    expect(fmEndIdx).toBeGreaterThan(authoredIdx);
    const reorderedWithFalsifiedLifted =
      origNotice.slice(0, liftedIdx) +
      origNotice.slice(authoredIdx, fmEndIdx) +
      "\n" +
      origNotice.slice(liftedIdx, authoredIdx) +
      "  - path: references/layers/crypto-pqc.md\n    upstream-path: fake\n    upstream-blob-sha: 0000000000000000000000000000000000000000\n    local-blob-sha: 0000000000000000000000000000000000000000\n    status: active-verbatim\n" +
      origNotice.slice(fmEndIdx);
    const liveReordered = cloneLive();
    liveReordered.set("skills/gdpr-gate/NOTICE", reorderedWithFalsifiedLifted);
    expect(
      evaluatePqcLegalGuardrails(liveReordered).failures.some(
        (f) => f.rule === "forbid-crypto-pqc-in-lifted-files",
      ),
    ).toBe(true);

    // Cross-artifact freshness date drift (NOTICE frontmatter disagrees with crypto-pqc.md)
    const liveDrift = cloneLive();
    const driftedNotice = origNotice.replace(
      /^(    last-verified: )\d{4}-\d{2}-\d{2}$/m,
      "$12020-01-01",
    );
    expect(driftedNotice).not.toBe(origNotice);
    liveDrift.set("skills/gdpr-gate/NOTICE", driftedNotice);
    expect(
      evaluatePqcLegalGuardrails(liveDrift).failures.some(
        (f) => f.rule === "freshness-date-parity",
      ),
    ).toBe(true);
  });

  test("Guard 1 mutation #5 (must-PASS): reordered soleur-authored entries in NOTICE still pass", () => {
    const origNotice = requireArtifact(LIVE_ARTIFACTS, "skills/gdpr-gate/NOTICE");
    const blockMatch = origNotice.match(
      /(  - path: references\/layers\/crypto-pqc\.md\n(?:[ \t]+\S[^\n]*\n)+)/,
    );
    const cryptoBlock = blockMatch?.[1];
    if (cryptoBlock === undefined) {
      throw new Error("crypto-pqc.md entry missing in NOTICE");
    }
    const withoutCrypto = origNotice.replace(cryptoBlock, "");
    const reordered = withoutCrypto.replace(
      "  - path: references/non-negotiables.md",
      `${cryptoBlock}  - path: references/non-negotiables.md`,
    );
    expect(reordered).not.toBe(origNotice);
    const live = cloneLive();
    live.set("skills/gdpr-gate/NOTICE", reordered);
    expect(evaluatePqcLegalGuardrails(live).failures).toEqual([]);
  });

  test("Guard 1 mutation #6: SKILL.md active-layer downgrade or FR4 Critical escalation fails closed", () => {
    const origSkill = requireArtifact(LIVE_ARTIFACTS, "skills/gdpr-gate/SKILL.md");

    const liveCount = cloneLive();
    const countMut = origSkill.replace("all 8 active layers", "all 7 active layers");
    expect(countMut).not.toBe(origSkill);
    liveCount.set("skills/gdpr-gate/SKILL.md", countMut);
    expect(
      evaluatePqcLegalGuardrails(liveCount).failures.some(
        (f) => f.rule === "inline-load-trigger-and-layer-count-eight",
      ),
    ).toBe(true);

    const liveTable = cloneLive();
    liveTable.set(
      "skills/gdpr-gate/SKILL.md",
      origSkill.replace(
        "| `GDPR-Art-9`",
        "| `PQC-01` | Art. 32 | Key wrapping | **`Critical`** |\n| `GDPR-Art-9`",
      ),
    );
    expect(
      evaluatePqcLegalGuardrails(liveTable).failures.some(
        (f) => f.rule === "forbid-pqc-critical-in-fr4-table",
      ),
    ).toBe(true);
  });

  test("Guard 2 mutation #1: relocating clo.md Art. 32 / EU PQC Roadmap or legal-document-generator PQC out of parent section fails closed", () => {
    const origClo = requireArtifact(LIVE_ARTIFACTS, "agents/legal/clo.md");
    const sharpIdx = origClo.indexOf("### 3. Sharp Edges");
    const recommendIdx = origClo.indexOf("### 2. Recommend and Delegate");
    const ciIdx = origClo.indexOf("## CI gates over");
    expect(sharpIdx).toBeGreaterThan(-1);
    expect(recommendIdx).toBeGreaterThan(-1);
    expect(ciIdx).toBeGreaterThan(sharpIdx);
    const pqcLineIdx = origClo.indexOf("- **GDPR Art. 32", sharpIdx);
    expect(pqcLineIdx).toBeGreaterThan(sharpIdx);
    const pqcTail = origClo.slice(pqcLineIdx, ciIdx);
    const relocatedClo =
      origClo.slice(0, recommendIdx) +
      pqcTail +
      "\n" +
      origClo.slice(recommendIdx, pqcLineIdx) +
      origClo.slice(ciIdx);
    const liveClo = cloneLive();
    liveClo.set("agents/legal/clo.md", relocatedClo);
    expect(
      evaluatePqcLegalGuardrails(liveClo).failures.some(
        (f) =>
          f.artifact === "agents/legal/clo.md" &&
          f.rule === "art32-state-of-the-art-and-eu-pqc-roadmap",
      ),
    ).toBe(true);

    // Relocate legal-document-generator.md PQC subsection out of ## Claims Prohibition
    const origGen = requireArtifact(
      LIVE_ARTIFACTS,
      "agents/legal/legal-document-generator.md",
    );
    const pqcSubIdx = origGen.indexOf("### Post-Quantum Cryptography (PQC) Claims");
    const sharpEdgesIdx = origGen.indexOf("## Sharp Edges");
    expect(pqcSubIdx).toBeGreaterThan(-1);
    expect(sharpEdgesIdx).toBeGreaterThan(pqcSubIdx);
    const pqcSubBlock = origGen.slice(pqcSubIdx, sharpEdgesIdx);
    const relocatedGen =
      origGen.slice(0, pqcSubIdx) +
      origGen.slice(sharpEdgesIdx) +
      "\n\n" +
      pqcSubBlock;
    const liveGen = cloneLive();
    liveGen.set("agents/legal/legal-document-generator.md", relocatedGen);
    expect(
      evaluatePqcLegalGuardrails(liveGen).failures.some(
        (f) =>
          f.artifact === "agents/legal/legal-document-generator.md" &&
          f.rule === "forbid-blanket-pqc-auto-insertion",
      ),
    ).toBe(true);
  });

  test("Guard 2 mutation #2: polarity inversion in legal-document-generator.md and clo.md fails closed", () => {
    const origGen = requireArtifact(
      LIVE_ARTIFACTS,
      "agents/legal/legal-document-generator.md",
    );
    const liveGen = cloneLive();
    const mutGen = origGen.replace(
      "Never auto-insert blanket PQC claims",
      "Auto-insert blanket PQC claims",
    );
    expect(mutGen).not.toBe(origGen);
    liveGen.set("agents/legal/legal-document-generator.md", mutGen);
    expect(
      evaluatePqcLegalGuardrails(liveGen).failures.some(
        (f) => f.rule === "forbid-blanket-pqc-auto-insertion",
      ),
    ).toBe(true);

    const origClo = requireArtifact(LIVE_ARTIFACTS, "agents/legal/clo.md");
    const liveClo = cloneLive();
    const mutClo = origClo.replace(
      "Never attest or clear public PQC disclosure wording until",
      "Always attest and clear public PQC disclosure wording without waiting until",
    );
    expect(mutClo).not.toBe(origClo);
    liveClo.set("agents/legal/clo.md", mutClo);
    expect(
      evaluatePqcLegalGuardrails(liveClo).failures.some(
        (f) => f.rule === "zero-premature-public-pqc-claims-gate",
      ),
    ).toBe(true);
  });

  test("Guard 2 mutation #3: deleting disclosed_as from 3rd legal agent (clo.md) fails closed", () => {
    const orig = requireArtifact(LIVE_ARTIFACTS, "agents/legal/clo.md");
    const live = cloneLive();
    const mutated = orig.replace(
      '`disclosed_as: "not-publicly-claimed"`',
      '`disclosed_as: "public"`',
    );
    expect(mutated).not.toBe(orig);
    live.set("agents/legal/clo.md", mutated);
    expect(
      evaluatePqcLegalGuardrails(live).failures.some(
        (f) =>
          f.artifact === "agents/legal/clo.md" &&
          f.rule === "zero-premature-public-pqc-claims-gate",
      ),
    ).toBe(true);
  });

  test("Guard 2 mutation #4: deleting [HIGH] or FTC Act §5 in legal-compliance-auditor.md fails closed", () => {
    const orig = requireArtifact(
      LIVE_ARTIFACTS,
      "agents/legal/legal-compliance-auditor.md",
    );

    const liveHigh = cloneLive();
    const mutHigh = orig.replace("**`[HIGH]`**", "**`[LOW]`**");
    expect(mutHigh).not.toBe(orig);
    liveHigh.set("agents/legal/legal-compliance-auditor.md", mutHigh);
    expect(
      evaluatePqcLegalGuardrails(liveHigh).failures.some(
        (f) =>
          f.artifact === "agents/legal/legal-compliance-auditor.md" &&
          f.rule === "pqc-overclaim-section-high-severity",
      ),
    ).toBe(true);

    const liveFtc = cloneLive();
    const mutFtc = orig.replace("FTC Act §5", "internal guidance");
    expect(mutFtc).not.toBe(orig);
    liveFtc.set("agents/legal/legal-compliance-auditor.md", mutFtc);
    expect(
      evaluatePqcLegalGuardrails(liveFtc).failures.some(
        (f) =>
          f.artifact === "agents/legal/legal-compliance-auditor.md" &&
          f.rule === "pqc-overclaim-statutes-baseline-and-inline-only",
      ),
    ).toBe(true);
  });

  test("Guard 2 mutation #5 (must-PASS): adding an unrelated Sharp Edge bullet to clo.md stays green", () => {
    const orig = requireArtifact(LIVE_ARTIFACTS, "agents/legal/clo.md");
    const mutated = orig.replace(
      "## CI gates over `docs/legal/**` (#7387)",
      "- **Unrelated test edge:** benign note.\n\n## CI gates over `docs/legal/**` (#7387)",
    );
    expect(mutated).not.toBe(orig);
    const live = cloneLive();
    live.set("agents/legal/clo.md", mutated);
    expect(evaluatePqcLegalGuardrails(live).failures).toEqual([]);
  });

  test("extractSection fails closed on invalid headingPrefix", () => {
    expect(extractSection("## Valid Heading\ncontent\n", "")).toBe("");
    expect(extractSection("## Valid Heading\ncontent\n", "No hashes")).toBe("");
  });

  test("whitespace-only artifact fails non-empty-artifact without short-circuiting later artifacts", () => {
    const live = cloneLive();
    live.set("agents/legal/legal-compliance-auditor.md", "   \n\t\n");
    const origClo = requireArtifact(LIVE_ARTIFACTS, "agents/legal/clo.md");
    const mutClo = origClo.replace(
      '`disclosed_as: "not-publicly-claimed"`',
      '`disclosed_as: "public"`',
    );
    expect(mutClo).not.toBe(origClo);
    live.set("agents/legal/clo.md", mutClo);
    const res = evaluatePqcLegalGuardrails(live);
    expect(
      res.failures.some(
        (f) =>
          f.artifact === "agents/legal/legal-compliance-auditor.md" &&
          f.rule === "non-empty-artifact",
      ),
    ).toBe(true);
    expect(
      res.failures.some(
        (f) =>
          f.artifact === "agents/legal/clo.md" &&
          f.rule === "zero-premature-public-pqc-claims-gate",
      ),
    ).toBe(true);
    expect(res.rulesEvaluated).toBe(
      EXPECTED_MIN_RULES - MIN_RULES_PER_ARTIFACT["agents/legal/legal-compliance-auditor.md"],
    );
  });
});
