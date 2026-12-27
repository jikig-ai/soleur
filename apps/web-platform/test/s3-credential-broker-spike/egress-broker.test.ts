/**
 * Stage 0 Spike S3 (#9845, Epic #9842, ADR-355) — Offline Unit & Integration Tests
 * for RFC 5280 Name-Constrained CA, `egress.sock` CONNECT Router (`egress-forwarder.mjs`
 * wire parity), Two-Tenant Isolation (`S3-5`–`S3-8`), OCI Guard, Runsc Pin, & S3 Evaluator.
 */
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import tls from "node:tls";
import { afterEach, describe, expect, it } from "vitest";
import {
  buildMinimalClientHelloWithSni,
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
  materializeS3OciBundle,
  RAMFS_MAGIC,
  TMPFS_MAGIC,
  validateS3OciConfig,
} from "./oci-bundle";
import {
  assertRunscVersionOutput,
  assertSha256Match,
  normalizeRunscArch,
  S3_RUNSC_PIN,
  verifyInstalledRunscBinary,
} from "./runsc-pin";
import { evaluateS3Measurements, type S3GateMeasurements } from "./s3-evaluator";
import { mintNameConstrainedSessionCa, mintServerLeaf, verifyLeafAgainstCa } from "./x509-ca";

const GH_DECOY_A = ["s3", "decoy", "github", "token", "tenantA", "00001"].join("-");
const GH_DECOY_B = ["s3", "decoy", "github", "token", "tenantB", "00002"].join("-");

function rawConnect(port: number, requestBytes: string | Buffer): Promise<string> {
  return new Promise((resolve) => {
    const sock = net.connect({ host: "127.0.0.1", port }, () => {
      sock.write(requestBytes);
    });
    const chunks: Buffer[] = [];
    const done = (): void => resolve(Buffer.concat(chunks).toString("latin1"));
    sock.on("data", (c: Buffer) => chunks.push(c));
    sock.on("end", done);
    sock.on("close", done);
    sock.on("error", done);
  });
}

function makeGreenS3Measurements(): S3GateMeasurements {
  return {
    s3_1_modelBrokerSwap: {
      apiKeyTurnSucceeded: true,
      oauthTokenTurnSucceeded: true,
      xorEnvVerified: true,
      upstreamVerifiedRealDecoyOnly: true,
      wrongPlaceholderRejected: true,
      crossSchemeHeaderRejected: true,
      nonAllowlistedPath404: true,
      nonPostMethod404: true,
      upgrade101Refused502: true,
    },
    s3_2_streamingAndRetry: {
      turnsCompleted: 5,
      minDeltasPerTurnObserved: 50,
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
      jtiUuidValid: true,
      offlineZeroWsMintSucceeded: true,
      refreshElapsedSec: 150,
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
      gitCloneInjectedThroughUds: true,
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
      proxyNonAllowlistedHostRefused403: true,
      proxyMultiDotSpellingRefused403: true,
      proxySniMismatchRefused: true,
      proxyBadAuthRefused407: true,
      proxyMissingAuthRefused407: true,
      proxyNonConnectRefused405: true,
      proxyMalformedTargetRefused400: true,
      proxyPlainHttpIn443Refused: true,
      logSecretHits: 0,
      logBodyHits: 0,
      logScannerPositiveControlFound: true,
    },
  };
}

