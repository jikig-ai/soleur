/** How far a single-send request (`githubApiPost` with `retry: false`) got before it failed. */
export type GitHubRequestPhase = "not_sent" | "sent" | "accepted";

/** The phase of a `GitHubRequestPhaseError`, by name (a module double of the class must not change the outcome); undefined for any other error. */
export function requestPhase(err: unknown): GitHubRequestPhase | undefined {
  const { name, phase } = (err ?? {}) as { name?: unknown; phase?: GitHubRequestPhase };
  return name === "GitHubRequestPhaseError" ? phase : undefined;
}
