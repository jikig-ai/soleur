// pyramid-justified: asserts real browser bounding-box non-overlap against
// ChatInput, flex viewport height math on h-full ChatSurface, and 375px/390px
// mobile scrollWidth <= clientWidth — CSS layout properties happy-dom
// structurally cannot compute.
import { test, expect } from "@playwright/test";
import type { Page, Response } from "@playwright/test";
import {
  injectFakeSupabaseSession,
  mockSupabaseAuth,
} from "./helpers/supabase-mocks";

const INSTALL_DISMISSED_KEY = "soleur:pwa-install-dismissed";
const THEME_KEY = "soleur:theme";

const MOCK_MEMBERSHIP = {
  organizationId: "org-e2e-1",
  organizationName: "Soleur Workspace",
  workspaceId: "ws-e2e-1",
  isCurrent: true,
  role: "owner" as const,
  memberCount: 1,
};

const MOCK_ACTIVE_REPO = {
  workspaceId: "ws-e2e-1",
  repoUrl: "https://github.com/acme/repo",
  repoName: "acme/repo",
  repoStatus: "connected",
  fellBackToSolo: false,
};

interface Box {
  x: number;
  y: number;
  width: number;
  height: number;
}

function boxesOverlap(a: Box, b: Box): boolean {
  return (
    a.x < b.x + b.width &&
    a.x + a.width > b.x &&
    a.y < b.y + b.height &&
    a.y + a.height > b.y
  );
}

async function setupDashboardMocks(page: Page): Promise<void> {
  await injectFakeSupabaseSession(page);
  await mockSupabaseAuth(page);

  await page.route("**/rest/v1/users*", async (route) => {
    const select = new URL(route.request().url()).searchParams.get("select") ?? "";
    if (select.includes("repo_url")) {
      await route.fulfill({
        status: 200,
        contentType: "application/json",
        body: JSON.stringify({ repo_url: "https://github.com/acme/repo" }),
      });
      return;
    }
    if (select.includes("subscription_status")) {
      await route.fulfill({
        status: 200,
        contentType: "application/json",
        body: JSON.stringify({ subscription_status: null }),
      });
      return;
    }
    await route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({}),
    });
  });

  await page.route("**/rest/v1/rpc/list_conversations_enriched*", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify([]),
    }),
  );
  await page.route("**/rest/v1/conversations*", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify([]),
    }),
  );
  await page.route("**/rest/v1/messages*", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify([]),
    }),
  );
  await page.route("**/api/admin/check", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({ isAdmin: false }),
    }),
  );
  await page.route("**/api/inbox/**", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({ items: [] }),
    }),
  );
  await page.route("**/api/workspace/active-repo", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify(MOCK_ACTIVE_REPO),
    }),
  );
  await page.route("**/api/workspace/list-memberships", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({ memberships: [MOCK_MEMBERSHIP] }),
    }),
  );
  await page.route("**/api/workspace/pending-invites", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({ invites: [] }),
    }),
  );
  await page.route("**/api/byok/**", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({ hasKey: true, status: "ok" }),
    }),
  );
  await page.route("**/api/dashboard/foundation-status*", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({
        paths: { "overview/vision.md": { exists: true, size: 1000 } },
      }),
    }),
  );
  await page.route("**/api/kb/**", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({ tree: [], entries: [] }),
    }),
  );
  await page.route("**/api/workstream/issues*", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({ issues: [] }),
    }),
  );
  await page.route("**/api/releases*", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({ releases: [] }),
    }),
  );
  await page.route("**/api/team-names*", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({ names: {} }),
    }),
  );
}

async function gotoOrSkip(page: Page, path: string): Promise<void> {
  let res: Response | null = null;
  let lastErr: unknown;
  for (let attempt = 0; attempt < 4; attempt++) {
    try {
      res = await page.goto(path, { waitUntil: "domcontentloaded", timeout: 30_000 });
      lastErr = undefined;
      break;
    } catch (err) {
      lastErr = err;
      if (
        !/ERR_ABORTED|ECONNREFUSED|ERR_CONNECTION|ERR_NETWORK_CHANGED|ERR_EMPTY_RESPONSE|ERR_NETWORK_IO_SUSPENDED/.test(
          String(err),
        )
      ) {
        throw err;
      }
      await new Promise((resolve) => setTimeout(resolve, 1500));
    }
  }
  if (lastErr) throw lastErr;
  const html = await page.content();
  const is5xx =
    (res !== null && res.status() >= 500) ||
    html.includes('statusCode":500') ||
    html.includes("ERR_INVALID_URL_SCHEME");
  if (is5xx) {
    if (process.env.CI) {
      throw new Error(
        `Dashboard route ${path} returned 5xx in CI — the layout gate must fail, not skip.`,
      );
    }
    test.skip(true, "Dev server 5xx (CSS compile) — local worktree only; fails in CI");
  }
}

