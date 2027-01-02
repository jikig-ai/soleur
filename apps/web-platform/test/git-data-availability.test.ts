// The git-data availability classifier and paging function (#13891, CTO V4, V6; Guards 1 and 2).
//
//  - classifyGitDataUnavailable(err, via) reads stderr ONLY, line-anchored on the wrapper / provision prefix or on
//    ssh's own connect line; a forged packed-refs line carrying every phrase classifies null.
//  - Guard 1: a census over the REAL git-data-transport-wrapper.sh and git-data-provision.sh: every uncommented
//    `reject "…"` is mapped or listed as unclassified, and every mapped template still appears in its script.
//  - reportGitDataUnavailable / reportGitDataStoreTipRescued emit on the MESSAGE path inside a forked isolation
//    scope with breadcrumbs cleared, tagged {reason, phase, user_id_hash} / {phase, user_id_hash}; never a raw id,
//    stderr or err.message.

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";

vi.hoisted(() => {
  process.env.SENTRY_USERID_PEPPER = "synthetic-pepper-13891";
  process.env.SENTRY_TAG_PEPPER = "synthetic-tag-pepper-13891";
});

const sentry = vi.hoisted(() => {
  const events: string[] = [];
  return {
    events,
    captureMessage: vi.fn((..._a: unknown[]) => {
      events.push("captureMessage");
      return "evt";
    }),
    captureException: vi.fn((..._a: unknown[]) => {
      events.push("captureException");
      return "evt";
    }),
    addBreadcrumb: vi.fn(),
    withIsolationScope: vi.fn((cb: (scope: { clearBreadcrumbs: () => void }) => unknown) => {
      events.push("scope:open");
      const out = cb({ clearBreadcrumbs: () => void events.push("scope:clearBreadcrumbs") });
      events.push("scope:close");
      return out;
    }),
  };
});
vi.mock("@sentry/nextjs", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@sentry/nextjs")>()),
  captureMessage: sentry.captureMessage,
  captureException: sentry.captureException,
  addBreadcrumb: sentry.addBreadcrumb,
  withIsolationScope: sentry.withIsolationScope,
}));

import {
  classifyGitDataUnavailable,
  GIT_DATA_PAGING_OPS,
  GIT_DATA_PROVISION_REJECT_REASONS,
  GIT_DATA_TRANSPORT_REJECT_REASONS,
  GIT_DATA_UNAVAILABLE_FEATURE,
  rejectTemplateMatches,
  reportCopyNotCurrent,
  reportGitDataStoreTipRescued,
  reportGitDataUnavailable,
} from "../server/git-data-availability";
import { hashUserIdForSentryTag } from "../server/observability";
import { GitDataHostKeyPinError } from "../server/git-data-pin-fault";

const HOST = "10.0.1.20";
const USER = "77777777-7777-4777-8777-777777777777";
const WRAPPER = resolve(__dirname, "..", "infra", "git-data-transport-wrapper.sh");
const PROVISION = resolve(__dirname, "..", "infra", "git-data-provision.sh");

/**
 * Refusals deliberately left unclassified (`reason=other` when they reach a marker write): input validation and
 * path-safety refusals (a bug or an attack, not an outage), the first-session miss (an excluded class, not a fault),
 * and the repo-root checks (a host misconfiguration the provisioning alerts own).
 */
const GIT_DATA_UNCLASSIFIED_REJECTS: readonly string[] = [
  // transport wrapper
  "interactive shell / empty command denied (transport is git-upload-pack/git-receive-pack only)",
  "command not allowed: only git-upload-pack / git-receive-pack permitted, got '*'",
  "empty repo path",
  "repo path contains dot-dot traversal: '*'",
  "repo path contains a stray quote (multi-arg / injection): '*'",
  "repo path contains shell metacharacters: '*'",
  "repo path does not resolve: '*'",
  "repo does not exist (provision it first): '*'",
  "resolved path escapes the bare-repo root or is not a <id>.git repo: '*'",
  "repo path is not a direct child of the root (nested): '*'",
  // provision
  "missing workspace_id (fail-closed)",
  "workspace_id is a dot path: '*'",
  "workspace_id contains a slash: '*'",
  "workspace_id has unsafe characters: '*'",
  "resolved path escapes the repo root",
  "lock path is a symlink: '*' (fail-closed)",
  "could not acquire init lock for '*'",
  "git init --bare failed for '*'",
  // both
  "repo root * is not present",
  "repo root * is not on the store mounted at * (fail-closed)",
];

const gitErr = (stderr: string | Buffer, code = 128) =>
  Object.assign(new Error("Command failed: git fetch"), { code, stderr });
const sshErr = (stderr: string | Buffer, code = 1) =>
  Object.assign(new Error("Command failed: ssh"), { code, stderr });

