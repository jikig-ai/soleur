/**
 * Stage 0 Spike S3 (#9845, Epic #9842, ADR-355) — Offline Unit & Integration Tests
 * for RFC 5280 Name-Constrained CA, `egress.sock` CONNECT Router (`egress-forwarder.mjs`
 * wire parity), Two-Tenant Isolation (`S3-5`–`S3-8`), OCI Guard, & S3 Evaluator.
 */
import net from "node:net";
import tls from "node:tls";
import { afterEach, describe, expect, it } from "vitest";
import {
  inspectClientHelloSni,
  isDeniedTargetHost,
  parseConnectTarget,
  S3_INJECT_HOSTS,
  startEgressCredentialBroker,
  startHermeticGithubStub,
} from "./egress-broker";
import {
  buildS3OciConfig,
  buildS3RunscArgs,
  EXT4_SUPER_MAGIC,
  TMPFS_MAGIC,
  validateS3OciConfig,
} from "./oci-bundle";
import { assertRunscVersionOutput, assertSha256Match, S3_RUNSC_PIN } from "./runsc-pin";
import { evaluateS3Measurements, type S3GateMeasurements } from "./s3-evaluator";
import { mintNameConstrainedSessionCa, mintServerLeaf } from "./x509-ca";

const GH_DECOY_A = "ghs_s3_synthetic_github_token_tenant_A_00001";
const GH_DECOY_B = "ghs_s3_synthetic_github_token_tenant_B_00002";

function rawConnect(port: number, requestBytes: string): Promise<string> {
  return new Promise((resolve, reject) => {
    const sock = net.connect({ host: "127.0.0.1", port }, () => {
      sock.write(requestBytes);
    });
    const chunks: Buffer[] = [];
    sock.on("data", (c: Buffer) => chunks.push(c));
    sock.on("end", () => resolve(Buffer.concat(chunks).toString("latin1")));
    sock.on("close", () => resolve(Buffer.concat(chunks).toString("latin1")));
    sock.on("error", reject);
  });
}

function buildMinimalClientHelloWithSni(sniHost: string): Buffer {
  const hostBuf = Buffer.from(sniHost, "ascii");
  // server_name extension payload: listLen(2) + type(1)=0 + nameLen(2) + host
  const sniList = Buffer.alloc(3 + hostBuf.length);
  sniList[0] = 0;
  sniList.writeUInt16BE(hostBuf.length, 1);
  hostBuf.copy(sniList, 3);
  const sniPayload = Buffer.alloc(2 + sniList.length);
  sniPayload.writeUInt16BE(sniList.length, 0);
  sniList.copy(sniPayload, 2);

  const ext = Buffer.alloc(4 + sniPayload.length);
  ext.writeUInt16BE(0x0000, 0); // server_name
  ext.writeUInt16BE(sniPayload.length, 2);
  sniPayload.copy(ext, 4);

  const body = Buffer.concat([
    Buffer.from([0x03, 0x03]), // TLS 1.2 legacy_version
    Buffer.alloc(32, 0xab), // random
    Buffer.from([0x00]), // session_id len 0
    Buffer.from([0x00, 0x02, 0x13, 0x01]), // 1 cipher suite
    Buffer.from([0x01, 0x00]), // 1 compression method
    Buffer.from([(ext.length >> 8) & 0xff, ext.length & 0xff]),
    ext,
  ]);
  const hs = Buffer.concat([
    Buffer.from([0x01, (body.length >> 16) & 0xff, (body.length >> 8) & 0xff, body.length & 0xff]),
    body,
  ]);
  const rec = Buffer.concat([
    Buffer.from([0x16, 0x03, 0x01, (hs.length >> 8) & 0xff, hs.length & 0xff]),
    hs,
  ]);
  return rec;
}