async function dispatchBeforeInstallPrompt(page: Page): Promise<boolean> {
  return page.evaluate(() => {
    const event = new Event("beforeinstallprompt", { cancelable: true }) as Event & {
      prompt: () => Promise<void>;
      userChoice: Promise<{ outcome: "accepted" | "dismissed" }>;
    };
    event.prompt = () => Promise.resolve();
    event.userChoice = Promise.resolve({ outcome: "dismissed" });
    window.dispatchEvent(event);
    return event.defaultPrevented;
  });
}

test.describe("PWA Install App placement and dismissal — desktop", () => {
  test.use({ viewport: { width: 1280, height: 800 } });

  test("desktop chat: Install bar sits in-flow above #main-content with 0px overlap and persists X dismissal", async ({
    page,
  }) => {
    await setupDashboardMocks(page);
    await gotoOrSkip(page, "/dashboard/chat/new");

    const pwaControls = page.getByTestId("pwa-controls");
    await expect(pwaControls).toBeAttached({ timeout: 15_000 });

    const composer = page.locator("#main-content textarea").first();
    await expect(composer).toBeVisible({ timeout: 15_000 });

    // Idle height must be 0px before any prompt arrives.
    const idleBox = await pwaControls.boundingBox();
    expect(idleBox?.height ?? 0).toBe(0);

    const prevented = await dispatchBeforeInstallPrompt(page);
    expect(prevented).toBe(true);

    const installBtn = page.getByRole("button", { name: /install app/i });
    const dismissBtn = page.getByRole("button", { name: "Dismiss install prompt" });
    await expect(installBtn).toBeVisible();
    await expect(dismissBtn).toBeVisible();

    const pwaBox = await pwaControls.boundingBox();
    const mainBox = await page.locator("#main-content").boundingBox();
    const asideBox = await page.locator("aside").first().boundingBox();
    const composerBox = await composer.boundingBox();

    expect(pwaBox).not.toBeNull();
    expect(mainBox).not.toBeNull();
    expect(asideBox).not.toBeNull();
    expect(composerBox).not.toBeNull();

    // Top-slot geometric invariants: above #main-content and right of desktop <aside>.
    expect(pwaBox!.height).toBeGreaterThan(0);
    expect(pwaBox!.y + pwaBox!.height).toBeLessThanOrEqual(mainBox!.y + 1);
    expect(pwaBox!.x).toBeGreaterThanOrEqual(asideBox!.x + asideBox!.width - 1);

    // Zero overlap with chat composer and composer remains fully within the 800px viewport.
    expect(boxesOverlap(pwaBox!, composerBox!)).toBe(false);
    expect(composerBox!.y + composerBox!.height).toBeLessThanOrEqual(800);

    // Zero overlap with Chat header if present.
    const chatHeader = page.locator("#main-content header").first();
    if ((await chatHeader.count()) > 0 && (await chatHeader.isVisible())) {
      const headerBox = await chatHeader.boundingBox();
      if (headerBox) expect(boxesOverlap(pwaBox!, headerBox)).toBe(false);
    }

    // Zero overlap with SupportLauncher FAB if flag-enabled in this environment.
    const supportBtn = page.getByRole("button", { name: "Open support" });
    if ((await supportBtn.count()) > 0 && (await supportBtn.isVisible())) {
      const supportBox = await supportBtn.boundingBox();
      if (supportBox) expect(boxesOverlap(pwaBox!, supportBox)).toBe(false);
    }

    // Dismiss via X button: height collapses to 0px and localStorage persists.
    await dismissBtn.click();
    await expect(installBtn).toHaveCount(0);
    const dismissedBox = await pwaControls.boundingBox();
    expect(dismissedBox?.height ?? 0).toBe(0);

    const stored = await page.evaluate((k) => localStorage.getItem(k), INSTALL_DISMISSED_KEY);
    expect(stored).toBe("1");

    // Reload: prompt stays hidden even if beforeinstallprompt fires again, while
    // preventDefault() still runs to suppress Chromium's native bottom mini-infobar.
    await page.reload({ waitUntil: "domcontentloaded" });
    await expect(pwaControls).toBeAttached({ timeout: 15_000 });
    const preventedAfterReload = await dispatchBeforeInstallPrompt(page);
    expect(preventedAfterReload).toBe(true);
    await expect(installBtn).toHaveCount(0);
    const postReloadBox = await pwaControls.boundingBox();
    expect(postReloadBox?.height ?? 0).toBe(0);
  });

  for (const theme of ["dark", "light"] as const) {
    test(`desktop dashboard (${theme}): Install strip sits above #main-content and collapses cleanly`, async ({
      page,
    }) => {
      await page.addInitScript(
        ([k, v]) => {
          localStorage.setItem(k, v);
        },
        [THEME_KEY, theme] as const,
      );
      await setupDashboardMocks(page);
      await gotoOrSkip(page, "/dashboard");

      const pwaControls = page.getByTestId("pwa-controls");
      await expect(pwaControls).toBeAttached({ timeout: 15_000 });

      const prevented = await dispatchBeforeInstallPrompt(page);
      expect(prevented).toBe(true);

      const installBtn = page.getByRole("button", { name: /install app/i });
      const dismissBtn = page.getByRole("button", { name: "Dismiss install prompt" });
      await expect(installBtn).toBeVisible();
      await expect(dismissBtn).toBeVisible();

      const pwaBox = await pwaControls.boundingBox();
      const mainBox = await page.locator("#main-content").boundingBox();
      const asideBox = await page.locator("aside").first().boundingBox();
      expect(pwaBox).not.toBeNull();
      expect(mainBox).not.toBeNull();
      expect(asideBox).not.toBeNull();

      expect(pwaBox!.y + pwaBox!.height).toBeLessThanOrEqual(mainBox!.y + 1);
      expect(pwaBox!.x).toBeGreaterThanOrEqual(asideBox!.x + asideBox!.width - 1);

      await dismissBtn.click();
      await expect(installBtn).toHaveCount(0);
      const collapsedBox = await pwaControls.boundingBox();
      expect(collapsedBox?.height ?? 0).toBe(0);
    });
  }
});

