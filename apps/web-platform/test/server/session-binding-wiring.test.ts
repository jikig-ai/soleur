import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

import { stripComments } from "../helpers/strip-comments";

function source(relativeUrl: string): string {
  return stripComments(
    readFileSync(new URL(relativeUrl, import.meta.url), "utf8"),
    relativeUrl,
  );
}

function assertBefore(contents: string, first: RegExp, second: RegExp) {
  const firstMatch = first.exec(contents);
  const secondMatch = second.exec(contents);
  expect(firstMatch, `missing call form ${first}`).not.toBeNull();
  expect(secondMatch, `missing call form ${second}`).not.toBeNull();
  expect(firstMatch!.index).toBeLessThan(secondMatch!.index);
}

describe("D2 session binding wiring and egress order", () => {
  it("gates legacy start after ACTIVE id resolution and before path/clone/sync/query", () => {
    const contents = source("../../server/agent-runner.ts");
    assertBefore(contents, /const activeWorkspaceId = activeWorkspace\.workspaceId;/, /await assertActiveWorkspaceBound\(/);
    assertBefore(contents, /await assertActiveWorkspaceBound\(/, /await resolveActiveWorkspacePath\(/);
    assertBefore(contents, /await assertActiveWorkspaceBound\(/, /await ensureWorkspaceDirExists\(/);
    assertBefore(contents, /await assertActiveWorkspaceBound\(/, /await syncPull\(/);
    assertBefore(contents, /await assertActiveWorkspaceBound\(/, /const q = query\(\{/);
  });

  it("gates legacy send after ownership and before insert/attachments/router/start", () => {
    const contents = source("../../server/agent-runner.ts");
    const send = contents.slice(contents.indexOf("async function sendUserMessageInner"));
    assertBefore(send, /const \{ data: conv, error: convErr \} = await sendTenant/, /await assertActiveWorkspaceBound\(/);
    assertBefore(send, /await assertActiveWorkspaceBound\(/, /sendTenant\.from\("messages"\)\.insert\(/);
    assertBefore(send, /await assertActiveWorkspaceBound\(/, /persistAndDownloadAttachments\(/);
    assertBefore(send, /await assertActiveWorkspaceBound\(/, /await routeMessage\(/);
    assertBefore(send, /await assertActiveWorkspaceBound\(/, /startAgentSession\(/);
  });

  it("gates cc dispatch before message/attachment persistence, path resolution, and both reprovision arms, with support exemption", () => {
    const contents = source("../../server/cc-dispatcher.ts");
    const dispatch = contents.slice(contents.indexOf("async function dispatchSoleurGoInner"));
    assertBefore(dispatch, /tenant = await getFreshTenantClient\(/, /await assertActiveWorkspaceBound\(/);
    assertBefore(dispatch, /await assertActiveWorkspaceBound\(/, /tenant\.from\("messages"\)\.insert\(/);
    assertBefore(dispatch, /await assertActiveWorkspaceBound\(/, /persistAndDownloadAttachments\(/);
    assertBefore(dispatch, /await assertActiveWorkspaceBound\(/, /void fetchUserWorkspacePath\(/);
    assertBefore(dispatch, /await assertActiveWorkspaceBound\(/, /reprovisionWorkspaceOnDispatch\(/);
    expect(dispatch).toMatch(/if\s*\(\s*resolveWorkspaceMode\(args\.persona\)\.runRepoLifecycle\s*\)[\s\S]{0,200}await assertActiveWorkspaceBound\(/);
    assertBefore(
      dispatch,
      /closeCcConversation\(conversationId, "installation-not-bound"\)/,
      /mirrorOp: "session-binding-gate"/,
    );
  });

  it("threads a distinct installation-not-bound close reason with release-but-no-replicate policy", () => {
    const runner = source("../../server/soleur-go-runner.ts");
    const dispatcher = source("../../server/cc-dispatcher.ts");
    expect(runner).toMatch(/export type CloseQueryReason =[^;]*"installation-not-bound"/);
    expect(dispatcher).toMatch(/"installation-not-bound": \{ skipRelease: false, skipReplicate: true \}/);
    expect(dispatcher).toMatch(/reason\?: CloseQueryReason/);
  });

  it("resolves service-role repo metadata and asserts it before the spawn LLM call", () => {
    const resolver = source("../../server/resolve-installation-id-for-workspace.ts");
    const handler = source("../../server/inngest/functions/agent-on-spawn-requested.ts");
    expect(resolver).toMatch(/export async function resolveWorkspaceRepoMetadataForWorkspace\(/);
    expect(resolver).toMatch(/select\("repo_url, github_installation_id"\)/);
    assertBefore(handler, /await assertWorkspaceBound\(/, /client\.messages\.create\(/);
    assertBefore(handler, /await assertCustomerInstallationBound\(install\)/, /client\.messages\.create\(/);
  });

  it("pins the three wired anchors before their own LLM egress", () => {
    const legacy = source("../../server/agent-runner.ts");
    const cc = source("../../server/cc-dispatcher.ts");
    const spawn = source("../../server/inngest/functions/agent-on-spawn-requested.ts");
    assertBefore(legacy, /await assertActiveWorkspaceBound\(/, /const q = query\(\{/);
    const ccDispatch = cc.slice(cc.indexOf("async function dispatchSoleurGoInner"));
    assertBefore(ccDispatch, /await assertActiveWorkspaceBound\(/, /await runner\.dispatch\(/);
    assertBefore(spawn, /await assertWorkspaceBound\(/, /client\.messages\.create\(/);
  });
});
