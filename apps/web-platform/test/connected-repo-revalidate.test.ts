/** #14597: the repository check shared by the GitHub read tools and the approved push. */
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";

const h = vi.hoisted(() => ({ url: vi.fn(), installation: vi.fn() }));
vi.mock("../server/current-repo-url", () => ({ readCurrentRepoUrlResult: h.url }));
vi.mock("../server/resolve-installation-id", () => ({ resolveInstallationId: h.installation }));

import { checkConnectedRepo, sharedConnectedRepoCheck } from "../server/connected-repo-revalidate";
import { RESOLVE_TIMEOUT_MS } from "../server/resolve-protected-branches";

const target = { userId: "u", workspaceId: "w", owner: "acme", repo: "kb", installationId: 7 };

beforeEach(() => {
  h.url.mockReset().mockResolvedValue({ url: "https://github.com/acme/kb", degraded: false });
  h.installation.mockReset().mockResolvedValue(7);
});
afterEach(() => vi.useRealTimers());

describe("checkConnectedRepo", () => {
  test("unchanged is current, read for the given user and workspace", async () => {
    expect(await checkConnectedRepo(target)).toEqual({ verdict: "current" });
    expect(h.url).toHaveBeenCalledWith("u", "w");
    expect(h.installation).toHaveBeenCalledWith("u", "w");
  });

  test.each([
    ["another repository", () => h.url.mockResolvedValue({ url: "https://github.com/acme/other", degraded: false })],
    ["another owner", () => h.url.mockResolvedValue({ url: "https://github.com/evil/kb", degraded: false })],
    ["disconnected", () => h.url.mockResolvedValue({ url: null, degraded: false })],
    ["another installation", () => h.installation.mockResolvedValue(8)],
  ])("%s is changed", async (_n, change) => {
    change();
    expect(await checkConnectedRepo(target)).toEqual({ verdict: "changed" });
  });

  test.each([
    ["degraded", () => h.url.mockResolvedValue({ url: null, degraded: true })],
    ["installation_null", () => h.installation.mockResolvedValue(null)],
    ["threw:Error", () => h.url.mockRejectedValue(new Error("db"))],
    ["threw:TypeError", () => h.installation.mockRejectedValue(new TypeError("fetch failed"))],
  ])("a read that does not answer is unverifiable (%s)", async (cause, blip) => {
    blip();
    expect(await checkConnectedRepo(target)).toEqual({ verdict: "unverifiable", cause });
  });

  test("a read that hangs is unverifiable (timeout)", async () => {
    vi.useFakeTimers();
    h.url.mockReturnValue(new Promise(() => {}));
    const p = checkConnectedRepo(target);
    await vi.advanceTimersByTimeAsync(RESOLVE_TIMEOUT_MS);
    expect(await p).toEqual({ verdict: "unverifiable", cause: "timeout" });
  });

  test("it never joins a check that is already running", async () => {
    const shared = sharedConnectedRepoCheck(target);
    await Promise.all([shared(), shared(), checkConnectedRepo(target)]);
    expect(h.url).toHaveBeenCalledTimes(2); // one for the two shared calls, one of its own
  });
});

describe("sharedConnectedRepoCheck", () => {
  test("a finished check is not reused, and a rejection reaches the caller and clears the slot", async () => {
    const shared = sharedConnectedRepoCheck(target);
    expect(await shared()).toBe("current");
    h.url.mockRejectedValueOnce(new Error("db"));
    await expect(shared()).rejects.toThrow("db");
    expect(await shared()).toBe("current");
    expect(h.url).toHaveBeenCalledTimes(3);
  });
});
