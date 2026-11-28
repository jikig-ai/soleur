import { randomUUID } from "node:crypto";
import { createClient as createSupabaseClient } from "@supabase/supabase-js";
import { describe, expect, it, vi } from "vitest";

// Run through scripts/spike/dsar_route_replay.py. Only the authenticated
// browser session is synthetic. Service and RLS requests use PostgREST.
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
import { readDsarNoticeSnapshot } from "../server/dsar-export";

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

    const service = createSupabaseClient(fixture.url!, required("SUPABASE_SERVICE_ROLE_KEY"), {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const claim = randomUUID();
    const claimed = await service.rpc("claim_next_dsar_export_job", { p_claim_id: claim });
    expect(claimed.error).toBeNull();
    expect(claimed.data).toEqual([expect.objectContaining({ id: receipt.job_id })]);
    const userId = claimed.data[0].user_id;
    const scope = { jobId: receipt.job_id, userId, workspaceId: userId, claimId: claim };
    const signal = AbortSignal.timeout(5_000);
    const read = await readDsarNoticeSnapshot(scope, signal);
    expect(read.rows).toEqual([expect.objectContaining({
      member_user_id: userId,
      auth_mode_generation: "9223372036854775807",
    })]);
    expect(read.rows[0]).not.toHaveProperty("nonce_hash");
    expect(read.rows[0]).not.toHaveProperty("nonce");
    await expect(readDsarNoticeSnapshot({ ...scope, claimId: randomUUID() }, signal))
      .rejects.toThrow("DSAR notice snapshot unavailable");
  });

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
