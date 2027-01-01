/**
 * The iron-proxy harness of the conformance table (#11637 PR-3b1; CTO F67, F84, F88, F98, F103; plan item 4, task 5.3). Each
 * `RequestSpec` goes the way iron-proxy carries it:
 *
 *   1. `route()` on the CONNECT target. `forwarder` -> the forwarder streams the request unchanged to the upstream: no hook
 *      call, no credential stage, no `body()` (row 6). The router is the adapter's own `route.ts`; a missing CONNECT target routes to the injector (F105).
 *   2. `injector` -> a `TransformRequestRequest` built as iron-proxy's wire would carry it: the header map (one key per name as
 *      sent, every value in order), `request.host`, `request.url` (the request-target), `context.tunnel.target` (the CONNECT
 *      target; no tunnel when there is none), `context.sni` (`""` when none), the body bytes. A spec's `emptyHeaderNames` become
 *      keys with no values (row 12k). The `Host` header stays in the map as the row sends it (iron-proxy itself never puts it
 *      there, Phase 1.5 Q5; the adapter's G8 synthesis then fires only on the rows with no Host header), so no existing row's
 *      verdict moves. It is encoded and decoded through
 *      the vendored `transform.proto` with the PR-3b2 server's proto-loader options, so the adapter sees what proto3 delivers.
 *      The hook receives at most `VEND_BODY_CAP_BYTES + 1` (F71; the rest is sent on only if a hook lets the request through
 *      without returning a body, and ours refuses), which is the only way its wire says "incomplete": a spec
 *      with `complete: false` is carried to the hook as cap + 1 bytes, and a longer body gives the hook the first cap + 1 bytes too.
 *   3. `handleTransformRequest` over the REAL `createInterceptor(world.deps, world.session, IRON_PROXY_CAPABILITIES)`, wrapped
 *      with `withDecideFault` (row 31). The response is encoded and decoded through the proto too.
 *   4. CONTINUE -> iron-proxy forwards `modified_request` when set (with the ORIGINAL headers when its header map is empty,
 *      as measured; CTO Q2), else its original request, through `injectorSecrets` (the secrets transform, only after CONTINUE)
 *      and `fakeUpstream`. REJECT -> the client gets the response: nothing forwarded.
 *
 * The decoded message's `request.body` is a counting getter over the world's body source, whose second read returns the
 * row's `secondBody` (row 46): the adapter must read it once and forward exactly those bytes (F98).
 *
 * What the wire loses: a REJECT carries only status, content type and body (bytes: a git-protocol reply is pkt-lines, read
 * back as bytes; a text or JSON one as UTF-8); a CONTINUE carries no class or approval id. The
 * reply is read from the wire; outcome, reason, subreason, class and approval id from the verdict `decide()` resolved (a
 * recorder between the adapter and the interceptor). A REJECT with no deny/pending verdict behind it (a `decide()` that
 * rejected, a passthrough at the injector) is the adapter's internal refusal: `deny` / `internal`. The wire decides which:
 * a CONTINUE is reported `inject` when it carries the stand-in in `Authorization` and `forward` when it does not, whatever the
 * verdict was, so an adapter that CONTINUEs a refusal, or drops or keeps a credential against the verdict, is seen.
 *
 * It imports no row expectation: only the world, the core's public module, and the adapter.
 */
import path from "node:path";

import * as protoLoader from "@grpc/proto-loader";
import { parse as parseYaml } from "yaml";

import { createInterceptor, normalizeHost, VEND_BODY_CAP_BYTES, type BrokerReply, type BrokerVerdict, type Interceptor } from "@/server/credential-broker/intercept";
import { renderInjectorConfig } from "@/server/egress-chain";
import { handleTransformRequest, IRON_PROXY_CAPABILITIES } from "@/server/egress-adapters/iron-proxy/handler";
import { route } from "@/server/egress-adapters/iron-proxy/route";
import {
  TransformAction,
  type HeaderValues,
  type HttpRequest,
  type TransformRequestRequest,
  type TransformRequestResponse,
} from "@/server/egress-adapters/iron-proxy/types";

