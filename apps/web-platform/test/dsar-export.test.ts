import { describe, it, expect, vi } from "vitest";
import { mkdtemp, readdir, readFile, rm, stat, unlink } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { randomUUID } from "node:crypto";

const { listAttachments, enumerateCoUploaderAttachments, readSnapshot } = vi.hoisted(() => ({
  listAttachments: vi.fn().mockResolvedValue({ data: [], error: null }),
  enumerateCoUploaderAttachments: vi.fn().mockResolvedValue([]),
  readSnapshot: vi.fn(),
}));

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => ({
    storage: { from: () => ({ list: listAttachments }) },
    rpc: readSnapshot,
    from: () => ({ update: () => ({ eq: () => ({ eq: async () => ({ error: null }) }) }) }),
  }),
  serverUrl: () => "https://supabase.test.local",
}));
vi.mock("../server/dsar-export-co-uploader", () => ({ enumerateCoUploaderAttachments }));

// Phase 2 unit tests for `apps/web-platform/server/dsar-export.ts` —
// covers the load-bearing cross-tenant invariant primitives:
//   - assertReadScope(rows, expectedUserId, tableName)
//   - CrossTenantViolation error type
//
// Per plan rev-2 AC12 + AC15 + FR9 + the silent-RLS learning
// `2026-04-12-silent-rls-failures-in-team-names.md`. Wider worker-level
// tests (happy path, archive flow, manifest serialization, per-file
// error policy) land in Phase 5 alongside the worker implementation;
// this file only exercises the Phase 2 skeleton.

import {
  assertReadScope,
  CrossTenantViolation,
  dsarStringify,
  buildArchiveToDisk,
  readDsarNoticeSnapshot,
  startDsarExportReaper,
  startDsarNoticeExportWorker,
} from "../server/dsar-export";
import {
  DSAR_TABLE_ALLOWLIST,
  DSAR_TABLE_EXCLUSIONS,
} from "../server/dsar-export-allowlist";

describe("DSAR notice export worker", () => {
  const claim = { id: randomUUID(), user_id: randomUUID(), owner_session_id: randomUUID() };

  it.each([
    { scenario: "no claimed job", data: [], calls: 1 },
    { scenario: "multiple returned claims", data: [claim, claim], calls: 1 },
    { scenario: "a missing session binding", data: [{ ...claim, owner_session_id: null }], calls: 1 },
    { scenario: "a missing snapshot", data: [claim], calls: 2 },
  ])("does not reach archive authority with $scenario", async ({ data, calls }) => {
    vi.useFakeTimers();
    readSnapshot.mockReset()
      .mockReturnValueOnce({ abortSignal: async () => ({ data, error: null }) })
      .mockReturnValueOnce({ abortSignal: async () => ({ data: null, error: null }) });
    const publish = vi.fn();
    const worker = startDsarNoticeExportWorker(publish);
    try {
      await vi.advanceTimersByTimeAsync(5_000);
      expect(readSnapshot).toHaveBeenCalledTimes(calls);
      expect(readSnapshot).toHaveBeenNthCalledWith(1, "claim_next_dsar_export_job", {
        p_claim_id: expect.any(String),
      });
      expect(publish).not.toHaveBeenCalled();
    } finally {
      await worker.stop();
      vi.useRealTimers();
    }
  });

  it.each([false, true])("honors the claim deadline after reading an empty projection (aborted %s)", async (aborted) => {
    vi.useFakeTimers();
    const controller = new AbortController();
    const timeout = vi.spyOn(AbortSignal, "timeout").mockReturnValue(controller.signal);
    readSnapshot.mockReset()
      .mockReturnValueOnce({ abortSignal: async () => ({ data: [claim], error: null }) })
      .mockReturnValueOnce({
        abortSignal: async () => {
          if (aborted) controller.abort();
          return { data: [], error: null };
        },
      });
    const publish = vi.fn();
    const worker = startDsarNoticeExportWorker(publish);
    try {
      await vi.advanceTimersByTimeAsync(5_000);
      expect(timeout).toHaveBeenCalledExactlyOnceWith(30 * 60 * 1_000);
      expect(publish).toHaveBeenCalledTimes(aborted ? 0 : 1);
      if (!aborted) {
        expect(publish).toHaveBeenCalledWith(
          expect.objectContaining({ jobId: claim.id }),
          expect.objectContaining({ rows: [] }),
          controller.signal,
        );
      }
    } finally {
      await worker.stop();
      timeout.mockRestore();
      vi.useRealTimers();
    }
  });
});

