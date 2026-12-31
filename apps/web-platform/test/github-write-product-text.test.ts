/**
 * #12668: a web conversation can no longer open a pull request, and does not use a stored GitHub token. The settings, routines
 * and tour sentences must say what happens instead. Read from source: each is one static sentence in a large client component.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

const text = (path: string) =>
  readFileSync(join(__dirname, "..", path), "utf8").replace(/&apos;/g, "'").replace(/\s+/g, " ");

describe("product text about GitHub writes (#12668)", () => {
  it("Connected Services says who can use a stored token, and what to do with a GitHub one", () => {
    const t = text("components/settings/connected-services-content.tsx");
    expect(t).toContain(
      "Tokens are encrypted with AES-256-GCM. Your agent sessions can use them; while a session's Agent web access is running, the commands it runs can't. Web conversations don't use a GitHub token stored here. If you stored one, you can remove it here, and revoke it on GitHub to cancel it.",
    );
    expect(t).not.toContain("automatically available to your agent sessions");
  });

  it.each([
    ["components/routines/routines-surface.tsx", 3],
    ["components/tour/tour-steps.ts", 1],
  ])("%s: the Concierge gives a link; it does not open the pull request", (path, links) => {
    const t = text(path);
    expect(t.match(/gives you a link to open the (?:GitHub )?pull request/g)).toHaveLength(links);
    expect(t).not.toMatch(/opens a (?:GitHub )?PR|you approve the PR|PR you approve/);
    // A push needs Agent web access and the Owner, so the link is never promised without the branch.
    expect(t).not.toMatch(/tests(?: the routine)?, then gives you a link|prepares the change and gives you a link/);
  });

  it("the draft tab says what happens to a draft when nothing can be pushed", () => {
    expect(text("components/routines/routines-surface.tsx")).toContain("If it is off, the draft stays in this workspace.");
  });
});
