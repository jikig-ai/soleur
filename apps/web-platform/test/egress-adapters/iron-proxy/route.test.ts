// #11637 PR-3b1 (F88, F90, F105; conformance rows 6, 12c and 38): the CONNECT host goes to the injector when the core's one host
// normalizer reads it as an inject host in ANY spelling (canonical or not), so a non-canonical spelling reaches the core and
// is denied `host-spelling`; it is never routed to the forwarder, which carries no credential check.
// CTO R3 (review of #13848): the router routes on the CONNECT target alone. A tunnel to a non-inject target whose Host and SNI
// name an inject host goes to the forwarder, so the core never sees it (conformance row 12g, tagged `connectRoutesBySni`,
// which iron-proxy does not declare); that tunnel carries no credential, only the agent's own stand-in.
import { describe, expect, it } from "vitest";

import { normalizeHost } from "@/server/credential-broker/egress-policy";
import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";
import { route } from "@/server/egress-adapters/iron-proxy/route";

import { harness as ironProxyHarness } from "../../credential-broker/conformance/harness-iron-proxy";
import { STAND_IN } from "../../credential-broker/conformance/world";

describe("route", () => {
  it("sends every inject host, bare or with :443, to the injector", () => {
    for (const h of GITHUB_INJECT_HOSTS) {
      expect(route(h)).toBe("injector");
      expect(route(`${h}:443`)).toBe("injector");
      expect(route(`${h}.`)).toBe("injector");
      expect(route(h.toUpperCase())).toBe("injector");
    }
  });

  it("sends a non-canonical inject spelling to the injector, where the core denies it (row 38)", () => {
    for (const h of [
      "api.github.com:8443",
      "api.github.com:0443",
      "api.github.com.:443",
      "api..github.com",
      "user@api.github.com",
      "ａｐｉ.github.com",
      "api%2egithub.com",
      "[api.github.com]:443",
    ]) {
      expect(normalizeHost(h).kind).toBe("host-spelling");
      expect(route(h)).toBe("injector");
    }
  });

  it("sends any other named host to the forwarder (row 6)", () => {
    for (const h of ["example.com", "example.com:443", "github.com.evil.example", "evilgithub.com", "api.github.co"]) {
      expect(route(h)).toBe("forwarder");
    }
  });

  it("sends a missing or empty CONNECT host to the injector, never the forwarder (fail closed, row 12c, F105)", () => {
    for (const h of ["", null, undefined]) {
      expect(normalizeHost(h).kind).toBe("other"); // the normalizer alone would have said forwarder
      expect(route(h)).toBe("injector");
    }
  });

  it("routes on the CONNECT target alone: example.com:443 goes to the forwarder whatever Host and SNI say, and no credential is attached (CTO R3, row 12g)", async () => {
    expect(route("example.com:443")).toBe("forwarder");
    // The same tunnel through the iron-proxy harness: Host and SNI name api.github.com, the CONNECT target does not.
    const observed = await ironProxyHarness.run({
      steps: [
        {
          do: "send",
          req: {
            method: "GET",
            host: "api.github.com",
            connectTarget: "example.com:443",
            sni: "api.github.com",
            requestTarget: "/repos/acme/widgets/issues",
            headers: [
              ["Host", "api.github.com"],
              ["Authorization", `Bearer ${STAND_IN}`],
            ],
            body: new Uint8Array(0),
            complete: true,
          },
        },
      ],
    });
    expect(observed).toHaveLength(1);
    const [o] = observed;
    // Forwarded as sent: the hook never ran (no flag read, no audit, no body read), and the secrets stage never saw it.
    // testdesign F7: the credential lines below check the HARNESS MODEL (harness-iron-proxy.ts applies `fakeSecrets` only on a
    // CONTINUE, so a forwarded tunnel carries none by construction). Whether real iron-proxy's secrets stage can touch a
    // forwarded tunnel keyed on Host is not measured here: that is PR-3b2's real-iron-proxy measurement (#13857).
    expect(o.outcome).toBe("passthrough");
    expect(o.upstreamCalled).toBe(true);
    expect(o.credentialAttached).toBe(false);
    expect(o.credentialLocations).toEqual([]);
    expect(o.bodyRead).toBe(0);
    expect(o.audits).toEqual([]);
    expect(o.rpc).toEqual({ flag: 0, web: 0, list: 0, consume: 0, create: 0 });
  });

  it("for a named host, injector iff normalizeHost's kind is not `other`", () => {
    const samples = ["github.com", "GitHub.com:443", "codeload.github.com.", "uploads.github.com:80", "example.org", "localhost:443", "api.github.com​"];
    for (const h of samples) {
      expect(route(h) === "injector").toBe(normalizeHost(h).kind !== "other");
    }
  });
});
