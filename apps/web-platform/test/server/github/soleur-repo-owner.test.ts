import { afterEach, describe, expect, it, vi } from "vitest";
import { getSoleurRepoOwner } from "@/server/github/soleur-repo-owner";

describe("getSoleurRepoOwner", () => {
  const orig = process.env.SOLEUR_REPO_OWNER;

  afterEach(() => {
    if (orig === undefined) {
      delete process.env.SOLEUR_REPO_OWNER;
    } else {
      process.env.SOLEUR_REPO_OWNER = orig;
    }
    vi.resetModules();
  });

  it("defaults to jikig-ai when SOLEUR_REPO_OWNER is unset", () => {
    delete process.env.SOLEUR_REPO_OWNER;
    expect(getSoleurRepoOwner()).toBe("jikig-ai");
  });

  it("returns trimmed SOLEUR_REPO_OWNER when set", () => {
    process.env.SOLEUR_REPO_OWNER = "  soleur-ai  ";
    expect(getSoleurRepoOwner()).toBe("soleur-ai");
  });

  it("falls back to jikig-ai when SOLEUR_REPO_OWNER is empty or whitespace-only", () => {
    process.env.SOLEUR_REPO_OWNER = "   ";
    expect(getSoleurRepoOwner()).toBe("jikig-ai");
    process.env.SOLEUR_REPO_OWNER = "";
    expect(getSoleurRepoOwner()).toBe("jikig-ai");
  });

  it("rejects owners outside the closed jikig-ai / soleur-ai allowlist", () => {
    process.env.SOLEUR_REPO_OWNER = "evil-org";
    expect(() => getSoleurRepoOwner()).toThrow(/Invalid SOLEUR_REPO_OWNER/);
    process.env.SOLEUR_REPO_OWNER = "soleur-ai/soleur";
    expect(() => getSoleurRepoOwner()).toThrow(/Invalid SOLEUR_REPO_OWNER/);
  });

  it("propagates SOLEUR_REPO_OWNER to module-load REPO_OWNER and PROBE_ISSUE_OWNER exports", async () => {
    process.env.SOLEUR_REPO_OWNER = "soleur-ai";
    vi.resetModules();
    const [{ REPO_OWNER }, { PROBE_ISSUE_OWNER }, { CRON_BASH_ALLOWLISTS }] = await Promise.all([
      import("@/server/inngest/functions/_cron-shared"),
      import("@/server/github/probe-octokit"),
      import("@/server/inngest/functions/_cron-claude-eval-substrate"),
    ]);
    expect(REPO_OWNER).toBe("soleur-ai");
    expect(PROBE_ISSUE_OWNER).toBe("soleur-ai");
    expect(CRON_BASH_ALLOWLISTS["cron-roadmap-review"]).toContain("gh api repos/jikig-ai/soleur/");
    expect(CRON_BASH_ALLOWLISTS["cron-roadmap-review"]).toContain("gh api repos/soleur-ai/soleur/");
  });
});
