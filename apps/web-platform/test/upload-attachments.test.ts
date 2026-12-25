import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";

// Mock uploadWithProgress so we don't hit real XHR.
const mockUpload = vi.fn();
vi.mock("@/lib/upload-with-progress", () => ({
  uploadWithProgress: (url: string, file: File, contentType: string, onProgress: (p: number) => void) => {
    return mockUpload(url, file, contentType, onProgress);
  },
}));

// Mock Sentry so we can assert captureException is invoked on failure.
const mockSentry = vi.fn();
vi.mock("@sentry/nextjs", () => ({
  captureException: (err: unknown) => mockSentry(err),
}));

import { uploadPendingFiles } from "@/lib/upload-attachments";
import { validateFiles } from "@/lib/validate-files";

function fakePresignOk(file: File) {
  return {
    ok: true,
    json: async () => ({
      uploadUrl: `https://storage.example.com/upload/${file.name}`,
      storagePath: `uploads/${file.name}`,
    }),
  } as Response;
}

function fakePresignErr(status: number) {
  return {
    ok: false,
    status,
    json: async () => ({ error: "presign boom" }),
  } as Response;
}

describe("uploadPendingFiles", () => {
  // Cast sidesteps vi.spyOn's stricter generic on `typeof globalThis`
  // (which does not always expose `fetch` as a valid key).
  let fetchSpy: ReturnType<typeof vi.fn>;

  beforeEach(() => {
    mockUpload.mockReset();
    mockSentry.mockReset();
    fetchSpy = vi.spyOn(
      globalThis as unknown as { fetch: typeof fetch },
      "fetch",
    ) as unknown as ReturnType<typeof vi.fn>;
    mockUpload.mockImplementation(() => ({
      promise: Promise.resolve(),
      xhr: {} as XMLHttpRequest,
    }));
  });

  afterEach(() => {
    fetchSpy.mockRestore();
  });

  it("tells the caller that a file was refused because the session ended, and only then", async () => {
    vi.spyOn(console, "warn").mockImplementation(() => {});
    const onSignedOut = vi.fn();
    const files = [new File(["a"], "a.png", { type: "image/png" })];
    fetchSpy.mockResolvedValue(fakePresignErr(500));
    await uploadPendingFiles(files, "c", { onSignedOut });
    expect(onSignedOut).not.toHaveBeenCalled();
    fetchSpy.mockResolvedValue(fakePresignErr(401));
    await uploadPendingFiles(files, "c", { onSignedOut });
    expect(onSignedOut).toHaveBeenCalledTimes(1);
  });

  it("a .md staged via validateFiles (Concierge / first-run path) presigns and uploads as text/markdown", async () => {
    // The first-run composer stages files through validateFiles, which
    // canonicalizes a browser-reported "" type; uploadPendingFiles then reads
    // `file.type` unchanged, so the canonical type reaches presign + the PUT.
    const raw = new File(["# notes"], "onboarding-notes.md", { type: "" });
    const { valid } = validateFiles([raw], 0);
    expect(valid).toHaveLength(1);

    fetchSpy.mockResolvedValueOnce(fakePresignOk(valid[0]!));
    const refs = await uploadPendingFiles(valid, "conv-1");

    const presignBody = JSON.parse(fetchSpy.mock.calls[0]![1].body as string);
    expect(presignBody.contentType).toBe("text/markdown");
    expect(mockUpload).toHaveBeenCalledWith(
      expect.any(String),
      valid[0],
      "text/markdown",
      expect.any(Function),
    );
    expect(refs[0]).toMatchObject({ filename: "onboarding-notes.md", contentType: "text/markdown" });
  });

  it("presigns and uploads each file, returning AttachmentRefs in order", async () => {
    const fileA = new File(["a".repeat(10)], "a.png", { type: "image/png" });
    const fileB = new File(["b".repeat(20)], "b.pdf", { type: "application/pdf" });

    fetchSpy.mockResolvedValueOnce(fakePresignOk(fileA));
    fetchSpy.mockResolvedValueOnce(fakePresignOk(fileB));

    const refs = await uploadPendingFiles([fileA, fileB], "conv-1");

    // Two presign POSTs hit /api/attachments/presign.
    expect(fetchSpy).toHaveBeenCalledTimes(2);
    const firstCallArgs = fetchSpy.mock.calls[0];
    expect(firstCallArgs[0]).toBe("/api/attachments/presign");
    const firstInit = firstCallArgs[1] as RequestInit;
    const firstBody = JSON.parse(firstInit.body as string);
    expect(firstBody).toMatchObject({
      filename: "a.png",
      contentType: "image/png",
      sizeBytes: fileA.size,
      conversationId: "conv-1",
    });

    // Two successful AttachmentRefs returned in input order.
    expect(refs).toHaveLength(2);
    expect(refs[0]).toMatchObject({
      storagePath: "uploads/a.png",
      filename: "a.png",
      contentType: "image/png",
      sizeBytes: fileA.size,
    });
    expect(refs[1]).toMatchObject({
      storagePath: "uploads/b.pdf",
      filename: "b.pdf",
    });
    // Both files hit uploadWithProgress.
    expect(mockUpload).toHaveBeenCalledTimes(2);
  });

  it("skips files whose presign fails but returns the successful ones (no throw)", async () => {
    const fileA = new File(["a"], "a.png", { type: "image/png" });
    const fileB = new File(["b"], "b.png", { type: "image/png" });

    fetchSpy.mockResolvedValueOnce(fakePresignErr(500));
    fetchSpy.mockResolvedValueOnce(fakePresignOk(fileB));

    const refs = await uploadPendingFiles([fileA, fileB], "conv-2");

    expect(refs).toHaveLength(1);
    expect(refs[0]?.filename).toBe("b.png");
    expect(mockUpload).toHaveBeenCalledTimes(1); // Only the successful presign uploaded.
  });

  it("returns an empty array when every presign fails", async () => {
    const fileA = new File(["a"], "a.png", { type: "image/png" });
    fetchSpy.mockResolvedValueOnce(fakePresignErr(500));

    const refs = await uploadPendingFiles([fileA], "conv-3");
    expect(refs).toEqual([]);
    expect(mockUpload).not.toHaveBeenCalled();
  });

  it("invokes onProgress with fileIndex and percent for each upload", async () => {
    const fileA = new File(["a"], "a.png", { type: "image/png" });
    const fileB = new File(["b"], "b.png", { type: "image/png" });

    fetchSpy.mockResolvedValueOnce(fakePresignOk(fileA));
    fetchSpy.mockResolvedValueOnce(fakePresignOk(fileB));

    mockUpload.mockImplementation(
      (_url: string, _file: File, _ct: string, onProgress: (p: number) => void) => {
        onProgress(50);
        onProgress(100);
        return { promise: Promise.resolve(), xhr: {} as XMLHttpRequest };
      },
    );

    const progressCalls: Array<[number, number]> = [];
    await uploadPendingFiles([fileA, fileB], "conv-4", {
      onProgress: (i, p) => progressCalls.push([i, p]),
    });

    expect(progressCalls).toEqual([
      [0, 50],
      [0, 100],
      [1, 50],
      [1, 100],
    ]);
  });

  it("propagates partial success when a storage upload rejects", async () => {
    const fileA = new File(["a"], "a.png", { type: "image/png" });
    const fileB = new File(["b"], "b.png", { type: "image/png" });

    fetchSpy.mockResolvedValueOnce(fakePresignOk(fileA));
    fetchSpy.mockResolvedValueOnce(fakePresignOk(fileB));

    mockUpload
      .mockImplementationOnce(() => ({
        promise: Promise.reject(new Error("storage 503")),
        xhr: {} as XMLHttpRequest,
      }))
      .mockImplementationOnce(() => ({
        promise: Promise.resolve(),
        xhr: {} as XMLHttpRequest,
      }));

    const refs = await uploadPendingFiles([fileA, fileB], "conv-5");
    expect(refs).toHaveLength(1);
    expect(refs[0]?.filename).toBe("b.png");
  });

  it("logs a [kb-chat] warning and reports to Sentry on per-file failure (#2384 5D)", async () => {
    const fileA = new File(["a"], "a.png", { type: "image/png" });
    fetchSpy.mockResolvedValueOnce(fakePresignErr(500));
    const warnSpy = vi.spyOn(console, "warn").mockImplementation(() => {});

    try {
      const refs = await uploadPendingFiles([fileA], "conv-6");
      expect(refs).toEqual([]);
      expect(warnSpy).toHaveBeenCalled();
      const [msg, ctx] = warnSpy.mock.calls[0];
      expect(String(msg)).toContain("[kb-chat]");
      expect(ctx).toMatchObject({ filename: "a.png" });
      expect(mockSentry).toHaveBeenCalledTimes(1);
      expect((mockSentry.mock.calls[0][0] as Error).message).toContain("[kb-chat]");
    } finally {
      warnSpy.mockRestore();
    }
  });

  describe("cancellation and per-file results (first-run deadline salvage)", () => {
    it("onUploaded fires once per finished file, in order, with the ref", async () => {
      const fileA = new File(["a"], "a.png", { type: "image/png" });
      const fileB = new File(["b"], "b.png", { type: "image/png" });
      fetchSpy.mockResolvedValueOnce(fakePresignOk(fileA));
      fetchSpy.mockResolvedValueOnce(fakePresignOk(fileB));
      const seen: string[] = [];
      const refs = await uploadPendingFiles([fileA, fileB], "conv-7", {
        onUploaded: (ref) => seen.push(ref.filename),
      });
      expect(seen).toEqual(["a.png", "b.png"]);
      expect(refs.map((r) => r.filename)).toEqual(["a.png", "b.png"]);
    });

    it("onUploaded does NOT fire for a failed file", async () => {
      const fileA = new File(["a"], "a.png", { type: "image/png" });
      const fileB = new File(["b"], "b.png", { type: "image/png" });
      fetchSpy.mockResolvedValueOnce(fakePresignErr(500));
      fetchSpy.mockResolvedValueOnce(fakePresignOk(fileB));
      const seen: string[] = [];
      await uploadPendingFiles([fileA, fileB], "conv-8", {
        onUploaded: (ref) => seen.push(ref.filename),
      });
      expect(seen).toEqual(["b.png"]);
    });

    it("an already-aborted signal presigns nothing and returns []", async () => {
      const fileA = new File(["a"], "a.png", { type: "image/png" });
      const ac = new AbortController();
      ac.abort();
      const refs = await uploadPendingFiles([fileA], "conv-9", { signal: ac.signal });
      expect(refs).toEqual([]);
      expect(fetchSpy).not.toHaveBeenCalled();
      expect(mockUpload).not.toHaveBeenCalled();
    });

    it("aborting after file 1 finishes: file 2 is never presigned and file 1's ref is returned", async () => {
      const fileA = new File(["a"], "a.png", { type: "image/png" });
      const fileB = new File(["b"], "b.png", { type: "image/png" });
      fetchSpy.mockResolvedValueOnce(fakePresignOk(fileA));
      fetchSpy.mockResolvedValueOnce(fakePresignOk(fileB));
      const ac = new AbortController();
      const refs = await uploadPendingFiles([fileA, fileB], "conv-10", {
        signal: ac.signal,
        onUploaded: () => ac.abort(),
      });
      expect(fetchSpy).toHaveBeenCalledTimes(1);
      expect(mockUpload).toHaveBeenCalledTimes(1);
      expect(refs.map((r) => r.filename)).toEqual(["a.png"]);
    });

    it("aborting mid-PUT aborts the in-flight XHR, adds no ref and reports nothing to Sentry", async () => {
      const fileA = new File(["a"], "a.png", { type: "image/png" });
      fetchSpy.mockResolvedValueOnce(fakePresignOk(fileA));
      const xhrAbort = vi.fn();
      let rejectPut!: (e: Error) => void;
      mockUpload.mockImplementationOnce(() => ({
        promise: new Promise<void>((_, rej) => (rejectPut = rej)),
        xhr: { abort: xhrAbort } as unknown as XMLHttpRequest,
      }));
      const warnSpy = vi.spyOn(console, "warn").mockImplementation(() => {});
      try {
        const ac = new AbortController();
        const onUploaded = vi.fn();
        const p = uploadPendingFiles([fileA], "conv-11", { signal: ac.signal, onUploaded });
        await vi.waitFor(() => expect(mockUpload).toHaveBeenCalledTimes(1));
        ac.abort();
        expect(xhrAbort).toHaveBeenCalledTimes(1);
        rejectPut(new Error("Upload cancelled"));
        expect(await p).toEqual([]);
        expect(onUploaded).not.toHaveBeenCalled();
        expect(mockSentry).not.toHaveBeenCalled();
      } finally {
        warnSpy.mockRestore();
      }
    });

    it("the presign fetch carries the signal so an in-flight presign is cancelled too", async () => {
      const fileA = new File(["a"], "a.png", { type: "image/png" });
      fetchSpy.mockResolvedValueOnce(fakePresignOk(fileA));
      const ac = new AbortController();
      await uploadPendingFiles([fileA], "conv-12", { signal: ac.signal });
      expect((fetchSpy.mock.calls[0]![1] as RequestInit).signal).toBe(ac.signal);
    });
  });
});

