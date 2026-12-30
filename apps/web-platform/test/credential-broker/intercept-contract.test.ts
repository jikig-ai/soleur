// #11637 PR-3b1 (F67, F84, F92, F95, F98; AC-B18, AC-B19): the adapter contract is types only, and no verdict can carry a
// token, a header value to inject or a modified body.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, expectTypeOf, it } from "vitest";

import * as contract from "@/server/credential-broker/intercept-contract";
import type {
  BrokerReply,
  BrokerVerdict,
  CarrierCapabilities,
  InjectClass,
  InterceptDeps,
  InterceptedBody,
  InterceptedRequest,
  Interceptor,
  InterceptSession,
} from "@/server/credential-broker/intercept-contract";
import type { VendCreateOutcome, VendCreateRequest } from "@/server/credential-broker/vend-create";
import type { VendBinding, VendDeps } from "@/server/credential-broker/vend-decision";
import type { VendReason, VendSubreason } from "@/server/credential-broker/vend-audit-keys";
import { parseSource } from "../approval/source-scan";
import ts from "typescript";

const FILE = join(__dirname, "..", "..", "server", "credential-broker", "intercept-contract.ts");
const SRC = readFileSync(FILE, "utf8");

type Variant<O extends BrokerVerdict["outcome"]> = Extract<BrokerVerdict, { outcome: O }>;

describe("intercept-contract.ts", () => {
  it("has no runtime exports", () => {
    expect(Object.keys(contract)).toEqual([]);
  });

  it("imports only types, only from server/credential-broker", () => {
    const sf = parseSource(SRC, "intercept-contract.ts");
    const imports = sf.statements.filter(ts.isImportDeclaration);
    expect(imports.length).toBeGreaterThan(0);
    for (const i of imports) {
      expect(i.importClause?.isTypeOnly).toBe(true);
      expect((i.moduleSpecifier as ts.StringLiteral).text).toMatch(/^\.\/[a-z-]+$/);
    }
    expect(sf.statements.some((s) => ts.isExportDeclaration(s) && !s.isTypeOnly)).toBe(false);
  });

  it("states the four adapter obligations as TSDoc", () => {
    for (const n of [1, 2, 3, 4]) expect(SRC).toContain(`Adapter obligation ${n}`);
    expect(SRC).toMatch(/complete[^\n]*honest/i);
    expect(SRC).toMatch(/memoiz/i);
    expect(SRC).toMatch(/Authorization/);
    expect(SRC).toMatch(/stripHeaders/);
  });
});

