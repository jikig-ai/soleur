/**
 * #11637 PR-3b2 AC-B16 (CTO G10, Phase 8 fork A): the vend gate the human decide surfaces read. `resolveVendGate` is the
 * broker flag for a workspace (a throw is a failed read); `readDecideTarget` is the user-context RLS pre-read of the two
 * scalar columns the gate needs, never the action text. Synthesized ids only.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({ flag: vi.fn() }));
vi.mock("@/server/credential-broker/flag", () => ({ resolveCredentialBrokerFlag: (...a: unknown[]) => h.flag(...a) }));

import type { SupabaseClient } from "@supabase/supabase-js";
import { decideTargetReader, isVendFlagReadFailure, readDecideTarget, resolveVendGate } from "@/server/approval/vend-gate";
import { toApprovalRpcClient } from "@/server/approval/rpc-client";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { APPROVAL_ID, WORKSPACE_ID } from "./fixtures";

beforeEach(() => h.flag.mockReset());

describe("resolveVendGate", () => {
  it("returns the broker flag read for the workspace", async () => {
    for (const flag of [{ on: true }, { on: false, subreason: "off" }, { on: false, subreason: "fell-back" }]) {
      h.flag.mockResolvedValueOnce(flag);
      await expect(resolveVendGate(WORKSPACE_ID)).resolves.toEqual(flag);
    }
    expect(h.flag).toHaveBeenCalledWith({ workspaceId: WORKSPACE_ID });
  });

  it("a throw is a failed read, never on", async () => {
    h.flag.mockRejectedValueOnce(new Error("boom"));
    await expect(resolveVendGate(WORKSPACE_ID)).resolves.toEqual({ on: false, subreason: "read-failed" });
  });
});

describe("isVendFlagReadFailure", () => {
  it("is true for read-failed and fell-back only", () => {
    expect(isVendFlagReadFailure({ on: false, subreason: "read-failed" })).toBe(true);
    expect(isVendFlagReadFailure({ on: false, subreason: "fell-back" })).toBe(true);
    expect(isVendFlagReadFailure({ on: false, subreason: "off" })).toBe(false);
    expect(isVendFlagReadFailure({ on: false, subreason: "no-workspace" })).toBe(false);
    expect(isVendFlagReadFailure({ on: true })).toBe(false);
  });
});

describe("readDecideTarget (the user-context RLS pre-read)", () => {
  function client(answer: { data: unknown; error: unknown }) {
    const seen = { table: "", cols: "", eq: [] as unknown[] };
    const c = {
      from: (table: string) => {
        seen.table = table;
        return {
          select: (cols: string) => {
            seen.cols = cols;
            return {
              eq: (k: string, v: string) => {
                seen.eq = [k, v];
                return { maybeSingle: async () => answer };
              },
            };
          },
        };
      },
    };
    return { c, seen };
  }

  it("selects exactly the tool name and the workspace of the one row (no action text)", async () => {
    const { c, seen } = client({ data: { tool_name: CREDENTIAL_VEND_TOOL, workspace_id: WORKSPACE_ID }, error: null });
    await expect(readDecideTarget(c, APPROVAL_ID)).resolves.toEqual({ toolName: CREDENTIAL_VEND_TOOL, workspaceId: WORKSPACE_ID });
    expect(seen).toEqual({ table: "approval_request", cols: "tool_name, workspace_id", eq: ["id", APPROVAL_ID] });
  });

  it("no visible row (unknown id, or RLS hides it from a non-Owner) is null", async () => {
    await expect(readDecideTarget(client({ data: null, error: null }).c, APPROVAL_ID)).resolves.toBeNull();
  });

  it("a read error or a malformed row throws (the caller fails closed)", async () => {
    await expect(readDecideTarget(client({ data: null, error: { message: "x" } }).c, APPROVAL_ID)).rejects.toThrow();
    await expect(readDecideTarget(client({ data: { tool_name: 1, workspace_id: WORKSPACE_ID }, error: null }).c, APPROVAL_ID)).rejects.toThrow();
    await expect(readDecideTarget(client({ data: { tool_name: CREDENTIAL_VEND_TOOL }, error: null }).c, APPROVAL_ID)).rejects.toThrow();
  });
});

// #11637 PR-3b2 review (nextjs P3-1, typescript P3-7): the call sites pass a typed Supabase client to one adapter instead of
// an `as unknown as` cast, so the narrowed approval RPC client (no `from`) no longer compiles there.
describe("decideTargetReader (the typed adapter both decide surfaces use)", () => {
  it("reads through the client it was given", async () => {
    const answer = { data: { tool_name: CREDENTIAL_VEND_TOOL, workspace_id: WORKSPACE_ID }, error: null };
    const c = { from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => answer }) }) }) } as unknown as SupabaseClient;
    await expect(decideTargetReader(c)(APPROVAL_ID)).resolves.toEqual({ toolName: CREDENTIAL_VEND_TOOL, workspaceId: WORKSPACE_ID });
  });

  it("refuses the narrowed approval RPC client at compile time", () => {
    const rpcOnly = toApprovalRpcClient({ rpc: async () => ({ data: null, error: null }) } as never);
    // @ts-expect-error the RPC client has no `from`: the pre-read must run on the raw user-context client.
    expect(typeof decideTargetReader(rpcOnly)).toBe("function");
  });
});

// Review nextjs N-1: a service-role client has the same TS type as the tenant client in ws-handler.ts, so the compiler cannot
// refuse `decideTargetReader(createServiceClient())`. The two call sites are pinned by their text instead (comments stripped,
// anchored on the call form): the WebSocket decide passes the tenant client it got from `tenantFor` (the user's fresh tenant
// JWT), and the route passes the cookie-session client from `@/lib/supabase/server`'s `createClient`.
describe("decideTargetReader call sites (review nextjs N-1)", () => {
  const APP = join(__dirname, "..", "..");
  const code = (file: string) =>
    readFileSync(join(APP, file), "utf8")
      .replace(/\/\*[\s\S]*?\*\//g, "")
      .replace(/^\s*\/\/.*$/gm, "");
  const calls = (src: string) => [...src.matchAll(/\bdecideTargetReader\(([^()]*)\)/g)].map((m) => m[1]!.trim());

  it("ws-handler.ts: one call, on the tenant client tenantFor returned", () => {
    const src = code("server/ws-handler.ts");
    expect(calls(src)).toEqual(["tenantDecide"]);
    expect(src.match(/\bconst tenantDecide = await tenantFor\(userId, "approval-decide"\);/g)).toHaveLength(1);
    expect(src.match(/\btenantDecide\s*=/g)).toHaveLength(1);
    expect(src).toMatch(/async function tenantFor\([^)]*\)[^{]*\{\s*try \{\s*return await getFreshTenantClient\(userId\);/);
  });

  it("the decide route: one call, on the cookie-session client from @/lib/supabase/server", () => {
    const src = code("app/api/approvals/[id]/decide/route.ts");
    expect(calls(src)).toEqual(["supabase"]);
    expect(src.match(/\bconst supabase = await createClient\(\);/g)).toHaveLength(1);
    expect(src.match(/\bsupabase\s*=/g)).toHaveLength(1);
    expect(src).toMatch(/^import \{ createClient \} from "@\/lib\/supabase\/server";$/m);
    expect(src).not.toMatch(/createServiceClient|service-role|SERVICE_ROLE/);
  });

  it("instrument control: a service-role client at either call site is red", () => {
    expect(calls("x(decideTargetReader(createServiceClient()))")).not.toEqual(["tenantDecide"]);
    expect(calls("decideTargetReader(supabase)")).not.toEqual(["tenantDecide"]);
    expect(calls("decideTargetReader(serviceClient)")).not.toEqual(["supabase"]);
  });
});
