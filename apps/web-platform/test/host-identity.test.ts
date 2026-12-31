import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  resolveHostId,
  assertHostIdNotUserId,
  describeHostIdentity,
  hostIdentityBootReport,
  HOST_KEY_RE,
  isProdHostRun,
  readKernelBootId,
  parseNumericServerId,
} from "@/server/host-identity";
import verifyCases from "./fixtures/host-key-verify-cases.json";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

beforeEach(() => {
  vi.stubEnv("SOLEUR_HOST_ID", "");
  vi.stubEnv("SOLEUR_HOST_KEY", "");
  vi.stubEnv("SOLEUR_HOST_PRIVATE_IP", "");
  vi.stubEnv("SOLEUR_HOST_ROSTER", "");
  vi.stubEnv("NODE_ENV", "test");
});
afterEach(() => {
  vi.unstubAllEnvs();
});

describe("resolveHostId (host-stable infra id, #5274 Phase 2)", () => {
  it("returns the injected SOLEUR_HOST_ID (the Hetzner server id)", () => {
    vi.stubEnv("SOLEUR_HOST_ID", "  12345678  "); // trims whitespace
    expect(resolveHostId()).toBe("12345678");
  });

  it("FAILS LOUD in production when neither a verified key nor SOLEUR_HOST_ID is set (no per-container fallback)", () => {
    vi.stubEnv("NODE_ENV", "production");
    expect(() => resolveHostId()).toThrow(/Neither a verified SOLEUR_HOST_KEY nor SOLEUR_HOST_ID is usable in production/);
  });

  it("returns a stable non-prod sentinel when unset (dev/test), never a per-container value", () => {
    vi.stubEnv("NODE_ENV", "development");
    const id = resolveHostId();
    expect(id).toBe("dev-local");
    // Stable across calls (a per-container hostname would differ each time).
    expect(resolveHostId()).toBe(id);
  });
});

describe("assertHostIdNotUserId (the load-bearing DSAR boundary)", () => {
  const HETZNER_ID = "12345678";
  const USER_ID = "11111111-1111-4111-8111-111111111111";

  it("passes for a Hetzner integer host id vs a distinct user id", () => {
    expect(() => assertHostIdNotUserId(HETZNER_ID, USER_ID)).not.toThrow();
  });

  it("throws when host_id equals a user id", () => {
    expect(() => assertHostIdNotUserId(USER_ID, USER_ID)).toThrow(
      /host_id equals a user id/,
    );
  });

  it("throws when host_id is UUID-shaped (wrongly sourced from auth.uid())", () => {
    const otherUuid = "22222222-2222-4222-8222-222222222222";
    expect(() => assertHostIdNotUserId(otherUuid, USER_ID)).toThrow(
      /host_id is UUID-shaped/,
    );
  });

  it("passes for a 32-hex machine-id host id", () => {
    expect(() =>
      assertHostIdNotUserId("0123456789abcdef0123456789abcdef", USER_ID),
    ).not.toThrow();
  });
});

