/**
 * #11637 PR-3a task 4.3 (AC-A24, AC-L1, CTO F15): every hashed vend field changes what the Owner reads. For each field of the
 * canonical vend action, one mutation that the builder accepts is rendered through the real server view AND the real card,
 * and the card's visible text must differ from the base card's. A field the card did not show would let two different
 * actions look identical while the Owner approves one hash. Synthesized data only.
 *
 * `host` of a git push has exactly one accepted value (`github.com`), so it has no mutation; it is still shown (asserted).
 */
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import { cleanup, render } from "@testing-library/react";
import { ApprovalRequestCard } from "@/components/chat/approval-request-card";
import { canonicalizeVendAction, type VendCanonicalAction } from "@/server/approval/canonical";
import { renderApprovalView } from "@/server/approval/render";

const Z = "0".repeat(40);
const A = "4be07d1c9f2a8e6b3d5c7a9e1f0b2d4c6a8e0f13";
const B = "7d2e9f0a1b3c5d7e9f1a2b4c6d8e0f1a3b5c7d9e";
const C = "c3e5a7b9d1f2e4a6c8b0d2f4e6a8c0b2d4f6e8a0";

const pushFields = () => ({
  repository: "example-org/site",
  updates: [
    { ref: "refs/heads/main", old: A, new: B, fast_forward: "yes" },
    { ref: "refs/heads/feat", old: Z, new: C },
  ] as Array<Record<string, string>>,
  capabilities: ["atomic", "report-status"],
  push_options: ["ci.skip", "label=pricing"],
});
const restFields = () => ({
  method: "POST",
  repository: "example-org/site",
  path: "/repos/example-org/site/issues",
  query: "per_page=1",
  body_sha256: "9c".repeat(32),
});

/** The card's visible text for one action (Owner, pending). */
function cardText(action: VendCanonicalAction): string {
  const { container, unmount } = render(
    <ApprovalRequestCard
      approvalId="00000000-0000-4000-8000-000000000006"
      view={renderApprovalView(action)}
      status="pending"
      expiresAt="2026-10-28T10:54:00Z"
      requestCount={1}
      viewerRole="owner"
      agentWaiting={false}
      actionSha256={"ab".repeat(32)}
      onDecide={vi.fn(() => true)}
      now={() => Date.parse("2026-10-28T10:00:00Z")}
    />,
  );
  const t = container.textContent ?? "";
  unmount();
  return t;
}

afterEach(() => cleanup());

const update = (i: number, over: Record<string, string | undefined>) => {
  const f = pushFields();
  const u = { ...f.updates[i], ...over };
  for (const k of Object.keys(u)) if (u[k] === undefined) delete u[k];
  f.updates[i] = u as Record<string, string>;
  return f;
};

const PUSH_MUTATIONS: Array<[string, () => Record<string, unknown>]> = [
  ["repository", () => ({ ...pushFields(), repository: "example-org/other" })],
  ["updates[0].ref", () => update(0, { ref: "refs/heads/release" })],
  ["updates[0].old", () => update(0, { old: C })],
  ["updates[0].new", () => update(0, { new: C })],
  ["updates[0].fast_forward yes -> no", () => update(0, { fast_forward: "no" })],
  ["updates[0].fast_forward yes -> unknown", () => update(0, { fast_forward: "unknown" })],
  ["updates[0] becomes a delete", () => update(0, { new: Z, fast_forward: undefined })],
  ["updates[1].ref", () => update(1, { ref: "refs/heads/feat-2" })],
  ["updates[1].new", () => update(1, { new: B })],
  ["an update added", () => ({ ...pushFields(), updates: [...pushFields().updates, { ref: "refs/tags/v1", old: Z, new: B }] })],
  ["an update removed", () => ({ ...pushFields(), updates: [pushFields().updates[0]] })],
  ["updates reordered", () => ({ ...pushFields(), updates: [...pushFields().updates].reverse() })],
  ["capabilities: one removed", () => ({ ...pushFields(), capabilities: ["atomic"] })],
  ["capabilities: one added", () => ({ ...pushFields(), capabilities: ["atomic", "report-status", "side-band-64k"] })],
  ["push_options: one changed", () => ({ ...pushFields(), push_options: ["ci.skip", "label=copy"] })],
  ["push_options: reordered", () => ({ ...pushFields(), push_options: ["label=pricing", "ci.skip"] })],
  ["push_options: emptied", () => ({ ...pushFields(), push_options: [] })],
];

const REST_MUTATIONS: Array<[string, () => [string, Record<string, unknown>]]> = [
  ["method", () => ["api.github.com", { ...restFields(), method: "PUT" }]],
  ["host", () => ["uploads.github.com", restFields()]],
  ["repository (and its path)", () => ["api.github.com", { ...restFields(), repository: "example-org/other", path: "/repos/example-org/other/issues" }]],
  ["path", () => ["api.github.com", { ...restFields(), path: "/repos/example-org/site/pulls" }]],
  ["query", () => ["api.github.com", { ...restFields(), query: "per_page=2" }]],
  ["query emptied", () => ["api.github.com", { ...restFields(), query: "" }]],
  ["body_sha256", () => ["api.github.com", { ...restFields(), body_sha256: "4a".repeat(32) }]],
];

describe("git-push: each hashed field changes the card (AC-A24)", () => {
  let base = "";
  beforeAll(() => {
    base = cardText(canonicalizeVendAction("git-push", "github.com", pushFields()));
  });

  it("the base card shows every bound value, the single-value host included", () => {
    for (const v of ["example-org/site", "github.com", "refs/heads/main", "refs/heads/feat", A, B, C, "atomic", "report-status", "ci.skip", "label=pricing"]) {
      expect(base, v).toContain(v);
    }
  });

  it.each(PUSH_MUTATIONS)("%s", (_name, build) => {
    expect(cardText(canonicalizeVendAction("git-push", "github.com", build()))).not.toBe(base);
  });

  it("determinism control: the same action renders the same text", () => {
    expect(cardText(canonicalizeVendAction("git-push", "github.com", pushFields()))).toBe(base);
  });
});

describe("rest: each hashed field changes the card (AC-A24)", () => {
  let base = "";
  beforeAll(() => {
    base = cardText(canonicalizeVendAction("rest", "api.github.com", restFields()));
  });

  it("the base card shows every bound value", () => {
    for (const v of ["POST", "api.github.com", "example-org/site", "/repos/example-org/site/issues", "per_page=1", "9c".repeat(32)]) expect(base, v).toContain(v);
  });

  it.each(REST_MUTATIONS)("%s", (_name, build) => {
    const [host, fields] = build();
    expect(cardText(canonicalizeVendAction("rest", host, fields))).not.toBe(base);
  });

  it("determinism control: the same action renders the same text", () => {
    expect(cardText(canonicalizeVendAction("rest", "api.github.com", restFields()))).toBe(base);
  });
});

describe("the mutation list covers every hashed field (a new field fails here until it has a row)", () => {
  it("git-push fields", () => {
    const a = canonicalizeVendAction("git-push", "github.com", pushFields());
    expect(Object.keys(a.fields).sort()).toEqual(["capabilities", "host", "kind", "push_options", "repository", "updates"]);
    expect(Object.keys((a.fields.updates as Array<Record<string, unknown>>)[0]).sort()).toEqual(["fast_forward", "new", "old", "ref"]);
  });
  it("rest fields", () => {
    const a = canonicalizeVendAction("rest", "api.github.com", restFields());
    expect(Object.keys(a.fields).sort()).toEqual(["body_sha256", "host", "kind", "method", "path", "query", "repository"]);
  });
});
