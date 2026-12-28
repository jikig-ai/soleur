/**
 * TypeScript mirrors of iron-proxy's `transform.v1` messages (the vendored `./transform.proto`, v0.65.0-soleur.1; #11637 PR-3b1, CTO
 * F80, F91). Field names are the proto's own snake_case names: the shape `@grpc/proto-loader` decodes with `keepCase: true`,
 * `enums: Number`, `longs: String`, `defaults: true`. `test/egress-adapters/iron-proxy/types.test.ts` parses the proto and
 * holds every interface here to exactly its message's field names.
 *
 * Imports nothing: no `@grpc/*` package (F80; they are devDependencies and the PR-3b2 hook bundle must not need them at run
 * time), no app module. Every field is optional because proto3 has no required fields and a decoder may leave a default
 * unset; a nested message may also decode as `null`.
 */

/** `transform.v1.TransformAction`, by the proto's value names and numbers. */
export const TransformAction = Object.freeze({
  TRANSFORM_ACTION_UNSPECIFIED: 0,
  TRANSFORM_ACTION_CONTINUE: 1,
  TRANSFORM_ACTION_REJECT: 2,
} as const);
// eslint-disable-next-line no-redeclare -- the enum idiom: a frozen value object and its union type share one name
export type TransformAction = (typeof TransformAction)[keyof typeof TransformAction];

/** `google.protobuf.Struct` as proto-loader decodes it (`{fields: {name: Value}}`); the adapter never reads it. */
export type ProtoStruct = { fields?: Record<string, unknown> } | null;

/** Connection metadata. `sni` is set only on TLS-terminated requests; proto3 sends `""` when it is not. */
export interface TransformContext {
  sni?: string;
  client_cert_der?: Uint8Array;
  tunnel?: TunnelInfo | null;
}

/** The CONNECT/SOCKS5 tunnel. `target` is the tunnel's `host:port`. */
export interface TunnelInfo {
  target?: string;
  request_transforms?: TunnelRequestTransform[];
}

export interface TunnelRequestTransform {
  name?: string;
  annotations?: ProtoStruct;
}

/**
 * One HTTP request. `url` is Go's `req.URL.String()` (origin form, measured 2026-11-10), the authority is in `host`, and the
 * header map keys are names as Go keeps them, each with every value in order.
 */
export interface HttpRequest {
  method?: string;
  url?: string;
  headers?: Record<string, HeaderValues>;
  body?: Uint8Array;
  host?: string;
  remote_addr?: string;
}

export interface HeaderValues {
  values?: string[];
}

export interface HttpResponse {
  status_code?: number;
  headers?: Record<string, HeaderValues>;
  body?: Uint8Array;
}

export interface TransformRequestRequest {
  context?: TransformContext | null;
  request?: HttpRequest | null;
}

/** `response` is sent to the client on REJECT; `modified_request`, when set, is forwarded instead of the original on CONTINUE. */
export interface TransformRequestResponse {
  action: TransformAction;
  response?: HttpResponse;
  modified_request?: HttpRequest;
  annotations?: Record<string, string>;
}

export interface TransformResponseRequest {
  context?: TransformContext | null;
  request?: HttpRequest | null;
  response?: HttpResponse | null;
}

export interface TransformResponseResponse {
  action: TransformAction;
  modified_response?: HttpResponse;
  annotations?: Record<string, string>;
}
