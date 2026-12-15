import { describe, expect, test } from "bun:test";
import { parseComponent } from "./helpers";

export interface AgentContractFailure {
  agent: string;
  rule: string;
  reason: string;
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
  pattern: RegExp;
  reason: string;
  mustNotMatch?: boolean;
}

/**
 * Strip HTML comments (including unterminated trailing comments) so commented-out
 * directives can never satisfy a live agent contract check.
 */
export function stripHtmlComments(markdown: string): string {
  return markdown.replace(/<!--[\s\S]*?-->/g, "").replace(/<!--[\s\S]*$/g, "");
}

const ARGV_BEARER_CURL_RE =
  /\bcurl\b[^\n]*(?:-H|--header)\s+['"]?\s*Authorization\s*:\s*Bearer\b/i;

const AGENT_RULES: Record<PqcTargetAgentPath, readonly AgentRule[]> = {
  "agents/engineering/infra/platform-strategist.md": [
    {
      id: "hndl-mosca-horizon",
      pattern: /\bHNDL\b[\s\S]{0,200}Mosca/i,
      reason: "must evaluate HNDL horizon via Mosca's inequality before HCL exists",
    },
    {
      id: "class-b-hybrid-tls",
      pattern: /\bX25519MLKEM768\b/,
      reason: "must default Class B TLS 1.3 key exchange to X25519MLKEM768",
    },
    {
      id: "class-b-hybrid-ssh",
      pattern: /\bmlkem768x25519-sha256\b[\s\S]{0,120}\bsntrup761x25519-sha512@openssh\.com\b/,
      reason: "must specify hybrid OpenSSH KEX defaults (mlkem768x25519-sha256 and sntrup761x25519-sha512@openssh.com)",
    },
    {
      id: "class-b-hybrid-age",
      pattern: /\bage1pq1/,
      reason: "must require age1pq1... hybrid escrow for offline recovery",
    },
    {
      id: "classical-fallback-preserved",
      pattern: /classical\s+TLS\s*1\.2\+\s*\/\s*SSH\s+fallback/i,
      reason: "must preserve classical TLS 1.2+ / SSH fallback for external peers",
    },
    {
      id: "class-a-anti-churn",
      pattern: /Class\s+A[\s\S]{0,260}(?:do\s+NOT|forbid|never)[\s\S]{0,80}churn/i,
      reason: "must explicitly forbid churning already Grover-safe Class A symmetric/SHA-256 stores",
    },
    {
      id: "class-c-crypto-agility",
      pattern: /Class\s+C[\s\S]{0,260}crypto-agil[\s\S]{0,220}ML-DSA/i,
      reason: "must require Class C crypto-agility and archival FIPS 204/205 (ML-DSA / SLH-DSA) planning",
    },
    {
      id: "owned-vs-vendor-blocked-polarity",
      pattern: /pqc_exception[\s\S]{0,180}vendor-blocked[\s\S]{0,120}pqc_evidence/i,
      reason: "must separate owned classical-exception (pqc_exception) from vendor-blocked (pqc_evidence, never pqc_exception)",
    },
    {
      id: "claimability-not-publicly-claimed",
      pattern: /disclosed_as:\s*"not-publicly-claimed"[\s\S]{0,200}soleur:legal:clo/,
      reason: "must default disclosed_as to not-publicly-claimed until live measurement and soleur:legal:clo sign-off",
    },
    {
      id: "adr-343-link",
      pattern: /ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract\.md/,
      reason: "must reference ADR-343 alongside ADR-140",
    },
  ],
  "agents/engineering/infra/terraform-architect.md": [
    {
      id: "luks2-explicit-pin",
      pattern: /cryptsetup\s+luksFormat\s+--type\s+luks2\s+--cipher\s+aes-xts-plain64\s+--key-size\s+512/,
      reason: "must pin exact LUKS2 command flags (--type luks2 --cipher aes-xts-plain64 --key-size 512)",
    },
    {
      id: "cloudflare-min-tls-and-tls13",
      pattern: /min_tls_version\s*=\s*"1\.2"[\s\S]{0,260}tls_1_3\s*=\s*"on"/,
      reason: "must require Cloudflare min_tls_version = \"1.2\" (preserving fallback) and tls_1_3 = \"on\"",
    },
    {
      id: "cloudflare-v4-and-v5-syntax",
      pattern: /cloudflare_zone_settings_override[\s\S]{0,500}cloudflare_zone_setting/,
      reason: "must cover Cloudflare v4 cloudflare_zone_settings_override and v5 cloudflare_zone_setting syntax",
    },
    {
      id: "aws-lb-tls13-policy",
      pattern: /ELBSecurityPolicy-TLS13-1-2/,
      reason: "must require TLS 1.3-capable AWS load balancer security policies preserving TLS 1.2 fallback",
    },
    {
      id: "long-lived-classical-cert-flag",
      pattern: /10[–-]15\s*yr|10[–-]15\s+years[\s\S]{0,220}rotat/i,
      reason: "must flag long-lived (10-15yr) classical certs lacking an automated rotation path",
    },
    {
      id: "provider-skills-scope-preserved",
      pattern: /load `soleur:provider-skills` with provider `terraform` as reference only/,
      reason: "must preserve the soleur:provider-skills sentence in ## Scope",
    },
    {
      id: "adr-343-link",
      pattern: /ADR-343-post-quantum-cryptography-triage-claimability-and-ledger-contract\.md/,
      reason: "must cross-reference ADR-343",
    },
  ],
  "agents/engineering/infra/infra-security.md": [
    {
      id: "openssl-hybrid-pq-kex-cli",
      pattern: /openssl\s+s_client\s+-connect\s+<domain>:443\s+-servername\s+<domain>\s+-tls1_3\s+-groups\s+X25519MLKEM768:X25519/,
      reason: "must document the CLI OpenSSL hybrid PQ KEX probe with -groups X25519MLKEM768:X25519",
    },
    {
      id: "openssl-sub-3-5-fallback",
      pattern: /OpenSSL\s*<\s*3\.5[\s\S]{0,450}unverified\s*\(local\s+OpenSSL\s*<\s*3\.5\)/,
      reason: "must document OpenSSL < 3.5 / LibreSSL graceful fallback instead of misreporting server PQC failure",
    },
    {
      id: "verify-return-code-parse-boundary",
      pattern: /Verify return code:\s*0 \(ok\)/,
      reason: "must bound handshake parsing before Verify return code: 0 (ok) against OpenSSL 4.x post-handshake spoofing",
    },
    {
      id: "cloudflare-min-tls-and-tls13-audit",
      pattern: /select\(\.id == "min_tls_version" or \.id == "tls_1_3" or \.id == "0rtt"\)/,
      reason: "must inspect Cloudflare zone min_tls_version, tls_1_3, and 0rtt via cf() stdin config",
    },
    {
      id: "no-argv-bearer-curl",
      pattern: ARGV_BEARER_CURL_RE,
      mustNotMatch: true,
      reason: "must NEVER pass Authorization: Bearer tokens in curl argv (use cf() stdin config)",
    },
  ],
  "agents/engineering/review/security-sentinel.md": [
    {
      id: "flag-classical-asymmetric-wrapping",
      pattern: /RSA-OAEP[\s\S]{0,140}X25519[\s\S]{0,200}age1pq1/,
      reason: "must flag classical-only long-lived asymmetric wrapping (RSA-OAEP, raw X25519, classical age)",
    },
    {
      id: "flag-128-bit-symmetric",
      pattern: /AES-128/,
      reason: "must flag 128-bit symmetric keys on new stores/envelopes",
    },
    {
      id: "flag-classical-only-kex-and-node-caveat",
      pattern: /ecdhCurve[\s\S]{0,240}Node\s+20\/22[\s\S]{0,200}OpenSSL\s+3\.0/,
      reason: "must flag classical-only KEX pins while warning against bare ecdhCurve: X25519MLKEM768 on Node 20/22 LTS (OpenSSL 3.0)",
    },
    {
      id: "flag-unversioned-envelopes",
      pattern: /unversioned[\s\S]{0,200}algorithm\s+ID/i,
      reason: "must flag unversioned custom crypto/BYOK envelopes lacking magic/version + algorithm ID header",
    },
    {
      id: "forbid-class-a-churn",
      pattern: /(?:forbid|do\s+NOT)[\s\S]{0,60}churn[\s\S]{0,120}AES-256-GCM[\s\S]{0,140}aes-xts-plain64[\s\S]{0,140}SHA-256/i,
      reason: "must explicitly forbid churning already-safe AES-256-GCM / LUKS2 aes-xts-plain64 / SHA-256",
    },
    {
      id: "claimability-gate",
      pattern: /not-publicly-claimed[\s\S]{0,180}soleur:legal:clo|soleur:legal:clo[\s\S]{0,180}not-publicly-claimed/,
      reason: "must block premature public PQC claims without live production-image measurement and soleur:legal:clo sign-off",
    },
  ],
  "agents/engineering/cto.md": [
    {
      id: "hybrid-first-classical-fallback",
      pattern: /X25519MLKEM768[\s\S]{0,360}0%\s+legacy\s+breakage/,
      reason: "must codify the hybrid-first mandate preserving classical TLS/SSH fallback until telemetry proves 0% legacy breakage",
    },
    {
      id: "fips-140-3-module-boundary",
      pattern: /FIPS\s+140-3[\s\S]{0,260}SecP256r1MLKEM768/,
      reason: "must assess FIPS 140-3 hybrid module boundary (SP 800-56C / IG C.G / SecP256r1MLKEM768) for Soleur users",
    },
    {
      id: "middlebox-clienthello-fragmentation",
      pattern: /ClientHello[\s\S]{0,220}middlebox/i,
      reason: "must check TLS ClientHello fragmentation and corporate middlebox intolerance",
    },
    {
      id: "anti-churn-class-a",
      pattern: /Reject\s+churn[\s\S]{0,100}Class\s+A[\s\S]{0,140}AES-256-GCM[\s\S]{0,120}SHA-256/i,
      reason: "must reject churn on already Grover-safe Class A primitives",
    },
    {
      id: "claimability-clo-routing",
      pattern: /not-publicly-claimed[\s\S]{0,200}soleur:legal:clo|soleur:legal:clo[\s\S]{0,200}not-publicly-claimed/,
      reason: "must route public PQC claims to soleur:legal:clo and keep disclosed_as not-publicly-claimed until live measurement",
    },
  ],
};

/**
 * Evaluates all 5 PQC-governed engineering/infra agent bodies against their ADR-343 / #13774 contracts.
 * Fails closed if the supplied map does not cover every required target agent (population floor === 5).
 */
export function evaluatePqcAgentContracts(
  bodiesByPath: ReadonlyMap<string, string>,
): AgentContractFailure[] {
  const failures: AgentContractFailure[] = [];

  if (bodiesByPath.size !== PQC_TARGET_AGENTS.length) {
    failures.push({
      agent: "<population>",
      rule: "population-floor",
      reason: `expected exactly ${PQC_TARGET_AGENTS.length} target agents, got ${bodiesByPath.size}`,
    });
  }

  for (const agentPath of PQC_TARGET_AGENTS) {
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
    const rules = AGENT_RULES[agentPath];
    for (const rule of rules) {
      const matched = rule.pattern.test(liveBody);
      if (rule.mustNotMatch ? matched : !matched) {
        failures.push({
          agent: agentPath,
          rule: rule.id,
          reason: rule.reason,
        });
      }
    }
  }

  return failures;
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
  const liveBodies = loadLiveAgentBodies();

  test("all 5 target engineering/infra agents exist and satisfy every live PQC contract", () => {
    expect(liveBodies.size).toBe(5);
    const failures = evaluatePqcAgentContracts(liveBodies);
    expect(failures).toEqual([]);
  });

  test("mutation 1 (dispatch vacuity): shrinking the agent map below 5 fails population-floor", () => {
    const shrunk = new Map(liveBodies);
    shrunk.delete("agents/engineering/cto.md");
    const failures = evaluatePqcAgentContracts(shrunk);
    expect(failures.some((f) => f.rule === "population-floor")).toBe(true);
    expect(failures.some((f) => f.agent === "agents/engineering/cto.md")).toBe(true);
  });

  test("mutation 2: deleting --key-size 512 or commenting out X25519MLKEM768 fails with exact rule IDs", () => {
    const mutated = new Map(liveBodies);
    mutated.set(
      "agents/engineering/infra/terraform-architect.md",
      (mutated.get("agents/engineering/infra/terraform-architect.md") ?? "").replaceAll(
        "--key-size 512",
        "--key-size 256",
      ),
    );
    mutated.set(
      "agents/engineering/infra/platform-strategist.md",
      (mutated.get("agents/engineering/infra/platform-strategist.md") ?? "").replaceAll(
        "X25519MLKEM768",
        "<!-- X25519MLKEM768 -->",
      ),
    );

    const failures = evaluatePqcAgentContracts(mutated);
    expect(
      failures.some(
        (f) =>
          f.agent === "agents/engineering/infra/terraform-architect.md" &&
          f.rule === "luks2-explicit-pin",
      ),
    ).toBe(true);
    expect(
      failures.some(
        (f) =>
          f.agent === "agents/engineering/infra/platform-strategist.md" &&
          f.rule === "class-b-hybrid-tls",
      ),
    ).toBe(true);
  });

  test("mutation 3 (non-short-circuit): deleting FIPS 140-3 & middlebox check from the 5th agent fails cto.md", () => {
    const mutated = new Map(liveBodies);
    mutated.set(
      "agents/engineering/cto.md",
      (mutated.get("agents/engineering/cto.md") ?? "")
        .replaceAll("FIPS 140-3", "classical-only")
        .replaceAll("ClientHello", "handshake"),
    );

    const failures = evaluatePqcAgentContracts(mutated);
    expect(
      failures.some(
        (f) =>
          f.agent === "agents/engineering/cto.md" &&
          f.rule === "fips-140-3-module-boundary",
      ),
    ).toBe(true);
    expect(
      failures.some(
        (f) =>
          f.agent === "agents/engineering/cto.md" &&
          f.rule === "middlebox-clienthello-fragmentation",
      ),
    ).toBe(true);
  });

  test("mutation 4 (negative security guard): injecting argv Bearer curl into infra-security.md fails", () => {
    const mutated = new Map(liveBodies);
    const forbiddenLine = [
      'curl -sS -H "Authorization: ',
      'Bearer $TOKEN" https://api.cloudflare.com/client/v4/zones',
    ].join("");
    mutated.set(
      "agents/engineering/infra/infra-security.md",
      `${mutated.get("agents/engineering/infra/infra-security.md") ?? ""}\n${forbiddenLine}\n`,
    );

    const failures = evaluatePqcAgentContracts(mutated);
    expect(
      failures.some(
        (f) =>
          f.agent === "agents/engineering/infra/infra-security.md" &&
          f.rule === "no-argv-bearer-curl",
      ),
    ).toBe(true);
  });
});
