/**
 * #11637 PR-3c Phase 2 (AC-C1, AC-L10, CTO T2, Guard 1):
 * Unit tests for `server/credential-broker/b1-store.ts` (`readB1Admission` + `B1_ADMIT_DEADLINE_MS` + AST anti-stub pin).
 * Synthesized UUIDs and fixtures only.
 */
import { readFileSync } from "node:fs";
import { join } from "node:path";
import ts from "typescript";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import type { ApprovalRpcClient, RpcResult } from "@/server/approval/service";
import {
  B1_ADMIT_DEADLINE_MS,
  B1_REFUSAL_CONDITIONS,
  readB1Admission,
  type B1AdmissionQuery,
} from "@/server/credential-broker/b1-store";

const APP = join(__dirname, "..", "..");
const STORE_FILE = "server/credential-broker/b1-store.ts";

const WS = "22222222-2222-4222-8222-222222222222";
const USER = "33333333-3333-4333-8333-333333333333";

const query = (over: Partial<B1AdmissionQuery> = {}): B1AdmissionQuery => ({
  workspaceId: WS,
  requesterUserId: USER,
  repositories: ["acme/widgets"],
  expectedNoticeVersion: "b11-v1",
  ...over,
});

function makeClient(impl: (fn: string, args?: Record<string, unknown>) => Promise<RpcResult>): {
  client: ApprovalRpcClient;
  calls: Array<{ fn: string; args: Record<string, unknown> | undefined }>;
} {
  const calls: Array<{ fn: string; args: Record<string, unknown> | undefined }> = [];
  const client: ApprovalRpcClient = {
    rpc(fn, args) {
      calls.push({ fn, args });
      return impl(fn, args);
    },
  };
  return { client, calls };
}

describe("readB1Admission (b1-store.ts)", () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it("exports the exact 7-member closed B1_REFUSAL_CONDITIONS and 3000 ms deadline", () => {
    expect(B1_ADMIT_DEADLINE_MS).toBe(3_000);
    expect(B1_REFUSAL_CONDITIONS).toEqual([
      "store-absent",
      "store-unreadable",
      "workspace-not-listed",
      "no-members",
      "non-personnel-member",
      "notice-missing",
      "repo-not-allowlisted",
    ]);
    expect(Object.isFrozen(B1_REFUSAL_CONDITIONS)).toBe(true);
  });

  it("calls check_credential_broker_b1_admission with exact 4 params and returns { admit: true } on strict boolean true", async () => {
    const { client, calls } = makeClient(async () => ({ data: { admit: true }, error: null }));
    const res = await readB1Admission(query(), client);
    expect(res).toEqual({ admit: true });
    expect(calls).toEqual([
      {
        fn: "check_credential_broker_b1_admission",
        args: {
          p_workspace_id: WS,
          p_requester_user_id: USER,
          p_repositories: ["acme/widgets"],
          p_expected_notice_version: "b11-v1",
        },
      },
    ]);
  });

  it.each([
    "workspace-not-listed",
    "no-members",
    "non-personnel-member",
    "notice-missing",
    "repo-not-allowlisted",
  ] as const)("maps known closed-set refusal condition %s cleanly", async (condition) => {
    const { client } = makeClient(async () => ({ data: { admit: false, condition }, error: null }));
    await expect(readB1Admission(query(), client)).resolves.toEqual({ admit: false, condition });
  });

  it.each(["42883", "42P01", "PGRST202"])("maps missing store/RPC error code %s to store-absent (never admits)", async (code) => {
    const { client } = makeClient(async () => ({
      data: null,
      error: { message: "function check_credential_broker_b1_admission does not exist", code },
    }));
    const res = await readB1Admission(query(), client);
    expect(res).toEqual({ admit: false, condition: "store-absent" });
    expect(JSON.stringify(res)).not.toContain("does not exist");
  });

  it.each(["57014", "08006", "42501", "PGRST301", undefined])("maps other RPC error code %s to store-unreadable", async (code) => {
    const { client } = makeClient(async () => ({
      data: null,
      error: { message: "secret internal pg detail user=alice repo=acme/secret", ...(code ? { code } : {}) },
    }));
    const res = await readB1Admission(query(), client);
    expect(res).toEqual({ admit: false, condition: "store-unreadable" });
    expect(JSON.stringify(res)).not.toContain("alice");
  });

  it("maps a thrown RPC call to store-unreadable", async () => {
    const { client } = makeClient(async () => {
      throw new Error("connection refused");
    });
    await expect(readB1Admission(query(), client)).resolves.toEqual({ admit: false, condition: "store-unreadable" });
  });

  it("maps a hung RPC exceeding B1_ADMIT_DEADLINE_MS (3000 ms) to store-unreadable", async () => {
    const { client } = makeClient(() => new Promise<RpcResult>(() => {}));
    const p = readB1Admission(query(), client);
    await vi.advanceTimersByTimeAsync(B1_ADMIT_DEADLINE_MS);
    await expect(p).resolves.toEqual({ admit: false, condition: "store-unreadable" });
  });

  it.each([
    null,
    undefined,
    true,
    "true",
    [],
    {},
    { admit: "true" },
    { admit: 1 },
    { admit: false },
    { admit: false, condition: "not-in-closed-set" },
    { admit: false, condition: 123 },
  ])("maps malformed/unknown RPC payload %j to store-unreadable", async (data) => {
    const { client } = makeClient(async () => ({ data, error: null }));
    await expect(readB1Admission(query(), client)).resolves.toEqual({ admit: false, condition: "store-unreadable" });
  });

  it.each([null, undefined, "oops", 42, []])(
    "maps malformed non-object RPC response %j to store-unreadable without throwing",
    async (rawRes) => {
      const { client } = makeClient(async () => rawRes as unknown as RpcResult);
      await expect(readB1Admission(query(), client)).resolves.toEqual({ admit: false, condition: "store-unreadable" });
    },
  );

  it("fails closed without RPC when workspaceId or requesterUserId is not a UUID", async () => {
    const { client, calls } = makeClient(async () => ({ data: { admit: true }, error: null }));
    await expect(readB1Admission(query({ workspaceId: "" }), client)).resolves.toEqual({ admit: false, condition: "workspace-not-listed" });
    await expect(readB1Admission(query({ requesterUserId: "not-a-uuid" }), client)).resolves.toEqual({ admit: false, condition: "no-members" });
    await expect(readB1Admission(query({ expectedNoticeVersion: "" }), client)).resolves.toEqual({ admit: false, condition: "notice-missing" });
    expect(calls).toHaveLength(0);
  });
});

