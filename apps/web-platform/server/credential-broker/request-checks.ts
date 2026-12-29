/** Checks that `classify.ts` and `graphql-read.ts` share. A leaf: `classify.ts` imports `graphql-read.ts`, so neither can hold them. */

export const isPlainObject = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);

/** Whether the lowercase `owner/repo` is one of the session's repositories. */
export function onAllowlist(repository: string, repositories: readonly string[]): boolean {
  return repositories.some((r) => r.toLowerCase() === repository);
}
