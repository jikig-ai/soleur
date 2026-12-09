#!/usr/bin/env bun
// keyward-admin: the operator's signed control path for keyward (ADR-341).
// Run `keyward-admin --help` for commands, flags and exit codes.
//
// Keys live in $KEYWARD_HOME (default ~/.config/keyward), mode 0600 in a 0700
// directory; anything readable by group or others is refused. Secrets are
// never printed, except R by ack-recovery, which exists to show it once.
// Canonicalization comes from the Worker's own crypto.js, so the CLI and the
// DO cannot disagree on the signed bytes.

import { S3Client } from "bun";
import { spawnSync } from "node:child_process";
import {
  chmodSync,
  constants,
  createReadStream,
  existsSync,
  fstatSync,
  linkSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  openSync,
  closeSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { constants as osConstants, homedir, tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { b64, canonical, sha256Hex, unb64 } from "../worker/src/crypto.js";
import { ADMIN_KEYS, CF_ACCOUNT_ID, ORIGIN } from "../worker/src/config.js";
import { LABEL_SCOPED_ADMIN_OPS } from "../worker/src/policy.js";

const enc = new TextEncoder();
const HERE = import.meta.dir;
const REPO = resolve(HERE, "../../..");
const INFRA = resolve(HERE, "../infra");
const CF_API = "https://api.cloudflare.com/client/v4";
// The deploy watcher's manual trigger. admin-cli.test.js pins it to the
// `event:` in cron-keyward-deploy-watch.ts and to the README.
export const WATCH_TRIGGER_EVENT = "cron/keyward-deploy-watch.manual-trigger";
const WATCH_TRIGGER = `soleur:trigger-cron --event ${WATCH_TRIGGER_EVENT}`;

// Exit 1: any error that is not a keyward refusal (network, local checks).
export class AdminError extends Error {}
// Exit 64: bad command line.
export class UsageError extends AdminError {}
// Exit 3: keyward answered with a refusal; printed as one JSON line on stderr.
export class AdminRefusal extends AdminError {
  constructor(
    readonly status: number,
    readonly reason: string,
  ) {
    super(`refused ${status} ${reason}`);
  }
  json() {
    return JSON.stringify({ error: "refused", status: this.status, reason: this.reason });
  }
}

export const keywardHome = () => process.env.KEYWARD_HOME ?? join(homedir(), ".config", "keyward");

export function assertHttps(url: string): string {
  let u: URL;
  try {
    u = new URL(url);
  } catch {
    throw new AdminError(`not a URL: ${url}`);
  }
  if (u.protocol !== "https:") throw new AdminError(`refusing non-https URL: ${url}`);
  return u.origin;
}

// KEYWARD_URL may point the signed commands elsewhere (a request signed over
// ORIGIN fails anywhere else anyway); deploy and smoke use pinnedOrigin().
export const baseUrl = () => assertHttps(process.env.KEYWARD_URL ?? ORIGIN);

// deploy and smoke measure and report on ORIGIN only, so the PQ claim covers the
// host that was smoke-tested: a KEYWARD_URL naming any other origin is refused.
export function pinnedOrigin(env: Record<string, string | undefined> = process.env): string {
  if (env.KEYWARD_URL !== undefined && assertHttps(env.KEYWARD_URL) !== ORIGIN)
    throw new AdminError(`KEYWARD_URL ${env.KEYWARD_URL} differs from the committed ORIGIN ${ORIGIN}: deploy and smoke run only against ORIGIN; unset KEYWARD_URL`);
  return ORIGIN;
}

// Refuse a secret file that group or others can read, that is a symlink, or
// that is not a regular file. One descriptor for the check and the read.
export function readSecretFile(path: string): string {
  let fd: number;
  try {
    fd = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW);
  } catch (e: any) {
    if (e?.code === "ELOOP") throw new AdminError(`refusing ${path}: it is a symlink`);
    throw new AdminError(`missing: ${path}`);
  }
  try {
    const st = fstatSync(fd);
    if (!st.isFile()) throw new AdminError(`not a regular file: ${path}`);
    if ((st.mode & 0o077) !== 0) throw new AdminError(`refusing ${path}: mode ${(st.mode & 0o777).toString(8)} is readable by group or others (chmod 600)`);
    return readFileSync(fd, "utf8").trim();
  } finally {
    closeSync(fd);
  }
}

export async function loadPrivateKey(path: string): Promise<CryptoKey> {
  const der = unb64(readSecretFile(path));
  return crypto.subtle.importKey("pkcs8", der, { name: "Ed25519" }, false, ["sign"]);
}

export async function newKeyPair(): Promise<{ privB64: string; pubB64: string }> {
  const k = (await crypto.subtle.generateKey({ name: "Ed25519" }, true, ["sign", "verify"])) as CryptoKeyPair;
  return {
    privB64: b64(new Uint8Array(await crypto.subtle.exportKey("pkcs8", k.privateKey))),
    pubB64: b64(new Uint8Array(await crypto.subtle.exportKey("spki", k.publicKey))),
  };
}

// Build the exact signed request the DO verifies (D3). Which ops sign their
// label is the Worker's own list, so the two cannot drift.
export async function adminRequest(
  op: string,
  fields: Record<string, unknown>,
  key: CryptoKey,
  { base = baseUrl(), ttlS = 300, nonce = crypto.randomUUID().replace(/-/g, "") } = {},
): Promise<Request> {
  const body = JSON.stringify({ ...fields, nonce, not_after: Math.floor(Date.now() / 1000) + ttlS });
  const label = (LABEL_SCOPED_ADMIN_OPS as readonly string[]).includes(op) ? String(fields.label ?? "") : "";
  const path = `/v1/admin/${op}`;
  const msg = canonical({ method: "POST", path, label, counterOrNonce: nonce, bodySha256: await sha256Hex(body) });
  const sig = b64(new Uint8Array(await crypto.subtle.sign({ name: "Ed25519" }, key, enc.encode(msg))));
  return new Request(`${assertHttps(base)}${path}`, { method: "POST", headers: { "content-type": "application/json", sig }, body });
}

// A keyward refusal ({"error":"refused"}) becomes AdminRefusal (exit 3);
// any other non-2xx answer is an AdminError (exit 1).
export async function readResponse(path: string, res: Response): Promise<any> {
  const text = await res.text();
  let j: any = null;
  try {
    j = JSON.parse(text);
  } catch {}
  if (res.ok) return j;
  if (j?.error === "refused") throw new AdminRefusal(res.status, String(j.reason ?? "unknown"));
  throw new AdminError(`${path} -> ${res.status} ${j?.error ?? text.slice(0, 200)}`);
}

export async function send(req: Request, fetchFn: typeof fetch = fetch): Promise<any> {
  let res: Response;
  try {
    res = await fetchFn(req, { signal: AbortSignal.timeout(20000) });
  } catch (e: any) {
    throw new AdminError(`${new URL(req.url).origin} unreachable: ${e?.message ?? e}`);
  }
  return readResponse(new URL(req.url).pathname, res);
}

// --- argument parsing ---------------------------------------------------------
// Per command: flag -> "value" (takes one argument) or "bool".
const COMMAND_FLAGS: Record<string, Record<string, "value" | "bool">> = {
  help: {},
  keygen: {},
  window: { label: "value", minutes: "value", "expect-kek": "bool", "pin-ipv4": "value", "no-pin": "bool", "discard-unacked-recovery": "bool" },
  lock: { "lock-key": "bool", reason: "value" },
  arm: {},
  status: {},
  "ack-recovery": { label: "value" },
  deploy: { "minter-token-file": "value", "accept-state-etag": "value" },
  smoke: {},
};

export function parseArgs(argv: string[]) {
  let [cmd, ...rest] = argv;
  if (cmd === "--help" || cmd === "-h") cmd = "help";
  if (cmd === undefined || !Object.hasOwn(COMMAND_FLAGS, cmd)) throw new UsageError(`unknown command: ${cmd ?? "(none)"}`);
  const allowed = COMMAND_FLAGS[cmd];
  const flags: Record<string, string | true> = {};
  for (let i = 0; i < rest.length; i++) {
    const a = rest[i];
    if (!a.startsWith("--")) throw new UsageError(`unexpected argument: ${a}`);
    const name = a.slice(2);
    const kind = Object.hasOwn(allowed, name) ? allowed[name] : undefined;
    if (!kind) throw new UsageError(`${cmd}: unknown flag ${a}`);
    if (Object.hasOwn(flags, name)) throw new UsageError(`${cmd}: ${a} given twice`);
    if (kind === "bool") {
      flags[name] = true;
      continue;
    }
    const next = rest[i + 1];
    if (next === undefined || next.startsWith("--") || next === "") throw new UsageError(`${cmd}: ${a} needs a value`);
    flags[name] = next;
    i++;
  }
  if (flags["no-pin"] === true && flags["pin-ipv4"] !== undefined) throw new UsageError("window: give --pin-ipv4 or --no-pin, not both");
  return { cmd, flags };
}

const flagStr = (f: Record<string, string | true>, k: string) => (typeof f[k] === "string" ? (f[k] as string) : undefined);
const fullKeyPath = () => join(keywardHome(), "admin-full.key");
const lockKeyPath = () => join(keywardHome(), "admin-lock.key");

// Read one line from the controlling terminal (stdin may carry the age
// identity). Asynchronous on purpose: a blocking read would hold off the
// SIGINT handler that removes the plan file during deploy.
export async function ttyLine(prompt: string, path = "/dev/tty"): Promise<string> {
  process.stderr.write(prompt);
  let fd: number;
  try {
    fd = openSync(path, "r");
  } catch {
    throw new AdminError("no terminal: this step is attended and needs a typed answer");
  }
  const stream = createReadStream("", { fd, autoClose: true, highWaterMark: 256 });
  return new Promise((done, fail) => {
    let out = "";
    const finish = () => {
      stream.destroy();
      done(out.split("\n")[0].trim());
    };
    stream.on("data", (c) => {
      out += c.toString();
      if (out.includes("\n") || out.length > 4096) finish();
    });
    stream.on("end", finish);
    stream.on("error", (e) => fail(new AdminError(`terminal read failed: ${e.message}`)));
  });
}

async function attend(prompt: string, expected: string) {
  if ((await ttyLine(prompt)) !== expected) throw new AdminError("not confirmed; nothing sent");
}

// git ignores any inherited GIT_DIR / GIT_WORK_TREE / GIT_INDEX_FILE etc., so
// the checks read the checkout that gets deployed.
export function gitEnv(src: Record<string, string | undefined> = process.env): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(src)) if (v !== undefined && !k.startsWith("GIT_")) out[k] = v;
  return out;
}