// #12910: the lease host_id is the var.web_hosts key (web-1/web-2), verified
// against this container's own private IP through the roster (CTO ruling T1).
describe("describeHostIdentity (#12910, verified var.web_hosts key)", () => {
  const ROSTER = JSON.stringify({ "web-1": "10.0.1.10", "web-2": "10.0.1.11" });
  const INSTANCE = "hetzner-176328334";
  function env(over: Record<string, string | undefined>): NodeJS.ProcessEnv {
    return {
      NODE_ENV: "production",
      SOLEUR_HOST_ID: INSTANCE,
      SOLEUR_HOST_ROSTER: ROSTER,
      ...over,
    } as NodeJS.ProcessEnv;
  }

  it("a valid, roster-verified key wins over the instance id", () => {
    expect(
      describeHostIdentity(env({ SOLEUR_HOST_KEY: "web-2", SOLEUR_HOST_PRIVATE_IP: "10.0.1.11" })),
    ).toEqual({ id: "web-2", source: "web-host-key" });
  });

  it("trims the key before verifying it", () => {
    expect(
      describeHostIdentity(env({ SOLEUR_HOST_KEY: "  web-2 ", SOLEUR_HOST_PRIVATE_IP: "10.0.1.11" })),
    ).toEqual({ id: "web-2", source: "web-host-key" });
  });

  it("a missing key falls back to the instance id (key-absent)", () => {
    expect(describeHostIdentity(env({ SOLEUR_HOST_PRIVATE_IP: "10.0.1.11" }))).toEqual({
      id: INSTANCE,
      source: "key-absent",
    });
  });

  it.each(["Web_1", "w".repeat(33), "22222222-2222-4222-8222-222222222222", "1web"])(
    "a malformed key %s falls back (key-malformed)",
    (k) => {
      expect(
        describeHostIdentity(env({ SOLEUR_HOST_KEY: k, SOLEUR_HOST_PRIVATE_IP: "10.0.1.11" })),
      ).toEqual({ id: INSTANCE, source: "key-malformed" });
    },
  );

  it("T1 collision: web-1 claimed on 10.0.1.11 does not verify (key-unverified)", () => {
    expect(
      describeHostIdentity(env({ SOLEUR_HOST_KEY: "web-1", SOLEUR_HOST_PRIVATE_IP: "10.0.1.11" })),
    ).toEqual({ id: INSTANCE, source: "key-unverified" });
  });

  it("a key absent from the roster does not verify (key-unverified)", () => {
    expect(
      describeHostIdentity(env({ SOLEUR_HOST_KEY: "web-3", SOLEUR_HOST_PRIVATE_IP: "10.0.1.12" })),
    ).toEqual({ id: INSTANCE, source: "key-unverified" });
  });

  it.each(["", "0.0.0.0", "   "])(
    "T10 canary: private IP %j cannot verify a key, so the instance id is used",
    (ip) => {
      expect(
        describeHostIdentity(env({ SOLEUR_HOST_KEY: "web-2", SOLEUR_HOST_PRIVATE_IP: ip })),
      ).toEqual({ id: INSTANCE, source: "key-unverified" });
    },
  );

  it("an unset roster cannot verify a key", () => {
    expect(
      describeHostIdentity(
        env({ SOLEUR_HOST_KEY: "web-2", SOLEUR_HOST_PRIVATE_IP: "10.0.1.11", SOLEUR_HOST_ROSTER: "" }),
      ),
    ).toEqual({ id: INSTANCE, source: "key-unverified" });
  });

  it("production with nothing set still throws the existing error", () => {
    expect(() =>
      describeHostIdentity({ NODE_ENV: "production" } as NodeJS.ProcessEnv),
    ).toThrow(/Neither a verified SOLEUR_HOST_KEY nor SOLEUR_HOST_ID is usable in production/);
  });

  it("an unverified key with no instance id in production throws, never returns the key", () => {
    expect(() =>
      describeHostIdentity(
        env({ SOLEUR_HOST_ID: "", SOLEUR_HOST_KEY: "web-2", SOLEUR_HOST_PRIVATE_IP: "10.0.1.12" }),
      ),
    ).toThrow(/Neither a verified SOLEUR_HOST_KEY nor SOLEUR_HOST_ID is usable in production/);
  });

  it("dev with nothing set gives the dev-local sentinel", () => {
    expect(describeHostIdentity({ NODE_ENV: "development" } as NodeJS.ProcessEnv)).toEqual({
      id: "dev-local",
      source: "dev-sentinel",
    });
  });

  it("resolveHostId() returns describeHostIdentity().id from process.env", () => {
    vi.stubEnv("NODE_ENV", "production");
    vi.stubEnv("SOLEUR_HOST_ID", INSTANCE);
    vi.stubEnv("SOLEUR_HOST_ROSTER", ROSTER);
    vi.stubEnv("SOLEUR_HOST_KEY", "web-2");
    vi.stubEnv("SOLEUR_HOST_PRIVATE_IP", "10.0.1.11");
    expect(resolveHostId()).toBe("web-2");
    expect(resolveHostId()).toBe(describeHostIdentity().id);
    vi.stubEnv("SOLEUR_HOST_PRIVATE_IP", "10.0.1.12");
    expect(resolveHostId()).toBe(INSTANCE);
  });

  it("a verified key needs no instance id, even in production", () => {
    expect(
      describeHostIdentity(
        env({ SOLEUR_HOST_ID: "", SOLEUR_HOST_KEY: "web-2", SOLEUR_HOST_PRIVATE_IP: "10.0.1.11" }),
      ),
    ).toEqual({ id: "web-2", source: "web-host-key" });
  });

  it("HOST_KEY_RE alone matches an instance-id key; only the roster check rejects it", () => {
    expect(HOST_KEY_RE.test("hetzner-176328334")).toBe(true);
    expect(HOST_KEY_RE.source).toBe("^[a-z][a-z0-9-]{0,30}$");
  });
});

