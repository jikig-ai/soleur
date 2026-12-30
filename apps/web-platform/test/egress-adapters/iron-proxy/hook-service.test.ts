// #11637 PR-3b2 (CTO 2026-12-11 Q1, Q3, Q7): the hook's two gRPC methods. The reply guard lets only CONTINUE or REJECT be
// encoded (iron-proxy's grpc.go reads any other action, an absent one included, as CONTINUE: measured, an empty reply forwards
// with the credential); TransformResponse is a constant CONTINUE; a CONNECT goes to the CONNECT gate, never the core; before
// the handshake and once dead, everything is refused. The encoder rows run through the vendored proto.
import { readFileSync } from "node:fs";
import { join } from "node:path";

import * as protoLoader from "@grpc/proto-loader";
import { describe, expect, it } from "vitest";

import { internalReply, VEND_BODY_CAP_BYTES } from "@/server/credential-broker/intercept";
import type { BrokerVerdict } from "@/server/credential-broker/intercept-contract";
import { createHookService, guardRequestReply, guardResponseReply, TRANSFORM_RESPONSE_CONTINUE, type HookServiceState } from "@/server/egress-adapters/iron-proxy/hook-service";
import { HOOK_GRPC_MAX_RECEIVE_BYTES, loadTransformService, TRANSFORM_PROTO_OPTIONS } from "@/server/egress-adapters/iron-proxy/proto";
import { TransformAction, type TransformRequestRequest, type TransformRequestResponse } from "@/server/egress-adapters/iron-proxy/types";
import { routerCredentialVerifier } from "@/server/egress-chain/protocol";

const PROTO_PATH = join(__dirname, "../../../server/egress-adapters/iron-proxy/transform.proto");
const SERVICE = loadTransformService(readFileSync(PROTO_PATH, "utf8"));
const ROUTER = "Basic cm91dGVyOnN5bnRoZXNpemVk";
const STAND_IN = "soleur-stand-in-synthesized";

const inner = (): TransformRequestRequest => ({
  context: { sni: "api.github.com", tunnel: { target: "api.github.com:443" } },
  request: { method: "POST", url: "/repos/acme/widgets/pulls", host: "api.github.com", headers: { "User-Agent": { values: ["gh"] } }, body: new Uint8Array([0x7b, 0x7d]) },
});
const connect = (auth = ROUTER): TransformRequestRequest => ({
  context: { sni: "api.github.com", tunnel: null },
  request: { method: "CONNECT", url: "//api.github.com:443", host: "api.github.com:443", headers: { "Proxy-Authorization": { values: [auth] } }, body: new Uint8Array(0) },
});
const INTERNAL_INNER = internalReply({ host: "api.github.com", method: "POST", requestTarget: "/repos/acme/widgets/pulls" });
const isInternalReject = (res: TransformRequestResponse, reply = INTERNAL_INNER) =>
  res.action === TransformAction.TRANSFORM_ACTION_REJECT && Buffer.from(res.response?.body ?? []).toString("utf8") === reply.body && res.response?.status_code === reply.status;

function service(over: Partial<HookServiceState> = {}, decide: () => Promise<BrokerVerdict> = async () => ({ outcome: "inject", class: "read", approvalId: null, stripHeaders: [] })) {
  const faults: string[] = [];
  const calls = { decide: 0 };
  const state: HookServiceState = {
    interceptor: {
      decide: () => {
        calls.decide++;
        return decide();
      },
    },
    credentialStandIn: STAND_IN,
    routerVerifier: Buffer.from(routerCredentialVerifier(ROUTER), "hex"),
    dead: false,
    ...over,
  };
  return { svc: createHookService(() => state, (op) => faults.push(op)), faults, calls, state };
}

/** What iron-proxy receives: the reply encoded by the hook's proto and decoded by the injector's. */
const onWire = (res: TransformRequestResponse) => SERVICE.TransformRequest.responseDeserialize(SERVICE.TransformRequest.responseSerialize(res));

