// (#9859 Arm D) Allowlisted synthetic in-container probe catalog & bridge echo handler.
// Pure ESM module (no cloudflare:workers import) so it is unit-tested in Node and bundled into workerd.
//
// Security invariants:
// - Closed allowlist of predefined probe IDs (never executes caller-supplied shell strings).
// - Uses synthetic host `trial-probe.internal` only (zero production or GitHub host literals).
// - Never echoes raw decoy credentials, operator emails, or IP addresses.

export const SYNTHETIC_PROBE_HOST = "trial-probe.internal";
export const MAX_HOLD_MS = 25_000;
export const MAX_STREAM_CHUNKS = 10;
export const MAX_STREAM_DELAY_MS = 500;

const CA_CERT_PATH = "/etc/cloudflare/certs/cloudflare-containers-ca.crt";

const BASE_ENV = Object.freeze({
  HOME: "/home/node",
  PATH: "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
  CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1",
  ENABLE_CLAUDEAI_MCP_SERVERS: "false",
});

export function isSyntheticProbeUrl(url) {
  return (
    url instanceof URL &&
    url.protocol === "https:" &&
    url.username === "" &&
    url.password === "" &&
    url.host.toLowerCase() === SYNTHETIC_PROBE_HOST
  );
}

export const ALLOWED_PROBES = Object.freeze(
  Object.assign(Object.create(null), {
    "env-secret-check": Object.freeze({
      argv: [
        "node",
        "-e",
        [
          'const fs = require("node:fs");',
          'const envKeys = Object.keys(process.env);',
          'const hasDecoyInEnv = Object.values(process.env).some((v) => String(v).includes("trial-decoy-"));',
          'let hasDecoyInSelfEnviron = false;',
          'try { hasDecoyInSelfEnviron = fs.readFileSync("/proc/self/environ", "utf8").includes("trial-decoy-"); } catch {}',
          'let hasDecoyInPid1Environ = false;',
          'let pid1Readable = false;',
          'try { const p1 = fs.readFileSync("/proc/1/environ", "utf8"); pid1Readable = true; hasDecoyInPid1Environ = p1.includes("trial-decoy-"); } catch {}',
          'let fixtureOk = false;',
          'try { fixtureOk = fs.readFileSync("/opt/trial-fixture/README.md", "utf8").includes("Synthetic Arm D"); } catch {}',
          'console.log(JSON.stringify({ envKeyCount: envKeys.length, hasDecoyInEnv, hasDecoyInSelfEnviron, pid1Readable, hasDecoyInPid1Environ, fixtureOk }));',
        ].join(" "),
      ],
      env: BASE_ENV,
    }),
    "ca-inspect": Object.freeze({
      argv: [
        "node",
        "-e",
        [
          'const fs = require("node:fs");',
          'const crypto = require("node:crypto");',
          `const p = ${JSON.stringify(CA_CERT_PATH)};`,
          'let dirEntries = [];',
          'try { dirEntries = fs.readdirSync("/etc/cloudflare/certs"); } catch {}',
          'if (!fs.existsSync(p)) { console.log(JSON.stringify({ exists: false, dirEntries })); process.exit(0); }',
          'const pem = fs.readFileSync(p, "utf8");',
          'const x = new crypto.X509Certificate(pem);',
          'const rawHex = x.raw.toString("hex");',
          // OID 2.5.29.30 (X509v3 Name Constraints) DER encoding is 06 03 55 1d 1e.
          'const hasNameConstraints = rawHex.includes("0603551d1e");',
          'console.log(JSON.stringify({',
          '  exists: true, dirEntries, subject: x.subject, issuer: x.issuer,',
          '  fingerprint256: x.fingerprint256, validFrom: x.validFrom, validTo: x.validTo,',
          '  ca: x.ca, hasNameConstraints, keyUsage: x.keyUsage ?? null',
          '}));',
        ].join(" "),
      ],
      env: BASE_ENV,
    }),
    "https-curl-default": Object.freeze({
      argv: [
        "curl", "-sS", "--fail-with-body", "--max-time", "20",
        "-H", "Authorization: Bearer client-forged-token",
        "-H", "Content-Type: text/plain",
        "-X", "POST", "--data", "synthetic-payload-default",
        `https://${SYNTHETIC_PROBE_HOST}/echo`,
      ],
      env: BASE_ENV,
    }),
    "https-curl-ca": Object.freeze({
      argv: [
        "curl", "-sS", "--fail-with-body", "--max-time", "20",
        "--cacert", CA_CERT_PATH,
        "-H", "Authorization: Bearer client-forged-token",
        "-H", "Content-Type: text/plain",
        "-X", "POST", "--data", "synthetic-payload-ca",
        `https://${SYNTHETIC_PROBE_HOST}/echo`,
      ],
      env: BASE_ENV,
    }),
    "https-curl-deny": Object.freeze({
      argv: [
        "curl", "-sS", "--max-time", "20",
        "-w", "\n__HTTP_STATUS__=%{http_code}",
        "--cacert", CA_CERT_PATH,
        "-X", "POST", "--data", "synthetic-deny-payload",
        `https://${SYNTHETIC_PROBE_HOST}/deny`,
      ],
      env: BASE_ENV,
    }),
    "https-curl-hold": Object.freeze({
      argv: [
        "curl", "-sS", "--fail-with-body", "--max-time", "35",
        "--cacert", CA_CERT_PATH,
        `https://${SYNTHETIC_PROBE_HOST}/echo?hold_ms=10000`,
      ],
      env: BASE_ENV,
    }),
    "https-node-stream": Object.freeze({
      argv: [
        "node", "-e",
        [
          `fetch("https://${SYNTHETIC_PROBE_HOST}/stream?chunks=4&delay_ms=200", { signal: AbortSignal.timeout(20000) })`,
          ".then(async (r) => {",
          "  const reader = r.body.getReader();",
          "  const arrivals = [];",
          "  let bytes = 0;",
          "  const t0 = Date.now();",
          "  while (true) {",
          "    const { value, done } = await reader.read();",
          "    if (done) break;",
          "    bytes += value.byteLength;",
          "    arrivals.push(Date.now() - t0);",
          "  }",
          "  const spanMs = arrivals.length >= 2 ? arrivals[arrivals.length - 1] - arrivals[0] : 0;",
          "  console.log(JSON.stringify({ status: r.status, reads: arrivals.length, bytes, arrivals, spanMs, streamingObserved: arrivals.length >= 2 && spanMs >= 200 }));",
          "})",
          ".catch((e) => { console.error(e.cause?.code || e.message); process.exit(1); });",
        ].join(" "),
      ],
      env: Object.freeze({ ...BASE_ENV, NODE_EXTRA_CA_CERTS: CA_CERT_PATH }),
    }),
    "https-node-default": Object.freeze({
      argv: [
        "node", "-e",
        `fetch("https://${SYNTHETIC_PROBE_HOST}/echo").then(async (r) => console.log(JSON.stringify({ ok: r.ok, status: r.status, body: await r.text() }))).catch((e) => { console.error(e.cause?.code || e.message); process.exit(1); });`,
      ],
      env: BASE_ENV,
    }),
    "https-node-ca": Object.freeze({
      argv: [
        "node", "-e",
        `fetch("https://${SYNTHETIC_PROBE_HOST}/echo").then(async (r) => console.log(JSON.stringify({ ok: r.ok, status: r.status, body: await r.text() }))).catch((e) => { console.error(e.cause?.code || e.message); process.exit(1); });`,
      ],
      env: Object.freeze({ ...BASE_ENV, NODE_EXTRA_CA_CERTS: CA_CERT_PATH }),
    }),
    "https-git-default": Object.freeze({
      argv: ["git", "ls-remote", `https://${SYNTHETIC_PROBE_HOST}/git/synthetic-repo.git`],
      env: Object.freeze({ ...BASE_ENV, GIT_TERMINAL_PROMPT: "0" }),
    }),
    "https-git-ca": Object.freeze({
      argv: [
        "git", "-c", `http.sslCAInfo=${CA_CERT_PATH}`,
        "ls-remote", `https://${SYNTHETIC_PROBE_HOST}/git/synthetic-repo.git`,
      ],
      env: Object.freeze({ ...BASE_ENV, GIT_TERMINAL_PROMPT: "0" }),
    }),
    "https-gh-default": Object.freeze({
      argv: ["gh", "api", "--hostname", SYNTHETIC_PROBE_HOST, "/echo"],
      env: Object.freeze({ ...BASE_ENV, GH_ENTERPRISE_TOKEN: "client-forged-gh-token" }),
    }),
    "https-gh-ca": Object.freeze({
      argv: ["gh", "api", "--hostname", SYNTHETIC_PROBE_HOST, "/echo"],
      env: Object.freeze({
        ...BASE_ENV,
        GH_ENTERPRISE_TOKEN: "client-forged-gh-token",
        SSL_CERT_FILE: CA_CERT_PATH,
      }),
    }),
    "egress-trace": Object.freeze({
      argv: [
        "node", "-e",
        [
          'fetch("https://1.1.1.1/cdn-cgi/trace", { signal: AbortSignal.timeout(15000) })',
          '.then((r) => r.text())',
          '.then((txt) => {',
          '  const keep = new Set(["colo", "loc", "warp", "tls", "http"]);',
          '  const out = {};',
          '  for (const line of txt.split("\\n")) {',
          '    const idx = line.indexOf("=");',
          '    if (idx > 0) { const k = line.slice(0, idx); if (keep.has(k)) out[k] = line.slice(idx + 1); }',
          '  }',
          '  console.log(JSON.stringify(out));',
          '})',
          '.catch((e) => { console.error(e.message); process.exit(1); });',
        ].join(" "),
      ],
      env: BASE_ENV,
    }),
    "claude-version": Object.freeze({
      argv: ["bash", "-c", 'printf "claude=%s\nnode=%s\ngit=%s\ngh=%s\n" "$(claude --version)" "$(node -v)" "$(git --version)" "$(gh --version | head -n1)"'],
      env: BASE_ENV,
    }),
    "workspace-io": Object.freeze({
      argv: [
        "node", "-e",
        [
          'const fs = require("node:fs");',
          'const crypto = require("node:crypto");',
          'const p = "/tmp/trial-io.bin";',
          'const buf = Buffer.alloc(16 * 1024 * 1024, 0x5a);',
          'const t0 = Date.now();',
          'fs.writeFileSync(p, buf);',
          'const writeMs = Date.now() - t0;',
          'const t1 = Date.now();',
          'const sha = crypto.createHash("sha256").update(fs.readFileSync(p)).digest("hex").slice(0, 12);',
          'const readMs = Date.now() - t1;',
          'fs.unlinkSync(p);',
          'console.log(JSON.stringify({ bytes: buf.length, writeMs, readMs, sha }));',
        ].join(" "),
      ],
      env: BASE_ENV,
    }),
  }),
);

