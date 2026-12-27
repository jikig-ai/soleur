// Wave 2b apply-form E2E (JS on and off) against the local docs build and a local web-platform app.
// Docs served at http://127.0.0.1:8080 (a dev-allowed Origin); the form's action
// https://app.soleur.ai/api/apply is routed to the local app at http://127.0.0.1:3000, and the
// app's absolute https://soleur.ai/apply/* redirects are routed back to the local build.
import { chromium } from "playwright";

const DOCS = "http://127.0.0.1:8080";
const APP = "http://127.0.0.1:3000";
const results = [];

async function scenario(name, { js, fill, expectPath, expectH1 }) {
  if (process.env.E2E_ONLY && process.env.E2E_ONLY !== name) return;
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ javaScriptEnabled: js, viewport: { width: 1280, height: 900 } });
  const page = await ctx.newPage();
  const seen = { appStatus: null, location: null };
  // The docs page is served with its form action and CSP form-action re-pointed from
  // https://app.soleur.ai to the local app, so the BROWSER posts to the app and follows the
  // app's real 303 itself (a Playwright-fulfilled 3xx on a POST navigation aborts in Chromium).
  await page.route(`${DOCS}/pricing/**`, async (route) => {
    const resp = await route.fetch();
    const body = (await resp.text())
      .replaceAll('action="https://app.soleur.ai/api/apply"', `action="${APP}/api/apply"`)
      // In production 'self' IS https://soleur.ai, which is where the app's 303 lands; locally
      // 'self' is 127.0.0.1:8080, so add the production origin back (CSP form-action also
      // governs redirects after submission).
      .replace("form-action 'self' https://app.soleur.ai", `form-action 'self' https://soleur.ai ${APP} https://app.soleur.ai`);
    await route.fulfill({ response: resp, body });
  });
  page.on("response", (r) => {
    if (r.url() === `${APP}/api/apply` || r.request().redirectedTo()?.url().includes("/apply/")) { seen.appStatus = r.status(); seen.location = r.headers()["location"] ?? null; }
  });
  await page.route("https://soleur.ai/**", async (route) => {
    const u = new URL(route.request().url());
    const resp = await route.fetch({ url: `${DOCS}${u.pathname}${u.search}` });
    await route.fulfill({ response: resp });
  });
  let ok = false;
  let detail = "";
  try {
    await page.goto(`${DOCS}/pricing/#apply`, { waitUntil: "load" });
    const f = page.locator("#apply-form");
    await fill(f, page);
    const validity = await f.evaluate((form) => [...form.elements].filter((e) => e.willValidate && !e.checkValidity()).map((e) => e.name));
    if (validity.length) throw new Error(`invalid before submit: ${validity.join(",")}`);
    await Promise.all([
      page.waitForURL((u) => u.pathname.startsWith("/apply/"), { timeout: 20_000 }),
      f.locator('button[type="submit"]').click(),
    ]);
    const url = new URL(page.url());
    // Playwright does not intercept a navigation that follows a server 303, so the browser
    // reached production soleur.ai (where /apply/* is not deployed before this merge). The
    // landed URL proves the app's redirect; the page itself is read from the local build.
    await page.goto(`${DOCS}${url.pathname}`, { waitUntil: "load" });
    const h1 = (await page.locator("h1").first().textContent())?.trim() ?? "";
    const robots = (await page.locator('meta[name="robots"]').getAttribute("content")) ?? "";
    ok = url.host === "soleur.ai" && url.pathname === expectPath && url.search === "" && h1 === expectH1 && robots.includes("noindex");
    detail = `app=${seen.appStatus} Location=${seen.location} landed=${url.href} local-h1="${h1}" robots="${robots}"`;
  } catch (err) {
    detail = `error: ${err.message.split("\n")[0]} app=${seen.appStatus} Location=${seen.location} url=${page.url()}`;
    await page.screenshot({ path: `apply-e2e-${name}.png`, fullPage: true }).catch(() => {});
  }
  results.push({ name, js, ok, detail });
  await browser.close();
}

const base = async (f, { regulated = "no", trigger = "launch_date", other = "" } = {}) => {
  await f.locator('[name="product_name"]').fill("E2E Synthetic Product");
  await f.locator('label:has(> input[name="stage"][value="beta"])').click();
  await f.locator('label:has(> input[name="mrr_band"][value="up_to_10k"])').click();
  await f.locator('label:has(> input[name="team_size_band"][value="1"])').click();
  await f.locator('label:has(> input[name="github_ownership"][value="yes"])').click();
  await f.locator('[name="hosting"]').selectOption("hetzner");
  await f.locator(`label:has(> input[name="regulated_data"][value="${regulated}"])`).click();
  await f.locator(`label:has(> input[name="trigger"][value="${trigger}"])`).click();
  if (other) await f.locator('[name="trigger_other"]').fill(other);
  await f.locator('[name="email"]').fill("e2e-wave2b@example.com");
};

for (const js of [false, true]) {
  const tag = js ? "js-on" : "js-off";
  await scenario(`${tag}-received`, { js, fill: (f) => base(f), expectPath: "/apply/received/", expectH1: "Application received" });
  await scenario(`${tag}-not-a-fit`, { js, fill: (f) => base(f, { regulated: "yes" }), expectPath: "/apply/not-a-fit/", expectH1: "Not a fit yet" });
}
// JS off only: "Something else" with no text bypasses the JS-set `required`, so the server rejects it.
await scenario("js-off-error", { js: false, fill: (f) => base(f, { trigger: "something_else" }), expectPath: "/apply/error/", expectH1: "We couldn\u2019t save your application" });

// JS on: "Something else" with no text is stopped by the browser (trigger_other becomes required), so no POST.
{
  const browser = await chromium.launch();
  const page = await (await browser.newContext()).newPage();
  let posted = false;
  await page.route("https://app.soleur.ai/api/apply", (r) => { posted = true; return r.abort(); });
  await page.goto(`${DOCS}/pricing/#apply`, { waitUntil: "load" });
  const f = page.locator("#apply-form");
  await base(f, { trigger: "something_else" });
  const required = await f.locator('[name="trigger_other"]').evaluate((el) => el.required);
  await f.locator('[name="regulated_data"][value="yes"]').evaluate((el) => el.click());
  const noticeVisible = await page.locator("#apply-not-a-fit-notice").isVisible();
  await f.locator('[name="regulated_data"][value="no"]').evaluate((el) => el.click());
  await f.locator('button[type="submit"]').click();
  await page.waitForTimeout(800);
  results.push({ name: "js-on-client-validation", js: true, ok: required && noticeVisible && !posted, detail: `trigger_other.required=${required} notice-visible-on-yes=${noticeVisible} posted=${posted}` });
  await browser.close();
}

for (const r of results) console.log(`${r.ok ? "PASS" : "FAIL"} ${r.name}: ${r.detail}`);
process.exit(results.every((r) => r.ok) ? 0 : 1);
