/**
 * The vendored `transform.proto` (its header names the version) as a gRPC service definition, from its TEXT (#11637 PR-3b2). The hook bundle embeds
 * the proto with esbuild's `text` loader (`main.ts`); proto-loader has no load-from-string API, so the text is parsed by
 * protobufjs into a root that already holds `google/protobuf/struct.proto` (the proto's one import, from protobufjs's common
 * set) and handed to `protoLoader.fromJSON` with the decode options `types.ts` is written against.
 */
import * as protoLoader from "@grpc/proto-loader";
import * as protobuf from "protobufjs";

import type { TransformRequestRequest, TransformRequestResponse, TransformResponseRequest, TransformResponseResponse } from "./types";

/** `types.ts`'s decode shape: proto field names, enums as numbers, 64-bit as strings, defaults filled. */
export const TRANSFORM_PROTO_OPTIONS: Readonly<protoLoader.Options> = Object.freeze({ keepCase: true, enums: Number, longs: String, defaults: true });

export interface TransformServiceDefinition {
  TransformRequest: protoLoader.MethodDefinition<TransformRequestRequest, TransformRequestResponse>;
  TransformResponse: protoLoader.MethodDefinition<TransformResponseRequest, TransformResponseResponse>;
}

export function loadTransformService(protoText: string): TransformServiceDefinition {
  const struct = protobuf.common.get("google/protobuf/struct.proto");
  if (!struct) throw new Error("protobufjs has no google/protobuf/struct.proto");
  const root = protobuf.Root.fromJSON(struct);
  protobuf.parse(protoText, root, { keepCase: true });
  root.resolveAll();
  const pkg = protoLoader.fromJSON(root.toJSON(), { ...TRANSFORM_PROTO_OPTIONS });
  const service = pkg["transform.v1.TransformService"] as protoLoader.ServiceDefinition | undefined;
  if (!service?.TransformRequest || !service.TransformResponse) throw new Error("transform.v1.TransformService not found");
  return service as unknown as TransformServiceDefinition;
}

/**
 * The hook server's gRPC receive limit, set explicitly (F71): iron-proxy passes the hook at most `VEND_BODY_CAP_BYTES + 1` (3 MiB + 1) of a body
 * and adds the header map and the request line, so 8 MiB holds any request the injector sends; grpc-js's own default is 4 MiB.
 */
export const HOOK_GRPC_MAX_RECEIVE_BYTES = 8 * 1024 * 1024;