import { matchAnyPath } from "./path-match";
import {
  DECOY,
  fakeUpstream,
  holds,
  runScript,
  summarize,
  withDecideFault,
  type Carrier,
  type CarrierResult,
  type ForwardedRequest,
  type Harness,
  type RequestSpec,
  type World,
} from "./world";

// ---------------------------------------------------------------------------------------------------------------------------
// The wire: the vendored proto, decoded as the PR-3b2 gRPC server will decode it (types.ts's options)
// ---------------------------------------------------------------------------------------------------------------------------

const PROTO = path.join(path.dirname(new URL(import.meta.url).pathname), "..", "..", "..", "server", "egress-adapters", "iron-proxy", "transform.proto");
const METHOD = (() => {
  const pkg = protoLoader.loadSync(PROTO, { keepCase: true, enums: Number, longs: String, defaults: true });
  const service = pkg["transform.v1.TransformService"] as protoLoader.ServiceDefinition;
  return service.TransformRequest as protoLoader.MethodDefinition<TransformRequestRequest, TransformRequestResponse>;
})();

/** One request through the wire: encoded by the sender, decoded by the hook server. */
const overWire = (msg: TransformRequestRequest): TransformRequestRequest => METHOD.requestDeserialize(METHOD.requestSerialize(msg));
/** The hook's answer back to iron-proxy. */
const answerOverWire = (res: TransformRequestResponse): TransformRequestResponse => METHOD.responseDeserialize(METHOD.responseSerialize(res));

/** The header list as iron-proxy's map carries it: one key per name as sent, every value in order. */
function headerMap(headers: ReadonlyArray<readonly [string, string]>): Record<string, HeaderValues> {
  const map: Record<string, HeaderValues> = {};
  for (const [name, value] of headers) (map[name] ??= { values: [] }).values?.push(value);
  return map;
}

/** The map back to the list a forwarded request carries (map order, then value order). */
function headerList(map: Record<string, HeaderValues> | undefined): Array<readonly [string, string]> {
  return Object.entries(map ?? {}).flatMap(([name, hv]) => (hv?.values ?? []).map((v) => [name, String(v)] as const));
}

/** What iron-proxy buffers and sends: at most cap + 1 bytes; an incomplete read is a body cut there (F71). */
function wireBytes(bytes: Uint8Array, complete: boolean): Uint8Array {
  const cut = VEND_BODY_CAP_BYTES + 1;
  if (bytes.length >= cut) return bytes.slice(0, cut);
  if (complete) return bytes;
  const out = new Uint8Array(cut);
  out.set(bytes);
  return out;
}

function encodeRequest(spec: RequestSpec, body: Uint8Array): TransformRequestRequest {
  const headers = headerMap(spec.headers);
  // G8 row 12k: a key the wire carries with no values (proto3 keeps an empty `HeaderValues`).
  for (const name of spec.emptyHeaderNames ?? []) headers[name] ??= { values: [] };
  return {
    context: { sni: spec.sni ?? "", tunnel: spec.connectTarget === null ? null : { target: spec.connectTarget } },
    request: { method: spec.method, url: spec.requestTarget, headers, body, host: spec.host, remote_addr: "10.0.0.2:41000" },
  };
}

// ---------------------------------------------------------------------------------------------------------------------------
// The secrets stage (PR-3e, plan M4): the production config, applied as the injector applies it
// ---------------------------------------------------------------------------------------------------------------------------

interface SecretEntry {
  replace?: { proxy_value: string; match_headers?: string[] };
  inject?: { header: string; formatter: string };
  rules: Array<{ host: string; methods?: string[]; paths?: string[] }>;
}

/**
 * The injector's `secrets` transform over what `renderInjectorConfig` writes for a session: an entry applies when a rule's host,
 * method and DECODED path match. `replace` swaps the stand-in for the token in the named headers, by the exact canonical key,
 * looking inside a `Basic` value; an `inject` entry would add the header to every matching request, so a config that went back
 * to it is seen attaching a credential to a request that holds no stand-in. `require_tls` is not modelled: every request here
 * counts as inside TLS, and the probe row `require-tls-plain-http` measures the key on the real binary.
 */
