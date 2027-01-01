import { tool } from "@anthropic-ai/claude-agent-sdk";
import { z } from "zod/v4";
import { resolveBashAutonomous } from "./resolve-bash-autonomous";
import { setBashAutonomous } from "./set-bash-autonomous";
import { getFreshTenantClient } from "@/lib/supabase/tenant";
import { resolveCurrentWorkspaceId } from "@/server/workspace-resolver";
import { checkGrant, grantRefusalResponse, reportGrantRefused, type ExecutionGrants } from "./approval/grants";

// Issue B part 2 — agent-native parity for the autonomous-mode toggle (AC18).
//
// Whatever a user can see/toggle in Settings > Privacy, the agent can read/set
// too. The READ tool is auto-approve (read-only); the SET tool is `gated` in
// tool-tiers.ts — flipping an approval-bypass MUST itself require a review-gate
// even for the agent. The owner check lives in the SECURITY DEFINER RPC, so a
// non-owner agent call raises and surfaces as an error result.
//
// SURFACE + KNOWN PARTIAL-PARITY GAP (review PR #4868): these tools register on
// the LEGACY `agent-runner.ts` platform-tools surface where tool-capable
// domain-leader agents run. The cc-soleur-go Concierge router (`cc-dispatcher`)
// wires `platformToolNames` to the c4 edit tool and, for crm-lead chats, the CRM
// tools (never these settings tools), with `readCcMcpAllowlist() === {}` (Phase 1)
// by design — and it is BOTH the live
// interactive path users converse with AND the sole consumer of the toggle.
// Net: today a leader agent can read/set the toggle, but the Concierge a user
// actually talks to cannot yet honor "turn on autonomous mode" via a tool — it
// must point the user at Settings > Privacy. This is a deliberate,
// pre-existing cc-router limitation tracked by #3722 (V2-13 Phase 2 — promote
// MCP tools to the cc-router via CC_MCP_ALLOWLIST). The READ tool can join that
// promotion (closure-bound to `userId`; the Tier-3 cross-tenant-credential
// rationale does not apply). The SET tool CANNOT be promoted that way: it is
// approval-required (ADR-309), no cc builder for THIS tool is wired to the execution
// grants (only `github_push_branch` and `create_pull_request` are, through their gated registrar), and
// `readCcMcpAllowlist` throws on any approval-required name.
// Promoting it needs a grant-reading builder in the cc runner first. Until that promotion lands, the HTTP
// route + UI is the user's path and these tools are the leader-surface agent
// equivalent.

interface BuildWorkspaceSettingsToolsOpts {
  userId: string;
  /**
   * #4672 per-session execution grants (shared by closure with the approval gate). REQUIRED, so a forgotten wiring is a
   * compile error. Once the approval flow ran in the session, `workspace_set_autonomous` runs only with a grant, and
   * only in the workspace the Owner approved it for.
   */
  grants: ExecutionGrants;
  /**
   * #12597 — the workspace the legacy card's Owner check read the role in (the session's `activeWorkspaceId`). With no
   * grant (the legacy in-memory card path), a call refuses as `workspace_changed` when the current workspace is another
   * one, so an Owner-approved call never lands in a workspace the role was not read in.
   */
  sessionWorkspaceId?: string;
  /** Test seam: the user's CURRENT workspace id at execution time. */
  resolveWorkspaceId?: (userId: string) => Promise<string>;
}

type ToolTextResponse = {
  content: Array<{ type: "text"; text: string }>;
  isError?: true;
};

function textResponse(payload: unknown, isError = false): ToolTextResponse {
  const body: ToolTextResponse = {
    content: [{ type: "text", text: JSON.stringify(payload) }],
  };
  if (isError) body.isError = true;
  return body;
}

export function buildWorkspaceSettingsTools(
  opts: BuildWorkspaceSettingsToolsOpts,
) {
  const { userId, grants, sessionWorkspaceId } = opts;
  const resolveWorkspaceId =
    opts.resolveWorkspaceId ??
    (async (uid: string) => resolveCurrentWorkspaceId(uid, await getFreshTenantClient(uid)));

  return {
    tools: [
      tool(
        "workspace_get_autonomous",
        "Read whether the active workspace's Concierge 'autonomous mode' is ON. " +
          "When ON, the Concierge auto-approves non-blocked Bash commands " +
          "(skips the per-command Approve/Deny gate; the command blocklist still " +
          "applies, and Soleur pauses to ask before common forms of a default-branch " +
          "force-push or deletion, terraform destroy, and gh ref or repository delete; " +
          "it does not recognise every spelling). Read-only. Returns { autonomous: boolean }. Defaults to false " +
          "(fail-closed) on any error or for non-members.",
        {},
        async () => {
          try {
            const autonomous = await resolveBashAutonomous(userId);
            return textResponse({ autonomous });
          } catch (err) {
            return textResponse(
              {
                error: "read_failed",
                message: err instanceof Error ? err.message : "unknown",
              },
              true,
            );
          }
        },
      ),
      tool(
        "workspace_set_autonomous",
        "Set the active workspace's Concierge 'autonomous mode'. " +
          "RISK: enabling this is an approval-bypass on a code-executing surface — " +
          "the Concierge will run non-blocked commands without asking, apart from " +
          "the common destroy forms Soleur recognises, so a prompt-injected agent " +
          "(malicious issue body / repo file) could still delete files or leak data " +
          "with no approval step. Only enable for fully trusted " +
          "repos and workspaces. OWNER-ONLY: a non-owner caller is rejected. " +
          "Returns { autonomous: boolean }. Error codes: 403 not_authorized_or_failed.",
        {
          value: z
            .boolean()
            .describe("true to enable autonomous mode, false to disable"),
        },
        async (input) => {
          const toolName = "mcp__soleur_platform__workspace_set_autonomous";
          const grant = checkGrant(grants, toolName, input);
          if (grant.kind === "refuse") return grantRefusalResponse("grant_missing");
          try {
            if (grant.kind === "granted") {
              // The approval binds the workspace it was granted in. The active workspace is re-resolved at execution,
              // so approved-on-W1 must not run on W2.
              const current = await resolveWorkspaceId(userId);
              if (current !== grant.binding.workspaceId) {
                reportGrantRefused(toolName, "workspace_changed");
                return grantRefusalResponse("workspace_changed");
              }
            } else if (sessionWorkspaceId !== undefined) {
              // Legacy card (no grant): run only in the workspace the Owner check read the role in, and name it.
              if ((await resolveWorkspaceId(userId)) !== sessionWorkspaceId) {
                reportGrantRefused(toolName, "workspace_changed");
                return grantRefusalResponse("workspace_changed");
              }
            }
            const autonomous =
              grant.kind === "granted"
                ? await setBashAutonomous(userId, input.value, grant.binding.workspaceId)
                : sessionWorkspaceId !== undefined
                  ? await setBashAutonomous(userId, input.value, sessionWorkspaceId)
                  : await setBashAutonomous(userId, input.value);
            return textResponse({ autonomous });
          } catch (err) {
            return textResponse(
              {
                error: "not_authorized_or_failed",
                code: "403",
                message: err instanceof Error ? err.message : "unknown",
              },
              true,
            );
          }
        },
      ),
    ],
    toolNames: [
      "mcp__soleur_platform__workspace_get_autonomous",
      "mcp__soleur_platform__workspace_set_autonomous",
    ] as const,
  };
}
