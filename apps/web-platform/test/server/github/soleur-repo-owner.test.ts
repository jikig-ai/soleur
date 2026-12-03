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

  it("propagates SOLEUR_REPO_OWNER to module-load REPO_OWNER and PROBE_ISSUE_OWNER exports", async () => {
    process.env.SOLEUR_REPO_OWNER = "soleur-ai";
    vi.resetModules();
    const [{ REPO_OWNER }, { PROBE_ISSUE_OWNER }] = await Promise.all([
      import("@/server/inngest/functions/_cron-shared"),
      import("@/server/github/probe-octokit"),
    ]);
    expect(REPO_OWNER).toBe("soleur-ai");
    expect(PROBE_ISSUE_OWNER).toBe("soleur-ai");
  });
});
