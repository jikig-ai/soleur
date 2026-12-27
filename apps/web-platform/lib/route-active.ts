function stripTrailingSlashes(value: string): string {
  let end = value.length;
  while (end > 0 && value.charCodeAt(end - 1) === 47 /* '/' */) {
    end--;
  }
  return end === value.length ? value : value.slice(0, end);
}

function isSafeRootedPath(value: string | null | undefined): value is string {
  if (!value || !value.startsWith("/")) return false;
  // Reject protocol-relative URLs (`//example.com/...`) while allowing pure
  // slash root forms (`/` or `///`).
  if (value.startsWith("//") && stripTrailingSlashes(value) !== "") {
    return false;
  }
  if (value.includes("?") || value.includes("#")) return false;
  if (value.split("/").includes("..")) return false;
  return true;
}

/**
 * Segment-boundary route active predicate for rooted URL pathnames.
 *
 * UI active-state predicate only — do not use for authorization, middleware
 * gating, or redirect validation.
 *
 * Matches `pathname` against `href` on exact equality or a `/` segment
 * boundary (`${href}/...`), so sibling prefixes such as
 * `/settings/team-activity` never co-activate `/settings/team`.
 * Compares rooted pathnames only (leading `/` required; rejects query strings,
 * hash fragments, protocol-relative URLs, and `..` traversal segments).
 */
export function isRouteActive(
  pathname: string | null | undefined,
  href: string,
  options?: { exact?: boolean },
): boolean {
  if (!isSafeRootedPath(pathname) || !isSafeRootedPath(href)) return false;
  const normPath = stripTrailingSlashes(pathname);
  const normHref = stripTrailingSlashes(href);
  if (options?.exact) return normPath === normHref;
  return normPath === normHref || normPath.startsWith(`${normHref}/`);
}