describe("hostIdentityBootReport (#12910 + Vehicle #3 boot_id/server_id join)", () => {
  const ROSTER = JSON.stringify({ "web-2": "10.0.1.11" });
  const BOOT_UUID = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
  const PROD = {
    NODE_ENV: "production",
    SOLEUR_HOST_ID: "hetzner-176328334",
    SOLEUR_HOST_ROSTER: ROSTER,
    SOLEUR_PROXY_BIND: "0.0.0.0",
  };
  const report = (over: Record<string, string | undefined>, bootId: string | null = BOOT_UUID) =>
    hostIdentityBootReport({ ...PROD, ...over } as NodeJS.ProcessEnv, { bootId });

  it("a verified prod host logs web-host-key with boot_id + numeric server_id and does not report", () => {
    expect(report({ SOLEUR_HOST_KEY: "web-2", SOLEUR_HOST_PRIVATE_IP: "10.0.1.11" })).toEqual({
      source: "web-host-key",
      line: `host_identity source=web-host-key boot_id=${BOOT_UUID} server_id=176328334`,
      reportFallback: false,
      bootId: BOOT_UUID,
      numericServerId: "176328334",
    });
  });

  it("a prod host with an EMPTY private IP (late NIC) still reports", () => {
    expect(report({ SOLEUR_HOST_KEY: "web-2", SOLEUR_HOST_PRIVATE_IP: "" })).toEqual({
      source: "key-unverified",
      line: `host_identity source=key-unverified boot_id=${BOOT_UUID} server_id=176328334`,
      reportFallback: true,
      bootId: BOOT_UUID,
      numericServerId: "176328334",
    });
  });

  it("the canary (empty SOLEUR_PROXY_BIND, empty key and IP) never reports", () => {
    expect(
      report({ SOLEUR_PROXY_BIND: "", SOLEUR_HOST_KEY: "", SOLEUR_HOST_PRIVATE_IP: "" }).reportFallback,
    ).toBe(false);
  });

  it("the first-boot container (no proxy bind, no ids) logs unresolved with unknown boot_id/server_id and does not report", () => {
    expect(
      report(
        { SOLEUR_PROXY_BIND: undefined, SOLEUR_HOST_ID: undefined, SOLEUR_HOST_PRIVATE_IP: "10.0.1.11" },
        null,
      ),
    ).toEqual({
      source: "unresolved",
      line: "host_identity source=unresolved key=key-absent boot_id=unknown server_id=unknown",
      reportFallback: false,
      bootId: null,
      numericServerId: null,
    });
  });

  it("a PROD container (proxy bind 0.0.0.0) with no verified key and no SOLEUR_HOST_ID reports unresolved", () => {
    expect(
      report({ SOLEUR_HOST_ID: undefined, SOLEUR_HOST_KEY: undefined, SOLEUR_HOST_PRIVATE_IP: "10.0.1.11" }),
    ).toMatchObject({ source: "unresolved", reportFallback: true, numericServerId: null });
  });

  it("outside production nothing reports", () => {
    expect(report({ NODE_ENV: "development", SOLEUR_HOST_KEY: "" }).reportFallback).toBe(false);
  });

  it("0-arg hostIdentityBootReport() works cleanly and emits closed-grammar tokens", () => {
    const r = hostIdentityBootReport();
    expect(r.line).toMatch(
      /^host_identity source=[a-z-]+(?: key=[a-z-]+)? boot_id=(?:[0-9a-f-]{36}|unknown) server_id=(?:[0-9]+|unknown)$/,
    );
  });

  it("hostIdentityBootReport validates and lowercases explicit opts.bootId (rejecting whitespace/injection)", () => {
    const valid = hostIdentityBootReport(
      { NODE_ENV: "development" } as unknown as NodeJS.ProcessEnv,
      { bootId: "  AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE  " },
    );
    expect(valid.bootId).toBe("aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee");
    expect(valid.line).toContain("boot_id=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee");

    const invalid = hostIdentityBootReport(
      { NODE_ENV: "development" } as unknown as NodeJS.ProcessEnv,
      { bootId: "bad value server_id=999" },
    );
    expect(invalid.bootId).toBeNull();
    expect(invalid.line).toContain("boot_id=unknown server_id=unknown");
  });
});

