/**
 * Segment-boundary route active predicate for rooted URL pathnames.
 *
 * Matches `pathname` against `href` on exact equality or a `/` segment
 * boundary (`${href}/...`), so sibling prefixes such as
 * `/settings/team-activity` never co-activate `/settings/team`.
 * Compares rooted pathnames only (leading `/` required; not for query-param tabs).
 */
export function isRouteActive(
  pathname: string | null | undefined,
  href: string,
  options?: { exact?: boolean },
): boolean {
  if (!pathname?.startsWith("/") || !href.startsWith("/")) return false;
  const normPath = pathname.replace(/\/+$/, "");
  const normHref = href.replace(/\/+$/, "");
  if (options?.exact) return normPath === normHref;
  return normPath === normHref || normPath.startsWith(`${normHref}/`);
}