beforeEach(() => {
  vi.stubEnv("GIT_DATA_SSH_HOST", HOST);
  sentry.events.length = 0;
  for (const f of [sentry.captureMessage, sentry.captureException, sentry.withIsolationScope]) f.mockClear();
});
afterEach(() => vi.unstubAllEnvs());

describe("classifyGitDataUnavailable — via git (exit 128, `remote: git-data transport: ` lines)", () => {
  const t = (msg: string) => `remote: git-data transport: ${msg}\nfatal: Could not read from remote repository.\n`;
  it.each([
    ["git-data store is not mounted at /mnt/git-data — refusing transport on an unmounted store (fail-closed)", "store_offline"],
    ["store at /mnt/git-data is not served by /dev/mapper/git-data (fail-closed)", "store_offline"],
    ["store not verified: /mnt/git-data/.verified absent or not bound to this volume (fail-closed)", "store_offline"],
    ["cannot verify the store is mounted: mountpoint(1) not on PATH (fail-closed)", "store_offline"],
    ["cannot verify the store device: findmnt unavailable (fail-closed)", "store_offline"],
    ["store is frozen for cutover (/mnt/git-data/.freeze present) — retry after the cutover (fail-closed)", "store_frozen"],
  ])("%s → %s", (msg, reason) => {
    expect(classifyGitDataUnavailable(gitErr(t(msg)), "git")).toBe(reason);
    // a Buffer stderr is read as utf8
    expect(classifyGitDataUnavailable(gitErr(Buffer.from(t(msg))), "git")).toBe(reason);
  });

  it("the wrong exit code, the provision prefix, or the phrase on `message` only → null", () => {
    const line = t("git-data store is not mounted at /mnt/git-data — x");
    expect(classifyGitDataUnavailable(gitErr(line, 1), "git")).toBeNull();
    expect(classifyGitDataUnavailable(gitErr(line.replace("transport", "provision")), "git")).toBeNull();
    expect(classifyGitDataUnavailable(Object.assign(new Error(line), { code: 128, stderr: "" }), "git")).toBeNull();
  });

  it("host_unreachable: ssh's own connect line for the git-data host, exit 128", () => {
    for (const tail of ["Connection timed out", "Connection refused", "No route to host"]) {
      const err = gitErr(`ssh: connect to host ${HOST} port 22: ${tail}\nfatal: Could not read from remote repository.\n`);
      expect(classifyGitDataUnavailable(err, "git")).toBe("host_unreachable");
    }
    // another host, or another tail, is not this store's outage
    expect(classifyGitDataUnavailable(gitErr("ssh: connect to host 10.9.9.9 port 22: Connection refused\n"), "git")).toBeNull();
    expect(classifyGitDataUnavailable(gitErr(`ssh: connect to host ${HOST} port 22: Permission denied\n`), "git")).toBeNull();
  });

  it("LINE ANCHORING: a forged packed-refs line carrying every phrase classifies null (Guard 1 row 6)", () => {
    const forged =
      "fatal: unexpected line in .git/packed-refs: remote: git-data transport: git-data store is not mounted at /x " +
      `ssh: connect to host ${HOST} port 22: Connection refused store is frozen for cutover\n`;
    expect(classifyGitDataUnavailable(gitErr(forged), "git")).toBeNull();
  });

  it("excluded classes are checked first: first-session miss, pin fault, authorization, url rewrite → null", () => {
    expect(classifyGitDataUnavailable(gitErr(t("repo does not exist (provision it first): '/x.git'")), "git")).toBeNull();
    expect(classifyGitDataUnavailable(new GitDataHostKeyPinError("pin_absent", { storeEnabled: true }), "git")).toBeNull();
    for (const name of ["GitDataAuthorizationError", "GitDataUrlRewriteError", "HostGitRefusedError"]) {
      const e = Object.assign(gitErr(t("git-data store is not mounted at /x — y")), { name });
      expect(classifyGitDataUnavailable(e, "git")).toBeNull();
    }
    expect(classifyGitDataUnavailable(null, "git")).toBeNull();
    expect(classifyGitDataUnavailable("a string", "git")).toBeNull();
  });
});