describe("readKernelBootId & parseNumericServerId (Vehicle #3, Ref #14081)", () => {
  it("readKernelBootId reads and lowercases a valid UUID file and returns null on missing or malformed content", () => {
    const dir = mkdtempSync(join(tmpdir(), "boot-id-test-"));
    try {
      const validFile = join(dir, "valid");
      writeFileSync(validFile, "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE\n");
      expect(readKernelBootId(validFile)).toBe("aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee");

      const invalidFile = join(dir, "invalid");
      writeFileSync(invalidFile, "not-a-uuid\n");
      expect(readKernelBootId(invalidFile)).toBeNull();

      expect(readKernelBootId(join(dir, "does-not-exist"))).toBeNull();
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it("parseNumericServerId parses hetzner-<digits> and bare <digits>, rejecting machine-<hex>, keys, and garbage", () => {
    expect(parseNumericServerId("hetzner-123931471")).toBe("123931471");
    expect(parseNumericServerId("  hetzner-181190882  ")).toBe("181190882");
    expect(parseNumericServerId("123931471")).toBe("123931471");
    expect(parseNumericServerId("machine-0123456789ab")).toBeNull();
    expect(parseNumericServerId("web-3")).toBeNull();
    expect(parseNumericServerId("")).toBeNull();
    expect(parseNumericServerId(undefined)).toBeNull();
  });
});

// R3-6: "is this the prod web run" is ONE predicate, independent of the identity verdict; the boot report composes it
// with the source, and the workspace-tree erasure reconciler uses it alone.
describe("isProdHostRun (R3-6)", () => {
  const PROD = { NODE_ENV: "production", SOLEUR_PROXY_BIND: "0.0.0.0" };
  const run = (over: Record<string, string | undefined>) => isProdHostRun({ ...PROD, ...over } as NodeJS.ProcessEnv);

  it("true for the prod docker run whatever the identity says (verified key, unverified key, no key)", () => {
    expect(run({ SOLEUR_HOST_KEY: "web-2", SOLEUR_HOST_ROSTER: JSON.stringify({ "web-2": "10.0.1.11" }), SOLEUR_HOST_PRIVATE_IP: "10.0.1.11" })).toBe(true);
    expect(run({ SOLEUR_HOST_KEY: "hetzner-3", SOLEUR_HOST_ROSTER: JSON.stringify({ "hetzner-3": "10.0.1.3" }), SOLEUR_HOST_PRIVATE_IP: "10.0.1.3" })).toBe(true);
    expect(run({ SOLEUR_HOST_KEY: "", SOLEUR_HOST_PRIVATE_IP: "" })).toBe(true);
    expect(run({ SOLEUR_PROXY_BIND: " 0.0.0.0 " })).toBe(true);
  });

  it("false on the canary (empty bind), the first-boot run (no bind) and outside production", () => {
    expect(run({ SOLEUR_PROXY_BIND: "" })).toBe(false);
    expect(run({ SOLEUR_PROXY_BIND: undefined })).toBe(false);
    expect(run({ SOLEUR_PROXY_BIND: "127.0.0.1" })).toBe(false);
    expect(run({ NODE_ENV: "development" })).toBe(false);
  });

  it("reportFallback is exactly isProdHostRun AND a non web-host-key source", () => {
    const roster = JSON.stringify({ "web-2": "10.0.1.11" });
    for (const env of [
      { ...PROD, SOLEUR_HOST_KEY: "web-2", SOLEUR_HOST_ROSTER: roster, SOLEUR_HOST_PRIVATE_IP: "10.0.1.11" },
      { ...PROD, SOLEUR_HOST_KEY: "web-2", SOLEUR_HOST_ROSTER: roster, SOLEUR_HOST_PRIVATE_IP: "", SOLEUR_HOST_ID: "hetzner-1" },
      { ...PROD, SOLEUR_PROXY_BIND: "", SOLEUR_HOST_ID: "hetzner-1" },
    ] as unknown as NodeJS.ProcessEnv[]) {
      const r = hostIdentityBootReport(env);
      expect(r.reportFallback).toBe(isProdHostRun(env) && r.source !== "web-host-key");
    }
  });
});

// CTO ruling Q4: hostIdentityBootReport's prod discriminator (SOLEUR_PROXY_BIND === "0.0.0.0") is
// only sound while it is the literal the ci-deploy PROD docker-run tuple sets. Read both as text.
describe("prod discriminator parity", () => {
  const read = (rel: string) => readFileSync(join(__dirname, "..", rel), "utf8");
  it("host-identity.ts's SOLEUR_PROXY_BIND literal equals docker-run-tuple.py RELAY_PROD_ENV's", () => {
    const ts = read("server/host-identity.ts").match(
      /env\.SOLEUR_PROXY_BIND\?\.trim\(\) === "([^"]*)"/g,
    );
    expect(ts).toHaveLength(1); // exactly one discriminator, so the extraction below is the one in use
    const tsLiteral = /=== "([^"]*)"/.exec(ts![0])![1];
    const py = /^RELAY_PROD_ENV = \{[^\n]*?"SOLEUR_PROXY_BIND": \{"([^"]*)"\}/m.exec(
      read("infra/lib/docker-run-tuple.py"),
    );
    expect(py).not.toBeNull();
    const pyLiteral = py![1];
    expect(tsLiteral).not.toBe("");
    expect(tsLiteral).toBe(pyLiteral);
  });
});

// CTO ruling T3a: the same table drives ci-deploy.sh host_key_running_verified (ci-deploy-relay-hostkey.test.sh HKV rows).
describe("shared host-key verification table (app side of the T3a parity pin)", () => {
  it("carries cases on both sides of the verdict", () => {
    expect(verifyCases.cases.filter((c) => c.verified).length).toBeGreaterThan(0);
    expect(verifyCases.cases.filter((c) => !c.verified).length).toBeGreaterThan(0);
  });
  it.each(verifyCases.cases)("$name", ({ env, verified }) => {
    const r = describeHostIdentity({
      NODE_ENV: "production",
      SOLEUR_HOST_ID: "hetzner-1",
      ...env,
    } as NodeJS.ProcessEnv);
    expect(r.source === "web-host-key" ? r.id : "").toBe(verified);
  });
});
