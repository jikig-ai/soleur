import { afterEach, describe, expect, test, vi } from "vitest";
import { createHmac, createHash, randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import path from "node:path";
import {
  FACTORY_RETENTION_CLASSES,
  PRIVACY_HMAC_DIRECTION,
  PRIVACY_HMAC_DOMAIN,
  PRODUCTION_FORBIDDEN_HOSTS,
  SEGMENT_ID_RE,
  buildFactoryOrchestratorDsarArtifact,
  eraseFactoryTenant,
  exportFactoryTenantManifest,
  resolveFactoryPrivacyConfig,
} from "../../server/factory-orchestrator-privacy";
import { stripComments } from "../approval/source-scan";

vi.mock("node:crypto", async (importOriginal) => {
  const actual = await importOriginal<typeof import("node:crypto")>();
  return { ...actual, randomUUID: vi.fn(actual.randomUUID) };
});

const WORKER_ORIGIN = "https://soleur-factory-orchestrator-staging.soleur.workers.dev";
const PRIVACY_SECRET = "privacy-hmac-secret-test-32-chars-minimum";
const REPO_ROOT = path.resolve(__dirname, "../../../..");

type Uuid = ReturnType<typeof randomUUID>;

function isUuid(value: string): value is Uuid {
  return /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(value);
}

/** The live lines of a TypeScript source: comments are blanked by the TypeScript parser. */
function liveLines(source: string): string[] {
  return stripComments(source, "source.ts")
    .split("\n")
    .map((line) => line.trim());
}

/**
 * Every live line that starts with `export const <name> =`. Comparing the whole list with the one
 * expected line fails on a looser live line, in this or another form, even when a commented-out copy
 * still holds the right one, which a substring match does not (#14501 CV4-1).
 */
function exportConstLines(source: string, name: string): string[] {
  return liveLines(source).filter((line) => line.startsWith(`export const ${name} =`));
}

/**
 * For each live line that uses the privacy domain, the first `direction:` line after it, or the line
 * itself when it is not the plain `domain: PRIVACY_HMAC_DOMAIN,`.
 */
function privacyDirectionLines(source: string): Array<string | undefined> {
  const lines = liveLines(source);
  return lines.flatMap((line, i) => {
    if (!/\bPRIVACY_HMAC_DOMAIN\b/.test(line) || line.startsWith("export const PRIVACY_HMAC_DOMAIN =")) return [];
    return [line === "domain: PRIVACY_HMAC_DOMAIN," ? lines.slice(i + 1).find((next) => next.startsWith("direction:")) : line];
  });
}

/** The sorted members of the `new Set([…]);` after `anchor`, which must hold double-quoted strings only. */
function extractQuotedLiterals(source: string, anchor: string): string[] {
  const live = stripComments(source, "source.ts");
  const idx = live.indexOf(anchor);
  expect(idx).toBeGreaterThan(-1);
  const start = live.indexOf("[", idx);
  expect(start).toBeGreaterThan(idx);
  const members = /^\[((?:\s*"[^"]+",)+)\s*\]\);/.exec(live.slice(start))?.[1];
  expect(members).toBeDefined();
  return Array.from(members!.matchAll(/"([^"]+)"/g), (m) => m[1]!).sort();
}

/** Whether `contracts.ts` imports the shared pattern and declares none of its own. */
function usesSharedSegmentRe(source: string): boolean {
  const live = stripComments(source, "source.ts");
  return (
    /import \{[^}]*\bSEGMENT_ID_RE,[^}]*\} from "\.\.\/\.\.\/contract\/runner-wire\.ts";/.test(live) &&
    !/(?:const|let|var)\s+SEGMENT_ID_RE\b/.test(live)
  );
}

describe("factory-orchestrator-privacy 3-state config gating", () => {
  afterEach(() => {
    vi.unstubAllEnvs();
  });

  test("returns disabled when both FACTORY_ORCHESTRATOR_URL and PRIVACY_HMAC_SECRET are unset", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", "");
    vi.stubEnv("PRIVACY_HMAC_SECRET", "");
    expect(resolveFactoryPrivacyConfig()).toEqual({ state: "disabled" });

    const fetcher = vi.fn();
    expect(await eraseFactoryTenant("tenant-1", { fetcher })).toEqual({ status: "skipped" });
    expect(await exportFactoryTenantManifest("tenant-1", { fetcher })).toEqual({ status: "skipped" });
    expect(await buildFactoryOrchestratorDsarArtifact("tenant-1", { fetcher })).toEqual({ status: "skipped" });
    expect(fetcher).not.toHaveBeenCalled();
  });

  test("fails closed when half-configured or using non-https / invalid URL", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", WORKER_ORIGIN);
    vi.stubEnv("PRIVACY_HMAC_SECRET", "");
    expect(resolveFactoryPrivacyConfig()).toEqual({
      state: "misconfigured",
      reason: "factory_privacy_half_configured",
      missingVar: "PRIVACY_HMAC_SECRET",
    });
    expect(await eraseFactoryTenant("tenant-1")).toEqual({
      status: "error",
      reason: "factory_privacy_half_configured",
    });
    await expect(exportFactoryTenantManifest("tenant-1")).rejects.toThrow(/factory_privacy_half_configured/);

    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", "");
    vi.stubEnv("PRIVACY_HMAC_SECRET", PRIVACY_SECRET);
    expect(resolveFactoryPrivacyConfig()).toEqual({
      state: "misconfigured",
      reason: "factory_privacy_half_configured",
      missingVar: "FACTORY_ORCHESTRATOR_URL",
    });

    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", "http://insecure.example.com");
    vi.stubEnv("PRIVACY_HMAC_SECRET", PRIVACY_SECRET);
    expect(resolveFactoryPrivacyConfig()).toEqual({
      state: "misconfigured",
      reason: "factory_privacy_invalid_url",
    });

    // Public DNS hostnames starting with fc/fd are allowed; IPv6/IPv4-mapped metadata literals are rejected.
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", "https://fc-factory.soleur.workers.dev");
    expect(resolveFactoryPrivacyConfig().state).toBe("enabled");
    for (const blockedUrl of [
      "https://[::ffff:169.254.169.254]",
      "https://[::ffff:127.0.0.1]",
      "https://[::]",
      "https://[fe80::1]",
    ]) {
      vi.stubEnv("FACTORY_ORCHESTRATOR_URL", blockedUrl);
      expect(resolveFactoryPrivacyConfig()).toEqual({
        state: "misconfigured",
        reason: "factory_privacy_invalid_url",
      });
    }
  });
});

