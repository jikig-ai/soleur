/**
 * The core harness of the conformance table (#11637 PR-3b1; CTO F69, F84, F98, R2): calls `createInterceptor` directly, as
 * an adapter would, with every capability and every test-side name declared. It is the reference carrier: it builds the
 * `InterceptedRequest` straight from the row's request, forwards an `inject` with `stripHeaders` removed and exactly the bytes
 * the core's `body()` call returned (F98), passes a passthrough to the forwarder untouched, and forwards nothing else. Its
 * `body()` is the world's raw body source, NOT memoized, so a core that read the body twice is seen (row 46: `bodyRead`).
 *
 * It imports no row expectation: only the world and the core.
 */
import { createInterceptor, type CarrierCapabilities, type CreateInterceptor, type InterceptedBody } from "@/server/credential-broker/intercept";

import { fakeSecrets, fakeUpstream, runScript, summarize, type Carrier, type Harness, type RequestSpec, type World } from "./world";

export const CORE_CAPABILITIES: CarrierCapabilities = Object.freeze({ connect: true, sni: true, duplicateHeaders: true });
/** The reference carrier hands the core the row's request as written, so it expresses every test-side name (CTO R2). */
const CORE_EXPRESSES: Harness["expresses"] = Object.freeze({
  rawTarget: true,
  rawMethod: true,
  rawAuthority: true,
  rawHeaderNames: true,
  connectRoutesBySni: true,
  emptyHeaderKeys: true,
  forward: true,
});

const headerKey = (name: string): string => name.trim().toLowerCase().replace(/_/g, "-");

function coreCarrier(world: World, create: CreateInterceptor): Carrier {
  const interceptor = create(world.deps, world.session, CORE_CAPABILITIES);
  return {
    async send(spec: RequestSpec) {
      const read = world.bodySource(spec);
      let first: InterceptedBody | undefined;
      const verdict = await interceptor.decide({
        method: spec.method,
        host: spec.host,
        connectTarget: spec.connectTarget,
        sni: spec.sni,
        requestTarget: spec.requestTarget,
        headers: spec.headers.map(([n, v]) => [n, v] as const),
        body: async () => {
          const b = await read();
          first ??= b;
          return b;
        },
      });
      const base = { method: spec.method, host: spec.host, requestTarget: spec.requestTarget };
      if (verdict.outcome === "passthrough") {
        // The forwarder streams the request as the client sent it: no credential stage, no body() call.
        fakeUpstream({ ...base, headers: spec.headers, body: world.rawBody(spec) });
      } else if (verdict.outcome === "inject" || verdict.outcome === "forward") {
        // Only a GraphQL read is sent on with a body of the core's (#14892, Guard 2). No adapter looks for one on another verdict.
        if ("body" in verdict && !(verdict.outcome === "inject" && verdict.class === "graphql")) throw new Error("only a graphql verdict carries a body");
        const strip = new Set(verdict.stripHeaders.map(headerKey));
        const forwarded = { ...base, headers: spec.headers.filter(([n]) => !strip.has(headerKey(n))), body: verdict.outcome === "inject" && verdict.class === "graphql" ? verdict.body : (first?.bytes ?? world.rawBody(spec)) };
        // On a forward the credential stage still runs, as a carrier's does: it finds nothing to swap (PR-3e, Guard 1).
        fakeUpstream(fakeSecrets(forwarded, { continued: true }));
      }
      return summarize(verdict);
    },
  };
}

/** The core harness over `create`; the runner's constant-deny control passes a stand-in interceptor here. */
export function coreHarness(create: CreateInterceptor = createInterceptor, name = "core"): Harness {
  return { name, capabilities: CORE_CAPABILITIES, expresses: CORE_EXPRESSES, kind: "core", run: (input) => runScript(input, (world) => coreCarrier(world, create)) };
}

export const harness: Harness = coreHarness();
