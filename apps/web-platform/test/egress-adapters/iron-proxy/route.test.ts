// #11637 PR-3b1 (F88, F90, F105; conformance rows 6, 12c and 38): the CONNECT host goes to the injector when the core's one host
// normalizer reads it as an inject host in ANY spelling (canonical or not), so a non-canonical spelling reaches the core and
// is denied `host-spelling`; it is never routed to the forwarder, which carries no credential check.
import { describe, expect, it } from "vitest";

import { normalizeHost } from "@/server/credential-broker/egress-policy";
import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";
import { route } from "@/server/egress-adapters/iron-proxy/route";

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

  it("for a named host, injector iff normalizeHost's kind is not `other`", () => {
    const samples = ["github.com", "GitHub.com:443", "codeload.github.com.", "uploads.github.com:80", "example.org", "localhost:443", "api.github.com​"];
    for (const h of samples) {
      expect(route(h) === "injector").toBe(normalizeHost(h).kind !== "other");
    }
  });
});