describe("Q1: the reply guard (only CONTINUE or REJECT is ever encoded)", () => {
  it.each([
    ["UNSPECIFIED (0)", { action: 0 }],
    ["an unknown action (7)", { action: 7 }],
    ["an absent action (proto3 encodes it as 0)", {}],
    ["null", null],
  ])("%s -> REJECT internal and fault{op: reply-guard}, through the encoder", (_n, res) => {
    const faults: string[] = [];
    const guarded = guardRequestReply(res as TransformRequestResponse, inner(), "request", (op) => faults.push(op));
    const wire = onWire(guarded);
    expect(wire.action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
    expect(isInternalReject(wire)).toBe(true);
    expect(faults).toEqual(["reply-guard"]);
  });

  it("the encoder really would carry 0 and 7 unguarded (the rows above are not vacuous)", () => {
    expect(onWire({ action: 7 } as unknown as TransformRequestResponse).action).toBe(7);
    expect(onWire({} as TransformRequestResponse).action).toBe(TransformAction.TRANSFORM_ACTION_UNSPECIFIED);
  });

  it("must-PASS: CONTINUE and REJECT pass unchanged, with no fault", () => {
    const faults: string[] = [];
    const cont: TransformRequestResponse = { action: TransformAction.TRANSFORM_ACTION_CONTINUE, modified_request: { headers: { Accept: { values: ["*/*"] } }, body: inner().request!.body } };
    const rej = { action: TransformAction.TRANSFORM_ACTION_REJECT, response: { status_code: 403 } } as TransformRequestResponse;
    expect(guardRequestReply(cont, inner(), "request", (op) => faults.push(op))).toBe(cont);
    expect(guardRequestReply(rej, inner(), "request", (op) => faults.push(op))).toBe(rej);
    expect(faults).toEqual([]);
  });

  // PR-3e (CTO E7): iron-proxy forwards the request it holds when there is no `modified_request`, and that request's headers
  // when the modified map is empty. Either would forward what the hook did not write.
  it.each([
    ["no modified_request", {}],
    ["a modified_request with no header map", { modified_request: {} }],
    ["an empty header map", { modified_request: { headers: {} } }],
    ["header keys with no value", { modified_request: { headers: { Accept: { values: [] }, Host: {} } } }],
  ])("a CONTINUE for a request with %s -> REJECT internal and fault{op: reply-guard}", (_n, extra) => {
    const faults: string[] = [];
    const res = guardRequestReply({ action: TransformAction.TRANSFORM_ACTION_CONTINUE, ...extra }, inner(), "request", (op) => faults.push(op));
    expect(isInternalReject(res)).toBe(true);
    expect(faults).toEqual(["reply-guard"]);
  });

  // #14892 PR 4, Guard 2: the last look before the reply is encoded.
  describe("the body of a GraphQL read", () => {
    const text = (s: string) => new TextEncoder().encode(s);
    const NEW = text('{"query":"{ synthesized }"}');
    const cont = (over: Partial<NonNullable<TransformRequestResponse["modified_request"]>> = {}): TransformRequestResponse => ({
      action: TransformAction.TRANSFORM_ACTION_CONTINUE,
      modified_request: { host: "api.github.com", url: "/graphql", headers: { Accept: { values: ["*/*"] } }, body: text('{"query":"{ synthesized }"}'), ...over },
    });
    const guard = (res: TransformRequestResponse, body: Uint8Array | null) => {
      const faults: string[] = [];
      // Without a verdict's body the reply repeats what came in, so only the address can make these rows red.
      const m = inner();
      const msg = body === null ? { ...m, request: { ...m.request, body: res.modified_request?.body } } : m;
      return { res: guardRequestReply(res, msg, "request", (op) => faults.push(op), body), faults };
    };

    it("passes when it is the verdict's, byte for byte", () => {
      const res = cont();
      expect(guard(res, NEW)).toEqual({ res, faults: [] });
    });

    it("a REST request passes with the body it came with", () => {
      const res = cont({ url: "/repos/acme/widgets/pulls" });
      expect(guard(res, null)).toEqual({ res, faults: [] });
    });

    it.each<[string, TransformRequestResponse, Uint8Array | null]>([
      ["the client's bytes", cont({ body: text('{"query":"{ viewer { login } }"}') }), NEW],
      ["one byte more", cont({ body: text('{"query":"{ synthesized }"} ') }), NEW],
      ["no body", cont({ body: undefined }), NEW],
      ["a GraphQL request without the verdict's body", cont(), null],
      ["the same with a query in the address", cont({ url: "/graphql?x=1" }), null],
      ["the same in another spelling", cont({ url: "/%67raphQL/" }), null],
      ["the same with an escaped blank after the word", cont({ url: "/graphql%20" }), null],
      ["the same on another spelling of the host", cont({ host: "api.github.com:0443" }), null],
      ["the same at an address that can't be read", cont({ url: "//graphql" }), null],
      ["an empty verdict body", cont({ body: new Uint8Array(0) }), new Uint8Array(0)],
      ["a verdict body on a REST address", cont({ url: "/repos/acme/widgets/pulls" }), NEW],
      ["a verdict body on another spelling", cont({ url: "/graphql?" }), NEW],
      ["a verdict body on another host", cont({ host: "github.com" }), NEW],
    ])("%s -> REJECT internal and fault{op: reply-guard}", (_what, res, body) => {
      const guarded = guard(res, body);
      expect(isInternalReject(guarded.res)).toBe(true);
      expect(guarded.faults).toEqual(["reply-guard"]);
    });

    it("the service hands the verdict's body to the guard", async () => {
      const verdict: BrokerVerdict = { outcome: "inject", class: "graphql", approvalId: null, stripHeaders: [], body: NEW };
      const { svc, faults } = service({}, async () => verdict);
      const m = inner();
      const res = await svc.transformRequest({ ...m, request: { ...m.request, url: "/graphql" } });
      expect(res.modified_request?.body).toEqual(NEW);
      // The same verdict on a REST address never goes on.
      expect(isInternalReject(await svc.transformRequest(m))).toBe(true);
      expect(faults).toEqual(["reply-guard"]);
    });
  });

  // #14436 (CTO ruling 4, third round): the injector sends the unread rest of a long body when a reply carries none, so what goes on
  // is what the hook read, and never a body over the cap.
  describe("the body of any other request", () => {
    const bytes = (n: number, fill = 0x61) => new Uint8Array(n).fill(fill);
    const guard = (came: Uint8Array | undefined, goes: Uint8Array | undefined, graphqlBody: Uint8Array | null = null) => {
      const faults: string[] = [];
      const m = inner();
      const res: TransformRequestResponse = {
        action: TransformAction.TRANSFORM_ACTION_CONTINUE,
        modified_request: { host: "api.github.com", url: graphqlBody ? "/graphql" : "/repos/acme/widgets/pulls", headers: { Accept: { values: ["*/*"] } }, body: goes },
      };
      return { passed: guardRequestReply(res, { ...m, request: { ...m.request, body: came } }, "request", (op) => faults.push(op), graphqlBody) === res, faults };
    };

    it.each<[string, Uint8Array | undefined, Uint8Array | undefined]>([
      ["the same bytes", bytes(10), bytes(10)],
      ["exactly the cap", bytes(VEND_BODY_CAP_BYTES), bytes(VEND_BODY_CAP_BYTES)],
      ["empty and empty", bytes(0), bytes(0)],
      ["empty and missing", bytes(0), undefined],
      ["missing and empty", undefined, bytes(0)],
    ])("passes: %s", (_n, came, goes) => {
      expect(guard(came, goes)).toEqual({ passed: true, faults: [] });
    });

    it.each<[string, Uint8Array | undefined, Uint8Array | undefined, Uint8Array | null]>([
      ["a reply without the body", bytes(10), undefined, null],
      ["a reply with an empty one", bytes(10), bytes(0), null],
      ["a reply cut by one byte", bytes(10), bytes(9), null],
      ["other bytes of the same length", bytes(10), bytes(10, 0x62), null],
      ["a body where none came", bytes(0), bytes(1), null],
      ["one byte over the cap, repeated whole", bytes(VEND_BODY_CAP_BYTES + 1), bytes(VEND_BODY_CAP_BYTES + 1), null],
      ["one byte over the cap, under a GraphQL verdict", bytes(VEND_BODY_CAP_BYTES + 1), bytes(10), bytes(10)],
    ])("%s -> REJECT internal and fault{op: reply-guard}", (_n, came, goes, graphqlBody) => {
      expect(guard(came, goes, graphqlBody)).toEqual({ passed: false, faults: ["reply-guard"] });
    });

    it("the service holds every reply to it, whatever the core said", async () => {
      const { svc, faults } = service();
      const m = inner();
      const res = await svc.transformRequest({ ...m, request: { ...m.request, body: bytes(VEND_BODY_CAP_BYTES + 1) } });
      expect(isInternalReject(res)).toBe(true);
      expect(faults).toEqual(["reply-guard"]);
    });
  });

  it("only the CONNECT the gate admitted may CONTINUE bare: a message that calls itself CONNECT is held to the same rule", () => {
    const bare: TransformRequestResponse = { action: TransformAction.TRANSFORM_ACTION_CONTINUE };
    const faults: string[] = [];
    expect(guardRequestReply(bare, connect(), "admitted-connect", (op) => faults.push(op))).toBe(bare);
    expect(faults).toEqual([]);
    expect(guardRequestReply(bare, connect(), "request", (op) => faults.push(op)).action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
    expect(faults).toEqual(["reply-guard"]);
  });

  it("the stand-in the service writes is the hook state's", async () => {
    const { svc } = service();
    const res = await svc.transformRequest(inner());
    expect(res.modified_request?.headers).toEqual({ "User-Agent": { values: ["gh"] }, Authorization: { values: [`token ${STAND_IN}`] } });
  });

  it("no stand-in in the hook state -> every request is refused, with no decide() call", async () => {
    const { svc, calls } = service({ credentialStandIn: null });
    expect(isInternalReject(await svc.transformRequest(inner()))).toBe(true);
    expect(calls.decide).toBe(0);
  });

  it("the response leg: anything but CONTINUE or REJECT becomes REJECT", () => {
    const faults: string[] = [];
    expect(guardResponseReply({ action: 0 } as never, (op) => faults.push(op)).action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
    expect(guardResponseReply(null, (op) => faults.push(op)).action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
    expect(faults).toEqual(["reply-guard", "reply-guard"]);
  });

  it("the service's request path goes through the guard: a decide() that yields a CONTINUE-less inject still encodes 1 or 2", async () => {
    const { svc } = service({}, async () => ({ outcome: "nope" }) as unknown as BrokerVerdict);
    const res = await svc.transformRequest(inner());
    expect([TransformAction.TRANSFORM_ACTION_CONTINUE, TransformAction.TRANSFORM_ACTION_REJECT]).toContain(onWire(res).action);
  });
});

describe("Q7: TransformResponse is a constant CONTINUE", () => {
  it("CONTINUE, no modified_response, frozen, no channel request and no decide()", () => {
    const { svc, faults, calls } = service();
    const res = svc.transformResponse();
    expect(res).toEqual({ action: TransformAction.TRANSFORM_ACTION_CONTINUE });
    expect(res).not.toHaveProperty("modified_response");
    expect(Object.isFrozen(TRANSFORM_RESPONSE_CONTINUE)).toBe(true);
    expect(calls.decide).toBe(0);
    expect(faults).toEqual([]);
    const wire = SERVICE.TransformResponse.responseDeserialize(SERVICE.TransformResponse.responseSerialize(res));
    expect(wire.action).toBe(TransformAction.TRANSFORM_ACTION_CONTINUE);
    expect(wire.modified_response).toBeNull();
  });
});

describe("Q3: a CONNECT goes to the gate, never the core", () => {
  it("the router credential -> CONTINUE, with no decide() call", async () => {
    const { svc, calls, faults } = service();
    expect((await svc.transformRequest(connect())).action).toBe(TransformAction.TRANSFORM_ACTION_CONTINUE);
    expect(calls.decide).toBe(0);
    expect(faults).toEqual([]);
  });
  it("any other credential -> REJECT internal and fault{op: connect-refused}, with no decide() call", async () => {
    const { svc, calls, faults } = service();
    const res = await svc.transformRequest(connect("Basic dXBzdHJlYW06eA=="));
    expect(res.action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
    expect(res.response?.status_code).toBe(403);
    expect(calls.decide).toBe(0);
    expect(faults).toEqual(["connect-refused"]);
  });
  it("before the handshake (no verifier, no interceptor) every CONNECT and every request is refused", async () => {
    const { svc } = service({ interceptor: null, routerVerifier: null });
    expect((await svc.transformRequest(connect())).action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
    expect(isInternalReject(await svc.transformRequest(inner()))).toBe(true);
  });
});

describe("dead: once the injector is gone or the channel failed, everything is refused", () => {
  it("a valid CONNECT and an inner request are both refused, with no decide()", async () => {
    const { svc, calls } = service({ dead: true });
    expect((await svc.transformRequest(connect())).action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
    expect(isInternalReject(await svc.transformRequest(inner()))).toBe(true);
    expect(calls.decide).toBe(0);
  });
  it("a state() that throws is a refusal with fault{op: handler-catch}", async () => {
    const faults: string[] = [];
    const svc = createHookService(() => {
      throw new Error("x");
    }, (op) => faults.push(op));
    expect(isInternalReject(await svc.transformRequest(inner()))).toBe(true);
    expect(faults).toEqual(["handler-catch"]);
  });
  it("the inner request reaches the handler with the fault sink (F103)", async () => {
    const { svc, faults } = service({}, () => Promise.reject(new Error("boom")));
    expect(isInternalReject(await svc.transformRequest(inner()))).toBe(true);
    expect(faults).toEqual(["handler-catch"]);
  });
});

describe("the embedded proto (proto.ts)", () => {
  it("loads from text with the same decode as loadSync from the file (the harness's options)", () => {
    const fromFile = (protoLoader.loadSync(PROTO_PATH, { ...TRANSFORM_PROTO_OPTIONS })["transform.v1.TransformService"] as protoLoader.ServiceDefinition).TransformRequest;
    const msg = inner();
    const a = SERVICE.TransformRequest.requestSerialize(msg);
    const b = fromFile.requestSerialize(msg);
    expect(Buffer.compare(a, b)).toBe(0);
    expect(SERVICE.TransformRequest.requestDeserialize(a)).toEqual(fromFile.requestDeserialize(b));
    expect(SERVICE.TransformRequest.path).toBe("/transform.v1.TransformService/TransformRequest");
    expect(SERVICE.TransformResponse.path).toBe("/transform.v1.TransformService/TransformResponse");
  });
  it("F71: the hook's receive limit is set explicitly and holds a cap + 1 body with headroom, above grpc-js's 4 MiB default", () => {
    expect(HOOK_GRPC_MAX_RECEIVE_BYTES).toBeGreaterThan(VEND_BODY_CAP_BYTES + 1 + 64 * 1024);
    expect(HOOK_GRPC_MAX_RECEIVE_BYTES).toBeGreaterThan(4 * 1024 * 1024);
    const main = readFileSync(join(__dirname, "../../../server/egress-adapters/iron-proxy/main.ts"), "utf8");
    expect(main).toMatch(/"grpc\.max_receive_message_length":\s*HOOK_GRPC_MAX_RECEIVE_BYTES/);
  });
});

describe("main.ts source guarantees (R10, R20, Q6, Guard 5 row 4b)", () => {
  const main = readFileSync(join(__dirname, "../../../server/egress-adapters/iron-proxy/main.ts"), "utf8");
  const code = main.replace(/\/\*[\s\S]*?\*\//g, "").replace(/^\s*\/\/.*$/gm, "");
  it("spawns the injector by the absolute constant /app/bin/egress-injector only", () => {
    expect(code).toMatch(/const EGRESS_INJECTOR_PATH = "\/app\/bin\/egress-injector";/);
    const spawns = [...code.matchAll(/\bspawn\(([^,]+),/g)].map((m) => m[1].trim());
    expect(spawns).toEqual(["EGRESS_INJECTOR_PATH"]);
    expect(code).not.toMatch(/spawn\(\s*["'`]egress-injector|execFile|exec\(/);
  });
  it("gives the injector a fixed environment with no proxy variable (Q6) and reads no environment itself", () => {
    expect(code).toMatch(/env:\s*\{\s*\.\.\.INJECTOR_ENV\s*\}/);
    expect(code).not.toMatch(/process\s*\.\s*env|process\s*\[\s*["'`]env/);
    expect(code).not.toMatch(/\b(?:HTTPS?|ALL|NO)_PROXY\b/i);
  });
  it("is a process-group leader killer with a ppid watchdog against the start value (R10, R21) and an uncaught fault (R16)", () => {
    expect(code).toMatch(/const startPpid = process\.ppid;/);
    expect(code).toMatch(/process\.ppid !== startPpid/);
    expect(code).toMatch(/process\.kill\(-process\.pid, "SIGKILL"\)/);
    expect(code).toMatch(/process\.on\("uncaughtException"[\s\S]*?faultSync\("uncaught"\)/);
    expect(code).toMatch(/process\.on\("unhandledRejection"[\s\S]*?faultSync\("uncaught"\)/);
  });
  it("registers TransformResponse as the service's constant answer and routes TransformRequest through the service", () => {
    expect(code).toMatch(/TransformResponse:[\s\S]*?service\.transformResponse\(\)/);
    expect(code).toMatch(/TransformRequest:[\s\S]*?service\.transformRequest\(call\.request\)/);
    // One answer each, the service's, and one error: any other call of `cb` would go out past the reply guard.
    expect(code.match(/\bcb\((?:null, (?:res|service\.transformResponse\(\))|\{ code: grpc\.status\.INTERNAL \})\)/g)).toHaveLength(3);
    expect(code.match(/\bcb\(/g)).toHaveLength(3);
  });
  // A3 / review O-N4: the injector's exit code and signal reach the fault frame. The constant injector path cannot be pointed
  // at a test binary, so the relay is pinned in source; channel-client.test pins the closed-set filter `fault()` applies.
  it("relays the injector's exit code and signal into the injector-exit fault (A3)", () => {
    expect(code).toMatch(/child\.on\(\s*"exit",\s*\(\s*code\b[^,)]*,\s*signal\b[^)]*\)\s*=>\s*markInjectorGone\(\s*"injector-exit",\s*\{\s*code,\s*signal\s*\}\s*\)\s*\)/);
    expect(code).toMatch(/const markInjectorGone = \(op: HookFaultOp, exit\?: InjectorExit\)[\s\S]*?channel\.fault\(op, exit\);/);
  });
  // #14893: the core judges with the session exactly as it arrived; a `defaultBranch` written here would replace the real one.
  it("hands the interceptor the handshake's own session, unchanged", () => {
    expect([...code.matchAll(/\bcreateInterceptor\(([^;]*)\);/g)].map((m) => m[1])).toEqual([
      "channel.deps(handshake), handshake.session, IRON_PROXY_CAPABILITIES",
    ]);
    // Nothing changes it on the way: every mention of the handshake, in order.
    expect([...code.matchAll(/^.*\bhandshake\b.*$/gm)].map((m) => m[0].trim())).toEqual([
      "const handshake = await channel.handshake;",
      "state.interceptor = createInterceptor(channel.deps(handshake), handshake.session, IRON_PROXY_CAPABILITIES);",
      "state.credentialStandIn = handshake.session.credentialStandIn;",
      'state.routerVerifier = Buffer.from(handshake.routerVerifier, "hex");',
    ]);
    expect(code.match(/state\.interceptor\s*=[^=]/g)).toHaveLength(1);
    expect(code).not.toMatch(/defaultBranch/);
  });
  it("the injector is spawned only after the handshake and the server bind (refuse-all before the verifier)", () => {
    const iHandshake = code.indexOf("await channel.handshake");
    const iBind = code.indexOf("server.bindAsync(");
    const iSpawn = code.indexOf("spawn(EGRESS_INJECTOR_PATH");
    expect(iHandshake).toBeGreaterThan(-1);
    expect(iHandshake).toBeLessThan(iBind);
    expect(iBind).toBeLessThan(iSpawn);
  });
});
