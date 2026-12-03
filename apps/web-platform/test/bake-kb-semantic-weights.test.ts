import { describe, it, expect, beforeEach, afterEach } from "vitest";
import { createHash } from "node:crypto";
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync } from "node:fs";
import os from "node:os";
import path from "node:path";
import { ReadableStream } from "node:stream/web";
import {
  bakeModelWeights,
  fetchWithValidatedRedirects,
  validateDownloadUrl,
} from "../scripts/bake-kb-semantic-weights.mjs";

function makeStreamResponse(
  body: Buffer,
  opts: { status?: number; headers?: Record<string, string> } = {},
): Response {
  const stream = new ReadableStream<Uint8Array>({
    start(controller) {
      controller.enqueue(new Uint8Array(body));
      controller.close();
    },
  });
  return new Response(stream as unknown as BodyInit, {
    status: opts.status ?? 200,
    headers: opts.headers ?? { "content-length": String(body.byteLength) },
  });
}

describe("bake-kb-semantic-weights.mjs (build-time weight downloader security)", () => {
  let tmpDir: string;

  beforeEach(() => {
    tmpDir = mkdtempSync(path.join(os.tmpdir(), "kb-bake-test-"));
  });

  afterEach(() => {
    rmSync(tmpDir, { recursive: true, force: true });
  });

  it("enforces HTTPS, port 443, empty userinfo, and strict Hugging Face host allowlist", () => {
    expect(validateDownloadUrl("https://huggingface.co/Xenova/all-MiniLM-L6-v2/resolve/rev/config.json").hostname).toBe("huggingface.co");
    expect(validateDownloadUrl("https://cdn-lfs.hf.co/blob/abc").hostname).toBe("cdn-lfs.hf.co");
    expect(() => validateDownloadUrl("http://huggingface.co/file")).toThrowError(/non-HTTPS/i);
    expect(() => validateDownloadUrl("https://huggingface.co:8443/file")).toThrowError(/non-443/i);
    expect(() => validateDownloadUrl("https://user:pass@huggingface.co/file")).toThrowError(/userinfo/i);
    expect(() => validateDownloadUrl("https://evil-huggingface.co/file")).toThrowError(/allowlist/i);
    expect(() => validateDownloadUrl("https://169.254.169.254/latest/meta-data")).toThrowError(/allowlist/i);
  });

  it("follows validated HF redirects manually and rejects off-host or excessive redirects", async () => {
    let calls = 0;
    const okFetch: typeof fetch = async (input, init) => {
      const url = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
      expect(init?.redirect).toBe("manual");
      expect(init?.credentials).toBe("omit");
      calls++;
      if (calls === 1) {
        return new Response(null, {
          status: 302,
          headers: { location: "https://cdn-lfs.hf.co/obj/123" },
        });
      }
      expect(url).toBe("https://cdn-lfs.hf.co/obj/123");
      return makeStreamResponse(Buffer.from("ok"));
    };
    const res = await fetchWithValidatedRedirects("https://huggingface.co/a/b", okFetch);
    expect(res.status).toBe(200);
    expect(calls).toBe(2);

    // Off-host redirect must fail closed
    const evilRedirectFetch = async () =>
      new Response(null, { status: 302, headers: { location: "https://evil.example.com/steal" } });
    await expect(
      fetchWithValidatedRedirects("https://huggingface.co/a/b", evilRedirectFetch),
    ).rejects.toThrowError(/allowlist/i);

    // Exceeding 5 redirects must fail closed
    const loopFetch = async () =>
      new Response(null, { status: 302, headers: { location: "https://huggingface.co/loop" } });
    await expect(
      fetchWithValidatedRedirects("https://huggingface.co/loop", loopFetch),
    ).rejects.toThrowError(/exceeded 5 redirects/i);
  });

  it("bakes SHA256-verified files + parent NOTICE with 0755/0644 perms and refuses byte/SHA tampering", async () => {
    const cfgBytes = Buffer.from('{"hidden_size":384}\n');
    const onnxBytes = Buffer.from("FAKE_ONNX_QUANTIZED_PAYLOAD");
    const manifest = {
      "Xenova/test-mini": {
        modelId: "Xenova/test-mini",
        license: "Apache-2.0",
        revision: "0123456789abcdef0123456789abcdef01234567",
        dimensions: 384,
        pooling: "mean",
        normalize: true,
        queryPrefix: "",
        files: [
          {
            path: "config.json",
            bytes: cfgBytes.byteLength,
            sha256: createHash("sha256").update(cfgBytes).digest("hex"),
          },
          {
            path: "onnx/model_quantized.onnx",
            bytes: onnxBytes.byteLength,
            sha256: createHash("sha256").update(onnxBytes).digest("hex"),
          },
        ],
      },
    };

    const targetDir = path.join(tmpDir, "models");
    const goodFetch = async (url: string) => {
      if (url.endsWith("/config.json")) return makeStreamResponse(cfgBytes);
      if (url.endsWith("/onnx/model_quantized.onnx")) return makeStreamResponse(onnxBytes);
      return new Response("not found", { status: 404 });
    };

    const verified = await bakeModelWeights(targetDir, {
      modelId: "Xenova/test-mini",
      manifest,
      fetchImpl: goodFetch,
    });
    expect(verified.ok).toBe(true);
    expect(verified.filesVerified).toBe(2);
    expect(existsSync(path.join(targetDir, "NOTICE"))).toBe(true);
    expect(existsSync(path.join(targetDir, "Xenova", "test-mini", "NOTICE"))).toBe(false);
    expect(readFileSync(path.join(targetDir, "NOTICE"), "utf8")).toContain("LGPL-3.0-or-later");
    expect(statSync(path.join(targetDir, "Xenova", "test-mini")).mode & 0o777).toBe(0o755);
    expect(statSync(path.join(targetDir, "Xenova", "test-mini", "config.json")).mode & 0o777).toBe(0o644);

    // Tampered SHA256 (same length) must fail and leave zero staged file behind
    const tamperTarget = path.join(tmpDir, "models-tamper");
    const tamperedCfg = Buffer.from('{"hidden_size":999}\n');
    await expect(
      bakeModelWeights(tamperTarget, {
        modelId: "Xenova/test-mini",
        manifest,
        fetchImpl: async (url: string) =>
          url.endsWith("/config.json") ? makeStreamResponse(tamperedCfg) : makeStreamResponse(onnxBytes),
      }),
    ).rejects.toThrowError(/sha256 mismatch/i);
    expect(existsSync(path.join(tamperTarget, "Xenova", "test-mini", "config.json"))).toBe(false);
    // No leaked .tmp-* staging files left behind in target directory
    expect(readdirSync(path.join(tamperTarget, "Xenova", "test-mini"))).toEqual([]);

    // Oversized stream (no Content-Length) must abort before full write
    const overTarget = path.join(tmpDir, "models-over");
    await expect(
      bakeModelWeights(overTarget, {
        modelId: "Xenova/test-mini",
        manifest,
        fetchImpl: async () =>
          makeStreamResponse(Buffer.alloc(cfgBytes.byteLength + 10, 0x41), { headers: {} }),
      }),
    ).rejects.toThrowError(/exceeded pinned/i);

    // Oversized Content-Length header must fail immediately
    const overClTarget = path.join(tmpDir, "models-over-cl");
    await expect(
      bakeModelWeights(overClTarget, {
        modelId: "Xenova/test-mini",
        manifest,
        fetchImpl: async () =>
          makeStreamResponse(cfgBytes, { headers: { "content-length": String(cfgBytes.byteLength + 100) } }),
      }),
    ).rejects.toThrowError(/content-length/i);

    // Truncated/short stream must fail pinned byte-size verification
    const shortTarget = path.join(tmpDir, "models-short");
    await expect(
      bakeModelWeights(shortTarget, {
        modelId: "Xenova/test-mini",
        manifest,
        fetchImpl: async () => makeStreamResponse(cfgBytes.subarray(0, 4)),
      }),
    ).rejects.toThrowError(/E_WEIGHT_SIZE_MISMATCH/i);

    // Non-2xx HTTP response must fail closed
    const httpErrTarget = path.join(tmpDir, "models-404");
    await expect(
      bakeModelWeights(httpErrTarget, {
        modelId: "Xenova/test-mini",
        manifest,
        fetchImpl: async () => new Response("nope", { status: 404 }),
      }),
    ).rejects.toThrowError(/HTTP 404/i);
  });
});