type RunOpts = { env?: Record<string, string>; input?: string | Uint8Array; capture?: boolean; cwd?: string };
export type Runner = (cmd: string, args: string[], opts?: RunOpts) => { status: number; stdout: string };

function run(cmd: string, args: string[], opts: RunOpts = {}) {
  const r = spawnSync(cmd, args, {
    cwd: opts.cwd,
    env: opts.env ?? (process.env as Record<string, string>),
    input: opts.input,
    stdio: [opts.input === undefined ? "inherit" : "pipe", opts.capture ? "pipe" : "inherit", "inherit"],
    maxBuffer: 256 * 1024 * 1024,
  });
  if (r.error) throw new AdminError(`${cmd}: ${r.error.message}`);
  return { status: r.status ?? 1, stdout: r.stdout ? r.stdout.toString() : "" };
}

function need(cmd: string) {
  if (spawnSync("sh", ["-c", 'command -v "$1"', "sh", cmd]).status !== 0) throw new AdminError(`${cmd} is not installed`);
}

// Run fn; cleanup runs on every exit path, SIGINT/SIGTERM/SIGHUP included
// (a signal is handled at the next await, never inside a synchronous step).
const SIGNALS = ["SIGINT", "SIGTERM", "SIGHUP"] as const;
async function withSignalCleanup<T>(cleanup: () => void, onSignalMsg: string, fn: () => Promise<T>): Promise<T> {
  const onSignal = (sig: NodeJS.Signals) => {
    cleanup();
    console.error(`\nkeyward-admin: ${sig}; ${onSignalMsg}`);
    process.exit(128 + (osConstants.signals[sig] ?? 1));
  };
  for (const s of SIGNALS) process.on(s, onSignal);
  try {
    return await fn();
  } finally {
    cleanup();
    for (const s of SIGNALS) process.off(s, onSignal);
  }
}

