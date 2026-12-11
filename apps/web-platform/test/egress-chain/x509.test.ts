/**
 * #11637 PR-3b2 Phase 5: the egress chain's in-process certificate minting (server/egress-chain/x509.ts). Every row checks a
 * minted certificate with node's own X.509 parser and a real TLS handshake, never against the encoder's own output.
 */
import { createPrivateKey, X509Certificate } from "node:crypto";
import { once } from "node:events";
import { connect, createServer, type TLSSocket } from "node:tls";
import { describe, expect, it } from "vitest";

import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";
import { mintLeaf, mintNameConstrainedCa, mintRoot } from "@/server/egress-chain/x509";

/** Handshake a TLS client that trusts `ca` against a server presenting `leaf` for `servername`; resolves the client's error code or "ok". */
async function handshake(ca: string, leaf: { certPem: string; keyPem: string }, servername: string): Promise<string> {
  const server = createServer({ cert: leaf.certPem, key: leaf.keyPem }, (s) => s.end());
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const port = (server.address() as { port: number }).port;
  try {
    return await new Promise<string>((resolve) => {
      const c: TLSSocket = connect({ host: "127.0.0.1", port, servername, ca, rejectUnauthorized: true }, () => {
        c.destroy();
        resolve("ok");
      });
      c.on("error", (e: NodeJS.ErrnoException) => resolve(e.code ?? e.message));
    });
  } finally {
    server.close();
  }
}

describe("x509 minting", () => {
  it("the session CA is a CA, signs itself, and carries a critical name constraint over exactly the inject hosts", () => {
    const ca = mintNameConstrainedCa("soleur egress chain", GITHUB_INJECT_HOSTS);
    const x = new X509Certificate(ca.certPem);
    expect(x.ca).toBe(true);
    expect(x.verify(x.publicKey)).toBe(true);
    expect(x.subject).toBe("CN=soleur egress chain");
    expect(createPrivateKey(ca.keyPem).asymmetricKeyType).toBe("ec");
    expect(ca.keyPem).toMatch(/^-----BEGIN EC PRIVATE KEY-----\n/);
    // DER: the nameConstraints OID 2.5.29.30 (06 03 55 1d 1e) followed by the critical flag (01 01 ff).
    const der = x.raw;
    expect(der.includes(Buffer.from([0x06, 0x03, 0x55, 0x1d, 0x1e, 0x01, 0x01, 0xff]))).toBe(true);
    for (const h of GITHUB_INJECT_HOSTS) expect(der.includes(Buffer.concat([Buffer.from([0x82, h.length]), Buffer.from(h)]))).toBe(true);
    expect(der.includes(Buffer.from("example.com"))).toBe(false);
  });

  it("a leaf for an inject host is accepted through the session CA; a leaf for a name outside the constraint is refused by it", async () => {
    const ca = mintNameConstrainedCa("soleur egress chain", GITHUB_INJECT_HOSTS);
    expect(await handshake(ca.certPem, mintLeaf(ca, "api.github.com", ["api.github.com"], "serverAuth"), "api.github.com")).toBe("ok");
    expect(await handshake(ca.certPem, mintLeaf(ca, "github.com", ["github.com"], "serverAuth"), "github.com")).toBe("ok");
    const off = await handshake(ca.certPem, mintLeaf(ca, "example.com", ["example.com"], "serverAuth"), "example.com");
    expect(off).not.toBe("ok");
    // Control: the same name through an unconstrained root is accepted, so the refusal above is the name constraint.
    const root = mintRoot("unconstrained");
    expect(await handshake(root.certPem, mintLeaf(root, "example.com", ["example.com"], "serverAuth"), "example.com")).toBe("ok");
  });

  // A dNSName constraint covers the name and every name under it (RFC 5280 4.2.1.10): the session CA can also sign for a
  // subdomain of an inject host. That is why the CA key never leaves the injector, whose allowlist and secrets rules name the
  // four hosts exactly; this row writes the accepted semantics down (test-design P3-5).
  it("a subdomain of a constrained name (gist.github.com, evil.github.com) is accepted by the constraint; a look-alike suffix is not", async () => {
    const ca = mintNameConstrainedCa("soleur egress chain", GITHUB_INJECT_HOSTS);
    for (const name of ["gist.github.com", "evil.github.com"]) {
      expect(await handshake(ca.certPem, mintLeaf(ca, name, [name], "serverAuth"), name), name).toBe("ok");
    }
    for (const name of ["evilgithub.com", "github.com.example.com"]) {
      expect(await handshake(ca.certPem, mintLeaf(ca, name, [name], "serverAuth"), name), name).not.toBe("ok");
    }
  });

  it("an unconstrained root and its leaf verify (the hook mTLS pair), and the leaf names its issuer", async () => {
    const root = mintRoot("soleur egress hook server root");
    const leaf = mintLeaf(root, "egress-hook", ["localhost"], "serverAuth");
    const x = new X509Certificate(leaf.certPem);
    expect(x.ca).toBe(false);
    expect(x.checkIssued(new X509Certificate(root.certPem))).toBe(true);
    expect(x.verify(new X509Certificate(root.certPem).publicKey)).toBe(true);
    expect(x.subjectAltName).toBe("DNS:localhost");
    expect(await handshake(root.certPem, leaf, "localhost")).toBe("ok");
    // Two mints never share a key or a serial.
    const again = mintRoot("soleur egress hook server root");
    expect(again.keyPem).not.toBe(root.keyPem);
    expect(new X509Certificate(again.certPem).serialNumber).not.toBe(new X509Certificate(root.certPem).serialNumber);
  });

  it("refuses an empty constraint set or a name that is not a lower-case DNS name", () => {
    expect(() => mintNameConstrainedCa("x", [])).toThrow(/at least one/);
    expect(() => mintNameConstrainedCa("x", ["GitHub.com"])).toThrow(/DNS name/);
    expect(() => mintLeaf(mintRoot("r"), "x", ["a b"], "clientAuth")).toThrow(/DNS name/);
  });
});
