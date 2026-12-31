import { describe, expect, it } from "vitest";

import { BASH_GITHUB_REFUSAL_SCAN_CHARS, classifyBashGithubRefusal } from "@/server/bash-github-refusal";

// #12668: the texts are the TEXT rows of phase0-probe.md (the spec directory of this issue), measured 2026-12-30 with a
// read-only installation token. They are copied literally: a paraphrase would test the pattern against itself.

const GH_REFUSED: ReadonlyArray<[string, string]> = [
  [
    "gh api PUT merge",
    '{"message":"Resource not accessible by integration","documentation_url":"https://docs.github.com/rest/pulls/pulls#merge-a-pull-request","status":"403"}gh: Resource not accessible by integration (HTTP 403)',
  ],
  ["gh pr create", "pull request create failed: GraphQL: Resource not accessible by integration (createPullRequest)"],
  ["gh issue create, private", "GraphQL: Resource not accessible by integration (createIssue)"],
  ["gh pr comment", "GraphQL: Resource not accessible by integration (addComment)"],
  [
    "gh workflow run",
    "could not create workflow dispatch event: HTTP 403: Resource not accessible by integration (https://api.github.com/repos/jikig-ai/soleur/actions/workflows/277364817/dispatches)",
  ],
];

const PUSH_REFUSED: ReadonlyArray<[string, string]> = [
  [
    "git push, private",
    "remote: Write access to repository not granted.\nfatal: unable to access 'https://github.com/jikig-ai/chatte.git/': The requested URL returned error: 403",
  ],
  [
    "git push, public",
    "remote: Permission to jikig-ai/soleur.git denied to soleur-customer[bot].\nfatal: unable to access 'https://github.com/jikig-ai/soleur.git/': The requested URL returned error: 403",
  ],
];

const NOT_A_REFUSAL: ReadonlyArray<[string, string]> = [
  ["empty output", ""],
  ["gh pr view", '{"number":14985,"state":"MERGED"}'],
  ["gh pr checks", "54"],
  ["gh pr diff", "knowledge-base/support/community/2026-12-30-digest.md"],
  [
    "gh auth status",
    "github.com\n  ✓ Logged in to github.com account soleur-customer[bot] (GH_TOKEN)\n  - Active account: true\n  - Git operations protocol: https\n  - Token: ghs_***",
  ],
  ["a push that worked", "remote: Resolving deltas: 100% (2/2), done.\nTo https://github.com/o/r.git\n   1a2b3c4..5d6e7f8  main -> main"],
  ["the sandbox proxy, gh", 'Post "https://api.github.com/graphql": Forbidden'],
  ["the sandbox proxy, git", "fatal: unable to access 'https://github.com/o/r.git/': CONNECT tunnel failed, response 403"],
  ["a git 403 without GitHub's own line", "fatal: unable to access 'https://github.com/o/r.git/': The requested URL returned error: 403"],
  ["401, gh api", '{"message":"Bad credentials","documentation_url":"https://docs.github.com/rest","status":"401"}gh: Bad credentials (HTTP 401)'],
  ["401, gh", "HTTP 401: Bad credentials (https://api.github.com/graphql)\nTry authenticating with:  gh auth login"],
  ["401, git", "remote: Invalid username or token. Password authentication is not supported for Git operations.\nfatal: Authentication failed for 'https://github.com/o/r.git/'"],
  ["404, gh api", '{"message":"Not Found","documentation_url":"https://docs.github.com/rest","status":"404"}gh: Not Found (HTTP 404)'],
  ["404, git", "remote: Repository not found.\nfatal: repository 'https://github.com/o/r.git/' not found"],
  ["a rate limit is a 403 too", "gh: API rate limit exceeded for installation ID 1. (HTTP 403)"],
  ["a local permission error", "cat: /etc/shadow: Permission denied"],
  ["the words in prose", "GitHub answers 'Resource not accessible by integration' when the token lacks a permission."],
  ["the push words in prose", "See: Write access to repository not granted. Permission to push was denied to the bot."],
];

describe("classifyBashGithubRefusal (#12668)", () => {
  it.each(GH_REFUSED)("%s: gh_permission_refused", (_name, output) => {
    expect(classifyBashGithubRefusal(output)).toBe("gh_permission_refused");
  });

  it.each(PUSH_REFUSED)("%s: git_push_refused", (_name, output) => {
    expect(classifyBashGithubRefusal(output)).toBe("git_push_refused");
  });

  it("finds a refusal between other lines, also with CRLF line ends", () => {
    expect(classifyBashGithubRefusal(`Creating pull request\n${GH_REFUSED[1][1]}\nexit 1\n`)).toBe("gh_permission_refused");
    expect(classifyBashGithubRefusal(`Pushing\r\n${PUSH_REFUSED[1][1].replaceAll("\n", "\r\n")}\r\n`)).toBe("git_push_refused");
  });

  it("finds the same refusal in formatted JSON, as curl prints it", () => {
    expect(classifyBashGithubRefusal('{\n  "message": "Resource not accessible by integration",\n  "status": "403"\n}')).toBe("gh_permission_refused");
  });

  it("reports the push when one command got both refusals", () => {
    expect(classifyBashGithubRefusal(`${PUSH_REFUSED[0][1]}\n${GH_REFUSED[1][1]}`)).toBe("git_push_refused");
    expect(classifyBashGithubRefusal(`${GH_REFUSED[1][1]}\n${PUSH_REFUSED[0][1]}`)).toBe("git_push_refused");
  });

  it.each(NOT_A_REFUSAL)("%s: null", (_name, output) => {
    expect(classifyBashGithubRefusal(output)).toBeNull();
  });

  it("reads the last 16 KB only: a refusal that ends the output is found, one before that window is not", () => {
    expect(BASH_GITHUB_REFUSAL_SCAN_CHARS).toBe(16 * 1024);
    for (const [text, code] of [
      [GH_REFUSED[2][1], "gh_permission_refused"],
      ["remote: Write access to repository not granted.", "git_push_refused"],
    ] as const) {
      const line = `${text}\n`;
      const pad = (n: number) => "x".repeat(n);
      expect(classifyBashGithubRefusal(`${pad(100_000)}\n${line}`), `${code} at the end`).toBe(code);
      // The window starts exactly at the line, then one character into it.
      expect(classifyBashGithubRefusal(`${pad(500)}\n${line}${pad(BASH_GITHUB_REFUSAL_SCAN_CHARS - line.length)}`), `${code} at the edge`).toBe(code);
      expect(classifyBashGithubRefusal(`${pad(500)}\n${line}${pad(BASH_GITHUB_REFUSAL_SCAN_CHARS - line.length + 1)}`), `${code} past the edge`).toBeNull();
    }
  });
});
