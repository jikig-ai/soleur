/**
 * findInstallationByAccountLogin tests
 * (feat-one-shot-concierge-gh-403-token-diagnosis).
 *
 * Root cause (confirmed by scripts/spike/reproduce-gh-403.ts against prod):
 * a repo can be reachable by TWO installations — the repo-owner's ORG install
 * (full permissions incl. `issues: write`) and a cross-account PERSONAL install
 * (reduced permissions, `issues: read`). When the Concierge resolves the
 * personal install, `POST /issues` 403s ("Resource not accessible by
 * integration") even though a plain repo GET succeeds. The deterministic fix:
 * select the installation whose ACCOUNT LOGIN equals the repo owner — i.e. the
 * installation that actually owns the repo, which carries the full grant.
 *
 * This is selection, NOT a permission change (the org grant already exists).
 */
import { generateKeyPairSync } from "crypto";

const { privateKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048,
  publicKeyEncoding: { type: "pkcs1", format: "pem" },
  privateKeyEncoding: { type: "pkcs1", format: "pem" },
});

process.env.GITHUB_APP_ID = "12345";
process.env.GITHUB_APP_PRIVATE_KEY = privateKey;
const ORIGINAL_CUSTOMER_ID = process.env.CUSTOMER_GITHUB_APP_ID;
const ORIGINAL_CUSTOMER_KEY = process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY;

afterEach(() => {
  if (ORIGINAL_CUSTOMER_ID === undefined) delete process.env.CUSTOMER_GITHUB_APP_ID;
  else process.env.CUSTOMER_GITHUB_APP_ID = ORIGINAL_CUSTOMER_ID;
  if (ORIGINAL_CUSTOMER_KEY === undefined) delete process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY;
  else process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = ORIGINAL_CUSTOMER_KEY;
});

import { describe, test, expect, vi, beforeEach, afterEach, afterAll } from "vitest";

const mockFetch = vi.fn();
const originalFetch = globalThis.fetch;
globalThis.fetch = mockFetch as unknown as typeof fetch;

afterAll(() => {
  globalThis.fetch = originalFetch;
});

vi.mock("../server/observability", () => ({
  reportSilentFallback: vi.fn(),
}));

vi.mock("../server/github/ops-bindings", () => ({
  assertOpsInstallationAllowed: vi.fn().mockResolvedValue(undefined),
  isAllowedOpsInstallationAccount: () => true,
}));

import { findInstallationByAccountLogin } from "../server/github-app";
import { DOGFOOD_ACCOUNT_IDS } from "../server/github/customer-bindings";
import { loadGithubFixture } from "./fixtures/github/load";

// Synthesized installations-list body (cq-test-fixtures-synthesized-only):
// a personal (User) install and the repo-owning org install, both reachable —
// the same dual-reachability shape the prod reproduce-harness exposed, with
// synthetic logins/IDs. The list's two entries are the load-bearing data; the
// `id` of each is what the selection logic returns.
const INSTALLATIONS =
  loadGithubFixture<{ id: number; account: { login: string; type: string } }[]>(
    "installations-list",
  );
const PERSONAL = INSTALLATIONS.find((i) => i.account.type === "User")!;
const ORG = INSTALLATIONS.find((i) => i.account.type === "Organization")!;

function mockInstallationsList() {
  mockFetch.mockResolvedValueOnce({
    ok: true,
    status: 200,
    json: async () => loadGithubFixture("installations-list"),
  });
}

describe("findInstallationByAccountLogin", () => {
  beforeEach(() => {
    mockFetch.mockReset();
  });

  test(`returns the org install (${ORG.id}) for the repo owner '${ORG.account.login}'`, async () => {
    mockInstallationsList();
    const result = await findInstallationByAccountLogin("ops", ORG.account.login);
    expect(result).toBe(ORG.id);
  });

  test("matches account login case-insensitively", async () => {
    mockInstallationsList();
    const result = await findInstallationByAccountLogin("ops",
      ORG.account.login.toUpperCase(),
    );
    expect(result).toBe(ORG.id);
  });

  test("returns the personal install when the owner is the personal account", async () => {
    mockInstallationsList();
    const result = await findInstallationByAccountLogin("ops", PERSONAL.account.login);
    expect(result).toBe(PERSONAL.id);
  });

  test("returns null when no installation account matches the owner", async () => {
    mockInstallationsList();
    const result = await findInstallationByAccountLogin("ops", "someone-else");
    expect(result).toBeNull();
  });

  test("returns null (degrades) when listing installations fails", async () => {
    mockFetch.mockResolvedValueOnce({
      ok: false,
      status: 401,
      text: async () => JSON.stringify({ message: "Bad credentials" }),
    });
    const result = await findInstallationByAccountLogin("ops", ORG.account.login);
    expect(result).toBeNull();
  });
});

describe("findInstallationByAccountLogin — customer binding filter", () => {
  beforeEach(() => {
    process.env.CUSTOMER_GITHUB_APP_ID = "12346";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = privateKey;
    mockFetch.mockReset();
  });

  function listWith(installationId: number, accountId: number, login: string, suspendedAt: string | null = null) {
    mockFetch.mockResolvedValueOnce({
      ok: true,
      status: 200,
      json: async () => [
        {
          id: installationId,
          account: { id: accountId, login, type: "Organization" },
          suspended_at: suspendedAt,
        },
      ],
    });
  }

  test("ignores an unbound account even when its login matches", async () => {
    listWith(999, 999, "unbound-org");
    await expect(
      findInstallationByAccountLogin("customer", "unbound-org"),
    ).resolves.toBeNull();
  });

  test("accepts the dogfood account", async () => {
    listWith(123, DOGFOOD_ACCOUNT_IDS[0], "bound-org");
    await expect(
      findInstallationByAccountLogin("customer", "bound-org"),
    ).resolves.toBe(123);
  });

  test("treats a suspended dogfood installation as unbound", async () => {
    listWith(124, DOGFOOD_ACCOUNT_IDS[0], "bound-org", "2026-12-19T00:00:00Z");
    await expect(
      findInstallationByAccountLogin("customer", "bound-org"),
    ).resolves.toBeNull();
  });

  test("T7: skips a pinned Gate-A org installation when installation.id mismatches", async () => {
    const prevBindings = process.env.CUSTOMER_GITHUB_APP_BINDINGS;
    try {
      process.env.CUSTOMER_GITHUB_APP_BINDINGS = JSON.stringify({
        "DPA-2026-001": { account_id: 770001, installation_id: 880001 },
      });
      vi.resetModules();
      vi.doMock("../server/github/gate-a-binding-records.json", () => ({
        default: ["DPA-2026-001"],
      }));
      vi.doMock("@/server/github/gate-a-binding-records.json", () => ({
        default: ["DPA-2026-001"],
      }));
      const { findInstallationByAccountLogin: findIsolated } = await import(
        "../server/github-app"
      );

      listWith(880002, 770001, "synth-pinned-org");
      await expect(
        findIsolated("customer", "synth-pinned-org"),
      ).resolves.toBeNull();

      listWith(880001, 770001, "synth-pinned-org");
      await expect(
        findIsolated("customer", "synth-pinned-org"),
      ).resolves.toBe(880001);
    } finally {
      vi.doUnmock("../server/github/gate-a-binding-records.json");
      vi.doUnmock("@/server/github/gate-a-binding-records.json");
      vi.resetModules();
      if (prevBindings === undefined) {
        delete process.env.CUSTOMER_GITHUB_APP_BINDINGS;
      } else {
        process.env.CUSTOMER_GITHUB_APP_BINDINGS = prevBindings;
      }
    }
  });
});
