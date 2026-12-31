import { describe, it, expect } from "vitest";
import { routineAuthoringDirective } from "@/server/routine-authoring-directive";

const ROUTINE_AUTHORING_DIRECTIVE = routineAuthoringDirective(false);

describe("routineAuthoringDirective", () => {
  it("enumerates all four routine-creation edits (else a created routine never schedules)", () => {
    expect(ROUTINE_AUTHORING_DIRECTIVE).toContain("cron-");
    expect(ROUTINE_AUTHORING_DIRECTIVE).toMatch(/\{ cron:/); // schedule literal
    expect(ROUTINE_AUTHORING_DIRECTIVE).toContain("EXPECTED_CRON_FUNCTIONS");
    expect(ROUTINE_AUTHORING_DIRECTIVE).toContain("ROUTINE_METADATA");
    expect(ROUTINE_AUTHORING_DIRECTIVE).toContain("`EXECUTION_PLACEMENT` row for the function id in `server/inngest/execution-placement.ts`");
    expect(ROUTINE_AUTHORING_DIRECTIVE).toContain("ADR-033 §Registration checklist");
    expect(ROUTINE_AUTHORING_DIRECTIVE).toMatch(/Inngest serve route|app\/api\/inngest/i);
  });

  it("frames create as propose-as-PR and never-fabricate-for-unmerged", () => {
    expect(ROUTINE_AUTHORING_DIRECTIVE).toMatch(/pull request/i);
    expect(ROUTINE_AUTHORING_DIRECTIVE).toMatch(/no .*create_routine.* tool|no `create_routine`/i);
    expect(ROUTINE_AUTHORING_DIRECTIVE).toMatch(/cannot run until.*merged/i);
    expect(ROUTINE_AUTHORING_DIRECTIVE).toMatch(/never fabricate/i);
  });

  // #12668: the shell token cannot push or open a pull request.
  it("publishes through the approved push and a compare link, never gh pr create", () => {
    expect(ROUTINE_AUTHORING_DIRECTIVE).not.toContain("gh pr create");
    expect(ROUTINE_AUTHORING_DIRECTIVE).toContain("`github_push_branch`");
    expect(ROUTINE_AUTHORING_DIRECTIVE).toContain("https://github.com/<owner>/<repo>/compare/<default>...<branch>");
    expect(ROUTINE_AUTHORING_DIRECTIVE).toMatch(/title and text to paste/);
    expect(ROUTINE_AUTHORING_DIRECTIVE).toMatch(/If `github_push_branch` is not in your tool list, say so before you draft/);
    expect(ROUTINE_AUTHORING_DIRECTIVE).not.toMatch(/`gh` CLI/);
  });

  it("conditions the create flow on a connected repo (no improvising)", () => {
    expect(ROUTINE_AUTHORING_DIRECTIVE).toMatch(/connect a (github )?repositor/i);
  });

  it("describes the run/verify loop via gated routine_run + routine_runs_list", () => {
    expect(ROUTINE_AUTHORING_DIRECTIVE).toContain("routine_run");
    expect(ROUTINE_AUTHORING_DIRECTIVE).toContain("routine_runs_list");
    expect(ROUTINE_AUTHORING_DIRECTIVE).toMatch(/gated/i);
    expect(ROUTINE_AUTHORING_DIRECTIVE).toMatch(/single confirmation/i);
  });

  it("contains NO gate-bypass phrasing (the review-gate is structural)", () => {
    expect(ROUTINE_AUTHORING_DIRECTIVE).not.toMatch(/auto-approve/i);
    expect(ROUTINE_AUTHORING_DIRECTIVE).not.toMatch(/without asking/i);
    expect(ROUTINE_AUTHORING_DIRECTIVE).not.toMatch(/skip (the )?confirmation/i);
    expect(ROUTINE_AUTHORING_DIRECTIVE).not.toMatch(/run without confirmation/i);
  });
});

describe("with the pull request tool (#14893)", () => {
  it("the agent opens the pull request, and nothing says that it can't or hands over a link", () => {
    const d = routineAuthoringDirective(true);
    expect(d).toContain("After the push, open the pull request with the `create_pull_request` tool");
    expect(d).toContain("for a **GitHub pull request** the operator reviews and merges.");
    expect(d).not.toMatch(/can't open the pull request|\/compare\//);
    expect(d.length).toBeGreaterThan(3000);
  });
});