// --- commands -------------------------------------------------------------------
// The recovery identity is post-quantum (hybrid ML-KEM-768 + X25519): R's ciphertext
// can be captured today and decrypted later, so it must outlast a quantum computer.
// The recipient is "age1pq1" + 1952 bech32 characters. age 1.3+ takes -pq (1.4 makes it
// the default); an older age rejects the flag and keygen fails closed.
export const AGE_RECIPIENT_RE = /^age1pq1[02-9ac-hj-np-z]{1952}$/;
const KEYGEN_AGE_ARGS = ["-pq"];

// A keygen killed by SIGKILL (or a crash) leaves its .keygen-* temp dir, which
// holds private keys: every keygen removes them first.
export function sweepKeygenTemps(home: string): string[] {
  if (!existsSync(home)) return [];
  const stale = readdirSync(home).filter((n) => n.startsWith(".keygen-"));
  for (const n of stale) rmSync(join(home, n), { recursive: true, force: true });
  return stale;
}

async function keygen() {
  need("age-keygen");
  process.umask(0o077);
  const home = keywardHome();
  const names = ["admin-full.key", "admin-lock.key", "age-identity.txt"];
  for (const n of names) if (existsSync(join(home, n))) throw new AdminError(`refusing to overwrite ${join(home, n)}`);
  mkdirSync(home, { recursive: true, mode: 0o700 });
  chmodSync(home, 0o700);
  for (const n of sweepKeygenTemps(home)) console.error(`keyward-admin: removed ${join(home, n)} left by an interrupted keygen`);
  // Everything is generated in a private temp dir in $KEYWARD_HOME and moved
  // in only once every step succeeded: a failure leaves no partial key set.
  const tmp = mkdtempSync(join(home, ".keygen-"));
  chmodSync(tmp, 0o700);
  await withSignalCleanup(() => rmSync(tmp, { recursive: true, force: true }), "temporary keys removed, nothing written", async () => {
    const full = await newKeyPair();
    const lock = await newKeyPair();
    writeFileSync(join(tmp, "admin-full.key"), `${full.privB64}\n`, { mode: 0o600, flag: "wx" });
    writeFileSync(join(tmp, "admin-lock.key"), `${lock.privB64}\n`, { mode: 0o600, flag: "wx" });
    const ageTmp = join(tmp, "age-identity.txt");
    if (run("age-keygen", [...KEYGEN_AGE_ARGS, "-o", ageTmp], { capture: true }).status !== 0 || !existsSync(ageTmp)) throw new AdminError("age-keygen failed (an age older than 1.3 rejects -pq: check `age --version`; otherwise see age-keygen's message above)");
    chmodSync(ageTmp, 0o600);
    const y = run("age-keygen", ["-y", ageTmp], { capture: true });
    const recipient = y.stdout.trim();
    if (y.status !== 0 || !AGE_RECIPIENT_RE.test(recipient)) throw new AdminError("age-keygen -y failed: no post-quantum age recipient");
    // link() refuses an existing target, so a concurrent keygen cannot be overwritten.
    const done: string[] = [];
    try {
      for (const n of names) {
        linkSync(join(tmp, n), join(home, n));
        done.push(n);
      }
    } catch (e: any) {
      for (const n of done) rmSync(join(home, n), { force: true });
      throw new AdminError(`could not move the keys into ${home}: ${e?.message ?? e}`);
    }
    console.log(`Wrote ${fullKeyPath()}, ${lockKeyPath()} and ${join(home, "age-identity.txt")} (mode 0600).

Commit these PUBLIC keys to apps/keyward/worker/src/config.js (a PR before deploy):
  full: "${full.pubB64}",
  lock: "${lock.pubB64}",

age recipient for the host's recovery R (slice B): ${recipient}

Now: copy all three files to the password manager, move age-identity.txt OFFLINE
(kept apart from the admin keys), then delete the local age-identity.txt.`);
  });
}

export function windowBody(f: Record<string, string | true>, nowS = Math.floor(Date.now() / 1000)) {
  const label = flagStr(f, "label");
  const minutes = Number(flagStr(f, "minutes") ?? "15");
  if (!label) throw new UsageError("window: --label is required");
  if (!Number.isInteger(minutes) || minutes < 1 || minutes > 30) throw new UsageError("window: --minutes must be 1..30");
  const pin = f["no-pin"] === true ? null : flagStr(f, "pin-ipv4");
  if (pin === undefined) throw new UsageError("window: give --pin-ipv4 <address>, or --no-pin (only the rehearsal label accepts it)");
  return {
    label,
    expect_kek: f["expect-kek"] === true,
    pinned_ipv4: pin,
    discard_unacked_recovery: f["discard-unacked-recovery"] === true,
    window_not_after: nowS + minutes * 60,
  };
}

async function windowCmd(f: Record<string, string | true>) {
  const body = windowBody(f);
  const key = await loadPrivateKey(fullKeyPath());
  process.stderr.write(
    `Opening an enrollment window: ${JSON.stringify(body)}\n` +
      (body.discard_unacked_recovery ? "WARNING: --discard-unacked-recovery lets the next enroll replace an R that was never acknowledged.\n" : ""),
  );
  await attend(`Type the label "${body.label}" to open this window: `, body.label);
  console.log(JSON.stringify(await send(await adminRequest("window", body, key))));
}

async function lockCmd(f: Record<string, string | true>) {
  const key = await loadPrivateKey(f["lock-key"] === true ? lockKeyPath() : fullKeyPath());
  const reason = flagStr(f, "reason");
  console.log(JSON.stringify(await send(await adminRequest("lock", reason ? { reason } : {}, key))));
}

async function armCmd() {
  const key = await loadPrivateKey(fullKeyPath());
  await attend('Type "arm" to lift the global lock: ', "arm");
  console.log(JSON.stringify(await send(await adminRequest("arm", {}, key))));
}

