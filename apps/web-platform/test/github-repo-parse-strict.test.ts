import { describe, it, expect } from "vitest";
import { parseGithubOwnerRepoStrict, parseConnectedRepo } from "@/server/github-repo-parse";

describe("parseGithubOwnerRepoStrict", () => {
  it.each([
    ["https://github.com/synthetic-org/synthetic-repo", { owner: "synthetic-org", repo: "synthetic-repo" }],
    ["https://github.com/synthetic-org/synthetic-repo.git", { owner: "synthetic-org", repo: "synthetic-repo" }],
    ["https://github.com/Synthetic_Org/repo.name-1", { owner: "Synthetic_Org", repo: "repo.name-1" }],
    ["https://github.com/o/r", { owner: "o", repo: "r" }],
  ])("accepts %s", (url, expected) => {
    expect(parseGithubOwnerRepoStrict(url)).toEqual(expected);
  });

  it.each([
    ["another host", "https://gitlab.com/synthetic-org/synthetic-repo"],
    ["a github.com look-alike host", "https://github.com.example.com/synthetic-org/synthetic-repo"],
    ["a subdomain", "https://api.github.com/synthetic-org/synthetic-repo"],
    ["http scheme", "http://github.com/synthetic-org/synthetic-repo"],
    ["three segments", "https://github.com/synthetic-org/synthetic-repo/tree"],
    ["one segment", "https://github.com/synthetic-org"],
    ["a trailing slash", "https://github.com/synthetic-org/synthetic-repo/"],
    ["a dot owner", "https://github.com/./synthetic-repo"],
    ["a dot-dot repo", "https://github.com/synthetic-org/.."],
    ["a dot-dot repo with .git", "https://github.com/synthetic-org/...git"],
    ["an encoded dot-dot", "https://github.com/synthetic-org/%2e%2e"],
    ["a bare .git repo", "https://github.com/synthetic-org/.git"],
    ["a query string", "https://github.com/synthetic-org/synthetic-repo?x=1"],
    ["a fragment", "https://github.com/synthetic-org/synthetic-repo#readme"],
    ["credentials in the URL", "https://user:pw@github.com/synthetic-org/synthetic-repo"],
    ["a port", "https://github.com:8443/synthetic-org/synthetic-repo"],
    ["a space", "https://github.com/synthetic-org/synthetic repo"],
    ["an empty string", ""],
    ["not a URL", "synthetic-org/synthetic-repo"],
  ])("rejects %s", (_label, url) => {
    expect(parseGithubOwnerRepoStrict(url)).toBeNull();
  });

  it("rejects null and undefined", () => {
    expect(parseGithubOwnerRepoStrict(null)).toBeNull();
    expect(parseGithubOwnerRepoStrict(undefined)).toBeNull();
  });

  it("leaves parseConnectedRepo unchanged (it still accepts another host)", () => {
    expect(parseConnectedRepo("https://gitlab.com/synthetic-org/synthetic-repo")).toEqual({
      owner: "synthetic-org",
      repo: "synthetic-repo",
    });
  });
});
