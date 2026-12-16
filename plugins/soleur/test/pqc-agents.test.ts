/**
 * Contract & regression suite for the 5 PQC-governed engineering/infra agent definitions (#13774 / ADR-343).
 *
 * Threat model: accidental regression (silent deletion, polarity inversion, section drift,
 * commented-out bash commands, or reintroduced argv bearer curl snippets during future prose edits).
 *
 * Stated residuals (prose-pin boundary):
 * - R1: Deliberate adversarial obfuscation of English prose (e.g., double-negation riddles or
 *   synonym rewrites that preserve anchored tokens while inverting semantic intent outside the
 *   anchored clause) is outside static regex coverage; every rule pins polarity-bearing clauses
 *   within its extracted target markdown section.
 * - R2: Full repo-wide curl argv-bearer coverage across all `plugins/**` markdown (all 9 headers,
 *   double-stdin detection, allowlist ceiling) is owned by `tests/scripts/test-argv-bearer-sweep.sh`
 *   Stage S7; `ARGV_BEARER_CURL_RE` here provides a fast local defense-in-depth guard on
 *   `infra-security.md` covering `-H`, `--header`, `=`/attached/bundled short flags, backslash
 *   continuations, and `--oauth2-bearer`.
 */
import { describe, expect, test } from "bun:test";
import { existsSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { PLUGIN_ROOT, parseComponent } from "./helpers";

export interface AgentContractFailure {
  agent: string;
  rule: string;
  reason: string;
}

export interface AgentContractEvaluation {
  failures: AgentContractFailure[];
  rulesEvaluated: number;
}

export const PQC_TARGET_AGENTS = [
  "agents/engineering/infra/platform-strategist.md",
  "agents/engineering/infra/terraform-architect.md",
  "agents/engineering/infra/infra-security.md",
  "agents/engineering/review/security-sentinel.md",
  "agents/engineering/cto.md",
] as const;

export type PqcTargetAgentPath = (typeof PQC_TARGET_AGENTS)[number];

interface AgentRule {
  id: string;
  /** Target markdown heading prefix to scope the check (whole body when omitted). */
  section?: string;
  /** When true, evaluate pattern against live (non-comment) commands extracted from ```bash fences. */
  bashFenceCommandsOnly?: boolean;
  /** When true, join backslash line continuations before testing. */
  joinContinuations?: boolean;
  pattern: RegExp;
  reason: string;
  mustNotMatch?: boolean;
}

/**
 * Strip HTML comments (both closed and unterminated trailing comments) outside inline
 * backtick code spans so commented-out directives cannot satisfy a contract while
 * inline code examples (such as `<!-- soleur-delegation v1 -->`) remain intact.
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
  return stripped.replace(/\u0000CODE(\d+)\u0000/g, (_m, i) => placeholders[Number(i)] ?? "");
}

/**
 * Extract the slice of a markdown document starting at a heading line matching `headingPrefix`
 * through the line before the next heading of equal or higher level (outside fenced blocks).
 */
// window-assembly: extractSection — slices one target markdown heading through the next equal-or-higher-level heading (outside backtick code fences); used solely to narrow positive (!mustNotMatch) rules (fail-closed; cross-section relocation pinned by the cto.md Rule-interface mutation test), while negative mustNotMatch rules reject section scoping and scan the full rawBody.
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

/**
 * Extract executable command lines from ```bash fences with backslash continuations joined
 * and `#` comment lines removed so commented-out shell commands cannot pass.
 */
export function extractBashFenceCommands(markdown: string): string {
  const lines = markdown.split("\n");
  let inBash = false;
  const logicalLines: string[] = [];
  let acc = "";

  for (const line of lines) {
    if (!inBash) {
      if (/^\s*```bash\b/i.test(line)) {
        inBash = true;
      }
      continue;
    }
    if (/^\s*```/.test(line)) {
      if (acc.trim().length > 0) logicalLines.push(acc);
      acc = "";
      inBash = false;
      continue;
    }
    const trimmed = line.trim();
    if (acc.length === 0 && (trimmed.length === 0 || trimmed.startsWith("#"))) {
      continue;
    }
    if (line.endsWith("\\")) {
      acc += `${line.slice(0, -1)} `;
    } else {
      logicalLines.push(acc + line);
      acc = "";
    }
  }
  if (acc.trim().length > 0) logicalLines.push(acc);
  return logicalLines.join("\n");
}

function joinBackslashContinuations(text: string): string {
  return text.replace(/\\\r?\n[ \t]*/g, " ");
}

const ARGV_BEARER_CURL_RE =
  /\bcurl\b[^\n]*(?:(?:-[A-Za-z0-9]*H|--header)(?:[ \t]*=)?[ \t]*(?:\$?['"][ \t]*)?Authorization[ \t]*:[ \t]*Bearer\b|--oauth2-bearer(?:[ \t]*=[ \t]*|[ \t]+))/i;

const AGENT_RULES: Record<PqcTargetAgentPath, readonly AgentRule[]> = {
  "agents/engineering/infra/platform-strategist.md": [
    {
      id: "hndl-mosca-horizon",
      section: "### 2. Encryption Posture",
      pattern: /\bHNDL\s*\(Harvest Now, Decrypt Later\)[\s\S]{0,160}evaluate\s+Mosca's\s+inequality/i,
      reason: "must evaluate HNDL (Harvest Now, Decrypt Later) horizon via Mosca's inequality before HCL exists",
    },
    {
      id: "class-b-hybrid-tls-and-ssh",
      section: "### 2. Encryption Posture",
      pattern:
        /default\s+to\s+NIST\s+FIPS\s+203\s+hybrids\s*\(`TLS\s+1\.3\s*\+\s*X25519MLKEM768`,\s*OpenSSH\s+`mlkem768x25519-sha256`[\s\S]{0,160}`age1pq1\.\.\.`[\s\S]{0,160}pre-FIPS-203[\s\S]{0,60}`sntrup761x25519-sha512@openssh\.com`/,
      reason: "must default Class B KEX/escrow to FIPS 203 hybrids (X25519MLKEM768, mlkem768x25519-sha256, age1pq1...) with pre-FIPS-203 sntrup761x25519 fallback",
    },
    {
      id: "classical-fallback-preserved",
      section: "### 2. Encryption Posture",
      pattern: /keeping\s+classical\s+TLS\s*1\.2\+\s*\/\s*SSH\s+fallback\s+enabled\s+for\s+external\s+peers/i,
      reason: "must keep classical TLS 1.2+ / SSH fallback enabled for external peers",
    },
    {
      id: "class-a-anti-churn",
      section: "### 2. Encryption Posture",
      pattern:
        /Class\s+A[\s\S]{0,240}`AES-256-GCM`[\s\S]{0,100}LUKS2\s+`aes-xts-plain64\s+--key-size\s+512`[\s\S]{0,80}`SHA-256`[\s\S]{0,120};\s*do\s+NOT\s+churn\s+already-compliant\s+stores/,
      reason: "must pin Class A primitives (AES-256-GCM, LUKS2 aes-xts-plain64 --key-size 512, SHA-256) and forbid churning compliant stores",
    },
    {
      id: "class-c-crypto-agility",
      section: "### 2. Encryption Posture",
      pattern:
        /Class\s+C[\s\S]{0,160}require\s+crypto-agility[\s\S]{0,260}NIST\s+FIPS\s+204\/205[\s\S]{0,40}`ML-DSA`\s*\/\s*`SLH-DSA`/,
      reason: "must require Class C crypto-agility and archival FIPS 204/205 (ML-DSA / SLH-DSA) planning",
    },
    {
      id: "owned-vs-vendor-blocked-polarity",
      section: "### 2. Encryption Posture",
      pattern:
        /owned\s+`classical-exception`\s+hops\s+require\s+a\s+`pqc_exception`\s*\(`<= 90`\s+days\s*\+\s*`tracking_issue`\);\s*third-party\s+`vendor-blocked`\s+peers\s+record\s+concrete\s+`pqc_evidence`\s+and\s+never\s+a\s+`pqc_exception`/,
      reason: "must enforce owned classical-exception (<=90d pqc_exception + tracking_issue) vs vendor-blocked (pqc_evidence, never pqc_exception) polarity",
    },
    {
      id: "claimability-not-publicly-claimed",
      section: "### 2. Encryption Posture",
      pattern:
        /Keep\s+`disclosed_as:\s*"not-publicly-claimed"`[\s\S]{0,120}zero\s+public\s+PQC\s+claims\s+before\s+live\s+`production-image`\s+measurement\s+and\s+`soleur:legal:clo`\s*\+\s*human-principal\s+sign-off/,
      reason: "must keep disclosed_as not-publicly-claimed until live production-image measurement and soleur:legal:clo + human-principal sign-off",
    },
    {
      id: "external-user-repo-decoupling",
      section: "### 2. Encryption Posture",
      pattern:
        /external\s+Soleur\s+user\s+repositories\s+apply\s+these[\s\S]{0,80}without\s+coupling\s+to\s+Soleur's\s+internal\s+ledger/,
      reason: "must decouple external Soleur user repositories from Soleur's internal ledger",
    },
    {
      id: "adr-343-and-portable-reference-links",
      section: "### 2. Encryption Posture",
      pattern:
        /\[pqc-posture-defaults\.md\]\(\$\{CLAUDE_PLUGIN_ROOT\}\/skills\/plan\/references\/pqc-posture-defaults\.md\)[\s\S]{0,360}\[ADR-343\]\([^)]*ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract\.md\)/,
      reason: "must pair portable pqc-posture-defaults.md (${CLAUDE_PLUGIN_ROOT}) with ADR-343 markdown link",
    },
  ],
  "agents/engineering/infra/terraform-architect.md": [
    {
      id: "aws-lb-tls13-policy",
      section: "### AWS Requirements",
      pattern:
        /Pin\s+ALB\/NLB\s+HTTPS\s+listeners\s+to\s+TLS\s+1\.3-capable\s+policies\s+that\s+retain\s+TLS\s+1\.2\s+fallback[\s\S]{0,120}`ELBSecurityPolicy-TLS13-1-2-PQ-2025-09`[\s\S]{0,160}never\s+dropping\s+TLS\s+1\.2\s+without\s+telemetry/,
      reason: "must require TLS 1.3-capable AWS load balancer policies while retaining TLS 1.2 fallback",
    },
    {
      id: "luks2-explicit-pin-and-anti-churn",
      section: "### Hetzner/Cloudflare Encryption Requirements",
      pattern:
        /`cryptsetup\s+luksFormat\s+--type\s+luks2\s+--cipher\s+aes-xts-plain64\s+--key-size\s+512\s+--key-file\s+-\s+"\$DEV"`[\s\S]{0,340}do\s+not\s+churn\s+compliant\s+volumes\);\s*reject\s+weak\s+flags\s*\(`aes-cbc-\*`,\s*`--key-size\s+256`\s+on\s+XTS,\s*or\s*`--type\s+luks1`\)/,
      reason: "must pin exact LUKS2 flags, forbid churning compliant volumes, and reject weak LUKS flags",
    },
    {
      id: "luks-blkid-guard-preserved",
      section: "### Hetzner/Cloudflare Encryption Requirements",
      pattern: /`blkid\s+-o\s+value\s+-s\s+TYPE\s+"\$DEV"`\s+empty[\s\S]{0,140}`crypto_LUKS`[\s\S]{0,120}fail\s+closed/,
      reason: "must preserve the blkid filesystem-signature guard against wiping populated volumes",
    },
    {
      id: "cloudflare-min-tls-tls13-zero-rtt-v4-v5",
      section: "### Hetzner/Cloudflare Encryption Requirements",
      pattern:
        /`cloudflare_zone_settings_override`[\s\S]{0,40}set\s+`min_tls_version\s*=\s*"1\.2"`[\s\S]{0,160}do\s+not\s+raise\s+to\s+`"1\.3"`\s+unless\s+live\s+telemetry[\s\S]{0,80}`tls_1_3\s*=\s*"on"`[\s\S]{0,140}`zero_rtt\s*=\s*"off"`[\s\S]{0,140}`cloudflare_zone_setting`[\s\S]{0,100}`"0rtt"`/,
      reason: "must require Cloudflare v4/v5 min_tls_version=\"1.2\" (preserving fallback), tls_1_3=\"on\", and zero_rtt=\"off\"/\"0rtt\"",
    },
    {
      id: "claimability-and-external-repo-decoupling",
      section: "### Hetzner/Cloudflare Encryption Requirements",
      pattern:
        /Never\s+publish\s+public\s+PQC\s+claims\s+from\s+HCL\s+config\s+alone[\s\S]{0,80}`disclosed_as:\s*"not-publicly-claimed"`\s+until\s+live\s+`production-image`\s+measurement\s+plus\s+`soleur:legal:clo`\s+and\s+human-principal\s+sign-off/,
      reason: "must enforce zero public PQC claims from HCL alone until live production-image measurement plus soleur:legal:clo and human-principal sign-off",
    },
    {
      id: "external-user-repo-ledger-boundary",
      section: "### Hetzner/Cloudflare Encryption Requirements",
      pattern:
        /external\s+Soleur\s+user\s+repositories\s+apply\s+these\s+HCL\s+defaults\s+generically\s+without\s+coupling\s+to\s+Soleur's\s+internal\s+ledger/,
      reason: "must scope scripts/encryption-posture-ledger.json to jikig-ai/soleur and keep external user repos decoupled",
    },
    {
      id: "long-lived-classical-cert-flag",
      section: "### Hetzner/Cloudflare Encryption Requirements",
      pattern:
        /flag\s+`tls_self_signed_cert`[\s\S]{0,160}(?:10[–-]15\s*yr|10[–-]15\s+years?)[\s\S]{0,140}no\s+automated\s+rotation\s+path/i,
      reason: "must flag long-lived (10-15yr) classical certs lacking an automated rotation path",
    },
    {
      id: "review-protocol-pqc-high-and-medium",
      section: "## Review Protocol",
      pattern:
        /\*\*High[^*]*:\*\*[\s\S]{0,520}`cryptsetup\s+luksFormat`\s+omitting\s+`--type\s+luks2\s+--cipher\s+aes-xts-plain64\s+--key-size\s+512`[\s\S]{0,240}omitting\s+`tls_1_3\s*=\s*"on"`[\s\S]{0,160}prematurely\s+dropping\s+TLS\s+1\.2\s+fallback[\s\S]{0,260}\*\*Medium[^*]*:\*\*[\s\S]{0,260}long-lived\s+\(10[–-]15yr\)\s+classical\s+certificates[\s\S]{0,160}lacking\s+an\s+automated\s+rotation\s+path/,
      reason: "must include LUKS2 pin, tls_1_3/min_tls_version, premature TLS 1.2 drop (High), and 10-15yr cert rotation (Medium) in Review Protocol",
    },
    {
      id: "provider-skills-scope-preserved",
      section: "## Scope",
      pattern: /load `soleur:provider-skills` with provider `terraform` as reference only/,
      reason: "must preserve the soleur:provider-skills sentence in ## Scope",
    },
    {
      id: "adr-343-and-portable-reference-links",
      section: "### Hetzner/Cloudflare Encryption Requirements",
      pattern:
        /\[pqc-posture-defaults\.md\]\(\$\{CLAUDE_PLUGIN_ROOT\}\/skills\/plan\/references\/pqc-posture-defaults\.md\)[\s\S]{0,360}\[ADR-343\]\([^)]*ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract\.md\)/,
      reason: "must pair portable pqc-posture-defaults.md (${CLAUDE_PLUGIN_ROOT}) with ADR-343 markdown link",
    },
  ],
  "agents/engineering/infra/infra-security.md": [
    {
      id: "audit-severity-and-mcp-checks",
      section: "## Audit Protocol",
      pattern:
        /\*\*High:\*\*[\s\S]{0,180}`min_tls_version`\s+below\s+`"1\.2"`[\s\S]{0,80}`tls_1_3`\s+set\s+to\s+`"off"`[\s\S]{0,260}\*\*Medium:\*\*[\s\S]{0,260}classical-only\s+TLS\s+1\.3\s+KEX[\s\S]{0,160}`vendor-blocked`[\s\S]{0,100}`0rtt`[\s\S]{0,360}retrieve\s+SSL\s+mode,\s*`min_tls_version`,\s*`tls_1_3`,\s*`0rtt`/,
      reason: "must define High/Medium TLS+PQC severity rubric and MCP execute checks for min_tls_version, tls_1_3, and 0rtt",
    },
    {
      id: "cloudflare-min-tls-and-tls13-cf-command",
      section: "## Audit Protocol",
      bashFenceCommandsOnly: true,
      pattern:
        /^\s*cf\s+"\$BASE\/zones\/\$ZONE_ID\/settings"\s*\|\s*jq\s+'\.(?:result\[\])\s*\|\s*select\(\.id == "min_tls_version" or \.id == "tls_1_3" or \.id == "0rtt"\)\s*\|\s*\{id,\s*value\}'\s*$/m,
      reason: "must inspect Cloudflare zone min_tls_version, tls_1_3, and 0rtt via an uncommented cf() stdin-config command",
    },
    {
      id: "openssl-hybrid-pq-kex-cli",
      section: "## Audit Protocol",
      pattern:
        /`openssl\s+s_client\s+-connect\s+<domain>:443\s+-servername\s+<domain>\s+-tls1_3\s+-groups\s+X25519MLKEM768:X25519\s+<\/dev\/null`/,
      reason: "must document the CLI OpenSSL hybrid PQ KEX probe with -groups X25519MLKEM768:X25519",
    },
    {
      id: "openssl-sub-3-5-fallback-and-go-125",
      section: "## Audit Protocol",
      pattern:
        /On\s+OpenSSL\s*<\s*3\.5[\s\S]{0,240}never\s+misreport\s+that\s+client\s+error\s+as\s+a\s+server\s+missing\s+PQC[\s\S]{0,220}`unverified\s*\(local\s+OpenSSL\s*<\s*3\.5\)`\s*\(or\s+probe\s+using\s+Go\s*>=\s*1\.25\s+for\s+`tls\.ConnectionState\.CurveID`\)/,
      reason: "must document OpenSSL < 3.5 graceful fallback (never misreport as server missing PQC) and Go >= 1.25 for tls.ConnectionState.CurveID",
    },
    {
      id: "verify-return-code-parse-boundary-and-claimability",
      section: "## Audit Protocol",
      pattern:
        /Parse\s+`Protocol\s*:\s*TLSv1\.3`,\s*`Negotiated\s+TLS1\.3\s+group:`,\s*and\s+`Server\/Peer\s+Temp\s+Key:`\s+strictly\s+before\s+the\s+first\s+`Verify\s+return\s+code:\s*0\s+\(ok\)`[\s\S]{0,260}Do\s+not\s+extrapolate\s+public\s+PQC\s+claims[\s\S]{0,180}`production-image`[\s\S]{0,120}`soleur:legal:clo`\s+and\s+human-principal\s+sign-off\s*\(`disclosed_as:\s*"not-publicly-claimed"`/,
      reason: "must bound handshake parsing strictly before Verify return code: 0 (ok) (including Server/Peer Temp Key:) and enforce production-image + soleur:legal:clo + human-principal claimability",
    },
    {
      id: "no-argv-bearer-curl",
      joinContinuations: true,
      pattern: ARGV_BEARER_CURL_RE,
      mustNotMatch: true,
      reason: "must NEVER pass Authorization: Bearer or --oauth2-bearer tokens in curl argv (use cf() stdin config)",
    },
  ],
  "agents/engineering/review/security-sentinel.md": [
    {
      id: "pqc-rubric-pairing",
      section: "## Post-Quantum Cryptography & Crypto-Agility Checklist",
      pattern:
        /\[pqc-review-rubric\.md\]\(\$\{CLAUDE_PLUGIN_ROOT\}\/skills\/review\/references\/pqc-review-rubric\.md\)\s+and\s+ADR-343/,
      reason: "must pair PQC checklist with ${CLAUDE_PLUGIN_ROOT}/skills/review/references/pqc-review-rubric.md and ADR-343",
    },
    {
      id: "flag-classical-asymmetric-wrapping",
      section: "## Post-Quantum Cryptography & Crypto-Agility Checklist",
      pattern:
        /catch\s+`RSA-OAEP`,\s*raw\/static\s+`X25519`[\s\S]{0,80}classical\s+`age`[\s\S]{0,120}require\s+NIST\s+FIPS\s+203\s+hybrid\s+wrapping\s*\(`age1pq1\.\.\.`/,
      reason: "must flag classical-only long-lived asymmetric wrapping (RSA-OAEP, raw X25519, classical age) and require FIPS 203 hybrid age1pq1... or versioned envelope",
    },
    {
      id: "flag-128-bit-symmetric-and-weak-hashes",
      section: "## Post-Quantum Cryptography & Crypto-Agility Checklist",
      pattern:
        /catch\s+`AES-128-\*`,\s*`DES`,\s*`3DES`,\s*`RC4`,\s*and\s+cryptographic\s+`MD5`[\s\S]{0,60}`SHA-1`[\s\S]{0,200}non-crypto\s+SHA-1/,
      reason: "must flag 128-bit symmetric keys and weak hashes on new write paths while noting non-crypto SHA-1 exceptions",
    },
    {
      id: "flag-classical-only-kex-and-node-caveat",
      section: "## Post-Quantum Cryptography & Crypto-Agility Checklist",
      pattern:
        /catch\s+`maxVersion:\s*"TLSv1\.2"`[\s\S]{0,80}OpenSSH\s+`KexAlgorithms`\s+omitting\s+`mlkem768x25519-sha256`[\s\S]{0,140}never\s+recommend\s+hardcoding\s+bare\s+`ecdhCurve:\s*"X25519MLKEM768"`\s+on\s+Node\s+20\/22\s+LTS\s*\(OpenSSL\s+3\.0\s+throws\s+at\s+startup\);\s*omit\s+`ecdhCurve`\s+or\s+set\s+`"auto"`/,
      reason: "must flag TLS 1.2 caps / classical-only KEX pins while warning never to hardcode bare ecdhCurve: X25519MLKEM768 on Node 20/22 LTS",
    },
    {
      id: "flag-unversioned-envelopes",
      section: "## Post-Quantum Cryptography & Crypto-Agility Checklist",
      pattern:
        /Flag\s+unversioned\s+custom\s+crypto\/BYOK\s+envelopes[\s\S]{0,140}explicit\s+magic\/version\s+prefix\s+and\s+algorithm\s+ID\s+header/,
      reason: "must flag unversioned custom crypto/BYOK envelopes lacking magic/version + algorithm ID header",
    },
    {
      id: "block-dropped-fallback-and-premature-claims",
      section: "## Post-Quantum Cryptography & Crypto-Agility Checklist",
      pattern:
        /flag\s+removing\s+classical\s+TLS\s+1\.2\+\s*\/\s*`X25519`\s*\/\s*`curve25519-sha256`\s+fallback[\s\S]{0,180}block\s+any\s+PR\s+adding\s+public\s+PQC\s+claims[\s\S]{0,180}`production-image`\s+measurement\s+plus\s+`soleur:legal:clo`\s+and\s+human-principal\s+sign-off\s*\(`disclosed_as:\s*"not-publicly-claimed"`/,
      reason: "must block dropped classical fallback and premature public PQC claims without live production-image measurement plus soleur:legal:clo and human-principal sign-off",
    },
    {
      id: "forbid-class-a-churn",
      section: "## Post-Quantum Cryptography & Crypto-Agility Checklist",
      pattern:
        /explicitly\s+forbid\s+churning\s+already-safe\s+`AES-256-GCM`,\s*`ChaCha20-Poly1305`,\s*LUKS2\s+`aes-xts-plain64\s+--key-size\s+512`[\s\S]{0,60}`SHA-256`/,
      reason: "must explicitly forbid churning already-safe AES-256-GCM / LUKS2 aes-xts-plain64 --key-size 512 / SHA-256",
    },
  ],
  "agents/engineering/cto.md": [
    {
      id: "hybrid-first-classical-fallback",
      section: "### 1. Assess",
      pattern:
        /Default\s+Class\s+B\s+key\s+exchange\s+and\s+escrow\s+to\s+NIST\s+FIPS\s+203\s+hybrids\s*\(`TLS\s+1\.3\s*\+\s*X25519MLKEM768`[\s\S]{0,200}while\s+preserving\s+classical\s+TLS\s+1\.2\+\s*\/\s*`X25519`\s*\/\s*`curve25519-sha256`\s+fallback\.\s+Never\s+strip\s+classical\s+fallback[\s\S]{0,140}until\s+live\s+telemetry\s+proves\s+0%\s+legacy\s+breakage/,
      reason: "must codify hybrid-first mandate preserving classical TLS/SSH fallback until live telemetry proves 0% legacy breakage",
    },
    {
      id: "anti-churn-class-a",
      section: "### 1. Assess",
      pattern:
        /Reject\s+churn\s+on\s+already\s+Grover-safe\s+Class\s+A\s+primitives\s*\(`AES-256-GCM`,\s*LUKS2\s+`aes-xts-plain64\s+--key-size\s+512`,\s*`SHA-256`\)/,
      reason: "must reject churn on already Grover-safe Class A primitives",
    },
    {
      id: "fips-140-3-ig-ds-module-boundary",
      section: "### 1. Assess",
      pattern:
        /NIST\s+SP\s+800-56C\s+Rev\.\s*2\s*\/\s*FIPS\s+140-3\s+IG\s+D\.S[\s\S]{0,180}`SecP256r1MLKEM768`[\s\S]{0,140}FIPS-validated\s+boundary/,
      reason: "must assess FIPS 140-3 hybrid module boundary (NIST SP 800-56C Rev. 2 / FIPS 140-3 IG D.S / SecP256r1MLKEM768) for Soleur users",
    },
    {
      id: "middlebox-clienthello-fragmentation",
      section: "### 1. Assess",
      pattern:
        /TLS\s+ClientHello\s+fragmentation\s+&\s+middlebox\s+intolerance[\s\S]{0,240}verify\s+legacy\s+firewalls,\s*corporate\s+proxies,\s*and\s+DPI\s+middleboxes\s+do\s+not\s+reset\s+multi-packet\s+ClientHellos/,
      reason: "must check TLS ClientHello fragmentation and corporate middlebox intolerance before enforcing hybrid-only",
    },
    {
      id: "sharp-edges-claimability-and-portable-link",
      section: "### 3. Sharp Edges",
      pattern:
        /Never\s+approve\s+public\s+PQC\s+claims[\s\S]{0,180}live\s+`production-image`\s+measurements[\s\S]{0,120}\[pqc-posture-defaults\.md\]\(\$\{CLAUDE_PLUGIN_ROOT\}\/skills\/plan\/references\/pqc-posture-defaults\.md\)\)[\s\S]{0,80}`soleur:legal:clo`\s+and\s+human-principal\s+sign-off\s*\(`disclosed_as:\s*"not-publicly-claimed"`/,
      reason: "must require live production-image measurements, portable pqc-posture-defaults.md link, and soleur:legal:clo + human-principal sign-off in Sharp Edges",
    },
    {
      id: "rule-interface-pqc-rulings",
      section: "## Rule interface",
      pattern:
        /\*\*PQC\s+compatibility\s+rulings\.\*\*[\s\S]{0,140}uphold\s+the\s+hybrid-first\s+mandate[\s\S]{0,140}reject\s+Class\s+A\s+symmetric\/SHA-256\s+churn,\s*check\s+FIPS\s+140-3\s+and\s+ClientHello\s+middlebox\s+boundaries[\s\S]{0,120}route\s+any\s+public\s+PQC\s+claim\s+to\s+`soleur:legal:clo`/,
      reason: "must encode PQC compatibility ruling obligations in ## Rule interface",
    },
  ],
};

export const MIN_RULES_PER_AGENT: Record<PqcTargetAgentPath, number> = {
  "agents/engineering/infra/platform-strategist.md": 9,
  "agents/engineering/infra/terraform-architect.md": 10,
  "agents/engineering/infra/infra-security.md": 6,
  "agents/engineering/review/security-sentinel.md": 7,
  "agents/engineering/cto.md": 6,
};

/**
 * Evaluates all 5 PQC-governed engineering/infra agent bodies against their ADR-343 / #13774 contracts.
 * Fails closed if the supplied map does not cover every required target agent (population floor === 5)
 * or if any agent's rule set drops below its minimum rule-count floor.
 */
export function evaluatePqcAgentContracts(
  bodiesByPath: ReadonlyMap<string, string>,
): AgentContractEvaluation {
  const failures: AgentContractFailure[] = [];
  let rulesEvaluated = 0;

  if (bodiesByPath.size !== PQC_TARGET_AGENTS.length) {
    failures.push({
      agent: "<population>",
      rule: "population-floor",
      reason: `expected exactly ${PQC_TARGET_AGENTS.length} target agents, got ${bodiesByPath.size}`,
    });
  }

  for (const agentPath of PQC_TARGET_AGENTS) {
    const rules = AGENT_RULES[agentPath];
    if (rules.length < MIN_RULES_PER_AGENT[agentPath]) {
      failures.push({
        agent: agentPath,
        rule: "rule-count-floor",
        reason: `expected >= ${MIN_RULES_PER_AGENT[agentPath]} rules, got ${rules.length}`,
      });
    }

    const rawBody = bodiesByPath.get(agentPath);
    if (typeof rawBody !== "string" || rawBody.trim().length === 0) {
      failures.push({
        agent: agentPath,
        rule: "non-empty-body",
        reason: "target agent body missing or empty",
      });
      continue;
    }

    const liveBody = stripHtmlComments(rawBody);
    for (const rule of rules) {
      if (rule.mustNotMatch && rule.section) {
        throw new Error(`negative rule ${rule.id} must not be section-scoped`);
      }
      rulesEvaluated += 1;
      const baseBody = rule.mustNotMatch ? rawBody : liveBody;
      let haystack = rule.section ? extractSection(baseBody, rule.section) : baseBody;
      if (rule.bashFenceCommandsOnly) {
        haystack = extractBashFenceCommands(haystack);
      } else if (rule.joinContinuations) {
        haystack = joinBackslashContinuations(haystack);
      }
      const matched = rule.pattern.test(haystack);
      if (rule.mustNotMatch ? matched : !matched) {
        failures.push({
          agent: agentPath,
          rule: rule.id,
          reason: rule.reason,
        });
      }
    }
  }

  return { failures, rulesEvaluated };
}

function loadLiveAgentBodies(): Map<string, string> {
  const bodies = new Map<string, string>();
  for (const agentPath of PQC_TARGET_AGENTS) {
    const parsed = parseComponent(agentPath);
    bodies.set(agentPath, parsed.body);
  }
  return bodies;
}

describe("PQC engineering & infra agent contracts (#13774 / ADR-343)", () => {
  test("population floor and total rule-count floor match live agent roster", () => {
    const liveBodies = loadLiveAgentBodies();
    expect(liveBodies.size).toBe(5);
    const { failures, rulesEvaluated } = evaluatePqcAgentContracts(liveBodies);
    const expectedMinTotal = Object.values(MIN_RULES_PER_AGENT).reduce((sum, n) => sum + n, 0);
    expect(rulesEvaluated).toBeGreaterThanOrEqual(expectedMinTotal);
    expect(failures).toEqual([]);
  });

  test.each(PQC_TARGET_AGENTS)("live agent %s satisfies all PQC contract rules", (agentPath) => {
    const liveBodies = loadLiveAgentBodies();
    const { failures } = evaluatePqcAgentContracts(liveBodies);
    const agentFailures = failures.filter((f) => f.agent === agentPath);
    expect(agentFailures).toEqual([]);
  });

  test("relative ADR-343 links in platform-strategist.md and terraform-architect.md resolve to existing files", () => {
    for (const agentPath of [
      "agents/engineering/infra/platform-strategist.md",
      "agents/engineering/infra/terraform-architect.md",
    ] as const) {
      const body = parseComponent(agentPath).body;
      const match = body.match(/\[ADR-343\]\(([^)]+)\)/);
      expect(match).not.toBeNull();
      const target = resolve(dirname(resolve(PLUGIN_ROOT, agentPath)), match?.[1] ?? "");
      expect(existsSync(target)).toBe(true);
    }
  });

  test("stripHtmlComments strips closed, nested/reconstituted, and unterminated comments while preserving inline code spans", () => {
    expect(stripHtmlComments("keep <!-- hidden --> end")).toBe("keep  end");
    expect(stripHtmlComments("keep <!-- unterminated tail")).toBe("keep ");
    expect(stripHtmlComments("<!<!-- inner -->-- hidden --> keep")).toBe(" keep");
    expect(stripHtmlComments("marker `<!-- soleur-delegation v1 -->` stays")).toBe(
      "marker `<!-- soleur-delegation v1 -->` stays",
    );
  });

  test("mutation (section scoping): relocating a valid CTO Rule interface bullet into Sharp Edges fails rule-interface-pqc-rulings", () => {
    const mutated = loadLiveAgentBodies();
    const ctoBody = mutated.get("agents/engineering/cto.md") ?? "";
    const ruleMatch = ctoBody.match(/- \*\*PQC compatibility rulings\.\*\*[^\n]*/);
    expect(ruleMatch).not.toBeNull();
    const relocated = ctoBody
      .replace(ruleMatch?.[0] ?? "", "")
      .replace("### 3. Sharp Edges\n", `### 3. Sharp Edges\n\n${ruleMatch?.[0] ?? ""}\n`);
    mutated.set("agents/engineering/cto.md", relocated);
    const { failures } = evaluatePqcAgentContracts(mutated);
    expect(failures.map((f) => [f.agent, f.rule])).toEqual([
      ["agents/engineering/cto.md", "rule-interface-pqc-rulings"],
    ]);
  });

  test("mutation (population floor): shrinking agent map below 5 fails population-floor + missing agent", () => {
    const shrunk = loadLiveAgentBodies();
    shrunk.delete("agents/engineering/cto.md");
    const { failures } = evaluatePqcAgentContracts(shrunk);
    expect(failures.map((f) => [f.agent, f.rule])).toEqual([
      ["<population>", "population-floor"],
      ["agents/engineering/cto.md", "non-empty-body"],
    ]);
  });

  test("mutation (empty/whitespace body): whitespace-only body fails non-empty-body without short-circuiting later agents", () => {
    const mutated = loadLiveAgentBodies();
    mutated.set("agents/engineering/infra/platform-strategist.md", "   \n\t\n");
    mutated.set(
      "agents/engineering/cto.md",
      (mutated.get("agents/engineering/cto.md") ?? "").replace("FIPS 140-3 IG D.S", "FIPS 140-3"),
    );
    const { failures, rulesEvaluated } = evaluatePqcAgentContracts(mutated);
    const expectedRemaining =
      Object.values(MIN_RULES_PER_AGENT).reduce((sum, n) => sum + n, 0) -
      MIN_RULES_PER_AGENT["agents/engineering/infra/platform-strategist.md"];
    expect(rulesEvaluated).toBe(expectedRemaining);
    expect(failures.map((f) => [f.agent, f.rule])).toEqual([
      ["agents/engineering/infra/platform-strategist.md", "non-empty-body"],
      ["agents/engineering/cto.md", "fips-140-3-ig-ds-module-boundary"],
    ]);
  });

  test("mutation (platform-strategist): commenting out X25519MLKEM768 or flipping vendor-blocked polarity fails exact rules", () => {
    const mutated = loadLiveAgentBodies();
    mutated.set(
      "agents/engineering/infra/platform-strategist.md",
      (mutated.get("agents/engineering/infra/platform-strategist.md") ?? "")
        .replace("X25519MLKEM768", "<!-- X25519MLKEM768 -->")
        .replace("and never a `pqc_exception`", "and require a `pqc_exception`"),
    );
    const { failures } = evaluatePqcAgentContracts(mutated);
    expect(failures.map((f) => [f.agent, f.rule])).toEqual([
      ["agents/engineering/infra/platform-strategist.md", "class-b-hybrid-tls-and-ssh"],
      ["agents/engineering/infra/platform-strategist.md", "owned-vs-vendor-blocked-polarity"],
    ]);
  });

  test("mutation (terraform-architect): deleting --key-size 512 fails luks2-explicit-pin-and-anti-churn and review-protocol", () => {
    const mutated = loadLiveAgentBodies();
    mutated.set(
      "agents/engineering/infra/terraform-architect.md",
      (mutated.get("agents/engineering/infra/terraform-architect.md") ?? "").replaceAll(
        "--key-size 512",
        "--key-size 256",
      ),
    );
    const { failures } = evaluatePqcAgentContracts(mutated);
    expect(failures.map((f) => [f.agent, f.rule])).toEqual([
      ["agents/engineering/infra/terraform-architect.md", "luks2-explicit-pin-and-anti-churn"],
      ["agents/engineering/infra/terraform-architect.md", "review-protocol-pqc-high-and-medium"],
    ]);
  });

  test("mutation (terraform-architect): deleting rotation clause while keeping 10-15yr fails long-lived-classical-cert-flag", () => {
    const mutated = loadLiveAgentBodies();
    mutated.set(
      "agents/engineering/infra/terraform-architect.md",
      (mutated.get("agents/engineering/infra/terraform-architect.md") ?? "").replace(
        "when no automated rotation path",
        "when configured in HCL",
      ),
    );
    const { failures } = evaluatePqcAgentContracts(mutated);
    expect(failures.map((f) => [f.agent, f.rule])).toEqual([
      ["agents/engineering/infra/terraform-architect.md", "long-lived-classical-cert-flag"],
    ]);
  });

  test("mutation (infra-security): commenting out cf() TLS filter in bash fence fails cloudflare-min-tls-and-tls13-cf-command", () => {
    const mutated = loadLiveAgentBodies();
    mutated.set(
      "agents/engineering/infra/infra-security.md",
      (mutated.get("agents/engineering/infra/infra-security.md") ?? "").replace(
        'cf "$BASE/zones/$ZONE_ID/settings" | jq \'.result[] | select(.id == "min_tls_version"',
        '# cf "$BASE/zones/$ZONE_ID/settings" | jq \'.result[] | select(.id == "min_tls_version"',
      ),
    );
    const { failures } = evaluatePqcAgentContracts(mutated);
    expect(failures.map((f) => [f.agent, f.rule])).toEqual([
      ["agents/engineering/infra/infra-security.md", "cloudflare-min-tls-and-tls13-cf-command"],
    ]);
  });

  test("mutation (infra-security): inverting parse boundary from before to after Verify return code fails", () => {
    const mutated = loadLiveAgentBodies();
    mutated.set(
      "agents/engineering/infra/infra-security.md",
      (mutated.get("agents/engineering/infra/infra-security.md") ?? "").replace(
        "strictly before the first `Verify return code: 0 (ok)`",
        "strictly after the first `Verify return code: 0 (ok)`",
      ),
    );
    const { failures } = evaluatePqcAgentContracts(mutated);
    expect(failures.map((f) => [f.agent, f.rule])).toEqual([
      [
        "agents/engineering/infra/infra-security.md",
        "verify-return-code-parse-boundary-and-claimability",
      ],
    ]);
  });

  test.each([
    [
      "standard -H space",
      ['curl -sS -H "Authorization: ', 'Bearer $TOKEN" https://api.cloudflare.com/client/v4/zones'].join(""),
    ],
    [
      "attached -H without space",
      ['curl -sS -H"Authorization: ', 'Bearer $TOKEN" https://api.cloudflare.com/client/v4/zones'].join(""),
    ],
    [
      "bundled short flag -sSH",
      ['curl -sSH "Authorization: ', 'Bearer $TOKEN" https://api.cloudflare.com/client/v4/zones'].join(""),
    ],
    [
      "long --header= form",
      ['curl -sS --header="Authorization: ', 'Bearer $TOKEN" https://api.cloudflare.com/client/v4/zones'].join(""),
    ],
    [
      "backslash continuation",
      ['curl -sS \\\n  -H "Authorization: ', 'Bearer $TOKEN" https://api.cloudflare.com/client/v4/zones'].join(""),
    ],
    [
      "native --oauth2-bearer flag",
      ['curl -sS --oauth2-bearer ', '"$TOKEN" https://api.cloudflare.com/client/v4/zones'].join(""),
    ],
    [
      "HTML-commented --oauth2-bearer flag",
      ['<!-- curl -sS --oauth2-bearer ', '"$TOKEN" https://api.cloudflare.com/client/v4/zones -->'].join(""),
    ],
  ])("mutation (infra-security negative guard): %s fails no-argv-bearer-curl", (_label, forbiddenLine) => {
    const mutated = loadLiveAgentBodies();
    mutated.set(
      "agents/engineering/infra/infra-security.md",
      `${mutated.get("agents/engineering/infra/infra-security.md") ?? ""}\n${forbiddenLine}\n`,
    );
    const { failures } = evaluatePqcAgentContracts(mutated);
    expect(failures.map((f) => [f.agent, f.rule])).toEqual([
      ["agents/engineering/infra/infra-security.md", "no-argv-bearer-curl"],
    ]);
  });

  test("mutation (security-sentinel): inverting Node 20/22 ecdhCurve caveat or anti-churn rule fails exact rules", () => {
    const mutated = loadLiveAgentBodies();
    mutated.set(
      "agents/engineering/review/security-sentinel.md",
      (mutated.get("agents/engineering/review/security-sentinel.md") ?? "")
        .replace('never recommend hardcoding bare `ecdhCurve: "X25519MLKEM768"`', 'always hardcode `ecdhCurve: "X25519MLKEM768"`')
        .replace("explicitly forbid churning already-safe", "always rewrite already-safe"),
    );
    const { failures } = evaluatePqcAgentContracts(mutated);
    expect(failures.map((f) => [f.agent, f.rule])).toEqual([
      ["agents/engineering/review/security-sentinel.md", "flag-classical-only-kex-and-node-caveat"],
      ["agents/engineering/review/security-sentinel.md", "forbid-class-a-churn"],
    ]);
  });

  test("mutation (cto): deleting FIPS 140-3 IG D.S fails fips-140-3-ig-ds-module-boundary", () => {
    const mutated = loadLiveAgentBodies();
    mutated.set(
      "agents/engineering/cto.md",
      (mutated.get("agents/engineering/cto.md") ?? "").replace("FIPS 140-3 IG D.S", "FIPS 140-3 IG C.G"),
    );
    const { failures } = evaluatePqcAgentContracts(mutated);
    expect(failures.map((f) => [f.agent, f.rule])).toEqual([
      ["agents/engineering/cto.md", "fips-140-3-ig-ds-module-boundary"],
    ]);
  });

  test("mutation (cto): deleting Rule interface PQC bullet fails rule-interface-pqc-rulings", () => {
    const mutated = loadLiveAgentBodies();
    mutated.set(
      "agents/engineering/cto.md",
      (mutated.get("agents/engineering/cto.md") ?? "").replace(
        /- \*\*PQC compatibility rulings\.\*\*[^\n]*/,
        "",
      ),
    );
    const { failures } = evaluatePqcAgentContracts(mutated);
    expect(failures.map((f) => [f.agent, f.rule])).toEqual([
      ["agents/engineering/cto.md", "rule-interface-pqc-rulings"],
    ]);
  });
});
