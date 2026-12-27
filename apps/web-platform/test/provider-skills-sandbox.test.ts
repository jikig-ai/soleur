import { describe, expect, it, afterEach } from "vitest";
import {
  mkdtempSync,
  mkdirSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

import {
  SOLEUR_PROVIDERS_PATH_DEFAULT,
  getProvidersPath,
} from "../server/plugin-path";
import { isReadOnlyProviderPath } from "../server/provider-path";
import { createSandboxHook } from "../server/sandbox-hook";
import { createCanUseTool, type CanUseToolContext } from "../server/permission-callback";

const envMut = process.env as Record<string, string | undefined>;
const ORIGINAL_PROVIDERS_ENV = envMut.SOLEUR_PROVIDERS_PATH;
const ORIGINAL_NODE_ENV = envMut.NODE_ENV;
const ORIGINAL_VITEST = envMut.VITEST;

afterEach(() => {
  if (ORIGINAL_PROVIDERS_ENV === undefined) delete envMut.SOLEUR_PROVIDERS_PATH;
  else envMut.SOLEUR_PROVIDERS_PATH = ORIGINAL_PROVIDERS_ENV;
  if (ORIGINAL_NODE_ENV === undefined) delete envMut.NODE_ENV;
  else envMut.NODE_ENV = ORIGINAL_NODE_ENV;
  if (ORIGINAL_VITEST === undefined) delete envMut.VITEST;
  else envMut.VITEST = ORIGINAL_VITEST;
});

function makeFixtureDirs() {
  const root = mkdtempSync(join(tmpdir(), "soleur-prov-sandbox-"));
  const workspacePath = join(root, "ws");
  const providersPath = join(root, "providers");
  const outsidePath = join(root, "outside");
  mkdirSync(join(workspacePath, "src"), { recursive: true });
  mkdirSync(join(providersPath, "cloudflare@abc/skills/cloudflare"), { recursive: true });
  mkdirSync(join(providersPath, "aws-core@def/plugins/aws-core/skills/aws-cdk"), { recursive: true });
  mkdirSync(join(providersPath, "google-cloud@ghi/skills/cloud/gke-basics"), { recursive: true });
  mkdirSync(join(providersPath, "vercel@jkl/skills/vercel-functions"), { recursive: true });
  mkdirSync(outsidePath, { recursive: true });

  const cfSkill = join(providersPath, "cloudflare@abc/skills/cloudflare/SKILL.md");
  const awsSkill = join(providersPath, "aws-core@def/plugins/aws-core/skills/aws-cdk/SKILL.md");
  const secretFile = join(outsidePath, "secret.txt");
  writeFileSync(cfSkill, "# Cloudflare\n");
  writeFileSync(awsSkill, "# AWS CDK\n");
  const gcpSkill = join(providersPath, "google-cloud@ghi/skills/cloud/gke-basics/SKILL.md");
  writeFileSync(gcpSkill, "---\ndescription: GKE basics\n---\n# GKE\n");
  const vercelRootGraph = join(providersPath, "vercel@jkl/vercel.md");
  const vercelFnSkill = join(providersPath, "vercel@jkl/skills/vercel-functions/SKILL.md");
  writeFileSync(vercelRootGraph, "# Vercel Ecosystem Graph\n");
  writeFileSync(vercelFnSkill, "# Vercel Functions\n");
  writeFileSync(secretFile, "TOP_SECRET\n");

  // Symlink inside providers pointing outside providersPath
  const escapingProviderLink = join(providersPath, "cloudflare@abc/escape.md");
  symlinkSync(secretFile, escapingProviderLink);

  // Relative workspace symlink pointing outside workspacePath
  const wsEvilLink = join(workspacePath, "evil");
  symlinkSync(secretFile, wsEvilLink);

  return {
    root,
    workspacePath,
    providersPath,
    cfSkill,
    awsSkill,
    gcpSkill,
    vercelRootGraph,
    vercelFnSkill,
    secretFile,
    escapingProviderLink,
    wsEvilLink,
    cleanup: () => rmSync(root, { recursive: true, force: true }),
  };
}

describe("getProvidersPath() trust boundary", () => {
  it("defaults to /usr/local/share/soleur/providers", () => {
    delete process.env.SOLEUR_PROVIDERS_PATH;
    expect(getProvidersPath()).toBe(SOLEUR_PROVIDERS_PATH_DEFAULT);
    expect(SOLEUR_PROVIDERS_PATH_DEFAULT).toBe("/usr/local/share/soleur/providers");
  });

  it("rejects non-allowlisted SOLEUR_PROVIDERS_PATH overrides in production", () => {
    envMut.NODE_ENV = "production";
    delete envMut.VITEST;
    envMut.SOLEUR_PROVIDERS_PATH = "/tmp/attacker-providers";
    expect(getProvidersPath()).toBe(SOLEUR_PROVIDERS_PATH_DEFAULT);

    envMut.SOLEUR_PROVIDERS_PATH = "/usr/local/share/soleur/../etc";
    expect(getProvidersPath()).toBe(SOLEUR_PROVIDERS_PATH_DEFAULT);

    envMut.SOLEUR_PROVIDERS_PATH = "/usr/local/share/soleur/models";
    expect(getProvidersPath()).toBe(SOLEUR_PROVIDERS_PATH_DEFAULT);

    envMut.SOLEUR_PROVIDERS_PATH = "/usr/local/share/soleur/providers/custom";
    expect(getProvidersPath()).toBe("/usr/local/share/soleur/providers/custom");
  });
});

describe("Guard 2 — Hosted Concierge Read-Only Provider Path Allowlist", () => {
  it("Mutation 3: empty/unset providersPath denies both process.cwd() files and /etc/passwd", () => {
    const cwdFile = resolve(process.cwd(), "package.json");
    expect(isReadOnlyProviderPath("Read", cwdFile, "")).toBe(false);
    expect(isReadOnlyProviderPath("Read", "/etc/passwd", "")).toBe(false);
    expect(isReadOnlyProviderPath("Read", cwdFile, undefined)).toBe(false);
  });

  it("Layer 1 (sandbox-hook) & Layer 2 (permission-callback): allows Read/Glob/Grep/LS with relative pattern; denies writes, escapes, relative symlinks, and absolute Glob patterns", async () => {
    const fx = makeFixtureDirs();
    try {
      process.env.SOLEUR_PROVIDERS_PATH = fx.providersPath;
      const makeCtx = (persona?: "command_center" | "support"): CanUseToolContext => ({
        userId: "user-test",
        conversationId: "conv-test",
        leaderId: undefined,
        workspacePath: fx.workspacePath,
        platformToolNames: [],
        pluginMcpServerNames: [],
        repoOwner: "example",
        repoName: "app",
        session: {
          pendingReviewGate: null,
          pendingApprovalCard: null,
        } as unknown as CanUseToolContext["session"],
        controllerSignal: new AbortController().signal,
        persona,
        nonInteractive: true,
        deps: { repoConnected: false } as unknown as CanUseToolContext["deps"],
      });

      const hook = createSandboxHook(fx.workspacePath);
      const canUseTool = createCanUseTool(makeCtx("command_center"));

      const runHook = async (
        toolName: string,
        toolInput: Record<string, unknown>,
        targetHook = hook,
      ) => {
        const res = (await targetHook(
          {
            hook_event_name: "PreToolUse",
            tool_name: toolName,
            tool_input: toolInput,
            session_id: "sess-1",
            transcript_path: "/tmp/t.jsonl",
            cwd: fx.workspacePath,
          } as never,
          undefined,
          { signal: new AbortController().signal },
        )) as { hookSpecificOutput?: { permissionDecision?: string } } | undefined;
        return res?.hookSpecificOutput?.permissionDecision;
      };

      const runCanUse = async (
        toolName: string,
        toolInput: Record<string, unknown>,
        targetCanUse = canUseTool,
      ) => {
        const res = await targetCanUse(toolName, toolInput, {
          signal: new AbortController().signal,
          toolUseID: "tu-1",
          requestId: "req-1",
        } as never);
        return res?.behavior;
      };

      // Mutation 6 (must-PASS non-canonical): Read, Glob (path + relative pattern), Grep, LS on nested aws-core
      for (const [tool, input] of [
        ["Read", { file_path: fx.cfSkill }],
        ["Read", { file_path: fx.awsSkill }],
        ["Read", { file_path: fx.gcpSkill }],
        ["Read", { file_path: fx.vercelRootGraph }],
        ["Read", { file_path: fx.vercelFnSkill }],
        ["Glob", { path: join(fx.providersPath, "vercel@jkl"), pattern: "vercel.md" }],
        ["Glob", { path: join(fx.providersPath, "google-cloud@ghi/skills/cloud"), pattern: "*gke*/SKILL.md" }],
        ["Grep", { path: join(fx.providersPath, "google-cloud@ghi/skills/cloud"), pattern: "description:.*gke", "-i": true }],
        ["Glob", { path: fx.providersPath, pattern: "**/*.md" }],
        ["Grep", { path: join(fx.providersPath, "aws-core@def"), pattern: "CDK" }],
        ["LS", { path: fx.providersPath }],
      ] as const) {
        expect(await runHook(tool, input)).toBe("allow");
        expect(await runCanUse(tool, input)).toBe("allow");
      }

      // Mutation 1: Write, Edit, NotebookEdit targeting provider pack -> DENIED by BOTH layers
      for (const [tool, input] of [
        ["Write", { file_path: fx.cfSkill, content: "pwn" }],
        ["Write", { file_path: fx.vercelRootGraph, content: "pwn" }],
        ["Edit", { file_path: fx.cfSkill, old_string: "a", new_string: "b" }],
        ["NotebookEdit", { notebook_path: fx.cfSkill, new_source: "pwn" }],
      ] as const) {
        expect(await runHook(tool, input)).toBe("deny");
        expect(await runCanUse(tool, input)).toBe("deny");
      }

      // Mutation 2: traversal, symlink escape inside providers, and relative workspace symlink -> DENIED by BOTH layers
      for (const [tool, input] of [
        ["Read", { file_path: join(fx.providersPath, "../outside/secret.txt") }],
        ["Read", { file_path: fx.escapingProviderLink }],
        ["Read", { file_path: "evil" }],
        ["Grep", { path: fx.providersPath, file_path: fx.secretFile }],
      ] as const) {
        expect(await runHook(tool, input)).toBe("deny");
        expect(await runCanUse(tool, input)).toBe("deny");
      }

      // Mutation 4: Absolute Glob pattern MUST stay denied (patternEscapesWorkspace intact)
      expect(await runHook("Glob", { pattern: `${fx.providersPath}/**/*.md` })).toBe("deny");
      expect(await runCanUse("Glob", { pattern: `${fx.providersPath}/**/*.md` })).toBe("deny");

      // Leading-whitespace path MUST stay denied (#10455 trim/no-trim invariant)
      expect(await runHook("Read", { file_path: ` ${fx.cfSkill}` })).toBe("deny");
      expect(await runCanUse("Read", { file_path: ` ${fx.cfSkill}` })).toBe("deny");

      // Support persona must NOT be widened to read provider packs at EITHER Layer 1 OR Layer 2
      const supportHook = createSandboxHook(fx.workspacePath, { allowProviderReads: false });
      const supportCanUse = createCanUseTool(makeCtx("support"));
      for (const [tool, input] of [
        ["Read", { file_path: fx.cfSkill }],
        ["Read", { file_path: fx.vercelRootGraph }],
        ["Glob", { path: fx.providersPath, pattern: "**/*.md" }],
        ["Grep", { path: fx.providersPath, pattern: "Workers" }],
        ["LS", { path: fx.providersPath }],
      ] as const) {
        expect(await runHook(tool, input, supportHook)).toBe("deny");
        expect(await runCanUse(tool, input, supportCanUse)).toBe("deny");
      }
    } finally {
      fx.cleanup();
    }
  });
});

describe("Dockerfile & .dockerignore provider-pack bake structure", () => {
  it("uses exact-path bang (no wildcard .mjs) and bakes providers read-only above BUILD_SHA", () => {
    const dockerignore = readFileSync(
      resolve(import.meta.dirname, "../.dockerignore"),
      "utf8",
    );
    expect(dockerignore).toContain("!_plugin-vendored/scripts/sync-providers.mjs");
    expect(dockerignore).not.toContain("!_plugin-vendored/**/*.mjs");

    const dockerfile = readFileSync(
      resolve(import.meta.dirname, "../Dockerfile"),
      "utf8",
    );
    const instructionLines = dockerfile
      .split("\n")
      .map((l) => l.trim())
      .filter((l) => l.length > 0 && !l.startsWith("#"));
    const bakeIdx = instructionLines.findIndex((l) =>
      l.startsWith("COPY _plugin-vendored/providers.lock.json "),
    );
    // The builder stage declares its own ARG BUILD_SHA; the cache-ordering rule is about the runner's.
    const runnerIdx = instructionLines.findIndex((l) => /^FROM .* AS runner$/.test(l));
    expect(runnerIdx).toBeGreaterThan(-1);
    const buildShaIdx = instructionLines.findIndex((l, i) => i > runnerIdx && l.startsWith("ARG BUILD_SHA"));
    expect(bakeIdx).toBeGreaterThan(-1);
    expect(buildShaIdx).toBeGreaterThan(bakeIdx);
    expect(instructionLines.some((l) => l.startsWith("COPY _plugin-vendored/scripts/sync-providers.mjs "))).toBe(true);
    expect(instructionLines.some((l) => l.includes("chmod -R a+rX,a-w /usr/local/share/soleur/providers"))).toBe(true);
    expect(instructionLines.some((l) => l.includes("rm -f /opt/soleur/plugin/scripts/sync-providers.mjs"))).toBe(true);
  });
});