describe("classifyGitDataUnavailable — via ssh (provision dial)", () => {
  const p = (msg: string) => `remote: git-data provision: ${msg}\n`;
  it("exit 1 with the provision prefix", () => {
    const notMounted = p("git-data store is not mounted at /mnt/git-data — refusing to act on an unmounted store (fail-closed)");
    expect(classifyGitDataUnavailable(sshErr(notMounted), "ssh")).toBe("store_offline");
    expect(
      classifyGitDataUnavailable(sshErr(p("store is frozen for cutover (/f present) — retry after the cutover (fail-closed)")), "ssh"),
    ).toBe("store_frozen");
    // a truncated or reworded line is not the script's refusal
    expect(classifyGitDataUnavailable(sshErr(p("git-data store is not mounted at /mnt/git-data — refusing")), "ssh")).toBeNull();
    // the transport prefix, or exit 128, is not a provision refusal
    expect(classifyGitDataUnavailable(sshErr(notMounted.replace("provision", "transport")), "ssh")).toBeNull();
    expect(classifyGitDataUnavailable(sshErr(notMounted, 128), "ssh")).toBeNull();
  });
  it("host_unreachable on exit 255", () => {
    expect(classifyGitDataUnavailable(sshErr(`ssh: connect to host ${HOST} port 22: Connection timed out\n`, 255), "ssh")).toBe(
      "host_unreachable",
    );
    expect(classifyGitDataUnavailable(sshErr(`ssh: connect to host ${HOST} port 22: Connection timed out\n`, 1), "ssh")).toBeNull();
  });
});

describe("Guard 1 — reject census over the two REAL scripts", () => {
  /** Every uncommented `reject "…"` message in a script, with `$VARS` normalized to `*`. */
  function rejects(file: string): string[] {
    const src = readFileSync(file, "utf8");
    expect(src).toMatch(/^reject\(\) \{$/m); // the real script, with its real reject()
    const out: string[] = [];
    for (const line of src.split("\n")) {
      if (/^\s*#/.test(line)) continue;
      const m = /\breject "((?:[^"\\]|\\.)*)"/.exec(line);
      if (m) out.push(m[1].replace(/\$\{[^}]+\}|\$[A-Za-z_][A-Za-z0-9_]*/g, "*"));
    }
    return out;
  }
  const scripts = [
    { file: WRAPPER, mapped: GIT_DATA_TRANSPORT_REJECT_REASONS },
    { file: PROVISION, mapped: GIT_DATA_PROVISION_REJECT_REASONS },
  ];

  it("reads both files and the exported tables are non-trivial", () => {
    expect(rejects(WRAPPER).length).toBeGreaterThan(10);
    expect(rejects(PROVISION).length).toBeGreaterThan(10);
    expect(GIT_DATA_TRANSPORT_REJECT_REASONS.length + GIT_DATA_PROVISION_REJECT_REASONS.length).toBeGreaterThanOrEqual(5);
  });

  for (const { file, mapped } of scripts) {
    it(`every reject in ${file.split("/").pop()} is mapped or listed as unclassified`, () => {
      const unknown = rejects(file).filter(
        (msg) =>
          !mapped.some((m) => rejectTemplateMatches(m.template, msg)) &&
          !GIT_DATA_UNCLASSIFIED_REJECTS.some((u) => rejectTemplateMatches(u, msg)),
      );
      expect(unknown).toEqual([]);
    });

    it(`every mapped template still appears in ${file.split("/").pop()}`, () => {
      const msgs = rejects(file);
      for (const m of mapped) expect(msgs.some((msg) => rejectTemplateMatches(m.template, msg)), m.template).toBe(true);
    });
  }
});