describe("contract shapes (type tests)", () => {
  it("CarrierCapabilities, the request and the session", () => {
    expectTypeOf<keyof CarrierCapabilities>().toEqualTypeOf<"connect" | "sni" | "duplicateHeaders">();
    expectTypeOf<InterceptedRequest["host"]>().toEqualTypeOf<string>();
    expectTypeOf<InterceptedRequest["connectTarget"]>().toEqualTypeOf<string | null>();
    expectTypeOf<InterceptedRequest["sni"]>().toEqualTypeOf<string | null>();
    expectTypeOf<InterceptedRequest["headers"]>().toEqualTypeOf<ReadonlyArray<readonly [string, string]>>();
    expectTypeOf<InterceptedRequest["body"]>().toEqualTypeOf<() => Promise<InterceptedBody>>();
    expectTypeOf<keyof InterceptedBody>().toEqualTypeOf<"bytes" | "complete">();
    expectTypeOf<keyof InterceptedRequest>().toEqualTypeOf<"method" | "host" | "connectTarget" | "sni" | "requestTarget" | "headers" | "body">();
    expectTypeOf<InterceptSession["binding"]>().toEqualTypeOf<VendBinding>();
    expectTypeOf<InterceptSession["repositories"]>().toEqualTypeOf<readonly string[]>();
    expectTypeOf<InterceptSession["repositoryIds"]>().toEqualTypeOf<readonly number[]>();
    // #14893: required, so a session built without it does not compile; null means unknown and refuses every push.
    expectTypeOf<InterceptSession["defaultBranch"]>().toEqualTypeOf<string | null>();
    expectTypeOf<InterceptSession["credentialStandIn"]>().toEqualTypeOf<string | undefined>();
  });

  it("no verdict variant has a field that can hold a token or a header value, and only a GraphQL read holds a body (AC-B19, #14892)", () => {
    expectTypeOf<keyof Variant<"passthrough">>().toEqualTypeOf<"outcome">();
    type Inject = Variant<"inject">;
    type Graphql = Extract<Inject, { class: "graphql" }>;
    expectTypeOf<keyof Exclude<Inject, Graphql>>().toEqualTypeOf<"outcome" | "class" | "approvalId" | "stripHeaders">();
    expectTypeOf<keyof Graphql>().toEqualTypeOf<"outcome" | "class" | "approvalId" | "stripHeaders" | "body">();
    expectTypeOf<Graphql["body"]>().toEqualTypeOf<Uint8Array>();
    expectTypeOf<Graphql["approvalId"]>().toEqualTypeOf<null>();
    // PR-3e (CTO E1): a forward says which headers go, and nothing that could be read as a credential's class or approval.
    expectTypeOf<keyof Variant<"forward">>().toEqualTypeOf<"outcome" | "stripHeaders">();
    expectTypeOf<Variant<"forward">["stripHeaders"]>().toEqualTypeOf<readonly string[]>();
    expectTypeOf<BrokerVerdict["outcome"]>().toEqualTypeOf<"passthrough" | "forward" | "inject" | "deny" | "pending">();
    expectTypeOf<keyof Variant<"deny">>().toEqualTypeOf<"outcome" | "reason" | "subreason" | "reply">();
    expectTypeOf<keyof Variant<"pending">>().toEqualTypeOf<"outcome" | "reason" | "approvalId" | "reply">();
    expectTypeOf<Variant<"inject">["class"]>().toEqualTypeOf<InjectClass>();
    expectTypeOf<InjectClass>().toEqualTypeOf<"read" | "push-discovery" | "git-push" | "rest" | "graphql">();
    expectTypeOf<Variant<"inject">["stripHeaders"]>().toEqualTypeOf<readonly string[]>();
    expectTypeOf<keyof BrokerReply>().toEqualTypeOf<"status" | "contentType" | "body">();
    // CTO R1: a text or JSON reply is a string; a git-protocol reply on the two git POST legs is bytes.
    expectTypeOf<BrokerReply["contentType"]>().toEqualTypeOf<
      "text/plain" | "application/json" | "application/vnd.git-lfs+json" | "application/x-git-receive-pack-result" | "application/x-git-upload-pack-result"
    >();
    expectTypeOf<Extract<BrokerReply, { body: string }>["contentType"]>().toEqualTypeOf<"text/plain" | "application/json" | "application/vnd.git-lfs+json">();
    expectTypeOf<Extract<BrokerReply, { body: Uint8Array }>["contentType"]>().toEqualTypeOf<
      "application/x-git-receive-pack-result" | "application/x-git-upload-pack-result"
    >();
    // CTO R4: a refusal's subreason is the audit's closed set.
    expectTypeOf<Variant<"deny">["subreason"]>().toEqualTypeOf<VendSubreason | undefined>();
  });

  it("deny never carries pending or no-approval (F92), nor chain-dead (PR-3b2: the core never decides it); pending carries only those; pending has no notify", () => {
    expectTypeOf<Variant<"deny">["reason"]>().toEqualTypeOf<Exclude<VendReason, "pending" | "no-approval" | "chain-dead">>();
    expectTypeOf<Variant<"pending">["reason"]>().toEqualTypeOf<"no-approval" | "pending">();
    expectTypeOf<Variant<"pending">>().not.toHaveProperty("notify");
  });

  it("InterceptDeps extends VendDeps with web access and the vend create", () => {
    expectTypeOf<InterceptDeps>().toExtend<VendDeps>();
    expectTypeOf<InterceptDeps["readWebAccess"]>().toEqualTypeOf<() => Promise<boolean>>();
    expectTypeOf<InterceptDeps["createVend"]>().toEqualTypeOf<(p: VendCreateRequest) => Promise<VendCreateOutcome>>();
    expectTypeOf<Interceptor["decide"]>().toEqualTypeOf<(req: InterceptedRequest) => Promise<BrokerVerdict>>();
  });
});