describe("legacy DSAR export reaper", () => {
  it("stops claiming, drains the active call, and protects the replacement reaper", async () => {
    vi.useFakeTimers();
    const activeClaim = Promise.withResolvers<{ data: []; error: null }>();
    readSnapshot.mockReset().mockReturnValueOnce(activeClaim.promise);
    const worker = await startDsarExportReaper();
    try {
      await vi.advanceTimersByTimeAsync(15_000);
      expect(readSnapshot).toHaveBeenCalledExactlyOnceWith("claim_next_dsar_export_job");
      const stopped = worker.stop();
      await expect(startDsarExportReaper()).rejects.toThrow("dsar reaper already started");
      activeClaim.resolve({ data: [], error: null });
      await stopped;

      const replacement = await startDsarExportReaper();
      try {
        await worker.stop();
        await expect(startDsarExportReaper()).rejects.toThrow("dsar reaper already started");
      } finally {
        await replacement.stop();
      }
    } finally {
      activeClaim.resolve({ data: [], error: null });
      await worker.stop();
      vi.useRealTimers();
    }
  });
});

describe("Codex history acknowledgment portability", () => {
  it("labels the subject's acknowledgment as portable in the generated archive manifest", async () => {
    const subject = "synthetic-ack-subject";
    const archive = await buildArchiveToDisk(
      randomUUID(), subject,
      [{
        table: "codex_history_transfer_acknowledgments",
        spec: DSAR_TABLE_ALLOWLIST.codex_history_transfer_acknowledgments,
        rows: [{ member_user_id: subject, conversation_id: "synthetic-conversation", acknowledged_at: "2026-01-01T00:00:00Z" }],
      }],
      { source: "none", roots: [], aliases: [] }, Buffer.alloc(32, 1), new AbortController().signal,
    );
    try {
      expect(listAttachments).toHaveBeenCalledWith(subject, { limit: 1000 });
      expect(enumerateCoUploaderAttachments).toHaveBeenCalledWith(subject, expect.any(Buffer), expect.any(AbortSignal));
      expect(archive.manifest.files).toContainEqual(expect.objectContaining({
        source_table: "codex_history_transfer_acknowledgments",
        article: "15+20", row_count: 1, included: true,
      }));
    } finally {
      await unlink(archive.localPath);
    }
  });
});

describe("request-time Codex notice snapshot", () => {
  const claim = { jobId: randomUUID(), userId: randomUUID(), workspaceId: randomUUID(), claimId: randomUUID() };
  const signal = new AbortController().signal;
  const notice = {
    conversation_id: randomUUID(),
    workspace_id: randomUUID(),
    member_user_id: claim.userId,
    auth_mode_generation: 2,
    workspace_member_created_at: "2026-11-27T10:00:00Z",
    issued_at: "2026-11-27T10:10:00Z",
    delivered_at: null,
    expires_at: "2026-11-27T10:40:00Z",
  };

  it("isolates concurrent local archives for the same job", async () => {
    const build = () => buildArchiveToDisk(
      claim.jobId, claim.userId, [], { source: "none", roots: [], aliases: [] }, Buffer.alloc(32), signal,
    );
    const [first, second] = await Promise.all([build(), build()]);
    try {
      expect(first.localPath).not.toBe(second.localPath);
      expect((await stat(first.localPath)).mode & 0o777).toBe(0o600);
      expect((await stat(second.localPath)).mode & 0o777).toBe(0o600);
      await unlink(first.localPath);
      expect((await readFile(second.localPath)).length).toBe(second.bytes);
    } finally {
      await Promise.all([first, second].map(({ localPath }) => rm(localPath, { force: true })));
    }
  });

  it("removes the partial file when archive assembly fails", async () => {
    const root = await mkdtemp(join(tmpdir(), "dsar-assembly-"));
    const archiveDir = join(root, "dsar-exports");
    vi.stubEnv("TMPDIR", root);
    enumerateCoUploaderAttachments.mockImplementationOnce(async () => {
      await vi.waitFor(async () => expect(await readdir(archiveDir)).toHaveLength(1));
      throw new Error("Synthetic assembly failure");
    });
    try {
      await expect(buildArchiveToDisk(
        claim.jobId, claim.userId, [], { source: "none", roots: [], aliases: [] }, Buffer.alloc(32), signal,
      )).rejects.toThrow("Synthetic assembly failure");
      expect(await readdir(archiveDir)).toEqual([]);
    } finally {
      vi.unstubAllEnvs();
      await rm(root, { recursive: true, force: true });
    }
  });

  function respond(data: unknown) {
    readSnapshot.mockReset();
    readSnapshot.mockReturnValue({
      abortSignal: (received: AbortSignal) => {
        expect(received).toBe(signal);
        return Promise.resolve({ data, error: null });
      },
    });
  }

  it("binds all claim fields and emits only the subject's access projection", async () => {
    respond([{ ...notice, nonce_hash: "synthetic proof material" }]);
    const projection = await readDsarNoticeSnapshot(claim, signal);
    expect(readSnapshot).toHaveBeenCalledExactlyOnceWith("read_dsar_notice_snapshot", {
      p_job_id: claim.jobId,
      p_user_id: claim.userId,
      p_workspace_id: claim.workspaceId,
      p_claim_id: claim.claimId,
    });
    expect(notice.workspace_id).not.toBe(claim.workspaceId);
    expect(projection).toMatchObject({
      table: "codex_history_transfer_notice_issuances",
      spec: { article: "15" },
      rows: [notice],
    });
    expect(projection.rows).toEqual([notice]);
  });

  it("distinguishes an explicit empty projection from an absent or malformed snapshot", async () => {
    respond([]);
    await expect(readDsarNoticeSnapshot(claim, signal)).resolves.toMatchObject({ rows: [] });
    respond(null);
    await expect(readDsarNoticeSnapshot(claim, signal)).rejects.toThrow("snapshot unavailable");
    respond([{ ...notice, auth_mode_generation: undefined }]);
    await expect(readDsarNoticeSnapshot(claim, signal)).rejects.toThrow("invalid snapshot row");
  });

  it("refuses the whole snapshot if a later row belongs to another subject", async () => {
    const other = randomUUID();
    respond([notice, { ...notice, member_user_id: other }]);
    const result = readDsarNoticeSnapshot(claim, signal);
    await expect(result).rejects.toBeInstanceOf(CrossTenantViolation);
    await expect(result).rejects.not.toThrow(claim.userId);
    await expect(result).rejects.not.toThrow(other);
  });
});

