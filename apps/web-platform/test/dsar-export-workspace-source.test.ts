// #13366 (plan Phase 4, Guard 7): the archive side of the workspace source.
//
// Every COMPLETED export manifest carries exactly one `workspace_source` in {local_working_copy, git_data_store, none,
// none_store_disabled}; `git_data_store` always comes with `uncommitted_changes_not_included: true`; a store failure
// never produces a completed archive (the job ends `failed` with `workspace_source_unavailable`, the failure email for
// that reason, and no upload). The README and the failure email carry no internal term (CPO C2).
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { createHash } from "node:crypto";

const updates: Record<string, unknown>[] = [];
/** Another worker's claim token (after another process's orphan reset and a new claim). */
const OTHER_CLAIM = "2026-12-03T10:00:00.999999Z";
/** Every UPDATE on dsar_export_jobs with the filters it carried (X6: complete/failed are conditional on running). */
const jobUpdates: { payload: Record<string, unknown>; filters: Record<string, unknown> }[] = [];
/** The job row's status as the worker's re-reads see it; null = the row is gone. */
let jobStatus: string | null = "running";
let noticeSnapshotRequired = false;
/** The row's `started_at`: the claim token of whichever worker holds it (null after an orphan reset). */
let jobStartedAt: string | null = "claimed-by-rpc";
/** The row's `failure_reason` (written by a `failed` UPDATE that lands, or by the Art. 17 cascade). */
let jobFailureReason: string | null = null;
/** X6: the Art. 17 cascade fails the row between the re-read and the conditional `completed` UPDATE (it matches no row). */
let completeUpdateMatchesNothing = false;
/** Make the Nth status read of dsar_export_jobs (1-based) answer a PostgREST error. */
let failStatusReadNumber = 0;
/** R3-4: the claim-token stamp answers an error (a client abort) while ANOTHER worker's token is on the row. */
let stampThrowsUnderOtherClaim = false;
/** R3-8: the `completed` UPDATE commits on the server, then the client sees an error (its 15 s abort fired late). */
let completeUpdateCommitsThenErrors = false;
/** R3-8: the `completed` UPDATE answers an error without committing. */
let completeUpdateErrors = false;
/** The catch-path `failed` UPDATE answers an error without committing. */
let failedUpdateErrors = false;
/** R4-9: runs as the catch-path `failed` UPDATE reaches the row, before it is applied (a late commit moving the row). */
let onFailedUpdate: () => void = () => {};
let statusReads = 0;
let claimRows: unknown[] = [];
let claimCalls = 0;
const storageRemoves: string[][] = [];
/** Make the Storage remove hang (never settle) to prove it is bounded. */
let storageRemoveHangs = false;
let onStorageRemove: () => void = () => {};
/** Every dsar_export_jobs call with the AbortSignal it carried (performance P3: every row call is bounded). */
const jobCalls: {
  kind: "read" | "update";
  payload: Record<string, unknown> | null;
  signal: AbortSignal | undefined;
  select: string | null;
}[] = [];
/** `started_at` as PostgREST returns a timestamptz: `+00:00` offset, trailing fraction zeros trimmed (never the `Z` sent). */
const asPostgrest = (ts: string | null): string | null => {
  const m = ts === null ? null : /^(.*T\d\d:\d\d:\d\d)(?:\.(\d+))?Z$/.exec(ts);
  if (!m) return ts;
  const frac = (m[2] ?? "").replace(/0+$/, "");
  return `${m[1]}${frac ? `.${frac}` : ""}+00:00`;
};
function makeChain(table?: string) {
  const chain: Record<string, unknown> = {};
  const filters: Record<string, unknown> = {};
  let selected: string | null = null;
  let payload: Record<string, unknown> | null = null;
  let signal: AbortSignal | undefined;
  for (const m of ["or", "in", "is", "order", "limit", "single", "maybeSingle"]) chain[m] = () => chain;
  chain.select = (cols?: string) => {
    selected = cols ?? "*";
    return chain;
  };
  chain.eq = (col: string, val: unknown) => {
    filters[col] = val;
    return chain;
  };
  chain.abortSignal = (s: AbortSignal) => {
    signal = s;
    return chain;
  };
  chain.update = (p: Record<string, unknown>) => {
    updates.push(p);
    payload = p;
    return chain;
  };
  chain.then = (resolve: (v: unknown) => unknown, reject: (e: unknown) => unknown) => {
    let data: unknown[] = [];
    let error: unknown = null;
    const claimMatches = filters.started_at === undefined || filters.started_at === jobStartedAt;
    // Strict (test-design P3): only the select lists the worker is meant to send are answered. An UPDATE selects `id`
    // (or nothing: the startup orphan reset), a read selects `status`, the catch-path re-read after the `failed` UPDATE
    // (R5-5) selects `status, failure_reason`, and the held-elsewhere read (R4-9) selects `status, started_at` with no
    // claim filter; anything else is a PostgREST error.
    const READ_SELECTS = ["status", "status, failure_reason", "status, started_at"];
    const unexpectedSelect =
      table === "dsar_export_jobs" &&
      (payload ? selected !== null && selected !== "id" : !READ_SELECTS.includes(String(selected)));
    if (unexpectedSelect) {
      error = { message: `fake: unmodelled select dsar_export_jobs(${String(selected)})`, code: "42703" };
    } else if (table === "dsar_export_jobs" && payload) {
      jobCalls.push({ kind: "update", payload, signal, select: selected });
      jobUpdates.push({ payload, filters: { ...filters } });
      if (payload.status === "failed") onFailedUpdate();
      const isStamp = payload.status === undefined && payload.started_at !== undefined;
      if (isStamp && stampThrowsUnderOtherClaim) {
        jobStartedAt = OTHER_CLAIM;
        error = { message: "canceling statement due to user request", code: "57014" };
      } else if (
        (payload.status === "completed" && completeUpdateErrors) ||
        (payload.status === "failed" && failedUpdateErrors)
      ) {
        error = { message: "upstream timeout", code: "57014" };
      } else {
        const forced = payload.status === "completed" && completeUpdateMatchesNothing;
        // The cascade failed the row between the re-read and this UPDATE.
        if (forced) jobStatus = "failed";
        const matches =
          !forced && jobStatus !== null && claimMatches && (filters.status === undefined || filters.status === jobStatus) &&
          (filters.notice_snapshot_required === undefined || filters.notice_snapshot_required === noticeSnapshotRequired);
        if (matches && filters.id !== undefined) {
          if (payload.status !== undefined) jobStatus = String(payload.status);
          if (payload.failure_reason !== undefined) jobFailureReason = payload.failure_reason as string | null;
          if (payload.started_at !== undefined) jobStartedAt = payload.started_at as string | null;
          data = [{ id: filters.id }];
        }
        if (payload.status === "completed" && completeUpdateCommitsThenErrors) {
          error = { message: "The operation was aborted due to timeout", code: "" };
        }
      }
    } else if (table === "dsar_export_jobs" && selected === "status") {
      jobCalls.push({ kind: "read", payload: null, signal, select: selected });
      statusReads++;
      if (statusReads === failStatusReadNumber) error = { message: "status read failed", code: "08006" };
      else data = jobStatus === null || !claimMatches ? [] : [{ status: jobStatus }];
    } else if (table === "dsar_export_jobs" && selected === "status, failure_reason") {
      jobCalls.push({ kind: "read", payload: null, signal, select: selected });
      statusReads++;
      if (statusReads === failStatusReadNumber) error = { message: "status read failed", code: "08006" };
      else data = jobStatus === null || !claimMatches ? [] : [{ status: jobStatus, failure_reason: jobFailureReason }];
    } else if (table === "dsar_export_jobs" && selected === "status, started_at") {
      jobCalls.push({ kind: "read", payload: null, signal, select: selected });
      statusReads++;
      if (statusReads === failStatusReadNumber) error = { message: "status read failed", code: "08006" };
      else data = jobStatus === null ? [] : [{ status: jobStatus, started_at: asPostgrest(jobStartedAt) }];
    }
    return Promise.resolve({ data: error ? null : data, error, status: error ? 503 : 200, statusText: "OK" }).then(
      resolve,
      reject,
    );
  };
  return chain;
}
vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => ({
    from: (t: string) => makeChain(t),
    rpc: (name: string) => {
      if (name !== "claim_next_dsar_export_job") return makeChain();
      claimCalls++;
      const rows = claimRows;
      return Promise.resolve({ data: rows, error: null, status: 200, statusText: "OK" });
    },
    storage: {
      from: () => ({
        list: async () => ({ data: [], error: null }),
        download: async () => ({ data: null, error: null }),
        remove: (paths: string[]) => {
          storageRemoves.push(paths);
          onStorageRemove();
          if (storageRemoveHangs) return new Promise(() => {});
          return Promise.resolve({ data: [], error: null });
        },
      }),
    },
  }),
  serverUrl: () => "http://localhost",
}));
vi.mock("@/server/dsar-export-co-uploader", () => ({ enumerateCoUploaderAttachments: async () => [] }));
const sendReady = vi.fn(async () => true);
const sendFailed = vi.fn(async () => true);
vi.mock("@/server/notifications", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/notifications")>()),
  sendDsarExportReadyEmail: (...a: unknown[]) => sendReady(...(a as [])),
  sendDsarExportFailedEmail: (...a: unknown[]) => sendFailed(...(a as [])),
}));
const reportSilentFallback = vi.fn();
const warnSilentFallback = vi.fn();
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  reportSilentFallback: (...a: unknown[]) => reportSilentFallback(...a),
  warnSilentFallback: (...a: unknown[]) => warnSilentFallback(...a),
}));
const childLogError = vi.fn();
vi.mock("@/server/logger", async (importOriginal) => {
  const real = await importOriginal<typeof import("@/server/logger")>();
  return {
    ...real,
    createChildLogger: (name: string) => {
      const child = real.createChildLogger(name);
      return new Proxy(child, {
        get(target, prop, receiver) {
          if (prop === "error") {
            return (...args: unknown[]) => {
              childLogError(...args);
              return (target.error as (...a: unknown[]) => unknown)(...args);
            };
          }
          return Reflect.get(target, prop, receiver);
        },
      });
    },
  };
});
const withSource = vi.fn();
vi.mock("@/server/dsar-workspace-source", async (importOriginal) => {
  const real = await importOriginal<typeof import("@/server/dsar-workspace-source")>();
  return { ...real, withDsarWorkspaceSource: (...a: unknown[]) => withSource(...a) };
});

