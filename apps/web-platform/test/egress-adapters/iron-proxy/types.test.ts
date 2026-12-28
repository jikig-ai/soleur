// #11637 PR-3b1 (F80, F91): `types.ts` mirrors the vendored `transform.proto` by field name, with no gRPC import. The proto
// text is parsed here (its messages are flat: no nesting, no oneof), and `types.ts` is read through the TypeScript AST, so a
// renamed, added or dropped proto field fails this test instead of decoding to `undefined` at run time.
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import ts from "typescript";
import { describe, expect, it } from "vitest";

import * as types from "@/server/egress-adapters/iron-proxy/types";
import { parseSource } from "../../approval/source-scan";

const ADAPTER_DIR = join(__dirname, "..", "..", "..", "server", "egress-adapters", "iron-proxy");
const PROTO = readFileSync(join(ADAPTER_DIR, "transform.proto"), "utf8");
const TYPES_SRC = readFileSync(join(ADAPTER_DIR, "types.ts"), "utf8");
/** Inline sha256 self-integrity pin of vendored `server/egress-adapters/iron-proxy/transform.proto` (iron-proxy v0.65.0-soleur.1). */
const VENDORED_TRANSFORM_PROTO_SHA256 = "c7666f4d074b97de480365dec79c85001449ba820ae93e7589910e1efbae6282";

function stripLineComments(src: string): string {
  return src
    .split("\n")
    .map((l) => l.replace(/\/\/.*$/, ""))
    .join("\n");
}

/** `message Name { ... }` -> field names in declaration order; `enum Name { ... }` -> value name -> number. */
function parseProto(src: string): { messages: Map<string, string[]>; enums: Map<string, Map<string, number>> } {
  const body = stripLineComments(src);
  const messages = new Map<string, string[]>();
  const enums = new Map<string, Map<string, number>>();
  for (const m of body.matchAll(/\bmessage\s+(\w+)\s*\{([^{}]*)\}/g)) {
    const fields: string[] = [];
    for (const f of m[2].matchAll(/^\s*(?:repeated\s+)?(?:map<\s*\w+\s*,\s*[\w.]+\s*>|[\w.]+)\s+(\w+)\s*=\s*\d+\s*;/gm)) fields.push(f[1]);
    messages.set(m[1], fields);
  }
  for (const e of body.matchAll(/\benum\s+(\w+)\s*\{([^{}]*)\}/g)) {
    const values = new Map<string, number>();
    for (const v of e[2].matchAll(/^\s*(\w+)\s*=\s*(\d+)\s*;/gm)) values.set(v[1], Number(v[2]));
    enums.set(e[1], values);
  }
  return { messages, enums };
}

/** Every exported interface in `types.ts` -> its property names. */
function tsInterfaces(src: string): Map<string, string[]> {
  const sf = parseSource(src, "types.ts");
  const out = new Map<string, string[]>();
  for (const s of sf.statements) {
    if (!ts.isInterfaceDeclaration(s)) continue;
    if (!s.modifiers?.some((m) => m.kind === ts.SyntaxKind.ExportKeyword)) continue;
    const names = s.members.filter(ts.isPropertySignature).map((p) => p.name.getText(sf));
    out.set(s.name.text, names);
  }
  return out;
}

const proto = parseProto(PROTO);

describe("vendored transform.proto", () => {
  it("parses into the messages and the enum the adapter mirrors (the parser self-check)", () => {
    expect([...proto.messages.keys()].sort()).toEqual(
      [
        "HeaderValues",
        "HttpRequest",
        "HttpResponse",
        "TransformContext",
        "TransformRequestRequest",
        "TransformRequestResponse",
        "TransformResponseRequest",
        "TransformResponseResponse",
        "TunnelInfo",
        "TunnelRequestTransform",
      ].sort(),
    );
    expect(proto.messages.get("HttpRequest")).toEqual(["method", "url", "headers", "body", "host", "remote_addr"]);
    expect(proto.messages.get("TransformRequestResponse")).toEqual(["action", "response", "modified_request", "annotations"]);
    expect([...(proto.enums.get("TransformAction") ?? new Map())]).toEqual([
      ["TRANSFORM_ACTION_UNSPECIFIED", 0],
      ["TRANSFORM_ACTION_CONTINUE", 1],
      ["TRANSFORM_ACTION_REJECT", 2],
    ]);
  });

  it("matches the inline sha256 self-integrity pin (vendored iron-proxy v0.65.0-soleur.1 transform.proto)", () => {
    const actualSha256 = createHash("sha256").update(PROTO, "utf8").digest("hex");
    expect(actualSha256).toBe(VENDORED_TRANSFORM_PROTO_SHA256);
  });
});

describe("types.ts", () => {
  const interfaces = tsInterfaces(TYPES_SRC);

  it("declares exactly one exported interface per proto message", () => {
    expect([...interfaces.keys()].sort()).toEqual([...proto.messages.keys()].sort());
  });

  for (const [name, fields] of proto.messages) {
    it(`${name} has exactly the proto's field names`, () => {
      expect([...(interfaces.get(name) ?? [])].sort()).toEqual([...fields].sort());
    });
  }

  it("mirrors the TransformAction enum by name and number", () => {
    expect(Object.entries(types.TransformAction)).toEqual([...(proto.enums.get("TransformAction") ?? new Map())]);
    expect(Object.isFrozen(types.TransformAction)).toBe(true);
  });

  it("imports nothing (no @grpc/* package, no app module; F80)", () => {
    const sf = parseSource(TYPES_SRC, "types.ts");
    expect(sf.statements.filter(ts.isImportDeclaration)).toEqual([]);
    expect(TYPES_SRC).not.toMatch(/require\(|import\(/);
  });

  it("exports no runtime value but the enum", () => {
    expect(Object.keys(types)).toEqual(["TransformAction"]);
  });
});