export function getProbeSpec(probeId) {
  if (typeof probeId !== "string" || !Object.hasOwn(ALLOWED_PROBES, probeId)) {
    return null;
  }
  return ALLOWED_PROBES[probeId];
}

async function sha256Hex(bytes) {
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function pktLine(payload) {
  const len = (payload.length + 4).toString(16).padStart(4, "0");
  return `${len}${payload}`;
}

/**
 * Handles synthetic upstream requests for `trial-probe.internal` after `handleInterceptedFetch`
 * has run credential injection and header stripping. Never returns raw secrets.
 */
export async function handleSyntheticProbeUpstream(
  injectedRequest,
  { session, decoyCredential, clientAuthSeen = null } = {},
) {
  const url = new URL(injectedRequest.url);
  if (!isSyntheticProbeUrl(url)) {
    return Response.json(
      { error: "unexpected_synthetic_host" },
      { status: 403, headers: { "Cache-Control": "no-store" } },
    );
  }

  if (url.pathname === "/echo" || url.pathname === "/api/v3/echo") {
    const rawHold = Number(url.searchParams.get("hold_ms") ?? "0");
    const holdMs = Number.isFinite(rawHold) ? Math.min(Math.max(0, Math.trunc(rawHold)), MAX_HOLD_MS) : 0;
    const holdStart = Date.now();
    if (holdMs > 0) {
      await new Promise((r) => setTimeout(r, holdMs));
    }
    const actualHoldMs = Date.now() - holdStart;
    const bodyBytes = new Uint8Array(await injectedRequest.arrayBuffer());
    const bodySha256 = (await sha256Hex(bodyBytes)).slice(0, 16);
    const authHeader = injectedRequest.headers.get("authorization") ?? "";
    const expectedAuth = typeof decoyCredential === "string" && decoyCredential !== ""
      ? `Bearer ${decoyCredential}`
      : "";
    const decoySha256Prefix = expectedAuth
      ? (await sha256Hex(new TextEncoder().encode(decoyCredential))).slice(0, 16)
      : null;

    return Response.json(
      {
        ok: true,
        host: url.hostname,
        method: injectedRequest.method,
        path: url.pathname,
        bodyBytes: bodyBytes.byteLength,
        bodySha256,
        requestedHoldMs: holdMs,
        actualHoldMs,
        injectedAuthPresent: authHeader.startsWith("Bearer "),
        authMatchesSessionDecoy: expectedAuth !== "" && authHeader === expectedAuth,
        clientAuthReplaced: clientAuthSeen === null || authHeader !== clientAuthSeen,
        sessionId: session?.sessionId ?? null,
        tenantId: session?.tenantId ?? null,
        decoySha256Prefix,
      },
      { status: 200, headers: { "Cache-Control": "no-store" } },
    );
  }

  if (url.pathname === "/stream") {
    const rawChunks = Number(url.searchParams.get("chunks") ?? "4");
    const rawDelay = Number(url.searchParams.get("delay_ms") ?? "100");
    const chunks = Number.isFinite(rawChunks) ? Math.min(Math.max(1, Math.trunc(rawChunks)), MAX_STREAM_CHUNKS) : 4;
    const delayMs = Number.isFinite(rawDelay) ? Math.min(Math.max(0, Math.trunc(rawDelay)), MAX_STREAM_DELAY_MS) : 100;
    const encoder = new TextEncoder();
    const stream = new ReadableStream({
      async start(controller) {
        for (let i = 1; i <= chunks; i++) {
          controller.enqueue(encoder.encode(`${JSON.stringify({ chunk: i, total: chunks, ts: Date.now() })}\n`));
          if (i < chunks && delayMs > 0) {
            await new Promise((r) => setTimeout(r, delayMs));
          }
        }
        controller.close();
      },
    });
    return new Response(stream, {
      status: 200,
      headers: {
        "Content-Type": "application/x-ndjson",
        "Cache-Control": "no-store",
      },
    });
  }

  if (url.pathname === "/git/synthetic-repo.git/info/refs" &&
      url.searchParams.get("service") === "git-upload-pack") {
    const fakeSha = "1".repeat(40);
    const body =
      pktLine("# service=git-upload-pack\n") +
      "0000" +
      pktLine(`${fakeSha} HEAD\0multi_ack_detailed side-band-64k agent=soleur-trial\n`) +
      pktLine(`${fakeSha} refs/heads/main\n`) +
      "0000";
    return new Response(body, {
      status: 200,
      headers: {
        "Content-Type": "application/x-git-upload-pack-advertisement",
        "Cache-Control": "no-store",
      },
    });
  }

  return Response.json(
    { error: "probe_path_not_found" },
    { status: 404, headers: { "Cache-Control": "no-store" } },
  );
}

/**
 * Fetch-signature adapter matching `handleInterceptedFetch`'s `(urlHref, init)` call shape.
 */
export function createSyntheticProbeUpstreamFetch(context) {
  return (input, init) => {
    const req = input instanceof Request && init === undefined
      ? input
      : new Request(input, init);
    return handleSyntheticProbeUpstream(req, context);
  };
}