describe("eraseFactoryTenant", () => {
  afterEach(() => {
    vi.unstubAllEnvs();
  });

  test("signs 9-field canonical HMAC, retries 503 art17_purge_incomplete up to 3 times, and succeeds on 200 verifiedEmpty", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", `${WORKER_ORIGIN}/`);
    vi.stubEnv("PRIVACY_HMAC_SECRET", PRIVACY_SECRET);

    const nonces: string[] = [];
    let attempts = 0;
    const fetcher = vi.fn(async (url: string, init?: RequestInit) => {
      attempts += 1;
      expect(url).toBe(`${WORKER_ORIGIN}/v1/privacy/tenants/tenant-1/erase`);
      expect(init?.redirect).toBe("error");
      const headers = new Headers(init?.headers);
      const ts = headers.get("x-soleur-timestamp") ?? "";
      const nonce = headers.get("x-soleur-nonce") ?? "";
      nonces.push(nonce);
      const opKey = headers.get("soleur-op-key") ?? "";
      const epoch = headers.get("x-soleur-execution-epoch") ?? "";
      const sig = headers.get("x-soleur-signature") ?? "";
      const bodyStr = String(init?.body ?? "");
      const bodySha = createHash("sha256").update(bodyStr).digest("hex");
      const canonical = [
        "soleur-factory/v1/privacy",
        "control-plane-to-worker",
        "POST",
        "/v1/privacy/tenants/tenant-1/erase",
        ts,
        nonce,
        opKey,
        epoch,
        bodySha,
      ].join("\n");
      const expectedSig = createHmac("sha256", Buffer.from(PRIVACY_SECRET, "utf8")).update(canonical).digest("hex");
      expect(sig).toBe(expectedSig);

      if (attempts < 3) {
        return new Response(
          JSON.stringify({
            status: "incomplete",
            reason: "art17_purge_incomplete",
            tenantId: "tenant-1",
            deletedCount: 100,
            pagesScanned: 20,
            verifiedEmpty: false,
            tombstoneInstalled: true,
            tombstoneExpiresAtIso: "2027-01-15T00:00:00.000Z",
          }),
          { status: 503, headers: { "content-type": "application/json" } },
        );
      }
      return new Response(
        JSON.stringify({
          status: "erased",
          tenantId: "tenant-1",
          deletedCount: 10,
          pagesScanned: 3,
          verifiedEmpty: true,
          tombstoneInstalled: true,
          tombstoneExpiresAtIso: "2027-01-15T00:00:00.000Z",
          cancelledRunCount: 2,
          postgresRowsDeleted: 5,
        }),
        { status: 200, headers: { "content-type": "application/json" } },
      );
    });

    const res = await eraseFactoryTenant("tenant-1", { fetcher, retryDelayMs: 0 });
    expect(res.status).toBe("erased");
    expect(attempts).toBe(3);
    expect(new Set(nonces).size).toBe(3);
  });

  test("the signed erase request equals the shared golden vector (openssl value)", async () => {
    const fixture = JSON.parse(
      readFileSync(
        path.join(REPO_ROOT, "apps/factory-orchestrator/contract/fixtures/canonical-hmac-golden-vectors.json"),
        "utf8",
      ),
    ) as { readonly vectors: ReadonlyArray<Record<string, unknown>> };
    const privacyVectors = fixture.vectors.filter((v) => v["domain"] === PRIVACY_HMAC_DOMAIN);
    expect(privacyVectors.map((v) => v["id"])).toEqual(["privacy-erase-01"]);
    const field = (name: string): string => {
      const value = privacyVectors[0]?.[name];
      if (typeof value !== "string") throw new Error(`privacy-erase-01: ${name} is not a string`);
      return value;
    };
    const nonce = field("nonce");
    if (!isUuid(nonce)) throw new Error("privacy-erase-01: nonce is not a UUID");
    const tenantId = /^\/v1\/privacy\/tenants\/([^/]+)\/erase$/.exec(field("path"))?.[1] ?? "";

    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", WORKER_ORIGIN);
    vi.stubEnv("PRIVACY_HMAC_SECRET", field("hmacMaterial"));
    const mockedUuid = vi.mocked(randomUUID);
    mockedUuid.mockClear();
    mockedUuid.mockReturnValueOnce(nonce);
    const fetcher = vi.fn(async (_url: string, _init?: RequestInit) =>
      new Response(
        JSON.stringify({
          status: "erased",
          tenantId,
          deletedCount: 0,
          pagesScanned: 1,
          verifiedEmpty: true,
          tombstoneInstalled: true,
          tombstoneExpiresAtIso: "2027-01-15T00:00:00.000Z",
          cancelledRunCount: 0,
          postgresRowsDeleted: 0,
        }),
        { status: 200, headers: { "content-type": "application/json" } },
      ),
    );

    const res = await eraseFactoryTenant(tenantId, {
      fetcher,
      retryDelayMs: 0,
      nowMs: () => Number(field("timestampSec")) * 1000,
    });
    expect(res.status).toBe("erased");
    expect(fetcher).toHaveBeenCalledTimes(1);
    expect(mockedUuid).toHaveBeenCalledTimes(1);
    const [url, init] = fetcher.mock.calls[0]!;
    const headers = new Headers(init?.headers);
    expect({
      url,
      method: init?.method,
      timestampSec: headers.get("x-soleur-timestamp"),
      nonce: headers.get("x-soleur-nonce"),
      opKey: headers.get("soleur-op-key"),
      executionEpoch: headers.get("x-soleur-execution-epoch"),
      body: init?.body,
      signature: headers.get("x-soleur-signature"),
    }).toEqual({
      url: `${WORKER_ORIGIN}${field("path")}`,
      method: field("method"),
      timestampSec: field("timestampSec"),
      nonce,
      opKey: field("opKey"),
      executionEpoch: field("executionEpoch"),
      body: field("body"),
      signature: field("expectedHex"),
    });
  });

  test("fails closed if 503 art17_purge_incomplete persists past retry budget, does not retry 401, and refuses malformed 200 or private/prod SSRF hosts", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", WORKER_ORIGIN);
    vi.stubEnv("PRIVACY_HMAC_SECRET", PRIVACY_SECRET);

    const fetcher503 = vi.fn(async () =>
      new Response(
        JSON.stringify({ status: "incomplete", reason: "art17_purge_incomplete", verifiedEmpty: false }),
        { status: 503, headers: { "content-type": "application/json" } },
      ),
    );
    const res503 = await eraseFactoryTenant("tenant-1", { fetcher: fetcher503, retryDelayMs: 0 });
    expect(res503).toEqual({
      status: "error",
      reason: "art17_purge_incomplete",
      attempts: 4,
      httpStatus: 503,
    });
    expect(fetcher503).toHaveBeenCalledTimes(4);

    // Non-retryable 401 fails on first attempt and sanitizes untrusted upstream reason.
    const fetcher401 = vi.fn(async () =>
      new Response(JSON.stringify({ reason: "bad reason with PII tenant-1!" }), { status: 401 }),
    );
    const res401 = await eraseFactoryTenant("tenant-1", { fetcher: fetcher401, retryDelayMs: 0 });
    expect(res401).toEqual({
      status: "error",
      reason: "factory_privacy_http_401",
      attempts: 1,
      httpStatus: 401,
    });
    expect(fetcher401).toHaveBeenCalledTimes(1);

    // Malformed 200 (verifiedEmpty: false) fails closed.
    const fetcherBad200 = vi.fn(async () =>
      new Response(JSON.stringify({ status: "erased", verifiedEmpty: false, tenantId: "tenant-1" }), { status: 200 }),
    );
    const resBad200 = await eraseFactoryTenant("tenant-1", { fetcher: fetcherBad200, retryDelayMs: 0 });
    expect(resBad200).toEqual({
      status: "error",
      reason: "factory_privacy_malformed_response",
      attempts: 1,
      httpStatus: 200,
    });

    // SSRF: refuses metadata IP, production Soleur hosts, and non-443 ports.
    for (const badOrigin of [
      "https://169.254.169.254",
      "https://deploy.soleur.ai",
      "https://soleur-factory-orchestrator-staging.soleur.workers.dev:8443",
      "https://soleur-factory-orchestrator-staging.soleur.workers.dev/custom?x=1",
    ]) {
      vi.stubEnv("FACTORY_ORCHESTRATOR_URL", badOrigin);
      expect(resolveFactoryPrivacyConfig()).toEqual({
        state: "misconfigured",
        reason: "factory_privacy_invalid_url",
      });
    }
  });
});