async function statusJson() {
  return send(await adminRequest("status", {}, await loadPrivateKey(fullKeyPath())));
}

// --- ack-recovery ------------------------------------------------------------------
// R is 32 raw random bytes (plan: /dev/urandom). It is shown as standard
// base64 (44 characters, one line) and must be pasted back before the ack.
export const R_BYTES = 32;
const R_B64_RE = /^[A-Za-z0-9+/]{43}=$/;

export function recoveryRToBase64(R: Uint8Array): string {
  if (R.length !== R_BYTES) throw new AdminError(`decrypted R is ${R.length} bytes, expected ${R_BYTES}: refusing to show or acknowledge it`);
  return b64(R);
}

export async function pastedRMatches(paste: string, rSha256: string): Promise<boolean> {
  const s = paste.trim();
  if (!R_B64_RE.test(s)) return false;
  const bytes = unb64(s);
  return bytes.length === R_BYTES && (await sha256Hex(bytes)) === rSha256;
}

// The ack-recovery flow without a terminal, age or network, so it is testable.
export async function ackRecoveryCore({
  label,
  status,
  decrypt,
  prompt,
  write,
  key,
  base,
  post,
}: {
  label: string;
  status: any;
  decrypt: (ageR: string) => Uint8Array;
  prompt: (q: string) => Promise<string>;
  write: (s: string) => void;
  key: CryptoKey;
  base?: string;
  post: (req: Request) => Promise<any>;
}) {
  const entry = (status?.labels ?? []).find((l: any) => l?.label === label);
  if (!entry?.recovery) throw new AdminError(`no recovery record for ${label}`);
  if (entry.recovery.acked) throw new AdminError(`${label}: recovery already acknowledged`);
  if (typeof entry.recovery.age_r !== "string") throw new AdminError(`${label}: no age_r in status`);
  const R = decrypt(entry.recovery.age_r);
  const shown = recoveryRToBase64(R);
  const got = await sha256Hex(R);
  if (got !== entry.recovery.r_sha256) throw new AdminError(`${label}: sha256(R) ${got} does not match the enrolled r_sha256 ${entry.recovery.r_sha256}`);
  write(`\nR for ${label}, base64 of ${R_BYTES} raw bytes (copy it to the password manager now):\n\n  ${shown}\n\n`);
  const paste = await prompt("Paste R back from the password manager to confirm it was saved: ");
  if (!(await pastedRMatches(paste, got))) throw new AdminError("the pasted R does not match; nothing sent. Run ack-recovery again.");
  return post(await adminRequest("ack-recovery", { label, r_sha256: got }, key, base ? { base } : {}));
}