import {
  BundleTooLargeError,
  JOB_HARD_TIMEOUT_MS,
  __resetDsarReaperForTests,
  buildArchiveToDisk,
  dsarFailureReasonFor,
  renderDsarExportReadme,
  runExport,
  startDsarExportReaper,
} from "@/server/dsar-export";
import { DSAR_ACCOUNT_DELETED_FAILURE_REASON } from "@/server/dsar-failure-reason";
import { WorkspaceSourceUnavailableError, type DsarWorkspaceInput } from "@/server/dsar-workspace-source";
import { dsarFailureCopy } from "@/server/notifications";

const USER = "6c6c6c6c-6c6c-4c6c-8c6c-6c6c6c6c6c6c";
let root = "";
const sha = (s: string) => createHash("sha256").update(Buffer.from(s, "utf-8")).digest("hex");

function tree(name: string, files: Record<string, string>): string {
  const dir = path.join(root, name);
  for (const [rel, body] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
    fs.writeFileSync(path.join(dir, rel), body);
  }
  return dir;
}

const build = (ws: DsarWorkspaceInput) =>
  buildArchiveToDisk(`job-${Math.random().toString(16).slice(2)}`, USER, [], ws, Buffer.alloc(32), new AbortController().signal);

const localPaths: string[] = [];
async function built(ws: DsarWorkspaceInput) {
  const r = await build(ws);
  localPaths.push(r.localPath);
  return r;
}

beforeEach(() => {
  root = fs.mkdtempSync(path.join(os.tmpdir(), "dsar-export-src-"));
  vi.stubEnv("TMPDIR", root);
  noticeSnapshotRequired = false;
  updates.length = 0;
  jobUpdates.length = 0;
  storageRemoves.length = 0;
  jobStatus = "running";
  jobStartedAt = "claimed-by-rpc";
  jobFailureReason = null;
  completeUpdateMatchesNothing = false;
  failStatusReadNumber = 0;
  stampThrowsUnderOtherClaim = false;
  completeUpdateCommitsThenErrors = false;
  completeUpdateErrors = false;
  failedUpdateErrors = false;
  onFailedUpdate = () => {};
  reportSilentFallback.mockReset();
  warnSilentFallback.mockReset();
  childLogError.mockReset();
  statusReads = 0;
  storageRemoveHangs = false;
  onStorageRemove = () => {};
  jobCalls.length = 0;
  claimRows = [];
  claimCalls = 0;
  sendReady.mockReset().mockImplementation(async () => true);
  sendFailed.mockReset().mockImplementation(async () => true);
  withSource.mockReset();
});
afterEach(() => {
  vi.unstubAllEnvs();
  fs.rmSync(root, { recursive: true, force: true });
  for (const p of localPaths.splice(0)) fs.rmSync(p, { force: true });
  vi.restoreAllMocks();
});

const SOURCES = ["local_working_copy", "git_data_store", "none", "none_store_disabled"] as const;
const INTERNAL_TERMS = /\b(store|lease|leases|host|hosts|web-2|worktree|worktrees|git-data|uuid)\b/i;
const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i;

