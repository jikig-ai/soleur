// #11637 PR-3b2, Guard 10 (AC-L13b; CLO memo section 15 item 2; AC-L3): the hook process's bytes hold no module that can
// reach a Sentry DSN, a service-role key, the pepper, a Flagsmith key or an installation token. The scan builds the hook with
// THE options object scripts/build-egress-bundles.mjs exports (the one the Dockerfile's builder stage runs), with
// `{ metafile: true, write: false }`, and walks `metafile.inputs`: every app file in the bundle must be on a path-keyed
// allowlist (never a directory), named denied paths and packages fail, every admitted app file is scanned for env reads, and
// the Dockerfile must build the hook only through the script. Plus a boot row: the built bundle, run with
// `node --max-old-space-size=128`, takes the handshake on fd 3 and serves gRPC over mTLS on the chain dir's socket.
import { spawn, spawnSync, type ChildProcess } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import * as grpc from "@grpc/grpc-js";
import { afterAll, beforeAll, describe, expect, it } from "vitest";

import { loadTransformService } from "@/server/egress-adapters/iron-proxy/proto";
import { TransformAction, type TransformRequestResponse, type TransformResponseResponse } from "@/server/egress-adapters/iron-proxy/types";
import { CHAIN_FILES, CHANNEL_PROTOCOL_VERSION, encodeFrame, FrameDecoder, HookMessageSchema, routerCredentialVerifier, type HookMessage } from "@/server/egress-chain/protocol";

const APP = join(__dirname, "../../..");

interface BuildModule {
  HOOK_BUNDLE_OPTIONS: Readonly<Record<string, unknown>> & { entryPoints: string[]; absWorkingDir: string; outfile: string };
  HOOK_ENTRY: string;
  HOOK_OUTFILE: string;
}

/** The app files the hook may contain, by exact path (Guard 10). A new file in the closure must be added here, reviewed. */
const ADMITTED_APP_FILES: readonly string[] = [
  // The core files the hook closure reaches today (intercept.ts's runtime closure; scan 2 of transport-boundary.test.ts).
  // #14893: the closed words of a merge approval, which canonical.ts binds. A pure leaf.
  "lib/approval-merge.ts",
  "lib/approval-wire.ts",
  "lib/is-uuid.ts",
  "server/approval/canonical.ts",
  "server/approval/is-obj.ts",
  "server/approval/service.ts",
  "server/approval/tools.ts",
  // #13872: the REST body parser classify.ts and canonical.ts share. A leaf (type imports only).
  "server/approval/vend-rest-body.ts",
  "server/credential-broker/classify.ts",
  "server/credential-broker/egress-policy.ts",
  "server/credential-broker/fast-forward.ts",
  "server/credential-broker/git-reply.ts",
  // #14892 PR 4: the GraphQL read check, its field table, and the two checks it shares with classify.ts.
  "server/credential-broker/graphql-fields.ts",
  "server/credential-broker/graphql-read.ts",
  "server/credential-broker/inject-hosts.ts",
  "server/credential-broker/intercept.ts",
  "server/credential-broker/receive-pack.ts",
  "server/credential-broker/request-checks.ts",
  "server/credential-broker/vend-agent-text.ts",
  "server/credential-broker/vend-audit-keys.ts",
  "server/credential-broker/vend-decision.ts",
  "server/credential-broker/vend-limits.ts",
  "server/credential-broker/vend-rpc.ts",
  // The adapter and the channel protocol (R7).
  "server/egress-adapters/iron-proxy/channel-client.ts",
  "server/egress-adapters/iron-proxy/connect.ts",
  "server/egress-adapters/iron-proxy/handler.ts",
  "server/egress-adapters/iron-proxy/hook-service.ts",
  "server/egress-adapters/iron-proxy/main.ts",
  "server/egress-adapters/iron-proxy/proto.ts",
  "server/egress-adapters/iron-proxy/transform.proto",
  "server/egress-adapters/iron-proxy/translate.ts",
  "server/egress-adapters/iron-proxy/types.ts",
  "server/egress-chain/protocol.ts",
];
const ADMITTED_COUNT = 33;

/** The packages the hook may inline (by package name). */
const ADMITTED_PACKAGES: readonly string[] = [
  "@grpc/grpc-js",
  "@grpc/proto-loader",
  "@js-sdsl/ordered-map",
  "@protobufjs/aspromise",
  "@protobufjs/base64",
  "@protobufjs/codegen",
  "@protobufjs/eventemitter",
  "@protobufjs/fetch",
  "@protobufjs/float",
  "@protobufjs/path",
  "@protobufjs/pool",
  "@protobufjs/utf8",
  "graphql",
  "lodash.camelcase",
  "long",
  "protobufjs",
  "zod",
];

