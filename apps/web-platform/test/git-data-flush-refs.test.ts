// The R1 grammar of ADR-358: one builder, one parser, and nothing outside the grammar passes either (#12870).
import { describe, expect, test } from "vitest";
import {
  FLUSH_SHARED_NAMESPACE,
  buildReceiptRef,
  buildSnapshotRef,
  flushNamespaceForUser,
  formatFlushTimestamp,
  isFlushGeneration,
  parseFlushListing,
  parseFlushRef,
} from "@/server/git-data-flush-refs";

const UID = "3f0c9a52-6d1b-4c0e-9d57-0a4b1c2d3e4f";
const SHA = "a".repeat(40);
const GEN = "prod-20261201T000000Z-1";
const TS = "20261227T101112Z";
const SRC = { host: "web-3", generation: GEN };
const DEST = { host: "web-2", generation: "prod-20261202T000000Z-77" };

const snapshot = `refs/soleur/worktrees/${UID}.flush/flush/${TS}/web-3.${GEN}/${SHA}`;

describe("git-data flush refs", () => {
  test("builds and parses a snapshot ref, solo and shared", () => {
    expect(buildSnapshotRef({ namespace: flushNamespaceForUser(UID), ts: TS, source: SRC, sha: SHA })).toBe(snapshot);
    expect(parseFlushRef(snapshot)).toEqual({ kind: "snapshot", namespace: `${UID}.flush`, ts: TS, source: SRC, sha: SHA });
    const shared = buildSnapshotRef({ namespace: FLUSH_SHARED_NAMESPACE, ts: TS, source: SRC, sha: SHA });
    expect(shared).toBe(`refs/soleur/worktrees/soleur-shared.flush/flush/${TS}/web-3.${GEN}/${SHA}`);
    expect(parseFlushRef(shared)?.namespace).toBe("soleur-shared.flush");
  });

  test.each([
    [{ kind: "restored", dest: DEST } as const, `restored.web-2.prod-20261202T000000Z-77-${SHA}`],
    [{ kind: "discarded" } as const, `discarded-${SHA}`],
    [{ kind: "expired" } as const, `expired-${SHA}`],
  ])("round-trips the receipt %o", (outcome, tail) => {
    const ref = buildReceiptRef({ namespace: `${UID}.flush`, ts: TS, source: SRC, sha: SHA, outcome });
    expect(ref).toBe(`refs/soleur/worktrees/${UID}.flush/ended/${TS}/web-3.${GEN}/${tail}`);
    expect(parseFlushRef(ref)).toEqual({ kind: "receipt", namespace: `${UID}.flush`, ts: TS, source: SRC, sha: SHA, outcome });
  });

  test("a copy is never restored into itself", () => {
    const self = { namespace: `${UID}.flush`, ts: TS, source: SRC, sha: SHA, outcome: { kind: "restored", dest: SRC } } as const;
    expect(() => buildReceiptRef(self)).toThrow();
    expect(parseFlushRef(`refs/soleur/worktrees/${UID}.flush/ended/${TS}/web-3.${GEN}/restored.web-3.${GEN}-${SHA}`)).toBeNull();
  });

  test.each(["prod-20261201T000000Z-1", "canary-20261201T000000Z-4242", "first-boot", "workspaces"])(
    "accepts generation %s",
    (g) => expect(isFlushGeneration(g)).toBe(true),
  );

  test.each(["", "prod", "prod-20261201-1", "PROD-20261201T000000Z-1", "prod-20261201T000000Z-", "..", "a.b", "prod-20261201T000000Z-1\n"])(
    "refuses generation %j",
    (g) => {
      expect(isFlushGeneration(g)).toBe(false);
      expect(() => buildSnapshotRef({ namespace: `${UID}.flush`, ts: TS, source: { host: "web-3", generation: g }, sha: SHA })).toThrow();
    },
  );

  test.each([
    ["a branch", `refs/soleur/worktrees/${UID}/heads/main`],
    ["a plain namespace", snapshot.replace(".flush/flush", "/flush")],
    ["a non-uuid namespace", snapshot.replace(UID, "someone")],
    ["an upper-case id", snapshot.replace(UID, UID.toUpperCase())],
    ["a short sha", snapshot.slice(0, -1)],
    ["an upper-case sha", snapshot.replace(SHA, "A".repeat(40))],
    ["a trailing part", `${snapshot}/x`],
    ["a trailing newline", `${snapshot}\n`],
    ["an impossible time", snapshot.replace(TS, "20261327T101112Z")],
    ["an upper-case host", snapshot.replace("web-3.", "Web-3.")],
    ["no generation", snapshot.replace(`web-3.${GEN}`, "web-3")],
    ["an unknown receipt", `refs/soleur/worktrees/${UID}.flush/ended/${TS}/web-3.${GEN}/lost-${SHA}`],
    ["a checkpoint", "refs/checkpoints/abc"],
  ])("refuses %s", (_label, ref) => expect(parseFlushRef(ref)).toBeNull());

  test("a listing parses, and a line of another shape is refused", () => {
    expect(parseFlushListing("")).toEqual([]);
    expect(parseFlushListing(`${SHA}\trefs/soleur/worktrees/u/heads/a b\n`)).toEqual([{ sha: SHA, name: "refs/soleur/worktrees/u/heads/a b" }]);
    expect(() => parseFlushListing("warning: something\n")).toThrow();
  });

  test("the timestamp is UTC to the second", () => {
    expect(formatFlushTimestamp(new Date("2026-12-27T10:11:12.999Z"))).toBe(TS);
    expect(() => formatFlushTimestamp(new Date(Number.NaN))).toThrow();
  });

  test("a user id that is not a lower-case uuid gets no namespace", () => {
    expect(() => flushNamespaceForUser("soleur-shared")).toThrow();
    expect(() => flushNamespaceForUser(`${UID}/x`)).toThrow();
  });
});
