import { generateKeyPairSync } from "node:crypto";
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { stripComments } from "./helpers/strip-comments";
import { DOGFOOD_ACCOUNT_IDS } from "@/server/github/customer-bindings";
import { InstallationNotBoundError } from "@/server/github/installation-errors";

import {
  _resetSlugCacheForTesting,
  generateInstallationToken,
  getAppSlug,
} from "@/server/github-app";

const ENV_NAMES = [
  "GITHUB_APP_ID",
  "GITHUB_APP_PRIVATE_KEY",
  "CUSTOMER_GITHUB_APP_ID",
  "CUSTOMER_GITHUB_APP_PRIVATE_KEY",
] as const;
const originalEnv = Object.fromEntries(
  ENV_NAMES.map((name) => [name, process.env[name]]),
);

function privateKey(): string {
  return generateKeyPairSync("rsa", { modulusLength: 2048 }).privateKey
    .export({ type: "pkcs8", format: "pem" })
    .toString();
}

function restoreEnv(): void {
  for (const name of ENV_NAMES) {
    const value = originalEnv[name];
    if (value === undefined) delete process.env[name];
    else process.env[name] = value;
  }
}

describe("App-kind slug isolation", () => {
  beforeEach(() => {
    for (const name of ENV_NAMES) delete process.env[name];
    _resetSlugCacheForTesting();
  });

  afterEach(() => {
    restoreEnv();
    vi.unstubAllGlobals();
    _resetSlugCacheForTesting();
  });

  it("returns the customer constant without credentials or a network call", async () => {
    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);

    await expect(getAppSlug("customer")).resolves.toBe("soleur-customer");
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("keeps the ops literal fallback", async () => {
    await expect(getAppSlug("ops")).resolves.toBe("soleur-ai");
  });
});

describe("App-kind token-cache isolation", () => {
  beforeEach(() => {
    process.env.GITHUB_APP_ID = "1001";
    process.env.GITHUB_APP_PRIVATE_KEY = privateKey();
    process.env.CUSTOMER_GITHUB_APP_ID = "2002";
    process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = privateKey();
  });

  afterEach(() => {
    restoreEnv();
    vi.unstubAllGlobals();
    vi.useRealTimers();
  });

  it("never serves an ops-cached token to the customer kind", async () => {
    const calls: Array<{ url: string; authorization: string | null }> = [];
    const fetchMock = vi.fn().mockImplementation(
      async (input: RequestInfo | URL, init?: RequestInit) => {
        const url = String(input);
        const authorization = new Headers(init?.headers).get("authorization");
        calls.push({ url, authorization });
        if (!url.endsWith("/access_tokens")) {
          return new Response(
            JSON.stringify({
              account: { id: DOGFOOD_ACCOUNT_IDS[0], login: "synthetic", type: "Organization" },
              suspended_at: null,
            }),
            { status: 200, headers: { "Content-Type": "application/json" } },
          );
        }
        const payload = JSON.parse(
          Buffer.from((authorization ?? "").split(".")[1], "base64url").toString(
            "utf8",
          ),
        ) as { iss?: string };
        const token = payload.iss === "2002" ? "customer-token" : "ops-token";
        return new Response(
          JSON.stringify({
            token,
            expires_at: new Date(Date.now() + 60 * 60 * 1000).toISOString(),
            repository_selection: "all",
            permissions: {},
          }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        );
      },
    );
    vi.stubGlobal("fetch", fetchMock);

    await expect(generateInstallationToken("ops", 9101)).resolves.toBe(
      "ops-token",
    );
    await expect(generateInstallationToken("customer", 9101)).resolves.toBe(
      "customer-token",
    );
    await expect(generateInstallationToken("ops", 9101)).resolves.toBe(
      "ops-token",
    );

    expect(calls).toHaveLength(3);
    expect(calls.map((call) => call.url)).toEqual([
      "https://api.github.com/app/installations/9101/access_tokens",
      "https://api.github.com/app/installations/9101",
      "https://api.github.com/app/installations/9101/access_tokens",
    ]);
  });
  it("refuses an unbound installation before serving its cached customer token", async () => {
    vi.useFakeTimers();
    const calls: string[] = [];
    let lookups = 0;
    const fetchMock = vi.fn().mockImplementation(async (input: RequestInfo | URL) => {
      const url = String(input);
      calls.push(url);
      if (url.endsWith("/access_tokens")) {
        return new Response(
          JSON.stringify({
            token: "customer-token",
            expires_at: new Date(Date.now() + 60 * 60 * 1000).toISOString(),
            repository_selection: "all",
            permissions: {},
          }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        );
      }
      lookups += 1;
      if (lookups === 1) {
        return new Response(
          JSON.stringify({
            account: { id: DOGFOOD_ACCOUNT_IDS[0], login: "synthetic", type: "Organization" },
            suspended_at: null,
          }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        );
      }
      return new Response(JSON.stringify({}), { status: 404 });
    });
    vi.stubGlobal("fetch", fetchMock);

    await expect(generateInstallationToken("customer", 9102)).resolves.toBe(
      "customer-token",
    );
    vi.advanceTimersByTime(10 * 60 * 1000 + 1);
    await expect(generateInstallationToken("customer", 9102)).rejects.toBeInstanceOf(
      InstallationNotBoundError,
    );
    expect(calls.filter((url) => url.endsWith("/access_tokens"))).toHaveLength(1);
  });
});

describe("shared-client credential census", () => {
  it("keeps direct App credential env reads out of both shared clients", () => {
    for (const path of [
      new URL("../server/github-app.ts", import.meta.url),
      new URL("../server/github/app-client.ts", import.meta.url),
    ]) {
      const source = readFileSync(path, "utf8");
      expect(source).not.toMatch(
        /process\.env(?:\.|\[)["']?(?:GITHUB_APP_ID|GITHUB_APP_PRIVATE_KEY|CUSTOMER_GITHUB_APP_ID|CUSTOMER_GITHUB_APP_PRIVATE_KEY)/,
      );
    }
  });
});

const APP_ROOT = fileURLToPath(new URL("../", import.meta.url));
const OPS_FILES = [
  "scripts/recheck-repo-bindings.ts",
  "server/inngest/functions/_cron-shared.ts",
  "server/inngest/functions/cron-community-monitor.ts",
  "server/inngest/functions/oneshot-gdpr-gate-50d-eval.ts",
  "server/watchdog-dispatch-clock.ts",
] as const;
const CUSTOMER_FILES = [
  "app/api/dashboard/today/[id]/undo/route.ts",
  "app/api/repo/app-info/route.ts",
  "app/api/repo/create/route.ts",
  "app/api/repo/detect-installation/route.ts",
  "app/api/repo/install/route.ts",
  "app/api/repo/repos/route.ts",
  "app/api/repo/setup/route.ts",
  "server/cc-dispatcher.ts",
  "server/cc-effective-installation.ts",
  "server/egress-chain.ts",
  "server/git-auth.ts",
  "server/github-api.ts",
  "server/github-tools.ts",
  "server/inngest/functions/agent-on-spawn-requested.ts",
  "server/inngest/functions/cron-workspace-sync-health.ts",
  "server/kb-sync-side-pr.ts",
  "server/repo-connect-responses.ts",
  "server/workspace.ts",
  "server/workstream/mutate-workstream-issue.ts",
] as const;
const CREDENTIAL_READERS = [
  "server/github/app-private-key.ts",
  "server/github/probe-octokit.ts",
  "server/inngest/functions/cron-github-app-drift-guard.ts",
] as const;
const CALL_NAMES = [
  "getAppSlug",
  "getInstallationAccount",
  "verifyInstallationOwnership",
  "findInstallationForLoginDetailed",
  "findInstallationForLogin",
  "findInstallationByAccountLogin",
  "findRepoOwnerInstallationForUser",
  "generateInstallationToken",
  "mintScopedInstallationToken",
  "checkRepoAccess",
  "getDefaultBranchHeadCommitAt",
  "listInstallationRepos",
  "createRepo",
  "createPullRequest",
  "findOpenPullRequest",
  "listPullRequestsForHead",
  "createIssue",
  "createGitHubAppClient",
  "findRepoInstallation",
  "checkCallerRepoWriteAccess",
  "checkCallerCanCreateRepoUnder",
  "checkAppAuth",
  "resolveReachableInstallationIdsDetailed",
  "resolveReachableInstallationIds",
  "resolveOwningInstallationForRepoDetailed",
] as const;

let cachedSourceFiles: string[] | null = null;
const cachedSourceText = new Map<string, string>();

function sourceFiles(): string[] {
  if (cachedSourceFiles) return cachedSourceFiles;
  const files: string[] = [];
  for (const base of ["app", "server", "lib"]) {
    const entries = readdirSync(join(APP_ROOT, base), {
      recursive: true,
    }) as string[];
    for (const relative of entries) {
      if (!/\.tsx?$/.test(relative)) continue;
      if (
        relative
          .split(/[\\/]/)
          .some((part) => ["test", "tests", "fixtures", "__tests__"].includes(part))
      ) {
        continue;
      }
      files.push(`${base}/${relative}`);
    }
  }
  files.push("scripts/recheck-repo-bindings.ts");
  cachedSourceFiles = files.sort();
  return cachedSourceFiles;
}

function sourceText(relative: string): string {
  const cached = cachedSourceText.get(relative);
  if (cached !== undefined) return cached;
  const stripped = stripComments(
    readFileSync(join(APP_ROOT, relative), "utf8"),
    relative,
  );
  cachedSourceText.set(relative, stripped);
  return stripped;
}

const APP_KIND_CALL_RE = new RegExp(
  `(?:${CALL_NAMES.join("|")}|io\\.mint)\\(\\s*["'](ops|customer)["']`,
  "g",
);

describe("App-kind source censuses", () => {
  it("pins the literal ops and customer call-site sets", () => {
    const actual: Record<"ops" | "customer", Set<string>> = {
      ops: new Set(),
      customer: new Set(),
    };
    for (const relative of sourceFiles()) {
      const source = sourceText(relative);
      APP_KIND_CALL_RE.lastIndex = 0;
      for (const match of source.matchAll(APP_KIND_CALL_RE)) {
        actual[match[1] as "ops" | "customer"].add(relative);
      }
    }
    expect([...actual.ops].sort()).toEqual([...OPS_FILES]);
    expect([...actual.customer].sort()).toEqual([...CUSTOMER_FILES]);
  });

  it("pins credential readers and proves the scan is non-empty", () => {
    const files = sourceFiles();
    expect(files.length).toBeGreaterThanOrEqual(200);
    const readers = files.filter((relative) =>
      /GITHUB_APP_ID|GITHUB_APP_PRIVATE_KEY|CUSTOMER_GITHUB_APP_ID|CUSTOMER_GITHUB_APP_PRIVATE_KEY/.test(
        sourceText(relative),
      ),
    );
    expect(readers).toEqual([...CREDENTIAL_READERS]);
  });
});