/** Named denials (each also outside the allowlist; named so the failure says why). */
const DENIED_APP: readonly RegExp[] = [
  /^server\/github-app\.ts$/,
  /^server\/observability\.ts$/,
  /^server\/logger/,
  /^server\/approval\/hash-key\.ts$/,
  /^server\/credential-broker\/(flag|vend-audit|vend-create)\.ts$/,
  /^lib\/supabase\//,
  /^lib\/feature-flags\//,
];
const DENIED_PACKAGES = /^(@sentry\/|@supabase\/|flagsmith|pino$)/;
const ENV_READ = /\bprocess\s*(\.\s*env\b|\[\s*["'`]env["'`]\s*\])/;

const packageOf = (input: string): string | null => {
  const m = /(?:^|\/)node_modules\/((?:@[^/]+\/)?[^/]+)\//.exec(input);
  return m ? m[1] : null;
};
const stripComments = (src: string) => src.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|[^:"'`])\/\/.*$/gm, "$1");

/** The Guard 10 check over a bundle's metafile inputs. Pure, so the mutation rows can plant inputs. */
function closureProblems(inputs: readonly string[], read: (f: string) => string | undefined): string[] {
  const problems: string[] = [];
  if (inputs.length === 0) return ["the scan read zero inputs"];
  if (!inputs.includes("server/egress-adapters/iron-proxy/main.ts")) problems.push("the bundle does not contain main.ts (wrong entry)");
  for (const input of inputs) {
    const pkg = packageOf(input);
    if (pkg !== null) {
      if (DENIED_PACKAGES.test(pkg)) problems.push(`${input}: denied package ${pkg}`);
      else if (!ADMITTED_PACKAGES.includes(pkg)) problems.push(`${input}: package ${pkg} is not admitted`);
      continue;
    }
    if (DENIED_APP.some((re) => re.test(input))) problems.push(`${input}: denied path`);
    else if (!ADMITTED_APP_FILES.includes(input)) problems.push(`${input}: not on the path-keyed allowlist`);
    else if (input.endsWith(".ts")) {
      const src = read(input);
      if (src === undefined) problems.push(`${input}: unreadable`);
      else if (ENV_READ.test(stripComments(src))) problems.push(`${input}: reads process.env`);
    }
  }
  return problems;
}

const readApp = (f: string): string | undefined => {
  try {
    return readFileSync(join(APP, f), "utf8");
  } catch {
    return undefined;
  }
};

let build: BuildModule;
let inputs: string[] = [];

beforeAll(async () => {
  build = (await import(join(APP, "scripts/build-egress-bundles.mjs"))) as BuildModule;
  const esbuild = await import("esbuild");
  const r = await esbuild.build({ ...(build.HOOK_BUNDLE_OPTIONS as object), metafile: true, write: false });
  inputs = Object.keys(r.metafile?.inputs ?? {});
}, 120_000);

describe("Guard 10: the hook closure", () => {
  it("the options build exactly main.ts from the app root (harness row: the right entry point)", () => {
    expect(build.HOOK_ENTRY).toBe("server/egress-adapters/iron-proxy/main.ts");
    expect(build.HOOK_BUNDLE_OPTIONS.entryPoints).toEqual([build.HOOK_ENTRY]);
    expect(build.HOOK_BUNDLE_OPTIONS.absWorkingDir).toBe(APP);
    expect(build.HOOK_OUTFILE).toBe("infra/egress-hook.mjs");
    expect(Object.isFrozen(build.HOOK_BUNDLE_OPTIONS)).toBe(true);
  });

  it("every input is admitted by exact path or package; no denied module; no env read in an admitted app file", () => {
    expect(inputs.length).toBeGreaterThan(20);
    expect(closureProblems(inputs, readApp)).toEqual([]);
  });

  it("the allowlist is exact: its count is pinned and every entry is in the bundle (no stale entry)", () => {
    expect(ADMITTED_APP_FILES).toHaveLength(ADMITTED_COUNT);
    expect(new Set(ADMITTED_APP_FILES).size).toBe(ADMITTED_COUNT);
    const app = inputs.filter((i) => packageOf(i) === null).sort();
    expect(app).toEqual([...ADMITTED_APP_FILES].sort());
  });

  it("the bundle reaches the core's decision and the adapter's gate (anti-vacuity)", () => {
    for (const f of ["server/credential-broker/intercept.ts", "server/credential-broker/vend-decision.ts", "server/egress-adapters/iron-proxy/connect.ts", "server/egress-chain/protocol.ts"]) {
      expect(inputs).toContain(f);
    }
  });
});

describe("Guard 10 mutation rows (planted inputs)", () => {
  const ok = () => [...inputs];
  it.each([
    ["1: main.ts imports server/observability.ts", "server/observability.ts", /denied path/],
    ["2: a core file imports github-app.ts after a compliant first import", "server/github-app.ts", /denied path/],
    ["a supabase client", "lib/supabase/service.ts", /denied path/],
    ["a flag read", "lib/feature-flags/server.ts", /denied path/],
    ["the hash key", "server/approval/hash-key.ts", /denied path/],
    ["@sentry/node", "node_modules/@sentry/node/build/esm/index.js", /denied package/],
    ["flagsmith", "node_modules/flagsmith-nodejs/build/index.js", /denied package/],
    ["@supabase/supabase-js", "node_modules/@supabase/supabase-js/dist/main/index.js", /denied package/],
    ["a new file under server/credential-broker/ without an allowlist entry", "server/credential-broker/new-helper.ts", /not on the path-keyed allowlist/],
    ["an unknown package", "node_modules/left-pad/index.js", /not admitted/],
  ])("%s -> RED", (_n, planted, re) => {
    const problems = closureProblems([...ok(), planted], readApp);
    expect(problems.some((p) => re.test(p)), problems.join("\n")).toBe(true);
  });

  it("4: the scan reads zero inputs -> RED", () => {
    expect(closureProblems([], readApp)).toEqual(["the scan read zero inputs"]);
  });

  it("5: an admitted file that reads process.env.SENTRY_DSN -> RED (env-read scan)", () => {
    const planted = (f: string) => (f === "server/egress-adapters/iron-proxy/connect.ts" ? `${readApp(f)}\nexport const dsn = process.env.SENTRY_DSN;\n` : readApp(f));
    expect(closureProblems(ok(), planted)).toContain("server/egress-adapters/iron-proxy/connect.ts: reads process.env");
    const bracket = (f: string) => (f === "server/egress-chain/protocol.ts" ? `${readApp(f)}\nconst e = process["env"];\n` : readApp(f));
    expect(closureProblems(ok(), bracket)).toContain("server/egress-chain/protocol.ts: reads process.env");
  });

  it("harness RED: a bundle built from another entry point does not contain main.ts", () => {
    expect(closureProblems(ok().filter((i) => i !== "server/egress-adapters/iron-proxy/main.ts"), readApp)).toContain("the bundle does not contain main.ts (wrong entry)");
  });

  it("must-PASS: a comment naming process.env is not an env read", () => {
    const commented = (f: string) => (f === "server/egress-adapters/iron-proxy/connect.ts" ? `${readApp(f)}\n// process.env is never read here\n` : readApp(f));
    expect(closureProblems(ok(), commented)).toEqual([]);
  });
});

describe("Guard 10 mutation 3: the Dockerfile builds the hook only through the script", () => {
  const dockerfile = readFileSync(join(APP, "Dockerfile"), "utf8");
  const lines = dockerfile.split("\n").filter((l) => !l.trimStart().startsWith("#"));
  it("the builder stage runs `node scripts/build-egress-bundles.mjs`", () => {
    expect(lines.filter((l) => /^RUN node scripts\/build-egress-bundles\.mjs\s*$/.test(l.trim()))).toHaveLength(1);
  });
  it("no other build line names the hook entry or its bundle (no inline esbuild of main.ts)", () => {
    const offenders = lines.filter((l) => /egress-adapters\/iron-proxy\/main\.ts|esbuild[^\n]*egress-hook/.test(l));
    expect(offenders).toEqual([]);
  });
  it("the runner copies the built bundle from the builder", () => {
    expect(lines.some((l) => /^COPY --from=builder \/app\/infra\/egress-hook\.mjs \.\/infra\/egress-hook\.mjs\s*$/.test(l.trim()))).toBe(true);
  });
  // #14892 PR 4: the bundle inlines `graphql` without its notice, and the MIT licence asks for it in every copy.
  it("the licence of the inlined `graphql` ships beside the bundle", () => {
    expect(lines.some((l) => /^COPY --from=builder \/app\/node_modules\/graphql\/LICENSE \.\/infra\/egress-hook\.graphql\.LICENSE\s*$/.test(l.trim()))).toBe(true);
    expect(readFileSync(join(APP, "node_modules/graphql/LICENSE"), "utf8")).toMatch(/^MIT License\s+Copyright \(c\) GraphQL Contributors/);
  });
  it("the bundle is a build output, ignored by git", () => {
    expect(readFileSync(join(APP, ".gitignore"), "utf8")).toMatch(/^infra\/egress-hook\.mjs$/m);
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// Boot row: the built bundle under node --max-old-space-size=128
// ---------------------------------------------------------------------------------------------------------------------------

const openssl = (args: string[], cwd: string) => {
  const r = spawnSync("openssl", args, { cwd, encoding: "utf8", env: { PATH: process.env.PATH ?? "/usr/bin:/bin" } as unknown as NodeJS.ProcessEnv });
  if (r.status !== 0) throw new Error(`openssl ${args[0]}: ${r.stderr}`);
};

/** A synthesized per-session pair of roots: one signs the hook's server certificate, the other the injector's client one. */
function mintCerts(dir: string, work: string) {
  const ca = (name: string) => {
    openssl(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", `${name}.key`], work);
    openssl(["req", "-x509", "-new", "-key", `${name}.key`, "-sha256", "-days", "1", "-subj", `/CN=${name}`, "-out", `${name}.crt`], work);
  };
  const leaf = (name: string, caName: string, ext: string) => {
    openssl(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", `${name}.key`], work);
    openssl(["req", "-new", "-key", `${name}.key`, "-subj", `/CN=${name}`, "-out", `${name}.csr`], work);
    writeFileSync(join(work, `${name}.ext`), ext);
    openssl(["x509", "-req", "-in", `${name}.csr`, "-CA", `${caName}.crt`, "-CAkey", `${caName}.key`, "-CAcreateserial", "-days", "1", "-sha256", "-extfile", `${name}.ext`, "-out", `${name}.crt`], work);
  };
  ca("hook-server-root");
  ca("hook-client-root");
  leaf("hook-server", "hook-server-root", "subjectAltName=DNS:egress-hook\nextendedKeyUsage=serverAuth\n");
  leaf("hook-client", "hook-client-root", "extendedKeyUsage=clientAuth\n");
  const r = (f: string) => readFileSync(join(work, f));
  writeFileSync(join(dir, CHAIN_FILES.hookServerCert), r("hook-server.crt"), { mode: 0o600 });
  writeFileSync(join(dir, CHAIN_FILES.hookServerKey), r("hook-server.key"), { mode: 0o600 });
  writeFileSync(join(dir, CHAIN_FILES.hookClientRoot), r("hook-client-root.crt"), { mode: 0o600 });
  return { serverRoot: r("hook-server-root.crt"), clientCert: r("hook-client.crt"), clientKey: r("hook-client.key") };
}

describe("boot: the built hook bundle", () => {
  const ROUTER = "Basic cm91dGVyOmJvb3QtdGVzdA==";
  let root: string;
  let child: ChildProcess | null = null;
  const received: HookMessage[] = [];

  beforeAll(async () => {
    root = mkdtempSync(join(tmpdir(), "egress-hook-boot-"));
    const work = join(root, "work");
    const dir = join(root, "chain");
    mkdirSync(work, { mode: 0o700 });
    mkdirSync(dir, { mode: 0o700 });
    const bundle = join(root, "egress-hook.mjs");
    const esbuild = await import("esbuild");
    await esbuild.build({ ...(build.HOOK_BUNDLE_OPTIONS as object), outfile: bundle, write: true });
    const certs = mintCerts(dir, work);

    const hook = spawn(process.execPath, ["--max-old-space-size=128", "--max-semi-space-size=4", bundle, "--chain-dir", dir], {
      stdio: ["ignore", "pipe", "pipe", "pipe"],
      detached: true,
      env: { PATH: process.env.PATH ?? "/usr/bin:/bin" } as unknown as NodeJS.ProcessEnv,
    });
    child = hook;
    const fd3 = hook.stdio[3] as unknown as NodeJS.ReadWriteStream;
    const decoder = new FrameDecoder(HookMessageSchema);
    fd3.on("data", (c: Buffer) => received.push(...decoder.push(c)));
    fd3.write(
      encodeFrame({
        v: CHANNEL_PROTOCOL_VERSION,
        type: "handshake",
        session: {
          binding: {
            sessionId: "00000001-0000-4000-8000-000000000001",
            workspaceId: "00000002-0000-4000-8000-000000000002",
            conversationId: "00000003-0000-4000-8000-000000000003",
            requesterUserId: "00000004-0000-4000-8000-000000000004",
          },
          repositories: ["acme/widgets"],
          repositoryIds: [4242],
          defaultBranch: "trunk",
          credentialStandIn: "soleur-stand-in-synthesized",
        },
        subkey: Buffer.alloc(32, 1).toString("base64"),
        routerVerifier: routerCredentialVerifier(ROUTER),
      }),
    );
    // No injector binary at /app/bin/egress-injector here (or one that cannot start without its config): the hook reports it
    // and keeps serving, refusing everything, until it is disposed.
    const deadline = Date.now() + 30_000;
    while (!received.some((m) => m.type === "fault") && Date.now() < deadline && hook.exitCode === null) await new Promise((r) => setTimeout(r, 50));
    Object.assign(globalThis, { __hookBootCerts: { ...certs, sock: join(dir, CHAIN_FILES.hookSocket) } });
  }, 120_000);

  afterAll(() => {
    try {
      if (child?.pid) process.kill(-child.pid, "SIGKILL");
    } catch {
      // Already gone.
    }
    rmSync(root, { recursive: true, force: true });
  });

  it("is alive, and reported the missing injector with a closed-set fault op (no error text)", () => {
    expect(child?.exitCode).toBeNull();
    const faults = received.filter((m) => m.type === "fault").map((m) => (m as { op: string }).op);
    expect(faults.length).toBeGreaterThan(0);
    expect(["injector-spawn", "injector-exit"]).toContain(faults[0]);
  });

  it("serves TransformService over mTLS on <chain dir>/hook.sock: a CONNECT is refused (dead), TransformResponse is CONTINUE", async () => {
    const { serverRoot, clientCert, clientKey, sock } = (globalThis as unknown as { __hookBootCerts: { serverRoot: Buffer; clientCert: Buffer; clientKey: Buffer; sock: string } }).__hookBootCerts;
    const svc = loadTransformService(readFileSync(join(APP, "server/egress-adapters/iron-proxy/transform.proto"), "utf8"));
    const client = new grpc.Client(`unix:${sock}`, grpc.credentials.createSsl(serverRoot, clientKey, clientCert), {
      "grpc.ssl_target_name_override": "egress-hook",
      "grpc.default_authority": "egress-hook",
    });
    const call = <Req, Res>(m: { path: string; requestSerialize: (r: Req) => Buffer; responseDeserialize: (b: Buffer) => Res }, req: Req) =>
      new Promise<Res>((resolve, reject) => {
        client.makeUnaryRequest(m.path, m.requestSerialize, m.responseDeserialize, req, new grpc.Metadata(), { deadline: Date.now() + 10_000 }, (err, res) =>
          err ? reject(err) : resolve(res as Res),
        );
      });
    try {
      const res = await call<Parameters<typeof svc.TransformRequest.requestSerialize>[0], TransformRequestResponse>(svc.TransformRequest, {
        context: { sni: "api.github.com" },
        request: { method: "CONNECT", url: "//api.github.com:443", host: "api.github.com:443", headers: { "Proxy-Authorization": { values: [ROUTER] } } },
      });
      expect(res.action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
      const r2 = await call<Parameters<typeof svc.TransformResponse.requestSerialize>[0], TransformResponseResponse>(svc.TransformResponse, {});
      expect(r2.action).toBe(TransformAction.TRANSFORM_ACTION_CONTINUE);
    } finally {
      client.close();
    }
  }, 30_000);

  it("a client without the session's client certificate is refused at the handshake", async () => {
    const { serverRoot, sock } = (globalThis as unknown as { __hookBootCerts: { serverRoot: Buffer; sock: string } }).__hookBootCerts;
    const svc = loadTransformService(readFileSync(join(APP, "server/egress-adapters/iron-proxy/transform.proto"), "utf8"));
    const client = new grpc.Client(`unix:${sock}`, grpc.credentials.createSsl(serverRoot), { "grpc.ssl_target_name_override": "egress-hook", "grpc.default_authority": "egress-hook" });
    try {
      const err = await new Promise<unknown>((resolve) => {
        client.makeUnaryRequest(svc.TransformResponse.path, svc.TransformResponse.requestSerialize, svc.TransformResponse.responseDeserialize, {}, new grpc.Metadata(), { deadline: Date.now() + 5_000 }, (e) => resolve(e));
      });
      expect(err).toBeTruthy();
    } finally {
      client.close();
    }
  }, 30_000);

  it("closing the channel (fd 3) ends the hook and its group", async () => {
    (child?.stdio[3] as unknown as NodeJS.WritableStream).end();
    const deadline = Date.now() + 10_000;
    while (child?.exitCode === null && child?.signalCode === null && Date.now() < deadline) await new Promise((r) => setTimeout(r, 50));
    expect(child?.exitCode !== null || child?.signalCode !== null).toBe(true);
  }, 15_000);
});
