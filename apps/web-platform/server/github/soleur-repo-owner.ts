/**
 * Resolves the GitHub organization that owns the `soleur` repository.
 *
 * Evaluated uniformly at module-load time by server/cron constants (`REPO_OWNER`,
 * `PROBE_ISSUE_OWNER`, etc.) matching `KB_TEMPLATE_OWNER` in `server/github-app.ts`:
 * flipping `SOLEUR_REPO_OWNER` in Doppler requires a container restart so every
 * consumer picks up the new owner consistently.
 *
 * Kept as a zero-dependency leaf under `server/github/` so `execution-placement.test.ts`
 * (`PORTABLE_SAFE_SHARED_EXPORTS`), `watchdog-dispatch-clock.test.ts`, and `_cron-shared`
 * test mocks stay untouched.
 */
const ALLOWED_SOLEUR_REPO_OWNERS = new Set(["jikig-ai", "soleur-ai"]);

export function getSoleurRepoOwner(): string {
  const raw = process.env.SOLEUR_REPO_OWNER?.trim();
  if (!raw || raw.length === 0) {
    return "jikig-ai";
  }
  if (!ALLOWED_SOLEUR_REPO_OWNERS.has(raw)) {
    throw new Error(
      `Invalid SOLEUR_REPO_OWNER "${raw}": expected one of ${[...ALLOWED_SOLEUR_REPO_OWNERS].join(", ")}`,
    );
  }
  return raw;
}
