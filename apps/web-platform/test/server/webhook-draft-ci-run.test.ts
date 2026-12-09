import { beforeEach, describe, expect, it, vi } from "vitest";

const githubApiGetMock = vi.fn();

vi.mock("@/server/github-api", () => ({
  githubApiGet: (...args: unknown[]) => githubApiGetMock(...args),
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback: vi.fn(),
}));

import { isDraftPrCiRun } from "@/server/webhook-draft-ci-run";

const HEAD_SHA = "a".repeat(40);
const CI_RUN = {
  name: "CI",
  path: ".github/workflows/ci.yml",
  event: "pull_request",
  head_sha: HEAD_SHA,
};

describe("isDraftPrCiRun (dual-org DRAFT_LIGHT_REPOS, #13471)", () => {
  beforeEach(() => {
    githubApiGetMock.mockReset();
  });

  it("drops draft CI runs for jikig-ai/soleur", async () => {
    githubApiGetMock.mockResolvedValue([
      {
        number: 101,
        state: "open",
        draft: true,
        head: { sha: HEAD_SHA, repo: { full_name: "jikig-ai/soleur" } },
      },
    ]);

    const verdict = await isDraftPrCiRun({
      installationId: 42,
      fullName: "jikig-ai/soleur",
      run: CI_RUN,
    });

    expect(verdict).toEqual({ drop: true, prNumber: 101, headSha: HEAD_SHA });
    expect(githubApiGetMock).toHaveBeenCalledWith(
      42,
      `/repos/jikig-ai/soleur/commits/${HEAD_SHA}/pulls?per_page=100`,
      expect.any(Object),
    );
  });

  it("drops draft CI runs for soleur-ai/soleur", async () => {
    githubApiGetMock.mockResolvedValue([
      {
        number: 202,
        state: "open",
        draft: true,
        head: { sha: HEAD_SHA, repo: { full_name: "soleur-ai/soleur" } },
      },
    ]);

    const verdict = await isDraftPrCiRun({
      installationId: 42,
      fullName: "soleur-ai/soleur",
      run: CI_RUN,
    });

    expect(verdict).toEqual({ drop: true, prNumber: 202, headSha: HEAD_SHA });
    expect(githubApiGetMock).toHaveBeenCalledWith(
      42,
      `/repos/soleur-ai/soleur/commits/${HEAD_SHA}/pulls?per_page=100`,
      expect.any(Object),
    );
  });

  it("returns repo-not-in-scope without calling GitHub for external repos", async () => {
    const verdict = await isDraftPrCiRun({
      installationId: 42,
      fullName: "external-org/soleur",
      run: CI_RUN,
    });

    expect(verdict).toEqual({ drop: false, reason: "repo-not-in-scope" });
    expect(githubApiGetMock).not.toHaveBeenCalled();
  });
});
