// Condition C10 of #14616: an ended session is an answer the service gives by design, so no browser code
// reports it. The middleware answers in two ways: a 401, or a redirect to the sign-in page that `fetch`
// follows to a 200. A server fault at the same place is still reported.
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import type { ReactElement } from "react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { AuthApiError, AuthRetryableFetchError } from "@supabase/supabase-js";
import { SwrTestProvider } from "./helpers/swr-wrapper";

const h = vi.hoisted(() => ({ report: vi.fn(), session: { value: null as unknown } }));
vi.mock("@sentry/nextjs", () => ({ captureException: h.report, captureMessage: h.report, addBreadcrumb: vi.fn() }));
vi.mock("next/navigation", () => ({
  useRouter: () => ({ refresh: vi.fn(), push: vi.fn(), replace: vi.fn() }),
  usePathname: () => "/dashboard",
}));
vi.mock("@/hooks/use-post-fcp", () => ({ usePostFcp: () => true }));
vi.mock("@/lib/supabase/client", () => {
  const channel = { on: () => channel, subscribe: () => channel, unsubscribe: () => undefined };
  const query = { select: () => query, eq: () => query, is: () => query, in: () => query, maybeSingle: async () => ({ data: null }) };
  return {
    createClient: () => ({
      auth: { getSession: async () => h.session.value },
      channel: () => channel,
      removeChannel: () => undefined,
      from: () => query,
    }),
  };
});

import { AttachmentDisplay } from "@/components/chat/attachment-display";
import { TaskCompletedCard } from "@/components/chat/task-completed-card";
import { fetchConversationAttentionCount } from "@/components/dashboard/conversations-nav-badge";
import { InboxNavBadge } from "@/components/dashboard/inbox-nav-badge";
import { LeaderLoopStatus } from "@/components/dashboard/leader-loop-status";
import { useNavAttentionCount } from "@/components/dashboard/nav-count-badge";
import { NoApiKeyBanner } from "@/components/dashboard/no-api-key-banner";
import { PendingInviteBannerRecovery } from "@/components/dashboard/pending-invite-banner-recovery";
import { ReleasesNavBadge } from "@/components/dashboard/releases-nav-badge";
import { DelegationAcceptanceModal } from "@/components/settings/delegation-acceptance-modal";
import { useActiveRepo } from "@/hooks/use-active-repo";
import { jsonFetcher } from "@/lib/swr-config";
import { uploadPendingFiles } from "@/lib/upload-attachments";
import { fetchWorkstreamIssuesFeed } from "@/lib/workstream-feed";

const ANSWERS = {
  "a 401": () => new Response(JSON.stringify({ error: "Unauthorized" }), { status: 401 }),
  "a redirect to the sign-in page": () => {
    const page = new Response("<!doctype html>", { status: 200, headers: { "content-type": "text/html" } });
    Object.defineProperties(page, { redirected: { value: true }, url: { value: "https://app.example.test/login" } });
    return page;
  },
  "a 500": () => new Response("{}", { status: 500 }),
};
type Answer = keyof typeof ANSWERS;

let answered = 0;
function serve(answer: Answer) {
  answered = 0;
  vi.stubGlobal("fetch", vi.fn(async () => {
    answered += 1;
    return ANSWERS[answer]();
  }));
}
/** The answer arrived, and everything that follows from it has run. */
const settled = async () => {
  await waitFor(() => expect(answered).toBeGreaterThan(0));
  await new Promise((resolve) => setTimeout(resolve, 20));
};

