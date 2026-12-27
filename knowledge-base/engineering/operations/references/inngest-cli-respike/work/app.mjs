// Respike SDK app: inngest@4.26.0, checkpointing off, streaming on (prod shape).
// argv: port; env: APP_TAG, LOG (append-only JSONL), INNGEST_* supplied by the driver.
import http from "node:http";
import https from "node:https";
import fs from "node:fs";
import { randomUUID } from "node:crypto";
import { Inngest } from "inngest";
import { serve } from "inngest/node";

const PORT = Number(process.argv[2]);
const TAG = process.env.APP_TAG ?? "A";
const LOG = process.env.LOG;
const log = (ev, extra = {}) =>
  fs.appendFileSync(LOG, JSON.stringify({ t: Date.now(), tag: TAG, ev, ...extra }) + "\n");

const inngest = new Inngest({
  id: "spike-app",
  eventKey: process.env.INNGEST_EVENT_KEY,
  signingKey: process.env.INNGEST_SIGNING_KEY,
  baseUrl: process.env.INNGEST_BASE_URL,
  checkpointing: false,
});

const hello = inngest.createFunction(
  { id: "hello", triggers: { event: "test/hello" } },
  async ({ event, runId, step }) => {
    await step.run("one", () => log("hello.step", { runId, n: event.data?.n }));
    log("hello.done", { runId, n: event.data?.n });
    return { ok: true };
  },
);
const cronTick = inngest.createFunction(
  { id: "cron-tick", triggers: { cron: "* * * * *" } },
  async ({ runId, step }) => {
    await step.run("tick", () => log("cron.tick", { runId }));
  },
);
const sleeper = inngest.createFunction(
  { id: "sleeper", triggers: { event: "test/sleep" }, retries: 2 },
  async ({ event, runId, step }) => {
    await step.run("before", () => log("sleeper.before", { runId, n: event.data.n }));
    await step.sleep("nap", `${event.data.secs}s`);
    await step.run("after", () => log("sleeper.after", { runId, n: event.data.n }));
    log("sleeper.handler-end", { runId, n: event.data.n });
  },
);
// Scheduled event: producer ts in the future (the reminder shape).
const reminder = inngest.createFunction(
  { id: "reminder", triggers: { event: "reminder.scheduled" } },
  async ({ event, runId, step }) => {
    await step.run("deliver", () => log("reminder.delivered", { runId, rid: event.id ?? event.data.rid }));
  },
);
const target = inngest.createFunction(
  {
    id: "settle-target",
    retries: 0,
    timeouts: { finish: "20s" },
    triggers: { event: "test/target" },
    onFailure: async ({ event, step }) => {
      await step.run("fwd", () => log("target.onFailure", { failedRun: event.data.run_id, evId: event.id ?? null, evTsType: typeof event.ts, keys: Object.keys(event.data).sort() }));
    },
  },
  async ({ event, runId, step }) => {
    log("target.start", { runId, mode: event.data.mode });
    if (event.data.mode === "fail") throw new Error("boom");
    await step.run("s", () => log("target.step", { runId, mode: event.data.mode }));
    await step.sleep("long", "120s");
  },
);
const settle = inngest.createFunction(
  {
    id: "settle",
    retries: 3,
    idempotency: "event.data.run_id",
    triggers: [
      { event: "inngest/function.cancelled", if: "event.data.function_id == 'spike-app-settle-target'" },
      { event: "test/orphaned" },
    ],
  },
  async ({ event, runId, step }) => {
    await step.run("settle", () =>
      log("settle.ran", { runId, orphan: event.data.run_id, name: event.name, fid: event.data.function_id }));
  },
);
const slow = inngest.createFunction(
  { id: "slow", triggers: { event: "test/slow" }, retries: 0 },
  async ({ runId, step }) => {
    await step.run("work", async () => {
      log("slow.begin", { runId });
      await new Promise((r) => setTimeout(r, 8000));
      log("slow.end", { runId });
    });
  },
);
const batched = inngest.createFunction(
  { id: "batchleaf", triggers: { event: "test/leaf" } },
  async ({ event, step, runId }) => {
    await step.run("leaf", () => log("leaf", { runId, n: event.data.n, id: event.id }));
  },
);