describe("CrossTenantViolation", () => {
  it("is an Error subclass with name and tag", () => {
    const err = new CrossTenantViolation("conversations", "user-a", "user-b");
    expect(err).toBeInstanceOf(Error);
    expect(err.name).toBe("CrossTenantViolation");
    expect(err.tableName).toBe("conversations");
    expect(err.expectedUserId).toBe("user-a");
    expect(err.offendingUserId).toBe("user-b");
    expect(err.message).toContain("conversations");
  });
});

describe("assertReadScope", () => {
  it("returns rows unchanged when every row matches expectedUserId", () => {
    const rows = [
      { id: "1", owner_id: "user-a", payload: "x" },
      { id: "2", owner_id: "user-a", payload: "y" },
    ];
    const out = assertReadScope(rows, "user-a", "conversations");
    expect(out).toBe(rows);
  });

  it("returns an empty array unchanged (caller decides empty-vs-denied)", () => {
    // An empty array is ambiguous between "RLS denied all rows" and "user
    // has no data in this table". The worker's allowlist enumerator
    // distinguishes by re-checking via service-role outside this helper;
    // assertReadScope is a pure invariant check that does not raise on
    // empty input. The silent-RLS failure detection is the worker's
    // responsibility, asserted by the worker's broader unit tests.
    const out = assertReadScope([], "user-a", "messages");
    expect(out).toEqual([]);
  });

  it("raises CrossTenantViolation when ANY row has a different owner_id", () => {
    const rows = [
      { id: "1", owner_id: "user-a" },
      { id: "2", owner_id: "user-b" }, // <-- the bug
      { id: "3", owner_id: "user-a" },
    ];
    expect(() => assertReadScope(rows, "user-a", "messages")).toThrow(
      CrossTenantViolation,
    );
  });

  it("raises with the offending userId in the error fields", () => {
    const rows = [{ id: "1", owner_id: "user-b" }];
    try {
      assertReadScope(rows, "user-a", "kb_documents");
      throw new Error("assertReadScope should have raised");
    } catch (err) {
      expect(err).toBeInstanceOf(CrossTenantViolation);
      expect((err as CrossTenantViolation).expectedUserId).toBe("user-a");
      expect((err as CrossTenantViolation).offendingUserId).toBe("user-b");
      expect((err as CrossTenantViolation).tableName).toBe("kb_documents");
    }
  });

  it("raises when a row is missing the owner_id field (treat as drift)", () => {
    // A SELECT * that drops the owner_id projection (refactor accident)
    // is indistinguishable from a row that genuinely lacks owner_id.
    // Both are P0 — the invariant is that every read row provably
    // belongs to expectedUserId, which we cannot prove if owner_id is
    // absent.
    const rows = [{ id: "1" }] as unknown as Array<{ id: string; owner_id: string }>;
    expect(() => assertReadScope(rows, "user-a", "messages")).toThrow(
      CrossTenantViolation,
    );
  });

  it("accepts a custom owner-field name (some tables use `user_id`)", () => {
    const rows = [{ id: "1", user_id: "user-a" }];
    const out = assertReadScope(rows, "user-a", "conversations", {
      ownerField: "user_id",
    });
    expect(out).toBe(rows);
  });

  it("raises CrossTenantViolation when the custom owner-field is misowned", () => {
    const rows = [{ id: "1", user_id: "user-b" }];
    expect(() =>
      assertReadScope(rows, "user-a", "conversations", {
        ownerField: "user_id",
      }),
    ).toThrow(CrossTenantViolation);
  });
});