describe("exportFactoryTenantManifest & buildFactoryOrchestratorDsarArtifact", () => {
  afterEach(() => {
    vi.unstubAllEnvs();
  });

  test("paginates across 3 pages until truncated:false and returns factory-orchestrator/manifest.json artifact", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", WORKER_ORIGIN);
    vi.stubEnv("PRIVACY_HMAC_SECRET", PRIVACY_SECRET);

    const cursorsSeen: Array<string | undefined> = [];
    const fetcher = vi.fn(async (_url: string, init?: RequestInit) => {
      const body = JSON.parse(String(init?.body ?? "{}")) as { cursor?: string };
      cursorsSeen.push(body.cursor);
      if (body.cursor === undefined) {
        return new Response(
          JSON.stringify({
            schemaVersion: "1.0",
            tenantId: "tenant-1",
            erased: false,
            truncated: true,
            nextCursor: "v1:0:cur1",
            artifacts: [
              {
                key: "v1/stage-manifests/tenant-1/proj-1/run-1/art-1.json",
                retentionClass: "stage-manifests",
                projectId: "proj-1",
                runId: "run-1",
                artifactId: "art-1",
                sizeBytes: 120,
                uploadedAtIso: "2026-12-16T00:00:00.000Z",
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (body.cursor === "v1:0:cur1") {
        return new Response(
          JSON.stringify({
            schemaVersion: "1.0",
            tenantId: "tenant-1",
            erased: false,
            truncated: true,
            nextCursor: "v1:1:cur2",
            artifacts: [
              {
                key: "v1/structured-evidence/tenant-1/proj-1/run-1/art-2.json",
                retentionClass: "structured-evidence",
                projectId: "proj-1",
                runId: "run-1",
                artifactId: "art-2",
                sizeBytes: 240,
                uploadedAtIso: "2026-12-16T00:01:00.000Z",
              },
            ],
          }),
          { status: 200 },
        );
      }
      return new Response(
        JSON.stringify({
          schemaVersion: "1.0",
          tenantId: "tenant-1",
          erased: false,
          truncated: false,
          artifacts: [
            {
              key: "v1/forensic-transcripts/tenant-1/proj-1/run-1/art-3.json",
              retentionClass: "forensic-transcripts",
              projectId: "proj-1",
              runId: "run-1",
              artifactId: "art-3",
              sizeBytes: 360,
              uploadedAtIso: "2026-12-16T00:02:00.000Z",
            },
          ],
        }),
        { status: 200 },
      );
    });

    const artifact = await buildFactoryOrchestratorDsarArtifact("tenant-1", { fetcher });
    expect(artifact.status).toBe("ready");
    if (artifact.status === "ready") {
      expect(artifact.archivePath).toBe("factory-orchestrator/manifest.json");
      expect(artifact.payload.artifacts).toHaveLength(3);
      expect(cursorsSeen).toEqual([undefined, "v1:0:cur1", "v1:1:cur2"]);
    }
  });

  test("fails closed on stalled cursor or cross-tenant key/tenantId mismatch", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", WORKER_ORIGIN);
    vi.stubEnv("PRIVACY_HMAC_SECRET", PRIVACY_SECRET);

    // Stalled cursor
    await expect(
      exportFactoryTenantManifest("tenant-1", {
        fetcher: async () =>
          new Response(
            JSON.stringify({
              schemaVersion: "1.0",
              tenantId: "tenant-1",
              erased: false,
              truncated: true,
              nextCursor: "v1:0:same",
              artifacts: [],
            }),
            { status: 200 },
          ),
      }),
    ).rejects.toThrow(/stalled_cursor|cursor/i);

    // 2-step cursor cycle (c1 -> c2 -> c1) fails closed with stalled_cursor.
    let cycleCall = 0;
    await expect(
      exportFactoryTenantManifest("tenant-1", {
        fetcher: async () => {
          cycleCall += 1;
          return new Response(
            JSON.stringify({
              schemaVersion: "1.0",
              tenantId: "tenant-1",
              erased: false,
              truncated: true,
              nextCursor: cycleCall % 2 === 1 ? "v1:0:c1" : "v1:0:c2",
              artifacts: [],
            }),
            { status: 200 },
          );
        },
      }),
    ).rejects.toThrow(/stalled_cursor/i);
    expect(cycleCall).toBe(3);

    // Cross-tenant artifact key
    await expect(
      exportFactoryTenantManifest("tenant-1", {
        fetcher: async () =>
          new Response(
            JSON.stringify({
              schemaVersion: "1.0",
              tenantId: "tenant-1",
              erased: false,
              truncated: false,
              artifacts: [
                {
                  key: "v1/stage-manifests/tenant-other/proj-1/run-1/art-1.json",
                  retentionClass: "stage-manifests",
                  projectId: "proj-1",
                  runId: "run-1",
                  artifactId: "art-1",
                  sizeBytes: 50,
                  uploadedAtIso: "2026-12-16T00:00:00.000Z",
                },
              ],
            }),
            { status: 200 },
          ),
      }),
    ).rejects.toThrow(/cross_tenant/i);
  });

  test("cross-package parity: protocol constants match Worker index.ts and contracts.ts verbatim", () => {
    const workerIndex = readFileSync(
      path.join(REPO_ROOT, "apps/factory-orchestrator/worker/src/index.ts"),
      "utf8",
    );
    const workerContracts = readFileSync(
      path.join(REPO_ROOT, "apps/factory-orchestrator/worker/src/contracts.ts"),
      "utf8",
    );
    const domainLine = `export const PRIVACY_HMAC_DOMAIN = "${PRIVACY_HMAC_DOMAIN}";`;
    const directionLine = `direction: "${PRIVACY_HMAC_DIRECTION}",`;
    expect(exportConstLines(workerIndex, "PRIVACY_HMAC_DOMAIN")).toEqual([domainLine]);
    // index.ts signs three directions, so the line is read from the call that uses the privacy domain.
    expect(privacyDirectionLines(workerIndex)).toEqual([directionLine]);
    // ADR-352 D4: the Worker's SEGMENT_ID_RE is defined once in the shared runner contract and
    // imported (then re-exported) by contracts.ts, so the literal is pinned where it lives and the
    // import is pinned at the consumer.
    const runnerWire = readFileSync(
      path.join(REPO_ROOT, "apps/factory-orchestrator/contract/runner-wire.ts"),
      "utf8",
    );
    const segmentLine = `export const SEGMENT_ID_RE = ${SEGMENT_ID_RE.toString()};`;
    expect(exportConstLines(runnerWire, "SEGMENT_ID_RE")).toEqual([segmentLine]);
    // Self-check: a right line kept only in a comment, above a looser live one of any form, is not accepted.
    const edited = (source: string, from: string, to: string): string => {
      const out = source.replace(from, () => to);
      expect(out).not.toBe(source);
      return out;
    };
    const looserSegment = "export const SEGMENT_ID_RE = /^.*$/;";
    const looserDomain = 'export const PRIVACY_HMAC_DOMAIN = "soleur-factory/v1";';
    const parityCases = [
      { source: runnerWire, name: "SEGMENT_ID_RE", right: segmentLine, looser: looserSegment },
      { source: workerIndex, name: "PRIVACY_HMAC_DOMAIN", right: domainLine, looser: looserDomain },
    ];
    for (const { source, name, right, looser } of parityCases) {
      const lineComment = edited(source, right, `// ${right}\n${looser}`);
      expect(exportConstLines(lineComment, name)).toEqual([looser]);
      const blockComment = edited(source, right, `/*\n${right}\n*/\n${looser}`);
      expect(exportConstLines(blockComment, name)).toEqual([looser]);
      const annotated = edited(source, right, `/*\n${right}\n*/\n${looser.replace(" =", ": unknown =")}`);
      expect(exportConstLines(annotated, name)).toEqual([]);
    }
    const looserDirection = 'direction: "worker-to-do",';
    for (const comment of [`// ${directionLine}`, `/*\n${directionLine}\n*/`]) {
      const directionEdit = edited(workerIndex, directionLine, `${comment}\n${looserDirection}`);
      // The right line at another call site does not stand in for the privacy one.
      expect(privacyDirectionLines(`${directionEdit}\nf({\n${directionLine}\n});`)).toEqual([looserDirection]);
    }
    const oneLineCall = "f({ domain: PRIVACY_HMAC_DOMAIN, direction: \"worker-to-do\" });";
    expect(privacyDirectionLines(`${workerIndex}\n${oneLineCall}`)).toEqual([directionLine, oneLineCall]);
    expect(usesSharedSegmentRe(workerContracts)).toBe(true);
    const commentedImport = edited(workerContracts, "  SEGMENT_ID_RE,\n", "  // SEGMENT_ID_RE,\n");
    expect(usesSharedSegmentRe(commentedImport)).toBe(false);
    expect(usesSharedSegmentRe(`${workerContracts}\nconst SEGMENT_ID_RE: RegExp = /^.*$/;`)).toBe(false);
    expect(extractQuotedLiterals(workerContracts, "const ALLOWED_RETENTION_CLASSES")).toEqual(
      [...FACTORY_RETENTION_CLASSES].sort(),
    );
    expect(extractQuotedLiterals(workerContracts, "export const PRODUCTION_FORBIDDEN_HOSTS")).toEqual(
      [...PRODUCTION_FORBIDDEN_HOSTS].sort(),
    );
    // Every deploy-web-N. hostname dns.tf declares is refused, so a new web host cannot be added without it (#12868).
    const dns = readFileSync(path.join(REPO_ROOT, "apps/web-platform/infra/dns.tf"), "utf8");
    const perHost = [...dns.matchAll(/^\s*name\s*=\s*"(deploy-web-\d+)"/gm)].map((m) => `${m[1]}.soleur.ai`);
    expect(perHost.length).toBeGreaterThanOrEqual(2);
    expect(perHost.filter((host) => !PRODUCTION_FORBIDDEN_HOSTS.has(host))).toEqual([]);
    const hostOff = edited(workerContracts, '  "ssh.soleur.ai",\n', '  // "ssh.soleur.ai",\n');
    expect(extractQuotedLiterals(hostOff, "export const PRODUCTION_FORBIDDEN_HOSTS")).not.toContain("ssh.soleur.ai");
    // Self-check: a member the literal scan cannot read is refused, not skipped.
    const lastHost = '  "deploy-bridge.soleur.ai",\n]);';
    for (const tail of [
      `  "deploy-bridge.soleur.ai",\n  ...EXTRA,\n]);`,
      `  "deploy-bridge.soleur.ai",\n  'x.soleur.ai',\n]);`,
      `  "deploy-bridge.soleur.ai",\n].concat(EXTRA));`,
    ]) {
      const extended = edited(workerContracts, lastHost, tail);
      expect(() => extractQuotedLiterals(extended, "export const PRODUCTION_FORBIDDEN_HOSTS")).toThrow();
    }
  });
});
