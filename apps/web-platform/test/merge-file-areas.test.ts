/** #14893: which areas the merge card names for a file, guessed from its name and folders. */
import { describe, expect, it } from "vitest";
import { areasOf, isWorkflowFile } from "@/server/merge-file-areas";

describe("areasOf", () => {
  it.each([
    ["src/auth/login.ts", ["sign_in"]],
    ["app/SignIn.tsx", ["sign_in"]],
    ["app/sign-in/page.tsx", ["sign_in"]],
    ["lib/userPermissions.ts", ["sign_in"]],
    ["server/stripeWebhook.ts", ["payments"]],
    ["src/billing/plans.ts", ["payments"]],
    ["supabase/migrations/001_users.sql", ["data"]],
    ["prisma/schema.prisma", ["data"]],
    ["package.json", ["dependencies"]],
    ["apps/web/requirements-dev.txt", ["dependencies"]],
    ["Gemfile.lock", ["dependencies"]],
    ["Dockerfile", ["deployment"]],
    ["docker-compose.prod.yml", ["deployment"]],
    ["network.tf", ["deployment"]],
    [".github/workflows/ci.yml", ["deployment"]],
    ["infra/billing/schema.sql", ["payments", "data", "deployment"]],
    ["README.md", []],
    ["docs/author-guide.md", []],
    ["src/display/monopoly.ts", []],
    ["", []],
  ])("%s: %j", (path, areas) => {
    expect(areasOf(path)).toEqual(areas);
  });
});

describe("isWorkflowFile", () => {
  it.each([".github/workflows/ci.yml", ".github/actions/build/action.yml", ".GitHub/Workflows/x.yaml"])("%s is one", (p) => expect(isWorkflowFile(p)).toBe(true));
  it.each([".github/CODEOWNERS", "docs/.github/workflows/ci.yml", ".github/workflows.md", "github/workflows/ci.yml"])("%s is none", (p) => expect(isWorkflowFile(p)).toBe(false));
});
