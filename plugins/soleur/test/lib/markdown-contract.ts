/**
 * Shared markdown-contract helpers for PQC agent and legal guardrail suites
 * (`pqc-agents.test.ts` and `pqc-legal-guardrails.test.ts`).
 */

/**
 * Strip HTML comments (both closed and unterminated trailing comments) outside inline
 * backtick code spans so commented-out directives cannot satisfy a contract while
 * inline code examples (such as `<!-- soleur-delegation v1 -->`) remain intact.
 * Uses iterative `indexOf` to avoid CodeQL `js/incomplete-multi-character-sanitization`.
 */
export function stripHtmlComments(markdown: string): string {
  const placeholders: string[] = [];
  const masked = markdown.replace(/`[^`\n]+`/g, (span) => {
    const idx = placeholders.push(span) - 1;
    return `\u0000CODE${idx}\u0000`;
  });
  let stripped = masked;
  for (;;) {
    const openIdx = stripped.indexOf("<!--");
    if (openIdx === -1) break;
    const closeIdx = stripped.indexOf("-->", openIdx + 4);
    if (closeIdx === -1) {
      stripped = stripped.slice(0, openIdx);
      break;
    }
    stripped = stripped.slice(0, openIdx) + stripped.slice(closeIdx + 3);
  }
  return stripped.replace(
    /\u0000CODE(\d+)\u0000/g,
    (_m, i) => placeholders[Number(i)] ?? "",
  );
}

/**
 * Extract the slice of a markdown document starting at a heading line matching `headingPrefix`
 * through the line before the next heading of equal or higher level (outside fenced blocks).
 * Fails closed (`""`) when `headingPrefix` does not start with a valid ATX heading prefix (`#{1,6} `).
 */
// window-assembly: extractSection — slices one target markdown heading through the next equal-or-higher-level heading (outside backtick code fences); fails closed on invalid headingPrefix and is used solely to narrow positive (!mustNotMatch) rules (cross-section relocation pinned by mutation tests), while negative mustNotMatch rules scan the full rawBody.
export function extractSection(markdown: string, headingPrefix: string): string {
  const levelMatch = headingPrefix.match(/^(#{1,6})\s+/);
  if (!levelMatch?.[1]) {
    return "";
  }
  const targetLevel = levelMatch[1].length;
  const lines = markdown.split("\n");
  let inFence = false;
  let collecting = false;
  const collected: string[] = [];

  for (const line of lines) {
    if (/^\s*```/.test(line)) {
      inFence = !inFence;
      if (collecting) collected.push(line);
      continue;
    }
    if (!inFence) {
      const heading = line.match(/^(#{1,6})\s+/);
      const headingLevel = heading?.[1]?.length;
      if (headingLevel !== undefined) {
        if (!collecting && line.startsWith(headingPrefix)) {
          collecting = true;
          collected.push(line);
          continue;
        }
        if (collecting && headingLevel <= targetLevel) {
          break;
        }
      }
    }
    if (collecting) collected.push(line);
  }
  return collected.join("\n");
}