export function injectorSecrets(session: { repositories: readonly string[]; repositoryIds: readonly number[]; credentialStandIn: string }): (req: ForwardedRequest) => ForwardedRequest {
  const ports = { tunnelPort: 1, httpPort: 2, httpsPort: 3, metricsPort: 4, forwarderPort: 5 };
  const config = parseYaml(renderInjectorConfig({ dir: "/dev/shm/conformance", ...ports, upstreamCredential: "synthesized", ...session })) as {
    transforms: Array<{ name: string; config: { secrets?: SecretEntry[] } }>;
  };
  const entries = config.transforms.find((t) => t.name === "secrets")?.config.secrets ?? [];
  if (entries.length === 0) throw new Error("iron-proxy harness: the rendered config has no secrets entry");

  const swap = (value: string, standIn: string): string => {
    if (!value.startsWith("Basic ")) return value.split(standIn).join(DECOY);
    const decoded = Buffer.from(value.slice("Basic ".length), "base64").toString("latin1");
    return `Basic ${Buffer.from(decoded.split(standIn).join(DECOY), "latin1").toString("base64")}`;
  };
  return (req) => {
    const bound = normalizeHost(req.host);
    let headers = req.headers;
    for (const e of entries) {
      const applies = e.rules.some((r) => bound.kind === "inject" && r.host === bound.host && (r.methods ?? [req.method]).includes(req.method) && matchAnyPath(r.paths, req.requestTarget));
      if (!applies) continue;
      const { replace, inject } = e;
      if (replace) {
        const names = replace.match_headers ?? [];
        headers = headers.map(([n, v]) => (names.length === 0 || names.includes(n) ? ([n, swap(v, replace.proxy_value)] as const) : ([n, v] as const)));
      }
      if (inject) headers = [...headers.filter(([n]) => n !== inject.header), [inject.header, DECOY] as const];
    }
    return { ...req, headers };
  };
}

// ---------------------------------------------------------------------------------------------------------------------------
// The carrier
// ---------------------------------------------------------------------------------------------------------------------------

/** Reads every field but `body` (never the counting getter): the forwarded body is given. */
function forwardedOf(req: HttpRequest, body: Uint8Array): ForwardedRequest {
  return { method: String(req.method ?? ""), host: String(req.host ?? ""), requestTarget: String(req.url ?? ""), headers: headerList(req.headers), body };
}

