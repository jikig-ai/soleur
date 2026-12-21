import { vi, type MockedFunction } from "vitest";
import type * as GithubAppModule from "@/server/github-app";

type GithubAppExports = typeof GithubAppModule;
type FnKeys = {
  [K in keyof GithubAppExports]: GithubAppExports[K] extends (
    ...args: never[]
  ) => unknown
    ? K
    : never;
}[keyof GithubAppExports];

/**
 * Typed mock helper for `@/server/github-app` (Wave 3B Phase 4b item 3).
 * Preserves the exact leading `AppKind` parameter signatures at compile time so
 * future signature changes fail `tsc` instead of leaving mock assertions vacuous.
 */
export function mockGithubAppFn<K extends FnKeys>(
  impl?: GithubAppExports[K],
): MockedFunction<GithubAppExports[K]> {
  return vi.fn(impl as never) as unknown as MockedFunction<GithubAppExports[K]>;
}
