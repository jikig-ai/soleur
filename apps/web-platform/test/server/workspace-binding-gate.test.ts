import { beforeEach, describe, expect, it, vi } from "vitest";

const { mockAssertBound, mockResolveMeta } = vi.hoisted(() => ({
  mockAssertBound: vi.fn(),
  mockResolveMeta: vi.fn(),
}));

vi.mock("@/server/github/customer-bindings", () => ({
  assertCustomerInstallationBound: mockAssertBound,
}));
vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspaceRepoMeta: mockResolveMeta,
}));
vi.mock("@/server/git-auth", () => ({
  parseErrorPayload: (value: unknown) => ({ errorMessage: String(value ?? "") }),
  sanitizeGitStderr: (value: string) => value,
}));

import {
  InstallationNotBoundSessionError,
  assertActiveWorkspaceBound,
  assertWorkspaceBound,
} from "@/server/workspace-binding-gate";
import { RepoNotReadyError } from "@/server/repo-readiness";
import { WorkspaceNotReadyError } from "@/server/workspace-not-ready";
import {
  INSTALLATION_NOT_BOUND_SESSION_MESSAGE,
  InstallationNotBoundError,
} from "@/server/github/installation-errors";

const REPO = "https://github.com/example/project";
const INSTALLATION_ID = 73421;

describe("workspace binding gate", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockAssertBound.mockResolvedValue(undefined);
  });

  it("no-ops without a repo and does not look up an installation", async () => {
    await expect(
      assertWorkspaceBound({ repoUrl: null, installationId: INSTALLATION_ID }),
    ).resolves.toBeUndefined();
    expect(mockAssertBound).not.toHaveBeenCalled();
  });

  it("refuses a repo with a null stored installation using the RepoNotReadyError subclass", async () => {
    const refusal = await assertWorkspaceBound({
      repoUrl: REPO,
      installationId: null,
    }).catch((err: unknown) => err);

    expect(refusal).toBeInstanceOf(InstallationNotBoundSessionError);
    expect(refusal).toBeInstanceOf(RepoNotReadyError);
    expect(refusal).toMatchObject({
      reason: "installation_not_bound",
      message: INSTALLATION_NOT_BOUND_SESSION_MESSAGE,
    });
    expect(mockAssertBound).not.toHaveBeenCalled();
  });

  it("asserts the non-null STORED installation id", async () => {
    await assertWorkspaceBound({ repoUrl: REPO, installationId: INSTALLATION_ID });
    expect(mockAssertBound).toHaveBeenCalledExactlyOnceWith(INSTALLATION_ID);
  });

  it("translates only InstallationNotBoundError and preserves its honest session copy", async () => {
    mockAssertBound.mockRejectedValue(new InstallationNotBoundError(INSTALLATION_ID));
    const refusal = await assertWorkspaceBound({
      repoUrl: REPO,
      installationId: INSTALLATION_ID,
    }).catch((err: unknown) => err);
    expect(refusal).toBeInstanceOf(InstallationNotBoundSessionError);
    expect(refusal).toMatchObject({
      reason: "installation_not_bound",
      message: INSTALLATION_NOT_BOUND_SESSION_MESSAGE,
    });
  });

  it("propagates credential and unexpected errors unchanged", async () => {
    const credentialError = new Error("credential mint failed");
    mockAssertBound.mockRejectedValue(credentialError);
    await expect(
      assertWorkspaceBound({ repoUrl: REPO, installationId: INSTALLATION_ID }),
    ).rejects.toBe(credentialError);
  });

  it("maps interactive 404 to no-op, 400 to typed refusal, and 503 to fail-closed db-error", async () => {
    mockResolveMeta.mockResolvedValueOnce({ ok: false, status: 404 });
    await expect(assertActiveWorkspaceBound("user-1", {} as never)).resolves.toBeUndefined();

    mockResolveMeta.mockResolvedValueOnce({ ok: false, status: 400 });
    await expect(assertActiveWorkspaceBound("user-1", {} as never)).rejects.toBeInstanceOf(
      InstallationNotBoundSessionError,
    );

    mockResolveMeta.mockResolvedValueOnce({ ok: false, status: 503 });
    const dbError = await assertActiveWorkspaceBound("user-1", {} as never).catch(
      (err: unknown) => err,
    );
    expect(dbError).toBeInstanceOf(WorkspaceNotReadyError);
    expect(dbError).toMatchObject({ state: { kind: "db-error" } });
  });

  it("uses active-workspace metadata and never an effective-installation substitute", async () => {
    mockResolveMeta.mockResolvedValue({
      ok: true,
      repoUrl: REPO,
      githubInstallationId: INSTALLATION_ID,
    });
    const tenant = { marker: "tenant" } as never;
    await assertActiveWorkspaceBound("user-1", tenant, "workspace-active");
    expect(mockResolveMeta).toHaveBeenCalledExactlyOnceWith(
      "user-1",
      tenant,
      "workspace-active",
    );
    expect(mockAssertBound).toHaveBeenCalledExactlyOnceWith(INSTALLATION_ID);
  });
});