describe("validateFiles — PDF size cap (#3332)", () => {
  it("rejects 25 MB application/pdf with a 24 MB-keyed message", () => {
    const big = new File([new Uint8Array(25 * 1024 * 1024)], "big.pdf", {
      type: "application/pdf",
    });
    const { valid, error } = validateFiles([big], 0);
    expect(valid).toHaveLength(0);
    expect(error).toBeDefined();
    expect(error).toContain("24 MB");
  });

  it("accepts a 19 MB application/pdf (below both PDF cap and chat-attachment cap)", () => {
    const ok = new File([new Uint8Array(19 * 1024 * 1024)], "ok.pdf", {
      type: "application/pdf",
    });
    const { valid, error } = validateFiles([ok], 0);
    expect(valid).toHaveLength(1);
    expect(error).toBeUndefined();
  });

  it("rejects a 21 MB image/png with the canonical 20 MB message (PDF-specific gating)", () => {
    const big = new File([new Uint8Array(21 * 1024 * 1024)], "big.png", {
      type: "image/png",
    });
    const { valid, error } = validateFiles([big], 0);
    expect(valid).toHaveLength(0);
    expect(error).toBeDefined();
    expect(error).toContain("20 MB");
    expect(error).not.toContain("24 MB");
  });

  it("accepts a 19 MB image/png", () => {
    const ok = new File([new Uint8Array(19 * 1024 * 1024)], "ok.png", {
      type: "image/png",
    });
    const { valid, error } = validateFiles([ok], 0);
    expect(valid).toHaveLength(1);
    expect(error).toBeUndefined();
  });
});
