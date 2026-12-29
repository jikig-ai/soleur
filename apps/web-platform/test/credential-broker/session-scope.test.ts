// #11637 PR-3b1 (F72, F89, F94, AC-B20): the session's repository scope, from the connected repo URL(s) the server resolved
// (`workspaces.repo_url`), never from a request field. Synthesized names only.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import { BROKER_TOKEN_PERMISSIONS, sessionRepoScope, withDefaultBranch } from "@/server/credential-broker/session-scope";
import { restVend } from "../helpers/vend-rest-fixture";

describe("sessionRepoScope", () => {
  it("null (no session) is null; a connected repo is its lowercase owner/repo", () => {
    expect(sessionRepoScope(null)).toBeNull();
    expect(sessionRepoScope("https://github.com/acme/widgets")).toMatchObject({ repositories: ["acme/widgets"] });
  });

  it("lowercases owner and repo itself (F94: parseConnectedRepo keeps case)", () => {
    expect(sessionRepoScope("https://github.com/AcMe-Co/Widgets.JS")).toMatchObject({ repositories: ["acme-co/widgets.js"] });
    expect(sessionRepoScope("HTTPS://GitHub.COM/Acme/Widgets")).toMatchObject({ repositories: ["acme/widgets"] });
  });

  it("strips one .git suffix (any case) and one trailing slash", () => {
    expect(sessionRepoScope("https://github.com/acme/widgets.git")).toMatchObject({ repositories: ["acme/widgets"] });
    expect(sessionRepoScope("https://github.com/acme/widgets.GIT")).toMatchObject({ repositories: ["acme/widgets"] });
    expect(sessionRepoScope("https://github.com/acme/widgets/")).toMatchObject({ repositories: ["acme/widgets"] });
    expect(sessionRepoScope("https://github.com/acme/widgets.git/")).toMatchObject({ repositories: ["acme/widgets"] });
    expect(sessionRepoScope("https://github.com/acme/widgets//")).toBeNull();
    expect(sessionRepoScope("https://github.com/acme/widgets.git.git")).toMatchObject({ repositories: ["acme/widgets.git"] });
  });

  it("github.com over https only: another host, http, ssh, a port, userinfo, a trailing dot are dropped", () => {
    for (const url of [
      "https://gitlab.com/acme/widgets",
      "https://api.github.com/acme/widgets",
      "https://www.github.com/acme/widgets",
      "https://github.com.evil.test/acme/widgets",
      "https://evil.test/github.com/acme/widgets",
      "https://github.com./acme/widgets",
      "https://github.com:443/acme/widgets",
      "https://github.com:8443/acme/widgets",
      "https://user@github.com/acme/widgets",
      "http://github.com/acme/widgets",
      "git@github.com:acme/widgets.git",
      "ssh://git@github.com/acme/widgets.git",
      "git://github.com/acme/widgets.git",
      "//github.com/acme/widgets",
      "github.com/acme/widgets",
    ]) {
      expect(sessionRepoScope(url), url).toBeNull();
    }
  });

  it("drops anything that is not exactly owner/repo: extra segments, query, fragment, encodings, bad names, whitespace", () => {
    for (const url of [
      "https://github.com/acme",
      "https://github.com/acme/widgets/tree/main",
      "https://github.com/acme/widgets?x=1",
      "https://github.com/acme/widgets#readme",
      "https://github.com/acme/wid%67ets",
      "https://github.com/acme/..",
      "https://github.com/acme/.",
      "https://github.com/acme/.git",
      "https://github.com/-acme/widgets",
      "https://github.com/ac_me/widgets",
      "https://github.com/acme/wid gets",
      "https://github.com\\acme\\widgets",
      " https://github.com/acme/widgets",
      "https://github.com/acme/widgets\n",
      `https://github.com/${"a".repeat(40)}/widgets`,
      `https://github.com/acme/${"w".repeat(101)}`,
      "",
    ]) {
      expect(sessionRepoScope(url), JSON.stringify(url)).toBeNull();
    }
    expect(sessionRepoScope(`https://github.com/${"a".repeat(39)}/${"w".repeat(100)}`)).toMatchObject({ repositories: [`${"a".repeat(39)}/${"w".repeat(100)}`] });
  });

  it("a list: dedupes after normalizing, keeps first-seen order, drops the bad entries", () => {
    expect(
      sessionRepoScope([
        "https://github.com/Acme/Widgets",
        "https://gitlab.com/acme/other",
        "https://github.com/acme/widgets.git",
        "https://github.com/acme/gadgets/",
        null,
        "https://github.com/ACME/WIDGETS",
      ]),
    ).toMatchObject({ repositories: ["acme/widgets", "acme/gadgets"] });
  });

  it("no surviving repository is no scope (F94: null or a wrong host means no scope and no chain)", () => {
    expect(sessionRepoScope([])).toBeNull();
    expect(sessionRepoScope([null])).toBeNull();
    expect(sessionRepoScope(["https://gitlab.com/acme/widgets"])).toBeNull();
  });

  it("the repositories list is frozen: a consumer cannot widen the allowlist in place", () => {
    const scope = sessionRepoScope("https://github.com/acme/widgets");
    expect(Object.isFrozen(scope)).toBe(true);
    expect(Object.isFrozen(scope!.repositories)).toBe(true);
  });

  it("every entry satisfies the vend repository shape of canonical.ts", async () => {
    const { canonicalizeVendAction } = await import("@/server/approval/canonical");
    const scope = sessionRepoScope(["https://github.com/Acme/Widgets.js", "https://github.com/x/y_z.-"]);
    for (const repository of scope!.repositories) {
      expect(() => canonicalizeVendAction("rest", "api.github.com", restVend({ endpoint: "pull-request", repository }).fields)).not.toThrow();
    }
  });
});

