/**
 * #11637 PR-3a task 4.3 (AC-A24, AC-L1, CTO F15): every hashed vend field changes what the Owner reads. For each field of the
 * canonical vend action, one mutation that the builder accepts is rendered through the real server view AND the real card,
 * and the card's visible text must differ from the base card's. A field the card did not show would let two different
 * actions look identical while the Owner approves one hash. Synthesized data only.
 *
 * `host` of a git push has exactly one accepted value (`github.com`), so it has no mutation; it is still shown (asserted). So do
 * `method`, `host` and `query` of a REST request (CTO F52: `POST`, `api.github.com` and the empty query).
 */
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import { cleanup, render } from "@testing-library/react";
import { ApprovalRequestCard } from "@/components/chat/approval-request-card";
import { canonicalizeVendAction, type VendCanonicalAction } from "@/server/approval/canonical";
import { renderApprovalView } from "@/server/approval/render";
import { parseVendRestBody, vendRestMemberNames } from "@/server/approval/vend-rest-body";
import { VEND_CARD_COPY } from "@/lib/approval-copy";
import { restVend } from "../helpers/vend-rest-fixture";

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
const REPO = "example-org/site";
/** Every member a pull request body may carry (#13872). */
const MAXIMAL_PR = '{"title":"Fix the form","head":"feat/form","base":"main","body":"Adds a check.","draft":true,"maintainer_can_modify":true}';
const restFields = (bodyText: string = MAXIMAL_PR) => restVend({ endpoint: "pull-request", repository: REPO, bodyText }).fields;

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
  ["repository (and its path)", () => ["api.github.com", restVend({ endpoint: "pull-request", repository: "example-org/other", bodyText: MAXIMAL_PR }).fields]],
  ["path: the other endpoint", () => ["api.github.com", restVend({ repository: REPO }).fields]],
  ["body and body_sha256", () => ["api.github.com", restFields(MAXIMAL_PR.replace("a check", "one check"))]],
];

/** The text of the card's body block alone: the fingerprint row above it changes with any member and would hide a lost one. */
function bodyRegionText(fields: Record<string, unknown>): string {
  const { container, unmount } = render(
    <ApprovalRequestCard
      approvalId="00000000-0000-4000-8000-000000000006"
      view={renderApprovalView(canonicalizeVendAction("rest", "api.github.com", fields))}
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
  const t = container.querySelector('[data-testid="vend-body"]')?.textContent ?? "";
  unmount();
  return t;
}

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

  it("the base card shows every bound value, the single-value method and host included", () => {
    for (const v of ["POST", "api.github.com", "example-org/site", "/repos/example-org/site/pulls", restFields().body_sha256]) expect(base, v).toContain(v);
  });

  it.each(REST_MUTATIONS)("%s", (_name, build) => {
    const [host, fields] = build();
    expect(cardText(canonicalizeVendAction("rest", host, fields))).not.toBe(base);
  });

  it("determinism control: the same action renders the same text", () => {
    expect(cardText(canonicalizeVendAction("rest", "api.github.com", restFields()))).toBe(base);
  });
});

describe("rest: each member of the body changes the body block, under its own label (#13872)", () => {
  const L = VEND_CARD_COPY.label;
  const C = VEND_CARD_COPY.bodyBlock;
  /** member -> [its label, a new literal value, how the card shows that value]. */
  const PR_MEMBERS: Record<string, [string, string, string]> = {
    title: [L.prTitle, '"Zq title"', "Zq title"],
    head: [L.prHead, '"zq-head"', "zq-head"],
    base: [L.prBase, '"zq-base"', "zq-base"],
    body: [L.prDescription, '"Zq description"', "Zq description"],
    draft: [L.prDraft, "false", C.no],
    maintainer_can_modify: [L.prMaintainerEdits, "false", C.no],
  };

  it("the members are the ones the maximal body parses to: six, none without a row here", () => {
    const parsed = parseVendRestBody("/repos/{repo}/pulls", MAXIMAL_PR);
    expect(parsed).not.toBeNull();
    expect(Object.keys(parsed as object).filter((k) => k !== "endpoint")).toHaveLength(6);
    expect(Object.keys(JSON.parse(MAXIMAL_PR)).sort()).toEqual(Object.keys(PR_MEMBERS).sort());
    // The parser's own lists: a member it learns to accept fails here until the card shows it.
    expect(vendRestMemberNames("/repos/{repo}/pulls").sort()).toEqual(Object.keys(PR_MEMBERS).sort());
    expect(vendRestMemberNames("/repos/{repo}/issues/{n}/comments")).toEqual(["body"]);
  });

  it.each(Object.entries(PR_MEMBERS))("%s", (member, [label, literal, shown]) => {
    const base = bodyRegionText(restFields());
    const changed = MAXIMAL_PR.replace(new RegExp(`("${member}":)(?:"[^"]*"|true)`), (_m, k: string) => `${k}${literal}`);
    expect(changed).not.toBe(MAXIMAL_PR);
    const t = bodyRegionText(restFields(changed));
    expect(t).not.toBe(base);
    expect(t).toContain(`${label}${shown}`);
  });

  it.each(["body", "draft", "maintainer_can_modify"])("%s left out differs from sent", (member) => {
    const without = MAXIMAL_PR.replace(new RegExp(`,"${member}":(?:"[^"]*"|true)`), "");
    expect(without).not.toBe(MAXIMAL_PR);
    expect(bodyRegionText(restFields(without))).not.toBe(bodyRegionText(restFields()));
  });

  it("a comment's text", () => {
    const at = (bodyText: string) => bodyRegionText(restVend({ repository: REPO, bodyText }).fields);
    expect(at('{"body":"one"}')).toContain(`${L.comment}one`);
    expect(at('{"body":"one"}')).not.toBe(at('{"body":"two"}'));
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
    expect(Object.keys(a.fields).sort()).toEqual(["body", "body_sha256", "host", "kind", "method", "path", "query", "repository"]);
  });
});