function ironProxyCarrier(world: World): Carrier {
  const interceptor = withDecideFault(world, createInterceptor(world.deps, world.session, IRON_PROXY_CAPABILITIES));
  return {
    async send(spec: RequestSpec): Promise<CarrierResult> {
      if (route(spec.connectTarget) === "forwarder") {
        fakeUpstream({ method: spec.method, host: spec.host, requestTarget: spec.requestTarget, headers: spec.headers, body: world.rawBody(spec) });
        return summarize({ outcome: "passthrough" });
      }

      const msg = overWire(encodeRequest(spec, wireBytes(spec.body, spec.complete)));
      const body: Uint8Array = msg.request?.body ?? new Uint8Array(0); // the bytes proto3 delivered
      // The body field, read through the world's counting source; a second read returns the row's `secondBody` (F98, row 46).
      const count = world.bodySource(spec);
      let reads = 0;
      Object.defineProperty(msg.request as HttpRequest, "body", {
        enumerable: true,
        configurable: true,
        get: () => {
          reads++;
          void count();
          return reads > 1 && spec.secondBody ? new Uint8Array(spec.secondBody) : body;
        },
      });

      // The verdict `decide()` resolved for THIS request (rows 35 and 41 run two at once); null when it rejected.
      const seen: { verdict: BrokerVerdict | null } = { verdict: null };
      const recorder: Pick<Interceptor, "decide"> = { decide: async (req) => (seen.verdict = await interceptor.decide(req)) };
      // Absent or malformed only in the rows whose session the core refuses (21b, 21c), so no inject arm reads it there.
      const standIn = world.session.credentialStandIn ?? "";
      const res = answerOverWire((await handleTransformRequest(recorder, msg, standIn)).res);
      const verdict = seen.verdict;

      if (res.action === TransformAction.TRANSFORM_ACTION_CONTINUE) {
        // iron-proxy forwards `modified_request` when set, else the request it holds (the bytes it buffered and sent). A
        // `modified_request` whose header map is EMPTY keeps the ORIGINAL headers (measured, Phase 1.5 row
        // `modified-request-header-drop`; CTO 2026-12-11 Q2): modelled here so an adapter that sends one is seen forwarding
        // the stripped header beside the credential.
        const mod = res.modified_request;
        const forwarded = mod
          ? forwardedOf({ ...mod, headers: headerList(mod.headers).length === 0 ? msg.request?.headers : mod.headers }, mod.body ?? new Uint8Array(0))
          : forwardedOf(msg.request ?? {}, body);
        fakeUpstream(injectorSecrets({ repositories: world.session.repositories, repositoryIds: world.session.repositoryIds, credentialStandIn: standIn })(forwarded));
        // Read from the wire, whatever the verdict was: a CONTINUE without the stand-in in Authorization is a forward.
        const attaches = forwarded.headers.some(([n, v]) => n.trim().toLowerCase() === "authorization" && holds(v, standIn));
        return {
          outcome: attaches ? "inject" : "forward",
          reason: null,
          subreason: null,
          class: verdict?.outcome === "inject" ? verdict.class : null,
          approvalId: verdict?.outcome === "inject" ? verdict.approvalId : null,
          reply: null,
        };
      }
      if (res.action !== TransformAction.TRANSFORM_ACTION_REJECT) throw new Error(`iron-proxy harness: unknown action ${String(res.action)}`);

      const contentType = res.response?.headers?.["content-type"]?.values ?? [];
      if (contentType.length !== 1) throw new Error(`iron-proxy harness: a REJECT carries ${contentType.length} content-type values`);
      const [type] = contentType;
      const status = Number(res.response?.status_code);
      const bytes = new Uint8Array(res.response?.body ?? new Uint8Array(0));
      let reply: BrokerReply;
      if (type === "application/json" || type === "text/plain" || type === "application/vnd.git-lfs+json") reply = { status, contentType: type, body: Buffer.from(bytes).toString("utf8") };
      // A git-protocol reply (CTO R1) is bytes: pkt-lines, side-band frames. The rows read it as git shows it (world.ts).
      else if (type === "application/x-git-receive-pack-result" || type === "application/x-git-upload-pack-result") reply = { status, contentType: type, body: bytes };
      else throw new Error(`iron-proxy harness: a REJECT with content-type ${type}`);
      if (verdict?.outcome === "deny" || verdict?.outcome === "pending") return { ...summarize(verdict), reply };
      return { outcome: "deny", reason: "internal", subreason: null, class: null, approvalId: null, reply };
    },
  };
}

export const harness: Harness = {
  name: "iron-proxy",
  capabilities: IRON_PROXY_CAPABILITIES,
  // The wire carries method, url, host and header names as strings as sent, so the raw names are declared (CTO R2). The
  // router routes on the CONNECT target alone (route.ts, CTO R3): a tunnel to a non-inject target goes to the forwarder
  // whatever its Host and SNI say, so `connectRoutesBySni` is false and row 12g does not run here. run.test.ts checks
  // that 12g really fails through this harness.
  expresses: {
    rawTarget: true,
    rawMethod: true,
    rawAuthority: true,
    rawHeaderNames: true,
    connectRoutesBySni: false,
    emptyHeaderKeys: true,
    forward: true,
  },
  kind: "adapter",
  run: (input) => runScript(input, (world) => ironProxyCarrier(world)),
};
