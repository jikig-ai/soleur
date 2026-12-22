export const INSTALLATION_NOT_BOUND_SESSION_MESSAGE =
  "This project's GitHub connection isn't enabled for Soleur. Open Settings, choose Disconnect, then connect the repository again.";

/** A customer-App installation outside the committed binding set. */
export class InstallationNotBoundError extends Error {
  readonly code = "installation_not_bound" as const;

  constructor(installationId: number) {
    super(`GitHub installation ${installationId} is not bound to Soleur`);
    this.name = "InstallationNotBoundError";
  }
}

/** Narrow an unknown caught value without relying on a mocked module identity. */
export function isInstallationNotBoundError(
  err: unknown,
): err is InstallationNotBoundError {
  if (err instanceof InstallationNotBoundError) return true;
  return (
    typeof err === "object" &&
    err !== null &&
    "name" in err &&
    err.name === "InstallationNotBoundError" &&
    "code" in err &&
    err.code === "installation_not_bound"
  );
}
