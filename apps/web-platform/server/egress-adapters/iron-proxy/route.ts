/**
 * Where iron-proxy's CONNECT router sends a tunnel (#11637 PR-3b1; CTO F88, F90). A CONNECT host that the core's one host
 * normalizer reads as an inject host in ANY spelling goes to the injector, whose hook runs the interceptor: the canonical
 * spellings are decided there, and a non-canonical one (`:8443`, `.:443`, fullwidth, userinfo, ...) is denied
 * `not-allowlisted` / `host-spelling` there. It is never sent to the forwarder, which has no hook (conformance row 38).
 * Every other host, and a missing one, goes to the forwarder (row 6).
 *
 * The normalizer is the core's own (`normalizeHost`), never a local copy, so the router and the core cannot disagree on what
 * an inject host is. Pure. The router-credential check on a CONNECT is PR-3b2's (F88).
 */
import { normalizeHost } from "@/server/credential-broker/egress-policy"; // TODO(lead): switch to @/server/credential-broker/intercept

export type Route = "injector" | "forwarder";

export function route(connectHost: string | null | undefined): Route {
  return normalizeHost(connectHost).kind === "other" ? "forwarder" : "injector";
}