// Phase 5: deterministic serialization conventions per AC23.
//
// Why this is a golden fixture: the manifest's stability under SHA-256
// is part of the audit story (AC2 — every per-table file's sha256 in
// manifest must reproduce on re-read). Sorted-keys + ISO 8601 + base64
// for bytea + JSON null for SQL NULL are the four invariants that make
// the bundle byte-stable across re-runs of the same data.

describe("dsarStringify (AC23 serialization conventions)", () => {
  it("sorts object keys alphabetically for deterministic SHA-256", () => {
    const out1 = dsarStringify({ b: 1, a: 2, c: 3 });
    const out2 = dsarStringify({ c: 3, a: 2, b: 1 });
    expect(out1).toBe(out2);
    expect(out1.indexOf('"a"')).toBeLessThan(out1.indexOf('"b"'));
    expect(out1.indexOf('"b"')).toBeLessThan(out1.indexOf('"c"'));
  });

  it("encodes Date values as ISO 8601 with UTC offset (Z)", () => {
    const out = dsarStringify({ at: new Date("2026-05-12T10:30:00.000Z") });
    expect(out).toContain('"2026-05-12T10:30:00.000Z"');
  });

  it("encodes Buffer (Postgres bytea) as base64 string", () => {
    const out = dsarStringify({ ciphertext: Buffer.from("hello", "utf-8") });
    // "hello" base64 = "aGVsbG8="
    expect(out).toContain('"aGVsbG8="');
  });

  it("encodes Uint8Array as base64 string (bytea via non-Buffer path)", () => {
    const bytes = new Uint8Array([104, 105]); // "hi"
    const out = dsarStringify({ ciphertext: bytes });
    expect(out).toContain('"aGk="');
  });

  it("encodes null and undefined as JSON null (SQL NULL convention)", () => {
    const out = dsarStringify({ a: null, b: undefined });
    expect(out).toContain('"a": null');
    expect(out).toContain('"b": null');
  });

  it("recursively normalizes nested objects + arrays of mixed types", () => {
    const out = dsarStringify({
      rows: [
        { c: 1, a: new Date("2026-01-01T00:00:00.000Z"), b: null },
      ],
    });
    // Inside the array, the row's keys must also be sorted.
    const aIdx = out.indexOf('"a"');
    const bIdx = out.indexOf('"b"');
    const cIdx = out.indexOf('"c"');
    expect(aIdx).toBeLessThan(bIdx);
    expect(bIdx).toBeLessThan(cIdx);
    expect(out).toContain('"2026-01-01T00:00:00.000Z"');
  });

  it("produces byte-identical output across calls (SHA-256 stability)", () => {
    const fixture = {
      table: "conversations",
      rows: [
        { id: "11111111-1111-1111-1111-111111111111", user_id: "u-1", title: "t" },
        { id: "synthetic-row-2", user_id: "u-1", title: null },
      ],
    };
    const a = dsarStringify(fixture);
    const b = dsarStringify(fixture);
    expect(a).toBe(b);
  });
});

describe("Credential broker PR-3c DSAR allowlist classification (AC-C1, AC-L10)", () => {
  it("allowlists credential_broker_b1_personnel and credential_broker_b11_notices under Art. 15 only", () => {
    expect(DSAR_TABLE_ALLOWLIST.credential_broker_b1_personnel).toEqual({
      ownerField: "user_id",
      article: "15",
    });
    expect(DSAR_TABLE_ALLOWLIST.credential_broker_b11_notices).toEqual({
      ownerField: "user_id",
      article: "15",
    });
  });

  it("excludes credential_broker_b1_workspaces with a documented rationale", () => {
    expect(DSAR_TABLE_ALLOWLIST.credential_broker_b1_workspaces).toBeUndefined();
    expect(typeof DSAR_TABLE_EXCLUSIONS.credential_broker_b1_workspaces).toBe("string");
    expect(DSAR_TABLE_EXCLUSIONS.credential_broker_b1_workspaces.trim().length).toBeGreaterThan(20);
  });
});