// #11637 PR-3b2 (F4, CLO L11, AC-B20b, AC-L15, Guard 13): the same call feeds the classifier allowlist AND the scoped mint.
describe("the token half of the scope (PR-3b2)", () => {
  it("the whole object: repositories, tokenRepositoryNames and the broker permission map, from one call", () => {
    expect(sessionRepoScope(["https://github.com/Acme/Widgets", "https://github.com/acme/gadgets.git"])).toEqual({
      repositories: ["acme/widgets", "acme/gadgets"],
      tokenRepositoryNames: ["widgets", "gadgets"],
      permissions: BROKER_TOKEN_PERMISSIONS,
      defaultBranch: null,
    });
  });

  it("tokenRepositoryNames is the repo half of each entry, lowercased, deduplicated, first-seen order, frozen", () => {
    const scope = sessionRepoScope([
      "https://github.com/Acme/Widgets.JS",
      "https://github.com/other/widgets.js",
      "https://github.com/acme/gadgets",
    ]);
    expect(scope!.repositories).toEqual(["acme/widgets.js", "other/widgets.js", "acme/gadgets"]);
    expect(scope!.tokenRepositoryNames).toEqual(["widgets.js", "gadgets"]);
    expect(Object.isFrozen(scope!.tokenRepositoryNames)).toBe(true);
    // Every name is the repo half of some allowlist entry: the mint can never ask for a repository the allowlist lacks.
    for (const name of scope!.tokenRepositoryNames) {
      expect(scope!.repositories.some((r) => r.split("/")[1] === name)).toBe(true);
    }
  });

  it("no scope means no token names and no permissions (F94: no chain)", () => {
    expect(sessionRepoScope(null)).toBeNull();
    expect(sessionRepoScope(["https://gitlab.com/acme/widgets"])).toBeNull();
  });

  it("BROKER_TOKEN_PERMISSIONS is exactly the six F4 entries and frozen (CLO L11)", () => {
    expect(BROKER_TOKEN_PERMISSIONS).toEqual({
      contents: "write",
      pull_requests: "write",
      issues: "write",
      metadata: "read",
      actions: "read",
      checks: "read",
    });
    expect(Object.keys(BROKER_TOKEN_PERMISSIONS)).toHaveLength(6);
    expect(Object.isFrozen(BROKER_TOKEN_PERMISSIONS)).toBe(true);
    expect(() => {
      (BROKER_TOKEN_PERMISSIONS as Record<string, string>).administration = "write";
    }).toThrow();
    // The scope carries the same frozen map, not a copy a consumer could widen.
    expect(sessionRepoScope("https://github.com/acme/widgets")!.permissions).toBe(BROKER_TOKEN_PERMISSIONS);
  });

  it("no F94 denied grant is in the map (secrets, administration, workflows)", () => {
    for (const denied of ["secrets", "administration", "workflows", "pages", "members", "packages"]) {
      expect(Object.hasOwn(BROKER_TOKEN_PERMISSIONS, denied), denied).toBe(false);
    }
  });
});