const cancellable = inngest.createFunction(
  { id: "cancellable", triggers: { event: "test/cancellable" }, cancelOn: [{ event: "test/cancel", match: "data.k" }] },
  async ({ event, runId, step }) => {
    await step.sleep("w", "6s");
    await step.run("ran", () => log("cancellable.ran", { runId, k: event.data.k }));
  },
);

const slowSleeper = inngest.createFunction(
  { id: "slow-sleeper", triggers: { event: "test/slowsleep" }, retries: 2 },
  async ({ event, runId, step }) => {
    await step.run("work", async () => {
      log("ss.begin", { runId, n: event.data.n });
      await new Promise((r) => setTimeout(r, 6000));
      log("ss.end", { runId, n: event.data.n });
    });
    await step.sleep("nap", "15s");
    await step.run("after", () => log("ss.after", { runId, n: event.data.n }));
  },
);

// Production shape: fn limit 1 plus the shared account key "cron-platform" limit 1.
const conc = ["a", "b"].map((which) => inngest.createFunction(
  { id: `conc-${which}`, triggers: { event: `test/conc-${which}` }, retries: 1,
    concurrency: [{ scope: "fn", limit: 1 }, { scope: "account", key: '"cron-platform"', limit: 1 }] },
  async ({ event, runId, step }) => {
    await step.run("work", async () => {
      const uid = randomUUID();
      log("conc.begin", { runId, n: event.data.n, uid });
      await new Promise((r) => setTimeout(r, event.data.ms));
      log("conc.end", { runId, n: event.data.n, uid });
    });
  },
));
const throttled = inngest.createFunction(
  { id: "throttled", triggers: { event: "test/throttled" }, retries: 1, throttle: { limit: 3, period: "1m" } },
  async ({ event, attempt }) => {
    log("throttled", { n: event.data.n, attempt });
    if (attempt === 0) throw new Error("first attempt fails");
  },
);
const manyCrons = Array.from({ length: Number(process.env.CRONS ?? 0) }, (_, i) => inngest.createFunction(
  { id: `many-${i}`, triggers: { cron: "* * * * *" } }, async () => log("many", { i }),
));

const fns = [...conc, throttled, ...manyCrons, slowSleeper, cancellable, hello, cronTick, sleeper, reminder, target, settle, slow, batched];
const handler = serve({
  client: inngest,
  functions: fns,
  streaming: process.env.STREAMING !== "0",
  ...(process.env.SERVE_ORIGIN ? { serveOrigin: process.env.SERVE_ORIGIN } : {}),
});
const listener = (req, res) => {
    log("http", { m: req.method, u: req.url, sig: Boolean(req.headers["x-inngest-signature"]), sync: req.headers["x-inngest-sync-kind"] ?? null });
    if (req.method === "POST") {
      const head = res.writeHead.bind(res), t0 = Date.now(); let first = -1;
      res.writeHead = (...a) => { if (first < 0) first = Date.now() - t0; return head(...a); };
      res.on("finish", () => log("post", { u: req.url, status: res.statusCode, headMs: first, doneMs: Date.now() - t0 }));
    }
    if (req.url.startsWith("/api/inngest")) return handler(req, res);
    res.writeHead(200).end("ok");
  };
const srv = process.env.TLS_KEY
  ? https.createServer({ key: fs.readFileSync(process.env.TLS_KEY), cert: fs.readFileSync(process.env.TLS_CERT) }, listener)
  : http.createServer(listener);
srv.listen(PORT, "127.0.0.1", () => log("listening", { PORT }));