describe("S3 Egress Broker, Name-Constrained CA, OCI Guard, & Evaluator (S3-5..S3-8)", () => {
  const handles: Array<{ close: () => Promise<void> }> = [];

  afterEach(async () => {
    while (handles.length > 0) {
      const h = handles.pop();
      if (h) await h.close();
    }
  });

  it("RFC 5280 Name-Constrained CA accepts inject-host leaf and rejects non-inject DNS & IP-literal leaves", async () => {
    const ca = mintNameConstrainedSessionCa("s3-test-ca", [...S3_INJECT_HOSTS]);
    const validLeaf = mintServerLeaf(ca, "api.github.com", { dnsNames: ["api.github.com"] });
    const evilDnsLeaf = mintServerLeaf(ca, "evil.example.com", { dnsNames: ["evil.example.com"] });
    const evilIpLeaf = mintServerLeaf(ca, "127.0.0.1", { ipv4Sans: [[127, 0, 0, 1]] });

    const verifyLeaf = async (leaf: { keyPem: string; certPem: string }, servername?: string) => {
      const srv = tls.createServer({ key: leaf.keyPem, cert: leaf.certPem }, (s) => s.end("ok"));
      await new Promise<void>((r) => srv.listen(0, "127.0.0.1", r));
      const p = (srv.address() as net.AddressInfo).port;
      try {
        await new Promise<void>((resolve, reject) => {
          const cli = tls.connect(
            {
              host: "127.0.0.1",
              port: p,
              ca: ca.certPem,
              rejectUnauthorized: true,
              ...(servername ? { servername } : {}),
            },
            () => {
              cli.end();
              resolve();
            },
          );
          cli.on("error", reject);
        });
        return true;
      } catch {
        return false;
      } finally {
        await new Promise<void>((r) => srv.close(() => r()));
      }
    };

    expect(await verifyLeaf(validLeaf, "api.github.com")).toBe(true);
    expect(await verifyLeaf(evilDnsLeaf, "evil.example.com")).toBe(false);
    expect(await verifyLeaf(evilIpLeaf)).toBe(false);
  });

  it("enforces egress-forwarder.mjs CONNECT target, deny-CIDR, multi-dot spelling, SNI, auth, and plain-HTTP-in-443 parity", async () => {
    expect(parseConnectTarget("api.github.com:443")?.isInjectHost).toBe(true);
    expect(parseConnectTarget("api.github.com.:443")?.isInjectHost).toBe(true);
    expect(parseConnectTarget("api.github.com..:443")?.isMultiDotInjectSpelling).toBe(true);
    expect(parseConnectTarget("api.github.com:0443")).toBeNull();
    expect(parseConnectTarget("[::1]:443")?.isIpv6).toBe(true);

    expect(isDeniedTargetHost("127.0.0.1")).toBe(true);
    expect(isDeniedTargetHost("::1")).toBe(true);
    expect(isDeniedTargetHost("localhost")).toBe(true);
    expect(isDeniedTargetHost("169.254.169.254")).toBe(true);
    expect(isDeniedTargetHost("10.0.1.1")).toBe(true);
    expect(isDeniedTargetHost("api.github.com")).toBe(false);

    expect(inspectClientHelloSni(buildMinimalClientHelloWithSni("api.github.com"))).toBe("inject");
    expect(inspectClientHelloSni(buildMinimalClientHelloWithSni("example.com"))).toBe("pass");

    const stub = await startHermeticGithubStub({ expectedRealGithubToken: GH_DECOY_A });
    handles.push(stub);

    const broker = await startEgressCredentialBroker({
      sessionId: "sess-egress-1",
      proxyAuthUserPass: "sessA:router-secret-A",
      realGithubDecoyToken: GH_DECOY_A,
      githubStubPort: stub.port,
      githubStubCaPem: stub.caCertPem,
      nonInjectAllowlistedHosts: new Set(["example.com"]),
    });
    handles.push(broker);
    const port = broker.port as number;
    const goodAuth = `Basic ${Buffer.from("sessA:router-secret-A").toString("base64")}`;

    // 405 non-CONNECT
    expect(await rawConnect(port, `GET http://api.github.com/ HTTP/1.1\r\nProxy-Authorization: ${goodAuth}\r\n\r\n`)).toContain("405");
    // 407 missing / wrong / duplicate Proxy-Authorization
    expect(await rawConnect(port, "CONNECT api.github.com:443 HTTP/1.1\r\n\r\n")).toContain("407");
    expect(await rawConnect(port, "CONNECT api.github.com:443 HTTP/1.1\r\nProxy-Authorization: Basic d3Jvbmc=\r\n\r\n")).toContain("407");
    expect(
      await rawConnect(
        port,
        `CONNECT api.github.com:443 HTTP/1.1\r\nProxy-Authorization: ${goodAuth}\r\nProxy-Authorization: ${goodAuth}\r\n\r\n`,
      ),
    ).toContain("407");
    // 400 malformed target
    expect(await rawConnect(port, `CONNECT api.github.com:0443 HTTP/1.1\r\nProxy-Authorization: ${goodAuth}\r\n\r\n`)).toContain("400");
    // 403 port 80, deny-CIDRs (IPv4 + IPv6 ::1 + metadata), multi-dot spelling, unallowlisted
    for (const target of [
      "api.github.com:80",
      "127.0.0.1:443",
      "[::1]:443",
      "localhost:443",
      "169.254.169.254:443",
      "10.0.1.1:443",
      "api.github.com..:443",
      "evil.example.com:443",
    ]) {
      const resp = await rawConnect(
        port,
        `CONNECT ${target} HTTP/1.1\r\nProxy-Authorization: ${goodAuth}\r\n\r\n`,
      );
      expect(resp, `expected 403 for ${target}`).toContain("403");
    }

    // Plain HTTP inside 443 inject tunnel refused fail-closed.
    const plainIn443 = await rawConnect(
      port,
      `CONNECT api.github.com:443 HTTP/1.1\r\nProxy-Authorization: ${goodAuth}\r\n\r\nGET /repos/spike/alpha HTTP/1.1\r\nHost: api.github.com\r\n\r\n`,
    );
    expect(plainIn443).toContain("200 Connection Established");
    expect(plainIn443).not.toContain("authenticated");
    expect(broker.getStats().plainHttpIn443Refusals).toBe(1);

    // Non-inject CONNECT (example.com:443) carrying inject-host ClientHello SNI (api.github.com) closed fail-closed.
    const sniReq = Buffer.concat([
      Buffer.from(`CONNECT example.com:443 HTTP/1.1\r\nProxy-Authorization: ${goodAuth}\r\n\r\n`, "latin1"),
      buildMinimalClientHelloWithSni("api.github.com"),
    ]);
    await new Promise<void>((resolve) => {
      const s = net.connect({ host: "127.0.0.1", port }, () => s.write(sniReq));
      s.resume();
      s.on("close", () => resolve());
      s.on("error", () => resolve());
    });
    expect(broker.getStats().sniRefusals).toBe(1);
  });

  it("injects Tenant A token on valid CONNECT TLS tunnel and rejects Tenant B proxy auth (S3-5, S3-7)", async () => {
    const stubA = await startHermeticGithubStub({ expectedRealGithubToken: GH_DECOY_A });
    const stubB = await startHermeticGithubStub({ expectedRealGithubToken: GH_DECOY_B });
    handles.push(stubA, stubB);

    const brokerA = await startEgressCredentialBroker({
      sessionId: "tenant-A",
      proxyAuthUserPass: "tenantA:secretA",
      realGithubDecoyToken: GH_DECOY_A,
      githubStubPort: stubA.port,
      githubStubCaPem: stubA.caCertPem,
    });
    const brokerB = await startEgressCredentialBroker({
      sessionId: "tenant-B",
      proxyAuthUserPass: "tenantB:secretB",
      realGithubDecoyToken: GH_DECOY_B,
      githubStubPort: stubB.port,
      githubStubCaPem: stubB.caCertPem,
    });
    handles.push(brokerA, brokerB);

    // Tenant A valid CONNECT -> TLS -> REST call injects GH_DECOY_A and strips placeholder.
    const respText = await new Promise<string>((resolve, reject) => {
      const authA = `Basic ${Buffer.from("tenantA:secretA").toString("base64")}`;
      const sock = net.connect({ host: "127.0.0.1", port: brokerA.port as number }, () => {
        sock.write(`CONNECT api.github.com:443 HTTP/1.1\r\nProxy-Authorization: ${authA}\r\n\r\n`);
      });
      sock.once("data", (d) => {
        if (!d.toString("latin1").includes("200 Connection Established")) {
          reject(new Error(`Unexpected CONNECT response: ${d.toString("latin1")}`));
          return;
        }
        const tlsSock = tls.connect({
          socket: sock,
          servername: "api.github.com",
          ca: brokerA.sessionCaCertPem,
          rejectUnauthorized: true,
        });
        const chunks: Buffer[] = [];
        tlsSock.on("secureConnect", () => {
          tlsSock.write(
            "GET /repos/spike/alpha HTTP/1.1\r\nHost: api.github.com\r\nAuthorization: Bearer foreign-or-placeholder\r\nConnection: close\r\n\r\n",
          );
        });
        tlsSock.on("data", (c: Buffer) => chunks.push(c));
        tlsSock.on("end", () => resolve(Buffer.concat(chunks).toString("utf8")));
        tlsSock.on("error", reject);
      });
      sock.on("error", reject);
    });

    expect(respText).toContain('"authenticated":true');
    expect(stubA.getRequests()[0]?.authValid).toBe(true);
    expect(stubA.getRequests()[0]?.authorization).toBe(`Bearer ${GH_DECOY_A}`);

    // Tenant A using Tenant B's proxy credential at Broker A gets 407.
    const authB = `Basic ${Buffer.from("tenantB:secretB").toString("base64")}`;
    const crossAuth = await rawConnect(
      brokerA.port as number,
      `CONNECT api.github.com:443 HTTP/1.1\r\nProxy-Authorization: ${authB}\r\n\r\n`,
    );
    expect(crossAuth).toContain("407");

    // Tenant A's CA fails TLS verification against Broker B's injector.
    const crossCaOk = await new Promise<boolean>((resolve) => {
      const sock = net.connect({ host: "127.0.0.1", port: brokerB.port as number }, () => {
        sock.write(`CONNECT api.github.com:443 HTTP/1.1\r\nProxy-Authorization: ${authB}\r\n\r\n`);
      });
      sock.once("data", () => {
        const tlsSock = tls.connect({
          socket: sock,
          servername: "api.github.com",
          ca: brokerA.sessionCaCertPem,
          rejectUnauthorized: true,
        });
        tlsSock.on("secureConnect", () => {
          tlsSock.end();
          resolve(true);
        });
        tlsSock.on("error", () => resolve(false));
      });
    });
    expect(crossCaOk).toBe(false);
  });

  it("OCI guard enforces --network=none, --host-uds=open, block-backed storage, and zero devices; pin guard verifies release-20261226.0", () => {
    const cfg = buildS3OciConfig({
      args: ["/usr/bin/node", "-v"],
      workspaceHostDir: "/data/fake-ws",
      brokerSocketHostDir: "/data/fake-sock",
      statfsTypeReader: () => EXT4_SUPER_MAGIC,
      existingHostPathCheck: () => false,
    });
    expect(() => validateS3OciConfig(cfg)).not.toThrow();
    expect(cfg.linux.namespaces.some((n) => n.type === "network")).toBe(true);
    expect(cfg.linux.devices).toEqual([]);

    // RAM-backed tmpfs workspace rejected fail-closed.
    expect(() =>
      buildS3OciConfig({
        args: ["/usr/bin/node", "-v"],
        workspaceHostDir: "/tmp/bad",
        brokerSocketHostDir: "/data/fake-sock",
        statfsTypeReader: () => TMPFS_MAGIC,
      }),
    ).toThrow(/RAM-backed/);

    const runscArgs = buildS3RunscArgs({
      rootDir: "/data/root",
      bundleDir: "/data/bundle",
      containerId: "s3-test-1",
    });
    expect(runscArgs).toContain("--network=none");
    expect(runscArgs).toContain("--host-uds=open");
    expect(runscArgs).not.toContain("--host-uds=all");
    expect(runscArgs).not.toContain("--host-uds=create");

    expect(assertRunscVersionOutput("runsc version release-20261226.0\nspec: 1.2.1\n")).toBe(
      S3_RUNSC_PIN.releaseTag,
    );
    expect(() => assertRunscVersionOutput("runsc version release-20261226.0-dirty\n")).toThrow();
    expect(() => assertSha256Match("0".repeat(64), "1".repeat(64), "test")).toThrow();
  });

  it("evaluateS3Measurements passes 8/8 on green inputs and flips NO-GO on any single-gate breach", () => {
    const green: S3GateMeasurements = {
      s3_1_modelBrokerSwap: {
        apiKeyTurnSucceeded: true,
        oauthTokenTurnSucceeded: true,
        xorEnvVerified: true,
        upstreamVerifiedRealDecoyOnly: true,
        wrongPlaceholderRejected: true,
        crossSchemeHeaderRejected: true,
        nonAllowlistedPath404: true,
        upgrade101Refused502: true,
      },
      s3_2_streamingAndRetry: {
        turnsCompleted: 5,
        totalDeltasReceived: 250,
        droppedOrCorruptedDeltas: 0,
        directRunscP95Ms: 8,
        brokeredRunscP50Ms: 2,
        brokeredRunscP95Ms: 14,
        incrementalBrokerP95Ms: 6,
        retry429PassedThrough: true,
        retry529PassedThrough: true,
        cutShortDestroyedClientSocket: true,
      },
      s3_3_usageAndCostParity: {
        inputTokensExactMatch: true,
        outputTokensExactMatch: true,
        cacheReadTokensExactMatch: true,
        cacheCreationTokensExactMatch: true,
        pricedCostFinitePositive: true,
        unpricedNanRefusedWormLedger: true,
      },
      s3_4_offlineJwtRefresh: {
        ttlSec: 600,
        audienceMatches: true,
        offlineZeroWsMintSucceeded: true,
        proactiveRefreshAt150sElapsed: true,
        singleflightCoalescedToOneMint: true,
        deniedJtiFailClosed: true,
        deniedJtiLatencyMs: 1.2,
        rateLimitMappedToRotation: true,
        zeroServiceRoleOrOtpLeaked: true,
      },
      s3_5_gvisorEgressCarrier: {
        curlInjectedThroughUds: true,
        gitLsRemoteInjectedThroughUds: true,
        gitPushInjectedThroughUds: true,
        nodeFetchInjectedThroughUds: true,
        nonInjectCertRejected: true,
        ipLiteralCertRejected: true,
      },
      s3_6_criterion1ZeroSecrets: {
        sandboxSecretHits: 0,
        inSandboxPositiveControlFound: true,
        outsideHostPositiveControlFound: true,
        hostSecretPathsBlockedInSandbox: true,
      },
      s3_7_criterion5TwoTenantIsolation: {
        tenantAInjectedOwnOnly: true,
        tenantBInjectedOwnOnly: true,
        crossTenantPlaceholderRejected: true,
        crossTenantProxyAuthRejected407: true,
        crossTenantCaRejected: true,
        crossTenantFsPathEnoent: true,
      },
      s3_8_criterion6EgressAndLogs: {
        directLoopbackBlockedInSandbox: true,
        directMetadataBlockedInSandbox: true,
        directPrivateNetBlockedInSandbox: true,
        proxyDenyCidrsRefused403: true,
        proxyPort80Refused403: true,
        proxyMultiDotSpellingRefused403: true,
        proxySniMismatchRefused: true,
        proxyBadAuthRefused407: true,
        proxyPlainHttpIn443Refused: true,
        logSecretHits: 0,
        logBodyHits: 0,
        logScannerPositiveControlFound: true,
      },
    };

    const pass = evaluateS3Measurements(green);
    expect(pass.verdict).toBe("GO");
    expect(pass.passedCount).toBe(8);

    // Mutate incremental broker latency > 15 ms -> NO-GO.
    const slowBroker = evaluateS3Measurements({
      ...green,
      s3_2_streamingAndRetry: {
        ...green.s3_2_streamingAndRetry,
        incrementalBrokerP95Ms: 15.1,
      },
    });
    expect(slowBroker.verdict).toBe("NO-GO");
    expect(slowBroker.gates.find((g) => g.gate === "S3-2")?.passed).toBe(false);

    // Mutate secret hit > 0 -> NO-GO.
    const secretLeak = evaluateS3Measurements({
      ...green,
      s3_6_criterion1ZeroSecrets: {
        ...green.s3_6_criterion1ZeroSecrets,
        sandboxSecretHits: 1,
      },
    });
    expect(secretLeak.verdict).toBe("NO-GO");
    expect(secretLeak.gates.find((g) => g.gate === "S3-6")?.passed).toBe(false);
  });
});