describe("buildArchiveToDisk — the workspace source verdict in the manifest and README", () => {
  it("local_working_copy: files under workspace/, the source recorded, unsaved edits included", async () => {
    const dir = tree("local", { "a.md": "A", "sub/b.md": "B" });
    const ws: DsarWorkspaceInput = { source: "local_working_copy", roots: [{ dir, archivePrefix: "workspace/" }], aliases: [] };
    const { manifest } = await built(ws);
    expect(manifest.workspace_source).toBe("local_working_copy");
    expect(manifest.uncommitted_changes_not_included).toBe(false);
    const paths = manifest.files.map((f) => f.path);
    expect(paths).toEqual(expect.arrayContaining(["workspace/a.md", "workspace/sub/b.md", "README.txt"]));
    const readme = manifest.files.find((f) => f.path === "README.txt");
    expect(readme?.sha256).toBe(sha(renderDsarExportReadme(ws)));
  });

  it("git_data_store: every root under its own prefix, uncommitted_changes_not_included, aliases listed", async () => {
    const a = tree("s1", { "x.md": "X" });
    const b = tree("s2", { "y.md": "Y" });
    const ws: DsarWorkspaceInput = {
      source: "git_data_store",
      roots: [
        { dir: a, archivePrefix: `workspace/${USER}/main/` },
        { dir: b, archivePrefix: `workspace/${USER}/feat%2Fx/` },
      ],
      aliases: [{ path: `workspace/${USER}/zeta/`, same_as: `workspace/${USER}/main/` }],
    };
    const { manifest } = await built(ws);
    expect(manifest.workspace_source).toBe("git_data_store");
    expect(manifest.uncommitted_changes_not_included).toBe(true);
    expect(manifest.workspace_aliases).toEqual(ws.aliases);
    const paths = manifest.files.map((f) => f.path);
    expect(paths).toEqual(expect.arrayContaining([`workspace/${USER}/main/x.md`, `workspace/${USER}/feat%2Fx/y.md`]));
  });

  it("none: no workspace entry, the README says no workspace files exist (never an empty section)", async () => {
    const ws: DsarWorkspaceInput = { source: "none", roots: [], aliases: [] };
    const { manifest } = await built(ws);
    expect(manifest.workspace_source).toBe("none");
    expect(manifest.files.filter((f) => f.path.startsWith("workspace/"))).toEqual([]);
    expect(renderDsarExportReadme(ws)).toMatch(/no workspace files exist/i);
  });

  it("none_store_disabled: a named skip in excluded_files, and the README says the files are not stored", async () => {
    const ws: DsarWorkspaceInput = { source: "none_store_disabled", roots: [], aliases: [] };
    const { manifest } = await built(ws);
    expect(manifest.workspace_source).toBe("none_store_disabled");
    expect(manifest.excluded_files).toContainEqual({ path: "workspace/", included: false, reason: "store_disabled" });
    expect(renderDsarExportReadme(ws)).toMatch(/workspace files are not stored for this account/i);
  });

  it("(X2) none / no_saved_workspace: a named skip in excluded_files and the manifest, and a README that says nothing was saved", async () => {
    const ws: DsarWorkspaceInput = { source: "none", reason: "no_saved_workspace", roots: [], aliases: [], coMemberWorktreesExcluded: 0 };
    const { manifest } = await built(ws);
    expect(manifest.workspace_source).toBe("none");
    expect(manifest.workspace_source_reason).toBe("no_saved_workspace");
    expect(manifest.excluded_files).toContainEqual({ path: "workspace/", included: false, reason: "no_saved_workspace" });
    expect(renderDsarExportReadme(ws)).toMatch(/no saved copy of your workspace files was found/i);
  });

  it("(X1) none_store_disabled / shared_with_members: a named skip, and the README says the shared folder was left out", async () => {
    const ws: DsarWorkspaceInput = {
      source: "none_store_disabled",
      reason: "shared_with_members",
      roots: [],
      aliases: [],
      coMemberWorktreesExcluded: null,
    };
    const { manifest } = await built(ws);
    expect(manifest.workspace_source_reason).toBe("shared_with_members");
    expect(manifest.co_member_worktrees_excluded).toBeNull();
    expect(manifest.excluded_files).toContainEqual({ path: "workspace/", included: false, reason: "shared_with_members" });
    expect(renderDsarExportReadme(ws)).toMatch(/shared with other members/i);
    // user-impact P3: no "may not be included" hedge after a paragraph that says the export holds no workspace files.
    expect(renderDsarExportReadme(ws)).not.toMatch(/other members of your workspace/i);
    expect(renderDsarExportReadme({ ...ws, coMemberWorktreesExcluded: 2 })).not.toMatch(/other members of your workspace/i);
  });

  it("(X1) the manifest records co_member_worktrees_excluded (a count, 0 by default) and the README says other members' files are left out", async () => {
    const a = tree("m1", { "x.md": "X" });
    const ws: DsarWorkspaceInput = {
      source: "git_data_store",
      roots: [{ dir: a, archivePrefix: `workspace/${USER}/main/` }],
      aliases: [],
      coMemberWorktreesExcluded: 2,
    };
    const { manifest } = await built(ws);
    expect(manifest.co_member_worktrees_excluded).toBe(2);
    expect(manifest.workspace_source_reason).toBeNull();
    expect(renderDsarExportReadme(ws)).toMatch(/files saved by other members of your workspace are not included/i);
    const plain = await built({ source: "none", roots: [], aliases: [] });
    expect(plain.manifest.co_member_worktrees_excluded).toBe(0);
    expect(renderDsarExportReadme({ source: "none", roots: [], aliases: [] })).not.toMatch(/other members/i);
  });

  it("(user-impact P3) an uncounted co-member exclusion (null) still prints the line, worded 'may not be included'", () => {
    const store = (n: number | null): DsarWorkspaceInput => ({
      source: "git_data_store",
      roots: [],
      aliases: [],
      coMemberWorktreesExcluded: n,
    });
    expect(renderDsarExportReadme(store(null))).toContain("Files saved by other members of your workspace may not be included.");
    expect(renderDsarExportReadme(store(null))).not.toMatch(/other members of your workspace are not included/i);
    expect(renderDsarExportReadme(store(3))).toContain("Files saved by other members of your workspace are not included.");
    expect(renderDsarExportReadme(store(0))).not.toMatch(/other members/i);
  });

  it("Guard 7: every completed manifest carries exactly one workspace_source from the closed set", async () => {
    for (const source of SOURCES) {
      const dir = tree(`g-${source}`, { "f.md": "f" });
      const roots = source === "local_working_copy" || source === "git_data_store" ? [{ dir, archivePrefix: "workspace/" }] : [];
      const { manifest } = await built({ source, roots, aliases: [] });
      expect(SOURCES).toContain(manifest.workspace_source);
      expect(manifest.workspace_source).toBe(source);
      expect(manifest.uncommitted_changes_not_included).toBe(source === "git_data_store");
    }
  });

  it("Guard 7 row 1: a verdict naming a local dir that is gone fails the build instead of exporting no files", async () => {
    const gone = path.join(root, "vanished");
    await expect(
      build({ source: "local_working_copy", roots: [{ dir: gone, archivePrefix: "workspace/" }], aliases: [] }),
    ).rejects.toBeInstanceOf(WorkspaceSourceUnavailableError);
    const notDir = path.join(root, "plain-file");
    fs.writeFileSync(notDir, "x");
    await expect(
      build({ source: "local_working_copy", roots: [{ dir: notDir, archivePrefix: "workspace/" }], aliases: [] }),
    ).rejects.toBeInstanceOf(WorkspaceSourceUnavailableError);
  });

  it("(g) a store-built export over the size cap takes the existing bundle_too_large path", async () => {
    vi.resetModules();
    vi.stubEnv("DSAR_EXPORT_SIZE_CAP_MB", "0.0001"); // ~105 bytes
    try {
      const fresh = await import("@/server/dsar-export");
      const big = tree("big", { "big.bin": "z".repeat(50_000) + Math.random() });
      await expect(
        fresh.buildArchiveToDisk(
          "job-cap",
          USER,
          [],
          { source: "git_data_store", roots: [{ dir: big, archivePrefix: `workspace/${USER}/main/` }], aliases: [] },
          Buffer.alloc(32),
          new AbortController().signal,
        ),
      ).rejects.toBeInstanceOf(fresh.BundleTooLargeError);
      expect(fresh.dsarFailureReasonFor(new fresh.BundleTooLargeError("x"), false)).toBe("bundle_too_large");
    } finally {
      vi.unstubAllEnvs();
    }
  });
});

