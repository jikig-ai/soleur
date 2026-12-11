// #11637 PR-3b1 (F72, F89, F94, AC-B20): the session's repository scope, from the connected repo URL(s) the server resolved
// (`workspaces.repo_url`), never from a request field. Synthesized names only.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import { sessionRepoScope } from "@/server/credential-broker/session-scope";

describe("sessionRepoScope", () => {
  it("null (no session) is null; a connected repo is its lowercase owner/repo", () => {
    expect(sessionRepoScope(null)).toBeNull();
    expect(sessionRepoScope("https://github.com/acme/widgets")).toEqual({ repositories: ["acme/widgets"] });
  });

  it("lowercases owner and repo itself (F94: parseConnectedRepo keeps case)", () => {
    expect(sessionRepoScope("https://github.com/AcMe-Co/Widgets.JS")).toEqual({ repositories: ["acme-co/widgets.js"] });
    expect(sessionRepoScope("HTTPS://GitHub.COM/Acme/Widgets")).toEqual({ repositories: ["acme/widgets"] });
  });

  it("strips one .git suffix (any case) and one trailing slash", () => {
    expect(sessionRepoScope("https://github.com/acme/widgets.git")).toEqual({ repositories: ["acme/widgets"] });
    expect(sessionRepoScope("https://github.com/acme/widgets.GIT")).toEqual({ repositories: ["acme/widgets"] });
    expect(sessionRepoScope("https://github.com/acme/widgets/")).toEqual({ repositories: ["acme/widgets"] });
    expect(sessionRepoScope("https://github.com/acme/widgets.git/")).toEqual({ repositories: ["acme/widgets"] });
    expect(sessionRepoScope("https://github.com/acme/widgets//")).toBeNull();
    expect(sessionRepoScope("https://github.com/acme/widgets.git.git")).toEqual({ repositories: ["acme/widgets.git"] });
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
    expect(sessionRepoScope(`https://github.com/${"a".repeat(39)}/${"w".repeat(100)}`)).toEqual({ repositories: [`${"a".repeat(39)}/${"w".repeat(100)}`] });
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
    ).toEqual({ repositories: ["acme/widgets", "acme/gadgets"] });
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
      expect(() => canonicalizeVendAction("rest", "api.github.com", { method: "POST", repository, path: `/repos/${repository}/pulls`, query: "", body_sha256: "0".repeat(64) })).not.toThrow();
    }
  });
});

describe("source guarantees (Guard 8)", () => {
  it("imports nothing and reads no env", () => {
    const src = readFileSync(join(__dirname, "../../server/credential-broker/session-scope.ts"), "utf8");
    expect(src).not.toMatch(/^\s*import\s/m);
    expect(src).not.toMatch(/process\.env|require\(|import\(/);
  });
});