const mount = (ui: ReactElement) => async () => {
  render(ui, { wrapper: SwrTestProvider });
};
const press = (ui: ReactElement, ...names: RegExp[]) => async () => {
  render(ui);
  for (const box of screen.queryAllByRole("checkbox")) await userEvent.click(box);
  for (const name of names) await userEvent.click(screen.getByRole("button", { name }));
};
const ActiveRepo = () => (useActiveRepo(), null);
const Workstream = () => (useNavAttentionCount("workstream", () => fetchWorkstreamIssuesFeed("/api/workstream/issues"), () => 1, "workstream"), null);
const SharedFetcher = () => (useNavAttentionCount(["/api/x"], jsonFetcher, () => 1, "shared"), null);
const delegation = (alreadyAccepted: boolean) => (
  <DelegationAcceptanceModal
    delegationId="d" grantorDisplayName="alice" dailyCapCents={1} hourlyCapCents={1} sideLetterVersion="1"
    alreadyAccepted={alreadyAccepted} onAccepted={vi.fn()} onDeclined={vi.fn()} onWithdrawn={vi.fn()}
  />
);

// At the three delegation places and the read mark, the redirect is not told from a success, so that row
// cannot fail there. That fault is older and step 6.4 of the plan gives it an issue; the 401 row is the proof.
// Not in the list: the upgrade checkout. No plan offers that button today, so the page cannot reach it.
const SITES: Array<[string, () => Promise<unknown>]> = [
  ["the key banner", mount(<NoApiKeyBanner />)],
  ["the invitation banner's own request", mount(<PendingInviteBannerRecovery />)],
  ["the inbox badge", mount(<InboxNavBadge collapsed={false} />)],
  ["the releases badge", mount(<ReleasesNavBadge collapsed={false} />)],
  ["the workstream badge", mount(<Workstream />)],
  ["a badge on the shared fetcher", mount(<SharedFetcher />)],
  ["the active repository", mount(<ActiveRepo />)],
  ["the cost of a run", mount(<LeaderLoopStatus messageId="m" />)],
  ["the read mark of a finished task", mount(<TaskCompletedCard title="t" inboxItemId="i" />)],
  ["the address of an attachment", mount(
    <AttachmentDisplay attachments={[{ storagePath: "u/c/a.md", filename: "a.md", contentType: "text/markdown", sizeBytes: 1 }]} />,
  )],
  ["accepting a delegation", press(delegation(false), /i accept/i)],
  ["declining a delegation", press(delegation(false), /decline/i)],
  ["withdrawing a consent", press(delegation(true), /withdraw/i)],
  ["the start of a file upload", () => uploadPendingFiles([new File(["a"], "a.png", { type: "image/png" })], "c")],
];

beforeEach(() => {
  h.report.mockReset();
  h.session.value = { data: { session: null }, error: null };
  vi.spyOn(console, "warn").mockImplementation(() => {});
});
afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe.each(SITES)("%s", (_name, act) => {
  it.each(["a 401", "a redirect to the sign-in page"] as const)("does not report %s", async (answer) => {
    serve(answer);
    await act();
    await settled();
    expect(h.report).not.toHaveBeenCalled();
  });

  it("still reports a 500", async () => {
    serve("a 500");
    await act();
    await waitFor(() => expect(h.report).toHaveBeenCalled());
  });
});

describe("the conversation badge, which asks the auth client instead", () => {
  const Badge = () => (
    useNavAttentionCount(["k", "r", "w"], () => fetchConversationAttentionCount(["k", "r", "w"]), (n) => n, "conversations"), null
  );

  it("does not report a missing session", async () => {
    await mount(<Badge />)();
    await new Promise((resolve) => setTimeout(resolve, 20));
    expect(h.report).not.toHaveBeenCalled();
  });

  it("does not report a renewal that was refused", async () => {
    h.session.value = { data: { session: null }, error: new AuthApiError("synthetic", 400, "refresh_token_not_found") };
    await mount(<Badge />)();
    await new Promise((resolve) => setTimeout(resolve, 20));
    expect(h.report).not.toHaveBeenCalled();
  });

  it.each([
    ["a network fault", new AuthRetryableFetchError("synthetic", 503)],
    ["a server fault", new AuthApiError("synthetic", 500, undefined)],
  ])("reports a session that could not be renewed because of %s", async (_name, error) => {
    h.session.value = { data: { session: null }, error };
    await mount(<Badge />)();
    await waitFor(() => expect(h.report).toHaveBeenCalled());
  });
});
