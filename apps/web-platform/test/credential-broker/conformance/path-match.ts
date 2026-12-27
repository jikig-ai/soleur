/**
 * The injector's path rule, modelled for the tests (#11637 PR-3e; plan M4, Guard 2): its `hostmatch.MatchPath` over
 * Go's `req.URL.Path`. One model for the injector harness and for the drift test in `egress-chain.test.ts`, so the two cannot
 * disagree; `path-match.test.ts` is its self-test. The shipped binary decides (`test/infra/egress-chain/session-rows.ts`).
 */

/** The path the injector compares: the request-target without its query, percent-decoded once (Go's `URL.Path`). */
export function decodedPath(requestTarget: string): string {
  const raw = requestTarget.split("?", 1)[0];
  return raw.replace(/%([0-9a-f]{2})/gi, (_all, hex: string) => String.fromCharCode(Number.parseInt(hex, 16)));
}

/**
 * Whether `path` (already decoded) matches one rule pattern. `/x/*` matches everything under `/x/`, and `/x` itself. Any other
 * pattern is a Go `path.Match` glob; the renderer writes none, so a glob character here is an error, never a silent mismatch.
 */
export function matchPath(pattern: string, path: string): boolean {
  if (pattern.endsWith("/*")) {
    const base = pattern.slice(0, -2);
    if (/[*?[\\]/.test(base)) throw new Error(`path-match: a glob in ${pattern}`);
    return path === base || path.startsWith(`${base}/`);
  }
  if (/[*?[\\]/.test(pattern)) throw new Error(`path-match: a glob in ${pattern}`);
  return path === pattern;
}

/** Whether a rule lets the credential attach: an empty or absent path list matches every path, as the injector reads it. */
export function matchAnyPath(patterns: readonly string[] | undefined, requestTarget: string): boolean {
  if (patterns === undefined || patterns.length === 0) return true;
  const path = decodedPath(requestTarget);
  return patterns.some((p) => matchPath(p, path));
}