// AC-B20b (F89, F94): each entry is granted by the App manifest at or above its level. The map can only narrow within the
// install-time grant; a map entry the manifest lacks would make every scoped mint fail (or silently drop, per GitHub).
describe("manifest subset (AC-B20b)", () => {
  const manifest = JSON.parse(readFileSync(join(__dirname, "../../infra/github-app-manifest.json"), "utf8")) as {
    default_permissions: Record<string, string>;
  };
  const LEVEL: Record<string, number> = { read: 1, write: 2, admin: 3 };

  it("reads a non-empty default_permissions (the subset check cannot pass vacuously)", () => {
    expect(Object.keys(manifest.default_permissions).length).toBeGreaterThan(0);
  });

  it("every BROKER_TOKEN_PERMISSIONS entry is in default_permissions at or above that level", () => {
    for (const [key, level] of Object.entries(BROKER_TOKEN_PERMISSIONS)) {
      const granted = manifest.default_permissions[key];
      expect(granted, `manifest lacks ${key}`).toBeDefined();
      expect(LEVEL[granted], `${key}: manifest ${granted} < ${level}`).toBeGreaterThanOrEqual(LEVEL[level]);
    }
  });

  it("the checker itself refuses a map entry above the manifest (must-red row)", () => {
    const above = (m: Record<string, string>, perms: Record<string, string>) =>
      Object.entries(perms).filter(([k, v]) => !(k in m) || LEVEL[m[k]] < LEVEL[v]).map(([k]) => k);
    expect(above({ checks: "read" }, { checks: "write" })).toEqual(["checks"]);
    expect(above({}, { contents: "read" })).toEqual(["contents"]);
    expect(above(manifest.default_permissions, BROKER_TOKEN_PERMISSIONS)).toEqual([]);
  });
});

describe("source guarantees (Guard 8)", () => {
  it("imports nothing and reads no env", () => {
    const src = readFileSync(join(__dirname, "../../server/credential-broker/session-scope.ts"), "utf8");
    expect(src).not.toMatch(/^\s*import\s/m);
    expect(src).not.toMatch(/process\.env|require\(|import\(/);
  });
});

// #14893: the scope carries the default branch, which the classifier refuses. Unknown (null) refuses every push.
describe("the scope's default branch (#14893)", () => {
  const scope = sessionRepoScope("https://github.com/acme/widgets")!;

  it("is unknown until it was read", () => {
    expect(scope.defaultBranch).toBeNull();
  });

  it.each(["trunk", "main", "Release", "release/2026.1", "feature+x", "refs-cleanup", "d\u00e9veloppement", "b".repeat(255)])("%j is carried as GitHub spells it", (name) => {
    const out = withDefaultBranch(scope, name);
    expect(out).toEqual({ ...scope, defaultBranch: name });
    expect(Object.isFrozen(out)).toBe(true);
    expect(out.repositories).toBe(scope.repositories);
    expect(out.permissions).toBe(BROKER_TOKEN_PERMISSIONS);
  });

  it.each([[null], [undefined], [""], [42], [{}], ["a b"], ["a\nb"], ["a\u0000"], ["trunk\n"], ["b".repeat(256)], ["refs/heads/trunk"], ["refs/tags/v1"]])("%j is unknown", (name) => {
    expect(withDefaultBranch(scope, name).defaultBranch).toBeNull();
  });

  it("is unknown for a scope of more than one repository: one name cannot stand for both", () => {
    const two = sessionRepoScope(["https://github.com/acme/widgets", "https://github.com/acme/gadgets"])!;
    expect(withDefaultBranch(two, "trunk").defaultBranch).toBeNull();
  });
});
