import { randomUUID } from "node:crypto";
import { readFile, unlink, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { describe, expect, it, vi } from "vitest";

// Run through scripts/spike/dsar_route_replay.py. Admission, claims, snapshot
// reads and job RLS use disposable PostgREST. Sessions and attachment inputs
// are synthetic.
const fixture = vi.hoisted(() => {
  const url = process.env.DSAR_ROUTE_FIXTURE_URL;
  if (url && (!/^http:\/\/127\.0\.0\.1:[0-9]+$/.test(url) || process.env.SUPABASE_URL !== url)) {
    throw new Error("DSAR route replay requires the disposable loopback gateway");
  }
  return { url, accessToken: "" };
});

vi.mock("@/lib/supabase/server", async () => {
  const { createClient } = await import("@supabase/supabase-js");
  return {
    createClient: async () => {
      const accessToken = fixture.accessToken;
      const { sub } = JSON.parse(Buffer.from(accessToken.split(".")[1], "base64url").toString());
      const client = createClient(fixture.url!, "fixture-anon", {
        global: { headers: { Authorization: `Bearer ${accessToken}` } },
        auth: { persistSession: false, autoRefreshToken: false },
      });
      return {
        from: client.from.bind(client),
        auth: {
          getUser: async () => ({ data: { user: { id: sub } }, error: null }),
          getSession: async () => ({ data: { session: { access_token: accessToken } }, error: null }),
        },
      };
    },
  };
});

import { POST as admit } from "../app/api/account/export/route";
import { GET as download } from "../app/api/account/export/[jobId]/download/route";
import { GET as status, POST as reissue } from "../app/api/account/export/[jobId]/route";
import { buildArchiveToDisk, readDsarNoticeSnapshot, startDsarNoticeExportWorker } from "../server/dsar-export";

function required(name: string): string {
  const value = process.env[name];
  if (!value) throw new Error(`Missing disposable fixture setting ${name}`);
  return value;
}

function request(path: string, method = "GET", headers: Record<string, string> = {}) {
  const origin = "https://app.soleur.ai";
  return new Request(origin + path, { method, headers: { origin, ...headers } });
}

function context(jobId: string) {
  return { params: Promise.resolve({ jobId }) };
}

describe.skipIf(!fixture.url)("account export through disposable PostgREST", () => {
  it("admits and replays a verified request, with a claim-bound and subject-scoped snapshot", async () => {
    fixture.accessToken = required("DSAR_ROUTE_FIXTURE_OWNER");
    const proof = required("DSAR_ROUTE_FIXTURE_PROOF");
    const post = () => admit(request("/api/account/export", "POST", { "x-reauth-event": proof }));
    const first = await post();
    const receipt = await first.json();
    expect(first.status, JSON.stringify(receipt)).toBe(202);
    expect(receipt).toEqual({ job_id: expect.any(String), acknowledged_at: expect.any(String) });
    expect(receipt.job_id).not.toBe(required("DSAR_ROUTE_FIXTURE_SNAPSHOT"));

    const retry = await post();
    expect(retry.status).toBe(202);
    expect(await retry.json()).toEqual(receipt);

    const active = Promise.withResolvers<void>();
    const handleClaim = vi.fn<Parameters<typeof startDsarNoticeExportWorker>[0]>()
      .mockImplementation(async (scope, projection, signal) => {
        await active.promise;
        const bundlePath = required("DSAR_ROUTE_FIXTURE_WORKER_BUNDLE");
        vi.stubEnv("TMPDIR", dirname(bundlePath));
        try {
          const { localPath } = await buildArchiveToDisk(
            scope.jobId, scope.userId, [projection], { source: "none", roots: [], aliases: [] }, Buffer.alloc(32), signal,
          );
          try {
            expect(dirname(localPath)).toBe(join(dirname(bundlePath), "dsar-exports"));
            await writeFile(bundlePath, await readFile(localPath), {
              flag: "wx",
              mode: 0o600,
            });
          } finally {
            await unlink(localPath);
          }
        } finally {
          vi.unstubAllEnvs();
        }
      });
    const worker = startDsarNoticeExportWorker(handleClaim);
    try {
      await vi.waitFor(() => expect(handleClaim).toHaveBeenCalledTimes(1), { timeout: 9_000 });
      const drained = vi.fn();
      const stopped = worker.stop().then(drained);
      await Promise.resolve();
      expect(drained).not.toHaveBeenCalled();
      active.resolve();
      await stopped;
      await handleClaim.mock.results[0].value;
      expect(drained).toHaveBeenCalledTimes(1);
    } finally {
      active.resolve();
      await worker.stop();
    }
    const [scope, projection] = handleClaim.mock.calls[0];
    const { sub: userId, session_id: ownerSessionId } = JSON.parse(
      Buffer.from(fixture.accessToken.split(".")[1], "base64url").toString(),
    );
    expect(scope).toEqual({
      jobId: receipt.job_id,
      userId,
      workspaceId: userId,
      ownerSessionId,
      claimId: expect.any(String),
    });
    expect(projection.rows).toEqual([expect.objectContaining({
      member_user_id: userId,
      auth_mode_generation: "9223372036854775807",
    })]);
    expect(projection.rows[0]).not.toHaveProperty("nonce_hash");
    expect(projection.rows[0]).not.toHaveProperty("nonce");
    await expect(readDsarNoticeSnapshot(
      { ...scope, claimId: randomUUID() }, AbortSignal.timeout(5_000),
    )).rejects.toThrow("DSAR notice snapshot unavailable");
  }, 15_000);

  it("shows the snapshot job only to its owner and keeps it out of the legacy handlers", async () => {
    const job = required("DSAR_ROUTE_FIXTURE_SNAPSHOT");
    const path = `/api/account/export/${job}`;
    fixture.accessToken = required("DSAR_ROUTE_FIXTURE_OWNER");
    const visible = await status(request(path), context(job));
    expect(visible.status).toBe(200);
    expect(await visible.json()).toMatchObject({ id: job, status: "completed" });
    expect((await reissue(request(path, "POST"), context(job))).status).toBe(404);
    expect((await download(request(`${path}/download`), context(job))).status).toBe(410);

    fixture.accessToken = required("DSAR_ROUTE_FIXTURE_OTHER");
    expect((await status(request(path), context(job))).status).toBe(404);

    const legacy = required("DSAR_ROUTE_FIXTURE_LEGACY");
    const legacyPath = `/api/account/export/${legacy}`;
    expect((await download(request(`${legacyPath}/download`), context(legacy))).status).toBe(410);
    const reissued = await reissue(request(legacyPath, "POST"), context(legacy));
    expect(reissued.status).toBe(200);
    expect(await reissued.json()).toMatchObject({ job_id: legacy });
  });
});
