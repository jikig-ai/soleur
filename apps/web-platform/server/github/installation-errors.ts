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

/** An ops-App installation outside OPS_ALLOWED_ACCOUNT_IDS or suspended. */
export class OpsInstallationNotAllowedError extends Error {
  readonly code = "ops_installation_not_allowed" as const;

  constructor() {
    super("Ops GitHub App installation is not allowed");
    this.name = "OpsInstallationNotAllowedError";
  }
}

/** Narrow an unknown caught value without relying on a mocked module identity. */
export function isOpsInstallationNotAllowedError(
  err: unknown,
): err is OpsInstallationNotAllowedError {
  if (err instanceof OpsInstallationNotAllowedError) return true;
  return (
    typeof err === "object" &&
    err !== null &&
    "name" in err &&
    err.name === "OpsInstallationNotAllowedError" &&
    "code" in err &&
    err.code === "ops_installation_not_allowed"
  );
}

/** Match either customer unbound refusal or ops disallowed refusal. */
export function isInstallationBindingRefusalError(
  err: unknown,
): err is InstallationNotBoundError | OpsInstallationNotAllowedError {
  return (
    isInstallationNotBoundError(err) || isOpsInstallationNotAllowedError(err)
  );
}