for (const vp of [
  { width: 375, height: 812 },
  { width: 390, height: 844 },
]) {
  test.describe(`PWA Install App placement — mobile ${vp.width}x${vp.height}`, () => {
    test.use({ viewport: vp });

    test("mobile chat: zero horizontal overflow, >=44px touch targets, 0px overlap, and drawer inert", async ({
      page,
    }) => {
      await setupDashboardMocks(page);
      await gotoOrSkip(page, "/dashboard/chat/new");

      const pwaControls = page.getByTestId("pwa-controls");
      await expect(pwaControls).toBeAttached({ timeout: 15_000 });

      const composer = page.locator("#main-content textarea").first();
      await expect(composer).toBeVisible({ timeout: 15_000 });

      const prevented = await dispatchBeforeInstallPrompt(page);
      expect(prevented).toBe(true);

      const installBtn = page.getByRole("button", { name: /install app/i });
      const dismissBtn = page.getByRole("button", { name: "Dismiss install prompt" });
      await expect(installBtn).toBeVisible();
      await expect(dismissBtn).toBeVisible();

      // Zero horizontal overflow at mobile width.
      const scrollWidth = await page.evaluate(() => document.documentElement.scrollWidth);
      expect(scrollWidth).toBeLessThanOrEqual(vp.width);

      // >= 44px touch targets.
      const installBox = await installBtn.boundingBox();
      const dismissBox = await dismissBtn.boundingBox();
      expect(installBox).not.toBeNull();
      expect(dismissBox).not.toBeNull();
      expect(installBox!.height).toBeGreaterThanOrEqual(44);
      expect(dismissBox!.height).toBeGreaterThanOrEqual(44);
      expect(dismissBox!.width).toBeGreaterThanOrEqual(44);

      // Non-overlap with composer, mobile top bar, and SupportLauncher (if rendered).
      const pwaBox = await pwaControls.boundingBox();
      const composerBox = await composer.boundingBox();
      const navToggle = page.getByRole("button", { name: "Open navigation" });
      const navBox = await navToggle.boundingBox();
      expect(pwaBox).not.toBeNull();
      expect(composerBox).not.toBeNull();
      expect(navBox).not.toBeNull();

      expect(boxesOverlap(pwaBox!, composerBox!)).toBe(false);
      expect(boxesOverlap(pwaBox!, navBox!)).toBe(false);
      expect(pwaBox!.y).toBeGreaterThanOrEqual(navBox!.y + navBox!.height - 1);

      const supportBtn = page.getByRole("button", { name: "Open support" });
      if ((await supportBtn.count()) > 0 && (await supportBtn.isVisible())) {
        const supportBox = await supportBtn.boundingBox();
        if (supportBox) expect(boxesOverlap(pwaBox!, supportBox)).toBe(false);
      }

      // Opening mobile drawer marks both the PwaControls slot wrapper and #main-content inert.
      await navToggle.click();
      const inertState = await page.evaluate(() => {
        const controls = document.querySelector('[data-testid="pwa-controls"]');
        const slotWrapper = controls?.parentElement ?? null;
        const main = document.getElementById("main-content");
        return {
          slotInert: slotWrapper?.hasAttribute("inert") ?? false,
          mainInert: main?.hasAttribute("inert") ?? false,
        };
      });
      expect(inertState.slotInert).toBe(true);
      expect(inertState.mainInert).toBe(true);
    });
  });
}