describe("reportGitDataUnavailable / reportGitDataStoreTipRescued (V4, U6; Guard 2)", () => {
  it("one message-path event inside a forked scope with breadcrumbs cleared; tags reason, phase, user_id_hash; no raw id", () => {
    reportGitDataUnavailable({ reason: "store_offline", phase: "session_start", userId: USER });
    expect(sentry.captureException).not.toHaveBeenCalled();
    expect(sentry.captureMessage).toHaveBeenCalledTimes(1);
    const [, ctx] = sentry.captureMessage.mock.calls[0] as [string, { tags: Record<string, string> }];
    expect(ctx.tags).toEqual({
      feature: GIT_DATA_UNAVAILABLE_FEATURE,
      op: "git-data-unavailable",
      reason: "store_offline",
      phase: "session_start",
      user_id_hash: hashUserIdForSentryTag(USER),
    });
    expect(ctx.tags.user_id_hash).toMatch(/^[0-9a-f]{16}$/);
    expect(JSON.stringify(sentry.captureMessage.mock.calls)).not.toContain(USER);
    const i = sentry.events.indexOf("captureMessage");
    expect(sentry.events.slice(0, i)).toEqual(["scope:open", "scope:clearBreadcrumbs"]);
  });

  it("a rescue: op git-data-store-tip-rescued, the count in extra, no sha", () => {
    reportGitDataStoreTipRescued({ phase: "session_end", userId: USER, count: 2 });
    expect(sentry.captureMessage).toHaveBeenCalledTimes(1);
    const [, ctx] = sentry.captureMessage.mock.calls[0] as [string, { tags: Record<string, string>; extra: Record<string, unknown> }];
    expect(ctx.tags).toEqual({
      feature: GIT_DATA_UNAVAILABLE_FEATURE,
      op: "git-data-store-tip-rescued",
      phase: "session_end",
      user_id_hash: hashUserIdForSentryTag(USER),
    });
    expect(ctx.extra).toMatchObject({ count: 2 });
  });

  it("the message is static per op: one Sentry issue per op for a whole outage (reason and phase are tags only)", () => {
    reportGitDataUnavailable({ reason: "store_offline", phase: "session_start", userId: USER });
    reportGitDataUnavailable({ reason: "other", phase: "session_end", userId: USER });
    const [m1, m2] = sentry.captureMessage.mock.calls.map((c) => c[0] as string);
    expect(m1).toBe(m2);
    for (const word of ["store_offline", "other", "session_start", "session_end"]) expect(m1).not.toContain(word);
  });

  it("the tags are mirrored into extra, so the pino line (Better Stack) carries them too", () => {
    reportGitDataUnavailable({ reason: "store_frozen", phase: "session_end", userId: USER });
    reportGitDataStoreTipRescued({ phase: "session_end", userId: USER, count: 3 });
    const extras = sentry.captureMessage.mock.calls.map((c) => (c[1] as { extra: Record<string, unknown> }).extra);
    expect(extras[0]).toMatchObject({ reason: "store_frozen", phase: "session_end", user_id_hash: hashUserIdForSentryTag(USER) });
    expect(extras[1]).toMatchObject({ phase: "session_end", user_id_hash: hashUserIdForSentryTag(USER), count: 3 });
    expect(JSON.stringify(extras)).not.toContain(USER);
  });

  it("the two ops are exactly the paging ops (the rule's `op in` list)", () => {
    expect([...GIT_DATA_PAGING_OPS]).toEqual(["git-data-unavailable", "git-data-store-tip-rescued"]);
  });

  it("a copy that is not current (#15006): the same op, one Sentry issue per reason and cause; a store reason still has none of its own", () => {
    reportCopyNotCurrent({ reason: "copy_behind", cause: "local_change", userId: USER });
    reportCopyNotCurrent({ reason: "copy_behind", cause: "filter_config", userId: USER });
    reportCopyNotCurrent({ reason: "copy_diverged", userId: USER });
    reportCopyNotCurrent({ reason: "copy_update_failed", userId: USER });
    reportGitDataUnavailable({ reason: "store_offline", phase: "session_start", userId: USER });
    type Ctx = { tags: Record<string, string>; extra: Record<string, unknown>; fingerprint?: string[] };
    const calls = sentry.captureMessage.mock.calls as unknown as [string, Ctx][];
    expect(calls.map(([, c]) => c.fingerprint)).toEqual([
      ["git-data-unavailable", "copy_behind", "local_change"],
      ["git-data-unavailable", "copy_behind", "filter_config"],
      ["git-data-unavailable", "copy_diverged"],
      ["git-data-unavailable", "copy_update_failed"],
      undefined,
    ]);
    const tags = {
      reason: "copy_behind",
      cause: "local_change",
      phase: "session_start",
      user_id_hash: hashUserIdForSentryTag(USER),
    };
    expect(calls[0][1].tags).toEqual({ feature: GIT_DATA_UNAVAILABLE_FEATURE, op: "git-data-unavailable", ...tags });
    expect(calls[0][1].extra).toMatchObject(tags);
    expect(calls[2][1].tags).not.toHaveProperty("cause");
    expect(new Set(calls.slice(0, 4).map(([m]) => m)).size).toBe(1);
    expect(calls[4][0]).not.toBe(calls[0][0]);
    expect(JSON.stringify(calls)).not.toContain(USER);
    expect(sentry.events.filter((e) => e === "scope:clearBreadcrumbs")).toHaveLength(5);
  });

  it("a cause is required for copy_behind and refused for the others", () => {
    // @ts-expect-error -- no cause
    reportCopyNotCurrent({ reason: "copy_behind", userId: USER });
    // @ts-expect-error -- a cause that does not belong
    reportCopyNotCurrent({ reason: "copy_diverged", cause: "local_change", userId: USER });
    // @ts-expect-error -- a store reason goes through reportGitDataUnavailable
    reportCopyNotCurrent({ reason: "store_offline", userId: USER });
  });

  it("never throws, even when the scope cannot be opened", () => {
    sentry.withIsolationScope.mockImplementationOnce(() => {
      throw new Error("no hub");
    });
    expect(() => reportGitDataUnavailable({ reason: "other", phase: "session_end", userId: USER })).not.toThrow();
  });
});