describe("Guard 1 / AC-L10 anti-stub AST pin on b1-store.ts", () => {
  const src = readFileSync(join(APP, STORE_FILE), "utf8");

  function findEnvOrGlobalReads(text: string): string[] {
    const sf = ts.createSourceFile(STORE_FILE, text, ts.ScriptTarget.Latest, true);
    const hits: string[] = [];
    const visit = (n: ts.Node) => {
      if (ts.isPropertyAccessExpression(n)) {
        const full = n.getText(sf);
        if (/^(process\.env|process\.argv|globalThis\b)/.test(full)) hits.push(full);
      } else if (ts.isIdentifier(n) && n.text === "globalThis") {
        hits.push("globalThis");
      }
      ts.forEachChild(n, visit);
    };
    visit(sf);
    return hits;
  }

  function countAdmitTrueLiterals(text: string): number {
    const sf = ts.createSourceFile(STORE_FILE, text, ts.ScriptTarget.Latest, true);
    let count = 0;
    const visit = (n: ts.Node) => {
      if (
        ts.isObjectLiteralExpression(n) &&
        n.properties.some(
          (p) =>
            ts.isPropertyAssignment(p) &&
            ts.isIdentifier(p.name) &&
            p.name.text === "admit" &&
            p.initializer.kind === ts.SyntaxKind.TrueKeyword,
        )
      ) {
        count += 1;
      }
      ts.forEachChild(n, visit);
    };
    visit(sf);
    return count;
  }

  it("b1-store.ts reads no process.env, process.argv, or globalThis and has at most one gated { admit: true } literal", () => {
    expect(findEnvOrGlobalReads(src)).toEqual([]);
    expect(countAdmitTrueLiterals(src)).toBe(1);
    expect(src).toContain("check_credential_broker_b1_admission");
    expect(src).not.toMatch(/readFileSync|ALLOW_B1_STUB|__b1Stub/);
  });

  it("Guard 1 mutation row 1: planting a process.env or globalThis stub branch in b1-store.ts is detected", () => {
    const envStub = `${src}\nfunction bad() { if (process.env.ALLOW_B1_STUB) return { admit: true }; }\n`;
    expect(findEnvOrGlobalReads(envStub).length).toBeGreaterThan(0);
    expect(countAdmitTrueLiterals(envStub)).toBeGreaterThan(1);

    const globalStub = `${src}\nfunction bad2() { if ((globalThis as any).__b1Stub) return { admit: true }; }\n`;
    expect(findEnvOrGlobalReads(globalStub).length).toBeGreaterThan(0);
    expect(countAdmitTrueLiterals(globalStub)).toBeGreaterThan(1);
  });
});