describe("README and email wording (CPO C2)", () => {
  it("no workspace_source value (nor skip reason, nor co-member count) puts an internal term or an identifier into the README", () => {
    const variants: DsarWorkspaceInput[] = [];
    for (const source of SOURCES) {
      const roots = source === "git_data_store" ? [{ dir: "/x", archivePrefix: `workspace/${USER}/main/` }, { dir: "/y", archivePrefix: `workspace/${USER}/dev/` }] : [];
      variants.push({ source, roots, aliases: [] }, { source, roots, aliases: [], coMemberWorktreesExcluded: 3 });
    }
    variants.push(
      { source: "none", reason: "no_saved_workspace", roots: [], aliases: [] },
      { source: "none_store_disabled", reason: "store_disabled", roots: [], aliases: [] },
      { source: "none_store_disabled", reason: "shared_with_members", roots: [], aliases: [], coMemberWorktreesExcluded: null },
    );
    for (const ws of variants) {
      const label = `${ws.source}/${ws.reason ?? "-"}/${ws.coMemberWorktreesExcluded ?? "-"}`;
      const text = renderDsarExportReadme(ws);
      expect(text, label).not.toMatch(INTERNAL_TERMS);
      expect(text, label).not.toMatch(UUID);
      expect(text, label).toMatch(/workspace files/i);
    }
  });

  it("git_data_store says latest saved state and that unsaved edits are missing, and explains the folder layout", () => {
    const text = renderDsarExportReadme({
      source: "git_data_store",
      roots: [{ dir: "/x", archivePrefix: `workspace/${USER}/main/` }],
      aliases: [],
    });
    expect(text).toMatch(/latest saved state/i);
    expect(text).toMatch(/edits not yet saved are not included/i);
    expect(text).toMatch(/folder/i);
  });

  it("the failure email for workspace_source_unavailable says the files could not be included and asks to retry later", () => {
    const copy = dsarFailureCopy("workspace_source_unavailable");
    expect(copy).toMatch(/could not include your workspace files/i);
    expect(copy).toMatch(/request (it|the export) again later/i);
    expect(copy).not.toMatch(INTERNAL_TERMS);
    expect(copy).not.toBe(dsarFailureCopy("__no_such_reason__"));
  });
});

describe("runExport — a store failure never completes an archive (CTO R-retry; Guard 7 row 2)", () => {
  const job = { id: "11111111-2222-4333-8444-555555555555", user_id: USER, owner_session_id: "s" };

  it("ends failed with workspace_source_unavailable, sends that failure email, uploads nothing, sends no ready email", async () => {
    withSource.mockImplementation(async () => {
      throw new WorkspaceSourceUnavailableError("transient", 3);
    });
    const fetchSpy = vi.spyOn(globalThis, "fetch");
    await runExport(job);
    expect(withSource).toHaveBeenCalledTimes(1);
    expect(withSource.mock.calls[0][0]).toBe(USER);
    expect(updates).toContainEqual(expect.objectContaining({ status: "failed", failure_reason: "workspace_source_unavailable" }));
    expect(updates.some((u) => u.status === "completed")).toBe(false);
    expect(sendFailed).toHaveBeenCalledWith(USER, job.id, "workspace_source_unavailable");
    expect(sendReady).not.toHaveBeenCalled();
    expect(fetchSpy).not.toHaveBeenCalled();
    expect(fs.existsSync(path.join(root, "dsar-exports"))).toBe(false);
  });

  it("the failure reason map: timeout wins, then the cap, then the source, else archive_error", () => {
    const unavailable = new WorkspaceSourceUnavailableError("non_transient", 1);
    expect(dsarFailureReasonFor(unavailable, true)).toBe("job_timeout");
    expect(dsarFailureReasonFor(new BundleTooLargeError("x"), false)).toBe("bundle_too_large");
    expect(dsarFailureReasonFor(unavailable, false)).toBe("workspace_source_unavailable");
    expect(dsarFailureReasonFor(new Error("other"), false)).toBe("archive_error");
  });
});