describe("S3 Egress Broker, Name-Constrained CA, OCI Guard, & Evaluator (S3-5..S3-8)", () => {
  const handles: Array<{ close: () => Promise<void> }> = [];

  afterEach(async () => {
    const toClose = handles.splice(0).reverse();
    await Promise.allSettled(toClose.map((h) => h.close()));
  });

  it("RFC 5280 Name-Constrained CA accepts inject-host leaf and rejects non-inject, lookalike, and IP-literal leaves", async () => {
    expect([...S3_INJECT_HOSTS]).toEqual([
      "github.com",
      "api.github.com",
      "uploads.github.com",
      "codeload.github.com",
    ]);
    expect(() => mintNameConstrainedSessionCa("bad-empty", [])).toThrow(/non-empty/);
    expect(() => mintNameConstrainedSessionCa("bad-host", ["bad host!"])).toThrow(/invalid DNS/);

    const ca = mintNameConstrainedSessionCa("s3-test-ca", [...S3_INJECT_HOSTS]);
    const validLeaf = mintServerLeaf(ca, "api.github.com", { dnsNames: ["api.github.com"] });
    const evilDnsLeaf = mintServerLeaf(ca, "evil.example.com", { dnsNames: ["evil.example.com"] });
    const lookalikeLeaf = mintServerLeaf(ca, "evilgithub.com", { dnsNames: ["evilgithub.com"] });
    const evilIpLeaf = mintServerLeaf(ca, "127.0.0.1", { ipv4Sans: [[127, 0, 0, 1]] });
    expect(() => mintServerLeaf(ca, "bad", { dnsNames: ["not a host!"] })).toThrow(/invalid leaf DNS/);

    expect(await verifyLeafAgainstCa(validLeaf, ca.certPem, "api.github.com")).toBe(true);
    expect(await verifyLeafAgainstCa(evilDnsLeaf, ca.certPem, "evil.example.com")).toBe(false);
    expect(await verifyLeafAgainstCa(lookalikeLeaf, ca.certPem, "evilgithub.com")).toBe(false);
    expect(await verifyLeafAgainstCa(evilIpLeaf, ca.certPem)).toBe(false);
  });

  it("enforces egress-forwarder.mjs CONNECT order (400 before 407), IPv6 deny-CIDRs, SNI allow+deny, and HTTP/1.1 parser hardening", async () => {
    expect(parseConnectTarget("api.github.com:443")?.isInjectHost).toBe(true);
    expect(parseConnectTarget("api.github.com.:443")?.isInjectHost).toBe(true);
    expect(parseConnectTarget("api.github.com..:443")?.isMultiDotInjectSpelling).toBe(true);
    expect(parseConnectTarget("api.github.com:0443")).toBeNull();
    expect(parseConnectTarget("[::1]:443")?.isIpv6).toBe(true);

    // IPv4 + canonical & non-canonical IPv6 deny checks (and global unicast fc::1 NOT denied).
    for (const denied of [
      "127.0.0.1",
      "::1",
      "0:0:0:0:0:0:0:1",
      "0000::1",
      "::ffff:127.0.0.1",
      "::ffff:7f00:1",
      "0:0:0:0:0:ffff:127.0.0.1",
      "::127.0.0.1",
      "64:ff9b::127.0.0.1",
      "fe80::1",
      "fc00::1",
      "localhost",
      "169.254.169.254",
      "10.0.1.1",
    ]) {
      expect(isDeniedTargetHost(denied), `expected denied: ${denied}`).toBe(true);
    }
    expect(isDeniedTargetHost("api.github.com")).toBe(false);
    expect(isDeniedTargetHost("fc::1")).toBe(false);

    expect(inspectClientHelloSni(buildMinimalClientHelloWithSni("api.github.com"))).toBe("inject");
    expect(inspectClientHelloSni(buildMinimalClientHelloWithSni("api.github.com."))).toBe("inject");
    expect(inspectClientHelloSni(buildMinimalClientHelloWithSni("example.com"))).toBe("pass");
    expect(inspectClientHelloSni(Buffer.from([0x16, 0x03]))).toBe("more");
    expect(inspectClientHelloSni(Buffer.from("GET / HTTP/1.1\r\n"))).toBe("malformed");

    // Non-inject passthrough echo server (positive control for non-inject SNI `example.com`).
    const passthroughReceived: Buffer[] = [];
    const passthroughSrv = net.createServer((s) => {
      s.once("data", (c) => {
        passthroughReceived.push(c);
        s.end("PASSTHROUGH_OK");
      });
    });
    await new Promise<void>((r) => passthroughSrv.listen(0, "127.0.0.1", r));
    handles.push({ close: () => new Promise<void>((r) => passthroughSrv.close(() => r())) });
    const passthroughPort = (passthroughSrv.address() as net.AddressInfo).port;

    const stub = await startHermeticGithubStub({ expectedRealGithubToken: GH_DECOY_A });
    handles.push(stub);

    const broker = await startEgressCredentialBroker({
      sessionId: "sess-egress-1",
      proxyAuthUserPass: "sessA:router-secret-A",
      realGithubDecoyToken: GH_DECOY_A,
      githubStubPort: stub.port,
      githubStubCaPem: stub.caCertPem,
      nonInjectAllowlistedHosts: new Set(["example.com"]),
      nonInjectPassthroughPort: passthroughPort,
    });
    handles.push(broker);
    const port = broker.port as number;
    const goodAuth = `Basic ${Buffer.from("sessA:router-secret-A").toString("base64")}`;

    // 405 non-CONNECT
    expect(await rawConnect(port, `GET http://api.github.com/ HTTP/1.1\r\nProxy-Authorization: ${goodAuth}\r\n\r\n`)).toContain("405");
    // F105: 400 malformed target returned BEFORE 407 auth even when Proxy-Authorization is absent.
    expect(await rawConnect(port, "CONNECT api.github.com:0443 HTTP/1.1\r\n\r\n")).toContain("400");
    // 407 missing / wrong / duplicate Proxy-Authorization
    expect(await rawConnect(port, "CONNECT api.github.com:443 HTTP/1.1\r\n\r\n")).toContain("407");
    expect(await rawConnect(port, "CONNECT api.github.com:443 HTTP/1.1\r\nProxy-Authorization: Basic d3Jvbmc=\r\n\r\n")).toContain("407");
    expect(
      await rawConnect(
        port,
        `CONNECT api.github.com:443 HTTP/1.1\r\nProxy-Authorization: ${goodAuth}\r\nProxy-Authorization: ${goodAuth}\r\n\r\n`,
      ),
    ).toContain("407");
    // 403 port 80, deny-CIDRs (IPv4 + IPv6 ::1 + expanded IPv6 + metadata), multi-dot spelling, unallowlisted
    for (const target of [
      "api.github.com:80",
      "127.0.0.1:443",
      "[::1]:443",
      "[0:0:0:0:0:0:0:1]:443",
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

    // Non-inject CONNECT positive control: example.com with SNI example.com passes through to passthroughPort.
    const goodSniResp = await rawConnect(
      port,
      Buffer.concat([
        Buffer.from(`CONNECT example.com:443 HTTP/1.1\r\nProxy-Authorization: ${goodAuth}\r\n\r\n`, "latin1"),
        buildMinimalClientHelloWithSni("example.com"),
      ]),
    );
    expect(goodSniResp).toContain("PASSTHROUGH_OK");
    expect(passthroughReceived.length).toBe(1);

    // Non-inject CONNECT negative control: example.com carrying inject SNI api.github.com closed fail-closed.
    const badSniResp = await rawConnect(
      port,
      Buffer.concat([
        Buffer.from(`CONNECT example.com:443 HTTP/1.1\r\nProxy-Authorization: ${goodAuth}\r\n\r\n`, "latin1"),
        buildMinimalClientHelloWithSni("api.github.com"),
      ]),
    );
    expect(badSniResp).not.toContain("PASSTHROUGH_OK");
    expect(broker.getStats().sniRefusals).toBe(1);

    // Malformed Content-Length (NaN) and Transfer-Encoding: chunked inside inject TLS tunnel fail closed without looping.
    for (const badInnerReq of [
      "POST /repos/spike/alpha HTTP/1.1\r\nHost: api.github.com\r\nContent-Length: abc\r\n\r\n",
      "POST /repos/spike/alpha HTTP/1.1\r\nHost: api.github.com\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n",
    ]) {
      const preInjectCount = broker.getStats().injectedRequests;
      let wroteBadInner = false;
      await new Promise<void>((resolve) => {
        const s = net.connect({ host: "127.0.0.1", port }, () => {
          s.write(`CONNECT api.github.com:443 HTTP/1.1\r\nProxy-Authorization: ${goodAuth}\r\n\r\n`);
        });
        s.on("error", () => resolve());
        s.once("data", () => {
          const ts = tls.connect({
            socket: s,
            servername: "api.github.com",
            ca: broker.sessionCaCertPem,
            rejectUnauthorized: true,
          });
          ts.on("secureConnect", () => {
            wroteBadInner = true;
            ts.write(badInnerReq);
          });
          ts.on("close", () => resolve());
          ts.on("error", () => {
            ts.destroy();
            resolve();
          });
        });
      });
      expect(wroteBadInner).toBe(true);
      expect(broker.getStats().injectedRequests).toBe(preInjectCount);
    }
  });

  it("injects Bearer (api.github.com) & Basic x-access-token (github.com + git-upload-pack) and isolates Tenant B (S3-5, S3-7)", async () => {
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

    const runInjectedCall = (
      brokerPort: number,
      caPem: string,
      authHeader: string,
      host: string,
      httpReq: string,
    ): Promise<string> =>
      new Promise((resolve, reject) => {
        const sock = net.connect({ host: "127.0.0.1", port: brokerPort }, () => {
          sock.write(`CONNECT ${host}:443 HTTP/1.1\r\nProxy-Authorization: ${authHeader}\r\n\r\n`);
        });
        sock.once("data", (d) => {
          if (!d.toString("latin1").includes("200 Connection Established")) {
            reject(new Error(`Unexpected CONNECT response: ${d.toString("latin1")}`));
            return;
          }
          const tlsSock = tls.connect({
            socket: sock,
            servername: host,
            ca: caPem,
            rejectUnauthorized: true,
          });
          const chunks: Buffer[] = [];
          tlsSock.on("secureConnect", () => tlsSock.write(httpReq));
          tlsSock.on("data", (c: Buffer) => chunks.push(c));
          tlsSock.on("end", () => resolve(Buffer.concat(chunks).toString("utf8")));
          tlsSock.on("error", (err) => {
            tlsSock.destroy();
            reject(err);
          });
        });
        sock.on("error", reject);
      });

    const authA = `Basic ${Buffer.from("tenantA:secretA").toString("base64")}`;
    const apiResp = await runInjectedCall(
      brokerA.port as number,
      brokerA.sessionCaCertPem,
      authA,
      "api.github.com",
      "GET /repos/spike/alpha HTTP/1.1\r\nHost: api.github.com\r\nAuthorization: Bearer foreign\r\nConnection: close\r\n\r\n",
    );
    expect(apiResp).toContain('"authenticated":true');
    expect(stubA.getRequests()[0]?.authorization).toBe(`Bearer ${GH_DECOY_A}`);

    // github.com injects Basic x-access-token:<real> and serves git-upload-pack.
    const gitResp = await runInjectedCall(
      brokerA.port as number,
      brokerA.sessionCaCertPem,
      authA,
      "github.com",
      "POST /spike/alpha.git/git-upload-pack HTTP/1.1\r\nHost: github.com\r\nContent-Length: 4\r\nConnection: close\r\n\r\n0000",
    );
    expect(gitResp).toContain("application/x-git-upload-pack-result");
    expect(gitResp).toContain("PACK");
    const expectedBasicA = `Basic ${Buffer.from(`x-access-token:${GH_DECOY_A}`, "utf8").toString("base64")}`;
    expect(stubA.getRequests()[1]?.authorization).toBe(expectedBasicA);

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
      sock.on("error", () => resolve(false));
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
        tlsSock.on("error", () => {
          tlsSock.destroy();
          resolve(false);
        });
      });
    });
    expect(crossCaOk).toBe(false);
  });

  it("OCI guard rejects forbidden mounts/devices/caps/RAM-fs and runsc-pin fails closed BEFORE exec on SHA mismatch", () => {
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

    // RAM-backed tmpfs & ramfs workspaces rejected fail-closed.
    for (const magic of [TMPFS_MAGIC, RAMFS_MAGIC]) {
      expect(() =>
        buildS3OciConfig({
          args: ["/usr/bin/node", "-v"],
          workspaceHostDir: path.posix.join("/", "tmp", "bad"),
          brokerSocketHostDir: "/data/fake-sock",
          statfsTypeReader: () => magic,
        }),
      ).toThrow(/RAM-backed/);
    }

    // Security rejections in validateS3OciConfig.
    expect(() =>
      validateS3OciConfig({ ...cfg, linux: { ...cfg.linux, devices: [{ type: "c", path: "/dev/kvm" }] } }),
    ).toThrow(/devices/);
    expect(() =>
      validateS3OciConfig({ ...cfg, process: { ...cfg.process, noNewPrivileges: false } }),
    ).toThrow(/noNewPrivileges/);
    expect(() => validateS3OciConfig({ ...cfg, root: { ...cfg.root, readonly: false } })).toThrow(/readonly/);
    expect(() =>
      validateS3OciConfig({
        ...cfg,
        process: { ...cfg.process, capabilities: { ...cfg.process.capabilities, effective: ["CAP_NET_ADMIN"] } },
      }),
    ).toThrow(/capabilities/);
    expect(() =>
      validateS3OciConfig({ ...cfg, linux: { ...cfg.linux, namespaces: [{ type: "pid" }] } }),
    ).toThrow(/network namespace/);
    for (const badSrc of [
      "/dev/kvm",
      "/run/docker.sock",
      "/var/run/docker.sock",
      "/home/alice/.local",
      "/home/alice/.local/",
      "/home/alice/.claude",
      "/home/alice/.claude/.credentials.json",
      "/home/alice/.ssh/id_ed25519",
      "/home/alice/.aws/credentials",
      "/root/.ssh",
    ]) {
      expect(() =>
        validateS3OciConfig({
          ...cfg,
          mounts: [...cfg.mounts, { destination: "/bad", type: "bind", source: badSrc, options: ["rbind", "ro", "nodev"] }],
        }),
      ).toThrow(/forbidden host bind/);
    }
    // Narrow versioned Node runtime prefix under ~/.local/share/mise/ remains permitted.
    expect(() =>
      validateS3OciConfig({
        ...cfg,
        mounts: [
          ...cfg.mounts,
          {
            destination: "/home/alice/.local/share/mise/installs/node/26.15.1",
            type: "bind",
            source: "/home/alice/.local/share/mise/installs/node/26.15.1",
            options: ["rbind", "ro", "nodev", "nosuid"],
          },
        ],
      }),
    ).not.toThrow();

    // materializeS3OciBundle writes config.json into a temp dir.
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "s3-bundle-"));
    try {
      const cfgPath = materializeS3OciBundle(tmpDir, cfg);
      expect(fs.existsSync(cfgPath)).toBe(true);
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }

    const runscArgs = buildS3RunscArgs({
      rootDir: "/data/root",
      bundleDir: "/data/bundle",
      containerId: "s3-test-1",
    });
    expect(runscArgs).toContain("--network=none");
    expect(runscArgs).toContain("--host-uds=open");
    expect(runscArgs).not.toContain("--host-uds=all");
    expect(runscArgs).not.toContain("--host-uds=create");

    // runsc-pin validation & pre-exec SHA fail-closed guarantee.
    expect(normalizeRunscArch("x64")).toBe("x86_64");
    expect(normalizeRunscArch("arm64")).toBe("aarch64");
    expect(() => normalizeRunscArch("riscv64")).toThrow(/Unsupported/);
    expect(assertRunscVersionOutput(`runsc version ${S3_RUNSC_PIN.releaseTag}\nspec: 1.2.1\n`)).toBe(
      S3_RUNSC_PIN.releaseTag,
    );
    expect(() => assertRunscVersionOutput(`runsc version ${S3_RUNSC_PIN.releaseTag}-dirty\n`)).toThrow();
    expect(() => assertSha256Match("0".repeat(64), "1".repeat(64), "test")).toThrow(/SHA-256/);
    expect(() => assertSha256Match("not-hex", "not-hex", "test")).toThrow(/SHA-256/);

    const pinTmp = fs.mkdtempSync(path.join(os.tmpdir(), "s3-pin-"));
    try {
      const marker = path.join(pinTmp, "executed.marker");
      const fakeBin = path.join(pinTmp, "fake-runsc");
      fs.writeFileSync(fakeBin, `#!/bin/sh\ntouch "${marker}"\necho "runsc version ${S3_RUNSC_PIN.releaseTag}"\n`, { mode: 0o755 });
      expect(() => verifyInstalledRunscBinary({ binaryPath: fakeBin, arch: "x86_64" })).toThrow(/SHA-256/);
      expect(fs.existsSync(marker)).toBe(false);
    } finally {
      fs.rmSync(pinTmp, { recursive: true, force: true });
    }
  });

  it("evaluateS3Measurements passes 8/8 on green inputs and flips NO-GO on every single-gate, boundary, and NaN/negative breach", () => {
    const green = makeGreenS3Measurements();
    const pass = evaluateS3Measurements(green);
    expect(pass.verdict).toBe("GO");
    expect(pass.passedCount).toBe(8);

    const mutations: Array<{ readonly gate: string; readonly mutate: (g: S3GateMeasurements) => S3GateMeasurements }> = [
      { gate: "S3-1", mutate: (g) => ({ ...g, s3_1_modelBrokerSwap: { ...g.s3_1_modelBrokerSwap, nonPostMethod404: false } }) },
      { gate: "S3-2", mutate: (g) => ({ ...g, s3_2_streamingAndRetry: { ...g.s3_2_streamingAndRetry, turnsCompleted: 4 } }) },
      { gate: "S3-2", mutate: (g) => ({ ...g, s3_2_streamingAndRetry: { ...g.s3_2_streamingAndRetry, minDeltasPerTurnObserved: 49 } }) },
      { gate: "S3-2", mutate: (g) => ({ ...g, s3_2_streamingAndRetry: { ...g.s3_2_streamingAndRetry, totalDeltasReceived: 249 } }) },
      { gate: "S3-2", mutate: (g) => ({ ...g, s3_2_streamingAndRetry: { ...g.s3_2_streamingAndRetry, incrementalBrokerP95Ms: 15.01 } }) },
      { gate: "S3-2", mutate: (g) => ({ ...g, s3_2_streamingAndRetry: { ...g.s3_2_streamingAndRetry, brokeredRunscP95Ms: 50.01 } }) },
      { gate: "S3-2", mutate: (g) => ({ ...g, s3_2_streamingAndRetry: { ...g.s3_2_streamingAndRetry, brokeredRunscP50Ms: 5.01 } }) },
      { gate: "S3-2", mutate: (g) => ({ ...g, s3_2_streamingAndRetry: { ...g.s3_2_streamingAndRetry, directRunscP95Ms: Number.NaN } }) },
      { gate: "S3-2", mutate: (g) => ({ ...g, s3_2_streamingAndRetry: { ...g.s3_2_streamingAndRetry, incrementalBrokerP95Ms: -1 } }) },
      { gate: "S3-3", mutate: (g) => ({ ...g, s3_3_usageAndCostParity: { ...g.s3_3_usageAndCostParity, unpricedNanRefusedWormLedger: false } }) },
      { gate: "S3-4", mutate: (g) => ({ ...g, s3_4_offlineJwtRefresh: { ...g.s3_4_offlineJwtRefresh, ttlSec: 599 } }) },
      { gate: "S3-4", mutate: (g) => ({ ...g, s3_4_offlineJwtRefresh: { ...g.s3_4_offlineJwtRefresh, refreshElapsedSec: 151 } }) },
      { gate: "S3-4", mutate: (g) => ({ ...g, s3_4_offlineJwtRefresh: { ...g.s3_4_offlineJwtRefresh, deniedJtiLatencyMs: 100.01 } }) },
      { gate: "S3-4", mutate: (g) => ({ ...g, s3_4_offlineJwtRefresh: { ...g.s3_4_offlineJwtRefresh, deniedJtiLatencyMs: -Infinity } }) },
      { gate: "S3-5", mutate: (g) => ({ ...g, s3_5_gvisorEgressCarrier: { ...g.s3_5_gvisorEgressCarrier, gitCloneInjectedThroughUds: false } }) },
      { gate: "S3-6", mutate: (g) => ({ ...g, s3_6_criterion1ZeroSecrets: { ...g.s3_6_criterion1ZeroSecrets, sandboxSecretHits: 1 } }) },
      { gate: "S3-6", mutate: (g) => ({ ...g, s3_6_criterion1ZeroSecrets: { ...g.s3_6_criterion1ZeroSecrets, inSandboxPositiveControlFound: false } }) },
      { gate: "S3-7", mutate: (g) => ({ ...g, s3_7_criterion5TwoTenantIsolation: { ...g.s3_7_criterion5TwoTenantIsolation, crossTenantCaRejected: false } }) },
      { gate: "S3-8", mutate: (g) => ({ ...g, s3_8_criterion6EgressAndLogs: { ...g.s3_8_criterion6EgressAndLogs, proxyNonAllowlistedHostRefused403: false } }) },
      { gate: "S3-8", mutate: (g) => ({ ...g, s3_8_criterion6EgressAndLogs: { ...g.s3_8_criterion6EgressAndLogs, logScannerPositiveControlFound: false } }) },
    ];

    for (const m of mutations) {
      const res = evaluateS3Measurements(m.mutate(green));
      expect(res.verdict, `expected NO-GO on ${m.gate} breach`).toBe("NO-GO");
      expect(res.gates.find((g) => g.gate === m.gate)?.passed).toBe(false);
    }
  });
});