async function ackRecovery(f: Record<string, string | true>) {
  need("age");
  const label = flagStr(f, "label");
  if (!label) throw new UsageError("ack-recovery: --label is required");
  if (process.stdin.isTTY) throw new AdminError("pipe the age identity on stdin (from the password manager)");
  const identity = await new Response(Bun.stdin.stream()).text();
  const key = await loadPrivateKey(fullKeyPath());
  const status = await send(await adminRequest("status", {}, key));
  const dir = mkdtempSync(join(tmpdir(), "keyward-ack-"));
  chmodSync(dir, 0o700);
  try {
    const res = await ackRecoveryCore({
      label,
      status,
      key,
      decrypt: (ageR) => {
        const ct = join(dir, "r.age");
        writeFileSync(ct, ageR, { mode: 0o600 });
        const r = spawnSync("age", ["--decrypt", "-i", "/dev/stdin", ct], { input: identity, stdio: ["pipe", "pipe", "inherit"] });
        if (r.status !== 0 || !r.stdout?.length) throw new AdminError("age could not decrypt age_r: the wrong identity, or an age older than 1.3, which cannot read the post-quantum identity (check `age --version`)");
        return new Uint8Array(r.stdout);
      },
      prompt: (q) => ttyLine(q),
      write: (s) => process.stderr.write(s),
      post: (req) => send(req),
    });
    console.log(JSON.stringify(res));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

// --- deploy (attended; D2, C6) ------------------------------------------------------
// Guard 1: the deploy uses the pinned CF_ACCOUNT_ID from config.js. Doppler's
// KEYWARD_CF_ACCOUNT_ID (written by apps/web-platform/infra/keyward-account.tf) is a
// tripwire: if it names any other account, something upstream drifted, so refuse.
export function resolveDeployAccount(get: (project: string, config: string, name: string) => string): string {
  const v = get("soleur", "prd_terraform", "KEYWARD_CF_ACCOUNT_ID");
  if (v !== CF_ACCOUNT_ID)
    throw new AdminError(`Doppler soleur/prd_terraform KEYWARD_CF_ACCOUNT_ID (${v || "empty"}) is not the committed dedicated account ${CF_ACCOUNT_ID} (config.js CF_ACCOUNT_ID): refusing to deploy`);
  return CF_ACCOUNT_ID;
}

// Guard 4: the TLS key exchange to ORIGIN is measured before anything is applied.
// An intercepting proxy or an extra trusted CA would make both probes describe the
// proxy's connection, so either refuses first (names only: a proxy URL can hold
// credentials).
export const PQ_REFUSED_ENV = ["HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "NODE_EXTRA_CA_CERTS", "SSL_CERT_FILE", "SSL_CERT_DIR", "CURL_CA_BUNDLE"];
export const PQ_KEX = "X25519MLKEM768";

// --disable must stay first (curl reads ~/.curlrc otherwise). The handshake offers
// only the hybrid group, so exit 0 means the PQ key exchange completed.
export const PQ_CURL_ARGS = (origin: string) => [
  "--disable",
  "--noproxy",
  "*",
  "--proto",
  "=https",
  "--curves",
  PQ_KEX,
  "--max-time",
  "10",
  "-sS",
  "-o",
  "/dev/null",
  "-w",
  "%{http_code}",
  `${origin}/health`,
];

export async function pqPreflight(
  fetchFn: (url: string, init?: RequestInit) => Promise<Response>,
  runFn: Runner,
  origin: string = ORIGIN,
  env: Record<string, string | undefined> = process.env,
): Promise<void> {
  const set = PQ_REFUSED_ENV.flatMap((n) => [n, n.toLowerCase()]).filter((n) => env[n] !== undefined);
  if (set.length) throw new AdminError(`refusing the PQ check with ${set.join(", ")} set: a proxy or extra CA would be measured instead of ${origin}; unset it`);
  const url = `${origin}/cdn-cgi/trace`;
  let res: Response;
  let text: string;
  try {
    res = await fetchFn(url, { signal: AbortSignal.timeout(20000) });
    text = await res.text();
  } catch (e: any) {
    throw new AdminError(`${url} unreachable: ${e?.message ?? e}`);
  }
  if (!res.ok) throw new AdminError(`${url} -> ${res.status}: cannot measure the key exchange`);
  const lines = text.split("\n").map((l) => l.replace(/\r$/, ""));
  if (!lines.includes(`kex=${PQ_KEX}`)) throw new AdminError(`${url} has no line kex=${PQ_KEX}: the connection to ${origin} is not post-quantum`);
  if (!lines.includes("tls=TLSv1.3")) throw new AdminError(`${url} has no line tls=TLSv1.3`);
  const host = new URL(ORIGIN).host;
  if (!lines.includes(`h=${host}`)) throw new AdminError(`${url}: h= is not ${host}, so the trace describes another host`);
  const c = runFn("curl", PQ_CURL_ARGS(origin), { capture: true });
  if (c.status !== 0) throw new AdminError(`curl exit ${c.status}: no ${PQ_KEX}-only TLS handshake with ${origin} (curl needs OpenSSL 3.5+ or another library with ${PQ_KEX})`);
}

// After the apply the Worker is live: the same PQ-only curl must reach /health with
// 200 within 6 tries 5 s apart. A failure here is not a deploy failure.
export async function pqPostApply(runFn: Runner, origin: string = ORIGIN, sleep: (ms: number) => Promise<unknown> = Bun.sleep): Promise<void> {
  for (let i = 0; i < 6; i++) {
    if (i > 0) await sleep(5000);
    const c = runFn("curl", PQ_CURL_ARGS(origin), { capture: true });
    if (c.status === 0 && c.stdout.trim() === "200") return;
  }
  throw new AdminError("applied, smoke failed: re-run keyward-admin smoke");
}

// Guard 6: deploy refuses state it did not write. The pin is the ETag of the state
// object as this machine's last apply left it; ETags are never printed.
export const STATE_KEY = "keyward/terraform.tfstate";
export const STATE_PREFIXES = ["keyward/", "env:/"];
export const STATE_BUCKET = "soleur-terraform-state";
// The legacy R2 endpoint, the same one the backend block in infra/main.tf names.
export const STATE_ENDPOINT = "https://4d5ba6f096b2686fbdd404167dd4e125.r2.cloudflarestorage.com";
export const statePinPath = () => join(keywardHome(), "state.etag");

// list(prefix): how many objects exist under prefix (throws on any failure);
// etag(key): the live ETag, or null when the object does not exist.
export type StateStore = { list(prefix: string): Promise<number>; etag(key: string): Promise<string | null> };

const normEtag = (e: string) => e.trim().replace(/^W\//, "").replace(/^"(.*)"$/, "$1");

// Bun's S3 client (the aws CLI is not assumed to be installed).
export function r2StateStore(accessKeyId: string, secretAccessKey: string): StateStore {
  const c = new S3Client({ accessKeyId, secretAccessKey, bucket: STATE_BUCKET, endpoint: STATE_ENDPOINT, region: "auto" });
  return {
    async list(prefix) {
      const r = await c.list({ prefix, maxKeys: 1 });
      const n = Math.max(r.contents?.length ?? 0, r.keyCount ?? 0);
      return r.isTruncated ? Math.max(n, 1) : n;
    },
    async etag(key) {
      if (!(await c.exists(key))) return null;
      return (await c.stat(key)).etag;
    },
  };
}

export function readPin(path: string): string | null {
  try {
    lstatSync(path);
  } catch (e: any) {
    if (e?.code === "ENOENT") return null;
    throw new AdminError(`cannot stat ${path}: ${e?.message ?? e}`);
  }
  return normEtag(readSecretFile(path));
}

export function writePin(path: string, etag: string) {
  const tmp = `${path}.tmp-${process.pid}`;
  writeFileSync(tmp, `${normEtag(etag)}\n`, { mode: 0o600 });
  chmodSync(tmp, 0o600);
  renameSync(tmp, path); // replaces a symlink at path rather than following it
}

export async function stateGuard(store: StateStore, pin: string | null, accept?: string): Promise<{ pin: string | null; accepted?: true }> {
  if (pin !== null) pin = normEtag(pin);
  const live = async () => {
    let e: string | null;
    try {
      e = await store.etag(STATE_KEY);
    } catch (err: any) {
      throw new AdminError(`cannot read the ETag of ${STATE_KEY}: ${err?.message ?? err}; refusing`);
    }
    if (e === null) return null;
    if (typeof e !== "string" || !normEtag(e)) throw new AdminError(`cannot read the ETag of ${STATE_KEY}: empty answer; refusing`);
    return normEtag(e);
  };
  if (accept !== undefined) {
    if (pin !== null) throw new AdminError(`--accept-state-etag is only for a lost pin, and ${statePinPath()} exists: refusing`);
    const e = await live();
    if (e === null) throw new AdminError(`--accept-state-etag given but ${STATE_KEY} is absent: nothing to accept`);
    if (e !== normEtag(accept)) throw new AdminError(`--accept-state-etag does not match the live ETag of ${STATE_KEY}: refusing`);
    return { pin: e, accepted: true };
  }
  if (pin === null) {
    for (const prefix of STATE_PREFIXES) {
      let n: number;
      try {
        n = await store.list(prefix);
      } catch (err: any) {
        throw new AdminError(`cannot list ${prefix} in ${STATE_BUCKET} (${err?.message ?? err}); refusing: a failed list is never read as empty`);
      }
      if (n !== 0)
        throw new AdminError(`keyward state exists under ${prefix} but this machine has no pin (${statePinPath()}): refusing. If this machine lost its pin, compare the live ETag with your records and pass --accept-state-etag <etag>`);
    }
    return { pin: null };
  }
  const e = await live();
  if (e === null) throw new AdminError(`${STATE_KEY} is pinned but keyward/terraform.tfstate is absent: someone removed the state; refusing`);
  if (e !== pin) throw new AdminError(`the live ETag of ${STATE_KEY} does not match this machine's pin: someone else wrote the state since this machine's last apply; refusing`);
  return { pin };
}

// Every apply, successful or not, is followed by a re-pin, so a later mismatch
// means someone else wrote the state.
export async function applyWithRepin(apply: () => number, store: StateStore, pinPath: string): Promise<void> {
  let status: number | undefined;
  let applyErr: unknown;
  try {
    status = apply();
  } catch (e) {
    applyErr = e;
  }
  const failed = applyErr !== undefined || status !== 0;
  let e: string | null;
  try {
    e = await store.etag(STATE_KEY);
  } catch (err: any) {
    if (failed) throw new AdminError(`terraform apply failed, and the state ETag could not be re-pinned (${err?.message ?? err}): the next deploy refuses until the pin is fixed`);
    throw new AdminError(`applied, but the state ETag could not be re-pinned (${err?.message ?? err}): the next deploy refuses until the pin is fixed`);
  }
  if (e) writePin(pinPath, e);
  if (applyErr !== undefined) throw applyErr;
  if (failed) throw new AdminError("terraform apply failed");
  if (!e) throw new AdminError(`applied, but ${STATE_KEY} is absent: nothing to pin`);
}

async function cfVerify(token: string, account: string): Promise<string> {
  const res = await fetch(`${CF_API}/accounts/${account}/tokens/verify`, { headers: { authorization: `Bearer ${token}` }, signal: AbortSignal.timeout(20000) });
  const j: any = await res.json().catch(() => null);
  if (!res.ok || j?.result?.status !== "active" || typeof j?.result?.id !== "string") throw new AdminError(`token verify failed (${res.status})`);
  return j.result.id;
}

function dopplerGet(project: string, config: string, name: string): string {
  const r = run("doppler", ["secrets", "get", name, "-p", project, "-c", config, "--plain"], { capture: true });
  const v = r.stdout.trim();
  if (r.status !== 0 || !v) throw new AdminError(`doppler: cannot read ${name} from ${project}/${config}`);
  return v;
}

export function adminKeysCommitted(keys: { full: string | null; lock: string | null } = ADMIN_KEYS) {
  return typeof keys.full === "string" && typeof keys.lock === "string" && keys.full !== keys.lock;
}

// Terraform auto-loads these from the root and they override TF_VAR_*.
export const tfvarsFiles = (names: string[]) => names.filter((n) => /\.tfvars(\.json)?$/.test(n));

const stable = (v: unknown): string =>
  v === null || typeof v !== "object"
    ? JSON.stringify(v ?? null)
    : Array.isArray(v)
      ? `[${v.map(stable).join(",")}]`
      : `{${Object.keys(v as object)
          .sort()
          .map((k) => `${JSON.stringify(k)}:${stable((v as any)[k])}`)
          .join(",")}}`;

// Terraform's after_unknown mirrors `after`: a true leaf is unknown until
// apply; false (or absent) is known. {"new_sqlite_classes":[false]} is known.
export const hasUnknown = (v: unknown): boolean =>
  v === true || (v !== null && typeof v === "object" && Object.values(v as object).some(hasUnknown));

// Plan JSON renders an unset optional attribute as null: null means "not set".
const dropNulls = (v: unknown): unknown =>
  Array.isArray(v)
    ? v.map(dropNulls)
    : v !== null && typeof v === "object"
      ? Object.fromEntries(Object.entries(v as object).filter(([, x]) => x !== null).map(([k, x]) => [k, dropNulls(x)]))
      : v;

// The only migrations a first create may carry (infra/worker.tf; the test pins both).
export const FIRST_MIGRATIONS = { new_tag: "v1", new_sqlite_classes: ["KeywardDO"] };

// `terraform show -json <plan>`: refuse anything that would delete, replace or
// forget the keyward script, create it with other migrations than
// FIRST_MIGRATIONS, or change its migrations once it exists. Each would
// destroy or move the KeywardDO namespace, which holds every KEK.
export function planRefusal(plan: any): string | null {
  const rcs = plan?.resource_changes;
  if (!Array.isArray(rcs)) return "the plan has no resource_changes list, so it cannot be checked";
  const rc = rcs.find((r: any) => r?.address === "cloudflare_workers_script.keyward");
  if (!rc) return "the plan does not mention cloudflare_workers_script.keyward, so it cannot be checked";
  const actions: string[] = Array.isArray(rc.change?.actions) ? rc.change.actions : [];
  if (actions.length === 0) return "cloudflare_workers_script.keyward has no planned action list";
  if (actions.includes("delete") || actions.includes("forget"))
    return `the plan would ${actions.join("+")} cloudflare_workers_script.keyward: that destroys the KeywardDO namespace and every label's KEK`;
  const unknown = rc.change?.after_unknown;
  if (unknown === true || hasUnknown(unknown?.migrations)) return "the plan leaves the migrations of cloudflare_workers_script.keyward unknown until apply";
  const before = rc.change?.before;
  const after = stable(dropNulls(rc.change?.after?.migrations ?? null));
  if (before == null) {
    if (after !== stable(FIRST_MIGRATIONS))
      return `the plan creates cloudflare_workers_script.keyward with migrations ${after}, not exactly ${stable(FIRST_MIGRATIONS)}`;
    return null;
  }
  const was = stable(dropNulls(before.migrations ?? null));
  if (was !== after)
    return `the plan changes the migrations of cloudflare_workers_script.keyward (${was} -> ${after}): a migration can delete, rename or transfer KeywardDO`;
  return null;
}

function gitPreflight() {
  const env = gitEnv();
  const git = (args: string[], what: string) => {
    const r = run("git", ["-C", REPO, ...args], { env, capture: true });
    if (r.status !== 0) throw new AdminError(`git ${what} failed (exit ${r.status}): refusing to deploy unchecked code`);
    return r.stdout.trim();
  };
  // The watcher hashes main's apps/keyward/worker/src; deploy exactly that.
  git(["fetch", "--quiet", "--no-tags", "origin", "main"], "fetch");
  const head = git(["rev-parse", "HEAD"], "rev-parse HEAD");
  const main = git(["rev-parse", "origin/main"], "rev-parse origin/main");
  if (!head || head !== main) throw new AdminError(`HEAD ${head.slice(0, 10)} is not origin/main ${main.slice(0, 10)}: deploy from main`);
  const dirty = git(["status", "--porcelain", "--ignored", "--", "apps/keyward"], "status");
  if (dirty) throw new AdminError(`apps/keyward has local changes or ignored files (an ignored file can still be read by terraform):\n${dirty}`);
}

async function deploy(f: Record<string, string | true>) {
  for (const c of ["terraform", "doppler", "git", "bash", "jq", "curl"]) need(c);
  const origin = pinnedOrigin();
  if (!adminKeysCommitted()) throw new AdminError("ADMIN_KEYS in config.js are null: run keygen and merge the public keys first");
  process.umask(0o077);

  // The init cache is removed first so the ignored-files check below sees a
  // clean tree. Any other ignored file (a hand-run tfplan included) refuses.
  rmSync(join(INFRA, ".terraform"), { recursive: true, force: true });
  const vars = tfvarsFiles(readdirSync(INFRA));
  if (vars.length) throw new AdminError(`refusing: ${vars.join(", ")} in ${INFRA} would override the deploy's variables; remove them`);
  gitPreflight();

  const deployToken = readSecretFile(process.env.KEYWARD_DEPLOY_TOKEN_FILE ?? join(keywardHome(), "deploy-token"));
  const minterFile = flagStr(f, "minter-token-file");
  const minterToken = minterFile ? readSecretFile(minterFile) : null;

  const acceptEtag = flagStr(f, "accept-state-etag");

  const account = resolveDeployAccount(dopplerGet);
  const allow = [await cfVerify(deployToken, account)];
  if (minterToken) allow.push(await cfVerify(minterToken, account));

  console.error("== custody audit");
  const audit = run("bash", [join(HERE, "keyward-custody-audit.sh")], {
    env: {
      PATH: process.env.PATH ?? "",
      HOME: homedir(),
      CF_AUDIT_TOKEN: deployToken,
      CF_ACCOUNT_ID: account,
      KEYWARD_ALLOW_TOKEN_IDS: allow.join(" "),
      KEYWARD_CUSTODIANS_FILE: join(keywardHome(), "custodians"),
    },
  });
  if (audit.status === 1) throw new AdminError("custody audit exit 1: it flagged holders above; narrow them (or name the member in custodians) before deploying (README, Custody)");
  if (audit.status === 78) throw new AdminError("custody audit exit 78: it refused to run with shell tracing on while holding the token; run it without -x or SHELLOPTS=xtrace");
  if (audit.status !== 0) throw new AdminError(`custody audit exit ${audit.status}: it could not measure custody (API, token scope or unparsable names), so nothing was checked; fix that first`);

  // An explicit, minimal environment: no Doppler-wide injection, no CLI config
  // (~/.terraformrc), so nothing planted in a config can stand in for the
  // deploy token, the providers or the backend.
  // The account is the root's pinned local, not a variable.
  const env: Record<string, string> = {
    PATH: process.env.PATH ?? "",
    HOME: homedir(),
    TF_CLI_CONFIG_FILE: "/dev/null",
    TF_IN_AUTOMATION: "1",
    TF_INPUT: "0",
    AWS_ACCESS_KEY_ID: dopplerGet("soleur-infra-privileged", "prd", "TF_STATE_AWS_ACCESS_KEY_ID"),
    AWS_SECRET_ACCESS_KEY: dopplerGet("soleur-infra-privileged", "prd", "TF_STATE_AWS_SECRET_ACCESS_KEY"),
    TF_VAR_doppler_token_tf: dopplerGet("soleur-infra-privileged", "prd", "DOPPLER_TOKEN_TF"),
    TF_VAR_keyward_cf_deploy_token: deployToken,
  };
  if (minterToken) env.TF_VAR_keyward_cf_minter_token = minterToken;

  console.error("== post-quantum key exchange");
  await pqPreflight(fetch, run, origin);
  console.error("== state guard");
  const store = r2StateStore(env.AWS_ACCESS_KEY_ID, env.AWS_SECRET_ACCESS_KEY);
  const pinPath = statePinPath();
  const guard = await stateGuard(store, readPin(pinPath), acceptEtag);
  if (guard.accepted && guard.pin) writePin(pinPath, guard.pin);

  // The plan file holds every TF_VAR in cleartext (the deploy token included):
  // it lives in a 0700 dir outside the repo and is removed on every exit path.
  const planDir = mkdtempSync(join(tmpdir(), "keyward-plan-"));
  chmodSync(planDir, 0o700);
  const cleanup = () => rmSync(planDir, { recursive: true, force: true });
  if (resolve(planDir).startsWith(`${REPO}/`)) {
    cleanup();
    throw new AdminError(`TMPDIR resolves inside the repository (${planDir}); unset it`);
  }
  const plan = join(planDir, "tfplan");
  await withSignalCleanup(cleanup, "plan removed, nothing applied by this CLI", async () => {
    if (run("terraform", ["init", "-input=false"], { env, cwd: INFRA }).status !== 0) throw new AdminError("terraform init failed");
    const p = run("terraform", ["plan", "-input=false", "-detailed-exitcode", "-out", plan], { env, cwd: INFRA });
    if (p.status === 0) {
      console.error("== no changes");
    } else if (p.status === 2) {
      const js = run("terraform", ["show", "-json", plan], { env, cwd: INFRA, capture: true });
      if (js.status !== 0) throw new AdminError("terraform show -json failed: cannot check the plan");
      let parsed: any;
      try {
        parsed = JSON.parse(js.stdout);
      } catch {
        throw new AdminError("terraform show -json printed no JSON: cannot check the plan");
      }
      const why = planRefusal(parsed);
      if (why) throw new AdminError(`refusing this plan: ${why}`);
      // terraform show renders sensitive values as (sensitive value); print only that form.
      if (run("terraform", ["show", "-no-color", plan], { env, cwd: INFRA }).status !== 0) throw new AdminError("terraform show failed: refusing to apply a plan you have not seen");
      if ((await ttyLine('Type "deploy keyward" to apply this plan: ')) !== "deploy keyward") throw new AdminError("not confirmed; nothing applied");
      await applyWithRepin(() => run("terraform", ["apply", "-input=false", plan], { env, cwd: INFRA }).status, store, pinPath);
    } else throw new AdminError("terraform plan failed");
  });
  await pqPostApply(run, origin);
  await smoke();
}

async function smoke() {
  const base = pinnedOrigin();
  need("curl");
  await pqPreflight(fetch, run, base);
  console.error("== smoke: the unsigned status probe below is refused by design and emits ONE keyward refusal event (reason=signature), so ONE refusal page arrives. That page is this smoke test.");
  const h: any = await (await fetch(`${base}/health`, { signal: AbortSignal.timeout(20000) })).json();
  if (h?.status !== "ok") throw new AdminError(`/health: ${JSON.stringify(h)}`);
  const before = await statusJson();
  const c0 = before?.telemetry_failures?.count;
  if (!Number.isInteger(c0)) throw new AdminError("status has no telemetry_failures.count");
  const unsigned = await fetch(`${base}/v1/admin/status`, { method: "POST", body: JSON.stringify({ nonce: "smoke-unsigned-000", not_after: 0 }), signal: AbortSignal.timeout(20000) });
  if (unsigned.status !== 401) throw new AdminError(`unsigned status returned ${unsigned.status}, expected 401`);
  await Bun.sleep(5000);
  const st = await statusJson();
  const c1 = st?.telemetry_failures?.count;
  if (!Number.isInteger(c1)) throw new AdminError("status has no telemetry_failures.count");
  if (c1 > c0) throw new AdminError(`telemetry_failures.count rose ${c0} -> ${c1}: keyward could not deliver the refusal event to Sentry`);
  console.log(JSON.stringify({ health: h.status, unsigned_status: unsigned.status, labels: (st.labels ?? []).length, locked: Boolean(st.global_lock) }));
  console.error(`== ok. Check the deploy watcher now instead of waiting for the hour: ${WATCH_TRIGGER}`);
}

export const HELP = `usage: keyward-admin <command> [flags]

commands:
  keygen                       full key, lock-only key and age identity into $KEYWARD_HOME
  window --label L [--minutes N] (--pin-ipv4 A | --no-pin) [--expect-kek] [--discard-unacked-recovery]
                               open an enrollment window (attended: type the label).
                               --no-pin only for the rehearsal label; --discard-unacked-recovery
                               lets the next enroll replace an R that was never acknowledged
  lock [--lock-key] [--reason TEXT]
                               global lock (non-interactive); without --lock-key it
                               signs with admin-full.key
  arm                          lift the global lock (attended: type "arm")
  status                       signed status as JSON (non-interactive, operator-only:
                               it signs with admin-full.key)
  ack-recovery --label L       age identity on stdin; shows R as base64 (${R_BYTES} raw bytes) once,
                               then asks you to paste it back before acknowledging (attended)
  deploy [--minter-token-file F] [--accept-state-etag E]
                               attended terraform apply of apps/keyward/infra on the
                               dedicated Cloudflare account, then smoke. Refuses unless
                               the TLS key exchange to ORIGIN is X25519MLKEM768 (no proxy
                               or extra CA variables may be set) and the state is absent
                               or matches this machine's pin ($KEYWARD_HOME/state.etag,
                               rewritten after every apply). --accept-state-etag E
                               re-pins a lost pin, only if E equals the live state ETag
  smoke                        PQ key-exchange check, /health, one unsigned probe (one
                               refusal page by design), signed status; prints a JSON
                               summary line. deploy and smoke refuse a KEYWARD_URL other
                               than ORIGIN

Agent-safe: only lock --lock-key (it signs with admin-lock.key, which can do
nothing but lock). Every other command uses admin-full.key, the deploy token or
the age identity, so it is operator-only (ADR-341 D3): status too, though it is
non-interactive. Every other command that changes state needs a typed answer on
the terminal and fails closed without one.

exit codes:
  0   done
  1   error (network, local check, or a non-refusal HTTP answer)
  3   keyward refused: stderr carries {"error":"refused","status":N,"reason":"..."}
  64  bad command line`;

export async function main(argv: string[]): Promise<number> {
  const { cmd, flags } = parseArgs(argv);
  if (cmd === "help") {
    console.log(HELP);
    return 0;
  }
  if (cmd !== "keygen") baseUrl(); // refuse a non-https KEYWARD_URL before touching any key
  switch (cmd) {
    case "keygen":
      await keygen();
      break;
    case "window":
      await windowCmd(flags);
      break;
    case "lock":
      await lockCmd(flags);
      break;
    case "arm":
      await armCmd();
      break;
    case "status":
      console.log(JSON.stringify(await statusJson(), null, 2));
      break;
    case "ack-recovery":
      await ackRecovery(flags);
      break;
    case "deploy":
      await deploy(flags);
      break;
    case "smoke":
      await smoke();
      break;
  }
  return 0;
}

export function exitCodeFor(e: unknown): number {
  if (e instanceof AdminRefusal) return 3;
  if (e instanceof UsageError) return 64;
  return 1;
}

if (import.meta.main) {
  main(process.argv.slice(2)).then(
    (rc) => process.exit(rc),
    (e) => {
      if (e instanceof AdminRefusal) console.error(e.json());
      else if (e instanceof UsageError) console.error(`keyward-admin: ${e.message}\n\n${HELP}`);
      else console.error(`keyward-admin: ${e instanceof AdminError ? e.message : e?.stack ?? e}`);
      process.exit(exitCodeFor(e));
    },
  );
}
