/**
 * Where iron-proxy's CONNECT router sends a tunnel (#11637 PR-3b1; CTO F88, F90, F105). A CONNECT host that the core's one host
 * normalizer reads as an inject host in ANY spelling goes to the injector, whose hook runs the interceptor: the canonical
 * spellings are decided there, and a non-canonical one (`:8443`, `.:443`, fullwidth, userinfo, ...) is denied
 * `not-allowlisted` / `host-spelling` there. It is never sent to the forwarder, which has no hook (conformance row 38).
 * A missing or empty CONNECT host also goes to the injector (fail closed, row 12c): the adapter declares `connect`, so the core
 * denies `invalid-action` / `host-mismatch` with its audit, and a non-inject request is a passthrough there that the handler
 * REJECTs (F88). The PR-3b2 router refuses a head with no parseable target before calling this. Every other named host goes
 * to the forwarder (row 6).
 *
 * The router routes on the CONNECT target alone (CTO R3, review of #13848). A carrier that routes on the CONNECT target alone
 * cannot enforce F84 on the tunnels it forwards. That tunnel carries no credential, only the agent's own stand-in, provided the forwarder has no secrets stage (shown here only in the test harness's model; measured on the running proxy in PR-3b2). So a
 * tunnel to `example.com:443` whose Host and SNI name `api.github.com` goes to the forwarder and the core never sees it
 * (conformance row 12g, tagged `connectRoutesBySni`, which iron-proxy does not declare; pinned in route.test.ts).
 *
 * The normalizer is the core's own (`normalizeHost`), never a local copy, so the router and the core cannot disagree on what
 * an inject host is. Pure. The router-credential check on a CONNECT is PR-3b2's (F88).
 */
import { normalizeHost } from "@/server/credential-broker/intercept";

export type Route = "injector" | "forwarder";

export function route(connectHost: string | null | undefined): Route {
  if (typeof connectHost !== "string" || connectHost === "") return "injector";
  return normalizeHost(connectHost).kind === "other" ? "forwarder" : "injector";
}