describe("runExport — the job row is re-read before upload and before complete (X6)", () => {
  const job = { id: "22222222-3333-4444-8555-666666666666", user_id: USER, owner_session_id: "s" };
  const objectPath = `${USER}/${job.id}.zip`;
  const buildNone = () =>
    withSource.mockImplementation(async (...a: unknown[]) => {
      const fn = a[3] as (ws: DsarWorkspaceInput) => Promise<unknown>;
      return fn({ source: "none", roots: [], aliases: [] });
    });
  const okUpload = () => vi.spyOn(globalThis, "fetch").mockImplementation(async () => new Response("", { status: 200 }));
  /** The UPDATEs that move the status (the claim-token stamp carries no status). */
  const statusUpdates = () => jobUpdates.filter((u) => u.payload.status !== undefined);
  /** The claim token this worker stamped on the row right after the claim. */
  const stampedToken = () => jobUpdates.find((u) => u.payload.status === undefined && u.payload.started_at !== undefined)?.payload
    .started_at as string;
  /** Another process's startup orphan reset, then another worker's claim (the rolling-deploy race). */
  const reclaimedByAnotherWorker = () => {
    jobStatus = "running";
    jobStartedAt = OTHER_CLAIM;
  };

  it("the happy path: the claim is stamped, then upload, then a completed UPDATE bound to that claim, then the ready email", async () => {
    buildNone();
    const fetchSpy = okUpload();
    await runExport(job);
    expect(fetchSpy).toHaveBeenCalledTimes(1);
    const token = stampedToken();
    expect(token).toMatch(/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}Z$/);
    expect(jobUpdates[0]).toEqual({
      payload: { started_at: token },
      filters: { id: job.id, status: "running", notice_snapshot_required: false },
    });
    const complete = jobUpdates.find((u) => u.payload.status === "completed");
    expect(complete?.filters).toEqual({ id: job.id, status: "running", started_at: token });
    expect(sendReady).toHaveBeenCalledTimes(1);
    expect(storageRemoves).toEqual([]);
  });

  it("refuses a snapshot job before the legacy worker stamps or assembles it", async () => {
    noticeSnapshotRequired = true;
    buildNone();
    const fetchSpy = okUpload();
    await runExport(job);
    expect(jobStartedAt).toBe("claimed-by-rpc");
    expect(withSource).not.toHaveBeenCalled();
    expect(fetchSpy).not.toHaveBeenCalled();
    expect(statusUpdates()).toEqual([]);
    expect(sendReady).not.toHaveBeenCalled();
    expect(sendFailed).not.toHaveBeenCalled();
  });

  it("the row left running before the worker could stamp its claim: nothing is built, uploaded or written", async () => {
    jobStatus = "failed";
    buildNone();
    const fetchSpy = okUpload();
    await runExport(job);
    expect(withSource).not.toHaveBeenCalled();
    expect(fetchSpy).not.toHaveBeenCalled();
    expect(statusUpdates()).toEqual([]);
    expect(sendReady).not.toHaveBeenCalled();
    expect(sendFailed).not.toHaveBeenCalled();
  });

  it("the job stopped running while the archive was built (account deletion): no upload, no UPDATE, no email", async () => {
    withSource.mockImplementation(async (...a: unknown[]) => {
      const fn = a[3] as (ws: DsarWorkspaceInput) => Promise<unknown>;
      const r = await fn({ source: "none", roots: [], aliases: [] });
      jobStatus = "failed";
      return r;
    });
    const fetchSpy = okUpload();
    await runExport(job);
    expect(fetchSpy).not.toHaveBeenCalled();
    expect(statusUpdates()).toEqual([]);
    expect(sendReady).not.toHaveBeenCalled();
    expect(sendFailed).not.toHaveBeenCalled();
    expect(fs.readdirSync(path.join(root, "dsar-exports"))).toEqual([]);
  });

  it("the job stopped running during the upload: the uploaded object is removed, no completed UPDATE, no email", async () => {
    buildNone();
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => {
      jobStatus = "failed";
      return new Response("", { status: 200 });
    });
    await runExport(job);
    expect(storageRemoves).toEqual([[objectPath]]);
    expect(jobUpdates.some((u) => u.payload.status === "completed")).toBe(false);
    expect(sendReady).not.toHaveBeenCalled();
    expect(sendFailed).not.toHaveBeenCalled();
  });

  it("the conditional completed UPDATE matches no row: the uploaded object is removed and no ready email is sent", async () => {
    buildNone();
    okUpload();
    completeUpdateMatchesNothing = true;
    await runExport(job);
    expect(jobUpdates.find((u) => u.payload.status === "completed")?.filters).toEqual({
      id: job.id,
      status: "running",
      started_at: stampedToken(),
    });
    expect(storageRemoves).toEqual([[objectPath]]);
    expect(sendReady).not.toHaveBeenCalled();
  });

  it("a failure on a job that is no longer running writes nothing over it and sends no failure email", async () => {
    withSource.mockImplementation(async () => {
      jobStatus = "failed";
      throw new WorkspaceSourceUnavailableError("transient", 3);
    });
    await runExport(job);
    const failed = jobUpdates.find((u) => u.payload.status === "failed");
    expect(failed?.filters).toEqual({ id: job.id, status: "running", started_at: stampedToken() });
    expect(jobStatus).toBe("failed");
    expect(sendFailed).not.toHaveBeenCalled();
  });

  describe("claim binding (code-quality P2): a row another worker re-claimed is never completed by this one", () => {
    it("re-claimed while the archive was built: no upload, no completed UPDATE, no email, the other claim untouched", async () => {
      withSource.mockImplementation(async (...a: unknown[]) => {
        const fn = a[3] as (ws: DsarWorkspaceInput) => Promise<unknown>;
        const r = await fn({ source: "none", roots: [], aliases: [] });
        reclaimedByAnotherWorker();
        return r;
      });
      const fetchSpy = okUpload();
      await runExport(job);
      expect(fetchSpy).not.toHaveBeenCalled();
      expect(statusUpdates()).toEqual([]);
      expect(jobStatus).toBe("running");
      expect(jobStartedAt).toBe("2026-12-03T10:00:00.999999Z");
      expect(sendReady).not.toHaveBeenCalled();
      expect(sendFailed).not.toHaveBeenCalled();
    });

    it("re-claimed during the upload: no completed UPDATE, no email, and the object (the other worker's path) is NOT removed", async () => {
      buildNone();
      vi.spyOn(globalThis, "fetch").mockImplementation(async () => {
        reclaimedByAnotherWorker();
        return new Response("", { status: 200 });
      });
      await runExport(job);
      expect(statusUpdates()).toEqual([]);
      expect(jobStatus).toBe("running");
      expect(storageRemoves).toEqual([]);
      expect(sendReady).not.toHaveBeenCalled();
      expect(sendFailed).not.toHaveBeenCalled();
    });

    it("re-claimed, then this worker's job throws: its failed UPDATE is bound to its own claim and matches nothing", async () => {
      withSource.mockImplementation(async () => {
        reclaimedByAnotherWorker();
        throw new WorkspaceSourceUnavailableError("transient", 3);
      });
      await runExport(job);
      const failed = jobUpdates.find((u) => u.payload.status === "failed");
      expect(failed?.filters.started_at).toBe(stampedToken());
      expect(failed?.filters.started_at).not.toBe("2026-12-03T10:00:00.999999Z");
      expect(jobStatus).toBe("running");
      expect(sendFailed).not.toHaveBeenCalled();
    });
  });

  it("(code-quality P3) the post-upload re-check throws: the job fails and the uploaded bundle is removed", async () => {
    buildNone();
    okUpload();
    failStatusReadNumber = 2; // 1 = before upload, 2 = after upload
    await runExport(job);
    expect(jobUpdates.find((u) => u.payload.status === "failed")?.payload.failure_reason).toBe("archive_error");
    expect(jobStatus).toBe("failed");
    expect(storageRemoves).toEqual([[objectPath]]);
    expect(sendFailed).toHaveBeenCalledTimes(1);
    expect(sendReady).not.toHaveBeenCalled();
  });

  it("(R3-4) the claim stamp throws while another worker's token is on the row: nothing is written, no email, Sentry told", async () => {
    stampThrowsUnderOtherClaim = true;
    buildNone();
    const fetchSpy = okUpload();
    await runExport(job);
    expect(withSource).not.toHaveBeenCalled();
    expect(fetchSpy).not.toHaveBeenCalled();
    expect(statusUpdates()).toEqual([]);
    expect(jobStatus).toBe("running");
    expect(jobStartedAt).toBe(OTHER_CLAIM);
    expect(sendFailed).not.toHaveBeenCalled();
    expect(sendReady).not.toHaveBeenCalled();
    expect(storageRemoves).toEqual([]);
    // R4-9: the stamp is the only job-row call; no read, no UPDATE follows it.
    expect(jobCalls.map((c) => c.kind)).toEqual(["update"]);
    expect(reportSilentFallback).toHaveBeenCalledTimes(1);
    expect(reportSilentFallback.mock.calls[0][1]).toMatchObject({
      feature: "dsar-export",
      op: "dsar-export-claim-stamp",
      extra: { jobId: job.id },
    });
  });

  describe("(R3-8) the completed UPDATE answers an error", () => {
    it("it committed before the client gave up: the re-read under this claim sees completed, the ready email goes out", async () => {
      buildNone();
      okUpload();
      completeUpdateCommitsThenErrors = true;
      await runExport(job);
      expect(jobStatus).toBe("completed");
      expect(statusUpdates().map((u) => u.payload.status)).toEqual(["completed"]);
      expect(sendReady).toHaveBeenCalledTimes(1);
      expect(sendFailed).not.toHaveBeenCalled();
      expect(storageRemoves).toEqual([]);
      const reads = jobCalls.filter((c) => c.kind === "read");
      expect(reads).toHaveLength(3); // pre-upload, post-upload, then the re-read after the error
    });

    it("it did not commit: the job fails under this claim, the failure email goes out and the bundle is removed", async () => {
      buildNone();
      okUpload();
      completeUpdateErrors = true;
      await runExport(job);
      expect(jobStatus).toBe("failed");
      expect(jobUpdates.find((u) => u.payload.status === "failed")?.filters.started_at).toBe(stampedToken());
      expect(sendReady).not.toHaveBeenCalled();
      expect(sendFailed).toHaveBeenCalledWith(USER, job.id, "archive_error");
      expect(storageRemoves).toEqual([[objectPath]]);
    });
  });

  describe("(R3-8) which uploaded bundles are kept", () => {
    it("catch path, re-claimed during the upload: the failed UPDATE matches nothing, so the other claim's object is kept", async () => {
      buildNone();
      vi.spyOn(globalThis, "fetch").mockImplementation(async () => {
        reclaimedByAnotherWorker();
        return new Response("", { status: 200 });
      });
      failStatusReadNumber = 2; // the post-upload re-check throws
      await runExport(job);
      expect(jobUpdates.find((u) => u.payload.status === "failed")?.filters.started_at).toBe(stampedToken());
      expect(jobStatus).toBe("running");
      expect(jobStartedAt).toBe(OTHER_CLAIM);
      expect(storageRemoves).toEqual([]);
      expect(sendFailed).not.toHaveBeenCalled();
    });

    it("the held-elsewhere read errors: the object is kept", async () => {
      buildNone();
      vi.spyOn(globalThis, "fetch").mockImplementation(async () => {
        jobStatus = "failed";
        return new Response("", { status: 200 });
      });
      failStatusReadNumber = 3; // 1 = before upload, 2 = after upload, 3 = the held-elsewhere read
      await runExport(job);
      expect(statusReads).toBe(3);
      expect(storageRemoves).toEqual([]);
      expect(sendFailed).not.toHaveBeenCalled();
    });

    it.each([
      ["delivered", "removed"],
      ["expired", "removed"],
      ["failed", "removed"],
      ["pending", "removed"],
      ["completed", "kept"],
    ] as const)("the row turned %s (another claim) during the upload: the object is %s", async (st, outcome) => {
      buildNone();
      vi.spyOn(globalThis, "fetch").mockImplementation(async () => {
        jobStatus = st;
        jobStartedAt = OTHER_CLAIM;
        return new Response("", { status: 200 });
      });
      await runExport(job);
      expect(storageRemoves).toEqual(outcome === "removed" ? [[objectPath]] : []);
      expect(sendReady).not.toHaveBeenCalled();
      expect(sendFailed).not.toHaveBeenCalled();
    });

    it("the failed UPDATE errors while the row is still running under this worker's claim: the object is this worker's, removed", async () => {
      buildNone();
      okUpload();
      failStatusReadNumber = 2; // the post-upload re-check throws
      failedUpdateErrors = true;
      await runExport(job);
      expect(jobStatus).toBe("running");
      expect(jobStartedAt).toBe(stampedToken());
      // R4-9: the re-read under this claim says `running`, so the outcome is unknown: no email, Sentry told.
      expect(sendFailed).not.toHaveBeenCalled();
      expect(sendReady).not.toHaveBeenCalled();
      expect(reportSilentFallback.mock.calls.map((c) => c[1].op)).toEqual(["dsar-export-failed-update-unknown"]);
      expect(storageRemoves).toEqual([[objectPath]]);
    });

    it("(R4-9) the held-elsewhere check is ONE read of status and started_at, and a different claim keeps the object", async () => {
      buildNone();
      vi.spyOn(globalThis, "fetch").mockImplementation(async () => {
        reclaimedByAnotherWorker();
        return new Response("", { status: 200 });
      });
      await runExport(job);
      const reads = jobCalls.filter((c) => c.kind === "read");
      // pre-upload and post-upload re-checks under the claim, then the single held-elsewhere read
      expect(reads.map((c) => c.select)).toEqual(["status", "status", "status, started_at"]);
      expect(storageRemoves).toEqual([]);
    });
  });

  describe("(R4-9) the catch-path failed UPDATE errors: the row is re-read under this claim and the email follows it", () => {
    const failedUnknownReports = () =>
      reportSilentFallback.mock.calls.filter((c) => c[1]?.op === "dsar-export-failed-update-unknown");

    it("the complete UPDATE committed late, the failed UPDATE errors, the re-read says completed: the ready email only", async () => {
      buildNone();
      okUpload();
      completeUpdateErrors = true; // the client gave up; the re-read right after still sees running
      failedUpdateErrors = true;
      onFailedUpdate = () => {
        jobStatus = "completed"; // the complete UPDATE commits while the failed UPDATE waits on the row lock
      };
      await runExport(job);
      expect(jobStatus).toBe("completed");
      expect(sendReady).toHaveBeenCalledTimes(1);
      expect(sendFailed).not.toHaveBeenCalled();
      expect(storageRemoves).toEqual([]);
      expect(failedUnknownReports()).toEqual([]);
    });

    it("the complete UPDATE committed late and the failed UPDATE matches no row: the re-read says completed, the ready email only", async () => {
      buildNone();
      okUpload();
      completeUpdateErrors = true;
      onFailedUpdate = () => {
        jobStatus = "completed";
      };
      await runExport(job);
      expect(jobStatus).toBe("completed");
      expect(sendReady).toHaveBeenCalledTimes(1);
      expect(sendFailed).not.toHaveBeenCalled();
      expect(storageRemoves).toEqual([]);
    });

    it("the failed UPDATE committed, then errored on the client: the re-read says failed, the failure email only", async () => {
      buildNone();
      okUpload();
      failStatusReadNumber = 2; // the post-upload re-check throws
      failedUpdateErrors = true;
      onFailedUpdate = () => {
        jobStatus = "failed";
        jobFailureReason = "archive_error";
      };
      await runExport(job);
      expect(sendFailed).toHaveBeenCalledTimes(1);
      expect(sendFailed).toHaveBeenCalledWith(USER, job.id, "archive_error");
      expect(sendReady).not.toHaveBeenCalled();
      expect(storageRemoves).toEqual([[objectPath]]);
      expect(failedUnknownReports()).toEqual([]);
    });

    it("(R5-5) the account-deletion cascade failed the row while the failed UPDATE was in flight: the re-read reads its reason, no email", async () => {
      buildNone();
      okUpload();
      failStatusReadNumber = 2; // the post-upload re-check throws
      failedUpdateErrors = true;
      onFailedUpdate = () => {
        // account-delete.ts step 1.5 flips the row (started_at untouched, so it is still under this claim)
        jobStatus = "failed";
        jobFailureReason = DSAR_ACCOUNT_DELETED_FAILURE_REASON;
      };
      await runExport(job);
      const reads = jobCalls.filter((c) => c.kind === "read").map((c) => c.select);
      // pre-upload and post-upload re-checks, then the catch-path re-read with the reason
      expect(reads).toEqual(["status", "status", "status, failure_reason"]);
      expect(sendFailed).not.toHaveBeenCalled();
      expect(sendReady).not.toHaveBeenCalled();
      expect(failedUnknownReports()).toEqual([]);
      // the row is failed under this claim: the object is this worker's, removed
      expect(storageRemoves).toEqual([[objectPath]]);
    });

    it("(R5-5, R6-10) account-delete.ts step 1.5 writes the shared reason constant, not its own literal", () => {
      const src = fs.readFileSync(path.join(__dirname, "..", "server", "account-delete.ts"), "utf8");
      expect(src).toContain(`import { DSAR_ACCOUNT_DELETED_FAILURE_REASON } from "@/server/dsar-failure-reason";`);
      expect(src).toContain("failure_reason: DSAR_ACCOUNT_DELETED_FAILURE_REASON,");
      expect(src.includes(JSON.stringify(DSAR_ACCOUNT_DELETED_FAILURE_REASON)), "a second copy of the literal").toBe(false);
      expect(DSAR_ACCOUNT_DELETED_FAILURE_REASON).toBe("account_deleted_during_export");
      expect(dsarFailureCopy(DSAR_ACCOUNT_DELETED_FAILURE_REASON)).toMatch(/account was deleted/i);
    });

    it("the re-read itself errors: no email at all, Sentry told, and the object under this worker's own claim is removed", async () => {
      buildNone();
      okUpload();
      completeUpdateErrors = true;
      failedUpdateErrors = true;
      failStatusReadNumber = 4; // 1 pre-upload, 2 post-upload, 3 after the complete error, 4 after the failed error
      await runExport(job);
      expect(sendFailed).not.toHaveBeenCalled();
      expect(sendReady).not.toHaveBeenCalled();
      expect(failedUnknownReports()).toHaveLength(1);
      expect(failedUnknownReports()[0][1]).toMatchObject({ feature: "dsar-export", extra: { jobId: job.id } });
      // the held-elsewhere read compares the PostgREST-formatted started_at with this worker's token: same claim, removed
      expect(jobCalls.filter((c) => c.kind === "read").at(-1)?.select).toBe("status, started_at");
      expect(storageRemoves).toEqual([[objectPath]]);
    });
  });

  it("(test-design P3) the fake refuses a job-row read or UPDATE with an unexpected select list", async () => {
    const { createServiceClient } = await import("@/lib/supabase/service");
    const svc = createServiceClient() as unknown as {
      from: (t: string) => { select: (c: string) => { eq: (k: string, v: string) => PromiseLike<{ error: unknown }> } };
    };
    const r = await svc.from("dsar_export_jobs").select("status, user_id").eq("id", job.id);
    expect(r.error).toMatchObject({ message: "fake: unmodelled select dsar_export_jobs(status, user_id)" });
    expect((await svc.from("dsar_export_jobs").select("status").eq("id", job.id)).error).toBeNull();
    expect((await svc.from("dsar_export_jobs").select("status, failure_reason").eq("id", job.id)).error).toBeNull();
    expect((await svc.from("dsar_export_jobs").select("status, started_at").eq("id", job.id)).error).toBeNull();
  });

  describe("(R3-8) the ready and failed emails are bounded at 15 s", () => {
    it("a ready email that never answers: the export still ends, completed, and the timeout is reported", async () => {
      buildNone();
      okUpload();
      sendReady.mockImplementation(() => new Promise<boolean>(() => {}));
      vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
      try {
        const run = runExport(job);
        await vi.waitFor(() => expect(sendReady).toHaveBeenCalledTimes(1));
        await vi.advanceTimersByTimeAsync(15_000);
        await run;
      } finally {
        vi.useRealTimers();
      }
      expect(jobStatus).toBe("completed");
      expect(warnSilentFallback).toHaveBeenCalledTimes(1);
      expect(warnSilentFallback.mock.calls[0][1]).toMatchObject({
        op: "dsar-export-email-timeout",
        extra: { jobId: job.id, kind: "ready" },
      });
    });

    it("a failed email that never answers: the export still ends, failed, and the timeout is reported", async () => {
      withSource.mockImplementation(async () => {
        throw new WorkspaceSourceUnavailableError("transient", 3);
      });
      sendFailed.mockImplementation(() => new Promise<boolean>(() => {}));
      vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
      try {
        const run = runExport(job);
        await vi.waitFor(() => expect(sendFailed).toHaveBeenCalledTimes(1));
        await vi.advanceTimersByTimeAsync(15_000);
        await run;
      } finally {
        vi.useRealTimers();
      }
      expect(jobStatus).toBe("failed");
      expect(warnSilentFallback.mock.calls[0][1]).toMatchObject({ extra: { jobId: job.id, kind: "failed" } });
    });

    it("an email send that throws never fails a completed job and mirrors to Sentry via reportSilentFallback without redundant log.error (#8629)", async () => {
      buildNone();
      okUpload();
      const err = new Error("resend down");
      sendReady.mockImplementation(async () => {
        throw err;
      });
      await runExport(job);
      expect(jobStatus).toBe("completed");
      expect(statusUpdates().map((u) => u.payload.status)).toEqual(["completed"]);
      expect(sendFailed).not.toHaveBeenCalled();
      expect(warnSilentFallback).not.toHaveBeenCalled();
      expect(childLogError).not.toHaveBeenCalled();
      expect(reportSilentFallback).toHaveBeenCalledWith(
        { name: "Error", message: "resend down" },
        expect.objectContaining({
          feature: "dsar-export",
          op: "dsar-export-email-throw",
          message: "DSAR ready email threw",
          extra: { jobId: job.id, kind: "ready", afterTimeout: false },
        }),
      );
      expect(reportSilentFallback.mock.calls[0][0]).not.toBeInstanceOf(Error);
    });

    it("a synchronous throw from the email helper is caught and mirrored via reportSilentFallback", async () => {
      buildNone();
      okUpload();
      const err = new Error("sync throw before promise");
      sendReady.mockImplementation(() => {
        throw err;
      });
      await runExport(job);
      expect(jobStatus).toBe("completed");
      expect(warnSilentFallback).not.toHaveBeenCalled();
      expect(childLogError).not.toHaveBeenCalled();
      expect(reportSilentFallback).toHaveBeenCalledWith(
        { name: "Error", message: "sync throw before promise" },
        expect.objectContaining({
          feature: "dsar-export",
          op: "dsar-export-email-throw",
          message: "DSAR ready email threw",
          extra: { jobId: job.id, kind: "ready", afterTimeout: false },
        }),
      );
      expect(reportSilentFallback.mock.calls[0][0]).not.toBeInstanceOf(Error);
    });

    it("an email rejection arriving after the 15 s timeout tags afterTimeout: true", async () => {
      buildNone();
      okUpload();
      let rejectSend!: (e: Error) => void;
      sendReady.mockImplementation(
        () =>
          new Promise<boolean>((_resolve, reject) => {
            rejectSend = reject;
          }),
      );
      const err = new Error("late resend rejection");
      vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
      try {
        const run = runExport(job);
        await vi.waitFor(() => expect(sendReady).toHaveBeenCalledTimes(1));
        await vi.advanceTimersByTimeAsync(15_000);
        await run;
      } finally {
        vi.useRealTimers();
      }
      expect(warnSilentFallback).toHaveBeenCalledTimes(1);
      expect(warnSilentFallback.mock.calls[0][1]).toMatchObject({
        op: "dsar-export-email-timeout",
        extra: { jobId: job.id, kind: "ready" },
      });
      rejectSend(err);
      await vi.waitFor(() => expect(reportSilentFallback).toHaveBeenCalledTimes(1));
      expect(childLogError).not.toHaveBeenCalled();
      expect(reportSilentFallback).toHaveBeenCalledWith(
        { name: "Error", message: "late resend rejection" },
        expect.objectContaining({
          feature: "dsar-export",
          op: "dsar-export-email-throw",
          message: "DSAR ready email threw",
          extra: { jobId: job.id, kind: "ready", afterTimeout: true },
        }),
      );
      expect(reportSilentFallback.mock.calls[0][0]).not.toBeInstanceOf(Error);
    });

    it("a failed email send that throws keeps the failed job status and mirrors to Sentry via reportSilentFallback without redundant log.error (#8629)", async () => {
      withSource.mockImplementation(async () => {
        throw new WorkspaceSourceUnavailableError("transient", 3);
      });
      const err = new Error("resend unavailable");
      sendFailed.mockImplementation(async () => {
        throw err;
      });
      await runExport(job);
      expect(jobStatus).toBe("failed");
      expect(warnSilentFallback).not.toHaveBeenCalled();
      const emailThrowLogCalls = childLogError.mock.calls.filter(
        (c) =>
          c.includes("DSAR job email threw") ||
          c.some((a) => typeof a === "object" && a !== null && (a as { err?: unknown }).err === err),
      );
      expect(emailThrowLogCalls).toEqual([]);
      expect(reportSilentFallback).toHaveBeenCalledWith(
        { name: "Error", message: "resend unavailable" },
        expect.objectContaining({
          feature: "dsar-export",
          op: "dsar-export-email-throw",
          message: "DSAR failed email threw",
          extra: { jobId: job.id, kind: "failed", afterTimeout: false },
        }),
      );
      expect(reportSilentFallback.mock.calls[0][0]).not.toBeInstanceOf(Error);
    });
  });

  it("(performance P3) every job-row read and UPDATE carries its own 15 s timeout signal, never the job's signal", async () => {
    const timeout = vi.spyOn(AbortSignal, "timeout");
    buildNone();
    okUpload();
    await runExport(job);
    expect(jobCalls.length).toBeGreaterThanOrEqual(4); // stamp, 2 re-checks, complete
    const issued = timeout.mock.results.map((r) => r.value);
    for (const c of jobCalls) expect(issued).toContain(c.signal);
    expect(timeout.mock.calls.every((c) => c[0] === 15_000)).toBe(true);
  });

  it("(performance P3) the catch-path failed UPDATE carries a fresh timeout signal even after the job's signal aborted", async () => {
    const timeout = vi.spyOn(AbortSignal, "timeout");
    let jobSignal: AbortSignal | null = null;
    withSource.mockImplementation(
      (...a: unknown[]) =>
        new Promise((_resolve, reject) => {
          jobSignal = a[1] as AbortSignal;
          jobSignal.addEventListener("abort", () => reject(jobSignal!.reason), { once: true });
        }),
    );
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    try {
      const run = runExport(job);
      await vi.advanceTimersByTimeAsync(JOB_HARD_TIMEOUT_MS);
      await run;
    } finally {
      vi.useRealTimers();
    }
    expect(jobSignal!.aborted).toBe(true);
    const failed = jobCalls.find((c) => c.payload?.status === "failed");
    expect(failed?.payload?.failure_reason).toBe("job_timeout");
    expect(failed?.signal).toBeDefined();
    expect(failed?.signal).not.toBe(jobSignal);
    expect(failed?.signal?.aborted).toBe(false);
    expect(timeout.mock.results.map((r) => r.value)).toContain(failed?.signal);
    expect(jobStatus).toBe("failed");
  });

  it("(performance P3) a Storage removal that never answers is bounded: the export still ends", async () => {
    buildNone();
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => {
      jobStatus = "failed";
      return new Response("", { status: 200 });
    });
    storageRemoveHangs = true;
    const removeCalled = new Promise<void>((resolve) => {
      onStorageRemove = resolve;
    });
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    try {
      const run = runExport(job);
      await removeCalled;
      await vi.advanceTimersByTimeAsync(15_000);
      await run;
      expect(storageRemoves).toEqual([[objectPath]]);
      expect(sendReady).not.toHaveBeenCalled();
    } finally {
      vi.useRealTimers();
    }
  });
});

describe("startDsarExportReaper — one export at a time per process (X5)", () => {
  afterEach(() => {
    vi.useRealTimers();
    __resetDsarReaperForTests();
  });

  it("a tick while an export is still running claims nothing; the next tick after it ends claims again", async () => {
    vi.useFakeTimers();
    let release: () => void = () => {};
    withSource.mockImplementation(
      () =>
        new Promise((_resolve, reject) => {
          release = () => reject(new WorkspaceSourceUnavailableError("transient", 1));
        }),
    );
    claimRows = [{ id: "33333333-4444-4555-8666-777777777777", user_id: USER, owner_session_id: "s" }];
    const worker = await startDsarExportReaper();
    try {
      await vi.advanceTimersByTimeAsync(5_000);
      expect(claimCalls).toBe(1);
      await vi.advanceTimersByTimeAsync(5_000);
      await vi.advanceTimersByTimeAsync(5_000);
      expect(claimCalls).toBe(1);
      expect(withSource).toHaveBeenCalledTimes(1);
      release();
      await vi.advanceTimersByTimeAsync(0);
      claimRows = [];
      await vi.advanceTimersByTimeAsync(5_000);
      expect(claimCalls).toBe(2);
    } finally {
      release();
      await worker.stop();
    }
  });
});
